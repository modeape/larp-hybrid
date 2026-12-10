//! Streamed resources' physical chunks: written once by the loader, final
//! from their placement to their release. The mechanism is
//! `crate::finals` (class [`Class::Streamed`]); this module holds what the
//! pager says.
//!
//! **What the title says.** Every streamed resource is placed by its
//! store's place function on the streaming thread, and every place
//! function ends with `xmem_pager_writeback_ranges_if_unaliased_q(map)`
//! (0x1450F75C0, its 31 callers): the walk of the map's physical chunks
//! that writes their cache lines back on the console when the pager's two
//! windows are one. No place function writes a physical chunk, and no code
//! of the title's was found that writes one afterwards. A chunk goes back
//! to the pager through `xmem_stream_free_single_chunk_q(address, size,
//! is_physical)` (0x144F8EB60), or, below 0x801 bytes (a chunk of the tiny
//! slab, whose 4 KiB block goes back through that function only when it
//! empties) and for a map with a page count, through
//! `xmem_resource_map_release_q` (0x144F8EA40), which walks the map's
//! chunks. A freed range can be handed out again at once, also to owners
//! that write it and are never placed (external allocations of the request
//! pool, whose tiny chunks come from the same slab).
//!
//! **What is done with it.** The front end detours the three functions
//! (`larp_game::hooks`, per build) and tells this module of each placed
//! physical chunk ([`placed`]) and each released one ([`released`]). A
//! placed chunk's range is final with a new generation; a placement over a
//! final range replaces it (the tiny slab handing a range to another
//! resource), a release ends it, and so does a write of the layer's own
//! (a buffer placed in a chunk keeps its file's bind flags, so the GPU may
//! write one). The pages of a placed chunk that hold only loaded textures'
//! bytes, which are on the card under their handles from the place on,
//! have their content given up ([`placed`]). The pieces of the buffers whose memory lies
//! in a chunk are released by the allocator, when the memory comes back to
//! it (`crate::pager`, `crate::pieces`).
//!
//! **Where the GPU reads a chunk.** A buffer placed in a chunk is read at
//! its piece's address (`crate::pieces`), not in the chunk. The map names a
//! chunk by its address in the pager's CPU window (window A); the title's
//! remaining conversions move an address `x` with `A <= x < A + size` to
//! `x - A + B` in the GPU window (window B), reading
//! `xmem_pager_cpu_window_A` (0x149E1DAC0), `xmem_pager_window_size`
//! (0x149E1DAC8) and `xmem_pager_gpu_window_B` (0x149E1DAD0); the arena is
//! published as both windows (`crate::pager`). The registry holds ranges at
//! the addresses the GPU is given ([`Windows::bound`]), for an arena
//! address that reaches the card with no piece; host copies are keyed by
//! the address bound.
//!
//! Diagnostics builds count it in the frame lines ([`report`]);
//! `LARP_STREAMED_FINAL_CHECK=1` checks the title's statement
//! (`crate::finals`).

use std::sync::{
    Mutex,
    atomic::{
        AtomicU64, AtomicUsize,
        Ordering::{self, Relaxed},
        fence,
    },
};

use crate::finals::{Class, Ended};

/// The pager's windows, as the title's globals hold them at a call.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Windows {
    /// Window A's base (`xmem_pager_cpu_window_A`).
    pub cpu: usize,
    /// The bytes of each window (`xmem_pager_window_size`).
    pub size: usize,
    /// Window B's base (`xmem_pager_gpu_window_B`).
    pub gpu: usize,
}

impl Windows {
    /// The address the GPU is given for title address `at`: moved from
    /// window A to window B, as `gctx_set_root_srv` does; else itself.
    pub(crate) fn bound(&self, at: usize) -> usize {
        if at >= self.cpu && at - self.cpu < self.size { at - self.cpu + self.gpu } else { at }
    }
}

