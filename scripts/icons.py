#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.12"
# dependencies = ["fonttools==4.60.1", "picosvg==0.22.3"]
# ///
import sys
from pathlib import Path

from fontTools.fontBuilder import FontBuilder
from fontTools.pens.areaPen import AreaPen
from fontTools.pens.cu2quPen import Cu2QuPen
from fontTools.pens.reverseContourPen import ReverseContourPen
from fontTools.pens.transformPen import TransformPen
from fontTools.pens.ttGlyphPen import TTGlyphPen
from fontTools.svgLib.path import parse_path
from picosvg.svg import SVG

ROOT = Path(__file__).resolve().parent.parent
EM, FIRST = 2400, 0xF000


class Turns(AreaPen):
    def _endPath(self):
        self._closePath()


def main():
    icons = sorted((ROOT / "app/Resources/Icons").glob("*.svg"))
    names = [p.stem for p in icons]
    glyphs, widths, codes = {".notdef": TTGlyphPen(None).glyph()}, {".notdef": (EM, 0)}, {}
    for i, path in enumerate(icons):
        pen = TTGlyphPen(None)
        by = EM / 24
        flip = TransformPen(Cu2QuPen(pen, max_err=1.5, reverse_direction=False), (by, 0, 0, -by, 0, EM))
        for shape in SVG.parse(str(path)).topicosvg().shapes():
            turns = Turns()
            parse_path(shape.as_path().d, turns)
            parse_path(shape.as_path().d, flip if turns.value >= 0 else ReverseContourPen(flip))
        glyphs[path.stem] = pen.glyph()
        widths[path.stem] = (EM, 0)
        codes[FIRST + i] = path.stem
    font = FontBuilder(EM, isTTF=True)
    font.setupGlyphOrder([".notdef", *names])
    font.setupCharacterMap(codes)
    font.setupGlyf(glyphs)
    table = font.font["glyf"]
    font.setupHorizontalMetrics({n: (EM, getattr(table[n], "xMin", 0) or 0) for n in [".notdef", *names]})
    font.setupHorizontalHeader(ascent=EM, descent=0)
    font.setupNameTable({"familyName": "Eevee Icons", "styleName": "Regular", "licenseDescription": "Lucide, ISC"})
    font.setupOS2(sTypoAscender=EM, sTypoDescender=0, sTypoLineGap=0, usWinAscent=EM, usWinDescent=0, sCapHeight=EM, sxHeight=EM)
    font.setupPost()
    font.font["head"].created = font.font["head"].modified = 3_600_000_000
    font.font.recalcTimestamp = False
    font.save(ROOT / "windows/App/Fonts/Icons.ttf")
    lines = ",\n".join(f'        ["{n}"] = "\\u{FIRST + i:X}"' for i, n in enumerate(names))
    (ROOT / "windows/App/Icons.cs").write_text("namespace Eevee;\n\ninternal static class Icons\n{\n    public static readonly Dictionary<string, string> Of = new()\n    {\n" + lines + ",\n    };\n}\n")
    print(len(names), "icons")


sys.exit(main())
