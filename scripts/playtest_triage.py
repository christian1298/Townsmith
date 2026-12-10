#!/usr/bin/env python3
"""Rank recorded Q-101 playtest findings into a deterministic triage summary.

Reads the same capture exports as ``scripts/check_playtest_report.sh``
(``godot/playtest_capture.gd``, ``docs/66 - Playtest Kit.md`` §9), normalizes
each issue row to a triage severity and a derived category, and prints one
Markdown table (or the same model as JSON) sorted by severity, category, route,
and first route step.

Severity is normalized because the capture form records ``high``/``medium``/
``low`` while triage ranks ``blocker``/``major``/``minor``/``note``:

    blocker, critical, high  -> blocker
    major, medium            -> major
    minor, low               -> minor
    note, info               -> note

The category is derived from the issue description (and ``area``) by the first
matching rule in ``CATEGORY_RULES``; ``other`` is the fallback. Owner is the
discipline that triages the category.

Usage:
    ./scripts/playtest_triage.py REPORT... [--out PATH] [--json] [--fail-on LEVEL]
    ./scripts/playtest_triage.py docs/playtest/
    ./scripts/playtest_triage.py --self-test

Exit status:
    0  summary printed (and no ``--fail-on`` level matched)
    1  a ``--fail-on`` level matched
    2  malformed input, no captures, or an unwritable output path
"""

from __future__ import annotations

import argparse
import json
import re
import sys
import tempfile
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Iterable, Sequence

TOOL = "playtest_triage"
TRIAGE_SCHEMA = 1
SUITE = "q101_playtest_capture"
SUPPORTED_SCHEMA_VERSIONS = (1,)
MARKER_PREFIX = "PLAYTEST_TRIAGE"
NOTE_MAX = 72

SEVERITY_ORDER = ("blocker", "major", "minor", "note")
SEVERITY_RANK = {name: index for index, name in enumerate(SEVERITY_ORDER)}
SEVERITY_ALIASES = {
    "blocker": "blocker",
    "critical": "blocker",
    "high": "blocker",
    "major": "major",
    "medium": "major",
    "minor": "minor",
    "low": "minor",
    "note": "note",
    "info": "note",
}

# Ordered: the first matching rule wins, so specific failure classes (tech,
# performance) are checked before broad UI wording.
CATEGORY_RULES: tuple[tuple[str, re.Pattern[str]], ...] = (
    (
        "tech",
        re.compile(
            r"crash|freeze|frozen|exception|traceback|desync|disconnect|"
            r"corrupt|does not respond|soft ?lock|not saving|won't save"
        ),
    ),
    (
        "performance",
        re.compile(
            r"\bfps\b|frame|stutter|hitch|jank|lag|slow|memory|vram|"
            r"draw call|load time|loading"
        ),
    ),
    (
        "audio",
        re.compile(r"\baudio\b|sound|music|sfx|volume|mute|voice|mixing"),
    ),
    (
        "ui",
        re.compile(
            r"tooltip|panel|modal|dialog|button|menu|hud|layout|clip|"
            r"overlap|cursor|toast|label|\bui\b|\btext\b|font|icon"
        ),
    ),
    (
        "content",
        re.compile(
            r"missing|typo|placeholder|texture|model|\bart\b|asset|"
            r"\bname\b|blueprint list|recipe"
        ),
    ),
    (
        "design",
        re.compile(
            r"confus|unclear|cannot|can't|can\u2019t|stuck|no feedback|"
            r"discover|pacing|balance|cost|tutorial|hint|unexpected|no way"
        ),
    ),
)
CATEGORY_FALLBACK = "other"
CATEGORY_ORDER = tuple(name for name, _ in CATEGORY_RULES) + (CATEGORY_FALLBACK,)
OWNER_BY_CATEGORY = {
    "audio": "audio",
    "content": "content",
    "design": "design",
    "performance": "perf",
    "tech": "tech",
    "ui": "ui",
    "other": "design",
}

