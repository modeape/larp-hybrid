//! Console wave64 compute programs on a host of 64-lane waves where not every lane runs the
//! code: the wave sum of 16-bit floats (`Lower::half_sum`) and a lane mask parked in VGPR
//! lanes that hold other scalars elsewhere (`ir::unspill`, `ir::site_pairs`). Both stopped the
//! translation of title programs before (b22a16a178976e1b and a26a38d61f256901, the sum;
//! CS_TransmissionVolumetrics 6871d6e4b3ac9a10 and 926c46bab3b86bd6, the mask), and their
//! dispatches were dropped. These tests run on any host: they translate the programs. On
//! Windows the sum also runs, on a GPU whose waves can have 64 lanes (`buffer_tests`' runner).

use super::{HostShader, lower};
use crate::native::{
    ComputeIo, HwStage, NativeProgram, ResourceType, RootParam, RootType, StageIo, UsedResource,
};
use crate::{ShaderError, io, ir, resource, structure};

const S_ENDPGM: u32 = 0xBF81_0000;
const VCC: u32 = 106;

/// SOP1 `s_mov_b32 sdst, src0`.
const fn s_mov_b32(sdst: u32, src0: u32) -> u32 {
    0xBE80_0000 | sdst << 16 | 0x03 << 8 | src0
}

/// SOP1 `s_not_b64 s[sdst:sdst+1], s[src:src+1]`.
const fn s_not_b64(sdst: u32, src: u32) -> u32 {
    0xBE80_0000 | sdst << 16 | 0x08 << 8 | src
}

/// SOP1 `s_and_saveexec_b64 s[sdst:sdst+1], vcc`.
const fn s_and_saveexec_vcc64(sdst: u32) -> u32 {
    0xBE80_0000 | sdst << 16 | 0x24 << 8 | VCC
}

/// SOP2 `s_or_b64 exec, exec, s[s:s+1]`.
const fn s_or_exec64(s: u32) -> u32 {
    0x8000_0000 | 0x11 << 23 | 126 << 16 | s << 8 | 126
}

/// SOPP `s_cbranch_execz`, `skip` dwords ahead of the next instruction.
const fn s_cbranch_execz(skip: u32) -> u32 {
    0xBF88_0000 | skip
}

/// SMEM `s_load_dwordx4 s[dst:dst+3], s[base:base+1], 0`.
const fn s_load_dwordx4(dst: u32, base: u32) -> [u32; 2] {
    [0x3D << 26 | 0x02 << 18 | dst << 6 | base >> 1, 125 << 25]
}

/// VOP1 `op vdst, src0` (`src0`: 0..105 an SGPR, 256.. a VGPR).
const fn vop1(op: u32, vdst: u32, src0: u32) -> u32 {
    0x7E00_0000 | vdst << 17 | op << 9 | src0
}

/// VOPC `op vcc (or exec, for v_cmpx), s<s0>, v<v1>`.
const fn vopc(op: u32, s0: u32, v1: u32) -> u32 {
    0x7C00_0000 | op << 17 | v1 << 9 | s0
}

/// VOP3 `op vdst, src0, src1, src2`.
const fn vop3(op: u32, vdst: u32, src0: u32, src1: u32, src2: u32) -> [u32; 2] {
    [0xD400_0000 | op << 16 | vdst, src0 | src1 << 9 | src2 << 18]
}

/// `v_writelane_b32 v<v>, s<s>, lane`.
const fn writelane(v: u32, s: u32, lane: u32) -> [u32; 2] {
    vop3(0x361, v, s, 128 + lane, 0)
}

/// `v_readlane_b32 s<s>, v<v>, lane`.
const fn readlane(s: u32, v: u32, lane: u32) -> [u32; 2] {
    vop3(0x360, s, 256 + v, 128 + lane, 0)
}

/// MUBUF `buffer_store_dword v<vdata>, off, s[srsrc:srsrc+3], 0`.
const fn buffer_store_dword(vdata: u32, srsrc: u32) -> [u32; 2] {
    [
        0x38 << 26 | 0x1C << 18,
        0x80 << 24 | (srsrc >> 2 & 0x1F) << 16 | vdata << 8,
    ]
}

/// `v_cmpx_gt_u32 s0, v0`: the lanes whose thread number is below the root constant `s0`
/// go on, the others are elsewhere (a dispatch's bound check).
const BOUND: u32 = vopc(0xD4, 0, 0);

