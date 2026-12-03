#!/usr/bin/env bash
# Run the profiler: ./run.sh [--strict] <file.csv>
#
#   --polyglot            lets the @python/@javascript/@bash blocks run
#   --fs --fs-root "$PWD"  the CLI reads the file you name, relative to here
#
# POLYGLOT_ROOT (the capsule checkout) and POLYGLOT_WORK (the scratch dir the
# blocks share) are exported because @bash blocks receive no Crush variables.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
CSV_DIR="${CSV_DIR:-$ROOT/../csv-crush/src}"
[ -f "$CSV_DIR/csv.crush" ] || { echo "run: no csv.crush under $CSV_DIR (set CSV_DIR=)" >&2; exit 1; }

export POLYGLOT_ROOT="$ROOT"
export POLYGLOT_WORK="${POLYGLOT_WORK:-$PWD/.polyglot}"
mkdir -p "$POLYGLOT_WORK"

exec "${CRUSH:-crush}" run -L "$ROOT/src" -L "$CSV_DIR" \
    --polyglot --fs --fs-root "$PWD" "$HERE/main.crush" -- "$@"
