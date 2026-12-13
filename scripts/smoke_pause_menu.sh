#!/usr/bin/env bash
# m0-smoke
# Headless smoke for the in-game Esc pause menu (docs/94).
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
OUTPUT="$("$GODOT_BIN" --headless --path "$ROOT/godot" res://world_placement.tscn -- --pause-smoke 2>&1)"
printf '%s\n' "$OUTPUT"
if ! grep -qE '^PAUSE_MENU status=ok checks=[0-9]+ a11y=1 focus=1 pad=1$' <<<"$OUTPUT"; then
	echo "Pause menu smoke failed: PAUSE_MENU marker mismatch" >&2
	exit 1
fi
if ! grep -qE '^PAUSE_MENU_SETTINGS status=ok checks=[0-9]+$' <<<"$OUTPUT"; then
	echo "Pause menu smoke failed: PAUSE_MENU_SETTINGS marker mismatch" >&2
	exit 1
fi
if ! grep -qE '^PAUSE_NEW_CITY status=ok checks=[0-9]+ button=1 cancel=1 confirm=1 focus=1 i18n=1$' <<<"$OUTPUT"; then
	echo "Pause menu smoke failed: PAUSE_NEW_CITY marker mismatch" >&2
	exit 1
fi
echo "PAUSE_MENU_SMOKE status=ok"
