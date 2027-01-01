# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Line types: their patterns, where they come from and their dashes."""

from extensions.drafting.drawing import (
    Drawing,
    insert_entity,
    line_entity,
    parse_dxf,
    polyline_entity,
    write_dxf,
)
from extensions.drafting.ids import (
    BLOCK_LINE,
    LAYER_LINE,
    LayerId,
    LineTypeId,
    SOLID_LINE,
)
from extensions.drafting.strokes import (
    Stroke,
    dashed_strokes,
    drawing_strokes,
)
from extensions.sdf.vector import V3, v3
from std.testing import (
    TestSuite,
    assert_almost_equal,
    assert_equal,
    assert_raises,
    assert_true,
)
from units.si import Angle64, DEGREE64

comptime ZERO = LayerId(0)


def test_dashes() raises:
    # Two strokes with a corner. The pattern goes on around it.
    var chain: List[Stroke] = [
        Stroke(v3(0, 0, 0), v3(5, 0, 0), ZERO, 3),
        Stroke(v3(5, 0, 0), v3(5, 5, 0), ZERO, 3),
    ]
    var pattern: List[Float64] = [2.0, -1.0, 0.0, -1.0]
    var out = dashed_strokes(chain, pattern, 1.0)
    # A dash 0 to 2, a dot at 3, a dash 4 to 6 in two parts, a dot at 7
    # and a dash 8 to 10.
    assert_equal(len(out), 6)
    assert_almost_equal(out[0].b.x, 2.0)
    assert_almost_equal(out[1].a.x, 3.0)
    assert_almost_equal(out[1].b.x, 3.0)
    assert_almost_equal(out[2].a.x, 4.0)
    assert_almost_equal(out[3].b.y, 1.0)
    assert_almost_equal(out[4].a.y, 2.0)
    assert_almost_equal(out[5].b.y, 5.0)
    assert_equal(out[5].color, 3)
    assert_equal(len(dashed_strokes(chain, pattern, 2.0)), 3)


def test_patterns_that_do_not_cut() raises:
    var chain: List[Stroke] = [Stroke(v3(0, 0, 0), v3(5, 0, 0), ZERO)]
    var dash: List[Float64] = [2.0]
    assert_equal(len(dashed_strokes(chain, dash, 1.0)), 1)
    var tiny: List[Float64] = [1.0, -1.0]
    assert_equal(len(dashed_strokes(chain, tiny, 1.0e-6)), 1)


def _drawing() raises -> Drawing:
    """Return lines whose dashes come from a layer, a block and a line."""
    var out = Drawing()
    var dashed = out.line_type("Dashed")
    out.line_types[dashed.value].pattern = [1.0, -1.0]
    var hidden = out.layer("Hidden")
    out.layers[hidden.value].line_type = dashed
    out.line_scale = 0.5
    out.add(line_entity(hidden, v3(0, 0, 0), v3(4, 0, 0)))
    var plain = line_entity(hidden, v3(0, 0, 0), v3(4, 0, 0))
    plain.line_type = SOLID_LINE
    out.add(plain^)
    var block = out.block("Part")
    var inner = line_entity(ZERO, v3(0, 0, 0), v3(4, 0, 0))
    inner.line_type = BLOCK_LINE
    out.add_to_block(block, inner^)
    var insert = insert_entity(
        ZERO, block, v3(0, 0, 0), v3(1, 1, 1), Angle64(0, DEGREE64)
    )
    insert.line_type = dashed
    out.add(insert^)
    var wide = line_entity(ZERO, v3(0, 0, 0), v3(4, 0, 0))
    wide.line_type = dashed
    wide.line_scale = 2.0
    out.add(wide^)
    return out^


def test_where_a_line_type_comes_from() raises:
    # Four dashes of the layer, one line, four of the insert and two.
    assert_equal(len(drawing_strokes(_drawing(), 0.1)), 11)


def test_line_types_go_through_a_file() raises:
    var text = write_dxf(_drawing())
    var again = parse_dxf(text)
    assert_equal(len(again.line_types), 4)
    assert_almost_equal(again.line_types[3].pattern[1], -1.0)
    assert_almost_equal(again.line_scale, 0.5)
    assert_almost_equal(again.entities[3].line_scale, 2.0)
    assert_true(again.entities[0].line_type == LAYER_LINE)
    assert_equal(len(drawing_strokes(again, 0.1)), 11)
    assert_equal(write_dxf(again), text)


