# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""How a surface looks, from three.js `src/materials/Material.js`.

This type was refused three times before it was written, and the refusals are
worth keeping: a material with one field would have been ceremony, and a
renderer that already knew the color had nothing to gain from wrapping it.
What changed is that three properties turned up which are plainly per-surface
and had nowhere per-surface to live:

    color   was on `Mesh`, which is otherwise pure identity
    map      was on `Renderer`, so a scene could have exactly one texture
    side     was a Bool on `Renderer`, so a scene could not mix them

The middle one was the forcing move. Adding textures made "one image for the
entire scene" the rule, and two meshes with different textures impossible —
which is the first thing anyone would try.

`side` also stops being a flag and becomes what three.js has: `FRONT_SIDE`
draws surfaces facing the camera, `BACK_SIDE` only those facing away, and
`DOUBLE_SIDE` both. A Bool could express the first and the last; the middle one
is a third state, and a third state needs somewhere that can hold three values.

A material names its texture by id, into a `TextureStore`, for the reason
`Mesh` names its geometry by id: so two materials can share one image without
copying it.

`blending` is the fourth property, and the one that had to become explicit
rather than inferred. Whether a surface is composited decides two things at
once — how its color is combined, and whether it writes depth — and those
have to be the same answer everywhere. They were not: three parts of the
renderer each worked it out from a different number.

`kind` is the fifth, and the first that three.js expresses as a *class*
rather than a property: `MeshBasicMaterial` shows its own color whatever the
lights do, `MeshLambertMaterial` catches light. Every other property is
shared between the two, so here they are one struct and a tag, for the reason
`Light` is -- a store has to hold one type.

`emissive` is the sixth, with an intensity and a map of its own: three.js's
`emissive`, `emissiveIntensity` and `emissiveMap` on `MeshLambertMaterial`.
It is light the surface gives off rather than reflects, so it is added after
the lights and they do not change it: a glowing surface shows in a dark
scene. `MeshBasicMaterial` has no such term, because an unlit surface
already shows its own color, and a `BASIC` material refuses one here rather
than silently adding it.

`vertex_colors` is the seventh: three.js's `vertexColors`, a flag rather
than a value, saying the geometry's `color` attribute multiplies `color` at
every vertex. It is a property of the material and not of the geometry, as
in three.js, so one geometry with colors can be drawn tinted by one material
and plain by another.

`alpha_map` and `alpha_test` are the eighth and ninth: three.js's
`alphaMap` and `alphaTest`. The map's *green* channel multiplies the
surface's alpha, as three.js's `alphamap_fragment` reads `.g` and nothing
else, and the test throws a fragment away whose alpha falls below it. Two
properties rather than one because they are useful apart: a map alone makes
a soft stencil, and a test alone makes a hard cut at the material's own
opacity. Together they make the cut-out leaf every tree in every renderer
is made of.

An alpha map holds data, not color, so it must say so twice: `LINEAR`, or
the sRGB curve would change what its bytes mean, and `IGNORED`, or
filtering would weight its green by an alpha that means nothing. The
emissive map already asks the second of those for the same reason.

`specular` and `shininess` are the tenth and eleventh, and they belong to
one more kind: `PHONG`, three.js's `MeshPhongMaterial`. A Lambert surface
scatters light equally in every direction, so it looks the same from
anywhere; a Phong surface also sends a highlight toward the camera, which
moves as the camera does. The highlight is tinted by `specular` and not by
`color`, which is why a red plastic ball has a white spot on it. A material
of any other kind refuses both, because no other shader here reads them.

`specular` is a *base* reflectance and not a switch. three.js's Fresnel
term, `F_Schlick`, rises toward one at a grazing angle whatever the surface
reflects head on, so a `PHONG` material with a black specular still catches
a rim where the light and the camera are both far off the normal. It is a
dim rim -- a few levels at a shininess of zero -- but it is not nothing,
and `has_highlight` says so: it asks the kind, not the color.

`gradient_map` is the twelfth, and it belongs to one more lit kind:
`TOON`, three.js's `MeshToonMaterial`. A Lambert surface fades smoothly
from lit to unlit, and a toon surface steps. The cosine each light makes
with the surface picks a tone off a ramp, and the ramp is what a cartoon
looks like: two or three flat tones with hard edges between them.

The ramp is a texture, three.js's `gradientMap`, read as a lookup table
rather than as a picture. Its top row alone is read, left to right, with
no filtering and the ends clamped. So it holds data, and must say so the
way an alpha map does: `LINEAR`, or the sRGB curve would change what its
bytes mean, and `IGNORED`, or its own alpha would weight them. A material
with no ramp gets three.js's fallback, two tones with the edge at 0.7.

A toon surface is lit but never fades to black. three.js's ramp is read
at `dot(N, L) * 0.5 + 0.5`, so a surface turned away from a lamp reads
the ramp's left end rather than zero. The fallback's left end is 0.7, so
the shaded side of a default toon surface is seven tenths lit. That is
three.js's own arithmetic, and it is what makes the look.

`matcap` is the thirteenth, and the last kind: `MATCAP`, three.js's
`MeshMatcapMaterial`. A matcap is a photograph of a sphere lit however
the artist liked, and the shader looks a surface up in it by which way
the surface is turned. So a whole lighting rig, a material and its
highlights arrive as one image, and the scene's own lights are not
consulted at all.

Which way "turned" means is measured in the camera's own frame: across
its right and up its own up axis. Turn the camera and the sphere turns
with it, which is what makes the trick work and what stops it working
for anything that has to stay put in the world.

A matcap material is unlit, like `BASIC`, and refuses an emissive term
for the same reason: the image already holds every bit of light the
surface shows. With no image, three.js falls back to a gray gradient,
dark at the bottom and pale at the top, which is a sphere lit from above.

Two more kinds show *data* rather than light: `NORMALS` writes the
view-space normal as a color, three.js's `MeshNormalMaterial`, and `DEPTH`
writes how far away the surface is, near white and far black, three.js's
`MeshDepthMaterial`. Neither has a color, an emissive term or vertex
colors, because neither shader reads them, and a material of either kind
refuses them here rather than silently ignoring them. What they write is
bytes, not light: the rasterizers keep it out of the fog and the tone
mapping, as they keep the uv debug view out of them.

`point_size` and `size_attenuation` are the fourteenth and fifteenth, and
`rotation` the sixteenth: three.js's `PointsMaterial.size` and
`sizeAttenuation`, and `SpriteMaterial.rotation` and `sizeAttenuation`.
three.js has a class for each, and both are unlit, so here they are a
`BASIC` material with three more fields, as `LineBasicMaterial` is a
`BASIC` material with none and `LineDashedMaterial` one with three. Only a
point reads the size, only a sprite reads the rotation, and both read the
attenuation, so a value on any other kind is refused: `points_material`
and `sprite_material` build them at three.js's defaults.

`env_map`, `reflectivity` and `combine` are the seventeenth through the
nineteenth: three.js's `envMap`, `reflectivity` and `combine` on
`MeshBasicMaterial`, `MeshLambertMaterial` and `MeshPhongMaterial`, the
three kinds three.js gives an environment to. The map is a `CubeTexture`,
six images sampled by direction, and the direction is the camera's view
turned back through the surface: what a mirror shows. `combine` says how
what the mirror shows joins the surface's own light, and `reflectivity`
how much of it. three.js's default is `MultiplyOperation` at a
reflectivity of one, which tints the reflection by the surface, and so
are these. A material can name `SCENE_ENVIRONMENT` instead of a cube
texture of its own, and reflect whatever the scene's `environment` names.
A toon, matcap or data material refuses all three: three.js's shaders for
them read none.

`ao_map` and `light_map` act on the indirect light alone, as three.js's
`aoMap` and `lightMap` do. The light map adds baked light to the ambient
and hemisphere light, and the ao map's red channel dims the sum, the
environment's diffuse term and, on a physical surface, its reflection.
The direct lights are left alone: a lamp still lights a crevice. Each map
reads the coordinates its texture's `channel` names, so a baked map can
use the geometry's second set, `uv1`.

`transmission`, `thickness`, `attenuation_color`, `attenuation_distance`
and `dispersion` are three.js's fields of the same names on
`MeshPhysicalMaterial`, with `transmission_map` and `thickness_map`. A
transmissive surface shows the opaque scene behind it through itself,
bent by its index of refraction through a slab `thickness` deep, dimmed
toward `attenuation_color` over `attenuation_distance`, and blurred by its
roughness. The renderer draws the opaque scene first to have something to
show; see `render.transmission`.

`DISTANCE` is a third data kind: three.js's `MeshDistanceMaterial`. It
writes how far each fragment is from `reference_position`, as a fraction of
the way from `near_distance` to `far_distance`, packed into four channels.
A `DEPTH` material writes its depth by its `depth_packing`: one gray, or
packed into two, three or four channels. See `render.packing`.

`fog` says whether the scene's fog veils a surface, three.js's `fog`. It is
on for every kind that shows light and off for the three data kinds, which
refuse it: three.js's normal, depth and distance shaders read no fog.

