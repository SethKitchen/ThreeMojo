# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""The strokes of a drawing: chords, bulges and nested inserts."""

from extensions.drafting.curves import turn_between
from extensions.drafting.strokes import (
    CHORD_LIMIT,
    INSERT_DEPTH,
    Placement,
    Stroke,
    attachment_instances,
    chord_count,
    dashed_strokes,
    drawing_strokes,
    drawn_color,
    drawn_weight,
    entity_chain,
    grid_moves,
    identity_placement,
    insert_placement,
    is_hidden,
    pattern_strokes,
    spline_point,
)
from extensions.drafting.drawing import (
    Attachment,
    Drawing,
    LineType,
    PatternLine,
    arc_entity,
    circle_entity,
    ellipse_entity,
    hatch_entity,
    face_entity,
    insert_entity,
    line_entity,
    point_entity,
    polyline_entity,
    spline_entity,
    text_entity,
)
from extensions.drafting.ids import (
    BLOCK_COLOR,
    BLOCK_LINE,
    BLOCK_WEIGHT,
    DEFAULT_WEIGHT,
    LAYER_COLOR,
    LAYER_LINE,
    LAYER_WEIGHT,
    LayerId,
    LineTypeId,
)
from extensions.sdf.vector import V3, v3
from std.math import abs, pi, sqrt
from std.testing import (
    TestSuite,
    assert_almost_equal,
    assert_equal,
    assert_false,
    assert_raises,
    assert_true,
)
from units.si import Angle64, DEGREE64, RADIAN


def _near(p: V3, x: Float64, y: Float64, z: Float64) raises:
    assert_almost_equal(p.x, x, atol=1.0e-12)
    assert_almost_equal(p.y, y, atol=1.0e-12)
    assert_almost_equal(p.z, z, atol=1.0e-12)


def _degrees(value: Float64) -> Angle64:
    return Angle64(value, DEGREE64)


def test_chord_count() raises:
    # A sagitta of r(1 - cos 45) makes each chord span 90 degrees.
    var quarter = 1.0 - sqrt(0.5)
    assert_equal(chord_count(1.0, 2.0 * pi, quarter + 1.0e-9), 4)
    assert_equal(chord_count(1.0, -pi, quarter + 1.0e-9), 2)
    assert_equal(chord_count(1.0, 2.0 * pi, 5.0), 3)
    assert_equal(chord_count(1.0, pi, 5.0), 1)
    assert_equal(chord_count(1.0, 0.0, 0.1), 1)


def test_placement() raises:
    _near(identity_placement().apply(v3(1.0, 2.0, 3.0)), 1.0, 2.0, 3.0)
    var place = insert_placement(
        v3(1.0, 0.0, 1.0), v3(5.0, 5.0, 2.0), v3(2.0, 3.0, 4.0), _degrees(90.0)
    )
    _near(place.apply(v3(1.0, 0.0, 1.0)), 5.0, 5.0, 2.0)
    _near(place.apply(v3(2.0, 0.0, 2.0)), 5.0, 7.0, 6.0)
    _near(place.apply(v3(1.0, 1.0, 1.0)), 2.0, 5.0, 2.0)
    var move = Placement(1.0, 0.0, 0.0, 1.0, 1.0, 10.0, 20.0, 30.0)
    var both = place.then(move)
    _near(both.apply(v3(2.0, 0.0, 2.0)), 15.0, 27.0, 36.0)
    var other = move.then(place)
    _near(
        other.apply(v3(0.0, 0.0, 0.0)),
        place.apply(v3(10.0, 20.0, 30.0)).x,
        place.apply(v3(10.0, 20.0, 30.0)).y,
        place.apply(v3(10.0, 20.0, 30.0)).z,
    )


def test_simple_strokes() raises:
    var drawing = Drawing()
    var layer = drawing.layer("A")
    drawing.add(point_entity(layer, v3(1.0, 2.0, 3.0)))
    drawing.add(line_entity(layer, v3(0.0, 0.0, 0.0), v3(1.0, 1.0, 0.0)))
    drawing.add(text_entity(layer, v3(0.0, 0.0, 0.0), 1.0, _degrees(0.0), "x"))
    var strokes = drawing_strokes(drawing, 0.01)
    assert_equal(len(strokes), 2)
    _near(strokes[0].a, 1.0, 2.0, 3.0)
    _near(strokes[0].b, 1.0, 2.0, 3.0)
    _near(strokes[1].b, 1.0, 1.0, 0.0)
    assert_true(strokes[1].layer == layer)
    drawing.point_mode = 34
    drawing.point_size = 0.1
    var marked = drawing_strokes(drawing, 0.01)
    assert_true(len(marked) > 4)
    _near(marked[0].a, 0.95, 2.0, 3.0)
    _near(marked[0].b, 1.05, 2.0, 3.0)
    drawing.point_mode = 1
    assert_equal(len(drawing_strokes(drawing, 0.01)), 1)
    var tall = Drawing()
    var rise = line_entity(
        tall.layer("A"), v3(0.0, 0.0, 0.0), v3(1.0, 0.0, 0.0)
    )
    rise.thickness = 2.0
    tall.add(rise^)
    var extruded = drawing_strokes(tall, 0.01)
    assert_equal(len(extruded), 4)
    _near(extruded[1].a, 0.0, 0.0, 2.0)
    _near(extruded[1].b, 1.0, 0.0, 2.0)
    _near(extruded[2].b, 0.0, 0.0, 2.0)
    var band = Drawing()
    var strip = polyline_entity(
        LayerId(0),
        [v3(0.0, 0.0, 0.0), v3(2.0, 0.0, 0.0)],
        [0.0, 0.0],
        False,
    )
    strip.start_widths = [0.4, 0.4]
    strip.end_widths = [0.4, 0.4]
    band.add(strip^)
    var wide = drawing_strokes(band, 0.01)
    assert_true(len(wide) > 4)
    band.fill_mode = False
    assert_true(len(drawing_strokes(band, 0.01)) < len(wide))
    with assert_raises(contains="A sagitta must be above zero"):
        _ = drawing_strokes(drawing, 0.0)


