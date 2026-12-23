#!/usr/bin/env python3
"""Validate the Townsmith docs vault (frontmatter, IDs, wikilinks, placeholders).

The vault is Obsidian-compatible Markdown under ``docs/``. This gate keeps it
internally consistent:

* every Markdown file has YAML frontmatter with a non-empty ``title`` and an
  ISO ``updated`` date (``YYYY-MM-DD``);
* ``D-xxx`` headings in ``docs/10 - Decisions.md`` are unique and every
  ``D-xxx`` referenced by a doc has a heading (unreferenced headings are
  reported as warnings, not errors);
* ``Q-xxx`` / ``A-xxx`` IDs referenced by a doc are defined in
  ``docs/09 - Open Questions.md`` by a heading or a table row, and no ID
  appears twice in the same table;
* ``[[Target]]`` / ``[[Target#anchor]]`` wikilinks resolve to an existing
  ``docs/`` file (case-sensitive stem or docs-relative path) and, when given,
  to an existing heading in the target;
* no unresolved ``TODO`` / ``TBD`` / ``FIXME`` / ``{{...}}`` / ``<insert``
  placeholders are left in prose.

Fenced code blocks and inline code are ignored for wikilink and placeholder
checks, so code samples cannot produce false findings.

Output is deterministic and sorted. Text mode prints one line per finding to
stderr and a summary to stdout. ``--json`` prints exactly one compact object on
stdout:

    {"status":"ok","files":111,"errors":0,"warnings":0,"schema":1,
     "findings":[],"findings_truncated":false}

Exit status: 0 when there are no errors (warnings are allowed), 1 when there
are errors, 2 for invalid arguments or an unreadable root.
"""

from __future__ import annotations

import datetime
import io
import json
import re
import sys
import tempfile
from contextlib import redirect_stderr, redirect_stdout
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Callable, Sequence

SCHEMA = 1
MAX_JSON_FINDINGS = 50
MAX_TEXT_FINDINGS = 100
MAX_MESSAGE_CHARS = 240
MAX_ARG_CHARS = 240

DOCS_DIR = "docs"
DECISIONS = "docs/10 - Decisions.md"
QUESTIONS = "docs/09 - Open Questions.md"

ID_RE = re.compile(r"\b([DQA])-(\d{3})\b")
HEADING_RE = re.compile(r"^(#{1,6})\s+(.*?)\s*#*\s*$")
FENCE_RE = re.compile(r"^\s*(`{3,}|~{3,})")
INLINE_CODE_RE = re.compile(r"(`+)(.+?)\1")
WIKILINK_RE = re.compile(r"\[\[([^\[\]\n]+?)\]\]")
UPDATED_RE = re.compile(r"^\d{4}-\d{2}-\d{2}$")
TABLE_ID_RE = re.compile(r"\s*\*{0,2}([QA]-\d{3})\*{0,2}\s*")

PLACEHOLDERS: tuple[tuple[str, re.Pattern[str]], ...] = (
    ("placeholder.todo", re.compile(r"\bTODO\b", re.IGNORECASE)),
    ("placeholder.tbd", re.compile(r"\bTBD\b", re.IGNORECASE)),
    ("placeholder.fixme", re.compile(r"\bFIXME\b", re.IGNORECASE)),
    ("placeholder.template", re.compile(r"\{\{[^{}\n]*\}\}")),
    ("placeholder.insert", re.compile(r"<insert\b", re.IGNORECASE)),
)


# --- findings ---------------------------------------------------------------


@dataclass(frozen=True)
class Finding:
    path: str
    line: int
    severity: str
    code: str
    message: str

    def sort_key(self) -> tuple[str, int, str, str, str]:
        return (self.path, self.line, self.severity, self.code, self.message)

    def as_json(self) -> dict[str, Any]:
        return {
            "severity": self.severity,
            "code": self.code,
            "path": self.path,
            "line": self.line,
            "message": bounded(self.message, MAX_MESSAGE_CHARS),
        }


@dataclass(frozen=True)
class Doc:
    path: Path
    rel: str  # relative to the validation root, POSIX separators
    text: str
    lines: tuple[str, ...]


def bounded(value: str, limit: int) -> str:
    """Collapse whitespace and bound a diagnostic to one deterministic line."""
    text = " ".join(value.replace("\r", " ").replace("\t", " ").split())
    if len(text) <= limit:
        return text
    if limit <= 3:
        return text[:limit]
    return text[: limit - 3] + "..."


# --- CLI --------------------------------------------------------------------


class UsageError(Exception):
    pass


