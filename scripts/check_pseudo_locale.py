#!/usr/bin/env python3
"""Pseudo-localization gate for the three runtime EN/DE locale tables.

Reads the same GDScript tables as ``scripts/check_locale.sh``:

- ``TABLES`` in ``godot/editor_i18n.gd`` (editor)
- ``TABLES`` in ``godot/world_i18n.gd`` (world)
- ``DISPLAY`` in ``godot/content_i18n.gd`` (content)

For every English key it generates a pseudo-localized string:

- placeholders (``{0}``, ``{name}``) stay byte-identical;
- vowels are accented (``a -> á``, ``e -> é``, ``i -> í``, ``o -> ó``,
  ``u -> ú``, ``y -> ý``, upper case too);
- the result is wrapped in the visible marker ``« »`` and padded with ``·``
  to 130% of the English length;
- a pseudo string longer than ``--max-length`` fails unless its key is in the
  explicit ``LONG_ALLOWLIST`` below.

``--rtl`` generates the right-to-left variant used by the RTL layout smoke:
words are reversed and the result is wrapped in bidi controls
(RLI + RLM ... PDI) so missing direction handling is visible. Placeholders
survive byte-identically; in RTL mode their *set* is compared because word
reversal may move them.

It also re-asserts the structural checks a German review depends on: EN/DE
key parity (both directions), no duplicate keys, no empty values, and
placeholder parity. The pseudo locale is not a translation; it is a
structural/layout proxy only.

Usage:
    scripts/check_pseudo_locale.py
    scripts/check_pseudo_locale.py --rtl
    scripts/check_pseudo_locale.py --max-length 140
    scripts/check_pseudo_locale.py --report build/pseudo_locale.json
    scripts/check_pseudo_locale.py --json
    scripts/check_pseudo_locale.py --rtl --json
    scripts/check_pseudo_locale.py --self-test

Success prints one summary line and a JSON report is written only when
``--report PATH`` is passed:

    PSEUDO_LOCALE editor=111 world=211 content=34 long=10 status=ok
    PSEUDO_LOCALE_RTL editor=111 world=211 content=34 long=10 dir=rtl status=ok

``--json`` replaces the stdout summary with one deterministic compact JSON
object (stable keys, no paths or timestamps, bounded findings). Failure and
error states keep the existing non-zero exit codes and emit bounded JSON
objects on stdout.

``status=failed`` exits 1 and prints the issues on stderr. Bad arguments exit
2. ``--self-test`` writes no repository files and checks the generator and the
audit failure paths.
"""

import argparse
import io
import json
import math
import re
import sys
from contextlib import redirect_stderr, redirect_stdout
from dataclasses import dataclass, field
from pathlib import Path
from typing import Dict, Iterable, List, Optional, Sequence, Set, Tuple

ROOT = Path(__file__).resolve().parent.parent

# Same basename-based floors live in scripts/check_locale.sh. This gate does
# not enforce floors; it reuses the file list and reports the current counts.
TABLES: Tuple[Tuple[str, Path, str], ...] = (
    ("editor", ROOT / "godot/editor_i18n.gd", "TABLES"),
    ("world", ROOT / "godot/world_i18n.gd", "TABLES"),
    ("content", ROOT / "godot/content_i18n.gd", "DISPLAY"),
)

DEFAULT_MAX_LENGTH = 120
MARK_START = "«"
MARK_STOP = "»"
FILLER = "·"
PLACEHOLDER_RE = re.compile(r"\{[A-Za-z0-9_]+\}")

# JSON output bounds: findings are capped in count and characters, and error
# objects are capped at 512 characters like the other Townsmith CLI reports.
FINDING_LIMIT = 64
FINDING_CHARS = 256
ERROR_CHARS = 512
ERROR_COUNT_KEYS: Tuple[str, ...] = (
    "parity",
    "missing",
    "placeholder",
    "length",
    "marker",
    "empty",
    "duplicate",
    "parse",
    "allowlist",
    "other",
)

# Bidi controls for the pseudo-RTL variant. RLI opens a right-to-left isolate,
# RLM is the explicit right-to-left mark, and PDI closes the isolate. They are
# zero-width, so the visible marker set is still « ».
BIDI_RLI = "\u2067"
BIDI_PDI = "\u2069"
BIDI_RLM = "\u200f"
RTL_PREFIX = BIDI_RLI + BIDI_RLM
RTL_SUFFIX = BIDI_PDI

# Accents only vowels; placeholders are protected before this table is used.
ACCENTS = str.maketrans(
    {
        "a": "á",
        "e": "é",
        "i": "í",
        "o": "ó",
        "u": "ú",
        "y": "ý",
        "A": "Á",
        "E": "É",
        "I": "Í",
        "O": "Ó",
        "U": "Ú",
        "Y": "Ý",
    }
)