REASON_UNREADABLE = "unreadable"
REASON_INVALID_JSON = "invalid_json"
REASON_NOT_OBJECT = "not_object"
REASON_WRONG_SUITE = "wrong_suite"
REASON_UNSUPPORTED_SCHEMA = "unsupported_schema"
REASON_MISSING_FIELD = "missing_field"
REASON_BAD_STAGES = "bad_stages"
REASON_BAD_ISSUES = "bad_issues"
REASON_BAD_SEVERITY = "bad_severity"
REASON_NO_CAPTURES = "no_captures"
REASON_BAD_OUTPUT = "bad_output"
REASON_INTERNAL = "internal"


class TriageError(Exception):
    """Input or output problem: one line on stderr, exit 2, never a traceback."""

    def __init__(self, path: str, reason: str) -> None:
        super().__init__(f"{path}: {reason}")
        self.path = path
        self.reason = reason


@dataclass(frozen=True)
class Issue:
    """One normalized issue row from one capture."""

    source: str
    route: str
    step: int | None
    area: str
    severity: str
    category: str
    description: str
    reproducible: bool


@dataclass
class Capture:
    """The validated parts of one capture export that triage uses."""

    source: str
    route: str
    complete: bool
    elapsed_s: float
    stages_completed: int
    stages_total: int
    issues: list[Issue] = field(default_factory=list)


# --- validation -----------------------------------------------------------


def _is_number(value: Any) -> bool:
    return isinstance(value, (int, float)) and not isinstance(value, bool)


def _require_int(value: Any, reason: str) -> int:
    if isinstance(value, bool) or not isinstance(value, int):
        raise TriageError("", reason)
    return value


def classify_category(text: str) -> str:
    """Return the first matching category rule, else ``other``."""
    lowered = text.casefold()
    for category, pattern in CATEGORY_RULES:
        if pattern.search(lowered):
            return category
    return CATEGORY_FALLBACK


def normalize_severity(raw: str) -> str:
    key = raw.strip().casefold()
    severity = SEVERITY_ALIASES.get(key)
    if severity is None:
        raise TriageError("", REASON_BAD_SEVERITY)
    return severity


