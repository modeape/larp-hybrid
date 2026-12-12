# NVIDIA Reflex 2 Frame Warp integration

## Scope

This work is specifically NVIDIA Reflex 2 **Frame Warp / Latewarp**. It is not the existing Reflex Low Latency mode, DLSS Frame Generation, or a software-only camera reprojection approximation.

The end-user control must be a persisted F10 setting with an explicit Off/On state. Off must leave the existing present path untouched. The feature must default to Off until the backend passes NVIDIA hardware validation.

## Verified public SDK surface

The ABI groundwork in `crates/larp-gpu/src/slfg/abi.rs` is checked against NVIDIA Streamline **v2.14.16**, peeled commit `625db07d4bca5abc67d781c42af7e7fb0761f1b6`:

- `include/sl_core_types.h`: `kFeatureLatewarp == 6`.
- `include/sl_reflex.h`: `ReflexCameraData` and `ReflexPredictedCameraData` GUIDs, field order, and camera-data function signatures.
- `include/sl_consts.h`: `float4x4` is row-major with four rows.
- `include/sl_matrix_helpers.h`: the SDK's matrix helpers operate on those rows and store camera translation in row 3.

The Reflex header does not independently specify matrix handedness or depth convention. ABI layout is not proof of semantic correctness; those conventions must be validated against the renderer's actual camera and depth data.

## SDK availability and supported integration

NVIDIA's public Reflex developer page currently describes Frame Warp but directs developers to **Get Notified** when Frame Warp is available for general integration:
https://developer.nvidia.com/performance-rendering-tools/reflex

The public Streamline headers expose the Latewarp feature ID and Reflex camera structures, but this alone does not provide the Latewarp implementation plugin. The current NVIDIA Streamline sample identifies itself as Streamline 2.14.16 and documents a separate NGX FrameWarp SDK (`include` and `lib`) for its NGX-only path, plus NVAPI R560+. It explicitly makes Latewarp and DLSS Frame Generation mutually exclusive. In the same sample, `src/NVWrapper.h` warns that its `USE_SL=0` type redefinitions are condensed demonstration code and must not be used in production. The public Streamline 2.14.16 `include` folder also does not contain `sl_latewarp.h`, despite the sample's conditional include when Latewarp is enabled.

Sources:
- https://github.com/NVIDIA-RTX/Streamline_Sample/blob/main/README.md
- https://github.com/NVIDIA-RTX/Streamline_Sample/blob/main/src/NVWrapper.h
- https://github.com/NVIDIA-RTX/Streamline_Sample/blob/main/CMakeLists.txt

Therefore, do not treat `kFeatureLatewarp == 6` as proof that a normal Streamline installation can load or execute Latewarp. The current LARP Streamline loader requests DLSS-G, Reflex, and PCL; it does not have a verified Latewarp plugin/runtime contract.

## External implementation research

The public XPAR / ReShade Asynchronous Reprojection project documents an optional NVIDIA Latewarp engine and a tested `nvngx_latewarp.dll` version 310.2.0.0:
https://github.com/xPoiler/Reshade-Asynchronous-Reprojection

Its source uses NGX feature `NVSDK_NGX_Feature_Reserved15` and private parameter names such as `Latewarp.WorldToViewMatrix`, `Latewarp.Backbuffer`, and `Latewarp.IsRenderedFrame`. This is useful experimental evidence, not a public NVIDIA API contract. Do not copy its implementation into LARP without preserving the applicable GPL-3.0 notices and independently validating every contract. Never bundle or redistribute `nvngx_latewarp.dll` or NVIDIA SDK binaries.

## Existing LARP building blocks and gaps

- `crates/larp-gpu/src/dlss.rs` already contains a dynamically loaded NGX core, parameter-map access, and D3D12 feature lifecycle used by DLSS.
- `crates/larp-gpu/src/slfg.rs` already initializes Streamline and Reflex for the existing frame-generation path, but it does not load a verified Latewarp plugin.
- `crates/larp-gpu/src/dlssfg.rs` captures the title camera, depth, motion vectors, and HUD-less colour for frame generation.
- `crates/larp-gpu/src/host.rs` owns the D3D12 composition and present path.
- These pieces do **not** yet provide a verified latest-input camera transform, Latewarp's complete UI/alpha input, or the Latewarp resource/lifetime contract. Reusing the frame-generation inputs without checking formats, subrects, camera timing, fences, and state transitions would be unsafe.

## Implementation sequence

1. Obtain the publicly usable NVIDIA Frame Warp SDK and documented API contract, including the exact runtime version, minimum driver/GPU requirements, and redistribution terms. If NVIDIA does not make that contract available for this project, stop at the documented feasibility result; do not ship a private or reverse-engineered NGX backend.
2. Build a capability probe that checks the exact runtime file/version, adapter support, required exports, feature creation, and required inputs. Every failure must fall back to the ordinary present path.
3. Add a persisted F10 setting for Reflex 2 Frame Warp. Keep it Off by default and mutually exclusive with incompatible frame-generation modes until combinations are verified. Do not add a new environment-variable switch.
4. Implement latest-input camera prediction for mouse and controller paths. Validate the predicted camera against the title camera, projection, depth convention, and rendered-frame history; reject invalid or stale camera data.
5. Integrate the required backbuffer, HUD-less colour, UI colour/alpha, depth, motion vectors, output, and optional no-warp mask with explicit D3D12 resource states, queue ordering, fences, resize handling, and resource retirement.
6. Add regression tests for capability selection, runtime/version rejection, matrix validity, camera history resets, and all fallback paths.
7. Validate on NVIDIA hardware with D3D12 Debug Layer/DRED. Measure GPU cost, input-to-photon latency where measurable, frame-time p50/p95/p99, and visual artefacts against the unchanged present path. Test frame-generation coexistence separately rather than assuming it works.

## F10 settings integration map

When the supported backend exists, keep its switch separate from the existing Reflex Low Latency option:

- `crates/larp-game/src/settings.rs` owns the `Target` enum and ordered `SETTINGS` registry. Reflex 2 must be a layer-owned target (not a field in the title's settings block), with a persisted Off/On choice and an Off default.
- `crates/larp-hle/src/settings.rs` loads and dispatches the selected value; `crates/larp-hle/src/settings/file.rs` owns INI persistence; `crates/larp-hle/src/settings/menu.rs` renders the F10 overlay.
- `crates/larp-gpu/src/reflex.rs` is the existing low-latency path and must remain distinct. The new target should call a separate Frame Warp capability/runtime controller.
- If the required SDK/runtime is absent or unsupported, the menu must report unavailable and refuse activation rather than persist an On value that cannot take effect.

## Current blockers to clear

- NVIDIA's public page does not yet expose the general Frame Warp SDK download.
- The private NGX route found in external source is not equivalent to a supported public contract.
- No `nvngx_latewarp.dll` was found in the development machine's checked NVIDIA Program Files and temporary directories.
- No Latewarp runtime execution, D3D12 validation, latency measurement, or A/B benchmark has been performed by this work.

The next concrete engineering action is to obtain NVIDIA's publicly usable Frame Warp SDK and documented contract, confirm its redistribution terms, and verify it before wiring anything into the live present path. Until then, keep the ABI groundwork isolated and do not expose an On switch that cannot actually work.
