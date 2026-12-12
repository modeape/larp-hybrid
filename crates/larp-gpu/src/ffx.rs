//! AMD's FidelityFX runtime on the host: the loader
//! `amd_fidelityfx_loader_dx12.dll` and the effect libraries beside it
//! (`amd_fidelityfx_upscaler_dx12.dll`, `amd_fidelityfx_framegeneration_dx12.dll`),
//! from the folder `LARP_FSR_PATH` names. FSR upscaling ([`crate::dlss`])
//! and FSR frame generation ([`crate::dlssfg`]) call it through [`api`].
//!
//! The runtime is loaded and called by function pointer, not linked:
//! nothing of AMD's is part of this program. Its API is the public one of
//! the SDK's headers (`ffx_api.h`, `dx12/ffx_api_dx12.h`, `ffx_upscale.h`,
//! `ffx_framegeneration.h`): five calls taking chains of descriptions, each
//! headed by its type and the next in the chain. The loader picks, for each
//! effect, the newest version the device has (FSR 4 on the AMD cards that
//! have it, else FSR 3.1); [`prepare`] says which versions it offers.
//!
//! A second runtime of the same API is DittoSR ([`Library::Ditto`]): one
//! DLL, `amd_fidelityfx_dx12.dll` of its build, from the folder
//! `LARP_DITTOSR_PATH` names, else `dittosr\` beside `larp.exe`. It answers
//! the upscaler itself and, with `frame_gen=1` in the `dittosr.ini` beside
//! it, frame generation with a context of its own (prepare and dispatch
//! alone, as [`crate::fsrfg`] drives it). Without AMD's DLL beside it (as
//! `amd_fidelityfx_dx12.orig.dll`) it is DittoSR alone. Its menu and its
//! keys are left off in that ini (`menu_key=0`: no hook of the swap chain or
//! the queues; `reload_key=0`, `toggle_key=0`: F9 and F10 are the layer's).

use std::ffi::c_void;
use std::sync::OnceLock;

use windows::core::Interface;

/// `ffxReturnCode_t` values (`FfxApiReturnCodes`).
pub const OK: u32 = 0;
pub const ERROR: u32 = 1;
pub const UNKNOWN_DESCTYPE: u32 = 2;
pub const PARAMETER: u32 = 6;

/// Description types (`ffx_api.h`, `ffx_api_dx12.h`, `ffx_upscale.h`,
/// `ffx_framegeneration.h`).
pub const QUERY_GET_VERSIONS: u64 = 4;
pub const QUERY_GET_PROVIDER_VERSION: u64 = 6;
pub const CREATE_BACKEND_DX12: u64 = 0x0000_0002;
pub const CREATE_UPSCALE: u64 = 0x0001_0000;
pub const DISPATCH_UPSCALE: u64 = 0x0001_0001;
pub const QUERY_UPSCALE_JITTER_PHASE_COUNT: u64 = 0x0001_0004;
pub const QUERY_UPSCALE_JITTER_OFFSET: u64 = 0x0001_0005;
pub const QUERY_UPSCALE_GPU_MEMORY: u64 = 0x0001_0008;
pub const CREATE_UPSCALE_VERSION: u64 = 0x0001_000B;
pub const CREATE_FRAMEGENERATION: u64 = 0x0002_0001;
pub const CONFIGURE_FRAMEGENERATION: u64 = 0x0002_0002;
pub const DISPATCH_FRAMEGENERATION: u64 = 0x0002_0003;
pub const DISPATCH_FRAMEGENERATION_PREPARE: u64 = 0x0002_0004;
pub const DISPATCH_FRAMEGENERATION_PREPARE_CAMERAINFO: u64 = 0x0002_000A;
pub const QUERY_FRAMEGENERATION_GPU_MEMORY_USAGE: u64 = 0x0002_0007;
pub const DISPATCH_FRAMEGENERATION_PREPARE_V2: u64 = 0x0002_000C;
pub const CREATE_FRAMEGENERATION_VERSION: u64 = 0x0002_000E;
/// `FFX_API_DESC_TYPE_OVERRIDE_VERSION`: selects a specific AMD FidelityFX
/// provider by its `version_id` from [`versions`]. AMD runtime only.
pub const OVERRIDE_VERSION: u64 = 5;

