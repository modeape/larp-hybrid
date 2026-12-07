//! Pipeline states. Both descriptions start as on PC: the root signature,
//! then the shader stages (five for graphics, one for compute); streams
//! carry the rest of the graphics state as subobjects of the standard
//! types.
//!
//! Host pipelines are made on a pipeline's first draw, not at creation:
//! The title creates some 60,000 pipelines in its first 20
//! seconds and draws with a few dozen (decision 0007, step 3). Shader
//! containers are shared by content hash and translated once, on first
//! use (decision 0003).
//!
//! shortcut: only vertex plus pixel pipelines from streams and compute
//! pipelines get host pipelines; mesh, tessellation and geometry stages,
//! and the plain graphics description, keep their containers only. The 32-byte
//! packet after the header stays zero: titles only copy it inline, which
//! our null command-list limits keep from running.
#![allow(clippy::not_unsafe_ptr_arg_deref)]

use std::collections::HashMap;
use std::mem::offset_of;
use std::sync::{Arc, Mutex, OnceLock};

use crate::object::{self, E_INVALIDARG, HRESULT, Iid, Object, PIPELINE, Table, This, guid};
use crate::resource::PAGEABLE_IIDS;

const PIPELINE_IIDS: [Iid; 4] = [
    guid(
        0x765a30f3,
        0xf624,
        0x4c6f,
        [0xa8, 0x28, 0xac, 0xe9, 0x48, 0x62, 0x24, 0x45],
    ),
    PAGEABLE_IIDS[0],
    PAGEABLE_IIDS[1],
    PAGEABLE_IIDS[2],
];

#[repr(C)]
pub(crate) struct Bytecode {
    code: *const u8,
    size: usize,
}

#[repr(C)]
pub(crate) struct GraphicsHead {
    root: This,
    /// Vertex, pixel, domain, hull, geometry.
    stages: [Bytecode; 5],
}

#[repr(C)]
pub(crate) struct ComputeHead {
    root: This,
    stage: Bytecode,
}

/// A shader container a title passed, shared by every pipeline with the
/// same bytes.
pub(crate) struct Shader {
    pub(crate) stage: &'static str,
    /// The first 8 bytes of its BLAKE3, as logged.
    pub(crate) hash: String,
    container: Vec<u8>,
    translated: OnceLock<Option<Translated>>,
    /// A pixel program's quad mask variant ([`Shader::quad_translated`]).
    quad: OnceLock<Option<Translated>>,
}

impl std::fmt::Debug for Shader {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "{} {}", self.stage, self.hash)
    }
}

/// Every container seen, by full content hash.
static SHADERS: Mutex<Option<HashMap<[u8; 32], Arc<Shader>>>> = Mutex::new(None);

/// For the memory lines: containers kept and their bytes, translations
/// kept and the bytes of their host code. None of them is ever let go.
static KEPT: [std::sync::atomic::AtomicU64; 4] = [const { std::sync::atomic::AtomicU64::new(0) }; 4];

/// What the shader table keeps in memory: containers and their bytes,
/// translations and their bytes.
#[cfg_attr(not(feature = "diagnostics"), allow(dead_code))]
pub(crate) fn kept() -> [u64; 4] {
    use std::sync::atomic::Ordering::Relaxed;
    [
        KEPT[0].load(Relaxed),
        KEPT[1].load(Relaxed),
        KEPT[2].load(Relaxed),
        KEPT[3].load(Relaxed),
    ]
}

/// The shared container for `bytes`.
fn shader(stage: &'static str, bytes: &[u8]) -> Arc<Shader> {
    shader_hashed(stage, bytes, blake3::hash(bytes))
}

/// `full` was computed from these bytes, not from a pipeline's short recorded name.
fn shader_hashed(stage: &'static str, bytes: &[u8], full: blake3::Hash) -> Arc<Shader> {
    let mut shaders = SHADERS.lock().unwrap_or_else(|e| e.into_inner());
    shaders
        .get_or_insert_with(HashMap::new)
        .entry(*full.as_bytes())
        .or_insert_with(|| {
            KEPT[0].fetch_add(1, std::sync::atomic::Ordering::Relaxed);
            KEPT[1].fetch_add(bytes.len() as u64, std::sync::atomic::Ordering::Relaxed);
            Arc::new(Shader {
                stage,
                hash: full.to_hex()[..16].to_owned(),
                container: bytes.to_vec(),
                translated: OnceLock::new(),
                quad: OnceLock::new(),
            })
        })
        .clone()
}

/// A translated shader and the console resources its code reads.
pub(crate) struct Translated {
    pub(crate) host: larp_shader::emit::HostShader,
    pub(crate) used: Vec<larp_shader::UsedResource>,
    /// Whether the shader's code can store to buffer memory ([`stores`]);
    /// true when its code is not known.
    pub(crate) stores: bool,
    /// Whether it can store through raw addresses ([`stores_by_address`]);
    /// true when its code is not known.
    pub(crate) stores_by_address: bool,
    /// Whether it can store to textures through unordered access
    /// ([`stores_images`]); true when its code is not known.
    pub(crate) stores_images: bool,
    /// A compute program's thread-group size on the console (`numthreads`;
    /// a host group runs one console group, whatever its own size).
    pub(crate) threads: Option<[u32; 3]>,
    /// Its code is a replacement's (`crate::shader_replace`), not the translation's.
    pub(crate) replaced: bool,
}

impl Shader {
    /// The translation, made on first use; a shader that does not
    /// translate is logged once.
    pub(crate) fn translated(&self) -> Option<&Translated> {
        timed(&self.translated, || {
            let save_dir = std::env::var_os("LARP_SHADER_SAVE").map(std::path::PathBuf::from);
            self.translate_saving(save_dir.as_deref())
        })
    }

    fn translate_saving(&self, save_dir: Option<&std::path::Path>) -> Option<Translated> {
        let has_replacement = crate::shader_replace::has_replacement(&self.hash, self.stage);
        let zone = larp_tracy::zone!("shader translation", "{} {}", self.stage, self.hash);
        let initial = translate(&self.container, false, has_replacement);
        drop(zone);

        let mut pre_replace_dxil = None;
        let done = match initial {
            Ok(mut t) => {
                if has_replacement && save_dir.is_some() {
                    pre_replace_dxil = Some(t.host.dxil.clone());
                }
                let applied =
                    crate::shader_replace::apply(&self.hash, self.stage, &mut t.host);
                t.replaced = applied.is_some();
                if has_replacement && applied.is_none() {
                    let _zone =
                        larp_tracy::zone!("shader translation", "{} {}", self.stage, self.hash);
                    if let Ok(retranslated) = translate(&self.container, false, false) {
                        tracing::debug!(
                            stage = self.stage,
                            hash = %self.hash,
                            "shader: retranslated with RT site auto-discovery after replacement was not applied"
                        );
                        t = retranslated;
                    }
                }
                Ok(t)
            }
            Err(e) => {
                // A program that does not translate, with a replacement whose interface is made
                // from the console layout (`shader_replace::without_translation`).
                let mut without = false;
                let replaced_without =
                    if let Some(mut t) = untranslated(&self.container, &self.hash, self.stage) {
                        without = true;
                        let applied =
                            crate::shader_replace::apply(&self.hash, self.stage, &mut t.host);
                        t.replaced = applied.is_some();
                        t.replaced.then_some(t)
                    } else {
                        None
                    };
                if let Some(t) = replaced_without {
                    tracing::debug!(
                        stage = self.stage,
                        hash = %self.hash,
                        error = %e,
                        "shader: does not translate, its replacement is used without a translation"
                    );
                    Ok(t)
                } else {
                    let fallback = if has_replacement {
                        let _zone = larp_tracy::zone!(
                            "shader translation",
                            "{} {}",
                            self.stage,
                            self.hash
                        );
                        match translate(&self.container, false, false) {
                            Ok(retranslated) => {
                                tracing::debug!(
                                    stage = self.stage,
                                    hash = %self.hash,
                                    suppressed_error = %e,
                                    "shader: translated with RT site auto-discovery after replacement was not applied"
                                );
                                Ok(retranslated)
                            }
                            Err(retry_err) => Err(retry_err),
                        }
                    } else {
                        Err(e)
                    };
                    match fallback {
                        Ok(t) => Ok(t),
                        Err(_) if without => Err(
                            "it does not translate, and its replacement was refused".to_owned(),
                        ),
                        Err(err) => {
                            crate::shader_replace::untranslated(&self.hash, self.stage);
                            Err(err)
                        }
                    }
                }
            }
        };

        // `LARP_SHADER_SAVE=<dir>`: each shader as the title gave it (`.cdxil`) and as
        // translated (`.dxil`), by the hash crash reports name it with; keeps the translator's
        // output rather than a replacement's code.
        if let Some(dir) = save_dir {
            let _ = std::fs::create_dir_all(dir);
            let stem = format!("{}.{}", self.hash, self.stage);
            let _ = std::fs::write(dir.join(format!("{stem}.cdxil")), &self.container);
            let dxil = match &done {
                Ok(t) if !t.replaced => Some(t.host.dxil.as_slice()),
                Ok(_) => pre_replace_dxil.as_deref(),
                Err(_) => None,
            };
            if let Some(dxil) = dxil {
                let _ = std::fs::write(dir.join(format!("{stem}.dxil")), dxil);
            }
        }
        if let Ok(t) = &done {
            crate::halves::translated(&self.hash, self.stage, &t.host);
            #[cfg(feature = "diagnostics")]
            if let [made, left] = t.host.lds_meetings
                && made + left > 0
            {
                use std::sync::atomic::Ordering::Relaxed;
                LDS_MEETINGS[0].fetch_add(1, Relaxed);
                LDS_MEETINGS[1].fetch_add(u64::from(made), Relaxed);
                LDS_MEETINGS[2].fetch_add(u64::from(left), Relaxed);
                tracing::debug!(
                    hash = %self.hash,
                    made,
                    left,
                    "console waves in two host waves: LDS meetings made, and left out where no LDS write lies \
                     since they met"
                );
            }
            KEPT[2].fetch_add(1, std::sync::atomic::Ordering::Relaxed);
            KEPT[3].fetch_add(t.host.dxil.len() as u64, std::sync::atomic::Ordering::Relaxed);
        }
        match &done {
            Ok(t) => tracing::trace!(
                stage = self.stage,
                hash = %self.hash,
                user_data = t.host.user_data.len(),
                samplers = t.host.samplers.len(),
                "shader: translated"
            ),
            Err(e) => tracing::warn!(
                stage = self.stage,
                hash = %self.hash,
                error = %e,
                "shader: does not translate, its pipelines' draws are dropped"
            ),
        }
        if let Some(e) = larp_shader::emit::live_quads_fell_back() {
            tracing::debug!(
                hash = %self.hash,
                error = %e,
                "killed lanes: leave at the kill in this program, which does not translate with them going on \
                 with their quad"
            );
        }
        #[cfg(feature = "diagnostics")]
        if done.is_ok() && self.stage == "pixel" {
            let kills = larp_shader::emit::live_quad_kills(&self.container);
            if kills > 0 {
                use std::sync::atomic::Ordering::Relaxed;
                LIVE_QUADS[0].fetch_add(1, Relaxed);
                LIVE_QUADS[1].fetch_add(kills as u64, Relaxed);
                tracing::trace!(hash = %self.hash, kills, "killed lanes go on with their quad");
            }
        }
        #[cfg(feature = "diagnostics")]
        if done.is_ok() {
            use std::sync::atomic::Ordering::Relaxed;
            for (k, n) in larp_shader::emit::lane_reads(&self.container).into_iter().enumerate() {
                if n > 0 {
                    LANE_READS[2 * k].fetch_add(1, Relaxed);
                    LANE_READS[2 * k + 1].fetch_add(n as u64, Relaxed);
                }
            }
        }
        done.ok()
    }

