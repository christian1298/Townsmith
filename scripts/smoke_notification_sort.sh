#!/usr/bin/env bash
# Notification history deterministic read-only sort contract (docs/102).
#
# Boots the real world scene headless twice with isolated temp XDG_DATA_HOME
# directories and the dedicated `--profile notification_sort_smoke` profile,
# then drives the real toast sink and the real pause overlay's Notifications
# panel. Both runs must produce identical markers:
#
#   NOTIFICATION_SORT status=ok checks=<n> time=1 oldest=1 severity=1 category=1 name=1 tie=1 filter=1 export=1 focus=1 pad=1 i18n=1 readonly=1
#
# It proves default/newest preservation, oldest/severity/category/name sort
# orders with deterministic day/time/seq/arrival tie-breakers, filter+search
# before sort, Copy/Export TSV matching visible order with the existing
# header/atomic contract, focus/pad/keyboard/click cycling and session
# persistence, EN/DE + bounded pseudo a11y copy, and no history/world/save/
# profile writes.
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
CONTRACT='^NOTIFICATION_SORT status=ok checks=[0-9]+ time=1 oldest=1 severity=1 category=1 name=1 tie=1 filter=1 export=1 focus=1 pad=1 i18n=1 readonly=1$'
run_once() {
	local label="$1"
	local xdg="$SMOKE_DIR/$label"
	mkdir -p "$xdg"
	set +e
	OUTPUT="$(XDG_DATA_HOME="$xdg" timeout 240s \
		"$GODOT_BIN" --headless --fixed-fps 60 --path "$ROOT/godot" \
		res://notification_sort_smoke.tscn \
		-- --profile notification_sort_smoke 2>&1)"
	STATUS=$?
	set -e
	printf '%s\n' "$OUTPUT"
	if [[ $STATUS -ne 0 ]]; then
		echo "Notification sort smoke failed ($label): Godot exited with status $STATUS" >&2
		exit 1
	fi
	LINE="$(grep '^NOTIFICATION_SORT status=' <<<"$OUTPUT" | tail -1 || true)"
	if [[ ! "$LINE" =~ $CONTRACT ]]; then
		echo "Notification sort contract mismatch ($label): ${LINE:-no marker}" >&2
		exit 1
	fi
	MARKERS+=("$LINE")
}
MARKERS=()
run_once run1
run_once run2
if [[ "${MARKERS[0]}" != "${MARKERS[1]}" ]]; then
	echo "Notification sort runs differ: ${MARKERS[0]} != ${MARKERS[1]}" >&2
	exit 1
fi
echo "NOTIFICATION_SORT_SMOKE OK"
