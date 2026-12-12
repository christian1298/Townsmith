#!/usr/bin/env bash
# m0-smoke
# Headless contract for the M0 campaign toast (docs/94 §18).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	echo "CAMPAIGN_INTRO_SMOKE status=error step=godot"
	exit 2
fi

"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

set +e
OUTPUT="$(timeout 120s "$GODOT_BIN" --headless --path "$ROOT/godot" res://world_placement.tscn -- --campaign-intro-smoke 2>&1)"
STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $STATUS -ne 0 ]]; then
	echo "Campaign intro smoke failed: Godot exited with $STATUS" >&2
	exit 1
fi
COUNT="$(grep -c '^CAMPAIGN_INTRO status=ok checks=10$' <<<"$OUTPUT" || true)"
if [[ "$COUNT" != "1" ]]; then
	echo "Campaign intro smoke failed: expected exactly one marker, got $COUNT" >&2
	exit 1
fi
echo "CAMPAIGN_INTRO_SMOKE status=ok"