class HelpRequested(Exception):
    pass


USAGE = "usage: check_docs.py [--json] [--self-test] [--root DIR]"


@dataclass
class Options:
    root: Path | None
    self_test: bool
    json: bool


def parse_args(argv: Sequence[str]) -> Options:
    root: Path | None = None
    self_test = False
    json_mode = False
    index = 0
    while index < len(argv):
        argument = argv[index]
        if argument == "--json":
            if json_mode:
                raise UsageError("duplicate argument: --json")
            json_mode = True
        elif argument.startswith("--json="):
            raise UsageError("--json does not take a value")
        elif argument == "--self-test":
            if self_test:
                raise UsageError("duplicate argument: --self-test")
            self_test = True
        elif argument.startswith("--self-test="):
            raise UsageError("--self-test does not take a value")
        elif argument == "--root":
            if root is not None:
                raise UsageError("duplicate argument: --root")
            index += 1
            if index >= len(argv):
                raise UsageError("--root requires a directory")
            if not argv[index]:
                raise UsageError("--root requires a directory")
            root = Path(argv[index])
        elif argument.startswith("--root="):
            if root is not None:
                raise UsageError("duplicate argument: --root")
            value = argument.split("=", 1)[1]
            if not value:
                raise UsageError("--root requires a directory")
            root = Path(value)
        elif argument in ("-h", "--help"):
            raise HelpRequested()
        elif argument.startswith("-"):
            raise UsageError(f"unknown argument: {argument}")
        else:
            raise UsageError(f"unexpected positional argument: {argument}")
        index += 1
    if self_test and json_mode:
        raise UsageError("--self-test cannot be combined with --json")
    return Options(root=root, self_test=self_test, json=json_mode)


def json_requested(argv: Sequence[str]) -> bool:
    return any(arg == "--json" or arg.startswith("--json=") for arg in argv)


def error_object(code: str, message: str) -> dict[str, Any]:
    return {"status": "error", "code": code, "message": bounded(message, MAX_MESSAGE_CHARS)}


def emit_json(payload: dict[str, Any]) -> None:
    print(json.dumps(payload, separators=(",", ":"), ensure_ascii=False))


# --- reading docs -----------------------------------------------------------


def load_docs(root: Path) -> tuple[list[Doc], list[Finding]]:
    docs_dir = root / DOCS_DIR
    if not docs_dir.is_dir():
        return [], [Finding(DOCS_DIR, 0, "error", "docs.missing", "docs directory is missing")]
    docs: list[Doc] = []
    findings: list[Finding] = []
    for path in sorted(docs_dir.rglob("*.md")):
        rel = path.relative_to(root).as_posix()
        try:
            text = path.read_text(encoding="utf-8")
        except (OSError, UnicodeDecodeError) as error:
            findings.append(Finding(rel, 0, "error", "docs.unreadable", f"cannot read file: {error}"))
            continue
        docs.append(Doc(path=path, rel=rel, text=text, lines=tuple(text.splitlines())))
    return docs, findings


# --- frontmatter ------------------------------------------------------------


def scalar(value: str) -> str:
    value = value.strip()
    if len(value) >= 2 and value[0] == value[-1] and value[0] in "\"'":
        return value[1:-1]
    return re.sub(r"\s+#.*$", "", value).strip()


