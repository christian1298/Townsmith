#!/usr/bin/env bash
# Drift guard for every tracked scripts/smoke_*.sh (Wave 104).
#
# Each smoke script must be accounted for by at least one category:
#   - registered in scripts/run_standalone_ui_smokes.sh
#   - listed in scripts/m0_smoke_list.sh
#   - referenced by .github/workflows/ci.yml
#   - present in scripts/ui_smoke_registry_allowlist.txt with category+reason
#
# The guard also verifies that registry entries are unique and point at an
# existing executable script, that allowlist categories are valid and rows not
# duplicate or malformed, and that allowlist entries are not stale.
#
# Usage:
#   ./scripts/check_ui_smoke_registry.sh [--json]
#   ./scripts/check_ui_smoke_registry.sh --self-test [--json]
#
# Text mode is unchanged: success prints one deterministic line
#   UI_SMOKE_REGISTRY status=ok scripts=<n> registered=<n> m0=<n> ci=<n> allowlisted=<n> missing=0 duplicate=0 unregistered=0 stale=0 malformed=0
# Drift prints UI_SMOKE_REGISTRY status=error ... plus one detail line per
# problem on stderr and exits 1. Invalid arguments exit 2.
#
# --json prints exactly one compact strict-JSON object on stdout (one line,
# deterministic key order; human diagnostics stay on stderr):
#   success: {"status":"ok","scripts":<n>,"registered":<n>,"m0":<n>,"ci":<n>,"allowlisted":<n>,"missing":0,"duplicate":0,"unregistered":0,"stale":0,"malformed":0}
#   drift:   {"status":"error","code":"<code>","message":"<bounded details>","scripts":...,"registered":...,"m0":...,"ci":...,"allowlisted":...,"missing":...,"duplicate":...,"unregistered":...,"stale":...,"malformed":...}
#   fatal:   {"status":"error","code":"<code>","message":"<bounded details>"}
#   usage:   {"status":"error","code":"invalid_arguments","message":"<bounded details>"} (exit 2)
# Drift codes include malformed_allowlist, duplicate_registry, missing_script,
# non_executable_script, stale_allowlist, duplicate_allowlist, and
# unregistered_smoke (the first diagnostic in sorted order). Fatal codes
# include registry_command_failed, m0_list_failed, missing_ci, ci_parse_failed,
# missing_allowlist, and git_failed. No non-finite numbers are emitted.
#
# Arguments are strict: only --json and --self-test (each at most once) are
# accepted. --self-test --json prints {"status":"ok","cases":<n>}. Duplicate
# flags, --json=VALUE, unknown flags, and positionals exit 2; when --json was
# requested the error is also emitted as a strict JSON object on stdout.
# --self-test runs deterministic synthetic fixtures and in text mode ends with:
#   UI_SMOKE_REGISTRY_SELFTEST cases=<n> status=ok
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ALLOWLIST="$ROOT/scripts/ui_smoke_registry_allowlist.txt"
CI_FILE="$ROOT/.github/workflows/ci.yml"

# Collapse a diagnostic into one line and bound it.
bounded() {
	local text="$1" max="${2:-240}"
	text="${text//$'\n'/ }"
	text="${text//$'\r'/ }"
	text="${text//$'\t'/ }"
	if (( ${#text} > max )); then
		text="${text:0:max-3}..."
	fi
	printf '%s' "$text"
}

# Escape a value for a strict JSON string.
json_escape() {
	local LC_ALL=C
	local text="$1" out="" ch i code
	for ((i = 0; i < ${#text}; i++)); do
		ch="${text:i:1}"
		case "$ch" in
			'\') out+='\\' ;;
			'"') out+='\"' ;;
			$'\n') out+='\n' ;;
			$'\r') out+='\r' ;;
			$'\t') out+='\t' ;;
			$'\b') out+='\b' ;;
			$'\f') out+='\f' ;;
			*)
				printf -v code '%d' "'$ch"
				if (( code < 32 )); then
					printf -v ch '\\u%04x' "$code"
				fi
				out+="$ch"
				;;
		esac
	done
	printf '%s' "$out"
}

usage() {
	awk 'NR == 1 { next } /^set -euo pipefail$/ { exit } { sub(/^# ?/, ""); print }' "${BASH_SOURCE[0]}"
}

usage_error() {
	local message="$1"
	printf 'check_ui_smoke_registry.sh: %s\n' "$(bounded "$message" 240)" >&2
	if (( JSON_HINT )); then
		printf '{"status":"error","code":"invalid_arguments","message":"%s"}\n' \
			"$(json_escape "$(bounded "$message" 512)")"
	fi
	exit 2
}

JSON_HINT=0
for arg in "$@"; do
	case "$arg" in
		--json | --json=*) JSON_HINT=1 ;;
	esac
done

JSON=0
SELF_TEST=0
HELP=0
for arg in "$@"; do
	case "$arg" in
		--json)
			if (( JSON )); then usage_error "duplicate argument: --json"; fi
			JSON=1
			;;
		--json=*)
			usage_error "--json does not take a value: $arg"
			;;
		--self-test)
			if (( SELF_TEST )); then usage_error "duplicate argument: --self-test"; fi
			SELF_TEST=1
			;;
		--self-test=*)
			usage_error "--self-test does not take a value: $arg"
			;;
		-h | --help)
			if (( HELP )); then usage_error "duplicate argument: $arg"; fi
			HELP=1
			;;
		--*)
			usage_error "unknown argument: $arg"
			;;
		*)
			usage_error "unexpected positional argument: $arg"
			;;
	esac
