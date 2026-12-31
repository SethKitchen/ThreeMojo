# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Tests for `objects.sky`.

The colors are those that three.js r188 draws with WebGL into a float target.
`assets/sky/three_sky.mjs` writes them to `three.json`.
"""

from cameras.perspective_camera import PerspectiveCamera
from core.assets import Assets
from core.object3d import Object3D
from core.scene import Scene
from loaders.json import NUMBER, JsonDocument, parse_json
from materials.material import BACK_SIDE
from materials.nodes import COLOR_NODE, NodeGraph
from math.vector3 import Vector3
from objects.sky import (
    NOISE_CELLS,
    NOISE_SIZE,
    Sky,
    SkyNode,
    earth_atmosphere,
    mars_atmosphere,
    sky_noise,
    sky_noise_texture,
    titan_atmosphere,
)
from render.framebuffer import Color
from render.target import FLOAT_TARGET, RenderTarget
from renderers.environment import scene_cube
from renderers.renderer import Renderer
from std.testing import (
    TestSuite,
    assert_almost_equal,
    assert_equal,
    assert_false,
    assert_raises,
    assert_true,
)
from units.si import Angle, DEGREE, Length, METER


def reference() raises -> JsonDocument:
    """Return three.js's colors."""
    return parse_json(open("assets/sky/three.json", "r").read())


def vector(document: JsonDocument, node: Int) raises -> Vector3:
    """Return a JSON array of three numbers."""
    return Vector3(
        Float32(document.number(document.at(node, 0))),
        Float32(document.number(document.at(node, 1))),
        Float32(document.number(document.at(node, 2))),
    )


def test_a_sky_starts_at_three_js_uniforms() raises:
    var assets = Assets()
    var scene = Scene()
    var sky = Sky(assets, scene.add(Object3D()))
    ref program = assets.programs.get(sky.program)
    assert_equal(program.uniform("turbidity")[0], 2)
    assert_equal(program.uniform("rayleigh")[0], 1)
    assert_almost_equal(program.uniform("mieCoefficient")[0], 0.005)
    assert_almost_equal(program.uniform("mieDirectionalG")[0], 0.8)
    assert_almost_equal(program.uniform("cloudCoverage")[0], 0.4)
    assert_equal(program.uniform("sunSize")[0], 1)
    assert_equal(program.uniform("showSunDisc")[0], 1)
    assert_equal(program.uniform("cameraDirection")[2], -1)
    var material = assets.materials.get(sky.mesh.material)
    assert_true(material.side == BACK_SIDE)
    assert_false(material.depth_write)
    var bounds = assets.geometries.get(sky.mesh.geometry).bounding_box()
    assert_almost_equal(bounds.max.x, 0.5)


def test_the_noise_tiles() raises:
    var period = Float32(NOISE_CELLS)
    for step in range(20):
        var x = Float32(step) * 1.37
        var y = Float32(step) * 0.61
        var here = sky_noise(x, y)
        assert_true(abs(here) <= 1.2)
        assert_almost_equal(sky_noise(x + period, y), here, atol=1e-4)
        assert_almost_equal(sky_noise(x, y - period), here, atol=1e-4)
    # The noise is zero at each corner of a cell.
    assert_equal(sky_noise(3, 5), 0)
    var texture = sky_noise_texture()
    assert_equal(texture.width, NOISE_SIZE)


def node_sky(mut assets: Assets, sky: Sky) raises:
    """Put a `SkyNode` that looks from the camera in the place of a sky's
    program."""
    var graph = NodeGraph()
    var way = graph.sub(graph.position_world(), graph.camera_position())
    var node = SkyNode()
    graph.set_output(COLOR_NODE, graph.swizzle(node.build(graph, way), "xyz"))
    var program = graph.compile()
    node.prepare(program, sky.noise)
    assets.programs.get(sky.program) = program^


def draw(name: String, by_node: Bool = False) raises:
    """Draw one of three.js's views, and compare the pixels."""
    var document = reference()
    var size = Int(document.number(document.get(0, "size")))
    var cases = document.get(0, "cases")
    var view = -1
    for index in range(document.length(cases)):
        var found = document.at(cases, index)
        if document.string(document.get(found, "name")) == name:
            view = found
    assert_true(view >= 0)
    var assets = Assets()
    var scene = Scene()
    var held = Object3D()
    held.set_scale(10, 10, 10)
    var sky = Sky(assets, scene.add(held^))
    scene.add_mesh(sky.mesh)
    scene.update()
    if by_node:
        node_sky(assets, sky)
    if name == "mars":
        sky.set_atmosphere(assets, mars_atmosphere())
    if name == "titan":
        sky.set_atmosphere(assets, titan_atmosphere())
    ref program = assets.programs.get(sky.program)
    program.set_uniform(
        "sunPosition", vector(document, document.get(view, "sun"))
    )
    var changes = document.get(view, "set")
    for index in range(document.length(changes)):
        var key = document.key(changes, index)
        var value = document.at(changes, index)
        if document.kind(value) == NUMBER:
            program.set_uniform(key, Float32(document.number(value)))
        else:
            program.set_uniform(key, vector(document, value))
    var fov = Float32(document.number(document.get(view, "fov")))
    var camera = PerspectiveCamera(
        Angle(fov, DEGREE), 1.0, Length(0.1, METER), Length(100, METER)
    )
    camera.place(Vector3(0, 0, 0), vector(document, document.get(view, "look")))
    sky.update(assets, scene, camera, size)
    var target = RenderTarget(size, size, Color(0, 0, 0, 255), FLOAT_TARGET)
    Renderer(size, size).render_into(target, scene, assets, camera)
    var colors = document.get(view, "colors")
    var at = 0
    for y in range(1, size, 3):
        for x in range(1, size, 3):
            var got = target.light_at(y * size + x)
            for channel in range(3):
                var w = Float32(
                    document.number(document.at(colors, at + channel))
                )
                var g = got.r if channel == 0 else (
                    got.g if channel == 1 else got.b
                )
                # SwiftShader's interpolated direction is not exact, and the
                # glow changes quickly near the horizon and the sun.
                assert_almost_equal(g, w, atol=2e-5 + 0.04 * Float64(abs(w)))
            at += 3


