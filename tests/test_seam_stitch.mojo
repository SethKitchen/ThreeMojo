# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Tests for `renderers.seam_stitch` and `render.gutter_fill`, three.js
r188's `SeamStitchGenerator` and `GutterFillGenerator`. The seam counts are
those of three.js's own `SeamStitchGenerator.tests.js`."""

from core.assets import Assets
from core.buffer_attribute import BufferAttribute
from core.buffer_geometry import BufferGeometry, NORMAL, UV, UV1
from core.object3d import Object3D
from core.scene import Scene
from geometries.box import box
from geometries.cylinder import cylinder
from materials.material import LAMBERT, Material
from objects.mesh import Mesh
from render.framebuffer import Color
from render.gutter_fill import fill_gutters
from render.texture import (
    IGNORED,
    Texture,
    UV_CHANNEL_0,
    UV_CHANNEL_1,
    UvChannel,
    float_texture,
)
from renderers.seam_stitch import Seam, find_seams, stitch_seams
from std.testing import (
    TestSuite,
    assert_almost_equal,
    assert_equal,
    assert_raises,
    assert_true,
)
from units.si import Angle, DEGREE, Length, METER


def meters(value: Float32) -> Length:
    """Return a length."""
    return Length(value, METER)


def tube(
    segments: Int,
    rows: Int = 1,
    open_ended: Bool = True,
    start: Float32 = 0,
    sweep: Float32 = 360,
) raises -> BufferGeometry:
    """Return a cylinder of radius one."""
    return cylinder(
        meters(1),
        meters(1),
        meters(2),
        segments,
        rows,
        open_ended,
        Angle(start, DEGREE),
        Angle(sweep, DEGREE),
    )


def add(
    mut scene: Scene,
    mut assets: Assets,
    var geometry: BufferGeometry,
    x: Float32 = 0,
    light_mapped: Bool = True,
) raises:
    """Add a mesh whose `uv1` is its `uv`."""
    if light_mapped:
        var uvs = geometry.attribute_view(UV).copy()
        geometry.set_attribute(UV1, uvs^)
    var node = Object3D()
    node.set_position(x, 0, 0)
    scene.add_mesh(
        Mesh(
            assets.geometries.add(geometry^),
            assets.materials.add(Material(Color(255, 255, 255), kind=LAMBERT)),
            scene.add(node^),
        )
    )
    scene.update()


def seams_of(
    var geometry: BufferGeometry,
    channel: UvChannel = UV_CHANNEL_1,
    light_mapped: Bool = True,
) raises -> List[Seam]:
    """Return the seams of one mesh."""
    var scene = Scene()
    var assets = Assets()
    add(scene, assets, geometry^, 0, light_mapped)
    return find_seams(scene, assets, [0], channel)


def test_the_seam_of_a_smooth_cylinder() raises:
    """One edge for each row, where u = 0 meets u = 1."""
    var seams = seams_of(tube(16, 3))
    assert_equal(len(seams), 3)
    for seam in seams:
        assert_equal(abs(seam.ax - seam.cx), 1)
        assert_equal(seam.ay, seam.cy)
        assert_equal(seam.by, seam.dy)


def test_a_hard_edge_is_not_a_seam() raises:
    assert_equal(len(seams_of(box(meters(1), meters(1), meters(1)))), 0)
    assert_equal(len(seams_of(tube(16, 1, False))), 1)
    # The normals of each side lean its own way: 22.5 degrees, then 45.
    var smooth = tube(16)
    smooth.compute_vertex_normals()
    assert_equal(len(seams_of(smooth^)), 1)
    var faceted = tube(8)
    faceted.compute_vertex_normals()
    assert_equal(len(seams_of(faceted^)), 0)
    # With no normals, only the places count.
    var bare = tube(8)
    bare.delete_attribute(NORMAL)
    assert_equal(len(seams_of(bare^)), 1)


