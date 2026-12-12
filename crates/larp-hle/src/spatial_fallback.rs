//! Diagnostic and fallback detour for the title's spatial audio endpoint
//! initializer (`larp_game::hooks::SpatialAudioInit`, `0x1E7_F580` on 1.0.2.1).
//!
//! On setups where the default playback device is a virtual audio router (such
//! as SteelSeries GG Sonar, #2451) or rejects `ISpatialAudioClient` (#3044),
//! the title's initializer returns 0, leaving `manager+0x52C == 0` and running
//! completely silent.
//!
//! A successful default initialization clears any previous warning streak and
//! logs the first success; repeated successes are coalesced into a count
//! summary at most every 30 seconds, without probing the endpoint. There is
//! no per-frame work and no change to the title's COM or stream behavior.
//!
//! Failure path (`ret == 0`):
//! 1. Probes the failed `IMMDevice` and reports changes or periodic counts,
//!    naming the failing read-only COM step and `HRESULT` when
//!    `Activate(ISpatialAudioClient)`, `GetSupportedAudioObjectFormatEnumerator`,
//!    `GetCount`, `GetFormat(0)`, or `IsAudioObjectFormatSupported` fails, or
//!    explicitly notes that failure occurred later during stream activation
//!    (`hresult = unavailable`) when all read-only probes succeed.
//! 2. If the device passed `Activate(ISpatialAudioClient)` and reported
//!    `GetCount() > 0`, retries once on the same device with `*force_stereo = 1`
//!    (restoring the previous byte on failure).
//! 3. Otherwise enumerates active render endpoints, ranks working spatial
//!    physical endpoints (headphones/headsets, speakers, other physical outputs,
//!    then virtual/unknown) ahead of broken/virtual ones, and retries the
//!    title's initializer on each viable candidate until one succeeds.

use std::cmp::Reverse;
use std::ffi::c_void;
use std::sync::OnceLock;
use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
use std::time::Instant;

/// Signature of the title's spatial audio initializer (`0x1E7_F580` on 1.0.2.1).
///
/// Register layout verified from disassembly:
/// - `rcx`: `this`
/// - `rdx`: `IMMDevice*`
/// - `r8d`: `headphones` flag (`0` or `1`)
/// - `r9d`: `device_changed` flag (`0` or `1`)
/// - `[rsp+0x28]`: `config` pointer
/// - `eax`: `1` on success, `0` on failure
pub type SpatialInitFn =
    unsafe extern "system" fn(*mut c_void, *mut c_void, u32, u32, *const c_void) -> u32;

static ORIGINAL: AtomicUsize = AtomicUsize::new(0);
static FORCE_STEREO_ADDR: AtomicUsize = AtomicUsize::new(0);

const SPATIAL_INIT_SUCCESS_SUMMARY_INTERVAL_MS: usize = 30_000;

#[derive(Debug, PartialEq, Eq)]
enum SpatialInitSuccessLogAction {
    First,
    Suppressed,
    Summary { suppressed: usize },
}

/// Coalesces repeated successful callbacks into one summary per interval.
/// The first success remains visible immediately; subsequent callbacks only
/// update counters without formatting or emitting a log event.
struct SpatialInitSuccessLogLimiter {
    seen: AtomicBool,
    suppressed: AtomicUsize,
    last_summary_ms: AtomicUsize,
}

impl SpatialInitSuccessLogLimiter {
    const fn new() -> Self {
        Self {
            seen: AtomicBool::new(false),
            suppressed: AtomicUsize::new(0),
            last_summary_ms: AtomicUsize::new(0),
        }
    }

    fn record(&self, elapsed_ms: usize) -> SpatialInitSuccessLogAction {
        if !self.seen.swap(true, Ordering::AcqRel) {
            return SpatialInitSuccessLogAction::First;
        }

        let mut suppressed = self.suppressed.load(Ordering::Relaxed);
        while suppressed != usize::MAX {
            match self.suppressed.compare_exchange_weak(
                suppressed,
                suppressed + 1,
                Ordering::Relaxed,
                Ordering::Relaxed,
            ) {
                Ok(_) => break,
                Err(actual) => suppressed = actual,
            }
        }

        let mut last_summary_ms = self.last_summary_ms.load(Ordering::Relaxed);
        loop {
            if elapsed_ms.saturating_sub(last_summary_ms) < SPATIAL_INIT_SUCCESS_SUMMARY_INTERVAL_MS
            {
                return SpatialInitSuccessLogAction::Suppressed;
            }

            match self.last_summary_ms.compare_exchange_weak(
                last_summary_ms,
                elapsed_ms,
                Ordering::AcqRel,
                Ordering::Relaxed,
            ) {
                Ok(_) => {
                    let suppressed = self.suppressed.swap(0, Ordering::AcqRel);
                    return SpatialInitSuccessLogAction::Summary { suppressed };
                }
                Err(actual) => last_summary_ms = actual,
            }
        }
    }
}

