#!/usr/bin/env bash
# Headless contract for the read-only pack-selection Copy / Export TSV actions
# in the mod manager (docs/91 §8).
#
# Drives the real mod-manager panel twice with the three-pack detail fixture,
# an isolated XDG_DATA_HOME, and an isolated mods.cfg under a temp directory.
# Copy records the exact deterministic selection TSV in headless mode; Export
# writes it atomically to user://exports/mod_selection.tsv. Both runs must
# print exactly one identical marker:
#   MOD_SELECTION_EXPORT status=ok checks=<n> copy=1 export=1 full=1 escape=1 \
#     missing=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1
# and the script prints MOD_SELECTION_EXPORT_SMOKE OK runs=2.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	echo "MOD_SELECTION_EXPORT_SMOKE status=error step=godot"
	exit 2
fi

if [[ ! -f "$ROOT/godot/bin/libtownsmith_core.so" ]]; then
	echo "GDExtension library missing; building debug..."
	"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
fi

if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

TMP_ROOT="${TMPDIR:-/tmp/opencode}"
mkdir -p "$TMP_ROOT"
SMOKE_DIR="$(mktemp -d "$TMP_ROOT/townsmith-mod-selection-export.XXXXXX")"
trap 'rm -rf "$SMOKE_DIR"' EXIT

PACKS_JSON="$ROOT/godot/tests/mod_manager/packs_detail.json"

run_once() {
	local label="$1"
	local run_dir="$SMOKE_DIR/$label"
	mkdir -p "$run_dir/xdg"
	local cfg="$run_dir/mods.cfg"
	local output
	local godot_status
	set +e
	output="$(LC_ALL=C LANG=C XDG_DATA_HOME="$run_dir/xdg" timeout 180s \
		"$GODOT_BIN" --headless --path "$ROOT/godot" \
		res://mod_selection_export_smoke.tscn -- \
		--mods-json "$PACKS_JSON" --mods-cfg "$cfg" 2>&1)"
	godot_status=$?
	set -e
	printf '%s\n' "$output" >&2
	if [[ $godot_status -ne 0 ]]; then
		echo "Mod selection export smoke failed ($label): Godot exited with $godot_status" >&2
		exit 1
	fi
	if grep -Eq 'SCRIPT ERROR|Parse Error|Failed to load script' <<<"$output"; then
		echo "Mod selection export smoke failed ($label): Godot reported a script error" >&2
		exit 1
	fi
	if ! grep -Fqx 'MOD_SELECTION_EXPORT_SMOKE status=ok' <<<"$output"; then
		echo "Mod selection export smoke failed ($label): no success marker" >&2
		exit 1
	fi
	printf '%s\n' "$output" >"$run_dir/out.log"
}

run_once run1
run_once run2

CONTRACT='^MOD_SELECTION_EXPORT status=ok checks=[0-9]+ copy=1 export=1 full=1 escape=1 missing=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1$'
for label in run1 run2; do
	log="$SMOKE_DIR/$label/out.log"
	count="$(grep -c -E "$CONTRACT" "$log" || true)"
	if [[ "$count" != "1" ]]; then
		echo "Mod selection export smoke failed ($label): expected exactly one marker, got $count" >&2
		grep -E '^MOD_SELECTION_EXPORT' "$log" >&2 || true
		exit 1
	fi
done

grep '^MOD_SELECTION_EXPORT' "$SMOKE_DIR/run1/out.log" >"$SMOKE_DIR/run1.markers" || true
grep '^MOD_SELECTION_EXPORT' "$SMOKE_DIR/run2/out.log" >"$SMOKE_DIR/run2.markers" || true
if ! diff -u "$SMOKE_DIR/run1.markers" "$SMOKE_DIR/run2.markers"; then
	echo "Mod selection export smoke failed: deterministic marker lines differ" >&2
	exit 1
fi

echo "MOD_SELECTION_EXPORT_SMOKE OK runs=2"