done
if (( HELP )); then
	if (( JSON || SELF_TEST )); then
		usage_error "invalid combination: --help cannot be combined with other arguments"
	fi
	usage
	exit 0
fi

self_test() {
	SELFTEST_TMP="$(mktemp -d "${TMPDIR:-/tmp}/townsmith-ui-registry-guard.XXXXXX")"
	trap 'rm -rf "${SELFTEST_TMP:-}"' EXIT
	local tmp="$SELFTEST_TMP"
	local validator="$tmp/validate_json.py"

	cat >"$validator" <<'PY'
import json
import math
import sys

raw = sys.stdin.buffer.read()
if not raw.endswith(b"\n") or raw.count(b"\n") != 1:
    raise SystemExit("not exactly one trailing-newline-terminated line")
text = raw[:-1].decode("utf-8")


def reject_constant(value):
    raise ValueError(f"non-finite JSON constant: {value}")


def no_duplicates(pairs):
    obj = {}
    for key, value in pairs:
        if key in obj:
            raise ValueError(f"duplicate JSON key: {key}")
        obj[key] = value
    return obj


try:
    doc = json.loads(text, parse_constant=reject_constant, object_pairs_hook=no_duplicates)
except Exception as error:
    raise SystemExit(f"strict JSON parse failed: {error}")
if not isinstance(doc, dict):
    raise SystemExit("top-level JSON is not an object")


def check_finite(value):
    if isinstance(value, float) and not math.isfinite(value):
        raise SystemExit("non-finite number in JSON")
    if isinstance(value, dict):
        for item in value.values():
            check_finite(item)
    elif isinstance(value, list):
        for item in value:
            check_finite(item)


check_finite(doc)
canonical = json.dumps(doc, separators=(",", ":"), ensure_ascii=False)
if canonical != text:
    raise SystemExit(f"not compact canonical JSON: {canonical!r}")
PY

	local cases=0
	local err_file="$tmp/stderr"
	local out=""
	local rc=0

	fail() {
		local message="$1: reason=$2${3:+ ($3)}"
		printf 'UI_SMOKE_REGISTRY_SELFTEST case=%s status=fail reason=%s\n' "$1" "$2" >&2
		if [[ -n "${3:-}" ]]; then printf '%s\n' "$3" >&2; fi
		if (( JSON )); then
			printf '{"status":"error","code":"selftest_failed","message":"%s"}\n' \
				"$(json_escape "$(bounded "$message" 512)")"
		fi
		exit 1
	}
	pass() {
		cases=$((cases + 1))
		if (( JSON )); then return 0; fi
		printf 'UI_SMOKE_REGISTRY_SELFTEST case=%s status=ok\n' "$1"
	}
	run_case() {
		local script="$1"
		shift
		out=""
		rc=0
		set +e
		out="$(bash "$script" "$@" 2>"$err_file")" || rc=$?
		set -e
	}
	expect_rc() {
		[[ "$rc" -eq "$2" ]] || fail "$1" "expected-exit-$2-got-$rc" "$out"$'\n'"$(cat "$err_file")"
	}
	expect_out_contains() {
		[[ "$out" == *"$2"* ]] || fail "$1" "missing-stdout:$2" "actual: $out"
	}
	expect_err_contains() {
		local err
		err="$(cat "$err_file")"
		[[ "$err" == *"$2"* ]] || fail "$1" "missing-stderr:$2" "actual: $err"
	}
	expect_json_line() {
		local name="$1" expected="$2"
		[[ "$out" == "$expected" ]] ||
			fail "$name" "unexpected-json" "expected: $expected"$'\n'"actual: $out"
		printf '%s\n' "$out" | python3 "$validator" ||
			fail "$name" "strict-json-rejected" "output: $out"
	}
	expect_invalid_json() {
		local name="$1" sample="$2"
		if printf '%s\n' "$sample" | python3 "$validator" >/dev/null 2>&1; then
			fail "$name" "strict-parser-accepted-invalid-json" "$sample"
		fi
	}

	local base="$tmp/base"
	mkdir -p "$base/scripts" "$base/.github/workflows"

	local name
	for name in alpha beta gamma delta; do
		cat >"$base/scripts/smoke_$name.sh" <<'SH'
#!/usr/bin/env bash
exit 0
SH
		chmod 755 "$base/scripts/smoke_$name.sh"
	done
	# beta is an M0 smoke; its marker is not needed by this guard, only its
	# presence in the canonical M0 list.
	{
		printf '%s\n' '#!/usr/bin/env bash'
		printf '%s\n' '# m0-smoke'
		printf '%s\n' 'exit 0'
	} >"$base/scripts/smoke_beta.sh"
	chmod 755 "$base/scripts/smoke_beta.sh"

	printf 'smoke_alpha\n' >"$base/scripts/ui_registry_fixture.list"
	cat >"$base/scripts/run_standalone_ui_smokes.sh" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
case "${1:-}" in
	--names) cat "$(dirname "${BASH_SOURCE[0]}")/ui_registry_fixture.list" ;;
	*) exit 2 ;;
