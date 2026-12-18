#!/usr/bin/env bash
# Photo gallery thumbnail cache contract (docs/102 §4).
#
# Runs the real photo_gallery.gd module headless under an isolated
# XDG_DATA_HOME and asserts:
#   - a fresh 24-photo grid decodes 24 thumbnails, then reopening and
#     refreshing reuse all 24 with zero new decodes and the same texture;
#   - the bounded LRU cache (24 entries, 8 MiB approximate pixel-data ceiling)
#     evicts the oldest dropped entry deterministically;
#   - mtime-only, size-only (same mtime), and delete invalidations drop only
#     the affected cached path;
#   - corrupt PNGs are counted/skipped without caching, and missing/vanished
#     folders clear cached entries as a normal empty state;
#   - read-only accessors match the cache snapshot.
#
# Prints exactly:
#   PHOTO_GALLERY_CACHE status=ok checks=<n> grid24=1 reopen=1 bound=1 mtime=1 size=1 delete=1 corrupt=1 missing=1 access=1 hits=<n> decodes=<n> entries=<n> limit=<n> bytes=<n> limit_bytes=<n>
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
	res://photo_gallery_smoke.tscn 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"
if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Photo gallery cache smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
LINE="$(grep '^PHOTO_GALLERY_CACHE ' <<<"$OUTPUT" | tail -1 || true)"
CONTRACT='^PHOTO_GALLERY_CACHE status=ok checks=[0-9]+ grid24=1 reopen=1 bound=1 mtime=1 size=1 delete=1 corrupt=1 missing=1 access=1 hits=[0-9]+ decodes=[0-9]+ entries=[0-9]+ limit=[0-9]+ bytes=[0-9]+ limit_bytes=[0-9]+$'
if [[ ! "$LINE" =~ $CONTRACT ]]; then
	echo "Photo gallery cache contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
echo "$LINE"
echo "PHOTO_GALLERY_CACHE_SMOKE status=ok"
