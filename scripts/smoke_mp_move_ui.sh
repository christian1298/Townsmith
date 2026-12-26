#!/usr/bin/env bash
set -euo pipefail

# Authoritative building-move UI smoke for the 3D multiplayer client.
#
# Generates a deterministic fixture save per run with
# `townsmith-server --move-fixture PATH` (placements 1-3 completed, placement 4
# on an open construction site), starts a fresh mayor server with that save,
# and drives `mp_world_client.tscn --headless` with
# `--move-ui --move-ui-script`:
#   select:1;move:64,32;rotate:90;apply;apply;select:2;move:16,56;apply;
#   select:4;move:48,48;apply;select:999;select:1;move:70,30;rotate:180;cancel
# The script covers an accepted move, an idempotent exact repeat (same tick and
# checksums), an overlap refusal, the open-site `MOVE_NOT_COMPLETED` refusal on
# fixture placement 4, a local unknown-selection refusal without a wire command,
# and a pending target cancelled without sending. Tracked state changes only
# from validated results; refusals keep the previous state and checksums.
#
# Both fresh runs must print identical MP_MOVE_UI* and MP_WORLD_CLIENT*
# markers and exchange one 15-command session (hello, 6 roads, main interest,
# 4 move_building commands, 2 accepted refreshes, disconnect). A no-flag
# baseline run prints no MP_MOVE_UI marker, and fail-fast script/conflict probes
# refuse before any socket. Readiness is a bounded poll of the server log; no
# fixed sleeps.

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"
SCRIPT="select:1;move:64,32;rotate:90;apply;apply;select:2;move:16,56;apply;select:4;move:48,48;apply;select:999;select:1;move:70,30;rotate:180;cancel"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

cargo build --quiet --manifest-path "$ROOT/Cargo.toml" -p townsmith-server

# Warm the Godot import cache once so both measured runs have identical output.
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
        print(f"server exited before reporting `{needle}`", file=sys.stderr)
        sys.exit(1)
    time.sleep(0.02)
print(f"timed out waiting for `{needle}`", file=sys.stderr)
sys.exit(1)
PY
}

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
print("timed out waiting for the server to exit", file=sys.stderr)
sys.exit(1)
PY
}

SMOKE_DIR="$(mktemp -d)"
SERVER_LOG="$(mktemp)"
SERVER_PID=""

stop_server() {
	if [[ -n "$SERVER_PID" ]] && kill -0 "$SERVER_PID" 2>/dev/null; then
		kill "$SERVER_PID" 2>/dev/null || true
	fi
	if [[ -n "$SERVER_PID" ]]; then
		wait "$SERVER_PID" 2>/dev/null || true
	fi
	SERVER_PID=""
}

cleanup() {
	stop_server
	rm -f "$SERVER_LOG"
	rm -rf "$SMOKE_DIR"
}
trap cleanup EXIT

start_server() {
	local port="$1"
	shift
	: >"$SERVER_LOG"
	"$ROOT/target/debug/townsmith-server" --listen "$port" --sessions 1 "$@" >"$SERVER_LOG" 2>&1 &
	SERVER_PID=$!
	wait_for_log "$SERVER_LOG" "$SERVER_PID" "SERVER_LISTEN status=ok address=" 10
}

run_client() {
	local port="$1"
	shift
	CLIENT_OUTPUT="$(timeout 60s env -u DISPLAY -u WAYLAND_DISPLAY \
		"$GODOT_BIN" --headless --path "$ROOT/godot" res://mp_world_client.tscn -- \
		--smoke --port "$port" "$@" 2>&1)"
}

assert_client_clean() {
	local name="$1"
	local status="$2"
	if [[ $status -ne 0 ]]; then
		echo "MP move UI smoke ($name) failed: Godot exited with status $status" >&2
		exit 1
	fi
	if grep -q '^MP_WORLD_CLIENT status=fail ' <<<"$CLIENT_OUTPUT"; then
		echo "MP move UI smoke ($name) failed: client reported a failure" >&2
		exit 1
	fi
	if grep -E '^MP_' <<<"$CLIENT_OUTPUT" | grep -Eq '/(tmp|media)/'; then
		echo "MP move UI smoke ($name) failed: a client marker leaked a filesystem path" >&2
		exit 1
	fi
}

