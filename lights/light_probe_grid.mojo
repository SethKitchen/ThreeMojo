# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""A box of light probes, from three.js
`examples/jsm/lighting/LightProbeGrid.js` and
`examples/jsm/tsl/lighting/LightProbeGridNode.js`.

A `LightProbeGrid` is a box `width` by `height` by `depth` around its
`position`, with a light probe at each point of a regular grid in it:
nine spherical harmonic colors each, bands zero to two.
`renderers.light_probe_grid_utils` bakes them. A surface takes the
probes around it and adds their irradiance at its normal to its indirect
light.

**The cells.** The box is split into one cell for each probe, and each
probe stands in the middle of its cell. So the outermost probes are half a
cell inside the box, and not in the walls that a box often follows. This is
three.js since r187.

**The lookup.** `LightProbeGridNode` moves the surface half a probe
spacing along its normal, so a surface does not read the probe behind
it. A surface whose moved point is outside the box takes nothing:
`grid_holds`. For the others it reads the probes' 3D textures there with a
linear filter, clamped to the outermost probes. That is a trilinear blend
of the eight probes around the point. `grid_taps` gives the eight probes and their
weights. Both backends call it, and both blend the coefficients and then
take the irradiance in one order, so their sums round alike. The
irradiance is held at zero or above, times `intensity`.

**One grid lights a surface.** Where boxes overlap, the grid with the
highest `priority` lights the surface, and on a tie the last one.
`ordered_grids` puts the winners first, so both backends take the first grid
that `grid_holds` the surface.

This module lives in `lights/`, beside `light_probe.mojo`. three.js's
`lighting/` directory has no counterpart here, and a new top-level
package would change the build for every other package.

## Numerical range correction

