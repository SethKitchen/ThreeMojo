# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Sheets, their viewports, and layers that are not drawn."""

from extensions.drafting.drawing import (
    Drawing,
    Viewport,
    insert_entity,
    line_entity,
    parse_dxf,
    text_entity,
    write_dxf,
)
from extensions.drafting.ids import BlockId, LayerId
from extensions.drafting.sheet import (
    block_sheet_strokes,
    clipped_polygon,
    clipped_strokes,
    sheet_strokes,
    viewport_placement,
)
from extensions.drafting.strokes import Stroke, drawing_strokes
from extensions.drafting.text import drawing_text_strokes
from extensions.sdf.vector import V3, distance, v3
from loaders.font import parse_font
from std.testing import (
    TestSuite,
    assert_almost_equal,
    assert_equal,
    assert_raises,
    assert_true,
)
from units.si import Angle64, DEGREE64

comptime ZERO = LayerId(0)


def _at(p: V3, x: Float64, y: Float64) raises:
    assert_true(
        distance(p, v3(x, y, 0)) < 1.0e-9, String("(", p.x, ", ", p.y, ")")
    )


def _view() raises -> Viewport:
    """Return a window 4 by 2 on the sheet that shows a height of 20."""
    var out = Viewport(v3(10, 5, 0), 4.0, 2.0)
    out.target = v3(100, 50, 0)
    out.middle = v3(3, 0, 0)
    out.view_height = 20.0
    return out^


def test_placement() raises:
    var view = _view()
    # The scale is a tenth. The center shows (103, 50).
    var place = viewport_placement(view)
    _at(place.apply(v3(103, 50, 0)), 10, 5)
    _at(place.apply(v3(113, 60, 0)), 11, 6)
    # The view turns a quarter turn, so x of the model goes up.
    view.twist = Angle64(90, DEGREE64)
    place = viewport_placement(view)
    _at(place.apply(v3(100, 47, 0)), 10, 5)
    _at(place.apply(v3(110, 47, 0)), 10, 6)


def test_placement_refusals() raises:
    var view = _view()
    view.view_height = 0.0
    with assert_raises(contains="must have a height"):
        _ = viewport_placement(view)
    for direction in [v3(1, 0, 1), v3(0, 1, 1), v3(0, 0, -1)]:
        view.direction = direction
        with assert_raises(contains="look from above"):
            _ = viewport_placement(view)
    with assert_raises(contains="a width and a height"):
        _ = Viewport(v3(0, 0, 0), 0.0, 1.0)
    with assert_raises(contains="a width and a height"):
        _ = Viewport(v3(0, 0, 0), 1.0, -1.0)


def test_clip() raises:
    var strokes: List[Stroke] = [
        Stroke(v3(-5, 0, 0), v3(5, 0, 0), ZERO, 3),
        Stroke(v3(0, 5, 0), v3(0, -5, 0), ZERO),
        Stroke(v3(-1, 0.5, 0), v3(1, 0.5, 0), ZERO),
        # Outside: past each side, and past a corner.
        Stroke(v3(-5, 0, 0), v3(-3, 0, 0), ZERO),
        Stroke(v3(3, 0, 0), v3(5, 0, 0), ZERO),
        Stroke(v3(-1, 2, 0), v3(1, 2, 0), ZERO),
        Stroke(v3(-1, -2, 0), v3(1, -2, 0), ZERO),
        Stroke(v3(1.5, 3, 0), v3(4, 0, 0), ZERO),
        # A dot inside.
        Stroke(v3(1, 1, 0), v3(1, 1, 0), ZERO),
    ]
    var out = clipped_strokes(strokes, v3(0, 0, 0), 4.0, 2.0)
    assert_equal(len(out), 4)
    _at(out[0].a, -2, 0)
    _at(out[0].b, 2, 0)
    assert_equal(out[0].color, 3)
    _at(out[1].a, 0, 1)
    _at(out[1].b, 0, -1)
    _at(out[2].b, 1, 0.5)
    _at(out[3].a, 1, 1)


def _drawing() raises -> Drawing:
    """Return a model line, a border, and a second sheet in a block."""
    var out = Drawing()
    out.add(line_entity(ZERO, v3(0, 50, 0), v3(200, 50, 0)))
    out.add_to_paper(line_entity(ZERO, v3(0, 0, 0), v3(12, 0, 0)))
    var whole = Viewport(v3(6, 4, 0), 12.0, 8.0)
    whole.whole = True
    out.viewports.append(whole^)
    out.viewports.append(_view())
    var side = _view()
    side.direction = v3(1, 0, 0)
    out.viewports.append(side^)
    var sheet = out.block("*Paper_Space0")
    out.blocks[sheet.value].viewports.append(_view())
    return out^


