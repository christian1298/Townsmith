#!/usr/bin/env bash
# m0-smoke
# Headless smoke for the unchanged-world autosave skip (docs/94 §32).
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
if [[ ! -d "$ROOT/godot/.godot" ]]; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi
OUTPUT="$("$GODOT_BIN" --headless --path "$ROOT/godot" res://world_placement.tscn -- --autosave-dirty-smoke 2>&1)"
printf '%s\n' "$OUTPUT"
if ! grep -qE '^AUTOSAVE_DIRTY status=ok checks=[0-9]+ skipped=1 saved=1$' <<<"$OUTPUT"; then
	echo "Autosave dirty smoke failed: marker mismatch" >&2
	exit 1
fi
echo "AUTOSAVE_DIRTY_SMOKE status=ok"