/// The title's wave sum of 16-bit floats (b22a16a178976e1b at 0x19c-0x1e8): the term in
/// `v7`'s low half, +0 from every lane outside EXEC (`s_or_saveexec_b64 s[4:5], -1`,
/// `v_cndmask_b32 v1, 0, v7, s[4:5]`), four DPP additions, `v_permlanex16_b32`, the halves of
/// 32 lanes added through `v_readlane_b32` (lanes 32 and 0) into `s7`, and EXEC back from
/// `s[4:5]`.
const TITLE_HALF_SUM: [u32; 20] = [
    0xBE84_25C1,
    0xD501_0001,
    0x0012_0E80,
    0x6402_02E9,
    0xDE54_C101,
    0x6402_02E9,
    0x9360_1201,
    0x6402_02E9,
    0x0009_2401,
    0x6402_02FA,
    0xFF09_4001,
    0xD778_0002,
    0x0201_0101,
    0x6402_0302,
    0xD760_0007,
    0x0001_4101,
    0x6402_0207,
    0xD760_0007,
    0x0001_0101,
    0xBEFE_0404,
];

/// A console wave64 compute program in a group of 64 threads: root constants in `s0..s3`,
/// the table of a raw buffer in `s4` (its descriptor loaded to `s[8:11]`), then `body`, then
/// `v1` stored to the buffer (where the body ends with a wave sum: the sum in `s7`, as the
/// title reads it, moved to `v1`). Through [`super::emit`] (its retries included), as on a host of
/// 64-lane waves.
fn translated(body: &[u32]) -> Result<HostShader, ShaderError> {
    let mut words = vec![s_mov_b32(5, 0x80)];
    words.extend_from_slice(&s_load_dwordx4(8, 4));
    words.extend_from_slice(body);
    words.extend_from_slice(&buffer_store_dword(1, 8));
    words.push(S_ENDPGM);
    let native = NativeProgram {
        stage: HwStage::Cs,
        wave64: true,
        vgprs: 16,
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
        ],
        used: vec![UsedResource {
            kind: ResourceType::Uav,
            root: RootType::Table,
            table_offset_dwords: 0,
            lower_bound: 0,
            stride: 0,
            dwords: 4,
            user_data: 4,
            slot: 1,
        }],
        io: StageIo::Cs(ComputeIo {
            rsrc2: 5 << 1,
            threads: [64, 1, 1],
        }),
        code: words.iter().flat_map(|w| w.to_le_bytes()).collect(),
    };
    let was = lower::TEST_HOST_WAVE.replace(Some(64));
    let r = (|| {
        let p = ir::build(&native.code, native.wave64, native.vgprs)?;
        let st = structure::structure(&p)?;
        let res = resource::track(&p, &native.layout, native.stage, Some(&st))?;
        let io = io::raise(&p, &native)?;
        let c = crate::dxbc::Container {
            digest: [0; 16],
            version: (0, 0),
            size: 0,
            parts: Vec::new(),
            raw: &[],
        };
        super::emit(&c, &native, &p, &st, &io, &res)
    })();
    lower::TEST_HOST_WAVE.set(was);
    r
}

/// The DXIL operations (`dx.op.*`) a translation calls.
fn ops(dxil: &[u8]) -> Vec<String> {
    let mut names: Vec<String> = lower::int_image_load_tests::dxil_names(dxil)
        .into_iter()
        .filter(|n| n.starts_with("dx.op."))
        .collect();
    names.sort();
    names.dedup();
    names
}

