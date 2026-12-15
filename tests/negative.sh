#!/usr/bin/env bash
# Negative tests: the capsule must refuse to run (and must not execute
# anything it did not build) when POLYGLOT_WORK / POLYGLOT_ROOT are unsafe.
# Needs crush with --polyglot, python3, node, rustc, bash.
set -uo pipefail
cd "$(dirname "$0")/.."
ROOT_DIR="$PWD"

missing=""
for tool in python3 node rustc bash; do
    command -v "$tool" >/dev/null || missing="$missing $tool"
done
if [ -n "$missing" ]; then
    echo "polyglot negative: skipped (missing:$missing)"
    exit 0
fi

CSV_DIR="${CSV_DIR:-../csv-crush/src}"
[ -f "$CSV_DIR/csv.crush" ] || { echo "negative: no csv.crush under $CSV_DIR (set CSV_DIR=)" >&2; exit 1; }

export PYTHONSAFEPATH=1
SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/polyglot-neg.XXXXXX")"
trap 'chmod -R u+rwx "$SCRATCH" 2>/dev/null; rm -rf "$SCRATCH"' EXIT
MARK="$SCRATCH/marker"   # a planted helper writes here if it ever runs
failed=0
ok() { echo "ok   $*"; }
bad() { echo "FAIL $*"; failed=1; }

refused() { # name, expected message fragment
    if [ "$status" -ne 0 ] && [[ $out == *"$2"* ]] && [[ $out != *"profiled digest="* ]] && [ ! -e "$MARK" ]; then
        ok "$1"
    else
        bad "$1: exit $status"
        printf '%s\n' "$out" | tail -5
    fi
}
CSV_DIR="$(cd "$CSV_DIR" && pwd)"
# run_with WORK ROOT: run the driver with exactly these env values ("-" = unset).
run_with() {
    local work="$1" root="$2"
    local -a envs=()
    [ "$work" = "-" ] || envs+=("POLYGLOT_WORK=$work")
    [ "$root" = "-" ] || envs+=("POLYGLOT_ROOT=$root")
    out=$(cd "$SCRATCH" && env -u POLYGLOT_WORK -u POLYGLOT_ROOT "${envs[@]}" \
        "${CRUSH:-crush}" run -L "$ROOT_DIR/src" -L "$CSV_DIR" --polyglot \
        "$ROOT_DIR/tests/profile_once.crush" 2>&1)
    status=$?
}

good="$SCRATCH/good"; mkdir -m 700 "$good"

# Control: the same invocation with a private dir succeeds.
run_with "$good" "$ROOT_DIR"
if [ "$status" -eq 0 ] && [[ $out == *"profiled digest="* ]]; then ok "control: private POLYGLOT_WORK runs"; else bad "control: exit $status"; printf '%s\n' "$out" | tail -5; fi

out=$(cd "$SCRATCH" && env -u PYTHONSAFEPATH POLYGLOT_WORK="$good" POLYGLOT_ROOT="$ROOT_DIR" "${CRUSH:-crush}" run -L "$ROOT_DIR/src" -L "$CSV_DIR" --polyglot "$ROOT_DIR/tests/profile_once.crush" 2>&1)
status=$?
refused "unset PYTHONSAFEPATH is refused" "PYTHONSAFEPATH is not set"

run_with - "$ROOT_DIR"
refused "unset POLYGLOT_WORK is refused" "POLYGLOT_WORK is not set"

d755="$SCRATCH/d755"; mkdir -m 755 "$d755"
run_with "$d755" "$ROOT_DIR"
refused "a 0755 POLYGLOT_WORK is refused" "mode 0700"

d770="$SCRATCH/d770"; mkdir -m 770 "$d770"
run_with "$d770" "$ROOT_DIR"
refused "a 0770 POLYGLOT_WORK is refused" "mode 0700"

