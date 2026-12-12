# AGENTS.md — Contributor & AI Agent Rules for `larpcity/larp`

Keep work focused, verified, and lightweight. All AI agents (Claude Code, Codex, Cursor, Copilot, custom harnesses) and contributors must follow these rules before creating issues, opening PRs, or posting reviews.

## Read Before You Act
- Before writing or changing code, or preparing a PR, read `docs/agents/coding.md` and follow it.
- Before writing, changing or running a test, read `docs/agents/testing.md` and follow it.
- Before writing error handling, a panic path (`unwrap`, `expect`), arithmetic or an `as` cast that sizes or addresses memory, a log line or a message a player may see, read `docs/agents/errors.md` and follow it.
- Before writing or changing `unsafe`, an `extern "C"` / `extern "system"` function or hook, a `repr(C)` type, or code that drops or frees a resource a GPU submission may still use, read `docs/agents/unsafe.md` and follow it.
- Before touching a per-draw, per-dispatch, per-descriptor or per-copy path, or changing a hasher or a build profile setting, read `docs/agents/hot-paths.md` and follow it.
- Before adding or changing a thread, lock, atomic, or a wait on the GPU or a fence, read `docs/agents/concurrency.md` and follow it.
- Before changing shader translation (`crates/larp-shader/`, `shaders/`), a shader replacement, the shader cache or its keys (`shader_cache.rs`, `larp_shader::SWITCHES`), or code that reproduces console behaviour (an HLE function, a format decoder), or before making a shader or pipeline timing claim, read `docs/agents/shaders.md` and follow it.
- Before a commit, merge, rebase, cherry-pick, force-push, or removing a branch or worktree, discarding uncommitted changes, or when bringing a PR up to date, read `docs/agents/git.md` and follow it.
- Before stating that something works, writing a PR description or report, writing a claim about the code, or acting on a review finding, read `docs/agents/verifying.md` and follow it.
- Before reviewing a PR (as a reviewer, or when asked to check one) or approving a fork CI run, read `docs/agents/reviewing.md` and follow it.
- Before working on NVIDIA Reflex 2 Frame Warp, read `docs/agents/reflex2-framewarp.md` and follow it.

## 1. Hard Invariants (Never Violate)
- **PSO blob scoping (`crates/larp-gpu/src/pipeline/blobs.rs`):** Never weaken native Windows per-adapter / per-driver / per-PIX scoping. `legacy_windows_blobs_are_ignored_and_incomplete_identity_reuses_only_memory` must pass.
- **Platform gating (`CONTRIBUTING.md` Rule 2):** never break Windows NVIDIA `main`. A change that is correct and no slower everywhere ships everywhere. A workaround is gated on the property that causes the problem (a driver behaviour, a device feature or limit, a vkd3d-proton behaviour), read where larp can read it; `on_wine()` and `is_amd()` only when Wine or the vendor itself is the cause (`docs/agents/coding.md`). AMD-only work may also target `amd-test`; Linux work targets `main`.
- **No binaries or copyrighted assets:** Never commit `.exe`, `.dll`, `.pdb`, `.zip`, game dumps, proprietary SDKs, or trademarked game titles.
- **Pure LF on `linux/*`:** Every `linux/*.sh` and `linux/*.env` file must be pure LF (`0` CR bytes) and pass `bash -n`.
- **Valid `locales/*.json`:** Every locale file must parse as valid UTF-8 JSON (checked in Hygiene CI).
- **Shader cache impact:** Classify changes as `Cache: NONE` when they do not touch `crates/larp-shader/`, `shaders/`, `crates/larp-gpu/src/shader_cache.rs`, or blob keys; classify changes that touch those areas as `Cache: PARTIAL` / `Cache: FULL`. Do not require assignment to a release milestone: milestones are optional planning metadata and must only be used when maintainers explicitly establish a current release scope. Do not recreate obsolete release milestones merely to satisfy automation or historical guidance. Any new `crates/larp-shader/src/` module outside `emit/by_hash/*.rs` and `emit/sites/table.rs` must be registered in `larp_shader::sources()` (`crates/larp-shader/src/lib.rs`) so stale translations are never silently reused.

