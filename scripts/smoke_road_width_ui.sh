#!/usr/bin/env bash
set -euo pipefail

# Authoritative road-width UI smoke for the 3D multiplayer client.
#
# Drives `mp_world_client.tscn --headless` against fresh `townsmith-server`
# listeners on the normal live world (no fixture flags):
#   main mayor script:
#     select:1;increase x6 (6->12);apply;apply (changed=false);
#     decrease x4 (12->8);apply;increase (pending 9);cancel
#   viewer script (on a loaded world with the default six roads):
#     select:1;increase x6 (6->12);apply -> role.forbidden;cancel
#
# Both main runs must print identical MP_ROAD_WIDTH_UI* and MP_WORLD_CLIENT*
# markers and exchange one 15-command session (hello, 6 roads, main interest,
# 3 set_road_width, 3 accepted refreshes, disconnect). The two viewer runs must
# also match and exchange one 4-command session (hello, main interest, refused
# set_road_width, disconnect). A no-flag baseline prints no road-width marker,
# and three fail-fast script probes refuse before any socket. Readiness is a
# bounded poll of the server log; no fixed sleeps.

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"
MAIN_SCRIPT="select:1;increase;increase;increase;increase;increase;increase;apply;apply;decrease;decrease;decrease;decrease;apply;increase;cancel"
VIEWER_SCRIPT="select:1;increase;increase;increase;increase;increase;increase;apply;cancel"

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
		echo "MP road-width UI smoke ($name) failed: Godot exited with status $status" >&2
		exit 1
	fi
	if grep -q '^MP_WORLD_CLIENT status=fail ' <<<"$CLIENT_OUTPUT"; then
		echo "MP road-width UI smoke ($name) failed: client reported a failure" >&2
		exit 1
	fi
	if grep -E '^MP_' <<<"$CLIENT_OUTPUT" | grep -Eq '/(tmp|media)/'; then
		echo "MP road-width UI smoke ($name) failed: a client marker leaked a filesystem path" >&2
		exit 1
	fi
}

# Create one deterministic six-road world save used by the Viewer refusal runs.
# The no-flag baseline client populates the normal live world; the server writes
# the save on disconnect. Each viewer run loads its own copy.
run_seed_save() {
	local port
	local status
	port="$(pick_port "")"
	start_server "$port" --save "$SMOKE_DIR/seed-world.json"
	set +e
	run_client "$port"
	status=$?
	set -e
	assert_client_clean "seed" "$status"
	wait_for_log "$SERVER_LOG" "$SERVER_PID" "SERVER_LISTEN status=ok sessions=1 commands=10 saves=1 tick=6 checksum=6a238e448b0d0d76" 10
	wait_for_exit "$SERVER_PID" 10
	stop_server
	if [[ ! -s "$SMOKE_DIR/seed-world.json" ]]; then
		echo "MP road-width UI smoke (seed) failed: server did not write the seed save" >&2
		exit 1
	fi
}

