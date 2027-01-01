# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""How the views of an impostor are laid out and which of them a camera
sees: the arithmetic of three.js r188's `ImpostorAtlas`.

An atlas holds one column of views for each azimuth around the y axis of
the object and one row for each elevation, from the horizon up. A view is
orthographic. The views of one row share one height, and each row has its
own. `ImpostorLayout` holds those sizes, and `ImpostorLayout.card` places
the quad that shows the views nearest to a camera.

See `objects.impostor_atlas` for the bake and `materials.impostor_nodes`
for the blend of the views.
"""

from std.math import atan2, cos, hypot, isfinite, pi, sin

from cameras.orthographic_camera import OrthographicCamera
from core.ordinal import require_index_in_count, require_positive
from math.vector3 import Vector3
from units.si import METER, RADIAN, Angle, Length

# How much larger than the object a view is, so its edge texels are empty.
comptime _MARGIN = 1.02
comptime _SLACK = 1e-4


@fieldwise_init
struct ImpostorCard(Copyable, Movable):
    """A card turned toward a camera, and the views it shows, all in the
    object's space."""

    # The unit direction toward the camera.
    var forward: Vector3
    # The view at or before the camera's azimuth, from zero, and how far the
    # camera is toward the next one.
    var view: Float32
    var blend: Float32
    # The row at the camera's elevation, with its fraction.
    var row: Float32
    # The height of the card's edges above the impostor's anchor, which is
    # the point of the axis at the origin of the object, in meters.
    var bottom: Float32
    var top: Float32
    # The corners: bottom left, bottom right, top right and top left.
    var corners: Array[Vector3, 4]


