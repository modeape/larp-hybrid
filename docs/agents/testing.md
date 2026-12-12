# Testing: details for AGENTS.md

## Tests never flake

- Assert on the typed values a log line or report is built from, not on text
  captured from a shared logger: another test, or the first use of a
  process-wide resource, can log into the capture window.
- No timing-dependent assertions (sleeps, "finished within N ms").
- Tests that read process-wide counters or state either take one shared lock,
  or run alone in their own process (re-run the test binary for that test).
- Prefer existence checks when order doesn't matter, and pre-filter to the
  relevant items when order matters but the full list doesn't.
- A concurrency test asserts only what the code guarantees under contention
  (safety), and checks progress after the other thread stops, with a bounded
  wait so a broken path fails instead of hanging.

## Show the test failing

- Every bug fix ships a regression test observed failing on the code before
  the fix (a RED run); the PR shows that failure. Check it yourself, by
  reverting or mutating the fix, rather than from a report: a test that
  passes on the old code proves nothing.
- Run a hand mutation where its build can't be reused later (its own
  worktree and `target` directory), and confirm the restored code was rebuilt
  before trusting a later green run.
- If you mutation-tested the new tests with a tool, say which; if not, say
  so.

## Never gate on an exit code alone

A test binary that stops mid-run can still exit 0, for example under Wine
when a shared prefix's `wineserver` is killed by another run. Check that every
test binary printed its libtest `test result:` line. Running tests under Wine:
give each run its own prefix.

Read the checker's own exit code, not a pipe's: a pipeline reports its last
command, and `head` hides the producer's failure. Write the log whole, then
search it.

Accepted: `cargo test > test.log 2>&1; echo $?`, then `grep "test result"
test.log`; in a pipe, `set -o pipefail` first.

Rejected: `cargo test | grep ok` and reading the exit code of `grep`.

## Where a test goes

A test goes in the test module or test file for the code it covers, named for
that subject, so a reader of either finds the other.

Accepted: a Rust test in the `#[cfg(test)]` module of the file it covers; a
test of Proton selection in `linux/tests/proton-selection.sh`; a test of a new
subject in a new file named for it.

Rejected: a test of one subject appended to another subject's test file.

## Tests prove a contract

Expected values come from a source independent of the code under test: the
spec, the file or view format, the console's original, a value worked out by
hand. A test that records what the code does today locks in its bugs.

Accepted: `assert_eq!(decode(&[0x01, 0x00]), 1); // little-endian, per the format`

Rejected: an expected value copied from the code's current output.

## Test libraries

Rust test libraries may be added as dev-dependencies where they fit: property
tests (proptest), mocked boundaries, benchmarks (criterion or divan). Slow and
hardware suites stay out of the default `cargo test` run (`#[ignore]`, a bench
target or a feature).

## Tests that need hardware skip, never abort

A test that needs a GPU skips with a log line when there is no device, or a
software adapter, or a device larp's startup checks refuse; it doesn't fail.
Code it drives must not panic through an `extern "system"` frame (a hook or a
fence callback): that aborts the whole test binary, with no `test result:`
line and every later test lost.

Accepted: `let Some(host) = host_if_initialized() else { return };` with a
message saying why.

Rejected: an `.expect("a GPU")` inside a callback the test installs, run on a
machine with none: the abort takes every later test with it.

## Negative tests, consumers and test seams

- Every negative test has a positive control: the values differ per source,
  with decoys the code must ignore, so the test can't pass by finding nothing.
- Test what a consumer sees, not only the producer: run each case a producer
  can emit through the consumer.
- Don't change production behaviour to ease a test. Extract a pure function,
  or split a thin shell that reads the environment or the OS from a pure core
  and test the core: `larp_core::switch::on` reads the variable and
  `value_on` decides.
- Assert helpers print a hint on failure (not a partial pattern bind), and
  an error test asserts a fragment of the message, not its whole rendered
  text.

Accepted: a test that a parser reads key `a` and ignores decoy key `b`, with
different values for each.

Rejected: a test that only asserts "no entries found" on an input with none.