# Deliberately long composite/help lines. These are one-line control cheat
# sheets or summaries with many parameters where the German layout budget
# already expects wrapping. Everything else must stay within --max-length so
# new prose does not silently outgrow the HUD/panels.
LONG_ALLOWLIST: Dict[str, str] = {
    "base.editor.help.tools": "control cheat sheet, one dense line by design",
    "base.ui.content_mismatch.instruction": "full-width fail-closed instruction paragraph that wraps",
    "base.ui.content_mismatch.safety": "full-width fail-closed safety paragraph that wraps",
    "base.ui.hud.structure_valid": "composite structure summary with seven parameters",
    "base.ui.hud.selected": "composite selection summary with five parameters",
    "base.ui.hud.placements": "composite counter row with six counters",
    "base.ui.hud.city": "composite city summary",
    "base.ui.hud.construction": "composite construction summary",
    "base.ui.hud.civic_value": "composite civic summary",
    "base.ui.hud.fire_value": "composite fire risk summary with five parameters",
    "base.ui.modal.saved": "save summary with six counts and a path",
    "base.ui.modal.architect_view": "explanatory hint for the read-only view",
    "base.ui.dashboard.body.civic": "composite civic body line for the dashboard",
    "base.ui.help.tools": "control cheat sheet, one dense line by design",
}


class ParseError(Exception):
    """The table does not match the contract shared with check_locale.sh."""


@dataclass
class TableResult:
    name: str
    file: str
    en: int = 0
    de: int = 0
    long: int = 0
    long_keys: List[str] = field(default_factory=list)
    issues: List[str] = field(default_factory=list)

    @property
    def failed(self) -> bool:
        return bool(self.issues)


def parse_locale(text: str, marker: str, locale: str) -> List[Tuple[str, str]]:
    """Parse one locale block with the same line-oriented contract as the shell gate.

    The parser is intentionally strict: two-tab entries, ``"key": "value",``
    separator, comments/blank lines skipped, and the block closes at a single
    tab + ``},``. Values are kept raw (``\\n`` stays two characters) so the
    Python and awk parsers see exactly the same bytes.
    """
    lines = text.splitlines()
    header = "const %s := {" % marker
    try:
        index = lines.index(header)
    except ValueError:
        raise ParseError("missing const %s := {" % marker)

    index += 1
    locale_header = '\t"%s": {' % locale
    while index < len(lines) and lines[index] != locale_header:
        index += 1
    if index >= len(lines):
        raise ParseError("missing '%s' locale block" % locale)
    index += 1

    rows: List[Tuple[str, str]] = []
    while index < len(lines):
        line = lines[index]
        line_number = index + 1
        if line == "\t},":
            return rows
        if line.lstrip().startswith("#") or not line.strip():
            index += 1
            continue
        if not line.startswith('\t\t"'):
            raise ParseError(
                "unexpected line in locale block (line %d: %s)" % (line_number, line)
            )
        rest = line[3:]
        separator = rest.find('": "')
        if separator < 0:
            raise ParseError(
                "missing key/value separator (line %d: %s)" % (line_number, line)
            )
        key = rest[:separator]
        value = rest[separator + 4 :]
        if value.endswith('",'):
            value = value[:-2]
        elif value.endswith('"'):
            value = value[:-1]
        rows.append((key, value))
        index += 1

    raise ParseError("unterminated '%s' locale block" % locale)


def split_placeholders(text: str) -> List[str]:
    return PLACEHOLDER_RE.findall(text)


def accent_segments(text: str) -> str:
    """Accent vowels outside placeholders, keeping every placeholder intact."""
    pieces: List[str] = []
    last = 0
    for match in PLACEHOLDER_RE.finditer(text):
        pieces.append(text[last : match.start()].translate(ACCENTS))
        pieces.append(match.group(0))
        last = match.end()
    pieces.append(text[last:].translate(ACCENTS))
    return "".join(pieces)


def pseudo(text: str) -> str:
    """Return the deterministic pseudo-localized form of an English string."""
    body = accent_segments(text)
    target = max(len(text) + len(MARK_START) + len(MARK_STOP), math.ceil(len(text) * 1.3))
    pad = target - len(body) - len(MARK_START) - len(MARK_STOP)
    if pad > 0:
        body += FILLER * pad
    return MARK_START + body + MARK_STOP


def _reverse_words(text: str) -> str:
    """Reverse whitespace-separated words without touching placeholders."""
    words = text.split()
    if len(words) < 2:
        return text
    return " ".join(reversed(words))


def pseudo_rtl(text: str) -> str:
    """Return the bidi pseudo-RTL form of an English string.

    Visible text is reversed word by word, accented and padded to the same
    130% target as the LTR generator, then wrapped in ``RLI RLM « ... » PDI``.
    Placeholders stay byte-identical; their order may move with the words.
    """
    body = _reverse_words(accent_segments(text))
    target = max(len(text) + len(MARK_START) + len(MARK_STOP), math.ceil(len(text) * 1.3))
    pad = target - len(body) - len(MARK_START) - len(MARK_STOP)
    if pad > 0:
        body += FILLER * pad
    return RTL_PREFIX + MARK_START + body + MARK_STOP + RTL_SUFFIX


