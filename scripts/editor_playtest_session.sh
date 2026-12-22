#!/usr/bin/env bash
# Launch the blueprint editor with `--editor-playtest` and collect the session.
#
# Usage:
#   GODOT=/path/to/godot ./scripts/editor_playtest_session.sh [output-directory]
#   GODOT=/path/to/godot ./scripts/editor_playtest_session.sh --smoke [output-directory]
#   GODOT=/path/to/godot ./scripts/editor_playtest_session.sh --json [--smoke] [output-directory]
#
# The normal path opens the windowed editor. `--smoke` runs headless for about
# two seconds and only checks the wrapper itself, so it works on CI and on a
# machine with no display. Metrics and generated notes stay local.
#
# --json prints exactly one compact JSON object on stdout instead of the text
# markers (Godot output then goes to stderr and godot.log):
#   {"actions":N,"duration_s":N,"files":["editor_metrics.json",
#    "editor_session.md","godot.log"],"history_max":N,
#    "last_save":{"rooms":N|null,"solid_voxels":N|null}|null,
#    "session":"editor","status":"ok"}
# `files` lists the captured files that exist, relative to the session
# directory; the object carries no timestamps or absolute paths. Failures keep
# the text exit code and print:
#   {"code":"<stable code>","message":"<bounded>","status":"error","step":"<name>"}
# Strict arguments: duplicate flags, --json=VALUE, unknown flags, and a second
# positional are rejected with a bounded stderr message and exit 2.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

usage() {
	sed -n '2,24p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
}

# Collapse a diagnostic into one line and bound it.
bound_text() {
	local text="$1" limit="${2:-512}"
	text="${text//$'\n'/ }"
	text="${text//$'\r'/ }"
	if (( ${#text} > limit )); then
		text="${text:0:limit-3}..."
	fi
	printf '%s' "$text"
}

# Replace absolute path tokens so a JSON error never leaks a local path.
path_free() {
	printf '%s' "$1" | sed -E 's#(^|[^[:alnum:]_.~-])/[^[:space:]]*#\1<path>#g'
}

# One bounded error object; stdout stays a single JSON line. Messages passed
# here never contain absolute paths.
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

# Strict CLI failure. Text mode keeps the historical message plus usage; JSON
# mode gets the error object and a bounded diagnostic instead. Exits 2.
cli_error() { # legacy code message
	local legacy="$1" code="$2" message="$3"
	if (( JSON_HINT )); then
		emit_error_json arguments "$code" "$(path_free "$message")"
		printf 'editor_playtest_session: %s\n' "$(bound_text "$message")" >&2
	else
		echo "$legacy" >&2
		usage >&2
	fi
	exit 2
}

# A runtime failure: JSON mode adds one error object, both modes keep the
# caller's stderr diagnostics and the historical exit code.
runtime_error() { # step code message exit_code
	if (( JSON )); then
		emit_error_json "$1" "$2" "$3"
	fi
	exit "$4"
}

JSON=0
JSON_SET=0
JSON_HINT=0
SMOKE=0
SMOKE_SET=0
OUT_DIR=""
OUT_SET=0

# Hint for argument errors: --json was requested somewhere on the command
# line, so a strict-CLI failure still emits the machine-readable error object.
for arg in "$@"; do
	case "$arg" in
		--json|--json=*) JSON_HINT=1 ;;
	esac
done

while [[ $# -gt 0 ]]; do
	case "$1" in
		-h|--help|help)
			usage
			exit 0
			;;
		--smoke)
			(( SMOKE_SET == 0 )) || cli_error "Duplicate option: --smoke" duplicate_smoke "duplicate argument: --smoke"
			SMOKE=1
			SMOKE_SET=1
			;;
		--json)
			(( JSON_SET == 0 )) || cli_error "Duplicate option: --json" duplicate_json "duplicate argument: --json"
			JSON=1
			JSON_SET=1
			;;
		--json=*)
			cli_error "Unknown option: $1" invalid_json_value "invalid argument: $1"
			;;
		--*)
			cli_error "Unknown option: $1" unknown_option "unknown argument: $1"
			;;
		*)
			if (( OUT_SET )); then
				echo "Only one output directory may be given." >&2
				if (( JSON_HINT )); then
					emit_error_json arguments unexpected_positional "unexpected positional argument: $(bound_text "$(path_free "$1")" 64)"
				fi
				exit 2
			fi
			OUT_DIR="$1"
			OUT_SET=1
			;;
	esac
	shift
done

if ! command -v "$GODOT_BIN" >/dev/null 2>&1 && [[ ! -x "$GODOT_BIN" ]]; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	runtime_error launch godot_missing "Godot binary not found (set GODOT=/path/to/godot)" 2
fi