def parse_capture(raw: Any, label: str) -> Capture:
    """Validate one parsed capture and normalize its issue rows."""
    if not isinstance(raw, dict):
        raise TriageError(label, REASON_NOT_OBJECT)

    schema = raw.get("schema", raw.get("format_version"))
    if schema is None:
        raise TriageError(label, REASON_MISSING_FIELD)
    if _require_int(schema, REASON_UNSUPPORTED_SCHEMA) not in SUPPORTED_SCHEMA_VERSIONS:
        raise TriageError(label, REASON_UNSUPPORTED_SCHEMA)

    suite = raw.get("suite")
    if not isinstance(suite, str) or not suite.strip():
        raise TriageError(label, REASON_MISSING_FIELD)
    if suite != SUITE:
        raise TriageError(label, REASON_WRONG_SUITE)

    route_raw = raw.get("route")
    if not isinstance(route_raw, dict):
        raise TriageError(label, REASON_MISSING_FIELD)
    route_id = route_raw.get("id")
    if not isinstance(route_id, str) or not route_id.strip():
        raise TriageError(label, REASON_MISSING_FIELD)

    timer = raw.get("timer")
    if not isinstance(timer, dict) or not _is_number(timer.get("elapsed_s")):
        raise TriageError(label, REASON_MISSING_FIELD)
    elapsed_s = float(timer["elapsed_s"])
    if elapsed_s < 0 or elapsed_s != elapsed_s:
        raise TriageError(label, REASON_MISSING_FIELD)

    stages_raw = raw.get("stages")
    if not isinstance(stages_raw, list) or not stages_raw:
        raise TriageError(label, REASON_BAD_STAGES)
    step_by_area: dict[str, int] = {}
    stage_complete_count = 0
    for position, stage in enumerate(stages_raw):
        if not isinstance(stage, dict):
            raise TriageError(label, REASON_BAD_STAGES)
        stage_id = stage.get("id")
        if not isinstance(stage_id, str) or not stage_id.strip():
            raise TriageError(label, REASON_BAD_STAGES)
        if stage_id in step_by_area:
            raise TriageError(label, REASON_BAD_STAGES)
        index = stage.get("index", position + 1)
        if isinstance(index, bool) or not isinstance(index, int) or index < 1:
            raise TriageError(label, REASON_BAD_STAGES)
        if not isinstance(stage.get("complete"), bool):
            raise TriageError(label, REASON_BAD_STAGES)
        step_by_area[stage_id] = index
        if stage["complete"]:
            stage_complete_count += 1

    stages_total = raw.get("stages_total", len(stages_raw))
    if _require_int(stages_total, REASON_BAD_STAGES) != len(stages_raw):
        raise TriageError(label, REASON_BAD_STAGES)
    stages_completed = raw.get("stages_completed", stage_complete_count)
    if _require_int(stages_completed, REASON_BAD_STAGES) != stage_complete_count:
        raise TriageError(label, REASON_BAD_STAGES)

    issues_raw = raw.get("issues")
    if not isinstance(issues_raw, list):
        raise TriageError(label, REASON_BAD_ISSUES)
    issues: list[Issue] = []
    for position, issue in enumerate(issues_raw):
        if not isinstance(issue, dict):
            raise TriageError(label, REASON_BAD_ISSUES)
        description = issue.get("description")
        if not isinstance(description, str):
            raise TriageError(label, REASON_BAD_ISSUES)
        description = description.strip()
        if not description:
            continue  # the form omits blank rows; never count one
        area = issue.get("area", "")
        if not isinstance(area, str):
            raise TriageError(label, REASON_BAD_ISSUES)
        severity_raw = issue.get("severity")
        if not isinstance(severity_raw, str) or not severity_raw.strip():
            raise TriageError(label, REASON_BAD_SEVERITY)
        severity = normalize_severity(severity_raw)
        reproducible = issue.get("reproducible", False)
        if not isinstance(reproducible, bool):
            raise TriageError(label, REASON_BAD_ISSUES)
        issues.append(
            Issue(
                source=label,
                route=route_id,
                step=step_by_area.get(area),
                area=area,
                severity=severity,
                category=classify_category(f"{area} {description}"),
                description=description,
                reproducible=reproducible,
            )
        )

    return Capture(
        source=label,
        route=route_id,
        complete=stage_complete_count == len(stages_raw),
        elapsed_s=elapsed_s,
        stages_completed=stage_complete_count,
        stages_total=len(stages_raw),
        issues=issues,
    )


def read_capture(path: Path) -> Capture:
    try:
        text = path.read_text(encoding="utf-8-sig")
    except (OSError, UnicodeDecodeError) as error:
        raise TriageError(str(path), REASON_UNREADABLE) from error
    try:
        raw = json.loads(text)
    except json.JSONDecodeError as error:
        raise TriageError(str(path), REASON_INVALID_JSON) from error
    try:
        return parse_capture(raw, str(path))
    except TriageError as error:
        # parse_capture validates structure only; re-label with the file name.
        raise TriageError(str(path), error.reason) from error


def collect_paths(raw_args: Sequence[str]) -> list[Path]:
    paths: list[Path] = []
    seen: set[Path] = set()
    for raw in raw_args:
        path = Path(raw)
        if path.is_dir():
            candidates = sorted(
                candidate
                for candidate in path.iterdir()
                if candidate.is_file() and candidate.suffix.lower() == ".json"
            )
            if not candidates:
                raise TriageError(str(path), REASON_NO_CAPTURES)
        elif path.is_file():
            candidates = [path]
        else:
            raise TriageError(str(path), REASON_UNREADABLE)
        for candidate in candidates:
            key = candidate.resolve()
            if key not in seen:
                seen.add(key)
                paths.append(candidate)
    if not paths:
        raise TriageError("arguments", REASON_NO_CAPTURES)
    return paths


# --- model ----------------------------------------------------------------


def format_seconds(seconds: float) -> str:
    total = int(round(seconds))
    hours, remainder = divmod(total, 3600)
    minutes, secs = divmod(remainder, 60)
    if hours:
        return f"{hours}:{minutes:02d}:{secs:02d}"
    return f"{minutes:02d}:{secs:02d}"


def _truncate(text: str) -> str:
    if len(text) <= NOTE_MAX:
        return text
    return text[: NOTE_MAX - 1].rstrip() + "\u2026"