def visible_length(text: str) -> int:
    """Length ignoring the three zero-width bidi controls."""
    return len(text) - text.count(BIDI_RLI) - text.count(BIDI_PDI) - text.count(BIDI_RLM)


def key_set(rows: Iterable[Tuple[str, str]]) -> Set[str]:
    return {key for key, _ in rows}


def value_map(rows: Iterable[Tuple[str, str]]) -> Dict[str, str]:
    return {key: value for key, value in rows}


def audit_table(
    name: str,
    file: Path,
    en_rows: List[Tuple[str, str]],
    de_rows: List[Tuple[str, str]],
    en_parsed: bool,
    de_parsed: bool,
    max_length: int,
    allowlist: Dict[str, str],
    rtl: bool = False,
) -> TableResult:
    result = TableResult(name=name, file=str(file.relative_to(ROOT)))
    result.en = len(en_rows)
    result.de = len(de_rows)

    for locale, rows, parsed in (("en", en_rows, en_parsed), ("de", de_rows, de_parsed)):
        if not parsed:
            continue
        seen: Dict[str, int] = {}
        for key, value in rows:
            seen[key] = seen.get(key, 0) + 1
            if not value.strip():
                result.issues.append("empty value: %s %s" % (locale, key))
        for key in sorted(seen):
            if seen[key] > 1:
                result.issues.append("duplicate key in %s: %s" % (locale, key))

    if en_parsed and de_parsed:
        en_keys = key_set(en_rows)
        de_keys = key_set(de_rows)
        missing_de = sorted(en_keys - de_keys)
        missing_en = sorted(de_keys - en_keys)
        if missing_de or missing_en:
            result.issues.append("EN and DE key sets differ")
            for key in missing_de:
                result.issues.append("  missing in DE: %s" % key)
            for key in missing_en:
                result.issues.append("  missing in EN: %s" % key)

        en_values = value_map(en_rows)
        de_values = value_map(de_rows)
        for key in sorted(en_values):
            if key not in de_values:
                continue
            # Empty values are reported above; do not double-report them.
            if not en_values[key].strip() or not de_values[key].strip():
                continue
            en_placeholders = sorted(set(split_placeholders(en_values[key])))
            de_placeholders = sorted(set(split_placeholders(de_values[key])))
            if en_placeholders != de_placeholders:
                result.issues.append(
                    "placeholder mismatch: %s en=(%s) de=(%s)"
                    % (key, ",".join(en_placeholders), ",".join(de_placeholders))
                )

    if en_parsed:
        generator = pseudo_rtl if rtl else pseudo
        long_keys: Set[str] = set()
        for key, value in en_rows:
            generated = generator(value)
            if rtl:
                marker_ok = generated.startswith(RTL_PREFIX + MARK_START) and generated.endswith(
                    MARK_STOP + RTL_SUFFIX
                )
            else:
                marker_ok = generated.startswith(MARK_START) and generated.endswith(MARK_STOP)
            if not marker_ok:
                result.issues.append("pseudo marker missing: %s" % key)
            en_placeholders = split_placeholders(value)
            pseudo_placeholders = split_placeholders(generated)
            # RTL word reversal may move a placeholder; the set still has to
            # match exactly, and every token has to survive byte-identically.
            placeholders_ok = (
                sorted(set(pseudo_placeholders)) == sorted(set(en_placeholders))
                if rtl
                else pseudo_placeholders == en_placeholders
            )
            if not placeholders_ok:
                result.issues.append(
                    "pseudo placeholder mismatch: %s en=(%s) pseudo=(%s)"
                    % (
                        key,
                        ",".join(en_placeholders),
                        ",".join(pseudo_placeholders),
                    )
                )
            measured = visible_length(generated) if rtl else len(generated)
            if measured > max_length:
                long_keys.add(key)
                if key not in allowlist:
                    result.issues.append(
                        "pseudo too long: %s len=%d max=%d"
                        % (key, measured, max_length)
                    )
        result.long = len(long_keys)
        ordered: List[str] = []
        seen_long: Set[str] = set()
        for key, _ in en_rows:
            if key in long_keys and key not in seen_long:
                seen_long.add(key)
                ordered.append(key)
        result.long_keys = ordered

    return result


