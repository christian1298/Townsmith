#!/usr/bin/env bash
# Actionable notification history contract (docs/100 B-126, docs/101, docs/102).
#
# Boots the real world scene headless and drives the real toast sink, the real
# pause overlay, and the real Mayor-camera easing path:
#
#   NOTIFICATION_ACTIONS status=ok checks=<n> anchor=1 activate=1 disabled=1 stale=1 pad=1 reduced=1 readonly=1 i18n=1
#
# It proves an anchored history row advertises and activates its action
# (Enter/Space/A/click) to close the panel and overlay, resume consistently,
# restore gameplay focus, and fly the camera to the recorded anchor; rows
# without a usable anchor stay visible but muted and non-actionable with a
# localized reason; stale/replaced/refused anchors stay open and paused without
# moving the camera; D-pad navigation works; Reduced motion snaps instantly;
# Clear all, Close, and Esc/B behavior is preserved; EN/DE/pseudo a11y copy is
# bounded at 120 characters; and every world checksum stays unchanged.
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
OUTPUT="$(timeout 180s "$GODOT_BIN" --headless --path "$ROOT/godot" res://notification_actions_smoke.tscn 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"
if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Notification actions smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
LINE="$(grep '^NOTIFICATION_ACTIONS status=' <<<"$OUTPUT" | tail -1 || true)"
CONTRACT='^NOTIFICATION_ACTIONS status=ok checks=[0-9]+ anchor=1 activate=1 disabled=1 stale=1 pad=1 reduced=1 readonly=1 i18n=1$'
if [[ ! "$LINE" =~ $CONTRACT ]]; then
	echo "Notification actions contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
echo "NOTIFICATION_ACTIONS_SMOKE OK"
