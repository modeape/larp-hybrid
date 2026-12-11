//! One validator of title memory: whether `[at, at + len)` may be read
//! or written now, with a short-lived cache of what `VirtualQuery` said,
//! and a copy (both ways) that survives a page taken away under it.
//!
//! Why: a hook that follows the title's pointers must not fault on one the
//! title just freed, and a `VirtualQuery` per pointer is slow in the
//! title's big pools (about 2 ms a query: the kernel walks the pages to
//! size the region; `larp_gpu::host` measured it). Several checks per
//! call, every frame, cost whole frames; a kept answer costs a lookup.
//!
//! Every access is `unsafe`, because nothing here can tell what lives at
//! an address: the caller vouches that it is the title's memory (see each
//! `# Safety`). What the module adds is that a fault cannot crash:
//! [`read`] / [`read_bytes`] and [`write`] / [`write_bytes`] move the bytes
//! with one instruction a vectored handler watches, so a page freed,
//! decommitted or reprotected between the check and the copy fails the
//! call: the region is forgotten and the answer is "not readable" / "not
//! written". A range that overlaps the other side of the copy is refused.
//! If the handler could not be registered, no copy is tried at all (every
//! call fails).
//!
//! [`readable`] / [`writable`] only answer what the kernel said: nothing
//! pins the memory after the answer, so they are `unsafe` and advisory (see
//! their `# Safety`).
//!
//! What is kept, and what is guaranteed:
//! - A region is what `VirtualQuery` answered: `[BaseAddress, BaseAddress +
//!   RegionSize)`, its protection and its type. Only committed, readable
//!   regions are kept, for [`TTL_MS`] (5 s), at most [`MOST_REGIONS`],
//!   shared by every thread.
//! - A copy starts only on a range that was committed, of the right
//!   protection and inside one region when it was checked, never a guard
//!   page (`PAGE_GUARD` or `PAGE_NOACCESS` refuse). A later change makes
//!   the copy fault, which fails the call and forgets the region.
//! - The watched copies take any kept region (a stale one only fails).
//! - [`readable`] takes a kept region only if it is the image (`MEM_IMAGE`,
//!   mapped while the title runs; its protection may change, but stays
//!   readable); private memory and mapped views are asked again each time.
//!   [`writable`] always asks again: the layer's hooks reprotect the image.
//! - The handler is registered on first use, at the front of the vectored
//!   list. A fault on the copy reaches it before the layer's own handlers
//!   (a view being remapped, memory committed on demand), so such a read
//!   fails ("not readable") where a raw read would have been completed;
//!   it never crashes. A guard page made after the check is not ours to
//!   take: its exception goes on to its owner, as for any other access.
//! - A watched write does not know what lives at `at`: it stops a fault,
//!   not a write into memory the title freed and gave to something else,
//!   nor into this process's own (Rust-owned) memory.

use std::sync::{LazyLock, OnceLock, RwLock};
use std::time::Instant;

use windows_sys::Win32::System::Memory::{
    MEM_COMMIT, MEM_IMAGE, MEMORY_BASIC_INFORMATION, PAGE_EXECUTE_READ, PAGE_EXECUTE_READWRITE, PAGE_EXECUTE_WRITECOPY,
    PAGE_GUARD, PAGE_NOACCESS, PAGE_READONLY, PAGE_READWRITE, PAGE_WRITECOPY, VirtualQuery,
};

/// How long a region stays kept, in ms. At 200 ms the input hooks asked the
/// kernel again ~440-860 times every 5 s in play (~32 regions, each
/// `VirtualQuery` 1-2 ms on the title's threads): periodic 80-120 ms frames.
/// A region freed since makes a watched copy fault and fail, as before; what
/// lives at an address was never checked (see the module docs), so the
/// longer keep weakens no guarantee listed there.
pub const TTL_MS: u64 = 5_000;
/// Regions kept at most.
pub const MOST_REGIONS: usize = 64;

