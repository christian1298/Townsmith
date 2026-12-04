#!/usr/bin/env bash
# Deterministic resource-pack texture application smoke.
#
# Runs the same preview scene twice and requires identical markers. The scene
# loads two fixture packs, applies the last-in-ID-order override, and falls
# back to a generated placeholder for the missing asset.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT="${GODOT:-godot}"
TMP="${TMPDIR:-/tmp}"
WORK="$(mktemp -d "$TMP/townsmith-resource-apply.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

run_once() {
  local out="$1"
  TMPDIR="$TMP" "$GODOT" --headless --path "$ROOT/godot" res://resource_preview.tscn \
    >"$out" 2>&1
}

run_once "$WORK/first.log"
run_once "$WORK/second.log"

for marker in \
  '^RESOURCE_APPLY status=ok packs=2 keys=3 effective=2 missing=1$' \
  '^RESOURCE_APPLY_KEYS keys=icon:build,icon:road$' \
  '^RESOURCE_APPLY_A11Y status=ok checks=4$'; do
  count="$(grep -Ec "$marker" "$WORK/first.log" || true)"
  if [ "$count" -ne 1 ]; then
    echo "RESOURCE_APPLY_SMOKE status=failed marker=$marker count=$count" >&2
    exit 1
  fi
done

grep -E '^RESOURCE_APPLY' "$WORK/first.log" >"$WORK/first.markers"
grep -E '^RESOURCE_APPLY' "$WORK/second.log" >"$WORK/second.markers"
diff -u "$WORK/first.markers" "$WORK/second.markers"

echo "RESOURCE_APPLY_SMOKE status=ok runs=2 markers=3"
