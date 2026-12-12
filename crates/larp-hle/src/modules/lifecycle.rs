//! The title's life cycle. A console title is never told it is closing:
//! quitting it or launching a new game first suspends it (its suspend
//! routines run, and it has a second to save) and then ends the process.
//! Closing the title's window does the same here; a new launch then starts
//! `larp` again, which waits for this process to be gone.
#![allow(non_snake_case)]
#![allow(clippy::not_unsafe_ptr_arg_deref)]
#![allow(clippy::too_many_arguments)]

use std::collections::HashMap;
use std::ffi::c_void;
use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
use std::sync::{Condvar, LazyLock, Mutex};
use std::thread::ThreadId;
use std::time::Duration;

use windows_sys::Win32::Foundation::{
    GetLastError, HINSTANCE, HWND, LPARAM, LRESULT, RECT, SetLastError, WPARAM,
};
use windows_sys::Win32::System::Threading::{GetCurrentProcess, TerminateProcess};
use windows_sys::Win32::UI::WindowsAndMessaging::{self as wm, HMENU};
use windows_sys::core::{PCSTR, PCWSTR};

use crate::{HleModule, hle_export};

type Routine = extern "system" fn(quiesced: u8, context: *mut c_void);

// Port of VIctory's constrained-before-quiesced delivery. A desktop host
// does not deliver the constrained notification on a title window close.
type Registration = (usize, Routine, usize);
struct Subscribers {
    entries: Vec<Registration>,
    running: Vec<(usize, ThreadId)>,
}
struct Notifications {
    subscribers: Mutex<Subscribers>,
    done: Condvar,
}
impl Notifications {
    const fn new() -> Self {
        Self { subscribers: Mutex::new(Subscribers { entries: Vec::new(), running: Vec::new() }), done: Condvar::new() }
    }

    fn register(&self, routine: Option<Routine>, context: *mut c_void, out: *mut usize) -> u32 {
        let Some(routine) = routine else { return ERROR_INVALID_PARAMETER };
        if out.is_null() { return ERROR_INVALID_PARAMETER; }
        static NEXT: AtomicUsize = AtomicUsize::new(1);
        let id = NEXT.fetch_add(1, Ordering::Relaxed);
        let mut state = self.subscribers.lock().unwrap_or_else(|e| e.into_inner());
        // SAFETY: the title provides room for its token; publish it before the callback can run.
        unsafe { out.write(id) };
        state.entries.push((id, routine, context as usize));
        0
    }

    fn unregister(&self, id: usize) {
        let me = std::thread::current().id();
        let mut state = self.subscribers.lock().unwrap_or_else(|e| e.into_inner());
        state.entries.retain(|entry| entry.0 != id);
        while state.running.iter().any(|t| t.0 == id && t.1 != me) {
            state = self.done.wait(state).unwrap_or_else(|e| e.into_inner());
        }
    }

    fn notify(&self) {
        let ids: Vec<_> = self.subscribers.lock().unwrap_or_else(|e| e.into_inner()).entries.iter().map(|e| e.0).collect();
        let me = std::thread::current().id();
        for id in ids {
            let mut state = self.subscribers.lock().unwrap_or_else(|e| e.into_inner());
            let Some((_, routine, context)) = state.entries.iter().find(|e| e.0 == id).copied() else { continue };
            state.running.push((id, me));
            drop(state);
            routine(1, context as *mut c_void);
            let mut state = self.subscribers.lock().unwrap_or_else(|e| e.into_inner());
            if let Some(i) = state.running.iter().rposition(|v| *v == (id, me)) { state.running.swap_remove(i); }
            drop(state);
            self.done.notify_all();
        }
    }
}

static CONSTRAINED: Notifications = Notifications::new();
static ROUTINES: Notifications = Notifications::new();

fn constrain_then_suspend(constrained: &Notifications, suspend: &Notifications) {
    constrained.notify();
    suspend.notify();
}

#[cfg(test)]
mod suspend_tests {
    use super::*;

    #[test]
    fn constrain_precedes_quiesce_and_can_cancel_a_later_callback() {
        struct State { suspend: Notifications, cancel: usize, calls: Mutex<Vec<u8>> }
        extern "system" fn prepare(flag: u8, ctx: *mut c_void) {
            // SAFETY: these callbacks run on this test's thread while the state lives.
            let s = unsafe { &*ctx.cast::<State>() };
            s.calls.lock().unwrap().push(flag);
            s.suspend.unregister(s.cancel);
        }
        extern "system" fn save(flag: u8, ctx: *mut c_void) {
            // SAFETY: same caller-owned test context as `prepare`.
            unsafe { &*ctx.cast::<State>() }.calls.lock().unwrap().push(1 + flag);
        }
        let mut s = State { suspend: Notifications::new(), cancel: 0, calls: Default::default() };
        let ctx = std::ptr::from_mut(&mut s).cast();
        let constrained = Notifications::new();
        let mut id = 0;
        assert_eq!(constrained.register(Some(prepare), ctx, &mut id), 0);
        assert_eq!(s.suspend.register(Some(save), ctx, &mut s.cancel), 0);
        assert_eq!(s.suspend.register(Some(save), ctx, &mut id), 0);
        constrain_then_suspend(&constrained, &s.suspend);
        assert_eq!(*s.calls.lock().unwrap(), [1, 2]);
    }
}

