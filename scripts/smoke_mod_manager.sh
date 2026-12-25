#!/usr/bin/env bash
# Headless smoke for the read-only mod/pack manager panel.
#
# Bridge-fed runs (twice) call `TownsmithCore.content_packs_json` on the real
# `content/mods` tree. Fixture runs (twice) use `godot/tests/mod_manager/packs.json`.
# The error and empty fixtures cover `status:error` and the empty-payload
# contract.
#
# Every run must print exactly one `MOD_MANAGER_SOURCE` marker naming the
# source it actually used. A bridge run that silently fell back to the fixture
# fails here. Each pair of runs is diffed line-for-line, proving the load order,
# error count, source marker, focus model, and accessibility contract are
# deterministic. No display or human input is required.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

# The scene is standalone but the project loads the GDExtension. Build it only
# when missing so a clean worktree can run the smoke. The bridge-fed run needs
# the library; without it the panel would report `source=fixture` and fail the
# source marker assertion below.
if [[ ! -f "$ROOT/godot/bin/libtownsmith_core.so" ]]; then
	echo "GDExtension library missing; building debug..."
	"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
fi

# Godot 4.7 can abort the first headless import while creating the project
# cache in a clean worktree. Retry once; a real failure still fails.
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

SMOKE_DIR="$(mktemp -d)"
trap 'rm -rf "$SMOKE_DIR"' EXIT

PACKS_JSON="$ROOT/godot/tests/mod_manager/packs.json"
EMPTY_JSON="$ROOT/godot/tests/mod_manager/empty.json"
ERRORS_JSON="$ROOT/godot/tests/mod_manager/errors.json"
MODS_DIR="$ROOT/content/mods"

BRIDGE_SOURCE='^MOD_MANAGER_SOURCE source=bridge packs=2$'
FIXTURE_SOURCE='^MOD_MANAGER_SOURCE source=fixture packs=2$'
ERROR_SOURCE='^MOD_MANAGER_SOURCE source=fixture packs=1$'
EMPTY_SOURCE='^MOD_MANAGER_SOURCE source=fixture packs=0$'
MAIN_CONTRACT='^MOD_MANAGER status=ok packs=2 order=copper:age,example:copper_age errors=0$'
ERROR_CONTRACT='^MOD_MANAGER status=ok packs=1 order=example:copper_age errors=1$'
EMPTY_CONTRACT='^MOD_MANAGER_EMPTY status=ok$'
A11Y_CONTRACT='^MOD_MANAGER_A11Y status=ok checks=34$'
GAMEPAD_CONTRACT='^MOD_MANAGER_GAMEPAD status=ok checks=10$'

run_manager() {
	local label="$1"
	local log="$2"
	shift 2
	local output
	local godot_status
	set +e
	output="$(
		timeout 120s "$GODOT_BIN" --headless --path "$ROOT/godot" \
			res://mod_manager.tscn -- --smoke "$@" \
				--live-pack-cfg "$SMOKE_DIR/live_pack.cfg" 2>&1
	)"
	godot_status=$?
	set -e
	printf '%s\n' "$output" >&2

	if [[ $godot_status -ne 0 ]]; then
		echo "Mod manager smoke failed ($label): Godot exited with status $godot_status" >&2
		exit 1
	fi
	if grep -Eq 'SCRIPT ERROR|Parse Error|Failed to load script' <<<"$output"; then
		echo "Mod manager smoke failed ($label): Godot reported a script error" >&2
		exit 1
	fi
	printf '%s\n' "$output" >"$log"
}

require_exactly_once() {
	local log="$1"
	local regex="$2"
	local label="$3"
	local count
	count="$(grep -c -E "$regex" "$log" || true)"
	if [[ -z "$count" || "$count" -ne 1 ]]; then
		echo "Mod manager smoke failed: expected exactly one $label marker, found ${count:-0}" >&2
		grep -E '^MOD_MANAGER' "$log" >&2 || true
		exit 1
	fi
}

require_deterministic() {
	local first="$1"
	local second="$2"
	local label="$3"
	grep '^MOD_MANAGER' "$first" >"$first.markers" || true
	grep '^MOD_MANAGER' "$second" >"$second.markers" || true
	if ! diff -u "$first.markers" "$second.markers"; then
		echo "Mod manager smoke failed: deterministic $label marker lines differ" >&2
		exit 1
	fi
}

