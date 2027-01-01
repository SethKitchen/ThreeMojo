# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""A tube drawn as a pen moves, from three.js
`examples/jsm/misc/TubePainter.js`.

A `TubePainter` is a pen. `move_to` lifts it to a point, and `line_to`
draws a tube from where it was to a new point: a ring of fifteen sides at
each end, turned to face along the stroke, and the walls between them. The
first stroke after `move_to` also draws a half ball at each end. Each later
stroke moves the ball at the end to its own end. `size` scales the tube's
radius, one centimeter at a size of one. `geometry` returns what has been
drawn, with `position`, `normal` and `color`.

A ring turns no more than the stroke turns, so a tube does not twist. Each
ring's upward direction is the last one's, reflected into the new
direction, and then moved a little toward the last one.

three.js fills a buffer of a million vertices and moves its draw range on.
Here the lists grow as strokes are drawn. three.js's painter owns a mesh
with a `STANDARD` material that reads the vertex colors, and turns its
frustum culling off; the caller makes that mesh here.

## What differs from three.js

- Only equal endpoints skip a stroke. three.js compares a squared distance,
  which drops the smallest strokes.
- three.js leaves the second triangle of a side out of a ball where the ring
  is a millimeter wide or less. Then a change of size can write past the
  end ball. Here only the ring at the tip has one triangle a side, so each
  ball has the same number of vertices.
