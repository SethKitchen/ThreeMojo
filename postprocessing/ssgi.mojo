# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Screen-space global illumination and screen-space shadows: three.js
r188's `SSGINode` and `SSSNode`, from `examples/jsm/tsl/display/`.

**SSGI.** Each pixel with a surface cuts the hemisphere over it into
`slice_count` slices round the view. Along each slice it walks
`step_count` taps each way, farther apart as `exp_factor` says. Each tap
is a point of the depth. The angles from the pixel to the tap's front and
to its back, `thickness` behind it, cover a span of 32 sectors of the
slice, a bit field. The sectors a tap covers first, and no tap before it,
occlude the pixel and send it the tap's light: the tap's color, times the
cosine at the pixel and at the tap, times the share of the sectors. The
ambient occlusion is the share of the sectors covered, to the power of
`ao_intensity`. The indirect light is scaled by `gi_intensity` and held
at a luminance of seven.

A `resolution_scale` below one computes the signal at a share of the
frame's size. Each pixel then takes the nearest of the four depths around
it. Where those depths are far apart, it takes the normal there too.

**SSS.** Each pixel with a surface walks a ray toward the main light,
`max_distance` long, across the image a pixel apart, times `quality`. A
step where the ray is behind the depth by less than `thickness` shadows
the pixel by `shadow_intensity`. The march is `trace_linear`.

**The coordinate.** Both nodes run on three.js's WebGPU `uv()`, which
grows down, and its `screenCoordinate`, pixels from the top left. So do
these functions.

**What the composer does with them.** three.js's examples mix the AO and
the indirect light with the scene pass and its diffuse color. The frame
has no diffuse color attachment, so the SSGI pass takes the frame's own
color for it: `frame * ao + frame * gi`. The SSS pass multiplies the
frame's light by the shadow. The AO is stored in eight bits, as three.js's
`RedFormat` target stores it. The indirect light is kept as a float, where
three.js packs it into 11, 11 and 10 bits.

## Numerical range correction

Finite norm-dependent directions and lengths use scale-safe arithmetic.
Extreme finite results can differ from direct three.js r180 arithmetic.
See `docs/wiki/Norm-consumers.md` for the changed operations, retained
limits, and explicit zero and nonfinite rules.
"""

from math.finite import require_finite_group
from math.sine import fraction
from animation.keyframe_track import LightIndex
from core.scene import NO_PARENT, Scene
from math.matrix4 import Matrix4
from math.utils import glsl_sign, rec709_luminance
from math.vector3 import Vector3
from postprocessing.display_nodes import scaled_size
from postprocessing.filter_nodes import interleaved_gradient_noise
from postprocessing.sampling import LightView, u_of, v_of
from postprocessing.screen_space import DepthView, glsl_rand
from postprocessing.trace_linear import (
    ray_view_position,
    trace_linear,
    window_position,
)
from render.framebuffer import FloatColor
from render.target import RenderTarget, UNSIGNED_BYTE_TARGET, stored
from std.bit import pop_count
from std.math import (
    acos,
    ceil,
    cos,
    floor,
    isfinite,
    max,
    min,
    pi,
    pow,
    sin,
    sqrt,
)
from units.si import Length, METER
from core.ordinal import require_valid, require_non_negative


# `MAX_RAY`: how many sectors a slice's bit field has.
comptime SSGI_SECTORS = 32
# `_temporalRotations` over 360, and `_spatialOffsets`: what each frame of
# the temporal filter turns the slices and offsets the taps by.
comptime SSGI_ROTATIONS = SIMD[DType.float32, 8](
    60.0 / 360.0,
    300.0 / 360.0,
    180.0 / 360.0,
    240.0 / 360.0,
    120.0 / 360.0,
    0,
    0,
    0,
)
comptime SPATIAL_OFFSETS = SIMD[DType.float32, 4](0, 0.5, 0.25, 0.75)
# The luminance the indirect light is held at, `maxLuminance`.
comptime SSGI_MAX_LUMINANCE = Float32(7)


struct SsgiSettings(ImplicitlyCopyable):
    """What an SSGI pass reads, named as three.js names its uniforms, with
    its defaults."""

    var slice_count: Int
    var step_count: Int
    var ao_intensity: Float32
    var gi_intensity: Float32
    var radius: Float32
    var use_screen_space_sampling: Bool
    var exp_factor: Float32
    var thickness: Length
    var use_linear_thickness: Bool
    var backface_lighting: Float32
    var use_temporal_filtering: Bool
    # three.js's `frameId`, which the temporal filter reads: the composer
    # counts the pass's frames.
    var frame_id: Int
    # Whether the pass runs the SSGI example's denoiser, three.js's
    # `TemporalReprojectNode` and `RecurrentDenoiseNode`, over the raw
    # signal before it is mixed in. See `postprocessing.temporal_denoise`.
    var denoise: Bool
    # `resolutionScale`: the signal's size, a share of the frame's. Below
    # one, the noise grows quickly.
    var resolution_scale: Float32

    def __init__(out self):
        """Start with three.js's defaults."""
        self.resolution_scale = 1
        self.slice_count = 1
        self.step_count = 12
        self.ao_intensity = 1
        self.gi_intensity = 10
        self.radius = 12
        self.use_screen_space_sampling = True
        self.exp_factor = 2
        self.thickness = Length(1, METER)
        self.use_linear_thickness = False
        self.backface_lighting = 0
        self.use_temporal_filtering = True
        self.frame_id = 0
        self.denoise = False


