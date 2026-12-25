#!/usr/bin/env bash
# Headless contract for the server status panel Copy TSV / Export TSV actions
# (docs/05 §Server status panel).
#
# Runs `godot/server_status_export_smoke.tscn` headless twice under isolated
# temp XDG_DATA_HOME dirs and requires identical markers:
#
#   SERVER_STATUS_EXPORT status=ok checks=<n> copy=1 export=1 full=1 order=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1
#   SERVER_STATUS_EXPORT_SMOKE OK
#
# Covers exact EN/DE localized header/rows in fixed modeled order independent
# of payload order, `—` + localized Missing reasons, TSV escaping, the shared
# clipboard seam, atomic export/overwrite/directory/custom/default targets,
# row/byte caps and IO/empty refusals, focus/pad activation, bounded
# status/live/a11y text, and unchanged status state/socket counters.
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
CONTRACT='^SERVER_STATUS_EXPORT status=ok checks=[0-9]+ copy=1 export=1 full=1 order=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1$'

run_once() {
	local log="$1" data_dir="$2" output status marker
	mkdir -p "$data_dir"
	set +e
	output="$(XDG_DATA_HOME="$data_dir" timeout 180s \
		"$GODOT_BIN" --headless --path "$ROOT/godot" \
		res://server_status_export_smoke.tscn 2>&1)"
	status=$?
	set -e
	printf '%s\n' "$output" >&2
	if [[ $status -ne 0 ]]; then
		echo "Server status export smoke failed: Godot exited with status $status" >&2
		exit 1
	fi
	if grep -Eq 'SCRIPT ERROR|Parse Error|Failed to load script' <<<"$output"; then
		echo "Server status export smoke failed: script error or parse error in output" >&2
		exit 1
	fi
	if grep -Fq '!base.ui.' <<<"$output"; then
		echo "Server status export smoke failed: missing translation key" >&2
		exit 1
	fi
	if ! grep -Fqx 'SERVER_STATUS_EXPORT_SMOKE OK' <<<"$output"; then
		echo "Server status export smoke failed: no success marker" >&2
		exit 1
	fi
	marker="$(grep '^SERVER_STATUS_EXPORT status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$marker" || ! "$marker" =~ $CONTRACT ]]; then
		echo "Server status export contract mismatch: ${marker:-no marker}" >&2
		exit 1
	fi
	printf '%s\n' "$marker" >"$log"
}

run_once "$SMOKE_DIR/first.marker" "$SMOKE_DIR/data_first"
run_once "$SMOKE_DIR/second.marker" "$SMOKE_DIR/data_second"
if ! cmp -s "$SMOKE_DIR/first.marker" "$SMOKE_DIR/second.marker"; then
	echo "Server status export smoke failed: markers differ between runs" >&2
	echo "  first:  $(cat "$SMOKE_DIR/first.marker")" >&2
	echo "  second: $(cat "$SMOKE_DIR/second.marker")" >&2
	exit 1
fi
LOCALE_OUTPUT="$("$ROOT/scripts/check_locale.sh" "$ROOT/godot/world_i18n.gd")"
printf '%s\n' "$LOCALE_OUTPUT"
if ! grep -Fq 'status=ok' <<<"$LOCALE_OUTPUT"; then
	echo "Server status export smoke failed: locale table is not green" >&2
	exit 1
fi
echo "SERVER_STATUS_EXPORT_SMOKE OK $(cat "$SMOKE_DIR/first.marker")"
