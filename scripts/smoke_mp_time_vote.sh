#!/usr/bin/env bash
set -euo pipefail

# 3D multiplayer world client time-vote smoke (`--time-vote`).
#
# Drives the real Godot client against fresh loopback `townsmith-server`
# instances and requires deterministic markers across repeated runs:
#
# 1. Pass (two sessions): the peer (`--time-vote-peer`) calls pause after the
#    main client is online, the main client casts yes, the server resolves the
#    vote as passed and pauses the world. The main client receives the passed
#    status, refreshes its authoritative snapshot (`paused=true`), and prints
#    `MP_TIME_VOTE status=ok mode=main ... state=passed ... paused=true ...`.
#    The peer keeps its open status but its refreshed snapshot also reads
#    `paused=true`, proving the client never predicts pause locally.
# 2. Refusal (one session): `call_pause` with one player online is rejected
#    with `vote.min_online`; the client records the deterministic
#    `MP_TIME_VOTE_REJECT` line, feeds the panel error, refreshes the snapshot
#    (`paused=false`), and finishes cleanly.
# 3. Cancel (two sessions, admin server): the admin client calls resume and
#    cancels the open vote; the server reports `cancelled`, the world stays
#    running, and the passive peer observes `paused=false` from its snapshot.
# 4. Fail-fast: malformed script actions, unknown `--time-vote*` flags, a
#    script without the enabling flag, a missing script value, and a duplicate
#    flag all fail before opening a socket.
#
# Trigger files (`wait:<path>`) coordinate the two clients; readiness is a
# bounded poll of each log/server log with no fixed sleeps. This is a debug
# client integration, not a production time-control UI or benchmark gate.

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

cargo build --quiet --manifest-path "$ROOT/Cargo.toml" -p townsmith-server

if [[ ! -d "$ROOT/godot/.godot" ]]; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1 || true
fi

pick_port() {
	if [[ -n "${1:-}" ]]; then
		printf '%s\n' "$1"
		return
	fi
	python3 - <<'PY'
import socket

with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as probe:
    probe.bind(("127.0.0.1", 0))
    print(probe.getsockname()[1])
PY
}

# wait_for_log LOG PID NEEDLE SECONDS
#
# Polls the log until NEEDLE appears. Fails as soon as the process is gone
# without writing it, so an early exit is reported instead of waiting out the
# deadline.
wait_for_log() {
	python3 - "$1" "$2" "$3" "$4" <<'PY'
import os
import sys
import time

log_path, pid_text, needle, seconds = sys.argv[1:5]
pid = int(pid_text)
deadline = time.monotonic() + float(seconds)
while time.monotonic() < deadline:
    try:
        with open(log_path, "r", encoding="utf-8", errors="replace") as handle:
            if needle in handle.read():
                sys.exit(0)
    except OSError:
        pass
    try:
        os.kill(pid, 0)
    except OSError:
        print(f"process exited before reporting `{needle}`", file=sys.stderr)
        sys.exit(1)
    time.sleep(0.02)
print(f"timed out waiting for `{needle}`", file=sys.stderr)
sys.exit(1)
PY
}

# wait_for_exit PID SECONDS
wait_for_exit() {
	python3 - "$1" "$2" <<'PY'
import os
import sys
import time

pid = int(sys.argv[1])
deadline = time.monotonic() + float(sys.argv[2])
while time.monotonic() < deadline:
    try:
        os.kill(pid, 0)
    except OSError:
        sys.exit(0)
    time.sleep(0.02)
print("timed out waiting for the process to exit", file=sys.stderr)
sys.exit(1)
PY
}

SMOKE_DIR="$(mktemp -d)"
SERVER_LOG="$(mktemp)"
SERVER_PID=""
MAIN_PID=""
PEER_PID=""

stop_server() {
	if [[ -n "$SERVER_PID" ]] && kill -0 "$SERVER_PID" 2>/dev/null; then
		kill "$SERVER_PID" 2>/dev/null || true
	fi
	if [[ -n "$SERVER_PID" ]]; then
		wait "$SERVER_PID" 2>/dev/null || true
	fi
	SERVER_PID=""
}

