# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Tests for `materials.context_nodes`, three.js r188's builtin contexts on a
renderer, a pass and a material.

The expected colors are what three.js r188 draws with its `WebGPURenderer`
over WebGL 2 into a float target: a four-meter plane two meters in front of a
camera of 40 degrees, one white ambient light of 0.9, a directional light of
one from five meters and one of a half from four, both casting, a linear
color of 0.8, 0.4 and 0.2, and the center pixel.
"""

from cameras.perspective_camera import PerspectiveCamera
from core.assets import Assets
from core.object3d import Object3D
from core.scene import Scene
from geometries.plane import plane
from lights.light import ambient_light, directional_light
from lights.lighting import Lighting
from lights.shadow import Unshaped
from materials.context_nodes import (
    ShadowLight,
    _moved,
    builtin_ao_context,
    builtin_indirect_diffuse_context,
    builtin_indirect_specular_context,
    builtin_shadow_context,
    check_context,
    with_context,
)
from materials.material import (
    BASIC,
    LAMBERT,
    MATCAP,
    Material,
    PHONG,
    STANDARD,
    TOON,
)
from materials.node_program import (
    AO_NODE,
    CONTEXT_AO_NODE,
    CONTEXT_SHADOW_NODE,
    INDIRECT_DIFFUSE_NODE,
    INDIRECT_SPECULAR_NODE,
    MAX_SHADOW_CASCADES,
    NODE_FLOAT,
    NODE_VEC4,
    NodeProgram,
    PROGRAM_HEADER,
    PROGRAM_VIEW,
)
from materials.node_program_id import NO_NODES, NodeProgramId
from materials.node_vm import NodeInputs, ProgramShape, ProgramSource, run_nodes
from materials.nodes import (
    COLOR_NODE,
    EMISSIVE_NODE,
    NODE_CONSTANT,
    NODE_MATRIX_VECTOR,
    NODE_SWIZZLE,
    NODE_TEXEL_FETCH,
    NODE_TEXTURE,
    NODE_TEXTURE_3D,
    NODE_TEXTURE_ARRAY,
    NODE_TEXTURE_CUBE,
    NODE_TEXTURE_GRAD,
    NODE_TEXTURE_LEVEL,
    NODE_TEXTURE_SIZE,
    NODE_UNIFORM,
    NODE_VECTOR_MATRIX,
    NodeGraph,
)
from math.vector3 import Vector3
from objects.mesh import Mesh
from postprocessing.composer import EffectComposer, render_pass
from render.framebuffer import Color, FloatColor
from render.target import RenderTarget
from render.texture import NEAREST, float_texture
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


# Where the two directional lights stand in `Scene.lights`.
comptime FIRST = ShadowLight(1)
comptime SECOND = ShadowLight(2)


def ao_context(mut assets: Assets, value: Float32) raises -> NodeProgramId:
    """Return a context of an even occlusion."""
    var graph = NodeGraph()
    builtin_ao_context(graph, graph.float(value))
    return assets.programs.add(graph.compile())


def shadow_context(
    mut assets: Assets, light: ShadowLight, occlusion: Float32 = -1
) raises -> NodeProgramId:
    """Return a context that shadows one light, with an occlusion unless it
    is negative."""
    var graph = NodeGraph()
    builtin_shadow_context(graph, graph.vec3(0.25, 0.5, 0.75), light)
    if occlusion >= 0:
        builtin_ao_context(graph, graph.float(occlusion))
    return assets.programs.add(graph.compile())


def colored(mut graph: NodeGraph) raises:
    """Give a graph the plane's color."""
    graph.set_output(COLOR_NODE, graph.vec3(0.8, 0.4, 0.2))


def with_color(
    mut assets: Assets, var material: Material, own: Float32 = -1
) raises -> Material:
    """Return a material of the plane's color, with an `AO_NODE` unless it
    is negative."""
    var graph = NodeGraph()
    colored(graph)
    if own >= 0:
        graph.set_output(AO_NODE, graph.float(own))
    material.nodes = assets.programs.add(graph.compile())
    return material^