# A slice or a step index is a `Float32`. Past 16777216 it is no longer
# that index, and a count of the maximum integer does not finish the march.
comptime MAX_SSGI_TAPS = 16777216


def check_ssgi(settings: SsgiSettings) raises:
    """Refuse settings no SSGI pass could run.

    Args:
        settings: The settings.

    Raises:
        Error: If a count is below one, a number is not finite, the radius
            or the step's growth is not positive, the frame count is
            negative, a slice or step count is above 16777216, or the
            resolution scale is not in (0, 1].
    """
    if settings.slice_count < 1 or settings.step_count < 1:
        raise Error("An SSGI pass needs a slice and a step")
    if (
        settings.slice_count > MAX_SSGI_TAPS
        or settings.step_count > MAX_SSGI_TAPS
    ):
        raise Error(
            "An SSGI slice or step count is larger than this port marches"
        )
    var finite = (
        isfinite(settings.ao_intensity)
        and isfinite(settings.gi_intensity)
        and isfinite(settings.radius)
        and isfinite(settings.exp_factor)
        and isfinite(settings.thickness.value)
        and isfinite(settings.backface_lighting)
    )
    require_finite_group(finite, "An SSGI pass setting must be finite")
    if not (settings.radius > 0 and settings.exp_factor > 0):
        raise Error("An SSGI pass's radius and step growth must be positive")
    require_non_negative(
        settings.frame_id, "An SSGI pass's frame count must not be negative"
    )
    if not (settings.resolution_scale > 0 and settings.resolution_scale <= 1):
        raise Error("An SSGI pass's resolution scale must be in (0, 1]")


# --- reading the frame, down from the top -------------------------------------


