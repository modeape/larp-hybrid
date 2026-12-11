#!/usr/bin/env bash
# Tests larp_reexec_in_nix (linux/common.sh) against a stand-in `nix` that
# records the flake it is handed. Needs neither Nix nor the network.
#
#   ./linux/tests/reexec-in-nix.sh
#
# No `set -e`: a failed assertion must not stop the ones after it.
set -uo pipefail

TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
COMMON_SH="$TESTS_DIR/../common.sh"

WORK="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$WORK"' EXIT

FAILED=0

fail() {
  printf 'FAIL: %s\n' "$1" >&2
  FAILED=1
}

assert_eq() {
  local what="$1" expected="$2" actual="$3"
  if [[ "$expected" == "$actual" ]]; then
    printf 'ok: %s\n' "$what"
  else
    fail "$what"
    printf '  expected: %s\n  actual:   %s\n' "$expected" "$actual" >&2
  fi
}

# A stand-in for `nix develop <flake> -c <command...>`: it records the flake
# reference, where the `path:` flake is once percent-decoded, its files (what
# Nix would copy into the store) and the flake.nix it would evaluate, then runs
# the command.
mkdir -p "$WORK/bin"
cat > "$WORK/bin/nix" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$1" > "$NIX_LOG/subcommand"
printf '%s\n' "$2" > "$NIX_LOG/flake-ref"
encoded="${2#path:}"
flake_dir="$(printf '%b' "${encoded//%/\\x}")"
printf '%s\n' "$flake_dir" > "$NIX_LOG/flake-dir"
(cd "$flake_dir" && find . -type f | sort) > "$NIX_LOG/flake-files"
cat "$flake_dir/flake.nix" > "$NIX_LOG/flake.nix"
[[ "$3" == "-c" ]]
shift 3
exec "$@"
EOF

# A stand-in for `cp` that first records which finished copies of a flake
# exist next to the directory it is about to write into, and fails on request.
cat > "$WORK/bin/cp" <<'EOF'
#!/usr/bin/env bash
[[ -z "${CP_FAIL:-}" ]] || exit 1
if [[ -n "${CP_LOG:-}" ]]; then
  base="$(dirname "$(dirname "${!#}")")"
  printf 'finished copies during cp: %s\n' \
    "$(cd "$base" && find . -mindepth 1 -maxdepth 1 ! -name 'staging.*' | tr '\n' ' ')" >> "$CP_LOG"
fi
PATH="${PATH#*:}" exec cp "$@"
EOF

# A stand-in for `sha256sum` that fails on request, or prints nothing when
# asked to hash its standard input.
cat > "$WORK/bin/sha256sum" <<'EOF'
#!/usr/bin/env bash
[[ -z "${SHA256SUM_FAIL:-}" ]] || exit 1
[[ -z "${SHA256SUM_SILENT:-}" || $# -gt 0 ]] || exit 0
PATH="${PATH#*:}" exec sha256sum "$@"
EOF

# The script that asks to be re-run: it records what it was started with.
cat > "$WORK/bin/script.sh" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$#" "$@" "${LARP_IN_NIX_SHELL:-unset}" > "$NIX_LOG/script-args"
EOF
chmod +x "$WORK/bin/nix" "$WORK/bin/cp" "$WORK/bin/sha256sum" "$WORK/bin/script.sh"

# Takes everything the scripts read out of the environment and points HOME
# into $WORK. For use in a subshell.
scrub_env() {
  unset LARP_NO_NIX_AUTO LARP_IN_NIX_SHELL LARP_LINUX_CACHE LARP_LINUX_DATA
  unset LARP_HOME LARP_LINUX_CONFIG XDG_CONFIG_HOME XDG_DATA_HOME WINEPREFIX
  export HOME="$WORK/home" XDG_CACHE_HOME="$WORK/cache"
}

# Runs larp_reexec_in_nix for the tree $1, with the log directory $WORK/$2 and
# the environment assignments that follow (NAME=value), and prints
# "returned <status>" if the function comes back instead of exec'ing. Its
# stderr goes to <log>/stderr. NO_FLAKE_FILES=1 empties LARP_NIX_FLAKE_FILES.
reexec() {
  local tree="$1" log="$WORK/$2" assignment
  shift 2
  mkdir -p "$log"
  (
    scrub_env
    export NIX_LOG="$log"
    export PATH="$WORK/bin:$PATH"
    for assignment in "$@"; do
      export "${assignment?}"
    done
    exec 2> "$log/stderr"
    # shellcheck source=/dev/null
    source "$COMMON_SH"
    if [[ -n "${NO_FLAKE_FILES:-}" ]]; then
      # shellcheck disable=SC2034
      LARP_NIX_FLAKE_FILES=()
    fi
    larp_reexec_in_nix "$tree" "$WORK/bin/script.sh" "first arg" second
    printf 'returned %s\n' "$?"
  ) < /dev/null
}

# The prefix larp_load_config settles on for the checkout, with linux.env at $1.
loaded_prefix() {
  (
    scrub_env
    export LARP_LINUX_CONFIG="$1"
    # shellcheck source=/dev/null
    source "$COMMON_SH"
    larp_load_config "$CHECKOUT" && printf '%s\n' "$WINEPREFIX"
  ) 2>&1
}

# What the stand-in nix recorded in the log directory $1.
logged() {
  cat "$WORK/$1/$2" 2>/dev/null
}

logged_files() {
  tr '\n' ' ' < "$WORK/$1/flake-files" 2>/dev/null | sed 's/ $//'
}

# The directory that holds the copies of the flakes, as nix was handed it.
logged_base() {
  dirname "$(logged "$1" flake-dir)" 2>/dev/null
}

# A built source checkout: the flake, plus everything a `path:` flake reference
# to the checkout itself would drag into the store.
CHECKOUT="$WORK/checkout"
mkdir -p "$CHECKOUT/target/release" "$CHECKOUT/.git" "$CHECKOUT/linux"
printf '{ outputs = { self }: { }; }\n' > "$CHECKOUT/flake.nix"
printf '{ }\n' > "$CHECKOUT/flake.lock"
printf 'build output\n' > "$CHECKOUT/target/release/larp.exe"
printf 'ref: refs/heads/main\n' > "$CHECKOUT/.git/HEAD"
printf 'untracked\n' > "$CHECKOUT/notes.txt"

out="$(reexec "$CHECKOUT" log-checkout)"
assert_eq "checkout: the script is exec'd in the dev shell" "" "$out"
assert_eq "checkout: runs nix develop" "develop" "$(logged log-checkout subcommand)"
assert_eq "checkout: only the flake's own files reach the store" \
  "./flake.lock ./flake.nix" "$(logged_files log-checkout)"
assert_eq "checkout: the flake is kept under the default cache directory" \
  "$WORK/cache/larp/nix-flake" "$(logged_base log-checkout)"
assert_eq "checkout: arguments and LARP_IN_NIX_SHELL are passed on" \
  "2|first arg|second|1" \
  "$(tr '\n' '|' < "$WORK/log-checkout/script-args" 2>/dev/null | sed 's/|$//')"

# Nothing changed since the last run: the same copy is used and nothing is copied.
FIRST_COPY="$(logged log-checkout flake-dir)"
out="$(reexec "$CHECKOUT" log-unchanged "CP_LOG=$WORK/log-unchanged/cp")"
assert_eq "unchanged flake: the same copy is used" \
  "$FIRST_COPY" "$(logged log-unchanged flake-dir)"
assert_eq "unchanged flake: nothing is copied" "" "$(logged log-unchanged cp)"

# flake.nix changed since the last run.
FIRST_FLAKE="$(cat "$CHECKOUT/flake.nix")"
printf '{ outputs = { self }: { changed = true; }; }\n' > "$CHECKOUT/flake.nix"
out="$(reexec "$CHECKOUT" log-changed)"
assert_eq "changed flake.nix: nix evaluates the checkout's flake.nix" \
  "$(cat "$CHECKOUT/flake.nix")" "$(logged log-changed flake.nix)"
assert_eq "changed flake.nix: it gets a copy of its own" "different" \
  "$([[ "$(logged log-changed flake-dir)" != "$FIRST_COPY" ]] && echo different || echo same)"
assert_eq "changed flake.nix: the earlier copy is untouched" \
  "$FIRST_FLAKE" "$(cat "$FIRST_COPY/flake.nix" 2>/dev/null)"

# Only flake.lock changed since the last run: it is gone.
rm -f "$CHECKOUT/flake.lock"
out="$(reexec "$CHECKOUT" log-unlocked)"
assert_eq "removed flake.lock: no stale lock file is used" \
  "./flake.nix" "$(logged_files log-unlocked)"

# The copy appears complete or not at all: it is not there while it is filled.
out="$(reexec "$CHECKOUT" log-fill "LARP_LINUX_CACHE=$WORK/fill" "CP_LOG=$WORK/log-fill/cp")"
assert_eq "filling a copy: it is not visible until it is complete" \
  "finished copies during cp: " "$(logged log-fill cp)"
assert_eq "filling a copy: nothing temporary is left behind" "" \
  "$(cd "$WORK/fill/nix-flake" 2>/dev/null && find . -name 'staging.*')"

# A file that cannot be copied: no dev shell, and no half-filled copy to pick
# up on the next run.
out="$(reexec "$CHECKOUT" log-cp-fails "LARP_LINUX_CACHE=$WORK/cp-fails" CP_FAIL=1)"
assert_eq "copy fails: returns 1" "returned 1" "$out"
assert_eq "copy fails: nix is not run" "no" \
  "$([[ -e "$WORK/log-cp-fails/subcommand" ]] && echo yes || echo no)"
assert_eq "copy fails: nothing is left in the cache" "" \
  "$(cd "$WORK/cp-fails/nix-flake" 2>/dev/null && find . -mindepth 1)"

# The files cannot be hashed, or there are none: no dev shell, and a reason.
out="$(reexec "$CHECKOUT" log-sha-fails SHA256SUM_FAIL=1)"
assert_eq "hashing fails: returns 1" "returned 1" "$out"
assert_eq "hashing fails: nix is not run" "no" \
  "$([[ -e "$WORK/log-sha-fails/subcommand" ]] && echo yes || echo no)"
assert_eq "hashing fails: says why" \
  "warning: cannot hash the flake files in $CHECKOUT; not entering nix develop." \
  "$(logged log-sha-fails stderr)"

out="$(reexec "$CHECKOUT" log-no-files NO_FLAKE_FILES=1)"
assert_eq "no flake files listed: returns 1" "returned 1" "$out"
assert_eq "no flake files listed: says why" \
  "warning: cannot hash the flake files in $CHECKOUT; not entering nix develop." \
  "$(logged log-no-files stderr)"

# No hash to name the copy after: the directory of all copies must not be
# taken for one.
out="$(reexec "$CHECKOUT" log-no-key SHA256SUM_SILENT=1)"
assert_eq "empty hash: returns 1, nix is not run" "returned 1|no" \
  "$out|$([[ -e "$WORK/log-no-key/subcommand" ]] && echo yes || echo no)"

# Scripts started together each get the flake, and share one copy of it. (That
# a copy is never visible half-filled is the "filling a copy" case above.)
printf '{ }\n' > "$CHECKOUT/flake.lock"
for i in 1 2 3 4 5 6 7 8; do
  reexec "$CHECKOUT" "log-together-$i" "LARP_LINUX_CACHE=$WORK/together" > "$WORK/out-together-$i" &
done
wait
together=""
for i in 1 2 3 4 5 6 7 8; do
  together+="$(cat "$WORK/out-together-$i")$(logged_files "log-together-$i")|"
done
assert_eq "started together: every script is exec'd with both files" \
  "./flake.lock ./flake.nix|./flake.lock ./flake.nix|./flake.lock ./flake.nix|./flake.lock ./flake.nix|./flake.lock ./flake.nix|./flake.lock ./flake.nix|./flake.lock ./flake.nix|./flake.lock ./flake.nix|" \
  "$together"
assert_eq "started together: one copy, nothing temporary left behind" "1" \
  "$(find "$WORK/together/nix-flake" -mindepth 1 -maxdepth 1 | wc -l)"

# The cache directory is the one the scripts use for everything else.
out="$(reexec "$CHECKOUT" log-cache "LARP_LINUX_CACHE=$WORK/elsewhere")"
assert_eq "LARP_LINUX_CACHE: the flake is kept under it" \
  "$WORK/elsewhere/nix-flake" "$(logged_base log-cache)"

out="$(reexec "$CHECKOUT" log-home "LARP_HOME=$WORK/larp-home")"
assert_eq "LARP_HOME: the flake is kept under its cache directory" \
  "$WORK/larp-home/cache/nix-flake" "$(logged_base log-home)"

# build.sh does not load linux.env itself.
printf 'LARP_HOME="%s"\n' "$WORK/configured-home" > "$WORK/linux.env"
out="$(reexec "$CHECKOUT" log-config "LARP_LINUX_CONFIG=$WORK/linux.env")"
assert_eq "LARP_HOME in linux.env: the flake is kept under its cache directory" \
  "$WORK/configured-home/cache/nix-flake" "$(logged_base log-config)"

# linux.env is sourced inside a function, where `declare` makes a local.
printf 'declare -x LARP_HOME="%s"\n' "$WORK/declared-home" > "$WORK/declare.env"
out="$(reexec "$CHECKOUT" log-declare "LARP_LINUX_CONFIG=$WORK/declare.env")"
assert_eq "LARP_HOME declared in linux.env: the flake is kept under its cache directory" \
  "$WORK/declared-home/cache/nix-flake" "$(logged_base log-declare)"
assert_eq "LARP_HOME declared in linux.env: larp_load_config puts the prefix under it" \
  "$WORK/declared-home/pfx" "$(loaded_prefix "$WORK/declare.env")"

# build.sh loads no configuration, so one that setup.sh and run.sh refuse (a
# prefix inside the checkout) must not keep it out of the dev shell.
out="$(reexec "$CHECKOUT" log-refused "WINEPREFIX=$CHECKOUT/pfx" "LARP_LINUX_DATA=$CHECKOUT/data")"
assert_eq "configuration larp_load_config refuses: the script is still exec'd" "|develop|" \
  "$out|$(logged log-refused subcommand)|$(logged log-refused stderr)"

# A `path:` flake reference is a URL.
AWKWARD="$WORK/my cache #1 100% é"
out="$(reexec "$CHECKOUT" log-awkward "LARP_LINUX_CACHE=$AWKWARD")"
assert_eq "awkward cache path: the script is exec'd in the dev shell" "" "$out"
assert_eq "awkward cache path: nix is handed that directory" \
  "$AWKWARD/nix-flake" "$(logged_base log-awkward)"
assert_eq "awkward cache path: the flake reference is percent-encoded" "encoded" \
  "$([[ "$(logged log-awkward flake-ref)" =~ ^path:[A-Za-z0-9/._~%-]+$ ]] && echo encoded || echo raw)"

# Nix refuses a flake directory that is a symlink.
mkdir -p "$WORK/linked" "$WORK/real-nix-flake"
ln -s "$WORK/real-nix-flake" "$WORK/linked/nix-flake"
out="$(reexec "$CHECKOUT" log-linked "LARP_LINUX_CACHE=$WORK/linked")"
assert_eq "symlinked nix-flake: nix is handed the directory it points to" \
  "$WORK/real-nix-flake" "$(logged_base log-linked)"

# A release folder ships the scripts and the binary, but no flake.
RELEASE="$WORK/release"
mkdir -p "$RELEASE/bin" "$RELEASE/linux"
printf 'binary\n' > "$RELEASE/bin/larp.exe"

out="$(reexec "$RELEASE" log-release)"
assert_eq "release folder: returns 1 so the caller reports the missing tools" "returned 1" "$out"
assert_eq "release folder: nix is not run" "no" \
  "$([[ -e "$WORK/log-release/subcommand" ]] && echo yes || echo no)"
assert_eq "release folder: nothing is printed" "" "$(logged log-release stderr)"

out="$(reexec "$CHECKOUT" log-optout LARP_NO_NIX_AUTO=1)"
assert_eq "LARP_NO_NIX_AUTO=1: returns 1" "returned 1" "$out"
assert_eq "LARP_NO_NIX_AUTO=1: nix is not run" "no" \
  "$([[ -e "$WORK/log-optout/subcommand" ]] && echo yes || echo no)"

if [[ "$FAILED" -ne 0 ]]; then
  printf '\nreexec-in-nix: FAILED\n' >&2
  exit 1
fi
printf '\nreexec-in-nix: all passed\n'
