#!/usr/bin/env bash
# Status filter contract for the Ctrl+R research tree modal (docs/61, docs/100,
# docs/101, docs/102).
#
# Builds the debug GDExtension, imports once with the clean-worktree retry,
# and runs `godot/research_status_filter_smoke.tscn` headless under a temp
# XDG_DATA_HOME so save files never touch the developer profile. It requires:
#
#   RESEARCH_STATUS_FILTER status=ok checks=<n> all=1 available=1 completed=1 locked=1 search=1 counts=1 nomatch=1 focus=1 pad=1 i18n=1 readonly=1
#
# Covers All/Available/Completed/Locked chips with counts from every actual
# research node; each status filter and combination with search; Locked
# grouping age_locked/prerequisites_missing/not_enough_points; exact refusal
# reasons and filtered-out gating; confirm cancel/confirm and fallback focus;
# open reset and refresh preservation; distinct filter no-match vs true empty;
# keyboard/pad chip ring, RTL mirroring, typed-key isolation, reduced motion,
# photo hide/block, bounded EN/DE and pseudo-expanded strings, and no bridge
# mutation beyond the explicit confirmed unlock requests.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

if [[ ! -f "$ROOT/godot/bin/libtownsmith_core.so" ]]; then
	echo "Building debug GDExtension..."
	"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
fi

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
	res://research_status_filter_smoke.tscn 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Research status filter smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

LINE="$(grep '^RESEARCH_STATUS_FILTER status=' <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^RESEARCH_STATUS_FILTER\ status=ok\ checks=[0-9]+\ all=1\ available=1\ completed=1\ locked=1\ search=1\ counts=1\ nomatch=1\ focus=1\ pad=1\ i18n=1\ readonly=1$ ]]; then
	echo "Research status filter smoke contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi

echo "RESEARCH_STATUS_FILTER_SMOKE status=ok"
