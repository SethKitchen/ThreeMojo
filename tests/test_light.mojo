# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Tests for `lights.light` and `lights.lighting`.

The numbers here are worked out from the definitions rather than read off the
implementation. Two in particular are worth stating, because both are places
where doing the arithmetic on bytes gives a plausible-looking wrong answer:
a quarter of the light of byte 200 displays as 106 and not as 50, and two
half-strength white lights come to a full one and not to byte 128.
"""

from core.layers import Layers
from core.object3d import NO_PARENT, NodeId, Object3D
from core.scene import Scene
from lights.shadow import LightShadow, ShadowCascade
from lights.light import (
    AMBIENT,
    ASPECT_FROM_MAP,
    CONE_SPOT,
    DEFAULT_SPOT_ANGLE,
    DIRECTIONAL,
    HEMISPHERE,
    POINT,
    RECT_AREA,
    SPOT,
    Light,
    LightKind,
    ambient_light,
    directional_light,
    hemisphere_light,
    point_light,
    spot_light,
)
from math.smoothstep import smoothstep
from math.spherical_harmonics3 import SphericalHarmonics3
from std.math import exp2, inf, nan, pi, sqrt
from lights.dfg import dfg_lookup, environment_brdf
from lights.lighting import (
    CLEARCOAT_F0,
    DIELECTRIC_F0,
    ROUGHNESS_FLOOR,
    TOON_EDGE,
    TOON_SHADE,
    Glance,
    Lighting,
    PhysicalSurface,
    Reflected,
    ambient_occlusion,
    blinn_phong,
    falloff,
    f_schlick,
    floored_roughness,
    geometry_roughness,
    ggx,
    hemisphere_radiance_weight,
    multi_bounce_occlusion,
    occluded_light,
    physical_light,
    physical_outgoing,
    physical_surface,
    specular_occlusion,
    toon_coord,
    toon_index,
    toon_step,
    toon_tone,
)
from lights.physical_layers import (
    PhysicalLayers,
    charlie_sheen,
    ibl_sheen,
    sheen_scaling,
)
from math.vector2 import Vector2
from math.vector3 import Vector3
from units.si import Angle, DEGREE, Length, METER
from render.framebuffer import Color, FloatColor
from render.texture_store import NO_TEXTURE
from std.testing import (
    TestSuite,
    assert_almost_equal,
    assert_equal,
    assert_raises,
    assert_true,
)

comptime TOLERANCE = Float64(1e-6)
comptime WHITE = Color(255, 255, 255)
comptime ORIGIN = Vector3(0, 0, 0)
# The intensity that lights a white surface square on to full white: three.js
# divides every lit term by pi, so one unit of light reflects as a third.
# The tests below that ask about the light *arriving* say their intensities
# in these units, so the numbers they expect stay the physical ones.
comptime FULL = Float32(pi)


def scene_with_lamp_at(x: Float32, y: Float32, z: Float32) raises -> Scene:
    """Return a scene whose only node sits at a point, ready to light from."""
    var scene = Scene()
    var lamp = Object3D()
    lamp.set_position(x, y, z)
    _ = scene.add(lamp^)
    scene.update()
    return scene^


def shaded(lighting: Lighting, base: Color, normal: Vector3) -> FloatColor:
    """Shade a surface at the origin, which is where every directional test
    puts it; only a point light would care."""
    return lighting.shade(base, normal, ORIGIN)


def lit_from(x: Float32, y: Float32, z: Float32) raises -> Scene:
    """Return a scene with one white directional light at full strength."""
    var scene = scene_with_lamp_at(x, y, z)
    scene.add_light(directional_light(WHITE, NodeId(0), FULL))
    return scene^


# --- A light on its own -----------------------------------------------------


def test_a_light_carries_its_kind_and_color() raises:
    var fill = ambient_light(Color(10, 20, 30), 0.5)
    assert_equal(fill.kind, AMBIENT)
    assert_equal(fill.color.g, UInt8(20))
    assert_equal(fill.node, NO_PARENT)
    var sun = directional_light(Color(1, 2, 3), NodeId(4), 2.0)
    assert_equal(sun.kind, DIRECTIONAL)
    assert_equal(sun.node, NodeId(4))
    assert_almost_equal(sun.intensity, Float32(2), atol=TOLERANCE)


def test_a_lights_radiance_is_decoded_and_scaled() raises:
    # White at half strength is half the *light*, so 0.5 linear -- not byte
    # 128, which is about a fifth of the light.
    var half = ambient_light(WHITE, 0.5).radiance()
    assert_almost_equal(half.r, Float32(0.5), atol=TOLERANCE)
    # And a mid-gray light is decoded before being scaled: byte 128 is about
    # 0.2158 of the light.
    var gray = ambient_light(Color(128, 128, 128)).radiance()
    assert_almost_equal(gray.r, Float32(0.215861), atol=Float64(1e-5))


def test_a_negative_intensity_is_rejected() raises:
    # Not a dimmer light: a light that removes light.
    with assert_raises():
        _ = ambient_light(WHITE, -0.1)
    with assert_raises():
        _ = directional_light(WHITE, NodeId(0), -0.1)


def test_an_intensity_above_one_is_allowed() raises:
    # Two lamps really can overexpose a surface, and `resolve` is the single
    # place that decides what a display can show.
    var bright = ambient_light(WHITE, 3.0).radiance()
    assert_almost_equal(bright.r, Float32(3), atol=TOLERANCE)


# --- Resolving a scene's lights ---------------------------------------------


def test_a_scene_starts_with_no_lights() raises:
    var scene = Scene()
    assert_equal(len(scene.lights), 0)
    var lighting = Lighting(scene)
    assert_equal(lighting.count(), 0)
    assert_almost_equal(lighting.ambient.r, Float32(0), atol=TOLERANCE)


def test_an_unlit_scene_renders_black() raises:
    # What "no lights" means, and the clearest consequence of ambient being a
    # light rather than a fraction the surface keeps.
    var lighting = Lighting(Scene())
    var shaded = shaded(lighting, Color(200, 100, 50), Vector3(0, 1, 0))
    assert_almost_equal(shaded.r, Float32(0), atol=TOLERANCE)
    assert_almost_equal(shaded.g, Float32(0), atol=TOLERANCE)


def test_adding_a_light_does_not_make_a_scene_stale() raises:
    # A light holds no transform, so it cannot invalidate a world matrix.
    var scene = scene_with_lamp_at(0, 1, 0)
    assert_true(not scene.is_stale())
    scene.add_light(ambient_light(WHITE))
    assert_true(not scene.is_stale())


def test_a_directional_light_points_from_its_node_to_the_origin() raises:
    var lighting = Lighting(lit_from(0, 5, 0))
    assert_equal(lighting.count(), 1)
    # Given as length five, resolved as a unit vector.
    assert_almost_equal(
        lighting.directions[0].length(), Float32(1), atol=TOLERANCE
    )
    assert_almost_equal(lighting.directions[0].y, Float32(1), atol=TOLERANCE)


def test_a_directional_light_at_the_origin_meets_every_surface_edge_on() raises:
    # three.js normalizes the zero vector to itself, so its shader takes a
    # dot product of zero with every normal: no diffuse light, no
    # highlight, and a toon ramp read at its middle.
    var scene = scene_with_lamp_at(0, 0, 0)
    scene.add_light(directional_light(WHITE, NodeId(0)))
    var lighting = Lighting(scene)
    assert_equal(lighting.directions[0].length(), 0)
    assert_equal(lighting.intensity_at(Vector3(0, 1, 0), ORIGIN).r, 0)
    # The toon surface reads the same as under a lamp at a right angle.
    var aside = scene_with_lamp_at(1, 0, 0)
    aside.add_light(directional_light(WHITE, NodeId(0)))
    var edge_on = Lighting(aside)
    var ramp: List[Float32] = [0.25, 0.5, 0.75, 1.0]
    for tones in [List[Float32](), ramp.copy()]:
        assert_equal(
            lighting.toon_at(Vector3(0, 1, 0), ORIGIN, tones).r,
            edge_on.toon_at(Vector3(0, 1, 0), ORIGIN, tones).r,
        )


def test_a_light_naming_a_node_that_is_not_there_is_rejected() raises:
    var scene = scene_with_lamp_at(0, 1, 0)
    scene.add_light(directional_light(WHITE, NodeId(7)))
    with assert_raises():
        _ = Lighting(scene)


def test_a_light_is_carried_by_the_node_it_hangs_from() raises:
    # The reason a light names a node rather than a bare direction: turn the
    # parent and the lamp turns with it. A light on the renderer could not do
    # this at all.
    var scene = Scene()
    var arm = Object3D()
    arm.set_euler(Angle(0.0, DEGREE), Angle(90.0, DEGREE), Angle(0.0, DEGREE))
    var pivot = scene.add(arm^)
    var lamp = Object3D()
    lamp.set_position(0, 0, 1)
    lamp.parent = pivot
    var hung = scene.add(lamp^)
    scene.update()
    scene.add_light(directional_light(WHITE, hung))

    # A quarter turn about y takes +z to +x.
    var lighting = Lighting(scene)
    assert_almost_equal(
        lighting.directions[0].x, Float32(1), atol=Float64(1e-5)
    )
    assert_almost_equal(
        lighting.directions[0].z, Float32(0), atol=Float64(1e-5)
    )


# --- Shading ----------------------------------------------------------------


def test_a_face_turned_towards_the_light_keeps_its_color() raises:
    var lighting = Lighting(lit_from(0, 1, 0))
    var lit = shaded(lighting, Color(200, 100, 50), Vector3(0, 1, 0)).encode()
    assert_equal(lit.r, UInt8(200))


def test_a_face_turned_away_gets_only_the_ambient() raises:
    # A quarter of the *light* of byte 200 displays as 106 -- not a quarter
    # of the byte, which would be 50. Dimming the encoded value is the
    # classic color-space error: it makes shadows far too dark.
    var scene = lit_from(0, 1, 0)
    scene.add_light(ambient_light(WHITE, 0.25 * FULL))
    var lighting = Lighting(scene)
    var dim = shaded(lighting, Color(200, 100, 50), Vector3(0, -1, 0)).encode()
    assert_equal(dim.r, UInt8(106))


def test_lambert_falls_off_with_the_angle() raises:
    # Ninety degrees away catches nothing; the surface is edge-on.
    var lighting = Lighting(lit_from(0, 1, 0))
    var edge = shaded(lighting, Color(200, 0, 0), Vector3(1, 0, 0)).encode()
    assert_equal(edge.r, UInt8(0))


def test_two_lights_add_their_light_and_not_their_bytes() raises:
    # The whole reason lighting happens in linear light. Two white lamps at
    # half strength, both facing the surface, make one at full strength --
    # byte 255. Adding encoded halves would give 128, a fifth of the light
    # wearing the label of a half.
    var scene = scene_with_lamp_at(0, 1, 0)
    scene.add_light(directional_light(WHITE, NodeId(0), 0.5 * FULL))
    scene.add_light(directional_light(WHITE, NodeId(0), 0.5 * FULL))
    var lighting = Lighting(scene)
    assert_equal(lighting.count(), 2)
    var lit = shaded(lighting, WHITE, Vector3(0, 1, 0)).encode()
    assert_equal(lit.r, UInt8(255))


def test_ambient_lights_sum_as_well() raises:
    var scene = Scene()
    scene.add_light(ambient_light(WHITE, 0.25))
    scene.add_light(ambient_light(WHITE, 0.25))
    var lighting = Lighting(scene)
    assert_almost_equal(lighting.ambient.r, Float32(0.5), atol=TOLERANCE)


def test_a_colored_light_tints_the_surface() raises:
    # What the old scalar dimming could not do at all: a red lamp on a white
    # surface leaves red and nothing else.
    var scene = scene_with_lamp_at(0, 1, 0)
    scene.add_light(directional_light(Color(255, 0, 0), NodeId(0), FULL))
    var lighting = Lighting(scene)
    var lit = shaded(lighting, WHITE, Vector3(0, 1, 0)).encode()
    assert_equal(lit.r, UInt8(255))
    assert_equal(lit.g, UInt8(0))
    assert_equal(lit.b, UInt8(0))


def test_a_blue_ambient_tints_the_shadows() raises:
    var scene = Scene()
    scene.add_light(ambient_light(Color(0, 0, 255), 0.5 * FULL))
    var lighting = Lighting(scene)
    var shadow = shaded(lighting, WHITE, Vector3(0, -1, 0)).encode()
    assert_equal(shadow.r, UInt8(0))
    assert_true(shadow.b > 180)


def test_a_fully_lit_white_face_clamps_rather_than_wrapping() raises:
    # Rounding pushes 255 to 255.5, which must clamp rather than overflow.
    var lighting = Lighting(lit_from(0, 1, 0))
    var lit = shaded(lighting, WHITE, Vector3(0, 1, 0)).encode()
    assert_equal(lit.r, UInt8(255))
    assert_equal(lit.g, UInt8(255))


def test_an_overexposed_surface_clamps_once_at_the_end() raises:
    # Two full-strength lamps on a white surface is twice as much light as it
    # can show. Nothing clamps until `encode`, so the headroom survives every
    # step in between.
    var scene = scene_with_lamp_at(0, 1, 0)
    scene.add_light(directional_light(WHITE, NodeId(0), FULL))
    scene.add_light(directional_light(WHITE, NodeId(0), FULL))
    var lighting = Lighting(scene)
    var over = shaded(lighting, WHITE, Vector3(0, 1, 0))
    assert_almost_equal(over.r, Float32(2), atol=TOLERANCE)
    assert_equal(over.encode().r, UInt8(255))


def test_shading_preserves_alpha() raises:
    var lighting = Lighting(lit_from(0, 1, 0))
    var shaded = shaded(
        lighting, Color(200, 100, 50, 128), Vector3(0, 1, 0)
    ).encode()
    assert_equal(shaded.a, UInt8(128))


def test_uniform_lighting_leaves_a_color_alone() raises:
    # The identity for the multiply a fragment does, and the default both
    # rasterizers take. The same idea as the blank texture sampling opaque
    # white: it makes "no lighting" a value rather than a branch, so a
    # hand-built triangle asking about coverage or depth gets the colors it
    # passed in rather than black.
    var plain = Lighting.uniform()
    assert_equal(plain.count(), 0)
    var arriving = plain.intensity_at(Vector3(0, 1, 0), ORIGIN)
    assert_almost_equal(arriving.r, Float32(1), atol=TOLERANCE)
    assert_almost_equal(arriving.b, Float32(1), atol=TOLERANCE)
    # Whichever way the surface faces: there is no direction in it.
    var behind = plain.intensity_at(Vector3(0, -1, 0), ORIGIN)
    assert_almost_equal(behind.g, Float32(1), atol=TOLERANCE)
    # And a surface keeps its own color exactly.
    var kept = shaded(plain, Color(200, 100, 50), Vector3(0, 0, -1)).encode()
    assert_equal(kept.r, UInt8(200))
    assert_equal(kept.g, UInt8(100))
    assert_equal(kept.b, UInt8(50))


def test_lighting_can_be_built_from_an_ambient_term_alone() raises:
    var dim = Lighting(ambient=FloatColor(0.25, 0.5, 0.75, 1.0))
    assert_equal(dim.count(), 0)
    assert_almost_equal(
        dim.intensity_at(Vector3(1, 0, 0), ORIGIN).g,
        Float32(0.5),
        atol=TOLERANCE,
    )


# --- point lights ------------------------------------------------------------


def bulb_at(
    x: Float32,
    y: Float32,
    z: Float32,
    intensity: Float32 = 1.0,
    decay: Float32 = 2.0,
    distance: Float32 = 0.0,
) raises -> Lighting:
    """Return lighting with one white point light at a position and nothing
    else."""
    var scene = scene_with_lamp_at(x, y, z)
    scene.add_light(
        point_light(WHITE, NodeId(0), intensity * FULL, decay, distance)
    )
    return Lighting(scene)


def test_a_point_light_falls_off_with_the_square_of_distance() raises:
    var lighting = bulb_at(0, 2, 0)
    assert_equal(lighting.point_count(), 1)
    assert_equal(lighting.count(), 0)
    # Two meters below the bulb, facing up: a quarter of it.
    var below = lighting.intensity_at(Vector3(0, 1, 0), ORIGIN)
    assert_almost_equal(below.r, Float32(0.25), atol=TOLERANCE)
    # One meter away: all of it.
    var near = lighting.intensity_at(Vector3(0, 1, 0), Vector3(0, 1, 0))
    assert_almost_equal(near.g, Float32(1), atol=TOLERANCE)


def test_a_point_light_shines_from_where_its_node_is() raises:
    var lighting = bulb_at(1, 0, 0)
    # Facing the bulb catches it; facing away catches nothing.
    var towards = lighting.intensity_at(Vector3(1, 0, 0), ORIGIN)
    assert_almost_equal(towards.r, Float32(1), atol=TOLERANCE)
    var away = lighting.intensity_at(Vector3(-1, 0, 0), ORIGIN)
    assert_almost_equal(away.r, Float32(0), atol=TOLERANCE)
    # Edge-on, Lambert says nothing arrives.
    var edge = lighting.intensity_at(Vector3(0, 1, 0), ORIGIN)
    assert_almost_equal(edge.r, Float32(0), atol=TOLERANCE)


def test_lambert_applies_to_the_direction_from_the_surface() raises:
    # The bulb is off to one side and up: the surface faces up, so it catches
    # the cosine of the angle between up and the way to the bulb, and the
    # falloff is over the real distance rather than the height.
    var lighting = bulb_at(3, 4, 0)
    var arriving = lighting.intensity_at(Vector3(0, 1, 0), ORIGIN)
    # Distance five; cosine four fifths; one over twenty-five.
    assert_almost_equal(arriving.r, Float32(0.8 / 25), atol=TOLERANCE)


def test_a_point_lights_decay_is_adjustable() raises:
    var gentle = bulb_at(0, 2, 0, 1.0, 1.0)
    var arriving = gentle.intensity_at(Vector3(0, 1, 0), ORIGIN)
    assert_almost_equal(arriving.r, Float32(0.5), atol=TOLERANCE)
    var flat = bulb_at(0, 2, 0, 1.0, 0.0)
    var undimmed = flat.intensity_at(Vector3(0, 1, 0), ORIGIN)
    assert_almost_equal(undimmed.r, Float32(1), atol=TOLERANCE)


def test_a_point_light_with_a_distance_fades_to_nothing_at_it() raises:
    # Cut off at four meters, measured at two: the inverse square quarter is
    # scaled by the square of one minus a half to the fourth.
    var lighting = bulb_at(0, 2, 0, 1.0, 2.0, 4.0)
    var halfway = lighting.intensity_at(Vector3(0, 1, 0), ORIGIN)
    assert_almost_equal(
        halfway.r, Float32(0.25 * 0.9375 * 0.9375), atol=TOLERANCE
    )
    # At the cutoff itself, and beyond it, nothing.
    var at_edge = lighting.intensity_at(Vector3(0, 1, 0), Vector3(0, -2, 0))
    assert_almost_equal(at_edge.r, Float32(0), atol=TOLERANCE)
    var beyond = lighting.intensity_at(Vector3(0, 1, 0), Vector3(0, -3, 0))
    assert_almost_equal(beyond.r, Float32(0), atol=TOLERANCE)


def test_a_surface_touching_the_bulb_is_bright_but_finite() raises:
    # Five centimeters away the inverse square would be four hundred; the
    # floor holds it to a hundred. Still overexposed, still a number.
    var lighting = bulb_at(0, 0.05, 0)
    var arriving = lighting.intensity_at(Vector3(0, 1, 0), ORIGIN)
    assert_almost_equal(arriving.r, Float32(100), atol=Float64(1e-3))


def test_a_surface_exactly_on_the_bulb_gets_only_the_ambient() raises:
    # No direction to be lit from, so the bulb is skipped rather than
    # dividing by zero.
    var scene = scene_with_lamp_at(1, 1, 1)
    scene.add_light(point_light(WHITE, NodeId(0), FULL))
    scene.add_light(ambient_light(WHITE, 0.25 * FULL))
    var lighting = Lighting(scene)
    var arriving = lighting.intensity_at(Vector3(0, 1, 0), Vector3(1, 1, 1))
    assert_almost_equal(arriving.r, Float32(0.25), atol=TOLERANCE)


def test_a_point_light_is_carried_by_its_node() raises:
    var scene = Scene()
    var pivot = Object3D()
    pivot.set_position(0, 5, 0)
    var parent = scene.add(pivot^)
    var bulb = Object3D()
    bulb.set_position(0, 1, 0)
    var child = scene.attach(bulb^, parent)
    scene.add_light(point_light(WHITE, child, FULL))
    scene.update()
    var lighting = Lighting(scene)
    assert_almost_equal(lighting.positions[0].y, Float32(6), atol=TOLERANCE)
    var arriving = lighting.intensity_at(Vector3(0, 1, 0), Vector3(0, 4, 0))
    assert_almost_equal(arriving.r, Float32(0.25), atol=TOLERANCE)


def test_a_point_light_carries_its_kind_and_its_falloff() raises:
    var light = point_light(Color(255, 200, 120), NodeId(3), 0.5, 1.5, 9.0)
    assert_equal(light.kind, POINT)
    assert_equal(light.node, NodeId(3))
    assert_equal(light.intensity, Float32(0.5))
    assert_equal(light.decay, Float32(1.5))
    assert_equal(light.distance, Float32(9))
    # The defaults are three.js's: inverse square, no cutoff.
    var plain = point_light(WHITE, NodeId(0))
    assert_equal(plain.decay, Float32(2))
    assert_equal(plain.distance, Float32(0))


def test_falloff_matches_get_distance_attenuation_at_zero() raises:
    # three.js's `pow(0.0, 0.0)` is one, so no decay leaves the light
    # whole even on the bulb. A decay floors at 0.01, a hundredfold.
    assert_equal(falloff(0, 0, 0), 1)
    assert_equal(falloff(3, 0, 0), 1)
    assert_equal(falloff(0, 2, 0), 100)
    assert_equal(falloff(2, 2, 0), 0.25)
    # The cutoff's window is one at the bulb.
    assert_equal(falloff(0, 0, 5), 1)


def test_a_point_light_rejects_negative_numbers() raises:
    with assert_raises():
        _ = point_light(WHITE, NodeId(0), -1.0)
    with assert_raises():
        _ = point_light(WHITE, NodeId(0), 1.0, -1.0)
    with assert_raises():
        _ = point_light(WHITE, NodeId(0), 1.0, 2.0, -1.0)


def test_a_point_light_naming_a_missing_node_is_rejected() raises:
    var scene = Scene()
    scene.add_light(point_light(WHITE, NodeId(4)))
    with assert_raises():
        _ = Lighting(scene)


def test_point_light_shades_a_color_at_a_position() raises:
    var lighting = bulb_at(0, 2, 0)
    var lit = lighting.shade(WHITE, Vector3(0, 1, 0), Vector3(0, 1, 0)).encode()
    assert_equal(lit.r, UInt8(255))
    var dim = lighting.shade(WHITE, Vector3(0, 1, 0), ORIGIN)
    assert_almost_equal(dim.r, Float32(0.25), atol=TOLERANCE)


def test_a_light_of_an_unknown_kind_is_refused() raises:
    # `LightKind(7)` constructs; resolving the scene is where it is caught.
    assert_true(AMBIENT.is_valid())
    assert_true(DIRECTIONAL.is_valid())
    assert_true(POINT.is_valid())
    assert_true(not LightKind(7).is_valid())
    var scene = Scene()
    scene.add_light(
        Light(
            LightKind(7),
            WHITE,
            1.0,
            NO_PARENT,
            0.0,
            0.0,
            Layers(),
            WHITE,
            Angle(0.0, DEGREE),
            0.0,
            NO_PARENT,
            False,
            LightShadow(),
            Length(0.0, METER),
            Length(0.0, METER),
            NO_TEXTURE,
            SphericalHarmonics3(),
            ShadowCascade.none(),
            CONE_SPOT,
            NO_TEXTURE,
            ASPECT_FROM_MAP,
        )
    )
    with assert_raises():
        _ = Lighting(scene)
    assert_true(HEMISPHERE.is_valid())
    assert_true(SPOT.is_valid())
    assert_true(RECT_AREA.is_valid())


# --- layers -----------------------------------------------------------------


def test_a_light_starts_on_layer_zero_alone() raises:
    assert_equal(ambient_light(WHITE).layers, Layers())
    assert_equal(directional_light(WHITE, NodeId(0)).layers, Layers())
    assert_equal(point_light(WHITE, NodeId(0)).layers, Layers())
    assert_true(Layers.all().test(Layers()))
    assert_true(Layers.all().is_enabled(31))


def scene_lit_on_three_layers() raises -> Scene:
    """Return a scene with an ambient light on layer one, a directional on
    layer two and a point light on layer three, all white and full."""
    var scene = scene_with_lamp_at(0, 0, 4)
    var fill = ambient_light(WHITE)
    fill.layers.set(1)
    scene.add_light(fill)
    var sun = directional_light(WHITE, NodeId(0))
    sun.layers.set(2)
    scene.add_light(sun)
    var bulb = point_light(WHITE, NodeId(0))
    bulb.layers.set(3)
    scene.add_light(bulb)
    return scene^


def test_lighting_for_a_camera_leaves_out_the_lights_on_other_layers() raises:
    # Each kind in turn is the one light a camera on its layer sees, and
    # the two others are gone: an ambient light has no node, and its layers
    # are its own like every other light's.
    var scene = scene_lit_on_three_layers()
    var watching = Layers()
    watching.set(1)
    var fill_only = Lighting(scene, visible=watching)
    assert_equal(fill_only.ambient.r, Float32(1))
    assert_equal(fill_only.count(), 0)
    assert_equal(fill_only.point_count(), 0)
    watching.set(2)
    var sun_only = Lighting(scene, visible=watching)
    assert_equal(sun_only.ambient.r, Float32(0))
    assert_equal(sun_only.count(), 1)
    assert_equal(sun_only.point_count(), 0)
    watching.set(3)
    var bulb_only = Lighting(scene, visible=watching)
    assert_equal(bulb_only.ambient.r, Float32(0))
    assert_equal(bulb_only.count(), 0)
    assert_equal(bulb_only.point_count(), 1)
    # A camera on layer zero alone, the default, sees none of them.
    var dark = Lighting(scene, visible=Layers())
    assert_equal(dark.ambient.r, Float32(0))
    assert_equal(dark.count(), 0)
    assert_equal(dark.point_count(), 0)


def test_lighting_with_no_camera_asking_takes_every_light() raises:
    var scene = scene_lit_on_three_layers()
    var every = Lighting(scene)
    assert_equal(every.ambient.r, Float32(1))
    assert_equal(every.count(), 1)
    assert_equal(every.point_count(), 1)
    # A camera watching two of the layers gets those two.
    var some = Layers()
    some.set(1)
    some.enable(3)
    var two = Lighting(scene, visible=some)
    assert_equal(two.ambient.r, Float32(1))
    assert_equal(two.count(), 0)
    assert_equal(two.point_count(), 1)


# --- hemisphere lights -------------------------------------------------------


def sky_from(
    x: Float32, y: Float32, z: Float32, sky: Color, ground: Color
) raises -> Lighting:
    """Return lighting with one hemisphere light whose sky lies toward a
    point, and nothing else."""
    var scene = scene_with_lamp_at(x, y, z)
    scene.add_light(hemisphere_light(sky, ground, NodeId(0), FULL))
    return Lighting(scene)


def test_a_hemisphere_light_carries_a_sky_and_a_ground() raises:
    var light = hemisphere_light(
        Color(200, 220, 255), Color(80, 60, 40), NodeId(2), 0.5
    )
    assert_equal(light.kind, HEMISPHERE)
    assert_equal(light.node, NodeId(2))
    assert_equal(light.color.b, UInt8(255))
    assert_equal(light.ground.r, UInt8(80))
    assert_equal(light.intensity, Float32(0.5))
    # Both colors are decoded and scaled by the one intensity.
    var white = hemisphere_light(WHITE, WHITE, NodeId(0), 0.5)
    assert_almost_equal(white.radiance().g, Float32(0.5), atol=TOLERANCE)
    assert_almost_equal(white.ground_radiance().g, Float32(0.5), atol=TOLERANCE)
    # Every other kind carries a black ground it never reads.
    var sun = directional_light(WHITE, NodeId(0))
    assert_almost_equal(sun.ground_radiance().r, Float32(0), atol=TOLERANCE)
    with assert_raises():
        _ = hemisphere_light(WHITE, WHITE, NodeId(0), -0.5)


def test_a_hemisphere_light_lights_each_side_with_its_own_color() raises:
    # Sky white and ground red, the sky straight up. Facing up sees the sky,
    # facing down sees the ground -- not nothing: there is no Lambert cutoff
    # -- and edge-on sees half of each.
    var lighting = sky_from(0, 1, 0, WHITE, Color(255, 0, 0))
    assert_equal(lighting.hemisphere_count(), 1)
    assert_equal(lighting.count(), 0)
    var up = lighting.intensity_at(Vector3(0, 1, 0), ORIGIN)
    assert_almost_equal(up.r, Float32(1), atol=TOLERANCE)
    assert_almost_equal(up.g, Float32(1), atol=TOLERANCE)
    var down = lighting.intensity_at(Vector3(0, -1, 0), ORIGIN)
    assert_almost_equal(down.r, Float32(1), atol=TOLERANCE)
    assert_almost_equal(down.g, Float32(0), atol=TOLERANCE)
    var side = lighting.intensity_at(Vector3(1, 0, 0), ORIGIN)
    assert_almost_equal(side.r, Float32(1), atol=TOLERANCE)
    assert_almost_equal(side.g, Float32(0.5), atol=TOLERANCE)
    assert_almost_equal(side.b, Float32(0.5), atol=TOLERANCE)


def test_a_hemisphere_light_adds_to_the_other_lights() raises:
    # A quarter of ambient under a white sky: a surface facing the sky gets
    # one and a quarter, and the light does not clamp.
    var scene = scene_with_lamp_at(0, 1, 0)
    scene.add_light(hemisphere_light(WHITE, Color(0, 0, 0), NodeId(0), FULL))
    scene.add_light(ambient_light(WHITE, 0.25 * FULL))
    var lighting = Lighting(scene)
    var up = lighting.intensity_at(Vector3(0, 1, 0), ORIGIN)
    assert_almost_equal(up.r, Float32(1.25), atol=TOLERANCE)


def test_a_hemisphere_lights_sky_is_where_its_node_is() raises:
    # The node off to +x puts the sky there: a surface facing +x sees it.
    var lighting = sky_from(3, 0, 0, WHITE, Color(0, 0, 0))
    assert_almost_equal(
        lighting.sky_directions[0].x, Float32(1), atol=TOLERANCE
    )
    var facing = lighting.intensity_at(Vector3(1, 0, 0), ORIGIN)
    assert_almost_equal(facing.r, Float32(1), atol=TOLERANCE)
    var away = lighting.intensity_at(Vector3(-1, 0, 0), ORIGIN)
    assert_almost_equal(away.r, Float32(0), atol=TOLERANCE)


def test_a_hemisphere_light_at_the_origin_mixes_sky_and_ground_evenly() raises:
    # three.js's zero direction gives every normal a weight of one half.
    var scene = scene_with_lamp_at(0, 0, 0)
    scene.add_light(
        hemisphere_light(Color(255, 255, 255), Color(0, 0, 0), NodeId(0))
    )
    var lighting = Lighting(scene)
    assert_equal(lighting.sky_directions[0].length(), 0)
    var up = lighting.intensity_at(Vector3(0, 1, 0), ORIGIN)
    var down = lighting.intensity_at(Vector3(0, -1, 0), ORIGIN)
    assert_almost_equal(up.r, Float32(0.5 / pi), atol=TOLERANCE)
    assert_equal(up.r, down.r)
    var missing = Scene()
    missing.add_light(hemisphere_light(WHITE, WHITE, NodeId(4)))
    with assert_raises():
        _ = Lighting(missing)


# --- spot lights ---------------------------------------------------------------


def spot_at(
    x: Float32,
    y: Float32,
    z: Float32,
    angle: Angle = DEFAULT_SPOT_ANGLE,
    penumbra: Float32 = 0.0,
    decay: Float32 = 2.0,
    distance: Float32 = 0.0,
) raises -> Lighting:
    """Return lighting with one white spot light at a position, aimed at
    the origin, and nothing else."""
    var scene = scene_with_lamp_at(x, y, z)
    scene.add_light(
        spot_light(WHITE, NodeId(0), FULL, distance, angle, penumbra, decay)
    )
    return Lighting(scene)


def test_a_spot_light_carries_its_cone_and_its_target() raises:
    var light = spot_light(
        Color(255, 200, 120),
        NodeId(3),
        0.5,
        9.0,
        Angle(20.0, DEGREE),
        0.25,
        1.5,
        NodeId(7),
    )
    assert_equal(light.kind, SPOT)
    assert_equal(light.node, NodeId(3))
    assert_equal(light.intensity, Float32(0.5))
    assert_equal(light.distance, Float32(9))
    assert_almost_equal(light.angle.to(DEGREE), Float32(20), atol=Float64(1e-4))
    assert_equal(light.penumbra, Float32(0.25))
    assert_equal(light.decay, Float32(1.5))
    assert_equal(light.target, NodeId(7))
    # The defaults are three.js's: no cutoff, sixty degrees, a hard rim,
    # the inverse square, aimed at the origin.
    var plain = spot_light(WHITE, NodeId(0))
    assert_equal(plain.distance, Float32(0))
    assert_almost_equal(plain.angle.to(DEGREE), Float32(60), atol=Float64(1e-4))
    assert_equal(plain.penumbra, Float32(0))
    assert_equal(plain.decay, Float32(2))
    assert_equal(plain.target, NO_PARENT)


def test_a_spot_light_rejects_bad_numbers() raises:
    with assert_raises():
        _ = spot_light(WHITE, NodeId(0), -1.0)
    with assert_raises():
        _ = spot_light(WHITE, NodeId(0), 1.0, -1.0)
    # A cone of nothing lights nothing; one past a half space is not a cone.
    with assert_raises():
        _ = spot_light(WHITE, NodeId(0), 1.0, 0.0, Angle(0.0, DEGREE))
    with assert_raises():
        _ = spot_light(WHITE, NodeId(0), 1.0, 0.0, Angle(91.0, DEGREE))
    _ = spot_light(WHITE, NodeId(0), 1.0, 0.0, Angle(90.0, DEGREE))
    with assert_raises():
        _ = spot_light(WHITE, NodeId(0), 1.0, 0.0, DEFAULT_SPOT_ANGLE, -0.1)
    with assert_raises():
        _ = spot_light(WHITE, NodeId(0), 1.0, 0.0, DEFAULT_SPOT_ANGLE, 1.1)
    with assert_raises():
        _ = spot_light(
            WHITE, NodeId(0), 1.0, 0.0, DEFAULT_SPOT_ANGLE, 0.5, -1.0
        )


def test_a_spot_light_lights_only_inside_its_cone() raises:
    # Two meters up, pointing down at the origin, thirty degrees to the rim.
    # Straight below is on the axis and gets the inverse-square quarter. Half
    # a meter aside is sixteen degrees off the axis, inside: the cosine of
    # that angle, over the squared distance. Two meters aside is forty-five
    # degrees off, outside, and gets nothing at all.
    var lighting = spot_at(0, 2, 0, Angle(30.0, DEGREE))
    assert_equal(lighting.spot_count(), 1)
    assert_equal(lighting.point_count(), 0)
    var below = lighting.intensity_at(Vector3(0, 1, 0), ORIGIN)
    assert_almost_equal(below.r, Float32(0.25), atol=TOLERANCE)
    var inside = lighting.intensity_at(Vector3(0, 1, 0), Vector3(0.5, 0, 0))
    assert_almost_equal(inside.r, Float32(0.2282688), atol=Float64(1e-5))
    var outside = lighting.intensity_at(Vector3(0, 1, 0), Vector3(2, 0, 0))
    assert_almost_equal(outside.r, Float32(0), atol=TOLERANCE)


def test_a_spot_lights_penumbra_softens_the_rim() raises:
    # Forty-five degrees to the rim, and the inner half of the cone is full:
    # the rim starts to soften at twenty-two and a half degrees. Half a
    # meter aside is well inside and full; one meter aside is twenty-six
    # and a half degrees off, on the soft rim, and gets ninety-five percent
    # of what the bulb alone would give.
    var lighting = spot_at(0, 2, 0, Angle(45.0, DEGREE), 0.5)
    assert_almost_equal(
        lighting.cone_cosines[0], Float32(0.70710678), atol=Float64(1e-6)
    )
    assert_almost_equal(
        lighting.penumbra_cosines[0], Float32(0.92387953), atol=Float64(1e-6)
    )
    var full = lighting.intensity_at(Vector3(0, 1, 0), Vector3(0.5, 0, 0))
    assert_almost_equal(full.r, Float32(0.2282688), atol=Float64(1e-5))
    var soft = lighting.intensity_at(Vector3(0, 1, 0), Vector3(1, 0, 0))
    assert_almost_equal(soft.r, Float32(0.1698761), atol=Float64(1e-5))
    # Without a penumbra the same point is inside a hard rim and full.
    var hard = spot_at(0, 2, 0, Angle(45.0, DEGREE))
    var crisp = hard.intensity_at(Vector3(0, 1, 0), Vector3(1, 0, 0))
    assert_almost_equal(crisp.r, Float32(0.8944272 / 5), atol=Float64(1e-5))
    var beyond = hard.intensity_at(Vector3(0, 1, 0), Vector3(3, 0, 0))
    assert_almost_equal(beyond.r, Float32(0), atol=TOLERANCE)


def test_smoothstep_rises_between_its_edges_and_steps_when_they_meet() raises:
    assert_equal(smoothstep(0.2, 0.8, 0.1), Float32(0))
    assert_equal(smoothstep(0.2, 0.8, 0.2), Float32(0))
    assert_almost_equal(smoothstep(0.2, 0.8, 0.5), Float32(0.5), atol=TOLERANCE)
    assert_almost_equal(
        smoothstep(0.0, 1.0, 0.25), Float32(0.15625), atol=TOLERANCE
    )
    assert_equal(smoothstep(0.2, 0.8, 0.8), Float32(1))
    assert_equal(smoothstep(0.2, 0.8, 0.9), Float32(1))
    # Two equal edges are a hard step rather than a division by zero: a
    # spot light with no penumbra.
    assert_equal(smoothstep(0.5, 0.5, 0.4), Float32(0))
    assert_equal(smoothstep(0.5, 0.5, 0.5), Float32(0))
    assert_equal(smoothstep(0.5, 0.5, 0.6), Float32(1))


def test_a_spot_light_falls_off_and_cuts_off_like_a_bulb() raises:
    # The same falloff as a point light, on the axis: decay one halves at
    # two meters, and a cutoff at four meters scales by the square of one
    # minus a half to the fourth.
    var gentle = spot_at(0, 2, 0, DEFAULT_SPOT_ANGLE, 0.0, 1.0)
    assert_almost_equal(
        gentle.intensity_at(Vector3(0, 1, 0), ORIGIN).r,
        Float32(0.5),
        atol=TOLERANCE,
    )
    var cut = spot_at(0, 2, 0, DEFAULT_SPOT_ANGLE, 0.0, 2.0, 4.0)
    assert_almost_equal(
        cut.intensity_at(Vector3(0, 1, 0), ORIGIN).r,
        Float32(0.25 * 0.9375 * 0.9375),
        atol=TOLERANCE,
    )


def test_a_spot_light_adds_nothing_behind_a_surface_or_on_it() raises:
    var lighting = spot_at(0, 2, 0)
    # Facing away from the bulb, inside the cone: Lambert says nothing.
    var away = lighting.intensity_at(Vector3(0, -1, 0), ORIGIN)
    assert_almost_equal(away.r, Float32(0), atol=TOLERANCE)
    # Exactly on the bulb: no direction to be lit from.
    var on = lighting.intensity_at(Vector3(0, 1, 0), Vector3(0, 2, 0))
    assert_almost_equal(on.r, Float32(0), atol=TOLERANCE)


def test_a_spot_light_points_at_its_target_node() raises:
    # The bulb at (0, 2, 0) aimed at a node at (2, 2, 0) shines along +x. A
    # surface a meter along that way, facing back, is on the axis and gets
    # everything; one a meter the other way is behind the bulb and gets
    # nothing, cone or no cone.
    var scene = scene_with_lamp_at(0, 2, 0)
    var aim = Object3D()
    aim.set_position(2, 2, 0)
    var target = scene.add(aim^)
    scene.update()
    scene.add_light(spot_light(WHITE, NodeId(0), FULL, target=target))
    var lighting = Lighting(scene)
    assert_almost_equal(
        lighting.spot_directions[0].x, Float32(-1), atol=TOLERANCE
    )
    var ahead = lighting.intensity_at(Vector3(-1, 0, 0), Vector3(1, 2, 0))
    assert_almost_equal(ahead.r, Float32(1), atol=TOLERANCE)
    var behind = lighting.intensity_at(Vector3(1, 0, 0), Vector3(-1, 2, 0))
    assert_almost_equal(behind.r, Float32(0), atol=TOLERANCE)


def test_a_spot_light_on_its_target_has_a_zero_axis() raises:
    # As in three.js: at the origin aimed at the origin, or on the node it
    # is aimed at, the axis is zero and every surface lies outside a cone
    # narrower than a hemisphere.
    var scene = scene_with_lamp_at(0, 0, 0)
    scene.add_light(spot_light(WHITE, NodeId(0)))
    assert_equal(Lighting(scene).spot_directions[0].length(), 0)
    var stacked = scene_with_lamp_at(1, 2, 3)
    var same = Object3D()
    same.set_position(1, 2, 3)
    var target = stacked.add(same^)
    stacked.update()
    stacked.add_light(spot_light(WHITE, NodeId(0), target=target))
    var lighting = Lighting(stacked)
    assert_equal(lighting.spot_directions[0].length(), 0)
    assert_equal(lighting.intensity_at(Vector3(0, 1, 0), ORIGIN).r, 0)


def test_a_spot_light_naming_a_missing_node_or_target_is_rejected() raises:
    var scene = Scene()
    scene.add_light(spot_light(WHITE, NodeId(4)))
    with assert_raises():
        _ = Lighting(scene)
    var aimed = scene_with_lamp_at(0, 2, 0)
    aimed.add_light(spot_light(WHITE, NodeId(0), target=NodeId(9)))
    with assert_raises():
        _ = Lighting(aimed)


def test_a_spot_light_is_carried_by_its_node() raises:
    # Hung a meter below a pivot five meters up, aimed at the origin: the
    # bulb is four meters up, and a surface below it gets a sixteenth.
    var scene = Scene()
    var pivot = Object3D()
    pivot.set_position(0, 5, 0)
    var parent = scene.add(pivot^)
    var bulb = Object3D()
    bulb.set_position(0, -1, 0)
    var child = scene.attach(bulb^, parent)
    scene.add_light(spot_light(WHITE, child, FULL))
    scene.update()
    var lighting = Lighting(scene)
    assert_almost_equal(
        lighting.spot_positions[0].y, Float32(4), atol=TOLERANCE
    )
    var below = lighting.intensity_at(Vector3(0, 1, 0), ORIGIN)
    assert_almost_equal(below.r, Float32(1.0 / 16), atol=TOLERANCE)


# --- a directional light's target ---------------------------------------------


def test_a_directional_light_points_at_its_target_node() raises:
    # From (0, 5, 0) toward a target at (0, 5, 5): the light travels along
    # +z, so seen from the target the lamp lies along -z, and that is the
    # direction the Lambert term is taken against.
    var scene = scene_with_lamp_at(0, 5, 0)
    var aim = Object3D()
    aim.set_position(0, 5, 5)
    var target = scene.add(aim^)
    scene.update()
    scene.add_light(directional_light(WHITE, NodeId(0), FULL, target=target))
    var lighting = Lighting(scene)
    assert_almost_equal(lighting.directions[0].z, Float32(-1), atol=TOLERANCE)
    assert_almost_equal(lighting.directions[0].y, Float32(0), atol=TOLERANCE)
    var facing = lighting.intensity_at(Vector3(0, 0, -1), ORIGIN)
    assert_almost_equal(facing.r, Float32(1), atol=TOLERANCE)
    # Aimed at the origin, the default, the same lamp shines straight down.
    assert_equal(directional_light(WHITE, NodeId(0)).target, NO_PARENT)


def test_a_directional_light_on_its_target_has_a_zero_direction() raises:
    var scene = scene_with_lamp_at(0, 5, 0)
    var same = Object3D()
    same.set_position(0, 5, 0)
    var target = scene.add(same^)
    scene.update()
    scene.add_light(directional_light(WHITE, NodeId(0), target=target))
    assert_equal(Lighting(scene).directions[0].length(), 0)
    var missing = scene_with_lamp_at(0, 5, 0)
    missing.add_light(directional_light(WHITE, NodeId(0), target=NodeId(9)))
    with assert_raises():
        _ = Lighting(missing)


# --- the new kinds and layers ------------------------------------------------


def test_the_new_kinds_start_on_layer_zero_and_follow_the_camera() raises:
    assert_equal(hemisphere_light(WHITE, WHITE, NodeId(0)).layers, Layers())
    assert_equal(spot_light(WHITE, NodeId(0)).layers, Layers())
    var scene = scene_with_lamp_at(0, 2, 0)
    var sky = hemisphere_light(WHITE, WHITE, NodeId(0))
    sky.layers.set(4)
    scene.add_light(sky)
    var beam = spot_light(WHITE, NodeId(0))
    beam.layers.set(5)
    scene.add_light(beam)
    var watching = Layers()
    watching.set(4)
    var sky_only = Lighting(scene, visible=watching)
    assert_equal(sky_only.hemisphere_count(), 1)
    assert_equal(sky_only.spot_count(), 0)
    watching.set(5)
    var beam_only = Lighting(scene, visible=watching)
    assert_equal(beam_only.hemisphere_count(), 0)
    assert_equal(beam_only.spot_count(), 1)
    var every = Lighting(scene)
    assert_equal(every.hemisphere_count(), 1)
    assert_equal(every.spot_count(), 1)
    var none = Lighting.uniform()
    assert_equal(none.hemisphere_count(), 0)
    assert_equal(none.spot_count(), 0)


# --- validation ----------------------------------------------------------------


def not_a_number() -> Float32:
    """Return a NaN, the value no check by comparison alone catches."""
    return nan[DType.float32]()


def test_a_builder_refuses_a_number_that_is_not_finite() raises:
    var endless = inf[DType.float32]()
    with assert_raises():
        _ = ambient_light(WHITE, not_a_number())
    with assert_raises():
        _ = directional_light(WHITE, NodeId(0), endless)
    with assert_raises():
        _ = hemisphere_light(WHITE, WHITE, NodeId(0), not_a_number())
    with assert_raises():
        _ = point_light(WHITE, NodeId(0), 1.0, not_a_number())
    with assert_raises():
        _ = point_light(WHITE, NodeId(0), 1.0, 2.0, endless)
    with assert_raises():
        _ = spot_light(WHITE, NodeId(0), 1.0, not_a_number())
    with assert_raises():
        _ = spot_light(
            WHITE, NodeId(0), 1.0, 0.0, Angle(not_a_number(), DEGREE)
        )
    with assert_raises():
        _ = spot_light(
            WHITE, NodeId(0), 1.0, 0.0, DEFAULT_SPOT_ANGLE, not_a_number()
        )
    with assert_raises():
        _ = spot_light(
            WHITE, NodeId(0), 1.0, 0.0, DEFAULT_SPOT_ANGLE, 0.5, endless
        )


def test_a_light_edited_after_it_was_built_is_refused_when_resolved() raises:
    # The builders' checks are `Light.validate`, and `Lighting` asks it
    # again of every light, on the camera's layers or not: a wrong light is
    # a wrong asset, not a wrong frame.
    var scene = scene_with_lamp_at(0, 2, 0)
    var beam = spot_light(WHITE, NodeId(0))
    beam.penumbra = 2.0
    scene.add_light(beam)
    with assert_raises():
        _ = Lighting(scene)
    var hidden = scene_with_lamp_at(0, 2, 0)
    var bulb = point_light(WHITE, NodeId(0))
    bulb.decay = not_a_number()
    bulb.layers.set(3)
    hidden.add_light(bulb)
    with assert_raises():
        _ = Lighting(hidden, visible=Layers())
    var dim = ambient_light(WHITE)
    dim.intensity = -1.0
    with assert_raises():
        dim.validate()
    # A placeholder the kind never reads is not checked: a directional
    # light's angle is nothing to it.
    var sun = directional_light(WHITE, NodeId(0))
    sun.angle = Angle(not_a_number(), DEGREE)
    sun.validate()


def test_a_cone_too_narrow_to_resolve_is_refused() raises:
    # The fragment compares cosines, and the cosine of a hundredth of a
    # degree rounds to one in Float32: on the axis the surface could not be
    # told from the rim, and a valid light lit nothing on its own axis. A
    # degree resolves, and lights the axis fully.
    with assert_raises():
        _ = spot_light(WHITE, NodeId(0), 1.0, 0.0, Angle(0.01, DEGREE))
    var narrow = spot_at(0, 1, 0, Angle(1.0, DEGREE))
    var on_axis = narrow.intensity_at(Vector3(0, 1, 0), ORIGIN)
    assert_almost_equal(on_axis.r, Float32(1), atol=TOLERANCE)
    # And the same narrowing after the fact is caught when resolved.
    var scene = scene_with_lamp_at(0, 1, 0)
    var beam = spot_light(WHITE, NodeId(0))
    beam.angle = Angle(0.005, DEGREE)
    scene.add_light(beam)
    with assert_raises():
        _ = Lighting(scene)


# --- the Blinn-Phong highlight ----------------------------------------------


comptime UP_Z = Vector3(0, 0, 1)
comptime WHITE_SHEEN = Vector3(1, 1, 1)


def test_a_highlight_head_on_is_the_lobe_times_the_geometric_term() raises:
    # Light, eye and normal all along z, so the half vector is the normal
    # and both of three.js's dots saturate to one. The lobe is then
    # `shininess * 0.5 + 1` and the geometric term a quarter, and a
    # specular of one leaves the Fresnel weight exactly one. Sixteen
    # quarters is four.
    var sent = blinn_phong(UP_Z, UP_Z, UP_Z, WHITE_SHEEN, 30.0)
    assert_almost_equal(sent.x, Float32(4.0), atol=TOLERANCE)
    assert_almost_equal(sent.y, Float32(4.0), atol=TOLERANCE)
    assert_almost_equal(sent.z, Float32(4.0), atol=TOLERANCE)
    # Twice as shiny is twice as tight a lobe and twice as bright a center.
    var tighter = blinn_phong(UP_Z, UP_Z, UP_Z, WHITE_SHEEN, 62.0)
    assert_almost_equal(tighter.x, Float32(8.0), atol=TOLERANCE)
    # A shininess of zero is the widest lobe three.js allows, and is one.
    var widest = blinn_phong(UP_Z, UP_Z, UP_Z, WHITE_SHEEN, 0.0)
    assert_almost_equal(widest.x, Float32(0.25), atol=TOLERANCE)
    # three.js saturates the dot, so a normal longer than one reflects no
    # more than a unit one does.
    var stretched = blinn_phong(UP_Z, UP_Z, Vector3(0, 0, 2), WHITE_SHEEN, 30.0)
    assert_almost_equal(stretched.x, Float32(4.0), atol=TOLERANCE)


def test_a_highlight_is_tinted_by_the_specular_it_is_given() raises:
    # Each channel on its own, so a green specular gives a green highlight.
    var sent = blinn_phong(UP_Z, UP_Z, UP_Z, Vector3(0, 1, 0), 30.0)
    assert_true(sent.y > 3.9, "the green channel lost its highlight")
    # The other two keep only the Fresnel term, which head on is tiny.
    assert_true(sent.x < 0.01, "a black channel reflected too much")
    assert_true(sent.x > 0, "a black channel reflected nothing at all")


def test_a_black_specular_still_catches_the_grazing_rim() raises:
    # three.js's F_Schlick rises to one at a grazing angle whatever the
    # surface reflects head on. Eye and light a third of a turn apart put
    # the half vector sixty degrees from each, so the Fresnel weight is
    # what is left.
    var aside = Vector3(0.8660254, 0, -0.5)
    var sent = blinn_phong(
        UP_Z, aside, Vector3(0.5, 0, 0.8660254), Vector3(0, 0, 0), 30.0
    )
    assert_true(sent.x > 0, "the rim reflected nothing")
    # Head on the same black surface reflects almost nothing.
    var straight = blinn_phong(UP_Z, UP_Z, UP_Z, Vector3(0, 0, 0), 30.0)
    assert_true(sent.x > straight.x, "the rim was no brighter than head on")


def test_a_surface_turned_away_from_the_half_vector_reflects_nothing() raises:
    # three.js saturates the dot to zero and the lobe follows.
    var behind = blinn_phong(UP_Z, UP_Z, Vector3(0, 0, -1), WHITE_SHEEN, 30.0)
    assert_equal(behind.x, Float32(0))
    assert_equal(behind.y, Float32(0))
    assert_equal(behind.z, Float32(0))
    # Edge on is the boundary and reflects nothing either.
    var edge = blinn_phong(UP_Z, UP_Z, Vector3(1, 0, 0), WHITE_SHEEN, 30.0)
    assert_equal(edge.x, Float32(0))


def test_a_light_opposite_the_eye_leaves_no_half_direction() raises:
    var opposite = blinn_phong(UP_Z, Vector3(0, 0, -1), UP_Z, WHITE_SHEEN, 30.0)
    assert_equal(opposite.x, Float32(0))
    assert_equal(opposite.y, Float32(0))
    assert_equal(opposite.z, Float32(0))


def test_lighting_remembers_where_the_camera_is() raises:
    # A highlight is measured from there, so `Lighting` carries it. The
    # origin by default, which a scene with no phong surface never reads.
    var scene = lit_from(0, 0, 1)
    assert_equal(Lighting(scene).eye.z, Float32(0))
    var placed = Lighting(scene, Layers.all(), Vector3(1, 2, 3))
    assert_equal(placed.eye.x, Float32(1))
    assert_equal(placed.eye.y, Float32(2))
    assert_equal(placed.eye.z, Float32(3))
    assert_equal(Lighting.uniform().eye.z, Float32(0))


def test_a_directional_light_makes_a_highlight_from_where_you_stand() raises:
    # The same surface under the same light, seen from two places: the
    # highlight is four head on and almost nothing from the side, which is
    # the whole difference between a phong surface and a lambert one.
    var scene = Scene()
    var lamp = Object3D()
    lamp.set_position(0, 0, 1)
    var node = scene.add(lamp^)
    scene.add_light(directional_light(WHITE, node, FULL))
    scene.update()
    var head_on = Lighting(scene, Layers.all(), Vector3(0, 0, 4))
    var sent = head_on.specular_at(UP_Z, ORIGIN, WHITE_SHEEN, 30.0)
    assert_almost_equal(sent.r, Float32(4.0), atol=TOLERANCE)
    assert_equal(sent.a, Float32(1))
    var aside = Lighting(scene, Layers.all(), Vector3(4, 0, 4))
    var dim = aside.specular_at(UP_Z, ORIGIN, WHITE_SHEEN, 30.0)
    assert_true(dim.r < 1.0, "the highlight did not follow the camera")
    assert_true(dim.r > 0, "the highlight vanished entirely")
    # And the diffuse term did not move, because a lambert term cannot.
    assert_equal(
        head_on.intensity_at(UP_Z, ORIGIN).r,
        aside.intensity_at(UP_Z, ORIGIN).r,
    )


def test_a_surface_turned_from_the_light_takes_no_highlight() raises:
    var scene = Scene()
    var lamp = Object3D()
    lamp.set_position(0, 0, 1)
    var node = scene.add(lamp^)
    scene.add_light(directional_light(WHITE, node, 1.0))
    scene.update()
    var lighting = Lighting(scene, Layers.all(), Vector3(0, 0, 4))
    var away = lighting.specular_at(
        Vector3(0, 0, -1), ORIGIN, WHITE_SHEEN, 30.0
    )
    assert_equal(away.r, Float32(0))
    # Edge on to the light is the boundary, and takes none either.
    var edge = lighting.specular_at(Vector3(1, 0, 0), ORIGIN, WHITE_SHEEN, 30.0)
    assert_equal(edge.r, Float32(0))


def test_a_point_light_highlight_falls_off_with_distance() raises:
    var scene = Scene()
    var bulb = Object3D()
    bulb.set_position(0, 0, 2)
    var node = scene.add(bulb^)
    scene.add_light(point_light(WHITE, node, FULL))
    scene.update()
    var lighting = Lighting(scene, Layers.all(), Vector3(0, 0, 2))
    # Two meters away under the inverse square, so a quarter of the light,
    # and the eye is on the bulb so the half vector is still the normal.
    var sent = lighting.specular_at(UP_Z, ORIGIN, WHITE_SHEEN, 30.0)
    assert_almost_equal(sent.r, Float32(1.0), atol=TOLERANCE)
    # A surface exactly on the bulb has no direction to be lit from. The
    # camera stands further back, so it is the bulb's distance that is zero
    # and not the camera's.
    var behind = Lighting(scene, Layers.all(), Vector3(0, 0, 5))
    var on_it = behind.specular_at(UP_Z, Vector3(0, 0, 2), WHITE_SHEEN, 30.0)
    assert_equal(on_it.r, Float32(0))
    # And a surface turned away from the bulb takes no highlight from it.
    var away = behind.specular_at(Vector3(0, 0, -1), ORIGIN, WHITE_SHEEN, 30.0)
    assert_equal(away.r, Float32(0))


def test_a_spot_light_highlight_stops_at_its_cone() raises:
    var scene = Scene()
    var beam = Object3D()
    beam.set_position(0, 0, 2)
    var node = scene.add(beam^)
    scene.add_light(spot_light(WHITE, node, 1.0, angle=Angle(20.0, DEGREE)))
    scene.update()
    var lighting = Lighting(scene, Layers.all(), Vector3(0, 0, 2))
    var inside = lighting.specular_at(UP_Z, ORIGIN, WHITE_SHEEN, 30.0)
    assert_true(inside.r > 0, "the axis of the cone took no highlight")
    # A meter to the side of a two-meter throw is well past twenty degrees.
    var outside = lighting.specular_at(
        UP_Z, Vector3(2, 0, 0), WHITE_SHEEN, 30.0
    )
    assert_equal(outside.r, Float32(0))
    # A surface on the bulb has no direction, as under a point light, and
    # one turned away takes none either. The camera stands further back so
    # that it is the bulb's distance that is zero.
    var behind = Lighting(scene, Layers.all(), Vector3(0, 0, 5))
    var on_it = behind.specular_at(UP_Z, Vector3(0, 0, 2), WHITE_SHEEN, 30.0)
    assert_equal(on_it.r, Float32(0))
    var away = behind.specular_at(Vector3(0, 0, -1), ORIGIN, WHITE_SHEEN, 30.0)
    assert_equal(away.r, Float32(0))


def test_a_light_with_no_direction_makes_no_highlight() raises:
    # An ambient light has none, and a hemisphere light is an ambient term
    # with a gradient: three.js reflects both diffusely and nothing else.
    var scene = Scene()
    var sky = Object3D()
    sky.set_position(0, 1, 0)
    var node = scene.add(sky^)
    scene.add_light(ambient_light(WHITE, FULL))
    scene.add_light(hemisphere_light(WHITE, WHITE, node, FULL))
    scene.update()
    var lighting = Lighting(scene, Layers.all(), Vector3(0, 0, 4))
    var sent = lighting.specular_at(UP_Z, ORIGIN, WHITE_SHEEN, 30.0)
    assert_equal(sent.r, Float32(0))
    assert_equal(sent.g, Float32(0))
    assert_equal(sent.b, Float32(0))
    # They do light it diffusely, or this would prove nothing.
    assert_true(lighting.intensity_at(UP_Z, ORIGIN).r > 1)


def test_a_surface_at_the_camera_takes_no_highlight() raises:
    # There is no direction to be seen along from there.
    var scene = Scene()
    var lamp = Object3D()
    lamp.set_position(0, 0, 1)
    var node = scene.add(lamp^)
    scene.add_light(directional_light(WHITE, node, 1.0))
    scene.update()
    var lighting = Lighting(scene, Layers.all(), ORIGIN)
    var sent = lighting.specular_at(UP_Z, ORIGIN, WHITE_SHEEN, 30.0)
    assert_equal(sent.r, Float32(0))
    assert_equal(sent.a, Float32(1))


# --- a toon ramp ------------------------------------------------------------


def no_ramp() -> List[Float32]:
    """Return the empty ramp, which means three.js's fallback."""
    return List[Float32]()


