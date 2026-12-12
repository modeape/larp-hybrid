//! Overrides of shared Windows APIs whose console meaning differs.
//!
//! Only the differences live here; everything else passes through to the
//! host (see `HostPolicy`).
#![allow(non_snake_case)]
// Title code calls these through its import table, passing pointers the real
// API would trust.
#![allow(clippy::not_unsafe_ptr_arg_deref)]

use std::ffi::{CStr, c_void};
use std::sync::atomic::{AtomicU64, Ordering};
use windows_sys::Win32::Globalization::{CP_ACP, WideCharToMultiByte};

use crate::modules::files::host;
use crate::{HleModule, HostPolicy, hle_export, registry, runtime};

/// `GetModuleHandleW(NULL)` must return the title's image, not our exe;
/// title images and our console modules are found by name.
pub extern "system" fn GetModuleHandleW(name: *const u16) -> *mut c_void {
    if name.is_null() {
        return runtime::main_image().unwrap_or(0) as *mut c_void;
    }
    find_module(&wide(name), false).unwrap_or_else(|| host::get_module_handle_w(name))
}

/// See [`GetModuleHandleW`].
pub extern "system" fn GetModuleHandleA(name: *const u8) -> *mut c_void {
    if name.is_null() {
        return runtime::main_image().unwrap_or(0) as *mut c_void;
    }
    find_module(&narrow(name), false).unwrap_or_else(|| host::get_module_handle_a(name))
}

/// A NUL-terminated string from the title.
fn narrow(text: *const u8) -> String {
    // SAFETY: the title passes a NUL-terminated string.
    unsafe { CStr::from_ptr(text.cast()) }
        .to_string_lossy()
        .into_owned()
}

/// See [`narrow`].
fn wide(text: *const u16) -> String {
    // SAFETY: the title passes a NUL-terminated string.
    unsafe {
        let len = (0..).take_while(|&i| *text.add(i) != 0).count();
        String::from_utf16_lossy(std::slice::from_raw_parts(text, len))
    }
}

/// A title image's path is its original file, not our cache copy;
/// `NULL` means the title's exe.
pub extern "system" fn GetModuleFileNameW(module: *mut c_void, out: *mut u16, size: u32) -> u32 {
    let Some(path) = title_path(module) else {
        return host::get_module_file_name_w(module, out, size);
    };
    let wide: Vec<u16> = path.encode_utf16().collect();
    // SAFETY: the title passes a buffer of `size` characters.
    copy_truncated(&wide, unsafe {
        std::slice::from_raw_parts_mut(out, size as usize)
    })
}

/// See [`GetModuleFileNameW`].
pub extern "system" fn GetModuleFileNameA(module: *mut c_void, out: *mut u8, size: u32) -> u32 {
    let Some(path) = title_path(module) else {
        return host::get_module_file_name_a(module, out, size);
    };
    let path = wide_to_code_page(&path, CP_ACP);
    // SAFETY: the title passes a buffer of `size` bytes.
    copy_truncated(&path, unsafe {
        std::slice::from_raw_parts_mut(out, size as usize)
    })
}

/// Converts a Windows path for an `A` API using its specified code page.
fn wide_to_code_page(text: &str, code_page: u32) -> Vec<u8> {
    let wide: Vec<u16> = text.encode_utf16().collect();
    let Ok(wide_len) = i32::try_from(wide.len()) else {
        return Vec::new();
    };
    // SAFETY: `wide` is valid UTF-16 and the null output requests the required size.
    let len = unsafe {
        WideCharToMultiByte(
            code_page,
            0,
            wide.as_ptr(),
            wide_len,
            std::ptr::null_mut(),
            0,
            std::ptr::null(),
            std::ptr::null_mut(),
        )
    };
    if len <= 0 {
        return Vec::new();
    }
    let mut bytes = vec![0; len as usize];
    // SAFETY: `bytes` has the capacity returned by the sizing call above.
    let written = unsafe {
        WideCharToMultiByte(
            code_page,
            0,
            wide.as_ptr(),
            wide_len,
            bytes.as_mut_ptr(),
            len,
            std::ptr::null(),
            std::ptr::null_mut(),
        )
    };
    if written == len { bytes } else { Vec::new() }
}

fn title_path(module: *mut c_void) -> Option<String> {
    let base = if module.is_null() {
        runtime::main_image()?
    } else {
        module as usize
    };
    Some(runtime::image_path(base)?.to_string_lossy().into_owned())
}

