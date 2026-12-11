//! `larp nv-profile`: NVIDIA's shader heap and isolated DXCache for the game,
//! through the driver's own profiles.
//!
//! Ported from Darner (`nvprofile.rs`, GPL-3.0-or-later).
//! The driver keeps the compiled code of every pipeline in a heap of 512 MiB by default.
//! Setting `0x001ABC0F` to 1024 or 2048 MiB prevents `0x887A0005` (`-2005270523`) Device Lost
//! crashes without needing NVIDIA Profile Inspector manually.
//! Isolating `0x00199FFF` and raising `0x00AC8497` keeps NVIDIA's `.nvph` disk cache
//! dedicated to `larp` so global cache contention or size limits do not evict warm shaders.

use std::ffi::c_void;

use anyhow::{Context, Result, bail};

/// The driver setting: the size of the shader heap, in bytes (a DWORD).
pub const SHADER_HEAP_SETTING: u32 = 0x001A_BC0F;
/// The driver setting: per-profile NVIDIA shader disk-cache directory (`WSTRING`).
pub const SHADER_DISK_CACHE_PATH_SETTING: u32 = 0x0019_9FFF;
/// The driver setting: NVIDIA `PS_SHADERDISKCACHE_MAX_SIZE` in MiB (`DWORD`).
pub const SHADER_DISK_CACHE_MAX_SIZE_SETTING: u32 = 0x00AC_8497;
/// `PS_SHADERDISKCACHE_MAX_SIZE` value for an unlimited shader disk cache.
pub const SHADER_DISK_CACHE_UNLIMITED: u32 = u32::MAX;
/// Minimum finite shader disk-cache cap accepted when configuring a profile (MiB).
pub const MIN_DXCACHE_MB: u32 = 4096;
/// Maximum finite shader disk-cache cap accepted when configuring a profile (MiB).
pub const MAX_DXCACHE_MB: u32 = 1_048_576;
/// Our profile's name.
pub const PROFILE: &str = "Larp (shader heap)";
/// The sizes offered, MiB.
pub const SIZES_MB: [u32; 2] = [1024, 2048];

/// Fits inside `NvMemMapStoragex.dll`'s 256-unit buffer with room for `\<16-hex-id>.nvph` + NUL under `MAX_PATH`.
const MAX_DXCACHE_DIR_UTF16: usize = 230;
const NVDRS_DWORD_TYPE: u32 = 0;
const NVDRS_WSTRING_TYPE: u32 = 3;
const DRIVE_FIXED: u32 = 3;
const DRIVE_RAMDISK: u32 = 6;

const UNICODE_LEN: usize = 2048;
type Unicode = [u16; UNICODE_LEN];

const OK: i32 = 0;
const SETTING_NOT_FOUND: i32 = -160;
const PROFILE_NOT_FOUND: i32 = -163;
const EXECUTABLE_NOT_FOUND: i32 = -166;
const INVALID_USER_PRIVILEGE: i32 = -137;
const ACCESS_DENIED: i32 = -175;

/// What a refused write of the driver's settings says to the user: NvAPI
/// can report a permissions error on the first write (setting, profile,
/// application) or when saving the session.
fn write_failed(call: &str, status: i32) -> anyhow::Error {
    if matches!(status, INVALID_USER_PRIVILEGE | ACCESS_DENIED) {
        anyhow::anyhow!(
            "{call}: the driver refused the change ({status}): run this from an administrator prompt (right-click Terminal or PowerShell, Run as administrator)"
        )
    } else {
        anyhow::anyhow!("{call} failed ({status})")
    }
}

const fn version<T>(v: u32) -> u32 {
    size_of::<T>() as u32 | (v << 16)
}

#[repr(C)]
struct Profile {
    version: u32,
    name: Unicode,
    gpu_support: u32,
    is_predefined: u32,
    num_apps: u32,
    num_settings: u32,
}

#[repr(C)]
struct Application {
    version: u32,
    is_predefined: u32,
    app_name: Unicode,
    friendly_name: Unicode,
    launcher: Unicode,
}

#[repr(C)]
struct Setting {
    version: u32,
    name: Unicode,
    id: u32,
    kind: u32,
    location: u32,
    is_current_predefined: u32,
    is_predefined_valid: u32,
    predefined: [u8; 4100],
    current: [u8; 4100],
}

const _: () = assert!(size_of::<Profile>() == 4116);
const _: () = assert!(size_of::<Application>() == 12296);
const _: () = assert!(size_of::<Setting>() == 12320);

fn unicode(s: &str) -> Box<Unicode> {
    let mut out = Box::new([0u16; UNICODE_LEN]);
    for (slot, unit) in out.iter_mut().take(UNICODE_LEN - 1).zip(s.encode_utf16()) {
        *slot = unit;
    }
    out
}

fn from_unicode(s: &Unicode) -> String {
    let end = s.iter().position(|&c| c == 0).unwrap_or(s.len());
    String::from_utf16_lossy(&s[..end])
}

fn zeroed<T>() -> Box<T> {
    // SAFETY: every structure here is plain integers and arrays of them; all zero is valid.
    unsafe { Box::new(std::mem::zeroed()) }
}

fn encode_wstring(s: &str, dst: &mut [u8; 4100]) -> Result<()> {
    if s.contains('\0') {
        bail!("string setting contains an interior NUL");
    }
    let units: Vec<u16> = s.encode_utf16().collect();
    if units.len() >= UNICODE_LEN {
        bail!("string setting exceeds {UNICODE_LEN}-unit NUL-terminated buffer");
    }
    dst.fill(0);
    for (idx, unit) in units.into_iter().enumerate() {
        dst[idx * 2..idx * 2 + 2].copy_from_slice(&unit.to_le_bytes());
    }
    Ok(())
}

fn decode_wstring(src: &[u8; 4100]) -> Option<String> {
    let units: Vec<u16> = src[..UNICODE_LEN * 2]
        .chunks_exact(2)
        .map(|pair| u16::from_le_bytes([pair[0], pair[1]]))
        .take_while(|&u| u != 0)
        .collect();
    (!units.is_empty()).then(|| String::from_utf16_lossy(&units))
}

/// Parses `--dxcache-mb`: finite `4096..=1048576` MiB or `unlimited`.
pub fn parse_dxcache_mb(raw: &str) -> std::result::Result<u32, String> {
    let trimmed = raw.trim();
    if trimmed.eq_ignore_ascii_case("unlimited") {
        return Ok(SHADER_DISK_CACHE_UNLIMITED);
    }
    let mb = trimmed.parse::<u32>().map_err(|_| {
        format!(
            "DXCache cap must be {MIN_DXCACHE_MB}..={MAX_DXCACHE_MB} MiB or `unlimited` (smaller values or 0 evict/disable DXCache and slow warm starts)"
        )
    })?;
    if (MIN_DXCACHE_MB..=MAX_DXCACHE_MB).contains(&mb) {
        Ok(mb)
    } else {
        Err(format!(
            "DXCache cap must be {MIN_DXCACHE_MB}..={MAX_DXCACHE_MB} MiB or `unlimited` (smaller values or 0 evict/disable DXCache and slow warm starts)"
        ))
    }
}

/// Normalizes a DXCache override path to `X:\...\subdir` without `\\?\` or trailing `\`.
fn normalize_dxcache_dir(raw: &str) -> Result<(String, char)> {
    use std::path::{Component, Path, Prefix};

    if raw.is_empty() {
        bail!("DXCache directory path cannot be empty");
    }
    if raw.contains('\0') {
        bail!("DXCache directory path cannot contain NUL");
    }
    if raw.starts_with('%') {
        bail!(
            "NVIDIA's NvMemMapStoragex.dll requires a literal local drive path, not an unexpanded %ENVVAR%"
        );
    }
    let s = raw.replace('/', "\\");
    if s.starts_with(r"\\?\") && s.split('\\').any(|part| part.ends_with(['.', ' '])) {
        bail!("stripping the verbatim path prefix would change the directory path");
    }
    let path = Path::new(&s);
    let mut components = path.components();
    let drive = match (components.next(), components.next()) {
        (Some(Component::Prefix(p)), Some(Component::RootDir)) => match p.kind() {
            Prefix::Disk(b) | Prefix::VerbatimDisk(b) => char::from(b).to_ascii_uppercase(),
            Prefix::UNC(_, _) | Prefix::VerbatimUNC(_, _) => {
                bail!("NVIDIA DXCache directory must be on a local fixed drive, not a UNC share");
            }
            _ => bail!(
                "NVIDIA DXCache directory must be a local DOS drive path (e.g. C:\\path\\to\\dir)"
            ),
        },
        _ => bail!(
            "NVIDIA DXCache directory must be an absolute local drive path (e.g. C:\\path\\to\\dir)"
        ),
    };
    let mut segments = Vec::new();
    for comp in components {
        match comp {
            Component::Normal(seg) => {
                let seg = seg
                    .to_str()
                    .context("DXCache directory path is not valid Unicode")?;
                segments.push(seg);
            }
            Component::CurDir | Component::ParentDir => {
                bail!("NVIDIA DXCache directory path cannot contain '.' or '..' components");
            }
            Component::Prefix(_) | Component::RootDir => {
                bail!("unexpected path component in DXCache directory");
            }
        }
    }
    if segments.is_empty() {
        bail!(
            "refusing to place NVIDIA DXCache directly at drive root {drive}:\\; use a dedicated subdirectory"
        );
    }
    let normalized = format!("{drive}:\\{}", segments.join("\\"));
    let utf16_len = normalized.encode_utf16().count();
    if utf16_len > MAX_DXCACHE_DIR_UTF16 {
        bail!(
            "NVIDIA DXCache directory path is {utf16_len} UTF-16 units (max {MAX_DXCACHE_DIR_UTF16} so .nvph paths fit the driver's buffer)"
        );
    }
    Ok((normalized, drive))
}

