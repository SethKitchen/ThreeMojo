# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""The lines of hatch patterns inside their loops."""

from extensions.drafting.drawing import (
    Drawing,
    Entity,
    PatternLine,
    hatch_entity,
    parse_dxf,
    write_dxf,
)
from extensions.drafting.edit import mirror_placement, placed_entity
from extensions.drafting.ids import LayerId
from extensions.drafting.strokes import (
    Stroke,
    drawing_strokes,
    pattern_strokes,
)
from extensions.sdf.vector import V3, distance, v3
from std.math import abs
from std.testing import (
    TestSuite,
    assert_almost_equal,
    assert_equal,
    assert_true,
)
from units.si import Angle64, DEGREE64

comptime ZERO = LayerId(0)


def _lines(
    angle: Float64, base: V3, step: V3, var dashes: List[Float64]
) -> PatternLine:
    return PatternLine(Angle64(angle, DEGREE64), base, step, dashes^)


def _square(hole: Bool) raises -> Entity:
    """Return a hatch 10 on a side, with a hole 4 on a side or none."""
    var points: List[V3] = [
        v3(0, 0, 0),
        v3(10, 0, 0),
        v3(10, 10, 0),
        v3(0, 10, 0),
    ]
    var loops: List[Int] = [4]
    if hole:
        points.extend([v3(3, 3, 0), v3(7, 3, 0), v3(7, 7, 0), v3(3, 7, 0)])
        loops.append(4)
    var bulges = List[Float64](length=len(points), fill=0.0)
    return hatch_entity(ZERO, "LINES", False, points^, bulges^, loops^)


def _total(entity: Entity) raises -> Tuple[Int, Float64]:
    """Return the count and the length of the pattern strokes."""
    var drawing = Drawing()
    drawing.add(entity.copy())
    var strokes = drawing_strokes(drawing, 0.1)
    var edges = len(entity.points)
    var total = 0.0
    for index in range(edges, len(strokes)):
        total += distance(strokes[index].a, strokes[index].b)
    return (len(strokes) - edges, total)


def test_whole_lines() raises:
    var hatch = _square(False)
    hatch.pattern.append(_lines(0, v3(0, 0.5, 0), v3(0, 1, 0), List[Float64]()))
    var plain = _total(hatch)
    assert_equal(plain[0], 10)
    assert_almost_equal(plain[1], 100.0)
    # Four of the ten lines cross the hole.
    var holed = _square(True)
    holed.pattern = hatch.pattern.copy()
    var cut = _total(holed)
    assert_equal(cut[0], 14)
    assert_almost_equal(cut[1], 84.0)
    holed.hatch_style = 2
    var through = _total(holed)
    assert_equal(through[0], 10)
    assert_almost_equal(through[1], 100.0)


def test_slanted_lines_go_through_corners() raises:
    var hatch = _square(False)
    # The line x = y goes through two corners.
    hatch.pattern.append(_lines(45, v3(0, 0, 0), v3(-5, 5, 0), List[Float64]()))
    var out = _total(hatch)
    assert_equal(out[0], 1)
    assert_almost_equal(out[1], 200.0**0.5)


def test_dashes_start_at_the_step() raises:
    var hatch = _square(False)
    # Each line starts 0.5 farther than the line below it.
    hatch.pattern.append(
        _lines(0, v3(0, 2.5, 0), v3(0.5, 5, 0), [1.0, -1.0, 0.0, -2.0])
    )
    var drawing = Drawing()
    drawing.add(hatch^)
    var strokes = drawing_strokes(drawing, 0.1)
    # Dashes at 0, 4 and 8 and dots at 2, 6 and 10, and all 0.5 farther.
    assert_equal(len(strokes), 4 + 6 + 5)
    assert_almost_equal(strokes[4].b.x, 1.0)
    assert_almost_equal(strokes[5].a.x, 2.0)
    assert_almost_equal(strokes[5].b.x, 2.0)
    assert_almost_equal(strokes[10].a.x, 0.5)
    assert_almost_equal(strokes[10].a.y, 7.5)


def test_families_that_are_not_drawn() raises:
    var border: List[Stroke] = [
        Stroke(v3(0, 0, 0), v3(10, 0, 0), ZERO),
        Stroke(v3(10, 0, 0), v3(0, 10, 0), ZERO),
        Stroke(v3(0, 10, 0), v3(0, 0, 0), ZERO),
    ]
    var none = List[Float64]()
    var base = v3(0, 0.5, 0)
    # No step across, too many lines, too many dashes, and no border.
    var still = _lines(0, base, v3(1, 0, 0), none.copy())
    assert_equal(len(pattern_strokes(still, border, 0.0)), 0)
    var dense = _lines(0, base, v3(0, 1.0e-6, 0), none.copy())
    assert_equal(len(pattern_strokes(dense, border, 0.0)), 0)
    var fine = _lines(0, base, v3(0, 1, 0), [1.0e-6, -1.0e-6])
    assert_equal(len(pattern_strokes(fine, border, 0.0)), 0)
    var many = _lines(0, base, v3(0, 0.01, 0), [0.01, -0.01])
    assert_equal(len(pattern_strokes(many, border, 0.0)), 0)
    var good = _lines(0, base, v3(0, 1, 0), none^)
    assert_equal(len(pattern_strokes(good, List[Stroke](), 0.0)), 0)
    assert_equal(len(pattern_strokes(good, border, 0.0)), 10)


def test_solid_fill() raises:
    var hatch = _square(True)
    hatch.closed = True
    hatch.text = "SOLID"
    var drawing = Drawing()
    drawing.add(hatch^)
    var strokes = drawing_strokes(drawing, 0.5)
    var inside = 0
    var hole = 0
    for index in range(8, len(strokes)):
        var y = strokes[index].a.y
        if abs(y - strokes[index].b.y) > 1.0e-12:
            continue
        var mid = 0.5 * (strokes[index].a.x + strokes[index].b.x)
        if y > 3.0 and y < 7.0 and mid > 3.0 and mid < 7.0:
            hole += 1
        elif y > 0.0 and y < 10.0:
            inside += 1
    assert_true(inside > 0)
    assert_equal(hole, 0)


def test_files_and_edits() raises:
    var drawing = Drawing()
    var hatch = _square(False)
    hatch.pattern.append(_lines(30, v3(1, 2, 0), v3(-1, 2, 0), [0.5, -0.25]))
    hatch.pattern.append(_lines(120, v3(3, 4, 0), v3(2, 1, 0), List[Float64]()))
    drawing.add(hatch.copy())
    var text = write_dxf(drawing)
    var again = parse_dxf(text)
    assert_equal(write_dxf(again), text)
    ref lines = again.entities[0].pattern
    assert_equal(len(lines), 2)
    assert_almost_equal(lines[0].angle.to(DEGREE64), 30.0)
    assert_almost_equal(lines[0].dashes[1], -0.25)
    assert_almost_equal(lines[1].base.y, 4.0)
    assert_almost_equal(lines[1].step.x, 2.0)
    # A mirror of the hatch has as many strokes, and as long.
    var before = _total(hatch)
    var after = _total(
        placed_entity(hatch, mirror_placement(v3(1, 0, 0), v3(2, 3, 0)))
    )
    assert_equal(before[0], after[0])
    assert_almost_equal(before[1], after[1], atol=1.0e-9)
    # A value before the first angle has no line to go to.
    var odd = parse_dxf(text.replace("78\n2\n53\n", "78\n2\n43\n9\n53\n"))
    assert_equal(len(odd.entities[0].pattern), 2)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
