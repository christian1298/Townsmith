#!/usr/bin/env bash
# Headless selected-building Operations contract (docs/100 B-100, docs/101).
#
# Drives the real world scene: completes a home, a staffed workplace, a civic
# service host, and a water/power host; verifies the read-only Operations
# section for workplaces, homes, civic services, and utilities; checks missing
# fields show — with a localized reason; changes real bridge state while the
# card stays open to prove live refresh; checks checksums stay stable; then
# exercises photo hiding, keyboard/pad focus/close, EN/DE copy, Reduced-motion
# instant reveal, and bounded pseudo-expanded screen-reader labels.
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
	-- --building-ops-smoke 2>&1)"
GODOT_STATUS=$?
set -e

printf '%s\n' "$OUTPUT" | tail -40

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Building-ops smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

LINE="$(grep "BUILDING_OPS " <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^BUILDING_OPS\ status=ok\ checks=[0-9]+\ work=1\ home=1\ civic=1\ utility=1\ missing=1\ live=1\ readonly=1\ pad=1\ i18n=1$ ]]; then
	echo "Building-ops contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi

echo "BUILDING_OPS_SMOKE status=ok"
echo "$LINE"
