#!/usr/bin/env bash
set -euo pipefail

# Authoritative workshop-recipe UI smoke for the 3D multiplayer client.
#
# Generates a deterministic fixture save per run with
# `townsmith-server --recipe-fixture PATH` (placement 1 = planks workshop,
# placement 2 = farm, placement 3 = no industry site), starts a fresh mayor
# server with that save, and drives `mp_world_client.tscn --headless` with
# `--recipe-ui --recipe-ui-script`:
#   select:1;recipe:clothing;apply;recipe:clothing;apply;recipe:planks;apply;
#   recipe:nope;apply;select:2;recipe:planks;apply;select:3;recipe:clothing;
#   apply;select:1;recipe:clothing;cancel
# The script covers an accepted switch (clothing), an idempotent same_recipe
# refusal, an accepted switch back (planks), an unknown_recipe refusal, a
# not_workshop refusal, an unknown_site refusal, and a pending recipe cancelled
# without applying (no extra command).
#
# Both fresh runs must print identical MP_RECIPE_UI* and MP_WORLD_CLIENT*
# markers and exchange one 17-command session (hello, 6 roads, main interest,
# 6 set_workshop_recipe, 2 accepted refreshes, disconnect). A no-flag baseline
# run prints no MP_RECIPE_UI marker, and three fail-fast script probes refuse
# before any socket. Readiness is a bounded poll of the server log; no fixed
# sleeps.

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"
SCRIPT="select:1;recipe:clothing;apply;recipe:clothing;apply;recipe:planks;apply;recipe:nope;apply;select:2;recipe:planks;apply;select:3;recipe:clothing;apply;select:1;recipe:clothing;cancel"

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
		echo "MP recipe UI smoke ($name) failed: Godot exited with status $status" >&2
		exit 1
	fi
	if grep -q '^MP_WORLD_CLIENT status=fail ' <<<"$CLIENT_OUTPUT"; then
		echo "MP recipe UI smoke ($name) failed: client reported a failure" >&2
		exit 1
	fi
	if grep -E '^MP_' <<<"$CLIENT_OUTPUT" | grep -Eq '/(tmp|media)/'; then
		echo "MP recipe UI smoke ($name) failed: a client marker leaked a filesystem path" >&2
		exit 1
	fi
}

