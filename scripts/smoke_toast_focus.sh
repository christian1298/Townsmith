#!/usr/bin/env bash
# Notification camera-focus contract (docs/100, docs/101, docs/102).
#
# Boots the real world scene headless and drives the real campaign toast sink,
# the real pause overlay, and the real Mayor-camera easing path:
#
#   TOAST_FOCUS status=ok checks=<n> target=1 noTarget=1 camera=1 pad=1 restore=1 persist=1 instant=1
#
# It proves an anchored notification eases the camera onto its recorded cell,
# a row without an anchor does nothing, the pad can move and activate the row,
# gameplay focus returns after the fly-to, a serialized/restored history still
# focuses the same cell, and Reduced motion snaps instead of easing.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"
if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi
if [[ ! -f "$ROOT/godot/bin/libtownsmith_core.so" ]]; then
	echo "GDExtension library missing; building debug..." >&2
	"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
fi
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi
set +e
OUTPUT="$(timeout 180s "$GODOT_BIN" --headless --path "$ROOT/godot" res://toast_focus_smoke.tscn 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"
if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Toast focus smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
LINE="$(grep '^TOAST_FOCUS status=' <<<"$OUTPUT" | tail -1 || true)"
CONTRACT='^TOAST_FOCUS status=ok checks=[0-9]+ target=1 noTarget=1 camera=1 pad=1 restore=1 persist=1 instant=1$'
if [[ ! "$LINE" =~ $CONTRACT ]]; then
	echo "Toast focus contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
echo "TOAST_FOCUS_SMOKE status=ok"