def load_tables(
    max_length: int, allowlist: Dict[str, str], rtl: bool = False
) -> Tuple[List[TableResult], List[str]]:
    results: List[TableResult] = []
    all_en_keys: Set[str] = set()
    parsed_any = False

    for name, path, marker in TABLES:
        en_rows: List[Tuple[str, str]] = []
        de_rows: List[Tuple[str, str]] = []
        en_parsed = False
        de_parsed = False

        if not path.is_file():
            result = TableResult(name=name, file=str(path.relative_to(ROOT)))
            result.issues.append("file not found: %s" % path)
            results.append(result)
            continue

        text = path.read_text(encoding="utf-8")
        try:
            en_rows = parse_locale(text, marker, "en")
            en_parsed = True
        except ParseError as error:
            result = TableResult(name=name, file=str(path.relative_to(ROOT)))
            result.issues.append(
                "could not parse the 'en' table in %s: %s" % (path, error)
            )
            results.append(result)
            continue
        try:
            de_rows = parse_locale(text, marker, "de")
            de_parsed = True
        except ParseError as error:
            de_rows = []
            de_parsed = False
            parse_error: Optional[str] = str(error)
        else:
            parse_error = None

        result = audit_table(
            name,
            path,
            en_rows,
            de_rows,
            en_parsed,
            de_parsed,
            max_length,
            allowlist,
            rtl,
        )
        if parse_error is not None:
            result.issues.append(
                "could not parse the 'de' table in %s: %s" % (path, parse_error)
            )
        results.append(result)
        all_en_keys.update(key_set(en_rows))
        parsed_any = True

    unknown = sorted(set(allowlist) - all_en_keys) if parsed_any else []
    issues = [issue for result in results for issue in result.issues]
    if unknown:
        for key in unknown:
            issues.append("allowlist key not found in EN: %s" % key)

    return results, issues


def build_report(
    results: Sequence[TableResult],
    issues: Sequence[str],
    max_length: int,
    rtl: bool = False,
) -> Dict[str, object]:
    counts = {result.name: result.en for result in results}
    counts["long"] = sum(result.long for result in results)
    return {
        "status": "ok" if not issues else "failed",
        "direction": "rtl" if rtl else "ltr",
        "max_length": max_length,
        "marker": MARK_START + MARK_STOP,
        "counts": counts,
        "allowlist": [
            {"key": key, "reason": LONG_ALLOWLIST[key]} for key in sorted(LONG_ALLOWLIST)
        ],
        "long_keys": sorted({key for result in results for key in result.long_keys}),
        "tables": {
            result.name: {
                "file": result.file,
                "en": result.en,
                "de": result.de,
                "long": result.long,
                "status": "failed" if result.failed else "ok",
            }
            for result in results
        },
        "issues": list(issues),
    }


def write_report(path: Path, report: Dict[str, object]) -> None:
    path.write_text(
        json.dumps(report, ensure_ascii=False, indent=2) + "\n", encoding="utf-8"
    )


class UsageError(Exception):
    """Strict CLI usage failure carrying the argparse-style message."""

    def __init__(self, message: str) -> None:
        super().__init__(message)
        self.message = message


class StrictArgumentParser(argparse.ArgumentParser):
    """ArgumentParser that raises instead of exiting so main can format JSON."""

    def error(self, message: str) -> None:
        raise UsageError(message)


class UniqueStoreAction(argparse.Action):
    """Reject a repeated value option while preserving argparse store behavior."""

    def __call__(
        self,
        parser: argparse.ArgumentParser,
        namespace: argparse.Namespace,
        values: object,
        option_string: Optional[str] = None,
    ) -> None:
        marker = "_seen_" + self.dest
        if getattr(namespace, marker, False):
            parser.error("%s may be given only once" % option_string)
        setattr(namespace, marker, True)
        setattr(namespace, self.dest, values)


class UniqueFlagAction(argparse.Action):
    """Reject a repeated presence flag (including duplicate --json)."""

    def __init__(
        self,
        option_strings: Sequence[str],
        dest: str,
        **kwargs: object,
    ) -> None:
        kwargs.pop("nargs", None)
        super().__init__(option_strings, dest, nargs=0, **kwargs)

    def __call__(
        self,
        parser: argparse.ArgumentParser,
        namespace: argparse.Namespace,
        values: object,
        option_string: Optional[str] = None,
    ) -> None:
        marker = "_seen_" + self.dest
        if getattr(namespace, marker, False):
            parser.error("%s may be given only once" % option_string)
        setattr(namespace, marker, True)
        setattr(namespace, self.dest, True)


def _bound_text(text: str, limit: int) -> str:
    if len(text) <= limit:
        return text
    if limit <= 3:
        return text[:limit]
    return text[: limit - 3] + "..."


def _sanitize_json_text(text: str) -> str:
    """Keep JSON messages free of the checkout's absolute root path."""
    root = str(ROOT)
    return text.replace(root + "/", "").replace(root, ".")


def _bounded_json_text(text: str, limit: int) -> str:
    return _bound_text(_sanitize_json_text(text), limit)


def format_compact_json(payload: Dict[str, object]) -> str:
    return json.dumps(payload, ensure_ascii=False, separators=(",", ":"))