esac
SH
	chmod 755 "$base/scripts/run_standalone_ui_smokes.sh"

	printf 'beta\n' >"$base/scripts/m0_fixture.list"
	cat >"$base/scripts/m0_smoke_list.sh" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
case "${1:-}" in
	--names) cat "$(dirname "${BASH_SOURCE[0]}")/m0_fixture.list" ;;
	*) exit 2 ;;
esac
SH
	chmod 755 "$base/scripts/m0_smoke_list.sh"

	printf 'bash ./scripts/smoke_gamma.sh\n' >"$base/.github/workflows/ci.yml"
	cat >"$base/scripts/ui_smoke_registry_allowlist.txt" <<'TSV'
# fixture allowlist
smoke_delta	tooling	fixture tooling reason
TSV
	cp "${BASH_SOURCE[0]}" "$base/scripts/check_ui_smoke_registry.sh"
	chmod 755 "$base/scripts/check_ui_smoke_registry.sh"
	# Only tracked files are classified; make the fixture a real git index.
	git -C "$base" init -q
	git -C "$base" add scripts .github

	# Clean baseline: one script per category.
	run_case "$base/scripts/check_ui_smoke_registry.sh"
	expect_rc clean 0
	expect_out_contains clean "UI_SMOKE_REGISTRY status=ok scripts=4 registered=1 m0=1 ci=1 allowlisted=1 missing=0 duplicate=0 unregistered=0 stale=0 malformed=0"
	[[ ! -s "$err_file" ]] || fail clean expected-empty-stderr "$(cat "$err_file")"
	pass clean

	# Missing-registration drift: a new tracked smoke lands in no category.
	local missing="$tmp/missing"
	cp -a "$base" "$missing"
	cat >"$missing/scripts/smoke_epsilon.sh" <<'SH'
#!/usr/bin/env bash
exit 0
SH
	chmod 755 "$missing/scripts/smoke_epsilon.sh"
	git -C "$missing" add scripts/smoke_epsilon.sh
	run_case "$missing/scripts/check_ui_smoke_registry.sh"
	expect_rc missing_registration 1
	expect_out_contains missing_registration "UI_SMOKE_REGISTRY status=error scripts=5 registered=1 m0=1 ci=1 allowlisted=1 missing=0 duplicate=0 unregistered=1 stale=0 malformed=0"
	expect_err_contains missing_registration "scripts/smoke_epsilon.sh is not registered"
	pass missing_registration

	# Duplicate registry entries are rejected even if the listing succeeds.
	local dup="$tmp/duplicate"
	cp -a "$base" "$dup"
	printf 'smoke_alpha\nsmoke_alpha\n' >"$dup/scripts/ui_registry_fixture.list"
	git -C "$dup" add scripts/ui_registry_fixture.list
	run_case "$dup/scripts/check_ui_smoke_registry.sh"
	expect_rc duplicate_registry 1
	expect_out_contains duplicate_registry "registered=1 m0=1 ci=1 allowlisted=1 missing=0 duplicate=1 unregistered=0 stale=0"
	expect_err_contains duplicate_registry "duplicate registry entry: smoke_alpha"
	pass duplicate_registry

	# Stale allowlist: entry whose script is absent.
	local stale="$tmp/stale"
	cp -a "$base" "$stale"
	printf 'smoke_delta\ttooling\tfixture tooling reason\nsmoke_ghost\ttooling\tmissing fixture script\n' \
		>"$stale/scripts/ui_smoke_registry_allowlist.txt"
	git -C "$stale" add scripts/ui_smoke_registry_allowlist.txt
	run_case "$stale/scripts/check_ui_smoke_registry.sh"
	expect_rc stale_allowlist 1
	expect_out_contains stale_allowlist "missing=0 duplicate=0 unregistered=0 stale=1 malformed=0"
	expect_err_contains stale_allowlist "stale allowlist entry: smoke_ghost"
	pass stale_allowlist

	# Stale allowlist: entry already covered by the registry/M0/CI.
	local redundant="$tmp/redundant"
	cp -a "$base" "$redundant"
	printf 'smoke_delta\ttooling\tfixture tooling reason\nsmoke_alpha\ttooling\talready registered\n' \
		>"$redundant/scripts/ui_smoke_registry_allowlist.txt"
	git -C "$redundant" add scripts/ui_smoke_registry_allowlist.txt
	run_case "$redundant/scripts/check_ui_smoke_registry.sh"
	expect_rc stale_redundant 1
	expect_out_contains stale_redundant "stale=1 malformed=0"
	expect_err_contains stale_redundant "stale allowlist entry: smoke_alpha"
	pass stale_redundant

	# Registry entry must exist.
	local absent="$tmp/absent"
	cp -a "$base" "$absent"
	rm "$absent/scripts/smoke_alpha.sh"
	git -C "$absent" add -u scripts/smoke_alpha.sh
	run_case "$absent/scripts/check_ui_smoke_registry.sh"
	expect_rc missing_script 1
	expect_out_contains missing_script "missing=1 duplicate=0"
	expect_err_contains missing_script "missing script: scripts/smoke_alpha.sh"
	pass missing_script

	# Registry entry must be executable.
	local noexec="$tmp/noexec"
	cp -a "$base" "$noexec"
	chmod 644 "$noexec/scripts/smoke_alpha.sh"
	run_case "$noexec/scripts/check_ui_smoke_registry.sh"
	expect_rc non_executable_script 1
	expect_out_contains non_executable_script "missing=1 duplicate=0"
	expect_err_contains non_executable_script "script is not executable: scripts/smoke_alpha.sh"
	pass non_executable_script

	# Malformed allowlist rows (empty reason / duplicate key) fail closed.
	local malformed="$tmp/malformed"
	cp -a "$base" "$malformed"
	printf 'smoke_delta\ttooling\t\n' >"$malformed/scripts/ui_smoke_registry_allowlist.txt"
	git -C "$malformed" add scripts/ui_smoke_registry_allowlist.txt
	run_case "$malformed/scripts/check_ui_smoke_registry.sh"
	expect_rc malformed_allowlist 1
	expect_out_contains malformed_allowlist "malformed=1"
	expect_err_contains malformed_allowlist "malformed allowlist row"
	pass malformed_allowlist

	# Allowlist categories are the documented fixed enum.
	local bad_category="$tmp/bad_category"
	cp -a "$base" "$bad_category"
	printf 'smoke_delta\tbogus_category\tfixture tooling reason\n' \
		>"$bad_category/scripts/ui_smoke_registry_allowlist.txt"
	git -C "$bad_category" add scripts/ui_smoke_registry_allowlist.txt
	run_case "$bad_category/scripts/check_ui_smoke_registry.sh"
	expect_rc invalid_allowlist_category 1
	expect_out_contains invalid_allowlist_category "allowlisted=0 missing=0 duplicate=0 unregistered=1 stale=0 malformed=1"
	expect_err_contains invalid_allowlist_category "malformed allowlist row"
	pass invalid_allowlist_category

	# CI comments, step names, and echoed doc strings are not smoke coverage;
	# only executable invocations (including multiline loops) count.
	local ci_comment="$tmp/ci_comment"
	cp -a "$base" "$ci_comment"
	cat >"$ci_comment/.github/workflows/ci.yml" <<'YAML'
