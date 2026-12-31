# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Tests for the seams and the gutters of a baked map. The seam counts are
those of three.js r188's `SeamStitchGenerator` unit tests. Its solver and its
gutter fill need a WebGPU device, so the numbers here are worked out from
their definitions."""

from core.assets import Assets
from core.buffer_attribute import BufferAttribute
from core.buffer_geometry import BufferGeometry
from core.object3d import NodeId, Object3D
from core.scene import Scene
from geometries.box import box
from geometries.cylinder import cylinder
from materials.material import Color, Material
from objects.mesh import Mesh
from render.baked_map import SeamEdge, SeamStitch, find_seams, gutter_fill
from render.float_image import FloatImage
from render.texture import UV_CHANNEL_0, UV_CHANNEL_1, UvChannel
from std.testing import (
    TestSuite,
    assert_almost_equal,
    assert_equal,
    assert_raises,
    assert_true,
)
from units.si import Angle, DEGREE, METER, Length


def _m(value: Float32) -> Length:
    return Length(value, METER)


def _tube(
    segments: Int, height_segments: Int = 1, open: Bool = True
) raises -> BufferGeometry:
    return cylinder(_m(1), _m(1), _m(2), segments, height_segments, open)


def _mapped(var geometry: BufferGeometry) raises -> BufferGeometry:
    """Give a geometry its `uv` as its `uv1`."""
    var copied = geometry.clone_attribute("uv")
    geometry.set_attribute("uv1", copied^)
    return geometry^


def _add(
    mut scene: Scene, mut assets: Assets, var geometry: BufferGeometry
) raises -> NodeId:
    """Put a mesh of a geometry on a node of its own."""
    var paint = assets.materials.add(Material(Color(255, 255, 255)))
    var node = scene.add(Object3D())
    scene.add_mesh(Mesh(assets.geometries.add(geometry^), paint, node))
    return node


def _seams(
    var geometry: BufferGeometry, channel: UvChannel = UV_CHANNEL_1
) raises -> List[SeamEdge]:
    """Return the seams of one mesh."""
    var scene = Scene()
    var assets = Assets()
    _ = _add(scene, assets, geometry^)
    scene.update()
    return find_seams(scene, assets, channel=channel)


def _gray(width: Int, height: Int, values: List[Float32]) -> FloatImage:
    """Return a map of gray texels. A negative value is not covered."""
    var pixels = List[Float32]()
    for value in values:
        var covered = value >= 0
        for _ in range(3):
            pixels.append(max(value, 0))
        pixels.append(Float32(1) if covered else 0)
    return FloatImage(width, height, pixels^)


def test_the_cut_of_a_smooth_cylinder_is_a_seam() raises:
    # One edge a height segment, where u = 0 meets u = 1.
    var seams = _seams(_mapped(_tube(16, 3)))
    assert_equal(len(seams), 3)
    for seam in seams:
        assert_equal(abs(seam.a[0] - seam.c[0]), 1)
        assert_equal(seam.a[1], seam.c[1])
        assert_equal(seam.b[1], seam.d[1])


def test_hard_edges_are_not_seams() raises:
    assert_equal(len(_seams(_mapped(box(_m(1), _m(1), _m(1))))), 0)
    # The caps meet the side at a right angle, so no rim is a seam. three.js
    # finds the cut of the side alone. A cap here ends a `Float32` turn from
    # its start, so its last coordinate is not its first, and the cap has a
    # cut of its own that is 1e-7 wide.
    assert_equal(len(_seams(_mapped(_tube(16, 1, False)))), 3)
    # Normals computed after the split lean apart by one segment.
    var smooth = _tube(16)
    smooth.compute_vertex_normals()
    assert_equal(len(_seams(_mapped(smooth^))), 1)
    var faceted = _tube(8)
    faceted.compute_vertex_normals()
    assert_equal(len(_seams(_mapped(faceted^))), 0)
    # With no normals to compare, each cut is a seam.
    var bare = _mapped(_tube(8))
    bare.delete_attribute("normal")
    assert_equal(len(_seams(bare^)), 1)


def test_a_channel_with_no_coordinates_has_no_seams() raises:
    assert_equal(len(_seams(_tube(16))), 0)
    assert_equal(len(_seams(_tube(16), UV_CHANNEL_0)), 1)
    with assert_raises():
        _ = _seams(_tube(16), UvChannel(2))
    # Triangles with no area in the atlas have no seams.
    var flat = _tube(16)
    var count = flat.vertex_count()
    flat.set_attribute(
        "uv1", BufferAttribute(List[Float32](length=count * 2, fill=0), 2)
    )
    assert_equal(len(_seams(flat^)), 0)


def test_meshes_that_touch_are_one_surface() raises:
    var scene = Scene()
    var assets = Assets()
    for start in [Float32(0), 180]:
        var half = cylinder(
            _m(1),
            _m(1),
            _m(1),
            16,
            1,
            True,
            Angle(start, DEGREE),
            Angle(180.0, DEGREE),
        )
        _ = _add(scene, assets, _mapped(half^))
    scene.update()
    assert_equal(len(find_seams(scene, assets)), 2)
    assert_equal(len(find_seams(scene, assets, NodeId(1))), 0)
    ref apart = scene.node(NodeId(1))
    apart.set_position(3, 0, 0)
    scene.update()
    assert_equal(len(find_seams(scene, assets)), 0)


def test_stitching_makes_the_two_sides_agree() raises:
    # A map of two charts, two texels wide, with a gutter between them. The
    # right side of the first chart is the left side of the second.
    var row: List[Float32] = [1, 1, -1, -1, 3, 3]
    var values = List[Float32]()
    for _ in range(4):
        values.extend(row.copy())
    var source = _gray(6, 4, values)
    var third = Float32(2) / 6
    var seams: List[SeamEdge] = [
        SeamEdge([third, 0], [third, 1], [2 * third, 0], [2 * third, 1])
    ]
    var before = abs(_across(source, 2) - _across(source, 4))
    var after = SeamStitch(seams.copy()).generate(source)
    var left = _across(after, 2)
    var right = _across(after, 4)
    assert_equal(before, 1)
    assert_true(abs(left - right) < 0.05)
    # No texel leaves what the two sides sampled: one half, and one and a
    # half. The first sample is a quarter of a texel past the edge of the
    # map, and loses a quarter.
    for at in range(24):
        if at % 6 in [0, 5]:
            continue
        assert_true(after.pixels[at * 4] >= 0.375 - 1e-5)
        assert_true(after.pixels[at * 4] <= 1.5 + 1e-5)
        assert_equal(after.pixels[at * 4 + 3], 1)
    # A texel that no seam reads does not change.
    assert_equal(after.pixels[0], 1)
    assert_equal(after.pixels[20], 3)
    # No steps leave the values, and mark the texels at the seam.
    var still = SeamStitch(seams^, 0).generate(source)
    assert_equal(still.pixels[4], 1)
    assert_equal(still.pixels[8], 0)
    assert_equal(still.pixels[11], 1)


def _across(image: FloatImage, column: Int) -> Float32:
    """Return the filtered sample between a column and the one before it, in
    the second row."""
    var at = (6 + column) * 4
    return (image.pixels[at] + image.pixels[at - 4]) / 2


def test_a_seam_at_the_edge_and_a_map_with_none() raises:
    # The seam is on the border of the map, where half of each sample is
    # past the edge.
    var source = _gray(2, 2, [1, -1, 1, 5])
    var edge: List[SeamEdge] = [SeamEdge([0, 0], [0, 1], [1, 0], [1, 1])]
    var stitched = SeamStitch(edge^).generate(source)
    assert_equal(stitched.pixels[7], 1)
    var none = SeamStitch(List[SeamEdge]()).generate(source)
    assert_equal(none.pixels[0], 1)
    assert_equal(none.pixels[7], 0)
    assert_equal(none.pixels[12], 5)


def test_a_gutter_takes_the_nearest_chart() raises:
    # Two by two texels with one covered: all take its value.
    var one = gutter_fill(_gray(2, 2, [-1, 4, -1, -1]))
    var alphas: List[Float32] = [0, 1, 0, 0]
    for at in range(4):
        assert_equal(one.pixels[at * 4], 4)
        assert_equal(one.pixels[at * 4 + 3], alphas[at])
    # Four by four: the first level is [2, 6; -, -], and the last is 4.
    var wide = gutter_fill(
        _gray(4, 4, [2, 2, 6, -1, 2, 2, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1])
    )
    assert_equal(wide.pixels[0], 2)
    assert_equal(wide.pixels[8], 6)
    # The texel at (3, 0) is the first level at u = 7/8, held at the edge.
    assert_equal(wide.pixels[12], 6)
    # The texel at (0, 3) is the level's lower row, which is 4.
    assert_equal(wide.pixels[48], 4)
    # The texel at (1, 2): a quarter from 4 to 4, and a quarter up to the
    # row of 3, which is a quarter from 2 to 6.
    assert_almost_equal(wide.pixels[36], 4 * 0.75 + 3 * 0.25)
    # A map with nothing covered is black.
    var black = gutter_fill(_gray(2, 1, [-1, -1]))
    for at in range(8):
        assert_equal(black.pixels[at], 0)


def test_an_odd_map_averages_every_texel() raises:
    # Three texels become one, the average of the covered two.
    var odd = gutter_fill(_gray(3, 1, [1, -1, 5]))
    assert_equal(odd.pixels[4], 3)
    # Five become two: the texels 0 and 1, then 2, 3 and 4.
    var five = gutter_fill(_gray(5, 1, [-1, 8, 1, 2, 3]))
    assert_equal(five.pixels[0], 8)
    var tall = gutter_fill(_gray(1, 5, [-1, 8, 1, 2, 3]))
    assert_equal(tall.pixels[0], 8)
    assert_equal(gutter_fill(_gray(1, 1, [7])).pixels[0], 7)


def test_a_map_must_have_its_texels() raises:
    var none = FloatImage(0, 1, List[Float32]())
    var flat = FloatImage(1, 0, List[Float32]())
    var short = FloatImage(1, 1, [1, 1, 1])
    with assert_raises(contains="must have texels"):
        _ = gutter_fill(none)
    with assert_raises(contains="must have texels"):
        _ = gutter_fill(flat)
    with assert_raises(contains="four floats"):
        _ = SeamStitch(List[SeamEdge]()).generate(short)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
