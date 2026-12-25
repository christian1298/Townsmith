#!/usr/bin/env bash
# Headless post-build first-hour contract (docs/94, docs/100).
#
# Drives the real world scene: a bridge road, a real Cottage and Workshop
# placement, the construction/household tick, the real water+power and school
# shortcuts, and the dashboard treasury block, then checks per-slot
# persistence, Reset, EN/DE copy, live-region labels, and pad focus.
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
	-- --first-hour-service-smoke 2>&1)"
GODOT_STATUS=$?
set -e

printf '%s\n' "$OUTPUT" | tail -30

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "First-hour service smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

LINE="$(grep "FIRST_HOUR_SERVICE " <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^FIRST_HOUR_SERVICE\ status=ok\ checks=[0-9]+\ steps=[0-9]+\ water=1\ service=1\ budget=1\ persist=1\ reset=1\ pad=1$ ]]; then
	echo "First-hour service contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi

echo "FIRST_HOUR_SERVICE_SMOKE status=ok"
