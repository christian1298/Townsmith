#!/usr/bin/env bash
# Chunked editor remesh smoke (docs/94 §30).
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
OUTPUT="$("$GODOT_BIN" --headless --path "$ROOT/godot" res://editor.tscn -- --chunk-mesh-smoke 2>&1)"
printf '%s\n' "$OUTPUT"
if ! grep -qE '^EDITOR_CHUNK_MESH status=ok checks=[0-9]+ dirty=1 neighbour=2 chunks=[0-9]+$' <<<"$OUTPUT"; then
	echo "Chunked remesh smoke failed: marker mismatch" >&2
	exit 1
fi
echo "EDITOR_CHUNK_MESH_SMOKE status=ok"
