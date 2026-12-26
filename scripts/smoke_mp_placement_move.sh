#!/usr/bin/env bash
set -euo pipefail

# Completed-building move smoke for the 3D multiplayer placement tool.
#
# Seeds one content-addressed fixture library, generates a deterministic
# `--move-fixture` save per run (completed placements 1-3 with sites, open
# placement 4), starts a mayor server with that save, and drives the
# opt-in `--place-ui` path with a deterministic script:
#   select_building:1 (before placement tracking: interest-view record refused
#     locally as MOVE_NOT_COMPLETED)
#   select_building:999 (unknown record refused locally as
#     MOVE_UNKNOWN_PLACEMENT)
#   rotate:90;place at (16, 40) = exact idempotent place of completed fixture
#     building #2 (same tick, tracked authoritatively), then move:0,16;place
#     at (16, 56) = exact idempotent place of completed building #3.
#   select_building:2; move #2 onto #3 (authoritative PLACEMENT_OVERLAP
#     refusal with unchanged local checksums), move #2 to a clear cell with a
#     new rotation (authoritative move_building_result on the completed site,
#     refreshed interest view, render update), repeat the exact move
#     (idempotent success), cancel.
#
# `move_building` is sent only for a tracked placement; selection is cleared on
# every refusal and result. Both fresh runs must print identical
# `MP_PLACE_UI*`, placement, move, and done markers, and no local path may leak
# into client output. Readiness is a bounded poll of the server log; there are
# no fixed sleeps.

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"
FIXTURE_X="16"
FIXTURE_Z="40"
SCRIPT="select_building:1;select_building:999;rotate:90;place;move:0,16;place;select_building:2;move_building:16,56,0;select_building:2;move_building:32,40,180;select_building:2;move_building:32,40,180;cancel"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

cargo build --quiet --manifest-path "$ROOT/Cargo.toml" -p townsmith-server
"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null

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
	echo "placement-move smoke failed: fixture marker mismatch: $FIXTURE_LINE" >&2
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

