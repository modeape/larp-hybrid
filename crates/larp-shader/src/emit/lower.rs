//! IR to DXIL, one machine instruction at a time (decision 0003).
//!
//! Every register dword is an `i32` (SCC an `i1`); float operations bitcast
//! their operands. Lane masks exist only as the per-lane booleans of
//! structurisation; branches and guards are built from them. A value the
//! emitter cannot express is `Missing` with a reason, and only fails the
//! program when something with an effect (an export, a branch) needs it.

use std::collections::{BTreeMap, HashMap, HashSet};

use super::UserData;
use super::bitcode::{Attr, Bin, Cast, FxHashMap, Rmw, Term, V, pred};
use super::container::SigElement;
use super::shader::{Shader, flags};
use crate::ShaderError;
use crate::gfx10::{Dpp, Fields, MODE_IEEE, NULL, Operand, mode_bits};
use crate::io::{Barycentric, Export, Input, Interp, Io, Target};
use crate::ir::{EXEC, Exit, Inst, Program, Reg, Value};
use crate::native::{HwStage, NativeProgram, ResourceType, RootType, StageIo, Usage, UsedResource};
use crate::resource::{Address, CODE, MEMORY, Resources, Role, Site, Source};
use crate::structure::{Atom, Bool, LaneExit, Reordered, Structured};

/// The ray-tracing node test (`image_bvh_intersect_ray`), a child module so
/// it shares the emitter's state.
#[path = "intersect.rs"]
pub(super) mod intersect;
/// Host ray queries in place of structure walks (`emit::sites`), a child module likewise.
#[path = "rayquery.rs"]
pub(super) mod rayquery;
/// Typed buffer accesses that move 16-bit halves, a child module likewise.
#[path = "halves.rs"]
mod halves;
/// `v_perm_b32` and `v_movrels_b32` lowering, a child module likewise.
#[path = "lower/perm.rs"]
mod perm;

type Why = &'static str;

/// How an interpolation evaluates an input channel.
#[derive(Debug, Clone, Copy)]
enum Eval {
    /// Loaded with this DXIL interpolation mode (1: constant, P0).
    Mode(u8),
    /// From the vertex values of a constant element: P0 when `p0`, plus
    /// i (P1 - P0), plus j (P2 - P0), weights as floats.
    Weights {
        p0: bool,
        i: Option<V>,
        j: Option<V>,
    },
}

#[derive(Debug, Clone, Copy)]
enum Val {
    I32(V),
    Bit(V),
    Missing(Why),
}

pub(crate) struct Lowered {
    pub dxil: Vec<u8>,
    #[cfg(all(test, windows))]
    pub(super) typed_buffer_accesses: Vec<(String, [i64; 2], Option<i64>)>,
    /// For tests: each user-data `cbufferLoadLegacy` of the lowered IR, before clean-up, as
    /// (constant row, the value added to it if any; see `bitcode::Module::cbuffer_rows`).
    #[cfg(test)]
    pub(super) user_rows: Vec<(i64, Option<V>)>,
    /// For tests: count of composite `SLOT_STRIDES` selects/phis emitted.
    #[cfg(test)]
    pub(super) slot_word_composites_emitted: u32,
    /// For tests: count of `SLOT_STRIDES` rawBufferLoad calls emitted.
    #[cfg(test)]
    pub(super) slot_word_loads_emitted: u32,
    /// Bit n: immediate sampler n is used for comparisons.
    pub cmp_samplers: u64,
    pub root_cbvs: Vec<u8>,
    pub root_srvs: Vec<u8>,
    pub root_uavs: Vec<u8>,
    /// See [`super::HostShader::half_views`].
    pub half_views: Vec<(u8, u32)>,
    /// See [`super::HostShader::half_accesses`].
    pub half_accesses: u32,
    /// See [`super::HostShader::constant_reads`].
    pub constant_reads: Vec<(u8, u32, u32, u32)>,
    /// See [`super::HostShader::slot_views`].
    pub slot_views: Vec<(u8, u32)>,
    /// See [`super::HostShader::lds_meetings`].
    pub lds_meetings: [u32; 2],
    pub user_data: Vec<UserData>,
    pub samplers: Vec<[u32; 4]>,
    /// The wave size the shader requires of the host, if any.
    pub wave_size: Option<u32>,
}

pub(crate) struct Parts<'a> {
    pub native: &'a NativeProgram,
    pub p: &'a Program,
    pub st: &'a Structured,
    pub io: &'a Io,
    pub res: &'a Resources,
    pub inputs: Vec<SigElement>,
    pub outputs: Vec<SigElement>,
    pub prims: Vec<SigElement>,
    /// Mesh: what the group id arrives multiplied by.
    pub mesh_stride: u32,
}

enum Stop {
    /// A phi whose incoming value has no DXIL form was read: redo with it missing.
    Retry(Value, Why),
    /// Branches a stripped form left out (by block) with a meeting of the group behind
    /// them: redo with the whole group asked there whether a lane is left ([`Lower::gone`]);
    /// and those behind which lanes may not leave loops on their own ([`Lower::exit`]);
    /// and those of the first where each console wave can answer for itself
    /// ([`Lower::gone`]).
    Ask(Vec<usize>, Vec<usize>, Vec<usize>),
    Fail(ShaderError),
}

/// Whether an instruction writes a UAV that needs fencing at `s_barrier`.
///
/// FLAT/GLOBAL/SCRATCH share `Fields::Flat`; only GLOBAL accesses here target
/// title memory. LDS-backed flat operations are not UAV writes.
fn writes_uav(fields: &Fields, name: &str) -> bool {
    let uav = matches!(fields, Fields::Image { .. } | Fields::Buffer { .. })
        || (matches!(fields, Fields::Flat { lds: false, .. }) && name.starts_with("global_"));
    uav && (name.contains("store") || name.contains("atomic"))
}

/// DXIL barrier mode: group synchronization, plus a UAV memory fence for writes.
const fn barrier_mode(writes_uavs: bool) -> u32 {
    if writes_uavs { 1 | 2 | 8 } else { 1 | 8 }
}


pub(crate) fn lower(parts: &Parts) -> Result<Lowered, ShaderError> {
    let _zone = larp_tracy::zone!("shader: lower");
    let fixed = Fixed::new(parts);
    let exact = lower_with_ieee(parts, &fixed, &fixed.ieee);
    if parts.native.stage != HwStage::Cs
        && fixed.ieee.runtime_med3
        && matches!(&exact, Err(ShaderError::Unsupported { .. }))
    {
        // Graphics stages cannot widen branches to a console wave. Also, a runtime MODE
        // update inside a whole-wave section can prevent its usual reduction from lowering.
        // Keep the previous MED3 in those shaders. Exact s_getreg reads still need a value.
        let ieee = IeeeUses::find(
            parts.p, &fixed.float_modes, &fixed.phi_at, &fixed.readers, false,
        );
        take_needs();
        if let Ok(shader) = lower_with_ieee(parts, &fixed, &ieee) {
            return Ok(shader);
        }
    }
    exact
}

fn lower_with_ieee(parts: &Parts, fixed: &Fixed, ieee: &IeeeUses) -> Result<Lowered, ShaderError> {
    let mut bad = HashMap::new();
    let (mut ask, mut together, mut wavewise) = (HashSet::new(), HashSet::new(), HashSet::new());
    loop {
        // The kills are counted for the attempt that stands, not for each one tried.
        LIVE_QUADS.set([0; 2]);
        match Lower::new(parts, fixed, ieee, &bad, &ask, &together, &wavewise).run() {
            Ok(l) => return Ok(l),
            Err(Stop::Retry(v, why)) => {
                if bad.insert(v, why).is_some() {
                    return Err(ShaderError::Unsupported {
                        offset: 0,
                        what: "a phi that does not settle",
                    });
                }
            }
            Err(Stop::Ask(sites, held, own)) => {
                let before = ask.len() + together.len() + wavewise.len();
                ask.extend(sites);
                together.extend(held);
                wavewise.extend(own);
                if ask.len() + together.len() + wavewise.len() == before {
                    return Err(ShaderError::Unsupported {
                        offset: 0,
                        what: "branches left out that do not settle",
                    });
                }
            }
            Err(Stop::Fail(e)) => return Err(e),
        }
    }
}

const TWO_PI: f32 = std::f32::consts::TAU;
/// `s_sendmsg` id of a mesh or NGG stage's output allocation request.
const GS_ALLOC_REQ: u16 = 9;

/// Exact-product split constants `(hi_bits, lo_bits)` for `a / (2^w - 1)` (`2 <= w <= 16`).
///
/// `hi` drops the low `w` mantissa bits of `f32(1 / d)`, leaving `24 - w` significand
/// bits so `f32(a) * hi` has at most 24 bits (exact, zero rounding error) for every
/// `|a| < 2^w`. `lo = f32(1.0_f64 / d - f64(hi))`. Together `FMad(fa, hi, fa * lo)`
/// produces the exact IEEE-754 rounded `a / d` on both fused FMA and unfused mul+add.
pub(crate) fn norm_quotient_consts(w: u32) -> (u32, u32) {
    debug_assert!((2..=16).contains(&w));
    let d = (1u64 << w) - 1;
    let inv = 1.0_f64 / (d as f64);
    let hi_bits = (inv as f32).to_bits() & !((1u32 << w) - 1);
    let hi_f = f32::from_bits(hi_bits);
    let lo_f = (inv - f64::from(hi_f)) as f32;
    (hi_bits, lo_f.to_bits())
}

/// The f16 bits of inline float constant `c` (240..=248: 0.5, -0.5, 1.0,
/// -1.0, 2.0, -2.0, 4.0, -4.0, 1/(2 pi)).
fn inline_f16(c: u8) -> u32 {
    [
        0x3800, 0xB800, 0x3C00, 0xBC00, 0x4000, 0xC000, 0x4400, 0xC400, 0x3118,
    ][usize::from(c - 240)]
}

/// The bits of inline constant `c` as a 64-bit operand reads it: the integers
/// (128..=208) sign-extended, the floats (240..=248) as doubles, not as the f32
/// bits a 32-bit operand reads (`s_mov_b64 s[0:1], 1.0` sets s1 to 0x3FF00000;
/// LLVM's `getInlineImmVal64`). The hardware's 1/(2 pi) is 0x3FC45F306DC9C882,
/// one below the nearest double.
fn inline64(c: u8) -> Option<u64> {
    const FLOATS: [u64; 9] = [
        0x3FE0_0000_0000_0000,
        0xBFE0_0000_0000_0000,
        0x3FF0_0000_0000_0000,
        0xBFF0_0000_0000_0000,
        0x4000_0000_0000_0000,
        0xC000_0000_0000_0000,
        0x4010_0000_0000_0000,
        0xC010_0000_0000_0000,
        0x3FC4_5F30_6DC9_C882,
    ];
    match c {
        128..=208 => crate::resource::inline(c).map(|x| i64::from(x as i32) as u64),
        240..=248 => Some(FLOATS[usize::from(c - 240)]),
        _ => None,
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Numeric {
    Unorm,
    Snorm,
    Uscaled,
    Sscaled,
    Uint,
    Sint,
    Float,
}

/// A GFX10 buffer format (the unified format of typed buffer loads): the
/// channel widths from the lowest bits up, and how the channels convert.
/// Formats are numbered in families (`8`, `16`, `8_8`, ...: AMD names
/// list channels from the highest bits), each with its numeric formats in
/// the order unorm, snorm, uscaled, sscaled, uint, sint, float.
fn buffer_format(format: u8) -> Option<(&'static [u32], Numeric)> {
    use Numeric::*;
    const NORM: &[Numeric] = &[Unorm, Snorm, Uscaled, Sscaled, Uint, Sint];
    const ALL: &[Numeric] = &[Unorm, Snorm, Uscaled, Sscaled, Uint, Sint, Float];
    const WIDE: &[Numeric] = &[Uint, Sint, Float];
    // Numbers and order from LLVM's `UfmtGFX10` (`SIDefines.h`); the GFX10
    // buffer formats have no 5_9_9_9. Channel order from Mesa
    // (`ac_formats.c`): R11G11B10_FLOAT is 10_11_11, and 10_10_10_2 has
    // its 2-bit channel in the lowest bits.
    const FAMILIES: [(&[u32], &[Numeric]); 14] = [
        (&[8], NORM),
        (&[16], ALL),
        (&[8, 8], NORM),
        (&[32], WIDE),
        (&[16, 16], ALL),
        (&[11, 11, 10], ALL),     // 10_11_11
        (&[10, 11, 11], ALL),     // 11_11_10
        (&[2, 10, 10, 10], NORM), // 10_10_10_2
        (&[10, 10, 10, 2], NORM), // 2_10_10_10
        (&[8, 8, 8, 8], NORM),
        (&[32, 32], WIDE),
        (&[16, 16, 16, 16], ALL),
        (&[32, 32, 32], WIDE),
        (&[32, 32, 32, 32], WIDE),
    ];
    let mut n = usize::from(format.checked_sub(1)?);
    for (bits, numerics) in FAMILIES {
        if n < numerics.len() {
            return Some((bits, numerics[n]));
        }
        n -= numerics.len();
    }
    None
}

/// How far a float channel of `width` bits (16, or the unsigned 11- and
/// 10-bit floats of the packed formats) shifts up to be a half:
/// the small floats are a half's exponent (5 bits, biased 15) and the top
/// of its mantissa, without the sign, so `legacyF16ToF32` widens them
/// exactly, denormals, infinities and NaNs included.
fn half_shift(width: u32) -> u32 {
    debug_assert!(matches!(width, 10 | 11 | 16), "{width}-bit float");
    if width == 16 { 0 } else { 15 - width }
}

/// Who reads each value of a program, and which descriptors each load's dwords make; built once
/// per lowering for [`Lower::read_as_numbers`], which asks it at every descriptor load. Walking
/// the whole program there instead (every phi until nothing changes, then every descriptor and
/// every instruction) made the question grow with the square of the program's size: over half of
/// all translation time.
pub(super) struct Readers {
    /// The phis a value is an argument of.
    pub(super) phis: FxHashMap<Value, Vec<Value>>,
    /// The instructions that read a value.
    pub(super) insts: FxHashMap<Value, Vec<Site>>,
    /// The descriptors built from what a load loads.
    taken: HashMap<Site, HashSet<Site>>,
    /// Per scalar load, the resource descriptors with a leaf made of its dwords: (descriptor,
    /// first dword of its first such leaf), in descriptor order ([`Lower::descriptor_data`]).
    pub(super) loaded_uses: HashMap<Site, Vec<(Site, u8)>>,
    /// The scalar loads whose dwords make a leaf of a sampler's descriptor.
    pub(super) sampler_loads: HashSet<Site>,
}

impl Readers {
    fn has_read(&self, value: Value) -> bool {
        self.insts.contains_key(&value) || self.phis.contains_key(&value)
    }

    fn of(p: &Program, res: &Resources) -> Self {
        let mut r = Readers {
            phis: FxHashMap::default(),
            insts: FxHashMap::default(),
            taken: HashMap::new(),
            loaded_uses: HashMap::new(),
            sampler_loads: HashSet::new(),
        };
        for (b, block) in p.blocks.iter().enumerate() {
            for phi in &block.phis {
                for &a in &phi.args {
                    r.phis.entry(a).or_default().push(phi.value);
                }
            }
            for (i, at) in block.insts.iter().enumerate() {
                for &(_, v) in &at.reads {
                    r.insts.entry(v).or_default().push((b, i));
                }
            }
        }
        for d in &res.descriptors {
            let mut mine: Vec<Site> = Vec::new();
            for leaf in d.source.leaves() {
                if let Source::Loaded { load, .. } | Source::Fetched { load, .. } = leaf {
                    r.taken.entry(*load).or_default().insert(d.site);
                }
                if let Source::Loaded { load, first } = *leaf {
                    match d.role {
                        Role::Resource if !mine.contains(&load) => {
                            mine.push(load);
                            r.loaded_uses.entry(load).or_default().push((d.site, first));
                        }
                        Role::Sampler => {
                            r.sampler_loads.insert(load);
                        }
                        _ => {}
                    }
                }
            }
        }
        r
    }

    #[cfg(test)]
    pub(super) fn from_program(p: &Program) -> Self {
        let mut r = Readers {
            phis: FxHashMap::default(),
            insts: FxHashMap::default(),
            taken: HashMap::new(),
            loaded_uses: HashMap::new(),
            sampler_loads: HashSet::new(),
        };
        for (b, block) in p.blocks.iter().enumerate() {
            for phi in &block.phis {
                for &a in &phi.args {
                    r.phis.entry(a).or_default().push(phi.value);
                }
            }
            for (i, at) in block.insts.iter().enumerate() {
                for &(_, v) in &at.reads {
                    r.insts.entry(v).or_default().push((b, i));
                }
            }
        }
        r
    }
}

/// What [`Lower::new`] takes from the program alone: the same for every attempt of [`lower`],
/// which differ only in what the attempts before found (`bad`, `ask`, `together`, `wavewise`),
/// so made once and borrowed by each (each field is the [`Lower`] field of its name). A program
/// that needs many attempts spent a large part of its lowering building these again for each.
struct Fixed<'a> {
    phi_at: FxHashMap<Value, (usize, usize)>,
    readers: Readers,
    params: FxHashMap<Value, (usize, u32)>,
    descriptors: HashMap<(Site, bool), &'a Source>,
    scalar: HashMap<Site, Address>,
    exports: HashMap<Site, &'a Export>,
    color_outputs: [Option<usize>; 8],
    interps: HashMap<Site, &'a Interp>,
    def_block: FxHashMap<Value, usize>,
    float_modes: Vec<FloatMode>,
    ieee: IeeeUses,
    /// [`all_lane_blocks`], made at the first attempt that needs it ([`Fixed::whole_blocks`]):
    /// a program with no descriptor join and no left-out branch never pays for it.
    whole_blocks: std::cell::OnceCell<Option<Vec<bool>>>,
    every: Option<Vec<bool>>,
    left: Vec<crate::ir::Left>,
    half_outputs: HashMap<u8, (bool, Option<u8>)>,
    writes_uavs: bool,
}

/// DXIL signature element for each hardware color export. The full-width
/// patches can number EXPs densely across the nonzero CB_SHADER_MASK nibbles.
/// Decide for the whole program: a compact slot can itself be a valid row.
///
/// The compact mapping is taken only when the exports cover exactly
/// `mrt0..mrtN-1` for the N enabled rows. A program that exports a strict
/// subset of its enabled rows (e.g. the mask enables rows 0 and 2 but only
/// `mrt0` is written) deliberately keeps the direct mapping: such slots fit
/// either numbering, and the direct one is what every program used before,
/// so an ambiguous program translates as it always did.
fn color_outputs(stage: &StageIo, outputs: &[SigElement], exports: &[Export]) -> [Option<usize>; 8] {
    let mut direct = [None; 8];
    let StageIo::Ps { cb_shader_mask, .. } = stage else {
        return direct;
    };
    for (id, output) in outputs.iter().enumerate() {
        if output.kind == 16 && let Some(row @ 0..=7) = output.row {
            direct[row as usize].get_or_insert(id);
        }
    }
    let mut compact = [None; 8];
    let mut count = 0;
    for (row, id) in direct.iter().enumerate() {
        if (cb_shader_mask >> (4 * row)) & 0xf != 0 {
            let Some(id) = *id else { return direct };
            compact[count] = Some(id);
            count += 1;
        }
    }
    let mut slots = 0u16;
    for export in exports {
        if let Target::Color(n @ 0..=7) = export.target {
            slots |= 1 << n;
        }
    }
    if slots == (1 << count) - 1 { compact } else { direct }
}

impl<'a> Fixed<'a> {
    fn new(x: &'a Parts<'a>) -> Self {
        let p = x.p;
        let mut phi_at = FxHashMap::default();
        for (b, block) in p.blocks.iter().enumerate() {
            for (i, phi) in block.phis.iter().enumerate() {
                phi_at.insert(phi.value, (b, i));
            }
        }
        let whole_blocks = std::cell::OnceCell::new();
        let left = crate::ir::left(p);
        let readers = Readers::of(p, x.res);
        let mut has_ieee_write = false;
        let mut defs = FxHashMap::default();
        for (b, block) in p.blocks.iter().enumerate() {
            for &(reg, value) in block.insts.iter().flat_map(|inst| &inst.writes) {
                has_ieee_write |= reg == Reg::ModeIeee;
                defs.insert(value, b);
            }
            defs.extend(block.phis.iter().map(|phi| (phi.value, b)));
        }
        let float_modes = float_modes(p);
        let ieee = if has_ieee_write {
            IeeeUses::find(p, &float_modes, &phi_at, &readers, true)
        } else {
            IeeeUses::default()
        };
        Fixed {
            phi_at,
            readers,
            params: x.res.params.iter().map(|&(v, p, d)| (v, (p, d))).collect(),
            descriptors: x
                .res
                .descriptors
                .iter()
                .map(|d| ((d.site, d.role == Role::Sampler), &d.source))
                .collect(),
            scalar: x.res.scalar.iter().copied().collect(),
            exports: x.io.exports.iter().map(|e| (e.site, e)).collect(),
            color_outputs: color_outputs(&x.native.io, &x.outputs, &x.io.exports),
            interps: {
                let mut m: HashMap<Site, &Interp> =
                    x.io.interps.iter().map(|(s, i)| (*s, i)).collect();
                // A first half whose result is also read as data (an f16 second half keeps
                // the other half of its dst, PS_DeferredTextured): evaluated as the pair it
                // starts. Approximate for those other bits (P0 + i P10 on the console); a
                // first half only the second half reads is gone before lowering.
                for (_, i) in &x.io.interps {
                    if let Interp::Interpolated { first, .. } = i {
                        for s in first {
                            m.entry(*s).or_insert(i);
                        }
                    }
                }
                m
            },
            def_block: defs,
            float_modes,
            ieee,
            every: if left.is_empty() {
                None
            } else {
                whole_blocks.get_or_init(|| all_lane_blocks(x.st)).clone()
            },
            whole_blocks,
            left: if crate::ir::gone_on() { left } else { Vec::new() },
            half_outputs: half_outputs(&x.native.io, &x.outputs),
            writes_uavs: p.blocks.iter().flat_map(|b| &b.insts).any(|i| writes_uav(&i.fields, i.name())),
        }
    }

    /// [`all_lane_blocks`] of `st` (the program's structure), made once for every attempt.
    fn whole_blocks(&self, st: &Structured) -> Option<&[bool]> {
        self.whole_blocks.get_or_init(|| all_lane_blocks(st)).as_deref()
    }
}

/// Conditions [`Lower::live_edges`] keeps on its way back from a join (the last ones).
const MAX_KNOWN: usize = 4;

/// The sets of conditions [`Lower::live_edges`] has walked back from each join with, each
/// sorted and without repeats (`None` past its end).
struct Walked<C> {
    sets: HashSet<
        (Value, [Option<C>; MAX_KNOWN]),
        std::hash::BuildHasherDefault<super::bitcode::FxHasher>,
    >,
}

impl<C> Default for Walked<C> {
    fn default() -> Self {
        Walked { sets: HashSet::default() }
    }
}

impl<C: Copy + Ord + std::hash::Hash> Walked<C> {
    /// Whether a walk back from join `v` knowing `known` (at most [`MAX_KNOWN`] conditions,
    /// as a set) is new, which it records: not when every condition of a set walked from `v`
    /// before is among them (these lanes are some of those).
    fn first(&mut self, v: Value, known: &[C]) -> bool {
        debug_assert!(known.len() <= MAX_KNOWN);
        let mut set = [None; MAX_KNOWN];
        let mut n = 0;
        for &c in known {
            if !set[..n].contains(&Some(c)) {
                set[n] = Some(c);
                n += 1;
            }
        }
        set[..n].sort_unstable();
        // (each subset of `set`, in its order: how a set walked before is kept; the whole
        // set first, as a walk that comes again is the likeliest)
        let seen = (0u32..1 << n).rev().any(|pick| {
            let mut sub = [None; MAX_KNOWN];
            let mut m = 0;
            for (j, &c) in set[..n].iter().enumerate() {
                if pick >> j & 1 != 0 {
                    sub[m] = c;
                    m += 1;
                }
            }
            self.sets.contains(&(v, sub))
        });
        if !seen {
            self.sets.insert((v, set));
        }
        !seen
    }
}

pub(super) fn computed_with_readers(p: &Program, readers: &Readers, v: Value, depth: u32) -> bool {
    let Some(sites) = readers.insts.get(&v) else {
        return false;
    };
    let mut prev = None;
    for &(b, idx) in sites {
        if prev == Some((b, idx)) {
            continue;
        }
        prev = Some((b, idx));
        let i = &p.blocks[b].insts[idx];
        let name = i.name();
        let moves = matches!(
            name,
            "s_mov_b32"
                | "s_mov_b64"
                | "v_mov_b32"
                | "v_readfirstlane_b32"
                | "v_readlane_b32"
                | "v_writelane_b32"
                | "v_cndmask_b32"
        );
        let hit = match &i.fields {
            Fields::Sop { .. } | Fields::Valu(_) if moves => {
                depth > 0 && i.writes.iter().any(|w| computed_with_readers(p, readers, w.1, depth - 1))
            }
            Fields::Sop { .. } | Fields::Valu(_) => {
                !(name.starts_with("v_cmp") || name.starts_with("s_cmp"))
            }
            _ => false,
        };
        if hit {
            return true;
        }
    }
    false
}

/// Structural cache key for composite `SLOT_STRIDES` words (`Select`, `Lanes`,
/// `Phi`, `LanePhi`), paired with the DXIL block where the `select` or `phi`
/// resides (`self.cur` for selects, the join block for phis).
#[derive(Clone, PartialEq, Eq, Hash)]
enum SlotWordKey {
    Loaded(Site, u8),
    Select(Value, Vec<SlotWordKey>),
    Lanes(Value, Vec<SlotWordKey>),
    Phi(usize, Vec<SlotWordKey>),
    LanePhi(usize, Vec<Option<SlotWordKey>>),
    /// Back-reference to an already-visited join block on the active DFS stack.
    BackRef(usize),
}

enum PendingSlotWordArgs {
    Phi(Vec<Source>),
    LanePhi(Vec<Option<Source>>),
}

enum PendingSlotWordArgsRef<'b> {
    Phi(&'b [Source]),
    LanePhi(&'b [Option<Source>]),
}

impl PendingSlotWordArgs {
    fn as_ref(&self) -> PendingSlotWordArgsRef<'_> {
        match self {
            Self::Phi(args) => PendingSlotWordArgsRef::Phi(args),
            Self::LanePhi(args) => PendingSlotWordArgsRef::LanePhi(args),
        }
    }
}

struct PendingSlotWord {
    phi: V,
    block: usize,
    args: PendingSlotWordArgs,
}

/// How a mesh shader's dynamic vertex or primitive count is obtained at
/// `MeshAllocPlan::alloc_at`.
#[derive(Debug, Clone, Copy)]
enum MeshCountSrc {
    /// SSA value holding the count directly.
    Value(Value),
    /// Compile-time constant count.
    Const(u32),
    /// Packed `m0` SSA value: extract `(m0 >> shift) & 0x7ff`.
    Packed { m0: Value, shift: u32 },
}

/// A pure expression node in a hoisted M1 mesh-count cone (depth `<= 8`, `<= 16` ops).
#[derive(Debug, Clone, Copy)]
enum MeshExprNode {
    Const(u32),
    /// Leaf SSA `Value` already lowered in `self.vals` at `alloc_at`.
    Leaf(Value),
    /// `(inner >> shift) & 0x7FF` (packed `m0` fallback).
    Packed { inner: usize, shift: u32 },
    Bin(Bin, usize, usize),
    /// Shift with `& 31` masking on `rhs`.
    Shift(Bin, usize, usize),
    MinU32(usize, usize),
    MaxU32(usize, usize),
    /// `s_bfe_u32(src0, src1)`: offset in `src1[4:0]`, width in `src1[22:16]`.
    SBfeU32(usize, usize),
    /// `select(cond_bool, if_true, if_false)`.
    Select(usize, usize, usize),
    /// Unguarded `all[db]` `v_readfirstlane_b32(inner)`.
    ReadFirstLane(usize),
}

/// A pure boolean node in a hoisted M1 mesh-count cone.
#[derive(Debug, Clone, Copy)]
enum MeshBoolNode {
    Const(bool),
    /// Leaf `Atom` evaluated via `self.atom(atom, cur)` at `alloc_at`.
    AtomLeaf(Atom),
    /// Fallback leaf `Bool` evaluated via `self.boolean(b, cur)` when a BDD exceeds cone budget.
    BoolLeaf(Bool),
    /// Pure integer compare (`s_cmp_*`, `s_cmpk_*`, `v_cmp_*_u32`, `v_cmp_*_i32`).
    Cmp(u8, usize, usize),
    /// BDD ITE: `cond ? hi : lo`.
    Ite(usize, usize, usize),
}

/// Bounded pure DAG for hoisted `(verts, prims, oob)` mesh output counts.
#[derive(Debug, Clone)]
struct MeshCone {
    exprs: Vec<MeshExprNode>,
    bools: Vec<MeshBoolNode>,
    verts: usize,
    prims: usize,
    oob: Option<usize>,
    /// All leaf SSA `Value`s that anchor the earliest legal hoist site.
    leaves: Vec<Value>,
}

/// Verified deferred `SetMeshOutputCounts` plan for a mesh shader (M1).
#[derive(Debug, Clone)]
struct MeshAllocPlan {
    /// `(block, before_inst)`: `Some(i)` emits right before instruction `i`
    /// of `block`; `None` emits at the end of `block` before its terminator.
    alloc_at: (usize, Option<usize>),
    /// Pure cone evaluating `(verts, prims, oob)` at `alloc_at`.
    cone: MeshCone,
    /// When `Some(slot)`, `(verts, prims, oob)` were not statically proven
    /// group-uniform, and `alloc_site` branches to `alloc_blk` exclusively for
    /// thread 0 (`flat == 0`): thread 0 stores `(out_v, out_p)` into
    /// `lds[slot..slot + 2]` and a group barrier broadcasts them to all threads.
    lds_slot: Option<u32>,
    /// Phase B: true when every lane `flat < out_p` is statically proven to
    /// execute an unguarded `exp prim` after `alloc_site` (with
    /// `max_primitives <= threads` and `lds_slot.is_none()`), so Phase-A
    /// `emitIndices(flat, 0, 0, 0)` pre-initialization can be omitted.
    skip_prim_init: bool,
    /// True when the mesh shader has no external memory writes or non-alloc
    /// `s_sendmsg`, so `if (out_v == 0) return;` is 100% bit-exact immediately
    /// after `setMeshOutputCounts(out_v, out_p)`.
    early_return_empty: bool,
}

struct Lower<'a> {
    s: Shader,
    x: &'a Parts<'a>,
    bad: &'a HashMap<Value, Why>,
    lane_fail: FxHashMap<Value, Why>,
    vals: FxHashMap<Value, Val>,
    floats: FxHashMap<Value, V>,
    /// Cached native SM 6.2 `half` values `[low16, high16]` per SSA `Value`
    /// (`LARP_NATIVE_FP16=1`), avoiding pack/unpack round-trips between
    /// consecutive FP16 operations.
    f16_vals: FxHashMap<Value, [Option<V>; 2]>,
    /// DXIL block per IR block (unreachable: none).
    block: Vec<Option<usize>>,
    cur: usize,
    /// The code of lane booleans by DXIL block, by node of [`Self::reordered`] (`true`)
    /// or of the structurisation's table ([`Self::lowered`]).
    bools: HashMap<(usize, bool, Bool), V>,
    /// The lane booleans as they are lowered ([`Self::boolean`]).
    reordered: Reordered,
    lane_bits: FxHashMap<Value, V>,
    /// IR phi location by value.
    phi_at: &'a FxHashMap<Value, (usize, usize)>,
    /// Who reads each value, for [`Self::read_as_numbers`].
    readers: &'a Readers,
    /// Descriptor dwords with no host value (addresses, formats, all of a constant
    /// buffer's): no program reads them as numbers ([`Self::dead`]).
    stale: HashSet<Value>,
    mask_phis: FxHashMap<Value, V>,
    pending_masks: Vec<(V, usize, usize)>,
    data_phis: Vec<(V, usize, usize)>,
    read_phis: HashSet<Value>,
    params: &'a FxHashMap<Value, (usize, u32)>,
    user_data: Option<V>,
    user_reads: BTreeMap<u32, UserData>,
    /// Table places the code moves halves through
    /// ([`super::HostShader::half_views`]), as lowered so far, and the
    /// accesses lowered so.
    half_views: std::collections::BTreeSet<(u8, u32)>,
    half_accesses: u32,
    /// Tables' constant views read, by table place
    /// ([`super::HostShader::constant_reads`]): the end of the bytes read
    /// at fixed offsets, and the reads at computed ones.
    constant_reads: BTreeMap<(u8, u32), (u32, u32)>,
    /// Table entries (root parameter, entry) whose word the code takes as
    /// a view's slot alone, as lowered so far: a handle that does not take
    /// a list's word either way ([`Self::listed`]) was made of it; every
    /// entry of a table ([`super::EVERY_ENTRY`]) where one was made at a
    /// place the code does not fix. ([`super::HostShader::slot_views`].)
    slot_entries: std::collections::BTreeSet<(u8, u32)>,
    /// [`Self::places_read_as_halves`], found before the code is lowered.
    halves_only: std::collections::BTreeSet<(u8, u32)>,
    samplers: Vec<[u32; 4]>,
    descriptors: &'a HashMap<(Site, bool), &'a Source>,
    scalar: &'a HashMap<Site, Address>,
    exports: &'a HashMap<Site, &'a Export>,
    color_outputs: &'a [Option<usize>; 8],
    interps: &'a HashMap<Site, &'a Interp>,
    handles: HashMap<(usize, Site, u8, bool, (u32, u32)), V>,
    /// Element strides read from the host's table by heap slot
    /// ([`super::shader::SLOT_STRIDES`]), by block and descriptor load.
    strides: HashMap<(usize, Site, u8), V>,
    /// Composite `SLOT_STRIDES` words (`Select`, `Lanes`, `Phi`, `LanePhi`),
    /// keyed by the DXIL block where the `select` or `phi` resides and its
    /// structural source key.
    composite_strides: HashMap<(usize, SlotWordKey), V>,
    /// Deferred `SLOT_STRIDES` phis waiting on not-yet-lowered predecessors
    /// (such as loop back-edges), filled in [`Self::fill_phis`].
    pending_slot_words: Vec<PendingSlotWord>,
    /// Deferred `descriptor_phi` phis waiting on not-yet-lowered predecessors
    /// (such as loop back-edges), filled in [`Self::fill_phis`].
    pending_descriptor_phis: Vec<(V, usize, Vec<Source>, bool, u32)>,
    #[cfg(test)]
    slot_word_composites_emitted: u32,
    #[cfg(test)]
    slot_word_loads_emitted: u32,
    /// View shifts (value and proven upper bound in bytes), by
    /// `(block, descriptor load, first, allow_in_heap)`.
    shifts: HashMap<(usize, Site, u8, bool), (V, u32)>,
    /// Cached [`Self::listed_shift_bounded`] results by
    /// `(block, index, all_tabled, allow_in_heap)`.
    listed_shifts: HashMap<(usize, V, bool, bool), (V, u32)>,
    /// The handle and first byte of a table's constant view
    /// ([`Self::table_constants`]), by block and descriptor load.
    constants: HashMap<(usize, Site, u8), (V, V)>,
    /// Blocks splitting the edge from one IR block to another.
    edges: HashMap<(usize, usize), usize>,
    /// Per IR block: a `done` export is behind every lane entering it.
    exported: Vec<bool>,
    /// Reverse-postorder index per IR block.
    rpo: Vec<usize>,
    /// DXIL block each IR block ends in (guarded stores split blocks).
    tail: Vec<Option<usize>>,
    /// The program writes UAVs: barriers fence them too.
    writes_uavs: bool,
    /// src0 of the current instruction as DPP fetched it.
    src0: Option<V>,
    /// Compute code that reads other lanes: thread ids follow the host
    /// lanes, so lane n is console lane n.
    console_lanes: bool,
    /// Mesh: the thread index in the group (made in the entry block).
    flat: Option<V>,
    /// Mesh: verified deferred `SetMeshOutputCounts` plan (None: static entry prologue).
    mesh_alloc: Option<MeshAllocPlan>,
    /// Mesh: dynamic `(out_v, out_p)` passed to `setMeshOutputCounts`, dominating all exports.
    mesh_counts: Option<(V, V)>,
    /// `v_mbcnt_lo_u32_b32(-1, 0)` result -> `every_lane`, so a chained
    /// `v_mbcnt_hi_u32_b32(-1, lo)` simplifies directly to `lane` when `lane < 64`.
    mbcnt_lo_all: HashMap<V, bool>,
    /// Mesh: IR blocks whose `s_barrier` is left out.
    no_barrier: HashSet<usize>,
    /// A group barrier before every LDS access (a console wave run as two host waves), but where
    /// `lds_left` leaves it out.
    split_lds: bool,
    /// With `split_lds`, LDS accesses in lane branches: per IR block whether every lane runs
    /// it, and where the host waves meet at its start and before its exit ([`lds_meetings`]).
    lds_meet: Option<(Vec<bool>, Vec<Meetings>)>,
    /// With `split_lds`: the meetings left out where no LDS write can lie since the halves last
    /// met ([`lds_left_out`]).
    lds_left: LdsLeft,
    /// With `split_lds`: the LDS meetings made and those left out, for the log.
    lds_counts: [u32; 2],
    /// A console wave64 program run as two host waves of 32 that exchange through LDS: the first
    /// of two exchange dwords, whether the group has no upper half (32 threads or fewer), and per
    /// IR block whether every lane runs it (exchanges need both halves there).
    exchange: Option<(u32, bool, Vec<bool>)>,
    /// Second 2-dword-per-console-wave exchange slot for paired exchanges (`exchange_halves_pair`),
    /// reserved only when total compute LDS stays `<= 8192` dwords (32 KiB).
    exchange_extra: Option<u32>,
    /// With `exchange`: nothing is exchanged, each host wave acts as a wave
    /// of its own ([`with_local_waves`]).
    local: bool,
    /// The instruction being lowered may read a lane mask as a number under
    /// `local` (a bit count, a first set bit, `v_mbcnt`).
    local_ok: bool,
    /// With `local`: every mask read and lane read is taken per host wave
    /// ([`with_local_waves_any`]).
    local_any: bool,
    /// With `exchange`: VGPR values every lane holds alike ([`lane_uniform`]); a first-lane
    /// read of one needs nothing from the other host wave.
    uniform: HashSet<Value>,
    /// Per IR block whether every lane runs it ([`all_lane_blocks`]); None with an indirect
    /// exit. Made lazily on the first descriptor join, so programs without descriptor phis
    /// pay no post-dominator cost, and once for every attempt ([`Fixed::whole_blocks`]).
    whole_blocks: &'a std::cell::OnceCell<Option<Vec<bool>>>,
    /// Memoized [`Self::joined_alike`] results by `Source` pointer so shared DAG nodes are O(1).
    joined_alike_memo: std::cell::RefCell<HashMap<*const Source, bool>>,
    /// Set by [`Self::split_join`] when at least one widenable descriptor join was recorded via
    /// [`need`]; checked after lowering all blocks (before `self.s.finish()`) so every split-join
    /// site in the program is collected in a single pass.
    split_join_needed: std::cell::Cell<bool>,
    /// With `exchange` and `by_hash::ALIKE`: what every lane of the console wave holds
    /// alike and where the wave stands together ([`super::alike`]), instead of `uniform`.
    alike: Option<super::alike::Alike>,
    /// With `exchange` and `by_hash::BATCHED_LANE_READS`: LDS dwords for the lane reads of one block
    /// (the first, and how many per console wave), and the reads already fetched with an
    /// earlier one of their block, by IR block and machine offset ([`Self::lane_reads`]).
    batch_slots: Option<(u32, u32)>,
    lane_batch: HashMap<(usize, usize), V>,
    /// With `exchange`: the wave ORs that only steer a loop over each lane's own bits, which
    /// a host wave takes over its own lanes wherever they stand ([`super::own_bits`]).
    own_bits: super::own_bits::OwnBits,
    /// The console lane (0..63) of this thread, made in the entry block.
    clane: Option<V>,
    /// The first exchange dword of this thread's console wave ([`Self::exchange_pair`]).
    pair: Option<V>,
    /// The first dword of the second exchange slot for this thread's console wave.
    pair_extra: Option<V>,
    /// Cached Wave64-emulated ballots `(lo_u32, hi_u32)` by `(ir_block, bool, negated)`,
    /// populated only on the unguarded top-level spine (`span.is_none() && guard_depth == 0`)
    /// or finished `tail[b]` / `entry`.
    wave64_ballots: HashMap<(Option<usize>, Bool, bool), (V, V)>,
    /// Nesting depth inside `begin_guarded` / `end_guarded` blocks.
    guard_depth: u32,
    /// A console wave64 program in host waves of 32: the LDS dword counting the console threads
    /// handed to host waves (`wave_base`), and the base made in the entry block.
    halves: Option<u32>,
    wave_base: Option<V>,
    /// Vertex and mesh outputs holding 16-bit values: row, whether two per
    /// dword, and the row packed after it.
    half_outputs: &'a HashMap<u8, (bool, Option<u8>)>,
    /// How lane masks become data.
    mask_data: MaskData,
    /// The instruction being lowered may read lane masks as data.
    mask_ok: bool,
    /// Ballots of masks read as data, by low dword: (low, high).
    ballots: FxHashMap<Value, (V, V)>,
    /// Masks whose ballot is being built: a mask whose lane bit needs its
    /// own value as a number (an opaque mask keyed by a dword it shares
    /// with another) would otherwise recurse until the stack overflows.
    balloting: HashSet<Value>,
    /// Block writing each value.
    def_block: &'a FxHashMap<Value, usize>,
    /// IR block being lowered.
    cur_ir: usize,
    /// The console instruction being lowered: its block and index there.
    cur_site: (usize, usize),
    /// [`with_console_branches`]: the VGPR values made of scalars ([`scalar_made`]), the number
    /// each was made as (the same in every lane of the console wave), and the joins of such
    /// numbers still to fill (the phi, the IR block and its phi).
    made_of: Made,
    made: FxHashMap<Value, V>,
    made_phis: Vec<(V, usize, usize)>,
    /// An instruction is being evaluated for every lane, whatever EXEC ([`Self::make`]).
    unguarded: bool,
    /// Index of the instruction being lowered in its IR block.
    cur_inst: usize,
    /// With `exchange` and [`with_made`]: the values made of scalars alone and the first-lane
    /// reads they serve ([`super::made`]).
    scalars: super::made::Made,
    /// For the values of `scalars`: what the scalars make, computed by every thread whether or
    /// not its lane is in EXEC (the instruction's result before its guard picks between it
    /// and the register's old value).
    free: FxHashMap<Value, V>,
    /// The instruction being lowered is one of `scalars`: its VGPR operands are read as what
    /// the scalars make ([`Self::get`]).
    free_on: bool,
    /// The joins of `free` values, filled like the other joins: (phi, IR block, phi index).
    free_phis: Vec<(V, usize, usize)>,
    /// Lane masks (low dwords) written by a compare of `scalars.compares` lowered that way:
    /// `lane_bits` holds the compare's answer for them in every thread.
    free_bits: HashSet<Value>,
    /// Whole-wave sections by block and start index.
    sections: HashMap<usize, HashMap<usize, super::wave::Section>>,
    /// Values written in a section that code outside it reads.
    section_out: HashSet<Value>,
    /// The program's constant table (the code from the first byte read
    /// through `s_getpc_b64` on): global, first byte, dwords.
    code_table: Option<(V, u32, u32)>,
    /// Loop headers' iteration counters (see [`LOOP_LIMIT`]): the phi by
    /// IR block, and its incoming (value, DXIL block) pairs.
    counters: HashMap<usize, (V, Vec<(V, usize)>)>,
    /// `LARP_LOOP_EXIT` ([`super::loop_exit`]): latches (IR blocks that only jump back to a
    /// counted header) whose one predecessor counted the iteration and folded the limit into
    /// its own exit branch ([`Self::folded_latch`]), with the count they carry back.
    latch_next: HashMap<usize, V>,
    /// The block a loop stopped by [`LOOP_LIMIT`] leaves the program from.
    abort: Option<usize>,
    /// What is overridden for this one program ([`super::by_hash`]).
    rules: super::by_hash::Rules,
    /// IR blocks in which the lowering put a group barrier.
    meets: Vec<usize>,
    /// The branches a stripped form left out ([`crate::ir::left`]): where the console's
    /// wave leaves (or skips a region) when it has no lane left, and every lane goes on
    /// here. See [`Self::gone`].
    left: &'a [crate::ir::Left],
    /// Per IR block: the innermost of `left` whose region holds it.
    inner: Vec<Option<usize>>,
    /// Per IR block: the way a wave with no lane left takes at its branch
    /// ([`crate::ir::ways`]).
    ways: Vec<Option<crate::ir::Way>>,
    /// Per branch of `left` asked so far: [`Gone`].
    gone: HashMap<usize, Gone>,
    /// The branches of `left` (by block) where the whole thread group answers together.
    ask: &'a HashSet<usize>,
    /// The branches of `left` (by block) behind which a lane leaves loops only with its
    /// wave ([`Self::exit`]).
    together: &'a HashSet<usize>,
    /// The branches of `ask` where each console wave of the group answers for itself
    /// ([`Self::gone`]).
    wavewise: &'a HashSet<usize>,
    /// The first of the LDS dwords the host waves of a group answer through, one each.
    gone_slot: Option<u32>,
    /// This thread's dword of those (made in the entry block).
    gone_own: Option<V>,
    /// Per IR block: every lane runs it ([`all_lane_blocks`]); with `left` only.
    every: &'a Option<Vec<bool>>,
    /// Each [`Atom::QuadLive`] as its kill's branch takes it ([`Self::quad_live`]), and
    /// those taken as true there.
    quad_live: HashMap<Value, V>,
    quad_live_on: HashSet<Value>,
    /// [`quad_blocks`], made at the first kill.
    quad_whole: Option<Option<Vec<bool>>>,
    /// A pixel lane's position in its quad, once asked ([`Self::quad_position`]).
    quad_pos: Option<V>,
    /// [`all_lane_blocks`], made at a compute program's first sample with derivatives
    /// ([`Self::quad_lanes`]).
    quad_every: Option<Option<Vec<bool>>>,
    /// Loads being lowered behind `gone`: see [`Span`].
    span: Option<Span>,
    /// A guard and "the wave is not gone" together, by DXIL block and guard.
    live_guards: HashMap<(usize, V), V>,
    /// The tracked MODE fields on entry to each IR block and at the current instruction.
    float_modes: &'a [FloatMode],
    float_mode: FloatMode,
    ieee: &'a IeeeUses,
    /// The queries of the sites with a candidate body, by site ordinal
    /// ([`rayquery::OpenQuery`]).
    ray_queries: HashMap<u32, rayquery::OpenQuery>,
    /// The [`super::shader::USER_ZERO`] dword once loaded, and whether it is
    /// being loaded ([`Self::user_at`]).
    user_zero: Option<V>,
    user_zero_loading: bool,
}

/// Whether MODE.IEEE is known at compilation, defined by the running program,
/// or may still have the unknown initial setting of the guest wave.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
enum IeeeMode {
    #[default]
    Unknown,
    Fixed(bool),
    Runtime,
}

impl IeeeMode {
    fn join(self, other: Self) -> Self {
        match (self, other) {
            (Self::Unknown, _) | (_, Self::Unknown) => Self::Unknown,
            (Self::Fixed(a), Self::Fixed(b)) if a == b => Self::Fixed(a),
            _ => Self::Runtime,
        }
    }
}

/// MODE fields tracked independently of one another.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
struct FloatMode {
    /// Bits 3:2, with 0 for round-nearest-even and 3 for round-toward-zero.
    round16: Option<u8>,
    /// Bit 9, currently used by V_MED3_F32's ordered reduction on NaNs.
    ieee: IeeeMode,
}

impl FloatMode {
    // The title's FLOAT_MODE starts with nearest-even rounding (0xC0 at +0x44).
    // The guest's initial IEEE bit is unknown.
    const INITIAL: Self = Self {
        round16: Some(0),
        ieee: IeeeMode::Unknown,
    };

    fn after(mut self, inst: &Inst) -> Self {
        match (inst.name(), &inst.fields) {
            ("s_round_mode", Fields::Sopp { imm }) => self.round16 = Some((imm >> 2 & 3) as u8),
            (
                "s_setreg_imm32_b32" | "s_setreg_b32",
                Fields::Sop { src, imm: Some(h), .. },
            ) => {
                let Some(bits) = mode_bits(*h) else { return self };
                let literal = match src.first() {
                    Some(&Operand::Literal(x)) => Some(x),
                    _ => None,
                };
                if bits.start < 4 && bits.end > 2 {
                    self.round16 = if bits.start <= 2 && bits.end >= 4 {
                        literal.map(|x| (x >> (2 - bits.start) & 3) as u8)
                    } else {
                        None
                    };
                }
                if bits.contains(&MODE_IEEE) {
                    self.ieee = literal
                        .map_or(IeeeMode::Runtime, |x| IeeeMode::Fixed(x >> (MODE_IEEE - bits.start) & 1 != 0));
                }
            }
            _ => {}
        }
        self
    }

    fn join(self, other: Self) -> Self {
        Self {
            round16: if self.round16 == other.round16 { self.round16 } else { None },
            ieee: self.ieee.join(other.ieee),
        }
    }
}

/// The MODE fields at each block's entry. Different known IEEE values are joined at
/// runtime. A path with unknown initial mode cannot supply that value.
fn float_modes(p: &Program) -> Vec<FloatMode> {
    // None: not reached yet.
    let mut entry = vec![None; p.blocks.len()];
    entry[0] = Some(FloatMode::INITIAL);
    let order = crate::ir::reverse_postorder(&p.blocks);
    loop {
        let mut changed = false;
        for &b in &order {
            let Some(mut m) = entry[b] else { continue };
            for inst in &p.blocks[b].insts {
                m = m.after(inst);
            }
            for s in p.blocks[b].exit.successors() {
                let new = Some(entry[s].map_or(m, |old| old.join(m)));
                if entry[s] != new {
                    entry[s] = new;
                    changed = true;
                }
            }
        }
        if !changed {
            return entry.into_iter().map(Option::unwrap_or_default).collect();
        }
    }
}

#[derive(Default)]
struct IeeeUses {
    /// Values that need a DXIL representation, including incoming phi values.
    runtime: HashSet<Value>,
    /// Runtime consumers and observed reads of a statically known bit.
    reads: HashSet<Site>,
    /// Whether graphics stages can retry without needing a MODE value for MED3.
    runtime_med3: bool,
}

impl IeeeUses {
    fn find(
        p: &Program,
        entry: &[FloatMode],
        phi_at: &FxHashMap<Value, (usize, usize)>,
        readers: &Readers,
        enable_runtime_med3: bool,
    ) -> Self {
        let mut result = Self::default();
        let mut pending = Vec::new();
        for (b, (block, mut mode)) in p.blocks.iter().zip(entry.iter().copied()).enumerate() {
            for (i, inst) in block.insts.iter().enumerate() {
                if let Some(value) = inst.read(Reg::ModeIeee)
                    && inst.writes.iter().any(|&(_, v)| readers.has_read(v))
                {
                    let readback = inst.name() == "s_getreg_b32";
                    match mode.ieee {
                        IeeeMode::Runtime if readback || enable_runtime_med3 => {
                            pending.push(value);
                            result.reads.insert((b, i));
                            result.runtime_med3 |= !readback;
                        }
                        IeeeMode::Fixed(_) if readback => {
                            result.reads.insert((b, i));
                        }
                        _ => {}
                    }
                }
                mode = mode.after(inst);
            }
        }
        while let Some(value) = pending.pop() {
            if result.runtime.insert(value)
                && let Some(&(b, i)) = phi_at.get(&value)
            {
                pending.extend(&p.blocks[b].phis[i].args);
            }
        }
        result
    }
}

/// Branches whose host lanes may part. MODE is the guest wave's own bit, so these branches
/// must keep the wave together even when they only select a source of a later MODE write.
pub(super) fn ieee_lane_branches(st: &Structured) -> impl Iterator<Item = usize> + '_ {
    st.exits.iter().enumerate().filter_map(|(b, exit)| {
        let LaneExit::Branch { when, .. } = *exit else { return None };
        is_lane_branch(st, b, when).then_some(b)
    })
}

pub(super) const IEEE_WAVE: Why = "MODE.IEEE without full guest-wave control flow";

/// What a thread knows behind a branch a stripped form left out ([`Lower::gone`]).
#[derive(Debug, Clone, Copy)]
struct Gone {
    /// No lane of the wave (the host wave, or every wave of the group) was left in EXEC
    /// at the branch, and that some was.
    gone: V,
    live: V,
    /// This lane was not in EXEC at the branch (or at one around it), and that it was.
    leaves: V,
    stays: V,
    /// The branch is an early-out and a gone wave ended there, as on the console: behind
    /// it the wave is never gone, and nothing needs keeping from it.
    ended: bool,
}

/// A run of memory loads in a region a stripped form's branch would have skipped
/// ([`Lower::gone`]): lowered into a block of their own that a wave with no lane left
/// does not enter.
struct Span {
    /// The block that branches around the loads, and where both ways join.
    head: usize,
    join: usize,
    /// What the loads wrote, with what a wave that did not run them holds instead: the
    /// register's old value for a VGPR (its lanes keep it), zero for a scalar.
    written: Vec<(Value, V)>,
}

/// Iterations after which a loop is left (per entry into it), unless
/// [`super::loop_limit`] says otherwise. The console runs a loop as long as
/// its data says; data the host has not mirrored yet (a null view reads
/// zeros) can make that four billion iterations, which hangs the host GPU
/// until the driver resets it. A lane that reaches the limit leaves the
/// program as killed (a pixel discards).
// shortcut: a genuine loop of more iterations than this is cut short too.
pub(super) const LOOP_LIMIT: u32 = 1 << 20;

/// Lane masks read as numbers (`s_bcnt1`, `s_ff1`, `v_mbcnt`, scalar
/// compares, bit tests) are ballots of the lanes' booleans, taken where the
/// mask is written: structurisation's `active` masks hold only lanes that
/// reach that block, so the ballot misses none.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum MaskData {
    /// Compute: host lane n is console lane n (the program declares the
    /// console's wave size), so ballots are the console's masks bit for bit
    /// and any use is exact.
    Console,
    /// Pixel and vertex programs: ballots over the host's wave, whatever its
    /// size. Only uses that mean the same on any wave are allowed: counts,
    /// the first lane, the count below a lane, equality (the HLSL wave
    /// operations the console compiler expands). Lanes taken out of a mask
    /// are host lanes (`s_ff1`, then `v_readlane` at a computed lane). The
    /// lane's own number (`v_mbcnt` of all lanes) stays in the console's wave:
    /// a wave32 program counts 0 to 31, and the host may run it in waves of 64
    /// (RADV does with pixel programs, and neither a pixel nor a vertex
    /// program can declare its wave size), which are then two of its waves.
    Host,
    /// Mesh programs: their lanes and waves (LDS per console wave) are the
    /// console's but no host wave size can be declared.
    None,
}

/// What a value holding a lane mask read as a number stops with.
pub(super) const LANE_MASK: Why = "a lane mask read as data";
/// A mask with lanes outside EXEC where it is written, read as a number where the lanes that
/// run that block are not all of the wave.
pub(super) const MASK_ELSEWHERE: Why = "a lane mask holding lanes elsewhere read as data";

/// Instructions that read a lane mask (not EXEC implicitly, not a lane's
/// bit) as a number.
/// Per IR block: every lane of the wave that started the program runs it – no per-lane branch
/// separates it from the entry (it lies in no lane branch's region: the blocks reachable from
/// the branch that do not post-dominate it). None with an indirect exit (not followed).
pub(super) fn all_lane_blocks(st: &Structured) -> Option<Vec<bool>> {
    let n = st.exits.len();
    let mut all = vec![true; n];
    for (_, region) in lane_regions(st)? {
        for b in (0..n).filter(|&b| region[b]) {
            all[b] = false;
        }
    }
    Some(all)
}

/// Every per-lane branch (by its block) with its region: the blocks reachable from it that do
/// not post-dominate it, which only some lanes run. Not the branches the wave takes together
/// ([`Structured::wide`]), nor those on scalar conditions. None with an indirect exit.
pub(super) fn lane_regions(st: &Structured) -> Option<Vec<(usize, Vec<bool>)>> {
    branch_regions(st, false)
}

fn is_lane_branch(st: &Structured, b: usize, when: Bool) -> bool {
    !st.wide.contains(&b) && st.bools.support(when).iter().any(|a| !matches!(a, Atom::Uniform(_)))
}

/// [`lane_regions`]; with `every`, of every branch (a wave-wide or uniform one too).
pub(super) fn branch_regions(st: &Structured, every: bool) -> Option<Vec<(usize, Vec<bool>)>> {
    let n = st.exits.len();
    let mut succ: Vec<([usize; 2], u8)> = vec![([0, 0], 0); n];
    let mut branches: Vec<usize> = Vec::new();
    for (b, e) in st.exits.iter().enumerate() {
        match *e {
            LaneExit::Jump(t) => succ[b] = ([t, 0], 1),
            LaneExit::Branch { taken, not_taken, when } => {
                succ[b] = ([taken, not_taken], 2);
                if every || is_lane_branch(st, b, when) {
                    branches.push(b);
                }
            }
            LaneExit::End => {}
            LaneExit::Indirect => return None,
        }
    }
    if branches.is_empty() {
        return Some(Vec::new());
    }
    // post-dominators (flat bitset: n * words u64s, zero allocations inside fixed-point loop)
    let words = n.div_ceil(64);
    let mut pdom = vec![u64::MAX; n * words];
    for b in 0..n {
        if succ[b].1 == 0 {
            let row = &mut pdom[b * words..(b + 1) * words];
            row.fill(0);
            row[b / 64] = 1u64 << (b % 64);
        }
    }
    let mut scratch = vec![0u64; words];
    let mut changed = true;
    while changed {
        changed = false;
        for b in (0..n).rev() {
            let (ts, cnt) = succ[b];
            if cnt == 0 {
                continue;
            }
            let t0 = ts[0] * words;
            scratch.copy_from_slice(&pdom[t0..t0 + words]);
            if cnt == 2 {
                let t1 = ts[1] * words;
                for w in 0..words {
                    scratch[w] &= pdom[t1 + w];
                }
            }
            scratch[b / 64] |= 1u64 << (b % 64);
            let row = &mut pdom[b * words..(b + 1) * words];
            if row != scratch.as_slice() {
                row.copy_from_slice(&scratch);
                changed = true;
            }
        }
    }
    let own = CONSOLE_BRANCHES.get();
    let mut regions = Vec::with_capacity(branches.len());
    let mut stack: Vec<usize> = Vec::new();
    for d in branches {
        let e = st.exits[d];
        // blocks reachable from the lane branch that do not post-dominate it
        let mut seen = vec![false; n];
        stack.clear();
        let (ds, dcnt) = succ[d];
        stack.extend_from_slice(&ds[..dcnt as usize]);
        let d_row = d * words;
        while let Some(b) = stack.pop() {
            if seen[b] || !(own && b == d) && (pdom[d_row + b / 64] >> (b % 64)) & 1 == 1 {
                continue;
            }
            seen[b] = true;
            let (bs, bcnt) = succ[b];
            stack.extend_from_slice(&bs[..bcnt as usize]);
        }
        // [`with_console_branches`]: a branch that is reached again that way closes a loop the
        // lanes go around on their own, so after the first round its own block holds only the
        // lanes still going around. What else is not whole depends on the side the console's
        // wave takes as soon as one lane asks for it ([`Structured::wave_any`]), carrying the
        // other lanes along masked. If that side stays in the loop (a loop each lane leaves on
        // its own), the lanes that left wait where the loop ends and the wave arrives there
        // whole, once. If it is the side that leaves the loop (lanes that step out and come
        // back: a `continue` with work, a `break` that may yet return), the console runs that
        // side's blocks once per round with every lane, but here only the lanes that asked
        // come, each in its own round: those blocks, as far as they lead back to the
        // branch, are not whole either.
        if own && seen[d] {
            seen[d] = true;
            let reach = |from: usize, inside: Option<&[bool]>, back: bool| {
                let mut r = vec![false; n];
                let mut stack = vec![from];
                while let Some(b) = stack.pop() {
                    if std::mem::replace(&mut r[b], true) || inside.is_some_and(|i| !i[b]) {
                        continue;
                    }
                    if back {
                        stack.extend((0..n).filter(|&q| {
                            let (qs, qcnt) = succ[q];
                            qs[..qcnt as usize].contains(&b)
                        }));
                    } else {
                        let (bs, bcnt) = succ[b];
                        stack.extend_from_slice(&bs[..bcnt as usize]);
                    }
                }
                r
            };
            let LaneExit::Branch { taken, not_taken, .. } = e else { unreachable!() };
            let sides = match st.wave_any.get(d).copied().flatten() {
                Some(true) => vec![taken],
                Some(false) => vec![not_taken],
                None => vec![taken, not_taken],
            };
            let before = reach(d, None, true);
            for side in sides {
                if seen[side] && reach(side, Some(&seen), false)[d] {
                    continue; // the wave's side is the loop itself
                }
                let after = reach(side, None, false);
                for b in 0..n {
                    seen[b] |= after[b] && before[b];
                }
            }
        }
        regions.push((d, seen));
    }
    Some(regions)
}

struct MeshUniformCtx<'a> {
    p: &'a Program,
    st: &'a Structured,
    res: &'a Resources,
    bad: &'a HashMap<Value, Why>,
    fixed: &'a Fixed<'a>,
    index: &'a [usize],
    io_inputs: HashMap<Value, Input>,
    prog_inputs: HashMap<Value, Reg>,
    all_branches: Vec<(usize, Vec<bool>)>,
}

#[derive(Default)]
struct MeshUniformMemo {
    vals: HashMap<Value, bool>,
    bools: HashMap<Bool, bool>,
    branches: HashMap<usize, bool>,
    visiting_val: HashSet<Value>,
    visiting_bool: HashSet<Bool>,
    visiting_branch: HashSet<usize>,
}

fn operand_is_group_uniform(
    ctx: &MeshUniformCtx<'_>,
    inst: &Inst,
    op: &Operand,
    memo: &mut MeshUniformMemo,
    depth: u32,
) -> (bool, bool) {
    match *op {
        Operand::Const(251 | 252) => (false, false), // VCCZ / EXECZ
        Operand::Const(253) => match inst.read(Reg::Scc) {
            Some(rv) => value_is_group_uniform(ctx, rv, memo, depth),
            None => (false, false),
        },
        Operand::Const(_) | Operand::Literal(_) => (true, false),
        Operand::Scalar { code: NULL, .. } => (true, false),
        Operand::Scalar { code, dwords } => {
            if code == EXEC
                || code == EXEC + 1
                || code == crate::ir::VCC
                || code == crate::ir::VCC + 1
            {
                return (false, false);
            }
            let mut cyclic = false;
            for k in 0..dwords {
                let Some(rv) = inst.read(Reg::S(code + k)) else {
                    return (false, false);
                };
                let (ok, cyc) = value_is_group_uniform(ctx, rv, memo, depth);
                if !ok {
                    return (false, false);
                }
                cyclic |= cyc;
            }
            (true, cyclic)
        }
        Operand::Vector { reg, dwords } => {
            let mut cyclic = false;
            for k in 0..dwords {
                let Some(rv) = inst.read(Reg::V(reg + k)) else {
                    return (false, false);
                };
                let (ok, cyc) = value_is_group_uniform(ctx, rv, memo, depth);
                if !ok {
                    return (false, false);
                }
                cyclic |= cyc;
            }
            (true, cyclic)
        }
        _ => (false, false),
    }
}

fn mask_op_is_group_uniform(
    ctx: &MeshUniformCtx<'_>,
    inst: &Inst,
    op: &Operand,
    memo: &mut MeshUniformMemo,
    depth: u32,
) -> (bool, bool) {
    let Operand::Scalar { code, .. } = *op else {
        return (false, false);
    };
    let Some(mask_v) = inst.read(Reg::S(code)) else {
        return (false, false);
    };
    let Some(&mask_b) = ctx.st.masks.get(&mask_v) else {
        return (false, false);
    };
    bool_is_group_uniform(ctx, mask_b, memo, depth)
}

fn lane_cmp_is_group_uniform(
    ctx: &MeshUniformCtx<'_>,
    v: Value,
    memo: &mut MeshUniformMemo,
    depth: u32,
) -> (bool, bool) {
    if depth == 0 || ctx.bad.contains_key(&v) {
        return (false, false);
    }
    let Some(&db) = ctx.fixed.def_block.get(&v) else {
        return (false, false);
    };
    let Some((di, inst)) = ctx.p.blocks[db]
        .insts
        .iter()
        .enumerate()
        .find(|(_, inst)| inst.writes.iter().any(|w| w.1 == v))
    else {
        return (false, false);
    };
    let Fields::Valu(valu) = &inst.fields else {
        return (false, false);
    };
    let name = inst.name();
    if valu.dpp.is_some()
        || valu.sdwa.is_some()
        || !(name.starts_with("v_cmp_") || name.contains("_co_"))
        || name.starts_with("v_cmpx")
    {
        return (false, false);
    }
    let mut cyclic = false;
    if let Some(g) = ctx.st.guards[db][di] {
        let (ok, cyc) = bool_is_group_uniform(ctx, g, memo, depth - 1);
        if !ok {
            return (false, false);
        }
        cyclic |= cyc;
    }
    let carry_in = name.contains("_co_ci_");
    for (idx, op) in valu.src.iter().enumerate() {
        let (ok, cyc) = if carry_in && idx == 2 {
            mask_op_is_group_uniform(ctx, inst, op, memo, depth - 1)
        } else {
            operand_is_group_uniform(ctx, inst, op, memo, depth - 1)
        };
        if !ok {
            return (false, false);
        }
        cyclic |= cyc;
    }
    (true, cyclic)
}

fn bool_is_group_uniform(
    ctx: &MeshUniformCtx<'_>,
    b: Bool,
    memo: &mut MeshUniformMemo,
    depth: u32,
) -> (bool, bool) {
    if b == Bool::FALSE || b == Bool::TRUE {
        return (true, false);
    }
    if depth == 0 {
        return (false, false);
    }
    if let Some(&cached) = memo.bools.get(&b) {
        return (cached, false);
    }
    if !memo.visiting_bool.insert(b) {
        return (true, true);
    }
    let mut ok = true;
    let mut cyclic = false;
    for atom in ctx.st.bools.support(b) {
        let (a_ok, a_cyc) = match atom {
            Atom::Uniform(u) => value_is_group_uniform(ctx, u, memo, depth - 1),
            Atom::Lane(lv) => lane_cmp_is_group_uniform(ctx, lv, memo, depth - 1),
            Atom::Phi(pv) => {
                if let (Some(&(pb, _)), Some(edges)) =
                    (ctx.fixed.phi_at.get(&pv), ctx.st.phi_masks.get(&pv))
                {
                    let mut p_ok = true;
                    let mut p_cyc = false;
                    for (d, reg) in &ctx.all_branches {
                        let controls = reg[pb]
                            || ctx.p.blocks[pb]
                                .preds
                                .iter()
                                .any(|&q| ctx.index[q] != usize::MAX && reg[q]);
                        if controls {
                            let (b_ok, b_cyc) = branch_is_group_uniform(ctx, *d, memo, depth - 1);
                            if !b_ok {
                                p_ok = false;
                                break;
                            }
                            p_cyc |= b_cyc;
                        }
                    }
                    if p_ok {
                        for (&eb, &q) in edges.iter().zip(&ctx.p.blocks[pb].preds) {
                            if ctx.index[q] == usize::MAX {
                                continue;
                            }
                            let (e_ok, e_cyc) = bool_is_group_uniform(ctx, eb, memo, depth - 1);
                            if !e_ok {
                                p_ok = false;
                                break;
                            }
                            p_cyc |= e_cyc;
                        }
                    }
                    (p_ok, p_cyc)
                } else {
                    (false, false)
                }
            }
            Atom::Quad(_) | Atom::QuadLive(_) | Atom::Opaque(..) | Atom::Constant(_) => {
                (false, false)
            }
        };
        if !a_ok {
            ok = false;
            break;
        }
        cyclic |= a_cyc;
    }
    memo.visiting_bool.remove(&b);
    if !ok || !cyclic {
        memo.bools.insert(b, ok);
    }
    (ok, cyclic)
}

fn value_is_group_uniform(
    ctx: &MeshUniformCtx<'_>,
    v: Value,
    memo: &mut MeshUniformMemo,
    depth: u32,
) -> (bool, bool) {
    if depth == 0 {
        return (false, false);
    }
    if ctx.bad.contains_key(&v)
        || ctx.st.masks.contains_key(&v)
        || ctx.st.highs.contains_key(&v)
    {
        return (false, false);
    }
    if let Some(&cached) = memo.vals.get(&v) {
        return (cached, false);
    }
    if !memo.visiting_val.insert(v) {
        return (true, true);
    }
    let (ok, cyclic) = if let Some(&reg) = ctx.prog_inputs.get(&v) {
        let is_unif = match (reg, ctx.io_inputs.get(&v)) {
            (Reg::S(c), None | Some(Input::GroupId(_)))
                if c != EXEC
                    && c != EXEC + 1
                    && c != crate::ir::VCC
                    && c != crate::ir::VCC + 1 =>
            {
                true
            }
            // MeshGroup (`v5`) is `groupId.x * mesh_stride`; uninitialized VGPRs lower to `0`.
            (Reg::V(_), None | Some(Input::MeshGroup)) => true,
            _ => false,
        };
        (is_unif, false)
    } else if let Some(&(pb, pi)) = ctx.fixed.phi_at.get(&v) {
        let phi = &ctx.p.blocks[pb].phis[pi];
        let reg_ok = matches!(
            phi.reg,
            Reg::Scc
                | Reg::V(_)
                | Reg::S(0..=105)
                | Reg::S(108..=123)
                | Reg::S(crate::ir::M0)
                | Reg::S(crate::ir::PARKED..=u8::MAX)
        );
        let mut p_ok = reg_ok;
        let mut p_cyc = false;
        if p_ok {
            for (d, reg) in &ctx.all_branches {
                let controls = reg[pb]
                    || ctx.p.blocks[pb]
                        .preds
                        .iter()
                        .any(|&q| ctx.index[q] != usize::MAX && reg[q]);
                if controls {
                    let (b_ok, b_cyc) = branch_is_group_uniform(ctx, *d, memo, depth - 1);
                    if !b_ok {
                        p_ok = false;
                        break;
                    }
                    p_cyc |= b_cyc;
                }
            }
        }
        if p_ok {
            for (&a, &q) in phi.args.iter().zip(&ctx.p.blocks[pb].preds) {
                if ctx.index[q] == usize::MAX {
                    continue;
                }
                let (a_ok, a_cyc) = value_is_group_uniform(ctx, a, memo, depth - 1);
                if !a_ok {
                    p_ok = false;
                    break;
                }
                p_cyc |= a_cyc;
            }
        }
        (p_ok, p_cyc)
    } else if let Some(&db) = ctx.fixed.def_block.get(&v) {
        if let Some((di, inst)) = ctx.p.blocks[db]
            .insts
            .iter()
            .enumerate()
            .find(|(_, inst)| inst.writes.iter().any(|w| w.1 == v))
        {
            let name = inst.name();
            let reg_ok = inst.writes.iter().any(|&(r, w)| {
                w == v
                    && matches!(
                        r,
                        Reg::Scc
                            | Reg::V(_)
                            | Reg::S(0..=105)
                            | Reg::S(108..=123)
                            | Reg::S(crate::ir::M0)
                            | Reg::S(crate::ir::PARKED..=u8::MAX)
                    )
            });
            let mut i_ok = reg_ok;
            let mut i_cyc = false;
            if i_ok && let Some(g) = ctx.st.guards[db][di] {
                let (g_ok, g_cyc) = bool_is_group_uniform(ctx, g, memo, depth - 1);
                i_ok = g_ok;
                i_cyc |= g_cyc;
            }
            let check_old_dst =
                |memo: &mut MeshUniformMemo, i_ok: &mut bool, i_cyc: &mut bool| {
                    for &(wr, wv) in &inst.writes {
                        if wv == v
                            && matches!(wr, Reg::V(_))
                            && let Some(old) = inst.read(wr)
                        {
                            let (o_ok, o_cyc) = value_is_group_uniform(ctx, old, memo, depth - 1);
                            if !o_ok {
                                *i_ok = false;
                                return;
                            }
                            *i_cyc |= o_cyc;
                        }
                    }
                };
            if i_ok {
                match &inst.fields {
                    Fields::Sop { src, .. } => {
                        if matches!(
                            name,
                            "s_getreg_b32" | "s_memtime" | "s_memrealtime" | "s_getpc_b64"
                        ) || src.iter().any(|o| matches!(*o, Operand::Const(251 | 252)))
                        {
                            i_ok = false;
                        } else {
                            for &(r, rv) in &inst.reads {
                                if matches!(
                                    r,
                                    Reg::V(_)
                                        | Reg::S(EXEC)
                                        | Reg::S(127)
                                        | Reg::S(crate::ir::VCC)
                                        | Reg::S(107)
                                ) {
                                    i_ok = false;
                                    break;
                                }
                                let (r_ok, r_cyc) =
                                    value_is_group_uniform(ctx, rv, memo, depth - 1);
                                if !r_ok {
                                    i_ok = false;
                                    break;
                                }
                                i_cyc |= r_cyc;
                            }
                        }
                    }
                    Fields::Smem { base, soffset, .. } => {
                        if ctx.res.waterfall.loads.contains(&(db, di))
                            || !(name.starts_with("s_load_")
                                || name.starts_with("s_buffer_load_"))
                        {
                            i_ok = false;
                        } else {
                            for op in [base, soffset] {
                                let (o_ok, o_cyc) =
                                    operand_is_group_uniform(ctx, inst, op, memo, depth - 1);
                                if !o_ok {
                                    i_ok = false;
                                    break;
                                }
                                i_cyc |= o_cyc;
                            }
                        }
                    }
                    Fields::Valu(valu) => {
                        if valu.dpp.is_some() || valu.sdwa.is_some() {
                            i_ok = false;
                        } else if name == "v_readfirstlane_b32" {
                            if ctx.res.waterfall.reads.contains(&v) {
                                i_ok = false;
                            } else if let Some(src0) = valu.src.first() {
                                let (o_ok, o_cyc) =
                                    operand_is_group_uniform(ctx, inst, src0, memo, depth - 1);
                                i_ok = o_ok;
                                i_cyc |= o_cyc;
                            } else {
                                i_ok = false;
                            }
                        } else if name == "v_cndmask_b32" || name.contains("_co_ci_") {
                            if valu.src.len() < 3 {
                                i_ok = false;
                            } else {
                                for op in &valu.src[..2] {
                                    let (o_ok, o_cyc) =
                                        operand_is_group_uniform(ctx, inst, op, memo, depth - 1);
                                    if !o_ok {
                                        i_ok = false;
                                        break;
                                    }
                                    i_cyc |= o_cyc;
                                }
                                if i_ok {
                                    let (m_ok, m_cyc) = mask_op_is_group_uniform(
                                        ctx,
                                        inst,
                                        &valu.src[2],
                                        memo,
                                        depth - 1,
                                    );
                                    i_ok = m_ok;
                                    i_cyc |= m_cyc;
                                }
                                if i_ok
                                    && (ctx.st.guards[db][di].is_some()
                                        || super::made::partial(name))
                                {
                                    check_old_dst(memo, &mut i_ok, &mut i_cyc);
                                }
                            }
                        } else if name.starts_with("v_mbcnt")
                            || name.starts_with("v_interp_")
                            || name.starts_with("v_cmpx")
                            || name.contains("lane")
                            || name.contains("movrel")
                            || name.contains("dpp")
                            || name.contains("swizzle")
                            || name.contains("permute")
                            || name.starts_with("v_div_fmas_")
                        {
                            i_ok = false;
                        } else {
                            for op in &valu.src {
                                let (o_ok, o_cyc) =
                                    operand_is_group_uniform(ctx, inst, op, memo, depth - 1);
                                if !o_ok {
                                    i_ok = false;
                                    break;
                                }
                                i_cyc |= o_cyc;
                            }
                            if i_ok
                                && (ctx.st.guards[db][di].is_some()
                                    || super::made::partial(name)
                                    || name.contains("mac_")
                                    || (name.starts_with("v_dot") && name.contains("c_"))
                                    || name == "v_swap_b32")
                            {
                                check_old_dst(memo, &mut i_ok, &mut i_cyc);
                            }
                        }
                    }
                    Fields::Buffer {
                        addr,
                        rsrc,
                        soffset,
                        offen,
                        idxen,
                        lds,
                        tfe,
                        ..
                    } => {
                        if *lds
                            || *tfe
                            || ctx.res.waterfall.loads.contains(&(db, di))
                            || !(name.starts_with("buffer_load_")
                                || name.starts_with("tbuffer_load_"))
                        {
                            i_ok = false;
                        } else {
                            for op in [rsrc, soffset] {
                                let (o_ok, o_cyc) =
                                    operand_is_group_uniform(ctx, inst, op, memo, depth - 1);
                                if !o_ok {
                                    i_ok = false;
                                    break;
                                }
                                i_cyc |= o_cyc;
                            }
                            if i_ok && (*offen || *idxen) {
                                let (o_ok, o_cyc) =
                                    operand_is_group_uniform(ctx, inst, addr, memo, depth - 1);
                                i_ok = o_ok;
                                i_cyc |= o_cyc;
                            }
                            if i_ok
                                && (ctx.st.guards[db][di].is_some()
                                    || super::made::partial(name))
                            {
                                check_old_dst(memo, &mut i_ok, &mut i_cyc);
                            }
                        }
                    }
                    Fields::Flat {
                        addr, saddr, lds, ..
                    } => {
                        if *lds
                            || ctx.res.waterfall.loads.contains(&(db, di))
                            || !name.starts_with("global_load_")
                        {
                            i_ok = false;
                        } else {
                            for op in [addr, saddr].into_iter().flatten() {
                                let (o_ok, o_cyc) =
                                    operand_is_group_uniform(ctx, inst, op, memo, depth - 1);
                                if !o_ok {
                                    i_ok = false;
                                    break;
                                }
                                i_cyc |= o_cyc;
                            }
                            if i_ok
                                && (ctx.st.guards[db][di].is_some()
                                    || super::made::partial(name))
                            {
                                check_old_dst(memo, &mut i_ok, &mut i_cyc);
                            }
                        }
                    }
                    _ => i_ok = false,
                }
            }
            (i_ok, i_cyc)
        } else {
            (false, false)
        }
    } else {
        (false, false)
    };
    memo.visiting_val.remove(&v);
    if !ok || !cyclic {
        memo.vals.insert(v, ok);
    }
    (ok, cyclic)
}

fn branch_is_group_uniform(
    ctx: &MeshUniformCtx<'_>,
    d: usize,
    memo: &mut MeshUniformMemo,
    depth: u32,
) -> (bool, bool) {
    if depth == 0 || ctx.st.wide.contains(&d) {
        return (false, false);
    }
    if let Some(&cached) = memo.branches.get(&d) {
        return (cached, false);
    }
    if !memo.visiting_branch.insert(d) {
        return (true, true);
    }
    let (ok, cyclic) = match ctx.st.exits[d] {
        LaneExit::Branch { when, .. } => bool_is_group_uniform(ctx, when, memo, depth - 1),
        _ => (false, false),
    };
    memo.visiting_branch.remove(&d);
    if !ok || !cyclic {
        memo.branches.insert(d, ok);
    }
    (ok, cyclic)
}

/// Evaluates `b` under a fixed truth assignment `assign` for `atoms`.
fn eval_bool_assign(st: &Structured, b: Bool, atoms: &[Atom], assign: u32) -> bool {
    let mut cur = b;
    loop {
        if cur == Bool::FALSE {
            return false;
        }
        if cur == Bool::TRUE {
            return true;
        }
        let Some((atom, lo, hi)) = st.bools.node(cur) else {
            return false;
        };
        let pos = atoms.iter().position(|&a| a == atom).expect("atom in support");
        cur = if (assign >> pos) & 1 != 0 { hi } else { lo };
    }
}

/// Returns `true` if a mesh shader contains ANY external memory write, atomic,
/// or non-alloc `s_sendmsg` / `s_sendmsghalt` anywhere in the program.
/// (`Fields::Ds` LDS writes are threadgroup-local and discarded on `ret void`.)
fn mesh_has_external_side_effects(p: &Program) -> bool {
    p.blocks.iter().flat_map(|b| &b.insts).any(|inst| {
        let name = inst.name();
        match &inst.fields {
            Fields::Buffer { .. }
            | Fields::Image { .. }
            | Fields::Flat { .. }
            | Fields::Smem { .. } => {
                let is_pure_read_or_cache = name.starts_with("buffer_load")
                    || name.starts_with("tbuffer_load")
                    || name.starts_with("image_load")
                    || name.starts_with("image_sample")
                    || name.starts_with("image_gather")
                    || name.starts_with("image_get")
                    || name.starts_with("image_bvh")
                    || name.starts_with("global_load")
                    || name.starts_with("flat_load")
                    || name.starts_with("scratch_load")
                    || name.starts_with("s_load")
                    || name.starts_with("s_buffer_load")
                    || name.starts_with("s_memtime")
                    || name.starts_with("s_memrealtime")
                    || name.starts_with("s_dcache")
                    || name.starts_with("s_gl1")
                    || name.starts_with("s_atc");
                !is_pure_read_or_cache
                    || name.contains("store")
                    || name.contains("atomic")
                    || name.contains("cmpswap")
            }
            Fields::Sopp { imm } => {
                (name == "s_sendmsg" && (imm & 0xF) != GS_ALLOC_REQ && (imm & 0xF) != 0)
                    || name == "s_sendmsghalt"
            }
            _ => false,
        }
    })
}

const MAX_MESH_CONE_DEPTH: u8 = 8;
const MAX_MESH_CONE_OPS: usize = 16;

struct MeshConeBuilder<'a> {
    p: &'a Program,
    st: &'a Structured,
    res: &'a Resources,
    bad: &'a HashMap<Value, Why>,
    fixed: &'a Fixed<'a>,
    all: &'a [bool],
    exprs: Vec<MeshExprNode>,
    bools: Vec<MeshBoolNode>,
    val_memo: HashMap<Value, usize>,
    bool_memo: HashMap<Bool, usize>,
    atom_memo: HashMap<Atom, usize>,
    visiting: HashSet<Value>,
    ops: usize,
}

impl<'a> MeshConeBuilder<'a> {
    fn new(
        p: &'a Program,
        st: &'a Structured,
        res: &'a Resources,
        bad: &'a HashMap<Value, Why>,
        fixed: &'a Fixed<'a>,
        all: &'a [bool],
    ) -> Self {
        MeshConeBuilder {
            p,
            st,
            res,
            bad,
            fixed,
            all,
            exprs: Vec::new(),
            bools: Vec::new(),
            val_memo: HashMap::new(),
            bool_memo: HashMap::new(),
            atom_memo: HashMap::new(),
            visiting: HashSet::new(),
            ops: 0,
        }
    }

    fn push_expr(&mut self, node: MeshExprNode) -> usize {
        let id = self.exprs.len();
        self.exprs.push(node);
        id
    }

    fn push_bool(&mut self, node: MeshBoolNode) -> usize {
        let id = self.bools.len();
        self.bools.push(node);
        id
    }

    fn def_inst(&self, v: Value) -> Option<(usize, usize, &'a Inst)> {
        if self.fixed.phi_at.contains_key(&v) {
            return None;
        }
        let &b = self.fixed.def_block.get(&v)?;
        self.p.blocks[b]
            .insts
            .iter()
            .enumerate()
            .find(|(_, inst)| inst.writes.iter().any(|w| w.1 == v))
            .map(|(i, inst)| (b, i, inst))
    }

    fn const_op(op: &Operand) -> Option<u32> {
        match *op {
            Operand::Const(k) => crate::resource::inline(k),
            Operand::Literal(lit) => Some(lit),
            Operand::Scalar { code: NULL, .. } => Some(0),
            _ => None,
        }
    }

    fn operand_to_expr(&mut self, inst: &Inst, op: &Operand, depth: u8) -> Option<usize> {
        if let Some(k) = Self::const_op(op) {
            return Some(self.push_expr(MeshExprNode::Const(k)));
        }
        match *op {
            Operand::Scalar { code, .. }
                if code != EXEC
                    && code != EXEC + 1
                    && code != crate::ir::VCC
                    && code != crate::ir::VCC + 1 =>
            {
                let rv = inst.read(Reg::S(code))?;
                self.build_val(rv, depth)
            }
            Operand::Vector { reg, .. } => {
                let rv = inst.read(Reg::V(reg))?;
                self.build_val(rv, depth)
            }
            _ => None,
        }
    }

    fn build_src(&mut self, src: MeshCountSrc) -> Option<usize> {
        match src {
            MeshCountSrc::Const(k) => Some(self.push_expr(MeshExprNode::Const(k))),
            MeshCountSrc::Value(v) => self.build_val(v, 0),
            MeshCountSrc::Packed { m0, shift } => {
                let inner = self.build_val(m0, 0)?;
                Some(self.push_expr(MeshExprNode::Packed { inner, shift }))
            }
        }
    }

    fn build_val(&mut self, v: Value, depth: u8) -> Option<usize> {
        if let Some(&id) = self.val_memo.get(&v) {
            return Some(id);
        }
        if self.bad.contains_key(&v)
            || self.st.masks.contains_key(&v)
            || self.st.highs.contains_key(&v)
        {
            return None;
        }
        if depth < MAX_MESH_CONE_DEPTH
            && self.ops < MAX_MESH_CONE_OPS
            && self.visiting.insert(v)
        {
            let saved_ops = self.ops;
            let expanded = self.try_expand_val(v, depth);
            self.visiting.remove(&v);
            if let Some(id) = expanded {
                self.val_memo.insert(v, id);
                return Some(id);
            }
            self.ops = saved_ops;
        }
        let id = self.push_expr(MeshExprNode::Leaf(v));
        self.val_memo.insert(v, id);
        Some(id)
    }

    fn try_expand_val(&mut self, v: Value, depth: u8) -> Option<usize> {
        let (db, di, inst) = self.def_inst(v)?;
        if self.st.guards[db][di].is_some() {
            return None;
        }
        let is_data_dst = inst.writes.iter().any(|&(r, w)| {
            w == v
                && match r {
                    Reg::V(_) => true,
                    Reg::S(c) => {
                        c != EXEC
                            && c != EXEC + 1
                            && c != crate::ir::VCC
                            && c != crate::ir::VCC + 1
                    }
                    Reg::Scc | Reg::ModeIeee => false,
                }
        });
        if !is_data_dst {
            return None;
        }
        let name = inst.name();
        match &inst.fields {
            Fields::Sop { src, imm, .. } => match name {
                "s_mov_b32" if src.len() == 1 => {
                    self.operand_to_expr(inst, &src[0], depth + 1)
                }
                "s_movk_i32" => {
                    let k = i32::from((*imm)? as i16) as u32;
                    Some(self.push_expr(MeshExprNode::Const(k)))
                }
                "s_addk_i32" if src.len() == 1 => {
                    let k = i32::from((*imm)? as i16) as u32;
                    if self.ops >= MAX_MESH_CONE_OPS {
                        return None;
                    }
                    self.ops += 1;
                    let a = self.operand_to_expr(inst, &src[0], depth + 1)?;
                    let b = self.push_expr(MeshExprNode::Const(k));
                    Some(self.push_expr(MeshExprNode::Bin(Bin::Add, a, b)))
                }
                "s_add_u32" | "s_add_i32" | "s_sub_u32" | "s_sub_i32" | "s_and_b32"
                | "s_or_b32" | "s_xor_b32" | "s_lshl_b32" | "s_lshr_b32" | "s_min_u32"
                | "s_max_u32" | "s_bfe_u32"
                    if src.len() == 2 =>
                {
                    if self.ops >= MAX_MESH_CONE_OPS {
                        return None;
                    }
                    self.ops += 1;
                    let a = self.operand_to_expr(inst, &src[0], depth + 1)?;
                    let b = self.operand_to_expr(inst, &src[1], depth + 1)?;
                    let node = match name {
                        "s_add_u32" | "s_add_i32" => MeshExprNode::Bin(Bin::Add, a, b),
                        "s_sub_u32" | "s_sub_i32" => MeshExprNode::Bin(Bin::Sub, a, b),
                        "s_and_b32" => MeshExprNode::Bin(Bin::And, a, b),
                        "s_or_b32" => MeshExprNode::Bin(Bin::Or, a, b),
                        "s_xor_b32" => MeshExprNode::Bin(Bin::Xor, a, b),
                        "s_lshl_b32" => MeshExprNode::Shift(Bin::Shl, a, b),
                        "s_lshr_b32" => MeshExprNode::Shift(Bin::LShr, a, b),
                        "s_min_u32" => MeshExprNode::MinU32(a, b),
                        "s_max_u32" => MeshExprNode::MaxU32(a, b),
                        "s_bfe_u32" => MeshExprNode::SBfeU32(a, b),
                        _ => unreachable!(),
                    };
                    Some(self.push_expr(node))
                }
                "s_cselect_b32" if src.len() == 2 => {
                    if self.ops >= MAX_MESH_CONE_OPS {
                        return None;
                    }
                    self.ops += 1;
                    let scc_v = inst.read(Reg::Scc)?;
                    let cond = self.build_atom(Atom::Uniform(scc_v), depth + 1)?;
                    let a = self.operand_to_expr(inst, &src[0], depth + 1)?;
                    let b = self.operand_to_expr(inst, &src[1], depth + 1)?;
                    Some(self.push_expr(MeshExprNode::Select(cond, a, b)))
                }
                _ => None,
            },
            Fields::Valu(valu)
                if valu.dpp.is_none()
                    && valu.sdwa.is_none()
                    && valu.abs == 0
                    && valu.neg == 0
                    && !valu.clamp
                    && valu.omod == 0
                    && valu.opsel == 0 =>
            {
                match name {
                    "v_mov_b32" if valu.src.len() == 1 => {
                        self.operand_to_expr(inst, &valu.src[0], depth + 1)
                    }
                    "v_add_nc_u32" | "v_sub_nc_u32" | "v_and_b32" | "v_or_b32"
                    | "v_lshlrev_b32" | "v_lshrrev_b32" | "v_min_u32" | "v_max_u32"
                        if valu.src.len() == 2 =>
                    {
                        if self.ops >= MAX_MESH_CONE_OPS {
                            return None;
                        }
                        self.ops += 1;
                        let a = self.operand_to_expr(inst, &valu.src[0], depth + 1)?;
                        let b = self.operand_to_expr(inst, &valu.src[1], depth + 1)?;
                        let node = match name {
                            "v_add_nc_u32" => MeshExprNode::Bin(Bin::Add, a, b),
                            "v_sub_nc_u32" => MeshExprNode::Bin(Bin::Sub, a, b),
                            "v_and_b32" => MeshExprNode::Bin(Bin::And, a, b),
                            "v_or_b32" => MeshExprNode::Bin(Bin::Or, a, b),
                            "v_lshlrev_b32" => MeshExprNode::Shift(Bin::Shl, b, a),
                            "v_lshrrev_b32" => MeshExprNode::Shift(Bin::LShr, b, a),
                            "v_min_u32" => MeshExprNode::MinU32(a, b),
                            "v_max_u32" => MeshExprNode::MaxU32(a, b),
                            _ => unreachable!(),
                        };
                        Some(self.push_expr(node))
                    }
                    "v_cndmask_b32" if valu.src.len() >= 3 => {
                        if self.ops >= MAX_MESH_CONE_OPS {
                            return None;
                        }
                        self.ops += 1;
                        let Operand::Scalar { code, .. } = valu.src[2] else {
                            return None;
                        };
                        let mask_v = inst.read(Reg::S(code))?;
                        let &mask_b = self.st.masks.get(&mask_v)?;
                        let cond = self.build_bool(mask_b, depth + 1)?;
                        let a = self.operand_to_expr(inst, &valu.src[0], depth + 1)?;
                        let b = self.operand_to_expr(inst, &valu.src[1], depth + 1)?;
                        // `v_cndmask_b32 dst, src0, src1, mask`: `mask ? src1 : src0`.
                        Some(self.push_expr(MeshExprNode::Select(cond, b, a)))
                    }
                    "v_readfirstlane_b32"
                        if self.all[db]
                            && !valu.src.is_empty()
                            && !self.res.waterfall.reads.contains(&v) =>
                    {
                        if self.ops >= MAX_MESH_CONE_OPS {
                            return None;
                        }
                        self.ops += 1;
                        let a = self.operand_to_expr(inst, &valu.src[0], depth + 1)?;
                        Some(self.push_expr(MeshExprNode::ReadFirstLane(a)))
                    }
                    _ => None,
                }
            }
            _ => None,
        }
    }

    fn build_bool(&mut self, b: Bool, depth: u8) -> Option<usize> {
        if b == Bool::FALSE {
            return Some(self.push_bool(MeshBoolNode::Const(false)));
        }
        if b == Bool::TRUE {
            return Some(self.push_bool(MeshBoolNode::Const(true)));
        }
        if let Some(&id) = self.bool_memo.get(&b) {
            return Some(id);
        }
        let (atom, lo, hi) = self.st.bools.node(b)?;
        let cond = self.build_atom(atom, depth)?;
        if (lo, hi) == (Bool::FALSE, Bool::TRUE) {
            self.bool_memo.insert(b, cond);
            return Some(cond);
        }
        if self.ops >= MAX_MESH_CONE_OPS {
            return None;
        }
        self.ops += 1;
        let lo_id = self.build_bool(lo, depth)?;
        let hi_id = self.build_bool(hi, depth)?;
        let id = self.push_bool(MeshBoolNode::Ite(cond, lo_id, hi_id));
        self.bool_memo.insert(b, id);
        Some(id)
    }

    fn build_atom(&mut self, atom: Atom, depth: u8) -> Option<usize> {
        if let Some(&id) = self.atom_memo.get(&atom) {
            return Some(id);
        }
        let id = match atom {
            Atom::Uniform(u) => {
                if self.bad.contains_key(&u) {
                    return None;
                }
                let mut expanded = None;
                if depth < MAX_MESH_CONE_DEPTH
                    && self.ops < MAX_MESH_CONE_OPS
                    && let Some((db, di, inst)) = self.def_inst(u)
                    && self.st.guards[db][di].is_none()
                    && inst.write(Reg::Scc) == Some(u)
                    && let Fields::Sop { src, imm, .. } = &inst.fields
                {
                    let name = inst.name();
                    if let Some(op) = name.strip_prefix("s_cmp_").or(name.strip_prefix("s_cmpk_"))
                        && (op.ends_with("_u32") || op.ends_with("_i32"))
                    {
                        let signed = op.ends_with("_i32");
                        let cmp_pred = match &op[..2] {
                            "eq" => Some(pred::EQ),
                            "lg" => Some(pred::NE),
                            "gt" if signed => Some(pred::SGT),
                            "ge" if signed => Some(pred::SGE),
                            "lt" if signed => Some(pred::SLT),
                            "le" if signed => Some(pred::SLE),
                            "gt" => Some(pred::IUGT),
                            "ge" => Some(pred::IUGE),
                            "lt" => Some(pred::IULT),
                            "le" => Some(pred::IULE),
                            _ => None,
                        };
                        if let Some(p) = cmp_pred {
                            let saved_ops = self.ops;
                            self.ops += 1;
                            let pair = if name.starts_with("s_cmpk_") {
                                if src.len() == 1 {
                                    let b_val = if signed {
                                        i32::from(imm.unwrap_or(0) as i16) as u32
                                    } else {
                                        u32::from(imm.unwrap_or(0))
                                    };
                                    self.operand_to_expr(inst, &src[0], depth + 1).map(|a| {
                                        let b = self.push_expr(MeshExprNode::Const(b_val));
                                        (a, b)
                                    })
                                } else {
                                    None
                                }
                            } else if src.len() == 2 {
                                self.operand_to_expr(inst, &src[0], depth + 1)
                                    .and_then(|a| {
                                        self.operand_to_expr(inst, &src[1], depth + 1)
                                            .map(|b| (a, b))
                                    })
                            } else {
                                None
                            };
                            if let Some((a, b)) = pair {
                                expanded = Some(self.push_bool(MeshBoolNode::Cmp(p, a, b)));
                            } else {
                                self.ops = saved_ops;
                            }
                        }
                    }
                }
                expanded.unwrap_or_else(|| self.push_bool(MeshBoolNode::AtomLeaf(atom)))
            }
            Atom::Lane(lv) => {
                if self.bad.contains_key(&lv) {
                    return None;
                }
                let mut expanded = None;
                if depth < MAX_MESH_CONE_DEPTH
                    && self.ops < MAX_MESH_CONE_OPS
                    && let Some((db, di, inst)) = self.def_inst(lv)
                    && self.st.guards[db][di].is_none()
                    && let Fields::Valu(valu) = &inst.fields
                    && valu.dpp.is_none()
                    && valu.sdwa.is_none()
                    && valu.abs == 0
                    && valu.neg == 0
                    && valu.opsel == 0
                    && valu.src.len() == 2
                    && let Some(rest) = inst.name().strip_prefix("v_cmp_")
                    && let Some((op, ty)) = rest.rsplit_once('_')
                    && matches!(ty, "u32" | "i32")
                {
                    let signed = ty == "i32";
                    let cmp_pred = match op {
                        "eq" => Some(pred::EQ),
                        "ne" | "lg" => Some(pred::NE),
                        "lt" if signed => Some(pred::SLT),
                        "le" if signed => Some(pred::SLE),
                        "gt" if signed => Some(pred::SGT),
                        "ge" if signed => Some(pred::SGE),
                        "lt" => Some(pred::IULT),
                        "le" => Some(pred::IULE),
                        "gt" => Some(pred::IUGT),
                        "ge" => Some(pred::IUGE),
                        _ => None,
                    };
                    if let Some(p) = cmp_pred {
                        let saved_ops = self.ops;
                        self.ops += 1;
                        let pair = self
                            .operand_to_expr(inst, &valu.src[0], depth + 1)
                            .and_then(|a| {
                                self.operand_to_expr(inst, &valu.src[1], depth + 1)
                                    .map(|b| (a, b))
                            });
                        if let Some((a, b)) = pair {
                            expanded = Some(self.push_bool(MeshBoolNode::Cmp(p, a, b)));
                        } else {
                            self.ops = saved_ops;
                        }
                    }
                }
                expanded.unwrap_or_else(|| self.push_bool(MeshBoolNode::AtomLeaf(atom)))
            }
            Atom::Phi(pv) => {
                if self.bad.contains_key(&pv) {
                    return None;
                }
                self.push_bool(MeshBoolNode::AtomLeaf(atom))
            }
            Atom::Constant(_) => self.push_bool(MeshBoolNode::AtomLeaf(atom)),
            Atom::Quad(_) | Atom::QuadLive(_) | Atom::Opaque(..) => return None,
        };
        self.atom_memo.insert(atom, id);
        Some(id)
    }

    fn finish(self, verts: usize, prims: usize, oob: Option<usize>) -> MeshCone {
        let mut seen_e = vec![false; self.exprs.len()];
        let mut seen_b = vec![false; self.bools.len()];
        let mut e_stack = vec![verts, prims];
        let mut b_stack: Vec<usize> = oob.into_iter().collect();
        let mut leaves = Vec::new();
        let mut seen_leaves: HashSet<Value> = HashSet::new();
        let mut push_leaf = |v: Value| {
            if seen_leaves.insert(v) {
                leaves.push(v);
            }
        };
        while !e_stack.is_empty() || !b_stack.is_empty() {
            while let Some(ei) = e_stack.pop() {
                if seen_e[ei] {
                    continue;
                }
                seen_e[ei] = true;
                match self.exprs[ei] {
                    MeshExprNode::Const(_) => {}
                    MeshExprNode::Leaf(v) => push_leaf(v),
                    MeshExprNode::Packed { inner, .. } | MeshExprNode::ReadFirstLane(inner) => {
                        e_stack.push(inner);
                    }
                    MeshExprNode::Bin(_, a, b)
                    | MeshExprNode::Shift(_, a, b)
                    | MeshExprNode::MinU32(a, b)
                    | MeshExprNode::MaxU32(a, b)
                    | MeshExprNode::SBfeU32(a, b) => {
                        e_stack.push(a);
                        e_stack.push(b);
                    }
                    MeshExprNode::Select(c, a, b) => {
                        b_stack.push(c);
                        e_stack.push(a);
                        e_stack.push(b);
                    }
                }
            }
            while let Some(bi) = b_stack.pop() {
                if seen_b[bi] {
                    continue;
                }
                seen_b[bi] = true;
                match self.bools[bi] {
                    MeshBoolNode::Const(_) => {}
                    MeshBoolNode::AtomLeaf(atom) => {
                        for v in atom.values() {
                            push_leaf(v);
                        }
                    }
                    MeshBoolNode::BoolLeaf(b) => {
                        for atom in self.st.bools.support(b) {
                            for v in atom.values() {
                                push_leaf(v);
                            }
                        }
                    }
                    MeshBoolNode::Cmp(_, a, b) => {
                        e_stack.push(a);
                        e_stack.push(b);
                    }
                    MeshBoolNode::Ite(c, lo, hi) => {
                        b_stack.push(c);
                        b_stack.push(lo);
                        b_stack.push(hi);
                    }
                }
            }
        }
        MeshCone {
            exprs: self.exprs,
            bools: self.bools,
            verts,
            prims,
            oob,
            leaves,
        }
    }
}

/// Statically verifies whether a mesh shader qualifies for M1 deferred dynamic
/// `SetMeshOutputCounts(out_v, out_p)` and hoists it to the earliest legal
/// `all_lanes` non-loop, non-branch-region site where its pure count cone is ready.
/// Returns `None` (falling back to static `mesh_prologue`) if ANY guardrail fails.
#[allow(clippy::too_many_arguments)]
fn find_mesh_alloc(
    p: &Program,
    st: &Structured,
    io: &Io,
    res: &Resources,
    bad: &HashMap<Value, Why>,
    fixed: &Fixed<'_>,
    order: &[usize],
    index: &[usize],
    idom: &[usize],
    wave64: bool,
    threads: u32,
    max_primitives: u32,
    lds_dwords: u32,
) -> Option<MeshAllocPlan> {
    if !fixed.left.is_empty() {
        return None;
    }
    let mut alloc_sites = Vec::new();
    let mut end_blocks = Vec::new();
    let mut exp_sites = Vec::new();
    for &b in order {
        if matches!(p.blocks[b].exit, Exit::Indirect)
            || matches!(st.exits[b], LaneExit::Indirect)
        {
            return None;
        }
        if matches!(p.blocks[b].exit, Exit::End) || matches!(st.exits[b], LaneExit::End) {
            end_blocks.push(b);
        }
        for (i, inst) in p.blocks[b].insts.iter().enumerate() {
            if inst.name() == "s_sendmsg"
                && matches!(inst.fields, Fields::Sopp { imm } if imm & 0xF == GS_ALLOC_REQ)
            {
                alloc_sites.push((b, i));
            }
            if matches!(inst.fields, Fields::Exp { .. }) {
                exp_sites.push((b, i));
            }
        }
    }
    // Guardrail 1: require EXACTLY ONE `GS_ALLOC_REQ` and at least one exit.
    let [(alloc_blk, alloc_idx)] = alloc_sites[..] else {
        return None;
    };
    if end_blocks.is_empty() {
        return None;
    }
    let dominates = |a: usize, mut b: usize| -> bool {
        loop {
            if b == a {
                return true;
            }
            if idom[b] == b || idom[b] == usize::MAX {
                return false;
            }
            b = idom[b];
        }
    };
    let alloc_blk_valid = end_blocks.iter().all(|&e| dominates(alloc_blk, e))
        && exp_sites
            .iter()
            .all(|&(eb, ei)| dominates(alloc_blk, eb) && (eb != alloc_blk || ei > alloc_idx));
    let alloc_at = if alloc_blk_valid {
        (alloc_blk, Some(alloc_idx))
    } else {
        let dom = idom[alloc_blk];
        if dom == alloc_blk || dom == usize::MAX {
            return None;
        }
        let dom_valid = end_blocks.iter().all(|&e| dominates(dom, e))
            && exp_sites
                .iter()
                .all(|&(eb, _)| eb != dom && dominates(dom, eb));
        if !dom_valid {
            return None;
        }
        (dom, None)
    };
    let (alloc_site, alloc_before_inst) = alloc_at;
    let in_loop = |target: usize| -> bool {
        let mut seen = vec![false; p.blocks.len()];
        let mut stack = Vec::new();
        let push_succs = |u: usize, stack: &mut Vec<usize>| {
            for s in p.blocks[u].exit.successors() {
                stack.push(s);
            }
            match st.exits[u] {
                LaneExit::Jump(t) => stack.push(t),
                LaneExit::Branch { taken, not_taken, .. } => {
                    stack.push(taken);
                    stack.push(not_taken);
                }
                _ => {}
            }
        };
        push_succs(target, &mut stack);
        while let Some(u) = stack.pop() {
            if u == target {
                return true;
            }
            if seen[u] {
                continue;
            }
            seen[u] = true;
            push_succs(u, &mut stack);
        }
        false
    };
    // Verify `alloc_site` is NOT inside any loop (cannot reach itself).
    if in_loop(alloc_site) {
        return None;
    }
    // Verify `alloc_site` runs unconditionally for every thread in the group.
    let all = fixed.whole_blocks(st)?;
    if !all[alloc_site] {
        return None;
    }
    if let Some(idx) = alloc_before_inst
        && st.guards[alloc_site][idx].is_some()
    {
        return None;
    }
    let all_branches = branch_regions(st, true)?;
    if all_branches.iter().any(|(_, reg)| reg[alloc_site]) {
        return None;
    }
    // Extract `(verts, prims)` from `s_sendmsg(GS_ALLOC_REQ)`'s `m0` input.
    let m0_val = p.blocks[alloc_blk].insts[alloc_idx].read(Reg::S(crate::ir::M0))?;
    let def_inst = |v: Value| -> Option<(usize, usize, &Inst)> {
        if fixed.phi_at.contains_key(&v) {
            return None;
        }
        let &b = fixed.def_block.get(&v)?;
        p.blocks[b]
            .insts
            .iter()
            .enumerate()
            .find(|(_, inst)| inst.writes.iter().any(|w| w.1 == v))
            .map(|(i, inst)| (b, i, inst))
    };
    let const_op = |op: &Operand| -> Option<u32> {
        match op {
            Operand::Const(k) => crate::resource::inline(*k),
            Operand::Literal(lit) => Some(*lit),
            Operand::Scalar { code: NULL, .. } => Some(0),
            _ => None,
        }
    };
    let peel_mov = |mut v: Value| -> MeshCountSrc {
        for _ in 0..4 {
            let Some((_, _, inst)) = def_inst(v) else {
                break;
            };
            match (&inst.fields, inst.name()) {
                (Fields::Sop { src, .. }, "s_mov_b32") if src.len() == 1 => {
                    if let Some(k) = const_op(&src[0]) {
                        return MeshCountSrc::Const(k);
                    }
                    if let Operand::Scalar { code, .. } = src[0]
                        && let Some(prev) = inst.read(Reg::S(code))
                    {
                        v = prev;
                        continue;
                    }
                    break;
                }
                (Fields::Valu(valu), "v_mov_b32")
                    if valu.src.len() == 1 && valu.dpp.is_none() && valu.sdwa.is_none() =>
                {
                    if let Some(k) = const_op(&valu.src[0]) {
                        return MeshCountSrc::Const(k);
                    }
                    match valu.src[0] {
                        Operand::Scalar { code, .. } => {
                            if let Some(prev) = inst.read(Reg::S(code)) {
                                v = prev;
                                continue;
                            }
                        }
                        Operand::Vector { reg, .. } => {
                            if let Some(prev) = inst.read(Reg::V(reg)) {
                                v = prev;
                                continue;
                            }
                        }
                        _ => {}
                    }
                    break;
                }
                (Fields::Sop { imm: Some(k), .. }, "s_movk_i32") => {
                    return MeshCountSrc::Const(i32::from(*k as i16) as u32);
                }
                _ => break,
            }
        }
        MeshCountSrc::Value(v)
    };
    let src_of_op = |inst: &Inst, op: &Operand| -> Option<MeshCountSrc> {
        if let Some(k) = const_op(op) {
            return Some(MeshCountSrc::Const(k));
        }
        match *op {
            Operand::Scalar { code, .. } => inst.read(Reg::S(code)).map(peel_mov),
            Operand::Vector { reg, .. } => inst.read(Reg::V(reg)).map(peel_mov),
            _ => None,
        }
    };
    let extract_shl12 = |src: MeshCountSrc| -> Option<MeshCountSrc> {
        match src {
            MeshCountSrc::Const(k) if k & 0xFFF == 0 => {
                Some(MeshCountSrc::Const((k >> 12) & 0x7FF))
            }
            MeshCountSrc::Value(v) => {
                let (_, _, inst) = def_inst(v)?;
                if inst.name() == "s_lshl_b32"
                    && let Fields::Sop { src: ops, .. } = &inst.fields
                    && ops.len() == 2
                    && const_op(&ops[1]) == Some(12)
                {
                    return src_of_op(inst, &ops[0]);
                }
                None
            }
            MeshCountSrc::Const(_) | MeshCountSrc::Packed { .. } => None,
        }
    };
    let (mut verts, mut prims) = match peel_mov(m0_val) {
        MeshCountSrc::Const(k) => (
            MeshCountSrc::Const(k & 0x7FF),
            MeshCountSrc::Const((k >> 12) & 0x7FF),
        ),
        MeshCountSrc::Value(packed) => {
            let mut decomposed = None;
            if let Some((_, _, inst)) = def_inst(packed) {
                if matches!(inst.name(), "s_or_b32" | "s_add_u32" | "s_add_i32")
                    && let Fields::Sop { src: ops, .. } = &inst.fields
                    && ops.len() == 2
                    && let (Some(a), Some(b)) =
                        (src_of_op(inst, &ops[0]), src_of_op(inst, &ops[1]))
                {
                    if let Some(p_src) = extract_shl12(a) {
                        decomposed = Some((b, p_src));
                    } else if let Some(p_src) = extract_shl12(b) {
                        decomposed = Some((a, p_src));
                    }
                } else if let Some(p_src) = extract_shl12(MeshCountSrc::Value(packed)) {
                    decomposed = Some((MeshCountSrc::Const(0), p_src));
                }
            }
            match decomposed {
                Some(pair) => pair,
                None => (
                    MeshCountSrc::Packed { m0: packed, shift: 0 },
                    MeshCountSrc::Packed { m0: packed, shift: 12 },
                ),
            }
        }
        MeshCountSrc::Packed { .. } => unreachable!(),
    };
    let io_inputs: HashMap<Value, Input> = io.inputs.iter().copied().collect();
    let prog_inputs: HashMap<Value, Reg> = p.inputs.iter().map(|&(r, v)| (v, r)).collect();
    let val_available = |v: Value| -> bool {
        if bad.contains_key(&v) {
            return false;
        }
        if prog_inputs.contains_key(&v) {
            true
        } else if let Some(&db) = fixed.def_block.get(&v) {
            if db != alloc_site {
                dominates(db, alloc_site)
            } else {
                match alloc_before_inst {
                    None => true,
                    Some(idx) => {
                        fixed.phi_at.contains_key(&v)
                            || def_inst(v).is_some_and(|(_, di, _)| di < idx)
                    }
                }
            }
        } else {
            false
        }
    };
    let src_available = |src: MeshCountSrc| -> bool {
        match src {
            MeshCountSrc::Const(_) => true,
            MeshCountSrc::Value(v) | MeshCountSrc::Packed { m0: v, .. } => {
                !st.masks.contains_key(&v) && !st.highs.contains_key(&v) && val_available(v)
            }
        }
    };
    let bool_available = |b: Bool| -> bool {
        st.bools.support(b).iter().all(|atom| match *atom {
            Atom::Uniform(v) | Atom::Lane(v) | Atom::Phi(v) => val_available(v),
            Atom::Constant(_) => true,
            Atom::Quad(_) | Atom::QuadLive(_) | Atom::Opaque(..) => false,
        })
    };
    // Detect Xbox DXC's `oob` `(1, 1)` + null-prim (`0x80000000`) workaround:
    //   v_cndmask_b32 v_x, actual_x, 1, s_oob_mask
    //   v_readfirstlane_b32 s_x, v_x
    // When every `exp prim` is either a provably culled constant (bit 31 set)
    // or provably unreachable under `oob == true`, emitting `(0, 0)` on `oob`
    // is 100% semantically identical and avoids allocating even 1 vert/prim.
    let peel_oob_one = |src: MeshCountSrc| -> Option<(MeshCountSrc, Value)> {
        let MeshCountSrc::Value(sv) = src else {
            return None;
        };
        let (rb, ri, rf) = def_inst(sv)?;
        if rf.name() != "v_readfirstlane_b32" || st.guards[rb][ri].is_some() {
            return None;
        }
        let Fields::Valu(rf_v) = &rf.fields else {
            return None;
        };
        let Some(&Operand::Vector { reg, .. }) = rf_v.src.first() else {
            return None;
        };
        let vv = rf.read(Reg::V(reg))?;
        let (cb, ci, cm) = def_inst(vv)?;
        if cm.name() != "v_cndmask_b32" || st.guards[cb][ci].is_some() {
            return None;
        }
        let Fields::Valu(cm_v) = &cm.fields else {
            return None;
        };
        if cm_v.src.len() < 3 || const_op(&cm_v.src[1]) != Some(1) {
            return None;
        }
        let Operand::Scalar { code, .. } = cm_v.src[2] else {
            return None;
        };
        let mask_v = cm.read(Reg::S(code))?;
        let actual = src_of_op(cm, &cm_v.src[0])?;
        Some((actual, mask_v))
    };
    let is_culled_prim_const = |v: Value| -> bool {
        let Some((_, _, inst)) = def_inst(v) else {
            return false;
        };
        match (&inst.fields, inst.name()) {
            (Fields::Valu(valu), "v_bfrev_b32") if valu.src.len() == 1 => {
                const_op(&valu.src[0]).is_some_and(|k| k.reverse_bits() & 0x8000_0000 != 0)
            }
            (Fields::Valu(valu), "v_mov_b32") if valu.src.len() == 1 => {
                const_op(&valu.src[0]).is_some_and(|k| k & 0x8000_0000 != 0)
            }
            (Fields::Sop { src, .. }, "s_mov_b32") if src.len() == 1 => {
                const_op(&src[0]).is_some_and(|k| k & 0x8000_0000 != 0)
            }
            _ => false,
        }
    };
    let mut oob = None;
    if let (Some((actual_v, m1)), Some((actual_p, m2))) =
        (peel_oob_one(verts), peel_oob_one(prims))
        && m1 == m2
        && let Some(&oob_bool) = st.masks.get(&m1)
        && src_available(actual_v)
        && src_available(actual_p)
        && bool_available(oob_bool)
    {
        let oob_exports_zero = io
            .exports
            .iter()
            .filter(|e| e.target == Target::Primitive)
            .all(|e| {
                if e.values[0].is_some_and(is_culled_prim_const) {
                    return true;
                }
                let (eb, ei) = e.site;
                let mut conds = vec![(st.reach[eb], true), (oob_bool, true)];
                if let Some(g) = st.guards[eb][ei] {
                    conds.push((g, true));
                }
                !st.bools.meet(&conds)
            });
        if oob_exports_zero {
            verts = actual_v;
            prims = actual_p;
            oob = Some(oob_bool);
        }
    }
    if !src_available(verts) || !src_available(prims) || oob.is_some_and(|b| !bool_available(b)) {
        return None;
    }
    // Helper: proves `v` equals `flattenedThreadIdInGroup` (`0..threads - 1`).
    let wave_shift = if wave64 { 6u32 } else { 5u32 };
    let is_wave_idx = |v: Value| -> bool {
        let MeshCountSrc::Value(mut cur) = peel_mov(v) else {
            return false;
        };
        // Optional `s_and_b32(_, mask)` with `mask >= 0xF` after `s_lshr_b32(s3, 24)`.
        if let Some((_, _, inst)) = def_inst(cur)
            && inst.name() == "s_and_b32"
            && let Fields::Sop { src, .. } = &inst.fields
            && src.len() == 2
        {
            let other = if const_op(&src[0]).is_some_and(|m| m & 0xF == 0xF) {
                src_of_op(inst, &src[1])
            } else if const_op(&src[1]).is_some_and(|m| m & 0xF == 0xF) {
                src_of_op(inst, &src[0])
            } else {
                None
            };
            if let Some(MeshCountSrc::Value(nv)) = other {
                cur = nv;
            }
        }
        let Some((_, _, inst)) = def_inst(cur) else {
            return false;
        };
        let Fields::Sop { src, .. } = &inst.fields else {
            return false;
        };
        if src.len() != 2 {
            return false;
        }
        let src0_is_wave_info = matches!(
            src_of_op(inst, &src[0]),
            Some(MeshCountSrc::Value(w)) if io_inputs.get(&w) == Some(&Input::MergedWaveInfo)
        );
        if !src0_is_wave_info {
            return false;
        }
        match inst.name() {
            "s_bfe_u32" => const_op(&src[1])
                .is_some_and(|k| (k & 0x1F) == 24 && ((k >> 16) & 0x7F) >= 4),
            "s_lshr_b32" => const_op(&src[1]) == Some(24),
            _ => false,
        }
    };
    let is_wave_base = |v: Value| -> bool {
        let MeshCountSrc::Value(cur) = peel_mov(v) else {
            return false;
        };
        let Some((_, _, inst)) = def_inst(cur) else {
            return false;
        };
        match (&inst.fields, inst.name()) {
            (Fields::Sop { src, .. }, "s_lshl_b32") if src.len() == 2 => {
                const_op(&src[1]) == Some(wave_shift)
                    && matches!(
                        src_of_op(inst, &src[0]),
                        Some(MeshCountSrc::Value(w)) if is_wave_idx(w)
                    )
            }
            (Fields::Valu(valu), "v_lshlrev_b32")
                if valu.src.len() == 2 && valu.dpp.is_none() && valu.sdwa.is_none() =>
            {
                const_op(&valu.src[0]) == Some(wave_shift)
                    && matches!(
                        src_of_op(inst, &valu.src[1]),
                        Some(MeshCountSrc::Value(w)) if is_wave_idx(w)
                    )
            }
            _ => false,
        }
    };
    // Returns `Some(acc_src)` if `v` is `lane_in_wave + acc_src`.
    let match_lane_plus = |v: Value| -> Option<MeshCountSrc> {
        let MeshCountSrc::Value(cur) = peel_mov(v) else {
            return None;
        };
        let (_, _, inst) = def_inst(cur)?;
        let Fields::Valu(valu) = &inst.fields else {
            return None;
        };
        if valu.dpp.is_some() || valu.sdwa.is_some() || valu.src.len() < 2 {
            return None;
        }
        if wave64 {
            if inst.name() != "v_mbcnt_hi_u32_b32" || const_op(&valu.src[0]) != Some(u32::MAX) {
                return None;
            }
            let MeshCountSrc::Value(lo_v) = src_of_op(inst, &valu.src[1])? else {
                return None;
            };
            let (_, _, lo) = def_inst(lo_v)?;
            let Fields::Valu(lo_valu) = &lo.fields else {
                return None;
            };
            if lo.name() != "v_mbcnt_lo_u32_b32"
                || lo_valu.dpp.is_some()
                || lo_valu.sdwa.is_some()
                || lo_valu.src.len() < 2
                || const_op(&lo_valu.src[0]) != Some(u32::MAX)
            {
                return None;
            }
            src_of_op(lo, &lo_valu.src[1])
        } else {
            if inst.name() != "v_mbcnt_lo_u32_b32" || const_op(&valu.src[0]) != Some(u32::MAX) {
                return None;
            }
            src_of_op(inst, &valu.src[1])
        }
    };
    let is_lane_zero_based = |v: Value| -> bool {
        matches!(match_lane_plus(v), Some(MeshCountSrc::Const(0)))
    };
    let is_mesh_thread = |v: Value| -> bool {
        let MeshCountSrc::Value(cur) = peel_mov(v) else {
            return false;
        };
        // Form B / Form C: `mbcnt(..., wave_base)` or single-wave `mbcnt(..., 0)`.
        if let Some(acc) = match_lane_plus(cur) {
            match acc {
                MeshCountSrc::Const(0) if threads <= (1u32 << wave_shift) => return true,
                MeshCountSrc::Value(w) if is_wave_base(w) => return true,
                _ => {}
            }
        }
        // Form A: `(wave_idx << wave_shift) + lane` or `wave_base + lane`.
        let Some((_, _, inst)) = def_inst(cur) else {
            return false;
        };
        let Fields::Valu(valu) = &inst.fields else {
            return false;
        };
        if valu.dpp.is_some() || valu.sdwa.is_some() {
            return false;
        }
        match inst.name() {
            "v_lshl_add_u32" | "v_lshl_or_b32" if valu.src.len() == 3 => {
                const_op(&valu.src[1]) == Some(wave_shift)
                    && matches!(
                        src_of_op(inst, &valu.src[0]),
                        Some(MeshCountSrc::Value(w)) if is_wave_idx(w)
                    )
                    && matches!(
                        src_of_op(inst, &valu.src[2]),
                        Some(MeshCountSrc::Value(l)) if is_lane_zero_based(l)
                    )
            }
            "v_mad_u32_u24" if valu.src.len() == 3 => {
                let ws = 1u32 << wave_shift;
                let mul_ok = (const_op(&valu.src[1]) == Some(ws)
                    && matches!(
                        src_of_op(inst, &valu.src[0]),
                        Some(MeshCountSrc::Value(w)) if is_wave_idx(w)
                    ))
                    || (const_op(&valu.src[0]) == Some(ws)
                        && matches!(
                            src_of_op(inst, &valu.src[1]),
                            Some(MeshCountSrc::Value(w)) if is_wave_idx(w)
                        ));
                mul_ok
                    && matches!(
                        src_of_op(inst, &valu.src[2]),
                        Some(MeshCountSrc::Value(l)) if is_lane_zero_based(l)
                    )
            }
            "v_add_nc_u32" | "v_or_b32" if valu.src.len() == 2 => {
                matches!(
                    (src_of_op(inst, &valu.src[0]), src_of_op(inst, &valu.src[1])),
                    (Some(MeshCountSrc::Value(a)), Some(MeshCountSrc::Value(b)))
                        if (is_wave_base(a) && is_lane_zero_based(b))
                            || (is_wave_base(b) && is_lane_zero_based(a))
                )
            }
            _ => false,
        }
    };
    let is_thread0_branch = |from: usize, target: usize| -> bool {
        let LaneExit::Branch { when, taken, not_taken } = st.exits[from] else {
            return false;
        };
        if taken == not_taken || (taken != target && not_taken != target) {
            return false;
        }
        let want_when = taken == target;
        let Some((Atom::Lane(cmp_v), lo, hi)) = st.bools.node(when) else {
            return false;
        };
        let want_cmp = match (lo, hi) {
            (Bool::FALSE, Bool::TRUE) => want_when,
            (Bool::TRUE, Bool::FALSE) => !want_when,
            _ => return false,
        };
        let Some((_, _, cmp)) = def_inst(cmp_v) else {
            return false;
        };
        let Fields::Valu(valu) = &cmp.fields else {
            return false;
        };
        if valu.dpp.is_some() || valu.sdwa.is_some() || valu.src.len() != 2 {
            return false;
        }
        let op_ok = match cmp.name() {
            "v_cmpx_eq_u32" | "v_cmpx_eq_i32" | "v_cmp_eq_u32" | "v_cmp_eq_i32" => want_cmp,
            "v_cmpx_ne_u32" | "v_cmpx_ne_i32" | "v_cmp_ne_u32" | "v_cmp_ne_i32" => !want_cmp,
            _ => false,
        };
        if !op_ok {
            return false;
        }
        let check_pair = |a: &Operand, b: &Operand| -> bool {
            const_op(a) == Some(0)
                && matches!(src_of_op(cmp, b), Some(MeshCountSrc::Value(t)) if is_mesh_thread(t))
        };
        check_pair(&valu.src[0], &valu.src[1]) || check_pair(&valu.src[1], &valu.src[0])
    };
    let ctx = MeshUniformCtx {
        p,
        st,
        res,
        bad,
        fixed,
        index,
        io_inputs: io_inputs.clone(),
        prog_inputs: prog_inputs.clone(),
        all_branches,
    };
    let mut memo = MeshUniformMemo::default();
    let check_uniform_src = |src: MeshCountSrc, memo: &mut MeshUniformMemo| -> bool {
        match src {
            MeshCountSrc::Const(_) => true,
            MeshCountSrc::Value(v) | MeshCountSrc::Packed { m0: v, .. } => {
                value_is_group_uniform(&ctx, v, memo, 256).0
            }
        }
    };
    let is_uniform = check_uniform_src(verts, &mut memo)
        && check_uniform_src(prims, &mut memo)
        && oob.is_none_or(|b| bool_is_group_uniform(&ctx, b, &mut memo, 256).0);
    // D3D12 mesh shader group-shared memory limit is 28 KiB (7,168 dwords).
    const MAX_MESH_LDS_DWORDS: u32 = 28 * 1024 / 4;
    let lds_slot = if is_uniform {
        None
    } else if alloc_before_inst.is_none()
        && is_thread0_branch(alloc_site, alloc_blk)
        && lds_dwords.checked_add(2).is_some_and(|n| n <= MAX_MESH_LDS_DWORDS)
    {
        // Non-uniform count cone (e.g. instanced meshlets reading thread-0's
        // `waveReadLaneFirst`), guarded by `tid == 0` into `GS_ALLOC_REQ`:
        // broadcast thread 0's exact `(out_v, out_p)` through 8 bytes of LDS.
        Some(lds_dwords)
    } else {
        return None;
    };
    // Phase B: omit Phase-A `if (flat < out_p) emitIndices(flat, 0, 0, 0)` only
    // when statically proven that every thread `flat < out_p` executes an
    // unguarded `exp prim` after `alloc_site`.
    let prim_src_matches = |cmp: &Inst, op: &Operand, expected: MeshCountSrc| -> bool {
        match (src_of_op(cmp, op), expected) {
            (Some(MeshCountSrc::Const(a)), MeshCountSrc::Const(b)) => a == b,
            (Some(MeshCountSrc::Value(a)), MeshCountSrc::Value(b)) => a == b,
            _ => false,
        }
    };
    let skip_prim_init = lds_slot.is_none()
        && max_primitives <= threads
        && matches!(prims, MeshCountSrc::Value(_) | MeshCountSrc::Const(_))
        && io
            .exports
            .iter()
            .filter(|e| e.target == Target::Primitive)
            .any(|e| {
                let (real_blk, exp_i) = e.site;
                if e.values[0].is_none() || st.guards[real_blk][exp_i].is_some() {
                    return false;
                }
                let chk = idom[real_blk];
                if chk == real_blk
                    || chk == usize::MAX
                    || !all[chk]
                    || !dominates(alloc_site, chk)
                    || !end_blocks.iter().all(|&end| dominates(chk, end))
                    || in_loop(chk)
                    || ctx.all_branches.iter().any(|(_, reg)| reg[chk])
                {
                    return false;
                }
                let LaneExit::Branch { when, taken, not_taken } = st.exits[chk] else {
                    return false;
                };
                if taken == not_taken || (taken != real_blk && not_taken != real_blk) {
                    return false;
                }
                let enter_holds = taken == real_blk;
                let mut atoms = st.bools.support(when);
                if let Some(oob_b) = oob {
                    for a in st.bools.support(oob_b) {
                        if !atoms.contains(&a) {
                            atoms.push(a);
                        }
                    }
                }
                if atoms.len() > 8 {
                    return false;
                }
                // Find an `Atom::Lane(cmp_v)` proving `flat < prims`.
                let found_cmp = atoms.iter().enumerate().find_map(|(pos, &atom)| {
                    let Atom::Lane(cmp_v) = atom else {
                        return None;
                    };
                    let (cmp_b, cmp_i, cmp) = def_inst(cmp_v)?;
                    if st.guards[cmp_b][cmp_i].is_some() {
                        return None;
                    }
                    let Fields::Valu(valu) = &cmp.fields else {
                        return None;
                    };
                    if valu.dpp.is_some() || valu.sdwa.is_some() || valu.src.len() != 2 {
                        return None;
                    }
                    let lt_hold = match cmp.name() {
                        "v_cmp_gt_u32" => {
                            prim_src_matches(cmp, &valu.src[0], prims)
                                && matches!(
                                    src_of_op(cmp, &valu.src[1]),
                                    Some(MeshCountSrc::Value(t)) if is_mesh_thread(t)
                                )
                        }
                        "v_cmp_lt_u32" => {
                            matches!(
                                src_of_op(cmp, &valu.src[0]),
                                Some(MeshCountSrc::Value(t)) if is_mesh_thread(t)
                            ) && prim_src_matches(cmp, &valu.src[1], prims)
                        }
                        _ => false,
                    };
                    if lt_hold {
                        return Some((pos, true));
                    }
                    let ge_hold = match cmp.name() {
                        "v_cmp_le_u32" => {
                            prim_src_matches(cmp, &valu.src[0], prims)
                                && matches!(
                                    src_of_op(cmp, &valu.src[1]),
                                    Some(MeshCountSrc::Value(t)) if is_mesh_thread(t)
                                )
                        }
                        "v_cmp_ge_u32" => {
                            matches!(
                                src_of_op(cmp, &valu.src[0]),
                                Some(MeshCountSrc::Value(t)) if is_mesh_thread(t)
                            ) && prim_src_matches(cmp, &valu.src[1], prims)
                        }
                        _ => false,
                    };
                    ge_hold.then_some((pos, false))
                });
                let Some((cmp_pos, cmp_holds)) = found_cmp else {
                    return false;
                };
                // Exhaustively verify `(flat < prims && !oob) => enter real_blk`.
                let mut any_valid = false;
                for assign in 0..(1u32 << atoms.len()) {
                    let cmp_bit = ((assign >> cmp_pos) & 1) != 0;
                    if cmp_bit != cmp_holds {
                        continue;
                    }
                    if let Some(oob_b) = oob
                        && eval_bool_assign(st, oob_b, &atoms, assign)
                    {
                        continue;
                    }
                    any_valid = true;
                    if eval_bool_assign(st, when, &atoms, assign) != enter_holds {
                        return false;
                    }
                }
                any_valid
            });
    // P4-1: Build bounded pure-cone DAG for `(verts, prims, oob)` (depth <= 8,
    // <= 16 ops) and hoist `setMeshOutputCounts` (+ `lds_slot` broadcast & barrier)
    // to the earliest `all_lanes`, non-loop, non-branch-region block dominating all
    // exports and exits where every leaf of the cone is already defined.
    let mut builder = MeshConeBuilder::new(p, st, res, bad, fixed, all);
    let verts_id = builder.build_src(verts)?;
    let prims_id = builder.build_src(prims)?;
    let oob_id = oob.map(|oob_b| {
        let saved_ops = builder.ops;
        builder.build_bool(oob_b, 0).unwrap_or_else(|| {
            builder.ops = saved_ops;
            builder.push_bool(MeshBoolNode::BoolLeaf(oob_b))
        })
    });
    let cone = builder.finish(verts_id, prims_id, oob_id);
    // Walk up `idom` from `alloc_site` to entry and pick the earliest legal hoist site.
    let mut chain = Vec::new();
    let mut cur_dom = alloc_site;
    loop {
        chain.push(cur_dom);
        if idom[cur_dom] == cur_dom || idom[cur_dom] == usize::MAX {
            break;
        }
        cur_dom = idom[cur_dom];
    }
    let mut hoisted_at = alloc_at;
    for cand in chain.into_iter().rev() {
        if !all[cand]
            || in_loop(cand)
            || ctx.all_branches.iter().any(|(_, reg)| reg[cand])
            || !end_blocks.iter().all(|&e| dominates(cand, e))
        {
            continue;
        }
        let mut ok = true;
        let mut min_idx = 0usize;
        for &lv in &cone.leaves {
            if prog_inputs.contains_key(&lv) {
                continue;
            }
            let Some(&db) = fixed.def_block.get(&lv) else {
                ok = false;
                break;
            };
            if !dominates(db, cand) {
                ok = false;
                break;
            }
            if db == cand && !fixed.phi_at.contains_key(&lv) {
                let Some((_, di, _)) = def_inst(lv) else {
                    ok = false;
                    break;
                };
                min_idx = min_idx.max(di + 1);
            }
        }
        if !ok {
            continue;
        }
        if cand == alloc_site
            && let Some(orig_idx) = alloc_before_inst
            && min_idx > orig_idx
        {
            continue;
        }
        let exp_ok = exp_sites
            .iter()
            .all(|&(eb, ei)| dominates(cand, eb) && (eb != cand || ei >= min_idx));
        if !exp_ok {
            continue;
        }
        hoisted_at = if min_idx < p.blocks[cand].insts.len() {
            (cand, Some(min_idx))
        } else {
            (cand, None)
        };
        break;
    }
    let early_return_empty = !mesh_has_external_side_effects(p);
    Some(MeshAllocPlan {
        alloc_at: hoisted_at,
        cone,
        lds_slot,
        skip_prim_init,
        early_return_empty,
    })
}

/// Per IR block: it ends in a per-lane branch that is reached again from itself by way of
/// blocks only some lanes run ([`lane_regions`]), and the lanes it lets go come together again
/// with those that stay (the branch has a post-dominator) – the test of a loop each lane
/// leaves on its own. Every lane runs such a block once ([`all_lane_blocks`] counts it in),
/// but a further round holds only the lanes still going around: the threads of a group pass
/// through it a different number of times, and all of them run on behind the loop. None with
/// an indirect exit.
pub(super) fn own_loop_tests(st: &Structured) -> Option<Vec<bool>> {
    let n = st.exits.len();
    let succ = |b: usize| -> Vec<usize> {
        match st.exits[b] {
            LaneExit::Jump(t) => vec![t],
            LaneExit::Branch { taken, not_taken, .. } => vec![taken, not_taken],
            LaneExit::End | LaneExit::Indirect => Vec::new(),
        }
    };
    let mut tests = vec![false; n];
    for (d, region) in lane_regions(st)? {
        // what the branch leads to: its region, and the blocks the region ends at
        let next: Vec<usize> = (0..n).filter(|&b| b == d || region[b]).flat_map(succ).collect();
        let again = region[d] || next.contains(&d);
        let rejoin = next.iter().any(|&b| b != d && !region[b]);
        tests[d] = again && rejoin;
    }
    Some(tests)
}

/// Per IR block: the lanes of a quad are in it together, all of them or none, so quad reads
/// there see the whole quad. No per-lane branch whose lanes can differ within a quad
/// separates the block from the entry: branches on uniform conditions, those the wave takes
/// together, and those whose condition is made of whole-quad answers ([`Atom::Quad`],
/// [`Atom::QuadLive`]) do not. A kill's way out ([`Atom::QuadLive`]) is not followed: a
/// quad takes it whole, or no lane does ([`Lower::quad_live`]), so it does not keep the
/// lanes of another branch from meeting again. None with an indirect exit.
pub(super) fn quad_blocks(st: &Structured) -> Option<Vec<bool>> {
    let n = st.exits.len();
    let by_quad = |d: usize, when: Bool| {
        st.wide.contains(&d)
            || st.bools.support(when).iter().all(|a| matches!(a, Atom::Uniform(_) | Atom::Quad(_) | Atom::QuadLive(_)))
    };
    let kill = |when: Bool| st.bools.support(when).iter().any(|a| matches!(a, Atom::QuadLive(_)));
    let mut succ: Vec<Vec<usize>> = vec![Vec::new(); n];
    for (b, e) in st.exits.iter().enumerate() {
        match *e {
            LaneExit::Jump(t) => succ[b].push(t),
            // (the way out of a kill: the side the lanes of a quad without a live lane take)
            LaneExit::Branch { when, taken, not_taken } if by_quad(b, when) && kill(when) => {
                let leaves = |t: usize| matches!(st.exits[t], LaneExit::End);
                match (leaves(taken), leaves(not_taken)) {
                    (true, false) => succ[b].push(not_taken),
                    (false, true) => succ[b].push(taken),
                    _ => succ[b].extend([taken, not_taken]),
                }
            }
            LaneExit::Branch { taken, not_taken, .. } => succ[b].extend([taken, not_taken]),
            LaneExit::End => {}
            LaneExit::Indirect => return None,
        }
    }
    // post-dominators (bitsets; a virtual exit after every End)
    let words = n.div_ceil(64);
    let full = vec![u64::MAX; words];
    let mut pdom: Vec<Vec<u64>> = (0..n)
        .map(|b| {
            let mut v = if succ[b].is_empty() { vec![0; words] } else { full.clone() };
            v[b / 64] |= 1 << (b % 64);
            v
        })
        .collect();
    let mut changed = true;
    while changed {
        changed = false;
        for b in (0..n).rev().filter(|&b| !succ[b].is_empty()) {
            let mut v = full.clone();
            for &t in &succ[b] {
                for w in 0..words {
                    v[w] &= pdom[t][w];
                }
            }
            v[b / 64] |= 1 << (b % 64);
            if v != pdom[b] {
                pdom[b] = v;
                changed = true;
            }
        }
    }
    let mut whole = vec![true; n];
    for (d, e) in st.exits.iter().enumerate() {
        let LaneExit::Branch { when, .. } = *e else { continue };
        if by_quad(d, when) {
            continue;
        }
        // the blocks reachable from the branch that do not post-dominate it
        let mut seen = vec![false; n];
        let mut stack = succ[d].clone();
        while let Some(b) = stack.pop() {
            if seen[b] || pdom[d][b / 64] >> (b % 64) & 1 == 1 {
                continue;
            }
            seen[b] = true;
            stack.extend(succ[b].iter().copied());
        }
        for b in (0..n).filter(|&b| seen[b]) {
            whole[b] = false;
        }
    }
    Some(whole)
}

/// Scalars (SGPR values that are not lane masks, and SCC) written where only some lanes run
/// (in the region of a per-lane branch) and read where the others run too: (code offset of
/// the block that writes, of the block that reads). A thread that was not in the region
/// holds another value there than one that was, where the console has one value for the
/// wave; a wave-wide branch, a scalar branch or an exchange that depends on such a value
/// would not be the same in every thread. None with an indirect exit.
pub(super) fn scalar_escapes(p: &Program, st: &Structured) -> Option<Vec<(usize, usize)>> {
    let is_mask = |v: Value| st.masks.contains_key(&v) || st.highs.contains_key(&v);
    let scalar = |r: Reg, v: Value| match r {
        Reg::S(c) => c != EXEC && c != EXEC + 1 && !is_mask(v),
        Reg::Scc => !st.scc_some.contains_key(&v),
        _ => false,
    };
    let mut def: HashMap<Value, usize> = HashMap::new();
    for (b, block) in p.blocks.iter().enumerate() {
        for phi in &block.phis {
            if scalar(phi.reg, phi.value) {
                def.insert(phi.value, b);
            }
        }
        for inst in &block.insts {
            for &(r, w) in &inst.writes {
                if scalar(r, w) {
                    def.insert(w, b);
                }
            }
        }
    }
    let mut out = Vec::new();
    for (_, region) in lane_regions(st)? {
        let inside = |b: usize| region.get(b).copied().unwrap_or(false);
        for (b, block) in p.blocks.iter().enumerate() {
            if inside(b) {
                continue;
            }
            for phi in &block.phis {
                // (a join outside the region takes what the region's edges bring)
                for &q in &block.preds {
                    if inside(q) && scalar(phi.reg, phi.value) {
                        out.push((p.blocks[q].offset, p.blocks[b].offset));
                    }
                }
            }
            for inst in &block.insts {
                for &(_, v) in &inst.reads {
                    if let Some(&d) = def.get(&v)
                        && inside(d)
                    {
                        out.push((p.blocks[d].offset, p.blocks[b].offset));
                    }
                }
            }
        }
    }
    out.sort_unstable();
    out.dedup();
    Some(out)
}

/// The per-lane branches (by block) whose regions hold a block of `needs` (blocks where two
/// host waves must meet, [`take_needs`]): the ones to take wave-wide
/// ([`crate::structure::structure_wide`]) so that every lane runs those blocks. None if one
/// of them is a branch whose wave-wide meaning is not known ([`Structured::wave_any`]).
pub(super) fn branches_around(st: &Structured, needs: &[usize]) -> Option<Vec<usize>> {
    let mut out = Vec::new();
    for (d, region) in lane_regions(st)? {
        if needs.iter().any(|&b| region.get(b).copied().unwrap_or(false)) {
            st.wave_any.get(d).copied().flatten()?;
            out.push(d);
        }
    }
    Some(out)
}

/// [`branches_around`] for the program being emitted: with `by_hash::ALIKE`, the branches
/// at which lanes may part are those [`super::alike`] finds.
pub(super) fn branches_around_of(
    p: &Program,
    st: &Structured,
    res: &crate::resource::Resources,
    needs: &[usize],
) -> Option<Vec<usize>> {
    if super::by_hash::current_lowering().alike {
        return super::alike::find(p, st, &res.waterfall.reads)?.branches_around(p, st, needs);
    }
    branches_around(st, needs)
}

/// Whether a refusal is of code that needs every lane of the wave where it stands (two host
/// waves meeting there), which the other forms of the program may give it.
pub(super) fn needs_every_lane(what: &str) -> bool {
    what.ends_with("where not every lane runs") || what == MASK_ELSEWHERE
}

thread_local! {
    /// [`with_split_joins`].
    static SPLIT_JOINS: std::cell::Cell<bool> = const { std::cell::Cell::new(false) };
}

/// Runs `f` with a descriptor joined where lanes that took a per-lane branch meet again made
/// each lane's own, a non-uniform handle ([`Lower::split_join`]), not asked of the retry that
/// takes the branch wave-wide: the form after that retry failed. The setting before is back
/// when `f` returns or unwinds (a compile worker that catches a panic goes on with it).
pub(super) fn with_split_joins<T>(f: impl FnOnce() -> T) -> T {
    struct Restore(bool);
    impl Drop for Restore {
        fn drop(&mut self) {
            SPLIT_JOINS.set(self.0);
        }
    }
    let _restore = Restore(SPLIT_JOINS.replace(true));
    f()
}

/// The blocks where the last lowering on this thread wanted every lane and did not have it
/// (its "... where not every lane runs" refusals), which it forgets.
pub(super) fn take_needs() -> Vec<usize> {
    NEEDS.take()
}

thread_local! {
    /// [`take_live_quads`].
    static LIVE_QUADS: std::cell::Cell<[u32; 2]> = const { std::cell::Cell::new([0; 2]) };
}

/// The kills of the lowerings on this thread since the last call whose branch a lane takes
/// by its quad ([`Lower::quad_live`]): those whose quads with no live lane leave there, and
/// those whose lanes all go on (the kill sits where a quad's lanes may be apart).
pub(super) fn take_live_quads() -> [u32; 2] {
    LIVE_QUADS.take()
}

fn need(block: usize) {
    NEEDS.with_borrow_mut(|n| {
        if !n.contains(&block) {
            n.push(block);
        }
    });
}

/// VGPR values that are the same in every lane holding them (`all` is [`all_lane_blocks`]):
/// written by an instruction every arriving lane runs (no guard), lane by lane, from scalars,
/// constants and such values; or loaded from an address made of them. The compiler keeps
/// wave-uniform data in VGPRs and fetches it with `v_readfirstlane`.
/// shortcut: a value joined by a phi counts only where every predecessor is a block all lanes
/// run (no lane branch can have split the arriving lanes); loop-carried values never do.
pub(super) fn lane_uniform(p: &Program, st: &Structured, all: &[bool]) -> HashSet<Value> {
    let is_mask = |v: Value| st.masks.contains_key(&v) || st.highs.contains_key(&v);
    let mut same: HashSet<Value> = HashSet::new();
    for b in crate::ir::reverse_postorder(&p.blocks) {
        let block = &p.blocks[b];
        let whole = block.preds.iter().all(|&q| all.get(q).copied().unwrap_or(false));
        for phi in &block.phis {
            if matches!(phi.reg, Reg::V(_)) && whole && phi.args.iter().all(|a| same.contains(a)) {
                same.insert(phi.value);
            }
        }
        for (i, inst) in block.insts.iter().enumerate() {
            let name = inst.name();
            let ops: Vec<Operand> = match &inst.fields {
                Fields::Valu(v)
                    if v.dpp.is_none()
                        && v.sdwa.is_none()
                        && !name.starts_with("v_mbcnt")
                        && !name.starts_with("v_cmpx")
                        && !name.starts_with("v_div_fmas")
                        && !name.contains("lane") =>
                {
                    let reads_dst = matches!(
                        name,
                        "v_fmac_f32" | "v_mac_f32" | "v_fmac_f16" | "v_mac_f16" | "v_swap_b32" | "v_swap_b16"
                    ) || name.starts_with("v_dot");
                    let mut ops = v.src.clone();
                    if reads_dst && let Some(dst) = v.dst {
                        ops.push(dst);
                    }
                    ops
                }
                _ => continue,
            };
            if st.guards[b][i].is_some() {
                continue; // lanes outside EXEC keep another value
            }
            let alike = ops.iter().all(|op| match *op {
                    Operand::Vector { reg, .. } => {
                        // every dword of the operand the instruction reads from that register on
                        let read: Vec<Value> = inst
                            .reads
                            .iter()
                            .filter(|r| matches!(r.0, Reg::V(x) if x >= reg))
                            .map(|r| r.1)
                            .collect();
                        !read.is_empty() && read.iter().all(|x| same.contains(x))
                    }
                    // a scalar is one value; a lane mask is not, unless a compare of such values made it
                    Operand::Scalar { code, dwords } if code != NULL => {
                        (code..code.saturating_add(dwords)).all(|c| {
                            inst.read(Reg::S(c)).is_none_or(|x| !is_mask(x) || same.contains(&x))
                        })
                    }
                    // VCCZ/EXECZ/SCC/LDS_DIRECT and interpolation attributes are not lane-uniform.
                    Operand::Const(251..=254) | Operand::Attr { .. } => false,
                    _ => true,
                });
            if alike {
                same.extend(inst.writes.iter().filter(|w| w.0 != Reg::Scc).map(|w| w.1));
            }
        }
    }
    same
}

/// VGPR values made of scalars ([`scalar_made`]).
#[derive(Default)]
struct Made {
    /// The instructions and VGPR joins that make such a value.
    makes: HashSet<Value>,
    /// The instructions among them, by site: evaluated once more in every lane, whatever EXEC.
    evals: HashSet<(usize, usize)>,
    /// `v_readfirstlane_b32` sites that read one where the lanes in EXEC hold it.
    reads: HashSet<(usize, usize)>,
}

/// The compiler computes with scalars in VGPRs (a float operation has no scalar form) and
/// takes the result back with `v_readfirstlane_b32`: every lane in EXEC holds the same number,
/// a function of scalars. Two host waves need not exchange such a read (two or four group
/// barriers): each lane computes the number itself, with the operation's operands replaced by
/// the numbers they were made as, whether it is in EXEC or not (a lane outside EXEC keeps
/// its register, which the value proper still says).
///
/// A value is made of scalars when a plain operation (or a buffer load at such an address)
/// writes it from constants, scalars the whole console wave shares, and such values; or a
/// join brings such values over edges the wave takes together (`all`: the blocks every lane
/// runs). An operand, and the read at the end, must stand where the lanes in EXEC all hold
/// the made number: the write was not masked (every lane that passed it has it), or it was
/// masked by an EXEC that holds every lane of the EXEC here and that no block between the
/// two can have changed (`covers`).
/// `shared` are the scalars that are not the wave's: a waterfall loop's first-lane reads and
/// what a loop over a wave OR's own bits keeps per host wave, with all that derives from them.
// shortcut: with no lane in EXEC the console's first-lane read gives lane 0's register, which
// such a lane does not hold as made; the made number is given all the same. The compiler reads
// a first lane only for values it uses under that EXEC.
fn scalar_made(p: &Program, st: &Structured, all: &[bool], per_lane: &[Value]) -> Made {
    const PLAIN: &[&str] = &[
        "v_mov_b32", "v_add_f32", "v_sub_f32", "v_subrev_f32", "v_mul_f32", "v_mul_legacy_f32",
        "v_rcp_f32", "v_rcp_iflag_f32", "v_rsq_f32", "v_sqrt_f32", "v_max_f32", "v_min_f32",
        "v_fma_f32", "v_mad_f32", "v_mad_legacy_f32", "v_cvt_f32_u32", "v_cvt_f32_i32",
        "v_cvt_u32_f32", "v_cvt_i32_f32", "v_add_nc_u32", "v_sub_nc_u32", "v_subrev_nc_u32",
        "v_mul_lo_u32", "v_mul_hi_u32", "v_lshlrev_b32", "v_lshrrev_b32", "v_ashrrev_i32",
        "v_and_b32", "v_or_b32", "v_xor_b32", "v_not_b32", "v_lshl_add_u32", "v_add3_u32",
        "v_min_u32", "v_max_u32", "v_floor_f32", "v_trunc_f32", "v_rndne_f32", "v_ceil_f32",
        "v_cvt_f32_f16", "v_cvt_f32_ubyte0", "v_cvt_f32_ubyte1", "v_cvt_f32_ubyte2",
        "v_cvt_f32_ubyte3", "v_fma_mix_f32",
    ];
    let n = p.blocks.len();
    let is_mask = |v: Value| st.masks.contains_key(&v) || st.highs.contains_key(&v);
    // scalars that derive from a per-lane or per-host-wave scalar (through scalars: what a
    // VGPR or a lane mask gives back to a scalar is a first lane, a lane or a ballot)
    let scalar = |r: Reg| matches!(r, Reg::Scc) || matches!(r, Reg::S(c) if c != EXEC && c != EXEC + 1);
    let mut tainted: HashSet<Value> = per_lane.iter().copied().collect();
    let mut def: HashMap<Value, usize> = HashMap::new();
    for (b, block) in p.blocks.iter().enumerate() {
        def.extend(block.phis.iter().map(|phi| (phi.value, b)));
        def.extend(block.insts.iter().flat_map(|i| i.writes.iter().map(move |w| (w.1, b))));
    }
    let mut changed = !tainted.is_empty();
    while changed {
        changed = false;
        for block in &p.blocks {
            for phi in &block.phis {
                if scalar(phi.reg) && phi.args.iter().any(|a| tainted.contains(a)) {
                    changed |= tainted.insert(phi.value);
                }
            }
            for inst in &block.insts {
                if inst.reads.iter().any(|r| scalar(r.0) && tainted.contains(&r.1)) {
                    for w in inst.writes.iter().filter(|w| scalar(w.0)) {
                        changed |= tainted.insert(w.1);
                    }
                }
            }
        }
    }
    // The blocks that can run after block `from` before one of `walls` runs again (the walls
    // themselves where reached).
    let onward = |from: usize, walls: &[(usize, usize)]| -> Vec<bool> {
        let mut seen = vec![false; n];
        let mut stack = p.blocks[from].exit.successors().to_vec();
        while let Some(x) = stack.pop() {
            if !std::mem::replace(&mut seen[x], true) && !walls.iter().any(|w| w.0 == x) {
                stack.extend(p.blocks[x].exit.successors());
            }
        }
        seen
    };
    // Whether the lanes in EXEC at `at` were in EXEC at each of `sites` (the writes a made
    // value comes from; a lane that holds the value passed the one that wrote it last).
    let bools = std::cell::RefCell::new(st.bools.clone());
    let covers = |sites: &[(usize, usize)], at: (usize, usize)| -> bool {
        let here = st.guards[at.0][at.1];
        sites.iter().all(|&(b, i)| {
            let there = st.guards[b][i];
            let Some(g) = there else {
                return true; // no lane passed that write outside EXEC
            };
            // EXEC here is that EXEC or a part of it (as functions of the lanes' mask bits;
            // what holds in every lane that enters this block counts for the lanes here)
            if there != here
                && !here.is_some_and(|h| bools.borrow_mut().implies(h, g))
                && !bools.borrow_mut().implies(st.reach[at.0], g)
            {
                return false;
            }
            if b == at.0 && i < at.1 {
                return true;
            }
            // That function names the same lanes as it did at the write, unless a value it
            // reads was written anew on the way from that write to here. A way that passes
            // another of the writes does not count: the value is then that one's.
            let after = onward(b, sites);
            st.bools.support(g).iter().all(|a| {
                a.values().all(|v| {
                    def.get(&v).is_none_or(|&d| {
                        !after[d] || !(d == at.0 || !sites.iter().any(|w| w.0 == d) && onward(d, sites)[at.0])
                    })
                })
            })
        })
    };
    let sections: Vec<_> = (0..n).map(|b| super::wave::sections(p, b)).collect();
    let mut sites: HashMap<Value, Vec<(usize, usize)>> = HashMap::new();
    let mut out = Made::default();
    let order = crate::ir::reverse_postorder(&p.blocks);
    let mut changed = true;
    while changed {
        changed = false;
        for &b in &order {
            let block = &p.blocks[b];
            for phi in &block.phis {
                if !matches!(phi.reg, Reg::V(_))
                    || sites.contains_key(&phi.value)
                    || !block.preds.iter().all(|&q| all.get(q).copied().unwrap_or(false))
                    || !phi.args.iter().all(|a| sites.contains_key(a))
                {
                    continue;
                }
                let mut from: Vec<(usize, usize)> = phi.args.iter().flat_map(|a| sites[a].clone()).collect();
                from.sort_unstable();
                from.dedup();
                sites.insert(phi.value, from);
                out.makes.insert(phi.value);
                changed = true;
            }
            for (i, inst) in block.insts.iter().enumerate() {
                let name = inst.name();
                if sections[b].iter().any(|(s, sec)| i > *s && i < sec.end) {
                    continue;
                }
                let made_at = |reg: u8, sites: &HashMap<Value, Vec<(usize, usize)>>, covers: &dyn Fn(&[(usize, usize)], (usize, usize)) -> bool| {
                    inst.read(Reg::V(reg)).is_some_and(|y| sites.get(&y).is_some_and(|s| covers(s, (b, i))))
                };
                if name == "v_readfirstlane_b32" {
                    if let Fields::Valu(v) = &inst.fields
                        && let Some(&Operand::Vector { reg, .. }) = v.src.first()
                        && made_at(reg, &sites, &covers)
                    {
                        changed |= out.reads.insert((b, i));
                    }
                    continue;
                }
                if out.evals.contains(&(b, i)) {
                    continue;
                }
                // (scalars: the wave's own, and no lane mask but EXEC)
                if inst.reads.iter().any(|&(r, x)| scalar(r) && (tainted.contains(&x) || is_mask(x)))
                    || inst.writes.iter().any(|w| !matches!(w.0, Reg::V(_)))
                    || inst.writes.is_empty()
                {
                    continue;
                }
                let ok = match &inst.fields {
                    Fields::Valu(v) => {
                        PLAIN.contains(&name)
                            && v.dpp.is_none()
                            && v.sdwa.is_none()
                            && inst.writes.len() == 1
                            && matches!(v.dst, Some(Operand::Vector { dwords: 1, .. }))
                            && v.src.iter().all(|op| match *op {
                                Operand::Vector { reg, dwords } => dwords == 1 && made_at(reg, &sites, &covers),
                                Operand::Scalar { .. } | Operand::Const(_) | Operand::Literal(_) => true,
                                _ => false,
                            })
                    }
                    Fields::Buffer { addr, soffset, offen, idxen, lds, tfe, .. } => {
                        name.starts_with("buffer_load_")
                            && !lds
                            && !tfe
                            && matches!(soffset, Operand::Scalar { .. } | Operand::Const(_))
                            && match *addr {
                                Operand::Vector { reg, dwords } if *offen || *idxen => {
                                    (0..dwords).all(|k| made_at(reg + k, &sites, &covers))
                                }
                                _ => true,
                            }
                    }
                    Fields::Image { addr, .. } => {
                        matches!(name, "image_load" | "image_load_mip")
                            && addr.iter().all(|op| match *op {
                                Operand::Vector { reg, dwords } => (0..dwords).all(|k| made_at(reg + k, &sites, &covers)),
                                _ => false,
                            })
                    }
                    _ => false,
                };
                if ok {
                    for w in &inst.writes {
                        sites.insert(w.1, vec![(b, i)]);
                        out.makes.insert(w.1);
                    }
                    out.evals.insert((b, i));
                    changed = true;
                }
            }
        }
    }
    out
}

/// What a register value holds, for [`wave_local`].
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Wave {
    /// Nothing that depends on how the threads are divided into waves.
    Plain,
    /// The number of the wave's first lane in a mask (`s_ff1`).
    First,
    /// A reduction over the wave's lanes: a count, a sum, a minimum...
    Total(super::wave::Op),
    /// A count or sum over the lanes below this one.
    Prefix,
    /// Derived from what a first-lane atomic returned: the slots the wave reserved.
    Base,
    /// A mix the idiom does not make.
    Mixed,
}

/// Whether a console wave64 program may run with each host wave as a wave of its own
/// ([`with_local_waves`]): its wave-wide values are used only as the allocation idiom uses
/// them, which does not care how the threads are divided into waves. A first-lane number only
/// picks the first lane; a count or sum only goes into that lane's atomic on a shared counter;
/// a prefix only goes onto the base that atomic returned; the first lane does nothing else.
/// Anything else done with them takes one wave to be the whole thread group (a tile's result,
/// say) and is refused, with the offset and what was found.
/// Lane masks read as numbers by other instructions and lane reads outside whole-wave sections
/// are stopped by the lowering itself.
// shortcut: `v_readfirstlane` of a value that differs between lanes is taken as it is (this
// host wave's first lane), and a guarded write of a plain value over a wave-dependent one is
// the only mix of old and new lanes that is looked at.
pub(super) fn wave_local(p: &Program, st: &Structured) -> Result<(), (usize, &'static str)> {
    use super::wave::{Op, Shape};
    const FIRST: Why = "a wave's first-lane number used as data";
    const TOTAL: Why = "a count or sum over the wave used as data";
    const PREFIX: Why = "a count or sum over the lanes below used without a reserved base";
    const MIXED: Why = "a value that depends on the wave on some paths only";
    const EFFECT: Why = "a write by the wave's first lane other than its reservation";
    // by hash ([`super::by_hash::OWN_BARRIERS`]): the reservation may be on a counter in LDS
    let lds_counter = super::by_hash::current_lowering().own_barriers.is_some();
    fn of(kind: &HashMap<Value, Wave>, v: Option<Value>) -> Wave {
        v.and_then(|v| kind.get(&v).copied()).unwrap_or(Wave::Plain)
    }
    fn put(kind: &mut HashMap<Value, Wave>, v: Value, k: Wave) {
        if k == Wave::Plain {
            kind.remove(&v);
        } else {
            kind.insert(v, k);
        }
    }
    let wild = |k: Wave| !matches!(k, Wave::Plain | Wave::Base);
    let why = |k: Wave| match k {
        Wave::First => FIRST,
        Wave::Total(_) => TOTAL,
        Wave::Prefix => PREFIX,
        _ => MIXED,
    };
    // a mask (by its low dword) under which only a wave's first lane runs
    let first_mask = |firsts: &HashSet<Value>, m: Option<Value>| {
        m.and_then(|m| st.masks.get(&m)).is_some_and(|&b| {
            st.bools
                .support(b)
                .iter()
                .any(|a| matches!(a, Atom::Lane(v) if firsts.contains(v)))
        })
    };
    // One instruction outside a section: the kind of what it writes, and whether it is a
    // first lane's reservation.
    let step = |inst: &Inst, kind: &HashMap<Value, Wave>, firsts: &mut HashSet<Value>| -> Result<(Wave, bool), Why> {
        let name = inst.name();
        let val = |op: &Operand| match *op {
            Operand::Vector { reg, .. } => inst.read(Reg::V(reg)),
            Operand::Scalar { code, .. } if code != NULL => inst.read(Reg::S(code)),
            _ => None,
        };
        let ops: Vec<Operand> = match &inst.fields {
            Fields::Valu(v) => v.src.clone(),
            Fields::Sop { dst, src, .. } => {
                let mut o = src.clone();
                if matches!(name, "s_addk_i32" | "s_mulk_i32") {
                    o.extend(dst.iter().copied());
                }
                o
            }
            Fields::Buffer { data, .. } if name.contains("_atomic_") || name.contains("_store_") => {
                data.iter().copied().collect()
            }
            Fields::Ds { data, .. } if name == "ds_add_rtn_u32" && lds_counter => data.clone(),
            _ => Vec::new(),
        };
        let kinds: Vec<Wave> = ops.iter().map(|o| of(kind, val(o))).collect();
        // Everything else it reads (addresses, descriptors, SCC, the high dwords of wide
        // operands) must not depend on the wave. Not EXEC, and not the old value of a VGPR it
        // writes, which only the lanes outside EXEC keep.
        let named: Vec<Value> = ops.iter().filter_map(&val).collect();
        for &(r, v) in &inst.reads {
            let kept = matches!(r, Reg::V(_)) && inst.writes.iter().any(|w| w.0 == r);
            if matches!(r, Reg::S(c) if c == EXEC || c == EXEC + 1) || kept || named.contains(&v) {
                continue;
            }
            let k = of(kind, Some(v));
            if wild(k) {
                return Err(why(k));
            }
        }
        let w = kinds.iter().copied().find(|&k| wild(k)).unwrap_or(Wave::Mixed);
        let sum = |k: Wave| k == Wave::Total(Op::AddU);
        let is_mask = |o: &Operand| {
            val(o).is_some_and(|v| st.masks.contains_key(&v) || st.highs.contains_key(&v))
        };
        let mut reserved = false;
        let out = match (name, &kinds[..]) {
            ("s_ff1_i32_b64" | "s_ff1_i32_b32", _) if ops.first().is_some_and(is_mask) => Wave::First,
            ("s_bcnt1_i32_b64" | "s_bcnt1_i32_b32", _) if ops.first().is_some_and(is_mask) => {
                Wave::Total(Op::AddU)
            }
            // bits of a mask below the lane; with -1 for the mask, the lane's number
            ("v_mbcnt_lo_u32_b32" | "v_mbcnt_hi_u32_b32", [_, b]) => {
                match (matches!(ops[0], Operand::Scalar { .. }), *b) {
                    (_, Wave::Prefix) | (true, Wave::Plain | Wave::Base) => Wave::Prefix,
                    (false, Wave::Plain | Wave::Base) => Wave::Plain,
                    (_, k) => return Err(why(k)),
                }
            }
            // nothing wave-dependent goes in; what derives from a reserved base stays marked
            _ if !kinds.iter().any(|&k| wild(k)) => {
                let derives = matches!(inst.fields, Fields::Valu(_) | Fields::Sop { .. });
                if derives && kinds.contains(&Wave::Base) { Wave::Base } else { Wave::Plain }
            }
            ("v_mov_b32" | "s_mov_b32", [k]) => *k,
            ("v_cmp_eq_i32" | "v_cmp_eq_u32" | "v_cmpx_eq_i32" | "v_cmpx_eq_u32", [a, b]) => {
                // the lane whose own number is the first lane's
                let lane = match (*a, *b) {
                    (Wave::First, k) if !wild(k) => &ops[1],
                    (k, Wave::First) if !wild(k) => &ops[0],
                    _ => return Err(why(w)),
                };
                if !matches!(lane, Operand::Vector { .. }) {
                    return Err(FIRST);
                }
                let mask = match &inst.fields {
                    _ if name.starts_with("v_cmpx") => inst.write(Reg::S(EXEC)),
                    Fields::Valu(v) => match v.dst {
                        Some(Operand::Scalar { code, .. }) => inst.write(Reg::S(code)),
                        _ => None,
                    },
                    _ => None,
                };
                firsts.extend(mask);
                Wave::Plain
            }
            ("v_add_nc_u32" | "s_add_i32", [a, b]) => match (*a, *b) {
                (Wave::Prefix, Wave::Base) | (Wave::Base, Wave::Prefix) => Wave::Base,
                (Wave::Prefix, Wave::Plain | Wave::Prefix) | (Wave::Plain, Wave::Prefix) => Wave::Prefix,
                (x, y) if sum(x) && sum(y) => x,
                _ => return Err(why(w)),
            },
            ("v_sub_nc_u32" | "s_sub_i32", [a, b]) => match (*a, *b) {
                (Wave::Base, Wave::Prefix) => Wave::Base,
                (Wave::Prefix, Wave::Plain) => Wave::Prefix,
                (Wave::Plain, y) if sum(y) && matches!(ops[0], Operand::Const(128)) => y,
                _ => return Err(why(w)),
            },
            ("s_mul_i32" | "v_mul_lo_u32" | "v_mul_u32_u24", [a, b]) => match (*a, *b) {
                (x, Wave::Plain) | (Wave::Plain, x) if sum(x) || x == Wave::Prefix => x,
                _ => return Err(why(w)),
            },
            ("s_lshl_b32", [x, Wave::Plain]) | ("v_lshlrev_b32", [Wave::Plain, x])
                if sum(*x) || *x == Wave::Prefix =>
            {
                *x
            }
            ("v_lshl_add_u32", [Wave::Prefix, Wave::Plain, c]) if !wild(*c) => {
                if *c == Wave::Base { Wave::Base } else { Wave::Prefix }
            }
            // The multiply and the add above in one instruction: a prefix times a plain size,
            // onto the reserved base or not. The compiler makes it where every lane takes the
            // same number of slots (the first lane reserves count * size, each lane takes
            // base + prefix * size; CS_ScanMip0-3 at 0x6b4 / 0x61c).
            ("v_mad_u32_u24", [Wave::Prefix, Wave::Plain, c] | [Wave::Plain, Wave::Prefix, c]) if !wild(*c) => {
                if *c == Wave::Base { Wave::Base } else { Wave::Prefix }
            }
            // the same on a counter in the group's LDS, which every wave of the group shares
            ("ds_add_rtn_u32", [Wave::Total(Op::AddU)]) if lds_counter => {
                if !first_mask(firsts, inst.read(Reg::S(EXEC))) {
                    return Err(TOTAL);
                }
                reserved = true;
                Wave::Base
            }
            // the reservation: the first lane adds its wave's total to a shared counter
            (_, [Wave::Total(op)]) if name.contains("_atomic_") => {
                let want = match op {
                    Op::AddU => "buffer_atomic_add",
                    Op::MinU => "buffer_atomic_umin",
                    Op::MaxU => "buffer_atomic_umax",
                    Op::MinI => "buffer_atomic_smin",
                    Op::MaxI => "buffer_atomic_smax",
                    Op::Or => "buffer_atomic_or",
                    Op::And => "buffer_atomic_and",
                    Op::Xor => "buffer_atomic_xor",
                    _ => "",
                };
                if name != want || !first_mask(firsts, inst.read(Reg::S(EXEC))) {
                    return Err(TOTAL);
                }
                reserved = true;
                Wave::Base
            }
            _ => return Err(why(w)),
        };
        Ok((out, reserved))
    };
    let sections: Vec<_> = (0..p.blocks.len()).map(|b| super::wave::sections(p, b)).collect();
    let order = crate::ir::reverse_postorder(&p.blocks);
    let pass = |kind: &mut HashMap<Value, Wave>, firsts: &mut HashSet<Value>, check: bool| -> Result<(), (usize, Why)> {
        // Values a guarded write made plain in its own lanes only, with the block and the
        // guard: the lanes outside the guard keep a wave-dependent old value.
        let mut own: HashMap<Value, (usize, Bool)> = HashMap::new();
        for &b in &order {
            let block = &p.blocks[b];
            for phi in &block.phis {
                let mut k = Wave::Plain;
                for (n, &a) in phi.args.iter().enumerate() {
                    let x = of(kind, Some(a));
                    k = match (k, x) {
                        _ if n == 0 => x,
                        (k, x) if k == x => k,
                        (Wave::Plain, m @ (Wave::Base | Wave::Prefix))
                        | (m @ (Wave::Base | Wave::Prefix), Wave::Plain) => m,
                        _ => Wave::Mixed,
                    };
                }
                put(kind, phi.value, k);
            }
            for (i, inst) in block.insts.iter().enumerate() {
                // inside a whole-wave section: what the simulation found each value to be
                if let Some((_, sec)) = sections[b].iter().find(|(s, sec)| i > **s && i < sec.end) {
                    for &(_, w) in &inst.writes {
                        let k = match sec.shapes.get(&w) {
                            None => Wave::Mixed,
                            Some(&Shape::K(_)) => Wave::Plain,
                            Some(&Shape::Value(v)) => of(kind, Some(v)),
                            Some(&Shape::Masked(src, _, _)) => of(kind, Some(src)),
                            Some(&Shape::Active(op, src, mask, _)) => match of(kind, Some(src)) {
                                Wave::Plain | Wave::Base => Wave::Total(op),
                                // the first lane's own sum of a total is that total
                                Wave::Total(o) if o == op && first_mask(firsts, Some(mask)) => Wave::Total(op),
                                _ => Wave::Mixed,
                            },
                            Some(&Shape::Prefix(Op::AddU, src, mask, _, _)) => match of(kind, Some(src)) {
                                Wave::Plain | Wave::Base => Wave::Prefix,
                                Wave::Total(Op::AddU) if first_mask(firsts, Some(mask)) => Wave::Prefix,
                                _ => Wave::Mixed,
                            },
                            Some(_) => Wave::Mixed,
                        };
                        put(kind, w, k);
                    }
                    continue;
                }
                let name = inst.name();
                if name.starts_with("s_cbranch") {
                    continue; // with the block's exit, below
                }
                // An instruction under the same guard in the same block reads such a value only
                // in the lanes that hold the plain one (a guard is a function of register
                // values, which one run of a block does not change): plain to it.
                let held: Vec<Value> = match st.guards[b][i] {
                    Some(g) => inst
                        .reads
                        .iter()
                        .map(|r| r.1)
                        .filter(|v| {
                            own.get(v) == Some(&(b, g)) && kind.get(v) == Some(&Wave::Mixed)
                        })
                        .collect(),
                    None => Vec::new(),
                };
                for v in &held {
                    kind.remove(v);
                }
                let stepped = step(inst, kind, firsts);
                for &v in &held {
                    kind.insert(v, Wave::Mixed);
                }
                let (k, reserved) = match stepped {
                    Ok(r) => r,
                    Err(why) if check => return Err((inst.machine.offset, why)),
                    Err(_) => (Wave::Mixed, false),
                };
                // the same test as `Lower::inst`'s `effect`
                let effect = matches!(inst.fields, Fields::Exp { .. })
                    || matches!(inst.fields, Fields::Flat { .. }) && !name.starts_with("global_load_")
                    || name.contains("store")
                    || name.contains("atomic")
                    || matches!(inst.fields, Fields::Ds { .. })
                        && !(name.starts_with("ds_read")
                            || name.starts_with("ds_swizzle")
                            || name.contains("permute"));
                if check && effect && !reserved && first_mask(firsts, inst.read(Reg::S(EXEC))) {
                    return Err((inst.machine.offset, EFFECT));
                }
                let guard = st.guards[b][i];
                for &(r, w) in &inst.writes {
                    let mut kw = match r {
                        // "some lane is counted" keeps the count's kind; any other SCC is one bit of data
                        Reg::Scc if !name.starts_with("s_bcnt1") => {
                            if wild(k) { Wave::Mixed } else { Wave::Plain }
                        }
                        _ => k,
                    };
                    // A guarded write leaves the old value in the lanes outside EXEC: mixed,
                    // but plain to what reads it under the same guard (`own`). The compiler
                    // reuses a register that held a prefix for the record the lanes store
                    // (CS_TemporalResolve2_Opaque_FrameStatistics at 0x2098: v4, the count
                    // below from 0x2060, becomes a copy of the record under the guard of the
                    // store at 0x20a4).
                    if let Some(g) = guard
                        && matches!(r, Reg::V(_))
                        && kw == Wave::Plain
                    {
                        let old = inst.read(r);
                        let was = of(kind, old);
                        if matches!(was, Wave::First | Wave::Total(_) | Wave::Prefix)
                            || was == Wave::Mixed && old.is_some_and(|o| own.contains_key(&o))
                        {
                            kw = Wave::Mixed;
                            own.insert(w, (b, g));
                        }
                    }
                    put(kind, w, kw);
                }
            }
            // a branch on "some lane is counted": fine where the structure made it the lane's
            // own bit (the mask is EXEC under a scalar condition)
            if check
                && let Some(last) = block.insts.last()
                && last.name().starts_with("s_cbranch_scc")
                && let Some(scc) = last.read(Reg::Scc)
                && wild(of(kind, Some(scc)))
            {
                let own = matches!(st.exits[b], LaneExit::Branch { when, .. }
                    if !st.bools.support(when).iter().any(|a| matches!(a, Atom::Uniform(v) if *v == scc)));
                if !own {
                    return Err((last.machine.offset, TOTAL));
                }
            }
        }
        Ok(())
    };
    let mut kind: HashMap<Value, Wave> = HashMap::new();
    let mut firsts: HashSet<Value> = HashSet::new();
    // to a fixpoint (values carried around loops), then once more to say what is wrong
    let mut settled = false;
    for _ in 0..16 {
        let before = (kind.clone(), firsts.len());
        pass(&mut kind, &mut firsts, false)?;
        if (&before.0, before.1) == (&kind, firsts.len()) {
            settled = true;
            break;
        }
    }
    if !settled {
        return Err((0, MIXED));
    }
    pass(&mut kind, &mut firsts, true)
}

/// The mode of a group barrier the translation adds (host waves meeting):
/// a wait for the group with a shared-memory fence.
const MEETING_MODE: u32 = 1 | 8;

/// LDS accesses of a console wave run as two host waves, where some sit in blocks that only
/// some lanes run (`all` is [`all_lane_blocks`]): per IR block, whether the host waves meet (a
/// group barrier) at its start and before its exit. `None` if barriers cannot keep the
/// console's order.
///
/// The console runs the wave's lanes in step, so an LDS write is seen by every later read. Two
/// host waves keep that order if they meet between any two accesses of which one writes. A
/// barrier must be run by every thread, so it cannot stand in a lane branch's region; but
/// every way into and out of such a region passes a block all lanes run, and the waves meet
/// there: before the exit of an all-lane block into a region with LDS accesses, and at the
/// start of an all-lane block entered from one. Accesses in all-lane blocks get their own
/// barrier as before. What that cannot order is a write and a read inside one region (blocks
/// joined without an all-lane block between them): refused.
/// shortcut: two writes in one region are taken not to hit the same dword from both halves.
///
/// `lane`: the lanes' numbers in a thread group that is one console wave ([`half_lane`]). A
/// region that only lanes of one half of the console wave enter (lanes 0..31, or 32..63: one
/// host wave) may then read and write: that host wave runs its lanes in step, as the console
/// runs the wave, and the other half is not there. Only for a region of one block that an
/// all-lane block's branch skips to the block the region ends in (`if (lane < 16) { ... }`):
/// the lanes in it run the same instructions in the same order, and the other half goes
/// straight from the meeting before the region to the meeting after it.
fn lds_meetings(
    p: &crate::ir::Program,
    st: &Structured,
    all: &[bool],
    lane: Option<Value>,
) -> Option<Vec<Meetings>> {
    let n = st.exits.len();
    let succ = |b: usize| -> Vec<usize> {
        match st.exits[b] {
            LaneExit::Jump(t) => vec![t],
            LaneExit::Branch { taken, not_taken, .. } => vec![taken, not_taken],
            LaneExit::End | LaneExit::Indirect => Vec::new(),
        }
    };
    // regions: blocks not every lane runs, joined by the edges between them
    let mut region: Vec<usize> = (0..n).collect();
    fn find(region: &mut [usize], mut b: usize) -> usize {
        while region[b] != b {
            region[b] = region[region[b]];
            b = region[b];
        }
        b
    }
    for b in 0..n {
        for t in succ(b) {
            if !all[b] && !all[t] {
                let (x, y) = (find(&mut region, b), find(&mut region, t));
                region[x] = y;
            }
        }
    }
    // per region: LDS reads, LDS writes
    let mut reads = vec![false; n];
    let mut writes = vec![false; n];
    for (b, block) in p.blocks.iter().enumerate().take(n) {
        if all[b] {
            continue;
        }
        let r = find(&mut region, b);
        for i in &block.insts {
            let name = i.name();
            if !matches!(i.fields, Fields::Ds { .. }) || name.starts_with("ds_swizzle") || name.contains("permute") {
                continue;
            }
            if name.starts_with("ds_read") {
                reads[r] = true;
            } else {
                writes[r] = true;
            }
        }
    }
    let halves = lane.map(|v| half_atoms(p, v));
    let mut memo: HashMap<(Bool, Atom), bool> = HashMap::new();
    for r in (0..n).filter(|&r| reads[r] && writes[r]) {
        // the region's one block, between a branch of an all-lane block and that branch's
        // other way
        let blocks: Vec<usize> = (0..n).filter(|&b| !all[b] && find(&mut region, b) == r).collect();
        let one_half = match (&blocks[..], &halves) {
            (&[b], Some((lower, upper))) => {
                let skipped = match (&p.blocks[b].preds[..], st.exits[b]) {
                    (&[d], LaneExit::Jump(j)) => all[d] && all[j] && succ(d).contains(&j),
                    _ => false,
                };
                let only = |atoms: &[Atom], memo: &mut HashMap<(Bool, Atom), bool>| {
                    atoms.iter().any(|&a| holds_only_with(st, st.reach[b], a, memo))
                };
                skipped && (only(lower, &mut memo) || only(upper, &mut memo))
            }
            _ => false,
        };
        if !one_half {
            return None;
        }
    }
    let mut meet = vec![Meetings::default(); n];
    for b in 0..n {
        for t in succ(b) {
            if all[b] && !all[t] {
                let r = find(&mut region, t);
                meet[b].exit |= reads[r] || writes[r];
                meet[b].exit_writes |= writes[r];
            } else if !all[b] && all[t] {
                let r = find(&mut region, b);
                meet[t].start |= reads[r] || writes[r];
            }
        }
    }
    Some(meet)
}

/// [`lds_meetings`] for one IR block that every lane runs.
#[derive(Clone, Copy, Default)]
struct Meetings {
    /// The host waves meet at its start: it is entered from a region with LDS accesses.
    start: bool,
    /// They meet before its exit: it enters a region with LDS accesses.
    exit: bool,
    /// One of the regions it enters writes LDS.
    exit_writes: bool,
}

/// The LDS meetings of a split program ([`Lower::split_lds`]) that are left out
/// ([`lds_left_out`]).
#[derive(Default)]
struct LdsLeft {
    /// LDS reads in blocks every lane runs, by (IR block, instruction).
    reads: HashSet<(usize, usize)>,
    /// Per IR block: the meetings of [`lds_meetings`] at its start and before its exit.
    start: Vec<bool>,
    exit: Vec<bool>,
}

/// What an instruction is to the order of LDS accesses ([`lds_left_out`]).
#[derive(PartialEq)]
enum LdsUse {
    Read,
    Write,
    /// The program's own `s_barrier`.
    Barrier,
    None,
}

fn lds_use(inst: &Inst) -> LdsUse {
    let name = inst.name();
    match &inst.fields {
        Fields::Ds { .. } if name.starts_with("ds_swizzle") || name.contains("permute") => LdsUse::None,
        // (as `lds_meetings` and `Lower::inst` tell them)
        Fields::Ds { .. } if name.starts_with("ds_read") => LdsUse::Read,
        Fields::Ds { .. } => LdsUse::Write,
        // (a load into LDS, which the lowering refuses: taken to write all the same)
        Fields::Buffer { lds: true, .. } | Fields::Flat { lds: true, .. } => LdsUse::Write,
        Fields::Sopp { .. } if name == "s_barrier" => LdsUse::Barrier,
        _ => LdsUse::None,
    }
}

/// The LDS meetings of a split program left out:
/// a meeting not before a write, where no LDS write lies after the last meeting kept on any way
/// from the program's entry. The two host waves met there, or since the entry neither wrote; no
/// write lies between that meeting and the next one kept either (a write's own meeting, and the
/// one before a region that writes, always stay), so leaving it out joins two stretches between
/// meetings that hold only reads, which need no order between the halves.
///
/// `all`: the blocks every lane runs, where each LDS access gets its meeting (with `meet` `None`,
/// every block, which then holds all the accesses). `meet`: [`lds_meetings`]. The program's
/// `s_barrier` in such a block counts as a meeting kept; the barriers the lowering adds for its
/// own dwords (`group_sync`) do not count.
fn lds_left_out(p: &Program, st: &Structured, all: &[bool], meet: Option<&[Meetings]>) -> LdsLeft {
    let n = p.blocks.len().min(st.exits.len()).min(all.len());
    let none = Meetings::default();
    let meet_at = |b: usize| meet.map_or(none, |m| m.get(b).copied().unwrap_or(none));
    // each access in such a block gets its own meeting ([`Lower::inst`], `lds_barrier`)
    let own = |b: usize| meet.is_none() || all[b];
    // the instructions of a whole-wave section past its first, which `Lower::inst` does not
    // lower (no meeting is made for them)
    let inside: Vec<HashSet<usize>> = (0..n)
        .map(|b| {
            super::wave::sections(p, b).iter().flat_map(|(&start, sec)| start + 1..sec.end).collect()
        })
        .collect();
    let succ = |b: usize| -> Vec<usize> {
        match st.exits[b] {
            LaneExit::Jump(t) => vec![t],
            LaneExit::Branch { taken, not_taken, .. } => vec![taken, not_taken],
            LaneExit::End | LaneExit::Indirect => Vec::new(),
        }
    };
    // Through block `b` entered with `dirty` (a write may lie after the last meeting kept): the
    // state at its exit; with `left`, the meetings left out on the way are noted.
    let walk = |b: usize, mut dirty: bool, mut left: Option<&mut LdsLeft>| -> bool {
        let m = meet_at(b);
        if m.start {
            if !dirty && let Some(l) = left.as_deref_mut() {
                l.start[b] = true;
            }
            dirty = false;
        }
        for (i, inst) in p.blocks[b].insts.iter().enumerate() {
            let lowered = !inside[b].contains(&i);
            match lds_use(inst) {
                LdsUse::Write => dirty = true,
                LdsUse::Read if lowered && own(b) => {
                    if !dirty && let Some(l) = left.as_deref_mut() {
                        l.reads.insert((b, i));
                    }
                    dirty = false;
                }
                LdsUse::Barrier if lowered && all[b] => dirty = false,
                _ => {}
            }
        }
        if m.exit {
            if !dirty && !m.exit_writes && let Some(l) = left.as_deref_mut() {
                l.exit[b] = true;
            }
            dirty = false;
        }
        dirty
    };
    // to the fixpoint: a block's entry is dirty if the exit of a block before it is
    let mut dirty_in = vec![false; n];
    loop {
        let mut changed = false;
        for b in 0..n {
            if !walk(b, dirty_in[b], None) {
                continue;
            }
            for t in succ(b) {
                if t < n && !dirty_in[t] {
                    dirty_in[t] = true;
                    changed = true;
                }
            }
        }
        if !changed {
            break;
        }
    }
    let mut left = LdsLeft { reads: HashSet::new(), start: vec![false; n], exit: vec![false; n] };
    for b in 0..n {
        walk(b, dirty_in[b], Some(&mut left));
    }
    left
}

/// The value of the lanes' numbers (0..63) in a console wave64 compute program whose thread
/// group is one console wave in a row (64 x 1 x 1: the thread id's x on entry, `v0`), where
/// `by_hash` asks for it (`by_hash::HALF_WAVE_LDS`).
fn half_lane(p: &Program, native: &crate::native::NativeProgram) -> Option<Value> {
    let StageIo::Cs(cs) = &native.io else { return None };
    if !super::by_hash::current_lowering().halves || !native.wave64 || cs.threads != [64, 1, 1] {
        return None;
    }
    p.inputs.iter().find(|i| i.0 == Reg::V(0)).map(|i| i.1)
}

/// The compares of the lane number `lane` (0..63) with a constant that only lanes of the lower
/// half of the console wave pass (0..31), and those only lanes of the upper half pass, as the
/// atoms of their results.
fn half_atoms(p: &Program, lane: Value) -> (Vec<Atom>, Vec<Atom>) {
    let (mut lower, mut upper) = (Vec::new(), Vec::new());
    for inst in p.blocks.iter().flat_map(|b| &b.insts) {
        let Fields::Valu(v) = &inst.fields else { continue };
        let name = inst.name();
        let Some(rest) = name.strip_prefix("v_cmpx_").or_else(|| name.strip_prefix("v_cmp_")) else { continue };
        let Some(test) = rest.strip_suffix("_u32").or_else(|| rest.strip_suffix("_i32")) else { continue };
        if v.dpp.is_some() || v.sdwa.is_some() {
            continue;
        }
        let k = |o: &Operand| match *o {
            Operand::Const(c) => crate::resource::inline(c).filter(|&k| k < 64),
            Operand::Literal(x) if x < 64 => Some(x),
            _ => None,
        };
        let is_lane = |o: &Operand| matches!(*o, Operand::Vector { reg, .. } if inst.read(Reg::V(reg)) == Some(lane));
        // (the lane's number on the left of the test)
        let (test, k) = match &v.src[..] {
            [a, b] if is_lane(b) => match (k(a), test) {
                (Some(k), "gt") => ("lt", k),
                (Some(k), "lt") => ("gt", k),
                (Some(k), "ge") => ("le", k),
                (Some(k), "le") => ("ge", k),
                (Some(k), "eq") => ("eq", k),
                _ => continue,
            },
            [a, b] if is_lane(a) => match k(b) {
                Some(k) => (test, k),
                None => continue,
            },
            _ => continue,
        };
        let low = match test {
            "lt" if k <= 32 => true,
            "le" if k <= 31 => true,
            "eq" => k <= 31,
            "gt" if k >= 31 => false,
            "ge" if k >= 32 => false,
            _ => continue,
        };
        let atoms = inst.writes.iter().filter(|w| matches!(w.0, Reg::S(_))).map(|w| Atom::Lane(w.1));
        if low { lower.extend(atoms) } else { upper.extend(atoms) }
    }
    (lower, upper)
}

/// Whether `b` holds only in lanes where `a` does.
fn holds_only_with(st: &Structured, b: Bool, a: Atom, memo: &mut HashMap<(Bool, Atom), bool>) -> bool {
    if b == Bool::FALSE {
        return true;
    }
    if let Some(&r) = memo.get(&(b, a)) {
        return r;
    }
    let r = match st.bools.node(b) {
        None => false,
        Some((x, lo, _)) if x == a => lo == Bool::FALSE,
        Some((_, lo, hi)) => holds_only_with(st, lo, a, memo) && holds_only_with(st, hi, a, memo),
    };
    memo.insert((b, a), r);
    r
}

/// Masks held as numbers or constant lane sets in guards or lane branches: the lane tests its
/// own bit by its console lane.
fn lane_constant_masks(st: &Structured) -> bool {
    let whens = st.exits.iter().filter_map(|e| match *e {
        LaneExit::Branch { when, .. } => Some(when),
        _ => None,
    });
    let mut work: Vec<Bool> = st.guards.iter().flatten().flatten().copied().chain(whens).collect();
    // Through lane-mask joins too: an edge that brings a number or a constant lane set needs
    // the lane's own bit of it.
    // shortcut: masks only selects read (`v_cndmask_b32`, carries in) are not followed; such
    // a program still stops with "a constant lane mask" or "an opaque lane mask".
    let (mut seen, mut joins) = (HashSet::new(), HashSet::new());
    while let Some(g) = work.pop() {
        if !seen.insert(g) {
            continue;
        }
        for a in st.bools.support(g) {
            match a {
                Atom::Opaque(..) | Atom::Constant(_) => return true,
                Atom::Phi(id) if joins.insert(id) => {
                    if let Some(edges) = st.phi_masks.get(&id) {
                        work.extend(edges.iter().copied());
                    }
                }
                _ => {}
            }
        }
    }
    false
}

/// The widest wave the host GPU runs (0: not known – no host-specific forms); see
/// [`set_host_max_wave`].
static HOST_MAX_WAVE: std::sync::atomic::AtomicU32 = std::sync::atomic::AtomicU32::new(0);
static HOST_NATIVE_FP16: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(true);
static HOST_IS_AMD: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);

/// Tells the translator whether the host GPU is AMD (as `larp-gpu`'s
/// `Host::is_amd` decides), enabling AMD-only workarounds (such as BVH
/// builder atomic UAV fences) without affecting other GPUs.
pub fn set_host_amd(on: bool) {
    HOST_IS_AMD.store(on, std::sync::atomic::Ordering::Relaxed);
}

/// Whether [`set_host_amd`] said the host GPU is AMD.
pub(super) fn host_is_amd() -> bool {
    HOST_IS_AMD.load(std::sync::atomic::Ordering::Relaxed)
}

/// `LARP_COHERENT_VIEWS` (#1119): `1` on, `0` off; unset, on for an AMD
/// host only (a WGP's two CUs have separate vector caches; NVIDIA's SM does
/// not, and pays for globally coherent UAVs for nothing). The variable is
/// read once; the host is asked at each call (it is told when the device
/// is made).
pub fn coherent_views_enabled() -> bool {
    static ASKED: std::sync::OnceLock<Option<bool>> = std::sync::OnceLock::new();
    let asked = *ASKED.get_or_init(|| larp_core::switch::asked("LARP_COHERENT_VIEWS"));
    asked.unwrap_or_else(host_is_amd)
}

/// Whether BVH builder (`is_spilled`) atomic instructions emit a UAV device
/// memory fence (`dx.op.barrier(2)`): on by default on AMD GPUs (port of
/// VIctory-Belobug-AMD `72e748ea` / Darner `builder_fences`), off by default
/// on NVIDIA, and overrideable via `LARP_BVH_FENCES=0|1`.
pub fn bvh_fences_enabled() -> bool {
    static ASKED: std::sync::OnceLock<Option<bool>> = std::sync::OnceLock::new();
    ASKED
        .get_or_init(|| larp_core::switch::asked("LARP_BVH_FENCES"))
        .unwrap_or_else(|| HOST_IS_AMD.load(std::sync::atomic::Ordering::Relaxed))
}

/// Whether pixel-shader `heap_handle` calls without `NonUniformResourceIndex`
/// scalarize non-constant indices with `dx.op.waveReadLaneFirst.i32` before
/// the view/sampler heap clamp: on by default on Windows AMD GPUs where
/// [`super::WINDOWS_AMD_DEFAULTS`] says so (`HOST_IS_AMD && !on_wine()`), off
/// on NVIDIA and under Wine (vkd3d-proton), and overrideable via
/// `LARP_HEAP_FIRST_LANE=0|1`.
///
/// Table-backed descriptors come from `dx.op.rawBufferLoad.f32` (a VGPR).
/// On Windows `amdxc64.dll` (RDNA 2, RDNA 3, and RDNA 4 — #151, #636),
/// passing a non-scalar VGPR into `createHandleFromHeap(..., nonuniform=false)`
/// in pixel shaders (such as `d36148c34da53e8c` / `35dff73759428365`) can
/// miscompile into an out-of-bounds view-heap address and remove the device
/// (`0x887A0006`). Limited to pixel shaders (ported from iceboerg00/larp-amd
/// `5d7f95f`) so compute shaders keep per-lane indices intact.
pub fn heap_first_lane_enabled() -> bool {
    // Read once: this runs for every heap handle lowered. The host's vendor
    // stays live, as the device is made after the first translations.
    static ASKED: std::sync::OnceLock<Option<bool>> = std::sync::OnceLock::new();
    let asked = *ASKED.get_or_init(|| larp_core::switch::asked("LARP_HEAP_FIRST_LANE"));
    heap_first_lane_default(host_is_amd(), super::on_wine(), asked)
}

/// [`heap_first_lane_for`] with the AMD Windows defaults this build has
/// ([`super::WINDOWS_AMD_DEFAULTS`]).
pub(super) fn heap_first_lane_default(is_amd: bool, on_wine: bool, asked: Option<bool>) -> bool {
    heap_first_lane_for(super::WINDOWS_AMD_DEFAULTS, is_amd, on_wine, asked)
}

/// [`heap_first_lane_enabled`]'s rule: as `asked` says, else on an AMD host
/// outside Wine when the AMD Windows defaults (`defaults`) are on.
pub(super) fn heap_first_lane_for(
    defaults: bool,
    is_amd: bool,
    on_wine: bool,
    asked: Option<bool>,
) -> bool {
    asked.unwrap_or(defaults && is_amd && !on_wine)
}

#[cfg(test)]
thread_local! {
    static TEST_HOST_FLOAT_BITS: std::cell::Cell<Option<u32>> = const { std::cell::Cell::new(None) };
}

#[cfg(test)]
pub(crate) fn set_test_host_float_bits(bits: Option<u32>) -> Option<u32> {
    TEST_HOST_FLOAT_BITS.replace(bits)
}

pub(crate) fn resolve_host_float_bits(raw_bits: u32, is_nvidia: bool) -> u32 {
    if is_nvidia { raw_bits & 0b111 } else { 0 }
}

/// Bitmask of enabled host float fast-paths (bit 0: FMax/FMin, bit 1: legacy_mul,
/// bit 2: med3 clamp). Defaults to `7` (`0b111`) on NVIDIA (and `0` on non-NVIDIA
/// via [`resolve_host_float_bits`]); override with `LARP_HOST_FLOAT=0` (off) or `1..7`.
pub fn host_float_bits() -> u32 {
    #[cfg(test)]
    if let Some(bits) = TEST_HOST_FLOAT_BITS.get() {
        return bits & 0b111;
    }
    static ASKED: std::sync::OnceLock<u32> = std::sync::OnceLock::new();
    let bits = *ASKED.get_or_init(|| {
        std::env::var("LARP_HOST_FLOAT").ok().and_then(|v| {
            let s = v.trim();
            if s == "0" || s.eq_ignore_ascii_case("off") {
                Some(0)
            } else if s == "1" || s.eq_ignore_ascii_case("on") {
                Some(0b111)
            } else {
                s.parse::<u32>().ok().map(|b| b & 0b111)
            }
        }).unwrap_or(0b111)
    });
    resolve_host_float_bits(bits, host_nvidia())
}

/// Whether the host GPU is NVIDIA's; see [`set_host_nvidia`].
static HOST_NVIDIA: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);

#[cfg(test)]
thread_local! {
    /// For tests on this thread: whether user-data rows add the host's zero
    /// ([`user_zero_wanted`]), whatever the host and the stage.
    pub(super) static TEST_USER_ZERO: std::cell::Cell<Option<bool>> = const { std::cell::Cell::new(None) };
    /// For tests on this thread: whether the host is NVIDIA's for [`user_zero_wanted`], whatever
    /// [`set_host_nvidia`] said (the stage still decides, as on a real host).
    pub(super) static TEST_HOST_NVIDIA: std::cell::Cell<Option<bool>> = const { std::cell::Cell::new(None) };
}

/// Whether the host GPU is NVIDIA's: its graphics stages add the host's zero to their
/// user-data rows (`super::shader::USER_ZERO` says why), and `LARP_HOST_FLOAT` acts only
/// there ([`host_float_bits`]).
pub fn set_host_nvidia(nvidia: bool) {
    HOST_NVIDIA.store(nvidia, std::sync::atomic::Ordering::Relaxed);
}

/// Whether the host GPU is NVIDIA's ([`set_host_nvidia`]).
pub fn host_nvidia() -> bool {
    HOST_NVIDIA.load(std::sync::atomic::Ordering::Relaxed)
}

/// Default for [`ps_keep_waterfall_enabled`]; set once at device startup
/// (`true` only on Windows AMD GPUs without native `SV_Barycentrics`, i.e.
/// RDNA 1 / RX 5000).
static PS_KEEP_WATERFALL_DEFAULT: std::sync::atomic::AtomicBool =
    std::sync::atomic::AtomicBool::new(false);

#[cfg(test)]
thread_local! {
    pub(super) static TEST_PS_KEEP_WATERFALL: std::cell::Cell<Option<bool>> =
        const { std::cell::Cell::new(None) };
}

/// Sets the host default for [`ps_keep_waterfall_enabled`].
pub fn set_ps_keep_waterfall_default(on: bool) {
    PS_KEEP_WATERFALL_DEFAULT.store(on, std::sync::atomic::Ordering::Relaxed);
}

/// Whether pixel shaders keep the console's own bounded waterfall loops instead
/// of collapsing `offset_at` loops into `createHandleFromHeap(..., nonUniform=true)`.
///
/// On Windows AMD RDNA 1 (`amdxc64.dll`), `createHandleFromHeap(..., nonUniform=true)`
/// feeding implicit-LOD `dx.op.sample` / `sampleBias` triggers a WQM waterfall
/// deadlock (`DXGI_ERROR_DEVICE_HUNG` `0x887A0006`, `PAGE FAULT: NONE`, #417).
/// Keeping the console's bounded waterfall loop keeps `nonUniform=false` with
/// pixel-exact per-lane sampling. Default ON on Windows AMD without native
/// `SV_Barycentrics` (RDNA 1), OFF elsewhere, overrideable via
/// `LARP_PS_KEEP_WATERFALL=0|1`.
pub fn ps_keep_waterfall_enabled() -> bool {
    #[cfg(test)]
    if let Some(v) = TEST_PS_KEEP_WATERFALL.get() {
        return v;
    }
    static OVERRIDE: std::sync::OnceLock<Option<bool>> = std::sync::OnceLock::new();
    let override_val = *OVERRIDE.get_or_init(|| {
        parse_ps_keep_waterfall_override(std::env::var("LARP_PS_KEEP_WATERFALL").ok().as_deref())
    });
    override_val.unwrap_or_else(|| PS_KEEP_WATERFALL_DEFAULT.load(std::sync::atomic::Ordering::Relaxed))
}

fn parse_ps_keep_waterfall_override(override_val: Option<&str>) -> Option<bool> {
    match override_val.map(str::trim) {
        Some(v) if v == "1" || v.eq_ignore_ascii_case("on") || v.eq_ignore_ascii_case("true") => Some(true),
        Some(v) if v == "0" || v.eq_ignore_ascii_case("off") || v.eq_ignore_ascii_case("false") => Some(false),
        _ => None,
    }
}

#[cfg(test)]
pub(super) fn ps_keep_waterfall_for(default: bool, override_val: Option<&str>) -> bool {
    parse_ps_keep_waterfall_override(override_val).unwrap_or(default)
}

/// Whether a program of `stage` adds the host's zero to its user-data rows: on NVIDIA, in the
/// stages of a graphics pipeline (`super::shader::USER_ZERO`); compute programs and other
/// GPUs read their rows as before.
fn user_zero_wanted(stage: HwStage) -> bool {
    #[cfg(test)]
    if let Some(wanted) = TEST_USER_ZERO.get() {
        return wanted;
    }
    #[cfg(test)]
    if let Some(nvidia) = TEST_HOST_NVIDIA.get() {
        return user_zero_for(nvidia, stage);
    }
    user_zero_for(host_nvidia(), stage)
}

/// [`user_zero_wanted`] on a host that is NVIDIA's (`nvidia`) or not.
fn user_zero_for(nvidia: bool, stage: HwStage) -> bool {
    nvidia && stage != HwStage::Cs
}

/// The host GPU's `WaveLaneCountMax`: 32 lets console wave64 compute programs whose cross-lane
/// code stays inside 32-lane halves run in waves of 32 instead of being refused.
pub fn set_host_max_wave(lanes: u32) {
    HOST_MAX_WAVE.store(lanes, std::sync::atomic::Ordering::Relaxed);
}

/// Tells the translator whether the host device supports SM 6.2 native 16-bit
/// shader ops (`D3D12_FEATURE_D3D12_OPTIONS4::Native16BitShaderOpsSupported`).
pub fn set_host_native_fp16(supported: bool) {
    HOST_NATIVE_FP16.store(supported, std::sync::atomic::Ordering::Relaxed);
}

/// Whether the host device supports native SM 6.2 16-bit shader ops (defaults
/// to `true` when no device was probed yet).
pub fn host_native_fp16() -> bool {
    HOST_NATIVE_FP16.load(std::sync::atomic::Ordering::Relaxed)
}

/// What [`set_host_max_wave`] set (in a test, what it set for its thread
/// alone in [`TEST_HOST_WAVE`]).
pub(crate) fn host_max_wave() -> u32 {
    #[cfg(test)]
    if let Some(lanes) = TEST_HOST_WAVE.get() {
        return lanes;
    }
    HOST_MAX_WAVE.load(std::sync::atomic::Ordering::Relaxed)
}

#[cfg(test)]
thread_local! {
    /// For tests on this thread: the host's widest wave, whatever [`set_host_max_wave`]
    /// said. Both [`host_max_wave`] and [`host_uses_wave32`] read it, so they agree.
    pub(crate) static TEST_HOST_WAVE: std::cell::Cell<Option<u32>> = const { std::cell::Cell::new(None) };
}

thread_local! {
    /// See [`take_needs`].
    static NEEDS: std::cell::RefCell<Vec<usize>> = const { std::cell::RefCell::new(Vec::new()) };
    /// See [`with_console_branches`].
    static CONSOLE_BRANCHES: std::cell::Cell<bool> = const { std::cell::Cell::new(false) };
    /// See [`with_local_waves`].
    static LOCAL_WAVES: std::cell::Cell<bool> = const { std::cell::Cell::new(false) };
    /// See [`with_idle_lds_reads`].
    static IDLE_LDS_READS: std::cell::Cell<bool> = const { std::cell::Cell::new(false) };
    /// See [`with_local_waves_any`].
    static LOCAL_ANY: std::cell::Cell<bool> = const { std::cell::Cell::new(false) };
    /// See [`with_made`].
    static MADE: std::cell::Cell<bool> = const { std::cell::Cell::new(false) };
}

/// Runs `f` with console wave64 programs on 32-lane hosts lowered with their first-lane
/// reads of values made of scalars alone given as what the scalars make ([`super::made`]):
/// no wave operation and no exchange between the two host waves for those. Exact; asked for
/// per program (`super::by_hash`), so that every other program's translation stays as it is.
pub(super) fn with_made<R>(f: impl FnOnce() -> R) -> R {
    let was = MADE.replace(true);
    let r = f();
    MADE.set(was);
    r
}

/// Whether [`with_made`] holds on this thread.
pub(super) fn made_on() -> bool {
    MADE.get()
}

/// Runs `f` with the lowering of a program taken as the console runs it
/// ([`super::by_hash::Rule::ConsoleBranches`]): a console wave as two host waves that exchange,
/// with the rules that keep the exchanges (two group barriers each) to the values that do
/// depend on the other half. Those rules are only on here, so every other program is lowered
/// as before.
pub(super) fn with_console_branches<R>(f: impl FnOnce() -> R) -> R {
    let was = CONSOLE_BRANCHES.replace(true);
    let r = f();
    CONSOLE_BRANCHES.set(was);
    r
}

/// As [`with_local_waves`], with every other use of a lane mask as a number
/// and every lane read and write taken per host wave too: the program runs
/// as it would on a console of 32-lane waves, lanes numbered 0..31 or
/// 32..63 by half. Right for code that only relies on what HLSL's wave
/// operations promise; a program that takes one wave to be its whole
/// thread group gets per-half results. The last resort for programs that
/// do not translate otherwise.
pub(super) fn with_local_waves_any<R>(f: impl FnOnce() -> R) -> R {
    let was = LOCAL_ANY.replace(true);
    let r = with_local_waves(f);
    LOCAL_ANY.set(was);
    r
}

/// Runs `f` with (`on`) the LDS reads of lanes outside EXEC kept inside the group's memory:
/// such a lane reads dword 0, where it otherwise reads at whatever its address register
/// holds (the result is dropped either way; `Lower::ds`). For the programs
/// [`super::by_hash::idle_lds_reads`] names, so that every other program is lowered as
/// before.
pub(super) fn with_idle_lds_reads<R>(on: bool, f: impl FnOnce() -> R) -> R {
    let was = IDLE_LDS_READS.replace(on);
    let r = f();
    IDLE_LDS_READS.set(was);
    r
}

/// Runs `f` with console wave64 programs on 32-lane hosts lowered with each
/// host wave as a wave of its own ("local"): no exchange between the two
/// halves of a console wave, so no barriers and no need for every lane to
/// reach the code. What HLSL's wave operations promise holds for any
/// division of the threads into waves, and the idiom the title's compute
/// programs use them for does not care which wave a thread is in: count or
/// sum over the wave, the first lane reserves that many slots with an atomic
/// add, every lane takes the base (`WaveReadLaneFirst`) plus its prefix.
/// Each lane still gets a slot of its own; only the order differs.
/// Only that idiom's operations are lowered this way: a lane mask read as
/// a number by anything but a bit count, a first-set-bit or `v_mbcnt`, and
/// lane reads and writes outside whole-wave sections, stop the translation.
/// shortcut: where a count or sum goes is not checked. A program that uses
/// a wave-wide result as data for the whole console wave (a tile's maximum,
/// say, with one wave per thread group) gets its half's result. It is used
/// only for programs that do not translate otherwise.
pub(super) fn with_local_waves<R>(f: impl FnOnce() -> R) -> R {
    let was = LOCAL_WAVES.replace(true);
    let r = f();
    LOCAL_WAVES.set(was);
    r
}

/// The refusal of a descriptor load that no instruction uses.
pub(super) const ONLY_DATA: &str = "a descriptor read only as data";

thread_local! {
    /// See [`with_measured_descriptors`].
    static MEASURED: std::cell::Cell<bool> = const { std::cell::Cell::new(false) };
}

/// Runs `f` with eight-dword descriptor loads no instruction uses taken for 2D images
/// whose size the program reads (Trexies/VIwork c62ce6f6, 5b18c7ed: the title's
/// PS_PuddleDetect programs). Only for programs refused otherwise: a refused load is
/// harmless where nothing needs its dwords, and those programs must keep translating as
/// they did.
pub(super) fn with_measured_descriptors<R>(f: impl FnOnce() -> R) -> R {
    let was = MEASURED.replace(true);
    let r = f();
    MEASURED.set(was);
    r
}

thread_local! {
    /// See [`with_lane_pairs`].
    static LANE_PAIRS: std::cell::Cell<bool> = const { std::cell::Cell::new(false) };
    /// See [`with_quad_mask`].
    static QUAD_MASK: std::cell::Cell<bool> = const { std::cell::Cell::new(false) };
}

/// Runs `f` with pixel programs lowered as their quad mask variant
/// ([`super::translate_quad_masked`]): the program begins by killing the pixel
/// whose bit of the [`super::shader::USER_QUAD_MASK`] dword is clear, reads
/// `SV_Position` for it (declared if the program does not), and is not
/// depth-tested before it runs (a killed pixel must not write depth or
/// stencil). Every other translation is as before.
pub(super) fn with_quad_mask<R>(f: impl FnOnce() -> R) -> R {
    let was = QUAD_MASK.replace(true);
    let r = f();
    QUAD_MASK.set(was);
    r
}

/// Runs `f` with console wave64 compute programs lowered as for a host of 64-lane waves and
/// then rewritten so that every host thread carries console lanes `n` and `n + 32`
/// ([`super::shader::Shader::pair_lanes`]): a host wave of 32 then is a whole console wave.
/// For the program as the console runs it (every branch on a lane mask taken by the wave,
/// [`crate::structure::structure_wide`]); other programs are refused by the rewrite.
pub(super) fn with_lane_pairs<R>(f: impl FnOnce() -> R) -> R {
    let was = LANE_PAIRS.replace(true);
    let r = f();
    LANE_PAIRS.set(was);
    r
}

pub(super) fn in_lane_pairs() -> bool {
    LANE_PAIRS.get()
}

/// Whether an instruction of this name samples with implicit derivatives, which the console
/// takes from the lanes of a quad (in a compute program: [`Lower::quad_lanes`]).
fn implicit_derivatives(name: &str) -> bool {
    matches!(name, "image_sample" | "image_sample_o" | "image_sample_cl" | "image_sample_b" | "image_sample_b_cl")
}

/// Whether a `ds_swizzle_b32` of this offset reads within each quad: its 2-bit selectors, or
/// and/or/xor masks that keep a lane's quad bits (2..4) and change only the two below.
fn quad_swizzle(offset: u32) -> bool {
    offset & 0x8000 != 0 || offset & 0x1C == 0x1C && offset & 0x380 == 0 && offset >> 10 & 0x1F < 4
}

/// The instructions of `p` (a program of `stage`) that read other lanes as the console's
/// lanes, by kind: a pixel program's reads within its quads (`ds_swizzle` and DPP quad
/// permutations: [`Lower::quad_read`]); a compute program's samples with implicit derivatives
/// ([`Lower::quad_lanes`]); its `ds_bpermute_b32` in a wave of 64 (each half on its own).
pub(super) fn lane_reads(p: &Program, stage: HwStage, wave64: bool) -> [usize; 3] {
    let mut n = [0; 3];
    for inst in p.blocks.iter().flat_map(|b| &b.insts) {
        let name = inst.name();
        match (stage, &inst.fields) {
            (HwStage::Ps, Fields::Ds { offset0, offset1, .. }) if name == "ds_swizzle_b32" => {
                n[0] += usize::from(quad_swizzle(u32::from(*offset0) | u32::from(*offset1) << 8));
            }
            (HwStage::Ps, Fields::Valu(v)) => {
                n[0] += usize::from(matches!(v.dpp, Some(Dpp::Row { ctrl: 0..=0xFF, .. })));
            }
            (HwStage::Cs, _) if implicit_derivatives(name) => n[1] += 1,
            (HwStage::Cs, _) if wave64 && name == "ds_bpermute_b32" => n[2] += 1,
            _ => {}
        }
    }
    n
}

/// Whether lowering uses the forms for an adapter limited to 32 lanes.
pub fn host_uses_wave32() -> bool {
    // (lane pairs: lowered for waves of 64, which the pairing then makes of the host's)
    if LANE_PAIRS.get() {
        return false;
    }
    FORCED_WAVE32.get() || host_max_wave() == 32
}

thread_local! {
    /// See [`with_forced_wave32`].
    static FORCED_WAVE32: std::cell::Cell<bool> = const { std::cell::Cell::new(false) };
}

/// Whether the host runs waves of 64 lanes as its widest, and so (AMD RDNA) waves of 32
/// too: a program may then also be translated with the forms for 32 lanes
/// ([`with_forced_wave32`]).
pub(super) fn host_runs_wave64() -> bool {
    HOST_MAX_WAVE.load(std::sync::atomic::Ordering::Relaxed) == 64
}

/// Runs `f` (one program's translation) with the forms for a host of 32-lane waves, on a
/// host whose widest waves are 64 lanes: for a program that does not translate for 64
/// lanes. What it makes declares its wave size (`WaveSize(32)`, or 64 where it still needs
/// them), which such a host takes either way.
pub(super) fn with_forced_wave32<R>(f: impl FnOnce() -> R) -> R {
    let was = FORCED_WAVE32.replace(true);
    let r = f();
    FORCED_WAVE32.set(was);
    r
}

pub(super) fn reads_mask_as_data(st: &Structured, i: &Inst) -> bool {
    let is_mask = |v: Value| st.masks.contains_key(&v) || st.highs.contains_key(&v);
    let ops: Vec<&Operand> = match &i.fields {
        // A mask operation (its result a mask) is no data use.
        Fields::Sop { .. }
            if i.writes
                .iter()
                .any(|&(r, w)| matches!(r, Reg::S(_)) && is_mask(w)) =>
        {
            return false;
        }
        Fields::Sop { src, .. } => src.iter().collect(),
        Fields::Valu(v)
            if !matches!(i.name(), "v_cndmask_b32") && !i.name().contains("_co_ci_") =>
        {
            v.src.iter().collect()
        }
        _ => return false,
    };
    ops.into_iter().any(|op| match *op {
        Operand::Scalar { code, .. } if code != NULL => i.read(Reg::S(code)).is_some_and(is_mask),
        _ => false,
    })
}

/// The parameters packing 16-bit rows two per dword and where each lays
/// its elements out: (first row, [(dword, register, column, columns)]).
///
/// The console gives every 16-bit element whole dwords. A parameter leads
/// with the first element of its first row, then the first element of its
/// second row. An element that shares a register behind another one (the
/// signature packs a short element into the free columns of an earlier
/// register) is NOT in that row's halves: it follows in the first
/// parameter, in row order, that has whole dwords left.
/// The title's packed pedestrian shaders show both cases: TEXCOORD7 (register 1,
/// columns 2-3, behind the two columns of TEXCOORD0) is exported in dword 3
/// of parameter 0, after TEXCOORD1's two dwords; TEXCOORD6 (register 4,
/// column 3, behind the three columns of TEXCOORD4) in dword 3 of
/// parameter 3, after TEXCOORD5 and TEXCOORD7, while the high half of
/// TEXCOORD4's second dword stays zero.
type PackedLayout = Vec<(u8, Vec<(u8, u8, u8, u8)>)>;

fn packed_layout(elements: &[SigElement], packs: &[(u8, Option<u8>)]) -> PackedLayout {
    let of_row = |r: u8| {
        let mut of: Vec<&SigElement> = elements
            .iter()
            .filter(|e| e.row == Some(u32::from(r)))
            .collect();
        of.sort_by_key(|e| e.col);
        of
    };
    let mut packs = packs.to_vec();
    packs.sort_unstable();
    packs.dedup_by_key(|p| p.0);
    // Per parameter: its first row, the dwords used, the elements.
    let mut layout: Vec<(u8, u8, Vec<(u8, u8, u8, u8)>)> = Vec::new();
    let mut behind = Vec::new();
    for &(a, b) in &packs {
        let mut placed = Vec::new();
        let mut at = 0u8;
        if !of_row(a).is_empty() {
            for r in [Some(a), b].into_iter().flatten() {
                let of = of_row(r);
                let Some((lead, more)) = of.split_first() else {
                    continue;
                };
                placed.push((at, r, lead.col, lead.cols));
                at += lead.cols.div_ceil(2);
                behind.extend(more.iter().map(|e| (r, e.col, e.cols)));
            }
        }
        layout.push((a, at, placed));
    }
    behind.sort_unstable();
    for (r, col, cols) in behind {
        let need = cols.div_ceil(2);
        if let Some(p) = layout.iter_mut().find(|p| p.1 + need <= 4) {
            p.2.push((p.1, r, col, cols));
            p.1 += need;
        }
    }
    layout.into_iter().map(|(a, _, of)| (a, of)).collect()
}

/// Where half `h` (dword h / 2, the high half when odd) of the parameter
/// whose first 16-bit row is `a` comes from: a register and column of
/// `elements`, none for padding ([`packed_layout`]; `packs` lists every
/// parameter packing two 16-bit rows per dword).
fn packed_half(
    elements: &[SigElement],
    packs: &[(u8, Option<u8>)],
    a: u8,
    h: u8,
) -> Option<(u8, u8)> {
    let layout = packed_layout(elements, packs);
    let (_, of) = layout.iter().find(|p| p.0 == a)?;
    of.iter().find_map(|&(dword, row, col, cols)| {
        let k = h.checked_sub(2 * dword)?;
        (k < cols).then_some((row, col + k))
    })
}

/// The pixel inputs packing two 16-bit rows per dword, as (first row,
/// second row) ([`packed_layout`]).
fn input_packs(io: &StageIo, inputs: &[SigElement]) -> Vec<(u8, Option<u8>)> {
    let StageIo::Ps {
        inputs: entries, ..
    } = io
    else {
        return Vec::new();
    };
    let partners = half_input_partners(io, inputs);
    entries
        .iter()
        .filter(|i| i.fp16 && i.pack2)
        .map(|i| {
            let b = if i.row2 != i.row {
                Some(i.row2)
            } else {
                partners.get(&i.row).copied()
            };
            (i.row, b)
        })
        .collect()
}

/// Vertex or mesh outputs of 16-bit values (see [`Lower::half_outputs`]):
/// a packed row's partner is the next 16-bit row of the signature that no
/// output entry names, taken in row order.
fn half_outputs(io: &StageIo, outputs: &[SigElement]) -> HashMap<u8, (bool, Option<u8>)> {
    let entries = match io {
        StageIo::Vs { outputs, .. } => outputs,
        StageIo::Ms(ms) => &ms.outputs,
        _ => return HashMap::new(),
    };
    let per_vertex = || entries.iter().filter(|o| o.param & 0x80 == 0);
    let mut free: Vec<u8> = outputs
        .iter()
        .filter(|e| e.half && e.kind == 0)
        .filter_map(|e| u8::try_from(e.row?).ok())
        .filter(|&r| !per_vertex().any(|o| o.row == r))
        .collect();
    free.sort_unstable();
    free.dedup();
    let mut halves: Vec<_> = per_vertex().filter(|o| o.fp16).collect();
    halves.sort_by_key(|o| o.row);
    halves
        .into_iter()
        .map(|o| {
            let b = o
                .pack2
                .then(|| free.iter().position(|&r| r > o.row))
                .flatten();
            (o.row, (o.pack2, b.map(|i| free.remove(i))))
        })
        .collect()
}

/// Pixel inputs packing two 16-bit rows per dword whose second row the
/// metadata leaves out (`row2` = `row`): as for outputs
/// ([`half_outputs`]), the next 16-bit row of the signature that no input
/// entry names, taken in row order (rows the metadata does give are taken
/// first).
fn half_input_partners(io: &StageIo, inputs: &[SigElement]) -> HashMap<u8, u8> {
    let StageIo::Ps {
        inputs: entries, ..
    } = io
    else {
        return HashMap::new();
    };
    let packed = || entries.iter().filter(|i| i.fp16 && i.pack2);
    let mut free: Vec<u8> = inputs
        .iter()
        .filter(|e| e.half && e.kind == 0)
        .filter_map(|e| u8::try_from(e.row?).ok())
        .filter(|&r| !entries.iter().any(|i| i.row == r))
        .filter(|&r| !packed().any(|i| i.row2 != i.row && i.row2 == r))
        .collect();
    free.sort_unstable();
    free.dedup();
    let mut missing: Vec<_> = packed().filter(|i| i.row2 == i.row).collect();
    missing.sort_by_key(|i| i.row);
    let mut partners = HashMap::new();
    for i in missing {
        if let Some(k) = free.iter().position(|&r| r > i.row) {
            partners.insert(i.row, free.remove(k));
        }
    }
    partners
}

fn unsupported(offset: usize, what: Why) -> Stop {
    Stop::Fail(ShaderError::Unsupported { offset, what })
}

/// Whether the console runs a pixel program's depth and stencil tests
/// before the program (`DB_SHADER_CONTROL` bit 12, DEPTH_BEFORE_SHADER:
/// what HLSL's `[earlydepthstencil]` sets), and the host can be told the
/// same (ShaderFlags ForceEarlyDepthStencil): not for a program that
/// exports depth, a stencil value or a coverage mask (bits 0 to 2 and 8,
/// or such an output), which the host cannot test before it has run.
/// Without it the host tests after the program, and what the program
/// stores through unordered views is stored for pixels the test rejects.
pub(super) fn early_depth(io: &StageIo, outputs: &[SigElement]) -> bool {
    const DEPTH_BEFORE_SHADER: u32 = 1 << 12;
    // Z_EXPORT_ENABLE, STENCIL_TEST_VAL_EXPORT_ENABLE,
    // STENCIL_OP_VAL_EXPORT_ENABLE, MASK_EXPORT_ENABLE.
    const EXPORTS: u32 = 0b111 | 1 << 8;
    let StageIo::Ps { db_shader_control, .. } = io else {
        return false;
    };
    // Coverage, depth, depth less-equal, depth greater-equal, stencil ref.
    db_shader_control & DEPTH_BEFORE_SHADER != 0
        && db_shader_control & EXPORTS == 0
        && !outputs.iter().any(|o| matches!(o.kind, 14 | 17 | 18 | 19 | 20))
}

impl<'a> Lower<'a> {
    fn new(
        x: &'a Parts<'a>,
        fixed: &'a Fixed<'a>,
        ieee: &'a IeeeUses,
        bad: &'a HashMap<Value, Why>,
        ask: &'a HashSet<usize>,
        together: &'a HashSet<usize>,
        wavewise: &'a HashSet<usize>,
    ) -> Self {
        let p = x.p;
        let mut s = Shader::new(x.native.stage == HwStage::Ps);
        s.inputs = x.inputs.clone();
        s.outputs = x.outputs.clone();
        let quad_mask = s.pixel && QUAD_MASK.get();
        if quad_mask && !s.inputs.iter().any(|e| e.kind == 3) {
            // (in a row of its own after the program's)
            let row = s.inputs.iter().filter_map(|e| e.row).map(|r| r + 1).max().unwrap_or(0);
            s.inputs.push(SigElement {
                name: "SV_Position".into(),
                index: 0,
                kind: 3,
                comp: 9,
                interp: 4,
                row: Some(row),
                col: 0,
                cols: 4,
                usage: 0,
                half: false,
            });
        }
        if !quad_mask && early_depth(&x.native.io, &x.outputs) {
            s.flags |= flags::EARLY_DEPTH;
        }
        s.ordered_views = super::by_hash::current_lowering().ordered_views;
        let insts = || p.blocks.iter().flat_map(|b| &b.insts);
        let writes_uavs = insts().any(|i| {
            matches!(i.fields, Fields::Image { .. } | Fields::Buffer { .. })
                && (i.name().contains("store") || i.name().contains("atomic"))
        });
        // A compute program whose threads hand each other data through memory across its group
        // barriers (writes and reads of views, `s_barrier`): mark its UAVs globally coherent.
        // The console runs a group on one CU (shared vector cache); an AMD RDNA host runs it
        // on a WGP (two CUs with separate caches), where a read after the barrier can observe
        // stale bytes rewritten by the other CU (tearing NPC mouths in `0aa7934094794dbf`,
        // #1119). On for AMD hosts; `LARP_COHERENT_VIEWS=0`/`1` forces it. (Ported from
        // blueoutpost/CNF-Larp-linux-amd.)
        if matches!(x.native.stage, HwStage::Cs)
            && writes_uavs
            && insts().any(|i| i.name() == "s_barrier")
            && insts().any(|i| {
                matches!(i.fields, Fields::Image { .. } | Fields::Buffer { .. })
                    && i.name().contains("load")
            })
            && coherent_views_enabled()
        {
            s.coherent_views = true;
        }
        let mut console_lanes = false;
        // LDS accesses get a group barrier each (a console wave split in two host waves)
        let mut split_lds = false;
        // with `split_lds`, LDS accesses in lane branches: the blocks every lane runs, and
        // where the host waves meet around those branches (`lds_meetings`)
        let mut lds_meet: Option<(Vec<bool>, Vec<Meetings>)> = None;
        // with `split_lds`, the meetings left out (`lds_left_out`)
        let mut lds_left = LdsLeft::default();
        // a console wave64 program in two host waves of 32 (`exchange`)
        let mut exchange: Option<(u32, bool, Vec<bool>)> = None;
        let mut exchange_extra: Option<u32> = None;
        // a console wave64 program in host waves of 32: the LDS dword of `wave_base`'s counter
        let mut halves: Option<u32> = None;
        // by hash: the blocks every lane runs are those the whole console wave reaches together
        let mut alike: Option<super::alike::Alike> = None;
        let mut batch_slots: Option<(u32, u32)> = None;
        let mut gone_slot: Option<u32> = None;
        if let StageIo::Cs(cs) = x.native.io {
            s.threads = Some(cs.threads);
            s.lds_dwords = cs.lds_bytes() / 4;
            // by hash: the LDS the program's own arrays take, short of what the console allocates
            let own_barriers = super::by_hash::current_lowering().own_barriers;
            if let Some(own) = own_barriers {
                s.lds_dwords = s.lds_dwords.min(own);
            }
            // each host wave on its own, with no barrier but the console's ([`super::by_hash::OWN_BARRIERS`])
            let own_barriers = own_barriers.is_some() && LOCAL_WAVES.get();
            // Code reading other lanes needs the console's wave size and
            // lane order; so do lane masks read as numbers, and LDS shared
            // within one wave, where the console compiler leaves out barriers.
            console_lanes = insts().any(|i| {
                let n = i.name();
                implicit_derivatives(n)
                    || n.starts_with("ds_swizzle")
                    || n.contains("permute")
                    || n.starts_with("v_mbcnt")
                    || matches!(n, "v_readlane_b32" | "v_writelane_b32")
                    || matches!(&i.fields, Fields::Valu(v) if v.dpp.is_some())
                    || reads_mask_as_data(x.st, i)
            }) || lane_constant_masks(x.st)
                // (a branch the wave takes together asks the wave)
                || !x.st.wide.is_empty();
            let mut wave = if x.native.wave64 { 64 } else { 32 };
            let group = cs.threads.iter().product::<u32>();
            let one_wave = group <= wave;
            // A host whose waves are at most 32 lanes (NVIDIA) refuses `WaveSize(64)`. A console
            // wave64 program whose cross-lane code stays inside 32-lane halves – DPP rows,
            // `ds_swizzle`, `v_permlane16` / `v_permlanex16`, which the ISA confines there – runs
            // exactly in waves of 32: the thread relabelling makes each host wave one half of a
            // console wave (lanes 32k..32k+31); so does `ds_bpermute`, which permutes within
            // each half of a wave of 64. Not when it crosses halves (`v_mbcnt`,
            // `v_readlane`, `v_writelane`, `ds_permute`, masks as numbers or lane-constant
            // masks), nor when LDS may be shared within the console wave without barriers (a
            // group over 32 threads with LDS): those still need 64-lane waves.
            if wave == 64 && host_uses_wave32() && (console_lanes || one_wave && s.lds_dwords > 0) {
                let crosses = insts().any(|i| {
                    let n = i.name();
                    n.starts_with("v_mbcnt")
                        || matches!(n, "v_readlane_b32" | "v_writelane_b32")
                        || n.starts_with("ds_permute")
                        || reads_mask_as_data(x.st, i)
                }) || lane_constant_masks(x.st)
                    || !x.st.wide.is_empty();
                if !crosses && (s.lds_dwords == 0 || group <= 32) {
                    wave = 32;
                } else {
                    // (Groups of several console waves too: each console wave is two host
                    // waves, which exchange through their own pair of dwords.)
                    // LDS the console shares within its one wave without barriers: split into
                    // two waves of 32, a group barrier before every LDS access keeps their order
                    // – where every thread of the group gets there (no lane branch around it,
                    // no guard), else a barrier would hang the group
                    let lds = |i: &Inst| {
                        matches!(i.fields, Fields::Ds { .. })
                            && !(i.name().starts_with("ds_swizzle") || i.name().contains("permute"))
                    };
                    if super::by_hash::current_lowering().alike {
                        alike = super::alike::find(p, x.st, &x.res.waterfall.reads);
                    }
                    let every = match &alike {
                        Some(a) => Some(a.all.clone()),
                        None => fixed.whole_blocks(x.st).map(<[bool]>::to_vec),
                    };
                    if let Some(all) = every {
                        let within = |blocks: &[bool]| {
                            p.blocks.iter().enumerate().all(|(b, blk)| {
                                blk.insts.iter().all(|inst| {
                                    !lds(inst) || blocks.get(b).copied().unwrap_or(false)
                                })
                            })
                        };
                        let split = s.lds_dwords > 0 && group > 32;
                        let mut lds_ok = !split || within(&all);
                        // A barrier is passed by every thread of the group, each time: not so
                        // in the test of a loop each lane leaves on its own, which the lanes
                        // pass a different number of times ([`own_loop_tests`]) – a thread
                        // that left early would wait at the barrier behind the loop while the
                        // others wait at this one, and from there on the group's barriers are
                        // no longer the same ones for all (CS_SortRayTiles, a1bf269d5b19f025:
                        // its four loops over a thread's share of the tile list, `ds_add_u32`
                        // and `ds_add_rtn_u32` in them; on an RTX 5090 tiles drop out of the
                        // list whenever the host waves of the group go around a different
                        // number of times). For the accesses' barriers such a block counts
                        // with those only some lanes run: the waves meet before the loop and
                        // behind it ([`lds_meetings`]), as the console has no barrier in the
                        // loop either. Where that cannot keep the order (a read and a write
                        // in the loop) the accesses keep their barriers as before.
                        let tests = own_loop_tests(x.st).unwrap_or_default();
                        let once: Vec<bool> = all
                            .iter()
                            .enumerate()
                            .map(|(b, &a)| a && !tests.get(b).copied().unwrap_or(false))
                            .collect();
                        if split && !own_barriers && !within(&once) {
                            let lane = half_lane(p, x.native);
                            if let Some(meet) = lds_meetings(p, x.st, &once, lane) {
                                lds_meet = Some((once, meet));
                                lds_ok = true;
                            } else if !lds_ok
                                && let Some(meet) = lds_meetings(p, x.st, &all, lane)
                            {
                                lds_meet = Some((all.clone(), meet));
                                lds_ok = true;
                            }
                        }
                        if !lds_ok && !own_barriers {
                            // (the blocks whose LDS accesses not every lane runs: with the
                            // branches around them taken wave-wide they get their barriers)
                            for (b, blk) in p.blocks.iter().enumerate() {
                                if !all.get(b).copied().unwrap_or(false) && blk.insts.iter().any(lds) {
                                    need(b);
                                }
                            }
                        }
                        if lds_ok || own_barriers {
                            wave = 32;
                            split_lds = s.lds_dwords > 0 && group > 32 && !own_barriers;
                            if split_lds {
                                // (over the blocks the accesses' meetings were placed by: with
                                // `lds_meet`, its own, which leave out the tests of loops each
                                // lane leaves on its own)
                                let (blocks, meet) = match &lds_meet {
                                    Some((blocks, meet)) => (&blocks[..], Some(&meet[..])),
                                    None => (&all[..], None),
                                };
                                lds_left = lds_left_out(p, x.st, blocks, meet);
                            }
                            if crosses {
                                // lanes 32..63 are the other host wave: masks, lane reads and lane
                                // numbers go through two exchange dwords past the program's LDS
                                // (none for host waves on their own, which exchange nothing)
                                exchange = Some((s.lds_dwords, group <= 32, all));
                                if !own_barriers {
                                    s.lds_dwords += 2 * group.div_ceil(64);
                                }
                                // by hash: a dword for each lane read of the block that has
                                // the most, per console wave
                                if super::by_hash::current_lowering().batch && group > 32 {
                                    let most = p
                                        .blocks
                                        .iter()
                                        .map(|blk| blk.insts.iter().filter(|i| i.name() == "v_readlane_b32").count())
                                        .max()
                                        .unwrap_or(0) as u32;
                                    if most > 1 {
                                        batch_slots = Some((s.lds_dwords, most));
                                        s.lds_dwords += most * group.div_ceil(64);
                                    }
                                }
                            }
                        }
                    }
                }
            }
            if wave == 32 && x.native.wave64 {
                // console threads go to host waves in the order the waves take them (`wave_base`)
                halves = Some(s.lds_dwords);
                s.lds_dwords += 1;
            }
            // a stripped form: one dword per host wave of a group, for the waves to say
            // together whether a lane is left at a branch the form left out (`gone`)
            if group > 32 && !fixed.left.is_empty() {
                gone_slot = Some(s.lds_dwords);
                s.lds_dwords += group.div_ceil(32);
            }
            // P4-4 (4.1): reserve a second 2-dword-per-console-wave exchange slot for
            // paired exchanges (`v_readfirstlane_b32`, `active_f64_sum`: 4 -> 2 barriers),
            // strictly respecting the 32 KiB (8192-dword) compute LDS limit.
            const MAX_CS_LDS_DWORDS: u32 = 8192;
            if exchange.as_ref().is_some_and(|e| !e.1) && !own_barriers && !LOCAL_WAVES.get() {
                let extra = 2 * group.div_ceil(64);
                if s.lds_dwords
                    .checked_add(extra)
                    .is_some_and(|n| n <= MAX_CS_LDS_DWORDS)
                {
                    exchange_extra = Some(s.lds_dwords);
                    s.lds_dwords += extra;
                }
            }
            if console_lanes || one_wave && s.lds_dwords > 0 {
                s.wave_size = Some(wave);
            }
        }
        let mut no_barrier = HashSet::new();
        let mut mesh_alloc = None;
        if let StageIo::Ms(ms) = &x.native.io {
            s.prims = x.prims.clone();
            s.threads = Some([ms.threads, 1, 1]);
            s.lds_dwords = ms.lds_bytes.div_ceil(4);
            s.mesh = Some(super::shader::Mesh {
                max_vertices: ms.max_vertices,
                max_primitives: ms.max_primitives,
                topology: ms.topology,
            });
            // Barriers order the lanes' LDS accesses; the console's
            // allocation request needs them too, but the host does not. One
            // lane sends that request, and what it dominates (the path for
            // counts out of range) runs in that lane alone, so its barrier
            // would hang the host.
            let order = crate::ir::reverse_postorder(&p.blocks);
            let mut index = vec![usize::MAX; p.blocks.len()];
            for (n, &b) in order.iter().enumerate() {
                index[b] = n;
            }
            let idom = crate::ir::idoms(&p.blocks, &order, &index);
            let alloc: Vec<usize> = (0..p.blocks.len())
                .filter(|&b| {
                    p.blocks[b].insts.iter().any(|i| {
                        i.name() == "s_sendmsg"
                            && matches!(i.fields, Fields::Sopp { imm } if imm & 0xF == GS_ALLOC_REQ)
                    })
                })
                .collect();
            for &b in &order {
                let mut d = b;
                let dominated = loop {
                    if alloc.contains(&d) {
                        break true;
                    }
                    if idom[d] == d || idom[d] == usize::MAX {
                        break false;
                    }
                    d = idom[d];
                };
                if ms.lds_bytes == 0 || dominated {
                    no_barrier.insert(b);
                }
            }
            mesh_alloc = find_mesh_alloc(
                p,
                x.st,
                x.io,
                x.res,
                bad,
                fixed,
                &order,
                &index,
                &idom,
                x.native.wave64,
                ms.threads,
                ms.max_primitives,
                s.lds_dwords,
            );
            if let Some(plan) = &mesh_alloc
                && let Some(slot) = plan.lds_slot
            {
                s.lds_dwords = slot + 2;
            }
        }
        let own_bits: super::own_bits::OwnBits = match &exchange {
            Some((_, false, _)) if !LOCAL_WAVES.get() => {
                super::own_bits::find(p, x.st)
            }
            _ => Default::default(),
        };
        let made_of = match &exchange {
            Some((_, false, all)) if CONSOLE_BRANCHES.get() && !LOCAL_WAVES.get() => {
                let mut per_lane = x.res.waterfall.reads.clone();
                per_lane.extend(own_bits.totals.iter().chain(&own_bits.alike).copied());
                scalar_made(p, x.st, all, &per_lane)
            }
            _ => Made::default(),
        };
        // a console wave in two host waves that exchange: the first-lane reads that need no
        // exchange ([`with_made`])
        let scalars = match &exchange {
            Some((_, false, all)) if !LOCAL_WAVES.get() && MADE.get() => super::made::find(p, x.st, all),
            _ => Default::default(),
        };
        Lower {
            s,
            x,
            bad,
            lane_fail: FxHashMap::default(),
            vals: FxHashMap::default(),
            floats: FxHashMap::default(),
            f16_vals: FxHashMap::default(),
            block: vec![None; p.blocks.len()],
            cur: 0,
            bools: HashMap::new(),
            reordered: Reordered::new(&x.st.bools),
            lane_bits: FxHashMap::default(),
            phi_at: &fixed.phi_at,
            readers: &fixed.readers,
            mask_phis: FxHashMap::default(),
            pending_masks: Vec::new(),
            data_phis: Vec::new(),
            read_phis: HashSet::new(),
            stale: HashSet::new(),
            params: &fixed.params,
            user_data: None,
            user_reads: BTreeMap::new(),
            half_views: Default::default(),
            half_accesses: 0,
            constant_reads: BTreeMap::new(),
            slot_entries: Default::default(),
            halves_only: Default::default(),
            samplers: Vec::new(),
            descriptors: &fixed.descriptors,
            scalar: &fixed.scalar,
            exports: &fixed.exports,
            color_outputs: &fixed.color_outputs,
            interps: &fixed.interps,
            handles: HashMap::new(),
            strides: HashMap::new(),
            composite_strides: HashMap::new(),
            pending_slot_words: Vec::new(),
            pending_descriptor_phis: Vec::new(),
            #[cfg(test)]
            slot_word_composites_emitted: 0,
            #[cfg(test)]
            slot_word_loads_emitted: 0,
            shifts: HashMap::new(),
            listed_shifts: HashMap::new(),
            constants: HashMap::new(),
            edges: HashMap::new(),
            exported: vec![false; p.blocks.len()],
            rpo: vec![usize::MAX; p.blocks.len()],
            tail: vec![None; p.blocks.len()],
            writes_uavs: fixed.writes_uavs,
            src0: None,
            console_lanes,
            split_lds,
            lds_meet,
            lds_left,
            lds_counts: [0; 2],
            local: exchange.is_some() && LOCAL_WAVES.get(),
            local_ok: false,
            local_any: LOCAL_ANY.get(),
            uniform: match &exchange {
                Some((_, false, all)) if !LOCAL_WAVES.get() => lane_uniform(p, x.st, all),
                _ => HashSet::new(),
            },
            whole_blocks: &fixed.whole_blocks,
            joined_alike_memo: std::cell::RefCell::new(HashMap::new()),
            split_join_needed: std::cell::Cell::new(false),
            alike: if exchange.as_ref().is_some_and(|e| !e.1) && !LOCAL_WAVES.get() { alike } else { None },
            batch_slots: if LOCAL_WAVES.get() { None } else { batch_slots },
            lane_batch: HashMap::new(),
            own_bits,
            exchange,
            exchange_extra,
            clane: None,
            pair: None,
            pair_extra: None,
            wave64_ballots: HashMap::new(),
            guard_depth: 0,
            halves,
            wave_base: None,
            flat: None,
            mesh_alloc,
            mesh_counts: None,
            mbcnt_lo_all: HashMap::new(),
            no_barrier,
            half_outputs: &fixed.half_outputs,
            mask_data: match x.native.stage {
                HwStage::Cs => MaskData::Console,
                HwStage::Ps | HwStage::Vs => MaskData::Host,
                _ => MaskData::None,
            },
            mask_ok: false,
            ballots: FxHashMap::default(),
            balloting: HashSet::new(),
            def_block: &fixed.def_block,
            cur_ir: 0,
            cur_site: (0, 0),
            made_of,
            made: FxHashMap::default(),
            made_phis: Vec::new(),
            unguarded: false,
            cur_inst: 0,
            scalars,
            free: FxHashMap::default(),
            free_on: false,
            free_phis: Vec::new(),
            free_bits: HashSet::new(),
            sections: HashMap::new(),
            section_out: HashSet::new(),
            code_table: None,
            counters: HashMap::new(),
            latch_next: HashMap::new(),
            abort: None,
            rules: super::by_hash::current(),
            meets: Vec::new(),
            every: &fixed.every,
            quad_live: HashMap::new(),
            quad_live_on: HashSet::new(),
            quad_whole: None,
            quad_pos: None,
            quad_every: None,
            left: &fixed.left,
            inner: vec![None; p.blocks.len()],
            ways: Vec::new(),
            gone: HashMap::new(),
            ask,
            together,
            wavewise,
            gone_slot,
            gone_own: None,
            span: None,
            live_guards: HashMap::new(),
            float_modes: &fixed.float_modes,
            float_mode: FloatMode::INITIAL,
            ieee,
            ray_queries: HashMap::new(),
            user_zero: None,
            user_zero_loading: false,
        }
    }

    /// The dword of the program's code at byte `byte` (a constant table
    /// the compiler appends to the code), as an internal constant array.
    // shortcut: an index outside the table reads its last dword (the
    // console would read whatever memory follows the code).
    fn code_dword(&mut self, byte: V) -> Result<V, Why> {
        let (g, base, len) = match self.code_table {
            Some(t) => t,
            None => {
                let first = self
                    .x
                    .res
                    .scalar
                    .iter()
                    .map(|s| s.1)
                    .chain(self.x.res.descriptors.iter().flat_map(|d| {
                        d.source.leaves().into_iter().filter_map(|l| match l {
                            Source::Built { address, .. } => Some(*address),
                            _ => None,
                        })
                    }))
                    .filter(|a| a.param == CODE)
                    .map(|a| a.offset & !3)
                    .min()
                    .ok_or("a code table")?;
                // The table is what the compiler appends after the last
                // instruction. An address whose constant part lies lower
                // (the `s_getpc_b64` base with the table's offset in its
                // computed term) took the instructions in as well: 4432
                // and 4592 dwords for 77a7af30c430cd16 and d9978c76c746d809,
                // that now keep 165 and 158. The host keeps the array per
                // thread in local memory (NVIDIA: 17744 and 18384 bytes), and
                // that times the card's resident threads passes 2^32 bytes.
                let code_end = self
                    .x
                    .p
                    .blocks
                    .iter()
                    .flat_map(|b| b.insts.iter())
                    .map(|i| i.machine.offset + 4 * i.machine.words.len())
                    .max()
                    .unwrap_or(0) as u32;
                // (No bytes after the instructions: keep the old table.)
                let first = if (code_end as usize) < self.x.native.code.len() {
                    first.max(code_end & !3)
                } else {
                    first
                };
                let code = &self.x.native.code;
                let words: Vec<u32> = code
                    .get(first as usize..)
                    .ok_or("a code table past the code")?
                    .chunks(4)
                    .map(|c| {
                        let mut w = [0u8; 4];
                        w[..c.len()].copy_from_slice(c);
                        u32::from_le_bytes(w)
                    })
                    .collect();
                if words.is_empty() {
                    return Err("a code table past the code");
                }
                let elems: Vec<V> = words.iter().map(|&w| self.s.m.i32(w)).collect();
                let arr = self.s.m.array(words.len() as u32, self.s.t.i32);
                let init = self.s.m.aggregate(arr, &elems);
                let g = self.s.m.constant_global("code", init);
                let t = (g, first, words.len() as u32);
                self.code_table = Some(t);
                t
            }
        };
        let c = self.cur;
        let k = self.s.m.i32(base);
        let rel = self.s.m.bin(c, Bin::Sub, byte, k);
        let two = self.s.m.i32(2);
        let index = self.s.m.bin(c, Bin::LShr, rel, two);
        let last = self.s.m.i32(len - 1);
        let over = self.s.m.cmp(c, pred::IUGT, index, last);
        let index = self.s.m.select(c, over, last, index);
        let at = self.s.m.element(c, g, index);
        Ok(self.s.m.load(c, at))
    }

    /// A global memory load (`global_load_*`): from the program's constant
    /// table, or from a root SRV at the address the title sets.
    fn flat(&mut self, inst: &Inst, b: usize, i: usize) -> Result<(), Why> {
        let Fields::Flat { dst, .. } = &inst.fields else {
            unreachable!()
        };
        let name = inst.name();
        if self.scalar.get(&(b, i)).is_some_and(|a| a.param == MEMORY) {
            return self.memory_flat(inst, b, i);
        }
        let rest = name
            .strip_prefix("global_load_")
            .ok_or("a global memory write")?;
        let (n, sub) = match rest {
            "dword" => (1, None),
            "dwordx2" => (2, None),
            "dwordx3" => (3, None),
            "dwordx4" => (4, None),
            "ubyte" => (1, Some((8, false))),
            "sbyte" => (1, Some((8, true))),
            "ushort" => (1, Some((16, false))),
            "sshort" => (1, Some((16, true))),
            _ => return Err(name),
        };
        let a = *self
            .scalar
            .get(&(b, i))
            .ok_or("an untracked global address")?;
        let guard = self.guard(b, i)?;
        let Some(Operand::Vector { reg, .. }) = *dst else {
            return Err("a global load result");
        };
        let c = self.cur;
        let mut off = self.s.m.i32(a.offset);
        if let Some(d) = a.dynamic {
            let d = self.i32_of(d)?;
            off = self.s.m.bin(c, Bin::Add, off, d);
        }
        let bias = if a.param == CODE {
            None
        } else {
            self.root_bias(a.param)
        };
        let max_bias = if bias.is_some() { 15 } else { 0 };
        let max_step = if sub.is_some() { 0 } else { 4 * (n - 1) };
        // `root_bias` is at most 15 and `4 * k <= max_step`, so
        // `off <= 0x7fff_ffc0 - max_bias - max_step` guarantees every dword
        // byte offset stays `<= 0x7fff_ffc0`.
        let proven = self.s.m.known_u32_max(off, 12) <= 0x7fff_ffc0 - max_bias - max_step;
        let h = if a.param == CODE {
            None
        } else {
            let src = Source::Built {
                address: a,
                bits: 0,
                words: [0, 0],
            };
            if let Some(bias) = bias {
                off = self.s.m.bin(c, Bin::Add, off, bias);
            }
            Some(self.handle((b, i), &src, false, (11, 0))?)
        };
        let dword = |l: &mut Self, byte: V| -> Result<V, Why> {
            match h {
                None => l.code_dword(byte),
                Some(h) => {
                    let c = l.cur;
                    let r = l.s.raw_buffer_load_i32(c, h, byte, 1, 4, proven);
                    Ok(l.s.m.extract(c, r, 0))
                }
            }
        };
        for k in 0..n {
            let x = match sub {
                None => {
                    let four = self.s.m.i32(4 * k);
                    let at = self.s.m.bin(c, Bin::Add, off, four);
                    dword(self, at)?
                }
                Some((width, signed)) => {
                    // shortcut: the field is taken not to cross a dword.
                    let (not3, three) = (self.s.m.i32(!3), self.s.m.i32(3));
                    let at = self.s.m.bin(c, Bin::And, off, not3);
                    let w = dword(self, at)?;
                    let byte = self.s.m.bin(c, Bin::And, off, three);
                    let sh = self.s.m.bin(c, Bin::Shl, byte, three);
                    let x = self.s.m.bin(c, Bin::LShr, w, sh);
                    let left = self.s.m.i32(32 - width);
                    let x = self.s.m.bin(c, Bin::Shl, x, left);
                    self.s
                        .m
                        .bin(c, if signed { Bin::AShr } else { Bin::LShr }, x, left)
                }
            };
            self.write(inst, Reg::V(reg + k as u8), x, guard);
        }
        Ok(())
    }

    /// Finds the whole-wave sections and the values they leave.
    fn find_sections(&mut self) {
        let p = self.x.p;
        let mut inside: HashMap<Value, (usize, usize, usize)> = HashMap::new();
        for b in 0..p.blocks.len() {
            let mut found = super::wave::sections(p, b);
            // The section simulator follows lane arithmetic. Execute scalar
            // MODE updates and their consumers through the normal lowering.
            if !self.ieee.reads.is_empty() {
                found.retain(|&start, section| {
                    !(start + 1..section.end).any(|i| {
                        self.ieee.reads.contains(&(b, i))
                            || p.blocks[b].insts[i].write(Reg::ModeIeee).is_some_and(|v| self.ieee.runtime.contains(&v))
                    })
                });
            }
            for (&start, sec) in &found {
                for i in start + 1..sec.end {
                    for &(_, w) in &p.blocks[b].insts[i].writes {
                        inside.insert(w, (b, start, sec.end));
                    }
                }
            }
            if !found.is_empty() {
                self.sections.insert(b, found);
            }
        }
        if inside.is_empty() {
            return;
        }
        for (b, block) in p.blocks.iter().enumerate() {
            for phi in &block.phis {
                self.section_out
                    .extend(phi.args.iter().filter(|a| inside.contains_key(a)));
            }
            for (i, inst) in block.insts.iter().enumerate() {
                for &(_, r) in &inst.reads {
                    if let Some(&(sb, start, end)) = inside.get(&r)
                        && !(sb == b && i > start && i < end)
                    {
                        self.section_out.insert(r);
                    }
                }
            }
        }
    }

    /// An instruction inside a whole-wave section: the values that leave
    /// the section are made from what the simulation found them to be.
    fn section_inst(&mut self, b: usize, i: usize, start: usize) {
        const UNKNOWN: Why = "a whole-wave section step the simulation does not follow";
        let inst = &self.x.p.blocks[b].insts[i];
        for &(_, w) in &inst.writes {
            let val = if self.section_out.contains(&w) {
                let shape = self.sections[&b][&start].shapes.get(&w).copied();
                let own = self.own_bits.totals.contains(&w);
                match shape.ok_or(UNKNOWN).and_then(|sh| self.shape(sh, own)) {
                    Ok(x) => Val::I32(x),
                    Err(why) => Val::Missing(why),
                }
            } else {
                Val::Missing(UNKNOWN)
            };
            self.vals.insert(w, val);
        }
    }

    /// A value a whole-wave section leaves, as DXIL wave operations over the
    /// host's active lanes: the console's result with console lanes; on
    /// another wave size, what the HLSL wave operation the console compiler
    /// expanded gives on that wave.
    ///
    /// `own`: a wave OR that only steers a loop over each lane's own bits
    /// ([`super::own_bits`]); where two host waves cannot exchange their halves' ORs it is
    /// this host wave's.
    fn shape(&mut self, shape: super::wave::Shape, own: bool) -> Result<V, Why> {
        use super::wave::{Op, Shape};
        let (op, src, mask, ident, prefix) = match shape {
            Shape::K(k) => return Ok(self.s.m.i32(k)),
            Shape::Value(v) => return self.i32_of(v),
            Shape::Active(op, src, mask, ident) => (op, src, mask, ident, None),
            Shape::ActiveF64(lo, hi, mask, high) => {
                return self.active_f64_sum(lo, hi, mask, high);
            }
            Shape::Masked(src, mask, ident) => {
                let c = self.cur;
                let &m = self
                    .x
                    .st
                    .masks
                    .get(&mask)
                    .ok_or("a wave reduction's untracked mask")?;
                let on = self.boolean(m, c)?;
                let x = self.i32_of(src)?;
                let id = self.s.m.i32(ident);
                return Ok(self.s.m.select(c, on, x, id));
            }
            Shape::Prefix(op, src, mask, ident, inclusive) => {
                (op, src, mask, ident, Some(inclusive))
            }
        };
        // Mesh: no host wave size can be declared, so a reduction is over this host wave
        // only. A minimum or maximum is taken that way: the compiler's "next distinct
        // value" loop (the wave's minimum, then the lanes that hold it) serves every
        // lane however the lanes are divided into waves. A sum, a bit reduction or a
        // prefix would be of part of a console wave: still refused.
        if self.mask_data == MaskData::None
            && (prefix.is_some()
                || !matches!(
                    op,
                    Op::MinU | Op::MaxU | Op::MinI | Op::MaxI | Op::MinF | Op::MaxF
                ))
        {
            return Err("a wave reduction in a mesh shader");
        }
        let c = self.cur;
        let &m = self
            .x
            .st
            .masks
            .get(&mask)
            .ok_or("a wave reduction's untracked mask")?;
        let on = self.boolean(m, c)?;
        let x = self.i32_of(src)?;
        let id = self.s.m.i32(ident);
        let x = self.s.m.select(c, on, x, id);
        self.s.flags |= flags::WAVE_OPS;
        if op == Op::AddH {
            return match prefix {
                Some(_) => Err("a wave prefix of an operation other than a sum"),
                None => self.half_sum(x),
            };
        }
        let float = matches!(op, Op::AddF | Op::MinF | Op::MaxF);
        let (i32t, f32t) = (self.s.t.i32, self.s.t.f32);
        let arg = if float { self.as_float(x) } else { x };
        let ty = if float { f32t } else { i32t };
        let sfx = if float { "f32" } else { "i32" };
        let r = match (op, prefix) {
            (Op::AddU | Op::AddF, Some(inclusive)) => {
                let (k0, k1) = (self.s.m.i8(0), self.s.m.i8(1));
                let r = self.s.op(
                    c,
                    &format!("wavePrefixOp.{sfx}"),
                    Attr::NoUnwind,
                    ty,
                    121,
                    &[arg, k0, k1],
                );
                if inclusive {
                    self.s.m.bin(c, Bin::Add, r, arg)
                } else {
                    r
                }
            }
            (_, Some(_)) => return Err("a wave prefix of an operation other than a sum"),
            (Op::Or | Op::And | Op::Xor, None) => {
                let k = self.s.m.i8(match op {
                    Op::And => 0,
                    Op::Or => 1,
                    _ => 2,
                });
                self.s
                    .op(c, "waveActiveBit.i32", Attr::NoUnwind, i32t, 120, &[arg, k])
            }
            (_, None) => {
                let (code, unsigned) = match op {
                    Op::AddU => (0, 1),
                    Op::AddF => (0, 0),
                    Op::MinU => (2, 1),
                    Op::MaxU => (3, 1),
                    Op::MinI | Op::MinF => (2, 0),
                    _ => (3, 0),
                };
                let (k, u) = (self.s.m.i8(code), self.s.m.i8(unsigned));
                self.s.op(
                    c,
                    &format!("waveActiveOp.{sfx}"),
                    Attr::NoUnwind,
                    ty,
                    119,
                    &[arg, k, u],
                )
            }
        };
        // two host waves of 32 hold the console's 64 lanes: their results combine
        let r = if self.local || self.exchange.as_ref().is_some_and(|e| e.1) {
            // this host wave's own result (and prefix): each wave on its own, or a group of
            // 32 threads or fewer, which one host wave holds whole (combining with the 0 a
            // missing half "gives" broke AND, MIN and signed MAX)
            r
        } else if own && prefix.is_none() && op == Op::Or && !self.all_lanes(self.cur_ir) {
            // each thread walks the bits of this value and works only at its own, which the
            // host wave's OR holds: the same run as with the console wave's OR
            r
        } else if self.exchange.is_some() {
            if !self.all_lanes(self.cur_ir) {
                need(self.cur_ir);
                return Err("a wave reduction where not every lane runs");
            }
            let bits = |l: &mut Self, v: V| if float { l.as_int(v) } else { v };
            let back = |l: &mut Self, v: V| if float { l.as_float(v) } else { v };
            match prefix {
                Some(_) => {
                    // the upper half adds the lower half's total to its prefix
                    let (k0, ku) = (self.s.m.i8(0), self.s.m.i8(u8::from(!float)));
                    let total = self.s.op(c, &format!("waveActiveOp.{sfx}"), Attr::NoUnwind, ty, 119, &[arg, k0, ku]);
                    let tb = bits(self, total);
                    let c = self.cur;
                    let (lo, _) = self.exchange_halves(c, tb);
                    let lo = back(self, lo);
                    let cl = self.console_lane();
                    let k32 = self.s.m.i32(32);
                    let upper = self.s.m.cmp(c, pred::IUGE, cl, k32);
                    let zero = if float { self.s.m.f32(0) } else { self.s.m.i32(0) };
                    let add = self.s.m.select(c, upper, lo, zero);
                    self.s.m.bin(c, Bin::Add, r, add)
                }
                None => {
                    let rb = bits(self, r);
                    let c = self.cur;
                    let (lo, hi) = self.exchange_halves(c, rb);
                    let (lo, hi) = (back(self, lo), back(self, hi));
                    match op {
                        Op::AddU | Op::AddF => self.s.m.bin(c, Bin::Add, lo, hi),
                        Op::Or => self.s.m.bin(c, Bin::Or, lo, hi),
                        Op::And => self.s.m.bin(c, Bin::And, lo, hi),
                        Op::Xor => self.s.m.bin(c, Bin::Xor, lo, hi),
                        _ => {
                            // FMax 35, FMin 36, IMax 37, IMin 38, UMax 39, UMin 40
                            let code = match op {
                                Op::MaxF => 35,
                                Op::MinF => 36,
                                Op::MinU => 40,
                                Op::MaxU => 39,
                                Op::MinI => 38,
                                _ => 37,
                            };
                            self.s.op(c, &format!("binary.{sfx}"), Attr::ReadNone, ty, code, &[lo, hi])
                        }
                    }
                }
            }
        } else {
            r
        };
        Ok(if float { self.as_int(r) } else { r })
    }

    /// `WaveActiveSum` of 64-bit floats (`f64(lo, hi)` in active lanes, `+0.0` elsewhere),
    /// returning the low (`!high`) or high (`high`) 32-bit word.
    fn active_f64_sum(
        &mut self,
        lo: Value,
        hi: Value,
        mask: Value,
        high: bool,
    ) -> Result<V, Why> {
        if self.mask_data == MaskData::None {
            return Err("a wave reduction in a mesh shader");
        }
        let c = self.cur;
        let &m = self
            .x
            .st
            .masks
            .get(&mask)
            .ok_or("a wave reduction's untracked mask")?;
        let on = self.boolean(m, c)?;
        let lo = self.i32_of(lo)?;
        let hi = self.i32_of(hi)?;
        let z = self.s.m.i32(0);
        let lo = self.s.m.select(c, on, lo, z);
        let hi = self.s.m.select(c, on, hi, z);
        self.s.flags |= flags::WAVE_OPS | flags::DOUBLES;
        let f64t = self.s.m.double();
        let i32t = self.s.t.i32;
        let split_ty = self
            .s
            .m
            .named_struct("dx.types.splitdouble", vec![i32t, i32t]);
        let arg = self
            .s
            .op(c, "makeDouble.f64", Attr::ReadNone, f64t, 101, &[lo, hi]);
        let (k0, k0b) = (self.s.m.i8(0), self.s.m.i8(0));
        let sum = self
            .s
            .op(c, "waveActiveOp.f64", Attr::NoUnwind, f64t, 119, &[arg, k0, k0b]);
        let split = self
            .s
            .op(c, "splitDouble.f64", Attr::ReadNone, split_ty, 102, &[sum]);
        let mut r_lo = self.s.m.extract(c, split, 0);
        let mut r_hi = self.s.m.extract(c, split, 1);
        if self.exchange.is_some() {
            if !self.all_lanes(self.cur_ir) {
                need(self.cur_ir);
                return Err("a wave reduction where not every lane runs");
            }
            let ((lo0, lo1), (hi0, hi1)) = self.exchange_halves_pair(self.cur, r_lo, r_hi);
            let c = self.cur;
            let d0 = self
                .s
                .op(c, "makeDouble.f64", Attr::ReadNone, f64t, 101, &[lo0, hi0]);
            let d1 = self
                .s
                .op(c, "makeDouble.f64", Attr::ReadNone, f64t, 101, &[lo1, hi1]);
            let total = self.s.m.bin(c, Bin::Add, d0, d1);
            let split = self
                .s
                .op(c, "splitDouble.f64", Attr::ReadNone, split_ty, 102, &[total]);
            r_lo = self.s.m.extract(c, split, 0);
            r_hi = self.s.m.extract(c, split, 1);
        }
        Ok(if high { r_hi } else { r_lo })
    }

    /// A store through the typed UAV handle `h` that writes nothing (to the last index there
    /// is, past every view: the host drops it), so the handle counts as written as well as
    /// read. dxil-spirv declares a heap UAV handle only read as a view of its own marked
    /// NonWritable, and Mesa then takes its loads as free to reorder and cache: RADV leaves
    /// them in the CU's cache across a group barrier, and they miss what the group's waves on
    /// the WGP's other CU wrote through the handles that store (`Shader::coherent_views`).
    fn written_too(&mut self, c: usize, h: V, float: bool) {
        let iu = self.s.m.undef(self.s.t.i32);
        let past = self.s.m.i32(u32::MAX);
        let zero = self.s.m.i32(0);
        let zero = if float { self.as_float(zero) } else { zero };
        let mask = self.s.m.i8(0xF);
        let void = self.s.t.void;
        let name = if float { "bufferStore.f32" } else { "bufferStore.i32" };
        self.s.op(c, name, Attr::NoUnwind, void, 69, &[h, past, iu, zero, zero, zero, zero, mask]);
    }

    /// The sum of two 16-bit floats (the low halves of `a` and `b`) as the console's
    /// `v_add_f16` gives it: added in f32 and rounded to 16 bits as MODE says there
    /// ([`Self::f16_narrow`]).
    fn add_halves(&mut self, a: V, b: V) -> V {
        let c = self.cur;
        let f32t = self.s.t.f32;
        let low = self.s.m.i32(0xFFFF);
        let wide = |l: &mut Self, x: V| {
            let h = l.s.m.bin(c, Bin::And, x, low);
            l.s.op(c, "legacyF16ToF32", Attr::ReadNone, f32t, 131, &[h])
        };
        let (fa, fb) = (wide(self, a), wide(self, b));
        let f = self.s.m.bin(c, Bin::Add, fa, fb);
        self.f16_narrow(f)
    }

    /// `WaveActiveSum` of 16-bit floats (`x`: each lane's term in its low half, +0 in the
    /// lanes outside the mask), bit for bit as the console adds it: every addition rounds to
    /// 16 bits, so the order counts, and the compiler's is the balanced tree over the lanes
    /// in their order (lanes 2k and 2k+1, then pairs, ... then the wave's two halves;
    /// [`super::wave::buddies`]). Each lane adds its partner's partial sum, read from the
    /// lane whose number differs in one bit, step by step; two host waves of 32 then exchange
    /// their halves' sums for the last addition. The high half of the result is lane 0's,
    /// which no `v_add_f16` writes.
    /// On a host wave of 64 lanes where not every lane runs, the lanes that are elsewhere
    /// count as the console's do (it masks them to +0): a partner's partial sum is read from
    /// the first lane there is of the partner's run of lanes, and is +0 without one. Two host
    /// waves of 32 can only exchange where every lane runs: refused elsewhere, in a thread
    /// group that does not fill its waves, and for each half-wave on its own (half a sum is
    /// no sum).
    fn half_sum(&mut self, x: V) -> Result<V, Why> {
        const WHERE: Why = "a wave sum of 16-bit floats where not every lane runs";
        let threads = self
            .s
            .threads
            .ok_or("a wave sum of 16-bit floats outside compute")?;
        if threads.iter().product::<u32>() % 64 != 0 {
            return Err("a wave sum of 16-bit floats in a wave that is not full");
        }
        if self.local {
            return Err("a wave sum of 16-bit floats in a half-wave");
        }
        // two host waves of 32 that exchange, or one host wave of 64 lanes
        let halves = match (&self.exchange, self.s.wave_size) {
            (Some((_, false, _)), _) => true,
            (None, Some(64)) if self.x.p.wave64 => false,
            _ => return Err("a wave sum of 16-bit floats on these waves"),
        };
        let every = if halves {
            self.all_lanes(self.cur_ir)
        } else {
            all_lane_blocks(self.x.st).is_some_and(|all| all.get(self.cur_ir).copied().unwrap_or(false))
        };
        if !every && halves {
            need(self.cur_ir);
            return Err(WHERE);
        }
        let c = self.cur;
        let i32t = self.s.t.i32;
        let lane = self
            .s
            .op(c, "waveGetLaneIndex", Attr::ReadOnly, i32t, 111, &[]);
        let (high, low, zero) = (
            self.s.m.i32(0xFFFF_0000),
            self.s.m.i32(0xFFFF),
            self.s.m.i32(0),
        );
        // the lanes that are here, when not all are
        let here = (!every).then(|| {
            self.s.flags |= flags::WAVE_OPS;
            let four = self.s.m.named_struct("dx.types.fouri32", vec![i32t; 4]);
            let yes = self.s.m.bool(true);
            let r = self
                .s
                .op(c, "waveActiveBallot", Attr::NoUnwind, four, 116, &[yes]);
            (self.s.m.extract(c, r, 0), self.s.m.extract(c, r, 1))
        });
        // `v` of the first lane here of the `n` (a power of two) lanes from `base`: +0 of none
        let first_of = |l: &mut Self, v: V, base: V, n: u32| {
            let Some((lo, hi)) = here else {
                return l.read_lane(v, base);
            };
            let (k31, k32) = (l.s.m.i32(31), l.s.m.i32(32));
            let lower = l.s.m.cmp(c, pred::IULT, base, k32);
            let word = l.s.m.select(c, lower, lo, hi);
            let shift = l.s.m.bin(c, Bin::And, base, k31);
            let word = l.s.m.bin(c, Bin::LShr, word, shift);
            let run = l.s.m.i32(u32::MAX >> (32 - n));
            let word = l.s.m.bin(c, Bin::And, word, run);
            let any = l.s.m.cmp(c, pred::NE, word, zero);
            let nth =
                l.s.op(c, "unaryBits.i32", Attr::ReadNone, i32t, 32, &[word]);
            let from = l.s.m.bin(c, Bin::Add, base, nth);
            // (no lane there: this one, which is here; the read is not used)
            let from = l.s.m.select(c, any, from, lane);
            let got = l.read_lane(v, from);
            l.s.m.select(c, any, got, zero)
        };
        let mut sum = x;
        for step in 0..if halves { 5 } else { 6 } {
            let bit = self.s.m.i32(1 << step);
            let mut partner = self.s.m.bin(c, Bin::Xor, lane, bit);
            if !every {
                let run = self.s.m.i32(!((1 << step) - 1));
                partner = self.s.m.bin(c, Bin::And, partner, run);
            }
            let theirs = first_of(self, sum, partner, 1 << step);
            sum = self.add_halves(sum, theirs);
        }
        let first = first_of(self, x, zero, 1);
        let first = self.s.m.bin(c, Bin::And, first, high);
        let sum = self.s.m.bin(c, Bin::And, sum, low);
        let mine = self.s.m.bin(c, Bin::Or, first, sum);
        if !halves {
            return Ok(mine);
        }
        let (lo, hi) = self.exchange_halves(c, mine);
        let c = self.cur;
        let total = self.add_halves(lo, hi);
        let total = self.s.m.bin(c, Bin::And, total, low);
        let first = self.s.m.bin(c, Bin::And, lo, high);
        Ok(self.s.m.bin(c, Bin::Or, first, total))
    }

    fn run(mut self) -> Result<Lowered, Stop> {
        #[cfg(test)]
        super::shader::HEAP_HANDLES.with(|h| h.borrow_mut().clear());
        let p = self.x.p;
        // Host lanes must not select MODE or its scalar sources separately.
        // An exact read also cannot use a program that has already left out an EXEC skip.
        if !self.ieee.reads.is_empty()
            && (self.local || ieee_lane_branches(self.x.st).next().is_some()
                || p.blocks.iter().any(|block| {
                    matches!(block.exit, Exit::Jump(_))
                        && block.insts.last().is_some_and(|inst| inst.name() == "s_cbranch_execz")
                }))
        {
            return Err(unsupported(0, IEEE_WAVE));
        }
        self.halves_only = self.places_read_as_halves();
        let order = crate::ir::reverse_postorder(&p.blocks);
        for (n, &b) in order.iter().enumerate() {
            self.rpo[b] = n;
        }
        for (n, &b) in order.iter().enumerate() {
            self.block[b] = Some(if n == 0 {
                self.s.entry
            } else {
                self.s.m.new_block()
            });
        }
        // Loop headers count iterations (`LOOP_LIMIT`), but those of loops
        // that count to a literal (`super::counted`): they end by what
        // the code states.
        let mut counted = None;
        for &b in &order {
            let back = |q: usize| self.block[q].is_some() && self.rpo[b] <= self.rpo[q];
            let header = p.blocks[b].preds.iter().any(|&q| back(q))
                && counted.get_or_insert_with(|| super::counted::Counted::new(p)).passes(b, back).is_none();
            if header {
                let blk = self.block[b].expect("reachable");
                let phi = self.s.m.phi(blk, self.s.t.i32);
                self.counters.insert(b, (phi, Vec::new()));
            }
        }
        if !self.left.is_empty() {
            // the innermost region around each block is that of the branch lowered last
            // (every region lies behind its branch, `ir::unfit`)
            for (k, site) in self.left.iter().enumerate() {
                for b in (0..p.blocks.len()).filter(|&b| site.region[b]) {
                    let later = |o: usize| self.rpo[self.left[o].block] < self.rpo[site.block];
                    if self.rpo[site.block] != usize::MAX && self.inner[b].is_none_or(later) {
                        self.inner[b] = Some(k);
                    }
                }
            }
            self.ways = crate::ir::ways(p);
        }
        self.cur = self.s.entry;
        self.find_sections();
        if let Some((b, Some(mut idx))) = self.mesh_alloc.as_ref().map(|p| p.alloc_at) {
            // Never let a whole-wave section skip silently disable M1: advance `idx`
            // past any skipped section `(start, sec.end)` containing `idx`.
            if let Some(secs) = self.sections.get(&b) {
                while let Some(end) = secs
                    .iter()
                    .find_map(|(&start, sec)| (idx > start && idx < sec.end).then_some(sec.end))
                {
                    idx = end;
                }
            }
            let crossed_exp = p.blocks[b]
                .insts
                .iter()
                .enumerate()
                .any(|(ei, inst)| ei < idx && matches!(inst.fields, Fields::Exp { .. }));
            if crossed_exp {
                self.mesh_alloc = None;
            } else if let Some(plan) = &mut self.mesh_alloc {
                plan.alloc_at = if idx < p.blocks[b].insts.len() {
                    (b, Some(idx))
                } else {
                    (b, None)
                };
            }
        }
        self.inputs()?;
        if self.s.pixel && QUAD_MASK.get() {
            let position = self.s.inputs.iter().position(|e| e.kind == 3).expect("declared in `Lower::new`");
            let mask = self.host_word(RootType::Other(super::shader::USER_QUAD_MASK), 0, 0);
            let entry = self.s.entry;
            self.s.kill_by_quad_mask(entry, position, mask);
        }
        if let Some(mesh) = self.s.mesh {
            let mesh = self.mesh_validate_and_clamp(mesh).map_err(|w| unsupported(0, w))?;
            if self.mesh_alloc.is_none() {
                self.mesh_prologue(mesh);
                self.block[order[0]] = Some(self.cur);
            }
        }
        for &b in &order {
            self.cur = self.block[b].expect("reachable");
            self.cur_ir = b;
            let preds: Vec<usize> = p.blocks[b]
                .preds
                .iter()
                .copied()
                .filter(|&q| self.block[q].is_some())
                .collect();
            self.exported[b] = !preds.is_empty() && preds.iter().all(|&q| self.exported_out(q));
            for (i, phi) in p.blocks[b].phis.iter().enumerate() {
                let val = match phi.reg {
                    Reg::S(c) if c == EXEC || c == EXEC + 1 => Val::Missing("a lane mask"),
                    _ if self.bad.contains_key(&phi.value) => Val::Missing(self.bad[&phi.value]),
                    Reg::ModeIeee if !self.ieee.runtime.contains(&phi.value) => continue,
                    Reg::Scc => {
                        let v = self.s.m.phi(self.cur, self.s.t.i1);
                        self.data_phis.push((v, b, i));
                        Val::Bit(v)
                    }
                    _ => {
                        let v = self.s.m.phi(self.cur, self.s.t.i32);
                        self.data_phis.push((v, b, i));
                        Val::I32(v)
                    }
                };
                if self.made_of.makes.contains(&phi.value) {
                    // a join of values made of scalars: the join of their numbers
                    let m = self.s.m.phi(self.cur, self.s.t.i32);
                    self.made_phis.push((m, b, i));
                    self.made.insert(phi.value, m);
                }
                self.vals.insert(phi.value, val);
                // a join of values made of scalars: what the scalars made, joined alike
                if self.scalars.needed.contains(&phi.value) && !self.bad.contains_key(&phi.value) {
                    let v = self.s.m.phi(self.cur, self.s.t.i32);
                    self.free_phis.push((v, b, i));
                    self.free.insert(phi.value, v);
                }
            }
            if self.lds_meet.as_ref().is_some_and(|(_, meet)| meet[b].start) {
                let left = self.lds_left.start.get(b).copied().unwrap_or(false);
                self.lds_counts[usize::from(left)] += 1;
                if !left {
                    self.lds_meeting();
                }
            }
            let mut i = 0;
            self.float_mode = self.float_modes[b];
            while i < p.blocks[b].insts.len() {
                if self
                    .mesh_alloc
                    .as_ref()
                    .is_some_and(|plan| plan.alloc_at == (b, Some(i)))
                {
                    self.close_span();
                    let plan = self.mesh_alloc.clone().expect("checked");
                    let offset = p.blocks[b].insts[i].machine.offset;
                    self.emit_mesh_alloc(&plan)
                        .map_err(|w| unsupported(offset, w))?;
                }
                self.inst(b, i)?;
                self.float_mode = self.float_mode.after(&p.blocks[b].insts[i]);
                if let Some(end) = self.sections.get(&b).and_then(|s| s.get(&i)).map(|s| s.end) {
                    self.close_span();
                    for j in i + 1..end {
                        self.section_inst(b, j, i);
                        self.float_mode = self.float_mode.after(&p.blocks[b].insts[j]);
                    }
                    i = end;
                    continue;
                }
                i += 1;
            }
            self.close_span();
            if self
                .mesh_alloc
                .as_ref()
                .is_some_and(|plan| plan.alloc_at == (b, None))
            {
                let plan = self.mesh_alloc.clone().expect("checked");
                let offset = p.blocks[b]
                    .insts
                    .last()
                    .map_or(p.blocks[b].offset, |inst| inst.machine.offset);
                self.emit_mesh_alloc(&plan)
                    .map_err(|w| unsupported(offset, w))?;
            }
            self.mask_ok = self.mask_data == MaskData::Console;
            if self.lds_meet.as_ref().is_some_and(|(_, meet)| meet[b].exit) {
                let left = self.lds_left.exit.get(b).copied().unwrap_or(false);
                self.lds_counts[usize::from(left)] += 1;
                if !left {
                    self.lds_meeting();
                }
            }
            self.tail[b] = Some(self.cur);
            self.exit(b)?;
        }
        debug_assert!(self.mesh_alloc.is_none() || self.mesh_counts.is_some());
        if self.split_join_needed.get() {
            return Err(unsupported(0, LANE_MASK));
        }
        self.fill_phis()?;
        self.settle_left()?;
        // A join made after the joins were filled would go out with no edge, which the host's
        // converter faults on: the program is refused instead.
        if !(self.pending_masks.is_empty()
            && self.made_phis.is_empty()
            && self.data_phis.is_empty()
            && self.free_phis.is_empty()
            && self.pending_slot_words.is_empty()
            && self.pending_descriptor_phis.is_empty())
        {
            return Err(unsupported(0, "a join made after the joins were filled"));
        }
        if LANE_PAIRS.get() {
            self.s.pair_lanes(MEETING_MODE).map_err(|w| unsupported(0, w))?;
        }
        let user_data = self.user_reads.values().copied().collect();
        self.s.samplers = self.samplers.len() as u32;
        let root_cbvs = self.s.root_cbvs.iter().map(|r| r.0).collect();
        let root_srvs = self.s.root_srvs.iter().map(|r| r.0).collect();
        let root_uavs = self.s.root_uavs.iter().map(|r| r.0).collect();
        let cmp_samplers = self.s.cmp_samplers;
        let wave_size = self.s.wave_size;
        #[cfg(all(test, windows))]
        let typed_buffer_accesses = self.s.m.typed_buffer_accesses()
            .map(|(name, props, mask)| (name.to_owned(), props, mask))
            .collect();
        #[cfg(test)]
        let user_rows = self.user_data.map_or_else(Vec::new, |h| self.s.m.cbuffer_rows(h));
        let dxil = {
            let _zone = larp_tracy::zone!("shader: write DXIL");
            self.s.finish()
        };
        Ok(Lowered {
            #[cfg(all(test, windows))]
            typed_buffer_accesses,
            #[cfg(test)]
            user_rows,
            #[cfg(test)]
            slot_word_composites_emitted: self.slot_word_composites_emitted,
            #[cfg(test)]
            slot_word_loads_emitted: self.slot_word_loads_emitted,
            wave_size,
            cmp_samplers,
            root_cbvs,
            root_srvs,
            root_uavs,
            half_views: std::mem::take(&mut self.half_views).into_iter().collect(),
            half_accesses: self.half_accesses,
            lds_meetings: self.lds_counts,
            constant_reads: self.constant_reads.iter().map(|(&(slot, dword), &(end, computed))| (slot, dword, end, computed)).collect(),
            slot_views: std::mem::take(&mut self.slot_entries).into_iter().collect(),
            dxil,
            user_data,
            samplers: self.samplers,
        })
    }

    fn exported_out(&self, b: usize) -> bool {
        self.exported[b] || self.has_done_export(b)
    }

    fn has_done_export(&self, b: usize) -> bool {
        (0..self.x.p.blocks[b].insts.len())
            .any(|i| self.exports.get(&(b, i)).is_some_and(|e| e.done))
    }

    /// Values of the program's input registers.
    fn inputs(&mut self) -> Result<(), Stop> {
        let io_inputs: HashMap<Value, Input> = self.x.io.inputs.iter().copied().collect();
        for &(reg, v) in &self.x.p.inputs {
            let val = match reg {
                Reg::S(_) if self.params.contains_key(&v) => continue, // loaded on first use
                // Most programs only interpolate with them: loaded on first
                // use as a value (`get`).
                Reg::V(_) if matches!(io_inputs.get(&v), Some(Input::Barycentric { .. })) => {
                    continue;
                }
                Reg::S(n) => match io_inputs.get(&v) {
                    Some(&input) => self.input(input),
                    // Above the SGPRs the hardware initializes, a register
                    // holds what the last wave left, so no program depends
                    // on it: a read the paths only seem to allow (a branch
                    // past the write, taken only with one past the read)
                    // reads zero, as VGPRs do.
                    None if n <= 105 && self.x.io.initialized_sgprs.is_some_and(|k| n >= k) => {
                        Val::I32(self.s.m.i32(0))
                    }
                    // A scalar parked in a VGPR lane (`ir::unspill`), read where the
                    // paths only seem to allow it before any save: the lane of a VGPR
                    // nobody wrote, and VGPRs nobody set read as zero.
                    None if n >= crate::ir::PARKED => Val::I32(self.s.m.i32(0)),
                    None => Val::Missing("a hardware SGPR input"),
                },
                Reg::Scc => Val::Missing("SCC on entry"),
                Reg::V(_) => match io_inputs.get(&v) {
                    Some(&input) => self.input(input),
                    // Registers no one set read as zero (the validator
                    // refuses reads of undef).
                    None => Val::I32(self.s.m.i32(0)),
                },
                Reg::ModeIeee => Val::Missing("initial HW_REG_MODE.IEEE"),
            };
            self.vals.insert(v, val);
        }
        Ok(())
    }

    fn input(&mut self, input: Input) -> Val {
        let (kind, col) = match input {
            Input::VertexId => (1, 0),
            Input::InstanceId => (2, 0),
            Input::Position(c) => (3, c),
            Input::Attribute { row, channel } => {
                return match self.find_input(row, channel) {
                    Some((id, col)) => self.load_input(id, col),
                    None => Val::Missing("a vertex input the signature lacks"),
                };
            }
            Input::Barycentric { kind, index } => return self.barycentric(kind, index),
            Input::PrimitiveId => return Val::Missing("the primitive id"),
            // The console code tests it against 0 (`v_cmp_ne_u32`), as the
            // host's value can be.
            Input::FrontFace => (13, 0),
            Input::ThreadIdInGroup(c) => return self.thread_id(c),
            Input::GroupId(c) => {
                let id = self.compute_id("groupId.i32", 94, c);
                if !self.one_dimensional() {
                    return id;
                }
                let Val::I32(id) = id else { unreachable!() };
                let base = self.host_word(RootType::Other(super::shader::USER_GROUP_BASE), 0, 0);
                return Val::I32(self.s.m.bin(self.s.entry, Bin::Add, id, base));
            }
            Input::GroupInfo => return Val::Missing("the thread-group info SGPR"),
            Input::MeshGroup => {
                let Val::I32(g) = self.compute_id("groupId.i32", 94, 0) else {
                    unreachable!()
                };
                let n = self.s.m.i32(self.x.mesh_stride);
                return Val::I32(self.s.m.bin(self.s.entry, Bin::Mul, g, n));
            }
            Input::MergedWaveInfo => {
                // shortcut: only the wave index (bits 24-27) is set; the
                // console's other bits (lane counts) are read by no program.
                let f = self.mesh_thread();
                let shift = self.s.m.i32(self.wave().trailing_zeros());
                let w = self.s.m.bin(self.s.entry, Bin::LShr, f, shift);
                let k24 = self.s.m.i32(24);
                return Val::I32(self.s.m.bin(self.s.entry, Bin::Shl, w, k24));
            }
            _ => return Val::Missing("a pixel system input"),
        };
        let free = self
            .s
            .inputs
            .iter()
            .filter_map(|e| e.row)
            .map(|r| r + 1)
            .max()
            .unwrap_or(0);
        let id = match self.s.inputs.iter().position(|e| e.kind == kind) {
            Some(id) => {
                if kind != 3 {
                    self.s.inputs[id].row.get_or_insert(free);
                }
                id
            }
            None if kind >= 3 => return Val::Missing("a pixel system input the signature lacks"),
            None => {
                // The console signature leaves out vertex and instance ids; PC
                // gives them a row after the others.
                let row = self
                    .s
                    .inputs
                    .iter()
                    .filter_map(|e| e.row)
                    .map(|r| r + 1)
                    .max()
                    .unwrap_or(0);
                self.s.inputs.push(SigElement {
                    name: ["", "SV_VertexID", "SV_InstanceID"][kind as usize].into(),
                    index: 0,
                    kind,
                    comp: 5,
                    interp: 0,
                    row: Some(row),
                    col: 0,
                    cols: 1,
                    usage: 0,
                    half: false,
                });
                self.s.inputs.len() - 1
            }
        };
        self.load_input(id, col)
    }

    /// A component of a compute thread or group id, read in the entry block.
    /// Whether the program is a compute program that reads its group's
    /// number in x alone, with room for a dword of the host's among its user data
    /// (the host's root signature holds 64 dwords, views included).
    fn one_dimensional(&self) -> bool {
        const MOST: u32 = 20;
        let reads = |c| self.x.io.inputs.iter().any(|i| i.1 == Input::GroupId(c));
        let words = self.x.native.layout.iter().map(|e| u32::from(e.user_data) + e.sgprs).max().unwrap_or(0);
        matches!(self.x.native.io, StageIo::Cs(_)) && reads(0) && !reads(1) && !reads(2) && words <= MOST && !crate::spill::is_spilled(self.x.native)
    }

    fn compute_id(&mut self, name: &str, opcode: u32, c: u8) -> Val {
        let (entry, c) = (self.s.entry, self.s.m.i32(u32::from(c)));
        Val::I32(
            self.s
                .op(entry, name, Attr::ReadNone, self.s.t.i32, opcode, &[c]),
        )
    }

    fn find_input(&self, row: u8, channel: u8) -> Option<(usize, u8)> {
        self.s.inputs.iter().enumerate().find_map(|(id, e)| {
            let r = e.row?;
            // `then`, not `then_some`: the channel is only past `col` when
            // the condition holds.
            (r == u32::from(row) && channel >= e.col && channel < e.col + e.cols)
                .then(|| (id, channel - e.col))
        })
    }

    fn load_input(&mut self, id: usize, col: u8) -> Val {
        if self.s.inputs[id].half {
            // shortcut: 16-bit vertex inputs (the fetch routine's) are not
            // unpacked; pixel inputs are (`interp`).
            return Val::Missing("a 16-bit input");
        }
        self.load_any_input(id, col)
    }

    /// An input element's channel as declared (16-bit ones as 32-bit floats).
    fn load_any_input(&mut self, id: usize, col: u8) -> Val {
        let e = &mut self.s.inputs[id];
        e.usage |= 1 << col;
        let (int, bit) = (e.comp != 9, e.comp == 1);
        let ty = if bit {
            self.s.t.i1
        } else if int {
            self.s.t.i32
        } else {
            self.s.t.f32
        };
        let suffix = if bit {
            ".i1"
        } else if int {
            ".i32"
        } else {
            ".f32"
        };
        let entry = self.s.entry;
        let args = [
            self.s.m.i32(id as u32),
            self.s.m.i32(0),
            self.s.m.i8(col),
            self.s.m.undef(self.s.t.i32),
        ];
        let v = self.s.op(
            entry,
            &format!("loadInput{suffix}"),
            Attr::ReadNone,
            ty,
            4,
            &args,
        );
        if bit {
            let z = self.s.m.cast(entry, Cast::ZExt, v, self.s.t.i32);
            Val::I32(z)
        } else if int {
            Val::I32(v)
        } else {
            Val::I32(self.s.m.cast(entry, Cast::Bitcast, v, self.s.t.i32))
        }
    }

    /// The DXIL form of an IR value.
    fn get(&mut self, v: Value) -> Result<Val, Why> {
        if self.phi_at.contains_key(&v) {
            self.read_phis.insert(v);
        }
        // an operand of an instruction that makes a value of scalars: what the scalars made
        // of it, which is the register's value in every lane that runs the instruction
        if self.free_on
            && let Some(&f) = self.free.get(&v)
        {
            return Ok(Val::I32(f));
        }
        let is_mask = self.x.st.masks.contains_key(&v) || self.x.st.highs.contains_key(&v);
        match self.vals.get(&v) {
            Some(&Val::Missing(_)) | None if self.mask_ok && is_mask => {
                return self.mask_dword(v).map(Val::I32);
            }
            Some(&Val::Missing(w)) => return Err(w),
            Some(&val) => return Ok(val),
            None => {}
        }
        if let Some(&(param, dword)) = self.params.get(&v) {
            let val = self.user(param, dword);
            self.vals.insert(v, val);
            return Ok(val);
        }
        if let Some(loaded) = self.lazy_barycentric(v) {
            loaded?;
            return Ok(self.vals[&v]);
        }
        Err("a value defined after its use")
    }

    /// Loads `v` if it is a barycentric input VGPR not loaded yet (see
    /// `inputs`): `None` if it is not one.
    fn lazy_barycentric(&mut self, v: Value) -> Option<Result<(), Why>> {
        let (kind, index) = self.x.io.inputs.iter().find_map(|&(w, i)| match i {
            Input::Barycentric { kind, index } if w == v => Some((kind, index)),
            _ => None,
        })?;
        let val = self.barycentric(kind, index);
        self.vals.insert(v, val);
        Some(match val {
            Val::Missing(w) => Err(w),
            _ => Ok(()),
        })
    }

    /// Barycentric `index` (0 i, 1 j) of `kind` as a value: a channel of
    /// `SV_Barycentrics` declared with the same interpolation mode.
    ///
    /// GFX10 interpolates P0 + i (P1 - P0) + j (P2 - P0), so i and j are
    /// the weights of vertices 1 and 2. The host's weights (x, y, z) are
    /// those of vertices 0, 1 and 2, vertex 0 being the provoking vertex,
    /// which is the console's P0 (`v_interp_mov` P0 is lowered to a flat
    /// input): i is y and j is z.
    /// shortcut: triangles only; on lines and points the console's i and j
    /// are not checked against the host's weights.
    fn barycentric(&mut self, kind: Barycentric, index: u8) -> Val {
        let Some(mode) = interp_mode(kind) else {
            return Val::Missing("pull-model barycentrics");
        };
        if index > 1 {
            return Val::Missing("pull-model barycentrics");
        }
        // One element per interpolation mode (the console's own, if its
        // signature declares one): DXIL allows two.
        let bary = |e: &SigElement| e.kind == 28;
        let id = match self
            .s
            .inputs
            .iter()
            .position(|e| bary(e) && (e.interp == mode || e.usage == 0))
        {
            Some(id) => id,
            None => {
                let index = self.s.inputs.iter().filter(|e| bary(e)).count() as u32;
                if index >= 2 {
                    return Val::Missing("barycentrics of a third interpolation mode");
                }
                // A system value the validator wants unpacked (packing
                // location -1), like other non-packed system values.
                self.s.inputs.push(SigElement {
                    name: "SV_Barycentrics".into(),
                    index,
                    kind: 28,
                    comp: 9,
                    interp: mode,
                    row: None,
                    col: 0,
                    cols: 3,
                    usage: 0,
                    half: false,
                });
                self.s.inputs.len() - 1
            }
        };
        let e = &mut self.s.inputs[id];
        if e.col != 0 || e.cols < 3 {
            return Val::Missing("a console barycentrics element without i and j");
        }
        e.row = None;
        e.interp = mode;
        self.s.flags |= flags::BARYCENTRICS;
        self.load_any_input(id, index + 1)
    }

    fn i32_of(&mut self, v: Value) -> Result<V, Why> {
        match self.get(v)? {
            Val::I32(x) => Ok(x),
            Val::Bit(x) => Ok(self.s.m.cast(self.cur, Cast::ZExt, x, self.s.t.i32)),
            Val::Missing(w) => Err(w),
        }
    }

    /// A user-data dword: a root parameter's value.
    fn user(&mut self, param: usize, dword: u32) -> Val {
        let rp = self.x.native.layout[param];
        match rp.root {
            RootType::ResourceHeap | RootType::SamplerHeap => return Val::I32(self.s.m.i32(0)),
            RootType::Constants | RootType::Table => {}
            _ => return Val::Missing("a root descriptor"),
        }
        let index = u32::from(rp.user_data) + dword - self.user_first();
        self.user_reads.insert(
            index,
            UserData {
                index,
                slot: rp.slot,
                root: rp.root,
                dword,
            },
        );
        Val::I32(self.user_at(index))
    }

    /// The user-data index that is dword 0 of the host's user data: 0, or
    /// 16 for a program with a spilled user-data table, whose parameters
    /// all sit at 16 and above. (The host's root signature has 64 dwords:
    /// a builder stage with constants up to index 45, eight root views,
    /// their biases and the memory directory would not fit with 16 dwords
    /// nothing reads in front.)
    fn user_first(&self) -> u32 {
        if crate::spill::is_spilled(self.x.native) {
            16
        } else {
            0
        }
    }

    /// A user-data dword no register of the console's holds: one the host
    /// computes when it binds (`root` says what, an `Other` code of
    /// `shader.rs`), placed after the layout's own dwords.
    fn host_word(&mut self, root: RootType, slot: u8, dword: u32) -> V {
        let known = self
            .user_reads
            .values()
            .find(|u| u.root == root && u.slot == slot && u.dword == dword)
            .map(|u| u.index);
        let index = match known {
            Some(index) => index,
            None => {
                let first = self.user_first();
                let layout = &self.x.native.layout;
                let mut index = layout
                    .iter()
                    .map(|e| u32::from(e.user_data) + e.sgprs)
                    .max()
                    .unwrap_or(0)
                    .saturating_sub(first);
                while self.user_reads.contains_key(&index) {
                    index += 1;
                }
                self.user_reads.insert(
                    index,
                    UserData {
                        index,
                        slot,
                        root,
                        dword,
                    },
                );
                index
            }
        };
        self.user_at(index)
    }

    /// User-data dword `index`, loaded in the entry block.
    fn user_at(&mut self, index: u32) -> V {
        self.s.user_data = self.s.user_data.max(index + 1);
        let h = match self.user_data {
            Some(h) => h,
            None => {
                let h = self.s.user_data_handle();
                self.user_data = Some(h);
                h
            }
        };
        let entry = self.s.entry;
        let row = self.s.m.i32(index / 4);
        // The row plus a dword the host sets to 0 (`USER_ZERO`, which says why).
        let row = if self.user_zero_loading || !user_zero_wanted(self.x.native.stage) {
            row
        } else {
            let zero = match self.user_zero {
                Some(z) => z,
                None => {
                    self.user_zero_loading = true;
                    let z = self.host_word(RootType::Other(super::shader::USER_ZERO), 0, 0);
                    self.user_zero_loading = false;
                    self.user_zero = Some(z);
                    z
                }
            };
            self.s.m.bin(entry, Bin::Add, row, zero)
        };
        let r = self.s.op(
            entry,
            "cbufferLoadLegacy.i32",
            Attr::ReadOnly,
            self.s.t.cbuf_ret,
            59,
            &[h, row],
        );
        self.s.m.extract(entry, r, index % 4)
    }

    /// Whether some instruction computes with `v` (scalar or vector
    /// arithmetic), rather than only naming it in a descriptor operand,
    /// moving it (at most `depth` moves are followed) or comparing it: a
    /// waterfall loop keeps a descriptor's dwords per lane, reads the first
    /// lane's back and compares the lanes' with them.
    fn computed_with(&self, v: Value, depth: u32) -> bool {
        computed_with_readers(self.x.p, self.readers, v, depth)
    }

    /// The title address (low dword, bits from 32 up) of the buffer view
    /// whose descriptor the scalar load at `site` reads from the start of
    /// a table entry, as the host tells it when it binds (`shader.rs`
    /// `USER_VIEW_ADDRESS`); none for anything else. (The console's
    /// descriptor holds more in the second dword, the stride from bit 16
    /// up; code that takes the address masks those away.)
    fn view_address(&mut self, site: Site) -> Option<(V, V)> {
        use super::shader::USER_VIEW_ADDRESS;
        let a = self.scalar.get(&site).copied()?;
        let rp = *self.x.native.layout.get(a.param)?;
        if rp.root != RootType::Table || a.dynamic.is_some() || a.offset % 32 != 0 {
            return None;
        }
        let dword = a.offset / 4;
        let used = self
            .x
            .native
            .used
            .iter()
            .filter(|u| {
                u.root == RootType::Table
                    && u.user_data == rp.user_data
                    && u.table_offset_dwords <= dword
            })
            .max_by_key(|u| u.table_offset_dwords)?;
        if used.dwords != 4 || !matches!(used.kind, ResourceType::Srv | ResourceType::Uav) {
            return None;
        }
        let lo = self.host_word(RootType::Other(USER_VIEW_ADDRESS), rp.slot, dword);
        let hi = self.host_word(RootType::Other(USER_VIEW_ADDRESS + 1), rp.slot, dword);
        Some((lo, hi))
    }

    /// For a program of `by_hash::COUNTED_VIEWS`: the used-resource entry of the buffer view
    /// whose four dwords the scalar load at `site` reads from the start of a table entry, a
    /// shader resource view with a stride; none for anything else and for every other program.
    fn counted_view(&self, site: Site, count: u32) -> Option<&'a UsedResource> {
        if !super::by_hash::current_lowering().counted || count != 4 {
            return None;
        }
        let a = self.scalar.get(&site)?;
        if a.dynamic.is_some() || a.offset % 4 != 0 {
            return None;
        }
        let src = Source::Loaded {
            load: site,
            first: 0,
        };
        self.used_kind(&src).filter(|u| {
            u.kind == ResourceType::Srv
                && u.dwords == 4
                && u.stride > 0
                && u.table_offset_dwords == a.offset / 4
        })
    }

    /// `lo`, `hi` plus the instruction's byte offset `off`, with the carry.
    fn address_plus(&mut self, lo: V, hi: V, off: i32) -> (V, V) {
        if off == 0 {
            return (lo, hi);
        }
        let c = self.cur;
        let i32t = self.s.t.i32;
        let k = self.s.m.i32(off as u32);
        let sum = self.s.m.bin(c, Bin::Add, lo, k);
        // Up: a carry when the sum wrapped below `lo`. Down: a borrow when
        // it wrapped above.
        let wrapped = self
            .s
            .m
            .cmp(c, if off > 0 { pred::IULT } else { pred::IUGT }, sum, lo);
        let one = self.s.m.cast(c, Cast::ZExt, wrapped, i32t);
        let hi = self.s.m.bin(c, if off > 0 { Bin::Add } else { Bin::Sub }, hi, one);
        (sum, hi)
    }

    const MEMORY_PAGE_BYTES: u32 = 1 << 16;

    /// Title memory at the 40-bit address `lo`, `hi` (`shader.rs`
    /// `SLOT_MEMORY`): the handle of the raw view of the host copy holding
    /// it and the byte in that view. A page without a copy reads zeros
    /// (and drops writes) through the null view at the first slot, and its
    /// number is left for the host, for lanes that run (`guard`). Ends in a
    /// block of its own (`self.cur`), after the note.
    fn memory(&mut self, lo: V, hi: V, guard: Option<V>) -> (V, V) {
        use super::shader::{MEMORY_FAULTS, MEMORY_PAGES, SLOT_FAULTS, SLOT_MEMORY, USER_MEMORY_BASE};
        let c = self.cur;
        let i32t = self.s.t.i32;
        let k = |l: &mut Self, v: u32| l.s.m.i32(v);
        let (k16, k8) = (k(self, 16), k(self, 0xFF));
        let low = self.s.m.bin(c, Bin::LShr, lo, k16);
        let high = self.s.m.bin(c, Bin::And, hi, k8);
        let high = self.s.m.bin(c, Bin::Shl, high, k16);
        let page = self.s.m.bin(c, Bin::Or, low, high);
        // Inside the directory whatever the address (lanes that do not run
        // compute one too); its last entry is never filled.
        let last = k(self, MEMORY_PAGES - 1);
        let page = self
            .s
            .op(c, "binary.i32", Attr::ReadNone, i32t, 40, &[page, last]);
        let k3 = k(self, 3);
        let at = self.s.m.bin(c, Bin::Shl, page, k3);
        let directory = self.s.root_srv_handle(SLOT_MEMORY);
        let entry = self.s.raw_buffer_load_i32(c, directory, at, 3, 4, false);
        let (copy, start) = (self.s.m.extract(c, entry, 0), self.s.m.extract(c, entry, 1));
        // A page without a copy: its number, at a place by the number, for
        // lanes that run. Only those store: the faults are in the PC's
        // memory, and a store by every access (to the sink, dword 0, which
        // the host never reads) was a write over the bus for each node a
        // walk read. What the host reads (dwords 1 on) is the same.
        let zero = k(self, 0);
        let mut missing = self.s.m.cmp(c, pred::EQ, copy, zero);
        if let Some(g) = guard {
            missing = self.s.m.bin(c, Bin::And, missing, g);
        }
        let at = self.begin_guarded(Some(missing));
        let fc = self.cur;
        let places = k(self, MEMORY_FAULTS - 1);
        let place = self.s.m.bin(fc, Bin::URem, page, places);
        let one = k(self, 1);
        let place = self.s.m.bin(fc, Bin::Add, place, one);
        let k2 = k(self, 2);
        let place = self.s.m.bin(fc, Bin::Shl, place, k2);
        let faults = self.s.root_uav_handle(SLOT_FAULTS);
        let void = self.s.t.void;
        let iu = self.s.m.undef(i32t);
        let mask = self.s.m.i8(1);
        let align = k(self, 4);
        self.s.op(
            fc,
            "rawBufferStore.i32",
            Attr::NoUnwind,
            void,
            140,
            &[faults, place, iu, page, iu, iu, iu, mask, align],
        );
        self.end_guarded(at, &[]);
        // Callers go on in the block after the store (`self.cur`).
        let c = self.cur;
        let base = self.host_word(RootType::Other(USER_MEMORY_BASE), 0, 0);
        let slot = self.s.m.bin(c, Bin::Add, base, copy);
        let h = self.s.heap_handle(c, slot, false, true, (11 | 0x1000, 0));
        let k64k = k(self, Self::MEMORY_PAGE_BYTES - 1);
        let within = self.s.m.bin(c, Bin::And, lo, k64k);
        let byte = self.s.m.bin(c, Bin::Add, start, within);
        (h, byte)
    }

    /// Accesses a group of one to four aligned dwords. DXIL needs a
    /// constant component mask, so give each possible split its own pair
    /// of RAW operations. Only the crossing path looks up a second page.
    fn memory_group(
        &mut self,
        lo: V,
        hi: V,
        guard: Option<V>,
        count: u8,
        mut access: impl FnMut(&mut Self, V, V, std::ops::Range<u8>) -> Vec<V>,
    ) -> Vec<V> {
        let (handle, byte) = self.memory(lo, hi, guard);
        if count == 1 {
            return access(self, handle, byte, 0..count);
        }

        let c = self.cur;
        let page_mask = self.s.m.i32(Self::MEMORY_PAGE_BYTES - 1);
        let within = self.s.m.bin(c, Bin::And, lo, page_mask);
        let fast = self.s.m.new_block();
        let split = self.s.m.new_block();
        let join = self.s.m.new_block();
        let last_start = self.s.m.i32(Self::MEMORY_PAGE_BYTES - 4 * u32::from(count));
        let fits = self.s.m.cmp(c, pred::IULE, within, last_start);
        self.s.m.terminate(c, Term::CondBr(fits, fast, split));

        self.cur = fast;
        let words = access(self, handle, byte, 0..count);
        let mut paths = vec![(self.cur, words)];
        self.s.m.terminate(self.cur, Term::Br(join));

        self.cur = split;
        // The last dword is on the second page. Keep the high word from
        // the full addition and clear the offset to address its start.
        let (last_lo, next_hi) = self.address_plus(lo, hi, 4 * i32::from(count - 1));
        let page_start = self.s.m.i32(!(Self::MEMORY_PAGE_BYTES - 1));
        let next_lo = self.s.m.bin(self.cur, Bin::And, last_lo, page_start);
        let (next_handle, next_byte) = self.memory(next_lo, next_hi, guard);

        for first in (1..count).rev() {
            let next_case = if first > 1 {
                let c = self.cur;
                let last_start = self.s.m.i32(Self::MEMORY_PAGE_BYTES - 4 * u32::from(first));
                let fits = self.s.m.cmp(c, pred::IULE, within, last_start);
                let here = self.s.m.new_block();
                let next_case = self.s.m.new_block();
                self.s.m.terminate(c, Term::CondBr(fits, here, next_case));
                self.cur = here;
                Some(next_case)
            } else {
                None
            };
            let mut words = access(self, handle, byte, 0..first);
            words.extend(access(self, next_handle, next_byte, first..count));
            paths.push((self.cur, words));
            self.s.m.terminate(self.cur, Term::Br(join));
            if let Some(next_case) = next_case {
                self.cur = next_case;
            }
        }

        self.cur = join;
        (0..paths[0].1.len())
            .map(|k| {
                let result = self.s.m.phi(join, self.s.t.i32);
                self.s.m.set_phi(
                    result,
                    paths.iter().map(|(block, words)| (words[k], *block)).collect(),
                );
                result
            })
            .collect()
    }

    fn memory_load(&mut self, lo: V, hi: V, guard: Option<V>, count: u8) -> Vec<V> {
        self.memory_group(lo, hi, guard, count, |l, handle, byte, words| {
            let count = words.end - words.start;
            let mask = (1u8 << count) - 1;
            let c = l.cur;
            let r = l.s.raw_buffer_load_i32(c, handle, byte, mask, 4, false);
            (0..count)
                .map(|k| l.s.m.extract(c, r, u32::from(k)))
                .collect()
        })
    }

    /// `global_load_*`, `global_store_*` and `global_atomic_*` on title
    /// memory by address (`resource::MEMORY`): the address is the VGPR
    /// pair, each lane its own.
    fn memory_flat(&mut self, inst: &Inst, b: usize, i: usize) -> Result<(), Why> {
        let Fields::Flat {
            dst,
            addr,
            data,
            saddr,
            offset,
            lds,
            cache,
        } = &inst.fields
        else {
            unreachable!()
        };
        if *lds || !matches!(saddr, None | Some(Operand::Scalar { code: NULL, .. })) {
            return Err("a global address with a scalar base");
        }
        let Some(Operand::Vector { reg: areg, .. }) = *addr else {
            return Err("a global address not in VGPRs");
        };
        let word = |l: &mut Self, k: u8| -> Result<V, Why> {
            let v = inst.read(Reg::V(areg + k)).ok_or("a global address")?;
            l.i32_of(v)
        };
        let (lo, hi) = (word(self, 0)?, word(self, 1)?);
        let (lo, hi) = self.address_plus(lo, hi, i32::from(*offset));
        let guard = self.guard(b, i)?;
        let (i32t, void) = (self.s.t.i32, self.s.t.void);
        let iu = self.s.m.undef(i32t);
        let align = self.s.m.i32(4);
        let name = inst.name();
        let count = |rest: &str| match rest {
            "dword" => Ok(1u8),
            "dwordx2" => Ok(2),
            "dwordx3" => Ok(3),
            "dwordx4" => Ok(4),
            _ => Err(name),
        };
        if let Some(rest) = name.strip_prefix("global_load_") {
            let n = count(rest)?;
            let Some(Operand::Vector { reg, .. }) = *dst else {
                return Err("a global load result");
            };
            let words = self.memory_load(lo, hi, guard, n);
            for (k, x) in (0..n).zip(words) {
                self.write(inst, Reg::V(reg + k), x, guard);
            }
            return Ok(());
        }
        if let Some(rest) = name.strip_prefix("global_store_") {
            let n = count(rest)?;
            let d = data.as_ref().ok_or("global store data")?;
            let vals = self.vgprs(inst, d, n)?;
            let at = self.begin_guarded(guard);
            self.memory_group(lo, hi, None, n, |l, handle, byte, words| {
                let mask = l.s.m.i8((1u8 << (words.end - words.start)) - 1);
                let mut args = vec![handle, byte, iu];
                args.extend(&vals[usize::from(words.start)..usize::from(words.end)]);
                args.resize(3 + 4, iu);
                args.extend([mask, align]);
                l.s.op(l.cur, "rawBufferStore.i32", Attr::NoUnwind, void, 140, &args);
                Vec::new()
            });
            self.end_guarded(at, &[]);
            return Ok(());
        }
        let Some(op) = name.strip_prefix("global_atomic_") else {
            return Err(name);
        };
        let d = data.as_ref().ok_or("global atomic data")?;
        let v = self.vgprs(inst, d, 1)?[0];
        // With `glc` the value from before comes back, in the result
        // register the instruction names.
        let back = match (*dst, cache.glc) {
            (Some(Operand::Vector { reg, .. }), true) => Some(reg),
            _ => None,
        };
        let old = match back.and_then(|reg| inst.read(Reg::V(reg))) {
            Some(x) => self.i32_of(x)?,
            None => self.s.m.i32(0),
        };
        let (h, byte) = self.memory(lo, hi, guard);
        let c = self.cur;
        // DXIL's atomic operations: add 0, and 1, or 2, xor 3, signed
        // minimum 4 and maximum 5, unsigned 6 and 7, exchange 8.
        let simple = match op {
            "add" => Some((0, v)),
            "sub" => {
                let zero = self.s.m.i32(0);
                Some((0, self.s.m.bin(c, Bin::Sub, zero, v)))
            }
            "and" => Some((1, v)),
            "or" => Some((2, v)),
            "xor" => Some((3, v)),
            "smin" => Some((4, v)),
            "smax" => Some((5, v)),
            "umin" => Some((6, v)),
            "umax" => Some((7, v)),
            "swap" => Some((8, v)),
            "fmin" | "fmax" => None,
            _ => return Err(name),
        };
        let at = self.begin_guarded(guard);
        let was = match simple {
            Some((code, x)) => {
                let code = self.s.m.i32(code);
                self.s.op(
                    self.cur,
                    "atomicBinOp.i32",
                    Attr::NoUnwind,
                    i32t,
                    78,
                    &[h, code, byte, iu, iu, x],
                )
            }
            None => {
                // A float minimum or maximum has no atomic operation on
                // the host: the dword is exchanged for the smaller (larger)
                // of itself and the value until no other thread got in
                // between. Each failed pass means another one's succeeded;
                // the limit only keeps a broken card from hanging.
                let head = self.cur;
                let first = self.s.raw_buffer_load_i32(head, h, byte, 1, 4, false);
                let first = self.s.m.extract(head, first, 0);
                let (pass, done) = (self.s.m.new_block(), self.s.m.new_block());
                self.s.m.terminate(head, Term::Br(pass));
                self.cur = pass;
                let seen = self.s.m.phi(pass, i32t);
                let n = self.s.m.phi(pass, i32t);
                let (f32t, fv) = (self.s.t.f32, self.as_float(v));
                let fseen = self.as_float(seen);
                // `dx.op.binary`: FMax 35, FMin 36.
                let pick = if op == "fmin" { 36 } else { 35 };
                let wanted = self
                    .s
                    .op(pass, "binary.f32", Attr::ReadNone, f32t, pick, &[fseen, fv]);
                let wanted = self.as_int(wanted);
                let found = self.s.op(
                    pass,
                    "atomicCompareExchange.i32",
                    Attr::NoUnwind,
                    i32t,
                    79,
                    &[h, byte, iu, iu, seen, wanted],
                );
                let one = self.s.m.i32(1);
                let n1 = self.s.m.bin(pass, Bin::Add, n, one);
                let lost = self.s.m.cmp(pass, pred::NE, found, seen);
                let limit = self.s.m.i32(1 << 16);
                let more = self.s.m.cmp(pass, pred::IULT, n1, limit);
                let again = self.s.m.bin(pass, Bin::And, lost, more);
                self.s.m.terminate(pass, Term::CondBr(again, pass, done));
                let zero = self.s.m.i32(0);
                self.s.m.set_phi(seen, vec![(first, head), (found, pass)]);
                self.s.m.set_phi(n, vec![(zero, head), (n1, pass)]);
                self.cur = done;
                found
            }
        };
        let was = self.end_guarded(at, &[(was, old)])[0];
        if let Some(reg) = back {
            self.write(inst, Reg::V(reg), was, None);
        }
        Ok(())
    }

    /// `s_load_dword*` from title memory by address (`resource::MEMORY`):
    /// the SGPR pair plus the instruction's offsets.
    fn memory_smem(&mut self, inst: &Inst) -> Result<(), Why> {
        let Fields::Smem {
            data: Some(Operand::Scalar { code, .. }),
            base: Operand::Scalar { code: base, .. },
            offset,
            soffset,
            ..
        } = inst.fields
        else {
            return Err("a scalar load from memory");
        };
        let count = match inst.name().strip_prefix("s_load_dword") {
            Some("") => 1u8,
            Some("x2") => 2,
            Some("x4") => 4,
            Some("x8") => 8,
            Some("x16") => 16,
            _ => return Err("a scalar memory access by address"),
        };
        let word = |l: &mut Self, k: u8| -> Result<V, Why> {
            let v = inst.read(Reg::S(base + k)).ok_or("an address not in SGPRs")?;
            l.i32_of(v)
        };
        let (mut lo, mut hi) = (word(self, 0)?, word(self, 1)?);
        let c = self.cur;
        let i32t = self.s.t.i32;
        if !matches!(soffset, Operand::Scalar { code: NULL, .. }) {
            // An offset register counts up from the address.
            let so = self.operand(inst, &soffset)?;
            let sum = self.s.m.bin(c, Bin::Add, lo, so);
            let carry = self.s.m.cmp(c, pred::IULT, sum, lo);
            let carry = self.s.m.cast(c, Cast::ZExt, carry, i32t);
            hi = self.s.m.bin(c, Bin::Add, hi, carry);
            lo = sum;
        }
        for first in (0..count).step_by(4) {
            let n = (count - first).min(4);
            let (lo, hi) = self.address_plus(lo, hi, offset + 4 * i32::from(first));
            let words = self.memory_load(lo, hi, None, n);
            for (k, x) in (0..n).zip(words) {
                self.write(inst, Reg::S(code + first + k), x, None);
            }
        }
        Ok(())
    }

    /// A dword of a lane mask as a number: the ballot of the lanes' bits,
    /// taken in the block that writes the mask (see [`MaskData`]).
    fn mask_dword(&mut self, v: Value) -> Result<V, Why> {
        let (lo, high) = match self.x.st.highs.get(&v) {
            Some(&lo) => (lo, true),
            None => (v, false),
        };
        let &m = self.x.st.masks.get(&lo).ok_or(LANE_MASK)?;
        // A mask that holds lanes outside EXEC where it is written (the complement of one,
        // say) is the ballot of the lanes that are there: all of them, where two exchanging
        // host waves know every lane runs that block.
        let made = self.def_block.get(&lo).copied();
        let whole = self.exchange.is_some() && !self.local && made.is_none_or(|b| self.all_lanes(b));
        if !self.x.st.active.contains(&lo) && !whole {
            if self.exchange.is_some() && !self.local {
                need(made.unwrap_or(0));
            }
            return Err(MASK_ELSEWHERE);
        }
        let (x, y) = match self.ballots.get(&lo) {
            Some(&xy) => xy,
            None => {
                let at = match made {
                    // Program inputs (EXEC on entry).
                    None => self.s.entry,
                    Some(b) if b == self.cur_ir => self.cur,
                    Some(b) => self.tail[b].ok_or("a lane mask written after its use")?,
                };
                if !self.balloting.insert(lo) {
                    return Err("a lane mask whose lanes depend on its own value");
                }
                let xy = if self.exchange.as_ref().is_some_and(|e| !e.1) && !self.local {
                    if !made.is_none_or(|b| self.all_lanes(b)) {
                        self.balloting.remove(&lo);
                        need(made.unwrap_or(0));
                        return Err("a lane mask exchanged where not every lane runs");
                    }
                    let can_cache = made != Some(self.cur_ir)
                        || (self.span.is_none() && self.guard_depth == 0);
                    let res = self.wave64_ballot(made, at, m, false, can_cache);
                    self.balloting.remove(&lo);
                    res?
                } else {
                    let bit = self.boolean(m, at);
                    self.balloting.remove(&lo);
                    let bit = bit?;
                    let i32t = self.s.t.i32;
                    let four = self.s.m.named_struct("dx.types.fouri32", vec![i32t; 4]);
                    let r = self
                        .s
                        .op(at, "waveActiveBallot", Attr::NoUnwind, four, 116, &[bit]);
                    self.s.flags |= flags::WAVE_OPS;
                    let mut xy = (self.s.m.extract(at, r, 0), self.s.m.extract(at, r, 1));
                    if self.exchange.is_some() {
                        // a host wave's ballot is its half's 32 bits: the halves exchange them
                        if self.local && !self.local_ok && !self.local_any {
                            return Err("a lane mask read as data in a half-wave");
                        }
                        xy = self.exchange_halves(at, xy.0);
                    }
                    xy
                };
                self.ballots.insert(lo, xy);
                xy
            }
        };
        Ok(if high { y } else { x })
    }

    // ---- operands ----

    fn operand(&mut self, inst: &Inst, op: &Operand) -> Result<V, Why> {
        match *op {
            Operand::Scalar { code: NULL, .. } => Ok(self.s.m.i32(0)),
            Operand::Scalar { code, .. } => {
                let v = inst.read(Reg::S(code)).ok_or("an unread operand")?;
                self.i32_of(v)
            }
            Operand::Vector { reg, .. } => {
                let v = inst.read(Reg::V(reg)).ok_or("an unread operand")?;
                self.i32_of(v)
            }
            Operand::Const(c) => crate::resource::inline(c)
                .map(|x| self.s.m.i32(x))
                .ok_or("a special operand (vccz, execz, scc, lds_direct)"),
            Operand::Literal(x) => Ok(self.s.m.i32(x)),
            Operand::Attr { .. } => Err("an attribute operand"),
        }
    }

    /// An operand read as f16 data: GFX10 puts an inline f16 constant in
    /// the low half of the operand (upstream PR #637, checked there against
    /// the instruction encodings; the half-and-half reading taken from PR
    /// #458 gave the high half the constant too).
    fn f16_operand(&mut self, inst: &Inst, op: &Operand) -> Result<V, Why> {
        match *op {
            Operand::Const(c @ 240..=248) => Ok(self.s.m.i32(inline_f16(c))),
            _ => self.operand(inst, op),
        }
    }

    fn as_float(&mut self, x: V) -> V {
        self.s.m.cast(self.cur, Cast::Bitcast, x, self.s.t.f32)
    }

    fn as_int(&mut self, f: V) -> V {
        self.s.m.cast(self.cur, Cast::Bitcast, f, self.s.t.i32)
    }

    /// The SDWA operand selection of source `k`: a byte or word of the
    /// dword, zero- or sign-extended (none: the whole dword).
    fn sdwa_src(inst: &Inst, k: usize) -> Option<(u8, bool)> {
        let Fields::Valu(v) = &inst.fields else {
            return None;
        };
        let s = v.sdwa?;
        let sel = *s.src_sel.get(k)?;
        let sext = s.sext >> k & 1 != 0;
        (sel < 6).then_some((sel, sext))
    }

    /// Bits `sel` (0-3 a byte, 4-5 a word) of `x`, extended.
    fn select_bits(&mut self, x: V, sel: u8, sext: bool) -> V {
        let c = self.cur;
        let (width, at) = if sel < 4 {
            (8, 8 * sel)
        } else {
            (16, 16 * (sel - 4))
        };
        let left = self.s.m.i32(u32::from(32 - width - at));
        let t = self.s.m.bin(c, Bin::Shl, x, left);
        let right = self.s.m.i32(32 - u32::from(width));
        let op = if sext { Bin::AShr } else { Bin::LShr };
        self.s.m.bin(c, op, t, right)
    }

    /// A float source with its abs/neg modifiers.
    fn fsrc(&mut self, inst: &Inst, k: usize) -> Result<V, Why> {
        let Fields::Valu(v) = &inst.fields else {
            unreachable!()
        };
        let op = *v.src.get(k).ok_or("a missing operand")?;
        let selected = Self::sdwa_src(inst, k);
        let mut f = match op {
            _ if selected.is_some() => {
                let (sel, sext) = selected.expect("checked");
                let x = self.operand(inst, &op)?;
                let x = self.select_bits(x, sel, sext);
                self.as_float(x)
            }
            _ if k == 0 && self.src0.is_some() => {
                let x = self.src0.expect("checked");
                self.as_float(x)
            }
            Operand::Vector { reg, .. } | Operand::Scalar { code: reg, .. }
                if !matches!(op, Operand::Scalar { code: NULL, .. }) =>
            {
                let r = if matches!(op, Operand::Vector { .. }) {
                    Reg::V(reg)
                } else {
                    Reg::S(reg)
                };
                let val = inst.read(r).ok_or("an unread operand")?;
                match self.floats.get(&val) {
                    Some(&f) => f,
                    None => {
                        let x = self.i32_of(val)?;
                        self.as_float(x)
                    }
                }
            }
            _ => {
                let x = self.operand(inst, &op)?;
                self.as_float(x)
            }
        };
        if v.abs >> k & 1 != 0 {
            f = self.unary(6, f);
        }
        if v.neg >> k & 1 != 0 {
            let z = self.s.m.f32(0x8000_0000);
            f = self.s.m.bin(self.cur, Bin::Sub, z, f);
        }
        Ok(f)
    }

    /// Whether [`Self::fsrc`] reads sources `j` and `k` of `inst` as one value: the
    /// same operand with the same selection and modifiers, neither replaced by
    /// another lane's value ([`Self::src0`]).
    fn same_fsrc(&self, inst: &Inst, j: usize, k: usize) -> bool {
        let Fields::Valu(v) = &inst.fields else {
            return false;
        };
        let replaced = |i: usize| i == 0 && self.src0.is_some();
        let modifiers = |i: usize| (v.abs >> i & 1, v.neg >> i & 1);
        v.src.get(j).is_some()
            && v.src.get(j) == v.src.get(k)
            && !replaced(j)
            && !replaced(k)
            && Self::sdwa_src(inst, j) == Self::sdwa_src(inst, k)
            && modifiers(j) == modifiers(k)
    }

    fn src(&mut self, inst: &Inst, k: usize) -> Result<V, Why> {
        let Fields::Valu(v) = &inst.fields else {
            unreachable!()
        };
        let op = v.src.get(k).ok_or("a missing operand")?;
        if v.abs >> k & 1 != 0 || v.neg >> k & 1 != 0 {
            return Err("integer operand modifiers");
        }
        self.src_bits(inst, k, op)
    }

    /// The raw selected operand before applying any source modifiers.
    fn src_bits(&mut self, inst: &Inst, k: usize, op: &Operand) -> Result<V, Why> {
        match self.src0 {
            Some(x) if k == 0 => Ok(x),
            _ => {
                let x = self.operand(inst, op)?;
                Ok(match Self::sdwa_src(inst, k) {
                    Some((sel, sext)) => self.select_bits(x, sel, sext),
                    None => x,
                })
            }
        }
    }

    fn unary(&mut self, op: u32, f: V) -> V {
        self.s.op(
            self.cur,
            "unary.f32",
            Attr::ReadNone,
            self.s.t.f32,
            op,
            &[f],
        )
    }

    fn binary(&mut self, op: u32, a: V, b: V) -> V {
        self.s.op(
            self.cur,
            "binary.f32",
            Attr::ReadNone,
            self.s.t.f32,
            op,
            &[a, b],
        )
    }

    /// The hardware's maximum (`max`) or minimum of two floats: as DXIL's
    /// FMax/FMin, but -0 orders below +0 (RDNA2 ISA, `v_max_f32`), where
    /// the compare and select DXIL specifies gives either zero.
    fn max_min(&mut self, max: bool, a: V, b: V) -> V {
        let c = self.cur;
        let r = self.binary(if max { 35 } else { 36 }, a, b);
        // NVIDIA native FMax/FMin (ported from longroad 630bdb4 / VIctory-RTX 7ef45ba4).
        // Also unconditionally skip the 9-op -0/+0 ordering fixup whenever (-0, +0) is
        // impossible: identical operands, either operand a non-zero non-subnormal constant,
        // or both operands provably non-negative (sign bit 0).
        let nonzero_const = |x: V| {
            self.s
                .m
                .float_k(x)
                .is_some_and(|k| k.is_normal() || k.is_infinite() || k.is_nan())
        };
        if host_float_bits() & 1 != 0
            || a == b
            || nonzero_const(a)
            || nonzero_const(b)
            || (self.s.m.is_provably_nonneg_f32(a, 4) && self.s.m.is_provably_nonneg_f32(b, 4))
        {
            return r;
        }
        let (ia, ib) = (self.as_int(a), self.as_int(b));
        let either = self.s.m.bin(c, Bin::Or, ia, ib);
        let magnitude = self.s.m.i32(0x7FFF_FFFF);
        let either = self.s.m.bin(c, Bin::And, either, magnitude);
        let zero = self.s.m.i32(0);
        let zeros = self.s.m.cmp(c, pred::EQ, either, zero);
        // Of two zeros, +0 unless both are -0 (max), -0 unless neither (min).
        let op = if max { Bin::And } else { Bin::Or };
        let sign = self.s.m.bin(c, op, ia, ib);
        let signed = self.as_float(sign);
        self.s.m.select(c, zeros, signed, r)
    }

    fn fmad(&mut self, a: V, b: V, c: V) -> V {
        self.s.op(
            self.cur,
            "tertiary.f32",
            Attr::ReadNone,
            self.s.t.f32,
            46,
            &[a, b, c],
        )
    }

    /// Whether SM 6.2 native 16-bit `half` codegen is active for this instruction.
    /// Falls back to software f32->f16 narrowing inside round-toward-zero (`MODE` bits 3:2 == 3)
    /// regions so console-exact RTZ rounding (e.g. 16-bit interpolation) is preserved.
    fn native_f16_on(&self) -> bool {
        super::native_fp16() && self.float_mode.round16 != Some(3)
    }

    fn i32_low16_to_half(&mut self, low16: V) -> V {
        let f16t = self.s.f16_ty();
        let i16t = self.s.i16_ty();
        let c = self.cur;
        let bits = self.s.m.cast(c, Cast::Trunc, low16, i16t);
        self.s.m.cast(c, Cast::Bitcast, bits, f16t)
    }

    fn half_to_i32_low16(&mut self, h: V) -> V {
        let i16t = self.s.i16_ty();
        let i32t = self.s.t.i32;
        let c = self.cur;
        let bits = self.s.m.cast(c, Cast::Bitcast, h, i16t);
        self.s.m.cast(c, Cast::ZExt, bits, i32t)
    }

    fn unary_f16(&mut self, op: u32, x: V) -> V {
        let f16t = self.s.f16_ty();
        self.s.op(self.cur, "unary.f16", Attr::ReadNone, f16t, op, &[x])
    }

    fn binary_f16(&mut self, op: u32, a: V, b: V) -> V {
        let f16t = self.s.f16_ty();
        self.s.op(self.cur, "binary.f16", Attr::ReadNone, f16t, op, &[a, b])
    }

    fn max_min_f16(&mut self, max: bool, a: V, b: V) -> V {
        let r = self.binary_f16(if max { 35 } else { 36 }, a, b);
        let c = self.cur;
        let i16t = self.s.i16_ty();
        let f16t = self.s.f16_ty();
        let ia = self.s.m.cast(c, Cast::Bitcast, a, i16t);
        let ib = self.s.m.cast(c, Cast::Bitcast, b, i16t);
        let either = self.s.m.bin(c, Bin::Or, ia, ib);
        let mag = self.s.m.int_const(i16t, 0x7FFF);
        let either = self.s.m.bin(c, Bin::And, either, mag);
        let zero = self.s.m.int_const(i16t, 0);
        let zeros = self.s.m.cmp(c, pred::EQ, either, zero);
        let pick = if max {
            self.s.m.bin(c, Bin::And, ia, ib)
        } else {
            self.s.m.bin(c, Bin::Or, ia, ib)
        };
        let pick = self.s.m.cast(c, Cast::Bitcast, pick, f16t);
        self.s.m.select(c, zeros, pick, r)
    }

    fn fmad_f16(&mut self, a: V, b: V, c: V) -> V {
        let f16t = self.s.f16_ty();
        self.s.op(self.cur, "tertiary.f16", Attr::ReadNone, f16t, 46, &[a, b, c])
    }

    fn half_of_operand(&mut self, inst: &Inst, op: &Operand, high: bool) -> Result<V, Why> {
        let reg = match *op {
            Operand::Vector { reg, .. } => Some(Reg::V(reg)),
            Operand::Scalar { code, .. } => Some(Reg::S(code)),
            Operand::Const(c @ 240..=248) => {
                self.s.f16_ty();
                let bits = if high { 0 } else { inline_f16(c) as u16 };
                return Ok(self.s.m.f16(bits));
            }
            _ => None,
        };
        if let Some(r) = reg
            && let Some(val) = inst.read(r)
            && let Some(Some(h)) = self.f16_vals.get(&val).map(|pair| pair[usize::from(high)])
        {
            return Ok(h);
        }
        let x = self.f16_operand(inst, op)?;
        let c = self.cur;
        let low = if high {
            let k16 = self.s.m.i32(16);
            self.s.m.bin(c, Bin::LShr, x, k16)
        } else {
            x
        };
        Ok(self.i32_low16_to_half(low))
    }

    fn half_src_f16(&mut self, inst: &Inst, k: usize) -> Result<V, Why> {
        let Fields::Valu(v) = &inst.fields else {
            unreachable!()
        };
        let mut h = if (k == 0 && self.src0.is_some()) || Self::sdwa_src(inst, k).is_some() {
            let x = self.half_src(inst, k)?;
            self.i32_low16_to_half(x)
        } else {
            let op = *v.src.get(k).ok_or("a missing operand")?;
            let high = v.opsel >> k & 1 != 0;
            self.half_of_operand(inst, &op, high)?
        };
        if v.abs >> k & 1 != 0 {
            h = self.unary_f16(6, h);
        }
        if v.neg >> k & 1 != 0 {
            let z = self.s.m.f16(0x8000);
            h = self.s.m.bin(self.cur, Bin::Sub, z, h);
        }
        Ok(h)
    }

    fn write_half_f16(&mut self, inst: &Inst, h: V, guard: Option<V>) -> Result<(), Why> {
        let Fields::Valu(v) = &inst.fields else {
            unreachable!()
        };
        let Some(Operand::Vector { reg, .. }) = v.dst else {
            return Err("a 16-bit result outside a VGPR");
        };
        let high = v.opsel >> 3 & 1 != 0;
        let old_pair = inst.read(Reg::V(reg)).and_then(|o| self.f16_vals.get(&o).copied());
        let x = self.half_to_i32_low16(h);
        self.write_half(inst, x, guard)?;
        if guard.is_none()
            && v.sdwa.is_none()
            && let Some(new) = inst.write(Reg::V(reg))
        {
            let mut pair = old_pair.unwrap_or([None, None]);
            pair[usize::from(high)] = Some(h);
            self.f16_vals.insert(new, pair);
        }
        Ok(())
    }

    fn write_packed_f16(&mut self, inst: &Inst, lo: V, hi: V, guard: Option<V>) -> Result<(), Why> {
        let Fields::Valu(v) = &inst.fields else {
            unreachable!()
        };
        let Some(Operand::Vector { reg, .. }) = v.dst else {
            return Err("a packed 16-bit result outside a VGPR");
        };
        let c = self.cur;
        let lo_i = self.half_to_i32_low16(lo);
        let hi_i = self.half_to_i32_low16(hi);
        let k16 = self.s.m.i32(16);
        let hi_s = self.s.m.bin(c, Bin::Shl, hi_i, k16);
        let packed = self.s.m.bin(c, Bin::Or, lo_i, hi_s);
        self.write(inst, Reg::V(reg), packed, guard);
        if guard.is_none()
            && v.sdwa.is_none()
            && let Some(new) = inst.write(Reg::V(reg))
        {
            self.f16_vals.insert(new, [Some(lo), Some(hi)]);
        }
        Ok(())
    }

    /// Whether a rounding to a whole number ([`RCP_QUANTIZERS`]) reads the reciprocal `inst`
    /// writes after at most [`RCP_QUANT_DEPTH`] float multiplies or adds ([`RCP_CARRIERS`]);
    /// moves, selects and phis count none. Only there is a quotient one ULP off a whole step
    /// off (the title's `ceil(w * rcp(w / 2))`); elsewhere it stays one ULP, which is not worth
    /// [`Self::rcp_rounded`]'s cost in every shader.
    // shortcut: not followed, so left one ULP off where the host is: float compares
    // (`x * rcp(y) >= k` steps as `ceil` does), two carriers or more before the rounding, a
    // clamp (`v_med3_f32`) before it, the reciprocal as `v_mac`/`v_fmac`'s accumulator, and a
    // select with a modifier on either input.
    fn rcp_quantized(&self, inst: &Inst) -> bool {
        let p = self.x.p;
        let r = &self.readers;
        let mut best: HashMap<Value, u32> = HashMap::new();
        let mut work: Vec<(Value, u32)> =
            inst.writes.iter().filter(|w| matches!(w.0, Reg::V(_))).map(|w| (w.1, 0)).collect();
        while let Some((val, depth)) = work.pop() {
            if best.get(&val).is_some_and(|&d| d <= depth) {
                continue;
            }
            best.insert(val, depth);
            for &phi in r.phis.get(&val).into_iter().flatten() {
                work.push((phi, depth));
            }
            for &(b, i) in r.insts.get(&val).into_iter().flatten() {
                let u = &p.blocks[b].insts[i];
                let operands = crate::ir::operand_reads(p, u);
                let regs: Vec<Reg> = u
                    .reads
                    .iter()
                    .filter(|rd| rd.1 == val && operands.contains(&rd.0))
                    .map(|rd| rd.0)
                    .collect();
                if regs.is_empty() {
                    continue;
                }
                if RCP_QUANTIZERS.contains(&u.name()) {
                    return true;
                }
                let next = if is_type_neutral_passthrough(u, &regs) {
                    depth
                } else if RCP_CARRIERS.contains(&u.name()) && depth < RCP_QUANT_DEPTH {
                    depth + 1
                } else {
                    continue;
                };
                for &(wr, w) in &u.writes {
                    if matches!(wr, Reg::V(_) | Reg::S(_)) {
                        work.push((w, next));
                    }
                }
            }
        }
        false
    }

    /// `r`, the host's quotient `1 / a` (within a few ULP), moved to the reciprocal rounded
    /// to nearest. With `a = ma * 2^i` and `r = mr * 2^j` (24-bit mantissas, the hidden bit
    /// set), `ma * mr` is near 2^46 or 2^47, both multiples of 2^32, so its low 32 bits
    /// taken as signed are `d`, the product's distance from that power of two, exactly. One
    /// ULP of `r` moves `d` by `ma`, so `d / ma` (taken as `d` times `r` scaled to `1 / ma`,
    /// powers of two only) estimates how many ULPs `r` is off; `r` steps back by that, rounded,
    /// and one check then takes the last step: `r` is the rounded reciprocal where
    /// `|2d| < ma` (never equal: `1 / a` is not a midpoint). The estimate is within a ULP even
    /// when `r` sits across a power of two from the answer. `a` outside exponents 1..=251
    /// (zero, denormals, infinities, NaN, and those whose reciprocal is near or below the
    /// smallest normal, where the host may flush it) keeps the quotient as it is
    /// ([`rcp_rounded_bits`] is the same on the CPU).
    fn rcp_rounded(&mut self, a: V, r: V) -> V {
        let c = self.cur;
        let k = |l: &mut Self, v: u32| l.s.m.i32(v);
        let ab = self.as_int(a);
        let r0 = self.as_int(r);
        let (frac, hidden) = (k(self, 0x7F_FFFF), k(self, 0x80_0000));
        let (zero, one, k23, k255) = (k(self, 0), k(self, 1), k(self, 23), k(self, 255));
        let ma = self.s.m.bin(c, Bin::And, ab, frac);
        let ma = self.s.m.bin(c, Bin::Or, ma, hidden);
        let e = self.s.m.bin(c, Bin::LShr, ab, k23);
        let e = self.s.m.bin(c, Bin::And, e, k255);
        let e1 = self.s.m.bin(c, Bin::Sub, e, one);
        let top = k(self, RCP_EXP_MAX - 1);
        let normal = self.s.m.cmp(c, pred::IULE, e1, top);
        let mr = self.s.m.bin(c, Bin::And, r0, frac);
        let mr = self.s.m.bin(c, Bin::Or, mr, hidden);
        let d = self.s.m.bin(c, Bin::Mul, ma, mr);
        // `1 / ma` = |r| * 2^(e - 127) * 2^-23; `a`'s exponent bits as a float are 2^(e - 127)
        let (abs, exp) = (k(self, 0x7FFF_FFFF), k(self, 0x7F80_0000));
        let inv = self.s.m.bin(c, Bin::And, r0, abs);
        let inv = self.as_float(inv);
        let scale = self.s.m.bin(c, Bin::And, ab, exp);
        let scale = self.as_float(scale);
        let inv = self.s.m.bin(c, Bin::Mul, inv, scale);
        let ulp = self.s.m.f32(0x3400_0000);
        let inv = self.s.m.bin(c, Bin::Mul, inv, ulp);
        let df = self.s.m.cast(c, Cast::SiToFp, d, self.s.t.f32);
        let off = self.s.m.bin(c, Bin::Mul, df, inv);
        let off = self.unary(26, off);
        let off = self.s.m.cast(c, Cast::FpToSi, off, self.s.t.i32);
        let rb = self.s.m.bin(c, Bin::Sub, r0, off);
        let mr = self.s.m.bin(c, Bin::And, rb, frac);
        let mr = self.s.m.bin(c, Bin::Or, mr, hidden);
        let d = self.s.m.bin(c, Bin::Mul, ma, mr);
        let d2 = self.s.m.bin(c, Bin::Shl, d, one);
        let nma = self.s.m.bin(c, Bin::Sub, zero, ma);
        let high = self.s.m.cmp(c, pred::SGT, d2, ma);
        let down = self.s.m.select(c, high, one, zero);
        let rb = self.s.m.bin(c, Bin::Sub, rb, down);
        let low = self.s.m.cmp(c, pred::SLT, d2, nma);
        let up = self.s.m.select(c, low, one, zero);
        let rb = self.s.m.bin(c, Bin::Add, rb, up);
        let rb = self.s.m.select(c, normal, rb, r0);
        self.as_float(rb)
    }

    /// `f` narrowed to an f16 in the low bits as the console's 16-bit float results are:
    /// rounded as MODE's field for them says at this point ([`FloatMode`]), toward zero
    /// where the program set that (the title does around its 16-bit interpolation), else
    /// to nearest even ([`Self::f16_bits`]). (`f` is an f32 result of halves here;
    /// rounding it again to 16 bits gives the rounding of the exact result, 24 bits being
    /// more than twice 11 and two.)
    // shortcut: rounding toward +-infinity, or a mode not known at this point (paths that
    // set it differently join, or a write of a register), rounds to nearest even; the
    // title has neither.
    fn f16_narrow(&mut self, f: V) -> V {
        let rtz = self.float_mode.round16 == Some(3);
        self.f16_bits(f, rtz)
    }

    /// `f` as an f16 in the low bits, rounded toward zero (`rtz`) or to nearest even, on
    /// the bits: the host's own conversion rounds as it likes (D3D lets `f32tof16` round
    /// toward zero; NVIDIA's, AMD's and WARP's do). f32 denormals read as zero (they round
    /// to a zero either way); an overflow is infinity to nearest, the largest half toward
    /// zero; a NaN keeps the top of its payload, quieted (as RDNA2 converts).
    fn f16_bits(&mut self, f: V, rtz: bool) -> V {
        if !rtz {
            // The nearest-even branches below are kept as the reference this
            // conversion-free form must match; `rne_tests` compares them.
            return self.f16_bits_rne(f);
        }
        let c = self.cur;
        let x = self.as_int(f);
        let k = |l: &mut Self, v: u32| l.s.m.i32(v);
        let (k13, k16, k31) = (k(self, 13), k(self, 16), k(self, 31));
        let t = self.s.m.bin(c, Bin::LShr, x, k16);
        let m = k(self, 0x8000);
        let sign = self.s.m.bin(c, Bin::And, t, m);
        let m = k(self, 0x7FFF_FFFF);
        let a = self.s.m.bin(c, Bin::And, x, m);
        // Normal halves: the exponent rebased, the mantissa rounded.
        let bias = k(self, 0x3800_0000);
        let rebased = self.s.m.bin(c, Bin::Sub, a, bias);
        let normal = if rtz {
            self.s.m.bin(c, Bin::LShr, rebased, k13)
        } else {
            let one = k(self, 1);
            let lsb = self.s.m.bin(c, Bin::LShr, rebased, k13);
            let lsb = self.s.m.bin(c, Bin::And, lsb, one);
            let half = k(self, 0xFFF);
            let up = self.s.m.bin(c, Bin::Add, rebased, half);
            let up = self.s.m.bin(c, Bin::Add, up, lsb);
            self.s.m.bin(c, Bin::LShr, up, k13)
        };
        let (inf, big) = (k(self, 0x7C00), k(self, if rtz { 0x7BFF } else { 0x7C00 }));
        let over = self.s.m.cmp(c, pred::IUGE, normal, inf);
        let normal = self.s.m.select(c, over, big, normal);
        let infinity = k(self, 0x7F80_0000);
        let is_inf = self.s.m.cmp(c, pred::EQ, a, infinity);
        let normal = self.s.m.select(c, is_inf, inf, normal);
        // Denormal halves: the mantissa shifted into units of 2^-24.
        let k23 = k(self, 23);
        let e = self.s.m.bin(c, Bin::LShr, a, k23);
        let k126 = k(self, 126);
        let s = self.s.m.bin(c, Bin::Sub, k126, e);
        let far = self.s.m.cmp(c, pred::IUGT, s, k31);
        let s = self.s.m.select(c, far, k31, s);
        let (frac, hidden, zero) = (k(self, 0x7F_FFFF), k(self, 0x80_0000), k(self, 0));
        let mant = self.s.m.bin(c, Bin::And, a, frac);
        let mant = self.s.m.bin(c, Bin::Or, mant, hidden);
        let f32_denormal = self.s.m.cmp(c, pred::EQ, e, zero);
        let mant = self.s.m.select(c, f32_denormal, zero, mant);
        let q = self.s.m.bin(c, Bin::LShr, mant, s);
        let den = if rtz {
            q
        } else {
            let one = k(self, 1);
            let s1 = self.s.m.bin(c, Bin::Sub, s, one);
            let half = self.s.m.bin(c, Bin::LShr, mant, s1);
            let half = self.s.m.bin(c, Bin::And, half, one);
            let below = self.s.m.bin(c, Bin::Shl, one, s1);
            let below = self.s.m.bin(c, Bin::Sub, below, one);
            let rest = self.s.m.bin(c, Bin::And, mant, below);
            let rest = self.s.m.cmp(c, pred::NE, rest, zero);
            let rest = self.s.m.cast(c, Cast::ZExt, rest, self.s.t.i32);
            let lsb = self.s.m.bin(c, Bin::And, q, one);
            let tie = self.s.m.bin(c, Bin::Or, rest, lsb);
            let up = self.s.m.bin(c, Bin::And, half, tie);
            self.s.m.bin(c, Bin::Add, q, up)
        };
        let min_normal = k(self, 0x3880_0000);
        let small = self.s.m.cmp(c, pred::IULT, a, min_normal);
        let r = self.s.m.select(c, small, den, normal);
        let is_nan = self.s.m.cmp(c, pred::IUGT, a, infinity);
        let payload = self.s.m.bin(c, Bin::LShr, a, k13);
        let (low10, quiet) = (k(self, 0x3FF), k(self, 0x7E00));
        let payload = self.s.m.bin(c, Bin::And, payload, low10);
        let nan = self.s.m.bin(c, Bin::Or, payload, quiet);
        let r = self.s.m.select(c, is_nan, nan, r);
        self.s.m.bin(c, Bin::Or, r, sign)
    }

    /// [`Self::f16_bits`] to nearest even, on every host, with no conversion instruction
    /// (17 DXIL operations against the bit path's 42; issue 3299). `s = |f| + C` with
    /// `C = 2^(max(e, -14) + 13)` stays in C's binade, where one f32 ULP is one f16 ULP at
    /// f's exponent (2^-24 in the f16 denormal range) and C is an even multiple of it, so
    /// the `fadd` rounds |f| to the f16 grid, ties to even. Inside one binade the bits are
    /// affine in the value, and so are the f16 bits: with `n` the biased exponent, at least
    /// 113, `half = bits(s) - bits(C) + (n - 113) * 2^10`. f16 denormals (`n = 113`) are
    /// `bits(s) - bits(C)`; the carry out of the binade is the next exponent, and |f|
    /// clamped to 65520 carries to infinity (the clamp also takes infinity and NaN there).
    /// An f32 denormal that the `fadd` flushes reads as zero, which is its f16 result too.
    /// It needs only a correctly rounded `fadd`, as the pre-round of #2575 does. The same
    /// bits as the bit path for all 2^32 inputs on the CPU (with and without FTZ) and on an
    /// RTX 5070 Ti (driver 610.88); `rne_tests` checks the model below.
    fn f16_bits_rne(&mut self, f: V) -> V {
        let c = self.cur;
        let k = |l: &mut Self, v: u32| l.s.m.i32(v);
        let i32t = self.s.t.i32;
        let x = self.as_int(f);
        let m = k(self, 0x7FFF_FFFF);
        let a = self.s.m.bin(c, Bin::And, x, m);
        let top = k(self, 0x477F_F000);
        let ac = self.s.op(c, "binary.i32", Attr::ReadNone, i32t, 40, &[a, top]); // UMin
        let k23 = k(self, 23);
        let n = self.s.m.bin(c, Bin::LShr, ac, k23);
        let lo = k(self, 113);
        let n = self.s.op(c, "binary.i32", Attr::ReadNone, i32t, 39, &[n, lo]); // UMax
        let cb = self.s.m.bin(c, Bin::Shl, n, k23);
        let k13 = k(self, 13 << 23);
        let cb = self.s.m.bin(c, Bin::Add, cb, k13);
        let (af, cf) = (self.as_float(ac), self.as_float(cb));
        // This add must stay a plain, flagless fadd: fast-math flags or a
        // (a + C) - C fold would break the exact rounding below.
        let s = self.s.m.bin(c, Bin::Add, af, cf);
        let s = self.as_int(s);
        let step = k(self, F16_RNE_STEP);
        let h = self.s.m.bin(c, Bin::Mul, n, step);
        let h = self.s.m.bin(c, Bin::Add, h, s);
        // A NaN keeps the top of its payload, quieted: ((a >> 13) | 0x200) - 0x38000 is
        // 0x7E00 | a[22:13]. Both arms carry +K, taken off with the sign below.
        let infinity = k(self, 0x7F80_0000);
        let is_nan = self.s.m.cmp(c, pred::IUGT, a, infinity);
        let k13 = k(self, 13);
        let p = self.s.m.bin(c, Bin::LShr, a, k13);
        let quiet = k(self, 0x200);
        let p = self.s.m.bin(c, Bin::Or, p, quiet);
        let nk = k(self, F16_RNE_K.wrapping_sub(0x38000));
        let nan = self.s.m.bin(c, Bin::Add, p, nk);
        let h = self.s.m.select(c, is_nan, nan, h);
        // The half is below 0x8000, so its sign is added.
        let k16 = k(self, 16);
        let t = self.s.m.bin(c, Bin::LShr, x, k16);
        let sm = k(self, 0x8000);
        let sign = self.s.m.bin(c, Bin::And, t, sm);
        let mk = k(self, F16_RNE_K.wrapping_neg());
        let sign = self.s.m.bin(c, Bin::Add, sign, mk);
        self.s.m.bin(c, Bin::Add, h, sign)
    }

    /// `(a >> off[4:0]) & ((1 << width) - 1)`, sign-extended from the field's
    /// top bit when `signed`; widths from 32 on take every bit. A signed
    /// field that runs past bit 31 extends from bit 31, as the hardware
    /// does: the shift is arithmetic then.
    fn bfe(&mut self, a: V, off: V, width: V, signed: bool) -> V {
        let c = self.cur;
        let (k31, k32, zero, one, ones) = (
            self.s.m.i32(31),
            self.s.m.i32(32),
            self.s.m.i32(0),
            self.s.m.i32(1),
            self.s.m.i32(u32::MAX),
        );
        let off = self.s.m.bin(c, Bin::And, off, k31);
        let shift = if signed { Bin::AShr } else { Bin::LShr };
        let shifted = self.s.m.bin(c, shift, a, off);
        let full = self.s.m.cmp(c, pred::IUGE, width, k32);
        let w = self.s.m.bin(c, Bin::And, width, k31);
        let mask = self.s.m.bin(c, Bin::Shl, one, w);
        let mask = self.s.m.bin(c, Bin::Sub, mask, one);
        let mask = self.s.m.select(c, full, ones, mask);
        let r = self.s.m.bin(c, Bin::And, shifted, mask);
        if !signed {
            return r;
        }
        // Sign-extend a field narrower than 32 bits (none for width 0).
        let left = self.s.m.bin(c, Bin::Sub, k32, w);
        let left = self.s.m.bin(c, Bin::And, left, k31);
        let t = self.s.m.bin(c, Bin::Shl, r, left);
        let t = self.s.m.bin(c, Bin::AShr, t, left);
        let is0 = self.s.m.cmp(c, pred::EQ, w, zero);
        let keep = self.s.m.bin(c, Bin::Or, full, is0);
        self.s.m.select(c, keep, r, t)
    }

    /// Whether an f32 value is NaN, tested in integer arithmetic so host
    /// drivers (such as NVIDIA) do not fold `fcmp uno` away under fast-math.
    fn is_nan_f32(&mut self, f: V) -> V {
        let c = self.cur;
        let bits = self.as_int(f);
        let mask = self.s.m.i32(0x7FFF_FFFF);
        let abs = self.s.m.bin(c, Bin::And, bits, mask);
        let inf = self.s.m.i32(0x7F80_0000);
        self.s.m.cmp(c, pred::IUGT, abs, inf)
    }

    /// Specialize an integer median when its bounds are known or one input is
    /// the smallest or largest value of the type.
    fn integer_median_bounds(&mut self, signed: bool, operands: [V; 3]) -> Option<V> {
        // DXIL IMin/IMax or UMin/UMax and their domains.
        let (min, max, floor, ceiling) = if signed {
            (38, 37, i64::from(i32::MIN), i64::from(i32::MAX))
        } else {
            (40, 39, 0, i64::from(u32::MAX))
        };
        let ordered = |k: i64| if signed { i64::from(k as i32) } else { i64::from(k as u32) };
        let mut inputs = operands.map(|v| (v, self.s.m.int_value(v).map(ordered)));
        inputs.sort_by_key(|(_, constant)| constant.is_none());
        let [(_, first), (b, second), (d, third)] = inputs;
        let first = first?;
        let Some(second) = second else {
            // Removing a known extreme leaves the nearer of the two other values.
            let op = if first == floor {
                min
            } else if first == ceiling {
                max
            } else {
                return None;
            };
            return Some(self.s.op(self.cur, "binary.i32", Attr::ReadNone, self.s.t.i32, op, &[b, d]));
        };
        let (lo, hi) = (first.min(second), first.max(second));
        if let Some(v) = third {
            return Some(self.s.m.i32(v.clamp(lo, hi) as u32));
        }
        if lo == hi {
            return Some(self.s.m.i32(lo as u32));
        }
        let mut value = d;
        if lo > floor {
            let lo = self.s.m.i32(lo as u32);
            value = self.s.op(self.cur, "binary.i32", Attr::ReadNone, self.s.t.i32, max, &[value, lo]);
        }
        if hi < ceiling {
            let hi = self.s.m.i32(hi as u32);
            value = self.s.op(self.cur, "binary.i32", Attr::ReadNone, self.s.t.i32, min, &[value, hi]);
        }
        Some(value)
    }

    /// Numeric median given the first pair's minimum, which MED3's NaN path also uses.
    fn median_with_pair_min(&mut self, a: V, b: V, third: V, lo: V) -> V {
        let hi = self.binary(35, a, b);
        let t = self.binary(36, hi, third);
        self.binary(35, lo, t)
    }

    /// The median of three. With a NaN among them the hardware gives the
    /// minimum of the three instead (the host's minimum skips NaNs, so that
    /// is the smallest number among them).
    fn med3(&mut self, a: V, b: V, third: V) -> V {
        let c = self.cur;
        // Native clamp for med3(x, lo_const, hi_const) (ported from longroad 630bdb4 / Darner).
        if host_float_bits() & 4 != 0 {
            let k = [a, b, third].map(|x| self.s.m.float_k(x));
            let ordered = match k {
                [None, Some(x), Some(y)] => Some((a, b, third, x, y)),
                [Some(x), None, Some(y)] => Some((b, a, third, x, y)),
                [Some(x), Some(y), None] => Some((third, a, b, x, y)),
                _ => None,
            };
            if let Some((v, k1, k2, x, y)) = ordered
                && !x.is_nan()
                && !y.is_nan()
                // A native clamp can pick +0 instead of the minimum -0 for a NaN input.
                && !(x == 0.0 && y == 0.0 && x.to_bits() != y.to_bits())
            {
                let (lo, hi) = if x.total_cmp(&y).is_le() { (k1, k2) } else { (k2, k1) };
                let raised = self.binary(35, v, lo);
                return self.binary(36, raised, hi);
            }
        }
        let lo = self.binary(36, a, b);
        let median = self.median_with_pair_min(a, b, third, lo);
        let least = self.binary(36, lo, third);
        let nan_a = self.is_nan_f32(a);
        let nan_b = self.is_nan_f32(b);
        let nan_3 = self.is_nan_f32(third);
        let nan_ab = self.s.m.bin(c, Bin::Or, nan_a, nan_b);
        let nan = self.s.m.bin(c, Bin::Or, nan_ab, nan_3);
        self.s.m.select(c, nan, least, median)
    }

    fn med3_ieee_words(&mut self, inst: &Inst) -> Result<[V; 3], Why> {
        let Fields::Valu(v) = &inst.fields else {
            unreachable!()
        };
        let c = self.cur;
        let abs_mask = self.s.m.i32(0x7FFF_FFFF);
        let sign = self.s.m.i32(0x8000_0000);
        let src = |l: &mut Self, k| -> Result<V, Why> {
            // Floating arithmetic in a negation could itself quiet a signaling NaN.
            let op = v.src.get(k).ok_or("a missing operand")?;
            let mut bits = l.src_bits(inst, k, op)?;
            if v.abs >> k & 1 != 0 {
                bits = l.s.m.bin(c, Bin::And, bits, abs_mask);
            }
            if v.neg >> k & 1 != 0 {
                bits = l.s.m.bin(c, Bin::Xor, bits, sign);
            }
            Ok(bits)
        };
        Ok([src(self, 0)?, src(self, 1)?, src(self, 2)?])
    }

    /// With MODE.IEEE set, each min in MED3's NaN path takes a signaling NaN
    /// first and quiets it. With two NaNs of equal priority it takes the first.
    fn med3_ieee(&mut self, words: [V; 3]) -> V {
        let c = self.cur;
        let abs_mask = self.s.m.i32(0x7FFF_FFFF);
        let [a, b, third] = words.map(|bits| self.as_float(bits));
        // Keep operand order even with two constant bounds. The native clamp
        // shortcut can otherwise hide which min sees a signaling NaN (#4612).
        let lo = self.binary(36, a, b);

        let inf = self.s.m.i32(0x7F80_0000);
        let abs = words.map(|bits| self.s.m.bin(c, Bin::And, bits, abs_mask));
        let nans = abs.map(|bits| self.s.m.cmp(c, pred::IUGT, bits, inf));
        let [nan_a, nan_b, nan_c] = nans;
        let nan_ab = self.s.m.bin(c, Bin::Or, nan_a, nan_b);
        let any_nan = self.s.m.bin(c, Bin::Or, nan_ab, nan_c);
        // Take the payload and quieting path only on lanes with a NaN input.
        let numeric = self.s.m.new_block();
        let unordered = self.s.m.new_block();
        let join = self.s.m.new_block();
        self.s.m.terminate(c, Term::CondBr(any_nan, unordered, numeric));

        self.cur = numeric;
        let median = self.median_with_pair_min(a, b, third, lo);
        let median = self.as_int(median);
        self.s.m.terminate(numeric, Term::Br(join));

        self.cur = unordered;
        let c = unordered;
        let qnan_min = self.s.m.i32(0x7FC0_0000);
        let quiet_bit = self.s.m.i32(0x0040_0000);
        let [snan_a, snan_b, snan_c] = [0, 1, 2].map(|i| {
            let abs = abs[i];
            let below_quiet = self.s.m.cmp(c, pred::IULT, abs, qnan_min);
            self.s.m.bin(c, Bin::And, nans[i], below_quiet)
        });

        let snan_pair = self.s.m.bin(c, Bin::Or, snan_a, snan_b);
        let both_nan = self.s.m.bin(c, Bin::And, nan_a, nan_b);
        let first_is_nan = self.s.m.bin(c, Bin::Or, snan_pair, both_nan);
        let first_nan = self.s.m.select(c, snan_b, words[1], words[0]);
        let first_nan = self.s.m.select(c, snan_a, words[0], first_nan);
        let first_nan = self.s.m.bin(c, Bin::Or, first_nan, quiet_bit);
        let lo_bits = self.as_int(lo);
        let first = self.s.m.select(c, first_is_nan, first_nan, lo_bits);
        let first = self.as_float(first);

        let least = self.binary(36, first, third);
        let least = self.as_int(least);
        let both_nan = self.s.m.bin(c, Bin::And, first_is_nan, nan_c);
        let least = self.s.m.select(c, both_nan, first_nan, least);
        let quiet_third = self.s.m.bin(c, Bin::Or, words[2], quiet_bit);
        let least = self.s.m.select(c, snan_c, quiet_third, least);
        self.s.m.terminate(unordered, Term::Br(join));

        self.cur = join;
        let result = self.s.m.phi(join, self.s.t.i32);
        self.s.m.set_phi(result, vec![(median, numeric), (least, unordered)]);
        self.as_float(result)
    }

    /// The same MODE.IEEE value supplies both MED3 and the guest's readback.
    fn ieee_mode_value(&mut self, inst: &Inst) -> Result<V, Why> {
        match self.float_mode.ieee {
            IeeeMode::Fixed(on) => Ok(self.s.m.i32(u32::from(on))),
            IeeeMode::Runtime => self.i32_of(inst.read(Reg::ModeIeee).ok_or("an untracked MODE.IEEE")?),
            IeeeMode::Unknown => Err("initial HW_REG_MODE.IEEE"),
        }
    }

    fn med3_runtime_ieee(&mut self, inst: &Inst, omod: u8) -> Result<V, Why> {
        let mode = self.ieee_mode_value(inst)?;
        // Materialize both sets of sources in the common block, before either
        // arm can populate a shared cache of lazily lowered operands.
        let words = self.med3_ieee_words(inst)?;
        let (a, b, third) = (self.fsrc(inst, 0)?, self.fsrc(inst, 1)?, self.fsrc(inst, 2)?);
        let zero = self.s.m.i32(0);
        let enabled = self.s.m.cmp(self.cur, pred::NE, mode, zero);
        let on = self.s.m.new_block();
        let off = self.s.m.new_block();
        let join = self.s.m.new_block();
        self.s.m.terminate(self.cur, Term::CondBr(enabled, on, off));

        self.cur = off;
        let value = self.med3(a, b, third);
        let value = self.float_scale(value, omod);
        let off_bits = self.as_int(value);
        self.s.m.terminate(off, Term::Br(join));

        self.cur = on;
        let value = self.med3_ieee(words);
        let on_bits = self.as_int(value);
        let on_tail = self.cur;
        self.s.m.terminate(on_tail, Term::Br(join));

        self.cur = join;
        let result = self.s.m.phi(join, self.s.t.i32);
        self.s.m.set_phi(result, vec![(on_bits, on_tail), (off_bits, off)]);
        Ok(self.as_float(result))
    }

    /// `a - floor(a)`, which on the hardware never reaches 1.0: where it
    /// would round to it (a tiny negative `a`), the result is `below_one`,
    /// the largest value under 1.0 in the operation's width. Hosts differ
    /// here (some give 1.0). Comparing against a `threshold` distinct from
    /// `below_one` prevents drivers (observed on NVIDIA) from folding
    /// `r > k ? k : r` into `minNum` (`FMNMX`) and swallowing NaN.
    fn fract(&mut self, a: V, threshold: f32, below_one: f32) -> V {
        let c = self.cur;
        let r = self.unary(22, a);
        let limit = self.s.m.f32(threshold.to_bits());
        let k = self.s.m.f32(below_one.to_bits());
        let over = self.s.m.cmp(c, pred::OGE, r, limit);
        self.s.m.select(c, over, k, r)
    }

    /// Sine, or cosine, of an angle in turns, as the hardware takes it. The
    /// whole turns are taken off first (`x - round_even(x)`, exact, within
    /// half a turn), so a large angle keeps its fraction; scaling to radians
    /// first rounds it away. A zero passes unreduced (the sine of -0 is -0).
    /// The sine of a half turn and the cosine of a quarter turn are exactly
    /// +0 on the hardware, where the host's function of the rounded angle
    /// gives about 1e-7. Infinities and NaN give NaN.
    /// shortcut: below 2^-12 turns the hardware scales by a slightly
    /// different constant than 2π (a last-place difference).
    fn trig_turns(&mut self, x: V, cosine: bool) -> V {
        let c = self.cur;
        let zero = self.s.m.f32(0);
        let whole = self.unary(26, x);
        let part = self.s.m.bin(c, Bin::Sub, x, whole);
        let is_zero = self.s.m.cmp(c, pred::OEQ, x, zero);
        let part = self.s.m.select(c, is_zero, x, part);
        let k = self.s.m.f32(TWO_PI.to_bits());
        let angle = self.s.m.bin(c, Bin::Mul, part, k);
        let r = self.unary(if cosine { 12 } else { 13 }, angle);
        let at = if cosine { 0.25f32 } else { 0.5 };
        let at = self.s.m.f32(at.to_bits());
        let size = self.unary(6, part);
        let exact = self.s.m.cmp(c, pred::OEQ, size, at);
        self.s.m.select(c, exact, zero, r)
    }

    /// The high dword of a 32 × 32-bit product.
    fn mul_hi(&mut self, a: V, b: V, signed: bool) -> V {
        let c = self.cur;
        let i64t = self.s.m.int(64);
        let ext = if signed { Cast::SExt } else { Cast::ZExt };
        let a = self.s.m.cast(c, ext, a, i64t);
        let b = self.s.m.cast(c, ext, b, i64t);
        let m = self.s.m.bin(c, Bin::Mul, a, b);
        let k32 = self.s.m.int_const(i64t, 32);
        let hi = self.s.m.bin(c, Bin::LShr, m, k32);
        self.s.flags |= flags::INT64;
        self.s.m.cast(c, Cast::Trunc, hi, self.s.t.i32)
    }

    /// `0 × anything = 0`, as in D3D9: the product of sources 0 and 1 of `inst`, `a`
    /// and `b` as [`Self::fsrc`] reads them.
    ///
    /// A source multiplied by itself is the plain product, which gives the same bits for
    /// every value: the legacy rule gives +0 where `x == 0` holds (±0, and a denormal
    /// where the host's compare flushes it), and there `x × x` is +0 too (a denormal's
    /// square is below half the least denormal, so +0 to nearest whether the host
    /// flushes or not); everywhere else the legacy product is the plain one.
    fn legacy_mul(&mut self, inst: &Inst, a: V, b: V) -> V {
        let c = self.cur;
        if self.same_fsrc(inst, 0, 1) {
            return self.s.m.bin(c, Bin::Mul, a, a);
        }
        // `0 * anything = +0.0` (even for Inf/NaN).
        let is_zero = |x: V| self.s.m.float_k(x).is_some_and(|k| k == 0.0);
        if is_zero(a) || is_zero(b) {
            return self.s.m.f32(0);
        }
        let m = self.s.m.bin(c, Bin::Mul, a, b);
        // Both provably finite and non-negative: neither can be Inf/NaN/-0.0, so
        // plain `fmul` is 100% bit-exact everywhere and unlocks hardware FFMA.
        if self.s.m.is_provably_finite_f32(a, 6)
            && self.s.m.is_provably_finite_f32(b, 6)
            && self.s.m.is_provably_nonneg_f32(a, 6)
            && self.s.m.is_provably_nonneg_f32(b, 6)
        {
            return m;
        }
        // A factor that is never zero (a normal constant, or a value proven to lie away
        // from zero, which no host's compare flushes) needs no compare: with both such,
        // the plain product is the legacy one.
        let nonzero_a = self.s.m.is_provably_nonzero_finite_f32(a);
        let nonzero_b = self.s.m.is_provably_nonzero_finite_f32(b);
        if nonzero_a && nonzero_b {
            return m;
        }
        // NVIDIA host float fast-path (default ON on NVIDIA): with one never-zero
        // factor, only the other one's compare is left. Finite factors are not enough
        // to drop a compare: `-3 * 0` is -0 where the legacy product is +0.
        if host_float_bits() & 2 != 0 {
            let asked = if nonzero_a {
                Some(b)
            } else if nonzero_b {
                Some(a)
            } else {
                None
            };
            if let Some(asked) = asked {
                let zero = self.s.m.f32(0);
                let z = self.s.m.cmp(c, pred::OEQ, asked, zero);
                return self.s.m.select(c, z, zero, m);
            }
        }
        let zero = self.s.m.f32(0);
        let az = self.s.m.cmp(c, pred::OEQ, a, zero);
        let bz = self.s.m.cmp(c, pred::OEQ, b, zero);
        let z = self.s.m.bin(c, Bin::Or, az, bz);
        self.s.m.select(c, z, zero, m)
    }

    // ---- lane booleans ----

    /// The code of lane boolean `b` in DXIL block `at`: compares the exact number of
    /// uncached BDD nodes in `st.bools` vs [`Reordered`] for block `at`, choosing the
    /// smaller DAG (preferring [`Reordered`] on ties) so exponential reversal blowups
    /// never bloat emitted DXIL. `self.bools` stays strictly per-block `(at, reordered, b)`.
    fn boolean(&mut self, b: Bool, at: usize) -> Result<V, Why> {
        if b == Bool::TRUE || b == Bool::FALSE {
            return Ok(self.s.m.bool(b == Bool::TRUE));
        }
        let st = self.x.st;
        let orig_ops = st
            .bools
            .uncached_ops(b, usize::MAX, |n| self.bools.contains_key(&(at, false, n)));
        if orig_ops == 0 {
            return self.lowered(b, false, at);
        }
        if let Some(r) = self.reordered.import(&st.bools, b) {
            let reordered_ops = self.reordered.uncached_ops(
                r,
                orig_ops.saturating_add(1),
                |n| self.bools.contains_key(&(at, true, n)),
            );
            if reordered_ops <= orig_ops {
                return self.lowered(r, true, at);
            }
        }
        self.lowered(b, false, at)
    }

    /// The code of `b`, a node of [`Self::reordered`] (`reordered`) or of the
    /// structurisation's table, node by node: a node's code is made once per block.
    fn lowered(&mut self, b: Bool, reordered: bool, at: usize) -> Result<V, Why> {
        if b == Bool::TRUE || b == Bool::FALSE {
            return Ok(self.s.m.bool(b == Bool::TRUE));
        }
        if let Some(&v) = self.bools.get(&(at, reordered, b)) {
            return Ok(v);
        }
        let node = if reordered {
            self.reordered.node(b)
        } else {
            self.x.st.bools.node(b)
        };
        let (atom, lo, hi) = node.expect("not a constant");
        let a = self.atom(atom, at)?;
        let m = &mut self.s.m;
        let v = match (lo, hi) {
            (Bool::FALSE, Bool::TRUE) => a,
            (Bool::TRUE, Bool::FALSE) => {
                let t = m.bool(true);
                m.bin(at, Bin::Xor, a, t)
            }
            (Bool::FALSE, h) => {
                let h = self.lowered(h, reordered, at)?;
                self.s.m.bin(at, Bin::And, a, h)
            }
            (l, Bool::TRUE) => {
                let l = self.lowered(l, reordered, at)?;
                self.s.m.bin(at, Bin::Or, a, l)
            }
            (l, Bool::FALSE) => {
                let l = self.lowered(l, reordered, at)?;
                let t = self.s.m.bool(true);
                let na = self.s.m.bin(at, Bin::Xor, a, t);
                self.s.m.bin(at, Bin::And, na, l)
            }
            (Bool::TRUE, h) => {
                let h = self.lowered(h, reordered, at)?;
                let t = self.s.m.bool(true);
                let na = self.s.m.bin(at, Bin::Xor, a, t);
                self.s.m.bin(at, Bin::Or, na, h)
            }
            (l, h) => {
                let l = self.lowered(l, reordered, at)?;
                let h = self.lowered(h, reordered, at)?;
                self.s.m.select(at, a, h, l)
            }
        };
        self.bools.insert((at, reordered, b), v);
        Ok(v)
    }

    fn atom(&mut self, atom: Atom, at: usize) -> Result<V, Why> {
        match atom {
            Atom::Lane(v) => self.lane_bits.get(&v).copied().ok_or_else(|| {
                self.lane_fail
                    .get(&v)
                    .copied()
                    .unwrap_or("a lane mask from a carry")
            }),
            Atom::Uniform(v) => match self.get(v)? {
                Val::Bit(x) => Ok(x),
                Val::I32(x) => {
                    let z = self.s.m.i32(0);
                    Ok(self.s.m.cmp(at, pred::NE, x, z))
                }
                Val::Missing(w) => Err(w),
            },
            Atom::Phi(id) => {
                if let Some(&v) = self.mask_phis.get(&id) {
                    return Ok(v);
                }
                let &(b, i) = self
                    .phi_at
                    .get(&id)
                    .ok_or("a lane-mask join without a phi")?;
                let blk = self.block[b].ok_or("an unreachable join")?;
                let v = self.s.m.phi(blk, self.s.t.i1);
                self.mask_phis.insert(id, v);
                self.pending_masks.push((v, b, i));
                Ok(v)
            }
            // shortcut: "some lane of the quad is set" is taken as true: the
            // lanes it adds only feed derivatives, and exports keep their own
            // masks. Wrong if such a section had a side effect.
            Atom::Quad(_) => Ok(self.s.m.bool(true)),
            Atom::QuadLive(v) => self.quad_live(v),
            // With console lanes, a mask held as a number is the console's:
            // the lane tests its own bit, lanes 32-63 in the high dword the
            // use reads. A dword with no number refuses the program.
            Atom::Opaque(lo, hi) if self.console_lanes => {
                let word = |l: &mut Self, v: Value| match l.get(v)? {
                    Val::I32(x) => Ok(x),
                    _ => Err("an opaque lane mask"),
                };
                let lo = word(self, lo)?;
                let hi = if self.x.native.wave64 { Some(word(self, hi)?) } else { None };
                Ok(self.lane_bit(at, lo, hi))
            }
            Atom::Constant(k) if self.console_lanes => {
                let lo = self.s.m.i32(k as u32);
                let hi = self.s.m.i32((k >> 32) as u32);
                Ok(self.lane_bit(at, lo, Some(hi)))
            }
            Atom::Opaque(..) => Err("an opaque lane mask"),
            Atom::Constant(_) => Err("a constant lane mask"),
        }
    }

    /// A console wave64 program in host waves of 32: the first console thread of this host wave
    /// (0, 32, 64, ...). A GPU need not give a host wave consecutive thread indices (NVIDIA's
    /// 8 x 8 groups), so each wave takes the next 32 from an LDS counter instead: every thread
    /// zeroes it, the group meets, each wave's first lane adds 32 and the wave takes what it
    /// found. A partial host wave owns the group's final threads and does not advance the
    /// counter. Branch-free, in the entry block, which every thread runs.
    fn wave_base(&mut self) -> Option<V> {
        let slot = self.halves?;
        if let Some(v) = self.wave_base {
            return Some(v);
        }
        let (e, i32t) = (self.s.entry, self.s.t.i32);
        let lds = self.s.lds();
        let k = self.s.m.i32(slot);
        let ptr = self.s.m.element(e, lds, k);
        let zero = self.s.m.i32(0);
        self.s.m.store(e, ptr, zero);
        self.group_sync(e);
        let lane = self.s.op(e, "waveGetLaneIndex", Attr::ReadOnly, i32t, 111, &[]);
        let first = self.s.m.cmp(e, pred::EQ, lane, zero);
        let k32 = self.s.m.i32(32);
        let group = self.s.threads.expect("compute group").iter().product::<u32>();
        let partial = if group % 32 != 0 {
            let four = self.s.m.named_struct("dx.types.fouri32", vec![i32t; 4]);
            let yes = self.s.m.bool(true);
            let bits = self.s.op(e, "waveActiveBallot", Attr::NoUnwind, four, 116, &[yes]);
            let lo = self.s.m.extract(e, bits, 0);
            let count = self.s.op(e, "unaryBits.i32", Attr::ReadNone, i32t, 31, &[lo]);
            Some(self.s.m.cmp(e, pred::IULT, count, k32))
        } else {
            None
        };
        let add = self.s.m.select(e, first, k32, zero);
        let add = partial.map_or(add, |small| self.s.m.select(e, small, zero, add));
        let ptr = self.s.m.element(e, lds, k);
        let old = self.s.m.atomic(e, Rmw::Add, ptr, add);
        let base = self.s.op(e, "waveReadLaneFirst.i32", Attr::NoUnwind, i32t, 118, &[old]);
        // A partial wave owns the tail even when it reaches the allocator
        // first. Only full waves reserve ranges from the counter; otherwise
        // a later full wave can extend past the group and leave a hole.
        let base = partial.map_or(base, |small| {
            let tail = self.s.m.i32(group / 32 * 32);
            self.s.m.select(e, small, tail, base)
        });
        self.s.flags |= flags::WAVE_OPS;
        self.wave_base = Some(base);
        Some(base)
    }

    /// The console thread index of this thread in the group: `wave_base` plus the host lane
    /// (host waves of 32), else the wave's first thread index rounded down plus the lane.
    fn console_thread(&mut self) -> V {
        let (e, i32t) = (self.s.entry, self.s.t.i32);
        let lane = self.s.op(e, "waveGetLaneIndex", Attr::ReadOnly, i32t, 111, &[]);
        if let Some(base) = self.wave_base() {
            return self.s.m.bin(e, Bin::Add, base, lane);
        }
        let flat = self.s.op(e, "flattenedThreadIdInGroup.i32", Attr::ReadNone, i32t, 96, &[]);
        let first = self.s.op(e, "waveReadLaneFirst.i32", Attr::NoUnwind, i32t, 118, &[flat]);
        let wave = self.s.wave_size.unwrap_or(32);
        let mask = self.s.m.i32(!(wave - 1));
        let base = self.s.m.bin(e, Bin::And, first, mask);
        self.s.m.bin(e, Bin::Add, base, lane)
    }

    /// This thread's console lane (0..63): its relabelled thread index (`thread_id`), whose host
    /// wave holds a 32-aligned run of console lanes. Without `exchange`: the host lane.
    fn console_lane(&mut self) -> V {
        if self.exchange.is_none() {
            return self.lane_index();
        }
        if let Some(v) = self.clane {
            return v;
        }
        let (e, i32t) = (self.s.entry, self.s.t.i32);
        let f = self.console_thread();
        let _ = i32t;
        let k63 = self.s.m.i32(63);
        let cl = self.s.m.bin(e, Bin::And, f, k63);
        self.s.flags |= flags::WAVE_OPS;
        self.clane = Some(cl);
        cl
    }

    /// A group barrier with an LDS fence in `block`.
    fn group_sync(&mut self, block: usize) {
        self.meets.push(self.ir_block(block));
        let mode = self.s.m.i32(MEETING_MODE);
        let void = self.s.t.void;
        self.s.op(block, "barrier", Attr::NoDuplicate, void, 80, &[mode]);
    }

    /// The IR block whose lowering made DXIL block `block`: the block being lowered, or an
    /// earlier one whose last DXIL block it is (a mask exchanged where it was written).
    fn ir_block(&self, block: usize) -> usize {
        if block == self.cur {
            return self.cur_ir;
        }
        (0..self.tail.len())
            .find(|&b| self.tail[b] == Some(block) || self.block[b] == Some(block))
            .unwrap_or(self.cur_ir)
    }

    /// `exchange`: each host wave gives `mine` (the same in all its lanes) for its half; both get
    /// (lower half's, upper half's). A group with no upper half gets 0 for it.
    fn exchange_halves(&mut self, at: usize, mine: V) -> (V, V) {
        let Some((slot, small, _)) = self.exchange.as_ref().map(|(a, b, _)| (*a, *b, ())) else {
            let z = self.s.m.i32(0);
            return (mine, z);
        };
        if small {
            let z = self.s.m.i32(0);
            return (mine, z);
        }
        if self.local {
            // each host wave on its own: its half holds `mine`, the other nothing
            let cl = self.console_lane();
            let (k32, z) = (self.s.m.i32(32), self.s.m.i32(0));
            let upper = self.s.m.cmp(at, pred::IUGE, cl, k32);
            let lo = self.s.m.select(at, upper, z, mine);
            let hi = self.s.m.select(at, upper, mine, z);
            return (lo, hi);
        }
        // the pair of dwords of this thread's console wave: its half's, then both
        let pair = self.exchange_pair(slot);
        let cl = self.console_lane();
        let five = self.s.m.i32(5);
        let half = self.s.m.bin(at, Bin::LShr, cl, five);
        let index = self.s.m.bin(at, Bin::Add, pair, half);
        let lds = self.s.lds();
        let ptr = self.s.m.element(at, lds, index);
        self.s.m.store(at, ptr, mine);
        self.group_sync(at);
        let one = self.s.m.i32(1);
        let k1 = self.s.m.bin(at, Bin::Add, pair, one);
        let p0 = self.s.m.element(at, lds, pair);
        let p1 = self.s.m.element(at, lds, k1);
        let lo = self.s.m.load(at, p0);
        let hi = self.s.m.load(at, p1);
        // the slots are written again only after every thread read them
        self.group_sync(at);
        (lo, hi)
    }

    /// The first of the two exchange dwords of this thread's console wave (made in the entry
    /// block): a group of several console waves has a pair for each.
    fn exchange_pair(&mut self, slot: u32) -> V {
        if let Some(v) = self.pair {
            return v;
        }
        let e = self.s.entry;
        let thread = self.console_thread();
        let six = self.s.m.i32(6);
        let wave = self.s.m.bin(e, Bin::LShr, thread, six);
        let one = self.s.m.i32(1);
        let twice = self.s.m.bin(e, Bin::Shl, wave, one);
        let base = self.s.m.i32(slot);
        let v = self.s.m.bin(e, Bin::Add, base, twice);
        self.pair = Some(v);
        v
    }

    /// The first dword of the second exchange slot (`exchange_extra`) for this thread's
    /// console wave, computed once in the entry block.
    fn exchange_pair_extra(&mut self, slot: u32, extra: u32) -> V {
        if let Some(v) = self.pair_extra {
            return v;
        }
        let pair = self.exchange_pair(slot);
        let e = self.s.entry;
        let delta = self.s.m.i32(extra - slot);
        let v = self.s.m.bin(e, Bin::Add, pair, delta);
        self.pair_extra = Some(v);
        v
    }

    /// P4-4 (4.1): exchanges two wave-uniform dwords `(a, b)` between the two 32-lane
    /// halves of a console wave64 in a single pair of group barriers (4 -> 2 barriers)
    /// when `exchange_extra` fits within the 32 KiB LDS budget; otherwise falls back
    /// cleanly to two `exchange_halves` calls.
    fn exchange_halves_pair(&mut self, at: usize, a: V, b: V) -> ((V, V), (V, V)) {
        let Some((slot, small, _)) = self.exchange.as_ref().map(|(a, b, _)| (*a, *b, ())) else {
            let z = self.s.m.i32(0);
            return ((a, z), (b, z));
        };
        if small || self.local {
            return (self.exchange_halves(at, a), self.exchange_halves(at, b));
        }
        let Some(extra) = self.exchange_extra else {
            return (self.exchange_halves(at, a), self.exchange_halves(at, b));
        };
        let pair_a = self.exchange_pair(slot);
        let pair_b = self.exchange_pair_extra(slot, extra);
        let cl = self.console_lane();
        let five = self.s.m.i32(5);
        let half = self.s.m.bin(at, Bin::LShr, cl, five);
        let idx_a = self.s.m.bin(at, Bin::Add, pair_a, half);
        let idx_b = self.s.m.bin(at, Bin::Add, pair_b, half);
        let lds = self.s.lds();
        let ptr_a = self.s.m.element(at, lds, idx_a);
        self.s.m.store(at, ptr_a, a);
        let ptr_b = self.s.m.element(at, lds, idx_b);
        self.s.m.store(at, ptr_b, b);
        self.group_sync(at);
        let one = self.s.m.i32(1);
        let ka1 = self.s.m.bin(at, Bin::Add, pair_a, one);
        let kb1 = self.s.m.bin(at, Bin::Add, pair_b, one);
        let pa0 = self.s.m.element(at, lds, pair_a);
        let pa1 = self.s.m.element(at, lds, ka1);
        let pb0 = self.s.m.element(at, lds, pair_b);
        let pb1 = self.s.m.element(at, lds, kb1);
        let a_lo = self.s.m.load(at, pa0);
        let a_hi = self.s.m.load(at, pa1);
        let b_lo = self.s.m.load(at, pb0);
        let b_hi = self.s.m.load(at, pb1);
        self.group_sync(at);
        ((a_lo, a_hi), (b_lo, b_hi))
    }

    /// P4-4 (4.4): unified Wave64-emulated ballot of `m` (or `!m` when `negated` is true)
    /// returning `(lo_u32, hi_u32)` and caching per `(ir_blk, m, negated)` when `can_cache`
    /// holds (unguarded top-level spine or finished `tail[b]` / `entry`).
    fn wave64_ballot(
        &mut self,
        ir_blk: Option<usize>,
        at: usize,
        m: Bool,
        negated: bool,
        can_cache: bool,
    ) -> Result<(V, V), Why> {
        let key = (ir_blk, m, negated);
        if can_cache && let Some(&xy) = self.wave64_ballots.get(&key) {
            return Ok(xy);
        }
        let mut bit = self.boolean(m, at)?;
        if negated {
            let t = self.s.m.bool(true);
            bit = self.s.m.bin(at, Bin::Xor, bit, t);
        }
        let i32t = self.s.t.i32;
        let four = self.s.m.named_struct("dx.types.fouri32", vec![i32t; 4]);
        let r = self
            .s
            .op(at, "waveActiveBallot", Attr::NoUnwind, four, 116, &[bit]);
        self.s.flags |= flags::WAVE_OPS;
        let half = self.s.m.extract(at, r, 0);
        let xy = self.exchange_halves(at, half);
        if can_cache {
            self.wave64_ballots.insert(key, xy);
        }
        Ok(xy)
    }

    /// The console's decision of the branch closing IR block `b`, which the wave takes
    /// together ([`Structured::wide`]): `when` is the lane's own bit, and the branch is taken
    /// when some lane's `when` holds (`execnz`, `vccnz`, SCC of a mask operation set) or
    /// when every lane's does (`execz`, `vccz`, that SCC clear), [`Structured::wave_any`].
    /// Each host wave asks its lanes and the halves exchange the answers, so both go the
    /// same way and can meet again inside the branch.
    /// SCC of a mask operation as data ([`Structured::scc_some`]): whether some lane of the
    /// console wave has its bit of the result, asked where the operation stands. The lanes
    /// that are elsewhere have no bit (the result is ANDed with EXEC or is EXEC), so with
    /// the console's waves the host wave's answer is the console's; two host waves of 32
    /// exchange theirs, which needs every lane there.
    fn scc_some(&mut self, scc: Value) -> Result<V, Why> {
        let &m = self.x.st.scc_some.get(&scc).ok_or(LANE_MASK)?;
        // (not for a console wave cut into host waves that do not exchange)
        if !self.console_lanes || self.local || self.exchange.is_none() && self.halves.is_some() {
            return Err(LANE_MASK);
        }
        let made = self.def_block.get(&scc).copied();
        let at = match made {
            None => self.s.entry,
            Some(b) if b == self.cur_ir => self.cur,
            Some(b) => self.tail[b].ok_or("a lane mask written after its use")?,
        };
        if !self.exchange.as_ref().is_some_and(|e| !e.1) {
            let bit = self.boolean(m, at)?;
            let i1t = self.s.t.i1;
            let some = self.s.op(at, "waveAnyTrue", Attr::NoUnwind, i1t, 113, &[bit]);
            self.s.flags |= flags::WAVE_OPS;
            return Ok(some);
        }
        if !made.is_none_or(|b| self.all_lanes(b)) {
            need(made.unwrap_or(0));
            return Err("a lane mask exchanged where not every lane runs");
        }
        let can_cache = made != Some(self.cur_ir)
            || (self.span.is_none() && self.guard_depth == 0);
        let (lo, hi) = self.wave64_ballot(made, at, m, false, can_cache)?;
        let both = self.s.m.bin(at, Bin::Or, lo, hi);
        let z = self.s.m.i32(0);
        Ok(self.s.m.cmp(at, pred::NE, both, z))
    }

    fn wave_wide(&mut self, b: usize, when: Bool) -> Result<V, Why> {
        const WHY: Why = "a wave-wide branch where not every lane runs";
        let any = self.x.st.wave_any.get(b).copied().flatten().ok_or("a wave-wide branch on a scalar condition")?;
        if self.exchange.is_none() && self.halves.is_none() && self.console_lanes && self.mask_data == MaskData::Console {
            // The host's waves are the console's: the wave's own answer. The lanes that are
            // elsewhere have no bit set, as on the console, so "some lane" needs no one but
            // the lanes here, and "every lane's bit is clear" is true of the others anyway.
            let c = self.cur;
            let mine = self.boolean(when, c)?;
            let i1t = self.s.t.i1;
            self.s.flags |= flags::WAVE_OPS;
            let (name, code) = if any { ("waveAnyTrue", 113) } else { ("waveAllTrue", 114) };
            return Ok(self.s.op(c, name, Attr::NoUnwind, i1t, code, &[mine]));
        }
        if self.local || !self.exchange.as_ref().is_some_and(|e| !e.1) {
            return Err(WHY);
        }
        if !self.all_lanes(b) {
            need(b);
            return Err(WHY);
        }
        let c = self.cur;
        let can_cache = self.span.is_none() && self.guard_depth == 0;
        // For `any == false` (every lane satisfies `when`), ballot `!when` and test
        // `(lo_not | hi_not) == 0` so partial waves (`group % 64 != 0`) are exact.
        let (target_b, negated) = if any {
            (when, false)
        } else if let Some(not_when) = self.x.st.bools.lookup_not(when) {
            (not_when, false)
        } else {
            (when, true)
        };
        let (lo, hi) = self.wave64_ballot(Some(b), c, target_b, negated, can_cache)?;
        let c = self.cur;
        let both = self.s.m.bin(c, Bin::Or, lo, hi);
        let z = self.s.m.i32(0);
        Ok(self.s.m.cmp(c, if any { pred::NE } else { pred::EQ }, both, z))
    }

    /// Whether every lane runs IR block `b` (always true without `exchange`).
    fn all_lanes(&self, b: usize) -> bool {
        self.exchange.as_ref().is_none_or(|(_, _, all)| all.get(b).copied().unwrap_or(false))
    }

    /// This lane's bit of the mask `lo`, `hi` (wave64), by its console lane: with a console
    /// wave cut into host waves of 32 (`halves`), a host wave's lanes are 32 of the console's
    /// (`console_thread`), not 0..31.
    fn lane_bit(&mut self, at: usize, lo: V, hi: Option<V>) -> V {
        self.s.flags |= flags::WAVE_OPS;
        let lane = if self.exchange.is_some() {
            self.console_lane()
        } else if self.halves.is_some() {
            let f = self.console_thread();
            let k63 = self.s.m.i32(63);
            self.s.m.bin(self.s.entry, Bin::And, f, k63)
        } else {
            self.s.op(at, "waveGetLaneIndex", Attr::ReadOnly, self.s.t.i32, 111, &[])
        };
        let (k31, k32, one, z) = (
            self.s.m.i32(31),
            self.s.m.i32(32),
            self.s.m.i32(1),
            self.s.m.i32(0),
        );
        let word = match hi {
            Some(hi) => {
                let low = self.s.m.cmp(at, pred::IULT, lane, k32);
                self.s.m.select(at, low, lo, hi)
            }
            None => lo,
        };
        let sh = self.s.m.bin(at, Bin::And, lane, k31);
        let t = self.s.m.bin(at, Bin::LShr, word, sh);
        let t = self.s.m.bin(at, Bin::And, t, one);
        self.s.m.cmp(at, pred::NE, t, z)
    }

    fn guard(&mut self, b: usize, i: usize) -> Result<Option<V>, Why> {
        if self.unguarded {
            return Ok(None);
        }
        let g = match self.x.st.guards[b][i] {
            None => None,
            Some(g) => Some(self.boolean(g, self.cur)?),
        };
        // Behind a branch a stripped form left out, a lane that was not in EXEC there
        // writes and stores nothing, whatever the guard says: no instruction of the region
        // runs such a lane on the console (`settle_left`), and here it may have come by a
        // way (`ir::ways`, the scalars of a wave that skipped its loads) that the guard's
        // path conditions do not describe.
        let Some(Gone { stays, .. }) = self.gone(b)? else {
            return Ok(g);
        };
        let Some(g) = g else { return Ok(Some(stays)) };
        if let Some(&both) = self.live_guards.get(&(self.cur, g)) {
            return Ok(Some(both));
        }
        let both = self.s.m.bin(self.cur, Bin::And, g, stays);
        self.live_guards.insert((self.cur, g), both);
        Ok(Some(both))
    }

    /// Whether this thread's wave is gone in IR block `b`, and its lane ([`Gone`]): `None`
    /// where no branch left out by a stripped form lies before `b` ([`crate::ir::left`]).
    ///
    /// The console's wave takes such a branch when none of its lanes is left in EXEC and
    /// then runs nothing of the region behind it. Here every lane goes on, so that the
    /// group's barriers in the region are reached by all of its threads; and what the
    /// console does not run must not happen. At an early-out a gone wave ends where every
    /// lane of its host wave stands at the branch together ([`Gone::ended`]). Else it walks
    /// the region inert: its memory loads are skipped ([`Span`]), its writes and stores
    /// are held off lane by lane ([`Self::guard`]), and its loops are left at their next
    /// test ([`Self::exit`]). The wave's scalars are then not the console's (the loads give
    /// zero), which nothing sees: no instruction of the region runs a lane that was not in
    /// EXEC at the branch, and none after it reads a scalar the region wrote
    /// ([`Self::settle_left`], `ir::without_skips`).
    ///
    /// Who answers "no lane is left":
    /// - the host wave, by a ballot of its lanes, where the region holds no meeting of the
    ///   group. Nothing the wave does or leaves undone there reaches another wave, and its
    ///   own lanes are all masked, so it may go its own way through the region whether or
    ///   not the other half of its console wave has lanes.
    /// - where the region holds a meeting (an exchange between the halves of a console
    ///   wave, a barrier before an LDS access, the title's own barrier), each host wave puts
    ///   its ballot in its dword of group memory, the group meets, and every thread reads
    ///   back; the group meets again before the dwords are written anew. In a group of one
    ///   console wave that answer is the console's own test. In a group of several, each
    ///   console wave reads its own two dwords where it ends at the branch (the threads that
    ///   have not ended meet without it, as on the console) or where every meeting of the
    ///   region lies on every way through it and in none of its loops (an inert wave meets
    ///   as often as a live one); elsewhere every thread reads all of them, and a console
    ///   wave with no lane left walks the region as before while another wave of its group
    ///   has one: that case is not exact.
    ///
    /// A branch nested in the region of another is gone where its own answer says so or
    /// the outer one's did.
    fn gone(&mut self, b: usize) -> Result<Option<Gone>, Why> {
        let Some(k) = self.inner.get(b).copied().flatten() else {
            return Ok(None);
        };
        self.gone_site(k)
    }

    /// [`Self::gone`] behind branch `k` of `left`.
    fn gone_site(&mut self, k: usize) -> Result<Option<Gone>, Why> {
        if let Some(&r) = self.gone.get(&k) {
            return Ok(Some(r));
        }
        let site = self.left[k].block;
        let around = self.gone(site)?;
        let at = self.tail[site].ok_or("a branch left out that is lowered after its region")?;
        let &left = self.x.st.left.get(&site).ok_or("a branch left out without its lane mask")?;
        let mut leaves = self.boolean(left, at)?;
        if let Some(around) = around {
            leaves = self.s.m.bin(at, Bin::Or, leaves, around.leaves);
        }
        let t = self.s.m.bool(true);
        let stays = self.s.m.bin(at, Bin::Xor, leaves, t);
        let i1t = self.s.t.i1;
        let mut some = self.s.op(at, "waveAnyTrue", Attr::NoUnwind, i1t, 113, &[stays]);
        self.s.flags |= flags::WAVE_OPS;
        // At an early-out a gone wave ends, as the console's does, and walks nothing of the
        // region. Every lane of the host wave must be at the branch together for its answer
        // to speak for all of them. (A branch whose block closes a loop keeps its iteration
        // test: no end there.)
        let whole = self.every.as_ref().is_some_and(|e| e[site]);
        let ends = self.left[k].ends
            && whole
            && !self.s.pixel
            && matches!(self.s.m.term(at), Some(Term::Br(_)));
        if self.ask.contains(&site)
            && let Some(slot) = self.gone_slot
        {
            if !whole {
                need(site);
                return Err("a branch left out before a meeting where not every lane runs");
            }
            let group = self.s.threads.map_or(0, |t| t.iter().product::<u32>());
            // Each console wave answers for itself (its two host waves' dwords) where its
            // going differs from the group's in nothing another wave meets: it ends there,
            // or the region's meetings are on every way through it ([`Self::settle_left`]).
            // Else every host wave of the group answers together.
            let console = group > 64 && group.is_multiple_of(64) && (ends || self.wavewise.contains(&site));
            let own = match self.gone_own {
                Some(v) => v,
                None => {
                    // (host waves of 32 hold threads 32k..32k+31 of the group, `wave_base`)
                    let e = self.s.entry;
                    let thread = self.console_thread();
                    let five = self.s.m.i32(5);
                    let wave = self.s.m.bin(e, Bin::LShr, thread, five);
                    let base = self.s.m.i32(slot);
                    let v = self.s.m.bin(e, Bin::Add, base, wave);
                    self.gone_own = Some(v);
                    v
                }
            };
            let i32t = self.s.t.i32;
            let lds = self.s.lds();
            let mine = self.s.m.cast(at, Cast::ZExt, some, i32t);
            let ptr = self.s.m.element(at, lds, own);
            self.s.m.store(at, ptr, mine);
            self.group_sync(at);
            let mut all = self.s.m.i32(0);
            if console {
                // (the console wave's host waves are 2c and 2c + 1)
                let base = self.s.m.i32(slot);
                let wave = self.s.m.bin(at, Bin::Sub, own, base);
                let one = self.s.m.i32(1);
                let other = self.s.m.bin(at, Bin::Xor, wave, one);
                let other = self.s.m.bin(at, Bin::Add, base, other);
                for k in [own, other] {
                    let ptr = self.s.m.element(at, lds, k);
                    let x = self.s.m.load(at, ptr);
                    all = self.s.m.bin(at, Bin::Or, all, x);
                }
            } else {
                for w in 0..group.div_ceil(32) {
                    let k = self.s.m.i32(slot + w);
                    let ptr = self.s.m.element(at, lds, k);
                    let x = self.s.m.load(at, ptr);
                    all = self.s.m.bin(at, Bin::Or, all, x);
                }
            }
            // the dwords are written again only after every thread read them
            self.group_sync(at);
            let z = self.s.m.i32(0);
            some = self.s.m.cmp(at, pred::NE, all, z);
        }
        let mut gone = self.s.m.bin(at, Bin::Xor, some, t);
        // A wave gone at a branch around this one is gone here, whoever answered there.
        if let Some(around) = around
            && !around.ended
        {
            gone = self.s.m.bin(at, Bin::Or, gone, around.gone);
        }
        let live = self.s.m.bin(at, Bin::Xor, gone, t);
        // The end: it misses no meeting where the host wave answered (its region holds
        // none, and an early-out's region runs to the end of the program), where the group
        // did (every thread of the group ends) or where a console wave did (the threads of
        // the group that have not ended meet without it, as on the console).
        if ends && let Some(Term::Br(next)) = self.s.m.term(at) {
            let end = self.s.m.new_block();
            self.s.m.terminate(end, Term::Ret);
            self.s.m.terminate(at, Term::CondBr(gone, end, next));
            let f = self.s.m.bool(false);
            let r = Gone { gone: f, live: t, leaves, stays, ended: true };
            self.gone.insert(k, r);
            return Ok(Some(r));
        }
        let r = Gone { gone, live, leaves, stays, ended: false };
        self.gone.insert(k, r);
        Ok(Some(r))
    }

    /// Opens a [`Span`] at the current block unless one is open: `live` is "the wave is
    /// not gone".
    fn open_span(&mut self, live: V) {
        if self.span.is_some() {
            return;
        }
        let (then, join) = (self.s.m.new_block(), self.s.m.new_block());
        self.s.m.terminate(self.cur, Term::CondBr(live, then, join));
        self.span = Some(Span { head: self.cur, join, written: Vec::new() });
        self.cur = then;
    }

    /// Ends the open [`Span`], if any: what its loads wrote is, from here on, what they
    /// loaded or what a wave that skipped them holds.
    fn close_span(&mut self) {
        let Some(span) = self.span.take() else { return };
        let tail = self.cur;
        self.s.m.terminate(tail, Term::Br(span.join));
        self.cur = span.join;
        for (v, other) in span.written {
            let inside = match self.vals.get(&v) {
                Some(&Val::I32(x)) | Some(&Val::Bit(x)) => x,
                _ => continue,
            };
            let ty = self.s.m.type_of(inside);
            let phi = self.s.m.phi(span.join, ty);
            self.s.m.set_phi(phi, vec![(inside, tail), (other, span.head)]);
            let val = match self.vals[&v] {
                Val::Bit(_) => Val::Bit(phi),
                _ => Val::I32(phi),
            };
            self.vals.insert(v, val);
            // (a float made of it inside the span is not there on the other way)
            self.floats.remove(&v);
        }
    }

    /// One memory load behind [`Self::gone`], lowered by `lower` inside the open [`Span`].
    fn spanned(
        &mut self,
        inst: &Inst,
        live: V,
        lower: impl FnOnce(&mut Self) -> Result<(), Why>,
    ) -> Result<(), Why> {
        self.open_span(live);
        // What a wave that skips the load holds in each register it writes.
        let mut others = Vec::new();
        for &(reg, new) in &inst.writes {
            let old = match reg {
                Reg::V(_) => inst.read(reg),
                _ => None,
            };
            let span = self.span.as_ref().expect("open");
            let kept = old.and_then(|old| {
                span.written.iter().find(|w| w.0 == old).map(|w| w.1).or(match self.vals.get(&old) {
                    Some(&Val::I32(x)) => Some(x),
                    _ => None,
                })
            });
            others.push((new, reg, kept));
        }
        let meets = self.meets.len();
        let r = lower(self);
        if self.meets.len() != meets {
            return Err("a meeting inside a load that a wave with no lane left skips");
        }
        for (new, reg, kept) in others {
            let other = match (self.vals.get(&new), reg) {
                (Some(Val::Bit(_)), _) => self.s.m.bool(false),
                (Some(Val::I32(_)), _) => kept.unwrap_or_else(|| self.s.m.i32(0)),
                _ => continue,
            };
            if let Some(span) = self.span.as_mut() {
                span.written.push((new, other));
            }
        }
        r
    }

    /// After lowering: the branches left out by a stripped form whose answer the lowering
    /// used and took from the host wave alone, though the region behind them holds a
    /// meeting of the group ([`Self::gone`]). They are lowered again with the group's
    /// answer; a branch whose region the argument of `gone` does not cover stops the form.
    fn settle_left(&mut self) -> Result<(), Stop> {
        if self.left.is_empty() {
            return Ok(());
        }
        let p = self.x.p;
        let offset = |b: usize| p.blocks[b].insts.last().map_or(p.blocks[b].offset, |i| i.machine.offset);
        for site in self.left {
            // No lane wakes in the region that was not in EXEC at the branch (what a
            // whole-wave section does to every lane is not seen outside it), and the
            // region hands on no such lane.
            let woken = self.x.st.revived.iter().any(|&(x, i)| {
                site.region[x]
                    && !self.sections.get(&x).is_some_and(|s| s.iter().any(|(start, sec)| i >= *start && i < sec.end))
            });
            if woken || self.x.st.leaks.contains(&site.block) {
                return Err(unsupported(offset(site.block), "a branch left out whose region wakes lanes it had masked"));
            }
        }
        let mut more: Vec<usize> = Vec::new();
        loop {
            let before = more.len();
            for (k, site) in self.left.iter().enumerate() {
                if !self.gone.contains_key(&k) || self.ask.contains(&site.block) || more.contains(&site.block) {
                    continue;
                }
                // (a branch that will ask the group meets it where it stands)
                let meets = self.meets.iter().chain(&more).any(|&m| site.region[m]);
                if meets {
                    more.push(site.block);
                }
            }
            if more.len() == before {
                break;
            }
        }
        // Lanes left loops on their own behind a branch whose region holds a meeting they
        // might then miss, or reach more than once: again, with the wave.
        let held: Vec<usize> = (0..self.left.len())
            .filter(|&k| self.gone.contains_key(&k) && self.alone(k) && !self.steady(k, &more))
            .map(|k| self.left[k].block)
            .collect();
        if !more.is_empty() || !held.is_empty() {
            return Err(Stop::Ask(more, held, Vec::new()));
        }
        // Branches that ask the group where each console wave may answer for itself: every
        // meeting of the region (its own included) lies on every way through it and in
        // none of its loops, so a console wave gone there, walking the region inert by the
        // ways of its own registers, meets the group as often as one that is not.
        let group = self.s.threads.map_or(0, |t| t.iter().product::<u32>());
        let own: Vec<usize> = (0..self.left.len())
            .filter(|&k| {
                let site = self.left[k].block;
                group > 64
                    && group.is_multiple_of(64)
                    && self.gone.contains_key(&k)
                    && self.ask.contains(&site)
                    && !self.wavewise.contains(&site)
                    && self.steady(k, &[])
            })
            .map(|k| self.left[k].block)
            .collect();
        if own.is_empty() { Ok(()) } else { Err(Stop::Ask(Vec::new(), Vec::new(), own)) }
    }

    /// Whether a lane that was out of EXEC at branch `k` of `left` takes the ways out of
    /// the region's loops on its own ([`Self::exit`]), rather than with its wave when the
    /// wave is gone: where the program has no cross-lane code (no ballot or lane read
    /// could count the lane in by a mask evaluated on the way it took) and every meeting
    /// in the region is passed exactly once whatever the way ([`Self::steady`]).
    fn alone(&self, k: usize) -> bool {
        !self.console_lanes && !self.together.contains(&self.left[k].block)
    }

    /// Whether every meeting in the region of branch `k` of `left` (those the lowering made,
    /// and those the branches of `more` will make where they stand) lies on every way
    /// through the region and in none of its loops.
    fn steady(&self, k: usize, more: &[usize]) -> bool {
        let p = self.x.p;
        let n = p.blocks.len();
        let site = &self.left[k];
        let Exit::Jump(first) = p.blocks[site.block].exit else {
            return false;
        };
        let meets: Vec<usize> = self.meets.iter().chain(more).copied().filter(|&m| site.region[m]).collect();
        meets.iter().all(|&m| {
            // in a loop of the region: the meeting's block reaches itself
            let mut seen = vec![false; n];
            let mut stack = p.blocks[m].exit.successors().to_vec();
            while let Some(x) = stack.pop() {
                if x == m {
                    return false;
                }
                if seen[x] || !site.region[x] {
                    continue;
                }
                seen[x] = true;
                stack.extend(p.blocks[x].exit.successors());
            }
            // missed by some way: the region's end is reached without the block
            let mut seen = vec![false; n];
            let mut stack = vec![first];
            while let Some(x) = stack.pop() {
                if x == m || seen[x] {
                    continue;
                }
                if !site.region[x] || p.blocks[x].exit.successors().is_empty() {
                    return false;
                }
                seen[x] = true;
                stack.extend(p.blocks[x].exit.successors());
            }
            true
        })
    }

    // ---- results ----

    fn set(&mut self, v: Option<Value>, val: Val) {
        if let Some(v) = v {
            self.vals.insert(v, val);
        }
    }

    /// Writes VGPR `reg` (or the SGPR of a lane read), under `guard`.
    fn write(&mut self, inst: &Inst, reg: Reg, x: V, guard: Option<V>) {
        let x = match (Self::sdwa_dst(inst), reg) {
            (Some((sel, unused)), Reg::V(_)) => self.place_bits(inst, reg, x, sel, unused),
            _ => x,
        };
        self.write_placed(inst, reg, x, guard);
    }

    /// [`Self::write`] of a dword already placed (SDWA applied).
    fn write_placed(&mut self, inst: &Inst, reg: Reg, x: V, guard: Option<V>) {
        let Some(new) = inst.write(reg) else { return };
        // (the register's old value is the register's, not what the scalars made)
        let free = std::mem::replace(&mut self.free_on, false);
        if free && matches!(reg, Reg::V(_)) {
            self.free.insert(new, x);
        }
        let x = match (guard, reg) {
            (Some(g), Reg::V(_)) => {
                let old = self.kept(inst, reg, false);
                self.s.m.select(self.cur, g, x, old)
            }
            _ => x,
        };
        self.free_on = free;
        self.vals.insert(new, Val::I32(x));
    }

    /// What the lanes outside a guard keep in VGPR `reg`, as `inst` reads it: its value as
    /// an i32, or as an f32 (`float`); zero where it has no DXIL form (the validator
    /// refuses reads of undef).
    fn kept(&mut self, inst: &Inst, reg: Reg, float: bool) -> V {
        let o = inst.read(reg);
        let read = o.is_some_and(|o| self.read_phis.contains(&o));
        let old = match o.map(|o| if float { self.float_of(o) } else { self.i32_of(o) }) {
            Some(Ok(o)) => o,
            _ if float => self.s.m.f32(0),
            _ => self.s.m.i32(0),
        };
        // What lanes outside the guard keep is zero where it has no DXIL form, so keeping
        // a join does not make it read: an edge that brings it no value gives those lanes
        // zero either way ([`Self::live_edges`]).
        if let Some(o) = o.filter(|_| !read) {
            self.read_phis.remove(&o);
        }
        old
    }

    /// The SDWA destination selection: a byte or word, and what the other
    /// bits get (0 zeros, 1 the sign above the field, 2 the old bits).
    fn sdwa_dst(inst: &Inst) -> Option<(u8, u8)> {
        let Fields::Valu(v) = &inst.fields else {
            return None;
        };
        let s = v.sdwa?;
        (s.dst_sel < 6).then_some((s.dst_sel, s.dst_unused))
    }

    /// The low byte or word of `x` placed at `sel` in VGPR `reg`.
    fn place_bits(&mut self, inst: &Inst, reg: Reg, x: V, sel: u8, unused: u8) -> V {
        let c = self.cur;
        let (width, at) = if sel < 4 {
            (8u32, 8 * u32::from(sel))
        } else {
            (16, 16 * u32::from(sel - 4))
        };
        let left = self.s.m.i32(32 - width);
        let t = self.s.m.bin(c, Bin::Shl, x, left);
        let right = self.s.m.i32(32 - width - at);
        if unused == 1 {
            // Bits below the field shift in as zeros.
            return self.s.m.bin(c, Bin::AShr, t, right);
        }
        let field = self.s.m.bin(c, Bin::LShr, t, right);
        if unused != 2 {
            return field;
        }
        let old = match inst.read(reg).map(|o| self.i32_of(o)) {
            Some(Ok(o)) => o,
            _ => self.s.m.i32(0),
        };
        let keep = self.s.m.i32(!((((1u64 << width) - 1) as u32) << at));
        let old = self.s.m.bin(c, Bin::And, old, keep);
        self.s.m.bin(c, Bin::Or, old, field)
    }

    fn float_scale(&mut self, f: V, omod: u8) -> V {
        if omod == 0 {
            return f;
        }
        let factor = [1.0f32, 2.0, 4.0, 0.5][usize::from(omod)];
        let c = self.s.m.f32(factor.to_bits());
        self.s.m.bin(self.cur, Bin::Mul, f, c)
    }

    fn write_f(&mut self, inst: &Inst, f: V, guard: Option<V>) -> Result<(), Why> {
        let Fields::Valu(v) = &inst.fields else {
            unreachable!()
        };
        let mut f = f;
        // GFX10 ignores OMOD when IEEE is set. Runtime MED3 already scaled
        // its disabled arm.
        if v.omod != 0
            && !(inst.name() == "v_med3_f32"
                && (self.float_mode.ieee == IeeeMode::Fixed(true) || self.ieee.reads.contains(&self.cur_site)))
        {
            f = self.float_scale(f, v.omod);
        }
        if v.clamp {
            f = self.unary(7, f);
        }
        let Some(Operand::Vector { reg, .. }) = v.dst else {
            return Err("a float result outside a VGPR");
        };
        let reg = Reg::V(reg);
        match (guard, Self::sdwa_dst(inst), inst.write(reg)) {
            // The register's new value as a float too, which its float reads take as it is.
            (None, None, Some(new)) => {
                let x = self.as_int(f);
                self.write(inst, reg, x, None);
                self.floats.insert(new, f);
            }
            // Under a guard, the pick between the result and the old value is made on
            // floats, and the next float read takes it without a cast back. The bits are
            // the same as those of a pick between i32s: a bitcast is one-to-one on 32
            // bits and a select moves bits without looking at them. Its i32 form goes
            // when nothing reads it (`opt::DEAD`).
            (Some(g), None, Some(new)) => {
                // (the register's old value is the register's, not what the scalars made)
                let free = std::mem::replace(&mut self.free_on, false);
                if free {
                    let x = self.as_int(f);
                    self.free.insert(new, x);
                }
                let old = self.kept(inst, reg, true);
                let picked = self.s.m.select(self.cur, g, f, old);
                let x = self.as_int(picked);
                self.free_on = free;
                self.vals.insert(new, Val::I32(x));
                self.floats.insert(new, picked);
            }
            _ => {
                let x = self.as_int(f);
                self.write(inst, reg, x, guard);
            }
        }
        Ok(())
    }

    fn write_i(&mut self, inst: &Inst, x: V, guard: Option<V>) -> Result<(), Why> {
        let Fields::Valu(v) = &inst.fields else {
            unreachable!()
        };
        if v.clamp || v.omod != 0 {
            return Err("integer output modifiers");
        }
        match v.dst {
            Some(Operand::Vector { reg, .. }) => self.write(inst, Reg::V(reg), x, guard),
            Some(Operand::Scalar { code, .. }) => self.write(inst, Reg::S(code), x, None),
            _ => return Err("a result without a register"),
        }
        Ok(())
    }

    /// Starts code only the lanes where `guard` holds run (a store under a
    /// lane guard): returns where it started and the join block.
    fn begin_guarded(&mut self, guard: Option<V>) -> Option<(usize, usize)> {
        let g = guard?;
        let (then, join) = (self.s.m.new_block(), self.s.m.new_block());
        self.s.m.terminate(self.cur, Term::CondBr(g, then, join));
        let head = self.cur;
        self.cur = then;
        self.guard_depth += 1;
        Some((head, join))
    }

    /// Ends guarded code; each (value inside, value outside) becomes a phi.
    fn end_guarded(&mut self, at: Option<(usize, usize)>, values: &[(V, V)]) -> Vec<V> {
        let Some((head, join)) = at else {
            return values.iter().map(|v| v.0).collect();
        };
        self.guard_depth -= 1;
        let then = self.cur;
        self.s.m.terminate(then, Term::Br(join));
        self.cur = join;
        values
            .iter()
            .map(|&(inside, outside)| {
                let ty = self.s.m.type_of(inside);
                let phi = self.s.m.phi(join, ty);
                self.s.m.set_phi(phi, vec![(inside, then), (outside, head)]);
                phi
            })
            .collect()
    }

    /// Code that depends on the lane layout: wave operations, and in compute
    /// the console's wave size (lanes are thread ids in group order there).
    /// Pixel lanes match only within a quad.
    fn cross_lane(&mut self, quad: bool) -> Result<(), Why> {
        if self.s.mesh.is_some() {
            // shortcut: no wave size for mesh shaders in SM 6.6, so host
            // lanes cannot follow the console's; emulate through group-shared
            // memory if mesh programs turn out to need these.
            return Err("a cross-lane operation in a mesh shader");
        }
        if self.s.threads.is_none() && !(quad && self.s.pixel) {
            return Err("a cross-lane operation outside compute");
        }
        debug_assert!(self.s.threads.is_none() || self.console_lanes);
        self.s.flags |= flags::WAVE_OPS;
        Ok(())
    }

    /// Component `c` of the thread id in the group. With console lanes, the
    /// thread is relabelled so that its host lane is its console lane: the
    /// flat id is the wave's first lane's, rounded down to the wave size,
    /// plus the lane index. (A bijection while each host wave holds a
    /// wave-aligned run of flat ids, as the console's waves do.)
    fn thread_id(&mut self, c: u8) -> Val {
        if !self.console_lanes && !self.s.flat_group() {
            return self.compute_id("threadIdInGroup.i32", 95, c);
        }
        let [x, y, _] = self.s.threads.expect("compute");
        let e = self.s.entry;
        let i32t = self.s.t.i32;
        if !self.console_lanes {
            // The group is declared as one row (`Shader::host_threads`): the
            // thread's place in the console's group is its flat index's.
            let f = self.s.op(e, "flattenedThreadIdInGroup.i32", Attr::ReadNone, i32t, 96, &[]);
            let (xk, yk, xy) = (self.s.m.i32(x), self.s.m.i32(y), self.s.m.i32(x * y));
            return Val::I32(match c {
                0 => self.s.m.bin(e, Bin::URem, f, xk),
                1 => {
                    let t = self.s.m.bin(e, Bin::UDiv, f, xk);
                    self.s.m.bin(e, Bin::URem, t, yk)
                }
                _ => self.s.m.bin(e, Bin::UDiv, f, xy),
            });
        }
        if self.halves.is_some() {
            let f = self.console_thread();
            self.s.flags |= flags::WAVE_OPS;
            let (xk, yk, xy) = (self.s.m.i32(x), self.s.m.i32(y), self.s.m.i32(x * y));
            return Val::I32(match c {
                0 => self.s.m.bin(e, Bin::URem, f, xk),
                1 => {
                    let t = self.s.m.bin(e, Bin::UDiv, f, xk);
                    self.s.m.bin(e, Bin::URem, t, yk)
                }
                _ => self.s.m.bin(e, Bin::UDiv, f, xy),
            });
        }
        let flat = self.s.op(
            e,
            "flattenedThreadIdInGroup.i32",
            Attr::ReadNone,
            i32t,
            96,
            &[],
        );
        let first = self.s.op(
            e,
            "waveReadLaneFirst.i32",
            Attr::NoUnwind,
            i32t,
            118,
            &[flat],
        );
        let wave = self.s.wave_size.expect("set with console lanes");
        let mask = self.s.m.i32(!(wave - 1));
        let base = self.s.m.bin(e, Bin::And, first, mask);
        let lane = self.lane_index();
        let f = self.s.m.bin(e, Bin::Add, base, lane);
        self.s.flags |= flags::WAVE_OPS;
        let (xk, yk, xy) = (self.s.m.i32(x), self.s.m.i32(y), self.s.m.i32(x * y));
        Val::I32(match c {
            0 => self.s.m.bin(e, Bin::URem, f, xk),
            1 => {
                let t = self.s.m.bin(e, Bin::UDiv, f, xk);
                self.s.m.bin(e, Bin::URem, t, yk)
            }
            _ => self.s.m.bin(e, Bin::UDiv, f, xy),
        })
    }

    /// Validates and clamps declared mesh shader limits (topology, threads,
    /// 32 KiB D3D12 mesh output cap), updating `self.s.mesh` if clamped.
    fn mesh_validate_and_clamp(
        &mut self,
        mut mesh: super::shader::Mesh,
    ) -> Result<super::shader::Mesh, Why> {
        let threads = self.s.threads.expect("mesh")[0];
        if mesh.topology != 2 {
            return Err("a mesh shader not drawing triangles");
        }
        if threads > 128 || mesh.max_vertices > 256 || mesh.max_primitives > 256 {
            return Err("a mesh shader beyond the host's limits");
        }
        // D3D12 caps the outputs of the declared maxima at 32 KiB. Lane n
        // writes only vertex n and primitive n, so maxima past the lanes are
        // never reached: they come down to the lane count when the outputs
        // do not fit.
        use super::container::{MESH_OUTPUT_LIMIT, mesh_output_bytes};
        let (outputs, prims) = (&self.s.outputs, &self.s.prims);
        let fits = |m: super::shader::Mesh| {
            mesh_output_bytes(outputs, prims, m.max_vertices, m.max_primitives) <= MESH_OUTPUT_LIMIT
        };
        if !fits(mesh) {
            mesh.max_vertices = mesh.max_vertices.min(threads);
            mesh.max_primitives = mesh.max_primitives.min(threads);
            // shortcut: outputs past the cap even at the lane count are
            // still emitted with the lower maxima (drivers take them);
            // refuse them here if one hangs.
            self.s.mesh = Some(mesh);
        }
        Ok(mesh)
    }

    /// Mesh fallback prologue: used when a mesh shader does not pass all M1
    /// structural verification checks for deferred dynamic `setMeshOutputCounts`.
    fn mesh_prologue(&mut self, mesh: super::shader::Mesh) {
        let threads = self.s.threads.expect("mesh")[0];
        let e = self.s.entry;
        let void = self.s.t.void;
        let (v, p) = (
            self.s.m.i32(mesh.max_vertices),
            self.s.m.i32(mesh.max_primitives),
        );
        self.s
            .op(e, "setMeshOutputCounts", Attr::NoUnwind, void, 168, &[v, p]);
        let flat = self.mesh_thread();
        let z = self.s.m.i32(0);
        // Every primitive of the declared count starts culled, also those
        // past the lanes (a count of 256 with 128 lanes): lane n culls
        // primitives n, n + lanes, ... The host draws all it was promised,
        // and one never written has whatever indices its memory held: long
        // triangles over the whole target, each pixel of them shaded.
        let passes = mesh.max_primitives.div_ceil(threads.max(1));
        for pass in 0..passes {
            let index = if pass == 0 {
                flat
            } else {
                let past = self.s.m.i32(pass * threads);
                self.s.m.bin(self.cur, Bin::Add, flat, past)
            };
            let guard = ((pass + 1) * threads > mesh.max_primitives)
                .then(|| self.s.m.cmp(self.cur, pred::IULT, index, p));
            let at = self.begin_guarded(guard);
            self.s.op(
                self.cur,
                "emitIndices",
                Attr::NoUnwind,
                void,
                169,
                &[index, z, z, z],
            );
            self.end_guarded(at, &[]);
        }
    }

    fn eval_mesh_expr(
        &mut self,
        cone: &MeshCone,
        id: usize,
        e_vals: &mut [Option<V>],
        b_vals: &mut [Option<V>],
    ) -> Result<V, Why> {
        if let Some(v) = e_vals[id] {
            return Ok(v);
        }
        let c = self.cur;
        let v = match cone.exprs[id] {
            MeshExprNode::Const(k) => self.s.m.i32(k),
            MeshExprNode::Leaf(val) => self.i32_of(val)?,
            MeshExprNode::Packed { inner, shift } => {
                let raw = self.eval_mesh_expr(cone, inner, e_vals, b_vals)?;
                let shifted = if shift == 0 {
                    raw
                } else {
                    let s = self.s.m.i32(shift);
                    self.s.m.bin(c, Bin::LShr, raw, s)
                };
                let mask = self.s.m.i32(0x7FF);
                self.s.m.bin(c, Bin::And, shifted, mask)
            }
            MeshExprNode::Bin(op, a, b) => {
                let va = self.eval_mesh_expr(cone, a, e_vals, b_vals)?;
                let vb = self.eval_mesh_expr(cone, b, e_vals, b_vals)?;
                self.s.m.bin(c, op, va, vb)
            }
            MeshExprNode::Shift(op, a, b) => {
                let va = self.eval_mesh_expr(cone, a, e_vals, b_vals)?;
                let vb = self.eval_mesh_expr(cone, b, e_vals, b_vals)?;
                let k31 = self.s.m.i32(31);
                let sh = self.s.m.bin(c, Bin::And, vb, k31);
                self.s.m.bin(c, op, va, sh)
            }
            MeshExprNode::MinU32(a, b) => {
                let va = self.eval_mesh_expr(cone, a, e_vals, b_vals)?;
                let vb = self.eval_mesh_expr(cone, b, e_vals, b_vals)?;
                let lt = self.s.m.cmp(c, pred::IULT, va, vb);
                self.s.m.select(c, lt, va, vb)
            }
            MeshExprNode::MaxU32(a, b) => {
                let va = self.eval_mesh_expr(cone, a, e_vals, b_vals)?;
                let vb = self.eval_mesh_expr(cone, b, e_vals, b_vals)?;
                let gt = self.s.m.cmp(c, pred::IUGT, va, vb);
                self.s.m.select(c, gt, va, vb)
            }
            MeshExprNode::SBfeU32(a, b) => {
                let va = self.eval_mesh_expr(cone, a, e_vals, b_vals)?;
                let vb = self.eval_mesh_expr(cone, b, e_vals, b_vals)?;
                let (k16, k127) = (self.s.m.i32(16), self.s.m.i32(0x7F));
                let w = self.s.m.bin(c, Bin::LShr, vb, k16);
                let w = self.s.m.bin(c, Bin::And, w, k127);
                self.bfe(va, vb, w, false)
            }
            MeshExprNode::Select(cond, a, b) => {
                let vc = self.eval_mesh_bool(cone, cond, e_vals, b_vals)?;
                let va = self.eval_mesh_expr(cone, a, e_vals, b_vals)?;
                let vb = self.eval_mesh_expr(cone, b, e_vals, b_vals)?;
                self.s.m.select(c, vc, va, vb)
            }
            MeshExprNode::ReadFirstLane(inner) => {
                let vi = self.eval_mesh_expr(cone, inner, e_vals, b_vals)?;
                self.s.flags |= flags::WAVE_OPS;
                self.s
                    .op(c, "waveReadLaneFirst.i32", Attr::NoUnwind, self.s.t.i32, 118, &[vi])
            }
        };
        e_vals[id] = Some(v);
        Ok(v)
    }

    fn eval_mesh_bool(
        &mut self,
        cone: &MeshCone,
        id: usize,
        e_vals: &mut [Option<V>],
        b_vals: &mut [Option<V>],
    ) -> Result<V, Why> {
        if let Some(v) = b_vals[id] {
            return Ok(v);
        }
        let c = self.cur;
        let v = match cone.bools[id] {
            MeshBoolNode::Const(k) => self.s.m.bool(k),
            MeshBoolNode::AtomLeaf(atom) => self.atom(atom, c)?,
            MeshBoolNode::BoolLeaf(b) => self.boolean(b, c)?,
            MeshBoolNode::Cmp(p, a, b) => {
                let va = self.eval_mesh_expr(cone, a, e_vals, b_vals)?;
                let vb = self.eval_mesh_expr(cone, b, e_vals, b_vals)?;
                self.s.m.cmp(c, p, va, vb)
            }
            MeshBoolNode::Ite(cond, lo, hi) => {
                let a = self.eval_mesh_bool(cone, cond, e_vals, b_vals)?;
                match (cone.bools[lo], cone.bools[hi]) {
                    (MeshBoolNode::Const(false), MeshBoolNode::Const(true)) => a,
                    (MeshBoolNode::Const(true), MeshBoolNode::Const(false)) => {
                        let t = self.s.m.bool(true);
                        self.s.m.bin(c, Bin::Xor, a, t)
                    }
                    (MeshBoolNode::Const(false), _) => {
                        let h = self.eval_mesh_bool(cone, hi, e_vals, b_vals)?;
                        self.s.m.bin(c, Bin::And, a, h)
                    }
                    (_, MeshBoolNode::Const(true)) => {
                        let l = self.eval_mesh_bool(cone, lo, e_vals, b_vals)?;
                        self.s.m.bin(c, Bin::Or, a, l)
                    }
                    (_, MeshBoolNode::Const(false)) => {
                        let l = self.eval_mesh_bool(cone, lo, e_vals, b_vals)?;
                        let t = self.s.m.bool(true);
                        let na = self.s.m.bin(c, Bin::Xor, a, t);
                        self.s.m.bin(c, Bin::And, na, l)
                    }
                    (MeshBoolNode::Const(true), _) => {
                        let h = self.eval_mesh_bool(cone, hi, e_vals, b_vals)?;
                        let t = self.s.m.bool(true);
                        let na = self.s.m.bin(c, Bin::Xor, a, t);
                        self.s.m.bin(c, Bin::Or, na, h)
                    }
                    _ => {
                        let l = self.eval_mesh_bool(cone, lo, e_vals, b_vals)?;
                        let h = self.eval_mesh_bool(cone, hi, e_vals, b_vals)?;
                        self.s.m.select(c, a, h, l)
                    }
                }
            }
        };
        b_vals[id] = Some(v);
        Ok(v)
    }

    /// M1 + P4-1: emits hoisted deferred dynamic `setMeshOutputCounts(out_v, out_p)`
    /// from the verified pure count cone at the earliest legal `all_lanes` site,
    /// broadcasting thread 0's counts through 8 bytes of LDS if needed, optionally
    /// early-returning empty meshlets (`if (out_v == 0) return;`) when no external
    /// side effects exist, followed by guarded Phase-A `emitIndices` initialization
    /// (`index < out_p`) unless Phase-B coverage was statically proven.
    fn emit_mesh_alloc(&mut self, plan: &MeshAllocPlan) -> Result<(), Why> {
        let mesh = self.s.mesh.expect("mesh");
        let threads = self.s.threads.expect("mesh")[0];
        let mut e_vals = vec![None; plan.cone.exprs.len()];
        let mut b_vals = vec![None; plan.cone.bools.len()];
        let actual_v = self.eval_mesh_expr(&plan.cone, plan.cone.verts, &mut e_vals, &mut b_vals)?;
        let actual_p = self.eval_mesh_expr(&plan.cone, plan.cone.prims, &mut e_vals, &mut b_vals)?;
        let c = self.cur;
        let i32t = self.s.t.i32;
        let void = self.s.t.void;
        let zero = self.s.m.i32(0);
        let max_v = self.s.m.i32(mesh.max_vertices);
        let max_p = self.s.m.i32(mesh.max_primitives);
        // Normalize empty / OOB meshlets so `(0, p > 0)` / `(v > 0, 0)` is never emitted.
        let v_zero = self.s.m.cmp(c, pred::EQ, actual_v, zero);
        let p_zero = self.s.m.cmp(c, pred::EQ, actual_p, zero);
        let mut empty = self.s.m.bin(c, Bin::Or, v_zero, p_zero);
        if let Some(oob_id) = plan.cone.oob {
            let oob_v = self.eval_mesh_bool(&plan.cone, oob_id, &mut e_vals, &mut b_vals)?;
            empty = self.s.m.bin(c, Bin::Or, empty, oob_v);
        }
        let clamped_v = self
            .s
            .op(c, "binary.i32", Attr::ReadNone, i32t, 40, &[actual_v, max_v]);
        let clamped_p = self
            .s
            .op(c, "binary.i32", Attr::ReadNone, i32t, 40, &[actual_p, max_p]);
        let out_v = self.s.m.select(c, empty, zero, clamped_v);
        let out_p = self.s.m.select(c, empty, zero, clamped_p);
        let (out_v, out_p) = if let Some(slot) = plan.lds_slot {
            let flat = self.mesh_thread();
            let is0 = self.s.m.cmp(self.cur, pred::EQ, flat, zero);
            let lds = self.s.lds();
            let k0 = self.s.m.i32(slot);
            let k1 = self.s.m.i32(slot + 1);
            let at = self.begin_guarded(Some(is0));
            let p0 = self.s.m.element(self.cur, lds, k0);
            self.s.m.store(self.cur, p0, out_v);
            let p1 = self.s.m.element(self.cur, lds, k1);
            self.s.m.store(self.cur, p1, out_p);
            self.end_guarded(at, &[]);
            let c2 = self.cur;
            self.group_sync(c2);
            let p0 = self.s.m.element(c2, lds, k0);
            let lv = self.s.m.load(c2, p0);
            let p1 = self.s.m.element(c2, lds, k1);
            let lp = self.s.m.load(c2, p1);
            (lv, lp)
        } else {
            (out_v, out_p)
        };
        let c_emit = self.cur;
        self.s
            .op(c_emit, "setMeshOutputCounts", Attr::NoUnwind, void, 168, &[out_v, out_p]);
        self.mesh_counts = Some((out_v, out_p));
        if plan.early_return_empty {
            // `out_v` is threadgroup-uniform (either uniform across group or broadcast
            // post-barrier via `lds_slot`), so all threads take `ret void` together.
            let is_empty = self.s.m.cmp(c_emit, pred::EQ, out_v, zero);
            let empty_ret = self.s.m.new_block();
            let cont = self.s.m.new_block();
            self.s.m.terminate(c_emit, Term::CondBr(is_empty, empty_ret, cont));
            self.s.m.terminate(empty_ret, Term::Ret);
            self.cur = cont;
        }
        if !plan.skip_prim_init {
            // Phase A (100% safe against conditional / wave-skipped `exp prim`):
            // initialize only the dynamically allocated primitives `0..out_p`.
            let flat = self.mesh_thread();
            let passes = mesh.max_primitives.div_ceil(threads.max(1));
            for pass in 0..passes {
                let index = if pass == 0 {
                    flat
                } else {
                    let past = self.s.m.i32(pass * threads);
                    self.s.m.bin(self.cur, Bin::Add, flat, past)
                };
                let in_bounds = self.s.m.cmp(self.cur, pred::IULT, index, out_p);
                let at = self.begin_guarded(Some(in_bounds));
                self.s.op(
                    self.cur,
                    "emitIndices",
                    Attr::NoUnwind,
                    void,
                    169,
                    &[index, zero, zero, zero],
                );
                self.end_guarded(at, &[]);
            }
        }
        Ok(())
    }

    /// Mesh: the thread's index in the group, which is its vertex and
    /// primitive index.
    fn mesh_thread(&mut self) -> V {
        if let Some(f) = self.flat {
            return f;
        }
        let e = self.s.entry;
        let f = self.s.op(
            e,
            "flattenedThreadIdInGroup.i32",
            Attr::ReadNone,
            self.s.t.i32,
            96,
            &[],
        );
        self.flat = Some(f);
        f
    }

    /// The console wave size.
    fn wave(&self) -> u32 {
        if self.x.native.wave64 { 64 } else { 32 }
    }

    fn lane_index(&mut self) -> V {
        if self.s.mesh.is_some() {
            // The console's lane: mesh code reads no other lanes, so host
            // waves need not match the console's.
            let f = self.mesh_thread();
            let m = self.s.m.i32(self.wave() - 1);
            return self.s.m.bin(self.s.entry, Bin::And, f, m);
        }
        self.s.op(
            self.cur,
            "waveGetLaneIndex",
            Attr::ReadOnly,
            self.s.t.i32,
            111,
            &[],
        )
    }

    /// `x` of lane `src` (in this lane's quad) through quad reads, whose
    /// lane must be a constant.
    fn quad_pick(&mut self, x: V, src: V) -> V {
        self.s.flags |= flags::WAVE_OPS;
        let c = self.cur;
        let three = self.s.m.i32(3);
        let q = self.s.m.bin(c, Bin::And, src, three);
        let mut r = x;
        for n in 0..4 {
            let kn = self.s.m.i32(n);
            let read = self.s.op(
                c,
                "quadReadLaneAt.i32",
                Attr::NoUnwind,
                self.s.t.i32,
                122,
                &[x, kn],
            );
            let is = self.s.m.cmp(c, pred::EQ, q, kn);
            r = self.s.m.select(c, is, read, r);
        }
        r
    }

    /// A pixel program's read of `x` across its quad: the lane at quad position `p` takes `x`
    /// of quad position `pick[p]`, the same pattern in every quad. On the console a cross-lane
    /// read takes its source lane's value whether or not that lane is a helper lane; the
    /// host's quad operations read helper lanes as any other, where a wave read of a helper
    /// lane (`WaveReadLaneAt`) has no defined value. A pattern that is one lane for the
    /// whole quad is a quad read of that lane; one that is a fixed exchange (across x,
    /// across y, the diagonal) is that quad operation; any other takes, by this lane's
    /// position, its own value or that of one such exchange.
    fn quad_read(&mut self, x: V, pick: [u32; 4]) -> V {
        self.s.flags |= flags::WAVE_OPS;
        let c = self.cur;
        let i32t = self.s.t.i32;
        if pick.iter().all(|&q| q == pick[0]) {
            let k = self.s.m.i32(pick[0]);
            return self.s.op(c, "quadReadLaneAt.i32", Attr::NoUnwind, i32t, 122, &[x, k]);
        }
        // the exchange each position reads through: 0 its own lane, 1 across x, 2 across y,
        // 3 the diagonal
        let by: [u32; 4] = std::array::from_fn(|p| pick[p] ^ p as u32);
        let mut across = [None; 4];
        across[0] = Some(x);
        for &d in &by {
            if across[d as usize].is_none() {
                let op = self.s.m.i8(d as u8 - 1);
                across[d as usize] = Some(self.s.op(c, "quadOp.i32", Attr::NoUnwind, i32t, 123, &[x, op]));
            }
        }
        let read = |d: u32| across[d as usize].expect("made above");
        if by.iter().all(|&d| d == by[0]) {
            return read(by[0]);
        }
        let pos = self.quad_position();
        let mut r = read(by[0]);
        for p in 1..4u32 {
            if by[p as usize] != by[0] {
                let kp = self.s.m.i32(p);
                let is = self.s.m.cmp(c, pred::EQ, pos, kp);
                r = self.s.m.select(c, is, read(by[p as usize]), r);
            }
        }
        r
    }

    /// `x`, the value of the VGPR value `v`, in lanes 0, 1 and 2 of this lane's quad (lanes
    /// 4k..4k+3: a program with such samples keeps the console's lanes, [`implicit_derivatives`]),
    /// for a compute program's sample with derivatives.
    ///
    /// The console's sampler takes them from the registers of the quad's lanes, those outside
    /// EXEC there included, which hold what they last wrote; a host lane that is not at the
    /// read has no value to give. So the lanes are read where every lane of the host wave is:
    /// here if every lane runs this block, else where `v` was made if every lane runs that
    /// block (a lane outside EXEC here holds `v` from there, as on the console, unless what it
    /// ran since wrote that register).
    /// shortcut: where neither holds they are read here, a lane that is not here as the host
    /// gives it.
    fn quad_lanes(&mut self, v: Value, x: V) -> [V; 3] {
        self.s.flags |= flags::WAVE_OPS;
        let every = self.quad_every.get_or_insert_with(|| all_lane_blocks(self.x.st)).clone();
        let runs = |b: usize| every.as_ref().is_some_and(|e| e.get(b).copied().unwrap_or(false));
        let mut at = if runs(self.cur_ir) {
            self.cur
        } else {
            match self.def_block.get(&v) {
                // (a program input: there on entry)
                None => self.s.entry,
                Some(&d) if runs(d) => self.tail[d].unwrap_or(self.cur),
                Some(_) => self.cur,
            }
        };
        let i32t = self.s.t.i32;
        // read earlier: the value as made there (`x` may be made here of it)
        let x = if at == self.cur {
            x
        } else {
            match self.vals.get(&v) {
                Some(&Val::I32(y)) => y,
                Some(&Val::Bit(b)) => self.s.m.cast(at, Cast::ZExt, b, i32t),
                _ => {
                    at = self.cur;
                    x
                }
            }
        };
        let lane = self.s.op(at, "waveGetLaneIndex", Attr::ReadOnly, i32t, 111, &[]);
        let not3 = self.s.m.i32(!3);
        let first = self.s.m.bin(at, Bin::And, lane, not3);
        let mut r = [x; 3];
        for (k, slot) in r.iter_mut().enumerate() {
            let src = if k == 0 {
                first
            } else {
                let kk = self.s.m.i32(k as u32);
                self.s.m.bin(at, Bin::Or, first, kk)
            };
            *slot = self.s.op(at, "waveReadLaneAt.i32", Attr::NoUnwind, i32t, 117, &[x, src]);
        }
        r
    }

    /// This pixel lane's position in its quad (0 top left, 1 top right, 2 bottom left, 3
    /// bottom right): the quad lane whose lane index is this lane's, asked at the program's
    /// entry, where every lane of the quad is.
    fn quad_position(&mut self) -> V {
        if let Some(p) = self.quad_pos {
            return p;
        }
        let e = self.s.entry;
        let i32t = self.s.t.i32;
        let lane = self.s.op(e, "waveGetLaneIndex", Attr::ReadOnly, i32t, 111, &[]);
        let mut pos = self.s.m.i32(0);
        for n in 1..4 {
            let kn = self.s.m.i32(n);
            let theirs = self.s.op(e, "quadReadLaneAt.i32", Attr::NoUnwind, i32t, 122, &[lane, kn]);
            let is = self.s.m.cmp(e, pred::EQ, theirs, lane);
            pos = self.s.m.select(e, is, kn, pos);
        }
        self.quad_pos = Some(pos);
        pos
    }

    /// [`Atom::QuadLive`] of the live mask `v`: whether some lane of this lane's quad is
    /// live, the lane's condition for going on past the kill that wrote `v`.
    ///
    /// Taken at the kill's branch, in the block that writes `v`, where the lanes of a quad
    /// are there together ([`quad_blocks`]): this lane's live bit, asked of the four lanes
    /// of the quad. A host helper lane counts as not live (the console's live mask starts
    /// as EXEC before whole-quad mode, without its helpers). The lanes of a quad with a
    /// live lane go on, as in the console's whole-quad mode; those of the other quads leave
    /// there, as they are out of the console's EXEC from there on.
    ///
    /// Everywhere else it is true: a lane past the kill's branch has gone on there, so it
    /// holds, and other lanes do not ask (it stands in what the lanes past it know). Where
    /// a quad's lanes may be apart at the kill (in a per-lane branch), a lane cannot ask
    /// the others: there every lane goes on, the killed ones until the export, which
    /// discards them (approximate: the lanes of a quad without a live lane run on where the
    /// console's are out of EXEC).
    fn quad_live(&mut self, v: Value) -> Result<V, Why> {
        if let Some(&q) = self.quad_live.get(&v) {
            return Ok(q);
        }
        let t = self.s.m.bool(true);
        let at = self.def_block.get(&v).copied();
        if !self.s.pixel || at != Some(self.cur_ir) {
            return Ok(t);
        }
        let whole = self.quad_whole.get_or_insert_with(|| quad_blocks(self.x.st));
        let live = self.x.st.masks.get(&v).copied();
        let (true, Some(live)) = (whole.as_ref().is_some_and(|w| w[self.cur_ir]), live) else {
            if self.quad_live_on.insert(v) {
                LIVE_QUADS.with(|n| n.set([n.get()[0], n.get()[1] + 1]));
            }
            return Ok(t);
        };
        let c = self.cur;
        let own = self.boolean(live, c)?;
        self.s.flags |= flags::WAVE_OPS;
        let helper = self.s.op(c, "isHelperLane.i1", Attr::ReadOnly, self.s.t.i1, 221, &[]);
        let not_helper = self.s.m.bin(c, Bin::Xor, helper, t);
        let own = self.s.m.bin(c, Bin::And, own, not_helper);
        let own = self.s.m.cast(c, Cast::ZExt, own, self.s.t.i32);
        let op_x = self.s.m.i8(0);
        let rx = self.s.op(c, "quadOp.i32", Attr::NoUnwind, self.s.t.i32, 123, &[own, op_x]);
        let xy = self.s.m.bin(c, Bin::Or, own, rx);
        let op_y = self.s.m.i8(1);
        let ry = self.s.op(c, "quadOp.i32", Attr::NoUnwind, self.s.t.i32, 123, &[xy, op_y]);
        let any = self.s.m.bin(c, Bin::Or, xy, ry);
        let z = self.s.m.i32(0);
        let q = self.s.m.cmp(c, pred::NE, any, z);
        LIVE_QUADS.with(|n| n.set([n.get()[0] + 1, n.get()[1]]));
        self.quad_live.insert(v, q);
        Ok(q)
    }

    /// [from larp/main 9d5ce7a8] `v_readfirstlane_b32`'s result `first` of `own` in a pixel
    /// shader: a helper lane takes its own value instead.
    ///
    /// On the console, whole-quad mode puts helper lanes in EXEC, so a waterfall loop (read the
    /// first lane's value, run the lanes with that value, take them out of EXEC) serves helper
    /// lanes too. On the host, wave operations leave helper lanes out: once only helper lanes
    /// are left in such a loop, `WaveReadLaneFirst` reads no lane, no lane matches, and the loop
    /// runs to [`LOOP_LIMIT`] in every such lane: draws of 0.3 to 1.3 s each, then DEVICE_HUNG.
    /// With its own value a helper lane matches in the first pass and leaves; what a helper lane
    /// computes only feeds derivatives, and its stores are dropped.
    fn helper_reads_own(&mut self, own: V, first: V) -> V {
        if !self.s.pixel {
            return first;
        }
        let c = self.cur;
        let helper = self.s.op(c, "isHelperLane.i1", Attr::ReadOnly, self.s.t.i1, 221, &[]);
        self.s.m.select(c, helper, own, first)
    }

    /// `x` in the first lane of this host wave where `guard` holds, whether it has such a
    /// lane, and (when `guard` is `Some`) the low 32-bit ballot dword of `guard` in this
    /// host wave: the console reads the first lane of EXEC, and a lane that got here with
    /// EXEC clear (a guard, not a branch) is not one. With none, `x` of the wave's first
    /// lane here.
    fn first_lane(&mut self, x: V, guard: Option<V>) -> (V, V, Option<V>) {
        let c = self.cur;
        let i32t = self.s.t.i32;
        self.s.flags |= flags::WAVE_OPS;
        let first = self.s.op(c, "waveReadLaneFirst.i32", Attr::NoUnwind, i32t, 118, &[x]);
        let Some(g) = guard else {
            return (first, self.s.m.bool(true), None);
        };
        let four = self.s.m.named_struct("dx.types.fouri32", vec![i32t; 4]);
        let r = self.s.op(c, "waveActiveBallot", Attr::NoUnwind, four, 116, &[g]);
        let (lo, hi) = (self.s.m.extract(c, r, 0), self.s.m.extract(c, r, 1));
        let (z, k32) = (self.s.m.i32(0), self.s.m.i32(32));
        // FirstbitLo (dx.op 32): the lowest set bit
        let flo = self.s.op(c, "unaryBits.i32", Attr::ReadNone, i32t, 32, &[lo]);
        let fhi = self.s.op(c, "unaryBits.i32", Attr::ReadNone, i32t, 32, &[hi]);
        let fhi = self.s.m.bin(c, Bin::Add, fhi, k32);
        let in_lo = self.s.m.cmp(c, pred::NE, lo, z);
        let in_hi = self.s.m.cmp(c, pred::NE, hi, z);
        let any = self.s.m.bin(c, Bin::Or, in_lo, in_hi);
        let lane = self.s.m.select(c, in_lo, flo, fhi);
        // no lane in EXEC: read this lane (one that is here); the read is not used
        // (lane pairs: lane 0, which is here as every lane is, so that the lane read is one
        // value for the wave)
        let me = if LANE_PAIRS.get() { z } else { self.s.op(c, "waveGetLaneIndex", Attr::ReadOnly, i32t, 111, &[]) };
        let lane = self.s.m.select(c, any, lane, me);
        let at = self.read_lane(x, lane);
        (self.s.m.select(c, any, at, first), any, Some(lo))
    }

    /// `first_lane` for a 32-lane host wave when this half's 32-bit ballot dword is
    /// already cached in `self.wave64_ballots` (skips emitting another `waveActiveBallot`).
    fn first_lane_from_half_ballot(&mut self, x: V, half_ballot: V) -> V {
        let c = self.cur;
        let i32t = self.s.t.i32;
        self.s.flags |= flags::WAVE_OPS;
        let first = self.s.op(c, "waveReadLaneFirst.i32", Attr::NoUnwind, i32t, 118, &[x]);
        let z = self.s.m.i32(0);
        let flo = self.s.op(c, "unaryBits.i32", Attr::ReadNone, i32t, 32, &[half_ballot]);
        let any = self.s.m.cmp(c, pred::NE, half_ballot, z);
        let me = if LANE_PAIRS.get() {
            z
        } else {
            self.s.op(c, "waveGetLaneIndex", Attr::ReadOnly, i32t, 111, &[])
        };
        let lane = self.s.m.select(c, any, flo, me);
        let at = self.read_lane(x, lane);
        self.s.m.select(c, any, at, first)
    }

    fn read_lane(&mut self, x: V, lane: V) -> V {
        self.s.op(
            self.cur,
            "waveReadLaneAt.i32",
            Attr::NoUnwind,
            self.s.t.i32,
            117,
            &[x, lane],
        )
    }

    /// `by_hash::BATCHED_LANE_READS`: the lane read `inst` (`x` of console lane `lane`) of a console
    /// wave run as two host waves, in a block every lane runs. As one read alone: the lane
    /// that holds the value stores it to LDS, the group meets, every lane loads it, and the
    /// group meets again before the dword is written anew. The reads that follow it in the
    /// block, of the same lane and of values that already stand (SSA: the same then as where
    /// the read is), are fetched with it, each through a dword of its own, between the same
    /// two barriers; they take their value from here when their turn comes.
    fn lane_reads(&mut self, inst: &Inst, x: V, lane: V) -> V {
        let b = self.cur_ir;
        if let Some(&r) = self.lane_batch.get(&(b, inst.machine.offset)) {
            return r;
        }
        let (first, per) = self.batch_slots.expect("checked by the caller");
        let insts = &self.x.p.blocks[b].insts;
        let at = insts.iter().position(|q| std::ptr::eq(q, inst)).unwrap_or(insts.len());
        let mut batch: Vec<(usize, V)> = vec![(inst.machine.offset, x)];
        let src0 = self.src0.take();
        for (j, q) in insts.iter().enumerate().skip(at + 1) {
            if batch.len() as u32 == per {
                break;
            }
            let in_section = self.sections.get(&b).is_some_and(|m| m.iter().any(|(&s, sec)| j >= s && j <= sec.end));
            if q.name() != "v_readlane_b32" || in_section {
                continue;
            }
            // (a value written between here and the read does not stand yet)
            if let (Ok(xq), Ok(lq)) = (self.src(q, 0), self.src(q, 1))
                && lq == lane
            {
                batch.push((q.machine.offset, xq));
            }
        }
        self.src0 = src0;
        // this console wave's dwords
        let e = self.s.entry;
        let thread = self.console_thread();
        let six = self.s.m.i32(6);
        let wave = self.s.m.bin(e, Bin::LShr, thread, six);
        let n = self.s.m.i32(per);
        let skip = self.s.m.bin(e, Bin::Mul, wave, n);
        let k0 = self.s.m.i32(first);
        let base = self.s.m.bin(e, Bin::Add, k0, skip);
        let cl = self.console_lane();
        let is = self.s.m.cmp(self.cur, pred::EQ, cl, lane);
        let lds = self.s.lds();
        let guarded = self.begin_guarded(Some(is));
        for (k, &(_, v)) in batch.iter().enumerate() {
            let kk = self.s.m.i32(k as u32);
            let index = self.s.m.bin(self.cur, Bin::Add, base, kk);
            let ptr = self.s.m.element(self.cur, lds, index);
            self.s.m.store(self.cur, ptr, v);
        }
        self.end_guarded(guarded, &[]);
        let c = self.cur;
        self.group_sync(c);
        let mut mine = x;
        for (k, &(offset, _)) in batch.iter().enumerate() {
            let kk = self.s.m.i32(k as u32);
            let index = self.s.m.bin(c, Bin::Add, base, kk);
            let ptr = self.s.m.element(c, lds, index);
            let r = self.s.m.load(c, ptr);
            self.lane_batch.insert((b, offset), r);
            if k == 0 {
                mine = r;
            }
        }
        // the dwords are written again only after every thread read them
        self.group_sync(c);
        mine
    }

    /// The float value of a register value.
    fn float_of(&mut self, v: Value) -> Result<V, Why> {
        if let Some(&f) = self.floats.get(&v) {
            return Ok(f);
        }
        let x = self.i32_of(v)?;
        Ok(self.as_float(x))
    }

    /// The values of VGPRs `reg..reg + n` as `inst` reads them.
    fn vgprs(&mut self, inst: &Inst, op: &Operand, n: u8) -> Result<Vec<V>, Why> {
        let Operand::Vector { reg, .. } = *op else {
            return Err("a vector operand");
        };
        (0..n)
            .map(|k| {
                let v = inst.read(Reg::V(reg + k)).ok_or("an unread operand")?;
                self.i32_of(v)
            })
            .collect()
    }

    /// Port of Darner `first_thread_init` (`water_shading:CS_TransmissionVolumetrics_Tiled`,
    /// Issue #24): ensures thread (0,0) of a compute group always initializes constant LDS
    /// setup writes even when its own pixel left early (e.g. next to boat hulls / horizon),
    /// preventing uninitialized PC shared memory from creating dark mosaic slabs on water.
    fn first_thread_init(
        &mut self,
        b: usize,
        i: usize,
        addr: Option<&Operand>,
        data: &[Operand],
        elements: &[(u32, u32)],
    ) -> Option<(V, Vec<(u32, u32)>)> {
        let StageIo::Cs(cs) = self.x.native.io else { return None };
        let p = self.x.p;
        let insts = &p.blocks[b].insts;
        let j = (0..i).rev().find(|&j| insts[j].write(Reg::S(EXEC)).is_some())?;
        let Fields::Valu(cmp) = &insts[j].fields else { return None };
        if insts[j].name() != "v_cmpx_eq_u32" {
            return None;
        }
        let place = match cmp.src.as_slice() {
            [Operand::Const(128), Operand::Vector { reg, .. }] | [Operand::Vector { reg, .. }, Operand::Const(128)] => {
                insts[j].read(Reg::V(*reg))?
            }
            _ => return None,
        };
        let input = |v: Value| {
            p.inputs.iter().find(|i| i.1 == v).and_then(|i| match i.0 {
                Reg::V(c @ 0..=2) => u8::try_from(c).ok(),
                _ => None,
            })
        };
        let mut parts: Vec<u8> = Vec::new();
        let mut open = vec![place];
        while let Some(v) = open.pop() {
            if let Some(c) = input(v) {
                parts.push(c);
                continue;
            }
            let made = p.blocks.iter().flat_map(|blk| &blk.insts).find(|k| k.writes.iter().any(|w| w.1 == v))?;
            let Fields::Valu(or) = &made.fields else { return None };
            if made.name() != "v_or_b32" || or.sdwa.is_some() || or.dpp.is_some() {
                return None;
            }
            for op in &or.src {
                let Operand::Vector { reg, .. } = op else { return None };
                open.push(made.read(Reg::V(*reg))?);
            }
            if parts.len() + open.len() > 3 {
                return None;
            }
        }
        if (0..3u8).any(|c| cs.threads[usize::from(c)] > 1 && !parts.contains(&c)) {
            return None;
        }
        let constant = |op: &Operand| -> Option<u32> {
            let Operand::Vector { reg, .. } = *op else { return None };
            let k = (j + 1..i).rev().find(|&k| insts[k].write(Reg::V(reg)).is_some())?;
            let Fields::Valu(mov) = &insts[k].fields else { return None };
            if insts[k].name() != "v_mov_b32" || mov.sdwa.is_some() || mov.dpp.is_some() {
                return None;
            }
            match mov.src.as_slice() {
                [Operand::Const(c)] => crate::resource::inline(*c),
                [Operand::Literal(x)] => Some(*x),
                _ => None,
            }
        };
        let at = constant(addr?)?;
        let mut out = Vec::new();
        for (e, &(off, w)) in elements.iter().enumerate() {
            if w != 1 {
                return None;
            }
            let bytes = at.checked_add(off)?;
            if bytes % 4 != 0 || bytes / 4 >= cs.lds_bytes() / 4 {
                return None;
            }
            out.push((bytes, constant(data.get(e)?)?));
        }
        let flat = if self.console_lanes {
            self.s.flags |= flags::WAVE_OPS;
            self.console_thread()
        } else {
            let (e, i32t) = (self.s.entry, self.s.t.i32);
            self.s.op(e, "flattenedThreadIdInGroup.i32", Attr::ReadNone, i32t, 96, &[])
        };
        let (c, zero) = (self.cur, self.s.m.i32(0));
        Some((self.s.m.cmp(c, pred::EQ, flat, zero), out))
    }

    /// LDS (thread-group shared memory) and `ds_swizzle`.
    fn ds(&mut self, inst: &Inst, b: usize, i: usize) -> Result<(), Why> {
        let Fields::Ds {
            dst,
            addr,
            data,
            offset0,
            offset1,
            gds,
        } = &inst.fields
        else {
            unreachable!()
        };
        if *gds {
            return Err("GDS");
        }
        let name = inst.name();
        let guard = self.guard(b, i)?;
        let c = self.cur;
        let offset = u32::from(*offset0) | u32::from(*offset1) << 8;
        let dst_reg = match dst {
            Some(Operand::Vector { reg, .. }) => Some(*reg),
            _ => None,
        };
        if name == "ds_swizzle_b32" {
            // Bit 15 set: each lane of a quad picks a lane of it; else lanes
            // of each group of 32 combine their index with and/or/xor masks.
            let quad = quad_swizzle(offset);
            // Mesh: host quads are threads 4n..4n+3 of a 1D group, as the
            // console's, so quad-local swizzles read through quad operations.
            let mesh_quad = self.s.mesh.is_some() && quad;
            if !mesh_quad {
                self.cross_lane(quad)?;
            }
            // The source sits in the address field.
            let x = self.vgprs(inst, addr.as_ref().ok_or("a swizzle source")?, 1)?[0];
            // A source lane outside EXEC gives 0. The guard is each lane's own EXEC bit, so
            // this is right where every lane of the wave is at this instruction; a lane that
            // left through a branch is read as the host gives it, as before.
            let x = match guard {
                Some(g) if self.rules.swizzle_exec => {
                    let z = self.s.m.i32(0);
                    self.s.m.select(c, g, x, z)
                }
                _ => x,
            };
            if self.s.pixel && quad {
                // the quad position each position reads: the 2-bit selectors, or the
                // and/or/xor masks on the two low bits (the others keep the quad)
                let pick: [u32; 4] = std::array::from_fn(|p| {
                    let p = p as u32;
                    if offset & 0x8000 != 0 {
                        offset >> (2 * p) & 3
                    } else {
                        let (and, or, xor) = (offset & 3, offset >> 5 & 3, offset >> 10 & 3);
                        ((p & and) | or) ^ xor
                    }
                });
                let r = self.quad_read(x, pick);
                let reg = dst_reg.ok_or("a swizzle result")?;
                self.write(inst, Reg::V(reg), r, guard);
                return Ok(());
            }
            let lane = self.lane_index();
            let k = |l: &mut Self, v: u32| l.s.m.i32(v);
            let src = if offset & 0x8000 != 0 {
                let (three, one) = (k(self, 3), k(self, 1));
                let sel = self.s.m.bin(c, Bin::And, lane, three);
                let sh = self.s.m.bin(c, Bin::Shl, sel, one);
                let pattern = k(self, offset & 0xFF);
                let pick = self.s.m.bin(c, Bin::LShr, pattern, sh);
                let pick = self.s.m.bin(c, Bin::And, pick, three);
                let not3 = k(self, !3);
                let base = self.s.m.bin(c, Bin::And, lane, not3);
                self.s.m.bin(c, Bin::Or, base, pick)
            } else {
                let and = k(self, offset & 0x1F | !0x1F);
                let or = k(self, offset >> 5 & 0x1F);
                let xor = k(self, offset >> 10 & 0x1F);
                let t = self.s.m.bin(c, Bin::And, lane, and);
                let t = self.s.m.bin(c, Bin::Or, t, or);
                self.s.m.bin(c, Bin::Xor, t, xor)
            };
            let r = if mesh_quad {
                self.quad_pick(x, src)
            } else {
                self.read_lane(x, src)
            };
            let reg = dst_reg.ok_or("a swizzle result")?;
            self.write(inst, Reg::V(reg), r, guard);
            return Ok(());
        }
        if name == "ds_bpermute_b32" {
            // Backward permute: no LDS is touched. Each lane takes the data
            // register of the lane its address names, (address + offset) / 4
            // within its 32-lane half (a wave of 64 permutes as two waves of
            // 32: lane (own lane & 32) | (index & 31)); a source lane outside
            // EXEC gives 0. (the title's checkerboard shadow-mask generators
            // read their neighbours' samples with it; without them every
            // shadowed light was multiplied by an empty mask.)
            // shortcut: a source lane that is not at this instruction on the
            // host (it left through a branch, not a guard) is read as the
            // host gives it; the console reads 0.
            self.cross_lane(false)?;
            let at = self.vgprs(inst, addr.as_ref().ok_or("a permute address")?, 1)?[0];
            let x = self.vgprs(inst, data.first().ok_or("a permute source")?, 1)?[0];
            let o = self.s.m.i32(offset);
            let at = self.s.m.bin(c, Bin::Add, at, o);
            let two = self.s.m.i32(2);
            let src = self.s.m.bin(c, Bin::LShr, at, two);
            let k31 = self.s.m.i32(31);
            let mut src = self.s.m.bin(c, Bin::And, src, k31);
            if self.wave() == 64 {
                // the half this lane is in: on host waves of 64 lanes the host lane's bit 5;
                // on host waves of 32 each host wave is one half, whose lanes are 0..31
                let lane = self.lane_index();
                let k32 = self.s.m.i32(32);
                let half = self.s.m.bin(c, Bin::And, lane, k32);
                src = self.s.m.bin(c, Bin::Or, src, half);
            }
            let x = match guard {
                Some(g) => {
                    let z = self.s.m.i32(0);
                    self.s.m.select(c, g, x, z)
                }
                None => x,
            };
            let r = self.read_lane(x, src);
            let reg = dst_reg.ok_or("a permute result")?;
            self.write(inst, Reg::V(reg), r, guard);
            return Ok(());
        }
        if self.s.lds_dwords == 0 {
            return Err("LDS the program does not allocate");
        }
        let a = self.vgprs(inst, addr.as_ref().ok_or("an LDS address")?, 1)?[0];
        // A read is a load every lane that gets here makes, whose result a lane outside EXEC
        // drops (`write`): such a lane's address register holds whatever it last got (a
        // texel's float bits in CS_ScanMip0 at 0x424), and the load would follow it out of
        // the group's memory. A console wave run as two host waves has its skips left out so
        // that every lane walks to the barriers, which puts many lanes there outside EXEC:
        // for the programs named ([`with_idle_lds_reads`]) they read dword 0 instead.
        let idle = match guard {
            Some(g) if IDLE_LDS_READS.get() && name.starts_with("ds_read") => Some(g),
            _ => None,
        };
        // shortcut: LDS addresses are taken as dword-aligned and in bounds
        // (out-of-bounds console accesses read 0 and drop writes).
        let dword = |l: &mut Self, bytes: u32| -> V {
            let c = l.cur;
            let o = l.s.m.i32(bytes);
            let at = l.s.m.bin(c, Bin::Add, a, o);
            let two = l.s.m.i32(2);
            let mut index = l.s.m.bin(c, Bin::LShr, at, two);
            if let Some(g) = idle {
                let z = l.s.m.i32(0);
                index = l.s.m.select(c, g, index, z);
            }
            let lds = l.s.lds();
            l.s.m.element(c, lds, index)
        };
        let width = |n: &str| match n.rsplit('_').next() {
            Some("b64") => 2,
            Some("b96") => 3,
            Some("b128") => 4,
            _ => 1,
        };
        // (byte offset, dwords) per element; read2/write2 scale their two
        // offsets by the element size (×64 for st64).
        let pair = |n: &str| -> Vec<(u32, u32)> {
            let w = width(n);
            let scale = 4 * w * if n.contains("st64") { 64 } else { 1 };
            vec![
                (u32::from(*offset0) * scale, w),
                (u32::from(*offset1) * scale, w),
            ]
        };
        // Bytes and halves: the dword holding them, and their bit position
        // in it (naturally aligned, so they never straddle dwords).
        // `_d16` reads fill a register's low half (`_d16_hi` its high half)
        // and keep the other; `_d16_hi` writes take the data's high half.
        let base = name.trim_end_matches("_hi").trim_end_matches("_d16");
        let sub = match base {
            "ds_read_u8" | "ds_read_i8" | "ds_write_b8" => Some(8u32),
            "ds_read_u16" | "ds_read_i16" | "ds_write_b16" => Some(16),
            _ => None,
        };
        let sub = sub.filter(|_| {
            base == name
                || name.ends_with("_d16") && base.starts_with("ds_read")
                || name.ends_with("_d16_hi")
        });
        if let Some(bits) = sub {
            let p = dword(self, offset);
            let o = self.s.m.i32(offset);
            let at = self.s.m.bin(c, Bin::Add, a, o);
            let three = self.s.m.i32(3);
            let byte = self.s.m.bin(c, Bin::And, at, three);
            let sh = self.s.m.bin(c, Bin::Shl, byte, three);
            let mask = self.s.m.i32((1u32 << bits) - 1);
            if name.starts_with("ds_read") {
                let reg = dst_reg.ok_or("an LDS read result")?;
                let w = self.s.m.load(c, p);
                let x = self.s.m.bin(c, Bin::LShr, w, sh);
                let x = if base.contains("_i") {
                    let k = self.s.m.i32(32 - bits);
                    let x = self.s.m.bin(c, Bin::Shl, x, k);
                    self.s.m.bin(c, Bin::AShr, x, k)
                } else {
                    self.s.m.bin(c, Bin::And, x, mask)
                };
                let x = if base == name {
                    x
                } else {
                    let old = match inst.read(Reg::V(reg)) {
                        Some(v) => self.i32_of(v)?,
                        None => self.s.m.i32(0),
                    };
                    let half = self.s.m.i32(0xFFFF);
                    let x = self.s.m.bin(c, Bin::And, x, half);
                    let (x, keep) = if name.ends_with("_hi") {
                        let k16 = self.s.m.i32(16);
                        (self.s.m.bin(c, Bin::Shl, x, k16), half)
                    } else {
                        (x, self.s.m.i32(0xFFFF_0000))
                    };
                    let old = self.s.m.bin(c, Bin::And, old, keep);
                    self.s.m.bin(c, Bin::Or, old, x)
                };
                self.write(inst, Reg::V(reg), x, guard);
            } else {
                // Clear, then set: two atomics, so lanes writing other
                // bytes of the dword keep theirs.
                let mut x = self.vgprs(inst, data.first().ok_or("an LDS write")?, 1)?[0];
                if name != base {
                    // The data's high half.
                    let k16 = self.s.m.i32(16);
                    x = self.s.m.bin(c, Bin::LShr, x, k16);
                }
                let x = self.s.m.bin(c, Bin::And, x, mask);
                let x = self.s.m.bin(c, Bin::Shl, x, sh);
                let m = self.s.m.bin(c, Bin::Shl, mask, sh);
                let ones = self.s.m.i32(u32::MAX);
                let keep = self.s.m.bin(c, Bin::Xor, m, ones);
                use super::bitcode::Rmw;
                let at = self.begin_guarded(guard);
                self.s.m.atomic(self.cur, Rmw::And, p, keep);
                self.s.m.atomic(self.cur, Rmw::Or, p, x);
                self.end_guarded(at, &[]);
            }
            return Ok(());
        }
        if let Some(rest) = name.strip_prefix("ds_read") {
            let elements = if rest.starts_with('2') {
                pair(name)
            } else if matches!(rest, "_b32" | "_b64" | "_b96" | "_b128") {
                vec![(offset, width(name))]
            } else {
                return Err("an LDS read of bytes or halves");
            };
            let reg = dst_reg.ok_or("an LDS read result")?;
            let mut n = 0;
            for (off, w) in elements {
                for k in 0..w {
                    let p = dword(self, off + 4 * k);
                    let x = self.s.m.load(self.cur, p);
                    self.write(inst, Reg::V(reg + n), x, guard);
                    n += 1;
                }
            }
            return Ok(());
        }
        if let Some(rest) = name.strip_prefix("ds_write") {
            let elements = if rest.starts_with('2') {
                pair(name)
            } else if matches!(rest, "_b32" | "_b64" | "_b96" | "_b128") {
                vec![(offset, width(name))]
            } else {
                return Err("an LDS write of bytes or halves");
            };
            if let Some((first, constants)) = self.first_thread_init(b, i, addr.as_ref(), data, &elements) {
                let at = self.begin_guarded(Some(first));
                for (bytes, x) in constants {
                    let (index, x) = (self.s.m.i32(bytes / 4), self.s.m.i32(x));
                    let lds = self.s.lds();
                    let ptr = self.s.m.element(self.cur, lds, index);
                    self.s.m.store(self.cur, ptr, x);
                }
                self.end_guarded(at, &[]);
                return Ok(());
            }
            let mut stores = Vec::new();
            for (e, (off, w)) in elements.into_iter().enumerate() {
                let vals = self.vgprs(inst, data.get(e).ok_or("an LDS write")?, w as u8)?;
                for (k, x) in vals.into_iter().enumerate() {
                    stores.push((off + 4 * k as u32, x));
                }
            }
            let at = self.begin_guarded(guard);
            for (off, x) in stores {
                let p = dword(self, off);
                self.s.m.store(self.cur, p, x);
            }
            self.end_guarded(at, &[]);
            return Ok(());
        }
        // Atomics: the old value returns with `_rtn`.
        let op = name
            .strip_prefix("ds_")
            .map(|n| n.replace("_rtn", ""))
            .ok_or("an LDS operation")?;
        use super::bitcode::Rmw;
        let rmw = match op.as_str() {
            "add_u32" => Some(Rmw::Add),
            "sub_u32" => Some(Rmw::Sub),
            "and_b32" => Some(Rmw::And),
            "or_b32" => Some(Rmw::Or),
            "xor_b32" => Some(Rmw::Xor),
            "min_i32" => Some(Rmw::Min),
            "max_i32" => Some(Rmw::Max),
            "min_u32" => Some(Rmw::UMin),
            "max_u32" => Some(Rmw::UMax),
            "wrxchg_b32" => Some(Rmw::Xchg),
            "cmpst_b32" | "max_f32" | "min_f32" => None,
            _ => return Err("an LDS operation"),
        };
        let v0 = self.vgprs(inst, data.first().ok_or("an LDS atomic")?, 1)?[0];
        let v1 = match data.get(1) {
            Some(d) => Some(self.vgprs(inst, d, 1)?[0]),
            None => None,
        };
        let old_reg = dst_reg.and_then(|r| inst.read(Reg::V(r)).map(|v| (r, v)));
        let outside = match old_reg {
            Some((_, v)) => self.i32_of(v).unwrap_or(self.s.m.i32(0)),
            None => self.s.m.i32(0),
        };
        let p = dword(self, offset);
        if let Some(max) = match op.as_str() {
            "max_f32" => Some(true),
            "min_f32" => Some(false),
            _ => None,
        } {
            let at = self.begin_guarded(guard);
            let r = self.lds_float_min_max(p, v0, max);
            let r = self.end_guarded(at, &[(r, outside)])[0];
            if let Some(reg) = dst_reg {
                self.write(inst, Reg::V(reg), r, None);
            }
            return Ok(());
        }
        let at = self.begin_guarded(guard);
        let r = match rmw {
            Some(Rmw::Add) if super::by_hash::current_lowering().exchanged_adds => self.lds_exchanged_add(p, v0),
            Some(op) => self.s.m.atomic(self.cur, op, p, v0),
            // Compare with data0, store data1.
            None => self
                .s
                .m
                .cmpxchg(self.cur, p, v0, v1.ok_or("an LDS compare")?),
        };
        let r = self.end_guarded(at, &[(r, outside)])[0];
        if let Some(reg) = dst_reg {
            self.write(inst, Reg::V(reg), r, None);
        }
        Ok(())
    }

    /// `ds_add_u32` on the LDS dword at `p` with `data`, as a compare-exchange
    /// loop (`by_hash::EXCHANGED_ADDS`): the dword's value is read, and the sum
    /// is stored if the dword still holds it, else the loop goes round with
    /// what it holds. The value the sum was made from returns, as an atomic
    /// add's old value does.
    fn lds_exchanged_add(&mut self, p: V, data: V) -> V {
        let pre = self.cur;
        let init = self.s.m.load(pre, p);
        let (lp, exit) = (self.s.m.new_block(), self.s.m.new_block());
        self.s.m.terminate(pre, Term::Br(lp));
        let i32t = self.s.t.i32;
        let old = self.s.m.phi(lp, i32t);
        let new = self.s.m.bin(lp, Bin::Add, old, data);
        let prev = self.s.m.cmpxchg(lp, p, old, new);
        let done = self.s.m.cmp(lp, pred::EQ, prev, old);
        self.s.m.set_phi(old, vec![(init, pre), (prev, lp)]);
        self.s.m.terminate(lp, Term::CondBr(done, exit, lp));
        self.cur = exit;
        old
    }

    /// `ds_max_f32` (`max`) or `ds_min_f32` on the LDS dword at `p` with
    /// the float bits `data`; the old bits return.
    ///
    /// DXIL has no float atomics on group-shared memory, so this is a
    /// compare-exchange loop around [`Lower::lds_float_pick`], which gives
    /// what RDNA2 writes (measured on gfx1036, reported on the pull
    /// request): an sNaN, data first, then memory, is written quieted;
    /// otherwise a NaN loses to a number (two quiet NaNs give the data);
    /// numbers compare as floats with -0 below +0.
    // shortcut: f32 denormals compare as kept; with the console's MODE
    // flushing them they would order as ±0 first (MODE is not modelled).
    fn lds_float_min_max(&mut self, p: V, data: V, max: bool) -> V {
        let pre = self.cur;
        let init = self.s.m.load(pre, p);
        let (lp, exit) = (self.s.m.new_block(), self.s.m.new_block());
        self.s.m.terminate(pre, Term::Br(lp));
        let i32t = self.s.t.i32;
        let old = self.s.m.phi(lp, i32t);
        self.cur = lp;
        let new = self.lds_float_pick(old, data, max);
        let prev = self.s.m.cmpxchg(lp, p, old, new);
        let done = self.s.m.cmp(lp, pred::EQ, prev, old);
        self.s.m.set_phi(old, vec![(init, pre), (prev, lp)]);
        self.s.m.terminate(lp, Term::CondBr(done, exit, lp));
        self.cur = exit;
        old
    }

    /// What `ds_max_f32` (`max`) or `ds_min_f32` writes over the dword
    /// `mem` with `data` (float bits; see [`Lower::lds_float_min_max`]).
    fn lds_float_pick(&mut self, mem: V, data: V, max: bool) -> V {
        let c = self.cur;
        let k = |l: &mut Self, v: u32| l.s.m.i32(v);
        let (abs_mask, inf, quiet, zero) = (
            k(self, 0x7FFF_FFFF),
            k(self, 0x7F80_0000),
            k(self, 0x40_0000),
            k(self, 0),
        );
        let nan = |l: &mut Self, x: V| {
            let m = l.s.m.bin(c, Bin::And, x, abs_mask);
            l.s.m.cmp(c, pred::IUGT, m, inf)
        };
        let snan = |l: &mut Self, x: V| {
            let n = nan(l, x);
            let q = l.s.m.bin(c, Bin::And, x, quiet);
            let sig = l.s.m.cmp(c, pred::EQ, q, zero);
            l.s.m.bin(c, Bin::And, n, sig)
        };
        // A total order of the numbers as signed integers, -0 below +0:
        // negative floats' magnitude bits reversed.
        let key = |l: &mut Self, x: V| {
            let k31 = l.s.m.i32(31);
            let sign = l.s.m.bin(c, Bin::AShr, x, k31);
            let flip = l.s.m.bin(c, Bin::And, sign, abs_mask);
            l.s.m.bin(c, Bin::Xor, x, flip)
        };
        let (dk, mk) = (key(self, data), key(self, mem));
        let take = self
            .s
            .m
            .cmp(c, if max { pred::SGT } else { pred::SLT }, dk, mk);
        let r = self.s.m.select(c, take, data, mem);
        let (dn, mn) = (nan(self, data), nan(self, mem));
        // One NaN: the number; two quiet NaNs: the data.
        let r = self.s.m.select(c, mn, data, r);
        let both = self.s.m.bin(c, Bin::And, dn, mn);
        let only_data = {
            let t = self.s.m.bool(true);
            let not_both = self.s.m.bin(c, Bin::Xor, both, t);
            self.s.m.bin(c, Bin::And, dn, not_both)
        };
        let r = self.s.m.select(c, only_data, mem, r);
        // Signalling NaNs win, quieted: the data's first.
        let qm = self.s.m.bin(c, Bin::Or, mem, quiet);
        let sm = snan(self, mem);
        let r = self.s.m.select(c, sm, qm, r);
        let qd = self.s.m.bin(c, Bin::Or, data, quiet);
        let sd = snan(self, data);
        self.s.m.select(c, sd, qd, r)
    }

    // ---- instructions ----
    // ---- instructions ----

    fn inst(&mut self, b: usize, i: usize) -> Result<(), Stop> {
        let inst: &'a Inst = &self.x.p.blocks[b].insts[i];
        let offset = inst.machine.offset;
        self.cur_inst = i;
        let name = inst.name();
        self.cur_site = (b, i);
        self.local_ok = name.starts_with("s_bcnt1_i32_")
            || name.starts_with("s_ff1_i32_")
            || name.starts_with("v_mbcnt_");
        self.mask_ok = match self.mask_data {
            MaskData::Console => true,
            MaskData::Host => {
                name.starts_with("s_bcnt1_i32_")
                    || name.starts_with("s_ff1_i32_")
                    || name.starts_with("v_mbcnt_")
                    || matches!(
                        name,
                        "s_cmp_eq_u32" | "s_cmp_lg_u32" | "s_cmp_eq_u64" | "s_cmp_lg_u64"
                    )
            }
            // Mesh: only "do all lanes hold the first lane's value?" (`uniform_test`), which
            // each host wave answers for itself.
            MaskData::None => self.uniform_test(inst),
        };
        let effect = matches!(inst.fields, Fields::Exp { .. })
            || matches!(inst.fields, Fields::Flat { .. }) && !name.starts_with("global_load_")
            || name.contains("store")
            || name.contains("atomic")
            || name == "s_barrier"
            || matches!(inst.fields, Fields::Ds { .. })
                && !(name.starts_with("ds_read")
                    || name.starts_with("ds_swizzle")
                    || name.contains("permute"));
        // Memory loads behind a branch a stripped form left out: skipped by a wave with no
        // lane left (`gone`), runs of them together. Stores and atomics are held off by
        // their guard; lane shuffles through the LDS instructions touch no memory.
        let load = !self.left.is_empty()
            && !effect
            && match &inst.fields {
                Fields::Smem { .. } | Fields::Buffer { .. } | Fields::Image { .. } => true,
                Fields::Flat { .. } => name.starts_with("global_load_"),
                Fields::Ds { .. } => name.starts_with("ds_read"),
                _ => false,
            };
        let live = if load {
            self.gone(b).map_err(|why| unsupported(offset, why))?.filter(|g| !g.ended).map(|g| g.live)
        } else {
            None
        };
        let mut lds_barrier = self.split_lds
            && matches!(inst.fields, Fields::Ds { .. })
            && !(name.starts_with("ds_swizzle") || name.contains("permute"))
            && self.lds_meet.as_ref().is_none_or(|(all, _)| all[b]);
        if lds_barrier {
            // (not before a read where no write lies since they met, `lds_left_out`)
            let left = self.lds_left.reads.contains(&(b, i));
            self.lds_counts[usize::from(left)] += 1;
            lds_barrier = !left;
        }
        if live.is_none() || lds_barrier {
            self.close_span();
        }
        if lds_barrier {
            // the two host waves of a console wave meet before each LDS access: what the other
            // half wrote is visible, and what it still reads is not overwritten
            self.meets.push(b);
            let mode = self.s.m.i32(MEETING_MODE);
            let void = self.s.t.void;
            self.s.op(self.cur, "barrier", Attr::NoDuplicate, void, 80, &[mode]);
        }
        if let Some(live) = live {
            // AMD BVH structure builder atomic ordering (VIctory-Belobug-AMD 72e748ea /
        // Darner builder_fences): ensures leaf/node writes before an atomic are visible
        // across threadgroups on AMD GPUs. Off by default on NVIDIA.
        if (name.starts_with("buffer_atomic") || name.starts_with("global_atomic"))
            && crate::spill::is_spilled(self.x.native)
            && bvh_fences_enabled()
        {
            self.memory_fence();
        }
        let r = match &inst.fields {
                Fields::Image { .. } if name.starts_with("image_bvh") => {
                    self.spanned(inst, live, |l| l.bvh(inst, b, i)).map_err(|why| unsupported(offset, why))?;
                    return Ok(());
                }
                Fields::Smem { .. } => self.spanned(inst, live, |l| l.smem(inst, (b, i))),
                Fields::Image { .. } => self.spanned(inst, live, |l| l.image(inst, b, i)),
                Fields::Buffer { .. } => self.spanned(inst, live, |l| l.buffer(inst, b, i)),
                Fields::Ds { .. } => self.spanned(inst, live, |l| l.ds(inst, b, i)),
                _ => self.spanned(inst, live, |l| l.flat(inst, b, i)),
            };
            if let Err(why) = r {
                for &(_, v) in &inst.writes {
                    self.vals.insert(v, Val::Missing(why));
                    self.floats.remove(&v);
                }
            }
            return Ok(());
        }
        if let Some(s) = super::sites::Synthetic::of(&inst.machine) {
            return self.synthetic(inst, b, i, s).map_err(|why| unsupported(offset, why));
        }
        // AMD BVH structure builder atomic ordering (VIctory-Belobug-AMD 72e748ea /
        // Darner builder_fences): ensures leaf/node writes before an atomic are visible
        // across threadgroups on AMD GPUs. Off by default on NVIDIA.
        if (name.starts_with("buffer_atomic") || name.starts_with("global_atomic"))
            && crate::spill::is_spilled(self.x.native)
            && bvh_fences_enabled()
        {
            self.memory_fence();
        }
        let r = match &inst.fields {
            _ if self.made_of.evals.contains(&(b, i)) => self.make(inst, b, i),
            Fields::Sop { .. } => self.sop(inst),
            Fields::Sopp { .. } if name == "s_barrier" && self.no_barrier.contains(&b) => Ok(()),
            Fields::Sopp { .. } if name == "s_barrier" => {
                // Thread-group sync with a shared-memory fence, and a UAV
                // fence when the program writes UAVs (the waits before an
                // s_barrier make those writes visible on the console).
                // Every one waits for the group (bit 0). A wait that some
                // thread of the group never reaches is undefined on the
                // host, and NVIDIA's waits for every thread; the console's
                // barrier is the wave's, and a wave that ended is not
                // waited for.
                let mode = barrier_mode(self.writes_uavs);
                self.meets.push(b);
                let mode = self.s.m.i32(mode);
                let void = self.s.t.void;
                self.s
                    .op(self.cur, "barrier", Attr::NoDuplicate, void, 80, &[mode]);
                Ok(())
            }
            Fields::Sopp { .. } => Ok(()),
            Fields::Smem { .. } => self.smem(inst, (b, i)),
            Fields::Valu(_) if name.starts_with("v_interp_") => self.interp(inst, (b, i)),
            Fields::Valu(_) => self.valu(inst, b, i),
            Fields::Vintrp { .. } => self.interp(inst, (b, i)),
            // The ray and node test. A failure is a refusal at once: an
            // instruction without a side effect otherwise only stops the
            // program where its results are needed, and two trace programs
            // came out without their test that way.
            Fields::Image { .. } if name.starts_with("image_bvh") => {
                return self
                    .bvh(inst, b, i)
                    .map_err(|why| unsupported(offset, why));
            }
            Fields::Image { .. } => self.image(inst, b, i),
            Fields::Buffer { .. } => self.buffer(inst, b, i),
            Fields::Exp { .. } => self.export(b, i),
            Fields::Ds { .. } => self.ds(inst, b, i),
            Fields::Flat { .. } if name.starts_with("global_") => self.flat(inst, b, i),
            Fields::Flat { .. } => Err("flat memory"),
        };
        match r {
            Ok(()) => Ok(()),
            Err(why) if effect => Err(unsupported(offset, why)),
            Err(why) => {
                for &(_, v) in &inst.writes {
                    self.vals.insert(v, Val::Missing(why));
                    self.floats.remove(&v);
                }
                Ok(())
            }
        }
    }

    /// An instruction that makes a value of scalars ([`scalar_made`]): evaluated in every
    /// lane, whatever EXEC, on the numbers its VGPR operands were made as. The result is the
    /// same in every lane of the console wave (`made`); the register takes it in the lanes in
    /// EXEC, which hold exactly those operands, and keeps its value in the others.
    fn make(&mut self, inst: &'a Inst, b: usize, i: usize) -> Result<(), Why> {
        let guard = self.guard(b, i)?;
        let operands: Vec<u8> = match &inst.fields {
            Fields::Valu(v) => v
                .src
                .iter()
                .filter_map(|op| match *op {
                    Operand::Vector { reg, .. } => Some(reg),
                    _ => None,
                })
                .collect(),
            Fields::Buffer { addr: Operand::Vector { reg, dwords }, offen, idxen, .. } if *offen || *idxen => {
                (*reg..*reg + *dwords).collect()
            }
            Fields::Image { addr, .. } => addr
                .iter()
                .flat_map(|op| match *op {
                    Operand::Vector { reg, dwords } => reg..reg + dwords,
                    _ => 0..0,
                })
                .collect(),
            _ => Vec::new(),
        };
        let mut own = Vec::new();
        for reg in operands {
            if let Some(y) = inst.read(Reg::V(reg))
                && let Some(&m) = self.made.get(&y)
                && !own.iter().any(|o: &(Value, Option<Val>, Option<V>)| o.0 == y)
            {
                own.push((y, self.vals.insert(y, Val::I32(m)), self.floats.remove(&y)));
            }
        }
        self.unguarded = true;
        let r = match &inst.fields {
            Fields::Valu(_) => self.valu(inst, b, i),
            Fields::Image { .. } => self.image(inst, b, i),
            _ => self.buffer(inst, b, i),
        };
        self.unguarded = false;
        for (y, val, float) in own {
            match val {
                Some(val) => self.vals.insert(y, val),
                None => self.vals.remove(&y),
            };
            match float {
                Some(float) => self.floats.insert(y, float),
                None => self.floats.remove(&y),
            };
        }
        r?;
        for &(reg, w) in &inst.writes {
            let Some(&Val::I32(x)) = self.vals.get(&w) else {
                return Err("a value made of scalars without a number");
            };
            self.made.insert(w, x);
            if let Some(g) = guard {
                let o = inst.read(reg);
                let read = o.is_some_and(|o| self.read_phis.contains(&o));
                let old = match o.map(|o| self.i32_of(o)) {
                    Some(Ok(o)) => o,
                    _ => self.s.m.i32(0),
                };
                // (keeping a join does not make it read, as in `write_placed`)
                if let Some(o) = o.filter(|_| !read) {
                    self.read_phis.remove(&o);
                }
                let v = self.s.m.select(self.cur, g, x, old);
                self.vals.insert(w, Val::I32(v));
                self.floats.remove(&w);
            }
        }
        Ok(())
    }

    /// The two host waves of a console wave meet (a group barrier with a shared-memory
    /// fence): LDS writes before are seen by reads after.
    fn lds_meeting(&mut self) {
        self.meets.push(self.cur_ir);
        let mode = self.s.m.i32(MEETING_MODE);
        let void = self.s.t.void;
        self.s.op(self.cur, "barrier", Attr::NoDuplicate, void, 80, &[mode]);
    }

    /// UAV device memory fence (`dx.op.barrier` mode `2`): makes prior buffer
    /// writes visible across all thread groups before subsequent accesses.
    fn memory_fence(&mut self) {
        let mode = self.s.m.i32(2);
        let void = self.s.t.void;
        self.s.op(self.cur, "barrier", Attr::NoDuplicate, void, 80, &[mode]);
    }

    /// Whether `v` is a register no program reads as a number: a descriptor dword without
    /// a host value ([`Self::stale`]), a lane mask's dword (outside compute, where a ballot
    /// gives the mask as data), or a join of only such values. Compiled code joins numbers
    /// with numbers: where one of these meets numbers at a join, the register is dead on
    /// that path (a variable set in one arm of a branch, its use behind a flag kept in a
    /// VGPR).
    fn dead(&self, v: Value, seen: &mut Vec<Value>) -> bool {
        if self.stale.contains(&v) {
            return true;
        }
        let st = self.x.st;
        if self.mask_data != MaskData::Console
            && (st.masks.contains_key(&v) || st.highs.contains_key(&v))
        {
            return true;
        }
        let Some(&(b, i)) = self.phi_at.get(&v) else {
            return false;
        };
        if seen.contains(&v) {
            return true;
        }
        seen.push(v);
        self.x.p.blocks[b].phis[i]
            .args
            .iter()
            .all(|&a| self.dead(a, seen))
    }

    /// `s_bcnt1_i32_b*` of the lanes that differ from the first lane's value:
    /// `v_readfirstlane_b32 s, v`, `v_cmp_eq_u32 m, s, v`, `s_xor_b* d, m, exec`. The
    /// compiler tests a value for being the same in the whole wave this way, to take a
    /// scalar path; both paths give each lane the same result, so the lanes of a host
    /// wave may ask it of their own first lane, whatever the wave's size.
    fn uniform_test(&self, inst: &Inst) -> bool {
        let p = self.x.p;
        let writer = |v: Value| -> Option<&'a Inst> {
            let b = *self.def_block.get(&v)?;
            p.blocks[b]
                .insts
                .iter()
                .find(|i| i.writes.iter().any(|w| w.1 == v))
        };
        let scalar = |i: &Inst, op: &Operand| match *op {
            Operand::Scalar { code, .. } if code != NULL && code != EXEC => i.read(Reg::S(code)),
            _ => None,
        };
        if !inst.name().starts_with("s_bcnt1_i32_") {
            return false;
        }
        let Fields::Sop { src, .. } = &inst.fields else {
            return false;
        };
        let Some(xor) = src.first().and_then(|o| scalar(inst, o)).and_then(writer) else {
            return false;
        };
        let Fields::Sop { src, .. } = &xor.fields else {
            return false;
        };
        if !matches!(xor.name(), "s_xor_b64" | "s_xor_b32")
            || !src
                .iter()
                .any(|o| matches!(o, Operand::Scalar { code: EXEC, .. }))
        {
            return false;
        }
        let Some(cmp) = src.iter().find_map(|o| scalar(xor, o)).and_then(writer) else {
            return false;
        };
        let Fields::Valu(f) = &cmp.fields else {
            return false;
        };
        if !matches!(cmp.name(), "v_cmp_eq_u32" | "v_cmp_eq_i32") || f.sdwa.is_some() || f.dpp.is_some() {
            return false;
        }
        let lanes = f.src.iter().find_map(|o| match *o {
            Operand::Vector { reg, .. } => cmp.read(Reg::V(reg)),
            _ => None,
        });
        let first = f.src.iter().find_map(|o| scalar(cmp, o)).and_then(writer);
        lanes.is_some()
            && first.is_some_and(|fl| {
                fl.name() == "v_readfirstlane_b32"
                    && matches!(&fl.fields, Fields::Valu(g)
                        if matches!(g.src.first(), Some(&Operand::Vector { reg, .. })
                            if fl.read(Reg::V(reg)) == lanes))
            })
    }

    fn is_mask(&self, v: Option<Value>) -> bool {
        v.is_some_and(|v| self.x.st.masks.contains_key(&v))
    }

    fn sop(&mut self, inst: &Inst) -> Result<(), Why> {
        let Fields::Sop { dst, src, imm } = &inst.fields else {
            unreachable!()
        };
        let name = inst.name();
        let scc = inst.write(Reg::Scc);
        let dst_code = match dst {
            Some(Operand::Scalar { code, .. }) => Some(*code),
            _ => None,
        };
        let lo = dst_code.and_then(|c| inst.write(Reg::S(c)));
        if inst.write(Reg::S(EXEC)).is_some() || self.is_mask(lo) {
            return Err(LANE_MASK);
        }
        if matches!(name, "s_setreg_imm32_b32" | "s_setreg_b32") {
            let Some(mode) = inst.write(Reg::ModeIeee) else { return Ok(()) };
            if !self.ieee.runtime.contains(&mode) {
                return Ok(());
            }
            let bits = imm.and_then(mode_bits).ok_or("a MODE operand")?;
            let shift = MODE_IEEE - bits.start;
            let src = src.first().ok_or("a missing MODE operand")?;
            let bit = if let Operand::Literal(value) = src {
                self.s.m.i32(value >> shift & 1)
            } else {
                let value = self.operand(inst, src)?;
                let shifted = if shift == 0 {
                    value
                } else {
                    let shift = self.s.m.i32(u32::from(shift));
                    self.s.m.bin(self.cur, Bin::LShr, value, shift)
                };
                let one = self.s.m.i32(1);
                self.s.m.bin(self.cur, Bin::And, shifted, one)
            };
            self.set(Some(mode), Val::I32(bit));
            return Ok(());
        }
        if name == "s_getreg_b32" && inst.read(Reg::ModeIeee).is_some() {
            if lo.is_none_or(|value| !self.readers.has_read(value)) {
                return Ok(());
            }
            let mode = self.ieee_mode_value(inst)?;
            self.set(lo, Val::I32(mode));
            return Ok(());
        }
        if matches!(name, "s_swappc_b64" | "s_version") || name.starts_with("s_waitcnt")
        {
            // s_swappc_b64 is the vertex fetch call, whose results arrive as inputs.
            return Err("a register the emitter does not model");
        }
        if name == "s_getpc_b64" {
            // The address of the next instruction is no number the host has: tables in
            // the code are read by their tracked address. As a number the counter is
            // that instruction's offset in the code, so an address paths join before
            // one load is the byte in the code, whichever table each path took
            // (resource tracking gives such a join as the computed term, with no base).
            let z = self.s.m.i32(0);
            let at = self.s.m.i32(inst.machine.offset as u32 + 4);
            let hi = dst_code.and_then(|c| inst.write(Reg::S(c + 1)));
            self.set(lo, Val::I32(at));
            self.set(hi, Val::I32(z));
            return Ok(());
        }
        let c = self.cur;
        let src32 = |l: &mut Self, k: usize| -> Result<V, Why> {
            // SOPK arithmetic reads its destination as the first source.
            if k == 0 && matches!(name, "s_addk_i32" | "s_mulk_i32") {
                let d = dst.as_ref().ok_or("a missing operand")?;
                return l.operand(inst, d);
            }
            let op = src.get(k).ok_or("a missing operand")?;
            l.operand(inst, op)
        };
        let sext16 = |l: &mut Self| l.s.m.i32(i32::from(imm.unwrap_or(0) as i16) as u32);
        // Dword `h` of 64-bit source `k` (inline integers sign-extend, inline
        // floats are doubles: [`inline64`]).
        let half = |l: &mut Self, k: usize, h: u8| -> Result<V, Why> {
            match src.get(k) {
                Some(&Operand::Scalar { code, .. }) if code != NULL => {
                    let v = inst.read(Reg::S(code + h)).ok_or("an unread operand")?;
                    l.i32_of(v)
                }
                Some(&Operand::Const(k)) if inline64(k).is_some() => {
                    let x = inline64(k).expect("checked");
                    Ok(l.s.m.i32((x >> (32 * u32::from(h))) as u32))
                }
                Some(op) if h == 0 => l.operand(inst, op),
                _ => Ok(l.s.m.i32(0)),
            }
        };
        if let Some(op) = name.strip_prefix("s_bitcmp") {
            // SCC is whether bit src1 (mod 32, or mod 64 for the 64-bit form)
            // of src0 is clear (bitcmp0) or set (bitcmp1).
            let (bit, k31) = (src32(self, 1)?, self.s.m.i32(31));
            let idx = self.s.m.bin(c, Bin::And, bit, k31);
            let word = if op.ends_with("_b64") {
                let (a, b) = (half(self, 0, 0)?, half(self, 0, 1)?);
                let k32 = self.s.m.i32(32);
                let upper = self.s.m.bin(c, Bin::And, bit, k32);
                let z = self.s.m.i32(0);
                let upper = self.s.m.cmp(c, pred::NE, upper, z);
                self.s.m.select(c, upper, b, a)
            } else {
                src32(self, 0)?
            };
            let shifted = self.s.m.bin(c, Bin::LShr, word, idx);
            let one = self.s.m.i32(1);
            let tested = self.s.m.bin(c, Bin::And, shifted, one);
            let want = self.s.m.i32(u32::from(op.starts_with('1')));
            let r = self.s.m.cmp(c, pred::EQ, tested, want);
            self.set(scc, Val::Bit(r));
            return Ok(());
        }
        if let Some(op) = name.strip_prefix("s_cmp_").filter(|o| o.ends_with("_u64")) {
            // eq and lg only: both dwords.
            let mut r = None;
            for h in 0..2 {
                let (a, b) = (half(self, 0, h)?, half(self, 1, h)?);
                let e = self.s.m.cmp(c, pred::EQ, a, b);
                r = Some(match r {
                    Some(x) => self.s.m.bin(c, Bin::And, x, e),
                    None => e,
                });
            }
            let mut r = r.expect("two dwords");
            if op.starts_with("lg") {
                let t = self.s.m.bool(true);
                r = self.s.m.bin(c, Bin::Xor, r, t);
            }
            self.set(scc, Val::Bit(r));
            return Ok(());
        }
        if let Some(op) = name.strip_prefix("s_cmp_").or(name.strip_prefix("s_cmpk_")) {
            let (a, b) = if name.starts_with("s_cmpk_") {
                let b = if op.ends_with("_i32") {
                    sext16(self)
                } else {
                    self.s.m.i32(u32::from(imm.unwrap_or(0)))
                };
                (src32(self, 0)?, b)
            } else {
                if op.ends_with("64") {
                    return Err("a 64-bit scalar compare");
                }
                (src32(self, 0)?, src32(self, 1)?)
            };
            let signed = op.ends_with("_i32");
            let p = match &op[..2] {
                "eq" => pred::EQ,
                "lg" => pred::NE,
                "gt" if signed => pred::SGT,
                "ge" if signed => pred::SGE,
                "lt" if signed => pred::SLT,
                "le" if signed => pred::SLE,
                "gt" => pred::IUGT,
                "ge" => pred::IUGE,
                "lt" => pred::IULT,
                "le" => pred::IULE,
                _ => return Err("a scalar compare"),
            };
            let r = self.s.m.cmp(c, p, a, b);
            self.set(scc, Val::Bit(r));
            return Ok(());
        }
        let wide = name.ends_with("_b64") || name.ends_with("_u64") || name.ends_with("_i64");
        if wide {
            let hi = dst_code.and_then(|c| inst.write(Reg::S(c + 1)));
            let nonzero = |l: &mut Self, a: V, b: V| {
                let o = l.s.m.bin(c, Bin::Or, a, b);
                let z = l.s.m.i32(0);
                l.s.m.cmp(c, pred::NE, o, z)
            };
            return match name {
                "s_bcnt0_i32_b64" | "s_bcnt1_i32_b64" => {
                    let (a, b) = (half(self, 0, 0)?, half(self, 0, 1)?);
                    let i32t = self.s.t.i32;
                    let na = self
                        .s
                        .op(c, "unaryBits.i32", Attr::ReadNone, i32t, 31, &[a]);
                    let nb = self
                        .s
                        .op(c, "unaryBits.i32", Attr::ReadNone, i32t, 31, &[b]);
                    let ones = self.s.m.bin(c, Bin::Add, na, nb);
                    let r = if name == "s_bcnt0_i32_b64" {
                        let width = self.s.m.i32(64);
                        self.s.m.bin(c, Bin::Sub, width, ones)
                    } else {
                        ones
                    };
                    self.set(lo, Val::I32(r));
                    let z = self.s.m.i32(0);
                    let s = self.s.m.cmp(c, pred::NE, r, z);
                    self.set(scc, Val::Bit(s));
                    Ok(())
                }
                "s_ff1_i32_b64" => {
                    // The lowest set bit; -1 for none (as DXIL's first bit low).
                    let (a, b) = (half(self, 0, 0)?, half(self, 0, 1)?);
                    let i32t = self.s.t.i32;
                    let fa = self
                        .s
                        .op(c, "unaryBits.i32", Attr::ReadNone, i32t, 32, &[a]);
                    let fb = self
                        .s
                        .op(c, "unaryBits.i32", Attr::ReadNone, i32t, 32, &[b]);
                    let (z, k32) = (self.s.m.i32(0), self.s.m.i32(32));
                    let fb32 = self.s.m.bin(c, Bin::Add, fb, k32);
                    let none = self.s.m.cmp(c, pred::EQ, b, z);
                    let fb = self.s.m.select(c, none, fb, fb32);
                    let low = self.s.m.cmp(c, pred::NE, a, z);
                    let r = self.s.m.select(c, low, fa, fb);
                    self.set(lo, Val::I32(r));
                    Ok(())
                }
                "s_and_b64" | "s_or_b64" | "s_xor_b64" | "s_andn2_b64" | "s_orn2_b64"
                | "s_nand_b64" | "s_nor_b64" | "s_xnor_b64" | "s_not_b64" => {
                    let ones = self.s.m.i32(u32::MAX);
                    let mut r = Vec::new();
                    for h in 0..2u8 {
                        let a = half(self, 0, h)?;
                        let x = if name == "s_not_b64" {
                            self.s.m.bin(c, Bin::Xor, a, ones)
                        } else {
                            let mut b = half(self, 1, h)?;
                            if name.contains("n2") {
                                b = self.s.m.bin(c, Bin::Xor, b, ones);
                            }
                            let op = match &name[2..5] {
                                "and" | "nan" => Bin::And,
                                "or_" | "orn" | "nor" => Bin::Or,
                                _ => Bin::Xor,
                            };
                            let x = self.s.m.bin(c, op, a, b);
                            if matches!(name, "s_nand_b64" | "s_nor_b64" | "s_xnor_b64") {
                                self.s.m.bin(c, Bin::Xor, x, ones)
                            } else {
                                x
                            }
                        };
                        r.push(x);
                    }
                    self.set(lo, Val::I32(r[0]));
                    self.set(hi, Val::I32(r[1]));
                    let s = nonzero(self, r[0], r[1]);
                    self.set(scc, Val::Bit(s));
                    Ok(())
                }
                "s_lshl_b64" | "s_lshr_b64" | "s_ashr_i64" => {
                    let (a, b) = (half(self, 0, 0)?, half(self, 0, 1)?);
                    let n = src32(self, 1)?;
                    let i64t = self.s.m.int(64);
                    self.s.flags |= flags::INT64;
                    let a = self.s.m.cast(c, Cast::ZExt, a, i64t);
                    let b = self.s.m.cast(c, Cast::ZExt, b, i64t);
                    let k32 = self.s.m.int_const(i64t, 32);
                    let b = self.s.m.bin(c, Bin::Shl, b, k32);
                    let x = self.s.m.bin(c, Bin::Or, a, b);
                    let k63 = self.s.m.i32(63);
                    let n = self.s.m.bin(c, Bin::And, n, k63);
                    let n = self.s.m.cast(c, Cast::ZExt, n, i64t);
                    let op = match name {
                        "s_lshl_b64" => Bin::Shl,
                        "s_lshr_b64" => Bin::LShr,
                        _ => Bin::AShr,
                    };
                    let r = self.s.m.bin(c, op, x, n);
                    let rl = self.s.m.cast(c, Cast::Trunc, r, self.s.t.i32);
                    let rh = self.s.m.bin(c, Bin::LShr, r, k32);
                    let rh = self.s.m.cast(c, Cast::Trunc, rh, self.s.t.i32);
                    self.set(lo, Val::I32(rl));
                    self.set(hi, Val::I32(rh));
                    let s = nonzero(self, rl, rh);
                    self.set(scc, Val::Bit(s));
                    Ok(())
                }
                "s_mov_b64" => {
                    // Each half by itself: two numbers that travel as a pair (two scalars
                    // parked in neighbouring VGPR lanes, say) need not both have a value.
                    for (h, v) in [(0, lo), (1, hi)] {
                        let val = match half(self, 0, h) {
                            Ok(a) => Val::I32(a),
                            Err(why) => Val::Missing(why),
                        };
                        self.set(v, val);
                    }
                    Ok(())
                }
                "s_cselect_b64" => {
                    let cond = self.scc_in(inst)?;
                    for (h, v) in [(0, lo), (1, hi)] {
                        let (a, b) = (half(self, 0, h)?, half(self, 1, h)?);
                        let r = self.s.m.select(c, cond, a, b);
                        self.set(v, Val::I32(r));
                    }
                    Ok(())
                }
                _ => Err(name),
            };
        }
        let m = &mut self.s.m;
        let _ = m;
        let (r, carry): (V, Option<V>) = match name {
            "s_mov_b32" => (src32(self, 0)?, None),
            "s_movk_i32" => (sext16(self), None),
            "s_cselect_b32" => {
                let cond = self.scc_in(inst)?;
                let (a, b) = (src32(self, 0)?, src32(self, 1)?);
                (self.s.m.select(c, cond, a, b), None)
            }
            "s_sext_i32_i8" | "s_sext_i32_i16" => {
                let a = src32(self, 0)?;
                let sel = if name == "s_sext_i32_i8" { 0 } else { 4 };
                (self.select_bits(a, sel, true), None)
            }
            "s_brev_b32" => {
                let a = src32(self, 0)?;
                let r = self
                    .s
                    .op(c, "unary.i32", Attr::ReadNone, self.s.t.i32, 30, &[a]);
                (r, None)
            }
            "s_not_b32" => {
                let a = src32(self, 0)?;
                let ones = self.s.m.i32(u32::MAX);
                (self.s.m.bin(c, Bin::Xor, a, ones), None)
            }
            "s_add_u32" | "s_add_i32" | "s_addk_i32" => {
                let a = src32(self, 0)?;
                let b = if name == "s_addk_i32" {
                    sext16(self)
                } else {
                    src32(self, 1)?
                };
                let r = self.s.m.bin(c, Bin::Add, a, b);
                let carry = if name == "s_add_u32" {
                    self.s.m.cmp(c, pred::IULT, r, a)
                } else {
                    // Signed overflow: both operands' signs differ from the result's.
                    let x = self.s.m.bin(c, Bin::Xor, a, r);
                    let y = self.s.m.bin(c, Bin::Xor, b, r);
                    self.sign_set(c, x, y)
                };
                (r, Some(carry))
            }
            "s_sub_u32" | "s_sub_i32" => {
                let (a, b) = (src32(self, 0)?, src32(self, 1)?);
                let r = self.s.m.bin(c, Bin::Sub, a, b);
                let carry = if name == "s_sub_u32" {
                    self.s.m.cmp(c, pred::IULT, a, b)
                } else {
                    // Signed overflow: the operands' signs differ and the
                    // result's differs from the first's.
                    let x = self.s.m.bin(c, Bin::Xor, a, b);
                    let y = self.s.m.bin(c, Bin::Xor, a, r);
                    self.sign_set(c, x, y)
                };
                (r, Some(carry))
            }
            "s_addc_u32" | "s_subb_u32" => {
                let (a, b) = (src32(self, 0)?, src32(self, 1)?);
                let cin = self.scc_in(inst)?;
                let (r, carry) = self.add_sub_carry(c, name == "s_addc_u32", a, b, Some(cin));
                (r, Some(carry))
            }
            "s_mul_i32" | "s_mulk_i32" => {
                let a = src32(self, 0)?;
                let b = if name == "s_mulk_i32" {
                    sext16(self)
                } else {
                    src32(self, 1)?
                };
                (self.s.m.bin(c, Bin::Mul, a, b), None)
            }
            "s_mul_hi_u32" | "s_mul_hi_i32" => {
                let (a, b) = (src32(self, 0)?, src32(self, 1)?);
                (self.mul_hi(a, b, name.ends_with("i32")), None)
            }
            "s_flbit_i32_b32" | "s_flbit_i32" => {
                // The first bit from the top (differing from the sign for
                // the signed form), -1 for none: DXIL's first-bit-high.
                let a = src32(self, 0)?;
                let op = if name == "s_flbit_i32_b32" { 33 } else { 34 };
                let r = self
                    .s
                    .op(c, "unaryBits.i32", Attr::ReadNone, self.s.t.i32, op, &[a]);
                (r, None)
            }
            "s_bcnt0_i32_b32" => {
                let a = src32(self, 0)?;
                let ones = self
                    .s
                    .op(c, "unaryBits.i32", Attr::ReadNone, self.s.t.i32, 31, &[a]);
                let width = self.s.m.i32(32);
                (self.s.m.bin(c, Bin::Sub, width, ones), None)
            }
            "s_ff1_i32_b32" | "s_bcnt1_i32_b32" => {
                // First set bit (-1 for zero, as DXIL's), or the bit count.
                let a = src32(self, 0)?;
                let op = if name == "s_ff1_i32_b32" { 32 } else { 31 };
                let r = self
                    .s
                    .op(c, "unaryBits.i32", Attr::ReadNone, self.s.t.i32, op, &[a]);
                (r, None)
            }
            "s_bfe_u32" | "s_bfe_i32" => {
                // src1: offset in bits 0-4, width in bits 16-22.
                let (a, b) = (src32(self, 0)?, src32(self, 1)?);
                let (k16, k127) = (self.s.m.i32(16), self.s.m.i32(0x7F));
                let w = self.s.m.bin(c, Bin::LShr, b, k16);
                let w = self.s.m.bin(c, Bin::And, w, k127);
                (self.bfe(a, b, w, name == "s_bfe_i32"), None)
            }
            "s_and_b32" | "s_or_b32" | "s_xor_b32" | "s_andn2_b32" | "s_orn2_b32"
            | "s_nand_b32" | "s_nor_b32" | "s_xnor_b32" => {
                let (a, mut b) = (src32(self, 0)?, src32(self, 1)?);
                let ones = self.s.m.i32(u32::MAX);
                if name.contains("n2") {
                    b = self.s.m.bin(c, Bin::Xor, b, ones);
                }
                let op = match &name[2..5] {
                    "and" | "nan" => Bin::And,
                    "or_" | "orn" | "nor" => Bin::Or,
                    _ => Bin::Xor,
                };
                let mut r = self.s.m.bin(c, op, a, b);
                if matches!(name, "s_nand_b32" | "s_nor_b32" | "s_xnor_b32") {
                    r = self.s.m.bin(c, Bin::Xor, r, ones);
                }
                (r, None)
            }
            "s_lshl_b32" | "s_lshr_b32" | "s_ashr_i32" => {
                let (a, b) = (src32(self, 0)?, src32(self, 1)?);
                let k31 = self.s.m.i32(31);
                let b = self.s.m.bin(c, Bin::And, b, k31);
                let op = match name {
                    "s_lshl_b32" => Bin::Shl,
                    "s_lshr_b32" => Bin::LShr,
                    _ => Bin::AShr,
                };
                (self.s.m.bin(c, op, a, b), None)
            }
            "s_lshl1_add_u32" | "s_lshl2_add_u32" | "s_lshl3_add_u32" | "s_lshl4_add_u32" => {
                let (a, b) = (src32(self, 0)?, src32(self, 1)?);
                let shift = u32::from(name.as_bytes()[6] - b'0');
                let k = self.s.m.i32(shift);
                let t = self.s.m.bin(c, Bin::Shl, a, k);
                let r = self.s.m.bin(c, Bin::Add, t, b);
                // SCC is the 32-bit unsigned carry-out of `(a << shift) + b`:
                // either non-zero bits were shifted out of `a`, or `t + b` wrapped.
                let hi_shift = self.s.m.i32(32 - shift);
                let hi = self.s.m.bin(c, Bin::LShr, a, hi_shift);
                let z = self.s.m.i32(0);
                let shift_ov = self.s.m.cmp(c, pred::NE, hi, z);
                let add_ov = self.s.m.cmp(c, pred::IULT, r, t);
                let carry = self.s.m.bin(c, Bin::Or, shift_ov, add_ov);
                (r, Some(carry))
            }
            "s_min_u32" | "s_max_u32" | "s_min_i32" | "s_max_i32" => {
                let (a, b) = (src32(self, 0)?, src32(self, 1)?);
                let p = match name {
                    "s_min_u32" => pred::IULT,
                    "s_max_u32" => pred::IUGT,
                    "s_min_i32" => pred::SLT,
                    _ => pred::SGT,
                };
                let t = self.s.m.cmp(c, p, a, b);
                // SCC is 1 iff src0 won the comparison (`src0 < src1` or `src0 > src1`).
                (self.s.m.select(c, t, a, b), Some(t))
            }
            "s_abs_i32" => {
                let a = src32(self, 0)?;
                let z = self.s.m.i32(0);
                let neg = self.s.m.cmp(c, pred::SLT, a, z);
                let n = self.s.m.bin(c, Bin::Sub, z, a);
                (self.s.m.select(c, neg, n, a), None)
            }
            "s_bitset0_b32" | "s_bitset1_b32" => {
                // Sets (clears) bit src[4:0] of the destination it reads.
                let old = self.operand(inst, dst.as_ref().ok_or("a missing operand")?)?;
                let a = src32(self, 0)?;
                let (k31, one) = (self.s.m.i32(31), self.s.m.i32(1));
                let a = self.s.m.bin(c, Bin::And, a, k31);
                let bit = self.s.m.bin(c, Bin::Shl, one, a);
                if name == "s_bitset1_b32" {
                    (self.s.m.bin(c, Bin::Or, old, bit), None)
                } else {
                    let ones = self.s.m.i32(u32::MAX);
                    let nb = self.s.m.bin(c, Bin::Xor, bit, ones);
                    (self.s.m.bin(c, Bin::And, old, nb), None)
                }
            }
            "s_bfm_b32" => {
                let (a, b) = (src32(self, 0)?, src32(self, 1)?);
                let k31 = self.s.m.i32(31);
                let one = self.s.m.i32(1);
                let a = self.s.m.bin(c, Bin::And, a, k31);
                let b = self.s.m.bin(c, Bin::And, b, k31);
                let m = self.s.m.bin(c, Bin::Shl, one, a);
                let m = self.s.m.bin(c, Bin::Sub, m, one);
                (self.s.m.bin(c, Bin::Shl, m, b), None)
            }
            _ => return Err(name),
        };
        self.set(lo, Val::I32(r));
        if let Some(scc) = scc {
            let val = match carry {
                Some(k) => Val::Bit(k),
                None if matches!(
                    name,
                    "s_mov_b32"
                        | "s_movk_i32"
                        | "s_cselect_b32"
                        | "s_brev_b32"
                        | "s_mul_i32"
                        | "s_mulk_i32"
                ) =>
                {
                    return Ok(());
                }
                None => {
                    let z = self.s.m.i32(0);
                    Val::Bit(self.s.m.cmp(c, pred::NE, r, z))
                }
            };
            self.vals.insert(scc, val);
        }
        Ok(())
    }

    /// Whether the sign bit of `x & y` is set: the signed overflow test of
    /// `s_add_i32` and `s_sub_i32`, given the operand and result signs XORed.
    fn sign_set(&mut self, c: usize, x: V, y: V) -> V {
        let t = self.s.m.bin(c, Bin::And, x, y);
        let z = self.s.m.i32(0);
        self.s.m.cmp(c, pred::SLT, t, z)
    }

    /// `a + b (+ cin)` or `a - b (- cin)` with the carry (borrow) out, as the
    /// scalar and vector add-with-carry instructions set it.
    fn add_sub_carry(&mut self, c: usize, add: bool, a: V, b: V, cin: Option<V>) -> (V, V) {
        let op = if add { Bin::Add } else { Bin::Sub };
        let mut r = self.s.m.bin(c, op, a, b);
        // Without a carry in: a + b wraps below a; a - b borrows when a < b.
        let mut carry = if add {
            self.s.m.cmp(c, pred::IULT, r, a)
        } else {
            self.s.m.cmp(c, pred::IULT, a, b)
        };
        if let Some(cin) = cin {
            let one = self.s.m.cast(c, Cast::ZExt, cin, self.s.t.i32);
            let t = r;
            r = self.s.m.bin(c, op, t, one);
            // The carry in carries on when the partial result is all ones
            // (add) or zero (sub).
            let edge = self.s.m.i32(if add { u32::MAX } else { 0 });
            let at_edge = self.s.m.cmp(c, pred::EQ, t, edge);
            let more = self.s.m.bin(c, Bin::And, cin, at_edge);
            carry = self.s.m.bin(c, Bin::Or, carry, more);
        }
        (r, carry)
    }

    fn scc_in(&mut self, inst: &Inst) -> Result<V, Why> {
        let v = inst.read(Reg::Scc).ok_or("an unread SCC")?;
        match self.get(v)? {
            Val::Bit(x) => Ok(x),
            _ => Err("SCC without a value"),
        }
    }

    fn smem(&mut self, inst: &Inst, site: Site) -> Result<(), Why> {
        let Fields::Smem {
            data,
            offset,
            soffset,
            ..
        } = &inst.fields
        else {
            unreachable!()
        };
        let name = inst.name();
        if let Some(a) = self.scalar.get(&site).copied().filter(|a| a.param == CODE) {
            return self.code_smem(inst, a);
        }
        if self.scalar.get(&site).is_some_and(|a| a.param == MEMORY) {
            return self.memory_smem(inst);
        }
        let Some(rest) = name.strip_prefix("s_buffer_load_dword") else {
            return self.descriptor_data(inst, site);
        };
        let count = match rest {
            "" => 1,
            "x2" => 2,
            "x4" => 4,
            "x8" => 8,
            "x16" => 16,
            _ => return Err("a scalar buffer load"),
        };
        let Some(Operand::Scalar { code, .. }) = *data else {
            return Err("a scalar buffer load");
        };
        let src = self
            .descriptors
            .get(&(site, false))
            .copied()
            .ok_or("an untracked descriptor")?;
        let kind = self.used_kind(src);
        let c = self.cur;
        let (base, extra, root_bias) = self.built_offset(src)?;
        let offset = &((*offset as u32).wrapping_add(base) as i32);
        let mut addr = self.s.m.i32(*offset as u32);
        if let Some(x) = extra {
            addr = self.s.m.bin(c, Bin::Add, addr, x);
        }
        if !matches!(soffset, Operand::Scalar { code: NULL, .. }) {
            let so = self.operand(inst, soffset)?;
            addr = self.s.m.bin(c, Bin::Add, addr, so);
        }
        if matches!(src, Source::Built { address, .. } if address.param == CODE) {
            // A descriptor built around a table in the code.
            for k in 0..count {
                let off = self.s.m.i32(4 * k);
                let a = self.s.m.bin(c, Bin::Add, addr, off);
                let x = self.code_dword(a)?;
                self.write(inst, Reg::S(code + k as u8), x, None);
            }
            return Ok(());
        }
        // A buffer the program picks from the view heap by an index it
        // computes (`ResourceHeap`) has no used-resource entry, and the
        // heap holds a buffer view there, not a constant buffer: read as
        // raw bytes, as a table's SRV is below. Read as a constant buffer
        // (the host's validation: "Descriptor Type in Heap: SRV, Register
        // Type: CBV", heap index 17) the loads gave nothing:
        // the title's meshlet culling (BatchCullMeshlets,
        // BatchCullPreSkinnedMeshlets, BatchCullBatchCSMeshlets) reads its
        // batch records, mesh headers and instance transforms this way, so
        // it passed no meshlet and every indirect mesh draw ran empty.
        // The host's table of strides by heap slot tells a buffer view
        // (not 0) from anything else, which is still read as a constant
        // buffer; only the load that fits the slot runs.
        let picked = match kind {
            None => self.slot_stride(src)?,
            Some(_) => None,
        };
        if let Some(stride) = picked {
            let zero = self.s.m.i32(0);
            let is_buffer = self.s.m.cmp(self.cur, pred::NE, stride, zero);
            let at = self.begin_guarded(Some(is_buffer));
            let h = self.handle(site, src, false, (11, 0))?;
            // The bytes the host's raw view begins early by (`view_shift`).
            let shift = self.view_shift_bounded(src, true)?;
            let raw: Vec<(V, V)> = self
                .raw_buffer_load_dwords(h, addr, shift, None, count)
                .into_iter()
                .map(|x| (x, zero))
                .collect();
            let raw = self.end_guarded(at, &raw);
            let other = self.s.m.cmp(self.cur, pred::EQ, stride, zero);
            let at = self.begin_guarded(Some(other));
            let h = self.handle(site, src, false, (13, 0x1_0000))?;
            let mut both = Vec::new();
            for (k, &r) in raw.iter().enumerate() {
                let b = self.cur;
                let off = self.s.m.i32(4 * k as u32);
                let a = self.s.m.bin(b, Bin::Add, addr, off);
                let x = self.cbuffer_dword(h, a);
                both.push((x, r));
            }
            let both = self.end_guarded(at, &both);
            for (k, x) in both.into_iter().enumerate() {
                self.write(inst, Reg::S(code + k as u8), x, None);
            }
            return Ok(());
        }
        if matches!(kind, Some(u) if u.kind == ResourceType::Srv) {
            // The console's range check gives zero for the bytes past the
            // title's view; the whole-heap form of a table entry
            // (`BYTES_IN_HEAP`) keeps the view's start but not its end. For
            // the programs `by_hash::BOUNDED_SCALAR_READS` names (the mirror
            // makeup's blur reads seven weight pairs, by a count from its
            // constants, from a view of two), a read at an offset the code
            // computes takes its entry as a slot alone: the host binds a raw
            // view with the title's bounds, and D3D12 gives zero past it, also
            // for single dwords of a wider load across its end. A read at an
            // offset fixed in the code keeps the heap form: such offsets lie
            // in the layout the title declared for the view. Every other
            // program keeps the heap form.
            if super::by_hash::current_lowering().bounded_scalar_reads
                && !matches!(addr, V::Const(_))
            {
                self.note_slot(src);
            }
            let h = self.handle(site, src, false, (11, 0))?;
            // The bytes the host's raw view begins early by (`view_shift`).
            let shift = self.view_shift_bounded(src, true)?;
            for (k, x) in self
                .raw_buffer_load_dwords(h, addr, shift, root_bias, count)
                .into_iter()
                .enumerate()
            {
                self.write(inst, Reg::S(code + k as u8), x, None);
            }
            return Ok(());
        }
        if let Some(bias) = root_bias {
            addr = self.s.m.bin(c, Bin::Add, addr, bias);
        }
        let constant = match addr {
            V::Const(_)
                if matches!(soffset, Operand::Scalar { code: NULL, .. })
                    && extra.is_none()
                    && root_bias.is_none() =>
            {
                Some(*offset as u32)
            }
            _ => None,
        };
        // A table's constant view: its bytes where they lie
        // ([`Self::table_constants`]).
        if let Some((h, at)) = self.table_constants(src)? {
            self.note_constants(src, constant.map(|base| base.saturating_add(4 * count)));
            match constant {
                Some(base) => {
                    let mut rows: HashMap<u32, V> = HashMap::new();
                    for k in 0..count {
                        let byte = base + 4 * k;
                        let row = match rows.get(&(byte >> 4)) {
                            Some(&r) => r,
                            None => {
                                let r = self.constants_row(h, at, byte >> 4);
                                rows.insert(byte >> 4, r);
                                r
                            }
                        };
                        let x = self.s.m.extract(c, row, (byte >> 2) & 3);
                        self.write(inst, Reg::S(code + k as u8), x, None);
                    }
                }
                None => {
                    for (k, x) in self
                        .constants_dwords(h, at, addr, count)
                        .into_iter()
                        .enumerate()
                    {
                        self.write(inst, Reg::S(code + k as u8), x, None);
                    }
                }
            }
            return Ok(());
        }
        let h = self.handle(site, src, false, (13, 0x1_0000))?;
        let mut rows: HashMap<u32, V> = HashMap::new();
        for k in 0..count {
            let x = match constant {
                Some(base) => {
                    let byte = base + 4 * k;
                    let row = match rows.get(&(byte >> 4)) {
                        Some(&r) => r,
                        None => {
                            let ri = self.s.m.i32(byte >> 4);
                            let r = self.s.op(
                                c,
                                "cbufferLoadLegacy.i32",
                                Attr::ReadOnly,
                                self.s.t.cbuf_ret,
                                59,
                                &[h, ri],
                            );
                            rows.insert(byte >> 4, r);
                            r
                        }
                    };
                    self.s.m.extract(c, row, (byte >> 2) & 3)
                }
                None => {
                    let off = self.s.m.i32(4 * k);
                    let a = self.s.m.bin(c, Bin::Add, addr, off);
                    self.cbuffer_dword(h, a)
                }
            };
            self.write(inst, Reg::S(code + k as u8), x, None);
        }
        Ok(())
    }

    /// A descriptor load (`s_load_dword*` from a table or heap) whose dwords
    /// the code also reads as numbers: the console compiler computes sizes
    /// from descriptor bits (an image's width, height, depth, levels; a
    /// buffer's record count) instead of querying them. Those fields are
    /// rebuilt from the host view's dimensions in the GFX10 layout (image
    /// dword 1 bits 30-31 and dword 2 bits 0-13 width - 1, dword 2 bits
    /// 14-29 height - 1, dword 3 identity swizzle, last level at 16, type at
    /// 28, dword 4 depth or layers - 1; buffer dword 2 the record count).
    // shortcut: the base level reads 0 (the host view starts at its own
    // level 0, so sizes the code shifts by it come out right) and the other
    // dwords (addresses, formats, tiling) have no host value: reading them
    // stops the program.
    fn descriptor_data(&mut self, inst: &Inst, site: Site) -> Result<(), Why> {
        const OTHER: Why = "a descriptor's address or format read as data";
        let Fields::Smem {
            data: Some(Operand::Scalar { code, .. }),
            ..
        } = inst.fields
        else {
            return Err("a scalar memory read as data");
        };
        let count = match inst.name().strip_prefix("s_load_dword") {
            Some("") => 1u32,
            Some("x2") => 2,
            Some("x4") => 4,
            Some("x8") => 8,
            Some("x16") => 16,
            _ => return Err("a scalar memory read as data"),
        };
        // How the program uses the descriptor tells the view's kind: an image or buffer
        // instruction before a scalar buffer load, which reads any buffer.
        let x = self.x;
        let loaded_uses = &self.readers.loaded_uses;
        let uses = |of: Site| loaded_uses.get(&of).into_iter().flatten().copied();
        let by_scalar_load = |u: &(Site, u8)| {
            matches!(x.p.blocks[u.0.0].insts[u.0.1].fields, Fields::Smem { .. })
        };
        let use_of = |of: Site| uses(of).find(|u| !by_scalar_load(u)).or_else(|| uses(of).next());
        // The console compiler loads a descriptor again wherever it needs it, and for a
        // size it reads the dwords of a load that nothing uses as a descriptor (a texture
        // picked from the heap by an index held per lane: one load for its width, one for
        // its base level, one for each read of the image). Another load of as many dwords
        // from the same address reads the same descriptor, so what uses that one tells
        // this one's kind. The handle is still made from this load's own operands, which
        // hold here.
        let address = self.scalar.get(&site).copied();
        let twin = || {
            let a = address?;
            let same = |s: Site| x.p.blocks[s.0].insts[s.1].name() == inst.name();
            x.res
                .scalar
                .iter()
                .filter(|(s, b)| *s != site && *b == a && same(*s))
                .find_map(|(s, _)| use_of(*s))
        };
        let use_at = use_of(site).or_else(twin);
        let (first, src, props, image, uav, used) = if let Some((at, first)) = use_at {
            let src = Source::Loaded { load: site, first };
            let used = self.used_kind(&src);
            let ui: &Inst = &self.x.p.blocks[at.0].insts[at.1];
            let un = ui.name();
            let uav = un.contains("store")
                || un.contains("atomic")
                || used.is_some_and(|u| u.kind == ResourceType::Uav);
            let u = if uav { 0x1000 } else { 0 };
            let (props, image) = match &ui.fields {
                // A ray-tracing structure in a buffer of the host: read raw.
                Fields::Image { .. } if un.starts_with("image_bvh") => ((11, 0), None),
                Fields::Image { dim, .. } => {
                    let kind = match dim {
                        0 => 1,
                        1 => 2,
                        2 => 4,
                        4 => 6,
                        5 => 7,
                        _ => return Err("an image dimension (cube or MSAA)"),
                    };
                    ((kind | u, 0x409), Some(kind))
                }
                Fields::Buffer { .. } => {
                    // Raw for every untyped access, as the use's handle is
                    // (`buffer`): the size below is the raw view's bytes
                    // over the entry's stride.
                    let props = if un.starts_with("buffer_load_format")
                        || un.starts_with("buffer_store_format")
                    {
                        // Unsigned integers where the use moves halves, as
                        // the use's handle is (`buffer`).
                        let halves = self.half_place(&src, ui).is_some();
                        (10 | u, if halves { 0x405 } else { 0x409 })
                    } else {
                        (11 | u, 0)
                    };
                    if used.is_some_and(|u| u.kind == ResourceType::Cbv) {
                        self.stale.extend(inst.writes.iter().map(|w| w.1));
                        return Err("a constant buffer's descriptor read as data");
                    }
                    (props, None)
                }
                // Read by scalar buffer loads alone: the raw view `smem` reads it through.
                Fields::Smem { .. } if used.is_some_and(|u| u.kind == ResourceType::Srv) => {
                    ((11, 0), None)
                }
                // A constant buffer: nothing of its descriptor is a number.
                Fields::Smem { .. } => {
                    self.stale.extend(inst.writes.iter().map(|w| w.1));
                    return Err("a constant buffer's descriptor read as data");
                }
                _ => return Err("a scalar memory read as data"),
            };
            (first, src, props, image, uav, used)
        } else if let Some(used) = self.counted_view(site, count) {
            // A buffer view the program only counts (`by_hash::COUNTED_VIEWS`): a raw view of
            // it, as a used one is read, whose size in bytes over the entry's stride is the
            // record count below. A null view has none, as the console's has none.
            let src = Source::Loaded {
                load: site,
                first: 0,
            };
            (0, src, (11, 0), None, false, Some(used))
        } else {
            // A descriptor kept per lane in VGPRs (`Resources::lane_copied`): the code only
            // copies its dwords and compares them, lane against first lane, and every load
            // that reaches those lanes reads one address. Each dword stands in as its place
            // in the table, so the lanes compare equal as they do on the console.
            if self.x.res.lane_copied.contains(&site)
                && let Some(a) = self.scalar.get(&site).copied()
            {
                for k in 0..count {
                    let x = self.s.m.i32(a.offset / 4 + k);
                    self.write(inst, Reg::S(code + k as u8), x, None);
                }
                return Ok(());
            }
            // A sampler's descriptor: no program reads its dwords as numbers, so where one
            // meets numbers at a join the register is dead on that path (`dead`), as a
            // descriptor's address or format is.
            let sampler = self.readers.sampler_loads.contains(&site);
            if sampler {
                self.stale.extend(inst.writes.iter().map(|w| w.1));
                return Err("a sampler's descriptor read as data");
            }
            // A buffer view the code only takes the address of, to walk
            // the memory behind it (a ray-tracing structure): the address
            // from the host, the other dwords have no value.
            if count <= 4
                && let Some((lo, hi)) = self.view_address(site)
            {
                for k in 0..count {
                    let reg = Reg::S(code + k as u8);
                    match k {
                        0 => self.write(inst, reg, lo, None),
                        1 => self.write(inst, reg, hi, None),
                        _ => {
                            if let Some(v) = inst.write(reg) {
                                self.vals.insert(v, Val::Missing(OTHER));
                                self.stale.insert(v);
                            }
                        }
                    }
                }
                return Ok(());
            }
            // An image the program only measures (it reads the size bits of a descriptor
            // nothing samples): eight dwords are an image descriptor, taken here as 2D. Only
            // for programs refused otherwise ([`with_measured_descriptors`]).
            // shortcut: a 3D or array image would report depth or layers 1.
            let src = Source::Loaded {
                load: site,
                first: 0,
            };
            let used = self.used_kind(&src);
            if !MEASURED.get() || count != 8 || used.is_some_and(|u| u.kind != ResourceType::Srv)
            {
                return Err(ONLY_DATA);
            }
            (0, src, (2, 0x409), Some(2), false, used)
        };
        // Every descriptor load comes through here, and most only hand the
        // descriptor to the instructions that read through it. Nothing is
        // asked of the view then: no handle of it, no measure, and its
        // entry stays what those instructions make of it.
        if !self.read_as_numbers(site, inst) {
            for w in &inst.writes {
                self.vals.insert(w.1, Val::Missing(OTHER));
                self.stale.insert(w.1);
            }
            return Ok(());
        }
        // Measured: the entry is a view of the host's with a size.
        self.note_slot(&src);
        let h = self.size_view_handle(site, first, &src, props, image.is_none())?;
        let c = self.cur;
        let i32t = self.s.t.i32;
        let dims = self.s.m.named_struct("dx.types.Dimensions", vec![i32t; 4]);
        let mip = if image.is_some() && !uav {
            self.s.m.i32(0)
        } else {
            self.s.m.undef(i32t)
        };
        let d = self
            .s
            .op(c, "getDimensions", Attr::ReadOnly, dims, 72, &[h, mip]);
        let field = |l: &mut Self, k: u32| l.s.m.extract(c, d, k);
        let words: Vec<(u32, V)> = match image {
            Some(kind) => {
                let one = self.s.m.i32(1);
                let w = field(self, 0);
                let (height, depth) = match kind {
                    1 => (one, one),
                    2 => (field(self, 1), one),
                    6 => (one, field(self, 1)),
                    _ => (field(self, 1), field(self, 2)),
                };
                let levels = if uav { one } else { field(self, 3) };
                let less = |l: &mut Self, x: V| l.s.m.bin(c, Bin::Sub, x, one);
                let (w, height, depth, levels) = (
                    less(self, w),
                    less(self, height),
                    less(self, depth),
                    less(self, levels),
                );
                let k = |l: &mut Self, v: u32| l.s.m.i32(v);
                let (k30, k2, k14, k16, mask) = (
                    k(self, 30),
                    k(self, 2),
                    k(self, 14),
                    k(self, 16),
                    k(self, 0x3FFF),
                );
                let d1 = self.s.m.bin(c, Bin::Shl, w, k30);
                let hi = self.s.m.bin(c, Bin::LShr, w, k2);
                let hi = self.s.m.bin(c, Bin::And, hi, mask);
                let ht = self.s.m.bin(c, Bin::Shl, height, k14);
                let d2 = self.s.m.bin(c, Bin::Or, hi, ht);
                let ty = [0, 8, 9, 0, 10, 0, 12, 13][kind as usize];
                let base = k(self, 0xFAC | ty << 28);
                let last = self.s.m.bin(c, Bin::Shl, levels, k16);
                let d3 = self.s.m.bin(c, Bin::Or, base, last);
                vec![(1, d1), (2, d2), (3, d3), (4, depth)]
            }
            None => {
                // A raw view counts bytes; the descriptor's record count is in elements.
                let mut n = field(self, 0);
                // Not the bytes the host's raw view begins early by
                // (`view_shift`; a null view counts none).
                if props.0 & 0xFF == 11
                    && let Some((shift, _)) = self.view_shift_bounded(&src, props == (11, 0))?
                {
                    let c = self.cur;
                    let i32t = self.s.t.i32;
                    let most = self.s.op(c, "binary.i32", Attr::ReadNone, i32t, 39, &[n, shift]);
                    n = self.s.m.bin(c, Bin::Sub, most, shift);
                }
                let c = self.cur;
                let stride = used.map_or(0, |u| u.stride);
                let n = if props.0 & 0xFF == 11 && stride > 1 {
                    let k = self.s.m.i32(stride);
                    self.s.m.bin(c, Bin::UDiv, n, k)
                } else {
                    n
                };
                let mut words = vec![(2, n)];
                // Its address too, where the code computes with it and the
                // host can tell it.
                let computed = (0..2u8).any(|k| {
                    inst.write(Reg::S(code + first + k))
                        .is_some_and(|v| self.computed_with(v, 6))
                });
                if first == 0
                    && computed
                    && let Some((lo, hi)) = self.view_address(site)
                {
                    words.extend([(0, lo), (1, hi)]);
                }
                words
            }
        };
        for k in 0..count {
            let rel = k.wrapping_sub(u32::from(first));
            match words.iter().find(|w| w.0 == rel) {
                Some(&(_, x)) => self.write(inst, Reg::S(code + k as u8), x, None),
                None => {
                    if let Some(v) = inst.write(Reg::S(code + k as u8)) {
                        self.vals.insert(v, Val::Missing(OTHER));
                        self.stale.insert(v);
                    }
                }
            }
        }
        Ok(())
    }

    /// `s_load_dword*` from the program's constant table.
    fn code_smem(&mut self, inst: &Inst, a: Address) -> Result<(), Why> {
        let Fields::Smem {
            data: Some(Operand::Scalar { code, .. }),
            ..
        } = inst.fields
        else {
            return Err("a scalar load");
        };
        let count = match inst.name().strip_prefix("s_load_dword") {
            Some("") => 1u32,
            Some("x2") => 2,
            Some("x4") => 4,
            Some("x8") => 8,
            Some("x16") => 16,
            _ => return Err("a scalar load from the code"),
        };
        let c = self.cur;
        let mut addr = self.s.m.i32(a.offset);
        if let Some(value) = a.dynamic {
            let mut d = self.i32_of(value)?;
            // A term held per lane reached the address through
            // `v_readfirstlane_b32`: the first lane's.
            let per_lane = self.def_block.get(&value).is_some_and(|&b| {
                let writes = |i: &Inst| i.writes.iter().any(|w| w.1 == value && matches!(w.0, Reg::V(_)));
                self.x.p.blocks[b].insts.iter().any(writes)
            });
            if per_lane {
                self.s.flags |= flags::WAVE_OPS;
                let i32t = self.s.t.i32;
                d = self.s.op(c, "waveReadLaneFirst.i32", Attr::NoUnwind, i32t, 118, &[d]);
            }
            addr = self.s.m.bin(c, Bin::Add, addr, d);
        }
        for k in 0..count {
            let off = self.s.m.i32(4 * k);
            let at = self.s.m.bin(c, Bin::Add, addr, off);
            let x = self.code_dword(at)?;
            self.write(inst, Reg::S(code + k as u8), x, None);
        }
        Ok(())
    }

    /// The dword at a computed byte address of a constant buffer.
    fn cbuffer_dword(&mut self, h: V, a: V) -> V {
        let c = self.cur;
        let four = self.s.m.i32(4);
        let ri = self.s.m.bin(c, Bin::LShr, a, four);
        let r = self.s.op(
            c,
            "cbufferLoadLegacy.i32",
            Attr::ReadOnly,
            self.s.t.cbuf_ret,
            59,
            &[h, ri],
        );
        let two = self.s.m.i32(2);
        let three = self.s.m.i32(3);
        let comp = self.s.m.bin(c, Bin::LShr, a, two);
        let comp = self.s.m.bin(c, Bin::And, comp, three);
        let mut x = self.s.m.extract(c, r, 0);
        for j in 1..4 {
            let e = self.s.m.extract(c, r, j);
            let jc = self.s.m.i32(j);
            let is = self.s.m.cmp(c, pred::EQ, comp, jc);
            x = self.s.m.select(c, is, e, x);
        }
        x
    }

    /// `channels` channels of the element at byte `off` of raw buffer `h`,
    /// converted from the GFX10 buffer format `format` as the hardware's
    /// typed loads do (channels past the format's read 0, 0, 0, 1).
    // shortcut: the descriptor's channel swizzle is taken as the identity
    // (it is for raw views and the descriptors code builds), elements of 4
    // bytes or more as dword-aligned. Normalized codes of up to 16 bits give
    // the nearest float ([`Self::norm_quotient_f32`]), not the host's quotient.
    fn format_load(
        &mut self,
        h: V,
        off: V,
        format: u8,
        channels: u32,
        proven_in_bounds: bool,
    ) -> Result<Vec<V>, Why> {
        let (bits, numeric) = buffer_format(format).ok_or("a buffer format")?;
        let c = self.cur;
        let total: u32 = bits.iter().sum();
        let load = |l: &mut Self, at: V, n: u32| -> Vec<V> {
            let mask = (1u8 << n) - 1;
            let r = l.s.raw_buffer_load_i32(c, h, at, mask, 4, proven_in_bounds);
            (0..n).map(|k| l.s.m.extract(c, r, k)).collect()
        };
        let words = if total < 32 {
            // A byte or half inside the dword that holds it.
            let (not3, three) = (self.s.m.i32(!3), self.s.m.i32(3));
            let at = self.s.m.bin(c, Bin::And, off, not3);
            let w = load(self, at, 1)[0];
            let byte = self.s.m.bin(c, Bin::And, off, three);
            let sh = self.s.m.bin(c, Bin::Shl, byte, three);
            vec![self.s.m.bin(c, Bin::LShr, w, sh)]
        } else {
            load(self, off, total / 32)
        };
        let float = |l: &mut Self, f: V| l.as_int(f);
        let mut out = Vec::new();
        let mut at = 0;
        for &w in bits {
            let word = words[(at / 32) as usize];
            let field = if w == 32 {
                word
            } else {
                let sh = self.s.m.i32(at % 32);
                let t = self.s.m.bin(c, Bin::LShr, word, sh);
                let m = self.s.m.i32((1 << w) - 1);
                self.s.m.bin(c, Bin::And, t, m)
            };
            at += w;
            // Sign-extended from the field's top bit.
            let signed = |l: &mut Self| {
                if w == 32 {
                    return field;
                }
                let k = l.s.m.i32(32 - w);
                let t = l.s.m.bin(c, Bin::Shl, field, k);
                l.s.m.bin(c, Bin::AShr, t, k)
            };
            let f32t = self.s.t.f32;
            // A normalized format's ends are exactly 1.0 and -1.0, and every
            // code between gives the float nearest its quotient, as the
            // console's buffer unit converts it: the host's division is not
            // exact (AMD gave some codes one ulp off), and titles truncate
            // `x * (2^n - 1)` back to the code (a material index in a vertex
            // colour's alpha). (VIctory da82e444, by cool_fox 9a6c829d6.)
            let x = match numeric {
                Numeric::Unorm => {
                    let top = (1u64 << w) - 1;
                    let f = self.s.m.cast(c, Cast::UiToFp, field, f32t);
                    let q = if w <= 16 {
                        self.norm_quotient_f32(f, w)
                    } else {
                        let max = self.s.m.f32((top as f32).to_bits());
                        self.s.m.bin(c, Bin::SDiv, f, max)
                    };
                    let (high, one) = (self.s.m.i32(top as u32), self.s.m.f32(1.0f32.to_bits()));
                    let at_top = self.s.m.cmp(c, pred::EQ, field, high);
                    let q = self.s.m.select(c, at_top, one, q);
                    float(self, q)
                }
                Numeric::Snorm => {
                    let s = signed(self);
                    let top = (1u32 << (w - 1)) - 1;
                    let f = self.s.m.cast(c, Cast::SiToFp, s, f32t);
                    let q = if w <= 17 {
                        self.norm_quotient_f32(f, w - 1)
                    } else {
                        let max = self.s.m.f32((top as f32).to_bits());
                        self.s.m.bin(c, Bin::SDiv, f, max)
                    };
                    // The lowest value is -1.0 too, as is the one above it.
                    let (high, one) = (self.s.m.i32(top), self.s.m.f32(1.0f32.to_bits()));
                    let at_top = self.s.m.cmp(c, pred::SGE, s, high);
                    let q = self.s.m.select(c, at_top, one, q);
                    let low = self.s.m.i32(top.wrapping_neg());
                    let minus_one = self.s.m.f32((-1.0f32).to_bits());
                    let at_bottom = self.s.m.cmp(c, pred::SLE, s, low);
                    let q = self.s.m.select(c, at_bottom, minus_one, q);
                    float(self, q)
                }
                Numeric::Uscaled => {
                    let f = self.s.m.cast(c, Cast::UiToFp, field, f32t);
                    float(self, f)
                }
                Numeric::Sscaled => {
                    let s = signed(self);
                    let f = self.s.m.cast(c, Cast::SiToFp, s, f32t);
                    float(self, f)
                }
                Numeric::Uint => field,
                Numeric::Sint => signed(self),
                Numeric::Float if w == 32 => field,
                Numeric::Float => {
                    let h = match half_shift(w) {
                        0 => field,
                        k => {
                            let sh = self.s.m.i32(k);
                            self.s.m.bin(c, Bin::Shl, field, sh)
                        }
                    };
                    let f = self
                        .s
                        .op(c, "legacyF16ToF32", Attr::ReadNone, f32t, 131, &[h]);
                    float(self, f)
                }
            };
            out.push(x);
        }
        let one = match numeric {
            Numeric::Uint | Numeric::Sint => 1,
            _ => 1.0f32.to_bits(),
        };
        for k in out.len() as u32..channels {
            out.push(self.s.m.i32(if k == 3 { one } else { 0 }));
        }
        out.truncate(channels as usize);
        Ok(out)
    }

    /// The f32 nearest to `fa / (2^w - 1)` for `w <= 16` and integer `|fa| < 2^w`,
    /// using an exact-product split `FMad(fa, hi, fa * lo)` (no fast-math flags):
    /// `hi` drops the low `w` mantissa bits of `1 / d`, so `fa * hi` has at most
    /// `w + (24 - w) = 24` significand bits and is exact (0 rounding error),
    /// yielding 0-bit error across all 131,068 codes of `w = 2..=16` on both
    /// fused FMA and unfused mul+add hardware (`norm_quotient_tests`).
    fn norm_quotient_f32(&mut self, fa: V, w: u32) -> V {
        if w <= 1 {
            return fa;
        }
        let c = self.cur;
        let (hi_bits, lo_bits) = norm_quotient_consts(w);
        let hi = self.s.m.f32(hi_bits);
        let lo = self.s.m.f32(lo_bits);
        let corr = self.s.m.bin(c, Bin::Mul, fa, lo);
        self.fmad(fa, hi, corr)
    }

    /// The byte offset a buffer descriptor built around a root descriptor adds
    /// (constant part, console dynamic part, and host `USER_VIEW_BIAS` <= 15);
    /// none for other descriptors.
    fn built_offset(&mut self, src: &Source) -> Result<(u32, Option<V>, Option<V>), Why> {
        match src {
            Source::Built { address, .. } => {
                let dynamic = match address.dynamic {
                    Some(v) => Some(self.i32_of(v)?),
                    None => None,
                };
                let bias = self.root_bias(address.param);
                Ok((address.offset, dynamic, bias))
            }
            _ => Ok((0, None, None)),
        }
    }

    /// For a root view the host binds as a raw view that may begin before
    /// the title's address (`shader.rs` `USER_VIEW_BIAS`): the bytes to add
    /// to offsets through it. Every root UAV, and the root SRVs of programs
    /// with a spilled user-data table (the others keep the views they
    /// have).
    fn root_bias(&mut self, param: usize) -> Option<V> {
        use super::shader::USER_VIEW_BIAS;
        let rp = *self.x.native.layout.get(param)?;
        if rp.root != RootType::Descriptor {
            return None;
        }
        let kind = self
            .x
            .native
            .used
            .iter()
            .find(|u| u.user_data == rp.user_data)
            .map(|u| u.kind);
        let biased = match kind {
            Some(ResourceType::Uav) => true,
            Some(ResourceType::Srv) => crate::spill::is_spilled(self.x.native),
            _ => false,
        };
        biased.then(|| self.host_word(RootType::Other(USER_VIEW_BIAS), rp.slot, 0))
    }

    /// The used-resource entry a descriptor loaded from a table falls in.
    fn used_kind(&self, src: &Source) -> Option<&'a UsedResource> {
        if let Source::Phi { args, .. } | Source::Select { args, .. } | Source::Lanes { args, .. } =
            src
        {
            return self.used_kind(args.first()?);
        }
        if let Source::LanePhi { args, .. } = src {
            return args.iter().flatten().find_map(|a| self.used_kind(a));
        }
        if let Source::Built { address, .. } = src {
            let rp = self.x.native.layout.get(address.param)?;
            return self
                .x
                .native
                .used
                .iter()
                .find(|u| u.root == RootType::Descriptor && u.user_data == rp.user_data);
        }
        let (Source::Loaded { load, first } | Source::Fetched { load, first }) = src else {
            return None;
        };
        let a = self.scalar.get(load)?;
        let rp = self.x.native.layout.get(a.param)?;
        if rp.root != RootType::Table {
            return None;
        }
        let dword = (a.offset / 4) + u32::from(*first);
        self.x
            .native
            .used
            .iter()
            .filter(|u| {
                u.root == RootType::Table
                    && u.user_data == rp.user_data
                    && u.table_offset_dwords <= dword
            })
            .max_by_key(|u| u.table_offset_dwords)
    }

    /// Emits a descriptor heap handle, omitting the `VIEW_LIMIT` `UMin` clamp
    /// when `!sampler && bounded` (the caller has proved `index <= VIEW_LIMIT`:
    /// a `ResourceHeap` index already clamped to `view_title_limit() <= VIEW_LIMIT`).
    /// A slot read from a table's list is never bounded: the list word is read at
    /// an offset the title computes, and the list view spans the whole scratch
    /// chunk, so a read past a list yields any 28-bit slot.
    fn heap_handle(
        &mut self,
        block: usize,
        index: V,
        sampler: bool,
        nonuniform: bool,
        props: (u32, u32),
        bounded: bool,
    ) -> V {
        if sampler || !bounded {
            return self.s.heap_handle(block, index, sampler, nonuniform, props);
        }
        self.s.flags |= flags::RESOURCE_HEAP;
        #[cfg(test)]
        super::shader::HEAP_HANDLES.with(|h| h.borrow_mut().push((false, nonuniform)));
        let (s, n) = (self.s.m.bool(false), self.s.m.bool(nonuniform));
        let h = self.s.op(
            block,
            "createHandleFromHeap",
            Attr::ReadNone,
            self.s.t.handle,
            218,
            &[index, s, n],
        );
        // a UAV (bit 12) of a program of ordered views: rasterizer ordered (bit 13)
        let props0 = if self.s.ordered_views && props.0 & 0x1000 != 0 {
            self.s.flags |= flags::ROVS;
            props.0 | 0x2000
        } else {
            props.0
        };
        self.s.annotate(block, h, props0, props.1)
    }

    /// AMD `amdxc64` (RX 9060 XT / 9070 / 9070 XT) crash fix (port of DexNom/VIctory PR 62 / Darner amd.rs):
    /// `amdxc64` dereferences a null pointer (`0xC0000005` / `exit -1073741819`) during shader
    /// compilation when a buffer's `getDimensions` size query shares a uniform heap handle with
    /// the buffer's loads. Giving the size query its own non-uniform handle prevents merging.
    fn size_view_handle(
        &mut self,
        site: Site,
        first: u8,
        src: &Source,
        props: (u32, u32),
        buffer: bool,
    ) -> Result<V, Why> {
        if !buffer || self.x.res.waterfall.loads.contains(&site) {
            return self.handle(site, src, false, props);
        }
        let index = self.heap_index(site, first, false)?;
        let (index, bounded) = self.listed(src, index, false, props);
        Ok(self.heap_handle(self.cur, index, false, true, props, bounded))
    }

    /// A handle for the descriptor `src` read at `site`.
    fn handle(
        &mut self,
        site: Site,
        src: &Source,
        sampler: bool,
        props: (u32, u32),
    ) -> Result<V, Why> {
        match src {
            Source::Loaded { load, first } => {
                let key = (self.cur, *load, *first, sampler, props);
                if let Some(&h) = self.handles.get(&key) {
                    return Ok(h);
                }
                let index = self.heap_index(*load, *first, sampler)?;
                let (index, bounded) = self.listed(src, index, sampler, props);
                // A waterfall loop's load at the first lane's offset reads
                // each lane's own entry (see `resource::Waterfall`).
                let per_lane = self.x.res.waterfall.loads.contains(load);
                let h = self.heap_handle(self.cur, index, sampler, per_lane, props, bounded);
                self.handles.insert(key, h);
                Ok(h)
            }
            Source::Constant(words) if sampler => {
                let words: [u32; 4] = words
                    .get(..4)
                    .and_then(|w| w.try_into().ok())
                    .ok_or("a sampler constant")?;
                // Keyed by the words and the comparison: one sampler used with
                // and without comparison is two static samplers, each of the
                // kind its operations need (#250).
                let cmp = props.0 & 0x8000 != 0;
                let cmps = self.s.cmp_samplers;
                let found = (0..self.samplers.len())
                    .position(|n| self.samplers[n] == words && (cmps >> n & 1 != 0) == cmp);
                let n = match found {
                    Some(n) => n,
                    None => {
                        let n = self.samplers.len();
                        if n >= 64 {
                            return Err("more than 64 immediate samplers");
                        }
                        self.samplers.push(words);
                        if cmp {
                            self.s.cmp_samplers |= 1 << n;
                        }
                        n
                    }
                };
                Ok(self.s.sampler_handle(self.cur, n as u32))
            }
            Source::Constant(_) => Err("a constant resource descriptor"),
            Source::Built { address, .. } => {
                let rp = *self
                    .x
                    .native
                    .layout
                    .get(address.param)
                    .ok_or("a descriptor built around a table in the code")?;
                let kind = self
                    .x
                    .native
                    .used
                    .iter()
                    .find(|u| u.user_data == rp.user_data)
                    .map(|u| u.kind);
                match (rp.root, kind, props.0) {
                    (RootType::Descriptor, Some(ResourceType::Cbv) | None, 13) => {
                        Ok(self.s.root_cbv_handle(rp.slot))
                    }
                    (RootType::Descriptor, Some(ResourceType::Srv), 11) => {
                        Ok(self.s.root_srv_handle(rp.slot))
                    }
                    // A root UAV: a raw buffer whether the access reads
                    // (11) or writes (11 with the UAV bit). Indexed
                    // accesses reach here as raw ones at index times the
                    // entry's stride (`buffer`).
                    (RootType::Descriptor, Some(ResourceType::Uav), 11 | 0x100b) => {
                        Ok(self.s.root_uav_handle(rp.slot))
                    }
                    (RootType::Descriptor, Some(ResourceType::Srv), 0x100b) => {
                        Err("a write through a root SRV")
                    }
                    _ => Err("a typed root view"),
                }
            }
            Source::Phi { block, args } => {
                let _ = site;
                let per_lane = self.split_join(src)?;
                let phi = self.descriptor_phi(*block, args, sampler, 8)?;
                let (phi, bounded) = self.listed(src, phi, sampler, props);
                Ok(self.heap_handle(self.cur, phi, sampler, per_lane, props, bounded))
            }
            Source::Select { scc, args } => {
                let per_lane = self.split_join(src)?;
                let index = self.select_index(*scc, args, sampler)?;
                let (index, bounded) = self.listed(src, index, sampler, props);
                Ok(self.heap_handle(self.cur, index, sampler, per_lane, props, bounded))
            }
            Source::Fetched { .. } | Source::Lanes { .. } | Source::LanePhi { .. } => {
                // A descriptor each lane has its own of (a waterfall loop
                // reads it from the first active lane): each lane's heap
                // index, non-uniform.
                let index = self.lane_heap_index(src, sampler)?;
                let (index, bounded) = self.listed(src, index, sampler, props);
                Ok(self.heap_handle(self.cur, index, sampler, true, props, bounded))
            }
        }
    }

    /// For a handle made from the scalar descriptor `src`: whether it can differ between lanes
    /// ([`Self::joined_alike`]). Where it can, the console still holds one descriptor for the
    /// wave: the per-lane branches whose lanes meet again at its joins run their regions for
    /// the whole wave there. In a compute program [`super::widen`] can make them so: the
    /// lowering names the joins' predecessors in such regions and stops with [`LANE_MASK`],
    /// the retry takes those branches wave-wide, and the joins are then alike. That is done
    /// only in a thread group of one console wave, where that wave is one host wave and the
    /// program is lowered in its plain form. Elsewhere (another stage; a group of several
    /// console waves; a wave64 program on a host of 32-lane waves, whose
    /// retries are the forms of [`super::emit_forms`] for such programs; lane pairs or each
    /// host wave on its own; a program with an indirect exit, whose per-lane regions are not
    /// known), or where the retry failed ([`with_split_joins`]), each lane keeps its own
    /// descriptor and the handle is non-uniform (`NonUniformResourceIndex`).
    fn whole_blocks(&self) -> Option<&[bool]> {
        self.whole_blocks.get_or_init(|| all_lane_blocks(self.x.st)).as_deref()
    }

    fn split_join(&self, src: &Source) -> Result<bool, Why> {
        if self.joined_alike(src) {
            return Ok(false);
        }
        // (a group of one console wave: in a group of several the waves would decide the
        // branch each on its own, and a group barrier in its region would wait for waves that
        // never enter it, as [`super::widen`] says)
        let wave = if self.x.native.wave64 { 64 } else { 32 };
        let whole = self.whole_blocks();
        let widenable = matches!(self.x.native.io, StageIo::Cs(cs) if cs.threads.iter().product::<u32>() <= wave)
            && !(self.x.native.wave64 && host_uses_wave32())
            && !LANE_PAIRS.get()
            && !LOCAL_WAVES.get()
            && whole.is_some();
        if !widenable || SPLIT_JOINS.get() {
            return Ok(true);
        }
        let mut preds = Vec::new();
        let mut visited: HashSet<*const Source> = HashSet::new();
        fn split_preds_dag(
            p: &Program,
            whole: Option<&[bool]>,
            src: &Source,
            visited: &mut HashSet<*const Source>,
            out: &mut Vec<usize>,
        ) {
            if !visited.insert(src as *const Source) {
                return;
            }
            match src {
                Source::Phi { block, args } => {
                    for &q in &p.blocks[*block].preds {
                        if !whole.is_some_and(|w| w.get(q).copied().unwrap_or(false)) {
                            out.push(q);
                        }
                    }
                    args.iter().for_each(|a| split_preds_dag(p, whole, a, visited, out));
                }
                Source::Select { args, .. } => args.iter().for_each(|a| split_preds_dag(p, whole, a, visited, out)),
                _ => {}
            }
        }
        split_preds_dag(self.x.p, whole, src, &mut visited, &mut preds);
        preds.into_iter().for_each(need);
        self.split_join_needed.set(true);
        Ok(true)
    }

    /// Whether every lane that reaches a use of the scalar descriptor `src`
    /// holds the same one. The console keeps it in SGPRs, one for the wave,
    /// but a branch on a lane mask (`s_cbranch_execz`, `vccz`) is the lane's
    /// own branch here ([`crate::structure`]), so a descriptor joined where
    /// such a branch's lanes meet again is the one each lane's own path
    /// brought: that join counts only where every predecessor is a block all
    /// lanes run (as for [`lane_uniform`]). The choice of a select is SCC,
    /// the same in every lane. A handle made from a descriptor that is not
    /// alike is marked non-uniform (`NonUniformResourceIndex`).
    fn joined_alike(&self, src: &Source) -> bool {
        let key = src as *const Source;
        if let Some(&cached) = self.joined_alike_memo.borrow().get(&key) {
            return cached;
        }
        let ans = match src {
            Source::Phi { block, args } => {
                let wb = self.whole_blocks();
                let whole = |q: &usize| wb.is_some_and(|w| w.get(*q).copied().unwrap_or(false));
                self.x.p.blocks[*block].preds.iter().all(whole) && args.iter().all(|a| self.joined_alike(a))
            }
            Source::Select { args, .. } => args.iter().all(|a| self.joined_alike(a)),
            Source::Fetched { .. } | Source::Lanes { .. } | Source::LanePhi { .. } => false,
            Source::Loaded { .. } | Source::Built { .. } | Source::Constant(_) => true,
        };
        self.joined_alike_memo.borrow_mut().insert(key, ans);
        ans
    }

    /// The heap slot of the view handle with `props` that `index`, the
    /// word of `src`, makes, in the current block, together with whether the
    /// slot is already statically bounded to `<= VIEW_LIMIT` (so
    /// [`Self::heap_handle`] may omit `UMin(slot, VIEW_LIMIT)`): only a
    /// `ResourceHeap` index is; a list word is whatever the title's offset
    /// reads, and keeps the clamp to the null slot.
    ///
    /// A raw handle of a shader view (`props == (11, 0)`) read through a
    /// table's list takes the word either way ([`Self::in_heap`]): the heap
    /// view's slot where bit 31 is set, and otherwise the word with bits
    /// `28..29` (packed shift) stripped. Every other handle takes the word as
    /// a slot, masking ONLY bits `28..29` (`0xCFFF_FFFF`) while preserving bit
    /// 31 (`CONSTANTS_IN_HEAP` from `CONSTANTS_OTHER_KIND`) and keeping the
    /// `VIEW_LIMIT` `UMin` clamp so bit-31 words always map to `NULL_SLOT`.
    fn listed(&mut self, src: &Source, index: V, sampler: bool, props: (u32, u32)) -> (V, bool) {
        if sampler {
            return (index, false);
        }
        let tl = super::shader::view_title_limit();
        let vl = super::shader::view_heap_limit();
        let heap_bounded = |l: &Self| {
            tl != 0
                && (vl == 0 || tl <= vl)
                && l.through_root(src, RootType::ResourceHeap, true)
        };
        if props != (11, 0) {
            self.note_slot(src);
            if self.through_tables(src, false) {
                let mask = self.s.m.i32(0xcfff_ffff);
                let index = self.s.m.bin(self.cur, Bin::And, index, mask);
                return (index, false);
            }
            return (index, heap_bounded(self));
        }
        if self.through_tables(src, false) {
            return (self.in_heap(index).1, false);
        }
        (index, heap_bounded(self))
    }

    /// Whether the dwords the descriptor load `inst` at `site` writes are
    /// read as numbers: as an operand of an instruction that does not take
    /// them as its descriptor (the uses of [`crate::resource::Descriptor`]),
    /// directly or through phis. A copy or a spill of them counts: what
    /// reads the copy is not followed.
    fn read_as_numbers(&self, site: Site, inst: &Inst) -> bool {
        let p = self.x.p;
        let r = &self.readers;
        // What the load writes, and every phi that merges one of those (the least set closed
        // under that).
        let mut values: HashSet<Value> = inst.writes.iter().map(|w| w.1).collect();
        let mut work: Vec<Value> = values.iter().copied().collect();
        while let Some(v) = work.pop() {
            for &phi in r.phis.get(&v).into_iter().flatten() {
                if values.insert(phi) {
                    work.push(phi);
                }
            }
        }
        let none = HashSet::new();
        let takes = r.taken.get(&site).unwrap_or(&none);
        values.iter().flat_map(|v| r.insts.get(v).into_iter().flatten()).any(|&(b, i)| {
            let at = &p.blocks[b].insts[i];
            !takes.contains(&(b, i)) && {
                let operands = crate::ir::operand_reads(p, at);
                at.reads.iter().any(|r| values.contains(&r.1) && operands.contains(&r.0))
            }
        })
    }

    /// The word of what `src` names is taken as a view's slot alone (a
    /// handle that is no raw shader view's, a measure of the view). For
    /// [`super::HostShader::slot_views`]: the table entry the code loads
    /// from a fixed place; every entry of the table where the place is not
    /// fixed (an offset the code computes, a lane's own entry).
    fn note_slot(&mut self, src: &Source) {
        for leaf in src.leaves() {
            let (Source::Loaded { load, first } | Source::Fetched { load, first }) = leaf else {
                continue;
            };
            let Some(a) = self.scalar.get(load) else {
                continue;
            };
            let Some(rp) = self.x.native.layout.get(a.param) else {
                continue;
            };
            if rp.root != RootType::Table {
                continue;
            }
            let fixed = matches!(leaf, Source::Loaded { .. })
                && a.dynamic.is_none()
                && !self.x.res.waterfall.loads.contains(load);
            let entry = if fixed { (a.offset / 4 + u32::from(*first)) / 8 } else { super::EVERY_ENTRY };
            self.slot_entries.insert((rp.slot, entry));
        }
    }

    /// A table list's word `entry` read either way, in the current block:
    /// whether its top bit says the bytes lie in the heap view
    /// ([`super::shader::CONSTANTS_IN_HEAP`],
    /// [`super::shader::BYTES_IN_HEAP`]); the heap slot of the raw view to
    /// read them through, the heap view's then and else the word with bits
    /// `28..29` (packed raw-view shift) stripped (`& 0x0FFF_FFFF`); and the
    /// byte at which they begin in the heap view (the low 28 bits, in units
    /// of 16 bytes), which means nothing otherwise.
    fn in_heap(&mut self, entry: V) -> (V, V, V) {
        let c = self.cur;
        let zero = self.s.m.i32(0);
        let in_heap = self.s.m.cmp(c, pred::SLT, entry, zero);
        let mask = self.s.m.i32(0x0fff_ffff);
        let clean = self.s.m.bin(c, Bin::And, entry, mask);
        let heap_view = self.s.m.i32(super::shader::heap_view_slot());
        let slot = self.s.m.select(c, in_heap, heap_view, clean);
        // (The shift drops the flag: offsets are below 2^32 bytes.)
        let four = self.s.m.i32(4);
        let offset = self.s.m.bin(c, Bin::Shl, entry, four);
        (in_heap, slot, offset)
    }

    /// Whether a descriptor `src` picks from is loaded through a root
    /// parameter of type `root` (`all`: every leaf of `src`).
    fn through_root(&self, src: &Source, root: RootType, all: bool) -> bool {
        let mut leaves = Vec::new();
        fn walk<'s>(src: &'s Source, leaves: &mut Vec<&'s Source>) {
            match src {
                Source::Phi { args, .. } | Source::Select { args, .. } | Source::Lanes { args, .. } => {
                    args.iter().for_each(|a| walk(a, leaves));
                }
                Source::LanePhi { args, .. } => args.iter().flatten().for_each(|a| walk(a, leaves)),
                _ => leaves.push(src),
            }
        }
        walk(src, &mut leaves);
        let matches_root = |leaf: &&Source| match leaf {
            Source::Loaded { load, .. } | Source::Fetched { load, .. } => self
                .scalar
                .get(load)
                .and_then(|a| self.x.native.layout.get(a.param))
                .is_some_and(|p| p.root == root),
            _ => false,
        };
        if all {
            !leaves.is_empty() && leaves.iter().all(matches_root)
        } else {
            leaves.iter().any(matches_root)
        }
    }

    /// Whether a descriptor `src` picks from is loaded through a root
    /// parameter of type `Table` (`all`: every one of them).
    fn through_tables(&self, src: &Source, all: bool) -> bool {
        self.through_root(src, RootType::Table, all)
    }

    /// The constants of the constant view `src` names in a descriptor
    /// table, in the current block: the handle of a raw buffer view that
    /// holds them and the byte in it at which they begin (a multiple of
    /// 16). None for a constant view that is not a table's (a root view, a
    /// descriptor the program picks from the view heap by an index it
    /// computes): those are constant buffer views of the host.
    ///
    /// The console code reads constants with scalar loads from the address
    /// in the view's descriptor; here the dword the stage's lists hold for
    /// a table's constant view ([`super::shader::SLOT_TABLES`]) says where
    /// its bytes lie. With the top bit set
    /// ([`super::shader::CONSTANTS_IN_HEAP`]) they are in title memory the
    /// card reads in place: the low 28 bits are their offset, in units of 16
    /// bytes, in the raw view of that memory at view-heap slot
    /// [`super::shader::heap_view_slot`]. Otherwise the dword is the heap
    /// slot of a raw view that begins at the constants.
    fn table_constants(&mut self, src: &Source) -> Result<Option<(V, V)>, Why> {
        if !self.through_tables(src, false) {
            return Ok(None);
        }
        if !self.through_tables(src, true) {
            return Err("a constant view chosen between a table's and another descriptor");
        }
        let (entry, per_lane) = match src {
            Source::Loaded { load, first } => {
                let key = (self.cur, *load, *first);
                if let Some(&found) = self.constants.get(&key) {
                    return Ok(Some(found));
                }
                let entry = self.heap_index(*load, *first, false)?;
                // A waterfall loop's load at the first lane's offset reads
                // each lane's own entry (see `resource::Waterfall`).
                (entry, self.x.res.waterfall.loads.contains(load))
            }
            Source::Phi { block, args } => {
                let per_lane = self.split_join(src)?;
                (self.descriptor_phi(*block, args, false, 8)?, per_lane)
            }
            Source::Select { scc, args } => {
                let per_lane = self.split_join(src)?;
                (self.select_index(*scc, args, false)?, per_lane)
            }
            Source::Fetched { .. } | Source::Lanes { .. } | Source::LanePhi { .. } => {
                (self.lane_heap_index(src, false)?, true)
            }
            Source::Built { .. } | Source::Constant(_) => return Ok(None),
        };
        let c = self.cur;
        let zero = self.s.m.i32(0);
        let (in_heap, slot, offset) = self.in_heap(entry);
        let at = self.s.m.select(c, in_heap, offset, zero);
        // (`slot` is a list word's low 28 bits where it is not the heap view's:
        // clamped to the null slot like every other list word, see `listed`.)
        let h = self.heap_handle(c, slot, false, per_lane, (11, 0), false);
        if let Source::Loaded { load, first } = src {
            self.constants.insert((c, *load, *first), (h, at));
        }
        Ok(Some((h, at)))
    }

    /// The 16 bytes of row `row` of the constants at byte `at` of raw
    /// buffer `h` ([`Self::table_constants`]), as the load's result: four
    /// 32-bit integers (`ResRet.i32`).
    fn constants_row(&mut self, h: V, at: V, row: u32) -> V {
        let c = self.cur;
        let k = self.s.m.i32(row << 4);
        let byte = self.s.m.bin(c, Bin::Add, at, k);
        // `at <= CONSTANTS_REACH` (`0x7fff_0000`), so `row << 4 <= 0xffc0`
        // (`row <= 4092`) guarantees `byte <= 0x7fff_ffc0`.
        let proven = row.checked_shl(4).is_some_and(|off| off <= 0xffc0);
        self.s.raw_buffer_load_i32(c, h, byte, 15, 4, proven)
    }

    /// Loads `count` consecutive dwords from raw buffer `h` starting at byte
    /// `addr` (with optional bounded view `shift` or root `direct_shift <= 15`),
    /// chunking into up to 4-dword (`mask = 15`, 128-bit) `rawBufferLoad.i32`
    /// calls with 1 `shifted_bounded()` wrap check per chunk.
    fn raw_buffer_load_dwords(
        &mut self,
        h: V,
        addr: V,
        shift: Option<(V, u32)>,
        direct_shift: Option<V>,
        count: u32,
    ) -> Vec<V> {
        let b = self.cur;
        let mut out = Vec::with_capacity(count as usize);
        let mut k = 0u32;
        while k < count {
            let n = (count - k).min(4);
            let a = if k == 0 {
                addr
            } else {
                let off = self.s.m.i32(4 * k);
                self.s.m.bin(b, Bin::Add, addr, off)
            };
            let off_max = self.s.m.known_u32_max(a, 12);
            let (a, proven) = match (shift, direct_shift) {
                (Some((shift, shift_max)), _) => (
                    self.shifted_bounded(a, shift, shift_max),
                    off_max <= 0x7fff_ffc0u32.saturating_sub(shift_max),
                ),
                (None, Some(bias)) => (self.s.m.bin(b, Bin::Add, a, bias), off_max <= 0x7fff_ffb0),
                (None, None) => (a, off_max <= 0x7fff_ffc0),
            };
            let mask = (1u8 << n) - 1;
            let r = self.s.raw_buffer_load_i32(b, h, a, mask, 4, proven);
            for j in 0..n {
                out.push(self.s.m.extract(b, r, j));
            }
            k += n;
        }
        out
    }

    /// `count` consecutive dwords starting at the computed byte `a` (taken down
    /// to a dword's start, as a constant buffer's rows are read) of the
    /// constants at byte `at` of raw buffer `h` ([`Self::table_constants`]),
    /// chunked into up to 4-dword (`mask = 15`) `rawBufferLoad.i32` calls.
    fn constants_dwords(&mut self, h: V, at: V, a: V, count: u32) -> Vec<V> {
        let c = self.cur;
        let whole = self.s.m.i32(!3);
        let aligned = self.s.m.bin(c, Bin::And, a, whole);
        let mut out = Vec::with_capacity(count as usize);
        let mut k = 0u32;
        while k < count {
            let n = (count - k).min(4);
            let off = if k == 0 {
                aligned
            } else {
                let d = self.s.m.i32(4 * k);
                self.s.m.bin(c, Bin::Add, aligned, d)
            };
            let proven = self.s.m.known_u32_max(off, 12) <= 0xffc0;
            let byte = self.s.m.bin(c, Bin::Add, at, off);
            let mask = (1u8 << n) - 1;
            let r = self.s.raw_buffer_load_i32(c, h, byte, mask, 4, proven);
            for j in 0..n {
                out.push(self.s.m.extract(c, r, j));
            }
            k += n;
        }
        out
    }

    /// A read of the table's constant view `src` names, for
    /// [`super::HostShader::constant_reads`]: of its bytes up to `end`, or
    /// (`None`) at an offset the code computes. A view the code does not
    /// load from a fixed place in its table is not noted.
    fn note_constants(&mut self, src: &Source, end: Option<u32>) {
        let Some(place) = self.table_place(src) else {
            return;
        };
        let e = self.constant_reads.entry(place).or_insert((0, 0));
        match end {
            Some(end) => e.0 = e.0.max(end),
            None => e.1 += 1,
        }
    }

    /// The heap index of a descriptor chosen by SCC (uniform) between two
    /// loaded ones, in the current block.
    fn select_index(&mut self, scc: Value, args: &[Source], sampler: bool) -> Result<V, Why> {
        let [
            Source::Loaded { load: a, first: fa },
            Source::Loaded { load: b, first: fb },
        ] = args[..]
        else {
            return Err("a descriptor chosen by a condition");
        };
        let cond = match self.get(scc)? {
            Val::Bit(x) => x,
            _ => return Err("SCC without a value"),
        };
        let set = self.heap_index(a, fa, sampler)?;
        let clear = self.heap_index(b, fb, sampler)?;
        Ok(self.s.m.select(self.cur, cond, set, clear))
    }

    fn descriptor_phi_valid(&self, block: usize, args: &[Source], depth: u32) -> bool {
        if self.block[block].is_none() {
            return false;
        }
        let mut any_pred = false;
        for (&q, arg) in self.x.p.blocks[block].preds.iter().zip(args) {
            if self.block[q].is_none() {
                continue;
            }
            let ok = match arg {
                Source::Loaded { .. } => true,
                Source::Phi { block: inner, args: inner_args } if depth > 0 => {
                    self.descriptor_phi_valid(*inner, inner_args, depth - 1)
                }
                _ => false,
            };
            if !ok {
                return false;
            }
            any_pred = true;
        }
        any_pred
    }

    fn fill_descriptor_phi(
        &mut self,
        phi: V,
        block: usize,
        args: &[Source],
        sampler: bool,
        depth: u32,
    ) -> Result<(), Why> {
        const WHY: Why = "a descriptor chosen by control flow";
        let p = self.x.p;
        let mut incoming = Vec::new();
        for (&q, arg) in p.blocks[block].preds.iter().zip(args) {
            if self.block[q].is_none() {
                continue;
            }
            let tail = self.tail[q].ok_or(WHY)?;
            let at = self.edges.get(&(q, block)).copied().unwrap_or(tail);
            let index = match arg {
                Source::Loaded { load, first } => {
                    let here = std::mem::replace(&mut self.cur, at);
                    let index = self.heap_index(*load, *first, sampler);
                    self.cur = here;
                    index?
                }
                Source::Phi { block: inner, args: inner_args } if depth > 0 => {
                    self.descriptor_phi(*inner, inner_args, sampler, depth - 1)?
                }
                _ => return Err(WHY),
            };
            incoming.push((index, at));
        }
        self.s.m.set_phi(phi, incoming);
        Ok(())
    }

    /// The heap index a descriptor phi picks. Each predecessor computes its
    /// heap index at its end and the join picks one with a phi; a
    /// predecessor whose descriptor is itself chosen by control flow (a
    /// phi of an earlier join, which dominates it) gives that join's phi,
    /// at most `depth` joins deep. Predecessors not yet lowered (such as loop
    /// back-edges) are patched in [`Self::fill_phis`].
    fn descriptor_phi(
        &mut self,
        block: usize,
        args: &[Source],
        sampler: bool,
        depth: u32,
    ) -> Result<V, Why> {
        const WHY: Why = "a descriptor chosen by control flow";
        let join = self.block[block].ok_or(WHY)?;
        let p = self.x.p;
        let pending = p.blocks[block]
            .preds
            .iter()
            .any(|&q| self.block[q].is_some() && self.tail[q].is_none());
        if pending {
            if !self.descriptor_phi_valid(block, args, depth) {
                return Err(WHY);
            }
            let phi = self.s.m.phi(join, self.s.t.i32);
            self.pending_descriptor_phis
                .push((phi, block, args.to_vec(), sampler, depth));
            return Ok(phi);
        }
        let phi = self.s.m.phi(join, self.s.t.i32);
        self.fill_descriptor_phi(phi, block, args, sampler, depth)?;
        Ok(phi)
    }

    /// By hash ([`super::by_hash::CHOSEN_SAMPLERS`]): for a sampler `src` that control flow picks
    /// from immediate samplers (a phi whose every edge gives one), a handle for each sampler it
    /// can be, in the current block, and the number among them of the one the lanes came by: a
    /// phi at the join of each edge's number, its incoming values placed as in
    /// [`Self::descriptor_phi`]. `None` for any other sampler, or with the list off.
    fn chosen_samplers(
        &mut self,
        site: Site,
        src: &Source,
        props: (u32, u32),
    ) -> Result<Option<(Vec<V>, V)>, Why> {
        const WHY: Why = "a descriptor chosen by control flow";
        let Source::Phi { block, args } = src else {
            return Ok(None);
        };
        if !super::by_hash::current_lowering().chosen_samplers
            || !args.iter().all(|a| matches!(a, Source::Constant(w) if w.len() >= 4))
        {
            return Ok(None);
        }
        let p = self.x.p;
        let mut kinds: Vec<&Source> = Vec::new();
        let mut handles = Vec::new();
        let mut incoming = Vec::new();
        for (&q, arg) in p.blocks[*block].preds.iter().zip(args) {
            if self.block[q].is_none() {
                continue;
            }
            let tail = self.tail[q].ok_or(WHY)?;
            let at = self.edges.get(&(q, *block)).copied().unwrap_or(tail);
            let n = match kinds.iter().position(|k| *k == arg) {
                Some(n) => n,
                None => {
                    handles.push(self.handle(site, arg, true, props)?);
                    kinds.push(arg);
                    kinds.len() - 1
                }
            };
            incoming.push((self.s.m.i32(n as u32), at));
        }
        if handles.is_empty() {
            return Err(WHY);
        }
        let join = self.block[*block].ok_or(WHY)?;
        let phi = self.s.m.phi(join, self.s.t.i32);
        self.s.m.set_phi(phi, incoming);
        Ok(Some((handles, phi)))
    }

    /// The bytes per element of the buffer view `src` names, if the program
    /// picks it from the view heap at an index it computes (root type
    /// `ResourceHeap`): read from the host's table by heap slot in the
    /// current block, without the bits that say more of the view
    /// ([`super::shader::VIEW_STRIDE_BITS`]).
    fn slot_stride(&mut self, src: &Source) -> Result<Option<V>, Why> {
        let word = self.slot_word(src)?;
        Ok(word.map(|word| {
            let bits = self.s.m.i32(super::shader::VIEW_STRIDE_BITS);
            self.s.m.bin(self.cur, Bin::And, word, bits)
        }))
    }

    /// Whether the typed buffer view `src` names is one of an integer format,
    /// and whether a signed one ([`super::shader::VIEW_INTEGER`]), as
    /// [`Self::slot_stride`] reads the host's table (`None`: a view the
    /// program does not pick from the heap).
    fn integer_view(&mut self, src: &Source) -> Result<Option<(V, V)>, Why> {
        let Some(word) = self.slot_word(src)? else {
            return Ok(None);
        };
        let c = self.cur;
        let zero = self.s.m.i32(0);
        let [int, signed] = [super::shader::VIEW_INTEGER, super::shader::VIEW_SIGNED].map(|bit| {
            let bit = self.s.m.i32(bit);
            let x = self.s.m.bin(c, Bin::And, word, bit);
            self.s.m.cmp(c, pred::NE, x, zero)
        });
        Ok(Some((int, signed)))
    }

    fn is_heap_load(&self, load: Site) -> bool {
        self.scalar
            .get(&load)
            .and_then(|a| self.x.native.layout.get(a.param))
            .is_some_and(|p| p.root == RootType::ResourceHeap)
    }

    /// Validates that every reachable leaf of `src` within `depth` steps is a
    /// `ResourceHeap` `Source::Loaded` descriptor (`Source::Fetched` is
    /// excluded) whose enclosing joins are reachable, and returns its
    /// structural cache key in a single pass. `visited` breaks cycles cleanly
    /// for loop-carried joins; predecessors not yet lowered (`tail[q]` is
    /// `None`) are permitted and patched in [`Self::fill_phis`].
    fn slot_word_key(
        &self,
        src: &Source,
        visited: &mut HashSet<*const Source>,
    ) -> Option<SlotWordKey> {
        match src {
            Source::Loaded { load, first } => {
                self.is_heap_load(*load).then_some(SlotWordKey::Loaded(*load, *first))
            }
            Source::Select { scc, args } if args.len() == 2 => {
                let a = self.slot_word_key(&args[0], visited)?;
                let b = self.slot_word_key(&args[1], visited)?;
                Some(SlotWordKey::Select(*scc, vec![a, b]))
            }
            Source::Lanes { mask, args } if args.len() == 2 => {
                let a = self.slot_word_key(&args[0], visited)?;
                let b = self.slot_word_key(&args[1], visited)?;
                Some(SlotWordKey::Lanes(*mask, vec![a, b]))
            }
            Source::LanePhi { block, args } => {
                self.block[*block]?;
                if !visited.insert(src as *const Source) {
                    return Some(SlotWordKey::BackRef(*block));
                }
                let mut any_some = false;
                let mut keys = Vec::new();
                for (&q, opt) in self.x.p.blocks[*block].preds.iter().zip(args) {
                    if self.block[q].is_none() {
                        continue;
                    }
                    match opt {
                        Some(a) => {
                            let Some(k) = self.slot_word_key(a, visited) else {
                                visited.remove(&(src as *const Source));
                                return None;
                            };
                            keys.push(Some(k));
                            any_some = true;
                        }
                        None => keys.push(None),
                    }
                }
                visited.remove(&(src as *const Source));
                any_some.then_some(SlotWordKey::LanePhi(*block, keys))
            }
            Source::Phi { block, args } => {
                self.block[*block]?;
                if !visited.insert(src as *const Source) {
                    return Some(SlotWordKey::BackRef(*block));
                }
                let mut keys = Vec::new();
                for (&q, a) in self.x.p.blocks[*block].preds.iter().zip(args) {
                    if self.block[q].is_none() {
                        continue;
                    }
                    let Some(k) = self.slot_word_key(a, visited) else {
                        visited.remove(&(src as *const Source));
                        return None;
                    };
                    keys.push(k);
                }
                visited.remove(&(src as *const Source));
                (!keys.is_empty()).then_some(SlotWordKey::Phi(*block, keys))
            }
            _ => None,
        }
    }

    fn load_clamped_slot_word(&mut self, slot: V) -> V {
        let c = self.cur;
        // Inside the table whatever the index (lanes that do not run
        // compute one too): a root view has no bounds of its own.
        let last = self.s.m.i32(super::shader::SLOT_STRIDES_COUNT - 1);
        let i32t = self.s.t.i32;
        let slot = self.s.op(c, "binary.i32", Attr::ReadNone, i32t, 40, &[slot, last]);
        let two = self.s.m.i32(2);
        let byte = self.s.m.bin(c, Bin::Shl, slot, two);
        let h = self.s.root_srv_handle(super::shader::SLOT_STRIDES);
        // `slot <= SLOT_STRIDES_COUNT - 1` (`0x1f_ffff`), so `byte <= 0x7f_fffc <= 0x7fff_ffc0`.
        let r = self.s.raw_buffer_load_i32(c, h, byte, 1, 4, true);
        #[cfg(test)]
        {
            self.slot_word_loads_emitted += 1;
        }
        self.s.m.extract(c, r, 0)
    }

    fn fill_slot_word_phi(
        &mut self,
        phi: V,
        block: usize,
        args: PendingSlotWordArgsRef<'_>,
    ) -> Result<(), Why> {
        let p = self.x.p;
        let mut incoming = Vec::new();
        match args {
            PendingSlotWordArgsRef::Phi(args) => {
                for (&q, arg) in p.blocks[block].preds.iter().zip(args) {
                    if self.block[q].is_none() {
                        continue;
                    }
                    let tail = self.tail[q].ok_or("a descriptor joined from a later block")?;
                    let at = self.edges.get(&(q, block)).copied().unwrap_or(tail);
                    let here = std::mem::replace(&mut self.cur, at);
                    let res = self.slot_word(arg);
                    self.cur = here;
                    let word = res?.ok_or("a composite slot_word without a heap leaf")?;
                    incoming.push((word, at));
                }
            }
            PendingSlotWordArgsRef::LanePhi(args) => {
                for (&q, arg) in p.blocks[block].preds.iter().zip(args) {
                    if self.block[q].is_none() {
                        continue;
                    }
                    let tail = self.tail[q].ok_or("a descriptor joined from a later block")?;
                    let at = self.edges.get(&(q, block)).copied().unwrap_or(tail);
                    let word = match arg {
                        Some(arg) => {
                            let here = std::mem::replace(&mut self.cur, at);
                            let res = self.slot_word(arg);
                            self.cur = here;
                            res?.ok_or("a composite slot_word without a heap leaf")?
                        }
                        // `resource::track` emits `None` solely for edges proven
                        // unreachable (`meet == false`) for every lane reaching
                        // this access. Matching `lane_heap_index`, supply inert 0
                        // with no `SLOT_STRIDES` load so dead edges can never
                        // affect any active lane.
                        None => self.s.m.i32(0),
                    };
                    incoming.push((word, at));
                }
            }
        }
        self.s.m.set_phi(phi, incoming);
        Ok(())
    }

    /// The host's dword for the buffer view `src` names, when every reachable
    /// branch of `src` picks its descriptor from the view heap (`ResourceHeap`):
    /// its stride and kind ([`super::shader::SLOT_STRIDES`]), in the current
    /// block.
    fn slot_word(&mut self, src: &Source) -> Result<Option<V>, Why> {
        match src {
            Source::Loaded { load, first } => {
                if !self.is_heap_load(*load) {
                    return Ok(None);
                }
                let key = (self.cur, *load, *first);
                if let Some(&v) = self.strides.get(&key) {
                    return Ok(Some(v));
                }
                let slot = self.heap_index(*load, *first, false)?;
                let v = self.load_clamped_slot_word(slot);
                self.strides.insert(key, v);
                Ok(Some(v))
            }
            Source::Lanes { mask, args } | Source::Select { scc: mask, args }
                if args.len() == 2 =>
            {
                let Some(key) = self.slot_word_key(src, &mut HashSet::new()) else {
                    return Ok(None);
                };
                let cache_key = (self.cur, key);
                if let Some(&v) = self.composite_strides.get(&cache_key) {
                    return Ok(Some(v));
                }
                let cond = if matches!(src, Source::Lanes { .. }) {
                    let &m = self
                        .x
                        .st
                        .masks
                        .get(mask)
                        .ok_or("a descriptor chosen per lane by an untracked mask")?;
                    self.boolean(m, self.cur)?
                } else {
                    match self.get(*mask)? {
                        Val::Bit(x) => x,
                        _ => return Err("SCC without a value"),
                    }
                };
                let (Some(set), Some(clear)) =
                    (self.slot_word(&args[0])?, self.slot_word(&args[1])?)
                else {
                    return Ok(None);
                };
                let v = self.s.m.select(self.cur, cond, set, clear);
                #[cfg(test)]
                {
                    self.slot_word_composites_emitted += 1;
                }
                self.composite_strides.insert(cache_key, v);
                Ok(Some(v))
            }
            Source::LanePhi { block, args } => {
                self.slot_word_phi(src, *block, PendingSlotWordArgsRef::LanePhi(args))
            }
            Source::Phi { block, args } => {
                self.slot_word_phi(src, *block, PendingSlotWordArgsRef::Phi(args))
            }
            _ => Ok(None),
        }
    }

    fn slot_word_phi(
        &mut self,
        src: &Source,
        block: usize,
        args: PendingSlotWordArgsRef<'_>,
    ) -> Result<Option<V>, Why> {
        let Some(key) = self.slot_word_key(src, &mut HashSet::new()) else {
            return Ok(None);
        };
        let join = self.block[block].expect("checked by slot_word_key");
        let cache_key = (join, key);
        if let Some(&v) = self.composite_strides.get(&cache_key) {
            return Ok(Some(v));
        }
        let phi = self.s.m.phi(join, self.s.t.i32);
        #[cfg(test)]
        {
            self.slot_word_composites_emitted += 1;
        }
        self.composite_strides.insert(cache_key, phi);
        let pending = self.x.p.blocks[block]
            .preds
            .iter()
            .any(|&q| self.block[q].is_some() && self.tail[q].is_none());
        if pending {
            let owned = match args {
                PendingSlotWordArgsRef::Phi(a) => PendingSlotWordArgs::Phi(a.to_vec()),
                PendingSlotWordArgsRef::LanePhi(a) => PendingSlotWordArgs::LanePhi(a.to_vec()),
            };
            self.pending_slot_words.push(PendingSlotWord { phi, block, args: owned });
        } else {
            self.fill_slot_word_phi(phi, block, args)?;
        }
        Ok(Some(phi))
    }

    /// The bytes by which the raw view of the buffer descriptor `src` begins
    /// before the console's view, for a descriptor from a table (`t252` bits
    /// `28..29` or `BYTES_IN_HEAP` offset) or the view heap (`t253`
    /// `SLOT_SHIFTS`), in the current block. None for root views (their bias
    /// is [`Self::root_bias`]) and constant descriptors.
    fn view_shift(&mut self, src: &Source) -> Result<Option<V>, Why> {
        Ok(self.view_shift_bounded(src, true)?.map(|(v, _)| v))
    }

    /// [`Self::view_shift`] together with a statically proven upper bound on
    /// the shift in bytes. Pass `allow_in_heap = true` for raw SRVs
    /// (`props == (11, 0)`) and `false` for raw UAVs (`props == (11 | 0x1000, 0)`),
    /// where `BYTES_IN_HEAP` is never used and pure-table shifts are bounded by `<= 12`.
    fn view_shift_bounded(
        &mut self,
        src: &Source,
        allow_in_heap: bool,
    ) -> Result<Option<(V, u32)>, Why> {
        let index = match src {
            Source::Built { .. } | Source::Constant(_) => return Ok(None),
            Source::Loaded { load, first } => {
                let key = (self.cur, *load, *first, allow_in_heap);
                if let Some(&v) = self.shifts.get(&key) {
                    return Ok(Some(v));
                }
                let index = self.heap_index(*load, *first, false)?;
                let v = self.listed_shift_bounded(src, index, allow_in_heap);
                self.shifts.insert(key, v);
                return Ok(Some(v));
            }
            Source::Phi { block, args } => self.descriptor_phi(*block, args, false, 8)?,
            Source::Select { scc, args } => self.select_index(*scc, args, false)?,
            Source::Fetched { .. } | Source::Lanes { .. } | Source::LanePhi { .. } => {
                self.lane_heap_index(src, false)?
            }
        };
        Ok(Some(self.listed_shift_bounded(src, index, allow_in_heap)))
    }

    /// Decodes the 2-bit raw-view shift (`0, 4, 8, 12`) packed into bits
    /// `28..29` of a non-`BYTES_IN_HEAP` `SLOT_TABLES` (`t252`) word:
    /// `(entry >> 26) & 12`.
    fn packed_shift(&mut self, index: V) -> V {
        let c = self.cur;
        let k26 = self.s.m.i32(26);
        let k12 = self.s.m.i32(12);
        let shifted = self.s.m.bin(c, Bin::LShr, index, k26);
        self.s.m.bin(c, Bin::And, shifted, k12)
    }

    /// [`Self::view_shift_bounded`] of `index`, the word of `src`:
    /// - When **all** leaves of `src` come from `RootType::Table`
    ///   (`through_tables(src, true)`), decodes the 2-bit shift directly from
    ///   `t252` bits `28..29` (`(entry >> 26) & 12`, zero `t253` load!). On
    ///   raw SRVs (`allow_in_heap == true`), selects `entry << 4` when bit 31
    ///   (`BYTES_IN_HEAP`) is set; on raw UAVs (`allow_in_heap == false`),
    ///   returns `packed_shift` directly (`<= 12`).
    /// - When `!through_tables(src, true)` (pure `ResourceHeap` bindless or
    ///   mixed `Table` + `ResourceHeap`), falls back to `t253` (`shift_at`),
    ///   masking `index & 0xCFFF_FFFF` when any leaf is tabled (clears bits
    ///   `28..29` while preserving bit 31 for `in_heap` / `UMin`).
    fn listed_shift_bounded(&mut self, src: &Source, index: V, allow_in_heap: bool) -> (V, u32) {
        if !self.through_tables(src, false) {
            return (self.shift_at(index), super::shader::CONSTANTS_REACH as u32);
        }
        let all_tabled = self.through_tables(src, true);
        let key = (self.cur, index, all_tabled, allow_in_heap);
        if let Some(&v) = self.listed_shifts.get(&key) {
            return v;
        }
        let c = self.cur;
        let res = if all_tabled {
            if let Some((_, k)) = self.s.m.int_k(index) {
                let w = k as u32;
                if allow_in_heap && w & super::shader::BYTES_IN_HEAP != 0 {
                    let off = w.wrapping_shl(4);
                    (self.s.m.i32(off), off)
                } else {
                    let s = (w >> 26) & 12;
                    (self.s.m.i32(s), s)
                }
            } else if !allow_in_heap {
                (self.packed_shift(index), 12)
            } else {
                let zero = self.s.m.i32(0);
                let in_heap = self.s.m.cmp(c, pred::SLT, index, zero);
                let four = self.s.m.i32(4);
                let offset = self.s.m.bin(c, Bin::Shl, index, four);
                let packed = self.packed_shift(index);
                let v = self.s.m.select(c, in_heap, offset, packed);
                (v, super::shader::CONSTANTS_REACH as u32)
            }
        } else if let Some((_, k)) = self.s.m.int_k(index) {
            let w = k as u32;
            if allow_in_heap && w & super::shader::BYTES_IN_HEAP != 0 {
                let off = w.wrapping_shl(4);
                (self.s.m.i32(off), off)
            } else {
                let clean_k = self.s.m.i32(w & 0xcfff_ffff);
                (self.shift_at(clean_k), super::shader::CONSTANTS_REACH as u32)
            }
        } else {
            let mask = self.s.m.i32(0xcfff_ffff);
            let clean_idx = self.s.m.bin(c, Bin::And, index, mask);
            let zero = self.s.m.i32(0);
            let in_heap = self.s.m.cmp(c, pred::SLT, index, zero);
            // Bit 31 (`BYTES_IN_HEAP` / `CONSTANTS_IN_HEAP`) is not a real view slot;
            // pass `0` to `shift_at` so we never index `SLOT_STRIDES_COUNT - 1` (8 MiB
            // into `t253`, which faults smaller test tables and misses L1$ at tail).
            let shift_idx = self.s.m.select(c, in_heap, zero, clean_idx);
            let shift = self.shift_at(shift_idx);
            if !allow_in_heap {
                (shift, super::shader::CONSTANTS_REACH as u32)
            } else {
                let four = self.s.m.i32(4);
                let offset = self.s.m.bin(c, Bin::Shl, index, four);
                let v = self.s.m.select(c, in_heap, offset, shift);
                (v, super::shader::CONSTANTS_REACH as u32)
            }
        };
        self.listed_shifts.insert(key, res);
        res
    }

    /// The dword of the host's table of view shifts at heap slot `index`
    /// (`shader.rs` `SLOT_SHIFTS`), in the current block.
    fn shift_at(&mut self, index: V) -> V {
        let c = self.cur;
        // Inside the table whatever the index: a root view has no bounds of
        // its own (the heap's slots all lie below its end).
        let last = self.s.m.i32(super::shader::SLOT_STRIDES_COUNT - 1);
        let i32t = self.s.t.i32;
        let slot = self.s.op(c, "binary.i32", Attr::ReadNone, i32t, 40, &[index, last]);
        let two = self.s.m.i32(2);
        let byte = self.s.m.bin(c, Bin::Shl, slot, two);
        let h = self.s.root_srv_handle(super::shader::SLOT_SHIFTS);
        // `slot <= SLOT_STRIDES_COUNT - 1` (`0x1f_ffff`), so `byte <= 0x7f_fffc <= 0x7fff_ffc0`.
        let r = self.s.raw_buffer_load_i32(c, h, byte, 1, 4, true);
        self.s.m.extract(c, r, 0)
    }

    /// The byte offset `off` through a raw view that begins `shift` bytes
    /// early (bounded by `shift_max`), in the current block: `off + shift`, or
    /// `off` itself where the sum passes 2^32.
    fn shifted_bounded(&mut self, off: V, shift: V, shift_max: u32) -> V {
        let c = self.cur;
        let biased = self.s.m.bin(c, Bin::Add, off, shift);
        // `off <= u32::MAX - shift_max` guarantees `off + shift <= u32::MAX`
        // (cannot wrap 32 bits).
        if self.s.m.known_u32_max(off, 12) <= u32::MAX - shift_max {
            return biased;
        }
        let wrapped = self.s.m.cmp(c, pred::IULT, biased, shift);
        self.s.m.select(c, wrapped, off, biased)
    }

    /// The byte offset `off` through a raw view that begins `shift` bytes
    /// early (from [`Self::view_shift`], bounded by `CONSTANTS_REACH = 0x7fff_0000`),
    /// in the current block: `off + shift`, or `off` itself where the
    /// sum passes 2^32. An offset of 2^32 - 4, say (an element below index
    /// 0), lies outside the console's view and outside the host's, and must
    /// not wrap onto the bytes the host's view has before the console's.
    fn shifted(&mut self, off: V, shift: V) -> V {
        let shift_max = self
            .s
            .m
            .known_u32_max(shift, 12)
            .min(super::shader::CONSTANTS_REACH as u32);
        self.shifted_bounded(off, shift, shift_max)
    }

    /// The heap index of a descriptor that may differ between lanes,
    /// computed in the current block (or, chosen by control flow, at the
    /// join).
    fn lane_heap_index(&mut self, src: &Source, sampler: bool) -> Result<V, Why> {
        match src {
            Source::Loaded { load, first } => self.heap_index(*load, *first, sampler),
            Source::Fetched { load, first } => self.fetched_index(*load, *first, sampler),
            Source::Lanes { mask, args } | Source::Select { scc: mask, args } => {
                let [a, b] = &args[..] else {
                    return Err("a descriptor chosen per lane");
                };
                let cond = if matches!(src, Source::Lanes { .. }) {
                    let &m = self
                        .x
                        .st
                        .masks
                        .get(mask)
                        .ok_or("a descriptor chosen per lane by an untracked mask")?;
                    self.boolean(m, self.cur)?
                } else {
                    match self.get(*mask)? {
                        Val::Bit(x) => x,
                        _ => return Err("SCC without a value"),
                    }
                };
                let set = self.lane_heap_index(a, sampler)?;
                let clear = self.lane_heap_index(b, sampler)?;
                Ok(self.s.m.select(self.cur, cond, set, clear))
            }
            Source::LanePhi { block, args } => {
                // Each predecessor computes its heap index at its end (what
                // it reads is there: the dwords are, on that edge); the join
                // picks the one of the edge the lane came by. An edge no
                // lane reading it takes gives index 0.
                let join =
                    self.block[*block].ok_or("a per-lane descriptor chosen by control flow")?;
                let mut incoming = Vec::new();
                for (&q, arg) in self.x.p.blocks[*block].preds.iter().zip(args) {
                    if self.block[q].is_none() {
                        continue;
                    }
                    let tail =
                        self.tail[q].ok_or("a per-lane descriptor joined from a later block")?;
                    let at = self.edges.get(&(q, *block)).copied().unwrap_or(tail);
                    let index = match arg {
                        Some(arg) => {
                            let here = std::mem::replace(&mut self.cur, at);
                            let index = self.lane_heap_index(arg, sampler);
                            self.cur = here;
                            index?
                        }
                        None => self.s.m.i32(0),
                    };
                    incoming.push((index, at));
                }
                let phi = self.s.m.phi(join, self.s.t.i32);
                self.s.m.set_phi(phi, incoming);
                Ok(phi)
            }
            _ => Err("a per-lane descriptor from neither a heap load nor a choice of them"),
        }
    }

    /// The heap index of the descriptor at dword `first` of what the global
    /// load at `load` reads, in each lane: its address (base plus offsets)
    /// over the descriptor size.
    fn fetched_index(&mut self, load: Site, first: u8, sampler: bool) -> Result<V, Why> {
        const WHY: Why = "a per-lane descriptor load";
        let a = *self
            .scalar
            .get(&load)
            .ok_or("an untracked descriptor load")?;
        let root = match self.x.native.layout.get(a.param).map(|p| p.root) {
            Some(root @ (RootType::Table | RootType::ResourceHeap | RootType::SamplerHeap)) => root,
            _ => return Err("a descriptor outside the heaps"),
        };
        let li: &Inst = &self.x.p.blocks[load.0].insts[load.1];
        let Fields::Flat {
            addr: Some(Operand::Vector { reg, .. }),
            saddr,
            offset,
            ..
        } = li.fields
        else {
            return Err(WHY);
        };
        let c = self.cur;
        // The low dword of the address: SGPR base plus VGPR offset, or the
        // VGPR pair's low half (heap addresses fit in 32 bits).
        let mut at = self.i32_of(li.read(Reg::V(reg)).ok_or(WHY)?)?;
        if let Some(Operand::Scalar { code, .. }) = saddr
            && code != NULL
        {
            let base = self.i32_of(li.read(Reg::S(code)).ok_or(WHY)?)?;
            at = self.s.m.bin(c, Bin::Add, base, at);
        }
        let k = self
            .s
            .m
            .i32((offset as i32 as u32).wrapping_add(4 * u32::from(first)));
        at = self.s.m.bin(c, Bin::Add, at, k);
        Ok(self.heap_slot(root, at, sampler))
    }

    /// The heap index of the descriptor at dword `first` of what the scalar
    /// load at `load` reads, computed in the current block.
    fn heap_index(&mut self, load: Site, first: u8, sampler: bool) -> Result<V, Why> {
        let a = *self
            .scalar
            .get(&load)
            .ok_or("an untracked descriptor load")?;
        let root = match self.x.native.layout.get(a.param).map(|p| p.root) {
            Some(root @ (RootType::Table | RootType::ResourceHeap | RootType::SamplerHeap)) => root,
            _ => return Err("a descriptor outside the heaps"),
        };
        let li: &Inst = &self.x.p.blocks[load.0].insts[load.1];
        let Fields::Smem {
            base,
            offset,
            soffset,
            ..
        } = &li.fields
        else {
            return Err("a descriptor load");
        };
        let Operand::Scalar { code, .. } = *base else {
            return Err("a descriptor load");
        };
        let c = self.cur;
        let base = li.read(Reg::S(code)).ok_or("a descriptor load")?;
        let mut addr = self.i32_of(base)?;
        let k = self
            .s
            .m
            .i32((*offset as u32).wrapping_add(4 * u32::from(first)));
        addr = self.s.m.bin(c, Bin::Add, addr, k);
        if !matches!(soffset, Operand::Scalar { code: NULL, .. }) {
            let so = self.operand(li, soffset)?;
            addr = self.s.m.bin(c, Bin::Add, addr, so);
        }
        Ok(self.heap_slot(root, addr, sampler))
    }

    /// The heap index of the descriptor at byte `addr` of what a root
    /// parameter of type `root` points at, in the current block: `addr`
    /// over the descriptor size. A view table's descriptor is the slot in
    /// dword `addr / 32` of the stage's lists
    /// ([`super::shader::SLOT_TABLES`]), and an index the program computes
    /// into the view heap stops at the end of the title's slots
    /// ([`super::shader::view_title_limit`], a null slot).
    fn heap_slot(&mut self, root: RootType, addr: V, sampler: bool) -> V {
        let c = self.cur;
        let shift = self.s.m.i32(if sampler { 4 } else { 5 });
        let index = self.s.m.bin(c, Bin::LShr, addr, shift);
        if sampler {
            return index;
        }
        let i32t = self.s.t.i32;
        match root {
            RootType::Table => {
                let two = self.s.m.i32(2);
                let byte = self.s.m.bin(c, Bin::Shl, index, two);
                let h = self.s.root_srv_handle(super::shader::SLOT_TABLES);
                // `index = addr >> 5 <= 0x07ff_ffff`, so `byte <= 0x1fff_fffc <= 0x7fff_ffc0`.
                let r = self.s.raw_buffer_load_i32(c, h, byte, 1, 4, true);
                self.s.m.extract(c, r, 0)
            }
            RootType::ResourceHeap => match super::shader::view_title_limit() {
                0 => index,
                limit => {
                    // (`dx.op.binary` UMin, as `Shader::heap_handle` clamps)
                    let end = self.s.m.i32(limit);
                    self.s.op(c, "binary.i32", Attr::ReadNone, i32t, 40, &[index, end])
                }
            },
            _ => index,
        }
    }

    fn valu(&mut self, inst: &Inst, b: usize, i: usize) -> Result<(), Why> {
        let Fields::Valu(v) = &inst.fields else {
            unreachable!()
        };
        let name = inst.name();
        if self.x.res.waterfall.compares.contains(&(b, i)) {
            // The first lane's dwords of a waterfall loop are each lane's
            // own (see `resource::Waterfall`).
            self.lane(inst, Some(true));
            return Ok(());
        }
        if let Some(rest) = name.strip_prefix("v_cmp_").or(name.strip_prefix("v_cmpx_")) {
            // A compare a select among values made of scalars reads ([`super::made`]): from
            // what the scalars make of its operands, so that every thread has its answer
            // (the same answer as from the registers in every lane that runs it).
            let free = self.scalars.compares.contains(&(b, i))
                && super::made::operands(self.x.p, inst)
                    .into_iter()
                    .filter(|r| matches!(r, Reg::V(_)))
                    .all(|r| inst.read(r).is_some_and(|x| self.free.contains_key(&x)));
            self.free_on = free;
            let r = if v.dpp.is_some() {
                Err("a compare with DPP")
            } else {
                self.compare(inst, rest)
            };
            self.free_on = false;
            if free
                && r.is_ok()
                && let Some(Operand::Scalar { code, .. }) = v.dst
                && let Some(lo) = inst.write(Reg::S(code))
            {
                self.free_bits.insert(lo);
            }
            if let Err(why) = r {
                for &(_, w) in &inst.writes {
                    self.lane_fail.insert(w, why);
                }
            }
            return r;
        }
        let mut guard = self.guard(b, i)?;
        if let Some(d) = v.dpp {
            let (x, enable) = self.dpp(inst, d)?;
            guard = match (guard, enable) {
                (Some(g), Some(e)) => Some(self.s.m.bin(self.cur, Bin::And, g, e)),
                (g, e) => g.or(e),
            };
            self.src0 = Some(x);
        }
        // A value made of scalars alone ([`super::made`]): computed from what the scalars
        // made of its operands, so that every thread has it, not only the lanes of EXEC.
        self.free_on = match inst.writes.as_slice() {
            &[(Reg::V(_), w)] if self.scalars.needed.contains(&w) => super::made::operands(self.x.p, inst)
                .into_iter()
                .filter(|r| matches!(r, Reg::V(_)))
                .all(|r| inst.read(r).is_some_and(|x| self.free.contains_key(&x))),
            _ => false,
        };
        let r = self.valu_op(inst, guard);
        self.free_on = false;
        self.src0 = None;
        r
    }

    /// DPP: src0 as read from another lane, and which lanes write their
    /// result (none: all).
    fn dpp(&mut self, inst: &Inst, dpp: Dpp) -> Result<(V, Option<V>), Why> {
        let Fields::Valu(v) = &inst.fields else {
            unreachable!()
        };
        let Some(&Operand::Vector { reg, .. }) = v.src.first() else {
            return Err("a DPP operand");
        };
        let x = self.i32_of(inst.read(Reg::V(reg)).ok_or("a DPP operand")?)?;
        // Quad permutations and DPP8 stay in groups the pixel layout shares.
        let quad = matches!(dpp, Dpp::Row { ctrl: 0..=0xFF, .. });
        let mesh_quad = self.s.mesh.is_some() && quad;
        if !mesh_quad {
            self.cross_lane(quad)?;
        }
        // A pixel program's quad permutation goes through quad operations ([`Self::quad_read`]).
        let pixel_quad: Option<[u32; 4]> = match dpp {
            Dpp::Row { ctrl: ctrl @ 0..=0xFF, .. } if self.s.pixel => {
                Some(std::array::from_fn(|p| u32::from(ctrl) >> (2 * p) & 3))
            }
            _ => None,
        };
        if let (Some(pick), Dpp::Row { row_mask: 0xF, bank_mask: 0xF, .. }) = (pixel_quad, dpp) {
            return Ok((self.quad_read(x, pick), None));
        }
        let c = self.cur;
        let lane = self.lane_index();
        let k = |l: &mut Self, n: u32| l.s.m.i32(n);
        let (sixteen_mask, low) = (k(self, !15), k(self, 15));
        let row = self.s.m.bin(c, Bin::And, lane, sixteen_mask);
        let pos = self.s.m.bin(c, Bin::And, lane, low);
        // Source lane, and whether it lies in the row.
        let (src, inside, masks, zero) = match dpp {
            Dpp::Lanes { sel, .. } => {
                let (seven, not7, three) = (k(self, 7), k(self, !7), k(self, 3));
                let p = self.s.m.bin(c, Bin::And, lane, seven);
                let sh = self.s.m.bin(c, Bin::Mul, p, three);
                let sel = k(self, sel);
                let pick = self.s.m.bin(c, Bin::LShr, sel, sh);
                let pick = self.s.m.bin(c, Bin::And, pick, seven);
                let base = self.s.m.bin(c, Bin::And, lane, not7);
                (self.s.m.bin(c, Bin::Or, base, pick), None, None, false)
            }
            Dpp::Row {
                ctrl,
                row_mask,
                bank_mask,
                bound_ctrl,
                ..
            } => {
                let n = u32::from(ctrl & 15);
                let (src, inside) = match ctrl {
                    0..=0xFF => {
                        let (three, one, not3) = (k(self, 3), k(self, 1), k(self, !3));
                        let p = self.s.m.bin(c, Bin::And, lane, three);
                        let sh = self.s.m.bin(c, Bin::Shl, p, one);
                        let perm = k(self, u32::from(ctrl));
                        let pick = self.s.m.bin(c, Bin::LShr, perm, sh);
                        let pick = self.s.m.bin(c, Bin::And, pick, three);
                        let base = self.s.m.bin(c, Bin::And, lane, not3);
                        (self.s.m.bin(c, Bin::Or, base, pick), None)
                    }
                    0x101..=0x10F | 0x111..=0x11F => {
                        let nn = k(self, n);
                        let left = ctrl < 0x110;
                        let (op, p) = if left {
                            (Bin::Add, pred::IULT)
                        } else {
                            (Bin::Sub, pred::IUGE)
                        };
                        let s = self.s.m.bin(c, op, lane, nn);
                        // Left: pos + n < 16; right: pos >= n.
                        let bound = if left { k(self, 16 - n) } else { nn };
                        (s, Some(self.s.m.cmp(c, p, pos, bound)))
                    }
                    0x121..=0x12F => {
                        let nn = k(self, n);
                        let t = self.s.m.bin(c, Bin::Sub, pos, nn);
                        let t = self.s.m.bin(c, Bin::And, t, low);
                        (self.s.m.bin(c, Bin::Or, row, t), None)
                    }
                    0x140 | 0x141 => {
                        let m = k(self, if ctrl == 0x140 { 15 } else { 7 });
                        let t = self.s.m.bin(c, Bin::Xor, lane, m);
                        (t, None)
                    }
                    0x150..=0x15F => {
                        let nn = k(self, n);
                        (self.s.m.bin(c, Bin::Or, row, nn), None)
                    }
                    0x160..=0x16F => {
                        let nn = k(self, n);
                        (self.s.m.bin(c, Bin::Xor, lane, nn), None)
                    }
                    _ => return Err("a DPP lane pattern"),
                };
                let masks = (row_mask != 0xF || bank_mask != 0xF).then_some((row_mask, bank_mask));
                (src, inside, masks, bound_ctrl)
            }
        };
        let mut r = if let Some(pick) = pixel_quad {
            self.quad_read(x, pick)
        } else if mesh_quad {
            self.quad_pick(x, src)
        } else {
            self.read_lane(x, src)
        };
        let mut enable = None;
        if let Some(inside) = inside {
            if zero {
                let z = k(self, 0);
                r = self.s.m.select(c, inside, r, z);
            } else {
                enable = Some(inside);
            }
        }
        if let Some((rows, banks)) = masks {
            // Row (16 lanes, 0..3 across the 64-lane console wave) and bank
            // (4 lanes of a row) write masks. Must use `console_lane()` so
            // lanes 32..63 on wave32 test row_mask bits 2..3 instead of 0..1.
            let clane = self.console_lane();
            let (four, two, three) = (k(self, 4), k(self, 2), k(self, 3));
            let ri = self.s.m.bin(c, Bin::LShr, clane, four);
            let ri = self.s.m.bin(c, Bin::And, ri, three);
            let bi = self.s.m.bin(c, Bin::LShr, clane, two);
            let bi = self.s.m.bin(c, Bin::And, bi, three);
            let (rm, bm) = (k(self, u32::from(rows)), k(self, u32::from(banks)));
            let rb = self.s.m.bin(c, Bin::LShr, rm, ri);
            let bb = self.s.m.bin(c, Bin::LShr, bm, bi);
            let both = self.s.m.bin(c, Bin::And, rb, bb);
            let (one, z) = (k(self, 1), k(self, 0));
            let both = self.s.m.bin(c, Bin::And, both, one);
            let on = self.s.m.cmp(c, pred::NE, both, z);
            enable = Some(match enable {
                Some(e) => self.s.m.bin(c, Bin::And, e, on),
                None => on,
            });
        }
        Ok((r, enable))
    }

    fn valu_op(&mut self, inst: &Inst, guard: Option<V>) -> Result<(), Why> {
        let Fields::Valu(v) = &inst.fields else {
            unreachable!()
        };
        let name = inst.name();
        let c = self.cur;
        let f = |l: &mut Self, k| l.fsrc(inst, k);
        let s = |l: &mut Self, k| l.src(inst, k);
        let float = |l: &mut Self, r: V| l.write_f(inst, r, guard);
        let int = |l: &mut Self, r: V| l.write_i(inst, r, guard);
        if let Some(r) = self.valu16(inst, name, guard) {
            return r;
        }
        if let Some(op) = name.strip_prefix("v_pk_") {
            return self.packed16(inst, op, guard);
        }
        match name {
            "v_mad_u64_u32" => {
                // a * b + c, c and the result 64 bits wide; the carry out
                // of the sum is this lane's bit of the mask it names.
                let (a, b) = (s(self, 0)?, s(self, 1)?);
                let x = self.src64(inst, 2)?;
                let i64t = self.s.m.int(64);
                self.s.flags |= flags::INT64;
                let a = self.s.m.cast(c, Cast::ZExt, a, i64t);
                let b = self.s.m.cast(c, Cast::ZExt, b, i64t);
                let product = self.s.m.bin(c, Bin::Mul, a, b);
                let r = self.s.m.bin(c, Bin::Add, product, x);
                let carry = self.s.m.cmp(c, pred::IULT, r, x);
                let Some(Operand::Vector { reg, .. }) = v.dst else {
                    return Err("a 64-bit result");
                };
                let (lo, hi) = self.split64(r);
                self.write(inst, Reg::V(reg), lo, guard);
                self.write(inst, Reg::V(reg + 1), hi, guard);
                if let Some(Operand::Scalar { code, .. }) = v.carry
                    && let Some(w) = inst.write(Reg::S(code))
                {
                    self.lane_bits.insert(w, carry);
                }
                for &(_, w) in &inst.writes {
                    self.vals
                        .entry(w)
                        .or_insert(Val::Missing("a lane mask read as data"));
                }
                Ok(())
            }
            "v_lshlrev_b64" | "v_lshrrev_b64" | "v_ashrrev_i64" => {
                let n = s(self, 0)?;
                let x = self.src64(inst, 1)?;
                let i64t = self.s.m.int(64);
                let k63 = self.s.m.i32(63);
                let n = self.s.m.bin(c, Bin::And, n, k63);
                let n = self.s.m.cast(c, Cast::ZExt, n, i64t);
                let op = match name {
                    "v_lshlrev_b64" => Bin::Shl,
                    "v_lshrrev_b64" => Bin::LShr,
                    _ => Bin::AShr,
                };
                let r = self.s.m.bin(c, op, x, n);
                let Some(Operand::Vector { reg, .. }) = v.dst else {
                    return Err("a 64-bit result");
                };
                let (lo, hi) = self.split64(r);
                self.write(inst, Reg::V(reg), lo, guard);
                self.write(inst, Reg::V(reg + 1), hi, guard);
                Ok(())
            }
            "v_cubeid_f32" | "v_cubesc_f32" | "v_cubetc_f32" | "v_cubema_f32" => {
                // Cube-map face coordinates (AMD's ISA): the major axis is z
                // when |z| >= |x| and |z| >= |y|, else y when |y| >= |x|,
                // else x.
                let (x, y, z) = (f(self, 0)?, f(self, 1)?, f(self, 2)?);
                let (ax, ay, az) = (self.unary(6, x), self.unary(6, y), self.unary(6, z));
                let zx = self.s.m.cmp(c, pred::OGE, az, ax);
                let zy = self.s.m.cmp(c, pred::OGE, az, ay);
                let zmaj = self.s.m.bin(c, Bin::And, zx, zy);
                let ymaj = self.s.m.cmp(c, pred::OGE, ay, ax);
                let zero = self.s.m.f32(0);
                let neg = |l: &mut Self, v: V| l.s.m.cmp(c, pred::OLT, v, zero);
                let minus = |l: &mut Self, v: V| {
                    let z = l.s.m.f32(0x8000_0000);
                    l.s.m.bin(c, Bin::Sub, z, v)
                };
                let pick = |l: &mut Self, zv: V, yv: V, xv: V| {
                    let t = l.s.m.select(c, ymaj, yv, xv);
                    l.s.m.select(c, zmaj, zv, t)
                };
                let r = match name {
                    "v_cubeid_f32" => {
                        let k = |l: &mut Self, v: f32| l.s.m.f32(v.to_bits());
                        let (nz, ny, nx) = (neg(self, z), neg(self, y), neg(self, x));
                        let (f5, f4, f3, f2, f1, f0) = (
                            k(self, 5.0),
                            k(self, 4.0),
                            k(self, 3.0),
                            k(self, 2.0),
                            k(self, 1.0),
                            k(self, 0.0),
                        );
                        let zf = self.s.m.select(c, nz, f5, f4);
                        let yf = self.s.m.select(c, ny, f3, f2);
                        let xf = self.s.m.select(c, nx, f1, f0);
                        pick(self, zf, yf, xf)
                    }
                    "v_cubesc_f32" => {
                        let (nz, nx) = (neg(self, z), neg(self, x));
                        let (mx, mz) = (minus(self, x), minus(self, z));
                        let zf = self.s.m.select(c, nz, mx, x);
                        let xf = self.s.m.select(c, nx, z, mz);
                        pick(self, zf, x, xf)
                    }
                    "v_cubetc_f32" => {
                        let ny = neg(self, y);
                        let (my, mz) = (minus(self, y), minus(self, z));
                        let yf = self.s.m.select(c, ny, mz, z);
                        pick(self, my, yf, my)
                    }
                    _ => {
                        let t = pick(self, z, y, x);
                        let two = self.s.m.f32(2.0f32.to_bits());
                        self.s.m.bin(c, Bin::Mul, t, two)
                    }
                };
                float(self, r)
            }
            "v_movrels_b32" | "v_movreld_b32" | "v_movrelsd_b32" => {
                // M0 indexes the source (movrels), the destination (movreld)
                // or both, from the encoded register up to the program's
                // VGPR count (the registers the instruction reads or writes).
                let m0 = self.i32_of(inst.read(Reg::S(crate::ir::M0)).ok_or("M0")?)?;
                let (
                    Some(&Operand::Vector { reg: sreg, .. }),
                    Some(Operand::Vector { reg: dreg, .. }),
                ) = (v.src.first(), v.dst)
                else {
                    return Err("an M0-relative move");
                };
                let indexed_src = name != "v_movreld_b32";
                let value = if indexed_src {
                    let mut regs = Vec::new();
                    for k in 0..=255u8.saturating_sub(sreg) {
                        let Some(x) = inst.read(Reg::V(sreg + k)) else {
                            break;
                        };
                        regs.push(self.i32_of(x)?);
                    }
                    self.indexed_read(c, m0, regs)
                } else {
                    s(self, 0)?
                };
                if name == "v_movrels_b32" {
                    return int(self, value);
                }
                for k in 0..=255u8.saturating_sub(dreg) {
                    let Some(_) = inst.write(Reg::V(dreg + k)) else {
                        break;
                    };
                    let old = match inst.read(Reg::V(dreg + k)) {
                        Some(o) => self.i32_of(o)?,
                        None => self.s.m.i32(0),
                    };
                    let kk = self.s.m.i32(u32::from(k));
                    let is = self.s.m.cmp(c, pred::EQ, m0, kk);
                    let x = self.s.m.select(c, is, value, old);
                    self.write_placed(inst, Reg::V(dreg + k), x, guard);
                }
                Ok(())
            }
            "v_swap_b32" => {
                let (
                    Some(&Operand::Vector { reg: sreg, .. }),
                    Some(Operand::Vector { reg: dreg, .. }),
                ) = (v.src.first(), v.dst)
                else {
                    return Err("v_swap_b32");
                };
                let a = self.i32_of(inst.read(Reg::V(dreg)).ok_or("v_swap_b32")?)?;
                let b = self.i32_of(inst.read(Reg::V(sreg)).ok_or("v_swap_b32")?)?;
                self.write_placed(inst, Reg::V(dreg), b, guard);
                if dreg != sreg {
                    self.write_placed(inst, Reg::V(sreg), a, guard);
                }
                Ok(())
            }
            "v_ffbh_u32" | "v_ffbh_i32" => {
                // Counted from the top bit, -1 when none (DXIL's too).
                let a = s(self, 0)?;
                let op = if name == "v_ffbh_u32" { 33 } else { 34 };
                let r = self
                    .s
                    .op(c, "unaryBits.i32", Attr::ReadNone, self.s.t.i32, op, &[a]);
                int(self, r)
            }
            "v_mov_b32" => {
                if v.abs != 0 || v.neg != 0 || v.clamp || v.omod != 0 {
                    let a = f(self, 0)?;
                    return float(self, a);
                }
                let src_f16 = match v.src.first() {
                    Some(&Operand::Vector { reg, .. }) => inst.read(Reg::V(reg)),
                    Some(&Operand::Scalar { code, .. }) => inst.read(Reg::S(code)),
                    _ => None,
                }
                .and_then(|val| self.f16_vals.get(&val).copied());
                let a = s(self, 0)?;
                int(self, a)?;
                if guard.is_none()
                    && Self::sdwa_dst(inst).is_none()
                    && let Some(pair) = src_f16
                    && let Some(Operand::Vector { reg, .. }) = v.dst
                    && let Some(new) = inst.write(Reg::V(reg))
                {
                    self.f16_vals.insert(new, pair);
                }
                Ok(())
            }
            "v_add_f32" | "v_sub_f32" | "v_subrev_f32" | "v_mul_f32" | "v_mul_legacy_f32"
            | "v_max_f32" | "v_min_f32" => {
                let (a, bb) = (f(self, 0)?, f(self, 1)?);
                let fm = super::fast_math();
                let r = match name {
                    "v_add_f32" => self.s.m.bin_flags(c, Bin::Add, a, bb, fm),
                    "v_sub_f32" => self.s.m.bin_flags(c, Bin::Sub, a, bb, fm),
                    "v_subrev_f32" => self.s.m.bin_flags(c, Bin::Sub, bb, a, fm),
                    "v_mul_f32" => self.s.m.bin_flags(c, Bin::Mul, a, bb, fm),
                    "v_mul_legacy_f32" => self.legacy_mul(inst, a, bb),
                    "v_max_f32" => self.max_min(true, a, bb),
                    _ => self.max_min(false, a, bb),
                };
                float(self, r)
            }
            "v_fma_f32" | "v_fmaak_f32" | "v_fmamk_f32" => {
                // shortcut: DXIL has no fused f32 multiply-add; FMad lets the driver fuse.
                let (a, bb, cc) = (f(self, 0)?, f(self, 1)?, f(self, 2)?);
                let r = self.fmad(a, bb, cc);
                float(self, r)
            }
            "v_div_scale_f32" => {
                // RDNA2 ISA: src0 = value to scale, src1 = denominator, src2 = numerator.
                let (a, den, num) = (f(self, 0)?, f(self, 1)?, f(self, 2)?);
                let (ai, ni, di) = (self.as_int(a), self.as_int(num), self.as_int(den));
                let (k23, k255, kabs) = (
                    self.s.m.i32(23),
                    self.s.m.i32(0xFF),
                    self.s.m.i32(0x7FFF_FFFF),
                );
                let (zero, k23_exp, k232_exp, k96) = (
                    self.s.m.i32(0),
                    self.s.m.i32(23),
                    self.s.m.i32(232),
                    self.s.m.i32(96),
                );
                let exp_of = |l: &mut Self, x: V| {
                    let s = l.s.m.bin(c, Bin::LShr, x, k23);
                    l.s.m.bin(c, Bin::And, s, k255)
                };
                let (e1, e2) = (exp_of(self, ni), exp_of(self, di));
                let n_abs = self.s.m.bin(c, Bin::And, ni, kabs);
                let d_abs = self.s.m.bin(c, Bin::And, di, kabs);
                let z1 = self.s.m.cmp(c, pred::EQ, n_abs, zero);
                let z2 = self.s.m.cmp(c, pred::EQ, d_abs, zero);
                let any_zero = self.s.m.bin(c, Bin::Or, z1, z2);
                let special = {
                    let s1 = self.s.m.cmp(c, pred::EQ, e1, k255);
                    let s2 = self.s.m.cmp(c, pred::EQ, e2, k255);
                    let a12 = self.s.m.bin(c, Bin::Or, s1, s2);
                    self.s.m.bin(c, Bin::Or, a12, any_zero)
                };
                let is_den = self.s.m.cmp(c, pred::EQ, ai, di);
                let diff = self.s.m.bin(c, Bin::Sub, e2, e1);
                let den_tiny = self.s.m.cmp(c, pred::IULE, e2, k23_exp);
                let den_huge = self.s.m.cmp(c, pred::IUGE, e2, k232_exp);
                let num_tiny_exp = self.s.m.cmp(c, pred::IULE, e1, k23_exp);
                let num_huge = self.s.m.cmp(c, pred::IUGE, e1, k232_exp);
                let num_gap = self.s.m.cmp(c, pred::SGE, diff, k96);
                let not_den_huge = {
                    let t = self.s.m.bool(true);
                    self.s.m.bin(c, Bin::Xor, den_huge, t)
                };
                let num_gap = self.s.m.bin(c, Bin::And, num_gap, not_den_huge);
                let num_tiny = self.s.m.bin(c, Bin::Or, num_tiny_exp, num_gap);
                let up_raw = self.s.m.select(c, is_den, den_tiny, num_tiny);
                let dn_raw = self.s.m.select(c, is_den, den_huge, num_huge);
                let not_special = {
                    let t = self.s.m.bool(true);
                    self.s.m.bin(c, Bin::Xor, special, t)
                };
                let up = self.s.m.bin(c, Bin::And, up_raw, not_special);
                let dn = self.s.m.bin(c, Bin::And, dn_raw, not_special);
                let uncancelled = {
                    let x_tiny = self.s.m.bin(c, Bin::Xor, den_tiny, num_tiny);
                    let x_huge = self.s.m.bin(c, Bin::Xor, den_huge, num_huge);
                    self.s.m.bin(c, Bin::Or, x_tiny, x_huge)
                };
                let flag_raw = self.s.m.select(c, is_den, uncancelled, up_raw);
                let flag = self.s.m.bin(c, Bin::And, flag_raw, not_special);
                let k_up = self.s.m.f32(0x5F80_0000);
                let k_dn = self.s.m.f32(0x1F80_0000);
                let a_up = self.s.m.bin(c, Bin::Mul, a, k_up);
                let a_dn = self.s.m.bin(c, Bin::Mul, a, k_dn);
                let r = self.s.m.select(c, dn, a_dn, a);
                let r = self.s.m.select(c, up, a_up, r);
                let qnan = self.s.m.f32(0x7FC0_0000);
                let r = self.s.m.select(c, any_zero, qnan, r);
                float(self, r)?;
                if let Some(Operand::Scalar { code, .. }) = v.carry
                    && let Some(w) = inst.write(Reg::S(code))
                {
                    self.lane_bits.insert(w, flag);
                }
                for &(_, w) in &inst.writes {
                    self.vals
                        .entry(w)
                        .or_insert(Val::Missing("a lane mask read as data"));
                }
                Ok(())
            }
            "v_div_fmas_f32" => {
                let (a, bb, cc) = (f(self, 0)?, f(self, 1)?, f(self, 2)?);
                let m = inst
                    .read(Reg::S(crate::ir::VCC))
                    .and_then(|v| self.x.st.masks.get(&v).copied())
                    .ok_or("v_div_fmas_f32 without VCC")?;
                let vcc = self.boolean(m, c)?;
                let tmp = self.fmad(a, bb, cc);
                let ci = self.as_int(cc);
                let (k23, k255, k128) = (self.s.m.i32(23), self.s.m.i32(0xFF), self.s.m.i32(128));
                let sh = self.s.m.bin(c, Bin::LShr, ci, k23);
                let exp = self.s.m.bin(c, Bin::And, sh, k255);
                let exp_ge = self.s.m.cmp(c, pred::IUGE, exp, k128);
                let (k_up, k_dn) = (self.s.m.f32(0x5F80_0000), self.s.m.f32(0x1F80_0000));
                let scale = self.s.m.select(c, exp_ge, k_up, k_dn);
                let scaled = self.s.m.bin(c, Bin::Mul, tmp, scale);
                let r = self.s.m.select(c, vcc, scaled, tmp);
                float(self, r)
            }
            "v_div_fixup_f32" => {
                let (q, den, num) = (f(self, 0)?, f(self, 1)?, f(self, 2)?);
                let (qi, di, ni) = (self.as_int(q), self.as_int(den), self.as_int(num));
                let (ksign, kabs, kinf) = (
                    self.s.m.i32(0x8000_0000),
                    self.s.m.i32(0x7FFF_FFFF),
                    self.s.m.i32(0x7F80_0000),
                );
                let (kqnan_bit, kneg_qnan, zero) = (
                    self.s.m.i32(0x0040_0000),
                    self.s.m.i32(0xFFC0_0000),
                    self.s.m.i32(0),
                );
                let sign = {
                    let x = self.s.m.bin(c, Bin::Xor, ni, di);
                    self.s.m.bin(c, Bin::And, x, ksign)
                };
                let q_abs = self.s.m.bin(c, Bin::And, qi, kabs);
                let d_abs = self.s.m.bin(c, Bin::And, di, kabs);
                let n_abs = self.s.m.bin(c, Bin::And, ni, kabs);
                let q_nan = self.s.m.cmp(c, pred::IUGT, q_abs, kinf);
                let d_nan = self.s.m.cmp(c, pred::IUGT, d_abs, kinf);
                let n_nan = self.s.m.cmp(c, pred::IUGT, n_abs, kinf);
                let d_inf = self.s.m.cmp(c, pred::EQ, d_abs, kinf);
                let n_inf = self.s.m.cmp(c, pred::EQ, n_abs, kinf);
                let d_zero = self.s.m.cmp(c, pred::EQ, d_abs, zero);
                let n_zero = self.s.m.cmp(c, pred::EQ, n_abs, zero);
                let both_inf = self.s.m.bin(c, Bin::And, n_inf, d_inf);
                let both_zero = self.s.m.bin(c, Bin::And, n_zero, d_zero);
                let invalid = self.s.m.bin(c, Bin::Or, both_inf, both_zero);
                let make_inf = self.s.m.bin(c, Bin::Or, n_inf, d_zero);
                let make_zero = self.s.m.bin(c, Bin::Or, d_inf, n_zero);
                let signed_q = self.s.m.bin(c, Bin::Or, sign, q_abs);
                let signed_inf = self.s.m.bin(c, Bin::Or, sign, kinf);
                let n_qnan = self.s.m.bin(c, Bin::Or, ni, kqnan_bit);
                let d_qnan = self.s.m.bin(c, Bin::Or, di, kqnan_bit);
                // Priority (highest to lowest): n_nan, d_nan, invalid (0/0 or
                // Inf/Inf), make_inf (n_inf or d_zero), make_zero (d_inf or
                // n_zero), q_nan (overflowed quotient -> signed Inf), signed_q.
                // `q_nan` must stay below `make_zero` because `v_div_scale_f32`
                // and `v_fma_f32(-Inf, 0, 1)` produce qNaN on `0 / x` and `x / Inf`.
                let r = self.s.m.select(c, q_nan, signed_inf, signed_q);
                let r = self.s.m.select(c, make_zero, sign, r);
                let r = self.s.m.select(c, make_inf, signed_inf, r);
                let r = self.s.m.select(c, invalid, kneg_qnan, r);
                let r = self.s.m.select(c, d_nan, d_qnan, r);
                let r = self.s.m.select(c, n_nan, n_qnan, r);
                let rf = self.as_float(r);
                float(self, rf)
            }
            "v_fmac_f32" | "v_mac_f32" | "v_mac_legacy_f32" => {
                let (a, bb) = (f(self, 0)?, f(self, 1)?);
                let Some(Operand::Vector { reg, .. }) = v.dst else {
                    return Err("an accumulator");
                };
                let acc = inst.read(Reg::V(reg)).ok_or("an accumulator")?;
                let acc = match self.floats.get(&acc) {
                    Some(&x) => x,
                    None => {
                        let x = self.i32_of(acc)?;
                        self.as_float(x)
                    }
                };
                let fm = super::fast_math();
                let r = match name {
                    "v_fmac_f32" => self.fmad(a, bb, acc),
                    "v_mac_f32" => {
                        let m = self.s.m.bin_flags(c, Bin::Mul, a, bb, fm);
                        self.s.m.bin_flags(c, Bin::Add, m, acc, fm)
                    }
                    _ => {
                        let m = self.legacy_mul(inst, a, bb);
                        self.s.m.bin_flags(c, Bin::Add, m, acc, fm)
                    }
                };
                float(self, r)
            }
            "v_mad_f32" | "v_madak_f32" | "v_madmk_f32" | "v_mad_legacy_f32" => {
                let (a, bb, cc) = (f(self, 0)?, f(self, 1)?, f(self, 2)?);
                let fm = super::fast_math();
                let m = if name == "v_mad_legacy_f32" {
                    self.legacy_mul(inst, a, bb)
                } else {
                    self.s.m.bin_flags(c, Bin::Mul, a, bb, fm)
                };
                let r = self.s.m.bin_flags(c, Bin::Add, m, cc, fm);
                float(self, r)
            }
            "v_med3_f32" if self.float_mode.ieee == IeeeMode::Fixed(true) => {
                let words = self.med3_ieee_words(inst)?;
                let r = self.med3_ieee(words);
                float(self, r)
            }
            "v_med3_f32" if self.ieee.reads.contains(&self.cur_site) => {
                let r = self.med3_runtime_ieee(inst, v.omod)?;
                float(self, r)
            }
            "v_max3_f32" | "v_min3_f32" | "v_med3_f32" => {
                let (a, bb, cc) = (f(self, 0)?, f(self, 1)?, f(self, 2)?);
                let r = match name {
                    "v_max3_f32" => {
                        let t = self.max_min(true, a, bb);
                        self.max_min(true, t, cc)
                    }
                    "v_min3_f32" => {
                        let t = self.max_min(false, a, bb);
                        self.max_min(false, t, cc)
                    }
                    _ => self.med3(a, bb, cc),
                };
                float(self, r)
            }
            "v_rcp_f32" | "v_rcp_iflag_f32" => {
                // The host's f32 divide is not exact (D3D allows 2.5 ULP; NVIDIA's `1/x` is
                // off by one ULP for some x). Where a rounding to a whole number reads the
                // reciprocal soon after ([`Self::rcp_quantized`]) that ULP can be a
                // whole step: the title takes `ceil(w * rcp(w / 2))` for a scale of 2, which
                // one ULP high makes 3 (1/984 at a 1968 wide render). There the quotient is
                // corrected to the rounded reciprocal ([`Self::rcp_rounded`]); about 1 in 90
                // of the title's reciprocals. `v_rcp_iflag_f32` is left as it is: its common use
                // is the unsigned divide's estimate, which the divide corrects itself (its
                // `rcp -> mul -> cvt_u32` would match the walk and pay for nothing).
                let a = f(self, 0)?;
                let one = self.s.m.f32(1.0f32.to_bits());
                let r = if inst.name() == "v_rcp_f32" && self.rcp_quantized(inst) {
                    let r = self.s.m.bin(c, Bin::SDiv, one, a);
                    self.rcp_rounded(a, r)
                } else {
                    self.s.m.bin_flags(c, Bin::SDiv, one, a, super::fast_math())
                };
                float(self, r)
            }
            "v_rsq_f32" | "v_sqrt_f32" | "v_log_f32" | "v_exp_f32" | "v_fract_f32"
            | "v_trunc_f32" | "v_floor_f32" | "v_ceil_f32" | "v_rndne_f32" | "v_sin_f32"
            | "v_cos_f32" => {
                let a = f(self, 0)?;
                let op = match name {
                    "v_rsq_f32" => 25,
                    "v_sqrt_f32" => 24,
                    "v_log_f32" => 23,
                    "v_exp_f32" => 21,
                    "v_fract_f32" => 22,
                    "v_trunc_f32" => 29,
                    "v_floor_f32" => 27,
                    "v_ceil_f32" => 28,
                    "v_rndne_f32" => 26,
                    "v_sin_f32" => 13,
                    _ => 12,
                };
                let r = match op {
                    12 | 13 => self.trig_turns(a, op == 12),
                    22 => self.fract(a, 1.0, f32::from_bits(0x3F7F_FFFF)),
                    _ => self.unary(op, a),
                };
                float(self, r)
            }
            "v_cvt_i32_f32" | "v_cvt_u32_f32" | "v_cvt_flr_i32_f32" | "v_cvt_rpi_i32_f32" => {
                let mut a = f(self, 0)?;
                if name == "v_cvt_rpi_i32_f32" {
                    let h = self.s.m.f32(0.5f32.to_bits());
                    a = self.s.m.bin(c, Bin::Add, a, h);
                }
                if name != "v_cvt_i32_f32" && name != "v_cvt_u32_f32" {
                    a = self.unary(27, a);
                }
                // D3D's conversions saturate and give 0 for NaN, as the
                // hardware does (checked on the RX 6700 XT and WARP).
                let op = if name == "v_cvt_u32_f32" {
                    Cast::FpToUi
                } else {
                    Cast::FpToSi
                };
                let r = self.s.m.cast(c, op, a, self.s.t.i32);
                int(self, r)
            }
            "v_permlane16_b32" | "v_permlanex16_b32" => {
                // Each lane reads src0 of a lane of its own 32-lane half,
                // picked by nibble (lane & 15) of {src2, src1}: within its
                // own row of 16 (`v_permlane16`) or the other row of its
                // half (`v_permlanex16`). The pick stays inside a half, so a
                // console wave of 64 run as two host waves of 32 needs no
                // exchange.
                // shortcut: a source lane with EXEC clear is read as the host
                // gives it (the console keeps vdst unless op_sel's fetch
                // inactive bit is set).
                self.cross_lane(false)?;
                let x = s(self, 0)?;
                let (s1, s2) = (s(self, 1)?, s(self, 2)?);
                let i32t = self.s.t.i32;
                let lane = self.s.op(c, "waveGetLaneIndex", Attr::ReadOnly, i32t, 111, &[]);
                let [k15, k8, k7, k2, k16, not31, not15] =
                    [15, 8, 7, 2, 16, !31, !15].map(|x| self.s.m.i32(x));
                let low = self.s.m.bin(c, Bin::And, lane, k15);
                // nibble `low` of the 64-bit selector: src1 holds lanes 0-7
                let hi_word = self.s.m.cmp(c, pred::IUGE, low, k8);
                let word = self.s.m.select(c, hi_word, s2, s1);
                let n = self.s.m.bin(c, Bin::And, low, k7);
                let sh = self.s.m.bin(c, Bin::Shl, n, k2);
                let pick = self.s.m.bin(c, Bin::LShr, word, sh);
                let pick = self.s.m.bin(c, Bin::And, pick, k15);
                let row = if name == "v_permlanex16_b32" {
                    // the other row of this half
                    let half = self.s.m.bin(c, Bin::And, lane, not31);
                    let other = self.s.m.bin(c, Bin::And, lane, k16);
                    let other = self.s.m.bin(c, Bin::Xor, other, k16);
                    self.s.m.bin(c, Bin::Or, half, other)
                } else {
                    self.s.m.bin(c, Bin::And, lane, not15)
                };
                let from = self.s.m.bin(c, Bin::Or, row, pick);
                let r = self.read_lane(x, from);
                int(self, r)
            }
            "v_cvt_f32_f64" => {
                let (lo, hi) = self.f64_pair(inst, 0)?;
                let bits = self.f64_to_f32_bits(lo, hi);
                let r = self.as_float(bits);
                float(self, r)
            }
            "v_cvt_f32_i32" | "v_cvt_f32_u32" | "v_cvt_f32_ubyte0" | "v_cvt_f32_ubyte1"
            | "v_cvt_f32_ubyte2" | "v_cvt_f32_ubyte3" => {
                let mut a = s(self, 0)?;
                if let Some(n) = name.strip_prefix("v_cvt_f32_ubyte") {
                    let sh = self.s.m.i32(8 * u32::from(n.as_bytes()[0] - b'0'));
                    let ff = self.s.m.i32(0xff);
                    a = self.s.m.bin(c, Bin::LShr, a, sh);
                    a = self.s.m.bin(c, Bin::And, a, ff);
                }
                let op = if name == "v_cvt_f32_i32" {
                    Cast::SiToFp
                } else {
                    Cast::UiToFp
                };
                let r = self.s.m.cast(c, op, a, self.s.t.f32);
                float(self, r)
            }
            "v_fma_mix_f32" | "v_fma_mixlo_f16" | "v_fma_mixhi_f16" => {
                // Each source is f32, or with op_sel_hi the low (op_sel: high)
                // f16 half; neg_hi is the absolute value here.
                let mut xs = Vec::new();
                let native_f16 = self.native_f16_on();
                for i in 0..3 {
                    let op = v.src.get(i).ok_or("a missing operand")?;
                    let mut x = if v.opsel_hi >> i & 1 != 0 {
                        if native_f16 {
                            let h = self.half_of_operand(inst, op, v.opsel >> i & 1 != 0)?;
                            self.s.m.cast(c, Cast::FpExt, h, self.s.t.f32)
                        } else {
                            let x = self.f16_operand(inst, op)?;
                            let h = if v.opsel >> i & 1 != 0 {
                                let k16 = self.s.m.i32(16);
                                self.s.m.bin(c, Bin::LShr, x, k16)
                            } else {
                                x
                            };
                            self.s
                                .op(c, "legacyF16ToF32", Attr::ReadNone, self.s.t.f32, 131, &[h])
                        }
                    } else {
                        let x = self.operand(inst, op)?;
                        self.as_float(x)
                    };
                    if v.neg_hi >> i & 1 != 0 {
                        x = self.unary(6, x);
                    }
                    if v.neg >> i & 1 != 0 {
                        let z = self.s.m.f32(0x8000_0000);
                        x = self.s.m.bin(c, Bin::Sub, z, x);
                    }
                    xs.push(x);
                }
                let mut r = self.fmad(xs[0], xs[1], xs[2]);
                if name == "v_fma_mix_f32" {
                    return float(self, r);
                }
                if v.clamp {
                    r = self.unary(7, r);
                }
                // The f16 result goes to one half; the other half stays.
                let Some(Operand::Vector { reg, .. }) = v.dst else {
                    return Err("a mixed-precision result");
                };
                if native_f16 {
                    // Narrowed on the bits as the software path does ([`Self::f16_narrow`]),
                    // not with the host's `fptrunc`, whose rounding of a halfway value is the
                    // driver's: the result then matches the non-native path by construction.
                    let h = self.f16_narrow(r);
                    let h_val = self.i32_low16_to_half(h);
                    let old_val = inst.read(Reg::V(reg));
                    let old = match old_val.map(|o| self.i32_of(o)) {
                        Some(Ok(o)) => o,
                        _ => self.s.m.i32(0),
                    };
                    let hi_dst = name == "v_fma_mixhi_f16";
                    let (keep, shifted) = if hi_dst {
                        let k16 = self.s.m.i32(16);
                        (0xFFFF, self.s.m.bin(c, Bin::Shl, h, k16))
                    } else {
                        (0xFFFF_0000, h)
                    };
                    let keep = self.s.m.i32(keep);
                    let old = self.s.m.bin(c, Bin::And, old, keep);
                    let x = self.s.m.bin(c, Bin::Or, old, shifted);
                    self.write(inst, Reg::V(reg), x, guard);
                    if guard.is_none()
                        && let Some(new) = inst.write(Reg::V(reg))
                    {
                        let mut pair = old_val
                            .and_then(|o| self.f16_vals.get(&o).copied())
                            .unwrap_or([None, None]);
                        pair[usize::from(hi_dst)] = Some(h_val);
                        self.f16_vals.insert(new, pair);
                    }
                    return Ok(());
                }
                // An old value with none of its own (a first interpolation half the second
                // half recomputes) keeps zero, as in `write_half`.
                let old = match inst.read(Reg::V(reg)).map(|o| self.i32_of(o)) {
                    Some(Ok(o)) => o,
                    _ => self.s.m.i32(0),
                };
                let h = self.f16_narrow(r);
                let (keep, h) = if name == "v_fma_mixhi_f16" {
                    let k16 = self.s.m.i32(16);
                    (0xFFFF, self.s.m.bin(c, Bin::Shl, h, k16))
                } else {
                    (0xFFFF_0000, h)
                };
                let keep = self.s.m.i32(keep);
                let old = self.s.m.bin(c, Bin::And, old, keep);
                let x = self.s.m.bin(c, Bin::Or, old, h);
                self.write(inst, Reg::V(reg), x, guard);
                Ok(())
            }
            "v_cvt_pkrtz_f16_f32" => {
                let (a, bb) = (f(self, 0)?, f(self, 1)?);
                if self.native_f16_on() {
                    let lo_i = self.f16_bits(a, true);
                    let hi_i = self.f16_bits(bb, true);
                    let lo = self.i32_low16_to_half(lo_i);
                    let hi = self.i32_low16_to_half(hi_i);
                    return self.write_packed_f16(inst, lo, hi, guard);
                }
                // (toward zero whatever MODE says)
                let lo = self.f16_bits(a, true);
                let hi = self.f16_bits(bb, true);
                let sh = self.s.m.i32(16);
                let hi = self.s.m.bin(c, Bin::Shl, hi, sh);
                let r = self.s.m.bin(c, Bin::Or, lo, hi);
                int(self, r)
            }
            "v_cvt_f16_f32" if v.opsel == 0 => {
                // Rounded as MODE says (nearest even by default) into the low half
                // ([`Self::f16_narrow`]).
                let mut a = f(self, 0)?;
                if self.native_f16_on() {
                    let fm = super::fast_math();
                    match v.omod {
                        0 => {}
                        k => {
                            let kf = self.s.m.f32([1.0f32, 2.0, 4.0, 0.5][usize::from(k)].to_bits());
                            a = self.s.m.bin_flags(self.cur, Bin::Mul, a, kf, fm);
                        }
                    }
                    if v.clamp {
                        a = self.unary(7, a);
                    }
                    let r = self.f16_narrow(a);
                    let h = self.i32_low16_to_half(r);
                    return self.write_half_f16(inst, h, guard);
                }
                let r = self.f16_narrow(a);
                let Some(Operand::Vector { reg, .. }) = v.dst else {
                    return Err("a 16-bit result outside a VGPR");
                };
                let r = self.low_half(inst, reg, r);
                int(self, r)
            }
            "v_pack_b32_f16" => {
                // Two f16 sources (op_sel: their high halves; abs and neg on
                // the sign bit) into the low and high half.
                if self.native_f16_on() && v.abs == 0 && v.neg == 0 {
                    let mut hs = Vec::with_capacity(2);
                    for k in 0..2 {
                        let op = v.src.get(k).ok_or("a missing operand")?;
                        let h = self.half_of_operand(inst, op, v.opsel >> k & 1 != 0)?;
                        hs.push(h);
                    }
                    return self.write_packed_f16(inst, hs[0], hs[1], guard);
                }
                let mut halves = Vec::new();
                for k in 0..2 {
                    let op = v.src.get(k).ok_or("a missing operand")?;
                    let mut x = self.f16_operand(inst, op)?;
                    if v.opsel >> k & 1 != 0 {
                        let k16 = self.s.m.i32(16);
                        x = self.s.m.bin(c, Bin::LShr, x, k16);
                    }
                    let mask = if v.abs >> k & 1 != 0 { 0x7FFF } else { 0xFFFF };
                    let mask = self.s.m.i32(mask);
                    x = self.s.m.bin(c, Bin::And, x, mask);
                    if v.neg >> k & 1 != 0 {
                        let sign = self.s.m.i32(0x8000);
                        x = self.s.m.bin(c, Bin::Xor, x, sign);
                    }
                    halves.push(x);
                }
                let k16 = self.s.m.i32(16);
                let hi = self.s.m.bin(c, Bin::Shl, halves[1], k16);
                let r = self.s.m.bin(c, Bin::Or, halves[0], hi);
                int(self, r)
            }
            "v_cvt_f32_f16" if v.opsel == 0 => {
                if self.native_f16_on() {
                    let h = self.half_src_f16(inst, 0)?;
                    let r = self.s.m.cast(self.cur, Cast::FpExt, h, self.s.t.f32);
                    return float(self, r);
                }
                let a = s(self, 0)?;
                let r = self
                    .s
                    .op(c, "legacyF16ToF32", Attr::ReadNone, self.s.t.f32, 131, &[a]);
                float(self, r)
            }
            "v_cndmask_b32" => {
                let mask = match v.src.get(2) {
                    Some(&Operand::Scalar { code, .. }) => inst.read(Reg::S(code)),
                    _ => None,
                };
                const UNTRACKED: Why = "a select on an untracked mask";
                // a select among values made of scalars: on the compare's answer, which every
                // thread has, not on the lane's bit of the mask (clear outside EXEC)
                let answer = match mask {
                    Some(m) if self.free_on && self.free_bits.contains(&m) => self.lane_bits.get(&m).copied(),
                    _ => None,
                };
                if answer.is_none() {
                    self.free_on = false;
                }
                let cond = match mask.and_then(|m| self.x.st.masks.get(&m).copied()) {
                    _ if answer.is_some() => answer.expect("checked"),
                    Some(m) => self.boolean(m, c)?,
                    // A mask the code holds as a number (a constant bit
                    // pattern: every other lane, every other pair...):
                    // this lane's bit of it. Exact where host lanes are
                    // the console's.
                    None if self.mask_data == MaskData::Console => {
                        // Each host wave taken as a wave of its own has no
                        // console lane numbers to pick the bits by.
                        if self.local {
                            return Err("a constant lane mask in a half-wave");
                        }
                        let m = mask.ok_or(UNTRACKED)?;
                        let lo = self.i32_of(m).map_err(|_| UNTRACKED)?;
                        // wave64: the register after it holds lanes 32-63.
                        let high = match v.src.get(2) {
                            Some(&Operand::Scalar { code, .. }) if self.x.native.wave64 => {
                                Some(inst.read(Reg::S(code + 1)).ok_or(UNTRACKED)?)
                            }
                            _ => None,
                        };
                        let hi = match high {
                            Some(h) => Some(self.i32_of(h).map_err(|_| UNTRACKED)?),
                            None => None,
                        };
                        self.cross_lane(false)?;
                        self.lane_bit(c, lo, hi)
                    }
                    None => return Err(UNTRACKED),
                };
                if v.abs != 0 || v.neg != 0 {
                    let (a, bb) = (f(self, 0)?, f(self, 1)?);
                    let r = self.s.m.select(c, cond, bb, a);
                    return float(self, r);
                }
                let p0 = if !v.clamp && v.omod == 0 {
                    match v.src.first() {
                        Some(&Operand::Vector { reg, .. }) => inst.read(Reg::V(reg)).and_then(|val| self.f16_vals.get(&val).copied()),
                        Some(&Operand::Scalar { code, .. }) => inst.read(Reg::S(code)).and_then(|val| self.f16_vals.get(&val).copied()),
                        _ => None,
                    }
                } else {
                    None
                };
                let p1 = if p0.is_some() {
                    match v.src.get(1) {
                        Some(&Operand::Vector { reg, .. }) => inst.read(Reg::V(reg)).and_then(|val| self.f16_vals.get(&val).copied()),
                        Some(&Operand::Scalar { code, .. }) => inst.read(Reg::S(code)).and_then(|val| self.f16_vals.get(&val).copied()),
                        _ => None,
                    }
                } else {
                    None
                };
                let (a, bb) = (s(self, 0)?, s(self, 1)?);
                let r = self.s.m.select(c, cond, bb, a);
                int(self, r)?;
                if guard.is_none()
                    && Self::sdwa_dst(inst).is_none()
                    && let (Some(p0), Some(p1)) = (p0, p1)
                    && let Some(Operand::Vector { reg, .. }) = v.dst
                    && let Some(new) = inst.write(Reg::V(reg))
                {
                    let mut out = [None, None];
                    for k in 0..2 {
                        if let (Some(h0), Some(h1)) = (p0[k], p1[k]) {
                            out[k] = Some(self.s.m.select(c, cond, h1, h0));
                        }
                    }
                    if out[0].is_some() || out[1].is_some() {
                        self.f16_vals.insert(new, out);
                    }
                }
                Ok(())
            }
            "v_add_co_u32" | "v_sub_co_u32" | "v_subrev_co_u32" | "v_add_co_ci_u32"
            | "v_sub_co_ci_u32" | "v_subrev_co_ci_u32" => {
                // The carry (borrow) out is a lane mask: this lane's bit.
                let (mut a, mut bb) = (s(self, 0)?, s(self, 1)?);
                if name.contains("subrev") {
                    std::mem::swap(&mut a, &mut bb);
                }
                let cin = if name.ends_with("_ci_u32") {
                    let m = match v.src.get(2) {
                        Some(&Operand::Scalar { code, .. }) => inst.read(Reg::S(code)),
                        _ => None,
                    };
                    let m = m
                        .and_then(|m| self.x.st.masks.get(&m).copied())
                        .ok_or("a carry-in from an untracked mask")?;
                    Some(self.boolean(m, c)?)
                } else {
                    None
                };
                let (r, carry) = self.add_sub_carry(c, name.starts_with("v_add"), a, bb, cin);
                int(self, r)?;
                if let Some(Operand::Scalar { code, .. }) = v.carry
                    && let Some(w) = inst.write(Reg::S(code))
                {
                    self.lane_bits.insert(w, carry);
                }
                for &(_, w) in &inst.writes {
                    self.vals
                        .entry(w)
                        .or_insert(Val::Missing("a lane mask read as data"));
                }
                Ok(())
            }
            "v_readlane_b32" => {
                let (a, lane) = (s(self, 0)?, s(self, 1)?);
                // A computed lane in a pixel or vertex program is a host lane
                // (from a mask or `v_mbcnt`); a constant one is the console's.
                if self.mask_data == MaskData::Host && !matches!(lane, V::Const(_)) {
                    self.s.flags |= flags::WAVE_OPS;
                } else {
                    self.cross_lane(false)?;
                }
                if let Some(slot) = self.exchange.as_ref().map(|e| e.0) {
                    if self.local && self.local_any {
                        // this host wave's lane of that number (lanes 32..63 are 0..31 here)
                        let k31 = self.s.m.i32(31);
                        let here = self.s.m.bin(self.cur, Bin::And, lane, k31);
                        let r = self.read_lane(a, here);
                        return int(self, r);
                    }
                    if self.local {
                        return Err("a lane read in a half-wave");
                    }
                    if self.exchange.as_ref().is_some_and(|e| e.1) {
                        // a group of 32 or fewer: the lane is in this host wave
                        let r = self.read_lane(a, lane);
                        return int(self, r);
                    }
                    // the lane that holds it may be in the other host wave: it gives it through LDS
                    if !self.all_lanes(self.cur_ir) {
                        need(self.cur_ir);
                        return Err("a lane read where not every lane runs");
                    }
                    if self.batch_slots.is_some() {
                        let r = self.lane_reads(inst, a, lane);
                        return int(self, r);
                    }
                    let cl = self.console_lane();
                    let is = self.s.m.cmp(self.cur, pred::EQ, cl, lane);
                    let k = self.exchange_pair(slot);
                    let at = self.begin_guarded(Some(is));
                    let lds = self.s.lds();
                    let ptr = self.s.m.element(self.cur, lds, k);
                    self.s.m.store(self.cur, ptr, a);
                    self.end_guarded(at, &[]);
                    let c2 = self.cur;
                    self.group_sync(c2);
                    let ptr = self.s.m.element(c2, lds, k);
                    let r = self.s.m.load(c2, ptr);
                    self.group_sync(c2);
                    return int(self, r);
                }
                let r = self.read_lane(a, lane);
                int(self, r)
            }
            "v_writelane_b32" => {
                // The lane given takes the scalar; the others keep their value.
                let (a, lane) = (s(self, 0)?, s(self, 1)?);
                let Some(Operand::Vector { reg, .. }) = v.dst else {
                    return Err("a lane write");
                };
                let old = match inst.read(Reg::V(reg)) {
                    Some(o) => self.i32_of(o)?,
                    None => self.s.m.i32(0),
                };
                self.cross_lane(false)?;
                if self.local && !self.local_any {
                    return Err("a lane write in a half-wave");
                }
                let me = self.console_lane();
                let is = self.s.m.cmp(c, pred::EQ, me, lane);
                let r = self.s.m.select(c, is, a, old);
                int(self, r)
            }
            "v_readfirstlane_b32"
                if inst
                    .writes
                    .first()
                    .is_some_and(|w| self.x.res.waterfall.reads.contains(&w.1)) =>
            {
                // A waterfall loop's read of a descriptor dword: the lane's own.
                let a = s(self, 0)?;
                int(self, a)
            }
            "v_readfirstlane_b32"
                if matches!(v.src.first(), Some(&Operand::Vector { reg, .. })
                    if inst.read(Reg::V(reg)).is_some_and(|x| self.own_bits.alike.contains(&x))) =>
            {
                // The bits a loop over a wave OR has still to visit (`own_bits`): every lane of
                // the host wave holds the same, so the first lane's is the lane's own.
                let a = s(self, 0)?;
                int(self, a)
            }
            "v_readfirstlane_b32"
                if self.made_of.reads.contains(&self.cur_site)
                    && matches!(v.src.first(), Some(&Operand::Vector { reg, .. })
                        if inst.read(Reg::V(reg)).is_some_and(|x| self.made.contains_key(&x))) =>
            {
                // A value made of scalars, which the lanes in EXEC hold: the number it was made
                // as, which every lane of the console wave computed for itself.
                let Some(&Operand::Vector { reg, .. }) = v.src.first() else { unreachable!() };
                let m = inst.read(Reg::V(reg)).and_then(|x| self.made.get(&x).copied()).expect("checked");
                int(self, m)
            }
            "v_readfirstlane_b32"
                if self.scalars.reads.contains(&(self.cur_ir, self.cur_inst))
                    && matches!(v.src.first(), Some(&Operand::Vector { reg, .. })
                        if inst.read(Reg::V(reg)).is_some_and(|x| self.free.contains_key(&x))) =>
            {
                // A value made of scalars alone, which every lane of EXEC holds: what this
                // thread's scalars make of it, with no wave operation ([`super::made`]).
                let Some(&Operand::Vector { reg, .. }) = v.src.first() else {
                    unreachable!()
                };
                let made = inst.read(Reg::V(reg)).and_then(|x| self.free.get(&x).copied()).expect("checked");
                int(self, made)
            }
            "v_readfirstlane_b32" => {
                let a = s(self, 0)?;
                // two host waves that exchange: the console's first lane may be in the other
                // one, unless every lane holds the same value
                let alike = match v.src.first() {
                    Some(&Operand::Vector { reg, .. }) => inst.read(Reg::V(reg)).is_some_and(|x| match &self.alike {
                        Some(al) => al.holds(x, self.cur_ir),
                        None => self.uniform.contains(&x),
                    }),
                    _ => true,
                };
                if alike && self.alike.is_some() {
                    // Every lane of the console wave holds the same there (`alike`), inside
                    // EXEC or not: the first lane's value is this lane's own. No other lane
                    // is asked, so it does not matter which lanes the host runs together.
                    return int(self, a);
                }
                let halves = self.exchange.as_ref().is_some_and(|e| !e.1) && !self.local;
                let g_bool = self.x.st.guards[self.cur_ir][self.cur_inst];
                let can_cache_guard = guard.is_some()
                    && g_bool.is_some()
                    && self.span.is_none()
                    && self.guard_depth == 0
                    && self.inner.get(self.cur_ir).copied().flatten().is_none();
                let r = if halves && !alike {
                    if !self.all_lanes(self.cur_ir) {
                        // shortcut: this takes the host wave's own first lane, exact when
                        // the value is the same in every lane of the console wave (the
                        // ray-tracing builder's scans read a sum of scalars this way, inside
                        // a loop whose exit is per console wave).
                        let (mine, _, _) = self.first_lane(a, guard);
                        return int(self, mine);
                    }
                    let c = self.cur;
                    if guard.is_none() && super::shader_opt() & super::bitcode::opt::FIRST != 0 {
                        // Every lane is in EXEC: the console's first lane is
                        // lane 0, which the lower half of every console wave
                        // has. No half needs to ask the other whether it has
                        // a lane (an exchange of the constant 1: two group
                        // barriers), and the lower half's value is the answer.
                        let (mine, _, _) = self.first_lane(a, None);
                        let (lo, _) = self.exchange_halves(c, mine);
                        lo
                    } else if can_cache_guard
                        && let Some((lo_b, hi_b)) = self
                            .wave64_ballots
                            .get(&(Some(self.cur_ir), g_bool.expect("checked"), false))
                            .copied()
                    {
                        // P4-4 (4.4): guard ballot already cached for this block — skip
                        // `waveActiveBallot` and exchange only `mine` (2 barriers).
                        let cl = self.console_lane();
                        let k32 = self.s.m.i32(32);
                        let is_lo = self.s.m.cmp(c, pred::IULT, cl, k32);
                        let my_half = self.s.m.select(c, is_lo, lo_b, hi_b);
                        let mine = self.first_lane_from_half_ballot(a, my_half);
                        let (lo, hi) = self.exchange_halves(c, mine);
                        let z = self.s.m.i32(0);
                        let lo_none = self.s.m.cmp(c, pred::EQ, lo_b, z);
                        let in_hi = self.s.m.cmp(c, pred::NE, hi_b, z);
                        // The upper half's lane only when the lower half has none; with
                        // neither half in EXEC the console reads lane 0 (`lo`). One select
                        // on one condition: on NVIDIA (RTX 5070 Ti, driver 610.88) the
                        // nested `in_lo ? lo : (in_hi ? hi : lo)` returned `hi` when both
                        // were false, although the DXIL is correct.
                        let use_hi = self.s.m.bin(c, Bin::And, in_hi, lo_none);
                        self.s.m.select(c, use_hi, hi, lo)
                    } else {
                        // P4-4 (4.1 + 4.4): exchange `(ballot_lo_or_has, mine)` in a single
                        // barrier pair (4 -> 2 barriers), populating `wave64_ballots` when
                        // `guard` is a top-level unguarded block boolean.
                        let (mine, any, lo_w) = self.first_lane(a, guard);
                        let i32t = self.s.t.i32;
                        let has_or_ballot = match lo_w {
                            Some(w) => w,
                            None => self.s.m.cast(c, Cast::ZExt, any, i32t),
                        };
                        let ((lo_has, hi_has), (lo, hi)) =
                            self.exchange_halves_pair(c, has_or_ballot, mine);
                        if can_cache_guard && lo_w.is_some() {
                            self.wave64_ballots.insert(
                                (Some(self.cur_ir), g_bool.expect("checked"), false),
                                (lo_has, hi_has),
                            );
                        }
                        let z = self.s.m.i32(0);
                        let lo_none = self.s.m.cmp(c, pred::EQ, lo_has, z);
                        let in_hi = self.s.m.cmp(c, pred::NE, hi_has, z);
                        // see the cached path above: one select, `lo` unless only `hi` has a lane
                        let use_hi = self.s.m.bin(c, Bin::And, in_hi, lo_none);
                        self.s.m.select(c, use_hi, hi, lo)
                    }
                } else {
                    let (mine, _, _) = self.first_lane(a, guard);
                    mine
                };
                let r = self.helper_reads_own(a, r);
                int(self, r)
            }
            _ => {
                let r = self.integer(inst, name)?;
                int(self, r)
            }
        }
    }

    /// A 64-bit source (a register pair; inline integers sign-extend, inline
    /// floats are doubles: [`inline64`]).
    fn src64(&mut self, inst: &Inst, k: usize) -> Result<V, Why> {
        let Fields::Valu(v) = &inst.fields else {
            unreachable!()
        };
        if v.abs >> k & 1 != 0 || v.neg >> k & 1 != 0 || v.sdwa.is_some() || v.dpp.is_some() {
            return Err("64-bit operand modifiers");
        }
        let c = self.cur;
        let i64t = self.s.m.int(64);
        self.s.flags |= flags::INT64;
        let op = *v.src.get(k).ok_or("a missing operand")?;
        let pair = |l: &mut Self, r: Reg, r1: Reg| -> Result<V, Why> {
            let lo = l.i32_of(inst.read(r).ok_or("an unread operand")?)?;
            let hi = l.i32_of(inst.read(r1).ok_or("an unread operand")?)?;
            Ok(l.join64(lo, hi))
        };
        match op {
            Operand::Vector { reg, .. } => pair(self, Reg::V(reg), Reg::V(reg + 1)),
            Operand::Scalar { code, .. } if code != NULL => {
                pair(self, Reg::S(code), Reg::S(code + 1))
            }
            Operand::Const(k) if inline64(k).is_some() => {
                let x = inline64(k).expect("checked");
                Ok(self.s.m.int_const(i64t, x as i64))
            }
            _ => {
                // Literals and the null register: zero-extended.
                let x = self.operand(inst, &op)?;
                Ok(self.s.m.cast(c, Cast::ZExt, x, i64t))
            }
        }
    }

    /// Reads an IEEE-754 binary64 operand as `(lo, hi)` 32-bit words, applying
    /// `abs` and `neg` input modifiers on operand `k`.
    fn f64_pair(&mut self, inst: &Inst, k: usize) -> Result<(V, V), Why> {
        let Fields::Valu(v) = &inst.fields else {
            unreachable!()
        };
        if v.sdwa.is_some() || v.dpp.is_some() {
            return Err("64-bit operand modifiers");
        }
        let op = *v.src.get(k).ok_or("a missing operand")?;
        let pair = |l: &mut Self, r: Reg, r1: Reg| -> Result<(V, V), Why> {
            let lo = l.i32_of(inst.read(r).ok_or("an unread operand")?)?;
            let hi = l.i32_of(inst.read(r1).ok_or("an unread operand")?)?;
            Ok((lo, hi))
        };
        let (lo, mut hi) = match op {
            Operand::Vector { reg, .. } => pair(self, Reg::V(reg), Reg::V(reg + 1))?,
            Operand::Scalar { code, .. } if code != NULL => {
                pair(self, Reg::S(code), Reg::S(code + 1))?
            }
            Operand::Const(128) => (self.s.m.i32(0), self.s.m.i32(0)),
            Operand::Const(c @ 240..=248) => {
                let bits = inline64(c).expect("an inline float");
                (self.s.m.i32(bits as u32), self.s.m.i32((bits >> 32) as u32))
            }
            // GFX10 places a 32-bit literal in the high 32 bits of a 64-bit float operand.
            Operand::Literal(x) => (self.s.m.i32(0), self.s.m.i32(x)),
            _ => return Err("a 64-bit float operand"),
        };
        let c = self.cur;
        if v.abs >> k & 1 != 0 {
            let mask = self.s.m.i32(0x7FFF_FFFF);
            hi = self.s.m.bin(c, Bin::And, hi, mask);
        }
        if v.neg >> k & 1 != 0 {
            let sign = self.s.m.i32(0x8000_0000);
            hi = self.s.m.bin(c, Bin::Xor, hi, sign);
        }
        Ok((lo, hi))
    }

    /// Converts IEEE-754 binary64 `(lo, hi)` to binary32 bits with round-to-nearest-even,
    /// without requiring host `DOUBLES` (`f64`) support.
    fn f64_to_f32_bits(&mut self, lo: V, hi: V) -> V {
        let c = self.cur;
        let k0 = self.s.m.i32(0);
        let k1 = self.s.m.i32(1);
        let sign_mask = self.s.m.i32(0x8000_0000);
        let sign = self.s.m.bin(c, Bin::And, hi, sign_mask);

        let k20 = self.s.m.i32(20);
        let k7ff = self.s.m.i32(0x7FF);
        let exp64 = self.s.m.bin(c, Bin::LShr, hi, k20);
        let exp64 = self.s.m.bin(c, Bin::And, exp64, k7ff);

        let frac_mask = self.s.m.i32(0x000F_FFFF);
        let frac_hi = self.s.m.bin(c, Bin::And, hi, frac_mask);
        let frac_any = self.s.m.bin(c, Bin::Or, frac_hi, lo);
        let frac_nz = self.s.m.cmp(c, pred::NE, frac_any, k0);

        let k3 = self.s.m.i32(3);
        let k29 = self.s.m.i32(29);
        let m23_hi = self.s.m.bin(c, Bin::Shl, frac_hi, k3);
        let m23_lo = self.s.m.bin(c, Bin::LShr, lo, k29);
        let m23 = self.s.m.bin(c, Bin::Or, m23_hi, m23_lo);

        let rem_mask = self.s.m.i32(0x1FFF_FFFF);
        let rem = self.s.m.bin(c, Bin::And, lo, rem_mask);
        let half_rem = self.s.m.i32(0x1000_0000);
        let gt_half = self.s.m.cmp(c, pred::IUGT, rem, half_rem);
        let eq_half = self.s.m.cmp(c, pred::EQ, rem, half_rem);
        let m23_odd_bit = self.s.m.bin(c, Bin::And, m23, k1);
        let m23_odd = self.s.m.cmp(c, pred::NE, m23_odd_bit, k0);
        let tie_up = self.s.m.bin(c, Bin::And, eq_half, m23_odd);
        let norm_round = self.s.m.bin(c, Bin::Or, gt_half, tie_up);
        let norm_inc = self.s.m.select(c, norm_round, k1, k0);

        // Normal range: exp64 in [897, 1150] -> exp32 in [1, 254].
        let k896 = self.s.m.i32(896);
        let k23 = self.s.m.i32(23);
        let exp32 = self.s.m.bin(c, Bin::Sub, exp64, k896);
        let exp32_sh = self.s.m.bin(c, Bin::Shl, exp32, k23);
        let norm_body = self.s.m.bin(c, Bin::Add, exp32_sh, m23);
        let norm_body = self.s.m.bin(c, Bin::Add, norm_body, norm_inc);
        let norm_res = self.s.m.bin(c, Bin::Or, sign, norm_body);

        // Subnormal range: exp64 in [874, 896] -> shift in [1, 23].
        let k897 = self.s.m.i32(897);
        let k32 = self.s.m.i32(32);
        let k31 = self.s.m.i32(31);
        let imp = self.s.m.i32(0x0080_0000);
        let sig24 = self.s.m.bin(c, Bin::Or, imp, m23);
        let raw_shift = self.s.m.bin(c, Bin::Sub, k897, exp64);
        // Clamp shift to [1, 23] so shifts never produce poison outside the subnormal branch.
        let lt1 = self.s.m.cmp(c, pred::IULT, raw_shift, k1);
        let shift = self.s.m.select(c, lt1, k1, raw_shift);
        let gt23 = self.s.m.cmp(c, pred::IUGT, shift, k23);
        let shift = self.s.m.select(c, gt23, k23, shift);
        let sub_m = self.s.m.bin(c, Bin::LShr, sig24, shift);
        let inv_shift = self.s.m.bin(c, Bin::Sub, k32, shift);
        let lost = self.s.m.bin(c, Bin::Shl, sig24, inv_shift);
        let round_bit = self.s.m.bin(c, Bin::LShr, lost, k31);
        let round_on = self.s.m.cmp(c, pred::NE, round_bit, k0);
        let low31 = self.s.m.i32(0x7FFF_FFFF);
        let lost_lo = self.s.m.bin(c, Bin::And, lost, low31);
        let sticky = self.s.m.bin(c, Bin::Or, lost_lo, rem);
        let sticky_on = self.s.m.cmp(c, pred::NE, sticky, k0);
        let sub_odd_bit = self.s.m.bin(c, Bin::And, sub_m, k1);
        let sub_odd = self.s.m.cmp(c, pred::NE, sub_odd_bit, k0);
        let sub_tie = self.s.m.bin(c, Bin::Or, sticky_on, sub_odd);
        let sub_round = self.s.m.bin(c, Bin::And, round_on, sub_tie);
        let sub_inc = self.s.m.select(c, sub_round, k1, k0);
        let sub_body = self.s.m.bin(c, Bin::Add, sub_m, sub_inc);
        let sub_res = self.s.m.bin(c, Bin::Or, sign, sub_body);

        // Underflow range: exp64 < 874. Only exp64 == 873 with non-zero fraction rounds up to min subnormal (1).
        let k873 = self.s.m.i32(873);
        let eq873 = self.s.m.cmp(c, pred::EQ, exp64, k873);
        let round_min = self.s.m.bin(c, Bin::And, eq873, frac_nz);
        let min_bit = self.s.m.select(c, round_min, k1, k0);
        let under_res = self.s.m.bin(c, Bin::Or, sign, min_bit);

        // Overflow / Inf / NaN: exp64 >= 1151.
        let is_exp_all = self.s.m.cmp(c, pred::EQ, exp64, k7ff);
        let is_nan = self.s.m.bin(c, Bin::And, is_exp_all, frac_nz);
        let inf_bits = self.s.m.i32(0x7F80_0000);
        let qnan_bits = self.s.m.i32(0x7FC0_0000);
        let nan_body = self.s.m.bin(c, Bin::Or, qnan_bits, m23);
        let over_body = self.s.m.select(c, is_nan, nan_body, inf_bits);
        let over_res = self.s.m.bin(c, Bin::Or, sign, over_body);

        // Select final result by exponent range.
        let k874 = self.s.m.i32(874);
        let k1151 = self.s.m.i32(1151);
        let is_under = self.s.m.cmp(c, pred::IULT, exp64, k874);
        let is_sub = self.s.m.cmp(c, pred::IULT, exp64, k897);
        let is_over = self.s.m.cmp(c, pred::IUGE, exp64, k1151);
        let r = self.s.m.select(c, is_over, over_res, norm_res);
        let r = self.s.m.select(c, is_sub, sub_res, r);
        self.s.m.select(c, is_under, under_res, r)
    }

    fn join64(&mut self, lo: V, hi: V) -> V {
        let c = self.cur;
        let ty = self.s.m.int(64);
        let lo = self.s.m.cast(c, Cast::ZExt, lo, ty);
        let hi = self.s.m.cast(c, Cast::ZExt, hi, ty);
        let shift = self.s.m.int_const(ty, 32);
        let hi = self.s.m.bin(c, Bin::Shl, hi, shift);
        self.s.m.bin(c, Bin::Or, lo, hi)
    }

    /// The low and high dwords of an i64.
    fn split64(&mut self, x: V) -> (V, V) {
        let c = self.cur;
        let i64t = self.s.m.int(64);
        let k32 = self.s.m.int_const(i64t, 32);
        let lo = self.s.m.cast(c, Cast::Trunc, x, self.s.t.i32);
        let hi = self.s.m.bin(c, Bin::LShr, x, k32);
        let hi = self.s.m.cast(c, Cast::Trunc, hi, self.s.t.i32);
        (lo, hi)
    }

    /// Source `k` of a 16-bit float operation in the low 16 bits (the rest
    /// 0): op_sel (or an SDWA word select) picks the high half; inline float
    /// constants are f16 values here.
    fn half_src(&mut self, inst: &Inst, k: usize) -> Result<V, Why> {
        self.half_of(inst, k, false)
    }

    /// [`Self::half_src`] of a 16-bit integer operation: an inline float
    /// constant is the f32's bits, as for packed integer operations
    /// (LLVM's `getInlineEncodingV216`), so 1.0 reads 0x0000, or 0x3F80
    /// with op_sel.
    fn half_int_src(&mut self, inst: &Inst, k: usize) -> Result<V, Why> {
        self.half_of(inst, k, true)
    }

    fn half_of(&mut self, inst: &Inst, k: usize, int: bool) -> Result<V, Why> {
        let Fields::Valu(v) = &inst.fields else {
            unreachable!()
        };
        let op = *v.src.get(k).ok_or("a missing operand")?;
        let mut high = v.opsel >> k & 1 != 0;
        if let Some(sd) = v.sdwa {
            match sd.src_sel.get(k).copied().unwrap_or(6) {
                4 => {}
                5 => high = true,
                6 => {}
                _ => return Err("a byte select on a 16-bit operation"),
            }
        }
        let x = match self.src0 {
            Some(x) if k == 0 => x,
            _ if int => self.operand(inst, &op)?,
            _ => self.f16_operand(inst, &op)?,
        };
        let c = self.cur;
        let x = if high {
            let k16 = self.s.m.i32(16);
            self.s.m.bin(c, Bin::LShr, x, k16)
        } else {
            x
        };
        let m = self.s.m.i32(0xFFFF);
        Ok(self.s.m.bin(c, Bin::And, x, m))
    }

    /// An f16 source as an f32 (exact), with its abs/neg modifiers.
    fn half_fsrc(&mut self, inst: &Inst, k: usize) -> Result<V, Why> {
        let Fields::Valu(v) = &inst.fields else {
            unreachable!()
        };
        let h = self.half_src(inst, k)?;
        let f32t = self.s.t.f32;
        let mut f = self
            .s
            .op(self.cur, "legacyF16ToF32", Attr::ReadNone, f32t, 131, &[h]);
        if v.abs >> k & 1 != 0 {
            f = self.unary(6, f);
        }
        if v.neg >> k & 1 != 0 {
            let z = self.s.m.f32(0x8000_0000);
            f = self.s.m.bin(self.cur, Bin::Sub, z, f);
        }
        Ok(f)
    }

    /// Writes a 16-bit result (low bits of `x`) into the destination's low
    /// half, or its high half with op_sel bit 3 (or an SDWA WORD_1 select);
    /// the other half is kept (GFX10).
    fn write_half(&mut self, inst: &Inst, x: V, guard: Option<V>) -> Result<(), Why> {
        let Fields::Valu(v) = &inst.fields else {
            unreachable!()
        };
        let Some(Operand::Vector { reg, .. }) = v.dst else {
            return Err("a 16-bit result outside a VGPR");
        };
        let mut high = v.opsel >> 3 & 1 != 0;
        // SDWA: the word written, the other one kept (preserve) or zero
        // (pad; a sign extension above the high word adds nothing).
        let mut keep = true;
        if let Some(sd) = v.sdwa {
            match (sd.dst_sel, sd.dst_unused) {
                (4, 2) => {}
                (5, 2) => high = true,
                (4 | 6, _) => keep = false,
                (5, _) => (high, keep) = (true, false),
                _ => return Err("an SDWA destination of a 16-bit operation"),
            }
        }
        let c = self.cur;
        let old = match inst.read(Reg::V(reg)).map(|o| self.i32_of(o)) {
            Some(Ok(o)) if keep => o,
            _ => self.s.m.i32(0),
        };
        let (k16, low) = (self.s.m.i32(16), self.s.m.i32(0xFFFF));
        let x = self.s.m.bin(c, Bin::And, x, low);
        let r = if high {
            let o = self.s.m.bin(c, Bin::And, old, low);
            let x = self.s.m.bin(c, Bin::Shl, x, k16);
            self.s.m.bin(c, Bin::Or, o, x)
        } else {
            let keep = self.s.m.i32(0xFFFF_0000);
            let o = self.s.m.bin(c, Bin::And, old, keep);
            self.s.m.bin(c, Bin::Or, o, x)
        };
        self.write_placed(inst, Reg::V(reg), r, guard);
        Ok(())
    }

    /// 16-bit operations, computed in f32 or i32: f16 sums, differences and
    /// products are exact there and round once to f16 (f32 has the 2 x 11 +
    /// 2 bits that make double rounding harmless); `None` if `name` is none.
    fn valu16(&mut self, inst: &Inst, name: &str, guard: Option<V>) -> Option<Result<(), Why>> {
        const FLOAT2: &[&str] = &[
            "v_add_f16",
            "v_sub_f16",
            "v_subrev_f16",
            "v_mul_f16",
            "v_max_f16",
            "v_min_f16",
        ];
        const FLOAT3: &[&str] = &[
            "v_fma_f16",
            "v_mad_f16",
            "v_fmac_f16",
            "v_mac_f16",
            "v_max3_f16",
            "v_min3_f16",
            "v_med3_f16",
        ];
        const FLOAT1: &[&str] = &[
            "v_rcp_f16",
            "v_sqrt_f16",
            "v_rsq_f16",
            "v_log_f16",
            "v_exp_f16",
            "v_fract_f16",
            "v_trunc_f16",
            "v_floor_f16",
            "v_ceil_f16",
            "v_rndne_f16",
            "v_sin_f16",
            "v_cos_f16",
            "v_cvt_f16_u16",
            "v_cvt_f16_i16",
        ];
        const INT: &[&str] = &[
            "v_add_nc_u16",
            "v_sub_nc_u16",
            "v_subrev_nc_u16",
            "v_mul_lo_u16",
            "v_lshlrev_b16",
            "v_lshrrev_b16",
            "v_ashrrev_i16",
            "v_max_u16",
            "v_max_i16",
            "v_min_u16",
            "v_min_i16",
            "v_cvt_u16_f16",
            "v_cvt_i16_f16",
            "v_cvt_norm_i16_f16",
            "v_cvt_norm_u16_f16",
        ];
        let all = [FLOAT1, FLOAT2, FLOAT3, INT];
        if !all.iter().any(|l| l.contains(&name))
            && !matches!(name, "v_cvt_f16_f32" | "v_cvt_f32_f16")
        {
            return None;
        }
        Some(self.valu16_op(inst, name, guard, FLOAT1, FLOAT2, FLOAT3))
    }

    #[allow(clippy::too_many_arguments)]
    fn valu16_op(
        &mut self,
        inst: &Inst,
        name: &str,
        guard: Option<V>,
        float1: &[&str],
        float2: &[&str],
        float3: &[&str],
    ) -> Result<(), Why> {
        let Fields::Valu(v) = &inst.fields else {
            unreachable!()
        };
        let c = self.cur;
        let i32t = self.s.t.i32;
        let f32t = self.s.t.f32;
        if name == "v_cvt_f32_f16" {
            if self.native_f16_on() {
                let h = self.half_src_f16(inst, 0)?;
                let f = self.s.m.cast(self.cur, Cast::FpExt, h, f32t);
                return self.write_f(inst, f, guard);
            }
            let f = self.half_fsrc(inst, 0)?;
            return self.write_f(inst, f, guard);
        }
        if self.native_f16_on() {
            let fm = super::fast_math();
            let finish_f16 = |l: &mut Self, mut h: V| -> Result<(), Why> {
                match v.omod {
                    0 => {}
                    k => {
                        let bits: u16 = [0x3C00, 0x4000, 0x4400, 0x3800][usize::from(k)];
                        let kf = l.s.m.f16(bits);
                        h = l.s.m.bin_flags(l.cur, Bin::Mul, h, kf, fm);
                    }
                }
                if v.clamp {
                    h = l.unary_f16(7, h);
                }
                l.write_half_f16(inst, h, guard)
            };
            if name == "v_cvt_f16_f32" {
                let mut f = self.fsrc(inst, 0)?;
                match v.omod {
                    0 => {}
                    k => {
                        let kf = self.s.m.f32([1.0f32, 2.0, 4.0, 0.5][usize::from(k)].to_bits());
                        f = self.s.m.bin_flags(self.cur, Bin::Mul, f, kf, fm);
                    }
                }
                if v.clamp {
                    f = self.unary(7, f);
                }
                let r = self.f16_narrow(f);
                let h = self.i32_low16_to_half(r);
                return self.write_half_f16(inst, h, guard);
            }
            if float2.contains(&name) {
                let (a, b) = (self.half_src_f16(inst, 0)?, self.half_src_f16(inst, 1)?);
                let r = match name {
                    "v_add_f16" => self.s.m.bin_flags(self.cur, Bin::Add, a, b, fm),
                    "v_sub_f16" => self.s.m.bin_flags(self.cur, Bin::Sub, a, b, fm),
                    "v_subrev_f16" => self.s.m.bin_flags(self.cur, Bin::Sub, b, a, fm),
                    "v_mul_f16" => self.s.m.bin_flags(self.cur, Bin::Mul, a, b, fm),
                    "v_max_f16" => self.max_min_f16(true, a, b),
                    _ => self.max_min_f16(false, a, b),
                };
                return finish_f16(self, r);
            }
            if float3.contains(&name) && name != "v_med3_f16" {
                let (a, b) = (self.half_src_f16(inst, 0)?, self.half_src_f16(inst, 1)?);
                let acc = if matches!(name, "v_fmac_f16" | "v_mac_f16") {
                    let Some(Operand::Vector { reg, .. }) = v.dst else {
                        return Err("an accumulator");
                    };
                    let high = v.opsel >> 3 & 1 != 0;
                    self.half_of_operand(inst, &Operand::Vector { reg, dwords: 1 }, high)?
                } else {
                    self.half_src_f16(inst, 2)?
                };
                let r = match name {
                    "v_fma_f16" | "v_fmac_f16" | "v_mad_f16" | "v_mac_f16" => self.fmad_f16(a, b, acc),
                    "v_max3_f16" => {
                        let t = self.max_min_f16(true, a, b);
                        self.max_min_f16(true, t, acc)
                    }
                    _ => {
                        let t = self.max_min_f16(false, a, b);
                        self.max_min_f16(false, t, acc)
                    }
                };
                return finish_f16(self, r);
            }
            if matches!(
                name,
                "v_rcp_f16"
                    | "v_sqrt_f16"
                    | "v_rsq_f16"
                    | "v_log_f16"
                    | "v_exp_f16"
                    | "v_trunc_f16"
                    | "v_floor_f16"
                    | "v_ceil_f16"
                    | "v_rndne_f16"
            ) {
                let a = self.half_src_f16(inst, 0)?;
                let r = match name {
                    "v_rcp_f16" => {
                        let one = self.s.m.f16(0x3C00);
                        self.s.m.bin_flags(self.cur, Bin::SDiv, one, a, fm)
                    }
                    "v_sqrt_f16" => self.unary_f16(24, a),
                    "v_rsq_f16" => self.unary_f16(25, a),
                    "v_log_f16" => self.unary_f16(23, a),
                    "v_exp_f16" => self.unary_f16(21, a),
                    "v_trunc_f16" => self.unary_f16(29, a),
                    "v_floor_f16" => self.unary_f16(27, a),
                    "v_ceil_f16" => self.unary_f16(28, a),
                    _ => self.unary_f16(26, a),
                };
                return finish_f16(self, r);
            }
        }
        let float_result = |l: &mut Self, mut f: V| -> Result<(), Why> {
            match v.omod {
                0 => {}
                k => {
                    let factor = [1.0f32, 2.0, 4.0, 0.5][usize::from(k)];
                    let k = l.s.m.f32(factor.to_bits());
                    f = l.s.m.bin(l.cur, Bin::Mul, f, k);
                }
            }
            if v.clamp {
                f = l.unary(7, f);
            }
            // Rounded as MODE says ([`Self::f16_narrow`]).
            let h = l.f16_narrow(f);
            l.write_half(inst, h, guard)
        };
        if name == "v_cvt_f16_f32" {
            let f = self.fsrc(inst, 0)?;
            return float_result(self, f);
        }
        if float2.contains(&name) {
            let (a, b) = (self.half_fsrc(inst, 0)?, self.half_fsrc(inst, 1)?);
            let r = match name {
                "v_add_f16" => self.s.m.bin(c, Bin::Add, a, b),
                "v_sub_f16" => self.s.m.bin(c, Bin::Sub, a, b),
                "v_subrev_f16" => self.s.m.bin(c, Bin::Sub, b, a),
                "v_mul_f16" => self.s.m.bin(c, Bin::Mul, a, b),
                "v_max_f16" => self.max_min(true, a, b),
                _ => self.max_min(false, a, b),
            };
            return float_result(self, r);
        }
        if float3.contains(&name) {
            let (a, b) = (self.half_fsrc(inst, 0)?, self.half_fsrc(inst, 1)?);
            let acc = if matches!(name, "v_fmac_f16" | "v_mac_f16") {
                // The accumulator is the destination's half that is written.
                let Some(Operand::Vector { reg, .. }) = v.dst else {
                    return Err("an accumulator");
                };
                let x = self.i32_of(inst.read(Reg::V(reg)).ok_or("an accumulator")?)?;
                let x = if v.opsel >> 3 & 1 != 0 {
                    let k16 = self.s.m.i32(16);
                    self.s.m.bin(c, Bin::LShr, x, k16)
                } else {
                    x
                };
                let m = self.s.m.i32(0xFFFF);
                let x = self.s.m.bin(c, Bin::And, x, m);
                self.s
                    .op(c, "legacyF16ToF32", Attr::ReadNone, f32t, 131, &[x])
            } else {
                self.half_fsrc(inst, 2)?
            };
            let r = match name {
                // shortcut: fused f16 multiply-adds as FMad in f32 (the
                // product is exact; the sum rounds twice).
                "v_fma_f16" | "v_fmac_f16" | "v_mad_f16" | "v_mac_f16" => self.fmad(a, b, acc),
                "v_max3_f16" => {
                    let t = self.max_min(true, a, b);
                    self.max_min(true, t, acc)
                }
                "v_min3_f16" => {
                    let t = self.max_min(false, a, b);
                    self.max_min(false, t, acc)
                }
                _ => self.med3(a, b, acc),
            };
            return float_result(self, r);
        }
        if float1.contains(&name) {
            let r = match name {
                "v_cvt_f16_u16" | "v_cvt_f16_i16" => {
                    let mut x = self.half_int_src(inst, 0)?;
                    let op = if name == "v_cvt_f16_i16" {
                        let k16 = self.s.m.i32(16);
                        let t = self.s.m.bin(c, Bin::Shl, x, k16);
                        x = self.s.m.bin(c, Bin::AShr, t, k16);
                        Cast::SiToFp
                    } else {
                        Cast::UiToFp
                    };
                    self.s.m.cast(c, op, x, f32t)
                }
                "v_rcp_f16" => {
                    let a = self.half_fsrc(inst, 0)?;
                    let one = self.s.m.f32(1.0f32.to_bits());
                    self.s.m.bin(c, Bin::SDiv, one, a)
                }
                _ => {
                    let a = self.half_fsrc(inst, 0)?;
                    let op = match name {
                        "v_sqrt_f16" => 24,
                        "v_rsq_f16" => 25,
                        "v_log_f16" => 23,
                        "v_exp_f16" => 21,
                        "v_fract_f16" => 22,
                        "v_trunc_f16" => 29,
                        "v_floor_f16" => 27,
                        "v_ceil_f16" => 28,
                        "v_rndne_f16" => 26,
                        "v_sin_f16" => 13,
                        _ => 12,
                    };
                    match op {
                        12 | 13 => self.trig_turns(a, op == 12),
                        // Any f16 in (-2^-11, 0) has fract >= 1 - 2^-12; clamp to 0x3bff (1 - 2^-11).
                        22 => self.fract(a, 1.0 - 1.0 / 4096.0, 1.0 - 1.0 / 2048.0),
                        _ => self.unary(op, a),
                    }
                }
            };
            return float_result(self, r);
        }
        if matches!(name, "v_cvt_u16_f16" | "v_cvt_i16_f16") {
            if v.clamp || v.omod != 0 {
                return Err("modifiers on a 16-bit integer operation");
            }
            // Toward zero, saturating at the 16-bit range (infinities
            // included); NaN gives 0. Clamped in f32 first, where every
            // f16 is exact, so the conversion never leaves i32's range
            // (upstream PR #384's arithmetic; the source's abs and neg
            // modifiers are applied by `half_fsrc`, as before).
            let a = self.half_fsrc(inst, 0)?;
            let (lo, hi) = if name == "v_cvt_u16_f16" {
                (0.0f32, 65535.0f32)
            } else {
                (-32768.0, 32767.0)
            };
            let (lo, hi) = (self.s.m.f32(lo.to_bits()), self.s.m.f32(hi.to_bits()));
            let t = self.binary(35, a, lo);
            let t = self.binary(36, t, hi);
            let r = self.s.m.cast(c, Cast::FpToSi, t, i32t);
            let nan = self.s.m.cmp(c, pred::UNO, a, a);
            let z = self.s.m.i32(0);
            let r = self.s.m.select(c, nan, z, r);
            return self.write_half(inst, r, guard);
        }
        if matches!(name, "v_cvt_norm_i16_f16" | "v_cvt_norm_u16_f16") {
            if v.clamp || v.omod != 0 {
                return Err("modifiers on a 16-bit integer operation");
            }
            let r = self.cvt_norm16(inst, name == "v_cvt_norm_i16_f16")?;
            return self.write_half(inst, r, guard);
        }
        // 16-bit integers: computed on the low halves, the low 16 bits kept.
        if v.clamp || v.omod != 0 || v.abs != 0 || v.neg != 0 {
            return Err("modifiers on a 16-bit integer operation");
        }
        let r = {
            let (mut a, mut b) = (self.half_int_src(inst, 0)?, self.half_int_src(inst, 1)?);
            let k16 = self.s.m.i32(16);
            let sext = |l: &mut Self, x: V| {
                let t = l.s.m.bin(c, Bin::Shl, x, k16);
                l.s.m.bin(c, Bin::AShr, t, k16)
            };
            if name.ends_with("_i16") {
                a = sext(self, a);
                b = sext(self, b);
            }
            let k15 = self.s.m.i32(15);
            match name {
                "v_add_nc_u16" => self.s.m.bin(c, Bin::Add, a, b),
                "v_sub_nc_u16" => self.s.m.bin(c, Bin::Sub, a, b),
                "v_subrev_nc_u16" => self.s.m.bin(c, Bin::Sub, b, a),
                "v_mul_lo_u16" => self.s.m.bin(c, Bin::Mul, a, b),
                "v_lshlrev_b16" | "v_lshrrev_b16" | "v_ashrrev_i16" => {
                    // src0 is the shift (4 bits), src1 the value.
                    let sh = self.s.m.bin(c, Bin::And, a, k15);
                    let x = if name == "v_ashrrev_i16" {
                        sext(self, b)
                    } else {
                        b
                    };
                    let op = match name {
                        "v_lshlrev_b16" => Bin::Shl,
                        "v_lshrrev_b16" => Bin::LShr,
                        _ => Bin::AShr,
                    };
                    self.s.m.bin(c, op, x, sh)
                }
                _ => {
                    let p = match name {
                        "v_max_u16" => pred::IUGT,
                        "v_min_u16" => pred::IULT,
                        "v_max_i16" => pred::SGT,
                        _ => pred::SLT,
                    };
                    let t = self.s.m.cmp(c, p, a, b);
                    self.s.m.select(c, t, a, b)
                }
            }
        };
        self.write_half(inst, r, guard)
    }

    /// `v_cvt_norm_i16_f16` / `v_cvt_norm_u16_f16`: the f16 source (with its
    /// abs/neg modifiers) clamped to [-1, 1] or [0, 1], times 32767 or 65535,
    /// rounded to nearest even once from the exact product; NaN gives 0.
    /// Worked on the f16's bits in integers, because in f32 the product
    /// (up to 26 significant bits) would round before the rounding to an
    /// integer.
    fn cvt_norm16(&mut self, inst: &Inst, signed: bool) -> Result<V, Why> {
        let Fields::Valu(v) = &inst.fields else {
            unreachable!()
        };
        let c = self.cur;
        let k = |l: &mut Self, x: u32| l.s.m.i32(x);
        let mut h = self.half_src(inst, 0)?;
        if v.abs & 1 != 0 {
            let m = k(self, 0x7FFF);
            h = self.s.m.bin(c, Bin::And, h, m);
        }
        if v.neg & 1 != 0 {
            let m = k(self, 0x8000);
            h = self.s.m.bin(c, Bin::Xor, h, m);
        }
        let scale = if signed { 0x7FFF } else { 0xFFFF };
        let (k0, k1, k10) = (k(self, 0), k(self, 1), k(self, 10));
        let mag_mask = k(self, 0x7FFF);
        let mag = self.s.m.bin(c, Bin::And, h, mag_mask);
        let k15 = k(self, 15);
        let neg = self.s.m.bin(c, Bin::LShr, h, k15);
        let neg = self.s.m.cmp(c, pred::NE, neg, k0);
        // |x| < 1: x = m * 2^-s with m < 2^11 and 11 <= s <= 24.
        let exp = self.s.m.bin(c, Bin::LShr, mag, k10);
        let man_mask = k(self, 0x3FF);
        let man = self.s.m.bin(c, Bin::And, mag, man_mask);
        let implicit = k(self, 0x400);
        let normal = self.s.m.bin(c, Bin::Or, man, implicit);
        let sub = self.s.m.cmp(c, pred::EQ, exp, k0);
        let m = self.s.m.select(c, sub, man, normal);
        let k25 = k(self, 25);
        let s_norm = self.s.m.bin(c, Bin::Sub, k25, exp);
        let k24 = k(self, 24);
        let sh = self.s.m.select(c, sub, k24, s_norm);
        let ks = k(self, scale);
        let p = self.s.m.bin(c, Bin::Mul, m, ks);
        let q = self.s.m.bin(c, Bin::LShr, p, sh);
        let one_s = self.s.m.bin(c, Bin::Shl, k1, sh);
        let low_mask = self.s.m.bin(c, Bin::Sub, one_s, k1);
        let rem = self.s.m.bin(c, Bin::And, p, low_mask);
        let half = self.s.m.bin(c, Bin::LShr, one_s, k1);
        let above = self.s.m.cmp(c, pred::IUGT, rem, half);
        let tie = self.s.m.cmp(c, pred::EQ, rem, half);
        let odd = self.s.m.bin(c, Bin::And, q, k1);
        let odd = self.s.m.cmp(c, pred::NE, odd, k0);
        let tie_up = self.s.m.bin(c, Bin::And, tie, odd);
        let up = self.s.m.bin(c, Bin::Or, above, tie_up);
        let r = self.s.m.select(c, up, k1, k0);
        let r = self.s.m.bin(c, Bin::Add, q, r);
        // |x| >= 1 (and infinity) saturates; NaN gives 0.
        let one_h = k(self, 0x3C00);
        let big = self.s.m.cmp(c, pred::IUGE, mag, one_h);
        let r = self.s.m.select(c, big, ks, r);
        let inf = k(self, 0x7C00);
        let nan = self.s.m.cmp(c, pred::IUGT, mag, inf);
        let r = self.s.m.select(c, nan, k0, r);
        let r = if signed {
            let n = self.s.m.bin(c, Bin::Sub, k0, r);
            self.s.m.select(c, neg, n, r)
        } else {
            self.s.m.select(c, neg, k0, r)
        };
        let m16 = k(self, 0xFFFF);
        Ok(self.s.m.bin(c, Bin::And, r, m16))
    }

    /// Half `high` of source `k` of a packed (VOP3P) operation, in the low
    /// 16 bits: op_sel picks the half the low result reads, op_sel_hi the
    /// half the high result reads. Packed integer instructions see the f32
    /// bits of an inline float constant.
    fn packed_src(&mut self, inst: &Inst, k: usize, high: bool, float: bool) -> Result<V, Why> {
        let Fields::Valu(v) = &inst.fields else {
            unreachable!()
        };
        let op = *v.src.get(k).ok_or("a missing operand")?;
        let sel = if high { v.opsel_hi } else { v.opsel } >> k & 1 != 0;
        let x = if float {
            self.f16_operand(inst, &op)?
        } else {
            self.operand(inst, &op)?
        };
        let c = self.cur;
        let x = if sel {
            let k16 = self.s.m.i32(16);
            self.s.m.bin(c, Bin::LShr, x, k16)
        } else {
            x
        };
        let m = self.s.m.i32(0xFFFF);
        Ok(self.s.m.bin(c, Bin::And, x, m))
    }

    /// Packed 16-bit operations (`v_pk_*`): each half computed as the
    /// 16-bit operation does, f16 through f32 as in [`Self::valu16`].
    fn packed16(&mut self, inst: &Inst, op: &str, guard: Option<V>) -> Result<(), Why> {
        let Fields::Valu(v) = &inst.fields else {
            unreachable!()
        };
        let float = op.ends_with("_f16");
        let n = match op {
            "fma_f16" | "mad_u16" | "mad_i16" => 3,
            "add_f16" | "mul_f16" | "min_f16" | "max_f16" | "add_u16" | "sub_u16" | "add_i16"
            | "sub_i16" | "mul_lo_u16" | "lshlrev_b16" | "lshrrev_b16" | "ashrrev_i16"
            | "max_u16" | "min_u16" | "max_i16" | "min_i16" => 2,
            _ => return Err("a packed 16-bit operation"),
        };
        if v.omod != 0 || !float && (v.clamp || v.neg != 0 || v.neg_hi != 0) {
            return Err("modifiers on a packed integer operation");
        }
        if float && self.native_f16_on() {
            let fm = super::fast_math();
            let mut out = Vec::with_capacity(2);
            for high in [false, true] {
                let mut xs = Vec::with_capacity(n);
                for k in 0..n {
                    let oper = *v.src.get(k).ok_or("a missing operand")?;
                    let sel = if high { v.opsel_hi } else { v.opsel } >> k & 1 != 0;
                    let mut h = self.half_of_operand(inst, &oper, sel)?;
                    let neg = if high { v.neg_hi } else { v.neg };
                    if neg >> k & 1 != 0 {
                        let z = self.s.m.f16(0x8000);
                        h = self.s.m.bin(self.cur, Bin::Sub, z, h);
                    }
                    xs.push(h);
                }
                let mut r = match op {
                    "add_f16" => self.s.m.bin_flags(self.cur, Bin::Add, xs[0], xs[1], fm),
                    "mul_f16" => self.s.m.bin_flags(self.cur, Bin::Mul, xs[0], xs[1], fm),
                    "min_f16" => self.max_min_f16(false, xs[0], xs[1]),
                    "max_f16" => self.max_min_f16(true, xs[0], xs[1]),
                    _ => self.fmad_f16(xs[0], xs[1], xs[2]),
                };
                if v.clamp {
                    r = self.unary_f16(7, r);
                }
                out.push(r);
            }
            return self.write_packed_f16(inst, out[0], out[1], guard);
        }
        let c = self.cur;
        let f32t = self.s.t.f32;
        let mut halves = Vec::new();
        for high in [false, true] {
            let mut xs = Vec::new();
            for k in 0..n {
                let h = self.packed_src(inst, k, high, float)?;
                if float {
                    let mut f = self
                        .s
                        .op(c, "legacyF16ToF32", Attr::ReadNone, f32t, 131, &[h]);
                    let neg = if high { v.neg_hi } else { v.neg };
                    if neg >> k & 1 != 0 {
                        let z = self.s.m.f32(0x8000_0000);
                        f = self.s.m.bin(c, Bin::Sub, z, f);
                    }
                    xs.push(f);
                } else {
                    xs.push(h);
                }
            }
            let r = if float {
                let mut f = match op {
                    "add_f16" => self.s.m.bin(c, Bin::Add, xs[0], xs[1]),
                    "mul_f16" => self.s.m.bin(c, Bin::Mul, xs[0], xs[1]),
                    "min_f16" => self.max_min(false, xs[0], xs[1]),
                    "max_f16" => self.max_min(true, xs[0], xs[1]),
                    // shortcut: FMad in f32, as v_fma_f16.
                    _ => self.fmad(xs[0], xs[1], xs[2]),
                };
                if v.clamp {
                    f = self.unary(7, f);
                }
                self.f16_narrow(f)
            } else {
                let k16 = self.s.m.i32(16);
                let sext = |l: &mut Self, x: V| {
                    let t = l.s.m.bin(c, Bin::Shl, x, k16);
                    l.s.m.bin(c, Bin::AShr, t, k16)
                };
                if op.ends_with("_i16") {
                    for x in &mut xs {
                        *x = sext(self, *x);
                    }
                }
                let k15 = self.s.m.i32(15);
                match op {
                    "add_u16" | "add_i16" => self.s.m.bin(c, Bin::Add, xs[0], xs[1]),
                    "sub_u16" | "sub_i16" => self.s.m.bin(c, Bin::Sub, xs[0], xs[1]),
                    "mul_lo_u16" => self.s.m.bin(c, Bin::Mul, xs[0], xs[1]),
                    "mad_u16" | "mad_i16" => {
                        let m = self.s.m.bin(c, Bin::Mul, xs[0], xs[1]);
                        self.s.m.bin(c, Bin::Add, m, xs[2])
                    }
                    "lshlrev_b16" | "lshrrev_b16" | "ashrrev_i16" => {
                        let sh = self.s.m.bin(c, Bin::And, xs[0], k15);
                        let o = match op {
                            "lshlrev_b16" => Bin::Shl,
                            "lshrrev_b16" => Bin::LShr,
                            _ => Bin::AShr,
                        };
                        let x = if op == "ashrrev_i16" {
                            sext(self, xs[1])
                        } else {
                            xs[1]
                        };
                        self.s.m.bin(c, o, x, sh)
                    }
                    _ => {
                        let p = match op {
                            "max_u16" => pred::IUGT,
                            "min_u16" => pred::IULT,
                            "max_i16" => pred::SGT,
                            _ => pred::SLT,
                        };
                        let t = self.s.m.cmp(c, p, xs[0], xs[1]);
                        self.s.m.select(c, t, xs[0], xs[1])
                    }
                }
            };
            let m = self.s.m.i32(0xFFFF);
            halves.push(self.s.m.bin(c, Bin::And, r, m));
        }
        let k16 = self.s.m.i32(16);
        let hi = self.s.m.bin(c, Bin::Shl, halves[1], k16);
        let r = self.s.m.bin(c, Bin::Or, halves[0], hi);
        let Some(Operand::Vector { reg, .. }) = v.dst else {
            return Err("a packed result outside a VGPR");
        };
        self.write(inst, Reg::V(reg), r, guard);
        Ok(())
    }

    fn integer(&mut self, inst: &Inst, name: &'static str) -> Result<V, Why> {
        let c = self.cur;
        let s = |l: &mut Self, k| l.src(inst, k);
        let k = |l: &mut Self, x: u32| l.s.m.i32(x);
        let m31 = |l: &mut Self, x: V| {
            let k31 = l.s.m.i32(31);
            l.s.m.bin(c, Bin::And, x, k31)
        };
        Ok(match name {
            "v_and_b32" | "v_or_b32" | "v_xor_b32" | "v_add_nc_u32" | "v_sub_nc_u32"
            | "v_subrev_nc_u32" | "v_mul_lo_u32" => {
                let (a, b) = (s(self, 0)?, s(self, 1)?);
                let (op, a, b) = match name {
                    "v_and_b32" => (Bin::And, a, b),
                    "v_or_b32" => (Bin::Or, a, b),
                    "v_xor_b32" => (Bin::Xor, a, b),
                    "v_add_nc_u32" => (Bin::Add, a, b),
                    "v_sub_nc_u32" => (Bin::Sub, a, b),
                    "v_subrev_nc_u32" => (Bin::Sub, b, a),
                    _ => (Bin::Mul, a, b),
                };
                self.s.m.bin(c, op, a, b)
            }
            "v_xnor_b32" => {
                let (a, b) = (s(self, 0)?, s(self, 1)?);
                let x = self.s.m.bin(c, Bin::Xor, a, b);
                let ones = k(self, u32::MAX);
                self.s.m.bin(c, Bin::Xor, x, ones)
            }
            "v_not_b32" => {
                let a = s(self, 0)?;
                let ones = k(self, u32::MAX);
                self.s.m.bin(c, Bin::Xor, a, ones)
            }
            "v_lshlrev_b32" | "v_lshrrev_b32" | "v_ashrrev_i32" => {
                let (sh, a) = (s(self, 0)?, s(self, 1)?);
                let sh = m31(self, sh);
                let op = match name {
                    "v_lshlrev_b32" => Bin::Shl,
                    "v_lshrrev_b32" => Bin::LShr,
                    _ => Bin::AShr,
                };
                self.s.m.bin(c, op, a, sh)
            }
            "v_lshl_add_u32" | "v_lshl_or_b32" | "v_add_lshl_u32" | "v_and_or_b32"
            | "v_or3_b32" | "v_xad_u32" | "v_add3_u32" | "v_xor3_b32" => {
                let (a, b, d) = (s(self, 0)?, s(self, 1)?, s(self, 2)?);
                match name {
                    "v_lshl_add_u32" | "v_lshl_or_b32" => {
                        let b = m31(self, b);
                        let t = self.s.m.bin(c, Bin::Shl, a, b);
                        let op = if name == "v_lshl_add_u32" {
                            Bin::Add
                        } else {
                            Bin::Or
                        };
                        self.s.m.bin(c, op, t, d)
                    }
                    "v_add_lshl_u32" => {
                        let t = self.s.m.bin(c, Bin::Add, a, b);
                        let d = m31(self, d);
                        self.s.m.bin(c, Bin::Shl, t, d)
                    }
                    _ => {
                        let (o1, o2) = match name {
                            "v_and_or_b32" => (Bin::And, Bin::Or),
                            "v_or3_b32" => (Bin::Or, Bin::Or),
                            "v_xad_u32" => (Bin::Xor, Bin::Add),
                            "v_add3_u32" => (Bin::Add, Bin::Add),
                            _ => (Bin::Xor, Bin::Xor),
                        };
                        let t = self.s.m.bin(c, o1, a, b);
                        self.s.m.bin(c, o2, t, d)
                    }
                }
            }
            "v_mul_u32_u24" | "v_mul_i32_i24" => {
                let (a, b) = (s(self, 0)?, s(self, 1)?);
                let (sh, op) = (
                    k(self, 8),
                    if name == "v_mul_i32_i24" {
                        Bin::AShr
                    } else {
                        Bin::LShr
                    },
                );
                let a = self.s.m.bin(c, Bin::Shl, a, sh);
                let a = self.s.m.bin(c, op, a, sh);
                let b = self.s.m.bin(c, Bin::Shl, b, sh);
                let b = self.s.m.bin(c, op, b, sh);
                self.s.m.bin(c, Bin::Mul, a, b)
            }
            "v_bfe_u32" | "v_bfe_i32" => {
                let (a, off, w) = (s(self, 0)?, s(self, 1)?, s(self, 2)?);
                let w = m31(self, w);
                self.bfe(a, off, w, name == "v_bfe_i32")
            }
            "v_bfi_b32" => {
                let (m, a, b) = (s(self, 0)?, s(self, 1)?, s(self, 2)?);
                let ones = k(self, u32::MAX);
                let nm = self.s.m.bin(c, Bin::Xor, m, ones);
                let x = self.s.m.bin(c, Bin::And, m, a);
                let y = self.s.m.bin(c, Bin::And, nm, b);
                self.s.m.bin(c, Bin::Or, x, y)
            }
            "v_max_i32" | "v_min_i32" | "v_max_u32" | "v_min_u32" => {
                let (a, b) = (s(self, 0)?, s(self, 1)?);
                let p = match name {
                    "v_max_i32" => pred::SGT,
                    "v_min_i32" => pred::SLT,
                    "v_max_u32" => pred::IUGT,
                    _ => pred::IULT,
                };
                let t = self.s.m.cmp(c, p, a, b);
                self.s.m.select(c, t, a, b)
            }
            "v_mul_hi_u32" | "v_mul_hi_i32" => {
                let (a, b) = (s(self, 0)?, s(self, 1)?);
                self.mul_hi(a, b, name == "v_mul_hi_i32")
            }
            "v_alignbit_b32" | "v_alignbyte_b32" => {
                // The low dword of {a, b} >> shift.
                let (a, b, sh) = (s(self, 0)?, s(self, 1)?, s(self, 2)?);
                let sh = if name == "v_alignbyte_b32" {
                    let three = k(self, 3);
                    let t = self.s.m.bin(c, Bin::And, sh, three);
                    let k3 = k(self, 3);
                    self.s.m.bin(c, Bin::Shl, t, k3)
                } else {
                    m31(self, sh)
                };
                let k32 = k(self, 32);
                let lo = self.s.m.bin(c, Bin::LShr, b, sh);
                let left = self.s.m.bin(c, Bin::Sub, k32, sh);
                let left = m31(self, left);
                let hi = self.s.m.bin(c, Bin::Shl, a, left);
                let zero = k(self, 0);
                let none = self.s.m.cmp(c, pred::EQ, sh, zero);
                let hi = self.s.m.select(c, none, zero, hi);
                self.s.m.bin(c, Bin::Or, lo, hi)
            }
            "v_bfrev_b32" => {
                let a = s(self, 0)?;
                self.s
                    .op(c, "unary.i32", Attr::ReadNone, self.s.t.i32, 30, &[a])
            }
            "v_bcnt_u32_b32" => {
                let (a, b) = (s(self, 0)?, s(self, 1)?);
                let n = self
                    .s
                    .op(c, "unaryBits.i32", Attr::ReadNone, self.s.t.i32, 31, &[a]);
                self.s.m.bin(c, Bin::Add, n, b)
            }
            "v_mad_u32_u24" | "v_mad_i32_i24" => {
                let (a, b, d) = (s(self, 0)?, s(self, 1)?, s(self, 2)?);
                let (sh, op) = (
                    k(self, 8),
                    if name == "v_mad_i32_i24" {
                        Bin::AShr
                    } else {
                        Bin::LShr
                    },
                );
                let a = self.s.m.bin(c, Bin::Shl, a, sh);
                let a = self.s.m.bin(c, op, a, sh);
                let b = self.s.m.bin(c, Bin::Shl, b, sh);
                let b = self.s.m.bin(c, op, b, sh);
                let m = self.s.m.bin(c, Bin::Mul, a, b);
                self.s.m.bin(c, Bin::Add, m, d)
            }
            "v_min3_i32" | "v_max3_i32" | "v_min3_u32" | "v_max3_u32" | "v_med3_i32"
            | "v_med3_u32" => {
                let (a, b, d) = (s(self, 0)?, s(self, 1)?, s(self, 2)?);
                let signed = name.ends_with("i32");
                let (lt, gt) = if signed {
                    (pred::SLT, pred::SGT)
                } else {
                    (pred::IULT, pred::IUGT)
                };
                let pick = |l: &mut Self, p, x, y| {
                    let t = l.s.m.cmp(c, p, x, y);
                    l.s.m.select(c, t, x, y)
                };
                match &name[2..6] {
                    "min3" => {
                        let t = pick(self, lt, a, b);
                        pick(self, lt, t, d)
                    }
                    "max3" => {
                        let t = pick(self, gt, a, b);
                        pick(self, gt, t, d)
                    }
                    _ => self.integer_median_bounds(signed, [a, b, d]).unwrap_or_else(|| {
                        let lo = pick(self, lt, a, b);
                        let hi = pick(self, gt, a, b);
                        let t = pick(self, lt, hi, d);
                        pick(self, gt, lo, t)
                    }),
                }
            }
            "v_perm_b32" => {
                // Byte i of the result is byte S of {src0, src1} (src1 the
                // low dword) for selector byte S below 8; 8-11 repeat the
                // sign of bytes 1 and 3 of src1, then of src0; 12 is 0x00,
                // higher 0xFF.
                let Fields::Valu(v) = &inst.fields else {
                    unreachable!()
                };
                let sel = match v.src.get(2) {
                    Some(&Operand::Literal(x)) => Some(x),
                    Some(&Operand::Const(k)) => Some(crate::resource::inline(k).ok_or(name)?),
                    _ => None,
                };
                let (a, b) = (s(self, 0)?, s(self, 1)?);
                let sel = match sel {
                    Some(x) => Ok(x),
                    None => {
                        let sv = s(self, 2)?;
                        match self.s.m.int_k(sv) {
                            Some((32, x)) => Ok(x as u32),
                            _ => Err(sv),
                        }
                    }
                };
                match sel {
                    Ok(x) => self.perm_constant(a, b, x),
                    Err(sv) => self.perm_dynamic(a, b, sv),
                }
            }
            "v_bfm_b32" => {
                // ((1 << src0[4:0]) - 1) << src1[4:0]
                let (a, b) = (s(self, 0)?, s(self, 1)?);
                let one = k(self, 1);
                let (a, b) = (m31(self, a), m31(self, b));
                let m = self.s.m.bin(c, Bin::Shl, one, a);
                let m = self.s.m.bin(c, Bin::Sub, m, one);
                self.s.m.bin(c, Bin::Shl, m, b)
            }
            "v_cvt_pk_u8_f32" => {
                // src0 rounded to nearest even and saturated to a byte, into
                // byte src1[1:0] of src2.
                let f = self.fsrc(inst, 0)?;
                let (b, d) = (s(self, 1)?, s(self, 2)?);
                let f = self.unary(26, f);
                let (zero, max) = (self.s.m.f32(0), self.s.m.f32(255.0f32.to_bits()));
                let f = self.binary(35, f, zero);
                let f = self.binary(36, f, max);
                let x = self.s.m.cast(c, Cast::FpToUi, f, self.s.t.i32);
                let (three, k3) = (k(self, 3), k(self, 3));
                let sh = self.s.m.bin(c, Bin::And, b, three);
                let sh = self.s.m.bin(c, Bin::Shl, sh, k3);
                let x = self.s.m.bin(c, Bin::Shl, x, sh);
                let ff = k(self, 0xFF);
                let hole = self.s.m.bin(c, Bin::Shl, ff, sh);
                let ones = k(self, u32::MAX);
                let hole = self.s.m.bin(c, Bin::Xor, hole, ones);
                let d = self.s.m.bin(c, Bin::And, d, hole);
                self.s.m.bin(c, Bin::Or, d, x)
            }
            "v_ffbl_b32" => {
                // -1 for zero, as DXIL's first-bit-low.
                let a = s(self, 0)?;
                self.s
                    .op(c, "unaryBits.i32", Attr::ReadNone, self.s.t.i32, 32, &[a])
            }
            "v_mbcnt_lo_u32_b32" | "v_mbcnt_hi_u32_b32" => {
                // Bits of the mask's low (high) half below this lane, plus src1:
                // with an all-ones mask, the lane index.
                let (a, b) = (s(self, 0)?, s(self, 1)?);
                // Mesh lanes are the console's by construction; pixel and
                // vertex lanes are the host's, as their masks are.
                let mut every_lane = false;
                if self.mask_data == MaskData::Host {
                    // Host lanes: the mask must be one (a ballot) or all lanes.
                    let Fields::Valu(v) = &inst.fields else {
                        unreachable!()
                    };
                    let host = match v.src.first() {
                        Some(&Operand::Const(193)) => {
                            every_lane = true;
                            true
                        }
                        Some(&Operand::Scalar { code, .. }) => {
                            inst.read(Reg::S(code)).is_some_and(|m| {
                                self.x.st.masks.contains_key(&m) || self.x.st.highs.contains_key(&m)
                            })
                        }
                        _ => false,
                    };
                    if !host {
                        return Err("v_mbcnt of a mask that is no ballot (console lane layout)");
                    }
                    self.s.flags |= flags::WAVE_OPS;
                } else if self.s.mesh.is_none() {
                    self.cross_lane(false)?;
                }
                let mut lane = self.console_lane();
                if every_lane && !self.x.native.wave64 {
                    // The lane's own number in a wave32 program is 0 to 31, and a
                    // host wave of 64 is two of its waves: lanes 32 to 63 are 0 to
                    // 31 of the second. Left as the host's lane, the count below
                    // stopped at 32 in the whole upper half of a host wave. A pixel
                    // program dithers with the number (the glass program
                    // `b37565055f2f7d3b` adds a frame counter to it at 0x574c and
                    // takes the sum's low three bits as the corner of the light
                    // grid's cell it reads): on RADV, whose pixel waves are 64
                    // lanes, the upper half of each wave, 4 rows of every 8, read
                    // one corner in every pixel, another each frame, and windows
                    // showed bands that flickered. Nothing changes in a host wave
                    // of 32.
                    lane = m31(self, lane);
                }
                // Fast path for all-ones mask (`-1` / `0xFFFF_FFFF`): the number of
                // set bits below this lane is `min(below, 32)`, and a chained
                // `v_mbcnt_hi(-1, v_mbcnt_lo(-1, 0))` simplifies directly to `lane`
                // whenever `lane < 64` is guaranteed (never saturating wave128).
                if self
                    .s
                    .m
                    .int_k(a)
                    .is_some_and(|(_, mask)| mask == u64::from(u32::MAX))
                {
                    let lane_max = self.s.m.known_u32_max(lane, 4);
                    let lane_lt_64 =
                        lane_max < 64 || self.s.wave_size.is_some_and(|w| w <= 64);
                    if name == "v_mbcnt_hi_u32_b32"
                        && lane_lt_64
                        && self.mbcnt_lo_all.get(&b).copied() == Some(every_lane)
                    {
                        return Ok(lane);
                    }
                    if name == "v_mbcnt_lo_u32_b32" {
                        let n = if lane_max <= 32 {
                            lane
                        } else {
                            let k32 = k(self, 32);
                            self.s.op(
                                c,
                                "binary.i32",
                                Attr::ReadNone,
                                self.s.t.i32,
                                40,
                                &[lane, k32],
                            )
                        };
                        if self.s.m.int_k(b).is_some_and(|(_, z)| z == 0) {
                            self.mbcnt_lo_all.insert(n, every_lane);
                            return Ok(n);
                        }
                        return Ok(self.s.m.bin(c, Bin::Add, n, b));
                    }
                    let (k32, z) = (k(self, 32), k(self, 0));
                    let t = self.s.m.bin(c, Bin::Sub, lane, k32);
                    let low = self.s.m.cmp(c, pred::IULT, lane, k32);
                    let below = self.s.m.select(c, low, z, t);
                    let n = if lane_lt_64 {
                        below
                    } else {
                        self.s.op(
                            c,
                            "binary.i32",
                            Attr::ReadNone,
                            self.s.t.i32,
                            40,
                            &[below, k32],
                        )
                    };
                    return Ok(self.s.m.bin(c, Bin::Add, n, b));
                }
                let below = if name == "v_mbcnt_lo_u32_b32" {
                    lane
                } else {
                    let (k32, z) = (k(self, 32), k(self, 0));
                    let t = self.s.m.bin(c, Bin::Sub, lane, k32);
                    let low = self.s.m.cmp(c, pred::IULT, lane, k32);
                    self.s.m.select(c, low, z, t)
                };
                // (1 << below) - 1, all ones from 32 on.
                let (one, k32, ones) = (k(self, 1), k(self, 32), k(self, u32::MAX));
                let sh = m31(self, below);
                let m = self.s.m.bin(c, Bin::Shl, one, sh);
                let m = self.s.m.bin(c, Bin::Sub, m, one);
                let full = self.s.m.cmp(c, pred::IUGE, below, k32);
                let m = self.s.m.select(c, full, ones, m);
                let x = self.s.m.bin(c, Bin::And, a, m);
                let n = self
                    .s
                    .op(c, "unaryBits.i32", Attr::ReadNone, self.s.t.i32, 31, &[x]);
                self.s.m.bin(c, Bin::Add, n, b)
            }
            _ => return Err(name),
        })
    }

    fn compare(&mut self, inst: &Inst, rest: &str) -> Result<(), Why> {
        let (op, ty) = rest.rsplit_once('_').ok_or("a compare")?;
        let c = self.cur;
        let r = match ty {
            "f32" | "f16" if op == "class" => {
                // Bit k of src1 tests class k: signalling NaN, quiet NaN,
                // -inf, -normal, -denormal, -0, +0, +denormal, +normal, +inf.
                let f16 = ty == "f16";
                let x = if f16 {
                    let Fields::Valu(v) = &inst.fields else {
                        unreachable!()
                    };
                    let mut h = self.half_src(inst, 0)?;
                    if v.abs & 1 != 0 {
                        let m = self.s.m.i32(0x7FFF);
                        h = self.s.m.bin(c, Bin::And, h, m);
                    }
                    if v.neg & 1 != 0 {
                        let s = self.s.m.i32(0x8000);
                        h = self.s.m.bin(c, Bin::Xor, h, s);
                    }
                    h
                } else {
                    let x = self.fsrc(inst, 0)?;
                    self.as_int(x)
                };
                let mask = self.src(inst, 1)?;
                let k = |l: &mut Self, v: u32| l.s.m.i32(v);
                let (exp_sh, sign_sh, exp_mask, mant_mask, quiet_bit) = if f16 {
                    (10, 15, 0x1F, 0x03FF, 0x0200)
                } else {
                    (23, 31, 0xFF, 0x7F_FFFF, 0x40_0000)
                };
                let (k_exp, k_sign, k_emax, mant, quiet) = (
                    k(self, exp_sh),
                    k(self, sign_sh),
                    k(self, exp_mask),
                    k(self, mant_mask),
                    k(self, quiet_bit),
                );
                let e = self.s.m.bin(c, Bin::LShr, x, k_exp);
                let e = self.s.m.bin(c, Bin::And, e, k_emax);
                let m = self.s.m.bin(c, Bin::And, x, mant);
                let neg = self.s.m.bin(c, Bin::LShr, x, k_sign);
                let zero = k(self, 0);
                let (e0, emax) = (
                    self.s.m.cmp(c, pred::EQ, e, zero),
                    self.s.m.cmp(c, pred::EQ, e, k_emax),
                );
                let m0 = self.s.m.cmp(c, pred::EQ, m, zero);
                let q = self.s.m.bin(c, Bin::And, x, quiet);
                let q = self.s.m.cmp(c, pred::NE, q, zero);
                // Positive classes 6-9; negative ones are 11 minus those.
                let (normal, inf, zero_c, denorm) =
                    (k(self, 8), k(self, 9), k(self, 6), k(self, 7));
                let t = self.s.m.select(c, m0, zero_c, denorm);
                let t = self.s.m.select(c, e0, t, normal);
                let t = self.s.m.select(c, emax, inf, t);
                let eleven = k(self, 11);
                let mirrored = self.s.m.bin(c, Bin::Sub, eleven, t);
                let is_neg = self.s.m.cmp(c, pred::NE, neg, zero);
                let t = self.s.m.select(c, is_neg, mirrored, t);
                let (one, snan) = (k(self, 1), k(self, 0));
                let nan_class = self.s.m.select(c, q, one, snan);
                let yes = self.s.m.bool(true);
                let nan = self.s.m.bin(c, Bin::Xor, m0, yes);
                let nan = self.s.m.bin(c, Bin::And, nan, emax);
                let t = self.s.m.select(c, nan, nan_class, t);
                let bit = self.s.m.bin(c, Bin::LShr, mask, t);
                let bit = self.s.m.bin(c, Bin::And, bit, one);
                self.s.m.cmp(c, pred::NE, bit, zero)
            }
            "f32" | "f16" => {
                // Always false or true, NaNs included: constants, as for the
                // integer compares. As `fcmp false`/`fcmp true`, which DXC
                // never emits, WARP removes its device at the first dispatch.
                if op == "f" || op == "tru" {
                    self.lane(inst, Some(op == "tru"));
                    return Ok(());
                }
                let (a, b) = if ty == "f16" {
                    if self.native_f16_on() {
                        (self.half_src_f16(inst, 0)?, self.half_src_f16(inst, 1)?)
                    } else {
                        (self.half_fsrc(inst, 0)?, self.half_fsrc(inst, 1)?)
                    }
                } else {
                    (self.fsrc(inst, 0)?, self.fsrc(inst, 1)?)
                };
                if op == "lg" {
                    // Ordered and not equal, false for a NaN, as `olt | ogt`.
                    // `fcmp one` means the same, but the AMD D3D12 driver
                    // runs it as unordered (true for a NaN) where NVIDIA
                    // and WARP do not; olt and ogt agree on all three.
                    let lt = self.s.m.cmp(c, pred::OLT, a, b);
                    let gt = self.s.m.cmp(c, pred::OGT, a, b);
                    self.s.m.bin(c, Bin::Or, lt, gt)
                } else {
                    let p = match op {
                        "lt" => pred::OLT,
                        "eq" => pred::OEQ,
                        "le" => pred::OLE,
                        "gt" => pred::OGT,
                        "ge" => pred::OGE,
                        "o" => pred::ORD,
                        "u" => pred::UNO,
                        "nge" => pred::ULT,
                        "nlg" => pred::UEQ,
                        "ngt" => pred::ULE,
                        "nle" => pred::UGT,
                        "neq" => pred::UNE,
                        "nlt" => pred::UGE,
                        _ => return Err(inst.name()),
                    };
                    self.s.m.cmp(c, p, a, b)
                }
            }
            "u64" | "i64" => {
                let (a, b) = (self.src64(inst, 0)?, self.src64(inst, 1)?);
                let signed = ty == "i64";
                let p = match op {
                    "eq" => pred::EQ,
                    "ne" | "lg" => pred::NE,
                    "lt" if signed => pred::SLT,
                    "le" if signed => pred::SLE,
                    "gt" if signed => pred::SGT,
                    "ge" if signed => pred::SGE,
                    "lt" => pred::IULT,
                    "le" => pred::IULE,
                    "gt" => pred::IUGT,
                    "ge" => pred::IUGE,
                    _ => return Err("a 64-bit compare"),
                };
                self.s.m.cmp(c, p, a, b)
            }
            "u32" | "i32" | "u16" | "i16" => {
                let (a, b) = if ty.ends_with("16") {
                    let (mut a, mut b) = (self.half_int_src(inst, 0)?, self.half_int_src(inst, 1)?);
                    if ty == "i16" {
                        let k16 = self.s.m.i32(16);
                        for x in [&mut a, &mut b] {
                            let t = self.s.m.bin(c, Bin::Shl, *x, k16);
                            *x = self.s.m.bin(c, Bin::AShr, t, k16);
                        }
                    }
                    (a, b)
                } else {
                    (self.src(inst, 0)?, self.src(inst, 1)?)
                };
                let signed = ty == "i32" || ty == "i16";
                let p = match op {
                    "eq" => pred::EQ,
                    "ne" | "lg" => pred::NE,
                    "lt" if signed => pred::SLT,
                    "le" if signed => pred::SLE,
                    "gt" if signed => pred::SGT,
                    "ge" if signed => pred::SGE,
                    "lt" => pred::IULT,
                    "le" => pred::IULE,
                    "gt" => pred::IUGT,
                    "ge" => pred::IUGE,
                    "f" | "t" => {
                        self.lane(inst, Some(op == "t"));
                        return Ok(());
                    }
                    _ => return Err("an integer compare"),
                };
                self.s.m.cmp(c, p, a, b)
            }
            _ => return Err(inst.name()),
        };
        self.lane_bits_for(inst, r);
        Ok(())
    }

    fn lane(&mut self, inst: &Inst, value: Option<bool>) {
        let b = self.s.m.bool(value == Some(true));
        self.lane_bits_for(inst, b);
    }

    fn lane_bits_for(&mut self, inst: &Inst, r: V) {
        let Fields::Valu(v) = &inst.fields else {
            return;
        };
        let code = if inst.name().starts_with("v_cmpx") {
            Some(EXEC)
        } else {
            match v.dst {
                Some(Operand::Scalar { code, .. }) => Some(code),
                _ => None,
            }
        };
        if let Some(lo) = code.and_then(|c| inst.write(Reg::S(c))) {
            self.lane_bits.insert(lo, r);
        }
        for &(_, w) in &inst.writes {
            self.vals
                .entry(w)
                .or_insert(Val::Missing("a lane mask read as data"));
        }
    }

    fn interp(&mut self, inst: &Inst, site: Site) -> Result<(), Why> {
        let Some(&interp) = self.interps.get(&site) else {
            return Err("the first half of an interpolation");
        };
        let name = inst.name();
        let (dst, src) = match &inst.fields {
            Fields::Vintrp { dst, src, .. } => (*dst, Some(*src)),
            Fields::Valu(v) => {
                if v.abs != 0 || v.neg != 0 {
                    return Err("interpolation operand modifiers");
                }
                (v.dst.ok_or("an interpolation")?, v.src.get(1).copied())
            }
            _ => unreachable!(),
        };
        let Operand::Vector { reg, .. } = dst else {
            return Err("an interpolation");
        };
        // A float operand of the instruction.
        let float = |l: &mut Self, op: Option<Operand>| -> Result<V, Why> {
            let x = l.operand(inst, &op.ok_or("an interpolation operand")?)?;
            Ok(l.as_float(x))
        };
        // What the result adds to the evaluated channel (a second half's
        // first half, when the halves evaluate on their own).
        let mut add = None;
        let (attribute, eval) = match *interp {
            Interp::Interpolated {
                attribute,
                barycentric,
                ..
            } => {
                let mode = interp_mode(barycentric).ok_or("pull-model interpolation")?;
                let eval = if self.per_vertex(attribute.row) {
                    // The element is read per vertex elsewhere, so it is
                    // constant: weigh its vertices with SV_Barycentrics.
                    let mut ij = [None; 2];
                    for (index, w) in ij.iter_mut().enumerate() {
                        let x = match self.barycentric(barycentric, index as u8) {
                            Val::I32(x) => x,
                            Val::Missing(w) => return Err(w),
                            Val::Bit(_) => unreachable!(),
                        };
                        *w = Some(self.as_float(x));
                    }
                    Eval::Weights {
                        p0: true,
                        i: ij[0],
                        j: ij[1],
                    }
                } else {
                    Eval::Mode(mode)
                };
                (attribute, eval)
            }
            // P0, the provoking vertex: a flat (nointerpolation) input.
            Interp::Vertex {
                attribute,
                vertex: 2,
            } => (attribute, Eval::Mode(1)),
            // P10 and P20: what the first and second halves weigh, P1 - P0
            // and P2 - P0, which is what the hardware holds for an
            // attribute the program also interpolates.
            Interp::Vertex { attribute, vertex } if self.interpolated(attribute.row) => {
                let one = Some(self.s.m.f32(1f32.to_bits()));
                let (i, j) = if vertex == 0 {
                    (one, None)
                } else {
                    (None, one)
                };
                (attribute, Eval::Weights { p0: false, i, j })
            }
            Interp::Vertex { .. } => return Err("a non-provoking vertex value"),
            // A half of an interpolation with computed i or j: P0 + i P10,
            // or the old dst (f16: the third operand) + j P20.
            Interp::Weighted { attribute } if name.starts_with("v_interp_p1") => {
                let i = Some(float(self, src)?);
                (
                    attribute,
                    Eval::Weights {
                        p0: true,
                        i,
                        j: None,
                    },
                )
            }
            Interp::Weighted { attribute } => {
                let old = match &inst.fields {
                    Fields::Valu(v) => v.src.get(2).copied(),
                    _ => Some(dst),
                };
                add = Some(float(self, old)?);
                let j = Some(float(self, src)?);
                (
                    attribute,
                    Eval::Weights {
                        p0: false,
                        i: None,
                        j,
                    },
                )
            }
        };
        let packing = match &self.x.native.io {
            StageIo::Ps { inputs, .. } => inputs
                .iter()
                .find(|i| i.row == attribute.row && i.fp16)
                .map(|i| {
                    let packs = if i.pack2 {
                        input_packs(&self.x.native.io, &self.s.inputs)
                    } else {
                        Vec::new()
                    };
                    (i.pack2, packs)
                }),
            _ => None,
        };
        let f16 = name.ends_with("_f16");
        // The evaluated channel plus `add`, as a float.
        let total = |l: &mut Self, row: u8, ch: u8| -> Result<V, Why> {
            let x = l.eval_channel(row, ch, eval)?;
            let x = l.as_float(x);
            Ok(match add {
                Some(a) => l.s.m.bin(l.cur, Bin::Add, a, x),
                None => x,
            })
        };
        let x = match packing {
            None if f16 || attribute.high => return Err("a 16-bit read of a 32-bit input"),
            None => {
                let x = total(self, attribute.row, attribute.channel)?;
                self.as_int(x)
            }
            Some((pack2, packs)) => {
                // 16-bit values: one in the low half of each dword, or two
                // per dword (`packed_half`); the host's are 32-bit floats.
                let half = |l: &mut Self, h: u8| -> Result<Option<V>, Why> {
                    let src = if pack2 {
                        packed_half(&l.s.inputs, &packs, attribute.row, h)
                    } else {
                        h.is_multiple_of(2).then_some((attribute.row, h / 2))
                    };
                    match src {
                        Some((row, ch)) => total(l, row, ch).map(Some),
                        None => Ok(None),
                    }
                };
                let to_f16 = |l: &mut Self, f: V| l.f16_narrow(f);
                let h = 2 * attribute.channel + u8::from(attribute.high);
                let c = self.cur;
                if name == "v_interp_p1ll_f16" {
                    // An f32 result from 16-bit vertex values.
                    let f = half(self, h)?.ok_or("a packed input half no element holds")?;
                    self.as_int(f)
                } else if f16 {
                    // omod, then clamp, before the one rounding to 16 bits (as
                    // `valu16_op` does); op_sel[3] picks the destination half and
                    // the other half is kept.
                    let mut f = half(self, h)?.ok_or("a packed input half no element holds")?;
                    let Fields::Valu(v) = &inst.fields else {
                        unreachable!()
                    };
                    if v.omod != 0 {
                        let factor = [1.0f32, 2.0, 4.0, 0.5][usize::from(v.omod)];
                        let k = self.s.m.f32(factor.to_bits());
                        f = self.s.m.bin(c, Bin::Mul, f, k);
                    }
                    if v.clamp {
                        f = self.unary(7, f);
                    }
                    let lo = to_f16(self, f);
                    if v.opsel >> 3 & 1 == 0 {
                        // The low half: the shared write below, keeping the
                        // emitted bytes (and so drivers' caches) as before.
                        self.low_half(inst, reg, lo)
                    } else {
                        // A pixel interpolates in every lane; guards only hide inactive ones.
                        return self.write_half(inst, lo, None);
                    }
                } else if matches!(eval, Eval::Mode(1)) {
                    // The whole dword of a flat input: both halves.
                    let h = 2 * attribute.channel;
                    let z = self.s.m.i32(0);
                    let lo = match half(self, h)? {
                        Some(f) => to_f16(self, f),
                        None => z,
                    };
                    let hi = match half(self, h + 1)? {
                        Some(f) => to_f16(self, f),
                        None => z,
                    };
                    let k16 = self.s.m.i32(16);
                    let hi = self.s.m.bin(c, Bin::Shl, hi, k16);
                    self.s.m.bin(c, Bin::Or, lo, hi)
                } else {
                    return Err("32-bit interpolation of a 16-bit input");
                }
            }
        };
        // A pixel interpolates in every lane; guards only hide inactive ones.
        self.write(inst, Reg::V(reg), x, None);
        Ok(())
    }

    /// Whether the program reads attribute row `row` per vertex (an
    /// interpolation with computed barycentrics, or P10 or P20): then its
    /// element is declared constant and read with `attributeAtVertex`.
    fn per_vertex(&self, row: u8) -> bool {
        self.x.io.interps.iter().any(|(_, i)| match *i {
            Interp::Weighted { attribute } => attribute.row == row,
            Interp::Vertex { attribute, vertex } => {
                attribute.row == row && vertex != 2 && self.interpolated(row)
            }
            Interp::Interpolated { .. } => false,
        })
    }

    /// Whether the program interpolates attribute row `row` (so the
    /// hardware holds P1 - P0 and P2 - P0 for it).
    fn interpolated(&self, row: u8) -> bool {
        self.x.io.interps.iter().any(|(_, i)| match *i {
            Interp::Interpolated { attribute, .. } | Interp::Weighted { attribute } => {
                attribute.row == row
            }
            Interp::Vertex { .. } => false,
        })
    }

    /// Channel `ch` of input row `row` evaluated as `eval` says, as raw bits.
    fn eval_channel(&mut self, row: u8, ch: u8, eval: Eval) -> Result<V, Why> {
        let (id, col) = self
            .find_input(row, ch)
            .ok_or("an input the signature lacks")?;
        let mode = match eval {
            Eval::Mode(mode) => mode,
            Eval::Weights { .. } => 1,
        };
        let e = &mut self.s.inputs[id];
        if e.interp != mode && e.usage != 0 {
            return Err("one input interpolated two ways");
        }
        e.interp = mode;
        let Eval::Weights { p0, i, j } = eval else {
            return match self.load_any_input(id, col) {
                Val::I32(x) => Ok(x),
                _ => Err("an input"),
            };
        };
        let v0 = self.vertex_input(id, col, 0);
        let c = self.cur;
        let mut acc = p0.then_some(v0);
        for (k, w) in [(1, i), (2, j)] {
            let Some(w) = w else { continue };
            let vk = self.vertex_input(id, col, k);
            let d = self.s.m.bin(c, Bin::Sub, vk, v0);
            acc = Some(match acc {
                Some(a) => self.fmad(w, d, a),
                None => self.s.m.bin(c, Bin::Mul, w, d),
            });
        }
        let acc = acc.ok_or("an interpolation")?;
        Ok(self.as_int(acc))
    }

    /// Vertex `k` (0 the provoking vertex, as `barycentric` orders them)
    /// of a constant input element's channel, as a float.
    fn vertex_input(&mut self, id: usize, col: u8, k: u8) -> V {
        let e = &mut self.s.inputs[id];
        e.usage |= 1 << col;
        let int = e.comp != 9;
        let (ty, suffix) = if int {
            (self.s.t.i32, ".i32")
        } else {
            (self.s.t.f32, ".f32")
        };
        self.s.flags |= flags::BARYCENTRICS;
        let entry = self.s.entry;
        let args = [
            self.s.m.i32(id as u32),
            self.s.m.i32(0),
            self.s.m.i8(col),
            self.s.m.i8(k),
        ];
        let v = self.s.op(
            entry,
            &format!("attributeAtVertex{suffix}"),
            Attr::ReadNone,
            ty,
            137,
            &args,
        );
        if int {
            self.s.m.cast(entry, Cast::Bitcast, v, self.s.t.f32)
        } else {
            v
        }
    }

    /// `x` (an f16 in the low bits) as the low half of VGPR `reg`: 16-bit
    /// results keep the register's high half (GFX10).
    fn low_half(&mut self, inst: &Inst, reg: u8, x: V) -> V {
        let c = self.cur;
        let old = match inst.read(Reg::V(reg)).map(|o| self.i32_of(o)) {
            Some(Ok(o)) => o,
            _ => self.s.m.i32(0),
        };
        let (high, low) = (self.s.m.i32(0xFFFF_0000), self.s.m.i32(0xFFFF));
        let old = self.s.m.bin(c, Bin::And, old, high);
        let x = self.s.m.bin(c, Bin::And, x, low);
        self.s.m.bin(c, Bin::Or, old, x)
    }

    fn image(&mut self, inst: &Inst, b: usize, i: usize) -> Result<(), Why> {
        let Fields::Image {
            data,
            addr,
            dmask,
            dim,
            unorm,
            a16,
            d16,
            tfe,
            lwe,
            ..
        } = &inst.fields
        else {
            unreachable!()
        };
        if *tfe || *lwe {
            return Err("an image access with tfe or lwe");
        }
        let name = inst.name();
        // A load or sample with no channel enabled returns the first.
        let dmask = if *dmask == 0 { &1 } else { dmask };
        let site = (b, i);
        let guard = self.guard(b, i)?;
        let c = self.cur;
        let (kind, coords) = match dim {
            0 => (1, 1),
            1 => (2, 2),
            2 => (4, 3),
            // Sampled (face coordinates and face, see `cube_direction`) or
            // sized only.
            3 if name.starts_with("image_sample")
                || name.starts_with("image_gather")
                || name == "image_get_resinfo" =>
            {
                (5, 3)
            }
            4 => (6, 2),
            5 => (7, 3),
            _ => return Err("an image dimension (cube loads or MSAA)"),
        };
        // Address VGPRs in order.
        let mut regs = Vec::new();
        for a in addr {
            if let Operand::Vector { reg, dwords } = *a {
                regs.extend((0..dwords).map(|k| reg + k));
            }
        }
        // Full 32-bit address VGPR at `reg_idx` (offset, bias, z-compare).
        let addr_u32 = |l: &mut Self, reg_idx: usize| -> Result<V, Why> {
            let r = *regs.get(reg_idx).ok_or("an image address")?;
            let v = inst.read(Reg::V(r)).ok_or("an image address")?;
            l.i32_of(v)
        };
        // With a16, two 16-bit components per VGPR starting at `base_reg`, low half first.
        let addr_packed = |l: &mut Self, base_reg: usize, k: usize| -> Result<V, Why> {
            let x = addr_u32(l, base_reg + if *a16 { k / 2 } else { k })?;
            if !*a16 {
                return Ok(x);
            }
            let c = l.cur;
            let (sh, mask) = (l.s.m.i32(16 * (k as u32 % 2)), l.s.m.i32(0xFFFF));
            let x = l.s.m.bin(c, Bin::LShr, x, sh);
            Ok(l.s.m.bin(c, Bin::And, x, mask))
        };
        let addr_val = |l: &mut Self, k: usize| -> Result<V, Why> { addr_packed(l, 0, k) };
        let src = self
            .descriptors
            .get(&(site, false))
            .copied()
            .ok_or("an untracked image")?;
        let store = name.starts_with("image_store");
        let uav = store
            || self
                .used_kind(src)
                .is_some_and(|u| u.kind == ResourceType::Uav);
        let props = (kind | if uav { 0x1000 } else { 0 }, 0x409);
        if let Some(op) = name.strip_prefix("image_atomic_") {
            // GLC returns the old value. DXIL implements subtraction by adding
            // the two's complement of the operand at the same width.
            let code = match op {
                "add" | "sub" => 0,
                "and" => 1,
                "or" => 2,
                "xor" => 3,
                "smin" => 4,
                "smax" => 5,
                "umin" => 6,
                "umax" => 7,
                "swap" => 8,
                "cmpswap" => u32::MAX,
                _ => return Err(name),
            };
            let Fields::Image { cache, .. } = &inst.fields else {
                unreachable!()
            };
            if *d16 || *a16 {
                return Err("a 16-bit image atomic");
            }
            // Compare-exchange consumes a replacement followed by a comparand.
            let compare = code == u32::MAX;
            let wide = match (compare, *dmask) {
                (false, 1) | (true, 3) => false,
                (false, 3) | (true, 15) => true,
                _ => return Err("an image atomic data mask"),
            };
            let iu = self.s.m.undef(self.s.t.i32);
            let mut cs = vec![iu; 3];
            for (k, slot) in cs.iter_mut().enumerate().take(coords) {
                *slot = addr_val(self, k)?;
            }
            let Operand::Vector { reg, .. } = *data else {
                return Err("image atomic data");
            };
            let width = if wide { 2 } else { 1 };
            let vals = self.vgprs(inst, data, if compare { 2 * width } else { width })?;
            let (ty, component) = if wide {
                self.s.flags |= flags::INT64 | flags::ATOMIC_TYPED64 | flags::ATOMIC_HEAP64;
                (self.s.m.int(64), 0x107) // one uint64_t in an R32G32_UINT view
            } else {
                (self.s.t.i32, 0x105)
            };
            let original = if wide {
                self.join64(vals[0], vals[1])
            } else {
                vals[0]
            };
            let value = if op == "sub" {
                let zero = self.s.m.int_const(ty, 0);
                self.s.m.bin(c, Bin::Sub, zero, original)
            } else {
                original
            };
            let h = self.handle(site, src, false, (kind | 0x1000, component))?;
            let mut args = vec![h];
            let (intrinsic, opcode) = if compare {
                let comparand = if wide {
                    self.join64(vals[2], vals[3])
                } else {
                    vals[1]
                };
                args.extend(cs);
                args.extend([comparand, value]);
                let intrinsic = if wide {
                    "atomicCompareExchange.i64"
                } else {
                    "atomicCompareExchange.i32"
                };
                (intrinsic, 79)
            } else {
                args.push(self.s.m.i32(code));
                args.extend(cs);
                args.push(value);
                (
                    if wide {
                        "atomicBinOp.i64"
                    } else {
                        "atomicBinOp.i32"
                    },
                    78,
                )
            };
            let at = self.begin_guarded(guard);
            let r = self
                .s
                .op(self.cur, intrinsic, Attr::NoUnwind, ty, opcode, &args);
            if cache.glc {
                let old = self.end_guarded(at, &[(r, original)])[0];
                if wide {
                    let (lo, hi) = self.split64(old);
                    self.write(inst, Reg::V(reg), lo, None);
                    self.write(inst, Reg::V(reg + 1), hi, None);
                } else {
                    self.write(inst, Reg::V(reg), old, None);
                }
            } else {
                self.end_guarded(at, &[]);
            }
            return Ok(());
        }
        if store {
            if name != "image_store" {
                return Err("an image store to a mip level");
            }
            // shortcut: stores are taken to write all four channels of a
            // float format (the console converts by the view's format).
            if *dmask != 0xF {
                return Err("an image store of some channels");
            }
            let iu = self.s.m.undef(self.s.t.i32);
            let mut cs = vec![iu; 3];
            for (k, slot) in cs.iter_mut().enumerate().take(coords) {
                *slot = addr_val(self, k)?;
            }
            let Operand::Vector { reg, .. } = *data else {
                return Err("image store data");
            };
            let mut vals = Vec::new();
            for k in 0..4u8 {
                // d16: two f16 channels per VGPR, low half first.
                let r = if *d16 { k / 2 } else { k };
                let v = inst.read(Reg::V(reg + r)).ok_or("image store data")?;
                vals.push(if *d16 {
                    let mut x = self.i32_of(v)?;
                    if k % 2 == 1 {
                        let k16 = self.s.m.i32(16);
                        x = self.s.m.bin(self.cur, Bin::LShr, x, k16);
                    }
                    let f32t = self.s.t.f32;
                    self.s
                        .op(self.cur, "legacyF16ToF32", Attr::ReadNone, f32t, 131, &[x])
                } else {
                    self.float_of(v)?
                });
            }
            let h = self.handle(site, src, false, props)?;
            let at = self.begin_guarded(guard);
            let mut args = vec![h];
            args.extend(cs);
            args.extend(vals);
            args.push(self.s.m.i8(0xF));
            let void = self.s.t.void;
            self.s.op(
                self.cur,
                "textureStore.f32",
                Attr::NoUnwind,
                void,
                67,
                &args,
            );
            self.end_guarded(at, &[]);
            return Ok(());
        }
        let has_cl = name.ends_with("_cl");
        let (op, sample) = match name {
            "image_sample" | "image_sample_o" | "image_sample_cl" => (60, true),
            "image_sample_lz" | "image_sample_l" | "image_sample_lz_o" => (62, true),
            "image_sample_b" | "image_sample_b_cl" => (61, true),
            "image_sample_c_lz" => (65, true),
            "image_sample_d" | "image_sample_d_cl" => (63, true),
            "image_get_lod" if self.s.pixel => (81, true),
            // Implicit derivatives: pixel shaders only.
            "image_sample_c" if self.s.pixel => (64, true),
            "image_sample_c_cl" if self.s.pixel => (64, true),
            "image_gather4" | "image_gather4_lz" | "image_gather4_lz_o" | "image_gather4_l" | "image_gather4_l_o" => (73, true),
            "image_load" | "image_load_mip" => (66, false),
            "image_get_resinfo" => (72, false),
            _ => return Err(name),
        };
        if op == 72 {
            // Width, height, depth or layers, levels (per dmask) of the level
            // in the first address: DXIL's dimensions; a channel DXIL leaves
            // out reads 1 (UAVs: one level).
            let h = self.handle(site, src, false, props)?;
            let mip = if uav {
                self.s.m.undef(self.s.t.i32)
            } else {
                addr_val(self, 0)?
            };
            let i32t = self.s.t.i32;
            let dims = self.s.m.named_struct("dx.types.Dimensions", vec![i32t; 4]);
            let d = self
                .s
                .op(c, "getDimensions", Attr::ReadOnly, dims, 72, &[h, mip]);
            let one = self.s.m.i32(1);
            let present = match kind {
                1 => [true, false, false, true],
                2 | 5 | 6 => [true, true, false, true],
                _ => [true, true, true, true],
            };
            let Operand::Vector { reg, .. } = *data else {
                return Err("an image result");
            };
            for (k, ch) in (0..4u32).filter(|ch| dmask >> ch & 1 != 0).enumerate() {
                let x = if ch == 3 && uav || !present[ch as usize] {
                    one
                } else {
                    self.s.m.extract(c, d, ch)
                };
                self.write(inst, Reg::V(reg + k as u8), x, guard);
            }
            return Ok(());
        }
        if uav && op != 66 {
            return Err("sampling a UAV");
        }
        let int_load = !sample && !*d16 && self.image_load_read_as_int(inst);
        let load_props = if int_load {
            (kind | if uav { 0x1000 } else { 0 }, 0x405)
        } else {
            props
        };
        let h = self.handle(site, src, false, load_props)?;
        let fu = self.s.m.undef(self.s.t.f32);
        let iu = self.s.m.undef(self.s.t.i32);
        // A gather at a named level, done as four texel reads (below).
        let mut gathered: Option<[V; 4]> = None;
        // The results to take the channels from: one, or one per sampler a branch chooses
        // between, with the number of the chosen one (`chosen_samplers`).
        let mut chosen = None;
        let rs = if sample {
            let ss = self
                .descriptors
                .get(&(site, true))
                .copied()
                .ok_or("an untracked sampler")?;
            // Comparison: the reference value is the first address after
            // the bias, and the sampler is a comparison sampler.
            let cmp = matches!(op, 64 | 65);
            if cmp && (*a16 || dmask.count_ones() != 1) {
                return Err("a comparison sample of 16-bit coordinates or several channels");
            }
            let sprops = (14 | if cmp { 0x8000 } else { 0 }, 0);
            let shs = match self.chosen_samplers(site, ss, sprops)? {
                Some((handles, edge)) => {
                    chosen = Some(edge);
                    handles
                }
                None => vec![self.handle(site, ss, true, sprops)?],
            };
            let sh = shs[0];
            // Texel offsets (`_o`) come first: x in bits 0-5, y in 8-13,
            // signed (programmable offsets: gathers only).
            let offset_word = name.ends_with("_o");
            let first = usize::from(offset_word)
                + usize::from(name.starts_with("image_sample_b"))
                + usize::from(cmp);
            // Coordinates the size divides (not the array slice); explicit
            // gradients (x then y) come before the coordinates.
            let spatial = coords - usize::from(kind == 6 || kind == 7);
            // A cube's gradients are the two of its face coordinates.
            let grads = if kind == 5 { 2 } else { spatial };
            let deriv_regs = if op == 63 {
                if *a16 {
                    grads.div_ceil(2)
                } else {
                    grads
                }
            } else {
                0
            };
            let coord_base = first + 2 * deriv_regs;
            // With a16, sampling coordinates, gradients, LOD and clamp are f16.
            let to_float = |l: &mut Self, x: V| {
                if *a16 {
                    let f = l.s.t.f32;
                    l.s.op(l.cur, "legacyF16ToF32", Attr::ReadNone, f, 131, &[x])
                } else {
                    l.as_float(x)
                }
            };
            if kind == 5 && (*unorm || op == 81) {
                return Err("a cube sample with texel coordinates or a level query");
            }
            // The coordinates the host's sampler takes, of the coordinate VGPRs' values `raw`
            // (from `coord_base`): the f16 halves under a16, a cube's direction, texel
            // coordinates divided by the size of level 0.
            let make_coords = |l: &mut Self, raw: &[V]| -> Vec<V> {
                let mut cs = vec![fu; 4];
                for (k, slot) in cs.iter_mut().enumerate().take(coords) {
                    let mut x = raw[if *a16 { k / 2 } else { k }];
                    if *a16 {
                        let c = l.cur;
                        let (sh, mask) = (l.s.m.i32(16 * (k as u32 % 2)), l.s.m.i32(0xFFFF));
                        let t = l.s.m.bin(c, Bin::LShr, x, sh);
                        x = l.s.m.bin(c, Bin::And, t, mask);
                    }
                    *slot = to_float(l, x);
                }
                if kind == 5 {
                    let dir = l.cube_direction(cs[0], cs[1], cs[2]);
                    cs[..3].copy_from_slice(&dir);
                }
                if *unorm {
                    // Texel coordinates: divided by the size of level 0.
                    let i32t = l.s.t.i32;
                    let dims = l.s.m.named_struct("dx.types.Dimensions", vec![i32t; 4]);
                    let z = l.s.m.i32(0);
                    let d = l.s.op(c, "getDimensions", Attr::ReadOnly, dims, 72, &[h, z]);
                    for (k, slot) in cs.iter_mut().enumerate().take(spatial) {
                        let n = l.s.m.extract(c, d, k as u32);
                        let n = l.s.m.cast(c, Cast::UiToFp, n, l.s.t.f32);
                        *slot = l.s.m.bin(c, Bin::SDiv, *slot, n);
                    }
                }
                cs
            };
            let coord_regs = if *a16 { coords.div_ceil(2) } else { coords };
            let raw = (0..coord_regs)
                .map(|j| addr_u32(self, coord_base + j))
                .collect::<Result<Vec<_>, _>>()?;
            let mut cs = make_coords(self, &raw);
            if op == 81 && shs.len() > 1 {
                return Err("a level query with a sampler chosen by control flow");
            }
            if op == 81 {
                // The clamped then the unclamped level of detail.
                let Operand::Vector { reg, .. } = *data else {
                    return Err("an image result");
                };
                // Only the spatial coordinates: an array's layer must be
                // undef (DXIL validation).
                for slot in cs.iter_mut().skip(spatial) {
                    *slot = fu;
                }
                let f32t = self.s.t.f32;
                for (k, ch) in (0..2u32).filter(|ch| dmask >> ch & 1 != 0).enumerate() {
                    let clamped = self.s.m.bool(ch == 0);
                    let lod = self.s.op(
                        c,
                        "calculateLOD.f32",
                        Attr::ReadOnly,
                        f32t,
                        81,
                        &[h, sh, cs[0], cs[1], cs[2], clamped],
                    );
                    let x = self.as_int(lod);
                    self.write(inst, Reg::V(reg + k as u8), x, guard);
                }
                return Ok(());
            }
            let offsets = if kind == 5 {
                0
            } else {
                (coords - usize::from(kind == 6 || kind == 7)).min(3)
            };
            let zero = self.s.m.i32(0);
            let mut os = vec![iu; 3];
            for o in os.iter_mut().take(offsets) {
                *o = zero;
            }
            if offset_word && offsets > 0 {
                // The offset word is always 32-bit (6-bit signed X/Y/Z in bits
                // 0..5, 8..13, 16..21), even under `a16`. DXIL `sample*` ops
                // require immediate constant offsets in -8..=7; fold constant
                // words in range directly, and keep dynamic extraction for
                // programmable gathers / out-of-range offsets.
                let w = addr_u32(self, 0)?;
                let folded = self.s.m.int_value(w).and_then(|w| {
                    let w = w as u32;
                    let fields: Vec<i32> = (0..offsets)
                        .map(|k| {
                            let x = (w >> (8 * k) & 0x3F) as i32;
                            if x >= 32 { x - 64 } else { x }
                        })
                        .collect();
                    fields.iter().all(|&f| (-8..=7).contains(&f)).then_some(fields)
                });
                if let Some(fields) = folded {
                    for (o, f) in os.iter_mut().zip(fields) {
                        *o = self.s.m.i32(f as u32);
                    }
                } else {
                    for (k, at) in [(0, 26), (1, 18), (2, 10)].into_iter().take(offsets) {
                        // Bits at..at+5 sign-extended: shift up, then down.
                        let left = self.s.m.i32(at);
                        let t = self.s.m.bin(c, Bin::Shl, w, left);
                        let k26 = self.s.m.i32(26);
                        os[k] = self.s.m.bin(c, Bin::AShr, t, k26);
                    }
                }
            }
            // A point sampler of the console with its truncation bit clear (word 0, bit 27) rounds
            // the scaled coordinate to nearest-even on a grid of a texel, then drops the fraction;
            // the host's (D3D's) truncates. Mesa's RADV reads the bit so (commit 58f25098), but its
            // message's 1/64 grid does not fit the hardware: PC RDNA2 (gfx1036) point samples read
            // back a grid of 1/256 of a texel, D3D's 8 subtexel bits, and (5 - 1/128) / 32 reads
            // texel 4 there, which a 1/64 grid would round to 5. On NVIDIA, u = n * (1 / w) a few
            // ULPs above an edge reads the texel before it, where the console rounds to the one
            // after.
            //
            // For the programs `by_hash::ROUNDED_POINT_SAMPLES` names (each entry says which of its
            // samples read at edges and what the texel before breaks), the coordinates move up by
            // 1/512 of a texel of the level the host reads, half that grid step. That moves only
            // coordinates within 1/512 of a texel below an edge, which a rounding grid of 1/256 or
            // coarser sends to the texel after it; a coordinate further below reads what it read
            // before. Every other program truncates as the host does: the grid of the console's own
            // part is not measured. Unnormalised coordinates, implicit levels, cubes, gathers,
            // samplers with a linear mip filter, and samplers from the heap or chosen by control
            // flow are left alone.
            if op == 62
                && super::by_hash::current_lowering().rounded_points
                && !*unorm
                && kind != 5
                && let Source::Constant(w) = ss
                && let [w0, w1, w2, w3, ..] = w[..]
                && point_rounds(w0, w2)
            {
                let (i32t, f32t) = (self.s.t.i32, self.s.t.f32);
                let dims = self.s.m.named_struct("dx.types.Dimensions", vec![i32t; 4]);
                let zero = self.s.m.i32(0);
                let sampler = super::StaticSampler::from_words([w0, w1, w2, w3]);
                // The level the host's sampler reads: the named one (0 for `_lz`) plus the
                // sampler's bias, within the sampler's levels, rounded half up (D3D's point mip
                // filter), within the view's. It is level 0, with nothing to compute, when the
                // sampler's levels are 0 to 0 (as without a mip filter) or for `_lz` with no
                // bias up and no least level above 0.
                let named_level = name == "image_sample_l";
                let mip = if sampler.max_lod == 0.0 && sampler.min_lod == 0.0
                    || !named_level && sampler.mip_lod_bias <= 0.0 && sampler.min_lod == 0.0
                {
                    zero
                } else {
                    let bias = self.s.m.f32(sampler.mip_lod_bias.to_bits());
                    let biased = if named_level {
                        let lod = addr_packed(self, coord_base, coords)?;
                        let lod = to_float(self, lod);
                        self.s.m.bin(c, Bin::Add, lod, bias)
                    } else {
                        bias
                    };
                    let hi = self.s.m.f32(sampler.max_lod.to_bits());
                    let lo = self.s.m.f32(sampler.min_lod.to_bits());
                    let lod = self.binary(36, biased, hi); // min
                    let lod = self.binary(35, lod, lo); // max
                    let half = self.s.m.f32(0.5f32.to_bits());
                    let lod = self.s.m.bin(c, Bin::Add, lod, half);
                    // The sampler's bounds are nonnegative, so conversion floors the level.
                    let mip = self.s.m.cast(c, Cast::FpToUi, lod, i32t);
                    let base = self.s.op(c, "getDimensions", Attr::ReadOnly, dims, 72, &[h, zero]);
                    let levels = self.s.m.extract(c, base, 3);
                    let one = self.s.m.i32(1);
                    let last = self.s.m.bin(c, Bin::Sub, levels, one);
                    self.s.op(c, "binary.i32", Attr::ReadNone, i32t, 40, &[mip, last]) // UMin
                };
                let d = self.s.op(c, "getDimensions", Attr::ReadOnly, dims, 72, &[h, mip]);
                let step = self.s.m.f32((1.0f32 / 512.0).to_bits());
                for (k, slot) in cs.iter_mut().enumerate().take(spatial) {
                    let n = self.s.m.extract(c, d, k as u32);
                    let n = self.s.m.cast(c, Cast::UiToFp, n, f32t);
                    let by = self.s.m.bin(c, Bin::SDiv, step, n);
                    *slot = self.s.m.bin(c, Bin::Add, *slot, by);
                }
            }
            let mut args = vec![h, sh];
            args.extend(&cs);
            let clamp = if has_cl {
                let x = addr_packed(self, coord_base, coords)?;
                to_float(self, x)
            } else {
                fu
            };
            // With a16 the bias is an f16 in the low half of its word (the word is whole, the
            // value is not).
            let read_bias = |l: &mut Self| -> Result<V, Why> {
                let bias = addr_u32(l, usize::from(offset_word))?;
                Ok(if *a16 {
                    let low = l.s.m.i32(0xFFFF);
                    let bias = l.s.m.bin(c, Bin::And, bias, low);
                    to_float(l, bias)
                } else {
                    l.as_float(bias)
                })
            };
            // The operation and its opcode, or none where the reads are made here (a gather at a
            // level).
            let call: Option<(&'static str, u32)> = match op {
                // A compute program: the console runs it in whole-quad mode and its sampler takes
                // the derivatives from the lanes of each quad (lanes 4k..4k+3, in the order top
                // left, top right, bottom left, bottom right). The host's compute programs have
                // no screen derivatives (the validator refuses `sample` there), so the sample is
                // made by gradients: across x lane 1's coordinates less lane 0's, across y lane
                // 2's less lane 0's, the same for the four lanes of the quad ([`Self::quad_lanes`]),
                // of the coordinates the host's sampler takes (a cube's direction, not the array
                // layer). A bias scales both gradients by 2^bias: the level they select is the
                // one the bias moves to, and their ratio (anisotropy) is kept.
                60 | 61 if self.s.threads.is_some() && self.s.mesh.is_none() => {
                    self.cross_lane(false)?;
                    let bias = if op == 61 { Some(read_bias(self)?) } else { None };
                    let mut lanes: [Vec<V>; 3] = Default::default();
                    for (j, &x) in raw.iter().enumerate() {
                        let r = *regs.get(coord_base + j).ok_or("an image address")?;
                        let v = inst.read(Reg::V(r)).ok_or("an image address")?;
                        let q = self.quad_lanes(v, x);
                        for (l, x) in lanes.iter_mut().zip(q) {
                            l.push(x);
                        }
                    }
                    let [c0, c1, c2] = lanes.map(|raw| make_coords(self, &raw));
                    let scale = bias.map(|b| self.unary(21, b)); // 2^bias (Exp is base 2)
                    let mut g = vec![fu; 6];
                    for k in 0..if kind == 5 { 3 } else { spatial } {
                        let mut dx = self.s.m.bin(c, Bin::Sub, c1[k], c0[k]);
                        let mut dy = self.s.m.bin(c, Bin::Sub, c2[k], c0[k]);
                        if let Some(s) = scale {
                            dx = self.s.m.bin(c, Bin::Mul, dx, s);
                            dy = self.s.m.bin(c, Bin::Mul, dy, s);
                        }
                        g[k] = dx;
                        g[3 + k] = dy;
                    }
                    args.extend(&os);
                    args.extend(g);
                    args.push(clamp);
                    Some(("sampleGrad.f32", 63))
                }
                // A vertex or mesh program has no derivatives.
                // shortcut: such a sample reads level 0 (a bias: that level).
                60 if !self.s.pixel => {
                    args.extend(&os);
                    args.push(self.s.m.f32(0));
                    Some(("sampleLevel.f32", 62))
                }
                60 => {
                    args.extend(&os);
                    args.push(clamp);
                    Some(("sample.f32", 60))
                }
                61 => {
                    let bias = read_bias(self)?;
                    args.extend(&os);
                    if self.s.pixel {
                        args.extend([bias, clamp]);
                        Some(("sampleBias.f32", 61))
                    } else {
                        // As above: the bias is the level.
                        args.push(bias);
                        Some(("sampleLevel.f32", 62))
                    }
                }
                63 if kind == 5 => {
                    // A cube with explicit gradients: the host wants them
                    // as changes of the direction, the console gives the
                    // changes of the face coordinates (the face is one
                    // unit wide). The level they select is taken from the
                    // longer of the two, in texels, and sampled directly.
                    // shortcut: no anisotropic filtering for these samples
                    // (the longer axis alone decides the level).
                    let mut len = [fu; 2];
                    for (axis, slot) in len.iter_mut().enumerate() {
                        let mut sum = self.s.m.f32(0);
                        for k in 0..2 {
                            let x = addr_packed(self, first + axis * deriv_regs, k)?;
                            let x = to_float(self, x);
                            let sq = self.s.m.bin(c, Bin::Mul, x, x);
                            sum = self.s.m.bin(c, Bin::Add, sum, sq);
                        }
                        *slot = self.unary(24, sum); // square root
                    }
                    let longer = self.binary(35, len[0], len[1]); // maximum
                    let i32t = self.s.t.i32;
                    let dims = self.s.m.named_struct("dx.types.Dimensions", vec![i32t; 4]);
                    let z = self.s.m.i32(0);
                    let d = self
                        .s
                        .op(c, "getDimensions", Attr::ReadOnly, dims, 72, &[h, z]);
                    let width = self.s.m.extract(c, d, 0);
                    let width = self.s.m.cast(c, Cast::UiToFp, width, self.s.t.f32);
                    let texels = self.s.m.bin(c, Bin::Mul, longer, width);
                    // DXIL unary opcode 23 (`Log`) is base-2 log (`log2`); a
                    // length of 0 gives minus infinity, which the sampler
                    // clamps to level 0.
                    let lod = self.unary(23, texels);
                    // SampleLevel takes no clamp, so the instruction's least
                    // level (`_cl`), which the other samples hand to the
                    // host's sampler, is applied to the level here.
                    let lod = if has_cl {
                        self.binary(35, lod, clamp) // maximum
                    } else {
                        lod
                    };
                    args.extend(&os);
                    args.push(lod);
                    Some(("sampleLevel.f32", 62))
                }
                63 => {
                    let mut g = vec![fu; 6];
                    for k in 0..spatial {
                        let x = addr_packed(self, first, k)?;
                        g[k] = to_float(self, x);
                        let y = addr_packed(self, first + deriv_regs, k)?;
                        g[3 + k] = to_float(self, y);
                    }
                    args.extend(&os);
                    args.extend(g);
                    args.push(clamp);
                    Some(("sampleGrad.f32", 63))
                }
                64 | 65 => {
                    let reference = addr_u32(self, first - 1)?;
                    let reference = self.as_float(reference);
                    args.extend(&os);
                    args.push(reference);
                    let name = if op == 64 {
                        args.push(clamp);
                        "sampleCmp.f32"
                    } else {
                        "sampleCmpLevelZero.f32"
                    };
                    Some((name, op))
                }
                62 => {
                    let lod = if name == "image_sample_l" {
                        let x = addr_packed(self, coord_base, coords)?;
                        to_float(self, x)
                    } else {
                        self.s.m.f32(0)
                    };
                    args.extend(&os);
                    args.push(lod);
                    Some(("sampleLevel.f32", 62))
                }
                _ => {
                    if name == "image_gather4" {
                        return Err("a gather with implicit level");
                    }
                    if dmask.count_ones() != 1 {
                        return Err("a gather of several channels");
                    }
                    if matches!(name, "image_gather4_l" | "image_gather4_l_o")
                        && coords == 2
                        && spatial == 2
                    {
                        // The host's gather has no level: it read level 0
                        // where the title names one (the depth pyramid its
                        // occlusion tests read: most of the world was
                        // culled against the wrong depths). The four texels
                        // are read at the level instead, in the gather's
                        // order: (u0,v1) (u1,v1) (u1,v0) (u0,v0).
                        // With an offset too (`image_gather4_l_o`): the
                        // offset is in texels of that level.
                        // The title's meshlet culling takes a 4x4 block of
                        // the pyramid as one gather and three offset ones
                        // ((2,0), (0,2), (2,2)); the three read level 0,
                        // two texels beside the first one's place, so a
                        // meshlet three or four texels wide was tested
                        // against a quarter of what it covers.
                        // shortcut: the level is rounded to a whole one and
                        // coordinates past the edge are clamped, whatever
                        // the sampler says.
                        let lod = addr_packed(self, coord_base, coords)?;
                        let lod = to_float(self, lod);
                        let (i32t, f32t) = (self.s.t.i32, self.s.t.f32);
                        let zero = self.s.m.f32(0);
                        let lod = self.binary(35, lod, zero); // maximum
                        let lod = self.unary(26, lod); // round to nearest
                        let mip = self.s.m.cast(c, Cast::FpToUi, lod, i32t);
                        let dims = self.s.m.named_struct("dx.types.Dimensions", vec![i32t; 4]);
                        let d = self
                            .s
                            .op(c, "getDimensions", Attr::ReadOnly, dims, 72, &[h, mip]);
                        let half = self.s.m.f32(0.5f32.to_bits());
                        let one = self.s.m.f32(1.0f32.to_bits());
                        let (mut lo, mut hi) = ([iu; 2], [iu; 2]);
                        for k in 0..2 {
                            let n = self.s.m.extract(c, d, k as u32);
                            let n = self.s.m.cast(c, Cast::UiToFp, n, f32t);
                            let last = self.s.m.bin(c, Bin::Sub, n, one);
                            let t = self.s.m.bin(c, Bin::Mul, cs[k], n);
                            let t = self.s.m.bin(c, Bin::Sub, t, half);
                            let first = self.unary(27, t); // round down
                            // The offset word's field (0 without one).
                            let by = self.s.m.cast(c, Cast::SiToFp, os[k], f32t);
                            let first = self.s.m.bin(c, Bin::Add, first, by);
                            let next = self.s.m.bin(c, Bin::Add, first, one);
                            for (slot, x) in [(&mut lo[k], first), (&mut hi[k], next)] {
                                let x = self.binary(35, x, zero); // maximum
                                let x = self.binary(36, x, last); // minimum
                                *slot = self.s.m.cast(c, Cast::FpToSi, x, i32t);
                            }
                        }
                        let ch = dmask.trailing_zeros();
                        let mut g = [fu; 4];
                        let texels = [(lo[0], hi[1]), (hi[0], hi[1]), (hi[0], lo[1]), (lo[0], lo[1])];
                        for (slot, (x, y)) in g.iter_mut().zip(texels) {
                            let r = self.s.op(
                                c,
                                "textureLoad.f32",
                                Attr::ReadOnly,
                                self.s.t.res_ret,
                                66,
                                &[h, mip, x, y, iu, iu, iu, iu],
                            );
                            *slot = self.s.m.extract(c, r, ch);
                        }
                        gathered = Some(g);
                        None
                    } else {
                        args.extend(&os[..2]);
                        args.push(self.s.m.i32(dmask.trailing_zeros()));
                        Some(("textureGather.f32", 73))
                    }
                }
            };
            match call {
                Some((op_name, opcode)) => {
                    let mut rs = Vec::new();
                    for &sh in &shs {
                        args[1] = sh;
                        rs.push(self.s.op(c, op_name, Attr::ReadOnly, self.s.t.res_ret, opcode, &args));
                    }
                    rs
                }
                None => Vec::new(),
            }
        } else {
            let mut cs = vec![iu; 3];
            for (k, slot) in cs.iter_mut().enumerate().take(coords) {
                *slot = addr_val(self, k)?;
            }
            let mip = if name == "image_load_mip" {
                addr_val(self, coords)?
            } else if uav {
                // Our declarations have four channels.
                self.s.flags |= flags::TYPED_UAV_LOADS;
                iu
            } else {
                self.s.m.i32(0)
            };
            let mut args = vec![h, mip];
            args.extend(&cs);
            args.extend([iu, iu, iu]);
            if int_load {
                let i32t = self.s.t.i32;
                let ret = self.s.m.named_struct("dx.types.ResRet.i32", vec![i32t; 5]);
                vec![self.s.op(c, "textureLoad.i32", Attr::ReadOnly, ret, 66, &args)]
            } else {
                vec![self.s.op(
                    c,
                    "textureLoad.f32",
                    Attr::ReadOnly,
                    self.s.t.res_ret,
                    66,
                    &args,
                )]
            }
        };
        let Operand::Vector { reg, .. } = *data else {
            return Err("an image result");
        };
        let channels: Vec<u32> = if op == 73 {
            vec![0, 1, 2, 3]
        } else {
            (0..4).filter(|ch| dmask >> ch & 1 != 0).collect()
        };
        let mut xs = Vec::new();
        for ch in channels {
            let x = match gathered {
                Some(g) => g[ch as usize],
                None => {
                    // The channel of the last result, or of the result the number picks.
                    let (&last, rest) = rs.split_last().ok_or("an image access without a result")?;
                    let mut x = self.s.m.extract(c, last, ch);
                    if let Some(edge) = chosen {
                        for (k, &r) in rest.iter().enumerate().rev() {
                            let y = self.s.m.extract(c, r, ch);
                            let k = self.s.m.i32(k as u32);
                            let is = self.s.m.cmp(c, pred::EQ, edge, k);
                            x = self.s.m.select(c, is, y, x);
                        }
                    }
                    x
                }
            };
            xs.push(if *d16 {
                // shortcut: d16 results are taken as floats, rounded to nearest even by
                // the memory unit (not by MODE, untested); integer formats would keep 16 bits.
                self.f16_bits(x, false)
            } else if int_load {
                x
            } else {
                self.as_int(x)
            });
        }
        if *d16 {
            // Two channels per VGPR, low half first (an odd last high half 0).
            let k16 = self.s.m.i32(16);
            xs = xs
                .chunks(2)
                .map(|p| match *p {
                    [lo, hi] => {
                        let hi = self.s.m.bin(c, Bin::Shl, hi, k16);
                        self.s.m.bin(c, Bin::Or, lo, hi)
                    }
                    _ => p[0],
                })
                .collect();
        }
        for (k, x) in xs.into_iter().enumerate() {
            self.write(inst, Reg::V(reg + k as u8), x, guard);
        }
        Ok(())
    }

    /// Whether `inst` is an `image_load`/`image_load_mip` (non-d16) whose
    /// loaded channels are consumed exclusively as integer values.
    ///
    /// Declaring integer textures (`R32_UINT`, `R16_UINT`, `R8_UINT`, ...) with
    /// `ElementType::F32` (`0x409`) and `textureLoad.f32` compiles under Vulkan
    /// (`vkd3d-proton`) to `OpTypeImage %float` + `OpImageFetch %v4float` against
    /// a `VK_FORMAT_*_UINT` view (`VUID-vkCmdDraw-None-08611`), corrupting
    /// integer texel reads such as local-light shadow masks and tiled light
    /// grids. When every use of the loaded value(s) is integer-only (after
    /// following type-neutral moves/selects/bitwise ops), lower the load with
    /// `ElementType::U32` (`0x405`) and `textureLoad.i32` instead.
    fn image_load_read_as_int(&self, inst: &Inst) -> bool {
        let Fields::Image {
            data: Operand::Vector { reg, .. },
            dmask,
            d16,
            ..
        } = &inst.fields
        else {
            return false;
        };
        if *d16 || !matches!(inst.name(), "image_load" | "image_load_mip") {
            return false;
        }
        let count = dmask.count_ones() as u8;
        if count == 0 {
            return false;
        }
        let p = self.x.p;
        let r = &self.readers;
        let mut seen = HashSet::new();
        let mut work = Vec::new();
        for k in 0..count {
            if let Some(v) = inst.write(Reg::V(reg + k))
                && seen.insert(v)
            {
                work.push(v);
            }
        }
        if work.is_empty() {
            return false;
        }
        let mut saw_int = false;
        while let Some(val) = work.pop() {
            for &phi in r.phis.get(&val).into_iter().flatten() {
                if seen.insert(phi) {
                    work.push(phi);
                }
            }
            for &(b, i) in r.insts.get(&val).into_iter().flatten() {
                let u = &p.blocks[b].insts[i];
                let operands = crate::ir::operand_reads(p, u);
                let regs: Vec<Reg> = u
                    .reads
                    .iter()
                    .filter(|rd| rd.1 == val && operands.contains(&rd.0))
                    .map(|rd| rd.0)
                    .collect();
                if regs.is_empty() {
                    continue;
                }
                if is_type_neutral_passthrough(u, &regs) {
                    for &(wr, w) in &u.writes {
                        if matches!(wr, Reg::V(_) | Reg::S(_)) && seen.insert(w) {
                            work.push(w);
                        }
                    }
                    continue;
                }
                if is_int_only_consumer(u, &regs) {
                    saw_int = true;
                    continue;
                }
                return false;
            }
        }
        saw_int
    }

    /// The direction a cube sample's face coordinates stand for: the
    /// console takes s and t in [1, 2] (`v_cubesc`/`v_cubetc` over
    /// `|v_cubema|`, plus 1.5) and the face id (`v_cubeid`), which the
    /// host's cube sampling turns back into the same texel.
    // shortcut: the view is taken as a cube, not a cube array (whose face
    // operand adds 8 × the slice).
    fn cube_direction(&mut self, s: V, t: V, face: V) -> [V; 3] {
        let c = self.cur;
        let k = |l: &mut Self, v: f32| l.s.m.f32(v.to_bits());
        let (two, three) = (k(self, 2.0), k(self, 3.0));
        let u = self.s.m.bin(c, Bin::Mul, s, two);
        let u = self.s.m.bin(c, Bin::Sub, u, three);
        let v = self.s.m.bin(c, Bin::Mul, t, two);
        let v = self.s.m.bin(c, Bin::Sub, v, three);
        let z = self.s.m.f32(0x8000_0000);
        let (nu, nv) = (
            self.s.m.bin(c, Bin::Sub, z, u),
            self.s.m.bin(c, Bin::Sub, z, v),
        );
        let (one, mone) = (k(self, 1.0), k(self, -1.0));
        let f = self.s.m.cast(c, Cast::FpToUi, face, self.s.t.i32);
        // Per face +x, -x, +y, -y, +z, -z.
        let table = [
            [one, mone, u, u, u, nu],
            [nv, nv, one, mone, nv, nv],
            [nu, u, v, nv, one, mone],
        ];
        table.map(|row| {
            let mut r = row[0];
            for (n, &x) in row.iter().enumerate().skip(1) {
                let kn = self.s.m.i32(n as u32);
                let is = self.s.m.cmp(c, pred::EQ, f, kn);
                r = self.s.m.select(c, is, x, r);
            }
            r
        })
    }

    /// A buffer atomic `op` (an `atomicBinOp` operation, or `u32::MAX` for
    /// compare-exchange, whose `vals` are new then compare) through `h` at
    /// `coords`, in the current block: the value the memory held.
    fn buffer_atomic(&mut self, op: u32, h: V, coords: [V; 3], vals: &[V]) -> V {
        let i32t = self.s.t.i32;
        if op == u32::MAX {
            let mut args = vec![h];
            args.extend(coords);
            args.extend([vals[1], vals[0]]);
            self.s.op(self.cur, "atomicCompareExchange.i32", Attr::NoUnwind, i32t, 79, &args)
        } else {
            let mut args = vec![h, self.s.m.i32(op)];
            args.extend(coords);
            args.push(vals[0]);
            self.s.op(self.cur, "atomicBinOp.i32", Attr::NoUnwind, i32t, 78, &args)
        }
    }

    fn buffer(&mut self, inst: &Inst, b: usize, i: usize) -> Result<(), Why> {
        let Fields::Buffer {
            data,
            addr,
            soffset,
            offset,
            offen,
            idxen,
            format,
            lds,
            tfe,
            ..
        } = &inst.fields
        else {
            unreachable!()
        };
        let name = inst.name();
        if name == "buffer_gl0_inv" || name == "buffer_gl1_inv" {
            // The host has no console buffer cache to invalidate.
            return Ok(());
        }
        if *lds || *tfe {
            return Err("a buffer access to LDS or with tfe");
        }
        if format.is_some() && !name.starts_with("tbuffer_load_format_") {
            return Err(name);
        }
        let site = (b, i);
        let guard = self.guard(b, i)?;
        let c = self.cur;
        let store = name.starts_with("buffer_store_");
        // DXIL atomic operations: add, and, or, xor, signed and unsigned
        // min and max, exchange; compare-exchange apart.
        let atomic = match name.strip_prefix("buffer_atomic_") {
            None => None,
            Some("add") => Some(0),
            Some("and") => Some(1),
            Some("or") => Some(2),
            Some("xor") => Some(3),
            Some("smin") => Some(4),
            Some("smax") => Some(5),
            Some("umin") => Some(6),
            Some("umax") => Some(7),
            Some("swap") => Some(8),
            Some("cmpswap") => Some(u32::MAX),
            Some(_) => return Err(name),
        };
        // Byte and 16-bit accesses: bits, and whether a load sign-extends.
        let narrow = match name {
            "buffer_load_ubyte" | "buffer_store_byte" => Some((8, false)),
            "buffer_load_sbyte" => Some((8, true)),
            "buffer_load_ushort" | "buffer_store_short" => Some((16, false)),
            "buffer_load_sshort" => Some((16, true)),
            _ => None,
        };
        // d16: two 16-bit channels per VGPR, low half first.
        let d16 = name.starts_with("buffer_") && name.contains("_format_d16_");
        let plain = name.replace("_format_d16_", "_format_");
        let (typed, count) = match plain
            .strip_prefix("buffer_load_")
            .or(plain.strip_prefix("buffer_store_"))
            .or(plain.strip_prefix("tbuffer_load_"))
        {
            _ if atomic.is_some() || narrow.is_some() => (false, 1),
            Some("dword") => (false, 1),
            Some("dwordx2") => (false, 2),
            Some("dwordx3") => (false, 3),
            Some("dwordx4") => (false, 4),
            Some("format_x") => (true, 1),
            Some("format_xy") => (true, 2),
            Some("format_xyz") => (true, 3),
            Some("format_xyzw") => (true, 4),
            _ => return Err(name),
        };
        let Operand::Vector { reg: areg, .. } = *addr else {
            return Err("a buffer address");
        };
        let vaddr = |l: &mut Self, k: u8| -> Result<V, Why> {
            let v = inst.read(Reg::V(areg + k)).ok_or("a buffer address")?;
            l.i32_of(v)
        };
        let index = if *idxen { Some(vaddr(self, 0)?) } else { None };
        let mut off = self.s.m.i32(u32::from(*offset));
        if *offen {
            let o = vaddr(self, u8::from(*idxen))?;
            off = self.s.m.bin(c, Bin::Add, off, o);
        }
        if !matches!(
            soffset,
            Operand::Scalar { code: NULL, .. } | Operand::Const(128)
        ) {
            let so = self.operand(inst, soffset)?;
            off = self.s.m.bin(c, Bin::Add, off, so);
        }
        let src = self
            .descriptors
            .get(&(site, false))
            .copied()
            .ok_or("an untracked buffer")?;
        let used = self.used_kind(src);
        let scalar_uint = typed && !d16 && used.is_some_and(|u| {
            u.kind == ResourceType::Uav
                && super::by_hash::current_lowering().uint_buffer == Some((u.user_data, u.table_offset_dwords))
                && self.table_place(src).is_some_and(|(_, dword)| dword == u.table_offset_dwords)
        });
        // Sixteen bits a channel through a view loaded from a fixed place of
        // a table, where every access through that place moves halves: the
        // bits go as they are, as unsigned integers through an unsigned
        // handle, and the host is told the place, where it shows a 16-bit
        // float or signed view as its unsigned twin
        // ([`super::HostShader::half_views`]).
        let half = if typed { self.half_place(src, inst) } else { None };
        let halves = half.is_some();
        let (base, extra, root_bias) = self.built_offset(src)?;
        if base != 0 {
            let b = self.s.m.i32(base);
            off = self.s.m.bin(c, Bin::Add, off, b);
        }
        if let Some(x) = extra {
            off = self.s.m.bin(c, Bin::Add, off, x);
        }
        // A buffer the program picks from the view heap by an index it
        // computes: no used-resource entry gives its stride, the host's
        // table by heap slot does; the access becomes a raw one at the
        // element's byte. (Also tells the host this shader reads such
        // buffers.)
        let mut index = index;
        let heap_stride = self.slot_stride(src)?;
        if let Some(stride) = heap_stride
            && let Some(element) = index
            && !typed
            && used.is_none()
        {
            let at = self.s.m.bin(c, Bin::Mul, element, stride);
            off = self.s.m.bin(c, Bin::Add, at, off);
            index = None;
        }
        // A structured buffer by its used-resource entry's stride: raw
        // bytes too. The host makes its buffer views raw (a raw read
        // through a structured view gives zeros on NVIDIA), and one kind
        // of view can then serve every shader that reads the buffer.
        if let (Some(element), Some(u)) = (index, used)
            && !typed
            && u.kind != ResourceType::Cbv
            && u.stride >= 4
            && u.stride.is_multiple_of(4)
        {
            let k = self.s.m.i32(u.stride);
            let at = self.s.m.bin(c, Bin::Mul, element, k);
            off = self.s.m.bin(c, Bin::Add, at, off);
            index = None;
        }
        if used.is_some_and(|u| u.kind == ResourceType::Cbv) && !typed {
            // A constant buffer read per lane (a dynamically indexed array).
            // shortcut: the console's CBV descriptor is taken to have a 16-byte
            // stride, as the vector loads of whole rows suggest.
            let byte = match index {
                Some(i) => {
                    let sixteen = self.s.m.i32(16);
                    let rows = self.s.m.bin(c, Bin::Mul, i, sixteen);
                    self.s.m.bin(c, Bin::Add, rows, off)
                }
                None => off,
            };
            let Some(Operand::Vector { reg, .. }) = *data else {
                return Err("a buffer result");
            };
            // A table's constant view: its bytes where they lie
            // ([`Self::table_constants`]).
            let placed = self.table_constants(src)?;
            if placed.is_some() {
                self.note_constants(src, None);
            }
            match placed {
                Some((h, at)) => {
                    for (k, x) in self
                        .constants_dwords(h, at, byte, count)
                        .into_iter()
                        .enumerate()
                    {
                        self.write(inst, Reg::V(reg + k as u8), x, guard);
                    }
                }
                None => {
                    let h = self.handle(site, src, false, (13, 0x1_0000))?;
                    for k in 0..count {
                        let four = self.s.m.i32(4 * k);
                        let a = self.s.m.bin(c, Bin::Add, byte, four);
                        let x = self.cbuffer_dword(h, a);
                        self.write(inst, Reg::V(reg + k as u8), x, guard);
                    }
                }
            }
            return Ok(());
        }
        let uav = store || atomic.is_some() || used.is_some_and(|u| u.kind == ResourceType::Uav);
        let u = if uav { 0x1000 } else { 0 };
        let iu = self.s.m.undef(self.s.t.i32);
        // A raw buffer (stride 1) by index: the index is the byte.
        if !typed
            && let Some(element) = index
            && used.is_some_and(|u| u.stride == 1)
        {
            off = self.s.m.bin(c, Bin::Add, element, off);
            index = None;
        }
        // Every access through a raw handle (all but typed ones through a
        // format view) reads and writes at its byte plus the bytes the
        // host's raw view begins before the console's view
        // (`shader.rs` `SLOT_SHIFTS`). One kind of view, raw, then serves
        // every access to an untyped buffer. (An access still by index has
        // no stride the code or the host knows, and stops below.)
        let mut raw_in_bounds = false;
        if (!typed || format.is_some()) && index.is_none() {
            if let Some((shift, shift_max)) = self.view_shift_bounded(src, !uav)? {
                let off_max = self.s.m.known_u32_max(off, 12);
                raw_in_bounds = off_max <= 0x7fff_ffc0u32.saturating_sub(shift_max);
                off = self.shifted_bounded(off, shift, shift_max);
            } else if let Some(bias) = root_bias {
                let off_max = self.s.m.known_u32_max(off, 12);
                raw_in_bounds = off_max <= 0x7fff_ffb0;
                off = self.s.m.bin(c, Bin::Add, off, bias);
            } else {
                raw_in_bounds = self.s.m.known_u32_max(off, 12) <= 0x7fff_ffc0;
            }
        } else if let Some(bias) = root_bias {
            off = self.s.m.bin(c, Bin::Add, off, bias);
        }
        let c = self.cur;
        if let Some((bits, signed)) = narrow {
            // Below a dword: raw buffers are read and written in dwords on
            // 4 bytes, so the dword that holds the value is read and
            // shifted, or changed with two atomic operations that touch
            // only the value's own bits (other lanes may write the rest of
            // the dword at the same time). A 16-bit value at a dword's
            // last byte continues in the next dword.
            let byte = match index {
                None => off,
                Some(_) => return Err("a byte or 16-bit buffer access by index"),
            };
            let h = self.handle(site, src, false, (11 | u, 0))?;
            let k3 = self.s.m.i32(3);
            let within = self.s.m.bin(c, Bin::And, byte, k3);
            let aligned = self.s.m.bin(c, Bin::Sub, byte, within);
            let shift = self.s.m.bin(c, Bin::Shl, within, k3);
            let four = self.s.m.i32(4);
            let next = self.s.m.bin(c, Bin::Add, aligned, four);
            let ones = self.s.m.i32(if bits == 8 { 0xff } else { 0xffff });
            let zero = self.s.m.i32(0);
            let k8 = self.s.m.i32(8);
            let straddles = self.s.m.cmp(c, pred::EQ, within, k3);
            if !store {
                let dword = |l: &mut Self, at: V, proven: bool| {
                    let r = l.s.raw_buffer_load_i32(c, h, at, 1, 4, proven);
                    l.s.m.extract(c, r, 0)
                };
                let low = dword(self, aligned, raw_in_bounds);
                let mut x = self.s.m.bin(c, Bin::LShr, low, shift);
                if bits == 16 {
                    let high = dword(self, next, false);
                    let high = self.s.m.bin(c, Bin::Shl, high, k8);
                    let high = self.s.m.select(c, straddles, high, zero);
                    x = self.s.m.bin(c, Bin::Or, x, high);
                }
                x = self.s.m.bin(c, Bin::And, x, ones);
                if signed {
                    let up = self.s.m.i32(32 - bits);
                    x = self.s.m.bin(c, Bin::Shl, x, up);
                    x = self.s.m.bin(c, Bin::AShr, x, up);
                }
                let Some(Operand::Vector { reg, .. }) = *data else {
                    return Err("a buffer result");
                };
                self.write(inst, Reg::V(reg), x, guard);
                return Ok(());
            }
            let d = data.as_ref().ok_or("buffer store data")?;
            let v = self.vgprs(inst, d, 1)?[0];
            let v = self.s.m.bin(c, Bin::And, v, ones);
            let all = self.s.m.i32(u32::MAX);
            let clear = self.s.m.bin(c, Bin::Shl, ones, shift);
            let keep = self.s.m.bin(c, Bin::Xor, clear, all);
            let set = self.s.m.bin(c, Bin::Shl, v, shift);
            let keep_next = self.s.m.i32(0xffff_ff00);
            let set_next = self.s.m.bin(c, Bin::LShr, v, k8);
            let (and, or) = (self.s.m.i32(1), self.s.m.i32(2));
            let i32t = self.s.t.i32;
            let at = self.begin_guarded(guard);
            for (op, x) in [(and, keep), (or, set)] {
                let args = [h, op, aligned, iu, iu, x];
                self.s
                    .op(self.cur, "atomicBinOp.i32", Attr::NoUnwind, i32t, 78, &args);
            }
            if bits == 16 {
                let second = self.begin_guarded(Some(straddles));
                for (op, x) in [(and, keep_next), (or, set_next)] {
                    let args = [h, op, next, iu, iu, x];
                    self.s
                        .op(self.cur, "atomicBinOp.i32", Attr::NoUnwind, i32t, 78, &args);
                }
                self.end_guarded(second, &[]);
            }
            self.end_guarded(at, &[]);
            return Ok(());
        }
        if let Some(op) = atomic {
            let d = data.as_ref().ok_or("buffer atomic data")?;
            let vals = self.vgprs(inst, d, if op == u32::MAX { 2 } else { 1 })?;
            let (h, coords) = match index {
                Some(_) => return Err("a structured buffer of unknown stride"),
                None => (self.handle(site, src, false, (11 | u, 0))?, [off, iu, iu]),
            };
            let Operand::Vector { reg, .. } = *d else {
                return Err("buffer atomic data");
            };
            let returns = matches!(inst.fields, Fields::Buffer { cache, .. } if cache.glc);
            let old = match inst.read(Reg::V(reg)) {
                Some(v) if returns => self.i32_of(v)?,
                _ => self.s.m.i32(0),
            };
            // A view the program picks from the heap that the host made
            // typed: the title's view of a 32-bit integer format (the
            // host's table of strides marks it, [`Self::integer_view`],
            // with a stride of 4), as `RWBuffer<uint>` atomics reach it.
            // The console's atomics ignore the view's format; the host's
            // raw access through a typed view is not defined (GPU-based
            // validation: "UAV Dimension Expected: RawBuffer, UAV Dimension
            // In Descriptor: TypedBuffer"). Through such a view the atomic
            // is a typed one at the element, the byte over 4; through any
            // other it stays raw.
            let typed_view = match (heap_stride, self.integer_view(src)?) {
                (Some(stride), Some((int, signed))) => {
                    let four = self.s.m.i32(4);
                    let by_four = self.s.m.cmp(c, pred::EQ, stride, four);
                    let typed = self.s.m.bin(c, Bin::And, int, by_four);
                    let two = self.s.m.i32(2);
                    Some((typed, signed, self.s.m.bin(c, Bin::LShr, off, two)))
                }
                _ => None,
            };
            let at = self.begin_guarded(guard);
            let r = match typed_view {
                None => self.buffer_atomic(op, h, coords, &vals),
                Some((typed, signed, element)) => {
                    let [on_typed, on_uint, on_sint, on_raw, join] = [(); 5].map(|()| self.s.m.new_block());
                    self.s.m.terminate(self.cur, Term::CondBr(typed, on_typed, on_raw));
                    self.s.m.terminate(on_typed, Term::CondBr(signed, on_sint, on_uint));
                    // One 32-bit integer a element, of the view's sign: a
                    // handle of the other is a mismatch of its own ("Component
                    // Type Expected: UINT, Component Type In Descriptor: SINT").
                    let mut ends = Vec::new();
                    for (block, component) in [(on_uint, 0x105), (on_sint, 0x104)] {
                        self.cur = block;
                        let th = self.handle(site, src, false, (10 | 0x1000, component))?;
                        let r = self.buffer_atomic(op, th, [element, iu, iu], &vals);
                        ends.push((r, self.cur));
                        self.s.m.terminate(self.cur, Term::Br(join));
                    }
                    self.cur = on_raw;
                    let r = self.buffer_atomic(op, h, coords, &vals);
                    ends.push((r, self.cur));
                    self.s.m.terminate(self.cur, Term::Br(join));
                    self.cur = join;
                    let i32t = self.s.t.i32;
                    let phi = self.s.m.phi(join, i32t);
                    self.s.m.set_phi(phi, ends);
                    phi
                }
            };
            let r = self.end_guarded(at, &[(r, old)])[0];
            if returns {
                self.write(inst, Reg::V(reg), r, None);
            }
            return Ok(());
        }
        if store {
            let regs = if d16 { count.div_ceil(2) } else { count };
            let mut vals =
                self.vgprs(inst, data.as_ref().ok_or("buffer store data")?, regs as u8)?;
            if d16 {
                // Moving halves (`halves`), each 16 bits as they are.
                // Otherwise d16 data is taken as f16, widened for the 32-bit
                // float store; through a view of an integer format the
                // program picks from the heap, as the host's table of
                // strides marks it ([`Self::integer_view`]), it is a 16-bit
                // integer, zero- or sign-extended (VIctory 4243a96a, by
                // cool_fox 9a6c829d6: the face network keeps its tensors in
                // UINT views). The handle stays a float one, whose bits the
                // drivers pass.
                // shortcut: a view a table holds at a place not every access
                // through which moves halves, or that the program picks from
                // a table at run time, is still taken as one of floats.
                let integer = if typed && !halves { self.integer_view(src)? } else { None };
                let mut wide = Vec::new();
                for k in 0..count {
                    let mut x = vals[(k / 2) as usize];
                    if k % 2 == 1 {
                        let k16 = self.s.m.i32(16);
                        x = self.s.m.bin(c, Bin::LShr, x, k16);
                    }
                    if halves {
                        let low = self.s.m.i32(0xffff);
                        wide.push(self.s.m.bin(c, Bin::And, x, low));
                        continue;
                    }
                    let f32t = self.s.t.f32;
                    let f = self
                        .s
                        .op(c, "legacyF16ToF32", Attr::ReadNone, f32t, 131, &[x]);
                    let mut w = self.as_int(f);
                    if let Some((int, signed)) = integer {
                        let (k16, low) = (self.s.m.i32(16), self.s.m.i32(0xFFFF));
                        let zero_ext = self.s.m.bin(c, Bin::And, x, low);
                        let up = self.s.m.bin(c, Bin::Shl, x, k16);
                        let sign_ext = self.s.m.bin(c, Bin::AShr, up, k16);
                        let n = self.s.m.select(c, signed, sign_ext, zero_ext);
                        w = self.s.m.select(c, int, n, w);
                    }
                    wide.push(w);
                }
                vals = wide;
            }
            let mut args = Vec::new();
            let (op, name) = if typed {
                // shortcut: typed stores are taken to write all four channels
                // of a float format.
                if count != 4 || *offen || *offset != 0 {
                    return Err("a typed buffer store of some channels or at an offset");
                }
                if scalar_uint {
                    // DXIL requires a full typed-store mask even for a scalar UAV.
                    args.push(self.handle(site, src, false, (10 | u, 0x105))?);
                    args.extend([index.unwrap_or(self.s.m.i32(0)), iu]);
                    args.extend(vals);
                    (69, "bufferStore.i32")
                } else if let Some(place) = half {
                    // Four unsigned integers.
                    self.half_views.insert(place);
                    self.half_accesses += 1;
                    args.push(self.handle(site, src, false, (10 | u, 0x405))?);
                    args.extend([index.unwrap_or(self.s.m.i32(0)), iu]);
                    args.extend(vals);
                    (69, "bufferStore.i32")
                } else {
                    args.push(self.handle(site, src, false, (10 | u, 0x409))?);
                    args.extend([index.unwrap_or(self.s.m.i32(0)), iu]);
                    for x in vals {
                        args.push(self.as_float(x));
                    }
                    (69, "bufferStore.f32")
                }
            } else {
                match index {
                    Some(_) => return Err("a structured buffer of unknown stride"),
                    None => {
                        args.push(self.handle(site, src, false, (11 | u, 0))?);
                        args.extend([off, iu]);
                    }
                }
                args.extend(&vals);
                args.resize(3 + 4, iu);
                (140, "rawBufferStore.i32")
            };
            args.push(self.s.m.i8(if typed { 0xF } else { (1u8 << count) - 1 }));
            if !typed {
                args.push(self.s.m.i32(4));
            }
            let at = self.begin_guarded(guard);
            let void = self.s.t.void;
            self.s.op(self.cur, name, Attr::NoUnwind, void, op, &args);
            self.end_guarded(at, &[]);
            return Ok(());
        }
        if let Some(f) = *format {
            if index.is_some() {
                return Err("a typed-format load by index");
            }
            let h = self.handle(site, src, false, (11 | u, 0))?;
            let Some(Operand::Vector { reg, .. }) = *data else {
                return Err("a buffer result");
            };
            for (k, x) in self
                .format_load(h, off, f, count, raw_in_bounds)?
                .into_iter()
                .enumerate()
            {
                self.write(inst, Reg::V(reg + k as u8), x, guard);
            }
            return Ok(());
        }
        let r = if typed {
            if *offen || matches!(off, V::Inst(_)) || *offset != 0 {
                return Err("a typed buffer load at an offset");
            }
            if uav {
                self.s.flags |= flags::TYPED_UAV_LOADS;
            }
            let index = index.unwrap_or(self.s.m.i32(0));
            if scalar_uint || halves {
                if let Some(place) = half {
                    self.half_views.insert(place);
                    self.half_accesses += 1;
                }
                let kind = if scalar_uint { 0x105 } else { 0x405 };
                let h = self.handle(site, src, false, (10 | u, kind))?;
                let ret = self.s.t.res_ret_i32;
                let r = self.s.op(c, "bufferLoad.i32", Attr::ReadOnly, ret, 68, &[h, index, iu]);
                if uav && self.s.coherent_views {
                    self.written_too(c, h, false);
                }
                r
            } else {
                let h = self.handle(site, src, false, (10 | u, 0x409))?;
                let r = self.s.op(
                    c,
                    "bufferLoad.f32",
                    Attr::ReadOnly,
                    self.s.t.res_ret,
                    68,
                    &[h, index, iu],
                );
                if uav && self.s.coherent_views {
                    self.written_too(c, h, true);
                }
                r
            }
        } else {
            let mask_bits = (1u8 << count) - 1;
            match index {
                Some(_) => return Err("a structured buffer of unknown stride"),
                None => {
                    let h = self.handle(site, src, false, (11 | u, 0))?;
                    if d16 {
                        let mask = self.s.m.i8(mask_bits);
                        let align = self.s.m.i32(4);
                        self.s.op(
                            c,
                            "rawBufferLoad.f32",
                            Attr::ReadOnly,
                            self.s.t.res_ret,
                            139,
                            &[h, off, iu, mask, align],
                        )
                    } else {
                        self.s
                            .raw_buffer_load_i32(c, h, off, mask_bits, 4, raw_in_bounds)
                    }
                }
            }
        };
        let Some(Operand::Vector { reg, .. }) = *data else {
            return Err("a buffer result");
        };
        if d16 {
            // Two f16 channels per VGPR (an odd last high half 0); moving
            // halves (`halves`), the 16 bits of each as they are, and so
            // the low 16 bits of each through an integer view the program
            // picks from the heap (see the stores above).
            let integer = if typed && !halves { self.integer_view(src)? } else { None };
            let k16 = self.s.m.i32(16);
            for k in 0..count.div_ceil(2) {
                let mut x = None;
                for ch in (2 * k..(2 * k + 2).min(count)).rev() {
                    let f = self.s.m.extract(c, r, ch);
                    let h = if halves {
                        let low = self.s.m.i32(0xffff);
                        self.s.m.bin(c, Bin::And, f, low)
                    } else {
                        // (rounded to nearest even by the memory unit, as image d16 data)
                        let h = self.f16_bits(f, false);
                        match integer {
                            Some((int, _)) => {
                                let bits = self.as_int(f);
                                let low = self.s.m.i32(0xffff);
                                let low = self.s.m.bin(c, Bin::And, bits, low);
                                self.s.m.select(c, int, low, h)
                            }
                            None => h,
                        }
                    };
                    x = Some(match x {
                        Some(hi) => {
                            let hi = self.s.m.bin(c, Bin::Shl, hi, k16);
                            self.s.m.bin(c, Bin::Or, h, hi)
                        }
                        None => h,
                    });
                }
                self.write(inst, Reg::V(reg + k as u8), x.expect("a channel"), guard);
            }
            return Ok(());
        }
        for k in 0..count {
            let x = self.s.m.extract(c, r, k);
            let x = if scalar_uint || halves || !typed {
                x
            } else {
                self.as_int(x)
            };
            self.write(inst, Reg::V(reg + k as u8), x, guard);
        }
        Ok(())
    }

    fn export(&mut self, b: usize, i: usize) -> Result<(), Why> {
        let e = *self
            .exports
            .get(&(b, i))
            .ok_or("an export I/O raising did not see")?;
        if e.compressed {
            return Err("a compressed export");
        }
        let guard = self.guard(b, i)?;
        let mesh = self.s.mesh.is_some();
        let c = self.cur;
        if let Some(g) = guard
            && !mesh
        {
            // Also a pixel's export before its last one under the EXEC of the last one: the
            // lanes outside that EXEC are discarded, which the last one does as well (killed
            // lanes that went on with their quad, [`crate::structure::live_quad_sources`],
            // get to them).
            let before_done = || {
                (i + 1..self.x.p.blocks[b].insts.len()).any(|k| {
                    self.exports.get(&(b, k)).is_some_and(|d| d.done)
                        && self.x.st.guards[b][k] == self.x.st.guards[b][i]
                })
            };
            if !(self.s.pixel && (e.done || before_done())) {
                return Err("a conditional export");
            }
            let t = self.s.m.bool(true);
            let kill = self.s.m.bin(c, Bin::Xor, g, t);
            self.s
                .op(c, "discard", Attr::NoUnwind, self.s.t.void, 82, &[kill]);
        }
        if mesh && e.target == Target::Primitive {
            return self.emit_indices(e, guard);
        }
        let param_row = |usage: Usage, row: u8| match usage {
            // The 2020 compiler leaves a mesh program's first entry zeroed
            // (usage "position"): its row is the one no other entry names.
            Usage::Other(0) if mesh => self.unnamed_row(),
            _ => Some(row),
        };
        // (output element, channel) per exported channel; per-primitive
        // outputs are elements of `prims`.
        let mut stores = Vec::new();
        let primitive = matches!(e.target, Target::PrimitiveParam { .. });
        let outputs = if primitive {
            &self.s.prims
        } else {
            &self.s.outputs
        };
        let by_kind = |kind: u8| outputs.iter().position(|o| o.kind == kind);
        // 16-bit vertex outputs: the halves each dword carries, as (output
        // element, channel, high half) per channel.
        let halves = match e.target {
            Target::Param { usage, row } => {
                param_row(usage, row).and_then(|r| self.half_outputs.get(&r).map(|&h| (r, h)))
            }
            _ => None,
        };
        if let Some((row, (pack2, _))) = halves {
            let packs: Vec<(u8, Option<u8>)> = self
                .half_outputs
                .iter()
                .filter(|(_, h)| h.0)
                .map(|(&r, h)| (r, h.1))
                .collect();
            for ch in 0..4u8 {
                let Some(value) = e.values[usize::from(ch)] else {
                    continue;
                };
                for high in [false, true] {
                    let h = 2 * ch + u8::from(high);
                    let src = if pack2 {
                        packed_half(outputs, &packs, row, h)
                    } else {
                        (!high).then_some((row, ch))
                    };
                    let found = src.and_then(|(r, c)| {
                        outputs.iter().position(|o| {
                            o.row == Some(u32::from(r)) && c >= o.col && c < o.col + o.cols
                        })
                    });
                    if let Some(id) = found {
                        let col = src.expect("found").1 - outputs[id].col;
                        stores.push((id, col, value, Some(high)));
                    }
                }
            }
        }
        for ch in 0..4u8 {
            let Some(value) = e.values[usize::from(ch)] else {
                continue;
            };
            if halves.is_some() {
                break;
            }
            let found = match e.target {
                Target::Color(n) => self.color_outputs.get(usize::from(n))
                    .and_then(|&id| id.map(|id| (id, ch))),
                Target::Position(0) => by_kind(3).map(|id| (id, ch)),
                Target::Depth => match ch {
                    0 => by_kind(17)
                        .or(by_kind(18))
                        .or(by_kind(19))
                        .map(|id| (id, 0)),
                    1 => by_kind(20).map(|id| (id, 0)),
                    2 => by_kind(14).map(|id| (id, 0)),
                    _ => None,
                },
                Target::Param { usage, row } | Target::PrimitiveParam { usage, row } => {
                    let row = param_row(usage, row);
                    outputs
                        .iter()
                        .position(|o| {
                            row.is_some_and(|r| o.row == Some(u32::from(r)))
                                && ch >= o.col
                                && ch < o.col + o.cols
                        })
                        .map(|id| (id, ch - outputs[id].col))
                }
                Target::Null | Target::Unread => None,
                Target::Position(n @ 1..=2) => {
                    // shortcut: without the misc vector (point size, render
                    // target or viewport index) pos1 and pos2 carry the clip
                    // then cull distances, in semantic order.
                    if outputs.iter().any(|o| matches!(o.kind, 4 | 5)) {
                        return Err("render-target or viewport index exports");
                    }
                    let mut dists: Vec<usize> = (0..outputs.len())
                        .filter(|&i| matches!(outputs[i].kind, 6 | 7))
                        .collect();
                    dists.sort_by_key(|&i| (outputs[i].kind, outputs[i].index));
                    let flat: Vec<(usize, u8)> = dists
                        .iter()
                        .flat_map(|&i| (0..outputs[i].cols).map(move |c| (i, c)))
                        .collect();
                    // Channels past the distances the signature declares are
                    // ones the clipper does not enable (`PA_CL_VS_OUT_CNTL`).
                    let k = usize::from(n - 1) * 4 + usize::from(ch);
                    flat.get(k).copied()
                }
                Target::Position(_) => return Err("clip, cull or point-size exports"),
                Target::Primitive => return Err("a primitive export"),
            };
            if let Some((id, col)) = found {
                stores.push((id, col, value, None));
            }
        }
        fn elements<'l>(l: &'l mut Lower, primitive: bool) -> &'l mut Vec<SigElement> {
            if primitive {
                &mut l.s.prims
            } else {
                &mut l.s.outputs
            }
        }
        if stores
            .iter()
            .any(|s| s.3.is_none() && elements(self, primitive)[s.0].half)
        {
            return Err("a 16-bit output the stage data does not mark");
        }
        // A mesh lane writes its own vertex or primitive, where it exports.
        let at = if mesh {
            let flat = self.mesh_thread();
            let mesh_guard = if let Some((out_v, out_p)) = self.mesh_counts {
                let lim = if primitive { out_p } else { out_v };
                let in_bounds = self.s.m.cmp(self.cur, pred::IULT, flat, lim);
                match guard {
                    Some(g) => Some(self.s.m.bin(self.cur, Bin::And, g, in_bounds)),
                    None => Some(in_bounds),
                }
            } else {
                let limit = if let Some(m) = self.s.mesh {
                    if primitive {
                        m.max_primitives
                    } else {
                        m.max_vertices
                    }
                } else {
                    0
                };
                let threads = self.s.threads.map(|t| t[0]).unwrap_or(u32::MAX);
                if limit > 0 && threads > limit {
                    let lim = self.s.m.i32(limit);
                    let in_bounds = self.s.m.cmp(self.cur, pred::IULT, flat, lim);
                    match guard {
                        Some(g) => Some(self.s.m.bin(self.cur, Bin::And, g, in_bounds)),
                        None => Some(in_bounds),
                    }
                } else {
                    guard
                }
            };
            self.begin_guarded(mesh_guard)
        } else {
            None
        };
        let (name, opcode) = match (mesh, primitive) {
            (false, _) => ("storeOutput", 5),
            (true, false) => ("storeVertexOutput", 171),
            (true, true) => ("storePrimitiveOutput", 172),
        };
        for (id, col, value, half) in stores {
            let mut x = self.i32_of(value)?;
            if let Some(high) = half {
                // An f16 half, declared a 32-bit float on the host.
                let c = self.cur;
                if high {
                    let k16 = self.s.m.i32(16);
                    x = self.s.m.bin(c, Bin::LShr, x, k16);
                }
                let f32t = self.s.t.f32;
                let f = self
                    .s
                    .op(c, "legacyF16ToF32", Attr::ReadNone, f32t, 131, &[x]);
                x = self.as_int(f);
            }
            let el = &mut elements(self, primitive)[id];
            el.usage |= 1 << col;
            let (suffix, x) = match el.comp {
                9 if half.is_some() => (".f32", self.as_float(x)),
                9 => {
                    let f = match self.floats.get(&value) {
                        Some(&f) => f,
                        None => self.as_float(x),
                    };
                    (".f32", f)
                }
                _ => (".i32", x),
            };
            let mut args = vec![
                self.s.m.i32(id as u32),
                self.s.m.i32(0),
                self.s.m.i8(col),
                x,
            ];
            if mesh {
                args.push(self.mesh_thread());
            }
            let void = self.s.t.void;
            self.s.op(
                self.cur,
                &format!("{name}{suffix}"),
                Attr::NoUnwind,
                void,
                opcode,
                &args,
            );
        }
        self.end_guarded(at, &[]);
        Ok(())
    }

    /// Mesh: `exp prim` as the lane's primitive. Bit 31 culls it (all
    /// indices 0: no area).
    fn emit_indices(&mut self, e: &Export, guard: Option<V>) -> Result<(), Why> {
        let v = e.values[0].ok_or("a primitive export without its indices")?;
        let x = self.i32_of(v)?;
        let flat = self.mesh_thread();
        let guard = if let Some((_, out_p)) = self.mesh_counts {
            let in_bounds = self.s.m.cmp(self.cur, pred::IULT, flat, out_p);
            match guard {
                Some(g) => Some(self.s.m.bin(self.cur, Bin::And, g, in_bounds)),
                None => Some(in_bounds),
            }
        } else if let Some(mesh) = self.s.mesh {
            let threads = self.s.threads.map(|t| t[0]).unwrap_or(u32::MAX);
            if threads > mesh.max_primitives {
                let p = self.s.m.i32(mesh.max_primitives);
                let in_bounds = self.s.m.cmp(self.cur, pred::IULT, flat, p);
                match guard {
                    Some(g) => Some(self.s.m.bin(self.cur, Bin::And, g, in_bounds)),
                    None => Some(in_bounds),
                }
            } else {
                guard
            }
        } else {
            guard
        };
        let at = self.begin_guarded(guard);
        let c = self.cur;
        let z = self.s.m.i32(0);
        let mut culled = self.s.m.cmp(c, pred::SLT, x, z);
        // A primitive that names a vertex past the output count (dynamic or
        // declared), or one no lane writes (lane n writes vertex n alone), is
        // culled too: the host would read a vertex nothing set, at any position.
        let written = if let Some((out_v, _)) = self.mesh_counts {
            let threads = self.s.threads.map_or(u32::MAX, |t| t[0]);
            if self.s.mesh.is_some_and(|m| m.max_vertices > threads) {
                let t = self.s.m.i32(threads);
                Some(self.s.op(c, "binary.i32", Attr::ReadNone, self.s.t.i32, 40, &[out_v, t]))
            } else {
                Some(out_v)
            }
        } else {
            self.s.mesh.map(|m| {
                self.s
                    .m
                    .i32(m.max_vertices.min(self.s.threads.map_or(u32::MAX, |t| t[0])))
            })
        };
        let mut indices = [z; 3];
        for (k, slot) in indices.iter_mut().enumerate() {
            let (shift, mask) = (self.s.m.i32(10 * k as u32), self.s.m.i32(super::corner_index_mask()));
            let i = self.s.m.bin(c, Bin::LShr, x, shift);
            let i = self.s.m.bin(c, Bin::And, i, mask);
            if let Some(n) = written {
                let past = self.s.m.cmp(c, pred::IUGE, i, n);
                culled = self.s.m.bin(c, Bin::Or, culled, past);
            }
            *slot = i;
        }
        let mut args = vec![flat];
        for i in indices {
            args.push(self.s.m.select(c, culled, z, i));
        }
        let void = self.s.t.void;
        self.s
            .op(c, "emitIndices", Attr::NoUnwind, void, 169, &args);
        self.end_guarded(at, &[]);
        Ok(())
    }

    /// The per-vertex arbitrary row no mesh output entry names but one
    /// (the 2020 compiler's zeroed entry).
    fn unnamed_row(&self) -> Option<u8> {
        let StageIo::Ms(ms) = &self.x.native.io else {
            return None;
        };
        let named = |r: u32| {
            ms.outputs
                .iter()
                .any(|o| o.param & 0x80 == 0 && o.usage != Usage::Other(0) && u32::from(o.row) == r)
        };
        let free: std::collections::BTreeSet<u32> = self
            .s
            .outputs
            .iter()
            .filter(|o| o.kind == 0)
            .filter_map(|o| o.row)
            .filter(|&r| !named(r))
            .collect();
        match free.into_iter().collect::<Vec<_>>()[..] {
            [r] => u8::try_from(r).ok(),
            _ => None,
        }
    }

    fn exit(&mut self, b: usize) -> Result<(), Stop> {
        let offset = self.x.p.blocks[b]
            .insts
            .last()
            .map_or(self.x.p.blocks[b].offset, |i| i.machine.offset);
        let term = match self.x.st.exits[b] {
            LaneExit::Jump(t) if self.latch_next.contains_key(&b) => {
                // (`LARP_LOOP_EXIT`: counted and limited by the branch that led here)
                let next = self.latch_next[&b];
                let c = self.cur;
                self.counters.get_mut(&t).expect("header").1.push((next, c));
                Term::Br(self.block[t].expect("reachable"))
            }
            LaneExit::Jump(t) if self.counters.contains_key(&t) && self.rpo[t] <= self.rpo[b] => {
                let ok = self.count_iteration(t, pred::IULT);
                let abort = self.abort_block();
                Term::CondBr(ok, self.block[t].expect("reachable"), abort)
            }
            LaneExit::Jump(t) => {
                self.enter_loop(b, t, self.cur);
                Term::Br(self.block[t].expect("reachable"))
            }
            LaneExit::Branch {
                when,
                taken,
                not_taken,
            } => {
                // A negated condition branches the other way round.
                let (cond, taken, not_taken) = match self.x.st.bools.node(when) {
                    _ if self.x.st.wide.contains(&b) => {
                        let c = self.wave_wide(b, when).map_err(|w| unsupported(offset, w))?;
                        (c, taken, not_taken)
                    }
                    Some((atom, Bool::TRUE, Bool::FALSE)) => {
                        let a = self
                            .atom(atom, self.cur)
                            .map_err(|w| unsupported(offset, w))?;
                        (a, not_taken, taken)
                    }
                    _ => {
                        let c = self
                            .boolean(when, self.cur)
                            .map_err(|w| unsupported(offset, w))?;
                        (c, taken, not_taken)
                    }
                };
                // Behind a branch a stripped form left out, a wave with no lane left takes
                // the way out of the loop (`ir::ways`), whatever the branch tests. Only in
                // the loops of the region: one around the branch itself goes on.
                // (The branch whose region holds the loop, the innermost such around `b`: a
                // branch nested in the loop's body may hold the loop's test but not its
                // header, and a wave gone at the outer one is gone there too.)
                let way = self.ways.get(b).copied().flatten();
                let site = way.and_then(|w| {
                    (0..self.left.len())
                        .filter(|&k| self.left[k].region[b] && self.left[k].region[w.header])
                        .filter(|&k| self.rpo[self.left[k].block] != usize::MAX)
                        .max_by_key(|&k| self.rpo[self.left[k].block])
                });
                let g = match site {
                    Some(k) => self.gone_site(k).map_err(|w| unsupported(offset, w))?,
                    None => None,
                };
                // (a wave gone at an early-out ended there)
                let g = g.filter(|g| !g.ended || site.is_some_and(|k| self.alone(k)));
                let cond = match (way, site, g) {
                    (Some(way), Some(k), Some(g)) => {
                        // Each lane that was out of EXEC at the branch goes that way on
                        // its own where no one can tell (`alone`): a loop kept going by a
                        // mask ("no lane has found its end yet") has no end for a lane in
                        // no mask. Else the wave goes when it is gone.
                        let alone = self.alone(k);
                        // A way against the lane's own mask bit takes it into code whose
                        // masks count it in from then on: only where nothing reads masks
                        // but guards, and nothing follows the region.
                        if way.against && !(alone && self.left[k].ends) {
                            return Err(unsupported(offset, "a loop a lane outside its masks cannot leave by them"));
                        }
                        let out = if alone { g.leaves } else { g.gone };
                        // A scalar test: its SCC is then what sends the lane that way, for
                        // whatever else reads it (the path conditions of the blocks behind
                        // the branch say so of every lane that comes that way).
                        if let Some((Atom::Uniform(scc), lo, hi)) = self.x.st.bools.node(when)
                            && matches!((lo, hi), (Bool::FALSE, Bool::TRUE) | (Bool::TRUE, Bool::FALSE))
                            && self.def_block.get(&scc) == Some(&b)
                            && !self.phi_at.contains_key(&scc)
                            && let Some(&Val::Bit(x)) = self.vals.get(&scc)
                        {
                            // (`when` is the atom, or its opposite; `taken` here is where
                            // the lane goes when the lowered condition holds)
                            let set = (hi == Bool::TRUE) == (way.to == match self.x.st.exits[b] {
                                LaneExit::Branch { taken, .. } => taken,
                                _ => way.to,
                            });
                            let forced = self.s.m.bool(set);
                            let v = self.s.m.select(self.cur, out, forced, x);
                            self.vals.insert(scc, Val::Bit(v));
                        }
                        if way.to == taken {
                            self.s.m.bin(self.cur, Bin::Or, cond, out)
                        } else {
                            let t = self.s.m.bool(true);
                            let stay = self.s.m.bin(self.cur, Bin::Xor, out, t);
                            self.s.m.bin(self.cur, Bin::And, cond, stay)
                        }
                    }
                    _ => cond,
                };
                // A back edge is taken only below the iteration limit.
                let back =
                    |l: &Self, to: usize| l.counters.contains_key(&to) && l.rpo[to] <= l.rpo[b];
                // (No `xor` of a compare: a loop exit testing one hung the
                // AMD driver.)
                // (`LARP_LOOP_EXIT`: a latch of its own behind this branch is counted here,
                // and the limit leaves through the branch's other side, the loop's exit)
                let cond = if let Some(h) = self.folded_latch(b, taken, not_taken) {
                    let (ok, next) = self.count_ahead(h, pred::IULT);
                    if super::loop_report() {
                        let over = self.over_limit(next);
                        let no = self.s.m.bool(false);
                        let stop = self.s.m.select(self.cur, cond, over, no);
                        self.report_limit(h, stop);
                    }
                    self.latch_next.insert(taken, next);
                    self.s.m.bin(self.cur, Bin::And, cond, ok)
                } else if let Some(h) = self.folded_latch(b, not_taken, taken) {
                    let (stop, next) = self.count_ahead(h, pred::IUGE);
                    if super::loop_report() {
                        let no = self.s.m.bool(false);
                        let stopped = self.s.m.select(self.cur, cond, no, stop);
                        self.report_limit(h, stopped);
                    }
                    self.latch_next.insert(not_taken, next);
                    self.s.m.bin(self.cur, Bin::Or, cond, stop)
                } else if back(self, taken) {
                    let ok = self.count_iteration(taken, pred::IULT);
                    self.s.m.bin(self.cur, Bin::And, cond, ok)
                } else if back(self, not_taken) {
                    let stop = self.count_iteration(not_taken, pred::IUGE);
                    self.s.m.bin(self.cur, Bin::Or, cond, stop)
                } else {
                    cond
                };
                // Critical edges get a block of their own, so loops have
                // dedicated exits and preheaders as DXC emits them.
                let (t, f) = (self.edge(b, taken), self.edge(b, not_taken));
                for (to, via) in [(taken, t), (not_taken, f)] {
                    if !back(self, to) {
                        // From an edge block, or from here.
                        let from = if Some(via) == self.block[to] {
                            self.cur
                        } else {
                            via
                        };
                        self.enter_loop(b, to, from);
                    }
                }
                Term::CondBr(cond, t, f)
            }
            LaneExit::End => {
                if self.s.pixel && !self.exported[b] && !self.has_done_export(b) {
                    // A lane leaving without its final export was killed.
                    let t = self.s.m.bool(true);
                    self.s
                        .op(self.cur, "discard", Attr::NoUnwind, self.s.t.void, 82, &[t]);
                }
                Term::Ret
            }
            LaneExit::Indirect => return Err(unsupported(offset, "an indirect jump")),
        };
        let _ = Exit::End;
        if super::loop_report() {
            // (a back edge with the loop report ends in a later block: `count_iteration`)
            self.tail[b] = Some(self.cur);
        }
        self.s.m.terminate(self.cur, term);
        Ok(())
    }

    /// A forward edge into loop header `to` (from DXIL block `via`) starts
    /// its count at 0.
    fn enter_loop(&mut self, _from: usize, to: usize, via: usize) {
        if let Some((_, incoming)) = self.counters.get_mut(&to) {
            let z = self.s.m.i32(0);
            incoming.push((z, via));
        }
    }

    /// A back edge to header `to` (a back edge keeps its block, no
    /// critical-edge block): the count goes up; the result compares it with
    /// [`LOOP_LIMIT`] by `p` (below: go on; at or above: stop).
    fn count_iteration(&mut self, to: usize, p: u8) -> V {
        let (over, next) = self.count_ahead(to, p);
        if super::loop_report() {
            let stop = if p == pred::IUGE { over } else { self.over_limit(next) };
            self.report_limit(to, stop);
        }
        self.counters
            .get_mut(&to)
            .expect("header")
            .1
            .push((next, self.cur));
        over
    }

    /// `LARP_LOOP_EXIT` ([`super::loop_exit`]): the loop header `latch` jumps back to, when IR
    /// block `latch` is a latch whose only predecessor is `from` (branching to it or to
    /// `other`) and `other` lies outside the loop. `from` then counts the iteration and leaves
    /// through `other` at the limit, as a branch straight back to a header does: the loop keeps
    /// its one exit, where the latch's own count would add a second one, a return from the
    /// program ([`Self::abort_block`]). That second exit (a return inside each loop) is what
    /// made AMD's compiler keep the values of the whole program live through its loops
    /// (CS_Gather_Classified_19 256 VGPRs and spills -> 144). Ported from cool_fox 6becc5fc2.
    fn folded_latch(&self, from: usize, latch: usize, other: usize) -> Option<usize> {
        // (Not where the other side is itself a back edge, "continue" of an outer loop: that
        // edge must keep its own count, `count_iteration`, which the fold would skip.)
        if !super::loop_exit() || latch == from || self.rpo[other] <= self.rpo[from] {
            return None;
        }
        let LaneExit::Jump(h) = self.x.st.exits[latch] else { return None };
        if !self.counters.contains_key(&h) || self.rpo[h] > self.rpo[latch] || h == latch {
            return None;
        }
        let preds = |n: usize| self.x.p.blocks[n].preds.iter().copied().filter(|&q| self.block[q].is_some());
        if preds(latch).any(|q| q != from) {
            return None;
        }
        // the natural loop of the back edge latch -> h
        let mut inside: HashSet<usize> = [h, latch].into_iter().collect();
        let mut work = vec![latch];
        // (`h` starts inside, so the walk never goes past it)
        while let Some(n) = work.pop() {
            for q in preds(n) {
                if inside.insert(q) {
                    work.push(q);
                }
            }
        }
        (!inside.contains(&other)).then_some(h)
    }

    /// The loop report ([`super::loop_report`]): the lanes where `stop` holds (stopped by the
    /// limit of loop `to`) say which program and loop, in a block only they run. The code
    /// after it goes on in the block after that block (`self.cur`).
    fn report_limit(&mut self, to: usize, stop: V) {
        let at = self.begin_guarded(Some(stop));
        let offset = self.x.p.blocks[to].offset as u32;
        self.s.report_loop(self.cur, super::by_hash::current_hash(), offset);
        self.end_guarded(at, &[]);
    }

    /// Whether count `next` is at or above the iteration limit, in the current block.
    fn over_limit(&mut self, next: V) -> V {
        let limit = self.iteration_limit();
        self.s.m.cmp(self.cur, pred::IUGE, next, limit)
    }

    /// The count of loop `to`'s next iteration and its comparison with the limit by `p`, made
    /// in the current block; the caller hands the count to the header's phi.
    fn count_ahead(&mut self, to: usize, p: u8) -> (V, V) {
        let c = self.cur;
        let (phi, _) = self.counters[&to];
        let one = self.s.m.i32(1);
        let next = self.s.m.bin(c, Bin::Add, phi, one);
        let limit = self.iteration_limit();
        let over = self.s.m.cmp(c, p, next, limit);
        (over, next)
    }

    /// The iteration limit of this program's loops, as a constant.
    fn iteration_limit(&mut self) -> V {
        // Per stage unless the switch names one: a loop that never meets its
        // exit (a count read from a buffer the host has not got yet, say)
        // runs to the limit in every lane. A million iterations a pixel
        // hung the GPU for seconds a draw until Windows reset it
        // (PS_Textured_Eight).
        // shortcut: a pixel loop past 128 iterations, a vertex or mesh loop
        // past 256 or a compute loop past 4,096 is cut short. (They were
        // 1,024, 4,096 and 65,536: the opening cutscene then lost the card
        // 14-25 frames in, in a minimap or shadow mesh draw; with every
        // loop cut at 64 it ran 90 frames. Raise them again once shaders
        // stop reading data that is not there yet.)
        let limit = match super::loop_limit() {
            LOOP_LIMIT if self.s.pixel => 1 << 7,
            LOOP_LIMIT if self.s.mesh.is_some() || self.s.threads.is_none() => 1 << 8,
            LOOP_LIMIT => 1 << 12,
            named => named,
        };
        self.s.m.i32(limit)
    }

    /// The block a lane stopped by [`LOOP_LIMIT`] leaves through.
    fn abort_block(&mut self) -> usize {
        if let Some(a) = self.abort {
            return a;
        }
        let a = self.s.m.new_block();
        if self.s.pixel {
            let t = self.s.m.bool(true);
            self.s
                .op(a, "discard", Attr::NoUnwind, self.s.t.void, 82, &[t]);
        }
        self.s.m.terminate(a, Term::Ret);
        self.abort = Some(a);
        a
    }

    /// The DXIL block a branch from IR block `from` to `to` goes to.
    fn edge(&mut self, from: usize, to: usize) -> usize {
        let target = self.block[to].expect("reachable");
        let preds = self.x.p.blocks[to]
            .preds
            .iter()
            .filter(|&&q| self.block[q].is_some())
            .count();
        // Back edges stay as they are: the exiting block is the latch.
        if preds < 2 || self.rpo[to] <= self.rpo[from] {
            return target;
        }
        let e = self.s.m.new_block();
        self.s.m.terminate(e, Term::Br(target));
        self.edges.insert((from, to), e);
        e
    }

    /// The incoming edges (phi, predecessor index) over which a join's value can reach a
    /// read. A join that only another read join consumes is read too (else a value with no
    /// DXIL form reaching a read through two joins would become zero), but only over edges
    /// a lane can take on its way there: each step back adds the branch a lane took on that
    /// edge, and a contradiction (a lane that skipped an arm is not one that ran it) leaves
    /// the edge dead. A back edge forgets the branches (the loop redefines their
    /// conditions); so does a loop's exit, taken at the iteration limit too (also a forward
    /// branch into a latch of its own that `LARP_LOOP_EXIT` counts, [`Self::folded_latch`]:
    /// its other side, the loop's exit, takes the lanes the limit stops). A branch the
    /// whole wave takes together (`wide`), and the way out a wave with no lane left takes
    /// behind a branch a stripped form left out ([`Self::exit`]), say nothing of the lane's
    /// own condition. Fewer conditions are weaker, so keeping only the last few stays sound.
    /// (Between a join and the edge into the join that reads it, a lane crosses no back edge
    /// of a loop holding the first join, whose value dominates that edge, so a condition
    /// names the same values on both edges; the control flow is reducible.) An edge the
    /// program's own rules name for the join's register (`by_hash::Unread`) is dead.
    fn live_edges(&self) -> HashSet<(Value, usize)> {
        let (p, st) = (self.x.p, self.x.st);
        let mut work: Vec<(Value, Vec<(Bool, bool)>)> =
            self.read_phis.iter().map(|&v| (v, Vec::new())).collect();
        let mut live = HashSet::new();
        let mut walked = Walked::default();
        while let Some((v, known)) = work.pop() {
            let Some(&(b, i)) = self.phi_at.get(&v) else {
                continue;
            };
            // Known of fewer lanes than before: nothing new is live.
            if !walked.first(v, &known) {
                continue;
            }
            for (n, &q) in p.blocks[b].preds.iter().enumerate() {
                if self.tail[q].is_none() {
                    continue;
                }
                let (join, from) = (p.blocks[b].offset, p.blocks[q].offset);
                let reg = p.blocks[b].phis[i].reg;
                if self
                    .rules
                    .unread
                    .iter()
                    .any(|u| u.join == join && u.from == from && u.regs.contains(&reg))
                {
                    continue;
                }
                let mut k = Vec::new();
                let way = self.ways.get(q).copied().flatten().is_some_and(|w| w.to == b);
                // Forward edges out of a block that is no loop's latch.
                if let LaneExit::Branch {
                    when,
                    taken,
                    not_taken,
                } = st.exits[q]
                    && taken != not_taken
                    && self.rpo[taken] > self.rpo[q]
                    && self.rpo[not_taken] > self.rpo[q]
                    && !st.wide.contains(&q)
                    && !way
                    // (`LARP_LOOP_EXIT`: a branch that counts its loop's latch also leaves
                    // the loop at the limit, whatever its condition says)
                    && !self.latch_next.contains_key(&taken)
                    && !self.latch_next.contains_key(&not_taken)
                {
                    k.clone_from(&known);
                    k.push((when, taken == b));
                    k.drain(..k.len().saturating_sub(MAX_KNOWN));
                    if !st.bools.meet(&k) {
                        continue;
                    }
                } else if self.rpo[q] < self.rpo[b] {
                    k.clone_from(&known);
                }
                live.insert((v, n));
                let arg = p.blocks[b].phis[i].args[n];
                if self.phi_at.contains_key(&arg) {
                    work.push((arg, k));
                }
            }
        }
        live
    }

    fn fill_phis(&mut self) -> Result<(), Stop> {
        // What an edge brings to a join of one kind may ask for a join of another (a mask
        // joined with numbers comes as its ballot, which asks for the mask's own join), so
        // rounds until none is left without its edges.
        let mut zeroed = Vec::new();
        let mut marked = None;
        loop {
            self.fill_round(&mut zeroed, &mut marked)?;
            if self.pending_masks.is_empty()
                && self.made_phis.is_empty()
                && self.data_phis.is_empty()
                && self.free_phis.is_empty()
                && self.pending_slot_words.is_empty()
                && self.pending_descriptor_phis.is_empty()
            {
                break;
            }
        }
        // A join first read while the joins were filled (a mask's ballot, an SCC test): an
        // edge taken for dead may be live.
        if marked.is_some_and(|n| n != self.read_phis.len()) {
            let live = self.live_edges();
            if let Some(&(v, _, why)) = zeroed.iter().find(|z| live.contains(&(z.0, z.1))) {
                return Err(Stop::Retry(v, why));
            }
        }
        for (phi, incoming) in std::mem::take(&mut self.counters).into_values() {
            self.s.m.set_phi(phi, incoming);
        }
        Ok(())
    }

    /// One round of [`Self::fill_phis`]: the joins made so far get their edges. `zeroed`
    /// gathers the edges taken for dead (join, edge, what the value lacked), `marked` the
    /// number of read joins when the first round judged them.
    fn fill_round(
        &mut self,
        zeroed: &mut Vec<(Value, usize, Why)>,
        marked: &mut Option<usize>,
    ) -> Result<(), Stop> {
        let p = self.x.p;
        // Lane-mask joins first (what an edge brings may ask for more joins,
        // of masks and of numbers): each edge's mask as the structure
        // tracked it, a constant or a scalar-built one included.
        let st = self.x.st;
        while let Some((v, b, i)) = self.pending_masks.pop() {
            let phi = &p.blocks[b].phis[i];
            let offset = p.blocks[b].offset;
            let args = st
                .phi_masks
                .get(&phi.value)
                .ok_or_else(|| unsupported(offset, "a lane-mask join of an untracked mask"))?;
            let mut incoming = Vec::new();
            for (n, &q) in p.blocks[b].preds.iter().enumerate() {
                let Some(qb) = self.tail[q] else { continue };
                let qb = self.edges.get(&(q, b)).copied().unwrap_or(qb);
                let mut x = self.boolean(args[n], qb).map_err(|w| unsupported(offset, w))?;
                // EXEC as a region hands it on behind a branch a stripped form left out:
                // without the lanes that were out of EXEC at the branch (it holds none of
                // them on the console, `settle_left`; here such a lane may have come by a
                // way the mask's path conditions do not describe).
                if matches!(phi.reg, Reg::S(c) if c == EXEC || c == EXEC + 1)
                    && let Some(k) = self.inner[q]
                    && !self.left[k].region[b]
                    && let Some(g) = self.gone(q).map_err(|w| unsupported(offset, w))?
                {
                    x = self.s.m.bin(qb, Bin::And, x, g.stays);
                }
                incoming.push((x, qb));
            }
            self.s.m.set_phi(v, incoming);
        }
        for (m, b, i) in std::mem::take(&mut self.made_phis) {
            let phi = &p.blocks[b].phis[i];
            let mut incoming = Vec::new();
            for (n, &q) in p.blocks[b].preds.iter().enumerate() {
                let Some(qb) = self.tail[q] else { continue };
                let qb = self.edges.get(&(q, b)).copied().unwrap_or(qb);
                let x = self.made.get(&phi.args[n]).copied().ok_or_else(|| {
                    unsupported(p.blocks[b].offset, "a join of values made of scalars without a number")
                })?;
                incoming.push((x, qb));
            }
            self.s.m.set_phi(m, incoming);
        }
        for p_sw in std::mem::take(&mut self.pending_slot_words) {
            self.fill_slot_word_phi(p_sw.phi, p_sw.block, p_sw.args.as_ref())
                .map_err(|w| unsupported(p.blocks[p_sw.block].offset, w))?;
        }
        for (phi, block, args, sampler, depth) in std::mem::take(&mut self.pending_descriptor_phis) {
            self.fill_descriptor_phi(phi, block, &args, sampler, depth)
                .map_err(|w| unsupported(p.blocks[block].offset, w))?;
        }
        // The edges over which a join is read ([`Self::live_edges`]); what the others bring
        // is never read.
        let live = self.live_edges();
        marked.get_or_insert(self.read_phis.len());
        for (v, b, i) in std::mem::take(&mut self.data_phis) {
            let phi = &p.blocks[b].phis[i];
            let bit = phi.reg == Reg::Scc;
            // A join of numbers with dead registers (`dead`): the paths that bring those
            // never read the result, so they bring zero. Not for a join that is itself a
            // lane mask (a ballot gives that one as data).
            let st = self.x.st;
            let numbers = !bit
                && !st.masks.contains_key(&phi.value)
                && !st.highs.contains_key(&phi.value)
                && phi
                    .args
                    .iter()
                    .any(|a| matches!(self.vals.get(a), Some(Val::I32(_))));
            let mut incoming = Vec::new();
            for (n, &q) in p.blocks[b].preds.iter().enumerate() {
                let Some(qb) = self.tail[q] else { continue };
                let qb = self.edges.get(&(q, b)).copied().unwrap_or(qb);
                let arg = phi.args[n];
                let read = live.contains(&(phi.value, n));
                if read && !self.vals.contains_key(&arg) {
                    let _ = self.lazy_barycentric(arg);
                    // A root parameter nothing read before the join (user
                    // data is loaded on first use, in the entry block).
                    if !self.vals.contains_key(&arg)
                        && let Some(&(param, dword)) = self.params.get(&arg)
                    {
                        let val = self.user(param, dword);
                        self.vals.insert(arg, val);
                    }
                }
                let x = match (self.vals.get(&arg).copied(), bit) {
                    (Some(Val::I32(x)), false) | (Some(Val::Bit(x)), true) => x,
                    (Some(Val::Missing(_)) | None, false)
                        if numbers && self.dead(arg, &mut Vec::new()) =>
                    {
                        self.s.m.i32(0)
                    }
                    // A lane mask joined with numbers (a traversal that keeps its lanes' masks on
                    // a stack with its node numbers): the mask comes as the number it is, the
                    // ballot of its lanes where it is written.
                    (Some(Val::Missing(_)) | None, false)
                        if read
                            && self.mask_data == MaskData::Console
                            && (st.masks.contains_key(&arg) || st.highs.contains_key(&arg)) =>
                    {
                        match self.mask_dword(arg) {
                            Ok(x) => x,
                            Err(why) => return Err(Stop::Retry(phi.value, why)),
                        }
                    }
                    // SCC of a mask operation ("some lane is left") joined with a scalar test:
                    // the compiler branches around code that sets SCC and tests SCC after it,
                    // the skip bringing "no lane" along. As data it is "some lane of the wave
                    // has the bit" - right only if the wave took that skip together, as the
                    // console does: a lane that skipped alone would bring "some lane" where the
                    // console has the skipped code's SCC. So the branch must be one the wave
                    // takes together; else its region is named for `emit`'s retry to widen it.
                    (Some(Val::Missing(_)) | None, true)
                        if read
                            && self.mask_data == MaskData::Console
                            && st.scc_some.contains_key(&arg) =>
                    {
                        let per_lane = !st.wide.contains(&q)
                            && matches!(st.exits[q], LaneExit::Branch { when, .. }
                                if !st.bools.support(when).iter().all(|a| matches!(a, Atom::Uniform(_))));
                        if per_lane {
                            for &other in p.blocks[b].preds.iter().filter(|&&o| o != q) {
                                need(other);
                            }
                            return Err(Stop::Retry(phi.value, LANE_MASK));
                        }
                        match self.scc_some(arg) {
                            Ok(x) => x,
                            Err(why) => return Err(Stop::Retry(phi.value, why)),
                        }
                    }
                    (Some(Val::Bit(_)), false) if read => {
                        return Err(Stop::Retry(phi.value, "an SCC joined with SGPR values"));
                    }
                    (Some(Val::Missing(why)), _) if read => {
                        return Err(Stop::Retry(phi.value, why));
                    }
                    _ if read => {
                        return Err(Stop::Retry(phi.value, "a join of mismatched values"));
                    }
                    (val, _) => {
                        zeroed.push((
                            phi.value,
                            n,
                            match (val, bit) {
                                (Some(Val::Missing(why)), _) => why,
                                (Some(Val::Bit(_)), false) => "an SCC joined with SGPR values",
                                _ => "a join of mismatched values",
                            },
                        ));
                        if bit {
                            self.s.m.bool(false)
                        } else {
                            self.s.m.i32(0)
                        }
                    }
                };
                incoming.push((x, qb));
            }
            self.s.m.set_phi(v, incoming);
        }
        for (v, b, i) in std::mem::take(&mut self.free_phis) {
            let phi = &p.blocks[b].phis[i];
            let mut incoming = Vec::new();
            for (n, &q) in p.blocks[b].preds.iter().enumerate() {
                let Some(qb) = self.tail[q] else { continue };
                let qb = self.edges.get(&(q, b)).copied().unwrap_or(qb);
                let Some(&x) = self.free.get(&phi.args[n]) else {
                    return Err(unsupported(p.blocks[b].offset, "a join of values made of scalars that did not lower"));
                };
                incoming.push((x, qb));
            }
            self.s.m.set_phi(v, incoming);
        }
        Ok(())
    }
}

/// The DXIL interpolation mode of a kind of barycentrics (none for the
/// pull model).
fn interp_mode(kind: Barycentric) -> Option<u8> {
    Some(match kind {
        Barycentric::PerspectiveCenter => 2,
        Barycentric::PerspectiveCentroid => 3,
        Barycentric::PerspectiveSample => 6,
        Barycentric::LinearCenter => 4,
        Barycentric::LinearCentroid => 5,
        Barycentric::LinearSample => 7,
        Barycentric::PerspectivePullModel => return None,
    })
}

fn operand_has_reg(op: Operand, r: Reg) -> bool {
    match (op, r) {
        (Operand::Vector { reg, dwords }, Reg::V(v)) => {
            v >= reg && v < reg.saturating_add(dwords)
        }
        (Operand::Scalar { code, dwords }, Reg::S(s)) => {
            s >= code && s < code.saturating_add(dwords)
        }
        _ => false,
    }
}

/// Whether `u` copies, selects, or applies type-neutral bitwise/lane-shuffle
/// ops to `regs` without implying either float or integer interpretation on its
/// own.
fn is_type_neutral_passthrough(u: &Inst, regs: &[Reg]) -> bool {
    let name = u.name();
    match &u.fields {
        Fields::Valu(v) => {
            if v.abs != 0 || v.neg != 0 || v.neg_hi != 0 || v.clamp || v.omod != 0 {
                return false;
            }
            if matches!(
                name,
                "v_readlane_b32" | "v_permlane16_b32" | "v_permlanex16_b32"
            ) {
                return v.src.first().is_some_and(|&s0| {
                    regs.iter().all(|&r| operand_has_reg(s0, r))
                }) && !v.src.iter().skip(1).any(|&s| {
                    regs.iter().any(|&r| operand_has_reg(s, r))
                });
            }
            matches!(
                name,
                "v_mov_b32"
                    | "v_cndmask_b32"
                    | "v_readfirstlane_b32"
                    | "v_and_b32"
                    | "v_or_b32"
                    | "v_xor_b32"
                    | "v_not_b32"
                    | "v_or3_b32"
                    | "v_xor3_b32"
                    | "v_and_or_b32"
                    | "v_bfi_b32"
            )
        }
        Fields::Sop { .. } => matches!(
            name,
            "s_mov_b32"
                | "s_cmov_b32"
                | "s_cselect_b32"
                | "s_and_b32"
                | "s_andn2_b32"
                | "s_or_b32"
                | "s_orn2_b32"
                | "s_xor_b32"
                | "s_xnor_b32"
                | "s_nand_b32"
                | "s_nor_b32"
                | "s_not_b32"
        ),
        Fields::Ds { addr, data, .. } => {
            matches!(name, "ds_swizzle_b32" | "ds_bpermute_b32")
                && regs.iter().all(|&r| {
                    data.iter().any(|&d| operand_has_reg(d, r))
                        && !addr.is_some_and(|a| operand_has_reg(a, r))
                })
        }
        _ => false,
    }
}

/// Whether `u` consumes `regs` unambiguously as integer data (integer ALU,
/// integer compare/convert, bit shift/extract, or memory address/coordinate).
fn is_int_only_consumer(u: &Inst, regs: &[Reg]) -> bool {
    let name = u.name();
    match &u.fields {
        Fields::Valu(v) => {
            if v.abs != 0 || v.neg != 0 || v.neg_hi != 0 || v.clamp || v.omod != 0 {
                return false;
            }
            if matches!(
                name,
                "v_readlane_b32" | "v_permlane16_b32" | "v_permlanex16_b32"
            ) {
                return v.src.iter().skip(1).any(|&s| {
                    regs.iter().all(|&r| operand_has_reg(s, r))
                }) && !v.src.first().is_some_and(|&s0| {
                    regs.iter().any(|&r| operand_has_reg(s0, r))
                });
            }
            const INT_SUFFIXES: &[&str] = &[
                "_u32", "_i32", "_u16", "_i16", "_u24", "_i24", "_u8", "_i8", "_u64", "_i64",
                "_ubyte0", "_ubyte1", "_ubyte2", "_ubyte3",
            ];
            if INT_SUFFIXES.iter().any(|s| name.ends_with(s)) {
                return true;
            }
            matches!(
                name,
                "v_lshlrev_b32"
                    | "v_lshlrev_b16"
                    | "v_lshlrev_b64"
                    | "v_lshrrev_b32"
                    | "v_lshrrev_b16"
                    | "v_lshrrev_b64"
                    | "v_lshl_or_b32"
                    | "v_bfm_b32"
                    | "v_bfrev_b32"
                    | "v_ffbl_b32"
                    | "v_bcnt_u32_b32"
                    | "v_alignbit_b32"
                    | "v_alignbyte_b32"
                    | "v_perm_b32"
            )
        }
        Fields::Sop { .. } => {
            const SOP_INT_SUFFIXES: &[&str] = &["_u32", "_i32", "_u64", "_i64"];
            if SOP_INT_SUFFIXES.iter().any(|s| name.ends_with(s)) {
                return true;
            }
            matches!(
                name,
                "s_lshl_b32"
                    | "s_lshr_b32"
                    | "s_lshl_b64"
                    | "s_lshr_b64"
                    | "s_bitcmp0_b32"
                    | "s_bitcmp1_b32"
                    | "s_bitset0_b32"
                    | "s_bitset1_b32"
                    | "s_ff0_i32_b32"
                    | "s_ff1_i32_b32"
                    | "s_bcnt0_i32_b32"
                    | "s_bcnt1_i32_b32"
                    | "s_flbit_i32_b32"
            )
        }
        Fields::Image {
            addr,
            data,
            rsrc,
            sampler,
            ..
        } => {
            (matches!(name, "image_load" | "image_load_mip" | "image_store")
                || name.starts_with("image_atomic_"))
                && regs.iter().all(|&r| {
                    addr.iter().any(|&a| operand_has_reg(a, r))
                        && !operand_has_reg(*data, r)
                        && !operand_has_reg(*rsrc, r)
                        && !sampler.is_some_and(|s| operand_has_reg(s, r))
                })
        }
        Fields::Buffer {
            addr,
            soffset,
            data,
            rsrc,
            ..
        } => regs.iter().all(|&r| {
            (operand_has_reg(*addr, r) || operand_has_reg(*soffset, r))
                && !data.is_some_and(|d| operand_has_reg(d, r))
                && !operand_has_reg(*rsrc, r)
        }),
        Fields::Ds { addr, data, .. } => regs.iter().all(|&r| {
            addr.is_some_and(|a| operand_has_reg(a, r))
                && !data.iter().any(|&d| operand_has_reg(d, r))
        }),
        Fields::Smem {
            soffset,
            base,
            data,
            ..
        } => regs.iter().all(|&r| {
            operand_has_reg(*soffset, r)
                && !operand_has_reg(*base, r)
                && !data.is_some_and(|d| operand_has_reg(d, r))
        }),
        Fields::Flat {
            addr,
            saddr,
            data,
            ..
        } => regs.iter().all(|&r| {
            (addr.is_some_and(|a| operand_has_reg(a, r))
                || saddr.is_some_and(|s| operand_has_reg(s, r)))
                && !data.is_some_and(|d| operand_has_reg(d, r))
        }),
        _ => false,
    }
}

/// The largest exponent field [`Lower::rcp_rounded`] corrects: above it the reciprocal is
/// near or below the smallest normal, where a host that flushes denormals may return zero.
const RCP_EXP_MAX: u32 = 251;

/// Roundings to a whole number: a reciprocal they read soon after is corrected
/// ([`Lower::rcp_quantized`]).
const RCP_QUANTIZERS: &[&str] = &[
    "v_ceil_f32",
    "v_floor_f32",
    "v_trunc_f32",
    "v_rndne_f32",
    "v_fract_f32",
    "v_cvt_u32_f32",
    "v_cvt_i32_f32",
    "v_cvt_flr_i32_f32",
    "v_cvt_rpi_i32_f32",
];

/// The most [`RCP_CARRIERS`] a reciprocal may pass through to a rounding and be corrected.
const RCP_QUANT_DEPTH: u32 = 1;

/// Float operations a reciprocal's error carries through on its way to a rounding.
const RCP_CARRIERS: &[&str] = &[
    "v_mul_f32",
    "v_mul_legacy_f32",
    "v_mac_f32",
    "v_mac_legacy_f32",
    "v_fmac_f32",
    "v_fmac_legacy_f32",
    "v_mad_f32",
    "v_madak_f32",
    "v_madmk_f32",
    "v_mad_legacy_f32",
    "v_fma_f32",
    "v_fmaak_f32",
    "v_fmamk_f32",
    "v_fma_legacy_f32",
    "v_add_f32",
    "v_sub_f32",
    "v_subrev_f32",
    "v_min_f32",
    "v_max_f32",
];
/// [`Lower::f16_bits_rne`]: `n * STEP + bits(s)` is `bits(s) - n * 2^23 + n * 2^10`.
const F16_RNE_STEP: u32 = 1024u32.wrapping_sub(1 << 23);
/// [`Lower::f16_bits_rne`]: `bits(C) - (n - 113) * 2^10 - n * (2^23 - 2^10)`.
const F16_RNE_K: u32 = (13 << 23) + (113 << 10);

/// [`Lower::f16_bits_rne`] on the CPU, op for op; `ftz` flushes the `fadd`'s denormals.
#[cfg(test)]
pub(crate) fn f16_bits_rne_model(x: u32, ftz: bool) -> u32 {
    let flush = |v: u32| if ftz && v & 0x7F80_0000 == 0 { v & 0x8000_0000 } else { v };
    let a = x & 0x7FFF_FFFF;
    let ac = a.min(0x477F_F000);
    let n = (ac >> 23).max(113);
    let cb = (n << 23).wrapping_add(13 << 23);
    let s = flush((f32::from_bits(flush(ac)) + f32::from_bits(cb)).to_bits());
    let h = n.wrapping_mul(F16_RNE_STEP).wrapping_add(s);
    let nan = ((a >> 13) | 0x200).wrapping_add(F16_RNE_K.wrapping_sub(0x38000));
    let h = if a > 0x7F80_0000 { nan } else { h };
    h.wrapping_add(((x >> 16) & 0x8000).wrapping_add(F16_RNE_K.wrapping_neg()))
}

#[cfg(test)]
mod rne_tests {
    use super::f16_bits_rne_model;

    /// The bit path of `Lower::f16_bits` to nearest even, op for op.
    fn bit_path(x: u32) -> u32 {
        let sign = (x >> 16) & 0x8000;
        let a = x & 0x7FFF_FFFF;
        let rebased = a.wrapping_sub(0x3800_0000);
        let lsb = (rebased >> 13) & 1;
        let normal = rebased.wrapping_add(0xFFF).wrapping_add(lsb) >> 13;
        let normal = if normal >= 0x7C00 { 0x7C00 } else { normal };
        let normal = if a == 0x7F80_0000 { 0x7C00 } else { normal };
        let e = a >> 23;
        let s = 126u32.wrapping_sub(e).min(31);
        let mant = if e == 0 { 0 } else { (a & 0x7F_FFFF) | 0x80_0000 };
        let q = mant >> s;
        let s1 = s.wrapping_sub(1) & 31;
        let half = (mant >> s1) & 1;
        let rest = u32::from(mant & ((1u32 << s1).wrapping_sub(1)) != 0);
        let den = q.wrapping_add(half & (rest | (q & 1)));
        let r = if a < 0x3880_0000 { den } else { normal };
        let r = if a > 0x7F80_0000 { ((a >> 13) & 0x3FF) | 0x7E00 } else { r };
        r | sign
    }

    #[test]
    fn rounding_in_the_binade_of_c_gives_the_bit_paths_halves() {
        // Every sign, exponent and top 7 mantissa bits, with the low 16 bits at each
        // multiple of 0x1000 and its neighbours: every f16 tie and its two sides in the
        // normal range (bit 12), all ties of the denormal range (bits 13 and up), the
        // overflow edge 0x477FF000, infinity and NaN payloads. (All 2^32 inputs were checked
        // the same way outside the test, with and without FTZ, and on an RTX 5070 Ti.)
        let mut checked = 0u64;
        for hi in 0u32..1 << 16 {
            for m in 0u32..16 {
                for d in [-1i32, 0, 1] {
                    let x = (hi << 16).wrapping_add((m << 12).wrapping_add_signed(d) & 0xFFFF);
                    let want = bit_path(x);
                    for ftz in [false, true] {
                        let got = f16_bits_rne_model(x, ftz);
                        assert_eq!(got, want, "{x:#010x} (ftz {ftz}): {got:#06x}, want {want:#06x}");
                    }
                    checked += 1;
                }
            }
        }
        assert_eq!(checked, 3 << 20);
    }
}



/// Whether the console's immediate sampler with words 0 and 2 (`SQ_IMG_SAMP_WORD0-3`) takes a
/// point sample by rounding its scaled coordinate, from one level: its truncation bit (word 0,
/// bit 27) clear, point magnification and minification (word 2, bits 20-23), and a point mip
/// filter or none (word 2, bits 26-27): a linear one blends two levels, and the move is sized
/// for one.
fn point_rounds(word0: u32, word2: u32) -> bool {
    word0 & (1 << 27) == 0 && word2 >> 20 & 0xF == 0 && word2 >> 26 & 3 <= 1
}

/// [`Lower::rcp_rounded`] on bits: `r` (near `1 / a`) moved to the rounded reciprocal.
#[cfg(test)]
fn rcp_rounded_bits(a: u32, r: u32) -> u32 {
    let e = a >> 23 & 0xFF;
    if !(1..=RCP_EXP_MAX).contains(&e) {
        return r;
    }
    let ma = a & 0x7F_FFFF | 0x80_0000;
    let d = ma.wrapping_mul(r & 0x7F_FFFF | 0x80_0000) as i32;
    let inv = f32::from_bits(r & 0x7FFF_FFFF)
        * f32::from_bits(a & 0x7F80_0000)
        * f32::from_bits(0x3400_0000);
    let off = (d as f32 * inv).round_ties_even() as i32;
    let rb = r.wrapping_sub(off as u32);
    let d2 = (ma.wrapping_mul(rb & 0x7F_FFFF | 0x80_0000) << 1) as i32;
    let t = ma as i32;
    rb.wrapping_sub(u32::from(d2 > t)).wrapping_add(u32::from(d2 < -t))
}

#[cfg(test)]
mod rcp_tests {
    use super::rcp_rounded_bits;

    /// The rounded reciprocal, through f64: rounding twice is exact here (53 bits are more
    /// than twice 24 and two).
    fn rounded(a: f32) -> u32 {
        ((1.0 / f64::from(a)) as f32).to_bits()
    }

    #[test]
    fn a_quotient_a_few_ulps_off_is_moved_to_the_rounded_reciprocal() {
        // The widths that went wrong (984: a 1968 wide render) and their neighbours, powers
        // of two and their neighbours (where the reciprocal's ULP changes), the ends of the
        // range, and a spread of others.
        let mut values = vec![984.0f32, 992.0, 1000.0, 1.0, 2.0, 0.5, 3.0, 0.1, -7.3];
        values.extend([1.0f32.next_up(), 2.0f32.next_down(), 2.0f32.next_up()]);
        values.extend([f32::MIN_POSITIVE, f32::MIN_POSITIVE * 1.5, 2.0f32.powi(124) * 1.7]);
        let mut x = 0x1234_5678u32;
        for _ in 0..20_000 {
            x ^= x << 13;
            x ^= x >> 17;
            x ^= x << 5;
            let e = 1 + x % 251;
            values.push(f32::from_bits(x & 0x807F_FFFF | e << 23));
        }
        for a in values {
            let want = rounded(a);
            // Every normal quotient within 2.5 ULP of `1 / a`, the ULP taken at `1 / a`
            // (below a power of two that is half the one above, so up to 5 bit steps).
            let exact = 1.0 / f64::from(a);
            let ulp = f64::from_bits(exact.abs().to_bits() >> 52 << 52) / f64::from(1 << 23);
            for off in -6i32..=6 {
                let r = want.wrapping_add_signed(off);
                let err = (f64::from(f32::from_bits(r)) - exact).abs();
                if r & 0x7F80_0000 != 0 && err <= 2.5 * ulp {
                    assert_eq!(rcp_rounded_bits(a.to_bits(), r), want, "1/{a:e}, {off} off");
                }
            }
        }
        assert_eq!(rcp_rounded_bits(984.0f32.to_bits(), 0x3A85_3409), 0x3A85_3408);
        assert_eq!(rcp_rounded_bits(2.0f32.to_bits(), 0x3EFF_FFFB), 0x3F00_0000);
    }

    #[test]
    fn zero_denormals_infinities_and_nans_keep_the_quotient() {
        for a in [0.0f32, -0.0, 1e-40, f32::INFINITY, f32::NAN, 2.0f32.powi(125), f32::MAX] {
            let r = (1.0 / a).to_bits();
            assert_eq!(rcp_rounded_bits(a.to_bits(), r), r, "1/{a:e}");
        }
        // Just past the gate a quotient a step off stays off (its reciprocal is inexact).
        let a = 1.5 * 2.0f32.powi(125);
        let r = rounded(a) + 1;
        assert_eq!(rcp_rounded_bits(a.to_bits(), r), r, "1/{a:e}, one off");
    }
}

#[cfg(test)]
mod color_output_tests {
    use super::*;

    fn routes(rows: &[u32], cb_shader_mask: u32, slots: &[u8]) -> [Option<usize>; 8] {
        let stage = StageIo::Ps {
            inputs: vec![],
            input_addr: 0,
            db_shader_control: 0,
            cb_shader_mask,
            patches: vec![],
        };
        // Put a non-color element first so an element ID cannot be mistaken for a row.
        let output = |kind, row: Option<u32>| SigElement {
            name: String::new(), index: row.unwrap_or(0), kind, comp: 9, interp: 0,
            row, col: 0, cols: 4, usage: 0, half: false,
        };
        let outputs: Vec<_> = std::iter::once(output(17, None))
            .chain(rows.iter().map(|&row| output(16, Some(row))))
            .collect();
        let exports: Vec<_> = slots.iter().copied().map(Target::Color)
            .chain([Target::Depth, Target::Null])
            .map(|target| Export {
                site: (0, 0), target, values: [None; 4], compressed: false, done: false,
            })
            .collect();
        color_outputs(&stage, &outputs, &exports)
    }

    #[test]
    fn compact_and_direct_exports_for_every_target_mask() {
        for mask in 0u16..256 {
            // Deliberately reverse the signature and instruction order. Only the
            // hardware slot number and the logical target's row determine routing.
            let rows: Vec<u32> = (0..8).rev().filter(|r| mask & (1 << r) != 0).collect();
            let channels = rows.iter().fold(0, |m, r| m | (0x5 << (4 * r)));
            let count = rows.len();
            let dense: Vec<_> = (0..count as u8).rev().collect();
            let direct: Vec<_> = rows.iter().map(|&row| row as u8).collect();
            let compact_routes = routes(&rows, channels, &dense);
            let direct_routes = routes(&rows, channels, &direct);
            for (n, &row) in rows.iter().rev().enumerate() {
                assert_eq!(compact_routes[n], Some(count - n), "compact {mask:#x}");
                assert_eq!(direct_routes[row as usize], Some(count - n), "direct {mask:#x}");
            }
        }
    }

    #[test]
    fn ambiguous_exports_keep_direct_rows() {
        let rows = [0, 2, 4];
        for (mask, slots) in [(0xf0f0f, &[0, 2][..]), (0xf000f0f, &[0, 1, 2])] {
            let map = routes(&rows, mask, slots);
            assert_eq!(map, [Some(1), None, Some(2), None, Some(3), None, None, None]);
        }
        // A dual-source PS exposes two output semantics for one blended attachment.
        assert_eq!(&routes(&[0, 1], 0xf, &[0, 1])[..2], &[Some(1), Some(2)]);
    }

    #[test]
    fn repeated_exports_and_declared_but_disabled_rows() {
        let map = routes(&[0, 1, 2, 3, 4], 0xf0f0f, &[2, 0, 1, 2]);
        assert_eq!(&map[..3], &[Some(1), Some(3), Some(5)]);
    }
}

#[cfg(test)]
pub(crate) mod int_image_load_tests {
    use crate::native::{
        ComputeIo, HwStage, NativeProgram, ResourceType, RootParam, RootType, StageIo, UsedResource,
    };
    use crate::{io, ir, resource, structure};

    const S_ENDPGM: u32 = 0xBF81_0000;

    const fn s_mov_b32(sdst: u8, src0: u8) -> u32 {
        0xBE80_0000 | (sdst as u32) << 16 | 0x03 << 8 | src0 as u32
    }

    const fn s_load_dwordx4(dst: u8, base: u8) -> [u32; 2] {
        [
            0x3D << 26 | 0x02 << 18 | (dst as u32) << 6 | (base as u32 >> 1),
            125 << 25,
        ]
    }

    const fn s_load_dwordx8(dst: u8, base: u8) -> [u32; 2] {
        [
            0x3D << 26 | 0x03 << 18 | (dst as u32) << 6 | (base as u32 >> 1),
            125 << 25,
        ]
    }

    const fn vop1(op: u16, vdst: u8, src0: u16) -> u32 {
        0x7E00_0000 | (vdst as u32) << 17 | (op as u32) << 9 | (src0 as u32 & 0x1FF)
    }

    const fn vop2(op: u8, vdst: u8, vsrc1: u8, src0: u16) -> u32 {
        (op as u32) << 25 | (vdst as u32) << 17 | (vsrc1 as u32) << 9 | (src0 as u32 & 0x1FF)
    }

    const fn vop3(op: u16, vdst: u8, src0: u16, src1: u16, src2: u16) -> [u32; 2] {
        [
            0x35 << 26 | (op as u32 & 0x3FF) << 16 | vdst as u32,
            (src2 as u32 & 0x1FF) << 18 | (src1 as u32 & 0x1FF) << 9 | (src0 as u32 & 0x1FF),
        ]
    }

    const fn s_cmp_eq_u32(src0: u8, src1: u8) -> u32 {
        0xBF00_0000 | 0x06 << 16 | (src1 as u32) << 8 | src0 as u32
    }

    const fn s_cbranch_scc0(rel_dwords: i16) -> u32 {
        0xBF80_0000 | 0x04 << 16 | (rel_dwords as u16) as u32
    }

    const fn image_load_2d(vdata: u8, vaddr: u8, srsrc: u8, dmask: u8) -> [u32; 2] {
        [
            0x3C << 26 | (dmask as u32 & 0xF) << 8 | 1 << 3,
            ((srsrc as u32 >> 2) & 0x1F) << 16 | (vdata as u32) << 8 | vaddr as u32,
        ]
    }

    const fn image_load_mip_2d(vdata: u8, vaddr: u8, srsrc: u8, dmask: u8) -> [u32; 2] {
        [
            0x3C << 26 | 1 << 18 | (dmask as u32 & 0xF) << 8 | 1 << 3,
            ((srsrc as u32 >> 2) & 0x1F) << 16 | (vdata as u32) << 8 | vaddr as u32,
        ]
    }

    const fn buffer_store_dword(vdata: u8, srsrc: u8, byte_off: u16) -> [u32; 2] {
        [
            0x38 << 26 | 0x1C << 18 | (byte_off as u32 & 0xFFF),
            0x80 << 24 | ((srsrc as u32 >> 2) & 0x1F) << 16 | (vdata as u32) << 8,
        ]
    }

    fn emit_image_load_cs_with(load: [u32; 2], body: &[u32]) -> Vec<u8> {
        lower_image_load_cs_with(load, body).dxil
    }

    fn lower_image_load_cs_with(load: [u32; 2], body: &[u32]) -> super::Lowered {
        lower_image_cs_with(&[], load, body)
    }

    fn lower_image_cs_with(prelude: &[u32], image: [u32; 2], body: &[u32]) -> super::Lowered {
        // s0..s3: root constants -> v1..v4 (v1,v2 = 2D coords, v3 = mip/aux, v4 = aux2)
        // s4: UAV output table -> s[8:11]
        // s6: SRV image table  -> s[16:23]
        let mut words = vec![s_mov_b32(5, 0x80), s_mov_b32(7, 0x80)];
        words.extend_from_slice(&s_load_dwordx4(8, 4));
        words.extend_from_slice(&s_load_dwordx8(16, 6));
        for i in 0..4u8 {
            words.push(vop1(0x001, i + 1, i as u16));
        }
        words.extend_from_slice(prelude);
        words.extend_from_slice(&image);
        words.extend_from_slice(body);
        words.extend_from_slice(&buffer_store_dword(0, 8, 0));
        words.push(S_ENDPGM);

        let native = NativeProgram {
            stage: HwStage::Cs,
            wave64: false,
            vgprs: 8,
            layout: vec![
                RootParam {
                    root: RootType::Constants,
                    table_offset_dwords: 0,
                    sgprs: 4,
                    base_register: 0,
                    user_data: 0,
                    slot: 0,
                },
                RootParam {
                    root: RootType::Table,
                    table_offset_dwords: 0,
                    sgprs: 1,
                    base_register: 0,
                    user_data: 4,
                    slot: 1,
                },
                RootParam {
                    root: RootType::Table,
                    table_offset_dwords: 0,
                    sgprs: 1,
                    base_register: 0,
                    user_data: 6,
                    slot: 2,
                },
            ],
            used: vec![
                UsedResource {
                    kind: ResourceType::Uav,
                    root: RootType::Table,
                    table_offset_dwords: 0,
                    lower_bound: 0,
                    stride: 0,
                    dwords: 4,
                    user_data: 4,
                    slot: 1,
                },
                UsedResource {
                    kind: ResourceType::Srv,
                    root: RootType::Table,
                    table_offset_dwords: 0,
                    lower_bound: 0,
                    stride: 0,
                    dwords: 8,
                    user_data: 6,
                    slot: 2,
                },
            ],
            io: StageIo::Cs(ComputeIo {
                rsrc2: 7 << 1,
                threads: [1, 1, 1],
            }),
            code: words.iter().flat_map(|w| w.to_le_bytes()).collect(),
        };
        let p = ir::build(&native.code, native.wave64, native.vgprs).expect("ir::build");
        let st = structure::structure(&p).expect("structure");
        let res = resource::track(&p, &native.layout, native.stage, Some(&st))
            .expect("resource::track");
        let stage_io = io::raise(&p, &native).expect("io::raise");
        super::lower(&super::Parts {
            native: &native,
            p: &p,
            st: &st,
            io: &stage_io,
            res: &res,
            inputs: Vec::new(),
            outputs: Vec::new(),
            prims: Vec::new(),
            mesh_stride: 0,
        })
        .expect("lower")
    }

    /// An `image_sample_lz` (2D) through an immediate sampler is lowered with one division per
    /// spatial coordinate (the move toward the texel after an edge) only in a program
    /// `by_hash::ROUNDED_POINT_SAMPLES` names and only when the sampler rounds its point samples,
    /// so on any host, without a GPU.
    #[test]
    fn only_rounding_point_samplers_move_both_coordinates() {
        use super::super::by_hash::{Lowering, enter_lowering};

        let divisions = |listed: bool, word0, word2| {
            let lowering = Lowering { rounded_points: listed, ..Lowering::default() };
            let _lowering = enter_lowering(lowering);
            let mut sampler = Vec::new();
            for (reg, word) in [(24, word0), (25, 0), (26, word2), (27, 0)] {
                sampler.extend([s_mov_b32(reg, 0xFF), word]);
            }
            // image_sample_lz v5, v[1:2], s[16:23], s[24:27] dmask:0x1
            let sample = [0x3C << 26 | 0x27 << 18 | 1 << 8 | 1 << 3, 6 << 21 | 4 << 16 | 5 << 8 | 1];
            let lowered = lower_image_cs_with(&sampler, sample, &[vop1(0x001, 0, 256 + 5)]);
            let mut count = 0;
            dxil_records(&lowered.dxil, |block, code, operands| {
                // LLVM function block, BINOP record, fdiv of a spatial coordinate.
                if block == Some(12) && code == 2 && operands.get(2) == Some(&4) {
                    count += 1;
                }
            });
            count
        };
        let clamp = 2 | 2 << 3 | 2 << 6;
        assert_eq!(divisions(true, clamp, 0), 2);
        assert_eq!(divisions(false, clamp, 0), 0, "program not listed");
        assert_eq!(divisions(true, clamp | 1 << 27, 0), 0, "truncating sampler");
        assert_eq!(divisions(true, clamp, 1 << 20), 0, "linear magnification");
        assert_eq!(divisions(true, clamp, 1 << 22), 0, "linear minification");
        assert_eq!(divisions(true, clamp, 2 << 26), 0, "linear mip filter");
    }

    /// The program's user data and DXIL, lowered with user-data rows adding the host's zero
    /// (`wanted`) or not.
    fn lower_with_user_zero(wanted: bool) -> (Vec<super::UserData>, Vec<u8>) {
        super::TEST_USER_ZERO.set(Some(wanted));
        let lowered = lower_image_load_cs_with(image_load_2d(5, 1, 16, 1), &[vop1(0x006, 0, 256 + 5)]);
        super::TEST_USER_ZERO.set(None);
        (lowered.user_data, lowered.dxil)
    }

    #[test]
    fn user_data_rows_add_the_host_zero() {
        // When wanted, every user-data read adds the host's zero dword to its row (`USER_ZERO`,
        // #433): the program reads several user-data dwords and asks for the zero once.
        let zero = RootType::Other(crate::emit::USER_ZERO);
        let (user_data, _) = lower_with_user_zero(true);
        assert_eq!(user_data.iter().filter(|u| u.root == zero).count(), 1, "{user_data:?}");
        assert!(user_data.iter().any(|u| u.root != zero), "{user_data:?}");
        // Otherwise the translation is the one without it: no zero dword, the same DXIL as
        // with the host's own choice for a compute program (never wanted).
        let (user_data, dxil) = lower_with_user_zero(false);
        assert!(user_data.iter().all(|u| u.root != zero), "{user_data:?}");
        assert_eq!(dxil, emit_image_load_cs_with(image_load_2d(5, 1, 16, 1), &[vop1(0x006, 0, 256 + 5)]));
    }

    /// A pixel program that reads its four root constants (user data 0 to 3, `s0..s3`) and
    /// writes them to its target, lowered on a host that is NVIDIA's (`nvidia`) or not: the
    /// stage and vendor go through [`super::user_zero_wanted`] as on a real host.
    fn lower_user_data_ps(nvidia: bool) -> super::Lowered {
        // v_mov_b32 v4..v7, s0..s3; exp mrt0 v4, v5, v6, v7 done vm
        let mut words: Vec<u32> = (0..4u8).map(|i| vop1(0x001, 4 + i, i as u16)).collect();
        words.extend_from_slice(&[0xF800_180F, 0x0706_0504, S_ENDPGM]);
        let native = NativeProgram {
            stage: HwStage::Ps,
            wave64: false,
            vgprs: 8,
            layout: vec![RootParam {
                root: RootType::Constants,
                table_offset_dwords: 0,
                sgprs: 4,
                base_register: 0,
                user_data: 0,
                slot: 0,
            }],
            used: Vec::new(),
            io: StageIo::Ps {
                inputs: Vec::new(),
                input_addr: 0,
                db_shader_control: 0,
                cb_shader_mask: 0xf,
                patches: Vec::new(),
            },
            code: words.iter().flat_map(|w| w.to_le_bytes()).collect(),
        };
        let p = ir::build(&native.code, native.wave64, native.vgprs).expect("ir::build");
        let st = structure::structure(&p).expect("structure");
        let res = resource::track(&p, &native.layout, native.stage, Some(&st))
            .expect("resource::track");
        let stage_io = io::raise(&p, &native).expect("io::raise");
        let target = super::SigElement {
            name: "SV_Target".into(),
            index: 0,
            kind: 16,
            comp: 9,
            interp: 0,
            row: Some(0),
            col: 0,
            cols: 4,
            usage: 15,
            half: false,
        };
        super::TEST_HOST_NVIDIA.set(Some(nvidia));
        let lowered = super::lower(&super::Parts {
            native: &native,
            p: &p,
            st: &st,
            io: &stage_io,
            res: &res,
            inputs: Vec::new(),
            outputs: vec![target],
            prims: Vec::new(),
            mesh_stride: 0,
        });
        super::TEST_HOST_NVIDIA.set(None);
        lowered.expect("lower")
    }

    /// The user-data reads of `l` (its loads but the zero's own), as (row, whether the row is
    /// `row + USER_ZERO`), checking that every added value is the same one (the zero, loaded
    /// once, at a constant row).
    fn user_reads(l: &super::Lowered) -> Vec<(i64, bool)> {
        let added: std::collections::BTreeSet<_> = l.user_rows.iter().filter_map(|&(_, z)| z).collect();
        assert!(added.len() <= 1, "one zero, added to each row: {:?}", l.user_rows);
        let zero_loads = l.user_rows.iter().filter(|&&(_, z)| z.is_none()).count();
        let mut reads: Vec<_> = l.user_rows.iter().map(|&(row, z)| (row, z.is_some())).collect();
        if !added.is_empty() {
            assert!(zero_loads >= 1, "{:?}", l.user_rows);
            // The zero's own load is the one at a constant row (and only that one).
            assert_eq!(zero_loads, 1, "a read left at its constant row: {:?}", l.user_rows);
            reads.retain(|&(_, adds)| adds);
        }
        reads
    }

    #[test]
    fn each_user_data_row_adds_the_host_zero() {
        // The rows themselves, not only the zero dword being asked for: with the zero wanted,
        // every user-data read of the lowered IR loads at `row + USER_ZERO`, and none does
        // without it. Without the `add` the reads would stay at the constant rows the driver
        // can see (#433). (The IR is checked before its clean-up, which folds `0 + zero` and
        // merges equal loads, so the emitted DXIL no longer shows one `add` per read.)
        let load = |wanted| {
            super::TEST_USER_ZERO.set(Some(wanted));
            let lowered = lower_image_load_cs_with(image_load_2d(5, 1, 16, 1), &[vop1(0x006, 0, 256 + 5)]);
            super::TEST_USER_ZERO.set(None);
            lowered
        };
        let (on, off) = (load(true), load(false));
        let (on, off) = (user_reads(&on), user_reads(&off));
        let rows = |r: &[(i64, bool)]| r.iter().map(|&(row, _)| row).collect::<Vec<_>>();
        assert!(rows(&on).iter().collect::<std::collections::BTreeSet<_>>().len() >= 2, "reads on more than one row: {on:?}");
        assert!(on.iter().all(|&(_, adds)| adds), "{on:?}");
        assert_eq!(rows(&on), rows(&off));
        assert!(off.iter().all(|&(_, adds)| !adds), "{off:?}");
    }

    #[test]
    fn an_nvidia_pixel_program_adds_the_host_zero_to_each_row() {
        // A graphics stage through the real predicate: on an NVIDIA host the pixel program
        // asks for the zero once and loads each of its four root constants at `row + zero`;
        // on another host it is translated as before, with no zero and no `add`.
        let zero = RootType::Other(crate::emit::USER_ZERO);
        let (nv, other) = (lower_user_data_ps(true), lower_user_data_ps(false));
        assert_eq!(nv.user_data.iter().filter(|u| u.root == zero).count(), 1, "{:?}", nv.user_data);
        assert_eq!(user_reads(&nv), [(0, true); 4], "{:?}", nv.user_rows);
        assert!(other.user_data.iter().all(|u| u.root != zero), "{:?}", other.user_data);
        assert_eq!(user_reads(&other), [(0, false); 4], "{:?}", other.user_rows);
        // The vendor alone does not turn it on for compute: the same NVIDIA predicate leaves
        // a compute program as it was.
        super::TEST_HOST_NVIDIA.set(Some(true));
        let cs = lower_image_load_cs_with(image_load_2d(5, 1, 16, 1), &[vop1(0x006, 0, 256 + 5)]);
        super::TEST_HOST_NVIDIA.set(None);
        assert!(cs.user_data.iter().all(|u| u.root != zero), "{:?}", cs.user_data);
        assert!(cs.user_rows.iter().all(|&(_, z)| z.is_none()), "{:?}", cs.user_rows);
    }

    #[test]
    fn user_zero_is_for_nvidia_graphics_stages_only() {
        for (nvidia, stage, wanted) in [
            (true, HwStage::Ps, true),
            (true, HwStage::Ms, true),
            (true, HwStage::Vs, true),
            (true, HwStage::Cs, false),
            (false, HwStage::Ps, false),
            (false, HwStage::Ms, false),
            (false, HwStage::Cs, false),
        ] {
            assert_eq!(super::user_zero_for(nvidia, stage), wanted, "nvidia {nvidia}, {stage:?}");
        }
    }

    #[test]
    fn ps_keep_waterfall_override_table() {
        for (default, override_val, expected) in [
            (false, None, false),
            (true, None, true),
            (false, Some(""), false),
            (true, Some(""), true),
            (false, Some("invalid"), false),
            (true, Some("invalid"), true),
            (false, Some("1"), true),
            (false, Some("true"), true),
            (false, Some("ON"), true),
            (true, Some("0"), false),
            (true, Some("false"), false),
            (true, Some("OFF"), false),
            (true, Some(" 0 "), false),
            (false, Some(" 1 "), true),
        ] {
            assert_eq!(
                super::ps_keep_waterfall_for(default, override_val),
                expected,
                "default={default} override={override_val:?}"
            );
        }
    }

    #[test]
    fn ps_keep_waterfall_keeps_offset_loop_in_pixel_only() {
        struct ResetGuard;
        impl Drop for ResetGuard {
            fn drop(&mut self) {
                super::TEST_PS_KEEP_WATERFALL.set(None);
            }
        }
        let _guard = ResetGuard;

        const VCC_LO: u8 = 106;
        const EXEC_LO: u8 = 126;
        let s_load_dwordx8_soffset = |dst: u8, base: u8, soffset: u8| -> [u32; 2] {
            [
                0x3D << 26 | 0x03 << 18 | (dst as u32) << 6 | (base as u32 >> 1),
                (soffset as u32) << 25,
            ]
        };
        let v_cmp_eq_u32 = |src0: u16, vsrc1: u8| -> u32 {
            0x7C00_0000 | (0xC2 << 17) | ((vsrc1 as u32) << 9) | (src0 as u32 & 0x1FF)
        };
        let s_and_saveexec_b32 = |sdst: u8, src0: u8| -> u32 {
            0xBE80_0000 | ((sdst as u32) << 16) | (0x3C << 8) | (src0 as u32)
        };
        let s_xor_b32 = |sdst: u8, src0: u8, src1: u8| -> u32 {
            0x8000_0000 | (0x12 << 23) | ((sdst as u32) << 16) | ((src1 as u32) << 8) | (src0 as u32)
        };
        let s_cbranch_execnz = |rel_dwords: i16| -> u32 {
            0xBF80_0000 | (9 << 16) | (rel_dwords as u16) as u32
        };

        let run = |stage: HwStage, keep: bool| -> (resource::Resources, super::Lowered, Vec<(bool, bool)>) {
            let mut words = vec![s_mov_b32(1, 0x80)];
            if stage == HwStage::Cs {
                words.push(s_mov_b32(5, 0x80));
                words.extend_from_slice(&s_load_dwordx4(8, 4));
            }
            // Per-lane descriptor byte offset in v1 (lane_id * 32) and 2D coords in v2, v3.
            words.extend_from_slice(&vop3(0x365, 0, 193, 128, 0)); // v_mbcnt_lo_u32_b32 v0, -1, 0
            words.push(vop2(0x1A, 1, 0, 128 + 5)); // v_lshlrev_b32 v1, 5, v0
            words.push(vop1(0x001, 2, 128)); // v_mov_b32 v2, 0
            words.push(vop1(0x001, 3, 128)); // v_mov_b32 v3, 0
            words.push(s_mov_b32(20, EXEC_LO)); // save EXEC

            let loop_start = words.len();
            words.push(vop1(0x002, 22, 256 + 1)); // v_readfirstlane_b32 s22, v1
            words.push(v_cmp_eq_u32(22, 1)); // v_cmp_eq_u32 vcc_lo, s22, v1
            words.push(s_and_saveexec_b32(21, VCC_LO)); // s_and_saveexec_b32 s21, vcc_lo
            words.extend_from_slice(&s_load_dwordx8_soffset(12, 0, 22));
            words.extend_from_slice(&image_load_2d(4, 2, 12, 0xF));
            words.push(s_xor_b32(EXEC_LO, EXEC_LO, 21));
            let rel = -((words.len() + 1 - loop_start) as i16);
            words.push(s_cbranch_execnz(rel));

            words.push(s_mov_b32(EXEC_LO, 20)); // restore EXEC
            let (layout, used, io, outputs) = if stage == HwStage::Ps {
                words.extend_from_slice(&[0xF800_180F, 0x0706_0504, S_ENDPGM]);
                let target = super::SigElement {
                    name: "SV_Target".into(),
                    index: 0,
                    kind: 16,
                    comp: 9,
                    interp: 0,
                    row: Some(0),
                    col: 0,
                    cols: 4,
                    usage: 15,
                    half: false,
                };
                (
                    vec![RootParam {
                        root: RootType::Table,
                        table_offset_dwords: 0,
                        sgprs: 1,
                        base_register: 0,
                        user_data: 0,
                        slot: 0,
                    }],
                    vec![UsedResource {
                        kind: ResourceType::Srv,
                        root: RootType::Table,
                        table_offset_dwords: 0,
                        lower_bound: 0,
                        stride: 0,
                        dwords: 8,
                        user_data: 0,
                        slot: 0,
                    }],
                    StageIo::Ps {
                        inputs: Vec::new(),
                        input_addr: 0,
                        db_shader_control: 0,
                        cb_shader_mask: 0xf,
                        patches: Vec::new(),
                    },
                    vec![target],
                )
            } else {
                words.extend_from_slice(&buffer_store_dword(4, 8, 0));
                words.push(S_ENDPGM);
                (
                    vec![
                        RootParam {
                            root: RootType::Table,
                            table_offset_dwords: 0,
                            sgprs: 1,
                            base_register: 0,
                            user_data: 0,
                            slot: 0,
                        },
                        RootParam {
                            root: RootType::Table,
                            table_offset_dwords: 0,
                            sgprs: 1,
                            base_register: 0,
                            user_data: 4,
                            slot: 1,
                        },
                    ],
                    vec![
                        UsedResource {
                            kind: ResourceType::Srv,
                            root: RootType::Table,
                            table_offset_dwords: 0,
                            lower_bound: 0,
                            stride: 0,
                            dwords: 8,
                            user_data: 0,
                            slot: 0,
                        },
                        UsedResource {
                            kind: ResourceType::Uav,
                            root: RootType::Table,
                            table_offset_dwords: 0,
                            lower_bound: 0,
                            stride: 0,
                            dwords: 4,
                            user_data: 4,
                            slot: 1,
                        },
                    ],
                    StageIo::Cs(ComputeIo {
                        rsrc2: 7 << 1,
                        threads: [32, 1, 1],
                    }),
                    Vec::new(),
                )
            };

            let native = NativeProgram {
                stage,
                wave64: false,
                vgprs: 8,
                layout,
                used,
                io,
                code: words.iter().flat_map(|w| w.to_le_bytes()).collect(),
            };
            super::TEST_PS_KEEP_WATERFALL.set(Some(keep));
            let p = ir::build(&native.code, native.wave64, native.vgprs).expect("ir::build");
            let st = structure::structure(&p).expect("structure");
            let res = resource::track(&p, &native.layout, native.stage, Some(&st))
                .expect("resource::track");
            let stage_io = io::raise(&p, &native).expect("io::raise");
            super::super::shader::HEAP_HANDLES.with(|h| h.borrow_mut().clear());
            let lowered = super::lower(&super::Parts {
                native: &native,
                p: &p,
                st: &st,
                io: &stage_io,
                res: &res,
                inputs: Vec::new(),
                outputs,
                prims: Vec::new(),
                mesh_stride: 0,
            })
            .expect("lower");
            let handles = super::super::shader::HEAP_HANDLES.with(|h| h.borrow().clone());
            super::TEST_PS_KEEP_WATERFALL.set(None);
            (res, lowered, handles)
        };

        // Pixel shader, flag OFF: offset waterfall is collapsed and emits nonUniform=true.
        let (ps_off_res, ps_off_low, ps_off_handles) = run(HwStage::Ps, false);
        assert!(!ps_off_res.waterfall.loads.is_empty(), "expected collapsed PS waterfall loads with flag OFF");
        assert!(!ps_off_res.waterfall.compares.is_empty(), "expected collapsed PS waterfall compares with flag OFF");
        assert!(
            ps_off_handles.iter().any(|&(_, non_uniform)| non_uniform),
            "expected nonUniform=true heap handle with flag OFF, got {ps_off_handles:?}"
        );

        // Pixel shader, flag ON: offset waterfall loop is kept and heap handle stays uniform.
        let (ps_on_res, ps_on_low, ps_on_handles) = run(HwStage::Ps, true);
        assert!(ps_on_res.waterfall.loads.is_empty(), "expected PS offset waterfall loads kept with flag ON");
        assert!(ps_on_res.waterfall.compares.is_empty(), "expected PS offset waterfall compares kept with flag ON");
        assert!(
            !ps_on_handles.is_empty() && ps_on_handles.iter().all(|&(_, non_uniform)| !non_uniform),
            "expected all uniform heap handles with flag ON, got {ps_on_handles:?}"
        );
        assert_ne!(ps_off_low.dxil, ps_on_low.dxil, "flag OFF and ON should emit distinct DXIL");

        // Compute shader, flag ON: unaffected, still collapses the offset waterfall.
        let (cs_on_res, cs_on_low, cs_on_handles) = run(HwStage::Cs, true);
        assert!(!cs_on_res.waterfall.loads.is_empty(), "expected CS waterfall still collapsed with flag ON");
        assert!(
            cs_on_handles.iter().any(|&(_, non_uniform)| non_uniform),
            "expected CS heap handle to remain nonUniform=true with flag ON, got {cs_on_handles:?}"
        );

        if let Ok(mut v) = super::super::validator::Validator::load(
            super::super::validator::Validator::default_path().as_deref(),
        ) {
            let mut copy = ps_off_low.dxil.clone();
            v.validate(&mut copy).expect("PS flag OFF DXIL validation failed");
            let mut copy = ps_on_low.dxil.clone();
            v.validate(&mut copy).expect("PS flag ON DXIL validation failed");
            let mut copy = cs_on_low.dxil.clone();
            v.validate(&mut copy).expect("CS flag ON DXIL validation failed");
        }
    }

    fn emit_image_load_cs(body: &[u32]) -> Vec<u8> {
        emit_image_load_cs_with(image_load_2d(5, 1, 16, 1), body)
    }

    const fn hwreg(id: u32, offset: u32, width: u32) -> u32 {
        id | offset << 6 | (width - 1) << 11
    }

    const fn set_mode(offset: u32, width: u32, value: u32) -> [u32; 2] {
        [0xBA80_0000 | hwreg(1, offset, width), value]
    }

    fn med3_modes(words: &[u32]) -> Vec<super::FloatMode> {
        let code: Vec<_> = words.iter().flat_map(|w| w.to_le_bytes()).collect();
        let program = ir::build(&code, false, 8).unwrap();
        let entry = super::float_modes(&program);
        let mut result = Vec::new();
        for (b, block) in program.blocks.iter().enumerate() {
            let mut mode = entry[b];
            for inst in &block.insts {
                if inst.name() == "v_med3_f32" {
                    result.push(mode);
                }
                mode = mode.after(inst);
            }
        }
        result
    }

    #[test]
    fn ieee_mode_and_half_rounding_follow_explicit_cfg_writes_independently() {
        use super::{FloatMode, IeeeMode};

        let med = vop3(0x157, 0, 257, 258, 259);
        let mut linear = med.to_vec();
        for writes in [
            set_mode(9, 1, 1),
            set_mode(2, 1, 1), // only half of the FP16 field
            [0xBFA4_000C, 0xBF80_0007], // s_round_mode 12; s_nop 7
            set_mode(4, 5, 0), // stops just before IEEE
            set_mode(8, 2, 0), // includes IEEE, leaves rounding alone
            set_mode(2, 8, 0x83), // both tracked fields
            [0xB980_0000 | hwreg(1, 9, 1), 0xBF80_0007], // MODE.IEEE from s0
        ] {
            linear.extend_from_slice(&writes);
            linear.extend_from_slice(&med);
        }
        linear.push(S_ENDPGM);
        let state = |round16, ieee| FloatMode { round16, ieee };
        let enabled = state(Some(0), IeeeMode::Fixed(true));
        let both = state(Some(3), IeeeMode::Fixed(true));
        assert_eq!(
            med3_modes(&linear),
            [FloatMode::INITIAL, enabled, state(None, IeeeMode::Fixed(true)), both, both,
                state(Some(3), IeeeMode::Fixed(false)), both, state(Some(3), IeeeMode::Runtime)]
        );

        let join = |right: [u32; 2]| {
            let left = set_mode(2, 8, 0x83);
            let words = [s_cmp_eq_u32(0, 0x80), s_cbranch_scc0(3), left[0], left[1],
                0xBF82_0002, right[0], right[1], med[0], med[1], S_ENDPGM];
            med3_modes(&words)
        };
        assert_eq!(join(set_mode(2, 8, 0x83)), [both]);
        assert_eq!(join(set_mode(2, 8, 0x03)), [state(Some(3), IeeeMode::Runtime)]);
        assert_eq!(join(set_mode(2, 8, 0x80)), [state(None, IeeeMode::Fixed(true))]);
        assert_eq!(join([0xB980_0000 | hwreg(1, 2, 8), 0xBF80_0007]), [state(None, IeeeMode::Runtime)]);
        assert_eq!(join([0xBF80_0007; 2]), [FloatMode::default()]);
    }

    #[test]
    fn ieee_mode_survives_a_live_exec_skip() {
        use crate::ir::Reg::ModeIeee;

        // execz selects the original value or the SGPR-derived value for
        // the whole wave. Both MED3 and s_getreg consume that same join.
        let mode = hwreg(1, 9, 1);
        let code = [
            0xBA80_0000 | mode, 0, // s_setreg_imm32_b32 MODE.IEEE, 0
            0x7D88_0000, // v_cmp_gt_u32 vcc, s0, v0
            0xBE8C_246A, // s_and_saveexec_b64 s[12:13], vcc
            0xBF88_0002, // s_cbranch_execz restore
            0xB983_0000 | mode, // s_setreg_b32 MODE.IEEE, s3
            0xBF80_0007, // s_nop 7
            0xBEFE_040C, // restore: s_mov_b64 exec, s[12:13]
            vop3(0x157, 0, 257, 258, 259)[0],
            vop3(0x157, 0, 257, 258, 259)[1],
            0xB906_0000 | mode, // s_getreg_b32 s6, MODE.IEEE
            S_ENDPGM,
        ];
        let bytes: Vec<u8> = code.iter().flat_map(|w| w.to_le_bytes()).collect();
        let program = ir::build(&bytes, true, 8).unwrap();
        let join = program.blocks.last().unwrap();
        let mode = join.phis.iter().find(|phi| phi.reg == ModeIeee).unwrap();
        assert_eq!(mode.args.len(), 2);
        for name in ["v_med3_f32", "s_getreg_b32"] {
            let read = join.insts.iter().find(|inst| inst.name() == name).unwrap();
            assert_eq!(read.read(ModeIeee), Some(mode.value));
        }
        assert!(ir::without_skips(&program, true).is_none());
    }

    #[test]
    fn explicit_ieee_med3_keeps_operand_order_with_constant_bounds() {
        let emit = |prefix: &[u32], operands: [u32; 2]| {
            let mut body = prefix.to_vec();
            body.extend_from_slice(&operands);
            emit_image_load_cs(&body)
        };
        let previous = super::set_test_host_float_bits(Some(4));
        for operands in [vop3(0x157, 0, 257, 258, 259), vop3(0x157, 0, 243, 242, 257)] {
            let untouched = emit(&[], operands);
            assert_eq!(untouched, emit(&set_mode(9, 1, 0), operands));
            let enabled = emit(&set_mode(9, 1, 1), operands);
            assert_ne!(untouched, enabled);
            assert_eq!(enabled, emit(&set_mode(8, 2, 2), operands));
        }
        let dynamic = vop3(0x157, 0, 257, 258, 259);
        let scaled = [dynamic[0], dynamic[1] | 1 << 27];
        let clamped = [dynamic[0] | 1 << 15, dynamic[1]];
        let clamped_scaled = [clamped[0], scaled[1]];
        let enabled = set_mode(9, 1, 1);
        assert_ne!(emit(&[], dynamic), emit(&[], scaled));
        assert_eq!(emit(&enabled, dynamic), emit(&enabled, scaled));
        assert_ne!(emit(&enabled, dynamic), emit(&enabled, clamped));
        assert_eq!(emit(&enabled, clamped), emit(&enabled, clamped_scaled));
        super::set_test_host_float_bits(previous);
    }

    /// Calls `record` with the enclosing block's id, the code and the operands of
    /// every record of a DXIL bitcode stream produced by `emit::bitcode::Module`
    /// (unabbreviated LLVM 3.7 records).
    pub(in crate::emit) fn dxil_records(
        dxil: &[u8],
        mut record: impl FnMut(Option<u64>, u64, &[u64]),
    ) {
        // Bitcode begins at the `BC\xc0\xde` magic inside the DXIL part.
        let start = dxil
            .windows(4)
            .position(|w| w == b"BC\xc0\xde")
            .expect("BC magic in DXIL");
        let bc = &dxil[start + 4..];
        struct Bits<'a> {
            data: &'a [u8],
            pos: usize,
        }
        impl Bits<'_> {
            fn read(&mut self, n: usize) -> u64 {
                let mut v = 0u64;
                for i in 0..n {
                    let byte = self.data[self.pos / 8];
                    let bit = (byte >> (self.pos % 8)) & 1;
                    v |= u64::from(bit) << i;
                    self.pos += 1;
                }
                v
            }
            fn vbr(&mut self, width: usize) -> u64 {
                let mask = (1u64 << (width - 1)) - 1;
                let mut v = 0u64;
                let mut shift = 0;
                loop {
                    let chunk = self.read(width);
                    v |= (chunk & mask) << shift;
                    if chunk >> (width - 1) == 0 {
                        return v;
                    }
                    shift += width - 1;
                }
            }
            fn align32(&mut self) {
                let rem = self.pos % 32;
                if rem != 0 {
                    self.pos += 32 - rem;
                }
            }
        }
        let mut b = Bits { data: bc, pos: 0 };
        let mut stack: Vec<(u64, usize)> = Vec::new();
        while b.pos + 2 <= bc.len() * 8 {
            let width = stack.last().map_or(2, |s| s.1);
            let abbrev = b.read(width);
            match abbrev {
                0 => {
                    b.align32();
                    if stack.pop().is_none() {
                        break;
                    }
                }
                1 => {
                    let id = b.vbr(8);
                    let new_width = b.vbr(4) as usize;
                    b.align32();
                    let _len_words = b.read(32);
                    stack.push((id, new_width));
                }
                3 => {
                    let code = b.vbr(6);
                    let n = b.vbr(6) as usize;
                    let mut ops = Vec::with_capacity(n);
                    for _ in 0..n {
                        ops.push(b.vbr(6));
                    }
                    record(stack.last().map(|s| s.0), code, &ops);
                }
                _ => break,
            }
        }
    }

    /// Binary operations in the emitted function (FUNCTION_BLOCK `INST_BINOP` records): the
    /// reciprocal correction ([`super::Lower::rcp_rounded`]) adds about twenty (its compares,
    /// casts and selects are other records).
    fn binops(dxil: &[u8]) -> usize {
        let mut n = 0;
        dxil_records(dxil, |blk, code, _| n += usize::from(blk == Some(12) && code == 2));
        n
    }

    #[test]
    fn a_reciprocal_is_corrected_only_where_a_rounding_reads_it_soon() {
        const V: u16 = 256;
        let rcp = |op| vop1(op, 6, V + 1); // v6 = rcp(v1)
        let mul = vop2(0x08, 6, 2, V + 6); // v6 = v6 * v2
        let ceil = vop1(0x22, 0, V + 6); // v0 = ceil(v6)
        let mov = vop1(0x01, 0, V + 6); // v0 = v6
        let ceiled = binops(&emit_image_load_cs(&[rcp(0x2A), mul, ceil]));
        let plain = binops(&emit_image_load_cs(&[rcp(0x2A), mul, mov]));
        let far = binops(&emit_image_load_cs(&[rcp(0x2A), mul, mul, ceil]));
        let iflag = binops(&emit_image_load_cs(&[rcp(0x2B), mul, ceil]));
        // v6 = v6 * v2 + 0.5 (the literal follows the instruction)
        let mk = vop2(0x21, 6, 2, V + 6);
        let madak = binops(&emit_image_load_cs(&[rcp(0x2A), mk, 0x3F00_0000, ceil]));
        let madak_plain = binops(&emit_image_load_cs(&[rcp(0x2A), mk, 0x3F00_0000, mov]));
        // vcc = v1 > v2; v6 = vcc ? v7 : v6 around the multiply: the shape at the bug site
        let cmp = 0x7C00_0000 | 0x04 << 17 | 2 << 9 | (V + 1) as u32;
        let sel = vop2(0x01, 6, 7, V + 6);
        let selected = binops(&emit_image_load_cs(&[cmp, rcp(0x2A), sel, mul, sel, ceil]));
        let sel_plain = binops(&emit_image_load_cs(&[cmp, rcp(0x2A), sel, mul, sel, mov]));
        // The correction's own binary operations: the estimate and the check.
        const CORRECTION: usize = 21;
        assert_eq!(ceiled - plain, CORRECTION, "ceil(x * rcp(y)): {ceiled} vs {plain} binops");
        assert_eq!(selected - sel_plain, CORRECTION, "rcp, select, mul, select, ceil");
        assert!(far <= plain + 2, "two multiplies before the ceil: {far} vs {plain}");
        assert!(iflag <= plain + 2, "v_rcp_iflag_f32: {iflag} vs {plain}");
        let k = madak - madak_plain;
        assert_eq!(k, CORRECTION, "ceil(x * rcp(y) + k): {madak} vs {madak_plain}");
    }

    /// Extract symbol and named-struct strings from a DXIL bitcode stream
    /// ([`dxil_records`]).
    pub(crate) fn dxil_names(dxil: &[u8]) -> Vec<String> {
        let mut names = Vec::new();
        dxil_records(dxil, |blk, code, ops| {
            if blk == Some(14) && code == 1 && ops.len() > 1 {
                // VALUE_SYMTAB_BLOCK: [val_id, chars...]
                let s: String = ops[1..].iter().map(|&c| c as u8 as char).collect();
                names.push(s);
            } else if blk == Some(17) && code == 19 && !ops.is_empty() {
                // TYPE_BLOCK STRUCT_NAME: [chars...]
                let s: String = ops.iter().map(|&c| c as u8 as char).collect();
                names.push(s);
            }
        });
        names
    }

    /// The `and` instructions of the emitted function.
    fn dxil_ands(dxil: &[u8]) -> usize {
        let mut ands = 0;
        dxil_records(dxil, |blk, code, ops| {
            // FUNCTION_BLOCK INST_BINOP: [lhs, rhs, opcode(, flags)], opcode 10 = and
            if blk == Some(12) && code == 2 && ops.get(2) == Some(&10) {
                ands += 1;
            }
        });
        ands
    }

    /// A pixel program that writes its lane's own number to its target, as a
    /// console wave of 32 or of 64 lanes: the count of all lanes below this one
    /// in the wave's low half (`lo`), in its high half (`hi`), or in both, which
    /// is how the number of a lane of a 64-lane wave is taken.
    fn emit_lane_number_ps(wave64: bool, lo: bool, hi: bool) -> Vec<u8> {
        // (v_mbcnt_lo_u32_b32 v4, -1, 0;) (v_mbcnt_hi_u32_b32 v4, -1, 0 or v4;)
        // v_cvt_f32_u32 v4, v4; exp mrt0 v4, v4, v4, v4 done vm
        let mut words = Vec::new();
        if lo {
            words.extend_from_slice(&vop3(0x365, 4, 193, 128, 128));
        }
        if hi {
            words.extend_from_slice(&vop3(0x366, 4, 193, if lo { 256 + 4 } else { 128 }, 128));
        }
        words.extend_from_slice(&[vop1(0x006, 4, 256 + 4), 0xF800_180F, 0x0404_0404, S_ENDPGM]);
        pixel_test(&words, wave64, Vec::new(), |parts| super::lower(parts).expect("lower").dxil)
    }

    fn pixel_test<T>(
        words: &[u32],
        wave64: bool,
        layout: Vec<RootParam>,
        emit: impl FnOnce(&super::Parts) -> T,
    ) -> T {
        let native = NativeProgram {
            stage: HwStage::Ps,
            wave64,
            vgprs: 8,
            layout,
            used: Vec::new(),
            io: StageIo::Ps {
                inputs: Vec::new(),
                input_addr: 0,
                db_shader_control: 0,
                cb_shader_mask: 0xf,
                patches: Vec::new(),
            },
            code: words.iter().flat_map(|w| w.to_le_bytes()).collect(),
        };
        let p = ir::build(&native.code, native.wave64, native.vgprs).expect("ir::build");
        let st = structure::structure(&p).expect("structure");
        let res = resource::track(&p, &native.layout, native.stage, Some(&st))
            .expect("resource::track");
        let stage_io = io::raise(&p, &native).expect("io::raise");
        let target = super::SigElement {
            name: "SV_Target".into(),
            index: 0,
            kind: 16,
            comp: 9,
            interp: 0,
            row: Some(0),
            col: 0,
            cols: 4,
            usage: 15,
            half: false,
        };
        emit(&super::Parts {
            native: &native,
            p: &p,
            st: &st,
            io: &stage_io,
            res: &res,
            inputs: Vec::new(),
            outputs: vec![target],
            prims: Vec::new(),
            mesh_stride: 0,
        })
    }

    #[test]
    fn ieee_mode_in_one_pixel_branch_requires_wave_control() {
        use super::{Fixed, IeeeMode};

        const WAIT: u32 = 0xBF80_0007; // s_nop 7
        let [set_ieee, _] = set_mode(9, 1, 0);
        let ieee_off = [set_ieee, 0, WAIT];
        for wave64 in [false, true] {
            let lower = |prefix: &[u32], arm: [u32; 3], read_mode: bool, expected: IeeeMode| {
                let mut words = prefix.to_vec();
                // s0..s2 supply the three float operands.
                for i in 0..3 {
                    words.push(vop1(0x001, i + 1, u16::from(i)));
                }
                // Keep only lanes whose low-half index exceeds 15. Skip the
                // write when none remain, then restore EXEC for both consumers.
                words.extend(vop3(0x365, 4, 193, 128, 128));
                let (save, restore) = if wave64 {
                    (0xBE8C_246A, 0xBEFE_040C) // s_and_saveexec_b64, s_mov_b64 exec
                } else {
                    (0xBE8C_3C6A, 0xBEFE_030C) // s_and_saveexec_b32, s_mov_b32 exec_lo
                };
                words.extend([0x7D82_088F, save, 0xBF88_0003]); // v_cmp_lt_u32, save, s_cbranch_execz
                words.extend(arm);
                words.push(restore);
                words.extend(vop3(0x157, 4, 257, 258, 259));
                if read_mode {
                    words.extend([0xB906_0241, vop1(0x001, 5, 6)]); // s_getreg_b32 s6, MODE.IEEE
                }
                let export = if read_mode { 0x0504_0504 } else { 0x0404_0404 };
                words.extend([0xF800_180F, export, S_ENDPGM]);
                let layout = vec![RootParam {
                    root: RootType::Constants,
                    table_offset_dwords: 0,
                    sgprs: 3,
                    base_register: 0,
                    user_data: 0,
                    slot: 0,
                }];
                pixel_test(&words, wave64, layout, |parts| {
                    let fixed = Fixed::new(parts);
                    let join = parts.p.blocks.iter().position(|block| {
                        block.insts.iter().any(|inst| inst.name() == "v_med3_f32")
                    }).expect("join containing MED3");
                    assert_eq!(fixed.float_modes[join].ieee, expected, "guest wave64={wave64}");
                    if expected == IeeeMode::Runtime {
                        // Even the arithmetic-only shader needs the first attempt to fail
                        // explicitly before the graphics compatibility path can lower it.
                        assert!(matches!(
                            super::lower_with_ieee(parts, &fixed, &fixed.ieee),
                            Err(crate::ShaderError::Unsupported { what: super::IEEE_WAVE, .. })
                        ));
                    }
                    super::lower(parts).map(|lowered| lowered.dxil)
                })
            };

            let write_on = [set_ieee, 1, WAIT];
            let fallback = lower(&ieee_off, write_on, false, IeeeMode::Runtime)
                .expect("the arithmetic-only pixel shader can fall back");
            let control = lower(&ieee_off, [WAIT; 3], false, IeeeMode::Fixed(false))
                .expect("the IEEE-clear control can be translated");
            assert!(fallback == control, "arithmetic fallback changed for guest wave64={wave64}");
            let exact = lower(&ieee_off, write_on, true, IeeeMode::Runtime);
            assert!(
                matches!(exact, Err(crate::ShaderError::Unsupported {
                    what: super::IEEE_WAVE, ..
                })),
                "guest wave64={wave64}: {exact:?}",
            );
            let unknown = lower(&[], write_on, true, IeeeMode::Unknown);
            assert!(matches!(unknown, Err(crate::ShaderError::Unsupported {
                what: "initial HW_REG_MODE.IEEE", ..
            })), "guest wave64={wave64}: {unknown:?}");
        }
    }

    #[test]
    fn ieee_mode_requires_an_explicit_write_before_exact_readback() {
        for wave64 in [false, true] {
            let lower = |prefix: &[u32]| {
                let mut words = prefix.to_vec();
                // s_getreg_b32 s6, hwreg(HW_REG_MODE, 9, 1); export s6 via v4.
                words.extend([0xB906_0241, vop1(0x001, 4, 6), 0xF800_180F, 0x0404_0404, S_ENDPGM]);
                pixel_test(&words, wave64, Vec::new(), |parts| {
                    super::lower(parts).map(|lowered| lowered.dxil)
                })
            };
            // A neighboring MODE write still leaves bit 9 unknown.
            for prefix in [&[][..], &[0xBA80_0201, 1, 0xBF80_0007][..]] {
                let actual = lower(prefix);
                assert!(
                    matches!(actual, Err(crate::ShaderError::Unsupported {
                        what: "initial HW_REG_MODE.IEEE", ..
                    })),
                    "guest wave64={wave64}: {actual:?}",
                );
            }
            lower(&[0xBA80_0241, 1, 0xBF80_0007]).expect("an exact read after the IEEE write");
        }
    }

    #[test]
    fn wave32_pixel_lane_number_stays_in_the_console_wave() {
        // A pixel program cannot declare its wave size, and the host may run a
        // wave32 one in waves of 64 lanes (RADV does). Its lane's own number,
        // `v_mbcnt_lo_u32_b32 vN, -1, x`, is 0 to 31 on the console, so the host
        // lane is masked to the console's wave: one `and` more than the same
        // program as wave64, whose lanes count to 63. Without it lanes 32 to 63
        // all get 32, and glass that dithers by lane number shows bands.
        let ands = |wave64, lo, hi| dxil_ands(&emit_lane_number_ps(wave64, lo, hi));
        let (wave32, wave64) = (ands(false, true, false), ands(true, true, false));
        assert_eq!(wave32, wave64 + 1, "`and`s, low half: wave32 {wave32}, wave64 {wave64}");
        // `v_mbcnt_hi_u32_b32 vN, -1, x` counts the lanes below from lane 32 on.
        // It takes the same masked lane (`lane & 31 <= 31`), so in a wave32
        // program the integer folder (#1634) proves `masked < 32` is always true
        // and folds the entire high-half count away to constant 0 (eliminating
        // both the `and` and `waveGetLaneIndex`), whereas wave64 still reads the
        // host lane for lanes 32..63.
        let hi_w32 = emit_lane_number_ps(false, false, true);
        let hi_w64 = emit_lane_number_ps(true, false, true);
        assert_eq!(dxil_ands(&hi_w32), 0, "wave32 high half folds completely to constant 0");
        assert!(
            !dxil_names(&hi_w32).iter().any(|n| n.contains("waveGetLaneIndex")),
            "wave32 high half must not read unmasked host lane"
        );
        assert!(
            dxil_names(&hi_w64).iter().any(|n| n.contains("waveGetLaneIndex")),
            "wave64 high half still reads host lane for lanes 32..63"
        );
        // The pair, low half then high half added to it, is how a 64-lane wave's
        // lane number is taken. Both instructions use the one masked lane: one
        // `and` more for the two of them.
        let (wave32, wave64) = (ands(false, true, true), ands(true, true, true));
        assert_eq!(wave32, wave64 + 1, "`and`s, the pair: wave32 {wave32}, wave64 {wave64}");
    }

    /// A pixel program that interpolates a 16-bit input (attribute 0's x, at the
    /// perspective center: i and j in v0 and v1) into a half of v3, whose old value is
    /// v1, and writes v3 to its target. `opsel`, `clamp` and `omod` are the
    /// `v_interp_p2_f16`'s VOP3 fields.
    fn emit_interp_f16_ps(opsel: u8, clamp: bool, omod: u8) -> Vec<u8> {
        // v_mov_b32 v3, v1
        // v_interp_p1ll_f16 v2, v0, attr0.x
        // v_interp_p2_f16 v3, v1, attr0.x, v2 (op_sel, clamp, omod)
        // exp mrt0 v3, v3, v3, v3 done vm
        let mut words = vec![vop1(0x001, 3, 256 + 1)];
        words.extend_from_slice(&vop3(0x342, 2, 0, 256, 0));
        let mut p2 = vop3(0x35a, 3, 0, 256 + 1, 256 + 2);
        p2[0] |= u32::from(clamp) << 15 | u32::from(opsel & 0xF) << 11;
        p2[1] |= u32::from(omod & 3) << 27;
        words.extend_from_slice(&p2);
        words.extend_from_slice(&[0xF800_180F, 0x0303_0303, S_ENDPGM]);
        let native = NativeProgram {
            stage: HwStage::Ps,
            wave64: false,
            vgprs: 8,
            layout: Vec::new(),
            used: Vec::new(),
            io: StageIo::Ps {
                inputs: vec![crate::native::PsInput {
                    usage: crate::native::Usage::Generic,
                    row: 0,
                    mask: 1,
                    attr: 0,
                    flat: false,
                    fp16: true,
                    pack2: false,
                    row2: 0,
                }],
                // PERSP_CENTER_ENA: i and j in v0 and v1.
                input_addr: 1 << 1,
                db_shader_control: 0,
                cb_shader_mask: 0xf,
                patches: Vec::new(),
            },
            code: words.iter().flat_map(|w| w.to_le_bytes()).collect(),
        };
        let p = ir::build(&native.code, native.wave64, native.vgprs).expect("ir::build");
        let st = structure::structure(&p).expect("structure");
        let res = resource::track(&p, &native.layout, native.stage, Some(&st))
            .expect("resource::track");
        let stage_io = io::raise(&p, &native).expect("io::raise");
        let element = |name: &str, kind, interp, usage| super::SigElement {
            name: name.into(),
            index: 0,
            kind,
            comp: 9,
            interp,
            row: Some(0),
            col: 0,
            cols: 4,
            usage,
            half: false,
        };
        let lowered = super::lower(&super::Parts {
            native: &native,
            p: &p,
            st: &st,
            io: &stage_io,
            res: &res,
            inputs: vec![element("TEXCOORD", 0, 2, 1)],
            outputs: vec![element("SV_Target", 16, 0, 15)],
            prims: Vec::new(),
            mesh_stride: 0,
        })
        .expect("lower");
        lowered.dxil
    }

    /// The integer constants of the emitted module (CONSTANTS_BLOCK `CST_CODE_INTEGER`
    /// records, signed VBR), as their low 32 bits.
    fn dxil_int_constants(dxil: &[u8]) -> Vec<u32> {
        let mut ks = Vec::new();
        dxil_records(dxil, |blk, code, ops| {
            if blk == Some(11) && code == 4 && !ops.is_empty() {
                let v = ops[0] >> 1;
                ks.push(if ops[0] & 1 != 0 { v.wrapping_neg() } else { v } as u32);
            }
        });
        ks
    }

    /// The binary operations of the emitted function with LLVM opcode `op` (7 `shl`).
    fn dxil_binops(dxil: &[u8], op: u64) -> usize {
        let mut n = 0;
        dxil_records(dxil, |blk, code, ops| n += usize::from(blk == Some(12) && code == 2 && ops.get(2) == Some(&op)));
        n
    }

    /// The calls of the emitted function (FUNCTION_BLOCK `INST_CALL` records).
    fn dxil_calls(dxil: &[u8]) -> usize {
        let mut n = 0;
        dxil_records(dxil, |blk, code, _| n += usize::from(blk == Some(12) && code == 34));
        n
    }

    /// The `ret void` terminators of the emitted function (FUNCTION_BLOCK `INST_RET` records).
    pub(super) fn dxil_rets(dxil: &[u8]) -> usize {
        let mut n = 0;
        dxil_records(dxil, |blk, code, _| n += usize::from(blk == Some(12) && code == 10));
        n
    }

    /// The integer constants of the image-load program with `body` before its store of v0.
    fn stored_constants(body: &[u32]) -> Vec<u32> {
        dxil_int_constants(&emit_image_load_cs(body))
    }

    #[test]
    fn a_64_bit_operand_reads_an_inline_float_as_a_double() {
        // An inline float constant of a 64-bit operand is a double (LLVM's
        // `getInlineImmVal64`): `s_mov_b64 s[12:13], 1.0` sets s13 to 0x3FF00000 and s12
        // to 0. It used to be read as the f32's bits, zero- or sign-extended: s12 was
        // 0x3F800000 and s13 0.
        const fn s_mov_b64(sdst: u8, src0: u8) -> u32 {
            0xBE80_0000 | (sdst as u32) << 16 | 0x04 << 8 | src0 as u32
        }
        const ONE: u8 = 242;
        let high = stored_constants(&[s_mov_b64(12, ONE), vop1(0x001, 0, 13)]);
        assert!(high.contains(&0x3FF0_0000), "s13 of 1.0: {high:x?}");
        assert!(!high.contains(&0x3F80_0000), "s13 of 1.0: {high:x?}");
        let low = stored_constants(&[s_mov_b64(12, ONE), vop1(0x001, 0, 12)]);
        assert!(!low.contains(&0x3F80_0000), "s12 of 1.0: {low:x?}");
        // The same through a vector 64-bit operand: v_lshlrev_b64 v[6:7], 0, 1.0.
        let [lo, hi] = vop3(0x2FF, 6, 128, u16::from(ONE), 0);
        let vector = stored_constants(&[lo, hi, vop1(0x001, 0, 256 + 7)]);
        assert!(vector.contains(&0x3FF0_0000), "v7 of 1.0: {vector:x?}");
        // Integers still sign-extend: -1 is all ones in both dwords.
        let minus = stored_constants(&[s_mov_b64(12, 193), vop1(0x001, 0, 13)]);
        assert!(minus.contains(&u32::MAX), "s13 of -1: {minus:x?}");
    }

    #[test]
    fn inline_doubles_are_the_hardware_bits() {
        let doubles = [0.5f64, -0.5, 1.0, -1.0, 2.0, -2.0, 4.0, -4.0];
        for (c, d) in (240u8..).zip(doubles) {
            assert_eq!(super::inline64(c), Some(d.to_bits()), "inline {c}");
        }
        // 1/(2 pi) cut short, not rounded (LLVM's `0x3fc45f306dc9c882`).
        assert_eq!(super::inline64(248), Some(0x3FC4_5F30_6DC9_C882));
        let nearest = (1.0 / std::f64::consts::TAU).to_bits();
        assert_eq!(super::inline64(248).map(|b| b + 1), Some(nearest));
        assert_eq!(super::inline64(128), Some(0));
        assert_eq!(super::inline64(192), Some(64));
        assert_eq!(super::inline64(208), Some(u64::MAX - 15));
        assert_eq!(super::inline64(255), None);
    }

    #[test]
    fn interp_p2_f16_op_sel_writes_the_high_half_and_keeps_the_low() {
        // op_sel[3] of `v_interp_p2_f16` puts the f16 result in the destination's high
        // half and keeps its low half, as every other 16-bit VOP3 result does
        // (`write_half`). It used to be ignored: the result always went to the low half
        // and the high half was kept, so both forms translated alike.
        let (low, high) = (emit_interp_f16_ps(0, false, 0), emit_interp_f16_ps(8, false, 0));
        assert_ne!(low, high, "op_sel[3] changes nothing");
        let (kl, kh) = (dxil_int_constants(&low), dxil_int_constants(&high));
        // The low half written: the old value's high half kept (`& 0xFFFF0000`).
        assert!(kl.contains(&0xFFFF_0000), "low: {kl:x?}");
        // The high half written: the old value's low half kept (`& 0xFFFF`), the result
        // moved up 16 bits, and no mask that keeps the old high half.
        assert!(!kh.contains(&0xFFFF_0000), "high: {kh:x?}");
        assert!(kh.contains(&0xFFFF) && kh.contains(&16), "high: {kh:x?}");
        let shl = |d: &[u8]| dxil_binops(d, 7);
        assert_eq!(shl(&high), shl(&low) + 1, "`shl`s: high {}, low {}", shl(&high), shl(&low));
    }

    #[test]
    fn a_16_bit_integer_operand_reads_an_inline_float_as_its_f32_bits() {
        // An inline float constant of a 16-bit integer instruction is the f32's bits, as
        // for packed integer instructions (LLVM's `getInlineEncodingV216`); only f16
        // instructions see the f16 value. `v_add_nc_u16 v0, 1.0, 0` adds 0x0000, the low
        // half of 0x3F800000, and with op_sel[0] the high half, 0x3F80. It used to add
        // the f16 1.0 (0x3C00), and 0 with op_sel.
        const V_ADD_NC_U16: u16 = 0x303;
        const ONE: u16 = 242;
        let low = dxil_int_constants(&emit_image_load_cs(&vop3(V_ADD_NC_U16, 0, ONE, 128, 0)));
        assert!(!low.contains(&0x3C00), "low half of 1.0: {low:x?}");
        let [lo, hi] = vop3(V_ADD_NC_U16, 0, ONE, 128, 0);
        let high = dxil_int_constants(&emit_image_load_cs(&[lo | 1 << 11, hi]));
        assert!(high.contains(&0x3F80), "high half of 1.0: {high:x?}");
    }

    #[test]
    fn a_cvt_of_a_16_bit_integer_reads_an_inline_float_as_its_f32_bits() {
        // The `v_cvt_f16_u16` / `v_cvt_f16_i16` branch reads its source through
        // `half_int_src`, separately from the shared 16-bit arithmetic path
        // above: an inline 1.0 is the f32's bits (0x3F800000, whose low half
        // is 0), not the f16 1.0 (0x3C00) it used to convert.
        const V_CVT_F16_U16: u16 = 0x050;
        const V_CVT_F16_I16: u16 = 0x051;
        const ONE: u16 = 242;
        for op in [V_CVT_F16_U16, V_CVT_F16_I16] {
            let ks = dxil_int_constants(&emit_image_load_cs(&[vop1(op, 0, ONE)]));
            assert!(ks.contains(&0x3F80_0000), "op {op:#x}: {ks:x?}");
            assert!(!ks.contains(&0x3C00), "op {op:#x}: {ks:x?}");
        }
    }

    #[test]
    fn interp_p2_f16_clamp_and_omod_apply_before_the_rounding() {
        // clamp saturates the f32 sum before it is rounded to 16 bits (one
        // `dx.op.unary.f32` saturate call); omod scales it first (one `fmul` more).
        let plain = emit_interp_f16_ps(0, false, 0);
        let clamped = emit_interp_f16_ps(0, true, 0);
        assert!(!dxil_names(&plain).iter().any(|n| n == "dx.op.unary.f32"));
        assert!(dxil_names(&clamped).iter().any(|n| n == "dx.op.unary.f32"));
        assert_eq!(dxil_calls(&clamped), dxil_calls(&plain) + 1);
        // FMul is LLVM binop 2 on floats (the same code as `mul`).
        let doubled = emit_interp_f16_ps(0, false, 1);
        assert_eq!(dxil_binops(&doubled, 2), dxil_binops(&plain, 2) + 1);
        // Clamp and the high half together.
        let both = emit_interp_f16_ps(8, true, 0);
        assert_eq!(dxil_calls(&both), dxil_calls(&plain) + 1);
        assert!(!dxil_int_constants(&both).contains(&0xFFFF_0000));
    }

    #[test]
    fn int_image_load_emits_texture_load_i32() {
        // v_cvt_f32_u32 v0, v5
        let names = dxil_names(&emit_image_load_cs(&[vop1(0x006, 0, 256 + 5)]));
        assert!(names.iter().any(|n| n == "dx.op.textureLoad.i32"), "{names:?}");
        assert!(names.iter().any(|n| n == "dx.types.ResRet.i32"), "{names:?}");
        assert!(!names.iter().any(|n| n == "dx.op.textureLoad.f32"), "{names:?}");
    }

    #[test]
    fn int_image_load_signed_cvt_emits_texture_load_i32() {
        // v_cvt_f32_i32 v0, v5
        let names = dxil_names(&emit_image_load_cs(&[vop1(0x005, 0, 256 + 5)]));
        assert!(names.iter().any(|n| n == "dx.op.textureLoad.i32"), "{names:?}");
        assert!(!names.iter().any(|n| n == "dx.op.textureLoad.f32"), "{names:?}");
    }

    #[test]
    fn int_image_load_mip_emits_texture_load_i32() {
        // image_load_mip v5, v[1:3], s[16:23] dmask:0x1; v_cvt_f32_u32 v0, v5
        let names = dxil_names(&emit_image_load_cs_with(
            image_load_mip_2d(5, 1, 16, 1),
            &[vop1(0x006, 0, 256 + 5)],
        ));
        assert!(names.iter().any(|n| n == "dx.op.textureLoad.i32"), "{names:?}");
        assert!(!names.iter().any(|n| n == "dx.op.textureLoad.f32"), "{names:?}");
    }

    #[test]
    fn int_image_load_sparse_dmask_emits_texture_load_i32() {
        // image_load v[5:6], v[1:2], s[16:23] dmask:0xA (G, A); v_add_nc_u32 v0, v5, v6
        let names = dxil_names(&emit_image_load_cs_with(
            image_load_2d(5, 1, 16, 0xA),
            &[vop2(0x25, 0, 6, 256 + 5)],
        ));
        assert!(names.iter().any(|n| n == "dx.op.textureLoad.i32"), "{names:?}");
        assert!(!names.iter().any(|n| n == "dx.op.textureLoad.f32"), "{names:?}");
    }

    #[test]
    fn int_image_load_through_bitwise_mask_emits_texture_load_i32() {
        // v_and_b32 v6, 0xff, v5 (literal); v_cvt_f32_u32 v0, v6
        let names = dxil_names(&emit_image_load_cs(&[
            vop2(0x1b, 6, 5, 255),
            0xff,
            vop1(0x006, 0, 256 + 6),
        ]));
        assert!(names.iter().any(|n| n == "dx.op.textureLoad.i32"), "{names:?}");
        assert!(!names.iter().any(|n| n == "dx.op.textureLoad.f32"), "{names:?}");
    }

    #[test]
    fn int_image_load_through_permlanex16_wave_or_emits_texture_load_i32() {
        // Matches deferred PBR 3D light-grid bitmask reduction:
        // v_or_b32 v6, v5, v3; v_permlanex16_b32 v7, v6, 0, 0;
        // v_or_b32 v6, v7, v6; v_readlane_b32 s2, v6, 0;
        // s_cmp_eq_u32 s2, 0; v_cvt_f32_u32 v0, s2
        let mut body = vec![vop2(0x1c, 6, 3, 256 + 5)];
        body.extend_from_slice(&vop3(0x378, 7, 256 + 6, 128, 128));
        body.push(vop2(0x1c, 6, 6, 256 + 7));
        body.extend_from_slice(&vop3(0x360, 2, 256 + 6, 128, 0));
        body.push(s_cmp_eq_u32(2, 128));
        body.push(vop1(0x006, 0, 2));
        let names = dxil_names(&emit_image_load_cs(&body));
        assert!(names.iter().any(|n| n == "dx.op.textureLoad.i32"), "{names:?}");
        assert!(!names.iter().any(|n| n == "dx.op.textureLoad.f32"), "{names:?}");
    }

    #[test]
    fn int_image_load_through_branch_phi_emits_texture_load_i32() {
        // s_cmp_eq_u32 s0, 0; s_cbranch_scc0 +1; v_mov_b32 v5, v3;
        // (phi on v5) -> v_cvt_f32_u32 v0, v5
        let names = dxil_names(&emit_image_load_cs(&[
            s_cmp_eq_u32(0, 128),
            s_cbranch_scc0(1),
            vop1(0x001, 5, 256 + 3),
            vop1(0x006, 0, 256 + 5),
        ]));
        assert!(names.iter().any(|n| n == "dx.op.textureLoad.i32"), "{names:?}");
        assert!(!names.iter().any(|n| n == "dx.op.textureLoad.f32"), "{names:?}");
    }

    #[test]
    fn float_image_load_stays_texture_load_f32() {
        // v_add_f32 v0, v5, v3
        let names = dxil_names(&emit_image_load_cs(&[vop2(0x03, 0, 3, 256 + 5)]));
        assert!(names.iter().any(|n| n == "dx.op.textureLoad.f32"), "{names:?}");
        assert!(!names.iter().any(|n| n == "dx.op.textureLoad.i32"), "{names:?}");
    }

    #[test]
    fn float_abs_bit_hack_stays_texture_load_f32() {
        // v_and_b32 v6, 0x7fffffff, v5; v_add_f32 v0, v6, v3
        let names = dxil_names(&emit_image_load_cs(&[
            vop2(0x1b, 6, 5, 255),
            0x7fff_ffff,
            vop2(0x03, 0, 3, 256 + 6),
        ]));
        assert!(names.iter().any(|n| n == "dx.op.textureLoad.f32"), "{names:?}");
        assert!(!names.iter().any(|n| n == "dx.op.textureLoad.i32"), "{names:?}");
    }

    #[test]
    fn float_bfi_and_or_sign_ops_stay_texture_load_f32() {
        // copysign idiom: v_bfi_b32 v6, 0x7fffffff, v5, v3; v_add_f32 v0, v6, v4
        let mut bfi_body = Vec::new();
        bfi_body.extend_from_slice(&vop3(0x14a, 6, 255, 256 + 5, 256 + 3));
        bfi_body.push(0x7fff_ffff);
        bfi_body.push(vop2(0x03, 0, 4, 256 + 6));
        let names = dxil_names(&emit_image_load_cs(&bfi_body));
        assert!(names.iter().any(|n| n == "dx.op.textureLoad.f32"), "{names:?}");
        assert!(!names.iter().any(|n| n == "dx.op.textureLoad.i32"), "{names:?}");

        // sign-bit injection: v_and_or_b32 v6, v5, 0x7fffffff, v3; v_add_f32 v0, v6, v4
        let mut and_or_body = Vec::new();
        and_or_body.extend_from_slice(&vop3(0x371, 6, 256 + 5, 255, 256 + 3));
        and_or_body.push(0x7fff_ffff);
        and_or_body.push(vop2(0x03, 0, 4, 256 + 6));
        let names = dxil_names(&emit_image_load_cs(&and_or_body));
        assert!(names.iter().any(|n| n == "dx.op.textureLoad.f32"), "{names:?}");
        assert!(!names.iter().any(|n| n == "dx.op.textureLoad.i32"), "{names:?}");
    }

    #[test]
    fn mixed_shift_and_float_stays_texture_load_f32() {
        // v_lshrrev_b32 v6, 16, v5; v_add_f32 v0, v5, v6
        let names = dxil_names(&emit_image_load_cs(&[
            vop2(0x16, 6, 5, 128 + 16),
            vop2(0x03, 0, 6, 256 + 5),
        ]));
        assert!(names.iter().any(|n| n == "dx.op.textureLoad.f32"), "{names:?}");
        assert!(!names.iter().any(|n| n == "dx.op.textureLoad.i32"), "{names:?}");
    }

    #[test]
    fn lane_uniform_rejects_v_fmac_with_per_lane_accumulator() {
        // v_fmac_f32 v0, s0, v1 (VOP2 opcode 0x2b): v0 is an implicit VGPR read
        // (initial per-lane thread ID). Even if src0/src1 were uniform, v0 is
        // per-lane so the output of v_fmac_f32 must NOT be marked wave-uniform.
        // Here: v_mov_b32 v1, 1.0 (uniform); v_fmac_f32 v0, 1.0, v1; s_endpgm
        // VOP1 v_mov_b32 v1, 1.0 (inline const 0xf2 = 242):
        let mov_uniform = vop1(0x001, 1, 242);
        // VOP2 v_fmac_f32 v0, 1.0 (242), v1:
        let fmac = vop2(0x2b, 0, 1, 242);
        let bytes: Vec<u8> = [mov_uniform, fmac, S_ENDPGM]
            .into_iter()
            .flat_map(u32::to_le_bytes)
            .collect();
        let program = crate::ir::build(&bytes, true, 8).expect("ir");
        let st = crate::structure::structure(&program).expect("structure");
        let all = vec![true; program.blocks.len()];
        let uniform = super::lane_uniform(&program, &st, &all);
        let mov_val = program.blocks[0].insts[0].writes[0].1;
        let fmac_val = program.blocks[0].insts[1].writes[0].1;
        assert!(uniform.contains(&mov_val), "v_mov_b32 of constant should be uniform");
        assert!(
            !uniform.contains(&fmac_val),
            "v_fmac_f32 reading per-lane accumulator v0 must not be marked uniform"
        );
    }
}

#[cfg(test)]
#[allow(dead_code)]
pub(super) fn dxil_ret_count(dxil: &[u8]) -> usize {
    int_image_load_tests::dxil_rets(dxil)
}

#[cfg(test)]
mod walked_tests {
    use super::{MAX_KNOWN, Walked};
    use crate::ir::Value;
    use std::collections::HashMap;

    /// A small xorshift generator: the same walks on every run.
    fn next(state: &mut u64) -> u64 {
        *state ^= *state << 13;
        *state ^= *state >> 7;
        *state ^= *state << 17;
        *state
    }

    /// [`Walked`] answers as the lists it replaced: a walk is old when every condition of a
    /// list walked from its join before is among its own, repeats and order aside.
    #[test]
    fn walked_is_the_subset_test_of_every_list_kept() {
        let mut state = 0x2545_F491_4F6C_DD1D;
        let mut walked = Walked::default();
        let mut lists: HashMap<Value, Vec<Vec<(u32, bool)>>> = HashMap::new();
        let (mut new, mut old) = (0, 0);
        for _ in 0..20_000 {
            let v = Value(next(&mut state) as u32 % 64);
            // (now and then no condition at all, which every later walk from the join is under)
            let r = next(&mut state) as usize;
            let len = if r.is_multiple_of(64) { 0 } else { 1 + r % MAX_KNOWN };
            let known: Vec<(u32, bool)> = (0..len)
                .map(|_| {
                    let r = next(&mut state);
                    (r as u32 % 8, r >> 32 & 1 != 0)
                })
                .collect();
            let done = lists.entry(v).or_default();
            let expected = !done.iter().any(|d| d.iter().all(|c| known.contains(c)));
            if expected {
                done.push(known.clone());
                new += 1;
            } else {
                old += 1;
            }
            assert_eq!(walked.first(v, &known), expected, "{v:?} {known:?}");
        }
        // (both answers came up often)
        assert!(new > 100 && old > 100, "{new} new, {old} old");
    }

    #[test]
    fn walked_takes_a_set() {
        let mut walked = Walked::default();
        assert!(walked.first(Value(1), &[(3, true), (1, false)]));
        // the same conditions in another order, and with a repeat: walked
        assert!(!walked.first(Value(1), &[(1, false), (3, true), (1, false)]));
        // more conditions (fewer lanes): walked; another join: not
        assert!(!walked.first(Value(1), &[(1, false), (2, true), (3, true)]));
        assert!(walked.first(Value(2), &[(1, false), (3, true)]));
        // fewer conditions (more lanes): new, and then it covers what it is part of
        assert!(walked.first(Value(1), &[(3, true)]));
        assert!(!walked.first(Value(1), &[(3, true), (0, true)]));
        // no condition: new once, then every walk from that join is old
        assert!(walked.first(Value(1), &[]));
        assert!(!walked.first(Value(1), &[(0, false)]));
    }
}

#[cfg(test)]
mod uav_fence_tests {
    use super::{barrier_mode, writes_uav};
    use crate::gfx10::{Cache, Fields};

    fn flat(lds: bool) -> Fields {
        Fields::Flat {
            dst: None,
            addr: None,
            data: None,
            saddr: None,
            offset: 0,
            lds,
            cache: Cache::default(),
        }
    }

    #[test]
    fn global_flat_stores_and_atomics_request_uav_fence() {
        let fields = flat(false);
        assert!(writes_uav(&fields, "global_store_dword"));
        assert!(writes_uav(&fields, "global_atomic_add"));
        assert!(!writes_uav(&fields, "global_load_dword"));
        assert!(!writes_uav(&fields, "flat_store_dword"));
        assert!(!writes_uav(&fields, "scratch_store_dword"));

        assert_eq!(
            barrier_mode(writes_uav(&fields, "global_store_dword")),
            1 | 2 | 8
        );
        assert_eq!(
            barrier_mode(writes_uav(&fields, "global_load_dword")),
            1 | 8
        );
    }

    #[test]
    fn lds_backed_flat_store_does_not_request_uav_fence() {
        assert!(!writes_uav(&flat(true), "global_store_dword"));
    }
}

#[cfg(test)]
mod norm_quotient_tests {
    use super::norm_quotient_consts;

    /// Exhaustive 0-bit-error check of `norm_quotient_consts` for ALL 131,068 codes
    /// across `w = 2..=16`, under BOTH fused FMA and unfused mul+add, plus SNORM symmetry.
    #[test]
    fn norm_quotient_exact_product_split_is_bit_exact_for_all_widths_2_to_16() {
        let mut checked = 0usize;
        for w in 2..=16u32 {
            let d = (1u64 << w) - 1;
            let (hi_bits, lo_bits) = norm_quotient_consts(w);
            let hi = f32::from_bits(hi_bits);
            let lo = f32::from_bits(lo_bits);
            for a in 0..=d {
                let fa = a as f32;
                let exact = ((a as f64) / (d as f64)) as f32;
                // Fused FMA (`v_fma_f32`)
                let fused = fa.mul_add(hi, fa * lo);
                // Unfused mul+add (`v_mad_f32` / WARP)
                let unfused = (fa * hi) + (fa * lo);
                assert_eq!(
                    fused.to_bits(),
                    exact.to_bits(),
                    "w={w} a={a} fused mismatch: got {:#010x}, want {:#010x}",
                    fused.to_bits(),
                    exact.to_bits()
                );
                assert_eq!(
                    unfused.to_bits(),
                    exact.to_bits(),
                    "w={w} a={a} unfused mismatch: got {:#010x}, want {:#010x}",
                    unfused.to_bits(),
                    exact.to_bits()
                );
                // Negative SNORM symmetry (`-a / d == -(a / d)`)
                if a > 0 {
                    let nfa = -(a as f32);
                    let nexact = -exact;
                    assert_eq!(nfa.mul_add(hi, nfa * lo).to_bits(), nexact.to_bits());
                    assert_eq!(((nfa * hi) + (nfa * lo)).to_bits(), nexact.to_bits());
                }
                checked += 1;
            }
        }
        assert_eq!(checked, 131_068);
    }
}

/// Golden check of the SCC that `s_add_i32` and `s_sub_i32` emit: with
/// constant operands, the cleaned-up module of a program that picks 1 or 0
/// by that SCC and stores it lists exactly as the one that stores the
/// constant signed overflow (not whether the result is nonzero).
#[cfg(test)]
mod scalar_scc_tests {
    use crate::native::{ComputeIo, HwStage, NativeProgram, RootParam, RootType, StageIo};
    use crate::{io, ir, resource, structure};

    const S_ADD_I32: u32 = 0x02;
    const S_SUB_I32: u32 = 0x03;
    /// SOPK opcode.
    const S_ADDK_I32: u32 = 0x0f;
    const S_MOV_B32: u32 = 0xBE80_0300;
    /// The 32-bit literal after the instruction.
    const LITERAL: u32 = 255;
    /// Inline constants 1 and 0.
    const ONE: u32 = 129;
    const ZERO: u32 = 128;

    const fn sop2(opcode: u32, dst: u32, src0: u32, src1: u32) -> u32 {
        0x8000_0000 | opcode << 23 | dst << 16 | src1 << 8 | src0
    }

    /// The listing of the program `make` followed by: s5 = the value it
    /// left (`s_mov_b32`'s or `s_cselect_b32`'s), stored at the address in s[2:3].
    fn listing(make: &[u32]) -> String {
        let mut words = make.to_vec();
        // v_mov_b32 v0, s2; v1, s3; v2, s5
        words.extend([0x7E00_0202, 0x7E02_0203, 0x7E04_0205]);
        // global_store_dword v[0:1], v2, off
        words.extend([0xDC00_8000 | 0x1C << 18, 125 << 16 | 2 << 8]);
        words.push(0xBF81_0000);
        let native = NativeProgram {
            stage: HwStage::Cs,
            wave64: false,
            vgprs: 3,
            layout: vec![RootParam {
                root: RootType::Constants,
                table_offset_dwords: 0,
                sgprs: 4,
                base_register: 0,
                user_data: 0,
                slot: 0,
            }],
            used: Vec::new(),
            io: StageIo::Cs(ComputeIo { rsrc2: 4 << 1, threads: [1, 1, 1] }),
            code: words.iter().flat_map(|w| w.to_le_bytes()).collect(),
        };
        let p = ir::build(&native.code, native.wave64, native.vgprs).expect("ir::build");
        let st = structure::structure(&p).expect("structure");
        let res = resource::track(&p, &native.layout, native.stage, Some(&st)).expect("resource::track");
        let stage_io = io::raise(&p, &native).expect("io::raise");
        super::lower(&super::Parts {
            native: &native,
            p: &p,
            st: &st,
            io: &stage_io,
            res: &res,
            inputs: Vec::new(),
            outputs: Vec::new(),
            prims: Vec::new(),
            mesh_stride: 0,
        })
        .expect("lower");
        super::super::shader::LISTING.with(|l| l.take())
    }

    /// `op s4, a, b` (a and b put in s6 and s7 first), then `s_cselect_b32 s5, 1, 0`.
    fn picked(op: u32, a: i32, b: i32) -> String {
        listing(&[
            S_MOV_B32 | 6 << 16 | LITERAL,
            a as u32,
            S_MOV_B32 | 7 << 16 | LITERAL,
            b as u32,
            sop2(op, 4, 6, 7),
            sop2(0x0a, 5, ONE, ZERO),
        ])
    }

    /// `s4 = a`, then `s_addk_i32 s4, k` (k sign-extended from 16 bits),
    /// then `s_cselect_b32 s5, 1, 0`.
    fn picked_addk(a: i32, k: u16) -> String {
        listing(&[
            S_MOV_B32 | 4 << 16 | LITERAL,
            a as u32,
            0xB000_0000 | S_ADDK_I32 << 23 | 4 << 16 | u32::from(k),
            sop2(0x0a, 5, ONE, ZERO),
        ])
    }

    #[test]
    fn emitted_scc_is_the_signed_overflow() {
        let one = listing(&[S_MOV_B32 | 5 << 16 | ONE]);
        let zero = listing(&[S_MOV_B32 | 5 << 16 | ZERO]);
        assert_ne!(one, zero);
        let cases = [
            // s_add_i32, overflowing.
            (S_ADD_I32, i32::MAX, 1, true),
            (S_ADD_I32, i32::MIN, -1, true),
            (S_ADD_I32, i32::MAX, i32::MAX, true),
            (S_ADD_I32, i32::MIN, i32::MIN, true),
            // s_add_i32, not overflowing: nonzero results among them.
            (S_ADD_I32, i32::MAX, 0, false),
            (S_ADD_I32, i32::MIN, i32::MAX, false),
            (S_ADD_I32, i32::MIN, 1, false),
            (S_ADD_I32, 1, 2, false),
            (S_ADD_I32, -1, 1, false),
            // s_sub_i32, overflowing.
            (S_SUB_I32, i32::MIN, 1, true),
            (S_SUB_I32, i32::MAX, -1, true),
            (S_SUB_I32, 0, i32::MIN, true),
            (S_SUB_I32, i32::MAX, i32::MIN, true),
            // s_sub_i32, not overflowing: nonzero results among them.
            (S_SUB_I32, i32::MIN, 0, false),
            (S_SUB_I32, i32::MAX, 1, false),
            (S_SUB_I32, -1, i32::MIN, false),
            (S_SUB_I32, i32::MIN, i32::MIN, false),
            (S_SUB_I32, 5, 3, false),
        ];
        for (op, a, b, overflow) in cases {
            let name = if op == S_ADD_I32 { "s_add_i32" } else { "s_sub_i32" };
            let want = if overflow { &one } else { &zero };
            let got = picked(op, a, b);
            assert!(
                got == *want,
                "{name} {a}, {b}: SCC should be {}\n--- got\n{got}--- want\n{want}",
                u8::from(overflow)
            );
        }
        // s_addk_i32 at both ends of its 16-bit constant: 0x8000 is -32768
        // and 0x7fff is 32767, so a zero-extended 0x8000 would get these wrong.
        let addk = [
            (i32::MAX, 0x7fff, true),
            (i32::MIN, 0x8000, true),
            (i32::MIN + 0x7fff, 0x8000, true),
            (i32::MAX, 0x8000, false),
            (i32::MIN, 0x7fff, false),
            (i32::MAX - 0x7fff, 0x7fff, false),
            (0, 0x8000, false),
        ];
        for (a, k, overflow) in addk {
            let want = if overflow { &one } else { &zero };
            let got = picked_addk(a, k);
            assert!(
                got == *want,
                "s_addk_i32 {a}, {k:#x}: SCC should be {}
--- got
{got}--- want
{want}",
                u8::from(overflow)
            );
        }
    }
}

#[cfg(test)]
#[path = "../../tests/support/dxc.rs"]
mod test_dxc;

#[cfg(test)]
mod cube_least_level_tests {
    use crate::native::{
        ComputeIo, HwStage, NativeProgram, ResourceType, RootParam, RootType, StageIo, UsedResource,
    };
    use crate::{io, ir, resource, structure};

    /// The compute shader samples a cube with zero gradients in v5..v8, then stores
    /// the sampled value. v9..v12 supply the coordinates and optional least level.
    fn sample_dxil(sample: [u32; 2], level_source: u32, wave64: bool) -> Vec<u8> {
        let root = |user_data, slot| RootParam {
            root: RootType::Table,
            table_offset_dwords: 0,
            sgprs: 1,
            base_register: 0,
            user_data,
            slot,
        };
        let range = |kind, table_offset_dwords, dwords, user_data, slot| UsedResource {
            kind,
            root: RootType::Table,
            table_offset_dwords,
            lower_bound: 0,
            stride: 0,
            dwords,
            user_data,
            slot,
        };
        // Keep both least levels in both programs. Only the source of v12 changes.
        let select_level = 0x7E18_0300 | level_source; // v_mov_b32 v12, v13/v14
        let words = [
            0xBE84_0300u32, // s_mov_b32 s4, s0
            0xBE85_0380,    // s_mov_b32 s5, 0
            0xBE86_0301,    // s_mov_b32 s6, s1
            0xBE87_0380,    // s_mov_b32 s7, 0
            0xF40C_0202,
            0xFA00_0000, // s_load_dwordx8 s[8:15], s[4:5], 0
            0xF408_0403,
            0xFA00_0000, // s_load_dwordx4 s[16:19], s[6:7], 0
            0xF408_0502,
            0xFA00_0040, // s_load_dwordx4 s[20:23], s[4:5], 64
            0x7E0A_0280, // v_mov_b32 v5, 0
            0x7E0C_0280, // v_mov_b32 v6, 0
            0x7E0E_0280, // v_mov_b32 v7, 0
            0x7E10_0280, // v_mov_b32 v8, 0
            0x7E12_02FF,
            1.5f32.to_bits(), // v9: coordinates
            0x7E14_02FF,
            1.5f32.to_bits(), // v10: second coordinate
            0x7E16_02FF,
            2.0f32.to_bits(), // v11: face
            0x7E1A_02FF,
            1.0f32.to_bits(), // v13: low least level
            0x7E1C_02FF,
            4.0f32.to_bits(), // v14: high least level
            select_level,
            sample[0],
            sample[1],
            0xE070_0000,
            0x8005_0400, // buffer_store_dword v4, off, s[20:23], 0
            0xBF81_0000, // s_endpgm
        ];
        let native = NativeProgram {
            stage: HwStage::Cs,
            wave64,
            vgprs: 16,
            layout: vec![root(0, 0), root(1, 1)],
            used: vec![
                range(ResourceType::Srv, 0, 8, 0, 0),
                range(ResourceType::Sampler, 0, 4, 1, 1),
                range(ResourceType::Uav, 16, 4, 0, 0),
            ],
            io: StageIo::Cs(ComputeIo {
                rsrc2: 2 << 1,
                threads: [1, 1, 1],
            }),
            code: words.iter().flat_map(|w| w.to_le_bytes()).collect(),
        };
        let p = ir::build(&native.code, native.wave64, native.vgprs).expect("ir::build");
        let st = structure::structure(&p).expect("structure");
        let res =
            resource::track(&p, &native.layout, native.stage, Some(&st)).expect("resource::track");
        let stage_io = io::raise(&p, &native).expect("io::raise");
        #[allow(unused_mut)]
        let mut l = super::lower(&super::Parts {
            native: &native,
            p: &p,
            st: &st,
            io: &stage_io,
            res: &res,
            inputs: Vec::new(),
            outputs: Vec::new(),
            prims: Vec::new(),
            mesh_stride: 0,
        })
        .expect("lower");
        #[cfg(windows)]
        if let Ok(mut v) = crate::emit::validator::Validator::load(
            crate::emit::validator::Validator::default_path().as_deref(),
        ) {
            v.validate(&mut l.dxil).expect("DXIL validation failed");
        }
        l.dxil
    }

    const SAMPLE_D: u32 = 0xF088_0118;
    const SAMPLE_D_CL: u32 = 0xF08C_0118;
    const A32: u32 = 0x0082_0405;

    #[test]
    fn a_cube_sample_with_gradients_applies_its_least_level() {
        for wave64 in [false, true] {
            let sample = |opcode, source| sample_dxil([opcode, A32], source, wave64);
            assert!(
                sample(SAMPLE_D, 13) == sample(SAMPLE_D, 14),
                "plain sample, wave64={wave64}"
            );
            assert!(
                sample(SAMPLE_D_CL, 13) != sample(SAMPLE_D_CL, 14),
                "ignored clamp, wave64={wave64}"
            );
        }
    }

    #[test]
    #[ignore = "requires dxc on PATH to disassemble emitted DXIL"]
    fn cube_sample_level_uses_the_maximum_of_log_lod_and_the_selected_clamp() {
        fn result_of<'a>(dump: &'a str, call: &str) -> Option<&'a str> {
            dump.lines()
                .filter_map(|line| line.trim().split_once(" = "))
                .find_map(|(result, instruction)| instruction.contains(call).then_some(result))
        }

        for wave64 in [false, true] {
            for (source, clamp) in [(13, "1.000000e+00"), (14, "4.000000e+00")] {
                for opcode in [SAMPLE_D, SAMPLE_D_CL] {
                    let bytes = sample_dxil([opcode, A32], source, wave64);
                    let dump = super::test_dxc::disassemble(&bytes);
                    let log = result_of(&dump, "@dx.op.unary.f32(i32 23,").expect("log2 LOD");
                    let lod = if opcode == SAMPLE_D_CL {
                        let fmax =
                            |x, y| format!("@dx.op.binary.f32(i32 35, float {x}, float {y})");
                        result_of(&dump, &fmax(log, clamp))
                            .or_else(|| result_of(&dump, &fmax(clamp, log)))
                            .expect("FMax of the log2 LOD and selected least level")
                    } else {
                        log
                    };
                    assert!(
                        dump.lines().any(|line| {
                            line.contains("@dx.op.sampleLevel.f32(i32 62,")
                                && line.contains(&format!(", float {lod})"))
                        }),
                        "expected SampleLevel to consume {lod}"
                    );
                }
            }
        }
    }
}
