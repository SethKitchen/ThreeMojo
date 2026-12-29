# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Lineweights of layers and entities, read and written as DXF."""

from extensions.drafting.drawing import (
    Drawing,
    insert_entity,
    line_entity,
    parse_dxf,
    write_dxf,
)
from extensions.drafting.strokes import drawing_strokes
from units.si import Angle64, DEGREE64
from extensions.drafting.ids import (
    BLOCK_WEIGHT,
    DEFAULT_WEIGHT,
    LAYER_WEIGHT,
    LayerId,
    lineweight_from_index,
    valid_lineweight,
)
from extensions.sdf.vector import v3
from std.testing import TestSuite, assert_equal, assert_false, assert_true


def test_weight_values() raises:
    assert_true(valid_lineweight(0))
    assert_true(valid_lineweight(211))
    assert_true(valid_lineweight(BLOCK_WEIGHT))
    assert_true(valid_lineweight(DEFAULT_WEIGHT))
    assert_false(valid_lineweight(2))
    assert_equal(lineweight_from_index(0), 0)
    assert_equal(lineweight_from_index(23), 211)


def test_weights_go_through_a_file() raises:
    var drawing = Drawing()
    var walls = drawing.layer("Walls")
    drawing.layers[walls.value].line_weight = 50
    var line = line_entity(walls, v3(0.0, 0.0, 0.0), v3(1.0, 0.0, 0.0))
    line.line_weight = 25
    drawing.add(line^)
    var thin = line_entity(LayerId(0), v3(0.0, 0.0, 0.0), v3(0.0, 1.0, 0.0))
    drawing.add(thin^)
    var again = parse_dxf(write_dxf(drawing))
    assert_equal(again.layers[walls.value].line_weight, 50)
    assert_equal(again.entities[0].line_weight, 25)
    assert_equal(again.entities[1].line_weight, LAYER_WEIGHT)
    assert_equal(again.layers[0].line_weight, DEFAULT_WEIGHT)


def test_weight_defaults_and_refusals() raises:
    var text = String(
        "0\nSECTION\n2\nTABLES\n0\nTABLE\n2\nLAYER\n",
        "0\nLAYER\n2\nWalls\n62\n1\n370\n2\n0\nENDTAB\n0\nENDSEC\n",
        "0\nSECTION\n2\nENTITIES\n",
        "0\nLINE\n8\nWalls\n370\n2\n10\n0\n20\n0\n11\n1\n21\n0\n",
        "0\nLINE\n8\nWalls\n370\n-2\n10\n0\n20\n0\n11\n1\n21\n0\n",
        "0\nENDSEC\n0\nEOF\n",
    )
    var drawing = parse_dxf(text)
    assert_equal(drawing.layers[1].line_weight, DEFAULT_WEIGHT)
    assert_equal(drawing.entities[0].line_weight, LAYER_WEIGHT)
    assert_equal(drawing.entities[1].line_weight, BLOCK_WEIGHT)


def test_strokes_keep_the_lineweight() raises:
    var drawing = Drawing()
    var walls = drawing.layer("Walls")
    drawing.layers[walls.value].line_weight = 50
    var line = line_entity(walls, v3(0.0, 0.0, 0.0), v3(1.0, 0.0, 0.0))
    drawing.add(line^)
    var wide = line_entity(walls, v3(0.0, 1.0, 0.0), v3(1.0, 1.0, 0.0))
    wide.line_weight = 25
    drawing.add(wide^)
    var block = drawing.block("Door")
    var inner = line_entity(walls, v3(0.0, 0.0, 0.0), v3(1.0, 0.0, 0.0))
    inner.line_weight = BLOCK_WEIGHT
    drawing.add_to_block(block, inner^)
    var insert = insert_entity(
        walls,
        block,
        v3(0.0, 0.0, 0.0),
        v3(1.0, 1.0, 1.0),
        Angle64(0.0, DEGREE64),
    )
    insert.line_weight = 70
    drawing.add(insert^)
    var strokes = drawing_strokes(drawing, 0.1)
    assert_equal(strokes[0].weight, 50)
    assert_equal(strokes[1].weight, 25)
    assert_equal(strokes[2].weight, 70)
    drawing.line_weight = 35
    var plain = line_entity(LayerId(0), v3(0.0, 2.0, 0.0), v3(1.0, 2.0, 0.0))
    drawing.add(plain^)
    assert_equal(drawing_strokes(drawing, 0.1)[3].weight, 35)
    var again = parse_dxf(write_dxf(drawing))
    assert_equal(again.line_weight, 35)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
