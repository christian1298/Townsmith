#!/usr/bin/env bash
# Full UI capture matrix for manual visual review (docs/13 §7.3).
#
# Renders the six UI states (main menu, Settings overlay, HUD, F1 dashboard,
# Build catalog modal, District overview) for every theme x UI-scale cell:
#
#   dark, light, high_contrast  x  100, 150, 200  x  6 views = 54 PNGs
#
# into /tmp/opencode/ui-matrix/<theme>/<scale>/<view>.png (override with
# VISUAL_MATRIX_DIR). The matrix is a review aid, not a gate: it has no
# baseline or manifest and never writes into the repository.
#
# The three themes are the three Settings Theme modes (dark, light,
# high_contrast; docs/13 §7.1). The separate high_contrast *color mode* is not
# part of this axis.
#
# Display-backed only, like scripts/visual_regression.sh: Godot's headless
# driver is the dummy renderer and cannot read back a viewport texture. The
# script reuses the same deterministic setup (fixed world state, reduced
# motion, English, isolated user://) through godot/visual_capture.gd.
#
#   ./scripts/visual_matrix.sh                       # full 3 x 3 x 6 matrix
#   ./scripts/visual_matrix.sh --themes dark,light
#   ./scripts/visual_matrix.sh --scales 100,200
#   ./scripts/visual_matrix.sh --views hud,dashboard
#
# Options: --themes LIST, --scales LIST, --views LIST, --out DIR.
# Environment: GODOT, VISUAL_MATRIX_DIR, VISUAL_MATRIX_TIMEOUT.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"
OUT_DIR="${VISUAL_MATRIX_DIR:-/tmp/opencode/ui-matrix}"
CAPTURE_TIMEOUT="${VISUAL_MATRIX_TIMEOUT:-1800}"
THEMES=""
SCALES=""
VIEWS=""

usage() {
	cat <<'USAGE'
Usage: scripts/visual_matrix.sh [options]

  --themes LIST   Comma-separated themes (dark,light,high_contrast; default all)
  --scales LIST   Comma-separated UI scales (100,125,150,200; default 100,150,200)
  --views LIST    Comma-separated UI states (default all six)
  --out DIR       Output root (default: /tmp/opencode/ui-matrix)
  -h, --help      Show this help

Writes <out>/<theme>/<scale>/<view>.png at 1920x1080 and never commits PNGs.
Requires Godot 4.7+ and a display (DISPLAY, WAYLAND_DISPLAY, or xvfb-run).
USAGE
}

while [ $# -gt 0 ]; do
	case "$1" in
		--themes)
			shift
			[ $# -gt 0 ] || { echo "visual_matrix: --themes needs a value" >&2; exit 2; }
			THEMES="$1"
			;;
		--scales)
			shift
			[ $# -gt 0 ] || { echo "visual_matrix: --scales needs a value" >&2; exit 2; }
			SCALES="$1"
			;;
		--views)
			shift
			[ $# -gt 0 ] || { echo "visual_matrix: --views needs a value" >&2; exit 2; }
			VIEWS="$1"
			;;
		--out)
			shift
			[ $# -gt 0 ] || { echo "visual_matrix: --out needs a value" >&2; exit 2; }
			OUT_DIR="$1"
			;;
		-h|--help) usage; exit 0 ;;
		*)
			echo "visual_matrix: unknown option: $1" >&2
			usage >&2
			exit 2
			;;
	esac
	shift
done

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi
if [ -z "${DISPLAY:-}" ] && [ -z "${WAYLAND_DISPLAY:-}" ]; then
	echo "VISUAL_MATRIX status=error code=no_display (set DISPLAY or WAYLAND_DISPLAY, or run under xvfb-run)" >&2
	exit 2
fi

WORK_DIR="${VISUAL_MATRIX_WORK_DIR:-/tmp/opencode/townsmith-visual-matrix/work}"
SHARED_HOME="$WORK_DIR/home"
rm -rf "$WORK_DIR"
mkdir -p "$SHARED_HOME/data" "$SHARED_HOME/config" "$SHARED_HOME/cache"
mkdir -p "$OUT_DIR"
LOG="$WORK_DIR/capture.log"

extra_args=(--matrix)
if [ -n "$THEMES" ]; then
	extra_args+=(--themes "$THEMES")
fi
if [ -n "$SCALES" ]; then
	extra_args+=(--scales "$SCALES")
fi
if [ -n "$VIEWS" ]; then
	extra_args+=(--views "$VIEWS")
fi

status=0
set +e
XDG_DATA_HOME="$SHARED_HOME/data" \
	XDG_CONFIG_HOME="$SHARED_HOME/config" \
	XDG_CACHE_HOME="$SHARED_HOME/cache" \
	timeout "${CAPTURE_TIMEOUT}s" "$GODOT_BIN" \
		--path "$ROOT/godot" \
		--audio-driver Dummy \
		res://visual_capture.tscn -- \
		--out "$OUT_DIR" "${extra_args[@]}" >"$LOG" 2>&1
status=$?
set -e
if [ $status -ne 0 ]; then
	echo "VISUAL_MATRIX status=error code=capture_failed exit=$status log=$LOG" >&2
	tail -n 20 "$LOG" >&2 || true
	exit 1
fi
if ! grep -q '^VISUAL_CAPTURE status=ok ' "$LOG"; then
	echo "VISUAL_MATRIX status=error code=capture_marker log=$LOG" >&2
	tail -n 20 "$LOG" >&2 || true
	exit 1
fi
if grep -q '^VISUAL_CAPTURE_COMBO .* status=error' "$LOG"; then
	echo "VISUAL_MATRIX status=error code=capture_combo log=$LOG" >&2
	grep '^VISUAL_CAPTURE_COMBO .* status=error' "$LOG" >&2 || true
	exit 1
fi

IMAGES="$(find "$OUT_DIR" -name '*.png' -type f | wc -l | tr -d ' ')"
COMBOS="$(grep -c '^VISUAL_CAPTURE_COMBO ' "$LOG" || true)"
grep '^VISUAL_CAPTURE_COMBO ' "$LOG" || true
echo "VISUAL_MATRIX status=ok combos=$COMBOS images=$IMAGES out=$OUT_DIR log=$LOG"
