# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Two directions across a normal: three.js r188's `orthonormalBasis`, from
`src/nodes/math/MathUtils.js`.

The basis comes from Duff et al., "Building an Orthonormal Basis,
Revisited". It has no normal at which it fails, and it needs no square
root.
"""

from math.vector3 import Vector3


def orthonormal_basis(normal: Vector3) -> Tuple[Vector3, Vector3]:
    """Return a tangent and a bitangent that make a right-handed frame with
    a normal: the first two columns of three.js's `orthonormalBasis`.

    Args:
        normal: The normal, unit length.

    Returns:
        The tangent and the bitangent, unit length.
    """
    var sign_z = Float32(1) if normal.z >= 0 else Float32(-1)
    var a = -1 / (sign_z + normal.z)
    var b = normal.x * normal.y * a
    return (
        Vector3(
            normal.x * normal.x * a * sign_z + 1,
            b * sign_z,
            -normal.x * sign_z,
        ),
        Vector3(b, normal.y * normal.y * a + sign_z, -normal.y),
    )
