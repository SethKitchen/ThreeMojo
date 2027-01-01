# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""An edge-aware denoiser that knows the noise of each pixel: three.js
r188's `DenoiseNode`, from `examples/jsm/tsl/display/DenoiseNode.js`, after
the SVGF paper. `postprocessing.denoise` holds the node it replaced.

**The filter.** Each pass averages nine taps, and each next pass spreads
them wider. A tap counts less where its normal differs, where it leaves the
pixel's tangent plane, and where its luminance differs by more than
`luminance_phi` standard deviations of the noise. Each pass also carries
the noise that it leaves, so the next pass is stricter. A tap on another
surface counts nothing.

**The two presets.** `FAST_SVGF` takes two passes with flat taps, one and
three pixels apart. `QUALITY_SVGF` takes one pass more, weighs the middle
taps more, and fits a plane through the taps, so a gradient stays a
gradient.

**The noise.** Without a history, the noise is estimated from the second
differences of the signal, which do not see a gradient. With one, it is the
variance of the pixel's luminance over the frames.

**The history.** `svgf_denoise` with a `SvgfHistory` mixes each frame into
the last ones, up to `max_frames`. A pixel finds its place in the last
frame by its velocity. A smooth reflection finds it by the point it
reflects. History on another surface is dropped, and so is history that
the light has left behind: a short fast history bounds the long one.

**The alpha.** `SvgfAlpha` says what the signal's alpha holds. With
`COVERAGE_ALPHA` the light is weighted by it, so an empty pixel does not
darken its neighbors.

**A texture.** `svgf_denoise_texture` filters a map, such as a light map,
with the world position and normal of each texel in place of the frame's
depth. It then fills the texels without data from their neighbors.

**What this port leaves out.** three.js keeps its targets in half floats
and its normals in two of them. This port keeps the floats. three.js packs
the surface's id and the history's length in one number. This port keeps
two lists.
"""

from core.ordinal import ordinal_valid, require_non_negative, require_valid
from core.extent import require_positive_extent, require_texel_count
from math.finite import require_finite_group
from math.matrix4 import Matrix4
from math.smoothstep import smoothstep
from math.utils import mix_delta, rec709_luminance
from math.vector2 import Vector2
from math.vector3 import Vector3
from postprocessing.display_nodes import exp_f
from postprocessing.screen_space import DepthView
from postprocessing.temporal_denoise import view_position
from render.framebuffer import FloatColor
from std.math import atan, floor, isfinite, max, min, pow, sqrt
from units.si import Length, METER

# The frames after which the variance of a pixel over time is trusted over
# the one estimated from its neighbors: `HISTORY_FIX`.
comptime SVGF_HISTORY_FIX = Float32(4)
# The length of the fast history that bounds the long one: `FAST_FRAMES`.
comptime SVGF_FAST_FRAMES = Float32(4)
# How far from the tangent plane a texel of the history can lie, as a share
# of the distance: `PLANE_TOLERANCE`.
comptime SVGF_PLANE_TOLERANCE = Float32(0.02)
# How fast a tap's weight falls with its difference of roughness and of hit
# distance: `ROUGHNESS_PHI` and `HIT_DISTANCE_PHI`.
comptime SVGF_ROUGHNESS_PHI = Float32(20)
comptime SVGF_HIT_DISTANCE_PHI = Float32(8)
# A hit distance at or above this is a ray that hit nothing, in meters.
comptime SVGF_NO_HIT = Float32(1000)
# The most passes a filter can take. The taps of the last one are then
# `3^10` pixels apart.
comptime MAX_SVGF_ITERATIONS = 11


@fieldwise_init
struct SvgfQuality(Equatable, ImplicitlyCopyable, Writable):
    """A preset of the filter, three.js's `quality`, as a type rather than a
    string. It does not stop `SvgfQuality(7)`, which `check_svgf`
    refuses."""

    var value: Int

    def is_valid(self) -> Bool:
        """Return True if this is one of the two presets.

        Returns:
            Whether the value names a preset.
        """
        return ordinal_valid(self.value, 1)


# `'fast'`, three.js's default.
comptime FAST_SVGF = SvgfQuality(0)
# `'quality'`.
comptime QUALITY_SVGF = SvgfQuality(1)


@fieldwise_init
struct SvgfAlpha(Equatable, ImplicitlyCopyable, Writable):
    """What the signal's alpha holds, three.js's `alpha` and `coverage`
    options in one type. It does not stop `SvgfAlpha(7)`, which
    `check_svgf` refuses."""

    var value: Int

    def is_valid(self) -> Bool:
        """Return True if this is one of the three meanings.

        Returns:
            Whether the value names a meaning.
        """
        return ordinal_valid(self.value, 2)


# Nothing. The result's alpha is one, or with a history the weight of the
# current frame in it. three.js's default.
comptime IGNORED_ALPHA = SvgfAlpha(0)
# A second signal, such as the occlusion beside an SSGI's light: `alpha`.
comptime SIGNAL_ALPHA = SvgfAlpha(1)
# How much of the pixel the light covers: `coverage`.
comptime COVERAGE_ALPHA = SvgfAlpha(2)


struct SvgfSettings(ImplicitlyCopyable):
    """What the denoiser reads, named as three.js names it, with its
    defaults."""

    var quality: SvgfQuality
    var alpha: SvgfAlpha
    # `iterations`: how many passes. None takes the preset's: two for the
    # fast one, and for the other three in a frame and four in a texture.
    var iterations: Optional[Int]
    # `luminancePhi`: how many standard deviations of the noise two taps
    # may differ by.
    var luminance_phi: Float32
    # `normalPhi`: the power of the normals' similarity.
    var normal_phi: Float32
    # `planePhi`: the sine of the angle from the tangent plane at which a
    # tap loses most of its weight.
    var plane_phi: Float32
    # `relativeNoise`: for a texture without a variance, the noise of a
    # texel as a share of its luminance.
    var relative_noise: Float32
    # `maxFrames`: the longest history, in frames.
    var max_frames: Float32

    def __init__(out self):
        """Start with three.js's defaults."""
        self.quality = FAST_SVGF
        self.alpha = IGNORED_ALPHA
        self.iterations = None
        self.luminance_phi = 3
        self.normal_phi = 64
        self.plane_phi = 0.2
        self.relative_noise = 0.05
        self.max_frames = 8


