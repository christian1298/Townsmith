#!/usr/bin/env bash
# Headless contract for applying autosave cadence changes to a running world
# without a reload (docs/101, docs/102).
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
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi
OUTPUT="$(timeout 120s "$GODOT_BIN" --headless --path "$ROOT/godot" \
	res://autosave_hotswap_smoke.tscn 2>&1)"
printf '%s\n' "$OUTPUT"
if ! grep -qE '^AUTOSAVE_HOTSWAP status=ok checks=[0-9]+ apply=1 off=1 reset=1 nosave=1 persist=1$' <<<"$OUTPUT"; then
	echo "Autosave hot-swap smoke failed: marker mismatch" >&2
	exit 1
fi
echo "AUTOSAVE_HOTSWAP_SMOKE status=ok"
