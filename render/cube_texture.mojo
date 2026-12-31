# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Six images sampled by direction, from three.js `src/textures/CubeTexture.js`.

A `Texture` answers "what color is at this place on a surface". A cube
texture answers a different question: "what color is in this direction".
Six square images stand for the six faces of a box around the viewer, and a
direction picks the face it leaves through and the place on that face. That
is what an environment looks like from one point, which is why a cube
texture is what a mirror ball reflects and what a sky is made of.

**One convention, and it is the camera's.** Every face is what a camera
standing at the center of the box sees looking straight out along one axis,
with the up axis `face_up` gives: the six views a `CubeCamera` renders, and
the six views three.js's `CubeCamera` renders. Sampling reads them back the
same way, so a cube texture rendered by this project reflects the scene it
was rendered from without any flip.

Six image files for three.js are laid out the other way. They are an
OpenGL cube map, a convention from a left-handed coordinate system, and
three.js reads them through a sign, `flipEnvMap`, that turns the x axis of
the lookup over for a cube loaded from images. The two mirrors cancel
inside each image and not between the images: each is the camera's own
view, unmirrored, but the px image lies toward -x and the nx image toward
+x. three.js's `LightProbeGenerator.fromCubeTexture` walks the texels the
same way. Here the difference is settled when the images arrive:
`cube_texture_from` takes a `CubeLayout`, and `SEEN_FROM_OUTSIDE` swaps the
px and nx images on the way in, so a sampler has one convention to read.
See `face_uv` for the arithmetic, which both rasterizers share.

**A face is read at its full size, not down a mip chain.** A reflection's
direction changes across a surface at a rate that has nothing to do with
the surface's own texture coordinates, and the footprint `mip_level`
measures is theirs. A matcap measures the footprint of its own lookup
instead; see `render.rasterizer.matcap_steps`. A
face can still hold a chain, since it is a `Texture`, and one reader asks
for it: a physical surface reads the chain by its *roughness* rather than
by any footprint, through `sample_level`, because a rough surface reflects
a blurred environment and a blurred face is what a coarser level holds.
A box-filtered chain is not three.js's PMREM, and a cube built
with `mipmapped=False` reflects sharply at every roughness.

**A prefiltered cube reads its PMREM instead.** `render.pmrem` builds one:
the same six faces, and beside them `cube_uv`, three.js's cube of mips, one
for each roughness, laid out on one flat image. A physical surface reads it
through `sample_rough`, as three.js reads its cube with `textureLod`, and
every other reader still reads the faces. See `render.cube_uv`.

**A face is clamped.** A coordinate past a face's edge belongs to the next
face, and a flat image has no next face to read. `REPEAT` would read the
far edge of the same face and `MIRROR` would read the near edge twice, so
a face built with either is refused: the bilinear filter's neighbors at an
edge must hold that edge, and that is `CLAMP`.

**An equirectangular image becomes a cube before it is read.** three.js
takes a panorama, one image whose columns are longitude and whose rows are
latitude, as a background or an environment by rendering it into a cube
first: `WebGLCubeRenderTarget.fromEquirectangularTexture`, which every
face texel reads at `equirectUv` of its direction. `cube_from_equirectangular`
is that conversion, on the host, once; the cube it returns is read like
any other, so neither rasterizer learns a second way to look a direction
up. A float panorama gives float faces, which is how an HDR sky lights a
mirror with light above one.

**Or a panorama is read as it is.** A texture whose `mapping` is
`EQUIRECTANGULAR_REFLECTION_MAPPING` or its refraction twin, named as an
environment, is sampled directly at `equirect_uv`, as three.js's
`equirectUv` reads it. `cube_of_panorama` makes the cube that holds it:
the panorama, which every reader but the PMREM samples, and the six faces
beside it for the readers that walk texels. Both rasterizers read the
panorama the same way; see `render.gpu._sample_cube`.

**Reflection or refraction, and a turn.** A cube's `mapping` says how a
basic, lambert or phong surface looks into it: along the view turned back
by the normal, `reflected`, or bent through the surface by the material's
`refraction_ratio`, `refracted`, as three.js's `envmap_fragment` does
under `CubeRefractionMapping`. A material's `env_map_rotation` turns the
lookup direction first, three.js's `envMapRotation`; `env_rotation` makes
the matrix, and `Basis3.turn` applies it on both backends.

## Numerical range correction

