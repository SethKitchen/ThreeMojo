# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Tests for `renderers.light_probe_voxel_baker`, three.js r188's
`LightProbeGridVoxelBaker`: the voxels it fills, the probes in open air,
and the light of scenes that can be worked out by hand."""

from _cube_faces import solid
from core.assets import Assets
from core.background import color_background, cube_background
from core.layers import Layers
from core.object3d import Object3D
from core.scene import Scene
from geometries.box import box
from lights.light import directional_light, point_light
from lights.light_probe_grid import LightProbeGrid
from materials.material import BASIC, LAMBERT, Material, STANDARD
from materials.nodes import COLOR_NODE, NodeGraph
from math.vector3 import Vector3
from objects.mesh import Mesh
from render.cube_texture import CubeTexture
from render.framebuffer import Color, FloatColor
from render.srgb import SRGB, srgb_to_linear
from render.texture import NEAREST, REPEAT, Texture
from renderers.light_probe_voxel_baker import (
    LightProbeGridVoxelBaker,
    VoxelBox,
    fibonacci_ray,
)
from std.math import asin, pi
from std.testing import (
    TestSuite,
    assert_almost_equal,
    assert_equal,
    assert_false,
    assert_raises,
    assert_true,
)
from units.si import Length, METER


comptime WHITE = Color(255, 255, 255)
comptime DARK = FloatColor(0, 0, 0, 1)
comptime PI = Float32(pi)


def meters(value: Float32) -> Length:
    """Return a length."""
    return Length(value, METER)


def a_grid(probes: Int = 1, y: Float32 = 0) raises -> LightProbeGrid:
    """Return a grid four meters a side, with `probes` along each axis."""
    return LightProbeGrid(
        meters(4),
        meters(4),
        meters(4),
        probes,
        probes,
        probes,
        Vector3(0, y, 0),
    )


def floor_box(emissive: FloatColor = DARK) -> VoxelBox:
    """Return a gray slab under the middle of the grid, whose voxels end
    1.25 below it."""
    return VoxelBox(
        Vector3(0, -1.55, 0),
        Vector3(8, 0.5, 8),
        FloatColor(0.25, 0.25, 0.25, 1),
        emissive,
    )


def show(
    mut scene: Scene, mut assets: Assets, material: Material, layer: Int = 0
) raises:
    """Add a box one meter a side at the middle."""
    var node = Object3D()
    node.layers = Layers()
    node.layers.set(layer)
    scene.add_mesh(
        Mesh(
            assets.geometries.add(box(meters(1), meters(1), meters(1))),
            assets.materials.add(material),
            scene.add(node^),
        )
    )
    scene.update()


def bake(mut baker: LightProbeGridVoxelBaker, mut grid: LightProbeGrid) raises:
    """Do every step of a bake."""
    while baker.baking:
        baker.step(grid)


def test_the_rays_are_even_and_unit() raises:
    var sum = Vector3(0, 0, 0)
    for ray in range(256):
        var way = fibonacci_ray(3, ray, 256, 1)
        assert_almost_equal(way.length(), 1, atol=1e-5)
        sum = sum + way
    assert_almost_equal(sum.length() / 256, 0, atol=0.01)


def test_the_voxels_cover_the_grid_and_one_more() raises:
    var baker = LightProbeGridVoxelBaker(a_grid())
    # Four meters over 128, and one voxel at each end.
    assert_equal(baker.count_x, 130)
    assert_equal(baker.count_y, 130)
    assert_equal(baker.count_z, 130)
    assert_almost_equal(baker.voxel_size.to(METER), 4.0 / 128)


def test_a_scene_fills_voxels_with_its_colors() raises:
    """A voxel holds the square root of its color. The colors are three.js's
    `voxelizeScene`: a metal keeps 0.3 of its color, and an unlit material
    is black and gives its color."""
    var grid = a_grid(2)
    var scene = Scene()
    var assets = Assets()
    show(
        scene,
        assets,
        Material(Color(188, 0, 0), kind=STANDARD, metalness=1),
    )
    var baker = LightProbeGridVoxelBaker(grid, voxel_size=meters(0.25))
    baker.voxelize_scene(grid, scene, assets)
    assert_equal(baker.triangles, 12)
    # The box's face at x = 0.5 is on voxel (0.5 + 2.25) / 0.25 = 11.
    var at = baker._slot(Vector3(0.55, 0.1, 0.1)).value() * 4
    assert_equal(at, baker._at(11, 9, 9) * 4)
    var red = Float32(srgb_to_linear(Float32(188) / 255) * 0.3)
    assert_equal(baker.voxels[at + 3], 255)
    assert_almost_equal((Float32(baker.voxels[at]) / 255) ** 2, red, atol=0.005)
    assert_equal(baker.voxels[at + 1], 0)
    # The box is hollow, and there is air outside.
    assert_equal(baker.voxels[baker._at(9, 9, 9) * 4 + 3], 0)
    assert_equal(baker.voxels[3], 0)
    assert_equal(len(baker.emissive), 0)
    # Again, with a lamp of the same shape in the place of the metal.
    assets.materials.materials[0] = Material(WHITE, kind=BASIC)
    baker.voxelize_scene(grid, scene, assets)
    assert_equal(baker.voxels[at], 0)
    assert_equal(baker.voxels[at + 3], 255)
    assert_almost_equal(baker.emissive[at // 4 * 3], 1, atol=1e-5)
    # On another layer it is not read.
    var other = Layers()
    other.mask = 2
    baker.voxelize_scene(grid, scene, assets, other)
    assert_equal(baker.triangles, 0)
    assert_equal(baker.voxels[at + 3], 0)


def test_a_map_is_read_as_the_renderer_reads_its_alpha() raises:
    """An opaque material's map with no alpha is solid, and a transparent
    one's is not."""
    var grid = a_grid()
    var scene = Scene()
    var assets = Assets()
    var clear = assets.textures.add(
        Texture(1, 1, [255, 255, 255, 0], REPEAT, NEAREST, SRGB, False)
    )
    show(scene, assets, Material(WHITE, kind=LAMBERT, map=clear))
    var baker = LightProbeGridVoxelBaker(grid, voxel_size=meters(0.5))
    baker.voxelize_scene(grid, scene, assets)
    assert_equal(baker.triangles, 12)
    assets.materials.materials[0].transparent = True
    baker.voxelize_scene(grid, scene, assets)
    assert_equal(baker.triangles, 0)


