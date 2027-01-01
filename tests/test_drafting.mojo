# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""The DXF tag reader, the drawing and its DXF reader and writer."""

from extensions.drafting.drawing import (
    Drawing,
    Entity,
    arc_entity,
    circle_entity,
    ellipse_entity,
    clip_outline,
    hatch_entity,
    insert_entity,
    line_entity,
    mesh_faces,
    multiline_entities,
    helix_polyline,
    leader_arrow,
    parse_dxf,
    paragraph_color,
    paragraph_font,
    paragraph_height,
    paragraph_letters,
    plain_text,
    point_entity,
    polygon_faces,
    polyline_entity,
    read_dxf,
    spline_entity,
    text_entity,
    write_dxf,
)
from extensions.drafting.ids import (
    ARC_ENTITY,
    BlockId,
    CENTIMETER_UNIT,
    CIRCLE_ENTITY,
    DrawingUnit,
    ELLIPSE_ENTITY,
    HATCH_ENTITY,
    EntityKind,
    FOOT_UNIT,
    INCH_UNIT,
    INSERT_ENTITY,
    LINE_ENTITY,
    LayerId,
    METER_UNIT,
    MILLIMETER_UNIT,
    POINT_ENTITY,
    POLYLINE_ENTITY,
    SPLINE_ENTITY,
    TEXT_ENTITY,
    TextStyleId,
    UNITLESS,
    require_block,
    require_drawing_unit,
    require_entity_kind,
    require_layer,
    require_text_style,
    unit_code,
    unit_from_code,
)
from extensions.drafting.tags import (
    DxfTag,
    dxf_tags,
    put_number,
    put_tag,
    tag_integer,
    tag_number,
)
from extensions.sdf.vector import V3, v3
from std.pathlib import Path
from std.testing import (
    TestSuite,
    assert_almost_equal,
    assert_equal,
    assert_false,
    assert_raises,
    assert_true,
)
from tests.test_scratch import TestScratch, temporary_path
from std.math import pi, sqrt
from units.si import Angle64, DEGREE64, RADIAN

comptime FIXTURE = """999
a comment before the first record
0
SECTION
2
HEADER
9
$ACADVER
1
AC1009
0
ENDSEC
0
SECTION
2
TABLES
0
TABLE
2
LTYPE
0
LAYER
2
NotALayer
0
ENDTAB
0
TABLE
2
LAYER
0
LAYER
2
Walls
62
1
0
LAYER
2
Doors
0
ENDTAB
0
ENDSEC
0
SECTION
2
BLOCKS
0
BLOCK
2
Door
10
1
20
2
0
LINE
8
Doors
11
3
0
POLYLINE
0
VERTEX
10
1
0
VERTEX
10
2
0
ENDBLK
0
ENDSEC
0
SECTION
2
ENTITIES
0
POINT
8
walls
10
1.5
20
2.5
30
3.5
0
LINE
8
Walls
10
0
20
0
11
4
21
3
0
CIRCLE
8
Doors
10
1
20
2
40
0.5
0
ARC
10
0
20
0
40
2
50
30
51
120
0
LWPOLYLINE
8
Doors
90
3
70
1
38
7
10
0
20
0
42
1
10
2
20
0
10
2
20
2
0
POLYLINE
8
Walls
66
1
70
0
0
VERTEX
10
0
20
0
42
0.5
0
VERTEX
10
5
20
5
0
SEQEND
0
TEXT
8
Walls
10
1
20
1
40
0.25
1
Room 1
50
90
0
INSERT
2
DOOR
10
6
20
7
41
2
50
45
0
INSERT
2
Later
0
LIGHT
1
not kept
0
ENDSEC
0
EOF
0
LINE
"""


def test_tags() raises:
    var tags = dxf_tags("  0\r\nSECTION\r\n 2\n two words \n\n")
    assert_equal(len(tags), 2)
    assert_equal(tags[0].code, 0)
    assert_equal(tags[0].value, "SECTION")
    assert_equal(tags[0].line, 1)
    assert_equal(tags[1].code, 2)
    assert_equal(tags[1].value, " two words ")
    assert_equal(tags[1].line, 3)
    assert_equal(len(dxf_tags("")), 0)
    assert_equal(len(dxf_tags("0\nEOF")), 1)


def test_tag_refusals() raises:
    with assert_raises(contains="is not a group code"):
        _ = dxf_tags("zero\nEOF\n")
    with assert_raises(contains="a group code has no value"):
        _ = dxf_tags("0\nEOF\n0")


def test_tag_values() raises:
    assert_almost_equal(tag_number(DxfTag(10, " 1.25\t", 1)), 1.25)
    assert_equal(tag_integer(DxfTag(70, " 12 ", 1)), 12)
    with assert_raises(contains="Line 6: 'x' is not a number"):
        _ = tag_number(DxfTag(10, "x", 5))
    with assert_raises(contains="is not finite"):
        _ = tag_number(DxfTag(10, "inf", 5))
    with assert_raises(contains="'1.5' is not an integer"):
        _ = tag_integer(DxfTag(70, "1.5", 5))


def test_put_tags() raises:
    var out = String("")
    put_tag(out, 0, "LINE")
    put_number(out, 10, 1.5)
    assert_equal(out, "0\nLINE\n10\n1.5\n")


def test_ids() raises:
    assert_true(LayerId(0).is_valid())
    assert_false(LayerId(-1).is_valid())
    assert_true(POLYLINE_ENTITY.is_valid())
    assert_false(EntityKind(12).is_valid())
    assert_true(HATCH_ENTITY.is_valid())
    assert_true(ELLIPSE_ENTITY.is_valid())
    assert_true(SPLINE_ENTITY.is_valid())
    assert_true(INSERT_ENTITY.is_valid())
    assert_true(BlockId(0).is_valid())
    assert_false(BlockId(-1).is_valid())
    assert_true(TextStyleId(0).is_valid())
    assert_false(TextStyleId(-1).is_valid())
    require_text_style(TextStyleId(0), 1)
    with assert_raises(contains="names no text style"):
        require_text_style(TextStyleId(1), 1)
    require_block(BlockId(0), 1)
    with assert_raises(contains="names no block"):
        require_block(BlockId(1), 1)
    with assert_raises(contains="names no block"):
        require_block(BlockId(-1), 1)
    require_entity_kind(ARC_ENTITY)
    require_layer(LayerId(1), 2)
    with assert_raises(contains="from 0 to 11"):
        require_entity_kind(EntityKind(-1))
    with assert_raises(contains="names no layer"):
        require_layer(LayerId(2), 2)
    with assert_raises(contains="names no layer"):
        require_layer(LayerId(-1), 2)


def _check(drawing: Drawing) raises:
    assert_equal(len(drawing.layers), 3)
    assert_equal(drawing.layers[0].name, "0")
    assert_equal(drawing.layers[1].name, "Walls")
    assert_equal(drawing.layers[1].color, 1)
    assert_equal(drawing.layers[2].color, 7)
    assert_equal(len(drawing.entities), 9)
    assert_equal(len(drawing.blocks), 2)
    ref door = drawing.blocks[0]
    assert_equal(door.name, "Door")
    assert_almost_equal(door.base.x, 1.0)
    assert_almost_equal(door.base.y, 2.0)
    assert_equal(len(door.entities), 2)
    assert_true(door.entities[0].layer == LayerId(2))
    assert_almost_equal(door.entities[0].points[1].x, 3.0)
    assert_equal(len(door.entities[1].points), 2)
    assert_equal(drawing.blocks[1].name, "Later")
    assert_equal(len(drawing.blocks[1].entities), 0)
    ref label = drawing.entities[6]
    assert_true(label.kind == TEXT_ENTITY)
    assert_equal(label.text, "Room 1")
    assert_almost_equal(label.radius, 0.25)
    assert_almost_equal(label.start.to(DEGREE64), 90.0)
    ref placed = drawing.entities[7]
    assert_true(placed.kind == INSERT_ENTITY)
    assert_true(placed.block == BlockId(0))
    assert_almost_equal(placed.points[0].x, 6.0)
    assert_almost_equal(placed.scale.x, 2.0)
    assert_almost_equal(placed.scale.y, 1.0)
    assert_almost_equal(placed.start.to(DEGREE64), 45.0)
    assert_true(drawing.entities[8].block == BlockId(1))
    ref point = drawing.entities[0]
    assert_true(point.kind == POINT_ENTITY)
    assert_true(point.layer == LayerId(1))
    assert_almost_equal(point.points[0].x, 1.5)
    assert_almost_equal(point.points[0].y, 2.5)
    assert_almost_equal(point.points[0].z, 3.5)
    ref line = drawing.entities[1]
    assert_true(line.kind == LINE_ENTITY)
    assert_almost_equal(line.points[1].x, 4.0)
    assert_almost_equal(line.points[1].y, 3.0)
    ref circle = drawing.entities[2]
    assert_true(circle.kind == CIRCLE_ENTITY)
    assert_true(circle.layer == LayerId(2))
    assert_almost_equal(circle.radius, 0.5)
    ref arc = drawing.entities[3]
    assert_true(arc.kind == ARC_ENTITY)
    assert_true(arc.layer == LayerId(0))
    assert_almost_equal(arc.start.to(DEGREE64), 30.0)
    assert_almost_equal(arc.end.to(DEGREE64), 120.0)
    ref light = drawing.entities[4]
    assert_true(light.kind == POLYLINE_ENTITY)
    assert_true(light.closed)
    assert_equal(len(light.points), 3)
    assert_almost_equal(light.bulges[0], 1.0)
    assert_almost_equal(light.bulges[1], 0.0)
    assert_almost_equal(light.points[2].y, 2.0)
    assert_almost_equal(light.points[2].z, 7.0)
    ref heavy = drawing.entities[5]
    assert_false(heavy.closed)
    assert_equal(len(heavy.points), 2)
    assert_almost_equal(heavy.bulges[0], 0.5)
    assert_almost_equal(heavy.points[1].x, 5.0)
    var wide = parse_dxf(
        "0\nSECTION\n2\nENTITIES\n0\nLWPOLYLINE\n90\n2\n70\n0\n43\n0.15\n"
        "10\n0\n20\n0\n10\n2\n20\n0\n0\nLWPOLYLINE\n90\n2\n70\n0\n"
        "10\n0\n20\n0\n40\n0.2\n41\n0.1\n10\n2\n20\n0\n0\nEOF\n"
    )
    assert_equal(len(wide.entities), 2)
    assert_almost_equal(wide.entities[0].start_widths[0], 0.15)
    assert_almost_equal(wide.entities[0].end_widths[1], 0.15)
    assert_almost_equal(wide.entities[1].start_widths[0], 0.2)
    assert_almost_equal(wide.entities[1].end_widths[0], 0.1)
    var again = parse_dxf(write_dxf(wide))
    assert_almost_equal(again.entities[0].start_widths[0], 0.15)
    assert_almost_equal(again.entities[1].end_widths[0], 0.1)


