#!/usr/bin/env bash
# Headless contract for the F1 Construction queue deterministic sort selector
# (Default, ID, ETA, Phase) layered on the read-only status filter.
#
# Builds the debug GDExtension, imports once with the usual clean-worktree
# retry, runs `godot/construction_queue_sort_smoke.tscn` twice under isolated
# XDG_DATA_HOME directories, requires the exact marker contract and identical
# output, and checks the EN/DE world table.
#
# Success:
#   CONSTRUCTION_SORT status=ok checks=<n> default=1 id=1 eta=1 phase=1 filters=1 cap=1 focus=1 pad=1 empty=1 i18n=1 readonly=1
#   CONSTRUCTION_SORT_SMOKE status=ok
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

CONTRACT='^CONSTRUCTION_SORT status=ok checks=[0-9]+ default=1 id=1 eta=1 phase=1 filters=1 cap=1 focus=1 pad=1 empty=1 i18n=1 readonly=1$'

run_sort() {
	local log="$1"
	local data_dir="$2"
	local output
	local godot_status
	set +e
	output="$(XDG_DATA_HOME="$data_dir" timeout 180s \
		"$GODOT_BIN" --headless --path "$ROOT/godot" \
		res://construction_queue_sort_smoke.tscn 2>&1)"
	godot_status=$?
	set -e
	printf '%s\n' "$output" >&2

	if [[ $godot_status -ne 0 ]]; then
		echo "Construction queue sort smoke failed: Godot exited with status $godot_status" >&2
		exit 1
	fi
	if grep -Fq '!base.ui.' <<<"$output"; then
		echo "Construction queue sort smoke failed: missing translation key" >&2
		exit 1
	fi
	local marker
	marker="$(grep '^CONSTRUCTION_SORT status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$marker" ]]; then
		echo "Construction queue sort smoke failed: no CONSTRUCTION_SORT status marker" >&2
		exit 1
	fi
	if [[ ! "$marker" =~ $CONTRACT ]]; then
		echo "Construction queue sort smoke contract mismatch: $marker" >&2
		exit 1
	fi
	if ! grep -Fxq 'CONSTRUCTION_SORT_SMOKE status=ok' <<<"$output"; then
		echo "Construction queue sort smoke failed: missing CONSTRUCTION_SORT_SMOKE status=ok" >&2
		exit 1
	fi
	printf '%s\n' "$marker" >"$log"
}

mkdir -p "$SMOKE_DIR/first_data" "$SMOKE_DIR/second_data"
run_sort "$SMOKE_DIR/first.log" "$SMOKE_DIR/first_data"
run_sort "$SMOKE_DIR/second.log" "$SMOKE_DIR/second_data"

FIRST_MARKER="$(cat "$SMOKE_DIR/first.log")"
SECOND_MARKER="$(cat "$SMOKE_DIR/second.log")"
if [[ "$FIRST_MARKER" != "$SECOND_MARKER" ]]; then
	echo "Construction queue sort smoke failed: markers differ between runs" >&2
	echo "  first:  $FIRST_MARKER" >&2
	echo "  second: $SECOND_MARKER" >&2
	exit 1
fi

echo "Checking EN/DE locale table..."
LOCALE_OUTPUT="$("$ROOT/scripts/check_locale.sh" "$ROOT/godot/world_i18n.gd")"
printf '%s\n' "$LOCALE_OUTPUT"
if ! grep -Fq 'status=ok' <<<"$LOCALE_OUTPUT"; then
	echo "Construction queue sort smoke failed: locale table is not green" >&2
	exit 1
fi

echo "$FIRST_MARKER"
echo "CONSTRUCTION_SORT_SMOKE status=ok"