const READ_FLAGS: u32 =
    PAGE_READONLY | PAGE_READWRITE | PAGE_WRITECOPY | PAGE_EXECUTE_READ | PAGE_EXECUTE_READWRITE | PAGE_EXECUTE_WRITECOPY;
/// Copy-on-write pages (an image's `.data` before its first write) are
/// writable: the kernel copies the page on the write.
const WRITE_FLAGS: u32 = PAGE_READWRITE | PAGE_EXECUTE_READWRITE | PAGE_WRITECOPY | PAGE_EXECUTE_WRITECOPY;
/// The lowest and past-the-highest user addresses a check accepts.
const LOWEST: usize = 0x1_0000;
const HIGHEST: usize = 0x8000_0000_0000;

const TTL_US: u64 = TTL_MS * 1_000;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
struct Region {
    start: usize,
    end: usize,
    protect: u32,
    kind: u32,
    at_us: u64,
}

static REGIONS: RwLock<Vec<Region>> = RwLock::new(Vec::new());

fn now_us() -> u64 {
    static START: LazyLock<Instant> = LazyLock::new(Instant::now);
    START.elapsed().as_micros() as u64
}

/// What the bytes are checked for.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
enum Use {
    /// [`readable`]: the caller reads them itself; only a kept image region.
    Raw,
    /// [`writable`]: the caller writes them itself; asked again each time.
    Write,
    /// [`read_bytes`]: the watched copy reads them; any kept region.
    GuardedRead,
    /// [`write_bytes`]: the watched copy writes them; any kept region.
    GuardedWrite,
}

fn protect_reads(protect: u32) -> bool {
    protect & (PAGE_GUARD | PAGE_NOACCESS) == 0 && protect & READ_FLAGS != 0
}

fn protect_writes(protect: u32) -> bool {
    protect & (PAGE_GUARD | PAGE_NOACCESS) == 0 && protect & WRITE_FLAGS != 0
}

/// Whether a kept region may answer for `use_`.
fn may_answer(r: &Region, use_: Use) -> bool {
    match use_ {
        Use::GuardedRead | Use::GuardedWrite => true,
        Use::Raw => r.kind == MEM_IMAGE,
        Use::Write => false,
    }
}

fn answers(r: &Region, use_: Use) -> bool {
    match use_ {
        Use::Write | Use::GuardedWrite => protect_writes(r.protect),
        Use::Raw | Use::GuardedRead => protect_reads(r.protect),
    }
}

fn kept(at: usize, end: usize, use_: Use, now: u64, ttl: u64) -> Option<Region> {
    let regions = REGIONS.read().unwrap_or_else(|e| e.into_inner());
    regions
        .iter()
        .find(|r| r.start <= at && end <= r.end && now.saturating_sub(r.at_us) < ttl && may_answer(r, use_))
        .copied()
}

fn keep(r: Region, now: u64, ttl: u64) {
    let mut regions = REGIONS.write().unwrap_or_else(|e| e.into_inner());
    regions.retain(|k| now.saturating_sub(k.at_us) < ttl && !(k.start == r.start && k.end == r.end));
    if regions.len() >= MOST_REGIONS {
        // The oldest goes.
        if let Some(i) = regions.iter().enumerate().min_by_key(|(_, k)| k.at_us).map(|(i, _)| i) {
            regions.swap_remove(i);
        }
    }
    regions.push(r);
}

/// The kernel's answer for the page of `at` (committed only), kept.
fn query(at: usize, now: u64, ttl: u64) -> Option<Region> {
    // SAFETY: plain data, filled by the call.
    let mut info: MEMORY_BASIC_INFORMATION = unsafe { std::mem::zeroed() };
    // SAFETY: a query of our own process's address space into a value of ours.
    let got = unsafe { VirtualQuery(at as *const _, &mut info, size_of::<MEMORY_BASIC_INFORMATION>()) };
    if got == 0 || info.State != MEM_COMMIT {
        return None;
    }
    let start = info.BaseAddress as usize;
    let r = Region {
        start,
        end: start.saturating_add(info.RegionSize),
        protect: info.Protect,
        kind: info.Type,
        at_us: now,
    };
    if ttl > 0 && protect_reads(r.protect) {
        keep(r, now, ttl);
    }
    Some(r)
}

