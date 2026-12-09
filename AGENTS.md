# AGENTS.md — Contributor & AI Agent Rules for `larpcity/larp`

Keep work focused, verified, and lightweight. All AI agents (Claude Code, Codex, Cursor, Copilot, custom harnesses) and contributors must follow these rules before creating issues, opening PRs, or posting reviews.

## 1. Hard Invariants (Never Violate)
- **PR #376 PSO blob scoping (`crates/larp-gpu/src/pipeline/blobs.rs`):** Never weaken native Windows per-adapter / per-driver / per-PIX scoping. `legacy_windows_blobs_are_ignored_and_incomplete_identity_reuses_only_memory` must pass.
- **Platform gating (`CONTRIBUTING.md` Rule 2):** AMD-only and Linux/Wine-only workarounds must be gated behind `is_amd()` / `on_wine()` or target `amd-test` / `linux-test` — never break Windows NVIDIA `main`.
- **No binaries or copyrighted assets:** Never commit `.exe`, `.dll`, `.pdb`, `.zip`, game dumps, proprietary SDKs, or trademarked game titles.
- **Pure LF on `linux/*`:** Every `linux/*.sh` and `linux/*.env` file must be pure LF (`0` CR bytes) and pass `bash -n`.
- **Valid `locales/*.json`:** Every locale file must parse as valid UTF-8 JSON (checked in Hygiene CI).
- **Shader cache & milestones:**
  - `Cache: NONE` (does not touch `crates/larp-shader/`, `shaders/`, `crates/larp-gpu/src/shader_cache.rs`, or blob keys) -> target the active `Cache: NONE` milestone.
  - `Cache: PARTIAL` / `Cache: FULL` (touches `crates/larp-shader/`, `shaders/`, or `crates/larp-gpu/src/shader_cache.rs`) -> batch into the active `Cache: FULL` milestone. Any new `crates/larp-shader/src/` module outside `emit/by_hash/*.rs` and `emit/sites/table.rs` must be registered in `larp_shader::sources()` (`crates/larp-shader/src/lib.rs`) so stale translations are never silently reused.

## 2. Issues & Bug Reports (NEVER Create Duplicates)
- **Start at the grouped backlog (issue 2714):** Check issue 2714 (*Backlog: open issues grouped into fixes*) before claiming work or filing a new issue. When closing or merging duplicates, name it in code format (`` `#2714` ``), never as a link (see [docs/backlog-maintenance.md](docs/backlog-maintenance.md)).
- **Updating the backlogs:** Don't edit the `#2714` or `#2704` descriptions. Claims, list fixes and *Backlog update* comments, and who may post each, are in [docs/backlog-maintenance.md](docs/backlog-maintenance.md).
- **Mandatory search before filing:** Before running `gh issue create` (or opening a new issue), **always search** open and recently closed issues (`gh issue list -R larpcity/larp --state all --search "<keywords>"`).
- **Append to existing issues instead of opening a new one:** If a matching open issue already exists (same crash code, same GPU/driver symptom, or same feature), **post your hardware, build commit, and logs as a comment (`gh issue comment`) on that existing issue** — do NOT open a duplicate.
- **Required fields for bug reports:** Exact **LARP version/commit**, **cache state (`fresh cache` vs `existing cache` from which prior version)**, GPU + driver, OS/Proton, profile (`series-s` / `series-x`), env vars/mods, and `bin\larp.exe zip-logs` (plus `LARP_D3D12_DRED=1` for `0x887A0005` / `0x887A0006` GPU hangs).
- **Stay strictly on-topic:** No speculative threads, off-topic chat, or logless one-liners.