/// `GetModuleFileName`'s contract: copy with a NUL; if it does not fit,
/// truncate to the buffer, report `ERROR_INSUFFICIENT_BUFFER` and return
/// the buffer size.
fn copy_truncated<T: Copy + Default>(text: &[T], out: &mut [T]) -> u32 {
    let Some(room) = out.len().checked_sub(1) else {
        host::set_last_error(ERROR_INSUFFICIENT_BUFFER);
        return 0;
    };
    let n = text.len().min(room);
    out[..n].copy_from_slice(&text[..n]);
    out[n] = T::default();
    if n < text.len() {
        host::set_last_error(ERROR_INSUFFICIENT_BUFFER);
        return out.len() as u32;
    }
    n as u32
}

const ERROR_INSUFFICIENT_BUFFER: u32 = 122;

/// Console-only DLLs we implement load as a pseudo handle (titles load
/// `xgameruntime.dll` this way), the title's DLLs as the images we map
/// (on first use if nothing imports them); anything else loads on the host.
pub extern "system" fn LoadLibraryExA(
    name: *const u8,
    file: *mut c_void,
    flags: u32,
) -> *mut c_void {
    if !name.is_null()
        && let Some(handle) = find_module(&narrow(name), runs_code(flags))
    {
        return handle;
    }
    host::load_library_ex_a(name, file, flags)
}

/// See [`LoadLibraryExA`].
pub extern "system" fn LoadLibraryExW(
    name: *const u16,
    file: *mut c_void,
    flags: u32,
) -> *mut c_void {
    if !name.is_null()
        && let Some(handle) = find_module(&wide(name), runs_code(flags))
    {
        return handle;
    }
    host::load_library_ex_w(name, file, flags)
}

/// False for loads as data or resources (`DONT_RESOLVE_DLL_REFERENCES`,
/// `LOAD_LIBRARY_AS_DATAFILE(_EXCLUSIVE)`, `AS_IMAGE_RESOURCE`): those run
/// no code, so a title DLL we have not mapped can go to the host.
fn runs_code(flags: u32) -> bool {
    flags & (0x1 | 0x2 | 0x20 | 0x40) == 0
}

pub extern "system" fn LoadLibraryA(name: *const u8) -> *mut c_void {
    LoadLibraryExA(name, std::ptr::null_mut(), 0)
}

pub extern "system" fn LoadLibraryW(name: *const u16) -> *mut c_void {
    LoadLibraryExW(name, std::ptr::null_mut(), 0)
}

/// Looks up our implementations behind a pseudo handle; real modules go to
/// the host.
pub extern "system" fn GetProcAddress(module: *mut c_void, name: *const u8) -> *mut c_void {
    // `NULL` is the process's exe, which for the title is its own image.
    let module = if module.is_null() {
        runtime::main_image().unwrap_or(0) as *mut c_void
    } else {
        module
    };
    let Some(m) = registry().iter().find(|m| handle(m) == module) else {
        return host_override(module, name).unwrap_or_else(|| host::get_proc_address(module, name));
    };
    // Values below 0x10000 are ordinals; we export by name only. A miss
    // fails as the host's does, with the last error set.
    if (name as usize) < 0x1_0000 {
        tracing::warn!(
            module = m.name,
            ordinal = name as usize,
            "GetProcAddress: by ordinal, not supported"
        );
        host::set_last_error(ERROR_PROC_NOT_FOUND);
        return std::ptr::null_mut();
    }
    // SAFETY: not an ordinal, so the title passes a NUL-terminated name.
    let name = unsafe { CStr::from_ptr(name.cast()) }.to_string_lossy();
    match m.exports.iter().find(|e| e.name == name) {
        Some(e) => e.address as *mut c_void,
        None => {
            tracing::warn!(module = m.name, %name, "GetProcAddress: not implemented");
            host::set_last_error(ERROR_PROC_NOT_FOUND);
            std::ptr::null_mut()
        }
    }
}

