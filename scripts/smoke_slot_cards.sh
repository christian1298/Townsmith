#!/usr/bin/env bash
# Headless contract for the main-menu save-slot cards (docs/100, docs/101).
#
# Builds an isolated slot directory with one full-metadata save (name, day,
# population, city age/tier/buildings, thumbnail), one save whose sidecar has
# only a city name (legacy fields missing), and one empty slot, then proves:
#   - the card shows the city, `Pop`, `Day`, `Age`/`Tier`/`Buildings`, and a
#     local save stamp
#   - a missing day/population/age/tier/buildings renders as `—`, never a fake zero
#   - malformed/wrong-typed/mismatched info fields fall back safely
#   - atomic info writes preserve thumbnail_pose and unknown future keys
#   - the thumbnail appears only where a valid PNG exists
#   - occupied and empty cards are distinguishable by text
#   - the card is a keyboard/pad focus stop in row order
#   - activating the card keeps the existing slot hand-off
#   - sorting still uses age_days/population and ignores the new metadata
#   - EN/DE card and a11y details stay localized
#
# It also runs the world-side writer smoke (`--slot-metadata-smoke`) twice to
# prove every save path writes matching additive metadata:
#
#   SLOT_CARDS status=ok checks=N name=1 day=1 population=1 date=1 thumb=1 empty=1 pad=1
#   SLOT_METADATA status=ok checks=N age=1 tier=1 buildings=1 legacy=1 fallback=1 a11y=1 pad=1 i18n=1
#   SLOT_METADATA_WRITE status=ok checks=N manual=1 pause=1 async=1 save_as=1 pose=1 atomic=1 fields=1
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"
if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

run_cards() {
	timeout 120s "$GODOT_BIN" --headless --path "$ROOT/godot" res://slot_cards_smoke.tscn 2>&1
}

FIRST="$(run_cards)"
SECOND="$(run_cards)"
printf '%s\n' "$FIRST"
CARDS_CONTRACT='^SLOT_CARDS status=ok checks=[0-9]+ name=1 day=1 population=1 date=1 thumb=1 empty=1 pad=1$'
if ! grep -qE "$CARDS_CONTRACT" <<<"$FIRST"; then
	echo "Save slot card contract mismatch: $(grep -E '^SLOT_CARDS ' <<<"$FIRST" || echo 'no marker')" >&2
	exit 1
fi
if ! grep -qE "$CARDS_CONTRACT" <<<"$SECOND"; then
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
META_CONTRACT='^SLOT_METADATA status=ok checks=[0-9]+ age=1 tier=1 buildings=1 legacy=1 fallback=1 a11y=1 pad=1 i18n=1$'
if ! grep -qE "$META_CONTRACT" <<<"$FIRST"; then
	echo "Slot metadata contract mismatch: $(grep -E '^SLOT_METADATA ' <<<"$FIRST" || echo 'no marker')" >&2
	exit 1
fi
if ! grep -qE "$META_CONTRACT" <<<"$SECOND"; then
	echo "Slot metadata contract mismatch on second run: $(grep -E '^SLOT_METADATA ' <<<"$SECOND" || echo 'no marker')" >&2
	exit 1
fi
META_FIRST="$(grep -E '^SLOT_METADATA ' <<<"$FIRST")"
META_SECOND="$(grep -E '^SLOT_METADATA ' <<<"$SECOND")"
if [[ "$META_FIRST" != "$META_SECOND" ]]; then
	echo "Slot metadata cards are not deterministic" >&2
	echo "  first:  $META_FIRST" >&2
	echo "  second: $META_SECOND" >&2
	exit 1
fi

if [[ ! -f "$ROOT/godot/bin/libtownsmith_core.so" ]]; then
	echo "GDExtension library missing; building debug..." >&2
	"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
fi
if [[ ! -d "$ROOT/godot/.godot" ]]; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1 \
		|| "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi
run_writer() {
	timeout 120s "$GODOT_BIN" --headless --path "$ROOT/godot" \
		res://world_placement.tscn -- --slot-metadata-smoke 2>&1
}
WRITE_FIRST="$(run_writer)"
WRITE_SECOND="$(run_writer)"
printf '%s\n' "$WRITE_FIRST"
WRITE_CONTRACT='^SLOT_METADATA_WRITE status=ok checks=[0-9]+ manual=1 pause=1 async=1 save_as=1 pose=1 atomic=1 fields=1$'
if ! grep -qE "$WRITE_CONTRACT" <<<"$WRITE_FIRST"; then
	echo "Slot metadata writer contract mismatch: $(grep -E '^SLOT_METADATA_WRITE ' <<<"$WRITE_FIRST" || echo 'no marker')" >&2
	exit 1
fi
if ! grep -qE "$WRITE_CONTRACT" <<<"$WRITE_SECOND"; then
	echo "Slot metadata writer contract mismatch on second run: $(grep -E '^SLOT_METADATA_WRITE ' <<<"$WRITE_SECOND" || echo 'no marker')" >&2
	exit 1
fi
WRITE_A="$(grep -E '^SLOT_METADATA_WRITE ' <<<"$WRITE_FIRST" | tail -1)"
WRITE_B="$(grep -E '^SLOT_METADATA_WRITE ' <<<"$WRITE_SECOND" | tail -1)"
if [[ "$WRITE_A" != "$WRITE_B" ]]; then
	echo "Slot metadata writer is not deterministic" >&2
	echo "  first:  $WRITE_A" >&2
	echo "  second: $WRITE_B" >&2
	exit 1
fi

echo "SLOT_CARDS_SMOKE status=ok runs=2"
echo "SLOT_METADATA_SMOKE status=ok"
echo "SLOT_METADATA_SMOKE OK"
echo "SLOT_METADATA_WRITE_SMOKE status=ok runs=2"
echo "SLOT_METADATA_WRITE_SMOKE OK"