`visible`, `allow_override` and `shadow_side` say whether a surface is
drawn, whether a scene's `override_material` replaces it, and which faces
a shadow map draws: three.js's `visible`, `allowOverride` and
`shadowSide`. `dithering`, `tone_mapped`, `alpha_hash`,
`alpha_to_coverage`, `premultiplied_alpha`, `blend_color` and
`blend_alpha` are three.js's fragment flags and blend constant; both
rasterizers read them from `raster_state`. See
`docs/wiki/Renderer-hooks-and-material-flags.md`.
"""

from core.ordinal import (
    ordinal_valid,
    require_index_in_count,
    require_valid,
    require_non_negative,
    require_positive,
)

from render.cube_texture import check_rotation, is_turned
from render.cube_texture_store import (
    NO_CUBE_TEXTURE,
    SCENE_ENVIRONMENT,
    CubeTextureId,
)
from render.blend import (
    ADD_EQUATION,
    BlendEquation,
    BlendFactor,
    is_valid_custom,
    pack_custom,
)
from render.framebuffer import Color, FloatColor, rgb_is_black
from render.packing import (
    BASIC_DEPTH_PACKING,
    DepthPacking,
    check_distance_range,
)
from render.raster_state import (
    ALWAYS_STENCIL_FUNC,
    KEEP_STENCIL_OP,
    LESS_EQUAL_DEPTH,
    NO_OFFSET,
    STENCIL_MAX,
    DepthFunc,
    PolygonOffset,
    RasterState,
    StencilFunc,
    StencilOp,
)
from render.texture_store import NO_TEXTURE, TextureId
from materials.node_program_id import NO_NODES, NodeProgramId
from lights.light import ALL_LIGHTS, LightMask
from lights.physical_layers import specular_reflectance
from math.bounds import Plane
from math.euler import XYZ, Euler
from math.finite import (
    positive_finite,
    require_finite,
    require_finite_group,
    require_non_negative_finite,
    require_unit_finite,
    require_unit_range,
)
from math.vector2 import Vector2
from math.vector3 import Vector3
from std.math import inf, isfinite, max, min
from units.si import Angle, Length, METER, NANOMETER, RADIAN

# No dash and no gap: a solid line, and what a material says unless asked.
comptime NO_DASH = Length(0.0, METER)
# three.js's `LineDashedMaterial` defaults, in the line's own units.
comptime DEFAULT_DASH_SIZE = Length(3.0, METER)
comptime DEFAULT_GAP_SIZE = Length(1.0, METER)
# A sprite drawn as its image is: three.js's `SpriteMaterial.rotation`.
comptime NO_ROTATION = Angle(0.0, RADIAN)
# A displacement map read as authored, and not lifted: three.js's
# `displacementScale` and `displacementBias` defaults, in the geometry's
# own units.
comptime DEFAULT_DISPLACEMENT_SCALE = Length(1.0, METER)
comptime NO_DISPLACEMENT_BIAS = Length(0.0, METER)
# A normal map read as authored: three.js's `normalScale` default.
comptime UNIT_NORMAL_SCALE = Vector2(1, 1)
# What glass and most plastics refract at: three.js's `ior` default, and
# the index a `STANDARD` surface's reflectance of 0.04 corresponds to.
comptime DEFAULT_IOR = Float32(1.5)
# The narrowest and widest index three.js accepts.
comptime MIN_IOR = Float32(1.0)
comptime MAX_IOR = Float32(2.333)
# How many clipping planes one material holds. three.js has no limit; the
# planes live inline here so that a material stays a plain value.
comptime MAX_CLIPPING_PLANES = 8
# A slab of no depth, three.js's `thickness` default: a transmissive
# surface bends nothing and is as thin as a sheet of glass.
comptime NO_THICKNESS = Length(0.0, METER)
# A volume that dims nothing however far the light goes: three.js's
# `attenuationDistance` default of `Infinity`.
comptime NO_ATTENUATION = Length(inf[DType.float32](), METER)
# What a dielectric reflects head on: three.js's `vec3(0.04)`.
comptime DIELECTRIC_REFLECTANCE = Float32(0.04)
# A thin film's index of refraction when a material names none: three.js's
# `iridescenceIOR` default.
comptime DEFAULT_IRIDESCENCE_IOR = Float32(1.3)
# How thin and how thick a film is when a material names no range:
# three.js's `iridescenceThicknessRange` default of `[ 100, 400 ]`.
comptime DEFAULT_THICKNESS_MINIMUM = Length(100.0, NANOMETER)
comptime DEFAULT_THICKNESS_MAXIMUM = Length(400.0, NANOMETER)
comptime _WHITE = Color(255, 255, 255)


@fieldwise_init
struct PointSize(Equatable, ImplicitlyCopyable, Writable):
    """How big a point is drawn, in pixels, as a type rather than a bare
    float.

    A length in the scene is a `Length`, and this is not one: it is
    measured on the image, in pixels, as three.js's `PointsMaterial.size`
    is. It is a type for the reason `Side` is, so a bare float cannot stand
    in for it and a scene length cannot be handed over as a pixel count.
    `Material` refuses one that is not a positive number with `is_valid`.

    With `size_attenuation` on, a point is this many pixels across when
    it is as many meters from the camera as half the image is pixels
    tall; nearer it grows and further it shrinks. See
    `render.pointrule.attenuated_size`.
    """

    var pixels: Float32

    def is_valid(self) -> Bool:
        """Return True if this is a finite size above zero."""
        return positive_finite(Float64(self.pixels))


# One pixel across: three.js's `PointsMaterial` default.
comptime DEFAULT_POINT_SIZE = PointSize(1.0)


struct LineWidth(Equatable, ImplicitlyCopyable, Writable):
    """How wide a wide line is drawn, in pixels or in the world, as a type
    rather than a bare float.

    three.js's `LineMaterial.linewidth` and `worldUnits` together. A width
    in pixels is measured on the image, as `PointSize` is. A width in the
    world is a `Length`, and it is stored in meters. There is no
    constructor that takes a bare float without saying which of the two
    it is: `LineWidth(pixels=5)` or `LineWidth(world=Length(0.1, METER))`.
    `Material` refuses one that is not a positive number with `is_valid`.

    Only a wide line reads it, `objects.line_segments2.LineSegments2`. A
    one-pixel `Line` refuses a width that is not the default, as a line
    drawn by the line pass cannot be any wider.
    """

    # Pixels, or meters when `world_units` is set.
    var size: Float32
    # Whether `size` is in the world rather than on the image: three.js's
    # `worldUnits`.
    var world_units: Bool

    def __init__(out self, *, pixels: Float32):
        """Make a width measured on the image.

        Args:
            pixels: How many pixels across the line is, in output pixels.
        """
        self.size = pixels
        self.world_units = False

    def __init__(out self, *, world: Length):
        """Make a width measured in the world.

        Args:
            world: How wide the line is where it stands in the scene.
        """
        self.size = world.to(METER)
        self.world_units = True

    def is_valid(self) -> Bool:
        """Return True if this is a finite width above zero."""
        return positive_finite(Float64(self.size))


# One pixel across, on the image: three.js's `LineMaterial` default.
comptime DEFAULT_LINE_WIDTH = LineWidth(pixels=1.0)


@fieldwise_init
struct Side(Equatable, ImplicitlyCopyable, Writable):
    """Which faces of a surface are drawn, as a type rather than a bare int.

    The same argument as `core.object3d.NodeId`: three small integers that
    mean three different things should not be interchangeable, and a bare
    `Int` accepted anything. The type stops a bare integer at compile time.
    It does not stop `Side(99)`: a struct's fields are open in Mojo, so a
    wrong value in the right type is still constructible, and `Material`
    refuses one with `is_valid`. The two checks catch different mistakes,
    and for a while only the first was made.
    """

    var value: Int

    def is_valid(self) -> Bool:
        """Return True if this is one of the three sides there are."""
        return ordinal_valid(self.value, DOUBLE_SIDE.value)


# Draw only surfaces turned towards the camera. three.js's default.
comptime FRONT_SIDE = Side(0)
# Draw only surfaces turned away: the inside of a closed mesh.
comptime BACK_SIDE = Side(1)
# Draw both, which is what any open surface needs.
comptime DOUBLE_SIDE = Side(2)


@fieldwise_init
struct Blending(Equatable, ImplicitlyCopyable, Writable):
    """Whether a surface replaces what is behind it or mixes into it.

    A type for the reason `Side` is one. Both rasterizers read this from a
    vertex, and a bare integer neither of them recognized was once read in
    opposite directions by the two -- see `render.rasterizer`. The type does
    not stop `Blending(7)`, so `check_triangle_state` asks `is_valid`.
    """

    var value: Int

    def is_valid(self) -> Bool:
        """Return True if this is `OPAQUE`, one of the four named modes, or
        a custom mode `custom_blending` built."""
        return (self.value >= 0 and self.value <= 4) or is_valid_custom(
            self.value
        )

    def mixes(self) -> Bool:
        """Return True if a fragment mixes into the pixel rather than
        replacing it.

        Every mode but `OPAQUE` mixes. A mixing surface tests depth but
        does not claim it, and is drawn in the translucent pass.

        Returns:
            Whether this is anything but `OPAQUE`.
        """
        return self != OPAQUE


# Replace whatever is behind: depth is tested and claimed.
comptime OPAQUE = Blending(0)
# Mix with whatever is behind, source-over: depth is tested but not claimed,
# so the caller owns draw order. `Renderer.prepare` sorts. three.js's
# `NormalBlending`.
comptime BLEND = Blending(1)
# Add the fragment's light, weighed by its alpha. three.js's
# `AdditiveBlending`.
comptime ADDITIVE = Blending(2)
# Darken what is behind by the fragment's color. three.js's
# `SubtractiveBlending`.
comptime SUBTRACTIVE = Blending(3)
# Multiply what is behind by the fragment's color. three.js's
# `MultiplyBlending`.
comptime MULTIPLY = Blending(4)


def custom_blending(
    src: BlendFactor,
    dst: BlendFactor,
    equation: BlendEquation = ADD_EQUATION,
    src_alpha: Optional[BlendFactor] = None,
    dst_alpha: Optional[BlendFactor] = None,
    equation_alpha: Optional[BlendEquation] = None,
) raises -> Blending:
    """Return a custom blending mode. three.js's `CustomBlending` with
    `blendSrc`, `blendDst`, `blendEquation` and their alpha forms.

    Args:
        src: The source color's factor.
        dst: The destination color's factor.
        equation: How the color terms join.
        src_alpha: The source alpha's factor; the color's when unset.
        dst_alpha: The destination alpha's factor; the color's when unset.
        equation_alpha: How the alpha terms join; the color's when unset.

    Returns:
        The mode.

    Raises:
        Error: If a factor or an equation is not one there is.
    """
    var alpha_src = src_alpha.value() if Bool(src_alpha) else src
    var alpha_dst = dst_alpha.value() if Bool(dst_alpha) else dst
    var alpha_equation = equation_alpha.value() if Bool(
        equation_alpha
    ) else equation
    var mode = Blending(
        pack_custom(src, dst, equation, alpha_src, alpha_dst, alpha_equation)
    )
    require_valid(
        mode.is_valid(),
        "A custom blending names a factor or an equation that is not one",
    )
    return mode


@fieldwise_init
struct Combine(Equatable, ImplicitlyCopyable, Writable):
    """How a reflected environment joins a surface's own light, as a type
    rather than a bare int: three.js's `combine`.

    A type for the reason `Blending` is one. Both rasterizers read this
    from a corner, and a bare integer neither recognized would be read one
    way by one and another way by the other. The type does not stop
    `Combine(7)`, so `Material` and `check_triangle_state` ask `is_valid`.
    """

    var value: Int

    def is_valid(self) -> Bool:
        """Return True if this is one of the three operations there are."""
        return ordinal_valid(self.value, ADD_OPERATION.value)


# The surface's light times the reflection, faded in by the reflectivity:
# a tinted mirror. three.js's `MultiplyOperation`, and its default.
comptime MULTIPLY_OPERATION = Combine(0)
# The surface's light faded toward the reflection by the reflectivity: a
# reflection laid over the surface. three.js's `MixOperation`.
comptime MIX_OPERATION = Combine(1)
# The reflection times the reflectivity, added to the surface's light: a
# gloss on top. three.js's `AddOperation`.
comptime ADD_OPERATION = Combine(2)


def combine_light(
    outgoing: FloatColor,
    reflection: FloatColor,
    reflectivity: Float32,
    combine: Combine,
) -> FloatColor:
    """Return a surface's light with its reflection joined to it, three.js's
    `envmap_fragment`.

        MULTIPLY  mix(outgoing, outgoing * reflection, reflectivity)
        MIX       mix(outgoing, reflection, reflectivity)
        ADD       outgoing + reflection * reflectivity

    Applied after the lights, the highlight and the emissive term and
    before the fog, exactly where three.js applies it. Alpha is coverage
    rather than light and is left as it was: three.js reads the
    reflection's `.xyz` and no more. Shared by both rasterizers, as
    `fog_mix` is, so the one arithmetic lives in one place. A `combine`
    that is none of the three is treated as `MULTIPLY_OPERATION`, which
    neither backend can reach: both refuse it before a fragment is shaded.

    Args:
        outgoing: The surface's light so far, linear.
        reflection: What the environment shows in the reflected direction,
            linear.
        reflectivity: How much of the reflection joins, from zero to one.
        combine: Which of the three operations.

    Returns:
        The combined light, with `outgoing`'s alpha.
    """
    if combine == ADD_OPERATION:
        return FloatColor(
            outgoing.r + reflection.r * reflectivity,
            outgoing.g + reflection.g * reflectivity,
            outgoing.b + reflection.b * reflectivity,
            outgoing.a,
        )
    var toward = reflection
    if combine != MIX_OPERATION:
        toward = FloatColor(
            outgoing.r * reflection.r,
            outgoing.g * reflection.g,
            outgoing.b * reflection.b,
            1.0,
        )
    # `a + (b - a) * t` and `a * (1 - t) + b * t` are one number in exact
    # arithmetic and two in Float32. A reflection is the one place here
    # where the two sides can be decades apart -- an HDR sky beside a dim
    # surface -- and the difference of two such numbers carries the larger
    # one's exponent, so adding the smaller back rounds it away. The
    # weighted sum scales each side before it adds, and keeps it.
    var keep = 1 - reflectivity
    return FloatColor(
        outgoing.r * keep + toward.r * reflectivity,
        outgoing.g * keep + toward.g * reflectivity,
        outgoing.b * keep + toward.b * reflectivity,
        outgoing.a,
    )


@fieldwise_init
struct NormalMapType(Equatable, ImplicitlyCopyable, Writable):
    """Which frame a normal map's texels are in, as a type: three.js's
    `normalMapType`.

    `TANGENT_SPACE_NORMAL_MAP` holds each normal relative to the surface:
    its tangent, bitangent and normal, which is what lets one map wrap any
    shape. `OBJECT_SPACE_NORMAL_MAP` holds each normal in the mesh's own
    space, turned into the world by the mesh's normal matrix, and replaces
    the geometry's normal outright. `value` is three.js's constant. The
    type does not stop `NormalMapType(9)`, so `Material` asks `is_valid`.
    """

    var value: Int

    def is_valid(self) -> Bool:
        """Return True if this is one of the two named frames."""
        return ordinal_valid(self.value, OBJECT_SPACE_NORMAL_MAP.value)


# Normals relative to the surface's tangent frame: three.js's
# `TangentSpaceNormalMap` and its default.
comptime TANGENT_SPACE_NORMAL_MAP = NormalMapType(0)
# Normals in the mesh's own space: three.js's `ObjectSpaceNormalMap`.
comptime OBJECT_SPACE_NORMAL_MAP = NormalMapType(1)
# The ratio of the two indices of refraction a basic, lambert or phong
# surface bends its view by under a refraction mapping: three.js's
# `refractionRatio` default.
comptime DEFAULT_REFRACTION_RATIO = Float32(0.98)
# No turn of the environment: three.js's `envMapRotation` default.
comptime NO_ENV_ROTATION = Euler(NO_ROTATION, NO_ROTATION, NO_ROTATION, XYZ)


@fieldwise_init
struct Scattering(ImplicitlyCopyable):
    """How light shows through a `PHONG` surface from behind: three.js's
    `SubsurfaceScatteringShader`, its thickness uniforms.

    Each light with a direction adds `(pow(saturate(dot(V, -H)), power) *
    scale + ambient) * color * thickness * attenuation` times its own
    color, where `H` is the way to the light bent along the normal by
    `distortion`, and the thickness is the red of `map`. three.js adds it
    to the direct diffuse light, not through the surface's color. With no
    map there is no thickness and no light through: WebGL reads zero from
    a sampler with no texture.
    """

    # The texture whose red is the thickness, three.js's `thicknessMap`,
    # or `NO_TEXTURE` for none, which turns the scattering off.
    var map: TextureId
    # The color of the light through, three.js's `thicknessColor`.
    var color: Color
    # How far the normal bends the way to the light, `thicknessDistortion`.
    var distortion: Float32
    # Light through from every side, `thicknessAmbient`.
    var ambient: Float32
    # How much of the light gets through, `thicknessAttenuation`.
    var attenuation: Float32
    # How tight the light through is about the way to the light,
    # `thicknessPower`.
    var power: Float32
    # How bright it is, `thicknessScale`.
    var scale: Float32

    def is_on(self) -> Bool:
        """Return True if the surface lets light through: it names a
        thickness map."""
        return self.map != NO_TEXTURE

    def check(self) raises:
        """Refuse numbers no shader could use.

        Raises:
            Error: If the map is a negative other than `NO_TEXTURE`, or a
                number is not finite, or the power, the scale, the ambient
                or the attenuation is negative.
        """
        if self.map.value < 0 and self.map != NO_TEXTURE:
            raise Error("A thickness map is a texture id or NO_TEXTURE")
        if not (
            isfinite(self.distortion)
            and isfinite(self.ambient)
            and isfinite(self.attenuation)
            and isfinite(self.power)
            and isfinite(self.scale)
        ):
            raise Error("A subsurface scattering's numbers must be finite")
        if (
            self.power < 0
            or self.scale < 0
            or self.ambient < 0
            or self.attenuation < 0
        ):
            raise Error(
                "A subsurface scattering's power, scale, ambient and"
                " attenuation cannot be negative"
            )


# No light through: three.js's `SubsurfaceScatteringShader` defaults, with
# no thickness map.
comptime NO_SCATTERING = Scattering(
    NO_TEXTURE, Color(255, 255, 255), 0.1, 0.0, 0.1, 2.0, 10.0
)


def subsurface_scattering(
    map: TextureId,
    color: Color = Color(255, 255, 255),
    distortion: Float32 = 0.1,
    ambient: Float32 = 0.0,
    attenuation: Float32 = 0.1,
    power: Float32 = 2.0,
    scale: Float32 = 10.0,
) raises -> Scattering:
    """Return the light through a `PHONG` surface, three.js's
    `SubsurfaceScatteringShader` at its defaults. Give it to
    `Material.set_scattering`.

    Args:
        map: The texture whose red is the thickness, `thicknessMap`.
        color: The color of the light through, `thicknessColor`.
        distortion: How far the normal bends the way to the light.
        ambient: Light through from every side.
        attenuation: How much of the light gets through.
        power: How tight the light through is about the way to the light.
        scale: How bright it is.

    Returns:
        The scattering.

    Raises:
        Error: If a number is refused; see `Scattering.check`.
    """
    var scattering = Scattering(
        map, color, distortion, ambient, attenuation, power, scale
    )
    scattering.check()
    return scattering


# One ray of more steps than this does not finish a fragment. The
# default is 25.
comptime MAX_VOLUME_STEPS = 4096


def check_steps(steps: Int) raises:
    """Refuse a number of ray steps this port does not march.

    Args:
        steps: How many steps a `VOLUME` surface's ray takes.

    Raises:
        Error: If `steps` is below one, or above 4096. three.js divides
            the ray by the count.
    """
    require_positive(steps, "A volume's ray takes at least one step")
    if steps > MAX_VOLUME_STEPS:
        raise Error("A volume's step count is larger than this port marches")


def require_dash_size(size: Float32) raises:
    """Refuse a dash length that is negative or not finite.

    Nothing. The call returns when the length is finite and not
    negative.

    Args:
        size: The dash length, in meters.

    Raises:
        Error: If the length is negative or not finite.
    """
    require_non_negative_finite(Float64(size), "A dash size cannot be negative")


def require_gap_size(size: Float32) raises:
    """Refuse a gap length that is negative or not finite.

    Nothing. The call returns when the length is finite and not
    negative.

    Args:
        size: The gap length, in meters.

    Raises:
        Error: If the length is negative or not finite.
    """
    require_non_negative_finite(Float64(size), "A gap size cannot be negative")


def require_unmixed_data(is_data: Bool, mixes: Bool) raises:
    """Refuse a data material that blends into the light behind it.

    A normal or a depth material holds bytes. A blend would mix those
    bytes with the scene's light.

    Nothing. The call returns when the material shows light, or it
    does not blend.

    Args:
        is_data: Whether the material shows data rather than light.
        mixes: Whether its blending mixes with the pixel behind it.

    Raises:
        Error: If a data material blends.
    """
    if is_data and mixes:
        raise Error(
            "A normal or depth material cannot blend: a pixel holds its"
            " bytes or the scene's light, not a mixture of the two"
        )


def require_strand_opacity(opacity: Float32) raises:
    """Refuse a strand opacity outside zero through one.

    Nothing. The call returns when the opacity is finite and inside
    that range.

    Args:
        opacity: The coverage, from zero through one.

    Raises:
        Error: If the opacity is not finite or is outside zero through one.
    """
    require_unit_finite(
        Float64(opacity),
        "Strand opacity must be finite and between zero and one",
    )


@fieldwise_init
struct MaterialKind(Equatable, ImplicitlyCopyable, Writable):
    """Whether a surface is lit, as a type rather than a bare int.

    three.js has a class per answer and this has a tag, for the reason
    `Light` is one struct with a kind rather than a trait with three
    implementations: a `MaterialStore` has to hold one type.
    """

    var value: Int

    def is_valid(self) -> Bool:
        """Return True if this is one of the thirteen kinds there are."""
        return ordinal_valid(self.value, VOLUME.value)

    def is_unlit(self) -> Bool:
        """Return True if the scene's lights leave a surface of this kind
        alone and it shows light of its own: `BASIC`, `MATCAP` or `SHADOW`.

        None has an emissive term, because none needs one. A basic
        surface already shows its own color whatever the lights do, a
        matcap surface shows an image that is light already, and a shadow
        surface shows its color only where the lights do not reach.
        """
        return self == BASIC or self == MATCAP or self == SHADOW

    def is_lit(self) -> Bool:
        """Return True if the scene's lights reach a surface of this kind:
        `LAMBERT`, `GOURAUD`, `PHONG`, `TOON`, `STANDARD` or `PHYSICAL`.

        Both rasterizers ask this before they evaluate a light, so a kind
        that is lit in one place and not the other is not expressible.
        """
        return (
            self == LAMBERT
            or self == GOURAUD
            or self == PHONG
            or self == TOON
            or self == STANDARD
            or self == PHYSICAL
        )

    def is_physical(self) -> Bool:
        """Return True if a surface of this kind is shaded by a metalness
        and a roughness rather than by a color and a highlight: `STANDARD`
        or `PHYSICAL`.

        Both rasterizers ask this to pick the shader, so a kind that is
        physical in one place and not the other is not expressible.
        """
        return self == STANDARD or self == PHYSICAL

    def has_normal(self) -> Bool:
        """Return True if a surface of this kind reads its normal in the
        world's frame, and so can carry a normal map or a bump map: every
        lit kind, and `MATCAP`.

        A basic surface shows its own color whatever way it is turned, and
        a depth surface shows how far away it is; neither shader reads a
        normal, so neither has anything for a map to perturb. A normal
        material reads one, but in the camera's frame, and the frame a
        map perturbs is measured in the world's, so it refuses one too.
        """
        return self.is_lit() or self == MATCAP

    def has_normal_map(self) -> Bool:
        """Return True if a surface of this kind can carry a normal map or
        a bump map: every kind that reads its normal but `GOURAUD`.

        A Gouraud surface is lit at its corners, before a map could turn
        its normal, and three.js's `MeshGouraudMaterial` has neither map.
        """
        return self.has_normal() and self != GOURAUD

    def has_indirect(self) -> Bool:
        """Return True if a surface of this kind has an indirect diffuse
        term, and so can carry an ambient occlusion map and a light map:
        `BASIC` and every lit kind.

        The six kinds three.js gives an `aoMap` and a `lightMap`. A basic
        surface's whole color is its indirect term, which the two maps
        scale and replace. A matcap surface is an image of light already,
        a shadow surface shows a mask, and the data kinds show no light,
        so none of them has an indirect term for either map to reach.
        """
        return self == BASIC or self.is_lit()

    def displaces(self) -> Bool:
        """Return True if a surface of this kind can carry a displacement
        map: every kind but `BASIC`, `SHADOW`, `GOURAUD` and `VOLUME`.

        The kinds three.js gives a `displacementMap`: the lit five,
        `MATCAP`, `NORMALS` and `DEPTH`. three.js's basic and shadow
        materials have none, and a wireframe is `BASIC` here. three.js's
        `MeshGouraudMaterial` has none either, and nor has
        `VolumeNodeMaterial`.
        """
        return (
            self != BASIC
            and self != SHADOW
            and self != GOURAUD
            and self != VOLUME
        )

    def is_data(self) -> Bool:
        """Return True if a material of this kind shows data rather than
        light: `NORMALS`, `DEPTH` or `DISTANCE`.

        What such a surface writes is bytes the display must show as they
        are. Both rasterizers keep those fragments out of the lights, the
        emissive term, the fog and the tone mapping, as they keep the uv
        debug view out of them.
        """
        return self == NORMALS or self == DEPTH or self == DISTANCE

    def reflects(self) -> Bool:
        """Return True if a material of this kind can carry an environment
        map: `BASIC`, `LAMBERT`, `PHONG`, `STANDARD` or `PHYSICAL`.

        The five kinds three.js gives an `envMap`. A toon surface steps
        through a ramp and a matcap surface is an image already, and the
        data kinds show no light at all, so none of them has anywhere for
        a reflection to go. Both rasterizers ask this before they reflect.
        The first three join the reflection by `combine`; the physical two
        reflect by their roughness and metalness instead, and refuse a
        `reflectivity` or a `combine`.
        """
        return (
            self == BASIC
            or self == LAMBERT
            or self == GOURAUD
            or self == PHONG
            or self == STANDARD
            or self == PHYSICAL
        )

    def takes_nodes(self) -> Bool:
        """Return True if a node graph can replace parts of this kind's
        shading: every kind that shows a surface's color, and not a data
        kind -- `NORMALS`, `DEPTH` or `DISTANCE` -- or `SHADOW`.

        Returns:
            Whether the kind runs a node graph.
        """
        return not (self.is_data() or self == SHADOW)

    def dims_indirect(self) -> Bool:
        """Return True if an ambient occlusion from another pass dims this
        kind: a kind the lights reach, or `BASIC`, whose whole color is
        indirect light. three.js's other lighting models have none.

        Returns:
            Whether the kind reads `CONTEXT_AO_NODE`.
        """
        return self.is_lit() or self == BASIC

    def has_specular_map(self) -> Bool:
        """Return True if a material of this kind can carry a specular map:
        `BASIC`, `LAMBERT` or `PHONG`.

        The three kinds three.js gives a `specularMap`. Its red channel
        scales the `PHONG` highlight and the reflectivity of all three.
        A physical surface reflects by its roughness and metalness, and no
        other kind has a highlight or a reflection to scale. Both
        rasterizers ask this before they sample one.
        """
        return (
            self == BASIC or self == LAMBERT or self == GOURAUD or self == PHONG
        )


# Unlit: the surface's own color, and its texture, reach the pixel as they
# are. three.js's `MeshBasicMaterial` -- a sky, a sprite, an overlay.
comptime BASIC = MaterialKind(0)
# Lit per fragment by every light in the scene. three.js's
# `MeshLambertMaterial`, and the default here because every example wants it.
comptime LAMBERT = MaterialKind(1)
# The view-space normal, written as a color: a surface square-on to the
# camera is (128, 128, 255). three.js's `MeshNormalMaterial`. Named for what
# it shows rather than `NORMAL`, which is the geometry attribute.
comptime NORMALS = MaterialKind(2)
# The depth, near white and far black: one minus the window-space depth in
# every channel, three.js's `MeshDepthMaterial` under `BasicDepthPacking`.
comptime DEPTH = MaterialKind(3)
# Lit per fragment like `LAMBERT`, plus a highlight that follows the camera:
# three.js's `MeshPhongMaterial`, with Blinn's half vector as three.js uses.
comptime PHONG = MaterialKind(4)
# Lit per fragment, then stepped through a ramp rather than faded smoothly:
# three.js's `MeshToonMaterial`. The ramp is `gradient_map`, or three.js's
# two-tone fallback when there is none.
comptime TOON = MaterialKind(5)
# Unlit, and looked up in an image by which way the surface is turned in
# the camera's frame: three.js's `MeshMatcapMaterial`. The image is
# `matcap`, or three.js's gray gradient when there is none.
comptime MATCAP = MaterialKind(6)
# Lit per fragment by a metalness and a roughness, with a GGX lobe and an
# environment reflected by the split sum: three.js's `MeshStandardMaterial`.
comptime STANDARD = MaterialKind(7)
# `STANDARD` with an index of refraction, a specular color and intensity,
# a clear coat, transmission, a sheen, a thin film and a stretched lobe:
# three.js's `MeshPhysicalMaterial`.
comptime PHYSICAL = MaterialKind(8)
# Unlit and transparent everywhere but where a shadow falls, where it shows
# its color by how much of the light is blocked: three.js's
# `ShadowMaterial`, the surface that catches a shadow on nothing.
comptime SHADOW = MaterialKind(9)
# How far each fragment is from a reference point, as a fraction of the way
# from a near distance to a far one, packed into four channels: three.js's
# `MeshDistanceMaterial`, the material its point-light shadows draw with.
comptime DISTANCE = MaterialKind(10)
# Lit at its corners, and the light interpolated between them: three.js's
# `MeshGouraudMaterial`, a `LAMBERT` surface lit per vertex. The shadows
# darken the direct light per fragment, as three.js's `getShadowMask` does.
comptime GOURAUD = MaterialKind(11)
# A ray marched through the mesh from the camera, lit at each step by the
# point and spot lights: three.js's `VolumeNodeMaterial` and its
# `VolumetricLightingModel`. The standard lights do not reach its surface.
# See `materials.volume_node_material`.
comptime VOLUME = MaterialKind(12)
# three.js's `VolumeNodeMaterial.steps`: how many steps a ray takes.
comptime DEFAULT_STEPS = 25
# three.js's `MeshDistanceMaterial` uniform defaults: one meter and a
# thousand meters, measured from the origin.
comptime DEFAULT_NEAR_DISTANCE = Length(1.0, METER)
comptime DEFAULT_FAR_DISTANCE = Length(1000.0, METER)


@fieldwise_init
struct MaterialId(Equatable, ImplicitlyCopyable, Writable):
    """Which material in a `MaterialStore`, as a type rather than a bare int.

    See `core.object3d.NodeId`.
    """

    var value: Int


struct Material(ImplicitlyCopyable):
    """A color, optionally an image, and which faces to draw."""

    var color: Color
    var map: TextureId
    var side: Side
    # How much of the light reaching this surface it stops. One is opaque;
    # anything less mixes with what is behind. Separate from the texture's
    # own alpha, and multiplied by it.
    var opacity: Float32
    # `OPAQUE` or `BLEND`, decided once here and read by everything else.
    # It used to be rediscovered from a float alpha at three separate points —
    # the mesh sorter asked the material, and both rasterizers asked the
    # vertex color — and they disagreed. A material with an opaque `opacity`
    # but a translucent base color sorted as opaque and rasterized as
    # blended, so it did not write depth and whatever was submitted after it
    # painted straight over the top.
    var blending: Blending
    # `LAMBERT` or `BASIC`: whether the lights reach this surface at all.
    var kind: MaterialKind
    # Light the surface gives off, as authored, scaled by the intensity and
    # multiplied per texel by the map. Added after the lights and untouched
    # by them; see `emissive_light`. Black by default, so a material that
    # says nothing about it glows not at all.
    var emissive: Color
    var emissive_intensity: Float32
    var emissive_map: TextureId
    # Whether the geometry's `color` attribute multiplies `color` at every
    # vertex, three.js's `vertexColors`. Off by default, as there.
    var vertex_colors: Bool
    # A texture whose green channel multiplies this surface's alpha,
    # three.js's `alphaMap`. Sampled at the same coordinate as `map`, so
    # their transforms must agree. Data rather than color: it must be
    # `LINEAR` and `IGNORED`, which the renderer checks.
    var alpha_map: TextureId
    # The alpha a fragment must reach to be drawn at all, three.js's
    # `alphaTest`. Zero, the default, draws every fragment; anything above
    # throws away whatever falls below it, color and depth alike, which is
    # what cuts a shape out of a rectangle.
    var alpha_test: Float32
    # The image a `MATCAP` surface is looked up in, three.js's `matcap`.
    # Sampled at a coordinate the surface's own normal decides rather than
    # at its texture coordinates, so its transform is never applied and it
    # never has to agree with the material's other maps.
    var matcap: TextureId
    # The ramp a `TOON` surface steps through, three.js's `gradientMap`.
    # Its top row is a lookup table read at `dot(N, L) * 0.5 + 0.5`, not a
    # picture: nearest, ends clamped, and sampled at no surface coordinate,
    # so its own transform is never applied. Data rather than color, so it
    # must be `LINEAR` and `IGNORED`, which the renderer checks.
    var gradient_map: TextureId
    # How much light this surface sends toward the camera rather than
    # scattering, three.js's `MeshPhongMaterial.specular`, as authored.
    # Black by default, so a material that says nothing about it has no
    # highlight. Only a `PHONG` material reads it.
    var specular: Color
    # How tight that highlight is, three.js's `shininess`. Zero spreads it
    # over the whole lit side; thirty is three.js's default and is what
    # `phong_material` passes.
    var shininess: Float32
    # Whether a surface of this material is drawn as the lines of its
    # triangles rather than filled, three.js's `wireframe`. It is drawn by
    # the line pass, so it is refused on anything a line cannot draw: the
    # kind must be `BASIC` and there must be no map. See `objects.line`
    # and `Renderer.prepare_lines`.
    var wireframe: Bool
    # How long each dash of a line drawn with this material is, and how
    # long the gap after it: three.js's `LineDashedMaterial.dashSize` and
    # `gapSize`, measured along the line in the geometry's own units. A
    # gap of zero, the default, is a solid line. Only a line reads them,
    # so they are refused on anything but a `BASIC` material, and on a
    # wireframe, whose edges carry no distance along them.
    var dash_size: Length
    var gap_size: Length
    # What the distance along the line is multiplied by before the dashes
    # are measured against it: three.js's `scale`. One leaves it alone.
    var dash_scale: Float32
    # How far the dash pattern is slid along a wide line, three.js's
    # `LineMaterial.dashOffset`, added after the scale. Zero by default.
    # Only a wide line reads it.
    var dash_offset: Length
    # How wide a wide line is, three.js's `LineMaterial.linewidth` and
    # `worldUnits`. One pixel by default. Only a wide line reads it, and
    # only a `BASIC` material that is not a wireframe carries another.
    var line_width: LineWidth
    # Whether the surface is composited over what is behind it: three.js's
    # `transparent`. Off, the default, an opacity below one and a texture's
    # alpha change nothing but the alpha test, and every fragment is written
    # with an alpha of one, as three.js's `opaque_fragment` writes it. On,
    # the surface blends by its alpha. `blending` is the resolved policy.
    var transparent: Bool
    # How big a point drawn with this material is, three.js's
    # `PointsMaterial.size`, and whether a point or a sprite shrinks with
    # distance, three.js's `sizeAttenuation` on both. Only a point reads
    # the size and only a point or a sprite reads the attenuation, so a
    # value that is not the default is refused on anything but a `BASIC`
    # material. See `objects.points` and `objects.sprite`.
    var point_size: PointSize
    var size_attenuation: Bool
    # How far a sprite drawn with this material is turned about the line of
    # sight, counterclockwise, three.js's `SpriteMaterial.rotation`. Only a
    # sprite reads it, so a turn is refused on anything but a `BASIC`
    # material.
    var rotation: Angle
    # The cube texture this surface reflects, three.js's `envMap`, or
    # `NO_CUBE_TEXTURE` for none, or `SCENE_ENVIRONMENT` to reflect whatever
    # the scene's `environment` names. Only a `BASIC`, `LAMBERT` or `PHONG`
    # material carries one; see `MaterialKind.reflects`.
    var env_map: CubeTextureId
    # How much of the reflection joins the surface's light, from zero to
    # one, three.js's `reflectivity`. One, the default, is three.js's.
    var reflectivity: Float32
    # How the reflection joins the surface's light, three.js's `combine`.
    # `MULTIPLY_OPERATION` by default, as there. See `combine_light`.
    var combine: Combine
    # How rough a `STANDARD` or `PHYSICAL` surface is, from zero for a
    # mirror to one for chalk, three.js's `roughness`, and how much of a
    # metal it is, three.js's `metalness`. One and zero by default, as
    # there: a rough dielectric. A map for each multiplies the number per
    # texel: the roughness map's *green* channel and the metalness map's
    # *blue*, as three.js reads them, so one image can carry both. Data
    # rather than color, so each must be `LINEAR` and `IGNORED`.
    var roughness: Float32
    var metalness: Float32
    var roughness_map: TextureId
    var metalness_map: TextureId
    # What a physical surface's environment is multiplied by, three.js's
    # `envMapIntensity`. One by default, as there.
    var env_map_intensity: Float32
    # How the environment is turned before it is read, three.js's
    # `envMapRotation`. None by default. A surface that reflects the
    # scene's environment is turned by the scene's `environment_rotation`
    # instead, as three.js turns it.
    var env_map_rotation: Euler
    # The ratio of the indices of refraction a basic, lambert or phong
    # surface bends its view by, when its env map has a refraction
    # mapping: three.js's `refractionRatio`. 0.98 by default, as there.
    var refraction_ratio: Float32
    # Which frame the normal map's texels are in, three.js's
    # `normalMapType`. `TANGENT_SPACE_NORMAL_MAP` by default, as there.
    var normal_map_type: NormalMapType
    # A texture whose texels are tangent-space normals, three.js's
    # `normalMap`, and what its x and y are scaled by, three.js's
    # `normalScale`. Or a texture whose red channel is a height, three.js's
    # `bumpMap`, and what that height is scaled by, three.js's `bumpScale`.
    # Either perturbs the normal every lit shader reads, so any kind that
    # reads a normal can carry one, and a kind that reads none refuses
    # both. Data rather than color, so each must be `LINEAR` and `IGNORED`.
    var normal_map: TextureId
    var normal_scale: Vector2
    var bump_map: TextureId
    var bump_scale: Float32
    # A texture whose red channel says how much of the indirect light
    # reaches the surface, three.js's `aoMap`, and how strongly it says
    # so, three.js's `aoMapIntensity`. It dims the ambient light, the
    # hemisphere lights, the light map and the environment's diffuse and
    # specular terms, and leaves the direct lights alone. Data rather
    # than color, so it must be `LINEAR` and `IGNORED`.
    var ao_map: TextureId
    var ao_map_intensity: Float32
    # A texture of baked light added to the indirect diffuse light,
    # three.js's `lightMap`, and what it is scaled by, three.js's
    # `lightMapIntensity`. Its alpha means nothing, so it must be
    # `IGNORED`. Both maps read the texture's `channel`, which can be the
    # geometry's second set of coordinates; see `render.texture.UvChannel`.
    var light_map: TextureId
    var light_map_intensity: Float32
    # Which of the scene's lights light the surface, three.js's
    # `lightsNode`: `ALL_LIGHTS`, the default, or a mask from `lights_of`.
    # Set it after the material is built. See `lights.light.LightMask`.
    var lights: LightMask
    # A texture whose red channel scales how much light the surface sends
    # toward the camera, three.js's `specularMap`: the `PHONG` highlight,
    # and the env map's `reflectivity` on a `BASIC`, `LAMBERT` or `PHONG`
    # surface, as three.js's `specularmap_fragment` sets its
    # `specularStrength`. Data rather than color, so it must be `LINEAR`
    # and `IGNORED`.
    var specular_map: TextureId
    # Whether every fragment of a triangle is lit with the triangle's own
    # geometric normal, three.js's `flatShading`. The renderer puts that
    # normal on all three corners, so both rasterizers light it as they
    # light any other. Any kind that reads a normal can carry it.
    var flat_shading: Bool
    # A texture whose red channel moves each vertex along its normal,
    # three.js's `displacementMap`, and the distance a red of one moves it
    # and the distance every vertex moves besides, three.js's
    # `displacementScale` and `displacementBias`. The vertex stage reads
    # it, so the drawn, picked and shadowed surface all move. Data rather
    # than color, so it must be `LINEAR` and `IGNORED`. Set after the
    # material is built, as three.js sets them; `check_displacement`
    # checks them when the renderer and the raycaster read them.
    var displacement_map: TextureId
    var displacement_scale: Length
    var displacement_bias: Length
    # A `PHYSICAL` surface's index of refraction, three.js's `ior`, and
    # what its reflectance head on is tinted and scaled by, three.js's
    # `specularColor` and `specularIntensity`. Together they replace the
    # `STANDARD` reflectance of 0.04; see `base_reflectance`.
    var ior: Float32
    var specular_color: Color
    var specular_intensity: Float32
    # How much clear coat lies over a `PHYSICAL` surface, from zero to
    # one, three.js's `clearcoat`, and how rough that coat is, three.js's
    # `clearcoatRoughness`. Zero and zero by default, as there.
    var clearcoat: Float32
    var clearcoat_roughness: Float32
    # The maps over a `PHYSICAL` surface's reflectance and its coat, as
    # three.js reads them: `specularIntensityMap`, whose *alpha* multiplies
    # the specular intensity; `specularColorMap`, whose color multiplies
    # the specular color; `clearcoatMap`, whose red multiplies the clear
    # coat; `clearcoatRoughnessMap`, whose green multiplies the coat's
    # roughness; and `clearcoatNormalMap`, the coat's own tangent-space
    # normals, whose x and y are scaled by `clearcoatNormalScale`. The
    # color map holds color; the other four hold data.
    var specular_intensity_map: TextureId
    var specular_color_map: TextureId
    var clearcoat_map: TextureId
    var clearcoat_roughness_map: TextureId
    var clearcoat_normal_map: TextureId
    var clearcoat_normal_scale: Vector2
    # How rough a `PHYSICAL` surface's diffuse reflection is, from zero for
    # Lambert's to one, three.js's `diffuseRoughness`; the map whose red
    # channel multiplies it, `diffuseRoughnessMap`; and how much of the
    # highlight goes back toward the light, `retroreflectivity`.
    var diffuse_roughness: Float32
    var diffuse_roughness_map: TextureId
    var retroreflectivity: Float32
    # How much of a `PHYSICAL` surface's diffuse light is the opaque scene
    # behind it seen through it instead, from zero to one, three.js's
    # `transmission`, and a map whose red channel multiplies it, three.js's
    # `transmissionMap`. How deep the volume under the surface is, in the
    # geometry's own units, three.js's `thickness`, and a map whose green
    # channel multiplies it, three.js's `thicknessMap`. The color white
    # light becomes inside, three.js's `attenuationColor`, and how far it
    # travels to become it, three.js's `attenuationDistance`. How far the
    # three channels bend apart, three.js's `dispersion`. Both maps are
    # data, `LINEAR` and `IGNORED`. See `render.transmission`.
    var transmission: Float32
    var transmission_map: TextureId
    var thickness: Length
    var thickness_map: TextureId
    var attenuation_color: Color
    var attenuation_distance: Length
    var dispersion: Float32
    # A `PHYSICAL` surface's sheen, the lobe of cloth and velvet: how much
    # there is, from zero to one, three.js's `sheen`; its color as
    # authored, three.js's `sheenColor`, black by default; and how rough
    # it is, three.js's `sheenRoughness`. A map multiplies the color by
    # its color, and one multiplies the roughness by its *alpha*, as
    # three.js reads them. See `lights.physical_layers`.
    var sheen: Float32
    var sheen_color: Color
    var sheen_color_map: TextureId
    var sheen_roughness: Float32
    var sheen_roughness_map: TextureId
    # A thin film over a `PHYSICAL` surface: how much there is, three.js's
    # `iridescence`; its index of refraction, `iridescenceIOR`; and how
    # thin and how thick it is, `iridescenceThicknessRange`. Without a
    # thickness map the film is the range's maximum. A map multiplies the
    # amount by its red, and one reads the thickness from its green.
    var iridescence: Float32
    var iridescence_ior: Float32
    var iridescence_thickness_minimum: Length
    var iridescence_thickness_maximum: Length
    var iridescence_map: TextureId
    var iridescence_thickness_map: TextureId
    # How far a `PHYSICAL` surface's lobe is stretched, from zero to one,
    # three.js's `anisotropy`, and which way, turned from the tangent
    # counterclockwise, `anisotropyRotation`. A map turns and scales both
    # by its texel: red and green a direction, blue a strength.
    var anisotropy: Float32
    var anisotropy_rotation: Angle
    var anisotropy_map: TextureId
    # A compiled node graph that replaces parts of this surface's shading,
    # three.js's `colorNode`, `opacityNode`, `emissiveNode`, `normalNode`,
    # `positionNode` and `outputNode`, or `NO_NODES`. A program in the
    # store the renderer draws with; see `materials.nodes`.
    var nodes: NodeProgramId
    # The light through a `PHONG` surface, three.js's
    # `SubsurfaceScatteringShader`, or `NO_SCATTERING`. Set with
    # `set_scattering`.
    var scattering: Scattering
    # How many steps a `VOLUME` surface's ray takes, three.js's
    # `VolumeNodeMaterial.steps`. `DEFAULT_STEPS` on every kind; set with
    # `set_steps`.
    var steps: Int
    # Opt in to an immutable opaque-scene depth input for VOLUME rays.
    var volume_scene_depth: Bool
    # The material's own clipping planes, three.js's `clippingPlanes`, at
    # most `MAX_CLIPPING_PLANES`, each a unit normal and a constant packed
    # four floats apart so that a material stays a plain value. Read with
    # `clipping_planes`, set with `set_clipping_planes`.
    var _clip_planes: SIMD[DType.float32, 4 * MAX_CLIPPING_PLANES]
    var clip_plane_count: Int
    # True to cut away only what lies behind every plane rather than
    # behind any one, three.js's `clipIntersection`.
    var clip_intersection: Bool
    # True to cut the material's shadow with its planes too, three.js's
    # `clipShadows`.
    var clip_shadows: Bool
    # The depth, color and stencil state, three.js's fields of the same
    # names, with its defaults. Set them after the material is built, as
    # three.js sets them; `raster_state` and `depth_offset` check them
    # when the renderer reads them. See `render.raster_state`.
    var depth_test: Bool
    var depth_write: Bool
    var depth_func: DepthFunc
    var color_write: Bool
    # Whether a filled triangle's depth is pushed back, and by how much:
    # three.js's `polygonOffset`, `polygonOffsetFactor` and
    # `polygonOffsetUnits`. Lines and points are not pushed, as OpenGL's
    # `POLYGON_OFFSET_FILL` pushes neither.
    var polygon_offset: Bool
    var polygon_offset_factor: Float32
    var polygon_offset_units: Float32
    # Whether the stencil test runs and the stencil is written, three.js's
    # `stencilWrite`, and the rest of three.js's stencil fields. The
    # reference and the masks are from 0 to 255: the stencil buffer is
    # eight bits deep.
    var stencil_write: Bool
    var stencil_write_mask: Int
    var stencil_func: StencilFunc
    var stencil_ref: Int
    var stencil_func_mask: Int
    var stencil_fail: StencilOp
    var stencil_z_fail: StencilOp
    var stencil_z_pass: StencilOp
    # How a `DEPTH` material writes its depth, three.js's `depthPacking`.
    # `BASIC_DEPTH_PACKING` by default, as there, and on every other kind.
    var depth_packing: DepthPacking
    # Where a `DISTANCE` material measures from, in world space, and the
    # distances that map to zero and to one: three.js's `referencePosition`,
    # `nearDistance` and `farDistance`. three.js's defaults on every other
    # kind, which reads none of them.
    var reference_position: Vector3
    var near_distance: Length
    var far_distance: Length
    # Whether the scene's fog veils this surface, three.js's `fog`. On for
    # every kind that shows light, as there, and off for the data kinds.
    var fog: Bool
    # Whether anything drawn with this material is drawn at all, three.js's
    # `visible`. Off, the renderer leaves the object out of the frame and
    # out of the shadow maps, as three.js leaves it out of its lists.
    var visible: Bool
    # Whether a scene's `override_material` replaces this material,
    # three.js's `allowOverride`.
    var allow_override: Bool
    # Which faces a shadow map draws, three.js's `shadowSide`, or `None`
    # for the material's own `side`; see `Renderer.shadow_maps`.
    var shadow_side: Optional[Side]
    # The fragment flags, three.js's fields of the same names at its
    # defaults: `dithering`, `toneMapped`, `alphaHash`, `alphaToCoverage`
    # and `premultipliedAlpha`. `raster_state` carries them to both
    # rasterizers; see `render.fragment_flags` and `render.blend`.
    var dithering: Bool
    var tone_mapped: Bool
    var alpha_hash: Bool
    var alpha_to_coverage: Bool
    var premultiplied_alpha: Bool
    # The constant color and alpha a custom blending's constant factors
    # read, three.js's `blendColor` and `blendAlpha`. Black and zero by
    # default, as there. The color is sRGB, as `color` is, and is decoded
    # to linear light for the blend.
    var blend_color: Color
    var blend_alpha: Float32

    def __init__(
        out self,
        color: Color,
        map: TextureId = NO_TEXTURE,
        side: Side = FRONT_SIDE,
        opacity: Float32 = 1.0,
        blending: Optional[Blending] = None,
        kind: MaterialKind = LAMBERT,
        emissive: Color = Color(0, 0, 0),
        emissive_intensity: Float32 = 1.0,
        emissive_map: TextureId = NO_TEXTURE,
        vertex_colors: Bool = False,
        alpha_map: TextureId = NO_TEXTURE,
        alpha_test: Float32 = 0.0,
        specular: Color = Color(0, 0, 0),
        shininess: Float32 = 0.0,
        gradient_map: TextureId = NO_TEXTURE,
        matcap: TextureId = NO_TEXTURE,
        wireframe: Bool = False,
        transparent: Bool = False,
        dash_size: Length = NO_DASH,
        gap_size: Length = NO_DASH,
        dash_scale: Float32 = 1.0,
        point_size: PointSize = DEFAULT_POINT_SIZE,
        size_attenuation: Bool = True,
        rotation: Angle = NO_ROTATION,
        env_map: CubeTextureId = NO_CUBE_TEXTURE,
        reflectivity: Float32 = 1.0,
        combine: Combine = MULTIPLY_OPERATION,
        roughness: Float32 = 1.0,
        metalness: Float32 = 0.0,
        roughness_map: TextureId = NO_TEXTURE,
        metalness_map: TextureId = NO_TEXTURE,
        env_map_intensity: Float32 = 1.0,
        normal_map: TextureId = NO_TEXTURE,
        normal_scale: Vector2 = UNIT_NORMAL_SCALE,
        bump_map: TextureId = NO_TEXTURE,
        bump_scale: Float32 = 1.0,
        ior: Float32 = DEFAULT_IOR,
        specular_color: Color = _WHITE,
        specular_intensity: Float32 = 1.0,
        clearcoat: Float32 = 0.0,
        clearcoat_roughness: Float32 = 0.0,
        line_width: LineWidth = DEFAULT_LINE_WIDTH,
        dash_offset: Length = NO_DASH,
        ao_map: TextureId = NO_TEXTURE,
        ao_map_intensity: Float32 = 1.0,
        light_map: TextureId = NO_TEXTURE,
        light_map_intensity: Float32 = 1.0,
        specular_map: TextureId = NO_TEXTURE,
        flat_shading: Bool = False,
        transmission: Float32 = 0.0,
        transmission_map: TextureId = NO_TEXTURE,
        thickness: Length = NO_THICKNESS,
        thickness_map: TextureId = NO_TEXTURE,
        attenuation_color: Color = _WHITE,
        attenuation_distance: Length = NO_ATTENUATION,
        dispersion: Float32 = 0.0,
        depth_packing: DepthPacking = BASIC_DEPTH_PACKING,
        reference_position: Vector3 = Vector3(0, 0, 0),
        near_distance: Length = DEFAULT_NEAR_DISTANCE,
        far_distance: Length = DEFAULT_FAR_DISTANCE,
        fog: Optional[Bool] = None,
        sheen: Float32 = 0.0,
        sheen_color: Color = Color(0, 0, 0),
        sheen_color_map: TextureId = NO_TEXTURE,
        sheen_roughness: Float32 = 1.0,
        sheen_roughness_map: TextureId = NO_TEXTURE,
        iridescence: Float32 = 0.0,
        iridescence_ior: Float32 = DEFAULT_IRIDESCENCE_IOR,
        iridescence_thickness_minimum: Length = DEFAULT_THICKNESS_MINIMUM,
        iridescence_thickness_maximum: Length = DEFAULT_THICKNESS_MAXIMUM,
        iridescence_map: TextureId = NO_TEXTURE,
        iridescence_thickness_map: TextureId = NO_TEXTURE,
        anisotropy: Float32 = 0.0,
        anisotropy_rotation: Angle = NO_ROTATION,
        anisotropy_map: TextureId = NO_TEXTURE,
        specular_intensity_map: TextureId = NO_TEXTURE,
        specular_color_map: TextureId = NO_TEXTURE,
        clearcoat_map: TextureId = NO_TEXTURE,
        clearcoat_roughness_map: TextureId = NO_TEXTURE,
        clearcoat_normal_map: TextureId = NO_TEXTURE,
        clearcoat_normal_scale: Vector2 = UNIT_NORMAL_SCALE,
        diffuse_roughness: Float32 = 0.0,
        diffuse_roughness_map: TextureId = NO_TEXTURE,
        retroreflectivity: Float32 = 0.0,
        nodes: NodeProgramId = NO_NODES,
        env_map_rotation: Euler = NO_ENV_ROTATION,
        refraction_ratio: Float32 = DEFAULT_REFRACTION_RATIO,
        normal_map_type: NormalMapType = TANGENT_SPACE_NORMAL_MAP,
    ) raises:
        """Describe a surface.

        Args:
            color: The base color, modulated by any texture and by lighting.
            map: Id of the texture to sample, or `NO_TEXTURE`.
            side: `FRONT_SIDE`, `BACK_SIDE` or `DOUBLE_SIDE`.
            opacity: One for an opaque surface, less to see through it.
                Read only by a `transparent` material and by the alpha
                test, as in three.js.
            blending: `OPAQUE` or `BLEND`. Left unset it follows
                `transparent`. Set it to say so explicitly.
            kind: `LAMBERT` to be lit by the scene's lights, `PHONG` to be
                lit and to carry a highlight as well, `BASIC` to show
                the color and texture as they are, `NORMALS` to show the
                view-space normal as a color, or `DEPTH` to show how far
                away the surface is. The last two show data rather than
                light: they take only `side`, `opacity` and `blending`, and
                `DEPTH` a `map` whose alpha cuts the surface out; `color`
                must be opaque white. `normal_material` and
                `depth_material` build them.
            emissive: Light the surface gives off, as authored in sRGB.
                Black, the default, gives off none.
            emissive_intensity: What `emissive` is scaled by. One leaves it
                as authored.
            emissive_map: Id of a texture that multiplies the emissive per
                texel, or `NO_TEXTURE`. It multiplies `emissive`, so on its
                own, over black, it adds nothing -- as in three.js.
            vertex_colors: Whether the geometry's `color` attribute, three
                or four linear floats per vertex, multiplies `color` at each
                vertex. The renderer refuses a geometry that has none when
                this is set.
            alpha_map: Id of a texture whose green channel multiplies this
                surface's alpha, or `NO_TEXTURE`. It must be built
                `LINEAR` and `alpha=IGNORED`: it holds data, not color.
                Sampled at the same coordinate as `map`, so a material
                naming both must give them one transform.
            alpha_test: The alpha a fragment must reach to be drawn, from
                zero to one. Zero draws every fragment, as in three.js.
                Above zero, a fragment below it is thrown away and claims
                no depth, so what is behind shows through the hole.
            specular: How much light the surface sends toward the camera,
                as authored in sRGB. Black, the default, gives no
                highlight. Only a `PHONG` material has one, and any other
                kind refuses a color here. `phong_material` passes
                three.js's own default.
            shininess: How tight the highlight is; must not be negative.
                Zero spreads it over the whole lit side, as three.js
                allows. Only a `PHONG` material reads it.
            gradient_map: Id of the ramp a `TOON` surface steps through,
                or `NO_TEXTURE` for three.js's two-tone fallback. Only a
                `TOON` material reads it.
            matcap: Id of the image a `MATCAP` surface is looked up in, or
                `NO_TEXTURE` for three.js's gray gradient. Only a `MATCAP`
                material reads it.
            wireframe: Whether to draw the lines of the triangles rather
                than fill them, three.js's `wireframe`. The lines are
                drawn by the line pass, so the kind must be `BASIC` and
                there must be no map.
            transparent: Whether the surface blends over what is behind
                it, three.js's `transparent`. Off, the default, it is drawn
                opaque with an alpha of one whatever its opacity or its
                texture's alpha say, which only the alpha test reads.
            dash_size: How long each dash of a line is, along the line,
                three.js's `dashSize`. Read with `gap_size`, and only by
                a line: `line_dashed_material` passes three.js's defaults.
            gap_size: How long the gap after each dash is, three.js's
                `gapSize`. Zero, the default, is a solid line.
            dash_scale: What the distance along the line is multiplied by
                before the dashes are measured, three.js's `scale`.
            point_size: How big a point drawn with this material is, in
                pixels, three.js's `PointsMaterial.size`. One pixel by
                default, as there. Only a point reads it.
            size_attenuation: Whether a point or a sprite shrinks with its
                distance from the camera, three.js's `sizeAttenuation`.
                On by default, as there. Only a point or a sprite reads it.
            rotation: How far a sprite is turned about the line of sight,
                counterclockwise, three.js's `SpriteMaterial.rotation`.
                Zero by default. Only a sprite reads it.
            env_map: Id of the cube texture the surface reflects, three.js's
                `envMap`, or `NO_CUBE_TEXTURE` for none, or
                `SCENE_ENVIRONMENT` to reflect the scene's `environment`.
                Only a `BASIC`, `LAMBERT` or `PHONG` material reflects.
            reflectivity: How much of the reflection joins the surface's
                light, from zero to one, three.js's `reflectivity`. One
                by default, as there.
            combine: How the reflection joins, three.js's `combine`:
                `MULTIPLY_OPERATION`, the default, `MIX_OPERATION` or
                `ADD_OPERATION`. See `combine_light`. A `STANDARD` or
                `PHYSICAL` material reflects by its roughness instead and
                refuses both this and `reflectivity`.
            roughness: How rough a `STANDARD` or `PHYSICAL` surface is,
                from zero to one, three.js's `roughness`. One by default.
            metalness: How much of a metal it is, from zero to one,
                three.js's `metalness`. Zero by default.
            roughness_map: Id of a texture whose green channel multiplies
                the roughness, or `NO_TEXTURE`. Data: `LINEAR`, `IGNORED`.
            metalness_map: Id of a texture whose blue channel multiplies
                the metalness, or `NO_TEXTURE`. Data: `LINEAR`, `IGNORED`.
            env_map_intensity: What a physical surface's environment is
                multiplied by, three.js's `envMapIntensity`. One by default.
            normal_map: Id of a texture of tangent-space normals, or
                `NO_TEXTURE`. Data: `LINEAR`, `IGNORED`. Sampled at the
                same coordinate as `map`, so their transforms must agree.
            normal_scale: What the map's x and y are scaled by, three.js's
                `normalScale`. One and one by default.
            bump_map: Id of a texture whose red channel is a height, or
                `NO_TEXTURE`. Data: `LINEAR`, `IGNORED`. A material names
                a normal map or a bump map, not both.
            bump_scale: What that height is scaled by, three.js's
                `bumpScale`. One by default.
            ior: A `PHYSICAL` surface's index of refraction, from one to
                2.333, three.js's `ior`. One and a half by default.
            specular_color: What its reflectance head on is tinted by, as
                authored in sRGB, three.js's `specularColor`. White.
            specular_intensity: What that reflectance is scaled by, from
                zero to one, three.js's `specularIntensity`. One.
            clearcoat: How much clear coat lies over a `PHYSICAL` surface,
                from zero to one. Zero by default.
            clearcoat_roughness: How rough the coat is, from zero to one.
                Zero by default.
            line_width: How wide a wide line is, in pixels or in the
                world, three.js's `linewidth` and `worldUnits`. One pixel
                by default. Only a wide line reads it.
            dash_offset: How far the dashes of a wide line are slid along
                it, three.js's `dashOffset`. Zero by default.
            ao_map: Id of a texture whose red channel dims the indirect
                light, or `NO_TEXTURE`. Data: `LINEAR`, `IGNORED`.
            ao_map_intensity: How strongly the ao map dims, three.js's
                `aoMapIntensity`. One by default; zero dims nothing.
            light_map: Id of a texture of baked light added to the
                indirect diffuse light, or `NO_TEXTURE`. Its alpha must be
                `IGNORED`.
            light_map_intensity: What the light map is scaled by,
                three.js's `lightMapIntensity`. One by default.
            specular_map: Id of a texture whose red channel scales the
                highlight and the reflection, three.js's `specularMap`, or
                `NO_TEXTURE`. Data: `LINEAR`, `IGNORED`. Sampled at the
                same coordinate as `map`, so their transforms must agree.
            flat_shading: Whether every fragment of a triangle is lit with
                the triangle's own geometric normal rather than with the
                interpolated vertex normals, three.js's `flatShading`.
            transmission: How much of a `PHYSICAL` surface's diffuse light
                is the scene behind it, from zero to one, three.js's
                `transmission`. Zero by default.
            transmission_map: Id of a texture whose red channel multiplies
                the transmission, or `NO_TEXTURE`. Data: `LINEAR`,
                `IGNORED`.
            thickness: How deep the volume under the surface is, in the
                geometry's own units, three.js's `thickness`. Zero by
                default.
            thickness_map: Id of a texture whose green channel multiplies
                the thickness, or `NO_TEXTURE`. Data: `LINEAR`, `IGNORED`.
            attenuation_color: The color white light becomes inside the
                volume, as authored in sRGB, three.js's
                `attenuationColor`. White by default.
            attenuation_distance: How far the light travels to become it,
                three.js's `attenuationDistance`. Infinite by default,
                which dims nothing.
            dispersion: How far the three channels bend apart, three.js's
                `dispersion`. Zero by default.
            depth_packing: How a `DEPTH` material writes its depth,
                three.js's `depthPacking`. `BASIC_DEPTH_PACKING` by default.
            reference_position: Where a `DISTANCE` material measures from,
                in world space. The origin by default.
            near_distance: The distance a `DISTANCE` material writes as
                zero. One meter by default.
            far_distance: The distance it writes as one. A thousand meters
                by default.
            fog: Whether the scene's fog veils the surface, three.js's
                `fog`. Left unset it is on, and off for a data kind.
            sheen: How much sheen lies over a `PHYSICAL` surface, from zero
                to one, three.js's `sheen`. Zero by default.
            sheen_color: The sheen's color, as authored in sRGB, three.js's
                `sheenColor`. Black by default.
            sheen_color_map: Id of a texture whose color multiplies the
                sheen color, or `NO_TEXTURE`. Its alpha must be `IGNORED`.
            sheen_roughness: How rough the sheen is, from zero to one,
                three.js's `sheenRoughness`. One by default.
            sheen_roughness_map: Id of a texture whose *alpha* multiplies
                the sheen roughness, or `NO_TEXTURE`. `LINEAR`, and its
                alpha read: `COVERAGE`.
            iridescence: How much thin film lies over a `PHYSICAL` surface,
                from zero to one, three.js's `iridescence`. Zero by default.
            iridescence_ior: The film's index of refraction, from one to
                2.333, three.js's `iridescenceIOR`. 1.3 by default.
            iridescence_thickness_minimum: How thin the film is at a
                thickness texel of zero, three.js's
                `iridescenceThicknessRange[0]`. 100 nanometers by default.
            iridescence_thickness_maximum: How thick it is at a texel of
                one, and everywhere without a thickness map,
                `iridescenceThicknessRange[1]`. 400 nanometers by default.
            iridescence_map: Id of a texture whose red channel multiplies
                the iridescence, or `NO_TEXTURE`. Data: `LINEAR`, `IGNORED`.
            iridescence_thickness_map: Id of a texture whose green channel
                mixes the thickness range, or `NO_TEXTURE`. Data.
            anisotropy: How far a `PHYSICAL` surface's lobe is stretched,
                from zero to one, three.js's `anisotropy`. Zero by default.
            anisotropy_rotation: Which way, from the tangent,
                counterclockwise, three.js's `anisotropyRotation`.
            anisotropy_map: Id of a texture whose red and green turn the
                stretch and whose blue scales it, or `NO_TEXTURE`. Data.
            specular_intensity_map: Id of a texture whose *alpha*
                multiplies the specular intensity, three.js's
                `specularIntensityMap`, or `NO_TEXTURE`. `LINEAR`, and its
                alpha read: `COVERAGE`.
            specular_color_map: Id of a texture whose color multiplies the
                specular color, three.js's `specularColorMap`, or
                `NO_TEXTURE`. Its alpha must be `IGNORED`.
            clearcoat_map: Id of a texture whose red channel multiplies
                the clear coat, three.js's `clearcoatMap`, or
                `NO_TEXTURE`. Data: `LINEAR`, `IGNORED`.
            clearcoat_roughness_map: Id of a texture whose green channel
                multiplies the coat's roughness, three.js's
                `clearcoatRoughnessMap`, or `NO_TEXTURE`. Data.
            clearcoat_normal_map: Id of a texture of tangent-space normals
                the coat lies on, three.js's `clearcoatNormalMap`, or
                `NO_TEXTURE`. Data.
            clearcoat_normal_scale: What the coat's normal map's x and y
                are scaled by, three.js's `clearcoatNormalScale`. One and
                one by default.
            diffuse_roughness: How rough a `PHYSICAL` surface's diffuse
                reflection is, from zero to one, three.js's
                `diffuseRoughness`. Zero, the default, is Lambert's cosine
                lobe; clay and stone are rougher, and look flatter. See
                `lights.eon`.
            diffuse_roughness_map: Id of a texture whose red channel
                multiplies the diffuse roughness, or `NO_TEXTURE`. Data:
                `LINEAR`, `IGNORED`.
            retroreflectivity: How much of a `PHYSICAL` surface's highlight
                goes back toward the light instead of on, from zero to one,
                three.js's `retroreflectivity`. A road sign has a lot. Zero
                by default.
            nodes: Id of a compiled node graph that replaces parts of the
                shading, or `NO_NODES`: a node material. See
                `materials.nodes`.
            env_map_rotation: How the environment is turned before it is
                read, three.js's `envMapRotation`. None by default.
            refraction_ratio: The ratio of the indices of refraction a
                `BASIC`, `LAMBERT` or `PHONG` surface bends its view by
                under a refraction mapping, three.js's `refractionRatio`.
                0.98 by default.
            normal_map_type: Which frame the normal map's texels are in,
                three.js's `normalMapType`: `TANGENT_SPACE_NORMAL_MAP`, the
                default, or `OBJECT_SPACE_NORMAL_MAP`.

        Raises:
            Error: If `map` or `emissive_map` is a negative other than
                `NO_TEXTURE` — which would be an id nothing can ever hold
                rather than a deliberate absence — `opacity` is outside zero
                to one, `emissive_intensity` is negative, `side`, `blending`
                or `kind` holds a value that is none of its named constants,
                or a `gradient_map` is given on a kind that is not `TOON`,
                or a `matcap` on a kind that is not `MATCAP`, or either id
                is a negative other than `NO_TEXTURE`,
                or `kind` is unlit -- `BASIC` or `MATCAP` -- and any
                emissive term was given, which neither of three.js's two
                has a place for. A `NORMALS`
                or `DEPTH` material refuses a color that is not opaque
                white, any emissive term and vertex colors, and `NORMALS`
                refuses a map as well: neither shader reads them. A bare
                integer in their place is a compile error; a wrong value
                inside the right type is refused here. An `alpha_map` that
                is a negative other than `NO_TEXTURE`, an `alpha_test`
                outside zero to one or not finite, and an `alpha_map` on a
                `NORMALS` material are all refused too. A `shininess`
                that is negative or not finite is refused, and so is any
                highlight -- a `specular` that is not black, or a positive
                `shininess` -- on a kind that is not `PHONG`. A `NORMALS`
                or `DEPTH` material whose blending resolves to `BLEND`,
                whether stated or taken from `transparent`, is
                refused as well. A `wireframe` on a kind that is not
                `BASIC`, or beside a map or an alpha map, is refused: a
                line has no normal for a light to reach and no surface
                coordinate to sample a map with. A `dash_size` or
                `gap_size` that is negative or not finite is refused, as
                is a `dash_scale` that is not finite, a gap with no dash
                before it, which would draw nothing, and any dash on a
                kind that is not `BASIC` or on a wireframe. A `point_size`
                that is not a positive number, a `rotation` that is not
                finite, and any of the three -- a size that is not the
                default, attenuation off, or a turn -- on a kind that is
                not `BASIC` are refused: only a point or a sprite reads
                them, and both are drawn unlit. An `env_map` that is a
                negative other than `NO_CUBE_TEXTURE` or
                `SCENE_ENVIRONMENT`, a `reflectivity` outside zero to one
                or not finite, a `combine` that is none of the three, and
                any of the three set on a kind that does not reflect -- an
                env map at all, a reflectivity that is not one, or a
                combine that is not `MULTIPLY_OPERATION` on a `TOON`,
                `MATCAP`, `NORMALS` or `DEPTH` material -- are refused,
                as is an env map on a wireframe, which has no surface to
                reflect from. A `roughness`, `metalness`, `clearcoat`,
                `clearcoat_roughness` or `specular_intensity` outside
                zero to one or not finite, an `ior` outside one to 2.333
                or not finite, an `env_map_intensity` that is negative or
                not finite, a `normal_scale` or `bump_scale` that is not
                finite, and any map id that is a negative other than
                `NO_TEXTURE` are refused. A roughness that is not one, a
                metalness that is not zero, a roughness or metalness map,
                or an env map intensity that is not one on a kind that is
                not `STANDARD` or `PHYSICAL` is refused, and so is a
                `reflectivity` that is not one or a `combine` that is not
                the default on one that is: a physical surface reflects by
                its roughness. An `ior` that is not the default, a
                `specular_color` that is not white, a `specular_intensity`
                that is not one, or any clear coat on a kind that is not
                `PHYSICAL` is refused. A normal map or a bump map on a
                `BASIC`, `DEPTH` or `NORMALS` material is refused, which
                refuses one on a wireframe too, as are both on one
                material, a `normal_scale` that is not one and one with no
                normal map, and a `bump_scale` that is not one with no
                bump map. A `line_width` that is not a positive number, a
                `dash_offset` that is not finite, and either set on a kind
                that is not `BASIC` or on a wireframe are refused: only a
                wide line reads them, and a wide line is unlit. An
                `ao_map` or a `light_map` that is a negative other than
                `NO_TEXTURE`, an intensity for either that is negative or
                not finite, an intensity that is not one with no map to
                scale, and either map on a kind with no indirect term or
                on a wireframe are refused. A
                `specular_map` that is a negative other than `NO_TEXTURE`,
                or one on a kind that is not `BASIC`, `LAMBERT` or `PHONG`,
                or on a wireframe, is refused. A `flat_shading` on a kind
                that reads no normal -- `BASIC`, `DEPTH` or `SHADOW` -- is
                refused, which refuses it on a wireframe too. A
                `transmission` outside zero to one or not finite, a
                `thickness` that is negative or not finite, an
                `attenuation_distance` that is not above zero, a
                `dispersion` that is negative or not finite, either map id
                a negative other than `NO_TEXTURE`, and any of the seven
                that is not its default on a kind that is not `PHYSICAL`
                are refused. A
                `depth_packing` that is none of the four, or one that is not
                `BASIC_DEPTH_PACKING` on a kind that is not `DEPTH` or beside
                an opacity below one, is refused. A `reference_position`,
                `near_distance` or `far_distance` that is not the default on
                a kind that is not `DISTANCE`, an opacity below one on a
                `DISTANCE` material, and a range that `check_distance_range`
                refuses are refused. `fog` set on a data kind is refused.
                A `sheen`,
                `sheen_roughness`, `iridescence` or `anisotropy` outside
                zero to one or not finite, an `iridescence_ior` outside
                one to 2.333, a thickness that is negative or not finite,
                an `anisotropy_rotation` that is not finite, a layer map
                id that is a negative other than `NO_TEXTURE`, a sheen map
                with no sheen, an iridescence map with no iridescence, an
                anisotropy map with no anisotropy, and any of these that
                is not the default on a kind that is not `PHYSICAL` are
                refused. A specular or clearcoat map id that is a negative
                other than `NO_TEXTURE`, a `clearcoat_normal_scale` that is
                not finite, or that is not one with no clearcoat normal
                map, a clearcoat map with no clear coat, and a specular map
                on a kind that is not `PHYSICAL` are refused. A
                `diffuse_roughness` or a `retroreflectivity` outside zero to
                one or not finite, a diffuse roughness map with no diffuse
                roughness, and any of the three on a kind that is not
                `PHYSICAL` are refused. A `nodes` id that is a negative other than
                `NO_NODES`, or one on a kind that `takes_nodes` refuses or
                on a wireframe, is
                refused. An `env_map_rotation` whose angles are not finite
                or whose order is none of the six, or that turns anything
                on a kind that does not reflect, is refused. A
                `refraction_ratio` that is negative or not finite, or that
                is not the default on a kind other than `BASIC`, `LAMBERT`
                or `PHONG`, is refused. A `normal_map_type` that is none of
                the two, or `OBJECT_SPACE_NORMAL_MAP` with no normal map, is
                refused.
        """
        if map.value < 0 and map != NO_TEXTURE:
            raise Error("A material's texture id cannot be negative")
        require_unit_range(opacity, "Opacity must be between zero and one")
        require_valid(
            side.is_valid(),
            "A material's side must be FRONT_SIDE, BACK_SIDE or DOUBLE_SIDE",
        )
        require_valid(
            kind.is_valid(),
            (
                "A material's kind must be BASIC, LAMBERT, NORMALS, DEPTH,"
                " PHONG, TOON, MATCAP, STANDARD, PHYSICAL, SHADOW, DISTANCE,"
                " GOURAUD or VOLUME"
            ),
        )
        if gradient_map.value < 0 and gradient_map != NO_TEXTURE:
            raise Error("A material's gradient map id cannot be negative")
        if kind != TOON and gradient_map != NO_TEXTURE:
            raise Error(
                "Only a toon material steps through a ramp: give it"
                " kind=TOON, or build it with toon_material"
            )
        if matcap.value < 0 and matcap != NO_TEXTURE:
            raise Error("A material's matcap id cannot be negative")
        if kind != MATCAP and matcap != NO_TEXTURE:
            raise Error(
                "Only a matcap material is looked up in an image: give it"
                " kind=MATCAP, or build it with matcap_material"
            )
        if emissive_map.value < 0 and emissive_map != NO_TEXTURE:
            raise Error("A material's emissive map id cannot be negative")
        if alpha_map.value < 0 and alpha_map != NO_TEXTURE:
            raise Error("A material's alpha map id cannot be negative")
        require_unit_finite(
            Float64(alpha_test), "An alpha test must be between zero and one"
        )
        require_non_negative_finite(
            Float64(shininess), "A shininess cannot be negative"
        )
        if kind != PHONG and (_gives_off_light(specular, 1.0) or shininess > 0):
            raise Error(
                "Only a phong material has a highlight: give it kind=PHONG,"
                " or build it with phong_material"
            )
        require_non_negative(
            emissive_intensity, "An emissive intensity cannot be negative"
        )
        if (kind.is_unlit() or kind == VOLUME) and (
            emissive_map != NO_TEXTURE
            or _gives_off_light(emissive, emissive_intensity)
        ):
            raise Error(
                "An unlit material has no emissive term: a basic one shows"
                " its color whatever the lights do, a matcap one shows an"
                " image that is light already, and a volume one has only its"
                " graph's emissive node"
            )
        if kind.is_data():
            # Neither shader reads a color, an emissive term or the vertex
            # colors, so a value there is a mistake rather than a choice.
            if not _is_opaque_white(color):
                raise Error(
                    "A normal or depth material has no color: pass opaque"
                    " white, or build it with normal_material or"
                    " depth_material"
                )
            if emissive_map != NO_TEXTURE or _gives_off_light(
                emissive, emissive_intensity
            ):
                raise Error(
                    "A normal or depth material has no emissive term: it"
                    " shows data, not light"
                )
            if vertex_colors:
                raise Error(
                    "A normal or depth material has no vertex colors: it"
                    " shows data, not light"
                )
            if kind == NORMALS and (
                map != NO_TEXTURE or alpha_map != NO_TEXTURE
            ):
                raise Error(
                    "A normal material has no map: it shows the normal, not"
                    " an image"
                )
        self.color = color
        self.map = map
        self.side = side
        self.opacity = opacity
        self.kind = kind
        self.emissive = emissive
        self.emissive_intensity = emissive_intensity
        self.emissive_map = emissive_map
        self.vertex_colors = vertex_colors
        self.alpha_map = alpha_map
        self.alpha_test = alpha_test
        self.specular = specular
        self.shininess = shininess
        self.gradient_map = gradient_map
        self.matcap = matcap
        # Refused here rather than shaded differently at the far end. A
        # wireframe is drawn by the line pass, and that pass reads no
        # light and samples no image; see `render.rasterizer.rasterize_line`.
        if wireframe and kind != BASIC:
            raise Error(
                "Only a basic material can be a wireframe: a line has no"
                " surface, so it has no normal for a light to reach"
            )
        if wireframe and (map != NO_TEXTURE or alpha_map != NO_TEXTURE):
            raise Error(
                "A wireframe material has no map: a line has no surface"
                " coordinates to sample one with"
            )
        self.wireframe = wireframe
        self.transparent = transparent
        var dash = dash_size.to(METER)
        var gap = gap_size.to(METER)
        require_dash_size(dash)
        require_gap_size(gap)
        require_finite(Float64(dash_scale), "A dash scale must be finite")
        if gap > 0 and dash == 0:
            raise Error(
                "A dashed line needs a dash: a gap with no dash before it"
                " draws nothing"
            )
        # Refused for the reason a wireframe is refused on a lit kind: only
        # the line pass measures a distance along what it draws. A
        # wireframe is drawn by that pass, but its edges are paired from a
        # surface and carry no distance along them.
        if gap > 0 and kind != BASIC:
            raise Error(
                "Only a basic material can be dashed: dashes are measured"
                " along a line, and only a line has a length to measure"
            )
        if gap > 0 and wireframe:
            raise Error(
                "A wireframe cannot be dashed: its edges are paired from a"
                " surface and carry no distance along them"
            )
        self.dash_size = dash_size
        self.gap_size = gap_size
        self.dash_scale = dash_scale
        # Refused for the reason a dash is refused on a lit kind: only a
        # wide line reads a width or an offset, and a wide line is unlit.
        # A wireframe is drawn by the one-pixel line pass, which cannot
        # draw any wider.
        require_valid(
            line_width.is_valid(),
            "A line width must be a positive, finite number",
        )
        require_finite(
            Float64(dash_offset.to(METER)), "A dash offset must be finite"
        )
        var widened = line_width != DEFAULT_LINE_WIDTH or dash_offset != NO_DASH
        if widened and kind != BASIC:
            raise Error(
                "Only a basic material draws a wide line: a line has no"
                " surface for a light to reach, so only it reads a width"
            )
        if widened and wireframe:
            raise Error(
                "A wireframe is one pixel wide: it is drawn by the line"
                " pass, which has no width or dash offset to read"
            )
        self.line_width = line_width
        self.dash_offset = dash_offset
        # Refused for the reason a dash is refused on a lit kind: only a
        # point reads a size and only a sprite reads a turn, and both are
        # drawn unlit. The default size and attenuation are what every
        # other material carries without reading, so only a change is a
        # mistake.
        require_valid(
            point_size.is_valid(),
            "A point size must be a positive number of pixels",
        )
        require_finite(
            Float64(rotation.to(RADIAN)), "A sprite rotation must be finite"
        )
        if kind != BASIC and (
            point_size != DEFAULT_POINT_SIZE or not size_attenuation
        ):
            raise Error(
                "Only a basic material draws points or sprites: a point has"
                " no surface for a light to reach, so only it reads a size"
                " or an attenuation"
            )
        if kind != BASIC and rotation != NO_ROTATION:
            raise Error(
                "Only a basic material draws a sprite: a sprite is unlit, so"
                " only it reads a rotation"
            )
        self.point_size = point_size
        self.size_attenuation = size_attenuation
        self.rotation = rotation
        # The environment, refused where nothing reads it: three.js's toon,
        # matcap, normal and depth shaders have no envmap chunk, so a value
        # there is a mistake rather than a choice, and a wireframe is drawn
        # by the line pass, which reads no normal to reflect from.
        if (
            env_map.value < 0
            and env_map != NO_CUBE_TEXTURE
            and env_map != SCENE_ENVIRONMENT
        ):
            raise Error("A material's env map id cannot be negative")
        require_unit_finite(
            Float64(reflectivity), "A reflectivity must be between zero and one"
        )
        require_valid(
            combine.is_valid(),
            (
                "A material's combine must be MULTIPLY_OPERATION, MIX_OPERATION"
                " or ADD_OPERATION"
            ),
        )
        if not kind.reflects() and (
            env_map != NO_CUBE_TEXTURE
            or reflectivity != 1
            or combine != MULTIPLY_OPERATION
        ):
            raise Error(
                "Only a basic, lambert or phong material reflects an"
                " environment: no other shader reads an env map"
            )
        if wireframe and env_map != NO_CUBE_TEXTURE:
            raise Error(
                "A wireframe material has no env map: a line has no surface"
                " to reflect from"
            )
        self.env_map = env_map
        self.reflectivity = reflectivity
        self.combine = combine
        # The physical terms, refused where nothing reads them: only the
        # two physical shaders read a roughness or a metalness, and only
        # the physical one an index, a specular color or a clear coat.
        require_unit_finite(
            Float64(roughness), "A roughness must be between zero and one"
        )
        require_unit_finite(
            Float64(metalness), "A metalness must be between zero and one"
        )
        if roughness_map.value < 0 and roughness_map != NO_TEXTURE:
            raise Error("A material's roughness map id cannot be negative")
        if metalness_map.value < 0 and metalness_map != NO_TEXTURE:
            raise Error("A material's metalness map id cannot be negative")
        require_non_negative_finite(
            Float64(env_map_intensity),
            "An env map intensity cannot be negative",
        )
        if not kind.is_physical() and (
            roughness != 1
            or metalness != 0
            or roughness_map != NO_TEXTURE
            or metalness_map != NO_TEXTURE
            or env_map_intensity != 1
        ):
            raise Error(
                "Only a standard or physical material has a roughness and a"
                " metalness: give it kind=STANDARD, or build it with"
                " standard_material"
            )
        if kind.is_physical() and (
            reflectivity != 1 or combine != MULTIPLY_OPERATION
        ):
            raise Error(
                "A standard or physical material reflects by its roughness"
                " and metalness: it reads no reflectivity and no combine"
            )
        if not isfinite(ior) or ior < MIN_IOR or ior > MAX_IOR:
            raise Error("An index of refraction must be between one and 2.333")
        require_unit_finite(
            Float64(specular_intensity),
            "A specular intensity must be between zero and one",
        )
        require_unit_finite(
            Float64(clearcoat), "A clearcoat must be between zero and one"
        )
        require_unit_finite(
            Float64(clearcoat_roughness),
            "A clearcoat roughness must be between zero and one",
        )
        if kind != PHYSICAL and (
            ior != DEFAULT_IOR
            or not _is_opaque_white(specular_color)
            or specular_intensity != 1
            or clearcoat != 0
            or clearcoat_roughness != 0
        ):
            raise Error(
                "Only a physical material has an index of refraction, a"
                " specular color or a clear coat: give it kind=PHYSICAL, or"
                " build it with physical_material"
            )
        self.roughness = roughness
        self.metalness = metalness
        self.roughness_map = roughness_map
        self.metalness_map = metalness_map
        self.env_map_intensity = env_map_intensity
        self.ior = ior
        self.specular_color = specular_color
        self.specular_intensity = specular_intensity
        self.clearcoat = clearcoat
        self.clearcoat_roughness = clearcoat_roughness
        # The volume, refused where nothing reads it: only the physical
        # shader transmits. An infinite attenuation distance is the
        # default and dims nothing; not-a-number is not above zero.
        require_unit_finite(
            Float64(transmission), "A transmission must be between zero and one"
        )
        var deep = thickness.to(METER)
        require_non_negative_finite(
            Float64(deep), "A thickness cannot be negative"
        )
        if not (attenuation_distance.to(METER) > 0):
            raise Error("An attenuation distance must be above zero")
        require_non_negative_finite(
            Float64(dispersion), "A dispersion cannot be negative"
        )
        if transmission_map.value < 0 and transmission_map != NO_TEXTURE:
            raise Error("A material's transmission map id cannot be negative")
        if thickness_map.value < 0 and thickness_map != NO_TEXTURE:
            raise Error("A material's thickness map id cannot be negative")
        if kind != PHYSICAL and _has_volume(
            transmission,
            transmission_map,
            deep,
            thickness_map,
            attenuation_color,
            attenuation_distance.to(METER),
            dispersion,
        ):
            raise Error(
                "Only a physical material transmits: give it kind=PHYSICAL,"
                " or build it with physical_material"
            )
        self.transmission = transmission
        self.transmission_map = transmission_map
        self.thickness = thickness
        self.thickness_map = thickness_map
        self.attenuation_color = attenuation_color
        self.attenuation_distance = attenuation_distance
        self.dispersion = dispersion
        # The three layers, refused where nothing reads them: only the
        # physical shader has a sheen, a film or a stretch, and a map with
        # no amount to multiply does nothing.
        require_unit_finite(
            Float64(sheen), "A sheen must be between zero and one"
        )
        require_unit_finite(
            Float64(sheen_roughness),
            "A sheen roughness must be between zero and one",
        )
        require_unit_finite(
            Float64(iridescence), "An iridescence must be between zero and one"
        )
        if (
            not isfinite(iridescence_ior)
            or iridescence_ior < MIN_IOR
            or iridescence_ior > MAX_IOR
        ):
            raise Error(
                "An iridescence index of refraction must be between one and"
                " 2.333"
            )
        var thinnest = iridescence_thickness_minimum.to(NANOMETER)
        var thickest = iridescence_thickness_maximum.to(NANOMETER)
        if not isfinite(thinnest + thickest) or min(thinnest, thickest) < 0:
            raise Error("A film thickness cannot be negative")
        require_unit_finite(
            Float64(anisotropy), "An anisotropy must be between zero and one"
        )
        require_finite(
            Float64(anisotropy_rotation.to(RADIAN)),
            "An anisotropy rotation must be finite",
        )
        var lowest = min(
            min(sheen_color_map.value, sheen_roughness_map.value),
            min(
                min(iridescence_map.value, iridescence_thickness_map.value),
                anisotropy_map.value,
            ),
        )
        if lowest < NO_TEXTURE.value:
            raise Error("A material's layer map id cannot be negative")
        if sheen == 0 and (
            sheen_color_map != NO_TEXTURE or sheen_roughness_map != NO_TEXTURE
        ):
            raise Error("A sheen map needs a sheen to multiply")
        if iridescence == 0 and (
            iridescence_map != NO_TEXTURE
            or iridescence_thickness_map != NO_TEXTURE
        ):
            raise Error("An iridescence map needs an iridescence to multiply")
        if anisotropy == 0 and anisotropy_map != NO_TEXTURE:
            raise Error("An anisotropy map needs an anisotropy to turn")
        var layered = (
            sheen != 0
            or not rgb_is_black(sheen_color)
            or sheen_roughness != 1
            or iridescence != 0
            or iridescence_ior != DEFAULT_IRIDESCENCE_IOR
            or iridescence_thickness_minimum != DEFAULT_THICKNESS_MINIMUM
            or iridescence_thickness_maximum != DEFAULT_THICKNESS_MAXIMUM
            or anisotropy != 0
            or anisotropy_rotation != NO_ROTATION
        )
        if kind != PHYSICAL and layered:
            raise Error(
                "Only a physical material has a sheen, an iridescence or an"
                " anisotropy: give it kind=PHYSICAL, or build it with"
                " physical_material"
            )
        self.sheen = sheen
        self.sheen_color = sheen_color
        self.sheen_color_map = sheen_color_map
        self.sheen_roughness = sheen_roughness
        self.sheen_roughness_map = sheen_roughness_map
        self.iridescence = iridescence
        self.iridescence_ior = iridescence_ior
        self.iridescence_thickness_minimum = iridescence_thickness_minimum
        self.iridescence_thickness_maximum = iridescence_thickness_maximum
        self.iridescence_map = iridescence_map
        self.iridescence_thickness_map = iridescence_thickness_map
        self.anisotropy = anisotropy
        self.anisotropy_rotation = anisotropy_rotation
        self.anisotropy_map = anisotropy_map
        # The specular and coat maps, refused where nothing reads them:
        # only the physical shader has them, and a coat map with no coat
        # to multiply does nothing, as three.js reads none without
        # `USE_CLEARCOAT`. A clear coat above zero is physical already.
        var mapped_lowest = min(
            min(specular_intensity_map.value, specular_color_map.value),
            min(
                min(clearcoat_map.value, clearcoat_roughness_map.value),
                clearcoat_normal_map.value,
            ),
        )
        if mapped_lowest < NO_TEXTURE.value:
            raise Error(
                "A material's specular or clearcoat map id cannot be negative"
            )
        var coat_scale = clearcoat_normal_scale
        require_finite_group(
            coat_scale.is_finite(),
            "A clearcoat normal scale must be finite",
        )
        var coat_scaled = coat_scale.x != 1 or coat_scale.y != 1
        if clearcoat_normal_map == NO_TEXTURE and coat_scaled:
            raise Error(
                "A clearcoat normal scale needs a clearcoat normal map to scale"
            )
        var coat_mapped = (
            clearcoat_map != NO_TEXTURE
            or clearcoat_roughness_map != NO_TEXTURE
            or clearcoat_normal_map != NO_TEXTURE
        )
        if clearcoat == 0 and coat_mapped:
            raise Error("A clearcoat map needs a clearcoat to multiply")
        var specular_mapped = (
            specular_intensity_map != NO_TEXTURE
            or specular_color_map != NO_TEXTURE
        )
        if kind != PHYSICAL and specular_mapped:
            raise Error(
                "Only a physical material has a specular intensity map or a"
                " specular color map: give it kind=PHYSICAL, or build it"
                " with physical_material"
            )
        self.specular_intensity_map = specular_intensity_map
        self.specular_color_map = specular_color_map
        self.clearcoat_map = clearcoat_map
        self.clearcoat_roughness_map = clearcoat_roughness_map
        self.clearcoat_normal_map = clearcoat_normal_map
        self.clearcoat_normal_scale = clearcoat_normal_scale
        # The rough diffuse lobe and the lobe back toward the light, which
        # only the physical shader has.
        require_unit_finite(
            Float64(diffuse_roughness),
            "A diffuse roughness must be between zero and one",
        )
        require_unit_finite(
            Float64(retroreflectivity),
            "A retroreflectivity must be between zero and one",
        )
        if diffuse_roughness_map.value < NO_TEXTURE.value:
            raise Error(
                "A material's diffuse roughness map id cannot be negative"
            )
        if diffuse_roughness_map != NO_TEXTURE and diffuse_roughness == 0:
            raise Error(
                "A diffuse roughness map needs a diffuse roughness to multiply"
            )
        if kind != PHYSICAL and max(diffuse_roughness, retroreflectivity) > 0:
            raise Error(
                "Only a physical material has a diffuse roughness or a"
                " retroreflectivity: give it kind=PHYSICAL, or build it with"
                " physical_material"
            )
        self.diffuse_roughness = diffuse_roughness
        self.diffuse_roughness_map = diffuse_roughness_map
        self.retroreflectivity = retroreflectivity
        # A node graph replaces parts of a surface's shading, so a kind that
        # shows data or a shadow has nothing for it to replace. A wireframe
        # is drawn as lines, which run no graph.
        require_valid(
            nodes.is_valid(), "A material's node program id cannot be negative"
        )
        if nodes != NO_NODES and not kind.takes_nodes():
            raise Error(
                "A data or shadow material runs no node graph: it"
                " shows data or a shadow, not a surface's color"
            )
        if nodes != NO_NODES and wireframe:
            raise Error(
                "A wireframe material runs no node graph: a line has no"
                " surface for one to shade"
            )
        self.nodes = nodes
        # The environment's turn and the refraction, refused where nothing
        # reads them, as the env map is.
        check_rotation(env_map_rotation, "An env map rotation")
        if not kind.reflects() and is_turned(env_map_rotation):
            raise Error(
                "Only a material that reflects an environment turns one:"
                " basic, lambert, phong, standard or physical"
            )
        require_non_negative_finite(
            Float64(refraction_ratio), "A refraction ratio cannot be negative"
        )
        var bends = kind.reflects() and not kind.is_physical()
        if not bends and refraction_ratio != DEFAULT_REFRACTION_RATIO:
            raise Error(
                "Only a basic, lambert or phong material refracts its"
                " environment: a physical surface reflects it by roughness"
            )
        require_valid(
            normal_map_type.is_valid(),
            (
                "A normal map type must be TANGENT_SPACE_NORMAL_MAP or"
                " OBJECT_SPACE_NORMAL_MAP"
            ),
        )
        if (
            normal_map_type == OBJECT_SPACE_NORMAL_MAP
            and normal_map == NO_TEXTURE
        ):
            raise Error("An object-space normal map type needs a normal map")
        self.env_map_rotation = env_map_rotation
        self.refraction_ratio = refraction_ratio
        self.normal_map_type = normal_map_type
        self.scattering = NO_SCATTERING
        self.steps = DEFAULT_STEPS
        self.volume_scene_depth = False
        self._clip_planes = SIMD[DType.float32, 4 * MAX_CLIPPING_PLANES](0)
        self.clip_plane_count = 0
        self.clip_intersection = False
        self.clip_shadows = False
        self.depth_test = True
        self.depth_write = True
        self.depth_func = LESS_EQUAL_DEPTH
        self.color_write = True
        self.polygon_offset = False
        self.polygon_offset_factor = 0
        self.polygon_offset_units = 0
        self.stencil_write = False
        self.stencil_write_mask = STENCIL_MAX
        self.stencil_func = ALWAYS_STENCIL_FUNC
        self.stencil_ref = 0
        self.stencil_func_mask = STENCIL_MAX
        self.stencil_fail = KEEP_STENCIL_OP
        self.stencil_z_fail = KEEP_STENCIL_OP
        self.stencil_z_pass = KEEP_STENCIL_OP
        # The normal and bump maps, refused where no normal is read: a
        # basic or depth shader consults none. A wireframe is `BASIC`, so
        # the same rule refuses a map on one, and the line pass never
        # sees a normal to perturb.
        if normal_map.value < 0 and normal_map != NO_TEXTURE:
            raise Error("A material's normal map id cannot be negative")
        if bump_map.value < 0 and bump_map != NO_TEXTURE:
            raise Error("A material's bump map id cannot be negative")
        require_finite_group(
            normal_scale.is_finite(),
            "A normal scale must be finite",
        )
        require_finite(Float64(bump_scale), "A bump scale must be finite")
        if normal_map != NO_TEXTURE and bump_map != NO_TEXTURE:
            raise Error(
                "A material names a normal map or a bump map, not both:"
                " three.js reads the normal map and ignores the bump map"
            )
        if not kind.has_normal_map() and (
            normal_map != NO_TEXTURE or bump_map != NO_TEXTURE
        ):
            raise Error(
                "Only a lit or matcap material has a normal map, and a"
                " Gouraud one has none: no other shader reads a normal in the"
                " frame a map perturbs"
            )
        if normal_map == NO_TEXTURE and (
            normal_scale.x != 1 or normal_scale.y != 1
        ):
            raise Error("A normal scale needs a normal map to scale")
        if bump_map == NO_TEXTURE and bump_scale != 1:
            raise Error("A bump scale needs a bump map to scale")
        self.normal_map = normal_map
        self.normal_scale = normal_scale
        self.bump_map = bump_map
        self.bump_scale = bump_scale
        # The two baked maps, refused where no indirect diffuse term is
        # read: three.js's matcap, normal, depth and shadow shaders have no
        # `aomap_fragment` and no light map, and a wireframe is drawn by
        # the line pass, which reads neither.
        if ao_map.value < 0 and ao_map != NO_TEXTURE:
            raise Error("A material's ao map id cannot be negative")
        if light_map.value < 0 and light_map != NO_TEXTURE:
            raise Error("A material's light map id cannot be negative")
        require_non_negative_finite(
            Float64(ao_map_intensity), "An ao map intensity cannot be negative"
        )
        require_non_negative_finite(
            Float64(light_map_intensity),
            "A light map intensity cannot be negative",
        )
        if ao_map == NO_TEXTURE and ao_map_intensity != 1:
            raise Error("An ao map intensity needs an ao map to scale")
        if light_map == NO_TEXTURE and light_map_intensity != 1:
            raise Error("A light map intensity needs a light map to scale")
        var baked = ao_map != NO_TEXTURE or light_map != NO_TEXTURE
        if baked and not kind.has_indirect():
            raise Error(
                "Only a basic or lit material has an ao map or a light map:"
                " no other shader has an indirect term for either to reach"
            )
        if baked and wireframe:
            raise Error(
                "A wireframe material has no ao map or light map: a line"
                " has no surface coordinates to sample one with"
            )
        self.ao_map = ao_map
        self.ao_map_intensity = ao_map_intensity
        self.light_map = light_map
        self.lights = ALL_LIGHTS
        self.light_map_intensity = light_map_intensity
        # The specular map, read by the three kinds three.js gives one:
        # the phong highlight and the reflection of a basic, lambert or
        # phong surface. A wireframe is `BASIC`, so it is refused apart.
        if specular_map.value < 0 and specular_map != NO_TEXTURE:
            raise Error("A material's specular map id cannot be negative")
        if specular_map != NO_TEXTURE and not kind.has_specular_map():
            raise Error(
                "Only a basic, lambert or phong material has a specular"
                " map: no other shader reads one"
            )
        if specular_map != NO_TEXTURE and wireframe:
            raise Error(
                "A wireframe material has no specular map: a line has no"
                " surface coordinates to sample one with"
            )
        self.specular_map = specular_map
        # Flat shading replaces the normal, so a kind that reads none has
        # nothing for it to replace. A wireframe is `BASIC`, so the same
        # rule refuses it on one, which has no face to take a normal from.
        if flat_shading and not (kind.has_normal() or kind == NORMALS):
            raise Error(
                "Only a lit, matcap or normal material is flat shaded: no"
                " other shader reads a normal"
            )
        self.flat_shading = flat_shading
        self.displacement_map = NO_TEXTURE
        self.displacement_scale = DEFAULT_DISPLACEMENT_SCALE
        self.displacement_bias = NO_DISPLACEMENT_BIAS
        # Spelled as a Bool rather than testing the Optional directly, because
        # the coverage instrumenter wraps every condition in a probe that
        # takes a Bool, and an Optional does not convert to one implicitly.
        var stated = Bool(blending)
        if stated:
            var chosen = blending.value()
            require_valid(
                chosen.is_valid(),
                (
                    "A material's blending must be OPAQUE, one of the four"
                    " named modes, or a custom one"
                ),
            )
            self.blending = chosen
        elif transparent or kind == SHADOW:
            # A shadow material is transparent wherever no shadow falls,
            # which is what it is for: three.js's is built `transparent`.
            self.blending = BLEND
        else:
            self.blending = OPAQUE
        if kind == SHADOW:
            if self.blending != BLEND:
                raise Error(
                    "A shadow material blends: it is transparent wherever"
                    " no shadow falls, and an opaque one would hide the"
                    " floor it catches a shadow on"
                )
            # The earlier wireframe guard already requires kind == BASIC.
            # This SHADOW branch therefore cannot receive wireframe=True.
            if map != NO_TEXTURE or alpha_map != NO_TEXTURE or vertex_colors:
                raise Error(
                    "A shadow material shows its shadow and nothing else: no"
                    " map, no alpha map, no vertex colors and no wireframe"
                )
        # A surface that shows data cannot be mixed into one that shows
        # light: the pixel would hold part of each and resolve as neither.
        # Asked of the *resolved* policy, so an opacity below one is
        # refused along with a policy stated outright -- see
        # `render.target`. A map's own alpha is another matter: an opaque
        # write keeps it, and the bytes come back exact.
        require_unmixed_data(kind.is_data(), self.blending.mixes())
        self.depth_packing = depth_packing
        self.reference_position = reference_position
        self.near_distance = near_distance
        self.far_distance = far_distance
        # Spelled as a Bool for the probe, as `blending` is above.
        var fog_stated = Bool(fog)
        if fog_stated:
            self.fog = fog.value()
        else:
            self.fog = not kind.is_data()
        self.visible = True
        self.allow_override = True
        self.shadow_side = None
        self.dithering = False
        self.tone_mapped = True
        self.alpha_hash = False
        self.alpha_to_coverage = False
        # three.js's `VolumeNodeMaterial` sets it: a ray's light is already
        # multiplied by what the volume covers.
        self.premultiplied_alpha = kind == VOLUME
        self.blend_color = Color(0, 0, 0)
        self.blend_alpha = 0
        self.check_data()

    def check_data(self) raises:
        """Refuse a depth packing, a distance range or a fog switch that
        this material's kind cannot use.

        The constructor asks this, and so does the renderer when it reads
        the three: the fields are open, and can be set after the material
        is built, as three.js sets them.

        Raises:
            Error: If `depth_packing` is none of the four, or is not
                `BASIC_DEPTH_PACKING` on a kind that is not `DEPTH` or
                beside an opacity below one, which three.js's packed depth
                does not read. If `reference_position`, `near_distance` or
                `far_distance` is not the default on a kind that is not
                `DISTANCE`, or a `DISTANCE` material has an opacity below
                one, which its shader does not read, or a range that
                `check_distance_range` refuses. If `fog` is on on a data
                kind, whose shaders read no fog.
        """
        require_valid(
            self.depth_packing.is_valid(),
            (
                "A material's depth packing must be BASIC_DEPTH_PACKING,"
                " RGBA_DEPTH_PACKING, RGB_DEPTH_PACKING or RG_DEPTH_PACKING"
            ),
        )
        var packed = self.depth_packing != BASIC_DEPTH_PACKING
        if packed and self.kind != DEPTH:
            raise Error(
                "Only a depth material packs its depth: give it kind=DEPTH,"
                " or build it with depth_material"
            )
        if packed and self.opacity < 1:
            raise Error(
                "A packed depth has no opacity: every channel holds the"
                " depth, so only BASIC_DEPTH_PACKING reads one"
            )
        var near = self.near_distance.to(METER)
        var far = self.far_distance.to(METER)
        var ranged = (
            self.reference_position != Vector3(0, 0, 0)
            or self.near_distance != DEFAULT_NEAR_DISTANCE
            or self.far_distance != DEFAULT_FAR_DISTANCE
        )
        if ranged and self.kind != DISTANCE:
            raise Error(
                "Only a distance material measures from a reference point:"
                " give it kind=DISTANCE, or build it with distance_material"
            )
        if self.kind == DISTANCE:
            if self.opacity < 1:
                raise Error(
                    "A distance material has no opacity: every channel"
                    " holds the distance"
                )
            check_distance_range(self.reference_position, near, far)
        if self.fog and self.kind.is_data():
            raise Error(
                "A normal, depth or distance material is never fogged: it"
                " shows data, not light, so its fog must be off"
            )

    def is_lit(self) -> Bool:
        """Return True if the scene's lights reach this surface."""
        return self.kind.is_lit()

    def has_highlight(self) -> Bool:
        """Return True if this surface reflects a highlight at all, which is
        to say whether it is a `PHONG` material.

        Not "whether `specular` is set". A black specular is a base
        reflectance of zero, not a term switched off: three.js's Fresnel
        factor still rises toward one at a grazing angle, so such a surface
        catches a dim rim where a `LAMBERT` one catches nothing. Reporting
        that as "no highlight" would be a promise the shader does not keep.

        `specular` and `shininess` say how strong and how tight the
        highlight is. Nothing here switches it off; use `LAMBERT` for a
        surface that reflects none.
        """
        return self.kind == PHONG

    def specular_light(self) -> FloatColor:
        """Return how much light this surface sends toward the camera,
        linear, as `emissive_light` returns what it gives off.

        The authored color decoded from sRGB. Alpha is not light and is
        left at one: the highlight never touches a fragment's alpha.
        """
        var sheen = FloatColor(srgb=self.specular)
        return FloatColor(sheen.r, sheen.g, sheen.b, 1.0)

    def is_data(self) -> Bool:
        """Return True if this surface shows data rather than light: a
        `NORMALS` or `DEPTH` material. See `MaterialKind.is_data`."""
        return self.kind.is_data()

    def has_matcap(self) -> Bool:
        """Return True if this material names an image of its own.

        A `MATCAP` material with none is not unlookupable. It falls back
        to three.js's gray gradient instead; see
        `render.rasterizer.matcap_fallback`.
        """
        return self.matcap != NO_TEXTURE

    def has_gradient_map(self) -> Bool:
        """Return True if this material names a ramp of its own.

        A `TOON` material with no ramp is not unramped. It steps through
        three.js's two-tone fallback instead; see `lights.lighting.toon_step`.
        """
        return self.gradient_map != NO_TEXTURE

    def has_alpha_map(self) -> Bool:
        """Return True if this material names a texture that thins it."""
        return self.alpha_map != NO_TEXTURE

    def has_env_map(self) -> Bool:
        """Return True if this material reflects an environment: a cube
        texture of its own, or the scene's.

        The scene's environment counts, though the scene may name none:
        the renderer settles that when it prepares the frame, and a
        material that asked for the scene's environment in a scene without
        one reflects nothing, as three.js's does.
        """
        return self.env_map != NO_CUBE_TEXTURE

    def is_alpha_tested(self) -> Bool:
        """Return True if a fragment of this surface can be thrown away for
        being too transparent, three.js's `alphaTest` above zero."""
        return self.alpha_test > 0

    def is_physical(self) -> Bool:
        """Return True if this surface is shaded by a metalness and a
        roughness: a `STANDARD` or `PHYSICAL` material. See
        `MaterialKind.is_physical`."""
        return self.kind.is_physical()

    def has_normal_map(self) -> Bool:
        """Return True if this material names a texture of normals."""
        return self.normal_map != NO_TEXTURE

    def has_bump_map(self) -> Bool:
        """Return True if this material names a texture of heights."""
        return self.bump_map != NO_TEXTURE

    def has_ao_map(self) -> Bool:
        """Return True if this material names an ambient occlusion map."""
        return self.ao_map != NO_TEXTURE

    def has_light_map(self) -> Bool:
        """Return True if this material names a light map."""
        return self.light_map != NO_TEXTURE

    def has_baked_map(self) -> Bool:
        """Return True if this material names an ambient occlusion map or a
        light map: the two maps that act on the indirect light."""
        return self.ao_map != NO_TEXTURE or self.light_map != NO_TEXTURE

    def has_displacement_map(self) -> Bool:
        """Return True if this material names a texture that moves its
        vertices."""
        return self.displacement_map != NO_TEXTURE

    def set_displacement(
        mut self,
        map: TextureId,
        scale: Length = DEFAULT_DISPLACEMENT_SCALE,
        bias: Length = NO_DISPLACEMENT_BIAS,
    ) raises:
        """Give the material a displacement map, three.js's
        `displacementMap`, `displacementScale` and `displacementBias`.

        Each vertex moves along its normal by the map's red channel at the
        vertex's texture coordinate, times `scale`, plus `bias`. The
        material is left as it was if the three are refused.

        Args:
            map: Id of a texture whose red channel is a height, or
                `NO_TEXTURE` to clear it. Data: `LINEAR`, `IGNORED`.
            scale: How far a red of one moves a vertex. One meter by
                default, as in three.js.
            bias: How far every vertex moves besides. Zero by default.

        Raises:
            Error: For anything `check_displacement` raises for.
        """
        var trial = self
        trial.displacement_map = map
        trial.displacement_scale = scale
        trial.displacement_bias = bias
        trial.check_displacement()
        self.displacement_map = map
        self.displacement_scale = scale
        self.displacement_bias = bias

    def check_displacement(self) raises:
        """Refuse a displacement this material cannot carry.

        The fields are open, so they are checked here, where the renderer
        and the raycaster read them.

        Raises:
            Error: If the map id is a negative other than `NO_TEXTURE`, the
                scale or the bias is not finite, a scale that is not one
                meter or a bias that is not zero is given with no map, or
                a map is given on a kind that has none (see
                `MaterialKind.displaces`).
        """
        var map = self.displacement_map
        if map.value < 0 and map != NO_TEXTURE:
            raise Error("A material's displacement map id cannot be negative")
        var scale = self.displacement_scale.to(METER)
        var bias = self.displacement_bias.to(METER)
        if not isfinite(scale) or not isfinite(bias):
            raise Error("A displacement scale and bias must be finite")
        if map == NO_TEXTURE and (scale != 1 or bias != 0):
            raise Error(
                "A displacement scale or bias needs a displacement map to"
                " move by"
            )
        if map != NO_TEXTURE and not self.kind.displaces():
            raise Error(
                "A basic or shadow material has no displacement map, as in"
                " three.js; a wireframe is basic"
            )

    def has_clearcoat(self) -> Bool:
        """Return True if a clear coat lies over this surface at all."""
        return self.clearcoat > 0

    def transmits(self) -> Bool:
        """Return True if this surface shows the scene behind it through
        itself: a transmission above zero, three.js's test for putting an
        object on its `transmissive` list."""
        return self.transmission > 0

    def base_reflectance(self) -> FloatColor:
        """Return how much of the light arriving head on this surface
        reflects, per channel, linear: the `f0` of three.js's `F_Schlick`.

        A `PHONG` material's is its `specular`, decoded. A `STANDARD`
        material's is three.js's `vec3(0.04)`, a dielectric's. A
        `PHYSICAL` material's is worked out from its index of refraction,
        `((ior - 1) / (ior + 1))^2`, tinted by its specular color, capped
        at one per channel and scaled by its specular intensity, exactly
        as `lights_physical_fragment` works it out before the metalness
        mixes the base color in. Every other kind reflects nothing.

        Alpha is not light and is left at one.
        """
        if self.kind == PHONG:
            return self.specular_light()
        if self.kind == STANDARD:
            return FloatColor(
                DIELECTRIC_REFLECTANCE,
                DIELECTRIC_REFLECTANCE,
                DIELECTRIC_REFLECTANCE,
                1.0,
            )
        if self.kind == PHYSICAL:
            var tint = FloatColor(srgb=self.specular_color)
            var head_on = specular_reflectance(
                self.ior,
                Vector3(tint.r, tint.g, tint.b),
                self.specular_intensity,
                Vector3(1, 1, 1),
            )
            return FloatColor(head_on.x, head_on.y, head_on.z, 1.0)
        return FloatColor(0.0, 0.0, 0.0, 1.0)

    def is_textured(self) -> Bool:
        """Return True if this material names a texture."""
        return self.map != NO_TEXTURE

    def is_dashed(self) -> Bool:
        """Return True if a line drawn with this material has gaps in it.

        A gap of zero is a solid line whatever the dash size says, as in
        three.js, where a distance folded into a period of the dash alone
        never passes the dash's end.
        """
        return self.gap_size > NO_DASH

    def set_scattering(mut self, scattering: Scattering) raises:
        """Let light through the surface from behind, three.js's
        `SubsurfaceScatteringShader`, or turn it off with `NO_SCATTERING`.

        Args:
            scattering: The thickness and how the light goes through.

        Raises:
            Error: If it is refused by `Scattering.check`, or it names a
                map and the material is not `PHONG`: three.js builds it on
                `MeshPhongMaterial`'s shader.
        """
        scattering.check()
        if scattering.is_on() and self.kind != PHONG:
            raise Error(
                "Only a PHONG material scatters light through it: three.js"
                " builds SubsurfaceScatteringShader on the phong shader"
            )
        self.scattering = scattering

    def set_volume_scene_depth(mut self, enabled: Bool) raises:
        """Set whether this volume reads the captured opaque-scene depth.

        Args:
            enabled: True to end each ray at the opaque scene.

        Raises:
            Error: If this material is not VOLUME.
        """
        if self.kind != VOLUME:
            raise Error("Only a VOLUME material reads volume scene depth")
        self.volume_scene_depth = enabled

    def set_steps(mut self, steps: Int) raises:
        """Set how many steps a `VOLUME` surface's ray takes, three.js's
        `VolumeNodeMaterial.steps`.

        Args:
            steps: The number of steps, from one.

        Raises:
            Error: If the material is not `VOLUME`, or `steps` is below one
                or above 4096; see `check_steps`.
        """
        if self.kind != VOLUME:
            raise Error(
                "Only a VOLUME material marches a ray: three.js's steps are"
                " VolumeNodeMaterial's"
            )
        check_steps(steps)
        self.steps = steps

    def set_clipping_planes(
        mut self,
        planes: List[Plane],
        intersection: Bool = False,
        shadows: Bool = False,
    ) raises:
        """Give the material its own clipping planes, three.js's
        `clippingPlanes`, `clipIntersection` and `clipShadows`.

        A point behind a plane is cut away, in world space. The renderer
        reads these only when its `local_clipping_enabled` is set, as
        three.js reads them only under `localClippingEnabled`.

        Args:
            planes: The planes, facing the kept side. None clears them.
            intersection: True to cut away only what is behind every
                plane; False, the default, to cut what is behind any one.
            shadows: True to cut the material's shadow as well.

        Raises:
            Error: If there are more than `MAX_CLIPPING_PLANES`.
        """
        if len(planes) > MAX_CLIPPING_PLANES:
            raise Error(
                "A material holds at most ",
                MAX_CLIPPING_PLANES,
                " clipping planes, got ",
                len(planes),
            )
        self._clip_planes = SIMD[DType.float32, 4 * MAX_CLIPPING_PLANES](0)
        for index in range(len(planes)):
            ref plane = planes[index]
            self._clip_planes[index * 4] = plane.normal.x
            self._clip_planes[index * 4 + 1] = plane.normal.y
            self._clip_planes[index * 4 + 2] = plane.normal.z
            self._clip_planes[index * 4 + 3] = plane.constant
        self.clip_plane_count = len(planes)
        self.clip_intersection = intersection
        self.clip_shadows = shadows

    def raster_state(self) raises -> RasterState:
        """Return the material's depth, color and stencil state, checked,
        with its fragment flags and its blend constant.

        What `Renderer.prepare` reads and every corner carries. The fields
        are open, so they are checked here, where the renderer reads them.

        Returns:
            The state.

        Raises:
            Error: If the depth function, the stencil function or a stencil
                operation is none of the eight, the stencil reference or a
                mask is outside 0 to 255, or `blend_alpha` is not from zero
                to one.
        """
        var constant = FloatColor(srgb=self.blend_color)
        var state = RasterState(
            self.depth_test,
            self.depth_write,
            self.depth_func,
            self.color_write,
            self.stencil_write,
            self.stencil_func,
            self.stencil_ref,
            self.stencil_func_mask,
            self.stencil_write_mask,
            self.stencil_fail,
            self.stencil_z_fail,
            self.stencil_z_pass,
            dithering=self.dithering,
            tone_mapped=self.tone_mapped,
            alpha_hash=self.alpha_hash,
            alpha_to_coverage=self.alpha_to_coverage,
            premultiplied_alpha=self.premultiplied_alpha,
            blend_red=constant.r,
            blend_green=constant.g,
            blend_blue=constant.b,
            blend_alpha=self.blend_alpha,
        )
        state.check()
        return state

    def shadow_face(self) raises -> Side:
        """Return which faces a shadow map draws of this material.

        Returns:
            `shadow_side` when it is set, and `side` when it is not.

        Raises:
            Error: If `shadow_side` is set to a side that is none of the
                three.
        """
        var stated = Bool(self.shadow_side)
        if not stated:
            return self.side
        var face = self.shadow_side.value()
        require_valid(
            face.is_valid(),
            "A shadow side must be FRONT_SIDE, BACK_SIDE or DOUBLE_SIDE",
        )
        return face

    def depth_offset(self) raises -> PolygonOffset:
        """Return how far the material's filled triangles are pushed back.

        Returns:
            The factor and the units when `polygon_offset` is on, and
            `NO_OFFSET` when it is off, as three.js reads the two only
            under `polygonOffset`.

        Raises:
            Error: If `polygon_offset` is on and the factor or the units
                are not finite.
        """
        if not self.polygon_offset:
            return NO_OFFSET
        var offset = PolygonOffset(
            self.polygon_offset_factor, self.polygon_offset_units
        )
        require_valid(
            offset.is_valid(),
            "A polygon offset factor and units must be finite",
        )
        return offset

    def clipping_planes(self) raises -> List[Plane]:
        """Return the material's clipping planes.

        Returns:
            The planes `set_clipping_planes` was given, in order.

        Raises:
            Error: If the plane count is below zero or above eight.
        """
        if self.clip_plane_count < 0:
            raise Error("A clipping plane count must be zero or more")
        if self.clip_plane_count > MAX_CLIPPING_PLANES:
            raise Error(
                "A clipping plane count is larger than this port stores"
            )
        var planes = List[Plane]()
        for index in range(self.clip_plane_count):
            planes.append(
                Plane(
                    Vector3(
                        self._clip_planes[index * 4],
                        self._clip_planes[index * 4 + 1],
                        self._clip_planes[index * 4 + 2],
                    ),
                    self._clip_planes[index * 4 + 3],
                )
            )
        return planes^

    def is_transparent(self) -> Bool:
        """Return True if this surface is composited over what is behind it.

        The single answer: the resolved `blending`, which follows
        `transparent` unless a policy was stated. Everything that needs to
        know — the mesh sorter, both rasterizers — asks this rather than
        inspecting a color.
        """
        return self.blending.mixes()

    def is_emissive(self) -> Bool:
        """Return True if this surface gives off light of its own.

        A map alone does not count: it multiplies the emissive color, and
        black times anything is black, as in three.js.
        """
        return _gives_off_light(self.emissive, self.emissive_intensity)

    def emissive_light(self) -> FloatColor:
        """Return the light this surface gives off, linear, before its map.

        The authored color decoded from sRGB, as `Lighting.shade` decodes a
        base color, then scaled by the intensity. Alpha is not light and is
        left at one: the term never touches a fragment's alpha.
        """
        var glow = FloatColor(srgb=self.emissive)
        return FloatColor(
            glow.r * self.emissive_intensity,
            glow.g * self.emissive_intensity,
            glow.b * self.emissive_intensity,
            1.0,
        )


