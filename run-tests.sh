#!/usr/bin/env bash
# Runs the crush-test suite. Polyglot is off by default, so pass --polyglot;
# POLYGLOT_ROOT/POLYGLOT_WORK are the handshake the Rust step needs.
set -uo pipefail
cd "$(dirname "$0")"

missing=""
for tool in python3 node rustc bash; do
    command -v "$tool" >/dev/null || missing="$missing $tool"
done
python3 -c 'import numpy' >/dev/null 2>&1 || missing="$missing numpy"
if [ -n "$missing" ]; then
    echo "polyglot: skipped (missing:$missing)"
    exit 0
fi

CRUSH_TEST_DIR="${CRUSH_TEST_DIR:-../crush-test/src}"
CSV_DIR="${CSV_DIR:-../csv-crush/src}"
[ -f "$CRUSH_TEST_DIR/crush_test.crush" ] || {
    echo "run-tests: no crush_test.crush under $CRUSH_TEST_DIR (set CRUSH_TEST_DIR=)" >&2
    exit 1
}
[ -f "$CSV_DIR/csv.crush" ] || {
    echo "run-tests: no csv.crush under $CSV_DIR (set CSV_DIR=)" >&2
    exit 1
}

export POLYGLOT_ROOT="$PWD"
export PYTHONSAFEPATH=1
# A fresh private directory (mktemp -d is mode 0700), removed on exit.
POLYGLOT_WORK="$(mktemp -d "${TMPDIR:-/tmp}/polyglot-tests.XXXXXX")"
export POLYGLOT_WORK
trap 'rm -rf "$POLYGLOT_WORK"' EXIT

if ! output=$(crush run -L src -L "$CRUSH_TEST_DIR" -L "$CSV_DIR" \
    --polyglot --max-steps "${TEST_MAX_STEPS:-50000000}" \
    tests/test_polyglot.crush 2>&1); then
    printf '%s\n' "$output"
    exit 1
fi
printf '%s\n' "$output"

# Refusal tests: unsafe POLYGLOT_WORK / POLYGLOT_ROOT, planted helpers, shadow modules.
CSV_DIR="$CSV_DIR" ./tests/negative.sh
