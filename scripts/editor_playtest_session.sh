#!/usr/bin/env bash
# Launch the blueprint editor with `--editor-playtest` and collect the session.
#
# Usage:
#   GODOT=/path/to/godot ./scripts/editor_playtest_session.sh [output-directory]
#   GODOT=/path/to/godot ./scripts/editor_playtest_session.sh --smoke [output-directory]
#
# The normal path opens the windowed editor. `--smoke` runs headless for about
# two seconds and only checks the wrapper itself, so it works on CI and on a
# machine with no display. Metrics and generated notes stay local.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

usage() {
	sed -n '2,9p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
}

SMOKE=0
OUT_DIR=""
for arg in "$@"; do
	case "$arg" in
		-h|--help|help)
			usage
			exit 0
			;;
		--smoke)
			SMOKE=1
			;;
		--*)
			echo "Unknown option: $arg" >&2
			usage >&2
			exit 2
			;;
		*)
			if [[ -n "$OUT_DIR" ]]; then
				echo "Only one output directory may be given." >&2
				exit 2
			fi
			OUT_DIR="$arg"
			;;
	esac
done

if ! command -v "$GODOT_BIN" >/dev/null 2>&1 && [[ ! -x "$GODOT_BIN" ]]; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

OUT_DIR="${OUT_DIR:-$ROOT/editor_playtest_sessions/$(date -u +%Y%m%dT%H%M%SZ)}"
mkdir -p "$OUT_DIR"
OUT_DIR="$(cd "$OUT_DIR" && pwd)"
LOG="$OUT_DIR/godot.log"
SESSION_JSON="$OUT_DIR/editor_metrics.json"
SESSION_MD="$OUT_DIR/editor_session.md"
BUILD_COMMIT="$(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || echo unknown)"
START_UTC="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
START_EPOCH="$(date +%s)"

if [[ ! -f "$ROOT/godot/bin/libtownsmith_core.so" ]]; then
	echo "GDExtension library missing; building debug..."
	"$ROOT/scripts/build_godot_ext.sh" debug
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
"${CMD[@]}" 2>&1 | tee "$LOG"
GODOT_STATUS=${PIPESTATUS[0]}
set -e

END_UTC="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
WALL_DURATION_S=$(( $(date +%s) - START_EPOCH ))

MARKER="$(grep -E '^EDITOR_PLAYTEST ' "$LOG" | tail -1 || true)"
if [[ -z "$MARKER" ]]; then
	echo "Editor playtest session failed: no EDITOR_PLAYTEST marker (Godot exit $GODOT_STATUS)." >&2
	echo "Check $LOG; the editor must exit cleanly so _exit_tree can write metrics." >&2
	exit 1
fi
if [[ "$MARKER" != *"status=ok"* ]]; then
	echo "Editor playtest session failed: $MARKER" >&2
	exit 1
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
	exit 1
fi

if [[ "$METRICS_SRC" != "$SESSION_JSON" ]]; then
	mv -f "$METRICS_SRC" "$SESSION_JSON"
fi
if [[ ! -f "$SESSION_JSON" ]]; then
	echo "Editor playtest session failed: missing $SESSION_JSON" >&2
	exit 1
fi

python3 - "$SESSION_JSON" "$SESSION_MD" "$BUILD_COMMIT" "$START_UTC" "$END_UTC" \
	"$WALL_DURATION_S" "$GODOT_STATUS" "$OUT_DIR" <<'PY'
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
data = json.loads(metrics_path.read_text())

actions = data.get("actions") or {}
details = data.get("details") or {}
total_actions = sum(int(count) for count in actions.values())
duration = float(data.get("duration_s", 0.0))
history_max = int(data.get("history_max", 0))


def cell(value):
    return str(value).replace("|", "\\|")


def count_rows(values):
    if not values:
        return "| _None recorded._ | 0 |"
    rows = []
    for key, count in sorted(values.items(), key=lambda item: (-int(item[1]), str(item[0]))):
        rows.append(f"| `{cell(key)}` | {int(count)} |")
    return "\n".join(rows)


markdown = f"""# Townsmith editor playtest session

> Generated from `{metrics_path.name}`. Keep this file, the JSON, and `godot.log` local; do not commit recordings.
> The snapshot counts coarse authoring actions only: **no cell coordinates, blueprint names, author names, or other free text**.

## Session metadata

| Field | Value |
|---|---|
| Build commit | `{cell(build_commit)}` |
| Started (UTC) | {cell(started)} |
| Ended (UTC) | {cell(ended)} |
| Wall-clock duration | {wall_duration:.0f} s |
| Editor-recorded duration | {duration:.1f} s |
| Godot exit status | {cell(godot_status)} |
| Total actions | {total_actions} |
| Undo history max | {history_max} |
| Tester (name or ID) | |
| Hardware | |
| Locale (EN / DE) | |
| Display / window | |

## Action counts

| Action | Count |
|---|---:|
{count_rows(actions)}

Actions are place/remove/change, undo/redo, save/load, library insert/existing, door place/remove/open/close, material/prop selections, brush cycles, grid/help toggles, and first-run card dismissal. Unmapped keys are not recorded.

## Detail tags

Stable tags only (material ids, brush names, door state), never user text.

| Detail | Count |
|---|---:|
{count_rows(details)}

## Session files

| File | Contents |
|---|---|
| `godot.log` | Full editor output, including the `EDITOR_PLAYTEST status=ok` marker |
| `editor_metrics.json` | Raw `duration_s`, `actions`, `details`, and `history_max` snapshot |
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
print(f"EDITOR_PLAYTEST_SESSION status=ok dir={out_dir} actions={total_actions} duration_s={duration:.1f}")
PY

echo "Editor playtest session written to $OUT_DIR"
if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Warning: Godot exited with status $GODOT_STATUS after writing the session." >&2
fi
