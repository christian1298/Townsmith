#!/usr/bin/env bash
# Headless world-scene live-pack smoke (D-045 / D-049, Wave 104).
#
# Writes two temporary live packs (one fully priced, one missing material 5),
# boots the real `world_placement.tscn` via the opt-in CLI args in a fresh
# XDG dir, and verifies the live pack lands in the bridge/world UI, derived
# costs and pricing_source reach the ghost/preview/placement card and treasury,
# a forged low authored cost is overridden, an unpriced material surfaces the
# bridge refusal and blocks placement, clearing/reloading reverts/returns the
# live price with no stale UI, and the marker/output is deterministic across
# two runs. Also checks fail-fast markers for bad CLI arguments.
#
# Success (also printed by the script):
#   WORLD_LIVE_PACK_SMOKE status=ok checks=<n> loaded=1 identity=1 ghost=1 ui=1 charge=1 forged=1 unpriced=1 cleared=1 revert=1 i18n=1 readonly=1 checksum=<16 hex>
#   WORLD_LIVE_PACK_SMOKE OK
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

echo "Building debug GDExtension..."
"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null

# Godot 4.7 can abort the first headless import in a clean worktree. Retry
# once; a real failure still fails.
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

SMOKE_DIR="$(mktemp -d)"
trap 'rm -rf "$SMOKE_DIR"' EXIT
MODS_DIR="$SMOKE_DIR/live-mods"
mkdir -p "$MODS_DIR/pricing-pack" "$MODS_DIR/short-pack"

write_pack() {
	local dir="$1" id="$2" short="$3"
	cat >"$dir/mod.json" <<JSON
{
  "format_version": 1,
  "id": "$id",
  "version": "0.1.0"
}
JSON
	local materials
	if [[ "$short" == "1" ]]; then
		materials=("live:a" "live:b" "live:c" "live:d")
	else
		materials=("live:a" "live:b" "live:c" "live:d" "live:e")
	fi
	{
		printf '{\n  "format_version": 1,\n  "materials": [\n'
		local count=${#materials[@]}
		local index=0
		for material in "${materials[@]}"; do
			printf '    {"id": "%s", "name_key": "content.material.live_test", "category": "metal", "density_kg_m3": 8000, "color": [0.5, 0.5, 0.5], "cost_per_litre": 1.0, "tags": ["test"]}' "$material"
			index=$((index + 1))
			if (( index < count )); then
				printf ',\n'
			else
				printf '\n'
			fi
		done
		printf '  ]\n}\n'
	} >"$dir/materials.json"
	printf '{"format_version":1,"rooms":[]}\n' >"$dir/rooms.json"
	printf '{"format_version":1,"props":[]}\n' >"$dir/props.json"
}

write_pack "$MODS_DIR/pricing-pack" "live:pricing" 0
write_pack "$MODS_DIR/short-pack" "live:short" 1

BLUEPRINT="$SMOKE_DIR/acceptance_house.tsbp"
WORLD_SAVE="$SMOKE_DIR/world.json"
CONTRACT='^WORLD_LIVE_PACK_SMOKE status=ok checks=[0-9]+ loaded=1 identity=1 ghost=1 ui=1 charge=1 forged=1 unpriced=1 cleared=1 revert=1 i18n=1 readonly=1 checksum=[0-9a-f]{16}$'
STARTUP='^WORLD_LIVE_PACK status=ok pack=live:pricing version=0\.1\.0 definitions=5 pricing_source=live$'

run_world_smoke() {
	local label="$1"
	local log="$2"
	local marker_file="$3"
	local xdg="$SMOKE_DIR/xdg-$label"
	mkdir -p "$xdg"
	local output godot_status
	set +e
	output="$(XDG_DATA_HOME="$xdg" timeout 180s \
		"$GODOT_BIN" --headless --path "$ROOT/godot" res://world_placement.tscn -- \
		--world-live-pack-smoke \
		--live-pack-dir "$MODS_DIR" --live-pack-id "live:pricing" \
		--blueprint "$BLUEPRINT" --world-save "$WORLD_SAVE" 2>&1)"
	godot_status=$?
	set -e
	printf '%s\n' "$output" >&2

	if [[ $godot_status -ne 0 ]]; then
		echo "World live-pack smoke failed: Godot exited with status $godot_status" >&2
		exit 1
	fi
	if grep -Eq 'SCRIPT ERROR|Parse Error|Failed to load script' <<<"$output"; then
		echo "World live-pack smoke failed: Godot reported a script error" >&2
		exit 1
	fi
	if grep -qF '!base.ui.' <<<"$output"; then
		echo "World live-pack smoke failed: missing translation key" >&2
		exit 1
	fi

	local startup marker
	startup="$(grep '^WORLD_LIVE_PACK status=ok ' <<<"$output" | tail -1 || true)"
	if [[ ! "$startup" =~ $STARTUP ]]; then
		echo "World live-pack smoke startup contract mismatch: ${startup:-no marker}" >&2
		exit 1
	fi
	marker="$(grep '^WORLD_LIVE_PACK_SMOKE status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$marker" ]]; then
		echo "World live-pack smoke failed: no WORLD_LIVE_PACK_SMOKE status marker" >&2
		exit 1
	fi
	if [[ ! "$marker" =~ $CONTRACT ]]; then
		echo "World live-pack smoke contract mismatch: $marker" >&2
		exit 1
	fi
	grep '^WORLD_LIVE_PACK' <<<"$output" >"$log" || true
	printf '%s\n' "$marker" >"$marker_file"
}