/// What a host module's `name` (or ordinal) is bound to at import binding
/// when we override it: a title that looks a function up by name must not
/// get past our overrides (the network guard, path rewriting).
fn host_override(module: *mut c_void, name: *const u8) -> Option<*mut c_void> {
    if module.is_null() || runtime::image_path(module as usize).is_some() {
        return None;
    }
    let symbol = if (name as usize) < 0x1_0000 {
        format!("#{}", name as usize)
    } else {
        narrow(name)
    };
    let mut path = [0u16; 260];
    let len = host::get_module_file_name_w(module, path.as_mut_ptr(), path.len() as u32) as usize;
    let path = String::from_utf16_lossy(&path[..len.min(path.len())]);
    let file = path.rsplit('\\').next()?;
    crate::registry::lookup(file, &symbol).map(|address| address as *mut c_void)
}

/// Our pseudo modules and the title's images stay loaded: `LoadLibrary`
/// took no reference on them, so the host's count must not drop.
pub extern "system" fn FreeLibrary(module: *mut c_void) -> i32 {
    if registry().iter().any(|m| handle(m) == module)
        || runtime::image_path(module as usize).is_some()
    {
        return 1;
    }
    host::free_library(module)
}

/// Title images hear of thread starts and ends from us, not from the
/// Windows loader (`larp_loader::disable_thread_calls`).
pub extern "system" fn DisableThreadLibraryCalls(module: *mut c_void) -> i32 {
    host::disable_thread_library_calls(module)
}

/// Title debug output goes to our log (no debugger needs to be attached).
pub extern "system" fn OutputDebugStringA(text: *const u8) {
    if !text.is_null() {
        let text = narrow(text);
        host::note_title_output(text.trim());
        tracing::info!(target: "title", "{}", text.trim_end());
    }
}

/// See [`OutputDebugStringA`].
pub extern "system" fn OutputDebugStringW(text: *const u16) {
    if !text.is_null() {
        let text = wide(text);
        host::note_title_output(text.trim());
        tracing::info!(target: "title", "{}", text.trim_end());
    }
}

/// The CRT's `exit`, through which the title's entry point returns: logs
/// the code and the caller, then exits on the host.
pub extern "C" fn exit(code: i32) -> ! {
    tracing::info!(code, from = %host::callers(), "title: exits");
    // A clean exit owes the next start what `lifecycle::end` does (the
    // Safe Mode crash marker's clear); an error code leaves it.
    if code == 0 {
        super::lifecycle::run_orderly_shutdown_hooks();
    }
    super::gameinput::shutdown();
    crate::playtime::checkpoint();
    // Compiled host pipelines kept for the next run, as at the window's
    // close (`lifecycle::end`).
    larp_gpu::pipeline::save_pipeline_cache();
    host::exit(code)
}

/// The CRT's `abort` (also reached from `terminate`): logged like [`exit`].
pub extern "C" fn abort() -> ! {
    tracing::error!(from = %host::callers(), "title: aborts");
    super::gameinput::shutdown();
    host::abort()
}

/// The CRT's `terminate` and the STL's invalid-argument exit: logged, then
/// the host's `abort`.
pub extern "C" fn terminate() -> ! {
    tracing::error!(from = %host::callers(), "title: calls terminate");
    super::gameinput::shutdown();
    host::abort()
}

/// See [`terminate`].
pub extern "C" fn _invalid_parameter_noinfo_noreturn() -> ! {
    tracing::error!(from = %host::callers(), "title: passed an invalid parameter");
    host::abort()
}

/// Logs where the host C runtime's `abort` was called from: an exit (code 3,
/// or the fast-fail exception 0xC0000409 when the C runtime reports the
/// fault, as the Windows C runtime does by default in release builds) that
/// the title's own hooks above never see, from inside a host DLL the title
/// passes through to (its C++ runtime terminating on an exception nothing
/// catches, a library's own fatal check) or from ours.
/// Under Proton the title vanished this way during its first load with
/// nothing in any log. The handler returns, and the abort goes on.
pub fn report_host_aborts() {
    use windows_sys::Win32::System::Diagnostics::Debug::RtlCaptureStackBackTrace;
    unsafe extern "C" {
        fn signal(sig: i32, handler: extern "C" fn(i32)) -> usize;
    }
    extern "C" fn on_abort(_: i32) {
        let mut frames = [std::ptr::null_mut(); 40];
        // SAFETY: fills at most `frames.len()` return addresses.
        let n = unsafe {
            RtlCaptureStackBackTrace(0, frames.len() as u32, frames.as_mut_ptr(), std::ptr::null_mut())
        };
        let stack: Vec<_> = frames[..usize::from(n)]
            .iter()
            .map(|&f| larp_loader::locate(f as usize))
            .collect();
        larp_loader::log_crash(&host_abort_line(&std::thread::current(), &stack));
    }
    const SIGABRT: i32 = 22;
    // SAFETY: the C runtime's `signal` with a handler of the right type.
    unsafe { signal(SIGABRT, on_abort) };
}

