#!/usr/bin/env bash
# Reduced-motion UI transition contract (docs/102, docs/101).
#
# Runs the dedicated headless contract with a fixed 60 fps clock so a 120 ms
# transition is a deterministic frame count:
#
#   REDUCED_MOTION_UI status=ok checks=<n> pause=1 dialog=1 campaign=1 instant=1 focus=1
#
# It proves three real surfaces (pause open/close, the pause restart
# confirmation dialog, and the campaign panel reveal) are instant with Reduced
# motion on, still animate with it off, claim focus immediately, and cancel to
# a clean alpha.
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
OUTPUT="$(timeout 60s "$GODOT_BIN" --headless --fixed-fps 60 --path "$ROOT/godot" res://reduced_motion_ui_smoke.tscn 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"
if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Reduced motion UI smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
LINE="$(grep "REDUCED_MOTION_UI " <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^REDUCED_MOTION_UI\ status=ok\ checks=[0-9]+\ pause=1\ dialog=1\ campaign=1\ instant=1\ focus=1$ ]]; then
	echo "Reduced motion UI contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
echo "REDUCED_MOTION_UI_SMOKE status=ok"
