# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Targeted unit tests closing remaining coverage in extensions.drafting.drawing."""

from std.testing import TestSuite, assert_equal, assert_raises, assert_true

from extensions.drafting.curves import CHORD_KNOTS
from extensions.drafting.drawing import (
    AttributeDefinition,
    Block,
    Drawing,
    LayerId,
    LineMark,
    LineType,
    TextStyle,
    _Mark,
    _arrow_size,
    _hex,
    _keep_multileader_labels,
    _light_path,
    _line_marks,
    _marks_name_style,
    _paragraph_code,
    _spatial_polyline,
    apply_polyline_width,
    apply_spline_tolerances,
    apply_text_size,
    clip_outline,
    set_grid,
    drop_zero_widths,
    fitted_spline_entity,
    hatch_entity,
    helix_polyline,
    insert_entity,
    leader_arrow,
    line_entity,
    linear_spline_entity,
    mesh_faces,
    ocs_to_wcs,
    paragraph_color,
    paragraph_font,
    paragraph_height,
    paragraph_letters,
    parse_dxf,
    polyline_entity,
    spline_entity,
    text_entity,
    underlay_mark,
    write_dxf,
    write_dxf_sections,
)
from extensions.drafting.ids import (
    INSERT_ENTITY,
    BlockId,
    LineTypeId,
    TextAnchor,
)
from extensions.drafting.references import LayoutInfo, ReferenceObjects
from extensions.drafting.tags import DxfTag
from extensions.sdf.vector import V3, v3
from units.si import Angle64, DEGREE64, RADIAN


def _pts(a: V3, b: V3) -> List[V3]:
    var out = List[V3]()
    out.append(a)
    out.append(b)
    return out^


def _pts3(a: V3, b: V3, c: V3) -> List[V3]:
    var out = _pts(a, b)
    out.append(c)
    return out^


def _pts4(a: V3, b: V3, c: V3, d: V3) -> List[V3]:
    var out = _pts3(a, b, c)
    out.append(d)
    return out^


def _nums2(a: Float64, b: Float64) -> List[Float64]:
    var out = List[Float64]()
    out.append(a)
    out.append(b)
    return out^


def _nums3(a: Float64, b: Float64, c: Float64) -> List[Float64]:
    var out = _nums2(a, b)
    out.append(c)
    return out^


def _nums4(a: Float64, b: Float64, c: Float64, d: Float64) -> List[Float64]:
    var out = _nums3(a, b, c)
    out.append(d)
    return out^


def test_ocs_helix_leader_and_widths() raises:
    var z_def = ocs_to_wcs(v3(1.0, 2.0, 3.0), v3(0.0, 0.0, 0.0))
    assert_equal(z_def.x, 1.0)
    var arb = ocs_to_wcs(v3(1.0, 0.0, 0.0), v3(0.0, 0.5, 1.0))
    assert_true(arb.x != 0.0 or arb.y != 0.0)
    _ = ocs_to_wcs(v3(1.0, 0.0, 0.0), v3(0.0, 0.0, 1.0))

    var layer = LayerId(0)
    with assert_raises():
        _ = helix_polyline(
            layer, v3(0, 0, 0), v3(1, 0, 0), v3(0, 0, 0), 0.0, 1.0, 1.0, True
        )
    with assert_raises():
        _ = helix_polyline(
            layer, v3(0, 0, 0), v3(1, 0, 0), v3(0, 0, 1), 0.0, 0.0, 1.0, True
        )
    with assert_raises():
        _ = helix_polyline(
            layer, v3(0, 0, 0), v3(1, 0, 0), v3(0, 0, 1), -1.0, 1.0, 1.0, True
        )
    with assert_raises():
        _ = helix_polyline(
            layer, v3(0, 0, 0), v3(0, 0, 5), v3(0, 0, 1), 0.0, 1.0, 1.0, True
        )
    var lh = helix_polyline(
        layer, v3(0, 0, 0), v3(1, 0, 0), v3(0, 0, 1), 2.0, 0.25, 1.0, False
    )
    assert_true(len(lh.points) >= 9)
    var big_h = helix_polyline(
        layer, v3(0, 0, 0), v3(1, 0, 0), v3(0, 0, 1), 0.0, 1000.0, 1.0, True
    )
    assert_equal(len(big_h.points), 10001)

    with assert_raises():
        _ = leader_arrow(layer, v3(0, 0, 0), v3(0, 0, 0), 1.0)
    with assert_raises():
        _ = leader_arrow(layer, v3(0, 0, 0), v3(1, 0, 0), 0.0)
    var arr = leader_arrow(layer, v3(0, 0, 0), v3(0, 0, 2), 5.0)
    assert_equal(len(arr.points), 3)
    assert_equal(_arrow_size(_pts(v3(0, 0, 0), v3(8, 0, 0)), 0.0), 1.0)
    assert_equal(_arrow_size(_pts(v3(0, 0, 0), v3(2, 0, 0)), 10.0), 2.0)

    var pl = polyline_entity(
        layer, _pts(v3(0, 0, 0), v3(1, 0, 0)), _nums2(0.0, 0.0), False
    )
    pl.start_widths = _nums2(0.0, 0.0)
    pl.end_widths = _nums2(0.0, 1.0)
    drop_zero_widths(pl)
    assert_equal(len(pl.end_widths), 2)
    pl.end_widths = _nums2(0.0, 0.0)
    drop_zero_widths(pl)
    assert_equal(len(pl.start_widths), 0)
    apply_polyline_width(pl, 2.0)
    assert_equal(len(pl.start_widths), 2)
    apply_polyline_width(pl, 0.0)
    assert_equal(len(pl.start_widths), 0)

    var knots = _nums4(0.0, 0.0, 1.0, 1.0)
    var sp = spline_entity(
        layer,
        1,
        knots^,
        _pts(v3(0, 0, 0), v3(1, 0, 0)),
        List[Float64](),
        False,
    )
    apply_spline_tolerances(sp, 0.1, 0.2, 0.3)
    apply_spline_tolerances(sp, 0.0, 0.0, 0.0)
    assert_equal(sp.knot_tolerance, 0.1)


