//! What this PC is, read without a D3D12 device: the card the layer would
//! pick (name, vendor, its own memory), the system's memory and logical
//! processors, the system (Windows 10 or 11, Wine/Proton, a Steam Deck) and
//! the desktop's display (size, refresh rate, HDR on).
//!
//! For the settings recommendation (`larp_hle::settings`, `larp recommend`):
//! nothing here changes anything, and every read that fails leaves its
//! field at "not known" (zero, `None`, [`Vendor::Other`]).

/// Who made the card.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Vendor {
    Nvidia,
    Amd,
    Intel,
    Other,
}

impl Vendor {
    /// By the adapter's PCI vendor id.
    pub const fn of(id: u32) -> Self {
        match id {
            0x10DE => Self::Nvidia,
            0x1002 | 0x1022 => Self::Amd,
            0x8086 => Self::Intel,
            _ => Self::Other,
        }
    }
}

/// The system larp.exe runs on.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Os {
    Windows10,
    Windows11,
    /// Wine or Proton on Linux.
    Proton,
    /// Proton on a Steam Deck (`SteamDeck=1`).
    SteamDeck,
}

impl Os {
    pub const fn name(self) -> &'static str {
        match self {
            Self::Windows10 => "Windows 10",
            Self::Windows11 => "Windows 11",
            Self::Proton => "Linux (Wine/Proton)",
            Self::SteamDeck => "Steam Deck",
        }
    }

    pub const fn on_wine(self) -> bool {
        matches!(self, Self::Proton | Self::SteamDeck)
    }
}

/// The desktop's display.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct Display {
    pub width: u32,
    pub height: u32,
    /// 0 when not known.
    pub refresh_hz: u32,
    /// Windows' HDR is on for it.
    pub hdr: bool,
}

/// This PC, as far as it could be read.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Hardware {
    /// The card's name as the driver gives it; empty when none was found.
    pub gpu: String,
    pub vendor: Vendor,
    /// The card's own memory in MiB (0: not known, or none of its own).
    pub vram_mb: u64,
    /// The system's memory in GiB, rounded to the nearest (0: not known).
    pub ram_gb: u64,
    /// Logical processors (0: not known).
    pub threads: u32,
    pub os: Os,
    pub display: Option<Display>,
}

/// GiB of system memory from its bytes: firmware keeps some back, so 16 GiB
/// reads as 15.9 and rounds up again.
pub const fn ram_gb_of(bytes: u64) -> u64 {
    (bytes + (1 << 29)) >> 30
}

/// Windows 11 by its build number (22000 on).
pub const fn windows_of(build: u32) -> Os {
    if build >= 22000 { Os::Windows11 } else { Os::Windows10 }
}

#[cfg(windows)]
fn ram_bytes() -> u64 {
    use windows_sys::Win32::System::SystemInformation::{GlobalMemoryStatusEx, MEMORYSTATUSEX};
    // SAFETY: a zeroed MEMORYSTATUSEX with its length set, as the call asks.
    let mut m: MEMORYSTATUSEX = unsafe { std::mem::zeroed() };
    m.dwLength = size_of::<MEMORYSTATUSEX>() as u32;
    // SAFETY: `m` lives through the call.
    if unsafe { GlobalMemoryStatusEx(&mut m) } != 0 { m.ullTotalPhys } else { 0 }
}

#[cfg(windows)]
fn os() -> Os {
    if crate::host::on_wine() {
        return if std::env::var("SteamDeck").is_ok_and(|v| v.trim() == "1") { Os::SteamDeck } else { Os::Proton };
    }
    #[repr(C)]
    struct VersionInfo {
        size: u32,
        major: u32,
        minor: u32,
        build: u32,
        platform: u32,
        csd: [u16; 128],
    }
    #[link(name = "ntdll")]
    unsafe extern "system" {
        fn RtlGetVersion(info: *mut VersionInfo) -> i32;
    }
    let mut v = VersionInfo { size: size_of::<VersionInfo>() as u32, major: 0, minor: 0, build: 0, platform: 0, csd: [0; 128] };
    // SAFETY: an OSVERSIONINFOW with its size set; the call only fills it.
    if unsafe { RtlGetVersion(&mut v) } != 0 {
        return Os::Windows10;
    }
    windows_of(v.build)
}