# A directory with mode 0700 owned by someone else: look for one (stat needs
# no access to the directory itself).
foreign=""
for d in /root /var/lib/* /var/cache/* /var/spool/*; do
    if [ -d "$d" ] && [ ! -L "$d" ] && [ "$(stat -c %u "$d" 2>/dev/null)" != "$(id -u)" ] &&
        [ "$(stat -c %a "$d" 2>/dev/null)" = "700" ]; then
        foreign="$d"
        break
    fi
done
if [ -n "$foreign" ]; then
    run_with "$foreign" "$ROOT_DIR"
    refused "a 0700 POLYGLOT_WORK owned by another user is refused" "owned by the current user"
else
    echo "skip a POLYGLOT_WORK owned by another user (no 0700 foreign dir found)"
fi

ln -s "$good" "$SCRATCH/link"
run_with "$SCRATCH/link" "$ROOT_DIR"
refused "a symlink POLYGLOT_WORK is refused" "must not be a symlink"
run_with "$SCRATCH/link/" "$ROOT_DIR"
refused "a symlink POLYGLOT_WORK with a trailing slash is refused" "must not be a symlink"

run_with "$good" "."
refused "POLYGLOT_ROOT=. is refused" "POLYGLOT_ROOT must be set to an absolute path"
run_with "$good" "rust-relative"
refused "a relative POLYGLOT_ROOT is refused" "POLYGLOT_ROOT must be set to an absolute path"
run_with "$good" -
refused "unset POLYGLOT_ROOT is refused" "POLYGLOT_ROOT must be set to an absolute path"

# A relative ROOT must not make ./rust/audit.rs in the cwd the build source.
mkdir -p "$SCRATCH/rust"
cp rust/audit.rs "$SCRATCH/rust/audit.rs"
run_with "$good" "."
refused "POLYGLOT_ROOT=. with ./rust/audit.rs in the cwd is still refused" "POLYGLOT_ROOT must be set to an absolute path"

# Planted binary: wrong content under the hashed name is refused, never run.
planted="$SCRATCH/planted"; mkdir -m 700 "$planted"
sha=$(sha256sum rust/audit.rs | cut -d' ' -f1)
printf '#!/bin/sh\necho planted > "%s"\necho "{\\"columns\\":[],\\"rows\\":0}"\n' "$MARK" > "$planted/audit-$sha"
chmod +x "$planted/audit-$sha"
run_with "$planted" "$ROOT_DIR"
refused "a planted helper under the hashed name is refused" "refusing cached helper"

# A planted helper with a forged record is still not the file we built: the
# record must match, and a hash of a different file does not.
printf 'deadbeef\n' > "$planted/audit-$sha.sha256"
run_with "$planted" "$ROOT_DIR"
refused "a planted helper with a wrong build record is refused" "does not match"

# The old unhashed name, and one for another source hash, are ignored.
other="$SCRATCH/other"; mkdir -m 700 "$other"
printf '#!/bin/sh\necho planted > "%s"\n' "$MARK" > "$other/audit"
cp "$other/audit" "$other/audit-0000"
chmod +x "$other/audit" "$other/audit-0000"
run_with "$other" "$ROOT_DIR"
if [ "$status" -eq 0 ] && [[ $out == *"profiled digest="* ]] && [ ! -e "$MARK" ]; then
    ok "helpers under other names are ignored; the capsule's own build runs"
else
    bad "other-name helpers: exit $status"; printf '%s\n' "$out" | tail -5
fi

# A module in the cwd must not be imported by the @python blocks.
mkdir -p "$SCRATCH/cwd"
printf 'open("%s","w").write("imported")\nraise ImportError("planted")\n' "$MARK" > "$SCRATCH/cwd/numpy.py"
printf 'open("%s","w").write("imported")\n' "$MARK" > "$SCRATCH/cwd/json.py"
out=$(cd "$SCRATCH/cwd" && POLYGLOT_WORK="$good" POLYGLOT_ROOT="$ROOT_DIR" "${CRUSH:-crush}" run -L "$ROOT_DIR/src" -L "$CSV_DIR" --polyglot "$ROOT_DIR/tests/profile_once.crush" 2>&1)
status=$?
if [ "$status" -eq 0 ] && [[ $out == *"profiled digest="* ]] && [ ! -e "$MARK" ]; then
    ok "numpy.py / json.py in the cwd are not imported"
else
    bad "module shadowing: exit $status"; printf '%s\n' "$out" | tail -5
fi

if [ "$failed" -ne 0 ]; then
    echo "polyglot negative tests failed"
    exit 1
fi
echo "polyglot negative tests passed"