Finite norm-dependent directions and lengths use scale-safe arithmetic.
Extreme finite results can differ from direct three.js r180 arithmetic.
See `docs/wiki/Norm-consumers.md` for the changed operations, retained
limits, and explicit zero and nonfinite rules.
"""

from core.ordinal import require_index_in_count
from math.finite import (
    require_finite,
    require_finite_group,
    require_positive_finite,
    require_non_negative_finite,
)
from math.spherical_harmonics3 import SH_COUNT, SphericalHarmonics3
from math.vector3 import Vector3, append_vector3
from std.math import floor, isfinite, max, min
from units.si import Length, METER

# Where a grid's size says to take its probe count from: three.js's
# `widthProbes` and the other two left out.
comptime AUTO_PROBES = 0
# Axis counts are stored as Float32 in the device header. Every integer
# through 2**24 is exact. Probe indices use Int32 on both backends.
comptime MAX_GRID_AXIS = 1 << 24
comptime MAX_GRID_PROBES = Int(Int32.max)


@fieldwise_init
struct GridTaps(ImplicitlyCopyable):
    """The eight probes a position blends, and their weights.

    Corner `c` is `x` one step on when bit zero of `c` is set, `y` when
    bit one is, and `z` when bit two is.
    """

    # Each corner's probe, its index in `LightProbeGrid.probes`.
    var probes: SIMD[DType.int32, 8]
    # Each corner's weight. They add to one.
    var weights: SIMD[DType.float32, 8]


@fieldwise_init
struct _AxisTap(ImplicitlyCopyable):
    """One axis of a lookup: the lower probe, the step to the upper one,
    and how far toward it."""

    var index: Int
    var step: Int
    var fraction: Float32


def _axis_tap(
    coordinate: Float32,
    normal: Float32,
    low: Float32,
    high: Float32,
    count: Int,
) -> _AxisTap:
    """Return one axis's lower probe, step and fraction: the position
    moved half a spacing along the normal, clamped to the outermost
    probes."""
    if count == 1:
        return _AxisTap(0, 0, 0)
    var cells = Float32(count)
    var spacing = (high - low) / cells
    var moved = coordinate + normal * spacing * 0.5
    # In cells from the first probe, which stands in the middle of its own.
    var along = (moved - low) / (high - low) * cells - 0.5
    along = min(max(along, Float32(0)), cells - 1)
    var index = Int(floor(along))
    if index >= count - 1:
        return _AxisTap(count - 1, 0, 0)
    return _AxisTap(index, 1, along - Float32(index))


def grid_taps(
    position: Vector3,
    normal: Vector3,
    low: Vector3,
    high: Vector3,
    count_x: Int,
    count_y: Int,
    count_z: Int,
) -> GridTaps:
    """Return the eight probes a surface blends and their weights, three.js's
    `LightProbeGridNode` texture read.

    Both backends call it.

    Args:
        position: Where the surface is, in world space.
        normal: Its unit normal, in world space.
        low: The box's lowest corner.
        high: The box's highest corner.
        count_x: How many probes along x. At least one.
        count_y: How many probes along y. At least one.
        count_z: How many probes along z. At least one.

    Returns:
        The probes and their weights. A point outside the box takes the
        probes nearest to it; ask `grid_holds` first.
    """
    var ax = _axis_tap(position.x, normal.x, low.x, high.x, count_x)
    var ay = _axis_tap(position.y, normal.y, low.y, high.y, count_y)
    var az = _axis_tap(position.z, normal.z, low.z, high.z, count_z)
    var probes = SIMD[DType.int32, 8](0)
    var weights = SIMD[DType.float32, 8](0)
    for corner in range(8):  # pragma: no branch
        var ox = corner & 1
        var oy = (corner >> 1) & 1
        var oz = (corner >> 2) & 1
        var x = ax.index + ox * ax.step
        var y = ay.index + oy * ay.step
        var z = az.index + oz * az.step
        probes[corner] = Int32(x + count_x * (y + count_y * z))
        var wx = ax.fraction if ox == 1 else 1 - ax.fraction
        var wy = ay.fraction if oy == 1 else 1 - ay.fraction
        var wz = az.fraction if oz == 1 else 1 - az.fraction
        weights[corner] = wx * wy * wz
    return GridTaps(probes, weights)


def _axis_holds(
    coordinate: Float32,
    normal: Float32,
    low: Float32,
    high: Float32,
    count: Int,
) -> Bool:
    """Return True if one axis of a surface's moved point is in the box."""
    var spacing = (high - low) / Float32(count)
    var moved = coordinate
    # The move would span the whole box on an axis of one probe.
    if count > 1:
        moved = coordinate + normal * spacing * 0.5
    # A hundredth of a cell more, so that rounding leaves out no surface on
    # the box's own faces.
    var margin = spacing * 0.01
    return moved >= low - margin and moved <= high + margin


def grid_holds(
    position: Vector3,
    normal: Vector3,
    low: Vector3,
    high: Vector3,
    count_x: Int,
    count_y: Int,
    count_z: Int,
) -> Bool:
    """Return True if a grid lights a surface: three.js's
    `isInsideLightProbeGrid`.

    The surface is moved half a probe spacing along its normal first, on
    each axis with more than one probe. Both backends call it.

    Args:
        position: Where the surface is, in world space.
        normal: Its unit normal, in world space.
        low: The box's lowest corner.
        high: The box's highest corner.
        count_x: How many probes along x. At least one.
        count_y: How many probes along y. At least one.
        count_z: How many probes along z. At least one.

    Returns:
        Whether the moved point is in the box, a hundredth of a cell more
        to each side.
    """
    return (
        _axis_holds(position.x, normal.x, low.x, high.x, count_x)
        and _axis_holds(position.y, normal.y, low.y, high.y, count_y)
        and _axis_holds(position.z, normal.z, low.z, high.z, count_z)
    )


