#!/usr/bin/env bash
# Notification history Copy/Export contract (docs/102).
#
# Boots the real world scene headless with an isolated temp XDG_DATA_HOME and
# the dedicated `--profile notification_export_smoke` profile, injects an
# isolated export directory through the pause-menu hook, and drives the real
# toast sink and Notifications panel:
#
#   NOTIFICATIONS_EXPORT status=ok checks=<n> copy=1 export=1 filter=1 search=1 empty=1 nomatch=1 pad=1 focus=1 i18n=1 readonly=1
#
# It proves unfiltered and filtered Copy/Export match the visible rows with
# localized summary/filter headers and escaped TSV columns, atomic
# deterministic `notifications.tsv` output with overwrite and explicit
# empty/no-match/oversize/IO refusals, headless clipboard fallback, keyboard/
# pad/ring behavior with typed-key search isolation, EN/DE/pseudo bounds, RTL
# geometry, and no world/history/profile/save mutation.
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
	"$GODOT_BIN" --headless --fixed-fps 60 --path "$ROOT/godot" \
	res://notification_export_smoke.tscn \
	-- --profile notification_export_smoke 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"
if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Notifications export smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
LINE="$(grep '^NOTIFICATIONS_EXPORT status=' <<<"$OUTPUT" | tail -1 || true)"
CONTRACT='^NOTIFICATIONS_EXPORT status=ok checks=[0-9]+ copy=1 export=1 filter=1 search=1 empty=1 nomatch=1 pad=1 focus=1 i18n=1 readonly=1$'
if [[ ! "$LINE" =~ $CONTRACT ]]; then
	echo "Notifications export contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
echo "NOTIFICATIONS_EXPORT_SMOKE status=ok"
