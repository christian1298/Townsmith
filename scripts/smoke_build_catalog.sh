#!/usr/bin/env bash
# Mayor build catalog palette contract (Ctrl+B / Catalog HUD button; docs/100
# B-77, docs/101, docs/102).
#
# Builds the debug GDExtension, imports once with the usual clean-worktree
# retry, and runs `godot/build_catalog_smoke.tscn` headless under a temp
# XDG_DATA_HOME so selection/package files never touch the developer profile.
# The scene boots the real world and requires:
#   BUILD_CATALOG status=ok checks=<n> open=1 rows=20 select=1 locked=1 cost=1 close=1 pad=1 readonly=1 i18n=1
#   BUILD_CATALOG_FILTER status=ok checks=<n> all=1 category=1 search=1 de=1 empty=1 clear=1 select=1 readonly=1 pad=1 i18n=1
#
# Checks cover the 20-row grouped catalog, selected marker, age locks and
# localized refusal, HUD cost formatting, keyboard/pad navigation and close,
# HUD button, existing B cycle, category chips/search/clear/filtered selection,
# search-focused text keys, EN/DE labels, 120-char a11y bounds under
# pseudo-expanded text, Reduced-motion instant reveal, photo hide/block,
# empty/failed catalog reasons, and unchanged checksums/save absence.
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
	res://build_catalog_smoke.tscn 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Build catalog smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

LINE="$(grep '^BUILD_CATALOG status=' <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^BUILD_CATALOG\ status=ok\ checks=[0-9]+\ open=1\ rows=20\ select=1\ locked=1\ cost=1\ close=1\ pad=1\ readonly=1\ i18n=1$ ]]; then
	echo "Build catalog smoke contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi

FILTER_LINE="$(grep '^BUILD_CATALOG_FILTER status=' <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$FILTER_LINE" =~ ^BUILD_CATALOG_FILTER\ status=ok\ checks=[0-9]+\ all=1\ category=1\ search=1\ de=1\ empty=1\ clear=1\ select=1\ readonly=1\ pad=1\ i18n=1$ ]]; then
	echo "Build catalog filter smoke contract mismatch: ${FILTER_LINE:-no marker}" >&2
	exit 1
fi

echo "BUILD_CATALOG_SMOKE OK ${LINE#BUILD_CATALOG }"
echo "BUILD_CATALOG_FILTER_SMOKE OK ${FILTER_LINE#BUILD_CATALOG_FILTER }"
