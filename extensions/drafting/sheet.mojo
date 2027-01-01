# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Draw a sheet: its own entities, and the model in its viewports.

A sheet is the paper space of a drawing, or a block that a file keeps for
another sheet, such as `*Paper_Space0`. A viewport is a rectangle on the
sheet that shows a part of the model at a scale. `viewport_placement`
returns the map from the model to the sheet, and `clipped_strokes` cuts
strokes at a rectangle. `clipped_polygon` cuts strokes at a polygon.

A viewport that looks from above is drawn. A view from another direction
is not drawn. A viewport does not show a layer that it freezes.
"""

from extensions.drafting.drawing import Drawing, Viewport
from extensions.drafting.ids import BlockId, require_block
from extensions.drafting.strokes import (
    Placement,
    Stroke,
    drawing_strokes,
    entity_strokes,
)
from extensions.sdf.vector import V3, lerp
from std.math import cos, sin
from units.si import RADIAN


def viewport_placement(viewport: Viewport) raises -> Placement:
    """Return the map from the model to the sheet of a viewport.

    Args:
        viewport: The viewport.

    Returns:
        The placement.

    Raises:
        Error: If the view is not from above, or its height is not above
            zero.
    """
    ref from_above = viewport.direction
    if from_above.x != 0.0 or from_above.y != 0.0 or not from_above.z > 0.0:
        raise Error("A viewport that does not look from above is not drawn")
    if not viewport.view_height > 0.0:
        raise Error("The view of a viewport must have a height")
    var scale = viewport.height / viewport.view_height
    var c = scale * cos(viewport.twist.to(RADIAN))
    var s = scale * sin(viewport.twist.to(RADIAN))
    ref target = viewport.target
    return Placement(
        c,
        -s,
        s,
        c,
        scale,
        viewport.center.x
        - scale * viewport.middle.x
        - c * target.x
        + s * target.y,
        viewport.center.y
        - scale * viewport.middle.y
        - s * target.x
        - c * target.y,
        viewport.center.z - scale * target.z,
    )


def _cut(p: Float64, d: Float64, mut low: Float64, mut high: Float64) -> Bool:
    """Narrow a range of a stroke to where `p + d * t` is above zero.

    Returns False when no part is left.
    """
    if d == 0.0:
        return p >= 0.0
    var t = -p / d
    if d > 0.0:
        low = max(low, t)
    else:
        high = min(high, t)
    return low <= high


def clipped_strokes(
    strokes: List[Stroke], center: V3, width: Float64, height: Float64
) -> List[Stroke]:
    """Return the parts of strokes that are inside a rectangle.

    Args:
        strokes: The strokes.
        center: The center of the rectangle.
        width: The width of the rectangle.
        height: The height of the rectangle.

    Returns:
        The strokes that have a part inside, cut at the sides.
    """
    var out = List[Stroke]()
    for index in range(len(strokes)):
        ref stroke = strokes[index]
        var x = stroke.a.x - center.x
        var y = stroke.a.y - center.y
        var dx = stroke.b.x - stroke.a.x
        var dy = stroke.b.y - stroke.a.y
        var low = 0.0
        var high = 1.0
        if not _cut(0.5 * width + x, dx, low, high):
            continue
        if not _cut(0.5 * width - x, -dx, low, high):
            continue
        if not _cut(0.5 * height + y, dy, low, high):
            continue
        if not _cut(0.5 * height - y, -dy, low, high):
            continue
        var part = stroke.copy()
        if low > 0.0:
            part.a = lerp(stroke.a, stroke.b, low)
        if high < 1.0:
            part.b = lerp(stroke.a, stroke.b, high)
        out.append(part^)
    return out^


def _inside(point: V3, polygon: List[V3]) -> Bool:
    """Return whether a point is inside a polygon."""
    var odd = False
    var last = len(polygon) - 1
    for index in range(len(polygon)):  # pragma: no branch
        var a = polygon[index]
        var b = polygon[last]
        if (
            min(a.x, b.x) <= point.x <= max(a.x, b.x)
            and min(a.y, b.y) <= point.y <= max(a.y, b.y)
            and (b.x - a.x) * (point.y - a.y) == (b.y - a.y) * (point.x - a.x)
        ):
            return True
        if (a.y > point.y) != (b.y > point.y):
            var x = a.x + (point.y - a.y) * (b.x - a.x) / (b.y - a.y)
            if point.x < x:
                odd = not odd
        last = index
    return odd


def _hit(a: V3, b: V3, c: V3, d: V3) -> Float64:
    """Return the place of the hit of two segments on the first, or minus one.
    """
    var dx = b.x - a.x
    var dy = b.y - a.y
    var ex = d.x - c.x
    var ey = d.y - c.y
    var den = dx * ey - dy * ex
    if den == 0.0:
        return -1.0
    var t = ((c.x - a.x) * ey - (c.y - a.y) * ex) / den
    var u = ((c.x - a.x) * dy - (c.y - a.y) * dx) / den
    if t < 0.0 or t > 1.0 or u < 0.0 or u > 1.0:
        return -1.0
    return t


def clipped_polygon(
    strokes: List[Stroke], polygon: List[V3], inverted: Bool = False
) -> List[Stroke]:
    """Return the parts of strokes that are inside a polygon.

    Args:
        strokes: The strokes.
        polygon: The vertices of the clip.
        inverted: Keep the parts outside the polygon instead.

    Returns:
        The strokes that have a part inside, cut at the sides.
    """
    var out = List[Stroke]()
    if len(polygon) < 3:
        return out^
    for index in range(len(strokes)):
        ref stroke = strokes[index]
        var cuts = List[Float64]()
        cuts.append(0.0)
        cuts.append(1.0)
        var last = len(polygon) - 1
        for edge in range(len(polygon)):  # pragma: no branch
            var t = _hit(stroke.a, stroke.b, polygon[last], polygon[edge])
            if t > 0.0 and t < 1.0:
                cuts.append(t)
            last = edge
        for i in range(len(cuts)):  # pragma: no branch
            for j in range(i + 1, len(cuts)):
                if cuts[j] < cuts[i]:
                    var swap = cuts[i]
                    cuts[i] = cuts[j]
                    cuts[j] = swap
        for i in range(len(cuts) - 1):  # pragma: no branch
            if cuts[i + 1] - cuts[i] <= 1.0e-12:
                continue
            var mid = 0.5 * (cuts[i] + cuts[i + 1])
            var at = lerp(stroke.a, stroke.b, mid)
            if _inside(at, polygon) == inverted:
                continue
            var part = stroke.copy()
            part.a = lerp(stroke.a, stroke.b, cuts[i])
            part.b = lerp(stroke.a, stroke.b, cuts[i + 1])
            out.append(part^)
    return out^


def _add_views(
    mut out: List[Stroke],
    drawing: Drawing,
    viewports: List[Viewport],
    sagitta: Float64,
) raises:
    """Append the strokes of the model in each viewport of a sheet."""
    for index in range(len(viewports)):
        ref viewport = viewports[index]
        if viewport.whole:
            continue
        var place: Placement
        try:
            place = viewport_placement(viewport)
        except:
            continue
        # The sagitta is a distance on the sheet.
        var model = drawing_strokes(drawing, sagitta / place.zz)
        var shown = List[Stroke]()
        for stroke in range(len(model)):
            var hidden = False
            for layer in range(len(viewport.frozen)):
                if model[stroke].layer == viewport.frozen[layer]:
                    hidden = True
            if hidden:
                continue
            var moved = model[stroke].copy()
            moved.a = place.apply(moved.a)
            moved.b = place.apply(moved.b)
            shown.append(moved^)
        if len(viewport.clip) >= 3:
            out.extend(clipped_polygon(shown, viewport.clip))
        else:
            out.extend(
                clipped_strokes(
                    shown, viewport.center, viewport.width, viewport.height
                )
            )


def sheet_strokes(drawing: Drawing, sagitta: Float64) raises -> List[Stroke]:
    """Return the strokes of the paper space of a drawing.

    Args:
        drawing: The drawing.
        sagitta: The largest distance from a chord to its arc on the sheet.

    Returns:
        The strokes of the sheet, and then those of the model in each
        viewport that looks from above. Coordinates are those of the
        sheet.

    Raises:
        Error: If `drawing_strokes` refuses the drawing.
    """
    var out = entity_strokes(drawing, drawing.paper, sagitta)
    _add_views(out, drawing, drawing.viewports, sagitta)
    return out^


def block_sheet_strokes(
    drawing: Drawing, sheet: BlockId, sagitta: Float64
) raises -> List[Stroke]:
    """Return the strokes of a sheet that a file keeps in a block.

    Args:
        drawing: The drawing.
        sheet: The block, such as `*Paper_Space0`.
        sagitta: The largest distance from a chord to its arc on the sheet.

    Returns:
        The strokes, as in `sheet_strokes`.

    Raises:
        Error: If the block is not a block of the drawing, or
            `drawing_strokes` refuses the drawing.
    """
    require_block(sheet, len(drawing.blocks))
    ref block = drawing.blocks[sheet.value]
    var out = entity_strokes(drawing, block.entities, sagitta)
    _add_views(out, drawing, block.viewports, sagitta)
    return out^
