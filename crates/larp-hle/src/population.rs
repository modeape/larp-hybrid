//! Live crowd/traffic population scaling (`larp_game::hooks::Population`) for
//! reducing dense-scene CPU and draw overhead.
//!
//! Population density getters in the title return a `f32` multiplier in `xmm0`.
//! Multiplying those return values live scales ambient pedestrian counts,
//! scenario peds, active traffic vehicles, and parked vehicles without waiting
//! for a restart or modifying assets.

use std::sync::OnceLock;
use std::sync::atomic::{AtomicBool, AtomicU32, Ordering};

const MAX_DENSITY_SCALE: f32 = 1.5;

static CROWD_SCALE_BITS: AtomicU32 = AtomicU32::new(1.0_f32.to_bits());
static CROWD_CAP_SCALE_BITS: AtomicU32 = AtomicU32::new(1.0_f32.to_bits());
static TRAFFIC_SCALE_BITS: AtomicU32 = AtomicU32::new(1.0_f32.to_bits());
static HOOKED: AtomicBool = AtomicBool::new(false);

struct HookTargets {
    crowd_cap: &'static AtomicU32,
    crowd: &'static AtomicU32,
    traffic: &'static AtomicU32,
}

static HOOK_TARGETS: OnceLock<HookTargets> = OnceLock::new();

fn clamp_scale(scale: Option<f32>) -> f32 {
    match scale {
        Some(v) if v.is_finite() => v.clamp(0.0, MAX_DENSITY_SCALE),
        _ => 1.0,
    }
}

/// Registers local hook atomics in the binary crate so naked detours can
/// load scale factors with a single local RIP-relative `vmulss`.
pub fn set_hook_targets(
    crowd_cap: &'static AtomicU32,
    crowd: &'static AtomicU32,
    traffic: &'static AtomicU32,
) {
    crowd_cap.store(CROWD_CAP_SCALE_BITS.load(Ordering::Acquire), Ordering::Release);
    crowd.store(CROWD_SCALE_BITS.load(Ordering::Acquire), Ordering::Release);
    traffic.store(TRAFFIC_SCALE_BITS.load(Ordering::Acquire), Ordering::Release);
    let _ = HOOK_TARGETS.set(HookTargets {
        crowd_cap,
        crowd,
        traffic,
    });
}

/// Marks whether population hooks were successfully placed for this executable build.
pub fn mark_hooked(on: bool) {
    HOOKED.store(on, Ordering::Release);
}

/// Sets the live ambient pedestrian & scenario crowd density multiplier (`0.0..=1.5`, `None` -> `1.0`).
/// Desired active-pool cap scale is clamped to `<= 1.0` so pool capacity is never exceeded.
pub fn set_crowd(scale: Option<f32>) {
    let s = clamp_scale(scale);
    let cap = s.min(1.0).to_bits();
    let dens = s.to_bits();
    CROWD_CAP_SCALE_BITS.store(cap, Ordering::Release);
    CROWD_SCALE_BITS.store(dens, Ordering::Release);
    if let Some(t) = HOOK_TARGETS.get() {
        t.crowd_cap.store(cap, Ordering::Release);
        t.crowd.store(dens, Ordering::Release);
    }
}

/// Current live pedestrian crowd density multiplier.
pub fn crowd() -> f32 {
    f32::from_bits(CROWD_SCALE_BITS.load(Ordering::Acquire))
}

/// Current live pedestrian desired-cap multiplier (clamped to `<= 1.0`).
pub fn crowd_cap() -> f32 {
    f32::from_bits(CROWD_CAP_SCALE_BITS.load(Ordering::Acquire))
}

/// Sets the live road & parked traffic density multiplier (`0.0..=1.5`, `None` -> `1.0`).
pub fn set_traffic(scale: Option<f32>) {
    let dens = clamp_scale(scale).to_bits();
    TRAFFIC_SCALE_BITS.store(dens, Ordering::Release);
    if let Some(t) = HOOK_TARGETS.get() {
        t.traffic.store(dens, Ordering::Release);
    }
}

/// Current live vehicle traffic density multiplier.
pub fn traffic() -> f32 {
    f32::from_bits(TRAFFIC_SCALE_BITS.load(Ordering::Acquire))
}

/// Status string for F10 menu diagnostics when population hooks are unavailable.
pub fn status() -> String {
    if HOOKED.load(Ordering::Acquire) {
        String::new()
    } else {
        "Population density hooks are unavailable for this build.".to_owned()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn crowd_and_traffic_scales_clamp_safely() {
        set_crowd(None);
        assert_eq!(crowd(), 1.0);
        assert_eq!(crowd_cap(), 1.0);

        set_crowd(Some(-0.5));
        assert_eq!(crowd(), 0.0);
        assert_eq!(crowd_cap(), 0.0);

        set_crowd(Some(0.4));
        assert!((crowd() - 0.4).abs() < 1e-6);
        assert!((crowd_cap() - 0.4).abs() < 1e-6);

        // Elevated crowd density scales spawners up to 1.5x while capping desired active cap at 1.0x.
        set_crowd(Some(2.5));
        assert_eq!(crowd(), 1.5);
        assert_eq!(crowd_cap(), 1.0);

        set_crowd(Some(f32::NAN));
        assert_eq!(crowd(), 1.0);
        assert_eq!(crowd_cap(), 1.0);

        set_traffic(None);
        assert_eq!(traffic(), 1.0);
        set_traffic(Some(-1.0));
        assert_eq!(traffic(), 0.0);
        set_traffic(Some(1.25));
        assert_eq!(traffic(), 1.25);
        set_traffic(Some(3.0));
        assert_eq!(traffic(), 1.5);
        set_traffic(Some(f32::INFINITY));
        assert_eq!(traffic(), 1.0);

        set_crowd(None);
        set_traffic(None);
    }
}