struct ScreenInputs(Movable):
    """What the two nodes read: the frame's light, straight, its depth, and
    its view-space normals, each on a texture coordinate that grows down."""

    var colors: List[FloatColor]
    var normals: List[FloatColor]
    var view: DepthView
    var width: Int
    var height: Int

    def __init__(out self, frame: RenderTarget, var view: DepthView) raises:
        """Gather a frame's inputs.

        Args:
            frame: The frame. Its normal attachment gives the normals; a
                frame without one takes them from the depth.
            view: The frame's depth.

        Raises:
            Error: If the depth view is not the frame's size.
        """
        if view.width != frame.width or view.height != frame.height:
            raise Error("An SSGI pass's depth must be the frame's size")
        self.width = frame.width
        self.height = frame.height
        self.colors = List[FloatColor](capacity=frame.width * frame.height)
        self.normals = List[FloatColor](capacity=frame.width * frame.height)
        var kept = frame.has_normals()
        var rebuilt = List[Vector3]()
        if not kept:
            rebuilt = view.normals()
        for slot in range(frame.width * frame.height):  # pragma: no branch
            self.colors.append(frame.straight_at(slot))
            var n = rebuilt[slot] if not kept else frame.normals[slot]
            self.normals.append(FloatColor(n.x, n.y, n.z, 0))
        self.view = view^

    def depth(self, u: Float32, v_down: Float32) -> Float32:
        """Return the window depth at a coordinate, nearest.

        Args:
            u: Across.
            v_down: Down.

        Returns:
            The window depth.
        """
        return self.view.depth_at(u, 1 - v_down)

    def position(self, u: Float32, v_down: Float32, depth: Float32) -> Vector3:
        """Return three.js's `getViewPosition`.

        Args:
            u: Across.
            v_down: Down.
            depth: The window depth.

        Returns:
            The view-space point.
        """
        return self.view.position(u, 1 - v_down, depth)

    def normal(self, u: Float32, v_down: Float32) -> Vector3:
        """Return the normal read bilinear and made unit length.

        Args:
            u: Across.
            v_down: Down.

        Returns:
            The view-space normal, or zero where none was written.
        """
        var view = LightView(self.normals, self.width, self.height)
        var tap = view.tap(
            u * Float32(self.width) - 0.5, v_down * Float32(self.height) - 0.5
        )
        var n = Vector3(tap.r, tap.g, tap.b)
        var size = n.length()
        if size == 0:
            return n
        return n * (1 / size)

    def color(self, u: Float32, v_down: Float32) -> FloatColor:
        """Return the light read bilinear, straight.

        Args:
            u: Across.
            v_down: Down.

        Returns:
            The color.
        """
        var view = LightView(self.colors, self.width, self.height)
        return view.tap(
            u * Float32(self.width) - 0.5, v_down * Float32(self.height) - 0.5
        )


# --- SSGINode ----------------------------------------------------------------


def gtao_fast_acos(value: Float32) -> Float32:
    """Return three.js's `GTAOFastAcos` of one number: an arc cosine to
    within a hundredth of a radian.

    Args:
        value: The cosine, from minus one to one.

    Returns:
        The angle, in radians.
    """
    var angle = abs(value) * Float32(-0.156583) + Float32(pi / 2)
    angle *= sqrt(1 - abs(value))
    if value >= 0:
        return angle
    return Float32(pi) - angle


def occluded_sectors(start: Float32, span: Float32) -> UInt32:
    """Return the bit field of sectors a tap covers, before the ones taken
    already are masked off: three.js's `angleHorizonBitfield` shifted by
    `startHorizonInt`.

    A count past 32 covers only the 32 sectors of the slice. `Int` of a
    count past 2^63 is not that count. A span that is not a positive
    number covers nothing.

    Args:
        start: The span's first sector, as a share of the slice.
        span: How much of the slice it covers.

    Returns:
        The bits that fall inside the 32 sectors.
    """
    var wide = ceil(Float64(span) * Float64(SSGI_SECTORS))
    if not (wide > 0):
        return 0
    var count = SSGI_SECTORS
    if wide < Float64(SSGI_SECTORS):
        count = Int(wide)
    var begin = Float64(start) * Float64(SSGI_SECTORS)
    var end = begin + Float64(count)
    if not (end > 0) or not (begin < Float64(SSGI_SECTORS)):
        return 0
    if begin < 0:
        begin = 0
    if end > Float64(SSGI_SECTORS):
        end = Float64(SSGI_SECTORS)
    var first = Int(begin)
    var covered = Int(end) - first
    var field = UInt32(0xFFFFFFFF) >> UInt32(SSGI_SECTORS - covered)
    return field << UInt32(first)