def build_model(captures: Sequence[Capture]) -> dict[str, Any]:
    if not captures:
        raise TriageError("arguments", REASON_NO_CAPTURES)

    groups: dict[tuple[str, str, str], dict[str, Any]] = {}
    for capture in captures:
        for issue in capture.issues:
            key = (issue.severity, issue.category, issue.route)
            group = groups.setdefault(
                key,
                {
                    "severity": issue.severity,
                    "category": issue.category,
                    "route": issue.route,
                    "count": 0,
                    "first_step": None,
                    "owner": OWNER_BY_CATEGORY[issue.category],
                    "note": issue.description,
                },
            )
            group["count"] += 1
            if issue.step is not None:
                current = group["first_step"]
                group["first_step"] = (
                    issue.step if current is None else min(current, issue.step)
                )
            if (issue.description.casefold(), issue.description) < (
                group["note"].casefold(),
                group["note"],
            ):
                group["note"] = issue.description

    def sort_key(group: dict[str, Any]) -> tuple[Any, ...]:
        step = group["first_step"]
        return (
            SEVERITY_RANK[group["severity"]],
            group["category"],
            group["route"],
            (1, 0) if step is None else (0, step),
        )

    rows = sorted(groups.values(), key=sort_key)
    for row in rows:
        row["note"] = _truncate(row["note"])

    severity_counts = {level: 0 for level in SEVERITY_ORDER}
    for capture in captures:
        for issue in capture.issues:
            severity_counts[issue.severity] += 1

    issue_total = sum(len(capture.issues) for capture in captures)
    playtime_s = sum(capture.elapsed_s for capture in captures)
    completed = sum(1 for capture in captures if capture.complete)
    marker = (
        f"{MARKER_PREFIX} captures={len(captures)} completed={completed} "
        f"issues={issue_total} blockers={severity_counts['blocker']}"
    )

    return {
        "tool": TOOL,
        "triage_schema": TRIAGE_SCHEMA,
        "marker": marker,
        "totals": {
            "captures": len(captures),
            "completed": completed,
            "issues": issue_total,
            "playtime_s": round(playtime_s, 3),
            "playtime": format_seconds(playtime_s),
            "blockers": severity_counts["blocker"],
            "by_severity": [
                {"severity": level, "count": severity_counts[level]}
                for level in SEVERITY_ORDER
            ],
        },
        "rows": [
            {
                "severity": row["severity"],
                "category": row["category"],
                "route": row["route"],
                "count": row["count"],
                "first_step": row["first_step"],
                "owner": row["owner"],
                "note": row["note"],
            }
            for row in rows
        ],
        "captures": [
            {
                "source": capture.source,
                "route": capture.route,
                "complete": capture.complete,
                "elapsed_s": round(capture.elapsed_s, 3),
                "stages": f"{capture.stages_completed}/{capture.stages_total}",
                "issues": len(capture.issues),
            }
            for capture in captures
        ],
    }


def _md_cell(value: str) -> str:
    return value.replace("|", "\\|").replace("\n", " ").strip()


def render_markdown(model: dict[str, Any]) -> str:
    totals = model["totals"]
    lines = [
        "# Playtest triage",
        "",
        f"`{model['marker']}`  (generated by `scripts/playtest_triage.py`).",
        "",
        (
            f"Captures: {totals['captures']}  playtime: {totals['playtime']}  "
            f"routes completed: {totals['completed']}  "
            f"blockers: {totals['blockers']}  issues: {totals['issues']}"
        ),
        "",
        "| Severity | Category | Route | Count | First step | Owner | Note |",
        "|---|---|---|---:|---:|---|---|",
    ]
    for row in model["rows"]:
        step = "-" if row["first_step"] is None else str(row["first_step"])
        lines.append(
            "| "
            + " | ".join(
                (
                    row["severity"],
                    row["category"],
                    row["route"],
                    str(row["count"]),
                    step,
                    row["owner"],
                    _md_cell(row["note"]),
                )
            )
            + " |"
        )
    if not model["rows"]:
        lines.append("| - | - | - | 0 | - | - | no issues recorded |")

    lines.extend(["", "## Severity totals", ""])
    for entry in totals["by_severity"]:
        lines.append(f"- {entry['severity']}: {entry['count']}")
    return "\n".join(lines) + "\n"


