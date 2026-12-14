#!/usr/bin/env bash
# Headless contract for crime, police coverage, and the Safety row.
#
# Boots the real world scene, builds two distant homes and two job buildings in
# one settlement, attaches one police station (partial coverage), ticks 30
# days, attaches a second station (full coverage), and ticks 30 more. The crime
# rate must fall, the tax multiplier must be below 1 while crime is high, a
# fresh bridge and a police-free world must stay neutral, and the crime layer
# must survive save/load. The demand panel Safety row is checked in EN and DE.
#
# Success:
#   POLICE status=ok checks=<n> cover=1 crime=1 tax=1 neutral=1 persist=1 i18n=1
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

CONTRACT='^POLICE status=ok checks=[0-9]+ cover=1 crime=1 tax=1 neutral=1 persist=1 i18n=1$'

run_police() {
	local log="$1"
	local output
	local godot_status
	set +e
	output="$(XDG_DATA_HOME="$SMOKE_DIR/data" timeout 240s \
		"$GODOT_BIN" --headless --path "$ROOT/godot" res://police_smoke.tscn 2>&1)"
	godot_status=$?
	set -e
	printf '%s\n' "$output" >&2

	if [[ $godot_status -ne 0 ]]; then
		echo "Police smoke failed: Godot exited with status $godot_status" >&2
		exit 1
	fi
	if grep -Fq '!base.ui.' <<<"$output"; then
		echo "Police smoke failed: missing translation key" >&2
		exit 1
	fi

	local marker
	marker="$(grep '^POLICE status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$marker" ]]; then
		echo "Police smoke failed: no POLICE status marker" >&2
		exit 1
	fi
	if [[ ! "$marker" =~ $CONTRACT ]]; then
		echo "Police smoke contract mismatch: $marker" >&2
		exit 1
	fi

	printf '%s\n' "$marker" >"$log"
}

run_police "$SMOKE_DIR/first.marker"
run_police "$SMOKE_DIR/second.marker"

FIRST_MARKER="$(cat "$SMOKE_DIR/first.marker")"
SECOND_MARKER="$(cat "$SMOKE_DIR/second.marker")"
if [[ "$FIRST_MARKER" != "$SECOND_MARKER" ]]; then
	echo "Police smoke failed: markers differ between runs" >&2
	echo "  first:  $FIRST_MARKER" >&2
	echo "  second: $SECOND_MARKER" >&2
	exit 1
fi

echo "Checking EN/DE locale table..."
LOCALE_OUTPUT="$("$ROOT/scripts/check_locale.sh" "$ROOT/godot/world_i18n.gd")"
printf '%s\n' "$LOCALE_OUTPUT"
if ! grep -Fq 'status=ok' <<<"$LOCALE_OUTPUT"; then
	echo "Police smoke failed: locale table is not green" >&2
	exit 1
fi

echo "POLICE_SMOKE OK ${FIRST_MARKER#POLICE }"