def phong_material(
    color: Color,
    map: TextureId = NO_TEXTURE,
    specular: Color = Color(17, 17, 17),
    shininess: Float32 = 30.0,
    side: Side = FRONT_SIDE,
    opacity: Float32 = 1.0,
    blending: Optional[Blending] = None,
    transparent: Bool = False,
) raises -> Material:
    """Return a lit material with a highlight, three.js's
    `MeshPhongMaterial` at three.js's defaults.

    The defaults are three.js's own: a specular of `0x111111` and a
    shininess of thirty. `Material(color, kind=PHONG)` is the same surface
    with a base reflectance of zero, because this project's defaults are
    neutral and three.js's are not. That is not a Lambert surface: the
    Fresnel term still catches a dim rim at a grazing angle. See
    `has_highlight`.

    three.js's `specularMap` varies the highlight per texel. Pass it to
    `Material` as `specular_map`.

    Args:
        color: The base color, as authored in sRGB.
        map: Id of the texture that multiplies the color, or `NO_TEXTURE`.
            It does not tint the highlight.
        specular: How much light the surface sends toward the camera.
        shininess: How tight the highlight is.
        side: `FRONT_SIDE`, `BACK_SIDE` or `DOUBLE_SIDE`.
        opacity: One for an opaque surface, less to see through it.
        blending: `OPAQUE` or `BLEND`, or unset to follow `transparent`.
        transparent: Whether the surface blends over what is behind it.

    Returns:
        The material, of kind `PHONG`.

    Raises:
        Error: If `map` is a negative other than `NO_TEXTURE`, `opacity` is
            outside zero to one, `shininess` is negative or not finite, or
            `side` or `blending` holds a value that is none of its named
            constants.
    """
    return Material(
        color,
        map=map,
        side=side,
        opacity=opacity,
        blending=blending,
        transparent=transparent,
        kind=PHONG,
        specular=specular,
        shininess=shininess,
    )


