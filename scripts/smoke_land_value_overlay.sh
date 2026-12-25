#!/usr/bin/env bash
# World land-value/rent overlay contract (Shift+V / HUD button / pad MISC3;
# docs/100 B-100, docs/101, docs/102).
#
# Builds the debug GDExtension, imports once with the usual clean-worktree
# retry, and runs `godot/land_value_overlay_smoke.tscn` headless under a temp
# XDG_DATA_HOME so save/load never touches the developer's slots. It requires:
#   LAND_VALUE_OVERLAY status=ok checks=<n> bands=1 rent=1 legend=1 toggle=1 empty=1 readonly=1 pad=1 i18n=1
#
# The checks cover the empty no-land-value state and reason, populated band and
# rent pools, the 0.5 s cadence, unchanged checksums, HUD/chord/pad toggles
# and focus, photo-mode hiding/restoration, EN/DE labels, and the bounded
# pseudo-locale accessibility contract.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

echo "Building debug GDExtension..."
"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null

# Godot 4.7 can abort the first headless import in a clean worktree. Retry
# once; a real failure still fails.
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

XDG_DATA_HOME="$(mktemp -d)"
trap 'rm -rf "$XDG_DATA_HOME"' EXIT

set +e
OUTPUT="$(XDG_DATA_HOME="$XDG_DATA_HOME" timeout 180s \
	"$GODOT_BIN" --headless --path "$ROOT/godot" res://land_value_overlay_smoke.tscn 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Land value overlay smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

LINE="$(grep '^LAND_VALUE_OVERLAY status=' <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^LAND_VALUE_OVERLAY\ status=ok\ checks=[0-9]+\ bands=1\ rent=1\ legend=1\ toggle=1\ empty=1\ readonly=1\ pad=1\ i18n=1$ ]]; then
	echo "Land value overlay smoke contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi

echo "LAND_VALUE_OVERLAY_SMOKE status=ok"