def test_splines_clip_underlay_and_mesh() raises:
    var layer = LayerId(0)
    var fit_open = _pts3(v3(0, 0, 0), v3(1, 1, 0), v3(2, 0, 0))
    var fs1 = fitted_spline_entity(
        layer, fit_open, CHORD_KNOTS, v3(0, 0, 0), v3(0, 0, 0), closed=True
    )
    assert_true(fs1.closed)
    var fs2 = fitted_spline_entity(
        layer, fit_open, CHORD_KNOTS, v3(1, 0, 0), v3(0, 0, 0), closed=True
    )
    assert_true(fs2.closed)
    var fs3 = fitted_spline_entity(
        layer,
        _pts4(v3(0, 0, 0), v3(1, 1, 0), v3(2, 0, 0), v3(0, 0, 1)),
        CHORD_KNOTS,
        v3(0, 0, 0),
        v3(0, 0, 1),
        closed=True,
    )
    assert_true(fs3.closed)
    var fs4 = fitted_spline_entity(
        layer,
        _pts(v3(0, 0, 0), v3(1, 1, 0)),
        CHORD_KNOTS,
        v3(0, 1, 0),
        v3(0, 0, 0),
        closed=False,
    )
    assert_true(not fs4.closed)
    var fs5 = fitted_spline_entity(
        layer,
        _pts3(v3(0, 0, 0), v3(1, 1, 1), v3(0, 0, 0)),
        CHORD_KNOTS,
        v3(0, 0, 0),
        v3(0, 0, 0),
        closed=False,
    )
    assert_true(fs5.closed)

    var one = List[V3]()
    one.append(v3(0, 0, 0))
    with assert_raises():
        _ = linear_spline_entity(layer, one, False)
    var ls1 = linear_spline_entity(
        layer, _pts3(v3(0, 0, 0), v3(1, 0, 0), v3(1, 1, 0)), True
    )
    assert_equal(len(ls1.points), 4)
    var ls2 = linear_spline_entity(
        layer, _pts3(v3(0, 0, 0), v3(1, 0, 0), v3(0, 0, 0)), False
    )
    assert_true(ls2.closed)
    var ls3 = linear_spline_entity(layer, _pts(v3(0, 0, 0), v3(1, 0, 0)), False)
    assert_true(not ls3.closed)

    var empty_f = List[Float64]()
    with assert_raises():
        _ = clip_outline(
            layer,
            v3(0, 0, 0),
            v3(1, 0, 0),
            v3(0, 1, 0),
            0.0,
            1.0,
            False,
            1,
            empty_f,
            empty_f,
        )
    with assert_raises():
        _ = clip_outline(
            layer,
            v3(0, 0, 0),
            v3(1, 0, 0),
            v3(0, 1, 0),
            1.0,
            0.0,
            False,
            1,
            empty_f,
            empty_f,
        )
    with assert_raises():
        _ = clip_outline(
            layer,
            v3(0, 0, 0),
            v3(0, 0, 0),
            v3(0, 1, 0),
            1.0,
            1.0,
            False,
            1,
            empty_f,
            empty_f,
        )
    with assert_raises():
        _ = clip_outline(
            layer,
            v3(0, 0, 0),
            v3(1, 0, 0),
            v3(0, 0, 0),
            1.0,
            1.0,
            False,
            1,
            empty_f,
            empty_f,
        )
    with assert_raises():
        _ = clip_outline(
            layer,
            v3(0, 0, 0),
            v3(1, 0, 0),
            v3(0, 0, 0),
            1.0,
            1.0,
            False,
            1,
            empty_f,
            empty_f,
        )
    var one_x = List[Float64]()
    one_x.append(0.0)
    with assert_raises():
        _ = clip_outline(
            layer,
            v3(0, 0, 0),
            v3(1, 0, 0),
            v3(0, 1, 0),
            1.0,
            1.0,
            False,
            1,
            one_x,
            empty_f,
        )
    with assert_raises():
        _ = clip_outline(
            layer,
            v3(0, 0, 0),
            v3(1, 0, 0),
            v3(0, 1, 0),
            10.0,
            10.0,
            True,
            2,
            _nums3(0.0, 1.0, 0.0),
            _nums3(0.0, 1.0, 0.0),
        )
    var poly_ok = clip_outline(
        layer,
        v3(0, 0, 0),
        v3(1, 0, 0),
        v3(0, 1, 0),
        10.0,
        10.0,
        True,
        2,
        _nums4(0.0, 2.0, 1.0, 0.0),
        _nums4(0.0, 0.0, 2.0, 0.0),
    )
    assert_equal(len(poly_ok.points), 3)
    var rect = clip_outline(
        layer,
        v3(0, 0, 0),
        v3(0, 0, 1),
        v3(0, 1, 0),
        4.0,
        3.0,
        True,
        1,
        _nums2(2.0, -1.0),
        _nums2(3.0, -1.0),
    )
    assert_equal(len(rect.points), 4)
    var few = clip_outline(
        layer,
        v3(0, 0, 0),
        v3(1, 0, 0),
        v3(0, 1, 0),
        4.0,
        3.0,
        True,
        1,
        one_x,
        one_x,
    )
    assert_equal(len(few.points), 4)

    with assert_raises():
        _ = underlay_mark(
            layer,
            v3(0, 0, 0),
            v3(1, 0, 1),
            Angle64(0.0, RADIAN),
            v3(0, 0, 1),
            empty_f,
            empty_f,
        )
    with assert_raises():
        _ = underlay_mark(
            layer,
            v3(0, 0, 0),
            v3(1, 1, 0),
            Angle64(0.0, RADIAN),
            v3(0, 0, 1),
            empty_f,
            empty_f,
        )
    with assert_raises():
        _ = underlay_mark(
            layer,
            v3(0, 0, 0),
            v3(1, 1, 1),
            Angle64(0.0, RADIAN),
            v3(0, 0, 1),
            one_x,
            empty_f,
        )
    var u2 = underlay_mark(
        layer,
        v3(0, 0, 0),
        v3(1, 1, 1),
        Angle64(0.0, RADIAN),
        v3(0, 0, 1),
        _nums2(0.0, 2.0),
        _nums2(0.0, 3.0),
    )
    assert_equal(len(u2.points), 4)
    var u3 = underlay_mark(
        layer,
        v3(0, 0, 0),
        v3(1, 1, 1),
        Angle64(0.0, RADIAN),
        v3(0, 0, 1),
        _nums3(0.0, 2.0, 1.0),
        _nums3(0.0, 0.0, 2.0),
    )
    assert_equal(len(u3.points), 3)

    var corners = List[Int]()
    corners.append(-1)
    corners.append(2)
    corners.append(3)
    corners.append(4)
    var mf = mesh_faces(
        layer,
        _pts4(v3(0, 0, 0), v3(1, 0, 0), v3(1, 1, 0), v3(0, 1, 0)),
        corners,
    )
    assert_equal(len(mf), 1)
    assert_equal(mf[0].hidden, 1)
    var bad_c = List[Int]()
    bad_c.append(1)
    bad_c.append(2)
    bad_c.append(9)
    bad_c.append(0)
    with assert_raises():
        _ = mesh_faces(
            layer, _pts3(v3(0, 0, 0), v3(1, 0, 0), v3(1, 1, 0)), bad_c
        )


