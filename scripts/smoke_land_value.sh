#!/usr/bin/env bash
# Land value and rent panel contract (Ctrl+V; docs/100 B-63, docs/101, docs/02).
#
# Builds the debug GDExtension, imports once with the usual clean-worktree
# retry, and runs `godot/land_value_smoke.tscn` headless twice under isolated
# temp XDG_DATA_HOME directories so save/load never touches the developer's
# slots. Both runs must print exactly the same marker:
#   LAND_VALUE_UI status=ok checks=<n> open=1 rows=1 signals=1 pad=1 persist=1 i18n=1
#
# The checks cover the neutral baseline, per-settlement rows and bands, ranked
# driver signals, EN/DE labels and bounded a11y names, keyboard/pad focus and
# modal swallowing, save/load persistence, the 1 Hz open-panel refresh, the
# deduped drop-band toast, photo-mode hiding, and the tracked per-settlement
# crime safety + land-value penalty policy across cell/cached parity, fallback,
# read-only checksums, and save/load.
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

SMOKE_DIR="$(mktemp -d)"
trap 'rm -rf "$SMOKE_DIR"' EXIT

CONTRACT='^LAND_VALUE_UI status=ok checks=[0-9]+ open=1 rows=1 signals=1 pad=1 persist=1 i18n=1$'

run_land_value() {
	local data_home="$1"
	local log="$2"
	local output
	local godot_status
	set +e
	output="$(XDG_DATA_HOME="$data_home" timeout 180s \
		"$GODOT_BIN" --headless --path "$ROOT/godot" res://land_value_smoke.tscn 2>&1)"
	godot_status=$?
	set -e
	printf '%s\n' "$output"

	if [[ $godot_status -ne 0 ]]; then
		echo "Land value smoke failed: Godot exited with status $godot_status" >&2
		exit 1
	fi

	local line
	line="$(grep '^LAND_VALUE_UI status=' <<<"$output" | tail -1 || true)"
	if [[ ! "$line" =~ $CONTRACT ]]; then
		echo "Land value smoke contract mismatch: ${line:-no marker}" >&2
		exit 1
	fi
	printf '%s\n' "$line" >"$log"
}

mkdir -p "$SMOKE_DIR/data-first" "$SMOKE_DIR/data-second"
run_land_value "$SMOKE_DIR/data-first" "$SMOKE_DIR/first.marker"
run_land_value "$SMOKE_DIR/data-second" "$SMOKE_DIR/second.marker"

FIRST_MARKER="$(cat "$SMOKE_DIR/first.marker")"
SECOND_MARKER="$(cat "$SMOKE_DIR/second.marker")"
if [[ "$FIRST_MARKER" != "$SECOND_MARKER" ]]; then
	echo "Land value smoke failed: markers differ between runs" >&2
	echo "  first:  $FIRST_MARKER" >&2
	echo "  second: $SECOND_MARKER" >&2
	exit 1
fi

echo "LAND_VALUE_UI_SMOKE OK"