fn check(at: usize, len: usize, use_: Use) -> bool {
    let len = len.max(1);
    let Some(end) = at.checked_add(len) else {
        return false;
    };
    if at < LOWEST || end > HIGHEST {
        return false;
    }
    let ttl = TTL_US;
    let now = now_us();
    if ttl > 0
        && let Some(r) = kept(at, end, use_, now, ttl)
    {
        return answers(&r, use_);
    }
    match query(at, now, ttl) {
        Some(r) => end <= r.end && answers(&r, use_),
        None => false,
    }
}

/// `[at, at + len)` is committed, readable memory inside one region, no
/// guard page, as the kernel answered (a kept answer only for the image).
/// Advisory: prefer [`read`] / [`read_bytes`].
///
/// # Safety
///
/// `true` does not keep the memory there: the title can free, decommit or
/// protect it on another thread right after the answer. A caller that then
/// reads it raw (or hands it to the title's own code) must know by other
/// means that it stays readable until that read ends: the title's image,
/// or memory the title cannot release while the hook runs (owned by the
/// call being hooked, or by this thread).
pub unsafe fn readable(at: usize, len: usize) -> bool {
    check(at, len, Use::Raw)
}

/// `[at, at + len)` is committed memory this process may write (read-write,
/// execute-read-write or copy-on-write) inside one region, no guard page,
/// as the kernel answers now (never a kept answer). Advisory: prefer
/// [`write`] / [`write_bytes`].
///
/// # Safety
///
/// As [`readable`]: `true` does not keep the memory there or writable; a
/// caller that then writes it raw must know by other means that it stays
/// so (and alive) until that write ends.
pub unsafe fn writable(at: usize, len: usize) -> bool {
    check(at, len, Use::Write)
}

/// Forgets every kept region holding `at` (a copy there failed).
fn forget(at: usize) {
    let mut regions = REGIONS.write().unwrap_or_else(|e| e.into_inner());
    regions.retain(|r| !(r.start <= at && at < r.end));
}

/// Copies `buf.len()` bytes at `at` into `buf` after the check; false if
/// the memory is not readable, `[at, at + len)` overlaps `buf` (the copy
/// runs forward only), the copy faulted (then the region is forgotten; part
/// of `buf` may be written) or the copy is not watched.
///
/// # Safety
///
/// The check and the watched copy stop a fault, not a racy read. The caller
/// guarantees that `[at, at + buf.len())` is memory of the title (its
/// image, heaps or stacks), or else memory no Rust owner or reference
/// writes during the call and whose bytes are initialized (never a live
/// `Vec`'s spare capacity or a value being written through `&mut`).
pub unsafe fn read_bytes(at: usize, buf: &mut [u8]) -> bool {
    read_bytes_if(handler_registered(), at, buf)
}

fn read_bytes_if(watched: bool, at: usize, buf: &mut [u8]) -> bool {
    if buf.is_empty() {
        return true;
    }
    if !watched || overlap(at, buf.as_ptr() as usize, buf.len()) || !check(at, buf.len(), Use::GuardedRead) {
        return false;
    }
    if watched_copy(buf.as_mut_ptr(), at as *const u8, buf.len()) {
        return true;
    }
    forget(at);
    forget(at + buf.len() - 1);
    false
}

