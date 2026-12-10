#!/usr/bin/env bash
# Corrupt-save backup recovery smoke (docs/75).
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
set +e
OUTPUT="$("$GODOT_BIN" --headless --path "$ROOT/godot" res://main_menu.tscn -- --save-recovery-smoke 2>&1)"
STATUS=$?
set -e
printf '%s\n' "$OUTPUT"
if [[ $STATUS -ne 0 ]]; then echo "Save recovery smoke failed: Godot exit $STATUS" >&2; exit 1; fi
LINE="$(grep "SAVE_RECOVERY " <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^SAVE_RECOVERY\ status=ok\ checks=[0-9]+\ restored=1\ cancel=1$ ]]; then
	echo "Save recovery contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
echo "SAVE_RECOVERY_SMOKE status=ok"
