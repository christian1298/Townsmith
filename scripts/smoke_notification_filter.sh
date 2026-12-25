#!/usr/bin/env bash
# Notification history category/severity filter contract (docs/102, docs/100 B-126).
#
# Boots the real world scene headless and drives the real toast sink and the
# real pause overlay's Notifications panel:
#
#   NOTIFICATION_FILTER status=ok checks=<n> category=1 severity=1 empty=1 pad=1 focus=1 i18n=1
#
# It proves additive category storage/sanitization and restore, category and
# severity cycling over All plus authoritative choices, combined filters in
# chronological order, a distinct localized empty-filter state, focus/pad/ring
# traversal, EN/DE and <=120-character pseudo a11y copy, and unchanged history/
# world checksums with no save schema change.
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
set +e
OUTPUT="$(timeout 180s "$GODOT_BIN" --headless --path "$ROOT/godot" res://notification_filter_smoke.tscn 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"
if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Notification filter smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
LINE="$(grep '^NOTIFICATION_FILTER status=' <<<"$OUTPUT" | tail -1 || true)"
CONTRACT='^NOTIFICATION_FILTER status=ok checks=[0-9]+ category=1 severity=1 empty=1 pad=1 focus=1 i18n=1$'
if [[ ! "$LINE" =~ $CONTRACT ]]; then
	echo "Notification filter contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
echo "NOTIFICATION_FILTER_SMOKE OK"
