#!/usr/bin/env bash
# Headless contract for the standalone chat panel **Export TSV** action
# (docs/05 §Chat panel).
#
# Runs `godot/chat_panel_export_smoke.tscn` twice under isolated temp
# XDG_DATA_HOME dirs and requires identical markers:
#
#   CHAT_EXPORT status=ok checks=<n> copy=1 export=1 full=1 order=1 escape=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1
#   CHAT_EXPORT_SMOKE status=ok
#
# Covers exact EN/DE localized header/rows in ascending sequence order
# independent of paging/selection/ignore state, TSV quoting, atomic
# export/overwrite/directory/default targets, row/byte caps and
# hidden/empty/IO refusals, the shared clipboard seam, Copy/Export focus and
# keyboard/pad activation, bounded status/live/a11y text, and unchanged chat
# state/wire commands.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-/home/chris/.local/bin/godot}"
if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	if command -v godot >/dev/null 2>&1; then
		GODOT_BIN="godot"
	else
		echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
		exit 2
	fi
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
CONTRACT='^CHAT_EXPORT status=ok checks=[0-9]+ copy=1 export=1 full=1 order=1 escape=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1$'

run_once() {
	local log="$1" data_dir="$2" output status marker
	set +e
	output="$(XDG_DATA_HOME="$data_dir" timeout 180s \
		"$GODOT_BIN" --headless --fixed-fps 60 --path "$ROOT/godot" \
		res://chat_panel_export_smoke.tscn 2>&1)"
	status=$?
	set -e
	printf '%s\n' "$output" >&2
	if [[ $status -ne 0 ]]; then
		echo "Chat export smoke failed: Godot exited with status $status" >&2
		exit 1
	fi
	if grep -Eq 'SCRIPT ERROR|Parse Error|Failed to load script' <<<"$output"; then
		echo "Chat export smoke failed: script error or parse error in output" >&2
		exit 1
	fi
	if grep -Fq '!base.ui.' <<<"$output"; then
		echo "Chat export smoke failed: missing translation key" >&2
		exit 1
	fi
	if ! grep -Fqx 'CHAT_EXPORT_SMOKE status=ok' <<<"$output"; then
		echo "Chat export smoke failed: no success marker" >&2
		exit 1
	fi
	marker="$(grep '^CHAT_EXPORT status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$marker" || ! "$marker" =~ $CONTRACT ]]; then
		echo "Chat export smoke contract mismatch: ${marker:-no marker}" >&2
		exit 1
	fi
	printf '%s\n' "$marker" >"$log"
}

run_once "$SMOKE_DIR/first.marker" "$SMOKE_DIR/data_first"
run_once "$SMOKE_DIR/second.marker" "$SMOKE_DIR/data_second"
if ! cmp -s "$SMOKE_DIR/first.marker" "$SMOKE_DIR/second.marker"; then
	echo "Chat export smoke failed: markers differ between runs" >&2
	echo "  first:  $(cat "$SMOKE_DIR/first.marker")" >&2
	echo "  second: $(cat "$SMOKE_DIR/second.marker")" >&2
	exit 1
fi
echo "CHAT_EXPORT_SMOKE OK $(cat "$SMOKE_DIR/first.marker")"