def test_parse() raises:
    var drawing = parse_dxf(String(FIXTURE))
    assert_equal(drawing.skipped, 1)
    _check(drawing)


def test_round_trip() raises:
    var text = write_dxf(parse_dxf(String(FIXTURE)))
    var again = parse_dxf(text)
    assert_equal(again.skipped, 0)
    _check(again)
    assert_equal(write_dxf(again), text)


def test_modern_dxf_ownership() raises:
    # Group 1 and 330 have other meanings before the layout subclass.
    var drawing = parse_dxf(
        _lines(
            "0 SECTION 2 TABLES 0 TABLE 2 BLOCK_RECORD"
            " 0 BLOCK_RECORD 5 7B 2 *Paper_Space0 340 9B 0 ENDTAB"
            " 0 TABLE 2 DIMSTYLE 0 DIMSTYLE 105 A1 2 ISO-25 40 2 140 2.5"
            " 0 ENDTAB 0 ENDSEC 0 SECTION 2 BLOCKS"
            " 0 BLOCK 2 *Paper_Space0 10 3 20 2 0 ENDBLK"
            " 0 ENDSEC 0 SECTION 2 OBJECTS 0 LAYOUT 5 9B 330 2"
            " 100 AcDbPlotSettings 1 Printer 100 AcDbLayout 1 Roof 71 4 330 7B"
            " 0 ENDSEC 0 SECTION 2 ENTITIES 0 LINE 10 1 20 1 11 2 21 2"
            " 0 ENDSEC 0 EOF"
        )
    )
    drawing.entities[0].handle = 0x45
    drawing.add(drawing.entities[0].copy())
    var text = write_dxf(drawing)
    assert_true("100\nAcDbLine\n" in text)
    assert_true("100\nAcDbBlockTableRecord\n" in text)
    assert_true("100\nAcDbDimStyleTableRecord\n2\nISO-25\n" in text)
    assert_true("3\nACAD_LAYOUT\n350\n" in text)
    var tags = dxf_tags(text)
    var seen = Dict[String, Bool]()
    var pointers = List[String]()
    for i in range(len(tags)):
        ref tag = tags[i]
        if tag.code == 5 or tag.code == 105:
            assert_true(tag.value not in seen)
            seen[tag.value] = True
        elif (
            tag.code == 330 or tag.code == 340 or tag.code == 350
        ) and tag.value != "0":
            pointers.append(tag.value)
    for i in range(len(pointers)):
        assert_true(pointers[i] in seen)
    var again = parse_dxf(text)
    assert_equal(again.layouts["*PAPER_SPACE0"].name, "Roof")
    assert_equal(again.layouts["*PAPER_SPACE0"].tab, 4)
    assert_almost_equal(again.blocks[0].base.x, 3.0)
    assert_almost_equal(again.dimension_styles["ISO-25"].scale, 2.0)
    assert_almost_equal(again.dimension_styles["ISO-25"].height, 2.5)


def test_read_file() raises:
    var path = temporary_path("drawing.dxf")
    Path(path).write_text(String(FIXTURE))
    _check(read_dxf(path))


def test_parse_refusals() raises:
    with assert_raises(contains="needs an EOF record"):
        _ = parse_dxf("0\nSECTION\n2\nENTITIES\n")
    with assert_raises(contains="Line 5: a VERTEX has no POLYLINE"):
        _ = parse_dxf("0\nSECTION\n2\nENTITIES\n0\nVERTEX\n0\nEOF\n")
    with assert_raises(contains="A radius must be above zero"):
        _ = parse_dxf("0\nSECTION\n2\nENTITIES\n0\nCIRCLE\n0\nEOF\n")
    with assert_raises(contains="Line 7: a polyline value comes before"):
        _ = parse_dxf("0\nSECTION\n2\nENTITIES\n0\nLWPOLYLINE\n20\n1\n0\nEOF\n")
    with assert_raises(contains="Line 5: an entity is outside a block"):
        _ = parse_dxf("0\nSECTION\n2\nBLOCKS\n0\nLINE\n0\nEOF\n")
    with assert_raises(contains="A text height must be above zero"):
        _ = parse_dxf("0\nSECTION\n2\nENTITIES\n0\nTEXT\n0\nEOF\n")
    with assert_raises(contains="An insert scale must not be zero"):
        _ = parse_dxf(
            "0\nSECTION\n2\nENTITIES\n0\nINSERT\n2\nA\n42\n0\n0\nEOF\n"
        )
    with assert_raises(contains="is not a number"):
        _ = parse_dxf("0\nSECTION\n2\nENTITIES\n0\nPOINT\n10\nx\n0\nEOF\n")


def test_build() raises:
    var drawing = Drawing()
    var layer = drawing.layer("Plan")
    assert_true(drawing.layer("PLAN") == layer)
    drawing.add(point_entity(layer, v3(1.0, 2.0, 0.0)))
    drawing.add(line_entity(layer, v3(0.0, 0.0, 0.0), v3(1.0, 0.0, 0.0)))
    drawing.add(circle_entity(layer, v3(0.0, 0.0, 0.0), 2.0))
    drawing.add(
        arc_entity(
            layer,
            v3(0.0, 0.0, 0.0),
            1.0,
            Angle64(0.0, DEGREE64),
            Angle64(90.0, DEGREE64),
        )
    )
    var points: List[V3] = [v3(0.0, 0.0, 0.0), v3(1.0, 1.0, 0.0)]
    var bulges: List[Float64] = [0.0, 0.0]
    drawing.add(polyline_entity(layer, points^, bulges^, True))
    var block = drawing.block("Mark")
    assert_true(drawing.block("MARK") == block)
    drawing.add_to_block(block, point_entity(layer, v3(0.0, 0.0, 0.0)))
    var zero = Angle64(0.0, DEGREE64)
    drawing.add(
        insert_entity(layer, block, v3(3.0, 4.0, 0.0), v3(1.0, 1.0, -1.0), zero)
    )
    drawing.add(text_entity(layer, v3(0.0, 0.0, 0.0), 1.0, zero, "A"))
    assert_equal(len(drawing.entities), 7)
    var again = parse_dxf(write_dxf(drawing))
    assert_equal(len(again.entities), 7)
    assert_equal(len(again.blocks[0].entities), 1)
    assert_almost_equal(again.entities[5].scale.z, -1.0)
    assert_equal(again.entities[6].text, "A")
    with assert_raises(contains="names no block"):
        drawing.add_to_block(BlockId(4), point_entity(layer, v3(0.0, 0.0, 0.0)))
    with assert_raises(contains="names no block"):
        drawing.add(
            insert_entity(
                layer, BlockId(4), v3(0.0, 0.0, 0.0), v3(1.0, 1.0, 1.0), zero
            )
        )
    with assert_raises(contains="scale must not be zero"):
        _ = insert_entity(
            layer, block, v3(0.0, 0.0, 0.0), v3(1.0, 1.0, 0.0), zero
        )
    with assert_raises(contains="scale must not be zero"):
        _ = insert_entity(
            layer, block, v3(0.0, 0.0, 0.0), v3(0.0, 1.0, 1.0), zero
        )
    assert_true(again.entities[4].closed)
    assert_almost_equal(again.entities[3].end.to(DEGREE64), 90.0)
    with assert_raises(contains="one bulge for each vertex"):
        var lone: List[V3] = [v3(0.0, 0.0, 0.0)]
        _ = polyline_entity(layer, lone^, List[Float64](), False)
    with assert_raises(contains="A radius must be above zero"):
        _ = arc_entity(
            layer,
            v3(0.0, 0.0, 0.0),
            -1.0,
            Angle64(0.0, DEGREE64),
            Angle64(1.0, DEGREE64),
        )
    with assert_raises(contains="names no layer"):
        drawing.add(point_entity(LayerId(9), v3(0.0, 0.0, 0.0)))
    with assert_raises(contains="from 0 to 11"):
        var empty = List[V3]()
        drawing.add(Entity(EntityKind(12), layer, empty^))


