#!/usr/bin/env bash
# Road drag-run smoke (docs/46, docs/100, docs/101).
#
# Drives the real world-placement road path: drag preview, per-cell validity,
# live cost, atomic commit/rejection, cancel, undo/refund, and the existing
# keyboard/pad primary action. The scene prints exactly one marker:
#
#   ROAD_DRAG status=ok checks=<n> preview=1 cost=1 atomic=1 cancel=1 undo=1 refund=1 pad=1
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
	res://world_placement.tscn -- --road-drag-smoke 2>&1)"
GODOT_STATUS=$?
set -e

if [[ $GODOT_STATUS -ne 0 ]]; then
	printf '%s\n' "$OUTPUT" >&2
	echo "Road drag smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

LINE="$(grep -E '^ROAD_DRAG ' <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^ROAD_DRAG\ status=ok\ checks=[0-9]+\ preview=1\ cost=1\ atomic=1\ cancel=1\ undo=1\ refund=1\ pad=1$ ]]; then
	printf '%s\n' "$OUTPUT" >&2
	echo "Road drag smoke contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
printf '%s\n' "$LINE"
