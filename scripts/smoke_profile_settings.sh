#!/usr/bin/env bash
# Per-profile settings storage smoke (docs/102).
#
# Runs the headless contract once per resolver scenario and twice for a real
# restart round-trip:
#   1. no argument          -> default / legacy paths
#   2. --profile Work_1     -> work_1 / profiles/work_1 paths
#   3. --profile ../evil    -> default
#   4. TOWNSMITH_PROFILE    -> env_2
#   5. --phase save         -> writes profiles/restart_1 only
#   6. --phase load         -> the saved values survive the restart
#
# Every contract run must print exactly:
#   PROFILE_SETTINGS status=ok checks=<n> default=1 legacy=1 isolate=1 sanitize=1 persist=1
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"
EXPECTED='^PROFILE_SETTINGS status=ok checks=[0-9]+ default=1 legacy=1 isolate=1 sanitize=1 persist=1$'
SAVE_EXPECTED='^PROFILE_SETTINGS_SAVE status=ok checks=[0-9]+ profile=restart_1$'

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi
if [[ ! -f "$ROOT/godot/bin/libtownsmith_core.so" ]]; then
	"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
fi
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

# Keep the resolver runs away from a developer's persisted menu preference
# (`user://profile.cfg`) and real profile files.
TMP_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMP_ROOT"' EXIT
export XDG_DATA_HOME="$TMP_ROOT"

run_contract() {
	local label="$1"
	local pattern="$2"
	shift 2
	local output status line
	set +e
	output="$(timeout 60s env "$@" "$GODOT_BIN" --headless --path "$ROOT/godot" \
		--script res://profile_settings_smoke.gd -- "${EXTRA_ARGS[@]}" 2>&1)"
	status=$?
	set -e
	printf '%s\n' "$output" >&2
	if [[ $status -ne 0 ]]; then
		echo "Profile settings smoke failed ($label): Godot exited with status $status" >&2
		exit 1
	fi
	line="$(grep '^PROFILE_SETTINGS' <<<"$output" | tail -1 || true)"
	if [[ ! "$line" =~ $pattern ]]; then
		echo "Profile settings contract mismatch ($label): ${line:-no marker}" >&2
		exit 1
	fi
	printf '%s\n' "$line"
}

# 1. No argument: default profile and the legacy paths.
EXTRA_ARGS=(--expect default)
run_contract "no argument" "$EXPECTED" TOWNSMITH_PROFILE=

# 2. Mixed-case named profile sanitizes to work_1.
EXTRA_ARGS=(--profile Work_1 --expect work_1)
run_contract "--profile Work_1" "$EXPECTED" TOWNSMITH_PROFILE=

# 3. A traversal id falls back to default, not into a parent directory.
EXTRA_ARGS=(--profile ../evil --expect default)
run_contract "--profile ../evil" "$EXPECTED" TOWNSMITH_PROFILE=

# 4. The environment variable is the fallback when the flag is absent.
EXTRA_ARGS=(--expect env_2)
run_contract "TOWNSMITH_PROFILE" "$EXPECTED" TOWNSMITH_PROFILE=Env_2

# 5/6. A real restart: the save process writes only the named profile, and a
# fresh load process reads the values back.
EXTRA_ARGS=(--profile Restart_1 --phase save --expect restart_1)
run_contract "restart save" "$SAVE_EXPECTED" TOWNSMITH_PROFILE=

EXTRA_ARGS=(--profile Restart_1 --phase load --expect restart_1)
run_contract "restart load" "$EXPECTED" TOWNSMITH_PROFILE=

echo "PROFILE_SETTINGS_SMOKE status=ok runs=6"
