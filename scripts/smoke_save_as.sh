#!/usr/bin/env bash
# m0-smoke
# Headless contract for the in-game Save As dialog (docs/97).
#
# Proves, against an isolated `user://world_save_as_smoke/` campaign root:
#   - an empty slot writes the save, name sidecar, population/day sidecar, and
#     a PNG thumbnail;
#   - an occupied slot is refused until the overwrite confirmation is accepted;
#   - Cancel and Escape write nothing and leave every file untouched;
#   - focus returns to the Save As row after every close;
#   - a pad-only sequence can complete a save.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"
if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi
if [[ ! -f "$ROOT/godot/bin/libtownsmith_core.so" ]]; then
	echo "GDExtension library missing; building debug..."
	"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
fi
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

set +e
OUTPUT="$(timeout 120s "$GODOT_BIN" --headless --path "$ROOT/godot" res://world_placement.tscn -- --save-as-smoke 2>&1)"
STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $STATUS -ne 0 ]]; then
	echo "Save As smoke failed: Godot exited with status $STATUS" >&2
	exit 1
fi
if ! grep -qE '^SAVE_AS status=ok checks=[0-9]+ empty=1 occupied=1 confirm=1 cancel=1 focus=1$' <<<"$OUTPUT"; then
	echo "Save As smoke failed: SAVE_AS marker mismatch" >&2
	exit 1
fi
echo "SAVE_AS_SMOKE status=ok"
