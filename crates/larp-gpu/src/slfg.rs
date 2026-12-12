//! DLSS Frame Generation and Reflex through NVIDIA Streamline: the second
//! frame generation backend, ported from Darner (`darner-gpu::streamline`,
//! its Linux/NVIDIA fork "ultimate"), where it is the path that shows
//! generated frames under Proton.
//!
//! `LARP_FG_BACKEND` picks the backend of DLSS frame generation:
//!
//! - `streamline` (opt-in, never the default): Streamline's `sl.interposer.dll`
//!   and its plugins (`sl.dlss_g.dll`, `sl.reflex.dll`, `sl.pcl.dll`,
//!   `sl.common.dll`, `nvngx_dlssg.dll`) are loaded from a folder
//!   ([`dir`]) when the host device is made; the direct queue is made through
//!   Streamline's device proxy and the swap chain through its DXGI factory
//!   proxy, so the swap chain is Streamline's and DLSS-G generates and paces
//!   the frames itself at each of our presents. Every present is tagged with
//!   the copies of the frame's depth and motion vectors that
//!   [`crate::dlssfg`] takes at the title's upscaler dispatch, and with
//!   constants made from the same camera. Reflex's sleep and PCL markers
//!   ([`crate::reflex`]) go through Streamline (DLSS-G needs them).
//! - `ngx` (the default, on Windows and under Wine alike): larp's own path, NGX's frame generation
//!   evaluated by the layer and paced by its own thread ([`crate::dlssfg`]).
//!
//! `LARP_STREAMLINE_DIR` names the folder; without it the first of
//! `<exe>\streamline` and `<exe>\dlss` that
//! holds `sl.interposer.dll`. `LARP_STREAMLINE_VERIFY=0` skips the
//! signature check of the interposer. `LARP_STREAMLINE_LOG=<folder>`:
//! Streamline's own verbose log there. `LARP_SL_BUFFERS` (2..8, default 4):
//! back buffers of the swap chain while Streamline owns it.
//!
//! How many frames are generated follows the layer's frame generation
//! setting (its menu: 2x to 6x), within what DLSS-G says this card gives.
//! Anything missing leaves our plain present as it was, with a warning.
//!
//! With MFG Unlocker asked for (`LARP_MFG_UNLOCKER`), `LARP_FG_BACKEND` not
//! set and Streamline's files found ([`find_runtime`]), `larp run` picks
//! this backend itself ([`prefer`]): the unlocker lets DLSS frame generation
//! through only once Streamline has started (`slInit`, `slSetD3DDevice`),
//! and refuses every creation on the `ngx` path (`0xBAD00001`).
//!
//! Without `LARP_FG_BACKEND=streamline` (or that pick) nothing of this module runs:
//! [`init`] is not called, nothing is loaded, and every hook in
//! `crate::host`, `crate::dlssfg` and `crate::reflex` sees it as off.

#![allow(clippy::not_unsafe_ptr_arg_deref)]

pub(crate) mod abi;

use std::ffi::{CStr, c_char, c_void};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, AtomicU32, AtomicU64, Ordering::*};
use std::sync::{Mutex, OnceLock};

use windows::Win32::Graphics::Direct3D12::*;
use windows::Win32::Graphics::Dxgi::*;
use windows::core::Interface;

const INTERPOSER: &str = "sl.interposer.dll";
/// The project id NGX is given (engine "custom", no NVIDIA application id).
const PROJECT_ID: &CStr = c"4e1b7a3c-52d9-4f60-8c2e-91a7d3b5f04c";
const ENGINE_VERSION: &CStr = c"larp 0.1";
/// Frame generation wants viewport 0.
const VIEWPORT_FG: u32 = 0;
/// `D3D12_RESOURCE_STATE_NON_PIXEL_SHADER_RESOURCE`: the state of rest of
/// the input copies of `crate::dlssfg`.
const INPUT_STATE: u32 = 0x40;

/// The frames without the interface, drawn as the window's picture is (the
/// same planes pass: exposure, letterboxing), in textures of ours at rest in
/// `NON_PIXEL_SHADER_RESOURCE` (`kBufferTypeHUDLessColor`).
struct Hudless {
    /// One texture per back buffer Streamline holds ([`buffers`]), used in
    /// turn, so none is drawn again while a present that was given it can
    /// still be in flight.
    ring: Vec<ID3D12Resource>,
    /// Their size and format (`DXGI_FORMAT`).
    size: [u32; 2],
    format: i32,
    /// The next of `ring` to draw.
    next: usize,
    /// Textures of an earlier size or format, with the draws left before
    /// they are let go: presents recorded with them may still be in flight.
    /// Counted down only by draws: while none are made (frame generation
    /// switched off), they wait, one ring's worth at most, for the next.
    retired: Vec<(ID3D12Resource, u32)>,
    /// The texture drawn for the present about to be made, with its size.
    drawn: Option<(ID3D12Resource, [u32; 2])>,
    /// Where `drawn` came from (the frame without the interface only).
    kind: Option<Bare>,
}

impl Hudless {
    const fn new() -> Self {
        Hudless { ring: Vec::new(), size: [0, 0], format: 0, next: 0, retired: Vec::new(), drawn: None, kind: None }
    }

    /// Counts down the textures let go (one draw more done).
    fn age_retired(&mut self) {
        self.retired.retain_mut(|(_, left)| {
            *left = left.saturating_sub(1);
            *left > 0
        });
    }

    /// The next of the ring to draw, of `size` and `format`: the ring made
    /// again (one texture per present that may be in flight, [`ring_len`])
    /// after a change of the window's size or format, the old textures
    /// waiting out the presents that may still use them.
    fn next_texture(&mut self, host: &crate::host::Host, size: [u32; 2], format: windows::Win32::Graphics::Dxgi::Common::DXGI_FORMAT, what: &str) -> Option<ID3D12Resource> {
        let count = ring_len(buffers());
        if self.size != size || self.format != format.0 || self.ring.len() != count {
            let keep = 2 * buffers();
            let old: Vec<_> = self.ring.drain(..).map(|t| (t, keep)).collect();
            self.retired.extend(old);
            let heap = D3D12_HEAP_PROPERTIES { Type: D3D12_HEAP_TYPE_DEFAULT, ..Default::default() };
            let desc = D3D12_RESOURCE_DESC {
                Dimension: D3D12_RESOURCE_DIMENSION_TEXTURE2D,
                Width: u64::from(size[0]),
                Height: size[1],
                DepthOrArraySize: 1,
                MipLevels: 1,
                Format: format,
                SampleDesc: windows::Win32::Graphics::Dxgi::Common::DXGI_SAMPLE_DESC { Count: 1, Quality: 0 },
                Layout: D3D12_TEXTURE_LAYOUT_UNKNOWN,
                Flags: D3D12_RESOURCE_FLAG_ALLOW_RENDER_TARGET,
                ..Default::default()
            };
            for _ in 0..count {
                let mut made: Option<ID3D12Resource> = None;
                // SAFETY: plain object creation.
                let ok = unsafe {
                    host.device.CreateCommittedResource(
                        &heap,
                        D3D12_HEAP_FLAG_NONE,
                        &desc,
                        D3D12_RESOURCE_STATE_NON_PIXEL_SHADER_RESOURCE,
                        None,
                        &mut made,
                    )
                };
                let Some(t) = ok.ok().and(made) else {
                    tracing::warn!("Streamline: no texture for {what}");
                    self.ring.clear();
                    self.size = [0, 0];
                    return None;
                };
                self.ring.push(t);
            }
            self.size = size;
            self.format = format.0;
            self.next = 0;
        }
        let target = self.ring[self.next % self.ring.len()].clone();
        self.next = (self.next + 1) % self.ring.len();
        Some(target)
    }
}

static HUDLESS: Mutex<Hudless> = Mutex::new(Hudless::new());

/// The interface alone, premultiplied by its alpha (0 where
/// there is none), drawn as the window's picture draws it over the frame
/// without it, for DLSS-G's `kBufferTypeUIColorAndAlpha`: with both tagged,
/// DLSS-G generates the frame without the interface and lays the interface
/// over it again (user interface recomposition), so the interface is not
/// warped along the scene's motion in the generated frames.
static UI: Mutex<Hudless> = Mutex::new(Hudless::new());

/// Where the title's picture stands for [`draw_hudless`].
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum Scene {
    /// The interface is drawn into it (one plane): no use without a capture.
    WithInterface,
    /// The interface is a plane of its own and the picture is readable by
    /// pixel shaders: drawn through the planes pass.
    Readable,
    /// The interface is a plane of its own and the picture is copied whole
    /// to the window (its size and format, no exposure or letterboxing),
    /// at rest as a copy's source: copied as it is.
    Whole,
}

/// Records on `list` the frame without the interface into our texture of
/// the window's `size` and format `out`, drawn as the window's picture is:
/// from `copy` (the title's picture before its interface composite,
/// `crate::hudless`, a copy's destination at rest) through the planes pass,
/// else from `scene` (the title's picture, `scene_format`) as [`Scene`] says.
/// Nothing without either. Streamline compares it with the back buffer to
/// tell the interface, so both must be drawn alike.
#[allow(clippy::too_many_arguments)]
pub(crate) fn draw_hudless(
    host: &crate::host::Host,
    list: &ID3D12GraphicsCommandList,
    size: [u32; 2],
    out: windows::Win32::Graphics::Dxgi::Common::DXGI_FORMAT,
    scene: &ID3D12Resource,
    scene_format: windows::Win32::Graphics::Dxgi::Common::DXGI_FORMAT,
    scene_kind: Scene,
    copy: Option<ID3D12Resource>,
) {
    let mut held = HUDLESS.lock().unwrap_or_else(|e| e.into_inner());
    held.drawn = None;
    held.kind = None;
    held.age_retired();
    // `LARP_FG_HUDLESS=0` leaves it out, as for larp's own frame generation.
    if !crate::hudless::wanted() {
        return;
    }
    let Some(bare) = bare_from(copy.is_some(), scene_kind) else { return };
    let Some(target) = held.next_texture(host, size, out, "the frame without the interface") else { return };
    let t = crate::host::transition;
    // SAFETY: an open list of ours; our texture at rest; the copy at rest as
    // a copy's destination, or the scene in the state `scene_kind` says.
    let drawn = unsafe {
        match bare {
            Bare::Copy | Bare::Scene => {
                let source = match bare {
                    Bare::Copy => copy.clone().expect("a copy"),
                    _ => scene.clone(),
                };
                // On the stack: the source's barrier is used only for the
                // copy (`transition` borrows, so an unused one costs nothing).
                let n = if bare == Bare::Copy { 2 } else { 1 };
                let before = [
                    t(&target, D3D12_RESOURCE_STATE_NON_PIXEL_SHADER_RESOURCE, D3D12_RESOURCE_STATE_RENDER_TARGET),
                    t(&source, D3D12_RESOURCE_STATE_COPY_DEST, D3D12_RESOURCE_STATE_PIXEL_SHADER_RESOURCE),
                ];
                list.ResourceBarrier(&before[..n]);
                let drawn = crate::planes::record(host, list, &target, size, out, &source, scene_format, false);
                let after = [
                    t(&target, D3D12_RESOURCE_STATE_RENDER_TARGET, D3D12_RESOURCE_STATE_NON_PIXEL_SHADER_RESOURCE),
                    t(&source, D3D12_RESOURCE_STATE_PIXEL_SHADER_RESOURCE, D3D12_RESOURCE_STATE_COPY_DEST),
                ];
                list.ResourceBarrier(&after[..n]);
                drawn
            }
            Bare::Whole => {
                // As the window's picture is made: the same copy, which
                // needs the window's size and a format of its family
                // ("copied whole" in `crate::host` means both). A copy that
                // does not fit does nothing, and the texture would hold an
                // earlier frame: then none is tagged.
                let d = scene.GetDesc();
                let fits = d.Width == u64::from(size[0]) && d.Height == size[1] && crate::host::swap_format(d.Format) == Some(out);
                debug_assert!(fits, "a whole-copied picture of {}x{} format {} for a window of {size:?} format {}", d.Width, d.Height, d.Format.0, out.0);
                if fits {
                    list.ResourceBarrier(&[t(&target, D3D12_RESOURCE_STATE_NON_PIXEL_SHADER_RESOURCE, D3D12_RESOURCE_STATE_COPY_DEST)]);
                    list.CopyResource(&target, scene);
                    list.ResourceBarrier(&[t(&target, D3D12_RESOURCE_STATE_COPY_DEST, D3D12_RESOURCE_STATE_NON_PIXEL_SHADER_RESOURCE)]);
                } else {
                    static SAID: AtomicBool = AtomicBool::new(false);
                    if !SAID.swap(true, Relaxed) {
                        tracing::warn!(picture = ?(d.Width, d.Height, d.Format.0), window = ?(size, out.0), "Streamline: the whole-copied picture does not fit the window; no frame without the interface tagged (said once)");
                    }
                }
                fits
            }
        }
    };
    if drawn {
        held.drawn = Some((target, size));
        held.kind = Some(bare);
    }
}

