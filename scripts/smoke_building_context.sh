#!/usr/bin/env bash
# Headless selected-building city-context contract (docs/100 B-125, docs/101).
#
# Drives the real world scene: fresh absent stores show honest `—`/Outside;
# a completed home + workshop fixture gets a real settlement, district policy
# (zone rates/funding/tax/construction), and cached land values; checks
# live refresh while open, EN/DE/pseudo bounds, polite reveal, Reduced motion,
# photo hiding, focusable pad rows, without-district/settlement missing states,
# and unchanged store checksums/saved bytes.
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
	-- --building-context-smoke 2>&1)"
GODOT_STATUS=$?
set -e

printf '%s\n' "$OUTPUT" | tail -50

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Building-context smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

LINE="$(grep '^BUILDING_CONTEXT ' <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^BUILDING_CONTEXT\ status=ok\ checks=[0-9]+\ settlement=1\ district=1\ policy=1\ land=1\ empty=1\ missing=1\ readonly=1\ pad=1\ i18n=1$ ]]; then
	echo "Building-context contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi

echo "BUILDING_CONTEXT_SMOKE OK"
echo "$LINE"
