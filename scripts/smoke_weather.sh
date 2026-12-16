#!/usr/bin/env bash
# Headless contract for the visual weather layer (docs/100 B-22, docs/101).
#
# Builds the debug GDExtension (the contract reads the world checksum), imports
# once with the usual single retry for a clean worktree, and runs
# `godot/weather_smoke.tscn` headless. It requires:
#   WEATHER status=ok checks=<n> clear=1 rain=1 snow=1 clamp=1 toggle=1
#   deterministic=1 readonly=1 i18n=1
#   WEATHER_WIND status=ok checks=<n> deterministic=1 bounded=1 neutral=1
#   rain=1 snow=1 day=1 season=1 seed=1 freeze=1 readonly=1 max_speed=5.0
#   WEATHER_FORECAST status=ok checks=<n> next=3 disabled=1 i18n=1 a11y=1 stable=1
# and `WEATHER_SMOKE status=ok`.
#
# The checks cover clear drawing nothing, rain/snow emitting and visible,
# intensity clamping and unknown tokens, the visuals toggle, the distance gate
# and camera follow, D-021 freeze, a deterministic day/seed forecast, an
# unchanged core world checksum, EN/DE labels, `[gameplay] weather_visuals`
# persistence, the compact next-3-days HUD line (schedule match, hidden when
# the visuals are off, EN/DE, screen-reader sentence, stable twice), and the
# deterministic wind vector applied to rain/snow directions and horizontal
# gravity (bounded, season/day/seed-sensitive, neutral when clear).
# No display or input is required.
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

set +e
OUTPUT="$(timeout 120s "$GODOT_BIN" --headless --path "$ROOT/godot" \
	res://weather_smoke.tscn 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Weather smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

LINE="$(grep '^WEATHER status=' <<<"$OUTPUT" | tail -1 || true)"
CONTRACT='^WEATHER status=ok checks=[0-9]+ clear=1 rain=1 snow=1 clamp=1 toggle=1 deterministic=1 readonly=1 i18n=1$'
if [[ ! "$LINE" =~ $CONTRACT ]]; then
	echo "Weather smoke contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi

# Deterministic wind-driven particle drift: bounded horizontal vector from
# day/season/seed, neutral when clear, applied to rain and snow emitters.
WIND_LINE="$(grep '^WEATHER_WIND status=' <<<"$OUTPUT" | tail -1 || true)"
WIND_CONTRACT='^WEATHER_WIND status=ok checks=[0-9]+ deterministic=1 bounded=1 neutral=1 rain=1 snow=1 day=1 season=1 seed=1 freeze=1 readonly=1 max_speed=5\.0$'
if [[ ! "$WIND_LINE" =~ $WIND_CONTRACT ]]; then
	echo "Weather wind contract mismatch: ${WIND_LINE:-no marker}" >&2
	exit 1
fi

# Short HUD forecast line: next 3 days from the same deterministic schedule,
# hidden with the visuals off, EN/DE + screen-reader text, stable twice.
FORECAST_LINE="$(grep '^WEATHER_FORECAST status=' <<<"$OUTPUT" | tail -1 || true)"
FORECAST_CONTRACT='^WEATHER_FORECAST status=ok checks=[0-9]+ next=3 disabled=1 i18n=1 a11y=1 stable=1$'
if [[ ! "$FORECAST_LINE" =~ $FORECAST_CONTRACT ]]; then
	echo "Weather forecast contract mismatch: ${FORECAST_LINE:-no marker}" >&2
	exit 1
fi

if ! grep -qx 'WEATHER_SMOKE status=ok' <<<"$OUTPUT"; then
	echo "Weather smoke failed: no WEATHER_SMOKE status=ok marker" >&2
	exit 1
fi

printf '%s\n' "$LINE"
printf '%s\n' "$WIND_LINE"
printf '%s\n' "$FORECAST_LINE"
echo "WEATHER_SMOKE OK"
