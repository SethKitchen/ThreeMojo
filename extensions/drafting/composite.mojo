# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Preserve the native record behind a group of editable drawing parts.

The entity header and the owner are always new. Only the supported
subclasses are retained. A pointer in a subclass must resolve to a
record in the output drawing. Proxy graphics and extension dictionaries
are not part of the saved subclass.
"""

from extensions.drafting.drawing import Entity
from extensions.drafting.ids import BlockId, EntityKind, TextAnchor, TextStyleId
from extensions.drafting.tags import DxfTag, put_tag, tag_integer, tag_number
from extensions.sdf.vector import V3, distance, lerp
from units.si import RADIAN


def _same(a: V3, b: V3) -> Bool:
    """Compare coordinates without a tolerance that could hide a small edit."""
    return a.x == b.x and a.y == b.y and a.z == b.z


struct _Part(Copyable, Movable):
    """The geometry and content of one projected part, without its style."""

    var kind: EntityKind
    var points: List[V3]
    var cuts: List[List[Float64]]
    var closed: Bool
    var filled: Bool
    var face: Int
    var block: BlockId
    var scale: V3
    var normal: V3
    var angle: Float64
    var radius: Float64
    var text: String
    var dim_style: String
    var anchor: TextAnchor
    var style: TextStyleId

    def __init__(out self, entity: Entity):
        self.kind = entity.kind
        self.points = entity.points.copy()
        self.cuts = entity.line_cuts.copy()
        self.closed = entity.closed
        self.filled = entity.filled
        self.face = entity.face
        self.block = entity.block
        self.scale = entity.scale
        self.normal = entity.extrusion
        self.angle = entity.start.to(RADIAN)
        self.radius = entity.radius
        self.text = entity.text
        self.dim_style = entity.dim_style
        self.anchor = entity.anchor
        self.style = entity.style

    def matches(self, entity: Entity) -> Bool:
        """Check for edits to any part of the projection."""
        if (
            self.kind != entity.kind
            or self.closed != entity.closed
            or self.filled != entity.filled
            or self.face != entity.face
            or self.block != entity.block
            or not _same(self.scale, entity.scale)
            or not _same(self.normal, entity.extrusion)
            or self.angle != entity.start.to(RADIAN)
            or self.radius != entity.radius
            or self.text != entity.text
            or self.dim_style != entity.dim_style
            or self.anchor != entity.anchor
            or self.style != entity.style
            or self.cuts != entity.line_cuts
            or len(self.points) != len(entity.points)
            or entity.oblique.to(RADIAN) != 0.0
            or entity.wrap != 0.0
            or entity.backward
            or entity.upside_down
            or entity.hidden != 0
            or entity.paragraph != ""
            or entity.font != ""
            or entity.shape
            or entity.rows != 1
            or entity.columns != 1
            or len(entity.attributes) != 0
            or entity.attachment
            or entity.mesh
            or entity.modeler
            or len(entity.start_widths) != 0
            or len(entity.end_widths) != 0
        ):
            return False
        for j in range(len(self.points)):  # pragma: no branch
            if not _same(self.points[j], entity.points[j]):
                return False
        for j in range(len(entity.bulges)):
            if entity.bulges[j] != 0.0:
                return False
        return True


def multiline_cuts(
    mut entities: List[Entity],
    first: Int,
    tags: List[DxfTag],
    start: Int,
    end: Int,
) raises:
    """Keep the drawn intervals of each multiline element in segment order.

    Args:
        entities: Projected lines through the end of this multiline.
        first: First projected line.
        tags: The multiline fields.
        start: First field.
        end: The end of the fields.

    Raises:
        Error: If a parameter is not a number.
    """
    var vertex = -1
    var line = first
    for i in range(start, end):
        if tags[i].code == 11:
            vertex += 1
            line = first
        if tags[i].code != 74 or vertex < 0 or line >= len(entities):
            continue
        ref element = entities[line]
        line += 1
        var count = tag_integer(tags[i])
        var size = len(element.points)
        if count < 2 or count > end - i - 1 or vertex >= size:
            continue
        if not element.closed and vertex == size - 1:
            continue
        var span = distance(
            element.points[vertex], element.points[(vertex + 1) % size]
        )
        if not span > 0.0:
            continue
        # The first 41 gives the miter offset, already in the points.
        # The rest alternate start and stop distances on this element.
        var limits = List[Float64]()
        for k in range(2, count + 1):  # pragma: no branch
            if tags[i + k].code != 41:
                break
            var t = tag_number(tags[i + k]) / span
            limits.append(max(0.0, min(1.0, t)))
        if len(limits) != count - 1 or (len(limits) == 1 and limits[0] == 0.0):
            continue
        if len(element.line_cuts) == 0:
            for _ in range(size):  # pragma: no branch
                element.line_cuts.append(List[Float64]())
        element.line_cuts[vertex] = limits^


def multiline_segments(entity: Entity) -> List[Tuple[V3, V3]]:
    """Return the visible spans of an element with breaks.

    Args:
        entity: A projected multiline element.

    Returns:
        The segment endpoints. Fractions follow the geometry through edits.
    """
    var out = List[Tuple[V3, V3]]()
    var count = len(entity.points)
    for i in range(count if entity.closed else count - 1):
        var a = entity.points[i]
        var b = entity.points[(i + 1) % count]
        if i >= len(entity.line_cuts) or len(entity.line_cuts[i]) == 0:
            out.append((a, b))
            continue
        ref cuts = entity.line_cuts[i]
        for j in range(0, len(cuts), 2):  # pragma: no branch
            var stop = cuts[j + 1] if j + 1 < len(cuts) else 1.0
            if stop > cuts[j]:
                out.append((lerp(a, b, cuts[j]), lerp(a, b, stop)))
    return out^


@fieldwise_init
struct CompositeRecord(Copyable, Movable):
    """Native subclass fields and the geometry that represents them."""

    var name: String
    """The source DXF entity type."""
    var fields: List[DxfTag]
    """Subclass markers and fields, without common entity data."""
    var parts: List[_Part]
    """Ordered geometry used to detect edits before writing."""

    def matches(self, entities: List[Entity], first: Int) -> Bool:
        """Check that one native entity still describes the group."""
        if (
            first < 0
            or len(self.parts) == 0
            or len(self.parts) > len(entities) - first
        ):
            return False
        ref base = entities[first]
        for i in range(len(self.parts)):  # pragma: no branch
            ref current = entities[first + i]
            if (
                current.part != i + 1
                or (i > 0 and Bool(current.composite))
                or current.layer != base.layer
                or current.color != base.color
                or current.rgb != base.rgb
                or current.color_name != base.color_name
                or current.line_type != base.line_type
                or current.line_scale != base.line_scale
                or current.line_weight != base.line_weight
                or current.transparency != base.transparency
                or current.thickness != base.thickness
                or not self.parts[i].matches(current)
            ):
                return False
        return True


def retain_single(mut entity: Entity, name: String, var fields: List[DxfTag]):
    """Keep the native fields of a record with one projected entity.

    Args:
        entity: The visible part of the record.
        name: The DXF type.
        fields: Its subclass data.
    """
    var parts = List[_Part]()
    parts.append(_Part(entity))
    entity.part = 1
    entity.composite = CompositeRecord(name, fields^, parts^)


def retain_record(
    mut entities: List[Entity],
    first: Int,
    name: String,
    var fields: List[DxfTag],
):
    """Link a native annotation or multiline to its projected parts.

    Args:
        entities: The entities through the last part.
        first: Index of the first part.
        name: The DXF record name.
        fields: The fields from the first supported subclass onward.
    """
    if first < 0 or first >= len(entities) or len(fields) == 0:
        return
    var parts = List[_Part]()
    for i in range(first, len(entities)):  # pragma: no branch
        entities[i].part = len(parts) + 1
        parts.append(_Part(entities[i]))
    entities[first].composite = CompositeRecord(name, fields^, parts^)


def subclass_fields(
    tags: List[DxfTag], first: Int, end: Int, marker: String
) -> List[DxfTag]:
    """Copy only subclass fields, not the original record header.

    Args:
        tags: The source tags.
        first: First tag after the record name.
        end: Index after the record.
        marker: The required subclass.

    Returns:
        The fields in source order, or an empty list without the marker.
    """
    var fields = List[DxfTag]()
    for i in range(first, end):
        ref tag = tags[i]
        if len(fields) == 0 and (tag.code != 100 or tag.value != marker):
            continue
        if tag.code >= 1000:
            break
        # A 330 inside the subclass can point to a block attribute.
        # Without its owner mapping, use the editable projection instead.
        if tag.code == 330 or tag.code == 102:
            return List[DxfTag]()
        if tag.code == 5 or tag.code == 999:
            continue
        fields.append(tag.copy())
    return fields^


@fieldwise_init
struct CompositeStyle(Copyable, Movable):
    """A named object style, with its original handle and dictionary key."""

    var record: String
    var handle: String
    var key: String
    var fields: List[DxfTag]


struct CompositeCatalog(Copyable, Movable):
    """Source handles of the symbols and styles used by composite records."""

    var symbols: Dict[String, String]
    var styles: List[CompositeStyle]
    var labels: Dict[String, Bool]

    def __init__(out self):
        """Start an empty catalog."""
        self.symbols = Dict[String, String]()
        self.styles = List[CompositeStyle]()
        self.labels = Dict[String, Bool]()


def composite_catalog(tags: List[DxfTag]) raises -> CompositeCatalog:
    """Look up style dictionaries and annotation targets in either section order.

    Args:
        tags: All drawing tags.

    Returns:
        The symbols and object styles needed to remap pointers.

    Raises:
        Error: If a dictionary entry cannot be read.
    """
    var out = CompositeCatalog()
    var keys = Dict[String, String]()
    var section = String("")
    var at = 0
    while at < len(tags):
        if tags[at].code != 0:
            at += 1
            continue
        var record = tags[at].value.upper()
        var first = at + 1
        at = first
        while at < len(tags) and tags[at].code != 0:
            at += 1
        if record == "EOF":
            break
        if record == "SECTION" and first < at:
            section = tags[first].value.upper()
        elif record == "ENDSEC":
            section = ""
        elif section == "TABLES" and (
            record == "LTYPE" or record == "STYLE" or record == "BLOCK_RECORD"
        ):
            var handle = String("")
            var name = String("")
            for i in range(first, at):
                if tags[i].code == 5:
                    handle = tags[i].value.upper()
                elif tags[i].code == 2:
                    name = tags[i].value.upper()
            if handle != "" and name != "":
                out.symbols[handle] = record + ":" + name
        elif section == "OBJECTS" and record == "DICTIONARY":
            var key = String("")
            for i in range(first, at):
                if tags[i].code == 3:
                    key = tags[i].value
                elif (tags[i].code == 350 or tags[i].code == 360) and key != "":
                    keys[tags[i].value.upper()] = key
                    key = ""
        elif section == "OBJECTS" and (
            record == "MLINESTYLE"
            or record == "MLEADERSTYLE"
            or record == "TABLESTYLE"
        ):
            var marker = "AcDbMlineStyle"
            if record == "MLEADERSTYLE":
                marker = "AcDbMLeaderStyle"
            elif record == "TABLESTYLE":
                marker = "AcDbTableStyle"
            var fields = subclass_fields(tags, first, at, marker)
            var handle = String("")
            var name = String("")
            for i in range(first, at):
                if tags[i].code == 5:
                    handle = tags[i].value.upper()
                if (
                    tags[i].code == (2 if record == "MLINESTYLE" else 3)
                    and name == ""
                ):
                    name = tags[i].value
            if handle != "" and len(fields) > 0:
                out.styles.append(CompositeStyle(record, handle, name, fields^))
        elif (
            section == "ENTITIES" or section == "BLOCKS"
        ) and record == "LEADER":
            for i in range(first, at):
                if tags[i].code == 340:
                    out.labels[tags[i].value.upper()] = True
    for i in range(len(out.styles)):
        var h = out.styles[i].handle
        if h in keys:
            out.styles[i].key = keys[h]
    return out^


def mapped_fields(
    fields: List[DxfTag], handles: Dict[String, String]
) -> Optional[String]:
    """Write a subclass only if its non-null pointers have an output target.

    Args:
        fields: The source subclass.
        handles: Source handles mapped to output handles.

    Returns:
        DXF text, or none for an unresolved dependency.
    """
    var out = String("")
    for i in range(len(fields)):
        ref field = fields[i]
        if field.code >= 320 and field.code <= 369 and field.value != "0":
            var target = handles.get(field.value.upper(), "")
            if target == "":
                return None
            put_tag(out, field.code, target)
        else:
            put_tag(out, field.code, field.value)
    return out^