struct SsgiFrame(ImplicitlyCopyable):
    """The numbers one frame's SSGI reads, three.js's uniforms."""

    var step_radius: Float32
    var radius_vs: Float32
    var temporal_direction: Float32
    var temporal_offset: Float32

    def __init__(
        out self,
        step_radius: Float32,
        radius_vs: Float32,
        temporal_direction: Float32,
        temporal_offset: Float32,
    ):
        """Gather a frame's numbers.

        Args:
            step_radius: The step's reach, `stepRadius`.
            radius_vs: `radiusVS`.
            temporal_direction: `_temporalDirection`.
            temporal_offset: `_temporalOffset`.
        """
        self.step_radius = step_radius
        self.radius_vs = radius_vs
        self.temporal_direction = temporal_direction
        self.temporal_offset = temporal_offset


def ssgi_temporal(settings: SsgiSettings) -> Tuple[Float32, Float32]:
    """Return the slices' turn and the taps' offset for a frame: three.js's
    `_temporalDirection` and `_temporalOffset`, or one and one with the
    temporal filter off.

    Args:
        settings: The frame's count and whether the filter is on.

    Returns:
        The turn and the offset.
    """
    if not settings.use_temporal_filtering:
        return (Float32(1), Float32(1))
    return (
        SSGI_ROTATIONS[settings.frame_id % 6],
        SPATIAL_OFFSETS[settings.frame_id % 4],
    )


def _horizon(
    inputs: ScreenInputs,
    right: Bool,
    mut occluded: UInt32,
    frame: SsgiFrame,
    here: Vector3,
    step_u: Float32,
    step_v: Float32,
    initial_step: Float32,
    u: Float32,
    v: Float32,
    view_dir: Vector3,
    normal: Vector3,
    n: Float32,
    settings: SsgiSettings,
) -> Vector3:
    """Return one side of a slice's light: three.js's `horizonSampling`."""
    var uv_dir_u = Float32(1) if right else Float32(-1)
    var uv_dir_v = Float32(-1) if right else Float32(1)
    var sampling = Float32(1) if right else Float32(-1)
    var color = Vector3(0, 0, 0)
    var backface = settings.backface_lighting
    # At least one step, so the loop runs.
    for i in range(settings.step_count):  # pragma: no branch
        var fi = Float32(i)
        var offset = (
            pow(
                abs(frame.step_radius * (fi + initial_step) / frame.radius_vs),
                settings.exp_factor,
            )
            * frame.radius_vs
        )
        var reach = max(offset, fi + 1)
        var su = u + step_u * reach * uv_dir_u
        var sv = v + step_v * reach * uv_dir_v
        if su <= 0 or sv <= 0 or su >= 1 or sv >= 1:
            break
        var there = inputs.position(su, sv, inputs.depth(su, sv))
        var to_tap = there - here
        to_tap.normalize()
        var multiplier = Float32(1)
        if settings.use_linear_thickness:
            multiplier = min(max(-there.z / inputs.view.far, 0), 1) * 100
        var to_back = (
            there - view_dir * (multiplier * settings.thickness.value) - here
        )
        to_back.normalize()
        var front = gtao_fast_acos(min(max(to_tap.dot(view_dir), -1), 1))
        var back = gtao_fast_acos(min(max(to_back.dot(view_dir), -1), 1))
        var h_front = min(
            max((sampling * -front - (n - Float32(pi / 2))) / Float32(pi), 0),
            1,
        )
        var h_back = min(
            max((sampling * -back - (n - Float32(pi / 2))) / Float32(pi), 0),
            1,
        )
        var low = h_back if right else h_front
        var high = h_front if right else h_back
        var field = occluded_sectors(low, high - low) & ~occluded
        occluded = occluded | field
        var covered = Int(pop_count(field))
        if covered == 0:
            continue
        var light = inputs.color(su, sv)
        if rec709_luminance(light.r, light.g, light.b) <= 0.001:
            continue
        var facing = min(max(normal.dot(to_tap), 0), 1)
        if facing <= 0.001:
            continue
        var tap_normal = inputs.normal(su, sv)
        var toward = tap_normal.dot(-to_tap)
        var lit: Float32
        if backface > 0 and tap_normal.dot(view_dir) > 0:
            lit = abs(toward) * backface if toward < 0 else abs(toward)
        else:
            lit = min(max(toward, 0), 1)
        var share = Float32(covered) / Float32(SSGI_SECTORS) * facing * lit
        color = color + Vector3(light.r, light.g, light.b) * share
    return color


