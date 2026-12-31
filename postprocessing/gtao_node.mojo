# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Ground-truth ambient occlusion on the frame's own depth and normals:
three.js r188's `GTAONode`, from `examples/jsm/tsl/display/GTAONode.js`.

three.js r188 removed `GTAOPass`, which `postprocessing.gtao` holds, and
kept this node. The two differ:

- **The steps.** They crowd toward the surface by the square of their
  share, and a jitter moves them from pixel to pixel.
- **The horizons.** A sample counts less the farther it is, by the square
  of its share of the radius.
- **The arc.** The visible arc is the closed form of Activision's GTAO
  paper, weighted by how much of the normal lies in the slice.
- **The bias.** The shaded point moves toward the camera by a share of its
  distance, so that a flat surface seen at a shallow angle does not hide
  itself.
- **The size.** `resolution_scale` computes the occlusion at a share of the
  frame's size. Each pixel then takes the nearest of the four depths around
  it, and the normal of the same texel.

**The coordinate.** The node runs on three.js's WebGPU `uv()`, which grows
down. So do these functions.

**What the composer does with it.** three.js's example gives the occlusion
to the scene's materials with `builtinAOContext`, which darkens the
indirect light alone. The composer has one light a pixel, so the pass
scales it all, as `GTAOPass` does.
"""

from core.ordinal import require_non_negative
from math.cross import cross_vectors
from math.finite import require_finite_group
from math.sine import fraction
from math.utils import mix_delta
from math.vector3 import Vector3
from postprocessing.display_nodes import scaled_size
from postprocessing.filter_nodes import interleaved_gradient_noise
from postprocessing.gtao import MAX_GTAO_SAMPLES, gtao_grid_side, gtao_noise
from postprocessing.sampling import u_of
from postprocessing.screen_space import DepthView, glsl_rand, multiply_light
from postprocessing.ssgi import (
    SPATIAL_OFFSETS,
    SSGI_ROTATIONS,
    nearest_of_four,
    widened,
)
from render.framebuffer import FloatColor
from render.target import RenderTarget, UNSIGNED_BYTE_TARGET, stored
from std.math import acos, ceildiv, cos, isfinite, max, min, pi, pow, sin
from units.si import Length, METER

# How far the shaded point moves toward the camera, as a share of its
# distance.
comptime GTAO_DEPTH_BIAS = Float32(0.0005)


struct GtaoNodeSettings(ImplicitlyCopyable):
    """What `GTAONode` reads, named as three.js names it, with its
    defaults."""

    # `radius`: how far the samples reach from the surface.
    var radius: Length
    # `thickness`: how far in depth a sample may lie from the surface.
    var thickness: Length
    # `scale`: the power the occlusion is raised to.
    var scale: Float32
    # `samples`: how many samples a pixel takes, over all its slices.
    var samples: Int
    # `resolutionScale`: the occlusion's size, as a share of the frame's.
    var resolution_scale: Float32
    # `useTemporalFiltering`: whether the slices turn from frame to frame,
    # for a TRAA pass to average.
    var use_temporal_filtering: Bool
    # The frame's count, three.js's `frameId`. The composer raises it.
    var frame_id: Int

    def __init__(out self):
        """Start with three.js's defaults."""
        self.radius = Length(0.25, METER)
        self.thickness = Length(1.0, METER)
        self.scale = 1
        self.samples = 16
        self.resolution_scale = 1
        self.use_temporal_filtering = False
        self.frame_id = 0


def check_gtao_node(settings: GtaoNodeSettings) raises:
    """Refuse settings no GTAO node could use.

    Args:
        settings: The settings.

    Raises:
        Error: If a setting is not finite; the radius, the thickness or the
            scale is not positive; the resolution scale is not above zero
            and at most one; there is no sample, or more than 16777216; or
            the frame's count is negative.
    """
    require_finite_group(
        isfinite(settings.radius.value)
        and isfinite(settings.thickness.value)
        and isfinite(settings.scale)
        and isfinite(settings.resolution_scale),
        "A GTAO node setting must be finite",
    )
    if (
        settings.radius.value <= 0
        or settings.thickness.value <= 0
        or settings.scale <= 0
    ):
        raise Error("A GTAO node's radius, thickness and scale are positive")
    if settings.resolution_scale <= 0 or settings.resolution_scale > 1:
        raise Error("A GTAO node's resolution scale is above zero to one")
    if settings.samples < 1 or settings.samples > MAX_GTAO_SAMPLES:
        raise Error("A GTAO node takes one to 16777216 samples")
    require_non_negative(
        settings.frame_id, "A GTAO node's frame count must not be negative"
    )


def gtao_node_temporal(settings: GtaoNodeSettings) -> Tuple[Float32, Float32]:
    """Return the slices' turn and the steps' offset for a frame: three.js's
    `_temporalDirection` and `_temporalOffset`.

    Args:
        settings: The frame's count and whether the filter is on.

    Returns:
        The turn, as a share of the angle between two slices, and the
        offset, in pixels. Zero and one with the filter off.
    """
    if not settings.use_temporal_filtering:
        return (Float32(0), Float32(1))
    return (
        SSGI_ROTATIONS[settings.frame_id % 6],
        SPATIAL_OFFSETS[settings.frame_id % 4],
    )