def standard_material(
    color: Color,
    map: TextureId = NO_TEXTURE,
    roughness: Float32 = 1.0,
    metalness: Float32 = 0.0,
    side: Side = FRONT_SIDE,
    opacity: Float32 = 1.0,
    blending: Optional[Blending] = None,
    transparent: Bool = False,
    env_map: CubeTextureId = NO_CUBE_TEXTURE,
    env_map_intensity: Float32 = 1.0,
    roughness_map: TextureId = NO_TEXTURE,
    metalness_map: TextureId = NO_TEXTURE,
    normal_map: TextureId = NO_TEXTURE,
    normal_scale: Vector2 = UNIT_NORMAL_SCALE,
    bump_map: TextureId = NO_TEXTURE,
    bump_scale: Float32 = 1.0,
    emissive: Color = Color(0, 0, 0),
    emissive_intensity: Float32 = 1.0,
    emissive_map: TextureId = NO_TEXTURE,
    ao_map: TextureId = NO_TEXTURE,
    ao_map_intensity: Float32 = 1.0,
    light_map: TextureId = NO_TEXTURE,
    light_map_intensity: Float32 = 1.0,
) raises -> Material:
    """Return a physically shaded material, three.js's
    `MeshStandardMaterial` at three.js's defaults.

    A metalness of zero and a roughness of one: a chalky dielectric, which
    reflects four percent of the light arriving head on. Its diffuse term
    is Lambert's, its lobe is GGX with Smith's correlated visibility, and
    an environment reflects through the split sum with multiple scattering,
    all as three.js shades them. See `lights.lighting.ggx`.

    Args:
        color: The base color, as authored in sRGB.
        map: Id of the texture that multiplies the color, or `NO_TEXTURE`.
        roughness: How rough the surface is, from zero to one.
        metalness: How much of a metal it is, from zero to one.
        side: `FRONT_SIDE`, `BACK_SIDE` or `DOUBLE_SIDE`.
        opacity: One for an opaque surface, less to see through it.
        blending: `OPAQUE` or `BLEND`, or unset to follow `transparent`.
        transparent: Whether the surface blends over what is behind it.
        env_map: Id of the cube texture the surface reflects, or
            `NO_CUBE_TEXTURE`, or `SCENE_ENVIRONMENT`.
        env_map_intensity: What the environment is multiplied by.
        roughness_map: Id of a texture whose green channel multiplies the
            roughness, or `NO_TEXTURE`.
        metalness_map: Id of a texture whose blue channel multiplies the
            metalness, or `NO_TEXTURE`.
        normal_map: Id of a texture of tangent-space normals, or
            `NO_TEXTURE`.
        normal_scale: What the normal map's x and y are scaled by.
        bump_map: Id of a texture whose red channel is a height, or
            `NO_TEXTURE`.
        bump_scale: What that height is scaled by.
        emissive: Light the surface gives off, as authored in sRGB.
        emissive_intensity: What `emissive` is scaled by.
        emissive_map: Id of a texture that multiplies the emissive, or
            `NO_TEXTURE`.
        ao_map: Id of a texture whose red channel dims the indirect light,
            or `NO_TEXTURE`.
        ao_map_intensity: How strongly the ao map dims.
        light_map: Id of a texture of baked light, or `NO_TEXTURE`.
        light_map_intensity: What the light map is scaled by.

    Returns:
        The material, of kind `STANDARD`.

    Raises:
        Error: If any argument holds a value `Material` refuses; see there.
    """
    return Material(
        color,
        map=map,
        side=side,
        opacity=opacity,
        blending=blending,
        transparent=transparent,
        kind=STANDARD,
        emissive=emissive,
        emissive_intensity=emissive_intensity,
        emissive_map=emissive_map,
        env_map=env_map,
        roughness=roughness,
        metalness=metalness,
        roughness_map=roughness_map,
        metalness_map=metalness_map,
        env_map_intensity=env_map_intensity,
        normal_map=normal_map,
        normal_scale=normal_scale,
        bump_map=bump_map,
        bump_scale=bump_scale,
        ao_map=ao_map,
        ao_map_intensity=ao_map_intensity,
        light_map=light_map,
        light_map_intensity=light_map_intensity,
    )