    /// A pixel program's quad mask variant, made on first use: its translation
    /// that begins by killing the pixels the draw's quad sample mask leaves out
    /// and is depth-tested after it runs
    /// (`larp_shader::emit::translate_quad_masked`). None for other stages, for
    /// a program that does not translate, and for one whose code is a
    /// replacement's (a replacement has no variant): its draws with a quad
    /// sample mask are drawn whole. Each is said once.
    pub(crate) fn quad_translated(&self) -> Option<&Translated> {
        timed(
            &self.quad,
            || {
                if self.stage != "pixel" || self.translated()?.replaced {
                    if self.stage == "pixel" {
                        tracing::warn!(
                            hash = %self.hash,
                            "quad mask variant: none for a replaced pixel program, its draws with a quad sample \
                             mask are drawn whole"
                        );
                    }
                    return None;
                }
                let zone = larp_tracy::zone!("shader translation (quad mask variant)", "{}", self.hash);
                let done = translate(&self.container, true, false);
                drop(zone);
                match done {
                    Ok(t) => {
                        let first = depth_first(&self.container);
                        let stores = t.stores || t.stores_images;
                        tracing::trace!(
                            hash = %self.hash,
                            depth_tested_first_on_the_console = first,
                            stores,
                            "quad mask variant: translated"
                        );
                        #[cfg(feature = "diagnostics")]
                        crate::draw::quad_variant_translated(first, stores);
                        Some(t)
                    }
                    Err(e) => {
                        tracing::warn!(
                            hash = %self.hash,
                            error = %e,
                            "quad mask variant: does not translate, draws with a quad sample mask are drawn whole"
                        );
                        None
                    }
                }
            },
        )
    }
}

/// The time taken to have a shader's translation (or its quad mask
/// variant's), in ns since the start: by the thread that made it (with the
/// cache's read and the console program's parse; a variant's includes its
/// program's translation where that was made for it), and by threads that
/// waited for another's to be made. Read by the "host pipelines: all made" line.
pub(crate) static TRANSLATION_NS: [std::sync::atomic::AtomicU64; 2] =
    [const { std::sync::atomic::AtomicU64::new(0) }; 2];

/// `cell`'s translation, made by `init` on first use, its time counted in
/// [`TRANSLATION_NS`] unless it was there already.
fn timed(cell: &OnceLock<Option<Translated>>, init: impl FnOnce() -> Option<Translated>) -> Option<&Translated> {
    if let Some(t) = cell.get() {
        return t.as_ref();
    }
    let began = std::time::Instant::now();
    let mut made_here = false;
    let t = cell.get_or_init(|| {
        made_here = true;
        init()
    });
    let ns = u64::try_from(began.elapsed().as_nanos()).unwrap_or(u64::MAX);
    TRANSLATION_NS[usize::from(!made_here)].fetch_add(ns, std::sync::atomic::Ordering::Relaxed);
    t.as_ref()
}

/// Whether the console depth-tests the pixel program of `container` before it
/// runs (its depth control's test-before-the-program bit, 12, with no depth,
/// stencil or coverage export, bits 0 to 2 and 8). For the diagnostics'
/// counts: the translation declares such a program early depth and stencil
/// to the host unless its outputs' kinds forbid it (`larp_shader`
/// `lower::early_depth`), and its quad mask variant does not.
fn depth_first(container: &[u8]) -> bool {
    use larp_shader::{Container, FourCC, HwStage, native::StageIo};
    let Some(programs) = Container::parse(container)
        .ok()
        .and_then(|c| larp_shader::native_programs(c.part(FourCC::DXIL)?.data).ok())
    else {
        return false;
    };
    programs.iter().any(|p| {
        matches!((p.stage, &p.io), (HwStage::Ps, StageIo::Ps { db_shader_control, .. })
            if db_shader_control & 1 << 12 != 0 && db_shader_control & (0b111 | 1 << 8) == 0)
    })
}

/// The pixel stage of the quad mask variant of a pipeline that has none, for
/// its first stage `first` (`larp_shader::emit::quad_mask_ps`): it reads
/// nothing of the title's and stores nothing.
pub(crate) fn quad_mask_stage(first: &Shader) -> Option<Arc<Shader>> {
    let host = match larp_shader::emit::quad_mask_ps(&first.translated()?.host.dxil) {
        Ok(host) => host,
        Err(e) => {
            tracing::warn!(first = %first.hash, error = %e, "quad mask variant: no pixel stage made");
            return None;
        }
    };
    let translated = OnceLock::new();
    let _ = translated.set(Some(Translated {
        host,
        used: Vec::new(),
        stores: false,
        stores_by_address: false,
        stores_images: false,
        threads: None,
        replaced: false,
    }));
    Some(Arc::new(Shader {
        stage: "pixel",
        // (not a program's hash: nothing is found by it)
        hash: format!("{}-quad-mask", first.hash),
        container: Vec::new(),
        translated,
        quad: OnceLock::new(),
    }))
}

/// For a program that does not translate, what its replacement binds when
/// the folder has one with an interface (`shader_replace::without_translation`),
/// and the console resources its code reads, as [`translate`] gives them.
fn untranslated(container: &[u8], hash: &str, stage: &str) -> Option<Translated> {
    use larp_shader::{Container, FourCC};
    let c = Container::parse(container).ok()?;
    let programs = larp_shader::native_programs(c.part(FourCC::DXIL)?.data).ok()?;
    use larp_shader::HwStage;
    let native = programs.iter().find(|p| matches!(p.stage, HwStage::Vs | HwStage::Ps | HwStage::Ms | HwStage::Cs))?;
    let host = crate::shader_replace::without_translation(hash, stage, native)?;
    Some(native_half(host, programs))
}

/// The translation of `container`, or with `quad_masked` its quad mask variant
/// (`larp_shader::emit::translate_quad_masked`).
fn translate(
    container: &[u8],
    quad_masked: bool,
    without_autodiscover: bool,
) -> Result<Translated, String> {
    use larp_shader::{Container, FourCC};
    // The translation depends on it (a view index past a capped heap).
    crate::descriptor::host::probe_view_limit();
    let c = Container::parse(container).map_err(|e| e.to_string())?;
    let programs = match c.part(FourCC::DXIL) {
        Some(part) => larp_shader::native_programs(part.data).map_err(|e| e.to_string())?,
        None => Vec::new(),
    };
    let host = if quad_masked {
        crate::shader_cache::host_shader_quad_masked(container)?
    } else if without_autodiscover {
        crate::shader_cache::host_shader_without_autodiscover(container)?
    } else {
        crate::shader_cache::host_shader(container)?
    };
    Ok(native_half(host, programs))
}

/// [`Translated`] of `host` and the console programs of its container.
fn native_half(host: larp_shader::emit::HostShader, programs: Vec<larp_shader::NativeProgram>) -> Translated {
    use larp_shader::HwStage;
    let stores = programs.is_empty() || programs.iter().any(stores);
    let stores_by_address = programs.is_empty() || programs.iter().any(stores_by_address);
    let stores_images = programs.is_empty() || programs.iter().any(stores_images);
    let threads = programs.iter().find_map(|p| match p.io {
        larp_shader::native::StageIo::Cs(cs) => Some(cs.threads),
        _ => None,
    });
    let used = programs
        .into_iter()
        .find(|p| {
            matches!(
                p.stage,
                HwStage::Vs | HwStage::Ps | HwStage::Ms | HwStage::Cs
            )
        })
        .map(|p| p.used)
        .unwrap_or_default();
    Translated { host, used, stores, stores_by_address, stores_images, threads, replaced: false }
}

/// The console's ray-tracing structure builder (`XboxBvhBuilder.dll`; its programs are the
/// ones with a spilled user-data table) never runs: its calls are answered by host structures
/// (`crate::bvh`), so its stages are dispatched only when those calls are not hooked. Its
/// pipelines are created by the DLL as any other; none gets a host pipeline, and a dispatch of
/// one is dropped (`draw.rs`).
/// Whether `shaders` are a pipeline of the structure builder.
fn of_builder(shaders: &[Arc<Shader>]) -> bool {
    use larp_shader::{Container, FourCC};
    let [shader] = shaders else { return false };
    if shader.stage != "compute" {
        return false;
    }
    let Ok(c) = Container::parse(&shader.container) else {
        return false;
    };
    c.part(FourCC::DXIL)
        .and_then(|part| larp_shader::native_programs(part.data).ok())
        .is_some_and(|programs| programs.iter().any(larp_shader::spill::is_spilled))
}

/// Whether the title's pipeline `this` is one of the structure builder's.
pub(crate) fn is_builder(this: This) -> bool {
    !this.is_null() && pipeline(this).builder
}

