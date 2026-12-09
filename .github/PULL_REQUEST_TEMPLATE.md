## Summary
<!-- Briefly explain what this PR fixes or improves and link any related issue(s), e.g. Fixes #123 -->

## Should This Land? (Required — see `AGENTS.md` §3)
- **Linked issue & reproduction:** *(Fixes #... / Addresses #... — how did you reproduce the bug or profile the bottleneck on current `main`? Blind "fix X" / "optimize CPU" PRs without a repro or profiler trace will be parked/declined)*
- **Why this is the simplest fix (no bloat):** *(Why is this needed, and why isn't it overengineered or solvable with a smaller targeted change?)*
- **Project Goal (`goal:*`):** *(shader-compile-speed / pipeline-caching / stability-crashes / frame-pacing-perf / visual-accuracy / amd-linux-parity / input-audio-ux / security-ci)*
- **Net cost:** *(approx. lines changed, any new hot-path work, or `unsafe`)*
- **New `LARP_*` env vars / settings:** *(None — OR name each new flag and state the plan to make it default or remove it)*
- **Overlapping open PRs:** *(None — OR list related/competing PR numbers and how this fits/supersedes them)*

## Root Cause / Motivation
<!-- For bug fixes: what exact code path, D3D12/Vulkan spec rule, or driver behavior caused the bug? -->

## Shader / Pipeline Cache Impact
<!-- Check ONE. Shader PRs no longer wait for a cache window: this goes into the release notes (see docs/releases.md). -->
- [ ] **NONE**: changes nothing in the shader cache key (tests, comments, docs and version bumps are not part of it)
- [ ] **PARTIAL**: changes a scoped translator module, a rule by hash or a replacement shader. Programs that re-translate: *(e.g. 12 of 1,110)*
- [ ] **FULL re-translate**: changes a core translator file (`larp_shader::sources()`), `crates/larp-gpu/src/shader_cache.rs` or a translator switch default
- **Pipelines that rebuild:** *(0 if the DXIL is byte-identical and blob names are unchanged; otherwise roughly how many, and why: DXIL change, root signature, static samplers, blob-name generation)*

## Before / After Evidence (Required for `perf`, `shader`, or `gpu` PRs)
<!-- Unmeasured perf claims or speculative shader/RT rewrites will be held until evidence is attached -->
- **Measured impact:** *(e.g., `larp translate --jobs 8` wall time before vs after, DXIL byte delta, FPS / frame-time p99, or VRAM/RAM delta)*
- **Shader / GPU spec check:** *(for `larp-shader/` or `larp-gpu/`: confirm wave32 NVIDIA + wave64 AMD impact, D3D12 Debug Layer / Vulkan validation / DRED status)*

## Target Track & Risk Scope
- [ ] Safe for **Windows NVIDIA [Stable]** (`main`)
- [ ] AMD-specific (vendor-gated or targets `amd-test`)
- [ ] Linux / Proton-specific (gated behind `on_wine()` or `linux/` scripts)

## Testing & Verification
<!-- Be honest about what you actually ran — do not check boxes you deferred to CI -->
- [ ] New regression / unit test added covering the fixed edge case or invariant
- [ ] `cargo test --workspace` passes (`0` failed)
- [ ] `cargo check --workspace --features diagnostics` passes
- [ ] `cargo build --release -p larp` succeeds
- [ ] Tested in-game on hardware: *(list GPU, driver, OS, profile — or explicitly state "unit-tested only")*

## PR Quality & Hygiene Checklist
- [ ] Focused on **one** clear fix or feature (no unrelated refactors, mega-PR bundles, or unreviewed AI dumps)
- [ ] Every changed line reviewed by the author; no duplicate dependencies or broken `locales/*.json`
- [ ] No binary files (`.exe`, `.dll`, `.pdb`), copyrighted game assets, dumps, or third-party repack links
- [ ] Any `linux/*.sh` / `linux/*.env` edits use pure **LF** line endings
- [ ] Preserves native Windows PSO blob scoping in `crates/larp-gpu/src/pipeline/blobs.rs` (PR #376)
