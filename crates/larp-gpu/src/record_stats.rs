//! Relate write-watch calls and copy input to the existing copy queue report.
//! Only active with LARP_CARD_TIMES. Counters sample concurrent work, so a
//! batch can start in one window and reach the queue in the next.
use std::sync::atomic::{AtomicU64, Ordering::Relaxed};

#[derive(Default)]
struct Counts {
    watches: AtomicU64,
    requested: AtomicU64,
}

static COUNTS: Counts = Counts {
    watches: AtomicU64::new(0),
    requested: AtomicU64::new(0),
};

pub(crate) fn watch() {
    if crate::cardzones::times() {
        COUNTS.watches.fetch_add(1, Relaxed);
    }
}

pub(crate) fn requested(count: usize) {
    if crate::cardzones::times() {
        COUNTS.requested.fetch_add(count as u64, Relaxed);
    }
}

impl Counts {
    // Reuse the command and byte totals the copy queue already collects by
    // class. The caller excludes the trailing list and fence counters.
    fn take(&self, classes: &[u64]) -> [u64; 4] {
        let mut commands = 0;
        let mut bytes = 0;
        for pair in classes.chunks_exact(2) {
            commands += pair[0];
            bytes += pair[1];
        }
        [
            self.watches.swap(0, Relaxed),
            self.requested.swap(0, Relaxed),
            commands,
            bytes,
        ]
    }
}

pub(crate) fn report(frames: f64, classes: &[u64]) {
    if !crate::cardzones::times() {
        return;
    }
    let [watch_calls, requested_copies, copy_commands, copied_bytes] = COUNTS.take(classes);
    let memory = crate::cardmem::last_figures();
    tracing::info!(
        frames,
        watch_calls,
        requested_copies,
        copy_commands,
        copied_bytes,
        used_bytes = ?memory.as_ref().map(|m| m.used),
        budget_bytes = ?memory.as_ref().map(|m| m.system),
        "copy queue window totals and latest video memory figures"
    );
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn totals_count_all_classes_and_reset_only_the_window() {
        let counts = Counts::default();
        counts.watches.fetch_add(2, Relaxed);
        counts.requested.fetch_add(12, Relaxed);
        assert_eq!(counts.take(&[2, 80, 0, 0, 3, 120, 1, 44]), [2, 12, 6, 244]);
        assert_eq!(counts.take(&[0, 0]), [0; 4]);
        // A submission may land after the window that counted its input.
        assert_eq!(counts.take(&[1, 64]), [0, 0, 1, 64]);
    }
}