def test_long_triangles_leave_no_hole() raises:
    """Three rotations of one thin triangle fill the same voxels: the rows
    go from its longest edge."""
    var baker = LightProbeGridVoxelBaker(a_grid(), voxel_size=meters(0.25))
    var corners = [
        Vector3(-1.9, 0.1, 0.1),
        Vector3(1.9, 0.1, 0.1),
        Vector3(1.8, 0.9, 0.1),
    ]
    var count = baker.count_x * baker.count_y * baker.count_z
    for turn in range(3):
        var sums = List[Float32](length=count * 7, fill=0)
        baker._fill_triangle(
            sums,
            corners[turn],
            corners[(turn + 1) % 3],
            corners[(turn + 2) % 3],
            SIMD[DType.float32, 8](1),
        )
        for x in range(1, 16):
            assert_true(sums[baker._at(x, 9, 9) * 7 + 6] > 0)


def test_an_even_sky_fills_the_first_term_alone() raises:
    """No voxel is solid. Light of L from everywhere projects to
    L * 0.282095 * 4 pi, and lights a surface with pi L."""
    var grid = a_grid()
    var scene = Scene()
    var assets = Assets()
    scene.background = color_background(Color(188, 188, 188))
    scene.update()
    var shade = srgb_to_linear(Float32(188) / 255)
    var baker = LightProbeGridVoxelBaker(grid, voxel_size=meters(1))
    assert_equal(baker.progress(), 0)
    baker.step(grid)
    baker.start_bake(scene, assets)
    bake(baker, grid)
    assert_true(baker.done)
    assert_equal(baker.progress(), 1)
    assert_almost_equal(
        grid.probes[0].coefficient(0).x,
        Float32(0.282095 * 4 * pi) * shade,
        atol=1e-3,
    )
    var up = grid.irradiance_at(Vector3(0, 0, 0), Vector3(0, 1, 0))
    assert_almost_equal(up.y, PI * shade, atol=0.02)
    # A cube background, and a cube of the caller's own.
    var faces = List[Texture]()
    var others = List[Texture]()
    for _ in range(6):
        faces.append(solid(2, WHITE))
        others.append(solid(2, Color(0, 255, 0)))
    scene.background = cube_background(
        assets.cube_textures.add(CubeTexture(faces^))
    )
    baker.start_bake(scene, assets)
    bake(baker, grid)
    up = grid.irradiance_at(Vector3(0, 0, 0), Vector3(0, 1, 0))
    assert_almost_equal(up.x, PI, atol=0.02)
    baker.start_bake(scene, assets, CubeTexture(others^))
    bake(baker, grid)
    up = grid.irradiance_at(Vector3(0, 0, 0), Vector3(0, 1, 0))
    assert_almost_equal(up.x, 0, atol=1e-6)
    assert_almost_equal(up.y, PI, atol=0.02)
    # A background node replaces the background, and light above one is
    # kept.
    var graph = NodeGraph()
    graph.set_output(COLOR_NODE, graph.vec3(2, 0, 0))
    scene.background_node = assets.programs.add(graph.compile())
    baker.start_bake(scene, assets)
    bake(baker, grid)
    up = grid.irradiance_at(Vector3(0, 0, 0), Vector3(0, 1, 0))
    assert_almost_equal(up.x, 2 * PI, atol=0.04)
    assert_almost_equal(up.y, 0, atol=1e-6)


