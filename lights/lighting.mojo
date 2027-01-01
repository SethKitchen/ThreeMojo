# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""A scene's lights resolved to world space, ready to evaluate per fragment.

Separate from `lights.light` so the import graph stays acyclic: `core.scene`
holds `Light` values, and this holds a `Scene`. Putting both in one module
would make the two import each other.

`falloff` lives here rather than beside either rasterizer because both call
it -- one on the host, one inside the kernel -- and the parity tests hold the
two to the same numbers. It is the one piece of shading arithmetic a point
light adds. A spot light adds one more, the rim of its cone, and that is
`math.smoothstep`, shared the same way. `blinn_phong` is the third, and
belongs to a `PHONG` material rather than to a light.

**On three.js's reciprocal pi.** three.js divides every diffuse term by
pi, `BRDF_Lambert`, direct and indirect alike, and its specular lobe too,
`D_BlinnPhong`. A white surface square on to a white light of intensity one
therefore reflects `1 / pi` of it, about 0.318, and a light meant to read
as full white is given an intensity of about three -- which is what
three.js's own examples do since its lights became physically correct. The
same holds here: `Lighting(scene)` carries the factor as `scale`, applied
once to each sum, so that emissive, basic and matcap surfaces -- which
three.js does not divide -- stand in the same ratio to lit ones as there.
`Lighting.uniform` carries a scale of one instead: it is the identity for
the multiply a fragment does, and a scale would make it something else.
`blinn_phong` itself drops its factor of pi and `specular_at` applies the
scale, so the highlight and the diffuse term move together.

## Numerical range correction

