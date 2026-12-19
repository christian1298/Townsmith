#!/usr/bin/env bash
# City events kind filter contract (All / Festival / Market / Fair) in the
# Ctrl+E events calendar.
#
# Builds the debug GDExtension, imports once with the usual clean-worktree
# retry, and runs `godot/events_kind_filter_smoke.tscn` headless under a temp
# XDG_DATA_HOME so save/load never touches the developer's slots. It requires:
#   EVENTS_KIND_FILTER status=ok checks=<n> counts=1 kinds=1 order=1 statuses=1 empty=1 nomatch=1 updates=1 focus=1 picker=1 keyboard=1 pad=1 photo=1 i18n=1 readonly=1
#
# Covers deterministic counts including session completed rows, every kind
# filter and combined statuses, chronological start/end/id order inside each
# status group, true-empty vs no-match copy, scheduling/cancelling updates,
# keyboard/pad/Tab/arrow focus through chips/rows/actions, hidden-row focus
# fallback, location-picker focus restore, RTL mirroring, EN/DE bounded copy,
# photo hide/close/reopen reset, and read-only filter sweeps.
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
	"$GODOT_BIN" --headless --path "$ROOT/godot" res://events_kind_filter_smoke.tscn 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Events kind filter smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

LINE="$(grep '^EVENTS_KIND_FILTER status=' <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^EVENTS_KIND_FILTER\ status=ok\ checks=[0-9]+\ counts=1\ kinds=1\ order=1\ statuses=1\ empty=1\ nomatch=1\ updates=1\ focus=1\ picker=1\ keyboard=1\ pad=1\ photo=1\ i18n=1\ readonly=1$ ]]; then
	echo "Events kind filter smoke contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi

echo "EVENTS_KIND_FILTER_SMOKE OK"
