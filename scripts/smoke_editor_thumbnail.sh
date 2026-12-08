#!/usr/bin/env bash
# Blueprint thumbnail smoke (docs/98 §18).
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
if [[ ! -d "$ROOT/godot/.godot" ]]; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi
XDG_DATA_HOME="$(mktemp -d)"
trap 'rm -rf "$XDG_DATA_HOME"' EXIT
set +e
OUTPUT="$(XDG_DATA_HOME="$XDG_DATA_HOME" timeout 90s "$GODOT_BIN" --headless --path "$ROOT/godot" res://editor.tscn -- --thumbnail-smoke --library-root "$XDG_DATA_HOME/library" 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"
if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Thumbnail smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
LINE="$(grep "EDITOR_THUMBNAIL " <<<"$OUTPUT" | tail -1 || true)"
if [[ -z "$LINE" ]]; then
	echo "Thumbnail smoke failed: no marker" >&2
	exit 1
fi
if [[ ! "$LINE" =~ ^EDITOR_THUMBNAIL\ status=ok\ checks=[0-9]+\ bytes=[0-9]+\ overwrite=1\ fallback=[01]\ crop=1$ ]]; then
	echo "Thumbnail smoke contract mismatch: $LINE" >&2
	exit 1
fi
echo "EDITOR_THUMBNAIL_SMOKE status=ok"