/// `ffxOverrideVersion` (`ffx_api.h`): optional chained header passed to
/// `ffxCreateContext` to pin an AMD FidelityFX provider version.
#[repr(C)]
pub struct OverrideVersion {
    pub header: Header,
    pub version: u64,
}

const _: () = {
    assert!(std::mem::size_of::<OverrideVersion>() == 24);
};

/// `FfxApiResourceState`: the state a resource named in a description is
/// in, and is left in, around the call that records with it.
pub const STATE_UNORDERED_ACCESS: u32 = 1 << 1;
pub const STATE_COMPUTE_READ: u32 = 1 << 2;
pub const STATE_PIXEL_COMPUTE_READ: u32 = (1 << 3) | (1 << 2);

/// `FfxApiResourceDescription`.
#[repr(C)]
#[derive(Debug, Clone, Copy)]
pub struct ResourceDescription {
    pub kind: u32,
    pub format: u32,
    pub width: u32,
    pub height: u32,
    pub depth: u32,
    pub mip_count: u32,
    pub flags: u32,
    pub usage: u32,
}

/// `FfxApiResource`: a resource named in a description.
#[repr(C)]
#[derive(Debug, Clone, Copy)]
pub struct Resource {
    pub resource: *mut c_void,
    pub description: ResourceDescription,
    pub state: u32,
}

impl Resource {
    /// None named.
    pub const NONE: Resource = Resource {
        resource: std::ptr::null_mut(),
        description: ResourceDescription { kind: 0, format: 0, width: 0, height: 0, depth: 0, mip_count: 0, flags: 0, usage: 0 },
        state: 0,
    };
}

/// `ffxApiGetSurfaceFormatDX12`: a DXGI format as the runtime names it
/// (0, unknown, for the ones it has none for).
pub fn surface_format(format: windows::Win32::Graphics::Dxgi::Common::DXGI_FORMAT) -> u32 {
    use windows::Win32::Graphics::Dxgi::Common::*;
    match format {
        DXGI_FORMAT_R32G32B32A32_TYPELESS => 1,
        DXGI_FORMAT_R32G32B32A32_UINT => 2,
        DXGI_FORMAT_R32G32B32A32_FLOAT => 3,
        DXGI_FORMAT_R16G16B16A16_FLOAT => 4,
        DXGI_FORMAT_R32G32_FLOAT => 6,
        DXGI_FORMAT_X32_TYPELESS_G8X24_UINT | DXGI_FORMAT_X24_TYPELESS_G8_UINT | DXGI_FORMAT_R8_UINT => 7,
        DXGI_FORMAT_R24G8_TYPELESS | DXGI_FORMAT_D24_UNORM_S8_UINT | DXGI_FORMAT_R24_UNORM_X8_TYPELESS | DXGI_FORMAT_R32_UINT => 8,
        DXGI_FORMAT_R8G8B8A8_TYPELESS => 9,
        DXGI_FORMAT_R8G8B8A8_UNORM => 10,
        DXGI_FORMAT_R8G8B8A8_SNORM => 11,
        DXGI_FORMAT_R8G8B8A8_UNORM_SRGB => 12,
        DXGI_FORMAT_B8G8R8A8_TYPELESS => 13,
        DXGI_FORMAT_B8G8R8A8_UNORM => 14,
        DXGI_FORMAT_B8G8R8A8_UNORM_SRGB => 15,
        DXGI_FORMAT_R11G11B10_FLOAT => 16,
        DXGI_FORMAT_R10G10B10A2_UNORM => 17,
        DXGI_FORMAT_R16G16_FLOAT => 18,
        DXGI_FORMAT_R16G16_UINT => 19,
        DXGI_FORMAT_R16_FLOAT => 21,
        DXGI_FORMAT_R16_UINT => 22,
        DXGI_FORMAT_D16_UNORM | DXGI_FORMAT_R16_UNORM => 23,
        DXGI_FORMAT_R16_SNORM => 24,
        DXGI_FORMAT_R8_UNORM | DXGI_FORMAT_A8_UNORM => 25,
        DXGI_FORMAT_R8G8_UNORM => 26,
        DXGI_FORMAT_R8G8_UINT => 27,
        DXGI_FORMAT_R32G8X24_TYPELESS
        | DXGI_FORMAT_D32_FLOAT_S8X24_UINT
        | DXGI_FORMAT_R32_FLOAT_X8X24_TYPELESS
        | DXGI_FORMAT_D32_FLOAT
        | DXGI_FORMAT_R32_FLOAT => 28,
        DXGI_FORMAT_R9G9B9E5_SHAREDEXP => 29,
        DXGI_FORMAT_R16G16B16A16_TYPELESS => 30,
        DXGI_FORMAT_R32G32_TYPELESS => 31,
        DXGI_FORMAT_R10G10B10A2_TYPELESS => 32,
        DXGI_FORMAT_R16G16_TYPELESS => 33,
        DXGI_FORMAT_R16_TYPELESS => 34,
        DXGI_FORMAT_R8_TYPELESS => 35,
        DXGI_FORMAT_R8G8_TYPELESS => 36,
        DXGI_FORMAT_R32_TYPELESS => 37,
        DXGI_FORMAT_R8_SNORM => 39,
        _ => 0,
    }
}

