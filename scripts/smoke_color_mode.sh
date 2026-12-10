#!/usr/bin/env bash
# Colorblind / high-contrast mode smoke (docs/102, docs/86).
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
OUTPUT="$(timeout 60s "$GODOT_BIN" --headless --path "$ROOT/godot" res://main_menu.tscn -- --color-mode-smoke 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"
if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Color mode smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
LINE="$(grep "MENU_COLOR_MODE " <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^MENU_COLOR_MODE\ status=ok\ checks=[0-9]+\ mode=1\ cancel=1$ ]]; then
	echo "Color mode contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
echo "MENU_COLOR_MODE_SMOKE status=ok"
