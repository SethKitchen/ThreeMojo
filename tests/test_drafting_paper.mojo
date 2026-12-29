# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""The paper space, and the lines that have one end or none."""

from extensions.drafting.drawing import (
    Drawing,
    insert_entity,
    line_entity,
    parse_dxf,
    polyline_entity,
    ray_entity,
    write_dxf,
)
from extensions.drafting.edit import mirror_placement, placed_entity
from extensions.drafting.ids import ENDLESS_ENTITY, LayerId, RAY_ENTITY
from extensions.drafting.strokes import drawing_strokes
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


def test_paper_space() raises:
    var drawing = Drawing()
    var block = drawing.block("Title")
    drawing.add(line_entity(ZERO, v3(0, 0, 0), v3(1, 0, 0)))
    var points: List[V3] = [v3(0, 0, 0), v3(1, 0, 0), v3(1, 1, 0)]
    var bulges: List[Float64] = [0.0, 0.0, 0.0]
    drawing.add_to_paper(polyline_entity(ZERO, points^, bulges^, True))
    drawing.add_to_paper(
        insert_entity(
            ZERO, block, v3(2, 0, 0), v3(1, 1, 1), Angle64(0, DEGREE64)
        )
    )
    var text = write_dxf(drawing)
    var again = parse_dxf(text)
    assert_equal(len(again.entities), 1)
    assert_equal(len(again.paper), 2)
    # The vertices go with their polyline.
    assert_equal(len(again.paper[0].points), 3)
    assert_equal(write_dxf(again), text)
    assert_equal(len(drawing_strokes(again, 0.1)), 1)
    with assert_raises(contains="names no layer"):
        drawing.add_to_paper(line_entity(LayerId(9), v3(0, 0, 0), v3(1, 0, 0)))


def test_rays() raises:
    var drawing = Drawing()
    drawing.add(ray_entity(ZERO, v3(1, 2, 0), v3(0, 1, 0), False))
    drawing.add(ray_entity(ZERO, v3(3, 4, 0), v3(1, 0, 0), True))
    var again = parse_dxf(write_dxf(drawing))
    assert_true(again.entities[0].kind == RAY_ENTITY)
    assert_true(again.entities[1].kind == ENDLESS_ENTITY)
    assert_almost_equal(again.entities[1].points[0].y, 4.0)
    assert_almost_equal(again.entities[1].points[1].x, 1.0)
    assert_equal(len(drawing_strokes(again, 0.1)), 0)
    # A mirror across x = 1 moves the point and turns the direction.
    var image = placed_entity(
        again.entities[1], mirror_placement(v3(1, 0, 0), v3(1, 1, 0))
    )
    assert_almost_equal(image.points[0].x, -1.0)
    assert_almost_equal(image.points[1].x, -1.0)
    with assert_raises(contains="direction must"):
        _ = ray_entity(ZERO, v3(1, 2, 0), v3(0, 0, 0), False)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
