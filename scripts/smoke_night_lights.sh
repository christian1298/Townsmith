#!/usr/bin/env bash
# Headless contract for the warm night-window overlay (docs/100 B-52).
#
# Builds the debug GDExtension if missing, imports once with the usual retry,
# and runs `godot/night_lights_smoke.tscn` headless twice. It requires:
#   NIGHT_LIGHTS status=ok checks=<n> noon=1 midnight=1 construction=1 dim=1 off=1 stable=1
# and byte-identical markers/state across the two runs.
#
# The checks cover noon off, midnight warm windows, construction dark,
# unoccupied homes dimmer than occupied ones, day_night disabled off, the
# dusk->midnight->dawn fade, weather dimming, photo-mode filters keeping the
# lights visible, deterministic/stable output, and unchanged simulation
# checksums.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

if [[ ! -f "$ROOT/godot/bin/libtownsmith_core.so" ]]; then
	echo "GDExtension library missing; building debug..." >&2
	"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
fi

if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

run() {
	timeout 120s "$GODOT_BIN" --headless --path "$ROOT/godot" \
		res://night_lights_smoke.tscn 2>&1
}

set +e
FIRST="$(run)"
STATUS_A=$?
SECOND="$(run)"
STATUS_B=$?
set -e
printf '%s\n' "$FIRST" >&2
if [[ $STATUS_A -ne 0 || $STATUS_B -ne 0 ]]; then
	printf '%s\n' "$SECOND" >&2
	echo "Night lights smoke failed: exit status first=$STATUS_A second=$STATUS_B" >&2
	exit 1
fi
LINE_A="$(grep '^NIGHT_LIGHTS ' <<<"$FIRST" | tail -1 || true)"
LINE_B="$(grep '^NIGHT_LIGHTS ' <<<"$SECOND" | tail -1 || true)"
CONTRACT='^NIGHT_LIGHTS status=ok checks=[0-9]+ noon=1 midnight=1 construction=1 dim=1 off=1 stable=1$'
if [[ ! "$LINE_A" =~ $CONTRACT ]]; then
	printf '%s\n' "$SECOND" >&2
	echo "Night lights smoke contract mismatch: ${LINE_A:-no marker}" >&2
	exit 1
fi
if [[ "$LINE_A" != "$LINE_B" ]]; then
	printf '%s\n' "$SECOND" >&2
	echo "Night lights smoke failed: runs differ" >&2
	exit 1
fi
if ! grep -q '^NIGHT_LIGHTS ' <<<"$SECOND"; then
	echo "Night lights smoke failed: second run produced no marker" >&2
	exit 1
fi
printf '%s\n' "$LINE_A"
