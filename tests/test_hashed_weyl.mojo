# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Houston stratified noise against `HierarchicalHashedWeyl.js` run with
JavaScript's 32-bit integers."""

from postprocessing.hashed_weyl import hashed_weyl, hashed_weyl4
from std.testing import TestSuite, assert_almost_equal, assert_equal


def test_the_numbers_are_three_js_s() raises:
    assert_equal(hashed_weyl(5, 3, 0, 0), 0.017883896827697754)
    assert_equal(hashed_weyl(130, 77, 9, 4), 0.15876704454421997)
    var first = hashed_weyl4(5, 3, 2)
    assert_equal(first.x, 0.11235159635543823)
    assert_equal(first.y, 0.026968657970428467)
    assert_equal(first.z, 0.3738071322441101)
    assert_equal(first.w, 0.21531331539154053)
    var second = hashed_weyl4(200, 17, 31, 7)
    assert_equal(second.x, 0.6666116118431091)
    assert_equal(second.y, 0.2911311388015747)
    assert_equal(second.z, 0.33968329429626465)
    assert_equal(second.w, 0.6980649828910828)


def test_a_tile_holds_each_rank_once() raises:
    # The numbers of a tile are 64 even steps past one phase.
    var counts = List[Int](length=64, fill=0)
    var base = hashed_weyl(8, 16, 5, 3)
    for slot in range(64):
        var value = hashed_weyl(8 + slot % 8, 16 + slot // 8, 5, 3) - base
        if value < 0:
            value += 1
        var rank = Int(value * 64 + 0.5)
        assert_almost_equal(value * 64, Float32(rank), atol=1e-3)
        counts[rank % 64] += 1
    for count in counts:
        assert_equal(count, 1)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