def gtao_step_jitter(
    x: Int, y: Int, width: Int, height: Int, settings: GtaoNodeSettings
) -> Float32:
    """Return how far a pixel's steps move, as a share of one step.

    Args:
        x: The column.
        y: The row, down from the top.
        width: The occlusion's width in pixels.
        height: Its height.
        settings: The frame's count and whether the filter is on.

    Returns:
        A number from zero up to one, so each step stays in the radius.
    """
    var temporal = gtao_node_temporal(settings)
    var shift = temporal[0] * 0.02
    var noise = interleaved_gradient_noise(
        Float32(x) + 0.5 + temporal[1], Float32(y) + 0.5 + temporal[1]
    )
    return fraction(
        noise + glsl_rand(u_of(x, width) + shift, u_of(y, height) + shift)
    )


@fieldwise_init
struct _Slice(ImplicitlyCopyable):
    """What one slice's march reads of the pixel."""

    # The shaded point, moved toward the camera, and the way to it.
    var center: Vector3
    var view_dir: Vector3
    # The pixel's texel of the depth.
    var texel_x: Int
    var texel_y: Int
    var radius: Float32
    var thickness: Float32


@fieldwise_init
struct _ClipPoint(ImplicitlyCopyable):
    """A point or a direction in clip space, without its depth: the image
    needs none."""

    var x: Float32
    var y: Float32
    var w: Float32


def _to_clip(view: DepthView, v: Vector3, w: Float32) -> _ClipPoint:
    """Return the camera's projection times `(v, w)`."""
    ref p = view.projection.elements
    return _ClipPoint(
        p[0] * v.x + p[4] * v.y + p[8] * v.z + p[12] * w,
        p[1] * v.x + p[5] * v.y + p[9] * v.z + p[13] * w,
        p[3] * v.x + p[7] * v.y + p[11] * v.z + p[15] * w,
    )


def _raised(
    view: DepthView, slice: _Slice, clip: _ClipPoint, horizon: Float32
) -> Float32:
    """Return one horizon raised by the sample at a clip-space point.

    A sample off the image, on the pixel's own texel, or farther than the
    thickness in depth raises nothing.
    """
    var u = clip.x / clip.w * 0.5 + 0.5
    var v = 1 - (clip.y / clip.w * 0.5 + 0.5)
    if not (u > 0 and u < 1 and v > 0 and v < 1):
        return horizon
    var texel_x = Int(u * Float32(view.width))
    var texel_y = Int(v * Float32(view.height))
    if texel_x == slice.texel_x and texel_y == slice.texel_y:
        return horizon
    var seen = view.position(u, 1 - v, view.depth_at(u, 1 - v))
    var delta = seen - slice.center
    if not (abs(delta.z) < slice.thickness):
        return horizon
    var length = delta.length()
    var cosine = slice.view_dir.dot(delta) / max(length, Float32(0.0001))
    # The horizon falls back to the last one toward the radius.
    var share = min(length / slice.radius, Float32(1))
    return mix_delta(max(horizon, cosine), horizon, share * share)


def _arc(
    horizon: Float32, normal: Float32, n_cos: Float32, n_sin: Float32
) -> Float32:
    """Return four times the light of one half slice up to a horizon's
    angle: `-cos(2h - n) + cos(n) + 2h sin(n)`."""
    return -cos(2 * horizon - normal) + n_cos + 2 * horizon * n_sin