def test_circle_and_arc() raises:
    var drawing = Drawing()
    var layer = LayerId(0)
    var quarter = 2.0 * (1.0 - sqrt(0.5)) + 1.0e-9
    drawing.add(circle_entity(layer, v3(1.0, 1.0, 5.0), 2.0))
    var strokes = drawing_strokes(drawing, quarter)
    assert_equal(len(strokes), 4)
    _near(strokes[0].a, 3.0, 1.0, 5.0)
    _near(strokes[0].b, 1.0, 3.0, 5.0)
    _near(strokes[3].b, 3.0, 1.0, 5.0)
    var arcs = Drawing()
    arcs.add(
        arc_entity(layer, v3(0.0, 0.0, 0.0), 2.0, _degrees(0.0), _degrees(90.0))
    )
    # An arc that ends before it starts runs through zero degrees.
    arcs.add(
        arc_entity(
            layer, v3(0.0, 0.0, 0.0), 2.0, _degrees(270.0), _degrees(0.0)
        )
    )
    # An end more than a turn past the start is the same arc.
    arcs.add(
        arc_entity(
            layer, v3(0.0, 0.0, 0.0), 2.0, _degrees(0.0), _degrees(450.0)
        )
    )
    var chords = drawing_strokes(arcs, quarter)
    assert_equal(len(chords), 3)
    _near(chords[0].a, 2.0, 0.0, 0.0)
    _near(chords[0].b, 0.0, 2.0, 0.0)
    _near(chords[1].a, 0.0, -2.0, 0.0)
    _near(chords[1].b, 2.0, 0.0, 0.0)
    _near(chords[2].b, 0.0, 2.0, 0.0)


def test_ellipse() raises:
    var drawing = Drawing()
    var layer = LayerId(0)
    # A major axis along y, so the minor axis points along minus x.
    drawing.add(
        ellipse_entity(
            layer,
            v3(1.0, 1.0, 2.0),
            v3(0.0, 4.0, 0.0),
            0.5,
            Angle64(0.0, RADIAN),
            Angle64(2.0 * pi, RADIAN),
        )
    )
    drawing.add(
        ellipse_entity(
            layer,
            v3(0.0, 0.0, 0.0),
            v3(4.0, 0.0, 0.0),
            0.25,
            Angle64(pi, RADIAN),
            Angle64(0.5 * pi, RADIAN),
        )
    )
    var strokes = drawing_strokes(drawing, 4.0 * (1.0 - sqrt(0.5)) + 1.0e-9)
    assert_equal(len(strokes), 7)
    _near(strokes[0].a, 1.0, 5.0, 2.0)
    _near(strokes[0].b, -1.0, 1.0, 2.0)
    _near(strokes[1].b, 1.0, -3.0, 2.0)
    _near(strokes[3].b, 1.0, 5.0, 2.0)
    # The second runs from pi through zero to a quarter turn.
    _near(strokes[4].a, -4.0, 0.0, 0.0)
    _near(strokes[4].b, 0.0, -1.0, 0.0)
    _near(strokes[6].b, 0.0, 1.0, 0.0)


def test_polyline() raises:
    var drawing = Drawing()
    var layer = LayerId(0)
    # A bulge of one is a half circle, counterclockwise from a to b.
    var points: List[V3] = [
        v3(0.0, 0.0, 0.0),
        v3(2.0, 0.0, 0.0),
        v3(2.0, 2.0, 0.0),
    ]
    var bulges: List[Float64] = [1.0, 0.0, -1.0]
    drawing.add(polyline_entity(layer, points^, bulges^, True))
    # The closing arc has a radius of sqrt(2). This sagitta gives it and
    # the first arc two chords each.
    var strokes = drawing_strokes(drawing, sqrt(2.0) - 1.0 + 1.0e-9)
    assert_equal(len(strokes), 5)
    _near(strokes[0].a, 0.0, 0.0, 0.0)
    _near(strokes[0].b, 1.0, -1.0, 0.0)
    _near(strokes[1].b, 2.0, 0.0, 0.0)
    _near(strokes[2].b, 2.0, 2.0, 0.0)
    # The closing arc turns clockwise about (1, 1) through (2, 0).
    _near(strokes[3].b, 2.0, 0.0, 0.0)
    _near(strokes[4].b, 0.0, 0.0, 0.0)
    var open = Drawing()
    var two: List[V3] = [v3(0.0, 0.0, 0.0), v3(0.0, 0.0, 0.0)]
    var bent: List[Float64] = [1.0, 0.0]
    open.add(polyline_entity(layer, two^, bent^, False))
    var lone: List[V3] = [v3(1.0, 1.0, 0.0)]
    var none: List[Float64] = [0.0]
    open.add(polyline_entity(layer, lone^, none^, True))
    assert_equal(len(drawing_strokes(open, 0.1)), 1)


def test_inserts() raises:
    var drawing = Drawing()
    var layer = LayerId(0)
    var inner = drawing.block("Inner")
    var outer = drawing.block("Outer")
    drawing.blocks[inner.value].base = v3(1.0, 0.0, 0.0)
    drawing.add_to_block(
        inner, line_entity(layer, v3(1.0, 0.0, 0.0), v3(2.0, 0.0, 0.0))
    )
    drawing.add_to_block(
        outer,
        insert_entity(
            layer, inner, v3(5.0, 5.0, 0.0), v3(2.0, 2.0, 1.0), _degrees(90.0)
        ),
    )
    drawing.add(
        insert_entity(
            layer, outer, v3(10.0, 0.0, 1.0), v3(1.0, 1.0, 1.0), _degrees(0.0)
        )
    )
    var strokes = drawing_strokes(drawing, 0.1)
    assert_equal(len(strokes), 1)
    _near(strokes[0].a, 15.0, 5.0, 1.0)
    _near(strokes[0].b, 15.0, 7.0, 1.0)
    drawing.add_to_block(
        inner,
        insert_entity(
            layer, outer, v3(0.0, 0.0, 0.0), v3(1.0, 1.0, 1.0), _degrees(0.0)
        ),
    )
    assert_equal(INSERT_DEPTH, 16)
    with assert_raises(contains="nested too deep"):
        _ = drawing_strokes(drawing, 0.1)


