#!/usr/bin/env bash
# Light/Dark theme contract for the hand-styled UI surfaces (docs/13 §7.1/§7.2,
# docs/102 §4).
#
# Builds the debug GDExtension when missing, imports once with the usual
# clean-worktree retry, and runs `godot/light_mode_smoke.tscn` twice headless at
# 1920x1080 under isolated XDG directories. Both runs must print the same
# deterministic marker:
#   LIGHT_MODE status=ok checks=<n> menu=1 settings=1 catalog=1 district=1 placement=1 campaign=1 panels=1 pause=1 controls=1 mods=1 light_start=1 switch=1 hc=1 contrast=1 restore=1
#
# The scene builds the main menu, its Settings overlay, the Build catalog, the
# District overview, the Placement preview, the First Settlement campaign
# header, the five F1 dashboard sub-panels, the pause menu, the controls help,
# and the mod manager in Dark, pins their dark tokens, previews Light and then
# High contrast through the Settings row path, requires every fixed surface to
# change in each mode and every text pair to clear WCAG AA, reopens the pause
# menu while Light is already active (the captured-constant regression), then
# switches back to Dark and requires the opening colours.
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

if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

SMOKE_DIR="$(mktemp -d)"
trap 'rm -rf "$SMOKE_DIR"' EXIT

CONTRACT='^LIGHT_MODE status=ok checks=[0-9]+ menu=1 settings=1 catalog=1 district=1 placement=1 campaign=1 panels=1 pause=1 controls=1 mods=1 light_start=1 switch=1 hc=1 contrast=1 restore=1$'

run_once() {
	local log="$1"
	local data="$2"
	local status
	mkdir -p "$data"
	set +e
	XDG_DATA_HOME="$data" timeout 180s \
		"$GODOT_BIN" --headless --fixed-fps 60 --path "$ROOT/godot" \
		res://light_mode_smoke.tscn >"$log" 2>&1
	status=$?
	set -e
	if [[ $status -ne 0 ]]; then
		cat "$log" >&2
		echo "Light mode smoke failed: Godot exited with status $status" >&2
		exit 1
	fi
	grep '^LIGHT_MODE ' "$log" | tail -1 || true
}

FIRST="$(run_once "$SMOKE_DIR/first.log" "$SMOKE_DIR/xdg-first")"
SECOND="$(run_once "$SMOKE_DIR/second.log" "$SMOKE_DIR/xdg-second")"

if [[ -z "$FIRST" ]]; then
	echo "Light mode smoke failed: no LIGHT_MODE marker" >&2
	cat "$SMOKE_DIR/first.log" >&2
	exit 1
fi
if [[ "$FIRST" != "$SECOND" ]]; then
	echo "Light mode smoke failed: the two runs differ" >&2
	echo "  first:  $FIRST" >&2
	echo "  second: $SECOND" >&2
	exit 1
fi
if [[ ! "$FIRST" =~ $CONTRACT ]]; then
	echo "Light mode smoke contract mismatch: $FIRST" >&2
	exit 1
fi

echo "$FIRST"
echo "LIGHT_MODE_SMOKE OK"
