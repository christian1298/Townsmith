#!/usr/bin/env python3
"""Summarize a measured Metropolis-gate (G5) run and return its exit code.

``scripts/bench_metropolis_gate.sh`` runs the display-backed route, then calls
this tool with the temporary per-run JSON. The tool computes the three-run
medians, evaluates the docs/68 §5 late frame budgets, writes the aggregate
``benchmarks/results/metropolis_gate.json`` document, and prints the existing
``METROPOLIS_GATE`` / ``METROPOLIS_GATE_RESULT_FILE`` markers.

Exit status is the gate result:

* 0 -- every docs/68 frame-budget check passed (``gate=fps_targets_met``)
* 1 -- at least one threshold was missed (``gate=not_met``)
* 2 -- bad input: unreadable run/setup JSON, missing fields, or unwritable out

The summary is still frame-budget evidence only (synthetic boxes, one route).
It is not the full gate; see docs/68 §6 and §8.

Usage:
    ./scripts/metropolis_gate_summary.py --tmp /tmp/run --output out.json \
        --runs 3 --setup /tmp/setup.json --git-commit SHA --git-dirty false \
        --duration 120 --warmup 15 --buildings 250000

    ./scripts/metropolis_gate_summary.py --self-test
"""

from __future__ import annotations

import argparse
import json
import statistics
import subprocess
import sys
import tempfile
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Sequence

SCRIPT_DIR = Path(__file__).resolve().parent
if str(SCRIPT_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPT_DIR))

from check_metropolis_gate import gpu_adapter_is_reference

MARKER = "METROPOLIS_GATE_RESULT_FILE"
SELFTEST_MARKER = "METROPOLIS_GATE_SUMMARY_SELFTEST"


def _median(records: Sequence[dict[str, Any]], key: str) -> float:
    return statistics.median(
        float(record["results"][key]) for record in records
    )


def summarize(
    tmp: Path,
    runs: int,
    setup: dict[str, Any],
    git_commit: str,
    git_dirty: bool,
    duration: float,
    warmup: float,
    buildings: int,
) -> tuple[dict[str, Any], bool, str, bool, dict[str, float]]:
    """Build the aggregate document and return it with the pass decision."""

    records = [
        json.loads((tmp / f"run_{run}.json").read_text(encoding="utf-8"))
        for run in range(1, runs + 1)
    ]

    avg = _median(records, "fps_avg")
    low1 = _median(records, "fps_low_1pct")
    low01 = _median(records, "fps_low_0_1pct")
    p99 = _median(records, "frametime_ms_p99")
    p999 = _median(records, "frametime_ms_p99_9")
    hitches = int(_median(records, "hitches_50ms"))
    stalls = int(_median(records, "stalls_250ms"))
    frames = int(
        statistics.median(int(record.get("frames", 0)) for record in records)
    )

    checks = {
        "fps_avg": avg >= 30.0,
        "fps_low_1pct": low1 >= 22.0,
        "fps_low_0_1pct": low01 >= 15.0,
        "frametime_ms_p99": p99 <= 45.0,
        "frametime_ms_p99_9": p999 <= 67.0,
        "hitches_50ms": hitches <= 3,
        "stalls_250ms": stalls == 0,
    }
    all_checks = all(checks.values())

    hardware = records[0].get("hardware") or {}
    adapter = str(hardware.get("video_adapter", ""))
    reference_rig = gpu_adapter_is_reference(adapter)
    spread = 0.0
    if runs > 1:
        values = [float(record["results"]["fps_avg"]) for record in records]
        spread = (max(values) - min(values)) / statistics.mean(values) * 100.0

    result = {
        "format_version": 1,
        "suite": "metropolis_gate",
        "gate": "G5",
        "generated_at": datetime.now(timezone.utc).isoformat(),
        "scene": records[0]["scene"],
        "scene_kind": records[0]["scene_kind"],
        "run_kind": "fps",
        "runs": runs,
        "duration_s": duration,
        "warmup_s": warmup,
        "buildings": buildings,
        "route": records[0]["route"],
        "route_hash": records[0]["route_hash"],
        "settings_hash": records[0]["settings_hash"],
        "git_commit": git_commit,
        "git_dirty": git_dirty,
        "headless": records[0].get("headless", False),
        "engine": records[0].get("engine"),
        "hardware": hardware,
        "settings": records[0].get("settings"),
        "city": records[0].get("city"),
        "setup": setup,
        "results": {
            "fps_avg": round(avg, 2),
            "fps_low_1pct": round(low1, 2),
            "fps_low_0_1pct": round(low01, 2),
            "frametime_ms_p99": round(p99, 2),
            "frametime_ms_p99_9": round(p999, 2),
            "hitches_50ms": hitches,
            "stalls_250ms": stalls,
            "frames": frames,
            "fps_avg_spread_pct": round(spread, 2),
            "worst_run_fps_avg": round(
                min(float(r["results"]["fps_avg"]) for r in records), 2
            ),
            "worst_run_fps_low_1pct": round(
                min(float(r["results"]["fps_low_1pct"]) for r in records), 2
            ),
        },
        "per_run": records,
        "thresholds": records[0].get("thresholds"),
        "checks": checks,
        "reference_rig": reference_rig,
        "gate_result": "fps_targets_met" if all_checks else "not_met",
        "gate_scope": "frame_budget_only",
        "gate_reason": (
            "all docs/68 late frame thresholds met: frame budget only, "
            "not the full gate (synthetic boxes, reference rig, C1/C2, "
            "simulation, streaming, memory, save/load are not measured)"
            if all_checks
            else "one or more docs/68 late frame thresholds missed"
        ),
    }
    if not reference_rig:
        result["gate_note"] = (
            "non-reference GPU: this result is development evidence, "
            "not a gate pass"
        )

    metrics = {
        "fps_avg": avg,
        "fps_low_1pct": low1,
        "fps_low_0_1pct": low01,
        "frametime_ms_p99": p99,
        "hitches_50ms": hitches,
        "stalls_250ms": stalls,
        "frames": frames,
    }
    return result, all_checks, adapter, reference_rig, metrics