def test_scales_that_are_not_valid() raises:
    # A scale that is not above zero reads as one.
    var drawing = parse_dxf(
        "0\nSECTION\n2\nHEADER\n9\n$LTSCALE\n40\n0\n0\nENDSEC\n"
        "0\nSECTION\n2\nENTITIES\n0\nPOINT\n8\n0\n48\n0\n10\n0\n"
        "20\n0\n0\nENDSEC\n0\nEOF\n"
    )
    assert_almost_equal(drawing.line_scale, 1.0)
    assert_almost_equal(drawing.entities[0].line_scale, 1.0)
    var line = line_entity(ZERO, v3(0, 0, 0), v3(1, 0, 0))
    line.line_scale = 0.0
    with assert_raises(contains="scale must be above zero"):
        drawing.add(line.copy())
    line.line_scale = 1.0
    line.line_type = LineTypeId(9)
    with assert_raises(contains="names no line type"):
        drawing.add(line^)


def test_polyline_line_type_generation() raises:
    var drawing = Drawing()
    var dashed = drawing.line_type("Dashed")
    drawing.line_types[dashed.value].pattern = [3.0, -1.0]
    var points: List[V3] = [v3(0, 0, 0), v3(5, 0, 0), v3(5, 5, 0)]
    var bulges: List[Float64] = [0.0, 0.0, 0.0]
    var item = polyline_entity(ZERO, points^, bulges^, False)
    item.line_type = dashed
    drawing.add(item^)
    # Each segment starts and ends with a dash, so each is one dash.
    assert_equal(len(drawing_strokes(drawing, 0.1)), 2)
    drawing.entities[0].pline_gen = True
    # The pattern goes on around the corner. A dash that crosses the
    # corner becomes two strokes.
    assert_equal(len(drawing_strokes(drawing, 0.1)), 4)


def test_complex_line_type() raises:
    var drawing = parse_dxf(
        "0\nSECTION\n2\nTABLES\n0\nTABLE\n2\nSTYLE\n"
        "0\nSTYLE\n5\n20\n2\nStandard\n70\n0\n0\nENDTAB\n"
        "0\nTABLE\n2\nLTYPE\n0\nLTYPE\n2\nGas\n70\n0\n3\n\n72\n65\n73\n4\n40\n0.95\n"
        "49\n0.5\n49\n-0.2\n49\n0\n74\n2\n75\n0\n340\n20\n46\n0.1\n50\n180\n"
        "44\n-0.1\n45\n-0.05\n9\nH\n49\n-0.25\n0\nENDTAB\n0\nENDSEC\n"
        "0\nSECTION\n2\nENTITIES\n0\nLINE\n8\n0\n6\nGas\n10\n0\n20\n0\n11\n2\n21\n0\n"
        "0\nENDSEC\n0\nEOF\n"
    )
    assert_equal(drawing.line_types[3].name, "Gas")
    assert_equal(len(drawing.line_types[3].marks), 4)
    assert_equal(drawing.line_types[3].marks[2].kind, 2)
    assert_equal(drawing.line_types[3].marks[2].text, "H")
    assert_equal(drawing.line_types[3].marks[2].style, "Standard")
    assert_almost_equal(drawing.line_types[3].marks[2].scale, 0.1)
    assert_almost_equal(
        drawing.line_types[3].marks[2].rotation, 3.141592653589793
    )
    var written = write_dxf(drawing)
    assert_true("\n9\nH\n" in written)
    assert_true("\n50\n180.0\n" in written)
    var again = parse_dxf(written)
    assert_equal(again.line_types[3].marks[2].text, "H")
    assert_equal(again.line_types[3].marks[2].style, "Standard")
    assert_almost_equal(
        again.line_types[3].marks[2].rotation, 3.141592653589793
    )


def test_celtscale_header() raises:
    var drawing = parse_dxf(
        "0\nSECTION\n2\nHEADER\n9\n$CELTSCALE\n40\n2.5\n0\nENDSEC\n0\nEOF\n"
    )
    assert_almost_equal(drawing.entity_line_scale, 2.5)
    var written = write_dxf(drawing)
    assert_true("\n$CELTSCALE\n40\n2.5\n" in written)
    var again = parse_dxf(written)
    assert_almost_equal(again.entity_line_scale, 2.5)
    assert_almost_equal(Drawing().entity_line_scale, 1.0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
