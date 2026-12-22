#!/usr/bin/env bash
# Rehearse the documented save-restore procedure against a real rotation chain.
#
#   ./scripts/restore_drill.sh [WORKDIR] [--keep] [--json]
#   ./scripts/restore_drill.sh --self-test
#
# The drill:
#   1. resolves the server binary (building target/debug if none exists);
#   2. writes five saves through the real `--listen` path, placing one road per
#      session, so `--save-rotate 4` builds `world.json.bak` … `.bak.3`;
#   3. proves the chain order by checksum, then truncates the primary and
#      confirms `--verify-save` refuses it (exit 1, `save.invalid_json`);
#   4. follows docs/106: move the corrupt primary to `.corrupt`, copy the
#      newest verified `.bak` into place through `.tmp` + rename, verify;
#   5. repeats with `.bak.1` to prove the next-older fallback and its checksum.
#
# Everything happens under WORKDIR (a subdirectory is created there) or, when
# WORKDIR is omitted, under $TMPDIR. The workspace is removed on success and
# kept on failure for diagnosis. `--keep` keeps it on success too.
#
# Every external command is echoed as `RESTORE_DRILL_CMD …` on stderr so the
# drill can be replayed by hand.
#
# --json prints exactly one compact JSON object on stdout instead of the text
# markers (the RESTORE_DRILL_CMD echoes stay on stderr). Success:
#
#   {"status":"ok","steps":[{"step":1,"name":"binary","status":"pass"},...],
#    "saves":[{"index":0,"path":"world.json","checksum":"<hex>"},...],
#    "backups":[{"index":0,"path":"world.json.bak","checksum":"<hex>"},...],
#    "restores":[{"attempt":1,"backup":"world.json.bak","checksum":"<hex>",
#                 "verify":"pass","load":"pass"},...],
#    "corrupt_refusals":2,"checksum":"<hex>","verdict":"ok"}
#
# (shown wrapped; the real output is one line). Save and backup paths are base
# names relative to the drill workspace, the checksums are the ones the drill
# already compares, and nothing is timestamped. A failure keeps the same exit
# status and prints one object instead:
#
#   {"status":"error","code":"<stable code>","message":"<bounded message>"}
#
# The message rewrites the repository, drill, temp, and home roots to `.`,
# hides any remaining absolute path as `<path>`, collapses whitespace, and is
# capped at 240 characters. Strict arguments: duplicate flags, `--json=VALUE`,
# unknown flags, and extra positionals exit 2 with a bounded stderr message
# (plus the error object when an exact --json was supplied).
#
# Marker: RESTORE_DRILL status=ok steps=<n> backups=<n> corrupt=1 restore=1
#         verify=1 checksum=<hex>
# Exit: 0 success, 2 usage/binary/session failure, 3 missing backup,
#       4 unreadable backup, 5 corrupt chain (no candidate verifies).
#
# See docs/106 - Rollback Runbook.md and docs/104 - Dedicated Server Runbook.md.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
SELF="$SCRIPT_DIR/$(basename "${BASH_SOURCE[0]}")"

SAVES=5
KEEP_BACKUPS=4
SEED=2026
LANE_SPACING=8
WORK_BASE=""
KEEP=0
SELF_TEST=0
JSON=0
JSON_REQUESTED=0
JSON_EMITTED=0
DRILL_DIR=""
SERVER=""
CLIENT=""
STEPS=0
BACKUP_COUNT=0
CORRUPT_REFUSALS=0
ERROR_CODE=""
ERROR_MESSAGE=""
HISTORY=()
SAVE=""
FINAL_CHECKSUM=""

# Structured drill results, collected in both modes and emitted by --json.
STEP_NAMES=()
STEP_STATUS=()
SAVE_INDEXES=()
SAVE_NAMES=()
SAVE_CHECKSUMS=()
BACKUP_INDEXES=()
BACKUP_NAMES=()
BACKUP_CHECKSUMS=()
RESTORE_ATTEMPTS=()
RESTORE_BACKUPS=()
RESTORE_CHECKSUMS=()

usage() {
	cat >&2 <<'EOF'
usage: restore_drill.sh [WORKDIR] [--keep] [--json]
       restore_drill.sh --self-test

  WORKDIR    base directory for the drill; a unique subdirectory is created
             and removed on success (default: $TMPDIR)
  --keep     keep the workspace on success (always kept on failure)
  --json     print one compact JSON result instead of the text markers
  --self-test  exercise the happy path and the failure paths with a stub
               verifier; prints RESTORE_DRILL_SELFTEST status=ok cases=4 and
               RESTORE_DRILL_JSON_SELFTEST cases=<n> status=ok
EOF
}

