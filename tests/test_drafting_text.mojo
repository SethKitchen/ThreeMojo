# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Text as strokes: its size, its anchor, its lines and its places."""

from extensions.drafting.drawing import (
    Attribute,
    Drawing,
    Entity,
    LineMark,
    LineType,
    TextStyle,
    insert_entity,
    line_entity,
    parse_dxf,
    point_entity,
    polyline_entity,
    text_entity,
    write_dxf,
)
from extensions.drafting.edit import placed_entity, scale_placement
from extensions.drafting.ids import (
    BLOCK_COLOR,
    BLOCK_LINE,
    LayerId,
    LineTypeId,
    TextAnchor,
)
from extensions.drafting.strokes import Stroke
from extensions.drafting.shx import (
    ShxMetricsFont,
    measure_shx_glyph,
    open_shx_metrics,
    path_leaf,
    read_drawing_font,
    resolve_shape_name,
    shx_glyph_strokes,
    shx_indexed_name,
    shx_named_glyph,
)
from extensions.drafting.text import (
    capital_height,
    drawing_text_strokes,
    text_strokes,
)
from extensions.sdf.vector import v3
from loaders.font import Font, parse_font
from std.pathlib import Path
from std.testing import (
    TestSuite,
    assert_almost_equal,
    assert_equal,
    assert_false,
    assert_raises,
    assert_true,
)
from units.si import Angle64, DEGREE64

comptime ZERO = LayerId(0)


def _font(glyphs: String) raises -> Font:
    return parse_font(
        '{"resolution": 10, "boundingBox": {"yMin": 0, "yMax": 10},'
        + ' "underlineThickness": 1, "glyphs": {'
        + glyphs
        + "}}"
    )


def _boxes() raises -> Font:
    """Return a font whose H is a box 4 wide and 10 high, 5 apart."""
    return _font(
        '"H": {"ha": 5, "o": "m 0 0 l 4 0 l 4 10 l 0 10"},'
        ' " ": {"ha": 5, "o": ""},'
        ' "q": {"ha": 5, "o": "m 0 0 q 4 0 2 4 l 0 0"},'
        ' "b": {"ha": 5, "o": "m 0 0 b 4 0 0 4 4 4 m 1 1 l 2 1 l 2 2"}'
    )


def _wide() raises -> Font:
    """Return a font whose H is a box 8 wide and 10 high, 9 apart."""
    return _font('"H": {"ha": 9, "o": "m 0 0 l 8 0 l 8 10 l 0 10"}')


def _text(text: String, anchor: Int) raises -> Entity:
    var out = text_entity(ZERO, v3(10, 20, 0), 2.0, Angle64(0, DEGREE64), text)
    out.anchor = TextAnchor(anchor)
    return out^


def _box(strokes: List[Stroke]) -> List[Float64]:
    """Return the least and the greatest x and y of some strokes."""
    var out: List[Float64] = [1.0e9, -1.0e9, 1.0e9, -1.0e9]
    for index in range(len(strokes)):
        ref s = strokes[index]
        out[0] = min(out[0], min(s.a.x, s.b.x))
        out[1] = max(out[1], max(s.a.x, s.b.x))
        out[2] = min(out[2], min(s.a.y, s.b.y))
        out[3] = max(out[3], max(s.a.y, s.b.y))
    return out^


def test_size_and_width() raises:
    var font = _boxes()
    assert_almost_equal(capital_height(font), 10.0)
    var text = _text("HH", 0)
    var strokes = text_strokes(text, font, color=3)
    assert_equal(len(strokes), 8)
    assert_equal(strokes[0].color, 3)
    var box = _box(strokes)
    assert_almost_equal(box[0], 10.0)
    assert_almost_equal(box[1], 11.8)
    assert_almost_equal(box[2], 20.0)
    assert_almost_equal(box[3], 22.0)
    text.scale = v3(2.0, 1.0, 1.0)
    assert_almost_equal(_box(text_strokes(text, font))[1], 13.6)
    text.start = Angle64(90, DEGREE64)
    assert_almost_equal(_box(text_strokes(text, font))[3], 23.6)
    text.start = Angle64(0, DEGREE64)
    text.scale = v3(1.0, 1.0, 1.0)
    text.backward = True
    var back = _box(text_strokes(text, font))
    assert_almost_equal(back[0], 8.2)
    assert_almost_equal(back[1], 10.0)


def test_oblique() raises:
    var font = _boxes()
    var text = _text("H", 0)
    text.oblique = Angle64(45, DEGREE64)
    var box = _box(text_strokes(text, font))
    assert_almost_equal(box[0], 10.0)
    assert_almost_equal(box[1], 12.8)
    assert_almost_equal(box[2], 20.0)
    assert_almost_equal(box[3], 22.0)


def test_curves() raises:
    var font = _boxes()
    # Four strokes for the curve, and one back to its start.
    assert_equal(len(text_strokes(_text("q", 0), font)), 5)
    assert_equal(len(text_strokes(_text("q", 0), font, 1)), 2)
    # Two outlines: a curve with its last side, and a triangle.
    assert_equal(len(text_strokes(_text("b", 0), font, 6)), 10)


