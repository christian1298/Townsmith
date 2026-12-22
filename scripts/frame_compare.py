#!/usr/bin/env python3
"""Compare two frame-probe reports with a tolerance.

`scripts/frame_probe.sh` captures hardware frame times. This script is the
gate half: it answers "is this run acceptable against the recorded baseline?"
without pretending a headless run is evidence.

The comparison is deliberately narrow:

- average FPS must not drop more than `--tolerance` percent;
- p95 frame time must not rise more than `--tolerance` percent;
- route id and display mode must match, because comparing a windowed run to a
  headless one is meaningless;
- a headless report is rejected unless `--allow-headless` is passed.

Exit codes: 0 pass, 1 regression or incomparable, 2 usage/parse error.

`--json` prints one compact, key-sorted object instead of the text marker:

    {"checks":[{"id":"route","status":"pass","threshold":"phase0_city_late",
     "value":"phase0_city_late"}, ...],
     "metrics":{"baseline_fps":60.0,"candidate_fps":60.4,...},
     "reason":"ok","status":"ok"}

`checks` lists the gate checks in evaluation order (``headless`` unless
``--allow-headless``, then ``route``, ``mode``, ``fps``, ``p95``) with
pass/fail. The gate stops at the first incomparable check, but evaluates both
metric checks whenever the reports are comparable. `metrics` holds the
measured FPS and p95 frame times, the percent deltas, and the tolerance; it is
empty when nothing was compared. No paths or timestamps are included.
"""

from __future__ import annotations

import argparse
import json
import statistics
import sys
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

DEFAULT_TOLERANCE = 5.0
MARKER = "FRAME_COMPARE"


def load_report(path: Path) -> dict[str, Any]:
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except OSError as error:
        raise SystemExit(error_exit(f"unreadable path={path} reason={error.strerror}"))
    except json.JSONDecodeError as error:
        raise SystemExit(error_exit(f"invalid_json path={path} reason={error.msg}"))
    if not isinstance(data, dict) or data.get("suite") != "frame_probe":
        raise SystemExit(error_exit(f"not_a_frame_probe path={path}"))
    return data


def error_exit(detail: str) -> int:
    print(f"{MARKER} status=error {detail}", file=sys.stderr)
    return 2


def metric(report: dict[str, Any], name: str) -> float:
    results = report.get("results")
    if not isinstance(results, dict):
        raise SystemExit(error_exit("missing_results"))
    value = results.get(name)
    if not isinstance(value, (int, float)) or value != value or value <= 0:
        raise SystemExit(error_exit(f"invalid_metric name={name}"))
    return float(value)


def route_id(report: dict[str, Any]) -> str:
    route = report.get("route")
    if not isinstance(route, dict):
        return ""
    return str(route.get("id") or route.get("path") or "")


def is_headless(report: dict[str, Any]) -> bool:
    return bool(report.get("headless", report.get("mode") == "headless"))


def pct_change(baseline: float, candidate: float) -> float:
    return (candidate - baseline) / baseline * 100.0


@dataclass
class Evaluation:
    """One gate verdict plus the checks and metrics it evaluated."""

    passed: bool
    reason: str
    fields: dict[str, float | str] = field(default_factory=dict)
    checks: list[dict[str, Any]] = field(default_factory=list)


def check_row(check_id: str, status: str, value: Any, threshold: Any) -> dict[str, Any]:
    return {"id": check_id, "status": status, "value": value, "threshold": threshold}


def compare(
    baseline: dict[str, Any],
    candidate: dict[str, Any],
    tolerance: float,
    allow_headless: bool,
) -> Evaluation:
    checks: list[dict[str, Any]] = []
    if not allow_headless:
        headless = [
            label
            for label, report in (("baseline", baseline), ("candidate", candidate))
            if is_headless(report)
        ]
        checks.append(
            check_row(
                "headless",
                "fail" if headless else "pass",
                ",".join(headless) if headless else False,
                "false",
            )
        )
        if headless:
            return Evaluation(False, f"headless_{headless[0]}", {}, checks)
    base_route = route_id(baseline)
    cand_route = route_id(candidate)
    checks.append(
        check_row(
            "route",
            "pass" if base_route == cand_route else "fail",
            cand_route,
            base_route,
        )
    )
    if base_route != cand_route:
        return Evaluation(False, "route_mismatch", {}, checks)
    base_mode = str(baseline.get("mode"))
    cand_mode = str(candidate.get("mode"))
    checks.append(
        check_row(
            "mode",
            "pass" if base_mode == cand_mode else "fail",
            cand_mode,
            base_mode,
        )
    )
    if base_mode != cand_mode:
        return Evaluation(False, "mode_mismatch", {}, checks)

    base_fps = metric(baseline, "fps_avg")
    cand_fps = metric(candidate, "fps_avg")
    base_p95 = metric(baseline, "frametime_ms_p95")
    cand_p95 = metric(candidate, "frametime_ms_p95")

    fps_delta = pct_change(base_fps, cand_fps)
    p95_delta = pct_change(base_p95, cand_p95)
    fields: dict[str, float | str] = {
        "baseline_fps": round(base_fps, 1),
        "candidate_fps": round(cand_fps, 1),
        "baseline_p95_ms": round(base_p95, 2),
        "candidate_p95_ms": round(cand_p95, 2),
        "fps_delta_pct": round(fps_delta, 1),
        "p95_delta_pct": round(p95_delta, 1),
        "tolerance_pct": round(tolerance, 1),
    }
    # A lower FPS is the regression; a higher p95 is the regression. Both are
    # evaluated so a failing run reports the whole picture.
    fps_failed = fps_delta < -tolerance
    p95_failed = p95_delta > tolerance
    checks.append(
        check_row(
            "fps",
            "fail" if fps_failed else "pass",
            fields["fps_delta_pct"],
            f">={-tolerance:g}",
        )
    )
    checks.append(
        check_row(
            "p95",
            "fail" if p95_failed else "pass",
            fields["p95_delta_pct"],
            f"<={tolerance:g}",
        )
    )
    if fps_failed:
        return Evaluation(False, "fps_regression", fields, checks)
    if p95_failed:
        return Evaluation(False, "p95_regression", fields, checks)
    return Evaluation(True, "ok", fields, checks)


