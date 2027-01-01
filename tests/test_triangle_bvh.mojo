# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Tests for the triangle hierarchy: it answers as a test of every
triangle does, from both sides, and within a reach."""

from math.triangle_bvh import BvhHit, TriangleBvh, UNBOUNDED_RAY
from math.utils import SeededRandom
from math.vector3 import Vector3
from std.math import inf
from std.testing import (
    TestSuite,
    assert_almost_equal,
    assert_equal,
    assert_false,
    assert_raises,
    assert_true,
)


def one_triangle() raises -> TriangleBvh:
    """Return a triangle in the plane z = 0 that faces positive z."""
    return TriangleBvh([Vector3(0, 0, 0), Vector3(1, 0, 0), Vector3(0, 1, 0)])


def test_a_hit_has_its_place_and_its_side() raises:
    var bvh = one_triangle()
    assert_equal(bvh.triangle_count(), 1)
    var hit = bvh.first_hit(Vector3(0.25, 0.5, 2), Vector3(0, 0, -1)).value()
    assert_equal(hit.triangle, 0)
    assert_almost_equal(hit.distance, 2)
    assert_almost_equal(hit.u, 0.25)
    assert_almost_equal(hit.v, 0.5)
    assert_true(hit.front)
    var behind = bvh.first_hit(Vector3(0.25, 0.5, -2), Vector3(0, 0, 1))
    assert_false(behind.value().front)
    # Beside it on each side, along its plane, and away from it.
    assert_false(bvh.any_hit(Vector3(-0.25, 0.5, 2), Vector3(0, 0, -1)))
    assert_false(bvh.any_hit(Vector3(1.25, 0.5, 2), Vector3(0, 0, -1)))
    assert_false(bvh.any_hit(Vector3(0.25, -0.5, 2), Vector3(0, 0, -1)))
    assert_false(bvh.any_hit(Vector3(0.75, 0.5, 2), Vector3(0, 0, -1)))
    assert_false(bvh.any_hit(Vector3(-1, 0.5, 0), Vector3(1, 0, 0)))
    assert_false(bvh.any_hit(Vector3(0.25, 0.5, 2), Vector3(0, 0, 1)))


def test_a_reach_ends_a_ray() raises:
    var bvh = one_triangle()
    var from_above = Vector3(0.25, 0.5, 2)
    assert_true(bvh.any_hit(from_above, Vector3(0, 0, -1), 2.1))
    assert_false(bvh.any_hit(from_above, Vector3(0, 0, -1), 1.9))


def test_it_answers_as_every_triangle_does() raises:
    var random = SeededRandom(5)
    var corners = List[Vector3]()
    for _ in range(300):
        var at = Vector3.random(random) * 10
        for _ in range(3):
            corners.append(at + Vector3.random(random) * 3)
    # Forty triangles in one place: no plane separates them.
    for _ in range(40):
        corners.append(Vector3(3, 3, 3))
        corners.append(Vector3(4, 3, 3))
        corners.append(Vector3(3, 4, 3))
    var bvh = TriangleBvh(corners.copy())
    var found = 0
    for _ in range(300):
        var origin = Vector3.random(random) * 10
        var direction = Vector3.random_direction(random)
        var nearest = UNBOUNDED_RAY
        for index in range(len(corners) // 3):
            var hit = bvh._meets(index, origin, direction, nearest)
            if Bool(hit):
                nearest = hit.value().distance
        var hit = bvh.first_hit(origin, direction)
        assert_equal(Bool(hit), nearest < UNBOUNDED_RAY)
        assert_equal(bvh.any_hit(origin, direction), Bool(hit))
        if Bool(hit):
            found += 1
            assert_equal(hit.value().distance, nearest)
    assert_true(found > 50)


def test_a_long_row_of_shrinking_triangles_builds() raises:
    # Each is half as far as the one before, so a split at the middle takes
    # one away: the tree halves the list below its deepest such split.
    var corners = List[Vector3]()
    var at = Float32(1e30)
    for _ in range(80):
        corners.append(Vector3(at, 0, 0))
        corners.append(Vector3(at, 1, 0))
        corners.append(Vector3(at, 0, 1))
        at /= 2
    var bvh = TriangleBvh(corners^)
    var hit = bvh.first_hit(Vector3(0, 0.25, 0.25), Vector3(1, 0, 0)).value()
    assert_equal(hit.triangle, 79)


def test_a_middle_that_rounds_past_every_center_still_splits() raises:
    # Three of the smallest numbers. Half of it rounds up, so the middle of
    # the centers is past all of them, and the list is halved instead.
    var x = Float32(from_bits=UInt32(3))
    var corners = List[Vector3]()
    for _ in range(9):
        corners.append(Vector3(x, 0, 0))
        corners.append(Vector3(x, 1, 0))
        corners.append(Vector3(x, 0, 1))
    var bvh = TriangleBvh(corners^)
    var hit = bvh.first_hit(Vector3(-1, 0.25, 0.25), Vector3(1, 0, 0))
    assert_equal(hit.value().distance, 1)
    assert_false(bvh.any_hit(Vector3(-1, 0.75, 0.75), Vector3(1, 0, 0)))


def test_an_empty_list_is_never_hit() raises:
    var bvh = TriangleBvh(List[Vector3]())
    assert_false(bvh.any_hit(Vector3(0, 0, 0), Vector3(0, 0, 1)))


def test_corners_that_make_no_triangles_are_refused() raises:
    with assert_raises(contains="three corners a triangle"):
        _ = TriangleBvh([Vector3(0, 0, 0)])
    with assert_raises(contains="must be finite"):
        _ = TriangleBvh(
            [
                Vector3(0, 0, 0),
                Vector3(1, inf[DType.float32](), 0),
                Vector3(0, 1, 0),
            ]
        )


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
