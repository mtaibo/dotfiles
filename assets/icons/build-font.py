"""Turns line.json (24-grid line icons) into a font, so text colours and sizes them.

build-font.py line.json FAMILY FIRST_CODEPOINT out.otf
"""
import json
import sys

import pathops
from fontTools.fontBuilder import FontBuilder
from fontTools.pens.t2CharStringPen import T2CharStringPen
from fontTools.pens.transformPen import TransformPen
from fontTools.svgLib.path import parse_path
from picosvg.svg import SVG

source, family, first, out = sys.argv[1:]
icons = json.load(open(source))
names = sorted(icons)

UPM = 1000
SIZE = 1375  # an icon is a bit larger than the text beside it...
MIDDLE = 364  # ...and centred on its capitals (half of Inter's cap height)
scale = SIZE / 24
place = (scale, 0, 0, -scale, 0, MIDDLE + SIZE / 2)


def outline(body):
    svg = (
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><g fill="none" stroke="black"'
        ' stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round">'
        + body.replace("currentColor", "black")
        + "</g></svg>"
    )
    whole = pathops.Path()
    for shape in SVG.fromstring(svg).topicosvg().shapes():
        path = pathops.Path()
        parse_path(shape.as_path().d, path.getPen())
        whole = pathops.op(whole, path, pathops.PathOp.UNION)
    return whole


glyphs = {".notdef": T2CharStringPen(SIZE, None).getCharString()}
for name in names:
    pen = T2CharStringPen(SIZE, None)
    outline(icons[name]).draw(TransformPen(pen, place))
    glyphs[name] = pen.getCharString()

order = [".notdef", *names]
style = "Regular"
font = FontBuilder(UPM, isTTF=False)
font.setupGlyphOrder(order)
font.setupCharacterMap({int(first, 16) + i: name for i, name in enumerate(names)})
font.setupCFF(family.replace(" ", ""), {"FullName": family}, glyphs, {})
font.setupHorizontalMetrics({name: (SIZE, 0) for name in order})
# Inter's own line, so an icon never makes its line taller.
font.setupHorizontalHeader(ascent=969, descent=-242)
font.setupNameTable({"familyName": family, "styleName": style})
font.setupOS2(sTypoAscender=969, sTypoDescender=-242, sTypoLineGap=0, usWinAscent=969, usWinDescent=242)
font.setupPost()
font.save(out)
