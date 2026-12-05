#!/usr/bin/env python3
"""Compare city_loop matrix output with the committed baseline (stdlib only).

``bench_city_loop.sh`` used to inline this comparison in a heredoc, which left
the failure semantics untested. Keeping it here gives the script and the
self-test one implementation.

Contract:
    * scenario sets must match exactly;
    * ``exact`` values (counts, booleans, checksums) must match exactly;
    * ``close`` values must exist in both dictionaries and stay within 0.01;
    * every scenario prints its own status line, so one failure does not mark
      later scenarios as failed;
    * any scenario failure makes the process exit 1.

Usage:
    ./scripts/bench_city_loop_compare.py BASELINE CANDIDATE
    ./scripts/bench_city_loop_compare.py --self-test
"""

from __future__ import annotations

import io
import json
import sys
from pathlib import Path
from typing import Any, Sequence, TextIO

EXACT: tuple[str, ...] = (
    "population", "housing_capacity", "jobs", "employed", "completed_buildings",
    "construction_sites", "bankrupt", "checksum", "population_checksum",
    "construction_checksum", "industry_checksum", "utility_checksum",
    "traffic_checksum", "economy_checksum",
)

CLOSE: tuple[str, ...] = (
    "happiness", "food", "water", "rest", "average_commute_m",
    "balance", "min_balance", "debt", "daily_net", "water_supply", "power_supply",
)

CLOSE_TOLERANCE = 0.01


def compare(
    baseline: dict[str, Any],
    candidate: dict[str, Any],
    *,
    stream: TextIO,
    candidate_name: str,
) -> bool:
    """Print comparison lines and return True when every scenario passes."""
    expected = {item["scenario"]: item for item in baseline["scenarios"]}
    received = {item["scenario"]: item for item in candidate["scenarios"]}
    if expected.keys() != received.keys():
        raise ValueError(
            f"scenario set mismatch: {sorted(expected)} != {sorted(received)}"
        )

    failed = False
    for name in sorted(expected):
        scenario_failed = False
        want = expected[name]
        got = received[name]
        for key in EXACT:
            if got.get(key) != want.get(key):
                print(
                    f"{name}: {key} expected {want.get(key)!r}, got {got.get(key)!r}",
                    file=stream,
                )
                scenario_failed = True
        for key in CLOSE:
            if key not in got or key not in want:
                print(
                    f"{name}: {key} missing "
                    f"(baseline={key in want}, candidate={key in got})",
                    file=stream,
                )
                scenario_failed = True
                continue
            if abs(float(got[key]) - float(want[key])) > CLOSE_TOLERANCE:
                print(
                    f"{name}: {key} expected {want[key]!r}, got {got[key]!r}",
                    file=stream,
                )
                scenario_failed = True
        print(
            f"CITY_LOOP {name} checksum={got.get('checksum')} "
            f"population={got.get('population')} jobs={got.get('jobs')} "
            f"balance={got.get('balance', 0.0):.2f} "
            f"status={'failed' if scenario_failed else 'ok'}",
            file=stream,
        )
        if scenario_failed:
            failed = True
    if failed:
        return False
    print(f"CITY_LOOP status=ok file={candidate_name}", file=stream)
    return True


def _row(scenario: str, **overrides: Any) -> dict[str, Any]:
    row: dict[str, Any] = {
        "scenario": scenario,
        "checksum": f"checksum-{scenario}",
        "population": 100,
        "housing_capacity": 120,
        "jobs": 80,
        "employed": 75,
        "completed_buildings": 10,
        "construction_sites": 1,
        "bankrupt": False,
        "population_checksum": "p",
        "construction_checksum": "c",
        "industry_checksum": "i",
        "utility_checksum": "u",
        "traffic_checksum": "t",
        "economy_checksum": "e",
        "happiness": 0.8,
        "food": 1.0,
        "water": 1.0,
        "rest": 1.0,
        "average_commute_m": 10.0,
        "balance": 100.0,
        "min_balance": 50.0,
        "debt": 0.0,
        "daily_net": 1.0,
        "water_supply": 1.0,
        "power_supply": 1.0,
    }
    row.update(overrides)
    return row


