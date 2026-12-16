#!/usr/bin/env bash
# Headless contract for per-profile D-021 time-control rebinding (docs/101,
# docs/102, docs/100 B-100).
#
# Boots the real world scene with `--time-rebind-smoke` twice and requires the
# exact deterministic marker:
#   TIME_REBIND status=ok checks=<n> default=1 capture=1 conflict=1 pause=1 speed1=1 speed2=1 speed4=1 persist=1 reset=1 export=1 controls=1 pad=1 i18n=1
#
# It proves Space/1/2/4 defaults are conflict-free rebindable actions, capture
# and conflict/reserved refusal, the live rebound keys pause/resume/set rates
# under text-entry/modal/lot/campaign/server-read-only rules, per-profile
# persistence, Reset, keybind profile export/import, the pause Controls
# overlay and `?`/F12 controls help rows, preserved pad cluster focus/hints,
# and EN/DE strings. Uses only an isolated user:// test path.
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

SMOKE_DIR="$(mktemp -d)"
trap 'rm -rf "$SMOKE_DIR"' EXIT

run_once() {
	local log="$1"
	local status
	set +e
	timeout 180s "$GODOT_BIN" --headless --path "$ROOT/godot" \
		res://world_placement.tscn -- --time-rebind-smoke >"$log" 2>&1
	status=$?
	set -e

	if [[ $status -ne 0 ]]; then
		cat "$log" >&2
		echo "Time-rebind smoke failed: Godot exited with status $status" >&2
		exit 1
	fi
	if grep -q '^TIME_REBIND_FAIL ' "$log"; then
		cat "$log" >&2
		echo "Time-rebind smoke reported a failed group" >&2
		exit 1
	fi

	grep -E '^TIME_REBIND ' "$log" || true
}

FIRST="$(run_once "$SMOKE_DIR/run1.log")"
SECOND="$(run_once "$SMOKE_DIR/run2.log")"

if [[ -z "$FIRST" ]]; then
	echo "Time-rebind smoke failed: no TIME_REBIND marker" >&2
	exit 1
fi
if ! diff -u <(printf '%s\n' "$FIRST") <(printf '%s\n' "$SECOND"); then
	echo "Time-rebind smoke failed: the two runs differ" >&2
	exit 1
fi

LINE="$(printf '%s\n' "$FIRST" | tail -1)"
CONTRACT='^TIME_REBIND status=ok checks=[0-9]+ default=1 capture=1 conflict=1 pause=1 speed1=1 speed2=1 speed4=1 persist=1 reset=1 export=1 controls=1 pad=1 i18n=1$'
if [[ ! "$LINE" =~ $CONTRACT ]]; then
	echo "Time-rebind smoke contract mismatch: $LINE" >&2
	exit 1
fi

printf '%s\n' "$LINE"
echo "Time-rebind smoke passed: two identical runs"