# The single source marker must come before the populated status line.
require_source_before_status() {
	local log="$1"
	local label="$2"
	local source_line status_line
	source_line="$(grep -n -E '^MOD_MANAGER_SOURCE ' "$log" | head -1 | cut -d: -f1)"
	status_line="$(grep -n -E '^MOD_MANAGER status=' "$log" | head -1 | cut -d: -f1)"
	if [[ -z "$source_line" || -z "$status_line" || "$source_line" -ge "$status_line" ]]; then
		echo "Mod manager smoke failed ($label): source marker is not before MOD_MANAGER status" >&2
		grep -E '^MOD_MANAGER' "$log" >&2 || true
		exit 1
	fi
}

# Bridge-fed runs against the real content/mods tree, twice. `--mods-json` is
# absent so the panel must call `TownsmithCore.content_packs_json`. Each run
# gets an isolated, absent `mods.cfg`, so a developer's real selection can never
# change the marker.
run_manager "bridge-1" "$SMOKE_DIR/bridge-1.log" --mods-dir "$MODS_DIR" --mods-cfg "$SMOKE_DIR/mods.cfg"
run_manager "bridge-2" "$SMOKE_DIR/bridge-2.log" --mods-dir "$MODS_DIR" --mods-cfg "$SMOKE_DIR/mods.cfg"

for log in "$SMOKE_DIR/bridge-1.log" "$SMOKE_DIR/bridge-2.log"; do
	require_exactly_once "$log" "$BRIDGE_SOURCE" "MOD_MANAGER_SOURCE bridge"
	require_exactly_once "$log" "$MAIN_CONTRACT" "MOD_MANAGER"
	require_exactly_once "$log" "$A11Y_CONTRACT" "MOD_MANAGER_A11Y"
	require_exactly_once "$log" "$GAMEPAD_CONTRACT" "MOD_MANAGER_GAMEPAD"
	require_source_before_status "$log" "bridge"
done
require_deterministic "$SMOKE_DIR/bridge-1.log" "$SMOKE_DIR/bridge-2.log" "bridge"

# Fixture runs, twice. `--mods-json` outranks the bridge and the source marker
# must say so.
run_manager "fixture-1" "$SMOKE_DIR/fixture-1.log" --mods-json "$PACKS_JSON" --mods-cfg "$SMOKE_DIR/mods.cfg"
run_manager "fixture-2" "$SMOKE_DIR/fixture-2.log" --mods-json "$PACKS_JSON" --mods-cfg "$SMOKE_DIR/mods.cfg"

for log in "$SMOKE_DIR/fixture-1.log" "$SMOKE_DIR/fixture-2.log"; do
	require_exactly_once "$log" "$FIXTURE_SOURCE" "MOD_MANAGER_SOURCE fixture"
	require_exactly_once "$log" "$MAIN_CONTRACT" "MOD_MANAGER"
	require_exactly_once "$log" "$A11Y_CONTRACT" "MOD_MANAGER_A11Y"
	require_exactly_once "$log" "$GAMEPAD_CONTRACT" "MOD_MANAGER_GAMEPAD"
	require_source_before_status "$log" "fixture"
done
require_deterministic "$SMOKE_DIR/fixture-1.log" "$SMOKE_DIR/fixture-2.log" "fixture"

# Error fixture: the panel renders the pack and reports exactly one error.
run_manager "errors" "$SMOKE_DIR/errors.log" --mods-json "$ERRORS_JSON" --mods-cfg "$SMOKE_DIR/mods.cfg"
require_exactly_once "$SMOKE_DIR/errors.log" "$ERROR_SOURCE" "MOD_MANAGER_SOURCE error fixture"
require_exactly_once "$SMOKE_DIR/errors.log" "$ERROR_CONTRACT" "MOD_MANAGER error fixture"
require_exactly_once "$SMOKE_DIR/errors.log" "$A11Y_CONTRACT" "MOD_MANAGER_A11Y error fixture"

# Empty fixture: exactly the empty marker, never a populated marker.
run_manager "empty" "$SMOKE_DIR/empty.log" --mods-json "$EMPTY_JSON" --mods-cfg "$SMOKE_DIR/mods.cfg"
require_exactly_once "$SMOKE_DIR/empty.log" "$EMPTY_SOURCE" "MOD_MANAGER_SOURCE empty fixture"
require_exactly_once "$SMOKE_DIR/empty.log" "$EMPTY_CONTRACT" "MOD_MANAGER_EMPTY"
if grep -Eq '^MOD_MANAGER status=' "$SMOKE_DIR/empty.log"; then
	echo "Mod manager smoke failed: empty fixture printed a populated MOD_MANAGER marker" >&2
	exit 1
fi
if grep -Eq '^MOD_MANAGER_A11Y status=' "$SMOKE_DIR/empty.log"; then
	echo "Mod manager smoke failed: empty fixture printed an accessibility marker" >&2
	exit 1
fi

echo "MOD_MANAGER_SMOKE status=ok runs=2"
