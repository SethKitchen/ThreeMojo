# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Tests for `renderers.light_mapper`, three.js r188's `LightMapper`: which
texels a sample reaches, what the padding holds, and the noise and the
surface kept for a denoiser. The expected numbers are worked by hand from
three.js's shaders. `assets/light_mapper/three_light_mapper.mjs` writes what
three.js bakes with its `lights` option to `three.json`."""

from core.assets import Assets
from core.buffer_attribute import BufferAttribute
from core.buffer_geometry import (
    BufferGeometry,
    MaterialIndex,
    NORMAL,
    POSITION,
    UV1,
)
from core.object3d import NodeId, Object3D
from core.scene import Scene
from geometries.plane import plane
from lights.light import (
    directional_light,
    hemisphere_light,
    point_light,
    spot_light,
)
from lights.shadow import BASIC_SHADOW_MAP, ShadowCascade
from loaders.json import parse_json
from materials.material import (
    BACK_SIDE,
    DOUBLE_SIDE,
    FRONT_SIDE,
    LAMBERT,
    Material,
    Side,
)
from math.vector3 import Vector3
from objects.mesh import Mesh
from render.framebuffer import Color
from render.texture import UV_CHANNEL_1
from renderers.light_mapper import (
    BakePoint,
    IrradianceSource,
    LightMapper,
    bake_lights,
    light_map_charts,
)
from renderers.renderer import Renderer
from std.testing import (
    TestSuite,
    assert_almost_equal,
    assert_equal,
    assert_false,
    assert_raises,
    assert_true,
)
from units.si import DEGREE, METER, RADIAN, Angle, Length


comptime SIZE = 16


struct Places(IrradianceSource):
    """Lights each point by where it is, and counts what it is asked."""

    var begun: Int

    def __init__(out self):
        """Count from zero."""
        self.begun = 0

    def begin_sample(mut self):
        """Count a sample."""
        self.begun += 1

    def irradiance(self, point: BakePoint) raises -> Vector3:
        """Return the point's place."""
        return point.position


struct Flicker(IrradianceSource):
    """Lights every point with one on each fourth sample, and shows the
    normal's height in green and the face's in blue."""

    def __init__(out self):
        """Hold nothing."""
        pass

    def begin_sample(mut self):
        """Do nothing."""
        pass

    def irradiance(self, point: BakePoint) raises -> Vector3:
        """Return one or zero."""
        var on = Float32(1) if point.sample % 4 == 0 else Float32(0)
        return Vector3(on, on, on)


struct Normals(IrradianceSource):
    """Lights each point with its normal and its face's."""

    def __init__(out self):
        """Hold nothing."""
        pass

    def begin_sample(mut self):
        """Do nothing."""
        pass

    def irradiance(self, point: BakePoint) raises -> Vector3:
        """Return the two heights and the row."""
        return Vector3(point.normal.z, point.face_normal.z, Float32(point.row))


def a_square(low: Float32, high: Float32) raises -> BufferGeometry:
    """Return a unit square that faces positive z, on the part of the light
    map from `low` to `high` each way."""
    var geometry = BufferGeometry()
    geometry.set_attribute(
        POSITION, BufferAttribute([0, 0, 0, 1, 0, 0, 1, 1, 0, 0, 1, 0], 3)
    )
    geometry.set_attribute(
        NORMAL, BufferAttribute([0, 0, 2, 0, 0, 2, 0, 0, 2, 0, 0, 2], 3)
    )
    geometry.set_attribute(
        UV1,
        BufferAttribute([low, low, high, low, high, high, low, high], 2),
    )
    geometry.set_index([0, 1, 2, 0, 2, 3])
    return geometry^


def show(
    mut scene: Scene,
    mut assets: Assets,
    var geometry: BufferGeometry,
    side: Side = FRONT_SIDE,
) raises -> Int:
    """Add a white mesh, and return its place in the scene."""
    var material = Material(Color(255, 255, 255), kind=LAMBERT, side=side)
    var node = scene.add(Object3D())
    scene.add_mesh(
        Mesh(
            assets.geometries.add(geometry^),
            assets.materials.add(material),
            node,
        )
    )
    scene.update()
    return len(scene.meshes) - 1