def _check(drawing: Drawing) raises:
    var strokes = sheet_strokes(drawing, 0.01)
    assert_equal(len(strokes), 2)
    _at(strokes[0].b, 12, 0)
    _at(strokes[1].a, 8, 5)
    _at(strokes[1].b, 12, 5)
    var other = block_sheet_strokes(drawing, BlockId(0), 0.01)
    assert_equal(len(other), 1)
    _at(other[0].a, 8, 5)


def test_sheets() raises:
    var drawing = _drawing()
    _check(drawing)
    var text = write_dxf(drawing)
    var again = parse_dxf(text)
    assert_equal(again.skipped, 0)
    _check(again)
    assert_equal(write_dxf(again), text)
    with assert_raises(contains="names no block"):
        _ = block_sheet_strokes(drawing, BlockId(4), 0.01)
    # A window with no direction of its own looks from above.
    var short = parse_dxf(
        "0\nSECTION\n2\nENTITIES\n0\nVIEWPORT\n10\n0\n40\n4\n41\n2\n"
        "0\nENDSEC\n0\nEOF\n"
    )
    assert_almost_equal(short.viewports[0].direction.z, 1.0)
    assert_almost_equal(short.viewports[0].view_height, 2.0)


def test_layers_that_are_not_drawn() raises:
    var drawing = Drawing()
    var off = drawing.layer("Off")
    var frozen = drawing.layer("Frozen")
    drawing.layers[off.value].off = True
    drawing.layers[off.value].color = 3
    drawing.layers[frozen.value].frozen = True
    var block = drawing.block("Part")
    var turn = Angle64(0, DEGREE64)
    drawing.add_to_block(block, line_entity(ZERO, v3(0, 0, 0), v3(1, 0, 0)))
    drawing.add_to_block(block, line_entity(off, v3(0, 0, 0), v3(1, 0, 0)))
    for layer in [ZERO, off, frozen]:
        drawing.add(line_entity(layer, v3(0, 0, 0), v3(1, 0, 0)))
        drawing.add(text_entity(layer, v3(0, 0, 0), 1.0, turn, "H"))
        drawing.add(insert_entity(layer, block, v3(0, 0, 0), v3(1, 1, 1), turn))
    var font = parse_font(
        '{"resolution": 10, "boundingBox": {"yMin": 0, "yMax": 10},'
        ' "underlineThickness": 1, "glyphs": {"H": {"ha": 5,'
        ' "o": "m 0 0 l 4 0 l 4 10"}}}'
    )
    var again = parse_dxf(write_dxf(drawing))
    assert_equal(again.layers[off.value].color, 3)
    # One line, and one line of each insert that is not frozen.
    assert_equal(len(drawing_strokes(drawing, 0.1)), 3)
    assert_equal(len(drawing_strokes(again, 0.1)), 3)
    # One text of three strokes.
    assert_equal(len(drawing_text_strokes(again, font)), 3)


def test_viewport_clip() raises:
    var polygon: List[V3] = [v3(0, 0, 0), v3(4, 0, 0), v3(0, 4, 0)]
    var strokes: List[Stroke] = [
        Stroke(v3(-1, 1, 0), v3(5, 1, 0), ZERO),
        Stroke(v3(3, 3, 0), v3(5, 5, 0), ZERO),
    ]
    var cut = clipped_polygon(strokes, polygon)
    assert_equal(len(cut), 1)
    _at(cut[0].a, 0, 1)
    _at(cut[0].b, 3, 1)
    var drawing = parse_dxf(
        "0\nSECTION\n2\nENTITIES\n"
        "0\nLINE\n8\n0\n10\n0\n20\n0\n11\n10\n21\n0\n"
        "0\nLWPOLYLINE\n5\nA1\n8\n0\n67\n1\n90\n3\n70\n1\n"
        "10\n0\n20\n0\n10\n4\n20\n0\n10\n0\n20\n4\n"
        "0\nVIEWPORT\n10\n5\n20\n5\n40\n10\n41\n10\n69\n1\n"
        "0\nVIEWPORT\n10\n5\n20\n5\n40\n10\n41\n10\n69\n2\n"
        "12\n5\n22\n0\n16\n0\n26\n0\n36\n1\n17\n5\n27\n0\n45\n10\n"
        "340\nA1\n0\nENDSEC\n0\nEOF\n"
    )
    assert_equal(len(drawing.viewports[1].clip), 3)
    var shown = sheet_strokes(drawing, 0.01)
    assert_true(len(shown) >= 1)
    var again = parse_dxf(write_dxf(drawing))
    assert_equal(len(again.viewports[1].clip), 3)


