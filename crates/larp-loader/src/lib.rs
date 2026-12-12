//! Runs a title's original x86-64 code natively, inside our process.
//!
//! Xbox Series X|S executables are x86-64 PE32+ images built for a Zen 2
//! CPU, so the machine code needs no translation. What differs is the
//! platform underneath, so the loader's job is to:
//!
//! 1. [`prepare()`] a lightly patched copy of the image (pure): mark
//!    it as a DLL, remove its entry point and import directory, and detach
//!    its TLS callbacks, so the Windows loader maps it, relocates it,
//!    allocates its static TLS and registers its unwind tables, but runs
//!    none of its code and resolves none of its imports;
//! 2. load that copy as a real module (debuggers, profilers, crash dumps
//!    and stack walks all see it);
//! 3. map the DLLs the title ships beside it the same way
//!    (`load_title_dlls`);
//! 4. bind every import ourselves through an [`ImportResolver`], our
//!    runtime (`larp-hle`), the host or the title's DLLs, and route
//!    anything unresolved to a generated stub that reports exactly what
//!    was called;
//! 5. initialise the title's DLLs, then run TLS callbacks and the entry
//!    point on a thread with the stack size the image asks for; from then
//!    on, pass every thread start and end on to the attached images.

/// `println!`, `eprintln!` and `eprint!` for this crate, over
/// `larp_core::out`: the standard ones panic when the write fails (a
/// closed pipe, a full disk). The crash report and the threads' stacks
/// are said from here, in a process that is already going down, where a
/// second panic would lose the report. Defined before the modules, so
/// every one of them says its lines through these. (Tests keep the
/// standard ones, whose lines the test harness captures.)
#[cfg(not(test))]
#[allow(unused_macros)]
macro_rules! println {
    ($($line:tt)*) => {
        ::larp_core::out::stdout(format_args!($($line)*))
    };
}
#[cfg(not(test))]
macro_rules! eprintln {
    ($($line:tt)*) => {
        ::larp_core::out::stderr(format_args!($($line)*))
    };
}
#[cfg(not(test))]
macro_rules! eprint {
    ($($text:tt)*) => {
        ::larp_core::out::stderr_text(format_args!($($text)*))
    };
}

mod console_insn;
mod crash;
mod detour;
mod hooks;
pub mod prepare;
pub mod ps5_rumble;
mod after;
pub mod callhook;
mod relocate;
mod replay;
pub mod resolve;
pub mod rt_preset;
mod stacks;
mod threads;
mod thunks;
mod tls;
#[cfg(feature = "diagnostics")]
mod tls_watch;
pub mod vehicle_notch;
mod windows;

pub use crash::{
    locate, log_crash, log_crashes_to, note_title_output, report_crashes, report_unhandled,
};
pub use after::call_after;
pub use detour::{DetourError, call_site, call_stub, detour, near_data, patch, replace};
pub use prepare::{PrepareError, PreparedImage, prepare};
pub use relocate::{MoveError, Moved, function_ends, move_data};
pub use replay::{MAX_ADDED, detour_found, replay_bytes, replay_dirty, replay_for, replay_install, replayed};
pub use hooks::{watchdog_heartbeat, watchdog_quit_flag};
pub use resolve::{ImportResolver, Provenance, Resolution};
pub use stacks::{dump_stacks, dump_stacks_on_schedule};
pub use threads::disable_thread_calls;
pub use thunks::UnimplementedPolicy;
pub use tls::title_tls_index;
#[cfg(feature = "diagnostics")]
pub use tls_watch::{TlsWatchCounts, tls_watch_counts};
pub use windows::{
    BindReport, LoadedImage, MissingImport, SlotError, WithTitleDlls, load, load_title_dll,
    load_title_dlls,
};

/// `DLL_PROCESS_ATTACH`, for TLS callbacks.
pub const DLL_PROCESS_ATTACH: u32 = 1;
/// `DLL_PROCESS_DETACH`.
pub const DLL_PROCESS_DETACH: u32 = 0;
