#!/usr/bin/env bash
# Interactive research tree modal contract (Ctrl+R / Research HUD button /
# pad MISC3; docs/61, docs/100 B-100, docs/101).
#
# Builds the debug GDExtension, imports once with the usual clean-worktree
# retry, and runs `godot/research_ui_smoke.tscn` headless under a temp
# XDG_DATA_HOME so save files never touch the developer profile. The scene
# boots the real world and requires:
#   RESEARCH_UI status=ok checks=<n> open=1 rows=14 nav=1 locked=1 confirm=1 cancel=1 unlock=1 spend=1 pad=1 readonly=1 i18n=1 restrict=1
#
# Checks cover all 14 nodes grouped by age in stable order with localized
# name, cost, prerequisites, unlocks, and the five statuses; keyboard/pad
# navigation, scroll clamps, polite live announcements, bounded a11y fields
# under pseudo expansion, Cancel-default confirmation naming the node and
# exact cost, no spend on cancel or refusals, exact spend only on confirm
# through the existing bridge, the Y shortcut still working, focus return,
# Reduced-motion instant open, EN/DE labels, photo-mode hide/block, and
# unchanged world/simulation checksums with no save file written.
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
	res://research_ui_smoke.tscn 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Research UI smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

LINE="$(grep '^RESEARCH_UI status=' <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^RESEARCH_UI\ status=ok\ checks=[0-9]+\ open=1\ rows=14\ nav=1\ locked=1\ confirm=1\ cancel=1\ unlock=1\ spend=1\ pad=1\ readonly=1\ i18n=1\ restrict=1$ ]]; then
	echo "Research UI smoke contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi

echo "RESEARCH_UI_SMOKE OK ${LINE#RESEARCH_UI }"