def test_meshes_are_joined_in_the_world() raises:
    """Two half cylinders meet along two edges, until one is moved."""
    var scene = Scene()
    var assets = Assets()
    add(scene, assets, tube(16, 1, True, 0, 180))
    add(scene, assets, tube(16, 1, True, 180, 180))
    assert_equal(len(find_seams(scene, assets, [0, 1])), 2)
    add(scene, assets, tube(16, 1, True, 180, 180), 3)
    assert_equal(len(find_seams(scene, assets, [0, 2])), 0)
    # Three sides at an edge are not a seam.
    assert_equal(len(find_seams(scene, assets, [0, 1, 1])), 0)
    with assert_raises(contains="not in the scene"):
        _ = find_seams(scene, assets, [3])
    with assert_raises(contains="need UV_CHANNEL_0 or UV_CHANNEL_1"):
        _ = find_seams(scene, assets, [0], UvChannel(9))


def test_the_channel_is_asked_for() raises:
    assert_equal(len(seams_of(tube(16), UV_CHANNEL_1, False)), 0)
    assert_equal(len(seams_of(tube(16), UV_CHANNEL_0, False)), 1)
    # A triangle with no area on the map has no seam.
    var flat = tube(16)
    var count = flat.attribute_view(UV).count()
    flat.set_attribute(
        UV, BufferAttribute(List[Float32](length=count * 2, fill=0.5), 2)
    )
    assert_equal(len(seams_of(flat^, UV_CHANNEL_0, False)), 0)


def two_sides(padded: Bool = False) raises -> Texture:
    """Return a map eight texels wide: one in its left half and three in its
    right. Its middle columns can be outside of the charts."""
    var data = List[Float32]()
    for _ in range(4):
        for x in range(8):
            var light = Float32(1) if x < 4 else Float32(3)
            var covered = not (padded and (x == 3 or x == 4))
            data.append(light)
            data.append(light)
            data.append(0)
            data.append(Float32(1) if covered else 0)
    var map = float_texture(8, 4, data^, alpha=IGNORED)
    map.channel = UV_CHANNEL_1
    return map^


def across() -> Seam:
    """Return a seam that joins the texels 0 and 1 of each row to the
    texels 6 and 7."""
    return Seam(0.125, 0, 0.125, 1, 0.875, 0, 0.875, 1)


def test_both_sides_of_a_seam_read_the_same() raises:
    """The texels at the seam alone change. Each side weighs the same, so the
    solver goes to the middle, two, and their sum stays."""
    var map = stitch_seams(two_sides(), [across()])
    assert_equal(map.channel, UV_CHANNEL_1)
    for y in range(1, 3):
        var left = map.data[(y * 8) * 4]
        var right = map.data[(y * 8 + 7) * 4]
        # Before, two apart. The colors' sum does not change.
        assert_true(right - left < 0.2)
        assert_almost_equal(left + right, 4, atol=1e-4)
        assert_equal(map.data[(y * 8) * 4 + 2], 0)
        for x in range(2, 6):
            assert_equal(
                map.data[(y * 8 + x) * 4], Float32(1) if x < 4 else Float32(3)
            )
            assert_equal(map.data[(y * 8 + x) * 4 + 3], 1)
    # No step leaves the colors as they are.
    var same = stitch_seams(two_sides(), [across()], 0)
    assert_equal(same.data[0], 1)
    var none = stitch_seams(two_sides(), [])
    assert_equal(none.data[7 * 4], 3)


def test_a_padding_texel_gives_way_first() raises:
    """A seam from the middle of texel 2 | 3 to that of 5 | 4: the texels
    outside of the charts move ten times as freely, and are covered after."""
    var seam = Seam(3.0 / 8, 0.25, 3.0 / 8, 0.75, 5.0 / 8, 0.25, 5.0 / 8, 0.75)
    var map = stitch_seams(two_sides(True), [seam], 400)
    var row = 1 * 8 * 4
    var inner = map.data[row + 3 * 4] - 1
    var outer = map.data[row + 2 * 4] - 1
    assert_true(inner > outer * 5 and outer > 0)
    assert_equal(map.data[row + 3 * 4 + 3], 1)
    # Both sides read nearly the same now.
    var left = (map.data[row + 2 * 4] + map.data[row + 3 * 4]) / 2
    var right = (map.data[row + 4 * 4] + map.data[row + 5 * 4]) / 2
    assert_almost_equal(left, right, atol=0.05)