/// How long the console lets suspend routines run before it ends the title.
const SUSPEND_DEADLINE: Duration = Duration::from_secs(1);

const ERROR_INVALID_PARAMETER: u32 = 87;

pub extern "system" fn RegisterAppStateChangeNotification(
    routine: Option<Routine>,
    context: *mut c_void,
    registration: *mut usize,
) -> u32 {
    ROUTINES.register(routine, context, registration)
}

pub extern "system" fn UnregisterAppStateChangeNotification(registration: usize) {
    ROUTINES.unregister(registration);
}

pub extern "system" fn RegisterAppConstrainedChangeNotification(
    routine: Option<Routine>, context: *mut c_void, registration: *mut usize,
) -> u32 {
    CONSTRAINED.register(routine, context, registration)
}

pub extern "system" fn UnregisterAppConstrainedChangeNotification(registration: usize) {
    CONSTRAINED.unregister(registration);
}

/// The window procedure each subclassed title window had before ours, keyed by
/// `hwnd as usize`. Kept in process-local storage rather than a Win32 window
/// property (`SetPropW`), because `SetPropW` allocates a global atom and fails
/// with `ERROR_NOT_ENOUGH_MEMORY` when the session's global atom table is
/// exhausted (#2155).
static TITLE_PROCS: LazyLock<Mutex<HashMap<usize, isize>>> =
    LazyLock::new(|| Mutex::new(HashMap::new()));

pub extern "system" fn CreateWindowExW(
    ex_style: u32,
    class: PCWSTR,
    name: PCWSTR,
    style: u32,
    x: i32,
    y: i32,
    width: i32,
    height: i32,
    parent: HWND,
    menu: HMENU,
    instance: HINSTANCE,
    param: *const c_void,
) -> HWND {
    let (x, y, width, height) = fit(parent, x, y, width, height);
    // SAFETY: the title's own arguments, forwarded (the size fitted).
    let hwnd = unsafe {
        wm::CreateWindowExW(
            ex_style, class, name, style, x, y, width, height, parent, menu, instance, param,
        )
    };
    hook(hwnd);
    hwnd
}

/// See [`CreateWindowExW`].
pub extern "system" fn CreateWindowExA(
    ex_style: u32,
    class: PCSTR,
    name: PCSTR,
    style: u32,
    x: i32,
    y: i32,
    width: i32,
    height: i32,
    parent: HWND,
    menu: HMENU,
    instance: HINSTANCE,
    param: *const c_void,
) -> HWND {
    let (x, y, width, height) = fit(parent, x, y, width, height);
    // SAFETY: the title's own arguments, forwarded (the size fitted).
    let hwnd = unsafe {
        wm::CreateWindowExA(
            ex_style, class, name, style, x, y, width, height, parent, menu, instance, param,
        )
    };
    hook(hwnd);
    hwnd
}

/// A console title sizes its window to its render target (
/// the title: 3840x2160 on a Series X), which can exceed the host's screen.
/// A top-level window larger than the work area is shrunk to fit, keeping
/// its proportions, and centred; what it shows is scaled to it (the swap
/// chain stretches).
fn fit(parent: HWND, x: i32, y: i32, width: i32, height: i32) -> (i32, i32, i32, i32) {
    let mut area = RECT::default();
    // SAFETY: `area` receives the primary monitor's work area.
    let known =
        unsafe { wm::SystemParametersInfoW(wm::SPI_GETWORKAREA, 0, (&raw mut area).cast(), 0) };
    let fitted = fit_into(&area, width, height);
    if !parent.is_null() || known == 0 || fitted == (width, height) {
        return (x, y, width, height);
    }
    tracing::debug!(width, height, to = ?fitted, "title window: fitted to the screen");
    let (w, h) = fitted;
    let left = area.left + (area.right - area.left - w) / 2;
    let top = area.top + (area.bottom - area.top - h) / 2;
    (left, top, w, h)
}

/// `width` x `height` scaled down to fit `area`, or unchanged if it fits
/// (or is `CW_USEDEFAULT`).
fn fit_into(area: &RECT, width: i32, height: i32) -> (i32, i32) {
    let (aw, ah) = (area.right - area.left, area.bottom - area.top);
    if width <= 0 || height <= 0 || aw <= 0 || ah <= 0 || (width <= aw && height <= ah) {
        return (width, height);
    }
    let scale = f64::min(
        f64::from(aw) / f64::from(width),
        f64::from(ah) / f64::from(height),
    );
    (
        (f64::from(width) * scale) as i32,
        (f64::from(height) * scale) as i32,
    )
}