Finite norm-dependent directions and lengths use scale-safe arithmetic.
Extreme finite results can differ from direct three.js r180 arithmetic.
See `docs/wiki/Norm-consumers.md` for the changed operations, retained
limits, and explicit zero and nonfinite rules.
"""

from core.ordinal import require_index_in_count
from math.norm import _ordinary_squared
from core.layers import Layers
from core.object3d import NO_PARENT
from core.scene import Scene
from lights.fresnel import schlick_weight
from lights.ggx import ggx_base, ggx_smith_root
from lights.physical_layers import (
    PhysicalLayers,
    anisotropic_ggx,
    bent_normal,
    charlie_sheen,
    ibl_sheen,
    sheen_scaling,
)
from lights.light_slot import index_of_light
from lights.shadow import (
    ShadowCascade,
    ShadowMap,
    ShadowShape,
    SpotLightMap,
    Unshaped,
    NODE_BLEND,
    SUN_BLEND,
    cascade_reach,
    csm_node_reach,
    sun_reach,
    shadow_strength,
    require_shadow_type,
    view_depth,
)
from lights.aim import light_target_position
from lights.light import (
    AMBIENT,
    DIRECTIONAL,
    HEMISPHERE,
    LIGHT_PROBE,
    POINT,
    RECT_AREA,
    SPOT,
    ALL_LIGHTS,
    Light,
    LightMask,
    require_shadow_light,
)
from lights.light_probe_grid import LightProbeGrid, ordered_grids
from lights.dfg import environment_brdf
from lights.eon import eon_albedo, eon_brdf
from lights.ltc import (
    LtcTables,
    ltc_evaluate_volume,
    ltc_lookup,
    ltc_uv,
    rect_area_light,
)
from lights.spot_profile import SpotProfile, needs_profile
from math.smoothstep import smoothstep
from math.utils import clamp, mix_delta, saturate
from math.spherical_harmonics3 import SphericalHarmonics3
from math.vector2 import Vector2
from math.cross import cross_vectors
from math.vector3 import Vector3, mix_delta3
from render.color_math import rgb_channels
from render.cube_texture import (
    reflected,
    rough_reflection,
    rough_retro_reflection,
)
from render.derivatives import SurfaceSteps, fwidth
from render.framebuffer import Color, FloatColor
from std.math import cos, exp2, log2, max, min, pi, sqrt
from units.si import METER

# What every lit sum is multiplied by: three.js's `RECIPROCAL_PI`, the
# factor in `BRDF_Lambert` and `D_BlinnPhong`. See the module docstring.
comptime RECIPROCAL_PI = Float32(1) / Float32(pi)

# No light from another pass: it covers nothing and adds nothing.
comptime NO_GIVEN_LIGHT = FloatColor(0, 0, 0, 0)

# Distance to the power of decay is never taken below this, so a surface
# touching the bulb is very bright rather than infinitely so. three.js's
# number.
comptime FALLOFF_FLOOR = Float32(0.01)


def falloff(distance: Float32, decay: Float32, cutoff: Float32) -> Float32:
    """Return how much of a point light's light survives `distance`.

    three.js's `getDistanceAttenuation`: one over distance to the power of
    `decay`, floored so a surface on top of the bulb is bright rather than
    infinite, and if there is a cutoff, multiplied by a smooth step that
    reaches zero exactly at it.

    Written as `exp2(decay * log2(distance))` rather than a power function so
    the kernel and the host compute it the same way from two intrinsics both
    already have. A `decay` of zero makes the power one, as `pow` gives for
    every distance, zero included: the logarithm of zero is minus infinity,
    and zero times it is not a number.

    Args:
        distance: How far the surface is from the light; zero or more.
        decay: The power of distance to divide by.
        cutoff: Where the light stops, or zero for never.

    Returns:
        The factor to multiply the light's radiance by.
    """
    var power = Float32(1)
    if decay != 0:
        power = exp2(decay * log2(distance))
    var attenuation = Float32(1) / max(power, FALLOFF_FLOOR)
    if cutoff > 0:
        var ratio = distance / cutoff
        var quartic = ratio * ratio * ratio * ratio
        var edge = clamp(1 - quartic, 0, 1)
        attenuation *= edge * edge
    return attenuation


# What `Lighting.toward_eye` holds when a camera's rays converge on a
# point, which is a perspective camera: there is no single direction toward
# it, so each fragment works its own out from `Lighting.eye`. A zero vector,
# the same idiom as `NO_PARENT` and `NO_TEXTURE`.
comptime PERSPECTIVE_VIEW = Vector3(0, 0, 0)


def view_direction(direction: Vector3, up: Vector3, back: Vector3) -> Vector3:
    """Return a world-space direction as the camera sees it, in view space.

    The view rotation, from the camera's own axes in world space: its
    up and its back are `Lighting.up` and `Lighting.back`, and its right
    is up crossed with back. A direction's view coordinates are its dots
    with the three, which is the rotation three.js's `normalMatrix` holds
    for a rigid view. Both rasterizers call this for a render target's
    normal attachment, so the two turn a normal by the same arithmetic.

    Args:
        direction: The direction, in world space.
        up: The camera's +y axis, in world space, unit length.
        back: The camera's +z axis, in world space, unit length.

    Returns:
        The direction in view space, as long as it was.
    """
    var right = cross_vectors(up, back)
    return Vector3(direction.dot(right), direction.dot(up), direction.dot(back))


def light_vector(
    target: Vector3, origin: Vector3
) -> Tuple[Vector3, Float32, Float32]:
    """Return a light offset, its distance, and its directional divisor.

    Ordinary offsets keep dot-then-divide rounding on both backends. At
    range limits the offset is already a unit direction and its divisor
    is one. Its physical distance remains separate for attenuation.

    Args:
        target: The light or eye position.
        origin: The surface position.

    Returns:
        The offset, physical distance, and divisor for directional dots.
        Coincident points have zero distance. Nonfinite inputs retain
        their direct IEEE result.
    """
    var offset = target - origin
    var distance = offset.length()
    if _ordinary_squared(offset.dot(offset)):
        return offset, distance, distance
    if not (target.is_finite() and origin.is_finite()):
        return offset, distance, distance
    if not offset.is_finite():
        # A finite Float32 subtraction can overflow. Halve BEFORE subtracting;
        # the true distance is already known to be unrepresentable.
        offset = target * Float32(0.5) - origin * Float32(0.5)
    offset.normalize()
    return offset, distance, Float32(1)


def light_cosines(
    normal: Vector3,
    toward: Vector3,
    coat_normal: Vector3,
    clearcoat: Float32,
    direction_length: Float32,
) -> Tuple[Float32, Float32]:
    """Return the diffuse and clear-coat cosines of one light.

    Each cosine is the dot with `toward`, divided by `direction_length`,
    and held at zero from below. A clear coat of zero gives a coat cosine
    of zero. A directional light passes a length of one, which leaves the
    dot unchanged.

    Args:
        normal: The surface normal.
        toward: The vector toward the light, before it is normalized.
        coat_normal: The clear-coat normal.
        clearcoat: How much clear coat there is. Zero skips the coat dot.
        direction_length: The length of `toward`. One for a directional
            light.

    Returns:
        The diffuse cosine, then the coat cosine.

    """
    var lambert = max(Float32(0), normal.dot(toward) / direction_length)
    var coat_lambert = Float32(0)
    if clearcoat > 0:
        coat_lambert = max(
            Float32(0), coat_normal.dot(toward) / direction_length
        )
    return lambert, coat_lambert


def toward_eye_at(
    eye: Vector3, parallel: Vector3, position: Vector3
) -> Vector3:
    """Return the unit direction from a surface toward the camera:
    three.js's `geometryViewDir`.

    **The two projections answer differently, and that is the point.** A
    perspective camera's rays converge on `eye`, so the direction depends on
    where the surface stands. An orthographic camera's rays run parallel, so
    one direction serves every fragment and `eye` says nothing about it --
    moving such a camera along its own axis changes no highlight at all.
    three.js draws the same distinction in `lights_fragment_begin`, where
    `geometryViewDir` is `vec3(0, 0, 1)` under an orthographic projection
    and the normalized view position otherwise.

    Shared by both rasterizers, as `falloff` is, so that neither can see a
    surface from somewhere the other does not.

    Args:
        eye: Where the camera is, in world space. Read only when the rays
            converge.
        parallel: The one direction toward the camera, already a unit
            vector, or `PERSPECTIVE_VIEW` when the rays converge.
        position: Where the surface is, in world space.

    Returns:
        The unit direction toward the camera, or a zero vector when the
        surface sits exactly at a converging camera and there is none.
    """
    if parallel.length() != 0:
        return parallel
    var ray = light_vector(eye, position)
    var toward = ray[0]
    if ray[1] == 0:
        return Vector3(0, 0, 0)
    toward.normalize()
    return toward^


# Where three.js's fallback toon ramp steps, and how lit its low tone is:
# `mix(vec3(0.7), vec3(1.0), smoothstep(0.7 - fw, 0.7 + fw, coord))` in
# three.js's `lights_toon_pars_fragment`. The two numbers are the same 0.7
# by coincidence of three.js's choice, so they are named apart.
comptime TOON_EDGE = Float32(0.7)
comptime TOON_SHADE = Float32(0.7)


def toon_coord(dot_nl: Float32) -> Float32:
    """Return where a cosine falls on a toon ramp, three.js's `coord`.

    **A toon surface never fades to black.** three.js reads its ramp at
    `dot(N, L) * 0.5 + 0.5`, so a surface turned fully away from a lamp
    reads the ramp's left end rather than zero. A Lambert term clamps the
    cosine at zero and a toon ramp does not, which is why a toon surface
    keeps a flat shaded tone where a Lambert one goes dark.

    Shared by both rasterizers, as `falloff` is, so that neither can read a
    ramp somewhere the other does not.

    Args:
        dot_nl: The cosine between the surface normal and the direction
            toward the light, from minus one to one.

    Returns:
        Where to read the ramp, from zero to one.
    """
    return dot_nl * 0.5 + 0.5


def toon_step(coord: Float32) -> Float32:
    """Return three.js's fallback ramp at `coord` with a hard edge: two
    tones, one edge.

    This is the ramp where the coordinate has no width on the screen.
    `toon_edge` is the ramp with three.js's antialiased edge, and it
    returns this step for a width of zero.

    Args:
        coord: Where on the ramp to read, from `toon_coord`.

    Returns:
        `TOON_SHADE` below the edge, one at or above it.
    """
    if coord < TOON_EDGE:
        return TOON_SHADE
    return 1.0


def toon_edge(coord: Float32, half_width: Float32) -> Float32:
    """Return three.js's fallback ramp at `coord`, its edge antialiased.

    three.js's `getGradientIrradiance` with no gradient map:
    `mix(0.7, 1.0, smoothstep(0.7 - fw, 0.7 + fw, coord))`, where `fw` is
    `fwidth(coord) * 0.5`. The edge is as wide as the coordinate changes
    across one pixel, so it covers about one pixel on the image.

    Shared by both rasterizers, as `toon_step` is.

    Args:
        coord: Where on the ramp to read, from `toon_coord`.
        half_width: Half of `fwidth` of the coordinate, from
            `toon_width_along` or `toon_width_toward`. A width that is
            not above zero gives the hard edge of `toon_step`.

    Returns:
        How lit the surface looks, from `TOON_SHADE` to one.
    """
    if not (half_width > 0):
        return toon_step(coord)
    return mix_delta(
        TOON_SHADE,
        Float32(1),
        smoothstep(TOON_EDGE - half_width, TOON_EDGE + half_width, coord),
    )


def toon_width_along(steps: SurfaceSteps, direction: Vector3) -> Float32:
    """Return half of `fwidth` of a toon coordinate, for a light that has
    one direction everywhere: three.js's `fwidth(coord) * 0.5`.

    The coordinate is computed at the fragment's pixel, at the pixel to
    its right and at the pixel above it, each from the plane's own normal
    there.

    Args:
        steps: The surface at the three pixels.
        direction: The unit direction toward the light.

    Returns:
        The half width, or zero when `steps` holds nothing.
    """
    if not steps.measured:
        return 0
    return (
        fwidth(
            toon_coord(steps.normal.dot(direction)),
            toon_coord(steps.normal_right.dot(direction)),
            toon_coord(steps.normal_up.dot(direction)),
        )
        * 0.5
    )


def _toon_coord_toward(
    normal: Vector3, position: Vector3, light: Vector3, fallback: Float32
) -> Float32:
    """Return the toon coordinate of a surface point lit from a position,
    or `fallback` for a point on the light, which has no direction."""
    var ray = light_vector(light, position)
    if ray[1] == 0:
        return fallback
    return toon_coord(normal.dot(ray[0]) / ray[2])


def toon_width_toward(
    steps: SurfaceSteps, light: Vector3, coord: Float32
) -> Float32:
    """Return half of `fwidth` of a toon coordinate, for a light that has
    a position: three.js's `fwidth(coord) * 0.5`.

    The direction toward the light changes from pixel to pixel, so each of
    the three coordinates is computed from the plane's own position and
    normal at its pixel. A pixel that is on the light has no direction and
    takes the coordinate of the pixel before it.

    Args:
        steps: The surface at the three pixels.
        light: Where the light is, in world space.
        coord: The fragment's own coordinate for this light.

    Returns:
        The half width, or zero when `steps` holds nothing.
    """
    if not steps.measured:
        return 0
    var here = _toon_coord_toward(steps.normal, steps.position, light, coord)
    return (
        fwidth(
            here,
            _toon_coord_toward(
                steps.normal_right, steps.position_right, light, here
            ),
            _toon_coord_toward(steps.normal_up, steps.position_up, light, here),
        )
        * 0.5
    )


def toon_index(coord: Float32, count: Int) -> Int:
    """Return which tone of a ramp of `count` tones `coord` reads.

    Nearest, with both ends clamped: a ramp is a lookup table rather than a
    picture, so it is never filtered and never wrapped. three.js's own
    gradient maps are built `NearestFilter` and `ClampToEdgeWrapping` for
    the same reason.

    Shared by both rasterizers, so that a ramp of three tones cannot step
    at one coordinate on the host and another on the device.

    Args:
        coord: Where on the ramp to read, from `toon_coord`.
        count: How many tones the ramp holds, one or more.

    Returns:
        The tone to read, from zero to `count` minus one.
    """
    var slot = Int(coord * Float32(count))
    if slot < 0:
        return 0
    if slot >= count:
        return count - 1
    return slot


def toon_tone(
    dot_nl: Float32, ramp: List[Float32], half_width: Float32 = 0
) -> Float32:
    """Return how lit a toon surface looks at this cosine.

    The host's spelling of what the kernel does with the same three
    functions. An empty ramp means the material named none, and three.js's
    fallback applies.

    Args:
        dot_nl: The cosine between the surface normal and the direction
            toward the light.
        ramp: The tones of the material's gradient map, left to right, or
            empty for the fallback.
        half_width: Half of `fwidth` of the coordinate, which the
            fallback's edge is antialiased over; see `toon_edge`. Zero,
            the default, keeps the edge hard. A gradient map does not
            read it.

    Returns:
        How lit the surface looks, from zero to one.
    """
    var coord = toon_coord(dot_nl)
    if len(ramp) == 0:
        return toon_edge(coord, half_width)
    return ramp[toon_index(coord, len(ramp))]


# three.js's `G_BlinnPhong_Implicit`: the geometric term of the Blinn-Phong
# BRDF, a constant there and here.
comptime BLINN_PHONG_G = Float32(0.25)
# The roughness a physical surface is never smoother than: three.js r188's
# 0.045, Filament's desktop `MIN_PERCEPTUAL_ROUGHNESS`, below which a GGX
# lobe is narrower than a pixel and sparkles.
comptime ROUGHNESS_FLOOR = Float32(0.045)
# What a dielectric reflects head on, per channel: three.js's `vec3(0.04)`,
# the reflectance of an index of refraction of one and a half.
comptime DIELECTRIC_F0 = Vector3(0.04, 0.04, 0.04)
# What a clear coat reflects head on: the same, three.js's `clearcoatF0`.
comptime CLEARCOAT_F0 = Vector3(0.04, 0.04, 0.04)
# Where the GGX visibility term's denominator is held off zero: three.js's
# `EPSILON`.
comptime GGX_EPSILON = Float32(1e-6)
# The average Fresnel over the hemisphere, one twenty-first, as
# `computeMultiscattering` uses it.
comptime MULTISCATTER_MEAN = Float32(0.047619)


def blinn_phong(
    toward_light: Vector3,
    toward_eye: Vector3,
    normal: Vector3,
    specular: Vector3,
    shininess: Float32,
) -> Vector3:
    """Return the fraction of light arriving from one direction that a
    surface sends toward another: three.js's `BRDF_BlinnPhong`.

    Blinn's half vector rather than Phong's reflection, as three.js uses:
    the highlight is brightest where the normal points half way between the
    light and the eye. Three factors multiply, each three.js's own --
    `F_Schlick` for the Fresnel rise at a grazing angle, the constant
    `G_BlinnPhong_Implicit`, and `D_BlinnPhong` for the lobe -- with one
    factor of pi dropped from the last, for the reason the module docstring
    gives.

    The power is spelled as `exp2` of `log2` rather than a power function,
    so the kernel and the host compute it from two intrinsics both already
    have, as `falloff` is. A surface turned away from the half vector
    reflects nothing and returns early, which also keeps `log2` off zero.

    Args:
        toward_light: Unit vector from the surface toward the light.
        toward_eye: Unit vector from the surface toward the camera.
        normal: The surface's unit normal.
        specular: How much the surface reflects in each channel, linear.
        shininess: How tight the highlight is; must not be negative. Zero
            spreads it over the whole lit side, as three.js allows.

    Returns:
        The reflected fraction per channel. Above one at the center of a
        tight highlight, which is what a highlight is; `RenderTarget.resolve`
        decides what a display can show.
    """
    var half = toward_light + toward_eye
    # Light and eye exactly opposite leave no half direction, and nothing is
    # reflected toward the camera from there.
    if half.length() == 0:
        return Vector3(0, 0, 0)
    half.normalize()
    var facing = normal.dot(half)
    # three.js saturates both dots. Below zero the lobe is zero anyway, and
    # returning here keeps the logarithm off it.
    if facing <= 0:
        return Vector3(0, 0, 0)
    if facing > 1:
        facing = 1
    var grazing = clamp(toward_eye.dot(half), 0, 1)
    # three.js's F_Schlick with an f90 of one: the surface reflects its own
    # color head on and white at a grazing angle.
    var fresnel = f_schlick(specular, 1, grazing)
    # three.js's D_BlinnPhong, without its reciprocal pi.
    var lobe = (shininess * 0.5 + 1) * exp2(shininess * log2(facing))
    var scale = BLINN_PHONG_G * lobe
    return fresnel * scale


def f_schlick(f0: Vector3, f90: Float32, cos_vh: Float32) -> Vector3:
    """Return how much a surface reflects at an angle: three.js's `F_Schlick`.

    A surface reflects `f0` of the light head on and `f90` at a grazing
    angle, and Schlick's approximation rises from the one to the other by
    the fifth power of one minus the cosine. three.js spells that power as
    `exp2` of a quadratic in the cosine, and so does this, so the kernel
    and the host compute it from one intrinsic both already have.

    Args:
        f0: The reflectance head on, per channel, linear.
        f90: The reflectance at a grazing angle, one for every surface but
            a physical one with a specular intensity below one.
        cos_vh: The cosine between the eye and the half vector, from zero
            to one.

    Returns:
        The reflectance per channel.
    """
    var fresnel = schlick_weight(cos_vh)
    var keep = 1 - fresnel
    var rise = f90 * fresnel
    return f0 * keep + Vector3(rise, rise, rise)


def ggx(
    toward_light: Vector3,
    toward_eye: Vector3,
    normal: Vector3,
    f0: Vector3,
    f90: Float32,
    roughness: Float32,
    layers: PhysicalLayers = PhysicalLayers(),
) -> Vector3:
    """Return the fraction of light arriving from one direction that a
    physical surface sends toward another: three.js's `BRDF_GGX`.

    Three factors multiply, each three.js's own: `F_Schlick` for the
    Fresnel rise, `V_GGX_SmithCorrelated` for how much of the surface's
    microfacets shadow each other, and `D_GGX` for how many of them face the
    half vector -- with one factor of pi dropped from the last, for the
    reason `blinn_phong` drops it. The roughness is squared first, Disney's
    reparameterization, as three.js squares it. A surface turned away from
    the light reflects nothing and returns early. One turned away from the
    eye still gives the product, as three.js's does: the visibility term's
    denominator is held off zero, so the lobe stays continuous to the
    silhouette.

    The roughness is read as given, not floored: at zero and head on the
    distribution divides zero by zero, so the caller floors it first, as
    `floored_roughness` floors it and as three.js floors it before either
    of its lobes. Head on, the lobe is `f0 / (4 alpha^2)`, alpha being the
    roughness squared, which is what the tests hold it to.

    A thin film mixes its own Fresnel term in by how much film there is,
    and a stretch replaces the visibility and the distribution with
    their anisotropic forms, as three.js's `BRDF_GGX` does under
    `USE_IRIDESCENCE` and `USE_ANISOTROPY`. See `lights.physical_layers`.

    Args:
        toward_light: Unit vector from the surface toward the light.
        toward_eye: Unit vector from the surface toward the camera.
        normal: The surface's unit normal.
        f0: The surface's reflectance head on, per channel, linear.
        f90: Its reflectance at a grazing angle.
        roughness: How rough the surface is, from zero to one. The
            caller floors it; see `ROUGHNESS_FLOOR`.
        layers: The fragment's film and stretch. `PhysicalLayers()` has neither.

    Returns:
        The reflected fraction per channel. Above one at the center of a
        tight highlight, which is what a highlight is.
    """
    var half = toward_light + toward_eye
    if half.length() == 0:
        return Vector3(0, 0, 0)
    half.normalize()
    var alpha = roughness * roughness
    var dot_nl = saturate(normal.dot(toward_light))
    var dot_nv = saturate(normal.dot(toward_eye))
    var dot_nh = saturate(normal.dot(half))
    var dot_vh = saturate(toward_eye.dot(half))
    if dot_nl == 0:
        return Vector3(0, 0, 0)
    var fresnel = f_schlick(f0, f90, dot_vh)
    if layers.iridescence > 0:
        var film = layers.iridescence_fresnel
        var weight = layers.iridescence
        fresnel = mix_delta3(fresnel, film, weight)
    if layers.anisotropic:
        var stretched = anisotropic_ggx(
            toward_light,
            toward_eye,
            half,
            dot_nl,
            dot_nv,
            dot_nh,
            alpha,
            layers,
        )
        return fresnel * stretched
    # three.js's V_GGX_SmithCorrelated.
    var a2 = alpha * alpha
    var gv = dot_nl * ggx_smith_root(dot_nv, a2)
    var gl = dot_nv * ggx_smith_root(dot_nl, a2)
    var visibility = 0.5 / max(gv + gl, GGX_EPSILON)
    # three.js's D_GGX, without its reciprocal pi.
    var denominator = ggx_base(dot_nh, a2)
    var lobe = a2 / (denominator * denominator)
    var scale = visibility * lobe
    return fresnel * scale


struct Reflected(ImplicitlyCopyable):
    """What a physical surface sends toward the camera, split the way
    three.js's `ReflectedLight` splits it, so the environment can join
    each part on its own terms.

    Linear light per channel, as a `Vector3` because the kernel has no
    color type. Alpha is coverage, not light, and never appears here.
    """

    # Light scattered by the surface's color: the Lambert term.
    var diffuse: Vector3
    # Light bounced off the surface's microfacets: the GGX lobe.
    var specular: Vector3
    # Light bounced off the clear coat over the surface, on the surface's
    # unperturbed normal. Zero for a surface without one.
    var clearcoat: Vector3
    # Light bounced off a sheen, three.js's `sheenSpecularDirect`. Zero for
    # a surface without one. See `lights.physical_layers`.
    var sheen: Vector3

    def __init__(
        out self,
        diffuse: Vector3,
        specular: Vector3,
        clearcoat: Vector3,
        sheen: Vector3 = Vector3(0, 0, 0),
    ):
        """Hold the four parts.

        Args:
            diffuse: The Lambert term.
            specular: The GGX lobe.
            clearcoat: The clear coat's lobe.
            sheen: The sheen's lobe; zero by default.
        """
        self.diffuse = diffuse
        self.specular = specular
        self.clearcoat = clearcoat
        self.sheen = sheen


@fieldwise_init
struct PhysicalSurface(ImplicitlyCopyable):
    """What a physical fragment is made of before any light reaches it:
    the fields of three.js's `PhysicalMaterial` that every surface has.

    `physical_surface` fills all but the last two, which depend on the
    angle to the eye. `seen` fills those.
    """

    # The base color times its map, three.js's `diffuseColor`.
    var color: Vector3
    # The part of that color that scatters, three.js's
    # `diffuseContribution`: none of it for a metal.
    var diffuse: Vector3
    # What the surface reflects head on as a dielectric, three.js's
    # `specularColor`.
    var dielectric: Vector3
    # The same mixed toward the color by the metalness, three.js's
    # `specularColorBlended`.
    var specular: Vector3
    # How much of a metal it is, from zero to one.
    var metalness: Float32
    # What it reflects at a grazing angle, three.js's `specularF90`.
    var f90: Float32
    # How rough its diffuse lobe is, from zero for Lambert's; see
    # `lights.eon`.
    var diffuse_roughness: Float32
    # How much of its highlight goes back toward the light, from zero.
    var retroreflectivity: Float32
    # The split-sum table's two numbers at this roughness and angle.
    var fab: Vector2
    # What a direct light's highlight is multiplied by for the light that
    # bounces more than once, three.js's `multiScatteringCompensation`.
    var compensation: Vector3

    def seen(self, fab: Vector2) -> PhysicalSurface:
        """Return the surface as seen from one angle, with the numbers that
        `lights_fragment_begin` works out from the split-sum table.

        A lobe with one bounce loses the light that hits a second facet.
        Turquin's compensation puts it back, tinted by the reflectance:
        `1 + specular * (1 / (fab.x + fab.y) - 1)`.

        Args:
            fab: The table's two numbers at the floored roughness and the
                cosine to the eye, from `lights.dfg.dfg_lookup`.

        Returns:
            The surface with `fab` and `compensation` filled.
        """
        var out = self
        out.fab = fab
        var lost = 1 / (fab.x + fab.y) - 1
        out.compensation = Vector3(1, 1, 1) + self.specular * lost
        return out


def physical_surface(
    base: Vector3,
    f0: Vector3,
    metalness: Float32,
    specular_intensity: Float32,
    diffuse_roughness: Float32 = 0,
    retroreflectivity: Float32 = 0,
) -> PhysicalSurface:
    """Return a physical surface's colors from its base color and its
    metalness: three.js's `lights_physical_fragment`.

    A metal has no diffuse color and reflects its own color; a dielectric
    scatters its color and reflects `f0`. The two are mixed by the
    metalness, as three.js mixes them.

    Args:
        base: The surface's color, linear, with any map applied.
        f0: Its reflectance head on, linear: `Material.base_reflectance`.
        metalness: How much of a metal it is, from zero to one.
        specular_intensity: What scales the reflectance, three.js's
            `specularIntensity`; one for a `STANDARD` surface.
        diffuse_roughness: How rough the diffuse lobe is, times any map;
            held from zero to one, as three.js holds it.
        retroreflectivity: How much of the highlight goes back toward the
            light; held from zero to one.

    Returns:
        The surface, with one bounce and no table read yet; see
        `PhysicalSurface.seen`.
    """
    return PhysicalSurface(
        base,
        base * (1 - metalness),
        f0,
        mix_delta3(f0, base, metalness),
        metalness,
        mix_delta(specular_intensity, Float32(1), metalness),
        saturate(diffuse_roughness),
        saturate(retroreflectivity),
        Vector2(1, 0),
        Vector3(1, 1, 1),
    )


def floored_roughness(roughness: Float32, geometry: Float32 = 0) -> Float32:
    """Return a roughness never below `ROUGHNESS_FLOOR` and never above one,
    as three.js's `lights_physical_fragment` clamps it.

    **Three roughnesses, and this is the boundary between the first two.**
    The *authored* roughness is the material's number times its map, from
    zero to one. The *BRDF* roughness is that floored, and it is what
    every lobe is evaluated with, the direct lights' included: three.js
    clamps `material.roughness` once and `RE_Direct_Physical` reads the
    clamped one, so an authored zero, 0.01 and 0.045 make one lobe under
    a lamp, there as here. The floor is also what keeps `ggx` finite, which
    divides zero by zero at an alpha of zero head on. The third, the
    *environment* roughness, is the BRDF roughness read as a mip level by
    `render.cube_texture.reflection_level`, an approximation of its own.

    three.js adds a geometric roughness after the floor and before the
    cap: how fast the normal turns across one pixel, which
    `geometry_roughness` works out. Zero, the default, adds none.

    Args:
        roughness: The authored roughness, times any map.
        geometry: The geometric roughness, from zero.

    Returns:
        The roughness the lobe is evaluated with.
    """
    return min(max(roughness, ROUGHNESS_FLOOR) + geometry, Float32(1))


def geometry_roughness(along_x: Vector3, along_y: Vector3) -> Float32:
    """Return how rough a surface looks for its curve alone, three.js's
    `geometryRoughness` in `lights_physical_fragment`.

    three.js takes `dxy = max(abs(dFdx(n)), abs(dFdy(n)))` of the view
    space normal before any map, and the largest of its three parts. A
    surface that turns fast across a pixel then has a wider lobe, which
    keeps a highlight on a small, curved thing from aliasing. Both
    rasterizers call this with the change from the pixel here to the
    pixel to the right and to the pixel above, each worked out from the
    triangle's own functions, as they measure a texture's footprint.

    Args:
        along_x: How the view space unit normal changes one pixel right.
        along_y: How it changes one pixel up.

    Returns:
        The geometric roughness, from zero. Zero for a flat triangle.
    """
    var dx = max(abs(along_x.x), abs(along_y.x))
    var dy = max(abs(along_x.y), abs(along_y.y))
    var dz = max(abs(along_x.z), abs(along_y.z))
    return max(max(dx, dy), dz)


def _scattered(fab: Vector2, reflectance: Vector3, f90: Float32) -> Vector3:
    """Return what a surface reflects of a uniform light, single and
    multiple bounces together: three.js's `computeMultiscattering`, its
    `singleScatter + multiScatter`.

    Fdez-Aguera's multiple scattering hands the energy a single bounce
    loses back as a second one.
    """
    var grazing = f90 * fab.y
    var single = reflectance * fab.x + Vector3(grazing, grazing, grazing)
    var ems = 1 - (fab.x + fab.y)
    var white = Vector3(1, 1, 1)
    var average = mix_delta3(reflectance, white, MULTISCATTER_MEAN)
    var multi = single * average / (white - average * ems) * ems
    return single + multi


def physical_outgoing(
    direct: Reflected,
    irradiance: Vector3,
    surface: PhysicalSurface,
    roughness: Float32,
    dot_nv: Float32,
    radiance: Vector3,
    glow: Vector3,
    clearcoat: Float32,
    clearcoat_roughness: Float32,
    dot_nv_coat: Float32,
    coat_fab: Vector2,
    coat_radiance: Vector3,
    occlusion: Float32 = 1,
    transmission: Float32 = 0,
    transmitted: Vector3 = Vector3(0, 0, 0),
    layers: PhysicalLayers = PhysicalLayers(),
    given_irradiance: FloatColor = NO_GIVEN_LIGHT,
    given_radiance: FloatColor = NO_GIVEN_LIGHT,
) -> Vector3:
    """Return the light a physical surface sends toward the camera, from
    its direct light and the light from every side: three.js's
    `RE_IndirectDiffuse_Physical`, `RE_IndirectSpecular_Physical`,
    `aomap_fragment` and the end of `meshphysical_frag`, in that order.

    The irradiance scatters through the diffuse color, less what the
    dielectric reflects of it. The radiance reflects through the split sum
    with multiple bounces, worked out once for the dielectric and once for
    the metal and mixed by the metalness, as three.js r188 mixes them. The
    clear coat, when there is one, dims everything under it by its own
    Fresnel and adds its own reflection on top, which is why a coated red
    surface is red under a white gloss. Shared by both rasterizers, as
    `combine_light` is.

    **What the caller hands in decides how close this is to three.js.**
    A prefiltered cube, `render.pmrem`, gives the environment's radiance
    and irradiance as three.js does: its PMREM read at the roughness and at
    roughness one. Any other cube gives two approximations: a mip level of
    the cube picked by the roughness, a spatial average rather than a lobe,
    and the coarsest level, each face's average. Under a sky that is one
    bright patch on black, the second over-reads: the average of the face
    the patch is on, where the cosine-weighted integral is smaller. The
    tests pin both. See `CubeTexture.sample_rough`.

    Args:
        direct: The four sums over the lights, from `Lighting.physical_at`.
        irradiance: The ambient, hemisphere, probe, light map and
            environment light arriving, already scaled: three.js's
            `irradiance` over pi.
        surface: The surface, from `PhysicalSurface.seen`.
        roughness: The floored roughness.
        dot_nv: The cosine between the normal and the eye, from zero to one.
        radiance: What the surface sees along its rough reflection: the
            environment times its intensity, plus
            `Lighting.radiance_at`.
        glow: The emissive term, times its map.
        clearcoat: How much clear coat there is, from zero to one; zero
            for none.
        clearcoat_roughness: Its floored roughness.
        dot_nv_coat: The cosine between the coat's normal and the eye.
        coat_fab: The split-sum table's two numbers for the coat.
        coat_radiance: What the coat sees along its own reflection.
        occlusion: How much of the indirect light reaches the surface,
            from `ambient_occlusion`: three.js's `aomap_fragment`. The
            diffuse light takes it through `multi_bounce_occlusion`, both
            reflections through `specular_occlusion`, the sheen as it is.
            One, the default, occludes nothing.
        transmission: How much of the diffuse light is replaced by the
            light seen through the surface, from zero to one: three.js's
            `material.transmission`, times any map. Zero, the default,
            replaces nothing.
        transmitted: The light seen through the surface, from
            `render.transmission.volume_refraction`. Read only when the
            transmission is above zero.
        layers: The fragment's sheen, film and stretch; see
            `lights.physical_layers`. A film mixes its Fresnel terms into the
            split sum's reflectances. A sheen reflects the irradiance
            through `ibl_sheen`, dims the indirect light under it by
            `sheen_scaling` and adds its own light on top, before the clear
            coat. `PhysicalLayers()` has none of them.
        given_irradiance: Light from another pass that takes the place of
            the irradiance where its alpha covers it, scaled as the
            irradiance is; see `covered_light`. No occlusion dims it.
        given_radiance: The same for the radiance, three.js's indirect
            specular context. The specular occlusion does dim it, and the
            coat does not see it.

    Returns:
        The outgoing light, linear.
    """
    var matte = surface.dielectric
    var metal = surface.color
    if layers.iridescence > 0:
        var weight = layers.iridescence
        matte = mix_delta3(matte, layers.film_dielectric, weight)
        metal = mix_delta3(metal, layers.film_metal, weight)
    var from_matte = _scattered(surface.fab, matte, surface.f90)
    var from_metal = _scattered(surface.fab, metal, surface.f90)
    var white = Vector3(1, 1, 1)
    var scatters = surface.diffuse
    if surface.diffuse_roughness > 0:
        scatters = eon_albedo(
            surface.color, surface.diffuse_roughness, dot_nv
        ) * (1 - surface.metalness)
    # What the surface gathered itself, and what was given in its place,
    # which the occlusion below leaves alone.
    var own = irradiance * (1 - given_irradiance.a)
    var given = Vector3(
        given_irradiance.r, given_irradiance.g, given_irradiance.b
    )
    var around = own * scatters * (white - from_matte)
    var given_around = given * scatters * (white - from_matte)
    var mirrored = covered_light(radiance, given_radiance) * mix_delta3(
        from_matte, from_metal, surface.metalness
    )
    var sheen = Vector3(0, 0, 0)
    var given_sheen = Vector3(0, 0, 0)
    if layers.sheen:
        var albedo = ibl_sheen(dot_nv, layers.sheen_roughness)
        var kept = sheen_scaling(layers.sheen_color, albedo)
        sheen = own * layers.sheen_color * albedo
        given_sheen = given * layers.sheen_color * albedo
        around = around * kept
        given_around = given_around * kept
        mirrored = mirrored * kept
    var gloss = Vector3(0, 0, 0)
    if clearcoat > 0:
        gloss = coat_radiance * environment_brdf(coat_fab, CLEARCOAT_F0, 1)
    if occlusion != 1:
        around = around * multi_bounce_occlusion(occlusion, surface.diffuse)
        mirrored = mirrored * multi_bounce_occlusion(
            specular_occlusion(dot_nv, occlusion, roughness), surface.specular
        )
        gloss = gloss * specular_occlusion(
            dot_nv_coat, occlusion, clearcoat_roughness
        )
        sheen = sheen * occlusion
    var diffuse = direct.diffuse + around + given_around
    if transmission > 0:
        # three.js's `transmission_fragment`: the diffuse light, direct and
        # indirect together, gives way to what the surface shows through
        # itself. The reflection and the glow are untouched.
        diffuse = mix_delta3(diffuse, transmitted, transmission)
    var outgoing = diffuse + direct.specular + mirrored + glow
    outgoing = outgoing + direct.sheen + sheen + given_sheen
    if clearcoat > 0:
        var fresnel = f_schlick(CLEARCOAT_F0, 1, dot_nv_coat)
        var open = white - fresnel * clearcoat
        outgoing = outgoing * open + (direct.clearcoat + gloss) * clearcoat
    return outgoing


def covered_light(gathered: Vector3, given: FloatColor) -> Vector3:
    """Return light a surface gathered with light from another pass in its
    place, by how much that covers it: three.js r188's
    `applyIndirectCoverage`, `gathered * (1 - given.a) + given.rgb`.

    The given light is not scaled by its own coverage: a pass that covers a
    half gives a half of its light. Shared by both rasterizers.

    Args:
        gathered: The irradiance or the radiance the surface gathered.
        given: The other light, and its coverage in alpha.

    Returns:
        The light, linear.
    """
    return gathered * (1 - given.a) + Vector3(given.r, given.g, given.b)


def given_light(value: SIMD[DType.float32, 4], scale: Float32) -> FloatColor:
    """Return what an indirect light node made as a light and its coverage.
    Shared by both rasterizers.

    Args:
        value: The node's `vec4`: the light, and its coverage in the last
            component.
        scale: What the light is multiplied by, and the coverage is not:
            `Lighting.scale` for an irradiance, one for a radiance.

    Returns:
        The light, for `covered_light`.
    """
    return FloatColor(
        value[0] * scale, value[1] * scale, value[2] * scale, value[3]
    )


def ambient_occlusion(texel: Float32, intensity: Float32) -> Float32:
    """Return how much of the indirect light reaches a surface, from an
    ambient occlusion map's red channel: three.js's `aomap_fragment`.

    `(texel - 1) * intensity + 1`, so a white texel occludes nothing, a
    black one occludes everything at an intensity of one, and an
    intensity of zero switches the map off. Shared by both rasterizers.

    Args:
        texel: The map's red channel, linear, from zero to one.
        intensity: The material's `ao_map_intensity`.

    Returns:
        The fraction of the indirect light that arrives.
    """
    return (texel - 1) * intensity + 1


def specular_occlusion(
    dot_nv: Float32, occlusion: Float32, roughness: Float32
) -> Float32:
    """Return how much of an environment's reflection reaches the eye
    from an occluded surface: three.js's `computeSpecularOcclusion`,
    after Lagarde and de Rousiers.

    `saturate(pow(dot_nv + occlusion, exp2(-16 * roughness - 1)) - 1 +
    occlusion)`. A surface that faces the eye keeps more of its reflection
    than of its diffuse light, and a smooth one more than a rough one.
    The power is spelled as `exp2` of `log2`, as `blinn_phong` spells it,
    and its base is floored at zero: an intensity above one can make the
    occlusion negative, where GLSL's `pow` is undefined. Shared by both
    rasterizers.

    Args:
        dot_nv: The cosine between the normal and the eye, from zero to one.
        occlusion: What `ambient_occlusion` returned.
        roughness: The floored roughness.

    Returns:
        The fraction of the reflection that arrives, from zero to one.
    """
    var base = max(Float32(0), dot_nv + occlusion)
    var power = exp2(exp2(-16 * roughness - 1) * log2(base))
    return saturate(power - 1 + occlusion)


def multi_bounce_occlusion(visibility: Float32, albedo: Vector3) -> Vector3:
    """Return how much light reaches the eye from an occluded surface of
    one color, counting the light its own walls pass on: three.js r188's
    `computeMultiBounceOcclusion`, after Jimenez and others 2016.

    A pale crevice sends light from wall to wall and darkens less than a
    dark one. The fit is a cubic in the visibility, and never darker than
    the visibility itself. Shared by both rasterizers.

    Args:
        visibility: The fraction `ambient_occlusion` or
            `specular_occlusion` returned.
        albedo: The color that scatters or reflects, linear.

    Returns:
        The fraction per channel.
    """
    var a = albedo * Float32(2.0404) - _gray(0.3324)
    var b = albedo * Float32(-4.7951) + _gray(0.6417)
    var c = albedo * Float32(2.7552) + _gray(0.6903)
    var fit = ((a * visibility + b) * visibility + c) * visibility
    return Vector3(
        max(visibility, fit.x), max(visibility, fit.y), max(visibility, fit.z)
    )


def _gray(value: Float32) -> Vector3:
    """Return a vector of one number three times."""
    return Vector3(value, value, value)


def hemisphere_radiance_weight(
    along: Float32, step_x: Float32, step_y: Float32, roughness: Float32
) -> Float32:
    """Return how much of a hemisphere light's sky, against its ground, a
    rough reflection sees: the weight in three.js r188's
    `getHemisphereLightRadiance`.

    The light is a sky and a ground with a sharp horizon between them. The
    lobe blurs that horizon by its roughness, up to the cosine weight of
    the irradiance at a roughness of one, and the pixel blurs it by its
    own footprint, so the horizon does not alias on a smooth surface.
    Shared by both rasterizers.

    Args:
        along: The cosine between the reflection and the sky's direction.
        step_x: How that cosine changes one pixel across.
        step_y: How it changes one pixel up.
        roughness: The floored roughness.

    Returns:
        The weight, zero for all ground through one for all sky.
    """
    var alpha = roughness * roughness
    var t = 2 * alpha / (1 + alpha)
    var half = 0.5 * sqrt(step_x * step_x + step_y * step_y)
    var width = t * t * (1 - along * along)
    var upper = sqrt((along + half) * (along + half) + width)
    var lower = sqrt((along - half) * (along - half) + width)
    return saturate(along / max(upper + lower, Float32(2e-4)) + 0.5)


def scattering_through(
    toward_light: Vector3,
    normal: Vector3,
    toward_eye: Vector3,
    distortion: Float32,
    power: Float32,
    scale: Float32,
    ambient: Float32,
) -> Float32:
    """Return how much of one light shows through a surface toward the
    camera: three.js's `SubsurfaceScatteringShader`, `scatteringDot +
    thicknessAmbient`. The way to the light is bent along the normal by
    the distortion, and the camera sees the light that comes out of the
    far side. Shared by both rasterizers.

    Args:
        toward_light: The unit direction to the light.
        normal: The surface's unit normal.
        toward_eye: The unit direction to the camera.
        distortion: How far the normal bends the way to the light.
        power: How tight the light through is.
        scale: How bright it is.
        ambient: Light through from every side.

    Returns:
        The light's share that shows through, before its color.
    """
    var half = toward_light + normal * distortion
    half.normalize()
    var facing = clamp(-toward_eye.dot(half), 0, 1)
    # The power as `exp2` of `log2`, as `blinn_phong` spells it, with zero
    # kept off `log2`.
    var lit = Float32(0)
    if facing > 0:
        lit = exp2(power * log2(facing))
    return lit * scale + ambient


def _opaque(rgb: Vector3) -> FloatColor:
    """Return an opaque color from linear red, green, and blue.

    Args:
        rgb: The three channels.

    Returns:
        The color. Alpha is one.
    """
    return FloatColor(rgb.x, rgb.y, rgb.z)


def _add_rgb(base: FloatColor, added: Vector3) -> FloatColor:
    """Return `base` with `added` summed into red, green, and blue.

    Alpha stays one, as a lit sum keeps it.

    Args:
        base: The color so far.
        added: The light to add.

    Returns:
        The sum.
    """
    return _opaque(rgb_channels(base) + added)


def shadowed_twice(light: Vector3, reach: Float32, through: Vector3) -> Vector3:
    """Return one light's color at a step of a volume's ray: three.js's
    `VolumetricLightingModel.direct`, which multiplies a light's color,
    shadow and all, by the light's shadow once more. Shared by both
    rasterizers.

    Args:
        light: The light's color, linear, times any spot light map.
        reach: Its falloff with the distance, times the cone of a spot
            light.
        through: What its shadow lets through at the step; ones for a light
            that casts none.

    Returns:
        The color, linear.
    """
    return ((light * reach) * through) * through


def henyey_greenstein(cosine: Float32, anisotropy: Float32) -> Float32:
    """Return how much of a volume's light scatters toward the camera:
    three.js r188's `henyeyGreenstein`, the Henyey-Greenstein phase
    function, one in every direction at an anisotropy of zero.

    Args:
        cosine: Between the way to the light and the way the ray goes.
        anisotropy: From minus one, all backward, to one, all forward, both
            left out.

    Returns:
        The share, from zero.
    """
    var squared = anisotropy * anisotropy
    var spread = squared + 1 - anisotropy * 2 * cosine
    return (1 - squared) / (spread * sqrt(spread))


def phase_toward(
    toward: Vector3, divisor: Float32, way: Vector3, anisotropy: Float32
) -> Float32:
    """Return `henyey_greenstein` for one light at a step of a volume's
    ray, on CPU and GPU.

    Args:
        toward: `light_vector`'s offset to the light.
        divisor: Its directional divisor.
        way: The unit direction the camera looks along.
        anisotropy: See `henyey_greenstein`.

    Returns:
        The share, or one without anisotropy or a direction.
    """
    if anisotropy == 0 or divisor == 0:
        return 1
    return henyey_greenstein(toward.dot(way) / divisor, anisotropy)


def rect_volume_light(
    position: Vector3,
    light_position: Vector3,
    half_width: Vector3,
    half_height: Vector3,
    radiance: Vector3,
    up: Vector3,
    back: Vector3,
) -> Vector3:
    """Return a rectangle's light at one volume ray step, on CPU and GPU.

    three.js r186's `VolumetricLightingModel.directRectArea` raises each
    channel of radiance times `LTC_Evaluate_Volume` to the power 1.5. No
    Lambert scale, surface normal, LTC table, or shadow enters this term.
    The view rotation is required by the clipped-sphere form factor.
    Moving the view origin to the step cancels camera translation before
    the corners are normalized. Multiplication by the square root is the
    shared power operation and preserves zero channels exactly.

    Args:
        position: The ray step, in world space.
        light_position: The rectangle's center, in world space.
        half_width: The rectangle's half-width vector, in world space.
        half_height: The rectangle's half-height vector, in world space.
        radiance: The light's nonnegative linear color times intensity.
        up: The camera's unit +y axis, in world space.
        back: The camera's unit +z axis, in world space.

    Returns:
        The unscaled light added to scattering density at this step.
    """
    var center = view_direction(light_position - position, up, back)
    var across = view_direction(half_width, up, back)
    var along = view_direction(half_height, up, back)
    var factor = ltc_evaluate_volume(
        Vector3(0, 0, 0),
        center + across - along,
        center - across - along,
        center - across + along,
        center + across + along,
    )
    var light = radiance * factor
    return Vector3(
        light.x * sqrt(light.x),
        light.y * sqrt(light.y),
        light.z * sqrt(light.z),
    )


def gouraud_light(direct: Vector3, indirect: Vector3, mask: Float32) -> Vector3:
    """Return a Gouraud surface's arriving light at a fragment: the direct
    light interpolated from its corners, darkened by the shadows there, and
    the indirect light interpolated from its corners. three.js's
    `MeshGouraudMaterial` fragment: `vLightFront * getShadowMask()` and
    `vIndirectFront`, before `BRDF_Lambert`. Shared by both rasterizers.

    Args:
        direct: The direct light, interpolated; see `Lighting.direct_at`.
        indirect: The indirect light, interpolated; see
            `Lighting.indirect_at`.
        mask: What `Lighting.shadow_mask` returned, or one where no shadow
            falls on the surface.

    Returns:
        The arriving light, linear.
    """
    return direct * mask + indirect


def occluded_light(
    arriving: Vector3,
    indirect: Vector3,
    baked: Vector3,
    occlusion: Float32,
    given: FloatColor = NO_GIVEN_LIGHT,
) -> Vector3:
    """Return a surface's arriving light with its indirect part occluded
    and a light map's baked light added: three.js's `lights_fragment_maps`
    and `aomap_fragment` for a shader that sums its light before the
    surface's color multiplies it.

    `arriving` holds the direct and the indirect light together, as
    `Lighting.intensity_at` and `Lighting.toon_at` return it. The indirect
    part is taken out, the baked light is added to it, and the sum is
    occluded and put back: `arriving - indirect + (indirect + baked) *
    occlusion`. The direct lights are not occluded, as three.js leaves
    `directDiffuse` alone. Shared by both rasterizers.

    Args:
        arriving: The direct and indirect light together, linear.
        indirect: The indirect part of it: `Lighting.indirect_at`.
        baked: The light map's light, already scaled, or zero for none.
        occlusion: What `ambient_occlusion` returned, or one for none.
        given: Light from another pass that takes the place of the occluded
            sum where its alpha covers it; see `covered_light`.

    Returns:
        The arriving light, linear.
    """
    return (
        arriving
        - indirect
        + covered_light((indirect + baked) * occlusion, given)
    )


def _half_fresnel(
    toward_light: Vector3, toward_eye: Vector3, surface: PhysicalSurface
) -> Vector3:
    """Return what the dielectric interface reflects between two
    directions: three.js's `F` in `RE_Direct_Physical`."""
    var half = toward_light + toward_eye
    half.normalize()
    return f_schlick(
        surface.dielectric, surface.f90, saturate(toward_eye.dot(half))
    )


def physical_light(
    sum: Reflected,
    light: Vector3,
    lambert: Float32,
    coat_lambert: Float32,
    toward_light: Vector3,
    toward_eye: Vector3,
    normal: Vector3,
    coat_normal: Vector3,
    surface: PhysicalSurface,
    roughness: Float32,
    clearcoat_roughness: Float32,
    layers: PhysicalLayers = PhysicalLayers(),
) -> Reflected:
    """Return `sum` with one light's contribution added: three.js's
    `RE_Direct_Physical` for one `IncidentLight`.

    Shared by `Lighting.physical_at` and the kernel's `_physical`, so the
    three products are formed in one order on both backends.

    Args:
        sum: The three sums so far.
        light: The light's radiance reaching the surface, linear, with any
            falloff and rim already applied.
        lambert: The cosine between the surface's normal and the light,
            floored at zero.
        coat_lambert: The same on the coat's normal, or zero for no coat.
        toward_light: Unit vector from the surface toward the light.
        toward_eye: Unit vector from the surface toward the camera.
        normal: The surface's unit normal.
        coat_normal: The coat's unit normal.
        surface: The surface's three colors, from `physical_surface`.
        roughness: The floored roughness.
        clearcoat_roughness: The coat's floored roughness.
        layers: The fragment's sheen, film and stretch; see
            `lights.physical_layers`. `PhysicalLayers()` has none of them.

    Returns:
        The four sums with this light added.
    """
    var diffuse = sum.diffuse
    var specular = sum.specular
    var coat = sum.clearcoat
    var sheen = sum.sheen
    if lambert > 0:
        var arriving = light * lambert
        if layers.sheen:
            var cloth = charlie_sheen(
                toward_light,
                toward_eye,
                normal,
                layers.sheen_color,
                layers.sheen_roughness,
            )
            sheen = sheen + arriving * cloth
            # The layer under the sheen gets what the sheen leaves, by the
            # larger of what it takes toward the eye and toward the light.
            var toward = ibl_sheen(
                saturate(normal.dot(toward_eye)), layers.sheen_roughness
            )
            var away = ibl_sheen(
                saturate(normal.dot(toward_light)), layers.sheen_roughness
            )
            arriving = arriving * sheen_scaling(
                layers.sheen_color, max(toward, away)
            )
        var lobe = ggx(
            toward_light,
            toward_eye,
            normal,
            surface.specular,
            surface.f90,
            roughness,
            layers,
        )
        # What the interface reflects never reaches the diffuse layer:
        # glTF's `fresnel_mix`, by the dielectric's own Fresnel term.
        var kept_back = _half_fresnel(toward_light, toward_eye, surface)
        if surface.retroreflectivity > 0:
            # The retroreflective lobe is the same lobe seen from the
            # mirrored eye.
            var mirrored = reflected(toward_eye, normal)
            var back = ggx(
                toward_light,
                mirrored,
                normal,
                surface.specular,
                surface.f90,
                roughness,
                layers,
            )
            lobe = mix_delta3(lobe, back, surface.retroreflectivity)
            kept_back = mix_delta3(
                kept_back,
                _half_fresnel(toward_light, mirrored, surface),
                surface.retroreflectivity,
            )
        specular = specular + arriving * lobe * surface.compensation
        var scatters = surface.diffuse
        if surface.diffuse_roughness > 0:
            scatters = eon_brdf(
                toward_light,
                toward_eye,
                normal,
                surface.color,
                surface.diffuse_roughness,
            ) * (1 - surface.metalness)
        diffuse = diffuse + arriving * scatters * (Vector3(1, 1, 1) - kept_back)
    if coat_lambert > 0:
        var lobe = ggx(
            toward_light,
            toward_eye,
            coat_normal,
            CLEARCOAT_F0,
            1,
            clearcoat_roughness,
        )
        coat = coat + light * coat_lambert * lobe
    return Reflected(diffuse, specular, coat, sheen)


def physical_rect_light(
    sum: Reflected,
    radiance: Vector3,
    normal: Vector3,
    coat_normal: Vector3,
    toward_eye: Vector3,
    position: Vector3,
    light_position: Vector3,
    half_width: Vector3,
    half_height: Vector3,
    surface: PhysicalSurface,
    clearcoat: Float32,
    minv: SIMD[DType.float32, 4],
    fresnel: SIMD[DType.float32, 4],
    coat_minv: SIMD[DType.float32, 4],
    coat_fresnel: SIMD[DType.float32, 4],
) -> Reflected:
    """Return `sum` with one rectangle of light added: three.js's
    `RE_Direct_RectArea_Physical`, the coat's own highlight included.
    Shared by `Lighting.physical_at` and the kernel's `_physical`.

    Args:
        sum: The four sums so far, already scaled.
        radiance: The light's radiance, linear.
        normal: The surface's unit normal.
        coat_normal: The coat's unit normal.
        toward_eye: Unit vector from the surface toward the camera.
        position: Where the surface is.
        light_position: Where the rectangle's center is.
        half_width: From the center to the middle of a side.
        half_height: From the center to the middle of the other side.
        surface: The surface, from `physical_surface`.
        clearcoat: How much clear coat there is; zero for none.
        minv: The first LTC table's four numbers for the surface.
        fresnel: The second table's four numbers for it.
        coat_minv: The first table's numbers for the coat.
        coat_fresnel: The second table's numbers for the coat.

    Returns:
        The four sums with this light added.
    """
    var added = rect_area_light(
        normal,
        toward_eye,
        position,
        light_position,
        half_width,
        half_height,
        surface.diffuse,
        surface.specular,
        surface.f90,
        minv,
        fresnel,
    )
    var coat = sum.clearcoat
    if clearcoat > 0:
        var gloss = rect_area_light(
            coat_normal,
            toward_eye,
            position,
            light_position,
            half_width,
            half_height,
            Vector3(0, 0, 0),
            CLEARCOAT_F0,
            1,
            coat_minv,
            coat_fresnel,
        )
        coat = coat + gloss.specular * radiance
    return Reflected(
        sum.diffuse + added.diffuse * radiance,
        sum.specular + added.specular * radiance,
        coat,
        sum.sheen,
    )


struct Glance(ImplicitlyCopyable):
    """How a fragment is seen, and how the pixels beside it are: the normal
    and the way to the eye, here, one pixel right and one pixel up.

    three.js measures how fast a reflection moves with `dFdx` and `dFdy`.
    A rasterizer here works the neighbors out instead. A shading normal
    that a map perturbed takes its neighbors from the change of the normal
    before the map, so the change a normal map makes between two pixels is
    not counted.
    """

    var normal: Vector3
    var toward_eye: Vector3
    var normal_x: Vector3
    var toward_eye_x: Vector3
    var normal_y: Vector3
    var toward_eye_y: Vector3

    def __init__(out self, normal: Vector3, toward_eye: Vector3):
        """Create a glance at a surface that is the same at every pixel.

        Args:
            normal: The surface's unit normal.
            toward_eye: Unit vector from the surface toward the camera.
        """
        self.normal = normal
        self.toward_eye = toward_eye
        self.normal_x = normal
        self.toward_eye_x = toward_eye
        self.normal_y = normal
        self.toward_eye_y = toward_eye

    def __init__(
        out self,
        normal: Vector3,
        toward_eye: Vector3,
        turn_x: Vector3,
        toward_eye_x: Vector3,
        turn_y: Vector3,
        toward_eye_y: Vector3,
    ):
        """Create a glance from how the normal turns between pixels.

        Args:
            normal: The surface's unit normal.
            toward_eye: Unit vector from the surface toward the camera.
            turn_x: What the normal gains one pixel right.
            toward_eye_x: The way to the eye one pixel right.
            turn_y: What the normal gains one pixel up.
            toward_eye_y: The way to the eye one pixel up.
        """
        self.normal = normal
        self.toward_eye = toward_eye
        var right = normal + turn_x
        right.normalize()
        var up = normal + turn_y
        up.normalize()
        self.normal_x = right
        self.toward_eye_x = toward_eye_x
        self.normal_y = up
        self.toward_eye_y = toward_eye_y

    def look(
        self, roughness: Float32, layers: PhysicalLayers, back: Bool
    ) -> Tuple[Vector3, Vector3, Vector3]:
        """Return where a rough reflection looks, here, one pixel right and
        one pixel up.

        Args:
            roughness: The floored roughness.
            layers: The fragment's layers, whose stretch bends the normal;
                `PhysicalLayers()` for a clear coat.
            back: Whether to look back toward the eye, as a
                retroreflective lobe does, rather than along the mirrored
                view.

        Returns:
            The three unit directions.
        """
        return (
            _look(self.toward_eye, self.normal, roughness, layers, back),
            _look(self.toward_eye_x, self.normal_x, roughness, layers, back),
            _look(self.toward_eye_y, self.normal_y, roughness, layers, back),
        )


def _look(
    toward_eye: Vector3,
    normal: Vector3,
    roughness: Float32,
    layers: PhysicalLayers,
    back: Bool,
) -> Vector3:
    """Return where one rough reflection looks; see `Glance.look`."""
    var bent = bent_normal(normal, toward_eye, layers, roughness)
    if back:
        return rough_retro_reflection(toward_eye, bent, roughness)
    return rough_reflection(toward_eye, bent, roughness)


struct Lighting(Movable):
    """Every light in a scene, resolved to world space and ready to evaluate.

    Built once per frame rather than once per fragment: a light's direction
    or position needs its node's world matrix, and reading one per fragment
    would be the same work thousands of times over for an answer that cannot
    change within a frame.
    """

    # Where the camera is, in world space: what a `PHONG` material measures
    # its highlight against, three.js's `cameraPosition`. Camera-dependent
    # like `visible` is, and set by `Renderer.render` from the camera it
    # draws through. The origin by default, which only a highlight notices.
    var eye: Vector3
    # The one direction toward that camera when its rays run parallel, or
    # `PERSPECTIVE_VIEW` when they converge on `eye` instead. Normalized on
    # the way in, so a fragment never has to. See `toward_eye_at`.
    var toward_eye: Vector3
    # Which way is up for the camera, in world space: the frame a `MATCAP`
    # surface is looked up in. three.js measures that frame against the
    # view space +y axis, and this is that axis in world coordinates, so
    # the two reach the same coordinate. World up, the default, is what a
    # scene with no matcap wants and what an upright camera has anyway.
    var up: Vector3
    # Which way is back for the camera, in world space: the view space +z
    # axis, which the camera looks away from. With `up` it is the whole
    # view rotation, used by volume rectangle lights and a render target's
    # normal attachment; see `view_direction`. World +z, the default, and
    # world up make the identity.
    var back: Vector3
    # The sum of every ambient light, already decoded and scaled.
    var ambient: FloatColor
    # The sum of every light probe's coefficients, each times its
    # intensity, as three.js's `WebGLLights` sums them into `probe`.
    # Darkness when there is no probe.
    var probe: SphericalHarmonics3
    # What each sum of arriving light is multiplied by before it is
    # returned: `RECIPROCAL_PI` for a scene's lights, as three.js's BRDF
    # has it, and one for `uniform`, the identity. Crosses to the kernel
    # in the light buffer, so both backends scale the same sums.
    var scale: Float32
    # One entry per directional light, parallel lists.
    var directions: List[Vector3]
    var radiances: List[FloatColor]
    # One entry per point light, parallel lists: where it is, what it
    # carries, and how it falls off.
    var positions: List[Vector3]
    var point_radiances: List[FloatColor]
    var decays: List[Float32]
    var cutoffs: List[Float32]
    # One entry per hemisphere light, parallel lists: which way the sky is,
    # as a unit vector, and what the sky and the ground each carry.
    var sky_directions: List[Vector3]
    var skies: List[FloatColor]
    var grounds: List[FloatColor]
    # One entry per spot light, parallel lists: where it is; which way it
    # points, as a unit vector from its target toward it, the way three.js
    # holds it, so that the dot with the direction to the bulb is the cosine
    # of the angle off the axis; what it carries; how it falls off; and its
    # cone as the cosines of its rim and of where the rim starts to soften.
    var spot_positions: List[Vector3]
    var spot_directions: List[Vector3]
    var spot_radiances: List[FloatColor]
    var spot_decays: List[Float32]
    var spot_cutoffs: List[Float32]
    var cone_cosines: List[Float32]
    var penumbra_cosines: List[Float32]
    # The shadow maps the lights that cast drew this frame, and which of
    # them each directional, each point and each spot light compares
    # against, or -1 for a light that casts none. See `lights.shadow`.
    var shadows: List[ShadowMap]
    var direction_shadows: List[Int]
    var point_shadows: List[Int]
    var spot_shadows: List[Int]
    # Which slice of the camera's depth each directional light lights, or
    # `ShadowCascade.none()` for one that lights every depth. See
    # `direction_through`.
    var cascades: List[ShadowCascade]
    # The pictures the spot lights project this frame, and which of them
    # each spot light carries, or -1 for none. See `lights.shadow`.
    var spot_maps: List[SpotLightMap]
    var spot_map_slots: List[Int]
    # The beams of the IES spot lights and the projectors this frame, and
    # which of them each spot light takes, or -1 for a cone. See
    # `lights.spot_profile`.
    var spot_profiles: List[SpotProfile]
    var spot_profile_slots: List[Int]
    # The boxes of light probes that add to the ambient term, their
    # intensities already multiplied in. The first box that holds a surface
    # lights it. See `lights.light_probe_grid.ordered_grids`.
    var grids: List[LightProbeGrid]
    # One entry per rect area light, parallel lists: where its center is,
    # from the center to the middle of a side and of the other side, in
    # world space, and what it carries. Read only by a physical surface;
    # see `lights.ltc`.
    var rect_positions: List[Vector3]
    var rect_half_widths: List[Vector3]
    var rect_half_heights: List[Vector3]
    var rect_radiances: List[FloatColor]
    # The LTC tables a rect area light is evaluated with, or none, which
    # is refused when there is such a light.
    var ltc: LtcTables

    def __init__(
        out self,
        scene: Scene,
        visible: Layers = Layers.all(),
        eye: Vector3 = Vector3(0, 0, 0),
        toward_eye: Vector3 = PERSPECTIVE_VIEW,
        up: Vector3 = Vector3(0, 1, 0),
        var shadows: List[ShadowMap] = List[ShadowMap](),
        var ltc: LtcTables = LtcTables(),
        var spot_maps: List[SpotLightMap] = List[SpotLightMap](),
        back: Vector3 = Vector3(0, 0, 1),
        chosen: LightMask = ALL_LIGHTS,
        var profiles: List[SpotProfile] = List[SpotProfile](),
        probe_grids: List[LightProbeGrid] = List[LightProbeGrid](),
    ) raises:
        """Resolve a scene's lights against the world transforms it holds.

        Resolved once per frame for one camera: a light on a layer the
        camera does not watch is left out here, as three.js's
        `projectObject` leaves it out of the frame's light list, so a mesh
        the camera draws is lit by exactly the lights the camera sees.

        Args:
            scene: The transform hierarchy, already updated, and the lights
                added to it.
            visible: The layers to take lights from, a camera's
                `visible_layers`. Every layer, the default, resolves every
                light in the scene.
            eye: Where the camera is, in world space. Only a `PHONG`
                material reads it, for the direction its highlight is
                measured along. `Renderer.render` passes the camera's own
                position; the origin, the default, is what a scene with no
                Phong surface wants.
            toward_eye: The one direction toward that camera, for a camera
                whose rays run parallel, or `PERSPECTIVE_VIEW`, the
                default, for one whose rays converge. `Renderer.render`
                passes `toward_camera`, which asks the camera's own
                projection. Normalized here, so a caller need not.
            up: Which way is up for that camera, in world space. Matcaps,
                volume rectangle lights, and normal attachments use it to
                reach view space. `Renderer.render` passes `camera_up`.
                World up is the default. Normalized here.
            shadows: The shadow maps drawn this frame, each naming the
                light that drew it; `Renderer.shadow_maps` builds them.
                None by default, which lights every surface in full.
            ltc: The tables a rect area light is evaluated with,
                `lights.ltc.load_ltc_tables`. None by default, which is
                refused only when the scene holds such a light.
            spot_maps: The pictures the spot lights project this frame,
                each naming its light; `Renderer.spot_light_maps` builds
                them. None by default, which leaves every light's color
                as it is.
            back: Which way is back for that camera, in world space: its
                view space +z axis. Volume rectangle lights and a render
                target's normal attachment read it with `up` to reach view
                space. `Renderer.render_into` passes `camera_back`. World
                +z, the default, is an unturned camera. Normalized here.
            chosen: Which of the scene's lights to take, by their places:
                a material's `lights`, three.js's `lightsNode`. Every
                light, the default.
            profiles: The beams of the IES spot lights and the
                projectors, each naming its light;
                `Renderer.spot_profiles` builds them. None by default,
                which is refused only when the scene holds such a light.
            probe_grids: Boxes of light probes, three.js's
                `LightProbeGrid`. One of them adds to the ambient term at
                each surface. None by default.

        Raises:
            Error: If a light's numbers are refused by `Light.validate`,
                whatever layer it is on; a light names a node or a target
                the scene does not have; a light's kind
                is none of the seven; a shadow map's type is none of the
                four; a shadow map names a light that
                is not there, or one that is not directional, point or
                spot, or a point light's map is not a cube or another
                light's is; a spot light map names a light that is not
                there or is not a spot light; or the scene holds a rect
                area light and no LTC tables were given; a spot profile
                names a light that is not there or that is not a spot of
                its shape; an IES spot light with a map or a projector
                has no profile; or the probe grid is not empty and is
                refused by `LightProbeGrid.validate`.
        """
        self.eye = eye
        # Normalized here rather than at every fragment, and left alone when
        # it is the zero vector that means a converging view.
        self.toward_eye = toward_eye
        if self.toward_eye.length() != 0:
            self.toward_eye.normalize()
        # Normalized here rather than at every fragment, as `toward_eye` is.
        # A zero vector is left alone: it names no frame, and `matcap_uv`
        # answers the middle of the image for one.
        self.up = up
        if self.up.length() != 0:
            self.up.normalize()
        # Normalized as `up` is, and a zero vector left alone for the same
        # reason: it names no frame, and turns every normal to zero.
        self.back = back
        if self.back.length() != 0:
            self.back.normalize()
        self.ambient = FloatColor(0.0, 0.0, 0.0, 1.0)
        self.probe = SphericalHarmonics3()
        self.scale = RECIPROCAL_PI
        self.directions = List[Vector3]()
        self.radiances = List[FloatColor]()
        self.positions = List[Vector3]()
        self.point_radiances = List[FloatColor]()
        self.decays = List[Float32]()
        self.cutoffs = List[Float32]()
        self.sky_directions = List[Vector3]()
        self.skies = List[FloatColor]()
        self.grounds = List[FloatColor]()
        self.spot_positions = List[Vector3]()
        self.spot_directions = List[Vector3]()
        self.spot_radiances = List[FloatColor]()
        self.spot_decays = List[Float32]()
        self.spot_cutoffs = List[Float32]()
        self.cone_cosines = List[Float32]()
        self.penumbra_cosines = List[Float32]()
        self.shadows = shadows^
        self.direction_shadows = List[Int]()
        self.point_shadows = List[Int]()
        self.spot_shadows = List[Int]()
        self.cascades = List[ShadowCascade]()
        self.spot_maps = spot_maps^
        self.spot_map_slots = List[Int]()
        self.rect_positions = List[Vector3]()
        self.rect_half_widths = List[Vector3]()
        self.rect_half_heights = List[Vector3]()
        self.rect_radiances = List[FloatColor]()
        self.ltc = ltc^
        self.spot_profiles = profiles^
        self.spot_profile_slots = List[Int]()
        self.grids = ordered_grids(probe_grids)
        for slot in range(len(self.spot_profiles)):
            var owner = self.spot_profiles[slot].light
            require_index_in_count(
                owner,
                len(scene.lights),
                "A spot profile names a light that is not there",
            )
            ref shaped = scene.lights[owner]
            if (
                shaped.kind != SPOT
                or shaped.spot_shape != self.spot_profiles[slot].shape
            ):
                raise Error(
                    "A spot profile names a light that is not a spot of its"
                    " shape"
                )
        for slot in range(len(self.shadows)):
            var owner = self.shadows[slot].light
            require_shadow_light(owner, len(scene.lights))
            require_shadow_type(self.shadows[slot].shadow_type)
            var kind = scene.lights[owner].kind
            if kind != DIRECTIONAL and kind != POINT and kind != SPOT:
                raise Error(
                    "A shadow map names a light that cannot cast: only a"
                    " directional, a point or a spot light draws one"
                )
            if self.shadows[slot].cube != (kind == POINT):
                raise Error(
                    "A point light's shadow must be a cube, and only a point"
                    " light's can be"
                )
        for slot in range(len(self.spot_maps)):
            var owner = self.spot_maps[slot].light
            require_index_in_count(
                owner,
                len(scene.lights),
                "A spot light map names a light that is not there",
            )
            if scene.lights[owner].kind != SPOT:
                raise Error("A spot light map names a light that is not a spot")
        for index in range(len(scene.lights)):
            ref light = scene.lights[index]
            # Asked of every light, on the camera's layers or not: the
            # fields are open, a light in a persistent scene is there to
            # be edited, and a wrong light is a wrong asset rather than a
            # wrong frame.
            light.validate()
            if not light.layers.test(visible):
                continue
            if not scene.light_shown(light):
                continue
            # A material that names its lights is lit by those alone,
            # three.js's `lightsNode`.
            if not chosen.includes(index):
                continue
            if light.kind == AMBIENT:
                var fill = light.radiance()
                self.ambient = _add_rgb(self.ambient, rgb_channels(fill))
            elif light.kind == LIGHT_PROBE:
                # Summed as three.js sums them: each coefficient times the
                # probe's intensity, the color unread.
                self.probe.add_scaled(light.sh, light.intensity)
            elif light.kind == DIRECTIONAL:
                # Where the node ended up after every transform above it,
                # seen from what it shines at.
                var pointing = scene.world_position(
                    light.node
                ) - light_target_position(scene, light)
                # A node on its target leaves a zero direction, as three.js's
                # `normalize` leaves it. Every surface then meets the light
                # edge-on: a dot product of zero, as three.js's shader gets.
                pointing.normalize()
                self.directions.append(pointing)
                self.radiances.append(light.radiance())
                self.direction_shadows.append(self._shadow_of(index))
                self.cascades.append(light.cascade)
            elif light.kind == POINT:
                # Its node's position is the answer itself, and the origin
                # is as good a place for a bulb as any.
                self.positions.append(scene.world_position(light.node))
                self.point_radiances.append(light.radiance())
                self.decays.append(light.decay)
                self.cutoffs.append(light.distance)
                self.point_shadows.append(self._shadow_of(index))
            elif light.kind == HEMISPHERE:
                # Which way the sky is: the node's position seen from the
                # origin, as three.js reads it off the light's world matrix.
                # A node at the origin leaves a zero direction, as in
                # three.js, and every surface then takes half sky and half
                # ground.
                var up = scene.world_position(light.node)
                up.normalize()
                self.sky_directions.append(up)
                self.skies.append(light.radiance())
                self.grounds.append(light.ground_radiance())
            elif light.kind == SPOT:
                var at = scene.world_position(light.node)
                # From the target toward the bulb, as three.js holds it.
                # A node on its target leaves a zero axis, as in three.js:
                # every surface is then at a right angle to it.
                var axis = at - light_target_position(scene, light)
                axis.normalize()
                self.spot_positions.append(at)
                self.spot_directions.append(axis)
                self.spot_radiances.append(light.radiance())
                self.spot_decays.append(light.decay)
                self.spot_cutoffs.append(light.distance)
                # The cone as three.js's `coneCos` and `penumbraCos`: the
                # rim, and where the rim starts to soften, as cosines so
                # the fragment compares a dot product and takes no arc.
                self.spot_shadows.append(self._shadow_of(index))
                self.spot_map_slots.append(self._map_of(index))
                var profile = self._profile_of(index)
                if profile < 0 and needs_profile(light):
                    raise Error(
                        "An IES spot light or a projector needs its profile:"
                        " pass Renderer.spot_profiles as `profiles`"
                    )
                self.spot_profile_slots.append(profile)
                self.cone_cosines.append(cos(light.angle.value))
                self.penumbra_cosines.append(
                    cos(light.angle.value * (1 - light.penumbra))
                )
            elif light.kind == RECT_AREA:
                # The rectangle's center, and its half width and half
                # height turned by its node's world matrix. three.js takes
                # only the rotation, by `extractRotation`, so the node's
                # scale does not change the rectangle: `width` and `height`
                # are its size. Each axis is the matrix's axis column made
                # unit length, which is what `extractRotation` makes it; an
                # axis scaled to zero stays zero, a rectangle with no area.
                if not self.ltc.is_loaded():
                    raise Error(
                        "A rect area light needs the LTC tables: load them"
                        " with lights.ltc.load_ltc_tables and hand them to"
                        " the renderer with set_ltc_tables"
                    )
                var placed = scene.world_matrix(light.node)
                self.rect_positions.append(scene.world_position(light.node))
                var across = placed.transform_direction(Vector3(1, 0, 0))
                across.normalize()
                var along = placed.transform_direction(Vector3(0, 1, 0))
                along.normalize()
                self.rect_half_widths.append(
                    across * (light.width.to(METER) * 0.5)
                )
                self.rect_half_heights.append(
                    along * (light.height.to(METER) * 0.5)
                )
                self.rect_radiances.append(light.radiance())
            else:
                # The type stops a bare integer; it does not stop
                # `LightKind(7)`, and a light that is none of the seven has
                # nothing here that knows how to evaluate it.
                raise Error("A light of an unknown kind cannot be resolved")

    def __init__(out self, *, ambient: FloatColor):
        """Create lighting with a fill term and no other lights.

        Args:
            ambient: The light arriving everywhere, already linear.
        """
        self.eye = Vector3(0, 0, 0)
        self.toward_eye = PERSPECTIVE_VIEW
        self.up = Vector3(0, 1, 0)
        self.back = Vector3(0, 0, 1)
        self.ambient = ambient
        self.probe = SphericalHarmonics3()
        self.scale = 1
        self.directions = List[Vector3]()
        self.radiances = List[FloatColor]()
        self.positions = List[Vector3]()
        self.point_radiances = List[FloatColor]()
        self.decays = List[Float32]()
        self.cutoffs = List[Float32]()
        self.sky_directions = List[Vector3]()
        self.skies = List[FloatColor]()
        self.grounds = List[FloatColor]()
        self.spot_positions = List[Vector3]()
        self.spot_directions = List[Vector3]()
        self.spot_radiances = List[FloatColor]()
        self.spot_decays = List[Float32]()
        self.spot_cutoffs = List[Float32]()
        self.cone_cosines = List[Float32]()
        self.penumbra_cosines = List[Float32]()
        self.shadows = List[ShadowMap]()
        self.direction_shadows = List[Int]()
        self.point_shadows = List[Int]()
        self.spot_shadows = List[Int]()
        self.cascades = List[ShadowCascade]()
        self.spot_maps = List[SpotLightMap]()
        self.spot_map_slots = List[Int]()
        self.rect_positions = List[Vector3]()
        self.rect_half_widths = List[Vector3]()
        self.rect_half_heights = List[Vector3]()
        self.rect_radiances = List[FloatColor]()
        self.ltc = LtcTables()
        self.spot_profiles = List[SpotProfile]()
        self.spot_profile_slots = List[Int]()
        self.grids = List[LightProbeGrid]()

    def rect_count(self) -> Int:
        """Return how many rect area lights there are."""
        return len(self.rect_positions)

    def _shadow_of(self, light: Int) -> Int:
        """Return which of the shadow maps `light` drew, or -1 for none."""
        return index_of_light(self.shadows, light)

    def _map_of(self, light: Int) -> Int:
        """Return which of the spot light maps `light` projects, or -1."""
        return index_of_light(self.spot_maps, light)

    def _profile_of(self, light: Int) -> Int:
        """Return which of the spot profiles shapes `light`, or -1."""
        return index_of_light(self.spot_profiles, light)

    def spot_attenuation(
        self, index: Int, angle_cos: Float32, position: Vector3
    ) -> Float32:
        """Return how much of one spot light's beam reaches a surface:
        three.js's `getSpotAttenuation`.

        `smoothstep` of the cone's two cosines for a plain spot light;
        the IES profile at the angle for an `IES_SPOT`; the rectangle's
        fade for a `PROJECTOR_SPOT`. See `lights.spot_profile`.

        Args:
            index: Which spot light, in the order they were resolved.
            angle_cos: The cosine of the angle between the way to the
                light and its axis.
            position: Where the surface is, in world space.

        Returns:
            From zero, outside the beam, to one.
        """
        var slot = self.spot_profile_slots[index]
        if slot < 0:
            return smoothstep(
                self.cone_cosines[index],
                self.penumbra_cosines[index],
                angle_cos,
            )
        return self.spot_profiles[slot].attenuation(
            angle_cos, position, self.penumbra_cosines[index]
        )

    def spot_tint(
        self, index: Int, position: Vector3, normal: Vector3
    ) -> Vector3:
        """Return what one spot light's color is multiplied by at a
        surface: its map's color there, three.js's `spotColor`, or one
        for a light that projects none.

        Args:
            index: Which spot light, in the order they were resolved.
            position: Where the surface is, in world space.
            normal: Its unit normal, for the map's normal bias.

        Returns:
            The red, green and blue multipliers, linear.
        """
        var slot = self.spot_map_slots[index]
        if slot < 0:
            return Vector3(1, 1, 1)
        return self.spot_maps[slot].tint(position, normal)

    def _spot_reach(
        self, index: Int, position: Vector3
    ) -> Tuple[Vector3, Float32, Float32, Float32]:
        """Return one spot light's offset, distance, divisor, and cone weight.

        The offset points from the surface to the bulb. The divisor is the
        length of that offset for an ordinary light, and one when the offset
        is already a unit direction. A surface on the bulb has distance zero.
        The cone weight is then zero, and `spot_attenuation` is not called.
        Otherwise the cone cosine is the offset's dot with the axis, divided
        by the divisor, and the weight is `spot_attenuation` of that cosine.
        That is three.js's `getSpotAttenuation`.

        Args:
            index: Which spot light, in the order they were resolved.
            position: Where the surface is, in world space.

        Returns:
            The offset, the distance, the divisor, and the cone weight.
        """
        var ray = light_vector(self.spot_positions[index], position)
        var toward = ray[0]
        var distance = ray[1]
        var direction_length = ray[2]
        if distance == 0:
            return toward, distance, direction_length, Float32(0)
        var angle_cos = (
            toward.dot(self.spot_directions[index]) / direction_length
        )
        return (
            toward,
            distance,
            direction_length,
            self.spot_attenuation(index, angle_cos, position),
        )

    def _point_weight(
        self, index: Int, normal: Vector3, position: Vector3
    ) -> Tuple[Bool, Vector3, Float32]:
        """Return whether a point light faces the surface, its offset, and
        the Lambert term times the distance falloff.

        A surface on the bulb has no direction, so it is unlit and the
        cosine is not read. Otherwise the cosine is the normal's dot with
        the offset, divided by the offset's length afterwards: the order
        the kernel uses, so the two round alike. A cosine of zero or below
        is unlit. A cosine that is not an ordered number stays, and the
        falloff still multiplies it.

        Args:
            index: Which point light, in the order they were resolved.
            normal: The surface's unit normal, in world space.
            position: Where the surface is, in world space.

        Returns:
            Whether the light faces the surface, the offset from the
            surface to the bulb, and the weighted Lambert term.
        """
        var toward, distance, direction_length = light_vector(
            self.positions[index], position
        )
        if distance == 0:
            return False, toward, Float32(0)
        var lambert = normal.dot(toward) / direction_length
        if lambert <= 0:
            return False, toward, Float32(0)
        return (
            True,
            toward,
            lambert
            * falloff(distance, self.decays[index], self.cutoffs[index]),
        )

    def _direction_weight[
        R: ShadowShape = Unshaped
    ](
        self,
        index: Int,
        normal: Vector3,
        position: Vector3,
        receives: Bool,
        shape: R,
    ) -> Tuple[Bool, Float32, Vector3]:
        """Return whether a directional light faces the surface, its Lambert
        cosine, and what its shadow lets through.

        The cosine is held at zero. A cosine of zero is unlit, and the
        shadow is not read.

        Args:
            index: Which directional light, in the order they were resolved.
            normal: The surface's unit normal, in world space.
            position: Where the surface is, in world space.
            receives: Whether shadows fall on this surface.
            shape: What the surface makes of the shadow.

        Returns:
            Whether the light faces the surface, the held cosine, and the
            shadow weight.
        """
        var lambert = max(Float32(0), normal.dot(self.directions[index]))
        if lambert == 0:
            return False, Float32(0), Vector3(0, 0, 0)
        return (
            True,
            lambert,
            self.direction_through(index, position, normal, receives, shape),
        )

    def _spot_weight[
        R: ShadowShape = Unshaped
    ](
        self,
        index: Int,
        normal: Vector3,
        position: Vector3,
        receives: Bool,
        shape: R,
    ) -> Tuple[Bool, Vector3, Float32, Vector3]:
        """Return whether a spot light faces the surface, its offset, the
        weighted Lambert term, and what its shadow lets through.

        A surface on the bulb has no direction. A surface outside the cone,
        or whose cosine is zero or below, is unlit. Otherwise the cosine is
        the normal's dot with the offset, divided by the offset's length
        afterwards, then multiplied by the cone weight and the distance
        falloff.

        Args:
            index: Which spot light, in the order they were resolved.
            normal: The surface's unit normal, in world space.
            position: Where the surface is, in world space.
            receives: Whether shadows fall on this surface.
            shape: What the surface makes of the shadow.

        Returns:
            Whether the light faces the surface, the offset from the
            surface to the bulb, the weighted Lambert term, and the shadow
            weight.
        """
        var toward, distance, direction_length, rim = self._spot_reach(
            index, position
        )
        if distance == 0:
            return False, toward, Float32(0), Vector3(0, 0, 0)
        if rim <= 0:
            return False, toward, Float32(0), Vector3(0, 0, 0)
        var lambert = normal.dot(toward) / direction_length
        if lambert <= 0:
            return False, toward, Float32(0), Vector3(0, 0, 0)
        return (
            True,
            toward,
            lambert
            * rim
            * falloff(
                distance, self.spot_decays[index], self.spot_cutoffs[index]
            ),
            self.shadow_through(
                self.spot_shadows[index], position, normal, receives, shape
            ),
        )

    def _add_hemisphere(self, total: FloatColor, normal: Vector3) -> FloatColor:
        """Add every hemisphere light's ground-to-sky mix.

        The weight is one when the surface faces the sky, zero when it
        faces the ground, and a half when it is edge-on. three.js's
        `getHemisphereLightIrradiance` mixes ground toward sky by that
        weight. A toon ramp does not step this term.

        Args:
            total: The light summed so far.
            normal: The surface's unit normal, in world space.

        Returns:
            `total` plus each hemisphere light, in index order.
        """
        var sum = total
        for index in range(len(self.sky_directions)):
            var weight = 0.5 * normal.dot(self.sky_directions[index]) + 0.5
            ref sky = self.skies[index]
            ref ground = self.grounds[index]
            sum = _add_rgb(
                sum,
                mix_delta3(rgb_channels(ground), rgb_channels(sky), weight),
            )
        return sum

    def shadow_at(
        self, slot: Int, position: Vector3, normal: Vector3, receives: Bool
    ) -> Float32:
        """Return how much of one light reaches a surface, past whatever
        stands between: one for all of it, zero for none.

        Args:
            slot: Which shadow map the light drew, or -1 for none.
            position: Where the surface is, in world space.
            normal: Its unit normal, for the map's normal bias.
            receives: Whether shadows fall on this surface at all,
                three.js's `receiveShadow`. A surface that does not
                receive is lit in full whatever the map says.

        Returns:
            The fraction of the light that arrives.
        """
        if slot < 0 or not receives:
            return 1
        return self.shadows[slot].lit(position, normal)

    def shadow_through[
        R: ShadowShape = Unshaped, single: Bool = False
    ](
        self,
        slot: Int,
        position: Vector3,
        normal: Vector3,
        receives: Bool,
        shape: R = Unshaped(),
    ) -> Vector3:
        """Return what one light's shadow lets through to a surface, per
        channel, once the surface has shaped it: `shadow_at` handed to
        `shape`, as three.js hands a light's shadow to the material's
        `receivedShadowNode`. A light that casts no shadow on the surface
        lets all of it through and is not shaped, as three.js builds no
        shadow node for it. A shadow that another pass gives the light
        multiplies the answer; see `ShadowShape.given_shadow`.

        Parameters:
            R: How the surface shapes the shadow.
            single: Whether one sample of the map answers; see
                `ShadowMap.through`.

        Args:
            slot: Which shadow map the light drew, or -1 for none.
            position: Where the surface is, in world space.
            normal: Its unit normal, for the map's normal bias.
            receives: Whether shadows fall on this surface at all.
            shape: What the surface makes of the shadow.

        Returns:
            The red, green and blue fractions of the light that arrive.
        """
        if slot < 0 or not receives:
            return Vector3(1, 1, 1)
        ref map = self.shadows[slot]
        return shape.shaped(
            map.through[single](position, normal)
        ) * shape.given_shadow(map.light)

    def direction_through[
        R: ShadowShape = Unshaped
    ](
        self,
        index: Int,
        position: Vector3,
        normal: Vector3,
        receives: Bool,
        shape: R = Unshaped(),
    ) -> Vector3:
        """Return how much of one directional light reaches a surface:
        what its shadow lets through, and for a cascade of a `CSM`, how
        much of its light and its shadow fall at the surface's depth.

        A light that is no cascade gives `shadow_through`. A cascade measures
        the surface's depth in front of the camera, `view_depth` over the
        cascade's span, and weighs the light and its shadow as
        `cascade_reach` says, or `sun_reach` or `csm_node_reach` for the
        cascade's blend.

        Args:
            index: Which directional light, in the order they were
                resolved.
            position: Where the surface is, in world space.
            normal: Its unit normal, for the map's normal bias.
            receives: Whether shadows fall on this surface at all.
            shape: What the surface makes of the shadow; see
                `shadow_through`.

        Returns:
            The red, green and blue fractions of the light that arrive.
        """
        var slot = self.direction_shadows[index]
        ref band = self.cascades[index]
        if not band.is_cascade():
            return self.shadow_through(slot, position, normal, receives, shape)
        var depth = view_depth(position, self.eye, self.back) / band.span.to(
            METER
        )
        var reach = cascade_reach(
            depth, band.start, band.end, band.last, band.fade
        )
        if band.blend == SUN_BLEND:
            reach = sun_reach(
                depth,
                band.start,
                band.ramp_end,
                band.fade_start,
                band.end,
                band.last,
            )
        if band.blend == NODE_BLEND:
            reach = csm_node_reach(
                depth - band.near, band.start, band.end, band.last, band.fade
            )
        if reach[0] == 0:
            return Vector3(0, 0, 0)
        # The reach weakens the shadow of the map and not the one another
        # pass gives, which darkens the whole light.
        var through = Vector3(1, 1, 1)
        var given = Vector3(1, 1, 1)
        if slot >= 0 and receives:
            ref map = self.shadows[slot]
            through = shape.shaped(map.through[False](position, normal))
            given = shape.given_shadow(map.light)
        return (
            Vector3(
                reach[0] * shadow_strength(through.x, reach[1]),
                reach[0] * shadow_strength(through.y, reach[1]),
                reach[0] * shadow_strength(through.z, reach[1]),
            )
            * given
        )

    def shadow_mask(self, position: Vector3, normal: Vector3) -> Float32:
        """Return how much of every shadowing light reaches a surface, the
        product over the lights that cast: three.js's `getShadowMask`,
        which a `SHADOW` material shows as transparency.

        Args:
            position: Where the surface is, in world space.
            normal: Its unit normal.

        Returns:
            One where no shadow falls, zero where every shadowing light
            is blocked.
        """
        var mask = Float32(1)
        for index in range(len(self.direction_shadows)):
            mask *= self.shadow_at(
                self.direction_shadows[index], position, normal, True
            )
        for index in range(len(self.spot_shadows)):
            mask *= self.shadow_at(
                self.spot_shadows[index], position, normal, True
            )
        for index in range(len(self.point_shadows)):
            mask *= self.shadow_at(
                self.point_shadows[index], position, normal, True
            )
        return mask

    @staticmethod
    def uniform() -> Lighting:
        """Return lighting that leaves a surface's own color alone.

        Light of one in every channel, from nowhere in particular: the
        identity for the multiply a fragment does, so a caller with no lights
        in hand gets the colors it passed in rather than black.

        The same idea as the blank texture sampling opaque white. It makes
        "no lighting" a value rather than a branch, which is what lets
        `rasterize_shaded` be called with hand-built triangles -- as the
        rasterizer's own tests do, where the question is coverage or depth and
        lights would only be noise.

        A *scene* with no lights is a different thing and really does render
        black: that is `Lighting(scene)` finding nothing, and is what no
        lights means.
        """
        return Lighting(ambient=FloatColor(1.0, 1.0, 1.0, 1.0))

    def count(self) -> Int:
        """Return how many directional lights there are."""
        return len(self.directions)

    def point_count(self) -> Int:
        """Return how many point lights there are."""
        return len(self.positions)

    def hemisphere_count(self) -> Int:
        """Return how many hemisphere lights there are."""
        return len(self.sky_directions)

    def spot_count(self) -> Int:
        """Return how many spot lights there are."""
        return len(self.spot_positions)

    def intensity_at[
        R: ShadowShape = Unshaped
    ](
        self,
        normal: Vector3,
        position: Vector3,
        receives: Bool = True,
        shape: R = Unshaped(),
    ) -> FloatColor:
        """Return how much light of each color reaches a surface here.

        The surface's own color is not in it: this is the light arriving,
        and multiplying by what the surface reflects is the caller's step.
        Split out because a fragment already holds its color in linear form
        and has no byte to decode, and because the GPU kernel computes exactly
        this and must compute it the same way.

        Lambert per light -- how much a surface catches falls off with the
        cosine of the angle it is turned through -- summed, plus the ambient
        term. A point light's Lambert term is taken against the direction
        from *this* surface to the bulb, and scaled by `falloff`. A
        hemisphere light adds its ground and sky mixed by how far the surface
        is turned toward the sky, with no cutoff. A spot light is a point
        light scaled by how far inside its cone the surface lies.

        The kinds are summed in this order on both backends, because
        floating-point addition is not associative and the parity tests ask
        for the same bits.

        Args:
            normal: The surface's unit normal, in world space.
            position: Where the surface is, in world space. Only a point or
                spot light reads it: how far away the bulb is, and in which
                direction, depends on where you stand, which is the one
                thing a directional light does not have.
            receives: Whether the lights' shadows fall on this surface;
                see `shadow_at`. A light that casts is scaled by what its
                map lets through, as three.js scales `directLight.color`.
            shape: What the surface makes of each light's shadow, three.js's
                `receivedShadowNode`; the shadow as it falls by default.

        Returns:
            The arriving light, linear. Alpha is not light and stays at one.
        """
        var total = self.ambient_at(normal, position)
        for index in range(len(self.directions)):
            var lit, lambert, through = self._direction_weight(
                index, normal, position, receives, shape
            )
            if not lit:
                continue
            ref light = self.radiances[index]
            total = _add_rgb(total, rgb_channels(light) * (through * lambert))
        for index in range(len(self.positions)):
            var lit, _, bare = self._point_weight(index, normal, position)
            if not lit:
                continue
            var through = self.shadow_through(
                self.point_shadows[index], position, normal, receives, shape
            )
            ref bulb = self.point_radiances[index]
            total = _add_rgb(total, rgb_channels(bulb) * (through * bare))
        total = self._add_hemisphere(total, normal)
        for index in range(len(self.spot_positions)):
            var lit, _, bare, through = self._spot_weight(
                index, normal, position, receives, shape
            )
            if not lit:
                continue
            ref bulb = self.spot_radiances[index]
            var tint = self.spot_tint(index, position, normal)
            total = _add_rgb(
                total, (rgb_channels(bulb) * tint) * (through * bare)
            )
        return total.scaled(self.scale)

    def toon_at[
        R: ShadowShape = Unshaped
    ](
        self,
        normal: Vector3,
        position: Vector3,
        ramp: List[Float32],
        receives: Bool = True,
        shape: R = Unshaped(),
        steps: SurfaceSteps = SurfaceSteps(),
    ) -> FloatColor:
        """Return how much light of each color reaches a `TOON` surface here.

        `intensity_at` with every cosine read off a ramp, three.js's
        `RE_Direct_Toon`. The lights that have a direction are stepped;
        the ambient term and the hemisphere lights are not, because
        three.js reflects those through `RE_IndirectDiffuse` and a ramp is
        a direct term. The kinds are summed in the same order as there, so
        the two methods round alike wherever they agree.

        **A light that the surface is turned away from still counts.** The
        ramp is read at `dot(N, L) * 0.5 + 0.5`, which has no zero to clamp
        at, so a lamp behind the surface reads the ramp's left end. That is
        what keeps a toon surface flat on its shaded side instead of black.
        A point or spot light is still cut off by distance and by its cone,
        because three.js's `directLight.visible` is false there.

        Separate from `intensity_at` rather than folded into it, for the
        reason `specular_at` is separate: a `LAMBERT` surface pays nothing
        for a ramp it has not got, and every number already asserted of
        `intensity_at` stays where it was.

        Args:
            normal: The surface's unit normal, in world space.
            position: Where the surface is, in world space. Only a point or
                spot light reads it.
            ramp: The tones of the material's gradient map, left to right,
                or empty for three.js's two-tone fallback.
            receives: Whether the lights' shadows fall on this surface;
                see `shadow_at`.
            shape: What the surface makes of each light's shadow, three.js's
                `receivedShadowNode`; the shadow as it falls by default.
            steps: The surface at the fragment's pixel and at the two
                pixels beside it, which the fallback ramp's edge is
                antialiased over: three.js's `fwidth(coord)`. The default
                holds nothing and keeps the edge hard. A gradient map
                does not read it.

        Returns:
            The arriving light, linear. Alpha is not light and stays at one.
        """
        var total = self.ambient_at(normal, position)
        for index in range(len(self.directions)):
            var tone = toon_tone(
                normal.dot(self.directions[index]),
                ramp,
                toon_width_along(steps, self.directions[index]),
            )
            var through = self.direction_through(
                index, position, normal, receives, shape
            )
            ref light = self.radiances[index]
            total = _add_rgb(total, rgb_channels(light) * (through * tone))
        for index in range(len(self.positions)):
            var toward, distance, direction_length = light_vector(
                self.positions[index], position
            )
            # A surface exactly on the bulb has no direction to be lit from.
            if distance == 0:
                continue
            var cosine = normal.dot(toward) / direction_length
            var tone = toon_tone(
                cosine,
                ramp,
                toon_width_toward(
                    steps, self.positions[index], toon_coord(cosine)
                ),
            )
            var bare = tone * falloff(
                distance, self.decays[index], self.cutoffs[index]
            )
            var through = self.shadow_through(
                self.point_shadows[index], position, normal, receives, shape
            )
            ref bulb = self.point_radiances[index]
            total = _add_rgb(total, rgb_channels(bulb) * (through * bare))
        # Indirect, so it is not stepped: the same sum as `intensity_at`.
        total = self._add_hemisphere(total, normal)
        for index in range(len(self.spot_positions)):
            var toward, distance, direction_length, rim = self._spot_reach(
                index, position
            )
            if distance == 0:
                continue
            if rim <= 0:
                continue
            var cosine = normal.dot(toward) / direction_length
            var tone = toon_tone(
                cosine,
                ramp,
                toon_width_toward(
                    steps, self.spot_positions[index], toon_coord(cosine)
                ),
            )
            var bare = (
                tone
                * rim
                * falloff(
                    distance, self.spot_decays[index], self.spot_cutoffs[index]
                )
            )
            var through = self.shadow_through(
                self.spot_shadows[index], position, normal, receives, shape
            )
            ref bulb = self.spot_radiances[index]
            var tint = self.spot_tint(index, position, normal)
            total = _add_rgb(
                total, (rgb_channels(bulb) * tint) * (through * bare)
            )
        return total.scaled(self.scale)

    def specular_at[
        R: ShadowShape = Unshaped
    ](
        self,
        normal: Vector3,
        position: Vector3,
        specular: Vector3,
        shininess: Float32,
        receives: Bool = True,
        shape: R = Unshaped(),
    ) -> FloatColor:
        """Return the highlight a `PHONG` surface here sends to the camera.

        The specular half of three.js's `RE_Direct_BlinnPhong`, summed over
        the lights that have a direction. An ambient light has none, and a
        hemisphere light is an ambient term with a gradient, so neither
        makes a highlight; three.js reflects both through
        `RE_IndirectDiffuse` and nothing else.

        Separate from `intensity_at` rather than folded into it, so that a
        `LAMBERT` surface pays nothing for a term it has not got and every
        number this project already asserts stays where it was. The kinds
        are summed in the same fixed order, for the same reason.

        The surface's own color is not in it. A highlight is light bouncing
        off the surface rather than coming out of it, so the material's
        `specular` tints it and its `color` does not -- which is why a red
        plastic ball has a white highlight.

        Args:
            normal: The surface's unit normal, in world space.
            position: Where the surface is, in world space.
            specular: How much the surface reflects per channel, linear.
            shininess: How tight the highlight is.
            receives: Whether the lights' shadows fall on this surface;
                see `shadow_at`.
            shape: What the surface makes of each light's shadow, three.js's
                `receivedShadowNode`; the shadow as it falls by default.

        Returns:
            The reflected light, linear. Alpha is not light and stays at one.
        """
        # Which way the camera lies from here: one fixed direction under a
        # parallel projection, and the way to `eye` under a converging one.
        var toward_eye = toward_eye_at(self.eye, self.toward_eye, position)
        # A surface exactly at a converging camera has no direction to be
        # seen along.
        if toward_eye.length() == 0:
            return FloatColor(0.0, 0.0, 0.0, 1.0)
        var sum = Vector3(0, 0, 0)
        for index in range(len(self.directions)):
            var lit, lambert, through = self._direction_weight(
                index, normal, position, receives, shape
            )
            if not lit:
                continue
            var sent = blinn_phong(
                self.directions[index],
                toward_eye,
                normal,
                specular,
                shininess,
            )
            ref light = self.radiances[index]
            sum = sum + (rgb_channels(light) * (through * lambert)) * sent
        for index in range(len(self.positions)):
            var lit, toward, bare = self._point_weight(index, normal, position)
            if not lit:
                continue
            var through = self.shadow_through(
                self.point_shadows[index], position, normal, receives, shape
            )
            toward.normalize()
            var sent = blinn_phong(
                toward, toward_eye, normal, specular, shininess
            )
            ref bulb = self.point_radiances[index]
            sum = sum + (rgb_channels(bulb) * (through * bare)) * sent
        for index in range(len(self.spot_positions)):
            var lit, toward, bare, through = self._spot_weight(
                index, normal, position, receives, shape
            )
            if not lit:
                continue
            toward.normalize()
            var sent = blinn_phong(
                toward, toward_eye, normal, specular, shininess
            )
            ref bulb = self.spot_radiances[index]
            var tint = self.spot_tint(index, position, normal)
            sum = sum + ((rgb_channels(bulb) * tint) * (through * bare)) * sent
        return _opaque(sum).scaled(self.scale)

    def ambient_at(self, normal: Vector3, position: Vector3) -> FloatColor:
        """Return the ambient term, the light probes' irradiance and the
        probe grid's at a surface, before the scale: three.js's
        `getAmbientLightIrradiance` plus `getLightProbeIrradiance`, plus
        its `LightProbeGrid`.

        The first thing each sum here starts from, and the kernel's
        `_ambient_at` starts from the same numbers: the probes' nine terms
        summed in index order by `SphericalHarmonics3.get_irradiance_at`,
        added to the ambient color, and then the grid's blend at the
        position, taken the same way.

        Args:
            normal: The surface's unit normal, in world space.
            position: Where the surface is, in world space. Only the
                probe grid reads it.

        Returns:
            The light, linear and unscaled. Alpha is one.
        """
        var lift = self.probe.get_irradiance_at(normal)
        var total = _add_rgb(self.ambient, lift)
        for index in range(len(self.grids)):
            if self.grids[index].holds(position, normal):
                var grid = self.grids[index].irradiance_at(position, normal)
                return _add_rgb(total, grid)
        return total

    def scattered_at[
        R: ShadowShape = Unshaped
    ](
        self,
        normal: Vector3,
        position: Vector3,
        distortion: Float32,
        power: Float32,
        scale: Float32,
        ambient: Float32,
        receives: Bool = True,
        shape: R = Unshaped(),
    ) -> FloatColor:
        """Return the light that shows through a surface from behind:
        three.js's `RE_Direct_Scattering`, summed over the lights with a
        direction, each its `scattering_through` times its color as it
        reaches here, shadowed and in its cone. The surface's thickness,
        color and attenuation multiply it after. Not scaled: three.js adds
        it to the direct diffuse light, not through `BRDF_Lambert`. Summed
        in the order `specular_at` sums.

        Args:
            normal: The surface's unit normal, in world space.
            position: Where the surface is, in world space.
            distortion: How far the normal bends the way to the light.
            power: How tight the light through is.
            scale: How bright it is.
            ambient: Light through from every side.
            receives: Whether the lights' shadows fall on this surface.
            shape: What the surface makes of each light's shadow, three.js's
                `receivedShadowNode`; the shadow as it falls by default.

        Returns:
            The light through, linear. Alpha is one.
        """
        var toward_eye = toward_eye_at(self.eye, self.toward_eye, position)
        if toward_eye.length() == 0:
            return FloatColor(0.0, 0.0, 0.0, 1.0)
        var sum = Vector3(0, 0, 0)
        for index in range(len(self.directions)):
            var sent = scattering_through(
                self.directions[index],
                normal,
                toward_eye,
                distortion,
                power,
                scale,
                ambient,
            )
            var shadowed = self.direction_through(
                index, position, normal, receives, shape
            )
            ref light = self.radiances[index]
            sum = sum + rgb_channels(light) * (shadowed * sent)
        for index in range(len(self.positions)):
            var toward, distance, _ = light_vector(
                self.positions[index], position
            )
            if distance == 0:
                continue
            var bare = falloff(
                distance, self.decays[index], self.cutoffs[index]
            )
            var shadowed = self.shadow_through(
                self.point_shadows[index], position, normal, receives, shape
            )
            toward.normalize()
            var sent = scattering_through(
                toward,
                normal,
                toward_eye,
                distortion,
                power,
                scale,
                ambient,
            )
            ref bulb = self.point_radiances[index]
            sum = sum + rgb_channels(bulb) * ((shadowed * bare) * sent)
        for index in range(len(self.spot_positions)):
            var toward, distance, _, rim = self._spot_reach(index, position)
            if distance == 0:
                continue
            if rim <= 0:
                continue
            var bare = rim * falloff(
                distance, self.spot_decays[index], self.spot_cutoffs[index]
            )
            var shadowed = self.shadow_through(
                self.spot_shadows[index], position, normal, receives, shape
            )
            toward.normalize()
            var sent = scattering_through(
                toward,
                normal,
                toward_eye,
                distortion,
                power,
                scale,
                ambient,
            )
            ref bulb = self.spot_radiances[index]
            var tint = self.spot_tint(index, position, normal)
            sum = sum + (rgb_channels(bulb) * tint) * ((shadowed * bare) * sent)
        return _opaque(sum)

    def volume_light_at(
        self,
        position: Vector3,
        normal: Vector3,
        receives: Bool,
        way: Vector3 = Vector3(0, 0, 0),
        anisotropy: Float32 = 0,
    ) -> Vector3:
        """Return the light that one step of a volume's ray gathers:
        three.js's `VolumetricLightingModel.direct`, summed over
        the point, spot, and rectangle lights. A directional light has no
        distance and adds nothing, as three.js skips it. A spot light adds
        nothing at its own position, where it has no direction. Point and
        spot lights are `shadowed_twice`, not scaled, by one sample of
        their map, and weighed by `henyey_greenstein`. Spots use their cone,
        IES profile or projector frame at the ray step, as surfaces do.
        Rectangle lights use the volume LTC form factor in view space
        and raise their radiance times that factor to the power 1.5.

        Args:
            position: Where the step is, in world space.
            normal: The unit normal of the surface the ray starts from, for
                the shadow maps' normal bias.
            receives: Whether the lights' shadows fall on the volume.
            way: The unit direction the camera looks along through the
                fragment.
            anisotropy: How far the light scatters forward, or backward
                below zero. A rectangle's light does not read it.

        Returns:
            The light, linear.
        """
        var total = Vector3(0, 0, 0)
        for index in range(len(self.positions)):
            # A step on the bulb is lit by `falloff`'s floor, as three.js's
            # `getDistanceAttenuation` lights it: no direction is read.
            var toward, distance, divisor = light_vector(
                self.positions[index], position
            )
            ref bulb = self.point_radiances[index]
            total = total + shadowed_twice(
                rgb_channels(bulb)
                * phase_toward(toward, divisor, way, anisotropy),
                falloff(distance, self.decays[index], self.cutoffs[index]),
                self.shadow_through[single=True](
                    self.point_shadows[index], position, normal, receives
                ),
            )
        for index in range(len(self.spot_positions)):
            var toward, distance, divisor, rim = self._spot_reach(
                index, position
            )
            if distance == 0:
                continue
            if rim <= 0:
                continue
            ref bulb = self.spot_radiances[index]
            var tint = self.spot_tint(index, position, normal)
            total = total + shadowed_twice(
                rgb_channels(bulb)
                * tint
                * phase_toward(toward, divisor, way, anisotropy),
                rim
                * falloff(
                    distance, self.spot_decays[index], self.spot_cutoffs[index]
                ),
                self.shadow_through[single=True](
                    self.spot_shadows[index], position, normal, receives
                ),
            )
        for index in range(len(self.rect_positions)):
            ref glow = self.rect_radiances[index]
            total = total + rect_volume_light(
                position,
                self.rect_positions[index],
                self.rect_half_widths[index],
                self.rect_half_heights[index],
                rgb_channels(glow),
                self.up,
                self.back,
            )
        return total

    def direct_at(self, normal: Vector3, position: Vector3) -> FloatColor:
        """Return the light with a direction reaching a surface here, with
        no shadow and no spot light's map: three.js's `GouraudShader`
        vertex, `vLightFront`. The point lights, the spot lights and the
        directional lights, in three.js's order, each Lambert by its cosine
        and the point and spot lights by their falloff and cone, then
        scaled as `intensity_at` scales.

        Args:
            normal: The surface's unit normal, in world space.
            position: Where the surface is, in world space.

        Returns:
            The arriving light, linear. Alpha is one.
        """
        var total = FloatColor(0.0, 0.0, 0.0, 1.0)
        for index in range(len(self.positions)):
            var lit, _, reach = self._point_weight(index, normal, position)
            if not lit:
                continue
            ref bulb = self.point_radiances[index]
            total = _add_rgb(total, rgb_channels(bulb) * reach)
        for index in range(len(self.spot_positions)):
            var toward, distance, direction_length, rim = self._spot_reach(
                index, position
            )
            if distance == 0:
                continue
            var lambert = normal.dot(toward) / direction_length
            if rim <= 0 or lambert <= 0:
                continue
            var reach = (
                lambert
                * rim
                * falloff(
                    distance, self.spot_decays[index], self.spot_cutoffs[index]
                )
            )
            ref bulb = self.spot_radiances[index]
            total = _add_rgb(total, rgb_channels(bulb) * reach)
        for index in range(len(self.directions)):
            var lambert = max(Float32(0), normal.dot(self.directions[index]))
            ref light = self.radiances[index]
            total = _add_rgb(total, rgb_channels(light) * lambert)
        return total.scaled(self.scale)

    def indirect_at(self, normal: Vector3, position: Vector3) -> FloatColor:
        """Return the light with no direction reaching a surface here: the
        ambient term, the light probes and the hemisphere lights, three.js's
        `irradiance` in `lights_fragment_begin`.

        The half of `intensity_at` that a physical surface scatters through
        its diffuse color alone: three.js's `RE_IndirectDiffuse_Physical`.
        The lights with a direction go through `physical_at` instead, where
        they make a lobe as well. Summed in the order `intensity_at` sums
        the same kinds, and scaled once, as there.

        Args:
            normal: The surface's unit normal, in world space.
            position: Where the surface is, in world space. Only the
                probe grid reads it.

        Returns:
            The arriving light, linear. Alpha is not light and stays at one.
        """
        var total = self._add_hemisphere(
            self.ambient_at(normal, position), normal
        )
        return total.scaled(self.scale)

    def radiance_at(
        self,
        look: Vector3,
        look_x: Vector3,
        look_y: Vector3,
        roughness: Float32,
    ) -> Vector3:
        """Return what a rough reflection sees of the ambient and the
        hemisphere lights: three.js r188's `getIndirectLightRadiance`.

        A physical surface reflects these lights as a distant environment.
        The ambient light is the same in every direction. A hemisphere
        light is a sky and a ground, blurred by the roughness; see
        `hemisphere_radiance_weight`. The light probes and the probe grid
        are not in the sum, as they are not in three.js's.

        Args:
            look: The direction to look, `rough_reflection` of the eye.
            look_x: The same direction one pixel across.
            look_y: The same direction one pixel up.
            roughness: The floored roughness.

        Returns:
            The radiance, linear and scaled.
        """
        var total = rgb_channels(self.ambient)
        for index in range(len(self.sky_directions)):
            ref up = self.sky_directions[index]
            var along = look.dot(up)
            var weight = hemisphere_radiance_weight(
                along, look_x.dot(up) - along, look_y.dot(up) - along, roughness
            )
            ref sky = self.skies[index]
            ref ground = self.grounds[index]
            total = total + mix_delta3(
                rgb_channels(ground), rgb_channels(sky), weight
            )
        return total * self.scale

    def physical_at[
        R: ShadowShape = Unshaped
    ](
        self,
        normal: Vector3,
        coat_normal: Vector3,
        position: Vector3,
        surface: PhysicalSurface,
        roughness: Float32,
        clearcoat: Float32,
        clearcoat_roughness: Float32,
        receives: Bool = True,
        layers: PhysicalLayers = PhysicalLayers(),
        shape: R = Unshaped(),
    ) -> Reflected:
        """Return what a physical surface here sends to the camera from the
        lights that have a direction: three.js's `RE_Direct_Physical`,
        summed over them.

        Each light's irradiance, its radiance times the Lambert cosine,
        scatters through the diffuse color and reflects through `ggx` on
        the surface's normal; with a clear coat it reflects once more, on
        the coat's own normal, which is the surface's before any map
        perturbed it. The kinds are summed in the order `specular_at` sums
        them, for the reason given there, and scaled once at the end.

        Args:
            normal: The surface's unit normal, in world space, after any
                normal or bump map.
            coat_normal: The unperturbed unit normal the clear coat lies
                on. Read only when `clearcoat` is above zero.
            position: Where the surface is, in world space.
            surface: Its three colors, from `physical_surface`.
            roughness: Its floored roughness.
            clearcoat: How much clear coat there is; zero for none.
            clearcoat_roughness: The coat's floored roughness.
            receives: Whether the lights' shadows fall on this surface;
                see `shadow_at`.
            layers: The fragment's sheen, film and stretch; see
                `lights.physical_layers`. A rectangle of light reads none of them,
                as three.js's `RE_Direct_RectArea_Physical` reads none.
            shape: What the surface makes of each light's shadow, three.js's
                `receivedShadowNode`; the shadow as it falls by default.

        Returns:
            The diffuse, specular, clear coat and sheen sums, linear, each
            scaled.
        """
        var none = Reflected(
            Vector3(0, 0, 0), Vector3(0, 0, 0), Vector3(0, 0, 0)
        )
        var toward_eye = toward_eye_at(self.eye, self.toward_eye, position)
        if toward_eye.length() == 0:
            return none
        var sum = none
        for index in range(len(self.directions)):
            var lambert, coat_lambert = light_cosines(
                normal,
                self.directions[index],
                coat_normal,
                clearcoat,
                Float32(1),
            )
            if lambert == 0 and coat_lambert == 0:
                continue
            ref light = self.radiances[index]
            var through = self.direction_through(
                index, position, normal, receives, shape
            )
            sum = physical_light(
                sum,
                rgb_channels(light) * through,
                lambert,
                coat_lambert,
                self.directions[index],
                toward_eye,
                normal,
                coat_normal,
                surface,
                roughness,
                clearcoat_roughness,
                layers,
            )
        for index in range(len(self.positions)):
            var toward, distance, direction_length = light_vector(
                self.positions[index], position
            )
            if distance == 0:
                continue
            var lambert, coat_lambert = light_cosines(
                normal, toward, coat_normal, clearcoat, direction_length
            )
            if lambert == 0 and coat_lambert == 0:
                continue
            var bare = falloff(
                distance, self.decays[index], self.cutoffs[index]
            )
            var through = self.shadow_through(
                self.point_shadows[index], position, normal, receives, shape
            )
            toward.normalize()
            ref bulb = self.point_radiances[index]
            sum = physical_light(
                sum,
                rgb_channels(bulb) * (through * bare),
                lambert,
                coat_lambert,
                toward,
                toward_eye,
                normal,
                coat_normal,
                surface,
                roughness,
                clearcoat_roughness,
                layers,
            )
        for index in range(len(self.spot_positions)):
            var toward, distance, direction_length, rim = self._spot_reach(
                index, position
            )
            if distance == 0:
                continue
            if rim <= 0:
                continue
            var lambert, coat_lambert = light_cosines(
                normal, toward, coat_normal, clearcoat, direction_length
            )
            if lambert == 0 and coat_lambert == 0:
                continue
            var bare = rim * falloff(
                distance, self.spot_decays[index], self.spot_cutoffs[index]
            )
            var through = self.shadow_through(
                self.spot_shadows[index], position, normal, receives, shape
            )
            toward.normalize()
            ref bulb = self.spot_radiances[index]
            var tint = self.spot_tint(index, position, normal)
            sum = physical_light(
                sum,
                (rgb_channels(bulb) * tint) * (through * bare),
                lambert,
                coat_lambert,
                toward,
                toward_eye,
                normal,
                coat_normal,
                surface,
                roughness,
                clearcoat_roughness,
                layers,
            )
        var scaled = Reflected(
            sum.diffuse * self.scale,
            sum.specular * self.scale,
            sum.clearcoat * self.scale,
            sum.sheen * self.scale,
        )
        # The rectangles, after the scale: their form factor integrates
        # the cosine over the light's outline and carries no reciprocal
        # pi, as three.js's `RE_Direct_RectArea_Physical` carries none.
        # The tables are looked up once per fragment, by the roughness
        # and the angle to the eye, and serve every rectangle.
        if len(self.rect_positions) > 0:
            var dot_nv = clamp(normal.dot(toward_eye), 0, 1)
            var uv = ltc_uv(dot_nv, roughness)
            var minv = ltc_lookup(self.ltc.first, uv)
            var fresnel = ltc_lookup(self.ltc.second, uv)
            var coat_minv = SIMD[DType.float32, 4](1, 0, 0, 1)
            var coat_fresnel = SIMD[DType.float32, 4](0)
            if clearcoat > 0:
                var coat_uv = ltc_uv(
                    clamp(coat_normal.dot(toward_eye), 0, 1),
                    clearcoat_roughness,
                )
                coat_minv = ltc_lookup(self.ltc.first, coat_uv)
                coat_fresnel = ltc_lookup(self.ltc.second, coat_uv)
            for index in range(len(self.rect_positions)):  # pragma: no branch
                ref glow = self.rect_radiances[index]
                scaled = physical_rect_light(
                    scaled,
                    rgb_channels(glow),
                    normal,
                    coat_normal,
                    toward_eye,
                    position,
                    self.rect_positions[index],
                    self.rect_half_widths[index],
                    self.rect_half_heights[index],
                    surface,
                    clearcoat,
                    minv,
                    fresnel,
                    coat_minv,
                    coat_fresnel,
                )
        return scaled

    def shade(
        self, base: Color, normal: Vector3, position: Vector3
    ) -> FloatColor:
        """Return `base` lit by every light, in linear light.

        The base color is decoded from sRGB first: an authored byte is not
        proportional to light, and multiplying it by a Lambert term would be
        arithmetic on the wrong numbers. See `render.srgb`.

        Nothing is clamped. A surface under two bright lamps really is over
        one, and `RenderTarget.resolve` is the single place that decides what
        a display can show. Clamping here would do it twice and lose the
        headroom in between.

        Args:
            base: The surface's own color, as authored.
            normal: Its unit normal, in world space.
            position: Where it is, in world space, for the point lights.

        Returns:
            The lit color, linear, with the base color's alpha.
        """
        var total = self.intensity_at(normal, position)
        var surface = FloatColor(srgb=base)
        var rgb = rgb_channels(surface) * rgb_channels(total)
        return FloatColor(rgb.x, rgb.y, rgb.z, surface.a)
