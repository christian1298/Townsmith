#!/usr/bin/env python3
"""Generate the tiny synthetic fonts used by the language-pack font smoke.

The fonts are deliberately minimal (a few box glyphs, no kerning, no hinting)
so the committed binaries stay far below the 20 KB test-fixture budget. They
exist only to prove that a `res://` FontFile pack font applies, that missing
glyphs reach the default font, and that a second role loads independently.

Run from the repository root:

    python3 scripts/gen_pack_test_font.py
    python3 scripts/gen_pack_test_font.py --json
    python3 scripts/gen_pack_test_font.py --output /tmp/fonts --json

`--json` replaces the size lines with one deterministic compact JSON object:
the output base names, glyph and codepoint counts, codepoint ranges, byte
sizes, and SHA-256 digests. It contains no timestamps and no absolute paths.
Bad arguments exit 2 with a bounded diagnostic on stderr.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import sys
from pathlib import Path
from typing import Any, Sequence

from fontTools.fontBuilder import FontBuilder
from fontTools.pens.ttGlyphPen import TTGlyphPen

UPM = 1000
ROOT = Path(__file__).resolve().parent.parent
OUTPUT = ROOT / "godot" / "tests" / "fonts"
ERROR_CHARS = 512
# fontTools stamps the current time into head.created/modified. A fixed value
# keeps regeneration byte-reproducible, which makes the --json SHA-256 stable.
FIXED_TIMESTAMP = 0


def box_glyph(x0: int, y0: int, x1: int, y1: int):
    pen = TTGlyphPen(None)
    pen.moveTo((x0, y0))
    pen.lineTo((x0, y1))
    pen.lineTo((x1, y1))
    pen.lineTo((x1, y0))
    pen.closePath()
    return pen.glyph()


def build_font(path: Path, family: str, chars: dict[int, tuple[str, int]]) -> tuple[int, list[int]]:
    """`chars` maps codepoint -> (glyph name, advance width).

    Returns the glyph-order length and the sorted cmap codepoints.
    """
    glyph_order = [".notdef", "space"]
    glyphs = {
        ".notdef": box_glyph(50, 0, 450, 700),
        "space": box_glyph(0, 0, 0, 0),
    }
    metrics = {
        ".notdef": (500, 50),
        "space": (250, 0),
    }
    cmap = {0x20: "space"}
    for codepoint, (name, width) in chars.items():
        glyph_order.append(name)
        glyphs[name] = box_glyph(80, 0, width - 80, 620)
        metrics[name] = (width, 80)
        cmap[codepoint] = name

    builder = FontBuilder(UPM, isTTF=True)
    builder.setupGlyphOrder(glyph_order)
    builder.setupCharacterMap(cmap)
    builder.setupGlyf(glyphs)
    builder.setupHorizontalMetrics(metrics)
    builder.setupHorizontalHeader(ascent=800, descent=-200)
    builder.setupNameTable(
        {
            "familyName": family,
            "styleName": "Regular",
            "uniqueFontIdentifier": f"{family} Regular 1.0",
            "fullName": family,
            "psName": family.replace(" ", "") + "-Regular",
            "version": "Version 1.0",
        }
    )
    builder.setupOS2(
        sTypoAscender=800,
        sTypoDescender=-200,
        usWinAscent=800,
        usWinDescent=200,
        sxHeight=500,
        sCapHeight=620,
    )
    builder.setupPost(keepGlyphNames=False)
    builder.font["head"].created = FIXED_TIMESTAMP
    builder.font["head"].modified = FIXED_TIMESTAMP
    path.parent.mkdir(parents=True, exist_ok=True)
    builder.save(str(path))
    return len(glyph_order), sorted(cmap)


def _range_text(start: int, end: int) -> str:
    if start == end:
        return f"U+{start:04X}"
    return f"U+{start:04X}-U+{end:04X}"


def codepoint_ranges(codepoints: Sequence[int]) -> list[str]:
    ordered = sorted(codepoints)
    if not ordered:
        return []
    ranges: list[str] = []
    start = previous = ordered[0]
    for codepoint in ordered[1:]:
        if codepoint == previous + 1:
            previous = codepoint
            continue
        ranges.append(_range_text(start, previous))
        start = previous = codepoint
    ranges.append(_range_text(start, previous))
    return ranges


def generate(output: Path) -> list[dict[str, Any]]:
    body_chars = {0x41: ("A", 600)}
    for digit in range(10):
        body_chars[0x30 + digit] = (f"digit{digit}", 520)
    fonts = (
        ("pack_test_body.ttf", "Townsmith Pack Test Body", body_chars),
        ("pack_test_display.ttf", "Townsmith Pack Test Display", {0x41: ("A", 640), 0x44: ("D", 640)}),
    )
    records: list[dict[str, Any]] = []
    for name, family, chars in fonts:
        path = output / name
        glyphs, codepoints = build_font(path, family, chars)
        data = path.read_bytes()
        records.append(
            {
                "file": path.name,
                "glyphs": glyphs,
                "codepoints": {
                    "count": len(codepoints),
                    "ranges": codepoint_ranges(codepoints),
                },
                "bytes": len(data),
                "sha256": hashlib.sha256(data).hexdigest(),
            }
        )
    return records


def build_report(fonts: Sequence[dict[str, Any]]) -> dict[str, Any]:
    return {
        "status": "ok",
        "fonts": list(fonts),
        "totals": {
            "fonts": len(fonts),
            "glyphs": sum(font["glyphs"] for font in fonts),
            "codepoints": sum(font["codepoints"]["count"] for font in fonts),
            "bytes": sum(font["bytes"] for font in fonts),
        },
    }


def bounded(message: str) -> str:
    """Strip the checkout root and cap a diagnostic at ERROR_CHARS."""
    text = message.replace(str(ROOT) + "/", "").replace(str(ROOT), ".")
    if len(text) <= ERROR_CHARS:
        return text
    return text[: ERROR_CHARS - 3] + "..."


def build_error(code: str, message: str) -> dict[str, Any]:
    return {"status": "error", "code": code, "message": bounded(message)}


def emit_json(payload: dict[str, Any]) -> None:
    print(json.dumps(payload, ensure_ascii=False, separators=(",", ":"), sort_keys=True))


def display_path(path: Path) -> str:
    try:
        return path.relative_to(ROOT).as_posix()
    except ValueError:
        return path.as_posix()


class UsageError(Exception):
    """Strict CLI usage failure carrying the argparse-style message."""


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
        option_string: str | None = None,
    ) -> None:
        marker = "_seen_" + self.dest
        if getattr(namespace, marker, False):
            parser.error(f"{option_string} may be given only once")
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
        option_string: str | None = None,
    ) -> None:
        marker = "_seen_" + self.dest
        if getattr(namespace, marker, False):
            parser.error(f"{option_string} may be given only once")
        setattr(namespace, marker, True)
        setattr(namespace, self.dest, True)


def build_parser() -> StrictArgumentParser:
    parser = StrictArgumentParser(
        description="Generate the synthetic pack font test fixtures.",
        allow_abbrev=False,
    )
    parser.add_argument(
        "--output",
        type=Path,
        action=UniqueStoreAction,
        metavar="DIR",
        help=f"output directory (default: {display_path(OUTPUT)})",
    )
    parser.add_argument(
        "--json",
        action=UniqueFlagAction,
        default=False,
        help="print one deterministic compact JSON summary on stdout",
    )
    return parser


def wants_json(argv: Sequence[str]) -> bool:
    return any(argument == "--json" or argument.startswith("--json=") for argument in argv)


def main(argv: Sequence[str] | None = None) -> int:
    raw_argv = list(sys.argv[1:] if argv is None else argv)
    json_wanted = wants_json(raw_argv)
    parser = build_parser()
    try:
        args = parser.parse_args(raw_argv)
    except UsageError as error:
        message = bounded(str(error))
        if json_wanted:
            emit_json(build_error("invalid_arguments", message))
            print("GEN_PACK_TEST_FONT status=error code=invalid_arguments", file=sys.stderr)
        else:
            parser.print_usage(sys.stderr)
            print(f"{parser.prog}: error: {message}", file=sys.stderr)
        return 2

    output: Path = OUTPUT if args.output is None else args.output
    try:
        fonts = generate(output)
    except OSError as error:
        message = bounded(f"cannot write fonts: {error.strerror or error}")
        if args.json:
            emit_json(build_error("io_error", message))
            print("GEN_PACK_TEST_FONT status=error code=io_error", file=sys.stderr)
        else:
            print(f"GEN_PACK_TEST_FONT_ERROR {message}", file=sys.stderr)
        return 2

    if args.json:
        emit_json(build_report(fonts))
        return 0

    for path in sorted(output.glob("pack_test_*.ttf")):
        print(f"{display_path(path)} {path.stat().st_size} bytes")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
