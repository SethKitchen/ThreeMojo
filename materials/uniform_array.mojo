# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""An array of uniforms that a node graph reads by an index, from three.js's
`UniformArrayNode`: `uniformArray( values )` and `array.element( index )`.

Each element is a uniform of the graph, named `name[0]`, `name[1]` and so
on, as `materials.glsl` names a GLSL uniform array. So
`program.set_uniform("name[1]", value)` changes one between frames.

The values can be numbers, vectors and colors, or nodes that hold a value,
as three.js r188 lets them be. A node gives the array the value it holds
now: the array does not follow a uniform that changes later.

The bytecode has no indexed read, so an element whose place is a node is a
chain of `select`, as GLSL's `a[i]` is.
"""

from core.ordinal import require_index_in_count, require_positive
from materials.node_program import (
    Lanes,
    NODE_FLOAT,
    NODE_VEC2,
    NODE_VEC3,
    NODE_VEC4,
    ValueType,
)
from materials.nodes import (
    NODE_CONSTANT,
    NODE_UNIFORM,
    NodeGraph,
    NodeRef,
)
from math.vector2 import Vector2
from math.vector3 import Vector3
from math.vector4 import Vector4
from render.framebuffer import Color, FloatColor


def index_constant(
    mut graph: NodeGraph, index: NodeRef, number: Int
) raises -> NodeRef:
    """Return a small constant of the type an index has, so that the two
    can be compared.

    Args:
        graph: The graph.
        index: The index, a `float`, a `uint` or an `int`.
        number: The constant, zero or more.

    Returns:
        The node.

    Raises:
        Error: If the index is not a node of the graph.
    """
    var type = graph.type_of(index)
    if type.is_unsigned():
        return graph.uint(UInt32(number))
    if type.is_signed():
        return graph.int32(Int32(number))
    return graph.float(Float32(number))


def pick_element(
    mut graph: NodeGraph, values: List[NodeRef], index: NodeRef
) raises -> NodeRef:
    """Return the value an index picks where the program runs, and the
    first where it picks none.

    Args:
        graph: The graph.
        values: The values, one or more, of one type.
        index: The place of a value: a whole `float`, a `uint` or an `int`.

    Returns:
        The node.

    Raises:
        Error: If the index is a vector, or a node is not the graph's.
    """
    var picked = values[0]
    for at in range(1, len(values)):
        picked = graph.select(
            graph.equal(index, index_constant(graph, index, at)),
            values[at],
            picked,
        )
    return picked


struct UniformArray(Copyable, Movable):
    """The uniforms of one array, three.js's `UniformArrayNode`. Make one
    with `uniform_array`."""

    var name: String
    var type: ValueType
    # The uniform of each element, in order.
    var elements: List[NodeRef]

    def __init__(
        out self,
        mut graph: NodeGraph,
        name: String,
        type: ValueType,
        values: List[Lanes],
    ) raises:
        """Add a uniform for each value.

        Args:
            graph: The graph to add them to.
            name: The array's name. Element `i` is the uniform `name[i]`.
            type: What an element is: a scalar or a vector.
            values: The first value of each element, one or more.

        Raises:
            Error: If there is no value, the name is empty, or the graph has
                a uniform of an element's name.
        """
        require_positive(
            len(values), "A uniform array needs one element or more"
        )
        if name == "":
            raise Error("A uniform array needs a name")
        self.name = name
        self.type = type
        self.elements = List[NodeRef]()
        for at in range(len(values)):  # pragma: no branch
            self.elements.append(
                graph._uniform(name + "[" + String(at) + "]", type, values[at])
            )

    def count(self) -> Int:
        """Return how many elements the array has.

        Returns:
            The count.
        """
        return len(self.elements)

    def element(self, index: Int) raises -> NodeRef:
        """Return the element at a fixed place.

        Args:
            index: The place, from zero.

        Returns:
            Its uniform.

        Raises:
            Error: If the array has no such element.
        """
        require_index_in_count(
            index, self.count(), "A uniform array has no such element"
        )
        return self.elements[index]

    def element(self, mut graph: NodeGraph, index: NodeRef) raises -> NodeRef:
        """Return the element at a place the program works out, three.js's
        `array.element( index )`.

        Args:
            graph: The graph the array is in.
            index: The place: a `float`, truncated to a whole number, a
                `uint` or an `int`.

        Returns:
            The node, of the array's type. It is the first element where
            the index is off the array.

        Raises:
            Error: If the index is a vector, or is not a node of the graph.
        """
        var type = graph.type_of(index)
        if type.width() != 1:
            raise Error(
                "A uniform array is read at a scalar index, not a "
                + type.name()
            )
        var whole = graph.trunc(index) if type == NODE_FLOAT else index
        return pick_element(graph, self.elements, whole)


def uniform_array(
    mut graph: NodeGraph, name: String, values: List[Float32]
) raises -> UniformArray:
    """Add an array of `float` uniforms, three.js's `uniformArray( values )`.

    Args:
        graph: The graph.
        name: The array's name. Element `i` is the uniform `name[i]`.
        values: The first value of each element.

    Returns:
        The array.

    Raises:
        Error: If there is no value, or a name is empty or taken.
    """
    var lanes = List[Lanes]()
    for value in values:
        lanes.append(Lanes(value, 0, 0, 0))
    return UniformArray(graph, name, NODE_FLOAT, lanes)


def uniform_array(
    mut graph: NodeGraph, name: String, values: List[Vector2]
) raises -> UniformArray:
    """Add an array of `vec2` uniforms.

    Args:
        graph: The graph.
        name: The array's name. Element `i` is the uniform `name[i]`.
        values: The first value of each element.

    Returns:
        The array.

    Raises:
        Error: If there is no value, or a name is empty or taken.
    """
    var lanes = List[Lanes]()
    for value in values:
        lanes.append(Lanes(value.x, value.y, 0, 0))
    return UniformArray(graph, name, NODE_VEC2, lanes)


def uniform_array(
    mut graph: NodeGraph, name: String, values: List[Vector3]
) raises -> UniformArray:
    """Add an array of `vec3` uniforms.

    Args:
        graph: The graph.
        name: The array's name. Element `i` is the uniform `name[i]`.
        values: The first value of each element.

    Returns:
        The array.

    Raises:
        Error: If there is no value, or a name is empty or taken.
    """
    var lanes = List[Lanes]()
    for value in values:
        lanes.append(Lanes(value.x, value.y, value.z, 0))
    return UniformArray(graph, name, NODE_VEC3, lanes)


def uniform_array(
    mut graph: NodeGraph, name: String, values: List[Vector4]
) raises -> UniformArray:
    """Add an array of `vec4` uniforms.

    Args:
        graph: The graph.
        name: The array's name. Element `i` is the uniform `name[i]`.
        values: The first value of each element.

    Returns:
        The array.

    Raises:
        Error: If there is no value, or a name is empty or taken.
    """
    var lanes = List[Lanes]()
    for value in values:
        lanes.append(Lanes(value.x, value.y, value.z, value.w))
    return UniformArray(graph, name, NODE_VEC4, lanes)


def uniform_array(
    mut graph: NodeGraph, name: String, values: List[Color]
) raises -> UniformArray:
    """Add an array of colors, linear `vec3` uniforms.

    Args:
        graph: The graph.
        name: The array's name. Element `i` is the uniform `name[i]`.
        values: The first value of each element, as authored in sRGB.

    Returns:
        The array.

    Raises:
        Error: If there is no value, or a name is empty or taken.
    """
    var lanes = List[Lanes]()
    for value in values:
        var linear = FloatColor(srgb=value)
        lanes.append(Lanes(linear.r, linear.g, linear.b, 0))
    return UniformArray(graph, name, NODE_VEC3, lanes)


def uniform_array(
    mut graph: NodeGraph, name: String, values: List[NodeRef]
) raises -> UniformArray:
    """Add an array of the values that nodes hold, three.js r188's
    `uniformArray` of nodes: `uniformArray( [ color( a ), uniform( b ) ] )`.

    The array copies each value. It does not follow the node: a uniform
    that changes later leaves its element as it was. A node that works a
    value out holds none, and is refused. three.js takes the last constant
    in such a node, so its `add( 1, 2 )` is two.

    Args:
        graph: The graph, which has the nodes.
        name: The array's name. Element `i` is the uniform `name[i]`.
        values: A constant or a uniform for each element, all of one type.

    Returns:
        The array.

    Raises:
        Error: If there is no node, a node is not the graph's, holds no
            scalar or vector, or is not of the first one's type, or a name
            is empty or taken.
    """
    require_positive(len(values), "A uniform array needs one element or more")
    var type = graph.type_of(values[0])
    if not type.is_vector():
        raise Error(
            "A uniform array holds scalars or vectors, not a " + type.name()
        )
    var lanes = List[Lanes]()
    for value in values:  # pragma: no branch
        var here = graph.type_of(value)
        if here != type:
            raise Error(
                "A uniform array holds one type, not a "
                + type.name()
                + " and a "
                + here.name()
            )
        var kind = graph._kinds[value.value]
        if kind != NODE_CONSTANT and kind != NODE_UNIFORM:
            raise Error(
                "A uniform array holds values: give it a constant or a"
                " uniform, not a node that works its value out"
            )
        var held = Lanes(0)
        for lane in range(4):  # pragma: no branch
            held[lane] = graph._values[value.value * 4 + lane]
        lanes.append(held)
    return UniformArray(graph, name, type, lanes)


def uniform_array(
    mut graph: NodeGraph, name: String, type: ValueType, count: Int
) raises -> UniformArray:
    """Add an array of zeros to fill between frames, three.js's
    `uniformArray( null, type )`.

    Args:
        graph: The graph.
        name: The array's name. Element `i` is the uniform `name[i]`.
        type: What an element is: a scalar or a vector.
        count: How many elements, one or more.

    Returns:
        The array.

    Raises:
        Error: If the type is not a scalar or a vector, the count is not
            positive, or a name is empty or taken.
    """
    if not type.is_vector():
        raise Error(
            "A uniform array holds scalars or vectors, not a " + type.name()
        )
    require_positive(count, "A uniform array needs one element or more")
    return UniformArray(
        graph, name, type, List[Lanes](length=count, fill=Lanes(0))
    )
