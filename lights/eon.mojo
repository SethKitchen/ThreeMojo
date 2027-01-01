# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Rough diffuse reflection: the energy-preserving Oren-Nayar lobe three.js
gives a `PHYSICAL` surface with a `diffuseRoughness`, from three.js
`src/renderers/shaders/ShaderChunk/lights_physical_pars_fragment.glsl.js`.

Portsmouth, Kutz and Hill 2025, "EON: A Practical Energy-Preserving Rough
Diffuse BRDF" (https://jcgt.org/published/0014/01/06/). A Lambert surface
looks darker at its rim than clay or the moon does. This lobe sends more
light back toward the source at a grazing angle, and adds a second term
for the light that bounces between the grains, so a white surface still
sends back all the light that arrives.

`eon_brdf` drops one factor of pi, for the reason
`lights.lighting.blinn_phong` drops it: the lit sum is scaled by
`Lighting.scale` once, at the end. Both rasterizers call these functions.
"""

from math.vector3 import Vector3
from math.utils import saturate
from std.math import max, pi

# Below this roughness the lobe is Lambert's: three.js's `EON_EPSILON`.
comptime EON_EPSILON = Float32(1e-7)
# Fujii's coefficient of the roughness in the lobe's scale, `1/2 - 2/(3 pi)`.
comptime _FON_SCALE = Float32(0.5 - 2.0 / (3.0 * pi))
# The same in the hemispherical average, `2/3 - 28/(15 pi)`.
comptime _FON_MEAN = Float32(2.0 / 3.0 - 28.0 / (15.0 * pi))


def fon_albedo(mu: Float32, roughness: Float32, scale: Float32) -> Float32:
    """Return how much of the light from one direction the single bounce
    sends back: three.js's `FON_DirectionalAlbedo`, a fitted polynomial.

    Args:
        mu: The cosine between the normal and the direction.
        roughness: The diffuse roughness, from zero to one.
        scale: The lobe's scale, `1 / (1 + 0.2878 * roughness)`.

    Returns:
        The fraction, for a white surface.
    """
    var complement = 1 - mu
    var rise = complement * (
        Float32(0.0571085289)
        + complement
        * (
            Float32(0.491881867)
            + complement
            * (Float32(-0.332181442) + complement * Float32(0.0714429953))
        )
    )
    return scale * (1 + roughness * rise)


def _scattered_again(rho: Vector3, average: Float32) -> Vector3:
    """Return the color light takes on by bouncing between grains: three.js's
    `rhoMultiScatter`."""
    return Vector3(
        rho.x * rho.x * average / max(EON_EPSILON, 1 - rho.x * (1 - average)),
        rho.y * rho.y * average / max(EON_EPSILON, 1 - rho.y * (1 - average)),
        rho.z * rho.z * average / max(EON_EPSILON, 1 - rho.z * (1 - average)),
    )


def _saturated(color: Vector3) -> Vector3:
    """Return a color with each channel held from zero to one."""
    return Vector3(saturate(color.x), saturate(color.y), saturate(color.z))


def eon_brdf(
    toward_light: Vector3,
    toward_eye: Vector3,
    normal: Vector3,
    color: Vector3,
    roughness: Float32,
) -> Vector3:
    """Return the fraction of light a rough diffuse surface sends from one
    direction toward another: three.js's `BRDF_EON`, without its reciprocal
    pi.

    Args:
        toward_light: Unit vector from the surface toward the light.
        toward_eye: Unit vector from the surface toward the camera.
        normal: The surface's unit normal.
        color: The surface's color, linear; held from zero to one.
        roughness: The diffuse roughness, from zero to one. Zero is
            Lambert's cosine lobe, the color itself.

    Returns:
        The reflected fraction per channel.
    """
    var rho = _saturated(color)
    if roughness <= EON_EPSILON:
        return rho
    var dot_nl = saturate(normal.dot(toward_light))
    var dot_nv = saturate(normal.dot(toward_eye))
    var s = toward_light.dot(toward_eye) - dot_nl * dot_nv
    if s > 0:
        s = s / max(max(dot_nl, dot_nv), EON_EPSILON)
    var scale = 1 / (1 + _FON_SCALE * roughness)
    var single = scale * (1 + roughness * s)
    var average = scale * (1 + _FON_MEAN * roughness)
    var again = _scattered_again(rho, average)
    var share = (
        max(EON_EPSILON, 1 - fon_albedo(dot_nv, roughness, scale))
        * max(EON_EPSILON, 1 - fon_albedo(dot_nl, roughness, scale))
        / max(EON_EPSILON, 1 - average)
    )
    return rho * single + again * share


def eon_albedo(color: Vector3, roughness: Float32, dot_nv: Float32) -> Vector3:
    """Return how much light from every side a rough diffuse surface sends
    toward the eye: three.js's `EON_DirectionalAlbedo`.

    Args:
        color: The surface's color, linear; held from zero to one.
        roughness: The diffuse roughness, from zero to one.
        dot_nv: The cosine between the normal and the eye, from zero to one.

    Returns:
        The fraction per channel. It replaces the color of a Lambert
        surface.
    """
    var rho = _saturated(color)
    if roughness <= EON_EPSILON:
        return rho
    var scale = 1 / (1 + _FON_SCALE * roughness)
    var sent = fon_albedo(dot_nv, roughness, scale)
    var average = scale * (1 + _FON_MEAN * roughness)
    return rho * sent + _scattered_again(rho, average) * (1 - sent)
