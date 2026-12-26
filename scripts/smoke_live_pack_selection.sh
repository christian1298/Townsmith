#!/usr/bin/env bash
# Headless contract for the mod-manager live-pack single selection, profile
# persistence, and world-scene activation (Wave 105, docs/91 §10).
#
# Builds temporary valid/invalid live-pack fixtures from the committed packs,
# runs the real mod manager twice under isolated XDG/profile directories with a
# default-profile settings sentinel, then runs the real world scene for the
# persisted selection, CLI override precedence, base mode, and a clearly
# refused missing persisted pack. Checks strict fail-closed save handling and
# requires identical deterministic markers on both runs.
#
# Success:
#   LIVE_PACK_SELECTION status=ok checks=<n> catalog=1 invalid=1 persist=1 cancel=1 clear=1 reload=1 refuse=1 profile=1 theme=1 rtl=1 focus=1 i18n=1 browser=1 readonly=1
#   WORLD_LIVE_PACK_SELECTION_SMOKE status=ok checks=<n> mode=persisted pack=copper:age live=1 cli=0 identity=1 persisted=copper:age strict=1 checksum=<16 hex>
#   WORLD_LIVE_PACK_SELECTION_SMOKE status=ok checks=<n> mode=cli pack=example:copper_age live=1 cli=1 identity=1 persisted=copper:age strict=1 checksum=<16 hex>
#   WORLD_LIVE_PACK_SELECTION_SMOKE status=ok checks=<n> mode=base pack=none live=0 cli=0 identity=1 persisted=none strict=1 checksum=0000000000000000
#   LIVE_PACK_SELECTION_SMOKE OK
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	echo "LIVE_PACK_SELECTION_SMOKE status=error step=godot"
	exit 2
fi

if [[ ! -f "$ROOT/godot/bin/libtownsmith_core.so" ]]; then
	echo "GDExtension library missing; building debug..."
	"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
fi

if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

SMOKE_DIR="$(mktemp -d "${TMPDIR:-/tmp/opencode}/townsmith-live-pack-selection.XXXXXX")"
trap 'rm -rf "$SMOKE_DIR"' EXIT

MODS_DIR="$SMOKE_DIR/mods"
mkdir -p "$MODS_DIR"
cp -R "$ROOT/content/mods/copper-age" "$MODS_DIR/copper-age"
cp -R "$ROOT/content/mods/example" "$MODS_DIR/example"
mkdir -p "$MODS_DIR/bad-pack"
printf '{"format_version":1,"id":"bad:pack","version":"0.1.0"}\n' >"$MODS_DIR/bad-pack/mod.json"
printf '{not json\n' >"$MODS_DIR/bad-pack/materials.json"
PACKS_JSON="$ROOT/godot/tests/mod_manager/packs.json"

UI_CONTRACT='^LIVE_PACK_SELECTION status=ok checks=[0-9]+ catalog=1 invalid=1 persist=1 cancel=1 clear=1 reload=1 refuse=1 profile=1 theme=1 rtl=1 focus=1 i18n=1 browser=1 readonly=1$'
PERSISTED_CONTRACT='^WORLD_LIVE_PACK_SELECTION_SMOKE status=ok checks=[0-9]+ mode=persisted pack=copper:age live=1 cli=0 identity=1 persisted=copper:age strict=1 checksum=[0-9a-f]{16}$'
CLI_CONTRACT='^WORLD_LIVE_PACK_SELECTION_SMOKE status=ok checks=[0-9]+ mode=cli pack=example:copper_age live=1 cli=1 identity=1 persisted=copper:age strict=1 checksum=[0-9a-f]{16}$'
BASE_CONTRACT='^WORLD_LIVE_PACK_SELECTION_SMOKE status=ok checks=[0-9]+ mode=base pack=none live=0 cli=0 identity=1 persisted=none strict=1 checksum=0000000000000000$'
INVALID_MARKER='^WORLD_LIVE_PACK_SELECTION status=error code=content\.live_pack_missing reason=selection_load_failed$'

require_one() {
	local file="$1" regex="$2" label="$3"
	local count
	count="$(grep -c -E "$regex" "$file" || true)"
	if [[ "$count" != "1" ]]; then
		echo "Live pack selection smoke failed: expected exactly one $label marker, got $count" >&2
		grep -E 'LIVE_PACK|WORLD_LIVE' "$file" >&2 || true
		exit 1
	fi
}

require_clean_output() {
	local file="$1" label="$2"
	if grep -Eq 'SCRIPT ERROR|Parse Error|Failed to load script' "$file"; then
		echo "Live pack selection smoke failed ($label): Godot reported a script error" >&2
		cat "$file" >&2
		exit 1
	fi
	if grep -Fq '!base.ui.' "$file"; then
		echo "Live pack selection smoke failed ($label): missing translation key" >&2
		cat "$file" >&2
		exit 1
	fi
}