/// The format of the interface's texture for DLSS-G
/// ([`UI`]). Its alpha needs more than R10G10B10A2's 2 bits and DLSS-G takes
/// no FP16, so 8 bits a channel, holding the colours the window's picture is
/// made of (HDR10's PQ codes under HDR), as #1971 found.
const UI_FORMAT: windows::Win32::Graphics::Dxgi::Common::DXGI_FORMAT =
    windows::Win32::Graphics::Dxgi::Common::DXGI_FORMAT_R8G8B8A8_UNORM;

/// Draws the interface alone for DLSS-G ([`UI`]) after
/// [`draw_hudless`], with `draw` (the interface planes drawn as over the
/// window's picture, into the target and format it is given; false if
/// none was drawn). Only where the frame without the interface was drawn
/// from the title's picture with the interface in planes of its own (not
/// a capture, whose interface the title drew into the picture), and not
/// while a panel of the layer's own is shown (`overlay`: drawn into the
/// back buffer alone, it would be in neither texture and missing from the
/// generated frames). `LARP_SL_UI=0` leaves it out.
pub(crate) fn draw_ui(
    host: &crate::host::Host,
    list: &ID3D12GraphicsCommandList,
    size: [u32; 2],
    overlay: bool,
    draw: impl FnOnce(&ID3D12Resource, windows::Win32::Graphics::Dxgi::Common::DXGI_FORMAT) -> bool,
) {
    let mut held = UI.lock().unwrap_or_else(|e| e.into_inner());
    held.drawn = None;
    held.age_retired();
    if overlay || !ui_wanted() {
        return;
    }
    let bare = {
        let hudless = HUDLESS.lock().unwrap_or_else(|e| e.into_inner());
        hudless.drawn.as_ref().filter(|(_, s)| *s == size).and(hudless.kind)
    };
    if !matches!(bare, Some(Bare::Scene | Bare::Whole)) {
        return;
    }
    let Some(target) = held.next_texture(host, size, UI_FORMAT, "the interface alone") else { return };
    let t = crate::host::transition;
    let rtv = host.rtv(0, Some(&target), None);
    // SAFETY: an open list of ours; our texture at rest.
    unsafe {
        list.ResourceBarrier(&[t(&target, D3D12_RESOURCE_STATE_NON_PIXEL_SHADER_RESOURCE, D3D12_RESOURCE_STATE_RENDER_TARGET)]);
        list.ClearRenderTargetView(rtv, &[0.0; 4], None);
    }
    let drawn = draw(&target, UI_FORMAT);
    // SAFETY: as above.
    unsafe {
        list.ResourceBarrier(&[t(&target, D3D12_RESOURCE_STATE_RENDER_TARGET, D3D12_RESOURCE_STATE_NON_PIXEL_SHADER_RESOURCE)]);
    }
    if drawn {
        held.drawn = Some((target, size));
    }
}

/// `LARP_SL_UI=0` leaves the interface alone out ([`draw_ui`]): read
/// once, not at each present.
fn ui_wanted() -> bool {
    static WANTED: OnceLock<bool> = OnceLock::new();
    *WANTED.get_or_init(|| !std::env::var("LARP_SL_UI").is_ok_and(|v| v.trim() == "0"))
}

/// The interface alone drawn for the present about to be made, once.
fn take_ui() -> Option<(ID3D12Resource, [u32; 2])> {
    UI.lock().unwrap_or_else(|e| e.into_inner()).drawn.take()
}

/// The HUD-less ring's length for a swap chain of `buffers` back buffers.
///
/// Slot `n % len` is drawn again at present `n + len`. A present of
/// Streamline's proxy may be queued while up to `buffers` earlier presents are
/// still in flight on the GPU (Streamline's DLSS-G reads the tagged texture
/// when it generates on its present queue, after `slSetTagForFrame` returns);
/// with `buffers` slots the oldest in-flight present's texture would be the
/// one redrawn. One slot more than the back buffers keeps it out of reach of
/// every present that can still be in flight, as #1971's present-time rings
/// (`in_flight + 1`) do.
fn ring_len(buffers: u32) -> usize {
    buffers as usize + 1
}

#[cfg(test)]
#[test]
fn hudless_ring_slot_is_not_redrawn_while_a_present_may_still_read_it() {
    // Every back-buffer count `LARP_SL_BUFFERS` allows.
    for buffers in 2..=8u32 {
        let len = ring_len(buffers);
        // Drive the ring as `draw_hudless` does and record, per slot, the
        // present that last drew it.
        let mut last_drawn: Vec<Option<u64>> = vec![None; len];
        let mut next = 0usize;
        for present in 0..(len as u64 * 10) {
            let slot = next % len;
            next = (next + 1) % len;
            if let Some(earlier) = last_drawn[slot] {
                // The earlier present may be in flight until `buffers` presents
                // after it have been queued; its texture must outlive that.
                assert!(
                    present - earlier > u64::from(buffers),
                    "buffers {buffers}: slot {slot} redrawn at present {present}, drawn at {earlier}"
                );
            }
            last_drawn[slot] = Some(present);
        }
    }
}

/// Where the frame without the interface comes from ([`draw_hudless`]).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Bare {
    /// The capture of the title's picture before its interface composite.
    Copy,
    /// The title's picture itself, through the planes pass.
    Scene,
    /// The title's picture itself, copied whole.
    Whole,
}

/// The capture when there is one (`copy`), else the scene when it has no
/// interface drawn in, else nothing.
fn bare_from(copy: bool, scene: Scene) -> Option<Bare> {
    match (copy, scene) {
        (true, _) => Some(Bare::Copy),
        (false, Scene::Readable) => Some(Bare::Scene),
        (false, Scene::Whole) => Some(Bare::Whole),
        (false, Scene::WithInterface) => None,
    }
}

#[cfg(test)]
#[test]
fn the_frame_without_the_interface_is_the_capture_then_the_scene() {
    assert_eq!(bare_from(true, Scene::WithInterface), Some(Bare::Copy));
    assert_eq!(bare_from(true, Scene::Readable), Some(Bare::Copy));
    assert_eq!(bare_from(true, Scene::Whole), Some(Bare::Copy));
    assert_eq!(bare_from(false, Scene::Readable), Some(Bare::Scene));
    // Several planes copied whole (a native ultrawide): the scene, copied.
    assert_eq!(bare_from(false, Scene::Whole), Some(Bare::Whole));
    // The interface drawn into the scene and no capture: no tag, not the scene.
    assert_eq!(bare_from(false, Scene::WithInterface), None);
}

/// The frame without the interface drawn for the present about to be made,
/// once, with its size.
fn take_hudless() -> Option<(ID3D12Resource, [u32; 2])> {
    HUDLESS.lock().unwrap_or_else(|e| e.into_inner()).drawn.take()
}

/// The format of the interface alone (`DXGI_FORMAT`), 0
/// before the first is drawn: `ui_buffer_format` for `slDLSSGSetOptions`.
fn ui_format() -> u32 {
    let held = UI.lock().unwrap_or_else(|e| e.into_inner());
    if held.ring.is_empty() { 0 } else { held.format as u32 }
}

/// Presents in a row with the interface tagged before DLSS-G is asked to
/// lay it over the generated frames again.
const RECOMPOSE_AFTER: u32 = 8;

/// Whether user interface recomposition is to be on, given the presents in
/// a row the interface was tagged at (`run`, this one counted) and whether
/// it is on: on after [`RECOMPOSE_AFTER`], kept while the run goes on, off
/// at once when it breaks.
fn wants_recomposition(run: u32, on: bool) -> bool {
    run > 0 && (on || run >= RECOMPOSE_AFTER)
}

#[cfg(test)]
#[test]
fn recomposition_waits_for_a_run_of_interfaces_and_stops_at_once() {
    assert!(!wants_recomposition(0, false));
    assert!(!wants_recomposition(0, true));
    assert!(!wants_recomposition(RECOMPOSE_AFTER - 1, false));
    assert!(wants_recomposition(RECOMPOSE_AFTER, false));
    assert!(wants_recomposition(1, true));
}

#[test]
fn a_missing_frame_breaks_the_ui_run_even_when_generation_is_already_off() {
    let mut state = State { ui_run: RECOMPOSE_AFTER - 1, ..State::default() };
    switch(&Functions::default(), &mut state, false, 3, [1920, 1080]);
    assert_eq!(state.ui_run, 0);
    assert!(!wants_recomposition(state.ui_run + 1, state.recompose));
}

/// The format of the frames without the interface (`DXGI_FORMAT`), 0 before
/// the first is drawn: `hud_less_buffer_format` for `slDLSSGSetOptions`.
fn hudless_format() -> u32 {
    let held = HUDLESS.lock().unwrap_or_else(|e| e.into_inner());
    if held.ring.is_empty() { 0 } else { held.format as u32 }
}

macro_rules! once {
    ($level:ident, $($arg:tt)*) => {{
        static ONCE: std::sync::Once = std::sync::Once::new();
        ONCE.call_once(|| tracing::$level!($($arg)*));
    }};
}

