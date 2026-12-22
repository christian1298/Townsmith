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

``--json`` prints one compact deterministic JSON summary on stdout instead of
the ``METROPOLIS_GATE`` marker lines: gate/status, check counts, medians, and
the output file's base name (no timestamps or absolute paths). The exit code is
unchanged. Malformed arguments (unknown flags, duplicates, ``--json=VALUE``,
stray positionals) exit 2; when ``--json`` was requested, a usage or input
error prints one bounded error object on stdout.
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

from check_metropolis_gate import (
    StrictArgumentParser,
    UniqueFlagAction,
    UniqueStoreAction,
    UsageError,
    gpu_adapter_is_reference,
)

MARKER = "METROPOLIS_GATE_RESULT_FILE"
SELFTEST_MARKER = "METROPOLIS_GATE_SUMMARY_SELFTEST"

# Bounded JSON output: one compact object, no paths, no timestamps.
ERROR_CHARS = 512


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


def _truncate(text: str, limit: int) -> str:
    if len(text) <= limit:
        return text
    if limit <= 3:
        return text[:limit]
    return text[: limit - 3] + "..."


def _compact_json(payload: dict[str, Any]) -> str:
    """Canonical one-line JSON: sorted keys, ASCII, no optional spaces."""

    return json.dumps(
        payload, ensure_ascii=True, sort_keys=True, separators=(",", ":")
    )


def _emit_json(payload: dict[str, Any]) -> None:
    print(_compact_json(payload))


def _display_name(path: Path) -> str:
    """Base name only: JSON output never carries an absolute path."""

    return path.name or "output"


def _json_error_text(error: object, paths: Sequence[Path] = ()) -> str:
    text = str(error)
    for path in paths:
        text = text.replace(str(path), _display_name(path))
    return _truncate(" ".join(text.split()), ERROR_CHARS)


def _wants_json(argv: Sequence[str]) -> bool:
    return any(
        argument == "--json" or argument.startswith("--json=")
        for argument in argv
    )


def _usage_failure(
    parser: argparse.ArgumentParser, message: str, json_mode: bool
) -> int:
    message = _truncate(" ".join(str(message).split()), ERROR_CHARS)
    if json_mode:
        _emit_json(
            {
                "status": "error",
                "code": "metropolis_gate_summary.usage",
                "error": message,
            }
        )
        print(
            "metropolis_gate_summary status=error "
            "code=metropolis_gate_summary.usage",
            file=sys.stderr,
        )
        return 2
    parser.print_usage(sys.stderr)
    sys.stderr.write(f"{parser.prog}: error: {message}\n")
    return 2


def _json_summary(
    result: dict[str, Any],
    all_checks: bool,
    reference_rig: bool,
    out: Path,
) -> dict[str, Any]:
    """The --json stdout contract: verdict, counts, medians, no timestamps."""

    checks = result["checks"]
    failed = sorted(name for name, ok in checks.items() if not ok)
    return {
        "status": "pass" if all_checks else "fail",
        "gate": result["gate"],
        "gate_result": result["gate_result"],
        "gate_scope": result["gate_scope"],
        "scene": result["scene"],
        "runs": result["runs"],
        "reference_rig": reference_rig,
        "checks_total": len(checks),
        "checks_failed": len(failed),
        "checks": checks,
        "failed_checks": failed,
        "results": result["results"],
        "output": _display_name(out),
    }


def _build_parser() -> StrictArgumentParser:
    parser = StrictArgumentParser(
        description=(
            "Summarize recorded Metropolis-gate run JSON, write the aggregate, "
            "and exit non-zero when a docs/68 frame threshold is missed."
        ),
        allow_abbrev=False,
    )
    parser.add_argument("--tmp", required=True, metavar="DIR", action=UniqueStoreAction)
    parser.add_argument(
        "--output", required=True, metavar="PATH", action=UniqueStoreAction
    )
    parser.add_argument("--runs", required=True, type=int, action=UniqueStoreAction)
    parser.add_argument(
        "--setup", required=True, metavar="PATH", action=UniqueStoreAction
    )
    parser.add_argument(
        "--git-commit", default="", metavar="SHA", action=UniqueStoreAction
    )
    parser.add_argument(
        "--git-dirty",
        choices=("true", "false"),
        default="false",
        action=UniqueStoreAction,
    )
    parser.add_argument(
        "--duration", required=True, type=float, action=UniqueStoreAction
    )
    parser.add_argument(
        "--warmup", required=True, type=float, action=UniqueStoreAction
    )
    parser.add_argument(
        "--buildings", required=True, type=int, action=UniqueStoreAction
    )
    parser.add_argument(
        "--json",
        action=UniqueFlagAction,
        default=False,
        help=(
            "print one deterministic compact JSON summary on stdout instead of "
            "the marker lines (not with --self-test)"
        ),
    )
    parser.add_argument(
        "--self-test",
        action=UniqueFlagAction,
        default=False,
        help="run passing/below-threshold fixtures and check both exit codes",
    )
    return parser


