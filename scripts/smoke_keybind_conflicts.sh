#!/usr/bin/env bash
# Global keybind conflict smoke (docs/102, docs/100 F-4q).
#
# Proves the catalog covers every camera/build/editor/UI/system action, a
# saved duplicate key is detected, the Settings row lists it, one reset clears
# it, a conflicting assignment through the UI is refused with the other action
# named, context pairs do not false-positive, pad duplicates are detected, and
# the headless boot line stays deterministic.
#
# The run uses an isolated `--profile keybind_conflicts_smoke`, so it reads and
# writes only user://profiles/keybind_conflicts_smoke/ and removes it again.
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
	res://main_menu.tscn -- --keybind-conflicts-smoke --profile keybind_conflicts_smoke 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Keybind conflicts smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

BOOT_LINE="$(grep -E '^KEYBIND_CONFLICTS status=(ok|warn) conflicts=[0-9]+$' <<<"$OUTPUT" | tail -1 || true)"
if [[ "$BOOT_LINE" != "KEYBIND_CONFLICTS status=ok conflicts=0" ]]; then
	echo "Boot line mismatch: ${BOOT_LINE:-no boot line}" >&2
	exit 1
fi

LINE="$(grep '^KEYBIND_CONFLICTS status=ok checks=' <<<"$OUTPUT" | tail -1 || true)"
CONTRACT='^KEYBIND_CONFLICTS status=ok checks=[0-9]+ detect=1 refuse=1 list=1 reset=1 context=1 pad=1 boot=1$'
if [[ ! "$LINE" =~ $CONTRACT ]]; then
	echo "Keybind conflicts contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi

echo "$LINE"
echo "KEYBIND_CONFLICTS_SMOKE status=ok"
