# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""The last frame's finished light, moved to where its surfaces are now:
three.js r188's `reprojectedBeauty`, from
`examples/jsm/tsl/display/ReprojectedBeautyNode.js`.

A screen-space reflection that reads it sees the reflections of the last
frame too, so mirrors that face each other show more than one bounce.

**The search.** A pixel finds its place in the last frame by its velocity.
The jitter of the camera is not in the velocity, so the change of the
projection's offset is added.

**The test.** The surface had a view-space z in the last frame: its z now
less `RenderTarget.depth_motions`. Each of the four taps around the place
counts only when the depth there is that z, within the slope of the surface
and a small tolerance. So no color comes across an edge.

**The support.** The alpha is the share of the four taps that count. It is
zero for a pixel with no surface, off the image, or without a last frame.
"""

from core.extent import require_texel_count
from math.matrix4 import Matrix4
from math.vector2 import Vector2
from postprocessing.filter_nodes import (
    orthographic_depth_to_view_z,
    perspective_depth_to_view_z,
)
from postprocessing.sampling import LightView
from postprocessing.screen_space import DepthView
from render.framebuffer import TRANSPARENT_BLACK, FloatColor
from render.target import RenderTarget
from std.math import floor, max, min


struct BeautyHistory(Copyable, Movable):
    """What a reprojection keeps of the last frame. Start with an empty
    one, and keep each finished frame in it."""

    var width: Int
    var height: Int
    # The last frame's straight light, row by row from the top.
    var light: List[FloatColor]
    # Its window depth.
    var depth: List[Float32]
    # Its camera's near and far distances, in meters.
    var near: Float32
    var far: Float32
    # The x and y offsets of its projection matrix, which a jitter moves.
    var offset: Vector2

    def __init__(out self):
        """Start with no last frame."""
        self.width = 0
        self.height = 0
        self.light = List[FloatColor]()
        self.depth = List[Float32]()
        self.near = 0
        self.far = 0
        self.offset = Vector2(0, 0)

    def keep(mut self, frame: RenderTarget, view: DepthView) raises:
        """Keep a finished frame for the next one.

        Args:
            frame: The frame, with every light that the next one's rays
                must see.
            view: The frame's depth, and the camera that drew it.

        Raises:
            Error: If the depth does not have one entry a pixel of the
                frame.
        """
        require_texel_count(
            len(view.depth),
            frame.width,
            frame.height,
            1,
            "A kept frame needs one depth a pixel",
        )
        self.width = frame.width
        self.height = frame.height
        self.light = List[FloatColor](capacity=frame.width * frame.height)
        for slot in range(frame.width * frame.height):  # pragma: no branch
            self.light.append(frame.straight_at(slot))
        self.depth = view.depth.copy()
        self.near = view.near
        self.far = view.far
        self.offset = _offset_of(view.projection)

    def reset(mut self):
        """Forget the last frame, as after a cut to another camera."""
        self.width = 0
        self.height = 0


def _offset_of(projection: Matrix4) -> Vector2:
    """Return the x and y offsets of a projection matrix."""
    return Vector2(projection.elements[8], projection.elements[9])


def _z_of(
    depth: Float32, near: Float32, far: Float32, perspective: Bool
) -> Float32:
    """Return the view-space z of a window depth: `depthToViewZ`."""
    if perspective:
        return perspective_depth_to_view_z(depth, near, far)
    return orthographic_depth_to_view_z(depth, near, far)


def _flatter(a: Float32, b: Float32) -> Float32:
    """Return the smaller of two slopes by size, the second on a tie."""
    return a if abs(a) < abs(b) else b


def _then_z(frame: RenderTarget, view: DepthView, x: Int, y: Int) -> Float32:
    """Return the view-space z that a pixel's surface had in the last
    frame. A texel past the edge loads zeros, as WebGPU's robust access
    gives."""
    var depth = Float32(0)
    var change = Float32(0)
    if x >= 0 and x < view.width and y >= 0 and y < view.height:
        depth = view.depth[y * view.width + x]
        change = frame.depth_motions[y * view.width + x]
    return _z_of(depth, view.near, view.far, view.perspective) - change


def reprojected_beauty_at(
    frame: RenderTarget,
    view: DepthView,
    history: BeautyHistory,
    u: Float32,
    v: Float32,
) -> FloatColor:
    """Return the last frame's light at a place in this one, unchecked.
    `reprojected_beauty` checks its input, and calls this for each pixel.

    Args:
        frame: This frame, with velocities of the depth's size.
        view: Its depth, and the camera that drew it.
        history: The last frame, of this frame's size.
        u: Across, zero at the left edge.
        v: Down, zero at the top edge.

    Returns:
        The straight light, and the support in alpha: the share of the
        four taps that held the same surface.
    """
    var w = Float32(view.width)
    var h = Float32(view.height)
    var x = min(max(Int(u * w), 0), view.width - 1)
    var y = min(max(Int(v * h), 0), view.height - 1)
    var slot = y * view.width + x
    if view.depth[slot] >= 1:
        return TRANSPARENT_BLACK
    var moved = frame.velocities[slot]
    var offset = _offset_of(view.projection)
    var then_u = u - moved.x * 0.5 + (offset.x - history.offset.x) * 0.5
    var then_v = v + moved.y * 0.5 + (history.offset.y - offset.y) * 0.5
    if not (then_u >= 0 and then_u <= 1 and then_v >= 0 and then_v <= 1):
        return TRANSPARENT_BLACK
    var expected = _then_z(frame, view, x, y)
    # The depth slope a pixel, from the flatter side, so that it does not
    # cross a silhouette.
    var slope_x = _flatter(
        _then_z(frame, view, x + 1, y) - expected,
        expected - _then_z(frame, view, x - 1, y),
    )
    var slope_y = _flatter(
        _then_z(frame, view, x, y + 1) - expected,
        expected - _then_z(frame, view, x, y - 1),
    )
    # Three pixels' worth of depth, for a curved surface.
    var footprint = abs(view.inverse.elements[5]) * abs(expected) * 3 / h
    var tolerance = max(footprint, 0.001)
    var px = then_u * w - 0.5
    var py = then_v * h - 0.5
    var base_x = floor(px)
    var base_y = floor(py)
    var part_x = px - base_x
    var part_y = py - base_y
    var old = LightView(history.light, history.width, history.height)
    var r = Float32(0)
    var g = Float32(0)
    var b = Float32(0)
    var support = Float32(0)
    for tap in range(4):  # pragma: no branch
        var dx = Float32(tap % 2)
        var dy = Float32(tap // 2)
        # The sampler holds a tap at the edge.
        var tx = min(max(Int(base_x + dx), 0), history.width - 1)
        var ty = min(max(Int(base_y + dy), 0), history.height - 1)
        var there = history.depth[ty * history.width + tx]
        if there >= 1:
            continue
        var z = _z_of(there, history.near, history.far, view.perspective)
        var wanted = (
            expected + slope_x * (dx - part_x) + slope_y * (dy - part_y)
        )
        if not (abs(z - wanted) <= tolerance):
            continue
        var weight_x = part_x if dx == 1 else 1 - part_x
        var weight_y = part_y if dy == 1 else 1 - part_y
        var weight = weight_x * weight_y
        var seen = old.at(tx, ty)
        r += seen.r * weight
        g += seen.g * weight
        b += seen.b * weight
        support += weight
    var share = max(support, 1e-6)
    return FloatColor(r / share, g / share, b / share, support)


def reprojected_beauty(
    frame: RenderTarget, view: DepthView, history: BeautyHistory
) raises -> List[FloatColor]:
    """Return the last frame's light moved to where its surfaces are in
    this one: three.js's `reprojectedBeauty( beautyPass, prePass )`, held
    in a texture by `rtt`.

    Args:
        frame: This frame, with an `OUTPUT_VELOCITY` attachment. Its own
            light is not read.
        view: Its depth, and the camera that drew it.
        history: The last frame, from `BeautyHistory.keep`. A history of
            another size, or an empty one, supports nothing.

    Returns:
        One entry a pixel, row by row from the top: the straight light,
        and the support in alpha. `ssr_node_signal` reads it as its
        `beauty`.

    Raises:
        Error: If the frame has no velocity attachment, or the depth is of
            another size.
    """
    if not frame.has_velocities():
        raise Error("A reprojection reads the frame's velocity attachment")
    if view.width != frame.width or view.height != frame.height:
        raise Error("A reprojection needs one depth a pixel of the frame")
    var count = frame.width * frame.height
    if history.width != frame.width or history.height != frame.height:
        return List[FloatColor](length=count, fill=TRANSPARENT_BLACK)
    var out = List[FloatColor](capacity=count)
    for slot in range(count):  # pragma: no branch
        var u = (Float32(slot % frame.width) + 0.5) / Float32(frame.width)
        var v = (Float32(slot // frame.width) + 0.5) / Float32(frame.height)
        out.append(reprojected_beauty_at(frame, view, history, u, v))
    return out^