def check_frontmatter(doc: Doc, findings: list[Finding]) -> None:
    lines = doc.lines
    if not lines or lines[0].strip() != "---":
        findings.append(Finding(doc.rel, 1, "error", "frontmatter.missing", "missing YAML frontmatter"))
        return
    closing = None
    for index in range(1, len(lines)):
        if lines[index].strip() == "---":
            closing = index
            break
    if closing is None:
        findings.append(
            Finding(doc.rel, 1, "error", "frontmatter.unclosed", "frontmatter is not closed by a --- line")
        )
        return

    values: dict[str, str] = {}
    for offset, raw in enumerate(lines[1:closing], start=2):
        if not raw.strip() or raw.lstrip().startswith("#"):
            continue
        if raw.startswith((" ", "\t")) or raw.lstrip().startswith("- "):
            continue  # nested value or list item under the previous key
        if ":" not in raw:
            findings.append(
                Finding(
                    doc.rel,
                    offset,
                    "error",
                    "frontmatter.syntax",
                    f'expected a "key: value" pair, got {bounded(raw, 80)!r}',
                )
            )
            continue
        key, _, value = raw.partition(":")
        key = key.strip()
        if not re.fullmatch(r"[A-Za-z_][A-Za-z0-9_-]*", key):
            findings.append(
                Finding(doc.rel, offset, "error", "frontmatter.syntax", f"invalid frontmatter key {key!r}")
            )
            continue
        if key in values:
            findings.append(
                Finding(doc.rel, offset, "error", "frontmatter.duplicate_key", f"duplicate frontmatter key {key!r}")
            )
        values[key] = scalar(value)

    title = values.get("title")
    if title is None:
        findings.append(Finding(doc.rel, 1, "error", "frontmatter.title_missing", "frontmatter is missing 'title'"))
    elif not title:
        findings.append(Finding(doc.rel, 1, "error", "frontmatter.title_empty", "frontmatter 'title' is empty"))

    updated = values.get("updated")
    if updated is None:
        findings.append(
            Finding(doc.rel, 1, "error", "frontmatter.updated_missing", "frontmatter is missing 'updated'")
        )
        return
    if not UPDATED_RE.fullmatch(updated):
        findings.append(
            Finding(
                doc.rel,
                1,
                "error",
                "frontmatter.updated_invalid",
                f"frontmatter 'updated' must be YYYY-MM-DD, got {updated!r}",
            )
        )
        return
    try:
        datetime.date.fromisoformat(updated)
    except ValueError:
        findings.append(
            Finding(
                doc.rel,
                1,
                "error",
                "frontmatter.updated_invalid",
                f"frontmatter 'updated' is not a real date: {updated!r}",
            )
        )


# --- shared markdown scanning ----------------------------------------------


def code_free_lines(text: str) -> list[str]:
    """Blank fenced code blocks and inline code, keeping line numbers stable."""
    result: list[str] = []
    fence: str | None = None
    for line in text.splitlines():
        match = FENCE_RE.match(line)
        if fence is not None:
            if match and match.group(1)[0] == fence[0] and len(match.group(1)) >= len(fence):
                fence = None
            result.append("")
            continue
        if match:
            fence = match.group(1)
            result.append("")
            continue
        result.append(INLINE_CODE_RE.sub(lambda found: " " * len(found.group(0)), line))
    return result


def heading_entries(lines: Sequence[str]) -> list[tuple[int, str]]:
    """ATX headings outside fenced code blocks, with 1-based line numbers."""
    entries: list[tuple[int, str]] = []
    fence: str | None = None
    for number, line in enumerate(lines, start=1):
        match = FENCE_RE.match(line)
        if fence is not None:
            if match and match.group(1)[0] == fence[0] and len(match.group(1)) >= len(fence):
                fence = None
            continue
        if match:
            fence = match.group(1)
            continue
        heading = HEADING_RE.match(line)
        if heading:
            entries.append((number, heading.group(2).strip()))
    return entries


def normalize_anchor(value: str) -> str:
    value = re.sub(r"[`*]", "", value)
    return " ".join(value.split()).casefold()


def anchor_exists(anchor: str, target: Doc) -> bool:
    if anchor.startswith("^"):
        return re.search(r"(^|\s)" + re.escape(anchor) + r"(\s|$)", target.text) is not None
    wanted = normalize_anchor(anchor)
    if not wanted:
        return True
    for _, heading in heading_entries(target.lines):
        normalized = normalize_anchor(heading)
        if normalized == wanted:
            return True
        if normalized.startswith(wanted) and len(normalized) > len(wanted):
            following = normalized[len(wanted)]
            if not following.isalnum():
                return True
    return False


# --- ID checks --------------------------------------------------------------


def collect_references(
    docs: Sequence[Doc], prefix: str, skip: frozenset[tuple[str, int, str]] = frozenset()
) -> dict[str, list[tuple[str, int]]]:
    references: dict[str, list[tuple[str, int]]] = {}
    for doc in docs:
        for number, line in enumerate(doc.lines, start=1):
            seen: set[str] = set()
            for match in ID_RE.finditer(line):
                if match.group(1) != prefix:
                    continue
                ident = match.group(0)
                if ident in seen:
                    continue
                seen.add(ident)
                if (doc.rel, number, ident) in skip:
                    continue
                references.setdefault(ident, []).append((doc.rel, number))
    return references