static SPATIAL_INIT_SUCCESS_LOG_LIMITER: SpatialInitSuccessLogLimiter =
    SpatialInitSuccessLogLimiter::new();
static SPATIAL_INIT_SUCCESS_LOG_EPOCH: OnceLock<Instant> = OnceLock::new();

fn log_spatial_init_success(
    ret: u32,
    headphones: u32,
    device_changed: u32,
    force_stereo: Option<u8>,
) {
    let elapsed_ms = SPATIAL_INIT_SUCCESS_LOG_EPOCH
        .get_or_init(Instant::now)
        .elapsed()
        .as_millis()
        .min(usize::MAX as u128) as usize;

    match SPATIAL_INIT_SUCCESS_LOG_LIMITER.record(elapsed_ms) {
        SpatialInitSuccessLogAction::First => tracing::info!(
            ret = format_args!("{ret:#x}"),
            headphones,
            device_changed,
            force_stereo = ?force_stereo,
            "audio: spatial init succeeded on the title's endpoint (no fallback)"
        ),
        SpatialInitSuccessLogAction::Suppressed => {}
        SpatialInitSuccessLogAction::Summary { suppressed } => tracing::info!(
            successes_since_report = suppressed,
            interval_secs = SPATIAL_INIT_SUCCESS_SUMMARY_INTERVAL_MS / 1_000,
            "audio: spatial init continues succeeding on the title's endpoint (no fallback)"
        ),
    }
}

/// Installs the detour for [`larp_game::hooks::SpatialAudioInit`] before any
/// title thread runs.
///
/// # Safety
/// `base` is the mapped title image matching `spec`, and no title thread is
/// running yet.
pub unsafe fn install(
    base: usize,
    spec: &larp_game::hooks::SpatialAudioInit,
) -> Result<(), larp_loader::DetourError> {
    FORCE_STEREO_ADDR.store(base + spec.force_stereo_rva, Ordering::Release);
    // SAFETY: caller guarantees `base` matches `spec` and no title code runs yet.
    unsafe {
        larp_loader::detour(
            base + spec.init.rva,
            spec.init.entry,
            spec.init.rip_relative,
            hook_spatial_init as *const () as usize,
            &ORIGINAL,
        )
    }
}

/// Summary of an active render endpoint used by the pure candidate selector.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct CandidateInfo {
    /// Enumeration index in the `IMMDeviceCollection`.
    pub index: usize,
    /// Endpoint ID (`IMMDevice::GetId`), if readable.
    pub id: Option<String>,
    /// Friendly name (`PKEY_Device_FriendlyName`), if readable.
    pub friendly_name: Option<String>,
    /// `EndpointFormFactor` (`PKEY_AudioEndpoint_FormFactor`), if readable.
    pub form_factor: Option<u32>,
    /// Whether `Activate(ISpatialAudioClient)` and format enumeration succeeded.
    pub spatial_ok: bool,
    /// Number of formats returned by `IAudioFormatEnumerator::GetCount`.
    pub format_count: u32,
}

/// Priority tier for Windows `EndpointFormFactor` values.
///
/// Lower values are preferred:
/// - `0`: `Headphones` (3), `Headset` (5)
/// - `1`: `Speakers` (1)
/// - `2`: Other known physical outputs (`LineLevel` 2, `Handset` 6,
///   `UnknownDigitalPassthrough` 7, `SPDIF` 8, `DigitalAudioDisplayDevice` 9)
/// - `3`: `RemoteNetworkDevice` (0), `UnknownFormFactor` (10), unreadable, or
///   virtual endpoints
pub fn form_factor_rank(form_factor: Option<u32>) -> u8 {
    match form_factor {
        Some(3 | 5) => 0,
        Some(1) => 1,
        Some(2 | 6 | 7 | 8 | 9) => 2,
        _ => 3,
    }
}

/// Maps `EndpointFormFactor` to the title's `headphones` argument (`r8d`),
/// preserving `original_headphones` when the form factor is unknown/unreadable.
pub fn headphones_flag_for_form_factor(form_factor: Option<u32>, original_headphones: u32) -> u32 {
    match form_factor {
        Some(3 | 5) => 1,
        Some(1 | 2 | 7 | 8 | 9) => 0,
        _ => original_headphones,
    }
}