def test_a_clear_sky_has_three_js_colors() raises:
    draw("clear")
    draw("below")


def test_clouds_have_three_js_colors() raises:
    draw("clouds")
    draw("overcast")


def test_a_low_sun_has_three_js_colors() raises:
    draw("low_sun")
    draw("night")


def test_the_planets_have_three_js_colors() raises:
    draw("mars")
    draw("titan")


def test_the_sun_disc_can_be_hidden() raises:
    draw("disc")
    draw("no_disc")


def test_a_sky_node_has_three_js_colors() raises:
    """The node draws what `Sky` draws: three.js has one arithmetic too."""
    draw("clouds", True)
    draw("titan", True)
    draw("disc", True)


def test_a_sky_node_makes_an_environment() raises:
    """A box with the node, drawn into a cube, is an environment map. It holds
    what `Sky` gives."""
    var colors = List[Vector3]()
    for by_node in [False, True]:
        var assets = Assets()
        var scene = Scene()
        var sky = Sky(assets, scene.add(Object3D()))
        scene.add_mesh(sky.mesh)
        scene.update()
        if by_node:
            node_sky(assets, sky)
        assets.programs.get(sky.program).set_uniform(
            "sunPosition", Vector3(0, 0.3, -1)
        )
        var cube = scene_cube(
            Renderer(8, 8), scene, assets, Length(0.1, METER), size=8
        )
        var seen = cube.sample(Vector3(0.8, 0.5, 0.3))
        assert_true(seen.b > seen.r and seen.r > 0)
        colors.append(Vector3(seen.r, seen.g, seen.b))
    assert_almost_equal(colors[0].x, colors[1].x, atol=1e-5)
    assert_almost_equal(colors[0].y, colors[1].y, atol=1e-5)
    assert_almost_equal(colors[0].z, colors[1].z, atol=1e-5)


def test_two_sky_nodes_are_two_skies() raises:
    """Each prefix has its own uniforms."""
    var assets = Assets()
    var graph = NodeGraph()
    var up = graph.vec3(0, 2, 0)
    var earth = SkyNode()
    var mars = SkyNode("mars_")
    var one = graph.swizzle(earth.build(graph, up), "xyz")
    var other = graph.swizzle(mars.build(graph, up), "xyz")
    graph.set_output(COLOR_NODE, graph.sub(one, other))
    var program = graph.compile()
    var noise = assets.textures.add(sky_noise_texture())
    earth.prepare(program, noise)
    mars.prepare(program, noise)
    program.set_uniform("sunPosition", Vector3(0, 1, 1))
    mars.set_atmosphere(program, mars_atmosphere())
    assert_equal(program.uniform("rayleigh")[0], 1)
    assert_almost_equal(program.uniform("mars_rayleigh")[0], 0.05)
    assert_equal(program.uniform("mars_sunPosition")[2], 0)
    var again = NodeGraph()
    _ = again.uniform("sunSize", Float32(1))
    with assert_raises(contains="already has a uniform named sunSize"):
        _ = SkyNode().build(again, again.vec3(0, 1, 0))
    var flat = NodeGraph()
    with assert_raises(contains="takes a vec3 as argument 1"):
        _ = SkyNode().build(flat, flat.vec2(0, 1))


def test_the_air_of_the_earth_is_the_base() raises:
    var earth = earth_atmosphere()
    assert_equal(earth.rayleigh, 3)
    assert_equal(earth.cloud_elevation, 0.5)
    # Titan keeps what three.js's preset does not name.
    assert_equal(titan_atmosphere().cloud_elevation, earth.cloud_elevation)


def test_a_sky_follows_the_camera() raises:
    var assets = Assets()
    var scene = Scene()
    var sky = Sky(assets, scene.add(Object3D()))
    scene.update()
    var camera = PerspectiveCamera(
        Angle(90, DEGREE), 1.0, Length(0.1, METER), Length(100, METER)
    )
    camera.place(Vector3(0, 0, 0), Vector3(3, 0, 4))
    sky.update(assets, scene, camera, 200)
    ref program = assets.programs.get(sky.program)
    assert_almost_equal(program.uniform("pixelAngle")[0], 0.01, atol=1e-6)
    var way = program.uniform("cameraDirection")
    assert_almost_equal(way[0], 0.6, atol=1e-6)
    assert_almost_equal(way[1], 0, atol=1e-6)
    assert_almost_equal(way[2], 0.8, atol=1e-6)
    with assert_raises(contains="positive height"):
        sky.update(assets, scene, camera, 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
