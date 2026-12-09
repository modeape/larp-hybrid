//! The title's stuck weather, build 1.0.2.1 only: the settings'
//! `weather_fix` row (`LARP_WEATHER_FIX`).
//!
//! The title picks each in-game day's weather from the active cycle of the
//! active season set (winter, spring, summer, autumn; two cycles each).
//! Three things of its own keep that schedule from being used, on the
//! consoles as here:
//!
//! 1. A timed weather hold is only cleared, once its end time is past, on
//!    the path of the weather update that runs with no weather forced
//!    (title+0x2371038: the test at +0x23710a0, the clear at +0x2371055).
//!    The update leaves before it while a type is forced or the weather is
//!    frozen, so an expired hold stays.
//! 2. Scripts force a weather type (missions, activities and menus do, on
//!    purpose) and some never let go of it.
//! 3. The season stays the first chapter's winter whatever the story's
//!    progress, and saves keep it, so the later seasons' weather (storms,
//!    heavy rain) never comes.
//!
//! One hook, at the entry of the title's weather update (+0x2370f50), on
//! the thread the title itself reads and writes this state on. About every
//! three seconds, while the option is on, it:
//!
//! - clears a hold the title's own test (+0x23710a0) says is past, writing
//!   what the title writes;
//! - lets go of a forced weather that is still on ten in-game
//!   minutes after a save (the title does not save in a mission), or that
//!   has been on for a whole in-game day, through the title's own release
//!   (+0x2370e70), and never while a timed transition or hold runs;
//! - asks for the season of the furthest story chapter reached through the
//!   title's own set-cycle-by-hash (+0x2370890) under the title's weather
//!   lock, as the title's callers at +0x4c39af0 do; only forward (a later
//!   season is never taken back), only when first seen, after a load or a
//!   time skip or a new chapter, and never while a script holds the weather
//!   or has since picked a season itself.
//!
//! Which weather a day gets stays the title's schedule. No title code is
//! changed but the hook's jump; no file is written. What the title's own
//! functions set here is state the title keeps in its saves as it keeps
//! any season or weather: a save made afterwards has the chapter's season.
//!
//! Before the hook is placed every address is compared with the operand of
//! an instruction of the title that uses it, and the hooked and called
//! functions with their first bytes; one difference, or another build,
//! places nothing. The title's tables behind pointers (the story flags, the
//! season sets and their cycles) are copied through the kernel
//! (`ReadProcessMemory` of our own process, which fails where a page is
//! gone, without a fault) and only the copies are looked at, with their
//! sizes capped.
//!
//! Credits. Portions are ported from `lowbit/ps5-gta6-weather`
//! (GPL-3.0-only; the stale lock and season state machine, the expired
//! hold), by way of boludoz's port to this build (PR 4458). The hook, the
//! address checks and the season asked through the title's own function
//! are FIocker's (PR 3744), after "Weather fix" 3.3 of VI-Patch by ZiZc3,
//! TaPiOn- and idarius, who found the story flags and the seasons they
//! stand for. The forward-only season and the release through the title's
//! own function follow `sov87/larp-weather-fix` (GPL-3.0-or-later), which
//! maxdoorman ported in PR 3715. See `docs/weather.md`.

use std::sync::Mutex;
use std::sync::atomic::{AtomicBool, AtomicU8, AtomicU64, AtomicUsize, Ordering::Relaxed};
use std::time::{Duration, Instant};

use larp_loader::callhook::{self, Regs};

/// Whether the fix is on where the settings file and `LARP_WEATHER_FIX`
/// say nothing. Off: no run on a save that has the stuck weather is known
/// yet (see `docs/weather.md`).
pub const DEFAULT_ON: bool = false;

/// The retail build these offsets are for (1.0.2.1, the BLAKE3 of the exe).
const RETAIL_BUILD: &str = "b99f876b74d4a77f03af5f878223b27bd647b5c35a79d5decd9f716504239e93";

/// How often the hook looks (the weather update runs far more often).
const POLL: Duration = Duration::from_secs(3);
/// More in-game minutes than this between two looks: a save loaded or the
/// time skipped.
const JUMP_MINUTES: i64 = 15;
/// In-game minutes a forced weather may stay before it is taken for left
/// behind: a whole in-game day.
const STALE_PIN_MINUTES: i64 = 24 * 60;
/// In-game minutes after a save for a mission's cleanup to finish.
const SAVE_GRACE_MINUTES: i64 = 10;
/// Asks for a season the title did not take, before that chapter is left.
const MOST_ASKS: u32 = 8;

/// `CWeather::UpdateDynamic`: push rsi ; sub rsp, 0x50.
const WEATHER_UPDATE: usize = 0x237_0f50;
const WEATHER_UPDATE_PROLOGUE: [u8; 5] = [0x56, 0x48, 0x83, 0xec, 0x50];
/// `hold_expired(clock: *const Clock) -> bool`: push rsi ; sub rsp, 0x40 ;
/// vmovups ymm0, [rcx]. True when a hold is set and its end is before the
/// clock with the weather's day and time offsets.
const HOLD_EXPIRED: usize = 0x237_10a0;
const HOLD_EXPIRED_ENTRY: [u8; 9] = [0x56, 0x48, 0x83, 0xec, 0x40, 0xc5, 0xfc, 0x10, 0x01];
/// `clear_forced_weather()`: sub rsp, 0x28 ; vxorps xmm1, xmm1, xmm1 ;
/// mov ecx, -1 ; mov r8b, 1 ; mov [forced type], -1 ; ... ; mov byte
/// [frozen], 0.
const CLEAR_FORCED: usize = 0x237_0e70;
const CLEAR_FORCED_ENTRY: [u8; 18] =
    [0x48, 0x83, 0xec, 0x28, 0xc5, 0xf0, 0x57, 0xc9, 0xb9, 0xff, 0xff, 0xff, 0xff, 0x41, 0xb0, 0x01, 0xc7, 0x05];
/// `set_cycle_by_hash(set: u32, cycle: u32)`: push rsi ; movzx r9d, word
/// [set count].
const SET_CYCLE_BY_HASH: usize = 0x237_0890;
const SET_CYCLE_BY_HASH_ENTRY: [u8; 5] = [0x56, 0x44, 0x0f, 0xb7, 0x0d];
/// The weather lock (recursive), its take and its release.
const WEATHER_LOCK: usize = 0xab4_5e60;
const LOCK: usize = 0x4b40;
const UNLOCK: usize = 0x4d9_dab0;