/// Filters and orders active render endpoint candidates for spatial fallback.
///
/// Skips:
/// - the already-failed default endpoint ID (if known)
/// - any endpoint that failed `ISpatialAudioClient` activation or reported 0
///   supported audio object formats
///
/// Orders viable endpoints by:
/// 1. Physical form factor tier (`Headphones`/`Headset` -> `Speakers` ->
///    other physical outputs -> `UnknownFormFactor`/virtual)
/// 2. Higher supported spatial format count first
/// 3. Original enumeration index as a deterministic tie-breaker
pub fn rank_fallback_candidates(
    candidates: &[CandidateInfo],
    failed_id: Option<&str>,
) -> Vec<usize> {
    let mut viable: Vec<&CandidateInfo> = candidates
        .iter()
        .filter(|c| c.spatial_ok && c.format_count > 0)
        .filter(|c| match (failed_id, c.id.as_deref()) {
            (Some(bad), Some(id)) => !id.eq_ignore_ascii_case(bad),
            _ => true,
        })
        .collect();
    viable.sort_by_key(|c| (form_factor_rank(c.form_factor), Reverse(c.format_count), c.index));
    viable.into_iter().map(|c| c.index).collect()
}

/// Temporarily sets `*force_stereo_ptr = 1` when it is currently `0`, runs
/// `call`, and restores the previous byte if `call` fails (`ret & 0xFF == 0`).
///
/// Returns `0` without calling `call` if `force_stereo_ptr` is null or already
/// non-zero.
///
/// # Safety
/// If non-null, `force_stereo_ptr` must point to a valid, writable `u8`.
pub unsafe fn retry_with_force_stereo<F>(force_stereo_ptr: *mut u8, call: F) -> u32
where
    F: FnOnce() -> u32,
{
    if force_stereo_ptr.is_null() {
        return 0;
    }
    // SAFETY: caller guarantees `force_stereo_ptr` is valid and writable.
    let prev = unsafe { force_stereo_ptr.read_volatile() };
    if prev != 0 {
        return 0;
    }
    // SAFETY: as above.
    unsafe { force_stereo_ptr.write_volatile(1) };
    let ret = call();
    if ret & 0xFF == 0 {
        // SAFETY: as above.
        unsafe { force_stereo_ptr.write_volatile(prev) };
    }
    ret
}

/// The title returns success in the low byte of EAX; preserve that ABI check.
fn spatial_init_succeeded(ret: u32) -> bool {
    ret & 0xFF != 0
}

unsafe extern "system" fn hook_spatial_init(
    this: *mut c_void,
    device: *mut c_void,
    headphones: u32,
    device_changed: u32,
    config: *const c_void,
) -> u32 {
    let orig_addr = ORIGINAL.load(Ordering::Acquire);
    if orig_addr == 0 {
        return 0;
    }
    // SAFETY: `ORIGINAL` holds the trampoline created by `larp_loader::detour`
    // for `SpatialInitFn`.
    let orig: SpatialInitFn = unsafe { std::mem::transmute(orig_addr) };

    // Fast path (99% of users): run the title's initializer untouched.
    // SAFETY: forwarding the title's exact arguments to the original function.
    let ret = unsafe { orig(this, device, headphones, device_changed, config) };
    #[cfg(windows)]
    let ret = win_probe::DEFAULT_WARNINGS.finish_init(ret);
    if spatial_init_succeeded(ret) {
        let force_stereo_ptr = FORCE_STEREO_ADDR.load(Ordering::Acquire) as *const u8;
        // SAFETY: the title's own flag byte in its mapped image, or null.
        let force_stereo = (!force_stereo_ptr.is_null()).then(|| unsafe { force_stereo_ptr.read_volatile() });
        log_spatial_init_success(ret, headphones, device_changed, force_stereo);
        return ret;
    }

    // Failure path: guard against any panic unwinding across the FFI boundary.
    #[cfg(windows)]
    {
        match std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
            // SAFETY: inside the title's audio init call with valid arguments.
            unsafe { recover_spatial_init(orig, this, device, headphones, device_changed, config) }
        })) {
            Ok(recovered) => win_probe::DEFAULT_WARNINGS.finish_init(recovered),
            Err(_) => {
                tracing::warn!("audio: panic during spatial audio fallback recovery");
                0
            }
        }
    }
    #[cfg(not(windows))]
    {
        0
    }
}

/// Outcome of the read-only `ISpatialAudioClient` diagnostic probe.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum SpatialStep {
    ActivateFailed(u32),
    EnumeratorFailed(u32),
    GetCountFailed(u32),
    EmptyFormats,
    GetFormatFailed(u32),
    FormatUnsupported(u32),
    PostFormatStage { format_count: u32 },
}

