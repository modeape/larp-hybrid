# Coding and preparing a PR: details for AGENTS.md

## Keeping a PR current

- Bring a PR up to date by merging `main` into its branch, never by
  force-pushing a rebase: reviewers' context and line comments survive, and
  the squash merge flattens the history anyway.
- Run checks against the commit the PR is based on, not `main` by name, which
  moves while you work.
- A PR that needs another unmerged PR says "builds on #N" in its description;
  it merges after that one, and until then its diff shows the base's commits.
- A push that dismisses a review: re-request that reviewer.

## Shared helpers, not copies

Two pieces of code that read the same thing their own way drift apart: one
gets a fix or a new case and the other doesn't. When a change needs logic
that already exists, call it; when it repeats logic, write the helper and
move the copies onto it in the same PR, or in one right after.

The on/off switches are the worked example. Each reader used to test the
variable its own way, so `LARP_D3D12_DEBUG=0` turned the debug layer *on*
(`=0` is still "set"), and cmd's `set LARP_X=0 && ...` stores `"0 "`, which
broke an exact comparison.

Rejected:

```rust
// Presence is the switch: =0 turns it on, and every reader decides alone.
let dred = std::env::var_os("LARP_D3D12_DRED").is_some();
let named = std::env::var("LARP_NAME_OBJECTS").as_deref() == Ok("1");
```

Accepted:

```rust
// One reading for every switch (crates/larp-core/src/switch.rs):
// 1/on/true/yes on; 0/off/false/no/empty off; case and spaces ignored;
// anything else on, with a warning.
let dred = larp_core::switch::on("LARP_D3D12_DRED");
let named = larp_core::switch::on("LARP_NAME_OBJECTS");
```

A switch of another shape (default-on, opt-in only on an exact word, a
number) gets a new function in `switch.rs` beside `on`, not a local parser.

## Before / after evidence for shader and pipeline changes

- Build base and head, and run both on the same machine.
- Alternate the runs (base, head, base, head, ...) at least three times each
  to cancel machine drift; compare medians, and report the spread.
- `larp translate` needs the title's own shader files, given as an explicit
  path. Contributors without the game can't produce these numbers; say so.
- Report which programs' emitted DXIL changed (count and the largest byte
  deltas), and translation failures gained or lost. For a shader PR that's
  the PR's real reach, and it checks the cache-impact claim.
- For NVIDIA (wave32) and AMD (wave64) impact, run both host profiles.