def a_scene(
    mut assets: Assets,
    material: Material,
    receives: Bool = True,
    casts: Bool = True,
) raises -> Scene:
    """Return the plane and its three lights."""
    var scene = Scene()
    scene.add_light(ambient_light(Color(255, 255, 255), 0.9))
    for index in range(2):
        var place = Object3D()
        place.position = Vector3(0, 0, Float32(5 - index))
        var lamp = directional_light(
            Color(255, 255, 255), scene.add(place^), 1 - 0.5 * Float32(index)
        )
        lamp.cast_shadow = casts or index == 1
        scene.add_light(lamp)
    var node = scene.add(Object3D())
    scene.add_mesh(
        Mesh(
            assets.geometries.add(
                plane(Length(4.0, METER), Length(4.0, METER), 1, 1)
            ),
            assets.materials.add(material),
            node,
            receive_shadow=receives,
        )
    )
    scene.update()
    return scene^


def a_camera() raises -> PerspectiveCamera:
    """Return the camera."""
    var camera = PerspectiveCamera(
        Angle(40.0, DEGREE), 1, Length(0.1, METER), Length(100.0, METER)
    )
    camera.place(Vector3(0, 0, 2), Vector3(0, 0, 0))
    return camera^


def drawn(
    assets: Assets, scene: Scene, context: NodeProgramId
) raises -> FloatColor:
    """Return the center pixel under a renderer's context."""
    var renderer = Renderer(5, 5)
    renderer.context = context
    var target = RenderTarget(5, 5, Color(0, 0, 0))
    renderer.render_into(target, scene, assets, a_camera())
    return target.color_at(2, 2)


def assert_color(color: FloatColor, r: Float32, g: Float32, b: Float32) raises:
    """Assert a pixel."""
    assert_almost_equal(color.r, r, atol=3e-4)
    assert_almost_equal(color.g, g, atol=3e-4)
    assert_almost_equal(color.b, b, atol=3e-4)


def test_a_matte_surface_reads_both_contexts() raises:
    for kind in [LAMBERT, TOON]:
        var assets = Assets()
        var material = with_color(
            assets, Material(Color(255, 255, 255), kind=kind)
        )
        var scene = a_scene(assets, material)
        assert_color(
            drawn(assets, scene, NO_NODES), 0.611155, 0.305577, 0.152789
        )
        var dim = ao_context(assets, 0.4)
        assert_color(drawn(assets, scene, dim), 0.473645, 0.236823, 0.118411)
        var dark = shadow_context(assets, FIRST)
        assert_color(drawn(assets, scene, dark), 0.420169, 0.241916, 0.136873)
        var both = shadow_context(assets, FIRST, 0.4)
        assert_color(drawn(assets, scene, both), 0.282659, 0.173161, 0.102496)


def test_a_shadow_of_one_number_darkens_its_own_light() raises:
    var assets = Assets()
    var material = with_color(assets, Material(Color(255, 255, 255)))
    var scene = a_scene(assets, material)
    var graph = NodeGraph()
    builtin_shadow_context(graph, graph.float(0.4), SECOND)
    var context = assets.programs.add(graph.compile())
    assert_color(drawn(assets, scene, context), 0.534761, 0.26738, 0.13369)


def test_a_shiny_surface_reads_both_contexts() raises:
    var assets = Assets()
    var material = with_color(
        assets,
        Material(
            Color(255, 255, 255),
            kind=PHONG,
            specular=Color(0x11, 0x11, 0x11),
            shininess=30,
        ),
    )
    var scene = a_scene(assets, material)
    var dim = ao_context(assets, 0.4)
    assert_color(drawn(assets, scene, dim), 0.48467, 0.247847, 0.129436)
    var both = shadow_context(assets, FIRST, 0.4)
    assert_color(drawn(assets, scene, both), 0.288172, 0.18051, 0.111683)


