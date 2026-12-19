#!/usr/bin/env bash
# Live search contract for the Ctrl+R research tree modal (docs/61, docs/100,
# docs/101, docs/102).
#
# Builds the debug GDExtension, imports once with the clean-worktree retry,
# and runs `godot/research_search_smoke.tscn` headless under a temp
# XDG_DATA_HOME so save files never touch the developer profile. It requires:
#
#   RESEARCH_SEARCH status=ok checks=<n> query=1 counts=1 empty=1 clear=1 keys=1 focus=1 pad=1 confirm=1 refuse=1 i18n=1 rtl=1 photo=1 readonly=1
#
# Covers trimmed case-insensitive matching across localized node name/id,
# localized and raw unlock names/ids, prerequisite names/ids, age, cost, and
# status label/code/key; deterministic age/cost/id order with honest visible/
# total group counts and hidden empty groups; distinct no-match vs true-empty
# copy; Clear, whitespace-only query, and session reset on reopen; typed-key
# isolation from world hotkeys; focus/selection preservation, keyboard/pad
# navigation, scrolling/Page keys, reduced motion, RTL bounds/mirroring, a11y
# bounds under pseudo expansion; Cancel-first confirm and local refusals under
# filters; photo-mode hide/block; EN/DE strings; and no bridge mutation beyond
# the explicit confirmed unlock requests (with other stores/saves unchanged).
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
	res://research_search_smoke.tscn 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Research search smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

LINE="$(grep '^RESEARCH_SEARCH status=' <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^RESEARCH_SEARCH\ status=ok\ checks=[0-9]+\ query=1\ counts=1\ empty=1\ clear=1\ keys=1\ focus=1\ pad=1\ confirm=1\ refuse=1\ i18n=1\ rtl=1\ photo=1\ readonly=1$ ]]; then
	echo "Research search smoke contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi

echo "RESEARCH_SEARCH_SMOKE OK ${LINE#RESEARCH_SEARCH }"
