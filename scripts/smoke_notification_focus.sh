#!/usr/bin/env bash
# Expanded notification camera-focus contract (docs/02, docs/17, docs/57,
# docs/100 B-126/B-129, docs/102).
#
# Boots the real world scene headless and drives real emitters, the real toast
# sink, the real pause overlay, and the real Mayor-camera easing path:
#
#   NOTIFICATION_FOCUS status=ok checks=<n> target=1 missing=1 global=1 pad=1 readonly=1 i18n=1
#
# It proves event start/finish cells, settlement land-value drops, service
# staffing sites, full landfills, building repair/upgrade, road centres, zone
# growth results, and first-hour Show me targets carry authoritative anchors;
# missing/stale targets stay targetless; global notices stay targetless with
# honest non-actionable rows; D-pad/Enter/A/Esc/B preserve modal and focus
# behavior; EN/DE copy differs; photo mode refuses focus; and focus actions
# never change core checksums.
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
OUTPUT="$(timeout 240s "$GODOT_BIN" --headless --path "$ROOT/godot" res://notification_focus_smoke.tscn 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"
if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Notification focus smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
LINE="$(grep '^NOTIFICATION_FOCUS status=' <<<"$OUTPUT" | tail -1 || true)"
CONTRACT='^NOTIFICATION_FOCUS status=ok checks=[0-9]+ target=1 missing=1 global=1 pad=1 readonly=1 i18n=1$'
if [[ ! "$LINE" =~ $CONTRACT ]]; then
	echo "Notification focus contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
echo "NOTIFICATION_FOCUS_SMOKE OK"
