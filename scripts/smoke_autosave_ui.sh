#!/usr/bin/env bash
# m0-smoke
# Headless smoke for the M0 autosave indicator and retry path (docs/94).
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
OUTPUT="$("$GODOT_BIN" --headless --path "$ROOT/godot" res://world_placement.tscn -- --autosave-ui-smoke 2>&1)"
printf '%s\n' "$OUTPUT"
if ! grep -qE '^AUTOSAVE_UI status=ok checks=[0-9]+ retry=ok$' <<<"$OUTPUT"; then
	echo "Autosave UI smoke failed: marker mismatch" >&2
	exit 1
fi
echo "AUTOSAVE_UI_SMOKE status=ok"