def check_svgf(settings: SvgfSettings) raises:
    """Refuse settings the denoiser could not use.

    Args:
        settings: The settings.

    Raises:
        Error: If the preset or the alpha is not one of the named ones, a
            number is not finite, a phi or the noise is negative, the plane
            phi is not positive, the longest history is below one frame, or
            there are not one through 11 passes.
    """
    require_valid(
        settings.quality.is_valid(), "An SVGF quality must be fast or quality"
    )
    require_valid(
        settings.alpha.is_valid(), "An SVGF alpha must be one of the three"
    )
    require_finite_group(
        isfinite(settings.luminance_phi)
        and isfinite(settings.normal_phi)
        and isfinite(settings.plane_phi)
        and isfinite(settings.relative_noise)
        and isfinite(settings.max_frames),
        "An SVGF setting must be finite",
    )
    if (
        settings.luminance_phi < 0
        or settings.normal_phi < 0
        or settings.relative_noise < 0
    ):
        raise Error("An SVGF phi or noise must not be negative")
    if settings.plane_phi <= 0:
        raise Error("An SVGF plane phi must be positive")
    if settings.max_frames < 1:
        raise Error("An SVGF history holds at least one frame")
    var count = settings.iterations.or_else(1)
    if count < 1 or count > MAX_SVGF_ITERATIONS:
        raise Error("An SVGF filter takes one through 11 passes")


struct SvgfHistory(Copyable, Movable):
    """What the denoiser keeps from one frame to the next. Start with an
    empty one, and give the same one with each frame."""

    var width: Int
    var height: Int
    # The accumulated signal, and the fast history of its color with the
    # variance of the luminance in alpha.
    var color: List[FloatColor]
    var fast: List[FloatColor]
    # How many frames each pixel holds.
    var length: List[Float32]
    # Each pixel's view-space z, zero where there is no surface.
    var depth: List[Float32]
    var normals: List[Vector3]
    # Each pixel's accumulated hit distance factor.
    var hit_factor: List[Float32]
    # The last frame's camera.
    var view: Matrix4
    var projection: Matrix4
    var projection_inverse: Matrix4
    var jitter: Vector2

    def __init__(out self):
        """Start with no history."""
        self.width = 0
        self.height = 0
        self.color = List[FloatColor]()
        self.fast = List[FloatColor]()
        self.length = List[Float32]()
        self.depth = List[Float32]()
        self.normals = List[Vector3]()
        self.hit_factor = List[Float32]()
        self.view = Matrix4()
        self.projection = Matrix4()
        self.projection_inverse = Matrix4()
        self.jitter = Vector2(0, 0)

    def reset(mut self):
        """Forget the history, as after a cut to another camera: three.js's
        `reset`."""
        self.width = 0
        self.height = 0


struct SvgfFrame(Movable):
    """The frame a signal belongs to: three.js's guides."""

    var view: DepthView
    # One view-space normal a pixel of the frame.
    var normals: List[Vector3]
    # One velocity a pixel of the frame, or empty without a history.
    var velocities: List[Vector2]
    # One roughness a pixel of the frame, or empty for none.
    var roughness: List[Float32]
    # The camera's view matrix.
    var camera_view: Matrix4

    def __init__(
        out self,
        var view: DepthView,
        camera_view: Matrix4,
        var velocities: List[Vector2] = List[Vector2](),
        var roughness: List[Float32] = List[Float32](),
    ) raises:
        """Take a frame's guides.

        Args:
            view: The frame's depth, and its normals where it has them.
            camera_view: The camera's view matrix.
            velocities: One velocity a pixel, which a history needs.
            roughness: One roughness a pixel, for a reflection.

        Raises:
            Error: If a list that is not empty does not have one entry a
                pixel.
        """
        var count = view.width * view.height
        if len(velocities) != 0 and len(velocities) != count:
            raise Error("An SVGF frame needs one velocity a pixel")
        if len(roughness) != 0 and len(roughness) != count:
            raise Error("An SVGF frame needs one roughness a pixel")
        self.normals = view.normals()
        self.view = view^
        self.velocities = velocities^
        self.roughness = roughness^
        self.camera_view = camera_view


struct _Surfaces(Movable):
    """The surface under each texel of the signal: what the filter compares."""

    var width: Int
    var height: Int
    # Each texel's place: in the camera's space in a frame, and in the
    # world in a texture.
    var positions: List[Vector3]
    var normals: List[Vector3]
    # Each texel's surface id, zero for none.
    var ids: List[Float32]
    # Each texel's roughness and hit distance factor, or empty.
    var roughness: List[Float32]
    var hit_factor: List[Float32]
    # How many texels a unit of the hit distance factor covers.
    var footprint: Float32

    def __init__(out self, width: Int, height: Int):
        """Start with no texel."""
        self.width = width
        self.height = height
        self.positions = List[Vector3](capacity=width * height)
        self.normals = List[Vector3](capacity=width * height)
        self.ids = List[Float32](capacity=width * height)
        self.roughness = List[Float32]()
        self.hit_factor = List[Float32]()
        self.footprint = 1

    def held(self, x: Int, y: Int) -> Int:
        """Return a texel's place in the lists, held at the edges."""
        var cx = min(max(x, 0), self.width - 1)
        var cy = min(max(y, 0), self.height - 1)
        return cy * self.width + cx


struct _Signal(Movable):
    """What one pass hands the next: the color with the standard deviation
    of its noise in alpha, minus one for no data, and with a second signal
    that signal and its own deviation."""

    var color: List[FloatColor]
    var second: List[Vector2]

    def __init__(out self, capacity: Int):
        """Start with no texel."""
        self.color = List[FloatColor](capacity=capacity)
        self.second = List[Vector2](capacity=capacity)


def _luminance(color: FloatColor) -> Float32:
    """Return a color's luminance."""
    return rec709_luminance(color.r, color.g, color.b)


def _loaded(color: FloatColor, alpha: SvgfAlpha) -> FloatColor:
    """Return a texel of the signal as the passes read it: weighted by its
    coverage, or with an alpha of one where it holds nothing."""
    if alpha == COVERAGE_ALPHA:
        var a = min(max(color.a, Float32(0)), Float32(1))
        return FloatColor(color.r * a, color.g * a, color.b * a, a)
    if alpha == SIGNAL_ALPHA:
        return color
    return FloatColor(color.r, color.g, color.b, 1)


