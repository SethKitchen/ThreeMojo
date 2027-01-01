# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Tests for three.js r188's `GTAONode`: its numbers against
`assets/gtao_node/reference.py`, its settings, and its pass."""

from cameras.orthographic_camera import centered
from cameras.perspective_camera import PerspectiveCamera
from core.assets import Assets
from core.object3d import Object3D
from core.scene import Scene
from geometries.box import box
from math.vector3 import Vector3
from objects.mesh import Mesh
from materials.material import BASIC, Material
from postprocessing.composer import (
    GTAO_NODE,
    EffectComposer,
    Pass,
    frame_outputs,
    gtao_node_pass,
    render_pass,
)
from postprocessing.gtao import gtao_noise
from postprocessing.gtao_node import (
    GtaoNodeSettings,
    check_gtao_node,
    gtao_node_light,
    gtao_node_occlusion,
    gtao_node_temporal,
    gtao_node_values,
    gtao_step_jitter,
)
from postprocessing.screen_space import DepthView
from render.framebuffer import Color, FloatColor
from render.target import FLOAT_TARGET, OUTPUT_NORMAL, RenderTarget
from renderers.renderer import Renderer
from std.testing import (
    TestSuite,
    assert_almost_equal,
    assert_equal,
    assert_raises,
    assert_true,
)
from units.si import Angle, DEGREE, Length, METER

comptime SIZE = 9


def across(x: Int) -> Float32:
    """Return a column's normalized device coordinate."""
    return (Float32(x) + 0.5) / Float32(SIZE) * 2 - 1


def a_crease() raises -> DepthView:
    """Return the frame of `reference.py`: two walls that meet in a crease a
    little left of the middle, three meters away."""
    var camera = PerspectiveCamera(
        Angle(60, DEGREE), 1, Length(0.1, METER), Length(50, METER)
    )
    var projection = camera.projection_matrix()
    var depth = List[Float32]()
    var normals = List[Vector3]()
    for _ in range(SIZE):
        for x in range(SIZE):
            var away = 3 - 0.8 * abs(across(x) + 0.1)
            depth.append(projection.transform_point(Vector3(0, 0, -away)).z)
            var normal = Vector3(
                0.5 if across(x) < -0.1 else Float32(-0.5), 0.1, 1
            )
            normal.normalize()
            normals.append(normal)
    return DepthView(
        depth,
        SIZE,
        SIZE,
        projection,
        Length(0.1, METER),
        Length(50, METER),
        normals=normals,
    )


def a_setting() -> GtaoNodeSettings:
    """Return the settings of `reference.py`."""
    var settings = GtaoNodeSettings()
    settings.radius = Length(0.9, METER)
    return settings


def at(
    view: DepthView,
    x: Int,
    y: Int,
    settings: GtaoNodeSettings,
    size: Int = SIZE,
    jitter: Float32 = 0.37,
) raises -> Float32:
    """Return one pixel of the occlusion."""
    return gtao_node_occlusion(
        view,
        view.normals(),
        gtao_noise(),
        x,
        y,
        size,
        size,
        jitter,
        settings,
    )


def test_the_occlusion_is_three_js_s() raises:
    var view = a_crease()
    var settings = a_setting()
    assert_almost_equal(at(view, 4, 4, settings), 0.915623, atol=1e-4)
    assert_almost_equal(at(view, 3, 2, settings), 0.919926, atol=1e-4)
    assert_almost_equal(at(view, 5, 6, settings), 0.975973, atol=1e-4)
    assert_almost_equal(at(view, 1, 4, settings), 0.967482, atol=1e-4)
    # Thirty samples or more take five slices.
    settings.samples = 32
    assert_almost_equal(at(view, 4, 4, settings), 0.914756, atol=1e-4)
    settings.samples = 16
    settings.scale = 2
    assert_almost_equal(at(view, 4, 4, settings), 0.838365, atol=1e-4)
    # The third frame turns the slices by 240 degrees of 360 of the angle
    # between two of them.
    settings.scale = 1
    settings.use_temporal_filtering = True
    settings.frame_id = 3
    assert_almost_equal(at(view, 4, 4, settings), 0.910701, atol=1e-4)


def test_a_reduced_occlusion_takes_the_nearest_surface() raises:
    var view = a_crease()
    var settings = a_setting()
    settings.resolution_scale = 0.55
    assert_almost_equal(at(view, 2, 2, settings, 5, 0.61), 0.993343, atol=1e-4)
    assert_almost_equal(at(view, 3, 1, settings, 5, 0.61), 0.997697, atol=1e-4)
    assert_equal(len(gtao_node_values(view, view.normals(), settings)), 81)


def test_the_jitter_stays_in_one_step() raises:
    var settings = GtaoNodeSettings()
    var still = gtao_node_temporal(settings)
    assert_equal(still[0], Float32(0))
    assert_equal(still[1], Float32(1))
    settings.use_temporal_filtering = True
    settings.frame_id = 1
    var moved = gtao_node_temporal(settings)
    assert_almost_equal(moved[0], 300.0 / 360.0, atol=1e-6)
    assert_equal(moved[1], Float32(0.5))
    var least = Float32(1)
    var most = Float32(0)
    for y in range(SIZE):
        for x in range(SIZE):
            var jitter = gtao_step_jitter(x, y, SIZE, SIZE, settings)
            least = min(least, jitter)
            most = max(most, jitter)
    assert_true(least >= 0 and least < 0.2)
    assert_true(most > 0.8 and most < 1)