def test_paragraph_helpers() raises:
    assert_equal(paragraph_height("\\H2;A\\H2x;B", 1.0), 1.0)
    assert_equal(paragraph_height("\\H2;\\P\\H3;\\~", 1.0), 1.0)
    assert_equal(paragraph_height("\\H2;\\S1/2;\\H3;\\S3/4;", 1.0), 1.0)
    assert_equal(paragraph_height("\\S1/2", 2.0), 2.0)
    assert_equal(
        paragraph_height("\\L\\l\\O\\o\\K\\k\\N\\X\\Q5;A\\H0;B", 2.0), 2.0
    )
    assert_equal(paragraph_height("{\\H4;A}B", 2.0), 2.0)
    assert_equal(paragraph_height("}A", 2.0), 2.0)
    assert_equal(paragraph_height("\\H2.5;A\\S1/2;", 1.0), 2.5)
    assert_equal(paragraph_height("\\Q5", 2.0), 2.0)
    assert_equal(paragraph_height("\\P", 3.0), 3.0)
    assert_equal(paragraph_height("\\W2;\\H2x;", 3.0), 3.0)
    assert_equal(paragraph_height("\\H2;A\\H3;B", 1.0), 1.0)
    assert_equal(paragraph_height("\\H2x;A", 2.0), 4.0)
    assert_equal(paragraph_height("\\\\A", 1.0), 1.0)
    assert_equal(paragraph_height("\\H2", 1.0), 1.0)
    assert_equal(paragraph_height("\\H2;A", 1.0), 2.0)

    assert_equal(paragraph_color("\\C1;A\\C2;B", 7), 7)
    assert_equal(paragraph_color("\\C1;\\P\\C2;\\S1/2;\\S3/4", 7), 7)
    assert_equal(paragraph_color("\\L\\l\\O\\o\\K\\k\\N\\X\\Q5;\\C3;A", 7), 3)
    assert_equal(paragraph_color("\\Q5", 7), 7)
    assert_equal(paragraph_color("{\\C4;A}B", 7), 7)
    assert_equal(paragraph_color("}A", 7), 7)
    assert_equal(paragraph_color("", 7), 7)
    assert_equal(paragraph_color("\\P", 5), 5)
    assert_equal(paragraph_color("\\C1;A\\C1;B", 7), 1)
    assert_equal(paragraph_color("\\C2", 7), 7)
    assert_equal(paragraph_color("\\C2;A", 7), 2)

    assert_equal(paragraph_font("\\fArial|b0;A\\FRomans.shx;B", "base"), "base")
    assert_equal(paragraph_font("\\fArial;\\P\\fTimes;\\S1/2;\\S3/4", "b"), "b")
    assert_equal(
        paragraph_font("\\L\\l\\O\\o\\K\\k\\N\\X\\Q5;\\fA;X", "b"), "A"
    )
    assert_equal(paragraph_font("\\Q5", "b"), "b")
    assert_equal(paragraph_font("{\\fA;X}Y", "b"), "b")
    assert_equal(paragraph_font("}X", "b"), "b")
    assert_equal(paragraph_font("", "b"), "b")
    assert_equal(paragraph_font("\\fArial", "b"), "b")
    assert_equal(paragraph_font("\\fArial;X", "b"), "Arial")
    assert_equal(paragraph_font("\\fA;X\\fA;Y", "b"), "A")

    var ls = paragraph_letters(
        "{\\fA;\\H2;\\C1;a\\U+0041\\U+00ab\\U+00Z\\S1^2/3#4;\\P\\~\\\\\\{\\}\\L\\l\\O\\o\\K\\k\\N\\X\\Q5;x}\\S5/6",
        1.0,
        7,
        "base",
    )
    assert_true(len(ls) > 5)
    var ls2 = paragraph_letters("\\H2x;\\H3;\\H0;\\C2\\fB\\Q5\\", 1.0, 7, "b")
    assert_equal(len(ls2), 0)
    var ls3 = paragraph_letters("}a", 1.0, 7, "b")
    assert_equal(len(ls3), 1)
    var ls5 = paragraph_letters("AB", 1.0, 7, "b")
    assert_equal(len(ls5), 2)
    var ls6 = paragraph_letters("\\", 1.0, 7, "b")
    assert_equal(len(ls6), 0)
    assert_equal(paragraph_height("\\S1/2;A", 2.0), 2.0)
    var ls4 = paragraph_letters(
        "\\U+00AF\\U+00af\\S12;\\H2\\C3\\fZ", 1.0, 7, "b"
    )
    assert_true(len(ls4) >= 2)

    assert_equal(_paragraph_code("a\nb\\{c}"), "a\\Pb\\\\\\{c\\}")


def test_drawing_checks_and_dxf_paths() raises:
    var d = Drawing()
    var bad_color = line_entity(LayerId(0), v3(0, 0, 0), v3(1, 0, 0))
    bad_color.color = 300
    with assert_raises():
        d.check(bad_color)
    var bad_rgb = line_entity(LayerId(0), v3(0, 0, 0), v3(1, 0, 0))
    bad_rgb.rgb = 0x1000000
    with assert_raises():
        d.check(bad_rgb)
    var bad_grid = line_entity(LayerId(0), v3(0, 0, 0), v3(1, 0, 0))
    bad_grid.columns = 100000
    bad_grid.rows = 100000
    with assert_raises():
        d.check(bad_grid)

    var mtags = List[DxfTag]()
    mtags.append(DxfTag(74, "4", 1))
    mtags.append(DxfTag(49, "1", 1))
    mtags.append(DxfTag(74, "2", 1))
    mtags.append(DxfTag(75, "3", 1))
    mtags.append(DxfTag(340, "AB", 1))
    mtags.append(DxfTag(46, "0.5", 1))
    mtags.append(DxfTag(46, "0", 1))
    mtags.append(DxfTag(50, "90", 1))
    mtags.append(DxfTag(44, "1", 1))
    mtags.append(DxfTag(45, "2", 1))
    mtags.append(DxfTag(9, "T", 1))
    mtags.append(DxfTag(49, "2", 1))
    mtags.append(DxfTag(74, "4", 1))
    mtags.append(DxfTag(9, "U", 1))
    mtags.append(DxfTag(49, "3", 1))
    mtags.append(DxfTag(9, "Z", 1))
    var lms = _line_marks(mtags, 0, len(mtags))
    assert_equal(len(lms), 3)
    assert_equal(lms[0].kind, 2)
    assert_equal(lms[1].kind, 1)
    assert_equal(lms[2].kind, 2)

    assert_equal(_hex(0), "0")
    assert_equal(_hex(255), "FF")
    assert_true(not _marks_name_style(d))
    var lt = LineType("DASH")
    lt.pattern.append(1.0)
    var mk = LineMark()
    mk.kind = 1
    mk.shape = 2
    mk.style = "Standard"
    mk.scale = 1.0
    lt.marks.append(mk^)
    d.line_types.append(lt^)
    assert_true(_marks_name_style(d))

    d.text_size = 2.5
    var t0 = text_entity(
        LayerId(0), v3(0, 0, 0), 1.0, Angle64(0.0, RADIAN), "m"
    )
    t0.radius = 0.0
    d.add(t0^)
    var t1 = text_entity(
        LayerId(0), v3(0, 0, 0), 1.0, Angle64(0.0, RADIAN), "p"
    )
    t1.radius = 0.0
    d.add_to_paper(t1^)
    var blk = Block("BLK")
    var t2 = text_entity(
        LayerId(0), v3(0, 0, 0), 1.0, Angle64(0.0, RADIAN), "b"
    )
    t2.radius = 0.0
    blk.entities.append(t2^)
    d.blocks.append(blk^)
    apply_text_size(d)
    assert_equal(d.entities[0].radius, 2.5)
    assert_equal(d.paper[0].radius, 2.5)
    assert_equal(d.blocks[0].entities[0].radius, 2.5)
    d.text_size = 0.0
    apply_text_size(d)

    var marks = Dict[String, _Mark]()
    marks["A1"] = _Mark("TAG", "VAL", v3(0, 0, 0), 0.0, 0.0, 0, False)
    marks["E2"] = _Mark("EXTRA", "EV", v3(0, 0, 0), 1.0, 0.0, 0, False)
    var ml_tags = List[DxfTag]()
    ml_tags.append(DxfTag(301, "start", 1))
    ml_tags.append(DxfTag(330, "A1", 1))
    ml_tags.append(DxfTag(302, "", 1))
    ml_tags.append(DxfTag(177, "1", 1))
    ml_tags.append(DxfTag(302, "SECOND", 1))
    var d_empty = Drawing()
    _keep_multileader_labels(
        ml_tags, 0, len(ml_tags), d_empty, False, -1, marks
    )
    var d_ml = Drawing()
    var b_ml = Block("ML")
    b_ml.definitions.append(AttributeDefinition("TAG", "DEF", "", False))
    b_ml.definitions.append(AttributeDefinition("EXTRA", "E", "", False))
    d_ml.blocks.append(b_ml^)
    var ins = insert_entity(
        LayerId(0), BlockId(0), v3(0, 0, 0), v3(1, 1, 1), Angle64(0.0, RADIAN)
    )
    d_ml.add(ins.copy())
    _keep_multileader_labels(ml_tags, 0, len(ml_tags), d_ml, False, -1, marks)
    d_ml.add_to_paper(ins.copy())
    _keep_multileader_labels(ml_tags, 0, len(ml_tags), d_ml, True, -1, marks)
    d_ml.blocks[0].entities.append(ins.copy())
    _keep_multileader_labels(ml_tags, 0, len(ml_tags), d_ml, False, 0, marks)
    assert_true(len(d_ml.entities[0].attributes) > 0)
    assert_true(len(d_ml.paper[0].attributes) > 0)
    assert_true(len(d_ml.blocks[0].entities[0].attributes) > 0)

    var d_bad = Drawing()
    d_bad.add(line_entity(LayerId(0), v3(0, 0, 0), v3(1, 0, 0)))
    _keep_multileader_labels(ml_tags, 0, len(ml_tags), d_bad, False, -1, marks)

    var grid = insert_entity(
        LayerId(0), BlockId(0), v3(0, 0, 0), v3(1, 1, 1), Angle64(0.0, RADIAN)
    )
    with assert_raises():
        set_grid(grid, 100000, 100000, 1.0, 1.0)


