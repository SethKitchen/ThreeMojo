# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""The builtin contexts, from three.js r188's `src/nodes/core/ContextNode.js`:
what another pass made of a picture, given to the surfaces of a scene.

three.js puts a `ContextNode` on a renderer, a pass or a material. Here a
context is a program of its own, from a graph that sets only these outputs:

- `CONTEXT_AO_NODE`, from `builtin_ao_context`: an ambient occlusion that
  multiplies the surface's own.
- `CONTEXT_SHADOW_NODE`, from `builtin_shadow_context`: a shadow that
  multiplies the shadow of one light.
- `INDIRECT_DIFFUSE_NODE`, from `builtin_indirect_diffuse_context`.
- `INDIRECT_SPECULAR_NODE`, from `builtin_indirect_specular_context`.

Give the program's id to `Renderer.context` or to a render pass. A material's
own graph can set the same outputs, which is three.js's
`material.contextNode`.

`with_context` joins a context to a material's program. The context's code
goes after the program's, and only its places are moved, so neither
rasterizer has a rule for a context. An output that the program sets already
stays: a material goes before a pass, and a pass before a renderer, as
`mergeContext` has it.
"""

from core.ordinal import require_valid
from materials.node_program import (
    CONTEXT_AO_NODE,
    CONTEXT_SHADOW_NODE,
    INDIRECT_DIFFUSE_NODE,
    INDIRECT_SPECULAR_NODE,
    INSTRUCTION_FLOATS,
    INSTRUCTION_IMMEDIATE,
    MAX_SHADOW_CASCADES,
    NODE_FLOAT,
    NODE_OUTPUT_COUNT,
    NODE_VEC3,
    NodeOutput,
    NodeProgram,
    PROGRAM_HEADER,
)
from materials.nodes import (
    NODE_CONSTANT,
    NODE_MATRIX_VECTOR,
    NODE_TEXEL_FETCH,
    NODE_TEXTURE,
    NODE_TEXTURE_3D,
    NODE_TEXTURE_ARRAY,
    NODE_TEXTURE_CUBE,
    NODE_TEXTURE_GRAD,
    NODE_TEXTURE_LEVEL,
    NODE_TEXTURE_SIZE,
    NODE_UNIFORM,
    NODE_VECTOR_MATRIX,
    NodeGraph,
    NodeKind,
    NodeRef,
)

# The largest light index a context's float holds beside its cascades.
comptime _MAX_LIGHT = (1 << 24) // MAX_SHADOW_CASCADES - 1


@fieldwise_init
struct ShadowLight(Equatable, ImplicitlyCopyable, Writable):
    """The light that a shadow context darkens, as a type rather than a bare
    int: three.js's `light` argument of `builtinShadowContext`.

    three.js has one light for a cascaded shadow map. This port has one for
    each cascade, one after another in the scene, so a `CSM` or a sun is its
    first light and its number of cascades.
    """

    var first: Int
    """The light's index in `Scene.lights`, or that of its first cascade."""
    var cascades: Int
    """How many lights the shadow is made of: one, or a `CSM`'s cascades."""

    def __init__(out self, first: Int):
        """Name one light.

        Args:
            first: The light's index in `Scene.lights`.
        """
        self.first = first
        self.cascades = 1

    def is_valid(self) -> Bool:
        """Return True if this can name a light.

        Returns:
            Whether the index is zero or more and a program can hold it, and
            there are one to `MAX_SHADOW_CASCADES - 1` cascades.
        """
        return (
            self.first >= 0
            and self.first <= _MAX_LIGHT
            and self.cascades >= 1
            and self.cascades < MAX_SHADOW_CASCADES
        )


def builtin_ao_context(mut g: NodeGraph, occlusion: NodeRef) raises:
    """Dim the indirect light of a surface, three.js's `builtinAOContext`.

    The value multiplies the ambient occlusion of the surface's own map or
    `AO_NODE`. A surface that blends does not read it.

    Args:
        g: The graph.
        occlusion: How much of the indirect light arrives, a `float`.

    Raises:
        Error: If the value is not a `float` of this graph.
    """
    g.set_output(CONTEXT_AO_NODE, occlusion)


def builtin_shadow_context(
    mut g: NodeGraph, shadow: NodeRef, light: ShadowLight
) raises:
    """Darken one light on a surface, three.js's `builtinShadowContext`.

    The value multiplies the shadow of the light. As in three.js, a light
    that casts no shadow and a surface that receives none do not read it. A
    second call takes the place of the first.

    Args:
        g: The graph.
        shadow: How much of the light arrives, a `float` or a `vec3`.
        light: The light.

    Raises:
        Error: If the light is not valid, or the shadow is not a `float` or
            a `vec3` of this graph.
    """
    require_valid(light.is_valid(), "A shadow context must name a light")
    var tint = shadow
    if g.type_of(shadow) == NODE_FLOAT:
        tint = g.join([shadow, shadow, shadow])
    elif g.type_of(shadow) != NODE_VEC3:
        raise Error("A shadow context takes a float or a vec3")
    var named = g.float(
        Float32(light.first * MAX_SHADOW_CASCADES + light.cascades)
    )
    g.set_output(CONTEXT_SHADOW_NODE, g.join([tint, named]))


