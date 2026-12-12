#!/usr/bin/env python3
"""Generate the tiny synthetic fonts used by the language-pack font smoke.

The fonts are deliberately minimal (a few box glyphs, no kerning, no hinting)
so the committed binaries stay far below the 20 KB test-fixture budget. They
exist only to prove that a `res://` FontFile pack font applies, that missing
glyphs reach the default font, and that a second role loads independently.

Run from the repository root:

    python3 scripts/gen_pack_test_font.py
"""

from __future__ import annotations

from pathlib import Path

from fontTools.fontBuilder import FontBuilder
from fontTools.pens.ttGlyphPen import TTGlyphPen

UPM = 1000
OUTPUT = Path(__file__).resolve().parent.parent / "godot" / "tests" / "fonts"


def box_glyph(x0: int, y0: int, x1: int, y1: int):
    pen = TTGlyphPen(None)
    pen.moveTo((x0, y0))
    pen.lineTo((x0, y1))
    pen.lineTo((x1, y1))
    pen.lineTo((x1, y0))
    pen.closePath()
    return pen.glyph()


def build_font(path: Path, family: str, chars: dict[int, tuple[str, int]]):
    """`chars` maps codepoint -> (glyph name, advance width)."""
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
    path.parent.mkdir(parents=True, exist_ok=True)
    builder.save(str(path))


def main() -> None:
    body_chars = {0x41: ("A", 600)}
    for digit in range(10):
        body_chars[0x30 + digit] = (f"digit{digit}", 520)
    build_font(OUTPUT / "pack_test_body.ttf", "Townsmith Pack Test Body", body_chars)
    build_font(
        OUTPUT / "pack_test_display.ttf",
        "Townsmith Pack Test Display",
        {0x41: ("A", 640), 0x44: ("D", 640)},
    )
    for path in sorted(OUTPUT.glob("pack_test_*.ttf")):
        print(f"{path.relative_to(OUTPUT.parent.parent.parent)} {path.stat().st_size} bytes")


if __name__ == "__main__":
    main()