fn check_fixed_drive(drive: char) -> Result<()> {
    // SAFETY: `GetDriveTypeW` is a standard kernel32 Win32 API with this exact C ABI signature.
    unsafe extern "system" {
        fn GetDriveTypeW(lp_root_path_name: *const u16) -> u32;
    }
    let root = [drive as u16, u16::from(b':'), u16::from(b'\\'), 0];
    // SAFETY: `root` is a NUL-terminated 4-unit UTF-16 drive root (`X:\`).
    let kind = unsafe { GetDriveTypeW(root.as_ptr()) };
    if kind != DRIVE_FIXED && kind != DRIVE_RAMDISK {
        bail!(
            "drive {drive}:\\ is not a fixed local or RAM disk (GetDriveTypeW={kind}); NVIDIA DXCache refuses removable/network drives"
        );
    }
    Ok(())
}

/// Default isolated NVIDIA DXCache directory under `<cache_dir>/nv-dxcache`.
pub fn default_dxcache_dir() -> Result<std::path::PathBuf> {
    Ok(larp_core::Config::load()?.cache_dir.join("nv-dxcache"))
}

/// Validates, checks drive type, ensures outside repo, creates on disk, and returns normalized `0x00199FFF` path.
pub fn prepare_dxcache_dir(path: &std::path::Path) -> Result<String> {
    let raw = path
        .to_str()
        .context("DXCache directory path is not valid Unicode")?;
    if raw.starts_with('%') {
        bail!(
            "NVIDIA's NvMemMapStoragex.dll requires a literal local drive path, not an unexpanded %ENVVAR%"
        );
    }
    let abs = std::path::absolute(path)
        .with_context(|| format!("resolving DXCache directory {}", path.display()))?;
    let abs_str = abs
        .to_str()
        .context("resolved DXCache directory path is not valid Unicode")?;
    let (normalized, drive) = normalize_dxcache_dir(abs_str)?;
    larp_core::ensure_outside_repo(std::path::Path::new(&normalized))?;
    check_fixed_drive(drive)?;
    std::fs::create_dir_all(&normalized)
        .with_context(|| format!("creating NVIDIA DXCache directory {normalized}"))?;
    Ok(normalized)
}

pub fn bytes_of(mb: u32) -> u32 {
    mb << 20
}

/// Capture the real executable before `LARP_HOST_NAME` masks it for mods.
pub fn own_name() -> String {
    std::env::current_exe()
        .ok()
        .and_then(|p| p.file_name().map(|n| n.to_string_lossy().into_owned()))
        .unwrap_or_else(|| "larp.exe".to_owned())
}

pub fn exe_names(own: Option<&str>, extra: &[String]) -> Vec<String> {
    let mut names: Vec<String> = Vec::new();
    let candidates = std::iter::once("larp.exe")
        .chain(own)
        .chain(extra.iter().map(String::as_str));
    for name in candidates {
        let name = name.rsplit(['\\', '/']).next().unwrap_or(name).trim();
        if name.is_empty() {
            continue;
        }
        let name = if name.to_ascii_lowercase().ends_with(".exe") {
            name.to_owned()
        } else {
            format!("{name}.exe")
        };
        if !names.iter().any(|n| n.eq_ignore_ascii_case(&name)) {
            names.push(name);
        }
    }
    names
}

/// NvAPI only promises the profile used at launch for a fully qualified path.
/// Its application key is a NUL-terminated NvAPI_UnicodeString, not a Win32 device path.
fn lookup_name(exe: &str) -> Result<String> {
    use std::path::{Component, Path, Prefix};

    let mut name = exe.replace('/', "\\");
    if name.starts_with(r"\\?\") && name.split('\\').any(|part| part.ends_with(['.', ' '])) {
        bail!("stripping the verbatim path prefix would change the executable name");
    }
    let path = Path::new(&name);
    match path.components().next() {
        Some(Component::Prefix(p)) if path.is_absolute() => match p.kind() {
            Prefix::VerbatimDisk(_) => name.replace_range(..4, ""),
            Prefix::VerbatimUNC(_, _) => name.replace_range(..8, r"\\"),
            Prefix::Disk(_) | Prefix::UNC(_, _) => (),
            _ => bail!("not a DOS or UNC executable path"),
        },
        Some(Component::Normal(_)) if !name.contains(['\\', ':']) => {
            if !name.to_ascii_lowercase().ends_with(".exe") {
                name.push_str(".exe");
            }
        }
        _ => bail!("use a full executable path or a bare executable name"),
    }
    if name.contains('\0') || name.encode_utf16().count() >= UNICODE_LEN {
        bail!("executable name does not fit the driver's {UNICODE_LEN}-unit NUL-terminated string");
    }
    Ok(name)
}

pub fn own_path() -> Result<String> {
    let path = std::env::current_exe()?;
    lookup_name(path.to_str().context("executable path is not valid Unicode")?)
}

fn status_names(own: &str, extra: &[String]) -> Result<Vec<String>> {
    let mut names = vec![lookup_name(own)?];
    for exe in extra {
        let name = lookup_name(exe)?;
        if !names.iter().any(|n| n.eq_ignore_ascii_case(&name)) {
            names.push(name);
        }
    }
    Ok(names)
}

type Session = *mut c_void;
type Handle = *mut c_void;

struct MatchedApp<H> {
    profile: H,
    name: String,
}

/// Keep the path's match even if the basename used by `install` is ambiguous.
fn effective_application<H: Copy + PartialEq>(
    exe: &str,
    mut find: impl FnMut(&str) -> Result<Option<MatchedApp<H>>>,
) -> Result<(Option<MatchedApp<H>>, bool)> {
    let effective = find(exe)?;
    let same_profile = exe.rsplit_once('\\').is_none_or(|(_, bare)| {
        find(bare).is_ok_and(|other| other.map(|a| a.profile) == effective.as_ref().map(|a| a.profile))
    });
    Ok((effective, same_profile))
}

struct Api {
    create_session: unsafe extern "C" fn(*mut Session) -> i32,
    destroy_session: unsafe extern "C" fn(Session) -> i32,
    load_settings: unsafe extern "C" fn(Session) -> i32,
    save_settings: unsafe extern "C" fn(Session) -> i32,
    find_profile: unsafe extern "C" fn(Session, *const u16, *mut Handle) -> i32,
    get_current_global_profile: unsafe extern "C" fn(Session, *mut Handle) -> i32,
    create_profile: unsafe extern "C" fn(Session, *mut Profile, *mut Handle) -> i32,
    delete_profile: unsafe extern "C" fn(Session, Handle) -> i32,
    create_application: unsafe extern "C" fn(Session, Handle, *mut Application) -> i32,
    find_application: unsafe extern "C" fn(Session, *const u16, *mut Handle, *mut Application) -> i32,
    set_setting: unsafe extern "C" fn(Session, Handle, *mut Setting) -> i32,
    get_setting: unsafe extern "C" fn(Session, Handle, u32, *mut Setting) -> i32,
    get_profile_info: unsafe extern "C" fn(Session, Handle, *mut Profile) -> i32,
}

impl Api {
    fn load() -> Result<Self> {
        use windows_sys::Win32::System::LibraryLoader::{
            GetProcAddress, LOAD_LIBRARY_SEARCH_SYSTEM32, LoadLibraryExW,
        };
        let name: Vec<u16> = "nvapi64.dll\0".encode_utf16().collect();
        let module = unsafe {
            LoadLibraryExW(
                name.as_ptr(),
                std::ptr::null_mut(),
                LOAD_LIBRARY_SEARCH_SYSTEM32,
            )
        };
        if module.is_null() {
            bail!("nvapi64.dll is not on this PC: no NVIDIA driver, nothing to do");
        }
        let query = unsafe { GetProcAddress(module, c"nvapi_QueryInterface".as_ptr().cast()) }
            .context("nvapi64.dll has no nvapi_QueryInterface")?;
        let query: unsafe extern "C" fn(u32) -> *mut c_void = unsafe { std::mem::transmute(query) };
        let get = |id: u32, what: &str| -> Result<*mut c_void> {
            let f = unsafe { query(id) };
            if f.is_null() {
                bail!("this NVIDIA driver does not give {what}")
            } else {
                Ok(f)
            }
        };
        let initialize = get(0x0150_E828, "NvAPI_Initialize")?;
        let status =
            unsafe { std::mem::transmute::<*mut c_void, unsafe extern "C" fn() -> i32>(initialize)() };
        if status != OK {
            bail!("NvAPI_Initialize failed ({status}): no NVIDIA card in use?");
        }
        Self::bind(get)
    }