/// Copies `bytes` to `at` after the check; false if the memory is not
/// writable, `[at, at + len)` overlaps `bytes`, the copy faulted (then the
/// region is forgotten; part of the bytes may be written) or the copy is
/// not watched.
///
/// # Safety
///
/// The check and the watched copy stop a fault, not a wrong write. The
/// caller guarantees that `[at, at + bytes.len())`:
/// - is memory of the title (its image, heaps or stacks), or else memory no
///   Rust owner or reference reads or writes during the call (never a live
///   `Vec`, `String`, static or value behind a reference: this writes under
///   them);
/// - holds an object that is alive for the whole call (not freed and
///   reused since the address was read), and that the title does not write
///   at the same time on another thread, or tolerates our write if it does;
/// - takes `bytes` as a valid value for whatever the title stores there.
pub unsafe fn write_bytes(at: usize, bytes: &[u8]) -> bool {
    write_bytes_if(handler_registered(), at, bytes)
}

fn write_bytes_if(watched: bool, at: usize, bytes: &[u8]) -> bool {
    if bytes.is_empty() {
        return true;
    }
    if !watched || overlap(at, bytes.as_ptr() as usize, bytes.len()) || !check(at, bytes.len(), Use::GuardedWrite) {
        return false;
    }
    if watched_copy(at as *mut u8, bytes.as_ptr(), bytes.len()) {
        return true;
    }
    forget(at);
    forget(at + bytes.len() - 1);
    false
}

/// Whether `[a, a + len)` and `[b, b + len)` share a byte (`len` > 0).
fn overlap(a: usize, b: usize, len: usize) -> bool {
    a < b.saturating_add(len) && b < a.saturating_add(len)
}

mod sealed {
    pub trait Sealed {}
}

/// Plain data [`read`] may return: every bit pattern of its size is a valid
/// value (integers, floats, and arrays of them). Sealed: a `bool`, `char`,
/// enum or reference read from title memory could be an invalid value.
pub trait Plain: Copy + sealed::Sealed {}

macro_rules! plain {
    ($($t:ty),*) => {
        $(impl sealed::Sealed for $t {} impl Plain for $t {})*
    };
}
plain!(u8, u16, u32, u64, u128, usize, i8, i16, i32, i64, i128, isize, f32, f64);
impl<T: Plain, const N: usize> sealed::Sealed for [T; N] {}
impl<T: Plain, const N: usize> Plain for [T; N] {}

/// A [`Plain`] value (integers, floats, pointers as integers, arrays of
/// them) at `at`, read after the check through the watched copy.
///
/// # Safety
///
/// As [`read_bytes`], for `[at, at + size_of::<T>())`.
pub unsafe fn read<T: Plain>(at: usize) -> Option<T> {
    let mut value = std::mem::MaybeUninit::<T>::zeroed();
    // SAFETY: the value's own bytes, `size_of::<T>()` of them.
    let bytes = unsafe { std::slice::from_raw_parts_mut(value.as_mut_ptr().cast::<u8>(), size_of::<T>()) };
    // SAFETY: the caller's guarantee, passed on.
    if !unsafe { read_bytes(at, bytes) } {
        return None;
    }
    // SAFETY: every byte written by the copy, and `T: Plain` makes any bytes
    // a valid value.
    Some(unsafe { value.assume_init() })
}

/// Writes a [`Plain`] value at `at` through the watched copy (as
/// [`write_bytes`]).
///
/// # Safety
///
/// As [`write_bytes`], for `[at, at + size_of::<T>())`.
pub unsafe fn write<T: Plain>(at: usize, value: T) -> bool {
    // SAFETY: the value's own bytes; `T: Plain` has no padding (integers,
    // floats and arrays of them), so every byte is initialized.
    let bytes = unsafe { std::slice::from_raw_parts((&raw const value).cast::<u8>(), size_of::<T>()) };
    // SAFETY: the caller's guarantee, passed on.
    unsafe { write_bytes(at, bytes) }
}

// ---------------------------------------------------------------------------
// The watched copy (as `larp_gpu::safecopy`'s, with names of its own).
// ---------------------------------------------------------------------------

