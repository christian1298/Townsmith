#!/usr/bin/env bash
# Launch the world scene with the Q-101 telemetry probe and collect the session.
#
# Usage:
#   GODOT=/path/to/godot ./scripts/playtest_session.sh [output-directory]
#   GODOT=/path/to/godot ./scripts/playtest_session.sh --smoke [output-directory]
#
# The probe is inert unless `--playtest` is passed. `--smoke` runs the bounded
# headless probe path instead of opening a window. This wrapper also writes a
# human-readable skeleton next to the raw JSON. Recordings are local only.
#
# --json prints exactly one compact JSON object on stdout when the session ends
# and routes Godot/probe output to stderr and godot.log:
#   {"dir":"<session dir>","duration_s":N|null,"events":N|null,
#    "probes":[{"duration_s":N|null,"events":N|null,"marker":"PLAYTEST_PROBE ...",
#               "name":"world","snapshots":N|null,"status":"ok"}],
#    "schema":1,"snapshots":N|null,"status":"ok","tool":"playtest_session"}
# Failures keep their exit code and print:
#   {"code":"<stable code>","message":"<bounded>","status":"error","step":"<name>"}
# Stable codes (exit 2): duplicate_json, invalid_json_value, unknown_option,
# duplicate_smoke, duplicate_self_test, unexpected_positional.
# Stable codes (exit 1): godot_missing, probe_marker_missing, probe_failed,
# session_json_missing, report_failed, output_dir_failed.
# Duplicate flags, --json=VALUE, unknown flags, and extra positionals are
# rejected with a bounded message and exit 2. --self-test is deterministic: it
# copies this script into a temp repository with a fake Godot and never writes
# the workspace.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"
SMOKE=0
OUT_DIR=""
JSON=0
SELF_TEST=0
JSON_HINT=0
SELFTEST_CASES=0
SELFTEST_TMP=""

bound() {
	local text="${1//$'\n'/ }"
	printf '%s' "${text:0:80}"
}

emit_error_json() { # step code message
	python3 - "$1" "$2" "$3" <<'PY'
import json
import sys

step, code, message = sys.argv[1:4]


def bound(value, limit):
    text = " ".join(str(value).split())
    return text if len(text) <= limit else text[: limit - 3] + "..."


doc = {
    "code": bound(code, 64),
    "message": bound(message, 200),
    "status": "error",
    "step": bound(step, 32),
}
print(json.dumps(doc, ensure_ascii=True, sort_keys=True, separators=(",", ":")))
PY
}

cli_error() { # code message
	echo "playtest_session: $2" >&2
	if [[ $JSON_HINT -eq 1 ]]; then
		emit_error_json arguments "$1" "$2"
	fi
	exit 2
}

runtime_error() { # step code message exit_code
	if [[ $JSON -eq 1 ]]; then
		emit_error_json "$1" "$2" "$3"
	fi
	exit "$4"
}

