#!/usr/bin/env bash
# Aggregated headless gate for the M0 first-settlement vertical slice
# (docs/94). Runs the canonical M0 smoke list from scripts/m0_smoke_list.sh
# in sequence, writes each smoke's output to its own log under an optional
# caller-supplied directory, and prints a single summary line on stdout:
#
#   M0_SMOKE status=ok smokes=17 log=<dir>
#
# Any failing step stops the run and prints
#
#   M0_SMOKE status=error step=<name>
#
# Usage:
#   ./scripts/smoke_m0.sh [log-dir] [--json]
#   ./scripts/smoke_m0.sh --self-test
#
# `log-dir` defaults to a fresh `mktemp -d` (or $M0_SMOKE_DIR when set). GODOT
# and TMPDIR follow the same conventions as the individual smokes: set GODOT
# to the Godot binary and TMPDIR to the scratch directory of your choice.
#
# --json prints exactly one compact JSON object on stdout and nothing else;
# progress lines and failure diagnostics stay on stderr:
#
#   {"status":"ok","smokes":17,"log":"<dir>"}
#   {"status":"error","step":"<name>"}     # failing smoke or list, exit 1
#   {"status":"error","step":"godot"}      # missing Godot binary, exit 2
#
# `log` is the same resolved directory the text marker prints.
#
# Arguments are strict: at most one log-dir positional plus --json, or
# --self-test alone. Duplicate flags, --json=VALUE, unknown flags, and extra
# positionals print a bounded diagnostic on stderr and exit 2; no JSON object
# is emitted because the argument contract itself is what failed.
#
# --self-test runs deterministic fixture checks (a temporary copy of this
# script with a fake smoke list, fake smokes, and a fake Godot stub) and prints
#
#   M0_JSON_SELFTEST cases=<n> status=ok
#
# It never writes the repository.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"
GODOT_BIN="${GODOT:-godot}"
LIST_SCRIPT="$ROOT/scripts/m0_smoke_list.sh"

JSON=0
SELF_TEST=0
LOG_ARG=""
LOG_SET=0

# Bounded single-line text for stderr diagnostics.
bounded() {
	local text="$1"
	local limit="${2:-240}"
	text="${text//$'\n'/ }"
	text="${text//$'\r'/ }"
	text="${text//$'\t'/ }"
	if (( ${#text} > limit )); then
		printf '%s...' "${text:0:limit-3}"
	else
		printf '%s' "$text"
	fi
}

# Escape a value for a JSON string (paths and step names are caller-controlled).
json_escape() {
	local text="$1"
	text="${text//\\/\\\\}"
	text="${text//\"/\\\"}"
	text="${text//$'\n'/\\n}"
	text="${text//$'\r'/\\r}"
	text="${text//$'\t'/\\t}"
	printf '%s' "$text"
}

# One summary object/line for a failed aggregate step, then exit.
emit_error() {
	local step="$1"
	local code="$2"
	if (( JSON )); then
		printf '{"status":"error","step":"%s"}\n' "$(json_escape "$step")"
	else
		printf 'M0_SMOKE status=error step=%s\n' "$step"
	fi
	exit "$code"
}

usage_error() {
	echo "smoke_m0.sh: $(bounded "$1")" >&2
	exit 2
}

# --- self-test -------------------------------------------------------------

run_self_test() {
	local tmp
	tmp="$(mktemp -d "${TMPDIR:-/tmp}/townsmith-m0-json.XXXXXX")"
	SELF_TEST_TMP="$tmp"
	trap 'rm -rf "${SELF_TEST_TMP:-}"' EXIT

	local base="$tmp/base"
	local godot="$tmp/bin/godot"
	mkdir -p "$base/scripts" "$tmp/bin"

	# The fixture is a throwaway copy of this script, so ROOT is the fixture
	# tree: the fake list and fake smokes are the only scripts it can reach.
	cp "$SELF" "$base/scripts/smoke_m0.sh"
	chmod 755 "$base/scripts/smoke_m0.sh"
	cat >"$base/scripts/m0_smoke_list.sh" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
case "${1:-}" in
	--names) printf '%s\n' alpha beta ;;
	*) exit 2 ;;
esac
SH
	cat >"$base/scripts/smoke_alpha.sh" <<'SH'
#!/usr/bin/env bash
printf 'alpha marker\n'
SH
	cat >"$base/scripts/smoke_beta.sh" <<'SH'
#!/usr/bin/env bash
printf 'beta marker\n'
SH
	chmod 755 "$base/scripts/m0_smoke_list.sh" "$base/scripts/smoke_alpha.sh" "$base/scripts/smoke_beta.sh"

	cat >"$godot" <<'SH'
#!/usr/bin/env bash
exit 0
SH
	chmod 755 "$godot"

	# A failing fixture: beta fails and gamma must never run (fail fast).
	local fail_base="$tmp/fail"
	cp -a "$base" "$fail_base"
	cat >"$fail_base/scripts/m0_smoke_list.sh" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
case "${1:-}" in
	--names) printf '%s\n' alpha beta gamma ;;
	*) exit 2 ;;
