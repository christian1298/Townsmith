#!/usr/bin/env bash
# Editor copy/paste contract (docs/98).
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
"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1 || true
set +e
OUTPUT="$(timeout 90s "$GODOT_BIN" --headless --path "$ROOT/godot" res://editor.tscn -- --clipboard-smoke 2>&1)"
STATUS=$?
set -e
printf '%s\n' "$OUTPUT"
if [[ $STATUS -ne 0 ]]; then
	echo "Clipboard smoke failed: Godot exited with status $STATUS" >&2
	exit 1
fi
if ! grep -qE '^EDITOR_CLIPBOARD status=ok checks=[0-9]+ copied=6 pasted=6 undo=1$' <<<"$OUTPUT"; then
	echo "Clipboard contract mismatch" >&2
	exit 1
fi
echo "EDITOR_CLIPBOARD_SMOKE status=ok"