def test_a_floor_through_a_parallel_camera() raises:
    # A floor seen at a shallow angle through a parallel camera. Its own
    # neighbors lie on its horizon, and the bias keeps them under it. The
    # view direction is the camera's own, so each column gives one value.
    var camera = centered(
        Length(2, METER), 1, Length(0, METER), Length(20, METER)
    )
    var projection = camera.projection_matrix()
    var depth = List[Float32]()
    var normals = List[Vector3]()
    var up = Vector3(0, 4, 1)
    up.normalize()
    for y in range(SIZE):
        for _ in range(SIZE):
            var height = -across(y)
            depth.append(
                projection.transform_point(Vector3(0, 0, -10 - height * 4)).z
            )
            normals.append(up)
    var view = DepthView(
        depth,
        SIZE,
        SIZE,
        projection,
        Length(0, METER),
        Length(20, METER),
        normals=normals,
    )
    var settings = GtaoNodeSettings()
    settings.radius = Length(1, METER)
    settings.thickness = Length(4, METER)
    assert_true(not view.perspective)
    # What is left is the texel's own size, as in `reference.py`.
    assert_almost_equal(at(view, 4, 4, settings), 0.966489, atol=1e-4)
    # A pixel with no surface has all its light.
    var sky = List[Float32](length=SIZE * SIZE, fill=1)
    var nothing = DepthView(
        sky, SIZE, SIZE, projection, Length(0, METER), Length(20, METER)
    )
    assert_equal(at(nothing, 4, 4, settings), Float32(1))


def test_the_settings_are_checked() raises:
    check_gtao_node(GtaoNodeSettings())
    var bad = GtaoNodeSettings()
    bad.scale = Float32.max_finite * 2
    with assert_raises(contains="finite"):
        check_gtao_node(bad)
    bad = GtaoNodeSettings()
    bad.radius = Length(0, METER)
    with assert_raises(contains="positive"):
        check_gtao_node(bad)
    bad = GtaoNodeSettings()
    bad.thickness = Length(0, METER)
    with assert_raises(contains="positive"):
        check_gtao_node(bad)
    bad = GtaoNodeSettings()
    bad.scale = 0
    with assert_raises(contains="positive"):
        check_gtao_node(bad)
    with assert_raises(contains="resolution scale"):
        _ = gtao_node_pass(resolution_scale=0)
    with assert_raises(contains="resolution scale"):
        _ = gtao_node_pass(resolution_scale=1.5)
    for count in [0, 16777217]:
        with assert_raises(contains="samples"):
            _ = gtao_node_pass(samples=count)
        bad = GtaoNodeSettings()
        bad.samples = count
        with assert_raises(contains="samples"):
            _ = at(a_crease(), 4, 4, bad)
    bad = GtaoNodeSettings()
    bad.frame_id = -1
    with assert_raises(contains="frame count"):
        check_gtao_node(bad)


def test_the_light_is_scaled_and_alpha_kept() raises:
    var view = a_crease()
    var frame = RenderTarget(SIZE, SIZE, Color(0, 0, 0), FLOAT_TARGET)
    for slot in range(SIZE * SIZE):
        frame.colors[slot] = FloatColor(2, 1, 0.5, 1)
    var settings = a_setting()
    var values = gtao_node_values(view, view.normals(), settings)
    gtao_node_light(frame, view, settings)
    var slot = 4 * SIZE + 4
    assert_true(values[slot] < 0.97 and values[slot] > 0.8)
    # Eight bits, as a `RedFormat` target keeps it.
    var byte = values[slot] * 255
    assert_almost_equal(byte, Float32(Int(byte + 0.5)), atol=1e-3)
    assert_almost_equal(frame.colors[slot].r, 2 * values[slot], atol=1e-6)
    assert_almost_equal(frame.colors[slot].b, 0.5 * values[slot], atol=1e-6)
    assert_equal(frame.colors[slot].a, Float32(1))


def test_the_pass_darkens_a_corner() raises:
    var scene = Scene()
    var assets = Assets()
    var floor = Object3D()
    floor.set_position(0, -0.55, 0)
    scene.add_mesh(
        Mesh(
            assets.geometries.add(
                box(Length(4, METER), Length(0.1, METER), Length(4, METER))
            ),
            assets.materials.add(Material(Color(200, 200, 200), kind=BASIC)),
            scene.add(floor^),
        )
    )
    scene.add_mesh(
        Mesh(
            assets.geometries.add(
                box(Length(1, METER), Length(1, METER), Length(1, METER))
            ),
            assets.materials.add(Material(Color(200, 200, 200), kind=BASIC)),
            scene.add(Object3D()),
        )
    )
    scene.update()
    var camera = PerspectiveCamera(
        Angle(40, DEGREE), 1, Length(0.1, METER), Length(20, METER)
    )
    camera.place(Vector3(0, 0.8, 4), Vector3(0, 0, 0))
    var passes = List[Pass]()
    passes.append(gtao_node_pass())
    assert_true(OUTPUT_NORMAL in frame_outputs(passes))
    var plain = EffectComposer()
    plain.add_pass(render_pass())
    var dark = EffectComposer()
    dark.add_pass(render_pass())
    dark.add_pass(gtao_node_pass(use_temporal_filtering=True))
    assert_true(dark.passes[1].kind == GTAO_NODE)
    var renderer = Renderer(32, 32)
    var before = plain.render(renderer, scene, assets, camera)
    var after = dark.render(renderer, scene, assets, camera)
    assert_equal(dark.passes[1].gtao_node.frame_id, 1)
    var darker = 0
    for y in range(32):
        for x in range(32):
            var was = Int(before.get_pixel(x, y).r)
            var now = Int(after.get_pixel(x, y).r)
            assert_true(now <= was)
            if now < was - 4:
                darker += 1
    # The line where the block meets the floor, and not the whole frame.
    assert_true(darker > 8 and darker < 500, String(darker))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