def class_issue(issue: str) -> str:
    if issue.startswith("EN and DE key sets differ"):
        return "parity"
    if "missing in DE:" in issue or "missing in EN:" in issue:
        return "missing"
    if "placeholder mismatch" in issue:
        return "placeholder"
    if issue.startswith("pseudo too long:"):
        return "length"
    if issue.startswith("pseudo marker missing:"):
        return "marker"
    if issue.startswith("empty value:"):
        return "empty"
    if issue.startswith("duplicate key"):
        return "duplicate"
    if issue.startswith("could not parse") or issue.startswith("file not found"):
        return "parse"
    if issue.startswith("allowlist key not found"):
        return "allowlist"
    return "other"


def build_json_summary(
    results: Sequence[TableResult],
    issues: Sequence[str],
    max_length: int,
    rtl: bool = False,
) -> Dict[str, object]:
    counts = {result.name: result.en for result in results}
    counts["long"] = sum(result.long for result in results)
    issues_list = [str(issue) for issue in issues]
    error_counts = {key: 0 for key in ERROR_COUNT_KEYS}
    for issue in issues_list:
        error_counts[class_issue(issue)] += 1
    error_counts["total"] = len(issues_list)
    all_long_keys = sorted(
        {key for result in results for key in result.long_keys}
    )
    findings = [
        _bounded_json_text(issue, FINDING_CHARS)
        for issue in issues_list[:FINDING_LIMIT]
    ]
    return {
        "status": "ok" if not issues_list else "failed",
        "direction": "rtl" if rtl else "ltr",
        "max_length": max_length,
        "marker": MARK_START + MARK_STOP,
        "counts": counts,
        "tables": {
            result.name: {
                "file": result.file,
                "en": result.en,
                "de": result.de,
                "long": result.long,
                "status": "failed" if result.failed else "ok",
            }
            for result in results
        },
        "errors": error_counts,
        "allowlist_count": len(LONG_ALLOWLIST),
        "long_keys": all_long_keys[:FINDING_LIMIT],
        "long_keys_truncated": len(all_long_keys) > FINDING_LIMIT,
        "findings": findings,
        "findings_total": len(issues_list),
        "findings_truncated": len(issues_list) > FINDING_LIMIT,
    }


def build_json_error(code: str, message: str) -> Dict[str, object]:
    return {
        "status": "error",
        "code": code,
        "error": _bounded_json_text(message, ERROR_CHARS),
    }


def build_self_test_json(
    status: str, cases: int, findings: Sequence[str]
) -> Dict[str, object]:
    finding_list = [str(finding) for finding in findings]
    return {
        "status": status,
        "check": "self_test",
        "cases": cases,
        "findings": [
            _bounded_json_text(finding, FINDING_CHARS)
            for finding in finding_list[:FINDING_LIMIT]
        ],
        "findings_total": len(finding_list),
        "findings_truncated": len(finding_list) > FINDING_LIMIT,
    }


def format_text_summary(
    results: Sequence[TableResult],
    issues: Sequence[str],
    rtl: bool = False,
) -> str:
    counts = {result.name: result.en for result in results}
    long_count = sum(result.long for result in results)
    prefix = "PSEUDO_LOCALE_RTL" if rtl else "PSEUDO_LOCALE"
    suffix = " dir=rtl" if rtl else ""
    return "%s editor=%d world=%d content=%d long=%d%s status=%s" % (
        prefix,
        counts.get("editor", 0),
        counts.get("world", 0),
        counts.get("content", 0),
        long_count,
        suffix,
        "ok" if not issues else "failed",
    )


def build_parser() -> StrictArgumentParser:
    parser = StrictArgumentParser(
        description="Pseudo-localization gate for the runtime EN/DE locale tables.",
        allow_abbrev=False,
    )
    parser.add_argument(
        "--max-length",
        type=int,
        default=DEFAULT_MAX_LENGTH,
        action=UniqueStoreAction,
        metavar="N",
        help="maximum pseudo-localized string length in characters (default: %d)"
        % DEFAULT_MAX_LENGTH,
    )
    parser.add_argument(
        "--report",
        metavar="PATH",
        action=UniqueStoreAction,
        help="write a deterministic JSON report to PATH",
    )
    parser.add_argument(
        "--rtl",
        action=UniqueFlagAction,
        default=False,
        help="generate the bidi pseudo-RTL variant (reversed words, RLI/RLM/PDI)",
    )
    parser.add_argument(
        "--json",
        action=UniqueFlagAction,
        default=False,
        help="print one deterministic compact JSON summary on stdout",
    )
    parser.add_argument(
        "--self-test",
        action=UniqueFlagAction,
        default=False,
        help="check the generator and audit failure paths without touching the repo",
    )
    return parser


def _wants_json(argv: Sequence[str]) -> bool:
    return any(
        argument == "--json" or argument.startswith("--json=")
        for argument in argv
    )


def _emit_json(payload: Dict[str, object]) -> None:
    print(format_compact_json(payload))