def check_adr_ids(docs: Sequence[Doc], findings: list[Finding]) -> None:
    decisions = next((doc for doc in docs if doc.rel == DECISIONS), None)
    if decisions is None:
        findings.append(Finding(DECISIONS, 0, "error", "adr.missing_log", "decisions document is missing"))
        return
    definitions: dict[str, int] = {}
    for number, heading in heading_entries(decisions.lines):
        match = re.match(r"^(D-\d{3})\b", heading)
        if not match:
            continue
        ident = match.group(1)
        if ident in definitions:
            findings.append(
                Finding(
                    DECISIONS,
                    number,
                    "error",
                    "adr.duplicate_heading",
                    f"{ident} heading is duplicated (first at line {definitions[ident]})",
                )
            )
            continue
        definitions[ident] = number

    skip = frozenset((DECISIONS, line, ident) for ident, line in definitions.items())
    references = collect_references(docs, "D", skip)
    for ident in sorted(references):
        if ident not in definitions:
            for rel, number in references[ident]:
                findings.append(
                    Finding(
                        rel,
                        number,
                        "error",
                        "adr.missing_reference",
                        f"{ident} is referenced but has no heading in docs/10 - Decisions.md",
                    )
                )
    for ident in sorted(definitions):
        if ident not in references:
            findings.append(
                Finding(
                    DECISIONS,
                    definitions[ident],
                    "warning",
                    "adr.unreferenced",
                    f"{ident} heading is not referenced by any doc",
                )
            )


def check_question_ids(docs: Sequence[Doc], findings: list[Finding]) -> None:
    questions = next((doc for doc in docs if doc.rel == QUESTIONS), None)
    if questions is None:
        findings.append(
            Finding(QUESTIONS, 0, "error", "questions.missing_log", "open-questions document is missing")
        )
        return

    definitions: dict[str, int] = {}
    heading_lines: dict[str, int] = {}
    table_rows: dict[str, int] = {}
    in_table = False
    for number, line in enumerate(questions.lines, start=1):
        heading = re.match(r"^#{1,6}\s+([QA]-\d{3})\b", line)
        if heading:
            ident = heading.group(1)
            if ident in heading_lines:
                findings.append(
                    Finding(
                        QUESTIONS,
                        number,
                        "error",
                        f"{ident[0].lower()}.duplicate_heading",
                        f"{ident} heading is duplicated (first at line {heading_lines[ident]})",
                    )
                )
            else:
                heading_lines[ident] = number
                definitions.setdefault(ident, number)
        if line.lstrip().startswith("|"):
            if not in_table:
                # Duplicate detection is per table: the Question ID index
                # legitimately restates IDs that are defined elsewhere.
                in_table = True
                table_rows = {}
            cells = line.split("|")
            if len(cells) >= 3:
                cell = TABLE_ID_RE.fullmatch(cells[1])
                if cell:
                    ident = cell.group(1)
                    if ident in table_rows:
                        findings.append(
                            Finding(
                                QUESTIONS,
                                number,
                                "error",
                                f"{ident[0].lower()}.duplicate_table_id",
                                f"{ident} appears twice in one table (first at line {table_rows[ident]})",
                            )
                        )
                    else:
                        table_rows[ident] = number
                    definitions.setdefault(ident, number)
        else:
            in_table = False

    for prefix, code, label in (
        ("Q", "question.missing_reference", "question"),
        ("A", "assumption.missing_reference", "assumption"),
    ):
        references = collect_references(docs, prefix)
        for ident in sorted(references):
            if ident in definitions:
                continue
            for rel, number in references[ident]:
                findings.append(
                    Finding(
                        rel,
                        number,
                        "error",
                        code,
                        f"{ident} is referenced but has no {label} definition in docs/09 - Open Questions.md",
                    )
                )


# --- wikilinks --------------------------------------------------------------


def build_link_index(docs: Sequence[Doc]) -> tuple[dict[str, Doc], dict[str, list[Doc]]]:
    by_key: dict[str, Doc] = {}
    by_stem: dict[str, list[Doc]] = {}
    for doc in docs:
        # docs-relative path without the .md suffix, e.g. "playtest/README"
        parts = doc.rel.split("/", 1)
        key = parts[1] if len(parts) == 2 else doc.rel
        key = key[:-3] if key.endswith(".md") else key
        by_key[key] = doc
        by_stem.setdefault(doc.path.stem, []).append(doc)
    return by_key, by_stem


def resolve_target(
    target: str, current: Doc, by_key: dict[str, Doc], by_stem: dict[str, list[Doc]]
) -> tuple[Doc | None, str | None]:
    target = target.strip()
    if target.startswith("./"):
        target = target[2:]
    if target.startswith("docs/"):
        target = target[5:]
    if target.endswith(".md"):
        target = target[:-3]
    if not target:
        return current, None
    if "/" in target:
        return by_key.get(target), None
    matches = by_stem.get(target, [])
    if len(matches) == 1:
        return matches[0], None
    if len(matches) > 1:
        return None, "ambiguous"
    return None, None


