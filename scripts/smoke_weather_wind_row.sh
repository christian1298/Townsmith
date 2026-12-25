#!/usr/bin/env bash
# Headless contract for the deterministic wind row in the F1 Season & weather
# dashboard section (docs/100 B-100/B-111, docs/101, docs/102).
#
# Builds the debug GDExtension, imports once (with the usual single retry for a
# clean worktree), runs the fixture scene twice headless in isolated user data
# directories, requires the same marker both times, and checks the EN/DE
# locale table.
#
# Success:
#   WEATHER_WIND_ROW status=ok checks=<n> direction=1 speed=1 calm=1 off=1 focus=1 pad=1 i18n=1 readonly=1
#   WEATHER_WIND_ROW_SMOKE status=ok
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

SMOKE_DIR="$(mktemp -d)"
trap 'rm -rf "$SMOKE_DIR"' EXIT

CONTRACT='^WEATHER_WIND_ROW status=ok checks=[0-9]+ direction=1 speed=1 calm=1 off=1 focus=1 pad=1 i18n=1 readonly=1$'

run_fixture() {
	local log="$1"
	local data_dir="$2"
	local output
	local godot_status
	set +e
	output="$(XDG_DATA_HOME="$data_dir" timeout 180s \
		"$GODOT_BIN" --headless --path "$ROOT/godot" \
		res://weather_wind_row_smoke.tscn 2>&1)"
	godot_status=$?
	set -e
	printf '%s\n' "$output" >&2

	if [[ $godot_status -ne 0 ]]; then
		echo "Weather wind row smoke failed: Godot exited with status $godot_status" >&2
		exit 1
	fi
	if grep -Fq '!base.ui.' <<<"$output"; then
		echo "Weather wind row smoke failed: missing translation key" >&2
		exit 1
	fi

	local marker
	marker="$(grep '^WEATHER_WIND_ROW status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$marker" ]]; then
		echo "Weather wind row smoke failed: no WEATHER_WIND_ROW status marker" >&2
		exit 1
	fi
	if [[ ! "$marker" =~ $CONTRACT ]]; then
		echo "Weather wind row smoke contract mismatch: $marker" >&2
		exit 1
	fi
	if ! grep -qx 'WEATHER_WIND_ROW_SMOKE status=ok' <<<"$output"; then
		echo "Weather wind row smoke failed: no WEATHER_WIND_ROW_SMOKE status=ok marker" >&2
		exit 1
	fi

	printf '%s\n' "$marker" >"$log"
}

mkdir -p "$SMOKE_DIR/data_first" "$SMOKE_DIR/data_second"
run_fixture "$SMOKE_DIR/first.marker" "$SMOKE_DIR/data_first"
run_fixture "$SMOKE_DIR/second.marker" "$SMOKE_DIR/data_second"

FIRST_MARKER="$(cat "$SMOKE_DIR/first.marker")"
SECOND_MARKER="$(cat "$SMOKE_DIR/second.marker")"
if [[ "$FIRST_MARKER" != "$SECOND_MARKER" ]]; then
	echo "Weather wind row smoke failed: markers differ between runs" >&2
	echo "  first:  $FIRST_MARKER" >&2
	echo "  second: $SECOND_MARKER" >&2
	exit 1
fi

echo "Checking EN/DE locale table..."
LOCALE_OUTPUT="$("$ROOT/scripts/check_locale.sh" "$ROOT/godot/world_i18n.gd")"
printf '%s\n' "$LOCALE_OUTPUT"
if ! grep -Fq 'status=ok' <<<"$LOCALE_OUTPUT"; then
	echo "Weather wind row smoke failed: locale table is not green" >&2
	exit 1
fi

printf '%s\n' "$FIRST_MARKER"
echo "WEATHER_WIND_ROW_SMOKE status=ok"
echo "WEATHER_WIND_ROW_SMOKE OK"
