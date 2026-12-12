#!/usr/bin/env bash
# Headless contract for save-slot preview repair (docs/97, docs/100, docs/101).
#
# The smoke builds an isolated slot directory with one missing preview, one
# corrupt PNG, and one valid PNG, then proves:
#   - the missing preview is generated and loads as a 128x72 image
#   - the corrupt PNG is copied to `<thumb>.corrupt` and regenerated
#   - the valid PNG keeps its exact bytes
#   - a second scan repairs nothing and produces identical bytes
#   - a directory with no saves is skipped
#   - the real picker's Repair previews action shows the repaired rows
#
# It runs twice and requires the same marker:
#
#   THUMB_REPAIR status=ok checks=N slots=3 repaired=2 skipped=1 corrupt=1 stable=1
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"
if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

run() {
	timeout 120s "$GODOT_BIN" --headless --path "$ROOT/godot" res://thumb_repair_smoke.tscn 2>&1
}

FIRST="$(run)"
SECOND="$(run)"
printf '%s\n' "$FIRST"
CONTRACT='^THUMB_REPAIR status=ok checks=[0-9]+ slots=3 repaired=2 skipped=1 corrupt=1 stable=1$'
if ! grep -qE "$CONTRACT" <<<"$FIRST"; then
	echo "Thumbnail repair contract mismatch: $(grep -E '^THUMB_REPAIR ' <<<"$FIRST" || echo 'no marker')" >&2
	exit 1
fi
if ! grep -qE "$CONTRACT" <<<"$SECOND"; then
	echo "Thumbnail repair contract mismatch on second run: $(grep -E '^THUMB_REPAIR ' <<<"$SECOND" || echo 'no marker')" >&2
	exit 1
fi
FIRST_LINE="$(grep -E '^THUMB_REPAIR ' <<<"$FIRST")"
SECOND_LINE="$(grep -E '^THUMB_REPAIR ' <<<"$SECOND")"
if [[ "$FIRST_LINE" != "$SECOND_LINE" ]]; then
	echo "Thumbnail repair is not deterministic" >&2
	echo "  first:  $FIRST_LINE" >&2
	echo "  second: $SECOND_LINE" >&2
	exit 1
fi
echo "THUMB_REPAIR_SMOKE status=ok runs=2"
