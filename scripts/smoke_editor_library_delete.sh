#!/usr/bin/env bash
# Library package deletion smoke (docs/98 §22).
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

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT
export XDG_DATA_HOME="$TMP_DIR/xdg"
mkdir -p "$XDG_DATA_HOME"

if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

set +e
OUTPUT="$(timeout 90s "$GODOT_BIN" --headless --path "$ROOT/godot" res://editor.tscn -- \
	--library-delete-smoke --library-root "$TMP_DIR/library" 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Library delete smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
LINE="$(grep "EDITOR_LIBRARY_DELETE " <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^EDITOR_LIBRARY_DELETE\ status=ok\ checks=[0-9]+\ deleted=1\ cancel=1$ ]]; then
	echo "Library delete contract mismatch: $LINE" >&2
	exit 1
fi
echo "EDITOR_LIBRARY_DELETE_SMOKE status=ok"