Finite norm-dependent directions and lengths use scale-safe arithmetic.
Extreme finite results can differ from direct three.js r180 arithmetic.
See `docs/wiki/Norm-consumers.md` for the changed operations, retained
limits, and explicit zero and nonfinite rules.
"""

from core.ordinal import (
    ordinal_valid,
    require_index_in_count,
    require_valid,
    require_positive,
)

from math.arc_tangent import atan2_float32
from math.utils import clamp_unit
from math.euler import Euler
from math.vector2 import Vector2
from math.vector3 import Vector3, mix_delta3
from render.cube_uv import (
    cube_uv_height,
    cube_uv_lod_max,
    cube_uv_width,
    sample_cube_blur,
    sample_cube_uv,
)
from render.framebuffer import (
    FloatColor,
    Framebuffer,
    append_color,
    append_float_color,
)
from render.png import DecodedImage
from render.srgb import SRGB, ColorSpace, require_known_color_space
from render.texture import (
    BILINEAR,
    CLAMP,
    COVERAGE,
    CUBE_REFLECTION_MAPPING,
    FLOAT_TYPE,
    Alpha,
    Filter,
    Mapping,
    Texture,
    float_texture,
)
from std.math import asin, isfinite, pi, sqrt

# How many faces a cube has, and the order they are held in: positive x,
# negative x, positive y, negative y, positive z, negative z. three.js's
# order, and OpenGL's.
comptime FACE_COUNT = 6
comptime POSITIVE_X = 0
comptime NEGATIVE_X = 1
comptime POSITIVE_Y = 2
comptime NEGATIVE_Y = 3
comptime POSITIVE_Z = 4
comptime NEGATIVE_Z = 5


def require_cube_face(index: Int) raises:
    """Refuse a cube face that is none of the six.

    Nothing. The call returns when the index names a face.

    Args:
        index: The face, from zero.

    Raises:
        Error: If the index is negative or past the sixth face.
    """
    require_index_in_count(index, FACE_COUNT, "A cube has six faces")


@fieldwise_init
struct CubeLayout(Equatable, ImplicitlyCopyable, Writable):
    """Which way round six images are, as a type rather than a bare int.

    See `core.object3d.NodeId` for why these are wrapped. The type does
    not stop `CubeLayout(9)`, so `cube_texture_from` asks `is_valid`.
    """

    var value: Int

    def is_valid(self) -> Bool:
        """Return True if this is `SEEN_FROM_INSIDE` or `SEEN_FROM_OUTSIDE`."""
        return ordinal_valid(self.value, SEEN_FROM_OUTSIDE.value)


# Each face is what a camera at the center sees looking out: what a
# `CubeCamera` renders, and what a sampler reads. The default.
comptime SEEN_FROM_INSIDE = CubeLayout(0)
# three.js's layout for six image files, the OpenGL cube map read through
# `flipEnvMap`: each image is the camera's view, but the px image is the
# view along -x and the nx image the view along +x. The two trade places
# on the way in, and nothing is mirrored.
comptime SEEN_FROM_OUTSIDE = CubeLayout(1)


def require_cube_layout(layout: CubeLayout) raises:
    """Refuse a layout that is not one of the two named layouts.

    Nothing. The call returns when the layout is named.

    Args:
        layout: The layout of six images.

    Raises:
        Error: If the layout is not `SEEN_FROM_INSIDE` or
            `SEEN_FROM_OUTSIDE`.
    """
    require_valid(
        layout.is_valid(),
        "A cube layout must be SEEN_FROM_INSIDE or SEEN_FROM_OUTSIDE",
    )


def cube_image_index(index: Int, outside: Bool) -> Int:
    """Return which stored face an image slot reads.

    Six image files keep the positive-x image in the negative-x slot
    and the negative-x image in the positive-x slot. A cube seen from
    inside keeps each image in the slot of the same name.

    Args:
        index: The slot, from `POSITIVE_X` through `NEGATIVE_Z`.
        outside: True for three.js's six-file layout.

    Returns:
        The face that image belongs to.
    """
    if outside and index < NEGATIVE_X + 1:
        return NEGATIVE_X - index
    return index


def face_forward(face: Int) -> Vector3:
    """Return the direction a cube's face looks out along.

    The axis the face is named for. Pure and unchecked, because the GPU
    kernel calls it with a face `face_of` chose; a caller with an index of
    its own asks `CubeTexture.face`, which checks.

    Args:
        face: `POSITIVE_X` through `NEGATIVE_Z`.

    Returns:
        The unit axis, or the negative z axis for any other number.
    """
    if face == POSITIVE_X:
        return Vector3(1, 0, 0)
    if face == NEGATIVE_X:
        return Vector3(-1, 0, 0)
    if face == POSITIVE_Y:
        return Vector3(0, 1, 0)
    if face == NEGATIVE_Y:
        return Vector3(0, -1, 0)
    if face == POSITIVE_Z:
        return Vector3(0, 0, 1)
    return Vector3(0, 0, -1)


def face_up(face: Int) -> Vector3:
    """Return which way is up in a cube's face.

    Positive y for the four faces around the sides, and for the two faces
    on the y axis, where y itself is the view direction, the z axis: away
    from the viewer for the top face and toward the viewer for the bottom
    one. three.js's `CubeCamera` sets each of its six cameras up this way
    under the WebGL coordinate system, and this is that table. three.js
    also gives the six a field of view of minus ninety degrees, which turns
    each view a half turn, and stores it from the bottom row up. Its face
    is thus this face with each row mirrored, and `flipEnvMap` of one reads
    each texel in the same direction as `face_uv` reads it here.

    Args:
        face: `POSITIVE_X` through `NEGATIVE_Z`.

    Returns:
        The unit up axis, or positive y for any other number.
    """
    if face == POSITIVE_Y:
        return Vector3(0, 0, -1)
    if face == NEGATIVE_Y:
        return Vector3(0, 0, 1)
    return Vector3(0, 1, 0)


def face_of(direction: Vector3) -> Int:
    """Return which face a direction leaves the cube through.

    The face on the axis the direction leans along most, signed by which
    way it leans. A tie goes to x before y before z, as OpenGL's own
    selection does, so a direction along a cube's edge reads one face on
    both backends rather than whichever each happened to prefer. The zero
    vector leans along nothing and is given positive x.

    Shared by both rasterizers, as `wrap_index` is, so neither can read a
    direction off a face the other does not.

    Args:
        direction: Any vector; it need not be unit length.

    Returns:
        `POSITIVE_X` through `NEGATIVE_Z`.
    """
    var ax = direction.x
    if ax < 0:
        ax = -ax
    var ay = direction.y
    if ay < 0:
        ay = -ay
    var az = direction.z
    if az < 0:
        az = -az
    if ax >= ay and ax >= az:
        if direction.x < 0:
            return NEGATIVE_X
        return POSITIVE_X
    if ay >= az:
        if direction.y < 0:
            return NEGATIVE_Y
        return POSITIVE_Y
    if direction.z < 0:
        return NEGATIVE_Z
    return POSITIVE_Z


def face_uv(face: Int, direction: Vector3) -> Vector2:
    """Return where a direction lands on one face of the cube.

    The face is a camera's view: the direction is projected onto the plane
    one unit out along `face_forward`, and how far it lands across and up
    that plane, in the camera's own right and up axes, is the coordinate.
    Right is `face_forward` crossed with `face_up`, as a camera's right is
    its forward crossed with its up, so a face rendered by a camera and
    a face read by this agree about which side is which.

        u = 0.5 + 0.5 * dot(direction, right) / dot(direction, forward)
        v = 0.5 + 0.5 * dot(direction, up) / dot(direction, forward)

    `v` counts up, as every texture coordinate here does, so the top row
    of a rendered face is what the camera saw at the top of its view.

    Pure and shared by both rasterizers, as `face_of` is. The face is
    taken as given rather than chosen here, because the kernel picks a
    face and then a descriptor and then samples, and the two steps read
    better apart.

    Args:
        face: The face `face_of` chose for this direction.
        direction: Any vector; it need not be unit length.

    Returns:
        The coordinate, inside the unit square for the face `face_of`
        chose. The middle of the face for the zero vector, which reaches
        no face at all.
    """
    var forward = face_forward(face)
    var up = face_up(face)
    var right = forward
    right.cross(up)
    var out = direction.dot(forward)
    if out == 0:
        return Vector2(0.5, 0.5)
    return Vector2(
        0.5 + 0.5 * direction.dot(right) / out,
        0.5 + 0.5 * direction.dot(up) / out,
    )


def reflected(toward_eye: Vector3, normal: Vector3) -> Vector3:
    """Return the direction a mirror surface sends the camera's view.

    GLSL's `reflect(-toward_eye, normal)`, which three.js's
    `envmap_fragment` evaluates on the vector from the camera to the
    fragment: the view direction turned back through the surface,

        reflected = 2 * dot(normal, toward_eye) * normal - toward_eye

    so a surface square-on to the camera reflects the camera and one seen
    at a grazing angle reflects what is beyond it. Shared by both
    rasterizers, as `matcap_uv` is.

    Args:
        toward_eye: Unit direction from the surface toward the camera.
        normal: The surface's unit normal.

    Returns:
        The reflected direction, unit length for unit inputs.
    """
    var along = normal.dot(toward_eye)
    return Vector3(
        2 * along * normal.x - toward_eye.x,
        2 * along * normal.y - toward_eye.y,
        2 * along * normal.z - toward_eye.z,
    )


def refracted(toward_eye: Vector3, normal: Vector3, ratio: Float32) -> Vector3:
    """Return the direction a clear surface bends the camera's view:
    GLSL's `refract(-toward_eye, normal, ratio)`, which three.js's
    `envmap_fragment` evaluates under a refraction mapping.

        k = 1 - ratio^2 * (1 - dot(normal, view)^2)
        refracted = ratio * view - (ratio * dot(normal, view) + sqrt(k)) * normal

    with `view = -toward_eye`. When `k` is below zero the light is
    reflected inside the surface instead, and GLSL answers the zero
    vector; so does this, and the environment is read in the direction
    `face_of` and `equirect_uv` give the zero vector. Shared by both
    rasterizers.

    Args:
        toward_eye: Unit direction from the surface toward the camera.
        normal: The surface's unit normal.
        ratio: The ratio of the two indices of refraction, three.js's
            `refractionRatio`.

    Returns:
        The refracted direction, or the zero vector.
    """
    var along = -normal.dot(toward_eye)
    var k = 1 - ratio * ratio * (1 - along * along)
    if k < 0:
        return Vector3(0, 0, 0)
    var bend = ratio * along + sqrt(k)
    return Vector3(
        -ratio * toward_eye.x - bend * normal.x,
        -ratio * toward_eye.y - bend * normal.y,
        -ratio * toward_eye.z - bend * normal.z,
    )


@fieldwise_init
struct Basis3(Equatable, ImplicitlyCopyable, Writable):
    """A 3x3 matrix as nine floats, in `Matrix3`'s column-major order, so
    the kernel can carry one in its vertex lanes.

    What turns an environment's lookup direction, three.js's
    `envMapRotation` and `backgroundRotation` uniforms, which
    `env_rotation` builds from an `Euler`; and what turns an object-space
    normal map's texel into the world, three.js's `normalMatrix`.
    """

    var e0: Float32
    var e1: Float32
    var e2: Float32
    var e3: Float32
    var e4: Float32
    var e5: Float32
    var e6: Float32
    var e7: Float32
    var e8: Float32

    def __init__(out self):
        """Create the identity: the environment as it is."""
        self.e0 = 1
        self.e1 = 0
        self.e2 = 0
        self.e3 = 0
        self.e4 = 1
        self.e5 = 0
        self.e6 = 0
        self.e7 = 0
        self.e8 = 1

    def turn(self, direction: Vector3) -> Vector3:
        """Return a lookup direction turned by this matrix, the product
        `Matrix3.transform` makes. Shared by both rasterizers.

        Args:
            direction: The direction to read the environment in.

        Returns:
            The turned direction.
        """
        var x = direction.x
        var y = direction.y
        var z = direction.z
        return Vector3(
            self.e0 * x + self.e3 * y + self.e6 * z,
            self.e1 * x + self.e4 * y + self.e7 * z,
            self.e2 * x + self.e5 * y + self.e8 * z,
        )


def is_turned(euler: Euler) -> Bool:
    """Return True if a rotation turns anything: any of its angles is not
    zero.

    Args:
        euler: The rotation.

    Returns:
        Whether any angle is not zero.
    """
    return euler.x.value != 0 or euler.y.value != 0 or euler.z.value != 0


def check_rotation(euler: Euler, what: String) raises:
    """Refuse an environment rotation no matrix can be made from.

    Args:
        euler: The rotation.
        what: What it rotates, for the message.

    Raises:
        Error: If an angle is not finite, or the order is none of the six.
    """
    if (
        not isfinite(euler.x.value)
        or not isfinite(euler.y.value)
        or not isfinite(euler.z.value)
    ):
        raise Error(what + "'s angles must be finite")
    if not euler.order.is_valid():
        raise Error(what + "'s order must be one of the six")


def env_rotation(euler: Euler) raises -> Basis3:
    """Return the matrix that turns a lookup direction for an environment
    turned by `euler`: three.js's `envMapRotation` uniform.

    three.js negates the three angles, keeps the order, and makes the
    rotation, "to accommodate a left-handed frame". For a cube loaded from
    images it negates y and z back and reads through `flipEnvMap`; this
    port swapped those images into the camera's layout when it loaded
    them, and the two flips cancel there. So every environment here --
    six images, a render, a panorama or a PMREM -- turns by the one
    matrix.

    Args:
        euler: The environment's rotation, three.js's `envMapRotation`,
            `backgroundRotation` or `environmentRotation`.

    Returns:
        The matrix.

    Raises:
        Error: If `check_rotation` refuses the rotation.
    """
    check_rotation(euler, "An environment rotation")
    var negated = Euler(-euler.x, -euler.y, -euler.z, euler.order)
    ref e = negated.to_matrix().elements
    return Basis3(e[0], e[1], e[2], e[4], e[5], e[6], e[8], e[9], e[10])


struct CubeTexture(Movable):
    """Six square textures, one per face of a cube, sampled by direction."""

    # In `POSITIVE_X` through `NEGATIVE_Z` order, each what a camera at the
    # center sees looking out along that axis.
    var faces: List[Texture]
    # The width and height of every face, in texels.
    var size: Int
    # The environment prefiltered per roughness in three.js's cube UV
    # layout, or the blank texture for a cube that has none. Only
    # `render.pmrem` fills it; see `sample_rough`.
    var cube_uv: Texture
    # The environment blurred for a background, and the
    # `Scene.background_blurriness` it is blurred for; or the blank texture
    # and zero. Only `render.background_blur` fills them; see
    # `sample_blurred`.
    var blurred: Texture
    var blurriness: Float32
    # The equirectangular image the cube was made from, which every read
    # but the PMREM's samples directly, or the blank texture for a cube of
    # six images. `cube_of_panorama` fills it; see `sample`.
    var panorama: Texture
    # How the environment is read, three.js's `mapping`: along the
    # reflected view or the refracted one, from six faces or a panorama.
    # `CUBE_REFLECTION_MAPPING` by default, as three.js's `CubeTexture`.
    # Only a basic, lambert or phong surface refracts; see
    # `render.rasterizer`.
    var mapping: Mapping

    def __init__(out self, var faces: List[Texture]) raises:
        """Adopt six faces.

        Args:
            faces: Six textures in `POSITIVE_X` through `NEGATIVE_Z` order,
                each what a camera at the center sees looking out along
                that axis. `cube_texture_from` builds them from images and
                `cube_texture_of` from renders.

        Raises:
            Error: If there are not six, any is blank, any is not square,
                they are not all one size, or any is wrapped other than
                `CLAMP` -- see `validate`.
        """
        self.faces = faces^
        self.size = 0
        self.cube_uv = Texture()
        self.blurred = Texture()
        self.blurriness = 0
        self.panorama = Texture()
        self.mapping = CUBE_REFLECTION_MAPPING
        self.validate()
        self.size = self.faces[0].width

    def __init__(out self, *, copy: Self):
        """Copy another cube texture, faces included."""
        self.faces = List[Texture]()
        # A built cube holds six faces, so this never runs zero times.
        for index in range(len(copy.faces)):  # pragma: no branch
            self.faces.append(Texture(copy=copy.faces[index]))
        self.size = copy.size
        self.cube_uv = Texture(copy=copy.cube_uv)
        self.blurred = Texture(copy=copy.blurred)
        self.blurriness = copy.blurriness
        self.panorama = Texture(copy=copy.panorama)
        self.mapping = copy.mapping

    def validate(self) raises:
        """Refuse faces that a sampler could not read as one cube.

        Asked by the constructor, and again by `render.gpu.flatten_textures`
        on the way to the device, because the faces are open and can have
        been edited since.

        Raises:
            Error: If there are not six faces, any face is blank, any is not
                square, the faces are not all one size, any is wrapped
                other than `CLAMP`, or any face's own `Texture.validate`
                refuses it; or the cube has a `cube_uv` image that is
                refused by `validate_cube_uv`, or a `blurred` image that is
                refused by `validate_cube_blur`; or the mapping is not a
                cube mapping for a cube of six images, or not an
                equirectangular mapping for a cube with a panorama, or the
                panorama is refused by `Texture.validate`.
        """
        if len(self.faces) != FACE_COUNT:
            raise Error("A cube texture holds exactly six faces")
        var size = self.faces[0].width
        # Six faces, always, so the loop never runs zero times.
        for index in range(FACE_COUNT):  # pragma: no branch
            ref face = self.faces[index]
            face.validate()
            if face.is_blank():
                raise Error("A cube texture's faces must hold texels")
            if face.width != face.height:
                raise Error("A cube texture's faces must be square")
            if face.width != size:
                raise Error("A cube texture's faces must all be one size")
            if face.wrap_s != CLAMP or face.wrap_t != CLAMP:
                raise Error(
                    "A cube texture's faces must be wrapped CLAMP: a"
                    " coordinate past a face's edge belongs to the next face,"
                    " and a flat image has no next face to read"
                )
        if not self.cube_uv.is_blank():
            validate_cube_uv(self.cube_uv)
        if not self.blurred.is_blank():
            validate_cube_blur(self.blurred)
        if self.has_panorama():
            self.panorama.validate()
            if not self.mapping.is_equirectangular():
                raise Error(
                    "A cube texture made from a panorama has an"
                    " equirectangular mapping"
                )
        elif not self.mapping.is_cube():
            raise Error(
                "A cube texture of six images has a cube mapping:"
                " CUBE_REFLECTION_MAPPING or CUBE_REFRACTION_MAPPING"
            )

    def has_panorama(self) -> Bool:
        """Return True if the cube was made from a panorama, which it
        samples directly."""
        return not self.panorama.is_blank()

    def is_blurred_for(self, blurriness: Float32) -> Bool:
        """Return True if the cube holds a background blurred for a
        blurriness.

        Args:
            blurriness: `Scene.background_blurriness`.

        Returns:
            True if `blurred` holds an image made for exactly this value.
        """
        return not self.blurred.is_blank() and self.blurriness == blurriness

    def sample_blurred(
        self, direction: Vector3, blurriness: Float32
    ) -> FloatColor:
        """Return what a blurred background shows in a direction, linear.

        The image that `render.background_blur.blur_background` made for
        this blurriness is read through a cubic filter, as three.js's
        `backgroundCube` shader reads it. A cube with none reads what a
        surface of that roughness reflects, `sample_rough`.

        Args:
            direction: Which way to look from the center.
            blurriness: `Scene.background_blurriness`, above zero.

        Returns:
            The light, linear.
        """
        if self.is_blurred_for(blurriness):
            return sample_cube_blur(self.blurred, direction)
        return self.sample_rough(direction, blurriness)

    def is_prefiltered(self) -> Bool:
        """Return True if the cube holds a PMREM, a `cube_uv` image."""
        return not self.cube_uv.is_blank()

    def face(self, index: Int) raises -> ref[origin_of(self.faces[0])] Texture:
        """Return one face, borrowed.

        Args:
            index: `POSITIVE_X` through `NEGATIVE_Z`.

        Returns:
            A reference to the face, valid as long as the cube texture is.

        Raises:
            Error: If the index names no face.
        """
        require_cube_face(index)
        return self.faces[index]

    def sample(self, direction: Vector3) -> FloatColor:
        """Return the color in a direction.

        `face_of` picks the face and `face_uv` the place on it, and the
        face is sampled there at its full size through its own filter,
        never down a mip chain; see the module docstring. A cube made from
        a panorama reads the panorama at `equirect_uv` instead, as
        three.js's `equirectUv` reads one. Does not raise, for the reason
        `Texture.sample` does not: every direction has an answer, the zero
        vector included.

        Args:
            direction: Any vector; it need not be unit length.

        Returns:
            The color found there.
        """
        if self.has_panorama():
            var place = equirect_uv(direction)
            return self.panorama.sample(place.x, place.y)
        var face = face_of(direction)
        var place = face_uv(face, direction)
        return self.faces[face].sample(place.x, place.y)

    def sample_level(self, direction: Vector3, level: Float32) -> FloatColor:
        """Return the color in a direction, read `level` down the chain.

        `sample` with the face read through `Texture.sample_level` rather
        than at its full size: what a physical surface asks, by its
        roughness. A face with no chain reads its one image whatever the
        level, so a cube built with `mipmapped=False` reflects sharply.

        Args:
            direction: Any vector; it need not be unit length.
            level: How far down the chain, fractional; see
                `reflection_level`.

        Returns:
            The color found there. A cube made from a panorama reads down
            the panorama's chain instead.
        """
        if self.has_panorama():
            var at = equirect_uv(direction)
            return self.panorama.sample_level(at.x, at.y, level)
        var face = face_of(direction)
        var place = face_uv(face, direction)
        return self.faces[face].sample_level(place.x, place.y, level)

    def sample_rough(
        self, direction: Vector3, roughness: Float32
    ) -> FloatColor:
        """Return the environment a surface of some roughness reflects in a
        direction.

        A prefiltered cube reads its PMREM, `sample_cube_uv`, as three.js's
        `textureCubeUV` does. Any other cube reads down its faces' chain at
        `reflection_level`, the box-filtered stand-in. Both rasterizers ask
        this question the same way; see `render.gpu._sample_cube_rough`.

        Args:
            direction: Any vector; it need not be unit length.
            roughness: From zero to one. Roughness one is what three.js
                reads for the irradiance around a normal.

        Returns:
            The color found there.
        """
        if self.is_prefiltered():
            return sample_cube_uv(self.cube_uv, direction, roughness)
        return self.sample_level(
            direction, reflection_level(roughness, self.levels())
        )

    def levels(self) -> Int:
        """Return how many mip levels each face holds, one for a cube built
        without a chain: or the panorama's, for a cube made from one."""
        if self.has_panorama():
            return self.panorama.levels
        return self.faces[0].levels