def test_spline() raises:
    var layer = LayerId(0)
    var knots: List[Float64] = [0.0, 0.0, 0.0, 1.0, 1.0, 1.0]
    var points: List[V3] = [
        v3(0.0, 0.0, 0.0),
        v3(1.0, 2.0, 0.0),
        v3(2.0, 0.0, 0.0),
    ]
    var curve = spline_entity(
        layer, 2, knots.copy(), points.copy(), List[Float64](), False
    )
    _near(spline_point(curve, 0.5), 1.0, 1.0, 0.0)
    _near(spline_point(curve, 0.25), 0.5, 0.75, 0.0)
    # A parameter outside the curve is moved to its nearer end.
    _near(spline_point(curve, -3.0), 0.0, 0.0, 0.0)
    _near(spline_point(curve, 7.0), 2.0, 0.0, 0.0)
    # A rational curve: a quarter of a circle of radius one.
    var round: List[V3] = [
        v3(1.0, 0.0, 0.0),
        v3(1.0, 1.0, 0.0),
        v3(0.0, 1.0, 0.0),
    ]
    var weights: List[Float64] = [1.0, 0.5 * sqrt(2.0), 1.0]
    var quarter = spline_entity(layer, 2, knots.copy(), round^, weights^, False)
    var half = 0.5 * sqrt(2.0)
    _near(spline_point(quarter, 0.5), half, half, 0.0)
    var drawing = Drawing()
    drawing.add(curve.copy())
    # A large sagitta keeps the chord of the one span.
    var coarse = drawing_strokes(drawing, 10.0)
    assert_equal(len(coarse), 1)
    _near(coarse[0].a, 0.0, 0.0, 0.0)
    _near(coarse[0].b, 2.0, 0.0, 0.0)
    var fine = drawing_strokes(drawing, 0.01)
    assert_true(len(fine) > 4)
    _near(fine[0].a, 0.0, 0.0, 0.0)
    _near(fine[len(fine) - 1].b, 2.0, 0.0, 0.0)
    for index in range(1, len(fine)):
        _near(fine[index].a, fine[index - 1].b.x, fine[index - 1].b.y, 0.0)
    for index in range(len(fine)):
        # Each end is on the curve y = x * (2 - x).
        var x = fine[index].b.x
        assert_almost_equal(fine[index].b.y, x * (2.0 - x), atol=1.0e-12)
    # A curve of degree one is its control polygon, one span each.
    var bent = Drawing()
    var steps: List[Float64] = [0.0, 0.0, 1.0, 2.0, 2.0]
    bent.add(
        spline_entity(layer, 1, steps^, points.copy(), List[Float64](), False)
    )
    var polygon = drawing_strokes(bent, 0.01)
    assert_equal(len(polygon), 2)
    _near(polygon[0].b, 1.0, 2.0, 0.0)
    _near(polygon[1].b, 2.0, 0.0, 0.0)
    # A span of no length gives no stroke.
    var flat = Drawing()
    var same: List[Float64] = [0.0, 0.0, 0.0, 0.0, 0.0]
    var still = spline_entity(
        layer, 1, same^, points.copy(), List[Float64](), False
    )
    _near(spline_point(still, 0.0), 1.0, 2.0, 0.0)
    flat.add(still^)
    assert_equal(len(drawing_strokes(flat, 0.01)), 0)


def test_hatch() raises:
    var layer = LayerId(0)
    var points: List[V3] = [
        v3(0.0, 0.0, 0.0),
        v3(4.0, 0.0, 0.0),
        v3(4.0, 3.0, 0.0),
        v3(1.0, 1.0, 0.0),
        v3(2.0, 1.0, 0.0),
    ]
    var bulges: List[Float64] = [0.0, 0.0, 0.0, 1.0, 1.0]
    var loops: List[Int] = [3, 2]
    var drawing = Drawing()
    drawing.add(hatch_entity(layer, "SOLID", True, points^, bulges^, loops^))
    var strokes = drawing_strokes(drawing, 10.0)
    # Three sides of a triangle, then two half circles of one chord each.
    assert_true(len(strokes) >= 5)
    _near(strokes[2].a, 4.0, 3.0, 0.0)
    _near(strokes[2].b, 0.0, 0.0, 0.0)
    _near(strokes[3].a, 1.0, 1.0, 0.0)
    _near(strokes[3].b, 2.0, 1.0, 0.0)
    _near(strokes[4].b, 1.0, 1.0, 0.0)
    var fine = drawing_strokes(drawing, 0.01)
    assert_true(len(fine) > 11)
    var filled = False
    for index in range(len(fine)):
        if (
            abs(fine[index].a.y - fine[index].b.y) < 1.0e-12
            and fine[index].a.y > 0.05
        ):
            filled = True
    assert_true(filled)