render_markdown() { # quiet (1 = no stdout line)
	python3 - "$SESSION_JSON" "$SESSION_MD" "$BUILD_COMMIT" "$1" <<'PY'
import json
import pathlib
import re
import sys
from collections import Counter

session_path = pathlib.Path(sys.argv[1])
out_path = pathlib.Path(sys.argv[2])
build_commit = sys.argv[3]
quiet = len(sys.argv) > 4 and sys.argv[4] == "1"
data = json.loads(session_path.read_text())

snapshots = data.get("snapshots") or []
last = snapshots[-1] if snapshots else {}
window = data.get("window_size") or {}
events = data.get("events") or []
presses = Counter(
    str(event.get("action") or event.get("key") or "?")
    for event in events
    if event.get("pressed")
)

def cell(value):
    return str(value).replace("|", "\\|")

def action_rows():
    if not presses:
        return "| _No mapped presses recorded._ | 0 |"
    rows = []
    for action, count in sorted(presses.items(), key=lambda item: (-item[1], item[0])):
        rows.append(f"| `{cell(action)}` | {count} |")
    return "\n".join(rows)

def issue_block(number):
    return f"""### Issue {number}

- **Title:**
- **Route step and timestamp (`t_s`):**
- **What the tester did:**
- **What they expected:**
- **What happened:**
- **Repro (exact keys/clicks):**
- **Severity:** blocker / major / minor
- **Evidence:**
- **Suspected cause:**
- **Suggested fix (one line):**
- **Owner / follow-up:**
"""

markdown = f"""# Townsmith playtest session

> Generated from `{session_path.name}`. Keep the JSON, this file, and `godot.log` local; do not commit recordings.
> Fill in the ratings and issues while the session is fresh. Use `t_s` from the JSON to correlate a finding with the route.

## Session metadata

| Field | Value |
|---|---|
| Started (UTC) | {cell(data.get("started_at", ""))} |
| Duration | {float(data.get("duration_s", 0.0)):.1f} s |
| Godot version | {cell(data.get("godot_version", ""))} |
| Seed | {cell(data.get("seed", ""))} |
| Window | {cell(window.get("width", "?"))}x{cell(window.get("height", "?"))} |
| Build commit | `{cell(build_commit)}` |
| Events recorded | {len(events)} |
| Snapshots | {len(snapshots)} |
| Tester (name or ID) | |
| Prior Townsmith experience | none / some / team member |
| Observer | |
| Hardware | |
| Locale (EN / DE) | |

## End state

| Field | Value |
|---|---|
| Mode | {cell(last.get("mode", ""))} |
| Selected id | {cell(last.get("selected_id", ""))} |
| Placements | {cell(last.get("placements", ""))} |
| Construction sites (active / completed / stalled) | {cell(last.get("construction_active", ""))} / {cell(last.get("construction_completed", ""))} / {cell(last.get("construction_stalled", ""))} |
| Population | {cell(last.get("population", ""))} |
| Completed buildings | {cell(last.get("completed_buildings", ""))} |
| Dashboard visible | {cell(last.get("dashboard_visible", ""))} |
| Materialization visible | {cell(last.get("materialization_visible", ""))} |

## Control usage (mapped presses)

| Action | Presses |
|---|---:|
{action_rows()}

Unmapped keys remain in `events[]` with an empty `action`. This table counts presses only, not releases.

## 5. Five rating questions

Ask after the save/load step, before discussing anything. Use a 1-5 scale: **1 = strongly disagree, 5 = strongly agree**. Add one line of "why" for any score of 1-2 or 5.

| # | Question | Score (1-5) | Why / quote |
|---|---|---:|---|
| R1 | I always knew what to do next. | | |
| R2 | Placing a building and watching it get constructed felt clear and responsive. | | |
| R3 | I understood how industry, utilities, and services changed the city. | | |
| R4 | Saving and loading gave me confidence that nothing was lost. | | |
| R5 | I would play another 30 minutes without a guide. | | |

Optional single question at the end: **What is the one thing you would fix first?**

## 6. Top-three usability issues

Rank by severity and frequency, not by how easy the fix is. Use one block per issue.

| Rank | Route step | Issue in one line | Severity | Evidence |
|---:|---|---|---|---|
| 1 | | | blocker / major / minor | |
| 2 | | | blocker / major / minor | |
| 3 | | | blocker / major / minor | |

{issue_block(1)}

{issue_block(2)}

{issue_block(3)}

Severity guide: **blocker** = cannot continue without help; **major** = continues but misunderstands a system or loses work; **minor** = friction, wording, or polish.

## Correlating with the raw session

`playtest_session.json` contains every non-echo key/mouse press with monotonic `t_s`, a control `action`, and a snapshot every 10 s. Snapshots record `mode`, `selected_id`, `placements`, construction counts, `population`, and dashboard/materialization visibility. Use the JSON when the observer notes and the route timing disagree.
"""

out_path.write_text(markdown)
if not quiet:
    print(f"Wrote {out_path}")
PY
}

