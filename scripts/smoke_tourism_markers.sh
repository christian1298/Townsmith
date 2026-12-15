#!/usr/bin/env bash
# Headless contract for read-only tourism attraction markers (docs/100 B-63).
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

XDG_DATA_HOME="$(mktemp -d)"
trap 'rm -rf "$XDG_DATA_HOME"' EXIT

run() {
	local output status
	set +e
	output="$(XDG_DATA_HOME="$XDG_DATA_HOME" timeout 180s \
		"$GODOT_BIN" --headless --path "$ROOT/godot" \
		res://tourism_markers_smoke.tscn -- --tourism-markers-smoke 2>&1)"
	status=$?
	set -e
	if [[ $status -ne 0 ]]; then
		printf '%s\n' "$output" >&2
		echo "Tourism markers smoke failed: Godot exited with status $status" >&2
		exit 1
	fi
	if grep -Fq '!base.ui.' <<<"$output"; then
		printf '%s\n' "$output" >&2
		echo "Tourism markers smoke failed: missing translation key" >&2
		exit 1
	fi
	grep '^TOURISM_MARKERS ' <<<"$output" | tail -1 || true
}

LINE_A="$(run)"
LINE_B="$(run)"
if [[ ! "$LINE_A" =~ ^TOURISM_MARKERS\ status=ok\ checks=[0-9]+\ markers=1\ empty=1\ legend=1\ readonly=1\ pad=1\ i18n=1$ ]]; then
	echo "Tourism markers smoke contract mismatch: ${LINE_A:-no marker}" >&2
	exit 1
fi
if [[ "$LINE_A" != "$LINE_B" ]]; then
	echo "Tourism markers smoke failed: runs differ" >&2
	echo "  first:  $LINE_A" >&2
	echo "  second: $LINE_B" >&2
	exit 1
fi
printf '%s\n' "$LINE_A"
echo "TOURISM_MARKERS_SMOKE status=ok"
