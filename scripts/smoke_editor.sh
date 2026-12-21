#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null

# Godot 4.7 can abort the very first headless import while creating the
# project cache in a clean worktree. Retry once; a real failure still fails.
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

# Large sparse volume: 512 x 256 x 512 (16 x 8 x 16 chunks) writes across the
# far corner and round-trips a .tsbp package. Two runs must print the identical
# marker (same allocated chunks, package bytes, and content hash).
LARGE_MARKERS=()
for run in 1 2; do
	set +e
	OUTPUT="$(timeout 120s "$GODOT_BIN" --headless --path "$ROOT/godot" res://editor.tscn -- --large-volume-smoke --volume-chunks 16x8x16 2>&1)"
	GODOT_STATUS=$?
	set -e
	printf '%s\n' "$OUTPUT"
	if [[ $GODOT_STATUS -ne 0 ]]; then
		echo "Large volume smoke failed: Godot exited with status $GODOT_STATUS" >&2
		exit 1
	fi
	LINE="$(grep "EDITOR_LARGE_VOLUME " <<<"$OUTPUT" | tail -1 || true)"
	if [[ -z "$LINE" ]]; then
		echo "Large volume smoke failed: no marker" >&2
		exit 1
	fi
	if [[ "$LINE" != *"status=ok"* || "$LINE" != *"chunks=16,8,16"* \
			|| "$LINE" != *"voxels=512,256,512"* || "$LINE" != *"roundtrip=1"* ]]; then
		echo "Large volume smoke contract mismatch: $LINE" >&2
		exit 1
	fi
	LARGE_MARKERS+=("$LINE")
done
if [[ "${LARGE_MARKERS[0]}" != "${LARGE_MARKERS[1]}" ]]; then
	echo "Large volume smoke is not deterministic:" >&2
	echo "  run 1: ${LARGE_MARKERS[0]}" >&2
	echo "  run 2: ${LARGE_MARKERS[1]}" >&2
	exit 1
fi

# The editor scene owns its own smoke path, so run it directly instead of the
# default main scene.
set +e
OUTPUT="$(timeout 60s "$GODOT_BIN" --headless --path "$ROOT/godot" res://editor.tscn -- --editor-smoke 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Editor smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

LINE="$(grep "EDITOR_SMOKE " <<<"$OUTPUT" | tail -1 || true)"
if [[ -z "$LINE" ]]; then
	echo "Editor smoke failed: no marker" >&2
	exit 1
fi
SOLID="$(sed -n 's/.*solid=\([0-9][0-9]*\).*/\1/p' <<<"$LINE")"
QUADS="$(sed -n 's/.*quads=\([0-9][0-9]*\).*/\1/p' <<<"$LINE")"
SURFACES="$(sed -n 's/.*surfaces=\([0-9][0-9]*\).*/\1/p' <<<"$LINE")"
STATUS="$(sed -n 's/.*status=\([a-z_]*\).*/\1/p' <<<"$LINE")"
if [[ "$SOLID" != "257" || "$SURFACES" != "1" || "$STATUS" != "ok" ]]; then
	echo "Editor smoke contract mismatch: $LINE" >&2
	exit 1
fi
if [[ -z "$QUADS" || "$QUADS" -lt 1 ]]; then
	echo "Editor smoke failed: no mesh quads in '$LINE'" >&2
	exit 1
fi

set +e
OUTPUT="$(timeout 60s "$GODOT_BIN" --headless --path "$ROOT/godot" res://editor.tscn -- --room-overlay-smoke 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"
if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Room overlay smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
LINE="$(grep "ROOM_OVERLAY_SMOKE " <<<"$OUTPUT" | tail -1 || true)"
if [[ -z "$LINE" ]]; then
	echo "Room overlay smoke failed: no marker" >&2
	exit 1
fi
ROOMS="$(sed -n 's/.*rooms=\([0-9][0-9]*\).*/\1/p' <<<"$LINE")"
NODES="$(sed -n 's/.*nodes=\([0-9][0-9]*\).*/\1/p' <<<"$LINE")"
STATUS="$(sed -n 's/.*status=\([a-z_]*\).*/\1/p' <<<"$LINE")"
TYPE="$(sed -n 's/.*type=\([a-z_]*\).*/\1/p' <<<"$LINE")"
CAPACITY="$(sed -n 's/.*capacity=\([0-9][0-9]*\).*/\1/p' <<<"$LINE")"
if [[ "$ROOMS" != "1" || "$NODES" != "2" || "$TYPE" != "bedroom" || "$CAPACITY" != "1" || "$STATUS" != "ok" ]]; then
	echo "Room overlay smoke contract mismatch: $LINE" >&2
	exit 1
fi

PANEL_LINE="$(grep "ROOM_PANEL_SMOKE " <<<"$OUTPUT" | tail -1 || true)"
if [[ -z "$PANEL_LINE" ]]; then
	echo "Room panel smoke failed: no marker" >&2
	exit 1
fi
PANEL_ROOMS="$(sed -n 's/.*rooms=\([0-9][0-9]*\).*/\1/p' <<<"$PANEL_LINE")"
PANEL_SELECTED="$(sed -n 's/.*selected=\([a-z_]*\).*/\1/p' <<<"$PANEL_LINE")"
PANEL_CAPACITY="$(sed -n 's/.*capacity=\([0-9][0-9]*\).*/\1/p' <<<"$PANEL_LINE")"
PANEL_STATUS="$(sed -n 's/.*status=\([a-z_]*\).*/\1/p' <<<"$PANEL_LINE")"
if [[ "$PANEL_ROOMS" != "1" || "$PANEL_SELECTED" != "bedroom" || "$PANEL_CAPACITY" != "1" || "$PANEL_STATUS" != "ok" ]]; then
	echo "Room panel smoke contract mismatch: $PANEL_LINE" >&2
	exit 1
fi

set +e
OUTPUT="$(timeout 60s "$GODOT_BIN" --headless --path "$ROOT/godot" res://editor.tscn -- --undo-smoke 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"
if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Undo smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
LINE="$(grep "UNDO_SMOKE " <<<"$OUTPUT" | tail -1 || true)"
if [[ -z "$LINE" ]]; then
	echo "Undo smoke failed: no marker" >&2
	exit 1
fi
STATUS="$(sed -n 's/.*status=\([a-z_]*\).*/\1/p' <<<"$LINE")"
if [[ "$STATUS" != "ok" ]]; then
	echo "Undo smoke contract mismatch: $LINE" >&2
	exit 1
fi

set +e
OUTPUT="$(timeout 60s "$GODOT_BIN" --headless --path "$ROOT/godot" res://editor.tscn -- --gamepad-smoke 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"
if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Editor gamepad smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
LINE="$(grep "BLUEPRINT_EDITOR_GAMEPAD " <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^BLUEPRINT_EDITOR_GAMEPAD\ status=ok\ checks=[0-9]+$ ]]; then
	echo "Editor gamepad smoke contract mismatch: ${LINE:-<none>}" >&2
	exit 1
fi

set +e
OUTPUT="$(timeout 60s "$GODOT_BIN" --headless --path "$ROOT/godot" res://editor.tscn -- --a11y-smoke 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"
if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Editor a11y smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
LINE="$(grep "BLUEPRINT_EDITOR_A11Y " <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^BLUEPRINT_EDITOR_A11Y\ status=ok\ checks=[0-9]+\ labelled=[0-9]+$ ]]; then
	echo "Editor a11y smoke contract mismatch: ${LINE:-<none>}" >&2
	exit 1
fi
