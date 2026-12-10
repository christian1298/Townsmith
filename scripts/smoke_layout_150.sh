#!/usr/bin/env bash
# 150% UI scale main-menu layout contract (docs/101).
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
OUTPUT="$(timeout 60s "$GODOT_BIN" --headless --path "$ROOT/godot" res://main_menu.tscn -- --ui-scale-layout-smoke 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"
if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "150% layout smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
LINE="$(grep "LAYOUT_150 " <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^LAYOUT_150\ status=ok\ checks=[0-9]+\ en=ok\ de=ok\ scale=1\.5$ ]]; then
	echo "150% layout contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
echo "LAYOUT_150_SMOKE status=ok"
