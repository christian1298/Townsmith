#!/usr/bin/env bash
# Headless road surface tier contract (docs/100 B-58, docs/101).
#
# Boots the real world scene and drives the road tool + bridge: Alt+R and pad
# `library` cycle the pending tier, committed payloads carry the chosen tier
# with x1/x2/x4 charges, aiming/selecting a committed road edits it through
# `road_set_tier` with delta charges and half-difference refunds, unknown ids
# and unaffordable upgrades refuse with a toast and no mutation, and EN/DE
# strings stay within the pseudo-locale bound. The scene prints one marker:
#
#   ROAD_TIER status=ok checks=<n> cycle=1 charge=1 upgrade=1 refund=1 funds=1 pad=1 i18n=1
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
	"$GODOT_BIN" --headless --path "$ROOT/godot" res://road_tier_smoke.tscn 2>&1)"
GODOT_STATUS=$?
set -e

printf '%s\n' "$OUTPUT" | tail -40

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Road tier smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

LINE="$(grep -E '^ROAD_TIER ' <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^ROAD_TIER\ status=ok\ checks=[0-9]+\ cycle=1\ charge=1\ upgrade=1\ refund=1\ funds=1\ pad=1\ i18n=1$ ]]; then
	echo "Road tier smoke contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
if ! grep -qE '^ROAD_TIER_SMOKE status=ok$' <<<"$OUTPUT"; then
	echo "Road tier smoke missing ROAD_TIER_SMOKE status=ok" >&2
	exit 1
fi
printf '%s\n' "$LINE"
