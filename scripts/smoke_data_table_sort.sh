#!/usr/bin/env bash
# Read-only overlay data table deterministic column sort contract (Ctrl+T;
# docs/100 B-52, docs/101, docs/102, docs/57 §5.16).
#
# Boots the real world scene and drives the real data table panel across
# city/service/traffic/zones states, twice with isolated XDG_DATA_HOME:
#   DATA_TABLE_SORT status=ok checks=<n> column=1 asc=1 desc=1 filter=1 export=1 tie=1 focus=1 pad=1 i18n=1 readonly=1
#   DATA_TABLE_SORT_SMOKE OK
#
# Covers Default/ascending/descending chosen-column sort, numeric-aware and
# lexicographic comparison with stable original-row tie-breakers, filter+sort,
# grid/a11y/Copy/Export ordering consistency, overlay column changes and empty
# states, keyboard/pad/pointer/Tab/RTL focus behavior, EN/DE and bounded
# pseudo a11y copy, open reset, and unchanged store checksums/render checksum.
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
SMOKE_DIR="$(mktemp -d)"
trap 'rm -rf "$SMOKE_DIR"' EXIT

CONTRACT='^DATA_TABLE_SORT status=ok checks=[0-9]+ column=1 asc=1 desc=1 filter=1 export=1 tie=1 focus=1 pad=1 i18n=1 readonly=1$'

run_sort() {
	local log="$1"
	local data_dir="$2"
	local output
	local godot_status
	mkdir -p "$data_dir"
	set +e
	output="$(XDG_DATA_HOME="$data_dir" timeout 180s \
		"$GODOT_BIN" --headless --path "$ROOT/godot" \
		res://data_table_sort_smoke.tscn 2>&1)"
	godot_status=$?
	set -e
	printf '%s\n' "$output" >&2
	if [[ $godot_status -ne 0 ]]; then
		echo "Data table sort smoke failed: Godot exited with status $godot_status" >&2
		exit 1
	fi
	if grep -Fq '!base.' <<<"$output"; then
		echo "Data table sort smoke failed: missing translation key" >&2
		exit 1
	fi
	local marker
	marker="$(grep '^DATA_TABLE_SORT status=' <<<"$output" | tail -1 || true)"
	if [[ ! "$marker" =~ $CONTRACT ]]; then
		echo "Data table sort contract mismatch: ${marker:-no marker}" >&2
		exit 1
	fi
	printf '%s\n' "$marker" >"$log"
}

run_sort "$SMOKE_DIR/first.log" "$SMOKE_DIR/first_data"
run_sort "$SMOKE_DIR/second.log" "$SMOKE_DIR/second_data"

FIRST_MARKER="$(cat "$SMOKE_DIR/first.log")"
SECOND_MARKER="$(cat "$SMOKE_DIR/second.log")"
if [[ "$FIRST_MARKER" != "$SECOND_MARKER" ]]; then
	echo "Data table sort smoke failed: markers differ between runs" >&2
	echo "  first:  $FIRST_MARKER" >&2
	echo "  second: $SECOND_MARKER" >&2
	exit 1
fi

echo "$FIRST_MARKER"
echo "DATA_TABLE_SORT_SMOKE OK"
echo "DATA_TABLE_SORT_SMOKE status=ok"
