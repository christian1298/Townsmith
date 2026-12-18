#!/usr/bin/env bash
# Headless one-way route recalculation contract (docs/100 B-133, docs/101).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

SMOKE_DIR="$(mktemp -d)"
trap 'rm -rf "$SMOKE_DIR"' EXIT

run() {
	local label="$1"
	local data_home="$SMOKE_DIR/$label"
	mkdir -p "$data_home"
	XDG_DATA_HOME="$data_home" timeout 180s "$GODOT_BIN" --headless \
		--path "$ROOT/godot" res://world_placement.tscn \
		-- --one-way-recalc-smoke 2>&1
}

set +e
FIRST="$(run first)"
STATUS_A=$?
SECOND="$(run second)"
STATUS_B=$?
set -e
if [[ $STATUS_A -ne 0 || $STATUS_B -ne 0 ]]; then
	printf '%s\n' "$FIRST" >&2
	printf '%s\n' "$SECOND" >&2
	echo "One-way recalculation smoke failed: Godot exited with status $STATUS_A/$STATUS_B" >&2
	exit 1
fi
LINE_A="$(grep '^ONE_WAY_RECALC ' <<<"$FIRST" | tail -1 || true)"
LINE_B="$(grep '^ONE_WAY_RECALC ' <<<"$SECOND" | tail -1 || true)"
if [[ ! "$LINE_A" =~ ^ONE_WAY_RECALC\ status=ok\ checks=[0-9]+\ forward=1\ reverse=1\ invalidate=1\ live=1\ persist=1\ readonly=1$ ]]; then
	printf '%s\n' "$FIRST" >&2
	echo "One-way recalculation smoke contract mismatch: ${LINE_A:-no marker}" >&2
	exit 1
fi
if [[ "$LINE_A" != "$LINE_B" ]]; then
	printf '%s\n' "$SECOND" >&2
	echo "One-way recalculation smoke failed: runs differ" >&2
	exit 1
fi
printf '%s\n' "$LINE_A"
echo "ONE_WAY_RECALC_SMOKE OK"