# run_move_block NAME PORT PREFIX
run_move_block() {
	local name="$1"
	local port="$2"
	local prefix="$3"
	local save_path="$SMOKE_DIR/$name-world.json"
	local fixture_line
	local fixture_placement_checksum
	local fixture_world_checksum
	local output
	local status
	local main_line
	local a11y_line
	local done_line
	local summary_line
	local result_lines=()
	local reject_lines=()
	local select_lines=()
	local select_refused_lines=()
	local pending_lines=()

	fixture_line="$("$ROOT/target/debug/townsmith-server" --move-fixture "$save_path")"
	if [[ ! "$fixture_line" =~ ^SERVER_MOVE_FIXTURE\ status=ok\ placed=4\ completed=3\ incomplete=1\ placement_checksum=[0-9a-f]{16}\ checksum=[0-9a-f]{16}$ ]]; then
		echo "MP move UI smoke ($name) failed: fixture marker mismatch: $fixture_line" >&2
		exit 1
	fi
	fixture_placement_checksum="$(sed -n 's/.* placement_checksum=\([0-9a-f]\{16\}\).*/\1/p' <<<"$fixture_line")"
	fixture_world_checksum="$(sed -n 's/.* checksum=\([0-9a-f]\{16\}\).*/\1/p' <<<"$fixture_line")"

	start_server "$port" --role mayor --load "$save_path" --save "$save_path"
	set +e
	run_client "$port" --move-ui --move-ui-script "$SCRIPT"
	status=$?
	set -e
	output="$CLIENT_OUTPUT"
	printf '%s\n' "$output" >&2
	assert_client_clean "$name" "$status"

	main_line="$(grep '^MP_WORLD_CLIENT status=ok ' <<<"$output" | tail -1 || true)"
	a11y_line="$(grep '^MP_MOVE_UI_A11Y status=ok ' <<<"$output" | tail -1 || true)"
	done_line="$(grep '^MP_WORLD_CLIENT_DONE status=ok ' <<<"$output" | tail -1 || true)"
	summary_line="$(grep '^MP_MOVE_UI status=ok ' <<<"$output" | tail -1 || true)"
	mapfile -t result_lines < <(grep '^MP_MOVE_UI_RESULT status=ok ' <<<"$output")
	mapfile -t reject_lines < <(grep '^MP_MOVE_UI_REJECT status=ok ' <<<"$output")
	mapfile -t select_lines < <(grep '^MP_MOVE_UI_SELECT status=ok ' <<<"$output")
	mapfile -t select_refused_lines < <(grep '^MP_MOVE_UI_SELECT_REFUSED status=ok ' <<<"$output")
	mapfile -t pending_lines < <(grep '^MP_MOVE_UI_PENDING status=ok ' <<<"$output")

	if [[ -z "$main_line" || -z "$a11y_line" || -z "$done_line" || -z "$summary_line" ||
		${#result_lines[@]} -ne 2 || ${#reject_lines[@]} -ne 2 ||
		${#select_lines[@]} -ne 4 || ${#select_refused_lines[@]} -ne 1 ||
		${#pending_lines[@]} -ne 6 ]]; then
		echo "MP move UI smoke ($name) failed: missing or duplicated move-UI markers" >&2
		exit 1
	fi

	if [[ ! "$main_line" =~ ^MP_WORLD_CLIENT\ status=ok\ tick=10\ population=9581\ balance=99880\ roads=6\ buildings=4\ truncated=false\ buildings_truncated=false\ checksum=[0-9a-f]{16}\ road_checksum=[0-9a-f]{16}\ building_checksum=[0-9a-f]{16}\ rendered_roads=6\ rendered_buildings=4\ center=0\.0,0\.0\ radius=96\.0\ session=session-[0-9a-f]{16}$ ]]; then
		echo "MP move UI smoke ($name) main marker mismatch: $main_line" >&2
		exit 1
	fi
	if [[ "$a11y_line" != "MP_MOVE_UI_A11Y status=ok checks=72" ]]; then
		echo "MP move UI smoke ($name) a11y marker mismatch: $a11y_line" >&2
		exit 1
	fi
	if [[ ! "$done_line" =~ ^MP_WORLD_CLIENT_DONE\ status=ok\ session=session-[0-9a-f]{16}\ tick=11\ frames_sent=15\ frames_received=18$ ]]; then
		echo "MP move UI smoke ($name) done marker mismatch: $done_line" >&2
		exit 1
	fi
	if [[ ! "${result_lines[0]}" =~ ^MP_MOVE_UI_RESULT\ status=ok\ id=1\ x=64\.0\ z=32\.0\ rotation=90\ changed=true\ charge=0\ blueprint_hash=blake3:[0-9a-f]{64}\ placement_checksum=([0-9a-f]{16})\ world_checksum=([0-9a-f]{16})\ tick=11$ ]]; then
		echo "MP move UI smoke ($name) first result mismatch: ${result_lines[0]}" >&2
		exit 1
	fi
	local first_placement_checksum="${BASH_REMATCH[1]}"
	local first_world_checksum="${BASH_REMATCH[2]}"
	if [[ ! "${result_lines[1]}" =~ ^MP_MOVE_UI_RESULT\ status=ok\ id=1\ x=64\.0\ z=32\.0\ rotation=90\ changed=false\ charge=0\ blueprint_hash=blake3:[0-9a-f]{64}\ placement_checksum=([0-9a-f]{16})\ world_checksum=([0-9a-f]{16})\ tick=11$ ]]; then
		echo "MP move UI smoke ($name) repeat result mismatch: ${result_lines[1]}" >&2
		exit 1
	fi
	if [[ "${BASH_REMATCH[1]}" != "$first_placement_checksum" ||
		"${BASH_REMATCH[2]}" != "$first_world_checksum" ]]; then
		echo "MP move UI smoke ($name) idempotent repeat changed checksums" >&2
		exit 1
	fi
	if [[ "$first_placement_checksum" == "$fixture_placement_checksum" ||
		"$first_world_checksum" == "$fixture_world_checksum" ]]; then
		echo "MP move UI smoke ($name) accepted move did not change checksums" >&2
		exit 1
	fi
	if [[ ! "${reject_lines[0]}" =~ ^MP_MOVE_UI_REJECT\ status=ok\ id=2\ x=16\.0\ z=56\.0\ rotation=0\ code=PLACEMENT_OVERLAP\ message=footprint\ overlaps\ placement\ 3\ current_x=16\.0\ current_z=40\.0\ current_rotation=-\ tick=11\ placement_checksum=-\ world_checksum=$first_world_checksum$ ]]; then
		echo "MP move UI smoke ($name) overlap refusal mismatch: ${reject_lines[0]}" >&2
		exit 1
	fi
	if [[ ! "${reject_lines[1]}" =~ ^MP_MOVE_UI_REJECT\ status=ok\ id=4\ x=48\.0\ z=48\.0\ rotation=0\ code=MOVE_NOT_COMPLETED\ message=placement\ 4\ has\ an\ incomplete\ construction\ site\ \(phase\ survey\)\ current_x=16\.0\ current_z=72\.0\ current_rotation=-\ tick=11\ placement_checksum=-\ world_checksum=$first_world_checksum$ ]]; then
		echo "MP move UI smoke ($name) incomplete refusal mismatch: ${reject_lines[1]}" >&2
		exit 1
	fi
	if [[ "${select_lines[0]}" != "MP_MOVE_UI_SELECT status=ok id=1 name=Client Smoke House center=16.0,16.0 rotation=- recipe=- count=4 index=0" ||
		"${select_lines[1]}" != "MP_MOVE_UI_SELECT status=ok id=2 name=Client Smoke House center=16.0,40.0 rotation=- recipe=- count=4 index=1" ||
		"${select_lines[2]}" != "MP_MOVE_UI_SELECT status=ok id=4 name=Client Smoke House center=16.0,72.0 rotation=- recipe=- count=4 index=3" ||
		"${select_lines[3]}" != "MP_MOVE_UI_SELECT status=ok id=1 name=Client Smoke House center=64.0,32.0 rotation=90 recipe=- count=4 index=0" ]]; then
		echo "MP move UI smoke ($name) select markers mismatch" >&2
		printf '%s\n' "${select_lines[@]}" >&2
		exit 1
	fi
	if [[ "${select_refused_lines[0]}" != "MP_MOVE_UI_SELECT_REFUSED status=ok id=999 code=MOVE_UNKNOWN_PLACEMENT" ]]; then
		echo "MP move UI smoke ($name) select refusal mismatch: ${select_refused_lines[0]}" >&2
		exit 1
	fi
	if [[ "${pending_lines[0]}" != "MP_MOVE_UI_PENDING status=ok id=1 x=64.0 z=32.0 rotation=0 applied=0" ||
		"${pending_lines[1]}" != "MP_MOVE_UI_PENDING status=ok id=1 x=64.0 z=32.0 rotation=90 applied=0" ||
		"${pending_lines[2]}" != "MP_MOVE_UI_PENDING status=ok id=2 x=16.0 z=56.0 rotation=0 applied=0" ||
		"${pending_lines[3]}" != "MP_MOVE_UI_PENDING status=ok id=4 x=48.0 z=48.0 rotation=0 applied=0" ||
		"${pending_lines[4]}" != "MP_MOVE_UI_PENDING status=ok id=1 x=70.0 z=30.0 rotation=90 applied=0" ||
		"${pending_lines[5]}" != "MP_MOVE_UI_PENDING status=ok id=1 x=70.0 z=30.0 rotation=180 applied=0" ]]; then
		echo "MP move UI smoke ($name) pending markers mismatch" >&2
		printf '%s\n' "${pending_lines[@]}" >&2
		exit 1
	fi
	if [[ ! "$summary_line" =~ ^MP_MOVE_UI\ status=ok\ id=1\ name=Client\ Smoke\ House\ center=64\.0,32\.0\ rotation=90\ pending_x=70\.0\ pending_z=30\.0\ pending_rotation=180\ actions=16\ accepted=2\ changed=1\ unchanged=1\ refused=2\ select_refused=1\ commands=4\ tick=11\ world_checksum=$first_world_checksum$ ]]; then
		echo "MP move UI smoke ($name) summary marker mismatch: $summary_line" >&2
		exit 1
	fi

	grep '^MP_' <<<"$output" >"$prefix.markers"
	printf '%s\n' "$fixture_line" >"$prefix.fixture"
	printf '%s\n' "$main_line" >"$prefix.main"
	printf '%s\n' "${result_lines[0]}" >"$prefix.result_change"
	printf '%s\n' "${result_lines[1]}" >"$prefix.result_repeat"
	printf '%s\n' "${reject_lines[0]}" >"$prefix.reject_overlap"
	printf '%s\n' "${reject_lines[1]}" >"$prefix.reject_incomplete"
	printf '%s\n' "${select_refused_lines[0]}" >"$prefix.select_refused"
	printf '%s\n' "${pending_lines[5]}" >"$prefix.pending_last"
	printf '%s\n' "$a11y_line" >"$prefix.a11y"
	printf '%s\n' "$summary_line" >"$prefix.summary"
	printf '%s\n' "$done_line" >"$prefix.done"

	wait_for_log "$SERVER_LOG" "$SERVER_PID" "SERVER_LISTEN status=ok sessions=1 commands=15 " 10
	wait_for_exit "$SERVER_PID" 10
	stop_server
	if ! grep -Eq "SERVER_LISTEN status=ok sessions=1 commands=15 " "$SERVER_LOG"; then
		echo "MP move UI smoke ($name) failed: server did not report one 15-command session" >&2
		cat "$SERVER_LOG" >&2
		exit 1
	fi
}

# run_baseline NAME PORT PREFIX
run_baseline() {
	local name="$1"
	local port="$2"
	local prefix="$3"
	local status
	local main_line
	local done_line

	start_server "$port" --role mayor
	set +e
	run_client "$port"
	status=$?
	set -e
	printf '%s\n' "$CLIENT_OUTPUT" >&2
	assert_client_clean "$name" "$status"
	if grep -q '^MP_MOVE_UI' <<<"$CLIENT_OUTPUT"; then
		echo "MP move UI smoke ($name) failed: no-flag baseline printed a move-UI marker" >&2
		exit 1
	fi
	main_line="$(grep '^MP_WORLD_CLIENT status=ok ' <<<"$CLIENT_OUTPUT" | tail -1 || true)"
	done_line="$(grep '^MP_WORLD_CLIENT_DONE status=ok ' <<<"$CLIENT_OUTPUT" | tail -1 || true)"
	if [[ ! "$main_line" =~ ^MP_WORLD_CLIENT\ status=ok\ tick=6\ population=3277\ balance=100000\ roads=6\ buildings=4\ truncated=false\ buildings_truncated=false\ checksum=[0-9a-f]{16}\ road_checksum=48aff8a44b921666\ building_checksum=a98d781faa5c1d5b\ rendered_roads=6\ rendered_buildings=4\ center=0\.0,0\.0\ radius=96\.0\ session=session-[0-9a-f]{16}$ ]]; then
		echo "MP move UI smoke ($name) baseline main marker mismatch: $main_line" >&2
		exit 1
	fi
	if [[ ! "$done_line" =~ ^MP_WORLD_CLIENT_DONE\ status=ok\ session=session-[0-9a-f]{16}\ tick=6\ frames_sent=10\ frames_received=12$ ]]; then
		echo "MP move UI smoke ($name) baseline done mismatch: $done_line" >&2
		exit 1
	fi
	printf '%s\n' "$main_line" >"$prefix.main"
	printf '%s\n' "$done_line" >"$prefix.done"

	wait_for_log "$SERVER_LOG" "$SERVER_PID" "SERVER_LISTEN status=ok sessions=1 commands=10 " 10
	wait_for_exit "$SERVER_PID" 10
	stop_server
	if ! grep -Eq "SERVER_LISTEN status=ok sessions=1 commands=10 saves=0 tick=6 checksum=6a238e448b0d0d76$" "$SERVER_LOG"; then
		echo "MP move UI smoke ($name) failed: baseline server did not report one 10-command session" >&2
		cat "$SERVER_LOG" >&2
		exit 1
	fi
}

# run_failfast LABEL SCRIPT ERROR_CODE
run_failfast() {
	local name="$1"
	local script="$2"
	local expected="$3"
	local status
	local fail_line

	set +e
	CLIENT_OUTPUT="$(timeout 30s env -u DISPLAY -u WAYLAND_DISPLAY \
		"$GODOT_BIN" --headless --path "$ROOT/godot" res://mp_world_client.tscn -- \
		--smoke --move-ui --move-ui-script "$script" 2>&1)"
	status=$?
	set -e
	if [[ $status -eq 0 ]]; then
		echo "MP move UI failfast ($name) unexpectedly succeeded" >&2
		printf '%s\n' "$CLIENT_OUTPUT" >&2
		exit 1
	fi
	if grep -q '^MP_MOVE_UI' <<<"$CLIENT_OUTPUT"; then
		echo "MP move UI failfast ($name) printed a move-UI marker" >&2
		exit 1
	fi
	fail_line="$(grep '^MP_WORLD_CLIENT status=fail ' <<<"$CLIENT_OUTPUT" | tail -1 || true)"
	if [[ ! "$fail_line" =~ ^MP_WORLD_CLIENT\ status=fail\ error=$expected\ session=.*\ frames_sent=0\ frames_received=0$ ]]; then
		echo "MP move UI failfast ($name) marker mismatch: ${fail_line:-missing}" >&2
		printf '%s\n' "$CLIENT_OUTPUT" >&2
		exit 1
	fi
	printf '%s\n' "$fail_line" >"$SMOKE_DIR/$name.fail"
}

# run_failfast_conflict LABEL ERROR_CODE
run_failfast_conflict() {
	local name="$1"
	local expected="$2"
	local status
	local fail_line

	set +e
	CLIENT_OUTPUT="$(timeout 30s env -u DISPLAY -u WAYLAND_DISPLAY \
		"$GODOT_BIN" --headless --path "$ROOT/godot" res://mp_world_client.tscn -- \
		--smoke --move-ui --move-ui-script "select:1;cancel" \
		--road-width-ui --road-width-ui-script "select:1;apply" 2>&1)"
	status=$?
	set -e
	if [[ $status -eq 0 ]]; then
		echo "MP move UI failfast ($name) unexpectedly succeeded" >&2
		printf '%s\n' "$CLIENT_OUTPUT" >&2
		exit 1
	fi
	fail_line="$(grep '^MP_WORLD_CLIENT status=fail ' <<<"$CLIENT_OUTPUT" | tail -1 || true)"
	if [[ ! "$fail_line" =~ ^MP_WORLD_CLIENT\ status=fail\ error=$expected\ session=.*\ frames_sent=0\ frames_received=0$ ]]; then
		echo "MP move UI failfast ($name) marker mismatch: ${fail_line:-missing}" >&2
		printf '%s\n' "$CLIENT_OUTPUT" >&2
		exit 1
	fi
	printf '%s\n' "$fail_line" >"$SMOKE_DIR/$name.fail"
}

FIRST_PORT="$(pick_port "${MP_MOVE_UI_PORT:-}")"
SECOND_PORT="$(pick_port "${MP_MOVE_UI_SECOND_PORT:-}")"
for _ in 1 2 3 4 5; do
	[[ "$SECOND_PORT" != "$FIRST_PORT" ]] && break
	SECOND_PORT="$(pick_port "")"
done
if [[ "$SECOND_PORT" == "$FIRST_PORT" ]]; then
	echo "MP move UI smoke failed: both runs selected port $FIRST_PORT" >&2
	exit 1
fi
BASELINE_PORT="$(pick_port "")"
for _ in 1 2 3 4 5; do
	[[ "$BASELINE_PORT" != "$FIRST_PORT" && "$BASELINE_PORT" != "$SECOND_PORT" ]] && break
	BASELINE_PORT="$(pick_port "")"
done
if [[ "$BASELINE_PORT" == "$FIRST_PORT" || "$BASELINE_PORT" == "$SECOND_PORT" ]]; then
	echo "MP move UI smoke failed: baseline port collided" >&2
	exit 1
fi

run_move_block first "$FIRST_PORT" "$SMOKE_DIR/first"
run_move_block second "$SECOND_PORT" "$SMOKE_DIR/second"

if ! diff -u "$SMOKE_DIR/first.markers" "$SMOKE_DIR/second.markers"; then
	echo "MP move UI smoke failed: marker streams differ between runs" >&2
	exit 1
fi
for marker in fixture main result_change result_repeat reject_overlap reject_incomplete select_refused pending_last a11y summary done; do
	if ! diff -u "$SMOKE_DIR/first.$marker" "$SMOKE_DIR/second.$marker"; then
		echo "MP move UI smoke failed: $marker markers differ between runs" >&2
		exit 1
	fi
done

run_baseline baseline "$BASELINE_PORT" "$SMOKE_DIR/baseline"
run_failfast script_empty "" move_ui_script_empty
run_failfast script_bad_action "jump" move_ui_script_action_invalid
run_failfast script_bad_select "select:0" move_ui_script_select_invalid
run_failfast script_bad_rotate "rotate:45" move_ui_script_rotate_invalid
run_failfast script_bad_move "move:1" move_ui_script_move_invalid
run_failfast_conflict conflict road_width_ui_conflict

final_world_checksum="$(sed -n 's/.* world_checksum=\([0-9a-f]\{16\}\).*/\1/p' "$SMOKE_DIR/first.summary")"
if [[ ! "$final_world_checksum" =~ ^[0-9a-f]{16}$ ]]; then
	echo "MP move UI smoke failed: missing final world checksum" >&2
	exit 1
fi
echo "MP_MOVE_UI_SMOKE status=ok runs=2 baseline=1 failfast=6 accepted=2 changed=1 unchanged=1 refused=2 select_refused=1 commands=15 tick=11 world_checksum=$final_world_checksum"
