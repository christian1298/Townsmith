#!/usr/bin/env bash
# Headless contract for deterministic wet-surface shading (docs/02, docs/57,
# docs/102).
#
# Builds the debug GDExtension if missing, imports once with the usual clean
# worktree retry, and runs `godot/weather_wet_surface_smoke.tscn` headless
# twice under an isolated XDG_DATA_HOME. It requires identical:
#   WET_SURFACE status=ok checks=<n> dry=1 wet=1 ramp=1 dryout=1 off=1
#     photo=1 restore=1 readonly=1 i18n=1
# and `WET_SURFACE_SMOKE status=ok`.
#
# The checks cover the pure wetness rule (dry baseline, rain ramp/cap, snow,
# drying decay, edges), the live world's bound road tier/avenue line/terrain
# materials (in-place bounded shading, exact baseline restore), Weather visuals
# Off suppression, photo-mode and D-021 pause freezes, Reduced motion,
# reset/exit restore, unchanged core checksums/save surface, and EN/DE labels.
# No display or input is required.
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

XDG_DATA_HOME="$(mktemp -d)"
trap 'rm -rf "$XDG_DATA_HOME"' EXIT

run() {
	timeout 180s env XDG_DATA_HOME="$XDG_DATA_HOME" "$GODOT_BIN" \
		--headless --path "$ROOT/godot" \
		res://weather_wet_surface_smoke.tscn 2>&1
}

set +e
FIRST="$(run)"
STATUS_A=$?
SECOND="$(run)"
STATUS_B=$?
set -e
printf '%s\n' "$FIRST"

if [[ $STATUS_A -ne 0 || $STATUS_B -ne 0 ]]; then
	printf '%s\n' "$SECOND" >&2
	echo "Wet-surface smoke failed: exit status first=$STATUS_A second=$STATUS_B" >&2
	exit 1
fi

LINE_A="$(grep '^WET_SURFACE status=' <<<"$FIRST" | tail -1 || true)"
LINE_B="$(grep '^WET_SURFACE status=' <<<"$SECOND" | tail -1 || true)"
CONTRACT='^WET_SURFACE status=ok checks=[0-9]+ dry=1 wet=1 ramp=1 dryout=1 off=1 photo=1 restore=1 readonly=1 i18n=1$'
if [[ ! "$LINE_A" =~ $CONTRACT ]]; then
	printf '%s\n' "$SECOND" >&2
	echo "Wet-surface smoke contract mismatch: ${LINE_A:-no marker}" >&2
	exit 1
fi
if [[ "$LINE_A" != "$LINE_B" ]]; then
	printf '%s\n' "$SECOND" >&2
	echo "Wet-surface smoke failed: runs differ" >&2
	exit 1
fi
if ! grep -qx 'WET_SURFACE_SMOKE status=ok' <<<"$FIRST" \
		|| ! grep -qx 'WET_SURFACE_SMOKE status=ok' <<<"$SECOND"; then
	echo "Wet-surface smoke failed: missing WET_SURFACE_SMOKE status=ok" >&2
	exit 1
fi
if ! grep -q '^WET_SURFACE status=ok ' <<<"$SECOND"; then
	echo "Wet-surface smoke failed: second run produced no marker" >&2
	exit 1
fi

echo "$LINE_A"
echo "WET_SURFACE_SMOKE status=ok"
