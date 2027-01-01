# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""The SVGF denoiser against numbers from a transcription of three.js r188's
`DenoiseNode`: `assets/svgf/reference.py`, which builds the same frames."""

from cameras.orthographic_camera import centered
from cameras.perspective_camera import PerspectiveCamera
from math.matrix4 import Matrix4
from math.vector2 import Vector2
from math.vector3 import Vector3
from postprocessing.screen_space import DepthView
from postprocessing.svgf import (
    COVERAGE_ALPHA,
    FAST_SVGF,
    IGNORED_ALPHA,
    QUALITY_SVGF,
    SIGNAL_ALPHA,
    SvgfAlpha,
    SvgfFrame,
    SvgfHistory,
    SvgfQuality,
    SvgfSettings,
    SvgfTexture,
    check_svgf,
    svgf_denoise,
    svgf_denoise_texture,
    svgf_hit_factor,
    svgf_step,
)
from render.framebuffer import FloatColor
from std.testing import (
    TestSuite,
    assert_almost_equal,
    assert_equal,
    assert_raises,
    assert_true,
)
from units.si import Angle, DEGREE, Length, METER

comptime W = 8
comptime H = 6
comptime NEAR = Length(0.1, METER)
comptime FAR = Length(20, METER)


def signal(frame: Int, w: Int = W, h: Int = H) -> List[FloatColor]:
    """Return the reference's noisy signal at a frame."""
    var out = List[FloatColor]()
    var s = frame * 3
    for slot in range(w * h):
        var x = slot % w
        var y = slot // w
        out.append(
            FloatColor(
                Float32((x * 7 + y * 13 + s) % 11) / 10,
                Float32((x * 3 + y * 5 + s) % 7) / 6,
                Float32((x * 2 + y * 11 + s) % 5) / 4,
                Float32((x * 5 + y * 3 + s) % 6) / 5,
            )
        )
    return out^


def surface_normal(x: Int) -> Vector3:
    """Return the reference's normal of a column."""
    var normal = Vector3(0.2, 0.1, 1) if x < 5 else Vector3(-0.1, 0.2, 1)
    normal.normalize()
    return normal


def a_view(orthographic: Bool = False) raises -> DepthView:
    """Return the reference's depth: a slope, a wall and two empty pixels."""
    var projection: Matrix4
    if orthographic:
        projection = centered(
            Length(4, METER), Float32(W) / H, NEAR, FAR
        ).projection_matrix()
    else:
        projection = PerspectiveCamera(
            Angle(60, DEGREE), Float32(W) / H, NEAR, FAR
        ).projection_matrix()
    var depth = List[Float32]()
    var normals = List[Vector3]()
    for slot in range(W * H):
        var x = slot % W
        normals.append(surface_normal(x))
        if slot < W and x >= 6:
            depth.append(1)
            continue
        var z = -(2 + Float32(0.05) * Float32(x)) if x < 5 else Float32(-2.6)
        depth.append(projection.transform_point(Vector3(0, 0, z)).z)
    return DepthView(depth, W, H, projection, NEAR, FAR, normals=normals)


def a_frame(
    index: Int = 0,
    orthographic: Bool = False,
    rough: Bool = False,
    velocity: Vector2 = Vector2(0.1, -0.05),
) raises -> SvgfFrame:
    """Return the reference's guides at a frame. The camera moves left."""
    var view = Matrix4()
    view.elements[12] = Float32(0.05) * Float32(index)
    var roughness = List[Float32]()
    if rough:
        for slot in range(W * H):
            roughness.append(0.1 if slot % W < 3 else Float32(0.5))
    return SvgfFrame(
        a_view(orthographic),
        view,
        List[Vector2](length=W * H, fill=velocity),
        roughness^,
    )