/// Whether DLSS frame generation goes through Streamline: only with
/// `LARP_FG_BACKEND=streamline` (or `sl`), or when `larp run` picked it for
/// MFG Unlocker ([`prefer`]). Else larp's own NGX path, on Windows and
/// under Wine alike.
pub fn backend_streamline() -> bool {
    static ON: OnceLock<bool> = OnceLock::new();
    *ON.get_or_init(|| {
        let on = asks_streamline(std::env::var_os("LARP_FG_BACKEND").as_deref());
        if on {
            tracing::info!("frame generation: Streamline backend asked for (LARP_FG_BACKEND=streamline)");
        }
        on || PREFERRED.load(Acquire)
    })
}

/// `LARP_FG_BACKEND` names Streamline (`streamline` or `sl`), as
/// [`larp_core::switch::word`] reads it.
fn asks_streamline(value: Option<&std::ffi::OsStr>) -> bool {
    let backends = ["ngx", "streamline", "sl"];
    let backend = larp_core::switch::word_in("LARP_FG_BACKEND", value, &backends);
    matches!(backend, Some("streamline" | "sl"))
}

/// [`prefer`] was called.
static PREFERRED: AtomicBool = AtomicBool::new(false);

/// Picks the Streamline backend without `LARP_FG_BACKEND`: `larp run` does
/// when MFG Unlocker is asked for, the variable is not set and
/// [`find_runtime`] found Streamline (the unlocker lets DLSS frame
/// generation through only after Streamline's start). Call before the host
/// device is made; later it changes nothing.
pub fn prefer() {
    PREFERRED.store(true, Release);
}

struct Library(windows_sys::Win32::Foundation::HMODULE);

impl Drop for Library {
    fn drop(&mut self) {
        // SAFETY: this owns the reference LoadLibraryExW took.
        unsafe { windows_sys::Win32::Foundation::FreeLibrary(self.0) };
    }
}

// SAFETY: a module handle.
unsafe impl Send for Library {}
// SAFETY: as above.
unsafe impl Sync for Library {}

struct Sl {
    _library: Library,
    init: abi::SlInit,
    is_feature_supported: abi::SlIsFeatureSupported,
    set_tag_for_frame: abi::SlSetTagForFrame,
    get_feature_requirements: abi::SlGetFeatureRequirements,
    get_feature_version: abi::SlGetFeatureVersion,
    upgrade_interface: abi::SlUpgradeInterface,
    set_constants: abi::SlSetConstants,
    get_native_interface: abi::SlGetNativeInterface,
    get_feature_function: abi::SlGetFeatureFunction,
    get_new_frame_token: abi::SlGetNewFrameToken,
    set_d3d_device: abi::SlSetD3DDevice,
}

static SL: OnceLock<Sl> = OnceLock::new();

#[derive(Default)]
struct Functions {
    dlssg_set_options: Option<abi::SlDlssgSetOptions>,
    dlssg_get_state: Option<abi::SlDlssgGetState>,
    reflex_set_options: Option<abi::SlReflexSetOptions>,
    reflex_sleep: Option<abi::SlReflexSleep>,
    pcl_set_marker: Option<abi::SlPclSetMarker>,
}

static FUNCTIONS: OnceLock<Functions> = OnceLock::new();
/// slInit said DLSS-G and Reflex are supported on this adapter.
static SUPPORTED: AtomicBool = AtomicBool::new(false);
/// The device was handed over and the functions found.
static FG_READY: AtomicBool = AtomicBool::new(false);
static REFLEX_READY: AtomicBool = AtomicBool::new(false);
/// Our swap chain is Streamline's proxy.
static SWAP_CHAIN_PROXIED: AtomicBool = AtomicBool::new(false);
/// Why Streamline is not in, for the menu's status.
static WHY_NOT: OnceLock<String> = OnceLock::new();
/// The card Streamline's support was checked on ([`default_adapter`]).
static CHECKED_ON: OnceLock<windows::Win32::Foundation::LUID> = OnceLock::new();

struct Proxies {
    _device: ID3D12Device,
    queue: ID3D12CommandQueue,
}

// SAFETY: D3D12 objects are free-threaded.
unsafe impl Send for Proxies {}
// SAFETY: as above.
unsafe impl Sync for Proxies {}

static PROXIES: OnceLock<Proxies> = OnceLock::new();

/// Frame generation through Streamline can run: device and swap chain are
/// its proxies.
pub(crate) fn live() -> bool {
    FG_READY.load(Acquire) && SWAP_CHAIN_PROXIED.load(Acquire)
}

/// The device was handed to Streamline for frame generation (its swap chain
/// is made through it when the presenter is made).
pub(crate) fn ready() -> bool {
    FG_READY.load(Acquire)
}

/// Reflex goes through Streamline ([`crate::reflex`]).
pub(crate) fn reflex_ready() -> bool {
    REFLEX_READY.load(Acquire)
}

/// The back buffers of a swap chain Streamline owns.
pub(crate) fn buffers() -> u32 {
    static N: OnceLock<u32> = OnceLock::new();
    *N.get_or_init(|| {
        std::env::var("LARP_SL_BUFFERS").ok().and_then(|v| v.trim().parse::<u32>().ok()).filter(|n| (2..=8).contains(n)).unwrap_or(4)
    })
}

/// The folder Streamline is loaded from: `LARP_STREAMLINE_DIR`, else the
/// first of the usual places that holds the interposer.
pub fn dir() -> Option<PathBuf> {
    if let Some(v) = larp_core::config::env_path("LARP_STREAMLINE_DIR") {
        return Some(v);
    }
    usual_dirs().into_iter().find(|d| d.join(INTERPOSER).is_file())
}

/// The usual places of Streamline's folder, in the order they are tried.
fn usual_dirs() -> Vec<PathBuf> {
    let mut candidates = Vec::new();
    if let Some(exe_dir) = std::env::current_exe().ok().and_then(|p| p.parent().map(Path::to_path_buf)) {
        candidates.push(exe_dir.join("streamline"));
        candidates.push(exe_dir.join("dlss"));
    }
    if let Some(dlss) = larp_core::config::env_path("LARP_DLSS_PATH") {
        candidates.push(dlss);
    }
    candidates
}

/// What Streamline loads from its folder for frame generation, besides the
/// interposer: the plugins of the features [`init`] asks for.
const PLUGINS: [&str; 4] = ["sl.common.dll", "sl.dlss_g.dll", "sl.reflex.dll", "sl.pcl.dll"];

/// A file of Streamline's that is not there, and the folders it was looked
/// for in.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct MissingFile {
    pub file: &'static str,
    pub searched: Vec<PathBuf>,
}

/// The folder [`dir`] gives if the interposer and every plugin of frame
/// generation are in it, else the first file missing. Nothing is loaded or
/// verified here: [`init`] does both.
pub fn find_runtime() -> Result<PathBuf, MissingFile> {
    let Some(dir) = dir().filter(|d| d.join(INTERPOSER).is_file()) else {
        let searched = match larp_core::config::env_path("LARP_STREAMLINE_DIR") {
            Some(v) => vec![v],
            None => usual_dirs(),
        };
        return Err(MissingFile { file: INTERPOSER, searched });
    };
    match PLUGINS.iter().find(|file| !dir.join(file).is_file()) {
        Some(&file) => Err(MissingFile { file, searched: vec![dir] }),
        None => Ok(dir),
    }
}

/// Loads Streamline and asks for DLSS-G, Reflex and PCL; call once, before
/// the host device is made, and only with [`backend_streamline`] (the
/// caller checks; this checks again). Fails soft: logged, and the plain
/// present stays.
pub(crate) fn init() {
    static ONCE: std::sync::Once = std::sync::Once::new();
    ONCE.call_once(|| {
        if !backend_streamline() {
            return;
        }
        match load_and_init() {
            Ok(()) => {}
            Err(why) => {
                tracing::warn!("Streamline frame generation (LARP_FG_BACKEND=streamline): {why}; larp's own present stays");
                let _ = WHY_NOT.set(why);
            }
        }
    });
}

fn load_and_init() -> Result<(), String> {
    let dir = dir().ok_or_else(|| {
        format!("no {INTERPOSER} found (LARP_STREAMLINE_DIR, <exe>\\streamline, <exe>\\dlss)")
    })?;
    let path = std::path::absolute(dir.join(INTERPOSER)).map_err(|e| e.to_string())?;
    if !path.is_file() {
        return Err(format!("no {INTERPOSER} in {}", dir.display()));
    }
    if std::env::var("LARP_STREAMLINE_VERIFY").is_ok_and(|v| v.trim() == "0") {
        tracing::warn!("Streamline: the interposer's signature is not checked (LARP_STREAMLINE_VERIFY=0)");
    } else {
        verify_signature(&path)?;
    }
    let loaded = load(&path)?;
    let _ = SL.set(loaded);
    let sl = SL.get().ok_or("Streamline was loaded twice")?;
    let dlss_dir = crate::dlss::model_folder().map(PathBuf::from).filter(|d| d.is_dir());
    let search_dirs = plugin_search_paths(&dir, dlss_dir.as_deref());
    let wide_dirs: Vec<Vec<u16>> = search_dirs.iter().map(|p| wide(p)).collect();
    let paths: Vec<*const u16> = wide_dirs.iter().map(|w| w.as_ptr()).collect();
    let log_dir = std::env::var_os("LARP_STREAMLINE_LOG").filter(|v| !v.is_empty() && v != "0").map(PathBuf::from);
    let log_wide = log_dir.as_deref().map(wide);
    let features = [abi::FEATURE_DLSS_G, abi::FEATURE_REFLEX, abi::FEATURE_PCL];
    let preferences = abi::Preferences {
        base: abi::BaseStructure::new(abi::PREFERENCES, 1),
        show_console: false,
        log_level: if log_dir.is_some() { abi::LOG_VERBOSE } else { abi::LOG_DEFAULT },
        paths_to_plugins: paths.as_ptr(),
        num_paths_to_plugins: paths.len() as u32,
        path_to_logs_and_data: log_wide.as_ref().map_or(std::ptr::null(), |w| w.as_ptr()),
        allocate_callback: std::ptr::null(),
        release_callback: std::ptr::null(),
        log_message_callback: Some(log_message),
        // No downloads (OTA): only what is in the folder runs.
        flags: abi::DISABLE_CL_STATE_TRACKING
            | abi::DISABLE_DEBUG_TEXT
            | abi::USE_MANUAL_HOOKING
            | abi::USE_DXGI_FACTORY_PROXY
            | abi::USE_FRAME_BASED_RESOURCE_TAGGING,
        features_to_load: features.as_ptr(),
        num_features_to_load: features.len() as u32,
        application_id: 0,
        engine: abi::ENGINE_CUSTOM,
        engine_version: ENGINE_VERSION.as_ptr(),
        project_id: PROJECT_ID.as_ptr(),
        render_api: abi::RENDER_API_D3D12,
    };
    // SAFETY: a filled preferences structure; the library copies what it keeps.
    let code = unsafe { (sl.init)(&preferences, abi::SDK_VERSION) };
    if code != 0 {
        return Err(format!("slInit failed: {} ({code})", abi::result_name(code)));
    }
    let adapter = default_adapter();
    let luid = adapter.as_ref().map(|a| a.1);
    if let Some(luid) = luid {
        let _ = CHECKED_ON.set(luid);
    }
    let supported = |feature: u32, name: &str| -> bool {
        let Some(luid) = luid else { return false };
        let info = abi::AdapterInfo {
            base: abi::BaseStructure::new(abi::ADAPTER_INFO, 1),
            device_luid: std::ptr::from_ref(&luid).cast(),
            device_luid_size: size_of_val(&luid) as u32,
            vk_physical_device: std::ptr::null_mut(),
        };
        // SAFETY: an adapter description that lives through the call.
        let code = unsafe { (sl.is_feature_supported)(feature, &info) };
        let needs = requirements(sl, feature);
        if code == abi::RESULT_OK {
            tracing::info!(requirements = needs, "Streamline: {name} is supported on this GPU");
            true
        } else {
            tracing::warn!(requirements = needs, "Streamline: {name} is not supported here: {} ({code})", abi::result_name(code));
            false
        }
    };
    let framegen = supported(abi::FEATURE_DLSS_G, "DLSS Frame Generation");
    let reflex = supported(abi::FEATURE_REFLEX, "Reflex");
    tracing::info!(
        library = %path.display(),
        adapter = adapter.as_ref().map_or("?", |a| a.0.as_str()),
        framegen,
        reflex,
        "Streamline loaded (manual hooking, no downloads)"
    );
    if !(framegen && reflex) {
        return Err("DLSS Frame Generation or Reflex is not supported on this adapter (see above)".into());
    }
    SUPPORTED.store(true, Release);
    Ok(())
}