def unit(x: Float32, y: Float32, z: Float32) -> Vector3:
    """Return a unit vector pointing that way."""
    var facing = Vector3(x, y, z)
    facing.normalize()
    return facing^


def three_tones() -> List[Float32]:
    """Return a ramp of three flat tones: dark, middle and full."""
    var tones = List[Float32]()
    tones.append(0.2)
    tones.append(0.6)
    tones.append(1.0)
    return tones^


def test_a_cosine_maps_onto_the_whole_ramp() raises:
    # three.js reads at `dot * 0.5 + 0.5`, so the ramp covers every angle
    # and not just the lit half. That is why a toon surface never goes
    # black: facing straight away reads the ramp's left end.
    assert_equal(toon_coord(-1.0), Float32(0))
    assert_equal(toon_coord(0.0), Float32(0.5))
    assert_equal(toon_coord(1.0), Float32(1))
    assert_almost_equal(toon_coord(0.5), Float32(0.75), atol=TOLERANCE)


def test_the_fallback_ramp_has_two_tones_and_one_edge() raises:
    # three.js's `mix(vec3(0.7), vec3(1.0), smoothstep(0.7 - fw, 0.7 + fw,
    # coord))` where the coordinate has no width: the hard step.
    # `tests/test_derivatives.mojo` covers the antialiased edge.
    assert_equal(toon_step(0.0), TOON_SHADE)
    assert_equal(toon_step(TOON_EDGE - 0.001), TOON_SHADE)
    assert_equal(toon_step(TOON_EDGE), Float32(1))
    assert_equal(toon_step(1.0), Float32(1))