def main(argv: Sequence[str] | None = None) -> int:
    raw_args = list(sys.argv[1:] if argv is None else argv)
    json_wanted = _wants_json(raw_args)
    if "--self-test" in raw_args:
        parser = _build_parser()
        if raw_args.count("--self-test") > 1:
            return _usage_failure(
                parser, "--self-test may be given only once", json_wanted
            )
        if json_wanted:
            return _usage_failure(
                parser, "--json cannot be combined with --self-test", True
            )
        return run_self_test()

    parser = _build_parser()
    try:
        args = parser.parse_args(raw_args)
    except UsageError as error:
        return _usage_failure(parser, error.message, json_wanted)

    if args.runs < 1:
        return _usage_failure(
            parser, "--runs must be a positive integer", bool(args.json)
        )

    json_mode = bool(args.json)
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
        if json_mode:
            error_text = _json_error_text(
                error, (Path(args.setup), Path(args.tmp))
            )
            _emit_json(
                {
                    "status": "error",
                    "code": "metropolis_gate_summary.input",
                    "error": error_text,
                }
            )
            print(
                "metropolis_gate_summary status=error "
                f"code=metropolis_gate_summary.input error={error_text}",
                file=sys.stderr,
            )
        else:
            print(f"metropolis_gate_summary: {error}", file=sys.stderr)
        return 2

    out = Path(args.output)
    try:
        out.write_text(json.dumps(result, indent=2) + "\n", encoding="utf-8")
    except OSError as error:
        if json_mode:
            error_text = _json_error_text(
                f"cannot write {_display_name(out)}: {error.strerror or error}",
                (out,),
            )
            _emit_json(
                {
                    "status": "error",
                    "code": "metropolis_gate_summary.output",
                    "error": error_text,
                }
            )
            print(
                "metropolis_gate_summary status=error "
                f"code=metropolis_gate_summary.output error={error_text}",
                file=sys.stderr,
            )
        else:
            print(
                f"metropolis_gate_summary: cannot write {out}: {error}",
                file=sys.stderr,
            )
        return 2

    if json_mode:
        _emit_json(_json_summary(result, all_checks, reference_rig, out))
    else:
        _write_marker(
            result, setup, args.runs, adapter, reference_rig, metrics, out
        )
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


def _invoke_cli(
    directory: Path,
    setup: dict[str, Any],
    records: Sequence[dict[str, Any]],
    extra_args: Sequence[str] = (),
) -> tuple[subprocess.CompletedProcess[str], Path]:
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
            *extra_args,
        ],
        capture_output=True,
        text=True,
        check=False,
    )
    return completed, out


def _invoke_case(
    directory: Path, records: Sequence[dict[str, Any]]
) -> tuple[int, str, dict[str, Any]]:
    completed, out = _invoke_cli(
        directory, {"city": {"checksum": "blake3:" + "c" * 64}}, records
    )
    return (
        completed.returncode,
        completed.stdout,
        json.loads(out.read_text(encoding="utf-8")),
    )


