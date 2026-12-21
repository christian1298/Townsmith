#!/usr/bin/env bash
# Headless contract for bus line editor Copy / Export TSV.
#
# Success:
#   BUS_LINE_EXPORT status=ok checks=<n> copy=1 export=1 full=1 stops=1 schedule=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1
#   BUS_LINE_EXPORT_SMOKE OK ...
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
XDG_DATA_HOME="$SMOKE_DIR/data"
export XDG_DATA_HOME
CONTRACT='^BUS_LINE_EXPORT status=ok checks=[0-9]+ copy=1 export=1 full=1 stops=1 schedule=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1$'

run_once() {
	local log="$1" output status marker
	set +e
	output="$(XDG_DATA_HOME="$XDG_DATA_HOME" timeout 240s \
		"$GODOT_BIN" --headless --fixed-fps 60 --path "$ROOT/godot" \
		res://bus_line_export_smoke.tscn 2>&1)"
	status=$?
	set -e
	printf '%s\n' "$output" >&2
	if [[ $status -ne 0 ]]; then
		echo "Bus line export smoke failed: Godot exited with status $status" >&2
		exit 1
	fi
	if grep -Fq '!base.ui.' <<<"$output"; then
		echo "Bus line export smoke failed: missing translation key" >&2
		exit 1
	fi
	if ! grep -Fqx 'BUS_LINE_EXPORT_SMOKE status=ok' <<<"$output"; then
		echo "Bus line export smoke failed: no success marker" >&2
		exit 1
	fi
	marker="$(grep '^BUS_LINE_EXPORT status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$marker" || ! "$marker" =~ $CONTRACT ]]; then
		echo "Bus line export smoke contract mismatch: $marker" >&2
		exit 1
	fi
	printf '%s\n' "$marker" >"$log"
}

run_once "$SMOKE_DIR/first.marker"
run_once "$SMOKE_DIR/second.marker"
if ! cmp -s "$SMOKE_DIR/first.marker" "$SMOKE_DIR/second.marker"; then
	echo "Bus line export smoke failed: markers differ between runs" >&2
	echo "  first:  $(cat "$SMOKE_DIR/first.marker")" >&2
	echo "  second: $(cat "$SMOKE_DIR/second.marker")" >&2
	exit 1
fi
LOCALE_OUTPUT="$("$ROOT/scripts/check_locale.sh" "$ROOT/godot/world_i18n.gd")"
printf '%s\n' "$LOCALE_OUTPUT"
if ! grep -Fq 'status=ok' <<<"$LOCALE_OUTPUT"; then
	echo "Bus line export smoke failed: locale table is not green" >&2
	exit 1
fi
echo "BUS_LINE_EXPORT_SMOKE OK $(cat "$SMOKE_DIR/first.marker")"