/// Puts our procedure in front of the title's.
fn hook(hwnd: HWND) {
    #[cfg(windows)]
    {
        larp_gpu::on_presenter_message(Some(super::gameinput::mouse::handle_window_message));
    }
    if hwnd.is_null() {
        return;
    }
    let ours = window_proc as *const () as isize;
    // SAFETY: a window this thread just created. The title's procedure is
    // recorded before installing `window_proc`, so every forwarded message
    // reaches it without relying on Win32 window properties (`SetPropW`).
    unsafe {
        let previous = wm::GetWindowLongPtrW(hwnd, wm::GWLP_WNDPROC);
        if previous == 0 || previous == ours {
            return;
        }
        TITLE_PROCS
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .insert(hwnd as usize, previous);
        SetLastError(0);
        let replaced = wm::SetWindowLongPtrW(hwnd, wm::GWLP_WNDPROC, ours);
        if replaced == 0 && GetLastError() != 0 {
            TITLE_PROCS
                .lock()
                .unwrap_or_else(|e| e.into_inner())
                .remove(&(hwnd as usize));
            tracing::warn!(
                hwnd = hwnd as usize,
                error = %std::io::Error::last_os_error(),
                "title window: failed to install window procedure; leaving original intact"
            );
            return;
        }
        if replaced != 0 && replaced != previous && replaced != ours {
            TITLE_PROCS
                .lock()
                .unwrap_or_else(|e| e.into_inner())
                .insert(hwnd as usize, replaced);
        }
        let brush = wm::GetClassLongPtrW(hwnd, wm::GCLP_HBRBACKGROUND);
        tracing::debug!(
            brush = format_args!("{brush:#x}"),
            "title window: its class's background brush (erased black instead)"
        );
    }
    super::theme::apply(hwnd);
    detach_ime(hwnd);
}

/// Detaches the Windows IME from `hwnd` so CJK input methods (MS Pinyin,
/// Sogou, etc.) never pop up candidate boxes or intercept WASD/Shift keys
/// during gameplay. Opt out with `LARP_IME_DETACH=0`.
fn detach_ime(hwnd: HWND) {
    static ENABLED: std::sync::OnceLock<bool> = std::sync::OnceLock::new();
    let enabled = *ENABLED.get_or_init(|| {
        std::env::var("LARP_IME_DETACH").ok().as_deref().map(str::trim) != Some("0")
    });
    if !enabled || hwnd.is_null() {
        return;
    }
    #[link(name = "imm32")]
    unsafe extern "system" {
        fn ImmAssociateContextEx(hwnd: HWND, himc: *mut c_void, flags: u32) -> i32;
    }
    // SAFETY: `hwnd` is a valid window handle on this thread; passing a null
    // HIMC with flags=0 detaches the IME only from this window.
    unsafe {
        let _ = ImmAssociateContextEx(hwnd, std::ptr::null_mut(), 0);
    }
}

extern "system" fn window_proc(
    hwnd: HWND,
    message: u32,
    wparam: WPARAM,
    lparam: LPARAM,
) -> LRESULT {
    // Both direct `WM_CLOSE` (`Process.CloseMainWindow`, `taskkill` without
    // `/F`) and system close commands can arrive for any hooked window. Only
    // a close addressed to the title's presentation window ends the title.
    let close_target = is_close_request(message, wparam) && larp_gpu::is_title_window(hwnd);
    if let Some(why) = close_request(message, wparam, close_target) {
        end_title(why, Box::new(|| {}));
        return 0;
    }
    // Alt or F10 puts a window into menu mode: the system runs a modal menu
    // loop on the thread that owns the window, which is the title's. The
    // title then stops (no frames, no input) until a key ends the loop, and
    // nothing shows it, since the window has no menu bar;
    // the title aborts itself about half a minute later. A console has no window
    // menu. The mouse still opens it from the title bar.
    if message == wm::WM_SYSCOMMAND && wparam & 0xFFF0 == wm::SC_KEYMENU as usize {
        return 0;
    }
    // Alt+Enter is the layer's (a console title has no such key): the
    // window the picture is shown in becomes a borderless one over its
    // monitor, or goes back.
    if message == wm::WM_SETTINGCHANGE {
        super::theme::apply_for_setting(hwnd, lparam);
    }
    if message == wm::WM_SETFOCUS {
        detach_ime(hwnd);
    }
    if larp_gpu::alt_enter(hwnd, message, wparam, lparam) {
        return 0;
    }
    // Never the title class's brush (often white) under the picture.
    if larp_gpu::erase_background(hwnd, message, wparam) {
        return 1;
    }
    if super::gameinput::mouse::handle_window_message(hwnd, message, wparam, lparam) {
        // DefWindowProc asks the parent first and honors its cursor only on TRUE.
        return isize::from(message == wm::WM_SETCURSOR);
    }
    let title = {
        let mut procs = TITLE_PROCS.lock().unwrap_or_else(|e| e.into_inner());
        if message == wm::WM_NCDESTROY {
            // Retire the presentation window if this is it (a compare-exchange
            // inside `window_destroyed`, so a newer replacement is untouched),
            // then drop this window's saved original procedure below.
            larp_gpu::window_destroyed(hwnd);
            procs.remove(&(hwnd as usize))
        } else {
            procs.get(&(hwnd as usize)).copied()
        }
    };
    // SAFETY: `title` is the procedure or Win32 ANSI/Unicode call-proc token
    // saved by `hook`. Fall back to `DefWindowProcW` if absent rather than
    // calling `CallWindowProcW(NULL, ...)`.
    unsafe {
        match title.filter(|&p| p != 0) {
            Some(proc) => {
                let proc = std::mem::transmute::<isize, wm::WNDPROC>(proc);
                wm::CallWindowProcW(proc, hwnd, message, wparam, lparam)
            }
            None => wm::DefWindowProcW(hwnd, message, wparam, lparam),
        }
    }
}

