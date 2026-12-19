#!/usr/bin/env bash
# Deterministic Land value and rent panel row sort modes contract (Default,
# Value, Rent, Name) layered on the read-only Ctrl+V modal.
#
# Builds the debug GDExtension, imports once with the usual clean-worktree
# retry, and runs `godot/land_value_sort_smoke.tscn` headless under a temp
# XDG_DATA_HOME so no save/profile data touches the developer profile. It
# requires:
#   LAND_VALUE_SORT status=ok checks=<n> default=1 value=1 rent=1 name=1 tie=1 missing=1 empty=1 refresh=1 focus=1 pad=1 i18n=1 rtl=1 readonly=1
#   LAND_VALUE_SORT_SMOKE OK
#
# Checks cover exact Default order/grouping including outside/city rows,
# Value/Rent descending with missing/invalid last and id/name tie-breaks,
# localized case-insensitive Name, refresh preserving sort, empty/unavailable
# states, EN/DE/pseudo bounds, keyboard/pad/mouse focus and announcements,
# RTL mirroring, reduced motion, photo-mode hide/refusal, and unchanged
# bridge stores/checksums/save.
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

SMOKE_DIR="$(mktemp -d)"
trap 'rm -rf "$SMOKE_DIR"' EXIT
export XDG_DATA_HOME="$SMOKE_DIR/xdg"
mkdir -p "$XDG_DATA_HOME"

set +e
OUTPUT="$(timeout 180s "$GODOT_BIN" --headless --path "$ROOT/godot" \
	res://land_value_sort_smoke.tscn 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Land value sort smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

LINE="$(grep '^LAND_VALUE_SORT status=' <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^LAND_VALUE_SORT\ status=ok\ checks=[0-9]+\ default=1\ value=1\ rent=1\ name=1\ tie=1\ missing=1\ empty=1\ refresh=1\ focus=1\ pad=1\ i18n=1\ rtl=1\ readonly=1$ ]]; then
	echo "Land value sort smoke contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi

echo "LAND_VALUE_SORT_SMOKE OK"