def test_a_texel_holds_the_average_of_its_samples() raises:
    var scene = Scene()
    var assets = Assets()
    var mesh = show(scene, assets, a_square(0.25, 0.75))
    var mapper = LightMapper(SIZE)
    var source = Places()
    mapper.add_object(scene, assets, mesh)
    mapper.update(scene, assets, source, 64)
    assert_equal(mapper.samples, 64)
    assert_equal(source.begun, 64)
    var map = mapper.texture()
    assert_true(map.channel == UV_CHANNEL_1)
    # The texel's center is at u = 6.5 / 16 and v = 9.5 / 16. A sample moves
    # it by less than half a texel, and the average comes back to it.
    var seen = map.sample(6.5 / 16, 9.5 / 16)
    assert_almost_equal(seen.r, (6.5 / 16 - 0.25) * 2, atol=0.01)
    assert_almost_equal(seen.g, (9.5 / 16 - 0.25) * 2, atol=0.01)
    var texels = mapper.pixels()
    # A covered texel, one step of padding, two steps, and one too far. The
    # square starts at column four, and row twelve from the top ends it.
    assert_equal(texels[(6 * SIZE + 4) * 4 + 3], 1)
    var padded = mapper.pixels()
    assert_equal(padded[(6 * SIZE + 1) * 4 + 3], 0)
    assert_true(padded[(6 * SIZE + 2) * 4 + 1] > 0.5)
    assert_equal(padded[(6 * SIZE + 0) * 4 + 1], 0)


def test_one_sample_draws_each_texel_once() raises:
    """The square's diagonal crosses texel centers: a shared edge belongs
    to one triangle. The first sample moves the square by zero across and a
    sixth of a texel down."""
    var scene = Scene()
    var assets = Assets()
    var mesh = show(scene, assets, a_square(0.25, 0.75))
    # Another one turned over on the map, which three.js draws too.
    var turned = a_square(0.25, 0.75)
    turned.set_index([0, 2, 1, 0, 3, 2])
    var over = show(scene, assets, turned^)
    for which in [mesh, over]:
        var mapper = LightMapper(SIZE)
        var source = Places()
        mapper.add_object(scene, assets, which)
        mapper.update(scene, assets, source)
        var covered = 0
        for texel in range(SIZE * SIZE):
            var count = mapper._sums[texel * 4 + 3]
            assert_true(count <= 1)
            covered += Int(count)
        assert_equal(covered, 64)


def test_a_back_sided_mesh_turns_its_normal() raises:
    var scene = Scene()
    var assets = Assets()
    var front = show(scene, assets, a_square(0, 1))
    var back = show(scene, assets, a_square(0, 1), BACK_SIDE)
    var heights: List[Float32] = [1, -1]
    for which in [front, back]:
        var mapper = LightMapper(SIZE)
        var source = Normals()
        mapper.add_object(scene, assets, which)
        mapper.update(scene, assets, source)
        var texels = mapper.pixels()
        assert_almost_equal(texels[(3 * SIZE + 3) * 4], heights[which])
        assert_almost_equal(texels[(3 * SIZE + 3) * 4 + 1], 1)
        # Row three from the top is row twelve from the bottom.
        assert_almost_equal(texels[(3 * SIZE + 3) * 4 + 2], 12)


def test_a_flat_triangle_and_a_missing_normal_bake() raises:
    """A triangle of no size on the map covers no texel, and one of no size
    in the world has a face with no normal."""
    var scene = Scene()
    var assets = Assets()
    var line = a_square(0.5, 0.5)
    var mesh = show(scene, assets, line^)
    var bare = BufferGeometry()
    bare.set_attribute(
        POSITION, BufferAttribute([0, 0, 0, 0, 0, 0, 0, 0, 0], 3)
    )
    bare.set_attribute(UV1, BufferAttribute([0, 0, 1, 0, 0, 1], 2))
    var point = show(scene, assets, bare^)
    var mapper = LightMapper(SIZE)
    var source = Normals()
    mapper.add_object(scene, assets, mesh)
    mapper.update(scene, assets, source)
    assert_equal(mapper._sums[(7 * SIZE + 7) * 4 + 3], 0)
    var second = LightMapper(SIZE)
    second.add_object(scene, assets, point)
    second.update(scene, assets, source)
    # The lower left of the map, three rows up.
    var at = ((SIZE - 4) * SIZE + 3) * 4
    assert_equal(second._sums[at + 3], 1)
    assert_equal(second._sums[at], 0)
    assert_equal(second._sums[at + 1], 0)


