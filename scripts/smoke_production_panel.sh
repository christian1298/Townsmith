#!/usr/bin/env bash
# Headless contract for the F1 dashboard Resources & production section.
#
# Builds the debug GDExtension, imports once (with the usual single retry for a
# clean worktree), runs the bridge/panel fixture scene twice headless, and
# requires the same marker both times. Also checks the EN/DE world table so the
# new section keys cannot land in only one locale.
#
# Success:
#   PRODUCTION_PANEL status=ok checks=<n> stock=1 sites=1 net=1 stalled=1 empty=1 missing=1 readonly=1 pad=1 i18n=1 recipe=1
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

CONTRACT='^PRODUCTION_PANEL status=ok checks=[0-9]+ stock=1 sites=1 net=1 stalled=1 empty=1 missing=1 readonly=1 pad=1 i18n=1 recipe=1$'

run_panel() {
	local log="$1"
	local output
	local godot_status
	set +e
	output="$(timeout 120s "$GODOT_BIN" --headless --path "$ROOT/godot" res://production_panel_smoke.tscn 2>&1)"
	godot_status=$?
	set -e
	printf '%s\n' "$output" >&2

	if [[ $godot_status -ne 0 ]]; then
		echo "Production panel smoke failed: Godot exited with status $godot_status" >&2
		exit 1
	fi
	if grep -Fq '!base.ui.' <<<"$output"; then
		echo "Production panel smoke failed: missing translation key" >&2
		exit 1
	fi

	local marker
	marker="$(grep '^PRODUCTION_PANEL status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$marker" ]]; then
		echo "Production panel smoke failed: no PRODUCTION_PANEL status marker" >&2
		exit 1
	fi
	if [[ ! "$marker" =~ $CONTRACT ]]; then
		echo "Production panel smoke contract mismatch: $marker" >&2
		exit 1
	fi

	printf '%s\n' "$marker" >"$log"
}

run_panel "$SMOKE_DIR/first.marker"
run_panel "$SMOKE_DIR/second.marker"

FIRST_MARKER="$(cat "$SMOKE_DIR/first.marker")"
SECOND_MARKER="$(cat "$SMOKE_DIR/second.marker")"
if [[ "$FIRST_MARKER" != "$SECOND_MARKER" ]]; then
	echo "Production panel smoke failed: markers differ between runs" >&2
	echo "  first:  $FIRST_MARKER" >&2
	echo "  second: $SECOND_MARKER" >&2
	exit 1
fi

echo "Checking EN/DE locale table..."
LOCALE_OUTPUT="$("$ROOT/scripts/check_locale.sh" "$ROOT/godot/world_i18n.gd")"
printf '%s\n' "$LOCALE_OUTPUT"
if ! grep -Fq 'status=ok' <<<"$LOCALE_OUTPUT"; then
	echo "Production panel smoke failed: locale table is not green" >&2
	exit 1
fi

echo "PRODUCTION_PANEL_SMOKE OK ${FIRST_MARKER#PRODUCTION_PANEL }"
