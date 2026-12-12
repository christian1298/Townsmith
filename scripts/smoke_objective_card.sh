#!/usr/bin/env bash
# First-run objective card smoke (docs/86, docs/100).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"
if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN" >&2
	exit 2
fi
if [[ ! -f "$ROOT/godot/bin/libtownsmith_core.so" ]]; then
	"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
fi
if [[ ! -d "$ROOT/godot/.godot" ]]; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi
XDG_DATA_HOME="$(mktemp -d)"
trap 'rm -rf "$XDG_DATA_HOME"' EXIT
set +e
OUTPUT="$(XDG_DATA_HOME="$XDG_DATA_HOME" timeout 90s "$GODOT_BIN" --headless --path "$ROOT/godot" res://editor.tscn -- --objective-card-smoke 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT" | tail -20
if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Objective card smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
LINE="$(grep "OBJECTIVE_CARD " <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^OBJECTIVE_CARD\ status=ok\ checks=[0-9]+\ rows=3\ dismiss=1\ reopen=1\ persist=1\ complete=1\ reset=1\ first=1$ ]]; then
	echo "Objective card contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
echo "OBJECTIVE_CARD_SMOKE status=ok"
