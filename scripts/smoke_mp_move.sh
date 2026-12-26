#!/usr/bin/env bash
set -euo pipefail

# Authoritative building-move smoke for the 3D multiplayer client.
#
# Writes a deterministic client fixture package into a temporary content-
# addressed library and starts a `townsmith-server --listen PORT --sessions 1
# --role mayor --blueprint-library LIB` per block:
#   baseline: no move flags on a fresh server -> unchanged 10/12 flow and no
#             MP_WORLD_MOVE marker
#   success:  generates a deterministic `--move-fixture` save per run
#             (placements 1-3 completed, placement 4 open), starts the server
#             with `--load/--save`, and runs `--fixture-world --move-id 1
#             --move-x 64 --move-z 32 --move-rotation 90` after the zero-view
#             probe -> MP_WORLD_MOVE status=ok, refreshed interest view,
#             12 commands/15 responses
#   refusal:  fresh server, `--place-hash ... --move-id 999` ->
#             MP_WORLD_MOVE status=refused code=MOVE_UNKNOWN_PLACEMENT, no
#             local mutation, 12/14 flow
#   incomplete: fresh server, place building 1 then move it ->
#             MP_WORLD_MOVE status=refused code=MOVE_NOT_COMPLETED, 12/14 flow
#
# Success, unknown-id refusal, and incomplete refusal each run twice on fresh
# servers and must produce identical markers and checksums. Readiness is a
# bounded poll of the server log; there are no fixed sleeps. This is a debug
# client integration, not a prediction/rollback path, move UI, benchmark gate,
# or the 1M render gate.

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"
FIXTURE_X="32"
FIXTURE_Z="32"
MOVE_X="64"
MOVE_Z="32"
MOVE_ROTATION="90"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

cargo build --quiet --manifest-path "$ROOT/Cargo.toml" -p townsmith-server

# Warm the Godot import cache once so every measured run has identical output.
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
# Polls the log until NEEDLE appears. Fails as soon as the server process is
# gone without writing it, so a bind failure or early exit is reported instead
# of waiting out the deadline.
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
print("timed out waiting for the server to exit", file=sys.stderr)
sys.exit(1)
PY
}

SMOKE_DIR="$(mktemp -d)"
SERVER_LOG="$(mktemp)"
SERVER_PID=""
FIXTURE_DIR="$SMOKE_DIR/library"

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

FIXTURE_LINE="$("$ROOT/target/debug/townsmith-server" --placement-fixture "$FIXTURE_DIR")"
if [[ ! "$FIXTURE_LINE" =~ ^SERVER_PLACEMENT_FIXTURE\ hash=blake3:[0-9a-f]{64}\ status=ok$ ]]; then
	echo "3D move smoke failed: fixture marker mismatch: $FIXTURE_LINE" >&2
	exit 1
fi
PLACE_HASH="${FIXTURE_LINE#SERVER_PLACEMENT_FIXTURE hash=}"
PLACE_HASH="${PLACE_HASH% status=ok}"
if [[ ! "$PLACE_HASH" =~ ^blake3:[0-9a-f]{64}$ ]]; then
	echo "3D move smoke failed: parsed fixture hash is invalid: $PLACE_HASH" >&2
	exit 1
fi

start_server() {
	local port="$1"
	shift
	: >"$SERVER_LOG"
	"$ROOT/target/debug/townsmith-server" --listen "$port" --sessions 1 --role mayor \
		--blueprint-library "$FIXTURE_DIR" "$@" >"$SERVER_LOG" 2>&1 &
	SERVER_PID=$!
	wait_for_log "$SERVER_LOG" "$SERVER_PID" "SERVER_LISTEN status=ok address=" 10
}