esac
SH
	cat >"$fail_base/scripts/smoke_beta.sh" <<'SH'
#!/usr/bin/env bash
echo 'boom'
exit 1
SH
	cat >"$fail_base/scripts/smoke_gamma.sh" <<'SH'
#!/usr/bin/env bash
printf 'gamma should not run\n'
SH
	chmod 755 "$fail_base/scripts/m0_smoke_list.sh" \
		"$fail_base/scripts/smoke_beta.sh" "$fail_base/scripts/smoke_gamma.sh"

	local cases=0
	local err_file="$tmp/stderr"
	RUN_OUT=""
	RUN_ERR=""
	RUN_RC=0

	run_aggregate() {
		local dir="$1"
		local godot_bin="$2"
		shift 2
		RUN_RC=0
		RUN_OUT="$(cd "$dir" && GODOT="$godot_bin" M0_SMOKE_DIR= \
			bash scripts/smoke_m0.sh "$@" 2>"$err_file")" || RUN_RC=$?
		RUN_ERR="$(cat "$err_file")"
	}

	fail() {
		printf 'M0_JSON_SELFTEST status=error case=%s detail=%s\n' \
			"$1" "$(bounded "$2" 240)" >&2
		exit 1
	}

	expect() {
		local label="$1"
		local want_rc="$2"
		local want_out="$3"
		cases=$((cases + 1))
		[[ "$RUN_RC" == "$want_rc" ]] || fail "$label" "exit $RUN_RC, want $want_rc"
		[[ "$RUN_OUT" == "$want_out" ]] || fail "$label" "stdout '$RUN_OUT', want '$want_out'"
	}

	# 1. Default text success: stdout marker unchanged, progress on stderr.
	run_aggregate "$base" "$godot" "$tmp/log-text"
	local text_log
	text_log="$(cd "$tmp/log-text" && pwd)"
	expect text_ok 0 "M0_SMOKE status=ok smokes=2 log=$text_log"
	local text_err
	text_err=$'== alpha ==\nalpha ok ('"$text_log"$'/alpha.log)\n== beta ==\nbeta ok ('"$text_log"$'/beta.log)'
	[[ "$RUN_ERR" == "$text_err" ]] || fail text_ok_stderr "stderr '$RUN_ERR'"
	[[ "$(cat "$tmp/log-text/alpha.log")" == "alpha marker" ]] || fail text_ok_log "alpha log"

	# 2. JSON success: exactly one compact object on stdout.
	run_aggregate "$base" "$godot" "$tmp/log-json" --json
	local json_log
	json_log="$(cd "$tmp/log-json" && pwd)"
	expect json_ok 0 "{\"status\":\"ok\",\"smokes\":2,\"log\":\"$json_log\"}"
	[[ "$RUN_ERR" == *"== alpha =="* ]] || fail json_ok_stderr "progress on stderr"

	# 3. Failing smoke text: stops at beta, gamma never runs.
	run_aggregate "$fail_base" "$godot" "$tmp/log-fail"
	expect fail_text 1 "M0_SMOKE status=error step=beta"
	[[ ! -e "$tmp/log-fail/gamma.log" ]] || fail fail_text_order "gamma ran after beta failed"
	[[ "$RUN_ERR" == *"M0 smoke 'beta' failed"* ]] || fail fail_text_stderr "missing failure diagnostic"
	[[ "$RUN_ERR" == *"boom"* ]] || fail fail_text_tail "missing log tail"

	# 4. Failing smoke JSON: one error object, same exit and fail-fast.
	run_aggregate "$fail_base" "$godot" "$tmp/log-fail-json" --json
	expect fail_json 1 '{"status":"error","step":"beta"}'
	[[ ! -e "$tmp/log-fail-json/gamma.log" ]] || fail fail_json_order "gamma ran after beta failed"

	# 5. Missing Godot keeps exit 2 in both modes.
	run_aggregate "$base" "$tmp/missing/godot" "$tmp/log-nogodot"
	expect no_godot_text 2 "M0_SMOKE status=error step=godot"
	[[ "$RUN_ERR" == *"Godot binary not found"* ]] || fail no_godot_text_stderr "missing diagnostic"
	run_aggregate "$base" "$tmp/missing/godot" "$tmp/log-nogodot-json" --json
	expect no_godot_json 2 '{"status":"error","step":"godot"}'

	# 6. Strict arguments: exit 2, empty stdout, bounded stderr.
	run_aggregate "$base" "$godot" --json --json
	expect duplicate_json 2 ""
	[[ -n "$RUN_ERR" ]] || fail duplicate_json_stderr "empty stderr"
	[[ ${#RUN_ERR} -le 300 ]] || fail duplicate_json_bound "stderr too long"

	run_aggregate "$base" "$godot" --json=1
	expect json_value 2 ""
	[[ -n "$RUN_ERR" ]] || fail json_value_stderr "empty stderr"

	run_aggregate "$base" "$godot" "$tmp/a" "$tmp/b"
	expect two_positionals 2 ""
	[[ -n "$RUN_ERR" ]] || fail two_positionals_stderr "empty stderr"

	run_aggregate "$base" "$godot" --bogus
	expect unknown_flag 2 ""
	[[ -n "$RUN_ERR" ]] || fail unknown_flag_stderr "empty stderr"

	local long_flag="--$(printf 'x%.0s' {1..1000})"
	run_aggregate "$base" "$godot" "$long_flag"
	expect long_unknown_flag 2 ""
	[[ ${#RUN_ERR} -le 300 ]] || fail long_unknown_flag_bound "stderr not bounded: ${#RUN_ERR}"

	run_aggregate "$base" "$godot" --self-test --json
	expect self_test_json 2 ""
	[[ -n "$RUN_ERR" ]] || fail self_test_json_stderr "empty stderr"

	printf 'M0_JSON_SELFTEST cases=%d status=ok\n' "$cases"
}

# --- arguments -------------------------------------------------------------

for arg in "$@"; do
	case "$arg" in
		--json)
			(( JSON == 0 )) || usage_error "duplicate argument: --json"
			JSON=1
			;;
		--json=*)
			usage_error "invalid argument: $arg"
			;;
		--self-test)
			(( SELF_TEST == 0 )) || usage_error "duplicate argument: --self-test"
			SELF_TEST=1
			;;
		--self-test=*)
			usage_error "invalid argument: $arg"
			;;
		-*)
			usage_error "unknown argument: $arg"
			;;
		*)
			(( LOG_SET == 0 )) || usage_error "unexpected argument: $arg"
			LOG_ARG="$arg"
			LOG_SET=1
			;;
	esac