def under_the_sun(
    boxes: List[VoxelBox], bounces: Int, casts: Bool = True
) raises -> LightProbeGrid:
    """Return a grid of one probe baked under a sun of two, straight up."""
    var grid = a_grid()
    var scene = Scene()
    var assets = Assets()
    var high = Object3D()
    high.set_position(0, 3, 0)
    var over = scene.add(high^)
    scene.add_light(point_light(WHITE, over, 100))
    scene.add_light(directional_light(WHITE, over, 2))
    scene.lights[1].cast_shadow = casts
    scene.update()
    var baker = LightProbeGridVoxelBaker(
        grid, voxel_size=meters(0.25), rays=512, bounces=bounces
    )
    baker.voxelize_boxes(grid, boxes)
    baker.start_bake(scene, assets)
    bake(baker, grid)
    return grid^


def test_the_sun_lights_the_floor_a_probe_sees() raises:
    """A floor of color a under a sun of E sends a E / pi to the probe. The
    first term is that times 0.282095 and the angle the floor covers, seen
    from 1.25 above its square of 4.5 a side."""
    var grid = under_the_sun([floor_box()], 0)
    var half = 2.25 * 2.25
    var h = 1.25 * 1.25
    var angle = 4 * asin(half / (half + h))
    var expected = Float32(0.25 * 2 / pi * 0.282095 * angle)
    assert_almost_equal(
        grid.probes[0].coefficient(0).x, expected, atol=Float64(expected) * 0.03
    )
    # A gray roof that casts no shadow is dark in the first pass: the sun
    # is on its other side. The bounce lights it from the floor.
    var gray = VoxelBox(
        Vector3(0, 1.5, 0),
        Vector3(8, 0.5, 8),
        FloatColor(0.25, 0.25, 0.25, 1),
        DARK,
    )
    var once = under_the_sun([floor_box(), gray], 0, False)
    var twice = under_the_sun([floor_box(), gray], 1, False)
    assert_true(
        twice.probes[0].coefficient(0).x
        > once.probes[0].coefficient(0).x * 1.08
    )
    # A roof above the probe stops the sun when the sun casts a shadow.
    var roof = VoxelBox(
        Vector3(0, 1.5, 0), Vector3(8, 0.5, 8), FloatColor(0, 0, 0, 1), DARK
    )
    var shaded = under_the_sun([floor_box(), roof], 0)
    assert_equal(shaded.probes[0].coefficient(0).x, 0)
    var through = under_the_sun([floor_box(), roof], 0, False)
    assert_almost_equal(
        through.probes[0].coefficient(0).x,
        expected,
        atol=Float64(expected) * 0.03,
    )


def test_a_box_that_glows_lights_a_probe() raises:
    """With no light in the scene, the glow is all there is. A box outside
    of the voxels fills none."""
    var grid = a_grid()
    var scene = Scene()
    scene.update()
    var baker = LightProbeGridVoxelBaker(
        grid, voxel_size=meters(0.25), rays=512, bounces=0
    )
    var far = VoxelBox(
        Vector3(0, -9, 0), Vector3(1, 1, 1), FloatColor(1, 1, 1, 1), DARK
    )
    baker.voxelize_boxes(grid, [far, floor_box(FloatColor(0, 3, 0, 1))])
    baker.start_bake(scene, Assets())
    bake(baker, grid)
    # The floor fills most of the lower half: a ceiling there takes nearly
    # three pi.
    var down = grid.irradiance_at(Vector3(0, 0, 0), Vector3(0, -1, 0))
    assert_true(down.y > 0.6 * 3 * PI and down.y < 1.1 * 3 * PI)
    assert_equal(down.x, 0)
    baker.voxelize_boxes(grid, [far])
    for voxel in range(len(baker.voxels)):
        assert_equal(baker.voxels[voxel], 0)


