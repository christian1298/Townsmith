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
import contextlib
import io
import json
import math
import statistics
import sys
import tempfile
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
    # bool is a subclass of int in Python; a JSON true/false is not a metric.
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        raise SystemExit(error_exit(f"invalid_metric name={name}"))
    try:
        number = float(value)
    except (OverflowError, ValueError):
        raise SystemExit(error_exit(f"invalid_metric name={name}"))
    if not math.isfinite(number) or number <= 0:
        raise SystemExit(error_exit(f"invalid_metric name={name}"))
    return number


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
    # Finite positive inputs can still overflow a ratio (for example a tiny
    # baseline and a huge candidate); never let an infinite delta reach a
    # comparison or JSON output.
    if not math.isfinite(fps_delta) or not math.isfinite(p95_delta):
        raise SystemExit(error_exit("non_finite_delta"))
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
                allow_nan=False,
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

    def run_cli(argv: list[str]) -> tuple[int, str, str]:
        out = io.StringIO()
        err = io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            try:
                code = main(argv)
            except SystemExit as error:
                code = error.code if isinstance(error.code, int) else 2
        return code, out.getvalue(), err.getvalue()

    def strict_loads(text: str) -> Any:
        def reject(token: str) -> Any:
            raise ValueError(f"non_finite_json token={token}")

        return json.loads(text, parse_constant=reject)

    def report_text(
        fps: str | None = "60.0",
        p95: str | None = "16.0",
        mode: str = "windowed",
    ) -> str:
        results = []
        if fps is not None:
            results.append(f'"fps_avg":{fps}')
        if p95 is not None:
            results.append(f'"frametime_ms_p95":{p95}')
        headless = "true" if mode == "headless" else "false"
        return (
            '{"headless":' + headless + ',"mode":"' + mode + '",'
            '"results":{' + ",".join(results) + '},'
            '"route":{"id":"phase0_city_late"},"suite":"frame_probe"}'
        )

    with tempfile.TemporaryDirectory(prefix="townsmith-frame-compare-") as raw:
        tmpdir = Path(raw)
        baseline_path = tmpdir / "baseline.json"
        candidate_path = tmpdir / "candidate.json"

        # --json pass and regression reports are strict JSON with finite metrics.
        baseline_path.write_text(report_text(), encoding="utf-8")
        candidate_path.write_text(report_text("60.4", "15.9"), encoding="utf-8")
        code, out, err = run_cli(
            [
                "--baseline",
                str(baseline_path),
                "--candidate",
                str(candidate_path),
                "--json",
            ]
        )
        try:
            payload = strict_loads(out)
        except (ValueError, json.JSONDecodeError):
            payload = None
        check(
            code == 0
            and not err
            and isinstance(payload, dict)
            and payload.get("status") == "ok"
            and payload.get("reason") == "ok"
            and out.count("\n") == 1
            and isinstance(payload.get("metrics"), dict)
            and all(
                isinstance(value, (int, float))
                and not isinstance(value, bool)
                and math.isfinite(value)
                for value in payload["metrics"].values()
            ),
            "json_pass_strict",
        )

        candidate_path.write_text(report_text("54.0", "16.0"), encoding="utf-8")
        code, out, err = run_cli(
            [
                "--baseline",
                str(baseline_path),
                "--candidate",
                str(candidate_path),
                "--json",
            ]
        )
        try:
            payload = strict_loads(out)
        except (ValueError, json.JSONDecodeError):
            payload = None
        check(
            code == 1
            and not err
            and isinstance(payload, dict)
            and payload.get("status") == "error"
            and payload.get("reason") == "fps_regression"
            and out.count("\n") == 1,
            "json_fail_strict",
        )

        # Every invalid metric shape is rejected with exit 2 and the stable
        # error marker, for both metrics and both reports.
        invalid_values: list[tuple[str, str | None, bool]] = [
            ("1e309", "1e309", True),
            ("Infinity", "Infinity", True),
            ("-Infinity", "-Infinity", True),
            ("inf", "inf", False),
            ("-inf", "-inf", False),
            ("NaN", "NaN", True),
            ("true", "true", True),
            ("false", "false", True),
            ("string", '"60.0"', True),
            ("array", "[60.0]", True),
            ("object", '{"value":60.0}', True),
            ("null", "null", True),
            ("zero", "0", True),
            ("negative", "-1.0", True),
            ("missing", None, True),
        ]
        original = report_text()
        for token_label, token, expects_invalid_metric in invalid_values:
            for metric_name in ("fps_avg", "frametime_ms_p95"):
                for side in ("baseline", "candidate"):
                    if metric_name == "fps_avg":
                        text = report_text(fps=token)
                    else:
                        text = report_text(p95=token)
                    if side == "baseline":
                        baseline_path.write_text(text, encoding="utf-8")
                        candidate_path.write_text(original, encoding="utf-8")
                    else:
                        baseline_path.write_text(original, encoding="utf-8")
                        candidate_path.write_text(text, encoding="utf-8")
                    code, out, err = run_cli(
                        [
                            "--baseline",
                            str(baseline_path),
                            "--candidate",
                            str(candidate_path),
                            "--json",
                        ]
                    )
                    expected_detail = (
                        f"invalid_metric name={metric_name}"
                        if expects_invalid_metric
                        else "invalid_json"
                    )
                    check(
                        code == 2
                        and out == ""
                        and err.startswith(f"{MARKER} status=error ")
                        and expected_detail in err,
                        f"invalid_{token_label}_{metric_name}_{side}",
                    )

        # Finite positive inputs can still produce an infinite percent delta;
        # it must be rejected rather than compared or serialized.
        baseline_path.write_text(report_text("5e-324", "16.0"), encoding="utf-8")
        candidate_path.write_text(report_text("1e308", "16.0"), encoding="utf-8")
        code, out, err = run_cli(
            [
                "--baseline",
                str(baseline_path),
                "--candidate",
                str(candidate_path),
                "--json",
            ]
        )
        check(
            code == 2
            and out == ""
            and err.startswith(f"{MARKER} status=error ")
            and "non_finite_delta" in err,
            "non_finite_delta",
        )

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