def physical_material(
    color: Color,
    map: TextureId = NO_TEXTURE,
    roughness: Float32 = 1.0,
    metalness: Float32 = 0.0,
    ior: Float32 = DEFAULT_IOR,
    specular_color: Color = _WHITE,
    specular_intensity: Float32 = 1.0,
    clearcoat: Float32 = 0.0,
    clearcoat_roughness: Float32 = 0.0,
    side: Side = FRONT_SIDE,
    opacity: Float32 = 1.0,
    blending: Optional[Blending] = None,
    transparent: Bool = False,
    env_map: CubeTextureId = NO_CUBE_TEXTURE,
    env_map_intensity: Float32 = 1.0,
    roughness_map: TextureId = NO_TEXTURE,
    metalness_map: TextureId = NO_TEXTURE,
    normal_map: TextureId = NO_TEXTURE,
    normal_scale: Vector2 = UNIT_NORMAL_SCALE,
    bump_map: TextureId = NO_TEXTURE,
    bump_scale: Float32 = 1.0,
    emissive: Color = Color(0, 0, 0),
    emissive_intensity: Float32 = 1.0,
    emissive_map: TextureId = NO_TEXTURE,
    ao_map: TextureId = NO_TEXTURE,
    ao_map_intensity: Float32 = 1.0,
    light_map: TextureId = NO_TEXTURE,
    light_map_intensity: Float32 = 1.0,
    transmission: Float32 = 0.0,
    transmission_map: TextureId = NO_TEXTURE,
    thickness: Length = NO_THICKNESS,
    thickness_map: TextureId = NO_TEXTURE,
    attenuation_color: Color = _WHITE,
    attenuation_distance: Length = NO_ATTENUATION,
    dispersion: Float32 = 0.0,
    sheen: Float32 = 0.0,
    sheen_color: Color = Color(0, 0, 0),
    sheen_color_map: TextureId = NO_TEXTURE,
    sheen_roughness: Float32 = 1.0,
    sheen_roughness_map: TextureId = NO_TEXTURE,
    iridescence: Float32 = 0.0,
    iridescence_ior: Float32 = DEFAULT_IRIDESCENCE_IOR,
    iridescence_thickness_minimum: Length = DEFAULT_THICKNESS_MINIMUM,
    iridescence_thickness_maximum: Length = DEFAULT_THICKNESS_MAXIMUM,
    iridescence_map: TextureId = NO_TEXTURE,
    iridescence_thickness_map: TextureId = NO_TEXTURE,
    anisotropy: Float32 = 0.0,
    anisotropy_rotation: Angle = NO_ROTATION,
    anisotropy_map: TextureId = NO_TEXTURE,
    specular_intensity_map: TextureId = NO_TEXTURE,
    specular_color_map: TextureId = NO_TEXTURE,
    clearcoat_map: TextureId = NO_TEXTURE,
    clearcoat_roughness_map: TextureId = NO_TEXTURE,
    clearcoat_normal_map: TextureId = NO_TEXTURE,
    clearcoat_normal_scale: Vector2 = UNIT_NORMAL_SCALE,
    diffuse_roughness: Float32 = 0.0,
    diffuse_roughness_map: TextureId = NO_TEXTURE,
    retroreflectivity: Float32 = 0.0,
) raises -> Material:
    """Return a physically shaded material with an index of refraction, a
    clear coat, transmission, a sheen, a thin film and a stretched lobe,
    three.js's `MeshPhysicalMaterial` at three.js's defaults.

    `standard_material` with three more knobs. The index of refraction,
    the specular color and the specular intensity together set what the
    surface reflects head on, in place of the standard 0.04; see
    `Material.base_reflectance`. The clear coat is a second, colorless
    GGX lobe over the surface, on the surface's own normal, that dims
    what is under it by its own Fresnel. A transmission above zero shows
    the opaque scene behind the surface through it, refracted, dimmed and
    blurred; see `render.transmission`. The sheen, the film and the
    stretch are `lights.physical_layers`.

    Args:
        color: The base color, as authored in sRGB.
        map: Id of the texture that multiplies the color, or `NO_TEXTURE`.
        roughness: How rough the surface is, from zero to one.
        metalness: How much of a metal it is, from zero to one.
        ior: The index of refraction, from one to 2.333.
        specular_color: What the reflectance head on is tinted by.
        specular_intensity: What it is scaled by, from zero to one.
        clearcoat: How much clear coat there is, from zero to one.
        clearcoat_roughness: How rough the coat is, from zero to one.
        side: `FRONT_SIDE`, `BACK_SIDE` or `DOUBLE_SIDE`.
        opacity: One for an opaque surface, less to see through it.
        blending: `OPAQUE` or `BLEND`, or unset to follow `transparent`.
        transparent: Whether the surface blends over what is behind it.
        env_map: Id of the cube texture the surface reflects, or
            `NO_CUBE_TEXTURE`, or `SCENE_ENVIRONMENT`.
        env_map_intensity: What the environment is multiplied by.
        roughness_map: Id of a texture whose green channel multiplies the
            roughness, or `NO_TEXTURE`.
        metalness_map: Id of a texture whose blue channel multiplies the
            metalness, or `NO_TEXTURE`.
        normal_map: Id of a texture of tangent-space normals, or
            `NO_TEXTURE`.
        normal_scale: What the normal map's x and y are scaled by.
        bump_map: Id of a texture whose red channel is a height, or
            `NO_TEXTURE`.
        bump_scale: What that height is scaled by.
        emissive: Light the surface gives off, as authored in sRGB.
        emissive_intensity: What `emissive` is scaled by.
        emissive_map: Id of a texture that multiplies the emissive, or
            `NO_TEXTURE`.
        ao_map: Id of a texture whose red channel dims the indirect light,
            or `NO_TEXTURE`.
        ao_map_intensity: How strongly the ao map dims.
        light_map: Id of a texture of baked light, or `NO_TEXTURE`.
        light_map_intensity: What the light map is scaled by.
        transmission: How much of the diffuse light is the scene behind,
            from zero to one.
        transmission_map: Id of a texture whose red channel multiplies the
            transmission, or `NO_TEXTURE`.
        thickness: How deep the volume is, in the geometry's own units.
        thickness_map: Id of a texture whose green channel multiplies the
            thickness, or `NO_TEXTURE`.
        attenuation_color: The color white light becomes inside, as
            authored in sRGB.
        attenuation_distance: How far the light travels to become it.
        dispersion: How far the three channels bend apart.
        sheen: How much sheen there is, from zero to one.
        sheen_color: The sheen's color, as authored in sRGB.
        sheen_color_map: Id of a texture whose color multiplies the sheen
            color, or `NO_TEXTURE`.
        sheen_roughness: How rough the sheen is, from zero to one.
        sheen_roughness_map: Id of a texture whose alpha multiplies the
            sheen roughness, or `NO_TEXTURE`.
        iridescence: How much thin film there is, from zero to one.
        iridescence_ior: The film's index of refraction.
        iridescence_thickness_minimum: The film at a thickness texel of
            zero.
        iridescence_thickness_maximum: The film at a texel of one, and
            everywhere without a thickness map.
        iridescence_map: Id of a texture whose red multiplies the
            iridescence, or `NO_TEXTURE`.
        iridescence_thickness_map: Id of a texture whose green mixes the
            thickness range, or `NO_TEXTURE`.
        anisotropy: How far the lobe is stretched, from zero to one.
        anisotropy_rotation: Which way, from the tangent.
        anisotropy_map: Id of a texture that turns and scales the stretch,
            or `NO_TEXTURE`.
        specular_intensity_map: Id of a texture whose alpha multiplies
            the specular intensity, or `NO_TEXTURE`.
        specular_color_map: Id of a texture whose color multiplies the
            specular color, or `NO_TEXTURE`.
        clearcoat_map: Id of a texture whose red multiplies the clear
            coat, or `NO_TEXTURE`.
        clearcoat_roughness_map: Id of a texture whose green multiplies
            the coat's roughness, or `NO_TEXTURE`.
        clearcoat_normal_map: Id of a texture of the coat's own
            tangent-space normals, or `NO_TEXTURE`.
        clearcoat_normal_scale: What that map's x and y are scaled by.
        diffuse_roughness: How rough the diffuse reflection is, from zero
            for Lambert's to one.
        diffuse_roughness_map: Id of a texture whose red multiplies the
            diffuse roughness, or `NO_TEXTURE`.
        retroreflectivity: How much of the highlight goes back toward the
            light, from zero to one.

    Returns:
        The material, of kind `PHYSICAL`.

    Raises:
        Error: If any argument holds a value `Material` refuses; see there.
    """
    return Material(
        color,
        map=map,
        side=side,
        opacity=opacity,
        blending=blending,
        transparent=transparent,
        kind=PHYSICAL,
        emissive=emissive,
        emissive_intensity=emissive_intensity,
        emissive_map=emissive_map,
        env_map=env_map,
        roughness=roughness,
        metalness=metalness,
        roughness_map=roughness_map,
        metalness_map=metalness_map,
        env_map_intensity=env_map_intensity,
        normal_map=normal_map,
        normal_scale=normal_scale,
        bump_map=bump_map,
        bump_scale=bump_scale,
        ior=ior,
        specular_color=specular_color,
        specular_intensity=specular_intensity,
        clearcoat=clearcoat,
        clearcoat_roughness=clearcoat_roughness,
        ao_map=ao_map,
        ao_map_intensity=ao_map_intensity,
        light_map=light_map,
        light_map_intensity=light_map_intensity,
        transmission=transmission,
        transmission_map=transmission_map,
        thickness=thickness,
        thickness_map=thickness_map,
        attenuation_color=attenuation_color,
        attenuation_distance=attenuation_distance,
        dispersion=dispersion,
        sheen=sheen,
        sheen_color=sheen_color,
        sheen_color_map=sheen_color_map,
        sheen_roughness=sheen_roughness,
        sheen_roughness_map=sheen_roughness_map,
        iridescence=iridescence,
        iridescence_ior=iridescence_ior,
        iridescence_thickness_minimum=iridescence_thickness_minimum,
        iridescence_thickness_maximum=iridescence_thickness_maximum,
        iridescence_map=iridescence_map,
        iridescence_thickness_map=iridescence_thickness_map,
        anisotropy=anisotropy,
        anisotropy_rotation=anisotropy_rotation,
        anisotropy_map=anisotropy_map,
        specular_intensity_map=specular_intensity_map,
        specular_color_map=specular_color_map,
        clearcoat_map=clearcoat_map,
        clearcoat_roughness_map=clearcoat_roughness_map,
        clearcoat_normal_map=clearcoat_normal_map,
        clearcoat_normal_scale=clearcoat_normal_scale,
        diffuse_roughness=diffuse_roughness,
        diffuse_roughness_map=diffuse_roughness_map,
        retroreflectivity=retroreflectivity,
    )