/// A model of the console's tree (`wave::buddies`: lanes 2k and 2k+1, then pairs of those,
/// ... then the two halves) over 64 terms, the lanes outside `here` +0, and of the lowering:
/// each lane here adds, step by step, the partial sum of the first lane here of its
/// partner's run of 2^step lanes, +0 where that run has no lane here. `add` is commutative
/// and not associative, as `v_add_f16` is: the order of the additions shows.
#[test]
fn a_sum_read_from_the_first_lane_here_of_each_run_is_the_console_tree() {
    let add = |a: f32, b: f32| a + b;
    let mut seed = 0x2545_F491_4F6C_DD1Du64;
    let mut next = || {
        seed ^= seed << 13;
        seed ^= seed >> 7;
        seed ^= seed << 17;
        seed
    };
    for round in 0..2000 {
        let here: u64 = match round {
            0 => u64::MAX,
            1 => 1,
            2 => 1 << 63,
            3 => 0xFFFF_FFFF_0000_0000,
            _ => next() & next() | 1 << (next() % 64),
        };
        let terms: Vec<f32> = (0..64)
            .map(|_| (next() % 2_000_001) as f32 / 977.0 - 1000.0)
            .collect();
        let term = |l: usize| if here >> l & 1 != 0 { terms[l] } else { 0.0 };
        // the console: the balanced tree over all 64 lanes
        let mut level: Vec<f32> = (0..64).map(term).collect();
        while level.len() > 1 {
            level = level.chunks(2).map(|p| add(p[0], p[1])).collect();
        }
        let console = level[0];
        // the lowering
        let mut sum: Vec<f32> = (0..64).map(term).collect();
        for step in 0..6 {
            let before = sum.clone();
            for lane in (0..64).filter(|&l| here >> l & 1 != 0) {
                let base = (lane ^ 1 << step) & !((1 << step) - 1);
                let run = here >> base & ((1u64 << (1 << step)) - 1);
                let theirs = if run == 0 {
                    0.0
                } else {
                    before[base + run.trailing_zeros() as usize]
                };
                sum[lane] = add(before[lane], theirs);
            }
        }
        for lane in (0..64).filter(|&l| here >> l & 1 != 0) {
            assert_eq!(
                sum[lane].to_bits(),
                console.to_bits(),
                "lanes {here:#x}, lane {lane}"
            );
        }
    }
}

/// The title's sum where every lane runs is the plain butterfly of lane reads; behind a bound
/// check (`v_cmpx_gt_u32`, lanes past the bound elsewhere) it translates too, the lanes here
/// taken from a ballot.
#[test]
fn a_16_bit_wave_sum_where_not_every_lane_runs_translates_on_a_64_lane_host() {
    let mut every = vec![vop1(0x01, 7, 256)]; // v_mov_b32 v7, v0
    every.extend_from_slice(&TITLE_HALF_SUM);
    every.push(vop1(0x01, 1, 7)); // v_mov_b32 v1, s7
    let every = translated(&every).expect("every lane runs");
    let every = ops(&every.dxil);
    assert!(
        every.iter().any(|o| o.starts_with("dx.op.waveReadLaneAt")),
        "{every:?}"
    );
    assert!(
        !every
            .iter()
            .any(|o| o.starts_with("dx.op.waveActiveBallot")),
        "{every:?}"
    );

    let mut bounded = vec![
        vop1(0x01, 7, 256),
        BOUND,
        s_cbranch_execz(TITLE_HALF_SUM.len() as u32 + 1),
    ];
    bounded.extend_from_slice(&TITLE_HALF_SUM);
    bounded.push(vop1(0x01, 1, 7)); // v_mov_b32 v1, s7
    let bounded = translated(&bounded).expect("behind the bound check");
    let bounded = ops(&bounded.dxil);
    assert!(
        bounded
            .iter()
            .any(|o| o.starts_with("dx.op.waveActiveBallot")),
        "{bounded:?}"
    );
    assert!(
        bounded
            .iter()
            .any(|o| o.starts_with("dx.op.waveReadLaneAt")),
        "{bounded:?}"
    );
    assert!(
        bounded.iter().any(|o| o.starts_with("dx.op.unaryBits")),
        "{bounded:?}"
    );
}

/// A lane mask with lanes outside EXEC where it is written (`s_not_b64` of the compare that
/// made the region) parked in lanes 4 and 5 of `v10`, lane 4 holding another scalar later,
/// restored and read as a mask (`v_cndmask_b32`). The pair moves as one 64-bit register on a
/// host of 64-lane waves too, so no half of it is read as a number.
#[test]
fn a_mask_parked_in_lanes_that_hold_other_scalars_translates_on_a_64_lane_host() {
    let mut region = vec![s_not_b64(24, VCC)];
    region.extend_from_slice(&writelane(10, 24, 4));
    region.extend_from_slice(&writelane(10, 25, 5));
    region.push(vop1(0x01, 2, 129)); // v_mov_b32 v2, 1
    region.extend_from_slice(&readlane(26, 10, 4));
    region.extend_from_slice(&readlane(27, 10, 5));
    region.extend_from_slice(&writelane(10, 30, 4));
    region.extend_from_slice(&readlane(31, 10, 4));
    region.extend_from_slice(&vop3(0x101, 1, 128, 129, 26)); // v_cndmask_b32 v1, 0, 1, s[26:27]
    let mut body = vec![
        vopc(0xC4, 0, 0),
        s_and_saveexec_vcc64(20),
        s_cbranch_execz(region.len() as u32),
    ];
    body.extend_from_slice(&region);
    body.push(s_or_exec64(20));
    translated(&body).expect("the parked mask");
}

