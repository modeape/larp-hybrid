//! `larp tdr`: Windows' GPU timeout (`TdrDelay`, `TdrDdiDelay`) for slow frames.
//!
//! Windows resets a GPU that does not answer within `TdrDelay` seconds
//! (2 by default). A heavy world frame or a long first-time pipeline build can
//! pass that, and the run ends in `0x887A0005`. `larp-gpu` (`tdr.rs`) names
//! the values in the log, and after a removal with a short `TdrDelay` it
//! names this command; this sets them, so players do not have to edit the
//! registry by hand. Nothing here runs unless the user types the command.
//!
//! - `larp tdr` says the values (no rights needed).
//! - `larp tdr --delay N` raises `TdrDelay` to N and `TdrDdiDelay` to at
//!   least N (never below Windows' 5 s). It only raises: a value already at
//!   or above its target is kept. `TdrLevel` is left alone, so a hung GPU is
//!   still reset, only later. Needs Administrator.
//! - `larp tdr --reset` deletes both values, back to Windows' defaults.
//!
//! Windows reads them at boot: a change takes effect after a restart.

use larp_gpu::tdr::{self, DEFAULT_DDI_DELAY};

/// The values `--delay` accepts, seconds. Below 5 would leave driver calls
/// less room than Windows' own `TdrDdiDelay` default.
pub const DELAYS: std::ops::RangeInclusive<u32> = DEFAULT_DDI_DELAY..=60;

pub fn check_delay(delay: u32) -> anyhow::Result<u32> {
    if DELAYS.contains(&delay) {
        Ok(delay)
    } else {
        anyhow::bail!(
            "--delay {delay}: use {} to {} seconds",
            DELAYS.start(),
            DELAYS.end()
        )
    }
}

/// What `--delay` writes, given the values the registry has now: the new
/// `TdrDelay` and `TdrDdiDelay`, `None` where the current value is kept
/// because it is already at or above the target. Never lowers a value.
pub fn raises(delay: u32, now_delay: Option<u32>, now_ddi: Option<u32>) -> [Option<u32>; 2] {
    // Unset values are Windows' defaults: 2 s and 5 s.
    let delay_target = delay;
    let ddi_target = delay.max(DEFAULT_DDI_DELAY);
    [
        (now_delay.unwrap_or(2) < delay_target).then_some(delay_target),
        (now_ddi.unwrap_or(DEFAULT_DDI_DELAY) < ddi_target).then_some(ddi_target),
    ]
}

fn shown(value: Option<u32>, default: &str) -> String {
    value.map_or_else(|| format!("not set (Windows' default, {default})"), |v| v.to_string())
}

fn refused(name: &str, status: u32) -> anyhow::Error {
    if status == 5 {
        anyhow::anyhow!("{name}: changing Windows' GPU timeout needs Administrator (run this from an Administrator terminal)")
    } else {
        anyhow::anyhow!("{name}: the registry refused the change (error {status})")
    }
}

/// `error`, saying which values were already `what` before it, so a failure
/// on the second value does not hide that the first one changed.
fn partly(error: anyhow::Error, done: &[&str], what: &str) -> anyhow::Error {
    if done.is_empty() {
        error
    } else {
        error.context(format!(
            "{} was already {what}; check with `larp tdr`, undo with `larp tdr --reset`",
            done.join(" and ")
        ))
    }
}

/// The `larp tdr` command.
pub fn command(delay: Option<u32>, reset: bool) -> anyhow::Result<()> {
    let [level, now_delay, now_ddi] = tdr::read_values();
    if reset {
        let mut done: Vec<&str> = Vec::new();
        for name in ["TdrDelay", "TdrDdiDelay"] {
            tdr::delete_value(name).map_err(|s| partly(refused(name, s), &done, "removed"))?;
            done.push(name);
        }
        println!("TdrDelay and TdrDdiDelay removed (Windows' defaults: 2 s and 5 s).");
        println!("Restart Windows for it to take effect.");
        return Ok(());
    }
    let Some(delay) = delay else {
        println!("TdrLevel     {}", shown(level, "3, recover"));
        println!("TdrDelay     {}", shown(now_delay, "2 s"));
        println!("TdrDdiDelay  {}", shown(now_ddi, "5 s"));
        println!("Raise them with `larp tdr --delay 10` (Administrator); undo with `larp tdr --reset`.");
        return Ok(());
    };
    let delay = check_delay(delay)?;
    let [new_delay, new_ddi] = raises(delay, now_delay, now_ddi);
    if new_delay.is_none() && new_ddi.is_none() {
        println!(
            "Nothing to change: TdrDelay {} and TdrDdiDelay {} already give at least {delay} s.",
            shown(now_delay, "2 s"),
            shown(now_ddi, "5 s")
        );
        return Ok(());
    }
    let mut done: Vec<&str> = Vec::new();
    for (name, value) in [("TdrDelay", new_delay), ("TdrDdiDelay", new_ddi)] {
        if let Some(value) = value {
            tdr::set_value(name, value).map_err(|s| partly(refused(name, s), &done, "set"))?;
            done.push(name);
        }
    }
    let [_, after_delay, after_ddi] = tdr::read_values();
    println!(
        "TdrDelay {} -> {}, TdrDdiDelay {} -> {} (seconds; a value already high enough was kept).",
        shown(now_delay, "2 s"),
        shown(after_delay, "2 s"),
        shown(now_ddi, "5 s"),
        shown(after_ddi, "5 s")
    );
    println!("Restart Windows for it to take effect. Undo with `larp tdr --reset`.");
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn delays_below_windows_ddi_default_or_above_60_are_refused() {
        assert_eq!(check_delay(5).unwrap(), 5);
        assert_eq!(check_delay(10).unwrap(), 10);
        assert_eq!(check_delay(60).unwrap(), 60);
        for bad in [0, 2, 3, 4, 61] {
            assert!(check_delay(bad).is_err(), "--delay {bad}");
        }
    }

    #[test]
    fn unset_values_are_raised_from_windows_defaults() {
        assert_eq!(raises(10, None, None), [Some(10), Some(10)]);
    }

    #[test]
    fn a_higher_value_is_never_lowered() {
        // #4990 review: TdrDdiDelay=60 with TdrDelay unset keeps its 60.
        assert_eq!(raises(10, None, Some(60)), [Some(10), None]);
        assert_eq!(raises(10, Some(30), None), [None, Some(10)]);
        assert_eq!(raises(10, Some(10), Some(10)), [None, None]);
    }

    #[test]
    fn tdr_ddi_delay_never_goes_below_windows_default() {
        // --delay 5 raises TdrDelay but leaves an unset TdrDdiDelay at 5 s.
        assert_eq!(raises(5, None, None), [Some(5), None]);
        assert_eq!(raises(5, None, Some(3)), [Some(5), Some(5)]);
    }

    #[test]
    fn a_failure_after_a_change_names_what_already_changed() {
        let first = partly(anyhow::anyhow!("TdrDelay: refused"), &[], "set");
        assert_eq!(format!("{first:#}"), "TdrDelay: refused");
        let second = partly(anyhow::anyhow!("TdrDdiDelay: refused"), &["TdrDelay"], "set");
        let said = format!("{second:#}");
        assert!(said.contains("TdrDelay was already set"), "{said}");
        assert!(said.contains("TdrDdiDelay: refused"), "{said}");
    }
}