# Collapse a diagnostic into one line and bound it.
bounded_text() {
	local text="$1" max="${2:-240}"
	text="${text//$'\n'/ }"
	text="${text//$'\r'/ }"
	text="${text//$'\t'/ }"
	if ((${#text} > max)); then
		text="${text:0:max-3}..."
	fi
	printf '%s' "$text"
}

json_escape() {
	local value="$1"
	value="${value//\\/\\\\}"
	value="${value//\"/\\\"}"
	printf '%s' "$value"
}

# Rewrite machine-specific roots to `.`, hide remaining absolute paths, and
# bound the result so a JSON error never leaks a path or an unbounded log.
sanitize_detail() {
	local text="$1" max="${2:-240}" root
	text="${text//$'\n'/ }"
	text="${text//$'\r'/ }"
	text="${text//$'\t'/ }"
	for root in "$DRILL_DIR" "$ROOT" "${TMPDIR:-/tmp}" "${HOME:-}"; do
		[[ -n "$root" && "$root" != "/" ]] || continue
		text="${text//"$root"/.}"
	done
	text="$(sed -E 's#(^|[[:space:]"=(])/[^[:space:]"]*#\1<path>#g' <<<"$text")"
	bounded_text "$text" "$max"
}

emit_error_json() {
	local code="$1" message="$2"
	printf '{"status":"error","code":"%s","message":"%s"}\n' \
		"$(json_escape "$code")" \
		"$(json_escape "$(sanitize_detail "$message" 240)")"
}

emit_success_json() {
	local idx
	printf '{"status":"ok","steps":['
	for idx in "${!STEP_NAMES[@]}"; do
		[[ "$idx" -gt 0 ]] && printf ','
		printf '{"step":%d,"name":"%s","status":"%s"}' \
			"$((idx + 1))" "$(json_escape "${STEP_NAMES[$idx]}")" "${STEP_STATUS[$idx]}"
	done
	printf '],"saves":['
	for idx in "${!SAVE_INDEXES[@]}"; do
		[[ "$idx" -gt 0 ]] && printf ','
		printf '{"index":%d,"path":"%s","checksum":"%s"}' \
			"${SAVE_INDEXES[$idx]}" "$(json_escape "${SAVE_NAMES[$idx]}")" \
			"$(json_escape "${SAVE_CHECKSUMS[$idx]}")"
	done
	printf '],"backups":['
	for idx in "${!BACKUP_INDEXES[@]}"; do
		[[ "$idx" -gt 0 ]] && printf ','
		printf '{"index":%d,"path":"%s","checksum":"%s"}' \
			"${BACKUP_INDEXES[$idx]}" "$(json_escape "${BACKUP_NAMES[$idx]}")" \
			"$(json_escape "${BACKUP_CHECKSUMS[$idx]}")"
	done
	printf '],"restores":['
	for idx in "${!RESTORE_ATTEMPTS[@]}"; do
		[[ "$idx" -gt 0 ]] && printf ','
		printf '{"attempt":%d,"backup":"%s","checksum":"%s","verify":"pass","load":"pass"}' \
			"${RESTORE_ATTEMPTS[$idx]}" "$(json_escape "${RESTORE_BACKUPS[$idx]}")" \
			"$(json_escape "${RESTORE_CHECKSUMS[$idx]}")"
	done
	printf '],"corrupt_refusals":%d,"checksum":"%s","verdict":"ok"}\n' \
		"$CORRUPT_REFUSALS" "$(json_escape "$FINAL_CHECKSUM")"
}

die() {
	local code="$1"
	shift
	local status
	case "$code" in
	missing_backup) status=3 ;;
	unreadable_backup) status=4 ;;
	corrupt_chain) status=5 ;;
	*) status=2 ;;
	esac
	ERROR_CODE="$code"
	ERROR_MESSAGE="$*"
	printf 'RESTORE_DRILL status=error code=%s message=%s\n' "$code" "$*" >&2
	if [[ "$JSON" -eq 1 ]]; then
		JSON_EMITTED=1
		emit_error_json "$code" "$*"
	fi
	exit "$status"
}

usage_error() {
	local message
	message="$(bounded_text "$1" 240)"
	echo "restore_drill: $message" >&2
	if [[ "$JSON_REQUESTED" -eq 1 ]]; then
		emit_error_json invalid_arguments "$message"
	fi
	usage
	exit 2
}

die_usage() {
	usage_error "$1"
}

# Unexpected `set -e` failure in JSON mode: still print exactly one object.
on_error() {
	local rc=$?
	trap - ERR
	if [[ "$JSON" -eq 1 && "$JSON_EMITTED" -eq 0 ]]; then
		JSON_EMITTED=1
		emit_error_json "${ERROR_CODE:-internal_error}" \
			"${ERROR_MESSAGE:-unexpected failure (exit $rc)}"
	fi
	exit "$rc"
}

