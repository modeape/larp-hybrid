//! The title's programs that are known not to translate, said once.
//!
//! The title ships 29 compute programs whose container has no DXIL part
//! (#81). Each fails to translate on every run that translates it, and its
//! pipelines' draws are dropped, as they have been since v1.1.x with no
//! fault seen from it. One warning for each read as 29 errors to players,
//! who filed them as crashes. They are counted here, and a single line at
//! info says how many there were once they stop coming. Any other program
//! that does not translate, and any of these that fails for another reason,
//! keeps its own warning with its hash.

use std::sync::atomic::{AtomicBool, AtomicU32, Ordering::Relaxed};

/// The 16-digit hashes of the title's compute programs without a DXIL part,
/// sorted.
const NO_DXIL_PART: [&str; 29] = [
    "17af85f170e66f30", "1b0961d15e7af683", "1de0e90736bc3069", "32aa8384586e0f12", "3d147e8190574516",
    "430ff9c768c4e480", "477b52e73ddeb6f2", "47d8c225abfcb246", "4999e8e0fa0d7f82", "4ab82e66bf9f5019",
    "528278df1274cb33", "540c166e0daa503b", "55c46e739fa0796a", "6a51068f7bb4f482", "6a6c7b7fde59134f",
    "70f82b31569a52c4", "80a0178d3a9d8d12", "85dea520c893a3d9", "8b437ab61d8008fe", "8cbd7f5b9ce7530c",
    "8e614708143ef917", "8fb5e4aa9c542c3f", "ba578b59c8c28a57", "c99e30956be0deaf", "df8eeb24720566e1",
    "f46117391dd81461", "f5ab5dcf95536794", "f7fc6c984427fef3", "fdce2a0a9fb1521a",
];

/// Whether this failure is one of the known ones: the program is in the
/// list, and it failed the way the list is about.
pub(super) fn harmless(stage: &str, hash: &str, error: &str) -> bool {
    stage == "compute" && error.contains("no DXIL part") && NO_DXIL_PART.binary_search(&hash).is_ok()
}

/// The known failures met, and those a summary line has said.
static MET: AtomicU32 = AtomicU32::new(0);
static SAID: AtomicU32 = AtomicU32::new(0);
/// Whether a thread is waiting to say the summary.
static WAITING: AtomicBool = AtomicBool::new(false);
/// How long no further one must come before the line is said: they come
/// together, within milliseconds, when the title makes its pipelines.
const QUIET: std::time::Duration = std::time::Duration::from_secs(2);

/// The summary's line for `count` known failures since the last line.
fn summary(count: u32) -> String {
    format!(
        "shader: {count} of the title's {} compute programs without a DXIL part did not translate, their pipelines' draws \
         are dropped (known, harmless, see #81)",
        NO_DXIL_PART.len()
    )
}

/// Counts a known failure; the summary follows once none has come for
/// [`QUIET`].
pub(super) fn met() {
    MET.fetch_add(1, Relaxed);
    say_when_quiet();
}

fn say_when_quiet() {
    if WAITING.swap(true, Relaxed) {
        return;
    }
    let spawned = std::thread::Builder::new().name("larp-known-shaders".to_owned()).spawn(|| {
        loop {
            let seen = MET.load(Relaxed);
            std::thread::sleep(QUIET);
            if MET.load(Relaxed) == seen {
                break;
            }
        }
        say();
        WAITING.store(false, Relaxed);
        // One that came between the line and the flag has nobody waiting for it.
        if MET.load(Relaxed) != SAID.load(Relaxed) {
            say_when_quiet();
        }
    });
    if spawned.is_err() {
        // No thread to wait: said now, for what there is.
        say();
        WAITING.store(false, Relaxed);
    }
}

fn say() {
    let met = MET.load(Relaxed);
    let count = met.wrapping_sub(SAID.swap(met, Relaxed));
    if count > 0 {
        tracing::info!("{}", summary(count));
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const ERROR: &str = "converter shader.dxil v2: malformed shader: no DXIL part";

    #[test]
    fn the_list_is_sorted_and_of_whole_hashes() {
        assert!(NO_DXIL_PART.windows(2).all(|pair| pair[0] < pair[1]));
        for hash in NO_DXIL_PART {
            assert!(hash.len() == 16 && hash.bytes().all(|b| b.is_ascii_digit() || (b'a'..=b'f').contains(&b)), "{hash}");
        }
    }

    #[test]
    fn only_a_listed_compute_program_without_a_dxil_part_is_known() {
        for hash in NO_DXIL_PART {
            assert!(harmless("compute", hash, ERROR), "{hash}");
        }
        // A program that is not in the list keeps its warning, whatever its error.
        assert!(!harmless("compute", "0123456789abcdef", ERROR));
        // So does a listed one in another stage, or failing another way.
        assert!(!harmless("pixel", NO_DXIL_PART[0], ERROR));
        assert!(!harmless("compute", NO_DXIL_PART[0], "converter shader.dxil v2: unsupported instruction"));
        // The quad-mask variant's name is not a program's hash.
        assert!(!harmless("compute", "6a6c7b7fde59134f-quad-mask", ERROR));
    }

    #[test]
    fn the_summary_says_the_count_and_the_issue() {
        assert_eq!(
            summary(29),
            "shader: 29 of the title's 29 compute programs without a DXIL part did not translate, their pipelines' draws \
             are dropped (known, harmless, see #81)"
        );
    }
}
