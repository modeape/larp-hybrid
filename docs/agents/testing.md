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
- Show the test failing against the old code before the fix (a RED run).

## Never gate on an exit code alone

A test binary that stops mid-run can still exit 0, for example under Wine
when a shared prefix's `wineserver` is killed by another run. Check that every
test binary printed its libtest `test result:` line. Running tests under Wine:
give each run its own prefix.
