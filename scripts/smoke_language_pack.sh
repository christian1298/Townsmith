#!/usr/bin/env bash
# Community language pack smoke (docs/16).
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
OUTPUT="$(timeout 90s "$GODOT_BIN" --headless --path "$ROOT/godot" res://main_menu.tscn -- --language-pack-smoke 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"
if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Language pack smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
LINE="$(grep "LANGUAGE_PACK " <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^LANGUAGE_PACK\ status=ok\ checks=[0-9]+\ packs=1\ fallback=1$ ]]; then
	echo "Language pack contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
echo "LANGUAGE_PACK_SMOKE status=ok"