/// Whether a console program can store to buffer memory: it has a buffer,
/// typed-buffer, scalar-memory, flat or global store or atomic, or code
/// that is not all known (an instruction of those kinds outside our table,
/// an indirect jump, code that does not decode). Stores to textures
/// (image instructions) and to the program's own scratch memory do not
/// count: neither reaches a buffer's host copy. After upstream #413,
/// which leaves scalar-memory stores out and counts image stores.
fn stores(program: &larp_shader::NativeProgram) -> bool {
    use larp_shader::gfx10::{Encoding, decode};
    let Ok(code) = decode(&program.code) else {
        return true;
    };
    code.iter().any(|i| {
        let name = i.name();
        match i.encoding {
            Encoding::Mubuf
            | Encoding::Mtbuf
            | Encoding::Smem
            | Encoding::Flat
            | Encoding::Global => name.is_none_or(|n| {
                (n.contains("store") || n.contains("atomic")) && !n.contains("scratch")
            }),
            Encoding::Sop1 => name.is_none_or(|n| matches!(n, "s_setpc_b64" | "s_swappc_b64")),
            _ => false,
        }
    })
}

/// Whether a console program can store to a texture through unordered
/// access: an image store or atomic, or code that does not decode. With
/// [`stores`] these are all of a program's unordered-access writes.
fn stores_images(program: &larp_shader::NativeProgram) -> bool {
    use larp_shader::gfx10::{Encoding, decode};
    let Ok(code) = decode(&program.code) else {
        return true;
    };
    code.iter().any(|i| {
        matches!(i.encoding, Encoding::Mimg) && i.name().is_none_or(|n| n.contains("store") || n.contains("atomic"))
    })
}

/// Whether a console program can store through a raw address (title
/// memory by address, `memory.rs`): a flat, global or scalar-memory store
/// or atomic, or code that is not all known. A program that reads by
/// address and stores only through its views writes no copy of title
/// memory by address.
fn stores_by_address(program: &larp_shader::NativeProgram) -> bool {
    use larp_shader::gfx10::{Encoding, decode};
    let Ok(code) = decode(&program.code) else {
        return true;
    };
    code.iter().any(|i| {
        let name = i.name();
        match i.encoding {
            Encoding::Smem | Encoding::Flat | Encoding::Global => {
                name.is_none_or(|n| (n.contains("store") || n.contains("atomic")) && !n.contains("scratch"))
            }
            Encoding::Sop1 => name.is_none_or(|n| matches!(n, "s_setpc_b64" | "s_swappc_b64")),
            _ => false,
        }
    })
}

#[repr(C)]
struct Pipeline {
    object: Object,
    packet: [u32; 8],
    /// Each used stage's container.
    shaders: Vec<Arc<Shader>>,
    /// Whether a list has bound it yet (its shaders are logged then).
    bound: std::sync::atomic::AtomicBool,
    /// What its host pipeline is made from, and the host pipeline once made
    /// (by a worker: the title may release the pipeline meanwhile).
    host: Arc<make::Pending>,
    /// Its quad mask variant's ([`quad_pipeline`]): the one queued at the
    /// start if the list had it (`make::listed`), else queued when a draw
    /// first asks for it.
    quad: OnceLock<Arc<make::Pending>>,
    /// One of the ray-tracing structure builder's ([`of_builder`]): never made nor run.
    builder: bool,
}
const _: () = assert!(offset_of!(Pipeline, packet) == 0x10);

/// Stage names, in description order.
const GRAPHICS_STAGES: [&str; 5] = ["vertex", "pixel", "domain", "hull", "geometry"];

fn pipeline<'a>(this: This) -> &'a Pipeline {
    // SAFETY: the title passes one of our pipelines.
    unsafe { &*this.cast::<Pipeline>() }
}

/// List method: logs each pipeline's shaders the first time a list binds
/// it, so a run lists the shaders its frames need first.
pub(crate) fn bound(this: This) {
    if this.is_null() {
        return;
    }
    let p = pipeline(this);
    if p.bound.swap(true, std::sync::atomic::Ordering::Relaxed) {
        return;
    }
    let frame = crate::frame::current();
    for shader in &p.shaders {
        tracing::trace!(pipeline = ?this, frame, stage = shader.stage, size = shader.container.len(), hash = %shader.hash, "pipeline: first bind");
    }
}

/// The host pipeline of a title pipeline; `None` if one of its shaders does
/// not translate, the host refuses it, or it is still being made (its first
/// use starts that, see [`make`]).
pub(crate) fn host_pipeline<'a>(this: This) -> Option<&'a host::HostPipeline> {
    if this.is_null() {
        return None;
    }
    make::ready(&pipeline(this).host)
}

/// The quad mask variant of a title pipeline's host pipeline: its pixel
/// program's variant in place of the program (`Shader::quad_translated`), or a
/// pixel stage that kills by the mask where it has none, and the sample mask
/// all enabled (the quad mask takes the pipeline's place). Queued on first use;
/// `None` while it is being made, or if it cannot be made.
pub(crate) fn quad_pipeline<'a>(this: This) -> Option<&'a host::HostPipeline> {
    if this.is_null() {
        return None;
    }
    let p = pipeline(this);
    make::ready(p.quad.get_or_init(|| make::shared(make::Pending::quad_of(&p.host))))
}

/// Host pipelines queued and not made yet.
pub(crate) fn making() -> u64 {
    make::waiting()
}

/// Host pipelines, for the performance panel: made (compiled by the
/// driver) and loaded from the library since the start; being made now (our
/// translation and the driver's compile), and queued and not made yet.
pub(crate) fn host_counts() -> [u64; 4] {
    use std::sync::atomic::Ordering::Relaxed;
    [blobs::MADE.load(Relaxed), blobs::LOADED.load(Relaxed), make::making_now(), make::waiting()]
}

/// Draws and dispatches dropped since the last [`take_drops`], by reason
/// (diagnostics).
#[cfg(feature = "diagnostics")]
static DROPS: Mutex<Option<HashMap<String, u64>>> = Mutex::new(None);

/// Shader hashes as printed in the pipeline diagnostics.
fn parse_skip_hashes(value: &str) -> Vec<String> {
    value
        .split(',')
        .map(str::trim)
        .filter(|hash| !hash.is_empty())
        .filter_map(|hash| {
            if hash.len() == 16 && hash.bytes().all(|byte| byte.is_ascii_hexdigit()) {
                Some(hash.to_ascii_lowercase())
            } else {
                tracing::warn!(
                    hash,
                    "LARP_SKIP_PIPELINES: expects 16-digit shader hashes, this one is ignored"
                );
                None
            }
        })
        .collect()
}

fn skipped_shader(shaders: &[Arc<Shader>]) -> Option<&str> {
    static HASHES: OnceLock<Vec<String>> = OnceLock::new();
    let hashes = HASHES.get_or_init(|| {
        let value = std::env::var("LARP_SKIP_PIPELINES").unwrap_or_default();
        parse_skip_hashes(&value)
    });
    if hashes.is_empty() {
        return None;
    }
    shaders
        .iter()
        .find(|shader| hashes.contains(&shader.hash))
        .map(|shader| shader.hash.as_str())
}

pub(crate) fn is_skipped(this: This) -> bool {
    !this.is_null() && skipped_shader(&pipeline(this).shaders).is_some()
}

/// Counts a draw or dispatch of `this` intentionally skipped or dropped
/// for want of a host pipeline (diagnostics).
#[cfg(feature = "diagnostics")]
pub(crate) fn note_drop(this: This) {
    let why = if this.is_null() {
        Some("no pipeline set".to_owned())
    } else {
        let p = pipeline(this);
        skipped_shader(&p.shaders)
            .map(|hash| format!("skipped shader {hash}"))
            .or_else(|| {
                let why = make::missing(&p.host);
                if why.as_deref() == Some("being made") {
                    make::note_dropped(&p.host);
                }
                why
            })
    };
    if let Some(why) = why {
        note_why_of(this, why);
    }
}

/// Counts a draw or dispatch dropped for `why` (diagnostics).
#[cfg(feature = "diagnostics")]
pub(crate) fn note_why(why: String) {
    note_why_of(std::ptr::null_mut(), why);
}

/// [`note_why`] for a draw or dispatch of `this`: its listing line names
/// the pipeline's programs (and whether they are the structure builder's).
#[cfg(feature = "diagnostics")]
pub(crate) fn note_why_of(this: This, why: String) {
    crate::capture::op(0, || {
        let mut line = format!("DROPPED {why}");
        if !this.is_null() {
            let p = pipeline(this);
            for shader in &p.shaders {
                line.push_str(" | ");
                line.push_str(&shader.hash);
                if p.builder {
                    line.push_str(" (the structure builder's)");
                }
            }
        }
        line
    });
    let mut drops = DROPS.lock().unwrap_or_else(|e| e.into_inner());
    *drops.get_or_insert_with(HashMap::new).entry(why).or_default() += 1;
}

/// The drops counted since the last call, most first (diagnostics).
#[cfg(feature = "diagnostics")]
pub(crate) fn take_drops() -> Vec<(String, u64)> {
    let drops = DROPS.lock().unwrap_or_else(|e| e.into_inner()).take();
    let mut drops: Vec<(String, u64)> = drops.into_iter().flatten().collect();
    // Frame reports only show the first 40 reasons. Keep ties ordered so
    // a HashMap iteration order change cannot change which reasons appear.
    drops.sort_unstable_by(|a, b| b.1.cmp(&a.1).then_with(|| a.0.cmp(&b.0)));
    drops
}

/// The stage's container, if it has one.
fn copy(stage: &'static str, code: &Bytecode) -> Option<Arc<Shader>> {
    if code.code.is_null() || code.size == 0 {
        return None;
    }
    // SAFETY: the title passes `size` bytes of shader code.
    Some(shader(stage, unsafe {
        std::slice::from_raw_parts(code.code, code.size)
    }))
}

