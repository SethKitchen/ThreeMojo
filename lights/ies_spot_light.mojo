# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""A spot light shaped by a measured profile, from three.js
`src/lights/webgpu/IESSpotLight.js` and `IESSpotLightNode.js`.

An IES file says how bright a lamp is at each angle from its axis.
`loaders.ies.ies_texture` stores it as a texture: 180 texels across, from
zero to 180 degrees off the axis, and one row for each degree around the
axis, or one row in all. three.js's `IESSpotLightNode.getSpotAttenuation`
takes its red, where a plain spot light takes `smoothstep` of its cone:

    const lightCoord = this.getLightCoord( builder ).sub( 0.5 );
    const texelInset = float( 0.5 ).div( vec2( textureSize( iesMap ) ) );
    const twistAngle = remap( atan( lightCoord.y, lightCoord.x ),
        - Math.PI, Math.PI ).add( texelInset.y );
    const tiltAngle = remap( angleCosine.acos(), 0, Math.PI,
        texelInset.x, float( 1 ).sub( texelInset.x ) );
    spotAttenuation = texture( iesMap, vec2( tiltAngle, twistAngle ) ).r;

The light coordinate is where the surface lands on the light's shadow
map, so the light's shadow camera sets where the turn starts.

The profile replaces the cone. The light keeps its distance falloff, its
shadow and its map. With no profile the light keeps its cone, as
three.js's does when `iesMap` is null.

**Both backends read the same texel.** `ies_coordinate` gives the
coordinate. The host reads the texture with `Texture.sample_level`, and
the kernel reads the store's own copy through the same filter, as it
reads a spot light's map. See `lights.spot_profile`.

**Where this port differs.** The cosine is clamped to minus one to one
before its arc is taken. GLSL leaves the arc of a number past one
undefined, and a dot product of two unit vectors can round past it. On
the axis itself, where three.js's arc is undefined too, the turn is half
way.
"""

from core.object3d import NO_PARENT, NodeId
from lights.light import (
    DEFAULT_SPOT_ANGLE,
    IES_SPOT,
    Light,
    NO_CUTOFF,
    PHYSICAL_DECAY,
    spot_light,
)
from lights.shadow import _clip_point
from math.arc_tangent import atan2_float32
from math.vector3 import Vector3
from render.framebuffer import Color
from render.texture import row_coordinate
from render.texture_store import TextureId
from std.math import acos, max, min, pi
from units.si import Angle


@fieldwise_init
struct IesCoordinate(ImplicitlyCopyable):
    """Where an IES profile is read for one angle from the axis."""

    # Across the profile: the angle from the axis, from zero on the axis
    # to one straight back.
    var u: Float32
    # Down the texture, in its own sense of `v`: the angle around the axis,
    # from the middle of the first row. It can pass one, so the texture
    # must repeat down for the last degree to meet the first.
    var v: Float32


def ies_coordinate(
    angle_cos: Float32,
    frame: SIMD[DType.float32, 16],
    position: Vector3,
    width: Int,
    height: Int,
    flip_y: Bool,
) -> IesCoordinate:
    """Return where an IES profile is read for a surface, three.js's
    `vec2( tiltAngle, twistAngle )`.

    Both backends call it.

    Args:
        angle_cos: The cosine of the angle between the way to the light
            and the light's axis. Clamped to minus one to one.
        frame: World space to the light's clip space, column major, as
            `lights.shadow.ShadowMap.frame`.
        position: The world position, with no normal bias, as three.js
            reads `positionWorld`.
        width: The profile's width in texels.
        height: The profile's height in texels.
        flip_y: The texture's `flip_y`, so that `v` counts from its first
            row either way.

    Returns:
        The coordinate.
    """
    var clamped = min(max(angle_cos, Float32(-1)), Float32(1))
    var clip = _clip_point(frame, position)
    # The coordinate is over w. Only its direction is read, so the sign of w
    # is all that the division gives.
    var side = Float32(-1) if clip[3] < 0 else Float32(1)
    var turn = atan2_float32(clip[1] * side, clip[0] * side)
    var inset = Float32(0.5) / Float32(width)
    var around = (turn + Float32(pi)) / Float32(2 * pi) + Float32(
        0.5
    ) / Float32(height)
    return IesCoordinate(
        inset + acos(clamped) * Float32(1.0 / pi) * (1 - 2 * inset),
        row_coordinate(around, flip_y),
    )


def ies_spot_light(
    color: Color,
    node: NodeId,
    ies_map: TextureId,
    intensity: Float32 = 1.0,
    distance: Float32 = NO_CUTOFF,
    angle: Angle = DEFAULT_SPOT_ANGLE,
    penumbra: Float32 = 0.0,
    decay: Float32 = PHYSICAL_DECAY,
    target: NodeId = NO_PARENT,
) raises -> Light:
    """Return a spot light whose beam is an IES profile, three.js's
    `IESSpotLight` with its `iesMap`.

    The numbers are `spot_light`'s, in its order. The angle still sets
    the shadow camera and the map's frame, as in three.js. The profile
    alone sets how bright the beam is off its axis.

    Args:
        color: Its color.
        node: The node whose world position the light shines from.
        ies_map: The profile, a texture from `loaders.ies.ies_texture`
            in the store, or `NO_TEXTURE` to keep the cone.
        intensity: How bright at one meter, multiplying the color.
        distance: Where the light stops. Zero for no cutoff.
        angle: Half the width of the cone.
        penumbra: How much of the cone is a soft rim.
        decay: The power of distance the light is divided by.
        target: The node the light points at, or `NO_PARENT` for the
            world origin.

    Returns:
        The light, a `SPOT` of shape `IES_SPOT`.

    Raises:
        Error: If `spot_light` refuses the numbers. See `Light.validate`.
    """
    var light = spot_light(
        color, node, intensity, distance, angle, penumbra, decay, target
    )
    light.spot_shape = IES_SPOT
    light.ies_map = ies_map
    light.validate()
    return light
