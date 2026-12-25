#!/usr/bin/env bash
# Full local gate: locale/content schema, guarded self-tests, fmt, clippy, tests.
#
# Usage:
#   scripts/check.sh                      # text mode: each step's own output, fail fast
#   scripts/check.sh --json               # one compact JSON summary on stdout at the end
#   scripts/check.sh --list [--json]      # print the ordered step names and exit 0
#   scripts/check.sh --filter STEP[,STEP] [--json]
#                                         # run only the named steps, in fixed order
#
# The steps run in the fixed order below and stop at the first failure, exactly
# like the text gate. The text mode is unchanged: every step writes directly to
# the terminal and the script exits with the failing step's status.
#
# --json captures each step's output instead and prints exactly one compact
# deterministic object on stdout:
#
#   {"status":"ok","exit":0,"steps":[{"name":"locale","status":"ok","exit":0},
#     ...],"counts":{"steps":29,"passed":29,"failed":0,"skipped":0}}
#
# On failure the summary is still printed, the failing step keeps its non-zero
# exit code, the remaining steps are "skipped" with a null exit, and the script
# exits with the failing step's status:
#
#   {"status":"failed","exit":1,"steps":[...],"counts":{"steps":29,"passed":3,
#     "failed":1,"skipped":25}}
#
# Step names and order are stable. The object has no timestamps, durations, or
# absolute paths. Step output never reaches stdout in JSON mode; a bounded tail
# of the failing step's log goes to stderr.
#
# --list prints the step names in the fixed order, one per line, and exits 0
# without running anything; --list --json prints one compact JSON array.
#
# --filter runs only the named steps, still in the fixed order. Names are
# validated against the list: empty names and duplicates are rejected, and an
# unknown name exits 2 with a bounded diagnostic listing the valid names. In
# --json summaries every step is still reported, so filtered-out steps are
# "skipped" with a null exit and counts.steps stays the full step count; text
# mode omits them. --filter takes its value as the next argument;
# --filter=VALUE is rejected.
#
# Arguments are strict: --json, --list, and --filter VALUE are accepted, each
# at most once. Unknown flags, duplicates, --json=VALUE, and stray positionals
# print a bounded stderr diagnostic and exit 2; when --json was requested, an
# invalid_arguments object is also printed on stdout.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# --- shared helpers --------------------------------------------------------

# Collapse a diagnostic into one line and bound it.
bounded() {
	local text="$1" limit="${2:-240}"
	text="${text//$'\n'/ }"
	text="${text//$'\r'/ }"
	text="${text//$'\t'/ }"
	if (( ${#text} > limit )); then
		text="${text:0:limit-3}..."
	fi
	printf '%s' "$text"
}

# Escape a value for a JSON string.
json_escape() {
	local text="$1"
	text="${text//\\/\\\\}"
	text="${text//\"/\\\"}"
	text="${text//$'\n'/\\n}"
	text="${text//$'\r'/\\r}"
	text="${text//$'\t'/\\t}"
	printf '%s' "$text"
}

# --- arguments -------------------------------------------------------------

JSON=0
JSON_HINT=0
LIST=0
FILTER=""
FILTER_SET=0
for arg in "$@"; do
	case "$arg" in
		--json | --json=*) JSON_HINT=1 ;;
	esac
done

# Strict CLI failure: bounded stderr, plus one error object when --json was
# requested. Always exits 2. The optional limits let a diagnostic that must
# list every valid step name stay complete while remaining bounded.
usage_error() {
	local message="$1" stderr_limit="${2:-240}" json_limit="${3:-512}"
	printf 'check.sh: %s\n' "$(bounded "$message" "$stderr_limit")" >&2
	if (( JSON_HINT )); then
		printf '{"status":"error","code":"invalid_arguments","message":"%s"}\n' \
			"$(json_escape "$(bounded "$message" "$json_limit")")"
	fi
	exit 2
}

while [[ $# -gt 0 ]]; do
	case "$1" in
		--json)
			(( JSON == 0 )) || usage_error "duplicate argument: --json"
			JSON=1
			shift
			;;
		--list)
			(( LIST == 0 )) || usage_error "duplicate argument: --list"
			LIST=1
			shift
			;;
		--filter)
			(( FILTER_SET == 0 )) || usage_error "duplicate argument: --filter"
			[[ $# -ge 2 && "$2" != -* ]] || usage_error "--filter requires a value"
			FILTER="$2"
			FILTER_SET=1
			shift 2
			;;
		--json=* | --list=* | --filter=*)
			usage_error "invalid argument: $1"
			;;
		-*)
			usage_error "unknown argument: $1"
			;;
		*)
			usage_error "unexpected positional argument: $1"
			;;
	esac
