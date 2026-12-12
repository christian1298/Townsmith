#!/usr/bin/env bash
# Per-language-pack font smoke (docs/16 §11, docs/100, docs/102).
#
# Builds the debug GDExtension (the smoke opens the real menu, world, and
# editor scenes), imports the project once so `res://tests/fonts/*.ttf` are
# registered, then runs the headless contract:
#
#   PACK_FONTS status=ok checks=N apply=1 fallback=1 invalid=1 rtl=1 default=1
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
OUTPUT="$(timeout 120s "$GODOT_BIN" --headless --path "$ROOT/godot" \
	--script res://pack_fonts_smoke.gd 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"
if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Pack font smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
LINE="$(grep '^PACK_FONTS ' <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^PACK_FONTS\ status=ok\ checks=[0-9]+\ apply=1\ fallback=1\ invalid=1\ rtl=1\ default=1$ ]]; then
	echo "Pack font contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
echo "PACK_FONTS_SMOKE status=ok"