#[cfg(windows)]
fn card() -> Option<(String, Vendor, u64, Option<Display>)> {
    use windows::Win32::Graphics::Dxgi::Common::DXGI_COLOR_SPACE_RGB_FULL_G2084_NONE_P2020;
    use windows::Win32::Graphics::Dxgi::{
        CreateDXGIFactory1, DXGI_ADAPTER_DESC1, DXGI_ADAPTER_FLAG_REMOTE, DXGI_ADAPTER_FLAG_SOFTWARE,
        DXGI_GPU_PREFERENCE_HIGH_PERFORMANCE, IDXGIAdapter1, IDXGIFactory1, IDXGIFactory6, IDXGIOutput6,
    };
    use windows::core::Interface;

    let skip = (DXGI_ADAPTER_FLAG_SOFTWARE.0 | DXGI_ADAPTER_FLAG_REMOTE.0) as u32;
    // SAFETY: a DXGI factory made and asked for its adapters, each for its description.
    let factory = unsafe { CreateDXGIFactory1::<IDXGIFactory1>() }.ok()?;
    let mut found: Vec<(IDXGIAdapter1, DXGI_ADAPTER_DESC1)> = Vec::new();
    // The order the host device takes them in (`host::create_host_device`):
    // the high-performance card first, so a laptop's own card and not its
    // processor's.
    if let Ok(six) = factory.cast::<IDXGIFactory6>() {
        for i in 0..32 {
            // SAFETY: indices in order on a live factory.
            let Ok(a) = (unsafe { six.EnumAdapterByGpuPreference::<IDXGIAdapter1>(i, DXGI_GPU_PREFERENCE_HIGH_PERFORMANCE) }) else { break };
            // SAFETY: a live adapter.
            if let Ok(d) = unsafe { a.GetDesc1() } {
                found.push((a, d));
            }
        }
    }
    if found.is_empty() {
        for i in 0..32 {
            // SAFETY: indices in order on a live factory.
            let Ok(a) = (unsafe { factory.EnumAdapters1(i) }) else { break };
            // SAFETY: a live adapter.
            if let Ok(d) = unsafe { a.GetDesc1() } {
                found.push((a, d));
            }
        }
    }
    let (_, desc) = found.iter().find(|(_, d)| d.Flags & skip == 0)?;
    let end = desc.Description.iter().position(|&c| c == 0).unwrap_or(desc.Description.len());
    let name = String::from_utf16_lossy(&desc.Description[..end]).trim().to_owned();
    // The display is the desktop's first output, whichever card drives it
    // (a laptop's panel hangs on the processor's).
    let display = found.iter().find_map(|(a, _)| {
        // SAFETY: a live adapter's first output and its description.
        let out = unsafe { a.EnumOutputs(0) }.ok()?;
        let d = unsafe { out.cast::<IDXGIOutput6>().ok()?.GetDesc1() }.ok()?;
        let r = d.DesktopCoordinates;
        // The display mode's own size where it can be read: DXGI's is scaled
        // by the desktop's text size for a process that is not DPI-aware.
        let (width, height, refresh_hz) = mode().unwrap_or(((r.right - r.left).unsigned_abs(), (r.bottom - r.top).unsigned_abs(), 0));
        Some(Display {
            width,
            height,
            refresh_hz,
            hdr: d.ColorSpace == DXGI_COLOR_SPACE_RGB_FULL_G2084_NONE_P2020,
        })
    });
    Some((name, Vendor::of(desc.VendorId), (desc.DedicatedVideoMemory as u64) >> 20, display))
}

/// The primary display's mode: width, height and refresh rate (0 when not
/// known; 1 is Windows' "the hardware's default").
#[cfg(windows)]
fn mode() -> Option<(u32, u32, u32)> {
    use windows_sys::Win32::Graphics::Gdi::{DEVMODEW, ENUM_CURRENT_SETTINGS, EnumDisplaySettingsW};
    // SAFETY: a zeroed DEVMODEW with its size set, filled by the call.
    let mut mode: DEVMODEW = unsafe { std::mem::zeroed() };
    mode.dmSize = size_of::<DEVMODEW>() as u16;
    // SAFETY: the primary display (null name), `mode` lives through the call.
    if unsafe { EnumDisplaySettingsW(std::ptr::null(), ENUM_CURRENT_SETTINGS, &mut mode) } == 0 {
        return None;
    }
    let hz = if mode.dmDisplayFrequency > 1 { mode.dmDisplayFrequency } else { 0 };
    (mode.dmPelsWidth > 0 && mode.dmPelsHeight > 0).then_some((mode.dmPelsWidth, mode.dmPelsHeight, hz))
}

/// This PC. Cheap enough for a start (one DXGI factory), and never fails:
/// what cannot be read is left at "not known".
#[cfg(windows)]
pub fn detect() -> Hardware {
    let (gpu, vendor, vram_mb, display) = card().unwrap_or((String::new(), Vendor::Other, 0, None));
    Hardware {
        gpu,
        vendor,
        vram_mb,
        ram_gb: ram_gb_of(ram_bytes()),
        threads: std::thread::available_parallelism().map_or(0, |n| n.get() as u32),
        os: os(),
        display,
    }
}

#[cfg(not(windows))]
pub fn detect() -> Hardware {
    Hardware {
        gpu: String::new(),
        vendor: Vendor::Other,
        vram_mb: 0,
        ram_gb: 0,
        threads: std::thread::available_parallelism().map_or(0, |n| n.get() as u32),
        os: Os::Proton,
        display: None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn vendors_are_told_by_their_pci_id() {
        assert_eq!(Vendor::of(0x10DE), Vendor::Nvidia);
        assert_eq!(Vendor::of(0x1002), Vendor::Amd);
        assert_eq!(Vendor::of(0x8086), Vendor::Intel);
        assert_eq!(Vendor::of(0x1414), Vendor::Other);
    }

    /// Windows reports a little under the installed memory; the nearest GiB is
    /// what the player calls it.
    #[test]
    fn system_memory_rounds_to_the_installed_size() {
        assert_eq!(ram_gb_of(0), 0);
        assert_eq!(ram_gb_of(15_900 << 20), 16);
        assert_eq!(ram_gb_of(32_700 << 20), 32);
        assert_eq!(ram_gb_of(7_600 << 20), 7);
        assert_eq!(ram_gb_of(8_100 << 20), 8);
    }

    #[test]
    fn windows_11_starts_at_build_22000() {
        assert_eq!(windows_of(19045), Os::Windows10);
        assert_eq!(windows_of(22000), Os::Windows11);
        assert_eq!(windows_of(26100), Os::Windows11);
    }

    /// Reading this PC never fails and gives something a line can be made of.
    #[test]
    fn detection_does_not_fail() {
        let h = detect();
        assert!(h.threads >= 1);
        if !h.gpu.is_empty() {
            assert!(!h.gpu.contains('\0'));
        }
    }
}