def test_a_probe_in_a_wall_takes_its_neighbors_light() raises:
    """The lower layer of probes is in the floor. It copies the layer above,
    one round for each layer."""
    var grid = a_grid(2)
    var scene = Scene()
    scene.background = color_background(WHITE)
    scene.update()
    var baker = LightProbeGridVoxelBaker(
        grid, voxel_size=meters(0.25), bounces=0, layers_per_step=1
    )
    var slab = VoxelBox(
        Vector3(0, -1.5, 0), Vector3(8, 1.5, 8), FloatColor(0, 0, 0, 1), DARK
    )
    baker.voxelize_boxes(grid, [slab])
    assert_equal(baker.valid_probes(), 4)
    baker.start_bake(scene, Assets())
    baker.step(grid)
    assert_almost_equal(baker.progress(), 0.5)
    assert_true(baker.baking)
    baker.step(grid)
    assert_false(baker.baking)
    # Four lit ones: one above, two past an edge, one past a corner.
    var sum = Float32(0)
    var weights = Float32(0)
    for i in range(2):
        for k in range(2):
            var way = Float32(1 + i + k)
            sum += grid.probes[grid.index(i, 1, k)].coefficient(0).x / way
            weights += 1 / way
    assert_almost_equal(
        grid.probes[grid.index(0, 0, 0)].coefficient(0).x,
        sum / weights,
        atol=1e-5,
    )
    # With every voxel solid, no probe is lit and none can be filled.
    var all = VoxelBox(
        Vector3(0, 0, 0), Vector3(9, 9, 9), FloatColor(1, 1, 1, 1), DARK
    )
    baker.voxelize_boxes(grid, [all])
    baker.start_bake(scene, Assets())
    bake(baker, grid)
    assert_equal(grid.probes[7].coefficient(0).x, 0)


def test_a_seed_tells_the_inside_from_the_outside() raises:
    """A floor across the voxels parts the air. The seed is above it."""
    var grid = a_grid(4)
    var baker = LightProbeGridVoxelBaker(
        grid, voxel_size=meters(0.25), seeds=[Vector3(0, 50, 0)]
    )
    var sheet = VoxelBox(
        Vector3(0, 0.1, 0), Vector3(9, 0.01, 9), FloatColor(1, 1, 1, 1), DARK
    )
    baker.voxelize_boxes(grid, [sheet])
    assert_equal(baker.valid_probes(), 32)
    assert_true(baker.valid[grid.index(0, 2, 0)])
    assert_false(baker.valid[grid.index(0, 1, 0)])
    baker.seeds = [Vector3(0, 0.1, 0)]
    with assert_raises(contains="must be in open air"):
        baker.update_probe_validity(grid)
    baker.seeds = List[Vector3]()
    baker.update_probe_validity(grid)
    assert_equal(baker.valid_probes(), 64)


def test_a_point_outside_of_the_voxels_has_no_voxel() raises:
    """The voxels go one past the grid, to three meters from its middle."""
    var baker = LightProbeGridVoxelBaker(a_grid(), voxel_size=meters(1))
    assert_true(Bool(baker._slot(Vector3(-2.9, 2.9, 2.9))))
    for axis in range(3):
        for side in [Float32(-3.1), Float32(3.1)]:
            var point = Vector3(
                side if axis == 0 else Float32(0),
                side if axis == 1 else Float32(0),
                side if axis == 2 else Float32(0),
            )
            assert_false(Bool(baker._slot(point)))
    # A triangle across an edge fills the voxels it is in.
    var count = baker.count_x * baker.count_y * baker.count_z
    var sums = List[Float32](length=count * 7, fill=0)
    baker._fill_triangle(
        sums,
        Vector3(0.5, 0.5, 0.5),
        Vector3(9, 0.5, 0.5),
        Vector3(9, 0.9, 0.5),
        SIMD[DType.float32, 8](1),
    )
    var filled = 0
    for voxel in range(count):
        if sums[voxel * 7 + 6] > 0:
            filled += 1
    assert_equal(filled, 3)