def test_a_ramp_is_read_as_a_lookup_table_with_its_ends_clamped() raises:
    # Nearest and never wrapped: a ramp is a table, not a picture. Three
    # tones split the range in thirds.
    assert_equal(toon_index(0.0, 3), 0)
    assert_equal(toon_index(0.33, 3), 0)
    assert_equal(toon_index(0.34, 3), 1)
    assert_equal(toon_index(0.67, 3), 2)
    assert_equal(toon_index(1.0, 3), 2)
    # A coordinate outside the range clamps rather than wrapping. Only a
    # hand-built call reaches these, since `toon_coord` cannot leave zero
    # to one, but the kernel indexes memory with the answer.
    assert_equal(toon_index(-0.5, 3), 0)
    assert_equal(toon_index(2.0, 3), 2)
    # One tone is a legal ramp, and every angle reads it.
    assert_equal(toon_index(0.0, 1), 0)
    assert_equal(toon_index(1.0, 1), 0)


def test_a_tone_comes_off_the_ramp_or_off_the_fallback() raises:
    assert_equal(toon_tone(1.0, no_ramp()), Float32(1))
    assert_equal(toon_tone(-1.0, no_ramp()), TOON_SHADE)
    assert_equal(toon_tone(1.0, three_tones()), Float32(1))
    assert_equal(toon_tone(-1.0, three_tones()), Float32(0.2))
    assert_equal(toon_tone(0.0, three_tones()), Float32(0.6))


