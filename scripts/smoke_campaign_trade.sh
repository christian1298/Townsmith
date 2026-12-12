#!/usr/bin/env bash
# m0-smoke
# Headless smoke for the M0 guided trade/house actions (docs/94).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"
OUTPUT="$("$GODOT_BIN" --headless --path "$ROOT/godot" res://world_placement.tscn -- --campaign-trade-smoke 2>&1)"
printf '%s\n' "$OUTPUT"
grep -qE '^CAMPAIGN_TRADE status=ok checks=[0-9]+$' <<<"$OUTPUT" || { echo "campaign trade smoke failed" >&2; exit 1; }
echo "CAMPAIGN_TRADE_SMOKE status=ok"