/// The crash-log line for a host abort on `thread`, its stack innermost
/// first.
fn host_abort_line(thread: &std::thread::Thread, stack: &[String]) -> String {
    format!(
        "host abort (the process ends with exit code 3, or 0xC0000409 if the C runtime reports \
         the fault) on thread {:?} ({}): {}",
        thread.id(),
        thread.name().unwrap_or("unnamed"),
        stack.join(" < ")
    )
}

/// The title's unhandled-exception filter. Ours stands in front of it and
/// reports the crash first; the title still gets its own back.
static TITLE_FILTER: std::sync::atomic::AtomicUsize = std::sync::atomic::AtomicUsize::new(0);

pub extern "system" fn SetUnhandledExceptionFilter(filter: usize) -> usize {
    host::set_unhandled_exception_filter(report_unhandled);
    TITLE_FILTER.swap(filter, std::sync::atomic::Ordering::AcqRel)
}

extern "system" fn report_unhandled(info: *const c_void) -> i32 {
    host::report_unhandled(info);
    match TITLE_FILTER.load(std::sync::atomic::Ordering::Acquire) {
        0 => 0, // EXCEPTION_CONTINUE_SEARCH
        filter => {
            type Filter = extern "system" fn(*const c_void) -> i32;
            // SAFETY: the title registered this filter.
            let filter: Filter = unsafe { std::mem::transmute(filter) };
            filter(info)
        }
    }
}

/// See [`exit`]; only the current process is logged.
pub extern "system" fn TerminateProcess(process: *mut c_void, code: u32) -> i32 {
    if process as isize == -1 {
        tracing::info!(code, from = %host::callers(), "title: terminates the process");
        if code == 0 {
            super::lifecycle::run_orderly_shutdown_hooks();
        }
        crate::playtime::checkpoint();
        super::gameinput::shutdown();
        // Compiled host pipelines kept for the next run, as at the title's
        // exit ([`exit`]).
        larp_gpu::pipeline::save_pipeline_cache();
    }
    host::terminate_process(process, code)
}

/// The pseudo handle of one of our modules: its address, never a real image.
fn handle(m: &HleModule) -> *mut c_void {
    m as *const HleModule as *mut c_void
}

/// The title's images and our console modules by name; `None` leaves the
/// name to the host, which only DLLs `HostPolicy` passes through get (as at
/// import binding); others fail. With `load`, a title DLL not mapped yet is
/// mapped now.
fn find_module(path: &str, load: bool) -> Option<*mut c_void> {
    let file = path.rsplit(['\\', '/']).next().unwrap_or(path);
    // As the Windows loader does, a name without extension means a DLL.
    let file = if file.contains('.') {
        file.to_owned()
    } else {
        format!("{file}.dll")
    };
    // Loads go through the title DLL loader first: it waits for a DLL that
    // another thread is still initialising, as the Windows loader lock does.
    if load {
        match runtime::load_title_dll(&file) {
            Ok(Some(base)) => return Some(base as *mut c_void),
            Ok(None) => {}
            // Not the host: it would load the unpatched DLL from the title's folder.
            Err(error) => {
                tracing::error!(dll = file, %error, "title DLL: mapping failed");
                host::set_last_error(ERROR_MOD_NOT_FOUND);
                return Some(std::ptr::null_mut());
            }
        }
    }
    if let Some(base) = runtime::image_named(&file) {
        return Some(base as *mut c_void);
    }
    // DLLs the host has too are real host modules, whatever `--strict` says.
    let host_dll = HostPolicy::default().allows(&file);
    if !host_dll && let Some(m) = registry().iter().find(|m| m.serves(&file)) {
        if load {
            tracing::debug!(dll = file, "pseudo module: loaded");
        }
        return Some(handle(m));
    }
    if host_dll {
        return None;
    }
    // Any other host DLL (wininet, urlmon, ...) is beyond what we guard, and
    // the console does not have it.
    refuse(&file);
    host::set_last_error(ERROR_MOD_NOT_FOUND);
    Some(std::ptr::null_mut())
}