def render_json(model: dict[str, Any]) -> str:
    return json.dumps(model, indent=2, sort_keys=True, ensure_ascii=False) + "\n"


# --- self-test ------------------------------------------------------------

STAGE_SPECS = (
    ("orient", "Orient"),
    ("starter_build", "Starter build"),
    ("house", "House"),
    ("industry", "Industry"),
    ("utility", "Utility"),
    ("service", "Service"),
    ("save_load", "Save/load"),
    ("ratings", "Ratings"),
)


def _fixture(
    *,
    name: str = "Smoke Tester",
    route: str = "q101",
    stages_complete: int = 8,
    elapsed_s: float = 600.0,
    issues: Sequence[dict[str, Any]] = (),
    schema: int = 1,
    suite: str = SUITE,
) -> dict[str, Any]:
    stages = [
        {
            "index": position + 1,
            "id": stage_id,
            "label": label,
            "complete": position < stages_complete,
            "completed_at_s": 15.0 * (position + 1)
            if position < stages_complete
            else None,
        }
        for position, (stage_id, label) in enumerate(STAGE_SPECS)
    ]
    return {
        "schema": schema,
        "suite": suite,
        "generated_by": "playtest_capture",
        "status": "ok" if stages_complete == len(STAGE_SPECS) else "partial",
        "captured_at": "2026-01-31T09:05:00Z",
        "route": {"id": route, "total_minutes": 30, "stages_total": len(stages)},
        "tester": {"name": name, "build": "triage-selftest", "seed": "2026"},
        "timer": {"started": True, "running": False, "elapsed_s": elapsed_s},
        "stages_completed": stages_complete,
        "stages_total": len(stages),
        "stages": stages,
        "issues": list(issues),
        "notes": "Deterministic triage fixture.",
        "validation": {"complete": stages_complete == len(STAGE_SPECS), "warnings": []},
    }


def _issue(area: str, severity: str, description: str, *, row: int) -> dict[str, Any]:
    return {
        "row": row,
        "area": area,
        "severity": severity,
        "description": description,
        "reproducible": True,
    }