## 3. Opening Pull Requests ("Should This Land?" Gate)
- **Check the PR catalog first:** Find your area and its overlap groups in the PR catalog, **[#4765](https://github.com/larpcity/larp/issues/4765)** (*Backlog: open PRs grouped by area*) and part 2, **[#4766](https://github.com/larpcity/larp/issues/4766)**. If a similar PR exists, review or build on it, or explain in your PR description why yours is needed.
- **Check `#2704` and existing PRs first:** Check **[#2704](https://github.com/larpcity/larp/issues/2704)** (*Backlog: review the rebased PRs, then rebase the stale ones*) and search open PRs (`gh pr list -R larpcity/larp --search "<keywords>"`) before opening a competing PR; list any overlapping PRs in the description and explain why yours is needed or how it stacks.
- **Map to one Project Goal (`goal:*` label):** Every PR should clearly serve one of the 8 active goals:
  1. `goal:shader-compile-speed` — Faster cold shader translation & pipeline compilation (bit-exact DXIL, zero visual regression)
  2. `goal:pipeline-caching` — Reliable pipeline/blob caching & fewer rebuilds (preserving PR #376)
  3. `goal:stability-crashes` — Fixing crashes, hangs, watchdogs, DXGI device removals, and VRAM/RAM leaks
  4. `goal:frame-pacing-perf` — Measurable CPU/GPU frame-time p99 & hitch reductions (backed by before/after A/B numbers)
  5. `goal:visual-accuracy` — Fixing confirmed shadow/lighting/reflection/upscaler bugs (with before/after screenshots)
  6. `goal:amd-linux-parity` — Bringing Windows AMD Radeon and Linux/Proton/SteamOS to parity cleanly behind runtime gates
  7. `goal:input-audio-ux` — Fixing controller/KBM input bugs, audio stutter/crackle, and clean F10/launcher UX
  8. `goal:security-ci` — Supply-chain hardening, CI speed/reliability, and anti-malware defenses
- **Explicit Non-Goals (will be declined or parked):**
  - **Env-var sprawl:** No new `LARP_*` environment variables or `options.ini` switches unless the PR states a concrete plan to either promote it to default or remove it.
  - **Game mods / DMCA risk:** This repo is strictly a compatibility layer. Requests or PRs involving game content mods, copyrighted assets, trademarked icons/logos, or third-party repacks are off the table.
  - **Unmeasured micro-optimizations:** Perf PRs that add locks, `unsafe`, or code complexity without real before/after benchmarks or frame-time p99 numbers will be parked/declined.
  - **Blind prompt-driven PRs (no issue or reproduction):** Do not open PRs from vague prompts (e.g., "fix audio cracks", "optimize CPU") without a linked GitHub issue and concrete reproduction steps, log evidence, or a profiler hotspot on current `main`.
  - **Mega-PR bundles & speculative refactors:** One focused change per PR so `git bisect` stays clean.
- **State net cost:** In the PR body, state approximate lines added/removed, any new `LARP_*` flags, and any new hot-path work.
- **Before / After evidence required for `perf`, `shader`, and `gpu` PRs:** Include measured numbers (`larp translate --jobs 8 <path>` wall time — pass the same input path for both measurements, or use the same `LARP_GAME_DIR` when omitting the path — DXIL byte delta, FPS / frame-time p99, or VRAM/RAM delta). For `larp-shader/`, confirm both **wave32 (NVIDIA)** and **wave64 (AMD)** impact. For `larp-gpu/` / RT, check D3D12/Vulkan spec validity (Debug Layer / validation / DRED).
- **Regression test required (code/bugfix PRs):** Add a unit test covering the fixed edge case or invariant (not required for pure `docs/`, `locales/*.json`, or `linux/*.sh` PRs).
- **Honest verification:** Only check build/test/hardware boxes you actually ran.
- **Rust formatting:** Do not run `cargo fmt --all` blindly as a routine check in this workspace. A blanket formatting pass can rewrite many unrelated files. Use the repository toolchain, inspect `git diff --stat` and `git status --short` immediately after formatting, and restore unrelated churn. Keep workspace-wide formatting out of focused functional PRs unless it is explicitly requested.

## 4. Reviewing Pull Requests (Humans & Review Agents)
- **Step 1 — "Should This Land?" Gate (BEFORE line-by-line code review):**
  Ask first: *(1) Do we actually need this — is there a linked issue plus a real reproduction or profiled hotspot on `main`? (2) Does it add bloat, unnecessary complexity, or env-var sprawl? (3) Is it overengineered (could a smaller targeted fix do the job)? (4) Are there overlapping open PRs?*
  Every reviewer (human or AI) has 4 explicit verdicts:
  - **`APPROVE`** — Passes both "Should This Land?" and correctness/safety checks (with hardware A/B evidence when required).
  - **`REQUEST-CHANGES`** — Wanted change, needs concrete fixes or missing A/B hardware benchmarks.
  - **`PARK`** (add `parked` label) — Potentially useful, but missing proof, superseded by an active stack, or stale/unresponsive author; close with a clear summary so it can be reopened cleanly later.
  - **`DECLINE`** (add `declined` label) — Fails the "Should This Land?" gate (non-goal, blind/unreproduced fix, bloat/overengineering, env-var sprawl, unmeasured complexity, or duplicate of a better PR); close rather than nitpicking forever.
- **Review related PRs together, merge separately:** When multiple open PRs touch the same issue, area, or non-hub files, review the group together, pick the merge order, and park/close duplicates — do **not** squash unrelated PRs into one mega-PR (keep `git bisect` intact).
- **Always read all existing reviews and comments first** so you never repeat already-raised points or miss fixes pushed in later commits.
- **Verify against the exact PR head SHA** and real source lines — never guess line numbers or spec rules.
- **Be concrete and concise:** Cite `file:line`, explain the exact bug/spec rule, and use `COMMENT` (not `APPROVE`) if runtime/hardware checks are still needed.
- **Fork CI safety:** Never click "Approve and run" on a first-time fork PR modifying `.github/workflows/`, `**/.cargo/`, `**/build.rs`, `**/Cargo.toml`, or launcher/shell scripts without inspecting every changed line first.

## 5. Release Candidates & Revert-First Policy
- **Soak before tagging stable:** Test release candidates on Windows NVIDIA, Windows AMD, and Linux/Proton (pre-release channels) before cutting a stable tag.
- **Revert first on regressions:** When a merged PR causes a confirmed visual, crash, or performance regression, **revert it first** cleanly instead of stacking speculative band-aid fixes on top of a broken commit.
