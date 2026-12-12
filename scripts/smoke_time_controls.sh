#!/usr/bin/env bash
# Headless contract for the visible D-021 HUD time controls.
#
# Runs the real world scene with `--time-controls-smoke` twice and requires the
# exact marker:
#   TIME_CONTROLS status=ok checks=<n> pause=1 rate=1 focus=1 edit=1 frozen=1 server=1 vote=1
#
# The checks cover: pause freezes construction and the citizen clock while
# place/remove still work; rate scales simulated seconds on a fixed clock;
# focus loss auto-pauses and focus return never resumes; server mode keeps a
# non-admin read-only; and the vote affordance appears only when allowed.
# No display, socket, or human input is required.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

# Godot 4.7 can abort the first headless import while creating the project
# cache in a clean worktree. Retry once; a real failure still fails.
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

SMOKE_DIR="$(mktemp -d)"
trap 'rm -rf "$SMOKE_DIR"' EXIT

run_once() {
	local log="$1"
	local status
	set +e
	timeout 180s "$GODOT_BIN" --headless --path "$ROOT/godot" \
		res://world_placement.tscn -- --time-controls-smoke >"$log" 2>&1
	status=$?
	set -e

	if [[ $status -ne 0 ]]; then
		cat "$log" >&2
		echo "Time-controls smoke failed: Godot exited with status $status" >&2
		exit 1
	fi
	if grep -q '^TIME_CONTROLS_FAIL ' "$log"; then
		cat "$log" >&2
		echo "Time-controls smoke reported a failed group" >&2
		exit 1
	fi

	grep -E '^TIME_CONTROLS ' "$log" || true
}

FIRST="$(run_once "$SMOKE_DIR/run1.log")"
SECOND="$(run_once "$SMOKE_DIR/run2.log")"

if [[ -z "$FIRST" ]]; then
	echo "Time-controls smoke failed: no TIME_CONTROLS marker" >&2
	exit 1
fi
if ! diff -u <(printf '%s\n' "$FIRST") <(printf '%s\n' "$SECOND"); then
	echo "Time-controls smoke failed: the two runs differ" >&2
	exit 1
fi

LINE="$(printf '%s\n' "$FIRST" | tail -1)"
CONTRACT='^TIME_CONTROLS status=ok checks=[0-9]+ pause=1 rate=1 focus=1 edit=1 frozen=1 server=1 vote=1$'
if [[ ! "$LINE" =~ $CONTRACT ]]; then
	echo "Time-controls smoke contract mismatch: $LINE" >&2
	exit 1
fi

printf '%s\n' "$LINE"
echo "Time-controls smoke passed: two identical runs"