/// `ffxApiGetResourceDX12`: a texture of the host device in `state`, as a
/// description names it.
pub fn resource(texture: &windows::Win32::Graphics::Direct3D12::ID3D12Resource, state: u32) -> Resource {
    use windows::Win32::Graphics::Direct3D12::{
        D3D12_RESOURCE_DIMENSION_TEXTURE1D, D3D12_RESOURCE_DIMENSION_TEXTURE2D, D3D12_RESOURCE_DIMENSION_TEXTURE3D,
        D3D12_RESOURCE_FLAG_ALLOW_UNORDERED_ACCESS,
    };
    use windows::Win32::Graphics::Dxgi::Common::*;
    // SAFETY: a live resource.
    let desc = unsafe { texture.GetDesc() };
    /// `FfxApiResourceUsage`.
    const DEPTH_TARGET: u32 = 1 << 2;
    const STENCIL_TARGET: u32 = 1 << 5;
    const UAV: u32 = 1 << 1;
    let mut usage = match desc.Format {
        DXGI_FORMAT_D16_UNORM | DXGI_FORMAT_D32_FLOAT => DEPTH_TARGET,
        DXGI_FORMAT_D24_UNORM_S8_UINT | DXGI_FORMAT_D32_FLOAT_S8X24_UINT => DEPTH_TARGET | STENCIL_TARGET,
        _ => 0,
    };
    if desc.Flags.contains(D3D12_RESOURCE_FLAG_ALLOW_UNORDERED_ACCESS) {
        usage |= UAV;
    }
    // `FfxApiResourceType` (`ffxApiGetResourceDX12`): buffer 0, 1D 1, 2D 2,
    // cube 3 (a 2D texture of six layers), 3D 4.
    let kind = match (desc.Dimension, desc.DepthOrArraySize) {
        (D3D12_RESOURCE_DIMENSION_TEXTURE1D, _) => 1,
        (D3D12_RESOURCE_DIMENSION_TEXTURE2D, 6) => 3,
        (D3D12_RESOURCE_DIMENSION_TEXTURE2D, _) => 2,
        (D3D12_RESOURCE_DIMENSION_TEXTURE3D, _) => 4,
        _ => 0,
    };
    Resource {
        resource: texture.as_raw(),
        description: ResourceDescription {
            kind,
            format: surface_format(desc.Format),
            width: desc.Width as u32,
            height: desc.Height,
            depth: u32::from(desc.DepthOrArraySize),
            mip_count: u32::from(desc.MipLevels),
            flags: 0,
            usage,
        },
        state,
    }
}