def test_units() raises:
    var codes: List[Int] = [0, 1, 2, 4, 5, 6]
    var units: List[DrawingUnit] = [
        UNITLESS,
        INCH_UNIT,
        FOOT_UNIT,
        MILLIMETER_UNIT,
        CENTIMETER_UNIT,
        METER_UNIT,
    ]
    for index in range(6):
        assert_true(unit_from_code(codes[index]) == units[index])
        assert_equal(unit_code(units[index]), codes[index])
    assert_true(unit_from_code(3) == UNITLESS)
    assert_true(METER_UNIT.is_valid())
    assert_false(DrawingUnit(6).is_valid())
    with assert_raises(contains="from 0 to 5"):
        require_drawing_unit(DrawingUnit(-1))
    with assert_raises(contains="from 0 to 5"):
        _ = unit_code(DrawingUnit(6))
    var header = (
        "0\nSECTION\n2\nHEADER\n9\n$ACADVER\n1\nAC1015\n9\n$insunits\n70\n4\n"
    )
    var drawing = parse_dxf(header + "0\nENDSEC\n0\nEOF\n")
    assert_true(drawing.unit == MILLIMETER_UNIT)
    var text = write_dxf(drawing)
    assert_true(
        text.startswith("0\nSECTION\n2\nHEADER\n9\n$ACADVER\n1\nAC1032\n")
    )
    assert_true("9\n$INSUNITS\n70\n4\n" in text)
    assert_true(parse_dxf(text).unit == MILLIMETER_UNIT)
    assert_true(parse_dxf(String(FIXTURE)).unit == UNITLESS)
    # The variable name in another section is not the header's.
    var other = parse_dxf(
        "0\nSECTION\n2\nTABLES\n9\n$INSUNITS\n70\n4\n0\nEOF\n"
    )
    assert_true(other.unit == UNITLESS)
    drawing.unit = DrawingUnit(9)
    with assert_raises(contains="from 0 to 5"):
        _ = write_dxf(drawing)
    var empty = parse_dxf(
        "0\nSECTION\n2\nHEADER\n9\n$FILLMODE\n70\n0\n0\nENDSEC\n0\nEOF\n"
    )
    assert_false(empty.fill_mode)
    assert_true("$FILLMODE\n70\n0\n" in write_dxf(empty))
    assert_false(parse_dxf(write_dxf(empty)).fill_mode)
    var sized = parse_dxf(
        "0\nSECTION\n2\nHEADER\n9\n$TEXTSIZE\n40\n0.5\n0\nENDSEC\n"
        "0\nSECTION\n2\nENTITIES\n0\nTEXT\n10\n0\n20\n0\n1\nA\n0\nEOF\n"
    )
    assert_almost_equal(sized.text_size, 0.5)
    assert_almost_equal(sized.entities[0].radius, 0.5)
    assert_almost_equal(parse_dxf(write_dxf(sized)).entities[0].radius, 0.5)
    var marks = parse_dxf(
        "0\nSECTION\n2\nHEADER\n9\n$PDMODE\n70\n34\n9\n$PDSIZE\n40\n0.1\n"
        "0\nENDSEC\n0\nEOF\n"
    )
    assert_equal(marks.point_mode, 34)
    assert_almost_equal(marks.point_size, 0.1)
    var written = write_dxf(marks)
    assert_true("$PDMODE\n70\n34\n" in written)
    assert_equal(parse_dxf(written).point_mode, 34)
    assert_almost_equal(parse_dxf(written).point_size, 0.1)
    var hidden = parse_dxf(
        "0\nSECTION\n2\nHEADER\n9\n$ATTMODE\n70\n0\n0\nENDSEC\n"
        "0\nSECTION\n2\nENTITIES\n0\nINSERT\n2\nA\n10\n0\n20\n0\n66\n1\n"
        "0\nATTRIB\n10\n0\n20\n0\n40\n1\n1\nV\n2\nT\n70\n1\n0\nSEQEND\n0\nEOF\n"
    )
    assert_equal(hidden.att_mode, 0)
    assert_true(hidden.entities[0].attributes[0].invisible)
    var again = parse_dxf(write_dxf(hidden))
    assert_equal(again.att_mode, 0)
    assert_true(again.entities[0].attributes[0].invisible)
    var thick = parse_dxf(
        "0\nSECTION\n2\nENTITIES\n0\nLINE\n10\n0\n20\n0\n11\n1\n21\n0\n39\n2\n"
        "0\nENDSEC\n0\nEOF\n"
    )
    assert_almost_equal(thick.entities[0].thickness, 2.0)
    var written_thick = write_dxf(thick)
    assert_true("39\n2" in written_thick or "39\n2.0" in written_thick)
    assert_almost_equal(parse_dxf(written_thick).entities[0].thickness, 2.0)
    var boxed = parse_dxf(
        "0\nSECTION\n2\nHEADER\n9\n$QTEXTMODE\n70\n1\n0\nENDSEC\n0\nEOF\n"
    )
    assert_true(boxed.qtext_mode)
    boxed.unit = MILLIMETER_UNIT
    assert_true("$QTEXTMODE\n70\n1\n" in write_dxf(boxed))
    assert_true(parse_dxf(write_dxf(boxed)).qtext_mode)
    var mirrored = parse_dxf(
        "0\nSECTION\n2\nHEADER\n9\n$MIRRTEXT\n70\n1\n0\nENDSEC\n"
        "0\nSECTION\n2\nENTITIES\n0\nTEXT\n10\n0\n20\n0\n40\n1\n1\nA\n71\n6\n"
        "0\nENDSEC\n0\nEOF\n"
    )
    assert_true(mirrored.mirr_text)
    assert_true(mirrored.entities[0].backward)
    assert_true(mirrored.entities[0].upside_down)
    mirrored.unit = MILLIMETER_UNIT
    var written_mirror = write_dxf(mirrored)
    assert_true("$MIRRTEXT\n70\n1\n" in written_mirror)
    assert_true(parse_dxf(written_mirror).entities[0].backward)
    var framed = parse_dxf(
        "0\nSECTION\n2\nHEADER\n9\n$SPLFRAME\n70\n1\n0\nENDSEC\n0\nEOF\n"
    )
    assert_true(framed.spl_frame)
    assert_true("$SPLFRAME\n70\n1\n" in write_dxf(framed))
    assert_true(parse_dxf(write_dxf(framed)).spl_frame)
    var generated = parse_dxf(
        "0\nSECTION\n2\nHEADER\n9\n$PLINEGEN\n70\n1\n0\nENDSEC\n"
        "0\nSECTION\n2\nENTITIES\n0\nLWPOLYLINE\n90\n2\n70\n128\n"
        "10\n0\n20\n0\n10\n2\n20\n0\n0\nENDSEC\n0\nEOF\n"
    )
    assert_true(generated.pline_gen)
    assert_true(generated.entities[0].pline_gen)
    var written_gen = write_dxf(generated)
    assert_true("$PLINEGEN\n70\n1\n" in written_gen)
    assert_true(parse_dxf(written_gen).entities[0].pline_gen)


def test_ellipse() raises:
    var source = "0\nSECTION\n2\nENTITIES\n0\nELLIPSE\n10\n1\n20\n2\n11\n4\n21\n0\n40\n0.5\n41\n0\n42\n3.141592653589793\n0\nELLIPSE\n11\n0\n21\n3\n0\nEOF\n"
    var drawing = parse_dxf(source)
    assert_equal(len(drawing.entities), 2)
    ref half = drawing.entities[0]
    assert_true(half.kind == ELLIPSE_ENTITY)
    assert_almost_equal(half.points[0].y, 2.0)
    assert_almost_equal(half.points[1].x, 4.0)
    assert_almost_equal(half.radius, 0.5)
    assert_almost_equal(half.end.to(RADIAN), pi)
    ref whole = drawing.entities[1]
    assert_almost_equal(whole.radius, 1.0)
    assert_almost_equal(whole.start.to(RADIAN), 0.0)
    assert_almost_equal(whole.end.to(RADIAN), 2.0 * pi)
    var again = parse_dxf(write_dxf(drawing))
    assert_true(again.entities[0].kind == ELLIPSE_ENTITY)
    assert_almost_equal(again.entities[0].points[1].x, 4.0)
    assert_almost_equal(again.entities[0].end.to(RADIAN), pi)
    var zero = Angle64(0.0, RADIAN)
    var origin = v3(0.0, 0.0, 0.0)
    with assert_raises(contains="A major axis must have a length"):
        _ = ellipse_entity(
            LayerId(0), origin, v3(0.0, 0.0, 1.0), 1.0, zero, zero
        )
    with assert_raises(contains="An axis ratio must be above zero"):
        _ = ellipse_entity(
            LayerId(0), origin, v3(1.0, 0.0, 0.0), 0.0, zero, zero
        )
    with assert_raises(contains="An axis ratio must be above zero"):
        _ = ellipse_entity(
            LayerId(0), origin, v3(0.0, 1.0, 0.0), 1.5, zero, zero
        )


def _knots(values: List[Float64]) -> List[Float64]:
    return values.copy()


