#!/usr/bin/env bash
# Headless selected-citizen detail contract (docs/100 B-27, B-61, B-88).
#
# Drives the real world scene: builds a road/Cottage/Workshop fixture, completes
# construction, materializes the movement pool, selects the first resident row in
# the F2 list, and reads the card's identity, home, workplace, activity, needs,
# missing-field reasons, EN/DE copy, Reduced-motion instant reveal, the Focus
# home / Focus workplace camera actions and their disabled/refusal paths, and
# the keyboard/pad close paths. The card and focus actions are read-only: the
# smoke compares placement, construction, population, named-pool, and economy
# checksums.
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
	-- --citizen-detail-smoke 2>&1)"
GODOT_STATUS=$?
set -e

printf '%s\n' "$OUTPUT" | tail -40

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Citizen-detail smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

LINE="$(grep "CITIZEN_DETAIL " <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^CITIZEN_DETAIL\ status=ok\ checks=[0-9]+\ hidden=1\ select=1\ fields=1\ missing=1\ close=1\ pad=1\ readonly=1\ i18n=1$ ]]; then
	echo "Citizen-detail contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi

ASSIGN_LINE="$(grep "CITIZEN_ASSIGN " <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$ASSIGN_LINE" =~ ^CITIZEN_ASSIGN\ status=ok\ checks=[0-9]+\ job=1\ commute=1\ unassigned=1\ pad=1\ i18n=1$ ]]; then
	echo "Citizen-assign contract mismatch: ${ASSIGN_LINE:-no marker}" >&2
	exit 1
fi

FOCUS_LINE="$(grep "CITIZEN_FOCUS " <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$FOCUS_LINE" =~ ^CITIZEN_FOCUS\ status=ok\ checks=[0-9]+\ home=1\ work=1\ missing=1\ refuse=1\ readonly=1\ pad=1\ i18n=1$ ]]; then
	echo "Citizen-focus contract mismatch: ${FOCUS_LINE:-no marker}" >&2
	exit 1
fi

echo "CITIZEN_DETAIL_SMOKE status=ok"
