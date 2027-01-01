# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Tests for three.js r188's `reprojectedBeauty`: a small frame against a
transcription of `ReprojectedBeautyNode._reproject`, the frames it cannot
look back from, and an SSR node pass with more than one bounce."""

from cameras.perspective_camera import PerspectiveCamera
from core.assets import Assets
from core.object3d import Object3D
from core.scene import Scene
from geometries.plane import plane
from materials.material import PHYSICAL, Material
from math.matrix4 import Matrix4
from math.vector2 import Vector2
from math.vector3 import Vector3
from objects.mesh import Mesh
from postprocessing.composer import (
    EffectComposer,
    Pass,
    frame_outputs,
    render_pass,
    ssr_node_pass,
)
from postprocessing.reprojected_beauty import BeautyHistory, reprojected_beauty
from postprocessing.screen_space import DepthView
from render.framebuffer import Color, FloatColor
from render.target import (
    FLOAT_TARGET,
    OUTPUT_COLOR,
    OUTPUT_VELOCITY,
    RenderTarget,
    TargetOutput,
)
from renderers.renderer import Renderer
from std.testing import (
    TestSuite,
    assert_almost_equal,
    assert_equal,
    assert_raises,
    assert_true,
)
from test_ssr_node import a_scene
from units.si import Angle, DEGREE, Length, METER


comptime WIDTH = 4
comptime HEIGHT = 3
comptime NEAR = Float32(0.5)
comptime FAR = Float32(10)


def moving() -> List[TargetOutput]:
    """Return the outputs of a target with a velocity attachment."""
    return [OUTPUT_COLOR, OUTPUT_VELOCITY]


def a_projection(x: Float32, y: Float32) -> Matrix4:
    """Return a narrow perspective projection with an offset center: a
    twentieth of a unit across at a unit away."""
    var out = Matrix4()
    out.elements[0] = 20
    out.elements[5] = 20
    out.elements[8] = x
    out.elements[9] = y
    out.elements[10] = -(FAR + NEAR) / (FAR - NEAR)
    out.elements[11] = -1
    out.elements[14] = -2 * FAR * NEAR / (FAR - NEAR)
    out.elements[15] = 0
    return out


def ndc_of(z: Float32) -> Float32:
    """Return the device depth of a view-space z."""
    return ((NEAR + z) * FAR) / ((FAR - NEAR) * z) * 2 - 1


def view_of(frame: RenderTarget, projection: Matrix4) raises -> DepthView:
    """Return a frame's depth seen through a projection."""
    return DepthView(
        frame.depth,
        frame.width,
        frame.height,
        projection,
        Length(NEAR, METER),
        Length(FAR, METER),
    )


