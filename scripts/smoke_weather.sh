#!/usr/bin/env bash
# Headless contract for the visual weather layer (docs/100 B-22, docs/101).
#
# Builds the debug GDExtension (the contract reads the world checksum), imports
# once with the usual single retry for a clean worktree, and runs
# `godot/weather_smoke.tscn` headless. It requires:
#   WEATHER status=ok checks=<n> clear=1 rain=1 snow=1 clamp=1 toggle=1
#   deterministic=1 readonly=1 i18n=1
# and `WEATHER_SMOKE status=ok`.
#
# The checks cover clear drawing nothing, rain/snow emitting and visible,
# intensity clamping and unknown tokens, the visuals toggle, the distance gate
# and camera follow, D-021 freeze, a deterministic day/seed forecast, an
# unchanged core world checksum, EN/DE labels, and `[gameplay] weather_visuals`
# persistence. No display or input is required.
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

if ! grep -qx 'WEATHER_SMOKE status=ok' <<<"$OUTPUT"; then
	echo "Weather smoke failed: no WEATHER_SMOKE status=ok marker" >&2
	exit 1
fi

printf '%s\n' "$LINE"
echo "WEATHER_SMOKE OK"
