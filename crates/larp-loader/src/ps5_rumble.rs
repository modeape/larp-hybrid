//! Single-strength rumble with the PS5 build's motor curve.
//!
//! The title's pad manager holds two rumble emitters: one with a level per
//! motor and one with a single strength that it splits between the motors.
//! Both builds keep the first as it is. They split the single strength
//! differently: the Xbox build (`0x1441c5e30`, with `0x1443a2ba0`) uses a curve
//! for its own motors, the PS5 build (`sub_8B31570`) one for the DualSense's.
//! With strength `v` in [0, 1]:
//!
//! - PS5: below 0.1 only the small motor runs, at `5.8333 v + 0.41667`; from
//!   0.1 the large motor runs at `0.925 v + 0.075`, and from 0.9 the small
//!   motor also runs at full;
//! - Xbox: the small motor runs at `0.996 v + 0.004` (full from 0.9); from
//!   0.5 the large motor also runs, at `0.8 v + 0.2`.
//!
//! This replaces the Xbox emitter's table entry: it splits the strength as
//! the PS5 does and hands the result to the title's two-motor emitter
//! (`0x140c16170`), as the Xbox emitter does with its own split.

use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};

/// The single-strength emitter's table entry and the emitter in it.
const SLOT: usize = 0x619_4e18;
const SINGLE: usize = 0x41c_5e30;
/// The two-motor emitter and its object's table (as the Xbox emitter uses).
const DUAL: usize = 0xc1_6170;
const DUAL_TABLE: usize = 0x65b_4c68;

type Single = extern "system" fn(*const u8, usize, usize);
type Dual = extern "system" fn(*mut u8, usize, usize);

static BASE: AtomicUsize = AtomicUsize::new(0);
/// Whether the PS5 split curve is currently active. When false, [`single`]
/// delegates to the original Xbox emitter unchanged.
static ACTIVE: AtomicBool = AtomicBool::new(false);

/// Enables or disables the PS5 rumble curve at runtime (e.g. when a
/// PlayStation pad connects or disconnects after startup).
pub fn set_active(on: bool) {
    ACTIVE.store(on, Ordering::Relaxed);
}

/// The PS5's split of strength `x`: (large motor, target 0; small motor,
/// target 1). Levels above 1 are full.
pub(crate) fn split(x: f32) -> (f32, f32) {
    let v = if x.is_nan() || x < 0.0 {
        0.0
    } else {
        x.min(1.0)
    };
    if v == 0.0 {
        (0.0, 0.0)
    } else if v < 0.1 {
        (0.0, v * 5.833_333_5 + 0.416_666_7)
    } else if v < 0.9 {
        (v * 0.925 + 0.075, 0.0)
    } else {
        (v * 0.925 + 0.075, 1.0)
    }
}

extern "system" fn single(this: *const u8, arg: usize, sink: usize) {
    let base = BASE.load(Ordering::Relaxed);
    if !ACTIVE.load(Ordering::Relaxed) {
        // SAFETY: the original Xbox single-strength emitter from `SLOT`.
        let original: Single = unsafe { std::mem::transmute(base + SINGLE) };
        original(this, arg, sink);
        return;
    }
    if sink == 0 || this.is_null() {
        return;
    }
    // SAFETY: `this` is the title's single-strength emitter object (strength
    // at +0x10, its id at +8, as the Xbox emitter reads them); the object
    // built here is what the Xbox emitter builds for the two-motor emitter.
    unsafe {
        let strength = std::ptr::read_unaligned(this.add(0x10) as *const f32);
        let (large, small) = split(strength);
        let mut dual = [0u8; 0x18];
        dual[..8].copy_from_slice(&(base + DUAL_TABLE).to_le_bytes());
        dual[8..12].copy_from_slice(&std::ptr::read_unaligned(this.add(8) as *const [u8; 4]));
        dual[0x10..0x14].copy_from_slice(&small.to_le_bytes());
        dual[0x14..0x18].copy_from_slice(&large.to_le_bytes());
        let emit: Dual = std::mem::transmute(base + DUAL);
        emit(dual.as_mut_ptr(), arg, sink);
    }
}

/// Points the single-strength emitter's table entry at [`single`].
///
/// # Safety
/// The image of `size` bytes at `base` stays mapped and nothing of it runs yet.
#[cfg(windows)]
pub unsafe fn install(base: usize, size: usize, active: bool) {
    use windows_sys::Win32::System::Memory::{PAGE_READWRITE, VirtualProtect};
    if SLOT + 8 > size {
        return;
    }
    let at = (base + SLOT) as *mut usize;
    // SAFETY: inside the mapped image (checked above); nothing runs yet.
    unsafe {
        if *at != base + SINGLE {
            tracing::warn!(
                "PS5 rumble curve: not installed, the table entry is not the expected emitter (another build?)"
            );
            return;
        }
        BASE.store(base, Ordering::Relaxed);
        ACTIVE.store(active, Ordering::Relaxed);
        let mut old = 0;
        if VirtualProtect(at as *const _, 8, PAGE_READWRITE, &mut old) == 0 {
            tracing::warn!("PS5 rumble curve: not installed, the table would not become writable");
            return;
        }
        *at = single as *const () as usize;
        VirtualProtect(at as *const _, 8, old, &mut old);
    }
    if active {
        tracing::info!(
            "PS5 rumble curve: single-strength rumble is split between the motors as on the PS5"
        );
    } else {
        tracing::debug!("PS5 rumble curve: hook placed in standby until a PlayStation pad connects");
    }
}

#[cfg(test)]
mod tests {
    use super::split;

    #[test]
    fn ps5_split() {
        assert_eq!(split(0.0), (0.0, 0.0));
        assert_eq!(split(-1.0), (0.0, 0.0));
        let (l, s) = split(0.05);
        assert_eq!(l, 0.0);
        assert!((s - 0.708_333).abs() < 1e-4);
        let (l, s) = split(0.5);
        assert!((l - 0.5375).abs() < 1e-6);
        assert_eq!(s, 0.0);
        let (l, s) = split(2.0);
        assert!((l - 1.0).abs() < 1e-6);
        assert_eq!(s, 1.0);
    }

    #[test]
    fn ps5_split_keeps_the_curve_at_both_thresholds() {
        let (large, small) = split(0.1);
        assert!((large - 0.1675).abs() < 1e-6);
        assert_eq!(small, 0.0);

        let (large, small) = split(0.9);
        assert!((large - 0.9075).abs() < 1e-6);
        assert_eq!(small, 1.0);
    }

    #[test]
    fn ps5_split_sanitizes_non_finite_strengths() {
        assert_eq!(split(f32::NAN), (0.0, 0.0));
        assert_eq!(split(f32::NEG_INFINITY), (0.0, 0.0));
        assert_eq!(split(f32::INFINITY), (1.0, 1.0));
    }
}
