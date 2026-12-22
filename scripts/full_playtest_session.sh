#!/usr/bin/env bash
# Capture one world session and one editor session into a single folder.
#
# Usage:
#   GODOT=/path/to/godot ./scripts/full_playtest_session.sh [output-directory]
#   GODOT=/path/to/godot ./scripts/full_playtest_session.sh --smoke [output-directory]
#
# Layout:
#   <dir>/world/{playtest_session.json,playtest_session.md,godot.log}
#   <dir>/editor/{editor_metrics.json,editor_session.md,godot.log}
#   <dir>/session_index.md
#
# Recordings are local only; the default folder is gitignored.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# --json prints exactly one compact JSON object on stdout at the end and keeps
# child session output in world.log / editor.log. Success and smoke:
#   {"dir":"<session dir>","duration_s":N|null,"schema":1,
#    "sessions":[{"actions":N|null,"dir":"...","duration_s":N|null,
#                 "events":N|null,"marker":"...","name":"world|editor",
#                 "snapshots":N|null,"status":"ok|error|skipped",
#                 "code":"...","message":"..."}],
#    "status":"ok|world_failed|editor_failed","tool":"full_playtest_session"}
# A fatal (non-smoke) failure keeps exit 1 and prints:
#   {"code":"<stable code>","message":"<bounded>","status":"error","step":"world|editor"}
# Duplicate flags, --json=VALUE, unknown flags, and extra positionals exit 2
# with a bounded message (code duplicate_json, invalid_json_value,
# unknown_option, duplicate_smoke, duplicate_self_test, or
# unexpected_positional). --self-test is deterministic: it copies the wrappers
# into a temp repository with a fake Godot and never writes the workspace.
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
	echo "full_playtest_session: $2" >&2
	if [[ $JSON_HINT -eq 1 ]]; then
		emit_error_json arguments "$1" "$2"
	fi
	exit 2
}

aggregate_json() { # error_only world_json_text
	python3 - "$OUT_DIR" "$STATUS" "$WORLD_DIR" "$EDITOR_DIR" "$WORLD_STATUS" \
		"$EDITOR_STATUS" "$2" "$WORLD_MARKER" "$EDITOR_MARKER" "$EDITOR_METRICS" "$1" <<'PY'
import json
import pathlib
import sys

(out_dir, status, world_dir, editor_dir, world_status, editor_status,
 world_text, world_marker, editor_marker, editor_metrics, error_only) = sys.argv[1:12]


def bound(value, limit):
    text = " ".join(str(value or "").split())
    return text if len(text) <= limit else text[: limit - 3] + "..."


def entry(name, directory, state, marker):
    return {
        "actions": None,
        "dir": directory,
        "duration_s": None,
        "events": None,
        "marker": marker,
        "name": name,
        "snapshots": None,
        "status": state,
    }


world = entry("world", world_dir, "error" if world_status == "failed" else "ok", world_marker)
child = {}
try:
    if world_text.strip():
        child = json.loads(world_text)
except ValueError:
    child = {}
if not isinstance(child, dict):
    child = {}
if world_status == "ok":
    probes = child.get("probes")
    probe = probes[0] if isinstance(probes, list) and probes else {}
    if not isinstance(probe, dict):
        probe = {}
    world.update({
        "duration_s": probe.get("duration_s"),
        "events": probe.get("events"),
        "snapshots": probe.get("snapshots"),
        "status": "ok",
    })
    if probe.get("marker"):
        world["marker"] = probe["marker"]
else:
    world["code"] = child.get("code") or "world_failed"
    world["message"] = child.get("message") or "world session failed"

editor_state = {"ok": "ok", "failed": "error"}.get(editor_status, "skipped")
editor = entry("editor", editor_dir, editor_state, editor_marker)
if editor_status == "ok":
    actions = None
    duration = None
    try:
        metrics = json.loads(pathlib.Path(editor_metrics).read_text(encoding="utf-8"))
    except (OSError, ValueError):
        metrics = {}
    if isinstance(metrics, dict):
        counts = metrics.get("actions")
        if isinstance(counts, dict):
            actions = 0
            for value in counts.values():
                try:
                    actions += int(value)
                except (TypeError, ValueError):
                    pass
        try:
            duration = round(float(metrics.get("duration_s") or 0.0), 3)
        except (TypeError, ValueError):
            duration = None
    editor.update({"actions": actions, "duration_s": duration, "status": "ok"})
elif editor_status == "failed":
    editor["code"] = "editor_failed"
    editor["message"] = "editor session failed"
else:
    editor["message"] = "skipped after world failure"

if error_only == "1":
    failed = world if world.get("status") == "error" else editor
    doc = {
        "code": bound(failed.get("code") or "session_failed", 64),
        "message": bound(failed.get("message") or failed.get("marker") or "session failed", 200),
        "status": "error",
        "step": failed["name"],
    }
else:
    durations = [
        item["duration_s"]
        for item in (world, editor)
        if isinstance(item.get("duration_s"), (int, float))
    ]
    doc = {
        "dir": out_dir,
        "duration_s": round(sum(durations), 3) if durations else None,
        "schema": 1,
        "sessions": [world, editor],
        "status": status,
        "tool": "full_playtest_session",
    }
print(json.dumps(doc, ensure_ascii=True, sort_keys=True, separators=(",", ":")))
PY
}

