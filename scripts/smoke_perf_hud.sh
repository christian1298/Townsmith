#!/usr/bin/env bash
# Opt-in developer performance HUD contract (docs/100, docs/101, docs/102).
#
# Runs the dedicated headless contract with a fixed 60 fps clock so the manual
# throttle ticks are deterministic:
#
#   PERF_HUD status=ok checks=<n> toggle=1 persist=1 throttle=1 noninteractive=1 bench=1
#   PERF_HUD_DETAIL status=ok checks=<n> page=1 cycle=1 render=1 world=1 city=1 dash=1 i18n=1
#
# It proves the overlay is hidden by default, F3 shows/hides it, the toggle
# survives a reload through the per-profile config, updates never exceed
# 4 Hz, no control accepts mouse/focus, the polite status announcement fires
# once per enable, `--perf-hud` forces it on without writing a preference, and
# the off state leaves a deterministic streamed render checksum unchanged. It
# also covers the Basic/Detail page cycle, the `—` fallbacks, and the EN/DE
# detail labels.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"
if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi
if [[ ! -f "$ROOT/godot/bin/libtownsmith_core.so" ]]; then
	echo "GDExtension library missing; building debug..." >&2
	"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
fi
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi
set +e
OUTPUT="$(timeout 120s "$GODOT_BIN" --headless --fixed-fps 60 --path "$ROOT/godot" res://perf_hud_smoke.tscn 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"
if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Performance HUD smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
LINE="$(grep "^PERF_HUD " <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^PERF_HUD\ status=ok\ checks=[0-9]+\ toggle=1\ persist=1\ throttle=1\ noninteractive=1\ bench=1$ ]]; then
	echo "Performance HUD contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
DETAIL_LINE="$(grep "^PERF_HUD_DETAIL " <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$DETAIL_LINE" =~ ^PERF_HUD_DETAIL\ status=ok\ checks=[0-9]+\ page=1\ cycle=1\ render=1\ world=1\ city=1\ dash=1\ i18n=1$ ]]; then
	echo "Performance HUD detail contract mismatch: ${DETAIL_LINE:-no marker}" >&2
	exit 1
fi
echo "PERF_HUD_SMOKE status=ok"