#[cfg(windows)]
/// VOP2 `op vdst, src0, v<vsrc1>` (`src0`: 0..105 an SGPR, 128.. an inline constant, 255 a
/// literal in the next dword, 256.. a VGPR).
const fn vop2(op: u32, vdst: u32, vsrc1: u32, src0: u32) -> u32 {
    op << 25 | vdst << 17 | vsrc1 << 9 | src0
}

/// The title's wave sum behind a lane mask, run where the host's waves have 64 lanes. From the
/// root constants: lane `l` runs where `l ^ s3 < s0`, and its term is a 16-bit float of
/// magnitude 2 to 32 (sign, two exponent bits and the mantissa from a hash of `l`, `s1` and
/// `s2`; its high half 0). The stored dword is [`console_sum`]'s sum.
#[cfg(windows)]
fn masked_half_sum() -> Vec<u32> {
    let mut body = vec![
        vop2(0x0B, 8, 0, 1),       // v_mul_u32_u24 v8, s1, v0
        vop2(0x1D, 8, 8, 2),       // v_xor_b32 v8, s2, v8
        vop2(0x16, 9, 8, 128 + 5), // v_lshrrev_b32 v9, 5, v8
        vop2(0x1D, 8, 8, 256 + 9), // v_xor_b32 v8, v9, v8
        vop2(0x1B, 7, 8, 255),     // v_and_b32 v7, 0x8fff, v8
        0x8FFF,
        vop2(0x1C, 7, 7, 255), // v_or_b32 v7, 0x4000, v7
        0x4000,
        vop2(0x1D, 10, 0, 3), // v_xor_b32 v10, s3, v0
        vopc(0xD4, 0, 10),    // v_cmpx_gt_u32 s0, v10
        s_cbranch_execz(TITLE_HALF_SUM.len() as u32 + 1),
    ];
    body.extend_from_slice(&TITLE_HALF_SUM);
    body.push(vop1(0x01, 1, 7)); // v_mov_b32 v1, s7
    body
}

/// The lanes of [`masked_half_sum`] that run with root constants `c`.
#[cfg(windows)]
fn lanes_here(c: [u32; 4]) -> u64 {
    (0..64u32)
        .filter(|&l| l ^ c[3] < c[0])
        .fold(0, |m, l| m | 1 << l)
}

/// The console's sum for [`masked_half_sum`] (`v_add_f16`, round to nearest even, over the
/// tree of lanes 2k and 2k+1, then pairs of those, ... then the two halves), +0 from the
/// lanes that do not run. Each sum of two terms is exact in `f32` (multiples of 2^-9 below
/// 2^12) and then rounded to 11 significant bits once, as the 16-bit addition rounds it.
#[cfg(windows)]
fn console_sum(c: [u32; 4]) -> u16 {
    let term = |l: u32| {
        let mut h = l.wrapping_mul(c[1] & 0xFF_FFFF) ^ c[2];
        h ^= h >> 5;
        let b = (h & 0x8FFF) | 0x4000;
        let e = (b >> 10 & 0x1F) as i32 - 15;
        let m = 1.0 + (b & 0x3FF) as f32 / 1024.0;
        (if b & 0x8000 != 0 { -m } else { m }) * 2f32.powi(e)
    };
    let round = |x: f32| {
        if x == 0.0 {
            return x;
        }
        let e = (x.to_bits() >> 23 & 0xFF) as i32 - 127;
        let ulp = 2f32.powi(e - 10);
        (x / ulp).round_ties_even() * ulp
    };
    let here = lanes_here(c);
    let mut level: Vec<f32> = (0..64u32)
        .map(|l| if here >> l & 1 != 0 { term(l) } else { 0.0 })
        .collect();
    while level.len() > 1 {
        level = level.chunks(2).map(|p| round(p[0] + p[1])).collect();
    }
    let b = level[0].to_bits();
    let sign = (b >> 16 & 0x8000) as u16;
    if level[0] == 0.0 {
        return sign;
    }
    let e = (b >> 23 & 0xFF) as i32 - 127 + 15;
    assert!((1..31).contains(&e), "a normal 16-bit float: {}", level[0]);
    sign | (e as u16) << 10 | (b >> 13 & 0x3FF) as u16
}

