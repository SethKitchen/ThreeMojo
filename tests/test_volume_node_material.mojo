# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Tests for three.js's `VolumeNodeMaterial` and its
`VolumetricLightingModel`: a ray marched through a mesh, which gathers the
point and spot lights at each step."""

from cameras.perspective_camera import PerspectiveCamera
from core.assets import Assets
from core.object3d import Object3D
from core.scene import Scene
from geometries.box import cube
from lights.light import directional_light, point_light, spot_light
from lights.lighting import (
    Lighting,
    falloff,
    henyey_greenstein,
    phase_toward,
    shadowed_twice,
)
from materials.material import (
    BACK_SIDE,
    BLEND,
    DEFAULT_STEPS,
    LAMBERT,
    VOLUME,
    Material,
)
from materials.nodes import (
    EMISSIVE_NODE,
    NodeGraph,
    NodeInputs,
    NodeProgram,
    OFFSET_NODE,
    ProgramSource,
    SCATTERING_ANISOTROPY_NODE,
    SCATTERING_EMISSIVE_NODE,
    SCATTERING_NODE,
)
from materials.volume_node_material import (
    DENSITY_SCALE,
    LEAST_THROUGH,
    LitRay,
    RayLights,
    VolumeBounds,
    VolumeRay,
    anisotropy_of,
    volume_bounds,
    volume_node_material,
    volumetric_light,
)
from math.bounds import Box3
from math.matrix4 import Matrix4
from math.vector3 import Vector3
from objects.mesh import Mesh
from render.framebuffer import Color, FloatColor
from render.rasterizer import SHADE_UV, check_triangle_state
from renderers.renderer import Renderer
from std.math import exp, inf, nan, sqrt
from std.testing import (
    TestSuite,
    assert_almost_equal,
    assert_equal,
    assert_false,
    assert_raises,
    assert_true,
)
from units.si import Angle, DEGREE, Length, METER

# Odd, so the middle pixel's center is on the camera's axis.
comptime SIZE = 15


@fieldwise_init
struct AboveHalf(ImplicitlyCopyable, RayLights):
    """A light of (100, 50, 0) wherever a step is above z = 0.5, and none
    below."""

    def light_at(self, position: Vector3) -> Vector3:
        """Return the light at one step.

        Args:
            position: Where the step is.

        Returns:
            The light.
        """
        if position.z > 0.5:
            return Vector3(100, 50, 0)
        return Vector3(0, 0, 0)


def empty_program() raises -> NodeProgram:
    """Return a program that sets one output nobody reads here."""
    var graph = NodeGraph()
    graph.set_output(EMISSIVE_NODE, graph.vec3(0, 0, 0))
    return graph.compile()


def at_surface() -> NodeInputs:
    """Return a fragment at the origin."""
    var here = Vector3(0, 0, 0)
    return NodeInputs(0, 0, here, Vector3(0, 0, 1), here, here, False)


def a_box(high: Vector3 = Vector3(0, 0, 2)) -> VolumeBounds:
    """Return the bounds of a box from the origin to a corner."""
    return volume_bounds(Box3(Vector3(0, 0, 0), high), Matrix4())


def ray_from(
    program: NodeProgram,
    eye: Vector3,
    noded: Bool = False,
    steps: Int = 4,
    offset: Float32 = 0,
    bounds: VolumeBounds = a_box(),
) -> VolumeRay:
    """March a ray through `AboveHalf` from the eye to the origin."""
    return volumetric_light(
        AboveHalf(),
        ProgramSource(Pointer(to=program)),
        noded,
        at_surface(),
        eye,
        bounds,
        steps,
        offset,
    )


def test_a_ray_enters_the_box_around_the_geometry() raises:
    var bounds = volume_bounds(
        Box3(Vector3(-1, -1, -1), Vector3(1, 1, 1)), Matrix4()
    )
    assert_almost_equal(bounds.diagonal, 2 * sqrt(Float32(3)), atol=1e-6)
    var far_side = Vector3(0, 0, -1)
    # From four meters out the box starts three of the five meters along.
    assert_almost_equal(bounds.entry(Vector3(0, 0, 4), far_side), 0.6)
    # The camera inside starts the ray itself.
    assert_equal(bounds.entry(Vector3(0, 0, 0.5), far_side), 0)
    # A slanted ray enters by the last pair of faces it reaches.
    assert_almost_equal(
        bounds.entry(Vector3(4, 0, 2), Vector3(-1, 0, 0)), 0.6, atol=1e-6
    )
    # A fragment in front of the box starts no ray behind itself.
    assert_equal(bounds.entry(Vector3(0, 0, 4), Vector3(0, 0, 3)), 1)
    # The world matrix moves, turns and stretches the box: twice as long
    # along z and five meters along x.
    var world = Matrix4()
    world.scale(Vector3(1, 1, 2))
    world.set_position(Vector3(5, 0, 0))
    var moved = volume_bounds(
        Box3(Vector3(-1, -1, -1), Vector3(1, 1, 1)), world
    )
    assert_almost_equal(moved.diagonal, sqrt(Float32(4 + 4 + 16)), atol=1e-5)
    assert_almost_equal(
        moved.entry(Vector3(5, 0, 6), Vector3(5, 0, -2)), 0.5, atol=1e-6
    )


def test_a_volume_with_no_box_has_no_bounds() raises:
    assert_equal(volume_bounds(Box3.empty(), Matrix4()).diagonal, 0)
    var flat = Matrix4()
    flat.scale(Vector3(1, 1, 0))
    assert_equal(
        volume_bounds(
            Box3(Vector3(-1, -1, -1), Vector3(1, 1, 1)), flat
        ).diagonal,
        0,
    )
    var nowhere = VolumeBounds.nowhere()
    assert_true(nowhere.is_valid())
    nowhere.diagonal = -1
    assert_false(nowhere.is_valid())
    nowhere.diagonal = inf[DType.float32]()
    assert_false(nowhere.is_valid())
    nowhere.diagonal = nan[DType.float32]()
    assert_false(nowhere.is_valid())


def test_a_far_camera_starts_the_ray_at_the_box() raises:
    # The camera is four meters out and the box two meters long: four
    # steps of a half, at z = 2, 1.5, 1 and 0.5. Three are above a half,
    # and each hides 1 - exp(-0.01 * 0.5) of what is behind it.
    var program = empty_program()
    var ray = ray_from(program, Vector3(0, 0, 4))
    assert_true(ray.visible)
    assert_almost_equal(
        ray.light.x, 100 * (1 - exp(Float32(-0.015))), atol=1e-5
    )
    assert_almost_equal(ray.light.y, 50 * (1 - exp(Float32(-0.015))), atol=1e-5)
    assert_equal(ray.light.z, 0)
    # The density hides what is behind it, lit or not.
    assert_almost_equal(ray.coverage, 1 - exp(Float32(-0.02)), atol=1e-6)
    assert_equal(DENSITY_SCALE, Float32(0.01))


def test_a_short_ray_takes_fewer_steps() raises:
    # From inside, a meter from the fragment, two steps of a half: z = 1
    # and 0.5. Only the first is above a half.
    var program = empty_program()
    var ray = ray_from(program, Vector3(0, 0, 1))
    assert_almost_equal(
        ray.light.x, 100 * (1 - exp(Float32(-0.005))), atol=1e-5
    )
    assert_almost_equal(ray.coverage, 1 - exp(Float32(-0.01)), atol=1e-6)
    # An offset of a whole step puts the last one at the fragment, past
    # the ray's length: it adds nothing.
    var moved = ray_from(program, Vector3(0, 0, 1), offset=1)
    assert_equal(moved.light.x, 0)
    assert_almost_equal(moved.coverage, 1 - exp(Float32(-0.005)), atol=1e-6)


def test_a_ray_that_cannot_march_gathers_nothing() raises:
    # The renderer refuses a ray of no steps. The function itself takes
    # one. A step count past the march limit does not walk. A camera at
    # the fragment and a volume with no box have no ray.
    var program = empty_program()
    var eye = Vector3(0, 0, 4)
    var rays: List[VolumeRay] = [
        ray_from(program, eye, steps=0),
        ray_from(program, eye, steps=Int.max),
        ray_from(program, Vector3(0, 0, 0)),
        ray_from(program, eye, bounds=VolumeBounds.nowhere()),
    ]
    for ray in rays:
        assert_equal(ray.light.x, 0)
        assert_equal(ray.coverage, 0)
        assert_true(ray.visible)


def test_the_scattering_node_reads_the_step_s_position() raises:
    # A density of the step's height over a hundred: 2, 1.5, 1 and 0.5.
    var graph = NodeGraph()
    graph.set_output(
        SCATTERING_NODE, graph.swizzle(graph.position_world(), "z")
    )
    var program = graph.compile()
    var ray = ray_from(program, Vector3(0, 0, 4), noded=True)
    assert_almost_equal(
        ray.light.x, 100 * (1 - exp(Float32(-0.0225))), atol=1e-5
    )
    assert_almost_equal(ray.coverage, 1 - exp(Float32(-0.025)), atol=1e-6)


def test_a_thin_step_keeps_all_of_its_light() raises:
    # An optical depth of 0.0005 is under the thousandth where three.js
    # stops the division: the light is the density times the step.
    var graph = NodeGraph()
    graph.set_output(SCATTERING_NODE, graph.float(0.1))
    var program = graph.compile()
    var ray = ray_from(program, Vector3(0, 0, 4), noded=True)
    var expected = Float32(0)
    for index in range(3):
        expected += 100 * 0.001 * 0.5 * exp(-0.0005 * Float32(index))
    assert_almost_equal(ray.light.x, expected, atol=1e-7)


def test_a_thick_volume_stops_the_ray() raises:
    # Each step lets exp(-5) through: the second leaves less than a ten
    # thousandth, and the ray stops there, with all but it hidden.
    var graph = NodeGraph()
    graph.set_output(SCATTERING_NODE, graph.float(1000))
    var program = graph.compile()
    var ray = ray_from(program, Vector3(0, 0, 4), noded=True)
    assert_true(exp(Float32(-10)) < LEAST_THROUGH)
    assert_almost_equal(ray.coverage, 1 - exp(Float32(-10)), atol=1e-7)
    assert_almost_equal(ray.light.x, 100 * (1 - exp(Float32(-10))), atol=1e-4)


def test_a_volume_gives_off_light_of_its_own() raises:
    # No density: nothing is hidden, and four steps of a half meter give
    # a hundredth of the node's light each per meter.
    var graph = NodeGraph()
    graph.set_output(SCATTERING_NODE, graph.float(0))
    graph.set_output(SCATTERING_EMISSIVE_NODE, graph.vec3(10, 20, 0))
    var program = graph.compile()
    var ray = ray_from(program, Vector3(0, 0, 4), noded=True)
    assert_almost_equal(ray.light.x, 0.2, atol=1e-6)
    assert_almost_equal(ray.light.y, 0.4, atol=1e-6)
    assert_equal(ray.coverage, 0)
    # The node alone leaves the density at one.
    var alone = NodeGraph()
    alone.set_output(
        SCATTERING_EMISSIVE_NODE,
        alone.mul(alone.position_world(), alone.float(10)),
    )
    var other = alone.compile()
    var both = ray_from(other, Vector3(0, 0, 4), noded=True)
    assert_almost_equal(both.coverage, 1 - exp(Float32(-0.02)), atol=1e-6)
    assert_true(both.light.z > 0)


def test_the_phase_function_leans_with_the_anisotropy() raises:
    # Henyey and Greenstein's, over the even share: (1 - g^2) over
    # (1 + g^2 - 2 g cos)^1.5.
    assert_almost_equal(henyey_greenstein(0.3, 0), 1, atol=1e-6)
    assert_almost_equal(henyey_greenstein(1, 0.5), 6, atol=1e-5)
    assert_almost_equal(
        henyey_greenstein(-1, 0.5), Float32(0.75) / 3.375, atol=1e-6
    )
    assert_almost_equal(henyey_greenstein(-1, -0.5), 6, atol=1e-5)
    var way = Vector3(0, 0, -1)
    var toward = Vector3(0, 0, -4)
    assert_almost_equal(phase_toward(toward, 4, way, 0.5), 6, atol=1e-5)
    assert_equal(phase_toward(toward, 4, way, 0), 1)
    assert_equal(phase_toward(Vector3(0, 0, 0), 0, way, 0.5), 1)
    # The node's anisotropy stops short of one either way.
    assert_equal(anisotropy_of(2), Float32(0.99))
    assert_equal(anisotropy_of(-2), Float32(-0.99))
    assert_equal(anisotropy_of(0.25), Float32(0.25))


def test_a_step_gathers_the_bulbs_and_the_spots() raises:
    var scene = Scene()
    var bulb = Object3D()
    bulb.set_position(0, 0, 0)
    scene.add_light(point_light(Color(255, 255, 255), scene.add(bulb^), 2.0))
    var lamp = Object3D()
    lamp.set_position(0, 3, 0)
    scene.add_light(
        spot_light(
            Color(255, 0, 0),
            scene.add(lamp^),
            1.0,
            angle=Angle(30.0, DEGREE),
            penumbra=0.1,
        )
    )
    var sun = Object3D()
    sun.set_position(0, 1, 0)
    scene.add_light(directional_light(Color(255, 255, 255), scene.add(sun^)))
    scene.update()
    var lighting = Lighting(scene, eye=Vector3(0, 0, 5))
    var up = Vector3(0, 1, 0)
    # One meter under the spot, on its axis, and one from the bulb. The
    # sun adds nothing: it has no distance.
    var light = lighting.volume_light_at(Vector3(0, 2, 0), up, True)
    var bulb_part = 2 * falloff(2, 2, 0)
    assert_almost_equal(light.x, bulb_part + 1, atol=1e-5)
    assert_almost_equal(light.y, bulb_part, atol=1e-5)
    # On the bulb, its falloff's floor; on the spot, no direction and no
    # light from it.
    var on_bulb = lighting.volume_light_at(Vector3(0, 0, 0), up, True)
    assert_almost_equal(on_bulb.y, 2 * falloff(0, 2, 0), atol=1e-3)
    var on_spot = lighting.volume_light_at(Vector3(0, 3, 0), up, True)
    assert_almost_equal(on_spot.x, on_spot.y, atol=1e-5)
    # Outside the cone the spot adds nothing.
    var aside = lighting.volume_light_at(Vector3(3, 2, 0), up, True)
    assert_almost_equal(aside.x, aside.y, atol=1e-5)


def test_a_step_with_only_a_spot_gathers_the_spot() raises:
    # No bulb at all: the step one meter under the spot, on its axis, has
    # the spot's red and nothing else.
    var scene = Scene()
    var lamp = Object3D()
    lamp.set_position(0, 3, 0)
    scene.add_light(
        spot_light(
            Color(255, 0, 0),
            scene.add(lamp^),
            1.0,
            angle=Angle(30.0, DEGREE),
            penumbra=0.1,
        )
    )
    scene.update()
    var lighting = Lighting(scene, eye=Vector3(0, 0, 5))
    var light = lighting.volume_light_at(
        Vector3(0, 2, 0), Vector3(0, 1, 0), True
    )
    assert_almost_equal(light.x, 1, atol=1e-5)
    assert_equal(light.y, 0)
    assert_equal(light.z, 0)


def test_the_lights_of_a_step_lean_with_the_anisotropy() raises:
    # A bulb beyond the step and a spot on the camera's side of it.
    var scene = Scene()
    var bulb = Object3D()
    bulb.set_position(0, 0, -1)
    scene.add_light(point_light(Color(0, 255, 0), scene.add(bulb^), 1.0))
    var lamp = Object3D()
    lamp.set_position(0, 0, 1)
    scene.add_light(spot_light(Color(255, 0, 0), scene.add(lamp^), 1.0))
    scene.update()
    var lighting = Lighting(scene, eye=Vector3(0, 0, 5))
    var light = lighting.volume_light_at(
        Vector3(0, 0, 0), Vector3(0, 0, 1), True, Vector3(0, 0, -1), 0.5
    )
    assert_almost_equal(light.y, 6, atol=1e-4)
    assert_almost_equal(light.x, Float32(0.75) / 3.375, atol=1e-5)


def test_a_shadow_darkens_a_step_twice() raises:
    var light = shadowed_twice(Vector3(1, 2, 4), 0.5, Vector3(0.5, 1, 0))
    assert_almost_equal(light.x, 0.125)
    assert_almost_equal(light.y, 1)
    assert_equal(light.z, 0)


def test_the_material_is_three_js_s() raises:
    var material = volume_node_material()
    assert_true(material.kind == VOLUME)
    assert_true(material.side == BACK_SIDE)
    assert_true(material.blending == BLEND)
    assert_false(material.depth_test)
    assert_false(material.depth_write)
    assert_true(material.premultiplied_alpha)
    assert_equal(material.steps, DEFAULT_STEPS)
    assert_equal(DEFAULT_STEPS, 25)
    assert_equal(volume_node_material(steps=7).steps, 7)
    assert_true(VOLUME.is_valid())
    assert_false(VOLUME.is_lit())
    assert_false(VOLUME.displaces())
    assert_true(VOLUME.takes_nodes())
    assert_false(VOLUME.has_normal())


def test_a_volume_refuses_what_it_cannot_use() raises:
    with assert_raises(contains="at least one step"):
        _ = volume_node_material(steps=0)
    with assert_raises(contains="larger than this port"):
        _ = volume_node_material(steps=4097)
    with assert_raises(contains="larger than this port"):
        _ = volume_node_material(steps=Int.max)
    assert_equal(volume_node_material(steps=4096).steps, 4096)
    var lambert = Material(Color(200, 200, 200), kind=LAMBERT)
    with assert_raises(contains="Only a VOLUME material marches a ray"):
        lambert.set_steps(4)
    with assert_raises(contains="no emissive term"):
        _ = Material(
            Color(255, 255, 255), kind=VOLUME, emissive=Color(20, 20, 20)
        )


def box_of_light(
    mut assets: Assets, material: Material, bulb: Float32 = 1
) raises -> Scene:
    """Return a two-meter box of the material, with a white bulb at its
    center."""
    var scene = Scene()
    var node = scene.add(Object3D())
    scene.add_mesh(
        Mesh(
            assets.geometries.add(cube(Length(2.0, METER))),
            assets.materials.add(material),
            node,
        )
    )
    var lamp = Object3D()
    scene.add_light(point_light(Color(255, 255, 255), scene.add(lamp^), bulb))
    scene.update()
    return scene^


def camera_at(z: Float32) raises -> PerspectiveCamera:
    """Return a camera up the z axis, looking at the origin."""
    var camera = PerspectiveCamera(
        Angle(45.0, DEGREE), 1, Length(0.1, METER), Length(100.0, METER)
    )
    camera.place(Vector3(0, 0, z), Vector3(0, 0, 0))
    return camera^


def middle_of(
    mut assets: Assets, scene: Scene, z: Float32, uv: Bool = False
) raises -> Color:
    """Return the middle pixel, seen from `z` up the axis."""
    var renderer = Renderer(SIZE, SIZE)
    renderer.set_background(Color(0, 0, 0))
    if uv:
        renderer.set_shading(SHADE_UV)
    return renderer.render(scene, assets, camera_at(z)).get_pixel(
        SIZE // 2, SIZE // 2
    )


def test_a_box_gathers_its_bulb_along_the_ray() raises:
    # The camera is four meters out. The box runs from one meter above the
    # bulb to one below: three steps of a fifth of its diagonal.
    var assets = Assets()
    var scene = box_of_light(assets, volume_node_material(steps=5))
    var step = 2 * sqrt(Float32(3)) / 5
    var light = Float32(0)
    for index in range(3):
        var away = abs(1 - Float32(index) * step)
        light += (
            falloff(away, 2, 0)
            * (1 - exp(-DENSITY_SCALE * step))
            * exp(-DENSITY_SCALE * step * Float32(index))
        )
    var expected = FloatColor(light, light, light).encode()
    var seen = middle_of(assets, scene, 4)
    assert_true(abs(Int(seen.r) - Int(expected.r)) <= 1)
    assert_true(abs(Int(seen.b) - Int(expected.b)) <= 1)


def test_a_camera_inside_marches_from_itself() raises:
    # From half a meter up the axis the far face is a meter and a half
    # away, as `volumetric_light` works it out from the lights.
    var assets = Assets()
    var scene = box_of_light(assets, volume_node_material(steps=5))
    var lighting = Lighting(scene, eye=Vector3(0, 0, 0.5))
    var program = empty_program()
    var ray = volumetric_light(
        LitRay(Pointer(to=lighting), Vector3(0, 0, -1), True),
        ProgramSource(Pointer(to=program)),
        False,
        NodeInputs(
            0,
            0,
            Vector3(0, 0, -1),
            Vector3(0, 0, -1),
            Vector3(1, 1, 1),
            Vector3(0, 0, 0),
            False,
        ),
        Vector3(0, 0, 0.5),
        volume_bounds(Box3(Vector3(-1, -1, -1), Vector3(1, 1, 1)), Matrix4()),
        5,
        0,
    )
    var expected = FloatColor(ray.light.x, ray.light.y, ray.light.z).encode()
    var seen = middle_of(assets, scene, 0.5)
    assert_true(abs(Int(seen.g) - Int(expected.g)) <= 1)
    assert_true(Int(seen.g) > 0)


def test_a_volume_hides_what_is_behind_it_by_its_density() raises:
    # A dense box with no light: black over a white background. Each
    # half of the opacity halves what it hides.
    var assets = Assets()
    var graph = NodeGraph()
    graph.set_output(SCATTERING_NODE, graph.float(1000))
    var thick = assets.programs.add(graph.compile())
    var renderer = Renderer(SIZE, SIZE)
    renderer.set_background(Color(255, 255, 255))
    var whole = box_of_light(assets, volume_node_material(nodes=thick), 0)
    var seen = renderer.render(whole, assets, camera_at(4)).get_pixel(7, 7)
    assert_true(Int(seen.r) <= 1)
    var half = box_of_light(
        assets, volume_node_material(nodes=thick, opacity=0.5), 0
    )
    var through = renderer.render(half, assets, camera_at(4)).get_pixel(7, 7)
    var expected = FloatColor(0.5, 0.5, 0.5).encode()
    assert_true(abs(Int(through.r) - Int(expected.r)) <= 1)


def test_a_graph_scatters_offsets_and_glows() raises:
    # A graph with no density sees nothing but its glow, which an alpha of
    # zero does not hide; the offset moves the start and changes nothing.
    var assets = Assets()
    var graph = NodeGraph()
    graph.set_output(SCATTERING_NODE, graph.float(0))
    graph.set_output(OFFSET_NODE, graph.float(0.5))
    graph.set_output(EMISSIVE_NODE, graph.vec3(0.2158605, 0, 0))
    var dark = assets.programs.add(graph.compile())
    var seen = middle_of(
        assets, box_of_light(assets, volume_node_material(nodes=dark)), 4
    )
    assert_true(abs(Int(seen.r) - 128) <= 1)
    assert_equal(Int(seen.g), 0)
    # A graph with only an offset still scatters the bulb's light.
    var other = NodeGraph()
    other.set_output(OFFSET_NODE, other.float(0.5))
    var moved = assets.programs.add(other.compile())
    var lit = middle_of(
        assets, box_of_light(assets, volume_node_material(nodes=moved)), 4
    )
    assert_true(Int(lit.g) > 0)
    # A graph with only a scattering node of one is no graph.
    var plain = NodeGraph()
    plain.set_output(SCATTERING_NODE, plain.float(1))
    var once = assets.programs.add(plain.compile())
    var same = middle_of(
        assets,
        box_of_light(assets, volume_node_material(steps=5, nodes=once)),
        4,
    )
    var bare = middle_of(
        assets, box_of_light(assets, volume_node_material(steps=5)), 4
    )
    assert_equal(Int(same.g), Int(bare.g))


def test_a_graph_leans_the_light_and_gives_its_own() raises:
    # Along the axis the camera looks at the bulb from above it, and away
    # from it below: scattering forward changes what the ray gathers.
    var assets = Assets()
    var graph = NodeGraph()
    graph.set_output(SCATTERING_ANISOTROPY_NODE, graph.float(0.5))
    var leaning = assets.programs.add(graph.compile())
    var forward = middle_of(
        assets,
        box_of_light(assets, volume_node_material(steps=5, nodes=leaning)),
        4,
    )
    var even = middle_of(
        assets, box_of_light(assets, volume_node_material(steps=5)), 4
    )
    # Two steps look at the bulb, six times as bright; one looks away.
    assert_true(Int(forward.g) > Int(even.g) + 40)
    var glow = NodeGraph()
    glow.set_output(SCATTERING_EMISSIVE_NODE, glow.vec3(0, 20, 0))
    var glowing = assets.programs.add(glow.compile())
    var lamp = middle_of(
        assets, box_of_light(assets, volume_node_material(nodes=glowing), 0), 4
    )
    assert_true(Int(lamp.g) > 0)
    assert_equal(Int(lamp.r), 0)


def test_the_uv_view_shows_no_ray() raises:
    var assets = Assets()
    var scene = box_of_light(assets, volume_node_material(), 0)
    var lit = middle_of(assets, scene, 4)
    assert_equal(Int(lit.g), 0)
    var uv = middle_of(assets, scene, 4, uv=True)
    assert_true(Int(uv.r) + Int(uv.g) > 0)


def test_the_renderer_and_the_rasterizer_refuse_a_ray_of_no_steps() raises:
    var assets = Assets()
    var material = volume_node_material()
    material.steps = 0
    var scene = box_of_light(assets, material)
    with assert_raises(contains="at least one step"):
        _ = middle_of(assets, scene, 4)
    var fine = Assets()
    var good = box_of_light(fine, volume_node_material(steps=3))
    var corners = Renderer(SIZE, SIZE).prepare(good, fine, camera_at(4))
    assert_equal(corners[0].steps, 3)
    assert_almost_equal(
        corners[0].volume_bounds.diagonal, 2 * sqrt(Float32(3)), atol=1e-6
    )
    check_triangle_state(corners[0], corners[1], corners[2])
    corners[0].steps = 0
    with assert_raises(contains="at least one step"):
        check_triangle_state(corners[0], corners[1], corners[2])
    corners[0].steps = 3
    corners[0].volume_bounds.diagonal = -1
    with assert_raises(contains="diagonal must be zero or more"):
        check_triangle_state(corners[0], corners[1], corners[2])


def test_a_box_nearer_than_the_near_plane_marches_no_corner() raises:
    # The camera's near plane is 5.2 meters out, past the whole box, which
    # ends at 5. The bounding sphere still reaches past the plane, so the
    # mesh is drawn, but every triangle is clipped away.
    var assets = Assets()
    var scene = box_of_light(assets, volume_node_material(steps=3))
    var camera = PerspectiveCamera(
        Angle(45.0, DEGREE), 1, Length(5.2, METER), Length(100.0, METER)
    )
    camera.place(Vector3(0, 0, 4), Vector3(0, 0, 0))
    var corners = Renderer(SIZE, SIZE).prepare(scene, assets, camera)
    assert_equal(len(corners), 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