name: CI
on: [pull_request]
jobs:
  test:
    runs-on: ubuntu-latest
    steps:
      - name: smoke_ghost documentation scripts/smoke_ghost.sh
        run: |
          # future: bash ./scripts/smoke_ghost.sh
          echo "bash ./scripts/smoke_ghost.sh"
          for smoke in \
            smoke_gamma; do
            bash "./scripts/$smoke.sh" # scripts/smoke_ghost.sh
          done
YAML
	cat >"$ci_comment/scripts/smoke_ghost.sh" <<'SH'
#!/usr/bin/env bash
exit 0
SH
	chmod 755 "$ci_comment/scripts/smoke_ghost.sh"
	git -C "$ci_comment" add .github/workflows/ci.yml scripts/smoke_ghost.sh
	run_case "$ci_comment/scripts/check_ui_smoke_registry.sh"
	expect_rc ci_comment_only_mention 1
	expect_out_contains ci_comment_only_mention "UI_SMOKE_REGISTRY status=error scripts=5 registered=1 m0=1 ci=1 allowlisted=1 missing=0 duplicate=0 unregistered=1 stale=0 malformed=0"
	expect_err_contains ci_comment_only_mention "scripts/smoke_ghost.sh is not registered"
	pass ci_comment_only_mention

	# Strict arguments.
	local arg_out=""
	set +e
	arg_out="$(bash "$base/scripts/check_ui_smoke_registry.sh" --bogus 2>"$err_file")"
	rc=$?
	set -e
	[[ "$rc" -eq 2 ]] || fail unknown_argument "expected-exit-2-got-$rc" "$arg_out"
	[[ -z "$arg_out" ]] || fail unknown_argument "expected-empty-stdout" "$arg_out"
	pass unknown_argument

	# JSON mode: one compact strict object on stdout matching the text summary.
	run_case "$base/scripts/check_ui_smoke_registry.sh" --json
	expect_rc json_success 0
	expect_json_line json_success '{"status":"ok","scripts":4,"registered":1,"m0":1,"ci":1,"allowlisted":1,"missing":0,"duplicate":0,"unregistered":0,"stale":0,"malformed":0}'
	[[ ! -s "$err_file" ]] || fail json_success expected-empty-stderr "$(cat "$err_file")"
	pass json_success

	# Drift JSON encodes counts, stable code, and bounded message.
	run_case "$missing/scripts/check_ui_smoke_registry.sh" --json
	expect_rc json_drift 1
	expect_json_line json_drift '{"status":"error","code":"unregistered_smoke","message":"scripts/smoke_epsilon.sh is not registered in scripts/run_standalone_ui_smokes.sh, the M0 list, CI, or scripts/ui_smoke_registry_allowlist.txt","scripts":5,"registered":1,"m0":1,"ci":1,"allowlisted":1,"missing":0,"duplicate":0,"unregistered":1,"stale":0,"malformed":0}'
	expect_err_contains json_drift "scripts/smoke_epsilon.sh is not registered"
	pass json_drift

	# Malformed allowlist rows keep the stable malformed_allowlist code.
	run_case "$malformed/scripts/check_ui_smoke_registry.sh" --json
	expect_rc json_malformed_allowlist 1
	expect_json_line json_malformed_allowlist '{"status":"error","code":"malformed_allowlist","message":"malformed allowlist row at line 1; scripts/smoke_delta.sh is not registered in scripts/run_standalone_ui_smokes.sh, the M0 list, CI, or scripts/ui_smoke_registry_allowlist.txt","scripts":4,"registered":1,"m0":1,"ci":1,"allowlisted":0,"missing":0,"duplicate":0,"unregistered":1,"stale":0,"malformed":1}'
	expect_err_contains json_malformed_allowlist "malformed allowlist row at line 1"
	pass json_malformed_allowlist

	# Usage errors still exit 2 and print one strict error object with --json.
	local usage_out="" usage_err=""
	set +e
	usage_out="$(bash "$base/scripts/check_ui_smoke_registry.sh" --json --bogus 2>"$err_file")"
	rc=$?
	set -e
	usage_err="$(cat "$err_file")"
	[[ "$rc" -eq 2 ]] || fail json_usage_error "expected-exit-2-got-$rc" "$usage_out"
	out="$usage_out"
	expect_json_line json_usage_error '{"status":"error","code":"invalid_arguments","message":"unknown argument: --bogus"}'
	[[ "$usage_err" == "check_ui_smoke_registry.sh: unknown argument: --bogus" ]] ||
		fail json_usage_error unexpected-stderr "$usage_err"
	pass json_usage_error

	# The strict parser rejects non-finite JSON constants, and all emitted
	# objects above pass it.
	expect_invalid_json json_strict_nan '{"status":"ok","scripts":NaN}'
	expect_invalid_json json_strict_infinity '{"status":"ok","scripts":Infinity}'
	expect_invalid_json json_strict_neg_infinity '{"status":"ok","scripts":-Infinity}'
	pass json_strict_parser

	# Text mode markers and diagnostics stay byte-identical.
	run_case "$base/scripts/check_ui_smoke_registry.sh"
	expect_rc text_unchanged 0
	[[ "$out" == 'UI_SMOKE_REGISTRY status=ok scripts=4 registered=1 m0=1 ci=1 allowlisted=1 missing=0 duplicate=0 unregistered=0 stale=0 malformed=0' ]] ||
		fail text_unchanged unexpected-stdout "$out"
	[[ ! -s "$err_file" ]] || fail text_unchanged expected-empty-stderr "$(cat "$err_file")"
	run_case "$missing/scripts/check_ui_smoke_registry.sh"
	expect_rc text_unchanged_error 1
	[[ "$out" == 'UI_SMOKE_REGISTRY status=error scripts=5 registered=1 m0=1 ci=1 allowlisted=1 missing=0 duplicate=0 unregistered=1 stale=0 malformed=0' ]] ||
		fail text_unchanged_error unexpected-stdout "$out"
	[[ "$(cat "$err_file")" == 'UI_SMOKE_REGISTRY error: scripts/smoke_epsilon.sh is not registered in scripts/run_standalone_ui_smokes.sh, the M0 list, CI, or scripts/ui_smoke_registry_allowlist.txt' ]] ||
		fail text_unchanged_error unexpected-stderr "$(cat "$err_file")"
	pass text_unchanged

	if (( JSON )); then
		printf '{"status":"ok","cases":%d}\n' "$cases"
	else
		printf 'UI_SMOKE_REGISTRY_SELFTEST cases=%s status=ok\n' "$cases"
	fi
}

