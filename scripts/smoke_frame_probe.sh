#!/usr/bin/env bash
# Headless smoke for scripts/frame_probe.sh.
#
# Runs the probe in --smoke mode (3 s, one run, headless), checks the report
# JSON shape and frame-time fields, and asserts the FRAME_PROBE marker. It
# does not produce release evidence and needs no display.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

REPORT="$TMP/frame_probe.json"
LOG="$TMP/frame_probe.log"

if ! GODOT="$GODOT_BIN" env -u DISPLAY -u WAYLAND_DISPLAY timeout 420s \
	"$ROOT/scripts/frame_probe.sh" --smoke --out "$REPORT" >"$LOG" 2>&1; then
	cat "$LOG" >&2
	echo "FRAME_PROBE_SMOKE status=failed" >&2
	exit 1
fi

if ! grep -Eq '^FRAME_PROBE status=ok fps=[0-9]+([.][0-9]+)? p95_ms=[0-9]+([.][0-9]+)? ' "$LOG"; then
	cat "$LOG" >&2
	echo "FRAME_PROBE_SMOKE status=failed reason=marker" >&2
	exit 1
fi

python3 - "$REPORT" <<'PY'
import json
import math
import pathlib
import sys

path = pathlib.Path(sys.argv[1])
if not path.exists():
    raise SystemExit("frame_probe smoke failed: report missing")
data = json.loads(path.read_text())
for key in ("format_version", "suite", "generated_at", "mode", "headless", "route",
            "config", "build", "hardware", "results", "runs"):
    if key not in data:
        raise SystemExit(f"frame_probe smoke failed: missing key {key}")
if data["suite"] != "frame_probe" or data["format_version"] != 1:
    raise SystemExit("frame_probe smoke failed: report identity")
if data["mode"] != "headless" or data["headless"] is not True:
    raise SystemExit("frame_probe smoke failed: smoke must run headless")
if data["representative"] is not False:
    raise SystemExit("frame_probe smoke failed: headless report marked representative")
if len(data["runs"]) != 1:
    raise SystemExit(f"frame_probe smoke failed: runs={len(data['runs'])}")
if data["config"]["seconds"] != 3 or data["config"]["runs"] != 1:
    raise SystemExit(f"frame_probe smoke failed: config={data['config']}")
sha = data["route"].get("sha256") or ""
if len(sha) != 64 or any(ch not in "0123456789abcdef" for ch in sha):
    raise SystemExit(f"frame_probe smoke failed: route sha256={sha!r}")
for key in ("commit",):
    if not data["build"].get(key):
        raise SystemExit(f"frame_probe smoke failed: build.{key} empty")
for key in ("fps_avg", "fps_low_1pct", "frametime_ms_p50", "frametime_ms_p95", "frametime_ms_p99"):
    value = data["results"].get(key)
    if not isinstance(value, (int, float)) or not math.isfinite(value) or value <= 0:
        raise SystemExit(f"frame_probe smoke failed: results.{key}={value!r}")
if data["results"]["frames"] <= 0:
    raise SystemExit("frame_probe smoke failed: no frames recorded")
hw = data["hardware"]
for key in ("gpu", "gpu_driver", "gpu_memory_mb", "resolution"):
    if key not in hw:
        raise SystemExit(f"frame_probe smoke failed: hardware.{key} missing")
    if hw[key] is not None and key in ("gpu", "gpu_driver") and not isinstance(hw[key], str):
        raise SystemExit(f"frame_probe smoke failed: hardware.{key} type")
print(
    "FRAME_PROBE_REPORT fps={:.1f} p50={:.2f} p95={:.2f} p99={:.2f} "
    "frames={} gpu={} driver={} resolution={}".format(
        data["results"]["fps_avg"],
        data["results"]["frametime_ms_p50"],
        data["results"]["frametime_ms_p95"],
        data["results"]["frametime_ms_p99"],
        data["results"]["frames"],
        hw["gpu"] if hw["gpu"] is not None else "null",
        hw["gpu_driver"] if hw["gpu_driver"] is not None else "null",
        hw["resolution"] if hw["resolution"] is not None else "null",
    )
)
PY

read -r FPS P95 < <(python3 - "$REPORT" <<'PY'
import json
import pathlib
import sys

data = json.loads(pathlib.Path(sys.argv[1]).read_text())
print(f"{data['results']['fps_avg']:.1f} {data['results']['frametime_ms_p95']:.2f}")
PY
)
echo "FRAME_PROBE_SMOKE status=ok fps=$FPS p95_ms=$P95 report=$REPORT"