def test_write_and_parse_dxf_branches() raises:
    var d = Drawing()
    var lt = LineType("SYM")
    lt.pattern.append(1.0)
    var m1 = LineMark()
    m1.kind = 1
    m1.shape = 1
    m1.style = "Standard"
    m1.scale = 1.0
    lt.marks.append(m1^)
    var m2 = LineMark()
    m2.kind = 2
    m2.text = "X"
    m2.style = "MISSING"
    m2.scale = 1.0
    lt.marks.append(m2^)
    d.line_types.append(lt^)

    var ms = Block("*Model_Space")
    var ps = Block("*Paper_Space")
    var l2 = Block("LayoutTwo")
    d.blocks.append(ms^)
    d.blocks.append(ps^)
    d.blocks.append(l2^)
    d.layouts["LAYOUTTWO"] = LayoutInfo("LayoutTwo", 2, 0)
    var dimb = Block("*D1")
    d.blocks.append(dimb^)

    var f0 = polyline_entity(LayerId(0), List[V3](), List[Float64](), True)
    f0.filled = True
    f0.face = 0
    d.add(f0^)
    var f1 = polyline_entity(
        LayerId(0),
        _pts3(v3(0, 0, 0), v3(1, 0, 0), v3(1, 1, 0)),
        _nums3(0.0, 0.0, 0.0),
        True,
    )
    f1.filled = True
    f1.face = 2
    d.add(f1^)
    var f2 = polyline_entity(
        LayerId(0),
        _pts4(v3(0, 0, 0), v3(1, 0, 0), v3(1, 1, 0), v3(0, 1, 0)),
        _nums4(0.0, 0.0, 0.0, 0.0),
        True,
    )
    f2.filled = True
    f2.face = 1
    d.add(f2^)
    var five = _pts4(v3(0, 0, 0), v3(1, 0, 0), v3(1, 1, 0), v3(0, 1, 0))
    five.append(v3(0.5, 0.5, 0))
    var five_b = _nums4(0.0, 0.0, 0.0, 0.0)
    five_b.append(0.0)
    var f3 = polyline_entity(LayerId(0), five^, five_b^, True)
    f3.filled = True
    f3.face = 3
    d.add(f3^)

    var sp = polyline_entity(
        LayerId(0), _pts(v3(0, 0, 0), v3(1, 0, 2)), _nums2(0.0, 0.0), False
    )
    sp.pline_gen = True
    assert_true(_spatial_polyline(sp))
    d.add(sp^)
    var lp = polyline_entity(
        LayerId(0), _pts(v3(0, 0, 1), v3(1, 0, 1)), _nums2(0.5, 0.0), False
    )
    lp.lightweight = True
    lp.thickness = 0.25
    var ids = List[Int]()
    ids.append(10)
    ids.append(20)
    lp.vertex_ids = ids^
    lp.start_widths = _nums2(0.1, 0.2)
    lp.end_widths = _nums2(0.2, 0.1)
    lp.uniform_width = True
    assert_true(_light_path(lp))
    var lp2 = polyline_entity(
        LayerId(0), _pts(v3(0, 0, 1), v3(1, 0, 2)), _nums2(0.0, 0.0), False
    )
    lp2.lightweight = True
    assert_true(not _light_path(lp2))
    d.add(lp^)
    var lp3 = polyline_entity(
        LayerId(0), _pts(v3(0, 0, 0), v3(1, 0, 0)), _nums2(0.0, 0.0), False
    )
    lp3.lightweight = True
    lp3.uniform_width = True
    lp3.start_widths = _nums2(0.5, 0.5)
    lp3.end_widths = _nums2(0.5, 0.5)
    d.add(lp3^)

    var p2d = polyline_entity(
        LayerId(0), _pts(v3(0, 0, 0), v3(1, 0, 0)), _nums2(0.2, 0.0), False
    )
    p2d.start_widths = _nums2(0.1, 0.0)
    p2d.end_widths = _nums2(0.0, 0.2)
    d.add(p2d^)

    for dk in range(0, 7):
        var dim = insert_entity(
            LayerId(0),
            BlockId(3),
            v3(0, 0, 0),
            v3(1, 1, 1),
            Angle64(0.0, RADIAN),
        )
        dim.kind = INSERT_ENTITY
        dim.dim_type = dk
        var codes = List[Int]()
        codes.append(10)
        codes.append(11)
        codes.append(13)
        dim.measure_codes = codes^
        dim.measure_points = _pts3(v3(0, 0, 0), v3(1, 0, 0), v3(0, 1, 0))
        d.add(dim^)

    var mt_shx = text_entity(
        LayerId(0), v3(0, 0, 0), 1.0, Angle64(0.0, RADIAN), "hi"
    )
    mt_shx.font = "simplex.shx"
    mt_shx.wrap = 5.0
    mt_shx.anchor = TextAnchor(1)
    d.add(mt_shx^)
    var mt_ttf = text_entity(
        LayerId(0), v3(0, 0, 0), 1.0, Angle64(0.0, RADIAN), "hi"
    )
    mt_ttf.font = "Arial"
    mt_ttf.wrap = 5.0
    d.add(mt_ttf^)
    var sh = text_entity(
        LayerId(0), v3(0, 0, 0), 1.0, Angle64(0.0, RADIAN), "BOX"
    )
    sh.shape = True
    sh.scale = v3(2.0, 1.0, 1.0)
    sh.oblique = Angle64(10.0, DEGREE64)
    d.add(sh^)

    var tx = text_entity(
        LayerId(0), v3(0, 0, 0), 1.0, Angle64(0.0, RADIAN), "reg"
    )
    tx.scale = v3(2.0, 1.0, 1.0)
    tx.oblique = Angle64(15.0, DEGREE64)
    tx.backward = True
    tx.upside_down = True
    tx.extrusion = v3(0.0, 0.0, -1.0)
    d.add(tx^)

    var out = write_dxf(d)
    assert_true(Bool(out.find("LayoutTwo")))
    var refs = ReferenceObjects(0)
    var sec = write_dxf_sections(d, refs, include_layouts=False)
    assert_true(Bool(sec.find("AcDbPolyline")))

    var dxf = String(
        "0\nSECTION\n2\nHEADER\n9\n$TEXTSIZE\n40\n3.0\n0\nENDSEC\n"
        "0\nSECTION\n2\nENTITIES\n"
        "0\nMTEXT\n8\n0\n10\n0\n20\n0\n30\n0\n1\nhello\n"
        "0\nTOLERANCE\n8\n0\n10\n0\n20\n0\n1\n\n"
        "0\nHELIX\n8\n0\n100\nAcDbHelix\n10\n0\n20\n0\n11\n0\n21\n0\n12\n0\n22\n0\n"
        "0\nENDSEC\n0\nEOF\n"
    )
    var pd = parse_dxf(dxf)
    assert_true(pd.skipped >= 2)
    assert_equal(pd.entities[0].radius, 3.0)

    var tol = parse_dxf(
        String(
            "0\nSECTION\n2\nTABLES\n0\nTABLE\n2\nDIMSTYLE\n"
            "0\nDIMSTYLE\n2\nStandard\n140\n0\n40\n0\n0\nENDTAB\n0\nENDSEC\n"
            "0\nSECTION\n2\nENTITIES\n"
            "0\nTOLERANCE\n8\n0\n3\nStandard\n10\n0\n20\n0\n1\nA\n"
            "0\nENDSEC\n0\nEOF\n"
        )
    )
    assert_equal(len(tol.entities), 1)
    assert_equal(tol.entities[0].radius, 1.0)

    var hx = parse_dxf(
        String(
            "0\nSECTION\n2\nENTITIES\n"
            "0\nHELIX\n8\n0\n10\n0\n20\n0\n30\n0\n100\nAcDbHelix\n"
            "10\n0\n20\n0\n30\n0\n11\n1\n21\n0\n31\n0\n12\n0\n22\n0\n32\n1\n"
            "40\n1\n41\n1\n42\n1\n290\n1\n"
            "0\nENDSEC\n0\nEOF\n"
        )
    )
    assert_true(len(hx.entities) >= 1)

    var solid = parse_dxf(
        String(
            "0\nSECTION\n2\nACDSDATA\n"
            "0\nACDSRECORD\n2\nAcDbDs::ID\n320\n2A\n2\nASM_Data\n94\n31\n"
            "310\n414349532042696E61727946696C6500000000000000000000000000000000\n"
            "0\nENDSEC\n"
            "0\nSECTION\n2\nENTITIES\n"
            "0\n3DSOLID\n5\n2A\n8\n0\n"
            "0\nENDSEC\n0\nEOF\n"
        )
    )
    assert_true(solid.skipped >= 0)

    var ml = (
        "0\nSECTION\n2\nTABLES\n0\nTABLE\n2\nBLOCK_RECORD\n"
        "0\nBLOCK_RECORD\n5\n20\n2\nMARK\n0\nENDTAB\n0\nENDSEC\n"
        "0\nSECTION\n2\nBLOCKS\n0\nBLOCK\n2\nMARK\n10\n0\n20\n0\n"
        "0\nLINE\n10\n0\n20\n0\n11\n1\n21\n0\n"
        "0\nATTDEF\n5\n21\n10\n1\n20\n0\n40\n1\n50\n0\n1\nA1\n2\nTAG\n3\nAsk\n70\n0\n"
        "0\nMULTILEADER\n300\nCONTEXT_DATA{\n40\n1\n10\n4\n20\n0\n30\n0\n"
        "41\n1\n140\n0\n145\n0\n290\n0\n296\n1\n341\n20\n"
        "14\n0\n24\n0\n34\n1\n15\n4\n25\n5\n35\n0\n16\n2\n26\n2\n36\n2\n46\n0.5\n"
        "302\nLEADER{\n290\n1\n291\n0\n10\n4\n20\n5\n30\n0\n11\n1\n21\n0\n31\n0\n40\n0\n"
        "304\nLEADER_LINE{\n10\n0\n20\n0\n30\n0\n10\n3\n20\n0\n30\n0\n305\n}\n303\n}\n"
        "301\n}\n0\nENDBLK\n0\nENDSEC\n"
        "0\nSECTION\n2\nENTITIES\n"
        "0\nMULTILEADER\n67\n1\n300\nCONTEXT_DATA{\n40\n1\n10\n4\n20\n0\n30\n0\n"
        "41\n1\n140\n0\n145\n0\n290\n0\n296\n1\n341\n20\n"
        "14\n0\n24\n0\n34\n1\n15\n4\n25\n5\n35\n0\n16\n2\n26\n2\n36\n2\n46\n0.5\n"
        "302\nLEADER{\n290\n1\n291\n0\n10\n4\n20\n5\n30\n0\n11\n1\n21\n0\n31\n0\n40\n0\n"
        "304\nLEADER_LINE{\n10\n0\n20\n0\n30\n0\n10\n3\n20\n0\n30\n0\n305\n}\n303\n}\n"
        "301\n}\n"
        "0\nLEADER\n8\n0\n10\n0\n20\n0\n340\nAA\n"
        "0\nMTEXT\n5\nAA\n8\n0\n67\n1\n10\n0\n20\n0\n40\n1\n1\nlab\n"
        "0\nINSERT\n5\nAB\n8\n0\n2\nMARK\n10\n0\n20\n0\n"
        "0\nLEADER\n8\n0\n10\n0\n20\n0\n340\nAB\n"
        "0\nTOLERANCE\n5\nAC\n8\n0\n10\n0\n20\n0\n1\nA\n"
        "0\nLEADER\n8\n0\n10\n0\n20\n0\n340\nAC\n"
        "0\nENDSEC\n"
        "0\nSECTION\n2\nBLOCKS\n0\nBLOCK\n2\nLB\n10\n0\n20\n0\n"
        "0\nLEADER\n8\n0\n10\n0\n20\n0\n340\nBB\n"
        "0\nMTEXT\n5\nBB\n8\n0\n10\n0\n20\n0\n40\n1\n1\nblk\n"
        "0\nENDBLK\n0\nENDSEC\n0\nEOF\n"
    )
    var md = parse_dxf(ml)
    assert_true(len(md.paper) >= 1)