fn requirements(sl: &Sl, feature: u32) -> String {
    // SAFETY: plain data; pointers null, counts zero.
    let mut r: abi::FeatureRequirements = unsafe { std::mem::zeroed() };
    r.base = abi::BaseStructure::new(abi::FEATURE_REQUIREMENTS, 2);
    // SAFETY: a structure to fill.
    if unsafe { (sl.get_feature_requirements)(feature, &mut r) } != 0 {
        return "?".into();
    }
    format!(
        "OS {} (needs {}), driver {} (needs {}){}{}",
        r.os_version_detected,
        r.os_version_required,
        r.driver_version_detected,
        r.driver_version_required,
        if r.flags & abi::REQUIRES_HARDWARE_SCHEDULING != 0 { ", hardware GPU scheduling" } else { "" },
        if r.flags & abi::REQUIRES_VSYNC_OFF != 0 { ", v-sync off" } else { "" },
    )
}

/// The card the host device is made on first (`host::create_host_device`,
/// #852): the first hardware card of DXGI's high-performance order, else
/// DXGI's first card. On a hybrid laptop DXGI's first card is often the
/// integrated GPU, which Streamline was asked about before (#617).
fn default_adapter() -> Option<(String, windows::Win32::Foundation::LUID)> {
    // SAFETY: plain factory and adapter queries.
    unsafe {
        let mut listed = Vec::new();
        if let Ok(factory) = CreateDXGIFactory2::<IDXGIFactory6>(DXGI_CREATE_FACTORY_FLAGS(0)) {
            // As in create_host_device: the order ends at the first error.
            while let Ok(adapter) = factory.EnumAdapterByGpuPreference::<IDXGIAdapter1>(
                listed.len() as u32,
                DXGI_GPU_PREFERENCE_HIGH_PERFORMANCE,
            ) {
                listed.push(adapter.GetDesc1().ok());
            }
        }
        let desc = match first_tried(&listed) {
            // A card without a description is tried there too; it has no
            // LUID to check here.
            Some(at) => listed[at]?,
            None => CreateDXGIFactory1::<IDXGIFactory1>()
                .ok()?
                .EnumAdapters1(0)
                .ok()?
                .GetDesc1()
                .ok()?,
        };
        let len = desc.Description.iter().position(|&c| c == 0).unwrap_or(desc.Description.len());
        Some((String::from_utf16_lossy(&desc.Description[..len]), desc.AdapterLuid))
    }
}

/// The place of the first card of `listed` that `create_host_device` tries:
/// not a software adapter (a card without a description is tried too).
fn first_tried(listed: &[Option<DXGI_ADAPTER_DESC1>]) -> Option<usize> {
    listed.iter().position(|desc| {
        desc.is_none_or(|desc| desc.Flags & (DXGI_ADAPTER_FLAG_SOFTWARE.0 as u32) == 0)
    })
}

/// Matches Streamline's per-present `setDynamicMFGParams failed` log line on
/// Wine/dxvk-nvapi, which lacks `NvAPI_D3D_SetReflexSync`.
fn is_wine_rsync_mfg_noise(text: &str) -> bool {
    text.contains("setDynamicMFGParams failed")
}

unsafe extern "C" fn log_message(kind: u32, message: *const c_char) {
    if message.is_null() {
        return;
    }
    // SAFETY: a NUL-terminated message for the call.
    let text = unsafe { CStr::from_ptr(message) }.to_string_lossy();
    let text = text.trim_end();
    // (Every plugin in the folder that was not asked for says so.)
    if text.contains("since it is was not requested by the host") {
        return;
    }
    if is_wine_rsync_mfg_noise(text) && crate::host::on_wine() {
        static ONCE: std::sync::Once = std::sync::Once::new();
        ONCE.call_once(|| {
            tracing::warn!(
                target: "streamline",
                "{text} (suppressed on subsequent presents: Wine/dxvk-nvapi lacks NvAPI_D3D_SetReflexSync)"
            );
        });
        return;
    }
    static SAID: AtomicU64 = AtomicU64::new(0);
    match kind {
        abi::LOG_ERROR | abi::LOG_WARN => {
            // A bound: Streamline repeats itself every frame when unhappy.
            let n = SAID.fetch_add(1, Relaxed);
            if n < 200 || n.is_multiple_of(1000) {
                if kind == abi::LOG_ERROR {
                    tracing::error!(target: "streamline", "{text}");
                } else {
                    tracing::warn!(target: "streamline", "{text}");
                }
            }
        }
        _ => tracing::debug!(target: "streamline", "{text}"),
    }
}

fn wide(path: &Path) -> Vec<u16> {
    use std::os::windows::ffi::OsStrExt;
    path.as_os_str().encode_wide().chain([0]).collect()
}

/// Plugin and NGX feature search folders passed to `slInit`: Streamline's own
/// folder always comes first (so Streamline loads its plugins from there),
/// followed by the DLSS model folder (`LARP_DLSS_PATH` / `<exe>\dlss`) when
/// distinct. Streamline's `sl.common` forwards all `paths_to_plugins` entries
/// to `NVSDK_NGX_FeatureCommonInfo::PathListInfo` on `slSetD3DDevice`, so
/// omitting the DLSS folder causes larp's subsequent NGX DLSS Super Resolution
/// init to fail with `0xBAD00004` (`FeatureNotFound`) unless `nvngx_dlss.dll`
/// is duplicated into `<exe>\streamline` (issue #1080).
fn plugin_search_paths(streamline_dir: &Path, dlss_dir: Option<&Path>) -> Vec<PathBuf> {
    let primary = std::path::absolute(streamline_dir).unwrap_or_else(|_| streamline_dir.to_path_buf());
    let mut dirs = vec![primary.clone()];
    if let Some(dlss) = dlss_dir {
        let secondary = std::path::absolute(dlss).unwrap_or_else(|_| dlss.to_path_buf());
        if !same_path(&primary, &secondary) {
            dirs.push(secondary);
        }
    }
    dirs
}

fn same_path(a: &Path, b: &Path) -> bool {
    if let (Ok(ca), Ok(cb)) = (std::fs::canonicalize(a), std::fs::canonicalize(b)) {
        return ca == cb;
    }
    let norm = |p: &Path| {
        p.to_string_lossy()
            .trim_end_matches(['\\', '/'])
            .replace('/', "\\")
            .to_ascii_lowercase()
    };
    norm(a) == norm(b)
}

/// The interposer is NVIDIA's, by its Authenticode signature.
fn verify_signature(path: &Path) -> Result<(), String> {
    use windows_sys::Win32::Security::WinTrust::*;
    let file = wide(path);
    let mut info = WINTRUST_FILE_INFO {
        cbStruct: size_of::<WINTRUST_FILE_INFO>() as u32,
        pcwszFilePath: file.as_ptr(),
        hFile: std::ptr::null_mut(),
        pgKnownSubject: std::ptr::null_mut(),
    };
    let mut data = WINTRUST_DATA {
        cbStruct: size_of::<WINTRUST_DATA>() as u32,
        dwUIChoice: WTD_UI_NONE,
        fdwRevocationChecks: WTD_REVOKE_NONE,
        dwUnionChoice: WTD_CHOICE_FILE,
        Anonymous: WINTRUST_DATA_0 { pFile: &mut info },
        dwStateAction: WTD_STATEACTION_VERIFY,
        dwProvFlags: WTD_CACHE_ONLY_URL_RETRIEVAL | WTD_REVOCATION_CHECK_NONE,
        ..Default::default()
    };
    let mut action = WINTRUST_ACTION_GENERIC_VERIFY_V2;
    // SAFETY: filled structures that live through both calls.
    let code = unsafe { WinVerifyTrust(std::ptr::null_mut(), &mut action, (&raw mut data).cast()) };
    data.dwStateAction = WTD_STATEACTION_CLOSE;
    // SAFETY: as above; closes the state the first call opened.
    unsafe { WinVerifyTrust(std::ptr::null_mut(), &mut action, (&raw mut data).cast()) };
    if code == 0 {
        Ok(())
    } else {
        Err(format!(
            "{} is not validly signed ({:#x}; LARP_STREAMLINE_VERIFY=0 skips the check)",
            path.display(),
            code as u32
        ))
    }
}

fn load(path: &Path) -> Result<Sl, String> {
    use windows_sys::Win32::System::LibraryLoader::{
        GetProcAddress, LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR, LOAD_LIBRARY_SEARCH_SYSTEM32, LoadLibraryExW,
    };
    let file = wide(path);
    // Its own folder and System32 only, never the current folder.
    // SAFETY: a NUL-terminated full path.
    let module =
        unsafe { LoadLibraryExW(file.as_ptr(), std::ptr::null_mut(), LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_SYSTEM32) };
    if module.is_null() {
        return Err(format!("{INTERPOSER} did not load ({})", std::io::Error::last_os_error()));
    }
    let library = Library(module);
    let find = |name: &CStr| {
        // SAFETY: a loaded module and a NUL-terminated name.
        unsafe { GetProcAddress(module, name.as_ptr().cast()) }
            .map(|f| f as *const c_void)
            .ok_or_else(|| format!("{INTERPOSER} has no {}", name.to_string_lossy()))
    };
    macro_rules! get {
        ($name:literal, $t:ty) => {
            // SAFETY: the export of that name has the header's signature.
            unsafe { std::mem::transmute::<*const c_void, $t>(find($name)?) }
        };
    }
    Ok(Sl {
        init: get!(c"slInit", abi::SlInit),
        is_feature_supported: get!(c"slIsFeatureSupported", abi::SlIsFeatureSupported),
        set_tag_for_frame: get!(c"slSetTagForFrame", abi::SlSetTagForFrame),
        get_feature_requirements: get!(c"slGetFeatureRequirements", abi::SlGetFeatureRequirements),
        get_feature_version: get!(c"slGetFeatureVersion", abi::SlGetFeatureVersion),
        upgrade_interface: get!(c"slUpgradeInterface", abi::SlUpgradeInterface),
        set_constants: get!(c"slSetConstants", abi::SlSetConstants),
        get_native_interface: get!(c"slGetNativeInterface", abi::SlGetNativeInterface),
        get_feature_function: get!(c"slGetFeatureFunction", abi::SlGetFeatureFunction),
        get_new_frame_token: get!(c"slGetNewFrameToken", abi::SlGetNewFrameToken),
        set_d3d_device: get!(c"slSetD3DDevice", abi::SlSetD3DDevice),
        _library: library,
    })
}

