//! Xbox PIX event/marker decoder and host PIX capture integration.
//!
//! When PIX capture libraries are attached on the host (`LARP_PIX=1`, or
//! launched under PIX with `WinPixGpuCapturer.dll` /
//! `WinPixTimingCapturer.dll` loaded), or when `LARP_PIX_MARKERS` opts in,
//! D3D12.X `SetMarker` / `BeginEvent` / `EndEvent` / `InsertGpuMarker`
//! payloads on `ID3D12GraphicsCommandList`, `ID3D12XboxDmaCommandList`, and
//! `ID3D12CommandQueue` are decoded from the PIX3 binary wire format into
//! UTF-16LE strings and forwarded to host D3D12 (and/or logged under
//! `tracing`). When disabled, [`enabled`] is a single atomic load in release
//! builds (`tracing::enabled!` for `TRACE` is checked only with the
//! `diagnostics` feature).

mod events;
mod format;
mod wire;

use std::cell::RefCell;
use std::ffi::OsStr;
use std::os::windows::ffi::OsStrExt;
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, AtomicU8, Ordering};
use std::sync::{Once, OnceLock};

use windows_sys::Win32::System::LibraryLoader::LoadLibraryW;

#[cfg(test)]
pub(crate) use events::MAX_QUEUE_EVENT_DEPTH;
pub(crate) use events::{BeginOutcome, QueueEventStack};
#[cfg(test)]
pub(crate) use wire::MarkerColor;
pub(crate) use wire::{
    DecodedMarker, EventKind, METADATA_UNICODE, decode_gpu_marker, decode_marker, wire_bytes,
};

/// Hard cap on tracked per-command-list open PIX `BeginEvent` scopes so
/// unbalanced title markers cannot grow `List::open_events` or `HostList::pix_depth`
/// without bound.
pub(crate) const MAX_LIST_EVENT_DEPTH: usize = 1024;

/// Whether the GPU capture library is in this process. The host then takes
/// only compiled pipelines that were made with it there, and without it
/// only those made without (`crate::pipeline`, the blobs' folder).
static CAPTURING: AtomicBool = AtomicBool::new(false);

/// Whether any PIX capture runtime (`WinPixGpuCapturer` or `WinPixTimingCapturer`)
/// is attached in this process.
static ATTACHED: AtomicBool = AtomicBool::new(false);

/// Fast-path state flags: uninitialized (`0x80`), or bitmask of `FLAG_*`.
const FLAG_FORWARD: u8 = 1 << 0;
const FLAG_LOG: u8 = 1 << 1;
const FLAG_DISABLED: u8 = 1 << 2;
const FLAG_UNINIT: u8 = 1 << 7;
static FLAGS: AtomicU8 = AtomicU8::new(FLAG_UNINIT);
static ENV_MODE: OnceLock<EnvMode> = OnceLock::new();
static LOGGED_STATE: Once = Once::new();

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum EnvMode {
    Default,
    Disabled,
    Forward,
    LogOnly,
    ForwardAndLog,
}

const PIX_MARKER_WORDS: &[&str] = &[
    "0", "off", "false", "no", "1", "on", "true", "yes", "log", "all",
];

/// `LARP_PIX_MARKERS` (`0`/`off`/`false`/`no`, `1`/`on`/`true`/`yes`, `log` or
/// `all`), as [`larp_core::switch::word`] reads it.
fn parse_env(value: Option<&OsStr>) -> EnvMode {
    match larp_core::switch::word_in("LARP_PIX_MARKERS", value, PIX_MARKER_WORDS) {
        Some("0" | "off" | "false" | "no") => EnvMode::Disabled,
        Some("1" | "on" | "true" | "yes") => EnvMode::Forward,
        Some("log") => EnvMode::LogOnly,
        Some("all") => EnvMode::ForwardAndLog,
        _ => EnvMode::Default,
    }
}

fn env_mode() -> EnvMode {
    *ENV_MODE.get_or_init(|| {
        let mode = parse_env(std::env::var_os("LARP_PIX_MARKERS").as_deref());
        LOGGED_STATE.call_once(|| match mode {
            EnvMode::Default => {}
            EnvMode::Disabled => {
                tracing::info!("pix markers: disabled (LARP_PIX_MARKERS=0)");
            }
            EnvMode::Forward => {
                tracing::info!("pix markers: forwarding enabled (LARP_PIX_MARKERS=1)");
            }
            EnvMode::LogOnly => {
                tracing::info!("pix markers: tracing log enabled (LARP_PIX_MARKERS=log)");
            }
            EnvMode::ForwardAndLog => {
                tracing::info!(
                    "pix markers: forwarding and tracing log enabled (LARP_PIX_MARKERS=all)"
                );
            }
        });
        mode
    })
}

