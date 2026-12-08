#!/usr/bin/env bash
# Live stats warning smoke (docs/98 §19).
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
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi
OUTPUT="$("$GODOT_BIN" --headless --path "$ROOT/godot" res://editor.tscn -- --warnings-smoke 2>&1)"
printf '%s\n' "$OUTPUT"
if ! grep -qE '^EDITOR_STATS_WARNINGS status=ok checks=[0-9]+ warnings=1 cleared=1$' <<<"$OUTPUT"; then
	echo "Stats warnings smoke failed: marker mismatch" >&2
	exit 1
fi
echo "EDITOR_STATS_WARNINGS_SMOKE status=ok"
