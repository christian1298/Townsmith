#!/usr/bin/env bash
# Toast centre full-history Copy / Export TSV contract (docs/102).
#
# Boots the real world scene headless twice with isolated temp XDG_DATA_HOME
# directories and the dedicated `--profile toast_export_smoke` profile, then
# drives the toast centre model and the real pause overlay's Notifications
# panel. Both runs must produce identical markers:
#
#   TOAST_EXPORT status=ok checks=<n> copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1
#
# It proves full-history Copy/Export independent of panel filters, scroll, and
# selection; deterministic newest-first tie-break order; TSV escaping for
# tabs/newlines/quotes/backslashes; `—` + localized Missing reasons; atomic
# `notifications.tsv` writes under an injected directory with row/byte cap
# refusals; the focusable Copy/Export ring with Enter/Space/A/click and D-pad
# activation; EN/DE/pseudo bounded a11y copy; and no history, world, save, or
# profile mutation.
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
CONTRACT='^TOAST_EXPORT status=ok checks=[0-9]+ copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1$'
run_once() {
	local label="$1"
	local xdg="$SMOKE_DIR/$label"
	mkdir -p "$xdg"
	set +e
	OUTPUT="$(XDG_DATA_HOME="$xdg" timeout 240s \
		"$GODOT_BIN" --headless --fixed-fps 60 --path "$ROOT/godot" \
		res://toast_export_smoke.tscn \
		-- --profile toast_export_smoke 2>&1)"
	STATUS=$?
	set -e
	printf '%s\n' "$OUTPUT"
	if [[ $STATUS -ne 0 ]]; then
		echo "Toast export smoke failed ($label): Godot exited with status $STATUS" >&2
		exit 1
	fi
	if grep -Fq '!base.' <<<"$OUTPUT"; then
		echo "Toast export smoke failed ($label): missing translation key" >&2
		exit 1
	fi
	LINE="$(grep '^TOAST_EXPORT status=' <<<"$OUTPUT" | tail -1 || true)"
	if [[ ! "$LINE" =~ $CONTRACT ]]; then
		echo "Toast export contract mismatch ($label): ${LINE:-no marker}" >&2
		exit 1
	fi
	printf '%s\n' "$LINE" >"$SMOKE_DIR/$label.marker"
}
run_once run1
run_once run2
if ! cmp -s "$SMOKE_DIR/run1.marker" "$SMOKE_DIR/run2.marker"; then
	echo "Toast export runs differ:" >&2
	diff -u "$SMOKE_DIR/run1.marker" "$SMOKE_DIR/run2.marker" >&2 || true
	exit 1
fi
echo "TOAST_EXPORT_SMOKE status=ok $(cat "$SMOKE_DIR/run1.marker")"
