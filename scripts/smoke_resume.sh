#!/usr/bin/env bash
# m0-smoke
# Headless resume smoke: place one blueprint, save, reload, and require exactly
# one placement to survive. Proves the M0 save slot path without a display.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null

if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

set +e
OUTPUT="$(timeout 120s "$GODOT_BIN" --headless --path "$ROOT/godot" res://world_placement.tscn -- --resume-smoke 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Resume smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

COUNT="$(grep -c '^RESUME status=ok placements=1$' <<<"$OUTPUT" || true)"
if [[ "$COUNT" != "1" ]]; then
	echo "Resume smoke failed: expected exactly one RESUME status=ok placements=1, got $COUNT" >&2
	exit 1
fi
echo "RESUME_SMOKE status=ok placements=1"
