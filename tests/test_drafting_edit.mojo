# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Edits of drawing entities, checked against the strokes they give."""

from extensions.drafting.drawing import (
    Attachment,
    Attribute,
    Drawing,
    PatternLine,
    arc_entity,
    circle_entity,
    ellipse_entity,
    insert_entity,
    line_entity,
    polyline_entity,
    text_entity,
)
from extensions.drafting.edit import (
    mirror_placement,
    move_placement,
    placed_entity,
    scale_placement,
    turn_placement,
)
from extensions.drafting.ids import ENDLESS_ENTITY, LayerId, RAY_ENTITY
from extensions.drafting.mesh import MeshTopology
from extensions.drafting.strokes import Placement, drawing_strokes
from extensions.sdf.vector import V3, distance, v3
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


def _drawing() raises -> Drawing:
    """Return a drawing with one entity of each curved kind."""
    var out = Drawing()
    var block = out.block("Part")
    out.add_to_block(block, line_entity(ZERO, v3(0, 0, 0), v3(2, 1, 0)))
    out.add(
        arc_entity(
            ZERO,
            v3(1, 2, 0),
            3.0,
            Angle64(20, DEGREE64),
            Angle64(130, DEGREE64),
        )
    )
    out.add(
        ellipse_entity(
            ZERO,
            v3(4, 1, 0),
            v3(2, 1, 0),
            0.5,
            Angle64(10, DEGREE64),
            Angle64(200, DEGREE64),
        )
    )
    var points: List[V3] = [v3(0, 0, 0), v3(3, 0, 0), v3(3, 2, 0)]
    var bulges: List[Float64] = [0.5, 0.0, -0.3]
    out.add(polyline_entity(ZERO, points^, bulges^, True))
    out.add(
        insert_entity(
            ZERO, block, v3(5, 6, 0), v3(1, 2, 1), Angle64(30, DEGREE64)
        )
    )
    return out^


def _agree(place: Placement) raises:
    """Check that the strokes of the images are the images of the strokes."""
    var before = _drawing()
    var after = _drawing()
    for index in range(len(before.entities)):
        after.entities[index] = placed_entity(before.entities[index], place)
    # A sagitta this large gives each arc a chord count that scale keeps.
    var a = drawing_strokes(before, 1000.0)
    var b = drawing_strokes(after, 1000.0)
    assert_equal(len(a), len(b))
    for index in range(len(a)):
        var p = place.apply(a[index].a)
        var q = place.apply(a[index].b)
        # A mirrored curve runs from its other end, so its chords come in
        # the opposite order.
        var nearest = 1.0e9
        for other in range(len(b)):
            ref s = b[other]
            var same = distance(p, s.a) + distance(q, s.b)
            var turned = distance(p, s.b) + distance(q, s.a)
            nearest = min(nearest, min(same, turned))
        assert_true(nearest < 1.0e-9, String("stroke ", index))


def test_each_edit_moves_the_strokes() raises:
    _agree(move_placement(v3(3, -4, 2)))
    _agree(turn_placement(v3(1, 1, 0), Angle64(75, DEGREE64)))
    _agree(scale_placement(v3(2, 0, 0), 2.5))
    var mirror = mirror_placement(v3(1, 0, 0), v3(3, 1, 0))
    _agree(mirror)
    _agree(mirror.then(scale_placement(v3(0, 1, 0), 0.5)))


def test_circle_and_text() raises:
    var circle = placed_entity(
        circle_entity(ZERO, v3(1, 0, 0), 2.0), scale_placement(v3(0, 0, 0), 3.0)
    )
    assert_almost_equal(circle.radius, 6.0)
    assert_almost_equal(circle.points[0].x, 3.0)
    var text = text_entity(
        ZERO, v3(1, 0, 0), 2.0, Angle64(30, DEGREE64), "Room"
    )
    text.attributes.append(
        Attribute("TAG", "7", v3(1, 0, 0), 1.0, Angle64(0, DEGREE64))
    )
    var turned = placed_entity(
        text, turn_placement(v3(0, 0, 0), Angle64(90, DEGREE64))
    )
    assert_almost_equal(turned.start.to(DEGREE64), 120.0)
    assert_almost_equal(turned.points[0].y, 1.0)
    assert_almost_equal(turned.attributes[0].rotation.to(DEGREE64), 90.0)
    assert_almost_equal(turned.attributes[0].at.y, 1.0)
    assert_equal(turned.text, "Room")
    var flipped = placed_entity(
        text, mirror_placement(v3(0, 0, 0), v3(0, 1, 0)), True
    )
    assert_true(flipped.backward)
    var kept = placed_entity(text, mirror_placement(v3(0, 0, 0), v3(0, 1, 0)))
    assert_false(kept.backward)


