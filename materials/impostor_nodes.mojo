# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""The node math that reads an impostor's atlas: three.js r188's
`ImpostorUtils` and `ImpostorAtlas.sample`.

A fragment of an impostor's card reads the views nearest to the camera. It
reads two azimuths in each of the two nearest rows, and weights each view
by its coverage. `IMPOSTOR_LINEAR` blends the two rows. `IMPOSTOR_DITHER`
picks one row for each pixel, so it reads half the views and shows a
pattern where the impostor is large on the screen.

The card gives each corner its place in the views as attributes, so one
program draws every impostor of an atlas, on the CPU and on the GPU. See
`objects.impostor`.
"""

from materials.lod_nodes import gradient_noise, screen_coordinate
from materials.nodes import NODE_FLOAT, NODE_VEC2, NODE_VEC3, NodeGraph, NodeRef
from materials.tsl_check import _expect
from objects.impostor_layout import ImpostorLayout
from render.texture_store import TextureId

# The attributes of a card's corners: the view, its blend with the next
# view and the row; the turn of the object in the world, as the x, y and z
# of a quaternion whose w is not negative; and the scales that take the
# object's normals to its turn, along x and z over the one along y.
comptime IMPOSTOR_TILE = "impostorTile"
comptime IMPOSTOR_TURN = "impostorTurn"
comptime IMPOSTOR_SCALE = "impostorScale"


@fieldwise_init
struct ImpostorBlend(Equatable, ImplicitlyCopyable, Writable):
    """How the views nearest to the camera become one, three.js's
    `ImpostorAtlas.impostorBlendNode`, as a type rather than a bare int.
    """

    var value: Int

    def is_valid(self) -> Bool:
        """Return True if this is one of the named blends.

        Returns:
            True for `IMPOSTOR_LINEAR` and `IMPOSTOR_DITHER`.
        """
        return 0 <= self.value <= 1


# The two nearest rows and azimuths, weighted: `impostorBlendLinear`.
comptime IMPOSTOR_LINEAR = ImpostorBlend(0)
# One of the two rows for each pixel: `impostorBlendDither`.
comptime IMPOSTOR_DITHER = ImpostorBlend(1)


@fieldwise_init
struct ImpostorViews(ImplicitlyCopyable):
    """The two views of a row nearest to the camera's azimuth, for one
    fragment: what three.js's `sampleRow` returns."""

    # The values of the output, a `vec4` each.
    var value_a: NodeRef
    var value_b: NodeRef
    # The coverage of each view, a `float` each.
    var alpha_a: NodeRef
    var alpha_b: NodeRef


def _tile(mut g: NodeGraph, component: String) raises -> NodeRef:
    """Return the view, the blend or the row of the fragment's card."""
    return g.swizzle(g.attribute(IMPOSTOR_TILE, NODE_VEC3), component)


def _of_row(
    mut g: NodeGraph, values: List[Float32], row: NodeRef
) raises -> NodeRef:
    """Return the number of a row, three.js's `uniformArray.element`."""
    var found = g.float(values[0])
    for index in range(1, len(values)):
        var there = g.step(g.float(Float32(index) - 0.5), row)
        found = g.mix(found, g.float(values[index]), there)
    return found