def rough_reflection(
    toward_eye: Vector3, normal: Vector3, roughness: Float32
) -> Vector3:
    """Return the direction a rough surface reflects the camera's view:
    three.js's `getIBLRadiance`, which bends `reflected` toward the normal
    by the fourth power of the roughness.

    Mixing the reflection with the normal keeps a rough surface from
    gathering light from behind its own tangent plane, as three.js's
    comment says. Shared by both rasterizers.

    Args:
        toward_eye: Unit direction from the surface toward the camera.
        normal: The surface's unit normal.
        roughness: How rough the surface is, from zero to one.

    Returns:
        The unit direction to read the environment in.
    """
    return _bent_look(reflected(toward_eye, normal), normal, roughness)


def rough_retro_reflection(
    toward_eye: Vector3, normal: Vector3, roughness: Float32
) -> Vector3:
    """Return the direction a rough retroreflective surface is lit from:
    three.js's `getIBLRetroRadiance`, the view itself, bent toward the
    normal as `rough_reflection` bends the mirrored one.

    A retroreflective lobe sends light back to where it came from, so what
    reaches the eye came from the eye's side. Shared by both rasterizers.

    Args:
        toward_eye: Unit direction from the surface toward the camera.
        normal: The surface's unit normal.
        roughness: How rough the surface is, from zero to one.

    Returns:
        The unit direction to read the environment in.
    """
    return _bent_look(toward_eye, normal, roughness)


