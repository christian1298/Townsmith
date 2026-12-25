#!/usr/bin/env bash
# One-way roads headless contract (docs/100, docs/101).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

run() {
	timeout 120s "$GODOT_BIN" --headless --path "$ROOT/godot" \
		res://world_placement.tscn -- --one-way-roads-smoke 2>&1
}

FIRST="$(run)"
SECOND="$(run)"
LINE_A="$(grep '^ONE_WAY_ROADS ' <<<"$FIRST" | tail -1 || true)"
LINE_B="$(grep '^ONE_WAY_ROADS ' <<<"$SECOND" | tail -1 || true)"
if [[ ! "$LINE_A" =~ ^ONE_WAY_ROADS\ status=ok\ checks=[0-9]+\ set=1\ reverse_blocked=1\ two_way=1\ arrow=1\ persist=1\ pad=1\ i18n=1$ ]]; then
	printf '%s\n' "$FIRST" >&2
	echo "One-way roads smoke contract mismatch: ${LINE_A:-no marker}" >&2
	exit 1
fi
if [[ "$LINE_A" != "$LINE_B" ]]; then
	echo "One-way roads smoke failed: runs differ" >&2
	exit 1
fi
printf '%s\n' "$LINE_A"
