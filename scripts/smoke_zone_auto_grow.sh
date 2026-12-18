#!/usr/bin/env bash
# Deterministic headless contract for opt-in automatic zone growth
# (docs/100 B-123, docs/101 Zoning row, docs/57 §5.12, docs/102).
#
# Builds the debug GDExtension, imports once with the usual clean-worktree
# retry, runs the real-world auto-grow contract twice in isolated user data
# dirs, and requires the same marker both times. Also checks the EN/DE world
# table so the new keys cannot land in only one locale.
#
# Success:
#   ZONE_AUTO_GROW status=ok checks=<n> default=1 toggle=1 cadence=1 charge=1 pause=1 photo=1 persist=1 reload=1 pad=1 readonly=1 i18n=1
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null

if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

SMOKE_DIR="$(mktemp -d)"
trap 'rm -rf "$SMOKE_DIR"' EXIT

CONTRACT='^ZONE_AUTO_GROW status=ok checks=[0-9]+ default=1 toggle=1 cadence=1 charge=1 pause=1 photo=1 persist=1 reload=1 pad=1 readonly=1 i18n=1$'

run_auto_grow() {
	local label="$1"
	local log="$2"
	local xdg="$SMOKE_DIR/$label"
	mkdir -p "$xdg"
	local output
	local godot_status
	set +e
	output="$(XDG_DATA_HOME="$xdg" timeout 300s \
		"$GODOT_BIN" --headless --path "$ROOT/godot" res://zone_auto_grow_smoke.tscn 2>&1)"
	godot_status=$?
	set -e
	printf '%s\n' "$output" >&2
	if [[ $godot_status -ne 0 ]]; then
		echo "Zone auto-grow smoke failed ($label): Godot exited with status $godot_status" >&2
		exit 1
	fi
	if grep -Fq '!base.ui.' <<<"$output"; then
		echo "Zone auto-grow smoke failed ($label): missing translation key" >&2
		exit 1
	fi
	local marker
	marker="$(grep '^ZONE_AUTO_GROW status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$marker" ]]; then
		echo "Zone auto-grow smoke failed ($label): no ZONE_AUTO_GROW status marker" >&2
		exit 1
	fi
	if [[ ! "$marker" =~ $CONTRACT ]]; then
		echo "Zone auto-grow smoke contract mismatch ($label): $marker" >&2
		exit 1
	fi
	printf '%s\n' "$marker" >"$log"
}

run_auto_grow first "$SMOKE_DIR/first.marker"
run_auto_grow second "$SMOKE_DIR/second.marker"

FIRST_MARKER="$(cat "$SMOKE_DIR/first.marker")"
SECOND_MARKER="$(cat "$SMOKE_DIR/second.marker")"
if [[ "$FIRST_MARKER" != "$SECOND_MARKER" ]]; then
	echo "Zone auto-grow smoke failed: markers differ between runs" >&2
	echo "  first:  $FIRST_MARKER" >&2
	echo "  second: $SECOND_MARKER" >&2
	exit 1
fi

echo "Checking EN/DE locale table..."
LOCALE_OUTPUT="$("$ROOT/scripts/check_locale.sh" "$ROOT/godot/world_i18n.gd")"
printf '%s\n' "$LOCALE_OUTPUT"
if ! grep -Fq 'status=ok' <<<"$LOCALE_OUTPUT"; then
	echo "Zone auto-grow smoke failed: locale table is not green" >&2
	exit 1
fi

echo "ZONE_AUTO_GROW_SMOKE OK ${FIRST_MARKER#ZONE_AUTO_GROW }"