def _bent_look(look: Vector3, normal: Vector3, roughness: Float32) -> Vector3:
    """Return a direction mixed toward the normal by the fourth power of a
    roughness, unit length again."""
    var square = roughness * roughness
    var bent = mix_delta3(look, normal, square * square)
    if bent.length() != 0:
        bent.normalize()
    return bent


def reflection_level(roughness: Float32, levels: Int) -> Float32:
    """Return how far down a cube's chain a roughness reads.

    Linear in the roughness, from the full size at zero to the coarsest
    level at one, where each face is one texel: the average of everything
    that face sees, which is what a chalky surface reflects. Shared by
    both rasterizers.

    An approximation, and the contract it keeps is monotonic: the same
    direction read at a rising roughness moves steadily from the texel
    it lands on toward its face's average. What three.js's PMREM holds
    at each roughness is the environment weighted by the GGX lobe of that
    roughness, which a mip chain's box average is not. A prefiltered
    chain can replace the mip chain here without the callers changing.

    Args:
        roughness: How rough the surface is, from zero to one.
        levels: How many levels the cube's faces hold.

    Returns:
        The fractional level, zero for a chain of one.
    """
    return roughness * Float32(levels - 1)


def equirect_uv(direction: Vector3) -> Vector2:
    """Return where a direction lands on an equirectangular image:
    three.js's `equirectUv`.

    Longitude across and latitude up. `u` is the angle around the y axis,
    measured from positive x toward positive z, a half at positive x; `v`
    is the height above the horizon, zero straight down and one straight
    up, counting up as every texture coordinate here does, so the top row
    of a panorama is the sky.

        u = atan2(z, x) / (2 pi) + 0.5
        v = asin(y) / pi + 0.5

    Args:
        direction: Any vector; it is normalized first, as three.js's
            caller normalizes it. The zero vector reads the middle.

    Returns:
        The coordinate, inside the unit square.
    """
    var unit = direction
    if direction.is_finite():
        unit.normalize()
    else:
        var magnitude = direction.length()
        unit = Vector3(
            direction.x / magnitude,
            direction.y / magnitude,
            direction.z / magnitude,
        )
    if unit == Vector3(0, 0, 0):
        return Vector2(0.5, 0.5)
    # Clamped as three.js clamps: a unit vector's y is within one bar a
    # rounding, and `asin` of a hair past one is NaN.
    var up = clamp_unit(unit.y)
    return Vector2(
        atan2_float32(unit.z, unit.x) / (2 * Float32(pi)) + 0.5,
        asin(up) / Float32(pi) + 0.5,
    )


