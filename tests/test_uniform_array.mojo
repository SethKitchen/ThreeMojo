# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Tests for `materials.uniform_array`.

The numbers of the arrays of nodes are what three.js r188 leaves in
`uniformArray( values ).array`: `[ float( 1.5 ), uniform( 2.5 ), 3.5 ]`
becomes 1.5, 2.5 and 3.5, and `[ vec3( 1, 2, 3 ), uniform( v ) ]` the two
vectors.
"""

from materials.nodes import (
    COLOR_NODE,
    NODE_FLOAT,
    NODE_MAT3,
    NODE_VEC2,
    NODE_VEC3,
    NODE_VEC4,
    NodeGraph,
    NodeInputs,
    NodeRef,
    OPACITY_NODE,
    ProgramSource,
    run_nodes,
)
from materials.node_program import FRAGMENT_NODE, Lanes, NodeProgram
from materials.uniform_array import UniformArray, uniform_array
from math.matrix3 import Matrix3
from math.vector2 import Vector2
from math.vector3 import Vector3
from math.vector4 import Vector4
from render.framebuffer import Color, FloatColor
from std.testing import (
    TestSuite,
    assert_equal,
    assert_raises,
    assert_true,
)


def ran(program: NodeProgram) raises -> Float32:
    """Return the program's opacity."""
    var none = Vector3(0, 0, 0)
    return run_nodes(
        ProgramSource(Pointer(to=program)),
        OPACITY_NODE,
        NodeInputs(0, 0, none, none, none, none, False),
    )[0]


def fragment_of(program: NodeProgram) raises -> Lanes:
    """Return the program's fragment color."""
    var none = Vector3(0, 0, 0)
    return run_nodes(
        ProgramSource(Pointer(to=program)),
        FRAGMENT_NODE,
        NodeInputs(0, 0, none, none, none, none, False),
    )


def test_an_array_of_nodes_holds_the_values_of_the_nodes() raises:
    var graph = NodeGraph()
    var nodes: List[NodeRef] = [
        graph.float(1.5),
        graph.uniform("gain", Float32(2.5)),
        graph.float(3.5),
    ]
    var array = uniform_array(graph, "weights", nodes)
    assert_equal(array.count(), 3)
    assert_true(array.type == NODE_FLOAT)
    var place = graph.uniform("place", Float32(0))
    graph.set_output(OPACITY_NODE, array.element(graph, place))
    var program = graph.compile()
    var want: List[Float32] = [1.5, 2.5, 3.5]
    for index in range(3):
        program.set_uniform("place", Float32(index))
        assert_equal(ran(program), want[index])
    # Truncated, as three.js's conversion to an index is.
    program.set_uniform("place", Float32(1.9))
    assert_equal(ran(program), 2.5)
    # The array holds the value, and does not follow the uniform.
    program.set_uniform("gain", Float32(9))
    assert_equal(ran(program), 2.5)
    # An element changes by its own name.
    program.set_uniform("weights[1]", Float32(7))
    assert_equal(ran(program), 7)
    # A place off the array reads the first element.
    program.set_uniform("place", Float32(3))
    assert_equal(ran(program), 1.5)


def test_an_array_of_vector_nodes_holds_vectors() raises:
    var graph = NodeGraph()
    var nodes: List[NodeRef] = [
        graph.vec3(1, 2, 3),
        graph.uniform("v", Vector3(4, 5, 6)),
    ]
    var array = uniform_array(graph, "points", nodes)
    assert_true(array.type == NODE_VEC3)
    graph.set_output(COLOR_NODE, array.element(1))
    var program = graph.compile()
    var held = program.uniform("points[1]")
    assert_equal(held[0], 4)
    assert_equal(held[1], 5)
    assert_equal(held[2], 6)
    assert_equal(program.uniform("points[0]")[2], 3)
    with assert_raises(contains="no such element"):
        _ = array.element(2)
    with assert_raises(contains="no such element"):
        _ = array.element(-1)