/// Tear-free synchronized slot for [`Windows`]: hot-path readers use an
/// Acquire/Release seqlock without taking locks, while rare window changes
/// serialize under `write_lock`.
struct WindowSlot {
    /// Even when stable; odd while `cpu`, `size`, and `gpu` are updated.
    seq: AtomicU64,
    cpu: AtomicUsize,
    size: AtomicUsize,
    gpu: AtomicUsize,
    write_lock: Mutex<()>,
}

impl WindowSlot {
    const fn new() -> Self {
        Self {
            seq: AtomicU64::new(0),
            cpu: AtomicUsize::new(0),
            size: AtomicUsize::new(0),
            gpu: AtomicUsize::new(0),
            write_lock: Mutex::new(()),
        }
    }

    fn snapshot(&self) -> Windows {
        loop {
            let seq1 = self.seq.load(Ordering::Acquire);
            if seq1 & 1 != 0 {
                std::hint::spin_loop();
                continue;
            }
            let cpu = self.cpu.load(Relaxed);
            let size = self.size.load(Relaxed);
            let gpu = self.gpu.load(Relaxed);
            // Order payload loads before the closing sequence check so any
            // field load that saw a newer write forces `seq2 != seq1`.
            fence(Ordering::Acquire);
            let seq2 = self.seq.load(Relaxed);
            if seq1 == seq2 {
                return Windows { cpu, size, gpu };
            }
            std::hint::spin_loop();
        }
    }

    fn windows(&self) -> Option<Windows> {
        let w = self.snapshot();
        (w.size != 0).then_some(w)
    }

    fn alias(&self, at: usize) -> Option<usize> {
        let w = self.windows()?;
        let bound = w.bound(at);
        (bound != at).then_some(bound)
    }

    fn note(&self, w: Windows) -> bool {
        if self.snapshot() == w {
            return false;
        }
        let _guard = self.write_lock.lock().unwrap_or_else(std::sync::PoisonError::into_inner);
        let cur = Windows {
            cpu: self.cpu.load(Relaxed),
            size: self.size.load(Relaxed),
            gpu: self.gpu.load(Relaxed),
        };
        if cur == w {
            return false;
        }
        let seq = self.seq.load(Relaxed);
        debug_assert_eq!(seq & 1, 0);
        self.seq.store(seq.wrapping_add(1), Relaxed);
        // Order the odd sequence store before the field writes and pair with the
        // reader's Acquire fence.
        fence(Ordering::Release);
        self.cpu.store(w.cpu, Relaxed);
        self.size.store(w.size, Relaxed);
        self.gpu.store(w.gpu, Relaxed);
        self.seq.store(seq.wrapping_add(2), Ordering::Release);
        true
    }
}

/// The windows last told ([`placed`], [`released`]): our own writes into
/// window A are found in the registry through them.
static WINDOWS: WindowSlot = WindowSlot::new();

fn note_windows(w: Windows) {
    if !WINDOWS.note(w) {
        return;
    }
    tracing::debug!(
        cpu = format_args!("{:#x}", w.cpu),
        gpu = format_args!("{:#x}", w.gpu),
        size = format_args!("{:#x}", w.size),
        "streamed chunks: the pager's windows (a chunk's range is kept at its window-B address, which the GPU is given)"
    );
}

/// The window-B address of title address `at` if it lies in window A (a
/// write of ours there meets a chunk's final range at that address).
pub(crate) fn alias(at: usize) -> Option<usize> {
    WINDOWS.alias(at)
}

/// Diagnostics: placements and releases told.
#[cfg(feature = "diagnostics")]
static TOLD: [std::sync::atomic::AtomicU64; 2] = [const { std::sync::atomic::AtomicU64::new(0) }; 2];