def test_the_variance_is_that_of_the_mean() raises:
    """A quarter of the samples are one: the variance of a sample is
    3 / 16, and three.js divides it by one less than the count."""
    var scene = Scene()
    var assets = Assets()
    var mesh = show(scene, assets, a_square(0.25, 0.75))
    var mapper = LightMapper(SIZE, variance=True)
    var source = Flicker()
    mapper.add_object(scene, assets, mesh)
    mapper.update(scene, assets, source, 16)
    var noise = mapper.variance_texture()
    var inside = (7 * SIZE + 7) * 4
    assert_almost_equal(noise.data[inside], 3.0 / 16 / 15, atol=1e-6)
    assert_equal(noise.data[0], -1)
    assert_almost_equal(mapper.pixels()[inside], 0.25)
    # A new bake forgets the old one.
    mapper.reset()
    assert_equal(mapper.samples, 0)
    mapper.update(scene, assets, source)
    assert_almost_equal(mapper.pixels()[inside], 1)
    assert_equal(mapper.variance_texture().data[inside], 0)


def test_the_guides_hold_the_surface_and_its_chart() raises:
    var scene = Scene()
    var assets = Assets()
    var first = show(scene, assets, a_square(0, 0.5))
    var second = show(scene, assets, a_square(0.5, 1))
    var mapper = LightMapper(SIZE, guides=True)
    var source = Places()
    mapper.add_object(scene, assets, first)
    mapper.update(scene, assets, source, 2)
    mapper.add_object(scene, assets, second)
    mapper.update(scene, assets, source)
    var places = mapper.position_texture()
    var normals = mapper.normal_texture()
    # Lower left, and upper right.
    var low = (13 * SIZE + 2) * 4
    var high = (2 * SIZE + 13) * 4
    assert_almost_equal(places.data[low], 2.5 / 8)
    assert_almost_equal(places.data[low + 1], 2.5 / 8)
    assert_equal(places.data[low + 3], 1)
    assert_equal(places.data[high + 3], 2)
    assert_almost_equal(normals.data[high + 2], 1)
    assert_equal(places.data[(2 * SIZE + 2) * 4 + 3], 0)
    mapper.reset()
    mapper.update(scene, assets, source, 0)
    assert_equal(mapper.position_texture().data[low + 3], 1)


def test_vertices_join_a_chart_by_place_and_by_triangle() raises:
    """Three.js's `computeCharts`: two triangles that share a place on the
    map are one chart, and a third far from them is another."""
    var geometry = BufferGeometry()
    geometry.set_attribute(
        POSITION, BufferAttribute(List[Float32](length=27, fill=0), 3)
    )
    geometry.set_attribute(
        UV1,
        BufferAttribute(
            [0, 0, 1, 0, 0, 1, 5, 5, 6, 5, 5, 6, 1, 0, 1, 1, 0, 1], 2
        ),
    )
    var charts = light_map_charts(geometry)
    var expected = [0, 0, 0, 1, 1, 1, 0, 0, 0]
    for at in range(9):
        assert_equal(charts[at], expected[at])


def test_a_mesh_of_many_materials_bakes_its_groups() raises:
    var scene = Scene()
    var assets = Assets()
    var geometry = a_square(0, 1)
    geometry.add_group(0, 3, MaterialIndex(0))
    geometry.add_group(3, 3, MaterialIndex(1))
    geometry.add_group(3, 3, MaterialIndex(7))
    var mesh = show(scene, assets, geometry^)
    var white = scene.meshes[mesh].material
    var back = assets.materials.add(
        Material(Color(255, 255, 255), kind=LAMBERT, side=BACK_SIDE)
    )
    scene.meshes[mesh].materials = [white, back]
    var mapper = LightMapper(SIZE)
    var source = Normals()
    mapper.add_object(scene, assets, mesh)
    mapper.update(scene, assets, source)
    var texels = mapper.pixels()
    # Right of the diagonal is the first group.
    assert_almost_equal(texels[(12 * SIZE + 12) * 4], 1)
    assert_almost_equal(texels[(3 * SIZE + 3) * 4], -1)
    # A draw range cuts the second group off.
    var id = scene.meshes[mesh].geometry
    assets.geometries.geometries[id.value].set_draw_range(0, 3)
    mapper.reset()
    mapper.update(scene, assets, source)
    assert_equal(mapper._sums[(3 * SIZE + 3) * 4 + 3], 0)


