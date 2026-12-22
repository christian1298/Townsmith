#!/usr/bin/env bash
# Generate a throwaway TLS certificate/key pair for the local rustls listener.
#
#   ./scripts/gen_dev_tls.sh                     # ./tls-dev, 30 days
#   ./scripts/gen_dev_tls.sh --out /tmp/tls --days 7
#   ./scripts/gen_dev_tls.sh --json              # one compact JSON object
#   ./scripts/gen_dev_tls.sh --self-test         # verify the generator in a temp dir
#
# The pair is an ECDSA P-256 self-signed certificate for `localhost` with
# subjectAltName `DNS:localhost,IP:127.0.0.1`. It is a development convenience
# only: it is not a CA, it is not trusted by any client, and it must not be
# used for a public listener (see docs/83 and docs/88).
#
# Output files (modes):
#   <out>/cert.pem  0644
#   <out>/key.pem   0600
#
# Markers (stdout, one line):
#   DEV_TLS status=ok cert=<abs> key=<abs> days=<n> san=localhost,127.0.0.1
#   DEV_TLS_SELF_TEST status=ok
#
# --json contract (one compact object on stdout, no timestamps, key material,
# or absolute paths):
#   {"status":"ok","out":"tls-dev","cert":"cert.pem","key":"key.pem","days":30,"san":"localhost,127.0.0.1"}
#   `out` is the output directory base name; cert/key are file names inside it.
#   Failures print {"status":"error","code":"...","message":"..."} on stdout,
#   keep a bounded diagnostic on stderr, and keep the text-mode exit code.
#   Arguments are strict: duplicate flags, --json=VALUE, unknown flags, and
#   stray positionals exit 2.
#
# Exit codes: 0 success, 1 generation/overwrite failure, 2 usage error or
# missing `openssl`.
set -euo pipefail

readonly SAN="localhost,127.0.0.1"
readonly DEFAULT_DAYS=30
readonly MAX_DAYS=365
DEFAULT_OUT="./tls-dev"

SCRIPT_PATH="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"

OUT_DIR="$DEFAULT_OUT"
DAYS="$DEFAULT_DAYS"
FORCE=0
QUIET=0
SELF_TEST=0
JSON=0
JSON_HINT=0
OUT_SET=0
DAYS_SET=0
OUT_ABS=""

usage() {
	cat >&2 <<'EOF'
usage: gen_dev_tls.sh [--out DIR] [--days N] [--force] [--quiet] [--json]
       gen_dev_tls.sh --self-test

Generate a self-signed ECDSA P-256 development certificate for localhost.

  --out DIR   output directory (default ./tls-dev)
  --days N    certificate lifetime in days, clamped to 1..365 (default 30)
  --force     overwrite an existing cert.pem/key.pem pair
  --quiet     suppress the DEV_TLS status line (JSON still prints with --json)
  --json      print one compact JSON object instead of the DEV_TLS status line
  --self-test generate into a temporary directory, verify subject, SAN and
              key match, exercise the JSON paths, print
              DEV_TLS_SELF_TEST status=ok, then clean up
EOF
}

