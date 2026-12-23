#!/usr/bin/env bash
# UI screenshot regression harness (docs/13 §7.3).
#
# Renders a fixed list of UI states at 1920x1080 with `godot/visual_capture.gd`
# and either refreshes a baseline or compares a fresh render against it with a
# per-image mean-absolute-difference threshold.
#
# PNG baselines are large binaries, so they live under /tmp/opencode (or
# VISUAL_BASELINE_DIR) and are never committed. The committed manifest
# `benchmarks/visual/ui_baseline.json` holds each image's sha256, byte size,
# dimensions, and mean luma; a byte-identical render passes on the hash alone.
#
#   ./scripts/visual_regression.sh --update     # render + refresh baseline + manifest
#   ./scripts/visual_regression.sh --capture    # render into the baseline dir only
#   ./scripts/visual_regression.sh              # render and compare (default)
#   ./scripts/visual_regression.sh --json       # one compact JSON summary
#   ./scripts/visual_regression.sh --self-test  # image-math cases, no Godot/display
#
# Display-backed only: Godot's headless driver is the dummy renderer and cannot
# read back a viewport texture. Set DISPLAY (X11/Xwayland) or WAYLAND_DISPLAY,
# or run under xvfb-run. `GODOT` selects the binary.
#
# Options: --baseline-dir DIR, --manifest FILE, --views a,b,c, --threshold PCT.
# Environment: GODOT, VISUAL_BASELINE_DIR, VISUAL_WORK_DIR, VISUAL_MANIFEST,
# VISUAL_THRESHOLD, VISUAL_CAPTURE_TIMEOUT.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PYTHON="${PYTHON:-python3}"
GODOT_BIN="${GODOT:-godot}"
BASELINE_DIR="${VISUAL_BASELINE_DIR:-/tmp/opencode/townsmith-visual/baseline}"
WORK_DIR="${VISUAL_WORK_DIR:-/tmp/opencode/townsmith-visual/work}"
MANIFEST="${VISUAL_MANIFEST:-$ROOT/benchmarks/visual/ui_baseline.json}"
THRESHOLD="${VISUAL_THRESHOLD:-}"
VIEWS=""
CAPTURE_TIMEOUT="${VISUAL_CAPTURE_TIMEOUT:-300}"
MODE="compare"
JSON=0

usage() {
	cat <<'USAGE'
Usage: scripts/visual_regression.sh [options]

  --capture          Render into the baseline directory (no manifest change)
  --update           Render, replace the baseline, and rewrite the manifest
  --compare          Render and compare against the baseline (default)
  --self-test        Run deterministic image-math cases (no Godot, no display)
  --json             Print one compact JSON summary
  --baseline-dir DIR Baseline PNG directory (default: /tmp/opencode/townsmith-visual/baseline)
  --manifest FILE    Manifest path (default: benchmarks/visual/ui_baseline.json)
  --views a,b,c      Capture only these UI states
  --threshold PCT    Mean-absolute-difference threshold percent (default: manifest or 0.5)
  -h, --help         Show this help

Requires Godot 4.7+ and a display (DISPLAY, WAYLAND_DISPLAY, or xvfb-run) for
every mode except --self-test.
USAGE
}

while [ $# -gt 0 ]; do
	case "$1" in
		--capture) MODE="capture" ;;
		--update) MODE="update" ;;
		--compare) MODE="compare" ;;
		--self-test) MODE="self-test" ;;
		--json) JSON=1 ;;
		--baseline-dir)
			shift
			[ $# -gt 0 ] || { echo "visual_regression: --baseline-dir needs a value" >&2; exit 2; }
			BASELINE_DIR="$1"
			;;
		--manifest)
			shift
			[ $# -gt 0 ] || { echo "visual_regression: --manifest needs a value" >&2; exit 2; }
			MANIFEST="$1"
			;;
		--views)
			shift
			[ $# -gt 0 ] || { echo "visual_regression: --views needs a value" >&2; exit 2; }
			VIEWS="$1"
			;;
		--threshold)
			shift
			[ $# -gt 0 ] || { echo "visual_regression: --threshold needs a value" >&2; exit 2; }
			THRESHOLD="$1"
			;;
		-h|--help) usage; exit 0 ;;
		*)
			echo "visual_regression: unknown option: $1" >&2
			usage >&2
			exit 2
			;;
	esac
	shift
done

json_flag=()
if [ "$JSON" = 1 ]; then
	json_flag=(--json)
fi

if [ "$MODE" = "self-test" ]; then
	exec "$PYTHON" "$ROOT/scripts/visual_regression.py" self-test "${json_flag[@]}"
fi

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi
if ! command -v "$PYTHON" >/dev/null 2>&1; then
	echo "Python not found: $PYTHON (set PYTHON=...)" >&2
	exit 2
fi
if [ -z "${DISPLAY:-}" ] && [ -z "${WAYLAND_DISPLAY:-}" ]; then
	if [ "$JSON" = 1 ]; then
		echo '{"code":"no_display","error":"set DISPLAY or WAYLAND_DISPLAY, or run under xvfb-run","status":"error"}' >&2
	else
		echo "VISUAL status=error code=no_display (set DISPLAY or WAYLAND_DISPLAY, or run under xvfb-run)" >&2
	fi
	exit 2
