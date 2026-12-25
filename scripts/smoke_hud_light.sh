#!/usr/bin/env bash
# HUD Light/Dark theme contract (docs/13 §7.1/§7.2, docs/102 §4.2).
#
# Builds the debug GDExtension when missing, imports once with the usual
# clean-worktree retry, and runs the headless HUD theme scene at 1920x1080
# under isolated XDG directories. Both runs must print the same deterministic
# marker:
#   HUD_LIGHT status=ok checks=<n> hud=1 chips=1 time=1 minimap=1 toast=1 switch=1 hc=1 layout=1 contrast=1 readonly=1
#
# The scene boots the real world, pins the dark HUD colours, switches to the
# light theme live, requires the next HUD refresh to recolour every surface,
# keeps the layout/bounds identical (#1269/#1272), audits HUD contrast in both
# modes, restores dark, and proves no store, checksum, or save changed.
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

run_once() {
	local log="$1"
	local status
	set +e
	XDG_DATA_HOME="$SMOKE_DIR/xdg" timeout 180s \
		"$GODOT_BIN" --headless --fixed-fps 60 --path "$ROOT/godot" \
		res://hud_light_smoke.tscn >"$log" 2>&1
	status=$?
	set -e
	if [[ $status -ne 0 ]]; then
		cat "$log" >&2
		echo "HUD light smoke failed: Godot exited with status $status" >&2
		exit 1
	fi
	grep '^HUD_LIGHT ' "$log" | tail -1 || true
}

FIRST="$(run_once "$SMOKE_DIR/first.log")"
SECOND="$(run_once "$SMOKE_DIR/second.log")"

if [[ -z "$FIRST" ]]; then
	echo "HUD light smoke failed: no HUD_LIGHT marker" >&2
	cat "$SMOKE_DIR/first.log" >&2
	exit 1
fi
if [[ "$FIRST" != "$SECOND" ]]; then
	echo "HUD light smoke failed: the two runs differ" >&2
	echo "  first:  $FIRST" >&2
	echo "  second: $SECOND" >&2
	exit 1
fi

CONTRACT='^HUD_LIGHT status=ok checks=[0-9]+ hud=1 chips=1 time=1 minimap=1 toast=1 switch=1 hc=1 layout=1 contrast=1 readonly=1$'
if [[ ! "$FIRST" =~ $CONTRACT ]]; then
	echo "HUD light smoke contract mismatch: $FIRST" >&2
	exit 1
fi

echo "$FIRST"
echo "HUD_LIGHT_SMOKE OK"
