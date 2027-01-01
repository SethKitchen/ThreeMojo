# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Tests for `math.halton`, against three.js r188's `Halton.js`."""

from math.halton import halton, halton_sequence
from std.testing import TestSuite, assert_equal, assert_raises


def test_an_element_mirrors_the_digits_of_its_index() raises:
    assert_equal(halton(0, 2), 0)
    assert_equal(halton(1, 2), 0.5)
    assert_equal(halton(6, 2), 0.375)
    assert_equal(halton(11, 3), Float32(0.7037037037037037))


def test_a_sequence_starts_at_index_one() raises:
    var points = halton_sequence(2, 3, 5)
    var xs: List[Float32] = [0.5, 0.25, 0.75, 0.125, 0.625]
    var ys: List[Float32] = [
        0.3333333333333333,
        0.6666666666666666,
        0.1111111111111111,
        0.4444444444444444,
        0.7777777777777777,
    ]
    assert_equal(len(points), 5)
    for at in range(5):
        assert_equal(points[at].x, xs[at])
        assert_equal(points[at].y, ys[at])
    assert_equal(len(halton_sequence(2, 3, 0)), 0)


def test_a_bad_sequence_is_refused() raises:
    with assert_raises(contains="two or more"):
        _ = halton_sequence(1, 3, 4)
    with assert_raises(contains="two or more"):
        _ = halton_sequence(2, 0, 4)
    with assert_raises(contains="length"):
        _ = halton_sequence(2, 3, -1)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