def _matrix(*rows: dict[str, Any]) -> dict[str, Any]:
    return {"scenarios": list(rows)}


def _run(
    baseline: dict[str, Any], candidate: dict[str, Any]
) -> tuple[bool, str]:
    stream = io.StringIO()
    ok = compare(
        baseline, candidate, stream=stream, candidate_name="candidate.json"
    )
    return ok, stream.getvalue()


def _check(condition: bool, label: str) -> None:
    if not condition:
        raise AssertionError(f"self-test failed: {label}")


def self_test() -> int:
    cases = 0

    # 1. Per-scenario status: the first scenario fails, the second stays ok.
    ok, out = _run(
        _matrix(_row("first"), _row("second")),
        _matrix(_row("first", population=101), _row("second")),
    )
    _check(not ok, "per-scenario failure exit")
    lines = out.splitlines()
    first_line = next(line for line in lines if line.startswith("CITY_LOOP first "))
    second_line = next(line for line in lines if line.startswith("CITY_LOOP second "))
    _check("status=failed" in first_line, "first scenario marked failed")
    _check("status=ok" in second_line, "second scenario marked ok")
    cases += 1

    # 2. A close key missing from both dictionaries is still a failure.
    baseline = _matrix(_row("both-missing"))
    candidate = _matrix(_row("both-missing"))
    del baseline["scenarios"][0]["water"]
    del candidate["scenarios"][0]["water"]
    ok, out = _run(baseline, candidate)
    _check(not ok, "close key missing from both")
    _check(
        "water missing (baseline=False, candidate=False)" in out,
        "both-missing diagnostic",
    )
    cases += 1

    # 3. A close key missing only from the candidate is a failure.
    candidate = _matrix(_row("candidate-missing"))
    del candidate["scenarios"][0]["water"]
    ok, out = _run(_matrix(_row("candidate-missing")), candidate)
    _check(not ok, "close key missing from candidate")
    _check(
        "water missing (baseline=True, candidate=False)" in out,
        "candidate-missing diagnostic",
    )
    cases += 1

    # 4. A missing printed key reports 0.00 and fails without crashing.
    candidate = _matrix(_row("no-balance"))
    del candidate["scenarios"][0]["balance"]
    ok, out = _run(_matrix(_row("no-balance")), candidate)
    _check(not ok, "missing balance fails")
    _check("balance=0.00" in out, "missing balance prints 0.00")
    _check("status=failed" in out, "missing balance status")
    cases += 1

    # 5. A missing exact/printed key fails without a KeyError.
    candidate = _matrix(_row("no-population"))
    del candidate["scenarios"][0]["population"]
    ok, out = _run(_matrix(_row("no-population")), candidate)
    _check(not ok, "missing population fails")
    _check("population=None" in out, "missing population prints None")
    cases += 1

    # 6. An all-pass matrix exits cleanly and prints the success marker.
    ok, out = _run(
        _matrix(_row("alpha"), _row("beta")),
        _matrix(_row("alpha"), _row("beta")),
    )
    _check(ok, "all-pass exit")
    _check(out.rstrip().endswith("CITY_LOOP status=ok file=candidate.json"), "success marker")
    cases += 1

    print(f"CITY_LOOP_COMPARE_SELFTEST cases={cases} status=ok")
    return 0


def main(argv: Sequence[str]) -> int:
    args = list(argv)
    if "--self-test" in args:
        return self_test()
    if len(args) != 2:
        print(
            "usage: bench_city_loop_compare.py BASELINE CANDIDATE | --self-test",
            file=sys.stderr,
        )
        return 2
    baseline_path, candidate_path = args
    try:
        baseline = json.loads(Path(baseline_path).read_text())
        candidate = json.loads(Path(candidate_path).read_text())
    except (OSError, json.JSONDecodeError) as error:
        print(f"bench_city_loop_compare: {error}", file=sys.stderr)
        return 2
    try:
        ok = compare(
            baseline,
            candidate,
            stream=sys.stdout,
            candidate_name=candidate_path,
        )
    except (KeyError, ValueError) as error:
        print(f"bench_city_loop_compare: {error}", file=sys.stderr)
        return 1
    return 0 if ok else 1


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