trace() {
	local out="RESTORE_DRILL_CMD"
	local arg
	for arg in "$@"; do
		out+=" $(printf '%q' "$arg")"
	done
	printf '%s\n' "$out" >&2
}

# Text-mode progress only; --json keeps stdout for the single result object.
note() {
	[[ "$JSON" -eq 1 ]] && return 0
	# shellcheck disable=SC2059
	printf "$@"
}

step() {
	local name="$1" detail="${2:-$1}"
	STEPS=$((STEPS + 1))
	STEP_NAMES+=("$name")
	STEP_STATUS+=(pass)
	if [[ "$JSON" -eq 0 ]]; then
		printf 'RESTORE_DRILL_STEP step=%d %s\n' "$STEPS" "$detail"
	fi
}

cleanup() {
	local rc=$?
	if [[ -z "$DRILL_DIR" || ! -d "$DRILL_DIR" ]]; then
		return 0
	fi
	if [[ "$rc" -eq 0 && "$KEEP" -eq 0 ]]; then
		rm -rf -- "$DRILL_DIR"
	else
		printf 'RESTORE_DRILL_WORKSPACE path=%s kept=1\n' "$DRILL_DIR" >&2
	fi
}

# ---------------------------------------------------------------------------
# Argument parsing
# ---------------------------------------------------------------------------

# An exact --json anywhere means usage errors also get the JSON error object.
for arg in "$@"; do
	[[ "$arg" == "--json" ]] && JSON_REQUESTED=1
done

while [[ $# -gt 0 ]]; do
	case "$1" in
	--self-test)
		[[ "$SELF_TEST" -eq 0 ]] || usage_error "duplicate --self-test"
		SELF_TEST=1
		shift
		;;
	--keep)
		[[ "$KEEP" -eq 0 ]] || usage_error "duplicate --keep"
		KEEP=1
		shift
		;;
	--json)
		[[ "$JSON" -eq 0 ]] || usage_error "duplicate --json"
		JSON=1
		shift
		;;
	--json=* | --keep=* | --self-test=*)
		usage_error "flag does not take a value: $1"
		;;
	-h | --help)
		usage
		exit 0
		;;
	--*)
		usage_error "unknown argument: $1"
		;;
	*)
		[[ -z "$WORK_BASE" ]] || usage_error "only one WORKDIR may be given"
		WORK_BASE="$1"
		shift
		;;
	esac
done

if [[ "$SELF_TEST" -eq 1 && "$JSON" -eq 1 ]]; then
	usage_error "--self-test cannot be combined with --json"
fi

# ---------------------------------------------------------------------------
# Binary and workspace
# ---------------------------------------------------------------------------

resolve_server() {
	if [[ -n "${TOWNSMITH_SERVER:-}" ]]; then
		SERVER="$TOWNSMITH_SERVER"
		[[ -x "$SERVER" ]] || die binary_missing "TOWNSMITH_SERVER is not executable: $SERVER"
		return 0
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
	trace cargo build -q --manifest-path "$ROOT/Cargo.toml" -p townsmith-server
	cargo build -q --manifest-path "$ROOT/Cargo.toml" -p townsmith-server ||
		die build_failed "cargo build -p townsmith-server failed"
	SERVER="$ROOT/target/debug/townsmith-server"
	[[ -x "$SERVER" ]] || die binary_missing "server binary missing after build: $SERVER"
}

prepare_workspace() {
	if [[ -n "$WORK_BASE" ]]; then
		[[ -d "$WORK_BASE" ]] || die_usage "WORKDIR is not a directory: $WORK_BASE"
		DRILL_DIR="$(mktemp -d "$WORK_BASE/townsmith-restore-drill.XXXXXX")" ||
			die workspace_failed "cannot create a workspace under $WORK_BASE"
	else
		DRILL_DIR="$(mktemp -d "${TMPDIR:-/tmp}/townsmith-restore-drill.XXXXXX")" ||
			die workspace_failed "cannot create a workspace under ${TMPDIR:-/tmp}"
	fi
	SAVE="$DRILL_DIR/world.json"
	CLIENT="$DRILL_DIR/client.py"
	cat >"$CLIENT" <<'PY'
#!/usr/bin/env python3
"""Protocol v1 client for the restore drill: hello, one place_road, disconnect."""
import json
import socket
import struct
import sys


def recv_exact(sock, size):
    data = b""
    while len(data) < size:
        chunk = sock.recv(size - len(data))
        if not chunk:
            raise SystemExit("connection closed mid-frame")
        data += chunk
    return data


def read_frame(sock):
    (length,) = struct.unpack(">I", recv_exact(sock, 4))
    return json.loads(recv_exact(sock, length))


def send(sock, message):
    payload = json.dumps(message, separators=(",", ":")).encode("utf-8")
    sock.sendall(struct.pack(">I", len(payload)) + payload)
    return read_frame(sock)


def main():
    port = int(sys.argv[1])
    lane = int(sys.argv[2])
    with socket.create_connection(("127.0.0.1", port), timeout=10) as sock:
        hello = send(
            sock,
            {
                "type": "hello",
                "protocol_version": 1,
                "content_hash": "0123456789abcdef" * 4,
                "player_name": "restore-drill",
            },
        )
        if hello.get("type") != "welcome":
            raise SystemExit(f"hello rejected: {hello}")
        snapshot = send(
            sock,
            {"type": "place_road", "start": [0, lane], "end": [8, lane]},
        )
        if snapshot.get("type") != "snapshot":
            raise SystemExit(f"place_road rejected: {snapshot}")
        send(sock, {"type": "disconnect"})


if __name__ == "__main__":
    main()
PY
	note 'RESTORE_DRILL_NOTE workspace=%s\n' "$DRILL_DIR"
}

