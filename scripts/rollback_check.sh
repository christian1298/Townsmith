#!/usr/bin/env bash
# Inventory and verify a server save backup chain before a restore.
#
#   ./scripts/rollback_check.sh --save /srv/townsmith/world.json
#   ./scripts/rollback_check.sh --save world.json --backups 3 --json
#   ./scripts/rollback_check.sh --save world.json --inventory-only
#   ./scripts/rollback_check.sh --self-test
#
# The chain is exactly the one `ServerWorld::save_to_rotating` writes
# (crates/server/src/save.rs): the primary plus `<path>.bak`, `<path>.bak.1` …
# `<path>.bak.N-1`, newest first. Only files that exist are inventoried.
#
# Every existing file is checked with the server binary's `--verify-save`
# (read-only, no `.bak` fallback). `verified` counts the inventory files that
# verified OK, including the current save; `newest` is the newest backup whose
# verification passed (in `--inventory-only` mode, the newest backup that
# exists, because nothing is verified).
#
# Marker: ROLLBACK_CHECK status=ok current=<ok|missing|invalid> verified=<n>
#         newest=<file> size=<bytes>
# Exit: 0 unless the current save is invalid (1), or verification was requested
# and no server binary was found (2). A missing current save with valid backups
# exits 0 with current=missing.
#
# The binary resolves from TOWNSMITH_SERVER (used exclusively when set), then
# target/release/townsmith-server, then target/debug/townsmith-server.
# `--inventory-only` needs no binary.
#
# See docs/106 - Rollback Runbook.md.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
SELF="$SCRIPT_DIR/rollback_check.sh"

SAVE=""
BACKUPS=10
INVENTORY_ONLY=0
JSON=0
SELF_TEST=0
SERVER=""

usage() {
	cat >&2 <<'EOF'
usage: rollback_check.sh --save PATH [--backups N] [--inventory-only] [--json]
       rollback_check.sh --self-test

  --save PATH        primary save file (world.json)
  --backups N        highest numbered backup to consider, 1..10 (default 10)
  --inventory-only   list files without running --verify-save
  --json             emit the inventory and result as JSON
  --self-test        run the built-in stub verifier cases
EOF
}

die_usage() {
	echo "rollback_check: $1" >&2
	usage
	exit 2
}

while [[ $# -gt 0 ]]; do
	case "$1" in
	--save)
		[[ $# -ge 2 ]] || die_usage "--save needs a path"
		SAVE="$2"
		shift 2
		;;
	--save=*)
		SAVE="${1#--save=}"
		shift
		;;
	--backups)
		[[ $# -ge 2 ]] || die_usage "--backups needs a count"
		BACKUPS="$2"
		shift 2
		;;
	--backups=*)
		BACKUPS="${1#--backups=}"
		shift
		;;
	--inventory-only)
		INVENTORY_ONLY=1
		shift
		;;
	--json)
		JSON=1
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
		die_usage "unknown argument: $1"
		;;
	esac
done

[[ "$BACKUPS" =~ ^[0-9]+$ ]] || die_usage "--backups must be 0..10"
if [[ "$BACKUPS" -lt 1 || "$BACKUPS" -gt 10 ]]; then
	die_usage "--backups must be 1..10 (the server cap is 10)"
fi

json_escape() {
	local value="$1"
	value="${value//\\/\\\\}"
	value="${value//\"/\\\"}"
	printf '%s' "$value"
}

resolve_server() {
	if [[ -n "${TOWNSMITH_SERVER:-}" ]]; then
		SERVER="$TOWNSMITH_SERVER"
		[[ -x "$SERVER" ]]
		return
	fi
	local candidate
	for candidate in \
		"$ROOT/target/release/townsmith-server" \
		"$ROOT/target/debug/townsmith-server"; do
		if [[ -x "$candidate" ]]; then
			SERVER="$candidate"
			return 0
		fi
	done
	SERVER=""
	return 1
}

emit_missing_server() {
	if [[ "$JSON" -eq 1 ]]; then
		printf '{"tool":"rollback_check","status":"error","reason":"server_missing"}\n'
	else
		echo "ROLLBACK_CHECK status=error reason=server_missing"
	fi
	exit 2
}

# --- self-test -------------------------------------------------------------

