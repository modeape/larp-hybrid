//! Built-in Multi-Frame Generation (MFG) unlocker (`2x`–`6x`).
//!
//! - Detects NVIDIA GPU architecture via DXGI adapter enumeration (`VendorId == 0x10DE`),
//!   cached in a `OnceLock`.
//! - On RTX 50 (`Blackwell`), native hardware supports up to `6x` (`5` generated frames)
//!   without patching any NVIDIA binary.
//! - On RTX 40 (`Ada`) when `LARP_MFG_UNLOCKER` is enabled (`1`/`true`/`on`) and no external
//!   `mfg\winmm.dll` / `MFGUnlocker.dll` is loaded, inspects loaded `nvngx_dlssg*.dll`
//!   and NVIDIA OTA DLSS-G `.bin` modules for the 13-byte `ngx_mfg_gate` check, validates exact
//!   uniqueness, forward `disp32` (`0x10..=0x400`), branch target `cmp r8d, 1`, valid SEH unwind
//!   entries in the image, and `PAGE_EXECUTE_READ` protection, and patches the 2-byte conditional
//!   branch `[0x0f, 0x84]` to short jump `[0xeb, 0x04]`.
//! - If a loaded `nvngx_dlssg*.dll` / OTA `.bin` on `Ada` lacks the gate check or validation rejects
//!   the patch, holds the safe maximum at `1` (`2x`) so NGX does not freeze, and exposes a status
//!   note for the UI.

use std::sync::atomic::{AtomicBool, AtomicU8, AtomicU32, Ordering};

/// NVIDIA GPU architecture class used for MFG unlocker policy.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Arch {
    Blackwell,
    Ada,
    AmpereTuring,
    Other,
}

impl Arch {
    const fn to_u8(self) -> u8 {
        match self {
            Arch::Blackwell => 0,
            Arch::Ada => 1,
            Arch::AmpereTuring => 2,
            Arch::Other => 3,
        }
    }

    const fn from_u8(v: u8) -> Option<Self> {
        match v {
            0 => Some(Arch::Blackwell),
            1 => Some(Arch::Ada),
            2 => Some(Arch::AmpereTuring),
            3 => Some(Arch::Other),
            _ => None,
        }
    }
}

const ARCH_UNSET: u8 = u8::MAX;
const IMAGE_DOS_SIGNATURE: u16 = 0x5A4D;
const IMAGE_NT_SIGNATURE: u32 = 0x0000_4550;
const IMAGE_FILE_MACHINE_AMD64: u16 = 0x8664;
const IMAGE_NT_OPTIONAL_HDR64_MAGIC: u16 = 0x020B;
const IMAGE_SCN_MEM_EXECUTE: u32 = 0x2000_0000;

/// 13-byte `ngx_mfg_gate` signature in `nvngx_dlssg.dll` (310.1+):
/// `test dl, dl; jz +disp32; mov esi, <3|5>`.
const GATE_SIG_HEAD: [u8; 2] = [0x84, 0xd2];
const GATE_ORIG_JCC: [u8; 2] = [0x0f, 0x84];
const GATE_PATCHED_JMP: [u8; 2] = [0xeb, 0x04];
const GATE_TARGET_CMP_R8D_1: [u8; 4] = [0x41, 0x83, 0xf8, 0x01];
const GATE_DISP32_MIN: i32 = 0x10;
const GATE_DISP32_MAX: i32 = 0x400;

static ARCH: AtomicU8 = AtomicU8::new(ARCH_UNSET);
static EXTERNAL_LOADED: AtomicBool = AtomicBool::new(false);
static GATE_PATCHED: AtomicBool = AtomicBool::new(false);
static GATE_MISSING: AtomicBool = AtomicBool::new(false);
static GATE_REJECTED: AtomicBool = AtomicBool::new(false);
static GATE_MAX_GENERATED: AtomicU32 = AtomicU32::new(5);

pub(crate) fn parse_enabled(value: Option<&str>) -> bool {
    value.is_some_and(|v| matches!(v.trim().to_ascii_lowercase().as_str(), "1" | "true" | "on"))
}

/// Whether `LARP_MFG_UNLOCKER` is enabled (`1`, `true`, or `on`).
pub fn enabled() -> bool {
    parse_enabled(std::env::var("LARP_MFG_UNLOCKER").ok().as_deref())
}

pub(crate) fn parse_off(value: Option<&str>) -> bool {
    value.is_some_and(|v| matches!(v.trim().to_ascii_lowercase().as_str(), "0" | "false" | "off" | "no"))
}

/// Whether `LARP_MFG_UNLOCKER` says off in so many words (`0`, `false`, `off`, `no`). Unset is
/// not that: an MFG Unlocker the user put in larp's own folder is then used without being asked
/// for (`larp run` identifies the file by its version resource); this is how to keep it out.
pub fn explicitly_off() -> bool {
    parse_off(std::env::var("LARP_MFG_UNLOCKER").ok().as_deref())
}

/// What `larp run` found of OptiScaler beside `larp.exe`, in a sentence for the menu's status.
static OPTISCALER: std::sync::OnceLock<String> = std::sync::OnceLock::new();

/// Records that OptiScaler is beside `larp.exe`, with a sentence on what it does with frame
/// generation (the first call stands). DLSS-G's own account of the frames it shows is not
/// OptiScaler's, so `crate::slfg` no longer reads "no generated frame shown" as a refusal.
pub fn set_optiscaler(note: String) {
    let _ = OPTISCALER.set(note);
}

/// The sentence given to [`set_optiscaler`], if OptiScaler was found.
pub fn optiscaler() -> Option<&'static str> {
    OPTISCALER.get().map(String::as_str)
}

/// The unlocker's note and OptiScaler's, as one.
pub(crate) fn join_notes(unlocker: Option<String>, optiscaler: Option<&str>) -> Option<String> {
    match (unlocker, optiscaler) {
        (Some(a), Some(b)) => Some(format!("{a} {b}")),
        (Some(a), None) => Some(a),
        (None, Some(b)) => Some(b.to_owned()),
        (None, None) => None,
    }
}

/// Records whether an external `mfg\winmm.dll` / `MFGUnlocker.dll` was loaded.
pub fn set_external_loaded(loaded: bool) {
    EXTERNAL_LOADED.store(loaded, Ordering::Release);
}

/// Whether an external `mfg\winmm.dll` / `MFGUnlocker.dll` is loaded.
pub fn external_loaded() -> bool {
    EXTERNAL_LOADED.load(Ordering::Acquire)
}

/// Whether the Ada `ngx_mfg_gate` in a loaded `nvngx_dlssg*.dll` has been patched.
pub fn gate_patched() -> bool {
    GATE_PATCHED.load(Ordering::Acquire)
}