/// Logs a DLL name the title is refused, once.
fn refuse(file: &str) {
    static REFUSED: std::sync::Mutex<Vec<String>> = std::sync::Mutex::new(Vec::new());
    let file = file.to_ascii_lowercase();
    let mut refused = REFUSED.lock().unwrap_or_else(|e| e.into_inner());
    if !refused.contains(&file) {
        tracing::warn!(dll = file, "host DLL: outside the host policy, refused");
        refused.push(file);
    }
}

/// The title's `main` arguments: the count and the vector the C runtime's
/// `__argc` and `__argv` would hold in a process of the title's own.
struct TitleArgs {
    argc: usize,
    argv: usize,
}

static TITLE_ARGS: std::sync::OnceLock<TitleArgs> = std::sync::OnceLock::new();

/// Builds the value in `cell` on the first call only: `get_or_init` never
/// runs a later call's closure, so a repeat [`set_title_args`] allocates
/// nothing (the title-args test counts builds to pin this).
fn init_once<T>(cell: &std::sync::OnceLock<T>, build: impl FnOnce() -> T) -> &T {
    cell.get_or_init(build)
}

/// The title's executable and the arguments given for it. Set once, before
/// the title starts; without it the title reads ours from the host's C
/// runtime, where its first argument is our subcommand (the title compares
/// `argv[1]` alone with `-skipToIIS`, title+0x2216220).
pub fn set_title_args(exe: &std::path::Path, args: &[String]) {
    // Set once: `init_once` runs the building closure exactly once, so
    // concurrent repeat calls neither race a check-then-set nor allocate
    // and leak a losing set of strings/vector into the process.
    init_once(&TITLE_ARGS, || {
        let strings: Vec<*mut std::ffi::c_char> =
            std::iter::once(exe.to_string_lossy().into_owned())
                .chain(args.iter().cloned())
                .filter_map(|arg| std::ffi::CString::new(arg).ok())
                .map(std::ffi::CString::into_raw)
                .collect();
        let argc = Box::leak(Box::new(strings.len() as i32));
        // The vector ends with a null pointer, as the C runtime's does.
        let vector: &'static mut [*mut std::ffi::c_char] = Box::leak(
            strings
                .into_iter()
                .chain(std::iter::once(std::ptr::null_mut()))
                .collect(),
        );
        let argv = Box::leak(Box::new(vector.as_mut_ptr()));
        TitleArgs {
            argc: std::ptr::from_mut(argc) as usize,
            argv: std::ptr::from_mut(argv) as usize,
        }
    });
}

/// `int* __p___argc()`: the address of the title's argument count.
pub extern "C" fn __p___argc() -> *mut i32 {
    match TITLE_ARGS.get() {
        Some(args) => args.argc as *mut i32,
        None => host!("ucrtbase.dll", "__p___argc": extern "C" fn() -> *mut i32)(),
    }
}

/// `char*** __p___argv()`: the address of the title's argument vector.
pub extern "C" fn __p___argv() -> *mut *mut *mut std::ffi::c_char {
    match TITLE_ARGS.get() {
        Some(args) => args.argv as *mut *mut *mut std::ffi::c_char,
        None => {
            host!("ucrtbase.dll", "__p___argv": extern "C" fn() -> *mut *mut *mut std::ffi::c_char)()
        }
    }
}

/// `_register_thread_local_exe_atexit_callback`, which the title's C runtime
/// calls at its start with what runs the destructors of its executable's
/// thread-local objects: taken here and not handed to the host's C runtime.
/// That one keeps a single callback for the process and ends the process
/// at a second (`terminate`), and the host program's own start-up may have
/// registered one first (the build with the Tracy client does). The
/// title's is not called: it would run at the title's return from `main`,
/// where the process ends.
pub extern "C" fn _register_thread_local_exe_atexit_callback(_callback: usize) {}

const ERROR_MOD_NOT_FOUND: u32 = 126;
const ERROR_PROC_NOT_FOUND: u32 = 127;

/// What the title has asked to commit over the calls below: every successful
/// `MEM_COMMIT` adds its size, and nothing subtracts.
///
/// It is **not** live title memory, and must not be read as a balance
/// against the console's memory or the card's. `VirtualFree` is not
/// subtracted (a release gives back a whole reservation, and what that
/// reservation held is not known at this layer), and a second commit over
/// pages already committed is counted again. Take it as how much the title
/// has asked for over the run — a figure the layer had none of before, and
/// the one that makes a run's memory line add up.
///
/// Why it exists: a title's `VirtualAlloc` is the one allocation in the
/// process that neither the layer's pools nor Rust's allocator sees, so
/// without it a run's memory has a hole in it exactly where the title is
/// largest: one run of this title committed 35 GB in 2048 MB regions while a
/// tracking allocator in `larp` caught nothing at all.
static TITLE_COMMIT_REQUESTED: AtomicU64 = AtomicU64::new(0);