/// [`masked_half_sum`] on each SM 6.6 device (hardware, WARP) whose waves can have 64 lanes,
/// against [`console_sum`]: masks with lanes 32 to 63 in part and none of lanes 0 to 31 (the
/// upper ballot word alone), single lanes, every lane, and random ones. Skipped where no such
/// device is (a host of 32-lane waves runs the 32-lane translation instead).
#[cfg(windows)]
#[test]
fn a_16_bit_wave_sum_where_not_every_lane_runs_is_the_console_tree_on_a_64_lane_gpu() {
    use windows::Win32::Graphics::Direct3D12::{
        D3D12_FEATURE_D3D12_OPTIONS1, D3D12_FEATURE_DATA_D3D12_OPTIONS1,
    };

    let shader = translated(&masked_half_sum()).expect("the masked sum");
    let mut seed = 0x9E37_79B9_7F4A_7C15u64;
    let mut next = || {
        seed ^= seed << 13;
        seed ^= seed >> 7;
        seed ^= seed << 17;
        seed as u32
    };
    let mut cases: Vec<[u32; 4]> = vec![
        [64, 0x9E37, 0x1234, 0],  // every lane
        [40, 0x9E37, 0x1234, 0],  // 0..=39: lanes 32 to 39 of the upper word
        [10, 0x9E37, 0x1234, 32], // 32..=41: the upper word only
        [6, 0x51ED, 0xBEEF, 63],  // 58..=63
        [1, 0x51ED, 0xBEEF, 47],  // lane 47 alone
        [1, 0x51ED, 0xBEEF, 0],   // lane 0 alone
        [33, 0x0F1D, 0x7777, 0x15],
        [17, 0x0F1D, 0x7777, 0x2A],
        [48, 0x0F1D, 0x7777, 0x3F],
    ];
    for _ in 0..64 {
        cases.push([1 + next() % 64, next() & 0xFF_FFFF, next(), next() % 64]);
    }
    let _one = super::host::GPU_TEST_LOCK
        .lock()
        .unwrap_or_else(|e| e.into_inner());
    let mut ran = 0;
    for (label, warp) in [("hardware", false), ("warp", true)] {
        let host = match super::buffer_tests::gpu::device(warp) {
            Ok(host) => host,
            Err(e) => {
                eprintln!("no SM 6.6 {label} device ({e}); skipped");
                continue;
            }
        };
        let mut o1 = D3D12_FEATURE_DATA_D3D12_OPTIONS1::default();
        // SAFETY: the structure is the feature's, and lives through the call.
        let lanes = unsafe {
            host.device.CheckFeatureSupport(
                D3D12_FEATURE_D3D12_OPTIONS1,
                (&raw mut o1).cast(),
                size_of_val(&o1) as u32,
            )
        }
        .map(|()| (o1.WaveLaneCountMin, o1.WaveLaneCountMax));
        if !matches!(lanes, Ok((min, max)) if min <= 64 && 64 <= max) {
            eprintln!("{label}: no 64-lane waves ({lanes:?}); skipped");
            continue;
        }
        let got = super::buffer_tests::gpu::run(&host, &shader, &cases, None)
            .unwrap_or_else(|e| panic!("{label}: {e}"));
        for (&c, got) in cases.iter().zip(got) {
            // (the terms' high halves are 0, so the stored dword's is too)
            let want = u32::from(console_sum(c));
            assert_eq!(
                got,
                want,
                "{label}: lanes {:#018x}, s1 {:#x}, s2 {:#x}: {got:#010x}, the console tree {want:#010x}",
                lanes_here(c),
                c[1],
                c[2]
            );
        }
        eprintln!(
            "{label}: {} masked sums equal the console tree",
            cases.len()
        );
        ran += 1;
    }
    if ran == 0 {
        eprintln!("no SM 6.6 device with 64-lane waves; not run");
    }
}