# run_main_block NAME PORT PREFIX
run_main_block() {
	local name="$1"
	local port="$2"
	local prefix="$3"
	local status
	local main_line
	local a11y_line
	local done_line
	local summary_line
	local main_line_en
	local select_lines=()
	local pending_lines=()
	local result_lines=()
	local reject_lines=()

	start_server "$port" --role mayor
	set +e
	run_client "$port" --road-width-ui --road-width-ui-script "$MAIN_SCRIPT"
	status=$?
	set -e
	printf '%s\n' "$CLIENT_OUTPUT" >&2
	assert_client_clean "$name" "$status"

	main_line="$(grep '^MP_WORLD_CLIENT status=ok ' <<<"$CLIENT_OUTPUT" | tail -1 || true)"
	a11y_line="$(grep '^MP_ROAD_WIDTH_UI_A11Y status=ok ' <<<"$CLIENT_OUTPUT" | tail -1 || true)"
	done_line="$(grep '^MP_WORLD_CLIENT_DONE status=ok ' <<<"$CLIENT_OUTPUT" | tail -1 || true)"
	summary_line="$(grep '^MP_ROAD_WIDTH_UI status=ok ' <<<"$CLIENT_OUTPUT" | tail -1 || true)"
	main_line_en="$summary_line"
	mapfile -t select_lines < <(grep '^MP_ROAD_WIDTH_UI_SELECT status=ok ' <<<"$CLIENT_OUTPUT")
	mapfile -t pending_lines < <(grep '^MP_ROAD_WIDTH_UI_PENDING status=ok ' <<<"$CLIENT_OUTPUT")
	mapfile -t result_lines < <(grep '^MP_ROAD_WIDTH_UI_RESULT status=ok ' <<<"$CLIENT_OUTPUT")
	mapfile -t reject_lines < <(grep '^MP_ROAD_WIDTH_UI_REJECT status=ok ' <<<"$CLIENT_OUTPUT")

	if [[ -z "$main_line" || -z "$a11y_line" || -z "$done_line" || -z "$summary_line" ||
		${#select_lines[@]} -ne 1 || ${#pending_lines[@]} -ne 11 ||
		${#result_lines[@]} -ne 3 || ${#reject_lines[@]} -ne 0 ]]; then
		echo "MP road-width UI smoke ($name) failed: missing or duplicated road-width markers" >&2
		exit 1
	fi

	if [[ ! "$main_line" =~ ^MP_WORLD_CLIENT\ status=ok\ tick=6\ population=3277\ balance=100000\ roads=6\ buildings=4\ truncated=false\ buildings_truncated=false\ checksum=6a238e448b0d0d76\ road_checksum=48aff8a44b921666\ building_checksum=a98d781faa5c1d5b\ rendered_roads=6\ rendered_buildings=4\ center=0\.0,0\.0\ radius=96\.0\ session=session-[0-9a-f]{16}$ ]]; then
		echo "MP road-width UI smoke ($name) main marker mismatch: $main_line" >&2
		exit 1
	fi
	if [[ "$a11y_line" != "MP_ROAD_WIDTH_UI_A11Y status=ok checks=66" ]]; then
		echo "MP road-width UI smoke ($name) a11y marker mismatch: $a11y_line" >&2
		exit 1
	fi
	if [[ ! "$done_line" =~ ^MP_WORLD_CLIENT_DONE\ status=ok\ session=session-[0-9a-f]{16}\ tick=8\ frames_sent=15\ frames_received=19$ ]]; then
		echo "MP road-width UI smoke ($name) done marker mismatch: $done_line" >&2
		exit 1
	fi
	if [[ "${select_lines[0]}" != "MP_ROAD_WIDTH_UI_SELECT status=ok road_id=1 start=-64,0 end=64,0 width=6" ]]; then
		echo "MP road-width UI smoke ($name) select marker mismatch: ${select_lines[0]}" >&2
		exit 1
	fi
	if [[ "${pending_lines[0]}" != "MP_ROAD_WIDTH_UI_PENDING status=ok road_id=1 width=7 applied=0" ||
		"${pending_lines[5]}" != "MP_ROAD_WIDTH_UI_PENDING status=ok road_id=1 width=12 applied=0" ||
		"${pending_lines[10]}" != "MP_ROAD_WIDTH_UI_PENDING status=ok road_id=1 width=9 applied=0" ]]; then
		echo "MP road-width UI smoke ($name) pending marker mismatch" >&2
		printf '%s\n' "${pending_lines[@]}" >&2
		exit 1
	fi
	if [[ ! "${result_lines[0]}" =~ ^MP_ROAD_WIDTH_UI_RESULT\ status=ok\ road_id=1\ width_m=12\ changed=true\ road_checksum=[0-9a-f]{16}\ world_checksum=[0-9a-f]{16}\ tick=7$ ]]; then
		echo "MP road-width UI smoke ($name) first result mismatch: ${result_lines[0]}" >&2
		exit 1
	fi
	if [[ ! "${result_lines[1]}" =~ ^MP_ROAD_WIDTH_UI_RESULT\ status=ok\ road_id=1\ width_m=12\ changed=false\ road_checksum=[0-9a-f]{16}\ world_checksum=[0-9a-f]{16}\ tick=7$ ]]; then
		echo "MP road-width UI smoke ($name) idempotent result mismatch: ${result_lines[1]}" >&2
		exit 1
	fi
	if [[ ! "${result_lines[2]}" =~ ^MP_ROAD_WIDTH_UI_RESULT\ status=ok\ road_id=1\ width_m=8\ changed=true\ road_checksum=[0-9a-f]{16}\ world_checksum=[0-9a-f]{16}\ tick=8$ ]]; then
		echo "MP road-width UI smoke ($name) third result mismatch: ${result_lines[2]}" >&2
		exit 1
	fi
	if [[ ! "$summary_line" =~ ^MP_ROAD_WIDTH_UI\ status=ok\ road_id=1\ start=-64,0\ end=64,0\ current=8\ pending=9\ actions=16\ accepted=3\ changed=2\ unchanged=1\ refused=0\ commands=3\ tick=8\ world_checksum=[0-9a-f]{16}$ ]]; then
		echo "MP road-width UI smoke ($name) summary marker mismatch: $summary_line" >&2
		exit 1
	fi

	grep '^MP_' <<<"$CLIENT_OUTPUT" >"$prefix.markers"
	printf '%s\n' "$main_line" >"$prefix.main"
	printf '%s\n' "${select_lines[0]}" >"$prefix.select"
	printf '%s\n' "${pending_lines[0]}" >"$prefix.pending_first"
	printf '%s\n' "${pending_lines[10]}" >"$prefix.pending_last"
	printf '%s\n' "${result_lines[0]}" >"$prefix.result_change"
	printf '%s\n' "${result_lines[1]}" >"$prefix.result_idempotent"
	printf '%s\n' "${result_lines[2]}" >"$prefix.result_back"
	printf '%s\n' "$a11y_line" >"$prefix.a11y"
	printf '%s\n' "$main_line_en" >"$prefix.summary"
	printf '%s\n' "$done_line" >"$prefix.done"

	wait_for_log "$SERVER_LOG" "$SERVER_PID" "SERVER_LISTEN status=ok sessions=1 commands=15 " 10
	wait_for_exit "$SERVER_PID" 10
	stop_server
	if ! grep -Eq "SERVER_LISTEN status=ok sessions=1 commands=15 saves=0 tick=8 checksum=[0-9a-f]{16}$" "$SERVER_LOG"; then
		echo "MP road-width UI smoke ($name) failed: server did not report one 15-command session" >&2
		cat "$SERVER_LOG" >&2
		exit 1
	fi
}

# run_viewer_block NAME PORT PREFIX
run_viewer_block() {
	local name="$1"
	local port="$2"
	local prefix="$3"
	local save_copy="$SMOKE_DIR/$name-viewer.json"
	local status
	local main_line
	local a11y_line
	local done_line
	local summary_line
	local reject_line
	local reject_pattern='^MP_ROAD_WIDTH_UI_REJECT status=ok road_id=1 width_m=12 code=role\.forbidden message=`set_road_width` requires the mayor role; this session is viewer current_width=6 tick=6 world_checksum=6a238e448b0d0d76$'

	cp "$SMOKE_DIR/seed-world.json" "$save_copy"
	start_server "$port" --role viewer --load "$save_copy" --save "$save_copy"
	set +e
	run_client "$port" --skip-roads --road-width-ui --road-width-ui-script "$VIEWER_SCRIPT"
	status=$?
	set -e
	printf '%s\n' "$CLIENT_OUTPUT" >&2
	assert_client_clean "$name" "$status"

	main_line="$(grep '^MP_WORLD_CLIENT status=ok ' <<<"$CLIENT_OUTPUT" | tail -1 || true)"
	a11y_line="$(grep '^MP_ROAD_WIDTH_UI_A11Y status=ok ' <<<"$CLIENT_OUTPUT" | tail -1 || true)"
	done_line="$(grep '^MP_WORLD_CLIENT_DONE status=ok ' <<<"$CLIENT_OUTPUT" | tail -1 || true)"
	summary_line="$(grep '^MP_ROAD_WIDTH_UI status=ok ' <<<"$CLIENT_OUTPUT" | tail -1 || true)"
	reject_line="$(grep '^MP_ROAD_WIDTH_UI_REJECT status=ok ' <<<"$CLIENT_OUTPUT" | tail -1 || true)"
	if [[ -z "$reject_line" || "$(grep -c '^MP_ROAD_WIDTH_UI_REJECT status=ok ' <<<"$CLIENT_OUTPUT")" -ne 1 ]]; then
		echo "MP road-width UI smoke ($name) failed: expected exactly one reject marker" >&2
		exit 1
	fi

	if [[ ! "$main_line" =~ ^MP_WORLD_CLIENT\ status=ok\ tick=6\ population=3277\ balance=100000\ roads=6\ buildings=4\ truncated=false\ buildings_truncated=false\ checksum=6a238e448b0d0d76\ road_checksum=48aff8a44b921666\ building_checksum=a98d781faa5c1d5b\ rendered_roads=6\ rendered_buildings=4\ center=0\.0,0\.0\ radius=96\.0\ session=session-[0-9a-f]{16}$ ]]; then
		echo "MP road-width UI smoke ($name) main marker mismatch: $main_line" >&2
		exit 1
	fi
	if [[ "$a11y_line" != "MP_ROAD_WIDTH_UI_A11Y status=ok checks=66" ]]; then
		echo "MP road-width UI smoke ($name) a11y marker mismatch: $a11y_line" >&2
		exit 1
	fi
	if [[ ! "$done_line" =~ ^MP_WORLD_CLIENT_DONE\ status=ok\ session=session-[0-9a-f]{16}\ tick=6\ frames_sent=4\ frames_received=5$ ]]; then
		echo "MP road-width UI smoke ($name) done marker mismatch: $done_line" >&2
		exit 1
	fi
	if [[ ! "$reject_line" =~ $reject_pattern ]]; then
		echo "MP road-width UI smoke ($name) reject marker mismatch: $reject_line" >&2
		exit 1
	fi
	if [[ ! "$summary_line" =~ ^MP_ROAD_WIDTH_UI\ status=ok\ road_id=1\ start=-64,0\ end=64,0\ current=6\ pending=12\ actions=9\ accepted=0\ changed=0\ unchanged=0\ refused=1\ commands=1\ tick=6\ world_checksum=6a238e448b0d0d76$ ]]; then
		echo "MP road-width UI smoke ($name) summary marker mismatch: $summary_line" >&2
		exit 1
	fi

	grep '^MP_' <<<"$CLIENT_OUTPUT" >"$prefix.markers"
	printf '%s\n' "$main_line" >"$prefix.main"
	printf '%s\n' "$reject_line" >"$prefix.reject"
	printf '%s\n' "$a11y_line" >"$prefix.a11y"
	printf '%s\n' "$summary_line" >"$prefix.summary"
	printf '%s\n' "$done_line" >"$prefix.done"

	wait_for_log "$SERVER_LOG" "$SERVER_PID" "SERVER_LISTEN status=ok sessions=1 commands=4 " 10
	wait_for_exit "$SERVER_PID" 10
	stop_server
	if ! grep -Eq "SERVER_LISTEN status=ok sessions=1 commands=4 saves=1 tick=6 checksum=6a238e448b0d0d76$" "$SERVER_LOG"; then
		echo "MP road-width UI smoke ($name) failed: server did not report one 4-command viewer session" >&2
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
	if grep -q '^MP_ROAD_WIDTH_UI' <<<"$CLIENT_OUTPUT"; then
		echo "MP road-width UI smoke ($name) failed: no-flag baseline printed a road-width marker" >&2
		exit 1
	fi
	main_line="$(grep '^MP_WORLD_CLIENT status=ok ' <<<"$CLIENT_OUTPUT" | tail -1 || true)"
	done_line="$(grep '^MP_WORLD_CLIENT_DONE status=ok ' <<<"$CLIENT_OUTPUT" | tail -1 || true)"
	if [[ ! "$main_line" =~ ^MP_WORLD_CLIENT\ status=ok\ tick=6\ population=3277\ balance=100000\ roads=6\ buildings=4\ truncated=false\ buildings_truncated=false\ checksum=6a238e448b0d0d76\ road_checksum=48aff8a44b921666\ building_checksum=a98d781faa5c1d5b\ rendered_roads=6\ rendered_buildings=4\ center=0\.0,0\.0\ radius=96\.0\ session=session-[0-9a-f]{16}$ ]]; then
		echo "MP road-width UI smoke ($name) baseline main marker mismatch: $main_line" >&2
		exit 1
	fi
	if [[ ! "$done_line" =~ ^MP_WORLD_CLIENT_DONE\ status=ok\ session=session-[0-9a-f]{16}\ tick=6\ frames_sent=10\ frames_received=12$ ]]; then
		echo "MP road-width UI smoke ($name) baseline done mismatch: $done_line" >&2
		exit 1
	fi
	printf '%s\n' "$main_line" >"$prefix.main"
	printf '%s\n' "$done_line" >"$prefix.done"

	wait_for_log "$SERVER_LOG" "$SERVER_PID" "SERVER_LISTEN status=ok sessions=1 commands=10 " 10
	wait_for_exit "$SERVER_PID" 10
	stop_server
	if ! grep -Eq "SERVER_LISTEN status=ok sessions=1 commands=10 saves=0 tick=6 checksum=6a238e448b0d0d76$" "$SERVER_LOG"; then
		echo "MP road-width UI smoke ($name) failed: baseline server did not report one 10-command session" >&2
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
		--smoke --road-width-ui --road-width-ui-script "$script" 2>&1)"
	status=$?
	set -e
	if [[ $status -eq 0 ]]; then
		echo "MP road-width UI failfast ($name) unexpectedly succeeded" >&2
		printf '%s\n' "$CLIENT_OUTPUT" >&2
		exit 1
	fi
	if grep -q '^MP_ROAD_WIDTH_UI' <<<"$CLIENT_OUTPUT"; then
		echo "MP road-width UI failfast ($name) printed a road-width marker" >&2
		exit 1
	fi
	fail_line="$(grep '^MP_WORLD_CLIENT status=fail ' <<<"$CLIENT_OUTPUT" | tail -1 || true)"
	if [[ ! "$fail_line" =~ ^MP_WORLD_CLIENT\ status=fail\ error=$expected\ session=.*\ frames_sent=0\ frames_received=0$ ]]; then
		echo "MP road-width UI failfast ($name) marker mismatch: ${fail_line:-missing}" >&2
		printf '%s\n' "$CLIENT_OUTPUT" >&2
		exit 1
	fi
	printf '%s\n' "$fail_line" >"$SMOKE_DIR/$name.fail"
}

run_seed_save

FIRST_PORT="$(pick_port "${MP_ROAD_WIDTH_PORT:-}")"
SECOND_PORT="$(pick_port "${MP_ROAD_WIDTH_SECOND_PORT:-}")"
for _ in 1 2 3 4 5; do
	[[ "$SECOND_PORT" != "$FIRST_PORT" ]] && break
	SECOND_PORT="$(pick_port "")"
done
if [[ "$SECOND_PORT" == "$FIRST_PORT" ]]; then
	echo "MP road-width UI smoke failed: both main runs selected port $FIRST_PORT" >&2
	exit 1
fi
VIEWER_FIRST_PORT="$(pick_port "")"
for _ in 1 2 3 4 5; do
	[[ "$VIEWER_FIRST_PORT" != "$FIRST_PORT" && "$VIEWER_FIRST_PORT" != "$SECOND_PORT" ]] && break
	VIEWER_FIRST_PORT="$(pick_port "")"
done
if [[ "$VIEWER_FIRST_PORT" == "$FIRST_PORT" || "$VIEWER_FIRST_PORT" == "$SECOND_PORT" ]]; then
	echo "MP road-width UI smoke failed: viewer port collided" >&2
	exit 1
fi
VIEWER_SECOND_PORT="$(pick_port "")"
for _ in 1 2 3 4 5; do
	[[ "$VIEWER_SECOND_PORT" != "$FIRST_PORT" && "$VIEWER_SECOND_PORT" != "$SECOND_PORT" && "$VIEWER_SECOND_PORT" != "$VIEWER_FIRST_PORT" ]] && break
	VIEWER_SECOND_PORT="$(pick_port "")"
done
if [[ "$VIEWER_SECOND_PORT" == "$FIRST_PORT" || "$VIEWER_SECOND_PORT" == "$SECOND_PORT" || "$VIEWER_SECOND_PORT" == "$VIEWER_FIRST_PORT" ]]; then
	echo "MP road-width UI smoke failed: second viewer port collided" >&2
	exit 1
fi
BASELINE_PORT="$(pick_port "")"
for _ in 1 2 3 4 5; do
	[[ "$BASELINE_PORT" != "$FIRST_PORT" && "$BASELINE_PORT" != "$SECOND_PORT" && "$BASELINE_PORT" != "$VIEWER_FIRST_PORT" && "$BASELINE_PORT" != "$VIEWER_SECOND_PORT" ]] && break
	BASELINE_PORT="$(pick_port "")"
done
if [[ "$BASELINE_PORT" == "$FIRST_PORT" || "$BASELINE_PORT" == "$SECOND_PORT" || "$BASELINE_PORT" == "$VIEWER_FIRST_PORT" || "$BASELINE_PORT" == "$VIEWER_SECOND_PORT" ]]; then
	echo "MP road-width UI smoke failed: baseline port collided" >&2
	exit 1
fi

run_main_block first "$FIRST_PORT" "$SMOKE_DIR/first"
run_main_block second "$SECOND_PORT" "$SMOKE_DIR/second"
if ! diff -u "$SMOKE_DIR/first.markers" "$SMOKE_DIR/second.markers"; then
	echo "MP road-width UI smoke failed: main marker streams differ between runs" >&2
	exit 1
fi
for marker in main select pending_first pending_last result_change result_idempotent result_back a11y summary done; do
	if ! diff -u "$SMOKE_DIR/first.$marker" "$SMOKE_DIR/second.$marker"; then
		echo "MP road-width UI smoke failed: main $marker markers differ between runs" >&2
		exit 1
	fi
done

run_viewer_block viewer_first "$VIEWER_FIRST_PORT" "$SMOKE_DIR/viewer_first"
run_viewer_block viewer_second "$VIEWER_SECOND_PORT" "$SMOKE_DIR/viewer_second"
if ! diff -u "$SMOKE_DIR/viewer_first.markers" "$SMOKE_DIR/viewer_second.markers"; then
	echo "MP road-width UI smoke failed: viewer marker streams differ between runs" >&2
	exit 1
fi
for marker in main reject a11y summary done; do
	if ! diff -u "$SMOKE_DIR/viewer_first.$marker" "$SMOKE_DIR/viewer_second.$marker"; then
		echo "MP road-width UI smoke failed: viewer $marker markers differ between runs" >&2
		exit 1
	fi
done

run_baseline baseline "$BASELINE_PORT" "$SMOKE_DIR/baseline"
run_failfast script_empty "" road_width_ui_script_empty
run_failfast script_bad_action "jump" road_width_ui_script_action_invalid
run_failfast script_bad_select "select:0" road_width_ui_script_select_invalid

final_world_checksum="$(sed -n 's/.* world_checksum=\([0-9a-f]\{16\}\).*/\1/p' "$SMOKE_DIR/first.summary")"
if [[ ! "$final_world_checksum" =~ ^[0-9a-f]{16}$ ]]; then
	echo "MP road-width UI smoke failed: missing final world checksum" >&2
	exit 1
fi
echo "MP_ROAD_WIDTH_UI_SMOKE status=ok runs=2 viewer_runs=2 baseline=1 failfast=3 accepted=3 refused=1 commands=15 viewer_commands=4 tick=8 world_checksum=$final_world_checksum"
