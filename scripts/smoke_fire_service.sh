#!/usr/bin/env bash
# Headless fire risk and response contract (docs/100 B-47).
#
# Boots the real world scene, builds three occupied homes and a workshop, adds
# a fire station, then drives `fire_ignite`/`fire_tick` for a covered and an
# uncovered incident, a save/load round-trip, and the EN/DE strings:
#
#   FIRE_SERVICE status=ok checks=<n> cover=1 risk=1 extinguish=1 uncovered=1 persist=1 i18n=1
#
# It proves the covered fire costs only the response fee, the uncovered one
# damages condition and stalls occupants, the risk is deterministic for the
# same seed/day, the incidents survive a save/load with the same checksum, and
# a city with no incident writes no `fire` object at all.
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
set +e
OUTPUT="$(timeout 240s "$GODOT_BIN" --headless --path "$ROOT/godot" \
	res://fire_service_smoke.tscn -- --fire-service-smoke 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"
if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Fire service smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
LINE="$(grep "FIRE_SERVICE " <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^FIRE_SERVICE\ status=ok\ checks=[0-9]+\ cover=1\ risk=1\ extinguish=1\ uncovered=1\ persist=1\ i18n=1$ ]]; then
	echo "Fire service contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
echo "FIRE_SERVICE_SMOKE status=ok"