def run_self_test() -> int:
    failures: list[str] = []
    cases = 0

    def check(name: str, condition: bool, detail: str = "") -> None:
        if not condition:
            failures.append(f"{name}: {detail}" if detail else name)

    # Three synthetic captures in memory: one blocker, two majors, one note.
    captures = [
        parse_capture(
            _fixture(
                name="A",
                elapsed_s=1200.0,
                issues=[
                    _issue(
                        "house",
                        "blocker",
                        "Crash to desktop when confirming the house blueprint.",
                        row=1,
                    ),
                    _issue(
                        "orient",
                        "note",
                        "Music loop restarted on camera focus.",
                        row=2,
                    ),
                ],
            ),
            "a.json",
        ),
        parse_capture(
            _fixture(
                name="B",
                stages_complete=4,
                elapsed_s=300.0,
                issues=[
                    _issue(
                        "industry",
                        "major",
                        "Framerate drops below 20 FPS near the industry block.",
                        row=1,
                    )
                ],
            ),
            "b.json",
        ),
        parse_capture(
            _fixture(
                name="C",
                elapsed_s=180.0,
                issues=[
                    _issue(
                        "save_load",
                        "major",
                        "Load modal did not say what was restored.",
                        row=1,
                    )
                ],
            ),
            "c.json",
        ),
    ]
    model = build_model(captures)
    cases += 1

    rows = model["rows"]
    check("row_count", len(rows) == 4, f"rows={len(rows)}")
    check(
        "ordering",
        [(row["severity"], row["category"], row["route"]) for row in rows]
        == [
            ("blocker", "tech", "q101"),
            ("major", "performance", "q101"),
            ("major", "ui", "q101"),
            ("note", "audio", "q101"),
        ],
        str([(row["severity"], row["category"]) for row in rows]),
    )
    check("first_step_order", [row["first_step"] for row in rows] == [3, 4, 7, 1],
          str([row["first_step"] for row in rows]))
    check(
        "owners",
        [row["owner"] for row in rows] == ["tech", "perf", "ui", "audio"],
        str([row["owner"] for row in rows]),
    )
    check(
        "counts",
        model["totals"]["issues"] == 4
        and model["totals"]["blockers"] == 1
        and model["totals"]["captures"] == 3
        and model["totals"]["completed"] == 2,
        str(model["totals"]),
    )
    check(
        "by_severity",
        [(entry["severity"], entry["count"]) for entry in model["totals"]["by_severity"]]
        == [("blocker", 1), ("major", 2), ("minor", 0), ("note", 1)],
        str(model["totals"]["by_severity"]),
    )
    check("playtime", model["totals"]["playtime"] == "28:00",
          model["totals"]["playtime"])

    markdown = render_markdown(model)
    payload = json.loads(render_json(model))
    cases += 1
    check(
        "markdown_json_agreement",
        [
            (
                row["severity"],
                row["category"],
                row["route"],
                str(row["count"]),
                "-" if row["first_step"] is None else str(row["first_step"]),
                row["owner"],
            )
            for row in payload["rows"]
        ]
        == [
            tuple(cell.strip() for cell in line.strip("|").split("|")[:6])
            for line in markdown.splitlines()
            if line.startswith("| ") and not line.startswith("| Severity")
        ],
        "markdown table and JSON rows disagree",
    )
    check(
        "deterministic",
        render_markdown(build_model(captures)) == markdown
        and render_json(build_model(captures)) == render_json(model),
        "output changed between identical runs",
    )

    # Fail-on exit codes and malformed input, through the real CLI.
    with tempfile.TemporaryDirectory(prefix="townsmith-playtest-triage-") as raw_dir:
        directory = Path(raw_dir)

        def write(name: str, payload: Any) -> Path:
            path = directory / name
            text = payload if isinstance(payload, str) else json.dumps(payload)
            path.write_text(text, encoding="utf-8")
            return path

        paths = [
            write("a.json", _fixture(name="A", issues=[
                _issue("house", "blocker", "Crash to desktop on confirm.", row=1)
            ])),
            write("b.json", _fixture(name="B", elapsed_s=60.0)),
        ]

        code, out, err = _run_cli([str(path) for path in paths])
        cases += 1
        check("cli_exit", code == 0, f"exit {code} stderr={err.strip()}")
        check("cli_marker", "captures=2" in out and "blockers=1" in out, out[:200])

        code, _, _ = _run_cli([str(paths[0]), "--fail-on", "blocker"])
        cases += 1
        check("fail_on_blocker", code == 1, f"exit {code}")
        major_capture = write(
            "major.json",
            _fixture(
                name="M",
                elapsed_s=90.0,
                issues=[
                    _issue(
                        "industry",
                        "medium",
                        "Framerate drops below 20 FPS near the industry block.",
                        row=1,
                    )
                ],
            ),
        )
        code, _, _ = _run_cli([str(major_capture), "--fail-on", "major"])
        cases += 1
        check("fail_on_major", code == 1, f"exit {code}")
        code, _, _ = _run_cli([str(major_capture), "--fail-on", "blocker"])
        cases += 1
        check("fail_on_major_not_blocker", code == 0, f"exit {code}")
        code, _, _ = _run_cli(
            [str(major_capture), "--fail-on", "blocker", "--fail-on", "major"]
        )
        cases += 1
        check("fail_on_repeatable", code == 1, f"exit {code}")

        no_blocker = write("c.json", _fixture(name="C", elapsed_s=60.0))
        code, _, _ = _run_cli([str(no_blocker), "--fail-on", "blocker"])
        cases += 1
        check("fail_on_clear", code == 0, f"exit {code}")

        malformed = write("bad.json", "{")
        code, out, err = _run_cli([str(malformed)])
        cases += 1
        check(
            "malformed",
            code == 2
            and "status=error" in err
            and "reason=invalid_json" in err
            and "Traceback" not in err
            and out == "",
            f"exit {code} stderr={err.strip()!r}",
        )
        bad_severity = write(
            "bad_severity.json",
            _fixture(issues=[_issue("orient", "catastrophic", "Broken.", row=1)]),
        )
        code, _, err = _run_cli([str(bad_severity)])
        cases += 1
        check(
            "bad_severity",
            code == 2 and "reason=bad_severity" in err and "Traceback" not in err,
            f"exit {code} stderr={err.strip()!r}",
        )
        no_issues = directory / "empty_dir"
        no_issues.mkdir()
        code, _, err = _run_cli([str(no_issues)])
        cases += 1
        check(
            "empty_directory",
            code == 2 and "reason=no_captures" in err,
            f"exit {code} stderr={err.strip()!r}",
        )

    if failures:
        for failure in failures:
            print(f"{MARKER_PREFIX}_SELFTEST_FAIL {failure}")
        print(f"{MARKER_PREFIX}_SELFTEST cases={cases} status=failed")
        return 1

    print(f"{MARKER_PREFIX}_SELFTEST status=ok cases={cases}")
    return 0