stop_client() {
	local pid="$1"
	if [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null; then
		kill "$pid" 2>/dev/null || true
	fi
	if [[ -n "$pid" ]]; then
		wait "$pid" 2>/dev/null || true
	fi
}

cleanup() {
	stop_client "$MAIN_PID"
	stop_client "$PEER_PID"
	stop_server
	rm -f "$SERVER_LOG"
	rm -rf "$SMOKE_DIR"
}
trap cleanup EXIT

start_server() {
	local port="$1"
	local sessions="$2"
	local role="$3"
	: >"$SERVER_LOG"
	"$ROOT/target/debug/townsmith-server" --listen "$port" --sessions "$sessions" \
		--role "$role" >"$SERVER_LOG" 2>&1 &
	SERVER_PID=$!
	wait_for_log "$SERVER_LOG" "$SERVER_PID" "SERVER_LISTEN status=ok address=" 10
}

assert_status_zero() {
	local label="$1"
	local status="$2"
	if [[ "$status" -ne 0 ]]; then
		echo "time-vote smoke ($label) failed: process exited with status $status" >&2
		exit 1
	fi
}

assert_no_fail_marker() {
	local label="$1"
	local log="$2"
	if grep -q '^MP_WORLD_CLIENT status=fail ' "$log"; then
		echo "time-vote smoke ($label) failed: client reported a failure" >&2
		cat "$log" >&2
		exit 1
	fi
}

assert_line() {
	local label="$1"
	local text="$2"
	local pattern="$3"
	if [[ ! "$text" =~ $pattern ]]; then
		echo "time-vote smoke ($label) marker mismatch: ${text:-missing}" >&2
		exit 1
	fi
}

assert_one_marker() {
	local label="$1"
	local log="$2"
	local prefix="$3"
	local count
	count="$(grep -c "^${prefix} " "$log" || true)"
	if [[ "$count" != "1" ]]; then
		echo "time-vote smoke ($label) failed: expected one ${prefix} marker, saw $count" >&2
		cat "$log" >&2
		exit 1
	fi
}

# run_pass NAME PORT PREFIX
#
# Two sessions: peer calls pause, main casts yes, both refresh snapshots.
run_pass() {
	local name="$1"
	local port="$2"
	local prefix="$3"
	local go_call="$SMOKE_DIR/$name.go_call"
	local go_open="$SMOKE_DIR/$name.go_open"
	local go_done="$SMOKE_DIR/$name.go_done"
	local peer_log="$SMOKE_DIR/$name.peer.log"
	local main_log="$SMOKE_DIR/$name.main.log"
	local main_status
	local peer_status
	local main_line
	local main_vote
	local peer_vote
	local main_step
	local peer_step
	local main_done
	local peer_done

	start_server "$port" 2 mayor

	timeout 60s env -u DISPLAY -u WAYLAND_DISPLAY \
		"$GODOT_BIN" --headless --path "$ROOT/godot" res://mp_world_client.tscn -- \
		--smoke --time-vote --time-vote-peer \
		--time-vote-script "wait:$go_call;call_pause;wait:$go_done" \
		--name voter --port "$port" --timeout-ms 30000 >"$peer_log" 2>&1 &
	PEER_PID=$!
	wait_for_log "$peer_log" "$PEER_PID" \
		"MP_TIME_VOTE_READY status=ready mode=peer player=voter" 15

	timeout 60s env -u DISPLAY -u WAYLAND_DISPLAY \
		"$GODOT_BIN" --headless --path "$ROOT/godot" res://mp_world_client.tscn -- \
		--smoke --time-vote --time-vote-script "wait:$go_open;yes" \
		--name caller --port "$port" --timeout-ms 30000 >"$main_log" 2>&1 &
	MAIN_PID=$!
	wait_for_log "$main_log" "$MAIN_PID" "MP_WORLD_CLIENT status=ok " 20

	: >"$go_call"
	wait_for_log "$peer_log" "$PEER_PID" \
		"MP_TIME_VOTE_STEP index=0 action=call_pause ok=1 vote_id=1 state=open target=pause yes=1 no=0 online=2 paused=false " 20
	: >"$go_open"
	wait_for_log "$main_log" "$MAIN_PID" "MP_TIME_VOTE status=ok mode=main " 20
	wait_for_exit "$MAIN_PID" 20
	set +e
	wait "$MAIN_PID"
	main_status=$?
	set -e
	MAIN_PID=""

	: >"$go_done"
	wait_for_log "$peer_log" "$PEER_PID" "MP_TIME_VOTE status=ok mode=peer " 20
	wait_for_exit "$PEER_PID" 20
	set +e
	wait "$PEER_PID"
	peer_status=$?
	set -e
	PEER_PID=""

	wait_for_log "$SERVER_LOG" "$SERVER_PID" \
		"SERVER_LISTEN status=ok sessions=2 commands=15 " 10
	wait_for_exit "$SERVER_PID" 10
	stop_server

	printf '%s\n' "=== $name main ===" >&2
	cat "$main_log" >&2
	printf '%s\n' "=== $name peer ===" >&2
	cat "$peer_log" >&2
	assert_status_zero "$name main" "$main_status"
	assert_status_zero "$name peer" "$peer_status"
	assert_no_fail_marker "$name main" "$main_log"
	assert_no_fail_marker "$name peer" "$peer_log"

	main_line="$(grep '^MP_WORLD_CLIENT status=ok ' "$main_log" | tail -1 || true)"
	main_vote="$(grep '^MP_TIME_VOTE status=ok mode=main ' "$main_log" | tail -1 || true)"
	main_step="$(grep '^MP_TIME_VOTE_STEP ' "$main_log" | tail -1 || true)"
	main_done="$(grep '^MP_WORLD_CLIENT_DONE status=ok ' "$main_log" | tail -1 || true)"
	peer_step="$(grep '^MP_TIME_VOTE_STEP ' "$peer_log" | tail -1 || true)"
	peer_vote="$(grep '^MP_TIME_VOTE status=ok mode=peer ' "$peer_log" | tail -1 || true)"
	peer_done="$(grep '^MP_WORLD_CLIENT_DONE status=ok ' "$peer_log" | tail -1 || true)"

	assert_one_marker "$name main" "$main_log" "MP_TIME_VOTE status=ok"
	assert_one_marker "$name peer" "$peer_log" "MP_TIME_VOTE status=ok"
	assert_one_marker "$name main" "$main_log" "MP_TIME_VOTE_STEP"
	assert_one_marker "$name peer" "$peer_log" "MP_TIME_VOTE_STEP"

	assert_line "$name main" "$main_line" \
		'^MP_WORLD_CLIENT status=ok tick=6 population=3277 balance=100000 roads=6 buildings=4 truncated=false buildings_truncated=false checksum=[0-9a-f]{16} road_checksum=48aff8a44b921666 building_checksum=a98d781faa5c1d5b rendered_roads=6 rendered_buildings=4 center=0\.0,0\.0 radius=96\.0 session=session-[0-9a-f]{16}(-[0-9]+)?$'
	assert_line "$name main step" "$main_step" \
		'^MP_TIME_VOTE_STEP index=0 action=yes ok=1 vote_id=1 state=passed target=pause yes=2 no=0 online=2 paused=true server_checksum=[0-9a-f]{16}$'
	assert_line "$name main vote" "$main_vote" \
		'^MP_TIME_VOTE status=ok mode=main actions=1 accepted=1 rejected=0 vote_id=1 state=passed action=pause initiator=voter yes=2 no=0 online=2 paused=true server_checksum=[0-9a-f]{16} checksum=[0-9a-f]{16}$'
	assert_line "$name main done" "$main_done" \
		'^MP_WORLD_CLIENT_DONE status=ok session=session-[0-9a-f]{16}(-[0-9]+)? tick=6 frames_sent=11 frames_received=13$'

	assert_line "$name peer step" "$peer_step" \
		'^MP_TIME_VOTE_STEP index=0 action=call_pause ok=1 vote_id=1 state=open target=pause yes=1 no=0 online=2 paused=false server_checksum=[0-9a-f]{16}$'
	# The peer's last status is still `open`, but its refreshed snapshot reads
	# paused=true: the marker's paused field comes from the snapshot only.
	assert_line "$name peer vote" "$peer_vote" \
		'^MP_TIME_VOTE status=ok mode=peer actions=1 accepted=1 rejected=0 vote_id=1 state=open action=pause initiator=voter yes=1 no=0 online=2 paused=true server_checksum=[0-9a-f]{16} checksum=[0-9a-f]{16}$'
	assert_line "$name peer done" "$peer_done" \
		'^MP_WORLD_CLIENT_DONE status=ok session=session-[0-9a-f]{16}(-[0-9]+)? tick=6 frames_sent=4 frames_received=5$'

	if ! grep -Eq "SERVER_LISTEN status=ok sessions=2 commands=15 " "$SERVER_LOG"; then
		echo "time-vote smoke ($name) failed: server did not report two sessions with 15 commands" >&2
		cat "$SERVER_LOG" >&2
		exit 1
	fi

	grep -E '^(MP_TIME_VOTE|MP_WORLD_CLIENT)' "$main_log" >"$prefix.main"
	grep -E '^(MP_TIME_VOTE|MP_WORLD_CLIENT)' "$peer_log" >"$prefix.peer"
}

# run_refusal NAME PORT PREFIX
#
# One session: a call is rejected with vote.min_online.
run_refusal() {
	local name="$1"
	local port="$2"
	local prefix="$3"
	local log="$SMOKE_DIR/$name.log"
	local status
	local reject_line
	local vote_line
	local main_line
	local done_line

	start_server "$port" 1 mayor
	set +e
	timeout 60s env -u DISPLAY -u WAYLAND_DISPLAY \
		"$GODOT_BIN" --headless --path "$ROOT/godot" res://mp_world_client.tscn -- \
		--smoke --time-vote --time-vote-script "call_pause" \
		--name solo --port "$port" --timeout-ms 30000 >"$log" 2>&1
	status=$?
	set -e
	printf '%s\n' "=== $name ===" >&2
	cat "$log" >&2
	assert_status_zero "$name" "$status"
	assert_no_fail_marker "$name" "$log"

	main_line="$(grep '^MP_WORLD_CLIENT status=ok ' "$log" | tail -1 || true)"
	reject_line="$(grep '^MP_TIME_VOTE_REJECT ' "$log" | tail -1 || true)"
	vote_line="$(grep '^MP_TIME_VOTE status=ok ' "$log" | tail -1 || true)"
	done_line="$(grep '^MP_WORLD_CLIENT_DONE status=ok ' "$log" | tail -1 || true)"

	assert_one_marker "$name" "$log" "MP_TIME_VOTE_REJECT"
	assert_one_marker "$name" "$log" "MP_TIME_VOTE status=ok"
	assert_line "$name main" "$main_line" \
		'^MP_WORLD_CLIENT status=ok tick=6 population=3277 balance=100000 roads=6 buildings=4 truncated=false buildings_truncated=false checksum=[0-9a-f]{16} road_checksum=48aff8a44b921666 building_checksum=a98d781faa5c1d5b rendered_roads=6 rendered_buildings=4 center=0\.0,0\.0 radius=96\.0 session=session-[0-9a-f]{16}$'
	assert_line "$name reject" "$reject_line" \
		'^MP_TIME_VOTE_REJECT index=0 action=call_pause code=vote\.min_online$'
	assert_line "$name vote" "$vote_line" \
		'^MP_TIME_VOTE status=ok mode=main actions=1 accepted=0 rejected=1 vote_id=0 state=none action=none initiator=none yes=0 no=0 online=0 paused=false server_checksum=none checksum=[0-9a-f]{16}$'
	assert_line "$name done" "$done_line" \
		'^MP_WORLD_CLIENT_DONE status=ok session=session-[0-9a-f]{16} tick=6 frames_sent=11 frames_received=13$'

	wait_for_log "$SERVER_LOG" "$SERVER_PID" \
		"SERVER_LISTEN status=ok sessions=1 commands=11 " 10
	wait_for_exit "$SERVER_PID" 10
	stop_server
	if ! grep -Eq "SERVER_LISTEN status=ok sessions=1 commands=11 " "$SERVER_LOG"; then
		echo "time-vote smoke ($name) failed: server did not report one 11-command session" >&2
		cat "$SERVER_LOG" >&2
		exit 1
	fi
	grep -E '^(MP_TIME_VOTE|MP_WORLD_CLIENT)' "$log" >"$prefix"
}

# run_cancel NAME PORT PREFIX
#
# Two sessions on an admin server: the admin calls resume then cancels it.
run_cancel() {
	local name="$1"
	local port="$2"
	local prefix="$3"
	local go_run="$SMOKE_DIR/$name.go_run"
	local go_hold="$SMOKE_DIR/$name.go_hold"
	local peer_log="$SMOKE_DIR/$name.peer.log"
	local main_log="$SMOKE_DIR/$name.main.log"
	local main_status
	local peer_status
	local main_step_open
	local main_step_cancel
	local main_line
	local peer_line
	local main_done
	local peer_done

	start_server "$port" 2 admin

	timeout 60s env -u DISPLAY -u WAYLAND_DISPLAY \
		"$GODOT_BIN" --headless --path "$ROOT/godot" res://mp_world_client.tscn -- \
		--smoke --time-vote --time-vote-peer \
		--time-vote-script "wait:$go_hold" \
		--name watcher --port "$port" --timeout-ms 30000 >"$peer_log" 2>&1 &
	PEER_PID=$!
	wait_for_log "$peer_log" "$PEER_PID" \
		"MP_TIME_VOTE_READY status=ready mode=peer player=watcher" 15

	timeout 60s env -u DISPLAY -u WAYLAND_DISPLAY \
		"$GODOT_BIN" --headless --path "$ROOT/godot" res://mp_world_client.tscn -- \
		--smoke --time-vote --time-vote-script "wait:$go_run;call_resume;cancel" \
		--name adminuser --port "$port" --timeout-ms 30000 >"$main_log" 2>&1 &
	MAIN_PID=$!
	wait_for_log "$main_log" "$MAIN_PID" "MP_WORLD_CLIENT status=ok " 20

	: >"$go_run"
	wait_for_log "$main_log" "$MAIN_PID" "MP_TIME_VOTE status=ok mode=main " 20
	wait_for_exit "$MAIN_PID" 20
	set +e
	wait "$MAIN_PID"
	main_status=$?
	set -e
	MAIN_PID=""

	: >"$go_hold"
	wait_for_log "$peer_log" "$PEER_PID" "MP_TIME_VOTE status=ok mode=peer " 20
	wait_for_exit "$PEER_PID" 20
	set +e
	wait "$PEER_PID"
	peer_status=$?
	set -e
	PEER_PID=""

	wait_for_log "$SERVER_LOG" "$SERVER_PID" \
		"SERVER_LISTEN status=ok sessions=2 commands=15 " 10
	wait_for_exit "$SERVER_PID" 10
	stop_server

	printf '%s\n' "=== $name main ===" >&2
	cat "$main_log" >&2
	printf '%s\n' "=== $name peer ===" >&2
	cat "$peer_log" >&2
	assert_status_zero "$name main" "$main_status"
	assert_status_zero "$name peer" "$peer_status"
	assert_no_fail_marker "$name main" "$main_log"
	assert_no_fail_marker "$name peer" "$peer_log"

	main_step_open="$(grep '^MP_TIME_VOTE_STEP index=0 ' "$main_log" | tail -1 || true)"
	main_step_cancel="$(grep '^MP_TIME_VOTE_STEP index=1 ' "$main_log" | tail -1 || true)"
	main_line="$(grep '^MP_TIME_VOTE status=ok mode=main ' "$main_log" | tail -1 || true)"
	main_done="$(grep '^MP_WORLD_CLIENT_DONE status=ok ' "$main_log" | tail -1 || true)"
	peer_line="$(grep '^MP_TIME_VOTE status=ok mode=peer ' "$peer_log" | tail -1 || true)"
	peer_done="$(grep '^MP_WORLD_CLIENT_DONE status=ok ' "$peer_log" | tail -1 || true)"

	assert_one_marker "$name main" "$main_log" "MP_TIME_VOTE status=ok"
	assert_one_marker "$name peer" "$peer_log" "MP_TIME_VOTE status=ok"
	assert_line "$name main open" "$main_step_open" \
		'^MP_TIME_VOTE_STEP index=0 action=call_resume ok=1 vote_id=1 state=open target=resume yes=1 no=0 online=2 paused=false server_checksum=[0-9a-f]{16}$'
	assert_line "$name main cancel" "$main_step_cancel" \
		'^MP_TIME_VOTE_STEP index=1 action=cancel ok=1 vote_id=1 state=cancelled target=resume yes=1 no=0 online=2 paused=false server_checksum=[0-9a-f]{16}$'
	assert_line "$name main vote" "$main_line" \
		'^MP_TIME_VOTE status=ok mode=main actions=2 accepted=2 rejected=0 vote_id=1 state=cancelled action=resume initiator=adminuser yes=1 no=0 online=2 paused=false server_checksum=[0-9a-f]{16} checksum=[0-9a-f]{16}$'
	assert_line "$name main done" "$main_done" \
		'^MP_WORLD_CLIENT_DONE status=ok session=session-[0-9a-f]{16}(-[0-9]+)? tick=6 frames_sent=12 frames_received=14$'
	assert_line "$name peer vote" "$peer_line" \
		'^MP_TIME_VOTE status=ok mode=peer actions=0 accepted=0 rejected=0 vote_id=0 state=none action=none initiator=none yes=0 no=0 online=0 paused=false server_checksum=none checksum=[0-9a-f]{16}$'
	assert_line "$name peer done" "$peer_done" \
		'^MP_WORLD_CLIENT_DONE status=ok session=session-[0-9a-f]{16}(-[0-9]+)? tick=6 frames_sent=3 frames_received=4$'

	if ! grep -Eq "SERVER_LISTEN status=ok sessions=2 commands=15 " "$SERVER_LOG"; then
		echo "time-vote smoke ($name) failed: server did not report two sessions with 15 commands" >&2
		cat "$SERVER_LOG" >&2
		exit 1
	fi

	grep -E '^(MP_TIME_VOTE|MP_WORLD_CLIENT)' "$main_log" >"$prefix.main"
	grep -E '^(MP_TIME_VOTE|MP_WORLD_CLIENT)' "$peer_log" >"$prefix.peer"
}

# run_failfast NAME EXPECTED_ERROR ARGS...
run_failfast() {
	local name="$1"
	local expected="$2"
	shift 2
	local output
	local status
	set +e
	output="$(timeout 20s env -u DISPLAY -u WAYLAND_DISPLAY \
		"$GODOT_BIN" --headless --path "$ROOT/godot" res://mp_world_client.tscn -- \
		--smoke --port 1 "$@" 2>&1)"
	status=$?
	set -e
	printf '%s\n' "=== failfast $name ===" >&2
	printf '%s\n' "$output" >&2
	if [[ "$status" -eq 0 ]]; then
		echo "time-vote failfast ($name) failed: expected non-zero exit" >&2
		exit 1
	fi
	if ! grep -Fq "MP_WORLD_CLIENT status=fail error=$expected " <<<"$output"; then
		echo "time-vote failfast ($name) failed: expected error=$expected" >&2
		exit 1
	fi
}

claim_port() {
	local port="${1:-}"
	local used
	local clash
	if [[ -n "$port" ]]; then
		for used in "${PORT_POOL[@]}"; do
			if [[ "$port" == "$used" ]]; then
				echo "time-vote smoke failed: duplicate explicit port $port" >&2
				exit 1
			fi
		done
	else
		clash=0
		for _ in 1 2 3 4 5 6 7 8; do
			port="$(pick_port "")"
			clash=0
			for used in "${PORT_POOL[@]}"; do
				if [[ "$port" == "$used" ]]; then
					clash=1
				fi
			done
			if [[ $clash -eq 0 ]]; then
				break
			fi
		done
		if [[ $clash -ne 0 ]]; then
			echo "time-vote smoke failed: could not allocate a unique port" >&2
			exit 1
		fi
	fi
	PORT_POOL+=("$port")
	printf '%s\n' "$port"
}

PORT_POOL=()
PASS_A_PORT="$(claim_port "${MP_TIME_VOTE_PASS_A_PORT:-}")"
PASS_B_PORT="$(claim_port "${MP_TIME_VOTE_PASS_B_PORT:-}")"
REFUSAL_A_PORT="$(claim_port "${MP_TIME_VOTE_REFUSAL_A_PORT:-}")"
REFUSAL_B_PORT="$(claim_port "${MP_TIME_VOTE_REFUSAL_B_PORT:-}")"
CANCEL_A_PORT="$(claim_port "${MP_TIME_VOTE_CANCEL_A_PORT:-}")"
CANCEL_B_PORT="$(claim_port "${MP_TIME_VOTE_CANCEL_B_PORT:-}")"

run_pass pass_a "$PASS_A_PORT" "$SMOKE_DIR/pass_a"
run_pass pass_b "$PASS_B_PORT" "$SMOKE_DIR/pass_b"
for marker in main peer; do
	if ! diff -u "$SMOKE_DIR/pass_a.$marker" "$SMOKE_DIR/pass_b.$marker"; then
		echo "time-vote pass smoke failed: $marker markers differ between runs" >&2
		exit 1
	fi
done

run_refusal refusal_a "$REFUSAL_A_PORT" "$SMOKE_DIR/refusal_a"
run_refusal refusal_b "$REFUSAL_B_PORT" "$SMOKE_DIR/refusal_b"
if ! diff -u "$SMOKE_DIR/refusal_a" "$SMOKE_DIR/refusal_b"; then
	echo "time-vote refusal smoke failed: markers differ between runs" >&2
	exit 1
fi

run_cancel cancel_a "$CANCEL_A_PORT" "$SMOKE_DIR/cancel_a"
run_cancel cancel_b "$CANCEL_B_PORT" "$SMOKE_DIR/cancel_b"
for marker in main peer; do
	if ! diff -u "$SMOKE_DIR/cancel_a.$marker" "$SMOKE_DIR/cancel_b.$marker"; then
		echo "time-vote cancel smoke failed: $marker markers differ between runs" >&2
		exit 1
	fi
done

run_failfast malformed_action time_vote_script_action_invalid \
	--time-vote --time-vote-script "bogus"
run_failfast unknown_flag time_vote_unknown_flag \
	--time-vote --time-vote-bogus
run_failfast script_without_flag time_vote_flag_missing \
	--time-vote-script "yes"
run_failfast missing_script_value time_vote_script_missing \
	--time-vote --time-vote-script
run_failfast duplicate_flag time_vote_flag_duplicate \
	--time-vote --time-vote
run_failfast empty_wait_path time_vote_script_wait_path_invalid \
	--time-vote --time-vote-script "wait:"

pass_checksum="$(sed -n 's/^MP_TIME_VOTE status=ok mode=main .* checksum=\([0-9a-f]\{16\}\)$/\1/p' "$SMOKE_DIR/pass_a.main")"
peer_checksum="$(sed -n 's/^MP_TIME_VOTE status=ok mode=peer .* checksum=\([0-9a-f]\{16\}\)$/\1/p' "$SMOKE_DIR/pass_a.peer")"
refusal_checksum="$(sed -n 's/^MP_TIME_VOTE status=ok mode=main .* checksum=\([0-9a-f]\{16\}\)$/\1/p' "$SMOKE_DIR/refusal_a")"
cancel_checksum="$(sed -n 's/^MP_TIME_VOTE status=ok mode=main .* checksum=\([0-9a-f]\{16\}\)$/\1/p' "$SMOKE_DIR/cancel_a.main")"
cancel_peer_checksum="$(sed -n 's/^MP_TIME_VOTE status=ok mode=peer .* checksum=\([0-9a-f]\{16\}\)$/\1/p' "$SMOKE_DIR/cancel_a.peer")"

if [[ "$pass_checksum" != "90a4fb4707c74048" ]]; then
	echo "time-vote pass smoke failed: main checksum '$pass_checksum' != '90a4fb4707c74048'" >&2
	exit 1
fi
if [[ "$peer_checksum" != "cc14eb9a5e097c62" ]]; then
	echo "time-vote pass smoke failed: peer checksum '$peer_checksum' != 'cc14eb9a5e097c62'" >&2
	exit 1
fi
if [[ "$refusal_checksum" != "cb8d026933bfd52c" ]]; then
	echo "time-vote refusal smoke failed: checksum '$refusal_checksum' != 'cb8d026933bfd52c'" >&2
	exit 1
fi
if [[ "$cancel_checksum" != "c50196fbb5035f4c" ]]; then
	echo "time-vote cancel smoke failed: main checksum '$cancel_checksum' != 'c50196fbb5035f4c'" >&2
	exit 1
fi
if [[ "$cancel_peer_checksum" != "bfbf927ca6b427b0" ]]; then
	echo "time-vote cancel smoke failed: peer checksum '$cancel_peer_checksum' != 'bfbf927ca6b427b0'" >&2
	exit 1
fi

echo "MP_TIME_VOTE_SMOKE status=ok pass_runs=2 refusal_runs=2 cancel_runs=2 failfast=6 pass_checksum=$pass_checksum peer_checksum=$peer_checksum refusal_checksum=$refusal_checksum cancel_checksum=$cancel_checksum cancel_peer_checksum=$cancel_peer_checksum"