def check_wikilinks(docs: Sequence[Doc], findings: list[Finding]) -> None:
    by_key, by_stem = build_link_index(docs)
    for doc in docs:
        for number, line in enumerate(code_free_lines(doc.text), start=1):
            for match in WIKILINK_RE.finditer(line):
                inner = match.group(1).split("|", 1)[0]
                target, _, anchor = inner.partition("#")
                anchor = anchor.strip()
                resolved, problem = resolve_target(target, doc, by_key, by_stem)
                if problem == "ambiguous":
                    findings.append(
                        Finding(
                            doc.rel,
                            number,
                            "error",
                            "wikilink.ambiguous",
                            f"wikilink target {target.strip()!r} matches more than one docs file",
                        )
                    )
                    continue
                if resolved is None:
                    findings.append(
                        Finding(
                            doc.rel,
                            number,
                            "error",
                            "wikilink.unresolved",
                            f"wikilink target {target.strip()!r} does not exist under docs/",
                        )
                    )
                    continue
                if anchor and not anchor_exists(anchor, resolved):
                    findings.append(
                        Finding(
                            doc.rel,
                            number,
                            "error",
                            "wikilink.anchor",
                            f"wikilink anchor {anchor!r} does not exist in {resolved.rel}",
                        )
                    )
            remainder = WIKILINK_RE.sub("", line)
            if "[[" in remainder:
                findings.append(
                    Finding(
                        doc.rel,
                        number,
                        "error",
                        "wikilink.unterminated",
                        "wikilink is missing its closing ]] on the same line",
                    )
                )


# --- placeholders -----------------------------------------------------------


def check_placeholders(doc: Doc, findings: list[Finding]) -> None:
    for number, line in enumerate(code_free_lines(doc.text), start=1):
        seen: set[tuple[str, str]] = set()
        for code, pattern in PLACEHOLDERS:
            for match in pattern.finditer(line):
                token = match.group(0)
                if (code, token) in seen:
                    continue
                seen.add((code, token))
                findings.append(
                    Finding(
                        doc.rel,
                        number,
                        "error",
                        code,
                        f"unresolved placeholder {bounded(token, 60)!r}",
                    )
                )


# --- root validation --------------------------------------------------------


def validate_root(root: Path) -> tuple[list[Finding], int]:
    docs, findings = load_docs(root)
    for doc in docs:
        check_frontmatter(doc, findings)
        check_placeholders(doc, findings)
    check_adr_ids(docs, findings)
    check_question_ids(docs, findings)
    check_wikilinks(docs, findings)
    findings.sort(key=Finding.sort_key)
    return findings, len(docs)


# --- output -----------------------------------------------------------------


def emit_text(findings: Sequence[Finding], files: int) -> int:
    errors = [finding for finding in findings if finding.severity == "error"]
    warnings = [finding for finding in findings if finding.severity == "warning"]
    for finding in findings[:MAX_TEXT_FINDINGS]:
        label = "DOCS_ERROR" if finding.severity == "error" else "DOCS_WARN"
        print(
            f"{label} {finding.path}:{finding.line}: {finding.message} [{finding.code}]",
            file=sys.stderr,
        )
    if len(findings) > MAX_TEXT_FINDINGS:
        print(f"DOCS ... {len(findings) - MAX_TEXT_FINDINGS} more findings", file=sys.stderr)
    status = "error" if errors else "ok"
    print(f"DOCS files={files} errors={len(errors)} warnings={len(warnings)} status={status}")
    return 1 if errors else 0


def emit_report(findings: Sequence[Finding], files: int) -> int:
    errors = sum(1 for finding in findings if finding.severity == "error")
    warnings = sum(1 for finding in findings if finding.severity == "warning")
    shown = findings[:MAX_JSON_FINDINGS]
    report = {
        "status": "error" if errors else "ok",
        "files": files,
        "errors": errors,
        "warnings": warnings,
        "schema": SCHEMA,
        "findings": [finding.as_json() for finding in shown],
        "findings_truncated": len(findings) > len(shown),
    }
    emit_json(report)
    return 1 if errors else 0


# --- self-test --------------------------------------------------------------


class SelfTestError(Exception):
    pass


def expect(condition: bool, message: str) -> None:
    if not condition:
        raise SelfTestError(message)


def write_tree(root: Path, files: dict[str, str]) -> Path:
    for relative, text in files.items():
        path = root / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding="utf-8")
    return root


