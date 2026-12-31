# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Bakes the light of a voxel volume into a light map: three.js r187's
`examples/jsm/lighting/vxgi/VXGIIrradiance.js`.

`VxgiIrradiance` is an `IrradianceSource` for `renderers.light_mapper`. It
traces cones through a `VXGIVolume`, as the VXGI pass does for a pixel.

```mojo
var volume = VXGIVolume()
volume.update(scene, assets)
var source = VxgiIrradiance(volume^)
mapper.update(scene, assets, source, samples=64)
```

three.js r188 removed `vxgiIrradiance`, because `RayTracedRadiosity` bakes
the same light with less noise. It stays here, because the volume can be the
one that the live scene uses.
"""

from core.ordinal import require_positive
from lights.vxgi_cone_tracer import (
    cosine_direction,
    floats_of,
    fract,
    interleaved_gradient_noise,
    r1_sequence,
    tangent_frame,
    trace_cone,
)
from lights.vxgi_volume import CONE_STEPS, ORIGIN_OFFSET, VXGIVolume
from math.vector3 import Vector3
from renderers.light_mapper import BakePoint, IrradianceSource
from std.math import pi


# The tangent of half of a cone's 40 degrees: `tan(pi / 9)`.
comptime CONE_TAN = Float32(0.36397023426620234)
# How far the noise moves for each sample, and to its second number.
comptime NOISE_STEP = Float32(5.588238)
comptime NOISE_ROWS = Float32(3.14159)


struct VxgiIrradiance(IrradianceSource, Movable):
    """The light of a volume on a surface. See the module docstring."""

    # The volume. Call its `update` when the scene changes.
    var volume: VXGIVolume
    # How many cones a sample traces.
    var cones: Int

    def __init__(out self, var volume: VXGIVolume, cones: Int = 8) raises:
        """Take a volume that is up to date.

        Args:
            volume: The volume, after its `update`.
            cones: How many cones a sample traces: three.js's `coneCount`.

        Raises:
            Error: If the volume was not updated, or there is no cone.
        """
        require_positive(cones, "A volume's light needs a cone")
        if len(volume.radiance) == 0:
            raise Error("A volume needs an update before it gives light")
        self.volume = volume^
        self.cones = cones

    def begin_sample(mut self):
        """Do nothing: a point names its sample."""
        pass

    def irradiance(self, point: BakePoint) raises -> Vector3:
        """Return the light that falls on a point, with every bounce that the
        volume holds.

        Args:
            point: The point. Its texel and its sample turn the cones.

        Returns:
            The irradiance. Black for a point with no normal.

        Raises:
            Error: Never. The trait lets a source raise.
        """
        if point.normal.length() == 0:
            return Vector3(0, 0, 0)
        var shift = Float32(point.sample) * NOISE_STEP
        var x = Float32(point.column) + 0.5 + shift
        var y = Float32(point.row) + 0.5 + shift
        var elevation = interleaved_gradient_noise(
            x + NOISE_STEP, y + NOISE_ROWS
        )
        var rotation = interleaved_gradient_noise(x, y)
        var frame = tangent_frame(point.normal)
        var origin = point.position + point.normal * (
            self.volume.grid.voxel_size * ORIGIN_OFFSET
        )
        var light = Vector3(0, 0, 0)
        for cone in range(self.cones):  # pragma: no branch
            var direction = cosine_direction(
                frame[0],
                frame[1],
                point.normal,
                (Float32(cone) + elevation) / Float32(self.cones),
                fract(r1_sequence(cone) + rotation),
            )
            var seen = trace_cone(
                self.volume.grid,
                floats_of(self.volume.opacity),
                floats_of(self.volume.radiance),
                True,
                origin,
                direction,
                CONE_TAN,
                self.volume.trace_distance(),
                0,
                False,
                CONE_STEPS,
            )
            light = light + Vector3(seen.red, seen.green, seen.blue)
        return light * (Float32(pi) / Float32(self.cones))