def _usage_failure(
    parser: StrictArgumentParser, message: str, json_mode: bool
) -> int:
    if json_mode:
        _emit_json(build_json_error("pseudo_locale.usage", message))
        print(
            "PSEUDO_LOCALE status=error code=pseudo_locale.usage",
            file=sys.stderr,
        )
        return 2
    parser.print_usage(sys.stderr)
    sys.stderr.write("%s: error: %s\n" % (parser.prog, message))
    return 2


class SelfTestFailure(Exception):
    def __init__(self, case: str, reason: str, cases: int) -> None:
        super().__init__("%s: %s" % (case, reason))
        self.case = case
        self.reason = reason
        self.cases = cases


def _run_self_test_cases() -> int:
    cases = 0

    def check(condition: bool, case: str, reason: str) -> None:
        nonlocal cases
        cases += 1
        if not condition:
            raise SelfTestFailure(case, reason, cases)

    def has_issue(result: TableResult, fragment: str) -> bool:
        return any(fragment in issue for issue in result.issues)

    def invoke(argv: Sequence[str]) -> Tuple[int, str, str]:
        out = io.StringIO()
        err = io.StringIO()
        with redirect_stdout(out), redirect_stderr(err):
            code = main(argv)
        return code, out.getvalue(), err.getvalue()

    # 1. Deterministic accenting and marker wrapping.
    check(pseudo("Undo") == "«Úndó»", "accent", "unexpected pseudo form")
    check(
        pseudo("Language") == "«Lángúágé·»",
        "accent_long",
        "unexpected accented form",
    )

    # 2. Placeholders survive byte-identical and in order.
    source = "Hello {name}, {0} left"
    generated = pseudo(source)
    check("{name}" in generated and "{0}" in generated, "placeholder", "placeholder lost")
    check(
        split_placeholders(generated) == ["{name}", "{0}"],
        "placeholder_order",
        "placeholder order changed",
    )
    check(
        generated.count("{") == 2 and generated.count("}") == 2,
        "placeholder_count",
        "placeholder count changed",
    )

    # 3. Target length is 130% (markers are included; short strings use +2).
    for sample in ("Hi", "No roads", "Place a voxel first", "x" * 200):
        target = max(len(sample) + 2, math.ceil(len(sample) * 1.3))
        check(
            len(pseudo(sample)) == target,
            "length",
            "length mismatch for %r" % sample,
        )

    # 4. Empty values and duplicates fail.
    result = audit_table(
        "fixture",
        ROOT / "fixture.gd",
        [("a", ""), ("dup", "one"), ("dup", "two")],
        [("a", "eins"), ("dup", "eins"), ("dup", "zwei")],
        True,
        True,
        DEFAULT_MAX_LENGTH,
        {},
    )
    check(
        has_issue(result, "empty value: en a"),
        "empty_value",
        "empty value not reported",
    )
    check(
        has_issue(result, "duplicate key in en: dup"),
        "duplicate_key",
        "duplicate key not reported",
    )

    # 5. Missing DE keys and placeholder mismatches fail.
    result = audit_table(
        "fixture",
        ROOT / "fixture.gd",
        [("a", "Hello {0}"), ("b", "Only EN")],
        [("a", "Hallo {1}"), ("c", "Only DE")],
        True,
        True,
        DEFAULT_MAX_LENGTH,
        {},
    )
    check(
        has_issue(result, "  missing in DE: b"),
        "missing_de",
        "missing DE key not reported",
    )
    check(
        has_issue(result, "  missing in EN: c"),
        "missing_en",
        "extra DE key not reported",
    )
    check(
        has_issue(result, "placeholder mismatch: a"),
        "placeholder_mismatch",
        "placeholder mismatch not reported",
    )

    # 6. Over-length strings fail unless explicitly allowlisted.
    long_text = "word " * 30
    result = audit_table(
        "fixture",
        ROOT / "fixture.gd",
        [("known", long_text), ("unknown", long_text)],
        [("known", long_text), ("unknown", long_text)],
        True,
        True,
        40,
        {"known": "fixture"},
    )
    check(
        has_issue(result, "pseudo too long: unknown"),
        "long_rejected",
        "over-length key not reported",
    )
    check(
        not has_issue(result, "pseudo too long: known"),
        "long_allowlisted",
        "allowlisted key still rejected",
    )
    check(result.long == 2, "long_count", "long count wrong")

    # 7. The RTL variant reverses words, keeps bidi controls, and preserves the
    #    placeholder set and the visible length target.
    rtl_text = pseudo_rtl("No roads")
    check(
        rtl_text.startswith(RTL_PREFIX + MARK_START) and rtl_text.endswith(MARK_STOP + RTL_SUFFIX),
        "rtl_marker",
        "RTL bidi markers missing",
    )
    check("róáds Nó" in rtl_text, "rtl_reverse", "RTL word order not reversed")
    rtl_placeholder = pseudo_rtl("Hello {name}, {0} left")
    check(
        sorted(set(split_placeholders(rtl_placeholder)))
        == sorted(set(split_placeholders("Hello {name}, {0} left"))),
        "rtl_placeholder",
        "RTL placeholder set changed",
    )
    sample = "Place a voxel first"
    target = max(len(sample) + 2, math.ceil(len(sample) * 1.3))
    check(
        visible_length(pseudo_rtl(sample)) == target,
        "rtl_length",
        "RTL visible length mismatch",
    )
    result = audit_table(
        "fixture",
        ROOT / "fixture.gd",
        [("a", "Only EN")],
        [("b", "Only DE")],
        True,
        True,
        DEFAULT_MAX_LENGTH,
        {},
        True,
    )
    check(
        has_issue(result, "pseudo marker missing: a") is False,
        "rtl_audit_ok",
        "RTL audit rejected a valid string",
    )

    # 8. JSON success/failure summaries keep stable keys, compact output,
    #    bounded findings, and no checkout paths or timestamps.
    ok_results = [
        TableResult(
            name="editor",
            file="godot/editor_i18n.gd",
            en=2,
            de=2,
            long=1,
            long_keys=["fixture.one"],
        ),
        TableResult(
            name="world",
            file="godot/world_i18n.gd",
            en=3,
            de=3,
            long=0,
        ),
        TableResult(
            name="content",
            file="godot/content_i18n.gd",
            en=1,
            de=1,
            long=0,
        ),
    ]
    ok_summary = build_json_summary(ok_results, [], 120, False)
    check(
        ok_summary["status"] == "ok"
        and ok_summary["direction"] == "ltr"
        and ok_summary["max_length"] == 120
        and ok_summary["counts"]
        == {"editor": 2, "world": 3, "content": 1, "long": 1},
        "json_ok_summary",
        "JSON success summary fields changed",
    )
    check(
        ok_summary["errors"]["total"] == 0
        and ok_summary["findings"] == []
        and ok_summary["findings_truncated"] is False,
        "json_ok_errors",
        "JSON success summary reported errors",
    )
    ok_line = format_compact_json(ok_summary)
    check(
        "\n" not in ok_line
        and ", " not in ok_line
        and ": " not in ok_line
        and ok_line == format_compact_json(build_json_summary(ok_results, [], 120, False)),
        "json_ok_deterministic",
        "JSON success output is not compact/deterministic",
    )

    failure_issues = [
        "EN and DE key sets differ",
        "  missing in DE: fixture.missing_de",
        "  missing in EN: fixture.missing_en",
        "placeholder mismatch: fixture.p key en=({0}) de=({1})",
        "pseudo too long: fixture.long len=999 max=40",
        "could not parse the 'en' table in %s/godot/fixture.gd: bad line"
        % str(ROOT),
        "allowlist key not found in EN: fixture.allowed",
    ] + ["pseudo too long: fixture.bulk%d" % index for index in range(FINDING_LIMIT + 4)]
    fail_summary = build_json_summary(ok_results, failure_issues, 40, True)
    fail_line = format_compact_json(fail_summary)
    fail_errors = fail_summary["errors"]
    check(
        fail_summary["status"] == "failed"
        and fail_summary["direction"] == "rtl"
        and fail_summary["max_length"] == 40
        and isinstance(fail_errors, dict)
        and fail_errors["parity"] == 1
        and fail_errors["missing"] == 2
        and fail_errors["placeholder"] == 1
        and fail_errors["length"] == FINDING_LIMIT + 5
        and fail_errors["parse"] == 1
        and fail_errors["allowlist"] == 1
        and fail_errors["total"] == len(failure_issues),
        "json_failure_errors",
        "JSON failure error counts wrong",
    )
    findings = fail_summary["findings"]
    check(
        isinstance(findings, list)
        and len(findings) == FINDING_LIMIT
        and fail_summary["findings_total"] == len(failure_issues)
        and fail_summary["findings_truncated"] is True
        and all(isinstance(item, str) and len(item) <= FINDING_CHARS for item in findings),
        "json_failure_bounded",
        "JSON failure findings not bounded",
    )
    check(
        str(ROOT) not in fail_line
        and "godot/fixture.gd" in fail_line
        and fail_line == format_compact_json(build_json_summary(ok_results, failure_issues, 40, True)),
        "json_failure_deterministic",
        "JSON failure output leaked root or changed",
    )

    # 9. Bounded JSON error objects are deterministic and capped at 512 chars.
    error_object = build_json_error("pseudo_locale.usage", "x" * 1000)
    check(
        error_object["status"] == "error"
        and error_object["code"] == "pseudo_locale.usage"
        and isinstance(error_object["error"], str)
        and len(error_object["error"]) == ERROR_CHARS
        and error_object["error"].endswith("...")
        and format_compact_json(error_object)
        == format_compact_json(build_json_error("pseudo_locale.usage", "x" * 1000)),
        "json_error_bounded",
        "JSON error object not bounded/deterministic",
    )

    # 10. Text mode markers stay byte-for-byte unchanged.
    check(
        format_text_summary(ok_results, [], False)
        == "PSEUDO_LOCALE editor=2 world=3 content=1 long=1 status=ok",
        "text_summary_ltr",
        "LTR text summary changed",
    )
    check(
        format_text_summary(ok_results, failure_issues, True)
        == "PSEUDO_LOCALE_RTL editor=2 world=3 content=1 long=1 dir=rtl status=failed",
        "text_summary_rtl_failed",
        "RTL failed text summary changed",
    )

    # 11. Strict CLI parsing rejects bad spellings/duplicates with exit 2 and,
    #     when JSON was requested, emits one bounded error object on stdout.
    focused_rejections = (
        ("json_equals", ["--json=1"]),
        ("json_duplicate", ["--json", "--json"]),
        ("json_unknown_flag", ["--json", "--bogus"]),
        ("json_positional", ["--json", "extra"]),
        ("json_bad_max", ["--json", "--max-length", "0"]),
    )
    for case_name, argv in focused_rejections:
        code, out, err = invoke(argv)
        try:
            payload = json.loads(out)
        except json.JSONDecodeError:
            payload = None
        check(
            code == 2
            and isinstance(payload, dict)
            and payload.get("status") == "error"
            and payload.get("code") == "pseudo_locale.usage"
            and isinstance(payload.get("error"), str)
            and len(payload.get("error", "")) <= ERROR_CHARS
            and out.count("\n") == 1
            and "pseudo_locale.usage" in err,
            case_name,
            "strict JSON CLI rejection wrong: code=%r out=%r" % (code, out),
        )
    code, out, err = invoke(["--bogus"])
    check(
        code == 2
        and out == ""
        and "error:" in err
        and "--bogus" in err,
        "strict_text_rejection",
        "text usage error changed",
    )

    print("PSEUDO_SELF_TEST cases=%d status=ok" % cases)
    return cases