fn log_version(sl: &Sl, feature: u32, name: &str) {
    let mut version = abi::FeatureVersion {
        base: abi::BaseStructure::new(abi::FEATURE_VERSION, 1),
        version_sl: abi::Version::default(),
        version_ngx: abi::Version::default(),
    };
    // SAFETY: a structure to fill.
    let code = unsafe { (sl.get_feature_version)(feature, &mut version) };
    if code == 0 {
        tracing::info!(streamline = %version.version_sl, ngx = %version.version_ngx, "Streamline: {name} loaded");
    }
}

/// Why Streamline stays out: the host device was made on another card than
/// its support was checked on (that card could not make the device the
/// layer needs, and `create_host_device` went on to the next one).
fn another_card(
    checked: Option<windows::Win32::Foundation::LUID>,
    made: windows::Win32::Foundation::LUID,
) -> Option<String> {
    let checked = checked?;
    (checked != made)
        .then(|| "the device was made on a different card from the one checked".to_owned())
}

#[cfg(test)]
mod card_tests {
    use super::{another_card, first_tried};
    use windows::Win32::Foundation::LUID;
    use windows::Win32::Graphics::Dxgi::{DXGI_ADAPTER_DESC1, DXGI_ADAPTER_FLAG_SOFTWARE};

    fn luid(low: u32) -> LUID {
        LUID {
            LowPart: low,
            HighPart: 0,
        }
    }

    fn card(low: u32, software: bool) -> DXGI_ADAPTER_DESC1 {
        DXGI_ADAPTER_DESC1 {
            AdapterLuid: luid(low),
            Flags: if software {
                DXGI_ADAPTER_FLAG_SOFTWARE.0 as u32
            } else {
                0
            },
            ..Default::default()
        }
    }

    /// #617: checked on the integrated GPU, device made on the dedicated one.
    #[test]
    fn streamline_stays_out_when_the_device_is_on_another_card() {
        assert_eq!(another_card(Some(luid(1)), luid(1)), None);
        assert_eq!(another_card(None, luid(1)), None);
        assert!(
            another_card(Some(luid(2)), luid(1)).is_some_and(|why| why.contains("different card"))
        );
    }

    #[test]
    fn the_first_hardware_card_of_the_order_is_checked() {
        let order = [
            Some(card(9, true)),
            Some(card(1, false)),
            Some(card(2, false)),
        ];
        assert_eq!(first_tried(&order), Some(1));
        // A card without a description is tried, as create_host_device does.
        assert_eq!(first_tried(&[Some(card(9, true)), None]), Some(1));
        assert_eq!(first_tried(&[Some(card(9, true))]), None);
        assert_eq!(first_tried(&[]), None);
    }
}

/// The host device is made: it is handed to Streamline, and the direct
/// queue is made through Streamline's device proxy. The native queue behind
/// that proxy is returned for the host's own submissions (the swap chain is
/// made on the proxy, [`swap_chain_factory`]); `None`: the host makes its
/// queue as before.
pub(crate) fn device_made(device: &ID3D12Device) -> Option<ID3D12CommandQueue> {
    if !SUPPORTED.load(Acquire) {
        return None;
    }
    // SAFETY: a plain query of the device.
    let made = unsafe { device.GetAdapterLuid() };
    if let Some(why) = another_card(CHECKED_ON.get().copied(), made) {
        SUPPORTED.store(false, Release);
        tracing::warn!("Streamline frame generation: {why}; larp's own present stays");
        let _ = WHY_NOT.set(why);
        return None;
    }
    let sl = SL.get()?;
    // SAFETY: the native device.
    let code = unsafe { (sl.set_d3d_device)(device.as_raw()) };
    if code != 0 {
        tracing::warn!("Streamline: slSetD3DDevice failed: {} ({code}); frame generation through it stays off", abi::result_name(code));
        return None;
    }
    let function = |feature: u32, name: &CStr| -> Option<*mut c_void> {
        let mut f = std::ptr::null_mut();
        // SAFETY: a NUL-terminated name and an out pointer.
        let code = unsafe { (sl.get_feature_function)(feature, name.as_ptr(), &mut f) };
        if code != 0 || f.is_null() {
            tracing::warn!("Streamline: no {} ({}, {code})", name.to_string_lossy(), abi::result_name(code));
            return None;
        }
        Some(f)
    };
    macro_rules! f {
        ($feature:expr, $name:literal, $t:ty) => {
            // SAFETY: the function of that name has the header's signature.
            function($feature, $name).map(|f| unsafe { std::mem::transmute::<*mut c_void, $t>(f) })
        };
    }
    let functions = Functions {
        dlssg_set_options: f!(abi::FEATURE_DLSS_G, c"slDLSSGSetOptions", abi::SlDlssgSetOptions),
        dlssg_get_state: f!(abi::FEATURE_DLSS_G, c"slDLSSGGetState", abi::SlDlssgGetState),
        reflex_set_options: f!(abi::FEATURE_REFLEX, c"slReflexSetOptions", abi::SlReflexSetOptions),
        reflex_sleep: f!(abi::FEATURE_REFLEX, c"slReflexSleep", abi::SlReflexSleep),
        pcl_set_marker: f!(abi::FEATURE_PCL, c"slPCLSetMarker", abi::SlPclSetMarker),
    };
    log_version(sl, abi::FEATURE_DLSS_G, "DLSS Frame Generation");
    log_version(sl, abi::FEATURE_REFLEX, "Reflex");
    let reflex = functions.reflex_set_options.is_some() && functions.reflex_sleep.is_some() && functions.pcl_set_marker.is_some();
    let have = reflex && functions.dlssg_set_options.is_some() && functions.dlssg_get_state.is_some();
    let _ = FUNCTIONS.set(functions);
    REFLEX_READY.store(reflex, Release);
    let queue = if have { proxied_queue(sl, device) } else { None };
    FG_READY.store(queue.is_some(), Release);
    if queue.is_none() {
        tracing::warn!("Streamline: DLSS Frame Generation stays off: the device hand-over did not complete");
    }
    queue
}

fn proxied_queue(sl: &Sl, device: &ID3D12Device) -> Option<ID3D12CommandQueue> {
    let mut raw = device.as_raw();
    // SAFETY: an owned reference of ours; on success `raw` is a new proxy
    // that holds its own reference to the device.
    let code = unsafe { (sl.upgrade_interface)(&mut raw) };
    if code != 0 || raw.is_null() || raw == device.as_raw() {
        tracing::warn!("Streamline: the device was not upgraded: {} ({code})", abi::result_name(code));
        return None;
    }
    // SAFETY: the proxy's one reference, now ours.
    let proxy_device = unsafe { ID3D12Device::from_raw(raw) };
    let desc = D3D12_COMMAND_QUEUE_DESC { Type: D3D12_COMMAND_LIST_TYPE_DIRECT, ..Default::default() };
    // SAFETY: plain queue creation through the proxy.
    let proxy_queue: ID3D12CommandQueue = match unsafe { proxy_device.CreateCommandQueue(&desc) } {
        Ok(q) => q,
        Err(e) => {
            tracing::warn!(error = %e, "Streamline: no queue from the device proxy");
            return None;
        }
    };
    let mut native = std::ptr::null_mut();
    // SAFETY: a proxy queue; the native one comes back with a reference.
    let code = unsafe { (sl.get_native_interface)(proxy_queue.as_raw(), &mut native) };
    if code != 0 || native.is_null() {
        tracing::warn!("Streamline: no native queue behind the proxy: {} ({code})", abi::result_name(code));
        return None;
    }
    // SAFETY: the reference slGetNativeInterface added.
    let native = unsafe { ID3D12CommandQueue::from_raw(native) };
    tracing::info!("Streamline: the direct queue was made through the device proxy (frame generation)");
    let _ = PROXIES.set(Proxies { _device: proxy_device, queue: proxy_queue });
    Some(native)
}

/// Streamline's proxy of `factory` and its proxy of the direct queue, for
/// the swap chain; `None` where frame generation through it is not ready.
pub(crate) fn swap_chain_factory(factory: &IDXGIFactory2) -> Option<(IDXGIFactory2, ID3D12CommandQueue)> {
    if !FG_READY.load(Acquire) {
        return None;
    }
    let sl = SL.get()?;
    let queue = PROXIES.get()?.queue.clone();
    let mut raw = factory.as_raw();
    // SAFETY: as for the device: a new proxy with its own reference.
    let code = unsafe { (sl.upgrade_interface)(&mut raw) };
    if code != 0 || raw.is_null() || raw == factory.as_raw() {
        tracing::warn!("Streamline: the DXGI factory was not upgraded: {} ({code})", abi::result_name(code));
        FG_READY.store(false, Release);
        return None;
    }
    // SAFETY: the proxy's reference, now ours.
    Some((unsafe { IDXGIFactory2::from_raw(raw) }, queue))
}

pub(crate) fn swap_chain_made(proxied: bool, error: Option<&windows::core::Error>) {
    SWAP_CHAIN_PROXIED.store(proxied, Release);
    if proxied {
        tracing::info!(buffers = buffers(), "Streamline: our swap chain is Streamline's proxy; DLSS Frame Generation runs on its presents");
    } else {
        FG_READY.store(false, Release);
        tracing::warn!(
            error = error.map(|e| e.to_string()).unwrap_or_default(),
            "Streamline: the swap chain could not be made through the proxy; made as before, frame generation off"
        );
    }
}

fn frame_token(sl: &Sl, index: u32) -> Option<*mut abi::FrameToken> {
    let mut token = std::ptr::null_mut();
    // SAFETY: an out pointer and an index.
    let code = unsafe { (sl.get_new_frame_token)(&mut token, &index) };
    (code == 0 && !token.is_null()).then_some(token)
}

/// Frame numbers given to Streamline are 32-bit and never 0.
fn index(frame: u64) -> u32 {
    (frame as u32).max(1)
}

// Reflex through Streamline, for `crate::reflex` (same frame numbers, same
// marker kinds: SL's PCL markers are NVAPI's).

