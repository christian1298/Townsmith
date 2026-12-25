#!/usr/bin/env bash
# District and settlement filters in the read-only Locate building modal,
# combined with query, kind, age, and sort.
#
# Builds the debug GDExtension, imports once with the usual clean-worktree
# retry, and runs `godot/locate_district_filter_smoke.tscn` headless under a
# temp XDG_DATA_HOME so no save/profile data touches the developer profile.
# Requires:
#   LOCATE_DISTRICT_FILTER status=ok checks=<n> district=1 settlement=1 combo=1 sort=1 missing=1 nomatch=1 focus=1 pad=1 i18n=1 readonly=1
#   LOCATE_DISTRICT_FILTER_SMOKE status=ok
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

echo "Building debug GDExtension..."
"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null

# Godot 4.7 can abort the first headless import in a clean worktree. Retry
# once; a real failure still fails.
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

SMOKE_DIR="$(mktemp -d)"
trap 'rm -rf "$SMOKE_DIR"' EXIT
export XDG_DATA_HOME="$SMOKE_DIR/xdg"
mkdir -p "$XDG_DATA_HOME"

set +e
OUTPUT="$(timeout 180s "$GODOT_BIN" --headless --path "$ROOT/godot" \
	res://locate_district_filter_smoke.tscn 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Locate district filter smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

LINE="$(grep '^LOCATE_DISTRICT_FILTER status=' <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^LOCATE_DISTRICT_FILTER\ status=ok\ checks=[0-9]+\ district=1\ settlement=1\ combo=1\ sort=1\ missing=1\ nomatch=1\ focus=1\ pad=1\ i18n=1\ readonly=1$ ]]; then
	echo "Locate district filter smoke contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi

SMOKE_LINE="$(grep '^LOCATE_DISTRICT_FILTER_SMOKE status=' <<<"$OUTPUT" | tail -1 || true)"
if [[ "$SMOKE_LINE" != "LOCATE_DISTRICT_FILTER_SMOKE status=ok" ]]; then
	echo "Locate district filter smoke marker mismatch: ${SMOKE_LINE:-no marker}" >&2
	exit 1
fi

echo "LOCATE_DISTRICT_FILTER_SMOKE OK"
