#!/usr/bin/env bash
# Photo gallery deterministic sort modes contract (Newest default, Oldest,
# Name A-Z) under an isolated temp XDG_DATA_HOME.
#
# Checks exact orders, newest-24 candidate cap, corrupt skip, focus ring and
# keyboard/pad routing, sorted slideshow wrap/Home/End, delete neighbor after
# sort, cache reuse with no extra decodes, empty grid, no stray writes,
# EN/DE bounded a11y/live strings, and reduced-motion immediacy.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"
if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi
if [[ ! -f "$ROOT/godot/bin/libtownsmith_core.so" ]]; then
	echo "GDExtension library missing; building debug..." >&2
	"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
fi
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi
SMOKE_DIR="$(mktemp -d)"
trap 'rm -rf "$SMOKE_DIR"' EXIT
export XDG_DATA_HOME="$SMOKE_DIR/xdg"
mkdir -p "$XDG_DATA_HOME"
OUTPUT=""
GODOT_STATUS=0
set +e
OUTPUT="$(timeout 180s "$GODOT_BIN" --headless --path "$ROOT/godot" \
	res://photo_gallery_sort_smoke.tscn 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"
if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Photo gallery sort smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
LINE="$(grep '^PHOTO_GALLERY_SORT ' <<<"$OUTPUT" | tail -1 || true)"
CONTRACT='^PHOTO_GALLERY_SORT status=ok checks=[0-9]+ newest=1 oldest=1 name=1 cap=1 corrupt=1 focus=1 keys=1 pad=1 slideshow=1 delete=1 cache=1 empty=1 writes=1 i18n=1 reduced=1$'
if [[ ! "$LINE" =~ $CONTRACT ]]; then
	echo "Photo gallery sort contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
echo "$LINE"
echo "PHOTO_GALLERY_SORT_SMOKE status=ok"
