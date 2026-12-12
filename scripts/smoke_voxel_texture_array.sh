#!/usr/bin/env bash
# Procedural voxel texture array smoke (docs/03 §6, docs/101).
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
OUTPUT="$(timeout 60s "$GODOT_BIN" --headless --path "$ROOT/godot" \
	--script res://voxel_texture_array_smoke.gd 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"
if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Voxel texture array smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
LINE="$(grep "VOXEL_TEXTURE_ARRAY " <<<"$OUTPUT" | tail -1 || true)"
if [[ "$LINE" != "VOXEL_TEXTURE_ARRAY status=ok tiles=5 layers=5 nearest=1 mode=off cvd=1" ]]; then
	echo "Voxel texture array contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
echo "VOXEL_TEXTURE_ARRAY_SMOKE status=ok"