fn hand_out(
    shaders: Vec<Arc<Shader>>,
    graphics: Option<Arc<host::GraphicsState>>,
    mut record: created::Record,
    iid: *const Iid,
    out: *mut This,
) -> HRESULT {
    tracing::trace!(?shaders, "pipeline: created");
    let host = make::Pending::new(shaders.clone(), graphics);
    let builder = of_builder(&shaders);
    // The structure builder's are never made; every other is queued for
    // the workers now, and listed for the next start.
    let host = if builder || shaders.is_empty() {
        Arc::new(host)
    } else {
        for s in &shaders {
            record.shader(s);
        }
        created::note(host.key(), &record, &shaders);
        make::created(host)
    };
    let quad = OnceLock::new();
    let pipeline = Box::new(Pipeline {
        object: Object::new(&FUNCTIONS),
        packet: [0; 8],
        host,
        quad,
        builder,
        shaders,
        bound: std::sync::atomic::AtomicBool::new(false),
    });
    object::hand_out(PIPELINE, pipeline, iid, &PIPELINE_IIDS, out)
}

/// Device method.
pub(crate) extern "system" fn create_graphics(
    _: This,
    desc: *const GraphicsHead,
    iid: *const Iid,
    out: *mut This,
) -> HRESULT {
    // SAFETY: the title passes a description (null is tolerated).
    let Some(desc) = (unsafe { desc.as_ref() }) else {
        return E_INVALIDARG;
    };
    let stages = GRAPHICS_STAGES.iter().zip(&desc.stages);
    let shaders = stages.filter_map(|(s, c)| copy(s, c)).collect();
    hand_out(shaders, None, created::Record::new(false), iid, out)
}

/// Device method.
pub(crate) extern "system" fn create_compute(
    _: This,
    desc: *const ComputeHead,
    iid: *const Iid,
    out: *mut This,
) -> HRESULT {
    // SAFETY: the title passes a description (null is tolerated).
    let Some(desc) = (unsafe { desc.as_ref() }) else {
        return E_INVALIDARG;
    };
    hand_out(
        copy("compute", &desc.stage).into_iter().collect(),
        None,
        created::Record::new(false),
        iid,
        out,
    )
}

/// Device method 0x1f0: the plain compute description plus console
/// extensions `(desc, extension count, extensions, iid, out)`.
/// shortcut: the extensions (console shader settings) are ignored, as is
/// the rest of the description.
pub(crate) extern "system" fn create_compute_x(
    this: This,
    desc: *const ComputeHead,
    _extensions: u32,
    _extended: *const u8,
    iid: *const Iid,
    out: *mut This,
) -> HRESULT {
    create_compute(this, desc, iid, out)
}

/// A pipeline described as a stream: its size and the subobjects, each a
/// type then its data, padded to 8 bytes before the next subobject.
#[repr(C)]
pub(crate) struct StreamDesc {
    size: usize,
    stream: *const u8,
}

/// A subobject type's size (type included), and the stage it is if it is a
/// shader. The console numbers amplification and mesh shaders 23 and 24
/// (PC: 24 and 25); its own types from 25 on are not sized yet.
fn subobject(kind: u32) -> Option<(usize, Option<&'static str>)> {
    let stage = |name| Some((24, Some(name)));
    match kind {
        1 => stage("vertex"),
        2 => stage("pixel"),
        3 => stage("domain"),
        4 => stage("hull"),
        5 => stage("geometry"),
        6 => stage("compute"),
        23 => stage("amplification"),
        24 => stage("mesh"),
        0 => Some((16, None)),
        12 | 19 => Some((24, None)),
        7 | 15 => Some((40, None)),
        8 => Some((336, None)),
        10 => Some((48, None)),
        11 => Some((56, None)),
        17 => Some((16, None)),
        21 => Some((64, None)),
        22 => Some((32, None)),
        9 | 13 | 14 | 16 | 18 | 20 => Some((8, None)),
        _ => None,
    }
}

/// Bytes of a subobject the reader uses, excluding its trailing alignment.
/// Blend and sample-description subobjects are padded to 8 bytes for the next
/// subobject, but the final subobject need not include that padding.
fn subobject_data_size(kind: u32, padded_size: usize) -> usize {
    let data_size = match kind {
        8 => std::mem::size_of::<windows::Win32::Graphics::Direct3D12::D3D12_BLEND_DESC>(),
        17 => std::mem::size_of::<windows::Win32::Graphics::Dxgi::Common::DXGI_SAMPLE_DESC>(),
        _ => return padded_size,
    };
    4 + data_size
}

/// The exclusive end of a subobject. A missing alignment tail is allowed
/// only when the subobject's data ends exactly at the end of the stream.
fn subobject_end(at: usize, padded_size: usize, data_size: usize, total: usize) -> Option<usize> {
    let data_end = at.checked_add(data_size)?;
    let padded_end = at.checked_add(padded_size)?;
    if padded_end <= total {
        Some(padded_end)
    } else {
        (data_end == total).then_some(data_end)
    }
}
/// Device method: a pipeline from a stream; the shaders are kept, and the
/// graphics state for the host pipeline.
pub(crate) extern "system" fn create_stream(
    _: This,
    desc: *const StreamDesc,
    iid: *const Iid,
    out: *mut This,
) -> HRESULT {
    // SAFETY: the title passes a description (null is tolerated).
    let Some(desc) = (unsafe { desc.as_ref() }) else {
        return E_INVALIDARG;
    };
    if desc.stream.is_null() {
        return E_INVALIDARG;
    }
    let mut shaders = Vec::new();
    let mut graphics = host::GraphicsState::default();
    let mut record = created::Record::new(true);
    let mut at = 0;
    while desc
        .size
        .checked_sub(at)
        .is_some_and(|remaining| remaining >= 8)
    {
        // SAFETY: inside the stream the title passes.
        let kind = unsafe { desc.stream.add(at).cast::<u32>().read_unaligned() };
        let Some((size, stage)) = subobject(kind) else {
            tracing::warn!(
                kind,
                at,
                "pipeline subobject: of unknown size, the rest of the description is ignored"
            );
            break;
        };
        let data_size = subobject_data_size(kind, size);
        let Some(end) = subobject_end(at, size, data_size, desc.size) else {
            tracing::warn!(
                kind,
                at,
                size,
                data_size,
                total = desc.size,
                "pipeline subobject: truncated, the description is rejected"
            );
            return E_INVALIDARG;
        };
        if let Some(stage) = stage {
            // SAFETY: a shader subobject has its bytecode at +8.
            let code = unsafe { &*desc.stream.add(at + 8).cast::<Bytecode>() };
            shaders.extend(copy(stage, code));
        }
        // SAFETY: the subobject's data bytes, `data_size`, were checked above.
        unsafe {
            if graphics.read(kind, desc.stream.add(at)) {
                record.subobject(kind, desc.stream.add(at), data_size);
            }
        }
        at = end;
    }
    hand_out(shaders, Some(Arc::new(graphics)), record, iid, out)
}

extern "system" fn query(this: This, iid: *const Iid, out: *mut This) -> HRESULT {
    let found = object::is(iid, &PIPELINE_IIDS).then_some(this);
    object::answer(PIPELINE, iid, found, out)
}
extern "system" fn release(this: This) -> u32 {
    object::release_boxed::<Pipeline>(this)
}

/// IUnknown 3, object 4, device child 1, pipeline 3.
static FUNCTIONS: Table<24> = {
    let mut f = object::d3d12_object(object::missing_table::<PIPELINE, 24>());
    f[0] = query as *const ();
    f[2] = release as *const ();
    f[7] = object::parent_device as *const (); // 0x38
    Table(f)
};

mod blobs;
pub(crate) use blobs::{WindowsIdentity, set_windows_identity};
mod created;
pub(crate) mod host;
mod make;
mod manifest;
pub(crate) mod samplers;

/// Has the blobs' writer append to the lists of the title's creations
/// (`blobs::save_soon`); called by the host's sweep.
pub(crate) fn save_lists_soon() {
    blobs::save_soon();
}

/// The pipelines' part of the report when the host device is removed
/// (`blobs::removal_note`).
pub(crate) fn removal_note() -> String {
    blobs::removal_note()
}

/// `dump` prints every thread's stack (`larp_loader::dump_stacks`); the
/// stall observer calls it once a run, at its second report of a stall
/// (`crate::stall`).
pub fn stacks_at_stall(dump: fn()) {
    crate::stall::stacks_with(dump);
}

pub use make::configure_graphics_pipeline_residency;

/// Keeps compiled host pipelines, and the list of the pipelines the title
/// creates, in `dir` (a folder of the cache) across runs.
pub fn use_pipeline_cache(dir: std::path::PathBuf) {
    blobs::use_pipeline_cache(dir);
}

/// The title's watchdog heartbeat is at `at` (`larp_loader::watchdog_heartbeat`):
/// while the title's threads wait for pipelines it is fed ([`make`]).
pub fn feed_watchdog_at(at: usize) {
    make::feed_watchdog_at(at);
}

/// Whether the title is kept at its menu while its pipelines are made
/// (`make::holding_input`).
pub fn holding_input() -> bool {
    make::holding_input()
}

/// Holds the calling title thread until every queued pipeline is made
/// (`make::wait_until_all_made`).
pub fn wait_until_all_made() {
    make::wait_until_all_made();
}

/// The detour that calls [`wait_until_all_made`] is placed
/// (`make::render_phases_hooked`).
pub fn render_phases_hooked() {
    make::render_phases_hooked();
}

/// Before the host device is made (`blobs::prepare_host`).
pub(crate) fn prepare_host() {
    blobs::prepare_host();
}

/// At the end of a run: the title's creations the lists on disk lack
/// (`created::save`), and the pipelines' blobs still queued (`blobs::end`,
/// up to 2 s).
pub fn save_pipeline_cache() {
    save_pipeline_cache_within(std::time::Duration::from_secs(2));
}