def face_direction(face: Int, x: Int, y: Int, size: Int) -> Vector3:
    """Return the direction through the center of one texel of a face.

    The inverse of `face_uv`: the texel's center as a coordinate, `v`
    counting up from the bottom row, then the point that coordinate names
    on the plane one unit out along `face_forward`. A face above 2^23
    measures that center in `Float64`.

    Args:
        face: `POSITIVE_X` through `NEGATIVE_Z`.
        x: Column, from the left.
        y: Row, from the top.
        size: The face's width and height in texels.

    Returns:
        The direction, not normalized; `face_uv` of it is the texel's
        center.
    """
    var forward = face_forward(face)
    var up = face_up(face)
    var right = forward
    right.cross(up)
    # A `Float32` face above 2^23 cannot add the half that marks a texel
    # center, so the last texel reads as the edge. A smaller face keeps
    # the `Float32` quotient.
    var across: Float32
    var upward: Float32
    if size > 8388608:
        across = Float32((Float64(x) + 0.5) / Float64(size) * 2 - 1)
        upward = Float32(1 - (Float64(y) + 0.5) / Float64(size) * 2)
    else:
        across = (Float32(x) + 0.5) / Float32(size) * 2 - 1
        upward = 1 - (Float32(y) + 0.5) / Float32(size) * 2
    return forward + right * across + up * upward


