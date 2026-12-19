#!/usr/bin/env bash
# Notification history live search contract (docs/102, docs/100 B-126).
#
# Boots the real world scene headless with an isolated temp XDG_DATA_HOME and
# the dedicated `--profile notification_search_smoke` profile, then drives the
# real toast sink and the real pause overlay's Notifications panel:
#
#   NOTIFICATION_SEARCH status=ok checks=<n> query=1 combine=1 empty=1 clear=1 keys=1 focus=1 i18n=1 readonly=1
#
# It proves live trimmed/case-insensitive matching over localized and raw row
# fields plus anchor indicators, AND combination with category/severity
# filters, distinct no-history vs no-match copy, Clear search/focus restore,
# typed-key isolation from world hotkeys, keyboard/pad/focus and reduced
# motion behavior, EN/DE and bounded pseudo a11y copy, and unchanged world/
# save/profile/history state with a fresh session starting query-empty.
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
set +e
OUTPUT="$(XDG_DATA_HOME="$SMOKE_DIR" timeout 240s \
	"$GODOT_BIN" --headless --path "$ROOT/godot" res://notification_search_smoke.tscn \
	-- --profile notification_search_smoke 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"
if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Notification search smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
LINE="$(grep '^NOTIFICATION_SEARCH status=' <<<"$OUTPUT" | tail -1 || true)"
CONTRACT='^NOTIFICATION_SEARCH status=ok checks=[0-9]+ query=1 combine=1 empty=1 clear=1 keys=1 focus=1 i18n=1 readonly=1$'
if [[ ! "$LINE" =~ $CONTRACT ]]; then
	echo "Notification search contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
echo "NOTIFICATION_SEARCH_SMOKE status=ok"