emit_success_json() { # marker
	python3 - "$OUT_DIR" "$SESSION_JSON" "$1" <<'PY'
import json
import pathlib
import sys

out_dir, session_path, marker = sys.argv[1:4]
try:
    data = json.loads(pathlib.Path(session_path).read_text(encoding="utf-8"))
except (OSError, ValueError):
    data = {}
if not isinstance(data, dict):
    data = {}


def count(key):
    value = data.get(key)
    return len(value) if isinstance(value, list) else None


def number(key):
    value = data.get(key)
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        return None
    return round(float(value), 3)


probe = {
    "duration_s": number("duration_s"),
    "events": count("events"),
    "marker": marker,
    "name": "world",
    "snapshots": count("snapshots"),
    "status": "ok",
}
doc = {
    "dir": out_dir,
    "duration_s": probe["duration_s"],
    "events": probe["events"],
    "probes": [probe],
    "schema": 1,
    "snapshots": probe["snapshots"],
    "status": "ok",
    "tool": "playtest_session",
}
print(json.dumps(doc, ensure_ascii=True, sort_keys=True, separators=(",", ":")))
PY
}

run_self_test() {
	local tmp repo copy fake out rc actual expected
	tmp="$(mktemp -d "${TMPDIR:-/tmp}/townsmith-playtest-session.XXXXXX")"
	SELFTEST_TMP="$tmp"
	trap 'rm -rf "${SELFTEST_TMP:-}"' EXIT
	repo="$tmp/repo"
	copy="$repo/scripts/playtest_session.sh"
	fake="$tmp/fake-godot"
	mkdir -p "$repo/scripts" "$repo/godot/bin" "$repo/godot/.godot"
	cp "${BASH_SOURCE[0]}" "$copy"
	chmod +x "$copy"
	: > "$repo/godot/bin/libtownsmith_core.so"
	cat > "$fake" <<'FAKE'
#!/usr/bin/env bash
set -euo pipefail
world_mode="${FAKE_WORLD_MODE:-ok}"
scene=""
out=""
prev=""
for arg in "$@"; do
	case "$arg" in
		res://world_placement.tscn) scene=world ;;
	esac
	if [[ "$prev" == "--playtest-out" ]]; then
		out="$arg"
	fi
	prev="$arg"
done
[ -n "$scene" ] || exit 0
write_world_json() {
	mkdir -p "$(dirname "$out")"
	cat > "$out" <<'JSON'
{"duration_s":1.5,"events":[{"action":"place","pressed":true},{"action":"save","pressed":true},{"action":"load","pressed":false}],"godot_version":"4.7.stable","seed":2026,"snapshots":[{"mode":"mayor","placements":1},{"mode":"mayor","placements":2}],"started_at":"2026-12-22T00:00:00Z","window_size":{"height":720,"width":1280}}
JSON
}
case "$world_mode" in
	ok)
		write_world_json
		echo "PLAYTEST_PROBE status=ok events=3 duration_s=1.5 snapshots=2"
		;;
	fail-probe)
		write_world_json
		echo "PLAYTEST_PROBE status=failed events=3 duration_s=1.5 snapshots=2"
		;;
	no-marker)
		exit 3
		;;
