#!/usr/bin/env bash
# Tests of the Proton selection in linux/common.sh (larp_proton_has_fsr4,
# larp_find_fsr4_proton, larp_find_proton) on fake Proton trees in a
# temporary folder: no Steam, Proton or GPU needed.
#
# Run: linux/tests/proton-selection.sh   (exit status 0 when every case passes)
#
# Each case runs in a subshell on purpose, so its exports stay inside it.
# shellcheck disable=SC2030,SC2031
set -euo pipefail

TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
COMMON="$TESTS_DIR/../common.sh"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

failures=0
passes=0

# A fake Proton at $1: a `proton` script, with the FSR 4 switch unless $2 is
# "no-switch", and an amdxc64.dll, with the ML export unless $2 is
# "no-export".
fake_proton() {
  local dir="$1" kind="${2:-fsr4}"
  mkdir -p "$dir/files/lib/wine/x86_64-windows"
  if [[ "$kind" == "no-switch" ]]; then
    printf '#!/usr/bin/env python3\n# a Proton without the FSR 4 upgrade\n' >"$dir/proton"
  else
    printf '#!/usr/bin/env python3\nself.check_environment("PROTON_FSR4_UPGRADE", "fsr4")\n' >"$dir/proton"
  fi
  if [[ "$kind" == "no-export" ]]; then
    printf 'MZ\0\0amdxc64 without the provider export' >"$dir/files/lib/wine/x86_64-windows/amdxc64.dll"
  else
    printf 'MZ\0\0UpdateFfxApiProviderEx\0' >"$dir/files/lib/wine/x86_64-windows/amdxc64.dll"
  fi
}

# A fake Vulkan ICD manifest in $1 named $2 with library_path $3.
fake_icd() {
  local dir="$1" file="$2" lib="$3"
  mkdir -p "$dir"
  printf '{"ICD":{"library_path":"%s"}}\n' "$lib" >"$dir/$file"
}

# A fake /sys/class/drm card$2/device/vendor file under $1 containing $3.
fake_drm_vendor() {
  local drm="$1" card="$2" vendor="$3"
  mkdir -p "$drm/card$card/device"
  printf '%s\n' "$vendor" >"$drm/card$card/device/vendor"
}

# A fresh fake home with Steam's Proton Experimental, an empty system-wide
# compatibility tools folder, and a default RADV ICD manifest; prints the home.
fake_home() {
  local home
  home="$(mktemp -d "$TMP/home.XXXX")"
  fake_proton "$home/.local/share/Steam/steamapps/common/Proton - Experimental" no-switch
  mkdir -p "$home/.local/share/Steam/compatibilitytools.d" "$home/system-compat" "$home/drm"
  fake_icd "$home/icd.d" "radeon_icd.json" "/usr/lib/libvulkan_radeon.so"
  printf '%s\n' "$home"
}

# A fresh fake home with no Steam Proton installed at all.
fake_empty_home() {
  local home
  home="$(mktemp -d "$TMP/home.XXXX")"
  mkdir -p "$home/.local/share/Steam/compatibilitytools.d" "$home/system-compat" "$home/drm"
  fake_icd "$home/icd.d" "radeon_icd.json" "/usr/lib/libvulkan_radeon.so"
  printf '%s\n' "$home"
}