/// [`save_pipeline_cache`] with the queued blobs given at most `blob_drain`.
///
/// Once a run ([`SaveGate`]): every exit path calls it (the window's close,
/// F10 Restart once the new run has started, the title's exit and its
/// termination, a console's control event). A caller that finds a save
/// running waits for it for its own `blob_drain` and a few seconds more, no
/// longer: a console's close (`CTRL_CLOSE_EVENT`) leaves the process about
/// five seconds.
///
/// The lists are written first, then the blobs are drained: lists torn by
/// the process ending are read up to their last whole record
/// (`created.rs`), and a creation listed without its blob is compiled again
/// at the next start, while a blob written for a creation no list names is
/// never asked for. Said at info when done, with the time it took and the
/// blobs left unwritten (a warning if any), so a log that lacks the line
/// shows a save the process did not live to finish.
pub fn save_pipeline_cache_within(blob_drain: std::time::Duration) {
    static SAVE: SaveGate = SaveGate::new();
    let waited = SAVE.run(blob_drain + LISTS_ALLOW, || {
        let began = std::time::Instant::now();
        blobs::save_created();
        let left = blobs::end(blob_drain);
        let ms = began.elapsed().as_millis() as u64;
        if left == 0 {
            tracing::info!(ms, "pipelines: compiled pipelines and the creations list kept for the next run");
        } else {
            tracing::warn!(
                ms,
                left,
                "pipelines: the creations list kept for the next run; compiled pipelines still queued when the save's \
                 time ran out are not, and are compiled again"
            );
        }
    });
    if waited == Gate::StillSaving {
        tracing::warn!("pipelines: another exit path's save is still running; this one did not wait for it");
    }
}

/// What a caller of [`save_pipeline_cache_within`] that finds a save
/// running gives the lists beyond its own blob drain.
const LISTS_ALLOW: std::time::Duration = std::time::Duration::from_secs(3);

/// One save a run, whichever caller comes first.
struct SaveGate(std::sync::atomic::AtomicU8);

/// What [`SaveGate::run`] did.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Gate {
    /// The save ran in this call.
    Ran,
    /// Another call's save is done (it ran before, or finished while this
    /// one waited).
    Done,
    /// Another call's save was still running when this one stopped waiting.
    StillSaving,
}

impl SaveGate {
    const IDLE: u8 = 0;
    const SAVING: u8 = 1;
    const DONE: u8 = 2;

    const fn new() -> Self {
        Self(std::sync::atomic::AtomicU8::new(Self::IDLE))
    }

    /// Runs `save` if no call has; else waits up to `wait` for the call
    /// that does.
    fn run(&self, wait: std::time::Duration, save: impl FnOnce()) -> Gate {
        use std::sync::atomic::Ordering::{AcqRel, Acquire, Release};
        if self.0.compare_exchange(Self::IDLE, Self::SAVING, AcqRel, Acquire).is_ok() {
            save();
            self.0.store(Self::DONE, Release);
            return Gate::Ran;
        }
        let began = std::time::Instant::now();
        while self.0.load(Acquire) == Self::SAVING {
            if began.elapsed() >= wait {
                return Gate::StillSaving;
            }
            std::thread::sleep(std::time::Duration::from_millis(5));
        }
        Gate::Done
    }
}

#[cfg(test)]
mod save_gate_tests {
    use std::sync::atomic::{AtomicU32, Ordering};
    use std::sync::{Arc, Barrier};
    use std::time::Duration;

    use super::{Gate, SaveGate};

    #[test]
    fn two_calls_save_once() {
        let gate = SaveGate::new();
        let saves = AtomicU32::new(0);
        let save = || {
            saves.fetch_add(1, Ordering::SeqCst);
        };
        assert_eq!(gate.run(Duration::ZERO, save), Gate::Ran);
        assert_eq!(gate.run(Duration::ZERO, save), Gate::Done);
        assert_eq!(saves.load(Ordering::SeqCst), 1);
    }

    /// A save on another thread that holds the gate until `release`.
    fn running(gate: &Arc<SaveGate>) -> (Arc<Barrier>, std::thread::JoinHandle<Gate>) {
        let started = Arc::new(Barrier::new(2));
        let release = Arc::new(Barrier::new(2));
        let (g, s, r) = (gate.clone(), started.clone(), release.clone());
        let saver = std::thread::spawn(move || {
            g.run(Duration::ZERO, || {
                s.wait();
                r.wait();
            })
        });
        started.wait();
        (release, saver)
    }

    #[test]
    fn a_caller_finding_a_save_running_stops_waiting_at_its_limit() {
        let gate = Arc::new(SaveGate::new());
        let (release, saver) = running(&gate);
        assert_eq!(gate.run(Duration::from_millis(20), || panic!("a second save")), Gate::StillSaving);
        release.wait();
        assert_eq!(saver.join().unwrap(), Gate::Ran);
    }

    #[test]
    fn a_caller_finding_a_save_running_waits_for_it_to_finish() {
        let gate = Arc::new(SaveGate::new());
        let (release, saver) = running(&gate);
        let waiter = {
            let g = gate.clone();
            std::thread::spawn(move || g.run(Duration::from_secs(10), || panic!("a second save")))
        };
        std::thread::sleep(Duration::from_millis(20));
        release.wait();
        assert_eq!(saver.join().unwrap(), Gate::Ran);
        assert_eq!(waiter.join().unwrap(), Gate::Done);
    }
}

/// The diagnostics report's line of the pipeline blobs (`blobs::report`).
#[cfg(feature = "diagnostics")]
pub(crate) fn blobs_report() {
    blobs::report();
}

/// Pixel programs translated (or taken from the cache) whose killed lanes go on with their
/// quad, and their kills (`larp_shader::emit::live_quad_kills`).
#[cfg(feature = "diagnostics")]
static LIVE_QUADS: [std::sync::atomic::AtomicU64; 2] = [const { std::sync::atomic::AtomicU64::new(0) }; 2];

/// Compute programs translated (or taken from the cache), not replaced, whose console waves run
/// as two host waves that meet around their LDS accesses, with their meetings made and left out
/// (`larp_shader::emit::HostShader::lds_meetings`).
#[cfg(feature = "diagnostics")]
static LDS_MEETINGS: [std::sync::atomic::AtomicU64; 3] = [const { std::sync::atomic::AtomicU64::new(0) }; 3];

/// The diagnostics report's line of [`LDS_MEETINGS`].
#[cfg(feature = "diagnostics")]
pub(crate) fn lds_meetings_report() {
    use std::sync::atomic::Ordering::Relaxed;
    tracing::debug!(
        "compute programs whose console waves are two host waves meeting around their LDS accesses: {} \
         translated since the start, {} meetings made in them and {} left out where no LDS write lies since \
         they met (each named in a line \"console waves in two host waves\")",
        LDS_MEETINGS[0].load(Relaxed),
        LDS_MEETINGS[1].load(Relaxed),
        LDS_MEETINGS[2].load(Relaxed)
    );
}

/// Programs translated (or taken from the cache) that read other lanes as the console's lanes, and
/// those instructions, by kind (`larp_shader::emit::lane_reads`): pixel reads within a quad,
/// compute samples with implicit derivatives, `ds_bpermute_b32` in a compute wave of 64.
#[cfg(feature = "diagnostics")]
static LANE_READS: [std::sync::atomic::AtomicU64; 6] = [const { std::sync::atomic::AtomicU64::new(0) }; 6];

/// The diagnostics report's line of [`LANE_READS`].
#[cfg(feature = "diagnostics")]
pub(crate) fn lane_reads_report() {
    use std::sync::atomic::Ordering::Relaxed;
    let n = |k: usize| LANE_READS[k].load(Relaxed);
    tracing::debug!(
        "cross-lane reads as the console's, translated since the start: pixel programs reading within their \
         quads through quad operations (helper lanes included) {} ({} reads); compute programs sampling by \
         gradients from their quads {} ({} samples); compute programs permuting within each half of a wave of \
         64 {} ({} permutes)",
        n(0),
        n(1),
        n(2),
        n(3),
        n(4),
        n(5)
    );
}

/// The diagnostics report's line of [`LIVE_QUADS`].
#[cfg(feature = "diagnostics")]
pub(crate) fn live_quads_report() {
    use std::sync::atomic::Ordering::Relaxed;
    tracing::debug!(
        "pixel programs whose killed lanes go on with their quad (structure::live_quad_sources): {} \
         translated since the start, {} kills in them (each named in a line \"killed lanes go on \
         with their quad\")",
        LIVE_QUADS[0].load(Relaxed),
        LIVE_QUADS[1].load(Relaxed)
    );
}

#[cfg(test)]
mod stream_tests {
    use super::{subobject_data_size, subobject_end};

    #[test]
    fn stream_subobject_bounds_allow_only_missing_final_padding() {
        // Blend (336 padded, 332 read) and sample description (16 padded,
        // 12 read) may omit their final 4-byte alignment tail.
        assert_eq!(subobject_data_size(8, 336), 332);
        assert_eq!(subobject_data_size(17, 16), 12);
        assert_eq!(subobject_end(0, 336, 332, 336), Some(336));
        assert_eq!(subobject_end(0, 336, 332, 332), Some(332));
        assert_eq!(subobject_end(0, 16, 12, 12), Some(12));

        // Rasterizer's 48 bytes are its 4-byte type plus 44-byte data, not
        // trailing padding; other subobjects have no optional tail either.
        assert_eq!(subobject_data_size(10, 48), 48);
        assert_eq!(subobject_data_size(9, 8), 8);
        assert_eq!(subobject_end(0, 48, 48, 48), Some(48));
        assert_eq!(subobject_end(0, 8, 8, 8), Some(8));
        assert_eq!(subobject_end(8, 8, 8, 16), Some(16));

        // Partial padding is not enough to start another subobject.
        assert_eq!(subobject_end(0, 336, 332, 333), None);
        assert_eq!(subobject_end(0, 336, 332, 335), None);
        assert_eq!(subobject_end(0, 336, 332, 331), None);
        assert_eq!(subobject_end(0, 16, 12, 13), None);
        assert_eq!(subobject_end(0, 16, 12, 15), None);

        // Checked arithmetic still rejects wrapped offsets and ends.
        assert_eq!(subobject_end(usize::MAX, 8, 4, usize::MAX), None);
        assert_eq!(subobject_end(usize::MAX - 3, 8, 4, usize::MAX), None);
    }
}

#[cfg(test)]
mod fallback_tests {
    use std::path::PathBuf;
    use std::sync::atomic::{AtomicU64, Ordering};

    use larp_shader::emit::sites::is_rtas_slot;

    struct ScratchDir(PathBuf);

    impl ScratchDir {
        fn new(tag: &str) -> Self {
            static NEXT: AtomicU64 = AtomicU64::new(0);
            let n = NEXT.fetch_add(1, Ordering::Relaxed);
            let dir = std::env::temp_dir().join(format!(
                "larp_pipeline_fallback_{tag}_{}_{n}",
                std::process::id()
            ));
            let _ = std::fs::remove_dir_all(&dir);
            std::fs::create_dir_all(&dir).expect("create temp test dir");
            Self(dir)
        }
    }