def shadow_material(
    color: Color = Color(0, 0, 0),
    opacity: Float32 = 1.0,
    side: Side = FRONT_SIDE,
) raises -> Material:
    """Return a material that shows only the shadows falling on it,
    three.js's `ShadowMaterial` at three.js's defaults.

    The surface is transparent wherever the lights that cast reach it and
    shows `color` wherever they are blocked, by how much: its alpha is
    `opacity` times one minus `Lighting.shadow_mask`, three.js's
    `opacity * (1.0 - getShadowMask())`. Black at an opacity of one is the
    default, as there: a plain shadow on whatever is behind. The mesh must
    receive shadows, as any surface must, for the mask to be read at all.
    See `lights.shadow`.

    Args:
        color: The shadow's color, as authored in sRGB.
        opacity: How dark the fullest shadow is, from zero to one.
        side: `FRONT_SIDE`, `BACK_SIDE` or `DOUBLE_SIDE`.

    Returns:
        The material, of kind `SHADOW`, which blends.

    Raises:
        Error: If `opacity` is outside zero to one or `side` is none of
            the three.
    """
    return Material(color, side=side, opacity=opacity, kind=SHADOW)


def toon_material(
    color: Color,
    map: TextureId = NO_TEXTURE,
    gradient_map: TextureId = NO_TEXTURE,
    side: Side = FRONT_SIDE,
    opacity: Float32 = 1.0,
    blending: Optional[Blending] = None,
    transparent: Bool = False,
) raises -> Material:
    """Return a lit material that steps through a ramp, three.js's
    `MeshToonMaterial`.

    Every light the surface catches is read off the ramp rather than faded
    smoothly, which is what makes the cartoon look. Pass a `gradient_map`
    to say which ramp. With none, three.js's fallback applies: two tones,
    with the edge where the cosine reads 0.7.

    A ramp is a lookup table and not a picture. Only its top row is read,
    nearest and with the ends clamped, so its size decides how many tones
    there are. Build it `LINEAR` and `IGNORED`, as an alpha map is built.

    Args:
        color: The base color, as authored in sRGB.
        map: Id of the texture that multiplies the color, or `NO_TEXTURE`.
        gradient_map: Id of the ramp, or `NO_TEXTURE` for the fallback.
        side: `FRONT_SIDE`, `BACK_SIDE` or `DOUBLE_SIDE`.
        opacity: One for an opaque surface, less to see through it.
        blending: `OPAQUE` or `BLEND`, or unset to follow `transparent`.
        transparent: Whether the surface blends over what is behind it.

    Returns:
        The material, of kind `TOON`.

    Raises:
        Error: If `map` or `gradient_map` is a negative other than
            `NO_TEXTURE`, `opacity` is outside zero to one, or `side` or
            `blending` holds a value that is none of its named constants.
    """
    return Material(
        color,
        map=map,
        side=side,
        opacity=opacity,
        blending=blending,
        transparent=transparent,
        kind=TOON,
        gradient_map=gradient_map,
    )