def test_spline() raises:
    # A rational closed curve, a plain curve, and a curve that has only
    # fit points. The last one is counted and not kept.
    var source = "0\nSECTION\n2\nENTITIES\n0\nSPLINE\n70\n5\n71\n2\n40\n0\n40\n0\n40\n0\n40\n1\n40\n1\n40\n1\n41\n1\n41\n0.5\n41\n1\n20\n9\n10\n0\n20\n0\n10\n1\n20\n2\n30\n3\n10\n2\n20\n0\n0\nSPLINE\n71\n1\n40\n0\n40\n0\n40\n1\n40\n1\n10\n0\n10\n5\n0\nSPLINE\n71\n3\n11\n0\n21\n0\n11\n1\n21\n1\n"
    # Splines of fit points: with two tangents and even knots, closed,
    # of degree two and of one point. The last one is not kept.
    source += _lines(
        "0 SPLINE 70 1152 71 3 21 9 11 0 21 0 31 1 11 4 21 4 31 1 12 3 22 0"
        " 13 0 23 3 0 SPLINE 71 3 11 0 21 0 11 2 21 1 11 0 21 0"
        " 0 SPLINE 70 1 71 3 11 0 21 0 11 2 21 0 11 2 21 2"
        " 0 SPLINE 71 2 11 0 21 0 11 1 21 1 0 SPLINE 71 3 11 0 21 0 0 EOF"
    )
    var drawing = parse_dxf(source)
    assert_equal(len(drawing.entities), 7)
    assert_equal(drawing.skipped, 1)
    ref fitted = drawing.entities[2]
    assert_true(fitted.kind == SPLINE_ENTITY)
    assert_equal(fitted.degree, 3)
    assert_equal(len(fitted.points), 4)
    assert_equal(len(fitted.knots), 8)
    assert_false(fitted.closed)
    assert_almost_equal(fitted.points[3].x, 1.0)
    assert_almost_equal(fitted.knots[4], sqrt(2.0))
    ref hermite = drawing.entities[3]
    assert_almost_equal(hermite.knots[4], 1.0)
    assert_almost_equal(hermite.points[1].x, 1.0)
    assert_almost_equal(hermite.points[1].y, 0.0)
    assert_almost_equal(hermite.points[2].x, 4.0)
    assert_almost_equal(hermite.points[2].y, 3.0)
    assert_almost_equal(hermite.points[2].z, 1.0)
    assert_true(drawing.entities[4].closed)
    assert_equal(len(drawing.entities[4].points), 5)
    assert_true(drawing.entities[5].closed)
    assert_true(len(drawing.entities[5].points) >= 5)
    assert_equal(drawing.entities[6].degree, 3)
    assert_true(len(drawing.entities[6].points) >= 3)
    ref curve = drawing.entities[0]
    assert_true(curve.kind == SPLINE_ENTITY)
    assert_true(curve.closed)
    assert_equal(curve.degree, 2)
    assert_equal(len(curve.knots), 6)
    assert_almost_equal(curve.knots[3], 1.0)
    assert_equal(len(curve.points), 3)
    assert_almost_equal(curve.points[1].y, 2.0)
    assert_almost_equal(curve.points[1].z, 3.0)
    assert_almost_equal(curve.weights[1], 0.5)
    ref plain = drawing.entities[1]
    assert_false(plain.closed)
    assert_equal(len(plain.weights), 0)
    assert_almost_equal(plain.points[1].x, 5.0)
    var held = parse_dxf(
        "0\nSECTION\n2\nENTITIES\n0\nSPLINE\n71\n1\n42\n0.000000001\n"
        "43\n0.0000000001\n44\n0.01\n40\n0\n40\n0\n40\n1\n40\n1\n"
        "10\n0\n10\n5\n0\nEOF\n"
    )
    assert_almost_equal(held.entities[0].knot_tolerance, 0.000000001)
    assert_almost_equal(held.entities[0].control_tolerance, 0.0000000001)
    assert_almost_equal(held.entities[0].fit_tolerance, 0.01)
    var again_held = parse_dxf(write_dxf(held))
    assert_almost_equal(again_held.entities[0].knot_tolerance, 0.000000001)
    assert_almost_equal(again_held.entities[0].fit_tolerance, 0.01)
    var again = parse_dxf(write_dxf(drawing))
    assert_equal(len(again.entities), 7)
    assert_almost_equal(again.entities[3].points[2].y, 3.0)
    assert_true(again.entities[0].kind == SPLINE_ENTITY)
    assert_true(again.entities[0].closed)
    assert_equal(again.entities[0].degree, 2)
    assert_almost_equal(again.entities[0].points[1].z, 3.0)
    assert_almost_equal(again.entities[0].weights[1], 0.5)
    assert_almost_equal(again.entities[0].knots[5], 1.0)
    assert_false(again.entities[1].closed)
    assert_equal(len(again.entities[1].weights), 0)
    var linear = parse_dxf(
        "0\nSECTION\n2\nENTITIES\n0\nSPLINE\n71\n1\n11\n0\n21\n0\n11\n2\n21\n2\n0\nEOF\n"
    )
    assert_equal(linear.entities[0].degree, 1)
    assert_equal(len(linear.entities[0].points), 2)
    assert_almost_equal(linear.entities[0].points[1].x, 2.0)
    var layer = LayerId(0)
    var two: List[V3] = [v3(0.0, 0.0, 0.0), v3(1.0, 0.0, 0.0)]
    var none = List[Float64]()
    var four: List[Float64] = [0.0, 0.0, 1.0, 1.0]
    with assert_raises(contains="more control points than its degree"):
        _ = spline_entity(
            layer, 0, _knots(four), two.copy(), _knots(none), False
        )
    with assert_raises(contains="more control points than its degree"):
        _ = spline_entity(
            layer, 2, _knots(four), two.copy(), _knots(none), False
        )
    with assert_raises(contains="a knot count that does not fit"):
        _ = spline_entity(
            layer, 1, _knots(none), two.copy(), _knots(none), False
        )
    with assert_raises(contains="must not go down"):
        var down: List[Float64] = [0.0, 1.0, 0.5, 1.0]
        _ = spline_entity(layer, 1, down^, two.copy(), _knots(none), False)
    with assert_raises(contains="one weight for each control point"):
        var one: List[Float64] = [1.0]
        _ = spline_entity(layer, 1, _knots(four), two.copy(), one^, False)
    with assert_raises(contains="A spline weight must be above zero"):
        var bad: List[Float64] = [1.0, 0.0]
        _ = spline_entity(layer, 1, _knots(four), two.copy(), bad^, False)


def test_plain_text() raises:
    assert_equal(plain_text("Plain"), "Plain")
    assert_equal(plain_text("One\\PTwo\\~Three"), "One\nTwo Three")
    assert_equal(plain_text("a\\\\b\\{c\\}"), "a\\b{c}")
    assert_equal(plain_text("{\\fArial|b0;\\H2.5x;Big} {\\C1;red}"), "Big red")
    assert_equal(
        plain_text("\\LUnder\\l \\OOver\\o \\Kout\\k"), "Under Over out"
    )
    assert_equal(plain_text("\\S1^2; \\S3/4; \\S5#6; \\S7;"), "1/2 3/4 5/6 7")
    assert_equal(plain_text("\\U+00e9t\\U+00C9"), chr(0xE9) + "t" + chr(0xC9))
    # Codes that end before they are whole.
    assert_equal(plain_text("end\\"), "end")
    assert_equal(plain_text("x\\U+12"), "x")
    assert_equal(plain_text("x\\U+12zz."), "x+12zz.")
    assert_equal(plain_text("x\\Uy"), "x")
    assert_equal(plain_text("x\\S1^2"), "x1/2")
    assert_equal(plain_text("x\\H2.5"), "x")
    assert_almost_equal(paragraph_height("{\\H2.5;Big}", 1.0), 2.5)
    assert_almost_equal(paragraph_height("\\H2x;Big", 1.5), 3.0)
    assert_almost_equal(paragraph_height("A{\\H2;B}", 1.0), 1.0)
    assert_equal(paragraph_color("{\\C1;red}", 7), 1)
    assert_equal(paragraph_color("A{\\C1;B}", 7), 7)
    assert_equal(paragraph_font("{\\fArial|b0|i0;Hello}", ""), "Arial")
    assert_equal(paragraph_font("{\\Fgdt;j}", ""), "gdt")
    assert_equal(paragraph_font("A{\\fArial;B}", ""), "")
    var letters = paragraph_letters("{\\fArial;A}{\\Fgdt;B}", 1.0, 7)
    assert_equal(len(letters), 2)
    assert_equal(letters[0].font, "Arial")
    assert_equal(letters[1].font, "gdt")
    var kept = paragraph_letters("{\\fArial;A}B", 1.0, 7, "txt")
    assert_equal(kept[0].font, "Arial")
    assert_equal(kept[1].font, "txt")


