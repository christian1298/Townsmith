#!/usr/bin/env bash
# Keybind conflict list deterministic sort contract (docs/102 §5).
#
# Drives the real main_menu Settings panel over an isolated profile and temp
# XDG_DATA_HOME and requires:
#   KEYBIND_CONFLICTS_SORT status=ok checks=<n> default=1 action=1 binding=1 kind=1 cycle=1 display=1 export=1 focus=1 i18n=1 readonly=1
#   KEYBIND_CONFLICTS_SORT_SMOKE status=ok
#
# Covers Default scan-order preservation, Action/Binding/Kind exact orders
# with action-id and slot tie-breakers, input-order determinism, the focusable
# Sort row and its focus-ring neighbors, displayed-row/shared-model agreement,
# EN/DE indicators with bounded pseudo-safe a11y copy, session reset on close,
# and unchanged live bindings.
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

XDG_DATA_HOME="$(mktemp -d)"
trap 'rm -rf "$XDG_DATA_HOME"' EXIT

set +e
OUTPUT="$(XDG_DATA_HOME="$XDG_DATA_HOME" timeout 180s \
	"$GODOT_BIN" --headless --path "$ROOT/godot" \
	res://keybind_conflicts_sort_smoke.tscn \
	-- --profile keybind_conflicts_sort_smoke 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Keybind conflicts sort smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

LINE="$(grep '^KEYBIND_CONFLICTS_SORT status=' <<<"$OUTPUT" | tail -1 || true)"
CONTRACT='^KEYBIND_CONFLICTS_SORT status=ok checks=[0-9]+ default=1 action=1 binding=1 kind=1 cycle=1 display=1 export=1 focus=1 i18n=1 readonly=1$'
if [[ ! "$LINE" =~ $CONTRACT ]]; then
	echo "Keybind conflicts sort contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi

echo "$LINE"
echo "KEYBIND_CONFLICTS_SORT_SMOKE status=ok"