# run_client NAME PORT EXTRA_ARGS...
# Leaves the complete client output in CLIENT_OUTPUT.
CLIENT_OUTPUT=""
run_client() {
	local name="$1"
	local port="$2"
	shift 2
	local status

	set +e
	CLIENT_OUTPUT="$(timeout 60s env -u DISPLAY -u WAYLAND_DISPLAY \
		"$GODOT_BIN" --headless --path "$ROOT/godot" res://mp_world_client.tscn -- \
		--smoke --port "$port" "$@" 2>&1)"
	status=$?
	set -e
	printf '%s\n' "$CLIENT_OUTPUT" >&2

	if [[ $status -ne 0 ]]; then
		echo "3D move smoke ($name) failed: Godot exited with status $status" >&2
		exit 1
	fi
	if grep -q '^MP_WORLD_CLIENT status=fail ' <<<"$CLIENT_OUTPUT"; then
		echo "3D move smoke ($name) failed: client reported a failure" >&2
		exit 1
	fi
	if grep -E '^MP_' <<<"$CLIENT_OUTPUT" | grep -Eq '/(tmp|media)/'; then
		echo "3D move smoke ($name) failed: client marker leaked a filesystem path" >&2
		exit 1
	fi
}

# wait_for_server_session COMMANDS
wait_for_server_session() {
	local commands="$1"
	wait_for_log "$SERVER_LOG" "$SERVER_PID" "SERVER_LISTEN status=ok sessions=1 commands=$commands " 10
	wait_for_exit "$SERVER_PID" 10
	stop_server
	if ! grep -Eq "SERVER_LISTEN status=ok sessions=1 commands=$commands " "$SERVER_LOG"; then
		echo "3D move smoke failed: server did not report one $commands-command session" >&2
		cat "$SERVER_LOG" >&2
		exit 1
	fi
}

# run_baseline NAME PORT PREFIX
run_baseline() {
	local name="$1"
	local port="$2"
	local prefix="$3"
	local main_line
	local zero_line
	local done_line

	start_server "$port"
	run_client "$name" "$port"

	main_line="$(grep '^MP_WORLD_CLIENT status=ok ' <<<"$CLIENT_OUTPUT" | tail -1 || true)"
	zero_line="$(grep '^MP_WORLD_CLIENT_ZERO status=ok ' <<<"$CLIENT_OUTPUT" | tail -1 || true)"
	done_line="$(grep '^MP_WORLD_CLIENT_DONE status=ok ' <<<"$CLIENT_OUTPUT" | tail -1 || true)"
	if [[ -z "$main_line" || -z "$zero_line" || -z "$done_line" ]]; then
		echo "3D move smoke ($name) failed: missing baseline markers" >&2
		exit 1
	fi
	if grep -q '^MP_WORLD_MOVE ' <<<"$CLIENT_OUTPUT"; then
		echo "3D move smoke ($name) failed: baseline printed an MP_WORLD_MOVE marker" >&2
		exit 1
	fi
	if [[ ! "$main_line" =~ ^MP_WORLD_CLIENT\ status=ok\ tick=6\ population=3277\ balance=100000\ roads=6\ buildings=4\ truncated=false\ buildings_truncated=false\ checksum=[0-9a-f]{16}\ road_checksum=48aff8a44b921666\ building_checksum=a98d781faa5c1d5b\ rendered_roads=6\ rendered_buildings=4\ center=0\.0,0\.0\ radius=96\.0\ session=session-[0-9a-f]{16}$ ]]; then
		echo "3D move smoke ($name) baseline main marker mismatch: $main_line" >&2
		exit 1
	fi
	if [[ ! "$done_line" =~ ^MP_WORLD_CLIENT_DONE\ status=ok\ session=session-[0-9a-f]{16}\ tick=6\ frames_sent=10\ frames_received=12$ ]]; then
		echo "3D move smoke ($name) baseline done marker mismatch: $done_line" >&2
		exit 1
	fi
	printf '%s\n' "$main_line" >"$prefix.main"
	printf '%s\n' "$zero_line" >"$prefix.zero"
	printf '%s\n' "$done_line" >"$prefix.done"
	wait_for_server_session 10
}