impl SpatialStep {
    /// Returns `(failing_step, optional_hresult, spatial_format_count)`.
    /// `None` for `optional_hresult` means all read-only COM probes succeeded and
    /// failure occurred in a later unprobed stage (e.g. `ActivateSpatialAudioStream`).
    fn summary(&self) -> (&'static str, Option<u32>, u32) {
        match *self {
            Self::ActivateFailed(hr) => ("Activate(ISpatialAudioClient)", Some(hr), 0),
            Self::EnumeratorFailed(hr) => ("GetSupportedAudioObjectFormatEnumerator", Some(hr), 0),
            Self::GetCountFailed(hr) => ("IAudioFormatEnumerator::GetCount", Some(hr), 0),
            Self::EmptyFormats => ("IAudioFormatEnumerator::GetCount(0)", None, 0),
            Self::GetFormatFailed(hr) => ("IAudioFormatEnumerator::GetFormat(0)", Some(hr), 0),
            Self::FormatUnsupported(hr) => ("ISpatialAudioClient::IsAudioObjectFormatSupported", Some(hr), 0),
            Self::PostFormatStage { format_count } => (
                "ActivateSpatialAudioStream or post-format setup (exact step/HRESULT unavailable)",
                None,
                format_count,
            ),
        }
    }

    fn ready(&self) -> bool {
        matches!(self, Self::PostFormatStage { format_count } if *format_count > 0)
    }

    fn format_count(&self) -> u32 {
        match *self {
            Self::PostFormatStage { format_count } => format_count,
            _ => 0,
        }
    }
}

#[cfg(windows)]
mod win_probe {
    use std::ffi::c_void;
    use std::mem::ManuallyDrop;
    use std::sync::{Mutex, OnceLock};
    use std::sync::atomic::Ordering;
    use std::time::{Duration, Instant};

    use windows::Win32::Foundation::PROPERTYKEY;
    use windows::Win32::Media::Audio::{
        DEVICE_STATE_ACTIVE, IAudioClient, IMMDevice, IMMDeviceEnumerator, ISpatialAudioClient,
        MMDeviceEnumerator, eRender,
    };
    use windows::Win32::System::Com::StructuredStorage::PropVariantClear;
    use windows::Win32::System::Com::{CLSCTX_ALL, CoCreateInstance, CoTaskMemFree, STGM_READ};
    use windows::Win32::System::Variant::{VT_LPWSTR, VT_UI4};
    use windows::core::{GUID, Interface};

    use super::{
        CandidateInfo, FORCE_STEREO_ADDR, SpatialInitFn, SpatialStep,
        headphones_flag_for_form_factor, rank_fallback_candidates, retry_with_force_stereo,
    };

    /// `PKEY_Device_FriendlyName`.
    const PKEY_DEVICE_FRIENDLY_NAME: PROPERTYKEY = PROPERTYKEY {
        fmtid: GUID::from_u128(0xa45c254e_df1c_4efd_8020_67d146a850e0),
        pid: 14,
    };

    /// `PKEY_AudioEndpoint_FormFactor`.
    const PKEY_AUDIO_ENDPOINT_FORM_FACTOR: PROPERTYKEY = PROPERTYKEY {
        fmtid: GUID::from_u128(0x1da5d803_d492_4edd_8c23_e0c0ffee7f0e),
        pid: 0,
    };

    #[derive(Debug, Clone, Copy, PartialEq, Eq)]
    struct MixFormatInfo {
        channels: u16,
        sample_rate: u32,
        bits_per_sample: u16,
        format_tag: u16,
    }

    #[derive(Clone, PartialEq, Eq)]
    struct DeviceProbe {
        id: Option<String>,
        friendly_name: Option<String>,
        form_factor: Option<u32>,
        mix_format: Option<MixFormatInfo>,
        spatial: SpatialStep,
    }

    struct LastWarning {
        probe: DeviceProbe,
        emitted_at: Instant,
        pending: u32,
    }

    #[derive(Default)]
    pub(super) struct FailureWarnings(OnceLock<Mutex<Option<LastWarning>>>);

    pub(super) static DEFAULT_WARNINGS: FailureWarnings = FailureWarnings(OnceLock::new());

    impl FailureWarnings {
        fn count(&self, probe: &DeviceProbe, now: Instant) -> Option<u32> {
            let state = self.0.get_or_init(Mutex::default);
            let mut state = state.lock().unwrap_or_else(|err| err.into_inner());
            if let Some(last) = state.as_mut()
                && last.probe == *probe
            {
                last.pending = last.pending.saturating_add(1);
                if now.saturating_duration_since(last.emitted_at) < Duration::from_secs(30) {
                    return None;
                }
                last.emitted_at = now;
                return Some(std::mem::take(&mut last.pending));
            }
            *state = Some(LastWarning {
                probe: probe.clone(),
                emitted_at: now,
                pending: 0,
            });
            Some(1)
        }

        pub(super) fn finish_init(&self, result: u32) -> u32 {
            if result & 0xFF != 0
                && let Some(state) = self.0.get()
            {
                state.lock().unwrap_or_else(|err| err.into_inner()).take();
            }
            result
        }
    }

