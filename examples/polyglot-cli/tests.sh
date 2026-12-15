#!/usr/bin/env bash
# Smoke tests for the polyglot profiler CLI. Each case runs the wrapper from a
# scratch directory (the sandbox root); POLYGLOT_WORK is a separate private dir.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"

missing=""
for tool in python3 node rustc bash; do
    command -v "$tool" >/dev/null || missing="$missing $tool"
done
python3 -c 'import numpy' >/dev/null 2>&1 || missing="$missing numpy"
if [ -n "$missing" ]; then
    echo "polyglot: skipped (missing:$missing)"
    exit 0
fi
CLI="$HERE/run.sh"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/polyglot-cli-test.XXXXXX")"
POLYGLOT_WORK="$(mktemp -d "${TMPDIR:-/tmp}/polyglot-cli-work.XXXXXX")"
export POLYGLOT_WORK
trap 'rm -rf "$WORK" "$POLYGLOT_WORK"' EXIT
cp "$HERE"/fixtures/*.csv "$WORK/"
cd "$WORK"

failed=0
ok() { echo "ok   $*"; }
bad() {
    echo "FAIL $*"
    failed=1
}

out=""
status=0
run() {
    out=$("$@" 2>&1)
    status=$?
}

# A clean table: four rows (one quoted name with a comma), two numeric columns.
run "$CLI" clean.csv
if [ "$status" -eq 0 ] &&
    [[ $out == *"| score | 4 | 8.625 |"* ]] &&
    [[ $out == *"| age | 4 | 39.750 |"* ]] &&
    [[ $out == *"rows audited: 4"* ]] &&
    [[ $out == *"digest: "* ]]; then
    ok "clean profile has numpy stats, rust row count and a digest"
else
    bad "clean profile: exit $status"
    printf '%s\n' "$out"
fi

digest1=$(printf '%s\n' "$out" | sed -n 's/^digest: //p')
run "$CLI" clean.csv
digest2=$(printf '%s\n' "$out" | sed -n 's/^digest: //p')
if [ "$status" -eq 0 ] && [ -n "$digest1" ] && [ "$digest1" = "$digest2" ]; then
    ok "digest is stable across runs ($digest1)"
else
    bad "digest changed: '$digest1' vs '$digest2'"
fi

# --json prints exactly the text the digest is computed over.
run "$CLI" --json clean.csv
json=$out
if [ "$status" -eq 0 ] && [[ $json == \{* ]] &&
    printf '%s' "$json" | node -e 'JSON.parse(require("fs").readFileSync(0, "utf8"))' 2>/dev/null; then
    ok "--json prints a JSON document"
else
    bad "--json: exit $status: $json"
fi
got=$(printf '%s' "$json" | sha256sum | cut -c1-16)
if [ "$got" = "$digest1" ]; then
    ok "digest matches sha256 of the --json output ($got)"
else
    bad "digest mismatch: json sha $got vs reported $digest1"
fi

# Loose numbers ("1_000") and non-finite ones (NaN, inf) are reported.
run "$CLI" messy.csv
if [ "$status" -eq 0 ] &&
    [[ $out == *"loose value"* ]] &&
    [[ $out == *"non-finite value"* ]]; then
    ok "messy numbers are flagged, run still exits 0"
else
    bad "messy numbers: exit $status"
    printf '%s\n' "$out"
fi

run "$CLI" --json messy.csv
if [ "$status" -eq 0 ] && [[ $out == *'"warnings":['* ]] && [[ $out == *"loose value"* ]]; then
    ok "--json carries the warnings"
else
    bad "--json messy: exit $status: $out"
fi

run "$CLI" --strict messy.csv
if [ "$status" -eq 1 ]; then
    ok "--strict turns warnings into exit 1"
else
    bad "--strict: exit $status, want 1"
fi

run "$CLI" text.csv
if [ "$status" -eq 1 ] && [[ $out == *"no numeric columns"* ]]; then
    ok "a table with no numbers exits 1"
else
    bad "text-only table: exit $status: $out"
fi

run "$CLI" nope.csv
if [ "$status" -eq 2 ] && [[ $out == *"no such file"* ]]; then
    ok "missing file exits 2"
else
    bad "missing file: exit $status: $out"
fi

run "$CLI"
if [ "$status" -eq 2 ] && [[ $out == *"usage:"* ]]; then
    ok "no arguments prints usage and exits 2"
else
    bad "usage: exit $status: $out"
fi

if [ "$failed" -ne 0 ]; then
    echo "polyglot-cli tests failed"
    exit 1
fi
echo "polyglot-cli tests passed"