def test_a_physical_surface_reads_both_contexts() raises:
    var assets = Assets()
    var material = with_color(
        assets,
        Material(
            Color(255, 255, 255), kind=STANDARD, roughness=0.4, metalness=0.3
        ),
    )
    var scene = a_scene(assets, material)
    # The highlight's own small difference from three.js is in every
    # picture, so what a context takes away is what is measured.
    var plain = drawn(assets, scene, NO_NODES)
    var dim = drawn(assets, scene, ao_context(assets, 0.4))
    assert_almost_equal(plain.r - dim.r, 1.74882 - 1.6507, atol=5e-4)
    assert_almost_equal(plain.g - dim.g, 0.941235 - 0.878034, atol=5e-4)
    assert_almost_equal(plain.b - dim.b, 0.539539 - 0.502614, atol=5e-4)
    var dark = drawn(assets, scene, shadow_context(assets, FIRST))
    assert_almost_equal(dark.r / plain.r, 0.989551 / 1.74882, atol=2e-3)
    assert_almost_equal(dark.g / plain.g, 0.66702 / 0.941235, atol=2e-3)
    assert_almost_equal(dark.b / plain.b, 0.460129 / 0.539539, atol=2e-3)


def test_an_occlusion_multiplies_the_surfaces_own() raises:
    var assets = Assets()
    var material = with_color(assets, Material(Color(255, 255, 255)), 0.5)
    var scene = a_scene(assets, material)
    var dim = ao_context(assets, 0.4)
    assert_color(drawn(assets, scene, dim), 0.427808, 0.213904, 0.106952)


def test_an_unlit_surface_reads_the_occlusion_alone() raises:
    var assets = Assets()
    var material = with_color(
        assets, Material(Color(255, 255, 255), kind=BASIC)
    )
    var scene = a_scene(assets, material)
    var both = shadow_context(assets, FIRST, 0.4)
    assert_color(drawn(assets, scene, both), 0.32, 0.16, 0.08)


def test_a_matcap_reads_no_occlusion() raises:
    # three.js's `MeshMatcapNodeMaterial` has no lighting model to dim.
    var assets = Assets()
    var material = with_color(
        assets, Material(Color(255, 255, 255), kind=MATCAP)
    )
    var scene = a_scene(assets, material)
    var plain = drawn(assets, scene, NO_NODES)
    var both = drawn(assets, scene, shadow_context(assets, FIRST, 0.4))
    assert_true(plain.r > 0)
    assert_color(both, plain.r, plain.g, plain.b)


def test_a_transparent_surface_reads_the_shadow_alone() raises:
    var assets = Assets()
    var material = with_color(
        assets, Material(Color(255, 255, 255), transparent=True), 0.5
    )
    var scene = a_scene(assets, material)
    var dim = ao_context(assets, 0.4)
    assert_color(drawn(assets, scene, dim), 0.496563, 0.248282, 0.124141)
    var clear = Assets()
    material = with_color(clear, Material(Color(9, 9, 9), transparent=True))
    scene = a_scene(clear, material)
    var both = shadow_context(clear, FIRST, 0.4)
    assert_color(drawn(clear, scene, both), 0.420169, 0.241916, 0.136873)


def test_a_light_with_no_shadow_and_a_mesh_that_receives_none_ignore_it() raises:
    for receives in [False, True]:
        var assets = Assets()
        var material = with_color(assets, Material(Color(255, 255, 255)))
        var scene = a_scene(assets, material, receives, not receives)
        var dark = shadow_context(assets, FIRST)
        assert_color(drawn(assets, scene, dark), 0.611155, 0.305577, 0.152789)


def gray(
    mut composer: EffectComposer,
    renderer: Renderer,
    scene: Scene,
    assets: Assets,
) raises -> Int:
    """Return the red byte of a composed frame's center pixel."""
    var frame = composer.render(renderer, scene, assets, a_camera())
    return Int(frame.get_pixel(2, 2).r)


