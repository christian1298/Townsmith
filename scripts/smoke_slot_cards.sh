#!/usr/bin/env bash
# Headless contract for the main-menu save-slot cards (docs/100, docs/101).
#
# Builds an isolated slot directory with one full-metadata save (name, day,
# population, thumbnail), one save whose sidecar has only a city name, and one
# empty slot, then proves:
#   - the card shows the city, `Pop`, `Day`, and a local save stamp
#   - a missing day/population renders as `—`, never a fake zero
#   - the thumbnail appears only where a valid PNG exists
#   - occupied and empty cards are distinguishable by text
#   - the card is a keyboard/pad focus stop in row order
#   - activating the card keeps the existing slot hand-off
#
# It runs twice and requires the same marker:
#
#   SLOT_CARDS status=ok checks=N name=1 day=1 population=1 date=1 thumb=1 empty=1 pad=1
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"
if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

run() {
	timeout 120s "$GODOT_BIN" --headless --path "$ROOT/godot" res://slot_cards_smoke.tscn 2>&1
}

FIRST="$(run)"
SECOND="$(run)"
printf '%s\n' "$FIRST"
CONTRACT='^SLOT_CARDS status=ok checks=[0-9]+ name=1 day=1 population=1 date=1 thumb=1 empty=1 pad=1$'
if ! grep -qE "$CONTRACT" <<<"$FIRST"; then
	echo "Save slot card contract mismatch: $(grep -E '^SLOT_CARDS ' <<<"$FIRST" || echo 'no marker')" >&2
	exit 1
fi
if ! grep -qE "$CONTRACT" <<<"$SECOND"; then
	echo "Save slot card contract mismatch on second run: $(grep -E '^SLOT_CARDS ' <<<"$SECOND" || echo 'no marker')" >&2
	exit 1
fi
FIRST_LINE="$(grep -E '^SLOT_CARDS ' <<<"$FIRST")"
SECOND_LINE="$(grep -E '^SLOT_CARDS ' <<<"$SECOND")"
if [[ "$FIRST_LINE" != "$SECOND_LINE" ]]; then
	echo "Save slot cards are not deterministic" >&2
	echo "  first:  $FIRST_LINE" >&2
	echo "  second: $SECOND_LINE" >&2
	exit 1
fi
echo "SLOT_CARDS_SMOKE status=ok runs=2"