# run_success NAME PORT PREFIX
run_success() {
	local name="$1"
	local port="$2"
	local prefix="$3"
	local fixture_path="$prefix.world.json"
	local fixture_line
	local fixture_placement_checksum
	local fixture_world_checksum
	local move_line
	local done_line
	local moved_placement_checksum
	local moved_world_checksum

	fixture_line="$("$ROOT/target/debug/townsmith-server" --move-fixture "$fixture_path")"
	if [[ ! "$fixture_line" =~ ^SERVER_MOVE_FIXTURE\ status=ok\ placed=4\ completed=3\ incomplete=1\ placement_checksum=[0-9a-f]{16}\ checksum=[0-9a-f]{16}$ ]]; then
		echo "3D move smoke ($name) failed: fixture marker mismatch: $fixture_line" >&2
		exit 1
	fi
	fixture_placement_checksum="$(sed -n 's/.* placement_checksum=\([0-9a-f]\{16\}\).*/\1/p' <<<"$fixture_line")"
	fixture_world_checksum="$(sed -n 's/.* checksum=\([0-9a-f]\{16\}\).*/\1/p' <<<"$fixture_line")"

	start_server "$port" --load "$fixture_path" --save "$fixture_path"
	run_client "$name" "$port" \
		--fixture-world --move-id 1 --move-x "$MOVE_X" --move-z "$MOVE_Z" \
		--move-rotation "$MOVE_ROTATION"

	move_line="$(grep '^MP_WORLD_MOVE status=ok ' <<<"$CLIENT_OUTPUT" | tail -1 || true)"
	done_line="$(grep '^MP_WORLD_CLIENT_DONE status=ok ' <<<"$CLIENT_OUTPUT" | tail -1 || true)"
	if [[ -z "$move_line" || -z "$done_line" ]]; then
		echo "3D move smoke ($name) failed: missing move or done marker" >&2
		exit 1
	fi
	if grep -q '^MP_WORLD_MOVE status=refused ' <<<"$CLIENT_OUTPUT"; then
		echo "3D move smoke ($name) failed: success run printed a refused move marker" >&2
		exit 1
	fi
	if grep -q '^MP_PLACEMENT ' <<<"$CLIENT_OUTPUT"; then
		echo "3D move smoke ($name) failed: fixture move run printed a placement marker" >&2
		exit 1
	fi

	if [[ ! "$move_line" =~ ^MP_WORLD_MOVE\ status=ok\ id=1\ x=64\.0\ z=32\.0\ rotation=90\ moved=1\ readonly=0\ prediction=0\ charge=0\ code=none\ placement_checksum=[0-9a-f]{16}\ world_checksum=[0-9a-f]{16}\ tick=11\ buildings=4\ rendered=4$ ]]; then
		echo "3D move smoke ($name) move marker mismatch: $move_line" >&2
		exit 1
	fi
	if [[ ! "$done_line" =~ ^MP_WORLD_CLIENT_DONE\ status=ok\ session=session-[0-9a-f]{16}\ tick=11\ frames_sent=12\ frames_received=15$ ]]; then
		echo "3D move smoke ($name) done marker mismatch: $done_line" >&2
		exit 1
	fi

	moved_placement_checksum="$(sed -n 's/.* placement_checksum=\([0-9a-f]\{16\}\).*/\1/p' <<<"$move_line")"
	moved_world_checksum="$(sed -n 's/.* world_checksum=\([0-9a-f]\{16\}\).*/\1/p' <<<"$move_line")"
	if [[ "$fixture_placement_checksum" == "$moved_placement_checksum" ]]; then
		echo "3D move smoke ($name) failed: placement checksum did not change after the move" >&2
		exit 1
	fi
	if [[ "$fixture_world_checksum" == "$moved_world_checksum" ]]; then
		echo "3D move smoke ($name) failed: world checksum did not change after the move" >&2
		exit 1
	fi

	printf '%s\n' "$fixture_line" >"$prefix.fixture"
	printf '%s\n' "$move_line" >"$prefix.move"
	printf '%s\n' "$done_line" >"$prefix.done"
	printf '%s\n' "$moved_placement_checksum" >"$prefix.placement_checksum"
	printf '%s\n' "$moved_world_checksum" >"$prefix.world_checksum"
	wait_for_server_session 12
}