def test_a_toon_surface_steps_where_a_lambert_one_fades() raises:
    # The whole point of the kind. Two normals a few degrees apart on the
    # same side of the edge read the same tone; a lambert surface reads
    # two different ones.
    var lighting = Lighting(lit_from(0, 0, 1))
    var square = lighting.toon_at(Vector3(0, 0, 1), ORIGIN, no_ramp())
    var tilted = lighting.toon_at(unit(0.2, 0, 1), ORIGIN, no_ramp())
    assert_equal(square.r, Float32(1))
    assert_equal(tilted.r, Float32(1))
    var smooth = lighting.intensity_at(unit(0.2, 0, 1), ORIGIN)
    assert_true(smooth.r < 1, "a lambert surface did not fade at all")
    # And across the edge it steps, rather than passing through the values
    # in between. The edge sits at a cosine of 0.4: these two are a cosine
    # of 0.5 and of 0.3, one either side of it.
    var above = lighting.toon_at(unit(0, 0.8660254, 0.5), ORIGIN, no_ramp())
    var below = lighting.toon_at(unit(0, 0.9539392, 0.3), ORIGIN, no_ramp())
    assert_equal(above.r, Float32(1))
    assert_almost_equal(below.r, TOON_SHADE, atol=TOLERANCE)


def test_a_toon_surface_turned_away_is_still_lit() raises:
    # three.js's ramp has no zero to clamp at, so a lamp behind the surface
    # reads the ramp's left end. That is what keeps the shaded side flat
    # instead of black, and it is the one place toon and lambert disagree
    # about whether a light counts at all.
    var lighting = Lighting(lit_from(0, 0, 1))
    var away = Vector3(0, 0, -1)
    assert_equal(lighting.intensity_at(away, ORIGIN).r, Float32(0))
    assert_almost_equal(
        lighting.toon_at(away, ORIGIN, no_ramp()).r, TOON_SHADE, atol=TOLERANCE
    )
    assert_almost_equal(
        lighting.toon_at(away, ORIGIN, three_tones()).r,
        Float32(0.2),
        atol=TOLERANCE,
    )
    # Alpha is not light and stays at one, as everywhere else.
    assert_equal(lighting.toon_at(away, ORIGIN, no_ramp()).a, Float32(1))


