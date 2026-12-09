#!/usr/bin/env bash
# Repeatable minimum-spec frame-time probe.
#
# Captures FPS and frame-time percentiles for a fixed benchmark route together
# with CPU/GPU/driver/build metadata. This is evidence capture, not a gate: it
# does not change route or benchmark semantics and it never invents hardware
# values. Missing GPU fields are written as null.
#
#   ./scripts/frame_probe.sh --route benchmarks/routes/phase0_city_late.json \
#       --seconds 60 --runs 3 --out benchmarks/results/frame_probe/late.json
#
#   ./scripts/frame_probe.sh --smoke
#
# A real minimum-spec result needs the actual target hardware and a display.
# A headless run validates the route and report path only; its frame times are
# not representative of rendering performance.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"
ROUTE="$ROOT/benchmarks/routes/phase0_city_late.json"
SECONDS_TO_RUN=60
RUNS=3
OUT=""
SMOKE=0
FORCE_HEADLESS=0
CITY_TIER=""
VOXEL_INSTANCES="${VOXEL_INSTANCES:-}"
WARMUP=""

usage() {
	cat <<'USAGE'
Usage: scripts/frame_probe.sh [options]

  --route <path>        Benchmark route (default: benchmarks/routes/phase0_city_late.json)
  --seconds <n>         Measured seconds per run (default: 60)
  --runs <n>            Number of runs (default: 3)
  --out <path>          JSON report path (default: benchmarks/results/frame_probe/frame_probe_<utc>.json)
  --warmup <n>          Warm-up seconds (default: the route's warmup_seconds)
  --city-tier <tier>    Force early|mid|late for a city route (default: inferred from the filename)
  --voxel-instances <n> Voxel-instance count for a phase0_voxel_* route (default: $VOXEL_INSTANCES)
  --headless            Force the headless display driver (not representative)
  --smoke               3 seconds, one run, headless, validates and exits 0
  -h, --help            Show this help

Environment:
  GODOT                 Godot binary (default: godot)
  VOXEL_INSTANCES       Voxel count for a phase0_voxel_* route
  GODOT_TIMEOUT         Per-run timeout in seconds
  TMPDIR                Scratch directory
  FRAME_PROBE_SKIP_BUILD=1  Reuse the existing godot/bin extension build
USAGE
}

fail() {
	echo "frame_probe: $*" >&2
	exit 2
}

while [[ $# -gt 0 ]]; do
	case "$1" in
		--route)
			[[ $# -ge 2 ]] || fail "--route needs a path"
			ROUTE="$2"
			shift 2
			;;
		--seconds)
			[[ $# -ge 2 ]] || fail "--seconds needs a value"
			SECONDS_TO_RUN="$2"
			shift 2
			;;
		--runs)
			[[ $# -ge 2 ]] || fail "--runs needs a value"
			RUNS="$2"
			shift 2
			;;
		--out)
			[[ $# -ge 2 ]] || fail "--out needs a path"
			OUT="$2"
			shift 2
			;;
		--warmup)
			[[ $# -ge 2 ]] || fail "--warmup needs a value"
			WARMUP="$2"
			shift 2
			;;
		--city-tier)
			[[ $# -ge 2 ]] || fail "--city-tier needs a value"
			CITY_TIER="$2"
			shift 2
			;;
		--voxel-instances)
			[[ $# -ge 2 ]] || fail "--voxel-instances needs a value"
			VOXEL_INSTANCES="$2"
			shift 2
			;;
		--headless)
			FORCE_HEADLESS=1
			shift
			;;
		--smoke)
			SMOKE=1
			SECONDS_TO_RUN=3
			RUNS=1
			FORCE_HEADLESS=1
			shift
			;;
		-h|--help)
			usage
			exit 0
			;;
		*)
			fail "unknown argument '$1' (try --help)"
			;;
	esac
done

[[ "$SECONDS_TO_RUN" =~ ^[1-9][0-9]*$ ]] || fail "--seconds must be a positive integer (got '$SECONDS_TO_RUN')"
[[ "$RUNS" =~ ^[1-9][0-9]*$ ]] || fail "--runs must be a positive integer (got '$RUNS')"
if [[ -n "$WARMUP" ]]; then
	[[ "$WARMUP" =~ ^[0-9]+$ ]] || fail "--warmup must be a non-negative integer (got '$WARMUP')"
fi

if [[ "$ROUTE" != /* ]]; then
	ROUTE="$ROOT/$ROUTE"
fi
[[ -f "$ROUTE" ]] || fail "route not found: $ROUTE"

ROUTE_NAME="$(basename "$ROUTE")"
SCENE_ARGS=()
ROUTE_KIND="terrain"
case "$ROUTE_NAME" in
	phase0_city_early.json) ROUTE_KIND="city"; [[ -n "$CITY_TIER" && "$CITY_TIER" != "early" ]] && fail "--city-tier '$CITY_TIER' conflicts with $ROUTE_NAME"; CITY_TIER="early" ;;
	phase0_city_mid.json) ROUTE_KIND="city"; [[ -n "$CITY_TIER" && "$CITY_TIER" != "mid" ]] && fail "--city-tier '$CITY_TIER' conflicts with $ROUTE_NAME"; CITY_TIER="mid" ;;
	phase0_city_late.json) ROUTE_KIND="city"; [[ -n "$CITY_TIER" && "$CITY_TIER" != "late" ]] && fail "--city-tier '$CITY_TIER' conflicts with $ROUTE_NAME"; CITY_TIER="late" ;;
	phase0_city_*.json)
		[[ -n "$CITY_TIER" ]] || fail "city route $ROUTE_NAME needs --city-tier early|mid|late"
		ROUTE_KIND="city"
		;;
	phase0_voxel_*.json) ROUTE_KIND="voxel" ;;
esac
if [[ "$ROUTE_KIND" == "city" ]]; then
	case "$CITY_TIER" in
		early|mid|late) ;;
		*) fail "--city-tier must be early, mid, or late (got '$CITY_TIER')" ;;
	esac
	SCENE_ARGS+=(--city-tier "$CITY_TIER")
elif [[ "$ROUTE_KIND" == "voxel" ]]; then
	[[ -n "$VOXEL_INSTANCES" ]] || fail "voxel route $ROUTE_NAME needs --voxel-instances N (or VOXEL_INSTANCES)"
	[[ "$VOXEL_INSTANCES" =~ ^[1-9][0-9]*$ ]] || fail "--voxel-instances must be a positive integer (got '$VOXEL_INSTANCES')"
	SCENE_ARGS+=(--voxel-instances "$VOXEL_INSTANCES")
elif [[ -n "$CITY_TIER" ]]; then
	fail "--city-tier is only valid for phase0_city_* routes (got $ROUTE_NAME)"
fi

if [[ -n "$WARMUP" ]]; then
	SCENE_ARGS+=(--warmup "$WARMUP")
fi

if [[ "$SMOKE" == "1" && -z "$WARMUP" ]]; then
	SCENE_ARGS+=(--warmup 1)
fi

if [[ -z "$OUT" ]]; then
	STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
	OUT="$ROOT/benchmarks/results/frame_probe/frame_probe_${STAMP}.json"
elif [[ -d "$OUT" || "$OUT" == */ ]]; then
	STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
	OUT="${OUT%/}/frame_probe_${STAMP}.json"
fi
mkdir -p "$(dirname "$OUT")"
if [[ "$OUT" == *.json ]]; then
	OUT_MD="${OUT%.json}.md"
else
	OUT_MD="${OUT}.md"
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

HEADLESS=0
if [[ "$FORCE_HEADLESS" == "1" ]]; then
	HEADLESS=1
elif [[ -z "${DISPLAY:-}" && -z "${WAYLAND_DISPLAY:-}" ]]; then
	HEADLESS=1
fi

if [[ "$HEADLESS" == "1" ]]; then
	echo "frame_probe: no display (or --headless); running headless. Frame times are not representative of rendering." >&2
fi

if [[ "${FRAME_PROBE_SKIP_BUILD:-0}" != "1" ]]; then
	"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
fi

IMPORT_TIMEOUT="${IMPORT_TIMEOUT:-180}"
if ! timeout "$IMPORT_TIMEOUT" "$GODOT_BIN" --headless --path "$ROOT/godot" --import >"$TMP/import.log" 2>&1; then
	# Godot 4.7 can abort the first headless import while creating the project
	# cache; retry once, mirroring bench_godot.sh.
	if ! timeout "$IMPORT_TIMEOUT" "$GODOT_BIN" --headless --path "$ROOT/godot" --import >>"$TMP/import.log" 2>&1; then
		echo "frame_probe: Godot import failed" >&2
		tail -20 "$TMP/import.log" >&2 || true
		exit 1
	fi
fi

GODOT_FLAGS=()
if [[ "$HEADLESS" == "1" ]]; then
	GODOT_FLAGS+=(--headless)
fi

RUN_TIMEOUT="${GODOT_TIMEOUT:-$((SECONDS_TO_RUN + 240))}"
for run in $(seq 1 "$RUNS"); do
	RUN_JSON="$TMP/run_${run}.json"
	RUN_LOG="$TMP/run_${run}.log"
	if ! timeout "$RUN_TIMEOUT" "$GODOT_BIN" ${GODOT_FLAGS[@]+"${GODOT_FLAGS[@]}"} --path "$ROOT/godot" \
		res://benchmark.tscn -- \
		--route "$ROUTE" \
		--output "$RUN_JSON" \
		--duration "$SECONDS_TO_RUN" \
		${SCENE_ARGS[@]+"${SCENE_ARGS[@]}"} >"$RUN_LOG" 2>&1; then
		status=$?
		echo "frame_probe: run $run failed or timed out after ${RUN_TIMEOUT}s (exit $status)" >&2
		tail -20 "$RUN_LOG" >&2 || true
		exit "$status"
	fi
	[[ -s "$RUN_JSON" ]] || fail "run $run wrote no report: $RUN_JSON"
	echo "frame_probe: run $run/$RUNS complete" >&2
done

ROUTE_SHA="$(sha256sum "$ROUTE" | awk '{print $1}')"
COMMIT="$(git -C "$ROOT" rev-parse HEAD 2>/dev/null || true)"
DIRTY=""
if [[ -n "$COMMIT" ]]; then
	if [[ -n "$(git -C "$ROOT" status --porcelain 2>/dev/null || true)" ]]; then
		DIRTY=1
	else
		DIRTY=0
	fi
fi
case "$ROUTE" in
	"$ROOT"/*) ROUTE_LABEL="${ROUTE#"$ROOT"/}" ;;
	*) ROUTE_LABEL="$ROUTE" ;;
esac

python3 - "$TMP" "$ROUTE_LABEL" "$ROUTE_SHA" "$SECONDS_TO_RUN" "$RUNS" \
	"$COMMIT" "$DIRTY" "$HEADLESS" "$SMOKE" "$OUT" "$OUT_MD" <<'PY'
import json
import math
import pathlib
import platform
import re
import shutil
import statistics
import subprocess
import sys
from datetime import datetime, timezone

(
    tmp,
    route_label,
    route_sha,
    seconds_s,
    runs_s,
    commit,
    dirty_s,
    headless_s,
    smoke_s,
    out_path,
    out_md,
) = sys.argv[1:12]

tmp = pathlib.Path(tmp)
out_path = pathlib.Path(out_path)
out_md = pathlib.Path(out_md)
seconds = int(seconds_s)
runs = int(runs_s)
smoke = smoke_s == "1"
forced_headless = headless_s == "1"

def command(args, timeout=5):
    if shutil.which(args[0]) is None and not pathlib.Path(args[0]).exists():
        return None
    try:
        completed = subprocess.run(
            args,
            capture_output=True,
            text=True,
            timeout=timeout,
            env={"LC_ALL": "C", "PATH": "/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"},
        )
    except (OSError, subprocess.CalledProcessError, subprocess.TimeoutExpired):
        return None
    if completed.returncode != 0:
        return None
    return completed.stdout.strip()

def finite_positive(value):
    return isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(value) and value > 0

records = []
for index in range(1, runs + 1):
    path = tmp / f"run_{index}.json"
    try:
        record = json.loads(path.read_text())
    except (OSError, json.JSONDecodeError) as error:
        raise SystemExit(f"frame_probe: cannot read {path}: {error}") from error
    results = record.get("results") or {}
    missing = [key for key in ("fps_avg", "frametime_ms_median", "frametime_ms_p95", "frametime_ms_p99") if key not in results]
    if missing:
        raise SystemExit(f"frame_probe: run {index} is missing results keys {missing}")
    invalid = [key for key in ("fps_avg", "frametime_ms_median", "frametime_ms_p95", "frametime_ms_p99") if not finite_positive(results[key])]
    if invalid:
        raise SystemExit(f"frame_probe: run {index} has non-finite/non-positive results {invalid}")
    frames = record.get("frames")
    if not isinstance(frames, int) or frames <= 0:
        raise SystemExit(f"frame_probe: run {index} recorded no frames")
    records.append(record)

def median_of(key):
    return statistics.median(record["results"][key] for record in records)

first = records[0]
headless = bool(first.get("headless")) or forced_headless
if any(bool(record.get("headless")) != headless for record in records):
    raise SystemExit("frame_probe: runs disagree on headless mode")

hardware_engine = first.get("hardware") or {}
engine = first.get("engine") or {}

# CPU: /proc/cpuinfo is authoritative when present.
cpu_name = None
cpu_cores = None
cpu_logical = None
cpuinfo = pathlib.Path("/proc/cpuinfo")
if cpuinfo.exists():
    text = cpuinfo.read_text(errors="replace")
    match = re.search(r"^model name\s*:\s*(.+)$", text, re.MULTILINE)
    if match:
        cpu_name = match.group(1).strip()
    logical = len(re.findall(r"^processor\s*:", text, re.MULTILINE))
    if logical:
        cpu_logical = logical
    pairs = set(re.findall(r"^physical id\s*:\s*(\d+)$[\s\S]*?^core id\s*:\s*(\d+)$", text, re.MULTILINE))
    if pairs:
        cpu_cores = len(pairs)
if cpu_name is None:
    cpu_name = hardware_engine.get("processor") or None
if cpu_logical is None:
    value = hardware_engine.get("logical_processor_count")
    cpu_logical = int(value) if isinstance(value, int) and value > 0 else None
if cpu_cores is None and cpu_logical is not None:
    cpu_cores = cpu_logical

ram_gb = None
meminfo = pathlib.Path("/proc/meminfo")
if meminfo.exists():
    match = re.search(r"^MemTotal:\s*(\d+)\s*kB$", meminfo.read_text(errors="replace"), re.MULTILINE)
    if match:
        ram_gb = round(int(match.group(1)) / 1024 / 1024, 1)

kernel = platform.release() or None
os_name = hardware_engine.get("os") or platform.system() or None
os_version = hardware_engine.get("os_version") or platform.version() or None
os_release = pathlib.Path("/etc/os-release")
if os_release.exists():
    for line in os_release.read_text(errors="replace").splitlines():
        if line.startswith("PRETTY_NAME="):
            os_name = line.split("=", 1)[1].strip().strip('"')
            break

# GPU: nvidia-smi first, then lspci, then the engine's adapter name.
gpu = None
gpu_memory_mb = None
gpu_driver = None
smi = command(["nvidia-smi", "-i", "0", "--query-gpu=name,memory.total,driver_version", "--format=csv,noheader"])
if smi:
    first_line = smi.splitlines()[0]
    parts = [part.strip() for part in first_line.split(",")]
    if parts and parts[0] and parts[0] != "N/A":
        gpu = parts[0]
    if len(parts) > 1:
        match = re.match(r"(\d+)", parts[1])
        if match:
            gpu_memory_mb = int(match.group(1))
    if len(parts) > 2 and parts[2] and parts[2] != "N/A":
        gpu_driver = parts[2]

gpu_pci = None
lspci = command(["lspci", "-nn"])
if lspci:
    controllers = [
        line.strip()
        for line in lspci.splitlines()
        if re.search(r"\b(VGA compatible controller|3D controller|Display controller)\b", line)
    ]
    if controllers:
        chosen = next((line for line in controllers if re.search(r"NVIDIA|GeForce|Radeon|Arc", line)), controllers[0])
        gpu_pci = chosen
        match = re.match(r"^\S+\s+[^:]+:\s*(.+)$", chosen)
        if gpu is None and match:
            gpu = match.group(1).strip()

adapter = hardware_engine.get("video_adapter")
if isinstance(adapter, str) and adapter.strip().lower() in {"unknown", "n/a", ""}:
    adapter = None
if gpu is None and adapter:
    gpu = adapter.strip()
gpu_vendor = hardware_engine.get("video_vendor") or None
if isinstance(gpu_vendor, str) and gpu_vendor.strip().lower() in {"unknown", "n/a", ""}:
    gpu_vendor = None
gpu_api = hardware_engine.get("video_api") or None
if isinstance(gpu_api, str) and gpu_api.strip().lower() in {"unknown", "n/a", ""}:
    gpu_api = None

window = hardware_engine.get("window_size")
resolution = None
if isinstance(window, list) and len(window) == 2 and all(isinstance(item, int) and item > 0 for item in window):
    resolution = [window[0], window[1]]
if headless:
    # Headless DisplayServer has no real surface; do not report a resolution
    # that was never rendered.
    resolution = None

refresh_rate = hardware_engine.get("refresh_rate_hz")
if not isinstance(refresh_rate, (int, float)) or isinstance(refresh_rate, bool) or refresh_rate <= 0:
    refresh_rate = None

def text_or_none(value):
    return value if isinstance(value, str) and value.strip() else None

hardware = {
    "cpu": text_or_none(cpu_name),
    "cpu_physical_cores": cpu_cores,
    "cpu_logical_cores": cpu_logical,
    "ram_gb": ram_gb,
    "gpu": text_or_none(gpu),
    "gpu_vendor": text_or_none(gpu_vendor),
    "gpu_renderer": text_or_none(adapter),
    "gpu_memory_mb": gpu_memory_mb,
    "gpu_driver": text_or_none(gpu_driver),
    "gpu_api": text_or_none(gpu_api),
    "gpu_pci": text_or_none(gpu_pci),
    "os": text_or_none(os_name),
    "os_version": text_or_none(os_version),
    "kernel": kernel,
    "display_server": text_or_none(hardware_engine.get("display_server")),
    "refresh_rate_hz": refresh_rate,
    "resolution": resolution,
}

results = {
    "fps_avg": median_of("fps_avg"),
    "fps_min": min(record["results"]["fps_avg"] for record in records),
    "fps_low_1pct": median_of("fps_low_1pct"),
    "frametime_ms_p50": median_of("frametime_ms_median"),
    "frametime_ms_p95": median_of("frametime_ms_p95"),
    "frametime_ms_p99": median_of("frametime_ms_p99"),
    "hitches_16ms": median_of("hitches_16ms"),
    "hitches_33ms": median_of("hitches_33ms"),
    "frames": int(statistics.median(record.get("frames", 0) for record in records)),
}

per_run = []
for index, record in enumerate(records, start=1):
    metrics = record["results"]
    per_run.append({
        "run": index,
        "fps_avg": metrics["fps_avg"],
        "fps_low_1pct": metrics.get("fps_low_1pct"),
        "frametime_ms_p50": metrics["frametime_ms_median"],
        "frametime_ms_p95": metrics["frametime_ms_p95"],
        "frametime_ms_p99": metrics["frametime_ms_p99"],
        "frametime_ms_min": metrics.get("frametime_ms_min"),
        "frametime_ms_max": metrics.get("frametime_ms_max"),
        "frames": record.get("frames"),
    })

report = {
    "format_version": 1,
    "suite": "frame_probe",
    "generated_at": datetime.now(timezone.utc).isoformat(),
    "smoke": smoke,
    "mode": "headless" if headless else "windowed",
    "headless": headless,
    "representative": not headless,
    "route": {
        "path": route_label,
        "id": first.get("route"),
        "sha256": route_sha,
    },
    "config": {
        "seconds": seconds,
        "runs": runs,
        "warmup_s": first.get("warmup_s"),
        "requested_headless": forced_headless,
    },
    "build": {
        "commit": commit or None,
        "dirty": None if dirty_s == "" else dirty_s == "1",
    },
    "engine": engine,
    "hardware": hardware,
    "results": results,
    "runs": per_run,
    "notes": [
        "Headless runs do not measure rendering; use a display and the target hardware for release evidence."
        if headless else
        "Frame times were measured with a display at the window size recorded in hardware.resolution.",
        "Missing hardware fields are null; values are not inferred or invented.",
    ],
}

if smoke:
    # --smoke is a harness check: the report must parse and carry real
    # frame-time numbers from at least one run.
    for key in ("fps_avg", "frametime_ms_p50", "frametime_ms_p95", "frametime_ms_p99"):
        value = results[key]
        if not finite_positive(value):
            raise SystemExit(f"frame_probe smoke failed: results.{key}={value!r}")
    if len(per_run) != 1:
        raise SystemExit(f"frame_probe smoke failed: expected 1 run, got {len(per_run)}")
    if not commit:
        raise SystemExit("frame_probe smoke failed: build commit is empty")

def fmt(value, digits=1, suffix=""):
    if value is None:
        return "—"
    if isinstance(value, bool):
        return "yes" if value else "no"
    if isinstance(value, (int, float)):
        return f"{value:.{digits}f}{suffix}"
    return str(value)

lines = [
    "# Minimum-spec frame probe",
    "",
    f"Generated: `{report['generated_at']}`",
    "",
    "| Field | Value |",
    "|---|---|",
    f"| Route | `{route_label}` ({first.get('route')}) |",
    f"| Route SHA-256 | `{route_sha}` |",
    f"| Mode | {report['mode']} |",
    f"| Representative | {fmt(report['representative'])} |",
    f"| Runs | {runs} × {seconds} s (warm-up {fmt(first.get('warmup_s'))} s) |",
    f"| Build | `{(commit or 'unknown')[:12]}`{'' if not report['build']['dirty'] else ' (dirty)'} |",
    f"| CPU | {fmt(hardware['cpu'])} |",
    f"| GPU | {fmt(hardware['gpu'])} |",
    f"| GPU driver | {fmt(hardware['gpu_driver'])} |",
    f"| Resolution | {fmt('x'.join(str(v) for v in resolution) if resolution else None)} |",
    f"| Engine | {fmt(engine.get('string') or engine.get('version'))} |",
    "",
    f"## Results (median of {runs})",
    "",
    "| Metric | Value |",
    "|---|---:|",
    f"| Average FPS | {fmt(results['fps_avg'], 1)} |",
    f"| Worst-run average FPS | {fmt(results['fps_min'], 1)} |",
    f"| 1% low FPS | {fmt(results['fps_low_1pct'], 1)} |",
    f"| Frame time p50 | {fmt(results['frametime_ms_p50'], 2, ' ms')} |",
    f"| Frame time p95 | {fmt(results['frametime_ms_p95'], 2, ' ms')} |",
    f"| Frame time p99 | {fmt(results['frametime_ms_p99'], 2, ' ms')} |",
    f"| Hitches > 16 ms | {fmt(results['hitches_16ms'], 0)} |",
    f"| Frames per run | {fmt(results['frames'], 0)} |",
    "",
    "## Per run",
    "",
    "| Run | FPS avg | p50 ms | p95 ms | p99 ms | Frames |",
    "|---:|---:|---:|---:|---:|---:|",
]
for row in per_run:
    lines.append(
        f"| {row['run']} | {fmt(row['fps_avg'], 1)} | {fmt(row['frametime_ms_p50'], 2)} | "
        f"{fmt(row['frametime_ms_p95'], 2)} | {fmt(row['frametime_ms_p99'], 2)} | {fmt(row['frames'], 0)} |"
    )

lines += [
    "",
    "## Hardware",
    "",
    "| Field | Value |",
    "|---|---|",
    f"| CPU | {fmt(hardware['cpu'])} |",
    f"| Cores / threads | {fmt(hardware['cpu_physical_cores'], 0)} / {fmt(hardware['cpu_logical_cores'], 0)} |",
    f"| RAM | {fmt(hardware['ram_gb'], 1, ' GB')} |",
    f"| GPU | {fmt(hardware['gpu'])} |",
    f"| GPU vendor | {fmt(hardware['gpu_vendor'])} |",
    f"| GPU renderer (engine) | {fmt(hardware['gpu_renderer'])} |",
    f"| GPU memory | {fmt(hardware['gpu_memory_mb'], 0, ' MB')} |",
    f"| GPU driver | {fmt(hardware['gpu_driver'])} |",
    f"| GPU API | {fmt(hardware['gpu_api'])} |",
    f"| GPU PCI | {fmt(hardware['gpu_pci'])} |",
    f"| OS | {fmt(hardware['os'])} {fmt(hardware['os_version'])} |",
    f"| Kernel | {fmt(hardware['kernel'])} |",
    f"| Display server | {fmt(hardware['display_server'])} |",
    f"| Resolution | {fmt('x'.join(str(v) for v in resolution) if resolution else None)} |",
    f"| Refresh rate | {fmt(hardware['refresh_rate_hz'], 0, ' Hz')} |",
    "",
    "## Notes",
    "",
]
lines.extend(f"- {note}" for note in report["notes"])
lines += [
    "- A real minimum-spec result still requires the actual minimum-spec hardware, a display, and a clean run.",
    "- `null` means the field could not be detected; it is never guessed.",
    "",
]

out_path.parent.mkdir(parents=True, exist_ok=True)
tmp_json = out_path.with_suffix(out_path.suffix + ".tmp")
tmp_json.write_text(json.dumps(report, indent=2) + "\n")
tmp_json.replace(out_path)
out_md.write_text("\n".join(lines))

print(
    f"FRAME_PROBE status=ok fps={results['fps_avg']:.1f} p95_ms={results['frametime_ms_p95']:.2f} "
    f"mode={report['mode']} runs={runs} report={out_path}"
)
PY

if [[ "$SMOKE" == "1" ]]; then
	# The Python block already asserted the parsed fields; re-open the file to
	# prove the on-disk report is valid JSON with the expected shape.
	python3 - "$OUT" <<'PY'
import json
import pathlib
import sys

path = pathlib.Path(sys.argv[1])
data = json.loads(path.read_text())
if data.get("suite") != "frame_probe" or not data.get("smoke"):
    raise SystemExit("frame_probe smoke failed: unexpected report identity")
results = data.get("results") or {}
for key in ("fps_avg", "frametime_ms_p50", "frametime_ms_p95", "frametime_ms_p99"):
    if not isinstance(results.get(key), (int, float)) or results[key] <= 0:
        raise SystemExit(f"frame_probe smoke failed: results.{key} is empty")
if not data.get("runs"):
    raise SystemExit("frame_probe smoke failed: no per-run records")
PY
fi