struct Constant(IrradianceSource):
    """Lights every point alike."""

    def __init__(out self):
        """Hold nothing."""
        pass

    def begin_sample(mut self):
        """Do nothing."""
        pass

    def irradiance(self, point: BakePoint) raises -> Vector3:
        """Return the light that the reference's node gives."""
        return Vector3(0.125, 0.25, 0.5)


def _at(mut scene: Scene, x: Float32, y: Float32, z: Float32) raises -> NodeId:
    """Add a node at a place."""
    var node = Object3D()
    node.position = Vector3(x, y, z)
    return scene.add(node^)


def _room(mut scene: Scene, mut assets: Assets) raises -> Int:
    """Add the reference's floor, plate and lights, and return the floor.
    The lights are the sun, the bulb, the spot and the sky, in order."""
    var material = assets.materials.add(
        Material(Color(255, 255, 255), kind=LAMBERT, side=DOUBLE_SIDE)
    )
    var sizes: List[Float32] = [4, 1]
    for which in range(2):
        var geometry = plane(
            Length(sizes[which], METER), Length(sizes[which], METER)
        )
        geometry.rotate_x(Angle(-90, DEGREE))
        # `PlaneGeometry`'s own `uv`.
        geometry.set_attribute(
            UV1, BufferAttribute([0, 1, 1, 1, 0, 0, 1, 0], 2)
        )
        var node = _at(scene, 0, Float32(which), 0)
        scene.add_mesh(
            Mesh(
                assets.geometries.add(geometry^),
                material,
                node,
                cast_shadow=which == 1,
                receive_shadow=which == 0,
            )
        )
    var sun = directional_light(Color(255, 255, 0), _at(scene, 1, 2, 0.5), 3)
    sun.cast_shadow = True
    sun.shadow.map_size = 64
    sun.shadow.left = Length(-4, METER)
    sun.shadow.right = Length(4, METER)
    sun.shadow.top = Length(4, METER)
    sun.shadow.bottom = Length(-4, METER)
    sun.shadow.near = Length(0.1, METER)
    sun.shadow.far = Length(10, METER)
    scene.add_light(sun)
    scene.add_light(
        point_light(
            Color(0, 255, 255), _at(scene, -1, 1.5, 1), 5, distance=Float32(6)
        )
    )
    scene.add_light(
        spot_light(
            Color(255, 0, 255),
            _at(scene, 1, 3, -1),
            20,
            angle=Angle(0.5, RADIAN),
            penumbra=0.3,
            target=_at(scene, 0.5, 0, -0.5),
        )
    )
    scene.add_light(
        hemisphere_light(
            Color(0, 255, 255), Color(255, 0, 0), _at(scene, 0, 1, 0), 0.5
        )
    )
    scene.update()
    return 0


def test_the_lights_bake_as_three_js_bakes_them() raises:
    var document = parse_json(
        open("assets/light_mapper/three.json", "r").read()
    )
    var scene = Scene()
    var assets = Assets()
    var floor = _room(scene, assets)
    var renderer = Renderer(8, 8)
    renderer.shadow_map_type = BASIC_SHADOW_MAP
    var names = ["sun", "no_shadow", "all", "back"]
    for name in names:
        scene.meshes[floor].receive_shadow = name != "no_shadow"
        var chosen: List[Int] = [0]
        if name == "all":
            chosen = [0, 1, 2, 3]
        var paint = scene.meshes[floor].material
        if name == "back":
            chosen = [0, 3]
        assets.materials.materials[paint.value].side = DOUBLE_SIDE
        var lights = bake_lights(renderer, scene, assets, chosen)
        if name == "back":
            assets.materials.materials[paint.value].side = BACK_SIDE
        var mapper = LightMapper(8, lights=lights^)
        mapper.add_object(scene, assets, floor)
        var source = Constant()
        mapper.update(scene, assets, source, 2)
        var texels = mapper.pixels()
        var expected = document.get(document.root(), name)
        for texel in range(64):
            for channel in range(3):
                var want = Float32(
                    document.number(document.at(expected, texel * 3 + channel))
                )
                # three.js adds half floats. SwiftShader also moves each
                # corner to a sixteenth of a texel, and the soft rim of the
                # spot light shows it.
                assert_almost_equal(
                    texels[texel * 4 + channel],
                    want,
                    atol=0.03 if name == "all" else 0.004,
                    msg=name,
                )