#[cfg(target_arch = "x86_64")]
std::arch::global_asm!(
    ".section .text,\"xr\"",
    ".p2align 4",
    ".globl larp_hle_memcheck_copy",
    ".def larp_hle_memcheck_copy; .scl 2; .type 32; .endef",
    ".seh_proc larp_hle_memcheck_copy",
    "larp_hle_memcheck_copy:",
    "push rdi",
    ".seh_pushreg rdi",
    "push rsi",
    ".seh_pushreg rsi",
    ".seh_endprologue",
    "mov rdi, rcx",
    "mov rsi, rdx",
    "mov rcx, r8",
    ".globl larp_hle_memcheck_copy_at",
    "larp_hle_memcheck_copy_at:",
    "rep movsb",
    "xor eax, eax",
    "pop rsi",
    "pop rdi",
    "ret",
    ".globl larp_hle_memcheck_copy_fault",
    "larp_hle_memcheck_copy_fault:",
    "mov eax, 1",
    "pop rsi",
    "pop rdi",
    "ret",
    ".seh_endproc",
);

#[cfg(target_arch = "x86_64")]
unsafe extern "C" {
    /// Copies `len` bytes from `src` to `dst`; 0 if done, 1 if a page
    /// faulted on either side (part of `dst` may be written).
    fn larp_hle_memcheck_copy(dst: *mut u8, src: *const u8, len: usize) -> u32;
    static larp_hle_memcheck_copy_at: u8;
    static larp_hle_memcheck_copy_fault: u8;
}

/// Whether the vectored handler that watches the copy is registered:
/// registered once, the answer kept. Without it a fault in the copy would
/// crash, so no copy is tried.
fn handler_registered() -> bool {
    static REGISTERED: OnceLock<bool> = OnceLock::new();
    registered_once(&REGISTERED, register_handler)
}

/// `register` runs once for `cell`; its answer is kept, a failure too (and
/// told once).
fn registered_once(cell: &OnceLock<bool>, register: impl FnOnce() -> bool) -> bool {
    *cell.get_or_init(|| {
        let done = register();
        if !done {
            tracing::warn!("memcheck: no watched copy (no fault handler); checked copies are refused");
        }
        done
    })
}

#[cfg(target_arch = "x86_64")]
fn register_handler() -> bool {
    use windows_sys::Win32::Foundation::{EXCEPTION_ACCESS_VIOLATION, EXCEPTION_IN_PAGE_ERROR, NTSTATUS};
    use windows_sys::Win32::System::Diagnostics::Debug::{
        AddVectoredExceptionHandler, EXCEPTION_CONTINUE_EXECUTION, EXCEPTION_CONTINUE_SEARCH, EXCEPTION_POINTERS,
    };
    unsafe extern "system" fn on_fault(info: *mut EXCEPTION_POINTERS) -> i32 {
        // SAFETY: the system passes the exception being dispatched and the
        // faulting thread's context.
        unsafe {
            let r = &*(*info).ExceptionRecord;
            let code = r.ExceptionCode;
            // A guard page's exception is not ours to take (the check refuses
            // guard pages; one made since is its owner's).
            if code != EXCEPTION_ACCESS_VIOLATION as NTSTATUS && code != EXCEPTION_IN_PAGE_ERROR as NTSTATUS {
                return EXCEPTION_CONTINUE_SEARCH;
            }
            let context = &mut *(*info).ContextRecord;
            if context.Rip as usize != std::ptr::addr_of!(larp_hle_memcheck_copy_at) as usize {
                return EXCEPTION_CONTINUE_SEARCH;
            }
            context.Rip = std::ptr::addr_of!(larp_hle_memcheck_copy_fault) as u64;
            EXCEPTION_CONTINUE_EXECUTION
        }
    }
    // SAFETY: the handler moves only a thread that faulted on our copy
    // instruction to that routine's failure return. A null handle is a
    // failed registration.
    !unsafe { AddVectoredExceptionHandler(1, Some(on_fault)) }.is_null()
}

#[cfg(not(target_arch = "x86_64"))]
fn register_handler() -> bool {
    false
}