OUT_DIR="${OUT_DIR:-$ROOT/editor_playtest_sessions/$(date -u +%Y%m%dT%H%M%SZ)}"
if ! mkdir -p "$OUT_DIR"; then
	runtime_error prepare output_dir_failed "cannot create the output directory" 1
fi
OUT_DIR="$(cd "$OUT_DIR" && pwd)"
LOG="$OUT_DIR/godot.log"
SESSION_JSON="$OUT_DIR/editor_metrics.json"
SESSION_MD="$OUT_DIR/editor_session.md"
BUILD_COMMIT="$(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || echo unknown)"
START_UTC="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
START_EPOCH="$(date +%s)"

RENDER_JSON="${EDITOR_PLAYTEST_RENDER_JSON:-}"


# Render editor_session.md from the collected snapshot. Keeping it in one
# function lets the smoke exercise the report with a synthetic snapshot (see
# EDITOR_PLAYTEST_RENDER_JSON) without launching Godot. `quiet` suppresses the
# text marker so --json can keep stdout to one object.
render_session_md() { # quiet (1 = no stdout marker)
	local quiet="${1:-0}"
	python3 - "$SESSION_JSON" "$SESSION_MD" "$BUILD_COMMIT" "$START_UTC" "$END_UTC" \
		"$WALL_DURATION_S" "$GODOT_STATUS" "$OUT_DIR" "$quiet" <<'PY'
import json
import pathlib
import sys

metrics_path = pathlib.Path(sys.argv[1])
out_path = pathlib.Path(sys.argv[2])
build_commit = sys.argv[3]
started = sys.argv[4]
ended = sys.argv[5]
wall_duration = float(sys.argv[6])
godot_status = sys.argv[7]
out_dir = pathlib.Path(sys.argv[8])
quiet = len(sys.argv) > 9 and sys.argv[9] == "1"
data = json.loads(metrics_path.read_text())
if not isinstance(data, dict):
    data = {}


def as_int(value):
    try:
        return int(value)
    except (TypeError, ValueError):
        return 0


def as_float(value):
    try:
        return float(value)
    except (TypeError, ValueError):
        return 0.0


def as_counts(value):
    if not isinstance(value, dict):
        return {}
    counts = {}
    for key, count in value.items():
        counts[str(key)] = max(0, as_int(count))
    return counts


def cell(value):
    return str(value).replace("|", "\\|").replace("\n", " ")


def count_rows(values):
    rows = [
        f"| `{cell(key)}` | {count} |"
        for key, count in sorted(values.items(), key=lambda item: (-item[1], item[0]))
    ]
    return "\n".join(rows) if rows else "| _None_ | 0 |"


actions = as_counts(data.get("actions"))
details = as_counts(data.get("details"))
total_actions = sum(actions.values())
duration = as_float(data.get("duration_s"))
history_max = as_int(data.get("history_max"))

raw_save = data.get("last_save")
last_save = raw_save if isinstance(raw_save, dict) else {}


def save_cell(key):
    if key not in last_save:
        return "_unknown_"
    value = last_save[key]
    if isinstance(value, bool):
        return str(int(value))
    if isinstance(value, float) and value.is_integer():
        return str(int(value))
    return cell(value)


if last_save:
    last_save_block = (
        "| Field | Value |\n"
        "|---|---:|\n"
        f"| Solid voxels | {save_cell('solid_voxels')} |\n"
        f"| Rooms | {save_cell('rooms')} |"
    )
else:
    last_save_block = "No save this session. `last_save` is absent or empty."


markdown = f"""# Townsmith editor playtest session

> Generated from `{cell(metrics_path.name)}`. Keep this file, the JSON, and `godot.log` local; do not commit recordings.
> The snapshot counts coarse authoring actions only: **no cell coordinates, blueprint names, author names, or other free text**.

## Session

| Field | Value |
|---|---|
| Build commit | `{cell(build_commit)}` |
| Started (UTC) | {cell(started)} |
| Ended (UTC) | {cell(ended)} |
| Wall-clock duration | {wall_duration:.0f} s |
| Editor-recorded duration | {duration:.1f} s |
| Godot exit status | {cell(godot_status)} |
| Actions total | {total_actions} |
| Undo history max | {history_max} |
| Tester (name or ID) | |
| Hardware | |
| Locale (EN / DE) | |
| Display / window | |

## Actions

| Action | Count |
|---|---:|
{count_rows(actions)}

Actions are place/remove/change, undo/redo, save/load, library insert/existing, door place/remove/open/close, material/prop selections, brush cycles, grid/help toggles, and first-run card dismissal. Unmapped keys are not recorded.

## Details

Stable tags only (material ids, brush names, door state), never user text.

| Detail | Count |
|---|---:|
{count_rows(details)}

## Last saved package

{last_save_block}

A save records only its solid-voxel and room counts; the snapshot stores no package path or hash.

## Session files

| File | Contents |
|---|---|
| `godot.log` | Full editor output, including the `EDITOR_PLAYTEST status=ok` marker |
| `editor_metrics.json` | Raw `duration_s`, `actions`, `details`, `history_max`, and `last_save` snapshot |
| `editor_session.md` | This file |

## Bug report skeleton

Copy one block per defect and delete the guidance lines. Put the route step in the title.

### [Editor][Route <step>] <one-line symptom>

- **Build commit:** `{cell(build_commit)}`
- **Route / step:** e.g. `D-4` (see [[100 - Manual Test Checklist]])
- **What the tester did:**
- **What they expected:**
- **What happened:**
- **Repro (exact keys/clicks):**
  1.
  2.
  3.
- **Severity:** blocker / major / minor
- **Evidence:**
  - Terminal log: `godot.log` from this session
  - Screenshot / short GIF:
  - Metrics: `editor_metrics.json` from this session
  - Save / blueprint package (if involved):
- **Suspected cause:** (optional, one sentence)
- **One-line fix candidate:** (optional, one sentence)
- **Notes / workaround:**

Severity guide: **blocker** = cannot continue without help or work is lost; **major** = continues but misunderstands a system or a core expectation is false; **minor** = friction, wording, or polish.

## Privacy

The metrics snapshot records counts and stable tags only. It contains no cell coordinates, blueprint names, author names, or free text, so it is safe to attach to a bug report. `godot.log` and screenshots may contain local paths; review them before sharing outside the team.
"""

out_path.write_text(markdown)
if not quiet:
    print(f"EDITOR_PLAYTEST_SESSION status=ok dir={out_dir} actions={total_actions} duration_s={duration:.1f}")
PY
}