def test_a_material_goes_before_a_pass_and_a_pass_before_a_renderer() raises:
    var assets = Assets()
    # An unlit white plane shows the occlusion that won.
    var plain = Material(Color(255, 255, 255), kind=BASIC)
    var scene = a_scene(assets, plain)
    var low = ao_context(assets, 0.25)
    var middle = ao_context(assets, 0.5)
    var composer = EffectComposer()
    composer.add_pass(render_pass(context=middle))
    var renderer = Renderer(5, 5)
    renderer.context = low
    assert_color(drawn(assets, scene, low), 0.25, 0.25, 0.25)
    assert_equal(gray(composer, renderer, scene, assets), 188, "pass")
    # The renderer keeps its own context after the pass.
    assert_true(renderer.pass_context == NO_NODES)
    var graph = NodeGraph()
    builtin_ao_context(graph, graph.float(0.75))
    var own = Material(Color(255, 255, 255), kind=BASIC)
    own.nodes = assets.programs.add(graph.compile())
    scene = a_scene(assets, own)
    assert_equal(gray(composer, renderer, scene, assets), 225, "material")


def test_a_pass_reads_a_picture_of_its_own_pixels() raises:
    # A map is moved with the context's code, behind a graph with a map of
    # its own, and each pixel reads its own texel.
    var floats = List[Float32]()
    for index in range(25):
        floats.extend([Float32(index) / 32, 0, 0, 1])
    var assets = Assets()
    var map = assets.textures.add(float_texture(5, 5, floats^, filter=NEAREST))
    var white = assets.textures.add(float_texture(1, 1, [1, 1, 1, 1]))
    var graph = NodeGraph()
    graph.set_output(
        COLOR_NODE,
        graph.swizzle(graph.texture(white, graph.uv()), "xyz"),
    )
    var material = Material(Color(255, 255, 255), kind=BASIC)
    material.nodes = assets.programs.add(graph.compile())
    var scene = a_scene(assets, material)
    var context = NodeGraph()
    builtin_ao_context(
        context,
        context.swizzle(context.texture(map, context.screen_uv()), "x"),
    )
    var renderer = Renderer(5, 5)
    renderer.context = assets.programs.add(context.compile())
    var target = RenderTarget(5, 5, Color(0, 0, 0))
    renderer.render_into(target, scene, assets, a_camera())
    for y in range(5):
        for x in range(5):
            assert_almost_equal(
                target.color_at(x, y).r, Float32(y * 5 + x) / 32, atol=1e-5
            )


def test_a_wireframe_runs_no_context() raises:
    var assets = Assets()
    var material = Material(Color(255, 255, 255), kind=BASIC, wireframe=True)
    var scene = a_scene(assets, material)
    var most = Float32(0)
    var renderer = Renderer(5, 5)
    renderer.context = ao_context(assets, 0.25)
    var target = RenderTarget(5, 5, Color(0, 0, 0))
    renderer.render_into(target, scene, assets, a_camera())
    for y in range(5):
        for x in range(5):
            most = max(most, target.color_at(x, y).r)
    assert_equal(most, 1)


def inputs() -> NodeInputs:
    """Return a fragment."""
    return NodeInputs(
        0.25,
        0.75,
        Vector3(1, 2, 3),
        Vector3(0, 0, 1),
        Vector3(1, 1, 1),
        Vector3(0, 0, 0),
        False,
    )


