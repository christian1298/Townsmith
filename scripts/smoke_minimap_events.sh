#!/usr/bin/env bash
# Headless contract for the read-only minimap Events layer (active/upcoming
# city-event markers, cap/skip/order, legend/empty state, photo/Reduced motion,
# read-only checksums, EN/DE copy and bounds).
#
# Builds the debug GDExtension, imports once (with the usual single retry for a
# clean worktree), runs the fixture + real-world scene twice in private user
# dirs, and requires the same marker both times. The static EN/DE table check
# runs too.
#
# Success:
#   MINIMAP_EVENTS status=ok checks=<n> active=1 upcoming=1 order=1 skip=1 cap=1 legend=1 hide=1 pad=1 photo=1 reduced=1 readonly=1 i18n=1
#   MINIMAP_EVENTS_SMOKE status=ok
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

CONTRACT='^MINIMAP_EVENTS status=ok checks=[0-9]+ active=1 upcoming=1 order=1 skip=1 cap=1 legend=1 hide=1 pad=1 photo=1 reduced=1 readonly=1 i18n=1$'

run_minimap_events() {
	local log="$1"
	local home
	home="$(mktemp -d "$SMOKE_DIR/home.XXXXXX")"
	local output godot_status
	set +e
	output="$(XDG_DATA_HOME="$home" timeout 180s "$GODOT_BIN" --headless --path "$ROOT/godot" \
		res://minimap_events_smoke.tscn -- --minimap-events-smoke 2>&1)"
	godot_status=$?
	set -e
	printf '%s\n' "$output" >&2

	if [[ $godot_status -ne 0 ]]; then
		echo "Minimap events smoke failed: Godot exited with status $godot_status" >&2
		exit 1
	fi
	if grep -Fq '!base.ui.' <<<"$output"; then
		echo "Minimap events smoke failed: missing translation key" >&2
		exit 1
	fi
	if grep -Fq 'SCRIPT ERROR:' <<<"$output"; then
		echo "Minimap events smoke failed: script error" >&2
		exit 1
	fi
	if grep -Fq 'MINIMAP_EVENTS_FAIL' <<<"$output"; then
		echo "Minimap events smoke failed: marker reported failures" >&2
		exit 1
	fi
	if ! grep -Fq 'MINIMAP_EVENTS_SMOKE status=ok' <<<"$output"; then
		echo "Minimap events smoke failed: no MINIMAP_EVENTS_SMOKE status=ok" >&2
		exit 1
	fi
	local marker
	marker="$(grep '^MINIMAP_EVENTS status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$marker" ]]; then
		echo "Minimap events smoke failed: no MINIMAP_EVENTS status marker" >&2
		exit 1
	fi
	if [[ ! "$marker" =~ $CONTRACT ]]; then
		echo "Minimap events smoke contract mismatch: $marker" >&2
		exit 1
	fi
	printf '%s\n' "$marker" >"$log"
}

run_minimap_events "$SMOKE_DIR/first.marker"
run_minimap_events "$SMOKE_DIR/second.marker"

FIRST_MARKER="$(cat "$SMOKE_DIR/first.marker")"
SECOND_MARKER="$(cat "$SMOKE_DIR/second.marker")"
if [[ "$FIRST_MARKER" != "$SECOND_MARKER" ]]; then
	echo "Minimap events smoke failed: markers differ between runs" >&2
	echo "  first:  $FIRST_MARKER" >&2
	echo "  second: $SECOND_MARKER" >&2
	exit 1
fi

echo "Checking EN/DE locale table..."
LOCALE_OUTPUT="$("$ROOT/scripts/check_locale.sh" "$ROOT/godot/world_i18n.gd")"
printf '%s\n' "$LOCALE_OUTPUT"
if ! grep -Fq 'status=ok' <<<"$LOCALE_OUTPUT"; then
	echo "Minimap events smoke failed: locale table is not green" >&2
	exit 1
fi

printf '%s\n' "$FIRST_MARKER"
echo "MINIMAP_EVENTS_SMOKE OK"
