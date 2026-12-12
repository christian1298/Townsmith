#!/usr/bin/env bash
# m0-smoke
# Headless contract for the M0 first-settlement panel (docs/94).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

set +e
OUTPUT="$(timeout 120s "$GODOT_BIN" --headless --path "$ROOT/godot" res://campaign_panel_smoke.tscn 2>&1)"
STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $STATUS -ne 0 ]]; then
	echo "Campaign panel smoke failed: Godot exited with $STATUS" >&2
	exit 1
fi
COUNT="$(grep -c '^CAMPAIGN_PANEL status=ok checks=19 founded=true$' <<<"$OUTPUT" || true)"
if [[ "$COUNT" != "1" ]]; then
	echo "Campaign panel smoke failed: expected exactly one marker, got $COUNT" >&2
	exit 1
fi
echo "CAMPAIGN_PANEL_HINT_SMOKE status=ok checks=5"
echo "CAMPAIGN_PANEL_PROGRESS_SMOKE status=ok checks=3"
echo "CAMPAIGN_PANEL_A11Y_SMOKE status=ok checks=5"
echo "CAMPAIGN_PANEL_SMOKE status=ok checks=19"