/// `slReflexSetOptions`: 0 off, 1 low latency, 2 with boost. The SL result.
pub(crate) fn reflex_set(mode: u32) -> i32 {
    let Some(set) = FUNCTIONS.get().and_then(|f| f.reflex_set_options) else { return -1 };
    let options = abi::ReflexOptions {
        base: abi::BaseStructure::new(abi::REFLEX_OPTIONS, 1),
        mode,
        frame_limit_us: 0,
        use_markers_to_optimize: false,
        virtual_key: 0,
        id_thread: 0,
    };
    // SAFETY: filled options.
    unsafe { set(&options) }
}

/// `slReflexSleep` for frame `frame`.
pub(crate) fn reflex_sleep(frame: u64) -> i32 {
    let (Some(sl), Some(sleep)) = (SL.get(), FUNCTIONS.get().and_then(|f| f.reflex_sleep)) else { return -1 };
    let Some(token) = frame_token(sl, index(frame)) else { return -1 };
    // SAFETY: a live frame token.
    unsafe { sleep(token) }
}

/// `slPCLSetMarker` of `kind` (NVAPI's numbering) for frame `frame`.
pub(crate) fn pcl_marker(frame: u64, kind: u32) -> i32 {
    let (Some(sl), Some(marker)) = (SL.get(), FUNCTIONS.get().and_then(|f| f.pcl_set_marker)) else { return -1 };
    let Some(token) = frame_token(sl, index(frame)) else { return -1 };
    // SAFETY: a live frame token.
    unsafe { marker(kind, token) }
}

// Frame generation at the present.

#[derive(Default)]
struct State {
    /// Frame generation on, and the frames generated to each it was asked.
    on: bool,
    generated: u32,
    /// The most the card generates natively, as DLSS-G reported (0 not asked yet).
    native_most: u32,
    /// The most the card generates, within DLSS-G and MFG unlocker limits (0 not asked yet).
    most: u32,
    /// True after `slDLSSGSetOptions` stepped down from a rejected higher count.
    stepped_down: bool,
    /// The `hud_less_buffer_format` `slDLSSGSetOptions` was last given.
    hudless_format: u32,
    /// The `ui_buffer_format` and user interface
    /// recomposition `slDLSSGSetOptions` was last given; whether it refused
    /// recomposition (then the interface is tagged without it); and the
    /// presents in a row the interface alone was tagged at.
    ui_format: u32,
    recompose: bool,
    recompose_refused: bool,
    ui_run: u32,
    /// The input copies tagged last: kept until a later present.
    kept: Vec<Box<dyn std::any::Any + Send>>,
    /// Render, motion-vector and output sizes of the last usable present.
    previous_sizes: Option<[[u32; 2]; 3]>,
}

static STATE: Mutex<Option<State>> = Mutex::new(None);
static FG_PER: AtomicU32 = AtomicU32::new(1);
static FG_STATUS: AtomicU32 = AtomicU32::new(0);
static TAGGED: AtomicU64 = AtomicU64::new(0);
static UNTAGGED: AtomicU64 = AtomicU64::new(0);
static SHOWN: AtomicU64 = AtomicU64::new(0);
static PRESENTS: AtomicU64 = AtomicU64::new(0);
/// Presents in a row with frame generation on at which DLSS-G said it showed
/// no generated frame ([`quiet_step`]).
static QUIET: AtomicU32 = AtomicU32::new(0);

/// So many presents in a row with frame generation on and no generated frame
/// shown: the generator did not start (about ten seconds of play; DLSS-G
/// shows generated frames from its first presents on).
const QUIET_PRESENTS: u32 = 600;

/// The count of presents in a row without a generated frame after one more
/// at which `shown` frames were shown for the title's one, and whether this
/// present is the one at which it is said ([`QUIET_PRESENTS`], once until a
/// generated frame is shown again).
fn quiet_step(quiet: u32, shown: u32) -> (u32, bool) {
    if shown > 1 {
        return (0, false);
    }
    let quiet = quiet.saturating_add(1);
    (quiet, quiet == QUIET_PRESENTS)
}

/// Frame generation is on through Streamline, yet no generated frame has
/// been shown for [`QUIET_PRESENTS`] presents: whatever answers for DLSS-G
/// accepted the options and generates nothing. That is what MFG Unlocker
/// does on RTX 20/30 when its own start fails ("DLSS frame generation could
/// not start on this GPU", #4478): Streamline says supported, the options
/// are taken, and every present shows the title's frame alone. Never said
/// with OptiScaler beside `larp.exe`: the frames are then its generator's,
/// and DLSS-G's count of them is not its account.
fn refused(quiet: u32, optiscaler: bool) -> bool {
    quiet >= QUIET_PRESENTS && !optiscaler
}

/// What to do about [`refused`], for the log and the menu's status.
const REFUSED_ADVICE: &str = "with MFG Unlocker on an RTX 20/30 card add OptiScaler (FGInput=dlssg, FGOutput=xefg), or set the frame generator to FSR and remove the unlocker: docs/frame-generation.md";

/// Where the picture is in a back buffer of `size`: the part `bars` (the
/// window's aspect viewport) covers, or all of it where there are no bars.
fn picture_in(bars: Option<D3D12_VIEWPORT>, size: [u32; 2]) -> abi::Extent {
    bars.map_or(abi::Extent::sized(size), |v| picture_extent(&v))
}

/// The back buffer's pixels a viewport covers (the pixels whose centres
/// are inside it), as Streamline's extent.
fn picture_extent(v: &D3D12_VIEWPORT) -> abi::Extent {
    let edge = |x: f32| (x - 0.5).ceil().max(0.0) as u32;
    let (left, top) = (edge(v.TopLeftX), edge(v.TopLeftY));
    abi::Extent {
        top,
        left,
        width: edge(v.TopLeftX + v.Width).saturating_sub(left),
        height: edge(v.TopLeftY + v.Height).saturating_sub(top),
    }
}

/// Before the present of frame `frame` (its Reflex number) of a picture of
/// `size` (the back buffer's): the frame's constants and tags, and frame
/// generation switched as the layer's setting asks. Call only on a swap
/// chain that is Streamline's ([`live`]).
pub(crate) fn before_present(frame: u64, size: [u32; 2]) {
    if !live() {
        return;
    }
    let (Some(sl), Some(functions)) = (SL.get(), FUNCTIONS.get()) else { return };
    PRESENTS.fetch_add(1, Relaxed);
    let wanted = crate::dlssfg::asked_count();
    let mut state = STATE.lock().unwrap_or_else(|e| e.into_inner());
    let state = state.get_or_insert_with(State::default);
    let inputs = crate::dlssfg::for_streamline(wanted != 0 && frame != 0);
    let previous_sizes = state.previous_sizes.take();
    if frame == 0 {
        // Reflex is not active: no frame number, no markers, no generation.
        if wanted != 0 {
            once!(warn, "Streamline: a present without a Reflex frame number (Reflex refused?): frame generation needs Reflex");
        }
        switch(functions, state, false, wanted, size);
        return;
    }
    let Some(token) = frame_token(sl, index(frame)) else {
        once!(warn, frame, "Streamline: no frame token");
        switch(functions, state, false, wanted, size);
        return;
    };
    let viewport = abi::ViewportHandle::new(VIEWPORT_FG);
    let sizes = inputs.as_ref().map(|f| [f.render, f.vectors_size, size]);
    // The frame without the interface (`draw_hudless`).
    let hudless = take_hudless();
    // The interface alone (`draw_ui`), only with the frame without it.
    let ui = take_ui().filter(|_| hudless.is_some());
    let mut ui_tagged = false;
    let tagged = inputs.as_ref().is_some_and(|f| {
        let constants = f.constants(previous_sizes != sizes);
        // SAFETY: constants for this frame and viewport.
        let code = unsafe { (sl.set_constants)(&constants, token, &viewport) };
        if code != 0 {
            once!(warn, "Streamline: slSetConstants: {} ({code})", abi::result_name(code));
            return false;
        }
        let mut depth = abi::Resource::texture(f.depth.as_raw(), INPUT_STATE);
        let mut vectors = abi::Resource::texture(f.vectors.as_raw(), INPUT_STATE);
        // Where the picture is in the back buffer: all of it, or the middle
        // with bars where the window's aspect differs (`planes::aspect_viewport`).
        // Untold, DLSS-G lays the depth and vectors over the whole buffer, the
        // bars included, so they miss the picture and every edge that moves
        // gets a halo in the generated frames (#5193). HUD-less and UI colour
        // buffers tagged alongside carry this same subrect.
        let picture = picture_in(crate::planes::aspect_viewport(size), size);
        // The frame without the interface (`draw_hudless`).
        let mut bare = hudless.as_ref().map(|(texture, _)| abi::Resource::texture(texture.as_raw(), INPUT_STATE));
        let bare_tag = if let (Some(bare), Some((_, bare_size))) = (bare.as_mut(), hudless.as_ref()) {
            once!(info, size = ?bare_size, "Streamline: the frame without the interface tagged (drawn as the window's picture)");
            let bare_ext = picture_in(crate::planes::aspect_viewport(*bare_size), *bare_size);
            abi::ResourceTag::new(bare, abi::BUFFER_HUDLESS_COLOR, abi::VALID_UNTIL_PRESENT, bare_ext)
        } else {
            // None drawn for this present: a null tag, so Streamline does
            // not keep an earlier frame's (or a texture since let go).
            abi::ResourceTag::new(std::ptr::null_mut(), abi::BUFFER_HUDLESS_COLOR, abi::VALID_UNTIL_PRESENT, picture)
        };
        // The interface alone, the window's size as the frame
        // without it; a null tag when there is none for this present.
        let mut ui_texture = ui.as_ref().map(|(texture, _)| abi::Resource::texture(texture.as_raw(), INPUT_STATE));
        let ui_tag = if let (Some(texture), Some((_, ui_size))) = (ui_texture.as_mut(), ui.as_ref()) {
            once!(info, size = ?ui_size, "Streamline: the interface alone tagged (UI colour and alpha)");
            let ui_ext = picture_in(crate::planes::aspect_viewport(*ui_size), *ui_size);
            abi::ResourceTag::new(texture, abi::BUFFER_UI_COLOR_AND_ALPHA, abi::VALID_UNTIL_PRESENT, ui_ext)
        } else {
            abi::ResourceTag::new(std::ptr::null_mut(), abi::BUFFER_UI_COLOR_AND_ALPHA, abi::VALID_UNTIL_PRESENT, picture)
        };
        // Always five: on the stack, not allocated each present.
        let tags = [
            abi::ResourceTag::new(&mut depth, abi::BUFFER_DEPTH, abi::VALID_UNTIL_PRESENT, abi::Extent::sized(f.render)),
            abi::ResourceTag::new(&mut vectors, abi::BUFFER_MOTION_VECTORS, abi::VALID_UNTIL_PRESENT, abi::Extent::sized(f.vectors_size)),
            abi::ResourceTag::new(std::ptr::null_mut(), abi::BUFFER_BACKBUFFER, abi::VALID_UNTIL_PRESENT, picture),
            bare_tag,
            ui_tag,
        ];
        // SAFETY: tags of live textures of ours in their state of rest;
        // the lists that wrote them were submitted before this present.
        let code = unsafe { (sl.set_tag_for_frame)(token, &viewport, tags.as_ptr(), tags.len() as u32, std::ptr::null_mut()) };
        if code != 0 {
            once!(warn, "Streamline: slSetTagForFrame: {} ({code})", abi::result_name(code));
            return false;
        }
        ui_tagged = ui_texture.is_some();
        once!(
            info,
            render = ?f.render,
            motion_vectors = ?f.vectors_size,
            back_buffer = ?size,
            camera = f.has_camera(),
            near = constants.camera_near,
            far = constants.camera_far,
            fov = constants.camera_fov,
            depth_inverted = constants.depth_inverted,
            jitter = ?constants.jitter_offset,
            mvec_scale = ?constants.mvec_scale,
            picture = ?picture,
            "Streamline: the first frame with depth and motion vectors tagged"
        );
        true
    });
    if !tagged && state.on {
        // A menu, load or rejected input invalidates the previous tags.
        let tags = [
            abi::BUFFER_DEPTH,
            abi::BUFFER_MOTION_VECTORS,
            abi::BUFFER_BACKBUFFER,
            abi::BUFFER_HUDLESS_COLOR,
            abi::BUFFER_UI_COLOR_AND_ALPHA,
        ]
        .map(|kind| abi::ResourceTag::new(std::ptr::null_mut(), kind, abi::VALID_UNTIL_PRESENT, abi::Extent::sized(size)));
        // SAFETY: null tags.
        unsafe { (sl.set_tag_for_frame)(token, &viewport, tags.as_ptr(), tags.len() as u32, std::ptr::null_mut()) };
    }
    if tagged { &TAGGED } else { &UNTAGGED }.fetch_add(1, Relaxed);
    if let Some(f) = inputs {
        // With the frame without the interface and UI tagged alongside; retire
        // evicted entries once past the proxy swap-chain window (#4409).
        state.kept.push(Box::new((f.keep, hudless.map(|(texture, _)| texture), ui.map(|(texture, _)| texture))));
        let keep_limit = kept_limit(buffers());
        while state.kept.len() > keep_limit {
            let old = state.kept.remove(0);
            crate::host::retire(old);
        }
    }
    state.ui_run = if ui_tagged { state.ui_run.saturating_add(1) } else { 0 };
    switch(functions, state, tagged, wanted, size);
    if tagged && state.on {
        state.previous_sizes = sizes;
    }
}

