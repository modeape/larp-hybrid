# Releases — which one do I download?

**LarpCity** releases are on [GitHub](https://github.com/larpcity/larp/releases) and mirrored (same files) on the [LarpCity mirror on Codeberg](https://codeberg.org/gamingwithhomie/larp/releases). Current LarpCity builds show `LarpCity vX.Y.Z` after the game's title in the window's title bar (LarpCity releases before v1.2.4 showed `larp NN fps` with no version; a build you compile yourself shows `LarpCity dev`). Builds of CNF's original `larp` and of other forks (`larp-amd`, `VIda-LARP`, `larp-amd-linux`, Darner, ...) are published by their own projects, not here.

## Channels

| Channel | Release title looks like | Who it's for |
|---|---|---|
| **Stable** | `vX.Y.Z - Windows (NVIDIA) + Linux/Proton [Stable]` (marked **Latest**) | NVIDIA on Windows, and Linux/Proton (both NVIDIA and Linux zips are attached to this same release) |
| **AMD test** | `vX.Y.Z-amd - Windows (AMD Radeon) [Pre-release Test]` (marked **Pre-release**) | AMD Radeon on Windows — includes AMD-specific shader/heap/compiler fixes (`LARP_NO_LIVE_QUADS`, `LARP_HEAP_FIRST_LANE`, `LARP_COMPILER_GUARD`, `LARP_ANTILAG2`, `LARP_LOOP_EXIT`, `LARP_EVEN_PACING`). **AMD users should use this one, not the NVIDIA Stable `larp.exe`.** |
| **Linux test** | `vX.Y.Z - Linux/Proton [Test]` (marked **Pre-release**, when shipped ahead of Stable) | Linux / SteamOS / Proton + `vkd3d-proton` users testing early Linux/RADV fixes |
| **Previous** | the two releases below the current pair | Rollback/bisecting only. **Don't use these for playing.** |
| **Archive** | *(not on the Releases page)* | Older builds (`v1.0.6`–`v1.0.11`, the date-based `Enhanced` builds, the DualSense test build, stock `1c2a608`) were removed from the Releases page to keep it readable. Their **git tags and source remain** in the repo (e.g. tag `v1c2a608-stock-original`, branch `stock-original`) — build from the tag if you ever need one. |

Version numbers are `MAJOR.MINOR.PATCH`: patch = fixes, minor = new features, major = breaking changes.

## Files in each release

| File | Use it when |
|---|---|
| `larp-vX.Y.Z-windows-nvidia-FULL.zip` | NVIDIA, first install — complete ready-to-run `Larp\` folder |
| `larp-vX.Y.Z-windows-nvidia-UPDATE.zip` | NVIDIA, updating an existing `Larp\` folder (replaces `bin\larp.exe`) |
| `larp-vX.Y.Z-linux-proton-FULL.zip` / `-UPDATE.zip` | Same, for Linux/Proton |
| `larp-vX.Y.Z-windows-amd-FULL.zip` / `-UPDATE.zip` | Same, in the **AMD** release |

The FULL zip is the whole package (`configure.cmd`, `series-x.cmd`, `series-s.cmd`, `bin\larp.exe`, `bin\dlss\`, `bin\fsr\`, `bin\D3D12\`, `bin\shader-replace\`). **It is LarpCity's own complete package: no CNF base package or files from another fork are needed, and no game files are included** — you supply your own game folder.

## Linux ZIP executable permissions

When preparing Linux release assets on Windows, inspect both the **FULL** and **UPDATE** ZIPs: an UPDATE archive can also contain `linux/**/*.sh` entries. For each archive that contains at least one Linux shell script, repair and verify its ZIP metadata before uploading. The helper deliberately rejects archives with no Linux shell scripts, so skip it for archives that contain none:

```sh
python tools/release/fix_linux_zip_permissions.py path/to/linux-FULL.zip --fix
python tools/release/fix_linux_zip_permissions.py path/to/linux-FULL.zip --check
python tools/release/fix_linux_zip_permissions.py path/to/linux-UPDATE.zip --fix
python tools/release/fix_linux_zip_permissions.py path/to/linux-UPDATE.zip --check
```

The repair is atomic and changes only the ZIP metadata for Linux shell scripts. The check command should pass before the asset is published. It refuses Unix symlink or special-file `.sh` entries and unsafe absolute, drive-qualified, or parent-traversal ZIP member paths without modifying the archive, and ignores directory entries ending in `.sh/`.

## Updating without recompiling shaders

To use a FULL zip, extract it to a new folder and copy `cache\`, `data\` and `game-dir.txt` from the old folder. Starting from an empty `cache\` forces a full shader recompile.

To update an existing installation, close Larp and open the UPDATE zip. If the zip includes the complete `Larp\bin\shader-replace\` folder, move the installed `bin\shader-replace\` folder to a backup outside `bin\` first. Then extract the entire UPDATE zip over the existing installation, including its new `shader-replace` folder. Overlaying the shader files alone can leave replacements retired by the new release. On Blackwell, keep the packaged `nvidia-od\` variants. If you use custom replacements, keep them in the backup until you verify compatibility with the new release.

Since **v1.1.7 (PR #376)**, native Windows pipeline blobs are stored per adapter, driver version, and PIX mode (`cache\pipelines\blobs-windows-v1-<adapter>-<driver>-plain`), so driver updates automatically start a clean cache folder without colliding with older driver blobs. You can also relocate `cache\pipelines` to another drive with `LARP_PIPELINE_CACHE_DIR` or `pipeline_cache_dir` in `settings.ini` (**#512**).

**Release policy (from v1.3.0):** shader changes are no longer held back for "Cache: NONE" / "Cache: FULL" windows. Since v1.3.0 the shader cache key is scoped: each translated program is keyed only by the translator code it actually runs, so an update re-translates only what it changed. Shader PRs merge to `main` as they are ready, and every release's notes say roughly how many programs re-translate and how many pipelines rebuild on the first start. A minor version (`v1.X.0`) is used for changes that touch every pipeline (the root signature, static samplers) or the cache format. Every release still goes out as a pre-release first, is checked with the `larp translate --jobs 8` benchmark (no slowdown), and gets about a day of testing before it is marked Latest.

## Shader/pipeline cache label (in every release's notes)

Every release states, right under its title, what updating from the previous release does to your cache — so you can skip an update if you don't want to recompile:

| Label | Meaning |
|---|---|
| **NONE** | No shader/pipeline recompile. Drop-in `larp.exe` update; cached CPU translations (`cache\shaders\`) and driver PSO blobs (`cache\pipelines\blobs-*`) stay valid, and any warm-manifest rebuild reuses those caches without re-translating DXIL or recompiling driver PSOs. |
| **PARTIAL** | Only affected shaders and/or pipelines invalidate and rebuild (for example, per-hash rule changes, scoped subsystem edits, replacement-shader updates, or localized pipeline/descriptor changes). Unaffected shaders in `cache\shaders\` and unaffected driver PSO blobs in `cache\pipelines\blobs-*` are reused. |
| **FULL** | Core shader-translator/optimizer code, global shader-cache settings (such as descriptor view-heap limits or `shader_cache::build()`), or global pipeline state/root-signature hashing changed, causing cached CPU translations (`cache\shaders\`) and/or all driver PSO blobs (`cache\pipelines\blobs-*`) to miss on first launch. Where translated DXIL bytes do not change, existing driver PSO blobs keyed by DXIL bytes are still reused. Keep your `cache\` folder — it is invalidated automatically, deleting it changes nothing. |

The label is per file when a release ships different builds (e.g. the NVIDIA zip can be **NONE** while the Linux zip in the same release is **FULL**). Maintainers:
- Check `git diff <prev-tag>..<tag> -- crates/larp-shader crates/larp-gpu/src/shader_cache.rs crates/larp-gpu/src/shader_replace.rs crates/larp-gpu/src/pipeline crates/larp-gpu/src/descriptor shaders`:
  - **NONE**: no runtime shader/pipeline code or cache-key inputs changed — including non-translator edits, runtime-only GPU/HLE/input changes, tests, a package version bump (not in the translator key since #3099), or edits strictly inside `larp_shader::aux_sources()` (`buffer_tests.rs`, `host.rs`, `validator.rs`, and `emit/rect.rs` when `rect_list_gs`'s emitted DXIL is unchanged).
  - **PARTIAL**: changes are confined to scoped subsystems (`larp_shader::scoped_sources()`), per-hash data tables (`emit/by_hash/*.rs`, `emit/sites/table.rs`), `emit/rect.rs` when `rect_list_gs`'s emitted DXIL changes (invalidating only rectangle-list PSO blobs while `cache\shaders\` stays valid), `shaders/replace/`, `shader_replace.rs`, or localized `pipeline/` / `descriptor/` changes that do not alter `shader_cache::build()` or every pipeline's blob key.
  - **FULL**: core translator/optimizer sources in `larp_shader::sources()`, `crates/larp-gpu/src/shader_cache.rs`, descriptor view-heap limits (`view_heap_limit()` / `view_title_limit()` in `crates/larp-gpu/src/descriptor/host.rs`), or global pipeline root-signature/state hashing affecting all `blobs-*` keys changed.

Re-translating is not the same as rebuilding pipelines: a pipeline is only rebuilt when its translated DXIL or its blob name changes (root signature, static sampler places, a blob-name generation). Compare the release's DXIL with the previous tag's (`larp translate --jobs 1` with `LARP_EMIT_DUMP=<dir>`) and say how many pipelines rebuild; "0" when the DXIL is byte-identical and blob names are unchanged.

## Verifying a download

Release notes may list a SHA-256 for the archive, and GitHub shows a digest for each uploaded asset. Hash the downloaded archive before extracting it: the ZIP hash is not the hash of `bin\larp.exe` inside it.

PowerShell:

```powershell
Get-FileHash .\the-file.zip -Algorithm SHA256
```

Linux:

```bash
sha256sum the-file.zip
```

A matching hash proves the file is byte-identical to the published asset; it does not prove the build is free of bugs or malware.