def impostor_sample_row(
    mut g: NodeGraph,
    layout: ImpostorLayout,
    albedo: TextureId,
    map: TextureId,
    row: NodeRef,
) raises -> ImpostorViews:
    """Return the two views of a row nearest to the azimuth of the camera,
    three.js's `ImpostorAtlas.sampleRow`. Only valid on an impostor's card.

    Args:
        g: The graph.
        layout: The layout of the atlas.
        albedo: The atlas with the coverage in its alpha.
        map: The atlas to read: `albedo`, or another output of the bake.
        row: The row, a whole `float`. A row past the last is the last.

    Returns:
        The two views.

    Raises:
        Error: If the row is not a `float` of this graph.
    """
    _expect(g, row, NODE_FLOAT, "An impostor's row")
    var rows = layout.rows()
    var grid = g.vec2(Float32(layout.azimuths), Float32(rows))
    var place = g.min(row, g.float(Float32(rows - 1)))
    # Rounded: an interpolated 7 can read 6.9999.
    var view = g.floor(g.add(_tile(g, "x"), g.float(0.5)))
    var halves = List[Float32]()
    var anchors = List[Float32]()
    for index in range(rows):  # pragma: no branch
        halves.append(layout.half_heights[index].value)
        anchors.append(layout.anchor(index).value)
    var half_height = _of_row(g, halves, place)
    # The card's coordinate is the share across it and the height above the
    # anchor. The views are stored from the top.
    var across = g.swizzle(g.uv(), "x")
    var up = g.swizzle(g.uv(), "y")
    var height = g.sub(up, _of_row(g, anchors, place))
    var y = g.sub(g.float(0.5), g.div(height, g.mul(half_height, g.float(2))))
    var inside = g.mul(g.step(g.float(0), y), g.step(y, g.float(1)))
    # Half a texel inside the view's borders.
    var edge_x = 0.5 / Float32(layout.tile_width)
    var edge_y = 0.5 / Float32(layout.tile_height)
    var in_view = g.clamp(
        g.join([across, y]),
        g.vec2(edge_x, edge_y),
        g.vec2(1 - edge_x, 1 - edge_y),
    )
    var next = g.mod(g.add(view, g.float(1)), g.float(Float32(layout.azimuths)))
    var uv_a = g.div(g.add(g.join([view, place]), in_view), grid)
    var uv_b = g.div(g.add(g.join([next, place]), in_view), grid)
    # The slopes within a view: the view changes between two fragments.
    var to_view = g.div(
        g.join([g.float(1), g.div(g.float(-0.5), half_height)]), grid
    )
    var gx = g.mul(g.join([g.dfdx(across), g.dfdx(up)]), to_view)
    var gy = g.mul(g.join([g.dfdy(across), g.dfdy(up)]), to_view)
    var albedo_a = g.texture_grad(albedo, uv_a, gx, gy)
    var albedo_b = g.texture_grad(albedo, uv_b, gx, gy)
    var value_a = albedo_a
    var value_b = albedo_b
    if map != albedo:
        value_a = g.texture_grad(map, uv_a, gx, gy)
        value_b = g.texture_grad(map, uv_b, gx, gy)
    return ImpostorViews(
        value_a,
        value_b,
        g.mul(g.swizzle(albedo_a, "w"), inside),
        g.mul(g.swizzle(albedo_b, "w"), inside),
    )


def _blended(
    mut g: NodeGraph,
    values: List[NodeRef],
    weights: List[NodeRef],
    solid: NodeRef,
) raises -> NodeRef:
    """Return the weighted mean of the views, with their coverage mixed
    half and half with `solid` as its alpha."""
    var coverage = weights[0]
    var total = g.mul(g.swizzle(values[0], "xyz"), weights[0])
    for index in range(1, len(values)):  # pragma: no branch
        coverage = g.add(coverage, weights[index])
        total = g.add(
            total, g.mul(g.swizzle(values[index], "xyz"), weights[index])
        )
    var value = g.div(total, g.max(coverage, g.float(1e-4)))
    # What only one view shows stays solid while the views blend.
    return g.join([value, g.mix(coverage, solid, g.float(0.5))])


def impostor_blend_linear(
    mut g: NodeGraph, lower: ImpostorViews, upper: ImpostorViews
) raises -> NodeRef:
    """Return the four views nearest to the camera blended by its azimuth
    and its elevation, three.js's `impostorBlendLinear`. Only valid on an
    impostor's card.

    Args:
        g: The graph.
        lower: The views of the row at or below the camera's elevation.
        upper: The views of the row above it.

    Returns:
        A `vec4`: the value, and the blended coverage.

    Raises:
        Error: If the views are not of this graph.
    """
    var blend = _tile(g, "y")
    var row_blend = g.fract(_tile(g, "z"))
    var left = g.one_minus(blend)
    var below = g.one_minus(row_blend)
    var solid = g.mix(
        g.max(lower.alpha_a, lower.alpha_b),
        g.max(upper.alpha_a, upper.alpha_b),
        row_blend,
    )
    return _blended(
        g,
        [lower.value_a, lower.value_b, upper.value_a, upper.value_b],
        [
            g.mul(g.mul(lower.alpha_a, left), below),
            g.mul(g.mul(lower.alpha_b, blend), below),
            g.mul(g.mul(upper.alpha_a, left), row_blend),
            g.mul(g.mul(upper.alpha_b, blend), row_blend),
        ],
        solid,
    )