def test_viewport_frozen_layers() raises:
    var drawing = parse_dxf(
        "0\nSECTION\n2\nTABLES\n0\nTABLE\n2\nLAYER\n"
        "0\nLAYER\n5\n10\n2\n0\n70\n0\n62\n7\n6\nContinuous\n"
        "0\nLAYER\n5\n11\n2\nHidden\n70\n0\n62\n7\n6\nContinuous\n"
        "0\nENDTAB\n0\nENDSEC\n0\nSECTION\n2\nENTITIES\n"
        "0\nLINE\n8\n0\n10\n0\n20\n0\n11\n10\n21\n0\n"
        "0\nLINE\n8\nHidden\n10\n0\n20\n5\n11\n10\n21\n5\n"
        "0\nENDSEC\n0\nSECTION\n2\nENTITIES\n"
        "0\nVIEWPORT\n10\n5\n20\n5\n40\n10\n41\n10\n69\n1\n"
        "0\nVIEWPORT\n10\n5\n20\n5\n40\n10\n41\n10\n69\n2\n"
        "12\n5\n22\n2.5\n16\n0\n26\n0\n36\n1\n17\n5\n27\n2.5\n45\n10\n"
        "331\n11\n0\nENDSEC\n0\nEOF\n"
    )
    assert_equal(len(drawing.viewports), 2)
    assert_equal(len(drawing.viewports[1].frozen), 1)
    assert_equal(
        drawing.layers[drawing.viewports[1].frozen[0].value].name, "Hidden"
    )
    var strokes = sheet_strokes(drawing, 0.01)
    assert_equal(len(strokes), 1)
    var again = parse_dxf(write_dxf(drawing))
    assert_equal(len(again.viewports[1].frozen), 1)
    assert_equal(len(sheet_strokes(again, 0.01)), 1)


def test_sheet_edge_cases() raises:
    var empty = List[Stroke]()
    assert_equal(len(clipped_strokes(empty, v3(0, 0, 0), 10, 10)), 0)
    var tri: List[V3] = [v3(0, 0, 0), v3(10, 0, 0), v3(0, 10, 0)]
    var short_poly: List[V3] = [v3(0, 0, 0), v3(1, 0, 0)]
    var line_list: List[Stroke] = [
        Stroke(v3(-2, 0, 0), v3(5, 0, 0), LayerId(0)),
        Stroke(v3(0, 0, 0), v3(10, 0, 0), LayerId(0)),
        Stroke(v3(2, -1, 0), v3(2, 1, 0), LayerId(0)),
        Stroke(v3(5, 5, 0), v3(6, 6, 0), LayerId(0)),
        Stroke(v3(1, 1, 0), v3(2, 1, 0), LayerId(0)),
        Stroke(v3(2, 2, 0), v3(2, 2, 0), LayerId(0)),
        Stroke(v3(2, 5, 0), v3(2, 12, 0), LayerId(0)),
        Stroke(v3(-5, 2, 0), v3(-1, 2, 0), LayerId(0)),
        Stroke(v3(1, -5, 0), v3(1, -1, 0), LayerId(0)),
        Stroke(v3(-1, 10, 0), v3(1, 10, 0), LayerId(0)),
    ]
    assert_equal(len(clipped_polygon(line_list, short_poly)), 0)
    assert_equal(len(clipped_polygon(empty, tri)), 0)
    _ = clipped_polygon(line_list, tri)
    _ = clipped_polygon(line_list, tri, True)

    var d = Drawing()
    assert_equal(len(sheet_strokes(d, 0.01)), 0)
    var vp = Viewport(v3(5, 5, 0), 10, 10)
    vp.view_height = 10
    vp.direction = v3(0, 0, 1)
    d.viewports.append(vp^)
    assert_equal(len(sheet_strokes(d, 0.01)), 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
