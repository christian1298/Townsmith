#!/usr/bin/env bash
# Headless smoke for the curated M0 campaign starter kit and founding marker.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi
if [[ ! -f "$ROOT/godot/bin/libtownsmith_core.so" ]]; then
	echo "GDExtension library missing; building debug..."
	"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
fi
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

OUTPUT="$("$GODOT_BIN" --headless --path "$ROOT/godot" res://world_placement.tscn -- --campaign-smoke 2>&1)"
printf '%s\n' "$OUTPUT"
if ! grep -qx 'CAMPAIGN_STARTER status=ok curated=3 first=base:workshop marker=1' <<<"$OUTPUT"; then
	echo "Campaign starter smoke failed: marker mismatch" >&2
	exit 1
fi
echo "CAMPAIGN_STARTER_SMOKE status=ok checks=1"