/// `ffxApiHeader`: every description starts with one.
#[repr(C)]
#[derive(Debug, Clone, Copy)]
pub struct Header {
    pub kind: u64,
    pub next: *mut Header,
}

impl Header {
    pub const fn new(kind: u64) -> Self {
        Self { kind, next: std::ptr::null_mut() }
    }
}

/// `ffxCreateBackendDX12Desc`: chained to an effect's creation, the device
/// it runs on.
#[repr(C)]
#[derive(Debug, Clone, Copy)]
pub struct BackendDx12 {
    pub header: Header,
    pub device: *mut c_void,
}

/// `ffxQueryDescGetVersions`.
#[repr(C)]
struct GetVersions {
    header: Header,
    create_desc_type: u64,
    device: *mut c_void,
    count: *mut u64,
    ids: *mut u64,
    names: *mut *const u8,
}

/// `ffxQueryGetProviderVersion`.
#[repr(C)]
pub struct ProviderVersion {
    pub header: Header,
    pub id: u64,
    pub name: *const u8,
}

pub type Context = *mut c_void;
type Create = unsafe extern "C" fn(*mut Context, *mut Header, *const c_void) -> u32;
type Destroy = unsafe extern "C" fn(*mut Context, *const c_void) -> u32;
type Configure = unsafe extern "C" fn(*mut Context, *const Header) -> u32;
type Query = unsafe extern "C" fn(*mut Context, *mut Header) -> u32;
type Dispatch = unsafe extern "C" fn(*mut Context, *const Header) -> u32;

/// The runtime's five calls. A context is not thread-safe
/// (`frame-interpolation-api.md`, "Thread safety"): each is used under a
/// lock of its own.
pub struct Api {
    pub create: Create,
    pub destroy: Destroy,
    pub configure: Configure,
    pub query: Query,
    pub dispatch: Dispatch,
}

/// The FidelityFX runtimes the layer can load: AMD's, and DittoSR's.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Library {
    Amd,
    Ditto,
}

impl Library {
    fn index(self) -> usize {
        self as usize
    }

    /// The upscaler's name in lines and the menu.
    pub fn name(self) -> &'static str {
        match self {
            Library::Amd => "FSR",
            Library::Ditto => "DittoSR",
        }
    }
}

static API: [OnceLock<Api>; 2] = [const { OnceLock::new() }; 2];

/// The runtime, once [`prepare`] loaded it.
pub fn api(library: Library) -> Option<&'static Api> {
    API[library.index()].get()
}

/// A [`BackendDx12`] for the host device; `None` before the device is made.
pub fn backend() -> Option<BackendDx12> {
    let host = crate::host::host()?;
    Some(BackendDx12 { header: Header::new(CREATE_BACKEND_DX12), device: host.device.as_raw() })
}

fn wide(s: &str) -> Vec<u16> {
    s.encode_utf16().chain(Some(0)).collect()
}

fn export(module: usize, name: &std::ffi::CStr) -> Result<usize, String> {
    use windows_sys::Win32::System::LibraryLoader::GetProcAddress;
    // SAFETY: a loaded module and a terminated name.
    match unsafe { GetProcAddress(module as _, name.as_ptr().cast()) } {
        Some(f) => Ok(f as usize),
        None => Err(format!("the FidelityFX loader has no {}", name.to_string_lossy())),
    }
}