def require_equirect_texels(image: Texture) raises:
    """Refuse an equirectangular image that holds no texels.

    Nothing. The call returns when the image holds texels.

    Args:
        image: The panorama.

    Raises:
        Error: If the image is blank.
    """
    if image.is_blank():
        raise Error("An equirectangular image must hold texels")


def cube_from_equirectangular(
    image: Texture,
    size: Optional[Int] = None,
    mipmapped: Optional[Bool] = None,
) raises -> CubeTexture:
    """Return the cube texture an equirectangular image makes: three.js's
    `WebGLCubeRenderTarget.fromEquirectangularTexture`.

    What three.js does behind `texture.mapping =
    EquirectangularReflectionMapping` when the texture becomes a
    background or an environment, done here once and handed back: add the
    cube to the assets and name it as `cube_background` or `env_map`, as
    any cube is named.

    Each face texel reads the panorama at `equirect_uv` of the direction
    through its center, through the panorama's own filter at its full
    size, as three.js reads it with the chain switched off to keep the
    poles sharp. The faces keep the panorama's texel type, color space,
    filter and alpha mode, as three.js's target copies them: a float
    panorama gives float faces with its light above one intact, and a
    byte one gives bytes encoded back in its own color space.

    Args:
        image: The panorama, twice as wide as it is tall by convention;
            any size is read.
        size: Each face's width and height in texels. The panorama's
            height by default, as three.js sizes the cube.
        mipmapped: Build each face's chain, which a rough surface reads.
            Whether the panorama has one by default, as three.js copies
            `generateMipmaps`.

    Returns:
        The cube texture, its faces wrapped `CLAMP`.

    Raises:
        Error: If the panorama is blank or refused by `Texture.validate`,
            or the size is not positive.
    """
    image.validate()
    require_equirect_texels(image)
    var edge = size.or_else(image.height)
    require_positive(edge, "A cube's faces must be at least one texel across")
    var chained = mipmapped.or_else(image.levels > 1)
    var faces = List[Texture]()
    for face in range(FACE_COUNT):  # pragma: no branch
        var floats = List[Float32]()
        var bytes = List[UInt8]()
        for y in range(edge):  # pragma: no branch
            for x in range(edge):  # pragma: no branch
                var place = equirect_uv(face_direction(face, x, y, edge))
                var color = image.sample(place.x, place.y)
                if image.texel_type == FLOAT_TYPE:
                    append_float_color(floats, color)
                    continue
                var stored = color.quantize()
                if image.color_space == SRGB:
                    stored = color.encode()
                append_color(bytes, stored)
        if image.texel_type == FLOAT_TYPE:
            faces.append(
                float_texture(
                    edge,
                    edge,
                    floats^,
                    CLAMP,
                    image.mag_filter,
                    chained,
                    image.alpha,
                )
            )
        else:
            faces.append(
                Texture(
                    edge,
                    edge,
                    bytes^,
                    CLAMP,
                    image.mag_filter,
                    image.color_space,
                    chained,
                    image.alpha,
                )
            )
    return CubeTexture(faces^)


