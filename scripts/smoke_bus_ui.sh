#!/usr/bin/env bash
# Headless contract for the Mayor bus line tool (Shift+L, docs/100 B-54).
#
# Boots the real `world_placement.tscn` inside `bus_ui_smoke.tscn` and builds a
# fixture city: one road, a completed Cottage (home), and a completed Workshop
# (jobs). It arms/cancels with Shift+L/Esc, adds two stops, commits with Enter
# for the 5000 charge, verifies drawn geometry and riders > 0 after a day,
# removes with aim + confirmation for the 2500 refund, exercises the pad path,
# and checks EN/DE plus the controls-help row.
#
# Success:
#   BUS_UI status=ok checks=<n> arm=1 stops=1 commit=1 charge=1 riders=1 remove=1 pad=1 i18n=1
#   BUS_UI_SMOKE status=ok
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

echo "Building debug GDExtension..."
"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null

# Godot 4.7 can abort the first headless import while creating the project
# cache in a clean worktree. Retry once; a real failure still fails.
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

XDG_DATA_HOME="$(mktemp -d)"
trap 'rm -rf "$XDG_DATA_HOME"' EXIT

CONTRACT='^BUS_UI status=ok checks=[0-9]+ arm=1 stops=1 commit=1 charge=1 riders=1 remove=1 pad=1 i18n=1$'

run_bus() {
	local log="$1"
	local output
	local godot_status
	set +e
	output="$(XDG_DATA_HOME="$XDG_DATA_HOME" timeout 180s \
		"$GODOT_BIN" --headless --path "$ROOT/godot" res://bus_ui_smoke.tscn 2>&1)"
	godot_status=$?
	set -e
	printf '%s\n' "$output" >&2

	if [[ $godot_status -ne 0 ]]; then
		echo "Bus UI smoke failed: Godot exited with status $godot_status" >&2
		exit 1
	fi
	if grep -Fq '!base.ui.' <<<"$output"; then
		echo "Bus UI smoke failed: missing translation key" >&2
		exit 1
	fi
	if ! grep -Fq 'BUS_UI_SMOKE status=ok' <<<"$output"; then
		echo "Bus UI smoke failed: no BUS_UI_SMOKE status=ok" >&2
		exit 1
	fi

	local marker
	marker="$(grep '^BUS_UI status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$marker" ]]; then
		echo "Bus UI smoke failed: no BUS_UI status marker" >&2
		exit 1
	fi
	if [[ ! "$marker" =~ $CONTRACT ]]; then
		echo "Bus UI smoke contract mismatch: $marker" >&2
		exit 1
	fi

	printf '%s\n' "$marker" >"$log"
}

run_bus "$XDG_DATA_HOME/first.marker"
run_bus "$XDG_DATA_HOME/second.marker"

FIRST_MARKER="$(cat "$XDG_DATA_HOME/first.marker")"
SECOND_MARKER="$(cat "$XDG_DATA_HOME/second.marker")"
if [[ "$FIRST_MARKER" != "$SECOND_MARKER" ]]; then
	echo "Bus UI smoke failed: markers differ between runs" >&2
	echo "  first:  $FIRST_MARKER" >&2
	echo "  second: $SECOND_MARKER" >&2
	exit 1
fi

echo "BUS_UI_SMOKE OK ${FIRST_MARKER#BUS_UI }"
