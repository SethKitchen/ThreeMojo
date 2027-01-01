# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Tests for the composer's use of three.js r188's `DenoiseNode`: the pass
over the frame, and the denoiser of an SSGI and of an SSR node pass. The
filter itself is tested in `test_svgf.mojo`; here each pass must give what
the filter gives for the pass's own signal."""

from core.assets import Assets
from postprocessing.composer import (
    RECURRENT_DENOISER,
    SVGF,
    SVGF_DENOISER,
    EffectComposer,
    Pass,
    PassDenoiser,
    check_pass,
    frame_outputs,
    ssgi_pass,
    ssr_node_pass,
    svgf_pass,
)
from postprocessing.ssgi import (
    ScreenInputs,
    ssgi_composite,
    ssgi_signal,
    ssgi_size,
    widened,
)
from postprocessing.ssr_node import (
    next_noise_index,
    scaled_size,
    ssr_node_add,
    ssr_node_signal,
)
from postprocessing.svgf import (
    COVERAGE_ALPHA,
    IGNORED_ALPHA,
    SIGNAL_ALPHA,
    SvgfFrame,
    SvgfHistory,
    svgf_denoise,
)
from render.framebuffer import Color, FloatColor
from render.target import FLOAT_TARGET, OUTPUT_VELOCITY, RenderTarget
from renderers.renderer import Renderer
from std.testing import (
    TestSuite,
    assert_almost_equal,
    assert_equal,
    assert_false,
    assert_raises,
    assert_true,
)
from test_ssr_node import SIZE, a_camera, a_scene, view_of, world_of
from units.si import Length, METER


def drawn_for(step: Pass) raises -> RenderTarget:
    """Return a metal floor and a red box, drawn with the attachments that
    a pass reads."""
    var assets = Assets()
    var scene = a_scene(assets, 0.4)
    var renderer = Renderer(SIZE, SIZE)
    var target = RenderTarget(
        SIZE, SIZE, Color(0, 0, 0), FLOAT_TARGET, frame_outputs([step.copy()])
    )
    renderer.set_background(Color(0, 0, 0))
    renderer.render_into(target, scene, assets, a_camera())
    return target^


def ran(composer_step: Pass, mut frame: RenderTarget) raises -> Pass:
    """Run one pass over a frame, and return the pass as it is after."""
    var assets = Assets()
    var scene = a_scene(assets, 0.4)
    var composer = EffectComposer()
    composer.add_pass(composer_step.copy())
    composer.run_step(
        0, frame, Renderer(SIZE, SIZE), scene, assets, a_camera(), 0
    )
    return composer.passes[0].copy()