def test_a_light_that_cannot_be_baked_is_refused() raises:
    var scene = Scene()
    var assets = Assets()
    _ = _room(scene, assets)
    var renderer = Renderer(8, 8)
    with assert_raises(contains="baked light is not in the scene"):
        _ = bake_lights(renderer, scene, assets, [4])
    scene.lights[0].cascade = ShadowCascade(
        0, 0.5, Length(10, METER), False, False
    )
    with assert_raises(contains="part of a camera's view"):
        _ = bake_lights(renderer, scene, assets, [0])
    # The others still can be.
    var rest = bake_lights(renderer, scene, assets, [1, 2])
    assert_equal(rest.count(), 0)
    assert_equal(rest.point_count(), 1)
    assert_equal(rest.spot_count(), 1)


def test_a_bake_with_nothing_on_the_map_is_black() raises:
    """No mesh, no lights, a mesh with no groups or no vertices, and two
    that are off the map: right of it, and above it."""
    var scene = Scene()
    var assets = Assets()
    var source = Places()
    var none = LightMapper(SIZE, guides=True)
    none.update(scene, assets, source, 2)
    assert_equal(none.pixels()[3], 0)
    var bare = a_square(0, 1)
    var several = show(scene, assets, bare^)
    var white = scene.meshes[several].material
    scene.meshes[several].materials = [white, white]
    var hollow = BufferGeometry()
    hollow.set_attribute(POSITION, BufferAttribute(List[Float32](), 3))
    hollow.set_attribute(UV1, BufferAttribute(List[Float32](), 2))
    var empty = show(scene, assets, hollow^)
    var right = a_square(0, 1)
    right.set_attribute(UV1, BufferAttribute([2, 0, 3, 0, 3, 1, 2, 1], 2))
    var beside = show(scene, assets, right^)
    var above = show(scene, assets, a_square(2, 3))
    var renderer = Renderer(8, 8)
    var mapper = LightMapper(
        SIZE,
        guides=True,
        lights=bake_lights(renderer, scene, assets, List[Int]()),
    )
    for mesh in [several, empty, beside, above]:
        mapper.add_object(scene, assets, mesh)
    mapper.update(scene, assets, source)
    # The second call draws the guides of its own samples alone.
    mapper.update(scene, assets, source)
    assert_equal(mapper.samples, 2)
    var texels = mapper.pixels()
    var places = mapper.position_texture()
    for at in range(SIZE * SIZE):
        assert_equal(texels[at * 4 + 3], 0)
        assert_equal(places.data[at * 4 + 3], 0)


def test_what_cannot_be_baked_is_refused() raises:
    var scene = Scene()
    var assets = Assets()
    with assert_raises(contains="size must be positive"):
        _ = LightMapper(0)
    with assert_raises(contains="larger than this port builds"):
        _ = LightMapper(Int(1) << 31)
    var mapper = LightMapper(SIZE)
    with assert_raises(contains="not in the scene"):
        mapper.add_object(scene, assets, 0)
    var bare = BufferGeometry()
    bare.set_attribute(
        POSITION, BufferAttribute([0, 0, 0, 1, 0, 0, 0, 1, 0], 3)
    )
    var mesh = show(scene, assets, bare^)
    with assert_raises(contains="needs a uv1"):
        mapper.add_object(scene, assets, mesh)
    var source = Places()
    with assert_raises(contains="cannot lose samples"):
        mapper.update(scene, assets, source, -1)
    with assert_raises(contains="variance option"):
        _ = mapper.variance_texture()
    with assert_raises(contains="guides option"):
        _ = mapper.position_texture()
    with assert_raises(contains="guides option"):
        _ = mapper.normal_texture()


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
