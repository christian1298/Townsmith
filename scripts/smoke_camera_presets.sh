#!/usr/bin/env bash
# m0-smoke
# Headless camera-view preset contract (docs/102 §2, docs/100 F-4k).
#
# Runs the real world scene in a private user directory with a fixed 60 fps
# clock, saves four distinct Mayor-camera poses, reloads them from
# `world_settings.cfg`, recalls each one with easing, and proves the empty,
# Reduced-motion, and pad-only paths:
#
#   CAMERA_PRESETS status=ok checks=<n> save=1 recall=1 empty=1 persist=1 pad=1 instant=1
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

# Godot 4.7 can abort the first headless import in a clean worktree.
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

set +e
OUTPUT="$(timeout 120s "$GODOT_BIN" --headless --fixed-fps 60 --path "$ROOT/godot" \
	-s res://camera_presets_smoke.gd -- --camera-presets-smoke 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Camera presets smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

LINE="$(grep '^CAMERA_PRESETS status=' <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^CAMERA_PRESETS\ status=ok\ checks=[0-9]+\ save=1\ recall=1\ empty=1\ persist=1\ pad=1\ instant=1$ ]]; then
	echo "Camera presets contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
echo "CAMERA_PRESETS_SMOKE status=ok"
