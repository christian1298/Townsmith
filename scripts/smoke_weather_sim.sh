#!/usr/bin/env bash
# Headless contract for weather effects on the simulation (docs/100, docs/101).
#
# Requires WEATHER_SIM status=ok ... summary=1 and WEATHER_SIM_SMOKE status=ok.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

echo "Building debug GDExtension..."
"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null

if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

set +e
OUTPUT="$(timeout 120s "$GODOT_BIN" --headless --path "$ROOT/godot" \
	res://weather_sim_smoke.tscn 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Weather simulation smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

LINE="$(grep '^WEATHER_SIM status=' <<<"$OUTPUT" | tail -1 || true)"
CONTRACT='^WEATHER_SIM status=ok checks=[0-9]+ rain=1 winter=1 neutral=1 determinism=1 toggle=1 i18n=1 summary=1$'
if [[ ! "$LINE" =~ $CONTRACT ]]; then
	echo "Weather simulation smoke contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi

if ! grep -qx 'WEATHER_SIM_SMOKE status=ok' <<<"$OUTPUT"; then
	echo "Weather simulation smoke failed: no WEATHER_SIM_SMOKE status=ok marker" >&2
	exit 1
fi

SECOND="$(timeout 120s "$GODOT_BIN" --headless --path "$ROOT/godot" \
	res://weather_sim_smoke.tscn 2>&1)"
if [[ "$LINE" != "$(grep '^WEATHER_SIM status=' <<<"$SECOND" | tail -1)" ]]; then
	echo "Weather simulation smoke failed: runs differ" >&2
	exit 1
fi
printf '%s\n' "$LINE"
echo "WEATHER_SIM_SMOKE OK"
