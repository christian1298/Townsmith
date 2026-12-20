#!/usr/bin/env bash
# Headless contract for committed bus line editing (docs/02, docs/56, docs/101).
#
# Boots the real `world_placement.tscn` inside `bus_line_editor_smoke.tscn`,
# drives the empty state, line selection, name/headway/capacity/fare and
# operating-hours edits, save/load persistence, stable refusals with no
# mutation, cancel/focus restore, pad stepping/apply/cancel,
# photo/reduced-motion safety, a11y, and EN/DE.
#
# Success:
#   TRANSIT_LINE_EDIT status=ok checks=<n> name=1 headway=1 capacity=1 fare=1 persist=1 refuse=1 pad=1 i18n=1
#   TRANSIT_LINE_EDIT_SMOKE status=ok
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

CONTRACT='^TRANSIT_LINE_EDIT status=ok checks=[0-9]+ name=1 headway=1 capacity=1 fare=1 persist=1 refuse=1 pad=1 i18n=1$'

run_bus() {
	local log="$1"
	local output
	local godot_status
	set +e
	output="$(XDG_DATA_HOME="$XDG_DATA_HOME" timeout 180s \
		"$GODOT_BIN" --headless --path "$ROOT/godot" res://bus_line_editor_smoke.tscn 2>&1)"
	godot_status=$?
	set -e
	printf '%s\n' "$output" >&2

	if [[ $godot_status -ne 0 ]]; then
		echo "Bus line editor smoke failed: Godot exited with status $godot_status" >&2
		exit 1
	fi
	if grep -Fq '!base.ui.' <<<"$output"; then
		echo "Bus line editor smoke failed: missing translation key" >&2
		exit 1
	fi
	if ! grep -Fq 'TRANSIT_LINE_EDIT_SMOKE status=ok' <<<"$output"; then
		echo "Bus line editor smoke failed: no TRANSIT_LINE_EDIT_SMOKE status=ok" >&2
		exit 1
	fi

	local marker
	marker="$(grep '^TRANSIT_LINE_EDIT status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$marker" ]]; then
		echo "Bus line editor smoke failed: no TRANSIT_LINE_EDIT status marker" >&2
		exit 1
	fi
	if [[ ! "$marker" =~ $CONTRACT ]]; then
		echo "Bus line editor smoke contract mismatch: $marker" >&2
		exit 1
	fi

	printf '%s\n' "$marker" >"$log"
}

run_bus "$XDG_DATA_HOME/first.marker"
run_bus "$XDG_DATA_HOME/second.marker"

FIRST_MARKER="$(cat "$XDG_DATA_HOME/first.marker")"
SECOND_MARKER="$(cat "$XDG_DATA_HOME/second.marker")"
if [[ "$FIRST_MARKER" != "$SECOND_MARKER" ]]; then
	echo "Bus line editor smoke failed: markers differ between runs" >&2
	echo "  first:  $FIRST_MARKER" >&2
	echo "  second: $SECOND_MARKER" >&2
	exit 1
fi

echo "TRANSIT_LINE_EDIT_SMOKE OK ${FIRST_MARKER#TRANSIT_LINE_EDIT }"