/// The weather type a timed transition heads for, -1 none.
const OVER_TYPE: usize = 0xab4_61b0;
/// The end of a timed hold, seconds since 1970 in game time, 0 none.
const HOLD_UNTIL: usize = 0xab4_61c8;
/// The weather type a script forced, -1 none.
const FORCED_TYPE: usize = 0xab4_61cc;
/// A byte: the weather frozen by a script.
const FROZEN: usize = 0xab4_61d0;
/// The type a scripted transition comes from, -1 none.
const TRANSITION_FROM: usize = 0xab4_61e8;
/// The season sets (24 bytes each: the hash, the cycles at +8, their count
/// at +0x10; a cycle is 40 bytes, the hash first), their count, and the
/// active set and cycle.
const SETS: usize = 0xab4_6538;
const SET_COUNT: usize = 0xab4_6540;
const ACTIVE_SET: usize = 0xab4_6548;
const ACTIVE_CYCLE: usize = 0xab4_654c;
/// The in-game clock: eight `i32` (weekday, day, month 0-11, year, hour,
/// minute, second, millisecond).
const CLOCK: usize = 0xab5_cdc0;
/// The story flags: the table's capacity (a power of two), the count used,
/// and its entries (12 bytes each, keyed by the flag's hash at `hash &
/// (capacity - 1)` and probed on, 0 empty; the title's lookup is +0x1ac6620).
const FLAGS_CAPACITY: usize = 0x9df_7a28;
const FLAGS_USED: usize = 0x9df_7a2c;
const FLAGS_ENTRIES: usize = 0x9df_7a30;

const SET_BYTES: usize = 0x18;
const CYCLE_BYTES: usize = 0x28;
const FLAG_BYTES: usize = 12;
const SEASONS: usize = 4;
const MAX_CYCLES: usize = 8;
/// The most slots a flag table is taken to have (512 were seen in game).
const MAX_FLAG_SLOTS: u32 = 65_536;

/// The season sets by their names' hashes, in the year's order.
const SEASON_HASHES: [u32; SEASONS] = [0x3eac_282a, 0x6a4f_dbc9, 0x91f6_d955, 0x6c51_f409];

/// The chapters, latest first: the story flag, the season set and its
/// cycle (by hash), and a name for the log (VI-Patch's mapping).
const STORY: [(u32, u32, u32, &str); 5] = [
    (0x9817_5b29, 0x6c51_f409, 0xb0f3_4e0c, "autumn, cycle 0"),
    (0x47b0_3a5c, 0x91f6_d955, 0xe402_eeea, "summer, cycle 0"),
    (0x35c1_167e, 0x6a4f_dbc9, 0x6f9d_6d8a, "spring, cycle 1"),
    (0x63f7_f2eb, 0x6a4f_dbc9, 0x011c_fbc6, "spring, cycle 0"),
    (0x0161_2dbb, 0x3eac_282a, 0xd74c_17e3, "winter, cycle 1"),
];

/// The option's value (`crate::settings`).
static ON: AtomicBool = AtomicBool::new(DEFAULT_ON);
static BASE: AtomicUsize = AtomicUsize::new(0);
/// How the hook stands: one of the `PLACED_*`.
static PLACED: AtomicU8 = AtomicU8::new(PLACED_NOT_ASKED);
const PLACED_NOT_ASKED: u8 = 0;
const PLACED_YES: u8 = 1;
const PLACED_OTHER_BUILD: u8 = 2;
const PLACED_DIFFERS: u8 = 3;
/// Game saves the title has committed in this run (`modules::xgamesave`).
static SAVES: AtomicU64 = AtomicU64::new(0);

static STATE: Mutex<State> = Mutex::new(State::new());

/// The option's value as the run starts (`crate::settings`: the file, or
/// `LARP_WEATHER_FIX`, which wins); `None` is its default. The hook is
/// placed at start only, so a change in the menu is for the next start.
pub fn set(on: Option<bool>) {
    ON.store(on.unwrap_or(DEFAULT_ON), Relaxed);
}

pub fn on() -> bool {
    ON.load(Relaxed)
}

/// The option's line in the menu.
pub fn status() -> String {
    status_of(PLACED.load(Relaxed), on()).to_owned()
}

fn status_of(placed: u8, on: bool) -> &'static str {
    match (placed, on) {
        (PLACED_YES, true) => "active",
        (PLACED_YES, false) => "off",
        (PLACED_OTHER_BUILD, _) => "not for this game build (1.0.2.1 only)",
        (PLACED_DIFFERS, _) => "left out: the game's code is not as expected (see the log)",
        (_, true) => "on from the next start",
        _ => "",
    }
}

/// The title has committed a save container of this name
/// (`modules::xgamesave`). Only the game's save slots count (`SARC...`),
/// not its profile and settings containers.
pub fn saved(container: &str) {
    if container.starts_with("SARC") {
        SAVES.fetch_add(1, Relaxed);
    }
}

/// Hooks the weather update of the image (BLAKE3 `blake3_hex`, `size` bytes
/// at `base`) when the option is on and the image is the retail build with
/// every checked byte as expected. One line in the log either way; on
/// another build nothing is read or written.
///
/// # Safety
/// `base` is the mapped title image of `size` bytes; no title thread runs
/// yet.
pub unsafe fn install(blake3_hex: &str, base: usize, size: usize) {
    // SAFETY: the caller's promise.
    PLACED.store(unsafe { place(on(), blake3_hex, base, size) }, Relaxed);
}

/// [`install`] with the option's value given; how the hook stands after
/// (one of the `PLACED_*`).
///
/// # Safety
/// As [`install`].
unsafe fn place(wanted: bool, blake3_hex: &str, base: usize, size: usize) -> u8 {
    if !wanted {
        tracing::debug!("weather fix: off (the weather_fix option or LARP_WEATHER_FIX=1 turns it on), nothing placed");
        return PLACED_NOT_ASKED;
    }
    if !blake3_hex.eq_ignore_ascii_case(RETAIL_BUILD) {
        tracing::info!("weather fix: not for this game build (1.0.2.1 only), nothing placed");
        return PLACED_OTHER_BUILD;
    }
    // SAFETY: the caller's image.
    let placed = unsafe { checks(base, size) }.and_then(|()| {
        BASE.store(base, Relaxed);
        // SAFETY: the title's mapped code, its first bytes compared in
        // `checks` (whole instructions, position independent); no title
        // thread runs yet.
        unsafe { callhook::hook_entry(base + WEATHER_UPDATE, &WEATHER_UPDATE_PROLOGUE, on_update) }
            .map_err(|e| format!("the weather update not hooked: {e}"))
    });
    match placed {
        Ok(()) => {
            tracing::info!(
                "weather fix: on for build 1.0.2.1 (expired weather holds, weather locks left behind, the season of the story's chapter); weather_fix = off or LARP_WEATHER_FIX=0 turns it off"
            );
            PLACED_YES
        }
        Err(why) => {
            tracing::warn!("weather fix: left out, nothing placed: {why}");
            PLACED_DIFFERS
        }
    }
}

/// An instruction of the title that uses one of the addresses above: where
/// it is, its length, where its 32-bit displacement starts, its first
/// bytes, what the displacement must reach, and what it is.
type Use = (usize, usize, usize, &'static [u8], usize, &'static str);

