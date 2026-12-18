#!/usr/bin/env bash
# Non-movement gamepad button rebinding smoke (docs/100 B-135, docs/101, docs/102).
#
# Runs the headless GDScript contract in an isolated temporary XDG_DATA_HOME
# and named profile, so no developer bindings, settings, or saves are touched.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"
if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi
if [[ ! -f "$ROOT/godot/bin/libtownsmith_core.so" ]]; then
	"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
fi
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

TMP_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMP_ROOT"' EXIT
mkdir -p "$TMP_ROOT/data"

set +e
OUTPUT="$(XDG_DATA_HOME="$TMP_ROOT/data" timeout 120s "$GODOT_BIN" --headless \
	--path "$ROOT/godot" --script res://gamepad_rebind_smoke.gd -- \
	--profile gamepad_rebind_smoke 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Gamepad rebind smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
LINE="$(grep '^GAMEPAD_REBIND ' <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^GAMEPAD_REBIND\ status=ok\ checks=[0-9]+\ default=1\ capture=1\ persist=1\ conflict=1\ cancel=1\ reset=1\ live=1\ overlay=1\ isolate=1\ readonly=1\ i18n=1$ ]]; then
	echo "Gamepad rebind contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
printf '%s\n' "$LINE"
echo "GAMEPAD_REBIND_SMOKE OK"
