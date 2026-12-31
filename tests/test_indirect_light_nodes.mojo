# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Tests for `INDIRECT_DIFFUSE_NODE` and `INDIRECT_SPECULAR_NODE`, three.js
r188's `builtinIndirectDiffuseContext` and `builtinIndirectSpecularContext`.

The expected colors are what three.js r188 draws with its
`WebGPURenderer` over WebGL 2 into a float target: a four-meter plane two
meters in front of a camera of 40 degrees, one white ambient light of 1.5,
an `aoNode` of a half, a linear color of 0.8, 0.4 and 0.2, and the center
pixel. The diffuse context is `vec4( 0.6, 0.9, 1.2, 0.25 )` and the
specular one `vec4( 0.3, 0.2, 0.7, 0.6 )`.
"""

from cameras.perspective_camera import PerspectiveCamera
from core.assets import Assets
from core.object3d import Object3D
from core.scene import Scene
from geometries.plane import plane
from lights.light import ambient_light
from lights.lighting import covered_light, given_light
from materials.material import (
    BASIC,
    GOURAUD,
    LAMBERT,
    Material,
    PHONG,
    PHYSICAL,
    TOON,
)
from materials.node_program import (
    AO_NODE,
    INDIRECT_DIFFUSE_NODE,
    INDIRECT_SPECULAR_NODE,
    NODE_VEC4,
)
from materials.nodes import COLOR_NODE, NodeGraph, NodeProgramId
from math.vector3 import Vector3
from objects.mesh import Mesh
from render.framebuffer import Color, FloatColor
from render.target import RenderTarget
from render.texture import NEAREST, float_texture
from renderers.renderer import Renderer
from std.testing import (
    TestSuite,
    assert_almost_equal,
    assert_equal,
    assert_raises,
    assert_true,
)
from units.si import Angle, DEGREE, Length, METER


@fieldwise_init
struct Given(ImplicitlyCopyable):
    """Which of the two contexts a drawing has."""

    var diffuse: Bool
    var specular: Bool


comptime NEITHER = Given(False, False)
comptime DIFFUSE = Given(True, False)
comptime SPECULAR = Given(False, True)
comptime BOTH = Given(True, True)


def drawn(var material: Material, given: Given) raises -> FloatColor:
    """Return the center pixel of a plane of the material."""
    var graph = NodeGraph()
    graph.set_output(COLOR_NODE, graph.vec3(0.8, 0.4, 0.2))
    graph.set_output(AO_NODE, graph.float(0.5))
    if given.diffuse:
        graph.set_output(INDIRECT_DIFFUSE_NODE, graph.vec4(0.6, 0.9, 1.2, 0.25))
    if given.specular:
        graph.set_output(INDIRECT_SPECULAR_NODE, graph.vec4(0.3, 0.2, 0.7, 0.6))
    var assets = Assets()
    material.nodes = assets.programs.add(graph.compile())
    return pictured(assets, material).color_at(2, 2)


def pictured(mut assets: Assets, material: Material) raises -> RenderTarget:
    """Return a picture of a plane of the material under the light."""
    var scene = Scene()
    scene.add_light(ambient_light(Color(255, 255, 255), 1.5))
    var node = scene.add(Object3D())
    scene.add_mesh(
        Mesh(
            assets.geometries.add(
                plane(Length(4.0, METER), Length(4.0, METER), 1, 1)
            ),
            assets.materials.add(material),
            node,
        )
    )
    scene.update()
    var camera = PerspectiveCamera(
        Angle(40.0, DEGREE), 1, Length(0.1, METER), Length(100.0, METER)
    )
    camera.place(Vector3(0, 0, 2), Vector3(0, 0, 0))
    var target = RenderTarget(5, 5, Color(0, 0, 0))
    Renderer(5, 5).render_into(target, scene, assets, camera)
    return target^


def assert_drawn(
    material: Material, given: Given, r: Float32, g: Float32, b: Float32
) raises:
    """Assert a drawing's center pixel."""
    var color = drawn(material.copy(), given)
    assert_almost_equal(color.r, r, atol=2e-4)
    assert_almost_equal(color.g, g, atol=2e-4)
    assert_almost_equal(color.b, b, atol=2e-4)


def test_coverage_scales_the_gathered_light_and_not_the_given() raises:
    var out = covered_light(Vector3(1, 2, 4), FloatColor(0.5, 0.25, 0, 0.75))
    assert_equal(out.x, 0.75)
    assert_equal(out.y, 0.75)
    assert_equal(out.z, 1)
    var given = given_light(SIMD[DType.float32, 4](1, 2, 3, 0.5), 2)
    assert_equal(given.g, 4)
    assert_equal(given.a, 0.5)