def emit(evaluation: Evaluation, as_json: bool) -> int:
    if as_json:
        print(
            json.dumps(
                {
                    "checks": evaluation.checks,
                    "metrics": evaluation.fields,
                    "reason": evaluation.reason,
                    "status": "ok" if evaluation.passed else "error",
                },
                sort_keys=True,
                separators=(",", ":"),
                ensure_ascii=True,
            )
        )
    elif evaluation.passed:
        fields = evaluation.fields
        print(
            f"{MARKER} status=ok baseline={fields['baseline_fps']} "
            f"candidate={fields['candidate_fps']} "
            f"fps_delta_pct={fields['fps_delta_pct']} "
            f"p95_delta_pct={fields['p95_delta_pct']} "
            f"tolerance={fields['tolerance_pct']}"
        )
    else:
        print(f"{MARKER} status=error reason={evaluation.reason}")
    return 0 if evaluation.passed else 1


def synthetic(fps: float, p95: float, route: str = "phase0_city_late", mode: str = "windowed") -> dict[str, Any]:
    return {
        "suite": "frame_probe",
        "mode": mode,
        "headless": mode == "headless",
        "route": {"id": route},
        "results": {"fps_avg": fps, "frametime_ms_p95": p95},
    }


def self_test() -> int:
    cases = 0
    tolerance = DEFAULT_TOLERANCE

    def check(condition: bool, label: str) -> None:
        nonlocal cases
        cases += 1
        if not condition:
            raise SystemExit(f"FRAME_COMPARE_SELFTEST status=error case={label}")

    base = synthetic(60.0, 16.0)
    check(compare(base, synthetic(60.5, 15.8), tolerance, False).passed, "faster_passes")
    check(compare(base, synthetic(57.1, 16.0), tolerance, False).passed, "inside_tolerance")
    check(not compare(base, synthetic(56.9, 16.0), tolerance, False).passed, "fps_drops")
    check(not compare(base, synthetic(60.0, 17.0), tolerance, False).passed, "p95_rises")
    check(not compare(base, synthetic(60.0, 16.0, route="other"), tolerance, False).passed, "route_mismatch")
    headless = synthetic(60.0, 16.0, mode="headless")
    check(not compare(headless, headless, tolerance, False).passed, "headless_rejected")
    check(compare(headless, headless, tolerance, True).passed, "headless_allowed")

    # Median of an odd sample is what a 3-run summary already reports; assert
    # the helper keeps the arithmetic stable for the smoke fixture.
    check(statistics.median([59.0, 60.0, 61.0]) == 60.0, "median")
    print(f"FRAME_COMPARE_SELFTEST status=ok cases={cases}")
    return 0


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--baseline", type=Path)
    parser.add_argument("--candidate", type=Path)
    parser.add_argument("--tolerance", type=float, default=DEFAULT_TOLERANCE)
    parser.add_argument("--allow-headless", action="store_true")
    parser.add_argument("--json", action="store_true")
    parser.add_argument("--self-test", action="store_true")
    args = parser.parse_args(argv)

    if args.self_test:
        return self_test()
    if args.baseline is None or args.candidate is None:
        parser.print_usage(sys.stderr)
        print(f"{MARKER} status=error reason=missing_paths", file=sys.stderr)
        return 2
    if not 0.0 <= args.tolerance <= 100.0:
        print(f"{MARKER} status=error reason=tolerance_range", file=sys.stderr)
        return 2

    baseline = load_report(args.baseline)
    candidate = load_report(args.candidate)
    evaluation = compare(baseline, candidate, args.tolerance, args.allow_headless)
    return emit(evaluation, args.json)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