/// The versions the runtime offers on the host device for an effect,
/// newest first as the runtime lists them: (id, name).
pub fn versions(library: Library, create_desc_type: u64) -> Vec<(u64, String)> {
    let (Some(api), Some(host)) = (api(library), crate::host::host()) else { return Vec::new() };
    let mut count = 0u64;
    let mut q = GetVersions {
        header: Header::new(QUERY_GET_VERSIONS),
        create_desc_type,
        device: host.device.as_raw(),
        count: &mut count,
        ids: std::ptr::null_mut(),
        names: std::ptr::null_mut(),
    };
    // SAFETY: the runtime's query with no context; it writes the count.
    if unsafe { (api.query)(std::ptr::null_mut(), &mut q.header) } != OK || count == 0 {
        return Vec::new();
    }
    let mut ids = vec![0u64; count as usize];
    let mut names = vec![std::ptr::null::<u8>(); count as usize];
    q.ids = ids.as_mut_ptr();
    q.names = names.as_mut_ptr();
    // SAFETY: arrays of `count` entries, as the first call said.
    if unsafe { (api.query)(std::ptr::null_mut(), &mut q.header) } != OK {
        return Vec::new();
    }
    ids.iter()
        .zip(&names)
        .take(count as usize)
        .map(|(&id, &name)| {
            let text = if name.is_null() {
                String::from("?")
            } else {
                // SAFETY: a terminated string the runtime keeps.
                unsafe { std::ffi::CStr::from_ptr(name.cast()) }.to_string_lossy().into_owned()
            };
            (id, text)
        })
        .collect()
}

/// The version a made context runs, as the runtime names it.
pub fn provider(library: Library, context: &mut Context) -> Option<String> {
    let api = api(library)?;
    let mut q = ProviderVersion { header: Header::new(QUERY_GET_PROVIDER_VERSION), id: 0, name: std::ptr::null() };
    // SAFETY: a context the runtime made; it writes the name's pointer.
    if unsafe { (api.query)(context, &mut q.header) } != OK || q.name.is_null() {
        return None;
    }
    // SAFETY: a terminated string the runtime keeps.
    Some(unsafe { std::ffi::CStr::from_ptr(q.name.cast()) }.to_string_lossy().into_owned())
}

/// Loads a runtime once the host device is made: AMD's from
/// `LARP_FSR_PATH`, DittoSR's from `LARP_DITTOSR_PATH` (else `dittosr\`
/// beside `larp.exe`). Ok: the line to print, with the versions offered on
/// this device; Err: why it is not there. Calling again returns the first
/// answer.
pub fn prepare(library: Library) -> Result<String, String> {
    static ANSWER: [OnceLock<Result<String, String>>; 2] = [const { OnceLock::new() }; 2];
    ANSWER[library.index()].get_or_init(|| load(library)).clone()
}

/// Resolves `<exe_dir>\<dir_name>` as a fallback folder beside `larp.exe`.
fn beside_exe(dir_name: &str) -> Result<String, String> {
    let exe = std::env::current_exe().map_err(|e| format!("the executable's folder is not known ({e})"))?;
    let beside = exe.parent().map(|d| d.join(dir_name)).ok_or("the executable has no folder")?;
    Ok(beside.display().to_string())
}

/// The DLL to load for `library`, or why there is none to look for.
fn library_path(library: Library) -> Result<String, String> {
    library_path_in(library, |var| larp_core::config::env_path(var).and_then(|p| p.to_str().map(str::to_owned)))
}

/// [`library_path`] with the folder variables read by `named` (none for
/// unset), without the spaces and quotes cmd keeps.
fn library_path_in(library: Library, named: impl Fn(&str) -> Option<String>) -> Result<String, String> {
    match library {
        Library::Amd => {
            let folder = match named("LARP_FSR_PATH") {
                Some(folder) => folder,
                None => beside_exe("fsr")?,
            };
            let dll = format!(r"{}\amd_fidelityfx_loader_dx12.dll", folder.trim_end_matches(['\\', '/']));
            if named("LARP_FSR_PATH").is_none() && !std::path::Path::new(&dll).is_file() {
                return Err("LARP_FSR_PATH unset (and no fsr\\ folder beside the executable)".to_owned());
            }
            Ok(dll)
        }
        Library::Ditto => {
            let folder = match named("LARP_DITTOSR_PATH") {
                Some(folder) => folder,
                None => beside_exe("dittosr")?,
            };
            Ok(format!(r"{}\amd_fidelityfx_dx12.dll", folder.trim_end_matches(['\\', '/'])))
        }
    }
}

