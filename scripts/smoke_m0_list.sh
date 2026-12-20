#!/usr/bin/env bash
# Drift guard for the canonical M0 smoke list (Q-133, docs/94 §9).
#
# M0 smoke scripts carry a `# m0-smoke` header marker. This guard requires:
#   - every marked `scripts/smoke_*.sh` appears in scripts/m0_smoke_list.sh
#   - every listed entry exists, is tracked, is git mode 100755, and is marked
# It prints one summary line on stdout and exits non-zero on drift:
#
#   M0_LIST status=ok entries=17 missing=0 stale=0
#
# Usage:
#   ./scripts/smoke_m0_list.sh              # text marker (default)
#   ./scripts/smoke_m0_list.sh --json       # deterministic compact JSON
#   ./scripts/smoke_m0_list.sh --self-test  # deterministic fixture checks
#
# With --json the success object is
#   {"status":"ok","entries":N,"missing":0,"stale":0}
# and failures emit a bounded error object with stable key order:
#   {"status":"error","error":"drift","code":"drift","entries":N,"missing":M,"stale":S}
#   {"status":"error","error":"list_error","code":"list_command_failed","entries":0,"missing":0,"stale":0}
#   {"status":"error","error":"invalid_argument","code":"<code>","entries":0,"missing":0,"stale":0}
# Exit codes: 0 ok, 1 drift/list error, 2 invalid arguments.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LIST_SCRIPT="$ROOT/scripts/m0_smoke_list.sh"

json=0
self_test=0
json_hint=0
for arg in "$@"; do
	case "$arg" in
		--json|--json=*) json_hint=1 ;;
	esac
done

emit_error_json() {
	local error="$1"
	local code="$2"
	local entries="${3:-0}"
	local missing="${4:-0}"
	local stale="${5:-0}"
	printf '{"status":"error","error":"%s","code":"%s","entries":%d,"missing":%d,"stale":%d}\n' \
		"$error" "$code" "$entries" "$missing" "$stale"
}

parse_error() {
	local code="$1"
	local message="$2"
	printf 'smoke_m0_list.sh: %s\n' "$message" >&2
	if (( json_hint )); then
		emit_error_json "invalid_argument" "$code" 0 0 0
	fi
	exit 2
}

for arg in "$@"; do
	case "$arg" in
		--json)
			if (( json )); then
				parse_error duplicate_json "duplicate argument: --json"
			fi
			json=1
			;;
		--self-test)
			if (( self_test )); then
				parse_error duplicate_self_test "duplicate argument: --self-test"
			fi
			self_test=1
			;;
		--json=*)
			parse_error invalid_json_value "invalid argument: $arg"
			;;
		--*)
			parse_error unknown_option "unknown argument: $arg"
			;;
		*)
			parse_error unexpected_positional "unexpected argument: $arg"
			;;
	esac
done

run_self_test() {
	local tmp
	tmp="$(mktemp -d "${TMPDIR:-/tmp}/townsmith-m0-list.XXXXXX")"
	SELF_TEST_TMP="$tmp"
	trap 'rm -rf "${SELF_TEST_TMP:-}"' EXIT

	local base="$tmp/base"
	mkdir -p "$base/scripts"
	cp "${BASH_SOURCE[0]}" "$base/scripts/smoke_m0_list.sh"
	chmod 755 "$base/scripts/smoke_m0_list.sh"
	cat >"$base/scripts/m0_smoke_list.sh" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
case "${1:-}" in
	--marker) printf '%s%s\n' '# m0-' 'smoke' ;;
	--names) printf 'alpha\nbeta\n' ;;
	*) exit 2 ;;