def test_the_given_irradiance_takes_the_place_of_a_matte_surfaces_own() raises:
    for kind in [LAMBERT, GOURAUD, PHONG, TOON]:
        var material = Material(Color(255, 255, 255), kind=kind)
        assert_drawn(material, NEITHER, 0.190986, 0.095493, 0.0477465)
        assert_drawn(material, DIFFUSE, 0.296028, 0.186211, 0.112204)
        # Nothing reflects the given radiance.
        assert_drawn(material, SPECULAR, 0.190986, 0.095493, 0.0477465)
        assert_drawn(material, BOTH, 0.296028, 0.186211, 0.112204)


def test_a_physical_surface_takes_both_lights() raises:
    var material = Material(
        Color(255, 255, 255), kind=PHYSICAL, roughness=0.4, metalness=0.3
    )
    assert_drawn(material, NEITHER, 0.255575, 0.111934, 0.0543494)
    assert_drawn(material, DIFFUSE, 0.312951, 0.170225, 0.097321)
    assert_drawn(material, SPECULAR, 0.257667, 0.105288, 0.0722187)
    assert_drawn(material, BOTH, 0.315043, 0.163579, 0.11519)


def test_a_sheen_takes_the_irradiance_and_a_coat_neither() raises:
    # One layer at a time: under both, three.js's WebGPU shader leaves the
    # sheen above the coat, and this port dims it by the coat as three.js's
    # WebGL shader does.
    var sheen = Material(
        Color(255, 255, 255),
        kind=PHYSICAL,
        roughness=0.4,
        metalness=0.3,
        sheen=0.7,
        sheen_color=Color(0x7C, 0xBC, 0xF3),
        sheen_roughness=0.5,
    )
    assert_drawn(sheen, NEITHER, 0.25113, 0.112418, 0.0584084)
    assert_drawn(sheen, DIFFUSE, 0.307894, 0.172228, 0.107529)
    assert_drawn(sheen, SPECULAR, 0.253176, 0.105919, 0.0758843)
    assert_drawn(sheen, BOTH, 0.30994, 0.165728, 0.125005)
    var coat = Material(
        Color(255, 255, 255),
        kind=PHYSICAL,
        roughness=0.4,
        metalness=0.3,
        clearcoat=0.5,
        clearcoat_roughness=0.2,
    )
    assert_drawn(coat, NEITHER, 0.255421, 0.114665, 0.0582369)
    assert_drawn(coat, DIFFUSE, 0.311646, 0.171786, 0.100346)
    assert_drawn(coat, SPECULAR, 0.257471, 0.108152, 0.0757474)
    assert_drawn(coat, BOTH, 0.313696, 0.165273, 0.117856)


def test_an_unlit_and_a_transparent_surface_take_neither() raises:
    var basic = Material(Color(255, 255, 255), kind=BASIC)
    assert_drawn(basic, BOTH, 0.4, 0.2, 0.1)
    var clear = Material(Color(255, 255, 255), transparent=True)
    assert_drawn(clear, BOTH, 0.190986, 0.095493, 0.0477465)


def test_a_screens_light_lands_on_its_own_pixels() raises:
    # One texel a pixel, each a different irradiance that covers all, read
    # at the fragment's place: the color over pi times it.
    var floats = List[Float32]()
    for y in range(5):
        for x in range(5):
            floats.extend([Float32(x + 1), Float32(y + 1), 0, 1])
    var assets = Assets()
    var map = assets.textures.add(float_texture(5, 5, floats^, filter=NEAREST))
    var graph = NodeGraph()
    graph.set_output(
        INDIRECT_DIFFUSE_NODE, graph.texture(map, graph.screen_uv())
    )
    # One program serves every material, as a pass's context does.
    var material = Material(Color(255, 255, 255))
    material.nodes = assets.programs.add(graph.compile())
    var target = pictured(assets, material)
    for y in range(5):
        for x in range(5):
            var color = target.color_at(x, y)
            assert_almost_equal(color.r, Float32(x + 1) / 3.1415927, atol=1e-5)
            assert_almost_equal(color.g, Float32(y + 1) / 3.1415927, atol=1e-5)
            assert_equal(color.b, 0)


def test_an_indirect_light_node_is_a_light_and_its_coverage() raises:
    assert_true(INDIRECT_DIFFUSE_NODE.value_type() == NODE_VEC4)
    assert_true(INDIRECT_SPECULAR_NODE.value_type() == NODE_VEC4)
    var graph = NodeGraph()
    with assert_raises(contains="takes a vec4"):
        graph.set_output(INDIRECT_DIFFUSE_NODE, graph.vec3(1, 1, 1))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
