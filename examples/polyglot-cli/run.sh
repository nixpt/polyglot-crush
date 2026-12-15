#!/usr/bin/env bash
# Run the profiler: ./run.sh [--strict] <file.csv>
#
#   --polyglot            lets the @python/@javascript/@bash blocks run
#   --fs --fs-root "$PWD"  the CLI reads the file you name, relative to here
#
# POLYGLOT_ROOT (the capsule checkout) and POLYGLOT_WORK (the scratch dir the
# blocks share) are exported because @bash blocks receive no Crush variables.
#
# POLYGLOT_WORK is NOT defaulted: set it to a private directory you own
# (mode 0700, not a symlink), e.g.  export POLYGLOT_WORK="$(mktemp -d)"
# --polyglot runs the blocks as you, outside the capability model; read the
# README warning first and run this only on code you have read.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
CSV_DIR="${CSV_DIR:-$ROOT/../csv-crush/src}"
[ -f "$CSV_DIR/csv.crush" ] || { echo "run: no csv.crush under $CSV_DIR (set CSV_DIR=)" >&2; exit 1; }

export POLYGLOT_ROOT="$ROOT"
# Python 3.11+: keep the working directory off sys.path in the @python blocks.
export PYTHONSAFEPATH=1
if [ -z "${POLYGLOT_WORK:-}" ]; then
    echo "run: POLYGLOT_WORK is not set. Create a private directory and export it:" >&2
    echo '       export POLYGLOT_WORK="$(mktemp -d)"   # mktemp -d makes it mode 0700' >&2
    exit 2
fi
export POLYGLOT_WORK

exec "${CRUSH:-crush}" run -L "$ROOT/src" -L "$CSV_DIR" \
    --polyglot --fs --fs-root "$PWD" "$HERE/main.crush" -- "$@"