/// The effect libraries AMD's loader asks for by name alone.
const EFFECTS: [&str; 2] = [
    "amd_fidelityfx_upscaler_dx12.dll",
    "amd_fidelityfx_framegeneration_dx12.dll",
];

/// The effect libraries ([`EFFECTS`]) that sit in the folder of the loader at
/// `loader`.
fn effects_beside(loader: &str) -> Vec<std::path::PathBuf> {
    let Some(folder) = std::path::Path::new(loader).parent() else {
        return Vec::new();
    };
    EFFECTS
        .iter()
        .map(|name| folder.join(name))
        .filter(|path| path.is_file())
        .collect()
}

/// Loads the effect libraries that sit beside the loader at `loader`, so the
/// loader finds them already loaded. It asks for them by name alone, and a
/// bare name is looked for beside `larp.exe`, not beside the loader: from any
/// other folder the runtime offered no upscaler and no frame generation.
///
/// Windows answers a request by name alone with the module of that name that
/// is already loaded, wherever it came from. So loading these copies first
/// also fixes their version for the run, even when another folder holds a
/// newer one. That is intended, because the copies beside the loader are the
/// ones that go with it. This holds only when the process had no library of
/// that name before. When it already has one from another folder, the loader
/// gets that copy, so the preload leaves the name alone and logs where the
/// loaded copy came from. A second module of the same name would leave it
/// unclear which one the loader gets.
///
/// The preload logs each library it loads with the file of the module that
/// the system gave back, so a user's log shows that this ran and which copy
/// the loader gets. It logs a library that does not load with the system's
/// error code, and it logs a folder that has none of them, so the log
/// answers for both outcomes.
fn load_effects_beside(loader: &str) {
    let found = effects_beside(loader);
    if found.is_empty() {
        tracing::info!(
            "FidelityFX: no effect library beside {loader}, so the loader looks for them by name alone"
        );
        return;
    }
    for path in found {
        if let Some(earlier) = loaded_elsewhere(&path) {
            tracing::warn!(
                "FidelityFX: {earlier} was already loaded, so the loader gets that copy and {} is not loaded",
                path.display()
            );
            continue;
        }
        match load_library(&path.display().to_string()) {
            Ok(module) => tracing::info!(
                "FidelityFX: {} loaded before the loader asks for it",
                module_path(module).unwrap_or_else(|| path.display().to_string())
            ),
            Err(code) => tracing::warn!(
                "FidelityFX: {} could not be loaded (system error {code})",
                path.display()
            ),
        }
    }
}

/// Gives the file of a module that the process already has under the name of
/// the library at `path`, when that module came from another file. It gives
/// none when no module of that name is loaded, or when the loaded one is
/// `path` itself.
fn loaded_elsewhere(path: &std::path::Path) -> Option<String> {
    use windows_sys::Win32::System::LibraryLoader::GetModuleHandleW;
    let name = wide(path.file_name()?.to_str()?);
    // SAFETY: a terminated name. The handle is only read, and no reference
    // to the module is taken.
    let module = unsafe { GetModuleHandleW(name.as_ptr()) };
    if module.is_null() {
        return None;
    }
    let earlier = module_path(module as usize)?;
    (!same_file(std::path::Path::new(&earlier), path)).then_some(earlier)
}

/// The file that the loaded `module` came from.
fn module_path(module: usize) -> Option<String> {
    use windows_sys::Win32::System::LibraryLoader::GetModuleFileNameW;
    let mut path = [0u16; 1024];
    // SAFETY: a loaded module, and a buffer of the length given.
    let length =
        unsafe { GetModuleFileNameW(module as _, path.as_mut_ptr(), path.len() as u32) } as usize;
    (length > 0 && length < path.len()).then(|| String::from_utf16_lossy(&path[..length]))
}

/// Tells whether `a` and `b` name the same file. When both exist, it resolves
/// them and compares the results. Otherwise it compares them as text, without
/// case and with either slash.
fn same_file(a: &std::path::Path, b: &std::path::Path) -> bool {
    if let (Ok(a), Ok(b)) = (std::fs::canonicalize(a), std::fs::canonicalize(b)) {
        return a == b;
    }
    let text = |p: &std::path::Path| p.display().to_string().replace('/', "\\").to_lowercase();
    text(a) == text(b)
}