# Write the report and turn a Python failure into the same error path as a
# failed session.
write_report() {
	local quiet="$1" rc=0
	set +e
	render_session_md "$quiet"
	rc=$?
	set -e
	if (( rc != 0 )); then
		runtime_error report report_failed "failed to write the session report" "$rc"
	fi
}

# Emit the one-line success object. Field order is sorted for a stable
# contract; `files` is relative to the session directory and only lists files
# that exist, so render-only sessions omit godot.log.
emit_success_json() {
	JSON_METRICS="$SESSION_JSON" JSON_OUT_DIR="$OUT_DIR" python3 - <<'PY'
import json
import os
import pathlib

out_dir = pathlib.Path(os.environ["JSON_OUT_DIR"])
try:
    data = json.loads(pathlib.Path(os.environ["JSON_METRICS"]).read_text(encoding="utf-8"))
except (OSError, ValueError):
    data = {}
if not isinstance(data, dict):
    data = {}


def as_int(value):
    try:
        return int(value)
    except (TypeError, ValueError):
        return 0


def as_float(value):
    try:
        return round(float(value), 3)
    except (TypeError, ValueError):
        return 0.0


actions = data.get("actions")
total_actions = 0
if isinstance(actions, dict):
    for value in actions.values():
        total_actions += max(0, as_int(value))

raw_save = data.get("last_save")
last_save = None
if isinstance(raw_save, dict) and raw_save:
    last_save = {
        "rooms": as_int(raw_save["rooms"]) if "rooms" in raw_save else None,
        "solid_voxels": as_int(raw_save["solid_voxels"]) if "solid_voxels" in raw_save else None,
    }

known = ("editor_metrics.json", "editor_session.md", "godot.log")
files = sorted(name for name in known if (out_dir / name).is_file())

payload = {
    "actions": total_actions,
    "duration_s": as_float(data.get("duration_s")),
    "files": files,
    "history_max": as_int(data.get("history_max")),
    "last_save": last_save,
    "session": "editor",
    "status": "ok",
}
print(json.dumps(payload, ensure_ascii=True, sort_keys=True, separators=(",", ":")))
PY
}

# Render-only path: the smoke feeds a fixed snapshot to check the tables without
# launching the editor. A normal session never sets EDITOR_PLAYTEST_RENDER_JSON.
if [[ -n "$RENDER_JSON" ]]; then
	if [[ ! -f "$RENDER_JSON" ]]; then
		echo "Editor playtest render source missing: $RENDER_JSON" >&2
		runtime_error render render_source_missing "render source file not found" 2
	fi
	cp -f "$RENDER_JSON" "$SESSION_JSON"
	GODOT_STATUS=0
	END_UTC="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
	WALL_DURATION_S=0
	if (( JSON )); then
		write_report 1
		emit_success_json
	else
		write_report 0
		echo "Editor playtest session written to $OUT_DIR"
	fi
	exit 0
fi

