#!/usr/bin/env bash
# Headless contract for District budgets Copy / Export TSV (Wave 93 Task 12).
#
# Success:
#   DISTRICT_BUDGET_EXPORT status=ok checks=<n> copy=1 export=1 focus=1 i18n=1
#   DISTRICT_BUDGET_EXPORT_SMOKE status=ok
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

CONTRACT='^DISTRICT_BUDGET_EXPORT status=ok checks=[0-9]+ copy=1 export=1 focus=1 i18n=1$'
run_once() {
	local log="$1"
	local output status
	set +e
	output="$(XDG_DATA_HOME="$XDG_DATA_HOME" timeout 120s \
		"$GODOT_BIN" --headless --path "$ROOT/godot" \
		res://district_budget_export_smoke.tscn 2>&1)"
	status=$?
	set -e
	printf '%s\n' "$output" >&2
	if [[ $status -ne 0 ]]; then
		echo "District budget export smoke failed: Godot exited with status $status" >&2
		exit 1
	fi
	if grep -Fq '!base.ui.' <<<"$output"; then
		echo "District budget export smoke failed: missing translation key" >&2
		exit 1
	fi
	if ! grep -Fqx 'DISTRICT_BUDGET_EXPORT_SMOKE status=ok' <<<"$output"; then
		echo "District budget export smoke failed: no success marker" >&2
		exit 1
	fi
	local marker
	marker="$(grep '^DISTRICT_BUDGET_EXPORT status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$marker" || ! "$marker" =~ $CONTRACT ]]; then
		echo "District budget export smoke contract mismatch: $marker" >&2
		exit 1
	fi
	printf '%s\n' "$marker" >"$log"
}

run_once "$XDG_DATA_HOME/first.marker"
run_once "$XDG_DATA_HOME/second.marker"
first="$(cat "$XDG_DATA_HOME/first.marker")"
second="$(cat "$XDG_DATA_HOME/second.marker")"
if [[ "$first" != "$second" ]]; then
	echo "District budget export smoke failed: markers differ between runs" >&2
	exit 1
fi
echo "DISTRICT_BUDGET_EXPORT_SMOKE OK ${first#DISTRICT_BUDGET_EXPORT }"
