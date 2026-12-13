#!/usr/bin/env bash
# Headless population milestone reward contract (docs/100, docs/101).
#
# Injecting synthetic milestone states through the real world refresh path
# proves the once-only toast, the silent empty/unclaimed cases, and EN/DE copy
# without growing a live population.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

if [[ ! -f "$ROOT/godot/bin/libtownsmith_core.so" ]]; then
	"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
fi
if [[ ! -d "$ROOT/godot/.godot" ]]; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

XDG_DATA_HOME="$(mktemp -d)"
trap 'rm -rf "$XDG_DATA_HOME"' EXIT

set +e
OUTPUT="$(XDG_DATA_HOME="$XDG_DATA_HOME" timeout 120s \
	"$GODOT_BIN" --headless --path "$ROOT/godot" res://world_placement.tscn \
	-- --milestones-smoke 2>&1)"
GODOT_STATUS=$?
set -e

printf '%s\n' "$OUTPUT" | tail -40

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Milestones smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

LINE="$(grep "MILESTONES " <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^MILESTONES\ status=ok\ checks=[0-9]+\ once=1\ empty=1\ toast=1\ i18n=1$ ]]; then
	echo "Milestones contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi

echo "MILESTONES_SMOKE status=ok"
