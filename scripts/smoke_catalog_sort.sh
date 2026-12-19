#!/usr/bin/env bash
# Deterministic Mayor Build Catalog sort modes contract (Default, Name, Cost,
# Age) layered on the existing grouped/filterable catalog modal.
#
# Builds the debug GDExtension, imports once with the usual clean-worktree
# retry, and runs `godot/build_catalog_sort_smoke.tscn` headless under a temp
# XDG_DATA_HOME so selection/package files never touch the developer profile.
# Requires:
#   CATALOG_SORT status=ok checks=<n> default=1 name=1 cost=1 age=1 ties=1 combo=1 empty=1 focus=1 pad=1 select=1 i18n=1 readonly=1
#   CATALOG_SORT_SMOKE OK
#
# Checks cover exact Default order parity, Name localized/case-insensitive/id
# tie-break, Cost numeric ascending/id tie-break with locale-formatted rows
# unchanged, Age unlock order wood->information with unknown last and id
# tie-break, category+search combos, no row cap, honest empty/no-match copy,
# keyboard/pad focus ring and activation, selected marker preservation,
# available selection vs local locked refusal, EN/DE/pseudo bounded a11y,
# Reduced motion, RTL survival, photo mode, and unchanged world checksums/save.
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
	res://build_catalog_sort_smoke.tscn 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Build catalog sort smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

LINE="$(grep '^CATALOG_SORT status=' <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^CATALOG_SORT\ status=ok\ checks=[0-9]+\ default=1\ name=1\ cost=1\ age=1\ ties=1\ combo=1\ empty=1\ focus=1\ pad=1\ select=1\ i18n=1\ readonly=1$ ]]; then
	echo "Build catalog sort smoke contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi

echo "CATALOG_SORT_SMOKE OK ${LINE#CATALOG_SORT }"
