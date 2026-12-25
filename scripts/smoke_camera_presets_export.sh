#!/usr/bin/env bash
# Camera view Copy / Export TSV contract (docs/102 §2, docs/100 F-4k).
#
# Runs `godot/camera_presets_export_smoke.gd` headless twice under isolated
# temp XDG_DATA_HOME directories and requires identical markers:
#
#   CAMERA_PRESETS_EXPORT status=ok checks=<n> copy=1 export=1 full=1 escape=1 missing=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1
#
# It proves every modeled camera view of one save slot exports in deterministic
# slot/view order independent of focus and camera state; localized header and
# Missing reasons for empty/invalid rows; TSV quoting for tabs/newlines/quotes/
# backslashes; atomic `camera_presets.tsv` writes with row/byte cap and IO
# refusals; the focusable Copy/Export pair in the pause ring with Enter/A,
# D-pad, and Ctrl+C; EN/DE bounded a11y copy; and no preset, settings file,
# camera, or world mutation.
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

# Godot 4.7 can abort the first headless import in a clean worktree.
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

SMOKE_DIR="$(mktemp -d)"
trap 'rm -rf "$SMOKE_DIR"' EXIT
CONTRACT='^CAMERA_PRESETS_EXPORT status=ok checks=[0-9]+ copy=1 export=1 full=1 escape=1 missing=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1$'

run_once() {
	local label="$1"
	local xdg="$SMOKE_DIR/$label"
	mkdir -p "$xdg"
	set +e
	OUTPUT="$(XDG_DATA_HOME="$xdg" timeout 180s \
		"$GODOT_BIN" --headless --fixed-fps 60 --path "$ROOT/godot" \
		-s res://camera_presets_export_smoke.gd -- --camera-presets-export-smoke 2>&1)"
	STATUS=$?
	set -e
	printf '%s\n' "$OUTPUT"
	if [[ $STATUS -ne 0 ]]; then
		echo "Camera presets export smoke failed ($label): Godot exited with status $STATUS" >&2
		exit 1
	fi
	if grep -Fq '!base.' <<<"$OUTPUT"; then
		echo "Camera presets export smoke failed ($label): missing translation key" >&2
		exit 1
	fi
	LINE="$(grep '^CAMERA_PRESETS_EXPORT status=' <<<"$OUTPUT" | tail -1 || true)"
	if [[ ! "$LINE" =~ $CONTRACT ]]; then
		echo "Camera presets export contract mismatch ($label): ${LINE:-no marker}" >&2
		exit 1
	fi
	printf '%s\n' "$LINE" >"$SMOKE_DIR/$label.marker"
}

run_once run1
run_once run2
if ! cmp -s "$SMOKE_DIR/run1.marker" "$SMOKE_DIR/run2.marker"; then
	echo "Camera presets export runs differ:" >&2
	diff -u "$SMOKE_DIR/run1.marker" "$SMOKE_DIR/run2.marker" >&2 || true
	exit 1
fi
echo "CAMERA_PRESETS_EXPORT_SMOKE status=ok $(cat "$SMOKE_DIR/run1.marker")"