/// The watched copy of `len` bytes from `src` to `dst`; false if a page
/// faulted. Only after [`handler_registered`] said yes.
fn watched_copy(dst: *mut u8, src: *const u8, len: usize) -> bool {
    #[cfg(target_arch = "x86_64")]
    {
        // SAFETY: one side is the caller's own buffer of `len` bytes, the
        // other was checked; a fault on either goes to the failure return
        // (the handler is registered: the callers ask first).
        unsafe { larp_hle_memcheck_copy(dst, src, len) == 0 }
    }
    #[cfg(not(target_arch = "x86_64"))]
    {
        let _ = (dst, src, len);
        false
    }
}

/// The copies are x86_64 only: elsewhere every copy is refused, so the tests
/// that expect one to succeed run on x86_64.
#[cfg(all(test, target_arch = "x86_64"))]
mod tests {
    use super::*;
    use windows_sys::Win32::System::Memory::{
        MEM_DECOMMIT, MEM_RELEASE, MEM_RESERVE, VirtualAlloc, VirtualFree, VirtualProtect,
    };

    /// The tests that allocate and free pages run one at a time (a freed
    /// address could be another test's next allocation).
    static SERIAL: std::sync::Mutex<()> = std::sync::Mutex::new(());

    fn advisory_readable(at: usize, len: usize) -> bool {
        // SAFETY: the answer is only compared, nothing is read raw.
        unsafe { readable(at, len) }
    }

    /// The tests read and write only buffers and pages they own (the
    /// buffers initialized), and nothing reads or writes them through a
    /// reference during the copy.
    fn get<T: Plain>(at: usize) -> Option<T> {
        // SAFETY: as above.
        unsafe { read(at) }
    }

    fn get_bytes(at: usize, buf: &mut [u8]) -> bool {
        // SAFETY: as above.
        unsafe { read_bytes(at, buf) }
    }

    fn put<T: Plain>(at: usize, value: T) -> bool {
        // SAFETY: as above.
        unsafe { write(at, value) }
    }

    fn put_bytes(at: usize, bytes: &[u8]) -> bool {
        // SAFETY: as above.
        unsafe { write_bytes(at, bytes) }
    }

    fn advisory_writable(at: usize, len: usize) -> bool {
        // SAFETY: the answer is only compared, nothing is written raw.
        unsafe { writable(at, len) }
    }

    #[test]
    fn own_memory_reads_and_writes() {
        let mut data = vec![0x11u8, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77, 0x88];
        let at = data.as_mut_ptr() as usize;
        assert!(advisory_readable(at, data.len()));
        assert!(advisory_writable(at, data.len()));
        assert_eq!(get::<u32>(at), Some(0x4433_2211));
        // Asked twice: the second is a kept answer.
        assert_eq!(get::<u32>(at + 4), Some(0x8877_6655));
        let mut buf = [0u8; 8];
        assert!(get_bytes(at, &mut buf));
        assert_eq!(buf, [0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77, 0x88]);
        assert_eq!(
            get::<[u8; 8]>(at),
            Some([0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77, 0x88])
        );
        assert_eq!(get::<[u16; 2]>(at), Some([0x2211, 0x4433]));
        assert!(put::<u16>(at + 2, 0xbeef));
        assert!(put_bytes(at + 6, &[0x99]));
        assert_eq!(data, [0x11, 0x22, 0xef, 0xbe, 0x55, 0x66, 0x99, 0x88]);
    }

    #[test]
    fn low_and_wrapping_addresses_refused() {
        assert!(!advisory_readable(0, 4));
        assert!(!advisory_readable(0x1000, 4));
        assert!(!advisory_readable(usize::MAX - 2, 8));
        assert_eq!(get::<u64>(0x10), None);
        assert!(!put::<u64>(0x10, 1));
        assert!(!put_bytes(usize::MAX - 2, &[0; 8]));
    }

