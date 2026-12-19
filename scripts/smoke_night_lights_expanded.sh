#!/usr/bin/env bash
# Headless contract for expanded night window lights (civic/industrial kinds,
# deterministic caps, lifecycle, weather/day-night, and unchanged state).
#
# Builds the debug GDExtension if missing, imports once with the usual retry,
# and runs `godot/night_lights_expanded_smoke.tscn` headless twice. It requires:
#   NIGHT_LIGHTS_EXPANDED status=ok checks=<n> real=1 residential=1
#   commercial=1 industrial=1 civic=1 construction=1 park=1 caps=1 daynight=1
#   weather=1 lifecycle=1 snapshot=1 readonly=1 photo=1
# and byte-identical markers across the two runs. The existing
# `NIGHT_LIGHTS` marker contract remains in `smoke_night_lights.sh`.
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
	timeout 180s "$GODOT_BIN" --headless --path "$ROOT/godot" \
		res://night_lights_expanded_smoke.tscn 2>&1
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
	echo "Expanded night lights smoke failed: exit status first=$STATUS_A second=$STATUS_B" >&2
	exit 1
fi
LINE_A="$(grep '^NIGHT_LIGHTS_EXPANDED ' <<<"$FIRST" | tail -1 || true)"
LINE_B="$(grep '^NIGHT_LIGHTS_EXPANDED ' <<<"$SECOND" | tail -1 || true)"
CONTRACT='^NIGHT_LIGHTS_EXPANDED status=ok checks=[0-9]+ real=1 residential=1 commercial=1 industrial=1 civic=1 construction=1 park=1 caps=1 daynight=1 weather=1 lifecycle=1 snapshot=1 readonly=1 photo=1$'
if [[ ! "$LINE_A" =~ $CONTRACT ]]; then
	printf '%s\n' "$SECOND" >&2
	echo "Expanded night lights smoke contract mismatch: ${LINE_A:-no marker}" >&2
	exit 1
fi
if [[ "$LINE_A" != "$LINE_B" ]]; then
	printf '%s\n' "$SECOND" >&2
	echo "Expanded night lights smoke failed: runs differ" >&2
	exit 1
fi
if ! grep -q '^NIGHT_LIGHTS_EXPANDED ' <<<"$SECOND"; then
	echo "Expanded night lights smoke failed: second run produced no marker" >&2
	exit 1
fi
printf '%s\n' "$LINE_A"
