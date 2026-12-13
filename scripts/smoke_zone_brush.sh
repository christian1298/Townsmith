#!/usr/bin/env bash
# Freehand zoning brush smoke (docs/02, docs/100 B-21, docs/101, D-050).
#
# Drives the real ZoneBrush against the real bridge and overlay: a click is
# still one cell, a drag paints every entered cell in <=256-cell batches, the
# live count matches, one undo restores the prior kind and checksum, an
# out-of-bounds cell stops the stroke, the pad-shaped stroke is one undo step,
# and EN/DE carry every brush string. The scene prints exactly one marker:
#
#   ZONE_BRUSH status=ok checks=<n> click=1 drag=1 batch=1 undo=1 invalid=1 pad=1
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null

# Godot 4.7 can abort the first headless import in a clean worktree.
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

set +e
OUTPUT="$(timeout 120s "$GODOT_BIN" --headless --path "$ROOT/godot" \
	res://zone_brush_smoke.tscn 2>&1)"
GODOT_STATUS=$?
set -e

if [[ $GODOT_STATUS -ne 0 ]]; then
	printf '%s\n' "$OUTPUT" >&2
	echo "Zone brush smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

LINE="$(grep -E '^ZONE_BRUSH ' <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^ZONE_BRUSH\ status=ok\ checks=[0-9]+\ click=1\ drag=1\ batch=1\ undo=1\ invalid=1\ pad=1$ ]]; then
	printf '%s\n' "$OUTPUT" >&2
	echo "Zone brush smoke contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
printf '%s\n' "$LINE"
echo "ZONE_BRUSH_SMOKE status=ok"