esac
SH
	local name
	for name in alpha beta; do
		{
			printf '%s\n' '#!/usr/bin/env bash'
			printf '%s%s\n' '# m0-' 'smoke'
			printf '%s\n' 'exit 0'
		} >"$base/scripts/smoke_$name.sh"
		chmod 755 "$base/scripts/smoke_$name.sh"
	done
	git -C "$base" init -q
	git -C "$base" add scripts/m0_smoke_list.sh scripts/smoke_alpha.sh scripts/smoke_beta.sh

	local checks=0
	local err_file="$tmp/stderr"
	RUN_OUT=""
	RUN_RC=0

	run_script() {
		RUN_RC=0
		set +e
		RUN_OUT="$("$@" 2>"$err_file")"
		RUN_RC=$?
		set -e
	}

	expect() {
		local label="$1"
		local want_rc="$2"
		local want_out="$3"
		checks=$((checks + 1))
		if [[ "$RUN_RC" != "$want_rc" || "$RUN_OUT" != "$want_out" ]]; then
			printf 'M0_LIST_SELF_TEST status=error check=%s rc=%s want_rc=%s out=%s want=%s\n' \
				"$label" "$RUN_RC" "$want_rc" "$RUN_OUT" "$want_out" >&2
			exit 1
		fi
	}

	# Default marker and JSON success paths are byte-for-byte pinned.
	run_script bash "$base/scripts/smoke_m0_list.sh"
	expect default_ok 0 "M0_LIST status=ok entries=2 missing=0 stale=0"
	run_script bash "$base/scripts/smoke_m0_list.sh" --json
	expect json_ok 0 '{"status":"ok","entries":2,"missing":0,"stale":0}'

	# Strict CLI parsing rejects malformed arguments with exit 2.
	run_script bash "$base/scripts/smoke_m0_list.sh" --bogus
	expect unknown_option 2 ""
	run_script bash "$base/scripts/smoke_m0_list.sh" extra
	expect unexpected_positional 2 ""
	run_script bash "$base/scripts/smoke_m0_list.sh" --json=1
	expect invalid_json_value 2 '{"status":"error","error":"invalid_argument","code":"invalid_json_value","entries":0,"missing":0,"stale":0}'
	run_script bash "$base/scripts/smoke_m0_list.sh" --json --json
	expect duplicate_json 2 '{"status":"error","error":"invalid_argument","code":"duplicate_json","entries":0,"missing":0,"stale":0}'
	run_script bash "$base/scripts/smoke_m0_list.sh" --bogus --json
	expect unknown_option_json 2 '{"status":"error","error":"invalid_argument","code":"unknown_option","entries":0,"missing":0,"stale":0}'
	run_script bash "$base/scripts/smoke_m0_list.sh" --json extra
	expect positional_json 2 '{"status":"error","error":"invalid_argument","code":"unexpected_positional","entries":0,"missing":0,"stale":0}'

	# Marked smoke missing from the canonical list (missing drift).
	cp -a "$base" "$tmp/missing"
	{
		printf '%s\n' '#!/usr/bin/env bash'
		printf '%s%s\n' '# m0-' 'smoke'
		printf '%s\n' 'exit 0'
	} >"$tmp/missing/scripts/smoke_gamma.sh"
	chmod 755 "$tmp/missing/scripts/smoke_gamma.sh"
	run_script bash "$tmp/missing/scripts/smoke_m0_list.sh" --json
	expect missing_json 1 '{"status":"error","error":"drift","code":"drift","entries":2,"missing":1,"stale":0}'
	run_script bash "$tmp/missing/scripts/smoke_m0_list.sh"
	expect missing_default 1 "M0_LIST status=error entries=2 missing=1 stale=0"

	# Listed smoke absent from the working tree (stale drift).
	cp -a "$base" "$tmp/stale"
	rm "$tmp/stale/scripts/smoke_beta.sh"
	run_script bash "$tmp/stale/scripts/smoke_m0_list.sh" --json
	expect stale_json 1 '{"status":"error","error":"drift","code":"drift","entries":2,"missing":0,"stale":1}'
	run_script bash "$tmp/stale/scripts/smoke_m0_list.sh"
	expect stale_default 1 "M0_LIST status=error entries=2 missing=0 stale=1"

	# Canonical list command failure is reported as a bounded list error.
	cp -a "$base" "$tmp/broken"
	printf '%s\n' '#!/usr/bin/env bash' 'exit 1' >"$tmp/broken/scripts/m0_smoke_list.sh"
	run_script bash "$tmp/broken/scripts/smoke_m0_list.sh" --json
	expect list_error_json 1 '{"status":"error","error":"list_error","code":"list_command_failed","entries":0,"missing":0,"stale":0}'
	run_script bash "$tmp/broken/scripts/smoke_m0_list.sh"
	expect list_error_default 1 ""

	if (( json )); then
		printf '{"status":"ok","checks":%d}\n' "$checks"
	else
		printf 'M0_LIST_SELF_TEST status=ok checks=%d\n' "$checks"
	fi
}