struct ImpostorLayout(Copyable, Movable):
    """The grid of views of an atlas and the size of each."""

    # How many views there are around the y axis.
    var azimuths: Int
    # The elevation of each row, from the horizon up.
    var elevations: List[Angle]
    # The size of a view, in texels.
    var tile_width: Int
    var tile_height: Int
    # The center of the views, in the object's space.
    var center: Vector3
    # Half the height of the object's box.
    var half_y: Length
    # Half the width of every view, and half the height of each row's.
    var half_width: Length
    var half_heights: List[Length]

    def __init__(
        out self,
        points: List[Vector3],
        azimuths: Int,
        elevations: Int,
        max_elevation: Angle,
        tile_width: Int,
    ) raises:
        """Lay out the views of an object, as three.js's `bake` does.

        Args:
            points: The object's vertices, in its own space.
            azimuths: How many views there are around the y axis.
            elevations: How many rows of views there are. One row is the
                horizon.
            max_elevation: The elevation of the highest row, from zero to
                less than a quarter turn.
            tile_width: The width of a view, in texels. The height follows
                the shape of the object.

        Raises:
            Error: If there are no points or one is not finite, a count or
                the width is not positive, or the elevation is out of its
                range.
        """
        require_positive(azimuths, "An impostor needs one azimuth or more")
        require_positive(elevations, "An impostor needs one elevation or more")
        require_positive(tile_width, "An impostor's view needs one texel")
        require_positive(len(points), "An impostor needs an object to bake")
        var highest = max_elevation.to(RADIAN)
        # Written so a NaN is refused too.
        if not (highest >= 0 and highest < pi / 2):
            raise Error(
                "An impostor's highest elevation is from the horizon to"
                " less than a quarter turn"
            )
        self.azimuths = azimuths
        self.tile_width = tile_width
        self.elevations = List[Angle]()
        for row in range(elevations):  # pragma: no branch
            var share = Float32(row) / Float32(max(elevations - 1, 1))
            self.elevations.append(Angle(share * highest, RADIAN))
        var low = points[0]
        var high = points[0]
        for point in points:  # pragma: no branch
            if not point.is_finite():
                raise Error("An impostor's vertices must be finite")
            low.min(point)
            high.max(point)
        self.center = (low + high) * 0.5
        var half_y = Float64(high.y - low.y) / 2
        var radius = Float64(0)
        for point in points:  # pragma: no branch
            radius = max(
                radius,
                hypot(
                    Float64(point.x - self.center.x),
                    Float64(point.z - self.center.z),
                ),
            )
        var half_width = radius * _MARGIN + _SLACK
        var tallest = Float64(0)
        self.half_heights = List[Length]()
        for elevation in self.elevations:  # pragma: no branch
            var angle = Float64(elevation.value)
            var half = (
                half_y * cos(angle) + radius * sin(angle)
            ) * _MARGIN + _SLACK
            tallest = max(tallest, half)
            self.half_heights.append(Length(Float32(half), METER))
        self.half_y = Length(Float32(half_y), METER)
        self.half_width = Length(Float32(half_width), METER)
        # The views keep the shape of the tallest one.
        self.tile_height = max(
            4, Int(Float64(tile_width) * tallest / half_width + 0.5)
        )

    def rows(self) -> Int:
        """Return how many rows of views there are."""
        return len(self.elevations)

    def radius(self) -> Length:
        """Return the radius of the views' bounding sphere about `center`,
        three.js's `boundingSphere.radius`."""
        var tallest = Float32(0)
        for half in self.half_heights:  # pragma: no branch
            tallest = max(tallest, half.value)
        return Length(hypot(self.half_width.value, tallest), METER)

    def anchor(self, row: Int) raises -> Length:
        """Return the height of the center above the impostor's anchor, as
        a row's view shows it: three.js's `_getRowAnchors`.

        Args:
            row: The row, from the horizon up.

        Returns:
            The height.

        Raises:
            Error: If there is no such row.
        """
        self._check_row(row)
        return Length(self.center.y * cos(self.elevations[row].value), METER)

    def camera(self, row: Int, view: Int) raises -> OrthographicCamera:
        """Return the camera that bakes one view, in the object's space.

        Args:
            row: The row, from the horizon up.
            view: The column. View zero looks from +z, and the next ones
                turn toward +x.

        Returns:
            The camera, aimed at the center.

        Raises:
            Error: If there is no such view.
        """
        self._check_row(row)
        require_index_in_count(
            view, self.azimuths, "An impostor has no such view"
        )
        var distance = hypot(self.half_width.value, self.half_y.value) * 2 + 1
        var half = self.half_heights[row].value
        var camera = OrthographicCamera(
            Length(-self.half_width.value, METER),
            self.half_width,
            Length(half, METER),
            Length(-half, METER),
            Length(distance * 0.25, METER),
            Length(distance * 2, METER),
        )
        var azimuth = Float32(view) / Float32(self.azimuths) * 2 * pi
        var elevation = self.elevations[row].value
        var toward = Vector3(
            sin(azimuth) * cos(elevation),
            sin(elevation),
            cos(azimuth) * cos(elevation),
        )
        camera.place(toward * distance + self.center, self.center)
        return camera^

    def card(
        self, to_camera: Vector3, perspective: Bool
    ) raises -> ImpostorCard:
        """Return the card a camera sees: three.js's position node.

        A card for a perspective camera stands half the width of a view in
        front of the center, so the ground does not hide the foot of the
        object. It is scaled about the eye, so it covers the same pixels. A
        card for an orthographic camera, such as a sun's, stands behind the
        center. Its foot stays at the foot of the object.

        Args:
            to_camera: From the center to the eye of a perspective camera,
                or any vector toward an orthographic one, in the object's
                space.
            perspective: Whether the camera has perspective.

        Returns:
            The card.

        Raises:
            Error: If the vector is zero or not finite.
        """
        var length = to_camera.length()
        if not isfinite(length) or length == 0:
            raise Error("An impostor needs a direction to its camera")
        var forward = to_camera / length
        var flat = max(hypot(to_camera.x, to_camera.z), Float32(1e-6))
        var right = Vector3(to_camera.z / flat, 0, -to_camera.x / flat)
        var up = forward
        up.cross(right)
        var count = Float32(self.azimuths)
        var turn = (
            atan2(to_camera.x, to_camera.z) * (count / (2 * Float32(pi)))
            + count
        )
        var whole = Float32(Int(turn))
        var last = self.rows() - 1
        var row = Float32(0)
        if last > 0 and self.elevations[last].value > 0:
            row = min(
                max(atan2(to_camera.y, flat), Float32(0))
                * Float32(last)
                / self.elevations[last].value,
                Float32(last),
            )
        # The views of two rows keep their size in the world. Each is moved
        # so the anchor stays where the camera sees it. The card covers both.
        var row_a = Int(row)
        var row_b = min(row_a + 1, last)
        var anchor = self.center.y * flat / max(length, Float32(1e-6))
        var shift_a = self.anchor(row_a).value - anchor
        var shift_b = self.anchor(row_b).value - anchor
        var half_a = self.half_heights[row_a].value
        var half_b = self.half_heights[row_b].value
        var bottom = min(shift_a - half_a, shift_b - half_b)
        var top = max(shift_a + half_a, shift_b + half_b)
        var corners = Array[Vector3, 4](fill=Vector3(0, 0, 0))
        var half = self.half_width.value
        for corner in range(4):  # pragma: no branch
            var x = half if corner == 1 or corner == 2 else -half
            var y = top if corner >= 2 else bottom
            var point = self.center + right * x + up * y
            if perspective:
                var eye = self.center + to_camera
                var scale = max(1 - half / length, Float32(0.5))
                point = eye + (point - eye) * scale
            else:
                point = point - forward * (
                    half * _rise(point.y, self.center.y * 1.2)
                )
            corners[corner] = point
        return ImpostorCard(
            forward,
            whole % count,
            turn - whole,
            row,
            bottom + anchor,
            top + anchor,
            corners^,
        )

    def _check_row(self, row: Int) raises:
        """Refuse a row that is not in the grid.

        Raises:
            Error: If there is no such row.
        """
        require_index_in_count(row, self.rows(), "An impostor has no such row")


def _rise(height: Float32, full: Float32) -> Float32:
    """Return GLSL's `smoothstep(0, full, height)`. A `full` of zero is a
    step, which a shader leaves undefined."""
    if full == 0:
        return 1 if height > 0 else 0
    var t = min(max(height / full, Float32(0)), Float32(1))
    return t * t * (3 - 2 * t)
