# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Object planes of planar entities, from the DXF arbitrary axis rule."""

from extensions.drafting.drawing import (
    Drawing,
    circle_entity,
    ocs_to_wcs,
    parse_dxf,
    write_dxf,
)
from extensions.drafting.ids import LayerId
from extensions.drafting.strokes import drawing_strokes
from extensions.sdf.vector import v3
from std.testing import (
    TestSuite,
    assert_almost_equal,
    assert_equal,
    assert_true,
)


def test_world_plane_keeps_a_point() raises:
    var point = ocs_to_wcs(v3(1.0, 2.0, 3.0), v3(0.0, 0.0, 1.0))
    assert_almost_equal(point.x, 1.0)
    assert_almost_equal(point.y, 2.0)
    assert_almost_equal(point.z, 3.0)


def test_negative_z_mirrors_x() raises:
    var point = ocs_to_wcs(v3(1.0, 2.0, 3.0), v3(0.0, 0.0, -1.0))
    assert_almost_equal(point.x, -1.0)
    assert_almost_equal(point.y, 2.0)
    assert_almost_equal(point.z, -3.0)


def test_x_extrusion_turns_the_plane() raises:
    var point = ocs_to_wcs(v3(1.0, 0.0, 0.0), v3(1.0, 0.0, 0.0))
    assert_almost_equal(point.x, 0.0)
    assert_almost_equal(point.y, 1.0)
    assert_almost_equal(point.z, 0.0)


def test_circle_strokes_follow_the_extrusion() raises:
    var text = String(
        "0\nSECTION\n2\nENTITIES\n",
        "0\nCIRCLE\n8\n0\n10\n0\n20\n0\n30\n0\n40\n1\n",
        "210\n1\n220\n0\n230\n0\n",
        "0\nENDSEC\n0\nEOF\n",
    )
    var drawing = parse_dxf(text)
    assert_equal(len(drawing.entities), 1)
    assert_almost_equal(drawing.entities[0].extrusion.x, 1.0)
    var strokes = drawing_strokes(drawing, 0.01)
    assert_true(len(strokes) > 2)
    var found = False
    for index in range(len(strokes)):
        if (
            abs(strokes[index].a.x) < 1.0e-6
            and abs(strokes[index].a.y - 1.0) < 0.02
        ):
            found = True
        assert_true(abs(strokes[index].a.x) < 0.05)
    assert_true(found)


def test_extrusion_goes_through_a_file() raises:
    var drawing = Drawing()
    var circle = circle_entity(LayerId(0), v3(0.0, 0.0, 0.0), 2.0)
    circle.extrusion = v3(0.0, 0.0, -1.0)
    drawing.add(circle^)
    var again = parse_dxf(write_dxf(drawing))
    assert_almost_equal(again.entities[0].extrusion.z, -1.0)
    assert_almost_equal(again.entities[0].radius, 2.0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