def test_a_joined_program_keeps_each_kind_of_place() raises:
    # Constants, a uniform, a matrix of the graph's and the view matrix.
    var own = NodeGraph()
    colored(own)
    own.set_output(EMISSIVE_NODE, own.uniform("glow", Vector3(0, 0, 1)))
    var base = own.compile()
    var graph = NodeGraph()
    var scaled = graph.uniform("scale", Float32(0.5))
    graph.set_output(CONTEXT_AO_NODE, scaled)
    var turned = graph.mul(
        graph.mat3(
            graph.vec3(2, 0, 0), graph.vec3(0, 3, 0), graph.vec3(0, 0, 4)
        ),
        graph.vec3(1, 1, 1),
    )
    var seen = graph.mul(graph.camera_view_matrix(), graph.vec4(0, 0, 1, 1))
    graph.set_output(
        INDIRECT_DIFFUSE_NODE, graph.join([turned, graph.float(1)])
    )
    graph.set_output(INDIRECT_SPECULAR_NODE, seen)
    var context = graph.compile()
    var joined = with_context(base, context)
    for index in range(16):
        for code in [0, 1]:
            var value = Float32(1) if index % 5 == 0 else Float32(0)
            if code == 0:
                joined.code[PROGRAM_VIEW + index] = value
            else:
                context.code[PROGRAM_VIEW + index] = value
    var alone = ProgramSource(Pointer(to=context))
    var both = ProgramSource(Pointer(to=joined))
    for output in [
        CONTEXT_AO_NODE,
        INDIRECT_DIFFUSE_NODE,
        INDIRECT_SPECULAR_NODE,
    ]:
        assert_equal(
            run_nodes(both, output, inputs()),
            run_nodes(alone, output, inputs()),
        )
    assert_equal(run_nodes(both, INDIRECT_DIFFUSE_NODE, inputs())[1], 3)
    assert_equal(run_nodes(both, INDIRECT_SPECULAR_NODE, inputs())[2], 1)
    assert_equal(run_nodes(both, CONTEXT_AO_NODE, inputs())[0], 0.5)
    assert_equal(run_nodes(both, COLOR_NODE, inputs())[1], 0.4)
    # The material's own uniform still moves.
    joined.set_uniform("glow", Vector3(0.5, 0.25, 0.75))
    assert_equal(
        run_nodes(ProgramSource(Pointer(to=joined)), EMISSIVE_NODE, inputs())[
            0
        ],
        0.5,
    )


def test_only_a_place_in_the_code_moves() raises:
    for kind in [
        NODE_CONSTANT,
        NODE_UNIFORM,
        NODE_TEXTURE,
        NODE_TEXTURE_LEVEL,
        NODE_TEXTURE_GRAD,
        NODE_TEXEL_FETCH,
        NODE_TEXTURE_SIZE,
        NODE_TEXTURE_CUBE,
        NODE_TEXTURE_3D,
        NODE_TEXTURE_ARRAY,
    ]:
        assert_equal(_moved(kind, 100, 7), 107)
    var far = Float32(PROGRAM_HEADER * 8 + 3)
    for kind in [NODE_MATRIX_VECTOR, NODE_VECTOR_MATRIX]:
        assert_equal(_moved(kind, far, 7), far + 56)
        # The view matrix is in the header.
        var view = Float32(PROGRAM_VIEW * 8 + 4)
        assert_equal(_moved(kind, view, 7), view)
    assert_equal(_moved(NODE_SWIZZLE, far, 7), far)


def test_a_shadow_names_a_light_and_its_cascades() raises:
    var graph = NodeGraph()
    builtin_shadow_context(
        graph, graph.vec3(0.25, 0.5, 0.75), ShadowLight(3, 2)
    )
    var program = graph.compile()
    var source = ProgramSource(Pointer(to=program))
    var shape = ProgramShape(source, inputs(), True)
    # No light is named before the context is taken.
    assert_equal(shape.given_shadow(0).x, 1)
    shape.take_context(run_nodes(source, CONTEXT_SHADOW_NODE, inputs()))
    assert_equal(shape.given_shadow(2).x, 1)
    assert_equal(shape.given_shadow(3).x, 0.25)
    assert_equal(shape.given_shadow(4).z, 0.75)
    assert_equal(shape.given_shadow(5).z, 1)
    assert_equal(Unshaped().given_shadow(0).y, 1)


