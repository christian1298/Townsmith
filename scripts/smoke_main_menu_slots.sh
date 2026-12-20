#!/usr/bin/env bash
# m0-smoke
# Headless contract for the three-slot picker on the main menu (docs/86).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"
if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi
run() {
	timeout 120s "$GODOT_BIN" --headless --path "$ROOT/godot" res://main_menu.tscn -- --menu-slots-smoke 2>&1
}
FIRST="$(run)"
SECOND="$(run)"
printf '%s\n' "$FIRST"
if ! grep -qE '^MAIN_MENU_SUMMARY status=ok checks=[0-9]+ named=1 multi=1$' <<<"$FIRST"; then
	echo "Main-menu slot summary contract mismatch" >&2
	exit 1
fi
if ! grep -qE '^MAIN_MENU_SLOTS status=ok checks=[0-9]+ slots=3 readable=1$' <<<"$FIRST"; then
	echo "Main-menu slot picker contract mismatch" >&2
	exit 1
fi
if ! grep -qE '^SLOT_META status=ok checks=[0-9]+ pop=1 age=1 legacy=1$' <<<"$FIRST"; then
	echo "Slot metadata contract mismatch: $(grep -E '^SLOT_META ' <<<"$FIRST" || echo 'no marker')" >&2
	exit 1
fi
if ! grep -qE '^SLOT_SORT status=ok name=1 population=1 age=1 saved=1 missing=1 persist=1$' <<<"$FIRST"; then
	echo "Slot sort contract mismatch: $(grep -E '^SLOT_SORT ' <<<"$FIRST" || echo 'no marker')" >&2
	exit 1
fi
FIRST_LINE="$(grep -E '^MAIN_MENU_SLOTS ' <<<"$FIRST")"
SECOND_LINE="$(grep -E '^MAIN_MENU_SLOTS ' <<<"$SECOND")"
if [[ "$FIRST_LINE" != "$SECOND_LINE" ]]; then
	echo "Main-menu slot picker is not deterministic" >&2
	exit 1
fi
echo "MAIN_MENU_SLOTS_SMOKE status=ok runs=2"
