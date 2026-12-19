#!/usr/bin/env bash
# Headless selectable road draw width contract (docs/46, docs/57).
#
# Boots the real world scene and drives the road tool + bridge: default 8 m,
# keyboard `-`/`=` +/- pad RB/R3 steps across integer widths 2..=24, bounds
# clamp/refuse deterministically, preview geometry/quote/cells rebuild on
# width changes, commit persists width (two-way/tiered and one-way/paved) with
# exact undo refund, invalid widths refuse through UI and bridge, load/reload
# resets tool width to 8 without changing save bytes, focused controls restore
# focus and refuse photo/pause edits, and EN/DE keys stay within the pseudo
# bound. The scene prints one marker:
#
#   ROAD_WIDTH status=ok checks=<n> default=8 min=2 max=24 adjust=1 preview=1 commit=1 refuse=1 reset=1 pad=1 i18n=1
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null

if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

XDG_DATA_HOME="$(mktemp -d)"
trap 'rm -rf "$XDG_DATA_HOME"' EXIT

set +e
OUTPUT="$(XDG_DATA_HOME="$XDG_DATA_HOME" timeout 300s \
	"$GODOT_BIN" --headless --path "$ROOT/godot" res://road_width_smoke.tscn 2>&1)"
GODOT_STATUS=$?
set -e

printf '%s\n' "$OUTPUT" | tail -40

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Road width smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

LINE="$(grep -E '^ROAD_WIDTH ' <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^ROAD_WIDTH\ status=ok\ checks=[0-9]+\ default=8\ min=2\ max=24\ adjust=1\ preview=1\ commit=1\ refuse=1\ reset=1\ pad=1\ i18n=1$ ]]; then
	echo "Road width smoke contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
if ! grep -qE '^ROAD_WIDTH_SMOKE status=ok$' <<<"$OUTPUT"; then
	echo "Road width smoke missing ROAD_WIDTH_SMOKE status=ok" >&2
	exit 1
fi
printf '%s\n' "$LINE"