def test_a_toon_point_light_is_stepped_and_still_falls_off() raises:
    # The ramp replaces the cosine; the distance still attenuates, because
    # three.js folds the falloff into the light's color before the ramp
    # multiplies it.
    var lighting = bulb_at(0, 2, 0)
    # Two meters below, facing up: full tone, a quarter of the light.
    var below = lighting.toon_at(Vector3(0, 1, 0), ORIGIN, no_ramp())
    assert_almost_equal(below.r, Float32(0.25), atol=TOLERANCE)
    # Facing away: the ramp's low tone, still quartered.
    var away = lighting.toon_at(Vector3(0, -1, 0), ORIGIN, no_ramp())
    assert_almost_equal(away.r, Float32(0.25) * TOON_SHADE, atol=TOLERANCE)
    # A surface exactly on the bulb has no direction to be lit from, and is
    # skipped rather than dividing by zero.
    var on_it = lighting.toon_at(Vector3(0, 1, 0), Vector3(0, 2, 0), no_ramp())
    assert_equal(on_it.r, Float32(0))
    # A ramp of its own is read the same way.
    assert_almost_equal(
        lighting.toon_at(Vector3(0, -1, 0), ORIGIN, three_tones()).r,
        Float32(0.25) * 0.2,
        atol=TOLERANCE,
    )


def test_a_toon_spot_light_is_stepped_inside_its_cone_alone() raises:
    # The cone gates the light as it always did -- three.js's
    # `directLight.visible` -- and the ramp decides what arrives inside it.
    var scene = scene_with_lamp_at(0, 2, 0)
    scene.add_light(
        spot_light(WHITE, NodeId(0), FULL, 0.0, Angle(30.0, DEGREE))
    )
    var lighting = Lighting(scene)
    var inside = lighting.toon_at(Vector3(0, 1, 0), ORIGIN, no_ramp())
    assert_almost_equal(inside.r, Float32(0.25), atol=TOLERANCE)
    # Facing away inside the cone: the low tone, not nothing.
    var shaded_side = lighting.toon_at(Vector3(0, -1, 0), ORIGIN, no_ramp())
    assert_almost_equal(
        shaded_side.r, Float32(0.25) * TOON_SHADE, atol=TOLERANCE
    )
    # Outside the cone nothing arrives, whatever the ramp says.
    var outside = lighting.toon_at(
        Vector3(0, 1, 0), Vector3(4, 0, 0), no_ramp()
    )
    assert_equal(outside.r, Float32(0))
    # And a surface exactly on the bulb is skipped.
    var on_it = lighting.toon_at(Vector3(0, 1, 0), Vector3(0, 2, 0), no_ramp())
    assert_equal(on_it.r, Float32(0))


def test_a_toon_surface_takes_its_indirect_light_unstepped() raises:
    # three.js reflects an ambient light and a hemisphere light through
    # `RE_IndirectDiffuse`, which no ramp touches. So both reach a toon
    # surface exactly as they reach a lambert one.
    var scene = scene_with_lamp_at(0, 4, 0)
    scene.add_light(ambient_light(WHITE, 0.25 * FULL))
    scene.add_light(hemisphere_light(WHITE, Color(0, 0, 0), NodeId(0), FULL))
    var lighting = Lighting(scene)
    for facing in [Vector3(0, 1, 0), Vector3(0, -1, 0), Vector3(1, 0, 0)]:
        assert_equal(
            lighting.toon_at(facing, ORIGIN, no_ramp()).r,
            lighting.intensity_at(facing, ORIGIN).r,
        )
    # Facing the sky: a quarter ambient plus all of the sky.
    var up = lighting.toon_at(Vector3(0, 1, 0), ORIGIN, no_ramp())
    assert_almost_equal(up.r, Float32(1.25), atol=TOLERANCE)


# --- which way is up for the camera ----------------------------------------


def test_the_cameras_up_axis_is_carried_and_made_unit_length() raises:
    # Only a `MATCAP` material reads it, for the frame it is looked up in.
    # World up is the default, which is what an upright camera has.
    var scene = scene_with_lamp_at(0, 0, 1)
    assert_equal(Lighting(scene).up.y, Float32(1))
    assert_equal(Lighting(scene).up.x, Float32(0))
    assert_equal(Lighting.uniform().up.y, Float32(1))
    # Normalized on the way in, so no fragment has to.
    var rolled = Lighting(scene, Layers.all(), ORIGIN, ORIGIN, Vector3(0, 0, 3))
    assert_equal(rolled.up.z, Float32(1))
    assert_equal(rolled.up.y, Float32(0))
    var tilted = Lighting(scene, Layers.all(), ORIGIN, ORIGIN, Vector3(3, 4, 0))
    assert_almost_equal(tilted.up.x, Float32(0.6), atol=TOLERANCE)
    assert_almost_equal(tilted.up.y, Float32(0.8), atol=TOLERANCE)
    # A zero vector names no frame and is left as it is.
    var none = Lighting(scene, Layers.all(), ORIGIN, ORIGIN, Vector3(0, 0, 0))
    assert_equal(none.up.length(), Float32(0))


# --- The physical lobe ------------------------------------------------------


def a_chalk() -> PhysicalSurface:
    """Return a white dielectric: what a default standard material is made
    of."""
    return physical_surface(Vector3(1, 1, 1), DIELECTRIC_F0, 0, 1)


def a_metal() -> PhysicalSurface:
    """Return a red metal."""
    return physical_surface(Vector3(1, 0, 0), DIELECTRIC_F0, 1, 1)


comptime NONE = Reflected(Vector3(0, 0, 0), Vector3(0, 0, 0), Vector3(0, 0, 0))
comptime DARK = Vector3(0, 0, 0)


def sent(
    direct: Reflected,
    surface: PhysicalSurface,
    roughness: Float32,
    dot_nv: Float32,
    irradiance: Vector3 = DARK,
    radiance: Vector3 = DARK,
    glow: Vector3 = DARK,
    coat: Float32 = 0,
    coat_radiance: Vector3 = DARK,
    occlusion: Float32 = 1,
    transmission: Float32 = 0,
    transmitted: Vector3 = DARK,
    layers: PhysicalLayers = PhysicalLayers(),
    coat_roughness: Float32 = ROUGHNESS_FLOOR,
) -> Vector3:
    """Return `physical_outgoing` of a surface seen at `dot_nv`, its coat
    too, with the split-sum table read as the rasterizer reads it."""
    return physical_outgoing(
        direct,
        irradiance,
        surface.seen(dfg_lookup(dot_nv, roughness)),
        roughness,
        dot_nv,
        radiance,
        glow,
        coat,
        coat_roughness,
        dot_nv,
        dfg_lookup(dot_nv, coat_roughness),
        coat_radiance,
        occlusion,
        transmission,
        transmitted,
        layers,
    )


def test_schlick_rises_from_f0_head_on_to_f90_at_a_grazing_angle() raises:
    # Head on, three.js's exp2 spelling leaves a fresnel of 2^-12.5, so the
    # reflectance is f0 to within a part in five thousand.
    var head_on = f_schlick(Vector3(0.04, 0.5, 1), 1, 1)
    assert_almost_equal(head_on.x, Float32(0.04), atol=1e-3)
    assert_almost_equal(head_on.y, Float32(0.5), atol=1e-3)
    assert_almost_equal(head_on.z, Float32(1), atol=1e-3)
    # At a grazing angle the fresnel is exactly one, so the answer is f90
    # whatever f0 was.
    var grazing = f_schlick(Vector3(0.04, 0.5, 1), 0.25, 0)
    assert_equal(grazing.x, Float32(0.25))
    assert_equal(grazing.y, Float32(0.25))
    assert_equal(grazing.z, Float32(0.25))
    # blinn_phong reads the same function, with an f90 of one.
    var rim = blinn_phong(
        Vector3(1, 0, 0),
        Vector3(-1, 0.001, 0),
        Vector3(0, 1, 0),
        Vector3(0, 0, 0),
        0,
    )
    assert_true(rim.x > 0, "a black specular caught no rim")