def validate_cube_uv(image: Texture) raises:
    """Refuse an image a PMREM sampler could not read as a cube UV layout.

    Asked by `CubeTexture.validate`, and so again on the way to the device.

    Raises:
        Error: If `Texture.validate` refuses the image; it does not hold
            floats, is not `CLAMP` on both axes and `BILINEAR`, holds a mip
            chain, or has no `flip_y`; or
            its height is not `cube_uv_height` of a sharpest copy of eight
            texels or more, or its width is not `cube_uv_width` of that.
    """
    image.validate()
    if image.texel_type != FLOAT_TYPE:
        raise Error("A PMREM's cube UV image holds floats")
    if image.wrap_s != CLAMP or image.wrap_t != CLAMP:
        raise Error("A PMREM's cube UV image is CLAMP on both axes")
    if image.mag_filter != BILINEAR or image.levels != 1:
        raise Error("A PMREM's cube UV image is BILINEAR, with no mip chain")
    if not image.flip_y:
        raise Error(
            "A PMREM's cube UV image counts its rows up from the bottom:"
            " flip_y is set"
        )
    var lod_max = cube_uv_lod_max(image.height)
    if image.height != cube_uv_height(lod_max):
        raise Error(
            "A PMREM's cube UV image is as tall as two tiles of every copy,"
            " from a power of two down to eight texels"
        )
    if image.width != cube_uv_width(lod_max):
        raise Error("A PMREM's cube UV image is three tiles wide")


def validate_cube_blur(image: Texture) raises:
    """Refuse an image that `sample_cube_blur` could not read.

    Raises:
        Error: If `Texture.validate` refuses the image; it does not hold
            floats, or has no `flip_y`; or it is not three square tiles
            wide and two tall, each of one texel or more and a border.
    """
    image.validate()
    if image.texel_type != FLOAT_TYPE or not image.flip_y:
        raise Error(
            "A blurred background holds floats and counts its rows up from"
            " the bottom"
        )
    if image.height < 6 or image.width * 2 != image.height * 3:
        raise Error("A blurred background is three tiles wide and two tall")


