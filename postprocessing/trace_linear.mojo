# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""The screen-space ray march that the SSR and the SSS nodes share:
three.js r188's `traceLinear`, from `examples/jsm/tsl/utils/traceLinear.js`.

A ray is a line across the image. Its third number is the window depth.
Under a projection, that number is linear along the line, so one mix gives
the ray's depth at each step.
"""

from math.vector3 import Vector3
from postprocessing.screen_space import DepthView

# How many times a refined hit is bisected.
comptime TRACE_REFINE_STEPS = 8


@fieldwise_init
struct TraceHit(ImplicitlyCopyable):
    """Where a march ended: three.js's `{ hit, uv, depth, parameter }`."""

    # One if the ray hit, and zero if not. An `Int` and not a `Bool`: a flag
    # raised in a loop and read after it hangs the compiler; see the wiki's
    # "The Mojo compiler hang".
    var found: Int
    # The hit's texture coordinate, down from the top, and its depth.
    var u: Float32
    var v: Float32
    var depth: Float32
    # The hit's share of the ray.
    var parameter: Float32


def window_position(projection_point: Vector3) -> Vector3:
    """Return where a projected point is on the image, and its window
    depth: three.js's `getScreenPositionAndDepth`.

    Args:
        projection_point: The point in normalized device coordinates.

    Returns:
        The coordinate across, the coordinate down, and the window depth.
    """
    return Vector3(
        projection_point.x * 0.5 + 0.5,
        1 - (projection_point.y * 0.5 + 0.5),
        projection_point.z * 0.5 + 0.5,
    )


def ray_view_position(
    view: DepthView, origin: Vector3, end: Vector3, s: Float32
) -> Vector3:
    """Return the view-space point at a share of a ray.

    Args:
        view: The camera's view of the frame.
        origin: The ray's start: across, down and window depth.
        end: The ray's end.
        s: The share, zero at the start.

    Returns:
        The point, in the camera's space.
    """
    var at = origin + (end - origin) * s
    return view.position(at.x, 1 - at.y, at.z)


def any_surface(u: Float32, v: Float32) -> Bool:
    """Take every sample: a march's `refine_hit` with no surface to refuse.

    Args:
        u: The coordinate across.
        v: The coordinate down.

    Returns:
        True.
    """
    return True


def trace_linear[
    P: def(Int) -> Float32,
    A: def(Float32, Float32, Float32, Float32, Float32) -> Bool,
    R: def(Float32, Float32) -> Bool,
    //,
](
    view: DepthView,
    origin: Vector3,
    end: Vector3,
    steps: Int,
    parameter: P,
    accept: A,
    refine: Bool,
    refine_hit: R,
) -> TraceHit:
    """March a ray through the depth, one sample at a time.

    A ray that leaves the image ends the march. The first sample that the
    ray is not in front of, and that `accept` takes, is the hit. A refined
    hit is bisected eight times toward the sample before it, if the ray was
    in front there. Then `accept` must take the refined hit too.

    Parameters:
        P: The type of `parameter`.
        A: The type of `accept`.
        R: The type of `refine_hit`.

    Args:
        view: The frame's depth.
        origin: The ray's start: across, down and window depth.
        end: The ray's end.
        steps: How many samples the march takes.
        parameter: Returns the share of the ray at a sample's index.
        accept: Takes the coordinate across and down, the share, the depth
            and the share of the sample before. That last share is negative
            where there is no wider tolerance to give.
        refine: Whether a hit is bisected.
        refine_hit: Takes a bisected sample's coordinate, and returns
            whether the ray can hit the surface there.

    Returns:
        The hit, with a `found` of zero where there is none.
    """
    var delta = end - origin
    var found = 0
    var s = Float32(0)
    var hit_s = Float32(0)
    var hit_u = Float32(0)
    var hit_v = Float32(0)
    var hit_depth = Float32(0)
    var before = Float32(0)
    var in_front = True
    var bisects = 0
    for i in range(steps):
        var last = s
        s = parameter(i)
        var u = origin.x + delta.x * s
        var v = origin.y + delta.y * s
        # A ray with no place on the image is outside it too.
        if not (s <= 1 and u >= 0 and v >= 0 and u <= 1 and v <= 1):
            break
        var raw = view.depth_at(u, 1 - v)
        var was_in_front = in_front
        in_front = origin.z + delta.z * s < raw
        if in_front:
            continue
        if not accept(u, v, s, raw, last if refine else Float32(-1)):
            continue
        found = 1
        hit_s = s
        hit_u = u
        hit_v = v
        hit_depth = raw
        before = last
        bisects = TRACE_REFINE_STEPS if refine and was_in_front else 0
        break
    for _ in range(bisects):
        var mid = (before + hit_s) * 0.5
        var u = origin.x + delta.x * mid
        var v = origin.y + delta.y * mid
        var raw = view.depth_at(u, 1 - v)
        if origin.z + delta.z * mid >= raw and refine_hit(u, v):
            hit_s = mid
        else:
            before = mid
    if bisects > 0:
        hit_u = origin.x + delta.x * hit_s
        hit_v = origin.y + delta.y * hit_s
        hit_depth = view.depth_at(hit_u, 1 - hit_v)
    if found == 1 and refine:
        # A bisection can end on a step of the depth.
        if not accept(hit_u, hit_v, hit_s, hit_depth, -1):
            found = 0
    return TraceHit(found, hit_u, hit_v, hit_depth, hit_s)