def _write_marker(
    result: dict[str, Any],
    setup: dict[str, Any],
    runs: int,
    adapter: str,
    reference_rig: bool,
    metrics: dict[str, float],
    out: Path,
) -> None:
    print(
        "METROPOLIS_GATE gate={gate} scope=frame_budget_only "
        "avg_fps={avg:.2f} low_1pct={low1:.2f} low_0_1pct={low01:.2f} "
        "p99_ms={p99:.2f} hitches_50ms={hitches} stalls_250ms={stalls} "
        "frames={frames} runs={runs} adapter={adapter} checksum={checksum} "
        "reference_rig={rig} out={out}".format(
            gate=result["gate_result"],
            avg=metrics["fps_avg"],
            low1=metrics["fps_low_1pct"],
            low01=metrics["fps_low_0_1pct"],
            p99=metrics["frametime_ms_p99"],
            hitches=int(metrics["hitches_50ms"]),
            stalls=int(metrics["stalls_250ms"]),
            frames=int(metrics["frames"]),
            runs=runs,
            adapter=adapter.replace(" ", "_") or "unknown",
            checksum=setup["city"]["checksum"],
            rig=str(reference_rig).lower(),
            out=out,
        )
    )
    print(f"{MARKER} {out}")


def _build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description=(
            "Summarize recorded Metropolis-gate run JSON, write the aggregate, "
            "and exit non-zero when a docs/68 frame threshold is missed."
        )
    )
    parser.add_argument("--tmp", required=True, metavar="DIR")
    parser.add_argument("--output", required=True, metavar="PATH")
    parser.add_argument("--runs", required=True, type=int)
    parser.add_argument("--setup", required=True, metavar="PATH")
    parser.add_argument("--git-commit", default="", metavar="SHA")
    parser.add_argument("--git-dirty", choices=("true", "false"), default="false")
    parser.add_argument("--duration", required=True, type=float)
    parser.add_argument("--warmup", required=True, type=float)
    parser.add_argument("--buildings", required=True, type=int)
    parser.add_argument(
        "--self-test",
        action="store_true",
        help="run passing/below-threshold fixtures and check both exit codes",
    )
    return parser