def hits() -> List[Float32]:
    """Return the reference's hit distances."""
    var out = List[Float32]()
    for slot in range(W * H):
        out.append(Float32((slot % W + 2 * (slot // W)) % 5) * 0.7)
    out[3 * W + 5] = 2000
    return out^


def seen(
    got: List[FloatColor], x: Int, y: Int, expected: FloatColor, w: Int = W
) raises:
    """Require a pixel to have the reference's four numbers."""
    var pixel = got[y * w + x]
    assert_almost_equal(pixel.r, expected.r, atol=2e-3)
    assert_almost_equal(pixel.g, expected.g, atol=2e-3)
    assert_almost_equal(pixel.b, expected.b, atol=2e-3)
    assert_almost_equal(pixel.a, expected.a, atol=2e-3)


def settings_of(quality: SvgfQuality, alpha: SvgfAlpha) -> SvgfSettings:
    """Return the defaults with a preset and an alpha."""
    var out = SvgfSettings()
    out.quality = quality
    out.alpha = alpha
    return out


def over_time(
    frames: Int,
    settings: SvgfSettings,
    reflection: Bool,
    orthographic: Bool = False,
) raises -> List[FloatColor]:
    """Return the last of some frames with a history."""
    var history = SvgfHistory()
    var out = List[FloatColor]()
    for index in range(frames):
        out = svgf_denoise(
            signal(index),
            W,
            H,
            a_frame(index, orthographic, reflection),
            settings,
            history,
            hits() if reflection else List[Float32](),
        )
    return out^


def test_one_frame_is_filtered_as_three_js_filters_it() raises:
    var out = svgf_denoise(signal(0), W, H, a_frame(), SvgfSettings())
    seen(out, 2, 2, FloatColor(0.481133, 0.447063, 0.533789, 1))
    seen(out, 5, 3, FloatColor(0.541288, 0.369114, 0.532017, 1))
    seen(out, 3, 4, FloatColor(0.505511, 0.487056, 0.506308, 1))
    # A pixel with no surface keeps its color.
    var sky = signal(0)[7]
    assert_equal(out[7].r, sky.r)
    assert_equal(out[7].b, sky.b)


def test_the_quality_preset_fits_a_plane_and_filters_the_alpha() raises:
    var out = svgf_denoise(
        signal(0), W, H, a_frame(), settings_of(QUALITY_SVGF, SIGNAL_ALPHA)
    )
    seen(out, 2, 2, FloatColor(0.516127, 0.498689, 0.467063, 0.541741))
    seen(out, 5, 3, FloatColor(0.641044, 0.452000, 0.586159, 0.609758))
    seen(out, 3, 4, FloatColor(0.561719, 0.385061, 0.347693, 0.587577))


def test_the_light_is_weighed_by_its_coverage() raises:
    var out = svgf_denoise(
        signal(0),
        W,
        H,
        a_frame(rough=True),
        settings_of(FAST_SVGF, COVERAGE_ALPHA),
    )
    seen(out, 2, 2, FloatColor(0.497597, 0.465027, 0.481270, 0.535116))
    seen(out, 5, 3, FloatColor(0.645038, 0.455259, 0.526561, 0.488522))
    seen(out, 3, 4, FloatColor(0.546041, 0.405940, 0.364654, 0.468015))
    # A frame with no light anywhere is black, with no coverage.
    var empty = List[FloatColor](length=W * H, fill=FloatColor(9, 9, 9, 0))
    var dark = svgf_denoise(
        empty, W, H, a_frame(), settings_of(FAST_SVGF, COVERAGE_ALPHA)
    )
    seen(dark, 2, 2, FloatColor(0, 0, 0, 0))


def test_a_signal_can_be_smaller_than_the_frame() raises:
    var out = svgf_denoise(signal(0, 4, 3), 4, 3, a_frame(), SvgfSettings())
    seen(out, 1, 1, FloatColor(0.473411, 0.413971, 0.514349, 1), 4)
    seen(out, 2, 2, FloatColor(0.485779, 0.404106, 0.354394, 1), 4)
    seen(out, 3, 1, FloatColor(0.374185, 0.284630, 0.405121, 1), 4)


def test_frames_are_mixed_into_the_history() raises:
    var fast = over_time(3, SvgfSettings(), False)
    seen(fast, 2, 2, FloatColor(0.490407, 0.505628, 0.499621, 0.333333))
    seen(fast, 5, 3, FloatColor(0.526362, 0.461710, 0.497293, 0.333333))
    seen(fast, 3, 4, FloatColor(0.487396, 0.516482, 0.491579, 0.333333))
    var both = over_time(6, settings_of(QUALITY_SVGF, SIGNAL_ALPHA), False)
    seen(both, 2, 2, FloatColor(0.485115, 0.503029, 0.489474, 0.462146))
    seen(both, 5, 3, FloatColor(0.484900, 0.465285, 0.516555, 0.492392))
    seen(both, 3, 4, FloatColor(0.491078, 0.498936, 0.491459, 0.452272))


def test_a_reflection_follows_the_point_it_reflects() raises:
    var fine = over_time(3, settings_of(QUALITY_SVGF, IGNORED_ALPHA), True)
    seen(fine, 2, 2, FloatColor(0.538085, 0.471111, 0.615967, 0.333333))
    seen(fine, 5, 3, FloatColor(0.374631, 0.451509, 0.645260, 0.333333))
    seen(fine, 3, 4, FloatColor(0.421633, 0.348754, 0.404535, 0.333333))
    var covered = over_time(3, settings_of(FAST_SVGF, COVERAGE_ALPHA), True)
    seen(covered, 2, 2, FloatColor(0.409185, 0.387761, 0.526012, 0.607812))
    seen(covered, 5, 3, FloatColor(0.500043, 0.324377, 0.769389, 0.558784))
    seen(covered, 3, 4, FloatColor(0.299861, 0.339876, 0.407091, 0.443133))
    var flat = over_time(3, SvgfSettings(), True, True)
    seen(flat, 2, 2, FloatColor(0.631834, 0.443672, 0.583039, 0.333333))
    seen(flat, 5, 3, FloatColor(0.416916, 0.450026, 0.592571, 0.333333))
    seen(flat, 3, 4, FloatColor(0.614421, 0.262640, 0.341315, 0.333333))


def test_a_lost_history_starts_again() raises:
    # The alpha of a frame with no history is one: the whole weight is the
    # frame's own.
    var history = SvgfHistory()
    var settings = SvgfSettings()
    var first = svgf_denoise(signal(0), W, H, a_frame(), settings, history)
    assert_almost_equal(first[2 * W + 2].a, 1, atol=1e-6)
    var second = svgf_denoise(signal(0), W, H, a_frame(), settings, history)
    assert_almost_equal(second[2 * W + 2].a, 0.5, atol=1e-6)
    # Every pixel was off the image, by a long way and by no number.
    var away = a_frame(velocity=Vector2(1e20, 0))
    var third = svgf_denoise(signal(0), W, H, away, settings, history)
    assert_almost_equal(third[2 * W + 2].a, 1, atol=1e-6)
    var lost = a_frame(velocity=Vector2(Float32.max_finite * 2, 0))
    var fourth = svgf_denoise(signal(0), W, H, lost, settings, history)
    assert_almost_equal(fourth[2 * W + 2].a, 1, atol=1e-6)
    # The camera jumped forward, so the surfaces are not where they were.
    var jumped = a_frame()
    jumped.camera_view.elements[14] = 1
    var fifth = svgf_denoise(signal(0), W, H, jumped, settings, history)
    assert_almost_equal(fifth[2 * W + 2].a, 1, atol=1e-6)
    # A reset, and a signal of another size.
    history.reset()
    var sixth = svgf_denoise(signal(0), W, H, jumped, settings, history)
    assert_almost_equal(sixth[2 * W + 2].a, 1, atol=1e-6)
    var small = svgf_denoise(signal(0, 4, 3), 4, 3, jumped, settings, history)
    assert_almost_equal(small[1 * 4 + 1].a, 1, atol=1e-6)
    assert_equal(history.width, 4)
    # As wide as the last signal, and twice as high.
    var tall = svgf_denoise(signal(0, 4, 6), 4, 6, jumped, settings, history)
    assert_almost_equal(tall[2 * 4 + 1].a, 1, atol=1e-6)
    assert_equal(history.height, 6)


def test_a_reflection_behind_the_last_camera_is_not_followed() raises:
    """The last camera was ten meters ahead, so the reflected points are
    behind it. The surfaces are too, and the history is dropped."""
    var history = SvgfHistory()
    var ahead = a_frame(rough=True)
    ahead.camera_view.elements[14] = 10
    _ = svgf_denoise(signal(0), W, H, ahead, SvgfSettings(), history, hits())
    var back = a_frame(rough=True)
    var out = svgf_denoise(
        signal(0), W, H, back, SvgfSettings(), history, hits()
    )
    var alone = SvgfHistory()
    var want = svgf_denoise(
        signal(0), W, H, back, SvgfSettings(), alone, hits()
    )
    for slot in range(W * H):
        assert_equal(out[slot].r, want[slot].r)
        assert_equal(out[slot].a, want[slot].a)


def test_a_surface_of_one_texel_keeps_its_light() raises:
    """The texel has no neighbor on its surface, so its own light is all
    the filter has to take its noise from, and its light is its own."""
    var frame = a_frame()
    var depth = frame.view.depth[3 * W + 3]
    frame.view.depth = List[Float32](length=W * H, fill=1)
    frame.view.depth[3 * W + 3] = depth
    var out = svgf_denoise(
        signal(0), W, H, frame, settings_of(QUALITY_SVGF, SIGNAL_ALPHA)
    )
    var own = signal(0)[3 * W + 3]
    seen(out, 3, 3, own)
    seen(out, 4, 3, signal(0)[3 * W + 4])


def test_the_history_follows_the_jitter_of_the_projection() raises:
    # A jitter of a whole pixel moves the history by that pixel. Without
    # velocity, the history of a still picture is then the same picture.
    for orthographic in [False, True]:
        var history = SvgfHistory()
        var settings = SvgfSettings()
        var still = a_frame(0, orthographic, velocity=Vector2(0, 0))
        # One depth, so that the moved surface is still the same plane.
        var depth = still.view.depth[2 * W + 2]
        still.view.depth = List[Float32](length=W * H, fill=depth)
        _ = svgf_denoise(signal(0), W, H, still, settings, history)
        var moved = still.view.projection
        moved.elements[12 if orthographic else 8] += 2.0 / W
        still.view.projection = moved
        moved.invert()
        still.view.inverse = moved
        _ = svgf_denoise(signal(0), W, H, still, settings, history)
        assert_almost_equal(abs(history.jitter.x), 1 / Float32(W), atol=1e-6)
        # The pixel's own column was one to the side.
        var x = 1 if orthographic else 3
        var mean = (signal(0)[2 * W + 2].r + signal(0)[2 * W + x].r) / 2
        assert_almost_equal(history.color[2 * W + 2].r, mean, atol=1e-3)


def test_a_light_that_changes_drops_the_history() raises:
    var history = SvgfHistory()
    var settings = SvgfSettings()
    var still = a_frame(velocity=Vector2(0, 0))
    var dark = List[FloatColor](length=W * H, fill=FloatColor(0, 0, 0, 1))
    var bright = List[FloatColor](length=W * H, fill=FloatColor(5, 5, 5, 1))
    for _ in range(6):
        _ = svgf_denoise(dark, W, H, still, settings, history)
    assert_almost_equal(history.length[2 * W + 2], 6, atol=1e-5)
    var after = svgf_denoise(bright, W, H, still, settings, history)
    assert_almost_equal(after[2 * W + 2].r, 5, atol=1e-4)
    # The background holds no frame.
    assert_equal(history.length[7], 0)


def test_a_map_is_filtered_over_its_surfaces() raises:
    var out = svgf_denoise_texture(
        signal(0), a_map(True), settings_of(QUALITY_SVGF, IGNORED_ALPHA)
    )
    seen(out, 2, 2, FloatColor(0.483651, 0.522780, 0.510825, 1))
    seen(out, 5, 3, FloatColor(0.657088, 0.434302, 0.596537, 1))
    seen(out, 7, 5, FloatColor(0.408123, 0.506942, 0.459965, 1))
    # Without a variance, with a coverage.
    var covered = svgf_denoise_texture(
        signal(0), a_map(False), settings_of(FAST_SVGF, COVERAGE_ALPHA)
    )
    seen(covered, 2, 2, FloatColor(0.622004, 0.360400, 0.374604, 1))
    seen(covered, 5, 3, FloatColor(0.788390, 0.344927, 0.729437, 1))
    seen(covered, 0, 0, FloatColor(0.405199, 0.700806, 0.527481, 0))
    # A map with no data at all has nothing to fill it with.
    var empty = List[FloatColor](length=W * H, fill=FloatColor(1, 2, 3, 0))
    var kept = svgf_denoise_texture(
        empty, a_map(False), settings_of(FAST_SVGF, COVERAGE_ALPHA)
    )
    seen(kept, 4, 4, FloatColor(1, 2, 3, 0))


def a_map(known: Bool) raises -> SvgfTexture:
    """Return the reference's map: two charts, and a variance if known."""
    var positions = List[Vector3]()
    var normals = List[Vector3]()
    var ids = List[Float32]()
    var variance = List[Float32]()
    for slot in range(W * H):
        var x = slot % W
        var y = slot // W
        var z = Float32(x) * 0.02 if x < 5 else Float32(0.3)
        positions.append(Vector3(Float32(x) * 0.1, Float32(y) * 0.1, z))
        normals.append(surface_normal(x))
        ids.append(1 if x < 5 else Float32(2))
        if known:
            var hole = (x == 2 and y == 2) or (x == 7 and y == 5)
            variance.append(-1 if hole else Float32((x + y) % 3) * 0.02)
    return SvgfTexture(W, H, positions^, normals^, ids^, variance^)


def test_a_texel_without_a_normal_keeps_its_color() raises:
    var texture = a_map(True)
    texture.normals[3 * W + 2] = Vector3(0, 0, 0)
    texture.variance[3 * W + 2] = 0.01
    var out = svgf_denoise_texture(signal(0), texture^, SvgfSettings())
    assert_equal(out[3 * W + 2].r, signal(0)[3 * W + 2].r)


def test_the_helpers() raises:
    assert_equal(svgf_hit_factor(1, 3), 0.25)
    assert_equal(svgf_hit_factor(0, 3), 1)
    assert_equal(svgf_hit_factor(1000, 3), 1)
    assert_equal(svgf_step(FAST_SVGF, 2), 9)
    assert_equal(svgf_step(QUALITY_SVGF, 2), 4)


def test_the_settings_are_checked() raises:
    check_svgf(SvgfSettings())
    var bad = SvgfSettings()
    bad.quality = SvgfQuality(7)
    with assert_raises(contains="fast or quality"):
        check_svgf(bad)
    bad = SvgfSettings()
    bad.alpha = SvgfAlpha(7)
    with assert_raises(contains="one of the three"):
        check_svgf(bad)
    bad = SvgfSettings()
    bad.normal_phi = Float32.max_finite * 2
    with assert_raises(contains="finite"):
        check_svgf(bad)
    bad = SvgfSettings()
    bad.luminance_phi = -1
    with assert_raises(contains="negative"):
        check_svgf(bad)
    bad = SvgfSettings()
    bad.normal_phi = -1
    with assert_raises(contains="negative"):
        check_svgf(bad)
    bad = SvgfSettings()
    bad.relative_noise = -1
    with assert_raises(contains="negative"):
        check_svgf(bad)
    bad = SvgfSettings()
    bad.plane_phi = 0
    with assert_raises(contains="positive"):
        check_svgf(bad)
    bad = SvgfSettings()
    bad.max_frames = 0.5
    with assert_raises(contains="one frame"):
        check_svgf(bad)
    bad = SvgfSettings()
    for passes in [0, 12]:
        bad.iterations = passes
        with assert_raises(contains="11 passes"):
            check_svgf(bad)
    # The passes can be named.
    var one = SvgfSettings()
    one.iterations = 1
    var out = svgf_denoise(signal(0), W, H, a_frame(), one)
    assert_true(out[2 * W + 2].r != signal(0)[2 * W + 2].r)


def test_the_inputs_are_checked() raises:
    var short = List[FloatColor](length=3, fill=FloatColor(0, 0, 0, 1))
    with assert_raises(contains="one value a pixel"):
        _ = svgf_denoise(short, W, H, a_frame(), SvgfSettings())
    with assert_raises(contains="needs a size"):
        _ = svgf_denoise(short, 0, H, a_frame(), SvgfSettings())
    with assert_raises(contains="one velocity a pixel"):
        _ = SvgfFrame(a_view(), Matrix4(), [Vector2(0, 0)])
    with assert_raises(contains="one roughness a pixel"):
        _ = SvgfFrame(a_view(), Matrix4(), List[Vector2](), [Float32(1)])
    var history = SvgfHistory()
    with assert_raises(contains="needs the frame's velocities"):
        _ = svgf_denoise(
            signal(0),
            W,
            H,
            SvgfFrame(a_view(), Matrix4()),
            SvgfSettings(),
            history,
        )
    with assert_raises(contains="and a roughness"):
        _ = svgf_denoise(
            signal(0), W, H, a_frame(), SvgfSettings(), history, hits()
        )
    with assert_raises(contains="one entry a pixel"):
        _ = svgf_denoise(
            signal(0),
            W,
            H,
            a_frame(rough=True),
            SvgfSettings(),
            history,
            [Float32(1)],
        )
    with assert_raises(contains="one of each guide"):
        _ = SvgfTexture(1, 1, List[Vector3](), List[Vector3](), List[Float32]())
    var one: List[Vector3] = [Vector3(0, 0, 1)]
    with assert_raises(contains="one of each guide"):
        _ = SvgfTexture(1, 1, one.copy(), List[Vector3](), [Float32(1)])
    with assert_raises(contains="one of each guide"):
        _ = SvgfTexture(1, 1, one.copy(), one.copy(), List[Float32]())
    with assert_raises(contains="one of each guide"):
        _ = SvgfTexture(
            1, 1, one.copy(), one.copy(), [Float32(1)], [Float32(0), 0]
        )
    with assert_raises(contains="no second signal"):
        _ = svgf_denoise_texture(
            signal(0), a_map(False), settings_of(FAST_SVGF, SIGNAL_ALPHA)
        )


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
