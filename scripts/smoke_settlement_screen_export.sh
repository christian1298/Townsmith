#!/usr/bin/env bash
# Production settlement screen Copy / Export TSV contract.
#
# Runs `godot/settlement_screen.tscn --smoke-export` headless twice under
# isolated temp XDG_DATA_HOME dirs and requires one pinned marker per run:
#   SETTLEMENT_SCREEN_EXPORT status=ok checks=<n> copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1
#
# The contract covers the FULL settlement store exported in ascending id order
# independent of the visible page, selection, or scroll; 14 locale-labeled
# columns with `—` + explicit reasons for absent fields; TSV quoting for tabs,
# newlines, carriage returns, quotes, and backslashes; atomic
# `user://exports/settlements.tsv` overwrite/dir targets with an injected test
# directory; row and byte bounds; empty/unavailable/IO refusals; Copy/Export
# reachable in the existing focus ring (Tab, Enter/Space/A, click, pad) with a
# visible polite status line; EN/DE + pseudo-bounded a11y; Reduced-motion
# instant status; and unchanged settlement store/checksum, page, selection, and
# save state.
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
CONTRACT='^SETTLEMENT_SCREEN_EXPORT status=ok checks=[0-9]+ copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1$'

run_once() {
	local log="$1" data_dir="$2" output status marker
	set +e
	output="$(XDG_DATA_HOME="$data_dir" timeout 180s \
		"$GODOT_BIN" --headless --path "$ROOT/godot" \
		res://settlement_screen.tscn -- --smoke-export 2>&1)"
	status=$?
	set -e
	printf '%s\n' "$output" >&2
	if [[ $status -ne 0 ]]; then
		echo "Settlement export smoke failed: Godot exited with status $status" >&2
		exit 1
	fi
	if grep -Fq '!base.ui.' <<<"$output"; then
		echo "Settlement export smoke failed: missing translation key" >&2
		exit 1
	fi
	if grep -Fq 'SETTLEMENT_SCREEN_EXPORT_FAIL' <<<"$output"; then
		echo "Settlement export smoke failed: a failure marker was printed" >&2
		exit 1
	fi
	marker="$(grep '^SETTLEMENT_SCREEN_EXPORT status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$marker" || ! "$marker" =~ $CONTRACT ]]; then
		echo "Settlement export smoke contract mismatch: $marker" >&2
		exit 1
	fi
	printf '%s\n' "$marker" >"$log"
}

run_once "$SMOKE_DIR/first.marker" "$SMOKE_DIR/data_first"
run_once "$SMOKE_DIR/second.marker" "$SMOKE_DIR/data_second"
if ! cmp -s "$SMOKE_DIR/first.marker" "$SMOKE_DIR/second.marker"; then
	echo "Settlement export smoke failed: markers differ between runs" >&2
	echo "  first:  $(cat "$SMOKE_DIR/first.marker")" >&2
	echo "  second: $(cat "$SMOKE_DIR/second.marker")" >&2
	exit 1
fi
LOCALE_OUTPUT="$("$ROOT/scripts/check_locale.sh" "$ROOT/godot/world_i18n.gd")"
printf '%s\n' "$LOCALE_OUTPUT"
if ! grep -Fq 'status=ok' <<<"$LOCALE_OUTPUT"; then
	echo "Settlement export smoke failed: locale table is not green" >&2
	exit 1
fi
echo "SETTLEMENT_SCREEN_EXPORT_SMOKE OK $(cat "$SMOKE_DIR/first.marker")"