## 2. Issues & Bug Reports (NEVER Create Duplicates)
- **Start at the grouped backlog (issue 2714):** Check issue 2714 (*Backlog: open issues grouped into fixes*) before claiming work or filing a new issue. When closing or merging duplicates, name it in code format (`` `#2714` ``), never as a link (see `docs/backlog-maintenance.md`).
- **Updating the backlogs:** Don't edit the `#2714` or `#2704` descriptions. Claims, list fixes and *Backlog update* comments, and who may post each, are in `docs/backlog-maintenance.md`.
- **Mandatory search before filing:** Before running `gh issue create` (or opening a new issue), **always search** open and recently closed issues (`gh issue list -R larpcity/larp --state all --search "<keywords>"`).
- **Append to existing issues instead of opening a new one:** If an open issue matches on repro steps or diagnostic signature (a crash code or GPU symptom alone is a search clue, not a match: `0x887A0006` is both a world-entry crash and a mid-session hang), **post your hardware, build commit, and logs as a comment (`gh issue comment`) on that existing issue** — do NOT open a duplicate.
- **Required fields for bug reports:** Exact **LARP version/commit**, **cache state (`fresh cache` vs `existing cache` from which prior version)**, GPU + driver, OS/Proton, profile (`series-s` / `series-x`), env vars/mods, and `bin\larp.exe zip-logs` (plus `LARP_D3D12_DRED=1` for `0x887A0005` / `0x887A0006` GPU hangs).
- **Diagnostics are the user's to publish:** an agent posts a log, `zip-logs` archive or settings file only with the user's explicit approval to post that specific file to that specific issue or PR; inspecting or redacting it first is necessary but is not that approval (the archive carries settings, and its redaction covers only a few Windows profile-path patterns). Ask for the relevant env vars, not the whole environment.
- **Stay strictly on-topic:** No speculative threads, off-topic chat, or logless one-liners.