esac
FAKE
	chmod +x "$fake"

	selftest_fail() { # case reason
		echo "PLAYTEST_SESSION_JSON_SELFTEST case=$1 status=fail reason=$2" >&2
		exit 1
	}

	assert_json() { # case file dotted-key expected
		local case_name="$1" file="$2" key="$3" expected="$4"
		if ! python3 - "$file" "$key" "$expected" <<'PY'
import json
import sys

path, key, expected = sys.argv[1:4]
lines = [line for line in open(path, encoding="utf-8") if line.strip()]
assert len(lines) == 1, f"expected one JSON line, got {len(lines)}"
doc = json.loads(lines[0])
node = doc
for part in key.split("."):
    node = node[int(part)] if isinstance(node, list) else node[part]
assert str(node) == expected, f"{key}: expected {expected!r}, got {node!r}"
PY
		then
			selftest_fail "$case_name" "$key"
		fi
	}

	assert_json_len() { # case file dotted-key count
		local case_name="$1" file="$2" key="$3" count="$4"
		if ! python3 - "$file" "$key" "$count" <<'PY'
import json
import sys

path, key, count = sys.argv[1:4]
lines = [line for line in open(path, encoding="utf-8") if line.strip()]
assert len(lines) == 1, f"expected one JSON line, got {len(lines)}"
doc = json.loads(lines[0])
node = doc
for part in key.split("."):
    node = node[int(part)] if isinstance(node, list) else node[part]
assert len(node) == int(count), f"{key}: expected {count}, got {len(node)}"
PY
		then
			selftest_fail "$case_name" "$key length"
		fi
	}

	# 1. JSON success: one line, probe summary, markdown and log written.
	out="$tmp/out-success"
	set +e
	GODOT="$fake" bash "$copy" --json --smoke "$out" >"$tmp/success.out" 2>"$tmp/success.err"
	rc=$?
	set -e
	[[ $rc -eq 0 ]] || selftest_fail success "exit $rc (expected 0)"
	assert_json success "$tmp/success.out" status ok
	assert_json success "$tmp/success.out" tool playtest_session
	assert_json success "$tmp/success.out" dir "$out"
	assert_json success "$tmp/success.out" duration_s 1.5
	assert_json success "$tmp/success.out" events 3
	assert_json success "$tmp/success.out" snapshots 2
	assert_json success "$tmp/success.out" probes.0.name world
	assert_json success "$tmp/success.out" probes.0.status ok
	assert_json_len success "$tmp/success.out" probes 1
	[[ -f "$out/playtest_session.md" ]] || selftest_fail success "missing markdown"
	[[ -f "$out/playtest_session.json" ]] || selftest_fail success "missing session json"
	SELFTEST_CASES=$((SELFTEST_CASES + 1))

	# 2. Legacy text output is unchanged (exact bytes for the fake session).
	out="$tmp/out-legacy"
	GODOT="$fake" bash "$copy" --smoke "$out" >"$tmp/legacy.out" 2>"$tmp/legacy.err"
	expected="PLAYTEST_PROBE status=ok events=3 duration_s=1.5 snapshots=2
Wrote $out/playtest_session.md
Playtest session written to $out"
	actual="$(cat "$tmp/legacy.out")"
	[[ "$actual" == "$expected" ]] || selftest_fail legacy "text output changed"
	SELFTEST_CASES=$((SELFTEST_CASES + 1))

	# 3. Failing probe: error object, exit 1.
	out="$tmp/out-fail-probe"
	set +e
	FAKE_WORLD_MODE=fail-probe GODOT="$fake" bash "$copy" --json --smoke "$out" >"$tmp/fail.out" 2>"$tmp/fail.err"
	rc=$?
	set -e
	[[ $rc -eq 1 ]] || selftest_fail fail_probe "exit $rc (expected 1)"
	assert_json fail_probe "$tmp/fail.out" status error
	assert_json fail_probe "$tmp/fail.out" step probe
	assert_json fail_probe "$tmp/fail.out" code probe_failed
	SELFTEST_CASES=$((SELFTEST_CASES + 1))

	# 4. Missing marker: error object, exit 1.
	out="$tmp/out-no-marker"
	set +e
	FAKE_WORLD_MODE=no-marker GODOT="$fake" bash "$copy" --json --smoke "$out" >"$tmp/no-marker.out" 2>"$tmp/no-marker.err"
	rc=$?
	set -e
	[[ $rc -eq 1 ]] || selftest_fail no_marker "exit $rc (expected 1)"
	assert_json no_marker "$tmp/no-marker.out" step probe
	assert_json no_marker "$tmp/no-marker.out" code probe_marker_missing
	SELFTEST_CASES=$((SELFTEST_CASES + 1))

	# 5. Missing Godot: error object, exit 1, no session directory.
	out="$tmp/out-no-godot"
	set +e
	GODOT="$tmp/no-such-godot" bash "$copy" --json --smoke "$out" >"$tmp/no-godot.out" 2>"$tmp/no-godot.err"
	rc=$?
	set -e
	[[ $rc -eq 1 ]] || selftest_fail missing_godot "exit $rc (expected 1)"
	assert_json missing_godot "$tmp/no-godot.out" step launch
	assert_json missing_godot "$tmp/no-godot.out" code godot_missing
	SELFTEST_CASES=$((SELFTEST_CASES + 1))

	# 6. Strict flags: duplicates, values, unknown flags, extra positionals.
	set +e
	bash "$copy" --json --json "$tmp/strict-a" >"$tmp/dup-json.out" 2>"$tmp/dup-json.err"
	rc=$?
	set -e
	[[ $rc -eq 2 ]] || selftest_fail duplicate_json "exit $rc (expected 2)"
	assert_json duplicate_json "$tmp/dup-json.out" code duplicate_json
	[[ ! -e "$tmp/strict-a" ]] || selftest_fail duplicate_json "created output directory"
	SELFTEST_CASES=$((SELFTEST_CASES + 1))

	set +e
	bash "$copy" --json=1 >"$tmp/json-value.out" 2>"$tmp/json-value.err"
	rc=$?
	set -e
	[[ $rc -eq 2 ]] || selftest_fail invalid_json_value "exit $rc (expected 2)"
	assert_json invalid_json_value "$tmp/json-value.out" code invalid_json_value
	SELFTEST_CASES=$((SELFTEST_CASES + 1))

	set +e
	bash "$copy" --json --bogus >"$tmp/unknown.out" 2>"$tmp/unknown.err"
	rc=$?
	set -e
	[[ $rc -eq 2 ]] || selftest_fail unknown_option "exit $rc (expected 2)"
	assert_json unknown_option "$tmp/unknown.out" code unknown_option
	SELFTEST_CASES=$((SELFTEST_CASES + 1))

	set +e
	bash "$copy" --json "$tmp/strict-b" "$tmp/strict-c" >"$tmp/positional.out" 2>"$tmp/positional.err"
	rc=$?
	set -e
	[[ $rc -eq 2 ]] || selftest_fail unexpected_positional "exit $rc (expected 2)"
	assert_json unexpected_positional "$tmp/positional.out" code unexpected_positional
	SELFTEST_CASES=$((SELFTEST_CASES + 1))

	set +e
	bash "$copy" --json --smoke --smoke >"$tmp/dup-smoke.out" 2>"$tmp/dup-smoke.err"
	rc=$?
	set -e
	[[ $rc -eq 2 ]] || selftest_fail duplicate_smoke "exit $rc (expected 2)"
	assert_json duplicate_smoke "$tmp/dup-smoke.out" code duplicate_smoke
	SELFTEST_CASES=$((SELFTEST_CASES + 1))

	# Bounded stderr for the strict cases.
	for err in "$tmp/dup-json.err" "$tmp/json-value.err" "$tmp/unknown.err" "$tmp/positional.err"; do
		[[ "$(wc -c < "$err")" -lt 512 ]] || selftest_fail bounded "stderr too large: $err"
	done
}