"""

from core.buffer_attribute import BufferAttribute
from core.buffer_geometry import BufferGeometry, COLOR
from geometries.surface import position_normal_surface
from math.finite import require_finite
from math.space_curve import Point3, cross3, normalized3, point3
from math.vector3 import Vector3, append_float64_xyz
from render.framebuffer import FloatColor
from std.math import cos, pi, sin, sqrt

# How many sides a stroke's ring has, three.js's `sides`.
comptime TUBE_SIDES = 15
# How many rings a ball at an end has, three.js's `latSegments`.
comptime TUBE_CAP_RINGS = 4
# A stroke's radius at a size of one, in meters.
comptime TUBE_RADIUS = Float64(0.01)
# How far each ring's upward direction moves back toward the last one's.
comptime _SMOOTHING = Float64(0.3)


def _dot(a: Point3, b: Point3) -> Float64:
    """Return the dot product."""
    return a[0] * b[0] + a[1] * b[1] + a[2] * b[2]


@fieldwise_init
struct _Facing(ImplicitlyCopyable):
    """How a ring is turned, three.js's `matrix1`: where its x, y and z
    axes go."""

    var side: Point3
    var normal: Point3
    var back: Point3

    def turned(self, point: Point3) -> Point3:
        """Return a point of the ring, turned."""
        return (
            self.side * point[0] + self.normal * point[1] + self.back * point[2]
        )


struct TubePainter(Movable):
    """A pen that draws tubes, three.js's `TubePainter`."""

    var positions: List[Float32]
    var normals: List[Float32]
    var colors: List[Float32]
    # How thick the next strokes are: a factor on `TUBE_RADIUS`.
    var size: Float32
    # The color of the next strokes, in linear light. White, as three.js's
    # painter has it.
    var color: FloatColor
    # Where the pen is, and how the last stroke's end was turned, how thick
    # it was and its color: three.js's `point2`, `matrix2`, `size2` and
    # `color2`.
    var _point: Vector3
    var _facing: _Facing
    var _last_size: Float32
    var _last_color: FloatColor
    # The last stroke's direction, three.js's `prevDirection`.
    var _direction: Point3
    # Whether the next stroke is the first since `move_to`.
    var _first: Bool
    # Where the ball at the end starts, three.js's `endCapStartIndex`.
    var _end_cap: Int
    # How many vertices `update` has counted, three.js's `count`.
    var _updated: Int

    def __init__(out self):
        """Create a pen at the origin with nothing drawn."""
        self.positions = List[Float32]()
        self.normals = List[Float32]()
        self.colors = List[Float32]()
        self.size = 1
        self.color = FloatColor(1, 1, 1)
        self._point = Vector3(0, 0, 0)
        self._facing = _Facing(
            point3(1, 0, 0), point3(0, 1, 0), point3(0, 0, 1)
        )
        self._last_size = 1
        self._last_color = FloatColor(1, 1, 1)
        self._direction = point3(0, 0, 0)
        self._first = True
        self._end_cap = 0
        self._updated = 0

    def set_size(mut self, value: Float32):
        """Set how thick the next strokes are, three.js's `setSize`.

        Args:
            value: A factor on the radius: one is one centimeter.
        """
        self.size = value

    def move_to(mut self, position: Vector3) raises:
        """Lift the pen to a point, three.js's `moveTo`.

        Args:
            position: Where the next stroke starts.

        Raises:
            Error: If the position is not finite. The pen stays unchanged.
        """
        _require_position(position)
        self._point = position
        self._first = True

    def line_to(mut self, position: Vector3) raises:
        """Draw a tube from the pen to a point, three.js's `lineTo`.
        Nothing is drawn to the point the pen is at.

        Args:
            position: Where the stroke ends, and the pen with it.

        Raises:
            Error: If the position is not finite. The pen stays unchanged.
        """
        _require_position(position)
        if position == self._point:
            return
        var start = _wide(self._point)
        var end = _wide(position)
        var direction = normalized3(end - start)
        var facing = self._facing_along(direction)
        if self._first:
            self._last_color = self.color
            self._last_size = self.size
            self._facing = facing
            self._cap(self.count(), start, facing, False)
            self._end_cap = self.count()
            self._cap(self._end_cap, end, facing, True)
        self._stroke(start, end, facing)
        # The ball at the end moves on to where the stroke ends.
        self._cap(self._end_cap, end, facing, True)
        self._point = position
        self._facing = facing
        self._direction = direction
        self._last_color = self.color
        self._last_size = self.size
        self._first = False

    def _facing_along(self, direction: Point3) -> _Facing:
        """Return how a ring is turned to face along a stroke, three.js's
        `calculateRMF`."""
        var normal: Point3
        if self._first:
            # Any direction across the stroke does. Up is best, until the
            # stroke goes up.
            if abs(direction[1]) < 0.99:
                normal = point3(0, 1, 0) - direction * direction[1]
            else:
                normal = point3(1, 0, 0) - direction * direction[0]
        else:
            normal = self._facing.normal
            var axis = cross3(self._direction, direction)
            if sqrt(_dot(axis, axis)) > 0.0001:
                var both = self._direction + direction
                var scale = -2.0 / (1.0 + _dot(self._direction, direction))
                normal += both * (scale * _dot(normal, both))
        var side = normalized3(cross3(direction, normal))
        normal = normalized3(cross3(side, direction))
        if not self._first:
            normal += (self._facing.normal - normal) * _SMOOTHING
            side = normalized3(cross3(direction, normalized3(normal)))
            normal = normalized3(cross3(side, direction))
        return _Facing(side, normal, -direction)

    def _put(
        mut self, at: Int, place: Point3, normal: Point3, tint: FloatColor
    ):
        """Write one vertex: a new one, or one that is there."""
        var unit = normalized3(normal)
        if at == self.count():
            append_float64_xyz(self.positions, place[0], place[1], place[2])
            append_float64_xyz(self.normals, unit[0], unit[1], unit[2])
            self.colors.extend([tint.r, tint.g, tint.b])
            return
        # A vertex is three numbers.
        for axis in range(3):  # pragma: no branch
            self.positions[at * 3 + axis] = Float32(place[axis])
            self.normals[at * 3 + axis] = Float32(unit[axis])
        self.colors[at * 3] = tint.r
        self.colors[at * 3 + 1] = tint.g
        self.colors[at * 3 + 2] = tint.b

    def _cap(mut self, first: Int, place: Point3, facing: _Facing, end: Bool):
        """Write a half ball from one vertex on, three.js's `addCap` and
        `updateEndCap`."""
        var radius = TUBE_RADIUS * Float64(self.size)
        var toward = Float64(-1) if end else Float64(1)
        var tint = self.color
        var at = first
        # The rings and the sides of a ball are fixed.
        for ring in range(TUBE_CAP_RINGS):  # pragma: no branch
            var one = Float64(ring) / TUBE_CAP_RINGS * pi * 0.5
            var two = Float64(ring + 1) / TUBE_CAP_RINGS * pi * 0.5
            for side in range(TUBE_SIDES):  # pragma: no branch
                var a = facing.turned(_on_ball(side, one, radius, toward))
                var b = facing.turned(_on_ball(side + 1, one, radius, toward))
                var c = facing.turned(_on_ball(side, two, radius, toward))
                var d = facing.turned(_on_ball(side + 1, two, radius, toward))
                var corners: List[Point3] = [a, b, c, b, d, c]
                if not end:
                    corners = [a, c, b, c, d, b]
                if ring == TUBE_CAP_RINGS - 1:
                    corners.shrink(3)
                for corner in corners:  # pragma: no branch
                    self._put(at, corner + place, corner, tint)
                    at += 1

    def _stroke(mut self, start: Point3, end: Point3, facing: _Facing):
        """Append the walls between two rings, three.js's `stroke`."""
        var before = self._last_color
        var after = self.color
        var near = TUBE_RADIUS * Float64(self._last_size)
        var far = TUBE_RADIUS * Float64(self.size)
        for i in range(TUBE_SIDES):  # pragma: no branch
            # three.js names the pen's new place `position1`, so its first
            # ring is at the start of the stroke.
            var a = self._facing.turned(_on_ring(i, near))
            var b = self._facing.turned(_on_ring((i + 1) % TUBE_SIDES, near))
            var c = facing.turned(_on_ring((i + 1) % TUBE_SIDES, far))
            var d = facing.turned(_on_ring(i, far))
            self._put(self.count(), a + start, a, before)
            self._put(self.count(), b + start, b, before)
            self._put(self.count(), d + end, d, after)
            self._put(self.count(), b + start, b, before)
            self._put(self.count(), c + end, c, after)
            self._put(self.count(), d + end, d, after)

    def count(self) -> Int:
        """Return how many vertices have been drawn, three.js's
        `drawRange.count`.

        Returns:
            Three for every triangle.
        """
        return len(self.positions) // 3

    def update(mut self) -> Tuple[Int, Int]:
        """Return the vertices drawn since the last update, three.js's
        `update`, which marks that range of its buffers to upload.

        The ball at the end of the last tube moves with each stroke, and its
        vertices can be before this range.

        Returns:
            The first vertex and how many there are. Zero of them when
            nothing new was drawn.
        """
        var start = self._updated
        self._updated = self.count()
        return (start, self._updated - start)

    def geometry(self) raises -> BufferGeometry:
        """Return what has been drawn.

        Returns:
            Triangles with `position`, `normal` and `color`.

        Raises:
            Error: Never; the lists hold whole points.
        """
        var geometry = BufferGeometry()
        position_normal_surface(
            geometry, self.positions.copy(), self.normals.copy()
        )
        geometry.set_attribute(
            String(COLOR), BufferAttribute(self.colors.copy(), 3)
        )
        return geometry^


def _require_position(position: Vector3) raises:
    """Refuse a place that is not finite."""
    for value in [position.x, position.y, position.z]:  # pragma: no branch
        require_finite(
            Float64(value), "A tube painter's position must be finite"
        )


def _wide(point: Vector3) -> Point3:
    """Return a point in doubles, as three.js has it."""
    return point3(Float64(point.x), Float64(point.y), Float64(point.z))


def _on_ring(side: Int, radius: Float64) -> Point3:
    """Return one corner of a ring, three.js's `getPoints`."""
    var angle = Float64(side) / TUBE_SIDES * 2 * pi
    return point3(sin(angle) * radius, cos(angle) * radius, 0)


def _on_ball(
    side: Int, latitude: Float64, radius: Float64, toward: Float64
) -> Point3:
    """Return one corner of a ball's ring."""
    var out = _on_ring(side, cos(latitude) * radius)
    out[2] = sin(latitude) * radius * toward
    return out