def clean_files() -> dict[str, str]:
    return {
        "docs/00 - Start.md": (
            "---\n"
            "title: Start\n"
            "updated: 2026-12-23\n"
            "---\n"
            "# Start\n"
            "D-001 is the voxel decision. Q-001 and A-001 live in "
            "[[09 - Open Questions#Q-001|the questions]].\n"
            "See [[10 - Decisions]] and [[playtest/README]].\n"
        ),
        "docs/09 - Open Questions.md": (
            "---\n"
            "title: Open Questions\n"
            "updated: 2026-12-23\n"
            "---\n"
            "# 09\n"
            "## Assumptions in force\n"
            "| ID | Assumption |\n"
            "|---|---|\n"
            "| A-001 | Team |\n"
            "## Questions\n"
            "### Q-001 - Team?\n"
            "| ID | Question |\n"
            "|---|---|\n"
            "| Q-002 | Scale? |\n"
        ),
        "docs/10 - Decisions.md": (
            "---\n"
            "title: Decisions\n"
            "updated: 2026-12-23\n"
            "---\n"
            "# 10\n"
            "## D-001 - Voxels\n"
            "Back to [[00 - Start]].\n"
        ),
        "docs/playtest/README.md": (
            "---\n"
            "title: Playtest\n"
            "updated: 2026-12-23\n"
            "---\n"
            "# Playtest\n"
        ),
    }


def has_code(findings: Sequence[Finding], code: str) -> bool:
    return any(finding.code == code for finding in findings)


def run_main_capture(argv: Sequence[str]) -> tuple[int, str, str]:
    stdout = io.StringIO()
    stderr = io.StringIO()
    with redirect_stdout(stdout), redirect_stderr(stderr):
        try:
            code = main(argv)
        except SystemExit as error:  # pragma: no cover - defensive
            code = error.code if isinstance(error.code, int) else 0
    return code, stdout.getvalue(), stderr.getvalue()


def parse_json_line(stdout: str) -> dict[str, Any] | None:
    if stdout.count("\n") != 1 or not stdout.endswith("\n"):
        return None
    try:
        value = json.loads(stdout)
    except json.JSONDecodeError:
        return None
    return value if isinstance(value, dict) else None


def case_clean_tree(tmp: Path) -> None:
    findings, files = validate_root(write_tree(tmp, clean_files()))
    expect(files == 4, f"expected 4 files, got {files}")
    expect(findings == [], f"expected no findings, got {[finding.message for finding in findings]}")


def case_bad_frontmatter(tmp: Path) -> None:
    files = clean_files()
    files["docs/00 - Start.md"] = files["docs/00 - Start.md"].replace("title: Start\n", "")
    findings, _ = validate_root(write_tree(tmp, files))
    expect(has_code(findings, "frontmatter.title_missing"), "missing title was not reported")


def case_unclosed_frontmatter(tmp: Path) -> None:
    files = clean_files()
    files["docs/00 - Start.md"] = "---\ntitle: Start\nupdated: 2026-12-23\n# Start\n"
    findings, _ = validate_root(write_tree(tmp, files))
    expect(has_code(findings, "frontmatter.unclosed"), "unclosed frontmatter was not reported")


def case_bad_date(tmp: Path) -> None:
    files = clean_files()
    files["docs/00 - Start.md"] = files["docs/00 - Start.md"].replace("updated: 2026-12-23", "updated: 2026-13-40")
    findings, _ = validate_root(write_tree(tmp, files))
    expect(has_code(findings, "frontmatter.updated_invalid"), "invalid date was not reported")


def case_duplicate_adr(tmp: Path) -> None:
    files = clean_files()
    files["docs/10 - Decisions.md"] += "\n## D-001 - Again\n"
    findings, _ = validate_root(write_tree(tmp, files))
    expect(has_code(findings, "adr.duplicate_heading"), "duplicate D heading was not reported")


def case_missing_adr_reference(tmp: Path) -> None:
    files = clean_files()
    files["docs/00 - Start.md"] += "\nSee D-999 for details.\n"
    findings, _ = validate_root(write_tree(tmp, files))
    expect(has_code(findings, "adr.missing_reference"), "missing D reference was not reported")


def case_broken_wikilink(tmp: Path) -> None:
    files = clean_files()
    files["docs/00 - Start.md"] += "\nSee [[99 - Missing]].\n"
    findings, _ = validate_root(write_tree(tmp, files))
    expect(has_code(findings, "wikilink.unresolved"), "broken wikilink was not reported")


