#!/usr/bin/env bash
# Headless contract for real save-slot thumbnails (docs/100 C-17, docs/101).
#
# Runs `godot/save_thumb_smoke.gd` twice against an isolated
# `user://save_thumb_smoke/` campaign root. Each run proves deterministic capture,
# picker/Save As display, corrupt fallback, repair, and Clear thumbnails, and
# prints the same marker:
#
#   SAVE_THUMBS status=ok checks=N capture=1 show=1 fallback=1 repair=1 clear=1 stable=1
#
# The two runs must also report the same save SHA-256, proving the thumbnail
# sidecar never leaks into the save bytes.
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

run() {
	timeout 120s "$GODOT_BIN" --headless --path "$ROOT/godot" \
		res://save_thumb_smoke.tscn 2>&1
}

FIRST="$(run)"
SECOND="$(run)"
printf '%s\n' "$FIRST"

CONTRACT='^SAVE_THUMBS status=ok checks=[0-9]+ capture=1 show=1 fallback=1 repair=1 clear=1 stable=1$'
if ! grep -qE "$CONTRACT" <<<"$FIRST"; then
	echo "Save thumbnail contract mismatch: $(grep -E '^SAVE_THUMBS ' <<<"$FIRST" || echo 'no marker')" >&2
	exit 1
fi
if ! grep -qE "$CONTRACT" <<<"$SECOND"; then
	echo "Save thumbnail contract mismatch on second run: $(grep -E '^SAVE_THUMBS ' <<<"$SECOND" || echo 'no marker')" >&2
	exit 1
fi

FIRST_LINE="$(grep -E '^SAVE_THUMBS ' <<<"$FIRST")"
SECOND_LINE="$(grep -E '^SAVE_THUMBS ' <<<"$SECOND")"
if [[ "$FIRST_LINE" != "$SECOND_LINE" ]]; then
	echo "Save thumbnail smoke is not deterministic" >&2
	echo "  first:  $FIRST_LINE" >&2
	echo "  second: $SECOND_LINE" >&2
	exit 1
fi

SHA_CONTRACT='^SAVE_THUMBS_SAVE sha256=[0-9a-f]{64}$'
FIRST_SHA="$(grep -E '^SAVE_THUMBS_SAVE ' <<<"$FIRST" | tail -1 || true)"
SECOND_SHA="$(grep -E '^SAVE_THUMBS_SAVE ' <<<"$SECOND" | tail -1 || true)"
if [[ ! "$FIRST_SHA" =~ $SHA_CONTRACT || ! "$SECOND_SHA" =~ $SHA_CONTRACT ]]; then
	echo "Save thumbnail checksum line missing or malformed" >&2
	exit 1
fi
if [[ "$FIRST_SHA" != "$SECOND_SHA" ]]; then
	echo "Save bytes changed between identical runs" >&2
	echo "  first:  $FIRST_SHA" >&2
	echo "  second: $SECOND_SHA" >&2
	exit 1
fi

echo "SAVE_THUMBS_SMOKE status=ok runs=2 ${FIRST_SHA}"