    fn bind(get: impl Fn(u32, &str) -> Result<*mut c_void>) -> Result<Self> {
        unsafe {
            Ok(Self {
                create_session: std::mem::transmute::<*mut c_void, unsafe extern "C" fn(*mut Session) -> i32>(get(0x0694_D52E, "NvAPI_DRS_CreateSession")?),
                destroy_session: std::mem::transmute::<*mut c_void, unsafe extern "C" fn(Session) -> i32>(get(0xDAD9_CFF8, "NvAPI_DRS_DestroySession")?),
                load_settings: std::mem::transmute::<*mut c_void, unsafe extern "C" fn(Session) -> i32>(get(0x375D_BD6B, "NvAPI_DRS_LoadSettings")?),
                save_settings: std::mem::transmute::<*mut c_void, unsafe extern "C" fn(Session) -> i32>(get(0xFCBC_7E14, "NvAPI_DRS_SaveSettings")?),
                find_profile: std::mem::transmute::<*mut c_void, unsafe extern "C" fn(Session, *const u16, *mut Handle) -> i32>(get(0x7E4A_9A0B, "NvAPI_DRS_FindProfileByName")?),
                get_current_global_profile: std::mem::transmute::<*mut c_void, unsafe extern "C" fn(Session, *mut Handle) -> i32>(get(0x617B_FF9F, "NvAPI_DRS_GetCurrentGlobalProfile")?),
                create_profile: std::mem::transmute::<*mut c_void, unsafe extern "C" fn(Session, *mut Profile, *mut Handle) -> i32>(get(0xCC17_6068, "NvAPI_DRS_CreateProfile")?),
                delete_profile: std::mem::transmute::<*mut c_void, unsafe extern "C" fn(Session, Handle) -> i32>(get(0x1709_3206, "NvAPI_DRS_DeleteProfile")?),
                create_application: std::mem::transmute::<*mut c_void, unsafe extern "C" fn(Session, Handle, *mut Application) -> i32>(get(0x4347_A9DE, "NvAPI_DRS_CreateApplication")?),
                find_application: std::mem::transmute::<*mut c_void, unsafe extern "C" fn(Session, *const u16, *mut Handle, *mut Application) -> i32>(get(0xEEE5_66B2, "NvAPI_DRS_FindApplicationByName")?),
                set_setting: std::mem::transmute::<*mut c_void, unsafe extern "C" fn(Session, Handle, *mut Setting) -> i32>(get(0x577D_D202, "NvAPI_DRS_SetSetting")?),
                get_setting: std::mem::transmute::<*mut c_void, unsafe extern "C" fn(Session, Handle, u32, *mut Setting) -> i32>(get(0x73BF_8338, "NvAPI_DRS_GetSetting")?),
                get_profile_info: std::mem::transmute::<*mut c_void, unsafe extern "C" fn(Session, Handle, *mut Profile) -> i32>(get(0x61CD_6FD6, "NvAPI_DRS_GetProfileInfo")?),
            })
        }
    }
}

/// An open NvAPI DRS session.
///
/// NvAPI DRS stages profile, application, and setting mutations in memory.
/// [`Drs::save`] (`NvAPI_DRS_SaveSettings`) asks the driver to persist them.
/// Dropping the session discards any changes that have not been persisted.
struct Drs {
    api: Api,
    session: Session,
}

impl Drs {
    fn open() -> Result<Self> {
        let api = Api::load()?;
        let mut session: Session = std::ptr::null_mut();
        let status = unsafe { (api.create_session)(&mut session) };
        if status != OK {
            bail!("NvAPI_DRS_CreateSession failed ({status})");
        }
        let drs = Self { api, session };
        let status = unsafe { (drs.api.load_settings)(drs.session) };
        if status != OK {
            bail!("NvAPI_DRS_LoadSettings failed ({status})");
        }
        Ok(drs)
    }

    fn find_profile(&self, name: &str) -> Result<Option<Handle>> {
        let name = unicode(name);
        let mut handle: Handle = std::ptr::null_mut();
        match unsafe { (self.api.find_profile)(self.session, name.as_ptr(), &mut handle) } {
            OK => Ok(Some(handle)),
            PROFILE_NOT_FOUND => Ok(None),
            status => bail!("NvAPI_DRS_FindProfileByName failed ({status})"),
        }
    }

    fn global_profile(&self) -> Result<Handle> {
        let mut handle: Handle = std::ptr::null_mut();
        // SAFETY: `self.session` is live and loaded, and `handle` is a valid out-pointer.
        match unsafe { (self.api.get_current_global_profile)(self.session, &mut handle) } {
            OK => Ok(handle),
            status => bail!("NvAPI_DRS_GetCurrentGlobalProfile failed ({status})"),
        }
    }

    fn application(&self, exe: &str) -> Result<Option<MatchedApp<Handle>>> {
        let name = unicode(exe);
        let mut handle: Handle = std::ptr::null_mut();
        let mut app = zeroed::<Application>();
        app.version = version::<Application>(1);
        match unsafe { (self.api.find_application)(self.session, name.as_ptr(), &mut handle, &mut *app) } {
            OK => Ok(Some(MatchedApp { profile: handle, name: from_unicode(&app.app_name) })),
            EXECUTABLE_NOT_FOUND => Ok(None),
            status => bail!("NvAPI_DRS_FindApplicationByName({exe}) failed ({status})"),
        }
    }

    fn profile_name(&self, handle: Handle) -> Result<String> {
        let mut info = zeroed::<Profile>();
        info.version = version::<Profile>(1);
        let status = unsafe { (self.api.get_profile_info)(self.session, handle, &mut *info) };
        if status != OK {
            bail!("NvAPI_DRS_GetProfileInfo failed ({status})");
        }
        Ok(from_unicode(&info.name))
    }

    fn get_setting(
        &self,
        profile: Handle,
        id: u32,
        expected_kind: u32,
        what: &str,
    ) -> Result<Option<Box<Setting>>> {
        let mut setting = zeroed::<Setting>();
        setting.version = version::<Setting>(1);
        // SAFETY: `self.session` is live, `profile` is a valid handle from this session, and `setting` is zeroed with version 1 set.
        match unsafe { (self.api.get_setting)(self.session, profile, id, &mut *setting) } {
            OK => {
                if setting.kind != expected_kind {
                    bail!(
                        "NVIDIA setting {what} (0x{id:08X}) has unexpected type {} (expected {expected_kind})",
                        setting.kind
                    );
                }
                Ok(Some(setting))
            }
            SETTING_NOT_FOUND => Ok(None),
            status => bail!("NvAPI_DRS_GetSetting({what}) failed ({status})"),
        }
    }

    fn get_dword(&self, profile: Handle, id: u32, what: &str) -> Result<Option<u32>> {
        Ok(self
            .get_setting(profile, id, NVDRS_DWORD_TYPE, what)?
            .map(|s| u32::from_le_bytes(s.current[..4].try_into().expect("4 bytes"))))
    }

    fn set_dword(&self, profile: Handle, id: u32, value: u32) -> Result<()> {
        let mut setting = zeroed::<Setting>();
        setting.version = version::<Setting>(1);
        setting.id = id;
        setting.kind = NVDRS_DWORD_TYPE;
        setting.current[..4].copy_from_slice(&value.to_le_bytes());
        let status = unsafe { (self.api.set_setting)(self.session, profile, &mut *setting) };
        if status != OK {
            return Err(write_failed("NvAPI_DRS_SetSetting", status));
        }
        Ok(())
    }

    fn get_wstring(&self, profile: Handle, id: u32, what: &str) -> Result<Option<String>> {
        Ok(self
            .get_setting(profile, id, NVDRS_WSTRING_TYPE, what)?
            .and_then(|s| decode_wstring(&s.current)))
    }

    fn set_wstring(&self, profile: Handle, id: u32, value: &str) -> Result<()> {
        let mut setting = zeroed::<Setting>();
        setting.version = version::<Setting>(1);
        setting.id = id;
        setting.kind = NVDRS_WSTRING_TYPE;
        encode_wstring(value, &mut setting.current)?;
        // SAFETY: `self.session` is live, `profile` is a valid handle from this session, and `setting` has version 1, `NVDRS_WSTRING_TYPE`, and a NUL-terminated UTF-16 value.
        let status = unsafe { (self.api.set_setting)(self.session, profile, &mut *setting) };
        if status != OK {
            return Err(write_failed("NvAPI_DRS_SetSetting", status));
        }
        Ok(())
    }

    fn heap(&self, profile: Handle) -> Result<Option<u32>> {
        self.get_dword(profile, SHADER_HEAP_SETTING, "shader heap")
    }

    fn set_heap(&self, profile: Handle, bytes: u32) -> Result<()> {
        self.set_dword(profile, SHADER_HEAP_SETTING, bytes)
    }

    fn dxcache_dir(&self, profile: Handle) -> Result<Option<String>> {
        self.get_wstring(
            profile,
            SHADER_DISK_CACHE_PATH_SETTING,
            "shader disk cache directory",
        )
    }

    fn set_dxcache_dir(&self, profile: Handle, dir: &str) -> Result<()> {
        self.set_wstring(profile, SHADER_DISK_CACHE_PATH_SETTING, dir)
    }

    fn dxcache_cap(&self, profile: Handle) -> Result<Option<u32>> {
        self.get_dword(
            profile,
            SHADER_DISK_CACHE_MAX_SIZE_SETTING,
            "shader disk cache cap",
        )
    }