def test_ggx_head_on_is_the_reflectance_over_four_alpha_squared() raises:
    # Light, eye and normal all along z: every dot saturates to one, the
    # visibility term is a quarter, and the lobe is one over alpha
    # squared, alpha being the roughness squared. At a roughness of a
    # half that is sixteen; a quarter of sixteen is four.
    var sent = ggx(UP_Z, UP_Z, UP_Z, Vector3(1, 1, 1), 1, 0.5)
    assert_almost_equal(sent.x, Float32(4.0), atol=1e-2)
    assert_almost_equal(sent.y, Float32(4.0), atol=1e-2)
    # Tinted by f0, per channel.
    var tinted = ggx(UP_Z, UP_Z, UP_Z, Vector3(0.5, 0, 1), 1, 0.5)
    assert_almost_equal(tinted.x, Float32(2.0), atol=1e-2)
    assert_almost_equal(tinted.y, Float32(0.0), atol=1e-2)
    assert_almost_equal(tinted.z, Float32(4.0), atol=1e-2)
    # A roughness of one is the widest lobe: alpha squared is one, and the
    # answer is a quarter of f0.
    var rough = ggx(UP_Z, UP_Z, UP_Z, Vector3(1, 1, 1), 1, 1.0)
    assert_almost_equal(rough.x, Float32(0.25), atol=1e-3)
    # Smoother is a tighter, brighter lobe.
    var smooth = ggx(UP_Z, UP_Z, UP_Z, Vector3(1, 1, 1), 1, 0.25)
    assert_true(smooth.x > sent.x, "a smoother surface made a dimmer lobe")


def test_ggx_reflects_nothing_off_a_surface_turned_away() raises:
    # From the light, from the eye, or with no half direction at all.
    var from_light = ggx(-UP_Z, UP_Z, UP_Z, Vector3(1, 1, 1), 1, 0.5)
    assert_equal(from_light.x, Float32(0))
    var from_eye = ggx(UP_Z, -UP_Z, UP_Z, Vector3(1, 1, 1), 1, 0.5)
    assert_equal(from_eye.y, Float32(0))
    # Edge-on to the light, with a half direction that is not zero: still
    # nothing.
    var edge_light = ggx(Vector3(1, 0, 0), UP_Z, UP_Z, Vector3(1, 1, 1), 1, 0.5)
    assert_equal(edge_light.x, Float32(0))
    var opposite = ggx(
        Vector3(1, 0, 0), Vector3(-1, 0, 0), UP_Z, Vector3(1, 1, 1), 1, 0.5
    )
    assert_equal(opposite.z, Float32(0))
    # Off to the side of the half vector, the lobe is small but not zero.
    var aside = Vector3(1, 0, 1)
    aside.normalize()
    var side = ggx(aside, UP_Z, UP_Z, Vector3(1, 1, 1), 1, 0.5)
    assert_true(side.x > 0, "a lit surface reflected nothing")
    assert_true(side.x < 4.0, "the lobe did not fall off")


def test_ggx_runs_to_the_silhouette_as_three_js_does() raises:
    # Edge-on to the eye, three.js's BRDF_GGX is not zero: the visibility
    # term's denominator is held off zero. Here F is 1, V is 0.5 / alpha
    # and D is a2 / (0.5 (a2 - 1) + 1)^2, so the lobe is 0.4429.
    var edge_eye = ggx(UP_Z, Vector3(1, 0, 0), UP_Z, Vector3(1, 1, 1), 1, 0.5)
    assert_almost_equal(edge_eye.x, 0.442907, atol=1e-5)
    # Grazing, with the light low on the far side: three.js r180 gives
    # 7.7357, without its 1/pi.
    var light = Vector3(-0.9, 0, 0.43)
    light.normalize()
    var grazing = ggx(
        light, Vector3(1, 0, 0), UP_Z, Vector3(0.04, 0.04, 0.04), 1, 0.5
    )
    assert_almost_equal(grazing.x, 7.7357, atol=1e-3)


def test_the_split_sum_table_is_three_js_own() raises:
    # At a texel's center the lookup is the texel: the first is 0x30b5 and
    # 0x3ad1 as half floats in three.js's `DFGLUTData.js`.
    var first = dfg_lookup(0.5 / 16.0, 0.5 / 16.0)
    assert_equal(first.x, Float32(0.1470947265625))
    assert_equal(first.y, Float32(0.85205078125))
    # Past an edge it is clamped onto it, on both axes.
    var corner = dfg_lookup(0, 0)
    assert_equal(corner.x, first.x)
    assert_equal(corner.y, first.y)
    var far = dfg_lookup(1, 1)
    var last = dfg_lookup(15.5 / 16.0, 15.5 / 16.0)
    assert_almost_equal(far.x, last.x, atol=1e-7)
    assert_almost_equal(far.y, last.y, atol=1e-7)
    # Half way between two texels it is half of each: the first and the
    # second along the roughness, then the first and the one a row down.
    var second = dfg_lookup(0.5 / 16.0, 1.5 / 16.0)
    var between = dfg_lookup(0.5 / 16.0, 1.0 / 16.0)
    assert_almost_equal(between.x, (first.x + second.x) / 2, atol=1e-6)
    assert_almost_equal(between.y, (first.y + second.y) / 2, atol=1e-6)
    assert_equal(second.x, Float32(0.16552734375))
    var down = dfg_lookup(1.5 / 16.0, 0.5 / 16.0)
    var half_down = dfg_lookup(1.0 / 16.0, 0.5 / 16.0)
    assert_almost_equal(half_down.x, (first.x + down.x) / 2, atol=1e-6)
    # A smooth surface seen head on keeps almost all of the radiance, and a
    # rough one less.
    var smooth = dfg_lookup(1, 0)
    assert_almost_equal(smooth.x + smooth.y, Float32(1.0), atol=1e-2)
    assert_true(far.x + far.y < smooth.x + smooth.y, "rougher kept more")
    # And the environment BRDF is f0 times the one and f90 times the other.
    var fab = dfg_lookup(0.5, 0.5)
    var part = environment_brdf(fab, Vector3(0.04, 0.5, 1), 0.75)
    assert_almost_equal(part.x, 0.04 * fab.x + 0.75 * fab.y, atol=TOLERANCE)
    assert_almost_equal(part.y, 0.5 * fab.x + 0.75 * fab.y, atol=TOLERANCE)
    assert_almost_equal(part.z, 1.0 * fab.x + 0.75 * fab.y, atol=TOLERANCE)


def test_a_metal_reflects_its_color_and_scatters_none() raises:
    # A dielectric scatters its color and reflects four percent; a metal
    # scatters nothing and reflects its color; half way is half of each.
    var chalk = a_chalk()
    assert_equal(chalk.diffuse.x, Float32(1))
    assert_almost_equal(chalk.specular.x, Float32(0.04), atol=TOLERANCE)
    assert_equal(chalk.f90, Float32(1))
    var metal = a_metal()
    assert_equal(metal.diffuse.x, Float32(0))
    assert_equal(metal.specular.x, Float32(1))
    assert_almost_equal(metal.specular.y, Float32(0), atol=TOLERANCE)
    var half = physical_surface(Vector3(1, 0, 0), DIELECTRIC_F0, 0.5, 0.5)
    assert_equal(half.diffuse.x, Float32(0.5))
    assert_almost_equal(half.specular.x, Float32(0.52), atol=TOLERANCE)
    # The colors before the mix are kept: the base, and the dielectric's.
    assert_equal(half.color.x, Float32(1))
    assert_equal(half.dielectric.x, DIELECTRIC_F0.x)
    # The grazing reflectance is the specular intensity for a dielectric,
    # one for a metal, mixed between.
    assert_equal(half.f90, Float32(0.75))
    assert_equal(
        physical_surface(Vector3(1, 1, 1), DIELECTRIC_F0, 0, 0.25).f90,
        Float32(0.25),
    )
    # The rough diffuse lobe and the lobe back are held from zero to one.
    var rough = physical_surface(Vector3(1, 1, 1), DIELECTRIC_F0, 0, 1, 2, 3)
    assert_equal(rough.diffuse_roughness, Float32(1))
    assert_equal(rough.retroreflectivity, Float32(1))
    # Seen from an angle, a lobe is raised by what one bounce loses.
    var seen = half.seen(Vector2(0.5, 0.3))
    assert_equal(seen.fab.y, Float32(0.3))
    assert_almost_equal(
        seen.compensation.x, 1 + half.specular.x * 0.25, atol=1e-6
    )


def test_a_roughness_is_floored_and_capped() raises:
    assert_equal(floored_roughness(0), ROUGHNESS_FLOOR)
    assert_equal(floored_roughness(0.5), Float32(0.5))
    assert_equal(floored_roughness(2), Float32(1))
    assert_equal(floored_roughness(1), Float32(1))


def test_a_geometric_roughness_is_added_after_the_floor() raises:
    # three.js: max(roughness, 0.045), plus the geometric roughness, then
    # at most one.
    assert_equal(floored_roughness(0, 0.25), ROUGHNESS_FLOOR + 0.25)
    assert_equal(floored_roughness(0.5, 0.25), Float32(0.75))
    assert_equal(floored_roughness(0.9, 0.25), Float32(1))


def test_the_geometric_roughness_is_the_largest_change_of_the_normal() raises:
    # max(abs(dFdx(n)), abs(dFdy(n))), then the largest of the three.
    assert_equal(
        geometry_roughness(Vector3(0, 0, 0), Vector3(0, 0, 0)), Float32(0)
    )
    assert_equal(
        geometry_roughness(Vector3(-0.3, 0.1, 0), Vector3(0.2, -0.05, 0)),
        Float32(0.3),
    )
    assert_equal(
        geometry_roughness(Vector3(0.1, 0.2, 0), Vector3(0, -0.4, 0.05)),
        Float32(0.4),
    )
    assert_equal(
        geometry_roughness(Vector3(0.01, 0, -0.6), Vector3(0, 0, 0.5)),
        Float32(0.6),
    )


def test_the_outgoing_light_sums_the_parts_and_the_glow() raises:
    # With nothing around it, a surface sends its direct diffuse light, its
    # direct highlight and its glow, and no more.
    var direct = Reflected(
        Vector3(0.1, 0.2, 0.3), Vector3(0.01, 0.02, 0.03), Vector3(9, 9, 9)
    )
    var surface = physical_surface(Vector3(1, 0.5, 0), DIELECTRIC_F0, 0, 1)
    var glow = Vector3(0.001, 0.002, 0.003)
    var out = sent(direct, surface, 1, 1, glow=glow)
    assert_almost_equal(out.x, 0.1 + 0.01 + 0.001, atol=TOLERANCE)
    assert_almost_equal(out.y, 0.2 + 0.02 + 0.002, atol=TOLERANCE)
    assert_almost_equal(out.z, 0.3 + 0.03 + 0.003, atol=TOLERANCE)
    # What arrives from every side scatters through the color, less what the
    # dielectric reflects, whatever the color is.
    var around = Vector3(0.5, 0.5, 0.5)
    var lit = sent(direct, surface, 1, 1, irradiance=around, glow=glow)
    var red = lit.x - out.x
    assert_true(red < 0.5, "the interface reflected nothing")
    assert_true(red > 0.45, "the interface reflected too much")
    assert_almost_equal(lit.y - out.y, red / 2, atol=1e-6)
    assert_almost_equal(lit.z, out.z, atol=TOLERANCE)


def test_an_ao_texel_dims_by_its_intensity() raises:
    # three.js's `(texel - 1) * intensity + 1`: white occludes nothing,
    # an intensity of zero switches the map off, and one takes the texel.
    assert_equal(ambient_occlusion(1, 3), Float32(1))
    assert_equal(ambient_occlusion(0.5, 0), Float32(1))
    assert_equal(ambient_occlusion(0.25, 1), Float32(0.25))
    assert_equal(ambient_occlusion(0, 0.5), Float32(0.5))


def test_a_reflection_is_occluded_less_where_the_surface_faces_the_eye() raises:
    # Nothing occluded keeps the whole reflection, whatever the angle.
    for dot_nv in [Float32(0), Float32(0.5), Float32(1)]:
        for rough in [ROUGHNESS_FLOOR, Float32(0.5), Float32(1)]:
            assert_equal(specular_occlusion(dot_nv, 1, rough), Float32(1))
    # three.js's `pow(dotNV + ao, exp2(-16 r - 1)) - 1 + ao`, saturated.
    # At a roughness of zero the power is a half: the square root of 1.3.
    assert_almost_equal(
        specular_occlusion(0.8, 0.5, 0),
        Float32(1.1401754 - 1 + 0.5),
        atol=TOLERANCE,
    )
    # Edge-on and fully occluded, nothing arrives.
    assert_equal(specular_occlusion(0, 0, 0.5), Float32(0))
    # An intensity above one can make the occlusion negative; the power's
    # base is floored at zero there, and the answer is saturated.
    assert_equal(specular_occlusion(0.5, -1, 0.5), Float32(0))


def test_occluded_light_dims_the_indirect_part_and_adds_the_baked() raises:
    var out = occluded_light(
        Vector3(1, 2, 3),
        Vector3(0.5, 0.5, 0.5),
        Vector3(0.1, 0.2, 0.3),
        0.5,
    )
    # The direct part, then the indirect part and the baked light halved.
    assert_almost_equal(out.x, 0.5 + 0.3, atol=TOLERANCE)
    assert_almost_equal(out.y, 1.5 + 0.35, atol=TOLERANCE)
    assert_almost_equal(out.z, 2.5 + 0.4, atol=TOLERANCE)


def test_a_pale_crevice_bounces_light_and_a_dark_one_does_not() raises:
    # three.js's `computeMultiBounceOcclusion`: a cubic in the visibility,
    # its coefficients linear in the albedo.
    var out = multi_bounce_occlusion(0.5, Vector3(1, 0.5, 0))
    assert_almost_equal(
        out.x, ((1.708 * 0.5 - 4.1534) * 0.5 + 3.4455) * 0.5, atol=1e-6
    )
    assert_almost_equal(
        out.y, ((0.6878 * 0.5 - 1.75585) * 0.5 + 2.0679) * 0.5, atol=1e-6
    )
    # Never darker than the visibility: black walls pass nothing on.
    assert_equal(out.z, Float32(0.5))
    assert_equal(multi_bounce_occlusion(0, Vector3(1, 1, 1)).x, Float32(0))


