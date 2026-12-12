#!/usr/bin/env bash
# Library export contract (docs/98 §17): copy a package, confirm replace.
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
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi
set +e
OUTPUT="$(timeout 120s "$GODOT_BIN" --headless --path "$ROOT/godot" res://editor.tscn -- --library-export-smoke 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"
if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Library export smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
LINE="$(grep "EDITOR_LIBRARY_EXPORT " <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^EDITOR_LIBRARY_EXPORT\ status=ok\ checks=[0-9]+\ exported=1\ replace=1\ cancel=1$ ]]; then
	echo "Library export contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
echo "EDITOR_LIBRARY_EXPORT_SMOKE status=ok"
