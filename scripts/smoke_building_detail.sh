#!/usr/bin/env bash
# Headless selected-building detail contract (docs/100, docs/101).
#
# Drives the real world scene: places the Cottage starter through the bridge,
# selects the placement, reads the card's D-023 phase list, construction crew
# and material record, its missing-field reasons, the population-derived
# occupancy after completion, the seven per-network service-connection rows
# (Closed/untracked, Not covered, Connected with source), EN/DE copy, bounded
# a11y names, Reduced-motion instant reveal, read-only checksums, and the
# keyboard/pad close-and-return-to-selection path.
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
	-- --building-detail-smoke 2>&1)"
GODOT_STATUS=$?
set -e

printf '%s\n' "$OUTPUT" | tail -40

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Building-detail smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

LINE="$(grep "BUILDING_DETAIL " <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^BUILDING_DETAIL\ status=ok\ checks=[0-9]+\ phases=1\ crew=1\ materials=1\ occupancy=1\ missing=1\ pad=1\ focus=1$ ]]; then
	echo "Building-detail contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi

SERVICES_LINE="$(grep "BUILDING_SERVICES " <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$SERVICES_LINE" =~ ^BUILDING_SERVICES\ status=ok\ checks=[0-9]+\ water=1\ power=1\ waste=1\ school=1\ clinic=1\ police=1\ fire=1\ missing=1\ readonly=1\ pad=1\ i18n=1$ ]]; then
	echo "Building-services contract mismatch: ${SERVICES_LINE:-no marker}" >&2
	exit 1
fi

echo "BUILDING_DETAIL_SMOKE status=ok"
echo "$SERVICES_LINE"
