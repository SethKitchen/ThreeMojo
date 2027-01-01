# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Move, turn, scale and mirror the entities of a drawing.

Each edit is a `Placement`. `move_placement`, `turn_placement`,
`scale_placement` and `mirror_placement` make one, and `Placement.then`
joins two. `placed_entity` returns the image of an entity.

A placement must keep shapes: it can move, turn, mirror and scale all
three axes by one factor. Then a circle stays a circle. A mirror keeps
text readable unless `mirr_text` is set: it then reverses the letters.
"""

from extensions.drafting.drawing import Attachment, Entity, ocs_to_wcs
from extensions.drafting.ids import (
    ARC_ENTITY,
    CIRCLE_ENTITY,
    ELLIPSE_ENTITY,
    ENDLESS_ENTITY,
    INSERT_ENTITY,
    RAY_ENTITY,
    TEXT_ENTITY,
    require_entity_kind,
)
from extensions.drafting.strokes import Placement
from extensions.sdf.vector import V3, dot, normalize, v3
from std.math import atan2, cos, pi, sin, sqrt
from units.si import Angle64, RADIAN


def move_placement(by: V3) -> Placement:
    """Return the placement that moves each point by a vector.

    Args:
        by: The vector, in drawing units.

    Returns:
        The placement.
    """
    return Placement(1.0, 0.0, 0.0, 1.0, 1.0, by.x, by.y, by.z)


def turn_placement(center: V3, angle: Angle64) -> Placement:
    """Return the placement that turns each point about a center.

    Args:
        center: The point that does not move.
        angle: The angle about the z axis. Counterclockwise is positive.

    Returns:
        The placement.
    """
    var c = cos(angle.to(RADIAN))
    var s = sin(angle.to(RADIAN))
    return Placement(
        c,
        -s,
        s,
        c,
        1.0,
        center.x - c * center.x + s * center.y,
        center.y - s * center.x - c * center.y,
        0.0,
    )


def scale_placement(center: V3, factor: Float64) raises -> Placement:
    """Return the placement that scales each point about a center.

    Args:
        center: The point that does not move.
        factor: The factor for all three axes.

    Returns:
        The placement.

    Raises:
        Error: If the factor is not above zero.
    """
    if not factor > 0.0:
        raise Error("A scale factor must be above zero")
    var rest = 1.0 - factor
    return Placement(
        factor,
        0.0,
        0.0,
        factor,
        factor,
        rest * center.x,
        rest * center.y,
        rest * center.z,
    )


def mirror_placement(a: V3, b: V3) raises -> Placement:
    """Return the placement that mirrors each point across a line.

    Args:
        a: A point of the line.
        b: Another point of the line. The z of both has no effect.

    Returns:
        The placement.

    Raises:
        Error: If the two points are at one place in the plane.
    """
    var dx = b.x - a.x
    var dy = b.y - a.y
    var size = dx * dx + dy * dy
    if not size > 0.0:
        raise Error("A mirror line needs two different points")
    var c = (dx * dx - dy * dy) / size
    var s = 2.0 * dx * dy / size
    return Placement(
        c,
        s,
        s,
        -c,
        1.0,
        a.x - c * a.x - s * a.y,
        a.y - s * a.x + c * a.y,
        0.0,
    )


def _direction(place: Placement, p: V3) -> V3:
    """Apply only the linear part of a placement."""
    return v3(
        place.xx * p.x + place.xy * p.y,
        place.yx * p.x + place.yy * p.y,
        place.zz * p.z,
    )


def _move_reference(
    mut frame: Attachment,
    place: Placement,
    factor: Float64,
    side: Float64,
):
    """Move the source frame with its outline. Keep local clip points fixed."""
    if frame.raster():
        frame.origin = place.apply(frame.origin)
        frame.u = _direction(place, frame.u)
        frame.v = _direction(place, frame.v)
        return
    var angle = frame.rotation.to(RADIAN)
    var origin = place.apply(ocs_to_wcs(frame.origin, frame.normal))
    var along = _direction(
        place, ocs_to_wcs(v3(cos(angle), sin(angle), 0), frame.normal)
    )
    var normal = normalize(
        _direction(place, ocs_to_wcs(v3(0, 0, 1), frame.normal))
    )
    var x = ocs_to_wcs(v3(1, 0, 0), normal)
    var y = ocs_to_wcs(v3(0, 1, 0), normal)
    frame.origin = v3(dot(origin, x), dot(origin, y), dot(origin, normal))
    frame.normal = normal
    frame.rotation = Angle64(atan2(dot(along, y), dot(along, x)), RADIAN)
    frame.scale = v3(
        factor * frame.scale.x,
        side * factor * frame.scale.y,
        factor * frame.scale.z,
    )


def placed_entity(
    entity: Entity, place: Placement, mirr_text: Bool = False
) raises -> Entity:
    """Return the image of an entity under a placement.

    Args:
        entity: The entity.
        place: The placement. It must keep shapes.
        mirr_text: Whether a mirror reverses the letters of a text.

    Returns:
        The image, on the same layer.

    Raises:
        Error: If the entity's kind is not valid, or the placement does
            not scale the three axes by one factor above zero.
    """
    require_entity_kind(entity.kind)
    var factor = sqrt(place.xx * place.xx + place.yx * place.yx)
    var mirrored = place.xx * place.yy - place.xy * place.yx < 0.0
    var side = -1.0 if mirrored else 1.0
    # The second axis of a shape is the first axis turned a quarter turn.
    var error = (
        abs(place.xy + side * place.yx)
        + abs(place.yy - side * place.xx)
        + abs(place.zz - factor)
    )
    if not factor > 0.0 or not error <= 1.0e-9 * factor:
        raise Error("An edit must scale the three axes by one factor")
    var turn = atan2(place.yx, place.xx)
    var out = entity.copy()
    if out.attachment:
        _move_reference(out.attachment.value(), place, factor, side)
    if out.mesh:
        # Vertices not used by any face still belong to the control mesh.
        ref vertices = out.mesh.value().vertices
        for i in range(len(vertices)):
            vertices[i] = place.apply(vertices[i])
    for index in range(len(out.points)):
        out.points[index] = place.apply(entity.points[index])
    for index in range(len(out.seeds)):
        out.seeds[index] = place.apply(entity.seeds[index])
    for index in range(len(out.bulges)):
        out.bulges[index] = side * entity.bulges[index]
    for index in range(len(out.start_widths)):
        out.start_widths[index] = factor * entity.start_widths[index]
    for index in range(len(out.end_widths)):
        out.end_widths[index] = factor * entity.end_widths[index]
    out.thickness = factor * entity.thickness
    var start = entity.start.to(RADIAN)
    var end = entity.end.to(RADIAN)
    if entity.kind == CIRCLE_ENTITY or entity.kind == ARC_ENTITY:
        out.radius = factor * entity.radius
    if entity.kind == ARC_ENTITY:
        # A mirror changes the direction, so the two ends change places.
        out.start = Angle64(turn + (-end if mirrored else start), RADIAN)
        out.end = Angle64(turn + (-start if mirrored else end), RADIAN)
    elif (
        entity.kind == ELLIPSE_ENTITY
        or entity.kind == RAY_ENTITY
        or entity.kind == ENDLESS_ENTITY
    ):
        # The second point is a vector, so the move has no effect on it.
        var origin = place.apply(v3(0.0, 0.0, 0.0))
        out.points[1] = v3(
            out.points[1].x - origin.x,
            out.points[1].y - origin.y,
            out.points[1].z - origin.z,
        )
        if mirrored and entity.kind == ELLIPSE_ENTITY:
            out.start = Angle64(2.0 * pi - end, RADIAN)
            out.end = Angle64(2.0 * pi - start, RADIAN)
    elif entity.kind == TEXT_ENTITY:
        out.radius = factor * entity.radius
        out.wrap = factor * entity.wrap
        out.start = Angle64(turn + side * start, RADIAN)
        if mirrored and mirr_text:
            out.backward = not entity.backward
    elif entity.kind == INSERT_ENTITY:
        out.start = Angle64(turn + side * start, RADIAN)
        out.scale = v3(
            factor * entity.scale.x,
            side * factor * entity.scale.y,
            factor * entity.scale.z,
        )
        out.column_step = factor * entity.column_step
        out.row_step = side * factor * entity.row_step
    var zero = place.apply(v3(0.0, 0.0, 0.0))
    for index in range(len(out.pattern)):
        ref line = out.pattern[index]
        line.angle = Angle64(turn + side * line.angle.to(RADIAN), RADIAN)
        line.base = place.apply(line.base)
        var step = place.apply(line.step)
        line.step = v3(step.x - zero.x, step.y - zero.y, 0.0)
        for part in range(len(line.dashes)):
            line.dashes[part] *= factor
    for index in range(len(out.measure_points)):
        out.measure_points[index] = place.apply(out.measure_points[index])
    for index in range(len(out.attributes)):
        ref attribute = out.attributes[index]
        attribute.at = place.apply(attribute.at)
        attribute.height *= factor
        attribute.rotation = Angle64(
            turn + side * attribute.rotation.to(RADIAN), RADIAN
        )
    return out^
