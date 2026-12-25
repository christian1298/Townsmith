#!/usr/bin/env bash
# Resource-pack voxel tile override smoke (docs/17 §10.1, docs/101).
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
	--script res://rp_tiles_smoke.gd 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"
if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Resource-pack tile smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
LINE="$(grep "RP_TILES " <<<"$OUTPUT" | tail -1 || true)"
if [[ "$LINE" != "RP_TILES status=ok tiles=5 override=1 fallback=1 reject=1 stable=1 roughness=1 emissive=1" ]]; then
	echo "Resource-pack tile contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
echo "RP_TILES_SMOKE status=ok"
