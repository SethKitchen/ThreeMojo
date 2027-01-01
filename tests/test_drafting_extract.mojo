# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Attributes in DXF text, and the table of inserts by attribute value."""

from extensions.drafting.drawing import Drawing, parse_dxf, read_dxf, write_dxf
from tests._drafting_fixtures import sample_path
from extensions.drafting.extract import (
    ExtractRow,
    attribute_text,
    extract_rows,
)
from extensions.drafting.ids import BlockId, POLYLINE_ENTITY, SPLINE_ENTITY
from std.testing import (
    TestSuite,
    assert_almost_equal,
    assert_equal,
    assert_false,
    assert_raises,
    assert_true,
)
from units.si import DEGREE64

comptime FIXTURE = """0
SECTION
2
BLOCKS
0
BLOCK
2
Door
0
ATTDEF
2
WIDTH
1
30
3
Door width
70
0
0
ATTDEF
2
Kind
1
swing
70
2
0
LINE
11
1
0
ENDBLK
0
BLOCK
2
Room
0
INSERT
2
Door
66
1
0
ATTRIB
2
WIDTH
1
36
0
SEQEND
0
ENDBLK
0
ENDSEC
0
SECTION
2
ENTITIES
0
INSERT
2
Door
66
1
0
ATTRIB
8
0
2
width
1
36
10
1
20
2
40
0.5
50
90
0
SEQEND
0
INSERT
2
Door
66
1
0
ATTRIB
2
WIDTH
1
32
0
ATTRIB
2
KIND
1

0
SEQEND
0
INSERT
2
Door
0
INSERT
2
Room
0
INSERT
2
Room
0
LINE
11
1
0
ENDSEC
0
EOF
"""


def _check(drawing: Drawing) raises:
    ref door = drawing.blocks[0]
    assert_equal(len(door.definitions), 2)
    assert_equal(door.definitions[0].tag, "WIDTH")
    assert_equal(door.definitions[0].value, "30")
    assert_equal(door.definitions[0].prompt, "Door width")
    assert_false(door.definitions[0].constant)
    assert_true(door.definitions[1].constant)
    assert_equal(len(door.entities), 1)
    ref first = drawing.entities[0]
    assert_equal(len(first.attributes), 1)
    assert_equal(first.attributes[0].tag, "width")
    assert_equal(first.attributes[0].value, "36")
    assert_almost_equal(first.attributes[0].at.y, 2.0)
    assert_almost_equal(first.attributes[0].height, 0.5)
    assert_almost_equal(first.attributes[0].rotation.to(DEGREE64), 90.0)
    assert_equal(len(drawing.entities[1].attributes), 2)
    assert_equal(len(drawing.entities[2].attributes), 0)
    assert_equal(len(drawing.blocks[1].entities[0].attributes), 1)


def test_attributes() raises:
    var drawing = parse_dxf(String(FIXTURE))
    assert_equal(drawing.skipped, 0)
    _check(drawing)
    var text = write_dxf(drawing)
    var again = parse_dxf(text)
    _check(again)
    assert_equal(write_dxf(again), text)


def test_attribute_refusals() raises:
    var head = "0\nSECTION\n2\nENTITIES\n"
    with assert_raises(contains="Line 5: an ATTRIB has no INSERT"):
        _ = parse_dxf(head + "0\nATTRIB\n0\nEOF\n")
    with assert_raises(contains="an ATTRIB has no INSERT"):
        _ = parse_dxf(head + "0\nPOLYLINE\n0\nATTRIB\n0\nEOF\n")
    with assert_raises(contains="a VERTEX has no POLYLINE"):
        _ = parse_dxf(head + "0\nINSERT\n2\nA\n0\nVERTEX\n0\nEOF\n")
    # A record between a polyline and a vertex ends the polyline.
    with assert_raises(contains="a VERTEX has no POLYLINE"):
        _ = parse_dxf(head + "0\nPOLYLINE\n0\nLINE\n0\nVERTEX\n0\nEOF\n")
    # A definition outside a block is not kept.
    with assert_raises(contains="an entity is outside a block"):
        _ = parse_dxf("0\nSECTION\n2\nBLOCKS\n0\nATTDEF\n0\nEOF\n")
    assert_equal(parse_dxf(head + "0\nATTDEF\n0\nEOF\n").skipped, 1)