/// Keeps enough prior tagged input textures alive to cover the proxy
/// swapchain depth plus two frames in flight.
fn kept_limit(swapchain_buffers: u32) -> usize {
    (swapchain_buffers as usize).saturating_add(2)
}

fn switch(functions: &Functions, state: &mut State, on: bool, wanted: u32, size: [u32; 2]) {
    let on = on && wanted != 0;
    // A missing Reflex frame or token bypasses the normal UI tag count.
    if !on {
        state.ui_run = 0;
    }
    let Some(set_options) = functions.dlssg_set_options else { return };
    let viewport = abi::ViewportHandle::new(VIEWPORT_FG);
    if on && state.native_most == 0 {
        crate::mfg::try_unlock_loaded_providers();
        let mut options = abi::DlssgOptions::new(abi::DLSSG_ON);
        options.num_back_buffers = buffers();
        options.color_width = size[0];
        options.color_height = size[1];
        let mut s = abi::DlssgState::default();
        // SAFETY: a structure to fill, options informing the estimate.
        let code = functions.dlssg_get_state.map_or(-1, |get| unsafe { get(&viewport, &mut s, &options) });
        crate::mfg::try_unlock_loaded_providers();
        let native_most = if code == 0 { s.num_frames_to_generate_max.clamp(1, 5) } else { 1 };
        state.native_most = native_most;
        state.most = crate::mfg::effective_max_generated(native_most).clamp(1, 5);
        tracing::info!(most = state.most, native_most, code, "Streamline: DLSS Frame Generation: most frames generated to each on this card");
    } else if on && state.native_most != 0 && !state.stepped_down {
        let refreshed = crate::mfg::effective_max_generated(state.native_most).clamp(1, 5);
        if refreshed != state.most {
            state.most = refreshed;
        }
    }
    let generated = if on { wanted.min(state.most.max(1)) } else { 0 };
    // The format of the frame without the interface, as drawn now: a change
    // (the first drawn, a new swap chain format) is given to DLSS-G too.
    let format = hudless_format();
    // The interface laid over the generated frames again
    // (`draw_ui`) once it has been tagged a few presents in a row, off at
    // once at a present without it (a panel of the layer's shown, a frame
    // whose interface is the title's own): it is set before that present.
    let ui_format = ui_format();
    let recompose = on && !state.recompose_refused && wants_recomposition(state.ui_run, state.recompose);
    if on == state.on && generated == state.generated && format == state.hudless_format && ui_format == state.ui_format && recompose == state.recompose {
        return;
    }
    if on {
        crate::mfg::try_unlock_loaded_providers();
    }
    let try_set = |enable: bool, gen_count: u32, recompose: bool| -> i32 {
        let mut options = abi::DlssgOptions::new(if enable { abi::DLSSG_ON } else { abi::DLSSG_OFF });
        options.num_frames_to_generate = gen_count.max(1);
        options.flags = abi::DLSSG_RETAIN_RESOURCES_WHEN_OFF;
        options.num_back_buffers = buffers();
        options.color_width = size[0];
        options.color_height = size[1];
        options.hud_less_buffer_format = format;
        options.ui_buffer_format = ui_format;
        options.enable_user_interface_recomposition = abi::boolean(recompose);
        options.on_error_callback = Some(present_error);
        // SAFETY: filled options for viewport 0, on the presenting thread.
        unsafe { set_options(&viewport, &options) }
    };
    let was_on = state.on;
    let mut recompose = recompose;
    let mut code = try_set(on, generated, recompose);
    if recompose && code != abi::RESULT_OK && code != abi::RESULT_WARN_OUT_OF_VRAM {
        tracing::warn!(code, result = abi::result_name(code), "Streamline: DLSS Frame Generation refused user interface recomposition; the interface is tagged without it");
        state.recompose_refused = true;
        recompose = false;
        code = try_set(on, generated, false);
    }
    if recompose != state.recompose {
        tracing::info!(recompose, "Streamline: DLSS Frame Generation: the interface laid over the generated frames again");
    }
    tracing::info!(on, times = if on { generated + 1 } else { 1 }, code, result = abi::result_name(code), "Streamline: DLSS Frame Generation switched");
    if code == abi::RESULT_OK || code == abi::RESULT_WARN_OUT_OF_VRAM {
        if on && !was_on {
            crate::mfg::try_unlock_loaded_providers();
        }
        state.on = on;
        state.generated = generated;
        state.hudless_format = format;
        state.ui_format = ui_format;
        state.recompose = recompose;
        if on && !crate::mfg::gate_patched() {
            crate::mfg::try_unlock_loaded_providers();
            let unlocked = crate::mfg::effective_max_generated(state.native_most.max(1)).clamp(1, 5);
            if unlocked > state.most {
                state.most = unlocked;
                tracing::info!(most = state.most, "Streamline: DLSS Frame Generation: Ada MFG gate unlocked after provider load");
            }
        }
        if !on {
            FG_PER.store(1, Relaxed);
            QUIET.store(0, Relaxed);
        }
        return;
    }
    if on && generated > 1 {
        let mut fallbacks = Vec::with_capacity(2);
        let native = state.native_most.clamp(1, 5);
        if generated > native {
            fallbacks.push(native);
        }
        let last = fallbacks.last().copied().unwrap_or(generated);
        if last > 1 {
            fallbacks.push(1);
        }
        for fallback in fallbacks {
            let code = try_set(true, fallback, recompose);
            tracing::warn!(
                requested_times = generated + 1,
                fallback_times = fallback + 1,
                code,
                result = abi::result_name(code),
                "Streamline: slDLSSGSetOptions stepped down generated frames"
            );
            if code == abi::RESULT_OK || code == abi::RESULT_WARN_OUT_OF_VRAM {
                state.on = true;
                state.generated = fallback;
                state.hudless_format = format;
                state.ui_format = ui_format;
                state.recompose = recompose;
                state.most = state.most.min(fallback);
                state.stepped_down = true;
                return;
            }
        }
    }
}

unsafe extern "C" fn present_error(error: *const i32) {
    // SAFETY: the error for the call.
    let code = unsafe { error.as_ref() }.copied().unwrap_or(0);
    once!(warn, hresult = format_args!("{:#x}", code as u32), "Streamline: DLSS Frame Generation: a present failed");
}

fn extra_generated(num_frames_actually_presented: u32) -> u32 {
    num_frames_actually_presented.saturating_sub(1)
}

fn apply_after_present_state(fg_per: &AtomicU32, presented: Option<u32>) -> u32 {
    let value = presented.map_or(1, |n| n.max(1));
    fg_per.store(value, Relaxed);
    extra_generated(value)
}

fn shown_per_frame_from(is_live: bool, fg_per: &AtomicU32) -> u32 {
    if is_live { fg_per.load(Relaxed).max(1) } else { 1 }
}

/// After the present: what DLSS-G says it showed.
pub(crate) fn after_present() {
    if !live() {
        apply_after_present_state(&FG_PER, None);
        return;
    }
    let Some(get_state) = FUNCTIONS.get().and_then(|f| f.dlssg_get_state) else {
        apply_after_present_state(&FG_PER, None);
        return;
    };
    let on = STATE.lock().unwrap_or_else(|e| e.into_inner()).as_ref().is_some_and(|s| s.on);
    if !on {
        apply_after_present_state(&FG_PER, None);
        return;
    }
    let mut state = abi::DlssgState::default();
    let viewport = abi::ViewportHandle::new(VIEWPORT_FG);
    // SAFETY: a structure to fill, no options.
    let code = unsafe { get_state(&viewport, &mut state, std::ptr::null()) };
    if code != 0 {
        apply_after_present_state(&FG_PER, None);
        return;
    }
    let extra = apply_after_present_state(&FG_PER, Some(state.num_frames_actually_presented));
    let (quiet, say) = quiet_step(QUIET.load(Relaxed), state.num_frames_actually_presented);
    QUIET.store(quiet, Relaxed);
    if say && refused(quiet, crate::mfg::optiscaler().is_some()) {
        tracing::warn!(
            presents = quiet,
            external_unlocker = crate::mfg::external_loaded(),
            "Streamline: DLSS Frame Generation is on, but no generated frame was shown: the generator did not start; {REFUSED_ADVICE}"
        );
    }
    SHOWN.fetch_add(u64::from(state.num_frames_actually_presented), Relaxed);
    crate::overlay::perf::presented_more(u64::from(extra));
    let before = FG_STATUS.swap(state.status, Relaxed);
    if state.status != before {
        tracing::warn!(
            status = format_args!("{:#x}", state.status),
            "Streamline: DLSS Frame Generation status changed (0 ok, 1 output too small, 2 Reflex not seen, 4 HDR format, 8 constants invalid, 16 back buffer index not asked)"
        );
    }
}