pub(crate) fn classify_adapter_description(description: &str) -> Arch {
    let upper = description.to_ascii_uppercase();
    let has_ada = upper
        .split(|c: char| !c.is_ascii_alphanumeric())
        .any(|w| w == "ADA");
    if has_ada || upper.contains("L40") || (upper.contains("RTX 40") && !upper.contains("QUADRO")) {
        Arch::Ada
    } else if (upper.contains("RTX 50") && !upper.contains("QUADRO")) || upper.contains("BLACKWELL") {
        Arch::Blackwell
    } else if upper.contains("RTX 30")
        || upper.contains("RTX 20")
        || upper.contains("RTX A")
        || upper.contains("QUADRO RTX")
        || upper.contains("TITAN RTX")
    {
        Arch::AmpereTuring
    } else {
        Arch::Other
    }
}

fn arch_from_desc(
    desc: &windows::Win32::Graphics::Dxgi::DXGI_ADAPTER_DESC1,
    skip_flags: u32,
) -> Option<Arch> {
    if (desc.Flags & skip_flags) != 0 || desc.VendorId != 0x10DE {
        return None;
    }
    let len = desc
        .Description
        .iter()
        .position(|&c| c == 0)
        .unwrap_or(desc.Description.len());
    let name = String::from_utf16_lossy(&desc.Description[..len]);
    Some(classify_adapter_description(&name))
}

fn detect_arch_dxgi() -> Arch {
    use windows::Win32::Graphics::Dxgi::{
        CreateDXGIFactory1, CreateDXGIFactory2, DXGI_ADAPTER_FLAG_REMOTE,
        DXGI_ADAPTER_FLAG_SOFTWARE, DXGI_CREATE_FACTORY_FLAGS,
        DXGI_GPU_PREFERENCE_HIGH_PERFORMANCE, IDXGIAdapter1, IDXGIFactory1, IDXGIFactory6,
    };

    let skip_flags = (DXGI_ADAPTER_FLAG_SOFTWARE.0 | DXGI_ADAPTER_FLAG_REMOTE.0) as u32;
    let mut fallback: Option<Arch> = None;

    // SAFETY: standard DXGI factory creation and high-performance GPU enumeration.
    if let Ok(factory6) = unsafe { CreateDXGIFactory2::<IDXGIFactory6>(DXGI_CREATE_FACTORY_FLAGS(0)) } {
        for index in 0..32 {
            // SAFETY: enumerating adapter indices sequentially on a live factory.
            let Ok(adapter) = (unsafe {
                factory6.EnumAdapterByGpuPreference::<IDXGIAdapter1>(
                    index,
                    DXGI_GPU_PREFERENCE_HIGH_PERFORMANCE,
                )
            }) else {
                break;
            };
            // SAFETY: querying the adapter descriptor on a live adapter.
            let Ok(desc) = (unsafe { adapter.GetDesc1() }) else {
                continue;
            };
            if let Some(detected) = arch_from_desc(&desc, skip_flags) {
                if detected != Arch::Other {
                    return detected;
                }
                fallback.get_or_insert(detected);
            }
        }
        if let Some(arch) = fallback {
            return arch;
        }
    }

    // SAFETY: standard DXGI factory creation and adapter enumeration.
    let Ok(factory) = (unsafe { CreateDXGIFactory1::<IDXGIFactory1>() }) else {
        return Arch::Other;
    };
    for index in 0..32 {
        // SAFETY: enumerating adapter indices sequentially on a live factory.
        let Ok(adapter) = (unsafe { factory.EnumAdapters1(index) }) else {
            break;
        };
        // SAFETY: querying the adapter descriptor on a live adapter.
        let Ok(desc) = (unsafe { adapter.GetDesc1() }) else {
            continue;
        };
        if let Some(detected) = arch_from_desc(&desc, skip_flags) {
            if detected != Arch::Other {
                return detected;
            }
            fallback.get_or_insert(detected);
        }
    }
    fallback.unwrap_or(Arch::Other)
}

/// Records the host D3D12 device adapter's architecture, overriding earlier DXGI enumeration.
pub fn set_device_adapter(luid: windows::Win32::Foundation::LUID) {
    use windows::Win32::Graphics::Dxgi::{
        CreateDXGIFactory1, CreateDXGIFactory2, DXGI_CREATE_FACTORY_FLAGS, IDXGIAdapter1,
        IDXGIFactory1, IDXGIFactory4,
    };

    // SAFETY: looking up the DXGI adapter matching `luid`.
    let adapter = unsafe {
        CreateDXGIFactory2::<IDXGIFactory4>(DXGI_CREATE_FACTORY_FLAGS(0))
            .and_then(|factory| factory.EnumAdapterByLuid::<IDXGIAdapter1>(luid))
            .ok()
    }
    .or_else(|| {
        // SAFETY: fallback enumeration over DXGI adapters comparing LUID.
        let factory = unsafe { CreateDXGIFactory1::<IDXGIFactory1>() }.ok()?;
        for index in 0..32 {
            let Ok(adapter) = (unsafe { factory.EnumAdapters1(index) }) else {
                break;
            };
            if let Ok(desc) = unsafe { adapter.GetDesc1() }
                && desc.AdapterLuid.LowPart == luid.LowPart
                && desc.AdapterLuid.HighPart == luid.HighPart
            {
                return Some(adapter);
            }
        }
        None
    });

    let Some(adapter) = adapter else {
        return;
    };
    // SAFETY: querying the adapter descriptor on a live adapter.
    let Ok(desc) = (unsafe { adapter.GetDesc1() }) else {
        return;
    };
    let detected = if desc.VendorId == 0x10DE {
        let len = desc
            .Description
            .iter()
            .position(|&c| c == 0)
            .unwrap_or(desc.Description.len());
        let name = String::from_utf16_lossy(&desc.Description[..len]);
        classify_adapter_description(&name)
    } else {
        Arch::Other
    };
    ARCH.store(detected.to_u8(), Ordering::Release);
}