fn compute_flags(mode: EnvMode, attached: bool) -> u8 {
    match mode {
        EnvMode::Disabled => FLAG_DISABLED,
        EnvMode::Default => {
            if attached {
                FLAG_FORWARD
            } else {
                0
            }
        }
        EnvMode::Forward => FLAG_FORWARD,
        EnvMode::LogOnly => FLAG_LOG,
        EnvMode::ForwardAndLog => FLAG_FORWARD | FLAG_LOG,
    }
}

fn refresh_flags() -> u8 {
    let attached = CAPTURING.load(Ordering::Relaxed) || ATTACHED.load(Ordering::Relaxed);
    let flags = compute_flags(env_mode(), attached);
    FLAGS.store(flags, Ordering::Relaxed);
    flags
}

#[inline]
fn flags() -> u8 {
    let f = FLAGS.load(Ordering::Relaxed);
    if f & FLAG_UNINIT != 0 {
        refresh_flags()
    } else {
        f
    }
}

/// Whether PIX's GPU capture library was loaded ([`load`]).
pub(crate) fn capturing() -> bool {
    CAPTURING.load(Ordering::Relaxed)
}

/// Records that a PIX capture library is attached in the current process
/// (e.g. launched under PIX directly).
pub(crate) fn mark_attached() {
    ATTACHED.store(true, Ordering::Relaxed);
    refresh_flags();
}

/// Fast-path gate for command list / queue PIX marker interception.
///
/// Active when PIX capture is attached on host, `LARP_PIX_MARKERS` is enabled
/// (`1` / `log` / `all`), or `diagnostics` trace logging is active. When off,
/// this is a single relaxed atomic load in release builds (`tracing::enabled!`
/// for `TRACE` runs only when compiled with the `diagnostics` feature).
#[inline]
pub(crate) fn enabled() -> bool {
    let f = flags();
    if f & FLAG_DISABLED != 0 {
        return false;
    }
    (f & (FLAG_FORWARD | FLAG_LOG)) != 0
        || (cfg!(feature = "diagnostics") && tracing::enabled!(tracing::Level::TRACE))
}

/// Whether decoded markers should be forwarded to host D3D12 APIs.
#[inline]
pub(crate) fn forward_enabled() -> bool {
    let f = flags();
    (f & FLAG_DISABLED) == 0 && (f & FLAG_FORWARD) != 0
}

/// Logs a decoded marker when `LARP_PIX_MARKERS=log` / `all` or `diagnostics` trace logging is on.
#[inline]
pub(crate) fn log_marker(source: &str, marker: &DecodedMarker) {
    let f = flags();
    if f & FLAG_LOG != 0 {
        match marker.kind {
            EventKind::BeginEvent => {
                tracing::info!(target: "larp_gpu::pix", source, name = %marker.name, "pix: begin event");
            }
            EventKind::SetMarker => {
                tracing::info!(target: "larp_gpu::pix", source, name = %marker.name, "pix: set marker");
            }
            EventKind::EndEvent => {
                tracing::info!(target: "larp_gpu::pix", source, "pix: end event");
            }
        }
    } else if cfg!(feature = "diagnostics") {
        match marker.kind {
            EventKind::BeginEvent => {
                tracing::trace!(target: "larp_gpu::pix", source, name = %marker.name, "pix: begin event");
            }
            EventKind::SetMarker => {
                tracing::trace!(target: "larp_gpu::pix", source, name = %marker.name, "pix: set marker");
            }
            EventKind::EndEvent => {
                tracing::trace!(target: "larp_gpu::pix", source, "pix: end event");
            }
        }
    }
}

/// Logs an `InsertTimingMarker` opcode when marker logging is enabled.
#[inline]
pub(crate) fn log_timing_marker(source: &str, opcode: u8) {
    let f = flags();
    if f & FLAG_LOG != 0 {
        tracing::info!(target: "larp_gpu::pix", source, opcode, "pix: timing marker");
    } else if cfg!(feature = "diagnostics") {
        tracing::trace!(target: "larp_gpu::pix", source, opcode, "pix: timing marker");
    }
}

/// Encodes `text` as a bounded, NUL-terminated UTF-16LE slice in thread-local scratch
/// storage and passes it to `f` (zero allocations in steady state).
pub(crate) fn with_utf16_nul<R>(text: &str, f: impl FnOnce(&[u16]) -> R) -> R {
    thread_local! {
        static SCRATCH: RefCell<Vec<u16>> = const { RefCell::new(Vec::new()) };
    }
    SCRATCH.with(|cell| {
        let mut buf = cell.borrow_mut();
        buf.clear();
        buf.extend(
            text.encode_utf16()
                .filter(|&unit| unit != 0)
                .take(wire::MAX_OUTPUT_CHARS),
        );
        buf.push(0);
        f(&buf)
    })
}

