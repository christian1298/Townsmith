#!/usr/bin/env bash
# Notification history centre contract (docs/100, docs/101, docs/102).
#
# Boots the real world scene headless and drives the real campaign toast sink
# plus the real pause overlay:
#
#   TOAST_CENTER status=ok checks=<n> history=1 dedupe=1 clear=1 focus=1 pad=1 instant=1 reset=1
#
# It proves a toast lands in the bounded history, a same-second duplicate
# collapses with a count, the cap keeps the newest 50, Clear all empties it,
# focus returns to the invoking row, the pad ring works, Reduced motion opens
# the panel instantly, and the load/new-city hooks reset the history.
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
OUTPUT="$(timeout 120s "$GODOT_BIN" --headless --path "$ROOT/godot" res://toast_center_smoke.tscn 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"
if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Toast center smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
LINE="$(grep "TOAST_CENTER " <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^TOAST_CENTER\ status=ok\ checks=[0-9]+\ history=1\ dedupe=1\ clear=1\ focus=1\ pad=1\ instant=1\ reset=1$ ]]; then
	echo "Toast center contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
echo "TOAST_CENTER_SMOKE status=ok"