def case_bad_anchor(tmp: Path) -> None:
    files = clean_files()
    files["docs/00 - Start.md"] += "\nSee [[10 - Decisions#No Such Heading]].\n"
    findings, _ = validate_root(write_tree(tmp, files))
    expect(has_code(findings, "wikilink.anchor"), "missing anchor was not reported")


def case_placeholder(tmp: Path) -> None:
    files = clean_files()
    files["docs/00 - Start.md"] += "\nTODO: finish this.\n"
    findings, _ = validate_root(write_tree(tmp, files))
    expect(has_code(findings, "placeholder.todo"), "TODO placeholder was not reported")


def case_duplicate_question(tmp: Path) -> None:
    files = clean_files()
    files["docs/09 - Open Questions.md"] += "| Q-002 | Duplicated? |\n"
    findings, _ = validate_root(write_tree(tmp, files))
    expect(has_code(findings, "q.duplicate_table_id"), "duplicate Q table row was not reported")


def case_missing_question_reference(tmp: Path) -> None:
    files = clean_files()
    files["docs/00 - Start.md"] += "\nQ-999 has no definition.\n"
    findings, _ = validate_root(write_tree(tmp, files))
    expect(has_code(findings, "question.missing_reference"), "missing Q reference was not reported")


def case_missing_assumption_reference(tmp: Path) -> None:
    files = clean_files()
    files["docs/00 - Start.md"] += "\nA-999 has no definition.\n"
    findings, _ = validate_root(write_tree(tmp, files))
    expect(has_code(findings, "assumption.missing_reference"), "missing A reference was not reported")


def case_json_shape(tmp: Path) -> None:
    root = write_tree(tmp, clean_files())
    code, stdout, stderr = run_main_capture(["--root", str(root), "--json"])
    payload = parse_json_line(stdout)
    expect(code == 0, f"expected exit 0, got {code}")
    expect(stderr == "", f"expected empty stderr, got {stderr!r}")
    expect(payload is not None, f"expected one JSON line, got {stdout!r}")
    assert payload is not None
    expect(
        list(payload) == ["status", "files", "errors", "warnings", "schema", "findings", "findings_truncated"],
        f"unexpected key order: {list(payload)}",
    )
    expect(
        payload
        == {
            "status": "ok",
            "files": 4,
            "errors": 0,
            "warnings": 0,
            "schema": SCHEMA,
            "findings": [],
            "findings_truncated": False,
        },
        f"unexpected payload: {payload}",
    )


def case_strict_args(tmp: Path) -> None:
    for argv in (
        ["--json=1"],
        ["--json", "--json"],
        ["--bogus", "--json"],
        ["--json", "stray"],
        ["--root"],
        ["--root", str(tmp), "--root", str(tmp)],
        ["--self-test", "--json"],
    ):
        code, stdout, stderr = run_main_capture(argv)
        expect(code == 2, f"{argv}: expected exit 2, got {code}")
        if any(arg == "--json" or arg.startswith("--json=") for arg in argv):
            payload = parse_json_line(stdout)
            expect(payload is not None, f"{argv}: expected a JSON error object, got {stdout!r}")
            assert payload is not None
            expect(payload.get("status") == "error", f"{argv}: expected status error")
            expect(payload.get("code") == "invalid_arguments", f"{argv}: expected invalid_arguments")
        else:
            expect(stdout == "", f"{argv}: expected empty stdout, got {stdout!r}")
            expect(stderr != "", f"{argv}: expected a stderr diagnostic")


def case_deterministic_repeat(tmp: Path) -> None:
    files = clean_files()
    files["docs/00 - Start.md"] += "\n[[99 - Missing]] TODO and {{name}}.\n"
    root = write_tree(tmp, files)
    first = run_main_capture(["--root", str(root), "--json"])
    second = run_main_capture(["--root", str(root), "--json"])
    expect(first == second, "two runs produced different output")
    expect(first[0] == 1, f"expected exit 1, got {first[0]}")
    payload = parse_json_line(first[1])
    expect(payload is not None, "expected a JSON report")
    assert payload is not None
    expect(payload["errors"] == 3, f"expected 3 errors, got {payload['errors']}")


def case_unreferenced_adr_is_warning(tmp: Path) -> None:
    files = clean_files()
    files["docs/00 - Start.md"] = files["docs/00 - Start.md"].replace("D-001 is the voxel decision. ", "")
    root = write_tree(tmp, files)
    findings, _ = validate_root(root)
    expect(not [finding for finding in findings if finding.severity == "error"], "expected no errors")
    expect(
        [finding.code for finding in findings] == ["adr.unreferenced"],
        f"expected one adr.unreferenced warning, got {[finding.code for finding in findings]}",
    )
    code, stdout, _ = run_main_capture(["--root", str(root), "--json"])
    payload = parse_json_line(stdout)
    expect(code == 0, f"warnings must not fail the gate, got exit {code}")
    expect(payload is not None and payload["warnings"] == 1, "expected one warning in JSON")