def builtin_indirect_diffuse_context(
    mut g: NodeGraph, irradiance: NodeRef
) raises:
    """Put another pass's irradiance in the place of a surface's own,
    three.js's `builtinIndirectDiffuseContext`.

    Args:
        g: The graph.
        irradiance: The irradiance and its coverage, a `vec4`.

    Raises:
        Error: If the value is not a `vec4` of this graph.
    """
    g.set_output(INDIRECT_DIFFUSE_NODE, irradiance)


def builtin_indirect_specular_context(
    mut g: NodeGraph, radiance: NodeRef
) raises:
    """Put another pass's radiance in the place of what a surface reflects,
    three.js's `builtinIndirectSpecularContext`.

    Args:
        g: The graph.
        radiance: The radiance and its coverage, a `vec4`.

    Raises:
        Error: If the value is not a `vec4` of this graph.
    """
    g.set_output(INDIRECT_SPECULAR_NODE, radiance)


def is_context_output(output: NodeOutput) -> Bool:
    """Return True if a context can set an output.

    Args:
        output: The output.

    Returns:
        Whether it is one of the four the builtin contexts set.
    """
    return (
        output == CONTEXT_AO_NODE
        or output == CONTEXT_SHADOW_NODE
        or output == INDIRECT_DIFFUSE_NODE
        or output == INDIRECT_SPECULAR_NODE
    )


def check_context(program: NodeProgram) raises:
    """Refuse a program that cannot be a context.

    Args:
        program: The program.

    Raises:
        Error: If it sets an output that is not a context's, or reads a
            custom attribute or the scene behind the surface.
    """
    for index in range(NODE_OUTPUT_COUNT):  # pragma: no branch
        var output = NodeOutput(index)
        if program.has(output) and not is_context_output(output):
            raise Error("A context sets only the outputs of builtin contexts")
    if len(program.attribute_names) > 0:
        raise Error("A context reads no custom attribute")
    if program.reads_scene:
        raise Error("A context does not read the scene behind a surface")


def _reads_pool(kind: NodeKind) -> Bool:
    """Return whether an instruction's immediate is a place in the code."""
    return (
        kind == NODE_CONSTANT
        or kind == NODE_UNIFORM
        or kind == NODE_TEXTURE
        or kind == NODE_TEXTURE_LEVEL
        or kind == NODE_TEXTURE_GRAD
        or kind == NODE_TEXEL_FETCH
        or kind == NODE_TEXTURE_SIZE
        or kind == NODE_TEXTURE_CUBE
        or kind == NODE_TEXTURE_3D
        or kind == NODE_TEXTURE_ARRAY
    )


def _moved(kind: NodeKind, immediate: Float32, by: Int) -> Float32:
    """Return an instruction's immediate once its program's code stands `by`
    floats further on."""
    if _reads_pool(kind):
        return immediate + Float32(by)
    # A matrix is eight times its place, and its size. The view matrix is in
    # the header, which both programs share.
    if (kind == NODE_MATRIX_VECTOR or kind == NODE_VECTOR_MATRIX) and Int(
        immediate
    ) >= PROGRAM_HEADER * 8:
        return immediate + Float32(by * 8)
    return immediate


def _further(places: List[Int], by: Int) -> List[Int]:
    """Return places in the code, each `by` floats further on."""
    var out = List[Int](capacity=len(places))
    for place in places:
        out.append(place + by)
    return out^


def with_context(
    program: NodeProgram, context: NodeProgram
) raises -> NodeProgram:
    """Return a program that also sets a context's outputs.

    Args:
        program: The material's program, or an empty one for a material
            that has none.
        context: The context; see `check_context`.

    Returns:
        The program, with each output of the context that it does not set
        itself. Its uniforms keep their names. The context's have none in
        it: set them on the context before the frame.

    Raises:
        Error: Never for a context `check_context` has passed.
    """
    var joined = program.copy()
    var by = len(joined.code) - PROGRAM_HEADER
    joined.code.extend(Span(context.code)[PROGRAM_HEADER:])
    for index in range(NODE_OUTPUT_COUNT):  # pragma: no branch
        var start = Int(context.code[index * 2])
        var count = Int(context.code[index * 2 + 1])
        for step in range(count):
            var at = start + step * INSTRUCTION_FLOATS
            joined.code[at + by + INSTRUCTION_IMMEDIATE] = _moved(
                NodeKind(Int(context.code[at])),
                context.code[at + INSTRUCTION_IMMEDIATE],
                by,
            )
        if count > 0 and not program.has(NodeOutput(index)):
            joined.code[index * 2] = Float32(start + by)
            joined.code[index * 2 + 1] = Float32(count)
    joined.texture_offsets.extend(_further(context.texture_offsets, by))
    joined.cube_offsets.extend(_further(context.cube_offsets, by))
    joined.volume_offsets.extend(_further(context.volume_offsets, by))
    joined.array_offsets.extend(_further(context.array_offsets, by))
    joined.list_maps()
    return joined^
