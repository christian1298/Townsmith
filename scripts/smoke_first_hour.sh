#!/usr/bin/env bash
# Headless guided first-hour contract (docs/94, docs/100).
#
# Drives the real world scene: a bridge road, a real Cottage blueprint
# selection and placement, the construction tick to completion, a second hut,
# and the household tick that moves five residents in.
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
if [[ ! -d "$ROOT/godot/.godot" ]]; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

XDG_DATA_HOME="$(mktemp -d)"
trap 'rm -rf "$XDG_DATA_HOME"' EXIT

set +e
OUTPUT="$(XDG_DATA_HOME="$XDG_DATA_HOME" timeout 120s \
	"$GODOT_BIN" --headless --path "$ROOT/godot" res://world_placement.tscn \
	-- --first-hour-smoke 2>&1)"
GODOT_STATUS=$?
set -e

printf '%s\n' "$OUTPUT" | tail -30

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "First-hour smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

LINE="$(grep "FIRST_HOUR " <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^FIRST_HOUR\ status=ok\ checks=[0-9]+\ steps=5\ road=1\ hut=1\ commit=1\ finish=1\ residents=1\ skip=1\ pad=1$ ]]; then
	echo "First-hour contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi

echo "FIRST_HOUR_SMOKE status=ok"