    fn warn_default_failure(probe: &DeviceProbe) {
        let Some(attempts) = DEFAULT_WARNINGS.count(probe, Instant::now()) else {
            return;
        };
        let (failing_step, hr, fmt_count) = probe.spatial.summary();
        let mix_desc = match probe.mix_format {
            Some(m) => format!(
                "{}ch {}Hz {}bit tag=0x{:04x}",
                m.channels, m.sample_rate, m.bits_per_sample, m.format_tag
            ),
            None => "unavailable".to_string(),
        };
        let hr_desc = match hr {
            Some(code) => format!("0x{code:08x}"),
            None => "unavailable".to_string(),
        };
        tracing::warn!(
            endpoint = probe.friendly_name.as_deref().unwrap_or("<unknown>"),
            endpoint_id = probe.id.as_deref().unwrap_or("<unknown>"),
            form_factor = ?probe.form_factor,
            mix_format = %mix_desc,
            failing_step,
            hresult = %hr_desc,
            spatial_formats = fmt_count,
            attempts_since_report = attempts,
            "audio: spatial init failed on default endpoint"
        );
    }

    /// Probes an `IMMDevice` for diagnostics and spatial capability.
    ///
    /// # Safety
    /// `device` must be a valid COM `IMMDevice` interface pointer.
    unsafe fn probe_device(device: &IMMDevice) -> DeviceProbe {
        // SAFETY: valid COM interface; `GetId` allocates with CoTaskMemAlloc.
        let id = unsafe {
            device.GetId().ok().map(|pwstr| {
                let s = pwstr.to_string().unwrap_or_default();
                CoTaskMemFree(Some(pwstr.0 as *const c_void));
                s
            })
        };

        let mut friendly_name = None;
        let mut form_factor = None;
        // SAFETY: read-only property store; PROPVARIANTs cleared after reading.
        if let Ok(store) = unsafe { device.OpenPropertyStore(STGM_READ) } {
            if let Ok(mut val) = unsafe { store.GetValue(&PKEY_DEVICE_FRIENDLY_NAME) } {
                // SAFETY: `val` is an initialized PROPVARIANT returned by `GetValue`.
                unsafe {
                    let inner = &val.Anonymous.Anonymous;
                    if inner.vt == VT_LPWSTR && !inner.Anonymous.pwszVal.is_null() {
                        friendly_name = inner.Anonymous.pwszVal.to_string().ok();
                    }
                    let _ = PropVariantClear(&mut val);
                }
            }
            if let Ok(mut val) = unsafe { store.GetValue(&PKEY_AUDIO_ENDPOINT_FORM_FACTOR) } {
                // SAFETY: `val` is an initialized PROPVARIANT returned by `GetValue`.
                unsafe {
                    let inner = &val.Anonymous.Anonymous;
                    if inner.vt == VT_UI4 {
                        form_factor = Some(inner.Anonymous.ulVal);
                    }
                    let _ = PropVariantClear(&mut val);
                }
            }
        }

        // SAFETY: `GetMixFormat` allocates with CoTaskMemAlloc; freed immediately.
        let mix_format = unsafe {
            device
                .Activate::<IAudioClient>(CLSCTX_ALL, None)
                .ok()
                .and_then(|client| client.GetMixFormat().ok())
                .and_then(|fmt| {
                    if fmt.is_null() {
                        return None;
                    }
                    let info = MixFormatInfo {
                        channels: (*fmt).nChannels,
                        sample_rate: (*fmt).nSamplesPerSec,
                        bits_per_sample: (*fmt).wBitsPerSample,
                        format_tag: (*fmt).wFormatTag,
                    };
                    CoTaskMemFree(Some(fmt as *const c_void));
                    Some(info)
                })
        };

        // SAFETY: probing ISpatialAudioClient on the endpoint.
        let spatial = unsafe {
            match device.Activate::<ISpatialAudioClient>(CLSCTX_ALL, None) {
                Err(e) => SpatialStep::ActivateFailed(e.code().0 as u32),
                Ok(client) => match client.GetSupportedAudioObjectFormatEnumerator() {
                    Err(e) => SpatialStep::EnumeratorFailed(e.code().0 as u32),
                    Ok(enumerator) => match enumerator.GetCount() {
                        Err(e) => SpatialStep::GetCountFailed(e.code().0 as u32),
                        Ok(0) => SpatialStep::EmptyFormats,
                        Ok(format_count) => match enumerator.GetFormat(0) {
                            Err(e) => SpatialStep::GetFormatFailed(e.code().0 as u32),
                            Ok(fmt) => {
                                let support = if fmt.is_null() {
                                    Err(windows::core::Error::from(
                                        windows::Win32::Foundation::E_POINTER,
                                    ))
                                } else {
                                    // `GetFormat` returns a pointer owned by `enumerator` (do not CoTaskMemFree).
                                    client.IsAudioObjectFormatSupported(fmt)
                                };
                                match support {
                                    Err(e) => SpatialStep::FormatUnsupported(e.code().0 as u32),
                                    Ok(()) => SpatialStep::PostFormatStage { format_count },
                                }
                            }
                        },
                    },
                },
            }
        };

        DeviceProbe {
            id,
            friendly_name,
            form_factor,
            mix_format,
            spatial,
        }
    }

