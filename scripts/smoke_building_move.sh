#!/usr/bin/env bash
# Headless smoke for the completed-building move tool (docs/100 B-40, docs/101).
#
# Builds the debug GDExtension, imports once (with the usual single retry for a
# clean worktree), and runs `godot/building_move_smoke.tscn` headless.
# It requires: a completed building to arm, the ghost to validate at the grid
# cell, an occupied cell refused with the placement checksum unchanged, a free
# move that keeps the id, blueprint, name, cost, condition, repair stamp, and
# construction completion with `charge = 0` and an unchanged treasury, an undo
# that restores the exact placement checksum, the pad rotate/cancel/accept path,
# and EN/DE chip copy.
#
# The scene prints exactly one marker:
#
#   BUILDING_MOVE status=ok checks=<n> move=1 id=1 overlap=1 undo=1 cost=0 pad=1 i18n=1 multi=1 select=1 drag=1 batch=1 undo_batch=1
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

echo "Building debug GDExtension..."
"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null

# Godot 4.7 can abort the first headless import while creating the project
# cache in a clean worktree. Retry once; a real failure still fails.
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

set +e
OUTPUT="$(timeout 300s "$GODOT_BIN" --headless --path "$ROOT/godot" \
	res://building_move_smoke.tscn 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Building move smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

LINE="$(grep -E '^BUILDING_MOVE ' <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^BUILDING_MOVE\ status=ok\ checks=[0-9]+\ move=1\ id=1\ overlap=1\ undo=1\ cost=0\ pad=1\ i18n=1\ multi=1\ select=1\ drag=1\ batch=1\ undo_batch=1$ ]]; then
	echo "Building move smoke contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
if ! grep -qE '^BUILDING_MOVE_SMOKE status=ok$' <<<"$OUTPUT"; then
	echo "Building move smoke missing BUILDING_MOVE_SMOKE status=ok" >&2
	exit 1
fi
printf '%s\n' "$LINE"
