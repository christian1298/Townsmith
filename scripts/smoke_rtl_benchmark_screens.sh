#!/usr/bin/env bash
# RTL mirroring contract for the benchmark report screen (`bench_screen.gd`)
# and Q-101 playtest capture form (`playtest_capture.gd`) (docs/16 §11c).
#
# Builds the debug GDExtension when missing, imports once with the usual
# clean-worktree retry, generates a pseudo-RTL world table with
# `scripts/check_pseudo_locale.py --rtl`, and runs the headless screen contract
# at 1920x1080 under an isolated XDG_DATA_HOME. Requires:
#   RTL_BENCHMARK_SCREENS status=ok checks=<n> rtl=1 en=1 pad=1 layout=1 data=1 i18n=1
# and prints RTL_BENCHMARK_SCREENS_SMOKE OK.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

if [[ ! -f "$ROOT/godot/bin/libtownsmith_core.so" ]]; then
	echo "Building debug GDExtension..."
	"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
fi

# Godot 4.7 can abort the first headless import while creating the project
# cache in a clean worktree. Retry once; a real failure still fails.
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

SMOKE_DIR="$(cd "$(mktemp -d)" && pwd)"
trap 'rm -rf "$SMOKE_DIR"' EXIT
PSEUDO_JSON="$SMOKE_DIR/pseudo_rtl.json"
RTL_REPORT="$SMOKE_DIR/pseudo_rtl_report.json"
BENCH_REPORT="$SMOKE_DIR/bench_report.json"
GATE_MISSING="$SMOKE_DIR/gate-missing"
mkdir -p "$GATE_MISSING"

set +e
RTL_GATE_OUT="$(python3 "$ROOT/scripts/check_pseudo_locale.py" --rtl --report "$RTL_REPORT" 2>&1)"
RTL_GATE_STATUS=$?
set -e
if [[ $RTL_GATE_STATUS -ne 0 ]]; then
	printf '%s\n' "$RTL_GATE_OUT" >&2
	echo "Pseudo-RTL gate failed: exit $RTL_GATE_STATUS" >&2
	exit 1
fi
if ! grep -Eq '^PSEUDO_LOCALE_RTL editor=[0-9]+ world=[0-9]+ content=[0-9]+ long=[0-9]+ dir=rtl status=ok$' <<<"$RTL_GATE_OUT"; then
	echo "Pseudo-RTL gate marker mismatch" >&2
	exit 1
fi

python3 - "$ROOT" "$PSEUDO_JSON" <<'PY'
import json
import sys
from pathlib import Path

root = Path(sys.argv[1])
out = Path(sys.argv[2])
sys.path.insert(0, str(root / "scripts"))
import check_pseudo_locale as gate

text = (root / "godot/world_i18n.gd").read_text(encoding="utf-8")
rows = gate.parse_locale(text, "TABLES", "en")
table = {key: gate.pseudo_rtl(value) for key, value in rows}
out.write_text(json.dumps(table, ensure_ascii=False, sort_keys=True), encoding="utf-8")
PY

PLAYBACK_ROUTE="$SMOKE_DIR/playback_route.json"
cat >"$PLAYBACK_ROUTE" <<'JSON'
{
  "id": "rtl_benchmark_smoke_route_v1",
  "description": "Temp RTL playback fixture; not a benchmark scene.",
  "duration_seconds": 2,
  "warmup_seconds": 0,
  "waypoints": [
    { "t": 0.0, "position": [0, 40, 120], "look_at": [0, 10, 0], "fov": 70 },
    { "t": 0.5, "position": [80, 60, 0], "look_at": [0, 10, 0], "fov": 65 },
    { "t": 1.0, "position": [-40, 50, -120], "look_at": [0, 10, 0], "fov": 75 }
  ]
}
JSON

set +e
OUTPUT="$(LC_ALL=C LANG=C XDG_DATA_HOME="$SMOKE_DIR/xdg" timeout 180s \
	"$GODOT_BIN" --headless --fixed-fps 60 --path "$ROOT/godot" \
	--script res://rtl_benchmark_screens_smoke.gd -- \
	"--pseudo-rtl=$PSEUDO_JSON" \
	--playback-route "$PLAYBACK_ROUTE" \
	--gate-dir "$GATE_MISSING" \
	--output "$BENCH_REPORT" \
	--locale en 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "RTL benchmark screens smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
if grep -Eq 'SCRIPT ERROR|Parse Error|Failed to load script' <<<"$OUTPUT"; then
	echo "RTL benchmark screens smoke failed: script or parse error" >&2
	exit 1
fi

LINE="$(grep '^RTL_BENCHMARK_SCREENS status=' <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^RTL_BENCHMARK_SCREENS\ status=ok\ checks=[0-9]+\ rtl=1\ en=1\ pad=1\ layout=1\ data=1\ i18n=1$ ]]; then
	echo "RTL benchmark screens smoke contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi

if [[ ! -s "$BENCH_REPORT" ]]; then
	echo "RTL benchmark screens smoke failed: benchmark report missing" >&2
	exit 1
fi

echo "$LINE"
echo "RTL_BENCHMARK_SCREENS_SMOKE OK"