const USES: [Use; 22] = [
    (0x237_0f62, 7, 2, &[0x80, 0x3d], FROZEN, "the update's frozen test"),
    (0x237_0f9b, 7, 2, &[0x83, 0x3d], FORCED_TYPE, "the update's forced type test"),
    (0x237_0976, 6, 2, &[0x8b, 0x05], TRANSITION_FROM, "the scripted transition read"),
    (0x237_0fa8, 6, 2, &[0x8b, 0x05], ACTIVE_SET, "the update's active set read"),
    (0x237_0fae, 7, 3, &[0x48, 0x8b, 0x0d], SETS, "the update's season sets read"),
    (0x237_0fb5, 6, 2, &[0x8b, 0x15], ACTIVE_CYCLE, "the update's active cycle read"),
    (0x236_fb3c, 7, 3, &[0x0f, 0xb7, 0x15], SET_COUNT, "the season set count read"),
    (0x237_0891, 8, 4, &[0x44, 0x0f, 0xb7, 0x0d], SET_COUNT, "set-cycle-by-hash's set count read"),
    (0x237_089e, 7, 3, &[0x4c, 0x8b, 0x15], SETS, "set-cycle-by-hash's season sets read"),
    (0x237_1038, 8, 4, &[0xc5, 0xfc, 0x10, 0x05], CLOCK, "the update's clock read"),
    (0x237_104c, 5, 1, &[0xe8], HOLD_EXPIRED, "the update's expired hold test"),
    (0x237_1055, 10, 2, &[0xc7, 0x05], HOLD_UNTIL, "the update's expired hold clear"),
    (0x237_10df, 6, 2, &[0x8b, 0x35], HOLD_UNTIL, "the expired hold test's read"),
    (0x237_0e80, 10, 2, &[0xc7, 0x05], FORCED_TYPE, "the release's forced type write"),
    (0x237_0e8f, 7, 2, &[0xc6, 0x05], FROZEN, "the release's frozen write"),
    (0x237_1b69, 6, 2, &[0x8b, 0x0d], OVER_TYPE, "the timed transition's type read"),
    (0x1ac_662f, 7, 3, &[0x44, 0x8b, 0x05], FLAGS_CAPACITY, "the flag lookup's capacity read"),
    (0x1ac_6642, 7, 3, &[0x48, 0x8b, 0x05], FLAGS_ENTRIES, "the flag lookup's entries read"),
    (0x3b2_6d10, 6, 2, &[0xff, 0x05], FLAGS_USED, "the flag insert's count"),
    (0x4c3_9b00, 7, 3, &[0x48, 0x8d, 0x0d], WEATHER_LOCK, "the weather lock"),
    (0x4c3_9b07, 5, 1, &[0xe8], LOCK, "the lock call"),
    (0x4c3_9b46, 5, 1, &[0xe8], SET_CYCLE_BY_HASH, "the set-cycle-by-hash call"),
];

/// The first bytes of the functions hooked or called, and the unlock the
/// title's caller leaves through (`jmp`).
const ENTRIES: [(usize, &[u8], &str); 4] = [
    (WEATHER_UPDATE, &WEATHER_UPDATE_PROLOGUE, "the weather update"),
    (HOLD_EXPIRED, &HOLD_EXPIRED_ENTRY, "the expired hold test"),
    (CLEAR_FORCED, &CLEAR_FORCED_ENTRY, "the forced weather's release"),
    (SET_CYCLE_BY_HASH, &SET_CYCLE_BY_HASH_ENTRY, "set-cycle-by-hash"),
];
const UNLOCK_JUMP: Use = (0x4c3_9b59, 5, 1, &[0xe9], UNLOCK, "the unlock jump");

/// Every address above, checked against the instructions of the title that
/// use it, and the functions against their first bytes.
///
/// # Safety
/// `size` bytes are mapped and readable at `base`.
unsafe fn checks(base: usize, size: usize) -> Result<(), String> {
    let bytes = |at: usize, len: usize| -> Option<&[u8]> {
        // SAFETY: inside the mapped image (checked against its size).
        (at.checked_add(len)? <= size).then(|| unsafe { std::slice::from_raw_parts((base + at) as *const u8, len) })
    };
    for (at, len, disp, op, want, what) in USES.into_iter().chain([UNLOCK_JUMP]) {
        let got = bytes(at, len).filter(|b| b.starts_with(op)).map(|b| {
            let d = i32::from_le_bytes([b[disp], b[disp + 1], b[disp + 2], b[disp + 3]]);
            (at as i64 + len as i64 + i64::from(d)) as usize
        });
        if got != Some(want) {
            return Err(format!("{what} at title+{at:#x} does not reach title+{want:#x} ({got:x?})"));
        }
    }
    for (at, entry, what) in ENTRIES {
        if bytes(at, entry.len()) != Some(entry) {
            return Err(format!("{what} at title+{at:#x} does not start as expected"));
        }
    }
    // The release writes -1 and 0, as it is taken to.
    if bytes(0x237_0e86, 4) != Some(&[0xff; 4]) || bytes(0x237_0e95, 1) != Some(&[0]) {
        return Err("the forced weather's release does not write what is expected".to_owned());
    }
    Ok(())
}

/// The in-game clock as the title keeps it.
#[repr(C)]
#[derive(Clone, Copy, Debug, Default)]
struct Clock {
    weekday: i32,
    day: i32,
    /// 0 to 11.
    month: i32,
    year: i32,
    hour: i32,
    minute: i32,
    second: i32,
    ms: i32,
}

const _: () = assert!(size_of::<Clock>() == 32);

fn clock_valid(c: &Clock) -> bool {
    (0..12).contains(&c.month)
        && (1..=31).contains(&c.day)
        && (0..24).contains(&c.hour)
        && (0..60).contains(&c.minute)
        && (1901..2600).contains(&c.year)
}

/// Minutes that only grow with the clock, for comparing (31-day months).
fn clock_minutes(c: &Clock) -> i64 {
    (((i64::from(c.year) * 12 + i64::from(c.month)) * 31 + i64::from(c.day)) * 1440)
        + i64::from(c.hour) * 60
        + i64::from(c.minute)
}

/// Copies `out.len()` bytes at `addr` of our own process, through the
/// kernel: false, with no fault, where they are not all readable.
#[cfg(windows)]
fn copy(addr: usize, out: &mut [u8]) -> bool {
    use windows_sys::Win32::System::Diagnostics::Debug::ReadProcessMemory;
    use windows_sys::Win32::System::Threading::GetCurrentProcess;
    if addr == 0 || out.is_empty() || addr.checked_add(out.len()).is_none() {
        return false;
    }
    let mut done = 0;
    // SAFETY: the destination is `out`; the kernel checks the source.
    let ok = unsafe { ReadProcessMemory(GetCurrentProcess(), addr as _, out.as_mut_ptr().cast(), out.len(), &mut done) };
    ok != 0 && done == out.len()
}

#[cfg(not(windows))]
fn copy(_addr: usize, _out: &mut [u8]) -> bool {
    false
}

fn u32_at(bytes: &[u8], at: usize) -> u32 {
    u32::from_le_bytes([bytes[at], bytes[at + 1], bytes[at + 2], bytes[at + 3]])
}

