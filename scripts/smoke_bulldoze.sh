#!/usr/bin/env bash
# Bulldoze contract smoke (docs/02, docs/100, docs/101, docs/102).
#
# Drives the real world-placement scene: place a building, complete it inside
# the 24-hour window (100% refund), complete another and age the simulated
# treasury clock past the window (50%), bulldoze an in-progress site (escrow
# only), remove a road segment, displace residents (population drops), cancel a
# confirmation without touching the world, and assert every treasury delta
# against the authoritative quote.
#
# The scene prints exactly one marker:
#
#   BULLDOZE status=ok checks=<n> early=1 late=1 escrow=1 road=1 occupied=1 cancel=1 ledger=1
#   BULLDOZE_DRAG status=ok checks=<n> rect=1 refund=1 undo=1 cap=1 pad=1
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
	res://world_placement.tscn -- --bulldoze-smoke 2>&1)"
GODOT_STATUS=$?
set -e

if [[ $GODOT_STATUS -ne 0 ]]; then
	printf '%s\n' "$OUTPUT" >&2
	echo "Bulldoze smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

LINE="$(grep -E '^BULLDOZE ' <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^BULLDOZE\ status=ok\ checks=[0-9]+\ early=1\ late=1\ escrow=1\ road=1\ occupied=1\ cancel=1\ ledger=1$ ]]; then
	printf '%s\n' "$OUTPUT" >&2
	echo "Bulldoze smoke contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
DRAG_LINE="$(grep -E '^BULLDOZE_DRAG ' <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$DRAG_LINE" =~ ^BULLDOZE_DRAG\ status=ok\ checks=[0-9]+\ rect=1\ refund=1\ undo=1\ cap=1\ pad=1$ ]]; then
	printf '%s\n' "$OUTPUT" >&2
	echo "Bulldoze drag smoke contract mismatch: ${DRAG_LINE:-no marker}" >&2
	exit 1
fi
printf '%s\n%s\n' "$LINE" "$DRAG_LINE"
