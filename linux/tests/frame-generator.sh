#!/usr/bin/env bash
# The frame generator is left unnamed, so the layer picks the one the card can run: bash linux/tests/frame-generator.sh
set -euo pipefail

linux_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

mkdir -p "$tmp/package/linux" "$tmp/package/bin" "$tmp/proton" "$tmp/dlss"
cp "$linux_dir/run.sh" "$linux_dir/common.sh" "$tmp/package/linux/"
touch "$tmp/package/bin/larp.exe" "$tmp/game.exe" "$tmp/proton/proton" \
  "$tmp/dlss/nvngx_dlss.dll" "$tmp/dlss/nvngx_dlssg.dll"

# print_env [VAR=value ...]: what run.sh would start the game with, as an NVIDIA card.
print_env() {
  env -i PATH="$PATH" HOME="$tmp" LARP_LINUX_CONFIG=/dev/null \
    PROTONPATH="$tmp/proton" LARP_LINUX_DLSS_DIR="$tmp/dlss" LARP_PRELOAD_THREADS=1 "$@" \
    bash "$tmp/package/linux/run.sh" --print-env --gpu nvidia "$tmp/game.exe"
}

assert_value() {
  local output="$1" key="$2" expected="$3" actual
  if ! actual="$(grep -m1 "^$key:" <<<"$output")"; then
    printf 'Missing %s in --print-env output\n' "$key" >&2
    exit 1
  fi
  actual="${actual#*:}"
  actual="${actual#"${actual%%[![:space:]]*}"}"
  if [[ "$actual" != "$expected" ]]; then
    printf 'Expected %s=%q, got %q\n' "$key" "$expected" "$actual" >&2
    exit 1
  fi
}

# DLSS's frame generation library is there: frame generation is on, no generator is named.
defaults="$(print_env)"
assert_value "$defaults" LARP_FRAME_GENERATION 2x
assert_value "$defaults" LARP_FRAME_GENERATOR ''

# One the user names is kept.
assert_value "$(print_env LARP_FRAME_GENERATOR=fsr)" LARP_FRAME_GENERATOR fsr

# Without the library nothing turns frame generation on.
rm "$tmp/dlss/nvngx_dlssg.dll"
assert_value "$(print_env)" LARP_FRAME_GENERATION ''

printf 'Frame generator launcher checks passed.\n'
