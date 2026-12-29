# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Turn the strokes of a drawing into a geometry of line segments.

`strokes_geometry` returns a `BufferGeometry` with two points for each
stroke. A `Line` with the `SEGMENTS` mode draws it. Positions are in
meters. The caller gives the length of one drawing unit, and
`unit_length` returns it for a drawing that names its unit.

Each point has the color of its stroke, from `index_color` of the
`palette` module. Colors are linear.
"""

from core.buffer_attribute import BufferAttribute
from core.buffer_geometry import COLOR, POSITION, BufferGeometry
from extensions.drafting.drawing import Drawing
from extensions.drafting.ids import (
    DrawingUnit,
    UNITLESS,
    require_drawing_unit,
    require_layer,
)
from extensions.drafting.palette import index_color
from extensions.drafting.strokes import Stroke
from units.si import Length64, LengthUnit64

# A meter with a Float64 scale.
comptime METER64 = LengthUnit64(1.0, "m")


def unit_length(unit: DrawingUnit) raises -> Length64:
    """Return the length of one drawing unit.

    Args:
        unit: The unit.

    Returns:
        The length.

    Raises:
        Error: If the unit is not valid, or it is `UNITLESS`.
    """
    require_drawing_unit(unit)
    if unit == UNITLESS:
        raise Error("A unitless drawing has no length for its unit")
    var meters: List[Float64] = [0.0, 0.0254, 0.3048, 0.001, 0.01, 1.0]
    return Length64(meters[unit.value], METER64)


def strokes_geometry(
    strokes: List[Stroke], drawing: Drawing, unit: Length64
) raises -> BufferGeometry:
    """Return the line segments of a list of strokes.

    Args:
        strokes: The strokes.
        drawing: The drawing that the strokes came from. It gives the
            color of each layer.
        unit: The length of one drawing unit.

    Returns:
        A geometry with a position and a color for the two ends of each
        stroke, in the order of the strokes.

    Raises:
        Error: If the unit is not above zero, or a stroke names a layer
            that is not a layer of the drawing.
    """
    var scale = unit.to(METER64)
    if not scale > 0.0:
        raise Error("A drawing unit must have a length above zero")
    var positions = List[Float32]()
    var colors = List[Float32]()
    for index in range(len(strokes)):
        ref stroke = strokes[index]
        require_layer(stroke.layer, len(drawing.layers))
        var color = index_color(stroke.color)
        positions.extend(
            [
                Float32(stroke.a.x * scale),
                Float32(stroke.a.y * scale),
                Float32(stroke.a.z * scale),
                Float32(stroke.b.x * scale),
                Float32(stroke.b.y * scale),
                Float32(stroke.b.z * scale),
            ]
        )
        colors.extend(
            [color[0], color[1], color[2], color[0], color[1], color[2]]
        )
    var geometry = BufferGeometry()
    geometry.set_attribute(String(POSITION), BufferAttribute(positions^, 3))
    geometry.set_attribute(String(COLOR), BufferAttribute(colors^, 3))
    return geometry^
