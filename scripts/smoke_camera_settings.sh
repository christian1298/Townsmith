#!/usr/bin/env bash
# Camera settings smoke (docs/86, docs/102, docs/100 B-25).
#
# Two contracts:
#   MENU_CAMERA       sensitivity + invert rows (existing)
#   CAMERA_SETTINGS   edge scroll + zoom to cursor, defaults off, dead zone,
#                     modal blocking, persistence, menu rows/a11y/focus, EN/DE
#   SETTINGS_ROWS     the same rows in the main-menu Save/Cancel/Reset overlay
#                     and the pause menu (pad/key toggle, live apply, persist)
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
OUTPUT="$(timeout 60s "$GODOT_BIN" --headless --path "$ROOT/godot" res://main_menu.tscn -- --camera-settings-smoke 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"
if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Camera settings smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
LINE="$(grep "MENU_CAMERA " <<<"$OUTPUT" | tail -1 || true)"
if [[ -z "$LINE" ]]; then
	echo "Camera settings smoke failed: no marker" >&2
	exit 1
fi
if [[ ! "$LINE" =~ ^MENU_CAMERA\ status=ok\ checks=[0-9]+\ sensitivity=1\ invert=1\ cancel=1$ ]]; then
	echo "Camera settings contract mismatch: $LINE" >&2
	exit 1
fi

# Second contract: edge scroll and zoom to cursor. Runs the camera + settings
# scene under an isolated profile and pins every documented behaviour.
set +e
OUTPUT2="$(timeout 90s "$GODOT_BIN" --headless --path "$ROOT/godot" \
	res://camera_settings_smoke.tscn -- --profile camera_settings_smoke 2>&1)"
GODOT_STATUS2=$?
set -e
printf '%s\n' "$OUTPUT2"
if [[ $GODOT_STATUS2 -ne 0 ]]; then
	echo "Camera settings smoke failed: Godot exited with status $GODOT_STATUS2" >&2
	exit 1
fi
LINE2="$(grep '^CAMERA_SETTINGS ' <<<"$OUTPUT2" | tail -1 || true)"
if [[ -z "$LINE2" ]]; then
	echo "Camera settings smoke failed: no CAMERA_SETTINGS marker" >&2
	exit 1
fi
CONTRACT2='^CAMERA_SETTINGS status=ok checks=[0-9]+ edge=1 zoom=1 deadzone=1 persist=1 menu=1 i18n=1$'
if [[ ! "$LINE2" =~ $CONTRACT2 ]]; then
	echo "Camera settings contract mismatch: $LINE2" >&2
	exit 1
fi
if grep -q '^CAMERA_SETTINGS_FAIL ' <<<"$OUTPUT2"; then
	echo "Camera settings smoke failed: a check reported a failure" >&2
	exit 1
fi
if ! grep -q '^CAMERA_SETTINGS_SMOKE status=ok$' <<<"$OUTPUT2"; then
	echo "Camera settings smoke failed: no CAMERA_SETTINGS_SMOKE marker" >&2
	exit 1
fi
LINE3="$(grep '^SETTINGS_ROWS ' <<<"$OUTPUT2" | tail -1 || true)"
if [[ -z "$LINE3" ]]; then
	echo "Camera settings smoke failed: no SETTINGS_ROWS marker" >&2
	exit 1
fi
CONTRACT3='^SETTINGS_ROWS status=ok checks=[0-9]+ rows=1 live=1 persist=1 cancel=1 reset=1 pad=1 i18n=1 pause=1$'
if [[ ! "$LINE3" =~ $CONTRACT3 ]]; then
	echo "Camera settings contract mismatch: $LINE3" >&2
	exit 1
fi
echo "$LINE2"
echo "$LINE3"
echo "MENU_CAMERA_SMOKE status=ok"
echo "CAMERA_SETTINGS_SMOKE status=ok"