/// Why a look at the title's tables came to nothing.
#[derive(Debug, PartialEq, Eq)]
enum Skip {
    /// Not loaded yet, being replaced, or not readable just now: look again.
    NotNow,
    /// Not the tables this was written for: leave the title alone for good.
    Differs(&'static str),
}

/// Whether `hash` is in the flag table copied to `table` (`capacity`
/// entries of 12 bytes), probed as the title probes it.
fn flag_set(table: &[u8], capacity: u32, hash: u32) -> bool {
    let mask = capacity - 1;
    let mut slot = hash & mask;
    for _ in 0..capacity {
        let key = u32_at(table, slot as usize * FLAG_BYTES);
        if key == 0 {
            return false;
        }
        if key == hash {
            return true;
        }
        slot = (slot + 1) & mask;
    }
    false
}

/// The index into [`STORY`] of the furthest chapter whose flag is set,
/// `STORY.len()` with none, from the flag table's header and `read`, which
/// copies the title's memory. `buf` is kept between looks.
fn story_step(
    capacity: u32,
    used: u32,
    entries: usize,
    buf: &mut Vec<u8>,
    read: &dyn Fn(usize, &mut [u8]) -> bool,
) -> Result<usize, Skip> {
    if capacity == 0 || entries == 0 {
        return Ok(STORY.len());
    }
    // A header that is being replaced (a save loading) or is not a table's:
    // nothing is read by it.
    if !capacity.is_power_of_two() || capacity > MAX_FLAG_SLOTS || used > capacity {
        return Err(Skip::NotNow);
    }
    buf.resize(capacity as usize * FLAG_BYTES, 0);
    if !read(entries, buf) {
        return Err(Skip::NotNow);
    }
    Ok(STORY.iter().position(|c| flag_set(buf, capacity, c.0)).unwrap_or(STORY.len()))
}

/// The season sets as the title has them loaded: each set's hash and its
/// cycles' hashes.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
struct Seasons {
    sets: [(u32, [u32; MAX_CYCLES], usize); SEASONS],
}

impl Seasons {
    /// Copies and checks the title's sets (`count` of them at `sets`):
    /// four, each a season known by its hash, each with one to eight cycles.
    fn read(sets: usize, count: u16, read: &dyn Fn(usize, &mut [u8]) -> bool) -> Result<Self, Skip> {
        if count == 0 || sets == 0 {
            return Err(Skip::NotNow);
        }
        if usize::from(count) != SEASONS {
            return Err(Skip::Differs("the season sets are not four"));
        }
        let mut raw = [0u8; SEASONS * SET_BYTES];
        if !read(sets, &mut raw) {
            return Err(Skip::NotNow);
        }
        let mut out = Seasons { sets: [(0, [0; MAX_CYCLES], 0); SEASONS] };
        for (s, set) in raw.chunks_exact(SET_BYTES).enumerate() {
            let hash = u32_at(set, 0);
            let cycles = u64::from_le_bytes(set[8..16].try_into().unwrap_or_default()) as usize;
            let n = usize::from(u16::from_le_bytes([set[0x10], set[0x11]]));
            if !SEASON_HASHES.contains(&hash) {
                return Err(Skip::Differs("a season set is not one of the four known"));
            }
            if n == 0 || n > MAX_CYCLES {
                return Err(Skip::Differs("a season set's cycle count is not 1 to 8"));
            }
            let mut copied = [0u8; MAX_CYCLES * CYCLE_BYTES];
            let copied = &mut copied[..n * CYCLE_BYTES];
            if !read(cycles, copied) {
                return Err(Skip::NotNow);
            }
            out.sets[s].0 = hash;
            out.sets[s].2 = n;
            for (i, cycle) in copied.chunks_exact(CYCLE_BYTES).enumerate() {
                out.sets[s].1[i] = u32_at(cycle, 0);
            }
        }
        Ok(out)
    }

    /// Whether `[set, cycle]` are indices of a set and one of its cycles.
    fn has(&self, at: [u32; 2]) -> bool {
        self.sets.get(at[0] as usize).is_some_and(|s| (at[1] as usize) < s.2)
    }

    /// The indices of the set and cycle with these hashes.
    fn find(&self, set: u32, cycle: u32) -> Option<[u32; 2]> {
        let s = self.sets.iter().position(|s| s.0 == set)?;
        let c = self.sets[s].1[..self.sets[s].2].iter().position(|&h| h == cycle)?;
        Some([s as u32, c as u32])
    }

    /// How far on in the year `[set, cycle]` is: the season's place, then
    /// the cycle's.
    fn rank(&self, at: [u32; 2]) -> Option<usize> {
        if !self.has(at) {
            return None;
        }
        let season = SEASON_HASHES.iter().position(|&h| h == self.sets[at[0] as usize].0)?;
        Some(season * MAX_CYCLES + at[1] as usize)
    }

    /// The season of chapter `step` of [`STORY`] if it is later in the year
    /// than the `active` one: `Ok(None)` with no chapter yet, or the title
    /// already there or further on.
    fn ahead(&self, step: usize, active: [u32; 2]) -> Result<Option<[u32; 2]>, Skip> {
        let Some(&(_, set, cycle, _)) = STORY.get(step) else { return Ok(None) };
        let want = self.find(set, cycle).ok_or(Skip::Differs("a chapter's season is not in the season sets"))?;
        let now = self.rank(active).ok_or(Skip::NotNow)?;
        Ok(self.rank(want).filter(|&r| r > now).map(|_| want))
    }
}

/// What the hook remembers between its looks.
#[derive(Debug)]
struct Session {
    have_last: bool,
    /// A season is to be asked for once nothing holds the weather.
    pending: bool,
    have_active: bool,
    step: usize,
    last_active: [u32; 2],
    /// The season last asked for and taken.
    written: [u32; 2],
    last_minutes: i64,
    pin_since: i64,
    saved_at: i64,
    last_save: i64,
    pin: i32,
}

/// What a look decides.
#[derive(Debug, PartialEq, Eq)]
struct Decision {
    /// Let go of the forced weather, and why.
    release_pin: Option<&'static str>,
    /// Ask for this set and cycle (indices), named for the log.
    set_season: Option<([u32; 2], &'static str)>,
}

impl Session {
    const fn new() -> Self {
        Self {
            have_last: false,
            pending: false,
            have_active: false,
            step: usize::MAX,
            last_active: [0; 2],
            written: [u32::MAX; 2],
            last_minutes: 0,
            pin_since: 0,
            saved_at: -1,
            last_save: -1,
            pin: -1,
        }
    }