def test_attribute_text() raises:
    var drawing = parse_dxf(String(FIXTURE))
    var width = attribute_text(drawing, drawing.entities[0], "Width")
    assert_true(width[0])
    assert_equal(width[1], "36")
    # A constant definition gives the value where no attribute does.
    var kind = attribute_text(drawing, drawing.entities[0], "kind")
    assert_true(kind[0])
    assert_equal(kind[1], "swing")
    # An attribute wins, also when its text is empty.
    var blank = attribute_text(drawing, drawing.entities[1], "Kind")
    assert_true(blank[0])
    assert_equal(blank[1], "")
    # A default that is not constant is not on the insert.
    var none = attribute_text(drawing, drawing.entities[2], "WIDTH")
    assert_false(none[0])
    assert_equal(none[1], "")


def test_extract() raises:
    var drawing = parse_dxf(String(FIXTURE))
    var tags: List[String] = ["width", "KIND"]
    var rows = extract_rows(drawing, tags, False)
    assert_equal(len(rows), 2)
    assert_true(rows[0].block == BlockId(0))
    assert_equal(rows[0].values[0], "36")
    assert_equal(rows[0].values[1], "swing")
    assert_equal(rows[0].count, 1)
    assert_equal(rows[1].values[0], "32")
    assert_equal(rows[1].values[1], "")
    assert_equal(rows[1].count, 1)
    # Each of the two rooms holds one more 36 door.
    var nested = extract_rows(drawing, tags, True)
    assert_equal(len(nested), 2)
    assert_equal(nested[0].count, 3)
    assert_equal(nested[1].count, 1)
    var kind: List[String] = ["Kind"]
    var kinds = extract_rows(drawing, kind, False)
    assert_equal(len(kinds), 2)
    assert_equal(kinds[0].count, 2)
    assert_equal(kinds[1].count, 1)
    var missing: List[String] = ["COST"]
    assert_equal(len(extract_rows(drawing, missing, True)), 0)
    with assert_raises(contains="An extraction needs a tag"):
        _ = extract_rows(drawing, List[String](), False)
    var row = ExtractRow(BlockId(1), List[String]())
    assert_equal(row.count, 1)


def test_extract_depth() raises:
    var loop = parse_dxf(
        "0\nSECTION\n2\nBLOCKS\n0\nBLOCK\n2\nA\n0\nINSERT\n2\nA\n0\nENDBLK\n"
        + "0\nENDSEC\n0\nSECTION\n2\nENTITIES\n0\nINSERT\n2\nA\n0\nEOF\n"
    )
    var tags: List[String] = ["X"]
    assert_equal(len(extract_rows(loop, tags, False)), 0)
    with assert_raises(contains="nested too deep"):
        _ = extract_rows(loop, tags, True)


def test_paragraph_attributes() raises:
    var source = (
        "0\nSECTION\n2\nBLOCKS\n0\nBLOCK\n2\nDoor\n0\nATTDEF\n2\nNOTE\n1\n\n3\nAsk\n70\n0\n71\n4\n101\nEmbedded"
        " Object\n10\n0\n20\n0\n40\n1\n3\n{\\fArial;Up}\\P\n1\nDown\n0\nENDBLK\n0\nENDSEC\n0\nSECTION\n2\nENTITIES\n0\nINSERT\n2\nDoor\n66\n1\n0\nATTRIB\n2\nNOTE\n1\n\n10\n1\n20\n2\n40\n0.5\n71\n2\n101\nEmbedded"
        " Object\n10\n1\n20\n2\n40\n0.5\n1\nLine one\\PLine"
        " two\n0\nSEQEND\n0\nEOF\n"
    )
    var drawing = parse_dxf(source)
    assert_equal(drawing.skipped, 0)
    assert_equal(drawing.blocks[0].definitions[0].value, "Up\nDown")
    assert_equal(drawing.blocks[0].definitions[0].prompt, "Ask")
    assert_equal(drawing.entities[0].attributes[0].value, "Line one\nLine two")
    var text = write_dxf(drawing)
    assert_true("101\nEmbedded Object\n" in text)
    var again = parse_dxf(text)
    assert_equal(again.blocks[0].definitions[0].value, "Up\nDown")
    assert_equal(again.entities[0].attributes[0].value, "Line one\nLine two")
    # An embedded object of a paragraph is not part of its text.
    var note = parse_dxf(
        "0\nSECTION\n2\nENTITIES\n0\nMTEXT\n10\n0\n20\n0\n40\n1\n1\nKeep\n"
        "101\nEmbedded Object\n1\nDrop\n0\nEOF\n"
    )
    assert_equal(note.entities[0].text, "Keep")