    /// Diagnoses the failed default endpoint and attempts recovery via
    /// force-stereo retry and active physical endpoint fallback.
    ///
    /// # Safety
    /// Called from `hook_spatial_init` with the title's live arguments.
    pub(super) unsafe fn recover_spatial_init(
        orig: SpatialInitFn,
        this: *mut c_void,
        device: *mut c_void,
        headphones: u32,
        device_changed: u32,
        config: *const c_void,
    ) -> u32 {
        let force_stereo_ptr = FORCE_STEREO_ADDR.load(Ordering::Acquire) as *mut u8;
        let mut failed_id: Option<String> = None;

        // (a) Probe the failed device without altering the title's COM refcount.
        if !device.is_null() {
            // SAFETY: `device` is a live `IMMDevice*` owned by the caller;
            // `ManuallyDrop` guarantees we never call `Release` on it.
            let borrowed: ManuallyDrop<IMMDevice> =
                ManuallyDrop::new(unsafe { IMMDevice::from_raw(device) });
            let probe = unsafe { probe_device(&borrowed) };
            warn_default_failure(&probe);

            // (b) Same-device stereo retry if ISpatialAudioClient itself works.
            if probe.spatial.ready() {
                let ret = unsafe {
                    retry_with_force_stereo(force_stereo_ptr, || {
                        orig(this, device, headphones, device_changed, config)
                    })
                };
                if ret & 0xFF != 0 {
                    tracing::info!(
                        endpoint = probe.friendly_name.as_deref().unwrap_or("<unknown>"),
                        "audio: recovered spatial audio on default endpoint with force_stereo=1"
                    );
                    return ret;
                }
            }

            failed_id = probe.id;
        } else {
            tracing::warn!("audio: spatial init failed with null IMMDevice");
        }

        // (c) Enumerate active render endpoints and try viable spatial fallbacks.
        let Ok(enumerator) = (unsafe {
            CoCreateInstance::<_, IMMDeviceEnumerator>(&MMDeviceEnumerator, None, CLSCTX_ALL)
        }) else {
            tracing::warn!("audio: spatial fallback could not create IMMDeviceEnumerator");
            return 0;
        };
        let Ok(collection) =
            (unsafe { enumerator.EnumAudioEndpoints(eRender, DEVICE_STATE_ACTIVE) })
        else {
            tracing::warn!("audio: spatial fallback could not enumerate active render endpoints");
            return 0;
        };
        let count = unsafe { collection.GetCount() }.unwrap_or(0);
        if count == 0 {
            return 0;
        }

        let mut devices: Vec<Option<IMMDevice>> = Vec::with_capacity(count as usize);
        let mut candidates: Vec<CandidateInfo> = Vec::with_capacity(count as usize);
        for i in 0..count {
            let Ok(dev) = (unsafe { collection.Item(i) }) else {
                devices.push(None);
                continue;
            };
            let probe = unsafe { probe_device(&dev) };
            let index = devices.len();
            candidates.push(CandidateInfo {
                index,
                id: probe.id,
                friendly_name: probe.friendly_name,
                form_factor: probe.form_factor,
                spatial_ok: probe.spatial.ready(),
                format_count: probe.spatial.format_count(),
            });
            devices.push(Some(dev));
        }

        let order = rank_fallback_candidates(&candidates, failed_id.as_deref());
        for idx in order {
            let Some(dev) = devices.get(idx).and_then(|d| d.as_ref()) else {
                continue;
            };
            let Some(info) = candidates.iter().find(|c| c.index == idx) else {
                continue;
            };
            let fallback_headphones =
                headphones_flag_for_form_factor(info.form_factor, headphones);
            let raw = dev.as_raw();
            // SAFETY: `dev` stays alive for the duration of `orig`; if the
            // title retains it, COM AddRef owns its reference.
            let ret = unsafe { orig(this, raw, fallback_headphones, device_changed, config) };
            if ret & 0xFF != 0 {
                tracing::info!(
                    endpoint = info.friendly_name.as_deref().unwrap_or("<unknown>"),
                    endpoint_id = info.id.as_deref().unwrap_or("<unknown>"),
                    form_factor = ?info.form_factor,
                    headphones = fallback_headphones,
                    "audio: recovered spatial audio using fallback endpoint"
                );
                return ret;
            }
            let stereo_ret = unsafe {
                retry_with_force_stereo(force_stereo_ptr, || {
                    orig(this, raw, fallback_headphones, device_changed, config)
                })
            };
            if stereo_ret & 0xFF != 0 {
                tracing::info!(
                    endpoint = info.friendly_name.as_deref().unwrap_or("<unknown>"),
                    endpoint_id = info.id.as_deref().unwrap_or("<unknown>"),
                    form_factor = ?info.form_factor,
                    headphones = fallback_headphones,
                    "audio: recovered spatial audio using fallback endpoint with force_stereo=1"
                );
                return stereo_ret;
            }
        }

        0
    }