def _invoke_bad_setup(
    directory: Path, setup: dict[str, Any], records: Sequence[dict[str, Any]]
) -> tuple[int, bool]:
    completed, out = _invoke_cli(directory, setup, records)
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

        def json_case(
            name: str,
            records: Sequence[dict[str, Any]],
            expected_code: int,
            expected_status: str,
            *,
            expected_gate: str | None = None,
            setup: dict[str, Any] | None = None,
            extra_args: Sequence[str] = ("--json",),
            expected_error: str | None = None,
            block_output: bool = False,
        ) -> str | None:
            nonlocal cases
            cases += 1
            target = directory / name
            if block_output:
                (target / "metropolis_gate.json").mkdir(parents=True)
            try:
                completed, out = _invoke_cli(
                    target,
                    setup
                    if setup is not None
                    else {"city": {"checksum": "blake3:" + "c" * 64}},
                    records,
                    extra_args,
                )
            except Exception as error:  # noqa: BLE001 - report fixture failures
                failures.append(f"{name}: {type(error).__name__}: {error}")
                return None
            stdout = completed.stdout
            lines = stdout.splitlines()
            if len(lines) != 1:
                failures.append(
                    f"{name}: expected one JSON line, got {len(lines)}"
                )
                return None
            try:
                payload = json.loads(lines[0])
            except json.JSONDecodeError:
                failures.append(f"{name}: stdout is not JSON: {stdout!r}")
                return None
            if not isinstance(payload, dict):
                failures.append(f"{name}: JSON root is not an object")
                return None
            if stdout != _compact_json(payload) + "\n":
                failures.append(f"{name}: output is not one canonical line")
            if completed.returncode != expected_code:
                failures.append(
                    f"{name}: expected exit {expected_code}, "
                    f"got {completed.returncode}"
                )
            if payload.get("status") != expected_status:
                failures.append(
                    f"{name}: expected status={expected_status}, "
                    f"got {payload.get('status')!r}"
                )
            if str(directory) in stdout or "generated_at" in payload:
                failures.append(f"{name}: absolute path or timestamp leaked")
            if expected_error is not None:
                if payload.get("code") != expected_error:
                    failures.append(
                        f"{name}: expected code={expected_error}, "
                        f"got {payload.get('code')!r}"
                    )
                error_text = payload.get("error")
                if not isinstance(error_text, str) or not (
                    0 < len(error_text) <= ERROR_CHARS
                ):
                    failures.append(f"{name}: error text missing or unbounded")
                if not completed.stderr.strip():
                    failures.append(f"{name}: no stderr diagnostic")
                if out.is_file():
                    failures.append(f"{name}: wrote a result artifact on error")
            else:
                if expected_gate is not None and payload.get(
                    "gate_result"
                ) != expected_gate:
                    failures.append(
                        f"{name}: expected gate_result={expected_gate}, "
                        f"got {payload.get('gate_result')!r}"
                    )
                if completed.stderr:
                    failures.append(
                        f"{name}: unexpected stderr {completed.stderr!r}"
                    )
                if not out.is_file():
                    failures.append(f"{name}: no result artifact written")
                checks = payload.get("checks")
                failed = payload.get("failed_checks")
                if not isinstance(checks, dict) or not isinstance(failed, list):
                    failures.append(f"{name}: checks/failed_checks missing")
                else:
                    if payload.get("checks_total") != len(checks):
                        failures.append(f"{name}: checks_total mismatch")
                    if payload.get("checks_failed") != len(failed):
                        failures.append(f"{name}: checks_failed mismatch")
                    if sorted(
                        key for key, ok in checks.items() if not ok
                    ) != failed:
                        failures.append(f"{name}: failed_checks mismatch")
            return stdout

        first_json = json_case(
            "json_passing",
            [_run_record()],
            0,
            "pass",
            expected_gate="fps_targets_met",
        )
        second_json = json_case(
            "json_passing_repeat",
            [_run_record()],
            0,
            "pass",
            expected_gate="fps_targets_met",
        )
        if (
            first_json is not None
            and second_json is not None
            and first_json != second_json
        ):
            failures.append("json_passing: repeated output differs")

        json_case(
            "json_below_threshold",
            [_run_record(fps_avg=28.0)],
            1,
            "fail",
            expected_gate="not_met",
        )
        json_case(
            "json_bad_setup",
            [_run_record()],
            2,
            "error",
            setup={},
            expected_error="metropolis_gate_summary.input",
        )
        json_case(
            "json_output_error",
            [_run_record()],
            2,
            "error",
            expected_error="metropolis_gate_summary.output",
            block_output=True,
        )

        def json_usage_case(name: str, extra_args: Sequence[str]) -> None:
            json_case(
                name,
                [_run_record()],
                2,
                "error",
                extra_args=extra_args,
                expected_error="metropolis_gate_summary.usage",
            )

        json_usage_case("json_usage_value", ("--json=1",))
        json_usage_case("json_usage_duplicate", ("--json", "--json"))
        json_usage_case(
            "json_usage_duplicate_tmp", ("--json", "--tmp", str(directory))
        )
        json_usage_case("json_usage_unknown", ("--json", "--bogus"))
        json_usage_case("json_usage_stray", ("--json", "stray"))
        json_usage_case("json_usage_self_test", ("--json", "--self-test"))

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
