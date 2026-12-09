#!/usr/bin/env bash
# Persisted UI-scale smoke (docs/86, docs/100 Route F).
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
set +e
OUTPUT="$(timeout 60s "$GODOT_BIN" --headless --path "$ROOT/godot" res://main_menu.tscn -- --ui-scale-smoke 2>&1)"
STATUS=$?
set -e
printf '%s\n' "$OUTPUT"
if [[ $STATUS -ne 0 ]]; then
	echo "UI scale smoke failed: Godot exited $STATUS" >&2
	exit 1
fi
LINE="$(grep "MENU_UI_SCALE " <<<"$OUTPUT" | tail -1 || true)"
if [[ -z "$LINE" ]]; then
	echo "UI scale smoke failed: no marker" >&2
	exit 1
fi
if [[ ! "$LINE" =~ ^MENU_UI_SCALE\ status=ok\ checks=[0-9]+\ scale=1\ cancel=1$ ]]; then
	echo "UI scale smoke contract mismatch: $LINE" >&2
	exit 1
fi
echo "MENU_UI_SCALE_SMOKE status=ok"