    #[cfg(test)]
    mod tests {
        use super::*;

        #[test]
        fn counts_identical_warnings_and_reports_changed_probes_immediately() {
            let warnings = FailureWarnings::default();
            let start = Instant::now();
            let mut probe = DeviceProbe {
                id: Some("headset".into()),
                friendly_name: None,
                form_factor: None,
                mix_format: None,
                spatial: SpatialStep::PostFormatStage { format_count: 1 },
            };
            assert_eq!(warnings.count(&probe, start), Some(1));
            let before = start + Duration::from_secs(29);
            for _ in 0..99 {
                assert_eq!(warnings.count(&probe, before), None);
            }
            let next = start + Duration::from_secs(30);
            assert_eq!(warnings.count(&probe, next), Some(100));
            assert_eq!(warnings.count(&probe, next), None);
            let later = next + Duration::from_secs(60);
            assert_eq!(warnings.count(&probe, later), Some(2));
            probe.id = Some("speakers".into());
            assert_eq!(warnings.count(&probe, later), Some(1));
            probe.spatial = SpatialStep::ActivateFailed(1);
            assert_eq!(warnings.count(&probe, later), Some(1));
            probe.spatial = SpatialStep::ActivateFailed(2);
            assert_eq!(warnings.count(&probe, later), Some(1));
            probe.mix_format = Some(MixFormatInfo {
                channels: 2,
                sample_rate: 48000,
                bits_per_sample: 32,
                format_tag: 3,
            });
            assert_eq!(warnings.count(&probe, later), Some(1));
            assert_eq!(warnings.finish_init(0x100), 0x100);
            assert_eq!(warnings.count(&probe, later), None);
            assert_eq!(warnings.finish_init(0x101), 0x101);
            assert_eq!(warnings.count(&probe, later), Some(1));
        }

        #[test]
        fn successful_default_init_does_not_create_warning_state() {
            let warnings = FailureWarnings::default();
            assert_eq!(warnings.finish_init(1), 1);
            assert!(warnings.0.get().is_none());
        }
    }
}