def test_hidden_face_edges() raises:
    var drawing = Drawing()
    drawing.add(
        face_entity(
            LayerId(0),
            v3(0, 0, 0),
            v3(2, 0, 0),
            v3(2, 1, 0),
            v3(2, 1, 0),
            2,
        )
    )
    var strokes = drawing_strokes(drawing, 0.1)
    assert_true(len(strokes) > 2)
    _near(strokes[0].a, 0.0, 0.0, 0.0)
    _near(strokes[0].b, 2.0, 0.0, 0.0)
    _near(strokes[1].a, 2.0, 1.0, 0.0)
    _near(strokes[1].b, 0.0, 0.0, 0.0)
    var hid = False
    var filled = False
    for index in range(len(strokes)):
        if (
            abs(strokes[index].a.x - 2.0) < 1.0e-12
            and abs(strokes[index].b.x - 2.0) < 1.0e-12
        ):
            hid = True
        if (
            abs(strokes[index].a.y - strokes[index].b.y) < 1.0e-12
            and strokes[index].a.y > 0.05
        ):
            filled = True
    assert_false(hid)
    assert_true(filled)
    drawing.fill_mode = False
    assert_equal(len(drawing_strokes(drawing, 0.1)), 2)
    drawing.spl_frame = True
    var shown = drawing_strokes(drawing, 0.1)
    assert_equal(len(shown), 3)
    var edge = False
    for index in range(len(shown)):
        if (
            abs(shown[index].a.x - 2.0) < 1.0e-12
            and abs(shown[index].b.x - 2.0) < 1.0e-12
        ):
            edge = True
    assert_true(edge)


def test_values_of_a_bad_file() raises:
    # Each of these had no end, or asked for too much memory.
    assert_equal(chord_count(1.0e300, 1.0, 0.01), CHORD_LIMIT)
    assert_equal(chord_count(1.0e12, 6.0, 0.01), CHORD_LIMIT)
    assert_almost_equal(turn_between(0.0, 1.0), 1.0)
    assert_almost_equal(turn_between(1.0, 0.0), 2.0 * pi - 1.0)
    assert_almost_equal(turn_between(1.0, 1.0), 2.0 * pi)
    assert_almost_equal(turn_between(0.0, 7.0 * pi), pi)
    for value in [1.0e300, -1.0e300, 1.0e17]:
        var turn = turn_between(0.0, value)
        assert_true(turn > 0.0 and turn <= 2.0 * pi)