done

# --- gate steps ------------------------------------------------------------

# One case arm per step. Commands are exactly the historical gate lines.
run_step() {
	case "$1" in
		locale) "$ROOT/scripts/check_locale.sh" ;;
		content_schema) "$ROOT/scripts/check_content_schema.py" ;;
		docs) python3 "$ROOT/scripts/check_docs.py" ;;
		repo_tooling) bash "$ROOT/scripts/smoke_repo_tooling.sh" ;;
		compare_bench_selftest) python3 "$ROOT/scripts/compare_bench.py" --self-test ;;
		metropolis_gate_selftest) python3 "$ROOT/scripts/check_metropolis_gate.py" --self-test ;;
		assemble_gate_result_selftest) bash "$ROOT/scripts/assemble_gate_result.sh" --self-test ;;
		summarize_playtest_selftest) python3 "$ROOT/scripts/summarize_playtest.py" --self-test ;;
		bench_city_loop_compare_selftest) python3 "$ROOT/scripts/bench_city_loop_compare.py" --self-test ;;
		metropolis_gate_sh_selftest) bash "$ROOT/scripts/check_metropolis_gate.sh" --self-test ;;
		metropolis_gate_summary_selftest) python3 "$ROOT/scripts/metropolis_gate_summary.py" --self-test ;;
		locale_selftest) bash "$ROOT/scripts/check_locale.sh" --self-test ;;
		m0_selftest) bash "$ROOT/scripts/smoke_m0.sh" --self-test ;;
		m0_shards_selftest) bash "$ROOT/scripts/run_m0_smokes.sh" --self-test ;;
		ui_registry_selftest) bash "$ROOT/scripts/run_standalone_ui_smokes.sh" --self-test ;;
		ui_registry_guard) bash "$ROOT/scripts/check_ui_smoke_registry.sh" ;;
		ui_registry_guard_selftest) bash "$ROOT/scripts/check_ui_smoke_registry.sh" --self-test ;;
		bench_core_selftest) bash "$ROOT/scripts/bench_core.sh" --self-test ;;
		bench_godot_selftest) bash "$ROOT/scripts/bench_godot.sh" --self-test ;;
		frame_gate_selftest) bash "$ROOT/scripts/frame_gate.sh" --self-test ;;
		frame_probe_selftest) bash "$ROOT/scripts/frame_probe.sh" --self-test ;;
		package_build_selftest) bash "$ROOT/scripts/package_build.sh" --self-test ;;
		playtest_session_selftest) bash "$ROOT/scripts/playtest_session.sh" --self-test ;;
		full_playtest_session_selftest) bash "$ROOT/scripts/full_playtest_session.sh" --self-test ;;
		restore_drill_selftest) bash "$ROOT/scripts/restore_drill.sh" --self-test ;;
		save_migration_selftest) bash "$ROOT/scripts/check_save_migration.sh" --self-test ;;
		fmt) cargo fmt --manifest-path "$ROOT/Cargo.toml" --all --check ;;
		clippy) cargo clippy --manifest-path "$ROOT/Cargo.toml" --workspace --all-targets -- -D warnings ;;
		test) cargo test --manifest-path "$ROOT/Cargo.toml" --workspace ;;
		*)
			printf 'check.sh: unknown step: %s\n' "$1" >&2
			exit 2
			;;
	esac
}

# Fixed order. Keep the slowest cargo steps last so failures surface cheaply.
STEP_NAMES=(
	locale
	content_schema
	docs
	repo_tooling
	compare_bench_selftest
	metropolis_gate_selftest
	assemble_gate_result_selftest
	summarize_playtest_selftest
	bench_city_loop_compare_selftest
	metropolis_gate_sh_selftest
	metropolis_gate_summary_selftest
	locale_selftest
	m0_selftest
	m0_shards_selftest
	ui_registry_selftest
	ui_registry_guard
	ui_registry_guard_selftest
	bench_core_selftest
	bench_godot_selftest
	frame_gate_selftest
	frame_probe_selftest
	package_build_selftest
	playtest_session_selftest
	full_playtest_session_selftest
	restore_drill_selftest
	save_migration_selftest
	fmt
	clippy
	test
)

# --- filter selection ------------------------------------------------------

