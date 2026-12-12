# Hot paths: details for AGENTS.md

A hot path runs per draw, per dispatch, per descriptor or per copy, on many
threads, for many players. Read this before changing one. Speed is a
requirement and so is evidence: a perf claim carries before/after numbers
(AGENTS.md section 3); for one function, a benchmark in the repo's style, an
`#[ignore]` test with its run command in the doc comment (see `xma_throughput`
in `crates/larp-formats/src/xma.rs`), or a bench target
(`docs/agents/testing.md`).

## No allocation per call

Reuse buffers owned by the list, thread or frame, and say so where it isn't
obvious.

Accepted: a `Vec` kept in the command list and `clear()`ed on each draw.

Rejected: a `format!` or `Vec::new()` per draw.

## Per-call counters and text sit behind `diagnostics`

Counters and debug text written per call are compiled only with
`cfg(feature = "diagnostics")`, and the text is built inside a closure, so a
release build pays nothing. A `trace!` per call is fine with plain-field
arguments.

Accepted: `list.note_op(|| self.op_text(format!("draw {count}x{instances}"),
false));` as `draw()` in `crates/larp-gpu/src/draw.rs` does.

Rejected: `let text = format!(...)` before the call, built and dropped on
every draw in a release build.

## Cost follows what changed

Cost is O(what changed), not O(what exists): track deltas, batch and coalesce
transfers, and don't rescan each frame what a counter or an event can tell
you. A new data structure or algorithm on a hot path gets a short design note
in the PR: the problem, the invariants, the cost model, the simplest
alternative and why it loses, with numbers.

## Locks, dispatch and indexing

- No lock per call unless measured; prefer ownership by the recording thread.
  Swapping one lock type for another needs a measurement.
- No `dyn` dispatch in inner loops when a generic or an enum will do.
- Iterate slices rather than index them where that lets the compiler drop
  bounds checks; `get_unchecked` only with a measured win and a `SAFETY`
  proof.
- Change the hasher only when a profile shows hashing hot, and compare
  hashers. Change build settings (LTO, codegen units, panic strategy) one at a
  time, each measured.

## A fast path that can fall back counts its fallbacks

Count each fallback and report the count on the periodic report line, so a bug
report shows which path ran. An approximation gets a `LARP_*` switch only with
the plan AGENTS.md "Env-var sprawl" asks for.

Accepted: `fast path: 3 fallbacks since the last line` on the report.

Rejected: a silent fallback; the report can't say which path a run took.
