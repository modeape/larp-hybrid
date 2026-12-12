//! Implementations, one module per area of the console API.
//!
//! Adding an API: write an `extern "system"` function named exactly like
//! the import, then list it with `hle_export!` in the module's `module()`.
//! Run `larp census` over your titles to see what is still missing.
//!
//! Planned areas (driven by census results, not by completeness):
//! `file` (package paths), `thread` (TLS callbacks for title threads),
//! `xaudio2`, `xstore` stubs.

pub mod apu;
pub mod audio;
pub mod bink;
pub mod d3d12x;
pub mod display;
pub mod dsp;
pub mod dstorage;
pub mod files;
pub mod gameinput;
pub mod kernel;
pub mod lifecycle;
pub mod media;
pub mod net;
pub mod placement;
pub mod speech;
pub mod storage;
pub mod theme;
pub mod waits;
pub mod xasync;
pub mod xg;
pub mod xgame;
pub mod xgameruntime;
pub mod xgamesave;
pub mod xgameui;
pub mod xmem;
pub mod xnetworking;
pub mod xpackage;
pub mod xstore;
pub mod xsystem;
pub mod xuser;

use crate::HleModule;

pub(crate) fn all() -> Vec<HleModule> {
    all_with(xmem::report_title_memory())
}

/// The modules; the title's `VirtualFree` is hooked only when it is told its
/// own memory (`title_memory`, `LARP_TITLE_MEMORY=title`).
pub(crate) fn all_with(title_memory: bool) -> Vec<HleModule> {
    let mut all = vec![
        kernel::module(),
        xgameruntime::module(),
        gameinput::module(),
        d3d12x::module(),
        audio::module(),
        dsp::module(),
        xg::module(),
        apu::module(),
        media::module(),
        dstorage::module(),
        files::module(),
        lifecycle::module(),
        net::module(),
        placement::module(),
        waits::module(),
        xmem::module(),
        xsystem::module(),
    ];
    if title_memory {
        // First, not last: `registry::lookup` takes the first module that
        // serves the DLL and exports the name, and `kernel` serves the memory
        // API set and exports `VirtualFree` as a pass-through. Appended, this
        // hook would never be bound, and a released reservation would be left
        // to the 250 ms walk — the same-base reuse race it exists to prevent.
        all.insert(0, xmem::release_module());
    }
    all
}

/// `LARP_TRAINER=1` (off by default): maps a shared controller page at `0x5A52_4F58_0000`
/// for mod menus (Z-ROX) so controller navigation inside the menu is held back from the title.
pub(crate) fn trainer() -> bool {
    static ON: std::sync::OnceLock<bool> = std::sync::OnceLock::new();
    *ON.get_or_init(|| {
        trainer_said(std::env::var_os("LARP_TRAINER").as_deref())
            || trainer_said(std::env::var_os("DARNER_TRAINER").as_deref())
    })
}

/// Whether a value of `LARP_TRAINER` turns it on.
fn trainer_said(value: Option<&std::ffi::OsStr>) -> bool {
    value
        .and_then(std::ffi::OsStr::to_str)
        .is_some_and(|v| v.trim() == "1")
}

#[cfg(test)]
#[test]
fn the_title_memory_hook_is_found_before_the_kernel_pass_through() {
    // Both `kernel` and `xmem`'s release module serve the memory API set and
    // export `VirtualFree`, and `registry::lookup` takes the first match. The
    // hook's unit tests call it directly and so cannot see this: what has to
    // hold is that the registry itself resolves the name to the hook whenever
    // the title is told its own memory.
    const DLL: &str = "api-ms-win-core-memory-l1-1-0";

    let plain = all_with(false);
    let pass_through =
        export_of(&plain, "kernel", "VirtualFree").expect("the kernel module exports VirtualFree");
    assert_eq!(crate::registry::lookup_in(&plain, DLL, "VirtualFree"), Some(pass_through));

    let hooked = all_with(true);
    let hook = export_of(&hooked, "xmem release", "VirtualFree").expect("the release module exports it");
    assert_ne!(hook, pass_through, "the hook and the pass-through are different functions");
    assert_eq!(crate::registry::lookup_in(&hooked, DLL, "VirtualFree"), Some(hook));
}

/// The address one module exports `name` as, for the test above.
#[cfg(test)]
fn export_of(modules: &[HleModule], module: &str, name: &str) -> Option<usize> {
    modules
        .iter()
        .find(|m| m.name == module)?
        .exports
        .iter()
        .find(|e| e.name == name)
        .map(|e| e.address)
}

#[cfg(test)]
#[test]
fn the_trainer_switch_ignores_surrounding_whitespace() {
    use std::ffi::OsStr;
    // cmd keeps the space in `set LARP_TRAINER=1 && larp ...`.
    for on in ["1", "1 ", " 1", "1\r\n"] {
        assert!(trainer_said(Some(OsStr::new(on))), "{on:?} turns it on");
    }
    for off in ["0", "", " ", "10", "on"] {
        assert!(
            !trainer_said(Some(OsStr::new(off))),
            "{off:?} leaves it off"
        );
    }
    assert!(!trainer_said(None));
}