    #[test]
    fn reserved_memory_refused_and_a_faulting_copy_survives() {
        let _serial = SERIAL.lock().unwrap_or_else(|e| e.into_inner());
        // SAFETY: a fresh reservation of ours (it stays ours to the end, so
        // no other test gets these addresses).
        let base = unsafe { VirtualAlloc(std::ptr::null(), 0x20000, MEM_RESERVE, PAGE_READWRITE) } as usize;
        assert_ne!(base, 0);
        assert!(!advisory_readable(base, 4));
        assert_eq!(get::<u32>(base), None);
        assert!(!put::<u32>(base, 1));
        // Commit the first page, read it (kept), then decommit it: the kept
        // answer is used and the copies fail instead of crashing.
        // SAFETY: inside our reservation.
        let page = unsafe { VirtualAlloc(base as *const _, 0x1000, MEM_COMMIT, PAGE_READWRITE) } as usize;
        assert_eq!(page, base);
        assert!(put::<u32>(base, 7));
        assert_eq!(get::<u32>(base), Some(7));
        // SAFETY: our own page, no reference into it remains.
        assert_ne!(unsafe { VirtualFree(base as *mut _, 0x1000, MEM_DECOMMIT) }, 0);
        assert_eq!(get::<u32>(base), None, "a copy from a page gone fails");
        assert!(!advisory_readable(base, 4));
        assert_eq!(get::<u32>(base), None);
        // Kept again (committed), then gone: the write copy fails too.
        // SAFETY: inside our reservation.
        assert_eq!(
            unsafe { VirtualAlloc(base as *const _, 0x1000, MEM_COMMIT, PAGE_READWRITE) } as usize,
            base
        );
        assert_eq!(get::<u32>(base), Some(0));
        // SAFETY: our own page, no reference into it remains.
        assert_ne!(unsafe { VirtualFree(base as *mut _, 0x1000, MEM_DECOMMIT) }, 0);
        assert!(!put::<u32>(base, 9), "a copy into a page gone fails");
        // SAFETY: our own reservation.
        unsafe { VirtualFree(base as *mut _, 0, MEM_RELEASE) };
        forget(base);
    }

    #[test]
    fn a_write_into_a_page_made_read_only_since_fails() {
        let _serial = SERIAL.lock().unwrap_or_else(|e| e.into_inner());
        // SAFETY: a fresh allocation of ours.
        let base = unsafe { VirtualAlloc(std::ptr::null(), 0x1000, MEM_RESERVE | MEM_COMMIT, PAGE_READWRITE) } as usize;
        assert_ne!(base, 0);
        assert!(put::<u32>(base, 5), "kept as read-write");
        let mut old = 0u32;
        // SAFETY: our own page.
        assert_ne!(
            unsafe { VirtualProtect(base as *const _, 0x1000, PAGE_READONLY, &mut old) },
            0
        );
        assert!(
            !put::<u32>(base, 6),
            "the kept answer is stale: the copy faults and fails"
        );
        assert_eq!(get::<u32>(base), Some(5), "nothing written");
        assert!(!put::<u32>(base, 6), "asked again: read-only");
        // SAFETY: our own allocation.
        unsafe { VirtualFree(base as *mut _, 0, MEM_RELEASE) };
        forget(base);
    }

    #[test]
    fn guard_and_no_access_refused() {
        let _serial = SERIAL.lock().unwrap_or_else(|e| e.into_inner());
        for protect in [PAGE_NOACCESS, PAGE_READWRITE | PAGE_GUARD] {
            // SAFETY: a fresh allocation of ours.
            let base = unsafe { VirtualAlloc(std::ptr::null(), 0x1000, MEM_RESERVE | MEM_COMMIT, protect) } as usize;
            assert_ne!(base, 0);
            assert!(!advisory_readable(base, 4));
            assert!(!advisory_writable(base, 4));
            assert_eq!(get::<u32>(base), None);
            assert!(!put::<u32>(base, 1));
            // SAFETY: our own allocation.
            unsafe { VirtualFree(base as *mut _, 0, MEM_RELEASE) };
            forget(base);
        }
    }