self_test() {
	local tmp cases=0
	tmp="$(mktemp -d)"
	SELFTEST_DIR="$tmp"
	trap 'rm -rf "${SELFTEST_DIR:-}"' EXIT

	local stub="$tmp/stub-server"
	cat >"$stub" <<'STUB'
#!/usr/bin/env bash
# Stub verifier: the last argument is the file. Files containing BAD fail.
set -euo pipefail
path="${!#}"
if grep -q 'BAD' "$path" 2>/dev/null; then
	echo "SERVER_VERIFY status=error path=$path code=save.invalid_json error=stub" >&2
	exit 1
fi
bytes="$(stat -c %s -- "$path")"
echo "SERVER_VERIFY status=ok version=1 content=base placements=0 roads=0 citizens=1 buildings=1 tick=0 checksum=stub bytes=$bytes"
STUB
	chmod +x "$stub"

	printf 'good' >"$tmp/world.json"
	printf 'good' >"$tmp/world.json.bak"
	printf 'good' >"$tmp/world.json.bak.1"
	printf 'good' >"$tmp/world.json.bak.2"
	printf 'good' >"$tmp/world.json.bak.3"
	printf 'junk' >"$tmp/world.json.bak.notes"

	local out rc
	fail() {
		echo "ROLLBACK_CHECK_SELFTEST status=error case=$1 expected=$2 got=$3" >&2
		exit 1
	}
	expect_has() {
		local label="$1" needle="$2" hay="$3"
		if ! grep -qF -- "$needle" <<<"$hay"; then
			fail "$label" "$needle" "$hay"
		fi
	}
	expect_rc() {
		local label="$1" want="$2" got="$3"
		[[ "$got" -eq "$want" ]] || fail "$label" "exit $want" "exit $got"
	}

	# 1. Inventory ordering, count, and the --backups window.
	out="$("$SELF" --save "$tmp/world.json" --backups 2 --inventory-only)"
	expect_has inventory-order "role=current" "$out"
	local files
	files="$(grep -c '^ROLLBACK_CHECK_FILE' <<<"$out")"
	[[ "$files" -eq 4 ]] || fail inventory-count "4 files" "$files"
	expect_has inventory-window "role=backup.2" "$out"
	if grep -qF 'world.json.bak.3' <<<"$out" || grep -qF 'bak.notes' <<<"$out"; then
		fail inventory-window "no .bak.3 or .bak.notes" "$out"
	fi
	expect_has inventory-marker "ROLLBACK_CHECK status=ok current=ok verified=0" "$out"
	cases=$((cases + 1))

	# 2. JSON model parses and matches the inventory.
	out="$("$SELF" --save "$tmp/world.json" --backups 2 --inventory-only --json)"
	python3 - "$out" <<'PY' || fail json-model "valid JSON with 4 files" "$out"
import json, sys
doc = json.loads(sys.argv[1])
assert doc["status"] == "ok", doc
assert doc["current"] == "ok", doc
assert doc["inventory_only"] is True, doc
assert len(doc["files"]) == 4, doc
assert doc["files"][0]["role"] == "current", doc
assert doc["files"][-1]["role"] == "backup.2", doc
assert doc["newest"] == "world.json.bak", doc
PY
	cases=$((cases + 1))

	# 3. Full verification through the stub binary.
	out="$(TOWNSMITH_SERVER="$stub" "$SELF" --save "$tmp/world.json" --backups 2)"
	expect_has verify-marker "ROLLBACK_CHECK status=ok current=ok verified=4 newest=world.json.bak size=4" "$out"
	cases=$((cases + 1))

	# 4. Invalid current save: exit 1, backups still verify.
	printf 'BAD' >"$tmp/world.json"
	rc=0
	out="$(TOWNSMITH_SERVER="$stub" "$SELF" --save "$tmp/world.json" --backups 2 --json)" || rc=$?
	expect_rc invalid-exit 1 "$rc"
	python3 - "$out" <<'PY' || fail invalid-json "current=invalid verified=3" "$out"
import json, sys
doc = json.loads(sys.argv[1])
assert doc["current"] == "invalid", doc
assert doc["verified"] == 3, doc
assert doc["newest"] == "world.json.bak", doc
PY
	cases=$((cases + 1))

	# 5. Missing current save with valid backups: exit 0, current=missing.
	rm -f "$tmp/world.json"
	rc=0
	out="$(TOWNSMITH_SERVER="$stub" "$SELF" --save "$tmp/world.json" --backups 2)" || rc=$?
	expect_rc missing-exit 0 "$rc"
	expect_has missing-marker "ROLLBACK_CHECK status=ok current=missing verified=3 newest=world.json.bak" "$out"
	cases=$((cases + 1))

	# 6. Verification requested without a binary: exit 2, server_missing.
	rc=0
	out="$(TOWNSMITH_SERVER="$tmp/absent-server" "$SELF" --save "$tmp/world.json")" || rc=$?
	expect_rc missing-server-exit 2 "$rc"
	expect_has missing-server-marker "ROLLBACK_CHECK status=error reason=server_missing" "$out"
	cases=$((cases + 1))

	echo "ROLLBACK_CHECK_SELFTEST status=ok cases=$cases"
}