def matcap_material(
    matcap: TextureId = NO_TEXTURE,
    color: Color = Color(255, 255, 255),
    map: TextureId = NO_TEXTURE,
    side: Side = FRONT_SIDE,
    opacity: Float32 = 1.0,
    blending: Optional[Blending] = None,
    transparent: Bool = False,
) raises -> Material:
    """Return an unlit material looked up in an image by which way the
    surface is turned, three.js's `MeshMatcapMaterial`.

    The image comes first, because a matcap surface is the image: the
    color is a tint over it and white, the default, leaves it alone. With
    no image, three.js's gray gradient applies.

    The scene's lights are not consulted. A matcap holds a whole lighting
    rig already, which is what makes it cheap and what makes it turn with
    the camera.

    Args:
        matcap: Id of the image, or `NO_TEXTURE` for the gradient.
        color: A tint over the image, as authored in sRGB. White by
            default, which shows the image as it is.
        map: Id of the texture that multiplies the color, or `NO_TEXTURE`.
        side: `FRONT_SIDE`, `BACK_SIDE` or `DOUBLE_SIDE`.
        opacity: One for an opaque surface, less to see through it.
        blending: `OPAQUE` or `BLEND`, or unset to follow `transparent`.
        transparent: Whether the surface blends over what is behind it.

    Returns:
        The material, of kind `MATCAP`.

    Raises:
        Error: If `matcap` or `map` is a negative other than `NO_TEXTURE`,
            `opacity` is outside zero to one, or `side` or `blending` holds
            a value that is none of its named constants.
    """
    return Material(
        color,
        map=map,
        side=side,
        opacity=opacity,
        blending=blending,
        transparent=transparent,
        kind=MATCAP,
        matcap=matcap,
    )