    fn set_dxcache_cap(&self, profile: Handle, mb: u32) -> Result<()> {
        self.set_dword(profile, SHADER_DISK_CACHE_MAX_SIZE_SETTING, mb)
    }

    fn create_profile(&self, name: &str) -> Result<Handle> {
        let mut profile = zeroed::<Profile>();
        profile.version = version::<Profile>(1);
        profile.name = *unicode(name);
        let mut handle: Handle = std::ptr::null_mut();
        let status = unsafe { (self.api.create_profile)(self.session, &mut *profile, &mut handle) };
        if status != OK {
            return Err(write_failed("NvAPI_DRS_CreateProfile", status));
        }
        Ok(handle)
    }

    fn add_app(&self, profile: Handle, exe: &str) -> Result<()> {
        let mut app = zeroed::<Application>();
        app.version = version::<Application>(1);
        app.app_name = *unicode(exe);
        app.friendly_name = *unicode(exe);
        let status = unsafe { (self.api.create_application)(self.session, profile, &mut *app) };
        if status != OK {
            let call = format!("NvAPI_DRS_CreateApplication({exe})");
            return Err(write_failed(&call, status));
        }
        Ok(())
    }

    fn delete_profile(&self, profile: Handle) -> Result<()> {
        let status = unsafe { (self.api.delete_profile)(self.session, profile) };
        if status != OK {
            return Err(write_failed("NvAPI_DRS_DeleteProfile", status));
        }
        Ok(())
    }

    fn save(&self) -> Result<()> {
        match unsafe { (self.api.save_settings)(self.session) } {
            OK => Ok(()),
            status => Err(write_failed("NvAPI_DRS_SaveSettings", status)),
        }
    }
}

impl Drop for Drs {
    fn drop(&mut self) {
        unsafe { (self.api.destroy_session)(self.session) };
    }
}

trait DrsBackend {
    type ProfileHandle: Copy + PartialEq;

    fn find_profile(&self, name: &str) -> Result<Option<Self::ProfileHandle>>;
    fn create_profile(&mut self, name: &str) -> Result<Self::ProfileHandle>;
    fn application(&self, exe: &str) -> Result<Option<MatchedApp<Self::ProfileHandle>>>;
    fn profile_name(&self, profile: Self::ProfileHandle) -> Result<String>;
    fn heap(&self, profile: Self::ProfileHandle) -> Result<Option<u32>>;
    fn dxcache_dir(&self, profile: Self::ProfileHandle) -> Result<Option<String>>;
    fn profile_of(&self, exe: &str) -> Result<Option<(Self::ProfileHandle, String)>> {
        self.application(exe)?
            .map(|app| Ok((app.profile, self.profile_name(app.profile)?)))
            .transpose()
    }
    fn add_app(&mut self, profile: Self::ProfileHandle, exe: &str) -> Result<()>;
    fn set_heap(&mut self, profile: Self::ProfileHandle, bytes: u32) -> Result<()>;
    fn set_dxcache_dir(&mut self, profile: Self::ProfileHandle, dir: &str) -> Result<()>;
    fn set_dxcache_cap(&mut self, profile: Self::ProfileHandle, mb: u32) -> Result<()>;
    fn dxcache_cap(&self, profile: Self::ProfileHandle) -> Result<Option<u32>>;
    fn global_dxcache_cap(&self) -> Result<Option<u32>>;
    fn save(&mut self) -> Result<()>;
}

impl DrsBackend for Drs {
    type ProfileHandle = Handle;

    fn find_profile(&self, name: &str) -> Result<Option<Handle>> {
        Drs::find_profile(self, name)
    }

    fn create_profile(&mut self, name: &str) -> Result<Handle> {
        Drs::create_profile(self, name)
    }

    fn application(&self, exe: &str) -> Result<Option<MatchedApp<Handle>>> {
        Drs::application(self, exe)
    }

    fn profile_name(&self, profile: Handle) -> Result<String> {
        Drs::profile_name(self, profile)
    }

    fn heap(&self, profile: Handle) -> Result<Option<u32>> {
        Drs::heap(self, profile)
    }

    fn dxcache_dir(&self, profile: Handle) -> Result<Option<String>> {
        Drs::dxcache_dir(self, profile)
    }

    fn add_app(&mut self, profile: Handle, exe: &str) -> Result<()> {
        Drs::add_app(self, profile, exe)
    }

    fn set_heap(&mut self, profile: Handle, bytes: u32) -> Result<()> {
        Drs::set_heap(self, profile, bytes)
    }

    fn set_dxcache_dir(&mut self, profile: Handle, dir: &str) -> Result<()> {
        Drs::set_dxcache_dir(self, profile, dir)
    }

    fn set_dxcache_cap(&mut self, profile: Handle, mb: u32) -> Result<()> {
        Drs::set_dxcache_cap(self, profile, mb)
    }

    fn dxcache_cap(&self, profile: Handle) -> Result<Option<u32>> {
        Drs::dxcache_cap(self, profile)
    }

    fn global_dxcache_cap(&self) -> Result<Option<u32>> {
        Drs::dxcache_cap(self, Drs::global_profile(self)?)
    }

    fn save(&mut self) -> Result<()> {
        Drs::save(self)
    }
}

fn apply_options<B: DrsBackend>(
    drs: &mut B,
    profile: B::ProfileHandle,
    opts: &InstallOptions,
) -> Result<()> {
    if let Some(mb) = opts.heap_mb {
        drs.set_heap(profile, bytes_of(mb))?;
    }
    if let Some(ref dir) = opts.dxcache_dir {
        drs.set_dxcache_dir(profile, dir)?;
    }
    if let Some(mb) = opts.dxcache_mb {
        drs.set_dxcache_cap(profile, mb)?;
    }
    Ok(())
}

/// Bytes to MiB, rounded to nearest, so a heap the driver reports at a size
/// that is not a whole MiB shows the closest MiB instead of a truncated one.
fn heap_mib(bytes: u32) -> u32 {
    // u32 bytes + half a MiB cannot overflow u64; the result fits u32.
    // Nearest-rounding can move a non-MiB-granular size across a whole MiB
    // (1023.5 -> 1024); driver DRS sizes are MiB-granular in practice, so
    // this is informational only.
    (((bytes as u64) + (1 << 19)) >> 20) as u32
}

fn describe(value: Option<u32>) -> String {
    match value {
        Some(bytes) if bytes % (1 << 20) == 0 => {
            format!("{} MiB (0x{bytes:08X})", bytes >> 20)
        }
        Some(bytes) => {
            // 2 decimals, trailing zeros trimmed: a driver value one byte off
            // a round MiB shows "1.75", not 17 digits of f64 noise.
            let mib = bytes as f64 / (1u64 << 20) as f64;
            let text = format!("{mib:.2}")
                .trim_end_matches('0')
                .trim_end_matches('.')
                .to_owned();
            format!("{text} MiB (0x{bytes:08X})")
        }
        None => "not set (the driver's 512 MiB)".to_owned(),
    }
}

fn describe_dxcache_dir(value: Option<&str>) -> String {
    match value {
        Some(dir) => format!("\"{dir}\""),
        None => "not set (driver default)".to_owned(),
    }
}

fn describe_dxcache_cap(value: Option<u32>, is_global: bool) -> String {
    match value {
        None if is_global => "not set (driver default)".to_owned(),
        None => "not set (inherits global/driver default)".to_owned(),
        Some(SHADER_DISK_CACHE_UNLIMITED) => "Unlimited (0xFFFFFFFF)".to_owned(),
        Some(0) => "Disabled (0 MiB)".to_owned(),
        Some(mb) => format!("{mb} MiB (0x{mb:08X})"),
    }
}

enum HeapReport {
    Startup,
    Status,
}

fn report_heap(drs: &impl DrsBackend, exe: &str, report: HeapReport) -> Result<(Option<u32>, bool)> {
    let (app, same_profile) = effective_application(exe, |key| drs.application(key))?;
    // A basename status row may be used to verify --mb, but never for a different profile.
    let label = match report {
        HeapReport::Startup => "nvidia         effective application",
        HeapReport::Status if same_profile => exe.rsplit('\\').next().unwrap_or(exe),
        HeapReport::Status => exe,
    };
    let bytes = if let Some(app) = app {
        let name = drs.profile_name(app.profile)?;
        let bytes = drs.heap(app.profile)?;
        let dxcache = drs
            .dxcache_dir(app.profile)
            .and_then(|dir| Ok((dir, drs.dxcache_cap(app.profile)?)));
        let dxcache = match dxcache {
            Ok((dir, cap)) => format!(
                ", dxcache dir {}, dxcache cap {}",
                describe_dxcache_dir(dir.as_deref()),
                describe_dxcache_cap(cap, false),
            ),
            Err(error) if matches!(report, HeapReport::Startup) => {
                eprintln!("{label}: could not read DXCache settings ({error:#})");
                String::new()
            }
            Err(error) => return Err(error),
        };
        println!(
            "{label}: profile \"{name}\", matched application \"{}\" (lookup \"{exe}\"), shader heap {}{dxcache}",
            app.name,
            describe(bytes),
        );
        bytes
    } else {
        println!(
            "{label}: in no profile, shader heap not set (the driver's 512 MiB), dxcache dir not set (driver default); lookup \"{exe}\""
        );
        None
    };
    if !same_profile {
        eprintln!("{label}: the basename lookup did not identify the same profile. `nv-profile --mb` uses basenames; check the application's path in NVIDIA Profile Inspector instead.");
    }
    Ok((bytes.map(heap_mib), same_profile))
}