if [[ "$SELF_TEST" -eq 1 ]]; then
	self_test
	exit 0
fi

[[ -n "$SAVE" ]] || die_usage "--save PATH is required"

if [[ "$INVENTORY_ONLY" -eq 0 ]]; then
	resolve_server || emit_missing_server
fi

ROLE=()
PATHS=()
SIZES=()
MTIMES=()
VERIFY=()
add_file() {
	local role="$1" path="$2"
	[[ -f "$path" ]] || return 0
	local epoch size mtime
	size="$(stat -c %s -- "$path")"
	epoch="$(stat -c %Y -- "$path")"
	mtime="$(date -u -d "@$epoch" +%Y-%m-%dT%H:%M:%SZ)"
	ROLE+=("$role")
	PATHS+=("$path")
	SIZES+=("$size")
	MTIMES+=("$mtime")
}

add_file current "$SAVE"
add_file backup "$SAVE.bak"
i=1
while [[ "$i" -le "$BACKUPS" ]]; do
	add_file "backup.$i" "$SAVE.bak.$i"
	i=$((i + 1))
done

current_state="missing"
verified=0
newest_name="-"
newest_size=0
n=${#PATHS[@]}
for ((idx = 0; idx < n; idx++)); do
	state="skipped"
	if [[ "$INVENTORY_ONLY" -eq 0 ]]; then
		if "$SERVER" --verify-save "${PATHS[$idx]}" 2>/dev/null |
			grep -q '^SERVER_VERIFY status=ok'; then
			state="ok"
			verified=$((verified + 1))
		else
			state="invalid"
		fi
	fi
	VERIFY+=("$state")

	if [[ "${ROLE[$idx]}" == "current" ]]; then
		if [[ "$state" == "invalid" ]]; then
			current_state="invalid"
		else
			current_state="ok"
		fi
	elif [[ "$newest_name" == "-" ]] &&
		{ [[ "$state" == "ok" ]] || [[ "$INVENTORY_ONLY" -eq 1 ]]; }; then
		newest_name="$(basename -- "${PATHS[$idx]}")"
		newest_size="${SIZES[$idx]}"
	fi
done

exit_code=0
if [[ "$current_state" == "invalid" ]]; then
	exit_code=1
fi

if [[ "$JSON" -eq 1 ]]; then
	printf '{"tool":"rollback_check","status":"ok","current":"%s","verified":%d,"newest":"%s","newest_size":%s,"inventory_only":%s,"backups":%d,"files":[' \
		"$current_state" "$verified" "$(json_escape "$newest_name")" "$newest_size" \
		"$([[ "$INVENTORY_ONLY" -eq 1 ]] && echo true || echo false)" "$BACKUPS"
	for ((idx = 0; idx < n; idx++)); do
		[[ "$idx" -gt 0 ]] && printf ','
		printf '{"role":"%s","path":"%s","size":%s,"mtime":"%s","verify":"%s"}' \
			"$(json_escape "${ROLE[$idx]}")" \
			"$(json_escape "${PATHS[$idx]}")" \
			"${SIZES[$idx]}" \
			"$(json_escape "${MTIMES[$idx]}")" \
			"${VERIFY[$idx]}"
	done
	printf ']}\n'
else
	for ((idx = 0; idx < n; idx++)); do
		printf 'ROLLBACK_CHECK_FILE role=%s path=%s size=%s mtime=%s verify=%s\n' \
			"${ROLE[$idx]}" "${PATHS[$idx]}" "${SIZES[$idx]}" \
			"${MTIMES[$idx]}" "${VERIFY[$idx]}"
	done
	printf 'ROLLBACK_CHECK status=ok current=%s verified=%d newest=%s size=%s\n' \
		"$current_state" "$verified" "$newest_name" "$newest_size"
fi

exit "$exit_code"
