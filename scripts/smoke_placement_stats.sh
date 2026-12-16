#!/usr/bin/env bash
# Read-only armed-blueprint placement preview stats contract (docs/100 B-100,
# docs/101, docs/102).
#
# Builds the debug GDExtension, imports once with the usual clean-worktree
# retry, and runs `godot/placement_stats_smoke.tscn` headless under a temp
# XDG_DATA_HOME so selection/package files never touch the developer profile.
# The scene boots the real world and requires:
#   PLACEMENT_STATS status=ok checks=<n> cost=1 footprint=1 capacity=1 effect=1 locked=1 missing=1 readonly=1 i18n=1
#
# Checks cover real starter metadata (name/category/age), rotated footprint,
# cost/first installment/materials, resident/job capacity, missing effect and
# upkeep reasons, structure limits, age-lock/requirement notes, catalog
# select/refusal, B cycle, invalid-ghost visibility, hiding in modal/photo/
# non-placement modes, EN/DE copy, 120-char a11y bounds under pseudo text,
# Reduced motion (no tween), static-state no-refresh, and unchanged checksums
# plus no save write.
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
	res://placement_stats_smoke.tscn 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Placement stats smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

LINE="$(grep '^PLACEMENT_STATS status=' <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^PLACEMENT_STATS\ status=ok\ checks=[0-9]+\ cost=1\ footprint=1\ capacity=1\ effect=1\ locked=1\ missing=1\ readonly=1\ i18n=1$ ]]; then
	echo "Placement stats smoke contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi

echo "PLACEMENT_STATS_SMOKE OK ${LINE#PLACEMENT_STATS }"