if [[ ! -f "$ROOT/godot/bin/libtownsmith_core.so" ]]; then
	if (( JSON )); then
		echo "GDExtension library missing; building debug..." >&2
		set +e
		"$ROOT/scripts/build_godot_ext.sh" debug >&2
		BUILD_RC=$?
		set -e
		(( BUILD_RC == 0 )) || runtime_error build build_failed "failed to build the GDExtension library" "$BUILD_RC"
	else
		echo "GDExtension library missing; building debug..."
		"$ROOT/scripts/build_godot_ext.sh" debug
	fi
fi

# A clean worktree has no .godot cache yet. Import before the run so the
# editor does not fail before it can write the metrics.
if [[ ! -d "$ROOT/godot/.godot" ]]; then
	if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
		"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
	fi
fi

GODOT_ARGS=(--path "$ROOT/godot")
RUN_TIMEOUT=()
if [[ $SMOKE -eq 1 ]]; then
	# Keep user:// inside the session so the smoke never touches the real
	# editor profile and repeated runs start from a clean metrics file.
	export XDG_DATA_HOME="$OUT_DIR/xdg"
	mkdir -p "$XDG_DATA_HOME"
	GODOT_ARGS+=(--headless --quit-after 120 --max-fps 60)
	RUN_TIMEOUT=(timeout 120s)
elif [[ ! -t 0 && -z "${DISPLAY:-}" && -z "${WAYLAND_DISPLAY:-}" ]]; then
	echo "Warning: no display detected; pass --smoke for a headless wrapper check." >&2
fi

CMD=("$GODOT_BIN" "${GODOT_ARGS[@]}" res://editor.tscn -- --editor-playtest)
if [[ ${#RUN_TIMEOUT[@]} -gt 0 ]]; then
	CMD=("${RUN_TIMEOUT[@]}" "${CMD[@]}")
fi

set +e
if (( JSON )); then
	# Keep stdout reserved for the single JSON object.
	"${CMD[@]}" 2>&1 | tee "$LOG" >&2
else
	"${CMD[@]}" 2>&1 | tee "$LOG"
fi
GODOT_STATUS=${PIPESTATUS[0]}
set -e

END_UTC="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
WALL_DURATION_S=$(( $(date +%s) - START_EPOCH ))

MARKER="$(grep -E '^EDITOR_PLAYTEST ' "$LOG" | tail -1 || true)"
if [[ -z "$MARKER" ]]; then
	echo "Editor playtest session failed: no EDITOR_PLAYTEST marker (Godot exit $GODOT_STATUS)." >&2
	echo "Check $LOG; the editor must exit cleanly so _exit_tree can write metrics." >&2
	runtime_error session marker_missing "no EDITOR_PLAYTEST marker (Godot exit $GODOT_STATUS)" 1
fi
if [[ "$MARKER" != *"status=ok"* ]]; then
	echo "Editor playtest session failed: $MARKER" >&2
	MARKER_SAFE="$(printf '%s' "$MARKER" | sed -E 's/ path=[^ ]+//')"
	runtime_error session marker_failed "$MARKER_SAFE" 1
fi

# Prefer the absolute path the editor printed. Fall back to the newest file in
# Godot's app_userdata tree when the marker came from an older build.
METRICS_SRC=""
if [[ "$MARKER" =~ path=(.+)$ ]]; then
	METRICS_SRC="${BASH_REMATCH[1]}"
fi
if [[ -n "$METRICS_SRC" && ! -f "$METRICS_SRC" ]]; then
	echo "Editor playtest session warning: marker path missing: $METRICS_SRC" >&2
	METRICS_SRC=""
fi
if [[ -z "$METRICS_SRC" ]]; then
	DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"
	METRICS_SRC="$(find "$DATA_HOME/godot/app_userdata" -maxdepth 2 -type f \
		-name editor_metrics.json -printf '%T@ %p\n' 2>/dev/null \
		| sort -nr | head -1 | cut -d' ' -f2- || true)"
fi
if [[ -z "$METRICS_SRC" || ! -f "$METRICS_SRC" ]]; then
	echo "Editor playtest session failed: editor_metrics.json not found." >&2
	echo "Marker: $MARKER" >&2
	runtime_error collect metrics_missing "editor_metrics.json not found" 1
fi

if [[ "$METRICS_SRC" != "$SESSION_JSON" ]]; then
	mv -f "$METRICS_SRC" "$SESSION_JSON"
fi
if [[ ! -f "$SESSION_JSON" ]]; then
	echo "Editor playtest session failed: missing $SESSION_JSON" >&2
	runtime_error collect metrics_missing "editor_metrics.json not found" 1
fi

if (( JSON )); then
	write_report 1
	emit_success_json
else
	write_report 0
	echo "Editor playtest session written to $OUT_DIR"
fi
if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Warning: Godot exited with status $GODOT_STATUS after writing the session." >&2
fi