run_world_smoke first "$SMOKE_DIR/first.log" "$SMOKE_DIR/first.marker"
run_world_smoke second "$SMOKE_DIR/second.log" "$SMOKE_DIR/second.marker"

FIRST_MARKER="$(cat "$SMOKE_DIR/first.marker")"
SECOND_MARKER="$(cat "$SMOKE_DIR/second.marker")"
if [[ "$FIRST_MARKER" != "$SECOND_MARKER" ]]; then
	echo "World live-pack smoke failed: markers differ between runs" >&2
	echo "  first:  $FIRST_MARKER" >&2
	echo "  second: $SECOND_MARKER" >&2
	exit 1
fi
if ! diff -u "$SMOKE_DIR/first.log" "$SMOKE_DIR/second.log"; then
	echo "World live-pack smoke failed: live-pack output differs between runs" >&2
	exit 1
fi

expect_cli_error() {
	local label="$1" expected_code="$2"
	shift 2
	local xdg="$SMOKE_DIR/xdg-cli-$label"
	mkdir -p "$xdg"
	local output godot_status
	set +e
	output="$(XDG_DATA_HOME="$xdg" timeout 60s \
		"$GODOT_BIN" --headless --path "$ROOT/godot" res://world_placement.tscn -- "$@" 2>&1)"
	godot_status=$?
	set -e
	printf '%s\n' "$output" >&2
	if [[ $godot_status -eq 0 ]]; then
		echo "World live-pack CLI failure '$label' unexpectedly exited 0" >&2
		exit 1
	fi
	local marker
	marker="$(grep '^WORLD_LIVE_PACK status=error ' <<<"$output" | tail -1 || true)"
	if [[ ! "$marker" =~ ^WORLD_LIVE_PACK\ status=error\ code=${expected_code//./\\.}\ reason=[a-z_]+$ ]]; then
		echo "World live-pack CLI failure '$label' marker mismatch: ${marker:-no marker}" >&2
		exit 1
	fi
}

# Missing companion arg, bad path, and unknown pack all fail fast before world/UI setup.
expect_cli_error missing_id "invalid_live_pack_args" --live-pack-dir "$MODS_DIR"
expect_cli_error bad_path "content.directory_missing" \
	--live-pack-dir "$SMOKE_DIR/no-such-dir" --live-pack-id "live:pricing"
expect_cli_error unknown_pack "content.live_pack_missing" \
	--live-pack-dir "$MODS_DIR" --live-pack-id "live:absent"

echo "$SECOND_MARKER"
echo "WORLD_LIVE_PACK_SMOKE OK"
