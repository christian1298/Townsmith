#!/usr/bin/env bash
# Reduced-motion accessibility smoke (docs/102, docs/86).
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
OUTPUT="$(timeout 60s "$GODOT_BIN" --headless --path "$ROOT/godot" res://main_menu.tscn -- --reduced-motion-smoke 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"
if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Reduced motion smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
LINE="$(grep "MENU_REDUCED_MOTION " <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^MENU_REDUCED_MOTION\ status=ok\ checks=[0-9]+\ motion=1\ cancel=1$ ]]; then
	echo "Reduced motion contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
echo "MENU_REDUCED_MOTION_SMOKE status=ok"