/// `VirtualAlloc`, called by the title and answered by the host's own: the
/// layer adds what it commits to [`TITLE_COMMIT_REQUESTED`] and names every
/// ask of 256 MiB or more, and otherwise does what it did before this was
/// served at all, which was nothing (the import went straight to the host).
/// Measuring only: an ask the console's memory cannot hold is still made.
pub extern "system" fn VirtualAlloc(
    address: *const c_void,
    size: usize,
    kind: u32,
    protect: u32,
) -> *mut c_void {
    // SAFETY: the host's own export, with the arguments it takes.
    let done = unsafe { windows_sys::Win32::System::Memory::VirtualAlloc(address, size, kind, protect) };
    if !done.is_null() && kind & MEM_COMMIT != 0 {
        let requested = TITLE_COMMIT_REQUESTED.fetch_add(size as u64, Ordering::Relaxed) + size as u64;
        if size >= BIG_ASK {
            tracing::warn!(
                size_mb = size >> 20,
                requested_mb = requested >> 20,
                kind = format_args!("{kind:#x}"),
                protect = format_args!("{protect:#x}"),
                "title VirtualAlloc: a big ask"
            );
        }
    }
    done
}

/// `VirtualAllocEx`, counted into [`TITLE_COMMIT_REQUESTED`] like
/// [`VirtualAlloc`], for **whatever process handle the title passes** — the
/// figure covers every target, not only the title's own process. A title
/// passes its own process in practice, and the alternative (counting only
/// the current process's pseudo-handle) would silently drop the ask of one
/// that duplicated its own handle, so the total is left as it is and named
/// for what it covers.
pub extern "system" fn VirtualAllocEx(
    process: *mut c_void,
    address: *const c_void,
    size: usize,
    kind: u32,
    protect: u32,
) -> *mut c_void {
    // SAFETY: the host's own export, with the arguments it takes.
    let done = unsafe {
        windows_sys::Win32::System::Memory::VirtualAllocEx(process, address, size, kind, protect)
    };
    if !done.is_null() && kind & MEM_COMMIT != 0 {
        let requested = TITLE_COMMIT_REQUESTED.fetch_add(size as u64, Ordering::Relaxed) + size as u64;
        if size >= BIG_ASK {
            tracing::warn!(
                size_mb = size >> 20,
                requested_mb = requested >> 20,
                kind = format_args!("{kind:#x}"),
                "title VirtualAllocEx: a big ask"
            );
        }
    }
    done
}

/// `VirtualFree`, answered by the host's own. It cannot subtract from
/// [`TITLE_COMMIT_REQUESTED`]: a release gives back a whole reservation and
/// what that reservation held is not known here.
pub extern "system" fn VirtualFree(address: *mut c_void, size: usize, kind: u32) -> i32 {
    // SAFETY: the host's own export, with the arguments it takes.
    unsafe { windows_sys::Win32::System::Memory::VirtualFree(address, size, kind) }
}

/// `MEM_COMMIT`, which `windows-sys` types as a plain `u32`.
const MEM_COMMIT: u32 = 0x1000;

/// An ask at or above this size is named in the log: the sizes a title
/// takes its streaming memory in, and the ones a run's memory line cannot
/// otherwise account for.
const BIG_ASK: usize = 256 << 20;