# run_refusal NAME PORT PREFIX
run_refusal() {
	local name="$1"
	local port="$2"
	local prefix="$3"
	local placement_line
	local move_line
	local done_line

	start_server "$port"
	run_client "$name" "$port" \
		--place-hash "$PLACE_HASH" --place-x "$FIXTURE_X" --place-z "$FIXTURE_Z" \
		--move-id 999 --move-x "$MOVE_X" --move-z "$MOVE_Z"

	placement_line="$(grep '^MP_PLACEMENT status=ok ' <<<"$CLIENT_OUTPUT" | tail -1 || true)"
	move_line="$(grep '^MP_WORLD_MOVE status=refused ' <<<"$CLIENT_OUTPUT" | tail -1 || true)"
	done_line="$(grep '^MP_WORLD_CLIENT_DONE status=ok ' <<<"$CLIENT_OUTPUT" | tail -1 || true)"
	if [[ -z "$placement_line" || -z "$move_line" || -z "$done_line" ]]; then
		echo "3D move smoke ($name) failed: missing placement, refusal, or done marker" >&2
		exit 1
	fi
	if grep -q '^MP_WORLD_MOVE status=ok ' <<<"$CLIENT_OUTPUT"; then
		echo "3D move smoke ($name) failed: refusal run printed an accepted move marker" >&2
		exit 1
	fi

	if [[ ! "$placement_line" =~ ^MP_PLACEMENT\ status=ok\ id=1\ hash=blake3:[0-9a-f]{64}\ placement_checksum=[0-9a-f]{16}\ world_checksum=[0-9a-f]{16}\ center=32\.0,32\.0\ footprint=3\.2,3\.2\ tick=7$ ]]; then
		echo "3D move smoke ($name) placement marker mismatch: $placement_line" >&2
		exit 1
	fi
	if [[ ! "$move_line" =~ ^MP_WORLD_MOVE\ status=refused\ id=999\ x=64\.0\ z=32\.0\ rotation=0\ moved=0\ readonly=1\ prediction=0\ code=MOVE_UNKNOWN_PLACEMENT\ tick=7$ ]]; then
		echo "3D move smoke ($name) refusal marker mismatch: $move_line" >&2
		exit 1
	fi
	if [[ ! "$done_line" =~ ^MP_WORLD_CLIENT_DONE\ status=ok\ session=session-[0-9a-f]{16}\ tick=7\ frames_sent=12\ frames_received=14$ ]]; then
		echo "3D move smoke ($name) done marker mismatch: $done_line" >&2
		exit 1
	fi

	printf '%s\n' "$placement_line" >"$prefix.placement"
	printf '%s\n' "$move_line" >"$prefix.move"
	printf '%s\n' "$done_line" >"$prefix.done"
	wait_for_server_session 12
}