def test_paragraph() raises:
    var source = (
        "0\nSECTION\n2\nENTITIES\n0\nMTEXT\n10\n1\n20\n2\n40\n2.5\n3\n{\\fArial;First-\n3\nline}\\P\n1\nSecond"
        " \\{x\\}\n11\n0\n21\n1\n0\nMTEXT\n10\n5\n40\n1\n1\nOne\n50\n30\n11\n0\n21\n1\n0\nMTEXT\n40\n1\n1\nFlat\n0\nEOF\n"
    )
    var drawing = parse_dxf(source)
    assert_equal(len(drawing.entities), 3)
    ref first = drawing.entities[0]
    assert_true(first.kind == TEXT_ENTITY)
    assert_equal(first.text, "First-line\nSecond {x}")
    assert_equal(first.font, "")
    assert_almost_equal(first.points[0].y, 2.0)
    assert_almost_equal(first.radius, 2.5)
    var faced = parse_dxf(
        "0\nSECTION\n2\nENTITIES\n0\nMTEXT\n10\n0\n20\n0\n40\n1\n"
        "1\n{\\fArial;Hello}\n0\nEOF\n"
    )
    assert_equal(faced.entities[0].font, "Arial")
    assert_true("\\fArial;" in write_dxf(faced))
    var tall = parse_dxf(
        "0\nSECTION\n2\nENTITIES\n0\nMTEXT\n10\n0\n20\n0\n40\n1\n1\n{\\H2.5;\\C1;Big}\n0\nEOF\n"
    )
    assert_almost_equal(tall.entities[0].radius, 2.5)
    assert_equal(tall.entities[0].color, 1)
    var mixed = parse_dxf(
        "0\nSECTION\n2\nENTITIES\n0\nMTEXT\n10\n0\n20\n0\n40\n1\n"
        "1\n{\\H2;A}{\\C3;B}\n0\nEOF\n"
    )
    assert_equal(mixed.entities[0].text, "AB")
    assert_almost_equal(mixed.entities[0].radius, 1.0)
    assert_true("\\H2;" in write_dxf(mixed))
    assert_true("\\C3;" in write_dxf(mixed))
    assert_equal(parse_dxf(write_dxf(mixed)).entities[0].text, "AB")
    assert_almost_equal(first.start.to(RADIAN), 0.5 * pi)
    assert_almost_equal(drawing.entities[1].start.to(DEGREE64), 30.0)
    assert_almost_equal(drawing.entities[2].start.to(RADIAN), 0.0)
    # A paragraph stays a paragraph, also when it has one line.
    var text = write_dxf(drawing)
    assert_true("0\nMTEXT\n" in text)
    assert_true("\\fArial;" in text)
    assert_true("Second \\{x\\}" in text)
    assert_false("0\nTEXT\n" in text)
    var again = parse_dxf(text)
    assert_equal(len(again.entities), 3)
    assert_equal(again.entities[0].text, "First-line\nSecond {x}")
    assert_almost_equal(again.entities[0].start.to(RADIAN), 0.5 * pi)
    assert_equal(again.entities[1].text, "One")
    var slashed = Drawing()
    slashed.add(
        text_entity(
            LayerId(0), v3(0.0, 0.0, 0.0), 1.0, Angle64(0.0, RADIAN), "a\\b\nc"
        )
    )
    assert_equal(parse_dxf(write_dxf(slashed)).entities[0].text, "a\\b\nc")


def test_formatted_paragraph_line_breaks() raises:
    var drawing = parse_dxf(
        "0\nSECTION\n2\nENTITIES\n0\nMTEXT\n40\n1\n1\nFirst\n0\nEOF\n"
    )
    drawing.entities[0].paragraph = "{\\C1;First}\r\n90\nSecond\rThird"
    var text = write_dxf(drawing)
    assert_true("1\n{\\C1;First}\\P90\\PSecond\\PThird\n" in text)
    var restored = parse_dxf(text)
    assert_equal(restored.entities[0].text, "First\n90\nSecond\nThird")


def _lines(words: String) -> String:
    """Return DXF text from values that spaces divide."""
    return words.replace(" ", "\n") + "\n"


def test_dimension() raises:
    var source = _lines(
        "0 SECTION 2 BLOCKS 0 BLOCK 2 *D1 10 0 20 0 0 LINE 10 1 20 2 11 5"
        " 21 2 0 ENDBLK 0 ENDSEC 0 SECTION 2 ENTITIES 0 DIMENSION 2 *D1 1"
        " <>mm 3 Standard 70 1 42 4 10 9 20 8 11 5 21 6"
        " 13 1 23 2 14 3 24 4 0 DIMENSION 10 9 20 9 0 ENDSEC 0 EOF"
    )
    var drawing = parse_dxf(source)
    assert_equal(len(drawing.blocks), 1)
    assert_equal(len(drawing.entities), 1)
    assert_equal(drawing.skipped, 1)
    ref measured = drawing.entities[0]
    assert_true(measured.kind == INSERT_ENTITY)
    assert_true(measured.block == BlockId(0))
    assert_equal(measured.text, "<>mm")
    assert_almost_equal(measured.points[0].x, 0.0)
    assert_equal(measured.dim_style, "Standard")
    assert_equal(measured.dim_type, 1)
    assert_almost_equal(measured.measure, 4.0)
    assert_equal(len(measured.measure_points), 4)
    assert_almost_equal(measured.measure_points[0].x, 9.0)
    assert_almost_equal(measured.measure_points[2].y, 2.0)
    var text = write_dxf(drawing)
    assert_true("0\nDIMENSION\n" in text)
    var again = parse_dxf(text)
    assert_equal(len(again.entities), 1)
    assert_true(again.entities[0].kind == INSERT_ENTITY)
    assert_true(again.entities[0].block == BlockId(0))
    assert_equal(again.entities[0].dim_style, "Standard")
    assert_almost_equal(again.entities[0].measure_points[3].x, 3.0)
    assert_equal(len(again.blocks[0].entities), 1)


def test_faces_and_leaders() raises:
    var source = _lines(
        "0 SECTION 2 BLOCKS 0 BLOCK 2 *T1 0 LINE 11 1 0 ENDBLK 0 ENDSEC 0"
        " SECTION 2 ENTITIES 0 SOLID 10 0 20 0 11 2 21 0 12 0 22 1 13 2 23 1 0"
        " 3DFACE 10 0 20 0 30 5 11 2 21 0 31 5 12 2 22 1 32 5 13 2 23 1 33 5 70"
        " 2 0 TRACE 10 0 11 1 12 0 22 1 13 1 23 1 0 LEADER 20 7 10 0 20 0 10 3"
        " 20 4 30 1 10 5 20 4 0 LEADER 71 0 10 8 20 0 10 9 20 0 0 LEADER 10 0"
        " 20 0 0 ACAD_TABLE 2 *T1 10 6 20 7 0 ACAD_TABLE 10 6 20 7 0 ENDSEC"
        " 0 EOF"
    )
    var drawing = parse_dxf(source)
    assert_equal(len(drawing.entities), 7)
    assert_equal(drawing.skipped, 2)
    ref solid = drawing.entities[0]
    assert_true(solid.kind == POLYLINE_ENTITY)
    assert_true(solid.closed)
    assert_true(solid.filled)
    assert_equal(len(solid.points), 4)
    # The corners go around the solid.
    assert_almost_equal(solid.points[2].x, 2.0)
    assert_almost_equal(solid.points[2].y, 1.0)
    assert_almost_equal(solid.points[3].x, 0.0)
    assert_almost_equal(solid.points[3].y, 1.0)
    ref face = drawing.entities[1]
    assert_true(face.closed)
    assert_true(face.filled)
    assert_equal(len(face.points), 3)
    assert_almost_equal(face.points[2].z, 5.0)
    assert_equal(face.hidden, 2)
    assert_equal(len(drawing.entities[2].points), 4)
    assert_true(drawing.entities[2].filled)
    assert_equal(solid.face, 1)
    assert_equal(face.face, 3)
    assert_equal(drawing.entities[2].face, 2)
    var again = parse_dxf(write_dxf(drawing))
    assert_true(again.entities[0].filled)
    assert_equal(again.entities[0].face, 1)
    assert_almost_equal(again.entities[0].points[2].x, 2.0)
    assert_equal(again.entities[1].hidden, 2)
    assert_equal(again.entities[1].face, 3)
    assert_equal(again.entities[2].face, 2)
    assert_true(again.entities[4].filled)
    ref leader = drawing.entities[3]
    assert_true(leader.kind == POLYLINE_ENTITY)
    assert_false(leader.closed)
    assert_equal(len(leader.points), 3)
    assert_almost_equal(leader.points[1].y, 4.0)
    assert_almost_equal(leader.points[1].z, 1.0)
    ref arrow = drawing.entities[4]
    assert_true(arrow.closed)
    assert_true(arrow.filled)
    assert_equal(arrow.face, 1)
    assert_equal(len(arrow.points), 3)
    assert_almost_equal(arrow.points[0].x, 0.0)
    assert_almost_equal(arrow.points[0].y, 0.0)
    ref plain = drawing.entities[5]
    assert_false(plain.closed)
    assert_equal(len(plain.points), 2)
    ref table = drawing.entities[6]
    assert_true(table.kind == INSERT_ENTITY)
    assert_true(table.block == BlockId(0))
    assert_almost_equal(table.points[0].y, 7.0)
    var mark = leader_arrow(
        LayerId(0), v3(0.0, 0.0, 0.0), v3(4.0, 0.0, 0.0), 2.0
    )
    assert_almost_equal(mark.points[1].x, 2.0)
    with assert_raises(contains="two different points"):
        _ = leader_arrow(LayerId(0), v3(0.0, 0.0, 0.0), v3(0.0, 0.0, 0.0), 1.0)