/// The title placed a resource whose physical chunks are `chunks`
/// (address in window A as its map names it, bytes): each is final from
/// now on, with a new generation, in place of any final range it overlaps.
/// Called by the front end's detour of
/// `xmem_pager_writeback_ranges_if_unaliased_q`, on the thread whose place
/// constructors ran.
///
/// **The loaded textures' pages.** The place's loaded textures were handed
/// out with their bytes, detiled into upload memory then
/// (`crate::mips::hand_out_loaded`), and noted for this thread. Here the
/// 4 KiB pages that lie wholly inside those of this place's chunks
/// (`crate::mips::placed_pages`) have their content given up to the system
/// with the range left committed ([`give_up`]). Nothing reads such a page
/// after the place: its bytes are textures', whose views and objects are
/// the handles' (a view or an object in a resource's chunk is counted,
/// `crate::mips`); the write watch counts only writes; a final range is
/// read only by a host copy that passes over it (and by the check, at such
/// a copy); a piece's system copy (`crate::pieces`) is a buffer's, and the
/// page holds no buffer's byte. A later hand-out of the range writes it as
/// ever.
pub fn placed(windows: Windows, chunks: &[(usize, usize)]) {
    let _zone = larp_tracy::zone_fine!("streamed: chunks placed");
    note_windows(windows);
    #[cfg(feature = "diagnostics")]
    TOLD[0].fetch_add(1, Relaxed);
    let chunks: Vec<(usize, usize)> = chunks.iter().copied().filter(|&(title, size)| title != 0 && size != 0).collect();
    // In window A, where the title's memory is.
    let given = crate::mips::placed_pages(&chunks);
    crate::mips::placed_arena_textures(&chunks);
    for &(title, size) in &chunks {
        let start = windows.bound(title);
        let Some(end) = start.checked_add(size) else { continue };
        crate::finals::make(Class::Streamed, start, end, title, "a placement");
    }
    give_up(&given);
}

/// The content of `pages` (title memory, committed; sorted, apart) goes back
/// to the system, the range left committed: `DiscardVirtualMemory`, which
/// on Windows takes the pages out of the process's working set at once;
/// where it refuses, `VirtualAlloc` with `MEM_RESET` (under Wine both come
/// to `madvise(MADV_DONTNEED)` on the range: the memory goes back at once
/// and a later read finds zeros). What each did is counted
/// (`crate::mips::given_up`).
fn give_up(pages: &[(usize, usize)]) {
    use windows_sys::Win32::System::Memory::{DiscardVirtualMemory, MEM_RESET, PAGE_NOACCESS, VirtualAlloc};
    if pages.is_empty() {
        return;
    }
    let _zone = larp_tracy::zone!("streamed: loaded textures' pages given up");
    let (mut discarded, mut reset, mut refused) = (0u64, 0u64, 0u64);
    for &(a, b) in pages {
        let len = b - a;
        // SAFETY: committed pages of a chunk the title just placed that
        // hold only loaded textures' bytes, which are on the card now and
        // which nothing reads here again (above).
        let done = unsafe { DiscardVirtualMemory(a as *mut _, len) } == 0;
        if done {
            discarded += len as u64;
            continue;
        }
        // SAFETY: as above; the protection is ignored for a reset.
        let done = !unsafe { VirtualAlloc(a as *const _, len, MEM_RESET, PAGE_NOACCESS) }.is_null();
        if done {
            reset += len as u64;
        } else {
            refused += len as u64;
        }
    }
    crate::mips::given_up(discarded, reset, refused);
}

/// The title finished writing the vertices of a vertex-buffer editor copy
/// whose vertex buffer is `len` bytes at `memory` (0 if the owner has no
/// copy): its bytes go up into the buffer's piece (`crate::pieces`). Called
/// by the front end's detours of the three fill functions, after each
/// returns.
pub fn filled(windows: Windows, memory: usize, len: usize) {
    let _zone = larp_tracy::zone_fine!("streamed: filled");
    if memory == 0 || len == 0 {
        return;
    }
    note_windows(windows);
    crate::pieces::filled(memory, len);
}

