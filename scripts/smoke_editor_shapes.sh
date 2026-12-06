#!/usr/bin/env bash
# Line, box, and mirror smoke (docs/98).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"
if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi
if [[ ! -f "$ROOT/godot/bin/libtownsmith_core.so" ]]; then
	"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
fi
OUTPUT="$("$GODOT_BIN" --headless --path "$ROOT/godot" res://editor.tscn -- --shapes-smoke 2>&1)"
printf '%s\n' "$OUTPUT"
if ! grep -qE '^EDITOR_SHAPES status=ok checks=[0-9]+ line=1 box=1 mirror=1$' <<<"$OUTPUT"; then
	echo "Shapes smoke failed: marker mismatch" >&2
	exit 1
fi
echo "EDITOR_SHAPES_SMOKE status=ok"
