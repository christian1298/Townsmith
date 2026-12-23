#!/usr/bin/env bash
# Headless contract for the pause menu's quit-to-main-menu confirmation
# (docs/97 Wave 78, docs/100 E-4c, docs/102 §4).
#
# Runs with a fixed 60 fps clock so the Reduced-motion "instant" assertion is
# deterministic and prints exactly:
#
#   QUIT_CONFIRM status=ok checks=<n> cancel=1 confirm=1 dirty=1 focus=1 pad=1 instant=1
#
# Cancel returns focus to the Main Menu row and never calls the callback;
# confirm calls it exactly once and unpauses; a dirty world names the unsaved
# loss; Escape and pad-only cancel work; Reduced motion settles in one frame.
# The run must also exit without ObjectDB leak warnings: transient sound-cue
# playback is released on tree exit.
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
OUTPUT="$(timeout 60s "$GODOT_BIN" --headless --fixed-fps 60 --path "$ROOT/godot" res://quit_confirm_smoke.tscn 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Quit confirm smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
LINE="$(grep "QUIT_CONFIRM " <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^QUIT_CONFIRM\ status=ok\ checks=[0-9]+\ cancel=1\ confirm=1\ dirty=1\ focus=1\ pad=1\ instant=1$ ]]; then
	echo "Quit confirm contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
# Sound cues are transient: the scene must shut down without leaked
# AudioStreamPlayback/AudioStream objects in the ObjectDB report.
if grep -q 'ObjectDB instances were leaked' <<<"$OUTPUT"; then
	echo "Quit confirm smoke failed: ObjectDB instances leaked at exit" >&2
	exit 1
fi
echo "QUIT_CONFIRM_SMOKE status=ok"
