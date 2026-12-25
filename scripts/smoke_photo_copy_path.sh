#!/usr/bin/env bash
# Photo gallery Copy path contract (docs/102 §4).
#
# Runs `godot/photo_copy_path_smoke.tscn` headless twice under isolated temp
# XDG_DATA_HOME dirs and requires:
#   PHOTO_COPY_PATH status=ok checks=<n> copy=1 path=1 preview=1 empty=1 focus=1 pad=1 i18n=1 readonly=1
#   PHOTO_COPY_PATH_SMOKE status=ok
#
# The contract covers the focusable Copy path action in the gallery action bar
# (grid -> Sort -> Copy path -> Delete all ring), visible/enabled/focusable
# only while open on a readable selected entry with valid focus fallbacks,
# exact absolute OS path copying for grid and synced preview slideshow, the
# headless/injectable clipboard seam (exact recorded text, honest unavailable
# refusal), click/Enter/Space/A/Ctrl+C and pad activation, world Ctrl+C routing
# only while open, EN/DE/pseudo bounds, RTL mirroring through UiDirection, and
# unchanged photos/files/cache/checksums.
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
CONTRACT='^PHOTO_COPY_PATH status=ok checks=[0-9]+ copy=1 path=1 preview=1 empty=1 focus=1 pad=1 i18n=1 readonly=1$'

run_once() {
	local log="$1" data_dir="$2" output status marker
	set +e
	output="$(XDG_DATA_HOME="$data_dir" timeout 180s \
		"$GODOT_BIN" --headless --fixed-fps 60 --path "$ROOT/godot" \
		res://photo_copy_path_smoke.tscn 2>&1)"
	status=$?
	set -e
	printf '%s\n' "$output" >&2
	if [[ $status -ne 0 ]]; then
		echo "Photo copy path smoke failed: Godot exited with status $status" >&2
		exit 1
	fi
	if grep -Fq '!base.ui.' <<<"$output"; then
		echo "Photo copy path smoke failed: missing translation key" >&2
		exit 1
	fi
	if ! grep -Fqx 'PHOTO_COPY_PATH_SMOKE status=ok' <<<"$output"; then
		echo "Photo copy path smoke failed: no success marker" >&2
		exit 1
	fi
	marker="$(grep '^PHOTO_COPY_PATH status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$marker" || ! "$marker" =~ $CONTRACT ]]; then
		echo "Photo copy path smoke contract mismatch: $marker" >&2
		exit 1
	fi
	printf '%s\n' "$marker" >"$log"
}

run_once "$SMOKE_DIR/first.marker" "$SMOKE_DIR/data_first"
run_once "$SMOKE_DIR/second.marker" "$SMOKE_DIR/data_second"
if ! cmp -s "$SMOKE_DIR/first.marker" "$SMOKE_DIR/second.marker"; then
	echo "Photo copy path smoke failed: markers differ between runs" >&2
	echo "  first:  $(cat "$SMOKE_DIR/first.marker")" >&2
	echo "  second: $(cat "$SMOKE_DIR/second.marker")" >&2
	exit 1
fi
LOCALE_OUTPUT="$("$ROOT/scripts/check_locale.sh" "$ROOT/godot/world_i18n.gd")"
printf '%s\n' "$LOCALE_OUTPUT"
if ! grep -Fq 'status=ok' <<<"$LOCALE_OUTPUT"; then
	echo "Photo copy path smoke failed: locale table is not green" >&2
	exit 1
fi
echo "PHOTO_COPY_PATH_SMOKE OK $(cat "$SMOKE_DIR/first.marker")"
