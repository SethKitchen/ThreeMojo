# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Read the edges of a solid, a region or a body from a SAT or SAB stream.

A `3DSOLID`, a `REGION` and a `BODY` keep a modeler stream. The text form
is SAT. The binary form is SAB. Both forms are the public ACIS save
format. A stream holds a body, its transform, and the edges of the
model. Each edge names two vertices. This module returns one polyline
for each edge, in world coordinates.

A DXF file of a version before 2013 can keep the SAT text in group 1.
That text can be mixed with the mask `0x9F`. A later DXF file can
link to a SAB stream in `ACDSDATA`. A DWG file of a version before
2013 keeps the stream in the entity. A later DWG file keeps it in the
data storage section.
"""

from extensions.drafting.acds import ModelerStream, sat_lines
from extensions.drafting.drawing import Entity, polyline_entity
from extensions.drafting.ids import LayerId, POLYLINE_ENTITY
from extensions.sdf.vector import V3, cross, length, normalize, v3
from std.math import atan2, cos, pi, sin
from std.memory import bitcast


@fieldwise_init
struct _Place(Copyable, Movable):
    """A transform of a modeler body."""

    var m00: Float64
    var m01: Float64
    var m02: Float64
    var m10: Float64
    var m11: Float64
    var m12: Float64
    var m20: Float64
    var m21: Float64
    var m22: Float64
    var tx: Float64
    var ty: Float64
    var tz: Float64
    var scale: Float64

    def __init__(out self):
        """Create the identity transform."""
        self.m00 = 1.0
        self.m01 = 0.0
        self.m02 = 0.0
        self.m10 = 0.0
        self.m11 = 1.0
        self.m12 = 0.0
        self.m20 = 0.0
        self.m21 = 0.0
        self.m22 = 1.0
        self.tx = 0.0
        self.ty = 0.0
        self.tz = 0.0
        self.scale = 1.0

    def apply(self, point: V3) -> V3:
        """Return `point` after the transform."""
        var x = self.m00 * point.x + self.m01 * point.y + self.m02 * point.z
        var y = self.m10 * point.x + self.m11 * point.y + self.m12 * point.z
        var z = self.m20 * point.x + self.m21 * point.y + self.m22 * point.z
        return v3(
            self.scale * x + self.tx,
            self.scale * y + self.ty,
            self.scale * z + self.tz,
        )


@fieldwise_init
struct _Record(Copyable, Movable):
    """One record of a modeler stream."""

    var name: String
    var tokens: List[String]
    var refs: List[Int]
    var numbers: List[Float64]
    var points: List[V3]

    def __init__(out self, name: String):
        """Create an empty record.

        Args:
            name: The save identifier.
        """
        self.name = name
        self.tokens = List[String]()
        self.refs = List[Int]()
        self.numbers = List[Float64]()
        self.points = List[V3]()


def plain_sat(text: String) -> String:
    """Return SAT text with the DXF mask taken off when it is present.

    A byte from 33 to 126 becomes `0x9F` minus the byte. A space and a
    tab stay as they are.

    Args:
        text: The text of group 1 and group 3.

    Returns:
        The SAT text.
    """
    var bytes = text.as_bytes()
    var first = 0
    while first < len(bytes) and (
        Int(bytes[first]) == 32 or Int(bytes[first]) == 9
    ):
        first += 1
    if (
        first < len(bytes)
        and Int(bytes[first]) >= 48
        and Int(bytes[first]) <= 57
    ):
        return text
    var out = String("")
    for index in range(len(bytes)):
        var value = Int(bytes[index])
        if value > 32 and value <= 126:
            out += chr(0x9F - value)
        else:
            out += chr(value)
    return out^


def _is_number(token: String) -> Bool:
    """Return whether a token is a number."""
    var bytes = token.as_bytes()
    if len(bytes) == 0:
        return False
    var start = 0
    if Int(bytes[0]) == 45 or Int(bytes[0]) == 43:
        start = 1
    if start >= len(bytes):
        return False
    var digit = False
    var dot = False
    var exp = False
    for index in range(start, len(bytes)):  # pragma: no branch
        var value = Int(bytes[index])
        if value >= 48 and value <= 57:
            digit = True
        elif value == 46 and not dot and not exp:
            dot = True
        elif (value == 101 or value == 69) and digit and not exp:
            exp = True
            digit = False
        elif (value == 45 or value == 43) and exp and not digit:
            continue
        else:
            return False
    return digit


def _number(token: String) raises -> Float64:
    """Return the number of a token."""
    return atof(token)


def _pointer(token: String) -> Int:
    """Return the index of a `$` pointer, or minus two when it is not one."""
    if token.byte_length() < 2:
        return -2
    var bytes = token.as_bytes()
    if Int(bytes[0]) != 36:
        return -2
    var sign = 1
    var start = 1
    if Int(bytes[1]) == 45:
        sign = -1
        start = 2
    if start >= len(bytes):
        return -2
    var value = 0
    for index in range(start, len(bytes)):  # pragma: no branch
        var digit = Int(bytes[index])
        if digit < 48 or digit > 57:
            return -2
        value = value * 10 + digit - 48
    return sign * value


def _tokens(text: String) raises -> List[String]:
    """Return the tokens of SAT text."""
    var bytes = text.as_bytes()
    var out = List[String]()
    var index = 0
    while index < len(bytes):
        var value = Int(bytes[index])
        if value == 32 or value == 9 or value == 10 or value == 13:
            index += 1
            continue
        if value == 35:
            out.append(String("#"))
            index += 1
            continue
        if value == 123 or value == 125:
            out.append(chr(value))
            index += 1
            continue
        if value == 64:
            index += 1
            var count = 0
            while (
                index < len(bytes)
                and Int(bytes[index]) >= 48
                and Int(bytes[index]) <= 57
            ):
                count = count * 10 + Int(bytes[index]) - 48
                index += 1
            if index < len(bytes) and Int(bytes[index]) == 32:
                index += 1
            var piece = String("")
            for _ in range(count):
                if index >= len(bytes):
                    raise Error("A SAT string ends before its length")
                piece += chr(Int(bytes[index]))
                index += 1
            out.append(piece^)
            continue
        var token = String("")
        while index < len(bytes):
            value = Int(bytes[index])
            if (
                value == 32
                or value == 9
                or value == 10
                or value == 13
                or value == 35
                or value == 123
                or value == 125
            ):
                break
            token += chr(value)
            index += 1
        out.append(token^)
    return out^


def _sat_records(text: String) raises -> List[_Record]:
    """Return the records of SAT text."""
    var tokens = _tokens(plain_sat(text))
    var start = 0
    while (
        start < len(tokens)
        and tokens[start] != "asmheader"
        and tokens[start] != "body"
    ):
        start += 1
    var records = List[_Record]()
    var index = start
    while index < len(tokens):
        if (
            tokens[index] == "#"
            or tokens[index] == "End-of-ACIS-data"
            or tokens[index] == "End-of-ASM-data"
        ):
            if tokens[index] != "#":
                break
            index += 1
            continue
        if _pointer(tokens[index]) != -2 or _is_number(tokens[index]):
            index += 1
            continue
        var record = _Record(tokens[index])
        index += 1
        var depth = 0
        while index < len(tokens) and (tokens[index] != "#" or depth > 0):
            var token = tokens[index]
            if token == "{":
                depth += 1
            elif token == "}":
                if depth > 0:
                    depth -= 1
            record.tokens.append(token)
            var ref_id = _pointer(token)
            if ref_id != -2:
                record.refs.append(ref_id)
            elif _is_number(token):
                record.numbers.append(_number(token))
            index += 1
        records.append(record^)
        if index < len(tokens):
            index += 1
    if len(records) == 0:
        raise Error("A SAT stream has no record")
    return records^


def _u32(data: List[UInt8], at: Int) raises -> Int:
    """Return a little-endian 32-bit integer."""
    if at + 4 > len(data):
        raise Error("A SAB stream ends before a 32-bit integer")
    return (
        Int(data[at])
        | (Int(data[at + 1]) << 8)
        | (Int(data[at + 2]) << 16)
        | (Int(data[at + 3]) << 24)
    )


def _u16(data: List[UInt8], at: Int) raises -> Int:
    """Return a little-endian 16-bit integer."""
    if at + 2 > len(data):
        raise Error("A SAB stream ends before a 16-bit integer")
    return Int(data[at]) | (Int(data[at + 1]) << 8)


def _f64(data: List[UInt8], at: Int) raises -> Float64:
    """Return a little-endian double."""
    if at + 8 > len(data):
        raise Error("A SAB stream ends before a double")
    var bits = UInt64(0)
    for index in range(8):
        bits |= UInt64(data[at + index]) << UInt64(8 * index)
    return bitcast[DType.float64](bits)


def _starts(data: List[UInt8], text: String) -> Bool:
    """Return whether `data` starts with `text`."""
    var bytes = text.as_bytes()
    if len(data) < len(bytes):
        return False
    for index in range(len(bytes)):  # pragma: no branch
        if data[index] != bytes[index]:
            return False
    return True


def _sab_records(data: List[UInt8]) raises -> List[_Record]:
    """Return the records of a SAB stream."""
    var wide = 4
    var at = 0
    if _starts(data, "ACIS BinaryFile") or _starts(data, "ASM BinaryFile"):
        if len(data) < 31:
            raise Error("A SAB stream ends before its header")
        if _starts(data, "ASM BinaryFile8"):
            wide = 8
        at = 31
    var records = List[_Record]()
    var current = _Record("")
    var started = False
    while at < len(data):
        var tag = Int(data[at])
        at += 1
        if tag == 0x11:
            if started:
                records.append(current^)
            current = _Record("")
            started = False
            continue
        if tag == 0x0D or tag == 0x0E:
            if at >= len(data):
                raise Error("A SAB stream ends before a name")
            var count = Int(data[at])
            at += 1
            if at + count > len(data):
                raise Error("A SAB stream ends inside a name")
            var name = String("")
            for _ in range(count):
                name += chr(Int(data[at]))
                at += 1
            if tag == 0x0E:
                if current.name.byte_length() > 0:
                    current.name += "-"
                current.name += name
            else:
                if current.name.byte_length() > 0:
                    current.name += "-"
                current.name += name
                if (
                    current.name == "End-of-ACIS-data"
                    or current.name == "End-of-ASM-data"
                ):
                    break
                started = True
            continue
        if not started:
            # The header strings and tolerances come before the first record.
            if tag == 0x07:
                if at >= len(data):
                    raise Error("A SAB stream ends before a string")
                var count = Int(data[at])
                at += 1 + count
                continue
            if tag == 0x06:
                at += 8
                continue
            if tag == 0x0A or tag == 0x0B:
                continue
            raise Error("A SAB stream has a header that is not read")
        if tag == 0x0C:
            var ref_id = _u32(data, at)
            at += wide
            if ref_id >= 0x80000000:
                ref_id -= 0x100000000
            current.refs.append(ref_id)
            current.tokens.append(String("$") + String(ref_id))
        elif tag == 0x04 or tag == 0x15:
            var value = _u32(data, at)
            at += wide
            if value >= 0x80000000:
                value -= 0x100000000
            current.numbers.append(Float64(value))
            current.tokens.append(String(value))
        elif tag == 0x06:
            var value = _f64(data, at)
            at += 8
            current.numbers.append(value)
        elif tag == 0x13 or tag == 0x14:
            var point = v3(
                _f64(data, at), _f64(data, at + 8), _f64(data, at + 16)
            )
            at += 24
            current.points.append(point)
            current.numbers.append(point.x)
            current.numbers.append(point.y)
            current.numbers.append(point.z)
        elif tag == 0x07:
            if at >= len(data):
                raise Error("A SAB stream ends before a string")
            var count = Int(data[at])
            at += 1
            if at + count > len(data):
                raise Error("A SAB stream ends inside a string")
            var text = String("")
            for _ in range(count):
                text += chr(Int(data[at]))
                at += 1
            current.tokens.append(text^)
        elif tag == 0x08:
            var count = _u16(data, at)
            at += 2 + count
        elif tag == 0x09 or tag == 0x12:
            var count = _u32(data, at)
            at += 4 + count
        elif tag == 0x02:
            at += 1
        elif tag == 0x03:
            at += 2
        elif tag == 0x05:
            at += 4
        elif tag == 0x16:
            at += 16
        elif tag == 0x17:
            at += 8
        elif tag == 0x0A:
            current.tokens.append(String("forward"))
        elif tag == 0x0B:
            current.tokens.append(String("reversed"))
        elif tag == 0x0F or tag == 0x10:
            continue
        else:
            raise Error("A SAB stream has a tag that is not read")
        if at > len(data):
            raise Error("A SAB stream ends inside a record")
    if started:
        records.append(current^)
    if len(records) == 0:
        raise Error("A SAB stream has no record")
    return records^


def _place_of(records: List[_Record]) -> _Place:
    """Return the transform of the first body, or the identity."""
    var place = _Place()
    var transform = -1
    for index in range(len(records)):  # pragma: no branch
        if records[index].name == "body" and len(records[index].refs) > 0:
            transform = records[index].refs[len(records[index].refs) - 1]
            break
    if transform < 0 or transform >= len(records):
        for index in range(len(records)):  # pragma: no branch
            if records[index].name == "transform":
                transform = index
                break
    if transform < 0 or transform >= len(records):
        return place^
    ref item = records[transform]
    if len(item.numbers) < 13:
        return place^
    var first = len(item.numbers) - 13
    place.m00 = item.numbers[first]
    place.m01 = item.numbers[first + 1]
    place.m02 = item.numbers[first + 2]
    place.m10 = item.numbers[first + 3]
    place.m11 = item.numbers[first + 4]
    place.m12 = item.numbers[first + 5]
    place.m20 = item.numbers[first + 6]
    place.m21 = item.numbers[first + 7]
    place.m22 = item.numbers[first + 8]
    place.tx = item.numbers[first + 9]
    place.ty = item.numbers[first + 10]
    place.tz = item.numbers[first + 11]
    place.scale = item.numbers[first + 12]
    if not place.scale > 0.0:
        place.scale = 1.0
    return place^


def _point_of(records: List[_Record], vertex: Int) raises -> V3:
    """Return the point of a vertex record."""
    if vertex >= len(records):
        raise Error("A modeler edge names no vertex")
    ref item = records[vertex]
    if item.name != "vertex" and item.name != "tvertex":
        raise Error("A modeler edge names no vertex")
    if len(item.refs) == 0:
        raise Error("A modeler vertex names no point")
    var point = item.refs[len(item.refs) - 1]
    if point < 0 or point >= len(records) or records[point].name != "point":
        raise Error("A modeler vertex names no point")
    if len(records[point].points) > 0:
        return records[point].points[0]
    if len(records[point].numbers) < 3:
        raise Error("A modeler point has no coordinates")
    var last = len(records[point].numbers)
    return v3(
        records[point].numbers[last - 3],
        records[point].numbers[last - 2],
        records[point].numbers[last - 1],
    )


def _edge_vertices(record: _Record) raises -> Tuple[Int, Int, Int]:
    """Return the start vertex, the end vertex and the curve of an edge."""
    var verts = List[Int]()
    for index in range(len(record.refs)):
        if record.refs[index] >= 0:
            verts.append(record.refs[index])
    if len(verts) < 4:
        raise Error("A modeler edge has too few pointers")
    # The pointers after the attribute and the pattern are the start
    # vertex, the end vertex, the coedge and the curve.
    return (verts[len(verts) - 4], verts[len(verts) - 3], verts[len(verts) - 1])


def _curve_points(
    records: List[_Record],
    curve: Int,
    start: V3,
    end: V3,
    t0: Float64,
    t1: Float64,
) -> List[V3]:
    """Return the points of one edge, without the transform."""
    var points = List[V3]()
    points.append(start)
    if curve < len(records):
        ref item = records[curve]
        if item.name == "ellipse-curve" and len(item.numbers) >= 8:
            var center = v3(item.numbers[0], item.numbers[1], item.numbers[2])
            var normal = v3(item.numbers[3], item.numbers[4], item.numbers[5])
            var major = v3(
                item.numbers[6], item.numbers[7], item.numbers[8]
            ) if len(item.numbers) >= 9 else v3(1.0, 0.0, 0.0)
            var ratio = item.numbers[9] if len(item.numbers) >= 10 else 1.0
            if length(normal) > 0.0 and length(major) > 0.0 and ratio > 0.0:
                var n = normalize(normal)
                var ax = normalize(major)
                var ay = cross(n, ax)
                var rx = length(major)
                var ry = rx * ratio
                var a0 = t0
                var a1 = t1
                if a0 == 0.0 and a1 == 0.0:
                    a0 = atan2(
                        (start.x - center.x) * ay.x
                        + (start.y - center.y) * ay.y
                        + (start.z - center.z) * ay.z,
                        (start.x - center.x) * ax.x
                        + (start.y - center.y) * ax.y
                        + (start.z - center.z) * ax.z,
                    )
                    a1 = atan2(
                        (end.x - center.x) * ay.x
                        + (end.y - center.y) * ay.y
                        + (end.z - center.z) * ay.z,
                        (end.x - center.x) * ax.x
                        + (end.y - center.y) * ax.y
                        + (end.z - center.z) * ax.z,
                    )
                var sweep = a1 - a0
                if sweep <= 0.0:
                    sweep += 2.0 * pi
                var steps = Int(32.0 * sweep / (2.0 * pi))
                if steps < 2:
                    steps = 2
                for step in range(1, steps):  # pragma: no branch
                    var angle = a0 + sweep * Float64(step) / Float64(steps)
                    points.append(
                        v3(
                            center.x
                            + rx * cos(angle) * ax.x
                            + ry * sin(angle) * ay.x,
                            center.y
                            + rx * cos(angle) * ax.y
                            + ry * sin(angle) * ay.y,
                            center.z
                            + rx * cos(angle) * ax.z
                            + ry * sin(angle) * ay.z,
                        )
                    )
    points.append(end)
    return points^


def _wires(records: List[_Record], layer: LayerId) raises -> List[Entity]:
    """Return one polyline for each edge of a modeler stream."""
    var place = _place_of(records)
    var out = List[Entity]()
    for index in range(len(records)):  # pragma: no branch
        ref item = records[index]
        if item.name != "edge" and item.name != "tedge":
            continue
        var ids = _edge_vertices(item)
        var start = _point_of(records, ids[0])
        var end = _point_of(records, ids[1])
        var t0 = 0.0
        var t1 = 0.0
        if len(item.numbers) >= 2:
            t0 = item.numbers[len(item.numbers) - 2]
            t1 = item.numbers[len(item.numbers) - 1]
        var local = _curve_points(records, ids[2], start, end, t0, t1)
        var points = List[V3]()
        var bulges = List[Float64]()
        for step in range(len(local)):  # pragma: no branch
            points.append(place.apply(local[step]))
            bulges.append(0.0)
        out.append(polyline_entity(layer, points^, bulges^, False))
    if len(out) == 0:
        raise Error("A modeler stream has no edge")
    return out^


def sat_entities(layer: LayerId, text: String) raises -> List[Entity]:
    """Return the edges of a SAT stream as polylines.

    Args:
        layer: The layer of the solid, the region or the body.
        text: The SAT text, with or without the DXF mask.

    Returns:
        One polyline for each edge.

    Raises:
        Error: If the stream cannot be read, or it has no edge.
    """
    return _wires(_sat_records(text), layer)


def sab_entities(layer: LayerId, data: List[UInt8]) raises -> List[Entity]:
    """Return the edges of a SAB stream as polylines.

    Args:
        layer: The layer of the solid, the region or the body.
        data: The SAB bytes.

    Returns:
        One polyline for each edge.

    Raises:
        Error: If the stream cannot be read, or it has no edge.
    """
    return _wires(_sab_records(data), layer)


def model_projection(
    layer: LayerId, record: String, uid: String, var data: List[UInt8]
) raises -> List[Entity]:
    """Keep a binary model with its editable wire projection.

    Args:
        layer: The layer of the model.
        record: The entity name.
        uid: The model identifier, or empty text.
        data: A binary model stream.

    Returns:
        One polyline per edge. Only the first holds the source data.

    Raises:
        Error: If the model has no readable edges.
    """
    var edges = sab_entities(layer, data)
    for i in range(len(edges)):  # pragma: no branch
        edges[i].modeler_edge = i + 1
    edges[0].modeler = ModelerStream(record, uid, data^, len(edges))
    return edges^


def unchanged_model(entities: List[Entity], first: Int) -> Bool:
    """Return whether the original stream still represents all the edges.

    Args:
        entities: The entities in one space or block.
        first: The index of a candidate first edge.

    Returns:
        True only for a complete, unchanged projection with one style.
    """
    if first < 0 or first >= len(entities) or not entities[first].modeler:
        return False
    ref base = entities[first]
    ref source = base.modeler.value()
    if source.count <= 0 or source.count > len(entities) - first:
        return False
    # Callers can edit the public point lists directly. A dirty flag set
    # only by the edit functions would silently discard such changes.
    var original: List[Entity]
    try:
        if len(source.inline_sat) > 0:
            original = sat_entities(base.layer, sat_lines(source.inline_sat))
        else:
            original = sab_entities(base.layer, source.data)
    except:
        return False
    if len(original) != source.count:
        return False
    for i in range(source.count):  # pragma: no branch
        ref edge = entities[first + i]
        if (
            edge.modeler_edge != i + 1
            or edge.kind != POLYLINE_ENTITY
            or (i > 0 and Bool(edge.modeler))
            or edge.closed
            or edge.filled
            or edge.hidden != 0
            or edge.composite
            or edge.mesh
            or edge.lightweight
            or edge.pline_gen
            or len(edge.line_cuts) != 0
            or edge.attachment
            or edge.thickness != 0.0
            or edge.extrusion.x != 0.0
            or edge.extrusion.y != 0.0
            or edge.extrusion.z != 1.0
            or len(edge.start_widths) != 0
            or len(edge.end_widths) != 0
            or edge.layer != base.layer
            or edge.color != base.color
            or edge.rgb != base.rgb
            or edge.color_name != base.color_name
            or edge.line_type != base.line_type
            or edge.line_scale != base.line_scale
            or edge.line_weight != base.line_weight
            or edge.transparency != base.transparency
            or len(edge.points) != len(original[i].points)
            or len(edge.bulges) != len(edge.points)
        ):
            return False
        for j in range(len(edge.points)):  # pragma: no branch
            var a = edge.points[j]
            var b = original[i].points[j]
            if a.x != b.x or a.y != b.y or a.z != b.z or edge.bulges[j] != 0.0:
                return False
    return True


def modeler_entities(
    layer: LayerId, text: String, data: List[UInt8]
) raises -> List[Entity]:
    """Return the edges of a SAT text or a SAB stream.

    Args:
        layer: The layer.
        text: The SAT text, or empty.
        data: The SAB bytes, or empty.

    Returns:
        One polyline for each edge.

    Raises:
        Error: If neither stream can be read.
    """
    if len(data) > 0:
        return sab_entities(layer, data)
    if text.byte_length() > 0:
        return sat_entities(layer, text)
    raise Error("A modeler record has no stream")
