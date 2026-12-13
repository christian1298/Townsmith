#!/usr/bin/env bash
# m0-smoke
# Headless smoke for the three M0 save slots (docs/94).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"
if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi
if [[ ! -f "$ROOT/godot/bin/libtownsmith_core.so" ]]; then
	echo "GDExtension library missing; building debug..."
	"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
fi
OUTPUT="$("$GODOT_BIN" --headless --path "$ROOT/godot" res://world_placement.tscn -- --slot-smoke 2>&1)"
printf '%s\n' "$OUTPUT"
if ! grep -qE '^SAVE_SLOTS status=ok checks=[0-9]+ slots=3 current=1$' <<<"$OUTPUT"; then
	echo "Save slot smoke failed: marker mismatch" >&2
	exit 1
fi
ACTIONS_OUTPUT="$(timeout 120s "$GODOT_BIN" --headless --path "$ROOT/godot" res://save_actions_smoke.tscn 2>&1)"
printf '%s\n' "$ACTIONS_OUTPUT"
if ! grep -qE '^SAVE_ACTIONS status=ok checks=[0-9]+ dup=1 dup_guard=1 del=1 del_cancel=1 corrupt=1 pad=1 i18n=1$' <<<"$ACTIONS_OUTPUT"; then
	echo "Save actions smoke failed: marker mismatch" >&2
	exit 1
fi
echo "SAVE_SLOTS_SMOKE status=ok"