def test_strokes_full_coverage() raises:
    var d = Drawing()
    var lay = d.layer("L")
    var hid = d.layer("H")
    d.layers[hid.value].off = True

    # Point marks: modes 0, 1, 2, 3, 4, 5, 32, 64, 96, size <= 0 and < 0
    for mode in [0, 1, 2, 3, 4, 5, 32, 64, 96, 33, 65, 97]:
        var pd = Drawing()
        pd.point_mode = mode
        pd.point_size = -1.0 if mode == 3 else (0.0 if mode == 4 else 1.0)
        pd.add(point_entity(LayerId(0), v3(0, 0, 0)))
        _ = drawing_strokes(pd, 0.25)

    # Zero-length wide segment, end_width-only, short width lists, bulged wide segment, closed wide w/ hidden edge
    var wd = Drawing()
    var ws1 = polyline_entity(
        LayerId(0),
        [v3(0, 0, 0), v3(0, 0, 0), v3(2, 0, 0), v3(2, 2, 0)],
        [0.0, 0.5, 0.0, 0.0],
        True,
    )
    ws1.start_widths = [0.0]
    ws1.end_widths = [0.0, 0.4]
    ws1.hidden = 1 | (1 << 3)
    wd.add(ws1^)
    var ws2 = polyline_entity(
        LayerId(0),
        [v3(0, 0, 0), v3(2, 0, 0), v3(2, 2, 0)],
        [0.0, 0.0, 0.0],
        True,
    )
    ws2.start_widths = [0.3, 0.3, 0.3]
    ws2.end_widths = [0.3, 0.3, 0.3]
    wd.add(ws2^)
    # Filled closed polyline
    var fp = polyline_entity(
        LayerId(0),
        [v3(0, 0, 0), v3(2, 0, 0), v3(2, 2, 0), v3(0, 2, 0)],
        [0.0, 0.0, 0.0, 0.0],
        True,
    )
    fp.filled = True
    wd.add(fp^)
    assert_true(len(drawing_strokes(wd, 0.2)) > 0)
    wd.fill_mode = False
    assert_true(len(drawing_strokes(wd, 0.2)) > 0)

    # Spline hitting depth 12
    var sp = spline_entity(
        LayerId(0),
        2,
        [0.0, 0.0, 0.0, 1.0, 1.0, 1.0],
        [v3(0, 0, 0), v3(5, 10, 0), v3(10, 0, 0)],
        List[Float64](),
        False,
    )
    var sd = Drawing()
    sd.add(sp^)
    assert_true(len(drawing_strokes(sd, 1.0e-9)) > 100)

    # Hidden entity, RGB color, DEFAULT/LAYER/BLOCK weight, zero-vector extrusion & point thickness
    var hd = Drawing()
    var hl = hd.layer("H")
    hd.layers[hl.value].off = True
    hd.add(line_entity(hl, v3(0, 0, 0), v3(1, 0, 0)))
    var c_ent = line_entity(LayerId(0), v3(0, 0, 0), v3(1, 0, 0))
    c_ent.rgb = 0x112233
    c_ent.line_weight = DEFAULT_WEIGHT
    assert_true(drawn_color(hd, c_ent, 7) > 0)
    assert_equal(drawn_weight(hd, c_ent, 50), hd.line_weight)
    c_ent.rgb = -1
    c_ent.color = LAYER_COLOR
    hd.layers[0].rgb = 0x445566
    assert_true(drawn_color(hd, c_ent, 7) > 0)
    c_ent.color = BLOCK_COLOR
    assert_equal(drawn_weight(hd, c_ent, 50), hd.line_weight)
    c_ent.line_weight = BLOCK_WEIGHT
    assert_equal(drawn_weight(hd, c_ent, -1), 25)
    c_ent.line_weight = LAYER_WEIGHT
    hd.layers[0].line_weight = DEFAULT_WEIGHT
    assert_equal(drawn_weight(hd, c_ent, 50), hd.line_weight)
    var zp = point_entity(LayerId(0), v3(0, 0, 0))
    zp.thickness = 2.0
    zp.extrusion = v3(0, 0, 0)
    hd.add(zp^)
    assert_true(len(drawing_strokes(hd, 0.5)) >= 2)

    # Tilted insert
    var td = Drawing()
    var tb = td.block("TB")
    td.add_to_block(tb, line_entity(LayerId(0), v3(0, 0, 0), v3(1, 0, 0)))
    var tins = insert_entity(
        LayerId(0), tb, v3(0, 0, 0), v3(1, 1, 1), _degrees(0.0)
    )
    tins.extrusion = v3(1, 0, 0)
    tins.line_type = BLOCK_LINE
    td.add(tins^)
    assert_equal(len(drawing_strokes(td, 0.5)), 1)

    # Hatch styles 1 & 2 with nested loops and pattern lines + empty/limit pattern_strokes
    var hatch_d = Drawing()
    var hpts: List[V3] = [
        v3(0, 0, 0),
        v3(10, 0, 0),
        v3(10, 10, 0),
        v3(0, 10, 0),
        v3(2, 2, 0),
        v3(8, 2, 0),
        v3(8, 8, 0),
        v3(2, 8, 0),
        v3(4, 4, 0),
        v3(6, 4, 0),
        v3(6, 6, 0),
        v3(4, 6, 0),
    ]
    var hbul: List[Float64] = [
        0.0,
        0.0,
        0.0,
        0.0,
        0.0,
        0.0,
        0.0,
        0.0,
        0.0,
        0.0,
        0.0,
        0.0,
    ]
    var hloops: List[Int] = [4, 4, 4]
    var h1 = hatch_entity(
        LayerId(0), "CUSTOM", False, hpts.copy(), hbul.copy(), hloops.copy()
    )
    h1.hatch_style = 1
    h1.pattern.append(
        PatternLine(Angle64(0.0, RADIAN), v3(0, 0, 0), v3(0, 2, 0), [1.0, -0.5])
    )
    hatch_d.add(h1^)
    var h2 = hatch_entity(
        LayerId(0), "CUSTOM", False, hpts.copy(), hbul.copy(), hloops.copy()
    )
    h2.hatch_style = 2
    hatch_d.add(h2^)
    assert_true(len(drawing_strokes(hatch_d, 0.5)) > 12)
    assert_equal(
        len(
            pattern_strokes(
                PatternLine(
                    Angle64(0.0, RADIAN),
                    v3(0, 0, 0),
                    v3(0, 1, 0),
                    List[Float64](),
                ),
                List[Stroke](),
                0.0,
            )
        ),
        0,
    )
    var big_border: List[Stroke] = [
        Stroke(v3(0, 0, 0), v3(100000, 0, 0), LayerId(0)),
        Stroke(v3(100000, 0, 0), v3(100000, 1, 0), LayerId(0)),
        Stroke(v3(100000, 1, 0), v3(0, 1, 0), LayerId(0)),
        Stroke(v3(0, 1, 0), v3(0, 0, 0), LayerId(0)),
    ]
    assert_equal(
        len(
            pattern_strokes(
                PatternLine(
                    Angle64(0.0, RADIAN),
                    v3(0, 0, 0),
                    v3(0, 0.5, 0),
                    [0.1, -0.1],
                ),
                big_border,
                0.0,
            )
        ),
        0,
    )

    # Dashed strokes & _fit_scale edge cases + pline_gen = False
    var dd = Drawing()
    var lt1 = LineType("D")
    lt1.pattern = [0.5, -0.25]
    dd.line_types.append(lt1^)
    var lt2 = LineType("BAD")
    lt2.pattern = [-0.5, 0.5]
    dd.line_types.append(lt2^)
    var lt3 = LineType("NOGAP")
    lt3.pattern = [1.0]
    dd.line_types.append(lt3^)
    var dp = polyline_entity(
        LayerId(0),
        [v3(0, 0, 0), v3(0.2, 0, 0), v3(0.4, 0, 0)],
        [0.0, 0.0, 0.0],
        False,
    )
    dp.line_type = LineTypeId(1)
    dp.pline_gen = False
    dd.add(dp^)
    var dp2 = line_entity(LayerId(0), v3(0, 0, 0), v3(1, 0, 0))
    dp2.line_type = LineTypeId(2)
    dd.add(dp2^)
    var dp3 = line_entity(LayerId(0), v3(0, 0, 0), v3(1, 0, 0))
    dp3.line_type = LineTypeId(3)
    dd.add(dp3^)
    var dp4 = polyline_entity(
        LayerId(0), [v3(0, 0, 0), v3(0, 0, 0)], [0.0, 0.0], False
    )
    dp4.line_type = LineTypeId(1)
    dp4.pline_gen = False
    dd.add(dp4^)
    assert_true(len(drawing_strokes(dd, 0.1)) > 0)
    assert_equal(len(dashed_strokes(List[Stroke](), [1.0, -1.0], 1.0)), 0)

    # grid_moves with rows=0
    var gi = insert_entity(
        LayerId(0), tb, v3(0, 0, 0), v3(1, 1, 1), _degrees(0.0)
    )
    gi.rows = 0
    assert_equal(len(grid_moves(gi)), 0)

    # attachment_instances: hidden image, hidden underlay, wipeout, deep nesting
    var ad = Drawing()
    var img = point_entity(LayerId(0), v3(0, 0, 0))
    var a1 = Attachment("IMAGE", v3(0, 0, 0), List[Float64](), List[Float64]())
    a1.flags = 0
    img.attachment = a1^
    img.text = "x.png"
    assert_true(is_hidden(ad, img))
    ad.add(img^)
    var und = point_entity(LayerId(0), v3(0, 0, 0))
    var a2 = Attachment(
        "PDFUNDERLAY", v3(0, 0, 0), List[Float64](), List[Float64]()
    )
    a2.flags = 0
    und.attachment = a2^
    und.text = "x.pdf"
    assert_true(is_hidden(ad, und))
    var wp = point_entity(LayerId(0), v3(0, 0, 0))
    var a3 = Attachment(
        "WIPEOUT", v3(0, 0, 0), List[Float64](), List[Float64]()
    )
    a3.flags = 3
    wp.attachment = a3^
    wp.text = "w"
    ad.add(wp^)
    assert_equal(len(attachment_instances(ad, True)), 0)
    var self_b = ad.block("Self")
    ad.add_to_block(
        self_b,
        insert_entity(
            LayerId(0), self_b, v3(0, 0, 0), v3(1, 1, 1), _degrees(0.0)
        ),
    )
    ad.add(
        insert_entity(
            LayerId(0), self_b, v3(0, 0, 0), v3(1, 1, 1), _degrees(0.0)
        )
    )
    with assert_raises(contains="nested too deep"):
        _ = attachment_instances(ad, True)

    # entity_chain refusal
    with assert_raises(contains="A sagitta must be above zero"):
        _ = entity_chain(d, d.entities, 0.0)


