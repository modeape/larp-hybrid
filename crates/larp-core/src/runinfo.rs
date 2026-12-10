//! Facts about this run that more than one crate learns and the log's
//! summaries repeat: the start's header lines and the summary a crashed run
//! ends with (`apps/larp` `header.rs`, `crashend.rs`). Each crate sets what
//! it finds out (the host device its card, the settings the shader heap);
//! nothing here decides anything.

use std::sync::Mutex;

static FACTS: Mutex<Vec<(&'static str, String)>> = Mutex::new(Vec::new());

/// Sets `key`'s fact, replacing an earlier one.
pub fn set(key: &'static str, value: impl Into<String>) {
    let value = value.into();
    let mut facts = FACTS.lock().unwrap_or_else(|e| e.into_inner());
    match facts.iter_mut().find(|(k, _)| *k == key) {
        Some(fact) => fact.1 = value,
        None => facts.push((key, value)),
    }
}

/// `key`'s fact, if one was set. Never waits: a crash report asks from a
/// thread that may have faulted while another held the facts, and then
/// gets nothing.
pub fn get(key: &str) -> Option<String> {
    let facts = match FACTS.try_lock() {
        Ok(facts) => facts,
        Err(std::sync::TryLockError::Poisoned(e)) => e.into_inner(),
        Err(std::sync::TryLockError::WouldBlock) => return None,
    };
    facts.iter().find(|(k, _)| *k == key).map(|(_, v)| v.clone())
}

#[cfg(test)]
mod tests {
    use std::sync::mpsc;
    use std::time::Duration;

    #[test]
    fn a_fact_is_kept_and_replaced() {
        assert_eq!(super::get("runinfo-test"), None);
        super::set("runinfo-test", "a");
        super::set("runinfo-test", String::from("b"));
        assert_eq!(super::get("runinfo-test").as_deref(), Some("b"));
    }

    #[test]
    fn crash_report_read_does_not_wait_for_a_fact_writer() {
        let facts = super::FACTS.lock().unwrap_or_else(|e| e.into_inner());
        let (done, result) = mpsc::channel();
        let reader = std::thread::spawn(move || {
            done.send(super::get("runinfo-contention-test")).unwrap();
        });

        let result = result.recv_timeout(Duration::from_secs(1));
        drop(facts);
        reader.join().unwrap();

        assert_eq!(
            result.expect("crash-report read should not wait for the facts lock"),
            None
        );
    }
}
