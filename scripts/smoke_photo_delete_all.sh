#!/usr/bin/env bash
# Photo gallery confirmed Delete all contract (docs/102 §4).
#
# Runs the real photo_gallery.gd module headless under an isolated
# XDG_DATA_HOME and asserts:
#   - the focusable Delete all action sits in the grid/Sort/Delete all ring,
#     is enabled only with readable gallery entries, and exposes localized
#     name/description/action labels;
#   - the confirmation defaults to Cancel (Cancel/Esc/pad B restore focus to
#     Delete all with no file or cache changes) and uses the Delete all action
#     label/count;
#   - empty and missing/unavailable galleries refuse with localized status and
#     never open a confirmation;
#   - confirming removes every listed readable PNG, leaves corrupt/unreadable,
#     nested, and outside-root files untouched, invalidates every deleted
#     path's cached thumbnail/preview, and refreshes to the empty state;
#   - partial failures deterministically delete the rest, report
#     removed/failed/total (both sabotaged-entry and read-only directory
#     cases), keep failed files/entries, and restore focus safely;
#   - a listed file vanished before confirmation is ignored safely;
#   - EN/DE keys are distinct, placeholder-matched, and bounded <= 120.
#
# Prints exactly:
#   PHOTO_GALLERY_DELETE_ALL status=ok checks=<n> button=1 confirm=1 cancel=1 pad=1 empty=1 full=1 partial=1 missing=1 safety=1 cache=1 focus=1 i18n=1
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
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi
SMOKE_DIR="$(mktemp -d)"
trap 'rm -rf "$SMOKE_DIR"' EXIT
export XDG_DATA_HOME="$SMOKE_DIR/xdg"
mkdir -p "$XDG_DATA_HOME"
OUTPUT=""
GODOT_STATUS=0
set +e
OUTPUT="$(timeout 180s "$GODOT_BIN" --headless --path "$ROOT/godot" \
	res://photo_gallery_delete_all_smoke.tscn 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"
if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Photo gallery delete-all smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
LINE="$(grep '^PHOTO_GALLERY_DELETE_ALL ' <<<"$OUTPUT" | tail -1 || true)"
CONTRACT='^PHOTO_GALLERY_DELETE_ALL status=ok checks=[0-9]+ button=1 confirm=1 cancel=1 pad=1 empty=1 full=1 partial=1 missing=1 safety=1 cache=1 focus=1 i18n=1$'
if [[ ! "$LINE" =~ $CONTRACT ]]; then
	echo "Photo gallery delete-all contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
echo "$LINE"
echo "PHOTO_GALLERY_DELETE_ALL_SMOKE status=ok"