pub fn status(extra: &[String]) -> Result<()> {
    let names = status_names(&own_path()?, extra)?;
    let drs = Drs::open()?;
    let global = report_global_dxcache(&drs);
    if let Err(error) = &global {
        println!("global NVIDIA shader disk cache: could not be read ({error})");
    }
    let applications = report_each(
        &names,
        |exe| report_heap(&drs, exe, HeapReport::Status).map(drop),
        |row| println!("{row}"),
    );
    global.and(applications)
}

fn report_global_dxcache(drs: &Drs) -> Result<()> {
    let global = drs.global_profile()?;
    let cap = drs.dxcache_cap(global)?;
    let dir = drs.dxcache_dir(global)?;
    if let Some(dir) = dir {
        println!(
            "global NVIDIA shader disk cache: cap {}, dir \"{dir}\"",
            describe_dxcache_cap(cap, true)
        );
    } else {
        println!(
            "global NVIDIA shader disk cache: cap {}",
            describe_dxcache_cap(cap, true)
        );
    }
    Ok(())
}

/// Runs `report` for every exe of `larp nv-profile --status`. A query that
/// fails for one exe becomes that exe's row and the loop moves on, so the
/// driver refusing one answer does not hide the exes after it. The command
/// still fails if any query failed, so scripts keep a non-zero exit.
fn report_each(
    exes: &[String],
    mut report: impl FnMut(&str) -> Result<()>,
    mut emit: impl FnMut(&str),
) -> Result<()> {
    let mut failed = 0usize;
    for exe in exes {
        if let Err(problem) = report(exe) {
            failed += 1;
            emit(&format!("{exe}: could not be read ({problem})"));
        }
    }
    if failed > 0 {
        bail!("{failed} of {} profile queries failed", exes.len());
    }
    Ok(())
}

/// Effective heap in MiB (unset means driver default), and whether a basename write targets it.
/// An unavailable driver or failed lookup is unknown, not the 512 MiB default.
pub fn startup_heap(exe: Result<String>) -> Option<(Option<u32>, bool)> {
    let drs = Drs::open().ok()?;
    startup_heap_with(&drs, exe)
}

fn startup_heap_with(drs: &impl DrsBackend, exe: Result<String>) -> Option<(Option<u32>, bool)> {
    match exe.and_then(|key| report_heap(drs, &key, HeapReport::Startup)) {
        Ok(read) => Some(read),
        Err(error) => {
            eprintln!("nvidia         effective shader heap unknown: {error}");
            None
        }
    }
}

/// Settings to apply to `PROFILE` and its associated executables.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct InstallOptions {
    pub heap_mb: Option<u32>,
    pub dxcache_dir: Option<String>,
    pub dxcache_mb: Option<u32>,
    pub allow_existing_profile: bool,
}

fn validate_install_options(opts: &InstallOptions) -> Result<()> {
    if opts.heap_mb.is_none() && opts.dxcache_dir.is_none() && opts.dxcache_mb.is_none() {
        bail!("nothing to configure: specify at least one of --mb, --isolate-dxcache, --dxcache-dir, or --dxcache-mb");
    }
    if let Some(mb) = opts.heap_mb && !SIZES_MB.contains(&mb) {
        bail!("--mb {mb}: use 1024 or 2048");
    }
    if let Some(ref dir) = opts.dxcache_dir {
        normalize_dxcache_dir(dir)?;
    }
    if let Some(mb) = opts.dxcache_mb
        && mb != SHADER_DISK_CACHE_UNLIMITED
        && !(MIN_DXCACHE_MB..=MAX_DXCACHE_MB).contains(&mb)
    {
        bail!("--dxcache-mb {mb}: use {MIN_DXCACHE_MB}..={MAX_DXCACHE_MB} or `unlimited`");
    }
    Ok(())
}

/// Applies `opts` to [`PROFILE`] and registers `exes` using `drs`.
///
/// NvAPI DRS stages all profile, application, and setting mutations in memory
/// until [`DrsBackend::save`] (`NvAPI_DRS_SaveSettings`) succeeds; any `Err`
/// from pre-flight checks, `create_profile`, `set_*`, or `add_app` aborts
/// before `save()`. Save errors propagate and the session is discarded. Advisory
/// queries after a successful save are best effort.
fn install_with<B: DrsBackend>(
    drs: &mut B,
    opts: &InstallOptions,
    exes: &[String],
) -> Result<()> {
    validate_install_options(opts)?;

    enum TargetAction<H> {
        AlreadyInOurs,
        Foreign { handle: H, name: String },
        Unassigned,
    }

    // Pre-flight inspect every executable before creating or mutating any profile.
    let mut targets = Vec::with_capacity(exes.len());
    for exe in exes {
        let action = match drs.profile_of(exe)? {
            Some((_, name)) if name == PROFILE => TargetAction::AlreadyInOurs,
            Some((handle, name)) => {
                if !opts.allow_existing_profile {
                    bail!(
                        "{exe} already belongs to existing NVIDIA profile \"{name}\"; refusing to modify a non-LARP profile because changes can affect other applications sharing it and `larp nv-profile --remove` will not undo them. Pass `--allow-existing-profile` to opt in, or reassign the executable in NVIDIA Profile Inspector."
                    );
                }
                TargetAction::Foreign { handle, name }
            }
            None => TargetAction::Unassigned,
        };
        targets.push((exe.as_str(), action));
    }

    let ours = match drs.find_profile(PROFILE)? {
        Some(handle) => handle,
        None => drs.create_profile(PROFILE)?,
    };
    apply_options(drs, ours, opts)?;
    for (exe, action) in targets {
        match action {
            TargetAction::AlreadyInOurs => println!("{exe}: already in \"{PROFILE}\""),
            TargetAction::Foreign { handle, name } => {
                apply_options(drs, handle, opts)?;
                println!(
                    "warning: {exe}: applied settings to existing non-LARP profile \"{name}\" because `--allow-existing-profile` was set (`larp nv-profile --remove` will not undo changes to \"{name}\")"
                );
            }
            TargetAction::Unassigned => {
                drs.add_app(ours, exe)?;
                println!("{exe}: added to \"{PROFILE}\"");
            }
        }
    }
    drs.save()?;
    let mut parts = Vec::new();
    if let Some(mb) = opts.heap_mb {
        parts.push(format!("shader heap {mb} MiB"));
    }
    if let Some(ref dir) = opts.dxcache_dir {
        parts.push(format!("DXCache dir \"{dir}\""));
    }
    if let Some(mb) = opts.dxcache_mb {
        parts.push(format!("DXCache cap {}", describe_dxcache_cap(Some(mb), false)));
    }
    println!(
        "{} set. Start the game again for changes to apply; `larp nv-profile --remove` takes \"{PROFILE}\" away.",
        parts.join(", ")
    );
    if opts.dxcache_dir.is_some() && opts.dxcache_mb.is_none() {
        let effective_cap = drs
            .dxcache_cap(ours)
            .context("LARP profile cap")
            .and_then(|cap| match cap {
                Some(_) => Ok(cap),
                None => drs.global_dxcache_cap().context("global cap"),
            });
        match effective_cap {
            Ok(Some(mb)) if mb < 10240 => println!(
                "tip: effective DXCache cap is {mb} MiB (< 10240 MiB); consider adding `--dxcache-mb 16384` or `--dxcache-mb unlimited` to prevent eviction"
            ),
            Err(error) => eprintln!(
                "warning: could not read the effective DXCache cap after saving NVIDIA profile settings ({error:#})"
            ),
            _ => {}
        }
    }
    Ok(())
}

pub fn install(opts: &InstallOptions, exes: &[String]) -> Result<()> {
    validate_install_options(opts)?;
    let mut drs = Drs::open()?;
    install_with(&mut drs, opts, exes)
}