run_block() {
	local name="$1"
	local port="$2"
	local prefix="$3"
	local save_path="$SMOKE_DIR/$name-world.json"
	local fixture_line
	local output
	local godot_status
	local ui_line
	local place_one
	local place_two
	local reject_line
	local move_one
	local move_two
	local move_done
	local done_line
	local client_done
	local move_lines=()
	local select_lines=()
	local select_refused_lines=()
	local placed_one_checksum
	local placed_checksum
	local placed_world_checksum
	local rejected_checksum
	local rejected_world_checksum
	local moved_checksum
	local moved_world_checksum
	local moved_checksum_two
	local moved_world_checksum_two
	local select_first
	local select_second
	local select_third

	fixture_line="$("$ROOT/target/debug/townsmith-server" --move-fixture "$save_path")"
	if [[ ! "$fixture_line" =~ ^SERVER_MOVE_FIXTURE\ status=ok\ placed=4\ completed=3\ incomplete=1\ placement_checksum=[0-9a-f]{16}\ checksum=[0-9a-f]{16}$ ]]; then
		echo "placement-move smoke ($name) failed: fixture marker mismatch: $fixture_line" >&2
		exit 1
	fi

	start_server "$port" --load "$save_path" --save "$save_path"

	set +e
	output="$(timeout 60s env -u DISPLAY -u WAYLAND_DISPLAY \
		"$GODOT_BIN" --headless --path "$ROOT/godot" res://mp_world_client.tscn -- \
		--smoke --fixture-world --port "$port" --place-ui --library "$FIXTURE_DIR" \
		--place-ui-script "$SCRIPT" \
		--place-x "$FIXTURE_X" --place-z "$FIXTURE_Z" 2>&1)"
	godot_status=$?
	set -e
	printf '%s\n' "$output" >&2

	if [[ $godot_status -ne 0 ]]; then
		echo "placement-move smoke ($name) failed: Godot exited with status $godot_status" >&2
		exit 1
	fi
	if grep -q '^MP_WORLD_CLIENT status=fail ' <<<"$output"; then
		echo "placement-move smoke ($name) failed: client reported a failure" >&2
		exit 1
	fi
	if grep -Eq '/(tmp|media)/' <<<"$output"; then
		echo "placement-move smoke ($name) failed: client output leaked a filesystem path" >&2
		exit 1
	fi

	ui_line="$(grep '^MP_PLACE_UI status=ok ' <<<"$output" | tail -1 || true)"
	mapfile -t select_lines < <(grep '^MP_PLACE_UI_SELECT status=ok ' <<<"$output")
	mapfile -t select_refused_lines < <(grep '^MP_PLACE_UI_SELECT_REFUSED status=ok ' <<<"$output")
	place_one="$(grep '^MP_PLACE_UI_PLACE status=ok ' <<<"$output" | sed -n '1p' || true)"
	place_two="$(grep '^MP_PLACE_UI_PLACE status=ok ' <<<"$output" | sed -n '2p' || true)"
	reject_line="$(grep '^MP_PLACE_UI_MOVE_REJECT status=ok ' <<<"$output" | tail -1 || true)"
	mapfile -t move_lines < <(grep '^MP_PLACE_UI_MOVE status=ok ' <<<"$output")
	move_done="$(grep '^MP_PLACE_UI_MOVE_DONE status=ok ' <<<"$output" | tail -1 || true)"
	done_line="$(grep '^MP_PLACE_UI_DONE status=ok ' <<<"$output" | tail -1 || true)"
	client_done="$(grep '^MP_WORLD_CLIENT_DONE status=ok ' <<<"$output" | tail -1 || true)"

	if [[ -z "$ui_line" || -z "$place_one" || -z "$place_two" || -z "$reject_line" ||
		-z "$move_done" || -z "$done_line" || -z "$client_done" ||
		${#move_lines[@]} -ne 2 || ${#select_lines[@]} -ne 3 ||
		${#select_refused_lines[@]} -ne 2 ]]; then
		echo "placement-move smoke ($name) failed: missing or duplicated UI markers" >&2
		exit 1
	fi
	if [[ "$(grep -c '^MP_PLACE_UI_REJECT ' <<<"$output" || true)" != "0" ]]; then
		echo "placement-move smoke ($name) failed: move refusal printed a placement reject" >&2
		exit 1
	fi

	if [[ ! "$ui_line" =~ ^MP_PLACE_UI\ status=ok\ mode=ui\ entries=1\ selected=0\ id=local:client_smoke_house\ hash=blake3:[0-9a-f]{64}\ bounds=3\.2,3\.2,3\.2\ footprint=3\.2,3\.2\ library_checksum=[0-9a-f]{16}$ ]]; then
		echo "placement-move smoke ($name) catalog marker mismatch: $ui_line" >&2
		exit 1
	fi
	if [[ "${select_refused_lines[0]}" != "MP_PLACE_UI_SELECT_REFUSED status=ok id=1 code=MOVE_NOT_COMPLETED" ]]; then
		echo "placement-move smoke ($name) non-completed selection mismatch: ${select_refused_lines[0]}" >&2
		exit 1
	fi
	if [[ "${select_refused_lines[1]}" != "MP_PLACE_UI_SELECT_REFUSED status=ok id=999 code=MOVE_UNKNOWN_PLACEMENT" ]]; then
		echo "placement-move smoke ($name) unknown selection mismatch: ${select_refused_lines[1]}" >&2
		exit 1
	fi
	select_first="${select_lines[0]}"
	select_second="${select_lines[1]}"
	select_third="${select_lines[2]}"
	if [[ "$select_first" != "MP_PLACE_UI_SELECT status=ok id=2 center=16.0,40.0 rotation=90" ||
		"$select_second" != "MP_PLACE_UI_SELECT status=ok id=2 center=16.0,40.0 rotation=90" ||
		"$select_third" != "MP_PLACE_UI_SELECT status=ok id=2 center=32.0,40.0 rotation=180" ]]; then
		echo "placement-move smoke ($name) selection markers mismatch" >&2
		printf '%s\n' "${select_lines[@]}" >&2
		exit 1
	fi

	if [[ ! "$place_one" =~ ^MP_PLACE_UI_PLACE\ status=ok\ index=0\ id=2\ hash=blake3:[0-9a-f]{64}\ center=16\.0,40\.0\ rotation=90\ footprint=3\.2,3\.2\ placement_checksum=[0-9a-f]{16}\ world_checksum=[0-9a-f]{16}\ tick=10$ ]]; then
		echo "placement-move smoke ($name) first place mismatch: $place_one" >&2
		exit 1
	fi
	if [[ ! "$place_two" =~ ^MP_PLACE_UI_PLACE\ status=ok\ index=0\ id=3\ hash=blake3:[0-9a-f]{64}\ center=16\.0,56\.0\ rotation=90\ footprint=3\.2,3\.2\ placement_checksum=[0-9a-f]{16}\ world_checksum=[0-9a-f]{16}\ tick=10$ ]]; then
		echo "placement-move smoke ($name) second place mismatch: $place_two" >&2
		exit 1
	fi

	placed_one_checksum="$(sed -n 's/.* placement_checksum=\([0-9a-f]\{16\}\).*/\1/p' <<<"$place_one")"
	placed_checksum="$(sed -n 's/.* placement_checksum=\([0-9a-f]\{16\}\).*/\1/p' <<<"$place_two")"
	placed_world_checksum="$(sed -n 's/.* world_checksum=\([0-9a-f]\{16\}\).*/\1/p' <<<"$place_two")"
	if [[ ! "$reject_line" =~ ^MP_PLACE_UI_MOVE_REJECT\ status=ok\ id=2\ x=16\.0\ z=56\.0\ rotation=0\ moved=0\ readonly=1\ prediction=0\ code=PLACEMENT_OVERLAP\ tick=10\ placement_checksum=[0-9a-f]{16}\ world_checksum=[0-9a-f]{16}$ ]]; then
		echo "placement-move smoke ($name) overlap refusal mismatch: $reject_line" >&2
		exit 1
	fi
	rejected_checksum="$(sed -n 's/.* placement_checksum=\([0-9a-f]\{16\}\).*/\1/p' <<<"$reject_line")"
	rejected_world_checksum="$(sed -n 's/.* world_checksum=\([0-9a-f]\{16\}\).*/\1/p' <<<"$reject_line")"
	if [[ "$rejected_checksum" != "$placed_one_checksum" || "$rejected_world_checksum" != "$placed_world_checksum" ]]; then
		echo "placement-move smoke ($name) failed: overlap refusal mutated local checksums" >&2
		exit 1
	fi

	move_one="${move_lines[0]}"
	move_two="${move_lines[1]}"
	if [[ "$move_one" != "$move_two" ]]; then
		echo "placement-move smoke ($name) failed: idempotent move markers differ" >&2
		exit 1
	fi
	if [[ ! "$move_one" =~ ^MP_PLACE_UI_MOVE\ status=ok\ id=2\ x=32\.0\ z=40\.0\ rotation=180\ moved=1\ readonly=0\ prediction=0\ charge=0\ code=none\ placement_checksum=[0-9a-f]{16}\ world_checksum=[0-9a-f]{16}\ tick=11\ placements=2$ ]]; then
		echo "placement-move smoke ($name) accepted move mismatch: $move_one" >&2
		exit 1
	fi
	moved_checksum="$(sed -n 's/.* placement_checksum=\([0-9a-f]\{16\}\).*/\1/p' <<<"$move_one")"
	moved_world_checksum="$(sed -n 's/.* world_checksum=\([0-9a-f]\{16\}\).*/\1/p' <<<"$move_one")"
	moved_checksum_two="$(sed -n 's/.* placement_checksum=\([0-9a-f]\{16\}\).*/\1/p' <<<"$move_two")"
	moved_world_checksum_two="$(sed -n 's/.* world_checksum=\([0-9a-f]\{16\}\).*/\1/p' <<<"$move_two")"
	if [[ "$moved_checksum" == "$placed_checksum" || "$moved_world_checksum" == "$placed_world_checksum" ]]; then
		echo "placement-move smoke ($name) failed: accepted move did not change checksums" >&2
		exit 1
	fi
	if [[ "$moved_checksum_two" != "$moved_checksum" || "$moved_world_checksum_two" != "$moved_world_checksum" ]]; then
		echo "placement-move smoke ($name) failed: idempotent repeat changed checksums" >&2
		exit 1
	fi

	if [[ ! "$move_done" =~ ^MP_PLACE_UI_MOVE_DONE\ status=ok\ tokens=8\ moved=2\ refused=3\ selected=0\ tick=11\ world_checksum=[0-9a-f]{16}$ ]]; then
		echo "placement-move smoke ($name) move done mismatch: $move_done" >&2
		exit 1
	fi
	if [[ ! "$done_line" =~ ^MP_PLACE_UI_DONE\ status=ok\ mode=ui\ actions=13\ accepted=2\ rejected=3\ placements=2\ selected=0\ error=-\ locks=0\ unlocks=0\ lock_checksum=[0-9a-f]{16}$ ]]; then
		echo "placement-move smoke ($name) done marker mismatch: $done_line" >&2
		exit 1
	fi
	if [[ ! "$client_done" =~ ^MP_WORLD_CLIENT_DONE\ status=ok\ session=session-[0-9a-f]{16}\ tick=11\ frames_sent=[0-9]+\ frames_received=[0-9]+$ ]]; then
		echo "placement-move smoke ($name) client done mismatch: $client_done" >&2
		exit 1
	fi

	printf '%s\n' "$fixture_line" >"$prefix.fixture"
	printf '%s\n' "$ui_line" >"$prefix.ui"
	printf '%s\n' "${select_refused_lines[0]}" >"$prefix.select_refused_1"
	printf '%s\n' "${select_refused_lines[1]}" >"$prefix.select_refused_999"
	printf '%s\n' "$select_first" >"$prefix.select_1"
	printf '%s\n' "$select_third" >"$prefix.select_after_move"
	printf '%s\n' "$place_one" >"$prefix.place_1"
	printf '%s\n' "$place_two" >"$prefix.place_2"
	printf '%s\n' "$reject_line" >"$prefix.reject"
	printf '%s\n' "$move_one" >"$prefix.move"
	printf '%s\n' "$move_done" >"$prefix.move_done"
	printf '%s\n' "$done_line" >"$prefix.done"
	printf '%s\n' "$client_done" >"$prefix.client_done"

	wait_for_log "$SERVER_LOG" "$SERVER_PID" "SERVER_LISTEN status=ok sessions=1 commands=19 " 10
	wait_for_exit "$SERVER_PID" 10
	stop_server
	if ! grep -Eq "SERVER_LISTEN status=ok sessions=1 commands=19 " "$SERVER_LOG"; then
		echo "placement-move smoke ($name) failed: server did not report one 21-command session" >&2
		cat "$SERVER_LOG" >&2
		exit 1
	fi
}

FIRST_PORT="$(pick_port "${MP_PLACEMENT_MOVE_PORT:-}")"
SECOND_PORT="$(pick_port "${MP_PLACEMENT_MOVE_SECOND_PORT:-}")"
for _ in 1 2 3 4 5; do
	[[ "$SECOND_PORT" != "$FIRST_PORT" ]] && break
	SECOND_PORT="$(pick_port "")"
done
if [[ "$SECOND_PORT" == "$FIRST_PORT" ]]; then
	echo "placement-move smoke failed: both runs selected port $FIRST_PORT" >&2
	exit 1
fi

run_block first "$FIRST_PORT" "$SMOKE_DIR/first"
run_block second "$SECOND_PORT" "$SMOKE_DIR/second"

for marker in fixture ui select_refused_1 select_refused_999 select_1 select_after_move place_1 place_2 reject move move_done done client_done; do
	if ! diff -u "$SMOKE_DIR/first.$marker" "$SMOKE_DIR/second.$marker"; then
		echo "placement-move smoke failed: $marker markers differ between runs" >&2
		exit 1
	fi
done

moved_placement_checksum="$(sed -n 's/.* placement_checksum=\([0-9a-f]\{16\}\).*/\1/p' "$SMOKE_DIR/first.move")"
moved_world_checksum="$(sed -n 's/.* world_checksum=\([0-9a-f]\{16\}\).*/\1/p' "$SMOKE_DIR/first.move")"
echo "MP_PLACE_UI_MOVE_SMOKE status=ok runs=2 id=2 moves=2 refused=3 placement_checksum=$moved_placement_checksum world_checksum=$moved_world_checksum commands=19"