run_once() {
	local label="$1"
	local run_dir="$SMOKE_DIR/$label"
	local xdg="$run_dir/xdg"
	local data_root="$xdg/godot/app_userdata/Townsmith Phase 0"
	local profile_dir="$data_root/profiles/live_pack_selection_smoke"
	mkdir -p "$profile_dir"
	local sentinel="$data_root/settings.cfg"
	printf '[settings]\nversion=1\n' >"$sentinel"
	local sentinel_before
	sentinel_before="$(sha256sum "$sentinel" | cut -d' ' -f1)"
	local out ui_out world_out cli_out base_out invalid_out
	local status marker

	# --- mod-manager UI / catalog / persistence / theme / RTL / a11y ---------
	out="$run_dir/ui.log"
	set +e
	XDG_DATA_HOME="$xdg" timeout 180s "$GODOT_BIN" --headless --path "$ROOT/godot" \
		res://live_pack_selection_smoke.tscn -- \
		--mods-json "$PACKS_JSON" --mods-cfg "$run_dir/mods.cfg" \
		--mods-dir "$MODS_DIR" --profile live_pack_selection_smoke \
		>"$out" 2>&1
	status=$?
	set -e
	require_clean_output "$out" "$label ui"
	if [[ $status -ne 0 ]]; then
		echo "Live pack selection smoke failed ($label): UI exited $status" >&2
		cat "$out" >&2
		exit 1
	fi
	require_one "$out" "$UI_CONTRACT" "LIVE_PACK_SELECTION"
	ui_out="$(grep -E '^LIVE_PACK_SELECTION status=' "$out" | tail -1)"
	if [[ -e "$run_dir/mods.cfg" ]]; then
		echo "Live pack selection smoke failed ($label): mods.cfg was written" >&2
		exit 1
	fi
	local sentinel_after
	sentinel_after="$(sha256sum "$sentinel" | cut -d' ' -f1)"
	if [[ "$sentinel_before" != "$sentinel_after" ]]; then
		echo "Live pack selection smoke failed ($label): default profile settings changed" >&2
		exit 1
	fi
	if [[ ! -f "$profile_dir/settings.cfg" ]]; then
		echo "Live pack selection smoke failed ($label): profile settings missing" >&2
		exit 1
	fi
	if ! grep -q '^pack_id="copper:age"$' "$profile_dir/settings.cfg"; then
		echo "Live pack selection smoke failed ($label): persisted pack_id missing" >&2
		exit 1
	fi
	local profile_hash
	profile_hash="$(sha256sum "$profile_dir/settings.cfg" | cut -d' ' -f1)"

	# --- world scene applies the persisted profile selection -----------------
	out="$run_dir/world-persisted.log"
	set +e
	XDG_DATA_HOME="$xdg" timeout 120s "$GODOT_BIN" --headless --path "$ROOT/godot" \
		res://world_placement.tscn -- \
		--world-live-pack-selection-smoke --live-pack-selection-mode persisted \
		--live-pack-selection-expect copper:age \
		--live-pack-selection-persisted copper:age \
		--profile live_pack_selection_smoke \
		>"$out" 2>&1
	status=$?
	set -e
	require_clean_output "$out" "$label world-persisted"
	if [[ $status -ne 0 ]]; then
		echo "Live pack selection smoke failed ($label): persisted world exited $status" >&2
		cat "$out" >&2
		exit 1
	fi
	require_one "$out" "$PERSISTED_CONTRACT" "WORLD_LIVE_PACK_SELECTION_SMOKE persisted"
	require_one "$out" '^WORLD_LIVE_PACK_SELECTION status=ok pack=copper:age version=0\.1\.0 definitions=11$' "WORLD_LIVE_PACK_SELECTION ok"
	world_out="$(grep -E '^WORLD_LIVE_PACK_SELECTION_SMOKE status=' "$out" | tail -1)"
	if [[ "$(sha256sum "$profile_dir/settings.cfg" | cut -d' ' -f1)" != "$profile_hash" ]]; then
		echo "Live pack selection smoke failed ($label): world startup rewrote profile" >&2
		exit 1
	fi

	# --- CLI override wins over the persisted profile selection -------------
	out="$run_dir/world-cli.log"
	set +e
	XDG_DATA_HOME="$xdg" timeout 120s "$GODOT_BIN" --headless --path "$ROOT/godot" \
		res://world_placement.tscn -- \
		--world-live-pack-selection-smoke --live-pack-selection-mode cli \
		--live-pack-selection-expect example:copper_age \
		--live-pack-selection-persisted copper:age \
		--live-pack-dir "$MODS_DIR" --live-pack-id example:copper_age \
		--profile live_pack_selection_smoke \
		>"$out" 2>&1
	status=$?
	set -e
	require_clean_output "$out" "$label world-cli"
	if [[ $status -ne 0 ]]; then
		echo "Live pack selection smoke failed ($label): CLI world exited $status" >&2
		cat "$out" >&2
		exit 1
	fi
	require_one "$out" "$CLI_CONTRACT" "WORLD_LIVE_PACK_SELECTION_SMOKE cli"
	require_one "$out" '^WORLD_LIVE_PACK status=ok pack=example:copper_age version=0\.1\.0 definitions=8 pricing_source=live$' "WORLD_LIVE_PACK cli"
	cli_out="$(grep -E '^WORLD_LIVE_PACK_SELECTION_SMOKE status=' "$out" | tail -1)"
	if [[ "$(sha256sum "$profile_dir/settings.cfg" | cut -d' ' -f1)" != "$profile_hash" ]]; then
		echo "Live pack selection smoke failed ($label): CLI override rewrote profile" >&2
		exit 1
	fi

	# --- base mode with no persisted selection ------------------------------
	local base_xdg="$run_dir/xdg-base"
	mkdir -p "$base_xdg"
	out="$run_dir/world-base.log"
	set +e
	XDG_DATA_HOME="$base_xdg" timeout 120s "$GODOT_BIN" --headless --path "$ROOT/godot" \
		res://world_placement.tscn -- \
		--world-live-pack-selection-smoke --live-pack-selection-mode base \
		--live-pack-selection-expect none --live-pack-selection-persisted none \
		--profile live_pack_selection_smoke \
		>"$out" 2>&1
	status=$?
	set -e
	require_clean_output "$out" "$label world-base"
	if [[ $status -ne 0 ]]; then
		echo "Live pack selection smoke failed ($label): base world exited $status" >&2
		cat "$out" >&2
		exit 1
	fi
	require_one "$out" "$BASE_CONTRACT" "WORLD_LIVE_PACK_SELECTION_SMOKE base"
	base_out="$(grep -E '^WORLD_LIVE_PACK_SELECTION_SMOKE status=' "$out" | tail -1)"

	# --- missing persisted pack fails clearly and touches nothing -----------
	local bad_xdg="$run_dir/xdg-invalid"
	mkdir -p "$bad_xdg/godot/app_userdata/Townsmith Phase 0/profiles/live_pack_selection_smoke"
	local bad_settings="$bad_xdg/godot/app_userdata/Townsmith Phase 0/profiles/live_pack_selection_smoke/settings.cfg"
	printf '[live_pack]\nversion=1\npack_id="ghost:pack"\npack_dir="%s"\n' "$MODS_DIR" >"$bad_settings"
	local bad_before
	bad_before="$(sha256sum "$bad_settings" | cut -d' ' -f1)"
	out="$run_dir/world-invalid.log"
	set +e
	XDG_DATA_HOME="$bad_xdg" timeout 120s "$GODOT_BIN" --headless --path "$ROOT/godot" \
		res://world_placement.tscn -- \
		--world-live-pack-selection-smoke --live-pack-selection-mode persisted \
		--live-pack-selection-expect none --live-pack-selection-persisted ghost:pack \
		--profile live_pack_selection_smoke \
		>"$out" 2>&1
	status=$?
	set -e
	require_clean_output "$out" "$label world-invalid"
	if [[ $status -eq 0 ]]; then
		echo "Live pack selection smoke failed ($label): missing persisted pack exited 0" >&2
		cat "$out" >&2
		exit 1
	fi
	require_one "$out" "$INVALID_MARKER" "WORLD_LIVE_PACK_SELECTION error"
	if [[ "$(sha256sum "$bad_settings" | cut -d' ' -f1)" != "$bad_before" ]]; then
		echo "Live pack selection smoke failed ($label): missing-pack startup rewrote profile" >&2
		exit 1
	fi
	if [[ -f "$run_dir/profile.cfg" ]]; then
		echo "Live pack selection smoke failed ($label): unexpected profile preference write" >&2
		exit 1
	fi

	printf '%s\n%s\n%s\n%s\n' "$ui_out" "$world_out" "$cli_out" "$base_out" >"$run_dir/markers"
}

run_once first
run_once second

if ! diff -u "$SMOKE_DIR/first/markers" "$SMOKE_DIR/second/markers"; then
	echo "Live pack selection smoke failed: deterministic markers differ between runs" >&2
	exit 1
fi

UI_MARKER="$(sed -n '1p' "$SMOKE_DIR/second/markers")"
echo "$UI_MARKER"
echo "LIVE_PACK_SELECTION_SMOKE OK"