fi

mkdir -p "$WORK_DIR"
SHARED_HOME="$WORK_DIR/home"
mkdir -p "$SHARED_HOME/data" "$SHARED_HOME/config" "$SHARED_HOME/cache"

# render_to OUT
# Isolated user:// (XDG dirs under the work directory) so menu/settings/save-slot
# state is fixed and a developer's real profile is never read or written.
# Godot output stays in OUT/capture.log; only deterministic VISUAL_CAPTURE
# markers reach the terminal.
render_to() {
	local out="$1"
	local log="$out/capture.log"
	rm -rf "$out"
	mkdir -p "$out"
	local view_args=()
	if [ -n "$VIEWS" ]; then
		view_args=(--views "$VIEWS")
	fi
	local status=0
	set +e
	XDG_DATA_HOME="$SHARED_HOME/data" \
		XDG_CONFIG_HOME="$SHARED_HOME/config" \
		XDG_CACHE_HOME="$SHARED_HOME/cache" \
		timeout "${CAPTURE_TIMEOUT}s" "$GODOT_BIN" \
			--path "$ROOT/godot" \
			--audio-driver Dummy \
			res://visual_capture.tscn -- \
			--out "$out" "${view_args[@]}" >"$log" 2>&1
	status=$?
	set -e
	if [ $status -ne 0 ]; then
		if [ "$JSON" = 1 ]; then
			printf '{"code":"capture_failed","exit":%d,"status":"error"}\n' "$status" >&2
		else
			echo "VISUAL status=error code=capture_failed exit=$status log=$log" >&2
			tail -n 20 "$log" >&2 || true
		fi
		exit 1
	fi
	if ! grep -q '^VISUAL_CAPTURE status=ok ' "$log"; then
		if [ "$JSON" = 1 ]; then
			echo '{"code":"capture_marker","error":"no VISUAL_CAPTURE status=ok marker","status":"error"}' >&2
		else
			echo "VISUAL status=error code=capture_marker log=$log" >&2
			tail -n 20 "$log" >&2 || true
		fi
		exit 1
	fi
	if grep -q '^VISUAL_CAPTURE_VIEW name=.* status=error' "$log"; then
		if [ "$JSON" = 1 ]; then
			echo '{"code":"capture_view","error":"a view failed to render","status":"error"}' >&2
		else
			echo "VISUAL status=error code=capture_view log=$log" >&2
			grep '^VISUAL_CAPTURE_VIEW name=.* status=error' "$log" >&2 || true
		fi
		exit 1
	fi
	if [ "$JSON" != 1 ]; then
		grep '^VISUAL_CAPTURE' "$log" || true
	fi
}

# replace_baseline SRC
# Swap in a complete render only after it succeeded, so a failed capture can
# never destroy the previous baseline.
replace_baseline() {
	local src="$1"
	local parent
	parent="$(dirname "$BASELINE_DIR")"
	mkdir -p "$parent"
	local staging="$parent/.baseline.$$"
	rm -rf "$staging"
	cp -a "$src" "$staging"
	rm -rf "$BASELINE_DIR"
	mv "$staging" "$BASELINE_DIR"
}

capture_count() {
	grep -c '^VISUAL_CAPTURE_VIEW name=.* status=ok' "$1" || true
}

case "$MODE" in
	capture)
		CAP="$WORK_DIR/capture"
		render_to "$CAP"
		mkdir -p "$BASELINE_DIR"
		cp -f "$CAP"/*.png "$BASELINE_DIR"/
		COUNT="$(capture_count "$CAP/capture.log")"
		if [ "$JSON" = 1 ]; then
			printf '{"baseline":"%s","changed":0,"images":%d,"mode":"capture","status":"ok"}\n' "$BASELINE_DIR" "$COUNT"
		else
			echo "VISUAL status=ok images=$COUNT changed=0 mode=capture baseline=$BASELINE_DIR"
		fi
		;;
	update)
		CAP="$WORK_DIR/update"
		render_to "$CAP"
		replace_baseline "$CAP"
		GODOT_VERSION="$("$GODOT_BIN" --version 2>/dev/null | head -1 || echo unknown)"
		manifest_args=(
			manifest
			--dir "$BASELINE_DIR"
			--out "$MANIFEST"
			--godot "$GODOT_VERSION"
		)
		if [ -n "$THRESHOLD" ]; then
			manifest_args+=(--threshold "$THRESHOLD")
		fi
		"$PYTHON" "$ROOT/scripts/visual_regression.py" "${manifest_args[@]}" "${json_flag[@]}"
		;;
	compare)
		CUR="$WORK_DIR/current"
		render_to "$CUR"
		compare_args=(
			compare
			--manifest "$MANIFEST"
			--baseline-dir "$BASELINE_DIR"
			--current-dir "$CUR"
		)
		if [ -n "$THRESHOLD" ]; then
			compare_args+=(--threshold "$THRESHOLD")
		fi
		status=0
		"$PYTHON" "$ROOT/scripts/visual_regression.py" "${compare_args[@]}" "${json_flag[@]}" || status=$?
		exit "$status"
		;;
esac