# larp_find_proton for GPU $2 in home $1, with PROTONPATH from $3 if given and
# optional extra VAR=VAL overrides from $4+; prints what it picks.
pick() {
  local home="$1" gpu="$2" protonpath="${3:-}"
  shift 2
  [[ $# -gt 0 ]] && shift
  (
    export HOME="$home"
    export LARP_LINUX_GPU="$gpu"
    export LARP_SYSTEM_COMPAT_TOOLS="$home/system-compat"
    export LARP_DRM_SYSFS="$home/drm"
    export LARP_VULKAN_ICD_DIRS="$home/icd.d"
    unset AMD_VULKAN_ICD VK_DRIVER_FILES VK_ICD_FILENAMES
    if [[ -n "$protonpath" ]]; then
      export PROTONPATH="$protonpath"
    else
      unset PROTONPATH
    fi
    local kv
    for kv in "$@"; do
      # kv is a VAR=VAL pair: export it as given.
      # shellcheck disable=SC2163
      export "$kv"
    done
    # shellcheck source=/dev/null
    source "$COMMON"
    larp_find_proton
  )
}

check() {
  local name="$1" got="$2" want="$3"
  if [[ "$got" == "$want" ]]; then
    passes=$((passes + 1))
    printf 'ok   %s\n' "$name"
  else
    failures=$((failures + 1))
    printf 'FAIL %s\n     got:  %s\n     want: %s\n' "$name" "$got" "$want"
  fi
}

# --- larp_proton_has_fsr4 --------------------------------------------------

has_fsr4() {
  (
    # shellcheck source=/dev/null
    source "$COMMON"
    if larp_proton_has_fsr4 "$1"; then printf yes; else printf no; fi
  )
}

fake_proton "$TMP/unit/ge" fsr4
fake_proton "$TMP/unit/no-switch" no-switch
fake_proton "$TMP/unit/no-export" no-export
mkdir -p "$TMP/unit/empty"
check "has_fsr4: switch and export" "$(has_fsr4 "$TMP/unit/ge")" yes
check "has_fsr4: no PROTON_FSR4_UPGRADE in proton" "$(has_fsr4 "$TMP/unit/no-switch")" no
check "has_fsr4: no UpdateFfxApiProviderEx in amdxc64.dll" "$(has_fsr4 "$TMP/unit/no-export")" no
check "has_fsr4: not a Proton" "$(has_fsr4 "$TMP/unit/empty")" no

# --- larp_find_proton ------------------------------------------------------

home="$(fake_home)"
experimental="$home/.local/share/Steam/steamapps/common/Proton - Experimental"
ge="$home/.local/share/Steam/compatibilitytools.d/GE-Proton11-16"
fake_proton "$ge" fsr4
check "AMD: a valid FSR 4 Proton is preferred to Experimental" "$(pick "$home" amd)" "$ge"
check "NVIDIA: Experimental, as before" "$(pick "$home" nvidia)" "$experimental"
check "AMD: an explicit PROTONPATH is not overridden" "$(pick "$home" amd "$experimental")" "$experimental"

home="$(fake_home)"
experimental="$home/.local/share/Steam/steamapps/common/Proton - Experimental"
check "AMD: Experimental when no compatibility tool exists" "$(pick "$home" amd)" "$experimental"

home="$(fake_home)"
experimental="$home/.local/share/Steam/steamapps/common/Proton - Experimental"
fake_proton "$home/.local/share/Steam/compatibilitytools.d/GE-Proton10-1" no-switch
fake_proton "$home/.local/share/Steam/compatibilitytools.d/proton-old" no-export
check "AMD: Experimental when no compatible tree exists" "$(pick "$home" amd)" "$experimental"

home="$(fake_home)"
fake_proton "$home/.local/share/Steam/compatibilitytools.d/GE-Proton11-3" fsr4
fake_proton "$home/.local/share/Steam/compatibilitytools.d/GE-Proton11-16" fsr4
check "AMD: the newest by version, not by text (11-16 before 11-3)" \
  "$(pick "$home" amd)" "$home/.local/share/Steam/compatibilitytools.d/GE-Proton11-16"

home="$(fake_home)"
fake_proton "$home/system-compat/GE-Proton11-3" fsr4
fake_proton "$home/.local/share/Steam/compatibilitytools.d/GE-Proton11-16" fsr4
check "AMD: the newest across roots, not by path (user 11-16 before system 11-3)" \
  "$(pick "$home" amd)" "$home/.local/share/Steam/compatibilitytools.d/GE-Proton11-16"

home="$(fake_home)"
fake_proton "$home/.local/share/Steam/compatibilitytools.d/GE-Proton11-20" no-export
fake_proton "$home/.local/share/Steam/compatibilitytools.d/GE-Proton11-16" fsr4
check "AMD: a newer tree without the export is passed over" \
  "$(pick "$home" amd)" "$home/.local/share/Steam/compatibilitytools.d/GE-Proton11-16"

home="$(fake_home)"
experimental="$home/.local/share/Steam/steamapps/common/Proton - Experimental"
fake_proton "$home/.local/share/Steam/compatibilitytools.d/GE-Proton11-3" fsr4
check "AMD: GE-Proton 11 before 11-16 (crashes RADV) is not picked by itself" \
  "$(pick "$home" amd)" "$experimental"
check "AMD: ... but an explicit PROTONPATH to it is kept" \
  "$(pick "$home" amd "$home/.local/share/Steam/compatibilitytools.d/GE-Proton11-3")" \
  "$home/.local/share/Steam/compatibilitytools.d/GE-Proton11-3"

home="$(fake_home)"
fake_proton "$home/.local/share/Steam/compatibilitytools.d/GE-Proton12-1" fsr4
check "AMD: a later GE-Proton major is picked" \
  "$(pick "$home" amd)" "$home/.local/share/Steam/compatibilitytools.d/GE-Proton12-1"

home="$(fake_home)"
fake_proton "$home/system-compat/proton-cachyos" fsr4
check "AMD: a system-wide FSR 4 Proton is found" "$(pick "$home" amd)" "$home/system-compat/proton-cachyos"

home="$(fake_home)"
experimental="$home/.local/share/Steam/steamapps/common/Proton - Experimental"
fake_proton "$home/.local/share/Steam/compatibilitytools.d/GE-Proton11-3-x86_64" fsr4
check "AMD: GE-Proton11-3-x86_64 tarball (< 11-16) is also skipped" \
  "$(pick "$home" amd)" "$experimental"

home="$(fake_home)"
ge17="$home/.local/share/Steam/compatibilitytools.d/GE-Proton11-17-x86_64"
fake_proton "$ge17" fsr4
fake_proton "$home/system-compat/proton-cachyos-slr" fsr4
check "AMD: GE-Proton11-17-x86_64 is preferred over lowercase proton-cachyos-slr" \
  "$(pick "$home" amd)" "$ge17"

home="$(fake_home)"
experimental="$home/.local/share/Steam/steamapps/common/Proton - Experimental"
cachy="$home/system-compat/proton-cachyos-slr"
fake_proton "$cachy" fsr4
printf '1792530497 cachyos-11.0-20261015-slr\n' >"$cachy/version"
check "AMD: older proton-cachyos-slr (20261015) is skipped during auto-selection" \
  "$(pick "$home" amd)" "$experimental"
check "AMD: ... but explicit PROTONPATH to older proton-cachyos-slr is kept" \
  "$(pick "$home" amd "$cachy")" "$cachy"

home="$(fake_home)"
cachy_new="$home/system-compat/proton-cachyos-slr"
fake_proton "$cachy_new" fsr4
printf '1796600000 cachyos-11.0-20261206-slr\n' >"$cachy_new/version"
check "AMD: newer proton-cachyos-slr (>= 20261120) is accepted when no GE-Proton exists" \
  "$(pick "$home" amd)" "$cachy_new"

home="$(fake_empty_home)"
cachy="$home/system-compat/proton-cachyos-slr"
fake_proton "$cachy" fsr4
printf '1792530497 cachyos-11.0-20261015-slr\n' >"$cachy/version"
err_file="$TMP/err-cachy"
got="$(pick "$home" amd 2>"$err_file" || true)"
check "AMD: older proton-cachyos-slr is not picked in fallback when no other Proton exists" \
  "$got" ""
check "AMD: ... and reports a skip note on stderr" \
  "$(grep -q 'skipped known-incompatible Proton on AMD RADV: proton-cachyos-slr' "$err_file" && printf yes || printf no)" \
  "yes"
check "NVIDIA: older proton-cachyos-slr is still allowed in fallback" \
  "$(pick "$home" nvidia)" "$cachy"

home="$(fake_empty_home)"
ge3="$home/.local/share/Steam/compatibilitytools.d/GE-Proton11-3-x86_64"
fake_proton "$ge3" fsr4
err_file="$TMP/err-ge3"
got="$(pick "$home" amd 2>"$err_file" || true)"
check "AMD: GE-Proton11-3-x86_64 is not picked in fallback when no other Proton exists" \
  "$got" ""
check "AMD: ... and reports a skip note on stderr" \
  "$(grep -q 'skipped known-incompatible Proton on AMD RADV: GE-Proton11-3-x86_64' "$err_file" && printf yes || printf no)" \
  "yes"

home="$(fake_empty_home)"
cachy="$home/system-compat/proton-cachyos-slr"
proton10="$home/.local/share/Steam/steamapps/common/Proton 10.0"
fake_proton "$cachy" fsr4
printf '1792530497 cachyos-11.0-20261015-slr\n' >"$cachy/version"
fake_proton "$proton10" no-switch
check "AMD: falls back to non-Experimental Steam Proton when Experimental is absent" \
  "$(pick "$home" amd)" "$proton10"

home="$(fake_empty_home)"
cachy="$home/system-compat/proton-cachyos-slr"
ge10="$home/.local/share/Steam/compatibilitytools.d/GE-Proton10-20"
fake_proton "$cachy" fsr4
printf '1792530497 cachyos-11.0-20261015-slr\n' >"$cachy/version"
fake_proton "$ge10" no-switch
check "AMD: falls back to non-skipped GE-Proton10 when Steam Protons are absent" \
  "$(pick "$home" amd)" "$ge10"

# --- larp_detect_gpu & larp_using_radv -------------------------------------

detect_gpu_env() {
  local drm="$1"
  shift
  (
    export LARP_DRM_SYSFS="$drm"
    unset LARP_LINUX_GPU
    local kv
    for kv in "$@"; do
      # kv is a VAR=VAL pair: export it as given.
      # shellcheck disable=SC2163
      export "$kv"
    done
    # shellcheck source=/dev/null
    source "$COMMON"
    larp_detect_gpu
  )
}

using_radv_env() {
  local drm="$1" icds="$2"
  shift 2
  (
    export LARP_DRM_SYSFS="$drm"
    export LARP_VULKAN_ICD_DIRS="$icds"
    unset LARP_LINUX_GPU AMD_VULKAN_ICD VK_DRIVER_FILES VK_ICD_FILENAMES
    local kv
    for kv in "$@"; do
      # kv is a VAR=VAL pair: export it as given.
      # shellcheck disable=SC2163
      export "$kv"
    done
    # shellcheck source=/dev/null
    source "$COMMON"
    if larp_using_radv; then printf yes; else printf no; fi
  )
}

drm_amd="$TMP/drm-amd"
fake_drm_vendor "$drm_amd" 0 0x1002
drm_mixed="$TMP/drm-mixed"
fake_drm_vendor "$drm_mixed" 0 0x1002
fake_drm_vendor "$drm_mixed" 1 0x10de
drm_mixed_rev="$TMP/drm-mixed-rev"
fake_drm_vendor "$drm_mixed_rev" 0 0x10de
fake_drm_vendor "$drm_mixed_rev" 1 0x1002

check "detect_gpu: AMD-only sysfs (0x1002)" "$(detect_gpu_env "$drm_amd")" amd
check "detect_gpu: mixed AMD+NVIDIA sysfs defaults to nvidia" "$(detect_gpu_env "$drm_mixed")" nvidia
check "detect_gpu: mixed NVIDIA+AMD sysfs defaults to nvidia" "$(detect_gpu_env "$drm_mixed_rev")" nvidia
check "detect_gpu: mixed AMD+NVIDIA with LARP_LINUX_GPU=amd" \
  "$(detect_gpu_env "$drm_mixed" LARP_LINUX_GPU=amd)" amd

icd_radv="$TMP/icd-radv"
fake_icd "$icd_radv" "radeon_icd.json" "/usr/lib/libvulkan_radeon.so"
icd_both="$TMP/icd-both"
fake_icd "$icd_both" "radeon_icd.x86_64.json" "/usr/lib/libvulkan_radeon.so"
fake_icd "$icd_both" "amd_icd64.json" "/usr/lib/amdvlk64.so"
icd_pro_only="$TMP/icd-pro-only"
fake_icd "$icd_pro_only" "amd_pro_icd64.json" "/opt/amdgpu-pro/lib/x86_64-linux-gnu/amdvlk64.so"
icd_custom_radv="$TMP/icd-custom-radv"
fake_icd "$icd_custom_radv" "custom_driver.json" "/usr/lib/libvulkan_radeon.so"

check "using_radv: AMD with radeon_icd.json" "$(using_radv_env "$drm_amd" "$icd_radv")" yes
check "using_radv: AMD with both RADV and AMDVLK defaults to RADV" "$(using_radv_env "$drm_amd" "$icd_both")" yes
check "using_radv: AMD with AMD_VULKAN_ICD=AMDVLK is non-RADV" \
  "$(using_radv_env "$drm_amd" "$icd_both" AMD_VULKAN_ICD=AMDVLK)" no
check "using_radv: AMD with AMD_VULKAN_ICD=PRO is non-RADV" \
  "$(using_radv_env "$drm_amd" "$icd_both" AMD_VULKAN_ICD=PRO)" no
check "using_radv: AMD with VK_DRIVER_FILES=amd_icd64.json is non-RADV" \
  "$(using_radv_env "$drm_amd" "$icd_both" "VK_DRIVER_FILES=$icd_both/amd_icd64.json")" no
check "using_radv: AMD with VK_ICD_FILENAMES=amd_pro_icd64.json is non-RADV" \
  "$(using_radv_env "$drm_amd" "$icd_both" "VK_ICD_FILENAMES=$icd_pro_only/amd_pro_icd64.json")" no
check "using_radv: VK_DRIVER_FILES (RADV) supersedes VK_ICD_FILENAMES (AMDVLK)" \
  "$(using_radv_env "$drm_amd" "$icd_both" "VK_DRIVER_FILES=$icd_radv/radeon_icd.json" "VK_ICD_FILENAMES=$icd_both/amd_icd64.json")" yes
check "using_radv: AMD with only amd_pro_icd64.json installed is non-RADV" \
  "$(using_radv_env "$drm_amd" "$icd_pro_only")" no
check "using_radv: AMD custom manifest referencing libvulkan_radeon.so is RADV" \
  "$(using_radv_env "$drm_amd" "$icd_custom_radv")" yes
check "using_radv: mixed AMD+NVIDIA (auto -> nvidia) is not RADV" \
  "$(using_radv_env "$drm_mixed" "$icd_radv")" no

# --- AMD non-RADV (AMDVLK / AMDGPU-PRO) does not apply RADV crash guard ----

home="$(fake_home)"
ge3="$home/.local/share/Steam/compatibilitytools.d/GE-Proton11-3-x86_64"
fake_proton "$ge3" fsr4
check "AMD non-RADV (AMD_VULKAN_ICD=AMDVLK): GE-Proton11-3-x86_64 is still not picked for FSR 4" \
  "$(pick "$home" amd "" AMD_VULKAN_ICD=AMDVLK)" "$home/.local/share/Steam/steamapps/common/Proton - Experimental"

home="$(fake_home)"
cachy="$home/system-compat/proton-cachyos-slr"
fake_proton "$cachy" fsr4
printf '1792530497 cachyos-11.0-20261015-slr\n' >"$cachy/version"
check "AMD non-RADV (AMD_VULKAN_ICD=PRO): older proton-cachyos-slr is not skipped" \
  "$(pick "$home" amd "" AMD_VULKAN_ICD=PRO)" "$cachy"
check "AMD non-RADV (VK_DRIVER_FILES=amd_icd64.json): older proton-cachyos-slr is not skipped" \
  "$(pick "$home" amd "" "VK_DRIVER_FILES=$icd_both/amd_icd64.json")" "$cachy"

home="$(fake_empty_home)"
rm -f "$home/icd.d/radeon_icd.json"
fake_icd "$home/icd.d" "amd_icd64.json" "/usr/lib/amdvlk64.so"
cachy="$home/system-compat/proton-cachyos-slr"
fake_proton "$cachy" fsr4
printf '1792530497 cachyos-11.0-20261015-slr\n' >"$cachy/version"
err_file="$TMP/err-amdvlk-fallback"
got="$(pick "$home" amd "" 2>"$err_file")"
check "AMD non-RADV (AMDVLK-only ICD dir): fallback picks older proton-cachyos-slr" \
  "$got" "$cachy"
check "AMD non-RADV (AMDVLK-only ICD dir): no RADV skip note on stderr" \
  "$([[ ! -s "$err_file" ]] && printf yes || printf no)" "yes"

# --- Mixed AMD + NVIDIA sysfs adapter set ----------------------------------

home="$(fake_home)"
experimental="$home/.local/share/Steam/steamapps/common/Proton - Experimental"
fake_drm_vendor "$home/drm" 0 0x1002
fake_drm_vendor "$home/drm" 1 0x10de
fake_proton "$home/.local/share/Steam/compatibilitytools.d/GE-Proton11-16" fsr4
check "Mixed AMD+NVIDIA (auto): resolves to NVIDIA and keeps Experimental" \
  "$(pick "$home" auto)" "$experimental"

home="$(fake_empty_home)"
fake_drm_vendor "$home/drm" 0 0x1002
fake_drm_vendor "$home/drm" 1 0x10de
cachy="$home/system-compat/proton-cachyos-slr"
fake_proton "$cachy" fsr4
printf '1792530497 cachyos-11.0-20261015-slr\n' >"$cachy/version"
check "Mixed AMD+NVIDIA (auto): fallback does not apply RADV skip" \
  "$(pick "$home" auto)" "$cachy"

home="$(fake_home)"
experimental="$home/.local/share/Steam/steamapps/common/Proton - Experimental"
fake_drm_vendor "$home/drm" 0 0x1002
fake_drm_vendor "$home/drm" 1 0x10de
cachy="$home/system-compat/proton-cachyos-slr"
fake_proton "$cachy" fsr4
printf '1792530497 cachyos-11.0-20261015-slr\n' >"$cachy/version"
check "Mixed AMD+NVIDIA (LARP_LINUX_GPU=amd on RADV): applies RADV skip" \
  "$(pick "$home" amd)" "$experimental"
check "Mixed AMD+NVIDIA (LARP_LINUX_GPU=amd + AMD_VULKAN_ICD=AMDVLK): skips RADV guard" \
  "$(pick "$home" amd "" AMD_VULKAN_ICD=AMDVLK)" "$cachy"

# --- fallback order: shader-fixed GE-Proton, then stable Proton by version ---

home="$(fake_empty_home)"
steam="$home/.local/share/Steam"
fake_proton "$steam/steamapps/common/Proton 9.0" no-switch
fake_proton "$steam/steamapps/common/Proton 11.0" no-switch
check "NVIDIA: stable Protons by version (11.0 before 9.0)" "$(pick "$home" nvidia)" "$steam/steamapps/common/Proton 11.0"
fake_proton "$steam/compatibilitytools.d/GE-Proton11-3" fsr4
check "NVIDIA: GE-Proton before 11-16 does not outrank stable Proton" "$(pick "$home" nvidia)" "$steam/steamapps/common/Proton 11.0"
fake_proton "$steam/compatibilitytools.d/GE-Proton11-16-x86_64" fsr4
check "NVIDIA: a shader-fixed GE-Proton outranks stable Proton 11.0" "$(pick "$home" nvidia)" "$steam/compatibilitytools.d/GE-Proton11-16-x86_64"
fake_proton "$steam/compatibilitytools.d/GE-Proton12-1" fsr4
check "NVIDIA: the newest shader-fixed GE-Proton by version" "$(pick "$home" nvidia)" "$steam/compatibilitytools.d/GE-Proton12-1"
home="$(fake_home)"
fake_proton "$home/.local/share/Steam/compatibilitytools.d/GE-Proton11-20" fsr4
check "NVIDIA: Experimental still first" "$(pick "$home" nvidia)" "$home/.local/share/Steam/steamapps/common/Proton - Experimental"

# --- FSR 4 pick: an old GE-Proton does not outrank a current proton-cachyos ---

home="$(fake_empty_home)"
fake_proton "$home/.local/share/Steam/compatibilitytools.d/GE-Proton11-3" fsr4
cachy="$home/system-compat/proton-cachyos-slr"
fake_proton "$cachy" fsr4
printf '1795000000 cachyos-11.0-20261201-slr\n' >"$cachy/version"
check "AMD FSR 4: a current proton-cachyos before GE-Proton11-3" "$(pick "$home" amd)" "$cachy"
check "AMD FSR 4 (AMD_VULKAN_ICD=AMDVLK): still not GE-Proton11-3" "$(pick "$home" amd "" AMD_VULKAN_ICD=AMDVLK)" "$cachy"
fake_proton "$home/.local/share/Steam/compatibilitytools.d/GE-Proton11-16" fsr4
check "AMD FSR 4: a shader-fixed GE-Proton first" "$(pick "$home" amd)" "$home/.local/share/Steam/compatibilitytools.d/GE-Proton11-16"

# --- FSR 4 pick: only a shader-fixed GE-Proton outranks the other tools ----

home="$(fake_empty_home)"
fake_proton "$home/.local/share/Steam/compatibilitytools.d/GE-Proton10-34" fsr4
cachy="$home/system-compat/proton-cachyos-slr"
fake_proton "$cachy" fsr4
printf '1795000000 cachyos-11.0-20261201-slr\n' >"$cachy/version"
check "AMD FSR 4: a current proton-cachyos before GE-Proton10 (not shader-fixed)" "$(pick "$home" amd)" "$cachy"

# --- #4000: the hint after a run that ended before its first frame ----------

# larp_no_first_frame_hint on log $2 and Proton $3 in home $1; prints its
# stderr, then "rc=0" when it came back (called plainly under set -euo
# pipefail, as linux/run.sh calls it: an abort inside it leaves no "rc=0").
hint() {
  local home="$1" log="$2" proton="$3"
  (
    export HOME="$home"
    export LARP_SYSTEM_COMPAT_TOOLS="$home/system-compat"
    # shellcheck source=/dev/null
    source "$COMMON"
    larp_no_first_frame_hint "$log" "$proton" 2>&1
    echo "rc=0"
  )
}

# The first line of $1, or "<nothing>".
first_line() {
  local line=""
  IFS= read -r line <<<"$1" || true
  printf '%s\n' "${line:-<nothing>}"
}

# Whether $1 holds $2: prints yes or no.
holds() {
  if [[ "$1" == *"$2"* ]]; then
    printf 'yes\n'
  else
    printf 'no\n'
  fi
}

home="$(fake_home)"
experimental="$home/.local/share/Steam/steamapps/common/Proton - Experimental"
printf '1795610945 experimental-11.0-20261123b\n' >"$experimental/version"
logs="$home/logs"
mkdir -p "$logs"
# As play.log has them: colour escapes around the level, CRLF line ends.
printf '\033[33m WARN\033[0m larp_gpu::stall: stall: no frame begun for 20 s (frame 1); the submitting thread is between submissions (of 0 lists) for 20017.1 ms\r\n[larp exited with code -1073741819]\r\n' >"$logs/frame0.log"
printf ' INFO larp_gpu::host: swap chain: presenting to a window width=1920 height=1080\r\n WARN larp_gpu::stall: stall: no frame begun for 20 s (frame 1); the submitting thread\r\n' >"$logs/presented.log"
printf ' INFO larp_gpu::host: swap chain: presenting to a window\r\n WARN larp_gpu::stall: stall: no frame begun for 20 s (frame 4711); the submitting thread\r\n' >"$logs/later.log"
printf ' INFO larp_gpu::host: host device: D3D12 device made\r\n[larp exited with code 0]\r\n' >"$logs/clean.log"
: >"$logs/empty.log"

got="$(hint "$home" "$logs/frame0.log" "$experimental")"
check "#4000 hint: a frame-0 stall under Experimental is named with its version" \
  "$(first_line "$got")" "note: larp ended before its first frame under Proton - Experimental (1795610945 experimental-11.0-20261123b)"
check "#4000 hint: without a GE-Proton installed, says which to install" "$(holds "$got" "Try GE-Proton 11-16 or newer")" "yes"
check "#4000 hint: status 0 after a frame-0 stall" "$(holds "$got" "rc=0")" "yes"

fake_proton "$home/.local/share/Steam/compatibilitytools.d/GE-Proton11-3" fsr4
got="$(hint "$home" "$logs/frame0.log" "$experimental")"
check "#4000 hint: GE-Proton before 11-16 is not offered" "$(holds "$got" "PROTONPATH=")" "no"
fake_proton "$home/.local/share/Steam/compatibilitytools.d/GE-Proton11-17" fsr4
fake_proton "$home/system-compat/GE-Proton11-16" fsr4
got="$(hint "$home" "$logs/frame0.log" "$experimental")"
check "#4000 hint: offers the newest shader-fixed GE-Proton installed" \
  "$(holds "$got" "PROTONPATH=$home/.local/share/Steam/compatibilitytools.d/GE-Proton11-17 ")" "yes"

got="$(hint "$home" "$logs/frame0.log" "$home/.local/share/Steam/compatibilitytools.d/GE-Proton11-17")"
check "#4000 hint: under a shader-fixed GE-Proton, asks for a report instead" "$(holds "$got" "Please report it")" "yes"
check "#4000 hint: under a shader-fixed GE-Proton, offers no other Proton" "$(holds "$got" "PROTONPATH=")" "no"

check "#4000 hint: silent when a swap chain was made" "$(hint "$home" "$logs/presented.log" "$experimental")" "rc=0"
check "#4000 hint: silent for a stall in a later frame" "$(hint "$home" "$logs/later.log" "$experimental")" "rc=0"
check "#4000 hint: silent after a clean run" "$(hint "$home" "$logs/clean.log" "$experimental")" "rc=0"
check "#4000 hint: silent for an empty log" "$(hint "$home" "$logs/empty.log" "$experimental")" "rc=0"
check "#4000 hint: silent when there is no log" "$(hint "$home" "$logs/none.log" "$experimental")" "rc=0"

printf '\n%d passed, %d failed\n' "$passes" "$failures"
[[ "$failures" -eq 0 ]]