/// Which of the title's releases a [`released`] is.
#[derive(Clone, Copy, Debug)]
pub enum Release {
    /// `xmem_stream_free_single_chunk_q` of a physical chunk.
    Chunk,
    /// A physical chunk of a map `xmem_resource_map_release_q` releases
    /// other than through that function.
    InMap,
}

/// The title gives the physical chunk at `title` (window A), `size` bytes,
/// back to the pager: what is final there stops being so. Called before
/// the title's function runs, so before the range can be handed out again.
pub fn released(windows: Windows, title: usize, size: usize, how: Release) {
    let _zone = larp_tracy::zone_fine!("streamed: released");
    // Textures the title placed there leave `crate::texevents`.
    crate::texevents::released(windows.bound(title), size.max(1));
    note_windows(windows);
    #[cfg(feature = "diagnostics")]
    TOLD[1].fetch_add(1, Relaxed);
    let start = windows.bound(title);
    crate::finals::end(
        start,
        start.saturating_add(size.max(1)),
        match how {
            Release::Chunk => Ended::Released,
            Release::InMap => Ended::ReleasedInMap,
        },
    );
}

/// The frame lines (diagnostics; `crate::finals::report`).
#[cfg(feature = "diagnostics")]
pub(crate) fn report(frames: f64) {
    use crate::finals::Reader;
    use crate::finals::counts::*;
    let c = take(Class::Streamed);
    let told: [u64; 2] = std::array::from_fn(|i| TOLD[i].swap(0, Relaxed));
    let per = |i: usize| c[i] as f64 / frames;
    let mb = |i: usize| c[i] as f64 / 1e6 / frames;
    let (now, now_bytes) = now(Class::Streamed);
    tracing::debug!(
        "  streamed chunks: now {} final ranges, {:.1} MB; per frame {:.1} placements of \
         {:.1} chunks ({:.2} MB), {:.1} releases; ranges ended by: a placement over them {:.1}, a release {:.1}, a \
         release in a map (tiny chunks, maps going back whole) {:.1}, a copy-back of shader writes {:.2}, another write \
         of ours {:.2}; {:.2} remaps of the runtime's over final ranges (nothing ended); since the start {} ranges \
         ended by copy-backs (final ranges the GPU wrote)",
        now,
        now_bytes as f64 / 1e6,
        told[0] as f64 / frames,
        per(MADE),
        mb(MADE_BYTES),
        told[1] as f64 / frames,
        per(ENDED + Ended::Replaced as usize),
        per(ENDED + Ended::Released as usize),
        per(ENDED + Ended::ReleasedInMap as usize),
        per(ENDED + Ended::CopiedBack as usize),
        per(ENDED + Ended::Written as usize),
        per(REMAPS),
        ever(Class::Streamed, EVER_COPIED_BACK),
    );
    tracing::debug!(
        "  streamed chunks per frame, not asked and not copied because final: buffer refreshes {:.0} pieces {:.2} MB \
         ({:.0} refreshes with nothing else to do), root views by size {:.0} pieces {:.2} MB ({:.0} whole); \
         copied once: buffer refreshes {:.0} ({:.2} MB), root views by size {:.0} ({:.2} MB); root views bound with a \
         size: {:.0} inside one final range, {:.1} partly in final ranges, {:.0} in none",
        per(SKIPS),
        mb(SKIP_BYTES),
        per(SKIPPED_WHOLE),
        per(SKIPS + 1),
        mb(SKIP_BYTES + 1),
        per(SKIPPED_WHOLE + 1),
        per(UPLOADS),
        mb(UPLOAD_BYTES),
        per(UPLOADS + 1),
        mb(UPLOAD_BYTES + 1),
        per(VIEWS_INSIDE),
        per(VIEWS_PARTLY),
        per(VIEWS_OUTSIDE),
    );
    let readers = ["other readers", "buffer refreshes", "root views by size"];
    tracing::debug!(
        "  streamed chunks per frame, read from title memory inside final ranges: {}; once per generation {:.2} MB; \
         by the check {:.2} MB",
        readers.iter().enumerate().map(|(i, w)| format!("{w} {:.2} MB", mb(READ_INSIDE + i))).collect::<Vec<_>>().join(", "),
        mb(READ_INSIDE + Reader::Once as usize),
        mb(READ_INSIDE + Reader::Check as usize),
    );
    if crate::finals::check::on(Class::Streamed) {
        tracing::debug!(
            "  streamed chunks checked (LARP_STREAMED_FINAL_CHECK) per frame: {:.0} ranges checksummed again \
             ({:.1} MB read for checksums in all); since the start {} ranges whose title bytes changed while final \
             (expected 0), {} whose bytes could not be read at their first copy (not checked)",
            per(CHECKS),
            mb(CHECK_BYTES),
            ever(Class::Streamed, EVER_CHANGED),
            ever(Class::Streamed, EVER_UNREADABLE),
        );
    }
}