def test_a_seams_rows_count_up() raises:
    """A seam in the lower half of the map, `v` under a half, changes the
    last rows of the texture."""
    var low = Seam(0.125, 0.1, 0.125, 0.3, 0.875, 0.1, 0.875, 0.3)
    var map = stitch_seams(two_sides(), [low])
    assert_equal(map.data[0], 1)
    assert_true(map.data[3 * 8 * 4] > 1.5)


def test_gutters_take_the_color_beside_them() raises:
    """Two covered texels of an eight by four map. By hand: the level of
    four by two holds one texel of each; its holes read the level of two by
    one, which holds 1 and 5; and the map's holes read between those."""
    var data = List[Float32](length=8 * 4 * 4, fill=0)
    data[0] = 1
    data[3] = 0.5
    data[(3 * 8 + 7) * 4] = 5
    data[(3 * 8 + 7) * 4 + 3] = 1
    # A color with no coverage is not read.
    data[4] = 100
    var map = float_texture(8, 4, data^, alpha=IGNORED)
    map.channel = UV_CHANNEL_1
    var filled = fill_gutters(map)
    assert_equal(filled.channel, UV_CHANNEL_1)
    assert_equal(filled.data[0], 1)
    assert_equal(filled.data[3], 0.5)
    assert_equal(filled.data[(3 * 8 + 7) * 4], 5)
    # The four by two level is 1, 2, 4, 5 in its holes, and texel (1, 0)
    # reads it at x = 0.25: 1 and a quarter of the way to 2, above y = 0.
    assert_almost_equal(filled.data[4], 1.25, atol=1e-5)
    assert_equal(filled.data[7], 0)
    assert_equal(filled.levels, 1)
    for texel in range(32):
        assert_true(filled.data[texel * 4] >= 1)
        assert_true(filled.data[texel * 4] <= 5)
    # The last mip level has no dark in it.
    var chain = fill_gutters(map, True)
    assert_equal(chain.levels, 4)
    assert_true(chain.data[chain.offsets[3]] >= 1)


def test_gutters_of_an_odd_map() raises:
    """Three texels go into one, and nothing covered stays black."""
    var data = List[Float32](length=5 * 3 * 4, fill=0)
    data[(2 * 5 + 4) * 4 + 1] = 2
    data[(2 * 5 + 4) * 4 + 3] = 1
    var filled = fill_gutters(float_texture(5, 3, data^, alpha=IGNORED))
    for texel in range(15):
        assert_almost_equal(filled.data[texel * 4 + 1], 2, atol=1e-6)
    var bare = List[Float32](length=16, fill=0)
    bare[0] = 9
    var black = fill_gutters(float_texture(2, 2, bare^, alpha=IGNORED))
    assert_equal(black.data[0], 0)


def test_what_is_empty_has_no_seams() raises:
    var scene = Scene()
    var assets = Assets()
    assert_equal(len(find_seams(scene, assets, List[Int]())), 0)
    var nothing = BufferGeometry()
    nothing.set_attribute("position", BufferAttribute(List[Float32](), 3))
    nothing.set_attribute(UV, BufferAttribute(List[Float32](), 2))
    add(scene, assets, nothing^)
    assert_equal(len(find_seams(scene, assets, [0])), 0)


def test_a_mesh_with_no_index_has_the_same_seams() raises:
    assert_equal(len(seams_of(tube(16, 3).to_non_indexed())), 3)