def test_multileader() raises:
    var source = _lines(
        "0 SECTION 2 ENTITIES 0 MULTILEADER 10 77 300 CONTEXT_DATA{ 40 1 10 9"
        " 20 9 30 0 41 2.5 140 4 145 2 290 1 304 Note\\Pmore 11 0 21 0 31 1"
        " 12 6 22 7 32 0 13 1 23 0 33 0 42 0.5 41 99 42 99"
        " 302 LEADER{ 290 1 291 1 10 5 20 5 30 0 11 1 21 0 31 0 11 9 21 9 31 9"
        " 90 0 40 2 304 LEADER_LINE{ 20 8 10 0 20 0 30 0 10 2 20 5 30 0 91 0"
        " 305 } 304 LEADER_LINE{ 10 4 20 0 305 } 271 0 303 }"
        " 302 LEADER{ 290 0 291 0 304 LEADER_LINE{ 10 1 20 1 305 }"
        " 304 LEADER_LINE{ 10 1 20 1 10 2 20 2 305 } 303 } 301 } 41 99 10 77"
        " 0 MULTILEADER 300 CONTEXT_DATA{ 41 0 304 Low 301 }"
        " 0 MULTILEADER 41 5 304 Out"
        " 0 ENDSEC 0 EOF"
    )
    var drawing = parse_dxf(source)
    assert_equal(len(drawing.entities), 7)
    assert_equal(drawing.skipped, 2)
    # The first line ends at the content and then at its landing.
    ref first = drawing.entities[0]
    assert_true(first.kind == POLYLINE_ENTITY)
    assert_false(first.closed)
    assert_equal(len(first.points), 4)
    assert_almost_equal(first.points[1].y, 5.0)
    assert_almost_equal(first.points[2].x, 5.0)
    assert_almost_equal(first.points[3].x, 7.0)
    assert_almost_equal(first.points[3].y, 5.0)
    ref arrow = drawing.entities[1]
    assert_true(arrow.closed)
    assert_true(arrow.filled)
    assert_equal(len(arrow.points), 3)
    assert_almost_equal(arrow.points[0].x, 0.0)
    assert_almost_equal(arrow.points[0].y, 0.0)
    assert_equal(len(drawing.entities[2].points), 3)
    assert_almost_equal(drawing.entities[2].points[0].x, 4.0)
    assert_true(drawing.entities[3].closed)
    # A branch with no end point keeps the lines of two points or more.
    assert_equal(len(drawing.entities[4].points), 2)
    assert_almost_equal(drawing.entities[4].points[1].y, 2.0)
    assert_true(drawing.entities[5].closed)
    ref note = drawing.entities[6]
    assert_true(note.kind == TEXT_ENTITY)
    assert_equal(note.text, "Note\nmore")
    assert_almost_equal(note.points[0].x, 6.0)
    assert_almost_equal(note.points[0].y, 7.0)
    assert_almost_equal(note.radius, 2.5)
    assert_almost_equal(note.start.to(RADIAN), 0.5)


def test_multileader_block() raises:
    var source = _lines(
        "0 SECTION 2 TABLES 0 TABLE 2 BLOCK_RECORD"
        " 0 BLOCK_RECORD 5 20 2 MARK 0 ENDTAB 0 ENDSEC"
        " 0 SECTION 2 BLOCKS 0 BLOCK 2 MARK 10 0 20 0"
        " 0 LINE 10 0 20 0 11 1 21 0"
        " 0 ATTDEF 5 21 10 1 20 0 40 1 50 0 1 A1 2 TAG 3 Ask 70 0"
        " 0 ENDBLK 0 ENDSEC"
        " 0 SECTION 2 ENTITIES 0 MULTILEADER 300 CONTEXT_DATA{"
        " 40 1 10 4 20 0 30 0 41 1 140 0 145 0 290 0 296 1 341 20"
        " 14 0 24 0 34 1 15 4 25 5 35 0 16 2 26 2 36 2 46 0.5"
        " 302 LEADER{ 290 1 291 0 10 4 20 5 30 0 11 1 21 0 31 0 40 0"
        " 304 LEADER_LINE{ 10 0 20 0 30 0 10 3 20 0 30 0 305 } 303 }"
        " 301 } 330 21 177 1 44 0 302 B7"
        " 0 MULTILEADER 300 CONTEXT_DATA{ 290 0 296 1 341 FF"
        " 15 1 25 1 16 1 301 } 0 ENDSEC 0 EOF"
    )
    var drawing = parse_dxf(source)
    assert_equal(len(drawing.entities), 2)
    assert_equal(drawing.skipped, 1)
    ref line = drawing.entities[0]
    assert_true(line.kind == POLYLINE_ENTITY)
    assert_equal(len(line.points), 3)
    ref placed = drawing.entities[1]
    assert_true(placed.kind == INSERT_ENTITY)
    assert_equal(drawing.blocks[placed.block.value].name, "MARK")
    assert_almost_equal(placed.points[0].x, 4.0)
    assert_almost_equal(placed.points[0].y, 5.0)
    assert_almost_equal(placed.scale.x, 2.0)
    assert_almost_equal(placed.scale.y, 2.0)
    assert_almost_equal(placed.start.to(RADIAN), 0.5)
    assert_equal(len(drawing.blocks[placed.block.value].entities), 1)
    assert_equal(len(placed.attributes), 1)
    assert_equal(placed.attributes[0].tag, "TAG")
    assert_equal(placed.attributes[0].value, "B7")
    assert_almost_equal(placed.attributes[0].height, 2.0)


def test_face_mesh() raises:
    var source = _lines(
        "0 SECTION 2 ENTITIES 0 POLYLINE 70 64 0 VERTEX 70 192 10 0 20 0"
        " 0 VERTEX 70 192 10 2 20 0 0 VERTEX 70 192 10 2 20 2 30 1"
        " 0 VERTEX 70 192 10 0 20 2 0 VERTEX 70 128 71 1 72 2 73 3 74 4"
        " 0 VERTEX 70 128 71 1 72 -2 73 3 0 VERTEX 70 128 71 1 72 2"
        " 0 SEQEND 0 LINE 11 1 0 ENDSEC 0 EOF"
    )
    var drawing = parse_dxf(source)
    assert_equal(len(drawing.entities), 3)
    ref square = drawing.entities[0]
    assert_true(square.kind == POLYLINE_ENTITY)
    assert_true(square.closed)
    assert_true(square.filled)
    assert_equal(square.face, 3)
    assert_equal(len(square.points), 4)
    assert_almost_equal(square.points[2].z, 1.0)
    assert_almost_equal(square.points[3].y, 2.0)
    assert_equal(len(square.knots), 0)
    ref triangle = drawing.entities[1]
    assert_equal(len(triangle.points), 3)
    assert_true(triangle.filled)
    assert_equal(triangle.hidden, 2)
    assert_almost_equal(triangle.points[1].x, 2.0)
    assert_true(drawing.entities[2].kind == LINE_ENTITY)
    with assert_raises(contains="names a vertex that is not there"):
        var one: List[V3] = [v3(0.0, 0.0, 0.0)]
        var corners: List[Int] = [1, 1, 2, 0]
        _ = mesh_faces(LayerId(0), one, corners)


def test_multiline_and_mesh() raises:
    # A closed multiline of two lines and two vertices. The second line
    # of the second vertex has no distance.
    var source = _lines(
        "0 SECTION 2 ENTITIES 0 MLINE 41 9 13 9 71 2 72 2 73 2 10 0 20 0"
        " 11 0 21 0 31 4 12 1 22 0 13 0 23 1 74 2 41 0.5 41 7 75 0"
        " 74 1 41 -0.5 75 1 42 3"
        " 11 6 21 0 31 4 12 1 22 0 13 0 23 1 74 1 41 0.5 75 0 74 0 75 0"
        " 0 MLINE 73 1 11 0 21 0 74 1 41 1"
        " 0 MLINE 73 0 11 0 21 0 11 1 21 0"
        " 0 MESH 71 2 72 0 91 0 92 4 10 0 20 0 30 0 10 2 20 0 30 0 10 2 20 2"
        " 30 1 10 0 20 2 30 0 93 8 90 3 90 0 90 1 90 2 90 3 90 0 90 2 90 3"
        " 94 5 90 0 90 1 0 MESH 92 0 0 MESH 93 0 92 0 0 MESH 92 0 93 0"
        " 0 ENDSEC 0 EOF"
    )
    var drawing = parse_dxf(source)
    assert_equal(len(drawing.entities), 4)
    assert_equal(drawing.skipped, 5)
    ref upper = drawing.entities[0]
    assert_true(upper.kind == POLYLINE_ENTITY)
    assert_true(upper.closed)
    assert_equal(len(upper.points), 2)
    assert_almost_equal(upper.points[0].y, 0.5)
    assert_almost_equal(upper.points[1].x, 6.0)
    assert_almost_equal(upper.points[1].y, 0.5)
    assert_almost_equal(upper.points[1].z, 4.0)
    ref lower = drawing.entities[1]
    assert_almost_equal(lower.points[0].y, -0.5)
    assert_almost_equal(lower.points[1].y, 0.0)
    ref first = drawing.entities[2]
    assert_true(first.closed)
    assert_true(first.filled)
    assert_equal(len(first.points), 3)
    assert_almost_equal(first.points[2].z, 1.0)
    assert_almost_equal(drawing.entities[3].points[2].x, 0.0)
    var layer = LayerId(0)
    var two: List[V3] = [v3(0.0, 0.0, 0.0), v3(1.0, 0.0, 0.0)]
    var one: List[V3] = [v3(0.0, 0.0, 0.0)]
    var reach: List[Float64] = [1.0, 1.0]
    with assert_raises(contains="A multiline has counts that do not agree"):
        _ = multiline_entities(layer, one, one, reach, 2, False)
    with assert_raises(contains="A multiline has counts that do not agree"):
        _ = multiline_entities(layer, two, one, reach, 1, False)
    with assert_raises(contains="A multiline has counts that do not agree"):
        _ = multiline_entities(layer, two, two, reach, 2, False)
    with assert_raises(contains="a face list that is not valid"):
        var small: List[Int] = [2, 0, 1]
        _ = polygon_faces(layer, two, small)
    with assert_raises(contains="a face list that is not valid"):
        var cut: List[Int] = [3, 0, 1]
        _ = polygon_faces(layer, two, cut)
    with assert_raises(contains="names a vertex that is not there"):
        var far: List[Int] = [3, 0, 1, 2]
        _ = polygon_faces(layer, two, far)
    with assert_raises(contains="names a vertex that is not there"):
        var below: List[Int] = [3, 0, 1, -1]
        _ = polygon_faces(layer, two, below)