for arg in "$@"; do
	case "$arg" in
		--json|--json=*) JSON_HINT=1 ;;
	esac
done

while [[ $# -gt 0 ]]; do
	arg="$1"
	case "$arg" in
		--json)
			[[ $JSON -eq 0 ]] || cli_error duplicate_json "duplicate argument: --json"
			JSON=1
			;;
		--json=*)
			cli_error invalid_json_value "invalid argument: $(bound "$arg")"
			;;
		--self-test)
			[[ $SELF_TEST -eq 0 ]] || cli_error duplicate_self_test "duplicate argument: --self-test"
			SELF_TEST=1
			;;
		--smoke)
			[[ $SMOKE -eq 0 ]] || cli_error duplicate_smoke "duplicate argument: --smoke"
			SMOKE=1
			;;
		--help|-h)
			sed -n '3,10p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
			exit 0
			;;
		-?*)
			cli_error unknown_option "unknown option: $(bound "$arg")"
			;;
		*)
			if [[ -z "$OUT_DIR" ]]; then
				OUT_DIR="$arg"
			else
				if [[ $JSON_HINT -eq 1 ]]; then
					emit_error_json arguments unexpected_positional "unexpected argument: $(bound "$arg")"
				fi
				echo "Unexpected argument: $arg" >&2
				exit 2
			fi
			;;
	esac
	shift
done

if [[ $SELF_TEST -eq 1 ]]; then
	if [[ -n "$OUT_DIR" ]]; then
		cli_error unexpected_positional "unexpected argument: $(bound "$OUT_DIR")"
	fi
	if [[ $SMOKE -eq 1 ]]; then
		cli_error invalid_argument "--smoke cannot be combined with --self-test"
	fi
	run_self_test
	if [[ $JSON -eq 1 ]]; then
		printf '{"cases":%d,"schema":1,"status":"ok","tool":"playtest_session_self_test"}\n' "$SELFTEST_CASES"
	else
		echo "PLAYTEST_SESSION_JSON_SELFTEST cases=$SELFTEST_CASES status=ok"
	fi
	exit 0