pub(crate) fn module() -> HleModule {
    HleModule {
        name: "kernel",
        dlls: &[
            "kernel32.dll",
            "kernelbase.dll",
            "api-ms-win-core-libraryloader-*",
            // Where a title's memory calls actually come from: without this
            // the exports below are never reached, and a title that imports
            // its memory functions through the API set commits memory the
            // layer neither counts nor bounds.
            "api-ms-win-core-memory-*",
            "api-ms-win-core-processthreads-*",
            "api-ms-win-core-debug-*",
            "api-ms-win-core-errorhandling-*",
            "api-ms-win-crt-runtime-*",
        ],
        exports: vec![
            hle_export!(VirtualAlloc),
            hle_export!(VirtualAllocEx),
            hle_export!(VirtualFree),
            hle_export!(GetModuleHandleW),
            hle_export!(GetModuleHandleA),
            hle_export!(GetModuleFileNameW),
            hle_export!(GetModuleFileNameA),
            hle_export!(LoadLibraryExA),
            hle_export!(LoadLibraryExW),
            hle_export!(LoadLibraryA),
            hle_export!(LoadLibraryW),
            hle_export!(GetProcAddress),
            hle_export!(FreeLibrary),
            hle_export!(DisableThreadLibraryCalls),
            hle_export!(OutputDebugStringA),
            hle_export!(OutputDebugStringW),
            hle_export!(exit),
            hle_export!(abort),
            hle_export!(terminate),
            hle_export!(_invalid_parameter_noinfo_noreturn),
            hle_export!(TerminateProcess),
            hle_export!(SetUnhandledExceptionFilter),
            hle_export!(__p___argc),
            hle_export!(__p___argv),
            hle_export!(_register_thread_local_exe_atexit_callback),
        ],
    }
}

/// The return addresses above the caller, as `module+rva`, for logs.
#[cfg(feature = "diagnostics")]
pub(crate) fn callers() -> String {
    host::callers()
}

mod host {
    use std::ffi::c_void;

    use windows_sys::Win32::Foundation::{FreeLibrary, SetLastError};
    use windows_sys::Win32::System::Diagnostics::Debug::RtlCaptureStackBackTrace;
    use windows_sys::Win32::System::LibraryLoader::{
        DisableThreadLibraryCalls, GetModuleFileNameA, GetModuleFileNameW, GetModuleHandleA,
        GetModuleHandleW, GetProcAddress, LoadLibraryExA, LoadLibraryExW,
    };
    use windows_sys::Win32::System::Threading::TerminateProcess;

    unsafe extern "C" {
        #[link_name = "exit"]
        fn crt_exit(code: i32) -> !;
        #[link_name = "abort"]
        fn crt_abort() -> !;
    }

    // SAFETY (every function): forwarding the title's own arguments to the
    // host API of the same name.

    pub(super) fn get_module_handle_w(name: *const u16) -> *mut c_void {
        // SAFETY: see above.
        unsafe { GetModuleHandleW(name) }
    }

    pub(super) fn get_module_handle_a(name: *const u8) -> *mut c_void {
        // SAFETY: see above.
        unsafe { GetModuleHandleA(name) }
    }

    pub(super) fn get_module_file_name_w(module: *mut c_void, out: *mut u16, size: u32) -> u32 {
        // SAFETY: see above.
        unsafe { GetModuleFileNameW(module, out, size) }
    }

    pub(super) fn get_module_file_name_a(module: *mut c_void, out: *mut u8, size: u32) -> u32 {
        // SAFETY: see above.
        unsafe { GetModuleFileNameA(module, out, size) }
    }

    pub(super) fn set_last_error(code: u32) {
        // SAFETY: see above.
        unsafe { SetLastError(code) }
    }

    pub(super) fn load_library_ex_a(name: *const u8, file: *mut c_void, flags: u32) -> *mut c_void {
        // SAFETY: see above.
        unsafe { LoadLibraryExA(name, file, flags) }
    }

    pub(super) fn load_library_ex_w(
        name: *const u16,
        file: *mut c_void,
        flags: u32,
    ) -> *mut c_void {
        // SAFETY: see above.
        unsafe { LoadLibraryExW(name, file, flags) }
    }

    pub(super) fn get_proc_address(module: *mut c_void, name: *const u8) -> *mut c_void {
        // SAFETY: see above.
        unsafe { GetProcAddress(module, name) }.map_or(std::ptr::null_mut(), |f| f as *mut c_void)
    }

    pub(super) fn free_library(module: *mut c_void) -> i32 {
        // SAFETY: see above.
        unsafe { FreeLibrary(module) }
    }

    pub(super) fn disable_thread_library_calls(module: *mut c_void) -> i32 {
        match larp_loader::disable_thread_calls(module as usize) {
            Some(done) => i32::from(done),
            // SAFETY: see above.
            None => unsafe { DisableThreadLibraryCalls(module) },
        }
    }

    pub(super) fn exit(code: i32) -> ! {
        // SAFETY: see above.
        unsafe { crt_exit(code) }
    }