    impl Drop for ScratchDir {
        fn drop(&mut self) {
            let _ = std::fs::remove_dir_all(&self.0);
        }
    }

    fn write_u32(bytes: &mut [u8], at: usize, value: u32) {
        bytes[at..at + 4].copy_from_slice(&value.to_le_bytes());
    }

    fn write_u64(bytes: &mut [u8], at: usize, value: u64) {
        bytes[at..at + 8].copy_from_slice(&value.to_le_bytes());
    }

    /// Writes a test compute replacement to both `<dir>/<hash>.compute.dxil` and
    /// `<dir>/heap-2097152/<hash>.compute.dxil` so `shader_replace::pick_heap_variant` resolves it
    /// regardless of whether an earlier test initialized a Tier-3 2M-view host (`(1 << 21) - 1`).
    fn write_replacement(dir: &std::path::Path, hash: &str, bytes: &[u8]) {
        let name = format!("{hash}.compute.dxil");
        std::fs::write(dir.join(&name), bytes).unwrap();
        let wide_dir = dir.join("heap-2097152");
        std::fs::create_dir_all(&wide_dir).unwrap();
        std::fs::write(wide_dir.join(&name), bytes).unwrap();
    }

    /// Minimal valid PC DXBC compute container (`DXIL` + `PSV0`). When `undeclared_uav` is
    /// `Some(reg)`, `PSV0` declares raw UAV `u<reg> space1` so `shader_replace::load` accepts the
    /// container (`has_replacement == true`) and `shader_replace::apply` refuses it against the
    /// shader's declared bindings.
    fn synthetic_replacement_dxil(undeclared_uav: Option<u32>) -> Vec<u8> {
        let mut dxil = Vec::with_capacity(28);
        dxil.extend_from_slice(&0x0005_0066_u32.to_le_bytes()); // Compute SM 6.6.
        dxil.extend_from_slice(&7_u32.to_le_bytes()); // 28 bytes = 7 dwords.
        dxil.extend_from_slice(b"DXIL");
        dxil.extend_from_slice(&0x0000_0106_u32.to_le_bytes());
        dxil.extend_from_slice(&16_u32.to_le_bytes());
        dxil.extend_from_slice(&4_u32.to_le_bytes());
        dxil.extend_from_slice(&[0x42, 0x43, 0xC0, 0xDE]);

        let mut psv0 = Vec::new();
        psv0.extend_from_slice(&0_u32.to_le_bytes()); // Runtime info size.
        if let Some(reg) = undeclared_uav {
            psv0.extend_from_slice(&1_u32.to_le_bytes()); // Resource count.
            psv0.extend_from_slice(&24_u32.to_le_bytes()); // Record stride.
            for word in [7_u32, 1, reg, reg, 0, 0] {
                psv0.extend_from_slice(&word.to_le_bytes());
            }
        } else {
            psv0.extend_from_slice(&0_u32.to_le_bytes());
        }

        let part0_off = 32 + 8;
        let part1_off = part0_off + 8 + dxil.len();
        let total = part1_off + 8 + psv0.len();
        let mut out = vec![0u8; 32];
        out[..4].copy_from_slice(b"DXBC");
        write_u32(&mut out, 0x14, 1);
        write_u32(&mut out, 0x18, total as u32);
        write_u32(&mut out, 0x1C, 2);
        out.extend_from_slice(&(part0_off as u32).to_le_bytes());
        out.extend_from_slice(&(part1_off as u32).to_le_bytes());
        out.extend_from_slice(b"DXIL");
        out.extend_from_slice(&(dxil.len() as u32).to_le_bytes());
        out.extend_from_slice(&dxil);
        out.extend_from_slice(b"PSV0");
        out.extend_from_slice(&(psv0.len() as u32).to_le_bytes());
        out.extend_from_slice(&psv0);
        debug_assert_eq!(out.len(), total);
        let digest = larp_shader::emit::container_digest(&out);
        out[4..20].copy_from_slice(&digest);
        out
    }

    /// Packages synthetic RDNA2 compute words into a console `DXBC`/`XDAT`/`XBCH`/`FSSM` container
    /// with one descriptor-table root parameter (`SRV(t0)` at dword 0, `UAV(u0)` at dword 8).
    fn pack_compute_container(code: &[u32], wave64: bool) -> Vec<u8> {
        const COMPUTE_RECORD: usize = 0x68;
        const STAGE_DATA: usize = COMPUTE_RECORD + 0x54;
        const ROOT_LAYOUT: usize = STAGE_DATA + 0x34;
        const USED_TABLE: usize = ROOT_LAYOUT + 20;
        const CODE: usize = USED_TABLE + 40;

        let mut payload = vec![0u8; CODE];
        write_u64(&mut payload, 0, 6);
        for slot in [0x08, 0x10, 0x18, 0x20, 0x28, 0x30, 0x48] {
            write_u64(&mut payload, slot, 0xDEAD_BEEF_DEAD_BEEF);
        }
        write_u64(&mut payload, 0x60, COMPUTE_RECORD as u64);
        write_u64(&mut payload, COMPUTE_RECORD, CODE as u64);
        write_u64(&mut payload, COMPUTE_RECORD + 8, (code.len() * 4) as u64);
        write_u32(
            &mut payload,
            COMPUTE_RECORD + 0x14,
            if wave64 { 0 } else { 1 << 5 },
        );
        write_u64(&mut payload, COMPUTE_RECORD + 0x28, ROOT_LAYOUT as u64);
        write_u64(&mut payload, COMPUTE_RECORD + 0x30, USED_TABLE as u64);
        write_u32(&mut payload, COMPUTE_RECORD + 0x38, 1); // 1 layout entry.
        write_u32(&mut payload, COMPUTE_RECORD + 0x3C, 2); // 2 used entries.
        write_u32(&mut payload, COMPUTE_RECORD + 0x50, 32); // 32 VGPRs.
        write_u32(&mut payload, STAGE_DATA + 0x24, 6 << 1); // rsrc2.
        write_u32(&mut payload, STAGE_DATA + 0x28, 32);
        write_u32(&mut payload, STAGE_DATA + 0x2C, 1);
        write_u32(&mut payload, STAGE_DATA + 0x30, 1);

        // Layout[0]: RootType::Table (3), sgprs = 1, user_data = 4, slot = 1.
        write_u32(&mut payload, ROOT_LAYOUT, 3);
        write_u32(&mut payload, ROOT_LAYOUT + 8, 1);
        payload[ROOT_LAYOUT + 16] = 4;
        payload[ROOT_LAYOUT + 17] = 1;

        // Used[0]: SRV (0) in Table (3) at table dword 0, stride 4, 4 dwords, user_data 4, slot 1.
        payload[USED_TABLE] = 0;
        payload[USED_TABLE + 1] = 3;
        write_u32(&mut payload, USED_TABLE + 12, 4);
        payload[USED_TABLE + 16] = 4;
        payload[USED_TABLE + 17] = 4;
        payload[USED_TABLE + 18] = 1;

        // Used[1]: UAV (3) in Table (3) at table dword 8, stride 4, 4 dwords, user_data 4, slot 1.
        let uav_at = USED_TABLE + 20;
        payload[uav_at] = 3;
        payload[uav_at + 1] = 3;
        write_u32(&mut payload, uav_at + 4, 8);
        write_u32(&mut payload, uav_at + 12, 4);
        payload[uav_at + 16] = 4;
        payload[uav_at + 17] = 4;
        payload[uav_at + 18] = 1;

        payload.extend(code.iter().flat_map(|w| w.to_le_bytes()));

        let mut fssm = b"FSSM".to_vec();
        fssm.extend(0x101_u32.to_le_bytes());
        fssm.extend((payload.len() as u64).to_le_bytes());
        fssm.extend(payload);
        let mut compressed = vec![0; zlib_rs::compress_bound(fssm.len())];
        let (packed, status) =
            zlib_rs::compress_slice(&mut compressed, &fssm, Default::default());
        assert_eq!(status, zlib_rs::ReturnCode::Ok);

        const DXIL_PART: usize = 36;
        const PART_DATA: usize = DXIL_PART + 8;
        const XDAT: usize = PART_DATA + 24;
        const NATIVE_BLOB: usize = XDAT + 24;

        let mut container = vec![0u8; NATIVE_BLOB];
        container[..4].copy_from_slice(b"DXBC");
        write_u32(&mut container, 20, 1);
        write_u32(&mut container, 28, 1);
        write_u32(&mut container, 32, DXIL_PART as u32);
        container[DXIL_PART..DXIL_PART + 4].copy_from_slice(b"DXIL");
        write_u32(&mut container, PART_DATA, 0x50066);
        container[PART_DATA + 8..PART_DATA + 12].copy_from_slice(b"DXIL");
        write_u32(&mut container, PART_DATA + 12, 0x106);
        container[XDAT..XDAT + 4].copy_from_slice(b"XDAT");
        write_u32(&mut container, XDAT + 4, 1);
        write_u32(&mut container, XDAT + 8, 0x24);
        write_u32(&mut container, XDAT + 12, 0x0d);
        write_u32(&mut container, XDAT + 16, (NATIVE_BLOB - PART_DATA) as u32);
        write_u32(&mut container, XDAT + 20, (24 + packed.len()) as u32);
        container.extend(b"XBCH");
        container.extend(3_u32.to_le_bytes());
        container.extend((packed.len() as u64).to_le_bytes());
        container.extend((fssm.len() as u64).to_le_bytes());
        container.extend_from_slice(packed);

        let size = container.len().next_multiple_of(4);
        container.resize(size, 0);
        write_u32(&mut container, 24, size as u32);
        write_u32(&mut container, DXIL_PART + 4, (size - PART_DATA) as u32);
        write_u32(&mut container, PART_DATA + 4, ((size - PART_DATA) / 4) as u32);
        container
    }