#[cfg(test)]
mod tests {
    use std::sync::{Arc, Barrier, atomic::AtomicBool};

    use super::*;

    #[test]
    fn window_slot_initial_publish_dedup_alias_and_clear() {
        let slot = WindowSlot::new();
        assert_eq!(slot.windows(), None);
        assert_eq!(slot.alias(0x1000_0000), None);
        assert!(!slot.note(Windows { cpu: 0, size: 0, gpu: 0 }));
        assert_eq!(slot.seq.load(Ordering::Relaxed), 0);

        let w = Windows { cpu: 0x1000_0000, size: 0x10_0000, gpu: 0x8000_0000 };
        assert!(slot.note(w));
        assert!(!slot.note(w));
        assert_eq!(slot.seq.load(Ordering::Relaxed), 2);
        assert_eq!(slot.windows(), Some(w));
        assert_eq!(slot.alias(0x1000_0000), Some(0x8000_0000));
        assert_eq!(slot.alias(0x100f_ffff), Some(0x800f_ffff));
        assert_eq!(slot.alias(0x1010_0000), None);
        assert_eq!(slot.alias(0x0fff_ffff), None);

        // When window A and window B coincide, addresses inside window A do not alias elsewhere.
        let unaliased = Windows { cpu: 0x2000_0000, size: 0x1000, gpu: 0x2000_0000 };
        assert!(slot.note(unaliased));
        assert_eq!(slot.windows(), Some(unaliased));
        assert_eq!(slot.alias(0x2000_0100), None);

        // Clearing `size` to zero withdraws the active windows view.
        assert!(slot.note(Windows { cpu: 0x2000_0000, size: 0, gpu: 0x3000_0000 }));
        assert_eq!(slot.windows(), None);
        assert_eq!(slot.alias(0x2000_0100), None);
    }

    #[test]
    fn window_slot_waits_for_in_flight_update_instead_of_reading_torn_fields() {
        let slot = Arc::new(WindowSlot::new());
        let w1 = Windows { cpu: 0x1000, size: 0x100, gpu: 0x2000 };
        let w2 = Windows { cpu: 0x3000, size: 0x200, gpu: 0x4000 };
        assert!(slot.note(w1));

        // Simulate a writer mid-update (odd sequence number and only `cpu` written so far).
        slot.seq.store(3, Ordering::Relaxed);
        fence(Ordering::Release);
        slot.cpu.store(w2.cpu, Ordering::Relaxed);

        let reader_started = Arc::new(AtomicBool::new(false));
        let reader_done = Arc::new(AtomicBool::new(false));
        let handle = {
            let slot = Arc::clone(&slot);
            let started = Arc::clone(&reader_started);
            let done = Arc::clone(&reader_done);
            std::thread::spawn(move || {
                started.store(true, Ordering::Release);
                let got = slot.windows();
                done.store(true, Ordering::Release);
                got
            })
        };

        while !reader_started.load(Ordering::Acquire) {
            std::hint::spin_loop();
        }
        std::thread::sleep(std::time::Duration::from_millis(2));
        assert!(!reader_done.load(Ordering::Acquire), "reader returned before even sequence publish");

        slot.size.store(w2.size, Ordering::Relaxed);
        slot.gpu.store(w2.gpu, Ordering::Relaxed);
        slot.seq.store(4, Ordering::Release);

        assert_eq!(handle.join().unwrap(), Some(w2));
    }