# ---------------------------------------------------------------------------
# Primitives
# ---------------------------------------------------------------------------

# Verify one file directly (no `.bak` fallback) and print its checksum.
verify_file() {
	local path="$1"
	local output
	trace "$SERVER" --verify-save "$path"
	if ! output="$("$SERVER" --verify-save "$path" 2>/dev/null)"; then
		return 1
	fi
	grep -q '^SERVER_VERIFY status=ok' <<<"$output" || return 1
	sed -n 's/.* checksum=\([^ ]*\).*/\1/p' <<<"$output"
}

backup_path() {
	local save="$1" index="$2"
	if [[ "$index" -eq 0 ]]; then
		printf '%s.bak\n' "$save"
	else
		printf '%s.bak.%d\n' "$save" "$index"
	fi
}

# Run one save through the real listen path and place one road.
run_session() {
	local save="$1" keep="$2" lane="$3"
	local log="$DRILL_DIR/server.$lane.log"
	local -a command=(
		"$SERVER"
		--listen 0
		--once
		--seed "$SEED"
		--save "$save"
		--save-rotate "$keep"
	)
	trace "${command[@]}"
	coproc DRILL_SERVER { "${command[@]}" 2>&1; }
	local server_pid="$DRILL_SERVER_PID"
	local server_fd
	exec {server_fd}<&"${DRILL_SERVER[0]}"

	local line listener=""
	while IFS= read -r line <&"$server_fd"; do
		printf '%s\n' "$line" >>"$log"
		if [[ "$line" == "SERVER_LISTEN status=ok address="* ]]; then
			listener="$line"
			break
		fi
	done
	if [[ -z "$listener" ]]; then
		exec {server_fd}<&-
		wait "$server_pid" 2>/dev/null || true
		die session_failed "server never reported a listener; see $log"
	fi

	local address="${listener#*address=}"
	address="${address%% *}"
	local port="${address##*:}"
	[[ "$port" =~ ^[0-9]+$ ]] || die session_failed "cannot parse listener address: $listener"

	trace timeout 30s python3 "$CLIENT" "$port" "$lane"
	local client_rc=0
	timeout 30s python3 "$CLIENT" "$port" "$lane" || client_rc=$?
	if [[ "$client_rc" -ne 0 ]]; then
		# A client that never said disconnect leaves the listener waiting.
		kill "$server_pid" 2>/dev/null || true
	fi

	while IFS= read -r line <&"$server_fd"; do
		printf '%s\n' "$line" >>"$log"
	done
	exec {server_fd}<&-

	local server_rc=0
	wait "$server_pid" || server_rc=$?
	[[ "$client_rc" -eq 0 ]] || die session_failed "client failed with exit $client_rc; see $log"
	[[ "$server_rc" -eq 0 ]] || die session_failed "server exited $server_rc; see $log"
	[[ -f "$save" ]] || die session_failed "server did not write $save; see $log"
}

# Select the first verifying backup at or after `start_index`.
# Sets SELECTED_INDEX and SELECTED_CHECKSUM; the caller derives the path.
select_verified_backup() {
	local save="$1" start_index="$2"
	local index="$start_index" path checksum seen=0
	while [[ "$index" -lt "$KEEP_BACKUPS" ]]; do
		path="$(backup_path "$save" "$index")"
		if [[ -f "$path" ]]; then
			seen=$((seen + 1))
			if checksum="$(verify_file "$path")"; then
				SELECTED_INDEX="$index"
				SELECTED_CHECKSUM="$checksum"
				return 0
			fi
		fi
		index=$((index + 1))
	done
	if [[ "$seen" -eq 0 ]]; then
		die missing_backup "no backup found beside $save (looked from index $start_index)"
	elif [[ "$seen" -eq 1 ]]; then
		die unreadable_backup "the only backup beside $save does not verify"
	else
		die corrupt_chain "none of the $seen backups beside $save verify"
	fi
}