def test_a_cascades_reach_leaves_the_given_shadow_alone() raises:
    # A cascade that fades its own shadow keeps the whole of the context's,
    # which three.js multiplies after `CSMShadowNode` mixes its slices.
    var assets = Assets()
    var material = Material(Color(255, 255, 255))
    var scene = a_scene(assets, material)
    var graph = NodeGraph()
    builtin_shadow_context(graph, graph.float(0.25), FIRST)
    var program = graph.compile()
    var source = ProgramSource(Pointer(to=program))
    var shape = ProgramShape(source, inputs(), False)
    shape.take_context(run_nodes(source, CONTEXT_SHADOW_NODE, inputs()))
    ref band = scene.lights[1].cascade
    band.start = 0
    band.end = 1
    band.span = Length(100.0, METER)
    band.last = True
    var lighting = Renderer(5, 5)._lighting(scene, assets, a_camera())
    var place = Vector3(0, 0, 0)
    var facing = Vector3(0, 0, 1)
    var bare = lighting.direction_through(0, place, facing, True)
    var given = lighting.direction_through(0, place, facing, True, shape)
    assert_true(bare.x > 0)
    assert_almost_equal(given.x, bare.x * 0.25, atol=1e-6)
    var idle = lighting.direction_through(0, place, facing, False, shape)
    assert_almost_equal(idle.x, bare.x, atol=1e-6)
    # A slice that casts no shadow has none to multiply.
    scene.lights[1].cast_shadow = False
    lighting = Renderer(5, 5)._lighting(scene, assets, a_camera())
    var none = lighting.direction_through(0, place, facing, True, shape)
    assert_almost_equal(none.x, bare.x, atol=1e-6)


def test_a_shadow_light_is_checked() raises:
    assert_true(FIRST.is_valid())
    assert_false(FIRST == SECOND)
    assert_false(ShadowLight(-1).is_valid())
    assert_false(ShadowLight(1 << 24).is_valid())
    assert_false(ShadowLight(0, 0).is_valid())
    assert_false(ShadowLight(0, MAX_SHADOW_CASCADES).is_valid())
    var graph = NodeGraph()
    with assert_raises(contains="must name a light"):
        builtin_shadow_context(graph, graph.float(1), ShadowLight(-1))
    with assert_raises(contains="takes a float or a vec3"):
        builtin_shadow_context(graph, graph.vec2(1, 1), FIRST)


def test_a_context_sets_a_contexts_outputs_and_no_more() raises:
    assert_true(CONTEXT_AO_NODE.value_type() == NODE_FLOAT)
    assert_true(CONTEXT_SHADOW_NODE.value_type() == NODE_VEC4)
    var graph = NodeGraph()
    builtin_ao_context(graph, graph.float(1))
    builtin_shadow_context(graph, graph.float(1), FIRST)
    builtin_indirect_diffuse_context(graph, graph.vec4(1, 1, 1, 1))
    builtin_indirect_specular_context(graph, graph.vec4(1, 1, 1, 1))
    check_context(graph.compile())
    check_context(NodeProgram())
    colored(graph)
    with assert_raises(contains="sets only the outputs"):
        check_context(graph.compile())
    var named = NodeGraph()
    builtin_ao_context(named, named.attribute("shade", NODE_FLOAT))
    with assert_raises(contains="no custom attribute"):
        check_context(named.compile())
    var behind = NodeGraph()
    builtin_ao_context(
        behind,
        behind.swizzle(behind.viewport_texture(behind.screen_uv()), "x"),
    )
    with assert_raises(contains="the scene behind"):
        check_context(behind.compile())


def test_a_renderer_and_a_pass_check_their_contexts() raises:
    var assets = Assets()
    var scene = a_scene(assets, Material(Color(255, 255, 255)))
    with assert_raises(contains="must name a program"):
        _ = drawn(assets, scene, NodeProgramId(-2))
    with assert_raises():
        _ = drawn(assets, scene, NodeProgramId(7))
    var composer = EffectComposer()
    with assert_raises(contains="must name a program"):
        composer.add_pass(render_pass(context=NodeProgramId(-2)))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
