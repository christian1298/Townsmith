#!/usr/bin/env bash
# Headless smoke for the M0 playtest capture profile.
#
# Runs `godot/playtest_capture.tscn` twice with `--smoke --profile m0`, pins the
# M0 marker, validates the report identity (profile, route, eight stages, 40
# minutes, per-stage friction, first-placement/completion timing), and diffs the
# two payloads with `captured_at` removed. No display and no human input are
# required.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

if [[ ! -f "$ROOT/godot/bin/libtownsmith_core.so" ]]; then
	echo "GDExtension library missing; building debug..."
	"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
fi

if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

SMOKE_DIR="$(mktemp -d)"
trap 'rm -rf "$SMOKE_DIR"' EXIT
REPORT_ONE="$SMOKE_DIR/m0_capture_1.json"
REPORT_TWO="$SMOKE_DIR/m0_capture_2.json"

run_capture() {
	local report="$1"
	local output
	local godot_status
	set +e
	output="$(timeout 120s "$GODOT_BIN" --headless --path "$ROOT/godot" res://playtest_capture.tscn -- \
		--smoke --profile m0 --output "$report" 2>&1)"
	godot_status=$?
	set -e
	printf '%s\n' "$output"

	if [[ $godot_status -ne 0 ]]; then
		echo "M0 playtest smoke failed: Godot exited with status $godot_status" >&2
		exit 1
	fi

	local marker
	marker="$(grep '^PLAYTEST_CAPTURE ' <<<"$output" | tail -1 || true)"
	if [[ -z "$marker" ]]; then
		echo "M0 playtest smoke failed: no PLAYTEST_CAPTURE marker" >&2
		exit 1
	fi
	if ! grep -qE '^PLAYTEST_CAPTURE profile=m0 stages=8 checks=18 status=ok friction=1/5/2 marks=2 help=1/2/1$' <<<"$marker"; then
		echo "M0 playtest smoke contract mismatch: $marker" >&2
		exit 1
	fi

	if [[ ! -s "$report" ]]; then
		echo "M0 playtest smoke failed: report was not written ($report)" >&2
		exit 1
	fi
}

run_capture "$REPORT_ONE"
run_capture "$REPORT_TWO"

python3 - "$REPORT_ONE" "$REPORT_TWO" <<'PY'
import json
import sys

first, second = sys.argv[1], sys.argv[2]
with open(first, encoding="utf-8") as handle:
    one = json.load(handle)
with open(second, encoding="utf-8") as handle:
    two = json.load(handle)

if one.get("profile") != "m0" or one.get("route_id") != "m0":
    raise SystemExit(f"unexpected profile identity: {one.get('profile')!r}/{one.get('route_id')!r}")
route = one.get("route", {})
if route.get("id") != "m0" or route.get("total_minutes") != 40:
    raise SystemExit(f"unexpected route: {route!r}")
stages = [stage.get("id") for stage in one.get("stages", [])]
expected = ["orient", "lumber_camp", "farm", "road", "house", "move_in", "free_play", "ratings"]
if stages != expected:
    raise SystemExit(f"unexpected stages: {stages!r}")
if one.get("stages_total") != 8 or one.get("stages_completed") != 8:
    raise SystemExit("unexpected stage counts")

friction = one.get("friction")
if not isinstance(friction, list) or len(friction) != 8:
    raise SystemExit(f"unexpected friction list: {friction!r}")
if [entry.get("stage") for entry in friction] != expected:
    raise SystemExit(f"friction stage order: {[entry.get('stage') for entry in friction]!r}")
for entry in friction:
    if set(entry) != {"stage", "value", "at_s", "note"}:
        raise SystemExit(f"unexpected friction keys: {sorted(entry)!r}")
    if entry["value"] not in ("smooth", "ok", "stuck"):
        raise SystemExit(f"unexpected friction value: {entry!r}")
if friction[1]["value"] != "stuck" or friction[1]["at_s"] != 25.0:
    raise SystemExit(f"lumber_camp friction: {friction[1]!r}")
if friction[4]["value"] != "smooth" or friction[4]["at_s"] != 30.0:
    raise SystemExit(f"house friction: {friction[4]!r}")
if friction[0]["value"] != "ok" or friction[0]["at_s"] is not None:
    raise SystemExit(f"default friction must stay ok with null at_s: {friction[0]!r}")
if len(friction[1]["note"]) != 160:
    raise SystemExit(f"stage note must be clipped to 160 chars: {len(friction[1]['note'])}")
if any(entry["note"] for index, entry in enumerate(friction) if index != 1):
    raise SystemExit("only the lumber_camp note should be set")

if one.get("time_to_first_placement_s") != 30.0:
    raise SystemExit(f"unexpected time_to_first_placement_s: {one.get('time_to_first_placement_s')!r}")
if abs(one.get("completion_s", -1.0) - 30.0) > 0.001:
    raise SystemExit(f"unexpected completion_s: {one.get('completion_s')!r}")

one.pop("captured_at", None)
two.pop("captured_at", None)
if json.dumps(one, sort_keys=True) != json.dumps(two, sort_keys=True):
    raise SystemExit("M0 capture payload is not deterministic")
PY

echo "M0_PLAYTEST_SMOKE status=ok runs=2 stages=8"