/// Detected NVIDIA GPU architecture, cached in an overridable atomic via DXGI enumeration.
pub fn arch() -> Arch {
    if let Some(cached) = Arch::from_u8(ARCH.load(Ordering::Acquire)) {
        return cached;
    }
    let detected = detect_arch_dxgi();
    let _ = ARCH.compare_exchange(ARCH_UNSET, detected.to_u8(), Ordering::AcqRel, Ordering::Acquire);
    Arch::from_u8(ARCH.load(Ordering::Acquire)).unwrap_or(detected)
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
struct ExecSection {
    rva: u32,
    size: u32,
}

#[derive(Debug, PartialEq, Eq)]
struct PeLayout {
    size_of_image: u32,
    exec_sections: Vec<ExecSection>,
}

fn read_u16_le(bytes: &[u8], off: usize) -> Option<u16> {
    let slice = bytes.get(off..off.checked_add(2)?)?;
    Some(u16::from_le_bytes([slice[0], slice[1]]))
}

fn read_u32_le(bytes: &[u8], off: usize) -> Option<u32> {
    let slice = bytes.get(off..off.checked_add(4)?)?;
    Some(u32::from_le_bytes([slice[0], slice[1], slice[2], slice[3]]))
}

fn read_i32_le(bytes: &[u8], off: usize) -> Option<i32> {
    let slice = bytes.get(off..off.checked_add(4)?)?;
    Some(i32::from_le_bytes([slice[0], slice[1], slice[2], slice[3]]))
}

fn parse_pe_layout(headers: &[u8]) -> Option<PeLayout> {
    if read_u16_le(headers, 0)? != IMAGE_DOS_SIGNATURE {
        return None;
    }
    let e_lfanew = read_i32_le(headers, 0x3C)?;
    if !(0x40..=0x10_000).contains(&e_lfanew) {
        return None;
    }
    let nt = e_lfanew as usize;
    if read_u32_le(headers, nt)? != IMAGE_NT_SIGNATURE {
        return None;
    }
    let file_header = nt.checked_add(4)?;
    if read_u16_le(headers, file_header)? != IMAGE_FILE_MACHINE_AMD64 {
        return None;
    }
    let num_sections = usize::from(read_u16_le(headers, file_header + 2)?);
    let opt_size = usize::from(read_u16_le(headers, file_header + 16)?);
    if opt_size < 112 {
        return None;
    }
    let opt_header = file_header.checked_add(20)?;
    if read_u16_le(headers, opt_header)? != IMAGE_NT_OPTIONAL_HDR64_MAGIC {
        return None;
    }
    let size_of_image = read_u32_le(headers, opt_header + 56)?;
    let sec_table = opt_header.checked_add(opt_size)?;
    let table_bytes = num_sections.checked_mul(40)?;
    let _ = headers.get(sec_table..sec_table.checked_add(table_bytes)?)?;

    let mut exec_sections = Vec::new();
    for idx in 0..num_sections {
        let sec = sec_table + idx * 40;
        let virtual_size = read_u32_le(headers, sec + 8)?;
        let virtual_address = read_u32_le(headers, sec + 12)?;
        let raw_size = read_u32_le(headers, sec + 16)?;
        let characteristics = read_u32_le(headers, sec + 36)?;
        if (characteristics & IMAGE_SCN_MEM_EXECUTE) == 0 {
            continue;
        }
        let span = if virtual_size != 0 { virtual_size } else { raw_size };
        if virtual_address < size_of_image && span > 0 {
            exec_sections.push(ExecSection {
                rva: virtual_address,
                size: span.min(size_of_image - virtual_address),
            });
        }
    }
    Some(PeLayout { size_of_image, exec_sections })
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum GateKind {
    Unpatched,
    AlreadyPatched,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
struct GateCandidate {
    rva: u32,
    patch_rva: u32,
    disp32: i32,
    target_rva: u32,
    kind: GateKind,
    max_gen: u32,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum GateScanResult {
    Found(GateCandidate),
    NotFound,
    Ambiguous(usize),
    Invalid(&'static str),
}

struct ExecSlice<'a> {
    rva: u32,
    bytes: &'a [u8],
}

fn match_gate_window(win: &[u8]) -> Option<(GateKind, i32, u32)> {
    if win.len() < 13 || win[0..2] != GATE_SIG_HEAD {
        return None;
    }
    let kind = if win[2..4] == GATE_ORIG_JCC {
        GateKind::Unpatched
    } else if win[2..4] == GATE_PATCHED_JMP {
        GateKind::AlreadyPatched
    } else {
        return None;
    };
    let disp32 = i32::from_le_bytes([win[4], win[5], win[6], win[7]]);
    if !(GATE_DISP32_MIN..=GATE_DISP32_MAX).contains(&disp32) {
        return None;
    }
    if win[8] != 0xbe || !matches!(win[9], 3 | 5) || win[10..13] != [0x00, 0x00, 0x00] {
        return None;
    }
    Some((kind, disp32, u32::from(win[9])))
}

fn scan_and_validate_gate(
    sections: &[ExecSlice<'_>],
    size_of_image: u32,
    read_target_4: impl Fn(u32) -> Option<[u8; 4]>,
    verify_seh: impl Fn(u32, u32) -> bool,
) -> GateScanResult {
    let mut matches: Vec<(u32, GateKind, i32, u32)> = Vec::new();
    for sec in sections {
        for (offset, win) in sec.bytes.windows(13).enumerate() {
            if let Some((kind, disp32, max_gen)) = match_gate_window(win) {
                let Some(rva) = u32::try_from(offset).ok().and_then(|o| sec.rva.checked_add(o)) else {
                    continue;
                };
                matches.push((rva, kind, disp32, max_gen));
            }
        }
    }
    if matches.is_empty() {
        return GateScanResult::NotFound;
    }
    if matches.len() != 1 {
        return GateScanResult::Ambiguous(matches.len());
    }

    let (rva, kind, disp32, max_gen) = matches[0];
    let Some(patch_rva) = rva.checked_add(2) else {
        return GateScanResult::Invalid("patch RVA overflow");
    };
    let target = i64::from(rva) + 8 + i64::from(disp32);
    if target < 0 || target + 4 > i64::from(size_of_image) {
        return GateScanResult::Invalid("gate branch target is outside module bounds");
    }
    let target_rva = target as u32;
    if read_target_4(target_rva) != Some(GATE_TARGET_CMP_R8D_1) {
        return GateScanResult::Invalid("gate branch target does not start with cmp r8d, 1");
    }
    let Some(seh_end_rva) = target_rva.checked_add(3) else {
        return GateScanResult::Invalid("SEH target RVA overflow");
    };
    if !verify_seh(rva, seh_end_rva) {
        return GateScanResult::Invalid("gate site and branch target do not share valid SEH entries in this image");
    }
    GateScanResult::Found(GateCandidate {
        rva,
        patch_rva,
        disp32,
        target_rva,
        kind,
        max_gen,
    })
}

fn is_readable_protect(protect: u32) -> bool {
    use windows_sys::Win32::System::Memory::{
        PAGE_EXECUTE_READ, PAGE_EXECUTE_READWRITE, PAGE_EXECUTE_WRITECOPY, PAGE_GUARD,
        PAGE_NOCACHE, PAGE_READONLY, PAGE_READWRITE, PAGE_WRITECOMBINE, PAGE_WRITECOPY,
    };

    if (protect & (PAGE_GUARD | PAGE_NOCACHE | PAGE_WRITECOMBINE)) != 0 {
        return false;
    }
    matches!(
        protect & 0xFF,
        PAGE_READONLY
            | PAGE_READWRITE
            | PAGE_WRITECOPY
            | PAGE_EXECUTE_READ
            | PAGE_EXECUTE_READWRITE
            | PAGE_EXECUTE_WRITECOPY
    )
}

fn range_is_readable(start: *const u8, len: usize) -> bool {
    use windows_sys::Win32::System::Memory::{MEM_COMMIT, MEMORY_BASIC_INFORMATION, VirtualQuery};

    if len == 0 {
        return true;
    }
    let mut cursor = start as usize;
    let Some(end) = cursor.checked_add(len) else {
        return false;
    };
    while cursor < end {
        let mut mbi = MEMORY_BASIC_INFORMATION::default();
        // SAFETY: `mbi` is valid stack storage for `VirtualQuery`.
        let queried = unsafe { VirtualQuery(cursor as *const _, &mut mbi, size_of_val(&mbi)) };
        if queried == 0 || mbi.State != MEM_COMMIT || !is_readable_protect(mbi.Protect) {
            return false;
        }
        let region_end = (mbi.BaseAddress as usize).saturating_add(mbi.RegionSize);
        if region_end <= cursor {
            return false;
        }
        cursor = region_end;
    }
    true
}

#[derive(Debug, PartialEq, Eq)]
enum PatchOutcome {
    Patched { rva: u32, max_gen: u32 },
    AlreadyPatched { max_gen: u32 },
    GateMissing,
    Rejected(&'static str),
}

fn inspect_and_patch_module(module: windows_sys::Win32::Foundation::HMODULE) -> PatchOutcome {
    use std::sync::atomic::AtomicU16;
    use windows_sys::Win32::System::Diagnostics::Debug::{FlushInstructionCache, RtlLookupFunctionEntry};
    use windows_sys::Win32::System::Memory::{
        MEM_COMMIT, MEMORY_BASIC_INFORMATION, PAGE_EXECUTE_READ, PAGE_EXECUTE_READWRITE,
        PAGE_EXECUTE_WRITECOPY, PAGE_GUARD, VirtualProtect, VirtualQuery,
    };
    use windows_sys::Win32::System::Threading::GetCurrentProcess;

    let base = module as *const u8;
    if base.is_null() {
        return PatchOutcome::Rejected("null module handle");
    }

    let mut hdr_mbi = MEMORY_BASIC_INFORMATION::default();
    // SAFETY: `hdr_mbi` is valid stack storage for `VirtualQuery`.
    if unsafe { VirtualQuery(base.cast(), &mut hdr_mbi, size_of_val(&hdr_mbi)) } == 0
        || hdr_mbi.State != MEM_COMMIT
        || !is_readable_protect(hdr_mbi.Protect)
    {
        return PatchOutcome::Rejected("module header is not readable");
    }
    let hdr_avail = (hdr_mbi.BaseAddress as usize)
        .saturating_add(hdr_mbi.RegionSize)
        .saturating_sub(base as usize)
        .min(0x10_000);
    if hdr_avail < 0x100 {
        return PatchOutcome::Rejected("module header region too small");
    }
    // SAFETY: `VirtualQuery` confirmed `hdr_avail` committed readable bytes starting at `base`.
    let header_bytes = unsafe { std::slice::from_raw_parts(base, hdr_avail) };
    let Some(layout) = parse_pe_layout(header_bytes) else {
        return PatchOutcome::Rejected("invalid PE64 header");
    };

    let mut sections = Vec::with_capacity(layout.exec_sections.len());
    for sec in &layout.exec_sections {
        // SAFETY: `sec.rva` is bounded by `size_of_image`, and `range_is_readable` checks pages before slicing.
        let sec_ptr = unsafe { base.add(sec.rva as usize) };
        if !range_is_readable(sec_ptr, sec.size as usize) {
            continue;
        }
        // SAFETY: `range_is_readable` confirmed every page in `[sec_ptr .. sec_ptr + sec.size]` is committed & readable.
        let bytes = unsafe { std::slice::from_raw_parts(sec_ptr, sec.size as usize) };
        sections.push(ExecSlice { rva: sec.rva, bytes });
    }

    let scan = scan_and_validate_gate(
        &sections,
        layout.size_of_image,
        |target_rva| {
            let end = target_rva.checked_add(4)?;
            if end > layout.size_of_image {
                return None;
            }
            // SAFETY: `target_rva + 4 <= size_of_image`, guarded by `range_is_readable`.
            let ptr = unsafe { base.add(target_rva as usize) };
            if !range_is_readable(ptr, 4) {
                return None;
            }
            // SAFETY: 4 readable bytes verified by `range_is_readable`.
            Some(unsafe { ptr.cast::<[u8; 4]>().read_unaligned() })
        },
        |rva, seh_end_rva| {
            let base_u64 = base as u64;
            let mut img_a = 0u64;
            let mut img_b = 0u64;
            // SAFETY: querying SEH unwind metadata for addresses within the loaded module.
            let fn_a = unsafe { RtlLookupFunctionEntry(base_u64 + u64::from(rva), &mut img_a, std::ptr::null_mut()) };
            // SAFETY: querying SEH unwind metadata for addresses within the loaded module.
            let fn_b = unsafe { RtlLookupFunctionEntry(base_u64 + u64::from(seh_end_rva), &mut img_b, std::ptr::null_mut()) };
            !fn_a.is_null() && !fn_b.is_null() && img_a == base_u64 && img_b == base_u64
        },
    );

    let cand = match scan {
        GateScanResult::Found(cand) => cand,
        GateScanResult::NotFound => return PatchOutcome::GateMissing,
        GateScanResult::Ambiguous(_) => return PatchOutcome::Rejected("multiple gate signature matches"),
        GateScanResult::Invalid(why) => return PatchOutcome::Rejected(why),
    };

    // SAFETY: `cand.patch_rva` lies inside a validated executable section of `module`.
    let patch_ptr = unsafe { base.add(cand.patch_rva as usize) };

    let mut mbi = MEMORY_BASIC_INFORMATION::default();
    // SAFETY: `mbi` is valid stack storage for `VirtualQuery`.
    if unsafe { VirtualQuery(patch_ptr.cast(), &mut mbi, size_of_val(&mbi)) } == 0 || mbi.State != MEM_COMMIT {
        return PatchOutcome::Rejected("patch page is not committed");
    }
    let remaining = (mbi.BaseAddress as usize)
        .saturating_add(mbi.RegionSize)
        .saturating_sub(patch_ptr as usize);
    if remaining < 2 {
        return PatchOutcome::Rejected("patch crosses memory region");
    }

    if cand.kind == GateKind::AlreadyPatched {
        let base_prot = mbi.Protect & 0xFF;
        if (mbi.Protect & PAGE_GUARD) == 0
            && matches!(base_prot, PAGE_EXECUTE_READ | PAGE_EXECUTE_WRITECOPY | PAGE_EXECUTE_READWRITE)
        {
            return PatchOutcome::AlreadyPatched { max_gen: cand.max_gen };
        }
        return PatchOutcome::Rejected("unexpected page protection on already-patched gate");
    }

    if (mbi.Protect & 0xFF) != PAGE_EXECUTE_READ || (mbi.Protect & PAGE_GUARD) != 0 {
        return PatchOutcome::Rejected("gate page is not PAGE_EXECUTE_READ");
    }

    let mut old_protect = 0u32;
    // SAFETY: `patch_ptr` is within a committed `PAGE_EXECUTE_READ` region of at least 2 bytes.
    if unsafe { VirtualProtect(patch_ptr.cast(), 2, PAGE_EXECUTE_WRITECOPY, &mut old_protect) } == 0 {
        return PatchOutcome::Rejected("VirtualProtect(PAGE_EXECUTE_WRITECOPY) failed");
    }

    // SAFETY: `patch_ptr` is committed and writable for 2 bytes under `PAGE_EXECUTE_WRITECOPY`.
    unsafe {
        if (patch_ptr as usize).is_multiple_of(2) {
            (*(patch_ptr as *const AtomicU16)).store(u16::from_le_bytes(GATE_PATCHED_JMP), Ordering::SeqCst);
        } else {
            std::ptr::write_unaligned(
                patch_ptr.cast::<u16>().cast_mut(),
                u16::from_le_bytes(GATE_PATCHED_JMP),
            );
        }
        FlushInstructionCache(GetCurrentProcess(), patch_ptr.cast(), 2);
    }

    let mut restored = 0u32;
    // SAFETY: restores `old_protect` on the patched 2-byte range.
    unsafe {
        VirtualProtect(patch_ptr.cast(), 2, old_protect, &mut restored);
    }

    PatchOutcome::Patched {
        rva: cand.rva,
        max_gen: cand.max_gen,
    }
}

pub(crate) fn is_dlssg_provider_path(full_path: &str, file_name: &str) -> bool {
    let file_name_lower = file_name.to_ascii_lowercase();
    if file_name_lower.contains("nvngx_dlssg") {
        return true;
    }
    let full_path_lower = full_path.to_ascii_lowercase();
    (full_path_lower.contains("\\models\\dlssg\\") || full_path_lower.contains("/models/dlssg/"))
        && file_name_lower.ends_with(".bin")
}

/// Inspects loaded `nvngx_dlssg*.dll` and NVIDIA OTA DLSS-G `.bin` modules and patches the Ada
/// `ngx_mfg_gate` check when `enabled() && arch() == Arch::Ada` (never patches on `Blackwell` or
/// when an external unlocker DLL is loaded).
pub fn try_unlock_loaded_providers() {
    use windows_sys::Win32::Foundation::HMODULE;
    use windows_sys::Win32::System::LibraryLoader::GetModuleFileNameW;
    use windows_sys::Win32::System::ProcessStatus::EnumProcessModules;
    use windows_sys::Win32::System::Threading::GetCurrentProcess;

    if !enabled() || external_loaded() || arch() != Arch::Ada {
        return;
    }

    // SAFETY: `GetCurrentProcess()` returns a pseudo-handle requiring no close.
    let process = unsafe { GetCurrentProcess() };
    let mut modules: Vec<HMODULE> = vec![std::ptr::null_mut(); 512];
    let mut needed = 0u32;
    loop {
        let cap_bytes = (modules.len() * size_of::<HMODULE>()) as u32;
        // SAFETY: `modules` is writable for `cap_bytes` bytes.
        if unsafe { EnumProcessModules(process, modules.as_mut_ptr(), cap_bytes, &mut needed) } == 0 {
            return;
        }
        let count = (needed as usize) / size_of::<HMODULE>();
        if count <= modules.len() {
            modules.truncate(count);
            break;
        }
        modules.resize(count, std::ptr::null_mut());
    }

    let mut path_buf = [0u16; 1024];
    let mut any_patched = false;
    let mut any_missing = false;
    let mut any_rejected = false;
    let mut discovered_max_gen: Option<u32> = None;

    for module in modules {
        if module.is_null() {
            continue;
        }
        // SAFETY: `module` was returned by `EnumProcessModules`; `path_buf` is valid UTF-16 storage.
        let len = unsafe { GetModuleFileNameW(module, path_buf.as_mut_ptr(), path_buf.len() as u32) };
        if len == 0 {
            continue;
        }
        let full_path = String::from_utf16_lossy(&path_buf[..len as usize]);
        let file_name = full_path
            .rsplit(['\\', '/'])
            .next()
            .unwrap_or(full_path.as_str());
        if !is_dlssg_provider_path(&full_path, file_name) {
            continue;
        }

        match inspect_and_patch_module(module) {
            PatchOutcome::Patched { rva, max_gen } => {
                any_patched = true;
                discovered_max_gen = Some(max_gen);
                tracing::info!(
                    module = %file_name,
                    rva = format_args!("{rva:#x}"),
                    max_x = max_gen + 1,
                    "MFG Unlocker: Ada ngx_mfg_gate patched"
                );
            }
            PatchOutcome::AlreadyPatched { max_gen } => {
                any_patched = true;
                discovered_max_gen = Some(max_gen);
                tracing::debug!(
                    module = %file_name,
                    max_x = max_gen + 1,
                    "MFG Unlocker: Ada ngx_mfg_gate already patched"
                );
            }
            PatchOutcome::GateMissing => {
                any_missing = true;
                tracing::warn!(
                    module = %file_name,
                    "MFG Unlocker: nvngx_dlssg lacks multi-frame gate; holding Ada at 2x"
                );
            }
            PatchOutcome::Rejected(why) => {
                any_rejected = true;
                tracing::warn!(
                    module = %file_name,
                    reason = why,
                    "MFG Unlocker: Ada ngx_mfg_gate validation rejected patch; holding safe cap"
                );
            }
        }
    }

    if any_patched {
        if let Some(max_gen) = discovered_max_gen {
            GATE_MAX_GENERATED.store(max_gen.clamp(1, 5), Ordering::Release);
        }
        GATE_PATCHED.store(true, Ordering::Release);
        GATE_MISSING.store(false, Ordering::Release);
        GATE_REJECTED.store(false, Ordering::Release);
    } else if !GATE_PATCHED.load(Ordering::Acquire) {
        if any_missing {
            GATE_MISSING.store(true, Ordering::Release);
        }
        if any_rejected {
            GATE_REJECTED.store(true, Ordering::Release);
        }
    }
}

#[allow(clippy::too_many_arguments)]
pub(crate) fn effective_max_generated_with(
    native_most: u32,
    arch: Arch,
    enabled: bool,
    external: bool,
    gate_patched: bool,
    gate_missing: bool,
    gate_rejected: bool,
    gate_max: u32,
) -> u32 {
    if !enabled && !external {
        return native_most.clamp(1, 5);
    }
    match arch {
        Arch::Ada => {
            if external {
                5
            } else if gate_patched {
                gate_max.clamp(1, 5)
            } else if gate_missing || gate_rejected {
                1
            } else {
                native_most.clamp(1, 5)
            }
        }
        Arch::Blackwell => native_most.clamp(1, 5),
        Arch::AmpereTuring | Arch::Other => {
            if external {
                5
            } else {
                native_most.clamp(1, 5)
            }
        }
    }
}

/// Effective maximum generated frames per title frame (`1` = 2x, `5` = 6x).
pub fn effective_max_generated(native_most: u32) -> u32 {
    effective_max_generated_with(
        native_most,
        arch(),
        enabled(),
        external_loaded(),
        GATE_PATCHED.load(Ordering::Acquire),
        GATE_MISSING.load(Ordering::Acquire),
        GATE_REJECTED.load(Ordering::Acquire),
        GATE_MAX_GENERATED.load(Ordering::Acquire),
    )
}

pub(crate) fn status_note_with(
    arch: Arch,
    enabled: bool,
    external: bool,
    gate_patched: bool,
    gate_missing: bool,
    gate_rejected: bool,
    gate_max: u32,
) -> Option<String> {
    if !enabled && !external {
        return None;
    }
    if external {
        return Some("MFG Unlocker: external DLL active.".to_owned());
    }
    match arch {
        Arch::Ada => {
            if gate_patched {
                let max_x = gate_max.clamp(1, 5) + 1;
                Some(format!("Built-in MFG Unlocker active (Ada gate patched, up to {max_x}x)."))
            } else if gate_rejected {
                Some(
                    "MFG Unlocker: Ada gate validation rejected patch (see log); held at safe cap"
                        .to_owned(),
                )
            } else if gate_missing {
                Some(
                    "MFG Unlocker: nvngx_dlssg.dll lacks multi-frame gate (update DLSS-G to 310.7+); held at 2x"
                        .to_owned(),
                )
            } else {
                Some("Built-in MFG Unlocker active (Ada).".to_owned())
            }
        }
        Arch::Blackwell => Some("Built-in MFG Unlocker active (Blackwell native, up to 6x).".to_owned()),
        Arch::AmpereTuring => {
            Some("Built-in MFG Unlocker active (RTX 30/20 requires external mfg\\winmm.dll for DLSS-G).".to_owned())
        }
        Arch::Other => Some("Built-in MFG Unlocker active.".to_owned()),
    }
}

/// Optional status note for the overlay menu explaining Ada hold, rejection, or active unlocker state.
pub fn status_note() -> Option<String> {
    join_notes(unlocker_note(), optiscaler())
}

fn unlocker_note() -> Option<String> {
    status_note_with(
        arch(),
        enabled(),
        external_loaded(),
        GATE_PATCHED.load(Ordering::Acquire),
        GATE_MISSING.load(Ordering::Acquire),
        GATE_REJECTED.load(Ordering::Acquire),
        GATE_MAX_GENERATED.load(Ordering::Acquire),
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    fn build_test_pe(sections: &[(u32, u32, &[u8])], size_of_image: u32) -> Vec<u8> {
        let mut img = vec![0u8; size_of_image as usize];
        // DOS header
        img[0..2].copy_from_slice(&IMAGE_DOS_SIGNATURE.to_le_bytes());
        let nt: usize = 0x80;
        img[0x3C..0x40].copy_from_slice(&(nt as u32).to_le_bytes());
        // NT signature + COFF header
        img[nt..nt + 4].copy_from_slice(&IMAGE_NT_SIGNATURE.to_le_bytes());
        img[nt + 4..nt + 6].copy_from_slice(&IMAGE_FILE_MACHINE_AMD64.to_le_bytes());
        img[nt + 6..nt + 8].copy_from_slice(&(sections.len() as u16).to_le_bytes());
        let opt_size: u16 = 0xF0;
        img[nt + 20..nt + 22].copy_from_slice(&opt_size.to_le_bytes());
        // Optional header (PE32+)
        let opt = nt + 24;
        img[opt..opt + 2].copy_from_slice(&IMAGE_NT_OPTIONAL_HDR64_MAGIC.to_le_bytes());
        img[opt + 56..opt + 60].copy_from_slice(&size_of_image.to_le_bytes());
        img[opt + 60..opt + 64].copy_from_slice(&0x400u32.to_le_bytes());
        // Section headers
        let sec_table = opt + usize::from(opt_size);
        for (i, &(rva, chars, bytes)) in sections.iter().enumerate() {
            let s = sec_table + i * 40;
            let vsize = bytes.len() as u32;
            img[s + 8..s + 12].copy_from_slice(&vsize.to_le_bytes());
            img[s + 12..s + 16].copy_from_slice(&rva.to_le_bytes());
            img[s + 16..s + 20].copy_from_slice(&vsize.to_le_bytes());
            img[s + 36..s + 40].copy_from_slice(&chars.to_le_bytes());
            img[rva as usize..rva as usize + bytes.len()].copy_from_slice(bytes);
        }
        img
    }

    fn scan_pe_bytes(image: &[u8], seh_ok: bool) -> GateScanResult {
        let layout = parse_pe_layout(image).expect("valid test PE");
        let slices: Vec<ExecSlice<'_>> = layout
            .exec_sections
            .iter()
            .map(|sec| ExecSlice {
                rva: sec.rva,
                bytes: &image[sec.rva as usize..sec.rva as usize + sec.size as usize],
            })
            .collect();
        scan_and_validate_gate(
            &slices,
            layout.size_of_image,
            |target_rva| {
                let s = image.get(target_rva as usize..target_rva as usize + 4)?;
                Some([s[0], s[1], s[2], s[3]])
            },
            |_, _| seh_ok,
        )
    }

    fn gate_bytes_with(patched: bool, disp32: i32, max_gen: u8) -> [u8; 13] {
        let jcc = if patched { GATE_PATCHED_JMP } else { GATE_ORIG_JCC };
        let d = disp32.to_le_bytes();
        [
            0x84, 0xd2,
            jcc[0], jcc[1],
            d[0], d[1], d[2], d[3],
            0xbe, max_gen, 0x00, 0x00, 0x00,
        ]
    }

    fn gate_bytes(patched: bool) -> [u8; 13] {
        gate_bytes_with(patched, 0x0103, 5)
    }

    #[test]
    fn pe_gate_finder_unique_match_and_already_patched() {
        let mut text = vec![0x90u8; 0x400];
        let gate_off = 0x40usize;
        text[gate_off..gate_off + 13].copy_from_slice(&gate_bytes(false));
        let target_off = gate_off + 8 + 0x0103;
        text[target_off..target_off + 4].copy_from_slice(&GATE_TARGET_CMP_R8D_1);

        let pe = build_test_pe(&[(0x1000, IMAGE_SCN_MEM_EXECUTE, &text)], 0x2000);
        assert_eq!(
            scan_pe_bytes(&pe, true),
            GateScanResult::Found(GateCandidate {
                rva: 0x1040,
                patch_rva: 0x1042,
                disp32: 0x0103,
                target_rva: 0x1040 + 8 + 0x0103,
                kind: GateKind::Unpatched,
                max_gen: 5,
            })
        );

        // Already patched [0xeb, 0x04] is recognized cleanly.
        let mut text_patched = text.clone();
        text_patched[gate_off..gate_off + 13].copy_from_slice(&gate_bytes(true));
        let pe_patched = build_test_pe(&[(0x1000, IMAGE_SCN_MEM_EXECUTE, &text_patched)], 0x2000);
        assert_eq!(
            scan_pe_bytes(&pe_patched, true),
            GateScanResult::Found(GateCandidate {
                rva: 0x1040,
                patch_rva: 0x1042,
                disp32: 0x0103,
                target_rva: 0x1040 + 8 + 0x0103,
                kind: GateKind::AlreadyPatched,
                max_gen: 5,
            })
        );
    }

    #[test]
    fn pe_gate_finder_supports_4x_310_1_variants_custom_disp32_unaligned_and_seh_end_byte() {
        // 1) DLSS-G 310.1-310.6 (max_gen = 3), custom disp32 = 0x240, odd (unaligned) RVA!
        let mut text = vec![0x90u8; 0x500];
        let gate_off = 0x41usize; // patch_rva = 0x1043 (odd)
        let disp32 = 0x0240i32;
        text[gate_off..gate_off + 13].copy_from_slice(&gate_bytes_with(false, disp32, 3));
        let target_off = gate_off + 8 + disp32 as usize;
        text[target_off..target_off + 4].copy_from_slice(&GATE_TARGET_CMP_R8D_1);
        let pe = build_test_pe(&[(0x1000, IMAGE_SCN_MEM_EXECUTE, &text)], 0x2000);

        let layout = parse_pe_layout(&pe).unwrap();
        let slices: Vec<ExecSlice<'_>> = layout
            .exec_sections
            .iter()
            .map(|sec| ExecSlice {
                rva: sec.rva,
                bytes: &pe[sec.rva as usize..sec.rva as usize + sec.size as usize],
            })
            .collect();
        let observed_seh_end = std::cell::Cell::new(0u32);
        let res = scan_and_validate_gate(
            &slices,
            layout.size_of_image,
            |target_rva| {
                let s = pe.get(target_rva as usize..target_rva as usize + 4)?;
                Some([s[0], s[1], s[2], s[3]])
            },
            |rva, seh_end| {
                assert_eq!(rva, 0x1041);
                observed_seh_end.set(seh_end);
                true
            },
        );
        let expected_target = 0x1041 + 8 + disp32 as u32;
        assert_eq!(observed_seh_end.get(), expected_target + 3);
        assert_eq!(
            res,
            GateScanResult::Found(GateCandidate {
                rva: 0x1041,
                patch_rva: 0x1043,
                disp32,
                target_rva: expected_target,
                kind: GateKind::Unpatched,
                max_gen: 3,
            })
        );

        // 2) Reject disp32 outside 0x10..=0x400 or unsupported max_gen (e.g. 7)
        let mut out_of_range = vec![0x90u8; 0x600];
        out_of_range[0x40..0x40 + 13].copy_from_slice(&gate_bytes_with(false, 0x0401, 5));
        out_of_range[0x100..0x100 + 13].copy_from_slice(&gate_bytes_with(false, 0x0008, 5));
        out_of_range[0x200..0x200 + 13].copy_from_slice(&gate_bytes_with(false, 0x0103, 7));
        let pe_bad = build_test_pe(&[(0x1000, IMAGE_SCN_MEM_EXECUTE, &out_of_range)], 0x2000);
        assert_eq!(scan_pe_bytes(&pe_bad, true), GateScanResult::NotFound);
    }

    #[test]
    fn pe_gate_finder_rejects_duplicates_bad_target_and_seh() {
        // 1) Missing gate -> NotFound (also verify non-executable section is ignored)
        let mut rdata = vec![0u8; 0x300];
        rdata[0x20..0x20 + 13].copy_from_slice(&gate_bytes(false));
        let pe_non_exec = build_test_pe(
            &[
                (0x1000, IMAGE_SCN_MEM_EXECUTE, &[0x90u8; 0x100]),
                (0x2000, 0x4000_0000, &rdata), // IMAGE_SCN_MEM_READ only
            ],
            0x3000,
        );
        assert_eq!(scan_pe_bytes(&pe_non_exec, true), GateScanResult::NotFound);

        // 2) Duplicate matches -> Ambiguous(2)
        let mut dup_text = vec![0x90u8; 0x600];
        dup_text[0x20..0x20 + 13].copy_from_slice(&gate_bytes(false));
        dup_text[0x20 + 8 + 0x103..0x20 + 8 + 0x103 + 4].copy_from_slice(&GATE_TARGET_CMP_R8D_1);
        dup_text[0x200..0x200 + 13].copy_from_slice(&gate_bytes(false));
        dup_text[0x200 + 8 + 0x103..0x200 + 8 + 0x103 + 4].copy_from_slice(&GATE_TARGET_CMP_R8D_1);
        let pe_dup = build_test_pe(&[(0x1000, IMAGE_SCN_MEM_EXECUTE, &dup_text)], 0x2000);
        assert_eq!(scan_pe_bytes(&pe_dup, true), GateScanResult::Ambiguous(2));

        // 3) Wrong instruction at branch target -> Invalid
        let mut bad_target = vec![0x90u8; 0x400];
        bad_target[0x40..0x40 + 13].copy_from_slice(&gate_bytes(false));
        let pe_bad_target = build_test_pe(&[(0x1000, IMAGE_SCN_MEM_EXECUTE, &bad_target)], 0x2000);
        assert!(matches!(scan_pe_bytes(&pe_bad_target, true), GateScanResult::Invalid(_)));

        // 4) SEH unwind mismatch -> Invalid
        let mut valid_text = vec![0x90u8; 0x400];
        valid_text[0x40..0x40 + 13].copy_from_slice(&gate_bytes(false));
        valid_text[0x40 + 8 + 0x103..0x40 + 8 + 0x103 + 4].copy_from_slice(&GATE_TARGET_CMP_R8D_1);
        let pe_seh_fail = build_test_pe(&[(0x1000, IMAGE_SCN_MEM_EXECUTE, &valid_text)], 0x2000);
        assert!(matches!(scan_pe_bytes(&pe_seh_fail, false), GateScanResult::Invalid(_)));
    }

    #[test]
    fn dlssg_provider_path_matches_dll_and_ota_bin() {
        assert!(is_dlssg_provider_path(
            r"C:\Larp\bin\dlss\nvngx_dlssg.dll",
            "nvngx_dlssg.dll"
        ));
        assert!(is_dlssg_provider_path(
            r"C:\ProgramData\NVIDIA\NGX\models\dlssg\versions\190_E658703.bin",
            "190_E658703.bin"
        ));
        assert!(!is_dlssg_provider_path(
            r"C:\ProgramData\NVIDIA\NGX\models\dlss\versions\190_E658703.bin",
            "190_E658703.bin"
        ));
        assert!(!is_dlssg_provider_path(r"C:\Larp\bin\dlss\nvngx_dlss.dll", "nvngx_dlss.dll"));
    }

    #[test]
    fn gpu_architecture_classification() {
        assert_eq!(classify_adapter_description("NVIDIA GeForce RTX 5090"), Arch::Blackwell);
        assert_eq!(classify_adapter_description("nvidia geforce rtx 5070 ti"), Arch::Blackwell);
        assert_eq!(classify_adapter_description("NVIDIA RTX PRO 6000 Blackwell"), Arch::Blackwell);
        assert_eq!(classify_adapter_description("NVIDIA GeForce RTX 4090"), Arch::Ada);
        assert_eq!(classify_adapter_description("NVIDIA GeForce RTX 4060 Laptop GPU"), Arch::Ada);
        assert_eq!(classify_adapter_description("NVIDIA RTX 5000 Ada Generation"), Arch::Ada);
        assert_eq!(classify_adapter_description("NVIDIA RTX 6000 Ada"), Arch::Ada);
        assert_eq!(classify_adapter_description("NVIDIA RTX 2000 Ada Generation"), Arch::Ada);
        assert_eq!(classify_adapter_description("NVIDIA L40S"), Arch::Ada);
        assert_eq!(classify_adapter_description("NVIDIA L40"), Arch::Ada);
        assert_eq!(classify_adapter_description("NVIDIA GeForce RTX 3080"), Arch::AmpereTuring);
        assert_eq!(classify_adapter_description("NVIDIA GeForce RTX 2080 Ti"), Arch::AmpereTuring);
        assert_eq!(classify_adapter_description("NVIDIA RTX A5000"), Arch::AmpereTuring);
        assert_eq!(classify_adapter_description("Quadro RTX 4000"), Arch::AmpereTuring);
        assert_eq!(classify_adapter_description("Quadro RTX 6000"), Arch::AmpereTuring);
        assert_eq!(classify_adapter_description("NVIDIA TITAN RTX"), Arch::AmpereTuring);
        assert_eq!(classify_adapter_description("AMD Radeon RX 7900 XTX"), Arch::Other);
        assert_eq!(classify_adapter_description("Microsoft Basic Display Adapter"), Arch::Other);
    }

    #[test]
    fn effective_max_generated_policy_states() {
        // Off: preserves native limit up to 6x (5 generated), including Blackwell native 6x
        assert_eq!(effective_max_generated_with(0, Arch::Blackwell, false, false, false, false, false, 5), 1);
        assert_eq!(effective_max_generated_with(1, Arch::Ada, false, false, false, false, false, 5), 1);
        assert_eq!(effective_max_generated_with(3, Arch::Blackwell, false, false, false, false, false, 5), 3);
        assert_eq!(effective_max_generated_with(5, Arch::Blackwell, false, false, false, false, false, 5), 5);

        // Blackwell enabled: respects native driver/DLL limit (4x DLL -> 3, 6x DLL -> 5)
        assert_eq!(effective_max_generated_with(1, Arch::Blackwell, true, false, false, false, false, 5), 1);
        assert_eq!(effective_max_generated_with(3, Arch::Blackwell, true, false, false, false, false, 5), 3);
        assert_eq!(effective_max_generated_with(5, Arch::Blackwell, true, false, false, false, false, 5), 5);

        // Ada enabled: gate patched -> discovered gate_max (3 or 5); missing/rejected -> safe hold at 1 (2x)
        assert_eq!(effective_max_generated_with(1, Arch::Ada, true, false, true, false, false, 5), 5);
        assert_eq!(effective_max_generated_with(1, Arch::Ada, true, false, true, false, false, 3), 3);
        assert_eq!(effective_max_generated_with(3, Arch::Ada, true, false, false, true, false, 5), 1);
        assert_eq!(effective_max_generated_with(3, Arch::Ada, true, false, false, false, true, 5), 1);
        assert_eq!(effective_max_generated_with(1, Arch::Ada, true, false, false, false, false, 5), 1);
        assert_eq!(effective_max_generated_with(3, Arch::Ada, true, false, false, false, false, 5), 3);

        // External DLL loaded (Ampere/Turing, Ada even if missing/rejected gate, Other) -> 5 (6x)
        assert_eq!(effective_max_generated_with(1, Arch::AmpereTuring, true, true, false, false, false, 5), 5);
        assert_eq!(effective_max_generated_with(1, Arch::AmpereTuring, false, true, false, false, false, 5), 5);
        assert_eq!(effective_max_generated_with(1, Arch::Ada, true, true, false, true, false, 5), 5);
        assert_eq!(effective_max_generated_with(1, Arch::Ada, true, true, false, false, true, 5), 5);
        assert_eq!(effective_max_generated_with(1, Arch::AmpereTuring, true, false, false, false, false, 5), 1);
        assert_eq!(effective_max_generated_with(5, Arch::AmpereTuring, true, false, false, false, false, 5), 5);
    }

    #[test]
    fn off_in_so_many_words_is_not_unset() {
        for v in ["0", "false", "OFF", " no\r"] {
            assert!(parse_off(Some(v)), "{v:?}");
            assert!(!parse_enabled(Some(v)), "{v:?}");
        }
        for v in ["", "1", "on", "auto"] {
            assert!(!parse_off(Some(v)), "{v:?}");
        }
        assert!(!parse_off(None));
    }

    #[test]
    fn optiscaler_note_joins_the_unlocker_note() {
        assert_eq!(join_notes(None, None), None);
        assert_eq!(join_notes(Some("A.".into()), None).as_deref(), Some("A."));
        assert_eq!(join_notes(None, Some("B.")).as_deref(), Some("B."));
        assert_eq!(join_notes(Some("A.".into()), Some("B.")).as_deref(), Some("A. B."));
    }

    #[test]
    fn env_parsing_and_status_notes() {
        assert!(parse_enabled(Some("1")));
        assert!(parse_enabled(Some(" true ")));
        assert!(parse_enabled(Some("ON")));
        assert!(!parse_enabled(Some("0")));
        assert!(!parse_enabled(Some("false")));
        assert!(!parse_enabled(None));

        assert_eq!(status_note_with(Arch::Blackwell, false, false, false, false, false, 5), None);
        assert_eq!(
            status_note_with(Arch::Ada, true, false, false, true, false, 5).as_deref(),
            Some("MFG Unlocker: nvngx_dlssg.dll lacks multi-frame gate (update DLSS-G to 310.7+); held at 2x")
        );
        assert!(
            status_note_with(Arch::Ada, true, false, false, false, true, 5)
                .as_deref()
                .is_some_and(|s| s.contains("rejected"))
        );
        assert_eq!(
            status_note_with(Arch::Ada, true, false, true, false, false, 5).as_deref(),
            Some("Built-in MFG Unlocker active (Ada gate patched, up to 6x).")
        );
        assert_eq!(
            status_note_with(Arch::Ada, true, false, true, false, false, 3).as_deref(),
            Some("Built-in MFG Unlocker active (Ada gate patched, up to 4x).")
        );
        assert!(status_note_with(Arch::Blackwell, true, false, false, false, false, 5).is_some());
        assert!(status_note_with(Arch::AmpereTuring, false, true, false, false, false, 5).is_some());
    }
}