if (( self_test )); then
	run_self_test
	exit 0
fi

if ! marker="$(bash "$LIST_SCRIPT" --marker)"; then
	if (( json )); then
		emit_error_json "list_error" "list_command_failed" 0 0 0
	else
		echo "M0_LIST status=error entries=0 missing=0 stale=0" >&2
	fi
	exit 1
fi

# Enumerate without validation so a broken list entry is reported as stale
# rather than stopping at the list script's first failure.
if ! list_names="$(bash "$LIST_SCRIPT" --names --no-validate)"; then
	if (( json )); then
		emit_error_json "list_error" "list_command_failed" 0 0 0
	else
		echo "M0_LIST status=error entries=0 missing=0 stale=0" >&2
	fi
	exit 1
fi
mapfile -t names <<<"$list_names"

declare -A listed=()
for name in "${names[@]}"; do
	listed["$name"]=1
done
entries="${#names[@]}"

missing=0
stale=0

# A marked smoke that is not in the list means the list is missing an entry.
while IFS= read -r script; do
	[[ -n "$script" ]] || continue
	if head -n 5 "$ROOT/$script" | grep -qxF "$marker"; then
		name="${script#scripts/smoke_}"
		name="${name%.sh}"
		if [[ -z "${listed[$name]:-}" ]]; then
			echo "M0_LIST error: $script has '$marker' but is missing from scripts/m0_smoke_list.sh" >&2
			missing=$((missing + 1))
		fi
	fi
done < <(find "$ROOT/scripts" -maxdepth 1 -type f -name 'smoke_*.sh' -printf '%P\n' | sed 's#^#scripts/#' | sort)

# A listed entry must still exist and keep the marker and git mode.
for name in "${names[@]}"; do
	script="scripts/smoke_$name.sh"
	if [[ ! -f "$ROOT/$script" ]]; then
		echo "M0_LIST error: listed entry $name -> $script is absent from the repo" >&2
		stale=$((stale + 1))
		continue
	fi

	mode_bits="$(git -C "$ROOT" ls-files -s -- "$script" | awk 'NR == 1 { print $1 }')"
	if [[ -z "$mode_bits" ]]; then
		echo "M0_LIST error: listed entry $script is not tracked by git" >&2
		stale=$((stale + 1))
	elif [[ "$mode_bits" != "100755" ]]; then
		echo "M0_LIST error: listed entry $script has git mode $mode_bits, expected 100755" >&2
		stale=$((stale + 1))
	fi

	if ! head -n 5 "$ROOT/$script" | grep -qxF "$marker"; then
		echo "M0_LIST error: listed entry $script does not carry '$marker'" >&2
		stale=$((stale + 1))
	fi
done

if (( missing > 0 || stale > 0 )); then
	if (( json )); then
		emit_error_json "drift" "drift" "$entries" "$missing" "$stale"
	else
		echo "M0_LIST status=error entries=$entries missing=$missing stale=$stale"
	fi
	exit 1
fi

if (( json )); then
	printf '{"status":"ok","entries":%d,"missing":0,"stale":0}\n' "$entries"
else
	echo "M0_LIST status=ok entries=$entries missing=0 stale=0"
fi
