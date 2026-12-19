#!/usr/bin/env bash
# Persisted notification acknowledgement + unread badge contract (docs/102).
#
# Boots the real world scene headless with an isolated temp XDG_DATA_HOME and
# the dedicated `--profile notification_unread_smoke` profile, then drives the
# real toast sink and pause overlay:
#
#   NOTIFICATION_UNREAD status=ok checks=<n> unread=1 badge=1 ack=1 clear=1 pad=1 i18n=1
#   NOTIFICATION_ACK status=ok checks=<n> persist=1 reload=1 isolate=1 corrupt=1 cap=1 readonly=1
#
# It proves unread increments while closed (same-second dedupe does not add),
# the Notifications badge/a11y count, hide in photo mode, mark-read on open,
# Clear all/New City re-arm, persistence across store/world reload, named
# profile isolation, clean corrupt/missing/oversized/unknown fallback, bounded
# accepted keys, and unchanged world stores/saves. The developer's real
# default profile is never touched.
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
	"$GODOT_BIN" --headless --path "$ROOT/godot" res://notification_unread_smoke.tscn \
	-- --profile notification_unread_smoke 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"
if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Notification unread smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
UNREAD_LINE="$(grep '^NOTIFICATION_UNREAD status=' <<<"$OUTPUT" | tail -1 || true)"
ACK_LINE="$(grep '^NOTIFICATION_ACK status=' <<<"$OUTPUT" | tail -1 || true)"
UNREAD_CONTRACT='^NOTIFICATION_UNREAD status=ok checks=[0-9]+ unread=1 badge=1 ack=1 clear=1 pad=1 i18n=1$'
ACK_CONTRACT='^NOTIFICATION_ACK status=ok checks=[0-9]+ persist=1 reload=1 isolate=1 corrupt=1 cap=1 readonly=1$'
if [[ ! "$UNREAD_LINE" =~ $UNREAD_CONTRACT ]]; then
	echo "Notification unread contract mismatch: ${UNREAD_LINE:-no marker}" >&2
	exit 1
fi
if [[ ! "$ACK_LINE" =~ $ACK_CONTRACT ]]; then
	echo "Notification ack contract mismatch: ${ACK_LINE:-no marker}" >&2
	exit 1
fi
echo "NOTIFICATION_UNREAD_SMOKE OK"