def test_anchors_and_lines() raises:
    var font = _boxes()
    # The two lines are 2 + 10 / 3 high.
    var tall = 16.0 / 3.0
    for anchor in range(1, 10):
        var box = _box(text_strokes(_text("H \nH ", anchor), font))
        var row = Float64((anchor - 1) // 3)
        var side = Float64((anchor - 1) % 3)
        assert_almost_equal(box[3], 20.0 + 0.5 * tall * row)
        assert_almost_equal(box[2], 20.0 + 0.5 * tall * row - tall)
        assert_almost_equal(box[0], 10.0 - side)


def test_wrap() raises:
    var font = _boxes()
    # A character is one unit wide, so a line has five of them.
    var text = _text("HH HH HHHHHHH H", 1)
    text.wrap = 5.0
    var box = _box(text_strokes(text, font))
    # Three lines: "HH HH", the long word and "H".
    assert_almost_equal(box[1], 10.0 + 6.8)
    assert_almost_equal(box[2], 20.0 - 2.0 - 2.0 * 10.0 / 3.0)
    var drawing = Drawing()
    drawing.add(text.copy())
    var again = parse_dxf(write_dxf(drawing))
    assert_almost_equal(again.entities[0].wrap, 5.0)
    var image = placed_entity(text, scale_placement(v3(0, 0, 0), 2.0))
    assert_almost_equal(image.wrap, 10.0)


def test_drawing() raises:
    var font = _boxes()
    var drawing = Drawing()
    var block = drawing.block("Tag")
    var inner = _text("H", 0)
    inner.color = BLOCK_COLOR
    drawing.add_to_block(block, inner^)
    var insert = insert_entity(
        ZERO, block, v3(100, 0, 0), v3(2, 2, 2), Angle64(0, DEGREE64)
    )
    insert.color = 4
    insert.attributes.append(
        Attribute("A", "HH", v3(0, 0, 0), 1.0, Angle64(0, DEGREE64))
    )
    insert.attributes.append(
        Attribute("B", "H", v3(0, 0, 0), 0.0, Angle64(0, DEGREE64))
    )
    drawing.add(insert^)
    drawing.add(point_entity(ZERO, v3(0, 0, 0)))
    var strokes = drawing_text_strokes(drawing, font)
    assert_equal(len(strokes), 12)
    assert_equal(strokes[8].color, 4)
    assert_almost_equal(strokes[8].a.x, 120.0)
    drawing.entities[0].attributes[0].invisible = True
    assert_equal(len(drawing_text_strokes(drawing, font)), 4)
    drawing.att_mode = 2
    assert_equal(len(drawing_text_strokes(drawing, font)), 12)
    drawing.att_mode = 0
    assert_equal(len(drawing_text_strokes(drawing, font)), 4)
    drawing.att_mode = 1
    drawing.entities[0].attributes[0].invisible = False
    drawing.qtext_mode = True
    var boxes = drawing_text_strokes(drawing, font)
    assert_equal(len(boxes), 8)
    # A block that inserts itself has no end.
    drawing.add_to_block(
        block,
        insert_entity(
            ZERO, block, v3(0, 0, 0), v3(1, 1, 1), Angle64(0, DEGREE64)
        ),
    )
    with assert_raises(contains="nested too deep"):
        _ = drawing_text_strokes(drawing, font)


def test_text_goes_through_a_file() raises:
    var drawing = Drawing()
    drawing.add(_text("One", 6))
    var wide = _text("Two", 0)
    wide.scale = v3(0.8, 1.0, 1.0)
    drawing.add(wide^)
    var again = parse_dxf(write_dxf(drawing))
    assert_true(again.entities[0].anchor == TextAnchor(6))
    assert_true(again.entities[1].anchor == TextAnchor(0))
    assert_almost_equal(again.entities[1].scale.x, 0.8)
    # A paragraph with an anchor that is not known has its top left there.
    var odd = parse_dxf(
        "0\nSECTION\n2\nENTITIES\n0\nMTEXT\n8\n0\n10\n0\n20\n0\n40\n1\n"
        "71\n12\n1\nx\n0\nENDSEC\n0\nEOF\n"
    )
    assert_true(odd.entities[0].anchor == TextAnchor(1))


def test_mixed_paragraph() raises:
    var font = _boxes()
    var drawing = parse_dxf(
        "0\nSECTION\n2\nENTITIES\n0\nMTEXT\n10\n0\n20\n0\n40\n1\n71\n1\n"
        "1\n{\\H2;\\C1;H}{\\H1;\\C3;H}\n0\nEOF\n"
    )
    var strokes = text_strokes(drawing.entities[0], font)
    assert_equal(len(strokes), 8)
    assert_equal(strokes[0].color, 1)
    assert_equal(strokes[4].color, 3)
    var tall = strokes[0].a.y
    var short = strokes[4].a.y
    for index in range(4):
        if strokes[index].a.y > tall:
            tall = strokes[index].a.y
        if strokes[index].b.y > tall:
            tall = strokes[index].b.y
        if strokes[4 + index].a.y > short:
            short = strokes[4 + index].a.y
        if strokes[4 + index].b.y > short:
            short = strokes[4 + index].b.y
    assert_true(tall > short + 0.5)


def test_line_type_text() raises:
    var font = _boxes()
    var drawing = parse_dxf(
        "0\nSECTION\n2\nTABLES\n0\nTABLE\n2\nLTYPE\n"
        "0\nLTYPE\n2\nGas\n70\n0\n3\n\n72\n65\n73\n2\n40\n1\n"
        "49\n0.5\n49\n0\n74\n2\n75\n0\n46\n1\n50\n0\n44\n0\n45\n0\n9\nH\n"
        "0\nENDTAB\n0\nENDSEC\n0\nSECTION\n2\nENTITIES\n"
        "0\nLINE\n8\n0\n6\nGas\n10\n0\n20\n0\n11\n2\n21\n0\n0\nENDSEC\n0\nEOF\n"
    )
    assert_equal(len(drawing_text_strokes(Drawing(), font)), 0)
    var strokes = drawing_text_strokes(drawing, font)
    assert_true(len(strokes) > 0)
    var box = _box(strokes)
    assert_true(box[1] > box[0])
    # A line inside a translated and rotated INSERT must transform once.
    var inserted = parse_dxf(
        "0\nSECTION\n2\nTABLES\n0\nTABLE\n2\nLTYPE\n"
        "0\nLTYPE\n2\nGas\n70\n0\n3\n\n72\n65\n73\n2\n40\n1\n"
        "49\n0.5\n49\n0\n74\n2\n75\n0\n46\n1\n50\n0\n44\n0\n45\n0\n9\nH\n"
        "0\nENDTAB\n0\nENDSEC\n"
        "0\nSECTION\n2\nBLOCKS\n0\nBLOCK\n2\nB\n10\n0\n20\n0\n"
        "0\nLINE\n8\n0\n6\nGas\n10\n0\n20\n0\n11\n0.6\n21\n0\n"
        "0\nENDBLK\n0\nENDSEC\n"
        "0\nSECTION\n2\nENTITIES\n"
        "0\nINSERT\n8\n0\n2\nB\n10\n10\n20\n20\n50\n90\n"
        "0\nENDSEC\n0\nEOF\n"
    )
    var placed = drawing_text_strokes(inserted, font)
    assert_true(len(placed) > 0)
    var pbox = _box(placed)
    # Local mark starts at (0.5, 0); rotated 90 deg -> (0, 0.5), plus (10, 20).
    assert_true(pbox[0] > 8.5 and pbox[1] < 11.0)
    assert_true(pbox[2] > 20.4 and pbox[3] < 22.0)


def test_mixed_fonts() raises:
    var font = _boxes()
    var drawing = parse_dxf(
        "0\nSECTION\n2\nENTITIES\n0\nMTEXT\n10\n0\n20\n0\n40\n1\n71\n1\n"
        "1\n{\\fNarrow;H}{\\fWide;H}\n0\nEOF\n"
    )
    var one = _box(text_strokes(drawing.entities[0], font))
    var fonts = List[Font]()
    fonts.append(_wide())
    var names = List[String]()
    names.append("Wide")
    var mixed = _box(
        text_strokes(drawing.entities[0], font, fonts=fonts, names=names)
    )
    assert_true(mixed[1] > one[1] + 0.3)
    var drawn = drawing_text_strokes(drawing, font, fonts=fonts, names=names)
    assert_true(_box(drawn)[1] > one[1] + 0.3)
    with assert_raises(contains="Each extra font needs a name"):
        _ = text_strokes(
            drawing.entities[0], font, fonts=fonts, names=List[String]()
        )


def _append_ascii(mut data: List[UInt8], text: String):
    var raw = text.as_bytes()
    for index in range(len(raw)):
        data.append(raw[index])


def _append_le16(mut data: List[UInt8], value: Int):
    data.append(UInt8(value & 0xFF))
    data.append(UInt8((value >> 8) & 0xFF))


def _shape_file() -> List[UInt8]:
    """Return a shape file with one glyph: a line of length 4 to the right."""
    var data = List[UInt8]()
    _append_ascii(data, "AutoCAD-86 shapes 1.0\r\n")
    data.append(0x1A)
    _append_le16(data, 0)
    _append_le16(data, 1)
    _append_le16(data, 2)
    var rec0 = List[UInt8]()
    _append_ascii(rec0, "TEST")
    rec0.append(0)
    rec0.append(6)
    rec0.append(2)
    rec0.append(0)
    rec0.append(0)
    var rec1 = List[UInt8]()
    _append_ascii(rec1, "H")
    rec1.append(0)
    rec1.append(0x40)
    rec1.append(0)
    _append_le16(data, 0)
    _append_le16(data, len(rec0))
    _append_le16(data, 1)
    _append_le16(data, len(rec1))
    for index in range(len(rec0)):
        data.append(rec0[index])
    for index in range(len(rec1)):
        data.append(rec1[index])
    _append_ascii(data, "EOF")
    return data^


def test_shape_glyph() raises:
    var font = _boxes()
    var drawing = parse_dxf(
        "0\nSECTION\n2\nENTITIES\n0\nSHAPE\n10\n0\n20\n0\n40\n6\n2\nH\n0\nEOF\n"
    )
    assert_true(drawing.entities[0].shape)
    var named = drawing_text_strokes(drawing, font)
    assert_true(len(named) > 1)
    var drawn = drawing_text_strokes(drawing, font, 4, _shape_file())
    assert_equal(len(drawn), 1)
    assert_almost_equal(drawn[0].a.x, 0.0)
    assert_almost_equal(drawn[0].b.x, 4.0)
    var opened = open_shx_metrics(_shape_file())
    assert_true(Bool(opened))
    var strokes = shx_glyph_strokes(opened.value(), 1)
    assert_true(Bool(strokes))
    assert_equal(len(strokes.value()), 1)


def test_refusals() raises:
    var font = _boxes()
    with assert_raises(contains="Only a text"):
        _ = text_strokes(point_entity(ZERO, v3(0, 0, 0)), font)
    with assert_raises(contains="one stroke or more"):
        _ = text_strokes(_text("H", 0), font, 0)
    with assert_raises(contains="from 0 to 9"):
        _ = text_strokes(_text("H", 10), font)
    with assert_raises(contains="does not exist"):
        _ = text_strokes(_text("Z", 0), font)
    with assert_raises(contains="no capital letter"):
        _ = capital_height(_font('"A": {"ha": 5, "o": ""}'))
    var drawing = Drawing()
    with assert_raises(contains="from 0 to 9"):
        drawing.add(_text("H", -1))


def test_text_full_coverage() raises:
    var font = _boxes()
    # qtext with wrap, anchor != 0, empty text, and non-zero lines
    var qt = Drawing()
    qt.qtext_mode = True
    var m1 = _text("H H H H", 5)
    m1.paragraph = "{\\H10.0;H} H H H"
    m1.wrap = 3.0
    qt.add(m1^)
    var m2 = _text("", 0)
    qt.add(m2^)
    var hidden_l = qt.layer("Hid")
    qt.layers[hidden_l.value].off = True
    qt.add(_text("H", 0))
    qt.entities[len(qt.entities) - 1].layer = hidden_l
    # Insert with attribute in qtext_mode and normal mode, plus tilted block
    var qt_blk = qt.block("QTB")
    qt.add_to_block(qt_blk, _text("H", 0))
    var qt_ins = insert_entity(
        ZERO, qt_blk, v3(0, 0, 0), v3(1, 1, 1), Angle64(0, DEGREE64)
    )
    var attr = Attribute("TAG", "H", v3(0, 0, 0), 1.0, Angle64(0, DEGREE64))
    qt_ins.attributes.append(attr^)
    var attr_empty = Attribute(
        "TAG2", "", v3(0, 0, 0), 1.0, Angle64(0, DEGREE64)
    )
    qt_ins.attributes.append(attr_empty^)
    qt.add(qt_ins^)
    assert_true(len(drawing_text_strokes(qt, font)) > 0)
    qt.qtext_mode = False
    assert_true(len(drawing_text_strokes(qt, font)) > 0)

    # Shape entity: empty name, numeric name, non-digit '<48', missing glyph, above=0, empty glyph
    var sh_d = parse_dxf(
        "0\nSECTION\n2\nENTITIES\n"
        "0\nSHAPE\n10\n0\n20\n0\n40\n6\n2\n1\n"
        "0\nSHAPE\n10\n0\n20\n0\n40\n6\n2\nX\n"
        "0\nSHAPE\n10\n0\n20\n0\n40\n6\n2\nH\n"
        "0\nSHAPE\n10\n0\n20\n0\n40\n6\n2\n/\n"
        "0\nENDSEC\n0\nEOF\n"
    )
    var sh_font = _font(
        '"H": {"ha": 5, "o": "m 0 0 l 4 0 l 4 10 l 0 10"},'
        ' "?": {"ha": 5, "o": "m 0 0 l 4 0"}'
    )
    sh_d.entities[1].text = ""
    sh_d.entities[2].text = "HHH"
    assert_true(len(drawing_text_strokes(sh_d, sh_font, 4, _shape_file())) > 0)
    # shape file with empty glyph (0 strokes)
    var sf0 = List[UInt8]()
    _append_ascii(sf0, "AutoCAD-86 shapes 1.0\r\n")
    sf0.append(0x1A)
    _append_le16(sf0, 0)
    _append_le16(sf0, 1)
    _append_le16(sf0, 2)
    var r0 = List[UInt8]()
    _append_ascii(r0, "TEST")
    r0.extend([0, 6, 2, 0, 0])
    var r1 = List[UInt8]()
    _append_ascii(r1, "H")
    r1.extend([0, 0])
    _append_le16(sf0, 0)
    _append_le16(sf0, len(r0))
    _append_le16(sf0, 1)
    _append_le16(sf0, len(r1))
    sf0.extend(r0^)
    sf0.extend(r1^)
    _append_ascii(sf0, "EOF")
    assert_true(len(drawing_text_strokes(sh_d, sh_font, 4, sf0)) > 0)

    # Line type marks: shape mark (with and without shx), empty text mark, zero scale mark,
    # style matching, polyline with pline_gen=0, zero-length pattern, tilted insert, BLOCK_LINE
    var lt_d = Drawing()
    var ts = TextStyle("Tall")
    ts.width = 1.5
    lt_d.styles.append(ts^)
    var lt_shp = LineType("Shp")
    lt_shp.pattern = [0.5, 0.0]
    var m_none = LineMark()
    var m_shp = LineMark()
    m_shp.kind = 1
    m_shp.shape = 1
    lt_shp.marks.append(m_none.copy())
    lt_shp.marks.append(m_shp^)
    var shp_idx = len(lt_d.line_types)
    lt_d.line_types.append(lt_shp^)
    var lt_sty = LineType("Styled")
    lt_sty.pattern = [0.5, 0.0]
    var m_txt = LineMark()
    m_txt.kind = 2
    m_txt.text = "H"
    m_txt.style = "Tall"
    lt_sty.marks.append(m_none.copy())
    lt_sty.marks.append(m_txt^)
    var sty_idx = len(lt_d.line_types)
    lt_d.line_types.append(lt_sty^)
    var lt_zero = LineType("Zero")
    lt_zero.pattern = [0.0]
    var m_z = LineMark()
    m_z.kind = 2
    m_z.text = "H"
    lt_zero.marks.append(m_z^)
    var zero_idx = len(lt_d.line_types)
    lt_d.line_types.append(lt_zero^)
    var lt_nz = LineType("ZeroThenPos")
    lt_nz.pattern = [0.0, 0.5]
    var m_nz = LineMark()
    m_nz.kind = 2
    m_nz.text = "H"
    lt_nz.marks.append(m_nz^)
    var nz_idx = len(lt_d.line_types)
    lt_d.line_types.append(lt_nz^)
    var lt_nomark = LineType("NoMarks")
    lt_nomark.pattern = [0.5]
    var nm_idx = len(lt_d.line_types)
    lt_d.line_types.append(lt_nomark^)

    var l1 = line_entity(ZERO, v3(0, 0, 0), v3(2, 0, 0))
    l1.line_type = LineTypeId(shp_idx)
    lt_d.add(l1^)
    var pl = polyline_entity(
        ZERO,
        [v3(0, 0, 0), v3(0, 0, 0), v3(2, 0, 0), v3(4, 0, 0)],
        [0.0, 0.0, 0.0, 0.0],
        False,
    )
    pl.line_type = LineTypeId(sty_idx)
    pl.pline_gen = True
    lt_d.add(pl^)
    var pl_split = polyline_entity(
        ZERO, [v3(0, 0, 0), v3(2, 0, 0), v3(4, 0, 0)], [0.0, 0.0, 0.0], False
    )
    pl_split.line_type = LineTypeId(sty_idx)
    pl_split.pline_gen = False
    lt_d.add(pl_split^)
    var pl_end = polyline_entity(
        ZERO,
        [v3(0, 0, 0), v3(0, 0, 1.0), v3(0, 0, 1.0)],
        [0.0, 0.0, 0.0],
        False,
    )
    pl_end.line_type = LineTypeId(sty_idx)
    pl_end.pline_gen = True
    lt_d.add(pl_end^)
    var lt_empty = LineType("EmptyMark")
    var m_em = LineMark()
    m_em.kind = 2
    m_em.text = "H"
    lt_empty.marks.append(m_em^)
    var em_idx = len(lt_d.line_types)
    lt_d.line_types.append(lt_empty^)
    var l_em = line_entity(ZERO, v3(0, 0, 0), v3(1, 0, 0))
    l_em.line_type = LineTypeId(em_idx)
    lt_d.add(l_em^)
    # Deep nested inserts -> INSERT_DEPTH error
    var deep = Drawing()
    var prev_blk = deep.block("D0")
    for lvl in range(1, 20):
        var nb = deep.block("D" + String(lvl))
        deep.add_to_block(
            nb,
            insert_entity(
                ZERO, prev_blk, v3(0, 0, 0), v3(1, 1, 1), Angle64(0, DEGREE64)
            ),
        )
        prev_blk = nb
    deep.add(
        insert_entity(
            ZERO, prev_blk, v3(0, 0, 0), v3(1, 1, 1), Angle64(0, DEGREE64)
        )
    )
    with assert_raises(contains="nested too deep"):
        _ = drawing_text_strokes(deep, font)
    var lz = line_entity(ZERO, v3(0, 0, 0), v3(1, 0, 0))
    lz.line_type = LineTypeId(zero_idx)
    lt_d.add(lz^)
    var lnz = line_entity(ZERO, v3(0, 0, 0), v3(1, 0, 0))
    lnz.line_type = LineTypeId(nz_idx)
    lt_d.add(lnz^)
    var lnm = line_entity(ZERO, v3(0, 0, 0), v3(1, 0, 0))
    lnm.line_type = LineTypeId(nm_idx)
    lt_d.add(lnm^)
    var l_empty_chain = polyline_entity(ZERO, [v3(0, 0, 0)], [0.0], False)
    l_empty_chain.line_type = LineTypeId(sty_idx)
    lt_d.add(l_empty_chain^)
    var lfill = polyline_entity(
        ZERO, [v3(0, 0, 0), v3(1, 0, 0), v3(1, 1, 0)], [0.0, 0.0, 0.0], True
    )
    lfill.filled = True
    lt_d.add(lfill^)
    var blk = lt_d.block("BT")
    var bt_l = line_entity(ZERO, v3(0, 0, 0), v3(2, 0, 0))
    bt_l.line_type = BLOCK_LINE
    lt_d.add_to_block(blk, bt_l^)
    lt_d.add_to_block(blk, _text("H", 0))
    var ti = insert_entity(
        ZERO, blk, v3(0, 0, 0), v3(1, 1, 1), Angle64(0, DEGREE64)
    )
    ti.extrusion = v3(1, 0, 0)
    ti.line_type = LineTypeId(sty_idx)
    lt_d.add(ti^)

    _ = drawing_text_strokes(lt_d, font)
    _ = drawing_text_strokes(lt_d, font, 4, _shape_file())
    # Mark with zero scale and empty text
    lt_d.line_types[sty_idx].marks[1].scale = 0.0
    _ = drawing_text_strokes(lt_d, font)
    lt_d.line_types[sty_idx].marks[1].scale = 1.0
    lt_d.line_types[sty_idx].marks[1].text = ""
    _ = drawing_text_strokes(lt_d, font)
    # Missing shape glyph in mark
    lt_d.line_types[shp_idx].marks[1].shape = 99
    _ = drawing_text_strokes(lt_d, font, 4, _shape_file())
    # Empty styles list with styled text mark (text.mojo:655 False)
    var lt_ns = Drawing()
    var lt_ns_t = LineType("StyledNS")
    lt_ns_t.pattern = [0.5]
    var m_ns = LineMark()
    m_ns.kind = 2
    m_ns.text = "H"
    m_ns.style = "NoMatch"
    lt_ns_t.marks.append(m_ns^)
    var ns_idx = len(lt_ns.line_types)
    lt_ns.line_types.append(lt_ns_t^)
    var l_ns = line_entity(ZERO, v3(0, 0, 0), v3(1, 0, 0))
    l_ns.line_type = LineTypeId(ns_idx)
    lt_ns.add(l_ns^)
    lt_ns.styles.clear()
    _ = drawing_text_strokes(lt_ns, font)
    # Empty tilted block (text.mojo:893 False)
    var eb = lt_d.block("EB")
    var ebi = insert_entity(
        ZERO, eb, v3(0, 0, 0), v3(1, 1, 1), Angle64(0, DEGREE64)
    )
    ebi.extrusion = v3(1, 0, 0)
    lt_d.add(ebi^)
    # 3-segment polyline rounding past length (hits _chain_at t > 1.0 & left > reach)
    var lt_rnd = LineType("Round")
    lt_rnd.pattern = [0.9]
    var m_rnd = LineMark()
    m_rnd.kind = 2
    m_rnd.text = "H"
    lt_rnd.marks.append(m_rnd^)
    var rnd_idx = len(lt_d.line_types)
    lt_d.line_types.append(lt_rnd^)
    var pl_rnd = polyline_entity(
        ZERO,
        [v3(0, 0, 0), v3(0.3, 0, 0), v3(0.6, 0, 0), v3(0.9, 0, 0)],
        [0.0, 0.0, 0.0, 0.0],
        False,
    )
    pl_rnd.line_type = LineTypeId(rnd_idx)
    pl_rnd.pline_gen = True
    lt_d.add(pl_rnd^)
    var lzero_pl = line_entity(ZERO, v3(0, 0, 0), v3(0, 0, 0))
    lzero_pl.line_type = LineTypeId(rnd_idx)
    lt_d.add(lzero_pl^)
    var lhatch = parse_dxf(
        "0\nSECTION\n2\nENTITIES\n0\nHATCH\n62\n1\n91\n1\n92\n2\n72\n0\n73\n1\n93\n3\n"
        "10\n0\n20\n0\n10\n1\n20\n0\n10\n0\n20\n1\n0\nENDSEC\n0\nEOF\n"
    )
    if len(lhatch.entities) > 0:
        lt_d.add(lhatch.entities[0].copy())
    # turns >= 20000 cap (text.mojo:709 cond 1 False)
    var lt_cap = LineType("Cap")
    lt_cap.pattern = [0.0001]
    var m_cap = LineMark()
    m_cap.kind = 0
    lt_cap.marks.append(m_cap^)
    var cap_idx = len(lt_d.line_types)
    lt_d.line_types.append(lt_cap^)
    var l_cap = line_entity(ZERO, v3(0, 0, 0), v3(2.0002, 0, 0))
    l_cap.line_type = LineTypeId(cap_idx)
    lt_d.add(l_cap^)
    _ = drawing_text_strokes(lt_d, font)
    # Zero line scale
    lt_d.line_scale = 0.0
    _ = drawing_text_strokes(lt_d, font)


def _shx_rec(name: String, body: List[UInt8]) -> List[UInt8]:
    var r = List[UInt8]()
    var nb = name.as_bytes()
    for i in range(len(nb)):
        r.append(nb[i])
    r.append(0)
    for i in range(len(body)):
        r.append(body[i])
    r.append(0)
    return r^


def _build_legacy_shx(
    ids: List[Int],
    recs: List[List[UInt8]],
    ver_ch: String = "0",
    hdr_min: Int = -1,
    hdr_max: Int = -1,
    eof_text: String = "EOF",
) -> List[UInt8]:
    var b = List[UInt8]()
    _append_ascii(b, "AutoCAD-86 shapes 1." + ver_ch + "\r\n")
    b.append(0x1A)
    var lo = ids[0] if hdr_min < 0 else hdr_min
    var hi = ids[len(ids) - 1] if hdr_max < 0 else hdr_max
    _append_le16(b, lo)
    _append_le16(b, hi)
    _append_le16(b, len(ids))
    for i in range(len(ids)):
        _append_le16(b, ids[i])
        _append_le16(b, len(recs[i]))
    for i in range(len(recs)):
        for k in range(len(recs[i])):
            b.append(recs[i][k])
    _append_ascii(b, eof_text)
    return b^


def _build_unifont_shx(
    ids: List[Int],
    recs: List[List[UInt8]],
    def_mode: Int = 0,
    def_above: Int = 6,
    def_enc: Int = 0,
    def_zero: Int = 0,
) -> List[UInt8]:
    var b = List[UInt8]()
    _append_ascii(b, "AutoCAD-86 unifont 1.0\r\n")
    b.append(0x1A)
    _append_le16(b, len(ids))
    for i in range(len(ids)):
        _append_le16(b, ids[i])
        _append_le16(b, len(recs[i]))
        for k in range(len(recs[i])):
            b.append(recs[i][k])
    _ = def_mode
    _ = def_above
    _ = def_enc
    _ = def_zero
    return b^


def test_shx_full_coverage() raises:
    # 1) shx_indexed_name error & success paths
    assert_equal(shx_indexed_name(List[UInt8](), 1), "")
    var ok_rec = _shx_rec("BOX", [0x40])
    var ids1: List[Int] = [1]
    var recs1 = List[List[UInt8]]()
    recs1.append(ok_rec.copy())
    assert_equal(
        shx_indexed_name(_build_legacy_shx(ids1, recs1, "1"), 1), "BOX"
    )
    assert_equal(shx_indexed_name(_build_legacy_shx(ids1, recs1, "2"), 1), "")
    assert_equal(
        shx_indexed_name(_build_legacy_shx(ids1, recs1, "0", hdr_min=9), 1), ""
    )
    assert_equal(
        shx_indexed_name(
            _build_legacy_shx(ids1, recs1, "0", eof_text="BAD"), 1
        ),
        "",
    )
    # dup id, non-printable, spaces-only, unresolved
    var dup_ids: List[Int] = [1, 1]
    var dup_recs = List[List[UInt8]]()
    dup_recs.append(ok_rec.copy())
    dup_recs.append(ok_rec.copy())
    assert_equal(shx_indexed_name(_build_legacy_shx(dup_ids, dup_recs), 1), "")
    var np_recs = List[List[UInt8]]()
    np_recs.append(_shx_rec("\x01", [0x40]))
    assert_equal(shx_indexed_name(_build_legacy_shx(ids1, np_recs), 1), "")
    var sp_recs = List[List[UInt8]]()
    sp_recs.append(_shx_rec("   ", [0x40]))
    assert_equal(shx_indexed_name(_build_legacy_shx(ids1, sp_recs), 1), "")
    var un_recs = List[List[UInt8]]()
    un_recs.append(_shx_rec("UNRESOLVED_SHAPE", [0x40]))
    assert_equal(shx_indexed_name(_build_legacy_shx(ids1, un_recs), 1), "")
    var nz_recs = List[List[UInt8]]()
    var bad_end: List[UInt8] = [0x41, 0x42]
    nz_recs.append(bad_end^)
    assert_equal(shx_indexed_name(_build_legacy_shx(ids1, nz_recs), 1), "")

    # 2) read_drawing_font & resolve_shape_name (no path, absolute, drive letter, missing)
    assert_false(Bool(read_drawing_font("", "", List[String]())))
    assert_false(Bool(read_drawing_font("", "C:bad.shx", List[String]())))
    assert_false(
        Bool(read_drawing_font("a/b/c.dwg", "/abs/font.shx", List[String]()))
    )
    assert_false(
        Bool(
            read_drawing_font(
                "a\\b\\c.dwg", "C:\\abs\\font.shx", List[String]()
            )
        )
    )
    assert_false(
        Bool(read_drawing_font("dir/d.dwg", "sub/missing.shx", ["other"]))
    )
    assert_equal(resolve_shape_name("", "missing.shx", 1, List[String]()), "")
    assert_equal(path_leaf("dir/sub\\f.shx"), "f.shx")

    # 3) open_shx_metrics: unifont + legacy validation failures
    assert_false(Bool(open_shx_metrics(List[UInt8]())))
    var u_hdr = _shx_rec("U", [6, 2, 0, 0, 0])
    var u_g1 = _shx_rec("A", [0x40])
    var u_ids: List[Int] = [0, 1]
    var u_recs = List[List[UInt8]]()
    u_recs.append(u_hdr.copy())
    u_recs.append(u_g1.copy())
    var uni = open_shx_metrics(_build_unifont_shx(u_ids, u_recs))
    assert_true(Bool(uni))
    assert_equal(shx_named_glyph(uni.value(), "a"), 1)
    assert_equal(shx_named_glyph(uni.value(), "NOPE"), -1)
    assert_true(Bool(measure_shx_glyph(uni.value(), 1)))
    assert_false(Bool(measure_shx_glyph(uni.value(), -1)))
    assert_false(Bool(measure_shx_glyph(ShxMetricsFont(), 1)))
    assert_false(Bool(shx_glyph_strokes(uni.value(), -1)))
    assert_false(Bool(shx_glyph_strokes(uni.value(), 0)))
    assert_false(Bool(shx_glyph_strokes(uni.value(), 99)))
    # bad unifont: wrong def len, above=0, bad enc
    var u_bad1 = List[List[UInt8]]()
    u_bad1.append(_shx_rec("U", [6, 2, 0]))
    u_bad1.append(u_g1.copy())
    assert_false(Bool(open_shx_metrics(_build_unifont_shx(u_ids, u_bad1))))
    var u_bad2 = List[List[UInt8]]()
    u_bad2.append(_shx_rec("U", [0, 2, 0, 0, 0]))
    u_bad2.append(u_g1.copy())
    assert_false(Bool(open_shx_metrics(_build_unifont_shx(u_ids, u_bad2))))
    var u_bad3 = List[List[UInt8]]()
    u_bad3.append(_shx_rec("U", [6, 2, 0, 1, 0]))
    u_bad3.append(u_g1.copy())
    assert_false(Bool(open_shx_metrics(_build_unifont_shx(u_ids, u_bad3))))
    var u_bad4 = List[List[UInt8]]()
    u_bad4.append(_shx_rec("U", [6, 2, 0, 0, 3]))
    u_bad4.append(u_g1.copy())
    assert_false(Bool(open_shx_metrics(_build_unifont_shx(u_ids, u_bad4))))
    # legacy: id[0]!=0, descending id, count<2, last_id mismatch
    var l_hdr = _shx_rec("L", [6, 2, 0])
    var l1_ids: List[Int] = [0]
    var l1_recs = List[List[UInt8]]()
    l1_recs.append(l_hdr.copy())
    assert_false(Bool(open_shx_metrics(_build_legacy_shx(l1_ids, l1_recs))))
    var l_nz_ids: List[Int] = [1, 2]
    var l_nz_recs = List[List[UInt8]]()
    l_nz_recs.append(l_hdr.copy())
    l_nz_recs.append(u_g1.copy())
    assert_false(
        Bool(
            open_shx_metrics(_build_legacy_shx(l_nz_ids, l_nz_recs, hdr_min=0))
        )
    )
    var l_desc_ids: List[Int] = [0, 2, 1]
    var l_desc_recs = List[List[UInt8]]()
    l_desc_recs.append(l_hdr.copy())
    l_desc_recs.append(u_g1.copy())
    l_desc_recs.append(u_g1.copy())
    assert_false(
        Bool(open_shx_metrics(_build_legacy_shx(l_desc_ids, l_desc_recs)))
    )
    var l_hi_ids: List[Int] = [0, 5]
    var l_hi_recs = List[List[UInt8]]()
    l_hi_recs.append(l_hdr.copy())
    l_hi_recs.append(u_g1.copy())
    assert_false(
        Bool(
            open_shx_metrics(_build_legacy_shx(l_hi_ids, l_hi_recs, hdr_max=9))
        )
    )

    # 4) Rich legacy SHX covering ALL opcodes:
    #    1(down), 2(up), 3(div), 4(mul), 5(push), 6(pop), 7(subshape), 8(xy), 9(poly xy),
    #    10(octant arc CCW/CW/full), 11(frac arc), 12(bulge +/-), 13(poly bulge), 14(skip), 15(fail)
    var g_sub = _shx_rec("SUB", [0x20])
    var g_all_ops = _shx_rec(
        "ALL",
        [
            5,
            2,
            0x20,
            1,
            8,
            4,
            2,
            9,
            2,
            0,
            0,
            3,
            0,
            0,
            4,
            2,
            3,
            2,
            7,
            1,
            12,
            4,
            0,
            64,
            12,
            4,
            0,
            0xC0,
            13,
            4,
            0,
            64,
            0,
            0,
            10,
            4,
            0x02,
            10,
            4,
            0x82,
            10,
            4,
            0x00,
            10,
            4,
            0x80,
            11,
            10,
            20,
            0,
            4,
            0x13,
            14,
            0x20,
            6,
        ],
    )
    var g_bad_pop = _shx_rec("BP", [6])
    var g_bad_div0 = _shx_rec("BD", [3, 0])
    var g_bad_op15 = _shx_rec("BO", [15])
    var g_bad_rad = _shx_rec("BR", [10, 0, 0x02])
    var g_bad_bulge = _shx_rec("BB", [12, 4, 0, 0x80])
    var g_bad_bulge0 = _shx_rec("BB0", [12, 0, 0, 32])
    var g_bad_skip2 = _shx_rec("BS", [14, 14, 0x20])
    var g_unbal = _shx_rec("UB", [5, 0x20])
    var g_rec_ids: List[Int] = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10]
    var g_recs = List[List[UInt8]]()
    g_recs.append(l_hdr.copy())
    g_recs.append(g_sub.copy())
    g_recs.append(g_all_ops.copy())
    g_recs.append(g_bad_pop.copy())
    g_recs.append(g_bad_div0.copy())
    g_recs.append(g_bad_op15.copy())
    g_recs.append(g_bad_rad.copy())
    g_recs.append(g_bad_bulge.copy())
    g_recs.append(g_bad_bulge0.copy())
    g_recs.append(g_bad_skip2.copy())
    g_recs.append(g_unbal.copy())
    var rich = open_shx_metrics(_build_legacy_shx(g_rec_ids, g_recs))
    assert_true(Bool(rich))
    assert_true(Bool(shx_glyph_strokes(rich.value(), 2)))
    for bad_id in range(3, 11):
        assert_false(Bool(shx_glyph_strokes(rich.value(), bad_id)))

    # 5) Remaining SHX edge cases: stack overflow, scale bounds, recursion, truncated ops, op=11 CW/CCW
    var s_ov = List[UInt8]()
    for _ in range(33):
        s_ov.append(UInt8(5))
    var g_ov = _shx_rec("OV", s_ov)
    var g_sc_hi = _shx_rec(
        "SH", [4, 255, 4, 255, 4, 255, 4, 255, 4, 255, 4, 255]
    )
    var g_sc_lo = _shx_rec(
        "SL", [3, 255, 3, 255, 3, 255, 3, 255, 3, 255, 3, 255]
    )
    var g_rec_loop = _shx_rec("RL", [7, 4])
    var g_op9_tr = _shx_rec("T9", [9, 1])
    var g_op13_tr = _shx_rec("T13", [13, 1, 1])
    var g_op8_tr = _shx_rec("T8", [8, 1])
    var g_op11_cw = _shx_rec(
        "A11",
        [
            11,
            10,
            20,
            0,
            4,
            0x93,
            11,
            10,
            20,
            0,
            4,
            0x80,
            11,
            10,
            20,
            0,
            0,
            0x13,
        ],
    )
    var g_op14_end = _shx_rec("S14", [14])
    var g_neg_x = _shx_rec("NX", [8, 0xFC, 0])
    var g_bad_y = _shx_rec("NY", [8, 4, 4])
    var g_bad_sc = _shx_rec("NS", [4, 2, 0x20])
    var g_sub_miss = _shx_rec("SM", [7, 99])
    var g_ids2: List[Int] = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13]
    var g_r2 = List[List[UInt8]]()
    g_r2.append(l_hdr.copy())
    g_r2.append(g_ov.copy())
    g_r2.append(g_sc_hi.copy())
    g_r2.append(g_sc_lo.copy())
    g_r2.append(g_rec_loop.copy())
    g_r2.append(g_op9_tr.copy())
    g_r2.append(g_op13_tr.copy())
    g_r2.append(g_op8_tr.copy())
    g_r2.append(g_op11_cw.copy())
    g_r2.append(g_op14_end.copy())
    g_r2.append(g_neg_x.copy())
    g_r2.append(g_bad_y.copy())
    g_r2.append(g_bad_sc.copy())
    g_r2.append(g_sub_miss.copy())
    var r2 = open_shx_metrics(_build_legacy_shx(g_ids2, g_r2))
    assert_true(Bool(r2))
    for bid in range(1, 10):
        assert_false(Bool(shx_glyph_strokes(r2.value(), bid)))
    assert_false(Bool(shx_glyph_strokes(r2.value(), 13)))
    assert_false(Bool(measure_shx_glyph(r2.value(), 10)))
    assert_false(Bool(measure_shx_glyph(r2.value(), 11)))
    assert_false(Bool(measure_shx_glyph(r2.value(), 12)))
    # shx_glyph_strokes with op=11 CW & CCW + unifont subshape op=7 (2 bytes)
    var g_cw = _shx_rec(
        "CW",
        [
            11,
            10,
            20,
            0,
            4,
            0x93,
            11,
            10,
            20,
            0,
            4,
            0x13,
            10,
            4,
            0x72,
            10,
            4,
            0xF2,
            12,
            0xFC,
            0,
            0xC0,
        ],
    )
    var g_cw_ids: List[Int] = [0, 1]
    var g_cw_r = List[List[UInt8]]()
    g_cw_r.append(l_hdr.copy())
    g_cw_r.append(g_cw.copy())
    var r_cw = open_shx_metrics(_build_legacy_shx(g_cw_ids, g_cw_r))
    assert_true(Bool(r_cw))
    assert_true(Bool(shx_glyph_strokes(r_cw.value(), 1)))
    # unifont with 2-byte subshape call (op=7)
    var u_s = _shx_rec("S", [0x20])
    var u_c = _shx_rec("C", [7, 0, 1, 7, 0, 99])
    var u_c_ids: List[Int] = [0, 1, 2]
    var u_c_r = List[List[UInt8]]()
    u_c_r.append(u_hdr.copy())
    u_c_r.append(u_s.copy())
    u_c_r.append(u_c.copy())
    var u2 = open_shx_metrics(_build_unifont_shx(u_c_ids, u_c_r))
    assert_true(Bool(u2))
    assert_false(Bool(shx_glyph_strokes(u2.value(), 2)))
    # shx_indexed_name negative cases: bad version, bad count, hdr mismatch, dup id, ctrl char, spaces, UNRESOLVED_SHAPE, bad EOF
    var idx_ok_ids: List[Int] = [1]
    var idx_ok_r = List[List[UInt8]]()
    idx_ok_r.append(_shx_rec("BOLT", []))
    var idx_ok = _build_legacy_shx(idx_ok_ids, idx_ok_r)
    assert_equal(shx_indexed_name(idx_ok, 1), "BOLT")
    assert_equal(shx_indexed_name(idx_ok, 9), "")
    var idx_bad_eof = idx_ok.copy()
    idx_bad_eof[len(idx_bad_eof) - 1] = UInt8(ord("X"))
    assert_equal(shx_indexed_name(idx_bad_eof, 1), "")
    var idx_bad_ver = idx_ok.copy()
    idx_bad_ver[20] = UInt8(ord("9"))
    assert_equal(shx_indexed_name(idx_bad_ver, 1), "")
    var idx_bad_min = idx_ok.copy()
    idx_bad_min[24] = 99
    assert_equal(shx_indexed_name(idx_bad_min, 1), "")
    var idx_dup_ids: List[Int] = [1, 1]
    var idx_dup_r = List[List[UInt8]]()
    idx_dup_r.append(_shx_rec("A", []))
    idx_dup_r.append(_shx_rec("B", []))
    assert_equal(
        shx_indexed_name(_build_legacy_shx(idx_dup_ids, idx_dup_r), 1), ""
    )
    var idx_ctrl_r = List[List[UInt8]]()
    idx_ctrl_r.append(_shx_rec("\x01", []))
    assert_equal(
        shx_indexed_name(_build_legacy_shx(idx_ok_ids, idx_ctrl_r), 1), ""
    )
    var idx_sp_r = List[List[UInt8]]()
    idx_sp_r.append(_shx_rec("   ", []))
    assert_equal(
        shx_indexed_name(_build_legacy_shx(idx_ok_ids, idx_sp_r), 1), ""
    )
    var idx_unres_r = List[List[UInt8]]()
    idx_unres_r.append(_shx_rec("UNRESOLVED_SHAPE", []))
    assert_equal(
        shx_indexed_name(_build_legacy_shx(idx_ok_ids, idx_unres_r), 1), ""
    )
    var idx_0 = idx_ok.copy()
    idx_0[28] = 0
    idx_0[29] = 0
    assert_equal(shx_indexed_name(idx_0, 1), "")
    # read_drawing_font + resolve_shape_name (missing + relative + absolute + drive path + existing file)
    var empty_dirs = List[String]()
    assert_false(Bool(read_drawing_font("d/a.dwg", "missing.shx", empty_dirs)))
    assert_equal(
        resolve_shape_name("d/a.dwg", "missing.shx", 1, empty_dirs), ""
    )
    assert_false(
        Bool(read_drawing_font("d/a.dwg", "sub/missing.shx", empty_dirs))
    )
    assert_false(
        Bool(read_drawing_font("d/a.dwg", "/abs/missing.shx", empty_dirs))
    )
    assert_false(
        Bool(read_drawing_font("d/a.dwg", "C:\\abs\\missing.shx", empty_dirs))
    )
    assert_equal(path_leaf("a\\b/c.shx"), "c.shx")
    var dirs: List[String] = ["/tmp"]
    Path("/tmp/gdt_idx_cov.shx").write_bytes(idx_ok)
    assert_equal(
        resolve_shape_name("a.dwg", "gdt_idx_cov.shx", 1, dirs), "BOLT"
    )
    assert_true(
        Bool(read_drawing_font("/tmp/a.dwg", "gdt_idx_cov.shx", empty_dirs))
    )
    # 6) Extra SHX branch/MC-DC coverage:
    # _matches_ascii short data, non-EOF/short indexed, bad header/footer/count,
    # unifont bad counts/mode/def, negative bulge, CW wrap, budget, shx_named_glyph errors
    assert_equal(shx_indexed_name([UInt8(ord("A"))], 1), "")
    var idx_short_s: List[UInt8] = [
        0x41,
        0x75,
        0x74,
        0x6F,
        0x43,
        0x41,
        0x44,
        0x2D,
        0x38,
        0x36,
        0x20,
        0x73,
        0x68,
        0x61,
        0x70,
        0x65,
        0x73,
        0x20,
        0x31,
        0x2E,
        0x30,
        13,
        10,
        0x1A,
        0,
        0,
        0,
        0,
        1,
        0,
        0,
        0,
        0,
    ]
    assert_equal(shx_indexed_name(idx_short_s, 1), "")
    var idx_ver1 = idx_ok.copy()
    idx_ver1[20] = UInt8(ord("1"))
    assert_equal(shx_indexed_name(idx_ver1, 1), "BOLT")
    var idx_bad_nz = idx_ok.copy()
    idx_bad_nz[len(idx_bad_nz) - 4] = 1
    assert_equal(shx_indexed_name(idx_bad_nz, 1), "")
    var idx_no_zero = idx_ok.copy()
    for i in range(34, len(idx_no_zero) - 3):
        idx_no_zero[i] = UInt8(ord("A"))
    assert_equal(shx_indexed_name(idx_no_zero, 1), "")
    var idx_big_cnt = idx_ok.copy()
    idx_big_cnt[28] = 0xFF
    idx_big_cnt[29] = 0x7F
    assert_equal(shx_indexed_name(idx_big_cnt, 1), "")
    var idx_bad_max = idx_ok.copy()
    idx_bad_max[26] = 99
    assert_equal(shx_indexed_name(idx_bad_max, 1), "")
    var idx_bad_hdr = idx_ok.copy()
    idx_bad_hdr[0] = UInt8(ord("X"))
    assert_equal(shx_indexed_name(idx_bad_hdr, 1), "")
    # read_drawing_font directory error + empty leaf + ":" in leaf + backslash
    assert_false(Bool(read_drawing_font("d/a.dwg", "", empty_dirs)))
    assert_false(Bool(read_drawing_font("d/a.dwg", "a:b.shx", empty_dirs)))
    assert_false(Bool(read_drawing_font("d/a.dwg", "\\abs\\x.shx", empty_dirs)))
    assert_false(Bool(read_drawing_font("d/a.dwg", "gdt_dir", ["/tmp"])))
    assert_true(len(read_drawing_font("d/a.dwg", "tmp", ["/"]).value()) == 0)
    # open_shx_metrics negative cases
    var u_bad_cnt = _build_unifont_shx(
        [0, 1], [u_hdr.copy(), _shx_rec("A", [])]
    )
    u_bad_cnt[25] = 0xFF
    u_bad_cnt[26] = 0x7F
    assert_false(Bool(open_shx_metrics(u_bad_cnt)))
    var l_bad_cnt = _build_legacy_shx([0, 1], [l_hdr.copy(), _shx_rec("A", [])])
    l_bad_cnt[28] = 0xFF
    l_bad_cnt[29] = 0x7F
    assert_false(Bool(open_shx_metrics(l_bad_cnt)))
    var l_bad_min = _build_legacy_shx([0, 1], [l_hdr.copy(), _shx_rec("A", [])])
    l_bad_min[24] = 1
    assert_false(Bool(open_shx_metrics(l_bad_min)))
    var l_bad_max = _build_legacy_shx([0, 1], [l_hdr.copy(), _shx_rec("A", [])])
    l_bad_max[26] = 99
    assert_false(Bool(open_shx_metrics(l_bad_max)))
    var l_bad_eof = _build_legacy_shx([0, 1], [l_hdr.copy(), _shx_rec("A", [])])
    l_bad_eof[len(l_bad_eof) - 1] = UInt8(ord("X"))
    assert_false(Bool(open_shx_metrics(l_bad_eof)))
    var l_ver1 = _build_legacy_shx([0, 1], [l_hdr.copy(), _shx_rec("A", [])])
    l_ver1[20] = UInt8(ord("1"))
    assert_true(Bool(open_shx_metrics(l_ver1)))
    var u_bad_nz = _build_unifont_shx([0, 1], [u_hdr.copy(), _shx_rec("A", [])])
    u_bad_nz[len(u_bad_nz) - 1] = 1
    assert_false(Bool(open_shx_metrics(u_bad_nz)))
    var u_no_zero = _build_unifont_shx(
        [0, 1], [u_hdr.copy(), [UInt8(ord("A")), UInt8(ord("B")), 0]]
    )
    assert_false(Bool(open_shx_metrics(u_no_zero)))
    var u_trail = _build_unifont_shx([0, 1], [u_hdr.copy(), _shx_rec("A", [])])
    u_trail.append(0)
    assert_false(Bool(open_shx_metrics(u_trail)))
    var u_short_rec = _build_unifont_shx(
        [0, 1], [u_hdr.copy(), _shx_rec("A", [])]
    )
    _ = u_short_rec.pop()
    assert_false(Bool(open_shx_metrics(u_short_rec)))
    var u_len1 = _build_unifont_shx([0, 1], [u_hdr.copy(), [0]])
    assert_false(Bool(open_shx_metrics(u_len1)))
    var u_bad_mode = u_hdr.copy()
    u_bad_mode[len(u_bad_mode) - 4] = 1
    assert_false(
        Bool(
            open_shx_metrics(
                _build_unifont_shx(
                    [0, 1], [u_bad_mode.copy(), _shx_rec("A", [])]
                )
            )
        )
    )
    var u_bad_mode2 = u_hdr.copy()
    u_bad_mode2[len(u_bad_mode2) - 4] = 2
    assert_true(
        Bool(
            open_shx_metrics(
                _build_unifont_shx(
                    [0, 1], [u_bad_mode2.copy(), _shx_rec("A", [])]
                )
            )
        )
    )
    var u_bad_enc = u_hdr.copy()
    u_bad_enc[len(u_bad_enc) - 2] = 9
    assert_false(
        Bool(
            open_shx_metrics(
                _build_unifont_shx(
                    [0, 1], [u_bad_enc.copy(), _shx_rec("A", [])]
                )
            )
        )
    )
    var l_bad_nz_hdr = _build_legacy_shx(
        [0, 1], [l_hdr.copy(), _shx_rec("A", [])]
    )
    l_bad_nz_hdr[24] = 0
    # missing glyph between ids, op=13 bad bulge=-128, up move (y > max_y), CW arc wrapping past 0, budget exhaustion
    var ex_ids: List[Int] = [0, 1, 3, 4, 5, 6, 7]
    var ex_r = List[List[UInt8]]()
    ex_r.append(l_hdr.copy())
    ex_r.append(_shx_rec("UP", [8, 4, 6, 12, 4, 0, 0xA0, 11, 0, 0, 0, 4, 0x95]))
    ex_r.append(_shx_rec("BB", [13, 1, 0, 0x80, 0, 0]))
    ex_r.append(_shx_rec("TB", [13, 1, 0]))
    ex_r.append(_shx_rec("N1", [7, 6, 7, 6]))
    ex_r.append(_shx_rec("N2", [7, 7, 7, 7]))
    ex_r.append(_shx_rec("N3", [8, 1, 0]))
    var ex_font = open_shx_metrics(_build_legacy_shx(ex_ids, ex_r))
    assert_true(Bool(ex_font))
    assert_true(Bool(shx_glyph_strokes(ex_font.value(), 1)))
    assert_false(Bool(shx_glyph_strokes(ex_font.value(), 2)))  # id > glyph
    assert_false(Bool(shx_glyph_strokes(ex_font.value(), 3)))  # bulge=-128
    assert_false(Bool(shx_glyph_strokes(ex_font.value(), 4)))  # op=13 truncated
    # test shx_named_glyph / _shx_exec with corrupted font
    var bad_f = ShxMetricsFont()
    bad_f.data = [UInt8(0)]
    bad_f.count = 1
    bad_f.records = 0
    bad_f.end = 1
    assert_equal(shx_named_glyph(bad_f, "A"), -1)
    assert_false(Bool(shx_glyph_strokes(bad_f, 1)))
    # test measure_shx_glyph & shx_glyph_strokes with glyph > 0xFFFF and empty font
    assert_false(Bool(measure_shx_glyph(ex_font.value(), 0x10000)))
    assert_false(Bool(shx_glyph_strokes(ex_font.value(), 0x10000)))
    assert_false(Bool(shx_glyph_strokes(ShxMetricsFont(), 1)))
    assert_false(Bool(measure_shx_glyph(ShxMetricsFont(), 1)))
    # 7) Final SHX branch/MC-DC flips
    # y < min_y (229), CW arc end_oct wrap (648), budget exhaustion (500), bad_f no-zero (515, 704)
    var g_dn_ids: List[Int] = [0, 1, 2, 3, 4]
    var g_dn_r = List[List[UInt8]]()
    g_dn_r.append(l_hdr.copy())
    g_dn_r.append(
        _shx_rec(
            "DN",
            [
                8,
                2,
                0xFA,
                11,
                0,
                0,
                0,
                4,
                0x93,
                11,
                0,
                0,
                0,
                4,
                0x13,
                10,
                4,
                0x82,
            ],
        )
    )
    # Nested binary call tree to exhaust 262144 budget (depth 15 -> 2^15 calls)
    g_dn_r.append(_shx_rec("B0", [7, 3, 7, 3, 7, 3, 7, 3]))
    g_dn_r.append(_shx_rec("B1", [7, 4, 7, 4, 7, 4, 7, 4]))
    g_dn_r.append(_shx_rec("B2", [7, 2, 7, 2]))
    var dn_font = open_shx_metrics(_build_legacy_shx(g_dn_ids, g_dn_r))
    assert_true(Bool(dn_font))
    assert_true(Bool(shx_glyph_strokes(dn_font.value(), 1)))
    assert_false(Bool(shx_glyph_strokes(dn_font.value(), 2)))
    # bad_f with valid _next but no zero terminator in name (covers 515, 704)
    var noz_f = ShxMetricsFont()
    noz_f.data = [UInt8(1), 0, 2, 0, 0x41, 0x41]
    noz_f.count = 1
    noz_f.records = 4
    noz_f.end = 6
    assert_equal(shx_named_glyph(noz_f, "A"), -1)
    assert_false(Bool(shx_glyph_strokes(noz_f, 1)))
    # shx_indexed_name MC-DC flips on lines 51, 73, 85, 87, 92, 94, 99
    var bad_cr = idx_ok.copy()
    bad_cr[21] = 0
    assert_equal(shx_indexed_name(bad_cr, 1), "")
    var bad_lf = idx_ok.copy()
    bad_lf[22] = 0
    assert_equal(shx_indexed_name(bad_lf, 1), "")
    var bad_eof1a = idx_ok.copy()
    bad_eof1a[23] = 0
    assert_equal(shx_indexed_name(bad_eof1a, 1), "")
    var bad_len1 = _build_legacy_shx([1], [[UInt8(0)]])
    assert_equal(shx_indexed_name(bad_len1, 1), "")
    var bad_len_hi = idx_ok.copy()
    bad_len_hi[32] = 0xFF
    bad_len_hi[33] = 0x00
    assert_equal(shx_indexed_name(bad_len_hi, 1), "")
    var bad_no_z_name = _build_legacy_shx(
        [1], [[UInt8(ord("A")), UInt8(ord("B")), 0]]
    )
    assert_equal(shx_indexed_name(bad_no_z_name, 1), "")
    var bad_hi_ch = _build_legacy_shx([1], [_shx_rec("A\x7F", [])])
    assert_equal(shx_indexed_name(bad_hi_ch, 1), "")
    var long_name = List[UInt8]()
    for _ in range(256):
        long_name.append(UInt8(ord("A")))
    long_name.append(0)
    long_name.append(0)
    assert_equal(
        shx_indexed_name(_build_legacy_shx([1], [long_name.copy()]), 1), ""
    )
    var bad_unres16 = _build_legacy_shx([1], [_shx_rec("ABCDEFGHIJKLMNOP", [])])
    assert_equal(shx_indexed_name(bad_unres16, 1), "ABCDEFGHIJKLMNOP")
    var idx_trail = idx_ok.copy()
    idx_trail.append(0)
    assert_equal(shx_indexed_name(idx_trail, 1), "")
    # open_shx_metrics MC-DC flips on lines 281, 292, 398, 519, 537, 547, 551, 559
    var u_bad_1a = _build_unifont_shx([0, 1], [u_hdr.copy(), _shx_rec("A", [])])
    u_bad_1a[24] = 0
    assert_false(Bool(open_shx_metrics(u_bad_1a)))
    var l_bad_cr = _build_legacy_shx([0, 1], [l_hdr.copy(), _shx_rec("A", [])])
    l_bad_cr[21] = 0
    assert_false(Bool(open_shx_metrics(l_bad_cr)))
    var l_bad_lf = _build_legacy_shx([0, 1], [l_hdr.copy(), _shx_rec("A", [])])
    l_bad_lf[22] = 0
    assert_false(Bool(open_shx_metrics(l_bad_lf)))
    var l_bad_1a = _build_legacy_shx([0, 1], [l_hdr.copy(), _shx_rec("A", [])])
    l_bad_1a[23] = 0
    assert_false(Bool(open_shx_metrics(l_bad_1a)))
    var l_bad_v = _build_legacy_shx([0, 1], [l_hdr.copy(), _shx_rec("A", [])])
    l_bad_v[20] = UInt8(ord("9"))
    assert_false(Bool(open_shx_metrics(l_bad_v)))
    var l_bad_hdr = _build_legacy_shx([0, 1], [l_hdr.copy(), _shx_rec("A", [])])
    l_bad_hdr[0] = UInt8(ord("X"))
    assert_false(Bool(open_shx_metrics(l_bad_hdr)))
    # huge scale + move to fail abs(ex) <= 1e12 / abs(ey) <= 1e12 (398)
    var h_ids: List[Int] = [0, 1, 2, 3, 4, 5, 6]
    var h_r = List[List[UInt8]]()
    h_r.append(l_hdr.copy())
    h_r.append(
        _shx_rec("EX", [4, 255, 4, 255, 4, 255, 4, 255, 4, 255, 8, 127, 0])
    )
    h_r.append(
        _shx_rec("EY", [4, 255, 4, 255, 4, 255, 4, 255, 4, 255, 8, 0, 127])
    )
    h_r.append(_shx_rec("BZ", [13, 0, 0]))
    h_r.append(_shx_rec("NO0", [8, 1, 0]))
    h_r.append(_shx_rec("B00", [13, 0, 1, 1, 0, 0]))
    h_r.append(_shx_rec("SK9", [14, 9, 1, 0, 0, 0]))
    var h_no0 = h_r[4].copy()
    _ = h_no0.pop()
    h_r[4] = h_no0^
    var h_font = open_shx_metrics(_build_legacy_shx(h_ids, h_r))
    # h_no0 fails open_shx_metrics because last byte != 0, so test EX/EY/BZ/B00/SK9 separately
    var h2_ids: List[Int] = [0, 1, 2, 3, 4, 5, 6]
    var h2_r = List[List[UInt8]]()
    h2_r.append(l_hdr.copy())
    h2_r.append(
        _shx_rec("EX", [4, 255, 4, 255, 4, 255, 4, 255, 4, 255, 8, 127, 0])
    )
    h2_r.append(
        _shx_rec("EY", [4, 255, 4, 255, 4, 255, 4, 255, 4, 255, 8, 0, 127])
    )
    h2_r.append(_shx_rec("BZ", [13, 0, 0]))
    h2_r.append(_shx_rec("B00", [13, 0, 1, 1, 0, 0]))
    h2_r.append(_shx_rec("SK9", [14, 9, 1, 0, 0, 0]))
    h2_r.append(_shx_rec("B13", [13, 1, 0, 0x80, 0, 0]))
    var h2 = open_shx_metrics(_build_legacy_shx(h2_ids, h2_r))
    assert_true(Bool(h2))
    assert_false(Bool(shx_glyph_strokes(h2.value(), 1)))
    assert_false(Bool(shx_glyph_strokes(h2.value(), 2)))
    assert_true(Bool(shx_glyph_strokes(h2.value(), 3)))
    assert_true(Bool(shx_glyph_strokes(h2.value(), 4)))
    assert_true(Bool(shx_glyph_strokes(h2.value(), 5)))
    assert_false(Bool(shx_glyph_strokes(h2.value(), 6)))
    # measure_shx_glyph with negative x / nonzero y / bad scale already tested; add bad scale with y=0
    var h3_r = List[List[UInt8]]()
    h3_r.append(l_hdr.copy())
    h3_r.append(_shx_rec("SC0", [4, 2]))
    var h3 = open_shx_metrics(_build_legacy_shx([0, 1], h3_r))
    assert_true(Bool(h3))
    assert_false(Bool(measure_shx_glyph(h3.value(), 1)))
    # read_drawing_font with trailing backslash dir (136)
    assert_false(Bool(read_drawing_font("d\\a.dwg", "missing.shx", empty_dirs)))
    assert_false(
        Bool(read_drawing_font("d/a.dwg", "d\\missing.shx", empty_dirs))
    )
    # _shx_exec op=8 with no trailing 0 (519) - valid record ending cleanly on op=0 tested above; also force non-zero via op=15
    assert_true(Bool(h_font))
    # 8) Hit the final SHX lines: 396 (ex/ey > 1e12), 458 (pen-up arc),
    # 495/515/533 (budget exhaustion), 510 (id > max), 543 (op=13 missing bulge),
    # 555 (op=8 truncated), 675 (measure_shx_glyph unbalanced stack), 700 (unifont noz)
    var t_ids: List[Int] = [
        0,
        1,
        2,
        3,
        4,
        5,
        6,
        7,
        8,
        9,
        10,
        11,
        12,
        13,
        14,
        15,
        16,
        17,
    ]
    var t_r = List[List[UInt8]]()
    t_r.append(l_hdr.copy())
    t_r.append(
        _shx_rec("EX", [4, 255, 4, 255, 4, 255, 4, 255, 8, 127, 0, 8, 127, 0])
    )
    t_r.append(
        _shx_rec("EY", [4, 255, 4, 255, 4, 255, 4, 255, 8, 0, 127, 8, 0, 127])
    )
    t_r.append(_shx_rec("PUA", [2, 10, 4, 0x13]))
    t_r.append(_shx_rec("TB", [13, 1]))
    t_r.append(_shx_rec("T8", [8]))
    t_r.append(_shx_rec("UB", [5, 8, 1, 0]))
    var w_bytes = List[UInt8]()
    for _ in range(1000):
        w_bytes.append(UInt8(1))
    t_r.append(_shx_rec("WK", w_bytes))
    t_r.append(_shx_rec("L1", [7, 7, 7, 7]))
    t_r.append(_shx_rec("L2", [7, 8, 7, 8]))
    t_r.append(_shx_rec("L3", [7, 9, 7, 9]))
    t_r.append(_shx_rec("L4", [7, 10, 7, 10]))
    t_r.append(_shx_rec("L5", [7, 11, 7, 11]))
    t_r.append(_shx_rec("L6", [7, 12, 7, 12]))
    t_r.append(_shx_rec("L7", [7, 13, 7, 13]))
    t_r.append(_shx_rec("L8", [7, 14, 7, 14, 7, 14]))
    var op9_b = List[UInt8]()
    op9_b.append(UInt8(9))
    for _ in range(1500):
        op9_b.append(UInt8(1))
        op9_b.append(UInt8(0))
    op9_b.append(UInt8(0))
    op9_b.append(UInt8(0))
    t_r.append(_shx_rec("W9", op9_b))
    # Call L8 for while-budget, and L7 + 130x(WK) + W9 for op=9 budget (533 c0)
    var w9_call = List[UInt8]()
    w9_call.append(UInt8(7))
    w9_call.append(UInt8(14))
    w9_call.append(UInt8(7))
    w9_call.append(UInt8(14))
    for _ in range(5):
        w9_call.append(UInt8(7))
        w9_call.append(UInt8(16))
    t_r.append(_shx_rec("WC", w9_call))
    var tf = open_shx_metrics(_build_legacy_shx(t_ids, t_r))
    assert_true(Bool(tf))
    assert_false(Bool(shx_glyph_strokes(tf.value(), 1)))
    assert_false(Bool(shx_glyph_strokes(tf.value(), 2)))
    assert_true(Bool(shx_glyph_strokes(tf.value(), 3)))
    assert_false(Bool(shx_glyph_strokes(tf.value(), 4)))
    assert_false(Bool(shx_glyph_strokes(tf.value(), 5)))
    assert_false(Bool(measure_shx_glyph(tf.value(), 6)))
    assert_false(Bool(measure_shx_glyph(tf.value(), 99)))
    assert_false(Bool(shx_glyph_strokes(tf.value(), 99)))
    assert_false(Bool(shx_glyph_strokes(tf.value(), 15)))
    assert_false(Bool(shx_glyph_strokes(tf.value(), 17)))
    # Hit 495/496 (budget == 0 at for-loop entry):
    # Burn budget down to 1 with 261*1003 + 3 + 357 = 262143, then op=7 -> 0 at for i=0.
    var p_ids: List[Int] = [0, 1, 2]
    var p_r = List[List[UInt8]]()
    p_r.append(l_hdr.copy())
    var burn = List[UInt8]()
    for _ in range(999):
        burn.append(UInt8(1))
    p_r.append(_shx_rec("BN", burn))
    var b_call = List[UInt8]()
    for _ in range(261):
        b_call.append(UInt8(7))
        b_call.append(UInt8(1))
    for _ in range(357):
        b_call.append(UInt8(1))
    b_call.append(UInt8(7))
    b_call.append(UInt8(1))
    p_r.append(_shx_rec("BC", b_call))
    var pf = open_shx_metrics(_build_legacy_shx(p_ids, p_r))
    assert_true(Bool(pf))
    assert_false(Bool(shx_glyph_strokes(pf.value(), 2)))
    # Unifont no-zero record (covers 699/700)
    var noz_u = ShxMetricsFont()
    noz_u.data = [UInt8(1), 0, 2, 0, 0x41, 0x41]
    noz_u.count = 1
    noz_u.records = 0
    noz_u.end = 6
    noz_u.unifont = True
    assert_equal(shx_named_glyph(noz_u, "A"), -1)
    assert_false(Bool(shx_glyph_strokes(noz_u, 1)))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
