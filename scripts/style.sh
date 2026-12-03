#!/usr/bin/env bash
# Style gate for polyglot.crush, run through polish (../polish by default).
#
#   ./scripts/style.sh            # check
#   ./scripts/style.sh --fix      # rewrite the files with polish fmt
#
# Guest code inside @python/@javascript/@bash blocks is opaque to polish, so
# only the Crush sources are formatted and linted; the example CLI is formatted
# but not linted, like the other libraries' examples.
set -uo pipefail
cd "$(dirname "$0")/.."

POLISH_DIR="${POLISH_DIR:-../polish}"
POLISH="$POLISH_DIR/scripts/polish"
if [ ! -x "$POLISH" ]; then
    echo "style: no polish at $POLISH_DIR (set POLISH_DIR=)" >&2
    exit 1
fi

files=$(ls src/*.crush tests/*.crush)

if [ "${1:-}" = "--fix" ]; then
    # shellcheck disable=SC2086
    "$POLISH" fmt $files
    echo "style: formatted"
    exit 0
fi

status=0

# `fmt --diff` is `fmt --check` that also prints the patch it would apply.
# shellcheck disable=SC2086
"$POLISH" fmt --diff $files || status=1

examples=()
while IFS= read -r file; do examples+=("$file"); done < <(find examples -name '*.crush' 2>/dev/null | sort)
if [ ${#examples[@]} -gt 0 ]; then
    "$POLISH" fmt --diff "${examples[@]}" || status=1
fi

# shellcheck disable=SC2086
findings=$("$POLISH" lint $files 2>&1) || true
codes=$(printf '%s\n' "$findings" | grep -o 'P-[A-Z-]*' | sort -u || true)
if [ -n "$codes" ]; then
    printf '%s\n' "$findings"
    echo "style: lint findings: $codes" >&2
    status=1
elif [ "$status" -eq 0 ]; then
    echo "style: polish clean"
else
    echo "style: formatting differs; apply the patch above with scripts/style.sh --fix"
fi

exit "$status"