# --- CLI ------------------------------------------------------------------


def _run_cli(argv: Sequence[str]) -> tuple[int, str, str]:
    import io
    from contextlib import redirect_stderr, redirect_stdout

    out = io.StringIO()
    err = io.StringIO()
    with redirect_stdout(out), redirect_stderr(err):
        try:
            code = main(argv)
        except SystemExit as exit_error:
            code = int(exit_error.code) if isinstance(exit_error.code, int) else 2
    return code, out.getvalue(), err.getvalue()


def _build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description=(
            "Rank recorded Q-101 playtest findings into a deterministic triage "
            "table. Stdlib only; reads captures, writes nothing but the summary."
        ),
        epilog=(
            "Exit 0 = summary printed; 1 = a --fail-on level matched; "
            "2 = malformed input or unwritable output. "
            "Example: playtest_triage.py docs/playtest/ --out /tmp/triage.md"
        ),
    )
    parser.add_argument(
        "reports",
        nargs="*",
        metavar="REPORT",
        help="capture JSON file or a directory of them (repeatable)",
    )
    parser.add_argument(
        "--out",
        metavar="PATH",
        help="also write the Markdown summary to this path",
    )
    parser.add_argument(
        "--json",
        action="store_true",
        help="emit the same model as deterministic JSON instead of Markdown",
    )
    parser.add_argument(
        "--fail-on",
        action="append",
        choices=("blocker", "major"),
        default=[],
        metavar="LEVEL",
        help="exit 1 when any issue normalizes to LEVEL (repeatable)",
    )
    parser.add_argument(
        "--self-test",
        action="store_true",
        help="run the built-in capture, ordering, and fail-on fixtures",
    )
    return parser


def _fail_levels(model: dict[str, Any]) -> set[str]:
    return {row["severity"] for row in model["rows"]}


def main(argv: Sequence[str] | None = None) -> int:
    parser = _build_parser()
    args = parser.parse_args(argv)

    if args.self_test:
        return run_self_test()

    if not args.reports:
        print(
            f"{MARKER_PREFIX} status=error file=arguments reason={REASON_NO_CAPTURES}",
            file=sys.stderr,
        )
        return 2

    try:
        captures = [read_capture(path) for path in collect_paths(args.reports)]
        model = build_model(captures)
        text = render_json(model) if args.json else render_markdown(model)
        if args.out:
            try:
                target = Path(args.out)
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_text(
                    render_markdown(model), encoding="utf-8"
                )
            except OSError as error:
                raise TriageError(args.out, REASON_BAD_OUTPUT) from error
    except TriageError as error:
        print(
            f"{MARKER_PREFIX} status=error file={error.path} reason={error.reason}",
            file=sys.stderr,
        )
        return 2
    except Exception:  # noqa: BLE001 - a CLI must never traceback
        print(
            f"{MARKER_PREFIX} status=error file=arguments reason={REASON_INTERNAL}",
            file=sys.stderr,
        )
        return 2

    print(text, end="" if text.endswith("\n") else "\n")

    matched = _fail_levels(model) & set(args.fail_on)
    return 1 if matched else 0


if __name__ == "__main__":
    sys.exit(main())
