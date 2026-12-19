#!/usr/bin/env bash
# Deterministic Locate building sort modes contract (ID default, Name, Age,
# Distance) layered on the read-only Locate modal.
#
# Builds the debug GDExtension, imports once with the usual clean-worktree
# retry, and runs `godot/locate_sort_smoke.tscn` headless under a temp
# XDG_DATA_HOME so no save/profile data touches the developer profile.
# Requires:
#   LOCATE_SORT status=ok checks=<n> id=1 name=1 age=1 distance=1 filters=1 cap=1 empty=1 focus=1 pad=1 i18n=1 readonly=1
#   LOCATE_SORT_SMOKE OK
#
# Checks cover default ID order parity, Name case-insensitive/localized sort
# with id tie-break, Age newest-era-first with missing/invalid metadata last,
# Distance nearest-origin/alias/fallback with id tie-break and missing centers
# last, combined filters/cap/overflow/empty states, keyboard/pad/mouse sort
# chip focus and live announcements, EN/DE/pseudo a11y bounds, reduced motion,
# photo mode, and unchanged world checksums/save/selection/time state.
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
	res://locate_sort_smoke.tscn 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Locate sort smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

LINE="$(grep '^LOCATE_SORT status=' <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^LOCATE_SORT\ status=ok\ checks=[0-9]+\ id=1\ name=1\ age=1\ distance=1\ filters=1\ cap=1\ empty=1\ focus=1\ pad=1\ i18n=1\ readonly=1$ ]]; then
	echo "Locate sort smoke contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi

echo "LOCATE_SORT_SMOKE OK"