def self_test() -> int:
    try:
        _run_self_test_cases()
    except SelfTestFailure as failure:
        print(
            "PSEUDO_SELF_TEST case=%s status=fail reason=%s"
            % (failure.case, failure.reason),
            file=sys.stderr,
        )
        raise SystemExit(1)
    return 0


def main(argv: Optional[Sequence[str]] = None) -> int:
    raw_argv = list(sys.argv[1:] if argv is None else argv)
    json_wanted = _wants_json(raw_argv)
    parser = build_parser()
    try:
        args = parser.parse_args(raw_argv)
    except UsageError as error:
        return _usage_failure(parser, error.message, json_wanted)

    if args.max_length <= 0:
        return _usage_failure(
            parser, "--max-length must be positive", bool(args.json)
        )
    if args.self_test:
        try:
            cases = _run_self_test_cases()
        except SelfTestFailure as failure:
            if args.json:
                _emit_json(
                    build_self_test_json(
                        "failed",
                        failure.cases,
                        [
                            "case=%s reason=%s"
                            % (failure.case, failure.reason)
                        ],
                    )
                )
            else:
                print(
                    "PSEUDO_SELF_TEST case=%s status=fail reason=%s"
                    % (failure.case, failure.reason),
                    file=sys.stderr,
                )
            return 1
        if args.json:
            _emit_json(build_self_test_json("ok", cases, []))
        else:
            print("PSEUDO_SELF_TEST cases=%d status=ok" % cases)
        return 0

    results, issues = load_tables(args.max_length, LONG_ALLOWLIST, args.rtl)
    if args.json:
        if issues:
            prefix = "PSEUDO_LOCALE_RTL" if args.rtl else "PSEUDO_LOCALE"
            print("%s status=failed" % prefix, file=sys.stderr)
        if args.report:
            report_path = Path(args.report)
            try:
                write_report(
                    report_path,
                    build_report(results, issues, args.max_length, args.rtl),
                )
            except OSError as error:
                message = "could not write report: %s" % (
                    error.strerror or "OS error"
                )
                _emit_json(build_json_error("pseudo_locale.report_error", message))
                print(
                    "PSEUDO_LOCALE status=error code=pseudo_locale.report_error",
                    file=sys.stderr,
                )
                return 2
        _emit_json(
            build_json_summary(results, issues, args.max_length, args.rtl)
        )
        return 0 if not issues else 1

    print(format_text_summary(results, issues, args.rtl))

    if issues:
        prefix = "PSEUDO_LOCALE_RTL" if args.rtl else "PSEUDO_LOCALE"
        print("%s status=failed" % prefix, file=sys.stderr)
        for issue in issues:
            print("  " + issue, file=sys.stderr)

    if args.report:
        report_path = Path(args.report)
        try:
            write_report(
                report_path,
                build_report(results, issues, args.max_length, args.rtl),
            )
        except OSError as error:
            print("PSEUDO_LOCALE report error: %s" % error, file=sys.stderr)
            return 2

    return 0 if not issues else 1


if __name__ == "__main__":
    sys.exit(main())
