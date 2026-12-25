#!/usr/bin/env bash
# Headless contract for City events summary Copy / Export TSV (Wave 93 Task 14).
#
# Success:
#   EVENTS_SUMMARY_EXPORT status=ok checks=<n> copy=1 export=1 order=1 cap=1 escape=1 refuse=1 focus=1 i18n=1
#   EVENTS_SUMMARY_EXPORT_SMOKE status=ok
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

XDG_DATA_HOME="$(mktemp -d)"
trap 'rm -rf "$XDG_DATA_HOME"' EXIT
CONTRACT='^EVENTS_SUMMARY_EXPORT status=ok checks=[0-9]+ copy=1 export=1 order=1 cap=1 escape=1 refuse=1 focus=1 i18n=1$'

run_once() {
	local log="$1" output status marker
	set +e
	output="$(XDG_DATA_HOME="$XDG_DATA_HOME" timeout 120s \
		"$GODOT_BIN" --headless --path "$ROOT/godot" \
		res://events_summary_export_smoke.tscn 2>&1)"
	status=$?
	set -e
	printf '%s\n' "$output" >&2
	if [[ $status -ne 0 ]]; then
		echo "Events summary export smoke failed: Godot exited with status $status" >&2
		exit 1
	fi
	if grep -Fq '!base.ui.' <<<"$output"; then
		echo "Events summary export smoke failed: missing translation key" >&2
		exit 1
	fi
	if ! grep -Fqx 'EVENTS_SUMMARY_EXPORT_SMOKE status=ok' <<<"$output"; then
		echo "Events summary export smoke failed: no success marker" >&2
		exit 1
	fi
	marker="$(grep '^EVENTS_SUMMARY_EXPORT status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$marker" || ! "$marker" =~ $CONTRACT ]]; then
		echo "Events summary export smoke contract mismatch: $marker" >&2
		exit 1
	fi
	printf '%s\n' "$marker" >"$log"
}

run_once "$XDG_DATA_HOME/first.marker"
run_once "$XDG_DATA_HOME/second.marker"
if ! cmp -s "$XDG_DATA_HOME/first.marker" "$XDG_DATA_HOME/second.marker"; then
	echo "Events summary export smoke failed: markers differ between runs" >&2
	exit 1
fi
echo "EVENTS_SUMMARY_EXPORT_SMOKE OK $(cat "$XDG_DATA_HOME/first.marker")"
