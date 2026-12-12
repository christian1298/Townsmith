#!/usr/bin/env bash
# Per-category notification preferences contract (docs/100, docs/101, docs/102).
#
# Boots the real world scene and the real main menu headless with an isolated
# profile and drives the actual toast sink plus the five Settings rows:
#
#   TOAST_PREFS status=ok checks=<n> banner=1 history=1 off=1 errors=1 persist=1 apply=1 pad=1
#
# It proves Banner shows the line without a history row, Banner+history does
# both, Off suppresses the banner and drops a non-error row, System/errors
# always records errors (even with banners off), a change applies to the next
# toast without a restart, unknown values sanitize, and the five rows are focus
# stops in the Settings ring.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"
PROFILE="toast_prefs_smoke"
if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi
if [[ ! -f "$ROOT/godot/bin/libtownsmith_core.so" ]]; then
	echo "GDExtension library missing; building debug..." >&2
	"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
fi
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi
set +e
OUTPUT="$(timeout 120s "$GODOT_BIN" --headless --path "$ROOT/godot" \
	res://toast_prefs_smoke.tscn -- --toast-prefs-smoke --profile "$PROFILE" 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"
if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Toast preferences smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
LINE="$(grep '^TOAST_PREFS status=' <<<"$OUTPUT" | tail -1 || true)"
CONTRACT='^TOAST_PREFS status=ok checks=[0-9]+ banner=1 history=1 off=1 errors=1 persist=1 apply=1 pad=1$'
if [[ ! "$LINE" =~ $CONTRACT ]]; then
	echo "Toast preferences contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
