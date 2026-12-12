#!/usr/bin/env bash
# Grid snap toggle smoke (docs/98 §12).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"
if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN" >&2
	exit 2
fi
if [[ ! -f "$ROOT/godot/bin/libtownsmith_core.so" ]]; then
	"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
fi
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi
set +e
OUTPUT="$(timeout 120s "$GODOT_BIN" --headless --path "$ROOT/godot" res://editor.tscn -- --grid-snap-smoke 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT" | tail -20
if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Grid snap smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
LINE="$(grep "GRID_SNAP " <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^GRID_SNAP\ status=ok\ checks=[0-9]+\ snap=1\ off=1\ persist=1$ ]]; then
	echo "Grid snap contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
echo "GRID_SNAP_SMOKE status=ok"