run_self_test() {
	local tmp repo copy fake out rc actual expected
	tmp="$(mktemp -d "${TMPDIR:-/tmp}/townsmith-full-playtest.XXXXXX")"
	SELFTEST_TMP="$tmp"
	trap 'rm -rf "${SELFTEST_TMP:-}"' EXIT
	repo="$tmp/repo"
	copy="$repo/scripts/full_playtest_session.sh"
	fake="$tmp/fake-godot"
	mkdir -p "$repo/scripts" "$repo/godot/bin" "$repo/godot/.godot"
	cp "${BASH_SOURCE[0]}" "$copy"
	cp "$ROOT/scripts/playtest_session.sh" "$repo/scripts/playtest_session.sh"
	cp "$ROOT/scripts/editor_playtest_session.sh" "$repo/scripts/editor_playtest_session.sh"
	chmod +x "$repo/scripts/"*.sh
	: > "$repo/godot/bin/libtownsmith_core.so"
	cat > "$fake" <<'FAKE'
#!/usr/bin/env bash
set -euo pipefail
world_mode="${FAKE_WORLD_MODE:-ok}"
editor_mode="${FAKE_EDITOR_MODE:-ok}"
scene=""
out=""
prev=""
for arg in "$@"; do
	case "$arg" in
		res://world_placement.tscn) scene=world ;;
		res://editor.tscn) scene=editor ;;
	esac
	if [[ "$prev" == "--playtest-out" ]]; then
		out="$arg"
	fi
	prev="$arg"
done
[ -n "$scene" ] || exit 0
if [[ "$scene" == world ]]; then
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
	esac
else
	case "$editor_mode" in
		ok)
			metrics="${XDG_DATA_HOME:-${FAKE_EDITOR_HOME:-/tmp}}/editor_metrics.json"
			mkdir -p "$(dirname "$metrics")"
			cat > "$metrics" <<'JSON'
{"actions":{"place":2,"save":1},"details":{"brush":"line"},"duration_s":0.75,"history_max":2,"last_save":{"rooms":1,"solid_voxels":10}}
JSON
			echo "EDITOR_PLAYTEST status=ok path=$metrics"
			;;
		fail)
			exit 4
			;;
	esac