if (( SELF_TEST )); then
	self_test
	exit 0
fi

# --- categories ------------------------------------------------------------

declare -A registry=()
declare -A registry_duplicates=()
declare -A m0=()
declare -A ci=()
declare -A allow=()
declare -A tracked=()

missing=0
duplicate=0
unregistered=0
stale=0
malformed=0
DIAG_CODES=()
DIAG_MESSAGES=()

emit_fatal() {
	local code="$1" message="$2"
	printf 'UI_SMOKE_REGISTRY error: %s\n' "$message" >&2
	if (( JSON )); then
		printf '{"status":"error","code":"%s","message":"%s"}\n' \
			"$(json_escape "$code")" "$(json_escape "$(bounded "$message" 512)")"
	fi
	exit 1
}

diagnostic() {
	local code="$1" message="$2"
	printf 'UI_SMOKE_REGISTRY error: %s\n' "$message" >&2
	DIAG_CODES+=("$code")
	DIAG_MESSAGES+=("$message")
}

if ! registry_raw="$(bash "$ROOT/scripts/run_standalone_ui_smokes.sh" --names 2>&1)"; then
	emit_fatal registry_command_failed "registry command failed: $registry_raw"
fi
if ! m0_raw="$(bash "$ROOT/scripts/m0_smoke_list.sh" --names 2>&1)"; then
	emit_fatal m0_list_failed "M0 list command failed: $m0_raw"
fi
if [[ ! -f "$CI_FILE" ]]; then
	emit_fatal missing_ci "missing $CI_FILE"
fi