def _default_probes(size: Length) raises -> Int:
    """Return three.js's default count, after checking the conversion."""
    var meters = size.to(METER)
    require_positive_finite(
        Float64(meters), "A light probe grid's size must be positive lengths"
    )
    var rounded = floor(Float64(meters) + 0.5)
    if rounded >= Float64(MAX_GRID_AXIS):
        raise Error("A light probe grid axis exceeds the exact device count")
    return max(1, Int(rounded))


def require_probe_product(left: Int, right: Int) raises:
    """Refuse a light-probe count that overflows the lookup.

    Nothing. The call returns when the product fits.

    Args:
        left: The count already formed.
        right: The next axis.

    Raises:
        Error: If `left` is greater than the probe limit divided by `right`.
    """
    if left > MAX_GRID_PROBES // right:
        raise Error("A light probe grid has too many probes")


def _probe_count(x: Int, y: Int, z: Int) raises -> Int:
    """Return a count that fits the shared host/device lookup indices."""
    if x < 1 or y < 1 or z < 1:
        raise Error("A light probe grid needs one probe or more a side")
    if x > MAX_GRID_AXIS or y > MAX_GRID_AXIS or z > MAX_GRID_AXIS:
        raise Error("A light probe grid axis exceeds the exact device count")
    require_probe_product(x, y)
    var xy = x * y
    require_probe_product(xy, z)
    return xy * z


