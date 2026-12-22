#!/usr/bin/env bash
# Headless contract for the bus lines overview Copy / Export TSV actions in
# `godot/bus_lines.gd` (docs/56, docs/57, docs/102).
#
# Runs `godot/bus_lines_export_smoke.tscn` headless twice under isolated temp
# XDG_DATA_HOME dirs and requires:
#   BUS_LINES_EXPORT status=ok checks=<n> copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1
#   BUS_LINES_EXPORT_SMOKE status=ok
#
# The contract covers every modeled line in deterministic ascending-id order
# independent of payload order, scroll, and the 64-row display cap; localized
# 14-column TSV with route length, trips/day, daily capacity, aggregate
# ridership, and `—` + explicit missing reasons; tab/newline/quote/backslash
# escaping; clipboard seam plus honest headless fallback; atomic
# `user://exports/bus_lines_overview.tsv` overwrite/directory/default targets;
# row and byte caps with honest refusal codes; IO/empty/unavailable/hidden/
# closed refusals; focus/pad/keyboard/click activation; EN/DE/pseudo-bounded
# a11y; and an unchanged read-only line model.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"
if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi
if [[ ! -f "$ROOT/godot/bin/libtownsmith_core.so" ]]; then
	echo "Building debug GDExtension..."
	"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
fi
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

SMOKE_DIR="$(mktemp -d)"
trap 'rm -rf "$SMOKE_DIR"' EXIT
CONTRACT='^BUS_LINES_EXPORT status=ok checks=[0-9]+ copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1$'

run_once() {
	local log="$1" data_dir="$2" output status marker
	set +e
	output="$(XDG_DATA_HOME="$data_dir" timeout 240s \
		"$GODOT_BIN" --headless --fixed-fps 60 --path "$ROOT/godot" \
		res://bus_lines_export_smoke.tscn 2>&1)"
	status=$?
	set -e
	printf '%s\n' "$output" >&2
	if [[ $status -ne 0 ]]; then
		echo "Bus lines export smoke failed: Godot exited with status $status" >&2
		exit 1
	fi
	if grep -Fq '!base.ui.' <<<"$output"; then
		echo "Bus lines export smoke failed: missing translation key" >&2
		exit 1
	fi
	if ! grep -Fqx 'BUS_LINES_EXPORT_SMOKE status=ok' <<<"$output"; then
		echo "Bus lines export smoke failed: no success marker" >&2
		exit 1
	fi
	marker="$(grep '^BUS_LINES_EXPORT status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$marker" || ! "$marker" =~ $CONTRACT ]]; then
		echo "Bus lines export smoke contract mismatch: $marker" >&2
		exit 1
	fi
	printf '%s\n' "$marker" >"$log"
}

run_once "$SMOKE_DIR/first.marker" "$SMOKE_DIR/data_first"
run_once "$SMOKE_DIR/second.marker" "$SMOKE_DIR/data_second"
if ! cmp -s "$SMOKE_DIR/first.marker" "$SMOKE_DIR/second.marker"; then
	echo "Bus lines export smoke failed: markers differ between runs" >&2
	echo "  first:  $(cat "$SMOKE_DIR/first.marker")" >&2
	echo "  second: $(cat "$SMOKE_DIR/second.marker")" >&2
	exit 1
fi
LOCALE_OUTPUT="$("$ROOT/scripts/check_locale.sh" "$ROOT/godot/world_i18n.gd")"
printf '%s\n' "$LOCALE_OUTPUT"
if ! grep -Fq 'status=ok' <<<"$LOCALE_OUTPUT"; then
	echo "Bus lines export smoke failed: locale table is not green" >&2
	exit 1
fi
echo "BUS_LINES_EXPORT_SMOKE OK $(cat "$SMOKE_DIR/first.marker")"