def gtao_node_occlusion(
    view: DepthView,
    normals: List[Vector3],
    noise: List[FloatColor],
    x: Int,
    y: Int,
    width: Int,
    height: Int,
    jitter: Float32,
    settings: GtaoNodeSettings,
) raises -> Float32:
    """Return one pixel of `GTAONode`: the ambient light that reaches it,
    one for none blocked.

    Args:
        view: The frame's depth.
        normals: One view-space normal per pixel of the frame.
        noise: The magic square, from `postprocessing.gtao.gtao_noise`.
        x: The column in the occlusion.
        y: The row, down from the top.
        width: The occlusion's width in pixels.
        height: Its height.
        jitter: How far the steps move, from `gtao_step_jitter`.
        settings: The radius, the thickness and the rest.

    Returns:
        The visibility, zero to one, raised to `scale`. A pixel with no
        surface gives one, as three.js's cleared target holds.

    Raises:
        Error: If a surface pixel reads noise that has no texel, or its
            sample count is not one through 16777216.
    """
    if settings.samples < 1 or settings.samples > MAX_GTAO_SAMPLES:
        raise Error("A GTAO node takes one to 16777216 samples")
    var u = u_of(x, width)
    var v = u_of(y, height)
    var depth = view.depth_at(u, 1 - v)
    var from_u = u
    var from_v = v
    if settings.resolution_scale < 1:
        # A normal between two surfaces belongs to neither, so it comes
        # from the texel of the depth.
        var four = nearest_of_four(view, u, v)
        depth = four.nearest
        from_u = four.u
        from_v = four.v
    if depth >= 1:
        return 1
    var normal = normals[view.slot_at(from_u, 1 - from_v)]
    normal.normalize()
    var point = view.position(u, 1 - v, depth)
    var view_dir = Vector3(0, 0, 1)
    if view.perspective:
        view_dir = -point
        view_dir.normalize()
    var slice = _Slice(
        point + view_dir * (abs(point.z) * GTAO_DEPTH_BIAS),
        view_dir,
        Int(u * Float32(view.width)),
        Int(v * Float32(view.height)),
        settings.radius.value,
        settings.thickness.value,
    )
    var clip = _to_clip(view, point, 1)
    var side = gtao_grid_side(len(noise))
    var texel = noise[((height - 1 - y) % side) * side + (x % side)]
    var tangent = Vector3(texel.r * 2 - 1, texel.g * 2 - 1, 0)
    tangent.normalize()
    var bitangent = Vector3(-tangent.y, tangent.x, 0)
    var directions = 3 if settings.samples < 30 else 5
    var steps = ceildiv(settings.samples, directions)
    var turn = gtao_node_temporal(settings)[0]
    var ao = Float32(0)
    for i in range(directions):  # pragma: no branch
        var angle = (Float32(i) + turn) / Float32(directions) * Float32(pi)
        var direction = tangent * cos(angle) + bitangent * sin(angle)
        var reach = _to_clip(view, direction * settings.radius.value, 0)
        var slice_bitangent = cross_vectors(direction, view_dir)
        slice_bitangent.normalize()
        var slice_tangent = cross_vectors(slice_bitangent, view_dir)
        var in_slice = normal - slice_bitangent * normal.dot(slice_bitangent)
        var weight = in_slice.length()
        in_slice = in_slice * (1 / max(weight, Float32(0.0001)))
        var n_sin = in_slice.dot(slice_tangent)
        var n_cos = min(max(in_slice.dot(view_dir), Float32(0)), Float32(1))
        var normal_angle = acos(n_cos)
        if n_sin < 0:
            normal_angle = -normal_angle
        var level = view_dir.dot(cross_vectors(in_slice, slice_bitangent))
        var ahead = level
        var behind = -level
        for j in range(steps):  # pragma: no branch
            var t = (Float32(j) + jitter) / Float32(steps)
            var share = t * t
            var dx = reach.x * share
            var dy = reach.y * share
            var dw = reach.w * share
            ahead = _raised(
                view,
                slice,
                _ClipPoint(clip.x + dx, clip.y + dy, clip.w + dw),
                ahead,
            )
            behind = _raised(
                view,
                slice,
                _ClipPoint(clip.x - dx, clip.y - dy, clip.w - dw),
                behind,
            )
        # The slice's tangent points away from the direction, so the
        # positive half is the one behind.
        var positive = acos(min(max(behind, Float32(-1)), Float32(1)))
        var negative = -acos(min(max(ahead, Float32(-1)), Float32(1)))
        ao += (
            weight
            * 0.25
            * (
                _arc(positive, normal_angle, n_cos, n_sin)
                + _arc(negative, normal_angle, n_cos, n_sin)
            )
        )
    ao = min(Float32(1), max(Float32(0), ao / Float32(directions)))
    return pow(ao, settings.scale)


def gtao_node_values(
    view: DepthView, normals: List[Vector3], settings: GtaoNodeSettings
) raises -> List[Float32]:
    """Return the occlusion at every pixel of the frame.

    Args:
        view: The frame's depth.
        normals: One view-space normal per pixel: `DepthView.normals`.
        settings: The settings.

    Returns:
        One visibility a pixel, row by row from the top, read bilinear from
        the occlusion's own size. Each is kept in eight bits, as three.js's
        `RedFormat` target keeps it.

    Raises:
        Error: Everything `gtao_node_occlusion` and `scaled_size` raise.
    """
    var width = scaled_size(view.width, settings.resolution_scale)
    var height = scaled_size(view.height, settings.resolution_scale)
    var noise = gtao_noise()
    var small = List[FloatColor](capacity=width * height)
    for y in range(height):  # pragma: no branch
        for x in range(width):  # pragma: no branch
            var value = gtao_node_occlusion(
                view,
                normals,
                noise,
                x,
                y,
                width,
                height,
                gtao_step_jitter(x, y, width, height, settings),
                settings,
            )
            value = stored(value, UNSIGNED_BYTE_TARGET)
            small.append(FloatColor(value, value, value, 1))
    var full = widened(small, width, height, view.width, view.height)
    var out = List[Float32](capacity=len(full))
    for slot in range(len(full)):  # pragma: no branch
        out.append(full[slot].r)
    return out^


def gtao_node_light(
    mut frame: RenderTarget, view: DepthView, settings: GtaoNodeSettings
) raises:
    """Scale the frame's light by the occlusion, alpha kept.

    Args:
        frame: The frame, changed in place.
        view: The frame's depth and normals.
        settings: The settings.

    Raises:
        Error: Everything `gtao_node_values` raises.
    """
    multiply_light(frame, gtao_node_values(view, view.normals(), settings))