def test_refusals() raises:
    with assert_raises(contains="above zero"):
        _ = scale_placement(v3(0, 0, 0), 0.0)
    with assert_raises(contains="two different points"):
        _ = mirror_placement(v3(1, 1, 0), v3(1, 1, 5))
    var line = line_entity(ZERO, v3(0, 0, 0), v3(1, 0, 0))
    with assert_raises(contains="one factor"):
        _ = placed_entity(line, Placement(2, 0, 0, 1, 1, 0, 0, 0))
    with assert_raises(contains="one factor"):
        _ = placed_entity(line, Placement(0, 0, 0, 0, 0, 0, 0, 0))


def test_edit_attachments_mesh_and_rays() raises:
    var shift = move_placement(v3(2, 3, 4))
    var mir = mirror_placement(v3(0, 0, 0), v3(0, 1, 0))

    var img = line_entity(ZERO, v3(0, 0, 0), v3(1, 0, 0))
    img.attachment = Attachment("IMAGE", v3(1, 0, 0), [0.0, 1.0], [0.0, 1.0])
    img.attachment.value().u = v3(1, 0, 0)
    img.attachment.value().v = v3(0, 1, 0)
    var img2 = placed_entity(img, shift)
    assert_almost_equal(img2.attachment.value().origin.x, 3.0)

    var ul = line_entity(ZERO, v3(0, 0, 0), v3(1, 0, 0))
    ul.attachment = Attachment(
        "PDFUNDERLAY", v3(0, 0, 0), [0.0, 1.0], [0.0, 1.0]
    )
    ul.attachment.value().normal = v3(0, 0, 1)
    ul.attachment.value().scale = v3(2, 2, 2)
    var ul2 = placed_entity(ul, mir)
    assert_almost_equal(ul2.attachment.value().scale.y, -2.0)

    var poly = polyline_entity(
        ZERO, [v3(0, 0, 0), v3(1, 0, 0)], [0.0, 0.0], False
    )
    poly.seeds.append(v3(0.5, 0.5, 0))
    poly.start_widths.append(0.2)
    poly.end_widths.append(0.4)
    poly.mesh = MeshTopology([v3(0, 0, 0), v3(1, 1, 0)])
    poly.pattern.append(
        PatternLine(Angle64(0, DEGREE64), v3(0, 0, 0), v3(1, 0, 0), [0.5])
    )
    var poly2 = placed_entity(poly, scale_placement(v3(0, 0, 0), 2.0))
    assert_almost_equal(poly2.mesh.value().vertices[1].x, 2.0)
    assert_almost_equal(poly2.seeds[0].x, 1.0)
    assert_almost_equal(poly2.start_widths[0], 0.4)
    assert_almost_equal(poly2.end_widths[0], 0.8)
    assert_almost_equal(poly2.pattern[0].dashes[0], 1.0)

    var empty_mesh = line_entity(ZERO, v3(0, 0, 0), v3(1, 0, 0))
    empty_mesh.mesh = MeshTopology(List[V3]())
    _ = placed_entity(empty_mesh, shift)
    _ = placed_entity(line_entity(ZERO, v3(0, 0, 0), v3(1, 0, 0)), mir)
    var no_pt_ent = line_entity(ZERO, v3(0, 0, 0), v3(1, 0, 0))
    no_pt_ent.points.clear()
    _ = placed_entity(no_pt_ent, shift)

    var ray = line_entity(ZERO, v3(1, 0, 0), v3(1, 0, 0))
    ray.kind = RAY_ENTITY
    var ray2 = placed_entity(ray, shift)
    assert_almost_equal(ray2.points[1].x, 1.0)
    _ = placed_entity(ray, mir)

    var xline = line_entity(ZERO, v3(1, 0, 0), v3(0, 1, 0))
    xline.kind = ENDLESS_ENTITY
    var xline2 = placed_entity(xline, shift)
    assert_almost_equal(xline2.points[1].y, 1.0)

    var empty_dashes = line_entity(ZERO, v3(0, 0, 0), v3(1, 0, 0))
    empty_dashes.pattern.append(
        PatternLine(
            Angle64(0, DEGREE64), v3(0, 0, 0), v3(1, 0, 0), List[Float64]()
        )
    )
    empty_dashes.measure_points.append(v3(1, 2, 0))
    var ed2 = placed_entity(empty_dashes, shift)
    assert_almost_equal(ed2.measure_points[0].x, 3.0)

    var ell = ellipse_entity(
        ZERO,
        v3(0, 0, 0),
        v3(2, 0, 0),
        0.5,
        Angle64(0, DEGREE64),
        Angle64(90, DEGREE64),
    )
    var ell_plain = placed_entity(ell, shift)
    assert_almost_equal(ell_plain.points[0].x, 2.0)
    var ell_mir = placed_entity(ell, mir)
    assert_almost_equal(ell_mir.start.to(DEGREE64), 270.0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