fi

if [[ $JSON -eq 1 ]] && ! command -v "$GODOT_BIN" >/dev/null 2>&1 && [[ ! -x "$GODOT_BIN" ]]; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	runtime_error launch godot_missing "Godot binary not found: $GODOT_BIN" 1
fi

OUT_DIR="${OUT_DIR:-$ROOT/playtest_sessions/$(date -u +%Y%m%dT%H%M%SZ)}"
if ! mkdir -p "$OUT_DIR"; then
	runtime_error prepare output_dir_failed "cannot create output directory: $OUT_DIR" 1
fi
OUT_DIR="$(cd "$OUT_DIR" && pwd)"
SESSION_JSON="$OUT_DIR/playtest_session.json"
SESSION_MD="$OUT_DIR/playtest_session.md"
LOG="$OUT_DIR/godot.log"
BUILD_COMMIT="$(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || echo unknown)"

if [[ ! -f "$ROOT/godot/bin/libtownsmith_core.so" ]]; then
	echo "GDExtension library missing; building debug..."
	if [[ $JSON -eq 1 ]]; then
		set +e
		"$ROOT/scripts/build_godot_ext.sh" debug >&2
		rc=$?
		set -e
		[[ $rc -eq 0 ]] || runtime_error build build_failed "failed to build the GDExtension library" "$rc"
	else
		"$ROOT/scripts/build_godot_ext.sh" debug
	fi
fi

# A clean worktree has no .godot cache yet. Import before the windowed run so
# the first session does not fail before the probe can start.
if [[ ! -d "$ROOT/godot/.godot" ]]; then
	if [[ $JSON -eq 1 ]]; then
		set +e
		"$GODOT_BIN" --headless --path "$ROOT/godot" --import 2>&1 | tee -a "$LOG" >&2
		rc=${PIPESTATUS[0]}
		set -e
		[[ $rc -eq 0 ]] || runtime_error import import_failed "Godot project import failed (exit $rc)" 1
	else
		if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
			"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
		fi
	fi
fi

if [[ $SMOKE -eq 1 ]]; then
	CMD=(timeout 60s "$GODOT_BIN" --headless --path "$ROOT/godot" res://world_placement.tscn -- \
		--playtest-smoke --playtest-out "$SESSION_JSON")
else
	CMD=("$GODOT_BIN" --path "$ROOT/godot" res://world_placement.tscn -- \
		--playtest --playtest-out "$SESSION_JSON")
fi
set +e
if [[ $JSON -eq 1 ]]; then
	"${CMD[@]}" 2>&1 | tee "$LOG" >&2
else
	"${CMD[@]}" 2>&1 | tee "$LOG"
fi
GODOT_STATUS=${PIPESTATUS[0]}
set -e

MARKER="$(grep -E '^PLAYTEST_PROBE ' "$LOG" | tail -1 || true)"
if [[ -z "$MARKER" ]]; then
	echo "Playtest session failed: no PLAYTEST_PROBE marker (Godot exit $GODOT_STATUS)." >&2
	runtime_error probe probe_marker_missing "no PLAYTEST_PROBE marker (Godot exit $GODOT_STATUS)" 1
fi
if [[ "$MARKER" != *"status=ok"* ]]; then
	echo "Playtest session failed: $MARKER" >&2
	runtime_error probe probe_failed "$MARKER" 1
fi
if [[ ! -f "$SESSION_JSON" ]]; then
	echo "Playtest session failed: missing $SESSION_JSON" >&2
	runtime_error collect session_json_missing "missing $SESSION_JSON" 1
fi

set +e
render_markdown "$JSON"
rc=$?
set -e
[[ $rc -eq 0 ]] || runtime_error report report_failed "failed to write $SESSION_MD" "$rc"

if [[ $JSON -eq 1 ]]; then
	emit_success_json "$MARKER"
else
	echo "Playtest session written to $OUT_DIR"
fi
if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Warning: Godot exited with status $GODOT_STATUS after writing the session." >&2
fi