def impostor_dither_row(mut g: NodeGraph) raises -> NodeRef:
    """Return the row a pixel reads: one of the two nearest, the nearer one
    more often. It is the choice of three.js's `impostorBlendDither`. Only
    valid on an impostor's card.

    Args:
        g: The graph.

    Returns:
        A whole `float`.

    Raises:
        Error: If the graph has other attributes and no room for the
            card's.
    """
    var row = _tile(g, "z")
    var pixel = g.add(g.floor(screen_coordinate(g)), g.vec2(23, 47))
    var noise = gradient_noise(g, pixel)
    return g.add(g.floor(row), g.step(noise, g.fract(row)))


def impostor_blend_row(
    mut g: NodeGraph, views: ImpostorViews
) raises -> NodeRef:
    """Return the two views of one row blended by the camera's azimuth, the
    rest of three.js's `impostorBlendDither`. Only valid on an impostor's
    card.

    Args:
        g: The graph.
        views: The views of the row.

    Returns:
        A `vec4`: the value, and the blended coverage.

    Raises:
        Error: If the views are not of this graph.
    """
    var blend = _tile(g, "y")
    return _blended(
        g,
        [views.value_a, views.value_b],
        [
            g.mul(views.alpha_a, g.one_minus(blend)),
            g.mul(views.alpha_b, blend),
        ],
        g.max(views.alpha_a, views.alpha_b),
    )


def impostor_sample(
    mut g: NodeGraph,
    layout: ImpostorLayout,
    albedo: TextureId,
    map: TextureId,
    blend: ImpostorBlend = IMPOSTOR_LINEAR,
) raises -> NodeRef:
    """Return the value of an output of the bake for a fragment of an
    impostor's card, three.js's `ImpostorAtlas.sample`.

    Args:
        g: The graph.
        layout: The layout of the atlas.
        albedo: The atlas with the coverage in its alpha.
        map: The atlas to read: `albedo`, or another output of the bake.
        blend: How the nearest views become one.

    Returns:
        A linear `vec4`: the value, and the blended coverage.

    Raises:
        Error: If the blend is none of the named ones, or the graph has
            other attributes and no room for the card's.
    """
    if not blend.is_valid():
        raise Error("An impostor's blend is none of the named ones")
    if blend == IMPOSTOR_DITHER:
        var row = impostor_dither_row(g)
        return impostor_blend_row(
            g, impostor_sample_row(g, layout, albedo, map, row)
        )
    var first = g.floor(_tile(g, "z"))
    var lower = impostor_sample_row(g, layout, albedo, map, first)
    var second = g.add(first, g.float(1))
    var upper = impostor_sample_row(g, layout, albedo, map, second)
    return impostor_blend_linear(g, lower, upper)


def impostor_normal(mut g: NodeGraph, encoded: NodeRef) raises -> NodeRef:
    """Return the offset that turns the card's normal into the baked one.
    Give it to `NORMAL_NODE`. three.js's default material does the same
    with `transformNormalToView`.

    Args:
        g: The graph.
        encoded: A value of the normal atlas, a `vec4`: the normal in the
            object's space, from zero to one.

    Returns:
        A `vec3` in world space.

    Raises:
        Error: If the value is not a `vec4` of this graph, or the graph has
            other attributes and no room for the card's.
    """
    var local = g.sub(g.mul(g.swizzle(encoded, "xyz"), g.float(2)), g.float(1))
    var scale = g.attribute(IMPOSTOR_SCALE, NODE_VEC2)
    var stretch = g.join(
        [g.swizzle(scale, "x"), g.float(1), g.swizzle(scale, "y")]
    )
    var normal = g.normalize(g.mul(local, stretch))
    # A turn by a quaternion: v + 2w (q x v) + 2 q x (q x v).
    var axis = g.attribute(IMPOSTOR_TURN, NODE_VEC3)
    var w = g.sqrt(g.max(g.one_minus(g.dot(axis, axis)), g.float(0)))
    var side = g.mul(g.cross(axis, normal), g.float(2))
    var turned = g.add(g.add(normal, g.mul(side, w)), g.cross(axis, side))
    return g.sub(g.normalize(turned), g.normal_world())
