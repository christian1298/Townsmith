#!/usr/bin/env bash
# Generate a throwaway TLS certificate/key pair for the local rustls listener.
#
#   ./scripts/gen_dev_tls.sh                     # ./tls-dev, 30 days
#   ./scripts/gen_dev_tls.sh --out /tmp/tls --days 7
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
# Exit codes: 0 success, 1 generation/overwrite failure, 2 usage error or
# missing `openssl`.
set -euo pipefail

readonly SAN="localhost,127.0.0.1"
readonly DEFAULT_DAYS=30
readonly MAX_DAYS=365
DEFAULT_OUT="./tls-dev"

OUT_DIR="$DEFAULT_OUT"
DAYS="$DEFAULT_DAYS"
FORCE=0
QUIET=0
SELF_TEST=0

usage() {
	cat >&2 <<'EOF'
usage: gen_dev_tls.sh [--out DIR] [--days N] [--force] [--quiet]
       gen_dev_tls.sh --self-test

Generate a self-signed ECDSA P-256 development certificate for localhost.

  --out DIR   output directory (default ./tls-dev)
  --days N    certificate lifetime in days, clamped to 1..365 (default 30)
  --force     overwrite an existing cert.pem/key.pem pair
  --quiet     suppress the DEV_TLS status line
  --self-test generate into a temporary directory, verify subject, SAN and
              key match, print DEV_TLS_SELF_TEST status=ok, then clean up
EOF
}

die_usage() {
	printf 'DEV_TLS status=error code=usage error=%s\n' "$1" >&2
	usage
	exit 2
}

require_openssl() {
	if ! command -v openssl >/dev/null 2>&1; then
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

# generate <out-dir> <days> [force]
# Writes cert.pem/key.pem and echoes nothing; failures are reported by the caller.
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
			printf 'DEV_TLS status=error code=exists error=%s already exists (use --force to overwrite)\n' \
				"${existing[*]}" >&2
			return 1
		fi
	fi

	if ! stderr_log=$(
		openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 \
			-nodes -days "$days" -subj "/CN=localhost" \
			-addext "subjectAltName=DNS:localhost,IP:127.0.0.1" \
			-keyout "$key" -out "$cert" 2>&1 >/dev/null
	); then
		rm -f -- "$cert" "$key"
		printf 'DEV_TLS status=error code=openssl_failed error=%s\n' "$stderr_log" >&2
		return 1
	fi

	chmod 600 "$key"
	chmod 644 "$cert"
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

	printf 'DEV_TLS_SELF_TEST status=ok\n'
}

main() {
	local arg
	while (($# > 0)); do
		arg="$1"
		case "$arg" in
		--out)
			(($# >= 2)) || die_usage "--out requires a directory"
			OUT_DIR="$2"
			shift 2
			;;
		--out=*)
			OUT_DIR="${arg#--out=}"
			shift
			;;
		--days)
			(($# >= 2)) || die_usage "--days requires a number"
			[[ "$2" =~ ^[0-9]+$ ]] || die_usage "--days must be a whole number"
			DAYS=$(clamp_days "$2")
			shift 2
			;;
		--days=*)
			[[ "${arg#--days=}" =~ ^[0-9]+$ ]] || die_usage "--days must be a whole number"
			DAYS=$(clamp_days "${arg#--days=}")
			shift
			;;
		--force)
			FORCE=1
			shift
			;;
		--quiet | -q)
			QUIET=1
			shift
			;;
		--self-test)
			SELF_TEST=1
			shift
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
		run_self_test
		return
	fi

	require_openssl

	if [[ -z "$OUT_DIR" ]]; then
		die_usage "--out must not be empty"
	fi
	mkdir -p "$OUT_DIR"
	if ! OUT_ABS=$(cd "$OUT_DIR" && pwd); then
		printf 'DEV_TLS status=error code=out_dir error=cannot resolve %s\n' "$OUT_DIR" >&2
		exit 1
	fi

	generate_pair "$OUT_ABS" "$DAYS" "$FORCE"

	if [[ "$QUIET" != "1" ]]; then
		printf 'DEV_TLS status=ok cert=%s key=%s days=%s san=%s\n' \
			"$OUT_ABS/cert.pem" "$OUT_ABS/key.pem" "$DAYS" "$SAN"
	fi
}

main "$@"