# Truncate the primary and require the server to refuse it.
corrupt_primary() {
	local save="$1" size half
	size="$(stat -c %s "$save")"
	half=$((size / 2))
	[[ "$half" -gt 0 ]] || half=1
	trace head -c "$half" "$save"
	head -c "$half" "$save" >"$save.tmp"
	trace mv "$save.tmp" "$save"
	mv "$save.tmp" "$save"
	if verify_file "$save" >/dev/null; then
		die corrupt_not_refused "truncated primary still verifies: $save"
	fi
}

# Move the corrupt primary aside; never delete it.
quarantine_primary() {
	local save="$1" suffix="${2:-}" target
	if [[ -z "$suffix" ]]; then
		target="$save.corrupt"
	else
		target="$save.corrupt.$suffix"
	fi
	trace mv "$save" "$target"
	mv "$save" "$target"
	note 'RESTORE_DRILL_QUARANTINE path=%s kept=1\n' "$target"
}

# Load one file through the server's real `--load` path and require success.
load_file() {
	local path="$1"
	local output
	trace "$SERVER" --load "$path"
	if ! output="$("$SERVER" --load "$path" 2>/dev/null)"; then
		return 1
	fi
	grep -q '^SERVER_SAVE status=ok action=load' <<<"$output"
}

# Copy one verified backup into place through `.tmp` + rename (docs/106 §3).
# Sets RESTORED_CHECKSUM to the checksum of the restored, loadable primary.
restore_copy() {
	local save="$1" candidate="$2" checksum
	checksum="$(verify_file "$candidate")" ||
		die unreadable_backup "candidate does not verify: $candidate"
	trace cp -p "$candidate" "$save.tmp"
	cp -p "$candidate" "$save.tmp"
	trace mv "$save.tmp" "$save"
	mv "$save.tmp" "$save"
	local restored
	restored="$(verify_file "$save")" ||
		die restore_failed "restored primary does not verify: $save"
	[[ "$restored" == "$checksum" ]] ||
		die restore_failed "restored checksum $restored != backup checksum $checksum"
	load_file "$save" || die restore_failed "restored primary does not load: $save"
	RESTORED_CHECKSUM="$restored"
}

# ---------------------------------------------------------------------------
# Self-test (stub verifier, no binary and no listener)
# ---------------------------------------------------------------------------