# Registry names: unique, existing, executable scripts/smoke_*.sh.
while IFS= read -r name; do
	[[ -n "$name" ]] || continue
	if [[ -n "${registry[$name]:-}" ]]; then
		if [[ -z "${registry_duplicates[$name]:-}" ]]; then
			diagnostic duplicate_registry "duplicate registry entry: $name"
			duplicate=$((duplicate + 1))
			registry_duplicates["$name"]=1
		fi
		continue
	fi
	registry["$name"]=1
	script="$ROOT/scripts/$name.sh"
	if [[ ! -f "$script" ]]; then
		diagnostic missing_script "missing script: scripts/$name.sh"
		missing=$((missing + 1))
	elif [[ ! -x "$script" ]]; then
		diagnostic non_executable_script "script is not executable: scripts/$name.sh"
		missing=$((missing + 1))
	fi
done < <(printf '%s\n' "$registry_raw")

# Canonical M0 list names map to smoke_<name>.sh.
while IFS= read -r stem; do
	[[ -n "$stem" ]] || continue
	m0["smoke_$stem"]=1
done < <(printf '%s\n' "$m0_raw")

# CI-referenced smoke names: only executable command invocations count.
# Strip YAML/shell comments, ignore non-run YAML keys, block scalars, step
# names and argument-only mentions (echo/grep), and expand the multiline
# `for smoke in ...; do bash "./scripts/$smoke.sh"; done` loops used by CI.
ci_smoke_names() {
	awk '
	function strip_comment(s,    i, c, out, in_sq, in_dq, esc, prev) {
		out = ""; in_sq = 0; in_dq = 0; esc = 0
		for (i = 1; i <= length(s); i++) {
			c = substr(s, i, 1)
			if (esc) { out = out c; esc = 0; continue }
			if (c == "\\" && !in_sq) { out = out c; esc = 1; continue }
			if (c == SQ && !in_dq) { in_sq = !in_sq; out = out c; continue }
			if (c == "\"" && !in_sq) { in_dq = !in_dq; out = out c; continue }
			if (c == "#" && !in_sq && !in_dq) {
				prev = (i == 1 ? " " : substr(s, i - 1, 1))
				if (prev ~ /[ \t]/) break
			}
			out = out c
		}
		return out
	}
	function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
	function clean_tok(t,    cit) {
		while (length(t) > 0) {
			cit = substr(t, 1, 1)
			if (cit == "\"" || cit == SQ) t = substr(t, 2)
			else break
		}
		while (length(t) > 0) {
			cit = substr(t, length(t), 1)
			if (cit == "\"" || cit == SQ) t = substr(t, 1, length(t) - 1)
			else break
		}
		return t
	}
	function emit_shell(s,    last) {
		s = trim(s)
		if (s == "") return
		if (pending != "") pending = pending " " s
		else pending = s
		last = substr(pending, length(pending), 1)
		if (last == "\\") {
			pending = substr(pending, 1, length(pending) - 1) " "
			return
		}
		logical = pending
		pending = ""
		process_logical(logical)
	}
	function emit_name(t,    n) {
		t = clean_tok(t)
		if (match(t, /(^|\/)scripts\/smoke_[A-Za-z0-9_]+\.sh$/)) {
			n = t
			sub(/^.*scripts\//, "", n)
			sub(/^smoke_/, "", n)
			sub(/\.sh$/, "", n)
			if (n ~ /^[A-Za-z0-9_]+$/) seen["smoke_" n] = 1
			return 1
		}
		return 0
	}
	function mark_loop_path(t,    idx, tail, d, v, mode, form1, form2, form3, form4) {
		t = clean_tok(t)
		if (t !~ /\.sh$/) return 0
		idx = index(t, "scripts/")
		if (idx == 0) return 0
		tail = substr(t, idx + 8)
		for (d = depth; d >= 1; d--) {
			v = loop_var[d]
			mode = ""
			form1 = "$" v ".sh"
			form2 = "${" v "}.sh"
			form3 = "smoke_$" v ".sh"
			form4 = "smoke_${" v "}.sh"
			if (tail == form1 || tail == form2) mode = "full"
			else if (tail == form3 || tail == form4) mode = "stem"
			if (mode != "") {
				loop_invokes[d] = 1
				if (loop_mode[d] == "") loop_mode[d] = mode
				return 1
			}
		}
		return 0
	}
	function handle_path(t) {
		if (emit_name(t)) return
		mark_loop_path(t)
	}
	function pop_loop(    d, arr, n, i, nm) {
		if (depth < 1) return
		d = depth
		depth--
		if (!loop_invokes[d]) return
		n = split(loop_names[d], arr, /[ \t]+/)
		for (i = 1; i <= n; i++) {
			nm = clean_tok(arr[i])
			gsub(/\\/, "", nm)
			if (nm == "") continue
			if (loop_mode[d] == "stem" && nm !~ /^smoke_/) nm = "smoke_" nm
			if (nm ~ /^smoke_[A-Za-z0-9_]+$/) seen[nm] = 1
		}
	}
	function process_segment(seg,    toks, ntok, i, cmd, j) {
		seg = trim(seg)
		sub(/^;+[ \t]*/, "", seg)
		sub(/^[ \t]*;[ \t]*/, "", seg)
		while (1) {
			if (seg ~ /^(then|do|else|elif|while|until|if|!)[ \t]+/) {
				sub(/^(then|do|else|elif|while|until|if|!)[ \t]+/, "", seg)
				seg = trim(seg)
				continue
			}
			if (seg ~ /^\{[ \t]*/) { sub(/^\{[ \t]*/, "", seg); seg = trim(seg); continue }
			break
		}
		if (seg == "") return
		if (seg ~ /^done([ \t;].*)?$/) {
			sub(/^done[ \t]*;?[ \t]*/, "", seg)
			pop_loop()
			if (seg != "") process_segments(seg)
			return
		}
		seg = trim(seg)
		ntok = split(seg, toks, /[ \t]+/)
		i = 1
		while (i <= ntok && toks[i] ~ /^[A-Za-z_][A-Za-z0-9_]*=/) i++
		if (i > ntok) return
		cmd = clean_tok(toks[i])
		if (cmd == "bash" || cmd == "sh" || cmd == "/bin/bash" || cmd == "/bin/sh" || cmd == "source" || cmd == ".") {
			j = i + 1
			while (j <= ntok && toks[j] ~ /^-/) j++
			if (j <= ntok) handle_path(toks[j])
		} else {
			handle_path(cmd)
		}
	}
	function process_segments(line,    i, c, cur, in_sq, in_dq, esc, nextc) {
		cur = ""; in_sq = 0; in_dq = 0; esc = 0
		for (i = 1; i <= length(line); i++) {
			c = substr(line, i, 1)
			if (esc) { cur = cur c; esc = 0; continue }
			if (c == "\\" && !in_sq) { cur = cur c; esc = 1; continue }
			if (c == SQ && !in_dq) { in_sq = !in_sq; cur = cur c; continue }
			if (c == "\"" && !in_sq) { in_dq = !in_dq; cur = cur c; continue }
			if (!in_sq && !in_dq) {
				if (c == ";" || c == "|" || c == "&") {
					nextc = (i < length(line) ? substr(line, i + 1, 1) : "")
					process_segment(cur)
					cur = ""
					if ((c == "|" || c == "&") && nextc == c) i++
					continue
				}
				if (c == "(" || c == ")") {
					process_segment(cur)
					cur = ""
					continue
				}
			}
			cur = cur c
		}
		process_segment(cur)
	}
	function process_logical(line,    rest, var, names, idx, after) {
		line = trim(line)
		if (line == "") return
		if (line ~ /^for[ \t]+[A-Za-z_][A-Za-z0-9_]*[ \t]+in[ \t]+/) {
			sub(/^for[ \t]+/, "", line)
			var = line
			sub(/[ \t].*$/, "", var)
			rest = line
			sub(/^[^ \t]+[ \t]+in[ \t]+/, "", rest)
			idx = index(rest, ";")
			if (idx > 0) {
				names = substr(rest, 1, idx - 1)
				after = substr(rest, idx + 1)
			} else {
				names = rest
				after = ""
				if (match(names, /[ \t]+do([ \t]|$)/)) {
					after = substr(names, RSTART + 1)
					names = substr(names, 1, RSTART - 1)
				}
			}
			names = trim(names)
			gsub(/\\/, "", names)
			depth++
			loop_var[depth] = var
			loop_names[depth] = names
			loop_invokes[depth] = 0
			loop_mode[depth] = ""
			after = trim(after)
			sub(/^do([ \t]|$)/, "", after)
			after = trim(after)
			if (after != "") process_segments(after)
			return
		}
		process_segments(line)
	}
	function flush_pending() {
		if (pending != "") {
			logical = trim(pending)
			pending = ""
			if (logical != "") process_logical(logical)
		}
	}
	BEGIN { SQ = sprintf("%c", 39); depth = 0; pending = ""; in_run = 0; in_skip = 0 }
	{
		line = $0
		sub(/\r$/, "", line)
		line = strip_comment(line)
		if (line ~ /^[ \t]*$/) next
		match(line, /^[ \t]*/)
		indent = RLENGTH
		trimline = substr(line, indent + 1)
		if (in_run) {
			if (indent > run_indent) {
				emit_shell(trimline)
				next
			} else {
				in_run = 0
				flush_pending()
			}
		}
		if (in_skip) {
			if (indent > skip_indent) next
			else in_skip = 0
		}
		det = trimline
		dash = 0
		if (det ~ /^- /) { det = substr(det, 3); dash = 2 }
		key_indent = indent + dash
		if (det ~ /^run:/) {
			rest = det
			sub(/^run:[ \t]*/, "", rest)
			rest = trim(rest)
			if (rest == "" || rest ~ /^[|>][0-9+-]*$/) {
				in_run = 1
				run_indent = key_indent
				flush_pending()
			} else {
				emit_shell(rest)
			}
			next
		}
		if (det ~ /^[A-Za-z0-9_.-]+:[ \t]*[|>][0-9+-]*$/) {
			in_skip = 1
			skip_indent = key_indent
			next
		}
		if (trimline ~ /^[A-Za-z0-9_.-]+:/ || trimline ~ /^- /) next
		emit_shell(trimline)
	}
	END {
		flush_pending()
		while (depth > 0) pop_loop()
		for (n in seen) print n
	}
	' "$CI_FILE"
}

if ! ci_raw="$(ci_smoke_names | LC_ALL=C sort -u)"; then
	emit_fatal ci_parse_failed "CI smoke command parse failed"
fi
while IFS= read -r name; do
	[[ -n "$name" ]] || continue
	ci["$name"]=1
done <<<"$ci_raw"

# Explicit allowlist: name<TAB>category<TAB>reason.
if [[ ! -f "$ALLOWLIST" ]]; then
	emit_fatal missing_allowlist "missing allowlist: $ALLOWLIST"
fi
line_no=0
while IFS= read -r line || [[ -n "$line" ]]; do
	line_no=$((line_no + 1))
	[[ -z "$line" || "$line" == \#* ]] && continue
	IFS=$'\t' read -r name category reason extra <<<"$line"
	if [[ -z "${name:-}" || -z "${category:-}" || -z "${reason:-}" || -n "${extra:-}" ||
		! "$name" =~ ^smoke_[a-z0-9_]+$ ||
		! "$category" =~ ^(tooling|bench|server|editor|manual-ui)$ ]]; then
		diagnostic malformed_allowlist "malformed allowlist row at line $line_no"
		malformed=$((malformed + 1))
		continue
	fi
	if [[ -n "${allow[$name]:-}" ]]; then
		diagnostic duplicate_allowlist "duplicate allowlist entry at line $line_no: $name"
		malformed=$((malformed + 1))
		continue
	fi
	allow["$name"]=1
done <"$ALLOWLIST"

# Every tracked scripts/smoke_*.sh must be accounted for.
if ! tracked_raw="$(git -C "$ROOT" ls-files --cached -- 'scripts/smoke_*.sh')"; then
	emit_fatal git_failed "git ls-files failed"
fi
scripts_count=0
while IFS= read -r path; do
	[[ -n "$path" ]] || continue
	scripts_count=$((scripts_count + 1))
	base="${path##*/}"
	tracked["${base%.sh}"]=1
done < <(printf '%s\n' "$tracked_raw" | LC_ALL=C sort)

# Allowlist rows must not be stale: script tracked, and not already covered.
while IFS= read -r name; do
	[[ -n "$name" ]] || continue
	if [[ -z "${tracked[$name]:-}" ]]; then
		diagnostic stale_allowlist "stale allowlist entry: $name (scripts/$name.sh is missing or untracked)"
		stale=$((stale + 1))
	elif [[ -n "${registry[$name]:-}" || -n "${m0[$name]:-}" || -n "${ci[$name]:-}" ]]; then
		diagnostic stale_allowlist "stale allowlist entry: $name (already covered by registry, M0, or CI)"
		stale=$((stale + 1))
	fi
done < <(printf '%s\n' "${!allow[@]}" | LC_ALL=C sort)

# Any tracked smoke outside every category is drift.
while IFS= read -r name; do
	[[ -n "$name" ]] || continue
	if [[ -z "${registry[$name]:-}" && -z "${m0[$name]:-}" && -z "${ci[$name]:-}" && -z "${allow[$name]:-}" ]]; then
		diagnostic unregistered_smoke "scripts/$name.sh is not registered in scripts/run_standalone_ui_smokes.sh, the M0 list, CI, or scripts/ui_smoke_registry_allowlist.txt"
		unregistered=$((unregistered + 1))
	fi
done < <(printf '%s\n' "${!tracked[@]}" | LC_ALL=C sort)

ci_count=0
for name in "${!ci[@]}"; do
	if [[ -n "${tracked[$name]:-}" ]]; then
		ci_count=$((ci_count + 1))
	fi
done

summary="scripts=$scripts_count registered=${#registry[@]} m0=${#m0[@]} ci=$ci_count allowlisted=${#allow[@]} missing=$missing duplicate=$duplicate unregistered=$unregistered stale=$stale malformed=$malformed"
if (( missing || duplicate || unregistered || stale || malformed )); then
	if (( JSON )); then
		code="${DIAG_CODES[0]:-registry_drift}"
		message=""
		for detail in "${DIAG_MESSAGES[@]}"; do
			if [[ -n "$message" ]]; then message+="; "; fi
			message+="$detail"
		done
		printf '{"status":"error","code":"%s","message":"%s","scripts":%d,"registered":%d,"m0":%d,"ci":%d,"allowlisted":%d,"missing":%d,"duplicate":%d,"unregistered":%d,"stale":%d,"malformed":%d}\n' \
			"$(json_escape "$code")" \
			"$(json_escape "$(bounded "$message" 512)")" \
			"$scripts_count" "${#registry[@]}" "${#m0[@]}" "$ci_count" "${#allow[@]}" \
			"$missing" "$duplicate" "$unregistered" "$stale" "$malformed"
	else
		printf 'UI_SMOKE_REGISTRY status=error %s\n' "$summary"
	fi
	exit 1
fi
if (( JSON )); then
	printf '{"status":"ok","scripts":%d,"registered":%d,"m0":%d,"ci":%d,"allowlisted":%d,"missing":%d,"duplicate":%d,"unregistered":%d,"stale":%d,"malformed":%d}\n' \
		"$scripts_count" "${#registry[@]}" "${#m0[@]}" "$ci_count" "${#allow[@]}" \
		"$missing" "$duplicate" "$unregistered" "$stale" "$malformed"
else
	printf 'UI_SMOKE_REGISTRY status=ok %s\n' "$summary"
fi
