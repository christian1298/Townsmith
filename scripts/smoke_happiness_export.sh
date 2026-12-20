#!/usr/bin/env bash
# Headless contract for F1 Happiness breakdown Copy / Export TSV.
#
# Success:
#   HAPPINESS_EXPORT status=ok checks=<n> copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1
#   HAPPINESS_EXPORT_SMOKE status=ok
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
CONTRACT='^HAPPINESS_EXPORT status=ok checks=[0-9]+ copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1$'

run_once() {
	local log="$1" output status marker
	set +e
	output="$(XDG_DATA_HOME="$XDG_DATA_HOME" timeout 180s \
		"$GODOT_BIN" --headless --fixed-fps 60 --path "$ROOT/godot" \
		res://happiness_export_smoke.tscn 2>&1)"
	status=$?
	set -e
	printf '%s\n' "$output" >&2
	if [[ $status -ne 0 ]]; then
		echo "Happiness export smoke failed: Godot exited with status $status" >&2
		exit 1
	fi
	if grep -Fq '!base.ui.' <<<"$output"; then
		echo "Happiness export smoke failed: missing translation key" >&2
		exit 1
	fi
	if ! grep -Fqx 'HAPPINESS_EXPORT_SMOKE status=ok' <<<"$output"; then
		echo "Happiness export smoke failed: no success marker" >&2
		exit 1
	fi
	marker="$(grep '^HAPPINESS_EXPORT status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$marker" || ! "$marker" =~ $CONTRACT ]]; then
		echo "Happiness export smoke contract mismatch: $marker" >&2
		exit 1
	fi
	printf '%s\n' "$marker" >"$log"
}

run_once "$XDG_DATA_HOME/first.marker"
run_once "$XDG_DATA_HOME/second.marker"
if ! cmp -s "$XDG_DATA_HOME/first.marker" "$XDG_DATA_HOME/second.marker"; then
	echo "Happiness export smoke failed: markers differ between runs" >&2
	echo "  first:  $(cat "$XDG_DATA_HOME/first.marker")" >&2
	echo "  second: $(cat "$XDG_DATA_HOME/second.marker")" >&2
	exit 1
fi
LOCALE_OUTPUT="$("$ROOT/scripts/check_locale.sh" "$ROOT/godot/world_i18n.gd")"
printf '%s\n' "$LOCALE_OUTPUT"
if ! grep -Fq 'status=ok' <<<"$LOCALE_OUTPUT"; then
	echo "Happiness export smoke failed: locale table is not green" >&2
	exit 1
fi
echo "HAPPINESS_EXPORT_SMOKE OK $(cat "$XDG_DATA_HOME/first.marker")"