def test_an_occlusion_dims_a_physical_surfaces_indirect_light() raises:
    # The direct terms are not dimmed. The diffuse indirect term is, by the
    # occlusion of its own color.
    var direct = Reflected(
        Vector3(0.1, 0.2, 0.3), Vector3(0.01, 0.02, 0.03), Vector3(0, 0, 0)
    )
    var surface = physical_surface(Vector3(1, 0.5, 0), DIELECTRIC_F0, 0, 1)
    var around = Vector3(0.5, 0.5, 0.5)
    var open = sent(NONE, surface, 1, 1, irradiance=around)
    var shut = sent(direct, surface, 1, 1, irradiance=around, occlusion=0.5)
    var kept = multi_bounce_occlusion(0.5, surface.diffuse)
    assert_almost_equal(shut.x, 0.11 + open.x * kept.x, atol=1e-6)
    assert_almost_equal(shut.y, 0.22 + open.y * kept.y, atol=1e-6)
    # A metal's reflection is dimmed by the specular occlusion, bounced in
    # the metal's color.
    var white = Vector3(1, 1, 1)
    var metal = a_metal()
    var bright = sent(NONE, metal, 0.5, 0.8, radiance=white)
    var dimmed = sent(NONE, metal, 0.5, 0.8, radiance=white, occlusion=0.25)
    var shade = specular_occlusion(0.8, 0.25, 0.5)
    assert_true(shade < 1)
    assert_almost_equal(
        dimmed.x,
        bright.x * multi_bounce_occlusion(shade, metal.specular).x,
        atol=1e-6,
    )
    # A coat's reflection is dimmed by the coat's own specular occlusion,
    # and a sheen's by the occlusion itself.
    var gloss = sent(NONE, a_chalk(), 1, 0.4, coat=1, coat_radiance=white)
    var dull = sent(
        NONE, a_chalk(), 1, 0.4, coat=1, coat_radiance=white, occlusion=0.5
    )
    assert_true(gloss.x > 0)
    assert_almost_equal(
        dull.x,
        gloss.x * specular_occlusion(0.4, 0.5, ROUGHNESS_FLOOR),
        atol=1e-6,
    )
    var black = physical_surface(DARK, DIELECTRIC_F0, 0, 1)
    var cloth = _cloth(Vector3(1, 0, 0))
    var fuzz = sent(NONE, black, 1, 0.4, irradiance=white, layers=cloth)
    var flat = sent(
        NONE, black, 1, 0.4, irradiance=white, layers=cloth, occlusion=0.5
    )
    assert_true(fuzz.x > 0)
    assert_almost_equal(flat.x, fuzz.x * 0.5, atol=1e-6)


def test_a_clear_coat_dims_what_is_under_it_and_adds_its_own_gloss() raises:
    # A full coat seen head on dims the surface by its four percent and
    # adds the coat's own reflection on top.
    var direct = Reflected(
        Vector3(1, 1, 1), Vector3(0, 0, 0), Vector3(0.5, 0.5, 0.5)
    )
    var out = sent(direct, a_chalk(), 1, 1, coat=1)
    assert_almost_equal(out.x, 1 * (1 - 0.04) + 0.5, atol=1e-3)
    # Half a coat dims by half as much and adds half the gloss.
    var half = sent(direct, a_chalk(), 1, 1, coat=0.5)
    assert_almost_equal(half.x, 1 * (1 - 0.02) + 0.25, atol=1e-3)


def test_an_environment_reflects_through_the_split_sum() raises:
    # A metal reflects the radiance once through the environment BRDF, and
    # the light that bounces twice on top of it: more than one bounce, and
    # never more than arrived.
    var white = Vector3(1, 1, 1)
    var metal = a_metal()
    var out = sent(NONE, metal, 0.5, 0.8, radiance=white)
    var single = environment_brdf(dfg_lookup(0.8, 0.5), metal.specular, 1)
    assert_true(out.x > single.x, "the second bounce was lost")
    assert_true(out.x <= 1, "a metal reflected more than it received")
    # A white dielectric in a white room sends back all of it, scattered or
    # reflected.
    var lit = sent(NONE, a_chalk(), 1, 1, irradiance=white, radiance=white)
    assert_almost_equal(lit.x, Float32(1), atol=1e-6)
    # A coated surface adds the coat's reflection of its own radiance.
    var coated = sent(
        NONE, a_chalk(), 1, 1, coat=1, coat_radiance=white, coat_roughness=0.5
    )
    var gloss = environment_brdf(dfg_lookup(1, 0.5), CLEARCOAT_F0, 1)
    assert_almost_equal(coated.x, gloss.x, atol=1e-6)


def test_an_ambient_and_a_hemisphere_light_are_reflected() raises:
    # A physical surface reflects them as a distant room: the ambient light
    # from every side, the hemisphere light as a sky over a ground.
    var scene = Scene()
    var sky = Object3D()
    sky.set_position(0, 1, 0)
    var sky_node = scene.add(sky^)
    scene.add_light(hemisphere_light(WHITE, Color(0, 0, 0), sky_node, FULL))
    scene.update()
    var lighting = Lighting(scene, Layers.all(), Vector3(0, 0, 4))
    var up = Vector3(0, 1, 0)
    assert_almost_equal(
        lighting.radiance_at(up, up, up, 0.045).x, Float32(1), atol=1e-4
    )
    assert_almost_equal(
        lighting.radiance_at(-up, -up, -up, 0.045).x, Float32(0), atol=1e-4
    )
    # Along the horizon it is half of each, whatever the roughness.
    assert_equal(lighting.radiance_at(UP_Z, UP_Z, UP_Z, 0.5).x, Float32(0.5))
    scene.add_light(ambient_light(WHITE, FULL))
    scene.update()
    var both = Lighting(scene, Layers.all(), Vector3(0, 0, 4))
    assert_almost_equal(
        both.radiance_at(UP_Z, UP_Z, UP_Z, 0.5).x, Float32(1.5), atol=1e-6
    )


def test_a_rough_reflection_blurs_the_horizon() raises:
    # At a roughness of one the weight is the irradiance's cosine weight.
    assert_almost_equal(
        hemisphere_radiance_weight(0.6, 0, 0, 1), Float32(0.8), atol=1e-6
    )
    # A mirror sees the horizon as an edge, and a pixel wider than the
    # distance to it sees part of each side: 0.1 / (0.3 + 0.1) + 0.5.
    assert_almost_equal(
        hemisphere_radiance_weight(0.1, 0, 0, 0), Float32(1), atol=1e-6
    )
    assert_almost_equal(
        hemisphere_radiance_weight(0.1, 0.24, 0.32, 0), Float32(0.75), atol=1e-6
    )
    # On the horizon a mirror's lobe has no width: the floor keeps it half.
    assert_equal(hemisphere_radiance_weight(0, 0, 0, 0), Float32(0.5))


def test_a_glance_looks_along_the_mirrored_view_or_back() raises:
    var eye = Vector3(0.6, 0, 0.8)
    var still = Glance(UP_Z, eye)
    var ahead = still.look(0, PhysicalLayers(), False)
    assert_almost_equal(ahead[0].x, Float32(-0.6), atol=1e-6)
    assert_equal(ahead[1].x, ahead[0].x)
    assert_equal(ahead[2].x, ahead[0].x)
    var back = still.look(0, PhysicalLayers(), True)
    assert_almost_equal(back[0].x, Float32(0.6), atol=1e-6)
    # A normal that turns between pixels turns each look.
    var turning = Glance(
        UP_Z, eye, Vector3(1, 0, 0), eye, Vector3(0, 1, 0), eye
    )
    var looked = turning.look(0, PhysicalLayers(), False)
    assert_equal(looked[0].x, ahead[0].x)
    # One pixel right the normal is halfway to x: the view mirrors to z, x.
    assert_almost_equal(looked[1].x, Float32(0.8), atol=1e-6)
    assert_almost_equal(looked[1].z, Float32(0.6), atol=1e-6)
    assert_almost_equal(looked[2].y, Float32(0.8), atol=1e-6)


def test_a_rough_diffuse_lobe_and_a_lobe_back_change_a_lamps_light() raises:
    # Lit and seen from one side at sixty degrees: the rough diffuse lobe
    # sends more light back, and so does the retroreflective highlight.
    var side = Vector3(Float32(sqrt(3.0) / 2), 0, 0.5)
    var white = Vector3(1, 1, 1)
    var smooth = physical_surface(Vector3(0.5, 0.5, 0.5), DIELECTRIC_F0, 0, 1)
    var stone = physical_surface(Vector3(0.5, 0.5, 0.5), DIELECTRIC_F0, 0, 1, 1)
    var sign = physical_surface(
        Vector3(0.5, 0.5, 0.5), DIELECTRIC_F0, 0, 1, 0, 1
    )
    var lit = List[Reflected]()
    for surface in [smooth, stone, sign]:
        lit.append(
            physical_light(
                NONE,
                white,
                0.5,
                0,
                side,
                side,
                UP_Z,
                UP_Z,
                surface,
                0.3,
                ROUGHNESS_FLOOR,
            )
        )
    assert_true(lit[1].diffuse.x > lit[0].diffuse.x * 1.1)
    assert_equal(lit[1].specular.x, lit[0].specular.x)
    assert_true(lit[2].specular.x > lit[0].specular.x * 10)


def test_a_physical_surface_under_a_lamp_scatters_and_reflects() raises:
    # One white light straight on at full strength, the camera up the z
    # axis: a white dielectric scatters 0.96, and its lobe is a quarter of
    # four percent; a red metal scatters nothing and its lobe is a quarter
    # of red. Nothing on the coat when there is none.
    var scene = lit_from(0, 0, 1)
    var lighting = Lighting(scene, Layers.all(), Vector3(0, 0, 4))
    var chalk = lighting.physical_at(
        UP_Z, UP_Z, ORIGIN, a_chalk(), 1, 0, ROUGHNESS_FLOOR
    )
    # The diffuse layer gets what the interface did not reflect.
    assert_almost_equal(chalk.diffuse.x, Float32(0.96), atol=1e-3)
    assert_almost_equal(chalk.specular.x, Float32(0.01), atol=1e-3)
    assert_equal(chalk.clearcoat.x, Float32(0))
    var metal = lighting.physical_at(
        UP_Z, UP_Z, ORIGIN, a_metal(), 1, 0, ROUGHNESS_FLOOR
    )
    assert_equal(metal.diffuse.x, Float32(0))
    assert_almost_equal(metal.specular.x, Float32(0.25), atol=1e-3)
    assert_almost_equal(metal.specular.y, Float32(0), atol=1e-3)
    # A coat reflects on its own normal, and a smooth one is very bright
    # at its center.
    var coated = lighting.physical_at(
        UP_Z, UP_Z, ORIGIN, a_chalk(), 1, 1, ROUGHNESS_FLOOR
    )
    assert_true(coated.clearcoat.x > 1, "a smooth coat made no gloss")
    assert_equal(coated.diffuse.x, chalk.diffuse.x)
    # Turned away from the light, nothing arrives on either normal.
    var away = lighting.physical_at(
        -UP_Z, -UP_Z, ORIGIN, a_chalk(), 1, 1, ROUGHNESS_FLOOR
    )
    assert_equal(away.diffuse.x, Float32(0))
    assert_equal(away.specular.x, Float32(0))
    assert_equal(away.clearcoat.x, Float32(0))
    # A coat turned toward the light on a surface turned away still
    # glosses, and the other way round still scatters.
    var coat_only = lighting.physical_at(
        -UP_Z, UP_Z, ORIGIN, a_chalk(), 1, 1, ROUGHNESS_FLOOR
    )
    assert_equal(coat_only.diffuse.x, Float32(0))
    assert_true(coat_only.clearcoat.x > 0, "the coat took no light")
    var surface_only = lighting.physical_at(
        UP_Z, -UP_Z, ORIGIN, a_chalk(), 1, 1, ROUGHNESS_FLOOR
    )
    assert_equal(surface_only.clearcoat.x, Float32(0))
    assert_true(surface_only.diffuse.x > 0, "the surface took no light")
    # A surface exactly at a converging camera has no direction to be seen
    # along, and takes nothing.
    var on_camera = Lighting(scene, Layers.all(), ORIGIN).physical_at(
        UP_Z, UP_Z, ORIGIN, a_chalk(), 1, 0, ROUGHNESS_FLOOR
    )
    assert_equal(on_camera.diffuse.x, Float32(0))


def test_a_physical_point_light_falls_off_and_a_spot_light_stops() raises:
    var scene = Scene()
    var near_node = scene.add(Object3D())
    var bulb = Object3D()
    bulb.set_position(0, 0, 1)
    var bulb_node = scene.add(bulb^)
    scene.add_light(point_light(WHITE, bulb_node, FULL))
    scene.update()
    var lighting = Lighting(scene, Layers.all(), Vector3(0, 0, 4))
    var close = lighting.physical_at(
        UP_Z, UP_Z, ORIGIN, a_chalk(), 1, 1, ROUGHNESS_FLOOR
    )
    var far = lighting.physical_at(
        UP_Z, UP_Z, Vector3(0, 0, -1), a_chalk(), 1, 1, ROUGHNESS_FLOOR
    )
    assert_true(close.diffuse.x > far.diffuse.x, "the bulb did not fall off")
    assert_true(close.specular.x > far.specular.x, "the lobe did not fall off")
    assert_true(close.clearcoat.x > 0, "the coat took nothing from a bulb")
    # A surface exactly on the bulb has no direction to be lit from, and
    # one turned from it on both normals takes nothing.
    var on_bulb = lighting.physical_at(
        UP_Z, UP_Z, Vector3(0, 0, 1), a_chalk(), 1, 1, ROUGHNESS_FLOOR
    )
    assert_equal(on_bulb.diffuse.x, Float32(0))
    var away = lighting.physical_at(
        -UP_Z, -UP_Z, ORIGIN, a_chalk(), 1, 1, ROUGHNESS_FLOOR
    )
    assert_equal(away.diffuse.x, Float32(0))
    # With no coat, the bulb lights the surface alone.
    var uncoated = lighting.physical_at(
        UP_Z, UP_Z, ORIGIN, a_chalk(), 1, 0, ROUGHNESS_FLOOR
    )
    assert_equal(uncoated.clearcoat.x, Float32(0))
    assert_equal(uncoated.diffuse.x, close.diffuse.x)
    # And a coat turned toward the bulb on a surface turned away glosses.
    var coat_only = lighting.physical_at(
        -UP_Z, UP_Z, ORIGIN, a_chalk(), 1, 1, ROUGHNESS_FLOOR
    )
    assert_equal(coat_only.diffuse.x, Float32(0))
    assert_true(coat_only.clearcoat.x > 0, "the coat took nothing from a bulb")
    _ = near_node
    # A spot light, aimed down at the origin from above: lit inside the
    # cone and not outside it, on both normals.
    var stage = Scene()
    var target = stage.add(Object3D())
    var lamp = Object3D()
    lamp.set_position(0, 0, 2)
    var lamp_node = stage.add(lamp^)
    stage.add_light(
        spot_light(
            WHITE, lamp_node, FULL, target=target, angle=Angle(20.0, DEGREE)
        )
    )
    stage.update()
    var spots = Lighting(stage, Layers.all(), Vector3(0, 0, 4))
    var inside = spots.physical_at(
        UP_Z, UP_Z, ORIGIN, a_chalk(), 1, 1, ROUGHNESS_FLOOR
    )
    assert_true(inside.diffuse.x > 0, "the cone lit nothing at its center")
    assert_true(inside.clearcoat.x > 0, "the cone glossed no coat")
    var outside = spots.physical_at(
        UP_Z, UP_Z, Vector3(5, 0, 0), a_chalk(), 1, 1, ROUGHNESS_FLOOR
    )
    assert_equal(outside.diffuse.x, Float32(0))
    var on_lamp = spots.physical_at(
        UP_Z, UP_Z, Vector3(0, 0, 2), a_chalk(), 1, 1, ROUGHNESS_FLOOR
    )
    assert_equal(on_lamp.diffuse.x, Float32(0))
    var turned = spots.physical_at(
        -UP_Z, -UP_Z, ORIGIN, a_chalk(), 1, 1, ROUGHNESS_FLOOR
    )
    assert_equal(turned.diffuse.x, Float32(0))
    var coat_up = spots.physical_at(
        -UP_Z, UP_Z, ORIGIN, a_chalk(), 1, 1, ROUGHNESS_FLOOR
    )
    assert_equal(coat_up.diffuse.x, Float32(0))
    assert_true(coat_up.clearcoat.x > 0, "the coat took nothing from a spot")
    var bare = spots.physical_at(
        UP_Z, UP_Z, ORIGIN, a_chalk(), 1, 0, ROUGHNESS_FLOOR
    )
    assert_equal(bare.clearcoat.x, Float32(0))
    assert_equal(bare.diffuse.x, inside.diffuse.x)