@fieldwise_init
struct NearestDepth(ImplicitlyCopyable):
    """The nearest of the four depths around a place, and where it is."""

    # The nearest and the farthest window depth of the four.
    var nearest: Float32
    var farthest: Float32
    # The center of the nearest depth's texel, across and down.
    var u: Float32
    var v: Float32


def nearest_of_four(view: DepthView, u: Float32, v: Float32) -> NearestDepth:
    """Return the nearest of the four depths around a place: the `gather()`
    that three.js's `SSGINode` and `GTAONode` do at a reduced resolution.

    Args:
        view: The frame's depth.
        u: Across.
        v: Down.

    Returns:
        The nearest and the farthest depth, and the nearest one's place.
        Of equal depths the upper left one is taken, then the upper right
        one, then the lower right one.
    """
    var w = Float32(view.width)
    var h = Float32(view.height)
    var left = (floor(u * w - 0.5) + 0.5) / w
    var top = (floor(v * h - 0.5) + 0.5) / h
    var right = left + 1 / w
    var bottom = top + 1 / h
    var upper_left = view.depth_at(left, 1 - top)
    var upper_right = view.depth_at(right, 1 - top)
    var lower_right = view.depth_at(right, 1 - bottom)
    var lower_left = view.depth_at(left, 1 - bottom)
    var nearest = min(
        min(upper_left, upper_right), min(lower_right, lower_left)
    )
    var farthest = max(
        max(upper_left, upper_right), max(lower_right, lower_left)
    )
    if upper_left == nearest:
        return NearestDepth(nearest, farthest, left, top)
    if upper_right == nearest:
        return NearestDepth(nearest, farthest, right, top)
    if lower_right == nearest:
        return NearestDepth(nearest, farthest, right, bottom)
    return NearestDepth(nearest, farthest, left, bottom)


def ssgi_jitter(u: Float32, v: Float32, jitter: Float32) -> Float32:
    """Return how far the march's first step moves, in steps: SSRT3's
    jitter, `rand(uv + jitter) * 2 - 1`.

    Args:
        u: Across.
        v: Down.
        jitter: The frame's share of the jitter.

    Returns:
        A number from minus one up to one.
    """
    return glsl_rand(u + jitter, v + jitter) * 2 - 1


def ssgi_size(size: Int, settings: SsgiSettings) raises -> Int:
    """Return the signal's side for a frame's side.

    Args:
        size: The frame's side, in pixels.
        settings: The pass's settings, for the resolution scale.

    Returns:
        The signal's side, at least one.

    Raises:
        Error: If the rounded side does not fit in an integer.
    """
    return scaled_size(size, settings.resolution_scale)