static ENDING: AtomicBool = AtomicBool::new(false);

/// Whether final shutdown has started, including the title's suspend callbacks.
pub fn title_ending() -> bool {
    ENDING.load(Ordering::Acquire)
}

/// Whether `message` is a direct close or a masked system close command.
fn is_close_request(message: u32, wparam: WPARAM) -> bool {
    message == wm::WM_CLOSE
        || (message == wm::WM_SYSCOMMAND && wparam & 0xFFF0 == wm::SC_CLOSE as usize)
}

/// How a close asked of the window is logged, if `message` is one and `close_target`
/// says it was sent to the title's window: a user close (`WM_SYSCOMMAND`/`SC_CLOSE`)
/// or a `WM_CLOSE` sent by another program (`Process.CloseMainWindow`, `taskkill`
/// without `/F`). Helper/child windows are ignored.
fn close_request(message: u32, wparam: WPARAM, close_target: bool) -> Option<&'static str> {
    match message {
        wm::WM_SYSCOMMAND if close_target && wparam & 0xFFF0 == wm::SC_CLOSE as usize => Some("window closed"),
        wm::WM_CLOSE if close_target => Some("window closed (WM_CLOSE)"),
        _ => None,
    }
}

/// Suspends the title as the console does when it ends it, runs `then`
/// (once), then ends the process. Returns at once; later calls do nothing.
pub(crate) fn end_title(why: &'static str, then: Box<dyn FnOnce() + Send>) {
    if ENDING.swap(true, Ordering::SeqCst) {
        return;
    }
    tracing::info!("title: constraining then suspending ({why})");
    // Whoever comes first (the routines or the deadline) runs `then`; the
    // other waits for it, so the process never ends halfway through.
    let then = std::sync::Arc::new(Mutex::new(Some(then)));
    let finish = move |how: &str| {
        let mut then = then.lock().unwrap_or_else(|e| e.into_inner());
        tracing::info!("title: ending ({how})");
        if let Some(then) = then.take() {
            then();
        }
        end();
    };
    let late = finish.clone();
    // Not on the calling thread: titles hand the suspend to their window
    // thread and wait for it inside the routine.
    std::thread::spawn(move || {
        larp_tracy::thread_name("larp: title suspend routines");
        super::placement::title_thread();
        constrain_then_suspend(&CONSTRAINED, &ROUTINES);
        finish("suspended");
    });
    std::thread::spawn(move || {
        std::thread::sleep(SUSPEND_DEADLINE);
        late("did not finish suspending in time");
    });
}

/// Set in the environment of a relaunched `larp`: an inherited handle
/// of the process it replaces.
const RELAUNCHED_FROM: &str = "LARP_RELAUNCHED_FROM";

/// Starts `larp` again with `args` (after the title has suspended); the
/// new process waits until this one has ended.
pub(crate) fn relaunch(args: Vec<std::ffi::OsString>) {
    let spawned = std::env::current_exe().and_then(|exe| {
        let mut command = std::process::Command::new(exe);
        command.args(&args);
        spawn_after_us(command)
    });
    match spawned {
        Ok(child) => tracing::info!(pid = child.id(), ?args, "relaunch: started"),
        Err(e) => tracing::warn!(%e, "relaunch: failed, the title just ends"),
    }
}

/// Starts `command`, a `larp` that waits (30 s at most,
/// [`wait_for_previous`]) until this process has ended before it reads
/// anything of the title's or the layer's. Nothing is started if the
/// handle it would wait on cannot be made: a new run that did not wait
/// could read the files this one is still writing.
pub(crate) fn spawn_after_us(command: std::process::Command) -> std::io::Result<std::process::Child> {
    use windows_sys::Win32::Foundation::{CloseHandle, DUPLICATE_SAME_ACCESS, DuplicateHandle, HANDLE};
    let own = || {
        let mut me: HANDLE = std::ptr::null_mut();
        // SAFETY: an inheritable duplicate of our own process handle.
        let made = unsafe {
            DuplicateHandle(GetCurrentProcess(), GetCurrentProcess(), GetCurrentProcess(), &mut me, 0, 1, DUPLICATE_SAME_ACCESS)
        };
        if made == 0 { Err(std::io::Error::last_os_error()) } else { Ok(me as usize) }
    };
    // SAFETY: the duplicate made above, which no child holds.
    spawn_after(command, own, |me| unsafe {
        CloseHandle(me as HANDLE);
    })
}

/// [`spawn_after_us`] with the handle's making (`own`) and closing
/// (`close`, for a child that could not be started) given. A
/// [`RELAUNCHED_FROM`] this process inherited is not passed on: it names a
/// handle of the run before this one.
fn spawn_after(
    mut command: std::process::Command,
    own: impl FnOnce() -> std::io::Result<usize>,
    close: impl FnOnce(usize),
) -> std::io::Result<std::process::Child> {
    command.env_remove(RELAUNCHED_FROM);
    let me = own()?;
    command.env(RELAUNCHED_FROM, me.to_string());
    let child = command.spawn();
    // Our duplicate: the child has its own inherited copy by now (or never
    // started), so this process's handle always goes back (#4970).
    close(me);
    child
}