done

if (( SELF_TEST )); then
	if (( JSON )) || (( LOG_SET )); then
		usage_error "--self-test cannot be combined with other arguments"
	fi
	run_self_test
	exit 0
fi

# --- aggregate run ---------------------------------------------------------

LOG_DIR="${LOG_ARG:-${M0_SMOKE_DIR:-$(mktemp -d)}}"
mkdir -p "$LOG_DIR"
LOG_DIR="$(cd "$LOG_DIR" && pwd)"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	emit_error godot 2
fi

run_smoke() {
	local name="$1"
	local log="$LOG_DIR/$name.log"

	echo "== $name ==" >&2
	# Keep smoke stdout out of the summary channel; it lands in the log.
	if ! GODOT="$GODOT_BIN" bash "$ROOT/scripts/smoke_$name.sh" >"$log" 2>&1; then
		echo "M0 smoke '$name' failed; see $log" >&2
		tail -n 40 "$log" >&2 || true
		emit_error "$name" 1
	fi
	echo "$name ok ($log)" >&2
}

# The canonical order lives in scripts/m0_smoke_list.sh; this aggregate owns
# only execution, logging, and fail-fast behaviour.
if ! list_names="$(bash "$LIST_SCRIPT" --names)"; then
	emit_error list 1
fi
mapfile -t SMOKES <<<"$list_names"

for name in "${SMOKES[@]}"; do
	run_smoke "$name"
done

if (( JSON )); then
	printf '{"status":"ok","smokes":%d,"log":"%s"}\n' \
		"${#SMOKES[@]}" "$(json_escape "$LOG_DIR")"
else
	echo "M0_SMOKE status=ok smokes=${#SMOKES[@]} log=$LOG_DIR"
fi