def svgf_hit_factor(hit: Float32, away: Float32) -> Float32:
    """Return a ray's hit distance as a factor: `h / (h + d)`.

    Args:
        hit: The ray's length, in meters.
        away: The surface's distance from the camera, or the height of the
            view under an orthographic camera.

    Returns:
        The factor, one for a ray that hit nothing.
    """
    if hit > 0 and hit < SVGF_NO_HIT:
        return hit / (hit + away)
    return 1


def _guide_slot(view: DepthView, x: Int, y: Int, w: Int, h: Int) -> Int:
    """Return the frame's pixel under a texel of the signal."""
    var gx = Int((Float32(x) + 0.5) * Float32(view.width) / Float32(w))
    var gy = Int((Float32(y) + 0.5) * Float32(view.height) / Float32(h))
    return min(gy, view.height - 1) * view.width + min(gx, view.width - 1)


def _on_ray(
    view: DepthView, slot: Int, z: Float32, inverse: Matrix4
) -> Vector3:
    """Return the view-space point at a z on the ray through a pixel of the
    frame."""
    var ray = view_position(
        (Float32(slot % view.width) + 0.5) / Float32(view.width),
        (Float32(slot // view.width) + 0.5) / Float32(view.height),
        0.5,
        inverse,
    )
    if view.perspective:
        return ray * (z / ray.z)
    return Vector3(ray.x, ray.y, z)


def _frame_surfaces(frame: SvgfFrame, w: Int, h: Int) -> _Surfaces:
    """Return the surface under each texel of a signal of a size."""
    var out = _Surfaces(w, h)
    ref view = frame.view
    for y in range(h):  # pragma: no branch
        for x in range(w):  # pragma: no branch
            var slot = _guide_slot(view, x, y, w, h)
            var depth = view.depth[slot]
            var shown = depth < 1
            var ray = view_position(
                (Float32(x) + 0.5) / Float32(w),
                (Float32(y) + 0.5) / Float32(h),
                0.5,
                view.inverse,
            )
            var point = Vector3(0, 0, 0)
            if shown:
                var z = view.view_z(depth)
                point = Vector3(ray.x, ray.y, z)
                if view.perspective:
                    point = ray * (z / ray.z)
            out.positions.append(point)
            out.normals.append(frame.normals[slot])
            out.ids.append(1 if shown else Float32(0))
            if len(frame.roughness) != 0:
                out.roughness.append(frame.roughness[slot])
    return out^


# The eight texels around one and the one itself, as the shader lists them.
comptime _NEAR_X = SIMD[DType.int32, 16](
    1, -1, 0, 0, 1, -1, 1, -1, 0, 0, 0, 0, 0, 0, 0, 0
)
comptime _NEAR_Y = SIMD[DType.int32, 16](
    0, 0, 1, -1, 1, -1, -1, 1, 0, 0, 0, 0, 0, 0, 0, 0
)


@fieldwise_init
struct _Near(ImplicitlyCopyable):
    """The signal's three by three texels: the least and the most of each
    channel, and the variance of the luminance."""

    var least: SIMD[DType.float32, 4]
    var most: SIMD[DType.float32, 4]
    var variance: Float32


def _lanes(color: FloatColor) -> SIMD[DType.float32, 4]:
    """Return a color's four channels as lanes."""
    return SIMD[DType.float32, 4](color.r, color.g, color.b, color.a)


def _color(lanes: SIMD[DType.float32, 4]) -> FloatColor:
    """Return four lanes as a color."""
    return FloatColor(lanes[0], lanes[1], lanes[2], lanes[3])


def _near_texels(
    signal: List[FloatColor], surfaces: _Surfaces, x: Int, y: Int
) -> _Near:
    """Return the range and the variance of the texels around one."""
    var current = _lanes(signal[y * surfaces.width + x])
    var least = current
    var most = current
    var m1 = Float32(0)
    var m2 = Float32(0)
    for at in range(9):  # pragma: no branch
        var slot = surfaces.held(x + Int(_NEAR_X[at]), y + Int(_NEAR_Y[at]))
        var texel = signal[slot]
        var l = _luminance(texel)
        m1 += l
        m2 += l * l
        least = min(least, _lanes(texel))
        most = max(most, _lanes(texel))
    m1 /= 9
    m2 /= 9
    return _Near(least, most, max(m2 - m1 * m1, Float32(0)))


@fieldwise_init
struct _Past(ImplicitlyCopyable):
    """The history found for a pixel."""

    # The weight of the taps on the pixel's own surface; the rest is
    # divided by it.
    var weight: Float32
    var color: SIMD[DType.float32, 4]
    var fast: SIMD[DType.float32, 4]
    var length: Float32
    var hit_factor: Float32
    var fast_least: SIMD[DType.float32, 4]
    var fast_most: SIMD[DType.float32, 4]


def _past_of(
    history: SvgfHistory,
    view: DepthView,
    u: Float32,
    v: Float32,
    point: Vector3,
    normal: Vector3,
) -> _Past:
    """Return the history at a place, from the taps that lie on the pixel's
    surface in the last frame.

    Args:
        history: The last frame.
        view: This frame's depth, for the kind of camera and its size.
        u: Where the pixel was, across.
        v: Down.
        point: The pixel's surface in the last camera's space.
        normal: Its normal there.
    """
    var w = history.width
    var h = history.height
    var px = u * Float32(w) - 0.5
    var py = v * Float32(h) - 0.5
    var zeros = SIMD[DType.float32, 4](0)
    var out = _Past(
        0,
        zeros,
        zeros,
        0,
        0,
        SIMD[DType.float32, 4](1e9),
        SIMD[DType.float32, 4](-1e9),
    )
    # A place far off the image does not fit in an integer.
    var held = px > -1 and px < Float32(w) and py > -1 and py < Float32(h)
    if not held:
        return out
    var x0 = Int(floor(px))
    var y0 = Int(floor(py))
    var fx = px - floor(px)
    var fy = py - floor(py)
    var tolerance = abs(point.z) * SVGF_PLANE_TOLERANCE
    for tap in range(4):  # pragma: no branch
        var x = x0 + tap % 2
        var y = y0 + tap // 2
        if x < 0 or y < 0 or x >= w or y >= h:
            continue
        var slot = y * w + x
        var z = history.depth[slot]
        if z == 0:
            continue
        var there = _on_ray(
            view,
            _guide_slot(view, x, y, w, h),
            z,
            history.projection_inverse,
        )
        var facing = history.normals[slot]
        if not (
            abs(facing.dot(there - point)) < tolerance
            and facing.dot(normal) > 0.9
        ):
            continue
        var wx = fx if tap % 2 == 1 else 1 - fx
        var wy = fy if tap // 2 == 1 else 1 - fy
        var weight = wx * wy
        var fast = _lanes(history.fast[slot])
        out.weight += weight
        out.color += _lanes(history.color[slot]) * weight
        out.fast += fast * weight
        out.length += history.length[slot] * weight
        out.hit_factor += history.hit_factor[slot] * weight
        out.fast_least = min(out.fast_least, fast)
        out.fast_most = max(out.fast_most, fast)
    if out.weight > 0.01:
        out.color /= out.weight
        out.fast /= out.weight
        out.length /= out.weight
        out.hit_factor /= out.weight
    return out


@fieldwise_init
struct _Accumulated(ImplicitlyCopyable):
    """What one pixel of the temporal pass writes."""

    var color: FloatColor
    # The fast history, with the variance of the luminance in alpha.
    var fast: FloatColor
    var length: Float32
    var hit_factor: Float32
    # The noise of the frames, from time for a long history and from the
    # neighbors for a short one.
    var variance: Float32


def _accumulate(
    current: FloatColor,
    near: _Near,
    past: _Past,
    current_hit: Float32,
    settings: SvgfSettings,
) -> _Accumulated:
    """Mix a pixel into its history: the color anti-lag, the range of the
    fast history and the moving variance."""
    var now = _lanes(current)
    if not (past.weight > 0.01):
        return _Accumulated(
            current,
            FloatColor(current.r, current.g, current.b, 0),
            1,
            current_hit,
            near.variance,
        )
    var age = min(past.length + 1, settings.max_frames)
    var fast_age = min(age, SVGF_FAST_FRAMES)
    var extent = near.most - near.least
    # A short fast history, loosely held to the neighbors, bounds the long
    # one. Where the two part by more than the fast one's own spread, the
    # long one is dropped.
    var held = min(max(past.fast, near.least - extent), near.most + extent)
    var fast = now + (held - now) * ((fast_age - 1) / fast_age)
    var spread = (
        max(max(past.fast_most - past.fast_least, extent), fast * 0.05) + 1e-3
    )
    var excess = abs(past.color - fast) / spread
    var lag = smoothstep(1, 2, max(max(excess[0], excess[1]), excess[2]))
    age = mix_delta(age, 1, lag)
    fast = fast + (now - fast) * lag
    var least = min(min(past.fast_least, fast), now)
    var most = max(max(past.fast_most, fast), now)
    least[3] = near.least[3] - extent[3]
    most[3] = near.most[3] + extent[3]
    var bounded = min(max(past.color, least), most)
    if settings.alpha == IGNORED_ALPHA:
        bounded[3] = 1
    var a = 1 / age
    var mixed = bounded + (now - bounded) * a
    var d = _luminance(current) - _luminance(_color(past.color))
    var variance = (1 - a) * (past.fast[3] + a * d * d)
    var trust = min(
        max((age - 1) / (SVGF_HISTORY_FIX - 1), Float32(0)), Float32(1)
    )
    return _Accumulated(
        _color(mixed),
        FloatColor(fast[0], fast[1], fast[2], variance),
        age,
        mix_delta(past.hit_factor, current_hit, a),
        mix_delta(near.variance, variance, trust),
    )


def _root(value: Float32) -> Float32:
    """Return the square root of a variance, zero for one a rounding below
    zero."""
    return sqrt(max(value, Float32(0)))


struct _Camera(ImplicitlyCopyable):
    """What the temporal pass reads of the two cameras."""

    var world: Matrix4
    var jitter: Vector2
    var jitter_delta: Vector2
    # The height of an orthographic view.
    var view_height: Float32

    def __init__(out self, frame: SvgfFrame, history: SvgfHistory):
        """Take this frame's camera and the last one's jitter.

        The jitter of a projection is in its depth column under a
        perspective camera and in its translation under another.
        """
        ref e = frame.view.projection.elements
        self.world = frame.camera_view
        self.world.invert()
        self.view_height = 2 / e[5]
        self.jitter = Vector2(e[12] * 0.5, -e[13] * 0.5)
        if frame.view.perspective:
            self.jitter = Vector2(-e[8] * 0.5, e[9] * 0.5)
        self.jitter_delta = Vector2(
            history.jitter.x - self.jitter.x, history.jitter.y - self.jitter.y
        )


def _temporal_pixel(
    signal: List[FloatColor],
    surfaces: _Surfaces,
    frame: SvgfFrame,
    history: SvgfHistory,
    camera: _Camera,
    hit_distance: List[Float32],
    x: Int,
    y: Int,
    settings: SvgfSettings,
) -> _Accumulated:
    """Return one pixel of the temporal pass."""
    var w = surfaces.width
    var h = surfaces.height
    var slot = y * w + x
    ref view = frame.view
    var current = signal[slot]
    var near = _near_texels(signal, surfaces, x, y)
    var guide = _guide_slot(view, x, y, w, h)
    var shown = surfaces.ids[slot] > 0
    var u = (Float32(x) + 0.5) / Float32(w)
    var v = (Float32(y) + 0.5) / Float32(h)
    var point = Vector3(0, 0, 0)
    if shown:
        point = _on_ray(view, guide, surfaces.positions[slot].z, view.inverse)
    var specular = len(hit_distance) != 0
    var hit = Float32(0)
    var current_hit = Float32(1)
    if specular:
        hit = hit_distance[slot]
        current_hit = svgf_hit_factor(
            hit, point.length() if view.perspective else camera.view_height
        )
    var past = _Past(0, 0, 0, 0, 0, 0, 0)
    if shown and history.width == w and history.height == h:
        var world = camera.world.transform_point(point)
        var before = history.view.transform_point(world)
        var normal = _turned(
            history.view, _turned(camera.world, surfaces.normals[slot])
        )
        normal.normalize()
        var moved = frame.velocities[guide]
        var pu = u - moved.x * 0.5 + camera.jitter_delta.x
        var pv = v + moved.y * 0.5 + camera.jitter_delta.y
        if specular and hit > 0 and hit < SVGF_NO_HIT:
            # A smooth surface shows the point it reflects, which moves as
            # if it were behind the surface.
            var toward = Vector3(0, 0, -1)
            if view.perspective:
                toward = point
                toward.normalize()
            var virtual = history.view.transform_point(
                camera.world.transform_point(point + toward * hit)
            )
            var smooth = min(
                max(1 - surfaces.roughness[slot] * 2, Float32(0)), Float32(1)
            )
            if not view.perspective or virtual.z < 0:
                var clip = history.projection.transform_point(virtual)
                pu = mix_delta(pu, clip.x * 0.5 + 0.5, smooth)
                pv = mix_delta(pv, 0.5 - clip.y * 0.5, smooth)
        past = _past_of(history, view, pu, pv, before, normal)
    return _accumulate(current, near, past, current_hit, settings)


def _turned(matrix: Matrix4, v: Vector3) -> Vector3:
    """Return a direction turned by a matrix's upper three by three."""
    ref m = matrix.elements
    return Vector3(
        m[0] * v.x + m[4] * v.y + m[8] * v.z,
        m[1] * v.x + m[5] * v.y + m[9] * v.z,
        m[2] * v.x + m[6] * v.y + m[10] * v.z,
    )


def _spatial_variance(
    signal: List[FloatColor], surfaces: _Surfaces, x: Int, y: Int
) -> Vector2:
    """Return the variance of the noise of a texel's luminance and of its
    alpha, from the second differences around it on its surface. They do not
    see a gradient, as the variance of a window does."""
    var here = y * surfaces.width + x
    var id = surfaces.ids[here]
    var z = surfaces.positions[here].z
    var reach = abs(z) * 0.05 + 1e-6

    def same(slot: Int) {imm} -> Bool:
        return (
            surfaces.ids[slot] == id
            and abs(surfaces.positions[slot].z - z) < reach
        )

    var light = Float32(0)
    var second = Float32(0)
    var count = Float32(0)
    # Nine texels, across and then down.
    for at in range(18):  # pragma: no branch
        var cx = x + (at // 2) % 3 - 1
        var cy = y + (at // 2) // 3 - 1
        var dx = 1 - at % 2
        var dy = at % 2
        var c = surfaces.held(cx, cy)
        var a = surfaces.held(cx - dx, cy - dy)
        var b = surfaces.held(cx + dx, cy + dy)
        if same(c) and same(a) and same(b):
            var dl = (
                _luminance(signal[a])
                + _luminance(signal[b])
                - 2 * _luminance(signal[c])
            )
            var da = signal[a].a + signal[b].a - 2 * signal[c].a
            light += dl * dl
            second += da * da
            count += 1
    if count == 0:
        var l = _luminance(signal[here])
        return Vector2(l * l, signal[here].a * signal[here].a)
    # The second difference of independent noise has six times its variance.
    return Vector2(light / (count * 6), second / (count * 6))


@fieldwise_init
struct _FilterPass(ImplicitlyCopyable):
    """What one pass of the filter does."""

    # How far apart the taps are, in texels.
    var step: Int
    # Whether the deviation is blurred first: `_blurDeviation`.
    var blur_deviation: Bool
    # Whether the second signal has no deviation yet: `direct`.
    var direct: Bool
    # Whether there is a second signal.
    var second: Bool


def _blurred_deviation(
    source: _Signal, surfaces: _Surfaces, x: Int, y: Int
) -> Float32:
    """Return a texel's deviation blurred over its surface, so that a single
    lucky sample does not stop the filter. A frame has one surface id, and a
    texel with no surface has a negative deviation."""
    var sum = Float32(0)
    var total = Float32(0)
    for at in range(9):  # pragma: no branch
        var dx = at % 3 - 1
        var dy = at // 3 - 1
        var slot = surfaces.held(x + dx, y + dy)
        var deviation = source.color[slot].a
        if deviation >= 0:
            var k = Float32((2 - abs(dx)) * (2 - abs(dy)))
            sum += deviation * deviation * k
            total += k
    return sqrt(sum / max(total, Float32(1e-6)))


struct _Sums(ImplicitlyCopyable):
    """The sums of one texel's taps, for the mean and the plane fit."""

    # The weights, times 1, x and y, and times x x, x y and y y.
    var moments: Vector3
    var spread: Vector3
    # The light times the weights, and that times x and y.
    var light: Vector3
    var light_x: Vector3
    var light_y: Vector3
    # The noise the taps bring, in the same six ways.
    var noise: Vector3
    var noise_spread: Vector3
    var second: Float32
    var second_noise: Float32

    def __init__(out self):
        """Start with no tap."""
        self.moments = Vector3(0, 0, 0)
        self.spread = Vector3(0, 0, 0)
        self.light = Vector3(0, 0, 0)
        self.light_x = Vector3(0, 0, 0)
        self.light_y = Vector3(0, 0, 0)
        self.noise = Vector3(0, 0, 0)
        self.noise_spread = Vector3(0, 0, 0)
        self.second = 0
        self.second_noise = 0

    def add(
        mut self, value: FloatColor, weight: Float32, x: Float32, y: Float32
    ):
        """Add one tap, with its deviation in alpha."""
        var light = Vector3(value.r, value.g, value.b)
        var noise = weight * weight * value.a * value.a
        self.moments = self.moments + Vector3(weight, weight * x, weight * y)
        self.spread = self.spread + Vector3(
            weight * x * x, weight * x * y, weight * y * y
        )
        self.light = self.light + light * weight
        self.light_x = self.light_x + light * (weight * x)
        self.light_y = self.light_y + light * (weight * y)
        self.noise = self.noise + Vector3(noise, noise * x, noise * y)
        self.noise_spread = self.noise_spread + Vector3(
            noise * x * x, noise * x * y, noise * y * y
        )

    def mean(self) -> FloatColor:
        """Return the weighted mean and its deviation."""
        var total = self.moments.x
        return FloatColor(
            self.light.x / total,
            self.light.y / total,
            self.light.z / total,
            sqrt(self.noise.x) / total,
        )

    def fitted(self) -> FloatColor:
        """Return the plane through the taps at their middle, and its
        deviation: the first row of the inverse of the normal matrix, with
        a ridge of a tenth."""
        var ridge = self.moments.x * 0.1
        var a = self.moments.x
        var b = self.moments.y
        var c = self.moments.z
        var d = self.spread.x + ridge
        var e = self.spread.y
        var f = self.spread.z + ridge
        var p = d * f - e * e
        var q = c * e - b * f
        var r = b * e - c * d
        var scale = 1 / (a * p + b * q + c * r)
        p *= scale
        q *= scale
        r *= scale
        var light = self.light * p + self.light_x * q + self.light_y * r
        var noise = (
            p * p * self.noise.x
            + q * q * self.noise_spread.x
            + r * r * self.noise_spread.z
            + 2 * p * q * self.noise.y
            + 2 * p * r * self.noise.z
            + 2 * q * r * self.noise_spread.y
        )
        return FloatColor(
            max(light.x, Float32(0)),
            max(light.y, Float32(0)),
            max(light.z, Float32(0)),
            _root(noise),
        )


@fieldwise_init
struct _Filtered(ImplicitlyCopyable):
    """One texel of a pass."""

    var color: FloatColor
    var second: Vector2


def _filter_pixel(
    source: _Signal,
    surfaces: _Surfaces,
    x: Int,
    y: Int,
    work: _FilterPass,
    settings: SvgfSettings,
) -> _Filtered:
    """Return one texel of a pass of the filter."""
    var w = surfaces.width
    var h = surfaces.height
    var here = y * w + x
    var center = source.color[here]
    var center_second = Vector2(0, 0)
    if work.second:
        center_second = source.second[here]
    var kept = _Filtered(center, center_second)
    var id = surfaces.ids[here]
    if not (id > 0 and center.a >= 0):
        return kept
    var point = surfaces.positions[here]
    var normal = surfaces.normals[here]
    var center_luminance = _luminance(center)
    var deviation = center.a
    if work.blur_deviation:
        deviation = _blurred_deviation(source, surfaces, x, y)
    var light_scale = 1 / (settings.luminance_phi * deviation + 1e-6)
    var second_scale = Float32(0)
    if work.second and not work.direct:
        second_scale = 1 / (settings.luminance_phi * center_second.y + 1e-6)
    # A smooth surface has a narrow lobe, so its normals must agree more,
    # and its reflection covers few texels.
    var rough = len(surfaces.roughness) != 0
    var specular = rough and len(surfaces.hit_factor) != 0
    var normal_phi = settings.normal_phi
    var roughness = Float32(1)
    var footprint = Float32(1)
    var hit = Float32(0)
    if rough:
        roughness = surfaces.roughness[here]
        var a = roughness * roughness
        var lobe = max(atan(a * 1.5), Float32(0.02))
        normal_phi = max(normal_phi, min(1.386 / (lobe * lobe), Float32(2048)))
        if specular:
            hit = surfaces.hit_factor[here]
            footprint = max(a * 1.7 * hit * surfaces.footprint, Float32(0.5))
    var fit = settings.quality == QUALITY_SVGF
    var sums = _Sums()
    for at in range(9):  # pragma: no branch
        var ix = at % 3 - 1
        var iy = at // 3 - 1
        var tx = x + ix * work.step
        var ty = y + iy * work.step
        if tx < 0 or ty < 0 or tx >= w or ty >= h:
            continue
        var slot = ty * w + tx
        var value = source.color[slot]
        if surfaces.ids[slot] != id or not (value.a >= 0):
            continue
        if work.direct:
            # The history has no deviation of its own for each tap.
            value.a = deviation
        var offset = surfaces.positions[slot] - point
        var plane = abs(normal.dot(offset)) / (offset.length() + 1e-9)
        var other = surfaces.normals[slot]
        var similarity = pow(max(normal.dot(other), Float32(0)), normal_phi)
        var exponent = (
            plane / settings.plane_phi
            + abs(_luminance(value) - center_luminance) * light_scale
        )
        if work.second:
            exponent += (
                abs(source.second[slot].x - center_second.x) * second_scale
            )
        if rough:
            exponent += (
                abs(surfaces.roughness[slot] - roughness) * SVGF_ROUGHNESS_PHI
            )
        if specular:
            var far = Float32((ix * ix + iy * iy) * work.step * work.step)
            exponent += far / (footprint * footprint)
            exponent += (
                abs(surfaces.hit_factor[slot] - hit) * SVGF_HIT_DISTANCE_PHI
            )
        var weight = similarity * exp_f(-exponent)
        if fit:
            weight *= Float32((2 - abs(ix)) * (2 - abs(iy))) / 16
        sums.add(value, weight, Float32(ix), Float32(iy))
        if work.second:
            var second = source.second[slot]
            sums.second += weight * second.x
            sums.second_noise += weight * weight * second.y * second.y
    # Without a valid normal no tap has a weight.
    var total = sums.moments.x
    if not (total > 0):
        return kept
    var filtered = sums.fitted() if fit else sums.mean()
    var second = center_second
    if work.second:
        # After a direct pass the second signal has no edge stop yet.
        second = Vector2(
            sums.second / total,
            Float32(1e3) if work.direct else sqrt(sums.second_noise) / total,
        )
    return _Filtered(filtered, second)


def svgf_step(quality: SvgfQuality, index: Int) -> Int:
    """Return how far apart a pass's taps are: powers of three for the fast
    preset, which tile one box, and of two for the other.

    Args:
        quality: The preset.
        index: Which pass, from zero.

    Returns:
        The distance, in texels.
    """
    return 3**index if quality == FAST_SVGF else 1 << index


def _filtered(
    var source: _Signal,
    surfaces: _Surfaces,
    iterations: Int,
    first: _FilterPass,
    settings: SvgfSettings,
) -> _Signal:
    """Return the signal after each pass of the filter."""
    var count = surfaces.width * surfaces.height
    var current = source^
    for index in range(iterations):  # pragma: no branch
        var work = _FilterPass(
            svgf_step(settings.quality, index),
            first.blur_deviation and index == 0,
            first.direct and index == 0,
            first.second,
        )
        var next = _Signal(count)
        for slot in range(count):  # pragma: no branch
            var texel = _filter_pixel(
                current,
                surfaces,
                slot % surfaces.width,
                slot // surfaces.width,
                work,
                settings,
            )
            next.color.append(texel.color)
            if work.second:
                next.second.append(texel.second)
        current = next^
    return current^


def _prepared(
    signal: List[FloatColor],
    surfaces: _Surfaces,
    second: Bool,
    history: SvgfHistory,
    accumulated: Bool,
) -> _Signal:
    """Return the filter's first input: the signal with the deviations of
    its noise. An accumulated signal's variance is one of its frames'."""
    var count = len(signal)
    var out = _Signal(count)
    for slot in range(count):  # pragma: no branch
        var color = signal[slot]
        var none = surfaces.ids[slot] == 0
        var variance = _spatial_variance(
            signal, surfaces, slot % surfaces.width, slot // surfaces.width
        )
        if accumulated:
            var length = max(history.length[slot], Float32(1))
            var trust = min(
                max((length - 1) / (SVGF_HISTORY_FIX - 1), Float32(0)),
                Float32(1),
            )
            variance = Vector2(
                mix_delta(variance.x * length, history.fast[slot].a, trust),
                variance.y * length,
            )
        out.color.append(
            FloatColor(
                color.r,
                color.g,
                color.b,
                Float32(-1) if none else _root(variance.x),
            )
        )
        if second:
            out.second.append(
                Vector2(color.a, Float32(-1) if none else _root(variance.y))
            )
    return out^


def _finished(
    filtered: _Signal, lengths: List[Float32], settings: SvgfSettings
) -> List[FloatColor]:
    """Return the last pass's output: the light with the second signal, with
    its coverage taken out again, or with the frame's weight in alpha."""
    var out = List[FloatColor](capacity=len(filtered.color))
    for slot in range(len(filtered.color)):  # pragma: no branch
        var color = filtered.color[slot]
        if settings.alpha == IGNORED_ALPHA:
            var alpha = Float32(1)
            if len(lengths) != 0:
                alpha = 1 / max(lengths[slot], Float32(1))
            out.append(FloatColor(color.r, color.g, color.b, alpha))
            continue
        var second = filtered.second[slot].x
        if settings.alpha == SIGNAL_ALPHA:
            out.append(FloatColor(color.r, color.g, color.b, second))
        elif second > 1e-4:
            out.append(
                FloatColor(
                    color.r / second,
                    color.g / second,
                    color.b / second,
                    min(second, Float32(1)),
                )
            )
        else:
            out.append(FloatColor(0, 0, 0, max(second, Float32(0))))
    return out^


def _weighed(signal: List[FloatColor], alpha: SvgfAlpha) -> List[FloatColor]:
    """Return the signal as the passes read it."""
    var out = List[FloatColor](capacity=len(signal))
    for slot in range(len(signal)):  # pragma: no branch
        out.append(_loaded(signal[slot], alpha))
    return out^


def _require_svgf_signal(
    signal: List[FloatColor], width: Int, height: Int
) raises:
    """Refuse a signal without one value a texel of its size."""
    require_positive_extent(width, height, "An SVGF signal needs a size")
    require_texel_count(
        len(signal), width, height, 1, "An SVGF signal needs one value a pixel"
    )


def svgf_denoise(
    signal: List[FloatColor],
    width: Int,
    height: Int,
    frame: SvgfFrame,
    settings: SvgfSettings,
) raises -> List[FloatColor]:
    """Denoise one frame of a screen-space signal, with no history:
    three.js's `denoise`.

    Args:
        signal: The noisy signal, one color a pixel of its own size, row by
            row from the top.
        width: Its width in pixels.
        height: Its height.
        frame: The frame it belongs to.
        settings: The settings.

    Returns:
        The signal without its noise. Its alpha is what `SvgfAlpha` says.

    Raises:
        Error: Everything `check_svgf` raises, or if the signal does not
            have one value a pixel.
    """
    check_svgf(settings)
    _require_svgf_signal(signal, width, height)
    var surfaces = _frame_surfaces(frame, width, height)
    var second = settings.alpha != IGNORED_ALPHA
    # The noise comes from the signal itself, so an ignored alpha is only
    # dropped at the end.
    var ready = _prepared(
        _weighed(signal, settings.alpha),
        surfaces,
        second,
        SvgfHistory(),
        False,
    )
    var preset = 2 if settings.quality == FAST_SVGF else 3
    var filtered = _filtered(
        ready^,
        surfaces,
        settings.iterations.or_else(preset),
        _FilterPass(1, False, False, second),
        settings,
    )
    return _finished(filtered, List[Float32](), settings)


def svgf_denoise(
    signal: List[FloatColor],
    width: Int,
    height: Int,
    frame: SvgfFrame,
    settings: SvgfSettings,
    mut history: SvgfHistory,
    hit_distance: List[Float32] = List[Float32](),
) raises -> List[FloatColor]:
    """Mix one frame of a screen-space signal into its history, and denoise
    that: three.js's `temporalDenoise`.

    Args:
        signal: The noisy signal, one color a pixel of its own size, row by
            row from the top.
        width: Its width in pixels.
        height: Its height.
        frame: The frame it belongs to, with its velocities.
        settings: The settings.
        history: The last frames, which moves on. A signal of another size
            starts it again.
        hit_distance: How far each pixel's reflected ray went, in meters,
            one a pixel of the signal, or empty for a signal that is no
            reflection. It needs the frame's roughness.

    Returns:
        The signal without its noise. Its alpha is what `SvgfAlpha` says.

    Raises:
        Error: Everything `check_svgf` raises, or if the signal does not
            have one value a pixel, the frame has no velocities, or a hit
            distance has no roughness or not one entry a pixel.
    """
    check_svgf(settings)
    _require_svgf_signal(signal, width, height)
    if len(frame.velocities) == 0:
        raise Error("An SVGF history needs the frame's velocities")
    var specular = len(hit_distance) != 0
    if specular and (
        len(hit_distance) != width * height or len(frame.roughness) == 0
    ):
        raise Error(
            "An SVGF hit distance needs one entry a pixel, and a roughness"
        )
    var surfaces = _frame_surfaces(frame, width, height)
    var camera = _Camera(frame, history)
    var read = _weighed(signal, settings.alpha)
    var second = settings.alpha != IGNORED_ALPHA
    var fast = settings.quality == FAST_SVGF
    var count = width * height
    var next = SvgfHistory()
    var variances = List[Float32](capacity=count)
    for slot in range(count):  # pragma: no branch
        var texel = _temporal_pixel(
            read,
            surfaces,
            frame,
            history,
            camera,
            hit_distance,
            slot % width,
            slot // width,
            settings,
        )
        var shown = surfaces.ids[slot] > 0
        next.color.append(texel.color)
        # The fast preset reads the deviation from here.
        if fast:
            texel.fast.a = texel.variance
        next.fast.append(texel.fast)
        next.length.append(texel.length if shown else Float32(0))
        next.depth.append(surfaces.positions[slot].z)
        next.hit_factor.append(texel.hit_factor)
        variances.append(texel.variance)
    next.width = width
    next.height = height
    next.normals = surfaces.normals.copy()
    next.view = frame.camera_view
    next.projection = frame.view.projection
    next.projection_inverse = frame.view.inverse
    next.jitter = camera.jitter
    if specular:
        surfaces.hit_factor = next.hit_factor.copy()
        ref e = frame.view.projection.elements
        surfaces.footprint = Float32(height)
        if frame.view.perspective:
            surfaces.footprint = e[5] * Float32(height) / 2
    var ready: _Signal
    if second and not fast:
        ready = _prepared(next.color, surfaces, True, next, True)
    else:
        ready = _Signal(count)
        for slot in range(count):  # pragma: no branch
            var color = next.color[slot]
            var deviation = Float32(-1)
            if surfaces.ids[slot] > 0:
                deviation = _root(variances[slot])
            ready.color.append(FloatColor(color.r, color.g, color.b, deviation))
            if second:
                ready.second.append(Vector2(color.a, 0))
    history = next^
    var preset = 2 if fast else 3
    var filtered = _filtered(
        ready^,
        surfaces,
        settings.iterations.or_else(preset),
        _FilterPass(1, not second and not fast, second and fast, second),
        settings,
    )
    return _finished(filtered, history.length, settings)


struct SvgfTexture(Movable):
    """The surface each texel of a map lies on, for `svgf_denoise_texture`:
    three.js's texture-space guides."""

    var width: Int
    var height: Int
    # Each texel's place and normal in the world, in meters.
    var positions: List[Vector3]
    var normals: List[Vector3]
    # Each texel's surface id, such as its chart's, zero for none.
    var ids: List[Float32]
    # The variance of each texel's luminance, negative without data, or
    # empty for none.
    var variance: List[Float32]

    def __init__(
        out self,
        width: Int,
        height: Int,
        var positions: List[Vector3],
        var normals: List[Vector3],
        var ids: List[Float32],
        var variance: List[Float32] = List[Float32](),
    ) raises:
        """Take a map's surfaces.

        Args:
            width: The map's width in texels.
            height: Its height.
            positions: One place in the world a texel, in meters.
            normals: One unit normal a texel, in the world.
            ids: One surface id a texel, zero for none.
            variance: One variance a texel, negative without data, or empty
                to take the noise from `relative_noise`.

        Raises:
            Error: If the size is not positive, or a list does not have one
                entry a texel.
        """
        require_positive_extent(width, height, "An SVGF texture needs a size")
        var count = width * height
        if (
            len(positions) != count
            or len(normals) != count
            or len(ids) != count
            or (len(variance) != 0 and len(variance) != count)
        ):
            raise Error("An SVGF texture needs one of each guide a texel")
        self.width = width
        self.height = height
        self.positions = positions^
        self.normals = normals^
        self.ids = ids^
        self.variance = variance^


def _texture_deviation(
    texture: SvgfTexture, surfaces: _Surfaces, slot: Int
) -> Float32:
    """Return the deviation of a texel from the map's variances, blurred over
    its surface."""
    var x = slot % texture.width
    var y = slot // texture.width
    var sum = Float32(0)
    var total = Float32(0)
    for at in range(9):  # pragma: no branch
        var dx = at % 3 - 1
        var dy = at // 3 - 1
        var tap = surfaces.held(x + dx, y + dy)
        var v = texture.variance[tap]
        if v >= 0 and texture.ids[tap] == texture.ids[slot]:
            var k = Float32((2 - abs(dx)) * (2 - abs(dy)))
            sum += v * k
            total += k
    return sqrt(sum / max(total, Float32(1e-6)))


def _resolved(
    filtered: _Signal, surfaces: _Surfaces, coverage: Bool
) -> List[FloatColor]:
    """Return the map with its texels without data filled by the mean of the
    texels with data within two of them."""
    var out = List[FloatColor](capacity=len(filtered.color))
    for slot in range(len(filtered.color)):  # pragma: no branch
        var center = filtered.color[slot]
        if center.a >= 0:
            out.append(FloatColor(center.r, center.g, center.b, 1))
            continue
        var sum = Vector3(0, 0, 0)
        var count = Float32(0)
        for at in range(25):  # pragma: no branch
            var value = filtered.color[
                surfaces.held(
                    slot % surfaces.width + at % 5 - 2,
                    slot // surfaces.width + at // 5 - 2,
                )
            ]
            if value.a >= 0:
                sum = sum + Vector3(value.r, value.g, value.b)
                count += 1
        var alpha = Float32(0) if coverage else Float32(1)
        if count > 0:
            sum = sum * (1 / count)
            center = FloatColor(sum.x, sum.y, sum.z, 0)
        out.append(FloatColor(center.r, center.g, center.b, alpha))
    return out^


def svgf_denoise_texture(
    colors: List[FloatColor], var texture: SvgfTexture, settings: SvgfSettings
) raises -> List[FloatColor]:
    """Denoise a map, such as a light map, over the surfaces its texels lie
    on: three.js's `denoise` with a `position`.

    Args:
        colors: The map, one color a texel, row by row.
        texture: The surface of each texel, and its variance where known.
        settings: The settings. With `COVERAGE_ALPHA`, a texel with an
            alpha of zero has no data.

    Returns:
        The map without its noise. A texel without data takes the mean of
        its neighbors with data. The alpha is one, or with `COVERAGE_ALPHA`
        zero at a texel without data.

    Raises:
        Error: Everything `check_svgf` raises, or if the map does not have
            one color a texel, or its alpha is a second signal.
    """
    check_svgf(settings)
    _require_svgf_signal(colors, texture.width, texture.height)
    if settings.alpha == SIGNAL_ALPHA:
        raise Error("An SVGF texture has no second signal in its alpha")
    var coverage = settings.alpha == COVERAGE_ALPHA
    var count = len(colors)
    var surfaces = _Surfaces(texture.width, texture.height)
    surfaces.positions = texture.positions.copy()
    surfaces.normals = texture.normals.copy()
    surfaces.ids = texture.ids.copy()
    var known = len(texture.variance) != 0
    var ready = _Signal(count)
    for slot in range(count):  # pragma: no branch
        var color = colors[slot]
        var deviation = _luminance(color) * settings.relative_noise
        var none = coverage and color.a <= 0
        if known:
            none = none or texture.variance[slot] < 0
            deviation = _texture_deviation(texture, surfaces, slot)
        ready.color.append(
            FloatColor(
                color.r, color.g, color.b, Float32(-1) if none else deviation
            )
        )
    var preset = 2 if settings.quality == FAST_SVGF else 4
    var filtered = _filtered(
        ready^,
        surfaces,
        settings.iterations.or_else(preset),
        _FilterPass(1, False, False, False),
        settings,
    )
    return _resolved(filtered, surfaces, coverage)