fi
FAKE
	chmod +x "$fake"

	selftest_fail() { # case reason
		echo "FULL_PLAYTEST_SESSION_JSON_SELFTEST case=$1 status=fail reason=$2" >&2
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

	# 1. JSON success: both sessions aggregated, durations summed.
	out="$tmp/out-success"
	set +e
	GODOT="$fake" FAKE_EDITOR_HOME="$tmp/editor-home" bash "$copy" --json "$out" \
		>"$tmp/success.out" 2>"$tmp/success.err"
	rc=$?
	set -e
	[[ $rc -eq 0 ]] || selftest_fail success "exit $rc (expected 0)"
	assert_json success "$tmp/success.out" status ok
	assert_json success "$tmp/success.out" tool full_playtest_session
	assert_json success "$tmp/success.out" dir "$out"
	assert_json success "$tmp/success.out" duration_s 2.25
	assert_json_len success "$tmp/success.out" sessions 2
	assert_json success "$tmp/success.out" sessions.0.name world
	assert_json success "$tmp/success.out" sessions.0.status ok
	assert_json success "$tmp/success.out" sessions.0.duration_s 1.5
	assert_json success "$tmp/success.out" sessions.0.events 3
	assert_json success "$tmp/success.out" sessions.0.snapshots 2
	assert_json success "$tmp/success.out" sessions.1.name editor
	assert_json success "$tmp/success.out" sessions.1.status ok
	assert_json success "$tmp/success.out" sessions.1.duration_s 0.75
	assert_json success "$tmp/success.out" sessions.1.actions 3
	SELFTEST_CASES=$((SELFTEST_CASES + 1))

	# 2. Legacy smoke marker is unchanged.
	out="$tmp/out-legacy"
	GODOT="$fake" FAKE_EDITOR_HOME="$tmp/editor-home" bash "$copy" --smoke "$out" \
		>"$tmp/legacy.out" 2>"$tmp/legacy.err"
	expected="FULL_PLAYTEST_SESSION status=ok dir=$out world=ok editor=ok"
	actual="$(cat "$tmp/legacy.out")"
	[[ "$actual" == "$expected" ]] || selftest_fail legacy "text output changed"
	SELFTEST_CASES=$((SELFTEST_CASES + 1))

	# 3. World failure in smoke mode: aggregate with the legacy status, exit 0.
	out="$tmp/out-world-fail"
	set +e
	FAKE_WORLD_MODE=fail-probe GODOT="$fake" FAKE_EDITOR_HOME="$tmp/editor-home" \
		bash "$copy" --json --smoke "$out" >"$tmp/world-fail.out" 2>"$tmp/world-fail.err"
	rc=$?
	set -e
	[[ $rc -eq 0 ]] || selftest_fail world_fail "exit $rc (expected 0)"
	assert_json world_fail "$tmp/world-fail.out" status world_failed
	assert_json world_fail "$tmp/world-fail.out" sessions.0.status error
	assert_json world_fail "$tmp/world-fail.out" sessions.0.code probe_failed
	assert_json world_fail "$tmp/world-fail.out" sessions.1.status skipped
	SELFTEST_CASES=$((SELFTEST_CASES + 1))

	# 4. Editor failure in smoke mode: aggregate with the legacy status, exit 0.
	out="$tmp/out-editor-fail"
	set +e
	FAKE_EDITOR_MODE=fail GODOT="$fake" FAKE_EDITOR_HOME="$tmp/editor-home" \
		bash "$copy" --json --smoke "$out" >"$tmp/editor-fail.out" 2>"$tmp/editor-fail.err"
	rc=$?
	set -e
	[[ $rc -eq 0 ]] || selftest_fail editor_fail "exit $rc (expected 0)"
	assert_json editor_fail "$tmp/editor-fail.out" status editor_failed
	assert_json editor_fail "$tmp/editor-fail.out" sessions.0.status ok
	assert_json editor_fail "$tmp/editor-fail.out" sessions.1.status error
	assert_json editor_fail "$tmp/editor-fail.out" sessions.1.code editor_failed
	SELFTEST_CASES=$((SELFTEST_CASES + 1))

	# 5. Missing Godot: fatal failure object, exit 1.
	out="$tmp/out-no-godot"
	set +e
	GODOT="$tmp/no-such-godot" bash "$copy" --json "$out" >"$tmp/no-godot.out" 2>"$tmp/no-godot.err"
	rc=$?
	set -e
	[[ $rc -eq 1 ]] || selftest_fail missing_godot "exit $rc (expected 1)"
	assert_json missing_godot "$tmp/no-godot.out" status error
	assert_json missing_godot "$tmp/no-godot.out" step world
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
			sed -n '2,16p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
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
		printf '{"cases":%d,"schema":1,"status":"ok","tool":"full_playtest_session_self_test"}\n' "$SELFTEST_CASES"
	else
		echo "FULL_PLAYTEST_SESSION_JSON_SELFTEST cases=$SELFTEST_CASES status=ok"
	fi
	exit 0
fi

OUT_DIR="${OUT_DIR:-$ROOT/full_playtest_sessions/$(date -u +%Y%m%dT%H%M%SZ)}"
if ! mkdir -p "$OUT_DIR"; then
	if [[ $JSON -eq 1 ]]; then
		emit_error_json prepare output_dir_failed "cannot create output directory: $OUT_DIR"
	fi
	exit 1
fi
OUT_DIR="$(cd "$OUT_DIR" && pwd)"
WORLD_DIR="$OUT_DIR/world"
EDITOR_DIR="$OUT_DIR/editor"
WORLD_LOG="$OUT_DIR/world.log"
EDITOR_LOG="$OUT_DIR/editor.log"
STARTED="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
BUILD_COMMIT="$(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || echo unknown)"
SMOKE_ARG=()
if [[ $SMOKE -eq 1 ]]; then
	SMOKE_ARG=(--smoke)
fi

STATUS="ok"
WORLD_STATUS="skipped"
EDITOR_STATUS="skipped"

WORLD_ARGS=("${SMOKE_ARG[@]}" "$WORLD_DIR")
if [[ $JSON -eq 1 ]]; then
	WORLD_ARGS=(--json "${SMOKE_ARG[@]}" "$WORLD_DIR")
fi
if ! "$ROOT/scripts/playtest_session.sh" "${WORLD_ARGS[@]}" >"$WORLD_LOG" 2>&1; then
	WORLD_STATUS="failed"
	STATUS="world_failed"
else
	WORLD_STATUS="ok"
	if ! "$ROOT/scripts/editor_playtest_session.sh" "${SMOKE_ARG[@]}" "$EDITOR_DIR" >"$EDITOR_LOG" 2>&1; then
		EDITOR_STATUS="failed"
		STATUS="editor_failed"
	else
		EDITOR_STATUS="ok"
	fi
fi
FINISHED="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

WORLD_MARKER="$(grep -E '^PLAYTEST_PROBE ' "$WORLD_LOG" 2>/dev/null | tail -1 || true)"
EDITOR_MARKER="$(grep -E '^EDITOR_PLAYTEST_SESSION ' "$EDITOR_LOG" 2>/dev/null | tail -1 || true)"
WORLD_JSON_TEXT=""
if [[ $JSON -eq 1 ]]; then
	WORLD_JSON_TEXT="$(grep -E '^\{' "$WORLD_LOG" 2>/dev/null | tail -1 || true)"
fi
EDITOR_METRICS="$EDITOR_DIR/editor_metrics.json"

index="$OUT_DIR/session_index.md"
{
	cat <<EOF
# Townsmith combined playtest session

> Generated $FINISHED from build \`$BUILD_COMMIT\` (started $STARTED). Keep this folder local; do not commit recordings.

## Capture status

| Half | Status | Log |
|---|---|---|
| World | $WORLD_STATUS | \`world.log\` |
| Editor | $EDITOR_STATUS | \`editor.log\` |

## Markers

\`\`\`text
${WORLD_MARKER:-PLAYTEST_PROBE (missing)}
${EDITOR_MARKER:-EDITOR_PLAYTEST_SESSION (missing)}
\`\`\`

## Files

- \`world/playtest_session.json\` — every mapped world input with \`t_s\`, plus 10 s snapshots.
- \`world/playtest_session.md\` — metadata, end state, control usage, rating questions, issue blocks.
- \`world/godot.log\` — full world run output.
- \`editor/editor_metrics.json\` — coarse authoring action counts; no coordinates or names.
- \`editor/editor_session.md\` — build, durations, action table, bug skeleton.
- \`editor/godot.log\` — full editor run output.

## Bug report skeleton

### Issue 1

- **Title:**
- **Half / route step:**
- **What you did:**
- **What you expected:**
- **What happened:**
- **Repro (exact keys/clicks):**
- **Severity:** blocker / major / minor
- **Evidence (file + timestamp):**
- **Suspected cause:**
- **Suggested fix (one line):**

### Issue 2

- **Title:**
- **Half / route step:**
- **What you did:**
- **What you expected:**
- **What happened:**
- **Repro (exact keys/clicks):**
- **Severity:** blocker / major / minor
- **Evidence (file + timestamp):**
- **Suspected cause:**
- **Suggested fix (one line):**

## Ratings (world session)

| # | Question | Score (1-5) | Why / quote |
|---|---|---:|---|
| R1 | I always knew what to do next. | | |
| R2 | Placing a building and watching it get constructed felt clear and responsive. | | |
| R3 | I understood how industry, utilities, and services changed the city. | | |
| R4 | Saving and loading gave me confidence that nothing was lost. | | |
| R5 | I would play another 30 minutes without a guide. | | |
EOF
} >"$index"

ERROR_ONLY=0
if [[ $JSON -eq 1 && $SMOKE -eq 0 && "$STATUS" != "ok" ]]; then
	ERROR_ONLY=1
fi
if [[ $JSON -eq 1 ]]; then
	aggregate_json "$ERROR_ONLY" "$WORLD_JSON_TEXT"
else
	if [[ $SMOKE -eq 1 ]]; then
		echo "FULL_PLAYTEST_SESSION status=$STATUS dir=$OUT_DIR world=$WORLD_STATUS editor=$EDITOR_STATUS"
		exit 0
	fi
	echo "Combined playtest session written to $OUT_DIR"
fi

if [[ $SMOKE -eq 1 ]]; then
	exit 0
fi
if [[ "$STATUS" != "ok" ]]; then
	echo "Warning: capture status=$STATUS (see session_index.md)." >&2
	exit 1
fi
