# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""What the Collada and FBX loaders share: a node set from a matrix, a
color read as authored, a texture read from an image file, and a
default material remembered by name.

Both formats describe a node's transform as a matrix, one built from a
list of steps. three.js keeps the matrix and splits it into a position,
a rotation and a scale with `Matrix4.decompose`, and a node here holds
the same three, so `decompose_onto` is that split. `compose` is the other
way, three.js's `Matrix4.compose`: what the node's matrix is once the
split is put back together, which drops any shear the matrix had.

## Numerical range correction

Finite norm-dependent directions and lengths use scale-safe arithmetic.
Extreme finite results can differ from direct three.js r180 arithmetic.
See `docs/wiki/Norm-consumers.md` for the changed operations, retained
limits, and explicit zero and nonfinite rules.
"""

from math.quaternion import Quaternion
from math.vector3 import Vector3, vector3_from_float64

from math.finite import unit_finite

from core.assets import Assets
from core.object3d import Object3D
from materials.material import Material, MaterialId
from loaders.image_file import decode_image
from math.matrix4 import Matrix4
from render.color_spaces import linear_to_srgb_three
from render.framebuffer import Color, FloatColor
from render.srgb import ColorSpace
from render.texture import Alpha, BILINEAR, Texture, Wrap, texture_from
from std.pathlib import Path


def decompose_onto(mut node: Object3D, matrix: Matrix4, what: String) raises:
    """Set a node's position, rotation and scale from a matrix, as
    three.js's `Matrix4.decompose` splits it.

    The scale is each column's length, the first negated when the
    determinant is negative. The rotation is what is left once each
    column is divided by its scale. The position is the last column.

    Args:
        node: The node to set.
        matrix: The transform relative to the node's parent.
        what: The format, to begin the error with.

    Raises:
        Error: If an entry is not finite, or the matrix flattens an axis,
            where three.js would divide by zero.
    """
    if not matrix.is_finite():
        raise Error(what + ": a node matrix that is not finite")
    var sx = matrix.column_length(0)
    var sy = matrix.column_length(1)
    var sz = matrix.column_length(2)
    if sx == 0 or sy == 0 or sz == 0:
        raise Error(what + ": a node matrix that flattens an axis")
    var position = Vector3(0, 0, 0)
    var rotation = Quaternion.identity()
    var scale = Vector3(0, 0, 0)
    matrix.decompose(position, rotation, scale)
    node.set_position(position.x, position.y, position.z)
    node.set_quaternion(rotation)
    node.set_scale(scale.x, scale.y, scale.z)


def compose(node: Object3D) -> Matrix4:
    """Return the matrix a node's position, rotation and scale make,
    three.js's `Matrix4.compose`.

    Args:
        node: The node.

    Returns:
        Translation times rotation times scale.
    """
    var matrix = node.quaternion.to_matrix()
    ref e = matrix.elements
    for row in range(3):  # pragma: no branch
        e[row] *= node.scale.x
        e[4 + row] *= node.scale.y
        e[8 + row] *= node.scale.z
    e[12] = node.position.x
    e[13] = node.position.y
    e[14] = node.position.z
    return matrix^


def authored_color(
    r: Float64, g: Float64, b: Float64, what: String
) raises -> Color:
    """Return the eight-bit color three numbers name, as authored in sRGB.

    Both formats write a color as numbers from zero to one in sRGB, and
    three.js reads them with `ColorManagement.colorSpaceToWorking` from
    sRGB. A `Color` here holds a color as authored, so the numbers are
    rounded to bytes and not decoded.

    Args:
        r: Red, from zero to one.
        g: Green, from zero to one.
        b: Blue, from zero to one.
        what: The format, to begin the error with.

    Returns:
        The nearest eight-bit color.

    Raises:
        Error: If a number is not finite or is outside zero to one.
    """
    _require_unit(r, g, b, what)
    var linear = vector3_from_float64(r, g, b)
    return FloatColor(linear.x, linear.y, linear.z, 1).quantize()


def color_from_linear(
    r: Float64, g: Float64, b: Float64, what: String
) raises -> Color:
    """Return the eight-bit color three linear numbers name, as three.js's
    `setRGB` with `LinearSRGBColorSpace` reads them.

    Args:
        r: Red, from zero to one.
        g: Green, from zero to one.
        b: Blue, from zero to one.
        what: The format, to begin the error with.

    Returns:
        The nearest eight-bit color, in sRGB.

    Raises:
        Error: If a number is not finite or is outside zero to one.
    """
    _require_unit(r, g, b, what)
    return authored_color(
        min(linear_to_srgb_three(r), 1),
        min(linear_to_srgb_three(g), 1),
        min(linear_to_srgb_three(b), 1),
        what,
    )


def _require_unit(r: Float64, g: Float64, b: Float64, what: String) raises:
    """Refuse a color with a channel that is not from zero to one.

    Args:
        r: Red.
        g: Green.
        b: Blue.
        what: The format, to begin the error with.

    Raises:
        Error: If a number is not finite or is outside zero to one.
    """
    for channel in [r, g, b]:  # pragma: no branch
        if not unit_finite(Float64(channel)):
            raise Error(
                what
                + ": a color channel must be from zero to one, not "
                + String(channel)
            )


def texture_from_bytes(
    bytes: List[UInt8], space: ColorSpace, wrap: Wrap, alpha: Alpha
) raises -> Texture:
    """Return a texture decoded from a PNG, a JPEG or a TGA file's bytes.

    The texture repeats or clamps as asked, filters bilinearly and reads
    a mipmap chain, which is what three.js's `TextureLoader` gives.

    Args:
        bytes: The image file.
        space: `SRGB` for a color map, `LINEAR` for a data map.
        wrap: How coordinates outside the unit square are resolved.
        alpha: `COVERAGE` for a color map whose alpha cuts the surface,
            `IGNORED` for any other.

    Returns:
        The texture.

    Raises:
        Error: If the bytes are not an image `decode_image` reads.
    """
    return texture_from(decode_image(bytes), wrap, BILINEAR, space, True, alpha)


def texture_from_file(
    path: String, space: ColorSpace, wrap: Wrap, alpha: Alpha
) raises -> Texture:
    """Return a texture read from an image file.

    Args:
        path: The file.
        space: `SRGB` for a color map, `LINEAR` for a data map.
        wrap: How coordinates outside the unit square are resolved.
        alpha: `COVERAGE` for a color map whose alpha cuts the surface,
            `IGNORED` for any other.

    Returns:
        The texture.

    Raises:
        Error: If the file cannot be read or is not an image
            `decode_image` reads.
    """
    return texture_from_bytes(Path(path).read_bytes(), space, wrap, alpha)


def remember_material(
    mut defaults: Dict[String, MaterialId],
    key: String,
    material: Material,
    mut assets: Assets,
) -> MaterialId:
    """Return the material stored for `key`, making it the first time.

    Args:
        defaults: The names already made.
        key: The name.
        material: The material to store the first time.
        assets: The scene's materials.

    Returns:
        The stored id.
    """
    if key not in defaults:
        defaults[key] = assets.materials.add(material)
    return defaults.get(key, MaterialId(0))