    /// Builds a synthetic RDNA2 RT traversal compute container:
    /// - When `suppressed_succeeds` is `true`, software-BVH lowering (`without_autodiscover = true`)
    ///   also succeeds (without `SLOT_RTAS`), while discovery-enabled translation substitutes a
    ///   host `RayQuery` (`SLOT_RTAS` in `root_srvs`).
    /// - When `suppressed_succeeds` is `false`, `s19` omits `RETURN_BARYCENTRICS` (`1 << 24`), so
    ///   suppressed software-BVH lowering fails (`Err`), while discovery-enabled translation
    ///   replaces the walk with a host `RayQuery` and succeeds (`Ok`).
    fn synthetic_rt_container(suppressed_succeeds: bool, wave64: bool, mask: u8) -> Vec<u8> {
        const S_ENDPGM: u32 = 0xBF81_0000;
        const S_NOP: u32 = 0xBF80_0000;
        const INLINE_0: u16 = 128;
        const INLINE_3: u16 = 131;
        const INLINE_6: u16 = 134;
        const INLINE_48: u16 = 176;
        const INLINE_NEG1: u16 = 193;
        const VCC_LO: u16 = 106;
        const EXEC_LO: u16 = 126;

        const fn sgpr(n: u8) -> u16 {
            n as u16
        }
        const fn vgpr(n: u8) -> u16 {
            256 + n as u16
        }
        const fn s_mov_b32(dst: u8, src0: u16) -> u32 {
            0xBE80_0000 | (dst as u32) << 16 | (3 << 8) | src0 as u32
        }
        const fn s_mov_b32_lit(dst: u8, lit: u32) -> [u32; 2] {
            [s_mov_b32(dst, 255), lit]
        }
        const fn s_and_b32(dst: u8, src0: u16, src1: u16) -> u32 {
            0x8000_0000 | (0x0Eu32 << 23) | ((dst as u32) << 16) | ((src1 as u32) << 8) | src0 as u32
        }
        const fn s_or_b32(dst: u8, src0: u16, src1: u16) -> u32 {
            0x8000_0000 | (0x10u32 << 23) | ((dst as u32) << 16) | ((src1 as u32) << 8) | src0 as u32
        }
        const fn s_and_saveexec_b32(dst: u8, src0: u16) -> u32 {
            0xBE80_0000 | (dst as u32) << 16 | (0x3C << 8) | src0 as u32
        }
        const fn s_andn2_b32(dst: u8, src0: u16, src1: u16) -> u32 {
            0x8000_0000 | (0x14u32 << 23) | ((dst as u32) << 16) | ((src1 as u32) << 8) | src0 as u32
        }
        const fn s_branch(simm16: i16) -> u32 {
            0xBF82_0000 | (simm16 as u16 as u32)
        }
        const fn s_cbranch_scc1(simm16: i16) -> u32 {
            0xBF85_0000 | (simm16 as u16 as u32)
        }
        const fn s_cbranch_execz(simm16: i16) -> u32 {
            0xBF88_0000 | (simm16 as u16 as u32)
        }
        const fn s_load_dwordx4(dst: u8, base: u8, offset: i32) -> [u32; 2] {
            [
                0x3D << 26 | 0x02 << 18 | (dst as u32) << 6 | ((base >> 1) as u32),
                (0x7D << 25) | ((offset as u32) & 0x1F_FFFF),
            ]
        }
        const fn v_mov_b32_e32(vdst: u8, src0: u16) -> u32 {
            0x7E00_0000 | ((vdst as u32) << 17) | (1 << 9) | src0 as u32
        }
        const fn v_rcp_f32(vdst: u8, src0: u16) -> u32 {
            0x7E00_0000 | ((vdst as u32) << 17) | (0x2A << 9) | src0 as u32
        }
        const fn v_mul_legacy_f32(vdst: u8, src0: u16, vsrc1: u8) -> u32 {
            (0x07u32 << 25) | ((vdst as u32) << 17) | ((vsrc1 as u32) << 9) | src0 as u32
        }
        const fn v_cndmask_b32(vdst: u8, src0: u16, vsrc1: u8) -> u32 {
            (0x01u32 << 25) | ((vdst as u32) << 17) | ((vsrc1 as u32) << 9) | src0 as u32
        }
        const fn v_and_b32_lit(vdst: u8, vsrc1: u8, lit: u32) -> [u32; 2] {
            [
                (0x1Bu32 << 25) | ((vdst as u32) << 17) | ((vsrc1 as u32) << 9) | 255,
                lit,
            ]
        }
        const fn v_add_u32(vdst: u8, src0: u16, vsrc1: u8) -> u32 {
            (0x25u32 << 25) | ((vdst as u32) << 17) | ((vsrc1 as u32) << 9) | src0 as u32
        }
        const fn v_cmp_u32(op: u8, src0: u16, vsrc1: u8) -> u32 {
            0x7C00_0000 | ((op as u32) << 17) | ((vsrc1 as u32) << 9) | src0 as u32
        }
        const fn v_cmp_f32(op: u8, src0: u16, vsrc1: u8) -> u32 {
            0x7C00_0000 | ((op as u32) << 17) | ((vsrc1 as u32) << 9) | src0 as u32
        }
        const fn global_load_dword(vdst: u8, vaddr: u8, offset: i16) -> [u32; 2] {
            [
                0xDC30_8000 | ((offset as u16 & 0xFFF) as u32),
                ((vdst as u32) << 24) | (0x7D << 16) | vaddr as u32,
            ]
        }
        const fn buffer_store_dword(vdata: u8, vaddr: u8, srsrc: u8) -> [u32; 2] {
            [
                0xE070_2000,
                0x8000_0000
                    | (((srsrc >> 2) as u32 & 0x1F) << 16)
                    | ((vdata as u32) << 8)
                    | vaddr as u32,
            ]
        }
        const fn image_bvh64_intersect_ray_v10(vdst: u8, srsrc: u8) -> [u32; 5] {
            [
                0xF19C_9F07,
                (((srsrc >> 2) as u32) << 16) | ((vdst as u32) << 8) | 10u32,
                (14u32 << 24) | (13u32 << 16) | (12u32 << 8) | 11u32,
                (18u32 << 24) | (17u32 << 16) | (16u32 << 8) | 15u32,
                (21u32 << 16) | (20u32 << 8) | 19u32,
            ]
        }

        let mut words: Vec<u32> = Vec::new();
        let mut fixups: Vec<(usize, &'static str)> = Vec::new();
        let mut labels = std::collections::HashMap::<&'static str, usize>::new();
        let branch = |words: &mut Vec<u32>,
                      fixups: &mut Vec<(usize, &'static str)>,
                      op: fn(i16) -> u32,
                      target: &'static str| {
            fixups.push((words.len(), target));
            words.push(op(0));
        };

        words.push(s_mov_b32(5, INLINE_0));
        words.extend_from_slice(&s_load_dwordx4(8, 4, 0));
        words.extend_from_slice(&s_load_dwordx4(12, 4, 0x20));
        words.push(0xBF8C_C07F); // s_waitcnt lgkmcnt(0)
        words.push(s_mov_b32(16, INLINE_0));
        words.extend_from_slice(&s_mov_b32_lit(17, 0x8000_0000));
        words.push(s_mov_b32(18, INLINE_0));
        let word3 = if suppressed_succeeds {
            0x8100_0000
        } else {
            0x8000_0000
        };
        words.extend_from_slice(&s_mov_b32_lit(19, word3));

        words.push(s_or_b32(0, sgpr(8), INLINE_48));
        words.push(v_mov_b32_e32(1, sgpr(0)));
        words.push(v_mov_b32_e32(2, sgpr(9)));
        words.extend_from_slice(&global_load_dword(5, 1, 0));
        words.push(v_mov_b32_e32(3, INLINE_0));
        words.push(v_mov_b32_e32(4, INLINE_3));
        words.push(v_mov_b32_e32(12, 242)); // tmax = 1.0
        for r in 13..=21u8 {
            words.push(v_mov_b32_e32(r, INLINE_0));
        }
        words.push(v_mov_b32_e32(18, 242)); // dz = 1.0
        words.push(v_mov_b32_e32(10, sgpr(8)));
        words.push(v_mov_b32_e32(11, sgpr(9)));
        words.push(s_mov_b32(20, EXEC_LO));
        words.push(s_mov_b32(21, EXEC_LO));
        branch(&mut words, &mut fixups, s_branch, "E");

        labels.insert("B_back", words.len());
        words.push(s_and_b32(EXEC_LO as u8, sgpr(0), sgpr(21)));
        words.push(S_NOP);

        labels.insert("E", words.len());
        words.push(v_cmp_u32(0xC5, INLINE_0, 4));
        words.push(v_mov_b32_e32(4, INLINE_0));
        words.push(s_and_saveexec_b32(22, VCC_LO));
        branch(&mut words, &mut fixups, s_cbranch_execz, "X");
        words.push(s_mov_b32(23, EXEC_LO));
        words.push(s_mov_b32(24, EXEC_LO));
        branch(&mut words, &mut fixups, s_branch, "H_inner");

        labels.insert("B_inner_back", words.len());
        words.push(s_and_b32(EXEC_LO as u8, sgpr(0), sgpr(24)));
        words.push(S_NOP);

        labels.insert("H_inner", words.len());
        words.push(v_mov_b32_e32(4, INLINE_3));
        words.push(s_mov_b32(0, EXEC_LO));
        words.push(v_add_u32(10, vgpr(5), 10));
        words.extend_from_slice(&image_bvh64_intersect_ray_v10(22, 16));
        words.push(v_cmp_u32(0xD2, INLINE_6, 5));
        words.extend_from_slice(&global_load_dword(26, 10, 0));
        words.extend_from_slice(&v_and_b32_lit(27, 26, u32::from(mask) << 24));
        words.push(v_cmp_u32(0xD5, INLINE_0, 27));
        words.push(s_mov_b32(EXEC_LO as u8, sgpr(0)));

        words.push(v_rcp_f32(28, vgpr(23)));
        words.push(v_mul_legacy_f32(29, vgpr(28), 22));
        words.push(v_cmp_f32(0x04, 240, 29)); // 0.5 > v29
        words.push(s_mov_b32(2, VCC_LO));
        words.push(v_cmp_f32(0x06, vgpr(29), 12)); // v29 >= v12
        words.push(s_or_b32(VCC_LO as u8, VCC_LO, sgpr(2)));
        words.push(v_mov_b32_e32(4, INLINE_3));
        words.push(v_cndmask_b32(3, vgpr(5), 3));
        words.push(v_cndmask_b32(12, vgpr(29), 12));
        words.push(v_cmp_u32(0xD5, INLINE_3, 4));
        words.push(s_andn2_b32(24, sgpr(24), EXEC_LO));
        branch(&mut words, &mut fixups, s_cbranch_scc1, "B_inner_back");

        words.push(s_mov_b32(EXEC_LO as u8, sgpr(23)));
        words.push(v_cmp_u32(0xC5, INLINE_0, 4));
        words.push(0xD501_001B);
        words.push(0x01A9_8280);
        words.push(s_mov_b32(EXEC_LO as u8, sgpr(22)));
        words.push(v_cmp_u32(0xC2, INLINE_NEG1, 27));
        words.push(s_and_saveexec_b32(0, VCC_LO));
        words.push(s_andn2_b32(21, sgpr(21), EXEC_LO));
        branch(&mut words, &mut fixups, s_cbranch_scc1, "B_back");

        labels.insert("X", words.len());
        words.push(s_mov_b32(EXEC_LO as u8, sgpr(20)));
        words.push(v_cmp_u32(0xC5, INLINE_0, 3));
        words.push(v_cndmask_b32(1, INLINE_0, 12));
        words.extend_from_slice(&buffer_store_dword(1, 0, 12));
        words.push(S_ENDPGM);

        for (pos, label) in fixups {
            let target = labels[label] as isize;
            let disp = (target - (pos as isize + 1)) as i16;
            words[pos] = (words[pos] & 0xFFFF_0000) | (disp as u16 as u32);
        }
        pack_compute_container(&words, wave64)
    }

    #[test]
    fn suppressed_ok_with_unapplied_replacement_retries_with_rt_autodiscovery() {
        let replace_dir = ScratchDir::new("case_a");
        let save_dir = ScratchDir::new("case_a_save");

        let container_a = synthetic_rt_container(true, false, 0xAA);
        let suppressed = super::translate(&container_a, false, true)
            .expect("suppressed software-BVH translation should succeed");
        assert!(
            !suppressed.host.root_srvs.iter().copied().any(is_rtas_slot),
            "suppressed translation must not substitute RTAS"
        );
        let discovered = super::translate(&container_a, false, false)
            .expect("discovery-enabled translation should succeed");
        assert!(
            discovered.host.root_srvs.iter().copied().any(is_rtas_slot),
            "discovery-enabled translation must bind host RTAS"
        );

        let shader_a = super::shader("compute", &container_a);
        write_replacement(
            &replace_dir.0,
            &shader_a.hash,
            &synthetic_replacement_dxil(Some(99)),
        );

        // Control: valid replacement IS applied and keeps auto-discovery suppressed.
        let container_ctrl = synthetic_rt_container(true, false, 0x11);
        let suppressed_ctrl = super::translate(&container_ctrl, false, true)
            .expect("control suppressed software-BVH translation should succeed");
        let shader_ctrl = super::shader("compute", &container_ctrl);
        let valid_repl = synthetic_replacement_dxil(None);
        write_replacement(&replace_dir.0, &shader_ctrl.hash, &valid_repl);

        crate::shader_replace::with_test_folder(&replace_dir.0, || {
            assert!(crate::shader_replace::has_replacement(&shader_a.hash, "compute"));
            let t = shader_a
                .translated()
                .expect("should fall back to discovery-enabled translation");
            assert!(!t.replaced);
            assert!(
                t.host.root_srvs.iter().copied().any(is_rtas_slot),
                "fallback after unapplied replacement must retry with RT auto-discovery"
            );

            let saved = shader_a
                .translate_saving(Some(&save_dir.0))
                .expect("translate_saving should succeed via discovery retry");
            assert_eq!(
                std::fs::read(save_dir.0.join(format!("{}.compute.dxil", shader_a.hash))).unwrap(),
                saved.host.dxil
            );

            let ctrl = shader_ctrl
                .translated()
                .expect("valid replacement should succeed");
            assert!(ctrl.replaced);
            assert_eq!(ctrl.host.dxil, valid_repl);
            assert!(!ctrl.host.root_srvs.iter().copied().any(is_rtas_slot));

            let saved_ctrl = shader_ctrl
                .translate_saving(Some(&save_dir.0))
                .expect("control translate_saving should succeed");
            assert!(saved_ctrl.replaced);
            assert_eq!(
                std::fs::read(save_dir.0.join(format!("{}.compute.dxil", shader_ctrl.hash)))
                    .unwrap(),
                suppressed_ctrl.host.dxil
            );
        });
    }

    #[test]
    fn suppressed_err_with_unapplied_or_refused_replacement_retries_with_rt_autodiscovery() {
        let replace_dir = ScratchDir::new("case_b");
        let save_dir = ScratchDir::new("case_b_save");

        // Subcase B1: suppressed translation fails (`Err`), `.interface` exists (`untranslated`
        // returns `Some`), and `apply` refuses the `.dxil` -> must retry discovery and succeed.
        let container_b1 = synthetic_rt_container(false, false, 0x55);
        assert!(
            super::translate(&container_b1, false, true).is_err(),
            "suppressed translation must fail when RETURN_BARYCENTRICS is unset"
        );
        let shader_b1 = super::shader("compute", &container_b1);
        write_replacement(
            &replace_dir.0,
            &shader_b1.hash,
            &synthetic_replacement_dxil(Some(99)),
        );
        std::fs::write(
            replace_dir
                .0
                .join(format!("{}.compute.interface", shader_b1.hash)),
            "# layout-derived interface\n",
        )
        .unwrap();

        // Subcase B2: suppressed translation fails (`Err`), replacement has no `.interface`
        // (`untranslated` returns `None`) -> must also retry discovery, succeed, and save `.dxil`.
        let container_b2 = synthetic_rt_container(false, false, 0x7F);
        assert!(super::translate(&container_b2, false, true).is_err());
        let shader_b2 = super::shader("compute", &container_b2);
        write_replacement(
            &replace_dir.0,
            &shader_b2.hash,
            &synthetic_replacement_dxil(Some(99)),
        );

        // Subcase B3: both suppressed and discovery-enabled translations fail (wave64 rejected by
        // discovery, software BVH rejected by `!RETURN_BARYCENTRICS`), and `.interface` replacement
        // is refused -> `translated()` must still fail (`None`).
        let container_b3 = synthetic_rt_container(false, true, 0x33);
        assert!(super::translate(&container_b3, false, true).is_err());
        assert!(super::translate(&container_b3, false, false).is_err());
        let shader_b3 = super::shader("compute", &container_b3);
        write_replacement(
            &replace_dir.0,
            &shader_b3.hash,
            &synthetic_replacement_dxil(Some(99)),
        );
        std::fs::write(
            replace_dir
                .0
                .join(format!("{}.compute.interface", shader_b3.hash)),
            "# layout-derived interface\n",
        )
        .unwrap();

        // Subcase B4: both suppressed and discovery-enabled translations fail, without `.interface`
        // -> `translated()` fails (`None`) and records `shader_replace::untranslated`.
        let container_b4 = synthetic_rt_container(false, true, 0x3C);
        assert!(super::translate(&container_b4, false, true).is_err());
        assert!(super::translate(&container_b4, false, false).is_err());
        let shader_b4 = super::shader("compute", &container_b4);
        write_replacement(
            &replace_dir.0,
            &shader_b4.hash,
            &synthetic_replacement_dxil(Some(99)),
        );

        // Control: suppressed translation fails (`Err`), valid `.interface` + `.dxil` IS accepted
        // without translation (`replaced == true`, discovery not needed).
        let container_ctrl = synthetic_rt_container(false, false, 0x0F);
        assert!(super::translate(&container_ctrl, false, true).is_err());
        let shader_ctrl = super::shader("compute", &container_ctrl);
        let valid_repl = synthetic_replacement_dxil(None);
        write_replacement(&replace_dir.0, &shader_ctrl.hash, &valid_repl);
        std::fs::write(
            replace_dir
                .0
                .join(format!("{}.compute.interface", shader_ctrl.hash)),
            "# layout-derived interface\n",
        )
        .unwrap();

        crate::shader_replace::with_test_folder(&replace_dir.0, || {
            assert!(crate::shader_replace::has_replacement(&shader_b1.hash, "compute"));
            assert!(super::untranslated(&container_b1, &shader_b1.hash, "compute").is_some());
            let t1 = shader_b1
                .translated()
                .expect("refused without-translation replacement must fall back to RT discovery");
            assert!(!t1.replaced);
            assert!(t1.host.root_srvs.iter().copied().any(is_rtas_slot));

            assert!(crate::shader_replace::has_replacement(&shader_b2.hash, "compute"));
            assert!(super::untranslated(&container_b2, &shader_b2.hash, "compute").is_none());
            let kept_before = super::kept();
            let t2 = shader_b2
                .translated()
                .expect("unapplied replacement after suppressed Err must fall back to RT discovery");
            assert!(!t2.replaced);
            assert!(t2.host.root_srvs.iter().copied().any(is_rtas_slot));
            let kept_after = super::kept();
            assert!(kept_after[2] > kept_before[2]);
            assert!(kept_after[3] >= kept_before[3] + t2.host.dxil.len() as u64);

            let saved2 = shader_b2
                .translate_saving(Some(&save_dir.0))
                .expect("translate_saving must succeed via discovery retry");
            assert_eq!(
                std::fs::read(save_dir.0.join(format!("{}.compute.cdxil", shader_b2.hash))).unwrap(),
                container_b2
            );
            assert_eq!(
                std::fs::read(save_dir.0.join(format!("{}.compute.dxil", shader_b2.hash))).unwrap(),
                saved2.host.dxil
            );

            assert!(shader_b3.translated().is_none());

            let untranslated_before = crate::shader_replace::counts()[2];
            assert!(shader_b4.translated().is_none());
            assert!(crate::shader_replace::counts()[2] > untranslated_before);

            let ctrl = shader_ctrl
                .translated()
                .expect("valid without-translation replacement should succeed");
            assert!(ctrl.replaced);
            assert_eq!(ctrl.host.dxil, valid_repl);
            assert!(!ctrl.host.root_srvs.iter().copied().any(is_rtas_slot));
        });
    }
}