def test_an_exact_integer_is_an_index_and_an_element() raises:
    var graph = NodeGraph()
    var nodes: List[NodeRef] = [graph.uint(4000000001), graph.uint(7)]
    var array = uniform_array(graph, "ids", nodes)
    var unsigned = array.element(graph, graph.uint(1))
    var signed = array.element(graph, graph.int32(1))
    graph.set_output(
        OPACITY_NODE,
        graph.add(graph.uint_to_float(unsigned), graph.uint_to_float(signed)),
    )
    assert_equal(ran(graph.compile()), 14)


def test_an_array_of_numbers_vectors_and_colors() raises:
    var graph = NodeGraph()
    var gains: List[Float32] = [1, 2]
    var twos: List[Vector2] = [Vector2(3, 4), Vector2(5, 6)]
    var threes: List[Vector3] = [Vector3(1, 2, 3)]
    var fours: List[Vector4] = [Vector4(1, 2, 3, 4)]
    var colors: List[Color] = [Color(255, 128, 0)]
    _ = uniform_array(graph, "gains", gains)
    var pairs = uniform_array(graph, "twos", twos)
    var alone = uniform_array(graph, "threes", threes)
    var last = uniform_array(graph, "fours", fours)
    var tints = uniform_array(graph, "tints", colors)
    var empty = uniform_array(graph, "empty", NODE_VEC4, 2)
    assert_true(pairs.type == NODE_VEC2)
    assert_true(alone.type == NODE_VEC3)
    assert_true(tints.type == NODE_VEC3)
    var zero = graph.float(0)
    graph.set_output(
        FRAGMENT_NODE,
        graph.add(last.element(graph, zero), empty.element(graph, zero)),
    )
    var program = graph.compile()
    var color = fragment_of(program)
    assert_equal(color[0], 1)
    assert_equal(color[3], 4)
    assert_equal(program.uniform("gains[1]")[0], 2)
    assert_equal(program.uniform("twos[1]")[1], 6)
    assert_equal(program.uniform("threes[0]")[2], 3)
    assert_equal(program.uniform("empty[1]")[3], 0)
    # Linear, as a color uniform is.
    var linear = FloatColor(srgb=Color(255, 128, 0))
    assert_equal(program.uniform("tints[0]")[1], linear.g)


def test_an_array_refuses_what_it_cannot_hold() raises:
    var graph = NodeGraph()
    var one = graph.float(1)
    with assert_raises(contains="one element or more"):
        _ = uniform_array(graph, "a", List[NodeRef]())
    with assert_raises(contains="one element or more"):
        _ = uniform_array(graph, "a", List[Float32]())
    with assert_raises(contains="one element or more"):
        _ = uniform_array(graph, "a", NODE_FLOAT, 0)
    with assert_raises(contains="scalars or vectors"):
        _ = uniform_array(graph, "a", NODE_MAT3, 1)
    var turn: List[NodeRef] = [graph.uniform("m", Matrix3())]
    with assert_raises(contains="scalars or vectors"):
        _ = uniform_array(graph, "a", turn)
    var mixed: List[NodeRef] = [one, graph.vec2(1, 2)]
    with assert_raises(contains="holds one type"):
        _ = uniform_array(graph, "a", mixed)
    var sum: List[NodeRef] = [graph.add(one, one)]
    with assert_raises(contains="works its value out"):
        _ = uniform_array(graph, "a", sum)
    var gains: List[Float32] = [1]
    with assert_raises(contains="needs a name"):
        _ = uniform_array(graph, "", gains)
    var array = uniform_array(graph, "a", gains)
    with assert_raises(contains="already has a uniform"):
        _ = uniform_array(graph, "a", gains)
    with assert_raises(contains="scalar index"):
        _ = array.element(graph, graph.vec2(0, 0))
    with assert_raises(contains="no node"):
        _ = array.element(graph, NodeRef(-1))


def test_an_empty_array_of_each_type_is_refused() raises:
    var graph = NodeGraph()
    with assert_raises(contains="one element or more"):
        _ = uniform_array(graph, "a", List[Vector2]())
    with assert_raises(contains="one element or more"):
        _ = uniform_array(graph, "b", List[Vector3]())
    with assert_raises(contains="one element or more"):
        _ = uniform_array(graph, "c", List[Vector4]())
    with assert_raises(contains="one element or more"):
        _ = uniform_array(graph, "d", List[Color]())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
