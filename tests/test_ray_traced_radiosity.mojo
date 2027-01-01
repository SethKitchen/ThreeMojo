# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Tests for `renderers.ray_traced_radiosity`, three.js r188's
`RayTracedRadiosity`. Each expected number is the exact light of a scene
that can be solved by hand: a closed room, an open floor under an even
sky, a small lamp over a floor, and a wall lit by a floor."""

from _cube_faces import solid
from core.assets import Assets
from core.background import (
    color_background,
    cube_background,
    texture_background,
)
from core.buffer_attribute import BufferAttribute
from core.buffer_geometry import BufferGeometry, NORMAL, POSITION, UV1
from core.object3d import NodeId, Object3D
from core.scene import Scene
from lights.light import (
    ambient_light,
    directional_light,
    point_light,
    spot_light,
)
from materials.material import (
    BACK_SIDE,
    BASIC,
    DOUBLE_SIDE,
    LAMBERT,
    Material,
    NORMALS,
    PHYSICAL,
    STANDARD,
)
from math.orthonormal import orthonormal_basis
from math.vector3 import Vector3
from objects.mesh import Mesh
from render.cube_texture import CubeTexture
from render.framebuffer import Color
from render.srgb import srgb_to_linear
from render.texture import (
    EQUIRECTANGULAR_REFLECTION_MAPPING,
    IGNORED,
    Texture,
    float_texture,
)
from renderers.light_mapper import BakePoint, LightMapper
from renderers.ray_traced_radiosity import (
    RayTracedRadiosity,
    _Stand,
    r2_sequence,
    r3_sequence,
)
from std.math import cos, pi, sin
from std.testing import (
    TestSuite,
    assert_almost_equal,
    assert_equal,
    assert_false,
    assert_raises,
    assert_true,
)
from units.si import Angle, DEGREE


comptime GRAY = Color(188, 188, 188)
comptime BLACK = Color(0, 0, 0)
comptime WHITE = Color(255, 255, 255)


def squares(
    corners: List[Vector3], cells: Int, mapped: Bool = True
) raises -> BufferGeometry:
    """Return squares of four corners each, that wind counter-clockwise as
    seen from the side they face. Each takes a cell of a grid of `cells`
    a side on the light map, and three quarters of it."""
    var geometry = BufferGeometry()
    var places = List[Float32]()
    var normals = List[Float32]()
    var uvs = List[Float32]()
    var index = List[Int]()
    var size = 1 / Float32(cells)
    for square in range(len(corners) // 4):
        var normal = corners[square * 4 + 1] - corners[square * 4]
        normal.cross(corners[square * 4 + 3] - corners[square * 4])
        normal.normalize()
        for corner in range(4):
            var at = corners[square * 4 + corner]
            places.extend([at.x, at.y, at.z])
            normals.extend([normal.x, normal.y, normal.z])
            var right = corner == 1 or corner == 2
            var up = corner >= 2
            var u = Float32(0.875) if right else Float32(0.125)
            var v = Float32(0.875) if up else Float32(0.125)
            uvs.append((Float32(square % cells) + u) * size)
            uvs.append((Float32(square // cells) + v) * size)
        var first = square * 4
        index.extend([first, first + 1, first + 2, first, first + 2, first + 3])
    geometry.set_attribute(POSITION, BufferAttribute(places^, 3))
    geometry.set_attribute(NORMAL, BufferAttribute(normals^, 3))
    if mapped:
        geometry.set_attribute(UV1, BufferAttribute(uvs^, 2))
    geometry.set_index(index^)
    return geometry^


def level(
    size: Float32, y: Float32, mapped: Bool = True
) raises -> BufferGeometry:
    """Return a square that faces up, `size` from its middle to a side."""
    return squares(
        [
            Vector3(-size, y, size),
            Vector3(size, y, size),
            Vector3(size, y, -size),
            Vector3(-size, y, -size),
        ],
        1,
        mapped,
    )


def show(
    mut scene: Scene,
    mut assets: Assets,
    var geometry: BufferGeometry,
    material: Material,
) raises -> NodeId:
    """Add a mesh, and return its node."""
    var node = scene.add(Object3D())
    scene.add_mesh(
        Mesh(
            assets.geometries.add(geometry^),
            assets.materials.add(material),
            node,
        )
    )
    scene.update()
    return node


def at(position: Vector3, normal: Vector3, sample: Int = 0) -> BakePoint:
    """Return a point of a flat surface."""
    return BakePoint(position, normal, normal, 5, 9, sample)


def gathered(
    mut source: RayTracedRadiosity,
    position: Vector3,
    normal: Vector3,
    samples: Int,
) raises -> Vector3:
    """Return the average of some samples of a point."""
    var sum = Vector3(0, 0, 0)
    for sample in range(samples):
        source.begin_sample()
        sum = sum + source.irradiance(at(position, normal, sample))
    return sum / Float32(samples)


def test_the_sequences_are_three_js_own() raises:
    """`fract( n * step / 2^32 )`, cut to 24 bits, for n = 3."""
    var two = r2_sequence(3)
    assert_almost_equal(two.x, 3 * 0.7548776662 - 2, atol=1e-6)
    assert_almost_equal(two.y, 3 * 0.5698402910 - 1, atol=1e-6)
    var three = r3_sequence(3)
    assert_almost_equal(three.x, 3 * 0.8191725134 - 2, atol=1e-6)
    assert_almost_equal(three.y, 3 * 0.6710436067 - 2, atol=1e-6)
    assert_almost_equal(three.z, 3 * 0.5497004779 - 1, atol=1e-6)


def test_a_basis_is_square_and_right_handed() raises:
    for z in [Float32(0.6), Float32(-0.6)]:
        var normal = Vector3(0.48, 0.64, z)
        var basis = orthonormal_basis(normal)
        assert_almost_equal(basis[0].length(), 1, atol=1e-6)
        assert_almost_equal(basis[1].length(), 1, atol=1e-6)
        assert_almost_equal(basis[0].dot(normal), 0, atol=1e-6)
        var third = basis[0]
        third.cross(basis[1])
        assert_almost_equal(third.dot(normal), 1, atol=1e-6)


def a_room() raises -> BufferGeometry:
    """Return a cube two a side whose walls face inside."""
    var corners = List[Vector3]()
    for axis in range(3):
        for side in range(2):
            var s = Float32(side * 2 - 1)
            var across: List[Float32] = [-1, 1, 1, -1]
            var along: List[Float32] = [-1, -1, 1, 1]
            for corner in range(4):
                var which = corner if side == 0 else 3 - corner
                var a = across[which]
                var b = along[which]
                if axis == 0:
                    corners.append(Vector3(s, a, b))
                elif axis == 1:
                    corners.append(Vector3(b, s, a))
                else:
                    corners.append(Vector3(a, b, s))
    return squares(corners, 3)


def test_a_closed_room_holds_the_sum_of_its_bounces() raises:
    """Every wall gives one and reflects half. The light on a wall is pi
    for each bounce, half as strong each time: 2 pi in all."""
    var scene = Scene()
    var assets = Assets()
    _ = show(
        scene,
        assets,
        a_room(),
        Material(GRAY, kind=LAMBERT, emissive=WHITE),
    )
    var source = RayTracedRadiosity(
        rays=16, bounces=8, cache_samples=8, cache_size=24
    )
    source.update(scene, assets)
    assert_false(source.analytic_lights)
    var mapper = LightMapper(24)
    mapper.add_object(scene, assets, 0)
    mapper.update(scene, assets, source, 8)
    var texels = mapper.pixels()
    var sum = Float64(0)
    var count = 0
    for texel in range(24 * 24):
        if texels[texel * 4 + 3] > 0:
            sum += Float64(texels[texel * 4 + 1])
            count += 1
    var reflects = Float64(srgb_to_linear(Float32(188) / 255))
    assert_almost_equal(sum / Float64(count), pi / (1 - reflects), atol=0.15)
    # With no bounce, the walls' own light alone.
    source.bounces = 0
    source.update(scene, assets)
    var plain = gathered(source, Vector3(0, -1, 0), Vector3(0, 1, 0), 64)
    assert_almost_equal(plain.x, Float32(pi), atol=0.05)


def test_an_even_sky_lights_an_open_floor_with_pi() raises:
    var scene = Scene()
    var assets = Assets()
    _ = show(scene, assets, level(1, 0), Material(BLACK, kind=LAMBERT))
    var faces = List[Texture]()
    for _ in range(6):
        faces.append(solid(2, GRAY))
    scene.background = cube_background(
        assets.cube_textures.add(CubeTexture(faces^))
    )
    scene.background_intensity = 3
    var source = RayTracedRadiosity(bounces=1, cache_samples=1, cache_size=4)
    source.update(scene, assets)
    var shade = srgb_to_linear(Float32(188) / 255) * 3
    var above = gathered(source, Vector3(0, 0, 0), Vector3(0, 1, 0), 32)
    assert_almost_equal(above.x, Float32(pi) * shade, atol=0.1)
    # A point at the foot of a wall sees half of the sky, and the black
    # floor.
    var beside = gathered(
        source, Vector3(-0.999, 0.0001, 0), Vector3(1, 0, 0), 64
    )
    assert_almost_equal(beside.x, Float32(pi) * shade / 2, atol=0.1)


def a_sun(turned: Bool) raises -> Tuple[Scene, Assets, RayTracedRadiosity]:
    """Return a floor under a black panorama with one bright texel, and
    its source."""
    var scene = Scene()
    var assets = Assets()
    _ = show(scene, assets, level(1, 0), Material(BLACK, kind=LAMBERT))
    var pixels = List[Float32]()
    for row in range(32):
        for column in range(64):
            var sun = row == 7 and column == 32
            var bright = Float32(1000) if sun else Float32(0)
            pixels.extend([bright, bright, bright, 1])
    var image = float_texture(64, 32, pixels^, alpha=IGNORED)
    image.mapping = EQUIRECTANGULAR_REFLECTION_MAPPING
    scene.background = texture_background(assets.textures.add(image^))
    if turned:
        scene.background_rotation.y = Angle(90, DEGREE)
    var source = RayTracedRadiosity(rays=32, bounces=0)
    source.update(scene, assets)
    return (scene^, assets^, source^)


def test_a_small_sun_converges_with_shadow_rays() raises:
    """The texel stands for a tent, two texels wide, as the filter reads it.
    Its light is 1000 times its solid angle, and the floor takes the sine
    of its height."""
    var made = a_sun(False)
    ref source = made[2]
    var seen = gathered(source, Vector3(0, 0, 0), Vector3(0, 1, 0), 16)
    var height = (0.5 - 7.5 / 32) * pi
    var solid = cos(height) * (pi / 32) * (pi / 32)
    var expected = Float32(1000 * solid * sin(height))
    assert_almost_equal(seen.y, expected, atol=Float64(expected) * 0.05)
    # The sun is toward positive x. A wall that faces the other way is dark.
    var toward = gathered(source, Vector3(0, 1, 0), Vector3(1, 0, 0), 4)
    var away = gathered(source, Vector3(0, 1, 0), Vector3(-1, 0, 0), 4)
    assert_true(toward.x > 1)
    assert_almost_equal(away.x, 0, atol=1e-3)


def test_a_turned_background_turns_its_sun() raises:
    """A quarter turn of the background about y takes positive x to
    negative z."""
    var made = a_sun(True)
    ref source = made[2]
    var toward = gathered(source, Vector3(0, 1, 0), Vector3(0, 0, -1), 4)
    var away = gathered(source, Vector3(0, 1, 0), Vector3(0, 0, 1), 4)
    assert_true(toward.x > 1)
    assert_almost_equal(away.x, 0, atol=1e-3)


def test_a_background_with_no_direction_gives_no_light() raises:
    var scene = Scene()
    var assets = Assets()
    var image = float_texture(1, 1, [Float32(5), 5, 5, 1])
    scene.background = texture_background(assets.textures.add(image^))
    scene.update()
    var source = RayTracedRadiosity(bounces=0)
    source.update(scene, assets)
    var seen = gathered(source, Vector3(0, 0, 0), Vector3(0, 1, 0), 4)
    assert_equal(seen.x, 0)
    # A color gives none either.
    scene.background = color_background(WHITE)
    source.update(scene, assets)
    assert_equal(source._sky.total, 0)


def test_a_small_lamp_lights_by_its_area() raises:
    """A square a tenth of a meter a side, one meter above a floor, gives
    its light times its area over the square of the distance. The sides
    three.js shows are the ones that give light."""
    for side in [BACK_SIDE, DOUBLE_SIDE]:
        var scene = Scene()
        var assets = Assets()
        # It faces up, so its back lights the floor.
        var lamp = show(
            scene,
            assets,
            level(0.05, 1),
            Material(WHITE, kind=BASIC, side=side),
        )
        var source = RayTracedRadiosity(bounces=0)
        source.update(scene, assets)
        var seen = gathered(source, Vector3(0, 0, 0), Vector3(0, 1, 0), 32)
        assert_almost_equal(seen.x, 0.01, atol=2e-4)
        var above = gathered(source, Vector3(0, 2, 0), Vector3(0, -1, 0), 32)
        var both = Float32(0.01) if side == DOUBLE_SIDE else Float32(0)
        assert_almost_equal(above.x, both, atol=2e-4)
        # A mesh that is hidden gives no light.
        var hidden = scene.get(lamp)
        hidden.visible = False
        scene.set(lamp, hidden^)
        scene.update()
        source.update(scene, assets)
        assert_equal(
            gathered(source, Vector3(0, 0, 0), Vector3(0, 1, 0), 4).x, 0
        )


def test_a_front_sided_lamp_and_a_blocker() raises:
    var scene = Scene()
    var assets = Assets()
    _ = show(scene, assets, level(0.05, 0), Material(WHITE, kind=BASIC))
    var source = RayTracedRadiosity(bounces=0)
    source.update(scene, assets)
    var down = Vector3(0, -1, 0)
    assert_almost_equal(
        gathered(source, Vector3(0, 1, 0), down, 32).x, 0.01, atol=2e-4
    )
    # A sheet with no light map stops the light and gives none.
    _ = show(scene, assets, level(1, 0.5, False), Material(WHITE, kind=LAMBERT))
    source.update(scene, assets)
    assert_equal(gathered(source, Vector3(0, 1, 0), down, 32).x, 0)


def with_lamps() raises -> Tuple[Scene, Assets]:
    """Return a scene with a sheet out of the way and four lights."""
    var scene = Scene()
    var assets = Assets()
    _ = show(scene, assets, level(0.5, 5, False), Material(WHITE, kind=LAMBERT))
    var high = Object3D()
    high.set_position(0, 2, 0)
    var over = scene.add(high^)
    scene.add_light(ambient_light(WHITE, 9))
    scene.add_light(directional_light(WHITE, over, 3))
    scene.add_light(point_light(WHITE, over, 8))
    scene.add_light(spot_light(WHITE, over, 4, angle=Angle(30, DEGREE)))
    scene.update()
    return (scene^, assets^)


def test_the_lights_are_added_when_asked() raises:
    """A sun of three, a bulb of eight and a spot of four, both two meters
    up: 3 + 2 + 1 on the floor below them."""
    var made = with_lamps()
    var source = RayTracedRadiosity(bounces=0)
    source.update(made[0], made[1])
    var up = Vector3(0, 1, 0)
    assert_equal(gathered(source, Vector3(0, 0, 0), up, 1).x, 0)
    source.analytic_lights = True
    # The sheet above the lights stops the sun alone.
    var below = gathered(source, Vector3(0, 0, 0), up, 1)
    assert_almost_equal(below.x, 3, atol=5e-3)
    # Beside the sheet's shadow and outside of the spot's cone.
    var beside = gathered(source, Vector3(2, 0, 0), up, 1)
    var slant = Float32(8) / 8 / Float32(2) ** Float32(0.5)
    assert_almost_equal(beside.x, 3 + slant, atol=5e-3)
    # Nothing lights a ceiling from above.
    var under = gathered(source, Vector3(2, 0, 0), Vector3(0, -1, 0), 1)
    assert_equal(under.x, 0)
    # A light on a hidden node is out.
    var id = made[0].lights[1].node
    var node = made[0].get(id)
    node.visible = False
    made[0].set(id, node^)
    made[0].update()
    source.update(made[0], made[1])
    assert_equal(gathered(source, Vector3(0, 0, 0), up, 1).x, 0)


def test_a_sunlit_floor_lights_what_faces_it() raises:
    """A red floor so wide that it fills the view of a ceiling takes three
    from the sun and gives its color times that. The bounce is baked with
    `analytic_lights` off."""
    var scene = Scene()
    var assets = Assets()
    var floor = show(
        scene, assets, level(50, 0), Material(Color(255, 0, 0), kind=LAMBERT)
    )
    var high = Object3D()
    high.set_position(0, 1, 0)
    scene.add_light(directional_light(WHITE, scene.add(high^), 3))
    scene.update()
    var source = RayTracedRadiosity(bounces=2, cache_samples=4, cache_size=16)
    source.update(scene, assets)
    var down = Vector3(0, -1, 0)
    var seen = gathered(source, Vector3(0, 1, 0), down, 8)
    assert_almost_equal(seen.x, 3, atol=0.02)
    assert_equal(seen.y, 0)
    # From below, the floor's back is not seen: it is dark.
    var under = gathered(source, Vector3(0, -1, 0), Vector3(0, 1, 0), 8)
    assert_equal(under.x, 0)
    # A mirror of the floor winds the other way, and faces up still.
    var turned = scene.get(floor)
    turned.set_scale(-1, 1, 1)
    scene.set(floor, turned^)
    scene.update()
    source.update(scene, assets)
    assert_almost_equal(
        gathered(source, Vector3(0, 1, 0), down, 8).x, 3, atol=0.02
    )
    # A metal floor has no diffuse color, and a normal material none at all.
    var kinds = [
        Material(WHITE, kind=STANDARD, metalness=1),
        Material(WHITE, kind=PHYSICAL, metalness=1),
        Material(WHITE, kind=NORMALS),
    ]
    for material in kinds:
        assets.materials.materials[0] = material
        source.update(scene, assets)
        assert_equal(gathered(source, Vector3(0, 1, 0), down, 4).x, 0)
    # A floor whose material is hidden is not there.
    assets.materials.materials[0].visible = False
    source.update(scene, assets)
    assert_equal(source._bvh.triangle_count(), 0)


def leaning(normal: Vector3, face: Vector3, position: Vector3) -> BakePoint:
    """Return a point whose smooth normal leans away from its face."""
    return BakePoint(position, normal, face, 5, 9, 0)


def test_no_light_comes_through_a_face() raises:
    """A smooth normal can turn to light that is behind the triangle. None
    of that light passes the triangle itself."""
    var right = Vector3(1, 0, 0)
    var down = Vector3(0, -1, 0)
    # A sun of a sky, up and toward positive x.
    var made = a_sun(False)
    ref source = made[2]
    source.begin_sample()
    var place = Vector3(0, 5, 0)
    assert_true(source.irradiance(leaning(right, right, place)).x > 1)
    assert_equal(source.irradiance(leaning(right, down, place)).x, 0)
    # A lamp above a wall, which faces down.
    var scene = Scene()
    var assets = Assets()
    _ = show(
        scene,
        assets,
        level(0.05, 1),
        Material(WHITE, kind=BASIC, side=BACK_SIDE),
    )
    var lit = RayTracedRadiosity(bounces=0)
    lit.update(scene, assets)
    lit.begin_sample()
    place = Vector3(-1, 0, 0)
    assert_true(lit.irradiance(leaning(right, right, place)).x > 0)
    assert_equal(lit.irradiance(leaning(right, down, place)).x, 0)
    # A directional light from straight above.
    var lamps = with_lamps()
    var sunny = RayTracedRadiosity(bounces=0)
    sunny.analytic_lights = True
    for at in range(2, 4):
        lamps[0].lights[at].intensity = 0
    sunny.update(lamps[0], lamps[1])
    sunny.begin_sample()
    var slant = Vector3(0.6, 0.8, 0)
    place = Vector3(3, 0, 0)
    assert_almost_equal(
        sunny.irradiance(leaning(slant, slant, place)).x, 2.4, atol=1e-5
    )
    assert_equal(sunny.irradiance(leaning(slant, right, place)).x, 0)


def test_a_pick_past_the_last_light_of_the_sky_gives_none() raises:
    """A first number that rounds up to one picks the last row, which is
    dark. Its density of zero must not divide."""
    var made = a_sun(False)
    ref source = made[2]
    var up = Vector3(0, 1, 0)
    var pick = source._sky.pick(Vector3(1, 0.5, 0.5))
    assert_equal(pick.density, 0)
    assert_true(pick.direction.y > 0.9)
    var none = source._gather_sky(
        _Stand(Vector3(0, 5, 0), up, up), Vector3(1, 0.5, 0.5)
    )
    assert_equal(none.x, 0)


def test_a_light_shines_toward_its_target() raises:
    var made = with_lamps()
    var source = RayTracedRadiosity(bounces=0)
    source.analytic_lights = True
    var aside = Object3D()
    aside.set_position(4, 2, 0)
    made[0].lights[1].target = made[0].add(aside^)
    for at in range(2, 4):
        made[0].lights[at].intensity = 0
    made[0].update()
    source.update(made[0], made[1])
    # From (0, 2, 0) to (4, 2, 0): a wall that faces negative x takes it all.
    var away = Vector3(-1, 0, 0)
    assert_almost_equal(
        gathered(source, Vector3(0, 0, 0), away, 1).x, 3, atol=1e-5
    )
    assert_equal(gathered(source, Vector3(0, 0, 0), Vector3(0, 1, 0), 1).x, 0)


def test_triangles_that_give_or_hold_nothing() raises:
    var scene = Scene()
    var assets = Assets()
    # A square whose corners are one point gives no light.
    var point = Vector3(0, 1, 0)
    _ = show(
        scene,
        assets,
        squares([point, point, point, point], 1, False),
        Material(WHITE, kind=BASIC, side=DOUBLE_SIDE),
    )
    # A mesh of many materials with no group draws nothing.
    scene.add_mesh(
        Mesh(
            assets.geometries.add(level(1, 1, False)),
            [assets.materials.add(Material(WHITE, kind=BASIC))],
            scene.add(Object3D()),
        )
    )
    scene.update()
    # A bounce with no light map to hold it is dark as well.
    var source = RayTracedRadiosity(bounces=1, cache_samples=1, cache_size=4)
    source.update(scene, assets)
    assert_equal(len(source._emitters), 0)
    assert_equal(source._bvh.triangle_count(), 2)
    assert_false(source.analytic_lights)
    assert_equal(gathered(source, Vector3(0, 0, 0), Vector3(0, 1, 0), 4).x, 0)


def test_a_sky_texel_past_every_number_counts_as_none() raises:
    var scene = Scene()
    var assets = Assets()
    var image = float_texture(1, 1, [Float32(1e35), 1e35, 1e35, 1])
    image.mapping = EQUIRECTANGULAR_REFLECTION_MAPPING
    scene.background = texture_background(assets.textures.add(image^))
    scene.update()
    var source = RayTracedRadiosity(bounces=0)
    source.update(scene, assets)
    assert_equal(source._sky.total, 0)
    assert_equal(gathered(source, Vector3(0, 0, 0), Vector3(0, 1, 0), 2).x, 0)


def test_a_point_with_no_normal_faces_up() raises:
    var made = with_lamps()
    var source = RayTracedRadiosity(bounces=0)
    source.analytic_lights = True
    source.update(made[0], made[1])
    source.begin_sample()
    var none = Vector3(0, 0, 0)
    var seen = source.irradiance(BakePoint(none, none, none, 0, 0, 0))
    assert_almost_equal(seen.x, 3, atol=5e-3)
    # A face that points the other way is turned to the normal's side.
    var turned = source.irradiance(
        BakePoint(none, Vector3(0, 1, 0), Vector3(0, -1, 0), 0, 0, 0)
    )
    assert_almost_equal(turned.x, 3, atol=5e-3)


def test_a_radiosity_with_no_rays_is_refused() raises:
    with assert_raises(contains="needs a ray"):
        _ = RayTracedRadiosity(rays=0)
    with assert_raises(contains="cannot take bounces away"):
        _ = RayTracedRadiosity(bounces=-1)
    with assert_raises(contains="needs a sample"):
        _ = RayTracedRadiosity(cache_samples=0)
    with assert_raises(contains="needs a texel"):
        _ = RayTracedRadiosity(cache_size=0)
    var source = RayTracedRadiosity()
    source.rays = 0
    with assert_raises(contains="needs a ray"):
        source.update(Scene(), Assets())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
