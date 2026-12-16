#!/usr/bin/env bash
# Non-movement action rebinding smoke (docs/101, docs/102).
#
# Runs the headless GDScript contract for the ten rebindable actions (six
# non-movement actions plus the four D-021 time controls), then prints
# the pinned marker. It uses an isolated user:// binding file, so a developer's
# real input_bindings.cfg is never read or written.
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

# Exercise the visible Settings row and its per-row capture in the menu.
set +e
UI_OUTPUT="$(timeout 60s "$GODOT_BIN" --headless --path "$ROOT/godot" \
	res://main_menu.tscn -- --action-rebind-ui-smoke 2>&1)"
UI_STATUS=$?
set -e
printf '%s\n' "$UI_OUTPUT" >&2
if [[ $UI_STATUS -ne 0 ]]; then
	echo "Action rebind UI smoke failed: Godot exited with status $UI_STATUS" >&2
	exit 1
fi
UI_LINE="$(grep '^MENU_ACTION_REBIND ' <<<"$UI_OUTPUT" | tail -1 || true)"
if [[ ! "$UI_LINE" =~ ^MENU_ACTION_REBIND\ status=ok\ checks=[0-9]+\ rows=10\ capture=1\ conflict=1\ reserved=1\ cancel=1\ reset=1$ ]]; then
	echo "Action rebind UI contract mismatch: ${UI_LINE:-no marker}" >&2
	exit 1
fi

set +e
OUTPUT="$(timeout 60s "$GODOT_BIN" --headless --path "$ROOT/godot" \
	--script res://action_rebind_smoke.gd 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT" >&2
if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Action rebind smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
LINE="$(grep '^ACTION_REBIND ' <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^ACTION_REBIND\ status=ok\ checks=[0-9]+\ actions=10\ captured=1\ conflict=1\ cancel=1\ persist=1\ reset=1$ ]]; then
	echo "Action rebind contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi

printf '%s\n' "$LINE"

PROFILE_OUTPUT="$(timeout 120s "$GODOT_BIN" --headless --path "$ROOT/godot" -s res://keybind_profiles_smoke.gd 2>&1)"
PROFILE_STATUS=$?
printf '%s\n' "$PROFILE_OUTPUT" >&2
if [[ $PROFILE_STATUS -ne 0 ]]; then
	echo "Keybind profile smoke failed: Godot exited with status $PROFILE_STATUS" >&2
	exit 1
fi
PROFILE_LINE="$(grep '^KEYBIND_PROFILES ' <<<"$PROFILE_OUTPUT" | tail -1 || true)"
if [[ ! "$PROFILE_LINE" =~ ^KEYBIND_PROFILES\ status=ok\ checks=[0-9]+\ export=1\ import=1\ roundtrip=1\ malformed=1\ version=1\ conflict=1\ pad=1\ i18n=1$ ]]; then
	echo "Keybind profile contract mismatch: ${PROFILE_LINE:-no marker}" >&2
	exit 1
fi
printf '%s\n' "$PROFILE_LINE"
