#!/usr/bin/env bash
# Main-menu Settings smoke (docs/102, docs/86).
#
# Proves the Settings overlay is reachable from the front-end shell with no
# city loaded: the button opens the same panel the pause menu points at,
# changes preview and persist to the active profile, Cancel restores, the
# world-only Autosave row is shown disabled with an explanation, the focus
# trap and Esc return work, EN/DE switch live, and Reduced motion opens the
# panel instantly.
#
# The run uses an isolated `--profile menu_settings_smoke`, so it writes only
# user://profiles/menu_settings_smoke/ and removes it again.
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

# Godot 4.7 can abort the first headless import in a clean worktree. Retry once.
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

set +e
OUTPUT="$(timeout 60s "$GODOT_BIN" --headless --path "$ROOT/godot" \
	res://main_menu.tscn -- --menu-settings-smoke --profile menu_settings_smoke 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Menu settings smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

LINE="$(grep '^MENU_SETTINGS status=' <<<"$OUTPUT" | tail -1 || true)"
if [[ -z "$LINE" ]]; then
	echo "Menu settings smoke failed: no MENU_SETTINGS marker" >&2
	exit 1
fi
CONTRACT='^MENU_SETTINGS status=ok checks=[0-9]+ open=1 cancel=1 persist=1 disabled=1 focus=1 language=1 instant=1$'
if [[ ! "$LINE" =~ $CONTRACT ]]; then
	echo "Menu settings contract mismatch: $LINE" >&2
	exit 1
fi
if grep -q '^MENU_SETTINGS_FAIL ' <<<"$OUTPUT"; then
	echo "Menu settings smoke failed: a check reported a failure" >&2
	exit 1
fi

echo "$LINE"
echo "MENU_SETTINGS_SMOKE status=ok"