def line_dashed_material(
    color: Color,
    dash_size: Length = DEFAULT_DASH_SIZE,
    gap_size: Length = DEFAULT_GAP_SIZE,
    scale: Float32 = 1.0,
    opacity: Float32 = 1.0,
    blending: Optional[Blending] = None,
    transparent: Bool = False,
    vertex_colors: Bool = False,
) raises -> Material:
    """Return an unlit material that draws a line in dashes, three.js's
    `LineDashedMaterial` at three.js's defaults.

    The defaults are three.js's own: a dash of three and a gap of one, in
    the geometry's units, at a scale of one. `Material(color, kind=BASIC,
    dash_size=..., gap_size=...)` is the same material spelled out.

    The distance each dash is measured along is worked out by the renderer
    from the line's own points, in its geometry's space, as three.js's
    `computeLineDistances` works it out. Nothing has to be called first.

    Args:
        color: The line's color, as authored in sRGB.
        dash_size: How long each dash is.
        gap_size: How long the gap after it is. Zero is a solid line.
        scale: What the distance along the line is multiplied by first.
        opacity: One for an opaque line, less to see through it.
        blending: `OPAQUE` or `BLEND`, or unset to follow `transparent`.
        transparent: Whether the line blends over what is behind it.
        vertex_colors: Whether the geometry's `color` attribute tints it.

    Returns:
        The material, of kind `BASIC`.

    Raises:
        Error: If `opacity` is outside zero to one, `blending` holds a
            value that is neither named constant, either size is negative
            or not finite, `scale` is not finite, or the gap is above zero
            and the dash is not.
    """
    return Material(
        color,
        opacity=opacity,
        blending=blending,
        transparent=transparent,
        kind=BASIC,
        vertex_colors=vertex_colors,
        dash_size=dash_size,
        gap_size=gap_size,
        dash_scale=scale,
    )


def line_material(
    color: Color = _WHITE,
    line_width: LineWidth = DEFAULT_LINE_WIDTH,
    dash_size: Length = NO_DASH,
    gap_size: Length = NO_DASH,
    dash_scale: Float32 = 1.0,
    dash_offset: Length = NO_DASH,
    opacity: Float32 = 1.0,
    blending: Optional[Blending] = None,
    transparent: Bool = False,
    vertex_colors: Bool = False,
) raises -> Material:
    """Return an unlit material that draws a wide line, three.js's
    `LineMaterial`.

    three.js's defaults: white, one pixel wide, and solid. three.js turns
    the dashes on with a `dashed` flag and a dash and a gap of one each.
    Here a gap above zero is what turns them on, as it is for
    `line_dashed_material`, so pass both a dash and a gap. The distance
    the dashes are measured along is worked out by the renderer, as
    three.js's `LineSegments2.computeLineDistances` works it out.

    Args:
        color: The line's color, as authored in sRGB.
        line_width: How wide the line is: `LineWidth(pixels=...)` on the
            image, or `LineWidth(world=...)` in the scene.
        dash_size: How long each dash is, along the line.
        gap_size: How long the gap after it is. Zero is a solid line.
        dash_scale: What the distance along the line is multiplied by
            first, three.js's `dashScale`.
        dash_offset: How far the pattern is slid along the line, added
            after the scale, three.js's `dashOffset`.
        opacity: One for an opaque line, less to see through it.
        blending: `OPAQUE` or `BLEND`, or unset to follow `transparent`.
        transparent: Whether the line blends over what is behind it.
        vertex_colors: Whether the geometry's `color` attribute tints it.

    Returns:
        The material, of kind `BASIC`.

    Raises:
        Error: For anything `Material` refuses of these: a width that is
            not a positive number, a dash or a gap that is negative or not
            finite, a gap with no dash, or a scale or an offset that is
            not finite.
    """
    return Material(
        color,
        opacity=opacity,
        blending=blending,
        transparent=transparent,
        kind=BASIC,
        vertex_colors=vertex_colors,
        dash_size=dash_size,
        gap_size=gap_size,
        dash_scale=dash_scale,
        line_width=line_width,
        dash_offset=dash_offset,
    )


def points_material(
    color: Color,
    size: PointSize = DEFAULT_POINT_SIZE,
    size_attenuation: Bool = True,
    map: TextureId = NO_TEXTURE,
    alpha_map: TextureId = NO_TEXTURE,
    alpha_test: Float32 = 0.0,
    opacity: Float32 = 1.0,
    blending: Optional[Blending] = None,
    transparent: Bool = False,
    vertex_colors: Bool = False,
) raises -> Material:
    """Return an unlit material that draws each vertex as a square of
    pixels, three.js's `PointsMaterial` at three.js's defaults.

    The defaults are three.js's own: one pixel across, shrinking with
    distance. `Material(color, kind=BASIC, point_size=..., ...)` is the
    same material spelled out. See `objects.points` for what a point is
    and `render.pointrule` for which pixels it covers.

    A point has a coordinate of its own across its square, so it can
    carry a map and an alpha map, as three.js's can. The map is sampled at
    that coordinate as it is stored: its own transform is not applied, and
    the renderer refuses a map that carries one.

    Args:
        color: The points' color, as authored in sRGB.
        size: How big each point is, in pixels.
        size_attenuation: Whether a point shrinks with its distance from
            the camera.
        map: Id of the image drawn across each point, or `NO_TEXTURE`.
        alpha_map: Id of a texture whose green channel thins each point,
            or `NO_TEXTURE`. It must be built `LINEAR` and `IGNORED`.
        alpha_test: The alpha a pixel must reach to be drawn.
        opacity: One for opaque points, less to see through them.
        blending: `OPAQUE` or `BLEND`, or unset to follow `transparent`.
        transparent: Whether the points blend over what is behind them.
        vertex_colors: Whether the geometry's `color` attribute tints them.

    Returns:
        The material, of kind `BASIC`.

    Raises:
        Error: If `size` is not a positive number, `map` or `alpha_map` is
            a negative other than `NO_TEXTURE`, `opacity` or `alpha_test`
            is outside zero to one, or `blending` holds a value that is
            neither named constant.
    """
    return Material(
        color,
        map=map,
        opacity=opacity,
        blending=blending,
        transparent=transparent,
        kind=BASIC,
        vertex_colors=vertex_colors,
        alpha_map=alpha_map,
        alpha_test=alpha_test,
        point_size=size,
        size_attenuation=size_attenuation,
    )


def sprite_material(
    color: Color = Color(255, 255, 255),
    map: TextureId = NO_TEXTURE,
    alpha_map: TextureId = NO_TEXTURE,
    rotation: Angle = NO_ROTATION,
    size_attenuation: Bool = True,
    alpha_test: Float32 = 0.0,
    opacity: Float32 = 1.0,
    blending: Optional[Blending] = None,
    transparent: Bool = True,
) raises -> Material:
    """Return an unlit material for a quad that always faces the camera,
    three.js's `SpriteMaterial` at three.js's defaults.

    The defaults are three.js's own: white, so a map shows as it is;
    turned not at all; shrinking with distance; and transparent, because
    a sprite is nearly always a cut-out. `Material(color, kind=BASIC,
    rotation=..., transparent=True)` is the same material spelled out. See
    `objects.sprite`.

    Args:
        color: A tint over the image, as authored in sRGB. White, the
            default, shows the image as it is.
        map: Id of the image on the sprite, or `NO_TEXTURE`.
        alpha_map: Id of a texture whose green channel thins the sprite,
            or `NO_TEXTURE`. It must be built `LINEAR` and `IGNORED`.
        rotation: How far the sprite is turned about the line of sight,
            counterclockwise.
        size_attenuation: Whether the sprite shrinks with its distance
            from the camera. Off, it keeps its size on the image.
        alpha_test: The alpha a pixel must reach to be drawn.
        opacity: One for an opaque sprite, less to see through it.
        blending: `OPAQUE` or `BLEND`, or unset to follow `transparent`.
        transparent: Whether the sprite blends over what is behind it. On
            by default, as three.js's is.

    Returns:
        The material, of kind `BASIC`.

    Raises:
        Error: If `rotation` is not finite, `map` or `alpha_map` is a
            negative other than `NO_TEXTURE`, `opacity` or `alpha_test` is
            outside zero to one, or `blending` holds a value that is
            neither named constant.
    """
    return Material(
        color,
        map=map,
        opacity=opacity,
        blending=blending,
        transparent=transparent,
        kind=BASIC,
        alpha_map=alpha_map,
        alpha_test=alpha_test,
        size_attenuation=size_attenuation,
        rotation=rotation,
    )


def shader_material(
    fragment: NodeProgramId,
    side: Side = FRONT_SIDE,
    transparent: Bool = False,
) raises -> Material:
    """Return three.js's `ShaderMaterial` as this port has it: an unlit
    surface whose color a node graph computes.

    three.js hands the GLSL source of a `vertexShader` and a
    `fragmentShader` to WebGL. Here the program is a compiled
    `materials.nodes.NodeGraph`: built by hand, or compiled from a subset
    of GLSL by `materials.glsl.compile_shader_material` or
    `compile_raw_shader_material`. Its `COLOR_NODE` is `gl_FragColor.rgb`,
    its `OPACITY_NODE` the alpha, and its uniforms are three.js's
    `uniforms`, set by name with `NodeProgram.set_uniform`. The surface is
    `BASIC`, which no light reaches, as three.js's `lights` is off by
    default, and no fog reaches it, as three.js's `fog` is off by default.

    Args:
        fragment: The compiled graph, in the store the renderer draws with.
        side: `FRONT_SIDE`, `BACK_SIDE` or `DOUBLE_SIDE`.
        transparent: Whether the surface blends by its alpha.

    Returns:
        The material.

    Raises:
        Error: If `fragment` is `NO_NODES` or negative, or `side` is none
            of its named values.
    """
    require_non_negative(
        fragment.value, "A shader material needs a node program to run"
    )
    return Material(
        _WHITE,
        side=side,
        kind=BASIC,
        transparent=transparent,
        nodes=fragment,
        fog=False,
    )


def _is_opaque_white(color: Color) -> Bool:
    """Return True if `color` is white with full alpha, the one color a
    material that shows data accepts."""
    return (
        color.r == 255
        and color.g == 255
        and color.b == 255
        and (color.a == 255)
    )


def normal_material(
    side: Side = FRONT_SIDE,
    opacity: Float32 = 1.0,
    blending: Optional[Blending] = None,
    alpha_test: Float32 = 0.0,
) raises -> Material:
    """Return a material that shows the view-space normal as a color,
    three.js's `MeshNormalMaterial`.

    A surface square-on to the camera is (128, 128, 255); one turned to the
    camera's right is redder, one turned up greener. The normal is the
    camera's view of it, so turning the camera turns the colors with it. A
    face seen from behind shows its normal flipped, as it is lit flipped.

    Args:
        side: `FRONT_SIDE`, `BACK_SIDE` or `DOUBLE_SIDE`.
        opacity: One for an opaque surface, less to see through it. It
            reaches the pixel's alpha; it cannot make the surface blend,
            because a normal is not mixed with light.
        blending: `OPAQUE`, or unset, which infers it. `BLEND` is refused.
        alpha_test: The alpha a fragment must reach to be drawn. A normal
            material has no map, so this cuts by the opacity alone.

    Returns:
        The material, of kind `NORMALS`.

    Raises:
        Error: If `opacity` or `alpha_test` is outside zero to one, `side`
            or `blending` holds a value that is none of its named
            constants, or the blending resolves to `BLEND`.
    """
    return Material(
        Color(255, 255, 255),
        side=side,
        opacity=opacity,
        blending=blending,
        kind=NORMALS,
        alpha_test=alpha_test,
    )


def depth_material(
    map: TextureId = NO_TEXTURE,
    side: Side = FRONT_SIDE,
    opacity: Float32 = 1.0,
    blending: Optional[Blending] = None,
    alpha_map: TextureId = NO_TEXTURE,
    alpha_test: Float32 = 0.0,
    depth_packing: DepthPacking = BASIC_DEPTH_PACKING,
) raises -> Material:
    """Return a material that shows how far away the surface is, near white
    and far black: three.js's `MeshDepthMaterial` under `BasicDepthPacking`.

    Every channel holds one minus the window-space depth, which runs from
    zero at the near plane to one at the far plane. A map's alpha multiplies
    the opacity, as three.js's does, so a cut-out image cuts the depth out
    too; its color is not read. The other three packings write the
    window-space depth itself, spread across two, three or four channels;
    see `render.packing`.

    Args:
        map: Id of a texture whose alpha cuts the surface out, or
            `NO_TEXTURE`.
        side: `FRONT_SIDE`, `BACK_SIDE` or `DOUBLE_SIDE`.
        opacity: One for an opaque surface, less to see through it.
        blending: `OPAQUE`, or unset, which infers it. `BLEND` is
            refused: a depth is not mixed with light. Cut a shape out with
            `alpha_test` instead, which discards rather than mixing.
        alpha_map: Id of a texture whose green channel thins the surface,
            or `NO_TEXTURE`. three.js's `MeshDepthMaterial` has one.
        alpha_test: The alpha a fragment must reach to be drawn.
        depth_packing: How the depth is written, three.js's
            `depthPacking`. `BASIC_DEPTH_PACKING` by default, as there.

    Returns:
        The material, of kind `DEPTH`.

    Raises:
        Error: If `map` or `alpha_map` is a negative other than
            `NO_TEXTURE`, `opacity` or `alpha_test` is outside zero to one,
            `side`, `blending` or `depth_packing` holds a value that is
            none of its named constants, the blending resolves to `BLEND`,
            or a packing other than the basic one is given beside an
            opacity below one.
    """
    return Material(
        Color(255, 255, 255),
        map=map,
        side=side,
        opacity=opacity,
        blending=blending,
        kind=DEPTH,
        alpha_map=alpha_map,
        alpha_test=alpha_test,
        depth_packing=depth_packing,
    )


def distance_material(
    reference_position: Vector3 = Vector3(0, 0, 0),
    near_distance: Length = DEFAULT_NEAR_DISTANCE,
    far_distance: Length = DEFAULT_FAR_DISTANCE,
    map: TextureId = NO_TEXTURE,
    side: Side = FRONT_SIDE,
    alpha_map: TextureId = NO_TEXTURE,
    alpha_test: Float32 = 0.0,
) raises -> Material:
    """Return a material that shows how far each fragment is from a
    reference point: three.js's `MeshDistanceMaterial`.

    The distance is measured in world space, from `reference_position`, and
    written as a fraction of the way from `near_distance` to `far_distance`,
    clamped to zero to one and packed into four channels by
    `render.packing.pack_depth_to_rgba`, as three.js r180 writes it.
    three.js sets the three from a point light when it draws that light's
    shadow; here they are the material's own.

    Args:
        reference_position: Where the distance is measured from, in world
            space. The origin by default.
        near_distance: The distance written as zero. One meter by default.
        far_distance: The distance written as one. A thousand meters by
            default.
        map: Id of a texture whose alpha cuts the surface out, or
            `NO_TEXTURE`.
        side: `FRONT_SIDE`, `BACK_SIDE` or `DOUBLE_SIDE`.
        alpha_map: Id of a texture whose green channel thins the surface,
            or `NO_TEXTURE`.
        alpha_test: The alpha a fragment must reach to be drawn.

    Returns:
        The material, of kind `DISTANCE`.

    Raises:
        Error: If `map` or `alpha_map` is a negative other than
            `NO_TEXTURE`, `alpha_test` is outside zero to one, `side` holds
            a value that is none of its named constants, or the range is
            refused by `render.packing.check_distance_range`.
    """
    return Material(
        Color(255, 255, 255),
        map=map,
        side=side,
        kind=DISTANCE,
        alpha_map=alpha_map,
        alpha_test=alpha_test,
        reference_position=reference_position,
        near_distance=near_distance,
        far_distance=far_distance,
    )


def _has_volume(
    transmission: Float32,
    transmission_map: TextureId,
    thickness: Float32,
    thickness_map: TextureId,
    attenuation_color: Color,
    attenuation_distance: Float32,
    dispersion: Float32,
) -> Bool:
    """Return True if any of the seven transmission fields is not its
    default: what a kind that does not transmit refuses."""
    return (
        transmission != 0
        or transmission_map != NO_TEXTURE
        or thickness != 0
        or thickness_map != NO_TEXTURE
        or not _is_opaque_white(attenuation_color)
        or attenuation_distance != NO_ATTENUATION.to(METER)
        or dispersion != 0
    )


def _gives_off_light(emissive: Color, intensity: Float32) -> Bool:
    """Return True if an emissive color at an intensity adds any light: not
    black, and not scaled to nothing."""
    var colored = emissive.r > 0 or emissive.g > 0 or emissive.b > 0
    return colored and intensity > 0


struct MaterialStore(Movable):
    """Owns materials and hands out ids naming them.

    The same append-only shape as `GeometryStore`, for the same reason: many
    meshes share one material, so exactly one thing owns it and everything
    else names it.
    """

    var materials: List[Material]

    def __init__(out self):
        """Create an empty store."""
        self.materials = List[Material]()

    def count(self) -> Int:
        """Return how many materials the store holds."""
        return len(self.materials)

    def add(mut self, material: Material) -> MaterialId:
        """Store `material` and return the id naming it.

        Args:
            material: The material to store.

        Returns:
            Its id, valid for the life of the store.
        """
        self.materials.append(material)
        return MaterialId(len(self.materials) - 1)

    def get(self, id: MaterialId) raises -> Material:
        """Return the material with that id.

        A copy rather than a reference, unlike geometry and textures: a
        material is a color and two integers, so copying one is cheaper than
        the borrow that would avoid it.

        Args:
            id: Which material to read.

        Returns:
            That material.

        Raises:
            Error: If no material has that id.
        """
        require_index_in_count(
            id.value, len(self.materials), "No material has that id"
        )
        return self.materials[id.value]