self_test() {
	DRILL_DIR="$(mktemp -d "${TMPDIR:-/tmp}/townsmith-restore-drill-selftest.XXXXXX")"
	SERVER="$DRILL_DIR/stub-server"
	cat >"$SERVER" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
path="${!#}"
if [[ "${1:-}" == "--load" ]]; then
	checksum="$(sha256sum "$path" | cut -c1-16)"
	echo "SERVER_SAVE status=ok action=load path=$path bytes=$(stat -c %s "$path") tick=0 checksum=$checksum recovered_from_backup=0"
	exit 0
fi
if grep -q 'BAD' "$path" 2>/dev/null; then
	echo "SERVER_VERIFY status=error path=$path code=save.invalid_json error=stub" >&2
	exit 1
fi
checksum="$(sha256sum "$path" | cut -c1-16)"
bytes="$(stat -c %s "$path")"
echo "SERVER_VERIFY status=ok version=1 content=base placements=0 roads=0 citizens=1 buildings=1 tick=0 checksum=$checksum bytes=$bytes"
STUB
	chmod +x "$SERVER"
	KEEP_BACKUPS=4
	STEPS=0

	local cases=0 json_cases=0
	fail() {
		printf 'RESTORE_DRILL_SELFTEST status=error case=%s expected=%s got=%s\n' \
			"$1" "$2" "$3" >&2
		exit 1
	}
	expect_rc() {
		local label="$1" want="$2" got="$3"
		[[ "$got" -eq "$want" ]] || fail "$label" "exit $want" "exit $got"
	}
	expect_has() {
		local label="$1" needle="$2" hay="$3"
		grep -qF -- "$needle" <<<"$hay" || fail "$label" "$needle" "$hay"
	}

	# 1. Happy path: corrupt, select newest, quarantine, copy, verify.
	local case_dir="$DRILL_DIR/happy"
	mkdir -p "$case_dir"
	printf 'BADprimary' >"$case_dir/world.json"
	printf 'good1' >"$case_dir/world.json.bak"
	printf 'good2' >"$case_dir/world.json.bak.1"
	printf 'good3' >"$case_dir/world.json.bak.2"
	printf 'good4' >"$case_dir/world.json.bak.3"
	local save="$case_dir/world.json"
	local want rc=0
	want="$(sha256sum "$case_dir/world.json.bak" | cut -c1-16)"
	(
		corrupt_primary "$save" >/dev/null
		select_verified_backup "$save" 0
		[[ "$SELECTED_INDEX $SELECTED_CHECKSUM" == "0 $want" ]] || exit 9
		quarantine_primary "$save" >/dev/null
		restore_copy "$save" "$case_dir/world.json.bak"
		[[ "$RESTORED_CHECKSUM" == "$want" ]] || exit 9
	) || rc=$?
	expect_rc happy 0 "$rc"
	[[ -f "$save.corrupt" ]] || fail happy "world.json.corrupt" "missing"
	cases=$((cases + 1))

	# 2. Missing backup: corrupt primary alone -> exit 3.
	case_dir="$DRILL_DIR/missing"
	mkdir -p "$case_dir"
	printf 'BAD' >"$case_dir/world.json"
	local out
	out="$( (select_verified_backup "$case_dir/world.json" 0) 2>&1)" && rc=0 || rc=$?
	expect_rc missing-backup 3 "$rc"
	expect_has missing-backup "code=missing_backup" "$out"
	cases=$((cases + 1))

	# 3. Unreadable backup: the only backup exists but fails -> exit 4.
	case_dir="$DRILL_DIR/unreadable"
	mkdir -p "$case_dir"
	printf 'BAD' >"$case_dir/world.json"
	printf 'BAD' >"$case_dir/world.json.bak"
	out="$( (select_verified_backup "$case_dir/world.json" 0) 2>&1)" && rc=0 || rc=$?
	expect_rc unreadable-backup 4 "$rc"
	expect_has unreadable-backup "code=unreadable_backup" "$out"
	cases=$((cases + 1))

	# 4. Corrupt chain: every candidate exists and fails -> exit 5.
	case_dir="$DRILL_DIR/corrupt-chain"
	mkdir -p "$case_dir"
	printf 'BAD' >"$case_dir/world.json"
	printf 'BAD' >"$case_dir/world.json.bak"
	printf 'BAD' >"$case_dir/world.json.bak.1"
	out="$( (select_verified_backup "$case_dir/world.json" 0) 2>&1)" && rc=0 || rc=$?
	expect_rc corrupt-chain 5 "$rc"
	expect_has corrupt-chain "code=corrupt_chain" "$out"
	cases=$((cases + 1))

	# 5. Checksum mismatch: the restored primary verifies to a different
	# checksum than the backup it came from -> exit 2, one JSON error object.
	case_dir="$DRILL_DIR/mismatch"
	mkdir -p "$case_dir"
	printf 'good' >"$case_dir/world.json"
	printf 'good' >"$case_dir/world.json.bak"
	local mismatch_server="$DRILL_DIR/mismatch-server"
	cat >"$mismatch_server" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
path="${!#}"
if [[ "$(basename "$path")" == "world.json" ]]; then
	checksum=deadbeefdeadbeef
else
	checksum="$(sha256sum "$path" | cut -c1-16)"
fi
if [[ "${1:-}" == "--load" ]]; then
	echo "SERVER_SAVE status=ok action=load path=$path bytes=$(stat -c %s "$path") tick=0 checksum=$checksum recovered_from_backup=0"
	exit 0
fi
echo "SERVER_VERIFY status=ok version=1 content=base placements=0 roads=0 citizens=1 buildings=1 tick=0 checksum=$checksum bytes=$(stat -c %s "$path")"
STUB
	chmod +x "$mismatch_server"
	out="$( (JSON=1; SERVER="$mismatch_server"; restore_copy "$case_dir/world.json" "$case_dir/world.json.bak") 2>"$DRILL_DIR/mismatch.err")" && rc=0 || rc=$?
	expect_rc checksum-mismatch 2 "$rc"
	python3 - "$out" <<'PY' || fail checksum-mismatch "restore_failed JSON" "$out"
import json
import sys

doc = json.loads(sys.argv[1])
assert set(doc) == {"status", "code", "message"}, doc
assert doc["status"] == "error" and doc["code"] == "restore_failed", doc
assert 0 < len(doc["message"]) <= 240, doc
PY
	json_cases=$((json_cases + 1))

	# 6. JSON success object: fixture saves/backups produce one compact object
	# with drill-relative paths, the compared checksums, and a verdict.
	STEP_NAMES=(binary chain verified_backups corrupt_primary restore_newest corrupt_restored restore_next_older)
	STEP_STATUS=(pass pass pass pass pass pass pass)
	SAVE_INDEXES=(0 1)
	SAVE_NAMES=(world.json world.json)
	SAVE_CHECKSUMS=(aaaa1111 bbbb2222)
	BACKUP_INDEXES=(0 1)
	BACKUP_NAMES=(world.json.bak world.json.bak.1)
	BACKUP_CHECKSUMS=(aaaa1111 9999aaaa)
	RESTORE_ATTEMPTS=(1 2)
	RESTORE_BACKUPS=(world.json.bak world.json.bak.1)
	RESTORE_CHECKSUMS=(aaaa1111 9999aaaa)
	CORRUPT_REFUSALS=2
	FINAL_CHECKSUM=9999aaaa
	out="$(emit_success_json)"
	python3 - "$out" "$DRILL_DIR" <<'PY' || fail json-success "one path-free object" "$out"
import json
import sys

raw, drill = sys.argv[1], sys.argv[2]
doc = json.loads(raw)
assert doc["status"] == "ok" and doc["verdict"] == "ok", doc
assert [step["step"] for step in doc["steps"]] == list(range(1, 8)), doc
assert all(step["status"] == "pass" for step in doc["steps"]), doc
assert [save["path"] for save in doc["saves"]] == ["world.json", "world.json"] , doc
assert [backup["path"] for backup in doc["backups"]] == ["world.json.bak", "world.json.bak.1"], doc
assert [restore["backup"] for restore in doc["restores"]] == ["world.json.bak", "world.json.bak.1"], doc
assert doc["restores"][1] == {"attempt": 2, "backup": "world.json.bak.1", "checksum": "9999aaaa", "verify": "pass", "load": "pass"}, doc
assert doc["checksum"] == "9999aaaa" and doc["corrupt_refusals"] == 2, doc
assert drill not in raw and "/" not in raw, raw
assert "timestamp" not in raw, raw
PY
	[[ "$(emit_success_json)" == "$out" ]] || fail json-success "deterministic repeat" "differs"
	json_cases=$((json_cases + 1))

	# 7. JSON error object: exactly three keys, a stable code, and a bounded
	# message that rewrites the drill root.
	out="$(emit_error_json missing_backup "no backup found beside $DRILL_DIR/fixture/world.json")"
	python3 - "$out" "$DRILL_DIR" <<'PY' || fail json-error "bounded error object" "$out"
import json
import sys

raw, drill = sys.argv[1], sys.argv[2]
doc = json.loads(raw)
assert set(doc) == {"status", "code", "message"}, doc
assert doc["status"] == "error" and doc["code"] == "missing_backup", doc
assert 0 < len(doc["message"]) <= 240, doc
assert drill not in doc["message"], doc
assert "\n" not in raw and "\t" not in raw, raw
PY
	json_cases=$((json_cases + 1))

	# 8. Strict flags: duplicates, values, unknown flags, and extra positionals
	# exit 2 with a bounded message; an exact --json also gets the error object.
	strict() {
		local label="$1" want_stdout="$2"
		shift 2
		rc=0
		out="$(bash "$SELF" "$@" 2>"$DRILL_DIR/strict.err")" || rc=$?
		err="$(cat "$DRILL_DIR/strict.err")"
		expect_rc "$label" 2 "$rc"
		[[ -n "$err" ]] || fail "$label" "stderr message" "empty"
		((${#err} <= 4096)) || fail "$label" "bounded stderr" "${#err} bytes"
		if [[ "$want_stdout" == json ]]; then
			python3 - "$out" <<'PY' || fail "$label" "one JSON error object" "$out"
import json
import sys

doc = json.loads(sys.argv[1])
assert doc["status"] == "error" and doc["code"] == "invalid_arguments", doc
assert 0 < len(doc["message"]) <= 240, doc
PY
		else
			[[ -z "$out" ]] || fail "$label" "empty stdout" "$out"
		fi
	}
	strict duplicate-json json --json --json
	strict json-value text --json=1
	strict duplicate-keep text --keep --keep
	strict selftest-value text --self-test=1
	strict selftest-json json --self-test --json
	strict unknown-flag text --bogus
	strict extra-positional text one two
	json_cases=$((json_cases + 1))

	echo "RESTORE_DRILL_SELFTEST status=ok cases=$cases"
	echo "RESTORE_DRILL_JSON_SELFTEST cases=$json_cases status=ok"
}

# ---------------------------------------------------------------------------
# Main drill
# ---------------------------------------------------------------------------

if [[ "$SELF_TEST" -eq 1 ]]; then
	trap cleanup EXIT
	self_test
	exit 0
fi

trap cleanup EXIT
trap on_error ERR

resolve_server
step binary "binary path=$SERVER"

prepare_workspace
note 'RESTORE_DRILL_NOTE seed=%d saves=%d keep=%d\n' "$SEED" "$SAVES" "$KEEP_BACKUPS"

# 2. Build the rotation chain with one accepted road per session.
lane=0
index=0
while [[ "$index" -lt "$SAVES" ]]; do
	run_session "$SAVE" "$KEEP_BACKUPS" "$lane"
	checksum="$(verify_file "$SAVE")" || die session_failed "fresh save does not verify: $SAVE"
	HISTORY+=("$checksum")
	SAVE_INDEXES+=("$index")
	SAVE_NAMES+=("$(basename "$SAVE")")
	SAVE_CHECKSUMS+=("$checksum")
	note 'RESTORE_DRILL_SAVE index=%d lane=%d checksum=%s\n' "$index" "$lane" "$checksum"
	index=$((index + 1))
	lane=$((lane + LANE_SPACING))
done
step chain "chain saves=$SAVES keep=$KEEP_BACKUPS"

# 3. Prove rotation order by checksum before trusting any restore.
index=0
while [[ "$index" -lt "$KEEP_BACKUPS" ]]; do
	path="$(backup_path "$SAVE" "$index")"
	[[ -f "$path" ]] || die missing_backup "rotation did not produce $path"
	checksum="$(verify_file "$path")" || die unreadable_backup "rotated backup does not verify: $path"
	expected="${HISTORY[$((SAVES - 2 - index))]}"
	[[ "$checksum" == "$expected" ]] ||
		die rotation_order "$(basename "$path") checksum $checksum != expected $expected"
	BACKUP_INDEXES+=("$index")
	BACKUP_NAMES+=("$(basename "$path")")
	BACKUP_CHECKSUMS+=("$checksum")
	note 'RESTORE_DRILL_BACKUP index=%d path=%s checksum=%s\n' \
		"$index" "$(basename "$path")" "$checksum"
	BACKUP_COUNT=$((BACKUP_COUNT + 1))
	index=$((index + 1))
done
step verified_backups "verified backups=$BACKUP_COUNT order=newest-first"

# 4. Corrupt the primary and require the server to refuse it.
corrupt_primary "$SAVE"
CORRUPT_REFUSALS=$((CORRUPT_REFUSALS + 1))
note 'RESTORE_DRILL_CORRUPT refusals=1 path=%s\n' "$SAVE"
step corrupt_primary "corrupt primary refused=1"

# 5. Restore the newest verified `.bak` exactly as docs/106 describes.
select_verified_backup "$SAVE" 0
picked_index="$SELECTED_INDEX"
picked_checksum="$SELECTED_CHECKSUM"
picked_path="$(backup_path "$SAVE" "$picked_index")"
quarantine_primary "$SAVE"
restore_copy "$SAVE" "$picked_path"
restored="$RESTORED_CHECKSUM"
[[ "$restored" == "$picked_checksum" ]] || die restore_failed "newest restore checksum mismatch"
[[ "$restored" == "${HISTORY[$((SAVES - 2))]}" ]] ||
	die rotation_order "newest restore is not the previous save"
RESTORE_ATTEMPTS+=(1)
RESTORE_BACKUPS+=("$(basename "$picked_path")")
RESTORE_CHECKSUMS+=("$restored")
note 'RESTORE_DRILL_RESTORE attempt=1 backup=%s checksum=%s verify=1\n' \
	"$(basename "$picked_path")" "$restored"
step restore_newest "restore newest=$(basename "$picked_path")"

# 6. Corrupt again and fall back to the next-older rotated backup.
corrupt_primary "$SAVE"
CORRUPT_REFUSALS=$((CORRUPT_REFUSALS + 1))
note 'RESTORE_DRILL_CORRUPT refusals=2 path=%s\n' "$SAVE"
step corrupt_restored "corrupt restored primary refused=1"
quarantine_primary "$SAVE" 1
select_verified_backup "$SAVE" 1
picked_index="$SELECTED_INDEX"
picked_checksum="$SELECTED_CHECKSUM"
picked_path="$(backup_path "$SAVE" "$picked_index")"
restore_copy "$SAVE" "$picked_path"
restored="$RESTORED_CHECKSUM"
[[ "$restored" == "$picked_checksum" ]] || die restore_failed "older restore checksum mismatch"
[[ "$restored" == "${HISTORY[$((SAVES - 3))]}" ]] ||
	die rotation_order "older restore is not the expected generation"
RESTORE_ATTEMPTS+=(2)
RESTORE_BACKUPS+=("$(basename "$picked_path")")
RESTORE_CHECKSUMS+=("$restored")
note 'RESTORE_DRILL_RESTORE attempt=2 backup=%s checksum=%s verify=1\n' \
	"$(basename "$picked_path")" "$restored"
step restore_next_older "restore next-older=$(basename "$picked_path")"

FINAL_CHECKSUM="$restored"
if [[ "$JSON" -eq 1 ]]; then
	emit_success_json
else
	printf 'RESTORE_DRILL status=ok steps=%d backups=%d corrupt=1 restore=1 verify=1 checksum=%s\n' \
		"$STEPS" "$BACKUP_COUNT" "$restored"
fi
