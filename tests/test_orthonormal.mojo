# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Tests for `math.orthonormal`: three.js's `orthonormalBasis`, against
`assets/ssr_denoise/reference.py`, and the frame it must make at and near
the poles."""

from math.cross import cross_vectors
from math.orthonormal import orthonormal_basis
from math.vector3 import Vector3
from std.testing import TestSuite, assert_almost_equal, assert_equal


def assert_vector(seen: Vector3, x: Float32, y: Float32, z: Float32) raises:
    """Assert a vector to six places."""
    assert_almost_equal(seen.x, x, atol=2e-6)
    assert_almost_equal(seen.y, y, atol=2e-6)
    assert_almost_equal(seen.z, z, atol=2e-6)


def test_the_basis_is_three_js_s() raises:
    var up = Vector3(0.1, 0.3, 0.9)
    up.normalize()
    var above = orthonormal_basis(up)
    assert_vector(above[0], 0.9943456, -0.0169631, -0.1048285)
    assert_vector(above[1], -0.0169631, 0.9491107, -0.3144855)
    var down = Vector3(0.1, 0.3, -0.9)
    down.normalize()
    var below = orthonormal_basis(down)
    assert_vector(below[0], 0.9943456, -0.0169631, 0.1048285)
    assert_vector(below[1], 0.0169631, -0.9491107, -0.3144855)


def test_the_poles_have_a_frame() raises:
    var top = orthonormal_basis(Vector3(0, 0, 1))
    assert_equal(top[0].x, 1)
    assert_equal(top[1].y, 1)
    var bottom = orthonormal_basis(Vector3(0, 0, -1))
    assert_equal(bottom[0].x, 1)
    assert_equal(bottom[1].y, -1)


def test_the_frame_is_right_handed() raises:
    for step in range(24):
        var n = Vector3(
            Float32(step % 5) - 2, Float32(step % 3) - 1, Float32(step % 7) - 3
        )
        if n.length() == 0:
            continue
        n.normalize()
        var tangent, bitangent = orthonormal_basis(n)
        assert_almost_equal(tangent.length(), 1, atol=1e-5)
        assert_almost_equal(tangent.dot(n), 0, atol=1e-5)
        var across = cross_vectors(tangent, bitangent)
        assert_vector(across - n, 0, 0, 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