# Collapse a diagnostic into one line and bound it.
bound_text() {
	local text="$1" limit="${2:-512}"
	text="${text//$'\n'/ }"
	text="${text//$'\r'/ }"
	text="${text//$'\t'/ }"
	while [[ "$text" == *"  "* ]]; do text="${text//  / }"; done
	if (( ${#text} > limit )); then
		printf '%s...' "${text:0:limit-3}"
	else
		printf '%s' "$text"
	fi
}

json_escape() {
	local value="$1"
	value="$(printf '%s' "$value" | tr -d '\000-\010\013\014\016-\037\177')"
	value="${value//\\/\\\\}"
	value="${value//\"/\\\"}"
	value="${value//$'\n'/\\n}"
	value="${value//$'\r'/\\r}"
	value="${value//$'\t'/\\t}"
	printf '%s' "$value"
}

# One-line, bounded, path-free detail for a JSON error object.
sanitize_detail() {
	local text="$1" max="${2:-512}" root
	text="${text//$'\n'/ }"
	text="${text//$'\r'/ }"
	text="${text//$'\t'/ }"
	for root in "$OUT_ABS" "$PWD" "${TMPDIR:-/tmp}" "${HOME:-}"; do
		[[ -n "$root" && "$root" != "/" ]] || continue
		text="${text//"$root"/.}"
	done
	text="$(printf '%s' "$text" | sed -E 's#(^|[^[:alnum:]_.~-])/[^[:space:]]*#\1<path>#g')"
	bound_text "$text" "$max"
}

emit_error_json() {
	local code="$1" message="$2"
	printf '{"status":"error","code":"%s","message":"%s"}\n' \
		"$(json_escape "$code")" "$(json_escape "$(sanitize_detail "$message")")"
}

die_usage() {
	if ((JSON_HINT)); then
		emit_error_json "invalid_arguments" "$1"
		printf 'gen_dev_tls: %s\n' "$(bound_text "$1")" >&2
	else
		printf 'DEV_TLS status=error code=usage error=%s\n' "$1" >&2
		usage
	fi
	exit 2
}

require_openssl() {
	if ! command -v openssl >/dev/null 2>&1; then
		if ((JSON)); then
			emit_error_json "openssl_missing" "openssl is required but was not found on PATH"
		fi
		printf 'DEV_TLS status=error code=openssl_missing error=openssl is required but was not found on PATH\n' >&2
		exit 2
	fi
}

# Print the clamped day count for a validated decimal string.
clamp_days() {
	local days="$1"
	days=$((10#$days))
	if ((days < 1)); then
		days=1
	elif ((days > MAX_DAYS)); then
		days=$MAX_DAYS
	fi
	printf '%s' "$days"
}

# Report a generation failure. Text mode keeps the historical DEV_TLS marker;
# JSON mode emits the error object and a bounded stderr diagnostic.
generate_error() {
	local code="$1" text="$2" json_message="${3:-}"
	if ((JSON)); then
		[[ -n "$json_message" ]] || json_message="$(sanitize_detail "$text")"
		emit_error_json "$code" "$json_message"
		printf 'gen_dev_tls: %s\n' "$(bound_text "$json_message")" >&2
	else
		printf 'DEV_TLS status=error code=%s error=%s\n' "$code" "$text" >&2
	fi
}

# generate <out-dir> <days> [force]
# Writes cert.pem/key.pem; failures are reported here and return 1.
generate_pair() {
	local out="$1"
	local days="$2"
	local force="$3"
	local cert="$out/cert.pem"
	local key="$out/key.pem"
	local stderr_log

	mkdir -p "$out"

	if [[ "$force" != "1" ]]; then
		local existing=()
		[[ -e "$cert" ]] && existing+=("$cert")
		[[ -e "$key" ]] && existing+=("$key")
		if [[ ${#existing[@]} -gt 0 ]]; then
			local rel_existing=() path
			for path in "${existing[@]}"; do
				rel_existing+=("${path#"$out"/}")
			done
			generate_error "exists" "${existing[*]} already exists (use --force to overwrite)" \
				"${rel_existing[*]} already exists in $(basename -- "$out") (use --force to overwrite)"
			return 1
		fi
	fi

	if ! stderr_log=$(
		openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 \
			-nodes -days "$days" -subj "/CN=localhost" \
			-addext "subjectAltName=DNS:localhost,IP:127.0.0.1" \
			-keyout "$key" -out "$cert" 2>&1 >/dev/null
	); then
		rm -f -- "$cert" "$key" 2>/dev/null || true
		generate_error "openssl_failed" "$stderr_log"
		return 1
	fi

	if ! chmod 600 "$key" || ! chmod 644 "$cert"; then
		generate_error "chmod_failed" "cannot set the key/certificate file modes"
		return 1
	fi
}

# verify_pair <cert> <key> [check-mode]: subject, SAN, key match, and key mode.
# `check-mode` is 1 only when the filesystem honors permissions; some mounts
# (NTFS/FAT, container overlays) report 0777 for every file and would otherwise
# fail a valid pair.
verify_pair() {
	local cert="$1"
	local key="$2"
	local check_mode="${3:-0}"
	local subject san cert_pub key_pub mode

	if [[ ! -s "$cert" || ! -s "$key" ]]; then
		printf 'verify: cert or key is missing or empty\n' >&2
		return 1
	fi

	subject=$(openssl x509 -in "$cert" -noout -subject)
	if ! printf '%s' "$subject" | grep -Eq 'CN[[:space:]]*=[[:space:]]*localhost'; then
		printf 'verify: unexpected subject: %s\n' "$subject" >&2
		return 1
	fi

	san=$(openssl x509 -in "$cert" -noout -ext subjectAltName)
	if ! printf '%s' "$san" | grep -q 'DNS:localhost'; then
		printf 'verify: SAN missing DNS:localhost: %s\n' "$san" >&2
		return 1
	fi
	if ! printf '%s' "$san" | grep -Eq 'IP Address:127\.0\.0\.1'; then
		printf 'verify: SAN missing IP:127.0.0.1: %s\n' "$san" >&2
		return 1
	fi

	cert_pub=$(openssl x509 -in "$cert" -noout -pubkey | openssl pkey -pubin -outform DER | openssl dgst -sha256)
	key_pub=$(openssl pkey -in "$key" -pubout -outform DER | openssl dgst -sha256)
	if [[ "$cert_pub" != "$key_pub" ]]; then
		printf 'verify: certificate public key does not match the private key\n' >&2
		return 1
	fi

	if [[ "$check_mode" == "1" ]]; then
		mode=$(stat -c '%a' "$key" 2>/dev/null || stat -f '%Lp' "$key")
		if [[ "$mode" != "600" ]]; then
			printf 'verify: key mode is %s, expected 600\n' "$mode" >&2
			return 1
		fi
	fi
}

# Print 1 when the directory's filesystem keeps POSIX modes, else 0.
supports_modes() {
	local probe mode
	probe=$(mktemp "${1}/.mode-probe.XXXXXX")
	chmod 600 "$probe"
	mode=$(stat -c '%a' "$probe" 2>/dev/null || stat -f '%Lp' "$probe")
	rm -f -- "$probe"
	[[ "$mode" == "600" ]] && printf '1' || printf '0'
}

# --- JSON self-test ---------------------------------------------------------

json_selftest_fail() {
	local name="$1" reason="$2" log="${3:-}"
	printf 'DEV_TLS_JSON_SELFTEST case=%s status=fail reason=%s\n' "$name" "$reason" >&2
	if [[ -n "$log" && -f "$log" ]]; then
		sed 's/^/  /' "$log" >&2
	fi
	exit 1
}

# run_json_script <out-file> <err-file> <...args>; leaves the exit code in JSON_RC.
run_json_script() {
	local out="$1" err="$2"
	shift 2
	JSON_RC=0
	bash "$SCRIPT_PATH" "$@" >"$out" 2>"$err" || JSON_RC=$?
}

one_json_line() {
	local name="$1" file="$2"
	[[ "$(wc -l <"$file" | tr -d ' ')" == "1" ]] || json_selftest_fail "$name" "expected-one-line" "$file"
	[[ "$(cat "$file")" == \{*\} ]] || json_selftest_fail "$name" "expected-json-object" "$file"
}

expect_json_success() {
	local name="$1" dir="$2" expected="$3"
	local out="$JSON_TMP/$name.out" err="$JSON_TMP/$name.err" line
	run_json_script "$out" "$err" --json --out "$dir"
	((JSON_RC == 0)) || json_selftest_fail "$name" "expected-exit-0-got-$JSON_RC" "$out"
	[[ ! -s "$err" ]] || json_selftest_fail "$name" "unexpected-stderr" "$err"
	one_json_line "$name" "$out"
	line="$(cat "$out")"
	[[ "$line" == "$expected" ]] || json_selftest_fail "$name" "unexpected-json" "$out"
	[[ "$line" != *"$JSON_TMP"* ]] || json_selftest_fail "$name" "absolute-path-leaked" "$out"
	[[ "$line" != *"PRIVATE KEY"* ]] || json_selftest_fail "$name" "key-material-leaked" "$out"
}

expect_json_cli_error() {
	local name="$1"
	shift
	local out="$JSON_TMP/cli_$name.out" err="$JSON_TMP/cli_$name.err" line
	run_json_script "$out" "$err" "$@"
	((JSON_RC == 2)) || json_selftest_fail "$name" "expected-exit-2-got-$JSON_RC" "$out"
	[[ -s "$err" ]] || json_selftest_fail "$name" "expected-stderr" "$out"
	(( $(wc -c <"$err") <= 1024 )) || json_selftest_fail "$name" "stderr-not-bounded" "$err"
	one_json_line "$name" "$out"
	line="$(cat "$out")"
	[[ "$line" == '{"status":"error","code":"invalid_arguments","message":'* ]] || \
		json_selftest_fail "$name" "unexpected-error-object" "$out"
	[[ "$line" != *"$JSON_TMP"* ]] || json_selftest_fail "$name" "absolute-path-leaked" "$out"
}

# Silent on success so `--self-test` text output stays byte-identical.
run_json_self_test() {
	local base="$1/json" dir line first second bad idx=0
	JSON_TMP="$base"
	mkdir -p "$base/tls"
	dir="$base/tls"

	expect_json_success success "$dir" \
		'{"status":"ok","out":"tls","cert":"cert.pem","key":"key.pem","days":30,"san":"localhost,127.0.0.1"}'

	# --force regenerates the pair and must emit the same deterministic object.
	first="$(cat "$JSON_TMP/success.out")"
	run_json_script "$JSON_TMP/force.out" "$JSON_TMP/force.err" --json --force --out "$dir"
	((JSON_RC == 0)) || json_selftest_fail force "expected-exit-0-got-$JSON_RC" "$JSON_TMP/force.out"
	[[ ! -s "$JSON_TMP/force.err" ]] || json_selftest_fail force "unexpected-stderr" "$JSON_TMP/force.err"
	second="$(cat "$JSON_TMP/force.out")"
	[[ "$first" == "$second" ]] || json_selftest_fail force "output-changed" "$JSON_TMP/force.out"

	# --quiet only suppresses the text marker; JSON still prints.
	run_json_script "$JSON_TMP/quiet.out" "$JSON_TMP/quiet.err" --json --quiet --force --out "$dir"
	((JSON_RC == 0)) || json_selftest_fail quiet "expected-exit-0-got-$JSON_RC" "$JSON_TMP/quiet.out"
	[[ "$(cat "$JSON_TMP/quiet.out")" == "$first" ]] || json_selftest_fail quiet "unexpected-json" "$JSON_TMP/quiet.out"

	# Existing pair without --force: one error object, exit 1, bounded stderr.
	run_json_script "$JSON_TMP/exists.out" "$JSON_TMP/exists.err" --json --out "$dir"
	((JSON_RC == 1)) || json_selftest_fail exists "expected-exit-1-got-$JSON_RC" "$JSON_TMP/exists.out"
	[[ -s "$JSON_TMP/exists.err" ]] || json_selftest_fail exists "expected-stderr" "$JSON_TMP/exists.out"
	(( $(wc -c <"$JSON_TMP/exists.err") <= 1024 )) || json_selftest_fail exists "stderr-not-bounded" "$JSON_TMP/exists.err"
	one_json_line exists "$JSON_TMP/exists.out"
	line="$(cat "$JSON_TMP/exists.out")"
	[[ "$line" == '{"status":"error","code":"exists","message":"cert.pem key.pem already exists in tls (use --force to overwrite)"}' ]] || \
		json_selftest_fail exists "unexpected-error-object" "$JSON_TMP/exists.out"
	[[ "$line" != *"$JSON_TMP"* ]] || json_selftest_fail exists "absolute-path-leaked" "$JSON_TMP/exists.out"

	# A failed output-directory creation still emits one bounded error object.
	: >"$JSON_TMP/not-a-dir"
	run_json_script "$JSON_TMP/outdir.out" "$JSON_TMP/outdir.err" \
		--json --out "$JSON_TMP/not-a-dir/child"
	((JSON_RC == 1)) || json_selftest_fail outdir "expected-exit-1-got-$JSON_RC" "$JSON_TMP/outdir.out"
	one_json_line outdir "$JSON_TMP/outdir.out"
	[[ "$(cat "$JSON_TMP/outdir.out")" == '{"status":"error","code":"out_dir","message":'* ]] || \
		json_selftest_fail outdir "unexpected-error-object" "$JSON_TMP/outdir.out"

	# Absolute paths are hidden even when a locale quote precedes them.
	line="$(sanitize_detail "mkdir: cannot create directory ‘/proc/townsmith-nope’: No such file or directory")"
	[[ "$line" != *"/proc/townsmith-nope"* ]] || json_selftest_fail sanitize "absolute-path-leaked"
	[[ "$line" == *"<path>"* ]] || json_selftest_fail sanitize "expected-path-placeholder"

	# Strict arguments: exit 2, one JSON error line, bounded stderr.
	for bad in \
		"--json --json" \
		"--json=1" \
		"--json --bogus" \
		"--json stray" \
		"--json --self-test" \
		"--json --out" \
		"--json --days nope" \
		"--json --out a --out b" \
		"--json --force --force"; do
		idx=$((idx + 1))
		# shellcheck disable=SC2086 # deliberate word splitting of the case
		expect_json_cli_error "args_$idx" $bad
	done
}

run_self_test() {
	require_openssl

	local tmp dir check_mode
	tmp=$(mktemp -d "${TMPDIR:-/tmp}/townsmith-dev-tls.XXXXXX")
	# shellcheck disable=SC2064 # expand $tmp now: it is cleaned up by the trap
	trap "rm -rf -- '$tmp'" EXIT

	dir="$tmp/tls"
	if ! generate_pair "$dir" "$DEFAULT_DAYS" 0; then
		printf 'DEV_TLS_SELF_TEST status=error phase=generate\n' >&2
		return 1
	fi
	check_mode=$(supports_modes "$dir")
	if ! verify_pair "$dir/cert.pem" "$dir/key.pem" "$check_mode"; then
		printf 'DEV_TLS_SELF_TEST status=error phase=verify\n' >&2
		return 1
	fi
	# The generator must refuse a second run without --force.
	if generate_pair "$dir" "$DEFAULT_DAYS" 0 2>/dev/null; then
		printf 'DEV_TLS_SELF_TEST status=error phase=overwrite_guard\n' >&2
		return 1
	fi

	# Clamping is pure arithmetic and must not need a certificate.
	if [[ "$(clamp_days 0)" != "1" || "$(clamp_days 999)" != "$MAX_DAYS" || "$(clamp_days 30)" != "30" ]]; then
		printf 'DEV_TLS_SELF_TEST status=error phase=clamp\n' >&2
		return 1
	fi

	run_json_self_test "$tmp"

	printf 'DEV_TLS_SELF_TEST status=ok\n'
}

main() {
	local arg scan
	for scan in "$@"; do
		case "$scan" in
		--json | --json=*) JSON_HINT=1 ;;
		esac
	done

	while (($# > 0)); do
		arg="$1"
		case "$arg" in
		--out)
			((OUT_SET == 0)) || die_usage "duplicate argument: --out"
			(($# >= 2)) || die_usage "--out requires a directory"
			[[ "$2" != --* ]] || die_usage "--out requires a directory"
			OUT_DIR="$2"
			OUT_SET=1
			shift 2
			;;
		--out=*)
			((OUT_SET == 0)) || die_usage "duplicate argument: --out"
			OUT_DIR="${arg#--out=}"
			[[ -n "$OUT_DIR" ]] || die_usage "--out must not be empty"
			OUT_SET=1
			shift
			;;
		--days)
			((DAYS_SET == 0)) || die_usage "duplicate argument: --days"
			(($# >= 2)) || die_usage "--days requires a number"
			[[ "$2" =~ ^[0-9]+$ ]] || die_usage "--days must be a whole number"
			DAYS=$(clamp_days "$2")
			DAYS_SET=1
			shift 2
			;;
		--days=*)
			((DAYS_SET == 0)) || die_usage "duplicate argument: --days"
			[[ "${arg#--days=}" =~ ^[0-9]+$ ]] || die_usage "--days must be a whole number"
			DAYS=$(clamp_days "${arg#--days=}")
			DAYS_SET=1
			shift
			;;
		--force)
			((FORCE == 0)) || die_usage "duplicate argument: --force"
			FORCE=1
			shift
			;;
		--quiet | -q)
			((QUIET == 0)) || die_usage "duplicate argument: --quiet"
			QUIET=1
			shift
			;;
		--self-test)
			((SELF_TEST == 0)) || die_usage "duplicate argument: --self-test"
			SELF_TEST=1
			shift
			;;
		--json)
			((JSON == 0)) || die_usage "duplicate argument: --json"
			JSON=1
			shift
			;;
		--json=*)
			die_usage "--json does not take a value: $arg"
			;;
		-h | --help)
			usage
			exit 0
			;;
		*)
			die_usage "unknown argument \`$arg\`"
			;;
		esac
	done

	if [[ "$SELF_TEST" == "1" ]]; then
		if ((JSON)); then
			die_usage "invalid combination: --self-test and --json"
		fi
		run_self_test
		return
	fi

	require_openssl

	if [[ -z "$OUT_DIR" ]]; then
		die_usage "--out must not be empty"
	fi

	if ((JSON)); then
		local mkdir_err=""
		if ! mkdir_err=$(mkdir -p "$OUT_DIR" 2>&1); then
			emit_error_json "out_dir" "cannot create output directory: $mkdir_err"
			printf 'gen_dev_tls: cannot create output directory\n' >&2
			exit 1
		fi
	else
		mkdir -p "$OUT_DIR"
	fi

	if ! OUT_ABS=$(cd "$OUT_DIR" && pwd); then
		if ((JSON)); then
			emit_error_json "out_dir" "cannot resolve output directory"
			printf 'gen_dev_tls: cannot resolve output directory\n' >&2
		else
			printf 'DEV_TLS status=error code=out_dir error=cannot resolve %s\n' "$OUT_DIR" >&2
		fi
		exit 1
	fi

	generate_pair "$OUT_ABS" "$DAYS" "$FORCE"

	if ((JSON)); then
		printf '{"status":"ok","out":"%s","cert":"cert.pem","key":"key.pem","days":%s,"san":"%s"}\n' \
			"$(json_escape "$(basename -- "$OUT_ABS")")" "$DAYS" "$(json_escape "$SAN")"
	elif [[ "$QUIET" != "1" ]]; then
		printf 'DEV_TLS status=ok cert=%s key=%s days=%s san=%s\n' \
			"$OUT_ABS/cert.pem" "$OUT_ABS/key.pem" "$DAYS" "$SAN"
	fi
}

main "$@"