has_step() {
	local candidate="$1" name
	for name in "${STEP_NAMES[@]}"; do
		[[ "$name" == "$candidate" ]] && return 0
	done
	return 1
}

SELECTED=()
if (( FILTER_SET )); then
	if [[ -z "$FILTER" || "$FILTER" == ,* || "$FILTER" == *, || "$FILTER" == *,,* ]]; then
		usage_error "invalid --filter value: empty step name"
	fi
	IFS=',' read -r -a FILTER_STEPS <<<"$FILTER"
	for requested in "${FILTER_STEPS[@]}"; do
		if ! has_step "$requested"; then
			usage_error \
				"unknown step: $requested (valid steps: ${STEP_NAMES[*]})" 1024 1024
		fi
		if (( ${#SELECTED[@]} )); then
			for selected in "${SELECTED[@]}"; do
				[[ "$selected" == "$requested" ]] &&
					usage_error "duplicate step in --filter: $requested"
			done
		fi
		SELECTED+=("$requested")
	done
fi

is_selected() {
	local candidate="$1" name
	for name in "${SELECTED[@]}"; do
		[[ "$name" == "$candidate" ]] && return 0
	done
	return 1
}

# --- list mode -------------------------------------------------------------

if (( LIST )); then
	if (( JSON )); then
		printf '['
		first=1
		for name in "${STEP_NAMES[@]}"; do
			if (( FILTER_SET )) && ! is_selected "$name"; then
				continue
			fi
			if (( first )); then
				first=0
			else
				printf ','
			fi
			printf '"%s"' "$name"
		done
		printf ']\n'
	else
		for name in "${STEP_NAMES[@]}"; do
			if (( FILTER_SET )) && ! is_selected "$name"; then
				continue
			fi
			printf '%s\n' "$name"
		done
	fi
	exit 0
fi

# --- text mode -------------------------------------------------------------

if (( JSON == 0 )); then
	for name in "${STEP_NAMES[@]}"; do
		if (( FILTER_SET )) && ! is_selected "$name"; then
			continue
		fi
		run_step "$name"
	done
	exit 0
fi

# --- JSON mode -------------------------------------------------------------

TMP="$(mktemp -d "${TMPDIR:-/tmp}/townsmith-check-json.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

RESULTS=()
FAILED_NAME=""
FAILED_CODE=0
FAILED=0
PASSED=0
SKIPPED=0
TOTAL=${#STEP_NAMES[@]}

for name in "${STEP_NAMES[@]}"; do
	if (( FILTER_SET )) && ! is_selected "$name"; then
		RESULTS+=("$name skipped 0")
		SKIPPED=$((SKIPPED + 1))
		continue
	fi
	if (( FAILED )); then
		RESULTS+=("$name skipped 0")
		SKIPPED=$((SKIPPED + 1))
		continue
	fi
	log="$TMP/$name.log"
	rc=0
	run_step "$name" >"$log" 2>&1 || rc=$?
	if (( rc != 0 )); then
		RESULTS+=("$name failed $rc")
		FAILED_NAME="$name"
		FAILED_CODE="$rc"
		FAILED=1
		printf 'check: step %s failed (exit %d)\n' "$name" "$rc" >&2
		if [[ -s "$log" ]]; then
			while IFS= read -r line; do
				printf '  %s\n' "$(bounded "$line" 240)"
			done < <(tail -n 20 "$log") >&2
		fi
	else
		RESULTS+=("$name ok 0")
		PASSED=$((PASSED + 1))
	fi
done

# One deterministic object. Field and step order are the documented contract.
STATUS=ok
EXIT_CODE=0
if (( FAILED )); then
	STATUS=failed
	EXIT_CODE="$FAILED_CODE"
fi
printf '{"status":"%s","exit":%d,"steps":[' "$STATUS" "$EXIT_CODE"
first=1
for entry in "${RESULTS[@]}"; do
	read -r name step_status step_exit <<<"$entry"
	if (( first )); then
		first=0
	else
		printf ','
	fi
	printf '{"name":"%s","status":"%s","exit":' "$name" "$step_status"
	if [[ "$step_status" == skipped ]]; then
		printf 'null'
	else
		printf '%d' "$step_exit"
	fi
	printf '}'
done
printf '],"counts":{"steps":%d,"passed":%d,"failed":%d,"skipped":%d}}\n' \
	"$TOTAL" "$PASSED" "$FAILED" "$SKIPPED"

exit "$EXIT_CODE"
