# Shaders and console replacements: details for AGENTS.md

## Replacing console behaviour

Code that reproduces what the console does (a shader replacement, an HLE
function, a format decoder) keeps the original's data types, view formats and
arithmetic. Where it deliberately differs, a comment and the PR say how and
why. Compare it with the original, not with itself.

Accepted: a buffer view of format `R32_UINT` read as `uint`; a 32-bit counter
that wraps (`wrapping_add`) as the console's does.

Rejected: that view read as `float4`; a clamp or `saturating_add` the
original doesn't have, added without saying so.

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

## What the shader cache is keyed on

A kept translation is valid only for the code and switches that made it.

- Every source file of the translator listed in `larp_shader::sources()` is
  hashed into the translation cache key, so a new module is registered there
  (AGENTS.md section 1 names the exceptions). A file in `larp_shader::scoped_sources()` is hashed
  whole into the programs that use it, so even an edit to its tests changes
  those translations.
- A switch that changes translated shaders is listed in
  `larp_shader::SWITCHES`. A value parsed outside the translator (in
  `larp_core`, say) is hashed by its answer, not its raw text: its words can
  change meaning with no source change.

Accepted: a new `emit/` module added to `sources()`, and a new translator
switch added to `SWITCHES`, in the PR that adds them.

Rejected: a translator switch read by the emitter but absent from `SWITCHES`:
players flip it and keep the translations made without it.
