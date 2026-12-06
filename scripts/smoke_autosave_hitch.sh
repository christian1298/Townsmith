#!/usr/bin/env bash
# Evidence-only autosave hitch probe (not a gate).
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
OUTPUT="$("$GODOT_BIN" --headless --path "$ROOT/godot" res://world_placement.tscn -- --autosave-hitch-smoke 2>&1)"
printf '%s\n' "$OUTPUT" | tail -3
if ! grep -qE '^AUTOSAVE_HITCH status=ok runs=10 median_ms=[0-9.]+ max_ms=[0-9.]+$' <<<"$OUTPUT"; then
	echo "Autosave hitch probe failed" >&2
	exit 1
fi
echo "AUTOSAVE_HITCH_SMOKE status=ok"
