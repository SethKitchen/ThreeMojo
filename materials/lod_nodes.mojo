# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""The nodes that crossfade two levels of an LOD, from three.js r188's
`src/nodes/accessors/LODTransition.js`.

An `Lod` with `transition` set shows two levels over the band before a
level's distance. A material opts in to the crossfade:

- `MASK_NODE` from `lod_dither` draws each pixel of one level or the other,
  a screen-door mask with no blending.
- `OPACITY_NODE` from `lod_transition` blends the two levels, on a material
  that is transparent.

Both read one uniform of the graph, `LOD_TRANSITION_UNIFORM`, which has
three.js's name. It holds one, a level drawn alone, until a renderer sets
it for a draw. `renderers.lod_fades` does that: it gives each fading level
a copy of the program with its own state, so neither rasterizer has a rule
for an LOD, and the CPU and the GPU run the same program.
"""

from materials.nodes import NODE_FLOAT, NODE_VEC2, NodeGraph, NodeRef
from materials.tsl_check import _expect

# The uniform's name in a program, three.js's `setName( 'lodTransition' )`.
comptime LOD_TRANSITION_UNIFORM = "lodTransition"


def lod_transition_state(mut g: NodeGraph) raises -> NodeRef:
    """Return the crossfade state of the level a draw is part of, three.js's
    `lodTransitionState`.

    Args:
        g: The graph.

    Returns:
        A `float` uniform, the same node at every call. It is the progress
        of the crossfade for the level that fades in, the progress less one
        for the level that fades out, and one for anything drawn alone.

    Raises:
        Error: If the graph has a uniform of the same name that is not a
            `float`.
    """
    var found = g.find_uniform(LOD_TRANSITION_UNIFORM)
    if not found:
        return g.uniform(LOD_TRANSITION_UNIFORM, Float32(1))
    if g.type_of(found.value()) != NODE_FLOAT:
        raise Error("The uniform lodTransition must be a float")
    return found.value()


def lod_transition(mut g: NodeGraph) raises -> NodeRef:
    """Return the opacity of the level a draw is part of, three.js's
    `lodTransition`. The opacities of the two levels add up to one.

    Args:
        g: The graph.

    Returns:
        A `float` from zero to one.

    Raises:
        Error: As `lod_transition_state` raises.
    """
    return g.abs(lod_transition_state(g))


def screen_coordinate(mut g: NodeGraph) raises -> NodeRef:
    """Return the pixel's center from the top left of the target, in
    pixels, three.js's `screenCoordinate.xy`.

    `NodeGraph.frag_coord` counts up from the bottom, as GLSL does.

    Args:
        g: The graph.

    Returns:
        A `vec2`.

    Raises:
        Error: Never for a graph of this module.
    """
    var place = g.frag_coord()
    var y = g.swizzle(place, "y")
    # The row over the share of the height it is at is the height.
    var height = g.round(g.div(y, g.swizzle(g.screen_uv(), "y")))
    return g.join([g.swizzle(place, "x"), g.sub(height, y)])


def gradient_noise(mut g: NodeGraph, position: NodeRef) raises -> NodeRef:
    """Return Jimenez's interleaved gradient noise, three.js's
    `interleavedGradientNoise`, as `math.utils.interleaved_gradient_noise`
    works it out.

    Args:
        g: The graph.
        position: Where, in pixels, a `vec2`.

    Returns:
        A `float` from zero up to one.

    Raises:
        Error: If the position is not a `vec2` of this graph.
    """
    _expect(g, position, NODE_VEC2, "the noise's position")
    var weights = g.vec2(0.06711056, 0.00583715)
    return g.fract(
        g.mul(g.float(52.9829189), g.fract(g.dot(position, weights)))
    )


def lod_dither(
    mut g: NodeGraph, noise: Optional[NodeRef] = None
) raises -> NodeRef:
    """Return whether a fragment of a level is drawn in a crossfade,
    three.js's `lodDither`. Give it to `MASK_NODE`.

    The masks of the two levels are complementary: each pixel is drawn by
    exactly one of them. Outside a crossfade every pixel is drawn.
    `objects.lod.lod_dither` is the same rule on two numbers.

    Args:
        g: The graph.
        noise: The threshold of the fragment, from zero up to one, the same
            for the two levels. None takes `gradient_noise` of
            `screen_coordinate`, as three.js does.

    Returns:
        A `float`: one where the fragment is drawn, zero where it is not.

    Raises:
        Error: If the noise is not a `float` of this graph, or as
            `lod_transition_state` raises.
    """
    var threshold = noise.value() if noise else gradient_noise(
        g, screen_coordinate(g)
    )
    var state = lod_transition_state(g)
    var fades_in = g.less_than(threshold, state)
    var stays = g.greater_than_equal(threshold, g.add(state, g.float(1)))
    return g.select(g.greater_than_equal(state, g.float(0)), fades_in, stays)
