#!/usr/bin/env bash
# Read-only Locate building search modal contract (Ctrl+F / Locate HUD button;
# docs/100 B-137, docs/101, docs/102).
#
# Builds the debug GDExtension, imports once with the usual clean-worktree
# retry, and runs `godot/locate_building_smoke.tscn` headless under a temp
# XDG_DATA_HOME so no save/profile data touches the developer profile.
# Requires:
#   LOCATE_BUILDING status=ok checks=<n> open=1 search=1 filter=1 order=1 jump=1 empty=1 pad=1 readonly=1 i18n=1
#   LOCATE_FILTER status=ok checks=<n> kind=1 category=1 age=1 combined=1 empty=1 clear=1 focus=1 pad=1 i18n=1
#   LOCATE_BUILDING_SMOKE OK
#   LOCATE_FILTER_SMOKE OK
#
# Checks cover the synthetic 40-row fixture (duplicate names, all kinds,
# districts, settlements, rotations, deterministic ages including missing and
# malformed metadata, sorted/capped rows, overflow), search by
# name/blueprint id/kind/district/settlement/id in EN/DE, kind/category and age
# filter chips combined with text search, All/Clear filters and honest empty
# states, empty/missing store states, keyboard/pad/mouse navigation and close
# focus return, real world jump anchors and reduced-motion instant camera
# focus, photo-mode hide/block, pseudo-locale a11y bounds (<=120 chars), and
# unchanged store checksums/save.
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
	res://locate_building_smoke.tscn 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Locate building smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

LINE="$(grep '^LOCATE_BUILDING status=' <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^LOCATE_BUILDING\ status=ok\ checks=[0-9]+\ open=1\ search=1\ filter=1\ order=1\ jump=1\ empty=1\ pad=1\ readonly=1\ i18n=1$ ]]; then
	echo "Locate building smoke contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi

FILTER_LINE="$(grep '^LOCATE_FILTER status=' <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$FILTER_LINE" =~ ^LOCATE_FILTER\ status=ok\ checks=[0-9]+\ kind=1\ category=1\ age=1\ combined=1\ empty=1\ clear=1\ focus=1\ pad=1\ i18n=1$ ]]; then
	echo "Locate filter smoke contract mismatch: ${FILTER_LINE:-no marker}" >&2
	exit 1
fi

echo "LOCATE_BUILDING_SMOKE OK"
echo "LOCATE_FILTER_SMOKE OK"