def _sat_dxf(masked: Bool) -> String:
    var text = String(
        "700 4 1 0\n"
        "16 Example CAD 4 ACIS 1 Date\n"
        "1 1e-6 1e-10\n"
        "body $-1 -1 $-1 $-1 $-1 $1 #\n"
        "transform $-1 -1 1 0 0 0 1 0 0 0 1 10 20 30 1"
        " no_rotate no_reflect no_shear #\n"
        "edge $-1 -1 $-1 $3 0 $4 1 $5 $6 forward unknown #\n"
        "vertex $-1 -1 $-1 $2 0 $6 #\n"
        "vertex $-1 -1 $-1 $2 1 $7 #\n"
        "straight-curve $-1 -1 0 0 0 1 0 0 #\n"
        "point $-1 -1 0 0 0 #\n"
        "point $-1 -1 1 0 0 #\n"
        "End-of-ACIS-data\n"
    )
    if masked:
        var bytes = text.as_bytes()
        var coded = String("")
        for index in range(len(bytes)):
            var value = Int(bytes[index])
            if value > 32 and value <= 126:
                coded += chr(0x9F - value)
            else:
                coded += chr(value)
        text = coded^
    var out = String("0\nSECTION\n2\nENTITIES\n0\n3DSOLID\n5\n17\n8\n0\n")
    var line = String("")
    for cp in text.codepoint_slices():
        var ch = String(cp)
        if ch == "\n":
            out += "1\n" + line + "\n"
            line = String("")
        else:
            line += ch
    out += "0\nENDSEC\n0\nEOF\n"
    return out^


