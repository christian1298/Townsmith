#!/usr/bin/env bash
# Photo gallery persistent thumbnail cache contract (docs/102 §4).
#
# Runs the real photo_gallery.gd module headless twice under isolated
# XDG_DATA_HOME directories and requires identical markers:
#   - the first session decodes and persists bounded PNG thumbnails
#     (misses, writes, entry/byte ceilings);
#   - a second session (fresh gallery instance) hits every unchanged entry
#     from disk with zero decodes;
#   - a changed mtime and a replaced file with the same mtime but a new size
#     re-decode only that photo;
#   - a corrupt L2 entry is counted, removed, and replaced, never crashing;
#   - a confirmed delete drops that photo's entry and leaves the rest;
#   - tightened bounds evict deterministically (pinned oldest first) and
#     both ceilings always hold;
#   - clearing the L2 folder is safe and the next open re-decodes;
#   - the global sweep prunes a vanished-folder shard, evicts oldest-first
#     across shards under a tightened global cap with the same victim on a
#     replay, enforces the global byte cap, counts/removes a corrupt shard
#     file, and clear_all_thumbnails() empties every shard;
#   - the photo folder itself is never written to.
#
# Prints exactly:
#   PHOTO_THUMB_CACHE status=ok checks=<n> hit=1 miss=1 invalidate=1 corrupt=1 evict=1 delete=1 bounded=1 readonly=1 sweep=1 global=1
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

run_once() {
	local out_file="$1"
	local run_name="$2"
	local data_dir="$SMOKE_DIR/run-$run_name"
	mkdir -p "$data_dir"
	set +e
	XDG_DATA_HOME="$data_dir" timeout 180s "$GODOT_BIN" --headless \
		--path "$ROOT/godot" res://photo_thumb_cache_smoke.tscn >"$out_file" 2>&1
	local status=$?
	set -e
	return $status
}

OUT1="$SMOKE_DIR/run1.log"
OUT2="$SMOKE_DIR/run2.log"
if ! run_once "$OUT1" 1; then
	cat "$OUT1"
	echo "Photo thumbnail cache smoke failed on run 1" >&2
	exit 1
fi
if ! run_once "$OUT2" 2; then
	cat "$OUT2"
	echo "Photo thumbnail cache smoke failed on run 2" >&2
	exit 1
fi
cat "$OUT1"
LINE1="$(grep '^PHOTO_THUMB_CACHE ' "$OUT1" | tail -1 || true)"
LINE2="$(grep '^PHOTO_THUMB_CACHE ' "$OUT2" | tail -1 || true)"
CONTRACT='^PHOTO_THUMB_CACHE status=ok checks=[0-9]+ hit=1 miss=1 invalidate=1 corrupt=1 evict=1 delete=1 bounded=1 readonly=1 sweep=1 global=1$'
if [[ ! "$LINE1" =~ $CONTRACT ]]; then
	echo "Photo thumbnail cache contract mismatch: ${LINE1:-no marker}" >&2
	exit 1
fi
if [[ "$LINE1" != "$LINE2" ]]; then
	echo "Photo thumbnail cache marker is not deterministic:" >&2
	echo "  run1: $LINE1" >&2
	echo "  run2: $LINE2" >&2
	exit 1
fi
echo "$LINE1"
echo "PHOTO_THUMB_CACHE_SMOKE status=ok"