/// Before the swap chain's buffers are made again: frame generation off
/// (asked on again at the next present).
pub(crate) fn resizing() {
    if !live() {
        return;
    }
    let Some(set_options) = FUNCTIONS.get().and_then(|f| f.dlssg_set_options) else { return };
    let mut state = STATE.lock().unwrap_or_else(|e| e.into_inner());
    if let Some(s) = state.as_mut().filter(|s| s.on) {
        let options = abi::DlssgOptions::new(abi::DLSSG_OFF);
        let viewport = abi::ViewportHandle::new(VIEWPORT_FG);
        // SAFETY: filled options.
        unsafe { set_options(&viewport, &options) };
        s.on = false;
        s.generated = 0;
        s.ui_run = 0;
        s.recompose = false;
        s.previous_sizes = None;
        FG_PER.store(1, Relaxed);
        QUIET.store(0, Relaxed);
    }
}

/// Frames shown for each of the title's, as DLSS-G last said (1: none
/// generated).
pub fn shown_per_frame() -> u32 {
    shown_per_frame_from(live(), &FG_PER)
}

/// For the layer's menu: what Streamline does, or why it does not.
pub(crate) fn status() -> Option<String> {
    if !backend_streamline() {
        return None;
    }
    if let Some(why) = WHY_NOT.get() {
        return Some(format!("Streamline: {why}."));
    }
    if !live() {
        return Some("Streamline: not in (see the log).".to_owned());
    }
    let state = STATE.lock().unwrap_or_else(|e| e.into_inner());
    let mut said = match state.as_ref() {
        Some(s) if s.on && refused(QUIET.load(Relaxed), crate::mfg::optiscaler().is_some()) => format!(
            "DLSS-G through Streamline: {}x asked, but no generated frame is shown (the generator did not start: {REFUSED_ADVICE}).",
            s.generated + 1
        ),
        Some(s) if s.on => format!("DLSS-G through Streamline: {}x (shown {}x).", s.generated + 1, FG_PER.load(Relaxed)),
        _ => "DLSS-G through Streamline: off (on at the next frame with the upscaler's inputs).".to_owned(),
    };
    drop(state);
    if let Some(note) = crate::mfg::status_note() {
        said.push(' ');
        said.push_str(&note);
    }
    Some(said)
}

/// A line for the frame-rate report.
#[allow(dead_code)]
pub(crate) fn line(frames: f64) {
    if !live() {
        return;
    }
    let presents = PRESENTS.swap(0, Relaxed);
    if presents == 0 {
        return;
    }
    tracing::debug!(
        "  Streamline frame generation: {presents} presents ({:.2} per title frame), {} tagged, {} without inputs, {} frames shown by DLSS-G, status {:#x}",
        presents as f64 / frames.max(1.0),
        TAGGED.swap(0, Relaxed),
        UNTAGGED.swap(0, Relaxed),
        SHOWN.swap(0, Relaxed),
        FG_STATUS.load(Relaxed),
    );
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_barred_picture_is_its_part_of_the_back_buffer() {
        // 2560x1440 shown on 3440x1440: 1905.1 wide, centred.
        let w = 2560.0 * (2560.0 / 1440.0) / (3440.0 / 1440.0);
        let v = D3D12_VIEWPORT { TopLeftX: (2560.0 - w) / 2.0, TopLeftY: 0.0, Width: w, Height: 1440.0, MinDepth: 0.0, MaxDepth: 1.0 };
        let e = picture_extent(&v);
        assert_eq!((e.top, e.height), (0, 1440));
        assert!(e.width == 1905 || e.width == 1906, "{e:?}");
        assert!(e.left.abs_diff(2560 - e.left - e.width) <= 1, "{e:?}");
        // 2560x1440 shown on 1920x1200: 1296 high, 72 rows of bar above and below.
        let v = D3D12_VIEWPORT { TopLeftX: 0.0, TopLeftY: 72.0, Width: 2560.0, Height: 1296.0, MinDepth: 0.0, MaxDepth: 1.0 };
        assert_eq!(picture_extent(&v), abi::Extent { top: 72, left: 0, width: 2560, height: 1296 });
        // No bars (a matching aspect, or LARP_STRETCH=1): the whole buffer, not an empty extent.
        assert_eq!(picture_in(None, [2560, 1440]), abi::Extent::sized([2560, 1440]));
        assert_eq!(picture_in(Some(v), [2560, 1440]), picture_extent(&v));
        // A viewport over all of it: the whole buffer too.
        let whole = D3D12_VIEWPORT { TopLeftX: 0.0, TopLeftY: 0.0, Width: 2560.0, Height: 1440.0, MinDepth: 0.0, MaxDepth: 1.0 };
        assert_eq!(picture_extent(&whole), abi::Extent::sized([2560, 1440]));
    }

    #[test]
    fn backend_variable_asks_streamline_only_by_its_names() {
        let asks = |v: &str| asks_streamline(Some(std::ffi::OsStr::new(v)));
        assert!(asks("streamline"));
        assert!(asks("sl"));
        assert!(asks("SL"));
        assert!(asks(" Streamline\r"));
        assert!(!asks_streamline(None), "unset");
        for v in ["ngx", "NGX", "", "streamlin", "1"] {
            assert!(!asks(v), "{v:?}");
        }
    }

    /// #4478: MFG Unlocker's own start failed on an RTX 3070; Streamline
    /// took the options and every present showed the title's frame alone.
    #[test]
    fn a_generator_that_never_shows_a_frame_is_said_once_and_not_with_optiscaler() {
        let mut quiet = 0;
        let mut said = 0;
        for _ in 0..QUIET_PRESENTS * 3 {
            let (next, say) = quiet_step(quiet, 1);
            quiet = next;
            said += u32::from(say);
        }
        assert_eq!(said, 1, "said once");
        assert!(refused(quiet, false));
        assert!(!refused(quiet, true), "OptiScaler's frames are not in DLSS-G's count");
        assert!(!refused(QUIET_PRESENTS - 1, false));
        // DLSS-G says 0 before its first present: counted like 1.
        assert_eq!(quiet_step(5, 0), (6, false));
        // A generated frame shown starts the count anew, and it is said again later.
        assert_eq!(quiet_step(quiet, 3), (0, false));
        assert_eq!(quiet_step(QUIET_PRESENTS - 1, 1), (QUIET_PRESENTS, true));
        assert_eq!(quiet_step(u32::MAX, 1), (u32::MAX, false));
    }

    #[test]
    fn plugin_search_paths_includes_distinct_dlss_folder_second() {
        let sl = Path::new(r"C:\Larp\bin\streamline");
        let dlss = Path::new(r"C:\Larp\bin\dlss");
        let paths = plugin_search_paths(sl, Some(dlss));
        assert_eq!(paths.len(), 2);
        assert!(same_path(&paths[0], sl));
        assert!(same_path(&paths[1], dlss));
    }

    #[test]
    fn plugin_search_paths_deduplicates_same_folder_and_omits_none() {
        let sl = Path::new(r"C:\Larp\bin\streamline");
        let sl_variant = Path::new(r"c:/larp/bin/streamline/");
        assert_eq!(plugin_search_paths(sl, Some(sl_variant)).len(), 1);
        assert_eq!(plugin_search_paths(sl, None).len(), 1);
    }

    #[test]
    fn picture_extent_matches_aspect_viewport_and_whole_buffer() {
        // 2560x1440 shown on 3440x1440 (21:9): 1905 wide inside 2560, 327.5 bars.
        let v = D3D12_VIEWPORT { TopLeftX: 327.5, TopLeftY: 0.0, Width: 1905.0, Height: 1440.0, MinDepth: 0.0, MaxDepth: 1.0 };
        assert_eq!(picture_extent(&v), abi::Extent { top: 0, left: 327, width: 1905, height: 1440 });
        // 2560x1440 shown on 1920x1200 (16:10): 1296 high, 72 rows of bar above and below.
        let v = D3D12_VIEWPORT { TopLeftX: 0.0, TopLeftY: 72.0, Width: 2560.0, Height: 1296.0, MinDepth: 0.0, MaxDepth: 1.0 };
        assert_eq!(picture_extent(&v), abi::Extent { top: 72, left: 0, width: 2560, height: 1296 });
        // No bars (a matching aspect, or LARP_STRETCH=1): the whole buffer, not an empty extent.
        assert_eq!(picture_in(None, [2560, 1440]), abi::Extent::sized([2560, 1440]));
        assert_eq!(picture_in(Some(v), [2560, 1440]), picture_extent(&v));
        // A viewport over all of it: the whole buffer too.
        let whole = D3D12_VIEWPORT { TopLeftX: 0.0, TopLeftY: 0.0, Width: 2560.0, Height: 1440.0, MinDepth: 0.0, MaxDepth: 1.0 };
        assert_eq!(picture_extent(&whole), abi::Extent::sized([2560, 1440]));
    }

    #[test]
    fn extra_generated_counts_only_frames_beyond_title_present() {
        assert_eq!(extra_generated(0), 0);
        assert_eq!(extra_generated(1), 0);
        assert_eq!(extra_generated(2), 1);
        assert_eq!(extra_generated(3), 2);
        assert_eq!(extra_generated(4), 3);
        assert_eq!(shown_per_frame(), 1);
    }

    #[test]
    fn shown_per_frame_resets_after_failed_after_present_query() {
        let fg_per = AtomicU32::new(1);
        assert_eq!(shown_per_frame_from(true, &fg_per), 1);

        assert_eq!(apply_after_present_state(&fg_per, Some(3)), 2);
        assert_eq!(fg_per.load(Relaxed), 3);
        assert_eq!(shown_per_frame_from(true, &fg_per), 3);
        assert_eq!(shown_per_frame_from(false, &fg_per), 1);

        assert_eq!(apply_after_present_state(&fg_per, None), 0);
        assert_eq!(fg_per.load(Relaxed), 1);
        assert_eq!(shown_per_frame_from(true, &fg_per), 1);
    }

    #[test]
    fn kept_limit_scales_with_swapchain_buffers_and_saturates() {
        assert_eq!(kept_limit(0), 2);
        assert_eq!(kept_limit(2), 4);
        assert_eq!(kept_limit(4), 6);
        assert_eq!(kept_limit(u32::MAX), (u32::MAX as usize).saturating_add(2));
    }

    #[test]
    fn suppresses_only_wine_rsync_dynamic_mfg_noise() {
        assert!(is_wine_rsync_mfg_noise(
            "[20-14-47][streamline][error][tid:612][3s:687ms:391us]rsync.cpp:660[setDynamicMFGParams] RSYNC: setDynamicMFGParams failed with status 1"
        ));
        assert!(!is_wine_rsync_mfg_noise(
            "generic.cpp:1408[setReflexSyncFG] NvAPI_D3D_SetReflexSync(...) failed error -3"
        ));
        assert!(!is_wine_rsync_mfg_noise(
            "sl.dlss_g: DLSS Frame Generation present failed"
        ));
    }
}
