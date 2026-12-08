#!/usr/bin/env bash
# Headless contract for duplicating a save slot from the picker (docs/86).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"
if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi
if [[ ! -f "$ROOT/godot/bin/libtownsmith_core.so" ]]; then
	"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
fi
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi
run() {
	"$GODOT_BIN" --headless --path "$ROOT/godot" res://main_menu.tscn -- --slot-copy-smoke 2>&1
}
FIRST="$(run)"
SECOND="$(run)"
printf '%s\n' "$FIRST"
if ! grep -qE '^MAIN_MENU_SLOTS_COPY status=ok checks=[0-9]+ copied=1 full=1$' <<<"$FIRST"; then
	echo "Main-menu slot copy contract mismatch" >&2
	exit 1
fi
FIRST_LINE="$(grep -E '^MAIN_MENU_SLOTS_COPY ' <<<"$FIRST")"
SECOND_LINE="$(grep -E '^MAIN_MENU_SLOTS_COPY ' <<<"$SECOND")"
if [[ "$FIRST_LINE" != "$SECOND_LINE" ]]; then
	echo "Main-menu slot copy is not deterministic" >&2
	exit 1
fi
echo "MAIN_MENU_SLOTS_COPY_SMOKE status=ok runs=2"
