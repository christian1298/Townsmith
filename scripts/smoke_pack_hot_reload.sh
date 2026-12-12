#!/usr/bin/env bash
# In-game content-pack hot-reload contract (docs/06 §6.4, docs/16 §11e).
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
	--script res://pack_hot_reload_smoke.gd 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"
if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Pack hot-reload smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
LINE="$(grep '^PACK_HOT_RELOAD ' <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^PACK_HOT_RELOAD\ status=ok\ checks=[0-9]+\ tiles=1\ strings=1\ atomic=1\ identity=1\ remesh=1\ noclockskip=1$ ]]; then
	echo "Pack hot-reload contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
echo "PACK_HOT_RELOAD_SMOKE status=ok"