struct LightProbeGrid(Copyable, Movable):
    """A box of light probes on a regular grid, three.js's
    `LightProbeGrid`.

    An empty grid, `LightProbeGrid.none()`, holds no probe and lights
    nothing.
    """

    # The box's size, three.js's `width`, `height` and `depth`.
    var width: Length
    var height: Length
    var depth: Length
    # How many probes along each axis, three.js's `resolution`.
    var resolution_x: Int
    var resolution_y: Int
    var resolution_z: Int
    # The box's middle, three.js's `position`.
    var position: Vector3
    # What the irradiance is multiplied by, three.js's `intensity`.
    var intensity: Float32
    # Which grid lights a surface where boxes overlap: the highest,
    # three.js's `priority`. On a tie, the last grid.
    var priority: Float32
    # One probe per point, x fastest, then y, then z, three.js's texture
    # order. Darkness until the grid is baked.
    var probes: List[SphericalHarmonics3]

    def __init__(
        out self,
        width: Length = Length(1.0, METER),
        height: Length = Length(1.0, METER),
        depth: Length = Length(1.0, METER),
        width_probes: Int = AUTO_PROBES,
        height_probes: Int = AUTO_PROBES,
        depth_probes: Int = AUTO_PROBES,
        position: Vector3 = Vector3(0, 0, 0),
    ) raises:
        """Create a grid of dark probes, three.js's `new LightProbeGrid(
        width, height, depth, widthProbes, heightProbes, depthProbes )`.

        Args:
            width: The box's size along x.
            height: The box's size along y.
            depth: The box's size along z.
            width_probes: How many probes along x, or `AUTO_PROBES` for
                three.js's default, `max( 1, round( width ) )`.
            height_probes: How many probes along y, or `AUTO_PROBES`.
            depth_probes: How many probes along z, or `AUTO_PROBES`.
            position: The box's middle.

        Raises:
            Error: If `validate` refuses the grid.
        """
        self.width = width
        self.height = height
        self.depth = depth
        self.resolution_x = width_probes
        self.resolution_y = height_probes
        self.resolution_z = depth_probes
        if width_probes == AUTO_PROBES:
            self.resolution_x = _default_probes(width)
        if height_probes == AUTO_PROBES:
            self.resolution_y = _default_probes(height)
        if depth_probes == AUTO_PROBES:
            self.resolution_z = _default_probes(depth)
        self.position = position
        self.intensity = 1
        self.priority = 0
        self.probes = List[SphericalHarmonics3]()
        var amount = self._validate_settings()
        for _ in range(amount):  # pragma: no branch
            self.probes.append(SphericalHarmonics3())

    @staticmethod
    def none() -> LightProbeGrid:
        """Return an empty grid, which lights nothing: three.js's grid with
        no baked `texture`.

        Returns:
            The grid.
        """
        return LightProbeGrid(empty=True)

    def __init__(out self, *, copy: Self):
        """Copy another grid, its probes included.

        Args:
            copy: The grid to copy.
        """
        self.width = copy.width
        self.height = copy.height
        self.depth = copy.depth
        self.resolution_x = copy.resolution_x
        self.resolution_y = copy.resolution_y
        self.resolution_z = copy.resolution_z
        self.position = copy.position
        self.intensity = copy.intensity
        self.priority = copy.priority
        self.probes = copy.probes.copy()

    def __init__(out self, *, empty: Bool):
        """Create a grid with no probe.

        Args:
            empty: Ignored; it names this form.
        """
        self.width = Length(1.0, METER)
        self.height = Length(1.0, METER)
        self.depth = Length(1.0, METER)
        self.resolution_x = 0
        self.resolution_y = 0
        self.resolution_z = 0
        self.position = Vector3(0, 0, 0)
        self.intensity = 1
        self.priority = 0
        self.probes = List[SphericalHarmonics3]()

    def validate(self) raises:
        """Refuse a grid that cannot be looked up safely.

        Raises:
            Error: If a setting is invalid, the probe counts cannot be
                represented on both backends, the storage does not match
                the counts, or a probe's coefficients are not finite
                before or after intensity scaling.
        """
        var amount = self._validate_settings()
        if len(self.probes) != amount:
            raise Error(
                "A light probe grid needs one stored probe per grid point"
            )
        # `_probe_count` requires positive axes; storage matches above.
        for index in range(len(self.probes)):  # pragma: no branch
            require_finite_group(
                self.probes[index].is_finite(),
                "A light probe grid's coefficients must be finite",
            )
            var scaled = self.probes[index]
            scaled.scale(self.intensity)
            require_finite_group(
                scaled.is_finite(),
                "A light probe grid's scaled coefficients must be finite",
            )

    def _validate_settings(self) raises -> Int:
        """Check settings before allocation or before adopting stored probes."""
        var amount = _probe_count(
            self.resolution_x, self.resolution_y, self.resolution_z
        )
        var width = self.width.to(METER)
        var height = self.height.to(METER)
        var depth = self.depth.to(METER)
        if not (
            isfinite(width)
            and isfinite(height)
            and isfinite(depth)
            and width > 0
            and height > 0
            and depth > 0
        ):
            raise Error("A light probe grid's size must be positive lengths")
        require_finite_group(
            self.position.is_finite(),
            "A light probe grid's position must be finite",
        )
        require_non_negative_finite(
            Float64(self.intensity),
            "A light probe grid's intensity must be finite and not negative",
        )
        require_finite(
            Float64(self.priority),
            "A light probe grid's priority must be finite",
        )
        return amount

    def count(self) -> Int:
        """Return how many probes the grid holds.

        Returns:
            The product of the three counts. Zero for an empty grid.
        """
        return self.resolution_x * self.resolution_y * self.resolution_z

    def is_empty(self) -> Bool:
        """Return True if the grid holds no probe.

        Returns:
            Whether it lights nothing.
        """
        return len(self.probes) == 0

    def low(self) -> Vector3:
        """Return the box's lowest corner, three.js's `boundingBox.min`.

        Returns:
            `position` less half the size.
        """
        return Vector3(
            self.position.x - self.width.to(METER) / 2,
            self.position.y - self.height.to(METER) / 2,
            self.position.z - self.depth.to(METER) / 2,
        )

    def high(self) -> Vector3:
        """Return the box's highest corner, three.js's `boundingBox.max`.

        Returns:
            `position` plus half the size.
        """
        return Vector3(
            self.position.x + self.width.to(METER) / 2,
            self.position.y + self.height.to(METER) / 2,
            self.position.z + self.depth.to(METER) / 2,
        )

    def index(self, x: Int, y: Int, z: Int) raises -> Int:
        """Return a probe's place in `probes`: three.js's texture order.

        Args:
            x: Its step along x.
            y: Its step along y.
            z: Its step along z.

        Returns:
            The place, x fastest.

        Raises:
            Error: If a step is outside the grid.
        """
        if (
            x < 0
            or y < 0
            or z < 0
            or x >= self.resolution_x
            or y >= self.resolution_y
            or z >= self.resolution_z
        ):
            raise Error("A light probe grid has no probe there")
        return x + self.resolution_x * (y + self.resolution_y * z)

    def get_probe_position(self, x: Int, y: Int, z: Int) raises -> Vector3:
        """Return where a probe stands, three.js's `getProbePosition`.

        Each probe stands in the middle of its cell, so the outermost
        ones are half a cell inside the box.

        Args:
            x: Its step along x.
            y: Its step along y.
            z: Its step along z.

        Returns:
            Its world position.

        Raises:
            Error: If a step is outside the grid.
        """
        _ = self.index(x, y, z)
        return Vector3(
            _along(self.position.x, self.width.to(METER), x, self.resolution_x),
            _along(
                self.position.y, self.height.to(METER), y, self.resolution_y
            ),
            _along(self.position.z, self.depth.to(METER), z, self.resolution_z),
        )

    def position_of(self, index: Int) raises -> Vector3:
        """Return where the probe at a place in `probes` stands.

        Args:
            index: The probe's place.

        Returns:
            Its world position.

        Raises:
            Error: If the index is outside the grid.
        """
        require_index_in_count(
            index, self.count(), "A light probe grid has no probe there"
        )
        var x = index % self.resolution_x
        var y = (index // self.resolution_x) % self.resolution_y
        var z = index // (self.resolution_x * self.resolution_y)
        return self.get_probe_position(x, y, z)

    def bake_order(self, step: Int) raises -> Int:
        """Return which probe a step of a bake measures: along x, then z,
        then y, three.js's order.

        Args:
            step: The step.

        Returns:
            The probe's place in `probes`.

        Raises:
            Error: If the step is outside the grid.
        """
        require_index_in_count(
            step, self.count(), "A light probe grid has no probe there"
        )
        return self.index(
            step % self.resolution_x,
            step // (self.resolution_x * self.resolution_z),
            (step // self.resolution_x) % self.resolution_z,
        )

    def taps(self, position: Vector3, normal: Vector3) -> GridTaps:
        """Return the eight probes a surface blends and their weights.

        Args:
            position: Where the surface is, in world space.
            normal: Its unit normal, in world space.

        Returns:
            What `grid_taps` gives for this grid.
        """
        return grid_taps(
            position,
            normal,
            self.low(),
            self.high(),
            self.resolution_x,
            self.resolution_y,
            self.resolution_z,
        )

    def holds(self, position: Vector3, normal: Vector3) -> Bool:
        """Return True if the grid lights a surface.

        Args:
            position: Where the surface is, in world space.
            normal: Its unit normal, in world space.

        Returns:
            What `grid_holds` gives for this grid.
        """
        return grid_holds(
            position,
            normal,
            self.low(),
            self.high(),
            self.resolution_x,
            self.resolution_y,
            self.resolution_z,
        )

    def sh_at(self, position: Vector3, normal: Vector3) -> SphericalHarmonics3:
        """Return the probes' blend at a surface, before `intensity`.

        Each lane is summed over the eight corners in their order, as
        the kernel sums it.

        Args:
            position: Where the surface is, in world space.
            normal: Its unit normal, in world space.

        Returns:
            The coefficients. Darkness for an empty grid.
        """
        var blend = SphericalHarmonics3()
        if self.is_empty():
            return blend
        var taps = self.taps(position, normal)
        for lane in range(SH_COUNT * 3):  # pragma: no branch
            var total = Float32(0)
            for corner in range(8):  # pragma: no branch
                total = (
                    total
                    + self.probes[Int(taps.probes[corner])].lanes[lane]
                    * taps.weights[corner]
                )
            blend.lanes[lane] = total
        return blend

    def irradiance_at(self, position: Vector3, normal: Vector3) -> Vector3:
        """Return the irradiance the grid gives a surface: three.js's
        `LightProbeGridNode`, what `Lighting.ambient_at` adds.

        The blend's irradiance at the normal, held at zero or above,
        times `intensity`. A surface that the grid does not hold takes
        nothing.

        Args:
            position: Where the surface is, in world space.
            normal: Its unit normal, in world space.

        Returns:
            The irradiance, red, green and blue, before the division by
            pi.
        """
        if self.is_empty() or not self.holds(position, normal):
            return Vector3(0, 0, 0)
        var blend = self.sh_at(position, normal)
        blend.scale(self.intensity)
        var lift = blend.get_irradiance_at(normal)
        return Vector3(
            max(lift.x, Float32(0)),
            max(lift.y, Float32(0)),
            max(lift.z, Float32(0)),
        )

    def scaled(self) -> LightProbeGrid:
        """Return a copy with `intensity` multiplied into every probe and
        an intensity of one, as `Lighting` holds it and the kernel reads
        it.

        The intensity is not negative, so it can be multiplied in before
        the irradiance is held at zero, where three.js multiplies after.

        Returns:
            The copy.
        """
        var out = LightProbeGrid(copy=self)
        for index in range(len(out.probes)):
            out.probes[index].scale(self.intensity)
        out.intensity = 1
        return out^

    def flatten(self, followed: Bool = False) -> List[Float32]:
        """Return the grid as the kernel reads it: the low corner, the
        high corner, the three counts, one if another grid follows, and
        then the 27 lanes of each probe in order.

        Args:
            followed: Whether another grid follows this one.

        Returns:
            `GRID_HEADER + 27 * count` floats, or none for an empty grid.
        """
        var flat = List[Float32]()
        if self.is_empty():
            return flat^
        var low = self.low()
        var high = self.high()
        append_vector3(flat, low)
        append_vector3(flat, high)
        flat.append(Float32(self.resolution_x))
        flat.append(Float32(self.resolution_y))
        flat.append(Float32(self.resolution_z))
        flat.append(Float32(1) if followed else Float32(0))
        # Not empty, as checked above.
        for index in range(len(self.probes)):  # pragma: no branch
            for lane in range(SH_COUNT * 3):  # pragma: no branch
                flat.append(self.probes[index].lanes[lane])
        return flat^


# How many floats come before the probes in `LightProbeGrid.flatten`.
comptime GRID_HEADER = 10


def ordered_grids(
    grids: List[LightProbeGrid],
) raises -> List[LightProbeGrid]:
    """Return the grids that light a frame, the winner of an overlap first.

    Args:
        grids: The grids, in the order they were added. An empty grid is
            left out.

    Returns:
        A copy of each grid with its intensity multiplied in: the highest
        `priority` first, and on a tie the last grid first.

    Raises:
        Error: If `LightProbeGrid.validate` refuses a grid.
    """
    var out = List[LightProbeGrid]()
    for index in range(len(grids)):
        if grids[index].is_empty():
            continue
        grids[index].validate()
        var place = 0
        for other in range(len(out)):
            if out[other].priority > grids[index].priority:
                place = other + 1
        out.insert(place, grids[index].scaled())
    return out^


def _along(middle: Float32, size: Float32, step: Int, count: Int) -> Float32:
    """Return where probe `step` of `count` stands along a side of `size`
    around `middle`, three.js's `getProbePosition` for one axis."""
    return middle - size / 2 + (Float32(step) + 0.5) * size / Float32(count)