def ssgi_pixel(
    inputs: ScreenInputs,
    x: Int,
    y: Int,
    settings: SsgiSettings,
    width: Int,
    height: Int,
) -> FloatColor:
    """Return one pixel of three.js's `SSGINode`.

    Args:
        inputs: The frame's light, depth and normals.
        x: The column.
        y: The row, down from the top.
        settings: The pass's settings.
        width: The signal's width in pixels.
        height: Its height.

    Returns:
        The indirect light in red, green and blue and the ambient
        occlusion in alpha: white with no light where the pixel holds no
        surface, as three.js's target is cleared. A slice or step count
        above 16777216 returns no indirect light.
    """
    var w = width
    var h = height
    var u = (Float32(x) + 0.5) / Float32(w)
    var v = (Float32(y) + 0.5) / Float32(h)
    var depth = inputs.depth(u, v)
    var normal_u = u
    var normal_v = v
    if settings.resolution_scale < 1:
        # The nearest texel avoids bands. Across a silhouette, a blended
        # normal gives a dark rim, so the texel gives the normal too.
        var four = nearest_of_four(inputs.view, u, v)
        depth = four.nearest
        var ratio = _view_z_of(inputs.view, four.nearest) / _view_z_of(
            inputs.view, four.farthest
        )
        if abs(ratio - 1) > 0.01:
            normal_u = four.u
            normal_v = four.v
    if depth >= 1:
        return FloatColor(1, 1, 1, 1)
    if (
        settings.slice_count > MAX_SSGI_TAPS
        or settings.step_count > MAX_SSGI_TAPS
    ):
        return FloatColor(0, 0, 0, stored(1, UNSIGNED_BYTE_TARGET))
    var here = inputs.position(u, v, depth)
    var normal = inputs.normal(normal_u, normal_v)
    var view_dir = -here
    view_dir.normalize()
    var temporal = ssgi_temporal(settings)
    var noise_offset = Float32(((y - x) & 3)) * 0.25
    var noise_direction = interleaved_gradient_noise(
        Float32(x) + 0.5, Float32(y) + 0.5
    )
    var jitter = temporal[0] * 0.02
    var shifted = noise_offset + temporal[1]
    var initial_step = fraction(shifted) + ssgi_jitter(u, v, jitter)
    var steps = Float32(settings.step_count)
    var step_radius: Float32
    if settings.use_screen_space_sampling:
        step_radius = settings.radius * (Float32(w) / 2) / 16
    else:
        var half_proj = Float32(h) * inputs.view.projection.elements[5] / 4
        step_radius = max(settings.radius * half_proj / -here.z, steps)
    step_radius /= steps + 1
    var radius_vs = max(Float32(1), steps - 1) * step_radius
    var frame = SsgiFrame(step_radius, radius_vs, temporal[0], temporal[1])
    var slices = Float32(settings.slice_count)
    var ao = Float32(0)
    var color = Vector3(0, 0, 0)
    for i in range(settings.slice_count):  # pragma: no branch
        var angle = (Float32(i) + noise_direction + temporal[0]) * (
            Float32(pi) / slices
        )
        var slice_dir = Vector3(cos(angle), sin(angle), 0)
        var step_u = slice_dir.x / Float32(w)
        var step_v = slice_dir.y / Float32(h)
        var plane_normal = slice_dir
        plane_normal.cross(view_dir)
        plane_normal.normalize()
        var tangent = view_dir
        tangent.cross(plane_normal)
        var projected = normal - plane_normal * normal.dot(plane_normal)
        var projected_unit = projected
        projected_unit.normalize()
        var cos_n = min(max(projected_unit.dot(view_dir), -1), 1)
        var n = -glsl_sign(projected.dot(tangent)) * acos(cos_n)
        var occluded = UInt32(0)
        color = color + _horizon(
            inputs,
            True,
            occluded,
            frame,
            here,
            step_u,
            step_v,
            initial_step,
            u,
            v,
            view_dir,
            normal,
            n,
            settings,
        )
        color = color + _horizon(
            inputs,
            False,
            occluded,
            frame,
            here,
            step_u,
            step_v,
            initial_step,
            u,
            v,
            view_dir,
            normal,
            n,
            settings,
        )
        ao += Float32(Int(pop_count(occluded))) / Float32(SSGI_SECTORS)
    ao /= slices
    ao = min(max(pow(1 - min(max(ao, 0), 1), settings.ao_intensity), 0), 1)
    color = color * (settings.gi_intensity / slices)
    var shown = rec709_luminance(color.x, color.y, color.z)
    if shown > SSGI_MAX_LUMINANCE:
        color = color * (SSGI_MAX_LUMINANCE / shown)
    return FloatColor(
        color.x, color.y, color.z, stored(ao, UNSIGNED_BYTE_TARGET)
    )


def ssgi_signal(
    inputs: ScreenInputs, settings: SsgiSettings
) raises -> List[FloatColor]:
    """Return `SSGINode`'s two targets at every pixel, row by row from the
    top: the indirect light in red, green and blue and the AO in alpha.
    The signal is `ssgi_size` of the frame's width and height.

    Args:
        inputs: The frame's light, depth and normals.
        settings: The pass's settings.

    Returns:
        One value a pixel.

    Raises:
        Error: If the signal's size does not fit in an integer.
    """
    var width = ssgi_size(inputs.width, settings)
    var height = ssgi_size(inputs.height, settings)
    var out = List[FloatColor](capacity=width * height)
    for y in range(height):  # pragma: no branch
        for x in range(width):  # pragma: no branch
            out.append(ssgi_pixel(inputs, x, y, settings, width, height))
    return out^