    pub(super) fn abort() -> ! {
        // SAFETY: see above.
        unsafe { crt_abort() }
    }

    pub(super) fn terminate_process(process: *mut c_void, code: u32) -> i32 {
        // SAFETY: see above.
        unsafe { TerminateProcess(process, code) }
    }

    pub(super) fn set_unhandled_exception_filter(filter: extern "system" fn(*const c_void) -> i32) {
        // SAFETY: our filter takes the exception pointers as an opaque pointer.
        unsafe {
            windows_sys::Win32::System::Diagnostics::Debug::SetUnhandledExceptionFilter(
                std::mem::transmute::<
                    extern "system" fn(*const c_void) -> i32,
                    windows_sys::Win32::System::Diagnostics::Debug::LPTOP_LEVEL_EXCEPTION_FILTER,
                >(filter),
            )
        };
    }

    pub(super) fn report_unhandled(info: *const c_void) {
        // SAFETY: the system's exception pointers, passed to the filter.
        unsafe { larp_loader::report_unhandled(info.cast()) };
    }

    pub(super) fn note_title_output(line: &str) {
        larp_loader::note_title_output(line);
    }

    /// Our caller's callers, as `module+rva`.
    pub(super) fn callers() -> String {
        let mut frames = [std::ptr::null_mut(); 12];
        // SAFETY: fills at most `frames.len()` return addresses.
        let n = unsafe {
            RtlCaptureStackBackTrace(
                2,
                frames.len() as u32,
                frames.as_mut_ptr(),
                std::ptr::null_mut(),
            )
        };
        let names: Vec<_> = frames[..usize::from(n)]
            .iter()
            .map(|&f| larp_loader::locate(f as usize))
            .collect();
        names.join(" < ")
    }
}

#[cfg(test)]
mod tests {
    use super::{host_abort_line, wide_to_code_page};

    #[test]
    fn module_filename_a_uses_the_requested_ansi_code_page() {
        assert_eq!(
            wide_to_code_page("C:\\Larp\\café.exe", 1252),
            b"C:\\Larp\\caf\xe9.exe"
        );
    }

    #[test]
    fn host_abort_line_names_both_ways_the_process_ends() {
        let stack = ["larp.exe+0x10".to_owned(), "ucrtbase.dll+0x20".to_owned()];
        let victim = std::thread::Builder::new().name("victim".to_owned());
        let (line, id) = victim
            .spawn(move || {
                let thread = std::thread::current();
                (host_abort_line(&thread, &stack), thread.id())
            })
            .unwrap()
            .join()
            .unwrap();
        assert_eq!(
            line,
            format!(
                "host abort (the process ends with exit code 3, or 0xC0000409 if the C runtime \
                 reports the fault) on thread {id:?} (victim): larp.exe+0x10 < ucrtbase.dll+0x20"
            )
        );
    }

    #[test]
    fn title_args_are_set_once() {
        super::set_title_args(
            std::path::Path::new(r"C:\first\game.exe"),
            &["-skipToIIS".to_owned()],
        );
        super::set_title_args(std::path::Path::new(r"C:\second\game.exe"), &[]);
        let argc = super::__p___argc();
        assert!(!argc.is_null());
        assert_eq!(unsafe { *argc }, 2);
        let argv = super::__p___argv();
        assert!(!argv.is_null());
        let first = unsafe { **argv };
        assert!(!first.is_null());
        assert_eq!(
            unsafe { std::ffi::CStr::from_ptr(first) }.to_string_lossy(),
            r"C:\first\game.exe"
        );
    }

    /// The losing closure never runs: counting builds proves a repeat
    /// `set_title_args` allocates nothing, which the first-call-wins
    /// assertion above cannot (the old allocate-then-set code leaked the
    /// second build while still keeping the first).
    #[test]
    fn repeat_title_args_builds_nothing() {
        use std::sync::atomic::{AtomicUsize, Ordering};
        let cell = std::sync::OnceLock::new();
        let builds = AtomicUsize::new(0);
        let first = super::init_once(&cell, || {
            builds.fetch_add(1, Ordering::SeqCst);
            2
        });
        let second = super::init_once(&cell, || {
            builds.fetch_add(1, Ordering::SeqCst);
            1
        });
        assert_eq!(*first, 2);
        assert!(std::ptr::eq(first, second));
        assert_eq!(builds.load(Ordering::SeqCst), 1);
    }
}