pub fn remove() -> Result<()> {
    let drs = Drs::open()?;
    match drs.find_profile(PROFILE)? {
        Some(handle) => {
            drs.delete_profile(handle)?;
            drs.save()?;
            println!(
                "removed the profile \"{PROFILE}\"; the driver's own settings apply again"
            );
        }
        None => println!("there is no profile \"{PROFILE}\": nothing to remove"),
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn global_cap_uses_current_global_profile_instead_of_base() -> Result<()> {
        unsafe extern "C" fn current_global(_: Session, profile: *mut Handle) -> i32 {
            unsafe { *profile = std::ptr::without_provenance_mut(1) };
            OK
        }
        unsafe extern "C" fn base(_: Session, profile: *mut Handle) -> i32 {
            unsafe { *profile = std::ptr::without_provenance_mut(2) };
            OK
        }
        unsafe extern "C" fn find(_: Session, _: *const u16, _: *mut Handle) -> i32 {
            PROFILE_NOT_FOUND
        }
        unsafe extern "C" fn cap(_: Session, profile: Handle, id: u32, setting: *mut Setting) -> i32 {
            let mb: u32 = match (profile.addr(), id) {
                (1, SHADER_DISK_CACHE_MAX_SIZE_SETTING) => 8192,
                (2, SHADER_DISK_CACHE_MAX_SIZE_SETTING) => 4096,
                _ => return SETTING_NOT_FOUND,
            };
            let setting = unsafe { &mut *setting };
            setting.kind = NVDRS_DWORD_TYPE;
            setting.current[..4].copy_from_slice(&mb.to_le_bytes());
            OK
        }
        unsafe extern "C" fn destroy(_: Session) -> i32 {
            OK
        }
        // Only the profile queries and session teardown are exercised by this fixture.
        extern "C" fn unused() -> ! {
            std::process::abort()
        }

        let api = Api::bind(|id, _| {
            Ok(match id {
                0x617B_FF9F => current_global as *mut c_void,
                0xDA84_66A0 => base as *mut c_void,
                0x7E4A_9A0B => find as *mut c_void,
                0x73BF_8338 => cap as *mut c_void,
                0xDAD9_CFF8 => destroy as *mut c_void,
                _ => unused as *mut c_void,
            })
        })?;
        let drs = Drs { api, session: std::ptr::null_mut() };
        assert_eq!(drs.global_dxcache_cap()?, Some(8192));
        Ok(())
    }

    #[test]
    fn permission_errors_on_save_suggest_elevation() {
        for status in [INVALID_USER_PRIVILEGE, ACCESS_DENIED] {
            let error = write_failed("NvAPI_DRS_SaveSettings", status).to_string();
            assert!(error.contains("administrator prompt"));
            assert!(error.contains(&status.to_string()));
        }
    }

    #[test]
    fn status_distinguishes_two_installations_from_the_bare_name() {
        let own = r"C:\Games\larp.exe";
        let extra = [r"D:\Games\larp.exe".to_owned(), "larp.exe".to_owned()];
        assert_eq!(status_names(own, &extra).unwrap(), [own, r"D:\Games\larp.exe", "larp.exe"]);
        assert_eq!(exe_names(Some(own), &extra), ["larp.exe"]); // --mb still registers basenames
    }

    #[test]
    fn driver_keys_use_dos_and_unc_paths_without_verbatim_prefixes() {
        for (input, expected) in [
            (r"\\?\C:\Games ü\larp.exe", r"C:\Games ü\larp.exe"),
            ("C:/Games ü/larp.exe", r"C:\Games ü\larp.exe"),
            (r"\\?\UNC\server\share\larp.exe", r"\\server\share\larp.exe"),
            ("//server/share/larp.exe", r"\\server\share\larp.exe"),
            ("runner", "runner.exe"),
        ] {
            assert_eq!(lookup_name(input).unwrap(), expected);
        }
        for invalid in [r"C:larp.exe", r"\Games\larp.exe", r"\\.\pipe\larp", r"\\?\GLOBALROOT\Device\larp", r"\\?\C:\Games.\larp.exe", "foo\0bar.exe"] {
            assert!(lookup_name(invalid).is_err(), "{invalid:?}");
        }
    }

    #[test]
    fn a_driver_key_needs_room_for_its_utf16_terminator() {
        let fits = format!("C:\\{}🦀.exe", "a".repeat(2038)); // 2047 UTF-16 units
        assert_eq!(lookup_name(&fits).unwrap(), fits);
        assert!(lookup_name(&format!("{fits}x")).is_err());
    }

    #[test]
    fn describe_keeps_whole_mib_reports_byte_identical() {
        // The only values `larp nv-profile` itself writes (SIZES_MB).
        assert_eq!(describe(Some(1024 << 20)), "1024 MiB (0x40000000)");
        assert_eq!(describe(Some(2048 << 20)), "2048 MiB (0x80000000)");
        assert_eq!(describe(None), "not set (the driver's 512 MiB)");
    }

    #[test]
    fn describe_shows_a_fractional_heap_exactly() {
        // 1_835_008 = 0x1C0000 = 1.75 MiB exactly. Pre-fix this truncated to
        // "1 MiB (0x001C0000)"; the driver's real size must not be understated.
        assert_eq!(describe(Some(1_835_008)), "1.75 MiB (0x001C0000)");
        // One byte off: capped at 2 decimals, not 17 digits of f64 noise.
        assert_eq!(describe(Some(1_835_009)), "1.75 MiB (0x001C0001)");
        // The startup advisor's value rounds to nearest MiB, not truncates.
        assert_eq!(heap_mib(1_835_008), 2);
        assert_eq!(heap_mib(1024 << 20), 1024);
        assert_eq!(heap_mib(2048 << 20), 2048);
    }

    #[test]
    fn the_effective_match_is_not_replaced_by_the_install_targets_match() {
        let path = r"C:\Games\larp.exe";
        let app = |id, name: &str| MatchedApp { profile: id, name: name.to_owned() };
        for (actual, bare, same) in [(1, 2, false), (2, 1, false), (1, 1, true), (0, 1, false), (1, 0, false), (0, 0, true)] {
            let (found, can_install) = effective_application(path, |key| {
                let id = if key == path { actual } else { assert_eq!(key, "larp.exe"); bare };
                Ok((id != 0).then(|| app(id, key)))
            }).unwrap();
            assert_eq!(found.as_ref().map(|a| a.name.as_str()), (actual != 0).then_some(path));
            assert_eq!(can_install, same);
        }
        let (found, can_install) = effective_application(path, |key| {
            if key == path { Ok(Some(app(1, path))) } else { bail!("ambiguous basename") }
        }).unwrap();
        assert_eq!(found.unwrap().name, path);
        assert!(!can_install);
        assert!(effective_application::<usize>(path, |_| bail!("effective lookup failed")).is_err());
    }

    #[test]
    fn a_refused_write_asks_for_an_administrator_prompt() {
        let refused = write_failed("NvAPI_DRS_SetSetting", INVALID_USER_PRIVILEGE).to_string();
        assert!(refused.contains("administrator prompt"), "{refused}");
        assert!(refused.starts_with("NvAPI_DRS_SetSetting"), "{refused}");
        let other = write_failed("NvAPI_DRS_SetSetting", SETTING_NOT_FOUND).to_string();
        assert_eq!(other, "NvAPI_DRS_SetSetting failed (-160)");
    }

    #[test]
    fn wstring_encoding_round_trips_and_checks_bounds() {
        let mut buf = [0xAAu8; 4100];
        let sample = r"C:\Cache ü\nv-dxcache-🦀";
        encode_wstring(sample, &mut buf).unwrap();
        assert_eq!(decode_wstring(&buf).as_deref(), Some(sample));

        encode_wstring("", &mut buf).unwrap();
        assert_eq!(decode_wstring(&buf), None);

        assert!(encode_wstring("a\0b", &mut buf).is_err());
        let exact = "a".repeat(UNICODE_LEN - 1);
        assert!(encode_wstring(&exact, &mut buf).is_ok());
        assert_eq!(decode_wstring(&buf).as_deref(), Some(exact.as_str()));
        let too_long = "a".repeat(UNICODE_LEN);
        assert!(encode_wstring(&too_long, &mut buf).is_err());
    }

    #[test]
    fn dxcache_dir_normalizes_local_drive_paths_and_rejects_invalid_ones() {
        for (input, expected, drive) in [
            (r"C:\larp-cache\nv-dxcache", r"C:\larp-cache\nv-dxcache", 'C'),
            ("d:/Games ü/nv-dxcache/", r"D:\Games ü\nv-dxcache", 'D'),
            (r"\\?\c:\larp\nv-dxcache\", r"C:\larp\nv-dxcache", 'C'),
        ] {
            let (norm, drv) = normalize_dxcache_dir(input).unwrap();
            assert_eq!(norm, expected);
            assert_eq!(drv, drive);
        }

        for invalid in [
            "",
            "relative\\nv-dxcache",
            r"%LOCALAPPDATA%\larp\nv-dxcache",
            r"\\server\share\nv-dxcache",
            r"\\?\UNC\server\share\nv-dxcache",
            r"\\.\pipe\nv-dxcache",
            r"C:\",
            r"D:/",
            r"C:rel\nv-dxcache",
            r"\root-rel\nv-dxcache",
            r"C:\foo\..\bar",
            r"\\?\C:\foo.\bar",
            r"\\?\C:\foo \bar",
            "C:\\foo\0bar",
        ] {
            assert!(normalize_dxcache_dir(invalid).is_err(), "{invalid:?}");
        }

        let max_len = format!(r"C:\{}", "a".repeat(MAX_DXCACHE_DIR_UTF16 - 3));
        assert_eq!(max_len.encode_utf16().count(), MAX_DXCACHE_DIR_UTF16);
        assert!(normalize_dxcache_dir(&max_len).is_ok());
        assert!(normalize_dxcache_dir(&format!("{max_len}x")).is_err());

        let surrogate_over = format!(r"C:\{}🦀", "a".repeat(MAX_DXCACHE_DIR_UTF16 - 4));
        assert_eq!(surrogate_over.encode_utf16().count(), MAX_DXCACHE_DIR_UTF16 + 1);
        assert!(normalize_dxcache_dir(&surrogate_over).is_err());
    }

    #[test]
    fn dxcache_mb_parser_accepts_unlimited_and_bounded_values() {
        assert_eq!(parse_dxcache_mb("unlimited").unwrap(), SHADER_DISK_CACHE_UNLIMITED);
        assert_eq!(parse_dxcache_mb("  UNLIMITED ").unwrap(), SHADER_DISK_CACHE_UNLIMITED);
        assert_eq!(parse_dxcache_mb("4096").unwrap(), 4096);
        assert_eq!(parse_dxcache_mb("16384").unwrap(), 16384);
        assert_eq!(parse_dxcache_mb("1048576").unwrap(), 1_048_576);
        for invalid in ["", "0", "1024", "4095", "1048577", "-1", "abc"] {
            assert!(parse_dxcache_mb(invalid).is_err(), "{invalid:?}");
        }
    }

    #[test]
    fn dxcache_descriptions_cover_unset_finite_zero_and_unlimited() {
        assert_eq!(describe_dxcache_dir(None), "not set (driver default)");
        assert_eq!(describe_dxcache_dir(Some(r"C:\nv-dxcache")), "\"C:\\nv-dxcache\"");
        assert_eq!(describe_dxcache_cap(None, true), "not set (driver default)");
        assert_eq!(describe_dxcache_cap(None, false), "not set (inherits global/driver default)");
        assert_eq!(describe_dxcache_cap(Some(0), true), "Disabled (0 MiB)");
        assert_eq!(describe_dxcache_cap(Some(16384), false), "16384 MiB (0x00004000)");
        assert_eq!(describe_dxcache_cap(Some(SHADER_DISK_CACHE_UNLIMITED), true), "Unlimited (0xFFFFFFFF)");
    }

    #[derive(Debug, Default, Clone, PartialEq, Eq)]
    struct FakeProfile {
        name: String,
        apps: Vec<String>,
        heap_bytes: Option<u32>,
        dxcache_dir: Option<String>,
        dxcache_cap: Option<u32>,
    }

    #[derive(Debug, Default, Clone, PartialEq, Eq)]
    struct FakeStore {
        profiles: Vec<FakeProfile>,
    }

    #[derive(Debug, Clone, Copy, PartialEq, Eq)]
    enum FailWrite {
        SetDxcacheDirOn(&'static str),
        SetDxcacheCapOn(&'static str),
        Save,
    }

    #[derive(Debug, Clone, Copy, PartialEq, Eq)]
    enum FailRead {
        Directory,
        ProfileCap,
        GlobalCap,
    }

    struct FakeDrs {
        persisted: FakeStore,
        staged: FakeStore,
        global_cap: Option<u32>,
        saved: bool,
        save_calls: usize,
        mutations: usize,
        fail_on: Option<FailWrite>,
        fail_read: Option<FailRead>,
    }

    impl FakeDrs {
        fn new(profiles: Vec<FakeProfile>) -> Self {
            let store = FakeStore { profiles };
            Self {
                persisted: store.clone(),
                staged: store,
                global_cap: None,
                saved: false,
                save_calls: 0,
                mutations: 0,
                fail_on: None,
                fail_read: None,
            }
        }

        fn persisted_profile(&self, name: &str) -> Option<&FakeProfile> {
            self.persisted.profiles.iter().find(|p| p.name == name)
        }

        fn staged_profile(&self, name: &str) -> Option<&FakeProfile> {
            self.staged.profiles.iter().find(|p| p.name == name)
        }
    }

    impl DrsBackend for FakeDrs {
        type ProfileHandle = usize;

        fn find_profile(&self, name: &str) -> Result<Option<usize>> {
            Ok(self.staged.profiles.iter().position(|p| p.name == name))
        }

        fn create_profile(&mut self, name: &str) -> Result<usize> {
            self.mutations += 1;
            let idx = self.staged.profiles.len();
            self.staged.profiles.push(FakeProfile {
                name: name.to_owned(),
                ..FakeProfile::default()
            });
            Ok(idx)
        }

        fn application(&self, exe: &str) -> Result<Option<MatchedApp<usize>>> {
            Ok(self.staged.profiles.iter().enumerate().find_map(|(profile, p)| {
                let name = p.apps.iter().find(|app| app.eq_ignore_ascii_case(exe))?;
                Some(MatchedApp { profile, name: name.clone() })
            }))
        }

        fn profile_name(&self, profile: usize) -> Result<String> {
            Ok(self.staged.profiles[profile].name.clone())
        }

        fn heap(&self, profile: usize) -> Result<Option<u32>> {
            Ok(self.staged.profiles[profile].heap_bytes)
        }

        fn dxcache_dir(&self, profile: usize) -> Result<Option<String>> {
            if self.fail_read == Some(FailRead::Directory) {
                bail!("injected DXCache directory read failure");
            }
            Ok(self.staged.profiles[profile].dxcache_dir.clone())
        }

        fn add_app(&mut self, profile: usize, exe: &str) -> Result<()> {
            self.mutations += 1;
            self.staged.profiles[profile].apps.push(exe.to_owned());
            Ok(())
        }

        fn set_heap(&mut self, profile: usize, bytes: u32) -> Result<()> {
            self.mutations += 1;
            self.staged.profiles[profile].heap_bytes = Some(bytes);
            Ok(())
        }

        fn set_dxcache_dir(&mut self, profile: usize, dir: &str) -> Result<()> {
            if let Some(FailWrite::SetDxcacheDirOn(target)) = self.fail_on
                && self.staged.profiles[profile].name == target
            {
                bail!("injected set_dxcache_dir failure on {target}");
            }
            self.mutations += 1;
            self.staged.profiles[profile].dxcache_dir = Some(dir.to_owned());
            Ok(())
        }

        fn set_dxcache_cap(&mut self, profile: usize, mb: u32) -> Result<()> {
            if let Some(FailWrite::SetDxcacheCapOn(target)) = self.fail_on
                && self.staged.profiles[profile].name == target
            {
                bail!("injected set_dxcache_cap failure on {target}");
            }
            self.mutations += 1;
            self.staged.profiles[profile].dxcache_cap = Some(mb);
            Ok(())
        }

        fn dxcache_cap(&self, profile: usize) -> Result<Option<u32>> {
            if self.fail_read == Some(FailRead::ProfileCap) {
                bail!("injected DXCache profile cap read failure");
            }
            Ok(self.staged.profiles[profile].dxcache_cap)
        }

        fn global_dxcache_cap(&self) -> Result<Option<u32>> {
            if self.fail_read == Some(FailRead::GlobalCap) {
                bail!("injected DXCache global cap read failure");
            }
            Ok(self.global_cap)
        }

        fn save(&mut self) -> Result<()> {
            self.save_calls += 1;
            if self.fail_on == Some(FailWrite::Save) {
                bail!("injected save failure");
            }
            self.persisted = self.staged.clone();
            self.saved = true;
            Ok(())
        }
    }

    #[test]
    fn startup_heap_keeps_the_effective_match_when_dxcache_is_unreadable() {
        let path = r"C:\Games\larp.exe";
        let mut drs = FakeDrs::new(vec![
            FakeProfile {
                name: "Path Profile".to_owned(),
                apps: names(&[path]),
                heap_bytes: Some(1_835_009), // 1.75 MiB, rounded to 2 for the advisor.
                ..FakeProfile::default()
            },
            FakeProfile {
                name: PROFILE.to_owned(),
                apps: names(&["larp.exe"]),
                heap_bytes: Some(bytes_of(1024)),
                ..FakeProfile::default()
            },
        ]);

        for fail_read in [FailRead::Directory, FailRead::ProfileCap] {
            drs.fail_read = Some(fail_read);
            assert!(report_heap(&drs, path, HeapReport::Status).is_err(), "{fail_read:?}");
            assert_eq!(
                startup_heap_with(&drs, Ok(path.to_owned())),
                Some((Some(2), false)),
                "{fail_read:?}"
            );
        }
    }

    fn full_opts(allow_existing_profile: bool) -> InstallOptions {
        InstallOptions {
            heap_mb: Some(2048),
            dxcache_dir: Some(r"C:\larp-cache\nv-dxcache".to_owned()),
            dxcache_mb: Some(SHADER_DISK_CACHE_UNLIMITED),
            allow_existing_profile,
        }
    }

    #[test]
    fn install_refuses_existing_non_larp_profile_by_default_without_saving() {
        let foreign = FakeProfile {
            name: "Shared Engine Profile".to_owned(),
            apps: vec!["larp.exe".to_owned()],
            heap_bytes: Some(bytes_of(1024)),
            dxcache_dir: None,
            dxcache_cap: Some(8192),
        };
        let mut drs = FakeDrs::new(vec![foreign.clone()]);
        let persisted_before = drs.persisted.clone();
        let exes = vec!["unassigned.exe".to_owned(), "larp.exe".to_owned()];

        let err = install_with(&mut drs, &full_opts(false), &exes).unwrap_err();
        let msg = err.to_string();
        assert!(msg.contains("larp.exe"), "{msg}");
        assert!(msg.contains("Shared Engine Profile"), "{msg}");
        assert!(msg.contains("--allow-existing-profile"), "{msg}");
        assert!(!drs.saved);
        assert_eq!(drs.save_calls, 0);
        assert_eq!(drs.mutations, 0);
        assert_eq!(drs.staged, persisted_before);
        assert_eq!(drs.persisted, persisted_before);
        assert!(drs.staged_profile(PROFILE).is_none());
        assert_eq!(drs.persisted_profile("Shared Engine Profile"), Some(&foreign));

        // Passing allow_existing_profile alone with no write flags must also fail clearly.
        let empty_opt_in = InstallOptions {
            heap_mb: None,
            dxcache_dir: None,
            dxcache_mb: None,
            allow_existing_profile: true,
        };
        let empty_err = validate_install_options(&empty_opt_in).unwrap_err().to_string();
        assert!(empty_err.starts_with("nothing to configure:"), "{empty_err}");
    }

    #[test]
    fn install_allows_existing_non_larp_profile_with_explicit_opt_in() {
        let foreign = FakeProfile {
            name: "Shared Engine Profile".to_owned(),
            apps: vec!["larp.exe".to_owned()],
            ..FakeProfile::default()
        };
        let mut drs = FakeDrs::new(vec![foreign]);
        let exes = vec!["larp.exe".to_owned(), "extra.exe".to_owned()];
        let opts = full_opts(true);

        install_with(&mut drs, &opts, &exes).unwrap();

        assert!(drs.saved);
        assert_eq!(drs.save_calls, 1);

        let ours = drs.persisted_profile(PROFILE).expect("PROFILE created");
        assert_eq!(ours.heap_bytes, Some(bytes_of(2048)));
        assert_eq!(ours.dxcache_dir.as_deref(), Some(r"C:\larp-cache\nv-dxcache"));
        assert_eq!(ours.dxcache_cap, Some(SHADER_DISK_CACHE_UNLIMITED));
        assert_eq!(ours.apps, vec!["extra.exe".to_owned()]);

        let updated_foreign = drs
            .persisted_profile("Shared Engine Profile")
            .expect("foreign profile retained");
        assert_eq!(updated_foreign.heap_bytes, Some(bytes_of(2048)));
        assert_eq!(
            updated_foreign.dxcache_dir.as_deref(),
            Some(r"C:\larp-cache\nv-dxcache")
        );
        assert_eq!(updated_foreign.dxcache_cap, Some(SHADER_DISK_CACHE_UNLIMITED));
    }

    #[test]
    fn install_does_not_save_when_apply_options_fails_midway() {
        for fail_on in [
            FailWrite::SetDxcacheDirOn(PROFILE),
            FailWrite::SetDxcacheCapOn(PROFILE),
        ] {
            let mut drs = FakeDrs::new(Vec::new());
            drs.fail_on = Some(fail_on);
            let persisted_before = drs.persisted.clone();
            let exes = vec!["larp.exe".to_owned()];

            assert!(
                install_with(&mut drs, &full_opts(false), &exes).is_err(),
                "{fail_on:?} should abort install"
            );
            assert!(!drs.saved, "{fail_on:?} must not save");
            assert_eq!(drs.save_calls, 0);
            assert_eq!(drs.persisted, persisted_before);
            // Earlier writes were staged in memory, proving failure occurred midway through apply_options.
            assert_eq!(
                drs.staged_profile(PROFILE).and_then(|p| p.heap_bytes),
                Some(bytes_of(2048))
            );
        }

        for fail_on in [
            FailWrite::SetDxcacheDirOn("Shared Engine Profile"),
            FailWrite::SetDxcacheCapOn("Shared Engine Profile"),
        ] {
            let foreign = FakeProfile {
                name: "Shared Engine Profile".to_owned(),
                apps: vec!["larp.exe".to_owned()],
                heap_bytes: Some(bytes_of(1024)),
                dxcache_dir: None,
                dxcache_cap: Some(4096),
            };
            let mut drs = FakeDrs::new(vec![foreign]);
            drs.fail_on = Some(fail_on);
            let persisted_before = drs.persisted.clone();
            let exes = vec!["larp.exe".to_owned()];

            assert!(
                install_with(&mut drs, &full_opts(true), &exes).is_err(),
                "{fail_on:?} should abort install"
            );
            assert!(!drs.saved, "{fail_on:?} must not save");
            assert_eq!(drs.save_calls, 0);
            assert_eq!(drs.persisted, persisted_before);
            assert_eq!(
                drs.staged_profile("Shared Engine Profile")
                    .and_then(|p| p.heap_bytes),
                Some(bytes_of(2048))
            );
        }
    }

    #[test]
    fn install_succeeds_when_a_post_save_cap_read_fails() {
        let opts = InstallOptions {
            dxcache_mb: None,
            ..full_opts(false)
        };
        let exes = names(&["larp.exe"]);
        for fail_read in [FailRead::ProfileCap, FailRead::GlobalCap] {
            let mut drs = FakeDrs::new(Vec::new());
            drs.fail_read = Some(fail_read);
            let result = install_with(&mut drs, &opts, &exes);
            assert_eq!(drs.save_calls, 1, "{fail_read:?}");
            let ours = drs.persisted_profile(PROFILE).expect("profile saved");
            assert_eq!(ours.apps, exes);
            assert_eq!(ours.dxcache_dir.as_deref(), opts.dxcache_dir.as_deref());
            assert!(result.is_ok(), "{fail_read:?}: {result:?}");
        }
    }

    #[test]
    fn install_does_not_persist_opted_in_foreign_changes_when_save_fails() {
        let foreign = FakeProfile {
            name: "Shared Engine Profile".to_owned(),
            apps: names(&["larp.exe", "other.exe"]),
            heap_bytes: Some(bytes_of(1024)),
            dxcache_dir: Some(r"C:\shared-cache".to_owned()),
            dxcache_cap: Some(4096),
        };
        let mut drs = FakeDrs::new(vec![foreign.clone()]);
        drs.fail_on = Some(FailWrite::Save);

        let error = install_with(&mut drs, &full_opts(true), &names(&["larp.exe", "extra.exe"]))
            .unwrap_err();
        assert_eq!(error.to_string(), "injected save failure");
        assert_eq!(drs.save_calls, 1);
        assert!(drs.persisted_profile(PROFILE).is_none());
        assert_eq!(drs.persisted_profile(&foreign.name), Some(&foreign));
        assert_eq!(
            drs.staged_profile(&foreign.name).and_then(|p| p.dxcache_cap),
            Some(SHADER_DISK_CACHE_UNLIMITED)
        );
    }

    #[test]
    fn install_adds_unassigned_exe_to_dedicated_profile_and_saves() {
        let mut drs = FakeDrs::new(Vec::new());
        let exes = vec!["larp.exe".to_owned(), "extra.exe".to_owned()];
        let opts = InstallOptions {
            heap_mb: Some(1024),
            dxcache_dir: Some(r"C:\larp-cache\nv-dxcache".to_owned()),
            dxcache_mb: Some(16384),
            allow_existing_profile: false,
        };

        install_with(&mut drs, &opts, &exes).unwrap();

        assert!(drs.saved);
        assert_eq!(drs.save_calls, 1);
        let ours = drs.persisted_profile(PROFILE).expect("PROFILE created");
        assert_eq!(ours.apps, exes);
        assert_eq!(ours.heap_bytes, Some(bytes_of(1024)));
        assert_eq!(ours.dxcache_dir.as_deref(), Some(r"C:\larp-cache\nv-dxcache"));
        assert_eq!(ours.dxcache_cap, Some(16384));

        // Re-running with already-registered executables stays idempotent without duplicating apps.
        install_with(&mut drs, &opts, &exes).unwrap();
        assert_eq!(drs.save_calls, 2);
        let ours = drs.persisted_profile(PROFILE).expect("PROFILE persisted");
        assert_eq!(ours.apps, exes);
    }

    fn names(list: &[&str]) -> Vec<String> {
        list.iter().map(|s| s.to_string()).collect()
    }

    #[test]
    fn status_reads_every_exe_when_all_queries_succeed() {
        let (mut queried, mut emitted) = (Vec::new(), Vec::<String>::new());
        report_each(
            &names(&["larp.exe", "other.exe"]),
            |exe| {
                queried.push(exe.to_string());
                Ok(())
            },
            |row| emitted.push(row.to_string()),
        )
        .unwrap();
        assert_eq!(queried, ["larp.exe", "other.exe"]);
        assert!(emitted.is_empty(), "{emitted:?}");
    }

    #[test]
    fn a_failed_query_is_reported_and_the_exes_after_it_are_still_read() {
        let (mut queried, mut emitted) = (Vec::new(), Vec::<String>::new());
        let err = report_each(
            &names(&["larp.exe", "other.exe", "third.exe"]),
            |exe| {
                queried.push(exe.to_string());
                if exe == "other.exe" {
                    bail!("NvAPI_DRS_FindApplicationByName(other.exe) failed (-1)");
                }
                Ok(())
            },
            |row| emitted.push(row.to_string()),
        )
        .expect_err("a failed query must fail the command");
        assert_eq!(queried, ["larp.exe", "other.exe", "third.exe"]);
        assert_eq!(
            emitted,
            ["other.exe: could not be read (NvAPI_DRS_FindApplicationByName(other.exe) failed (-1))"]
        );
        assert_eq!(err.to_string(), "1 of 3 profile queries failed");
    }

    #[test]
    fn every_failed_query_gets_a_row() {
        let mut emitted = Vec::<String>::new();
        let err = report_each(
            &names(&["larp.exe", "other.exe"]),
            |exe| bail!("NvAPI_DRS_GetSetting({exe}) failed (-160)"),
            |row| emitted.push(row.to_string()),
        )
        .expect_err("all failed");
        assert_eq!(emitted.len(), 2);
        assert!(emitted[0].starts_with("larp.exe: could not be read ("), "{emitted:?}");
        assert!(emitted[1].starts_with("other.exe: could not be read ("), "{emitted:?}");
        assert_eq!(err.to_string(), "2 of 2 profile queries failed");
    }
}