    /// One look: `active` the title's set and cycle, `want` the chapter's
    /// where it is further on, `step` the chapter, `pin` the forced type
    /// (-1 none), `held` a timed transition or hold running, `frozen` the
    /// weather frozen by a script, `saves` the game saves committed so far.
    #[allow(clippy::too_many_arguments)]
    fn decide(
        &mut self,
        clock: &Clock,
        active: [u32; 2],
        want: Option<[u32; 2]>,
        step: usize,
        mut pin: i32,
        held: bool,
        frozen: bool,
        saves: i64,
    ) -> Decision {
        let minutes = clock_minutes(clock);
        let jumped = self.have_last && (minutes < self.last_minutes || minutes - self.last_minutes > JUMP_MINUTES);
        let changed = self.have_active && active != self.last_active;
        let ours = active == self.written;
        if !self.have_last || jumped || step != self.step {
            // First sight, a save loaded or the time skipped, or a new chapter.
            self.pending = true;
        } else if changed && !ours {
            // A script picked this season on purpose: left until the next
            // load or chapter.
            self.pending = false;
        }
        self.have_last = true;
        self.last_minutes = minutes;
        self.step = step;
        self.have_active = true;
        self.last_active = active;

        let saved = self.last_save >= 0 && saves > self.last_save;
        if saves > self.last_save {
            self.last_save = saves;
        }
        let mut release_pin = None;
        if pin < 0 || held {
            self.pin = -1;
        } else if pin != self.pin || jumped {
            self.pin = pin;
            self.pin_since = minutes;
            self.saved_at = if saved && !jumped { minutes } else { -1 };
        } else {
            if saved {
                // A save while this weather is forced: no mission owns it.
                self.saved_at = minutes;
            }
            let why = if self.saved_at >= 0 && minutes - self.saved_at >= SAVE_GRACE_MINUTES {
                Some("still on after a save")
            } else if minutes - self.pin_since >= STALE_PIN_MINUTES {
                Some("on for a whole in-game day")
            } else {
                None
            };
            if let Some(why) = why {
                release_pin = Some(why);
                self.pin = -1;
                pin = -1;
            }
        }

        let mut set_season = None;
        if self.pending {
            match want {
                None => self.pending = false,
                Some(w) if w == active => self.pending = false,
                Some(w) if pin < 0 && !held && !frozen => set_season = Some((w, STORY[step].3)),
                // A script holds the weather: wait until it lets go.
                Some(_) => {}
            }
        }
        Decision { release_pin, set_season }
    }
}

struct State {
    session: Session,
    next: Option<Instant>,
    /// The title's tables were not the ones expected: nothing more is done.
    idle: bool,
    /// Asks the title did not take.
    failed: u32,
    flags: Vec<u8>,
}

impl State {
    const fn new() -> Self {
        Self { session: Session::new(), next: None, idle: false, failed: 0, flags: Vec::new() }
    }
}

/// A global of the title's image.
///
/// # Safety
/// The hook is placed (`checks` passed, [`BASE`] set); `rva` is one of the
/// checked globals.
unsafe fn at<T: Copy>(rva: usize) -> T {
    // SAFETY: the caller's promise.
    unsafe { std::ptr::read_volatile((BASE.load(Relaxed) + rva) as *const T) }
}

unsafe extern "C" fn on_update(_regs: *mut Regs) {
    if !on() {
        return;
    }
    // The update's own thread only; a second one would find it taken.
    let Ok(mut state) = STATE.try_lock() else { return };
    let now = Instant::now();
    if state.idle || state.next.is_some_and(|next| now < next) {
        return;
    }
    state.next = Some(now + POLL);
    // SAFETY: the hook is placed, on the thread that runs the title's
    // weather update.
    unsafe { look(&mut state) };
}

/// One look at the title's weather, and what the fix does about it.
///
/// # Safety
/// The hook is placed; called at the entry of the title's weather update,
/// on its thread.
unsafe fn look(state: &mut State) {
    let base = BASE.load(Relaxed);
    // SAFETY (the reads below): checked globals of the image.
    let clock = unsafe { at::<Clock>(CLOCK) };
    if !clock_valid(&clock) {
        return;
    }
    let date = format!("{}-{:02}-{:02} {:02}:{:02}", clock.year, clock.month + 1, clock.day, clock.hour, clock.minute);
    let mut hold = unsafe { at::<i32>(HOLD_UNTIL) };
    if hold > 0 {
        // SAFETY: the title's own test (its first bytes checked), which
        // only reads the clock it is given and the weather's offsets, as
        // the update calls it a little further on.
        let expired = unsafe {
            let hold_expired: unsafe extern "system" fn(*const Clock) -> u8 = std::mem::transmute(base + HOLD_EXPIRED);
            hold_expired(&clock) != 0
        };
        if expired {
            // SAFETY: the title's own write (+0x2371055), on its thread.
            unsafe { std::ptr::write_volatile((base + HOLD_UNTIL) as *mut i32, 0) };
            hold = 0;
            tracing::info!(%date, "weather fix: cleared an expired weather hold");
        }
    }
    let (forced, frozen, over, from) = unsafe {
        (at::<i32>(FORCED_TYPE), at::<u8>(FROZEN) != 0, at::<i32>(OVER_TYPE), at::<i32>(TRANSITION_FROM))
    };
    let active = unsafe { [at::<u32>(ACTIVE_SET), at::<u32>(ACTIVE_CYCLE)] };
    let (capacity, used, entries) =
        unsafe { (at::<u32>(FLAGS_CAPACITY), at::<u32>(FLAGS_USED), at::<usize>(FLAGS_ENTRIES)) };
    let (sets, set_count) = unsafe { (at::<usize>(SETS), at::<u16>(SET_COUNT)) };

    let tables = story_step(capacity, used, entries, &mut state.flags, &copy).and_then(|step| {
        let seasons = Seasons::read(sets, set_count, &copy)?;
        Ok((step, seasons.ahead(step, active)?))
    });
    let (step, want) = match tables {
        Ok(found) => found,
        Err(Skip::NotNow) => return,
        Err(Skip::Differs(why)) => {
            state.idle = true;
            tracing::warn!("weather fix: {why}; the title's weather is left as it is");
            return;
        }
    };

    // A timed transition or hold, or a scripted transition, under way.
    let held = over >= 0 || hold != 0 || from != -1;
    let saves = SAVES.load(Relaxed).min(i64::MAX as u64) as i64;
    let decision = state.session.decide(&clock, active, want, step, forced, held, frozen, saves);

    if let Some(why) = decision.release_pin {
        // SAFETY: the title's lock and its own release (first bytes
        // checked), on the thread of its weather update.
        unsafe {
            locked(base, || {
                let clear: unsafe extern "system" fn() = std::mem::transmute(base + CLEAR_FORCED);
                clear();
            });
        }
        tracing::info!(%date, forced, frozen, why, "weather fix: let go of a weather lock a script left behind");
    }
    if let Some((want, name)) = decision.set_season {
        let (set, cycle) = (STORY[step].1, STORY[step].2);
        // SAFETY: the title's lock and set-cycle-by-hash (checked), called
        // with the arguments its own callers pass, on the thread of its
        // weather update.
        unsafe {
            locked(base, || {
                let set_by_hash: unsafe extern "system" fn(u32, u32) = std::mem::transmute(base + SET_CYCLE_BY_HASH);
                set_by_hash(set, cycle);
            });
        }
        // SAFETY: as the reads above.
        let now = unsafe { [at::<u32>(ACTIVE_SET), at::<u32>(ACTIVE_CYCLE)] };
        if now == want {
            state.failed = 0;
            state.session.pending = false;
            state.session.written = want;
            state.session.last_active = want;
            tracing::info!(
                %date,
                from_set = active[0],
                from_cycle = active[1],
                "weather fix: season set to {name}, as the story stands"
            );
        } else {
            state.failed += 1;
            if state.failed >= MOST_ASKS {
                state.failed = 0;
                state.session.pending = false;
                tracing::warn!("weather fix: the title did not take the season {name}; left as it is");
            }
        }
    }
}

/// Runs `inside` with the title's weather lock held.
///
/// # Safety
/// The hook is placed (`base` the checked image), on a title thread.
unsafe fn locked(base: usize, inside: impl FnOnce()) {
    // SAFETY: the title's lock and unlock (checked in `checks`), as its
    // callers at +0x4c39af0 use them; the lock is recursive.
    unsafe {
        let lock: unsafe extern "system" fn(usize) = std::mem::transmute(base + LOCK);
        let unlock: unsafe extern "system" fn(usize) = std::mem::transmute(base + UNLOCK);
        lock(base + WEATHER_LOCK);
        inside();
        unlock(base + WEATHER_LOCK);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn mk_clock(year: i32, month: i32, day: i32, hour: i32, minute: i32) -> Clock {
        Clock { weekday: 0, day, month, year, hour, minute, second: 0, ms: 0 }
    }

    /// A flag table of `capacity` slots with `keys` put where the title
    /// probes for them.
    fn flag_table(capacity: u32, keys: &[u32]) -> Vec<u8> {
        let mut table = vec![0u8; capacity as usize * FLAG_BYTES];
        for &key in keys {
            let mut slot = key & (capacity - 1);
            while u32_at(&table, slot as usize * FLAG_BYTES) != 0 {
                slot = (slot + 1) & (capacity - 1);
            }
            table[slot as usize * FLAG_BYTES..][..4].copy_from_slice(&key.to_le_bytes());
        }
        table
    }

    /// Memory for the tests: blocks by address; a read outside one fails,
    /// as the kernel's does.
    struct Memory(Vec<(usize, Vec<u8>)>);

    impl Memory {
        fn read(&self, addr: usize, out: &mut [u8]) -> bool {
            self.0.iter().any(|(at, bytes)| {
                let Some(from) = addr.checked_sub(*at) else { return false };
                let Some(src) = bytes.get(from..from + out.len()) else { return false };
                out.copy_from_slice(src);
                true
            })
        }
    }

    const SETS_AT: usize = 0x1000;

    /// The title's sets as loaded: every season with two cycles, the
    /// chapters' cycles where [`STORY`] has them, at `SETS_AT`.
    fn title_sets() -> Memory {
        let cycles: [[u32; 2]; SEASONS] =
            [[0x1111_0000, 0xd74c_17e3], [0x011c_fbc6, 0x6f9d_6d8a], [0xe402_eeea, 0x2222_0001], [0xb0f3_4e0c, 0x3333_0001]];
        let mut sets = vec![0u8; SEASONS * SET_BYTES];
        let mut blocks = Vec::new();
        for s in 0..SEASONS {
            let at = 0x2000 + s * 0x100;
            let set = &mut sets[s * SET_BYTES..][..SET_BYTES];
            set[..4].copy_from_slice(&SEASON_HASHES[s].to_le_bytes());
            set[8..16].copy_from_slice(&(at as u64).to_le_bytes());
            set[0x10..0x12].copy_from_slice(&2u16.to_le_bytes());
            let mut block = vec![0u8; 2 * CYCLE_BYTES];
            for (i, hash) in cycles[s].iter().enumerate() {
                block[i * CYCLE_BYTES..][..4].copy_from_slice(&hash.to_le_bytes());
            }
            blocks.push((at, block));
        }
        blocks.push((SETS_AT, sets));
        Memory(blocks)
    }

    fn seasons() -> Seasons {
        let memory = title_sets();
        Seasons::read(SETS_AT, 4, &|a, o| memory.read(a, o)).expect("the title's sets")
    }

    #[test]
    fn a_flag_is_found_where_the_title_probes_for_it() {
        // 0x0161_2dbb & 15 = 11; its slot taken, it is one further on.
        let table = flag_table(16, &[0x1000_000b, 0x0161_2dbb]);
        assert_eq!(u32_at(&table, 12 * FLAG_BYTES), 0x0161_2dbb);
        assert!(flag_set(&table, 16, 0x0161_2dbb));
        assert!(flag_set(&table, 16, 0x1000_000b));
        assert!(!flag_set(&table, 16, 0x9817_5b29));
        // A full table without the flag ends the probe.
        let full = flag_table(4, &[1, 2, 3, 4]);
        assert!(!flag_set(&full, 4, 0x9817_5b29));
    }

    #[test]
    fn the_furthest_chapter_whose_flag_is_set_is_the_step() {
        let table = flag_table(512, &[0x0161_2dbb, 0x63f7_f2eb, 0x47b0_3a5c, 0xdead_beef]);
        let memory = Memory(vec![(0x5000, table)]);
        let read = |a: usize, o: &mut [u8]| memory.read(a, o);
        let mut buf = Vec::new();
        // Summer is the furthest of the three set.
        assert_eq!(story_step(512, 4, 0x5000, &mut buf, &read), Ok(1));
        // No table yet: no chapter, the title's weather as it is.
        assert_eq!(story_step(0, 0, 0, &mut buf, &read), Ok(STORY.len()));
        assert_eq!(story_step(512, 0, 0, &mut buf, &read), Ok(STORY.len()));
    }

    #[test]
    fn a_flag_table_that_is_not_one_is_not_read() {
        let memory = Memory(vec![(0x5000, flag_table(512, &[0x9817_5b29]))]);
        let reads = std::cell::Cell::new(0);
        let read = |a: usize, o: &mut [u8]| {
            reads.set(reads.get() + 1);
            memory.read(a, o)
        };
        let mut buf = Vec::new();
        // An oversized capacity, one that is no power of two, more used than there is room for.
        assert_eq!(story_step(MAX_FLAG_SLOTS * 2, 4, 0x5000, &mut buf, &read), Err(Skip::NotNow));
        assert_eq!(story_step(u32::MAX, 4, 0x5000, &mut buf, &read), Err(Skip::NotNow));
        assert_eq!(story_step(500, 4, 0x5000, &mut buf, &read), Err(Skip::NotNow));
        assert_eq!(story_step(512, 513, 0x5000, &mut buf, &read), Err(Skip::NotNow));
        assert_eq!(reads.get(), 0, "nothing is read by a header that is not a table's");
        // The capacity says more than is mapped: the copy fails, nothing is decided.
        assert_eq!(story_step(1024, 4, 0x5000, &mut buf, &read), Err(Skip::NotNow));
        // Freed since: the same.
        assert_eq!(story_step(512, 4, 0x9000, &mut buf, &read), Err(Skip::NotNow));
        assert_eq!(story_step(512, 4, 0x5000, &mut buf, &read), Ok(0));
    }

    #[test]
    fn the_season_sets_are_read_as_the_title_has_them() {
        let s = seasons();
        assert_eq!(s.find(0x3eac_282a, 0xd74c_17e3), Some([0, 1]));
        assert_eq!(s.find(0x6c51_f409, 0xb0f3_4e0c), Some([3, 0]));
        assert_eq!(s.find(0x6c51_f409, 0xd74c_17e3), None);
        // Every chapter's season is in them, and each is later than the one before.
        let ranks: Vec<usize> =
            STORY.iter().map(|c| s.rank(s.find(c.1, c.2).expect("a chapter's season")).unwrap()).collect();
        assert!(ranks.windows(2).all(|w| w[0] > w[1]), "{ranks:?}");
    }

    #[test]
    fn season_sets_that_are_not_the_titles_leave_it_alone() {
        let good = title_sets();
        let read_good = |a: usize, o: &mut [u8]| good.read(a, o);
        // Not loaded yet.
        assert_eq!(Seasons::read(0, 4, &read_good), Err(Skip::NotNow));
        assert_eq!(Seasons::read(SETS_AT, 0, &read_good), Err(Skip::NotNow));
        // Another number of sets.
        assert!(matches!(Seasons::read(SETS_AT, 5, &read_good), Err(Skip::Differs(_))));
        // The sets' pointer reaches nothing.
        assert_eq!(Seasons::read(0x7000, 4, &read_good), Err(Skip::NotNow));

        let patched = |at: usize, bytes: &[u8]| {
            let mut m = title_sets();
            let sets = &mut m.0.iter_mut().find(|(a, _)| *a == SETS_AT).unwrap().1;
            sets[at..at + bytes.len()].copy_from_slice(bytes);
            Seasons::read(SETS_AT, 4, &|a, o| m.read(a, o))
        };
        // A set that is no season; a cycle count of none, and of too many.
        assert!(matches!(patched(SET_BYTES, &0xdead_beef_u32.to_le_bytes()), Err(Skip::Differs(_))));
        assert!(matches!(patched(0x10, &0u16.to_le_bytes()), Err(Skip::Differs(_))));
        assert!(matches!(patched(0x10, &9u16.to_le_bytes()), Err(Skip::Differs(_))));
        // A cycles pointer that is null, and one that reaches nothing.
        assert_eq!(patched(8, &0u64.to_le_bytes()), Err(Skip::NotNow));
        assert_eq!(patched(8, &0x7000_u64.to_le_bytes()), Err(Skip::NotNow));
        // More cycles than are mapped (8 of 40 bytes in a block of 80).
        assert_eq!(patched(0x10, &8u16.to_le_bytes()), Err(Skip::NotNow));
    }

    #[test]
    fn the_season_only_goes_forward() {
        let s = seasons();
        // Summer's chapter (step 1) from the winter the title loads with.
        assert_eq!(s.ahead(1, [0, 0]), Ok(Some([2, 0])));
        // Already there, or further on (autumn; summer's second cycle): left.
        assert_eq!(s.ahead(1, [2, 0]), Ok(None));
        assert_eq!(s.ahead(1, [3, 0]), Ok(None));
        assert_eq!(s.ahead(1, [2, 1]), Ok(None));
        // No chapter yet.
        assert_eq!(s.ahead(STORY.len(), [0, 0]), Ok(None));
        // The first chapter's winter is the second cycle of the first set.
        assert_eq!(s.ahead(4, [0, 0]), Ok(Some([0, 1])));
        // An active index at its count's boundary, or past it: nothing is decided.
        assert_eq!(s.ahead(1, [0, 2]), Err(Skip::NotNow));
        assert_eq!(s.ahead(1, [4, 0]), Err(Skip::NotNow));
        assert!(s.has([3, 1]) && !s.has([3, 2]) && !s.has([4, 0]));
    }

    #[test]
    fn a_script_s_season_is_left_until_a_load_or_a_new_chapter() {
        let mut s = Session::new();
        let c0 = mk_clock(2026, 0, 10, 12, 0);
        // First sight: the chapter's summer (set 2, cycle 0) is asked for.
        let d = s.decide(&c0, [0, 0], Some([2, 0]), 1, -1, false, false, 0);
        assert_eq!(d, Decision { release_pin: None, set_season: Some(([2, 0], "summer, cycle 0")) });
        // As `look` does once the title took it.
        s.pending = false;
        s.written = [2, 0];
        s.last_active = [2, 0];

        // A script switches to another season on purpose: left alone.
        let c1 = mk_clock(2026, 0, 10, 12, 5);
        assert_eq!(s.decide(&c1, [1, 0], Some([2, 0]), 1, -1, false, false, 0).set_season, None);
        let c2 = mk_clock(2026, 0, 10, 12, 10);
        assert_eq!(s.decide(&c2, [1, 0], Some([2, 0]), 1, -1, false, false, 0).set_season, None);

        // After a load or a time skip (more than 15 minutes): asked for again.
        let c3 = mk_clock(2026, 0, 10, 14, 0);
        assert_eq!(s.decide(&c3, [1, 0], Some([2, 0]), 1, -1, false, false, 0).set_season, Some(([2, 0], "summer, cycle 0")));
        // And at a new chapter.
        s.pending = false;
        let c4 = mk_clock(2026, 0, 10, 14, 5);
        assert_eq!(s.decide(&c4, [2, 0], Some([3, 0]), 0, -1, false, false, 0).set_season, Some(([3, 0], "autumn, cycle 0")));
    }

    #[test]
    fn nothing_is_asked_while_a_script_holds_the_weather() {
        let mut s = Session::new();
        let c0 = mk_clock(2026, 0, 10, 12, 0);
        // A forced type, then a timed transition or hold: the season waits.
        assert_eq!(s.decide(&c0, [0, 0], Some([2, 0]), 1, 3, false, false, 0), Decision { release_pin: None, set_season: None });
        let c1 = mk_clock(2026, 0, 10, 12, 3);
        assert_eq!(s.decide(&c1, [0, 0], Some([2, 0]), 1, -1, true, false, 0), Decision { release_pin: None, set_season: None });
        // Frozen by a script: the season waits too.
        let c2 = mk_clock(2026, 0, 10, 12, 5);
        assert_eq!(s.decide(&c2, [0, 0], Some([2, 0]), 1, -1, false, true, 0), Decision { release_pin: None, set_season: None });
        // Let go of: asked for now.
        let c2 = mk_clock(2026, 0, 10, 12, 6);
        assert_eq!(s.decide(&c2, [0, 0], Some([2, 0]), 1, -1, false, false, 0).set_season, Some(([2, 0], "summer, cycle 0")));
    }

    #[test]
    fn a_forced_weather_is_let_go_after_a_save_or_a_whole_day_but_not_while_held() {
        let mut s = Session::new();
        // A forced type 3, no save since the start.
        let c0 = mk_clock(2026, 0, 10, 10, 0);
        assert_eq!(s.decide(&c0, [0, 0], None, STORY.len(), 3, false, false, 0).release_pin, None);
        // The title saves at 10:05 with it still on: ten minutes are waited.
        let c1 = mk_clock(2026, 0, 10, 10, 5);
        assert_eq!(s.decide(&c1, [0, 0], None, STORY.len(), 3, false, false, 1).release_pin, None);
        let c2 = mk_clock(2026, 0, 10, 10, 14);
        assert_eq!(s.decide(&c2, [0, 0], None, STORY.len(), 3, false, false, 1).release_pin, None);
        // A timed transition or hold running: neither let go of nor a season asked.
        let mut held = Session::new();
        held.decide(&c0, [0, 0], None, STORY.len(), 3, false, false, 0);
        held.decide(&c1, [0, 0], None, STORY.len(), 3, false, false, 1);
        let d = held.decide(&mk_clock(2026, 0, 10, 10, 15), [0, 0], Some([2, 0]), 1, 3, true, false, 1);
        assert_eq!(d, Decision { release_pin: None, set_season: None });
        // Still on at 10:15: let go of.
        let c3 = mk_clock(2026, 0, 10, 10, 15);
        assert_eq!(s.decide(&c3, [0, 0], None, STORY.len(), 3, false, false, 1).release_pin, Some("still on after a save"));

        // With no save, a forced type on through a whole in-game day.
        let mut t = mk_clock(2026, 0, 11, 0, 0);
        assert_eq!(s.decide(&t, [0, 0], None, STORY.len(), 5, false, false, 1).release_pin, None);
        let mut released = None;
        for step in 1..=145 {
            t.hour = (step * 10) / 60 % 24;
            t.minute = (step * 10) % 60;
            t.day = 11 + (step * 10) / 1440;
            if let Some(why) = s.decide(&t, [0, 0], None, STORY.len(), 5, false, false, 1).release_pin {
                released = Some((step, why));
                break;
            }
        }
        assert_eq!(released, Some((144, "on for a whole in-game day")));
    }

    #[test]
    fn a_save_before_the_weather_was_forced_or_before_a_load_does_not_count() {
        let mut s = Session::new();
        let c0 = mk_clock(2026, 0, 10, 10, 0);
        s.decide(&c0, [0, 0], None, STORY.len(), -1, false, false, 0);
        // A save with nothing forced, then a mission forces a type.
        let c1 = mk_clock(2026, 0, 10, 10, 5);
        s.decide(&c1, [0, 0], None, STORY.len(), -1, false, false, 1);
        let c2 = mk_clock(2026, 0, 10, 10, 10);
        assert_eq!(s.decide(&c2, [0, 0], None, STORY.len(), 7, false, false, 1).release_pin, None);
        let c3 = mk_clock(2026, 0, 10, 10, 25);
        assert_eq!(s.decide(&c3, [0, 0], None, STORY.len(), 7, false, false, 1).release_pin, None);
        // Another type forced: the day is counted from there.
        let c4 = mk_clock(2026, 0, 10, 10, 30);
        assert_eq!(s.decide(&c4, [0, 0], None, STORY.len(), 8, false, false, 1).release_pin, None);
    }

    #[test]
    fn only_the_games_save_slots_count_as_saves() {
        let before = SAVES.load(Relaxed);
        saved("Player");
        saved("SettingsProfileSettings");
        assert_eq!(SAVES.load(Relaxed), before);
        saved("SARC0004");
        assert_eq!(SAVES.load(Relaxed), before + 1);
    }

    #[test]
    fn other_bytes_are_left_alone() {
        // Zeroes where the title's code would be: the first check fails.
        let image = vec![0u8; 0x4c4_0000];
        // SAFETY: the vector's bytes.
        unsafe {
            assert!(checks(image.as_ptr() as usize, image.len()).is_err());
            // An image too small to hold the code is not read past its end.
            assert!(checks(image.as_ptr() as usize, 16).is_err());
        }
        // Another build: nothing read, nothing placed, and said so. Off: the same.
        // SAFETY: nothing is read for another build's hash, or with the option off.
        unsafe {
            assert_eq!(place(true, "00", 0, 0), PLACED_OTHER_BUILD);
            assert_eq!(place(false, RETAIL_BUILD, 0, 0), PLACED_NOT_ASKED);
            // The retail build's hash over other bytes: the checks say no.
            assert_eq!(place(true, RETAIL_BUILD, image.as_ptr() as usize, image.len()), PLACED_DIFFERS);
        }
        assert_eq!(BASE.load(Relaxed), 0);
        assert_eq!(status_of(PLACED_OTHER_BUILD, true), "not for this game build (1.0.2.1 only)");
        assert_eq!(status_of(PLACED_NOT_ASKED, true), "on from the next start");
        assert_eq!(status_of(PLACED_NOT_ASKED, false), "");
        assert_eq!(status_of(PLACED_YES, true), "active");
    }

    /// A stale table fails here, not at install: the sites are distinct,
    /// each displacement lies inside its instruction after its first
    /// bytes, and what is hooked and called is what the uses reach.
    #[test]
    fn the_checked_sites_are_consistent() {
        let mut sites: Vec<usize> = USES.iter().chain([&UNLOCK_JUMP]).map(|u| u.0).collect();
        for &(at, len, disp, op, want, what) in USES.iter().chain([&UNLOCK_JUMP]) {
            assert!(disp >= op.len() && disp + 4 <= len, "{what}");
            assert!(at != 0 && want != 0, "{what}");
        }
        sites.sort_unstable();
        sites.dedup();
        assert_eq!(sites.len(), USES.len() + 1, "two uses at one place");
        let reached = |target: usize| USES.iter().any(|u| u.4 == target);
        for global in [
            OVER_TYPE, HOLD_UNTIL, FORCED_TYPE, FROZEN, TRANSITION_FROM, SETS, SET_COUNT, ACTIVE_SET, ACTIVE_CYCLE,
            CLOCK, FLAGS_CAPACITY, FLAGS_USED, FLAGS_ENTRIES, WEATHER_LOCK, LOCK, HOLD_EXPIRED, SET_CYCLE_BY_HASH,
        ] {
            assert!(reached(global), "title+{global:#x} is used unchecked");
        }
        assert_eq!(UNLOCK_JUMP.4, UNLOCK);
        assert!(ENTRIES.iter().any(|e| e.0 == CLEAR_FORCED) && ENTRIES.iter().any(|e| e.0 == WEATHER_UPDATE));
        // The release's two writes are inside the function whose first bytes are checked.
        assert!((CLEAR_FORCED..CLEAR_FORCED + 0x30).contains(&0x237_0e80));
        assert!((CLEAR_FORCED..CLEAR_FORCED + 0x30).contains(&0x237_0e8f));
        // The chapters' flags and cycles differ.
        for (i, a) in STORY.iter().enumerate() {
            assert!(SEASON_HASHES.contains(&a.1));
            for b in &STORY[i + 1..] {
                assert_ne!(a.0, b.0);
                assert_ne!(a.2, b.2);
            }
        }
    }

    #[test]
    fn the_default_is_the_one_the_settings_name() {
        let named = larp_game::settings::Target::WeatherFix.layer_default();
        assert_eq!(named, Some(if DEFAULT_ON { "on" } else { "off" }));
    }

    #[test]
    fn the_clock_is_checked_before_it_is_used() {
        assert!(clock_valid(&mk_clock(2026, 5, 15, 12, 30)));
        assert!(!clock_valid(&mk_clock(0, 0, 0, 0, 0)));
        assert!(!clock_valid(&mk_clock(2026, 12, 1, 0, 0)));
        assert!(clock_minutes(&mk_clock(2026, 0, 31, 23, 59)) < clock_minutes(&mk_clock(2026, 1, 1, 0, 0)));
    }
}
