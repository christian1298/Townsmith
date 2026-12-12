#!/usr/bin/env bash
# Canonical list of the M0 first-settlement smokes (docs/94 §9, Q-133).
#
# `scripts/smoke_m0.sh` runs this list locally and the CI `godot-m0-smokes`
# matrix consumes it, so adding an M0 smoke is a one-file edit plus the
# `# m0-smoke` header marker in the new script.
#
# Usage:
#   ./scripts/m0_smoke_list.sh            # names, one per line (default)
#   ./scripts/m0_smoke_list.sh --names    # same
#   ./scripts/m0_smoke_list.sh --json     # JSON array for CI fromJson()
#   ./scripts/m0_smoke_list.sh --marker   # the header marker (used by the guard)
#
# Every listed script must exist, be tracked by git, and have git mode 100755.
# A violation prints the offending entry and exits non-zero. `--no-validate`
# exists only for `scripts/smoke_m0_list.sh`, which reports absent entries as
# stale instead of stopping at the first one.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
readonly M0_MARKER="# m0-smoke"

# Name order groups the player loop: menu, campaign panel, world scene, pause
# menu, controls overlay, playtest capture, autosave state, campaign feedback
# and guided actions, balancing, then the save slots and the slot picker.
readonly NAMES=(
	main_menu
	campaign_panel
	resume
	world_scene
	pause_menu
	save_as
	controls_help
	playtest_capture
	autosave_ui
	autosave_dirty
	autosave_async
	campaign_intro
	campaign_toast
	campaign_trade
	campaign_balance
	save_slots
	main_menu_slots
)

mode="names"
validate=1
for arg in "$@"; do
	case "$arg" in
		--names) mode="names" ;;
		--json) mode="json" ;;
		--marker) mode="marker" ;;
		--no-validate) validate=0 ;;
		-h|--help)
			sed -n '2,16p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
			exit 0
			;;
		*)
			echo "m0_smoke_list.sh: unknown argument: $arg" >&2
			exit 2
			;;
	esac
done

script_for() {
	printf 'scripts/smoke_%s.sh' "$1"
}

fail() {
	local name="$1"
	local script="$2"
	local reason="$3"
	echo "M0_LIST error: $name -> $script: $reason" >&2
	exit 1
}

if (( validate )); then
	declare -A seen_names=()
	declare -A seen_scripts=()
	for name in "${NAMES[@]}"; do
		script="$(script_for "$name")"
		if [[ -n "${seen_names[$name]:-}" ]]; then
			fail "$name" "$script" "duplicate name"
		fi
		if [[ -n "${seen_scripts[$script]:-}" ]]; then
			fail "$name" "$script" "duplicate script"
		fi
		seen_names["$name"]=1
		seen_scripts["$script"]=1

		[[ -f "$ROOT/$script" ]] || fail "$name" "$script" "missing from the working tree"
		mode_bits="$(git -C "$ROOT" ls-files -s -- "$script" | awk 'NR == 1 { print $1 }')"
		[[ -n "$mode_bits" ]] || fail "$name" "$script" "not tracked by git"
		[[ "$mode_bits" == "100755" ]] || fail "$name" "$script" "git mode $mode_bits is not 100755"
	done
fi

case "$mode" in
	marker)
		printf '%s\n' "$M0_MARKER"
		;;
	names)
		for name in "${NAMES[@]}"; do
			printf '%s\n' "$name"
		done
		;;
	json)
		printf '['
		first=1
		for name in "${NAMES[@]}"; do
			script="$(script_for "$name")"
			if (( first )); then
				first=0
			else
				printf ','
			fi
			printf '{"name":"%s","script":"%s"}' "$name" "$script"
		done
		printf ']\n'
		;;
esac