def widened(
    signal: List[FloatColor],
    width: Int,
    height: Int,
    out_width: Int,
    out_height: Int,
) raises -> List[FloatColor]:
    """Return a signal read bilinear at another size, as a pass texture of
    a smaller target is read.

    Args:
        signal: The signal, row by row from the top.
        width: Its width in pixels.
        height: Its height.
        out_width: The width to return.
        out_height: The height to return.

    Returns:
        One value a pixel. The signal itself at its own size.

    Raises:
        Error: If the signal does not have one value a pixel.
    """
    if len(signal) != width * height:
        raise Error("A screen-space signal needs one value a pixel")
    if width == out_width and height == out_height:
        return signal.copy()
    var source = LightView(signal, width, height)
    var out = List[FloatColor](capacity=out_width * out_height)
    for y in range(out_height):  # pragma: no branch
        for x in range(out_width):  # pragma: no branch
            out.append(source.sample(u_of(x, out_width), v_of(y, out_height)))
    return out^


def ssgi_composite(mut frame: RenderTarget, signal: List[FloatColor]) raises:
    """Mix the SSGI into the frame: `frame * ao + frame * gi`, the frame's
    color standing in for the example's diffuse color.

    Args:
        frame: The frame, changed in place.
        signal: The indirect light and the AO at every pixel of the frame.

    Raises:
        Error: If the signal does not have one value a pixel.
    """
    if len(signal) != len(frame.colors):
        raise Error("A screen-space signal needs one value a pixel")
    for slot in range(len(frame.colors)):  # pragma: no branch
        var color = frame.straight_at(slot)
        var gi = signal[slot]
        frame.colors[slot] = FloatColor(
            color.r * gi.a + color.r * gi.r,
            color.g * gi.a + color.g * gi.g,
            color.b * gi.a + color.b * gi.b,
            color.a,
        ).premultiplied()
        frame.data[slot] = False


# --- SSSNode -----------------------------------------------------------------


struct SssSettings(ImplicitlyCopyable):
    """What an SSS pass reads, named as three.js names its uniforms, with
    its defaults."""

    # The main light, one of the scene's `lights`.
    var light: LightIndex
    var max_distance: Length
    var thickness: Length
    var shadow_intensity: Float32
    var quality: Float32
    var use_temporal_filtering: Bool
    var frame_id: Int

    def __init__(out self):
        """Start with three.js's defaults and the scene's first light."""
        self.light = LightIndex(0)
        self.max_distance = Length(0.1, METER)
        self.thickness = Length(0.01, METER)
        self.shadow_intensity = 1
        self.quality = 0.5
        self.use_temporal_filtering = False
        self.frame_id = 0


def check_sss(settings: SssSettings) raises:
    """Refuse settings no SSS pass could run.

    Args:
        settings: The settings.

    Raises:
        Error: If the light index is negative, a number is not finite, or
            the frame count is negative.
    """
    require_valid(
        settings.light.is_valid(), "An SSS pass's light must not be negative"
    )
    var finite = (
        isfinite(settings.max_distance.value)
        and isfinite(settings.thickness.value)
        and isfinite(settings.shadow_intensity)
        and isfinite(settings.quality)
    )
    require_finite_group(finite, "An SSS pass setting must be finite")
    require_non_negative(
        settings.frame_id, "An SSS pass's frame count must not be negative"
    )