def test_strokes_gaps_coverage() raises:
    # drawn_color variants + drawn_weight default/negative fallback
    var d = Drawing()
    var l_rgb = d.layer("RGB")
    d.layers[l_rgb.value].rgb = 0x112233
    var l_idx = d.layer("IDX")
    d.layers[l_idx.value].color = 3
    d.layers[l_idx.value].line_weight = DEFAULT_WEIGHT
    d.line_weight = -1
    var e1 = line_entity(l_rgb, v3(0, 0, 0), v3(1, 0, 0))
    e1.rgb = 0x445566
    assert_true(drawn_color(d, e1, 7) > 0)
    e1.rgb = -1
    e1.color = LAYER_COLOR
    assert_true(drawn_color(d, e1, 7) > 0)
    e1.layer = l_idx
    assert_equal(drawn_color(d, e1, 7), 3)
    e1.color = BLOCK_COLOR
    assert_equal(drawn_color(d, e1, 9), 9)
    e1.color = 2
    assert_equal(drawn_color(d, e1, 9), 2)
    e1.line_weight = LAYER_WEIGHT
    assert_equal(drawn_weight(d, e1, 13), 25)
    e1.line_weight = BLOCK_WEIGHT
    assert_equal(drawn_weight(d, e1, 13), 13)
    e1.line_weight = 50
    assert_equal(drawn_weight(d, e1, 13), 50)

    # attachment_instances with nested visible image & apply() & paper=True
    var blk = d.block("ImgBlk")
    var img = point_entity(LayerId(0), v3(0, 0, 0))
    var a1 = Attachment("IMAGE", v3(0, 0, 0), List[Float64](), List[Float64]())
    a1.flags = 1
    img.attachment = a1^
    img.text = "photo.png"
    d.add_to_block(blk, img^)
    d.add_to_block(blk, line_entity(LayerId(0), v3(0, 0, 0), v3(1, 0, 0)))
    var ins = insert_entity(
        LayerId(0), blk, v3(1, 2, 0), v3(1, 1, 1), _degrees(0.0)
    )
    d.add(ins^)
    var insts = attachment_instances(d, True, False)
    assert_equal(len(insts), 1)
    var p = insts[0].apply(v3(1, 0, 0))
    assert_almost_equal(p.x, 2.0)
    assert_equal(len(attachment_instances(d, True, True)), 0)
    d.paper.append(line_entity(LayerId(0), v3(0, 0, 0), v3(1, 0, 0)))
    assert_equal(len(attachment_instances(d, False, True)), 0)

    # Wide polyline with zero-length segment (hits _band reach == 0.0)
    var wp = polyline_entity(
        LayerId(0), [v3(0, 0, 0), v3(0, 0, 0)], [0.0, 0.0], False
    )
    wp.start_widths = [0.2, 0.2]
    wp.end_widths = [0.2, 0.2]
    d.add(wp^)

    # Multiline entity (POLYLINE_ENTITY with line_cuts)
    var ml = polyline_entity(
        LayerId(0), [v3(0, 0, 0), v3(2, 0, 0)], [0.0, 0.0], False
    )
    var cut0: List[Float64] = [0.5]
    ml.line_cuts.append(cut0^)
    d.add(ml^)

    # entity_chain with sagitta > 0 (hits 1559-1572)
    var ec = entity_chain(d, d.entities, 0.1)
    assert_true(len(ec) > 0)
    assert_true(len(drawing_strokes(d, 0.1)) > 0)

    # Dashed polyline with empty/zero pattern & short segment (covers _fit_scale branches)
    var dd = Drawing()
    var lt_short = LineType("SHORT")
    lt_short.pattern = [10.0, -2.0]
    dd.line_types.append(lt_short^)
    var lt_short_id = LineTypeId(len(dd.line_types) - 1)
    var sp = polyline_entity(
        LayerId(0), [v3(0, 0, 0), v3(1, 0, 0)], [0.0, 0.0], False
    )
    sp.line_type = lt_short_id
    sp.pline_gen = False
    dd.add(sp^)
    # zero-length segment
    var sp0 = polyline_entity(
        LayerId(0), [v3(0, 0, 0), v3(0, 0, 0)], [0.0, 0.0], False
    )
    sp0.line_type = lt_short_id
    sp0.pline_gen = False
    dd.add(sp0^)
    # long segment (length > first)
    var lt_fit = LineType("FIT")
    lt_fit.pattern = [1.0, -0.5]
    dd.line_types.append(lt_fit^)
    var lt_fit_id = LineTypeId(len(dd.line_types) - 1)
    var sp_long = polyline_entity(
        LayerId(0), [v3(0, 0, 0), v3(5, 0, 0)], [0.0, 0.0], False
    )
    sp_long.line_type = lt_fit_id
    sp_long.pline_gen = False
    dd.add(sp_long^)
    # pline_gen=True
    var sp_gen = polyline_entity(
        LayerId(0), [v3(0, 0, 0), v3(5, 0, 0)], [0.0, 0.0], False
    )
    sp_gen.line_type = lt_fit_id
    sp_gen.pline_gen = True
    dd.add(sp_gen^)
    # pattern[0] <= 0.0
    var lt_zero = LineType("ZERO")
    lt_zero.pattern = [0.0, -1.0]
    dd.line_types.append(lt_zero^)
    var sp_z = polyline_entity(
        LayerId(0), [v3(0, 0, 0), v3(3, 0, 0)], [0.0, 0.0], False
    )
    sp_z.line_type = LineTypeId(len(dd.line_types) - 1)
    sp_z.pline_gen = False
    dd.add(sp_z^)
    # scale <= 0.0 raises
    var dd_s0 = Drawing()
    var lt_s0 = LineType("FIT0")
    lt_s0.pattern = [1.0, -0.5]
    dd_s0.line_types.append(lt_s0^)
    var sp_s0 = polyline_entity(
        LayerId(0), [v3(0, 0, 0), v3(3, 0, 0)], [0.0, 0.0], False
    )
    sp_s0.line_type = LineTypeId(len(dd_s0.line_types) - 1)
    sp_s0.line_scale = 0.0
    sp_s0.pline_gen = False
    with assert_raises(contains="above zero"):
        dd_s0.add(sp_s0^)
    # dashed on POINT, HATCH, filled entity (covers 1427)
    var pt_d = point_entity(LayerId(0), v3(0, 0, 0))
    pt_d.line_type = lt_fit_id
    dd.add(pt_d^)
    var ht_d = hatch_entity(
        LayerId(0),
        "PAT",
        False,
        [v3(0, 0, 0), v3(2, 0, 0), v3(2, 2, 0)],
        [0.0, 0.0, 0.0],
        [3],
    )
    ht_d.line_type = lt_fit_id
    ht_d.pattern.append(
        PatternLine(
            Angle64(0.0, RADIAN), v3(0, 0, 0), v3(0, 1, 0), List[Float64]()
        )
    )
    dd.add(ht_d^)
    var fil_d = polyline_entity(
        LayerId(0),
        [v3(0, 0, 0), v3(1, 0, 0), v3(1, 1, 0)],
        [0.0, 0.0, 0.0],
        True,
    )
    fil_d.filled = True
    fil_d.line_type = lt_fit_id
    dd.add(fil_d^)
    # wide polyline with bulge!=0 and chord==0 + fill_mode=False (covers 451, 491)
    var wb = polyline_entity(
        LayerId(0), [v3(0, 0, 0), v3(0, 0, 0)], [0.5, 0.0], False
    )
    wb.start_widths = [0.2, 0.2]
    wb.end_widths = [0.2, 0.2]
    dd.add(wb^)
    # extruded zero-length line with zero extrusion (covers 1456, 1460, 1479)
    var ex0 = line_entity(LayerId(0), v3(0, 0, 0), v3(0, 0, 0))
    ex0.thickness = 2.0
    ex0.extrusion = v3(0.0, 0.0, 0.0)
    dd.add(ex0^)
    # tilted insert with empty block + insert with rows=0 (covers 746, 884, 1381, 1398)
    var empty_blk = dd.block("EmptyBlk")
    var ins_empty = insert_entity(
        LayerId(0), empty_blk, v3(0, 0, 0), v3(1, 1, 1), _degrees(0.0)
    )
    ins_empty.extrusion = v3(0.0, 1.0, 0.0)
    dd.add(ins_empty^)
    var ins_r0 = insert_entity(
        LayerId(0), empty_blk, v3(0, 0, 0), v3(1, 1, 1), _degrees(0.0)
    )
    ins_r0.rows = 0
    assert_equal(len(grid_moves(ins_r0)), 0)
    with assert_raises(contains="count of copies"):
        dd.add(ins_r0^)
    # hatch with empty loop raises validation error
    with assert_raises(contains="two vertices"):
        var ht_e = hatch_entity(
            LayerId(0), "E", False, List[V3](), List[Float64](), [0]
        )
        dd.add(ht_e^)
    # hidden attachment cases (covers 771, 866)
    var img_off = point_entity(LayerId(0), v3(0, 0, 0))
    var a_off = Attachment(
        "IMAGE", v3(0, 0, 0), List[Float64](), List[Float64]()
    )
    a_off.flags = 0
    img_off.attachment = a_off^
    img_off.text = "off.png"
    dd.add(img_off^)
    var pdf_off = point_entity(LayerId(0), v3(0, 0, 0))
    var a_pdf = Attachment(
        "PDFUNDERLAY", v3(0, 0, 0), List[Float64](), List[Float64]()
    )
    a_pdf.flags = 0
    pdf_off.attachment = a_pdf^
    pdf_off.text = "a.pdf"
    dd.add(pdf_off^)
    var wipe = point_entity(LayerId(0), v3(0, 0, 0))
    var a_wipe = Attachment(
        "WIPEOUT", v3(0, 0, 0), List[Float64](), List[Float64]()
    )
    a_wipe.flags = 1
    wipe.attachment = a_wipe^
    wipe.text = "w"
    dd.add(wipe^)
    var img_notext = point_entity(LayerId(0), v3(0, 0, 0))
    var a_nt = Attachment(
        "IMAGE", v3(0, 0, 0), List[Float64](), List[Float64]()
    )
    a_nt.flags = 1
    img_notext.attachment = a_nt^
    dd.add(img_notext^)
    var pdf_on = point_entity(LayerId(0), v3(0, 0, 0))
    var a_pon = Attachment(
        "PDFUNDERLAY", v3(0, 0, 0), List[Float64](), List[Float64]()
    )
    a_pon.flags = 2
    pdf_on.attachment = a_pon^
    pdf_on.text = "on.pdf"
    dd.add(pdf_on^)
    assert_equal(len(attachment_instances(dd, True, False)), 0)
    assert_equal(len(attachment_instances(dd, False, False)), 1)
    assert_true(len(drawing_strokes(dd, 0.1)) > 0)
    dd.fill_mode = False
    assert_true(len(drawing_strokes(dd, 0.1)) > 0)
    # drawn_weight with drawing.line_weight = DEFAULT_WEIGHT (covers 820)
    dd.line_weight = DEFAULT_WEIGHT
    var ew = line_entity(LayerId(0), v3(0, 0, 0), v3(1, 0, 0))
    ew.line_weight = DEFAULT_WEIGHT
    assert_equal(drawn_weight(dd, ew, DEFAULT_WEIGHT), 25)
    # Empty drawing strokes
    assert_equal(len(drawing_strokes(Drawing(), 0.1)), 0)
    # pattern_strokes with empty border
    var none_d = List[Float64]()
    assert_equal(
        len(
            pattern_strokes(
                PatternLine(
                    Angle64(0.0, RADIAN), v3(0, 0, 0), v3(0, 1, 0), none_d^
                ),
                List[Stroke](),
                0.0,
            )
        ),
        0,
    )
    # Coverage: dashed_strokes empty pattern / empty strokes (950, 957 c1)
    var s_one = List[Stroke]()
    s_one.append(Stroke(v3(0, 0, 0), v3(4, 0, 0), LayerId(0)))
    assert_equal(len(dashed_strokes(s_one, List[Float64](), 1.0)), 1)
    var p_dash: List[Float64] = [1.0, -1.0]
    assert_equal(len(dashed_strokes(List[Stroke](), p_dash, 1.0)), 0)
    assert_equal(len(dashed_strokes(s_one, p_dash, 0.0)), 1)
    # Coverage: pattern_strokes where a row falls wholly in a gap (717 False)
    var gap_box = List[Stroke]()
    gap_box.append(Stroke(v3(0.0, 0.0, 0.0), v3(1.0, 0.0, 0.0), LayerId(0)))
    gap_box.append(Stroke(v3(1.0, 0.0, 0.0), v3(1.0, 1.0, 0.0), LayerId(0)))
    gap_box.append(Stroke(v3(1.0, 1.0, 0.0), v3(0.0, 1.0, 0.0), LayerId(0)))
    gap_box.append(Stroke(v3(0.0, 1.0, 0.0), v3(0.0, 0.0, 0.0), LayerId(0)))
    var gap_d: List[Float64] = [0.01, -10.0]
    assert_true(
        len(
            pattern_strokes(
                PatternLine(
                    Angle64(0.0, RADIAN), v3(2.0, 0.5, 0.0), v3(0, 1, 0), gap_d^
                ),
                gap_box,
                0.0,
            )
        )
        == 0
    )
    # Coverage: AttachmentInstance.apply with empty _steps (840 False)
    var ai_top = attachment_instances(dd, False, False)[0].copy()
    _ = ai_top.apply(v3(1.0, 2.0, 0.0))
    # Coverage: wide 1-point polyline, non-closed filled polyline, 1-point filled,
    # pure-Z extruded line, vertical extruded line, empty extruded hatch,
    # dashed 1-point polyline with pline_gen=False, solid hatch with 0 kept walls
    var dc = Drawing()
    var ltx = LineType("DASHX")
    ltx.pattern = [0.5, -0.5]
    dc.line_types.append(ltx^)
    var dl = LineTypeId(len(dc.line_types) - 1)
    var wp1 = polyline_entity(LayerId(0), [v3(0, 0, 0)], [0.0], False)
    wp1.start_widths = [0.5]
    wp1.end_widths = [0.5]
    wp1.line_type = dl
    wp1.pline_gen = False
    wp1.thickness = 1.0
    dc.add(wp1^)
    var fp_open = polyline_entity(
        LayerId(0), [v3(0, 0, 0), v3(1, 0, 0)], [0.0, 0.0], False
    )
    fp_open.filled = True
    dc.add(fp_open^)
    var fp_1 = polyline_entity(LayerId(0), [v3(0, 0, 0)], [0.0], True)
    fp_1.filled = True
    dc.add(fp_1^)
    var fp_deg = polyline_entity(
        LayerId(0), [v3(0, 0, 0), v3(0, 0, 0)], [0.0, 0.0], True
    )
    fp_deg.filled = True
    dc.add(fp_deg^)
    var ex_v = line_entity(LayerId(0), v3(0, 0, 0), v3(0, 1, 0))
    ex_v.thickness = 1.0
    dc.add(ex_v^)
    var ex_z = line_entity(LayerId(0), v3(0, 0, 0), v3(0, 0, 2))
    ex_z.thickness = 1.0
    dc.add(ex_z^)
    var ht_none = hatch_entity(
        LayerId(0),
        "SOLID",
        True,
        [v3(0, 0, 0), v3(2, 0, 0), v3(2, 2, 0), v3(0, 2, 0)],
        [0.0, 0.0, 0.0, 0.0],
        [4],
    )
    ht_none.hatch_style = 2  # ignore mode? test both style values
    dc.add(ht_none^)
    var ht_outer = hatch_entity(
        LayerId(0),
        "SOLID",
        True,
        [
            v3(0, 0, 0),
            v3(4, 0, 0),
            v3(4, 4, 0),
            v3(0, 4, 0),
            v3(1, 1, 0),
            v3(3, 1, 0),
            v3(3, 3, 0),
            v3(1, 3, 0),
        ],
        [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
        [4, 4],
    )
    ht_outer.hatch_style = 1
    dc.add(ht_outer^)
    _ = drawing_strokes(dc, 0.1)
    # Coverage: zero-copy insert columns=0 (746 False)
    var ins_c0 = insert_entity(
        LayerId(0), empty_blk, v3(0, 0, 0), v3(1, 1, 1), _degrees(0.0)
    )
    ins_c0.columns = 0
    assert_equal(len(grid_moves(ins_c0)), 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