#[cfg(test)]
mod spawn_tests {
    use super::{RELAUNCHED_FROM, spawn_after};

    /// A command that leaves `marker` behind if it runs, with what it saw
    /// of [`RELAUNCHED_FROM`].
    fn marking(marker: &std::path::Path) -> std::process::Command {
        let mut command = std::process::Command::new("cmd");
        // Raw: cmd reads its own quoting, not the escapes `arg` writes.
        std::os::windows::process::CommandExt::raw_arg(&mut command, format!("/c echo [%{RELAUNCHED_FROM}%]> \"{}\"", marker.display()));
        command
    }

    fn marker(name: &str) -> std::path::PathBuf {
        let path = std::env::temp_dir().join(format!("larp-spawn-{name}-{}", std::process::id()));
        let _ = std::fs::remove_file(&path);
        path
    }

    #[test]
    fn no_run_is_started_when_the_handle_it_waits_on_cannot_be_made() {
        let path = marker("refused");
        let mut closed = false;
        let spawned = spawn_after(marking(&path), || Err(std::io::Error::from_raw_os_error(8)), |_| closed = true);
        assert_eq!(spawned.err().and_then(|e| e.raw_os_error()), Some(8));
        assert!(!closed, "nothing was made, so nothing is closed");
        std::thread::sleep(std::time::Duration::from_millis(300));
        assert!(!path.exists(), "a child ran without the handle");
    }

    #[test]
    fn a_started_run_is_given_this_run_s_handle_and_not_an_inherited_one() {
        let path = marker("started");
        let mut command = marking(&path);
        command.env(RELAUNCHED_FROM, "999");
        let mut closed = None;
        let mut child = spawn_after(command, || Ok(1234), |me| closed = Some(me)).expect("spawn");
        assert_eq!(closed, Some(1234), "parent closes its duplicate after spawn");
        assert!(child.wait().expect("wait").success());
        let seen = std::fs::read_to_string(&path).expect("marker");
        let _ = std::fs::remove_file(&path);
        assert_eq!(seen.trim(), "[1234]");
    }

    #[test]
    fn the_handle_is_closed_when_the_run_cannot_be_started() {
        let mut closed = None;
        let command = std::process::Command::new("larp-no-such-program-to-start");
        assert!(spawn_after(command, || Ok(77), |me| closed = Some(me)).is_err());
        assert_eq!(closed, Some(77));
    }
}

/// In a relaunched `larp`: waits (30 s at most) for the process it
/// replaces to be gone, so the two never share the title's files.
pub fn wait_for_previous() {
    use windows_sys::Win32::Foundation::{CloseHandle, HANDLE};
    use windows_sys::Win32::System::Threading::WaitForSingleObject;
    let Some(handle) = std::env::var(RELAUNCHED_FROM)
        .ok()
        .and_then(|h| h.parse::<usize>().ok())
    else {
        return;
    };
    // SAFETY: removing our own variable before any other thread reads it.
    unsafe { std::env::remove_var(RELAUNCHED_FROM) };
    let handle = handle as HANDLE;
    // SAFETY: the inherited process handle the previous process gave us.
    unsafe {
        WaitForSingleObject(handle, 30_000);
        CloseHandle(handle);
    }
}

/// Hooks that run once when an orderly shutdown begins. `end` runs them
/// before `TerminateProcess`, which skips any cleanup that would otherwise
/// run after `run` returns.
static ORDERLY_SHUTDOWN: Mutex<Vec<Box<dyn FnOnce() + Send>>> = Mutex::new(Vec::new());
static ORDERLY_SHUTDOWN_RAN: AtomicBool = AtomicBool::new(false);

/// Registers `hook` to run once when an orderly shutdown begins, before the
/// process terminates. A hook runs on the thread that ends the title; keep
/// it quick and non-panicking. Register before the title can end: a hook
/// registered after the shutdown began never runs.
pub fn on_orderly_shutdown(hook: Box<dyn FnOnce() + Send>) {
    ORDERLY_SHUTDOWN
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .push(hook);
}

/// Runs the registered orderly-shutdown hooks, each exactly once, in
/// registration order. `end` calls this before `TerminateProcess`; it is
/// separate so tests can exercise the cleanup without ending the process.
pub fn run_orderly_shutdown_hooks() {
    if ORDERLY_SHUTDOWN_RAN.swap(true, Ordering::SeqCst) {
        return;
    }
    let hooks = std::mem::take(&mut *ORDERLY_SHUTDOWN.lock().unwrap_or_else(|e| e.into_inner()));
    for hook in hooks {
        hook();
    }
}

fn end() {
    // The next start must not see cleanup this process owes it (the crash
    // marker, for one): TerminateProcess skips everything after `run`
    // returns, so the hooks run here, before the process ends.
    run_orderly_shutdown_hooks();
    crate::playtime::checkpoint();
    // Release any stiff DualSense triggers and stop pad rumble before terminating.
    super::gameinput::shutdown();
    // Compiled host pipelines kept for the next run.
    larp_gpu::pipeline::save_pipeline_cache();
    // SAFETY: ends this process, as the console ends a suspended title.
    unsafe { TerminateProcess(GetCurrentProcess(), 0) };
}