def test_boxes_fill_only_the_voxels_they_are_in() raises:
    var grid = a_grid()
    var baker = LightProbeGridVoxelBaker(grid, voxel_size=meters(1))
    baker.voxelize_boxes(grid, List[VoxelBox]())
    assert_equal(baker.valid_probes(), 1)
    assert_equal(len(baker.emissive), 0)
    # In open air, a seed reaches every voxel, the lowest ones too.
    baker.seeds = [Vector3(0, 0, 0)]
    for reached in baker._reach_air():
        assert_true(reached)
    baker.seeds = List[Vector3]()
    var gray = FloatColor(0.25, 0.25, 0.25, 1)
    # Boxes beside the voxels and behind them fill none. The color a box
    # gives can be red alone or blue alone.
    for away in [Vector3(9, 0, 0), Vector3(0, 0, 9)]:
        for glow in [FloatColor(2, 0, 0, 1), FloatColor(0, 0, 2, 1)]:
            baker.voxelize_boxes(
                grid, [VoxelBox(away, Vector3(1, 1, 1), gray, glow)]
            )
            assert_true(len(baker.emissive) > 0)
            for voxel in range(len(baker.voxels)):
                assert_equal(baker.voxels[voxel], 0)


def test_a_thin_floor_is_as_bright_as_a_thick_one() raises:
    """A floor of one voxel has air on both sides, so the voxels around it
    have no slope. The side the ray came to gives the normal."""
    var thin = VoxelBox(
        Vector3(0, -1.3, 0),
        Vector3(8, 0.01, 8),
        FloatColor(0.25, 0.25, 0.25, 1),
        DARK,
    )
    var one = under_the_sun([thin], 0)
    var other = under_the_sun([floor_box()], 0)
    assert_true(one.probes[0].coefficient(0).x > 0)
    assert_almost_equal(
        one.probes[0].coefficient(0).x,
        other.probes[0].coefficient(0).x,
        atol=1e-5,
    )


def test_a_hidden_sun_gives_no_light() raises:
    """The first sun that is shown is the one the baker reads."""
    var scene = Scene()
    var dark = Object3D()
    dark.set_position(0, 3, 0)
    dark.visible = False
    var bright = Object3D()
    bright.set_position(3, 0, 0)
    scene.add_light(directional_light(WHITE, scene.add(dark^), 5))
    var side = scene.add(bright^)
    scene.add_light(directional_light(WHITE, side, 2))
    scene.update()
    var baker = LightProbeGridVoxelBaker(a_grid(), voxel_size=meters(1))
    baker.start_bake(scene, Assets())
    assert_almost_equal(baker._sun.x, 2, atol=1e-6)
    assert_almost_equal(baker._toward_sun.x, 1, atol=1e-6)


def test_a_sun_at_its_target_is_straight_up() raises:
    var grid = a_grid()
    var scene = Scene()
    var at = scene.add(Object3D())
    scene.add_light(directional_light(WHITE, at, 2, at))
    scene.update()
    var baker = LightProbeGridVoxelBaker(grid, voxel_size=meters(1))
    baker.start_bake(scene, Assets())
    assert_equal(baker._toward_sun.y, 1)
    # A moved grid takes its voxels along.
    var moved = a_grid(1, 10)
    baker.step(moved)
    assert_almost_equal(baker._low.y, 7)


def test_what_cannot_be_baked_is_refused() raises:
    var grid = a_grid()
    with assert_raises(contains="needs a ray"):
        _ = LightProbeGridVoxelBaker(grid, rays=0)
    with assert_raises(contains="cannot be negative"):
        _ = LightProbeGridVoxelBaker(grid, bounces=-1)
    with assert_raises(contains="needs a layer"):
        _ = LightProbeGridVoxelBaker(grid, layers_per_step=0)
    with assert_raises(contains="size must be positive"):
        _ = LightProbeGridVoxelBaker(grid, voxel_size=meters(0))
    with assert_raises(contains="more than this port holds"):
        _ = LightProbeGridVoxelBaker(grid, voxel_size=meters(0.001))
    var baker = LightProbeGridVoxelBaker(grid, voxel_size=meters(1))
    with assert_raises(contains="cannot change its resolution"):
        baker.voxelize_boxes(a_grid(2), [])
    # As many probes, in other layers.
    with assert_raises(contains="cannot change its resolution"):
        var row = LightProbeGrid(
            meters(4), meters(4), meters(4), 4, 1, 1, Vector3(0, 0, 0)
        )
        var column = LightProbeGrid(
            meters(4), meters(4), meters(4), 1, 4, 1, Vector3(0, 0, 0)
        )
        var along = LightProbeGridVoxelBaker(row, voxel_size=meters(1))
        along.voxelize_boxes(column, [])


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