def main(argv: Sequence[str] | None = None) -> int:
    raw_args = list(sys.argv[1:] if argv is None else argv)
    if "--self-test" in raw_args:
        return run_self_test()

    parser = _build_parser()
    args = parser.parse_args(raw_args)
    if args.runs < 1:
        parser.error("--runs must be a positive integer")

    try:
        setup = json.loads(Path(args.setup).read_text(encoding="utf-8"))
        # Validate the marker input before writing any result artifact.
        setup["city"]["checksum"]
        result, all_checks, adapter, reference_rig, metrics = summarize(
            Path(args.tmp),
            args.runs,
            setup,
            args.git_commit,
            args.git_dirty == "true",
            args.duration,
            args.warmup,
            args.buildings,
        )
    except (OSError, ValueError, KeyError, TypeError, AttributeError) as error:
        print(f"metropolis_gate_summary: {error}", file=sys.stderr)
        return 2

    out = Path(args.output)
    try:
        out.write_text(json.dumps(result, indent=2) + "\n", encoding="utf-8")
    except OSError as error:
        print(f"metropolis_gate_summary: cannot write {out}: {error}", file=sys.stderr)
        return 2

    _write_marker(result, setup, args.runs, adapter, reference_rig, metrics, out)
    return 0 if all_checks else 1


# --- self-test -------------------------------------------------------------


def _run_record(
    fps_avg: float = 31.4,
    fps_low_1pct: float = 24.8,
    fps_low_0_1pct: float = 18.2,
    frametime_ms_p99: float = 44.0,
    frametime_ms_p99_9: float = 55.0,
    hitches_50ms: int = 1,
    stalls_250ms: int = 0,
) -> dict[str, Any]:
    return {
        "scene": "late_metropolis_v1",
        "scene_kind": "render",
        "route": "late_flyover_v1",
        "route_hash": "blake3:" + "a" * 64,
        "settings_hash": "blake3:" + "b" * 64,
        "headless": False,
        "engine": {"name": "Godot", "version": "4.7"},
        "hardware": {"video_adapter": "NVIDIA GeForce RTX 3060 12 GB"},
        "settings": {"preset": "standard_1080p_high_v1"},
        "city": {"checksum": "blake3:" + "c" * 64},
        "thresholds": {"fps_avg": 30.0},
        "frames": 3600,
        "results": {
            "fps_avg": fps_avg,
            "fps_low_1pct": fps_low_1pct,
            "fps_low_0_1pct": fps_low_0_1pct,
            "frametime_ms_p99": frametime_ms_p99,
            "frametime_ms_p99_9": frametime_ms_p99_9,
            "hitches_50ms": hitches_50ms,
            "stalls_250ms": stalls_250ms,
        },
    }


def _invoke_case(
    directory: Path, records: Sequence[dict[str, Any]]
) -> tuple[int, str, dict[str, Any]]:
    tmp = directory / "run"
    tmp.mkdir(parents=True)
    setup = {"city": {"checksum": "blake3:" + "c" * 64}}
    (tmp.parent / "setup.json").write_text(json.dumps(setup), encoding="utf-8")
    for index, record in enumerate(records, start=1):
        (tmp / f"run_{index}.json").write_text(
            json.dumps(record), encoding="utf-8"
        )
    out = directory / "metropolis_gate.json"
    completed = subprocess.run(
        [
            sys.executable,
            str(Path(__file__).resolve()),
            "--tmp",
            str(tmp),
            "--output",
            str(out),
            "--runs",
            str(len(records)),
            "--setup",
            str(tmp.parent / "setup.json"),
            "--git-commit",
            "0" * 40,
            "--git-dirty",
            "false",
            "--duration",
            "120",
            "--warmup",
            "15",
            "--buildings",
            "250000",
        ],
        capture_output=True,
        text=True,
        check=False,
    )
    return (
        completed.returncode,
        completed.stdout,
        json.loads(out.read_text(encoding="utf-8")),
    )