def speckle(mut frame: RenderTarget):
    """Lay a pixel checker over the frame's light."""
    for slot in range(SIZE * SIZE):
        var gray = Float32(0.2)
        if (slot % SIZE + slot // SIZE) % 2 == 0:
            gray = 0.6
        frame.colors[slot] = FloatColor(gray, gray, gray, 1)


def assert_same_light(a: RenderTarget, b: RenderTarget) raises:
    """Check that two frames hold the same light."""
    for slot in range(SIZE * SIZE):
        assert_almost_equal(a.colors[slot].r, b.colors[slot].r, atol=1e-6)
        assert_almost_equal(a.colors[slot].g, b.colors[slot].g, atol=1e-6)
        assert_almost_equal(a.colors[slot].b, b.colors[slot].b, atol=1e-6)


def test_the_pass_filters_the_frame_where_it_has_a_surface() raises:
    var step = svgf_pass(temporal=False)
    assert_true(step.kind == SVGF)
    assert_true(step.kind.is_valid())
    assert_true(step.svgf.alpha == IGNORED_ALPHA)
    var frame = drawn_for(step)
    assert_false(frame.has_velocities())
    speckle(frame)
    var before = frame.colors.copy()
    var camera_view = world_of()
    camera_view.invert()
    var clean = svgf_denoise(
        before,
        SIZE,
        SIZE,
        SvgfFrame(view_of(frame), camera_view),
        step.svgf,
    )
    var after = ran(step, frame)
    assert_equal(after.svgf_history.width, 0)
    # The floor in front of the box, and the empty corner above it.
    var floor = (SIZE - 3) * SIZE + SIZE // 2
    assert_almost_equal(frame.colors[floor].r, clean[floor].r, atol=1e-6)
    assert_true(abs(before[floor].r - 0.4) > 0.19)
    assert_true(abs(frame.colors[floor].r - 0.4) < 0.12)
    assert_equal(frame.colors[floor].a, 1)
    assert_equal(frame.colors[0].r, before[0].r)
    assert_equal(frame.colors[1].r, before[1].r)
    # A pixel that holds data is not light, so it stays as it is.
    frame.colors = before.copy()
    frame.data[floor] = True
    _ = ran(step, frame)
    assert_equal(frame.colors[floor].r, before[floor].r)
    assert_true(abs(frame.colors[floor + 1].r - before[floor + 1].r) > 0.05)


def test_the_pass_keeps_its_history() raises:
    var step = svgf_pass()
    assert_true(OUTPUT_VELOCITY in frame_outputs([step.copy()]))
    var frame = drawn_for(step)
    speckle(frame)
    var once = ran(step, frame)
    assert_equal(once.svgf_history.width, SIZE)
    var floor = (SIZE - 3) * SIZE + SIZE // 2
    assert_equal(once.svgf_history.length[floor], 1)
    var again = drawn_for(step)
    speckle(again)
    var twice = ran(once, again)
    assert_equal(twice.svgf_history.length[floor], 2)


def test_an_ssgi_pass_can_run_the_svgf_filter() raises:
    var step = ssgi_pass(
        denoise=True, resolution_scale=0.5, denoiser=SVGF_DENOISER
    )
    assert_true(step.svgf.alpha == SIGNAL_ALPHA)
    assert_true(OUTPUT_VELOCITY in frame_outputs([step.copy()]))
    var frame = drawn_for(step)
    var want = drawn_for(step)
    var after = ran(step, frame)
    var width = ssgi_size(SIZE, step.ssgi)
    assert_equal(after.svgf_history.width, width)
    assert_equal(after.temporal_denoise.frame_id, 0)
    assert_equal(after.ssgi.frame_id, 1)
    # The raw signal, filtered with the AO in alpha, then widened.
    var raw = ssgi_signal(ScreenInputs(want, view_of(want)), step.ssgi)
    var camera_view = world_of()
    camera_view.invert()
    var history = SvgfHistory()
    var clean = svgf_denoise(
        raw,
        width,
        width,
        SvgfFrame(view_of(want), camera_view, want.velocities.copy()),
        step.svgf,
        history,
    )
    ssgi_composite(want, widened(clean, width, width, SIZE, SIZE))
    assert_same_light(frame, want)


def test_an_ssr_node_pass_can_run_the_svgf_filter() raises:
    var step = ssr_node_pass(
        max_distance=Length(3, METER),
        quality=1,
        stochastic=True,
        denoise=True,
        denoiser=SVGF_DENOISER,
    )
    step.ssr_node.resolution_scale = 0.5
    assert_true(step.svgf.alpha == COVERAGE_ALPHA)
    var frame = drawn_for(step)
    var want = drawn_for(step)
    var after = ran(step, frame)
    var width = scaled_size(SIZE, 0.5)
    assert_equal(after.svgf_history.width, width)
    assert_equal(after.temporal_denoise.frame_id, 0)
    # The rays' light and coverage, filtered as a reflection, then added
    # by the coverage.
    var settings = step.ssr_node
    settings.noise_index = next_noise_index(settings.noise_index)
    var raw = ssr_node_signal(want, view_of(want), world_of(), settings)
    var roughness = List[Float32]()
    for slot in range(SIZE * SIZE):
        roughness.append(want.metal_roughs[slot].y)
    var camera_view = world_of()
    camera_view.invert()
    var history = SvgfHistory()
    var clean = svgf_denoise(
        raw.light,
        width,
        width,
        SvgfFrame(
            view_of(want), camera_view, want.velocities.copy(), roughness^
        ),
        step.svgf,
        history,
        raw.hit_distance,
    )
    var lit = 0
    for slot in range(len(clean)):
        if clean[slot].a > 0:
            lit += 1
        clean[slot] = clean[slot].premultiplied()
    assert_true(lit > 0)
    ssr_node_add(want, view_of(want), clean, width, width)
    assert_same_light(frame, want)


def test_the_denoiser_and_its_settings_are_checked() raises:
    assert_true(RECURRENT_DENOISER.is_valid())
    assert_true(SVGF_DENOISER.is_valid())
    assert_false(PassDenoiser(2).is_valid())
    assert_true(ssgi_pass(denoise=True).denoiser == RECURRENT_DENOISER)
    with assert_raises(contains="denoiser must be one of the two"):
        _ = ssgi_pass(denoise=True, denoiser=PassDenoiser(2))
    with assert_raises(contains="at least one frame"):
        _ = svgf_pass(max_frames=0)
    var step = svgf_pass()
    step.svgf.luminance_phi = -1
    with assert_raises(contains="must not be negative"):
        check_pass(step)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
