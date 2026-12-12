#!/usr/bin/env bash
# Rehearse the documented save-restore procedure against a real rotation chain.
#
#   ./scripts/restore_drill.sh [WORKDIR] [--keep]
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
# Marker: RESTORE_DRILL status=ok steps=<n> backups=<n> corrupt=1 restore=1
#         verify=1 checksum=<hex>
# Exit: 0 success, 2 usage/binary/session failure, 3 missing backup,
#       4 unreadable backup, 5 corrupt chain (no candidate verifies).
#
# See docs/106 - Rollback Runbook.md and docs/104 - Dedicated Server Runbook.md.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

SAVES=5
KEEP_BACKUPS=4
SEED=2026
LANE_SPACING=8
WORK_BASE=""
KEEP=0
SELF_TEST=0
DRILL_DIR=""
SERVER=""
CLIENT=""
STEPS=0
BACKUP_COUNT=0
HISTORY=()
SAVE=""

usage() {
	cat >&2 <<'EOF'
usage: restore_drill.sh [WORKDIR] [--keep]
       restore_drill.sh --self-test

  WORKDIR    base directory for the drill; a unique subdirectory is created
             and removed on success (default: $TMPDIR)
  --keep     keep the workspace on success (always kept on failure)
  --self-test  exercise the happy path and the three failure paths with a stub
               verifier; prints RESTORE_DRILL_SELFTEST status=ok cases=4
EOF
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
	printf 'RESTORE_DRILL status=error code=%s message=%s\n' "$code" "$*" >&2
	exit "$status"
}

die_usage() {
	echo "restore_drill: $1" >&2
	usage
	exit 2
}

trace() {
	local out="RESTORE_DRILL_CMD"
	local arg
	for arg in "$@"; do
		out+=" $(printf '%q' "$arg")"
	done
	printf '%s\n' "$out" >&2
}

step() {
	STEPS=$((STEPS + 1))
	printf 'RESTORE_DRILL_STEP step=%d %s\n' "$STEPS" "$1"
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

while [[ $# -gt 0 ]]; do
	case "$1" in
	--self-test)
		SELF_TEST=1
		shift
		;;
	--keep)
		KEEP=1
		shift
		;;
	-h | --help)
		usage
		exit 0
		;;
	--*)
		die_usage "unknown argument: $1"
		;;
	*)
		[[ -z "$WORK_BASE" ]] || die_usage "only one WORKDIR may be given"
		WORK_BASE="$1"
		shift
		;;
	esac
done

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
	printf 'RESTORE_DRILL_NOTE workspace=%s\n' "$DRILL_DIR"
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
# Prints "<index> <checksum>"; the caller derives the path.
select_verified_backup() {
	local save="$1" start_index="$2"
	local index="$start_index" path checksum seen=0
	while [[ "$index" -lt "$KEEP_BACKUPS" ]]; do
		path="$(backup_path "$save" "$index")"
		if [[ -f "$path" ]]; then
			seen=$((seen + 1))
			if checksum="$(verify_file "$path")"; then
				printf '%d %s\n' "$index" "$checksum"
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
	printf 'RESTORE_DRILL_QUARANTINE path=%s kept=1\n' "$target"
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
	printf '%s' "$restored"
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

	local cases=0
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
		local picked
		picked="$(select_verified_backup "$save" 0)"
		[[ "$picked" == "0 $want" ]] || exit 9
		quarantine_primary "$save" >/dev/null
		restored="$(restore_copy "$save" "$case_dir/world.json.bak")"
		[[ "$restored" == "$want" ]] || exit 9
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

	echo "RESTORE_DRILL_SELFTEST status=ok cases=$cases"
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

resolve_server
step "binary path=$SERVER"

prepare_workspace
printf 'RESTORE_DRILL_NOTE seed=%d saves=%d keep=%d\n' "$SEED" "$SAVES" "$KEEP_BACKUPS"

# 2. Build the rotation chain with one accepted road per session.
lane=0
index=0
while [[ "$index" -lt "$SAVES" ]]; do
	run_session "$SAVE" "$KEEP_BACKUPS" "$lane"
	checksum="$(verify_file "$SAVE")" || die session_failed "fresh save does not verify: $SAVE"
	HISTORY+=("$checksum")
	printf 'RESTORE_DRILL_SAVE index=%d lane=%d checksum=%s\n' "$index" "$lane" "$checksum"
	index=$((index + 1))
	lane=$((lane + LANE_SPACING))
done
step "chain saves=$SAVES keep=$KEEP_BACKUPS"

# 3. Prove rotation order by checksum before trusting any restore.
index=0
while [[ "$index" -lt "$KEEP_BACKUPS" ]]; do
	path="$(backup_path "$SAVE" "$index")"
	[[ -f "$path" ]] || die missing_backup "rotation did not produce $path"
	checksum="$(verify_file "$path")" || die unreadable_backup "rotated backup does not verify: $path"
	expected="${HISTORY[$((SAVES - 2 - index))]}"
	[[ "$checksum" == "$expected" ]] ||
		die rotation_order "$(basename "$path") checksum $checksum != expected $expected"
	printf 'RESTORE_DRILL_BACKUP index=%d path=%s checksum=%s\n' \
		"$index" "$(basename "$path")" "$checksum"
	BACKUP_COUNT=$((BACKUP_COUNT + 1))
	index=$((index + 1))
done
step "verified backups=$BACKUP_COUNT order=newest-first"

# 4. Corrupt the primary and require the server to refuse it.
corrupt_primary "$SAVE"
printf 'RESTORE_DRILL_CORRUPT refusals=1 path=%s\n' "$SAVE"
step "corrupt primary refused=1"

# 5. Restore the newest verified `.bak` exactly as docs/106 describes.
picked="$(select_verified_backup "$SAVE" 0)"
read -r picked_index picked_checksum <<<"$picked"
picked_path="$(backup_path "$SAVE" "$picked_index")"
quarantine_primary "$SAVE"
restored="$(restore_copy "$SAVE" "$picked_path")"
[[ "$restored" == "$picked_checksum" ]] || die restore_failed "newest restore checksum mismatch"
[[ "$restored" == "${HISTORY[$((SAVES - 2))]}" ]] ||
	die rotation_order "newest restore is not the previous save"
printf 'RESTORE_DRILL_RESTORE attempt=1 backup=%s checksum=%s verify=1\n' \
	"$(basename "$picked_path")" "$restored"
step "restore newest=$(basename "$picked_path")"

# 6. Corrupt again and fall back to the next-older rotated backup.
corrupt_primary "$SAVE"
printf 'RESTORE_DRILL_CORRUPT refusals=2 path=%s\n' "$SAVE"
step "corrupt restored primary refused=1"
quarantine_primary "$SAVE" 1
picked="$(select_verified_backup "$SAVE" 1)"
read -r picked_index picked_checksum <<<"$picked"
picked_path="$(backup_path "$SAVE" "$picked_index")"
restored="$(restore_copy "$SAVE" "$picked_path")"
[[ "$restored" == "$picked_checksum" ]] || die restore_failed "older restore checksum mismatch"
[[ "$restored" == "${HISTORY[$((SAVES - 3))]}" ]] ||
	die rotation_order "older restore is not the expected generation"
printf 'RESTORE_DRILL_RESTORE attempt=2 backup=%s checksum=%s verify=1\n' \
	"$(basename "$picked_path")" "$restored"
step "restore next-older=$(basename "$picked_path")"

printf 'RESTORE_DRILL status=ok steps=%d backups=%d corrupt=1 restore=1 verify=1 checksum=%s\n' \
	"$STEPS" "$BACKUP_COUNT" "$restored"
