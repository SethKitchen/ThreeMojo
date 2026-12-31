# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""The rough diffuse lobe of `lights/eon.mojo`, and the copy of the split-sum
table that `lights/dfg.mojo` gives the kernel. The expected numbers of the
lobe are three.js r188's `BRDF_EON` and `EON_DirectionalAlbedo`, worked out
in double precision."""

from lights.dfg import (
    DFG_FLOATS,
    append_dfg_table,
    dfg_lookup,
    dfg_neighbor,
    dfg_texel,
)
from lights.eon import eon_albedo, eon_brdf, fon_albedo
from math.vector3 import Vector3
from std.testing import TestSuite, assert_almost_equal, assert_equal

comptime UP = Vector3(0, 0, 1)
comptime CLAY = Vector3(1, 0.5, 0.2)


def unit(x: Float32, y: Float32, z: Float32) -> Vector3:
    """Return a unit vector along (x, y, z)."""
    var made = Vector3(x, y, z)
    made.normalize()
    return made


def near(got: Vector3, x: Float32, y: Float32, z: Float32) raises:
    """Assert three numbers to 2e-6."""
    assert_almost_equal(got.x, x, atol=2e-6)
    assert_almost_equal(got.y, y, atol=2e-6)
    assert_almost_equal(got.z, z, atol=2e-6)


def test_a_smooth_surface_is_lamberts() raises:
    near(eon_brdf(unit(1, 0, 1), unit(0, 0, 1), UP, CLAY, 0), 1, 0.5, 0.2)
    near(eon_albedo(CLAY, 0, 0.3), 1, 0.5, 0.2)
    # A color outside zero to one is held inside it.
    near(eon_albedo(Vector3(2, -1, 0.5), 0, 0.3), 1, 0, 0.5)


def test_a_rough_surface_sends_more_back_than_on() raises:
    var light = unit(1, 0, 1)
    near(
        eon_brdf(light, unit(1, 0, 2), UP, CLAY, 0.8),
        1.2405420010331327,
        0.5671042213888301,
        0.21555205194496216,
    )
    near(
        eon_brdf(light, unit(-1, 0, 2), UP, CLAY, 0.8),
        0.8049950981797498,
        0.34933076996213863,
        0.12844267137428558,
    )


def test_a_white_rough_surface_keeps_all_the_light() raises:
    near(
        eon_albedo(CLAY, 0.8, 0.3),
        1,
        0.48189337462426474,
        0.18891251997493297,
    )
    # Head on, the single bounce sends back the scale of the lobe alone.
    assert_almost_equal(fon_albedo(1, 0.8, 0.75), 0.75)


def test_the_kernels_table_reads_as_the_hosts_does() raises:
    var flat: List[Float32] = [7]
    append_dfg_table(flat)
    assert_equal(len(flat), DFG_FLOATS + 1)
    # A texel's center reads the texel itself.
    for row in [0, 7, 15]:
        for column in [0, 9, 15]:
            var roughness = (Float32(column) + 0.5) / 16
            var cosine = (Float32(row) + 0.5) / 16
            var place = dfg_texel(roughness, cosine)
            assert_equal(Int(place[0]), column)
            assert_equal(Int(place[1]), row)
            var at = dfg_neighbor(column, row)
            var seen = dfg_lookup(cosine, roughness)
            assert_equal(seen.x, flat[at + 1])
            assert_equal(seen.y, flat[at + 2])
    # Past an edge, the edge.
    assert_equal(dfg_neighbor(-1, -1), 0)
    assert_equal(dfg_neighbor(16, 16), DFG_FLOATS - 2)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
