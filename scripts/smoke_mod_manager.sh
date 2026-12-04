#!/usr/bin/env bash
# Headless smoke for the read-only mod/pack manager panel.
#
# Runs `godot/mod_manager.tscn --smoke --mods-json <fixture>` against three
# fixtures:
#   * packs.json  — two packs in resolved load order
#   * empty.json  — the empty-payload contract
#   * errors.json — one pack with `status:error`
#
# Each marker must appear exactly once per run. The two-pack fixture is run
# twice and every `MOD_MANAGER*` line is diffed, proving the load order, error
# count, focus model, and accessibility contract are deterministic. No display
# or human input is required.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

# The scene is standalone but the project loads the GDExtension. Build it only
# when missing so a clean worktree can run the smoke.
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

MAIN_CONTRACT='^MOD_MANAGER status=ok packs=2 order=copper:age,example:copper_age errors=0$'
ERROR_CONTRACT='^MOD_MANAGER status=ok packs=1 order=example:copper_age errors=1$'
EMPTY_CONTRACT='^MOD_MANAGER_EMPTY status=ok$'
A11Y_CONTRACT='^MOD_MANAGER_A11Y status=ok checks=[0-9]+$'

run_manager() {
	local fixture="$1"
	local label="$2"
	local log="$3"
	local output
	local godot_status
	set +e
	output="$(
		timeout 120s "$GODOT_BIN" --headless --path "$ROOT/godot" \
			res://mod_manager.tscn -- --smoke --mods-json "$fixture" 2>&1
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

# Two-pack fixture, twice. The two runs must agree on every marker line.
run_manager "$PACKS_JSON" "packs-1" "$SMOKE_DIR/packs-1.log"
run_manager "$PACKS_JSON" "packs-2" "$SMOKE_DIR/packs-2.log"

require_exactly_once "$SMOKE_DIR/packs-1.log" "$MAIN_CONTRACT" "MOD_MANAGER"
require_exactly_once "$SMOKE_DIR/packs-1.log" "$A11Y_CONTRACT" "MOD_MANAGER_A11Y"
require_exactly_once "$SMOKE_DIR/packs-2.log" "$MAIN_CONTRACT" "MOD_MANAGER"
require_exactly_once "$SMOKE_DIR/packs-2.log" "$A11Y_CONTRACT" "MOD_MANAGER_A11Y"

grep '^MOD_MANAGER' "$SMOKE_DIR/packs-1.log" >"$SMOKE_DIR/packs-1.markers" || true
grep '^MOD_MANAGER' "$SMOKE_DIR/packs-2.log" >"$SMOKE_DIR/packs-2.markers" || true
if ! diff -u "$SMOKE_DIR/packs-1.markers" "$SMOKE_DIR/packs-2.markers"; then
	echo "Mod manager smoke failed: deterministic marker lines differ" >&2
	exit 1
fi

# Error fixture: the panel renders the pack and reports exactly one error.
run_manager "$ERRORS_JSON" "errors" "$SMOKE_DIR/errors.log"
require_exactly_once "$SMOKE_DIR/errors.log" "$ERROR_CONTRACT" "MOD_MANAGER error fixture"
require_exactly_once "$SMOKE_DIR/errors.log" "$A11Y_CONTRACT" "MOD_MANAGER_A11Y error fixture"

# Empty fixture: exactly the empty marker, never a populated marker.
run_manager "$EMPTY_JSON" "empty" "$SMOKE_DIR/empty.log"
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
