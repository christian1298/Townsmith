#!/usr/bin/env bash
# Main-menu profile picker smoke (docs/86, docs/102 B-128).
#
# Runs the real main-menu scene under an isolated XDG_DATA_HOME, proves the
# picker shows/cycles/creates profiles, sanitizes and persists names, reflects
# the selected profile in Settings, keeps saves/blueprints/settings untouched,
# handles D-pad/keyboard focus and Reduced motion, and covers EN/DE/pseudo.
# A second process proves the persisted preference survives restart; two more
# prove --profile and TOWNSMITH_PROFILE override and lock the picker without
# overwriting the persisted preference.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"
MARKER='^PROFILE_PICKER status=ok checks=[0-9]+ show=1 cycle=1 create=1 sanitize=1 persist=1 override=1 isolated=1 pad=1 i18n=1$'
RESTART='^PROFILE_PICKER_RESTART status=ok active=work_2$'
OVERRIDE='^PROFILE_PICKER_OVERRIDE status=ok active=[a-z0-9_-]+ locked=1 persisted=work_2$'

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi
if [[ ! -f "$ROOT/godot/bin/libtownsmith_core.so" ]]; then
	"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
fi
# Godot 4.7 can abort the first headless import in a clean worktree. Retry once.
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

TMP_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMP_ROOT"' EXIT
DATA_HOME="$TMP_ROOT/data"
mkdir -p "$DATA_HOME"

run_phase() {
	local label="$1"
	local pattern="$2"
	local expect="$3"
	local env_profile="$4"
	local phase="$5"
	shift 5
	local output status line
	set +e
	output="$(
		TOWNSMITH_PROFILE="$env_profile" XDG_DATA_HOME="$DATA_HOME" \
			timeout 120s "$GODOT_BIN" --headless --path "$ROOT/godot" \
			-s res://profile_picker_smoke.gd -- --profile-picker-smoke \
			--phase "$phase" --expect "$expect" "$@" 2>&1
	)"
	status=$?
	set -e
	printf '%s\n' "$output" >&2
	if [[ $status -ne 0 ]]; then
		echo "Profile picker smoke failed ($label): Godot exited with status $status" >&2
		exit 1
	fi
	line="$(grep '^PROFILE_PICKER' <<<"$output" | tail -1 || true)"
	if [[ ! "$line" =~ $pattern ]]; then
		echo "Profile picker contract mismatch ($label): ${line:-no marker}" >&2
		exit 1
	fi
	printf '%s\n' "$line"
	if [[ "$phase" == "full" ]]; then
		local delete_line
		delete_line="$(grep '^PROFILE_DELETE ' <<<"$output" | tail -1 || true)"
		if [[ ! "$delete_line" =~ ^PROFILE_DELETE\ status=ok\ checks=[0-9]+\ confirm=1\ refuse=1\ remove=1\ refresh=1\ pad=1\ i18n=1$ ]]; then
			echo "Profile delete contract mismatch ($label): ${delete_line:-no marker}" >&2
			exit 1
		fi
		printf '%s\n' "$delete_line"
	fi
}

FULL_LINE="$(run_phase full "$MARKER" work_2 "" full)"
PREF_FILE="$DATA_HOME/godot/app_userdata/Townsmith Phase 0/profile.cfg"
if [[ ! -f "$PREF_FILE" ]] || ! grep -q 'active="work_2"' "$PREF_FILE"; then
	echo "Profile picker smoke failed: persisted preference missing work_2" >&2
	exit 1
fi
if [[ -d "$DATA_HOME/godot/app_userdata/Townsmith Phase 0/profiles/work_2" ]]; then
	echo "Profile picker smoke failed: creating a profile created its directory" >&2
	exit 1
fi

RESTART_LINE="$(run_phase restart "$RESTART" work_2 "" restart)"
CLI_LINE="$(run_phase override-cli "$OVERRIDE" cli_lock "" override --profile cli_lock)"
ENV_LINE="$(run_phase override-env "$OVERRIDE" env_lock env_lock override-env)"
if ! grep -q 'active="work_2"' "$PREF_FILE"; then
	echo "Profile picker smoke failed: launch overrides rewrote the preference" >&2
	exit 1
fi
if ! grep -q '^PROFILE_PICKER_OVERRIDE status=ok active=cli_lock locked=1 persisted=work_2$' <<<"$CLI_LINE"; then
	echo "Profile picker smoke failed: CLI override did not win" >&2
	exit 1
fi
if ! grep -q '^PROFILE_PICKER_OVERRIDE status=ok active=env_lock locked=1 persisted=work_2$' <<<"$ENV_LINE"; then
	echo "Profile picker smoke failed: env override did not win" >&2
	exit 1
fi

printf '%s\n' "$FULL_LINE"
echo "PROFILE_PICKER_SMOKE OK"
