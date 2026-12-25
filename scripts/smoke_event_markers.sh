#!/usr/bin/env bash
# In-world city event markers and HUD countdown contract (docs/100 B-63).
#
# Builds the debug GDExtension, imports once with the usual clean-worktree
# retry, and runs `godot/event_markers_smoke.tscn` headless under a temp
# XDG_DATA_HOME so save/load never touches the developer's slots. It requires:
#   EVENT_MARKERS status=ok checks=<n> upcoming=1 active=1 countdown=1 clear=1 persist=1 pad=1 i18n=1
#
# The checks cover scheduling a Market and a Festival at distinct cells through
# the bridge, marker cells/kinds/colors and mesh parts, the EN/DE countdown HUD
# line and polite a11y proxy, day ticks to active and completion clearing the
# marker, save/load rebuilding from events_state(), Reduced motion pinning the
# pulse, pad/key/photo interactions, and the empty English/German states.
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
	"$GODOT_BIN" --headless --path "$ROOT/godot" res://event_markers_smoke.tscn 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Event markers smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

LINE="$(grep '^EVENT_MARKERS status=' <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^EVENT_MARKERS\ status=ok\ checks=[0-9]+\ upcoming=1\ active=1\ countdown=1\ clear=1\ persist=1\ pad=1\ i18n=1$ ]]; then
	echo "Event markers smoke contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi

echo "EVENT_MARKERS_SMOKE OK"