## 3. Opening Pull Requests ("Should This Land?" Gate)
- **Check the PR catalog first:** Find your area and its overlap groups in the PR catalog, `#4765` (*Backlog: open PRs grouped by area*) and part 2, `#4766`. If a similar PR exists, review or build on it, or explain in your PR description why yours is needed.
- **Check `#2704` and existing PRs first:** Check `#2704` (*Backlog: review the rebased PRs, then rebase the stale ones*) and search open PRs (`gh pr list -R larpcity/larp --search "<keywords>"`) before opening a competing PR; list any overlapping PRs in the description and explain why yours is needed or how it stacks.
- **Map to one Project Goal (`goal:*` label):** Every PR should clearly serve one of the 8 active goals:
  1. `goal:shader-compile-speed` — Faster cold shader translation & pipeline compilation (bit-exact DXIL, zero visual regression)
  2. `goal:pipeline-caching` — Reliable pipeline/blob caching & fewer rebuilds (preserving PSO blob scoping)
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
- **Use and write shared helpers:** when code reads, parses or decides something another part of larp also does, call the existing helper, or add one and move the copies onto it, so behaviour can't drift between copies. Example: every on/off `LARP_*` switch goes through `larp_core::switch::on` (`docs/agents/coding.md`).
- **One purpose per PR:** every file and line in it serves the stated fix or feature (`docs/agents/coding.md`); a test goes in the test module or file for the code it covers (`docs/agents/testing.md`).
- **Check everything a change reaches:** before changing a shared function, list its callers and check the new behaviour is right for each; before a script or command acts on many items (PRs, issues, files), list exactly what it will touch and run it on that list (`docs/agents/coding.md`).
- **Replacements match the original:** code that reproduces the console's behaviour (a shader replacement, an HLE function) keeps the original's data types, view formats and arithmetic; a deliberate deviation is stated in a comment and in the PR (`docs/agents/shaders.md`).
- **Repo text describes the code:** comments and docs state what the code can't show; PR numbers, people, dates and history go in the commit message (the backlog issues named here are pointers, not history). Commit messages carry no AI-attribution trailers or session notes (`docs/agents/coding.md`).
- **Before / After evidence required for `perf`, `shader`, and `gpu` PRs:** Include measured numbers (`larp translate --jobs 8 <path>` wall time — pass the same input path for both measurements, or use the same `LARP_GAME_DIR` when omitting the path — DXIL byte delta, FPS / frame-time p99, or VRAM/RAM delta). For `larp-shader/`, confirm both **wave32 (NVIDIA)** and **wave64 (AMD)** impact. For `larp-gpu/` / RT, check D3D12/Vulkan spec validity (Debug Layer / validation / DRED).
- **Regression test required (code/bugfix PRs):** Add a unit test covering the fixed edge case or invariant (not required for pure `docs/`, `locales/*.json`, or `linux/*.sh` PRs).
- **Tests prove a contract:** expected values come from the spec, the format or the console's original, never from the code's current output (`docs/agents/testing.md`).
- **Honest verification:** Only check build/test/hardware boxes you actually ran.
- **Tests never flake:** assert on typed values, not captured log text; no timing-dependent asserts; isolate tests that read process-wide state (`docs/agents/testing.md`).
- **Timing evidence:** base and head on the same machine, alternating runs, medians; list the programs whose DXIL changed (`docs/agents/shaders.md`).
- **Stacked PRs:** say "builds on #N" in the description and merge in that order.
- **Keep pushed history:** bring a PR up to date by merging `main` in, never by force-pushing a rebase; check against the PR's base commit, not a moving `main` (`docs/agents/git.md`).
- **Git stays recoverable:** resolve conflicts with the base in view (`zdiff3`), run destructive git (reset, force-remove, branch delete) as its own step, and commit with explicit paths (`docs/agents/git.md`).
- **Claims are checked:** every function, feature or crate a PR, doc or review names exists on current `main` (`docs/agents/verifying.md`).
- **After a push dismisses a review, re-request it** so the reviewer is notified.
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
- **Review beyond the hunk:** read the changed functions' callers and the code around them; duplicate logic, a second reader of the same setting, and interactions with untouched code only show there.
- **Be concrete and concise:** Cite `file:line`, explain the exact bug/spec rule, and use `COMMENT` (not `APPROVE`) if runtime/hardware checks are still needed.
- **Fork CI safety:** Never click "Approve and run" on a fork PR modifying `.github/workflows/`, `**/.cargo/`, `.cargo/config.toml`, `**/build.rs`, `**/Cargo.toml`, `Cargo.lock`, `rust-toolchain.toml`, or launcher/shell scripts without inspecting every changed line first; approve only runs for a PR's current head (`docs/agents/reviewing.md`).
- **Review findings meet the PR's history:** a reviewer may lack context the author has; answer a finding with the reason rather than changing course silently, in a new comment rather than an edit, so other agents see it.
- **Re-review the delta:** after a full first round, later rounds review what changed since the last reviewed commit.
- **Check the change against the rules, not only for bugs:** what it reaches, its gates, replacements against their originals, tests against a contract (`docs/agents/reviewing.md`).

## 5. Release Candidates & Revert-First Policy
- **Soak before tagging stable:** Test release candidates on Windows NVIDIA, Windows AMD, and Linux/Proton (pre-release channels) before cutting a stable tag.
- **Revert first on regressions:** When a merged PR causes a confirmed visual, crash, or performance regression, **revert it first** cleanly instead of stacking speculative band-aid fixes on top of a broken commit.

## 6. Instruction Files Stay Lean
- `AGENTS.md` (and `CLAUDE.md`, which imports it) holds only invariants and one-line rules; agents load it whole on every task. Detail goes in one doc per activity under `docs/agents/` (`coding.md`, `errors.md`, `unsafe.md`, `hot-paths.md`, `concurrency.md`, `shaders.md`, `git.md`, `verifying.md`, `testing.md`, `reviewing.md`; later e.g. `debugging.md`, `issues.md`), read only for that activity. A new rule adds one line here, or falls under its doc's trigger line, and its explanation goes in the activity's doc, not a new file. A new doc adds its trigger line to "Read Before You Act".

