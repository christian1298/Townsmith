#!/usr/bin/env bash
# Main-menu display settings smoke (docs/86).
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
TMP_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMP_ROOT"' EXIT
set +e
OUTPUT="$(XDG_DATA_HOME="$TMP_ROOT" timeout 90s "$GODOT_BIN" --headless \
	--path "$ROOT/godot" res://main_menu.tscn -- --vsync-smoke 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"
if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "VSync settings smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
LINE="$(grep "MENU_VSYNC " <<<"$OUTPUT" | tail -1 || true)"
if [[ -z "$LINE" ]]; then
	echo "VSync settings smoke failed: no marker" >&2
	exit 1
fi
if [[ ! "$LINE" =~ ^MENU_VSYNC\ status=ok\ checks=[0-9]+\ vsync=1\ cap=1\ cancel=1$ ]]; then
	echo "VSync settings smoke contract mismatch: $LINE" >&2
	exit 1
fi
echo "MENU_VSYNC_SMOKE status=ok"