def test_hatch() raises:
    var head = "0 SECTION 2 ENTITIES "
    # A solid hatch of one loop of vertices. Its second loop has one
    # vertex and is not kept.
    var solid = (
        "0 HATCH 8 0 10 0 20 0 30 2 2 SOLID 70 1 71 0 91 2"
        " 92 2 72 1 73 1 93 3 10 0 20 0 42 0.5 10 4 20 0 10 4 20 3 97 0"
        " 92 2 72 0 73 1 93 1 10 9 20 9 97 0 75 0 76 1 98 1 10 1 20 2 "
    )
    # A loop of four edges: a line, an arc, an arc of an ellipse and a
    # spline.
    var edged = (
        "0 HATCH 2 ANSI31 70 0 91 1 92 1 93 4"
        " 72 1 10 0 20 0 11 2 21 0"
        " 72 2 10 2 20 1 40 1 50 270 51 90 73 1"
        " 72 3 10 1 20 2 11 1 21 0 40 0.5 50 0 51 180 73 1"
        " 72 4 94 2 73 1 74 0 95 6 96 3 40 0 40 0 40 0 40 1 40 1 40 1"
        " 10 0 20 2 42 1 10 -1 20 1 42 2 10 0 20 0 42 1 97 0"
        " 97 0 75 1 76 1 52 0 41 1 77 0 78 0 98 0 "
    )
    # A spline edge that has only fit points, and an ellipse edge that
    # has no width.
    var fitted = (
        "0 HATCH 2 DOTS 91 2 92 1 93 1 72 4 94 3 73 0 74 0 95 0 96 0"
        " 97 3 11 0 21 0 11 1 21 0 11 1 21 1 12 0 22 0 13 0 23 0 97 0"
        " 92 1 93 3 72 1 10 0 20 0 11 1 21 0 72 1 10 1 20 0 11 0 21 0"
        " 72 3 10 0 20 0 11 1 21 0 40 0 50 0 51 90 73 1 97 0 75 0 "
    )
    var none = "0 HATCH 2 EMPTY 0 HATCH 91 1 92 2 93 1 10 0 20 0 97 0 "
    var shaded = (
        "0 HATCH 2 SOLID 70 1 91 1 92 2 72 1 73 1 93 3"
        " 10 0 20 0 10 2 20 0 10 2 20 2 97 0 75 0 76 1 98 0"
        " 450 1 451 0 460 0.5 461 0 452 0 462 0 453 2"
        " 463 0 63 5 421 255 463 1 63 2 421 16776960 470 LINEAR "
    )
    var drawing = parse_dxf(
        _lines(head + solid + edged + fitted + none + shaded + "0 ENDSEC 0 EOF")
    )
    assert_equal(len(drawing.entities), 4)
    assert_equal(drawing.skipped, 2)
    ref first = drawing.entities[0]
    assert_true(first.kind == HATCH_ENTITY)
    assert_true(first.closed)
    assert_equal(first.text, "SOLID")
    assert_equal(len(first.loops), 1)
    assert_equal(first.loops[0], 3)
    assert_almost_equal(first.points[2].y, 3.0)
    assert_almost_equal(first.points[2].z, 2.0)
    assert_almost_equal(first.bulges[0], 0.5)
    assert_almost_equal(first.bulges[1], 0.0)
    assert_equal(len(first.seeds), 1)
    assert_almost_equal(first.seeds[0].x, 1.0)
    assert_almost_equal(first.seeds[0].y, 2.0)
    assert_almost_equal(first.seeds[0].z, 2.0)
    ref second = drawing.entities[1]
    assert_false(second.closed)
    assert_equal(second.text, "ANSI31")
    assert_equal(second.hatch_style, 1)
    assert_equal(second.loops[0], 26)
    assert_equal(len(second.points), 26)
    # The arc starts below its center and is half a circle.
    assert_almost_equal(second.points[1].x, 2.0)
    assert_almost_equal(second.points[1].y, 0.0)
    assert_almost_equal(second.bulges[1], 1.0)
    # The ellipse starts at the end of its major axis.
    assert_almost_equal(second.points[2].x, 2.0)
    assert_almost_equal(second.points[2].y, 2.0)
    assert_almost_equal(second.points[10].x, 1.0)
    assert_almost_equal(second.points[10].y, 2.5)
    # The spline starts at its first control point.
    assert_almost_equal(second.points[18].x, 0.0)
    assert_almost_equal(second.points[18].y, 2.0)
    ref third = drawing.entities[2]
    assert_equal(len(third.loops), 2)
    assert_equal(third.loops[0], 3)
    assert_equal(third.loops[1], 2)
    assert_almost_equal(third.points[2].y, 1.0)
    var again = parse_dxf(write_dxf(drawing))
    assert_equal(len(again.entities), 4)
    assert_equal(again.skipped, 0)
    assert_true(again.entities[0].closed)
    assert_equal(again.entities[0].text, "SOLID")
    assert_almost_equal(again.entities[0].points[2].z, 2.0)
    assert_almost_equal(again.entities[0].bulges[0], 0.5)
    assert_equal(len(again.entities[0].seeds), 1)
    assert_almost_equal(again.entities[0].seeds[0].x, 1.0)
    assert_false(again.entities[1].closed)
    assert_equal(again.entities[1].loops[0], 26)
    assert_almost_equal(again.entities[1].bulges[1], 1.0)
    assert_equal(len(again.entities[2].loops), 2)
    ref gradient = drawing.entities[3]
    assert_true(gradient.gradient)
    assert_equal(gradient.gradient_name, "LINEAR")
    assert_almost_equal(gradient.gradient_angle, 0.5)
    assert_equal(len(gradient.gradient_rgb), 2)
    assert_equal(gradient.gradient_rgb[0], 255)
    assert_equal(gradient.gradient_aci[1], 2)
    assert_true(again.entities[3].gradient)
    assert_equal(again.entities[3].gradient_rgb[1], 16776960)
    with assert_raises(contains="a HATCH ends before its loops"):
        _ = parse_dxf(_lines(head + "0 HATCH 91 1 0 EOF"))
    with assert_raises(contains="a HATCH point has no y value"):
        _ = parse_dxf(_lines(head + "0 HATCH 91 1 92 2 93 1 10 5 0 EOF"))
    with assert_raises(contains="a HATCH point has no y value"):
        _ = parse_dxf(_lines(head + "0 HATCH 91 1 92 2 93 1 10 5"))
    with assert_raises(contains="a type that is not known"):
        _ = parse_dxf(_lines(head + "0 HATCH 91 1 92 1 93 1 72 9 0 EOF"))
    var layer = LayerId(0)
    var two: List[V3] = [v3(0.0, 0.0, 0.0), v3(1.0, 0.0, 0.0)]
    var flat: List[Float64] = [0.0, 0.0]
    with assert_raises(contains="A hatch loop needs two vertices or more"):
        var sizes: List[Int] = [1, 1]
        _ = hatch_entity(layer, "X", True, two.copy(), flat.copy(), sizes^)
    with assert_raises(contains="A hatch needs one loop or more"):
        _ = hatch_entity(
            layer, "X", True, List[V3](), List[Float64](), List[Int]()
        )
    with assert_raises(contains="one bulge for each vertex"):
        var sizes: List[Int] = [3]
        _ = hatch_entity(layer, "X", True, two.copy(), flat.copy(), sizes^)
    with assert_raises(contains="one bulge for each vertex"):
        var sizes: List[Int] = [2]
        _ = hatch_entity(layer, "X", True, two.copy(), List[Float64](), sizes^)