def case_code_is_ignored(tmp: Path) -> None:
    files = clean_files()
    files["docs/00 - Start.md"] += (
        "\n```bash\n[[99 - Missing]] TODO {{name}}\n```\n"
        "Inline `[[98 - Missing]]` and `TODO` are ignored too.\n"
    )
    findings, _ = validate_root(write_tree(tmp, files))
    expect(findings == [], f"code samples produced findings: {[finding.message for finding in findings]}")


def case_text_output(tmp: Path) -> None:
    files = clean_files()
    files["docs/00 - Start.md"] += "\n[[99 - Missing]] TODO.\n"
    root = write_tree(tmp, files)
    code, stdout, stderr = run_main_capture(["--root", str(root)])
    expect(code == 1, f"expected exit 1, got {code}")
    expect(stdout == "DOCS files=4 errors=2 warnings=0 status=error\n", f"unexpected summary: {stdout!r}")
    lines = stderr.splitlines()
    expect(len(lines) == 2, f"expected one line per finding, got {lines}")
    expect(all(line.startswith("DOCS_ERROR ") for line in lines), f"unexpected finding lines: {lines}")


def case_help(tmp: Path) -> None:
    code, stdout, stderr = run_main_capture(["--help"])
    expect(code == 0, f"expected --help to exit 0, got {code}")
    expect(stdout == USAGE + "\n", f"unexpected help output: {stdout!r}")
    expect(stderr == "", f"expected empty stderr, got {stderr!r}")


SELF_TEST_CASES: tuple[tuple[str, Callable[[Path], None]], ...] = (
    ("clean_tree", case_clean_tree),
    ("bad_frontmatter", case_bad_frontmatter),
    ("unclosed_frontmatter", case_unclosed_frontmatter),
    ("bad_date", case_bad_date),
    ("duplicate_adr", case_duplicate_adr),
    ("missing_adr_reference", case_missing_adr_reference),
    ("broken_wikilink", case_broken_wikilink),
    ("bad_anchor", case_bad_anchor),
    ("placeholder", case_placeholder),
    ("duplicate_question", case_duplicate_question),
    ("missing_question_reference", case_missing_question_reference),
    ("missing_assumption_reference", case_missing_assumption_reference),
    ("json_shape", case_json_shape),
    ("strict_args", case_strict_args),
    ("deterministic_repeat", case_deterministic_repeat),
    ("unreferenced_adr_is_warning", case_unreferenced_adr_is_warning),
    ("code_is_ignored", case_code_is_ignored),
    ("text_output", case_text_output),
    ("help", case_help),
)


def self_test() -> int:
    cases = 0
    with tempfile.TemporaryDirectory(prefix="townsmith_docs_") as raw:
        tmp = Path(raw)
        for name, case in SELF_TEST_CASES:
            try:
                case(tmp / name)
            except SelfTestError as error:
                print(f"self-test {name} failed: {error}", file=sys.stderr)
                return 1
            cases += 1
    print(f"DOCS_SELFTEST cases={cases} status=ok")
    return 0


# --- main -------------------------------------------------------------------


def main(argv: Sequence[str] | None = None) -> int:
    arguments = list(sys.argv[1:] if argv is None else argv)
    wanted_json = json_requested(arguments)
    try:
        options = parse_args(arguments)
    except HelpRequested:
        print(USAGE)
        return 0
    except UsageError as error:
        message = bounded(str(error), MAX_ARG_CHARS)
        print(f"check_docs.py: {message}", file=sys.stderr)
        if wanted_json:
            emit_json(error_object("invalid_arguments", message))
        return 2

    if options.self_test:
        return self_test()

    root = options.root if options.root is not None else Path(__file__).resolve().parent.parent
    if not root.is_dir():
        message = f"root is not a directory: {root}"
        if options.json:
            emit_json(error_object("io_error", message))
        else:
            print(f"check_docs.py: {bounded(message, MAX_ARG_CHARS)}", file=sys.stderr)
        return 2

    findings, files = validate_root(root)
    if options.json:
        return emit_report(findings, files)
    return emit_text(findings, files)


if __name__ == "__main__":
    raise SystemExit(main())