def test_sample_paragraph_attributes() raises:
    # This file is sample_AC1032_ascii.dxf of the dynblocks corpus.
    var path = sample_path("sample_AC1032_ascii.dxf")
    if path == "":
        return
    var drawing = read_dxf(path)
    assert_equal(drawing.skipped, 0)
    assert_equal(len(drawing.entities), 363)
    var written = write_dxf(drawing)
    assert_true("100\nAcDbHatch\n" in written)
    assert_true("100\nAcDbViewport\n" in written)
    var restored = parse_dxf(written)
    assert_equal(restored.skipped, 0)
    assert_equal(len(restored.entities), len(drawing.entities))
    var models = 0
    var wires = 0
    for i in range(len(drawing.entities)):
        ref original = drawing.entities[i]
        if not original.modeler:
            continue
        models += 1
        wires += original.modeler.value().count
        ref saved = restored.entities[i]
        assert_equal(saved.handle, original.handle)
        assert_equal(saved.modeler.value().uid, original.modeler.value().uid)
        assert_true(saved.modeler.value().data == original.modeler.value().data)
        if saved.handle == 0xD69:
            assert_equal(saved.modeler.value().record, "REGION")
            assert_equal(len(saved.modeler.value().data), 2876)
        else:
            assert_true(saved.handle == 0xD65 or saved.handle == 0xD6A)
            assert_equal(saved.modeler.value().record, "3DSOLID")
            assert_equal(
                len(saved.modeler.value().data),
                7779 if saved.handle == 0xD65 else 7489,
            )
    assert_equal(models, 3)
    assert_equal(wires, 34)
    assert_equal(len(restored.layouts), 4)
    var custom_tab = False
    for item in restored.layouts.items():
        if item.value.name == "MyLayout":
            assert_equal(item.value.tab, 3)
            custom_tab = True
    assert_true(custom_tab)
    assert_almost_equal(restored.dimension_styles["ISO-25"].height, 2.5)
    assert_almost_equal(restored.dimension_styles["ANNOTATIVE"].scale, 0.0)
    assert_equal(drawing.point_mode, 34)
    assert_almost_equal(drawing.point_size, 0.1)
    assert_false(drawing.qtext_mode)
    assert_false(drawing.mirr_text)
    assert_false(drawing.spl_frame)
    assert_false(drawing.pline_gen)
    var banded = False
    for block in range(len(drawing.blocks)):
        for index in range(len(drawing.blocks[block].entities)):
            ref item = drawing.blocks[block].entities[index]
            if (
                item.kind == POLYLINE_ENTITY
                and len(item.start_widths) > 0
                and abs(item.start_widths[0] - 0.15) < 1e-9
            ):
                banded = True
    assert_true(banded)
    var tolerated = False
    for index in range(len(drawing.entities)):
        ref item = drawing.entities[index]
        if (
            item.kind == SPLINE_ENTITY
            and abs(item.knot_tolerance - 0.000000001) < 1e-15
        ):
            assert_almost_equal(item.control_tolerance, 0.0000000001)
            tolerated = True
    assert_true(tolerated)
    var pictured = False
    for index in range(len(drawing.entities)):
        if drawing.entities[index].text == ".\\image.JPG":
            pictured = True
    assert_true(pictured)
    var underlaid = False
    for index in range(len(drawing.entities)):
        if (
            drawing.entities[index].text == "..\\pdf-definition.pdf"
            and drawing.entities[index].page == "1"
        ):
            underlaid = True
    assert_true(underlaid)
    var older = sample_path("sample_AC1021_ascii.dxf")
    if older != "":
        var solid = read_dxf(older)
        assert_equal(solid.skipped, 0)
        assert_equal(len(solid.entities), 363)
    var measured = False
    for index in range(len(drawing.entities)):
        ref item = drawing.entities[index]
        if item.dim_type >= 0 and abs(item.measure - 46.71561670814134) < 1e-9:
            assert_equal(item.dim_style, "ISO-25")
            measured = True
    assert_true(measured)
    var shaded = False
    for index in range(len(drawing.entities)):
        ref item = drawing.entities[index]
        if item.gradient and item.gradient_name == "LINEAR":
            assert_equal(len(item.gradient_rgb), 2)
            assert_equal(item.gradient_rgb[0], 255)
            shaded = True
    assert_true(shaded)
    var found = False
    for index in range(len(drawing.entities)):
        for item in range(len(drawing.entities[index].attributes)):
            ref attribute = drawing.entities[index].attributes[item]
            if attribute.tag == "MULTI_LINE_ATT":
                assert_equal(
                    attribute.value, "my multi line text for the attrrib"
                )
                found = True
    assert_true(found)
    var shape = False
    var image = False
    for index in range(len(drawing.entities)):
        ref entity = drawing.entities[index]
        if entity.text == "MY-SHAPE":
            shape = True
        if (
            entity.closed
            and len(entity.points) == 4
            and abs(entity.points[0].x) < 1e-9
            and abs(entity.points[0].y - 15.0) < 1e-9
        ):
            image = True
    assert_true(shape)
    assert_true(image)
    var under = False
    for index in range(len(drawing.entities)):
        ref entity = drawing.entities[index]
        if (
            len(entity.points) == 1
            and abs(entity.points[0].x - 16.28692563580262) < 1e-9
            and abs(entity.points[0].y - 15.0) < 1e-9
        ):
            under = True
    assert_true(under)
    var style = False
    for index in range(len(drawing.styles)):
        if drawing.styles[index].name == "custom_text_style":
            assert_equal(drawing.styles[index].font, "consola.ttf")
            style = True
    assert_true(style)
    var named = False
    for index in range(len(drawing.entities)):
        ref entity = drawing.entities[index]
        if (
            entity.text == "Hello this is a single line text"
            and drawing.styles[entity.style.value].name == "custom_text_style"
        ):
            named = True
    assert_true(named)
    var book = False
    for index in range(len(drawing.layers)):
        if drawing.layers[index].name == "Layer_color_book":
            assert_equal(
                drawing.layers[index].color_name, "DIC COLOR GUIDE(R)$DIC 7"
            )
            book = True
    assert_true(book)
    var named_color = False
    for index in range(len(drawing.entities)):
        ref entity = drawing.entities[index]
        if entity.color_name == "RAL CLASSIC$RAL 1006":
            assert_equal(entity.rgb, 14848000)
            named_color = True
    assert_true(named_color)
    var faded = False
    for index in range(len(drawing.entities)):
        if drawing.entities[index].transparency == 16777216:
            faded = True
    for block in range(len(drawing.blocks)):
        for index in range(len(drawing.blocks[block].entities)):
            if drawing.blocks[block].entities[index].transparency == 16777216:
                faded = True
    assert_true(faded)
    var arrow = False
    for index in range(len(drawing.entities)):
        ref item = drawing.entities[index]
        if (
            item.closed
            and len(item.points) == 3
            and abs(item.points[0].x - 717.8687154323397) < 1e-9
            and abs(item.points[0].y - 2.941179455067986) < 1e-9
        ):
            arrow = True
    assert_true(arrow)
    var multi = False
    for index in range(len(drawing.entities)):
        ref item = drawing.entities[index]
        if (
            item.closed
            and len(item.points) == 3
            and abs(item.points[0].x - 1050.241562773277) < 1e-9
            and abs(item.points[0].y - 8.17554702864777) < 1e-9
        ):
            multi = True
    assert_true(multi)
    var tall = False
    for index in range(len(drawing.entities)):
        ref item = drawing.entities[index]
        if item.text == "99\na":
            assert_almost_equal(item.radius, 0.18)
            tall = True
    assert_true(tall)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