def test_images_and_marks() raises:
    var source = _lines(
        "0 SECTION 2 ENTITIES"
        " 0 IMAGE 10 0 20 15 11 0.5 21 0 12 0 22 0.5 13 4 23 2 280 0"
        " 0 WIPEOUT 10 10 20 0 11 2 21 0 12 0 22 2 13 1 23 1 280 1 71 2"
        " 14 -0.5 24 0.5 14 0.5 24 0.5 14 0.5 24 -0.5 14 -0.5 24 -0.5"
        " 0 TOLERANCE 10 1 20 2 1 {\\Fgdt;j}%%vA^JB 11 0 21 1"
        " 0 SHAPE 10 3 20 4 40 2 2 MY-SHAPE 50 90 41 1.5"
        " 0 IMAGE 10 0 20 0 11 1 22 1 13 0 23 1"
        " 0 SHAPE 10 0 20 0 40 1"
        " 0 PDFUNDERLAY 10 4 20 5"
        " 0 PDFUNDERLAY 10 0 20 0 41 2 50 0 11 0 21 0 11 3 21 1"
        " 0 PDFUNDERLAY 10 0 20 0 41 0"
        " 0 ENDSEC 0 EOF"
    )
    var drawing = parse_dxf(source)
    assert_equal(drawing.skipped, 3)
    assert_equal(len(drawing.entities), 6)
    ref image = drawing.entities[0]
    assert_true(image.kind == POLYLINE_ENTITY)
    assert_true(image.closed)
    var named = parse_dxf(
        "0\nSECTION\n2\nENTITIES\n0\nIMAGE\n10\n0\n20\n15\n11\n0.5\n21\n0\n"
        "12\n0\n22\n0.5\n13\n4\n23\n2\n340\n8C4\n280\n0\n0\nENDSEC\n"
        "0\nSECTION\n2\nOBJECTS\n0\nIMAGEDEF\n5\n8C4\n1\n.\\image.JPG\n"
        "0\nENDSEC\n0\nEOF\n"
    )
    assert_equal(named.entities[0].text, ".\\image.JPG")
    var sheet = parse_dxf(
        "0\nSECTION\n2\nENTITIES\n0\nPDFUNDERLAY\n10\n4\n20\n5\n340\nD06\n"
        "0\nENDSEC\n0\nSECTION\n2\nOBJECTS\n0\nPDFDEFINITION\n5\nD06\n"
        "1\n..\\pdf-definition.pdf\n2\n1\n0\nENDSEC\n0\nEOF\n"
    )
    assert_equal(sheet.entities[0].text, "..\\pdf-definition.pdf")
    assert_equal(sheet.entities[0].page, "1")
    var restored = parse_dxf(write_dxf(sheet))
    assert_equal(restored.entities[0].text, "..\\pdf-definition.pdf")
    assert_equal(restored.entities[0].page, "1")
    assert_equal(restored.entities[0].attachment.value().record, "PDFUNDERLAY")
    named.paper.append(named.entities[0].copy())
    var linked = write_dxf(named)
    assert_equal(len(linked.split("0\nIMAGEDEF\n")), 2)
    assert_equal(len(linked.split("0\nIMAGEDEF_REACTOR\n")), 3)
    var images = parse_dxf(linked)
    assert_equal(images.entities[0].text, ".\\image.JPG")
    assert_equal(images.paper[0].text, ".\\image.JPG")
    assert_almost_equal(images.paper[0].attachment.value().u.x, 0.5)
    assert_almost_equal(images.paper[0].attachment.value().scale.x, 4.0)
    assert_equal(len(image.points), 4)
    assert_almost_equal(image.points[0].x, 0.0)
    assert_almost_equal(image.points[0].y, 15.0)
    assert_almost_equal(image.points[2].x, 2.0)
    assert_almost_equal(image.points[2].y, 16.0)
    ref wipe = drawing.entities[1]
    assert_equal(len(wipe.points), 4)
    assert_almost_equal(wipe.points[0].x, 10.0)
    assert_almost_equal(wipe.points[0].y, 2.0)
    assert_almost_equal(wipe.points[2].x, 12.0)
    assert_almost_equal(wipe.points[2].y, 0.0)
    ref mark = drawing.entities[2]
    assert_true(mark.kind == TEXT_ENTITY)
    assert_equal(mark.text, "j|A\nB")
    assert_almost_equal(mark.start.to(RADIAN), 0.5 * pi)
    assert_almost_equal(mark.radius, 1.0)
    var styled = parse_dxf(
        "0\nSECTION\n2\nHEADER\n9\n$DIMTXT\n40\n0.18\n9\n$DIMSCALE\n40\n2\n0\nENDSEC\n"
        "0\nSECTION\n2\nTABLES\n0\nTABLE\n2\nDIMSTYLE\n0\nDIMSTYLE\n2\nISO-25\n"
        "140\n2.5\n40\n1\n0\nENDTAB\n0\nENDSEC\n0\nSECTION\n2\nENTITIES\n"
        "0\nTOLERANCE\n3\nISO-25\n10\n0\n20\n0\n1\nA\n"
        "0\nTOLERANCE\n3\nStandard\n10\n1\n20\n0\n1\nB\n0\nENDSEC\n0\nEOF\n"
    )
    assert_almost_equal(styled.entities[0].radius, 2.5)
    assert_almost_equal(styled.entities[1].radius, 0.36)
    ref shape = drawing.entities[3]
    assert_true(shape.shape)
    assert_equal(shape.text, "MY-SHAPE")
    assert_almost_equal(shape.radius, 2.0)
    assert_almost_equal(shape.scale.x, 1.5)
    var written_shape = write_dxf(drawing)
    assert_true("0\nSHAPE\n" in written_shape)
    var round_trip = parse_dxf(written_shape)
    assert_true(round_trip.entities[3].shape)
    assert_equal(round_trip.entities[1].attachment.value().record, "WIPEOUT")
    assert_equal(len(round_trip.entities[1].attachment.value().clip), 4)
    assert_almost_equal(round_trip.entities[5].attachment.value().scale.x, 2.0)
    ref mark_at = drawing.entities[4]
    assert_true(mark_at.kind == POINT_ENTITY)
    assert_almost_equal(mark_at.points[0].x, 4.0)
    assert_almost_equal(mark_at.points[0].y, 5.0)
    ref clip = drawing.entities[5]
    assert_true(clip.closed)
    assert_equal(len(clip.points), 4)
    assert_almost_equal(clip.points[2].x, 6.0)
    assert_almost_equal(clip.points[2].y, 1.0)
    with assert_raises(contains="size above zero"):
        _ = clip_outline(
            LayerId(0),
            v3(0.0, 0.0, 0.0),
            v3(1.0, 0.0, 0.0),
            v3(0.0, 1.0, 0.0),
            0.0,
            1.0,
            False,
            1,
            List[Float64](),
            List[Float64](),
        )


def test_helix() raises:
    var drawing = parse_dxf(
        "0\nSECTION\n2\nENTITIES\n0\nHELIX\n8\n0\n100\nAcDbHelix\n"
        "10\n0\n20\n0\n30\n0\n11\n1\n21\n0\n31\n0\n12\n0\n22\n0\n32\n1\n"
        "40\n1\n41\n1\n42\n2\n290\n1\n0\nHELIX\n8\n0\n71\n3\n72\n8\n73\n4\n"
        "70\n0\n40\n0\n40\n0\n40\n0\n40\n0\n40\n1\n40\n1\n40\n1\n40\n1\n"
        "10\n0\n20\n0\n30\n0\n10\n1\n20\n0\n30\n0\n10\n1\n20\n1\n30\n0\n"
        "10\n0\n20\n1\n30\n0\n100\nAcDbHelix\n10\n9\n20\n9\n30\n9\n"
        "0\nENDSEC\n0\nEOF\n"
    )
    assert_equal(len(drawing.entities), 2)
    ref curve = drawing.entities[0]
    assert_true(curve.kind == POLYLINE_ENTITY)
    assert_true(len(curve.points) >= 9)
    assert_almost_equal(curve.points[0].x, 1.0)
    assert_almost_equal(curve.points[0].y, 0.0)
    assert_almost_equal(curve.points[len(curve.points) - 1].z, 2.0)
    ref spline = drawing.entities[1]
    assert_true(spline.kind == SPLINE_ENTITY)
    assert_equal(len(spline.points), 4)
    assert_almost_equal(spline.points[0].x, 0.0)
    var left = helix_polyline(
        LayerId(0),
        v3(0, 0, 0),
        v3(1, 0, 0),
        v3(0, 0, 1),
        1.0,
        0.25,
        4.0,
        False,
    )
    assert_true(left.points[len(left.points) - 1].y < 0.0)
    with assert_raises(contains="turn count above zero"):
        _ = helix_polyline(
            LayerId(0),
            v3(0, 0, 0),
            v3(1, 0, 0),
            v3(0, 0, 1),
            1.0,
            0.0,
            1.0,
            True,
        )


def test_text_styles() raises:
    var drawing = parse_dxf(
        _lines(
            "0 SECTION 2 TABLES"
            " 0 TABLE 2 STYLE"
            " 0 STYLE 2 Standard 70 0 40 0 41 1 50 0 71 0 42 0.2 3 txt"
            " 0 STYLE 2 Wide 70 0 40 0 41 0.5 50 15 71 0 42 0.2 3 arial.ttf"
            " 0 ENDTAB 0 ENDSEC"
            " 0 SECTION 2 ENTITIES"
            " 0 TEXT 10 0 20 0 40 1 1 Hello 7 Wide"
            " 0 TEXT 10 1 20 0 40 1 41 0.8 51 5 1 Own 7 Wide"
            " 0 MTEXT 10 2 20 0 40 1 1 Para 7 Wide"
            " 0 ENDSEC 0 EOF"
        )
    )
    assert_equal(len(drawing.styles), 2)
    assert_equal(drawing.styles[1].name, "Wide")
    assert_almost_equal(drawing.styles[1].width, 0.5)
    assert_almost_equal(drawing.styles[1].oblique.to(DEGREE64), 15.0)
    assert_equal(drawing.styles[1].font, "arial.ttf")
    assert_equal(drawing.entities[0].style.value, 1)
    assert_almost_equal(drawing.entities[0].scale.x, 0.5)
    assert_almost_equal(drawing.entities[0].oblique.to(DEGREE64), 15.0)
    assert_almost_equal(drawing.entities[1].scale.x, 0.8)
    assert_almost_equal(drawing.entities[1].oblique.to(DEGREE64), 5.0)
    assert_almost_equal(drawing.entities[2].scale.x, 0.5)
    var again = parse_dxf(write_dxf(drawing))
    assert_equal(again.styles[1].name, "Wide")
    assert_almost_equal(again.entities[0].scale.x, 0.5)
    assert_almost_equal(again.entities[0].oblique.to(DEGREE64), 15.0)
    assert_equal(again.entities[1].style.value, 1)


def main() raises:
    with TestScratch():
        TestSuite.discover_tests[__functions_in_module()]().run()