pub(crate) fn module() -> HleModule {
    HleModule {
        name: "lifecycle",
        dlls: &[
            "api-ms-win-core-psm-appnotify-*",
            "ext-ms-win-rtcore-ntuser-window-*",
        ],
        exports: vec![
            hle_export!(RegisterAppStateChangeNotification),
            hle_export!(UnregisterAppStateChangeNotification),
            hle_export!(RegisterAppConstrainedChangeNotification),
            hle_export!(UnregisterAppConstrainedChangeNotification),
            hle_export!(CreateWindowExW),
            hle_export!(CreateWindowExA),
        ],
    }
}

#[cfg(test)]
mod wndproc_tests {
    use super::*;
    use std::ffi::CString;
    use windows_sys::Win32::Graphics::Gdi::{
        BeginPaint, EndPaint, GetUpdateRect, InvalidateRect, PAINTSTRUCT,
    };
    use windows_sys::Win32::System::LibraryLoader::GetModuleHandleA;
    use windows_sys::core::w;

    const CUSTOM_MSG: u32 = wm::WM_APP + 0x42;
    static PAINT_COUNT: AtomicUsize = AtomicUsize::new(0);
    static CUSTOM_COUNT: AtomicUsize = AtomicUsize::new(0);

    extern "system" fn ansi_title_proc(
        hwnd: HWND,
        message: u32,
        wparam: WPARAM,
        lparam: LPARAM,
    ) -> LRESULT {
        if message == wm::WM_PAINT {
            PAINT_COUNT.fetch_add(1, Ordering::SeqCst);
            let mut ps = PAINTSTRUCT::default();
            // SAFETY: valid HWND inside WM_PAINT.
            unsafe {
                BeginPaint(hwnd, &mut ps);
                EndPaint(hwnd, &ps);
            }
            return 0;
        }
        if message == CUSTOM_MSG {
            CUSTOM_COUNT.fetch_add(1, Ordering::SeqCst);
            return 0x1234;
        }
        // SAFETY: forwarding unhandled messages to the ANSI default procedure.
        unsafe { wm::DefWindowProcA(hwnd, message, wparam, lparam) }
    }