def quad(
    points: List[Float32], uv: List[Float32], normals: List[Float32]
) raises -> BufferGeometry:
    """Return two triangles of their own six corners."""
    var out = BufferGeometry()
    out.set_attribute("position", BufferAttribute(points.copy(), 3))
    out.set_attribute(UV, BufferAttribute(uv.copy(), 2))
    if len(normals) > 0:
        out.set_attribute(NORMAL, BufferAttribute(normals.copy(), 3))
    return out^


def test_both_ends_of_a_seam_must_agree() raises:
    """Two triangles share the edge from (1, 0) to (0, 1), at two places of
    the map. The normals agree at its first end, then at neither."""
    # fmt: off
    var points: List[Float32] = [
        0, 0, 0, 1, 0, 0, 0, 1, 0,
        1, 1, 0, 0, 1, 0, 1, 0, 0,
    ]
    var uv: List[Float32] = [
        0, 0, 0.4, 0, 0, 0.4,
        1, 1, 0.6, 1, 1, 0.6,
    ]
    var flat: List[Float32] = [
        0, 0, 1, 0, 0, 1, 0, 0, 1,
        0, 0, 1, 0, 0, 1, 0, 0, 1,
    ]
    # fmt: on
    assert_equal(len(seams_of(quad(points, uv, flat))), 1)
    var bent = flat.copy()
    # The corner at (0, 1) of the second triangle leans away.
    bent[12] = 1
    bent[14] = 0
    assert_equal(len(seams_of(quad(points, uv, bent))), 0)
    # No normal on one side agrees with any normal.
    bent[12] = 0
    assert_equal(len(seams_of(quad(points, uv, bent))), 1)
    # A triangle whose first two corners meet has an edge of no length, and
    # the edges that are left are one edge, twice.
    var sharp: List[Float32] = [0, 0, 0, 0, 0, 0, 0, 1, 0]
    var strip = quad(sharp, [0, 0, 0.5, 0, 0, 0.5], List[Float32]())
    var seams = seams_of(strip^)
    assert_equal(len(seams), 1)
    assert_equal(abs(seams[0].ax - seams[0].cx), 0.5)


def test_a_seam_on_the_edges_of_a_map_reads_inside_it() raises:
    """Half of the texels a filter reads at u = 0 and at u = 1 are outside
    of the map, and read as black. So each side reads half of its color, 0.5
    and 1.5, and the solver keeps its texels between those."""
    var map = stitch_seams(two_sides(), [Seam(0, 0, 0, 1, 1, 0, 1, 1)])
    for y in range(4):
        var left = map.data[(y * 8) * 4]
        var right = map.data[(y * 8 + 7) * 4]
        assert_true(right - left < 0.2)
        assert_true(left >= 1)
        assert_true(right <= 1.5)
        assert_equal(map.data[(y * 8 + 1) * 4], 1)
        assert_equal(map.data[(y * 8 + 6) * 4], 3)


def test_gutters_of_a_column_and_of_one_texel() raises:
    """Each level halves the height alone until one texel is left."""
    var data = List[Float32](length=4 * 4, fill=0)
    data[0] = 3
    data[3] = 1
    var filled = fill_gutters(float_texture(1, 4, data^, alpha=IGNORED))
    for texel in range(4):
        assert_equal(filled.data[texel * 4], 3)
    var dot: List[Float32] = [7, 0, 0, 1]
    var same = fill_gutters(float_texture(1, 1, dot^, alpha=IGNORED))
    assert_equal(same.data[0], 7)


def test_what_cannot_be_filled_is_refused() raises:
    var bytes = Texture()
    with assert_raises(contains="gutters to fill must hold floats"):
        _ = fill_gutters(bytes)
    with assert_raises(contains="seams to stitch must hold floats"):
        _ = stitch_seams(bytes, [])
    with assert_raises(contains="iterations are negative"):
        _ = stitch_seams(two_sides(), [], -1)
    with assert_raises(contains="near its map"):
        _ = stitch_seams(two_sides(), [Seam(0, 0, 0, 1e9, 0, 0, 0, 1)])


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