    #[test]
    fn read_only_is_readable_not_writable() {
        let _serial = SERIAL.lock().unwrap_or_else(|e| e.into_inner());
        // SAFETY: a fresh allocation of ours.
        let base = unsafe { VirtualAlloc(std::ptr::null(), 0x1000, MEM_RESERVE | MEM_COMMIT, PAGE_READONLY) } as usize;
        assert_ne!(base, 0);
        assert!(advisory_readable(base, 4));
        assert!(!advisory_writable(base, 4));
        assert_eq!(get::<u32>(base), Some(0));
        assert!(!put::<u32>(base, 1));
        // SAFETY: our own allocation.
        unsafe { VirtualFree(base as *mut _, 0, MEM_RELEASE) };
        forget(base);
    }

    /// The copy runs forward: a source overlapping the destination would be
    /// read after being overwritten, so it is refused, buffer untouched.
    #[test]
    fn overlapping_source_and_buffer_are_refused() {
        let mut data = [1u8, 2, 3, 4, 5, 6, 7, 8];
        let at = data.as_ptr() as usize;
        assert!(!get_bytes(at, &mut data[1..]), "source below the buffer");
        assert!(!get_bytes(at + 1, &mut data[..7]), "source above the buffer");
        assert!(!get_bytes(at, &mut data[..]), "the same bytes");
        assert_eq!(data, [1, 2, 3, 4, 5, 6, 7, 8]);
        let (head, tail) = data.split_at_mut(4);
        assert!(get_bytes(head.as_ptr() as usize, tail), "side by side is fine");
        assert_eq!(data, [1, 2, 3, 4, 1, 2, 3, 4]);
        let src = [9u8, 9, 9, 9];
        assert!(
            !put_bytes(src.as_ptr() as usize + 1, &src),
            "a write over its own bytes"
        );
        assert!(overlap(10, 13, 4) && overlap(13, 10, 4) && !overlap(10, 14, 4) && !overlap(14, 10, 4));
        assert!(!overlap(usize::MAX - 1, 0, 4));
    }

    #[test]
    fn the_handler_registers_in_this_process() {
        assert!(handler_registered());
    }

    #[test]
    fn a_failed_registration_is_kept_and_refuses_every_copy() {
        let cell = OnceLock::new();
        let mut calls = 0;
        assert!(!registered_once(&cell, || {
            calls += 1;
            false
        }));
        assert!(!registered_once(&cell, || panic!("registered once only")));
        assert_eq!(calls, 1);
        let mut data = [1u8, 2, 3, 4];
        let at = data.as_mut_ptr() as usize;
        let mut buf = [0u8; 4];
        assert!(!read_bytes_if(false, at, &mut buf), "no copy without the handler");
        assert_eq!(buf, [0; 4]);
        assert!(!write_bytes_if(false, at, &[9, 9, 9, 9]), "no copy without the handler");
        assert_eq!(data, [1, 2, 3, 4]);
        assert!(read_bytes_if(true, at, &mut buf));
        assert_eq!(buf, [1, 2, 3, 4]);
    }

    #[test]
    fn the_raw_read_check_keeps_only_the_image() {
        let image = Region {
            start: 0,
            end: 1,
            protect: PAGE_READWRITE,
            kind: MEM_IMAGE,
            at_us: 0,
        };
        let private = Region {
            kind: windows_sys::Win32::System::Memory::MEM_PRIVATE,
            ..image
        };
        let view = Region {
            kind: windows_sys::Win32::System::Memory::MEM_MAPPED,
            ..image
        };
        for (r, raw) in [(image, true), (private, false), (view, false)] {
            assert_eq!(may_answer(&r, Use::Raw), raw);
            assert!(!may_answer(&r, Use::Write), "a raw write always asks again");
            assert!(may_answer(&r, Use::GuardedRead));
            assert!(may_answer(&r, Use::GuardedWrite));
        }
    }
}
