#!/usr/bin/env bash
# City events calendar contract (Ctrl+E; docs/100 B-53, docs/101, docs/02).
#
# Builds the debug GDExtension, imports once with the usual clean-worktree
# retry, and runs `godot/events_panel_smoke.tscn` headless under a temp
# XDG_DATA_HOME so save/load never touches the developer's slots. It requires:
#   EVENTS_PANEL status=ok checks=<n> schedule=1 cancel=1 active=1 pad=1 persist=1 i18n=1
#   EVENT_LOCATION status=ok checks=<n> default=1 pick=1 cancel=1 focus=1 invalid=1 i18n=1
#
# The checks cover default city-centre targeting, map-pick location selection,
# cancel/focus restoration, localized invalid-cell refusal, schedule charging,
# cancel refund, pad focus and activation, EN/DE calendar rows and a11y names,
# Esc/B close and modal swallowing, save/load persistence, the 1 Hz refresh,
# active-event HUD line, start/finish toasts, post-tick happiness
# announcement, completed rows, and photo hiding.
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
	"$GODOT_BIN" --headless --path "$ROOT/godot" res://events_panel_smoke.tscn 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Events panel smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

LINE="$(grep '^EVENTS_PANEL status=' <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^EVENTS_PANEL\ status=ok\ checks=[0-9]+\ schedule=1\ cancel=1\ active=1\ pad=1\ persist=1\ i18n=1$ ]]; then
	echo "Events panel smoke contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
LOCATION_LINE="$(grep '^EVENT_LOCATION status=' <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LOCATION_LINE" =~ ^EVENT_LOCATION\ status=ok\ checks=[0-9]+\ default=1\ pick=1\ cancel=1\ focus=1\ invalid=1\ i18n=1$ ]]; then
	echo "Event location smoke contract mismatch: ${LOCATION_LINE:-no marker}" >&2
	exit 1
fi

echo "EVENTS_PANEL_SMOKE OK"