def test_the_indirect_light_is_the_ambient_and_the_hemispheres() raises:
    # With no light that has a direction, the indirect term is the whole
    # of what arrives, to the bit: the same sums in the same order.
    var scene = Scene()
    var sky = Object3D()
    sky.set_position(0, 1, 0)
    var sky_node = scene.add(sky^)
    scene.add_light(ambient_light(Color(40, 80, 120), 0.5))
    scene.add_light(hemisphere_light(WHITE, Color(60, 30, 0), sky_node, FULL))
    scene.update()
    var lighting = Lighting(scene)
    for normal in [UP_Z, Vector3(0, 1, 0), Vector3(0, -1, 0)]:
        var indirect = lighting.indirect_at(normal, ORIGIN)
        var arriving = lighting.intensity_at(normal, ORIGIN)
        assert_equal(indirect.r, arriving.r)
        assert_equal(indirect.g, arriving.g)
        assert_equal(indirect.b, arriving.b)
        assert_equal(indirect.a, Float32(1))
    # A directional light adds to what arrives and not to the indirect.
    var lit = lit_from(0, 0, 1)
    var direct = Lighting(lit)
    assert_equal(direct.indirect_at(UP_Z, ORIGIN).r, Float32(0))
    assert_true(direct.intensity_at(UP_Z, ORIGIN).r > 0, "the lamp was lost")


# --- the reference equations ------------------------------------------------


def reference_scatter(f0: Float64, fab: Vector2) -> Float64:
    """The three.js equation `computeMultiscattering`, single and multiple
    scattering together, for one channel in double precision with a grazing
    reflectance of one: the equation, not the implementation under test."""
    var single = f0 * Float64(fab.x) + Float64(fab.y)
    var ems = 1 - Float64(fab.x) - Float64(fab.y)
    var favg = f0 + (1 - f0) * 0.047619
    return single + single * favg / (1 - ems * favg) * ems


def test_the_multiple_scattering_matches_the_reference_equations() raises:
    # A dielectric, a metal and half of each, at several angles and
    # roughnesses, against three.js's equations written out in double
    # precision: the metal reflects its color, the diffuse light loses what
    # the dielectric alone reflects.
    var base = Vector3(0.9, 0.3, 0.1)
    for metalness in [Float32(0), Float32(0.5), Float32(1)]:
        var surface = physical_surface(base, DIELECTRIC_F0, metalness, 1)
        for dot_nv in [Float32(1.0), Float32(0.6), Float32(0.15)]:
            for roughness in [Float32(0.045), Float32(0.4), Float32(1.0)]:
                var out = sent(
                    NONE,
                    surface,
                    roughness,
                    dot_nv,
                    irradiance=Vector3(0.3, 0.3, 0.3),
                    radiance=Vector3(0.8, 0.8, 0.8),
                )
                var fab = dfg_lookup(dot_nv, roughness)
                var share = Float64(metalness)
                var matte = reference_scatter(0.04, fab)
                for channel in range(3):
                    var color = Float64([base.x, base.y, base.z][channel])
                    var mirrored = (1 - share) * matte
                    mirrored += share * reference_scatter(color, fab)
                    var scattered = color * (1 - share) * (1 - matte)
                    assert_almost_equal(
                        Float64([out.x, out.y, out.z][channel]),
                        0.8 * mirrored + 0.3 * scattered,
                        atol=1e-5,
                    )


def test_the_roughness_floor_is_three_js_own_and_ggx_reads_none() raises:
    # Below the floor `ggx` still answers, and answers differently: head
    # on the lobe is f0 over four alpha squared, so a roughness of a
    # hundredth is a lobe a million times taller than one of a tenth.
    var slight = ggx(UP_Z, UP_Z, UP_Z, Vector3(1, 1, 1), 1, 0.01)
    var floor = ggx(UP_Z, UP_Z, UP_Z, Vector3(1, 1, 1), 1, ROUGHNESS_FLOOR)
    assert_true(slight.x > floor.x * 100, "the floor was applied inside ggx")
    assert_almost_equal(
        Float64(floor.x) * 4 * Float64(ROUGHNESS_FLOOR) ** 4, 1.0, atol=1e-2
    )
    # Through a light, an authored zero, a hundredth and the floor make one
    # lobe, as three.js's clamped `material.roughness` makes one, and the
    # first roughness above the floor makes another.
    var scene = lit_from(0, 0, 1)
    var lighting = Lighting(scene, Layers.all(), Vector3(0, 0, 4))
    var normal = Vector3(0.2, 0, 1)
    normal.normalize()
    var zero = lighting.physical_at(
        normal, normal, ORIGIN, a_chalk(), floored_roughness(0), 0, 0
    )
    var slightly = lighting.physical_at(
        normal, normal, ORIGIN, a_chalk(), floored_roughness(0.01), 0, 0
    )
    var at_floor = lighting.physical_at(
        normal, normal, ORIGIN, a_chalk(), floored_roughness(0.045), 0, 0
    )
    var above = lighting.physical_at(
        normal, normal, ORIGIN, a_chalk(), floored_roughness(0.06), 0, 0
    )
    assert_equal(zero.specular.x, slightly.specular.x)
    assert_equal(zero.specular.x, at_floor.specular.x)
    assert_true(above.specular.x != zero.specular.x, "the floor reached 0.06")


def test_an_index_of_refraction_and_a_specular_intensity_set_f0() raises:
    # Through the surface: a specular intensity of zero leaves a dielectric
    # with no reflectance and no grazing reflectance either, so its lobe
    # is nothing under a lamp; a metal keeps its own color regardless.
    var scene = lit_from(0, 0, 1)
    var lighting = Lighting(scene, Layers.all(), Vector3(0, 0, 4))
    var dull = physical_surface(Vector3(1, 1, 1), Vector3(0, 0, 0), 0, 0)
    assert_equal(dull.f90, Float32(0))
    var lit = lighting.physical_at(UP_Z, UP_Z, ORIGIN, dull, 1, 0, 0)
    assert_equal(lit.specular.x, Float32(0))
    assert_almost_equal(lit.diffuse.x, Float32(1), atol=1e-6)
    var metal = physical_surface(Vector3(1, 0.5, 0), Vector3(0, 0, 0), 1, 0)
    assert_equal(metal.f90, Float32(1))
    assert_equal(metal.specular.y, Float32(0.5))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()


def test_a_transmission_mixes_the_diffuse_light_toward_what_is_behind() raises:
    # three.js's `totalDiffuse = mix(totalDiffuse, transmitted, t)`: the
    # diffuse light gives way, the reflection and the glow do not.
    var direct = Reflected(
        Vector3(0.4, 0.2, 0.0), Vector3(0.01, 0.02, 0.03), Vector3(0, 0, 0)
    )
    var mixed = sent(
        direct,
        a_chalk(),
        1,
        1,
        glow=Vector3(0.001, 0.002, 0.003),
        transmission=0.25,
        transmitted=Vector3(0.8, 0.6, 1.0),
    )
    assert_almost_equal(
        mixed.x, 0.4 * 0.75 + 0.8 * 0.25 + 0.011, atol=TOLERANCE
    )
    assert_almost_equal(
        mixed.y, 0.2 * 0.75 + 0.6 * 0.25 + 0.022, atol=TOLERANCE
    )
    assert_almost_equal(mixed.z, 1.0 * 0.25 + 0.033, atol=TOLERANCE)


# --- sheen, iridescence and anisotropy ---------------------------------------


def _film(weight: Float32, fresnel: Vector3) -> PhysicalLayers:
    """Return layers with only a thin film of `weight` and `fresnel`."""
    var layers = PhysicalLayers()
    layers.iridescence = weight
    layers.iridescence_fresnel = fresnel
    return layers


def _cloth(color: Vector3) -> PhysicalLayers:
    """Return layers with only a sheen of `color`, half rough."""
    var layers = PhysicalLayers()
    layers.sheen = True
    layers.sheen_color = color
    layers.sheen_roughness = 0.5
    return layers


def test_a_reflected_light_has_no_sheen_unless_given_one() raises:
    var plain = Reflected(UP_Z, UP_Z, UP_Z)
    assert_equal(plain.sheen.x, Float32(0))
    var cloth = Reflected(UP_Z, UP_Z, UP_Z, Vector3(1, 2, 3))
    assert_equal(cloth.sheen.z, Float32(3))


def test_a_film_mixes_its_fresnel_into_the_lobe() raises:
    # Head on the lobe is f0 over four alpha squared; a whole film puts
    # its own reflectance in f0's place, and half a film half of it.
    var whole = ggx(
        UP_Z,
        UP_Z,
        UP_Z,
        Vector3(1, 1, 1),
        1,
        0.5,
        _film(1, Vector3(0.5, 0, 1)),
    )
    assert_almost_equal(whole.x, Float32(2.0), atol=1e-2)
    assert_almost_equal(whole.y, Float32(0.0), atol=1e-2)
    var half = ggx(
        UP_Z,
        UP_Z,
        UP_Z,
        Vector3(1, 1, 1),
        1,
        0.5,
        _film(0.5, Vector3(0, 0, 0)),
    )
    assert_almost_equal(half.x, Float32(2.0), atol=1e-2)


def test_a_stretch_replaces_the_lobe_with_its_anisotropic_form() raises:
    # Unstretched along an orthonormal frame, the anisotropic lobe is the
    # isotropic one; stretched, it differs.
    var layers = PhysicalLayers()
    layers.anisotropic = True
    layers.tangent = Vector3(1, 0, 0)
    layers.bitangent = Vector3(0, 1, 0)
    layers.alpha_t = 0.25
    var light = Vector3(0.6, 0, 0.8)
    var plain = ggx(light, UP_Z, UP_Z, Vector3(1, 1, 1), 1, 0.5)
    var even = ggx(light, UP_Z, UP_Z, Vector3(1, 1, 1), 1, 0.5, layers)
    assert_almost_equal(even.x, plain.x, atol=1e-4)
    layers.alpha_t = 1
    var stretched = ggx(light, UP_Z, UP_Z, Vector3(1, 1, 1), 1, 0.5, layers)
    assert_true(
        abs(stretched.x - plain.x) > plain.x / 10, "the stretch changed nothing"
    )


def test_a_sheen_adds_its_own_lobe_under_a_lamp() raises:
    # One white light sixty degrees off: the Charlie lobe, lit by the
    # light that arrives and scaled once, rides beside the diffuse and
    # specular sums, which get what the sheen leaves: one minus the larger
    # of what it takes toward the eye and toward the lamp.
    var lamp = Vector3(Float32(sqrt(3.0) / 2), 0, 0.5)
    var scene = lit_from(lamp.x, lamp.y, lamp.z)
    var lighting = Lighting(scene, Layers.all(), Vector3(0, 0, 4))
    var plain = lighting.physical_at(
        UP_Z, UP_Z, ORIGIN, a_chalk(), 1, 0, ROUGHNESS_FLOOR
    )
    var cloth = lighting.physical_at(
        UP_Z,
        UP_Z,
        ORIGIN,
        a_chalk(),
        1,
        0,
        ROUGHNESS_FLOOR,
        True,
        _cloth(Vector3(1, 0.5, 0)),
    )
    assert_equal(plain.sheen.x, Float32(0))
    var kept = sheen_scaling(
        Vector3(1, 0.5, 0), max(ibl_sheen(1, 0.5), ibl_sheen(0.5, 0.5))
    )
    assert_true(kept < 1)
    assert_almost_equal(cloth.diffuse.x, plain.diffuse.x * kept, atol=1e-6)
    assert_almost_equal(cloth.specular.x, plain.specular.x * kept, atol=1e-6)
    var lobe = charlie_sheen(lamp, UP_Z, UP_Z, Vector3(1, 0.5, 0), 0.5)
    assert_almost_equal(cloth.sheen.x, lobe.x * 0.5, atol=1e-5)
    assert_almost_equal(cloth.sheen.y, lobe.y * 0.5, atol=1e-5)
    assert_equal(cloth.sheen.z, Float32(0))


def test_a_sheen_dims_the_light_under_it_and_adds_its_own() raises:
    # Its direct light goes on top as it is: the lamp's share was dimmed
    # light by light.
    var direct = Reflected(
        Vector3(0.1, 0.1, 0.1),
        Vector3(0.01, 0.01, 0.01),
        Vector3(0, 0, 0),
        Vector3(0.2, 0, 0),
    )
    var cloth = _cloth(Vector3(1, 0, 0))
    var lamp = sent(direct, a_chalk(), 0.5, 1, layers=cloth)
    assert_almost_equal(lamp.x, Float32(0.31), atol=1e-6)
    assert_almost_equal(lamp.y, Float32(0.11), atol=1e-6)
    # From every side, the irradiance reflects through the fitted integral
    # in the sheen's color, and everything under it is dimmed by the same.
    var white = Vector3(1, 1, 1)
    var bare = sent(NONE, a_chalk(), 0.5, 1, irradiance=white, radiance=white)
    var fuzz = sent(
        NONE, a_chalk(), 0.5, 1, irradiance=white, radiance=white, layers=cloth
    )
    var taken = ibl_sheen(1, 0.5)
    assert_true(taken > 0)
    assert_almost_equal(fuzz.x, bare.x * (1 - taken) + taken, atol=1e-6)
    assert_almost_equal(fuzz.y, bare.y * (1 - taken), atol=1e-6)


def test_a_film_mixes_its_fresnel_into_the_split_sum() raises:
    # On a gray metal, a whole film of no reflectance reflects less of the
    # environment than the bare metal; one of full reflectance, more. The
    # film over the dielectric does not show on a metal.
    var metal = physical_surface(Vector3(0.5, 0.5, 0.5), DIELECTRIC_F0, 1, 1)
    var white = Vector3(1, 1, 1)
    var film = _film(1, DARK)
    var bare = sent(NONE, metal, 0.5, 1, radiance=white)
    film.film_dielectric = white
    var dark = sent(NONE, metal, 0.5, 1, radiance=white, layers=film)
    film.film_metal = white
    var bright = sent(NONE, metal, 0.5, 1, radiance=white, layers=film)
    assert_true(dark.x < bare.x, "a dark film reflected no less")
    assert_true(bright.x > bare.x, "a bright film reflected no more")
    # On a dielectric it takes from the diffuse light what it reflects.
    var chalk = sent(NONE, a_chalk(), 0.5, 1, irradiance=white, layers=film)
    assert_almost_equal(chalk.x, Float32(0), atol=1e-6)
