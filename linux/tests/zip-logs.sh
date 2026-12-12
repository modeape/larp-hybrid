#!/usr/bin/env bash
# Exercise the package entry point with a stand-in for umu-run.
set -euo pipefail

linux_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
work="$(mktemp -d)"
prefix="$(mktemp -d /tmp/larp-zip-prefix.XXXXXX)"
trap 'rm -rf "$work" "$prefix"' EXIT
package="$work/test package"
mkdir -p "$package/linux" "$package/bin" "$work/proton" "$work/helpers" "$work/session logs"
cp "$linux_dir/"{common,run}.sh "$package/linux/"
touch "$package/bin/larp.exe" "$work/proton/proton"
cat > "$work/helpers/umu-run" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$@" "$LARP_DATA_DIR" "$PROTONPATH" > "$TRACE"
printf '%s\n' "${PRESSURE_VESSEL_FILESYSTEMS_RW:-}" > "$TRACE.mounts"
STUB
chmod +x "$work/helpers/umu-run"

export TRACE="$work/invocation"
export PATH="$work/helpers:$PATH" PROTONPATH="$work/proton"
export LARP_LINUX_DATA="$work/run data" LARP_LINUX_CACHE="$work/cache"
export LARP_LINUX_LOG="$work/session logs/custom.txt" LARP_LINUX_CONFIG=/dev/null
export WINEPREFIX="/mnt/larp-zip-test-prefix-$$" PRESSURE_VESSEL_FILESYSTEMS_RW="/media/larp-zip-test-$$"
unset LARP_GAME_EXE LARP_DATA_DIR LARP_CACHE_DIR LARP_PIPELINE_CACHE_DIR
printf 'original playback log\n' > "$LARP_LINUX_LOG"
# Use the same conversion as the actual launch and check argument boundaries.
# shellcheck source=linux/common.sh
source "$linux_dir/common.sh"
bash "$package/linux/run.sh" --zip-logs
diff -u <(printf '%s\n' "$package/bin/larp.exe" zip-logs --play-log \
    "$(larp_to_wine_path "$LARP_LINUX_LOG")" "$(larp_to_wine_path "$LARP_LINUX_DATA/data")" "$PROTONPATH") "$TRACE"
test "$(cat "$LARP_LINUX_LOG")" = 'original playback log'
mounts=":$(cat "$TRACE.mounts"):"
[[ "$mounts" == *":$WINEPREFIX:"* && "$mounts" == *":$PRESSURE_VESSEL_FILESYSTEMS_RW:"* ]]
if [[ "$work" == /mnt/* ]]; then
  for path in "$package" "$LARP_LINUX_DATA" "$(dirname "$LARP_LINUX_LOG")"; do
    [[ "$mounts" == *":$path:"* ]]
  done
fi

# Even without a play log the configured title directory can contain crashes.
export LARP_LINUX_LOG="$work/no-play.log" LARP_DATA_DIR='D:\existing title data'
bash "$package/linux/run.sh" --zip-logs
diff -u <(printf '%s\n' "$package/bin/larp.exe" zip-logs "$LARP_DATA_DIR" "$PROTONPATH") "$TRACE"
test ! -e "$LARP_LINUX_LOG"
test "$(cat "$TRACE.mounts")" = "$(larp_collect_pv_paths "$package" "$LARP_LINUX_DATA" "$LARP_LINUX_CACHE" "$WINEPREFIX")"

if [[ "$work" == /mnt/* ]]; then
  # The configured data may be inside the same cache mounted during gameplay.
  title_data="$LARP_LINUX_CACHE/custom title data"
  mkdir -p "$title_data"
  LARP_DATA_DIR="$(larp_to_wine_path "$title_data")"
  bash "$package/linux/run.sh" --zip-logs
  mounts=":$(cat "$TRACE.mounts"):"
  [[ "$mounts" == *":$title_data:"* && "$mounts" == *":$LARP_LINUX_CACHE:"* ]]

  # The launcher's default data child may itself be a link to another mount.
  export LARP_LINUX_DATA="$prefix/launcher"
  mkdir -p "$LARP_LINUX_DATA"
  ln -s "$title_data" "$LARP_LINUX_DATA/data"
  unset LARP_DATA_DIR
  bash "$package/linux/run.sh" --zip-logs
  [[ ":$(cat "$TRACE.mounts"):" == *":$title_data:"* ]]

  # A prefix can map a different drive to the same host volume.
  export WINEPREFIX="$prefix" LARP_DATA_DIR='D:\..\custom title data'
  mkdir -p "$WINEPREFIX/pfx/dosdevices"
  ln -s "$LARP_LINUX_CACHE" "$WINEPREFIX/pfx/dosdevices/d:"
  bash "$package/linux/run.sh" --zip-logs
  mounts=":$(cat "$TRACE.mounts"):"
  [[ "$mounts" == *":$title_data:"* && "$mounts" == *":$LARP_LINUX_CACHE:"* ]]
  export LARP_DATA_DIR='E:\custom title data'
  bash "$package/linux/run.sh" --zip-logs
  test "$(cat "$TRACE.mounts")" = "$(larp_collect_pv_paths "$package" "$LARP_LINUX_DATA" "$LARP_LINUX_CACHE" "$WINEPREFIX")"
fi

if [[ "$work" == /mnt/* ]]; then
  mkdir -p "$LARP_LINUX_CACHE/pipelines" "$LARP_LINUX_CACHE/custom pipelines"
  export LARP_DATA_DIR=' "D:\custom title data" ' LARP_CACHE_DIR='D:/'
  export LARP_PIPELINE_CACHE_DIR=' "D:\custom pipelines" '
  bash "$package/linux/run.sh" --zip-logs
  mounts=":$(cat "$TRACE.mounts"):"
  for path in "$title_data" "$LARP_LINUX_CACHE" "$LARP_LINUX_CACHE/custom pipelines"; do
    [[ "$mounts" == *":$path:"* ]]
  done
  # A settings-only pipeline_cache_dir elsewhere under this cache is reachable too.
  unset LARP_PIPELINE_CACHE_DIR
  bash "$package/linux/run.sh" --zip-logs
  [[ ":$(cat "$TRACE.mounts"):" == *":$LARP_LINUX_CACHE:"* ]]
fi
