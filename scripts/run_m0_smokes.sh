#!/usr/bin/env bash
# Run one deterministic shard of the canonical M0 smoke list.
#
# Usage:
#   scripts/run_m0_smokes.sh [SHARD SHARDS] [--json]
#   scripts/run_m0_smokes.sh --names [--json]
#   scripts/run_m0_smokes.sh --self-test
#
# The list itself lives in scripts/m0_smoke_list.sh; this wrapper only slices
# it modulo SHARDS so CI can spread the seventeen contracts across a few jobs
# without duplicating the list or building Godot for each smoke. SHARD and
# SHARDS default to 0 and 1, so a bare invocation runs every smoke.
#
# A shard prints progress lines and a final
#
#   M0_SMOKE_SHARD status=ok shard=0 shards=4 count=5
#
# marker. A failing smoke stops the shard and prints
#
#   M0_SMOKE_SHARD status=error shard=0 step=<name>
#
# --json prints exactly one compact object on stdout and nothing else:
#
#   {"status":"ok","count":17,"names":[{"name":"main_menu","script":"scripts/smoke_main_menu.sh"},...]}
#   {"status":"ok","shard":0,"shards":4,"count":5,"smokes":["main_menu",...]}
#   {"status":"error","shard":0,"step":"<name>"}   # failing smoke or list, exit 1
#
# `--names --json` wraps the canonical array from `m0_smoke_list.sh --json` as
# the `names` field. In shard JSON mode progress lines and failure diagnostics
# stay on stderr and each smoke's verbose output lands in a temporary log, so
# stdout carries exactly one object.
#
# Arguments are strict: --json and --names may appear at most once, at most two
# numeric positionals are accepted (and none with --names), and duplicate
# flags, --json=VALUE, unknown flags, non-numeric or out-of-range shards, and
# extra positionals print a bounded stderr diagnostic and exit 2.
#
# --self-test runs deterministic fixture checks against temporary stub smokes
# through the test-only TOWNSMITH_M0_SMOKE_FIXTURES override: that directory
# supplies m0_smoke_list.sh and smoke_<name>.sh in place of the real ones. The
# self-test never runs a real M0 smoke and never writes the repository, and
# prints
#
#   M0_SHARD_JSON_SELFTEST cases=<n> status=ok
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"
cd "$ROOT"

# Test-only override used by --self-test; never set it outside tests.
FIXTURES="${TOWNSMITH_M0_SMOKE_FIXTURES:-}"
if [[ -n "$FIXTURES" ]]; then
	if [[ ! -d "$FIXTURES" ]]; then
		echo "run_m0_smokes.sh: TOWNSMITH_M0_SMOKE_FIXTURES is not a directory: $FIXTURES" >&2
		exit 2
	fi
	FIXTURES="$(cd "$FIXTURES" && pwd)"
	LIST_SCRIPT="$FIXTURES/m0_smoke_list.sh"
	SMOKE_DIR="$FIXTURES"
else
	LIST_SCRIPT="$ROOT/scripts/m0_smoke_list.sh"
	SMOKE_DIR="$ROOT/scripts"
fi

JSON=0
NAMES=0
SELF_TEST=0
POSITIONAL=()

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

# Escape a value for a JSON string (names and steps are list-controlled).
json_escape() {
	local text="$1"
	text="${text//\\/\\\\}"
	text="${text//\"/\\\"}"
	text="${text//$'\n'/\\n}"
	text="${text//$'\r'/\\r}"
	text="${text//$'\t'/\\t}"
	printf '%s' "$text"
}

usage_error() {
	echo "run_m0_smokes.sh: $(bounded "$1")" >&2
	exit 2
}

# --- self-test -------------------------------------------------------------

run_self_test() {
	local tmp
	tmp="$(mktemp -d "${TMPDIR:-/tmp}/townsmith-m0-shard-json.XXXXXX")"
	SELF_TEST_TMP="$tmp"
	trap 'rm -rf "${SELF_TEST_TMP:-}"' EXIT

	local fixture="$tmp/fixture"
	mkdir -p "$fixture"
	cat >"$fixture/m0_smoke_list.sh" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
case "${1:-}" in
	--names) cat "$dir/names.txt" ;;
	--json)
		printf '['
		first=1
		while IFS= read -r name; do
			if (( first )); then first=0; else printf ','; fi
			printf '{"name":"%s","script":"scripts/smoke_%s.sh"}' "$name" "$name"
		done <"$dir/names.txt"
		printf ']\n'
		;;
	*) exit 2 ;;
esac
SH
	cat >"$fixture/smoke_alpha.sh" <<'SH'
