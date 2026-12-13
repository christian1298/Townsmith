#!/usr/bin/env bash
# Headless contract for the Shift+U utility line overlay (docs/100 B-26).
#
# Boots the real `world_placement.tscn` inside `utility_lines_smoke.tscn` and
# builds the same fixture city the first-hour smokes use: a bridge road, a
# completed Cottage (one home), a completed Workshop, then the real U shortcut
# twice to attach water and power. It requires: nothing drawn while off, one
# blue water line and one gold power line once the sites are operational, a
# site still under construction skipped and counted, a placement still under
# construction never served, toggle off clearing the pool and toggle on
# restoring it, unchanged world/utilities/economy checksums across every
# refresh, and different non-empty EN/DE legends.
#
# Success:
#   UTILITY_LINES status=ok checks=<n> water=1 power=1 skip=1 toggle=1 readonly=1 i18n=1
#   UTILITY_LINES_SMOKE status=ok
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

CONTRACT='^UTILITY_LINES status=ok checks=[0-9]+ water=1 power=1 skip=1 toggle=1 readonly=1 i18n=1$'

run_lines() {
	local log="$1"
	local output
	local godot_status
	set +e
	output="$(XDG_DATA_HOME="$XDG_DATA_HOME" timeout 180s \
		"$GODOT_BIN" --headless --path "$ROOT/godot" res://utility_lines_smoke.tscn 2>&1)"
	godot_status=$?
	set -e
	printf '%s\n' "$output" >&2

	if [[ $godot_status -ne 0 ]]; then
		echo "Utility lines smoke failed: Godot exited with status $godot_status" >&2
		exit 1
	fi
	if grep -Fq '!base.ui.' <<<"$output"; then
		echo "Utility lines smoke failed: missing translation key" >&2
		exit 1
	fi
	if ! grep -Fq 'UTILITY_LINES_SMOKE status=ok' <<<"$output"; then
		echo "Utility lines smoke failed: no UTILITY_LINES_SMOKE status=ok" >&2
		exit 1
	fi

	local marker
	marker="$(grep '^UTILITY_LINES status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$marker" ]]; then
		echo "Utility lines smoke failed: no UTILITY_LINES status marker" >&2
		exit 1
	fi
	if [[ ! "$marker" =~ $CONTRACT ]]; then
		echo "Utility lines smoke contract mismatch: $marker" >&2
		exit 1
	fi

	printf '%s\n' "$marker" >"$log"
}

run_lines "$XDG_DATA_HOME/first.marker"
run_lines "$XDG_DATA_HOME/second.marker"

FIRST_MARKER="$(cat "$XDG_DATA_HOME/first.marker")"
SECOND_MARKER="$(cat "$XDG_DATA_HOME/second.marker")"
if [[ "$FIRST_MARKER" != "$SECOND_MARKER" ]]; then
	echo "Utility lines smoke failed: markers differ between runs" >&2
	echo "  first:  $FIRST_MARKER" >&2
	echo "  second: $SECOND_MARKER" >&2
	exit 1
fi

echo "UTILITY_LINES_SMOKE OK ${FIRST_MARKER#UTILITY_LINES }"