# run_recipe_block NAME PORT PREFIX
run_recipe_block() {
	local name="$1"
	local port="$2"
	local prefix="$3"
	local save_path="$SMOKE_DIR/$name-world.json"
	local fixture_line
	local output
	local status
	local main_line
	local a11y_line
	local done_line
	local main_line_en
	local result_lines=()
	local reject_lines=()
	local select_lines=()
	local pending_lines=()

	fixture_line="$("$ROOT/target/debug/townsmith-server" --recipe-fixture "$save_path")"
	if [[ ! "$fixture_line" =~ ^SERVER_RECIPE_FIXTURE\ status=ok\ placed=3\ sites=2\ workshops=1\ checksum=[0-9a-f]{16}$ ]]; then
		echo "MP recipe UI smoke ($name) failed: fixture marker mismatch: $fixture_line" >&2
		exit 1
	fi

	start_server "$port" --role mayor --load "$save_path" --save "$save_path"
	set +e
	run_client "$port" --recipe-ui --recipe-ui-script "$SCRIPT"
	status=$?
	set -e
	output="$CLIENT_OUTPUT"
	printf '%s\n' "$output" >&2
	assert_client_clean "$name" "$status"

	main_line="$(grep '^MP_WORLD_CLIENT status=ok ' <<<"$output" | tail -1 || true)"
	a11y_line="$(grep '^MP_RECIPE_UI_A11Y status=ok ' <<<"$output" | tail -1 || true)"
	done_line="$(grep '^MP_WORLD_CLIENT_DONE status=ok ' <<<"$output" | tail -1 || true)"
	mapfile -t result_lines < <(grep '^MP_RECIPE_UI_RESULT status=ok ' <<<"$output")
	mapfile -t reject_lines < <(grep '^MP_RECIPE_UI_REJECT status=ok ' <<<"$output")
	mapfile -t select_lines < <(grep '^MP_RECIPE_UI_SELECT status=ok ' <<<"$output")
	mapfile -t pending_lines < <(grep '^MP_RECIPE_UI_PENDING status=ok ' <<<"$output")
	main_line_en="$(grep '^MP_RECIPE_UI status=ok ' <<<"$output" | tail -1 || true)"

	if [[ -z "$main_line" || -z "$a11y_line" || -z "$done_line" || -z "$main_line_en" ||
		${#result_lines[@]} -ne 2 || ${#reject_lines[@]} -ne 4 ||
		${#select_lines[@]} -ne 4 || ${#pending_lines[@]} -ne 7 ]]; then
		echo "MP recipe UI smoke ($name) failed: missing or duplicated recipe markers" >&2
		exit 1
	fi

	if [[ ! "$main_line" =~ ^MP_WORLD_CLIENT\ status=ok\ tick=9\ population=9581\ balance=99910\ roads=6\ buildings=3\ truncated=false\ buildings_truncated=false\ checksum=[0-9a-f]{16}\ road_checksum=[0-9a-f]{16}\ building_checksum=[0-9a-f]{16}\ rendered_roads=6\ rendered_buildings=3\ center=0\.0,0\.0\ radius=96\.0\ session=session-[0-9a-f]{16}$ ]]; then
		echo "MP recipe UI smoke ($name) main marker mismatch: $main_line" >&2
		exit 1
	fi
	if [[ "$a11y_line" != "MP_RECIPE_UI_A11Y status=ok checks=45" ]]; then
		echo "MP recipe UI smoke ($name) a11y marker mismatch: $a11y_line" >&2
		exit 1
	fi
	if [[ ! "$done_line" =~ ^MP_WORLD_CLIENT_DONE\ status=ok\ session=session-[0-9a-f]{16}\ tick=11\ frames_sent=17\ frames_received=20$ ]]; then
		echo "MP recipe UI smoke ($name) done marker mismatch: $done_line" >&2
		exit 1
	fi
	if [[ ! "${result_lines[0]}" =~ ^MP_RECIPE_UI_RESULT\ status=ok\ placement_id=1\ recipe_id=clothing\ recipe_name=Clothing\ site_count=2\ workshop_sites=1\ industry_checksum=[0-9a-f]{16}\ world_checksum=[0-9a-f]{16}\ tick=10$ ]]; then
		echo "MP recipe UI smoke ($name) first result mismatch: ${result_lines[0]}" >&2
		exit 1
	fi
	if [[ ! "${result_lines[1]}" =~ ^MP_RECIPE_UI_RESULT\ status=ok\ placement_id=1\ recipe_id=planks\ recipe_name=Planks\ site_count=2\ workshop_sites=1\ industry_checksum=[0-9a-f]{16}\ world_checksum=[0-9a-f]{16}\ tick=11$ ]]; then
		echo "MP recipe UI smoke ($name) second result mismatch: ${result_lines[1]}" >&2
		exit 1
	fi
	if [[ ! "${reject_lines[0]}" =~ ^MP_RECIPE_UI_REJECT\ status=ok\ placement_id=1\ recipe_id=clothing\ code=same_recipe\ message=workshop\ site\ already\ uses\ that\ recipe\ active_recipe=clothing\ tick=10\ world_checksum=[0-9a-f]{16}$ ]]; then
		echo "MP recipe UI smoke ($name) same_recipe refusal mismatch: ${reject_lines[0]}" >&2
		exit 1
	fi
	if [[ ! "${reject_lines[1]}" =~ ^MP_RECIPE_UI_REJECT\ status=ok\ placement_id=1\ recipe_id=nope\ code=unknown_recipe\ message=unknown\ workshop\ recipe\ active_recipe=planks\ tick=11\ world_checksum=[0-9a-f]{16}$ ]]; then
		echo "MP recipe UI smoke ($name) unknown_recipe refusal mismatch: ${reject_lines[1]}" >&2
		exit 1
	fi
	if [[ ! "${reject_lines[2]}" =~ ^MP_RECIPE_UI_REJECT\ status=ok\ placement_id=2\ recipe_id=planks\ code=not_workshop\ message=site\ is\ not\ a\ workshop\ active_recipe=-\ tick=11\ world_checksum=[0-9a-f]{16}$ ]]; then
		echo "MP recipe UI smoke ($name) not_workshop refusal mismatch: ${reject_lines[2]}" >&2
		exit 1
	fi
	if [[ ! "${reject_lines[3]}" =~ ^MP_RECIPE_UI_REJECT\ status=ok\ placement_id=3\ recipe_id=clothing\ code=unknown_site\ message=no\ industry\ site\ has\ placement\ id\ 3\ active_recipe=-\ tick=11\ world_checksum=[0-9a-f]{16}$ ]]; then
		echo "MP recipe UI smoke ($name) unknown_site refusal mismatch: ${reject_lines[3]}" >&2
		exit 1
	fi
	if [[ ! "$main_line_en" =~ ^MP_RECIPE_UI\ status=ok\ placement_id=1\ name=Client\ Smoke\ House\ current=planks\ pending=clothing\ actions=18\ accepted=2\ refused=4\ commands=6\ tick=11\ world_checksum=[0-9a-f]{16}$ ]]; then
		echo "MP recipe UI smoke ($name) summary marker mismatch: $main_line_en" >&2
		exit 1
	fi
	if [[ "${select_lines[0]}" != "MP_RECIPE_UI_SELECT status=ok placement_id=1 name=Client Smoke House recipe=planks" ||
		"${select_lines[1]}" != "MP_RECIPE_UI_SELECT status=ok placement_id=2 name=Client Smoke House recipe=-" ||
		"${select_lines[2]}" != "MP_RECIPE_UI_SELECT status=ok placement_id=3 name=Client Smoke House recipe=-" ||
		"${select_lines[3]}" != "MP_RECIPE_UI_SELECT status=ok placement_id=1 name=Client Smoke House recipe=planks" ]]; then
		echo "MP recipe UI smoke ($name) select markers mismatch" >&2
		printf '%s\n' "${select_lines[@]}" >&2
		exit 1
	fi
	if [[ "${pending_lines[6]}" != "MP_RECIPE_UI_PENDING status=ok placement_id=1 recipe=clothing applied=0" ]]; then
		echo "MP recipe UI smoke ($name) pending marker mismatch: ${pending_lines[6]}" >&2
		exit 1
	fi

	grep '^MP_' <<<"$output" >"$prefix.markers"
	printf '%s\n' "$fixture_line" >"$prefix.fixture"
	printf '%s\n' "$main_line" >"$prefix.main"
	printf '%s\n' "${result_lines[0]}" >"$prefix.result_1"
	printf '%s\n' "${result_lines[1]}" >"$prefix.result_2"
	printf '%s\n' "${reject_lines[0]}" >"$prefix.reject_same"
	printf '%s\n' "${reject_lines[1]}" >"$prefix.reject_unknown_recipe"
	printf '%s\n' "${reject_lines[2]}" >"$prefix.reject_not_workshop"
	printf '%s\n' "${reject_lines[3]}" >"$prefix.reject_unknown_site"
	printf '%s\n' "$a11y_line" >"$prefix.a11y"
	printf '%s\n' "$main_line_en" >"$prefix.summary"
	printf '%s\n' "$done_line" >"$prefix.done"

	wait_for_log "$SERVER_LOG" "$SERVER_PID" "SERVER_LISTEN status=ok sessions=1 commands=17 " 10
	wait_for_exit "$SERVER_PID" 10
	stop_server
	if ! grep -Eq "SERVER_LISTEN status=ok sessions=1 commands=17 " "$SERVER_LOG"; then
		echo "MP recipe UI smoke ($name) failed: server did not report one 17-command session" >&2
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

	start_server "$port"
	set +e
	run_client "$port"
	status=$?
	set -e
	printf '%s\n' "$CLIENT_OUTPUT" >&2
	assert_client_clean "$name" "$status"
	if grep -q '^MP_RECIPE_UI' <<<"$CLIENT_OUTPUT"; then
		echo "MP recipe UI smoke ($name) failed: no-flag baseline printed a recipe marker" >&2
		exit 1
	fi
	main_line="$(grep '^MP_WORLD_CLIENT status=ok ' <<<"$CLIENT_OUTPUT" | tail -1 || true)"
	done_line="$(grep '^MP_WORLD_CLIENT_DONE status=ok ' <<<"$CLIENT_OUTPUT" | tail -1 || true)"
	if [[ ! "$main_line" =~ ^MP_WORLD_CLIENT\ status=ok\ tick=6\ population=3277\ balance=100000\ roads=6\ buildings=4\ truncated=false\ buildings_truncated=false\ checksum=[0-9a-f]{16}\ road_checksum=48aff8a44b921666\ building_checksum=a98d781faa5c1d5b\ rendered_roads=6\ rendered_buildings=4\ center=0\.0,0\.0\ radius=96\.0\ session=session-[0-9a-f]{16}$ ]]; then
		echo "MP recipe UI smoke ($name) baseline main marker mismatch: $main_line" >&2
		exit 1
	fi
	if [[ ! "$done_line" =~ ^MP_WORLD_CLIENT_DONE\ status=ok\ session=session-[0-9a-f]{16}\ tick=6\ frames_sent=10\ frames_received=12$ ]]; then
		echo "MP recipe UI smoke ($name) baseline done mismatch: $done_line" >&2
		exit 1
	fi
	printf '%s\n' "$main_line" >"$prefix.main"
	printf '%s\n' "$done_line" >"$prefix.done"

	wait_for_log "$SERVER_LOG" "$SERVER_PID" "SERVER_LISTEN status=ok sessions=1 commands=10 " 10
	wait_for_exit "$SERVER_PID" 10
	stop_server
	if ! grep -Eq "SERVER_LISTEN status=ok sessions=1 commands=10 " "$SERVER_LOG"; then
		echo "MP recipe UI smoke ($name) failed: baseline server did not report one 10-command session" >&2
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
		--smoke --recipe-ui --recipe-ui-script "$script" 2>&1)"
	status=$?
	set -e
	if [[ $status -eq 0 ]]; then
		echo "MP recipe UI failfast ($name) unexpectedly succeeded" >&2
		printf '%s\n' "$CLIENT_OUTPUT" >&2
		exit 1
	fi
	if grep -q '^MP_RECIPE_UI' <<<"$CLIENT_OUTPUT"; then
		echo "MP recipe UI failfast ($name) printed a recipe marker" >&2
		exit 1
	fi
	fail_line="$(grep '^MP_WORLD_CLIENT status=fail ' <<<"$CLIENT_OUTPUT" | tail -1 || true)"
	if [[ ! "$fail_line" =~ ^MP_WORLD_CLIENT\ status=fail\ error=$expected\ session=.*\ frames_sent=0\ frames_received=0$ ]]; then
		echo "MP recipe UI failfast ($name) marker mismatch: ${fail_line:-missing}" >&2
		printf '%s\n' "$CLIENT_OUTPUT" >&2
		exit 1
	fi
	printf '%s\n' "$fail_line" >"$SMOKE_DIR/$name.fail"
}

FIRST_PORT="$(pick_port "${MP_RECIPE_PORT:-}")"
SECOND_PORT="$(pick_port "${MP_RECIPE_SECOND_PORT:-}")"
for _ in 1 2 3 4 5; do
	[[ "$SECOND_PORT" != "$FIRST_PORT" ]] && break
	SECOND_PORT="$(pick_port "")"
done
if [[ "$SECOND_PORT" == "$FIRST_PORT" ]]; then
	echo "MP recipe UI smoke failed: both runs selected port $FIRST_PORT" >&2
	exit 1
fi
BASELINE_PORT="$(pick_port "")"
for _ in 1 2 3 4 5; do
	[[ "$BASELINE_PORT" != "$FIRST_PORT" && "$BASELINE_PORT" != "$SECOND_PORT" ]] && break
	BASELINE_PORT="$(pick_port "")"
done
if [[ "$BASELINE_PORT" == "$FIRST_PORT" || "$BASELINE_PORT" == "$SECOND_PORT" ]]; then
	echo "MP recipe UI smoke failed: baseline port collided" >&2
	exit 1
fi

run_recipe_block first "$FIRST_PORT" "$SMOKE_DIR/first"
run_recipe_block second "$SECOND_PORT" "$SMOKE_DIR/second"

if ! diff -u "$SMOKE_DIR/first.markers" "$SMOKE_DIR/second.markers"; then
	echo "MP recipe UI smoke failed: marker streams differ between runs" >&2
	exit 1
fi
for marker in fixture main result_1 result_2 reject_same reject_unknown_recipe reject_not_workshop reject_unknown_site a11y summary done; do
	if ! diff -u "$SMOKE_DIR/first.$marker" "$SMOKE_DIR/second.$marker"; then
		echo "MP recipe UI smoke failed: $marker markers differ between runs" >&2
		exit 1
	fi
done

run_baseline baseline "$BASELINE_PORT" "$SMOKE_DIR/baseline"
run_failfast script_empty "" recipe_ui_script_empty
run_failfast script_bad_recipe "recipe:" recipe_ui_script_recipe_invalid
run_failfast script_bad_select "select:0" recipe_ui_script_select_invalid

final_world_checksum="$(sed -n 's/.* world_checksum=\([0-9a-f]\{16\}\).*/\1/p' "$SMOKE_DIR/first.summary")"
if [[ ! "$final_world_checksum" =~ ^[0-9a-f]{16}$ ]]; then
	echo "MP recipe UI smoke failed: missing final world checksum" >&2
	exit 1
fi
echo "MP_RECIPE_UI_SMOKE status=ok runs=2 baseline=1 failfast=3 accepted=2 refused=4 commands=17 tick=11 world_checksum=$final_world_checksum"
