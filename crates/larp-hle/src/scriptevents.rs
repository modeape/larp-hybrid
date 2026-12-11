//! The title's script-event dispatch, hooked once and shared by every module
//! that wants a say in it.
//!
//! `StateDispatchScriptEvent`'s enter function (slot 8 of its vtable) builds
//! the event from the state and hands the state's hash (`+0x20`) to the
//! script event manager. Modules register a receiver here instead of writing
//! that slot themselves: one installer means two features cannot each refuse
//! the other's patch, and a receiver that returns `true` ends the event
//! before the title sees it while every other event reaches the title's
//! function unchanged.
//!
//! The slot and the function are the Series 1.0.2.1 build's; both are checked
//! (the slot's value and the function's prologue) before anything is written,
//! so another build is refused and not broken.

use std::sync::OnceLock;
use std::sync::{Mutex, MutexGuard};

use larp_loader::LoadedImage;

/// `StateDispatchScriptEvent`'s vtable, slot 8 (RVA).
const EVENT_SLOT: u32 = 0x062f_1010;
/// The function that slot holds: builds the event and dispatches it (RVA).
const ENTER_RVA: u32 = 0x027d_d320;
/// `push rsi; push rdi; sub rsp,38h; lea rdi,[rsp+20h]`.
const ENTER_PROLOGUE: [u8; 11] = [
    0x56, 0x57, 0x48, 0x83, 0xec, 0x38, 0x48, 0x8d, 0x7c, 0x24, 0x20,
];
/// Where the state keeps the event's hash.
const HASH_AT: usize = 0x20;

type Enter = unsafe extern "system" fn(*mut u8);

/// A receiver for the title's script events: `true` when it handled the event
/// and the title's own dispatcher must not see it.
pub type Receiver = fn(u32) -> bool;

/// The title's enter function, set once by [`install`].
static ORIGINAL: OnceLock<usize> = OnceLock::new();
static INSTALLING: Mutex<()> = Mutex::new(());
static RECEIVERS: Mutex<Vec<Receiver>> = Mutex::new(Vec::new());

fn receivers() -> MutexGuard<'static, Vec<Receiver>> {
    RECEIVERS.lock().unwrap_or_else(|e| e.into_inner())
}

/// Adds a receiver, called for every script event the title dispatches, in
/// registration order until one takes it.
///
/// shortcut: a receiver must not register another one, it would wait on the
/// list it is being called from.
pub fn register(receiver: Receiver) {
    receivers().push(receiver);
}

/// Whether a receiver handled `hash` and the title's dispatcher is to be
/// skipped for it.
fn handled(hash: u32) -> bool {
    receivers().iter().any(|receiver| receiver(hash))
}

/// Puts the shared hook in the slot, once, after checking the build.
///
/// Nothing is kept unless the slot accepts the write: a failed install
/// leaves the dispatcher able to try again rather than poisoning [`ORIGINAL`].
///
/// # Safety
///
/// The image must be the mapped, relocated Series 1.0.2.1 build. No title
/// thread may use the dispatch slot until this returns.
pub unsafe fn install(image: &LoadedImage) -> Result<(), &'static str> {
    let _installing = INSTALLING.lock().unwrap_or_else(|e| e.into_inner());
    if ORIGINAL.get().is_some() {
        return Err("script event dispatcher already installed");
    }
    let entry = image
        .code_address(ENTER_RVA)
        .map_err(|_| "invalid script event entry")?;
    // SAFETY: the title is not running and the slot address is image-checked.
    if unsafe { image.read_pointer(EVENT_SLOT) }.ok() != Some(entry) {
        return Err("unexpected script event dispatch slot");
    }
    // SAFETY: the caller identified the image, and the entry is validated.
    if unsafe { std::slice::from_raw_parts(entry as *const u8, ENTER_PROLOGUE.len()) }
        != ENTER_PROLOGUE
    {
        return Err("unexpected script event dispatcher");
    }
    // SAFETY: the slot is checked and the title is not running.
    unsafe { image.write_pointer(EVENT_SLOT, entered as *const () as usize) }
        .map_err(|_| "failed to install script event dispatcher")?;
    ORIGINAL.get_or_init(|| entry);
    Ok(())
}

unsafe extern "system" fn entered(state: *mut u8) {
    // SAFETY: slot 8 is called with the title's live script event state.
    let hash = unsafe { state.add(HASH_AT).cast::<u32>().read_unaligned() };
    if handled(hash) {
        return;
    }
    let Some(&original) = ORIGINAL.get() else {
        return;
    };
    // SAFETY: the function the slot held, called as the title would have.
    unsafe { std::mem::transmute::<usize, Enter>(original)(state) }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::atomic::{AtomicBool, Ordering};

    const EVENT: u32 = 0x0bad_f00d;

    fn takes_event(hash: u32) -> bool {
        hash == EVENT
    }

    #[test]
    fn a_receiver_takes_only_its_own_event() {
        register(takes_event);
        assert!(handled(EVENT));
        // Every other event goes to the title's dispatcher untouched.
        assert!(!handled(0x1234_5678));
    }

    #[test]
    fn an_unhandled_event_reaches_every_receiver() {
        static ASKED: AtomicBool = AtomicBool::new(false);
        fn counts(_: u32) -> bool {
            ASKED.store(true, Ordering::Release);
            false
        }
        register(counts);
        assert!(!handled(0x1234_5678));
        assert!(ASKED.load(Ordering::Acquire));
    }
}