/// Decodes a `SetMarker` or `BeginEvent` wire payload if PIX markers are [`enabled`].
///
/// # Safety
/// Caller must uphold the safety contract of [`wire_bytes`].
pub(crate) unsafe fn decode_marker_ptr(
    default_kind: EventKind,
    metadata: u32,
    data: *const std::ffi::c_void,
    size: u32,
) -> Option<DecodedMarker> {
    if !enabled() {
        return None;
    }
    // SAFETY: caller upholds `wire_bytes`.
    let bytes = unsafe { wire_bytes(data, size) };
    decode_marker(default_kind, metadata, bytes)
}

/// Decodes an Xbox `InsertGpuMarker(opcode, pData, Size)` payload if PIX markers are [`enabled`].
///
/// # Safety
/// Caller must uphold the safety contract of [`wire_bytes`].
pub(crate) unsafe fn decode_gpu_marker_ptr(
    opcode: u8,
    data: *const std::ffi::c_void,
    size: u32,
) -> Option<DecodedMarker> {
    if !enabled() {
        return None;
    }
    // SAFETY: caller upholds `wire_bytes`.
    let bytes = unsafe { wire_bytes(data, size) };
    decode_gpu_marker(opcode, bytes)
}

/// The newest version folder of PIX's installation.
fn installed() -> Option<PathBuf> {
    let root = PathBuf::from(std::env::var_os("ProgramFiles")?).join("Microsoft PIX");
    std::fs::read_dir(root)
        .ok()?
        .filter_map(|e| e.ok())
        .map(|e| e.path())
        .filter(|p| p.join("WinPixGpuCapturer.dll").is_file())
        .max()
}

/// Loads the capture libraries if the switch is on; says which, or why not.
pub(crate) fn load() {
    if !larp_core::switch::on("LARP_PIX") {
        return;
    }
    let Some(folder) = installed() else {
        tracing::warn!(
            "PIX (LARP_PIX): no WinPixGpuCapturer.dll under %ProgramFiles%\\Microsoft PIX; not loaded"
        );
        return;
    };
    for name in ["WinPixGpuCapturer.dll", "WinPixTimingCapturer.dll"] {
        let path = folder.join(name);
        let wide: Vec<u16> = path.as_os_str().encode_wide().chain(Some(0)).collect();
        // SAFETY: a null-terminated path.
        let module = unsafe { LoadLibraryW(wide.as_ptr()) };
        if module.is_null() {
            let error = std::io::Error::last_os_error();
            tracing::warn!(path = %path.display(), %error, "PIX (LARP_PIX): a capture library did not load");
        } else {
            if name == "WinPixGpuCapturer.dll" {
                CAPTURING.store(true, Ordering::Relaxed);
            }
            mark_attached();
            tracing::debug!(path = %path.display(), "PIX (LARP_PIX): capture library loaded; PIX can attach to the process");
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn env_switch_parsing_uses_larp_core_switch_words_and_ignores_unknown() {
        assert_eq!(parse_env(None), EnvMode::Default);
        for empty in ["", " ", "\t\r\n"] {
            assert_eq!(parse_env(Some(OsStr::new(empty))), EnvMode::Default);
        }
        for off in ["0", " 0 ", "0\r", "off", "OFF", "false", "No"] {
            assert_eq!(parse_env(Some(OsStr::new(off))), EnvMode::Disabled);
        }
        for on in ["1", " 1 ", "on", "ON", "true", "YES"] {
            assert_eq!(parse_env(Some(OsStr::new(on))), EnvMode::Forward);
        }
        for log in ["log", " LOG ", "Log\r"] {
            assert_eq!(parse_env(Some(OsStr::new(log))), EnvMode::LogOnly);
        }
        for all in ["all", " ALL ", "All\r"] {
            assert_eq!(parse_env(Some(OsStr::new(all))), EnvMode::ForwardAndLog);
        }
        // Unknown values warn via `larp_core::switch::word_in` and fall back to Default.
        for unknown in ["garbage", "2", "1,log", "both", "trace"] {
            assert_eq!(parse_env(Some(OsStr::new(unknown))), EnvMode::Default);
        }
    }

    #[test]
    fn compute_flags_respects_log_only_even_when_pix_attached() {
        assert_eq!(compute_flags(EnvMode::LogOnly, true), FLAG_LOG);
        assert_eq!(compute_flags(EnvMode::LogOnly, false), FLAG_LOG);
        assert_eq!(compute_flags(EnvMode::Default, true), FLAG_FORWARD);
        assert_eq!(compute_flags(EnvMode::Default, false), 0);
        assert_eq!(compute_flags(EnvMode::Disabled, true), FLAG_DISABLED);
        assert_eq!(compute_flags(EnvMode::Forward, false), FLAG_FORWARD);
        assert_eq!(
            compute_flags(EnvMode::ForwardAndLog, false),
            FLAG_FORWARD | FLAG_LOG
        );
    }
}
