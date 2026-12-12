#!/usr/bin/env bash
# Headless contract for the pause menu's read-only controls reference
# (docs/100 F-3c, docs/102 §2.2).
#
# Runs with a fixed 60 fps clock so the Reduced-motion "instant" assertion is
# deterministic and prints exactly:
#
#   CONTROLS_OVERLAY status=ok checks=<n> actions=<n> rebind=1 groups=<n> pad=1 scroll=1 focus=1
#
# Every rebindable action appears with its live key, a simulated rebind changes
# the row, the camera/build/time/UI groups render, pad labels appear only with a
# pad, the wheel/arrow keys clamp at both ends, and Esc/B restore the Controls
# row without changing the pause state.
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
OUTPUT="$(timeout 60s "$GODOT_BIN" --headless --fixed-fps 60 --path "$ROOT/godot" res://controls_overlay_smoke.tscn 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Controls overlay smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
LINE="$(grep "CONTROLS_OVERLAY " <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^CONTROLS_OVERLAY\ status=ok\ checks=[0-9]+\ actions=[0-9]+\ rebind=1\ groups=[0-9]+\ pad=1\ scroll=1\ focus=1$ ]]; then
	echo "Controls overlay contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
echo "CONTROLS_OVERLAY_SMOKE status=ok"