def test_drawing_branch_gaps() raises:
    var layer = LayerId(0)
    var empty_pts = List[V3]()
    var empty_b = List[Float64]()
    var blank = polyline_entity(layer, empty_pts^, empty_b^, False)
    apply_polyline_width(blank, 1.0)
    assert_equal(len(blank.start_widths), 0)

    var two = _pts(v3(0, 0, 0), v3(0, 0, 0))
    with assert_raises():
        _ = fitted_spline_entity(
            layer, two, CHORD_KNOTS, v3(1, 0, 0), v3(0, 1, 0), closed=False
        )
    var open_fit = _pts3(v3(0, 0, 0), v3(1, 1, 0), v3(2, 0, 0))
    _ = fitted_spline_entity(
        layer, open_fit, CHORD_KNOTS, v3(0, 1, 0), v3(0, 0, 0), closed=True
    )
    _ = fitted_spline_entity(
        layer, open_fit, CHORD_KNOTS, v3(0, 0, 1), v3(0, 0, 0), closed=True
    )
    _ = fitted_spline_entity(
        layer, open_fit, CHORD_KNOTS, v3(0, 0, 0), v3(1, 0, 0), closed=True
    )
    _ = fitted_spline_entity(
        layer, open_fit, CHORD_KNOTS, v3(0, 0, 0), v3(0, 1, 0), closed=True
    )
    _ = fitted_spline_entity(
        layer, open_fit, CHORD_KNOTS, v3(0, 0, 0), v3(0, 0, 1), closed=True
    )
    var y_shut = linear_spline_entity(
        layer, _pts3(v3(0, 0, 0), v3(1, 0, 0), v3(0, 1, 0)), True
    )
    assert_true(len(y_shut.points) >= 3)
    var z_shut = linear_spline_entity(
        layer, _pts3(v3(0, 0, 0), v3(1, 0, 0), v3(0, 0, 1)), True
    )
    assert_true(len(z_shut.points) >= 3)

    var none = List[Float64]()
    _ = clip_outline(
        layer,
        v3(0, 0, 0),
        v3(0, 1, 0),
        v3(0, 0, 1),
        2.0,
        2.0,
        False,
        1,
        none,
        none,
    )
    _ = clip_outline(
        layer,
        v3(0, 0, 0),
        v3(1, 0, 0),
        v3(1, 0, 0),
        2.0,
        2.0,
        False,
        1,
        none,
        none,
    )
    _ = clip_outline(
        layer,
        v3(0, 0, 0),
        v3(1, 0, 0),
        v3(0, 0, 1),
        2.0,
        2.0,
        False,
        1,
        none,
        none,
    )
    var one = List[Float64]()
    one.append(0.0)
    _ = clip_outline(
        layer,
        v3(0, 0, 0),
        v3(1, 0, 0),
        v3(0, 1, 0),
        2.0,
        2.0,
        True,
        1,
        one,
        one,
    )
    var two_x = List[Float64]()
    two_x.append(0.0)
    two_x.append(1.0)
    var two_y = List[Float64]()
    two_y.append(0.0)
    two_y.append(1.0)
    _ = clip_outline(
        layer,
        v3(0, 0, 0),
        v3(1, 0, 0),
        v3(0, 1, 0),
        2.0,
        2.0,
        True,
        2,
        two_x,
        two_y,
    )

    assert_equal(paragraph_height("\\", 2.0), 2.0)
    assert_equal(paragraph_height("\\H/2;A", 2.0), 2.0)
    assert_equal(paragraph_color("\\", 7), 7)
    assert_equal(paragraph_color("\\~A", 7), 7)
    assert_equal(paragraph_font("\\", "b"), "b")
    assert_equal(paragraph_font("\\~A", "b"), "b")
    assert_equal(paragraph_font("\\fArial", "b"), "b")
    var brace = paragraph_letters("A{B", 1.0, 7, "b")
    assert_equal(len(brace), 2)
    _ = paragraph_letters("\\U+41", 1.0, 7, "b")
    _ = paragraph_letters("\\UX041xxxx", 1.0, 7, "b")
    _ = paragraph_letters("\\fArial", 1.0, 7, "b")
    _ = paragraph_letters("\\S;", 1.0, 7, "b")
    var left_empty = paragraph_letters("\\S/2;", 1.0, 7, "b")
    assert_true(len(left_empty) >= 1)
    var right_empty = paragraph_letters("\\S1/;", 1.0, 7, "b")
    assert_true(len(right_empty) >= 1)
    var open_q = paragraph_letters("\\Q5", 1.0, 7, "b")
    assert_equal(len(open_q), 0)

    var drawing = Drawing()
    _ = drawing.style("Notes")
    var bad_rgb = line_entity(layer, v3(0, 0, 0), v3(1, 0, 0))
    bad_rgb.rgb = -2
    with assert_raises():
        drawing.check(bad_rgb)
    var bad_cols = insert_entity(
        layer, BlockId(0), v3(0, 0, 0), v3(1, 1, 1), Angle64(0.0, RADIAN)
    )
    drawing.blocks.append(Block("B"))
    bad_cols.columns = 0
    with assert_raises():
        drawing.check(bad_cols)

    var sized = Drawing()
    sized.text_size = 2.0
    apply_text_size(sized)
    sized.blocks.append(Block("Empty"))
    apply_text_size(sized)
    sized.add(line_entity(layer, v3(0, 0, 0), v3(1, 0, 0)))
    var kept_text = text_entity(
        layer, v3(0, 0, 0), 1.0, Angle64(0.0, RADIAN), "k"
    )
    sized.add(kept_text^)
    var paper_line = line_entity(layer, v3(0, 0, 0), v3(1, 0, 0))
    sized.add_to_paper(paper_line^)
    var paper_text = text_entity(
        layer, v3(0, 0, 0), 1.5, Angle64(0.0, RADIAN), "p"
    )
    sized.add_to_paper(paper_text^)
    var blk = Block("T")
    blk.entities.append(line_entity(layer, v3(0, 0, 0), v3(1, 0, 0)))
    var block_text = text_entity(
        layer, v3(0, 0, 0), 1.5, Angle64(0.0, RADIAN), "b"
    )
    blk.entities.append(block_text^)
    sized.blocks.append(blk^)
    apply_text_size(sized)
    assert_equal(sized.entities[1].radius, 1.0)

    var marks_d = Drawing()
    var bare = LineType("BARE")
    marks_d.line_types.append(bare^)
    assert_true(not _marks_name_style(marks_d))

    var light = polyline_entity(layer, List[V3](), List[Float64](), False)
    light.lightweight = True
    assert_true(not _light_path(light))
    var one_pt = List[V3]()
    one_pt.append(v3(0, 0, 0))
    var one_b = List[Float64]()
    one_b.append(0.0)
    var single = polyline_entity(layer, one_pt^, one_b^, False)
    single.lightweight = True
    assert_true(_light_path(single))

    var spat = polyline_entity(
        layer, _pts(v3(0, 0, 1), v3(1, 0, 1)), _nums2(0.0, 0.0), False
    )
    spat.extrusion = v3(1, 0, 0)
    assert_true(not _spatial_polyline(spat))
    spat.extrusion = v3(0, 1, 0)
    assert_true(not _spatial_polyline(spat))
    spat.extrusion = v3(0, 0, 0)
    assert_true(not _spatial_polyline(spat))
    spat.extrusion = v3(0, 0, 1)
    spat.start_widths = _nums2(0.1, 0.1)
    assert_true(not _spatial_polyline(spat))
    spat.start_widths = List[Float64]()
    spat.end_widths = _nums2(0.1, 0.1)
    assert_true(not _spatial_polyline(spat))

    var labels = Dict[String, _Mark]()
    var empty_tags = List[DxfTag]()
    var holder = Drawing()
    holder.blocks.append(Block("M"))
    var bare_ins = insert_entity(
        layer, BlockId(0), v3(0, 0, 0), v3(1, 1, 1), Angle64(0.0, RADIAN)
    )
    holder.add(bare_ins.copy())
    _keep_multileader_labels(empty_tags, 0, 0, holder, False, -1, labels)
    var bad_ins = insert_entity(
        layer, BlockId(-1), v3(0, 0, 0), v3(1, 1, 1), Angle64(0.0, RADIAN)
    )
    holder.entities[0] = bad_ins^
    _keep_multileader_labels(empty_tags, 0, 0, holder, False, -1, labels)
    holder.entities[0] = bare_ins.copy()
    var miss = List[DxfTag]()
    miss.append(DxfTag(301, "", 1))
    miss.append(DxfTag(330, "ZZ", 1))
    miss.append(DxfTag(302, "Q", 1))
    miss.append(DxfTag(177, "0", 1))
    miss.append(DxfTag(302, "R", 1))
    miss.append(DxfTag(177, "9", 1))
    miss.append(DxfTag(302, "S", 1))
    _keep_multileader_labels(miss, 0, len(miss), holder, False, -1, labels)
    holder.blocks[0].definitions.append(
        AttributeDefinition("TAG", "D", "", False)
    )
    var no_marks = Dict[String, _Mark]()
    _keep_multileader_labels(empty_tags, 0, 0, holder, False, -1, no_marks)
    labels["Q"] = _Mark("TAG", "V", v3(0, 0, 0), 1.0, 0.0, 4, False)
    _keep_multileader_labels(empty_tags, 0, 0, holder, False, -1, labels)

    var loops = List[Int]()
    loops.append(4)
    var hatch = hatch_entity(
        layer,
        "SOLID",
        True,
        _pts4(v3(0, 0, 0), v3(1, 0, 0), v3(1, 1, 0), v3(0, 1, 0)),
        _nums4(0.0, 0.0, 0.0, 0.0),
        loops^,
    )
    hatch.gradient = True
    var painted_empty = Drawing()
    painted_empty.add(hatch.copy())
    _ = write_dxf(painted_empty)
    var aci = List[Int]()
    aci.append(1)
    hatch.gradient_aci = aci^
    var rgb = List[Int]()
    rgb.append(-1)
    rgb.append(4)
    hatch.gradient_rgb = rgb^
    var painted = Drawing()
    painted.add(hatch^)
    var dim = insert_entity(
        layer, BlockId(0), v3(0, 0, 0), v3(1, 1, 1), Angle64(0.0, RADIAN)
    )
    painted.blocks.append(Block("*D"))
    dim.block = BlockId(0)
    dim.dim_type = 7
    painted.add(dim^)
    var plain_shape = text_entity(
        layer, v3(0, 0, 0), 1.0, Angle64(0.0, RADIAN), "BOX"
    )
    plain_shape.shape = True
    painted.add(plain_shape^)
    var para = text_entity(layer, v3(0, 0, 0), 1.0, Angle64(0.0, RADIAN), "hi")
    para.anchor = TextAnchor(1)
    para.font = "ab"
    painted.add(para^)
    var shx = text_entity(layer, v3(0, 0, 0), 1.0, Angle64(0.0, RADIAN), "hi")
    shx.anchor = TextAnchor(1)
    shx.font = "txt.SHX"
    painted.add(shx^)
    var mixed = text_entity(layer, v3(0, 0, 0), 1.0, Angle64(0.0, RADIAN), "hi")
    mixed.anchor = TextAnchor(1)
    mixed.font = "a.shx"
    painted.add(mixed^)
    var not_shx = text_entity(
        layer, v3(0, 0, 0), 1.0, Angle64(0.0, RADIAN), "hi"
    )
    not_shx.anchor = TextAnchor(1)
    not_shx.font = "romand"
    painted.add(not_shx^)
    var fonts = List[String]()
    fonts.append("a.XHX")
    fonts.append("a.sYx")
    fonts.append("a.shY")
    fonts.append("a.Shx")
    fonts.append("a.sHx")
    fonts.append("a.shX")
    fonts.append("a.ahx")
    for fi in range(len(fonts)):
        var face = text_entity(
            layer, v3(0, 0, 0), 1.0, Angle64(0.0, RADIAN), "hi"
        )
        face.anchor = TextAnchor(1)
        face.font = fonts[fi]
        painted.add(face^)
    var grid = insert_entity(
        layer, BlockId(0), v3(0, 0, 0), v3(1, 1, 1), Angle64(0.0, RADIAN)
    )
    grid.rows = 2
    grid.row_step = 1.0
    painted.add(grid^)
    var turned = line_entity(layer, v3(0, 0, 0), v3(1, 0, 0))
    turned.extrusion = v3(1, 0, 0)
    painted.add(turned^)
    var leaned = line_entity(layer, v3(0, 0, 0), v3(1, 0, 0))
    leaned.extrusion = v3(0, 1, 0)
    painted.add(leaned^)
    var wide = polyline_entity(
        layer, _pts(v3(0, 0, 0), v3(1, 0, 0)), _nums2(0.0, 0.0), False
    )
    wide.lightweight = True
    wide.uniform_width = True
    wide.start_widths = _nums2(0.2, 0.4)
    wide.end_widths = _nums2(0.2, 0.2)
    painted.add(wide^)
    var named = LineType("SYM")
    named.pattern.append(1.0)
    named.pattern.append(-1.0)
    named.pattern.append(1.0)
    var mark = LineMark()
    mark.kind = 1
    mark.style = ""
    named.marks.append(mark^)
    var other = LineMark()
    other.kind = 1
    other.style = "Missing"
    named.marks.append(other^)
    var known = LineMark()
    known.kind = 1
    known.style = "Standard"
    named.marks.append(known^)
    painted.line_types.append(named^)
    painted.styles[0].width = 0.5
    _ = write_dxf(painted)
    painted.styles[0].width = 1.0
    painted.styles[0].oblique = Angle64(5.0, DEGREE64)
    _ = write_dxf(painted)
    painted.styles[0].oblique = Angle64(0.0, DEGREE64)
    painted.styles[0].font = "txt"
    _ = write_dxf(painted)
    painted.styles[0].font = ""
    painted.styles.append(TextStyle("Extra"))
    _ = write_dxf(painted)
    var refs = ReferenceObjects(0)
    var bare_draw = Drawing()
    _ = write_dxf_sections(bare_draw, refs, include_layouts=True)
    var refs2 = ReferenceObjects(0)
    _ = write_dxf_sections(bare_draw, refs2, include_layouts=False)
    var no_types = Drawing()
    no_types.layers[0].line_type = LineTypeId(0)
    _ = no_types.line_types.pop()
    _ = no_types.line_types.pop()
    var refs3 = ReferenceObjects(0)
    _ = write_dxf_sections(no_types, refs3, include_layouts=False)
    var labeled = Drawing()
    var note = text_entity(layer, v3(0, 0, 0), 1.0, Angle64(0.0, RADIAN), "n")
    note.handle = 0x20
    labeled.add(note^)
    var placed = insert_entity(
        layer, BlockId(0), v3(0, 0, 0), v3(1, 1, 1), Angle64(0.0, RADIAN)
    )
    labeled.blocks.append(Block("H"))
    placed.block = BlockId(0)
    placed.handle = 0x21
    labeled.add(placed^)
    _ = write_dxf(labeled)
    _ = write_dxf(Drawing())

    var header = parse_dxf(
        String(
            "0\nSECTION\n2\nHEADER\n"
            "9\n$CELTSCALE\n40\n0\n"
            "9\n$DIMTXT\n40\n0\n"
            "9\n$DIMSCALE\n40\n0\n"
            "9\n$LWDEFAULT\n370\n-1\n"
            "9\n$LWDEFAULT\n370\n-4\n"
            "9\n$TEXTSIZE\n40\n0\n"
            "9\n$ATTMODE\n70\n-1\n"
            "9\n$ATTMODE\n70\n3\n"
            "0\nENDSEC\n"
            "0\nSECTION\n2\nTABLES\n"
            "0\nTABLE\n2\nLTYPE\n"
            "0\nLTYPE\n2\nMRK\n70\n0\n3\n\n72\n65\n73\n1\n40\n1\n"
            "49\n1\n74\n1\n340\nAA\n49\n-1\n74\n1\n340\nFF\n49\n1\n74\n1\n9\nZ\n"
            "0\nBLOCK_RECORD\n5\n1\n2\nSTRAY\n"
            "0\nSTYLE\n2\nSTRAY\n"
            "0\nDIMSTYLE\n2\nSTRAY\n0\nENDTAB\n"
            "0\nTABLE\n2\nBLOCK_RECORD\n"
            "0\nBLOCK_RECORD\n5\n20\n2\n\n"
            "0\nBLOCK_RECORD\n5\n21\n2\nNAMED\n"
            "0\nBLOCK_RECORD\n5\n\n2\nNAMED\n0\nENDTAB\n"
            "0\nTABLE\n2\nSTYLE\n"
            "0\nSTYLE\n2\nZero\n5\nAA\n70\n0\n41\n1\n"
            "0\nSTYLE\n2\nZero\n70\n0\n41\n0\n"
            "0\nSTYLE\n2\n\n70\n1\n0\nENDTAB\n"
            "0\nTABLE\n2\nDIMSTYLE\n"
            "0\nDIMSTYLE\n2\n\n0\nENDTAB\n0\nENDSEC\n"
            "0\nSECTION\n2\nBLOCKS\n"
            "0\nBLOCK\n2\nNAMED\n10\n0\n20\n0\n"
            "0\nSEQEND\n5\nC1\n"
            "0\nLINE\n5\nBB\n8\n0\n10\n0\n20\n0\n11\n1\n21\n0\n"
            "0\nLEADER\n8\n0\n10\n0\n20\n0\n340\nBB\n"
            "0\nMULTILEADER\n0\nENDBLK\n"
            "0\nENDSEC\n"
            "0\nSECTION\n2\nENTITIES\n"
            "0\nSEQEND\n5\nC2\n"
            "0\nSHAPE\n67\n1\n2\nBOX\n40\n0\n"
            "0\nSEQEND\n67\n1\n5\nC3\n"
            "0\nLWPOLYLINE\n8\n0\n90\n1\n91\n4\n10\n0\n20\n0\n41\n0.5\n"
            "0\nTEXT\n8\n0\n7\nZero\n10\n0\n20\n0\n40\n1\n1\nT\n"
            "0\nLINE\n8\n0\n10\n0\n20\n0\n11\n1\n21\n0\n220\n1\n"
            "0\nLINE\n8\n0\n10\n0\n20\n0\n11\n1\n21\n0\n230\n1\n"
            "0\nLINE\n8\n0\n10\n0\n20\n0\n11\n1\n21\n0\n210\n0\n220\n0\n230\n1\n"
            "0\nIMAGE\n8\n0\n10\n0\n20\n0\n11\n1\n21\n0\n12\n0\n22\n1\n13\n2\n23\n2\n"
            "24\n1\n14\n0\n24\n0\n14\n1\n24\n1\n"
            "0\nDWFUNDERLAY\n8\n0\n10\n0\n20\n0\n21\n1\n11\n0\n21\n0\n11\n1\n21\n1\n"
            "0\nDGNUNDERLAY\n8\n0\n10\n0\n20\n0\n"
            "0\nHELIX\n8\n0\n100\nAcDbEntity\n10\n0\n20\n0\n11\n1\n21\n0\n12\n0\n22\n0\n32\n1\n"
            "40\n1\n41\n1\n42\n1\n"
            "0\nSHAPE\n8\n0\n2\nBOX\n40\n0\n10\n0\n20\n0\n"
            "0\n3DSOLID\n8\n0\n"
            "0\nHATCH\n8\n0\n10\n0\n20\n0\n30\n0\n210\n0\n220\n0\n230\n1\n2\nSOLID\n70\n1\n71\n0\n91\n1\n"
            "92\n2\n93\n4\n72\n0\n73\n1\n10\n0\n20\n0\n10\n1\n20\n0\n10\n1\n20\n1\n10\n0\n20\n1\n97\n0\n75\n0\n76\n1\n"
            "98\n0\n450\n1\n421\n5\n63\n1\n421\n2\n"
            "0\nVIEWPORT\n8\n0\n10\n0\n20\n0\n40\n1\n41\n1\n331\nEE\n340\nFF\n"
            "0\nMULTILEADER\n67\n1\n"
            "0\nMULTILEADER\n300\nCONTEXT_DATA{\n40\n1\n140\n1\n290\n0\n296\n0\n341\n20\n"
            "302\nLEADER{\n10\n0\n20\n0\n10\n0\n20\n0\n303\n}\n301\n}\n"
            "0\nMULTILEADER\n300\nCONTEXT_DATA{\n40\n1\n290\n0\n296\n1\n341\n20\n"
            "16\n0\n26\n1\n36\n1\n15\n0\n25\n0\n35\n0\n301\n}\n"
            "0\nMULTILEADER\n300\nCONTEXT_DATA{\n40\n1\n290\n0\n296\n1\n341\n20\n"
            "16\n1\n26\n0\n36\n1\n301\n}\n"
            "0\nMULTILEADER\n300\nCONTEXT_DATA{\n40\n1\n290\n0\n296\n1\n341\n20\n"
            "16\n1\n26\n1\n36\n0\n301\n}\n"
            "0\nMTEXT\n8\n0\n10\n0\n20\n0\n40\n1\n1\nx\n101\nEmbedded Extra\n"
            "0\nENDSEC\n"
            "0\nSECTION\n2\nOBJECTS\n"
            "0\nLAYOUT\n100\nAcDbLayout\n1\n\n330\n99\n"
            "0\nLAYOUT\n100\nAcDbLayout\n1\n\n330\n21\n"
            "0\nLAYOUT\n100\nAcDbLayout\n1\nTab\n330\n20\n"
            "0\nIMAGEDEF\n5\n\n1\np.png\n"
            "0\nDWFDEFINITION\n5\n\n1\na.dwf\n"
            "0\nDGNDEFINITION\n5\nB1\n1\na.dgn\n2\n1\n"
            "0\nDWFDEFINITION\n5\nB2\n1\nb.dwf\n2\n1\n"
            "0\nENDSEC\n0\nEOF\n"
        )
    )
    assert_true(header.skipped >= 0)
    var plain = parse_dxf(_sat_dxf(False))
    assert_true(len(plain.entities) >= 1)
    var masked = parse_dxf(_sat_dxf(True))
    assert_true(len(masked.entities) >= 1)
    var sat3 = _sat_dxf(False).replace(
        "0\n3DSOLID\n5\n17\n8\n0\n1\n",
        "0\n3DSOLID\n5\n17\n8\n0\n3\n",
    )
    var only3 = parse_dxf(sat3)
    assert_true(len(only3.entities) >= 1)
    var leaders = parse_dxf(
        String(
            "0\nSECTION\n2\nTABLES\n0\nTABLE\n2\nBLOCK_RECORD\n"
            "0\nBLOCK_RECORD\n5\n20\n2\nMARK\n0\nENDTAB\n0\nENDSEC\n"
            "0\nSECTION\n2\nBLOCKS\n0\nBLOCK\n2\nMARK\n10\n0\n20\n0\n"
            "0\nLINE\n10\n0\n20\n0\n11\n1\n21\n0\n0\nENDBLK\n0\nENDSEC\n"
            "0\nSECTION\n2\nENTITIES\n"
            "0\nMULTILEADER\n300\nCONTEXT_DATA{\n40\n1\n140\n1\n290\n0\n296\n0\n"
            "302\nLEADER{\n290\n1\n291\n0\n10\n1\n20\n0\n30\n0\n11\n1\n21\n0\n31\n0\n40\n0\n"
            "304\nLEADER_LINE{\n10\n1\n20\n0\n30\n0\n10\n1\n20\n0\n30\n0\n305\n}\n303\n}\n"
            "301\n}\n"
            "0\nMULTILEADER\n300\nCONTEXT_DATA{\n40\n1\n290\n0\n296\n1\n341\n20\n"
            "16\n0\n26\n1\n36\n1\n15\n0\n25\n0\n35\n0\n301\n}\n"
            "0\nMULTILEADER\n300\nCONTEXT_DATA{\n40\n1\n290\n0\n296\n1\n341\n20\n"
            "16\n1\n26\n0\n36\n1\n301\n}\n"
            "0\nMULTILEADER\n300\nCONTEXT_DATA{\n40\n1\n290\n0\n296\n1\n341\n20\n"
            "16\n1\n26\n1\n36\n0\n301\n}\n"
            "0\nENDSEC\n0\nEOF\n"
        )
    )
    assert_true(len(leaders.entities) >= 1)
    var rect = List[Float64]()
    rect.append(0.0)
    rect.append(1.0)
    var rect_y = List[Float64]()
    rect_y.append(0.0)
    rect_y.append(1.0)
    _ = clip_outline(
        layer,
        v3(0, 0, 0),
        v3(1, 0, 0),
        v3(0, 1, 0),
        2.0,
        2.0,
        True,
        1,
        rect,
        rect_y,
    )


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