def sss_light_direction(
    scene: Scene, light: LightIndex, view: Matrix4
) raises -> Vector3:
    """Return the direction toward a light in the camera's space: three.js's
    `cameraViewMatrix.transformDirection( lightPosition - lightTargetPosition )`.

    Args:
        scene: The scene.
        light: Which of its lights.
        view: The camera's view matrix.

    Returns:
        The unit direction.

    Raises:
        Error: If the scene has no such light, or its node or target is not
            in the scene.
    """
    if light.value >= len(scene.lights):
        raise Error("An SSS pass's light must be one of the scene's")
    ref shining = scene.lights[light.value]
    var aimed = Vector3(0, 0, 0)
    if shining.target != NO_PARENT:
        aimed = scene.world_position(shining.target)
    var toward = scene.world_position(shining.node) - aimed
    toward.transform_direction(view)
    return toward


def _view_z_of(view: DepthView, depth: Float32) -> Float32:
    """Return three.js's `perspectiveDepthToViewZ` or
    `orthographicDepthToViewZ`, by the camera."""
    if view.perspective:
        return (view.near * view.far) / (
            (view.far - view.near) * depth - view.far
        )
    return (view.near - view.far) * depth - view.near


def sss_pixel(
    inputs: ScreenInputs,
    x: Int,
    y: Int,
    toward: Vector3,
    settings: SssSettings,
) -> Float32:
    """Return one pixel of three.js's `SSSNode`.

    Args:
        inputs: The frame's depth.
        x: The column.
        y: The row, down from the top.
        toward: The direction toward the light, in the camera's space.
        settings: The pass's settings.

    Returns:
        One less the shadow: one where lit, and one where the pixel holds
        no surface, as three.js's target is cleared to white.
    """
    var w = Float32(inputs.width)
    var h = Float32(inputs.height)
    var u = (Float32(x) + 0.5) / w
    var v = (Float32(y) + 0.5) / h
    var depth = inputs.depth(u, v)
    if depth >= 1:
        return 1
    var start = inputs.position(u, v, depth)
    var end = start + toward * settings.max_distance.value
    # The ray's coordinate and window depth, both linear along it.
    var origin = Vector3(u, v, depth)
    var far_end = window_position(inputs.view.projection.transform_point(end))
    var pixels = max(abs(far_end.x - u) * w, abs(far_end.y - v) * h) * min(
        max(settings.quality, 0), 1
    )
    # A ray whose end has no place on the image shadows nothing.
    if not isfinite(pixels):
        return 1
    var steps = Int(pixels)
    var temporal = Float32(0)
    var frame = Float32(0)
    if settings.use_temporal_filtering:
        temporal = SPATIAL_OFFSETS[settings.frame_id % 4]
        frame = Float32(settings.frame_id)
    var noise = (
        interleaved_gradient_noise(Float32(x) + 0.5, Float32(y) + 0.5)
        + temporal
    )
    var offset = fraction(noise) + glsl_rand(u + frame, v + frame)

    def parameter(index: Int) {imm} -> Float32:
        return (Float32(index) + offset) / Float32(steps)

    def accept(
        su: Float32, sv: Float32, s: Float32, raw: Float32, last: Float32
    ) {imm} -> Bool:
        # An occluder is at most `thickness` in front of the ray.
        var ray_z = ray_view_position(inputs.view, origin, far_end, s).z
        return _view_z_of(inputs.view, raw) - ray_z < settings.thickness.value

    def anywhere(su: Float32, sv: Float32) {imm} -> Bool:
        return True

    var hit = trace_linear(
        inputs.view, origin, far_end, steps, parameter, accept, False, anywhere
    )
    if hit.found == 1:
        return 1 - settings.shadow_intensity
    return 1


def sss_light(
    mut frame: RenderTarget,
    inputs: ScreenInputs,
    toward: Vector3,
    settings: SssSettings,
):
    """Multiply the frame's light by `SSSNode`'s shadow.

    Args:
        frame: The frame, changed in place.
        inputs: The frame's depth.
        toward: The direction toward the light, in the camera's space.
        settings: The pass's settings.
    """
    for y in range(frame.height):  # pragma: no branch
        for x in range(frame.width):  # pragma: no branch
            var slot = y * frame.width + x
            var shade = sss_pixel(inputs, x, y, toward, settings)
            var color = frame.colors[slot]
            frame.colors[slot] = FloatColor(
                color.r * shade, color.g * shade, color.b * shade, color.a
            )
            frame.data[slot] = False
