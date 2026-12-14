#!/usr/bin/env bash
# Screen-reader toast announcement contract (docs/100, docs/101, docs/102).
#
# Boots the real world scene and drives the real toast sink, live region,
# queue, and pause overlay, then the real main menu Accessibility row:
#
#   TOAST_A11Y status=ok checks=<n> polite=1 assertive=1 queue=1 dedupe=1 hidden=1 toggle=1 bench=1
#   A11Y_VERBOSITY status=ok checks=<n> minimal=1 normal=1 verbose=1 persist=1 off=1 pad=1 i18n=1
#
# It proves severity mapping (polite info, assertive error), queued delivery
# without drops or interruption, the 2 s dedupe while history keeps counting,
# a hidden non-interactive live region, the persisted off/polite/assertive
# toggle, no double-announce when Notifications opens, and an unchanged
# deterministic render checksum across two runs.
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
OUTPUT="$(timeout 180s "$GODOT_BIN" --headless --path "$ROOT/godot" res://toast_a11y_smoke.tscn 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"
if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Toast a11y smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
LINE="$(grep "TOAST_A11Y " <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^TOAST_A11Y\ status=ok\ checks=[0-9]+\ polite=1\ assertive=1\ queue=1\ dedupe=1\ hidden=1\ toggle=1\ bench=1$ ]]; then
	echo "Toast a11y contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
VERBOSITY_LINE="$(grep "A11Y_VERBOSITY " <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$VERBOSITY_LINE" =~ ^A11Y_VERBOSITY\ status=ok\ checks=[0-9]+\ minimal=1\ normal=1\ verbose=1\ persist=1\ off=1\ pad=1\ i18n=1$ ]]; then
	echo "Verbosity contract mismatch: ${VERBOSITY_LINE:-no marker}" >&2
	exit 1
fi
echo "TOAST_A11Y_SMOKE status=ok"
echo "A11Y_VERBOSITY_SMOKE status=ok"
