# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""DXF files with damaged tags, and drawings with nothing in them.

One file has a record of each kind. Each tag in turn is taken away, is
there two times, changes places with the next tag, or gets a value that
is not usual. The reader must return a drawing that is valid, or refuse
the file.
"""

from extensions.drafting.construct import (
    chamfer_lines,
    entity_length,
    grid_array,
    offset_entity,
    polyline_area,
)
from extensions.drafting.crossing import extend_line, trim_line
from extensions.drafting.drawing import (
    Attribute,
    Drawing,
    PatternLine,
    Viewport,
    arc_entity,
    circle_entity,
    hatch_entity,
    insert_entity,
    line_entity,
    mesh_faces,
    parse_dxf,
    plain_text,
    point_entity,
    polyline_entity,
    ray_entity,
    spline_entity,
    text_entity,
    write_dxf,
)
from extensions.drafting.edit import move_placement, placed_entity
from extensions.drafting.extract import extract_rows
from extensions.drafting.ids import LayerId
from extensions.drafting.sheet import clipped_strokes, sheet_strokes
from extensions.drafting.strokes import (
    Placement,
    Stroke,
    dashed_strokes,
    drawing_strokes,
    pattern_strokes,
)
from extensions.drafting.tags import DxfTag, dxf_tags, put_tag
from extensions.drafting.text import drawing_text_strokes, text_strokes
from extensions.sdf.vector import V3, v3
from loaders.font import parse_font
from std.math import pi
from std.testing import (
    TestSuite,
    assert_almost_equal,
    assert_equal,
    assert_raises,
    assert_true,
)
from units.si import Angle64, DEGREE64

comptime ZERO = LayerId(0)


def _lines(text: String) -> String:
    """Return tags that are divided by spaces as lines."""
    return text.replace(" ", "\n") + "\n"


def _source() -> String:
    """Return a file that has a record of each kind."""
    return _lines(
        "0 SECTION 2 HEADER 9 $INSUNITS 70 4 9 $LTSCALE 40 2 0 ENDSEC"
        " 0 SECTION 2 TABLES 0 TABLE 2 LTYPE 0 LTYPE 2 Dash 73 2 49 1 49 -1"
        " 0 LTYPE 2 Continuous 0 ENDTAB 0 TABLE 2 LAYER"
        " 0 LAYER 2 Walls 70 1 62 -3 6 Dash 0 ENDTAB 0 ENDSEC"
        " 0 SECTION 2 BLOCKS 0 BLOCK 2 Part 10 1 20 2 30 3"
        " 0 LINE 8 Walls 10 0 20 0 11 1 21 1"
        " 0 ATTDEF 2 TAG 1 Value 3 Ask 70 2"
        " 0 VIEWPORT 10 1 20 1 40 4 41 2 69 2 0 ENDBLK 0 ENDSEC"
        " 0 SECTION 2 ENTITIES"
        " 0 POINT 8 0 62 5 6 Dash 48 2 10 1 20 2 30 3"
        " 0 RAY 10 0 20 0 11 1 21 0 31 0"
        " 0 CIRCLE 10 0 20 0 40 2 0 ARC 10 0 20 0 40 2 50 0 51 90"
        " 0 ELLIPSE 10 0 20 0 11 2 21 0 40 0.5 41 0 42 3"
        " 0 SPLINE 70 8 71 1 40 0 40 0 40 1 40 1 41 1 41 2 10 0 20 0 30 0"
        " 10 4 20 0 30 1 0 SPLINE 71 3 11 0 21 0 31 0 11 3 21 1 31 0"
        " 0 LWPOLYLINE 38 7 70 1 10 0 20 0 42 1 10 1 20 0 10 1 20 1"
        " 0 POLYLINE 66 1 70 1 0 VERTEX 10 0 20 0 42 0.5 0 VERTEX 10 1 20 0"
        " 0 SEQEND 0 POLYLINE 62 4 70 64 0 VERTEX 70 192 10 0 20 0"
        " 0 VERTEX 70 192 10 1 20 0 0 VERTEX 70 192 10 0 20 1"
        " 0 VERTEX 70 128 71 1 72 2 73 3 0 SEQEND"
        " 0 TEXT 10 0 20 0 40 2 1 Room 41 0.5 50 30"
        " 0 MTEXT 10 0 20 0 40 2 41 9 71 5 3 One 1 Two 11 0 21 1"
        " 0 INSERT 2 Part 66 1 10 0 20 0 41 1 42 1 43 1 50 9"
        " 0 ATTRIB 10 0 20 0 40 1 1 Seven 2 TAG 50 3 0 SEQEND"
        " 0 SOLID 10 0 20 0 11 1 21 0 12 0 22 1 13 1 23 1"
        " 0 3DFACE 10 0 20 0 11 1 21 0 12 1 22 1 13 0 23 1"
        " 0 LEADER 10 0 20 0 30 1 10 1 20 0 30 1"
        " 0 DIMENSION 2 Part 1 Note 0 ACAD_TABLE 2 Part 10 1 20 1"
        " 0 MLINE 73 1 11 0 21 0 31 0 12 1 22 0 13 0 23 1 33 0 74 2 41 0.5"
        " 41 7 11 6 21 0 31 0 13 0 23 1 33 0 74 0"
        " 0 MESH 92 3 10 0 20 0 30 0 10 1 20 0 30 0 10 0 20 1 30 0"
        " 93 4 90 3 90 0 90 1 90 2 94 0"
        " 0 HATCH 10 0 20 0 30 2 2 LINES 70 0 91 2"
        " 92 2 72 1 73 1 93 3 10 0 20 0 42 0.5 10 4 20 0 10 4 20 3 97 0"
        " 92 1 93 4 72 1 10 0 20 0 11 2 21 0"
        " 72 2 10 2 20 1 40 1 50 270 51 90 73 1"
        " 72 3 10 1 20 2 11 1 21 0 40 0.5 50 0 51 180 73 1"
        " 72 4 94 1 73 1 74 0 95 4 96 2 40 0 40 0 40 1 40 1"
        " 10 0 20 2 42 1 10 0 20 0 42 1 97 2 11 0 21 0 11 1 21 1 97 0"
        " 75 0 76 1 52 0 41 1 77 0 78 1 53 0 43 0 44 1 45 0 46 1 79 2"
        " 49 1 49 -1 98 1 10 0 20 0"
        " 0 MULTILEADER 10 7 300 { 41 2 304 Note 12 6 22 7 32 0 42 0.5"
        " 302 { 290 1 291 1 10 5 20 5 30 0 11 1 21 0 31 0 40 2"
        " 304 { 10 0 20 0 30 0 10 2 20 5 30 0 305 } 303 } 301 } 340 7"
        " 0 LIGHT 1 Lamp"
        " 0 VIEWPORT 67 1 10 1 20 1 40 4 41 2 12 0 22 0 16 0 26 0 36 1"
        " 45 9 51 5 69 1"
        " 0 ENDSEC 0 EOF"
    )


def _text(tags: List[DxfTag]) -> String:
    var out = String("")
    for index in range(len(tags)):
        put_tag(out, tags[index].code, tags[index].value)
    return out^


def _is_read(tags: List[DxfTag]) raises -> Bool:
    """Return whether a file is read. Its drawing must then be valid."""
    var drawing: Drawing
    try:
        drawing = parse_dxf(_text(tags))
    except:
        return False
    for index in range(len(drawing.entities)):
        drawing.check(drawing.entities[index])
    for block in range(len(drawing.blocks)):
        for index in range(len(drawing.blocks[block].entities)):
            drawing.check(drawing.blocks[block].entities[index])
    return True


def test_the_whole_file() raises:
    var tags = dxf_tags(_source())
    assert_true(_is_read(tags))
    var drawing = parse_dxf(_source())
    assert_equal(drawing.skipped, 1)
    assert_equal(len(drawing.viewports), 1)
    assert_equal(len(drawing.blocks[0].viewports), 1)
    # What the writer gives reads back as the same text.
    var text = write_dxf(drawing)
    assert_equal(write_dxf(parse_dxf(text)), text)


def test_tags_that_are_not_there() raises:
    var tags = dxf_tags(_source())
    var count = 0
    for at in range(len(tags)):
        var bad = tags.copy()
        _ = bad.pop(at)
        count += 1 if _is_read(bad) else 0
    # Most tags have a default, and some are necessary.
    assert_true(count > len(tags) // 2 and count < len(tags))


def test_tags_that_are_there_two_times() raises:
    var tags = dxf_tags(_source())
    for at in range(len(tags)):
        var bad = tags.copy()
        bad.insert(at, tags[at].copy())
        _ = _is_read(bad)


def test_tags_that_change_places() raises:
    var tags = dxf_tags(_source())
    for at in range(len(tags) - 1):
        var bad = tags.copy()
        bad[at] = tags[at + 1].copy()
        bad[at + 1] = tags[at].copy()
        _ = _is_read(bad)


def test_values_that_are_not_usual() raises:
    var tags = dxf_tags(_source())
    for value in ["0", "-1", "3", "256", "1e300", "x"]:
        for at in range(len(tags)):
            if tags[at].code == 0:
                continue
            var bad = tags.copy()
            bad[at].value = String(value)
            _ = _is_read(bad)


def test_records_that_end_early() raises:
    var tags = dxf_tags(_source())
    for at in range(len(tags)):
        if tags[at].code == 0:
            continue
        # The rest of the record is gone, up to the next record.
        var bad = List[DxfTag]()
        for index in range(at):
            bad.append(tags[index].copy())
        var next = at
        while tags[next].code != 0:
            next += 1
        for index in range(next, len(tags)):
            bad.append(tags[index].copy())
        _ = _is_read(bad)
    # The file ends, so it has no last record.
    var short = List[DxfTag]()
    for at in range(len(tags) - 1):
        short.append(tags[at].copy())
        assert_true(not _is_read(short))


def test_empty_drawings() raises:
    var drawing = Drawing()
    assert_equal(len(drawing_strokes(drawing, 0.1)), 0)
    assert_equal(len(sheet_strokes(drawing, 0.1)), 0)
    assert_equal(len(extract_rows(drawing, ["TAG"], True)), 0)
    drawing.add(line_entity(ZERO, v3(0, 0, 0), v3(1, 0, 0)))
    drawing.viewports.append(Viewport(v3(0, 0, 0), 1.0, 1.0))
    drawing.layers[0].off = True
    # A window on a model that has nothing to draw.
    assert_equal(len(sheet_strokes(drawing, 0.1)), 0)
    assert_equal(len(clipped_strokes(List[Stroke](), v3(0, 0, 0), 1.0, 1.0)), 0)
    var none = drawing.line_type("Empty")
    drawing.entities[0].line_type = none
    var again = parse_dxf(write_dxf(drawing))
    assert_equal(len(again.line_types[none.value].pattern), 0)
    assert_equal(len(parse_dxf("999\nA note\n0\nEOF\n").entities), 0)


def test_empty_entities() raises:
    var empty = polyline_entity(ZERO, List[V3](), List[Float64](), True)
    assert_almost_equal(polyline_area(empty), 0.0)
    assert_equal(
        len(placed_entity(empty, move_placement(v3(1, 0, 0))).points), 0
    )
    var drawing = Drawing()
    drawing.add(empty^)
    assert_equal(len(parse_dxf(write_dxf(drawing)).entities[0].points), 0)
    var one = polyline_entity(ZERO, [v3(0, 0, 0)], [0.0], False)
    assert_almost_equal(entity_length(one), 0.0)
    assert_equal(len(mesh_faces(ZERO, List[V3](), List[Int]())), 0)
    assert_equal(plain_text("a\\S;b"), "ab")
    # A paragraph with no text is written and read.
    var blank = text_entity(ZERO, v3(0, 0, 0), 1.0, Angle64(0, DEGREE64), "")
    blank.anchor.value = 1
    var page = Drawing()
    page.add(blank^)
    assert_equal(parse_dxf(write_dxf(page)).entities[0].text, "")


def test_empty_strokes() raises:
    var chain: List[Stroke] = [Stroke(v3(0, 0, 0), v3(5, 0, 0), ZERO)]
    assert_equal(len(dashed_strokes(chain, List[Float64](), 1.0)), 1)
    assert_equal(len(dashed_strokes(List[Stroke](), [1.0, -1.0], 1.0)), 0)
    var border: List[Stroke] = [
        Stroke(v3(0, 0, 0), v3(4, 0, 0), ZERO),
        Stroke(v3(4, 0, 0), v3(4, 1, 0), ZERO),
        Stroke(v3(4, 1, 0), v3(0, 0.5, 0), ZERO),
        Stroke(v3(0, 0.5, 0), v3(0, 0, 0), ZERO),
    ]
    # The step is larger than the shape, so no line goes through it.
    var wide = PatternLine(
        Angle64(0, DEGREE64), v3(0, 5, 0), v3(0, 9, 0), List[Float64]()
    )
    assert_equal(len(pattern_strokes(wide, border, 0.0)), 0)
    # One line, and one of its gaps is over the shape.
    var gap = PatternLine(
        Angle64(0, DEGREE64), v3(-1, 0.75, 0), v3(0, 9, 0), [0.5, -50.0]
    )
    assert_equal(len(pattern_strokes(gap, border, 0.0)), 0)


def test_lines_that_do_not_meet() raises:
    var line = line_entity(ZERO, v3(0, 0, 0), v3(10, 0, 0))
    var beside = line_entity(ZERO, v3(0, 1, 0), v3(10, 1, 0))
    with assert_raises(contains="does not reach"):
        _ = extend_line(line, beside, v3(9, 0, 0))
    # A cut at the start removes nothing, and a cut before the pick
    # leaves the first part only.
    var first = line_entity(ZERO, v3(0, -1, 0), v3(0, 1, 0))
    with assert_raises(contains="does not cut"):
        _ = trim_line(line, first, v3(9, 0, 0))
    var middle = line_entity(ZERO, v3(5, -1, 0), v3(5, 1, 0))
    var left = trim_line(line, middle, v3(9, 0, 0))
    assert_equal(len(left), 1)
    assert_almost_equal(left[0].points[1].x, 5.0)


def test_drawings_with_no_layers() raises:
    var drawing = Drawing()
    drawing.layers.clear()
    drawing.line_types.clear()
    assert_equal(drawing.layer("A").value, 0)
    assert_equal(drawing.line_type("B").value, 0)


def test_values_at_their_limits() raises:
    var drawing = Drawing()
    var line = line_entity(ZERO, v3(0, 0, 0), v3(1, 0, 0))
    line.color = -1
    with assert_raises(contains="from 0 to 256"):
        drawing.add(line.copy())
    line.color = 1
    line.line_scale = Float64.max_finite * 2.0
    with assert_raises(contains="scale must be above zero"):
        drawing.add(line^)
    # A ray that goes straight up has a direction.
    var up = ray_entity(ZERO, v3(1, 0, 0), v3(0, 0, 1), False)
    var moved = placed_entity(up, move_placement(v3(1, 0, 0)))
    assert_almost_equal(moved.points[0].x, 2.0)
    assert_almost_equal(moved.points[1].x, 0.0)
    assert_almost_equal(moved.points[1].z, 1.0)
    with assert_raises(contains="one factor"):
        _ = placed_entity(up, Placement(0, 0, 0, 0, 0, 0, 0, 0))
    # A code for a character needs its plus sign.
    assert_equal(plain_text("a\\U-00e9;b"), "ab")
    assert_equal(plain_text("a\\Nb\\Xc"), "abc")
    with assert_raises(contains="outside a block"):
        _ = parse_dxf(_lines("0 SECTION 2 BLOCKS 0 VIEWPORT 40 1 41 1 0 EOF"))
    with assert_raises(contains="needs an EOF"):
        _ = parse_dxf("999\nA note\n")
    assert_equal(len(parse_dxf("\t0\nEOF\n").entities), 0)


def test_measures_and_corners_at_their_limits() raises:
    var arc = arc_entity(
        ZERO, v3(0, 0, 0), 2.0, Angle64(0, DEGREE64), Angle64(90, DEGREE64)
    )
    assert_almost_equal(offset_entity(arc, 1.0).radius, 3.0)
    var a = line_entity(ZERO, v3(0, 0, 0), v3(9, 0, 0))
    var b = line_entity(ZERO, v3(0, 0, 0), v3(0, 9, 0))
    with assert_raises(contains="distance must not"):
        _ = chamfer_lines(a, b, 1.0, -1.0)
    assert_equal(len(chamfer_lines(a, b, 0.0, 1.0)), 3)
    with assert_raises(contains="one copy"):
        _ = grid_array(a, 1, 0, v3(1, 0, 0), v3(0, 1, 0))
    # The bulge of the last vertex of a closed polyline is used.
    var round = polyline_entity(
        ZERO, [v3(0, 0, 0), v3(2, 0, 0)], [1.0, 1.0], True
    )
    assert_almost_equal(polyline_area(round), pi)
    # The far side of a ring comes after its near side, and the pick
    # chooses the end that moves.
    var ring = circle_entity(ZERO, v3(-5, 0, 0), 2.0)
    assert_almost_equal(extend_line(a, ring, v3(0, 0, 0)).points[0].x, -3.0)
    var other = circle_entity(ZERO, v3(20, 0, 0), 2.0)
    assert_almost_equal(extend_line(a, other, v3(9, 0, 0)).points[1].x, 18.0)


def test_rows_of_two_blocks() raises:
    var drawing = Drawing()
    for name in ["One", "Two"]:
        var block = drawing.block(String(name))
        var insert = insert_entity(
            ZERO, block, v3(0, 0, 0), v3(1, 1, 1), Angle64(0, DEGREE64)
        )
        insert.attributes.append(
            Attribute("TAG", "7", v3(0, 0, 0), 1.0, Angle64(0, DEGREE64))
        )
        drawing.add(insert^)
    assert_equal(len(extract_rows(drawing, ["TAG"], False)), 2)


def test_strokes_at_their_limits() raises:
    # A pattern on a point and on a hatch cuts nothing.
    var drawing = Drawing()
    var dash = drawing.line_type("Dash")
    drawing.line_types[dash.value].pattern = [0.1, -0.1]
    var point = point_entity(ZERO, v3(0, 0, 0))
    point.line_type = dash
    drawing.add(point^)
    var hatch = hatch_entity(
        ZERO,
        "X",
        True,
        [v3(0, 0, 0), v3(1, 0, 0), v3(0, 1, 0)],
        [0.0, 0.0, 0.0],
        [3],
    )
    hatch.line_type = dash
    drawing.add(hatch^)
    assert_true(len(drawing_strokes(drawing, 0.1)) > 4)
    # A pattern so small that its size is zero after its scale.
    var chain: List[Stroke] = [Stroke(v3(0, 0, 0), v3(5, 0, 0), ZERO)]
    assert_equal(len(dashed_strokes(chain, [1.0e-300, -1.0e-300], 1.0e-300)), 1)
    # A curve that would need more cuts than the limit.
    var curve = spline_entity(
        ZERO,
        2,
        [0.0, 0.0, 0.0, 1.0, 1.0, 1.0],
        [v3(0, 0, 0), v3(1.0e9, 1.0e9, 0), v3(2.0e9, 0, 0)],
        List[Float64](),
        False,
    )
    var long = Drawing()
    long.add(curve^)
    assert_equal(len(drawing_strokes(long, 1.0e-6)), 4096)


def test_text_with_nothing_in_it() raises:
    var font = parse_font(
        '{"resolution": 10, "boundingBox": {"yMin": 0, "yMax": 10},'
        ' "underlineThickness": 1, "glyphs": {"H": {"ha": 5,'
        ' "o": "m 0 0 l 4 0 l 4 10"}}}'
    )
    assert_equal(len(drawing_text_strokes(Drawing(), font)), 0)
    var turn = Angle64(0, DEGREE64)
    var text = text_entity(ZERO, v3(0, 0, 0), 1.0, turn, "")
    assert_equal(len(text_strokes(text, font)), 0)
    text.text = "H\n\nH"
    text.wrap = 3.0
    assert_equal(len(text_strokes(text, font)), 6)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