# run_incomplete_refusal NAME PORT PREFIX
run_incomplete_refusal() {
	local name="$1"
	local port="$2"
	local prefix="$3"
	local placement_line
	local move_line
	local done_line

	start_server "$port"
	run_client "$name" "$port" \
		--place-hash "$PLACE_HASH" --place-x "$FIXTURE_X" --place-z "$FIXTURE_Z" \
		--move-id 1 --move-x "$MOVE_X" --move-z "$MOVE_Z" --move-rotation "$MOVE_ROTATION"

	placement_line="$(grep '^MP_PLACEMENT status=ok ' <<<"$CLIENT_OUTPUT" | tail -1 || true)"
	move_line="$(grep '^MP_WORLD_MOVE status=refused ' <<<"$CLIENT_OUTPUT" | tail -1 || true)"
	done_line="$(grep '^MP_WORLD_CLIENT_DONE status=ok ' <<<"$CLIENT_OUTPUT" | tail -1 || true)"
	if [[ -z "$placement_line" || -z "$move_line" || -z "$done_line" ]]; then
		echo "3D move smoke ($name) failed: missing placement, incomplete refusal, or done marker" >&2
		exit 1
	fi
	if grep -q '^MP_WORLD_MOVE status=ok ' <<<"$CLIENT_OUTPUT"; then
		echo "3D move smoke ($name) failed: incomplete refusal run printed an accepted move marker" >&2
		exit 1
	fi

	if [[ ! "$placement_line" =~ ^MP_PLACEMENT\ status=ok\ id=1\ hash=blake3:[0-9a-f]{64}\ placement_checksum=[0-9a-f]{16}\ world_checksum=[0-9a-f]{16}\ center=32\.0,32\.0\ footprint=3\.2,3\.2\ tick=7$ ]]; then
		echo "3D move smoke ($name) placement marker mismatch: $placement_line" >&2
		exit 1
	fi
	if [[ ! "$move_line" =~ ^MP_WORLD_MOVE\ status=refused\ id=1\ x=64\.0\ z=32\.0\ rotation=90\ moved=0\ readonly=1\ prediction=0\ code=MOVE_NOT_COMPLETED\ tick=7$ ]]; then
		echo "3D move smoke ($name) incomplete refusal marker mismatch: $move_line" >&2
		exit 1
	fi
	if [[ ! "$done_line" =~ ^MP_WORLD_CLIENT_DONE\ status=ok\ session=session-[0-9a-f]{16}\ tick=7\ frames_sent=12\ frames_received=14$ ]]; then
		echo "3D move smoke ($name) done marker mismatch: $done_line" >&2
		exit 1
	fi

	printf '%s\n' "$placement_line" >"$prefix.placement"
	printf '%s\n' "$move_line" >"$prefix.move"
	printf '%s\n' "$done_line" >"$prefix.done"
	wait_for_server_session 12
}

# Pick distinct ports for the baseline, success (two runs), refusal (two runs),
# and incomplete refusal (two runs) blocks without fixed sleeps.
PORTS=()
while [[ ${#PORTS[@]} -lt 7 ]]; do
	CANDIDATE="$(pick_port "")"
	DUPLICATE=0
	for existing in "${PORTS[@]:-}"; do
		if [[ "$CANDIDATE" == "$existing" ]]; then
			DUPLICATE=1
			break
		fi
	done
	if [[ $DUPLICATE -eq 0 ]]; then
		PORTS+=("$CANDIDATE")
	fi
done

run_baseline baseline "${PORTS[0]}" "$SMOKE_DIR/baseline"
run_success first "${PORTS[1]}" "$SMOKE_DIR/first"
run_success second "${PORTS[2]}" "$SMOKE_DIR/second"
run_refusal first-refused "${PORTS[3]}" "$SMOKE_DIR/first_refused"
run_refusal second-refused "${PORTS[4]}" "$SMOKE_DIR/second_refused"
run_incomplete_refusal first-incomplete "${PORTS[5]}" "$SMOKE_DIR/first_incomplete"
run_incomplete_refusal second-incomplete "${PORTS[6]}" "$SMOKE_DIR/second_incomplete"

for marker in fixture move done placement_checksum world_checksum; do
	if ! diff -u "$SMOKE_DIR/first.$marker" "$SMOKE_DIR/second.$marker"; then
		echo "3D move smoke failed: success $marker markers differ between runs" >&2
		exit 1
	fi
done
for marker in placement move done; do
	if ! diff -u "$SMOKE_DIR/first_refused.$marker" "$SMOKE_DIR/second_refused.$marker"; then
		echo "3D move smoke failed: refusal $marker markers differ between runs" >&2
		exit 1
	fi
	if ! diff -u "$SMOKE_DIR/first_incomplete.$marker" "$SMOKE_DIR/second_incomplete.$marker"; then
		echo "3D move smoke failed: incomplete refusal $marker markers differ between runs" >&2
		exit 1
	fi
done

echo "MP_MOVE_SMOKE status=ok baseline_commands=10 success_runs=2 success_commands=12 refusal_runs=2 refusal_commands=12 incomplete_runs=2 incomplete_commands=12 id=1 placement_checksum=$(cat "$SMOKE_DIR/first.placement_checksum") world_checksum=$(cat "$SMOKE_DIR/first.world_checksum") refusal_code=MOVE_UNKNOWN_PLACEMENT incomplete_code=MOVE_NOT_COMPLETED"