def frames() raises -> Tuple[RenderTarget, RenderTarget]:
    """Return the last frame and this one. A tilted plane moved right and
    down, and toward the camera. The last frame had a hole at (2, 1) and
    a far surface at (1, 0), and this one has a hole at (3, 2)."""
    var then = RenderTarget(WIDTH, HEIGHT, Color(0, 0, 0), FLOAT_TARGET)
    var now = RenderTarget(
        WIDTH, HEIGHT, Color(0, 0, 0), FLOAT_TARGET, moving()
    )
    for slot in range(WIDTH * HEIGHT):
        var x = Float32(slot % WIDTH)
        var y = Float32(slot // WIDTH)
        var z = -(2 + 0.1 * x + 0.05 * y)
        now.depth[slot] = ndc_of(z)
        now.velocities[slot] = Vector2(0.25, -0.3)
        now.depth_motions[slot] = 0.1
        then.depth[slot] = ndc_of(z - 0.15)
        then.colors[slot] = FloatColor(x, y, x * y + 1, 1)
    now.depth[11] = Float32.max_finite * 2
    then.depth[6] = Float32.max_finite * 2
    then.depth[1] = ndc_of(-5)
    return (then^, now^)


def test_a_small_frame_is_reprojected_as_the_node_reprojects_it() raises:
    # Red, green, blue and support of each pixel, from a transcription of
    # r188's `_reproject` run in Node over the same numbers.
    var want: List[FloatColor] = [
        FloatColor(0, 0, 1, 0.8482),
        FloatColor(0, 0, 1, 0.44),
        FloatColor(2, 0, 1, 0.56),
        FloatColor(2.56, 0, 1, 1),
        FloatColor(0, 0.655, 1, 1),
        FloatColor(0.454636, 0.811849, 1.454636, 0.8068),
        FloatColor(1.401329, 0.598671, 1.598671, 0.4814),
        FloatColor(2.786738, 0.515313, 2.54594, 0.7118),
        FloatColor(0, 1.655, 1, 1),
        FloatColor(0.56, 1.655, 1.9268, 1),
        FloatColor(1.454636, 1.811849, 3.72112, 0.8068),
        FloatColor(0, 0, 0, 0),
    ]
    var both = frames()
    var history = BeautyHistory()
    history.keep(both[0], view_of(both[0], a_projection(-0.01, 0.03)))
    var seen = reprojected_beauty(
        both[1], view_of(both[1], a_projection(0.02, -0.04)), history
    )
    assert_equal(len(seen), WIDTH * HEIGHT)
    for slot in range(len(seen)):
        assert_almost_equal(seen[slot].r, want[slot].r, atol=2e-5)
        assert_almost_equal(seen[slot].g, want[slot].g, atol=2e-5)
        assert_almost_equal(seen[slot].b, want[slot].b, atol=2e-5)
        assert_almost_equal(seen[slot].a, want[slot].a, atol=2e-5)


def test_a_frame_without_a_last_one_has_no_support() raises:
    var both = frames()
    var view = view_of(both[1], a_projection(0, 0))
    var history = BeautyHistory()
    var seen = reprojected_beauty(both[1], view, history)
    assert_equal(seen[4].a, 0)
    history.keep(both[0], view_of(both[0], a_projection(0, 0)))
    assert_true(reprojected_beauty(both[1], view, history)[4].a > 0.5)
    # A surface that left the image last frame's edge has none.
    for moved in [Vector2(1, 0), Vector2(-2, 0), Vector2(0, -2), Vector2(0, 2)]:
        both[1].velocities[4] = moved
        assert_equal(reprojected_beauty(both[1], view, history)[4].a, 0)
    # Nor has a surface that was much nearer than what was there.
    both[1].velocities[4] = Vector2(0, 0)
    both[1].depth_motions[4] = -1
    assert_equal(reprojected_beauty(both[1], view, history)[4].a, 0)
    history.reset()
    assert_equal(reprojected_beauty(both[1], view, history)[5].a, 0)


def test_a_parallel_camera_reads_its_own_depth() raises:
    # Depths of a parallel camera are linear: a half is z -5.25.
    var projection = Matrix4()
    projection.elements[10] = -2 / (FAR - NEAR)
    projection.elements[14] = -(FAR + NEAR) / (FAR - NEAR)
    var now = RenderTarget(2, 2, Color(0, 0, 0), FLOAT_TARGET, moving())
    var then = RenderTarget(2, 2, Color(0, 0, 0), FLOAT_TARGET)
    for slot in range(4):
        now.depth[slot] = 0
        then.depth[slot] = 0
        then.colors[slot] = FloatColor(0.5, 0, 0, 1)
    # The last pixel moved nine meters, and the last frame's surface did not.
    now.depth_motions[3] = -9
    var history = BeautyHistory()
    history.keep(then, view_of(then, projection))
    var seen = reprojected_beauty(now, view_of(now, projection), history)
    assert_equal(seen[1].r, 0.5)
    assert_equal(seen[1].a, 1)
    assert_equal(seen[3].a, 0)


def test_the_frames_are_checked() raises:
    var plain = RenderTarget(2, 2, Color(0, 0, 0), FLOAT_TARGET)
    var view = view_of(plain, a_projection(0, 0))
    with assert_raises(contains="velocity attachment"):
        _ = reprojected_beauty(plain, view, BeautyHistory())
    var wide = RenderTarget(4, 2, Color(0, 0, 0), FLOAT_TARGET, moving())
    with assert_raises(contains="one depth a pixel"):
        _ = reprojected_beauty(wide, view, BeautyHistory())
    var tall = RenderTarget(2, 4, Color(0, 0, 0), FLOAT_TARGET, moving())
    with assert_raises(contains="one depth a pixel"):
        _ = reprojected_beauty(tall, view, BeautyHistory())
    var history = BeautyHistory()
    with assert_raises(contains="one depth a pixel"):
        history.keep(wide, view)
    # A last frame as wide, and not as high, supports nothing.
    history.keep(plain, view)
    var seen = reprojected_beauty(
        tall, view_of(tall, a_projection(0, 0)), history
    )
    assert_equal(len(seen), 8)
    assert_equal(seen[0].a, 0)


def test_an_ssr_pass_of_more_than_one_bounce_reads_the_last_frame() raises:
    var assets = Assets()
    var scene = a_scene(assets)
    # A mirror at the left, which faces the box and sees the floor in front
    # of it, where the box's reflection is.
    var stand = Object3D()
    stand.set_position(-0.7, 0.5, 1)
    stand.set_euler(Angle(0.0, DEGREE), Angle(90.0, DEGREE), Angle(0.0, DEGREE))
    scene.add_mesh(
        Mesh(
            assets.geometries.add(plane(Length(4, METER), Length(2, METER))),
            assets.materials.add(
                Material(
                    Color(255, 255, 255),
                    kind=PHYSICAL,
                    metalness=1,
                    roughness=0,
                )
            ),
            scene.add(stand^),
        )
    )
    scene.update()
    var steps: List[Pass] = [
        render_pass(),
        ssr_node_pass(
            max_distance=Length(3, METER), quality=1, multi_bounce=True
        ),
    ]
    assert_true(OUTPUT_VELOCITY in frame_outputs(steps))
    var composer = EffectComposer()
    composer.add_pass(render_pass())
    composer.add_pass(steps[1].copy())
    var renderer = Renderer(48, 48)
    var camera = PerspectiveCamera(
        Angle(90.0, DEGREE), 1, Length(0.1, METER), Length(20.0, METER)
    )
    camera.place(Vector3(0, 1.0, 2.5), Vector3(0, 0.2, 0))
    renderer.set_background(Color(0, 0, 0))
    var totals = List[Int]()
    for _ in range(3):
        var image = composer.render(renderer, scene, assets, camera)
        var red = 0
        for slot in range(48 * 48):
            red += Int(image.get_pixel(slot % 48, slot // 48).r)
        totals.append(red)
    # The first frame has nothing to look back to, the second reflects the
    # first, and the third reflects those reflections.
    assert_true(totals[1] > totals[0] + 5000)
    assert_true(totals[2] > totals[1] + 5000)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