def _invoke_bad_setup(
    directory: Path, setup: dict[str, Any], records: Sequence[dict[str, Any]]
) -> tuple[int, bool]:
    tmp = directory / "run"
    tmp.mkdir(parents=True)
    setup_path = tmp.parent / "setup.json"
    setup_path.write_text(json.dumps(setup), encoding="utf-8")
    for index, record in enumerate(records, start=1):
        (tmp / f"run_{index}.json").write_text(
            json.dumps(record), encoding="utf-8"
        )
    out = directory / "metropolis_gate.json"
    completed = subprocess.run(
        [
            sys.executable,
            str(Path(__file__).resolve()),
            "--tmp",
            str(tmp),
            "--output",
            str(out),
            "--runs",
            str(len(records)),
            "--setup",
            str(setup_path),
            "--git-commit",
            "0" * 40,
            "--git-dirty",
            "false",
            "--duration",
            "120",
            "--warmup",
            "15",
            "--buildings",
            "250000",
        ],
        capture_output=True,
        text=True,
        check=False,
    )
    return completed.returncode, out.exists()


def run_self_test() -> int:
    failures: list[str] = []
    cases = 0

    with tempfile.TemporaryDirectory(prefix="townsmith-gate-summary-") as raw:
        directory = Path(raw)

        def case(
            name: str,
            records: Sequence[dict[str, Any]],
            expected_code: int,
            expected_gate: str,
        ) -> None:
            nonlocal cases
            cases += 1
            try:
                code, output, document = _invoke_case(
                    directory / name, records
                )
            except Exception as error:  # noqa: BLE001 - report fixture failures
                failures.append(f"{name}: {type(error).__name__}: {error}")
                return
            if code != expected_code:
                failures.append(
                    f"{name}: expected exit {expected_code}, got {code}"
                )
            if document.get("gate_result") != expected_gate:
                failures.append(
                    f"{name}: expected gate_result={expected_gate}, "
                    f"got {document.get('gate_result')}"
                )
            if f"gate={expected_gate}" not in output:
                failures.append(f"{name}: marker missing gate={expected_gate}")
            if f"{MARKER} " not in output:
                failures.append(f"{name}: missing {MARKER} marker")
            if document.get("checks", {}).get("fps_avg") is not (
                expected_gate == "fps_targets_met"
            ):
                failures.append(f"{name}: unexpected checks.fps_avg")

        case("passing", [_run_record()], 0, "fps_targets_met")

        below = _run_record(fps_avg=28.0)
        case("below_threshold", [below], 1, "not_met")

        # Medians are the documented decision input: two slow runs and one
        # fast run still fail because the median stays below 30 FPS.
        slow = [
            _run_record(fps_avg=28.0),
            _run_record(fps_avg=29.0),
            _run_record(fps_avg=40.0),
        ]
        case("median_below_threshold", slow, 1, "not_met")

        def error_case(
            name: str, setup: dict[str, Any], records: Sequence[dict[str, Any]]
        ) -> None:
            nonlocal cases
            cases += 1
            try:
                code, out_exists = _invoke_bad_setup(
                    directory / name, setup, records
                )
            except Exception as error:  # noqa: BLE001 - report fixture failures
                failures.append(f"{name}: {type(error).__name__}: {error}")
                return
            if code != 2:
                failures.append(f"{name}: expected exit 2, got {code}")
            if out_exists:
                failures.append(f"{name}: wrote a result artifact on bad input")

        error_case("missing_city_checksum", {}, [_run_record()])

    if failures:
        for failure in failures:
            print(f"{SELFTEST_MARKER}_FAIL {failure}")
        print(
            f"{SELFTEST_MARKER} cases={cases} failures={len(failures)} "
            "status=failed"
        )
        return 1

    print(f"{SELFTEST_MARKER} cases={cases} status=ok")
    return 0


if __name__ == "__main__":
    sys.exit(main())