    #[test]
    fn subclassed_ansi_window_forwards_paint_and_cleans_up_without_window_props() {
        // `CreateWindowExA` hooks the window into `mouse::handle_window_message`
        // and registers the presenter callback; serialize with `mouse` tests that
        // install process-global `MockOsGuard` / capture state under `MOUSE_TEST_LOCK`.
        let _mouse_guard = crate::modules::gameinput::mouse::test_lock();
        PAINT_COUNT.store(0, Ordering::SeqCst);
        CUSTOM_COUNT.store(0, Ordering::SeqCst);

        let class_name = CString::new(format!("larp_lifecycle_test_{}", std::process::id())).unwrap();
        // SAFETY: registering a temporary ANSI window class for this test process.
        let instance = unsafe { GetModuleHandleA(std::ptr::null()) };
        let wc = wm::WNDCLASSA {
            lpfnWndProc: Some(ansi_title_proc),
            hInstance: instance,
            lpszClassName: class_name.as_ptr().cast(),
            ..Default::default()
        };
        let atom = unsafe { wm::RegisterClassA(&wc) };
        assert_ne!(atom, 0, "RegisterClassA failed: {}", std::io::Error::last_os_error());

        // CreateWindowExA hooks the window via `hook(hwnd)` and produces a
        // Win32 ANSI->Unicode call-proc handle from `GetWindowLongPtrW`.
        let hwnd = CreateWindowExA(
            0,
            class_name.as_ptr().cast(),
            c"larp-test".as_ptr().cast(),
            wm::WS_OVERLAPPEDWINDOW,
            0,
            0,
            64,
            64,
            std::ptr::null_mut(),
            std::ptr::null_mut(),
            instance,
            std::ptr::null(),
        );
        assert!(!hwnd.is_null(), "CreateWindowExA failed: {}", std::io::Error::last_os_error());

        // Must not depend on `SetPropW(hwnd, L"larp.wndproc", ...)`.
        // SAFETY: querying property on a live HWND we own.
        assert!(unsafe { wm::GetPropW(hwnd, w!("larp.wndproc")) }.is_null());

        // Invalidate and dispatch WM_PAINT: must reach `ansi_title_proc` and
        // clear the pending update region.
        // SAFETY: valid HWND we own.
        unsafe {
            InvalidateRect(hwnd, std::ptr::null(), 0);
            wm::SendMessageW(hwnd, wm::WM_PAINT, 0, 0);
        }
        assert_eq!(PAINT_COUNT.load(Ordering::SeqCst), 1);
        let mut rect = RECT::default();
        // SAFETY: valid HWND we own.
        assert_eq!(unsafe { GetUpdateRect(hwnd, &mut rect, 0) }, 0, "update region must be validated");

        // Custom message reaches the original ANSI procedure.
        // SAFETY: valid HWND we own.
        assert_eq!(unsafe { wm::SendMessageW(hwnd, CUSTOM_MSG, 0, 0) }, 0x1234);
        assert_eq!(CUSTOM_COUNT.load(Ordering::SeqCst), 1);

        // Hooking the same window a second time must be a no-op (no recursion).
        hook(hwnd);
        // SAFETY: valid HWND we own.
        assert_eq!(unsafe { wm::SendMessageW(hwnd, CUSTOM_MSG, 0, 0) }, 0x1234);
        assert_eq!(CUSTOM_COUNT.load(Ordering::SeqCst), 2);

        // Destroying the window removes its entry on WM_NCDESTROY.
        // SAFETY: valid HWND we own.
        assert_ne!(unsafe { wm::DestroyWindow(hwnd) }, 0);
        assert!(
            !TITLE_PROCS.lock().unwrap_or_else(|e| e.into_inner()).contains_key(&(hwnd as usize)),
            "WM_NCDESTROY must remove the TITLE_PROCS entry"
        );

        // SAFETY: unregistering our test class after its window is destroyed.
        unsafe { wm::UnregisterClassA(class_name.as_ptr().cast(), instance) };
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use windows_sys::core::w;

    #[test]
    fn direct_and_system_close_requests_are_recognized_and_target_filtered() {
        assert!(is_close_request(wm::WM_CLOSE, 0));
        assert!(is_close_request(wm::WM_SYSCOMMAND, wm::SC_CLOSE as usize | 1));
        assert!(!is_close_request(wm::WM_SYSCOMMAND, wm::SC_MINIMIZE as usize));
        assert!(!is_close_request(wm::WM_SYSCOMMAND, wm::SC_KEYMENU as usize));
        assert!(!is_close_request(wm::WM_NCDESTROY, wm::SC_CLOSE as usize));
        assert_eq!(
            close_request(wm::WM_SYSCOMMAND, wm::SC_CLOSE as usize, true),
            Some("window closed")
        );
        assert_eq!(
            close_request(wm::WM_SYSCOMMAND, (wm::SC_CLOSE as usize) | 0x4, true),
            Some("window closed")
        );
        assert_eq!(
            close_request(wm::WM_CLOSE, 0, true),
            Some("window closed (WM_CLOSE)")
        );
        assert_eq!(close_request(wm::WM_SYSCOMMAND, wm::SC_CLOSE as usize, false), None);
        assert_eq!(close_request(wm::WM_CLOSE, 0, false), None);
        assert_eq!(close_request(wm::WM_SYSCOMMAND, wm::SC_MINIMIZE as usize, true), None);
    }

    struct Window(HWND);

    impl Window {
        fn new(parent: HWND, style: u32) -> Self {
            // SAFETY: a predefined STATIC class and NUL-terminated names; `parent`
            // is null or a live window; no creation data is used.
            let hwnd = unsafe {
                wm::CreateWindowExW(
                    0,
                    w!("STATIC"),
                    w!("larp lifecycle test"),
                    style,
                    0,
                    0,
                    1,
                    1,
                    parent,
                    std::ptr::null_mut(),
                    std::ptr::null_mut(),
                    std::ptr::null(),
                )
            };
            assert!(!hwnd.is_null());
            Self(hwnd)
        }
    }

    impl Drop for Window {
        fn drop(&mut self) {
            // SAFETY: destroy this test's own window once, after its children drop first.
            let _ = unsafe { wm::DestroyWindow(self.0) };
        }
    }

    /// Real windows fall into the ancestry categories the close-target
    /// predicate (`is_title_window` in `larp-gpu`) distinguishes: an owned
    /// top-level window has an owner but is its own root, a child is not
    /// its own root, and an unowned top-level window is its own root.
    /// This pins only those categories against User32; the recorded-HWND
    /// routing itself is exercised in `larp-gpu`'s host tests
    /// (`recorded_real_hwnd_is_the_only_close_target_and_survives_late_destroy`).
    #[test]
    fn real_windows_have_the_ancestry_categories_close_targeting_uses() {
        let owner = Window::new(std::ptr::null_mut(), wm::WS_OVERLAPPED);
        let presentation = Window::new(owner.0, wm::WS_POPUP); // owned top-level, not a child
        let helper = Window::new(owner.0, wm::WS_POPUP); // owned top-level helper
        let secondary = Window::new(std::ptr::null_mut(), wm::WS_OVERLAPPED); // unowned top-level helper
        let child = Window::new(owner.0, wm::WS_CHILD);

        // SAFETY: all windows are live; `GetParent` and `GetAncestor` only read User32 ancestry.
        unsafe {
            assert!(wm::GetParent(presentation.0) == owner.0);
            assert!(wm::GetAncestor(owner.0, wm::GA_ROOT) == owner.0);
            assert!(wm::GetAncestor(presentation.0, wm::GA_ROOT) == presentation.0);
            assert!(wm::GetAncestor(helper.0, wm::GA_ROOT) == helper.0);
            assert!(wm::GetAncestor(secondary.0, wm::GA_ROOT) == secondary.0);
            assert!(wm::GetAncestor(child.0, wm::GA_ROOT) == owner.0);
            assert!(wm::GetAncestor(child.0, wm::GA_ROOT) != child.0);
        }
    }
}

#[cfg(test)]
mod erase_tests {
    use super::*;
    use windows_sys::Win32::Graphics::Gdi::{
        CreateCompatibleBitmap, CreateCompatibleDC, DeleteDC, DeleteObject, GetDC, GetPixel,
        GetStockObject, PatBlt, ReleaseDC, SelectObject, WHITE_BRUSH, WHITENESS,
    };
    use windows_sys::Win32::System::LibraryLoader::GetModuleHandleW;
    use windows_sys::core::w;