#!/usr/bin/env bash
printf 'alpha verbose output\n'
SH
	cat >"$fixture/smoke_beta.sh" <<'SH'
#!/usr/bin/env bash
printf 'beta verbose output\n'
if [[ "${M0_FIXTURE_FAIL:-}" == "beta" ]]; then
	printf 'boom\n' >&2
	exit 1
fi
SH
	chmod 755 "$fixture/m0_smoke_list.sh" "$fixture/smoke_alpha.sh" "$fixture/smoke_beta.sh"
	printf '%s\n' alpha beta >"$fixture/names.txt"

	local cases=0
	local err_file="$tmp/stderr"
	RUN_OUT=""
	RUN_ERR=""
	RUN_RC=0

	run_shard() {
		local fail="$1"
		shift
		RUN_RC=0
		RUN_OUT="$(M0_FIXTURE_FAIL="$fail" TOWNSMITH_M0_SMOKE_FIXTURES="$fixture" \
			bash "$SELF" "$@" 2>"$err_file")" || RUN_RC=$?
		RUN_ERR="$(cat "$err_file")"
	}

	fail() {
		printf 'M0_SHARD_JSON_SELFTEST status=error case=%s detail=%s\n' \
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

	# 1. --names text keeps the canonical lines.
	run_shard "" --names
	expect names_text 0 $'alpha\nbeta'
	[[ "$RUN_ERR" == "" ]] || fail names_text_stderr "stderr '$RUN_ERR'"

	# 2. --names --json wraps the canonical list array.
	run_shard "" --names --json
	expect names_json 0 '{"status":"ok","count":2,"names":[{"name":"alpha","script":"scripts/smoke_alpha.sh"},{"name":"beta","script":"scripts/smoke_beta.sh"}]}'

	# 3. Passing shard text output is unchanged (progress and markers on stdout).
	run_shard "" 0 1
	expect shard_text 0 $'== alpha (shard 0/1) ==\nalpha verbose output\n== beta (shard 0/1) ==\nbeta verbose output\nM0_SMOKE_SHARD status=ok shard=0 shards=1 count=2'
	[[ "$RUN_ERR" == "" ]] || fail shard_text_stderr "stderr '$RUN_ERR'"

	# 4. Passing shard JSON: one object on stdout, smoke output kept off it.
	run_shard "" 1 2 --json
	expect shard_json 0 '{"status":"ok","shard":1,"shards":2,"count":1,"smokes":["beta"]}'
	[[ "$RUN_OUT" != *"beta verbose output"* ]] || fail shard_json_quiet "smoke output leaked to stdout"
	[[ "$RUN_ERR" == *"== beta (shard 1/2) =="* ]] || fail shard_json_progress "missing progress on stderr"

	# 5. Failing shard: error object, exit 1, log tail on stderr.
	run_shard beta 1 2 --json
	expect shard_fail 1 '{"status":"error","shard":1,"step":"beta"}'
	[[ "$RUN_ERR" == *"boom"* ]] || fail shard_fail_tail "missing failure log tail"

	# 6. A missing smoke script is reported as the failing step.
	printf '%s\n' alpha missing >"$fixture/names.txt"
	run_shard "" 1 2 --json
	expect shard_missing 1 '{"status":"error","shard":1,"step":"missing"}'
	printf '%s\n' alpha beta >"$fixture/names.txt"

	# 7. Strict arguments: exit 2, empty stdout, bounded stderr.
	local -a strict=(
		"--json --json"
		"--json=1"
		"0 0"
		"4 4"
		"x 1"
		"0 1 2"
		"--bogus"
		"--names 0"
		"--names --names"
		"--self-test --json"
	)
	local args label
	local -a argv
	for args in "${strict[@]}"; do
		read -r -a argv <<<"$args"
		run_shard "" "${argv[@]}"
		label="strict_${args// /_}"
		label="${label//-/_}"
		cases=$((cases + 1))
		[[ "$RUN_RC" == 2 ]] || fail "$label" "exit $RUN_RC, want 2"
		[[ "$RUN_OUT" == "" ]] || fail "$label" "stdout '$RUN_OUT'"
		[[ -n "$RUN_ERR" ]] || fail "$label" "empty stderr"
		[[ ${#RUN_ERR} -le 300 ]] || fail "$label" "stderr not bounded: ${#RUN_ERR}"
	done

	local long_flag="--$(printf 'x%.0s' {1..1000})"
	run_shard "" "$long_flag"
	cases=$((cases + 1))
	[[ "$RUN_RC" == 2 ]] || fail long_unknown_flag "exit $RUN_RC, want 2"
	[[ "$RUN_OUT" == "" ]] || fail long_unknown_flag "stdout '$RUN_OUT'"
	[[ ${#RUN_ERR} -le 300 ]] || fail long_unknown_flag "stderr not bounded: ${#RUN_ERR}"

	printf 'M0_SHARD_JSON_SELFTEST cases=%d status=ok\n' "$cases"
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
		--names)
			(( NAMES == 0 )) || usage_error "duplicate argument: --names"
			NAMES=1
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
			POSITIONAL+=("$arg")
			;;
	esac
done

if (( SELF_TEST )); then
	if (( JSON )) || (( NAMES )) || (( ${#POSITIONAL[@]} > 0 )); then
		usage_error "--self-test cannot be combined with other arguments"
	fi
	run_self_test
	exit 0
fi

if (( NAMES )); then
	(( ${#POSITIONAL[@]} == 0 )) || usage_error "--names does not take shard arguments"
	if (( JSON )); then
		if ! names_text="$(bash "$LIST_SCRIPT" --names)"; then
			printf '{"status":"error","step":"list"}\n'
			exit 1
		fi
		if [[ -n "$names_text" ]]; then
			mapfile -t names <<<"$names_text"
		else
			names=()
		fi
		if ! list_json="$(bash "$LIST_SCRIPT" --json)"; then
			printf '{"status":"error","step":"list"}\n'
			exit 1
		fi
		printf '{"status":"ok","count":%d,"names":%s}\n' "${#names[@]}" "$list_json"
	else
		bash "$LIST_SCRIPT" --names
	fi
	exit 0
fi

if (( ${#POSITIONAL[@]} > 2 )); then
	usage_error "unexpected argument: ${POSITIONAL[2]}"
fi
SHARD="${POSITIONAL[0]:-0}"
SHARDS="${POSITIONAL[1]:-1}"
if [[ ! "$SHARD" =~ ^[0-9]+$ || ! "$SHARDS" =~ ^[0-9]+$ ]]; then
	usage_error "shard values must be numeric: $SHARD $SHARDS"
fi
SHARD=$((10#$SHARD))
SHARDS=$((10#$SHARDS))
if (( SHARDS < 1 || SHARD >= SHARDS )); then
	usage_error "shard out of range: $SHARD $SHARDS (0 <= SHARD < SHARDS)"
fi

# --- shard run -------------------------------------------------------------

LOG_DIR=""
if (( JSON )); then
	LOG_DIR="$(mktemp -d "${TMPDIR:-/tmp}/townsmith-m0-shard.XXXXXX")"
	trap 'rm -rf "${LOG_DIR:-}"' EXIT
fi

if ! list_names="$(bash "$LIST_SCRIPT" --names)"; then
	if (( JSON )); then
		printf '{"status":"error","shard":%d,"step":"list"}\n' "$SHARD"
	else
		echo "M0_SMOKE_SHARD status=error shard=$SHARD step=list" >&2
	fi
	exit 1
fi
if [[ -n "$list_names" ]]; then
	mapfile -t smokes <<<"$list_names"
else
	smokes=()
fi

ran=()
count=0
for index in "${!smokes[@]}"; do
	if (( index % SHARDS != SHARD )); then
		continue
	fi
	smoke="${smokes[$index]}"
	if (( JSON )); then
		echo "== $smoke (shard $SHARD/$SHARDS) ==" >&2
		log="$LOG_DIR/$smoke.log"
		if ! timeout --kill-after=15s 300s bash "$SMOKE_DIR/smoke_$smoke.sh" >"$log" 2>&1; then
			echo "M0 smoke '$smoke' failed; see $log" >&2
			tail -n 40 "$log" >&2 || true
			printf '{"status":"error","shard":%d,"step":"%s"}\n' "$SHARD" "$(json_escape "$smoke")"
			exit 1
		fi
	else
		echo "== $smoke (shard $SHARD/$SHARDS) =="
		if ! timeout --kill-after=15s 300s bash "$SMOKE_DIR/smoke_$smoke.sh"; then
			echo "M0_SMOKE_SHARD status=error shard=$SHARD step=$smoke" >&2
			exit 1
		fi
	fi
	ran+=("$smoke")
	count=$((count + 1))
done

if (( JSON )); then
	printf '{"status":"ok","shard":%d,"shards":%d,"count":%d,"smokes":[' \
		"$SHARD" "$SHARDS" "$count"
	for index in "${!ran[@]}"; do
		(( index == 0 )) || printf ','
		printf '"%s"' "$(json_escape "${ran[$index]}")"
	done
	printf ']}\n'
else
	echo "M0_SMOKE_SHARD status=ok shard=$SHARD shards=$SHARDS count=$count"
fi
