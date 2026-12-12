#!/usr/bin/env bash
# Movement key scheme smoke (docs/86, docs/102).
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
OUTPUT="$(timeout 60s "$GODOT_BIN" --headless --path "$ROOT/godot" res://main_menu.tscn -- --keybinds-smoke 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"
if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Keybinds smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
LINE="$(grep "MENU_KEYBINDS " <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^MENU_KEYBINDS\ status=ok\ checks=[0-9]+\ scheme=1\ cancel=1$ ]]; then
	echo "Keybinds contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
set +e
CAPTURE_OUTPUT="$(timeout 60s "$GODOT_BIN" --headless --path "$ROOT/godot" res://main_menu.tscn -- --key-capture-smoke 2>&1)"
CAPTURE_STATUS=$?
set -e
printf '%s\n' "$CAPTURE_OUTPUT"
if [[ $CAPTURE_STATUS -ne 0 ]]; then
	echo "Key capture smoke failed: Godot exited with status $CAPTURE_STATUS" >&2
	exit 1
fi
CAPTURE_LINE="$(grep "MENU_KEYCAPTURE " <<<"$CAPTURE_OUTPUT" | tail -1 || true)"
if [[ ! "$CAPTURE_LINE" =~ ^MENU_KEYCAPTURE\ status=ok\ checks=[0-9]+\ captured=1\ conflict=1\ cancel=1$ ]]; then
	echo "Key capture contract mismatch: ${CAPTURE_LINE:-no marker}" >&2
	exit 1
fi
echo "MENU_KEYBINDS_SMOKE status=ok"