    #[test]
    fn window_slot_initial_publish_race_is_tear_free() {
        let w = Windows { cpu: 0x1_0000_0000, size: 0x1000_0000, gpu: 0x2_0000_0000 };
        for _ in 0..300 {
            let slot = Arc::new(WindowSlot::new());
            let barrier = Arc::new(Barrier::new(3));
            let r1 = {
                let slot = Arc::clone(&slot);
                let barrier = Arc::clone(&barrier);
                std::thread::spawn(move || {
                    barrier.wait();
                    (slot.windows(), slot.alias(w.cpu))
                })
            };
            let r2 = {
                let slot = Arc::clone(&slot);
                let barrier = Arc::clone(&barrier);
                std::thread::spawn(move || {
                    barrier.wait();
                    (slot.windows(), slot.alias(w.cpu + 0x40))
                })
            };
            barrier.wait();
            assert!(slot.note(w));

            let (w_seen1, a_seen1) = r1.join().unwrap();
            let (w_seen2, a_seen2) = r2.join().unwrap();
            if let Some(got) = w_seen1 {
                assert_eq!(got, w);
            }
            if let Some(got) = w_seen2 {
                assert_eq!(got, w);
            }
            assert!(a_seen1.is_none() || a_seen1 == Some(w.gpu));
            assert!(a_seen2.is_none() || a_seen2 == Some(w.gpu + 0x40));
        }
    }

    #[test]
    fn window_slot_concurrent_updates_never_tear() {
        let valid = [
            Windows { cpu: 0x1_0000_0000, size: 0x1000_0000, gpu: 0x2_0000_0000 },
            Windows { cpu: 0x3_0000_0000, size: 0x2000_0000, gpu: 0x4_0000_0000 },
            Windows { cpu: 0x5_0000_0000, size: 0x3000_0000, gpu: 0x6_0000_0000 },
            Windows { cpu: 0x7_0000_0000, size: 0, gpu: 0x8_0000_0000 },
        ];
        let slot = Arc::new(WindowSlot::new());
        let stop = Arc::new(AtomicBool::new(false));
        let barrier = Arc::new(Barrier::new(4));

        let readers: Vec<_> = (0..2)
            .map(|_| {
                let slot = Arc::clone(&slot);
                let stop = Arc::clone(&stop);
                let barrier = Arc::clone(&barrier);
                std::thread::spawn(move || {
                    barrier.wait();
                    while !stop.load(Ordering::Relaxed) {
                        if let Some(got) = slot.windows() {
                            assert!(got.size != 0);
                            assert!(valid[..3].contains(&got), "observed torn windows snapshot: {got:?}");
                        }
                    }
                })
            })
            .collect();

        let writers: Vec<_> = (0..2)
            .map(|tid| {
                let slot = Arc::clone(&slot);
                let barrier = Arc::clone(&barrier);
                std::thread::spawn(move || {
                    barrier.wait();
                    for i in 0..2_000 {
                        let idx = (i + tid * 2) % valid.len();
                        slot.note(valid[idx]);
                    }
                })
            })
            .collect();

        for w in writers {
            w.join().unwrap();
        }
        stop.store(true, Ordering::Relaxed);
        for r in readers {
            r.join().unwrap();
        }
    }
}