#[cfg(windows)]
use win_probe::recover_spatial_init;

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn spatial_init_success_log_keeps_first_and_coalesces_repeats() {
        let limiter = SpatialInitSuccessLogLimiter::new();

        assert_eq!(limiter.record(0), SpatialInitSuccessLogAction::First);
        assert_eq!(limiter.record(1), SpatialInitSuccessLogAction::Suppressed);
        assert_eq!(
            limiter.record(29_999),
            SpatialInitSuccessLogAction::Suppressed
        );
        assert_eq!(
            limiter.record(30_000),
            SpatialInitSuccessLogAction::Summary { suppressed: 3 }
        );
        assert_eq!(
            limiter.record(30_001),
            SpatialInitSuccessLogAction::Suppressed
        );
        assert_eq!(
            limiter.record(60_000),
            SpatialInitSuccessLogAction::Summary { suppressed: 2 }
        );
    }

    #[test]
    fn spatial_init_success_log_handles_elapsed_time_regression() {
        let limiter = SpatialInitSuccessLogLimiter::new();

        assert_eq!(limiter.record(10_000), SpatialInitSuccessLogAction::First);
        assert_eq!(
            limiter.record(9_000),
            SpatialInitSuccessLogAction::Suppressed
        );
        assert_eq!(
            limiter.record(40_000),
            SpatialInitSuccessLogAction::Summary { suppressed: 2 }
        );
    }

    #[test]
    fn spatial_init_success_uses_only_the_low_return_byte() {
        assert!(!spatial_init_succeeded(0));
        assert!(!spatial_init_succeeded(0x100));
        assert!(spatial_init_succeeded(1));
        assert!(spatial_init_succeeded(0x101));
    }

    fn cand(
        index: usize,
        id: &str,
        name: &str,
        form_factor: Option<u32>,
        spatial_ok: bool,
        format_count: u32,
    ) -> CandidateInfo {
        CandidateInfo {
            index,
            id: Some(id.to_string()),
            friendly_name: Some(name.to_string()),
            form_factor,
            spatial_ok,
            format_count,
        }
    }

    #[test]
    fn skips_failed_virtual_sonar_and_ranks_physical_endpoints_first() {
        let candidates = vec![
            // Default virtual Sonar endpoint that failed.
            cand(0, "{sonar-game}", "SteelSeries Sonar - Gaming", Some(10), true, 4),
            // Broken virtual cable (no spatial support).
            cand(1, "{vb-cable}", "CABLE Input (VB-Audio)", Some(10), false, 0),
            // Unknown virtual endpoint that supports spatial.
            cand(2, "{sonar-chat}", "SteelSeries Sonar - Chat", Some(10), true, 8),
            // HDMI monitor audio.
            cand(3, "{hdmi}", "NVIDIA High Definition Audio", Some(9), true, 4),
            // Desktop speakers.
            cand(4, "{speakers}", "Speakers (Realtek Audio)", Some(1), true, 2),
            // Physical headset (highest priority).
            cand(5, "{headset}", "Headphones (Arctis Nova Pro)", Some(3), true, 2),
            // Endpoint with 0 formats must be excluded.
            cand(6, "{empty}", "Empty Spatial", Some(5), true, 0),
        ];

        let order = rank_fallback_candidates(&candidates, Some("{SONAR-GAME}"));
        assert_eq!(order, vec![5, 4, 3, 2]);
    }

    #[test]
    fn ties_within_same_form_factor_prefer_higher_format_count_then_index() {
        let candidates = vec![
            cand(0, "{hp-a}", "Headphones A", Some(3), true, 2),
            cand(1, "{hp-b}", "Headset B", Some(5), true, 6),
            cand(2, "{hp-c}", "Headphones C", Some(3), true, 6),
        ];
        let order = rank_fallback_candidates(&candidates, None);
        assert_eq!(order, vec![1, 2, 0]);
    }

    #[test]
    fn headphones_flag_matches_form_factor_or_preserves_original() {
        assert_eq!(headphones_flag_for_form_factor(Some(3), 0), 1);
        assert_eq!(headphones_flag_for_form_factor(Some(5), 0), 1);
        assert_eq!(headphones_flag_for_form_factor(Some(1), 1), 0);
        assert_eq!(headphones_flag_for_form_factor(Some(9), 1), 0);
        assert_eq!(headphones_flag_for_form_factor(Some(10), 1), 1);
        assert_eq!(headphones_flag_for_form_factor(None, 0), 0);
    }

    #[test]
    fn force_stereo_retry_restores_on_failure_and_keeps_on_success() {
        let mut flag: u8 = 0;

        // Failed retry must restore flag back to 0.
        let r_fail = unsafe {
            retry_with_force_stereo(&mut flag, || {
                assert_eq!(flag, 1);
                0
            })
        };
        assert_eq!(r_fail, 0);
        assert_eq!(flag, 0);

        // Successful retry returns non-zero and keeps flag at 1.
        let r_ok = unsafe {
            retry_with_force_stereo(&mut flag, || {
                assert_eq!(flag, 1);
                1
            })
        };
        assert_eq!(r_ok, 1);
        assert_eq!(flag, 1);

        // When flag is already non-zero, retry is skipped.
        let mut called = false;
        let r_skip = unsafe {
            retry_with_force_stereo(&mut flag, || {
                called = true;
                1
            })
        };
        assert_eq!(r_skip, 0);
        assert!(!called);
        assert_eq!(flag, 1);

        // Null pointer is a safe no-op.
        let r_null = unsafe { retry_with_force_stereo(std::ptr::null_mut(), || 1) };
        assert_eq!(r_null, 0);
    }

    #[test]
    fn spatial_step_summary_never_reports_fake_zero_hresult_for_post_format_stage() {
        assert_eq!(
            SpatialStep::ActivateFailed(0x8889_0008).summary(),
            ("Activate(ISpatialAudioClient)", Some(0x8889_0008), 0)
        );
        assert_eq!(
            SpatialStep::GetFormatFailed(0x8007_0057).summary(),
            ("IAudioFormatEnumerator::GetFormat(0)", Some(0x8007_0057), 0)
        );
        assert_eq!(
            SpatialStep::FormatUnsupported(0x8889_0008).summary(),
            ("ISpatialAudioClient::IsAudioObjectFormatSupported", Some(0x8889_0008), 0)
        );
        assert_eq!(
            SpatialStep::EmptyFormats.summary(),
            ("IAudioFormatEnumerator::GetCount(0)", None, 0)
        );
        let (step, hr, count) = SpatialStep::PostFormatStage { format_count: 4 }.summary();
        assert_eq!(hr, None);
        assert_eq!(count, 4);
        assert!(step.contains("unavailable"));
        assert!(SpatialStep::PostFormatStage { format_count: 4 }.ready());
        assert!(!SpatialStep::EmptyFormats.ready());
    }
}
