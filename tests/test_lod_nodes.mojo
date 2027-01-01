# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Tests for `materials.lod_nodes` and `renderers.lod_fades`: three.js
r188's `lodTransition` and `lodDither` on the levels of an LOD.

Each render has a red near level and a blue far one, both filling the
frame, three quarters of the way out of a band from 6 to 10 meters, so the
far level is a quarter in.
"""

from std.testing import (
    TestSuite,
    assert_almost_equal,
    assert_equal,
    assert_false,
    assert_raises,
    assert_true,
)

from cameras.perspective_camera import PerspectiveCamera
from core.assets import Assets
from core.buffer_attribute import BufferAttribute
from core.buffer_geometry import POSITION, BufferGeometry
from core.object3d import NodeId, Object3D
from core.scene import Scene
from geometries.plane import plane
from lights.light import directional_light
from materials.context_nodes import builtin_ao_context
from materials.lod_nodes import (
    LOD_TRANSITION_UNIFORM,
    lod_dither,
    lod_transition,
    lod_transition_state,
)
from materials.material import BASIC, DOUBLE_SIDE, Material, MaterialId
from materials.node_program import CONTEXT_AO_NODE
from materials.node_program_id import NO_NODES, NodeProgramId
from materials.nodes import MASK_NODE, OPACITY_NODE, NodeGraph
from math.utils import interleaved_gradient_noise
from math.vector3 import Vector3
from objects.line import SEGMENTS, Line
from objects.lod import Lod
from objects.mesh import Mesh
from objects.points import Points
from objects.sprite import Sprite
from render.framebuffer import Color, Framebuffer
from render.target import RenderTarget
from renderers.lod_fades import LodFades
from renderers.renderer import Renderer
from units.si import DEGREE, METER, Angle, Length

comptime SIZE = 16

# Where the progress of a level at 10 meters with a hysteresis of 0.4 is a
# quarter.
comptime QUARTER = Float32(7)


def _camera() raises -> PerspectiveCamera:
    """Return a camera 7 meters up the z axis, looking at the origin."""
    var camera = PerspectiveCamera(
        Angle(45.0, DEGREE), 1, Length(0.1, METER), Length(100.0, METER)
    )
    camera.place(Vector3(0, 0, QUARTER), Vector3(0, 0, 0))
    return camera^


def _paint(
    mut assets: Assets, color: Color, transparent: Bool = False
) raises -> MaterialId:
    """Return an unlit material that crossfades: by the mask, or by the
    opacity for a transparent one."""
    var graph = NodeGraph()
    if transparent:
        graph.set_output(OPACITY_NODE, lod_transition(graph))
    else:
        graph.set_output(MASK_NODE, lod_dither(graph))
    var paint = Material(color, kind=BASIC, transparent=transparent)
    paint.nodes = assets.programs.add(graph.compile())
    paint.side = DOUBLE_SIDE
    return assets.materials.add(paint)


def _levels(mut scene: Scene, transition: Bool = True) raises -> List[NodeId]:
    """Add an LOD of two empty levels, and return their nodes."""
    var near = scene.add(Object3D())
    var far = scene.add(Object3D())
    var lod = Lod(scene.add(Object3D()), transition=transition)
    lod.add_level(near)
    lod.add_level(far, Length(10.0, METER), 0.4)
    scene.add_lod(lod^)
    return [near, far]


def _draw(mut scene: Scene, assets: Assets) raises -> Framebuffer:
    """Update the scene for the camera and draw it over black."""
    scene.update()
    scene.update_lods(Vector3(0, 0, QUARTER))
    scene.update()
    var renderer = Renderer(SIZE, SIZE)
    renderer.background = Color(0, 0, 0)
    return renderer.render(scene, assets, _camera())


def test_the_masks_of_two_levels_share_the_pixels() raises:
    var assets = Assets()
    var scene = Scene()
    var square = assets.geometries.add(
        plane(Length(20.0, METER), Length(20.0, METER))
    )
    var levels = _levels(scene)
    scene.add_mesh(Mesh(square, _paint(assets, Color(255, 0, 0)), levels[0]))
    scene.add_mesh(Mesh(square, _paint(assets, Color(0, 0, 255)), levels[1]))
    var image = _draw(scene, assets)
    assert_almost_equal(scene.lods[0].transition_progress(), 0.25)
    # three.js's noise at the centers of the top four rows, below 0.25.
    var masks: List[String] = [
        "0010100000010100",
        "1000010101000010",
        "0101000000101000",
        "0000101000000101",
    ]
    for y in range(SIZE):
        for x in range(SIZE):
            var pixel = image.get_pixel(x, y)
            var far = (
                interleaved_gradient_noise(Float32(x) + 0.5, Float32(y) + 0.5)
                < 0.25
            )
            assert_equal(Int(pixel.b), 255 if far else 0)
            assert_equal(Int(pixel.r), 0 if far else 255)
            if y < len(masks):
                assert_equal(far, Int(masks[y].as_bytes()[x]) == ord("1"))


def test_the_opacities_of_two_levels_add_up_to_one() raises:
    var assets = Assets()
    var square = assets.geometries.add(
        plane(Length(20.0, METER), Length(20.0, METER))
    )
    var paints = [
        _paint(assets, Color(255, 255, 255), True),
        _paint(assets, Color(255, 255, 255), True),
    ]
    # Over black, an unlit white level shows its own opacity in linear light.
    var shown = List[Float32]()
    for at in range(2):
        var scene = Scene()
        var levels = _levels(scene)
        scene.add_mesh(Mesh(square, paints[at], levels[at]))
        scene.update()
        scene.update_lods(Vector3(0, 0, QUARTER))
        scene.update()
        var renderer = Renderer(SIZE, SIZE)
        renderer.background = Color(0, 0, 0)
        var target = RenderTarget(SIZE, SIZE, Color(0, 0, 0))
        renderer.render_into(target, scene, assets, _camera())
        shown.append(target.color_at(8, 8).r)
    assert_almost_equal(shown[0], 0.75, atol=1e-5)
    assert_almost_equal(shown[1], 0.25, atol=1e-5)


def _count(image: Framebuffer) raises -> Int:
    """Return how many pixels are not black."""
    var drawn = 0
    for y in range(SIZE):
        for x in range(SIZE):
            var pixel = image.get_pixel(x, y)
            if Int(pixel.r) + Int(pixel.g) + Int(pixel.b) > 0:
                drawn += 1
    return drawn


def test_every_kind_of_object_fades() raises:
    # One level at a time, and the same object on a node of no LOD, which
    # draws every pixel. The two levels share those pixels.
    for kind in range(3):
        var counts = List[Int]()
        for at in range(3):
            var assets = Assets()
            var scene = Scene()
            var levels = _levels(scene)
            levels.append(scene.add(Object3D()))
            var paint = _paint(assets, Color(255, 255, 255))
            var node = levels[at]
            if kind == 0:
                scene.node(node).set_scale(20, 20, 20)
                scene.add_sprite(Sprite(paint, node))
            else:
                var positions = List[Float32]()
                for step in range(9):
                    positions.extend([-4, Float32(step) * 0.7 - 2.8, 0])
                    positions.extend([4, Float32(step) * 0.7 - 2.8, 0])
                var geometry = BufferGeometry()
                geometry.set_attribute(
                    String(POSITION), BufferAttribute(positions^, 3)
                )
                var shape = assets.geometries.add(geometry^)
                if kind == 1:
                    scene.add_line(Line(shape, paint, node, mode=SEGMENTS))
                else:
                    assets.materials.materials[
                        paint.value
                    ].point_size.pixels = 12
                    scene.node(node).set_scale(0.3, 1, 1)
                    scene.add_points(Points(shape, paint, node))
            counts.append(_count(_draw(scene, assets)))
        assert_true(counts[0] > 0 and counts[1] > 0)
        assert_true(counts[1] < counts[0])
        assert_equal(counts[0] + counts[1], counts[2])


def test_a_shadow_fades_with_its_level() raises:
    var hidden = List[Int]()
    for at in range(2):
        var assets = Assets()
        var scene = Scene()
        var levels = _levels(scene)
        var square = assets.geometries.add(
            plane(Length(4.0, METER), Length(4.0, METER))
        )
        scene.add_mesh(
            Mesh(
                square,
                _paint(assets, Color(255, 0, 0)),
                levels[at],
                cast_shadow=True,
            )
        )
        var lamp = Object3D()
        lamp.set_position(0, 0, 5)
        var sun = directional_light(Color(255, 255, 255), scene.add(lamp^), 1.0)
        sun.cast_shadow = True
        sun.shadow.map_size = 16
        scene.add_light(sun)
        scene.update()
        scene.update_lods(Vector3(0, 0, QUARTER))
        scene.update()
        var maps = Renderer(SIZE, SIZE).shadow_maps(scene, assets)
        var count = 0
        var nearest = Float32(2)
        for texel in range(16 * 16):
            nearest = min(nearest, maps[0].depths[texel])
        for texel in range(16 * 16):
            if maps[0].depths[texel] < nearest + 1e-3:
                count += 1
        hidden.append(count)
    # The square is 4 of the light's 10 meters: about 6 texels a side.
    assert_true(
        hidden[0] > hidden[1] and hidden[1] > 0,
        String(hidden[0]) + " " + String(hidden[1]),
    )
    assert_true(hidden[0] + hidden[1] >= 36 and hidden[0] + hidden[1] <= 49)


def test_a_draw_finds_the_nearest_lod_above_it() raises:
    var assets = Assets()
    # A program that does not read the state keeps its id.
    var plain = NodeGraph()
    plain.set_output(OPACITY_NODE, plain.float(1))
    var still = assets.programs.add(plain.compile())
    _ = _paint(assets, Color(255, 0, 0))
    var reader = NodeProgramId(1)
    var scene = Scene()
    # An LOD that is not fading comes first, and one within a fading level.
    _ = _levels(scene, transition=False)
    var levels = _levels(scene)
    var under = scene.attach(Object3D(), levels[0])
    var root = scene.lods[1].node
    var beside = scene.attach(Object3D(), root)
    var inner = Lod(scene.attach(Object3D(), levels[0]))
    var only = scene.add(Object3D())
    inner.add_level(only)
    scene.add_lod(inner^)
    scene.update()
    assert_equal(len(LodFades(scene, assets).fading), 0)
    scene.update_lods(Vector3(0, 0, QUARTER))
    var fades = LodFades(scene, assets)
    assert_equal(len(fades.fading), 1)
    assert_equal(len(fades.readers), 1)
    var programs = assets.programs.copy()
    fades.extend(scene, programs)
    assert_equal(programs.count(), 4)
    var nodes = [levels[1], levels[0], under, beside, only]
    var states: List[Float32] = [0.25, -0.75, -0.75, 0.25, 1]
    for at in range(len(nodes)):
        var id = fades.program(scene, nodes[at], reader)
        assert_almost_equal(
            programs.get(id).uniform(LOD_TRANSITION_UNIFORM)[0], states[at]
        )
        assert_equal(fades.program(scene, nodes[at], still), still)
        assert_equal(fades.program(scene, nodes[at], NO_NODES), NO_NODES)
    # The LOD's own node is under no LOD.
    assert_equal(fades.program(scene, scene.lods[1].node, reader), reader)
    # No LOD, no copies.
    assert_equal(LodFades().program(scene, levels[0], reader), reader)


def test_a_fading_level_reads_a_context_too() raises:
    # Each copy of the crossfade has its own copy with the context, and so
    # do a program that does not fade and a mesh with none.
    var assets = Assets()
    _ = _paint(assets, Color(255, 0, 0))
    var reader = NodeProgramId(0)
    var graph = NodeGraph()
    builtin_ao_context(graph, graph.float(0.5))
    var context = assets.programs.add(graph.compile())
    var scene = Scene()
    var levels = _levels(scene)
    scene.update()
    scene.update_lods(Vector3(0, 0, QUARTER))
    var fades = LodFades(scene, assets, [context])
    var programs = assets.programs.copy()
    fades.extend(scene, programs)
    assert_equal(programs.count(), 4 + 5)
    var states: List[Float32] = [-0.75, 0.25]
    for at in range(2):
        var id = fades.surface(fades.program(scene, levels[at], reader), True)
        assert_almost_equal(
            programs.get(id).uniform(LOD_TRANSITION_UNIFORM)[0], states[at]
        )
        assert_true(programs.get(id).has(MASK_NODE))
        assert_true(programs.get(id).has(CONTEXT_AO_NODE))
    var bare = fades.surface(NO_NODES, True)
    assert_true(programs.get(bare).has(CONTEXT_AO_NODE))
    assert_false(programs.get(bare).has(MASK_NODE))
    assert_equal(fades.surface(reader, False), reader)
    assert_equal(LodFades().surface(reader, True), reader)


def test_a_crossfade_no_program_reads_needs_no_copy() raises:
    # A scene with no program at all, and one whose program has a uniform of
    # its own.
    var assets = Assets()
    var scene = Scene()
    var levels = _levels(scene)
    scene.update()
    scene.update_lods(Vector3(0, 0, QUARTER))
    for count in range(2):
        var fades = LodFades(scene, assets)
        assert_equal(len(fades.fading), 1)
        assert_equal(len(fades.readers), 0)
        var programs = assets.programs.copy()
        fades.extend(scene, programs)
        assert_equal(programs.count(), count)
        var graph = NodeGraph()
        graph.set_output(OPACITY_NODE, graph.uniform("fade", Float32(0.5)))
        var own = assets.programs.add(graph.compile())
        assert_equal(fades.program(scene, levels[0], own), own)


def test_the_state_is_one_node_of_a_graph() raises:
    var graph = NodeGraph()
    assert_false(Bool(graph.find_uniform(LOD_TRANSITION_UNIFORM)))
    var first = lod_transition_state(graph)
    assert_equal(lod_transition_state(graph).value, first.value)
    # A threshold of the caller's own.
    graph.set_output(MASK_NODE, lod_dither(graph, graph.float(0.5)))
    var program = graph.compile()
    assert_equal(program.uniform(LOD_TRANSITION_UNIFORM)[0], 1)
    var taken = NodeGraph()
    _ = taken.uniform(LOD_TRANSITION_UNIFORM, Vector3(1, 2, 3))
    with assert_raises(contains="must be a float"):
        _ = lod_transition(taken)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