    extern "system" fn default_proc(
        hwnd: HWND,
        message: u32,
        wparam: WPARAM,
        lparam: LPARAM,
    ) -> LRESULT {
        // SAFETY: the system's default procedure for the test window.
        unsafe { wm::DefWindowProcW(hwnd, message, wparam, lparam) }
    }

    /// A title window whose class erases with a white brush (as
    /// `COLOR_WINDOW + 1` is in the light theme), made through the layer's
    /// `CreateWindowExW` so `hook` puts our procedure in front of the
    /// title's, is erased black; the title's procedure alone would paint
    /// the class's brush.
    #[test]
    fn a_title_window_with_a_white_class_brush_is_erased_black() {
        // SAFETY: a class and a hidden window of this test's thread, a
        // memory device context, all released before the test ends.
        unsafe {
            let instance = GetModuleHandleW(std::ptr::null());
            let class_name = w!("larp-test-white-brush");
            let class = wm::WNDCLASSEXW {
                cbSize: size_of::<wm::WNDCLASSEXW>() as u32,
                lpfnWndProc: Some(default_proc),
                hInstance: instance,
                hbrBackground: GetStockObject(WHITE_BRUSH),
                lpszClassName: class_name,
                ..std::mem::zeroed()
            };
            assert_ne!(wm::RegisterClassExW(&class), 0);
            let hwnd = super::CreateWindowExW(
                0,
                class_name,
                w!("larp test"),
                wm::WS_OVERLAPPEDWINDOW,
                0,
                0,
                96,
                72,
                std::ptr::null_mut(),
                std::ptr::null_mut(),
                instance,
                std::ptr::null(),
            );
            assert!(!hwnd.is_null());
            assert_eq!(
                wm::GetWindowLongPtrW(hwnd, wm::GWLP_WNDPROC),
                window_proc as *const () as isize,
                "the layer's CreateWindowExW hooked the window"
            );
            let title = TITLE_PROCS
                .lock()
                .unwrap_or_else(|e| e.into_inner())
                .get(&(hwnd as usize))
                .copied()
                .expect("the title's own procedure is kept for forwarding");
            assert_eq!(title, default_proc as *const () as isize);
            let screen = GetDC(hwnd);
            let dc = CreateCompatibleDC(screen);
            let bitmap = CreateCompatibleBitmap(screen, 96, 72);
            let old = SelectObject(dc, bitmap);

            assert_ne!(PatBlt(dc, 0, 0, 96, 72, WHITENESS), 0);
            let title = std::mem::transmute::<isize, wm::WNDPROC>(title);
            assert_ne!(
                wm::CallWindowProcW(title, hwnd, wm::WM_ERASEBKGND, dc as usize, 0),
                0
            );
            assert_ne!(
                GetPixel(dc, 4, 4),
                0,
                "the title's own procedure paints its class's (white) brush"
            );

            assert_ne!(PatBlt(dc, 0, 0, 96, 72, WHITENESS), 0);
            assert_eq!(wm::SendMessageW(hwnd, wm::WM_ERASEBKGND, dc as usize, 0), 1);
            assert_eq!(
                GetPixel(dc, 4, 4),
                0,
                "erased black through the layer's procedure"
            );

            SelectObject(dc, old);
            DeleteObject(bitmap);
            DeleteDC(dc);
            ReleaseDC(hwnd, screen);
            wm::DestroyWindow(hwnd);
            wm::UnregisterClassW(class_name, instance);
        }
    }
}

#[cfg(test)]
mod orderly_shutdown_tests {
    use super::*;
    use std::sync::atomic::AtomicUsize;

    // The hook registry is process-wide and this is its only test, so the
    // state stays isolated (AGENTS.md testing rule). `end` itself is not
    // called here: TerminateProcess would end the test process with it.
    static RUNS: AtomicUsize = AtomicUsize::new(0);

    #[test]
    fn orderly_shutdown_hooks_run_exactly_once_in_registration_order() {
        RUNS.store(0, Ordering::SeqCst);
        let order = std::sync::Arc::new(std::sync::Mutex::new(Vec::new()));
        for name in ["first", "second", "third"] {
            let order = order.clone();
            on_orderly_shutdown(Box::new(move || {
                RUNS.fetch_add(1, Ordering::SeqCst);
                order.lock().unwrap_or_else(|e| e.into_inner()).push(name);
            }));
        }

        run_orderly_shutdown_hooks();
        assert_eq!(RUNS.load(Ordering::SeqCst), 3, "each hook ran once");
        assert_eq!(
            *order.lock().unwrap_or_else(|e| e.into_inner()),
            ["first", "second", "third"],
            "hooks ran in registration order"
        );

        // A second call is a no-op: the process ends after the first, and
        // no hook runs twice.
        run_orderly_shutdown_hooks();
        assert_eq!(RUNS.load(Ordering::SeqCst), 3, "no hook ran twice");
    }
}
