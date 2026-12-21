#!/usr/bin/env bash
# Photo gallery Copy metadata / Export TSV contract (docs/102 §4).
#
# Runs `godot/photo_metadata_export_smoke.tscn` headless twice under isolated
# temp XDG_DATA_HOME dirs and requires:
#   PHOTO_METADATA_EXPORT status=ok checks=<n> copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1
#   PHOTO_METADATA_EXPORT_SMOKE OK ...
#
# Covers the focusable Copy metadata / Export TSV actions in the gallery
# action bar/ring, deterministic full fixed TSV independent of sort, selection,
# slideshow, and preview; escaped fields and `—` + localized Missing reasons;
# headless/injectable clipboard seam; closed/hidden/empty/unavailable/oversize/
# directory/IO refusals; 1,024-row / 1 MiB limits and atomic `.tmp` + rename to
# `user://exports/photo_gallery.tsv`; EN/DE parity, pseudo bounds, RTL; focus,
# pad, Ctrl+C routing; and read-only photo/cache/save/checksum behavior.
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
CONTRACT='^PHOTO_METADATA_EXPORT status=ok checks=[0-9]+ copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1$'

run_once() {
	local log="$1" data_dir="$2" output status marker
	set +e
	output="$(XDG_DATA_HOME="$data_dir" timeout 180s \
		"$GODOT_BIN" --headless --fixed-fps 60 --path "$ROOT/godot" \
		res://photo_metadata_export_smoke.tscn 2>&1)"
	status=$?
	set -e
	printf '%s\n' "$output" >&2
	if [[ $status -ne 0 ]]; then
		echo "Photo metadata export smoke failed: Godot exited with status $status" >&2
		exit 1
	fi
	if grep -Fq '!base.ui.' <<<"$output"; then
		echo "Photo metadata export smoke failed: missing translation key" >&2
		exit 1
	fi
	if ! grep -Fqx 'PHOTO_METADATA_EXPORT_SMOKE status=ok' <<<"$output"; then
		echo "Photo metadata export smoke failed: no success marker" >&2
		exit 1
	fi
	marker="$(grep '^PHOTO_METADATA_EXPORT status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$marker" || ! "$marker" =~ $CONTRACT ]]; then
		echo "Photo metadata export smoke contract mismatch: $marker" >&2
		exit 1
	fi
	printf '%s\n' "$marker" >"$log"
}

run_once "$SMOKE_DIR/first.marker" "$SMOKE_DIR/data_first"
run_once "$SMOKE_DIR/second.marker" "$SMOKE_DIR/data_second"
if ! cmp -s "$SMOKE_DIR/first.marker" "$SMOKE_DIR/second.marker"; then
	echo "Photo metadata export smoke failed: markers differ between runs" >&2
	echo "  first:  $(cat "$SMOKE_DIR/first.marker")" >&2
	echo "  second: $(cat "$SMOKE_DIR/second.marker")" >&2
	exit 1
fi
LOCALE_OUTPUT="$("$ROOT/scripts/check_locale.sh" "$ROOT/godot/world_i18n.gd")"
printf '%s\n' "$LOCALE_OUTPUT"
if ! grep -Fq 'status=ok' <<<"$LOCALE_OUTPUT"; then
	echo "Photo metadata export smoke failed: locale table is not green" >&2
	exit 1
fi
PSEUDO_OUTPUT="$("$ROOT/scripts/smoke_pseudo_guard.sh")"
printf '%s\n' "$PSEUDO_OUTPUT"
if ! grep -Fq 'PSEUDO_GUARD status=ok' <<<"$PSEUDO_OUTPUT"; then
	echo "Photo metadata export smoke failed: pseudo guard is not green" >&2
	exit 1
fi
echo "PHOTO_METADATA_EXPORT_SMOKE OK $(cat "$SMOKE_DIR/first.marker")"
