#!/usr/bin/env bash
# Keybind profile import picker smoke (docs/102, docs/100 B-32 follow-up).
#
# Boots the real main menu under an isolated XDG_DATA_HOME and dedicated
# profile, opens Settings, and exercises the modal import picker: honest empty
# state, deterministic multi-file listing with invalid marks, safe Cancel
# default with Esc/B focus restore, bounded/truncated list, valid selection
# apply, invalid refusal with localized reason, keyboard/pad focus ring,
# EN/DE live copy, Reduced motion, and unchanged bindings on cancel/invalid.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"
PROFILE="keybind_import_picker_smoke"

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

TMP_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMP_ROOT"' EXIT
DATA_HOME="$TMP_ROOT/data"
mkdir -p "$DATA_HOME"

set +e
OUTPUT="$(
	XDG_DATA_HOME="$DATA_HOME" timeout 120s "$GODOT_BIN" --headless \
		--path "$ROOT/godot" res://main_menu.tscn -- \
		--keybind-import-picker-smoke --profile "$PROFILE" 2>&1
)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT" >&2
if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Keybind import picker smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

LINE="$(grep '^KEYBIND_IMPORT_PICKER ' <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^KEYBIND_IMPORT_PICKER\ status=ok\ checks=[0-9]+\ list=1\ select=1\ cancel=1\ invalid=1\ focus=1\ pad=1\ i18n=1$ ]]; then
	echo "Keybind import picker contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi

printf '%s\n' "$LINE"
echo "KEYBIND_IMPORT_PICKER_SMOKE OK"