/// Loads the library at `path`, with the altered search that finds the
/// libraries it links to in its own folder. The module stays loaded for the
/// run. On failure, the system's error code.
fn load_library(path: &str) -> Result<usize, u32> {
    use windows_sys::Win32::Foundation::GetLastError;
    use windows_sys::Win32::System::LibraryLoader::{
        LOAD_WITH_ALTERED_SEARCH_PATH, LoadLibraryExW,
    };
    let w = wide(path);
    // SAFETY: a terminated path.
    let module = unsafe {
        LoadLibraryExW(
            w.as_ptr(),
            std::ptr::null_mut(),
            LOAD_WITH_ALTERED_SEARCH_PATH,
        )
    };
    if module.is_null() {
        // SAFETY: read on the thread of the failed call, before any other call.
        return Err(unsafe { GetLastError() });
    }
    Ok(module as usize)
}

fn load(library: Library) -> Result<String, String> {
    crate::host::host().ok_or("no host D3D12 device")?;
    let path = library_path(library)?;
    if !std::path::Path::new(&path).is_file() {
        return Err(format!("no {path}"));
    }
    if library == Library::Amd {
        load_effects_beside(&path);
    }
    let module = load_library(&path)
        .map_err(|code| format!("{path} could not be loaded (system error {code})"))?;
    let (create, destroy, configure, query, dispatch) = (
        export(module, c"ffxCreateContext")?,
        export(module, c"ffxDestroyContext")?,
        export(module, c"ffxConfigure")?,
        export(module, c"ffxQuery")?,
        export(module, c"ffxDispatch")?,
    );
    // SAFETY: the loader's exports, of these signatures (`ffx_api.h`).
    let api = unsafe {
        Api {
            create: std::mem::transmute::<usize, Create>(create),
            destroy: std::mem::transmute::<usize, Destroy>(destroy),
            configure: std::mem::transmute::<usize, Configure>(configure),
            query: std::mem::transmute::<usize, Query>(query),
            dispatch: std::mem::transmute::<usize, Dispatch>(dispatch),
        }
    };
    let _ = API[library.index()].set(api);
    let names = |kind| {
        let v: Vec<String> = versions(library, kind).into_iter().map(|(_, name)| name).collect();
        if v.is_empty() { "none".to_owned() } else { v.join(", ") }
    };
    let upscaler = names(CREATE_UPSCALE);
    match library {
        Library::Amd => {
            let framegeneration = names(CREATE_FRAMEGENERATION);
            Ok(format!("FidelityFX loader {path}; upscaler versions {upscaler}; frame generation versions {framegeneration}"))
        }
        // (DittoSR lists no frame generation versions: its own context is
        // made where its ini has `frame_gen=1`.)
        Library::Ditto => Ok(format!("DittoSR {path}; upscaler versions {upscaler}")),
    }
}

#[cfg(test)]
mod effects_tests {
    use super::{EFFECTS, effects_beside, load_library, loaded_elsewhere, module_path, same_file};
    use std::path::Path;

    /// The effect libraries are taken from the loader's folder, and only the
    /// ones that are there.
    #[test]
    fn the_effects_come_from_the_loaders_folder() {
        let folder = std::env::temp_dir().join(format!("larp-ffx-effects-{}", std::process::id()));
        std::fs::create_dir_all(&folder).expect("the folder");
        std::fs::write(folder.join(EFFECTS[1]), b"").expect("an effect library");
        let loader = folder.join("amd_fidelityfx_loader_dx12.dll");
        let found = effects_beside(&loader.display().to_string());
        std::fs::remove_dir_all(&folder).expect("the folder removed");
        assert_eq!(found, [folder.join(EFFECTS[1])]);
    }

