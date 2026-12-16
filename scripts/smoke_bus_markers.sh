#!/usr/bin/env bash
# Headless contract for the Ctrl+M bus stop posts and rider markers
# (docs/100 B-76, docs/101, docs/02).
#
# Boots the real `world_placement.tscn` in `bus_markers_smoke.tscn`, builds a
# road and a two-stop transit line through the bridge, and requires: zero
# markers with no line, two stop posts at the snapped cells plus one rider, a
# deterministic rider position at the same sim tick, frozen riders under
# Reduced motion, unchanged transit/placement/economy checksums, pad and chord
# toggles, hide/clear on load, and different non-empty EN/DE legends.
#
# Success:
#   BUS_MARKERS status=ok checks=<n> stops=1 riders=1 stable=1 reduced=1 readonly=1 pad=1 i18n=1
#   BUS_MARKERS_SMOKE status=ok
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

echo "Building debug GDExtension..."
"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null

# Godot 4.7 can abort the first headless import while creating the project
# cache in a clean worktree. Retry once; a real failure still fails.
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

XDG_DATA_HOME="$(mktemp -d)"
trap 'rm -rf "$XDG_DATA_HOME"' EXIT

CONTRACT='^BUS_MARKERS status=ok checks=[0-9]+ stops=1 riders=1 stable=1 reduced=1 readonly=1 pad=1 i18n=1$'

run_bus() {
	local log="$1"
	local output
	local godot_status
	set +e
	output="$(XDG_DATA_HOME="$XDG_DATA_HOME" timeout 180s \
		"$GODOT_BIN" --headless --path "$ROOT/godot" res://bus_markers_smoke.tscn 2>&1)"
	godot_status=$?
	set -e
	printf '%s\n' "$output" >&2

	if [[ $godot_status -ne 0 ]]; then
		echo "Bus markers smoke failed: Godot exited with status $godot_status" >&2
		exit 1
	fi
	if grep -Fq '!base.ui.' <<<"$output"; then
		echo "Bus markers smoke failed: missing translation key" >&2
		exit 1
	fi
	if ! grep -Fq 'BUS_MARKERS_SMOKE status=ok' <<<"$output"; then
		echo "Bus markers smoke failed: no BUS_MARKERS_SMOKE status=ok" >&2
		exit 1
	fi

	local marker
	marker="$(grep '^BUS_MARKERS status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$marker" ]]; then
		echo "Bus markers smoke failed: no BUS_MARKERS status marker" >&2
		exit 1
	fi
	if [[ ! "$marker" =~ $CONTRACT ]]; then
		echo "Bus markers smoke contract mismatch: $marker" >&2
		exit 1
	fi

	printf '%s\n' "$marker" >"$log"
}

run_bus "$XDG_DATA_HOME/first.marker"
run_bus "$XDG_DATA_HOME/second.marker"

FIRST_MARKER="$(cat "$XDG_DATA_HOME/first.marker")"
SECOND_MARKER="$(cat "$XDG_DATA_HOME/second.marker")"
if [[ "$FIRST_MARKER" != "$SECOND_MARKER" ]]; then
	echo "Bus markers smoke failed: markers differ between runs" >&2
	echo "  first:  $FIRST_MARKER" >&2
	echo "  second: $SECOND_MARKER" >&2
	exit 1
fi

echo "BUS_MARKERS_SMOKE OK ${FIRST_MARKER#BUS_MARKERS }"