def require_cube_images(count: Int) raises:
    """Refuse a cube that is not built from six images.

    Nothing. The call returns when there are six images.

    Args:
        count: How many images were given.

    Raises:
        Error: If the count is not six.
    """
    if count != FACE_COUNT:
        raise Error("A cube texture is built from exactly six images")


def cube_texture_from(
    images: List[DecodedImage],
    layout: CubeLayout = SEEN_FROM_INSIDE,
    filter: Filter = BILINEAR,
    color_space: Optional[ColorSpace] = None,
    mipmapped: Bool = False,
    alpha: Alpha = COVERAGE,
) raises -> CubeTexture:
    """Return a cube texture holding six decoded images, three.js's
    `CubeTextureLoader.load` of six files.

    Each image becomes one face, wrapped `CLAMP`, in `POSITIVE_X` through
    `NEGATIVE_Z` order. Under `SEEN_FROM_OUTSIDE` the first two images
    trade places on the way in, which turns three.js's layout for six
    image files into the camera's own; see the module docstring.

    The color space comes from each file unless one is given, as
    `texture_from` reads it, and a file whose space cannot be interpreted
    is refused for the same reason.

    Args:
        images: Six decoded images, all square and all one size.
        layout: `SEEN_FROM_INSIDE` if each image is what a camera at the
            center sees along its own axis, `SEEN_FROM_OUTSIDE` if the px
            image is the view along -x and the nx image the view along +x,
            as three.js's `CubeTextureLoader` reads them.
        filter: `NEAREST` or `BILINEAR`, for every face.
        color_space: `SRGB` or `LINEAR` to override what the files declare,
            or nothing to use it.
        mipmapped: Build each face's chain of halved copies. Off by
            default: a cube is read at its full size, so a chain costs a
            third more memory and is never read.
        alpha: `COVERAGE` or `IGNORED`, for every face; see `render.texture`.

    Returns:
        The cube texture.

    Raises:
        Error: If there are not six images, the layout is neither named
            value, a file's declared color space could not be interpreted
            and none was given, or the faces are refused by
            `CubeTexture.validate`.
    """
    require_cube_images(len(images))
    require_cube_layout(layout)
    var faces = List[Texture]()
    for index in range(FACE_COUNT):  # pragma: no branch
        var source = cube_image_index(index, layout == SEEN_FROM_OUTSIDE)
        ref image = images[source]
        var space = color_space.or_else(image.color_space)
        require_known_color_space(space)
        faces.append(
            Texture(
                image.width,
                image.height,
                image.pixels.copy(),
                CLAMP,
                filter,
                space,
                mipmapped,
                alpha,
            )
        )
    return CubeTexture(faces^)


def cube_texture_of(
    images: List[Framebuffer],
    filter: Filter = BILINEAR,
    mipmapped: Bool = False,
    alpha: Alpha = COVERAGE,
) raises -> CubeTexture:
    """Return a cube texture holding six rendered images, three.js's
    `WebGLCubeRenderTarget.texture`.

    What `Renderer.render_cube` returns: each image is one face, as a
    `CubeCamera` rendered it, stored `SRGB` as `texture_of` stores a render
    and wrapped `CLAMP`. Nothing is swapped: a render is already the
    camera's own view along each axis.

    Args:
        images: Six rendered images, all square and all one size, in
            `POSITIVE_X` through `NEGATIVE_Z` order.
        filter: `NEAREST` or `BILINEAR`, for every face.
        mipmapped: Build each face's chain of halved copies. Off by
            default, as `cube_texture_from` leaves it.
        alpha: `COVERAGE` or `IGNORED`, for every face; see `texture_of`.

    Returns:
        The cube texture.

    Raises:
        Error: If there are not six images, or the faces are refused by
            `CubeTexture.validate`.
    """
    require_cube_images(len(images))
    var faces = List[Texture]()
    for index in range(FACE_COUNT):  # pragma: no branch
        ref image = images[index]
        faces.append(
            Texture(
                image.width,
                image.height,
                image.pixels.copy(),
                CLAMP,
                filter,
                SRGB,
                mipmapped,
                alpha,
            )
        )
    return CubeTexture(faces^)


def cube_of_panorama(
    image: Texture, size: Optional[Int] = None
) raises -> CubeTexture:
    """Return the environment an equirectangular panorama makes, which
    every reader but a PMREM samples directly: three.js's texture with
    `mapping = EquirectangularReflectionMapping` named as an env map, a
    background or an environment.

    The cube holds the panorama and reads it at `equirect_uv` of each
    direction, as three.js's `equirectUv` reads it, so nothing is
    resampled. It also holds `cube_from_equirectangular`'s six faces, for
    the readers that walk a cube's texels -- a light probe, an exporter --
    and `render.pmrem.pmrem_from_cube` prefilters it from the panorama.
    Its mapping is the panorama's, so a panorama with
    `EQUIRECTANGULAR_REFRACTION_MAPPING` is read along the refracted view.

    Args:
        image: The panorama, its `mapping` one of the two equirectangular
            ones.
        size: Each face's width and height, as `cube_from_equirectangular`
            takes it. The panorama's height by default.

    Returns:
        The cube texture.

    Raises:
        Error: If the panorama's mapping is not equirectangular, or
            `cube_from_equirectangular` refuses it.
    """
    if not image.mapping.is_equirectangular():
        raise Error(
            "A panorama read by direction has an equirectangular mapping"
        )
    var cube = cube_from_equirectangular(image, size)
    cube.panorama = Texture(copy=image)
    cube.mapping = image.mapping
    cube.validate()
    return cube^