    /// A loader whose folder holds no effect library gets none, and the
    /// preload logs that instead of staying silent.
    #[test]
    fn a_folder_without_effects_gives_none() {
        let folder =
            std::env::temp_dir().join(format!("larp-ffx-no-effects-{}", std::process::id()));
        std::fs::create_dir_all(&folder).expect("the folder");
        let loader = folder.join("amd_fidelityfx_loader_dx12.dll");
        let found = effects_beside(&loader.display().to_string());
        std::fs::remove_dir_all(&folder).expect("the folder removed");
        assert!(found.is_empty());
    }

    /// A file that is no library fails to load, and the failure carries the
    /// system's code for it, which the warning prints.
    #[test]
    fn a_library_that_does_not_load_gives_the_system_error() {
        use windows_sys::Win32::Foundation::ERROR_BAD_EXE_FORMAT;
        let folder =
            std::env::temp_dir().join(format!("larp-ffx-not-a-library-{}", std::process::id()));
        std::fs::create_dir_all(&folder).expect("the folder");
        let path = folder.join(EFFECTS[0]);
        std::fs::write(&path, b"not a library").expect("a file that is no library");
        let got = load_library(&path.display().to_string());
        std::fs::remove_dir_all(&folder).expect("the folder removed");
        assert_eq!(got, Err(ERROR_BAD_EXE_FORMAT));
    }

    /// `loaded_elsewhere` names the file of a library that the process already
    /// has from another folder, and it gives nothing for that file itself.
    /// Every process has `kernel32.dll`, so it stands in for an effect library
    /// that something loaded before the preload.
    #[test]
    fn a_library_loaded_from_another_folder_is_named_with_its_file() {
        let other = std::env::temp_dir()
            .join("larp-ffx-elsewhere")
            .join("kernel32.dll");
        let earlier = loaded_elsewhere(&other).expect("kernel32.dll is loaded from its own folder");
        assert!(
            earlier.to_lowercase().ends_with("\\kernel32.dll"),
            "{earlier}"
        );
        assert!(!same_file(Path::new(&earlier), &other));
        assert_eq!(loaded_elsewhere(Path::new(&earlier)), None);
        assert_eq!(
            loaded_elsewhere(&other.with_file_name("larp-ffx-never-loaded.dll")),
            None
        );
    }

    /// `module_path` gives the file that a loaded module came from, which is
    /// the file the log line names.
    #[test]
    fn a_loaded_module_gives_its_file() {
        let other = std::env::temp_dir().join("kernel32.dll");
        let file = loaded_elsewhere(&other).expect("kernel32.dll is loaded");
        let module = load_library(&file).expect("kernel32.dll loads");
        let got = module_path(module).expect("the module's file");
        assert!(
            same_file(Path::new(&got), Path::new(&file)),
            "{got} is not {file}"
        );
    }

    /// When the paths do not exist, `same_file` compares them without case and
    /// with either slash.
    #[test]
    fn paths_compare_without_case_and_with_either_slash() {
        assert!(same_file(
            Path::new(r"Z:\No\Such/Folder\A.dll"),
            Path::new("z:/no/such/folder/a.DLL")
        ));
        assert!(!same_file(
            Path::new(r"Z:\no\such\a.dll"),
            Path::new(r"Z:\no\other\a.dll")
        ));
    }
}

#[cfg(test)]
mod path_tests {
    use super::{Library, library_path_in};

    #[test]
    fn a_quoted_folder_variable_names_the_folder_inside_the_quotes() {
        // As `library_path` reads it: cmd keeps the quotes of
        // `set LARP_DITTOSR_PATH="D:\My Games\dittosr"`.
        let quoted = |var: &str| {
            (var == "LARP_DITTOSR_PATH")
                .then(|| larp_core::config::env_path_value(r#" "D:\My Games\dittosr\" "#.as_ref()))
                .flatten()
                .map(|p| p.display().to_string())
        };
        assert_eq!(
            library_path_in(Library::Ditto, quoted).as_deref(),
            Ok(r"D:\My Games\dittosr\amd_fidelityfx_dx12.dll")
        );
    }
}
