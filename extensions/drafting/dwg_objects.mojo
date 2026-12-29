# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Read the objects of a DWG file into a drawing.

`dwg_drawing` takes the sections that `parse_dwg_sections` returns. The
handles section is a map from each object's handle to its offset in the
objects section. An object is a record of bits. It gives its length, its
type, its handle, its data and, at its end, the handles of the objects
that it names. A record of version `AC1021` or later keeps its text in a
string stream between the data and the handles. An `AC1021` record gives
the bit where its handles start. A later record gives the object type in
a different code.

The reader keeps layers, blocks and these entities: `POINT`, `LINE`,
`CIRCLE`, `ARC`, `ELLIPSE`, `TEXT`, `MTEXT`, `INSERT`, `LWPOLYLINE` and
the two kinds of `POLYLINE` with their vertices. A polyline keeps the
start width and the end width of each segment. It keeps the flag that
draws its line type across its vertices. The reader keeps `$PLINEGEN`
from the header. An entity keeps its
thickness. An `MTEXT` becomes text
of more than one line, without its format codes. The reader keeps
those codes on the text. When every letter has
one height, the text takes that height. When every letter has one
color, the text takes that color. When every letter has one font, the
text takes that font. A `HATCH` keeps its
loops, its pattern and its seed points. A dimension becomes an insert of the
block that holds its lines, arrows and text. The reader keeps the
definition points and the measurement of a dimension. A `SOLID`, a `TRACE` and a
`3DFACE` become filled closed polylines, and a `LEADER` becomes an open polyline.
A `3DFACE` keeps the flags of its invisible edges. The reader
keeps `$SPLFRAME` from the header.
When the arrowhead of a leader is on, the reader also keeps a filled
closed triangle at the first vertex.
A table becomes an insert of the block that holds its lines and text.
A `MULTILEADER` becomes an open polyline for each leader line and a text
for its text content. When the content is a block, the reader keeps an
insert of that block and the attributes of that insert. When the arrow size is above zero, each leader
line also keeps a filled closed triangle at its first vertex. A mesh of faces becomes a filled closed polyline for each
face, and so does a `MESH`. An `MLINE` becomes a polyline for each of
its lines. An `IMAGE` or a `WIPEOUT` becomes the closed outline of
its clip. An image keeps the file path of its definition. A `TOLERANCE` becomes its text, with the text height of its
dimension style. A `SHAPE` becomes its
name and keeps the shape mark. An underlay becomes its clip, or its insertion point when it
has no clip. An underlay keeps the file path and the page of its
definition. A `3DSOLID`, a `REGION` and a `BODY` become one polyline
for each edge of the modeler stream. It reads the attributes that an insert owns and the
attribute definitions of a block. An `AC1012` or `AC1014` attribute
keeps its tag in the data. An `AC1032` attribute whose text is a
paragraph keeps that paragraph. A `SPLINE` that has only fit points
becomes the cubic spline through them. A closed fit returns to its
first point. A spline keeps its knot tolerance, its control-point
tolerance and its fit tolerance. A `HELIX` becomes the spline of
its spline data. An entity of the model space
goes to `Drawing.entities`. An entity that a block owns goes to that
block. An entity of the paper space goes to `Drawing.paper`. An entity
of a type that is not read is counted in `Drawing.skipped`. The reader
keeps the extrusion direction of a planar entity. It keeps the text
styles, and a text takes the width and the slant of its style when the
record leaves them to the style. It keeps a named color of a layer and
of an entity. It keeps the layers that a viewport freezes.

A number in a record is packed. A bit short and a bit long take two bits
that tell how many bytes follow. A bit double takes two bits that tell
whether a double follows, or the value is one or zero. A default double
takes two bits that tell how many bytes of a base value change.

This module reads versions `AC1012`, `AC1014`, `AC1015`, `AC1018`,
`AC1021`, `AC1024`, `AC1027` and `AC1032`. An `AC1012`, `AC1014`,
`AC1015` or `AC1018` record keeps its text in the data, as 8-bit
characters. An `AC1012` or `AC1014` record gives the bit where its
handles start after its common data. Those two versions store a
thickness as a bit double and an extrusion as three bit doubles. They
store each vertex of an `LWPOLYLINE` as two whole doubles. A hatch of a
version before `AC1018` has no gradient colors. An `MTEXT` of a version
before `AC1021` has no rectangle height. An attribute of a version
before `AC1024` has no version byte. A lock bit starts in `AC1021`.
"""

from extensions.drafting.curves import loop_arc, loop_curve, loop_ellipse
from extensions.drafting.composite import (
    CompositeStyle,
    multiline_cuts,
    retain_record,
    retain_single,
)
from extensions.drafting.dwg_stream import MlTags, hex_upper
from extensions.drafting.mline import (
    decode_ltype_control,
    decode_mline_payload,
    decode_mline_style,
    mline_style_fields,
)
from extensions.drafting.modeler import model_projection, modeler_entities
from extensions.drafting.tags import DxfTag, dxf_tags
from extensions.drafting.drawing import (
    Attribute,
    AttributeDefinition,
    DimensionStyle,
    Drawing,
    Entity,
    LineMark,
    PatternLine,
    Viewport,
    arc_entity,
    circle_entity,
    ellipse_entity,
    face_entity,
    fitted_spline_entity,
    linear_spline_entity,
    hatch_entity,
    insert_entity,
    clip_outline,
    leader_arrow,
    line_entity,
    mesh_faces,
    multiline_entities,
    apply_spline_tolerances,
    apply_text_size,
    paragraph_color,
    paragraph_font,
    paragraph_height,
    plain_text,
    point_entity,
    polygon_faces,
    polyline_entity,
    ray_entity,
    set_grid,
    spline_entity,
    text_entity,
    tolerance_text,
    underlay_mark,
)
from extensions.drafting.dwg import DwgSections, read_dwg_sections
from extensions.drafting.ids import (
    BLOCK_LINE,
    BlockId,
    DWG_AC1012,
    DWG_AC1014,
    DWG_AC1015,
    DWG_AC1018,
    DWG_AC1021,
    DWG_AC1024,
    DWG_AC1027,
    DWG_AC1032,
    DrawingUnit,
    LAYER_LINE,
    LAYER_WEIGHT,
    LayerId,
    LineTypeId,
    SOLID_LINE,
    STANDARD_STYLE,
    TOP_LEFT_ANCHOR,
    TextAnchor,
    TextStyleId,
    UNITLESS,
    lineweight_from_index,
    unit_from_code,
)
from extensions.drafting.palette import nearest_index
from extensions.sdf.vector import V3, length, v3
from std.collections import Dict
from std.math import atan2, cos, isfinite, sin
from std.memory import bitcast
from units.si import Angle64, RADIAN

# The object types that this module reads.
comptime TYPE_TEXT = 0x01
comptime TYPE_ATTRIBUTE = 0x02
comptime TYPE_DEFINITION = 0x03
comptime TYPE_BLOCK_START = 0x04
comptime TYPE_INSERT = 0x07
comptime TYPE_GRID = 0x08
comptime TYPE_VERTEX_2D = 0x0A
comptime TYPE_VERTEX_3D = 0x0B
comptime TYPE_POLYLINE_2D = 0x0F
comptime TYPE_POLYLINE_3D = 0x10
comptime TYPE_FACE_VERTEX = 0x0D
comptime TYPE_FACE_RECORD = 0x0E
comptime TYPE_FACE_MESH = 0x1D
comptime TYPE_ARC = 0x11
comptime TYPE_DIMENSION = 0x14
comptime TYPE_CIRCLE = 0x12
comptime TYPE_LINE = 0x13
comptime TYPE_POINT = 0x1B
comptime TYPE_FACE = 0x1C
comptime TYPE_SOLID = 0x1F
comptime TYPE_TRACE = 0x20
comptime TYPE_LEADER = 0x2D
comptime TYPE_VIEWPORT = 0x22
comptime TYPE_MULTILINE = 0x2F
comptime TYPE_ELLIPSE = 0x23
comptime TYPE_SPLINE = 0x24
comptime TYPE_RAY = 0x28
comptime TYPE_ENDLESS = 0x29
comptime TYPE_PARAGRAPH = 0x2C
comptime TYPE_BLOCK_HEADER = 0x31
comptime TYPE_LAYER = 0x33
comptime TYPE_STYLE = 0x35
comptime TYPE_LINE_CONTROL = 0x38
comptime TYPE_LINE_TYPE = 0x39
comptime TYPE_MLINE_STYLE = 0x49
comptime TYPE_LWPOLYLINE = 0x4D
comptime TYPE_HATCH = 0x4E
comptime TYPE_SHAPE = 0x21
comptime TYPE_TOLERANCE = 0x2E
comptime TYPE_REGION = 0x25
comptime TYPE_BODY = 0x27
comptime TYPE_SOLID3 = 0x26
comptime TYPE_DIMSTYLE = 0x45


@fieldwise_init
struct BitCursor(ImplicitlyCopyable):
    """A place in the bits of one record.

    A read past the end sets `failed` and returns zero. A caller reads a
    whole record and then checks `failed` once.
    """

    var base: Int
    """The offset of the record's first byte in the section."""
    var pos: Int
    """The next bit, counted from the base."""
    var end: Int
    """The bit after the last bit that the cursor can read."""
    var failed: Bool
    """Whether a read went past the end or met a value that is not valid."""


def take(data: List[UInt8], mut c: BitCursor, bits: Int) -> Int:
    """Return the next bits as an integer, high bit first.

    Args:
        data: The bytes of the section.
        c: The cursor.
        bits: How many bits to read. At most 32.

    Returns:
        The integer, or zero when the cursor has failed.
    """
    if c.failed or c.pos > c.end or bits > c.end - c.pos:
        c.failed = True
        return 0
    var value = 0
    for _ in range(bits):
        var at = c.base * 8 + c.pos
        value = (value << 1) | ((Int(data[at >> 3]) >> (7 - (at & 7))) & 1)
        c.pos += 1
    return value


def take_le(data: List[UInt8], mut c: BitCursor, bytes: Int) -> Int:
    """Return the next bytes as an integer, low byte first.

    Args:
        data: The bytes of the section.
        c: The cursor.
        bytes: How many bytes to read. At most seven.

    Returns:
        The integer.
    """
    var value = 0
    for index in range(bytes):
        value |= take(data, c, 8) << (8 * index)
    return value


def take_short(data: List[UInt8], mut c: BitCursor) -> Int:
    """Return the next bit short.

    Args:
        data: The bytes of the section.
        c: The cursor.

    Returns:
        The integer, from 0 to 65535.
    """
    var kind = take(data, c, 2)
    if kind == 0:
        return take_le(data, c, 2)
    if kind == 1:
        return take(data, c, 8)
    return 0 if kind == 2 else 256


def take_long(data: List[UInt8], mut c: BitCursor) -> Int:
    """Return the next bit long.

    Args:
        data: The bytes of the section.
        c: The cursor.

    Returns:
        The integer. The cursor fails on the code that has no meaning.
    """
    var kind = take(data, c, 2)
    if kind == 0:
        return take_le(data, c, 4)
    if kind == 1:
        return take(data, c, 8)
    if kind == 3:
        c.failed = True
    return 0


def _raw(data: List[UInt8], mut c: BitCursor) -> UInt64:
    """Return the next eight bytes as the bits of a double."""
    var low = UInt64(take_le(data, c, 4))
    var high = UInt64(take_le(data, c, 4))
    return low | (high << 32)


def take_double(data: List[UInt8], mut c: BitCursor) -> Float64:
    """Return the next eight bytes as a double.

    Args:
        data: The bytes of the section.
        c: The cursor.

    Returns:
        The number. The cursor fails on a number that is not finite.
    """
    var value = bitcast[DType.float64](_raw(data, c))
    if not isfinite(value):
        c.failed = True
        return 0.0
    return value


def take_bd(data: List[UInt8], mut c: BitCursor) -> Float64:
    """Return the next bit double.

    Args:
        data: The bytes of the section.
        c: The cursor.

    Returns:
        The number.
    """
    var kind = take(data, c, 2)
    if kind == 0:
        return take_double(data, c)
    if kind == 1:
        return 1.0
    if kind == 3:
        c.failed = True
    return 0.0


def take_dd(data: List[UInt8], mut c: BitCursor, base: Float64) -> Float64:
    """Return the next default double.

    Code 0 is the base. Code 3 is a whole double. Code 1 changes the low
    four bytes of the base. Code 2 changes bytes 4 and 5 and then the
    low four bytes.

    Args:
        data: The bytes of the section.
        c: The cursor.
        base: The value that the file changes.

    Returns:
        The number. The cursor fails on a number that is not finite.
    """
    var kind = take(data, c, 2)
    if kind == 0:
        return base
    if kind == 3:
        return take_double(data, c)
    var bits = bitcast[DType.uint64](base)
    if kind == 2:
        var middle = UInt64(take_le(data, c, 2))
        bits = (bits & 0xFFFF0000FFFFFFFF) | (middle << 32)
    var low = UInt64(take_le(data, c, 4))
    bits = (bits & 0xFFFFFFFF00000000) | low
    var value = bitcast[DType.float64](bits)
    if not isfinite(value):
        c.failed = True
        return 0.0
    return value


def take_point(data: List[UInt8], mut c: BitCursor) -> V3:
    """Return the next three bit doubles as a point.

    Args:
        data: The bytes of the section.
        c: The cursor.

    Returns:
        The point.
    """
    var x = take_bd(data, c)
    var y = take_bd(data, c)
    var z = take_bd(data, c)
    return v3(x, y, z)


def take_handle(data: List[UInt8], mut c: BitCursor, base: Int) -> Int:
    """Return the next handle reference.

    A reference has a code, a byte count and that many bytes. Codes 2 to
    5 give the handle. Code 6 is the base plus one, and code 8 the base
    minus one. Code 10 adds the bytes to the base, and code 12 takes
    them off.

    Args:
        data: The bytes of the section.
        c: The cursor.
        base: The handle of the object that holds the reference.

    Returns:
        The handle. Zero names no object.
    """
    var code = take(data, c, 4)
    var length = take(data, c, 4)
    if length > 7:
        c.failed = True
        return 0
    var value = 0
    for _ in range(length):
        value = (value << 8) | take(data, c, 8)
    if code == 0 or (code >= 2 and code <= 5):
        return value
    if code == 6:
        return base + 1
    if code == 8 and base > 0:
        return base - 1
    if code == 10:
        return base + value
    if code == 12 and value <= base:
        return base - value
    c.failed = True
    return 0


def _skip(mut c: BitCursor, bits: Int):
    """Move a cursor forward, or fail it at its end."""
    if bits > c.end - c.pos:
        c.failed = True
    else:
        c.pos += bits


def _modular(data: List[UInt8], mut at: Int, end: Int) raises -> Int:
    """Return an unsigned number of seven bits a byte, low bits first."""
    var value = 0
    var shift = 0
    while at < end and shift <= 56:
        var byte = Int(data[at])
        at += 1
        value |= (byte & 0x7F) << shift
        if byte & 0x80 == 0:
            return value
        shift += 7
    raise Error("A DWG number has no end")


def _signed_modular(data: List[UInt8], mut at: Int, end: Int) raises -> Int:
    """Return a signed number: the last byte gives six bits and the sign."""
    var value = 0
    var shift = 0
    while at < end and shift <= 28:
        var byte = Int(data[at])
        at += 1
        if byte & 0x80 != 0:
            value |= (byte & 0x7F) << shift
            shift += 7
        else:
            value |= (byte & 0x3F) << shift
            return -value if byte & 0x40 != 0 else value
    raise Error("A DWG number has no end")


@fieldwise_init
struct ObjectPlace(ImplicitlyCopyable):
    """The handle of one object and its offset in the objects section."""

    var handle: Int
    """The handle."""
    var offset: Int
    """The offset of the object's record."""


def dwg_object_map(
    handles: List[UInt8], object_size: Int
) raises -> List[ObjectPlace]:
    """Return the place of each object from the handles section.

    The section is a list of pages. A page starts with its length in two
    bytes, high byte first, and ends with two bytes of a check value. A
    page of length two ends the list. Each entry adds to the last handle
    and to the last offset.

    Args:
        handles: The bytes of the handles section.
        object_size: The number of bytes in the objects section.

    Returns:
        The places, in the order of the section.

    Raises:
        Error: If a page has a length that it cannot have, a number has
            no end, or an offset is outside the objects section.
    """
    var out = List[ObjectPlace]()
    var pos = 0
    while len(handles) - pos >= 4:
        var size = (Int(handles[pos]) << 8) | Int(handles[pos + 1])
        if size == 2:
            break
        if size < 2 or size > 2040 or size > len(handles) - pos - 2:
            raise Error("A DWG handle page has a length that is not valid")
        var end = pos + size
        pos += 2
        var handle = 0
        var offset = 0
        while pos < end:
            handle += _modular(handles, pos, end)
            offset += _signed_modular(handles, pos, end)
            if offset < 0 or offset >= object_size:
                raise Error("A DWG object is outside the objects section")
            out.append(ObjectPlace(handle, offset))
        pos += 2
    return out^


struct ObjectRecord(Copyable, Movable):
    """One object record, opened at its type and its handle."""

    var body: BitCursor
    """The data of the object, after its handle."""
    var refs: BitCursor
    """The handles at the end of the record."""
    var strings: BitCursor
    """The string stream. It has failed when the record has none."""
    var type: Int
    """The object type."""
    var handle: Int
    """The handle of the object."""

    def __init__(out self):
        """Create a record whose cursors have failed."""
        self.body = BitCursor(0, 0, 0, True)
        self.refs = BitCursor(0, 0, 0, True)
        self.strings = BitCursor(0, 0, 0, True)
        self.type = 0
        self.handle = 0


def _strings(data: List[UInt8], body: BitCursor) -> BitCursor:
    """Return the string stream at the end of a record's data.

    The last bit of the data tells whether a stream is there. The 16
    bits before it give its length in bits. A length with its top bit
    set has 16 more bits before it.
    """
    var out = BitCursor(body.base, 0, 0, True)
    if body.end < 17:
        return out
    var flag = BitCursor(body.base, body.end - 1, body.end, False)
    if take(data, flag, 1) == 0:
        return out
    var start = body.end - 17
    var size = BitCursor(body.base, start, body.end, False)
    var bits = take_le(data, size, 2)
    if bits & 0x8000 != 0:
        if start < 16:
            return out
        start -= 16
        size.pos = start
        bits = (bits & 0x7FFF) | (take_le(data, size, 2) << 15)
    if bits > start or start - bits < body.pos:
        return out
    return BitCursor(body.base, start - bits, start, False)


def open_object(
    data: List[UInt8],
    at: Int,
    r2007: Bool = False,
    r2004: Bool = False,
    r14: Bool = False,
) -> ObjectRecord:
    """Return the record of the object at an offset.

    A record starts with its length in bytes, in two bytes or four. An
    `AC1018` or `AC1021` record then gives its type, the bit where its
    handles start, and its handle. A later record gives the number of
    bits that its handles take, and then the data. The data starts with
    the object type and the object's own handle. An `AC1021` record or a
    later one can keep its text in a string stream. An `AC1018` record
    keeps its text in the data.

    Args:
        data: The bytes of the objects section.
        at: The offset of the record.
        r2007: Whether the file is of version `AC1021`.
        r2004: Whether the file is of version `AC1018`.
        r14: Whether the file is of version `AC1014`.

    Returns:
        The record. Its `body` has failed when the record cannot be read.
    """
    var out = ObjectRecord()
    var size = len(data)
    if at < 0 or size - at < 3:
        return out^
    var place = at
    var bytes = Int(data[place]) | (Int(data[place + 1]) << 8)
    place += 2
    if bytes & 0x8000 != 0:
        if size - place < 2:
            return out^
        var high = Int(data[place]) | (Int(data[place + 1]) << 8)
        place += 2
        if high & 0x8000 != 0:
            return out^
        bytes = (bytes & 0x7FFF) | (high << 15)
    if bytes == 0 or bytes > size - place:
        return out^
    var body: BitCursor
    var data_end: Int
    if r14:
        body = BitCursor(place, 0, bytes * 8, False)
        out.type = take_short(data, body)
        data_end = bytes * 8
    elif r2007 or r2004:
        body = BitCursor(place, 0, bytes * 8, False)
        out.type = take_short(data, body)
        data_end = take_le(data, body, 4)
        if data_end < body.pos or data_end > bytes * 8:
            body.failed = True
            data_end = bytes * 8
        body.end = data_end
    else:
        var handle_bits: Int
        try:
            handle_bits = _modular(data, place, size)
        except:
            return out^
        if handle_bits >= bytes * 8:
            return out^
        data_end = bytes * 8 - handle_bits
        body = BitCursor(place, 0, data_end, False)
        var mode = take(data, body, 2)
        if mode < 2:
            out.type = take(data, body, 8) + (0x1F0 if mode == 1 else 0)
        else:
            out.type = take_le(data, body, 2)
    out.handle = take_handle(data, body, 0)
    if out.handle == 0:
        body.failed = True
    out.refs = BitCursor(place, data_end, bytes * 8, False)
    if r2004 or r14:
        out.strings = BitCursor(0, 0, 0, True)
    else:
        out.strings = _strings(data, body)
    out.body = body
    return out^


def take_text(data: List[UInt8], mut strings: BitCursor) -> String:
    """Return the next text of a string stream.

    A text is a bit short with its length and that many 16-bit
    characters, low byte first.

    Args:
        data: The bytes of the section.
        strings: The cursor of the string stream.

    Returns:
        The text. Empty when the cursor has failed. A character that is
        half of a pair is replaced.
    """
    var length = take_short(data, strings)
    if strings.failed or length > (strings.end - strings.pos) // 16:
        strings.failed = True
        return String("")
    var out = String("")
    for _ in range(length):
        var unit = take_le(data, strings, 2)
        if unit == 0:
            continue
        out += chr(0xFFFD if unit >= 0xD800 and unit <= 0xDFFF else unit)
    return out


def take_plain(data: List[UInt8], mut body: BitCursor) -> String:
    """Return the next 8-bit text of an `AC1018` record.

    Args:
        data: The bytes of the section.
        body: The cursor of the data.

    Returns:
        The text. Empty when the cursor has failed.
    """
    var length = take_short(data, body)
    if body.failed or length > (body.end - body.pos) // 8:
        body.failed = True
        return String("")
    var out = String("")
    for _ in range(length):
        var unit = take(data, body, 8)
        if unit != 0:
            out += chr(unit)
    return out


def _label(
    data: List[UInt8],
    mut body: BitCursor,
    mut strings: BitCursor,
    plain: Bool,
) -> String:
    """Return the next text, from the data or from the string stream."""
    if plain:
        return take_plain(data, body)
    return take_text(data, strings)


def _skip_extended(data: List[UInt8], mut c: BitCursor):
    """Skip the extended data at the start of an object."""
    while not c.failed:
        var size = take_short(data, c)
        if size == 0:
            break
        _ = take_handle(data, c, 0)
        _skip(c, 8 * size)


@fieldwise_init
struct EntityHead(ImplicitlyCopyable):
    """The part that every entity has before its own data."""

    var mode: Int
    """Who owns the entity: 0 a block, 1 the paper space, 2 the model space."""
    var owner: Int
    """The handle of the owning block when the mode is zero."""
    var layer: Int
    """The handle of the layer."""
    var color: Int
    """The color index: 0 of the block, 256 of the layer, or its own."""
    var rgb: Int
    """The true color, or minus one."""
    var color_book: Int
    """The handle of the named color, or zero."""
    var transparency: Int
    """The transparency, or minus one when the record gives none."""
    var line_flag: Int
    """The line type: 0 of the layer, 1 of the block, 2 without gaps, and 3
    the line type that `line_type` names."""
    var line_type: Int
    """The handle of the line type, or zero."""
    var line_scale: Float64
    """The scale of the line type's pattern."""
    var line_weight: Int
    """The lineweight, as `lineweight_from_index` returns it."""
    var next: Int
    """The handle of the next entity when the file stores that link."""


def _rgb(value: Int) -> Int:
    """Return the true color of a color value, or minus one.

    The high byte tells what the others are: 0xC2 is a true color.
    """
    return value & 0xFFFFFF if value >> 24 == 0xC2 else -1


def _book_name(book: String, name: String) -> String:
    """Return the DXF name of a color book entry."""
    if book != "" and name != "":
        return String(book, "$", name)
    return name if name != "" else book


def _cmc_name(
    data: List[UInt8],
    mut body: BitCursor,
    mut strings: BitCursor,
    plain: Bool,
) -> String:
    """Return the name of a CMC color, or empty.

    After the RGB value, a byte tells whether a color name and a book
    name follow.
    """
    var flags = take(data, body, 8)
    var name = String("")
    var book = String("")
    if flags & 1 == 1:
        name = take_plain(data, body) if plain else take_text(data, strings)
    if flags & 2 == 2:
        book = take_plain(data, body) if plain else take_text(data, strings)
    if body.failed or (not plain and strings.failed):
        return String("")
    return _book_name(book, name)


def _place_bits(data: List[UInt8], mut record: ObjectRecord):
    """Read the bit size of an `AC1014` record and start its handles."""
    var c = record.body
    var bits = take_le(data, c, 4)
    if c.failed or bits < c.pos or bits > c.end:
        c.failed = True
        record.body = c
        return
    record.refs = BitCursor(c.base, bits, c.end, False)
    c.end = bits
    record.body = c


def entity_head(
    data: List[UInt8],
    mut record: ObjectRecord,
    later: Bool,
    r2007: Bool = False,
    r2004: Bool = False,
    r2000: Bool = False,
    r14: Bool = False,
    embedded: Bool = False,
) -> EntityHead:
    """Read the common part of an entity.

    Args:
        data: The bytes of the objects section.
        record: The record. Its cursors move past the common part.
        later: Whether the file is of version `AC1027` or later.
        r2007: Whether the file is of version `AC1021`.
        r2004: Whether the file is of version `AC1018`.
        r2000: Whether the file is of version `AC1015`.
        r14: Whether the file is of version `AC1014`.
        embedded: Whether the object starts at its entity mode.

    Returns:
        The mode, the owner and the layer. The record's body has failed
        when the part cannot be read.
    """
    var c = record.body
    var refs = record.refs
    # An embedded object starts at its entity mode, with no extended data
    # and no graphic.
    if not embedded:
        _skip_extended(data, c)
    if not embedded and take(data, c, 1) == 1:
        var length: Int
        if r2007 or r2004 or r14:
            length = take_le(data, c, 4)
        else:
            var width = take(data, c, 3)
            length = take_le(data, c, width)
        if length > (c.end - c.pos) // 8:
            c.failed = True
        else:
            _skip(c, length * 8)
    record.body = c
    if r14:
        _place_bits(data, record)
        c = record.body
        refs = record.refs
    var mode = take(data, c, 2)
    var reactors = take_long(data, c)
    var no_dictionary = 0 if r2000 or r14 else take(data, c, 1)
    if later:
        _ = take(data, c, 1)
    var bylayer = True
    var linked = True
    if r14:
        bylayer = take(data, c, 1) == 1
        linked = take(data, c, 1) == 0
    elif r2000:
        linked = take(data, c, 1) == 0
    var color = take_short(data, c)
    var rgb = -1
    var transparency = -1
    if color & 0xC000 == 0x8000:
        rgb = _rgb(take_long(data, c))
    if color & 0x2000 != 0:
        transparency = take_long(data, c)
    var line_scale = take_bd(data, c)
    var linetype = 0 if r14 else take(data, c, 2)
    if r14 and not bylayer:
        linetype = 3
    var material: Int
    var plot: Int
    var shadow: Int
    var visuals = 0
    if r14:
        plot = 0
        material = 0
        shadow = 0
    elif r2004:
        plot = take(data, c, 2)
        material = 0
        shadow = 0
    elif r2007:
        plot = take(data, c, 2)
        material = take(data, c, 2)
        shadow = take(data, c, 8)
    else:
        material = take(data, c, 2)
        plot = take(data, c, 2)
        shadow = take(data, c, 8)
        visuals = take(data, c, 3)
    _ = take_short(data, c)
    var line_weight = LAYER_WEIGHT if r14 else lineweight_from_index(
        take(data, c, 8)
    )
    var owner = 0
    var layer = 0
    var line_type = 0
    var next = 0
    var color_book = 0
    if c.failed or mode == 3 or reactors > (refs.end - refs.pos) // 8:
        c.failed = True
    else:
        if mode == 0:
            owner = take_handle(data, refs, record.handle)
        for _ in range(reactors):
            _ = take_handle(data, refs, record.handle)
        if no_dictionary == 0:
            _ = take_handle(data, refs, record.handle)
        if color & 0x4000 != 0:
            color_book = take_handle(data, refs, record.handle)
        layer = take_handle(data, refs, record.handle)
        var extra = 0
        if linetype == 3:
            line_type = take_handle(data, refs, record.handle)
        if material == 3:
            extra += 1
        if shadow == 3:
            extra += 1
        if plot == 3:
            extra += 1
        for bit in range(3):
            if (visuals >> bit) & 1 == 1:
                extra += 1
        for _ in range(extra):
            _ = take_handle(data, refs, record.handle)
        if (r14 or r2000) and linked:
            _ = take_handle(data, refs, record.handle)
            next = take_handle(data, refs, record.handle)
        if refs.failed:
            c.failed = True
    record.body = c
    record.refs = refs
    return EntityHead(
        mode,
        owner,
        layer,
        min(color & 0x1FF, 256),
        rgb,
        color_book,
        transparency,
        linetype,
        line_type,
        line_scale,
        line_weight,
        next,
    )


def _object_head(
    data: List[UInt8],
    mut record: ObjectRecord,
    later: Bool,
    r2000: Bool = False,
    r14: Bool = False,
    table: Bool = True,
):
    """Read the common part of an object that is not an entity.

    A table record then has a status and the handle of its reference.
    """
    var c = record.body
    var refs = record.refs
    _skip_extended(data, c)
    record.body = c
    if r14:
        _place_bits(data, record)
        c = record.body
        refs = record.refs
    var reactors = take_long(data, c)
    var no_dictionary = 0 if r2000 or r14 else take(data, c, 1)
    if later:
        _ = take(data, c, 1)
    if c.failed or reactors > (refs.end - refs.pos) // 8:
        c.failed = True
    else:
        _ = take_handle(data, refs, record.handle)
        for _ in range(reactors):
            _ = take_handle(data, refs, record.handle)
        if no_dictionary == 0:
            _ = take_handle(data, refs, record.handle)
        # A table record has a status and the handle of its reference.
        if table and not r14:
            _ = take_short(data, c)
            _ = take_handle(data, refs, record.handle)
        if refs.failed:
            c.failed = True
    record.body = c
    record.refs = refs


def _plane(
    data: List[UInt8],
    mut c: BitCursor,
    mut thickness: Float64,
    r14: Bool = False,
) -> V3:
    """Return the extrusion direction of an entity, and keep its thickness."""
    thickness = 0.0
    if r14:
        thickness = take_bd(data, c)
        return take_point(data, c)
    if take(data, c, 1) == 0:
        thickness = take_bd(data, c)
    if take(data, c, 1) == 1:
        return v3(0.0, 0.0, 1.0)
    return take_point(data, c)


def _find(handles: List[Int], handle: Int) -> Int:
    """Return the index of a handle in a list, or -1."""
    for index in range(len(handles)):
        if handles[index] == handle:
            return index
    return -1


def _polyline(
    data: List[UInt8], mut c: BitCursor, layer: LayerId, r14: Bool = False
) raises -> Entity:
    """Return the polyline of an `LWPOLYLINE` record.

    An `AC1012` or `AC1014` record stores each vertex as two whole
    doubles. A later record stores the first vertex that way, and each
    later vertex as two default doubles.
    """
    var flags = take_short(data, c)
    var constant = 0.0
    if flags & 4 != 0:
        constant = take_bd(data, c)
    var elevation = 0.0
    if flags & 8 != 0:
        elevation = take_bd(data, c)
    var thickness = 0.0
    if flags & 2 != 0:
        thickness = take_bd(data, c)
    var normal = v3(0.0, 0.0, 1.0)
    if flags & 1 != 0:
        normal = take_point(data, c)
    var count = take_long(data, c)
    var bulge_count = take_long(data, c) if flags & 16 != 0 else 0
    var id_count = take_long(data, c) if flags & 1024 != 0 else 0
    var width_count = take_long(data, c) if flags & 32 != 0 else 0
    if (
        c.failed
        or count == 0
        or bulge_count > count
        or width_count > count
        or id_count > count
    ):
        raise Error("A DWG polyline has counts that are not valid")
    if count > (c.end - c.pos) // 4:
        raise Error("A DWG polyline has more vertices than its record")
    var points = List[V3]()
    var bulges = List[Float64]()
    var starts = List[Float64]()
    var ends = List[Float64]()
    var x = take_double(data, c)
    var y = take_double(data, c)
    points.append(v3(x, y, elevation))
    for _ in range(count - 1):
        if r14:
            x = take_double(data, c)
            y = take_double(data, c)
        else:
            x = take_dd(data, c, x)
            y = take_dd(data, c, y)
        points.append(v3(x, y, elevation))
    for index in range(count):  # pragma: no branch
        bulges.append(take_bd(data, c) if index < bulge_count else 0.0)
    var ids = List[Int]()
    for _ in range(id_count):
        ids.append(take_long(data, c))
    for index in range(count):  # pragma: no branch
        if index < width_count:
            starts.append(take_bd(data, c))
            ends.append(take_bd(data, c))
        else:
            starts.append(constant)
            ends.append(constant)
    if c.failed:
        raise Error("A DWG polyline ends before its vertices")
    var out = polyline_entity(layer, points^, bulges^, flags & 512 != 0)
    out.lightweight = True
    out.uniform_width = constant > 0.0 and width_count == 0
    out.vertex_ids = ids^
    out.pline_gen = flags & 256 != 0
    out.extrusion = normal
    out.thickness = thickness
    var wide = constant > 0.0
    for index in range(len(starts)):  # pragma: no branch
        if starts[index] > 0.0 or ends[index] > 0.0:
            wide = True
    if wide:
        out.start_widths = starts^
        out.end_widths = ends^
    return out^


def _spline(
    data: List[UInt8], mut c: BitCursor, later: Bool, layer: LayerId
) raises -> Entity:
    """Return the spline of a `SPLINE` record."""
    var scenario = take_long(data, c)
    var method = 0
    var spacing = 0
    if later:
        method = take_long(data, c)
        spacing = take_long(data, c)
        if method & 1 == 1:
            scenario = 2
        if spacing == 15:
            scenario = 1
    var degree = take_long(data, c)
    if c.failed or (scenario != 1 and scenario != 2):
        raise Error("A DWG spline has a layout that is not read")
    if scenario == 2:
        # Fit points: a tolerance, two tangents and the points.
        var fit = take_bd(data, c)
        var start = take_point(data, c)
        var end = take_point(data, c)
        var count = take_long(data, c)
        if c.failed or 6 * count > c.end - c.pos:
            raise Error("A DWG spline has more values than its record")
        if degree < 1 or degree > 3 or spacing > 2 or method & 15 != method:
            raise Error("A DWG spline of fit points is not a plain cubic")
        var fits = List[V3]()
        for _ in range(count):
            fits.append(take_point(data, c))
        if c.failed:
            raise Error("A DWG spline ends before its values")
        var fitted: Entity
        if degree == 1:
            fitted = linear_spline_entity(layer, fits, method & 4 != 0)
        else:
            fitted = fitted_spline_entity(
                layer, fits, spacing, start, end, method & 4 != 0
            )
        apply_spline_tolerances(fitted, 0.0000001, 0.0000001, fit)
        return fitted^
    _ = take(data, c, 1)
    var closed = take(data, c, 1) == 1
    _ = take(data, c, 1)
    var knot = take_bd(data, c)
    var control = take_bd(data, c)
    var knot_count = take_long(data, c)
    var point_count = take_long(data, c)
    var weighted = take(data, c, 1) == 1
    if c.failed or 2 * knot_count + 6 * point_count > c.end - c.pos:
        raise Error("A DWG spline has more values than its record")
    var knots = List[Float64]()
    var points = List[V3]()
    var weights = List[Float64]()
    for _ in range(knot_count):
        knots.append(take_bd(data, c))
    for _ in range(point_count):
        points.append(take_point(data, c))
        if weighted:
            weights.append(take_bd(data, c))
    if c.failed:
        raise Error("A DWG spline ends before its values")
    var out = spline_entity(layer, degree, knots^, points^, weights^, closed)
    apply_spline_tolerances(out, knot, control, 0.0000000001)
    return out^


def _flat(data: List[UInt8], mut c: BitCursor, z: Float64) -> V3:
    """Return a point of two whole doubles at an elevation."""
    var x = take_double(data, c)
    return v3(x, take_double(data, c), z)


def _hatch_loop(
    data: List[UInt8],
    mut c: BitCursor,
    z: Float64,
    mut points: List[V3],
    mut bulges: List[Float64],
    fitted: Bool = True,
) raises -> Int:
    """Append the vertices of one loop of a `HATCH` record.

    Returns:
        The flags of the loop.
    """
    var flags = take_long(data, c)
    if flags & 2 != 0:
        var bulged = take(data, c, 1) == 1
        _ = take(data, c, 1)
        var count = take_long(data, c)
        if c.failed or 128 * count > c.end - c.pos:
            raise Error("A DWG hatch has more vertices than its record")
        for _ in range(count):
            points.append(_flat(data, c, z))
            bulges.append(take_bd(data, c) if bulged else 0.0)
    else:
        var count = take_long(data, c)
        if c.failed or 8 * count > c.end - c.pos:
            raise Error("A DWG hatch has more edges than its record")
        for _ in range(count):
            var kind = take(data, c, 8)
            if kind == 1:
                points.append(_flat(data, c, z))
                bulges.append(0.0)
                _ = _flat(data, c, z)
            elif kind == 2 or kind == 3:
                var center = _flat(data, c, z)
                var major = v3(0.0, 0.0, 0.0)
                if kind == 3:
                    major = _flat(data, c, z)
                var size_or_ratio = take_bd(data, c)
                var start = Angle64(take_bd(data, c), RADIAN)
                var end = Angle64(take_bd(data, c), RADIAN)
                var ccw = take(data, c, 1) == 1
                if c.failed:
                    raise Error("A DWG hatch ends before its edges")
                if kind == 2:
                    loop_arc(
                        points, bulges, center, size_or_ratio, start, end, ccw
                    )
                elif size_or_ratio > 0.0:
                    loop_ellipse(
                        points,
                        bulges,
                        center,
                        major,
                        size_or_ratio,
                        start,
                        end,
                        ccw,
                    )
            elif kind == 4:
                var degree = take_long(data, c)
                var rational = take(data, c, 1) == 1
                _ = take(data, c, 1)
                var knot_count = take_long(data, c)
                var control_count = take_long(data, c)
                if (
                    c.failed
                    or 2 * knot_count + 128 * control_count > c.end - c.pos
                ):
                    raise Error(
                        "A DWG hatch spline has more values than its record"
                    )
                var knots = List[Float64]()
                var controls = List[V3]()
                var weights = List[Float64]()
                for _ in range(knot_count):
                    knots.append(take_bd(data, c))
                for _ in range(control_count):
                    controls.append(_flat(data, c, z))
                    if rational:
                        weights.append(take_bd(data, c))
                # The fit points of a spline edge start in version `AC1024`.
                var fits = take_long(data, c) if fitted else 0
                if c.failed or 128 * fits > c.end - c.pos:
                    raise Error(
                        "A DWG hatch spline has more values than its record"
                    )
                for _ in range(fits):
                    var fit = _flat(data, c, z)
                    if control_count == 0:
                        points.append(fit)
                        bulges.append(0.0)
                if fits > 0:
                    _ = _flat(data, c, z)
                    _ = _flat(data, c, z)
                if c.failed:
                    raise Error("A DWG hatch ends before its edges")
                if control_count > 0:
                    loop_curve(points, bulges, degree, knots, controls, weights)
            else:
                raise Error("A DWG hatch edge has a type that is not known")
    # The count of the source objects. Their handles are not read.
    _ = take_long(data, c)
    if c.failed:
        raise Error("A DWG hatch ends before its loops")
    return flags


def _hatch(
    data: List[UInt8],
    record: ObjectRecord,
    layer: LayerId,
    plain: Bool = False,
    shaded: Bool = True,
    fitted: Bool = True,
) raises -> Entity:
    """Return the hatch of a `HATCH` record: its loops and pattern name.

    A record of version `AC1018` or later starts with the colors of a
    gradient fill. The reader keeps the colors, the angle and the name
    of a gradient. The lines of the pattern come after the loops. The
    seed points come last. A loop with fewer than two vertices is not
    kept.
    """
    var strings = record.strings
    if not plain and strings.failed:
        raise Error("A DWG hatch has no string stream")
    var c = record.body
    if not plain:
        c.end = strings.pos
    var gradient = False
    var gradient_angle = 0.0
    var gradient_shift = 0.0
    var gradient_tint = 0.0
    var gradient_single = False
    var gradient_name = String("")
    var gradient_rgb = List[Int]()
    var gradient_aci = List[Int]()
    if shaded:
        gradient = take_long(data, c) != 0
        _ = take_long(data, c)
        gradient_angle = take_bd(data, c)
        gradient_shift = take_bd(data, c)
        gradient_single = take_long(data, c) != 0
        gradient_tint = take_bd(data, c)
        var colors = take_long(data, c)
        if c.failed or 14 * colors > c.end - c.pos:
            raise Error("A DWG hatch has more colors than its record")
        for _ in range(colors):
            _ = take_bd(data, c)
            gradient_aci.append(take_short(data, c))
            var packed = take_long(data, c)
            var rgb = _rgb(packed)
            gradient_rgb.append(rgb if rgb >= 0 else packed & 0xFFFFFF)
            var named = take(data, c, 8)
            if named & 1 != 0:
                _ = _label(data, c, strings, plain)
            if named & 2 != 0:
                _ = _label(data, c, strings, plain)
        gradient_name = _label(data, c, strings, plain)
    var z = take_bd(data, c)
    var normal = take_point(data, c)
    var pattern = _label(data, c, strings, plain)
    var solid = take(data, c, 1) == 1
    _ = take(data, c, 1)
    var count = take_long(data, c)
    if c.failed or (not plain and strings.failed) or 6 * count > c.end - c.pos:
        raise Error("A DWG hatch has more loops than its record")
    var points = List[V3]()
    var bulges = List[Float64]()
    var loops = List[Int]()
    var derived = False
    for _ in range(count):
        var before = len(points)
        var flags = _hatch_loop(data, c, z, points, bulges, fitted)
        if flags & 4 != 0:
            derived = True
        if len(points) - before >= 2:
            loops.append(len(points) - before)
        else:
            while len(points) > before:
                _ = points.pop()
                _ = bulges.pop()
    var out = hatch_entity(layer, pattern, solid, points^, bulges^, loops^)
    out.extrusion = normal
    if gradient:
        out.gradient = True
        out.gradient_name = gradient_name
        out.gradient_angle = gradient_angle
        out.gradient_shift = gradient_shift
        out.gradient_tint = gradient_tint
        out.gradient_single = gradient_single
        out.gradient_rgb = gradient_rgb^
        out.gradient_aci = gradient_aci^
    var style = take_short(data, c)
    if not c.failed:
        out.hatch_style = style
    if not solid:
        out.pattern = _pattern_lines(data, c)
    else:
        _ = take_short(data, c)
    if derived:
        _ = take_bd(data, c)
    var seeds = take_long(data, c)
    if not c.failed and 16 * seeds <= c.end - c.pos:
        for _ in range(seeds):
            out.seeds.append(_flat(data, c, z))
    return out^


def _pattern_lines(data: List[UInt8], mut c: BitCursor) -> List[PatternLine]:
    """Return the lines of the pattern after the loops of a hatch.

    The list is empty when the lines cannot be read.
    """
    var out = List[PatternLine]()
    _ = take_short(data, c)
    _ = take_bd(data, c)
    _ = take_bd(data, c)
    _ = take(data, c, 1)
    var count = take_short(data, c)
    for _ in range(count):
        var angle = Angle64(take_bd(data, c), RADIAN)
        var x = take_bd(data, c)
        var base = v3(x, take_bd(data, c), 0.0)
        x = take_bd(data, c)
        var step = v3(x, take_bd(data, c), 0.0)
        var dashes = List[Float64]()
        for _ in range(take_short(data, c)):
            if c.failed:
                break
            dashes.append(take_bd(data, c))
        if c.failed:
            return List[PatternLine]()
        out.append(PatternLine(angle, base, step, dashes^))
    return out^


def _named_color(
    data: List[UInt8],
    mut c: BitCursor,
    mut strings: BitCursor,
    plain: Bool = False,
):
    """Move past a color. Its name and its book are in the string stream."""
    _ = take_short(data, c)
    _ = take_long(data, c)
    var named = take(data, c, 8)
    if named > 3:
        c.failed = True
        return
    if named & 1 != 0:
        _ = _label(data, c, strings, plain)
    if named & 2 != 0:
        _ = _label(data, c, strings, plain)


def _breaks(data: List[UInt8], mut c: BitCursor) raises:
    """Move past the breaks of a leader: two points each."""
    var count = take_long(data, c)
    if c.failed or 12 * count > c.end - c.pos:
        raise Error("A DWG multileader has more breaks than its record")
    for _ in range(2 * count):
        _ = take_point(data, c)


struct _DwgMark(Copyable, Movable):
    """The tag, the default text and the place of one attribute definition."""

    var tag: String
    """The name of the value."""
    var value: String
    """The default text."""
    var at: V3
    """The left end of the baseline in the block."""
    var height: Float64
    """The height of a capital letter in the block."""
    var rotation: Float64
    """The angle of the baseline in the block, in radians."""
    var block: Int
    """The block that holds the definition."""
    var invisible: Bool
    """Whether the attribute is not drawn when `$ATTMODE` is one."""

    def __init__(
        out self,
        tag: String,
        value: String,
        at: V3,
        height: Float64,
        rotation: Float64,
        block: Int,
        invisible: Bool = False,
    ):
        """Create a mark from a definition."""
        self.tag = tag
        self.value = value
        self.at = at
        self.height = height
        self.rotation = rotation
        self.block = block
        self.invisible = invisible


def _multileader(
    data: List[UInt8],
    record: ObjectRecord,
    layer: LayerId,
    block_handles: List[Int],
    block_ids: List[BlockId],
    drawing: Drawing,
    marks: Dict[Int, _DwgMark],
    plain: Bool = False,
    r2010: Bool = False,
) raises -> List[Entity]:
    """Return the leader lines and the content of a `MULTILEADER` record.

    Each leader line becomes an open polyline. It ends at the point
    where its branch meets the content, and then at the end of the
    landing when the branch has one. The text becomes a text entity
    without its format codes. Content that is a block becomes an insert
    of that block. When the arrow size is above zero, each line also
    keeps a closed triangle at its first vertex. A record of version
    `AC1024` or later starts with a version. Each line of those versions
    then has its own type, color, weight and arrow size.
    """
    var strings = record.strings
    var c = record.body
    if plain:
        strings = BitCursor(c.base, 0, 0, False)
    elif strings.failed:
        # A record with no text has no stream, and a bit that says so.
        c.end -= 1
        strings = BitCursor(c.base, 0, 0, False)
    else:
        c.end = strings.pos
    var out = List[Entity]()
    var pending = List[Entity]()
    var sizes = List[Float64]()
    var lines_read = 0
    if r2010:
        var version = take_short(data, c)
        if c.failed or version < 1 or version > 2:
            raise Error("A DWG multileader has a version that is not read")
    var branches = take_long(data, c)
    if c.failed or 12 * branches > c.end - c.pos:
        raise Error("A DWG multileader has more branches than its record")
    for _ in range(branches):
        var has_last = take(data, c, 1) == 1
        var has_landing = take(data, c, 1) == 1
        var last = v3(0.0, 0.0, 0.0)
        var along = v3(0.0, 0.0, 0.0)
        if has_last:
            last = take_point(data, c)
        if has_landing:
            along = take_point(data, c)
        _breaks(data, c)
        _ = take_long(data, c)
        var reach = take_bd(data, c)
        var lines = take_long(data, c)
        if c.failed or 20 * lines > c.end - c.pos:
            raise Error("A DWG multileader has more lines than its record")
        for _ in range(lines):
            var count = take_long(data, c)
            if c.failed or 6 * count > c.end - c.pos:
                raise Error("A DWG multileader has more points than its record")
            var points = List[V3]()
            var bulges = List[Float64]()
            for _ in range(count):
                points.append(take_point(data, c))
                bulges.append(0.0)
            _breaks(data, c)
            _ = take_long(data, c)
            # The values that this line has in place of its style's.
            var line_arrow = 0.0
            if r2010:
                _ = take_short(data, c)
                _named_color(data, c, strings, plain)
                _ = take_long(data, c)
                line_arrow = take_bd(data, c)
                _ = take_long(data, c)
            if has_last:
                points.append(last)
                bulges.append(0.0)
                if has_landing:
                    points.append(
                        v3(
                            last.x + along.x * reach,
                            last.y + along.y * reach,
                            last.z + along.z * reach,
                        )
                    )
                    bulges.append(0.0)
            if c.failed:
                raise Error("A DWG multileader ends before its lines")
            lines_read += 1
            if len(points) >= 2:
                pending.append(polyline_entity(layer, points^, bulges^, False))
                sizes.append(line_arrow)
        if r2010:
            _ = take_short(data, c)
    # The content: a scale, a base point, the text height, the arrow
    # size, the landing gap and four attachments.
    _ = take_bd(data, c)
    _ = take_point(data, c)
    var height = take_bd(data, c)
    var arrow = take_bd(data, c)
    _ = take_bd(data, c)
    for _ in range(4):
        _ = take_short(data, c)
    var has_text = False
    var text_on = take(data, c, 1) == 1
    var text = String("")
    var at = v3(0.0, 0.0, 0.0)
    var rotation = 0.0
    if text_on:
        text = _label(data, c, strings, plain)
        _ = take_point(data, c)
        at = take_point(data, c)
        _ = take_point(data, c)
        rotation = take_bd(data, c)
        if c.failed or (not plain and strings.failed):
            raise Error("A DWG multileader ends before its text")
        has_text = height > 0.0
    var has_block = False
    var block_at = v3(0.0, 0.0, 0.0)
    var block_scale = v3(1.0, 1.0, 1.0)
    var block_turn = 0.0
    if not text_on and take(data, c, 1) == 1:
        has_block = True
        _ = take_point(data, c)
        block_at = take_point(data, c)
        block_scale = take_point(data, c)
        block_turn = take_bd(data, c)
        _named_color(data, c, strings, plain)
        for _ in range(16):
            _ = take_bd(data, c)
        if c.failed:
            raise Error("A DWG multileader ends before its block")
    if c.failed:
        raise Error("A DWG multileader ends before its content")
    for index in range(len(pending)):
        var line = pending[index].copy()
        var size = sizes[index]
        if not size > 0.0:
            size = arrow
        out.append(line.copy())
        if size > 0.0 and length(line.points[1] - line.points[0]) > 0.0:
            out.append(
                leader_arrow(layer, line.points[0], line.points[1], size)
            )
    if has_text:
        var content = text_entity(
            layer,
            at,
            height,
            Angle64(rotation, RADIAN),
            plain_text(text),
        )
        content.anchor = TOP_LEFT_ANCHOR
        out.append(content^)
    if (
        has_block
        and block_scale.x != 0.0
        and block_scale.y != 0.0
        and block_scale.z != 0.0
    ):
        var refs = record.refs
        if r2010:
            for _ in range(lines_read):
                _ = take_handle(data, refs, record.handle)
                _ = take_handle(data, refs, record.handle)
        var found = _find(block_handles, take_handle(data, refs, record.handle))
        if found >= 0:
            var placed = insert_entity(
                layer,
                block_ids[found],
                block_at,
                block_scale,
                Angle64(block_turn, RADIAN),
            )
            _keep_dwg_labels(
                data,
                c,
                refs,
                record.handle,
                strings,
                plain,
                r2010,
                drawing,
                marks,
                placed,
            )
            out.append(placed^)
    return out^


def _placed_dwg_mark(
    base: V3, insert: Entity, mark: _DwgMark, text: String
) -> Attribute:
    """Return an attribute of an insert from a definition of its block."""
    var angle = insert.start.to(RADIAN)
    var c = cos(angle)
    var s = sin(angle)
    var x = (mark.at.x - base.x) * insert.scale.x
    var y = (mark.at.y - base.y) * insert.scale.y
    var at = v3(
        insert.points[0].x + x * c - y * s,
        insert.points[0].y + x * s + y * c,
        insert.points[0].z + (mark.at.z - base.z) * insert.scale.z,
    )
    var height = mark.height * abs(insert.scale.x)
    if not height > 0.0:
        height = 1.0
    return Attribute(
        mark.tag,
        text,
        at,
        height,
        Angle64(mark.rotation + angle, RADIAN),
        mark.invisible,
    )


def _keep_dwg_labels(
    data: List[UInt8],
    mut c: BitCursor,
    mut refs: BitCursor,
    handle: Int,
    mut strings: BitCursor,
    plain: Bool,
    r2010: Bool,
    drawing: Drawing,
    marks: Dict[Int, _DwgMark],
    mut insert: Entity,
) raises:
    """Put the block attributes of a DWG multileader on its insert.

    The rest of the context comes first. Then the record gives the
    style fields and one label for each attribute of the block.
    """
    if not insert.block.is_valid():
        return
    _ = take_point(data, c)
    _ = take_point(data, c)
    _ = take_point(data, c)
    _ = take(data, c, 1)
    if r2010:
        _ = take_short(data, c)
        _ = take_short(data, c)
    _ = take_long(data, c)
    _ = take_short(data, c)
    _named_color(data, c, strings, plain)
    _ = take_long(data, c)
    _ = take(data, c, 1)
    _ = take(data, c, 1)
    _ = take_bd(data, c)
    _ = take_bd(data, c)
    _ = take_short(data, c)
    _ = take_short(data, c)
    _ = take_short(data, c)
    _ = take_short(data, c)
    _ = take_short(data, c)
    _named_color(data, c, strings, plain)
    _ = take(data, c, 1)
    _named_color(data, c, strings, plain)
    _ = take_point(data, c)
    _ = take_bd(data, c)
    _ = take_short(data, c)
    _ = take(data, c, 1)
    var arrows = 0
    if not r2010:
        arrows = take_long(data, c)
        if c.failed or arrows > 1000:
            return
        for _ in range(arrows):
            _ = take(data, c, 1)
    var labels = take_long(data, c)
    if c.failed or labels > 1000:
        return
    var texts = List[String]()
    var indexes = List[Int]()
    for _ in range(labels):
        texts.append(_label(data, c, strings, plain))
        indexes.append(take_short(data, c))
        _ = take_bd(data, c)
    if c.failed:
        return
    _ = take_handle(data, refs, handle)
    _ = take_handle(data, refs, handle)
    _ = take_handle(data, refs, handle)
    _ = take_handle(data, refs, handle)
    _ = take_handle(data, refs, handle)
    if not r2010:
        for _ in range(arrows):
            _ = take_handle(data, refs, handle)
    var base = drawing.blocks[insert.block.value].base
    var seen = Dict[String, Bool]()
    for index in range(labels):
        var named = take_handle(data, refs, handle)
        var mark = _DwgMark(
            String(""), String(""), v3(0.0, 0.0, 0.0), 1.0, 0.0, -1
        )
        var found = False
        if named in marks:
            mark = marks[named].copy()
            found = True
        elif indexes[index] > 0 and indexes[index] <= len(
            drawing.blocks[insert.block.value].definitions
        ):
            ref definition = drawing.blocks[insert.block.value].definitions[
                indexes[index] - 1
            ]
            mark = _DwgMark(
                definition.tag,
                definition.value,
                v3(0.0, 0.0, 0.0),
                1.0,
                0.0,
                insert.block.value,
                definition.invisible,
            )
            found = True
        if found:
            var text = texts[index]
            if text == "":
                text = mark.value
            insert.attributes.append(
                _placed_dwg_mark(base, insert, mark, plain_text(text))
            )
            seen[mark.tag.upper()] = True
    for key in range(len(drawing.blocks[insert.block.value].definitions)):
        ref definition = drawing.blocks[insert.block.value].definitions[key]
        if definition.tag.upper() in seen:
            continue
        var mark = _DwgMark(
            definition.tag,
            definition.value,
            v3(0.0, 0.0, 0.0),
            1.0,
            0.0,
            insert.block.value,
            definition.invisible,
        )
        for pair in marks.items():
            if (
                pair.value.block == insert.block.value
                and pair.value.tag.upper() == definition.tag.upper()
            ):
                mark = pair.value.copy()
                break
        insert.attributes.append(
            _placed_dwg_mark(base, insert, mark, definition.value)
        )


def _paragraph(
    data: List[UInt8],
    mut record: ObjectRecord,
    layer: LayerId,
    plain: Bool = False,
    tall: Bool = True,
    text_size: Float64 = 0.0,
) raises -> Entity:
    """Return the text of an `MTEXT` record, without its format codes.

    The point is the place where the paragraph is attached. The angle
    is the angle of the direction of its lines. A record of version
    `AC1021` or later has a rectangle height after the rectangle width.
    A record that keeps its text in the data then has a drawing
    direction and two extent sizes before the text.
    """
    var strings = record.strings
    if not plain and strings.failed:
        raise Error("A DWG paragraph has no string stream")
    var c = record.body
    if not plain:
        c.end = strings.pos
    var at = take_point(data, c)
    var normal = take_point(data, c)
    var along = take_point(data, c)
    var wrap = take_bd(data, c)
    if tall:
        _ = take_bd(data, c)
    var height = take_bd(data, c)
    var anchor = TextAnchor(take_short(data, c))
    if plain:
        _ = take_short(data, c)
        _ = take_bd(data, c)
        _ = take_bd(data, c)
    var text = _label(data, c, strings, plain)
    if c.failed or (not plain and strings.failed):
        raise Error("A DWG paragraph ends before its data")
    record.body = c
    record.strings = strings
    if not height > 0.0 and text_size > 0.0:
        height = text_size
    var out = text_entity(
        layer,
        at,
        height,
        Angle64(atan2(along.y, along.x), RADIAN),
        text,
    )
    out.paragraph = text
    out.radius = paragraph_height(text, height)
    out.font = paragraph_font(text, "")
    out.anchor = anchor
    out.wrap = max(wrap, 0.0)
    out.extrusion = normal
    if not anchor.is_valid() or anchor.value == 0:
        out.anchor = TOP_LEFT_ANCHOR
    return out^


struct TextParts(Copyable, Movable):
    """The fields of a `TEXT`, an `ATTRIB` or an `ATTDEF` record."""

    var at: V3
    """The left end of the baseline."""
    var height: Float64
    """The height of a capital letter."""
    var rotation: Float64
    """The angle of the baseline, in radians."""
    var width: Float64
    """The width of the characters. One is the width of the font."""
    var width_default: Bool
    """Whether the record left the width to the style."""
    var oblique: Angle64
    """The slant of the characters."""
    var oblique_default: Bool
    """Whether the record left the slant to the style."""
    var text: String
    """The characters."""
    var tag: String
    """The tag of an attribute. Empty for a text."""
    var prompt: String
    """The prompt of an attribute definition."""
    var constant: Bool
    """Whether an attribute definition is constant."""
    var invisible: Bool
    """Whether the attribute is not drawn when `$ATTMODE` is one."""
    var extrusion: V3
    """The extrusion direction."""
    var thickness: Float64
    """The thickness of the text."""
    var generation: Int
    """The generation flags of the text."""

    def __init__(out self):
        """Create fields with no text."""
        self.at = v3(0.0, 0.0, 0.0)
        self.height = 0.0
        self.rotation = 0.0
        self.width = 1.0
        self.width_default = True
        self.oblique = Angle64(0.0, RADIAN)
        self.oblique_default = True
        self.text = String("")
        self.tag = String("")
        self.prompt = String("")
        self.constant = False
        self.invisible = False
        self.extrusion = v3(0.0, 0.0, 1.0)
        self.thickness = 0.0
        self.generation = 0


def _after_paragraph(
    data: List[UInt8],
    mut c: BitCursor,
    mut refs: BitCursor,
    handle: Int,
    mut strings: BitCursor,
):
    """Move past the fields of an `MTEXT` that follow its text.

    A record of version `AC1032` then has a background, columns and the
    handle of its style.
    """
    _ = take_short(data, c)
    _ = take_bd(data, c)
    _ = take(data, c, 1)
    var flags = take_long(data, c)
    if flags & 1 != 0 or flags & 0x10 != 0:
        _ = take_long(data, c)
        _named_color(data, c, strings, False)
        _ = take_long(data, c)
    if take(data, c, 1) == 1:
        _ = take_short(data, c)
        _ = take(data, c, 1)
        _ = take_handle(data, refs, handle)
        _ = take_long(data, c)
        _ = take_point(data, c)
        _ = take_point(data, c)
        for _ in range(4):
            _ = take_bd(data, c)
    var columns = take_short(data, c)
    if columns != 0:
        var count = take_long(data, c)
        _ = take_bd(data, c)
        _ = take_bd(data, c)
        var auto = take(data, c, 1) == 1
        _ = take(data, c, 1)
        if not auto and columns == 2:
            if c.failed or count > (c.end - c.pos) // 2:
                c.failed = True
                return
            for _ in range(count):
                _ = take_bd(data, c)
    _ = take_handle(data, refs, handle)


def _paragraph_attribute(
    data: List[UInt8], mut record: ObjectRecord, mut out: TextParts
) raises:
    """Read the paragraph, the tag and the flags of a multiline attribute.

    The paragraph is an `MTEXT` that starts at its entity mode.
    The tag follows the annotative data of that paragraph.
    """
    var nested = record.copy()
    _ = entity_head(data, nested, True, False, False, False, False, True)
    if nested.body.failed:
        raise Error("A DWG attribute paragraph has no common data")
    var para = _paragraph(data, nested, LayerId(0), False, True)
    var body = nested.body
    var refs = nested.refs
    var strings = nested.strings
    _ = take_short(data, body)
    _ = take_bd(data, body)
    _ = take_bd(data, body)
    _after_paragraph(data, body, refs, record.handle, strings)
    var size = take_short(data, body)
    if body.failed or size > (body.end - body.pos) // 8:
        raise Error("A DWG attribute paragraph ends before its data")
    if size > 0:
        _skip(body, size * 8)
        _ = take_handle(data, refs, record.handle)
        _ = take_short(data, body)
    out.text = plain_text(para.text)
    out.at = para.points[0]
    out.height = para.radius
    out.rotation = para.start.to(RADIAN)
    out.extrusion = para.extrusion
    out.tag = take_text(data, strings)
    _ = take_short(data, body)
    var flags = take(data, body, 8)
    out.constant = flags & 2 != 0
    out.invisible = flags & 1 != 0
    _ = take(data, body, 1)
    if record.type == TYPE_DEFINITION:
        out.prompt = take_text(data, strings)
    record.body = body
    record.refs = refs
    record.strings = strings
    if body.failed or strings.failed or out.tag == "":
        raise Error("A DWG attribute has no tag")


def _text_parts(
    data: List[UInt8],
    mut record: ObjectRecord,
    newest: Bool,
    plain: Bool = False,
    r14: Bool = False,
    r2010: Bool = False,
) raises -> TextParts:
    """Return the fields of a text record whose common part is read.

    An attribute of version `AC1024` or later starts with a version.
    The newest files then give a kind. A kind above one holds a
    paragraph. The tag comes next. A record that keeps its text in a
    string stream keeps the tag there, and a definition's prompt after
    the tag. A field length and the flags follow. A lock bit starts in
    version `AC1021`. An `AC1012` or `AC1014` attribute keeps those
    texts in the data, after the text fields. It has no lock bit.
    """
    var strings = record.strings
    if not plain and strings.failed:
        raise Error("A DWG text has no string stream")
    var out = TextParts()
    var c = record.body
    if not plain:
        c.end = strings.pos
    if r14:
        var z14 = take_bd(data, c)
        var x14 = take_double(data, c)
        var y14 = take_double(data, c)
        _ = take_double(data, c)
        _ = take_double(data, c)
        out.extrusion = take_point(data, c)
        out.thickness = take_bd(data, c)
        out.oblique = Angle64(take_bd(data, c), RADIAN)
        out.oblique_default = False
        out.rotation = take_bd(data, c)
        out.height = take_bd(data, c)
        out.width = take_bd(data, c)
        out.width_default = False
        out.at = v3(x14, y14, z14)
        out.text = take_plain(data, c)
        out.generation = take_short(data, c)
        _ = take_short(data, c)
        _ = take_short(data, c)
        if record.type != TYPE_TEXT:
            out.tag = take_plain(data, c)
            _ = take_short(data, c)
            var older = take(data, c, 8)
            out.constant = older & 2 != 0
            out.invisible = older & 1 != 0
            if record.type == TYPE_DEFINITION:
                out.prompt = take_plain(data, c)
            if out.tag == "":
                raise Error("A DWG attribute has no tag")
        if c.failed:
            raise Error("A DWG text ends before its data")
        return out^
    var flags = take(data, c, 8)
    var z = 0.0
    if flags & 1 == 0:
        z = take_double(data, c)
    var x = take_double(data, c)
    var y = take_double(data, c)
    if flags & 2 == 0:
        _ = take_dd(data, c, x)
        _ = take_dd(data, c, y)
    if take(data, c, 1) == 0:
        out.extrusion = take_point(data, c)
    if take(data, c, 1) == 0:
        out.thickness = take_bd(data, c)
    if flags & 4 == 0:
        out.oblique = Angle64(take_double(data, c), RADIAN)
        out.oblique_default = False
    if flags & 8 == 0:
        out.rotation = take_double(data, c)
    out.height = take_double(data, c)
    if flags & 16 == 0:
        out.width = take_double(data, c)
        out.width_default = False
    out.at = v3(x, y, z)
    out.text = _label(data, c, strings, plain)
    if flags & 32 == 0:
        out.generation = take_short(data, c)
    for bit in range(6, 8):
        if (flags >> bit) & 1 == 0:
            _ = take_short(data, c)
    if record.type != TYPE_TEXT:
        if r2010:
            _ = take(data, c, 8)
        var kind = take(data, c, 8) if newest else 1
        if newest and kind > 1:
            record.body = c
            record.strings = strings
            _paragraph_attribute(data, record, out)
            return out^
        out.tag = _label(data, c, strings, plain)
        _ = take_short(data, c)
        var flags = take(data, c, 8)
        out.constant = flags & 2 != 0
        out.invisible = flags & 1 != 0
        if not plain:
            _ = take(data, c, 1)
        if record.type == TYPE_DEFINITION:
            out.prompt = _label(data, c, strings, plain)
        if out.tag == "":
            raise Error("A DWG attribute has no tag")
    if c.failed or (not plain and strings.failed):
        raise Error("A DWG text ends before its data")
    return out^


def _chain(
    data: List[UInt8],
    offsets: Dict[Int, Int],
    first: Int,
    last: Int,
    later: Bool,
    r2007: Bool,
    r2004: Bool,
    r2000: Bool,
    r14: Bool,
) raises -> List[Int]:
    """Return the handles from the first owned entity through the last."""
    var out = List[Int]()
    var at = first
    for _ in range(100000):
        if at == 0:
            break
        out.append(at)
        if at == last:
            return out^
        var offset = offsets.get(at, -1)
        var record = open_object(data, offset, r2007, r2004, r14)
        if record.body.failed:
            raise Error("A DWG chain names an object that cannot be read")
        var head = entity_head(data, record, later, r2007, r2004, r2000, r14)
        at = head.next
    raise Error("A DWG chain does not reach its last object")


def _owned(
    data: List[UInt8], mut c: BitCursor, mut refs: BitCursor, handle: Int
) raises -> List[Int]:
    """Return the handles of the objects that an entity owns."""
    var count = take_long(data, c)
    if c.failed or count >= (refs.end - refs.pos) // 8:
        raise Error("A DWG entity owns more objects than its record")
    var out = List[Int]()
    for _ in range(count):
        out.append(take_handle(data, refs, handle))
    if refs.failed:
        raise Error("A DWG entity ends before the objects that it owns")
    return out^


def _vertices(
    data: List[UInt8],
    offsets: Dict[Int, Int],
    owned: List[Int],
    later: Bool,
    layer: LayerId,
    closed: Bool,
    r2007: Bool = False,
    r2004: Bool = False,
    r2000: Bool = False,
    r14: Bool = False,
    start_width: Float64 = 0.0,
    end_width: Float64 = 0.0,
) raises -> Entity:
    """Return the polyline of the vertex records that a polyline owns."""
    var points = List[V3]()
    var bulges = List[Float64]()
    var starts = List[Float64]()
    var ends = List[Float64]()
    for index in range(len(owned)):
        var offset = offsets.get(owned[index], -1)
        var record = open_object(data, offset, r2007, r2004, r14)
        if record.body.failed or (
            record.type != TYPE_VERTEX_2D and record.type != TYPE_VERTEX_3D
        ):
            raise Error("A DWG polyline owns an object that is not a vertex")
        _ = entity_head(data, record, later, r2007, r2004, r2000, r14)
        var c = record.body
        _ = take(data, c, 8)
        points.append(take_point(data, c))
        var bulge = 0.0
        var start = start_width
        var finish = end_width
        if record.type == TYPE_VERTEX_2D:
            # A width below zero stands for both widths.
            start = take_bd(data, c)
            if start < 0.0:
                start = -start
                finish = start
            else:
                finish = take_bd(data, c)
            if not start > 0.0 and not finish > 0.0:
                start = start_width
                finish = end_width
            bulge = take_bd(data, c)
        starts.append(start)
        ends.append(finish)
        bulges.append(bulge)
        if c.failed:
            raise Error("A DWG vertex ends before its data")
    var out = polyline_entity(layer, points^, bulges^, closed)
    var wide = False
    for index in range(len(starts)):
        if starts[index] > 0.0 or ends[index] > 0.0:
            wide = True
    if wide:
        out.start_widths = starts^
        out.end_widths = ends^
    return out^


def _skip_doubles(data: List[UInt8], mut c: BitCursor, count: Int):
    """Move a cursor past some compressed doubles."""
    for _ in range(count):  # pragma: no branch
        _ = take_bd(data, c)


def _skip_shorts(data: List[UInt8], mut c: BitCursor, count: Int):
    """Move a cursor past some compressed shorts."""
    for _ in range(count):  # pragma: no branch
        _ = take_short(data, c)


def _skip_longs(data: List[UInt8], mut c: BitCursor, count: Int):
    """Move a cursor past some compressed longs."""
    for _ in range(count):  # pragma: no branch
        _ = take_long(data, c)


def _skip_colors(data: List[UInt8], mut c: BitCursor, count: Int):
    """Move a cursor past some colors: an index, a value and a flag byte."""
    for _ in range(count):  # pragma: no branch
        _ = take_short(data, c)
        _ = take_long(data, c)
        if take(data, c, 8) > 3:
            c.failed = True


def _skip_space(data: List[UInt8], mut c: BitCursor):
    """Move a cursor past the variables of the paper or the model space.

    They are the insertion base, the extents, the limits, the elevation
    and the coordinate systems.
    """
    _skip_doubles(data, c, 9)
    _skip(c, 4 * 64)
    _skip_doubles(data, c, 10)
    _ = take_short(data, c)
    _skip_doubles(data, c, 18)


def _header_unit(
    data: List[UInt8],
    later: Bool,
    extended: Bool,
    mut scale: Float64,
    mut entity_scale: Float64,
    mut fill: Bool,
    mut size: Float64,
    mut mode: Int,
    mut point_size: Float64,
    mut att_mode: Int,
    mut quick: Bool,
    mut mirror: Bool,
    mut frame: Bool,
    mut pline: Bool,
    newer: Bool,
    r2010: Bool = True,
) -> Int:
    """Return the unit code of a header section, or minus one.

    `scale` becomes the scale of the line types when the code is found.
    `fill` becomes the fill mode when the header is of version `AC1018`
    or later. `size` becomes the default text height. `mode` becomes
    the point display mode. `point_size` becomes the point display size.
    `quick` becomes the quick text mode. `mirror` becomes the mirror
    text mode. `frame` becomes the spline frame mode. `pline` becomes
    the polyline line type mode. `newer` is true when the header is of
    version `AC1018` or later.

    The variables have a fixed order. The unit code comes after the
    variables of the two spaces and of the dimensions. The line type
    scale and the plot style kind on the way tell whether the order held.
    """
    var c = BitCursor(0, 20 * 8, len(data) * 8, False)
    if extended:
        _skip(c, 32)
    var first = c.pos
    var bits = take_le(data, c, 4)
    if c.failed or bits < 32 or bits > c.end - first:
        return -1
    c.end = first + bits
    if later:
        _skip(c, 8 * take(data, c, 3))
    _skip_doubles(data, c, 4)
    _skip_longs(data, c, 2)
    _skip(c, 2)
    pline = take(data, c, 1) == 1
    _skip(c, 2)
    fill = take(data, c, 1) == 1
    quick = take(data, c, 1) == 1
    if newer:
        # PSLTSCALE, LIMCHECK, the undocumented bit, USRTIMER, SKPOLY
        # and ANGDIR. Then SPLFRAME.
        _skip(c, 6)
        frame = take(data, c, 1) == 1
    else:
        _skip(c, 7)
        frame = False
    mirror = take(data, c, 1) == 1
    _skip(c, 6)
    _skip_shorts(data, c, 6)
    att_mode = take_short(data, c)
    mode = take_short(data, c)
    _skip_longs(data, c, 3)
    _skip_shorts(data, c, 19)
    var line_scale = take_bd(data, c)
    var text_size = take_bd(data, c)
    if text_size > 0.0:
        size = text_size
    _skip_doubles(data, c, 5)
    point_size = take_bd(data, c)
    _skip_doubles(data, c, 12)
    var celtscale = take_bd(data, c)
    _skip_longs(data, c, 11)
    _skip_colors(data, c, 1)
    # The handle seed is in the data and not with the other handles.
    _ = take_handle(data, c, 0)
    _ = take_bd(data, c)
    _skip_space(data, c)
    _skip_space(data, c)
    # The variables of the dimensions.
    _skip_doubles(data, c, 11)
    _ = take_short(data, c)
    _skip_colors(data, c, 1)
    _skip(c, 6)
    _skip_shorts(data, c, 4)
    _skip_doubles(data, c, 9)
    _skip(c, 1)
    _ = take_short(data, c)
    _skip(c, 4)
    _skip_colors(data, c, 3)
    _skip_shorts(data, c, 11)
    _skip(c, 2)
    _skip_shorts(data, c, 4)
    _skip(c, 1)
    _ = take_short(data, c)
    _skip(c, 1)
    if r2010:
        _skip(c, 1)
        _skip_doubles(data, c, 2)
    _skip_shorts(data, c, 4)
    _ = take_long(data, c)
    var unit = take_short(data, c)
    var plot_style = take_short(data, c)
    if c.failed or unit > 24 or plot_style > 3 or not line_scale > 0.0:
        return -1
    scale = line_scale
    if celtscale > 0.0:
        entity_scale = celtscale
    return unit


def dwg_line_scale(file: DwgSections) -> Float64:
    """Return the scale of all line types that the header section gives.

    Args:
        file: The sections of a file of version `AC1018` or later.

    Returns:
        The value of the `$LTSCALE` variable. One if the file has no
        header section or the section cannot be read.
    """
    var scale = 1.0
    var entity_scale = 1.0
    var fill = True
    var size = 0.0
    var mode = 0
    var point_size = 0.0
    var att_mode = 1
    var quick = False
    var mirror = False
    var frame = False
    var pline = False
    _ = _unit_code(
        file,
        scale,
        entity_scale,
        fill,
        size,
        mode,
        point_size,
        att_mode,
        quick,
        mirror,
        frame,
        pline,
    )
    return scale


def _unit_code(
    file: DwgSections,
    mut scale: Float64,
    mut entity_scale: Float64,
    mut fill: Bool,
    mut size: Float64,
    mut mode: Int,
    mut point_size: Float64,
    mut att_mode: Int,
    mut quick: Bool,
    mut mirror: Bool,
    mut frame: Bool,
    mut pline: Bool,
) -> Int:
    """Return the unit code and the line type scale of a file."""
    var index = file.find("AcDb:Header")
    if index < 0:
        return -1
    ref data = file.sections[index].data
    var later = file.version == DWG_AC1027 or file.version == DWG_AC1032
    # A later file has four more bytes before its bit count. An `AC1018`
    # file has no extra size before its variables.
    if (
        file.version == DWG_AC1018
        or file.version == DWG_AC1015
        or file.version == DWG_AC1014
        or file.version == DWG_AC1012
    ):
        var code = _header_unit(
            data,
            False,
            False,
            scale,
            entity_scale,
            fill,
            size,
            mode,
            point_size,
            att_mode,
            quick,
            mirror,
            frame,
            pline,
            file.version == DWG_AC1018,
        )
        if (
            file.version == DWG_AC1015
            or file.version == DWG_AC1014
            or file.version == DWG_AC1012
        ):
            fill = True
            frame = False
            pline = False
        return code
    var r2010 = file.version != DWG_AC1021
    var code = _header_unit(
        data,
        later,
        True,
        scale,
        entity_scale,
        fill,
        size,
        mode,
        point_size,
        att_mode,
        quick,
        mirror,
        frame,
        pline,
        True,
        r2010,
    )
    if code < 0:
        code = _header_unit(
            data,
            later,
            False,
            scale,
            entity_scale,
            fill,
            size,
            mode,
            point_size,
            att_mode,
            quick,
            mirror,
            frame,
            pline,
            True,
            r2010,
        )
    return code


def dwg_unit(file: DwgSections) -> DrawingUnit:
    """Return the drawing unit that the header section of a file gives.

    Args:
        file: The sections of a file of version `AC1018` or later.

    Returns:
        The unit of the `$INSUNITS` variable. `UNITLESS` if the file has
        no header section, the section cannot be read, or the unit is
        not one of the units of a `DrawingUnit`.
    """
    var scale = 1.0
    var entity_scale = 1.0
    var fill = True
    var size = 0.0
    var mode = 0
    var point_size = 0.0
    var att_mode = 1
    var quick = False
    var mirror = False
    var frame = False
    var pline = False
    var code = _unit_code(
        file,
        scale,
        entity_scale,
        fill,
        size,
        mode,
        point_size,
        att_mode,
        quick,
        mirror,
        frame,
        pline,
    )
    if code < 0:
        return UNITLESS
    return unit_from_code(code)


def _classes_at(data: List[UInt8], offset: Int) -> Dict[Int, String]:
    """Return the classes of a section whose bit count is at an offset."""
    var out = Dict[Int, String]()
    if len(data) < offset + 4:
        return out^
    var bits = 0
    for index in range(4):
        bits |= Int(data[offset + index]) << (8 * index)
    if bits < 32 or bits > (len(data) - offset) * 8:
        return out^
    var c = BitCursor(0, (offset + 4) * 8, offset * 8 + bits, False)
    var strings = _strings(data, c)
    if strings.failed:
        return out^
    c.end = strings.pos
    var last = take_short(data, c)
    _skip(c, 17)
    if c.failed or last < 500 or 17 * (last - 499) > c.end - c.pos:
        return out^
    for _ in range(499, last):  # pragma: no branch
        var number = take_short(data, c)
        _ = take_short(data, c)
        _ = take(data, c, 1)
        _ = take_short(data, c)
        for _ in range(5):
            _ = take_long(data, c)
        _ = take_text(data, strings)
        _ = take_text(data, strings)
        var name = take_text(data, strings)
        if c.failed or strings.failed or number < 500:
            return Dict[Int, String]()
        out[number] = name
    return out^


def _classes_r15(data: List[UInt8]) -> Dict[Int, String]:
    """Return the classes of an `AC1015` section."""
    var out = Dict[Int, String]()
    if len(data) < 20:
        return out^
    var size = 0
    for index in range(4):
        size |= Int(data[16 + index]) << (8 * index)
    if size < 4 or 20 + size > len(data):
        return out^
    var c = BitCursor(0, 20 * 8, (20 + size) * 8, False)
    while c.pos + 16 < c.end:
        var number = take_short(data, c)
        _ = take_short(data, c)
        _ = take_plain(data, c)
        _ = take_plain(data, c)
        var name = take_plain(data, c)
        _ = take(data, c, 1)
        _ = take_short(data, c)
        if c.failed or number < 500:
            break
        out[number] = name
    return out^


def _classes_plain(data: List[UInt8]) -> Dict[Int, String]:
    """Return the classes of an `AC1018` section, whose names are 8-bit text."""
    var out = Dict[Int, String]()
    if len(data) < 24:
        return out^
    var bits = 0
    for index in range(4):
        bits |= Int(data[20 + index]) << (8 * index)
    if bits < 32 or bits > (len(data) - 20) * 8:
        return out^
    var c = BitCursor(0, 24 * 8, 20 * 8 + bits, False)
    var last = take_short(data, c)
    _skip(c, 17)
    if c.failed or last < 500 or 17 * (last - 499) > c.end - c.pos:
        return out^
    for _ in range(499, last):  # pragma: no branch
        var number = take_short(data, c)
        _ = take_short(data, c)
        _ = take_plain(data, c)
        _ = take_plain(data, c)
        var name = take_plain(data, c)
        _ = take(data, c, 1)
        _ = take_short(data, c)
        if c.failed or number < 500:
            return Dict[Int, String]()
        out[number] = name
    return out^


def dwg_classes(file: DwgSections) -> Dict[Int, String]:
    """Return the names of the object types that a file defines.

    A type number below 500 has a fixed meaning. A file gives each
    number from 500 a name in its classes section.

    Args:
        file: The sections of a file of version `AC1018` or later.

    Returns:
        The DXF name of each type number, such as `ACAD_TABLE`. Empty if
        the file has no classes section or the section cannot be read.
    """
    var index = file.find("AcDb:Classes")
    if index < 0:
        return Dict[Int, String]()
    ref data = file.sections[index].data
    if (
        file.version == DWG_AC1015
        or file.version == DWG_AC1014
        or file.version == DWG_AC1012
    ):
        return _classes_r15(data)
    if file.version == DWG_AC1018:
        return _classes_plain(data)
    # The bit count comes after a marker of 16 bytes and a byte count.
    # A later file has four more bytes before it.
    var out = _classes_at(data, 24)
    if len(out) == 0:
        out = _classes_at(data, 20)
    return out^


def _face_mesh(
    data: List[UInt8],
    offsets: Dict[Int, Int],
    record: ObjectRecord,
    later: Bool,
    layer: LayerId,
    r2007: Bool = False,
    r2004: Bool = False,
    r2000: Bool = False,
    r14: Bool = False,
) raises -> List[Entity]:
    """Return a closed polyline for each face of a mesh of faces.

    The mesh owns its vertices and then its faces. A face is four
    vertex numbers.
    """
    var c = record.body
    var refs = record.refs
    _ = take_short(data, c)
    _ = take_short(data, c)
    var owned: List[Int]
    if r14 or r2000:
        var first = take_handle(data, refs, record.handle)
        var last = take_handle(data, refs, record.handle)
        if c.failed or refs.failed:
            raise Error("A DWG polyface ends before its vertex handles")
        owned = _chain(
            data, offsets, first, last, later, r2007, r2004, r2000, r14
        )
    else:
        owned = _owned(data, c, refs, record.handle)
    var points = List[V3]()
    var corners = List[Int]()
    for index in range(len(owned)):
        var child = open_object(
            data, offsets.get(owned[index], -1), r2007, r2004, r14
        )
        if child.body.failed or (
            child.type != TYPE_FACE_VERTEX and child.type != TYPE_FACE_RECORD
        ):
            raise Error("A DWG mesh owns an object that is not a vertex")
        _ = entity_head(data, child, later, r2007, r2004, r2000, r14)
        var body = child.body
        if child.type == TYPE_FACE_VERTEX:
            _ = take(data, body, 8)
            points.append(take_point(data, body))
        else:
            for _ in range(4):
                var number = take_short(data, body)
                corners.append(number - 65536 if number >= 32768 else number)
        if body.failed:
            raise Error("A DWG mesh vertex ends before its data")
    return mesh_faces(layer, points, corners)


def _multiline(
    data: List[UInt8],
    mut record: ObjectRecord,
    layer: LayerId,
    version: Int,
    styles: Dict[Int, String],
) raises -> List[Entity]:
    """Return a polyline for each line of an `MLINE` record.

    Each vertex has a point, a direction and a miter direction. Then
    each line has some distances along the miter, of which the first is
    the place of the line, and some distances of its fill.
    """
    var decoded = decode_mline_payload(
        data, record, version, require_style=False
    )
    if not decoded:
        raise Error("A DWG multiline ends before its vertices")
    ref payload = decoded.value()
    var parts = multiline_entities(
        layer,
        payload.vertices,
        payload.miters,
        payload.offsets,
        payload.line_count,
        payload.flags & 2 != 0,
    )
    var fields = payload.fields(styles.get(payload.style, ""))
    var tags = dxf_tags(fields.to_dxf())
    multiline_cuts(parts, 0, tags, 0, len(tags))
    if payload.style in styles:
        retain_record(parts, 0, "MLINE", tags^)
    return parts^


def _mesh(
    data: List[UInt8], record: ObjectRecord, layer: LayerId, plain: Bool = False
) raises -> List[Entity]:
    """Return a closed polyline for each face of a `MESH` record.

    The faces are those of the mesh before it is made smooth.
    """
    var c = record.body
    if not plain and record.strings.failed:
        c.end -= 1
    elif not plain:
        c.end = record.strings.pos
    var version = take_short(data, c)
    var blend = take(data, c, 1) != 0
    var levels = take_long(data, c)
    var count = take_long(data, c)
    if c.failed or 6 * count > c.end - c.pos:
        raise Error("A DWG mesh has more vertices than its record")
    var points = List[V3]()
    for _ in range(count):
        points.append(take_point(data, c))
    var size = take_long(data, c)
    if c.failed or 2 * size > c.end - c.pos:
        raise Error("A DWG mesh has more faces than its record")
    var faces = List[Int]()
    for _ in range(size):
        faces.append(take_long(data, c))
    if c.failed:
        raise Error("A DWG mesh ends before its faces")
    var parts = polygon_faces(layer, points, faces)
    if len(parts) == 0:
        return parts^
    ref mesh = parts[0].mesh.value()
    mesh.version = version
    mesh.blend = blend
    mesh.levels = levels
    # Paired AC1024, AC1027 and AC1032 records store a count, two bit
    # longs per edge, then a count and one bit double per crease.
    if c.end - c.pos < 2:
        return parts^
    var edge_count = take_long(data, c)
    if c.failed or edge_count > (c.end - c.pos) // 4:
        raise Error("A DWG mesh has more edges than its record")
    for _ in range(edge_count):
        var a = take_long(data, c)
        var b = take_long(data, c)
        if c.failed or a >= count or b >= count:
            raise Error("A DWG mesh edge names no vertex")
        mesh.edges.append((a, b))
    if c.end - c.pos >= 2:
        var creases = take_long(data, c)
        if (
            c.failed
            or (creases != 0 and creases != edge_count)
            or creases > (c.end - c.pos) // 2
        ):
            raise Error("A DWG mesh has an invalid crease count")
        for _ in range(creases):
            mesh.creases.append(take_bd(data, c))
        if c.failed:
            raise Error("A DWG mesh ends before its creases")
    return parts^


def _viewport(
    data: List[UInt8],
    mut record: ObjectRecord,
    layer_handles: List[Int],
    layer_ids: List[LayerId],
    r14: Bool = False,
    grid_major: Bool = False,
) raises -> Viewport:
    """Return the window of a `VIEWPORT` record.

    The lens, the clipping planes and the snap angle come between the
    height of the view and its center. An `AC1012` or `AC1014` record
    stores the center, the width and the height. Its view then keeps
    the defaults of `Viewport`. A later record can name the layers that
    the viewport freezes.
    """
    var c = record.body
    var center = take_point(data, c)
    var width = take_bd(data, c)
    var height = take_bd(data, c)
    if r14:
        if c.failed:
            raise Error("A DWG viewport ends before its data")
        record.body = c
        return Viewport(center, width, height)
    var target = take_point(data, c)
    var direction = take_point(data, c)
    var twist = take_bd(data, c)
    var view_height = take_bd(data, c)
    _skip_doubles(data, c, 4)
    var middle = _flat(data, c, 0.0)
    if c.failed:
        raise Error("A DWG viewport ends before its data")
    var out = Viewport(center, width, height)
    out.target = target
    out.direction = direction
    out.twist = Angle64(twist, RADIAN)
    out.view_height = view_height
    out.middle = middle
    var extra = c
    for _ in range(6):
        _ = take_double(data, extra)
    _ = take_short(data, extra)
    if grid_major:
        _ = take_short(data, extra)
    var count = take_long(data, extra)
    if not extra.failed and count <= (record.refs.end - record.refs.pos) // 8:
        c = extra
        var refs = record.refs
        for _ in range(count):
            var found = _find(
                layer_handles, take_handle(data, refs, record.handle)
            )
            if found >= 0:
                out.frozen.append(layer_ids[found])
        if not refs.failed and refs.pos < refs.end:
            out.clip_id = take_handle(data, refs, record.handle)
        record.refs = refs
    record.body = c
    return out^


def _area_string(area: List[UInt8], at: Int, wide: Bool) -> String:
    """Return the text at an index of a line type strings area."""
    if at < 0 or at >= len(area):
        return String("")
    if wide:
        var units = List[Int]()
        var index = at
        while index + 1 < len(area):
            var unit = Int(area[index]) | (Int(area[index + 1]) << 8)
            if unit == 0:
                break
            units.append(unit)
            index += 2
        var out = String("")
        for index in range(len(units)):
            out += chr(units[index])
        return out^
    var out = String("")
    var index = at
    while index < len(area) and area[index] != 0:
        out += chr(Int(area[index]))
        index += 1
    return out^


def _pattern(
    data: List[UInt8],
    mut record: ObjectRecord,
    r2004: Bool,
    styles: Dict[Int, String],
    mut marks: List[LineMark],
) raises -> List[Float64]:
    """Return the dashes and gaps of a line type whose common part is read.

    `marks` becomes the shape or the text of each part. The list is empty
    when the record cannot be read.
    """
    var c = record.body
    _ = take_bd(data, c)
    _ = take(data, c, 8)
    var count = take(data, c, 8)
    var out = List[Float64]()
    var flags = List[Int]()
    var codes = List[Int]()
    marks.clear()
    var texted = False
    for _ in range(count):
        out.append(take_bd(data, c))
        var code = take_short(data, c)
        var dx = take_double(data, c)
        var dy = take_double(data, c)
        var scale = take_bd(data, c)
        var rotation = take_bd(data, c)
        var flag = take_short(data, c)
        var mark = LineMark()
        mark.absolute = flag & 1 != 0
        mark.scale = scale if scale > 0.0 else 1.0
        mark.rotation = rotation
        mark.dx = dx
        mark.dy = dy
        mark.shape = code
        # Both DWG and DXF use bit 2 for text and bit 4 for shape.
        if flag & 2 != 0:
            mark.kind = 2
            texted = True
        elif flag & 4 != 0:
            mark.kind = 1
        marks.append(mark^)
        flags.append(flag)
        codes.append(code)
    var area = List[UInt8]()
    if texted and not c.failed:
        var size = 256 if r2004 else 512
        for _ in range(size):  # pragma: no branch
            area.append(UInt8(take(data, c, 8)))
        if c.failed:
            area.clear()
        else:
            for index in range(len(marks)):  # pragma: no branch
                if marks[index].kind == 2:
                    marks[index].text = _area_string(
                        area, codes[index], not r2004
                    )
    var refs = record.refs
    if not refs.failed:
        for index in range(len(marks)):
            var handle = take_handle(data, refs, record.handle)
            if refs.failed:
                break
            if handle in styles:
                marks[index].style = styles[handle]
        record.refs = refs
    if c.failed:
        out.clear()
        marks.clear()
    var any = False
    for index in range(len(marks)):
        if marks[index].kind != 0:
            any = True
    if not any:
        marks.clear()
    return out^


def _has_block(drawing: Drawing, name: String) -> Bool:
    """Return whether a drawing has a block of a name."""
    for index in range(len(drawing.blocks)):
        if drawing.blocks[index].name == name:
            return True
    return False


def _image(
    data: List[UInt8],
    mut c: BitCursor,
    layer: LayerId,
    r2010: Bool,
) raises -> Entity:
    """Return the outline of an `IMAGE` or a `WIPEOUT` record."""
    _ = take_long(data, c)
    var origin = take_point(data, c)
    var along = take_point(data, c)
    var up = take_point(data, c)
    var wide = take_double(data, c)
    var tall = take_double(data, c)
    var flags = take_short(data, c)
    var clipped = take(data, c, 1) == 1
    var brightness = take(data, c, 8)
    var contrast = take(data, c, 8)
    var fade = take(data, c, 8)
    var inverted = r2010 and take(data, c, 1) != 0
    var kind = take_short(data, c)
    var xs = List[Float64]()
    var ys = List[Float64]()
    if kind == 1:
        xs.append(take_double(data, c))
        ys.append(take_double(data, c))
        xs.append(take_double(data, c))
        ys.append(take_double(data, c))
    else:
        var count = take_long(data, c)
        if c.failed or count > (c.end - c.pos) // 128:
            raise Error("A DWG image has more clip vertices than its record")
        for _ in range(count):
            xs.append(take_double(data, c))
            ys.append(take_double(data, c))
    if c.failed:
        raise Error("A DWG image ends before its data")
    var outline = clip_outline(
        layer, origin, along, up, wide, tall, clipped, kind, xs, ys
    )
    ref frame = outline.attachment.value()
    frame.flags = flags
    frame.brightness = brightness
    frame.contrast = contrast
    frame.fade = fade
    frame.inverted = inverted
    return outline^


def _shape(
    data: List[UInt8], mut c: BitCursor, layer: LayerId
) raises -> Entity:
    """Return the name of a `SHAPE` record as text."""
    var at = take_point(data, c)
    var size = take_bd(data, c)
    var rotation = take_bd(data, c)
    var wide = take_bd(data, c)
    _ = take_bd(data, c)
    _ = take_bd(data, c)
    var index = take_short(data, c)
    var normal = take_point(data, c)
    if c.failed or not size > 0.0:
        raise Error("A DWG shape has no size")
    var out = text_entity(
        layer, at, size, Angle64(rotation, RADIAN), String(index)
    )
    out.scale = v3(wide if wide > 0.0 else 1.0, 1.0, 1.0)
    out.extrusion = normal
    out.shape = True
    return out^


def _dimstyle_settings(
    data: List[UInt8],
    mut record: ObjectRecord,
    name: String,
    r14: Bool,
    since_2007: Bool,
    plain: Bool,
) -> Optional[DimensionStyle]:
    """Return the independent text height and scale of a dimension style.

    A file of version `AC1021` or later stores more fields before the
    text height.
    """
    var strings = record.strings
    var c = record.body
    if not plain and not strings.failed:
        c.end = strings.pos
    var scale: Float64
    var txt: Float64
    var arrow: Float64
    if r14:
        _ = take(data, c, 1)
        _ = take_short(data, c)
        _ = take(data, c, 1)
        for _ in range(11):
            _ = take(data, c, 1)
        _ = take(data, c, 8)
        _ = take(data, c, 8)
        _ = take(data, c, 1)
        _ = take(data, c, 1)
        for _ in range(3):
            _ = take(data, c, 8)
        _ = take(data, c, 1)
        for _ in range(4):
            _ = take(data, c, 8)
        for _ in range(6):
            _ = take_short(data, c)
        scale = take_bd(data, c)
        arrow = take_bd(data, c)
        for _ in range(7):
            _ = take_bd(data, c)
        txt = take_bd(data, c)
    else:
        _ = _label(data, c, strings, plain)
        _ = _label(data, c, strings, plain)
        scale = take_bd(data, c)
        arrow = take_bd(data, c)
        for _ in range(7):
            _ = take_bd(data, c)
        if since_2007:
            _ = take_bd(data, c)
            _ = take_bd(data, c)
            _ = take_short(data, c)
            _named_color(data, c, strings, plain)
        for _ in range(6):
            _ = take(data, c, 1)
        _ = take_short(data, c)
        _ = take_short(data, c)
        _ = take_short(data, c)
        if since_2007:
            _ = take_short(data, c)
        txt = take_bd(data, c)
    record.body = c
    if c.failed or not txt > 0.0:
        return None
    return DimensionStyle(name, txt, scale, arrow)


def _tolerance(
    data: List[UInt8],
    record: ObjectRecord,
    layer: LayerId,
    plain: Bool,
    r14: Bool,
    height: Float64,
    style_name: String,
) raises -> Entity:
    """Return the text of a `TOLERANCE` record."""
    var strings = record.strings
    var c = record.body
    if not plain and strings.failed:
        raise Error("A DWG tolerance has no string stream")
    if not plain:
        c.end = strings.pos
    var stored = 0.0
    if r14:
        _ = take_short(data, c)
        stored = take_bd(data, c)
        _ = take_bd(data, c)
    var at = take_point(data, c)
    var along = take_point(data, c)
    var normal = take_point(data, c)
    var raw = _label(data, c, strings, plain)
    var text = tolerance_text(raw)
    if c.failed or text == "":
        raise Error("A DWG tolerance has no text")
    var size = stored if stored > 0.0 else height
    if not size > 0.0:
        size = 1.0
    var out = text_entity(
        layer,
        at,
        size,
        Angle64(atan2(along.y, along.x), RADIAN),
        text,
    )
    out.extrusion = normal
    out.dim_style = style_name
    var frame = MlTags()
    frame.add_mark(100, "AcDbFcf")
    if style_name != "":
        frame.add_text(3, style_name)
    frame.add_point(10, at)
    frame.add_point(210, normal)
    frame.add_point(11, along)
    var fields = dxf_tags(frame.to_dxf())
    var lines = raw.replace("\r\n", "\n").replace("\r", "\n")
    fields.append(DxfTag(1, lines.replace("\n", "^J"), 0))
    retain_single(out, "TOLERANCE", fields^)
    return out^


def _underlay(
    data: List[UInt8], mut c: BitCursor, layer: LayerId
) raises -> Entity:
    """Return the mark of an underlay record.

    The record gives the extrusion, the insertion point, the turn, the
    scale, three display bytes and the clip points.
    """
    var normal = take_point(data, c)
    var at = take_point(data, c)
    var angle = take_bd(data, c)
    var scale = take_point(data, c)
    var flags = take(data, c, 8)
    var contrast = take(data, c, 8)
    var fade = take(data, c, 8)
    var count = take_long(data, c)
    if c.failed or count > (c.end - c.pos) // 128:
        raise Error("A DWG underlay has more clip points than its record")
    var xs = List[Float64]()
    var ys = List[Float64]()
    for _ in range(count):
        xs.append(take_double(data, c))
        ys.append(take_double(data, c))
    if c.failed:
        raise Error("A DWG underlay ends before its data")
    var mark = underlay_mark(
        layer, at, scale, Angle64(angle, RADIAN), normal, xs, ys
    )
    ref frame = mark.attachment.value()
    frame.flags = flags
    frame.contrast = contrast
    frame.fade = fade
    return mark^


def _le32(data: List[UInt8], at: Int) raises -> Int:
    """Return a little-endian 32-bit integer of a byte section."""
    if at < 0 or at + 4 > len(data):
        raise Error("A DWG data storage section ends before a 32-bit integer")
    return (
        Int(data[at])
        | (Int(data[at + 1]) << 8)
        | (Int(data[at + 2]) << 16)
        | (Int(data[at + 3]) << 24)
    )


def _le64(data: List[UInt8], at: Int) raises -> Int:
    """Return a little-endian 64-bit integer of a byte section."""
    return _le32(data, at) | (_le32(data, at + 4) << 32)


def _section_name(data: List[UInt8], at: Int) -> String:
    """Return the six-byte name of a data storage segment."""
    var out = String("")
    if at < 0 or at + 8 > len(data):
        return out^
    for index in range(6):
        out += chr(Int(data[at + 2 + index]))
    return out^


def read_acds_blob(
    data: List[UInt8], entries: Int, count: Int, at: Int, available: Int
) raises -> List[UInt8]:
    """Read consecutive `blob01` pages of a data storage record.

    Args:
        data: The DWG data storage section.
        entries: Start of the segment index entries.
        count: Number of segment index entries.
        at: Start of the blob reference after its marker.
        available: Bytes left in the containing segment.

    Returns:
        The complete payload, or an empty list for an incomplete reference.

    Raises:
        Error: If an integer extends beyond the section.
    """
    var out = List[UInt8]()
    if (
        at < 0
        or available < 32
        or at > len(data) - available
        or entries < 0
        or count <= 0
        or count > (len(data) - entries) // 12
    ):
        return out^
    var total = _le64(data, at)
    var pages = _le32(data, at + 8)
    var ref_len = _le32(data, at + 12)
    if (
        total <= 0
        or total > len(data)
        or pages <= 0
        or pages > (available - 32) // 8
        or ref_len != 32 + 8 * pages
    ):
        return out^
    for i in range(pages):  # pragma: no branch
        var id = _le32(data, at + 32 + 8 * i)
        var size = _le32(data, at + 36 + 8 * i)
        if id <= 0 or id >= count or size <= 0 or size > total - len(out):
            return List[UInt8]()
        var page = _le64(data, entries + id * 12)
        var span = _le32(data, entries + id * 12 + 8)
        if (
            page <= 0
            or span < 80
            or page > len(data) - span
            or size > span - 80
            or _section_name(data, page) != "blob01"
            or data[page] != 0xAC
            or data[page + 1] != 0xD5
            or _le32(data, page + 8) != id
            or _le64(data, page + 56) != len(out)
            or _le64(data, page + 72) != size
        ):
            return List[UInt8]()
        for j in range(size):  # pragma: no branch
            out.append(data[page + 80 + j])
    if len(out) != total:
        out.clear()
    return out^


def _acds_bytes(file: DwgSections, handle: Int) raises -> List[UInt8]:
    """Return the modeler bytes of one handle from the data storage section."""
    var index = file.find("AcDb:AcDsPrototype_1b")
    if index < 0:
        raise Error("The DWG file has no data storage section")
    ref data = file.sections[index].data
    if len(data) < 56:
        raise Error("A DWG data storage section is too short")
    var seg = _le32(data, 24)
    var count = _le32(data, 32)
    if count < 1 or count > 100000 or seg + 48 > len(data):
        raise Error("A DWG data storage section has no segment index")
    var entries = seg + 48
    if entries + count * 12 > len(data):
        raise Error("A DWG data storage segment index ends too soon")
    for slot in range(count):  # pragma: no branch
        var off = _le64(data, entries + slot * 12)
        var size = _le32(data, entries + slot * 12 + 8)
        if off <= 0 or size < 48 or off + size > len(data):
            continue
        if _section_name(data, off) != "_data_":
            continue
        var start = off + (_le32(data, off + 36) << 4)
        if start <= off + 48 or start > off + size:
            continue
        var at = off + 48
        while at + 20 <= start:
            var handle_at = _le64(data, at + 8)
            var local = _le32(data, at + 16)
            at += 20
            if handle_at != handle:
                continue
            var record = start + local
            if record + 4 > off + size:
                raise Error("A DWG modeler record is outside its segment")
            var length = _le32(data, record)
            if length == 0xBB106BB1:
                return read_acds_blob(
                    data, entries, count, record + 4, off + size - record - 4
                )
            if length < 1 or record + 4 + length > off + size:
                raise Error(
                    "A DWG modeler record has a length that is not valid"
                )
            var out = List[UInt8]()
            for byte in range(length):  # pragma: no branch
                out.append(data[record + 4 + byte])
            return out^
    raise Error("A DWG modeler record has no data storage bytes")


def _skip_wireframe(data: List[UInt8], mut c: BitCursor) raises:
    """Move a cursor past the wireframe of a modeler entity."""
    if take(data, c, 1) == 0:
        return
    if take(data, c, 1) == 1:
        _ = take_point(data, c)
    _ = take_long(data, c)
    var isolines = take(data, c, 1)
    var wires = take_long(data, c)
    if isolines == 1:
        if wires > 100000:
            raise Error("A DWG modeler wire count is not valid")
        for _ in range(wires):
            _ = take(data, c, 8)
            _ = take_long(data, c)
            _ = take_short(data, c)
            _ = take_long(data, c)
            var count = take_long(data, c)
            if count > 100000:
                raise Error("A DWG modeler wire has too many points")
            for _ in range(count):
                _ = take_point(data, c)
            if take(data, c, 1) == 1:
                _ = take_point(data, c)
                _ = take_point(data, c)
                _ = take_point(data, c)
                _ = take_point(data, c)
                _ = take_bd(data, c)
                _ = take(data, c, 3)
    var silhouettes = take_long(data, c)
    if silhouettes > 10000:
        raise Error("A DWG modeler silhouette count is not valid")
    for _ in range(silhouettes):
        _ = take_long(data, c)
        _ = take_point(data, c)
        _ = take_point(data, c)
        _ = take_point(data, c)
        _ = take(data, c, 1)
        var count = take_long(data, c)
        if count > 100000:
            raise Error("A DWG modeler silhouette has too many wires")
        for _ in range(count):
            _ = take(data, c, 8)
            _ = take_long(data, c)
            _ = take_short(data, c)
            _ = take_long(data, c)
            var points = take_long(data, c)
            if points > 100000:
                raise Error("A DWG modeler wire has too many points")
            for _ in range(points):
                _ = take_point(data, c)
            if take(data, c, 1) == 1:
                _ = take_point(data, c)
                _ = take_point(data, c)
                _ = take_point(data, c)
                _ = take_point(data, c)
                _ = take_bd(data, c)
                _ = take(data, c, 3)
    if c.failed:
        raise Error("A DWG modeler wireframe ends before its data")


def _has_tail(bytes: List[UInt8], marker: String) -> Bool:
    """Match a complete binary record terminator."""
    var expected = marker.as_bytes()
    var start = len(bytes) - len(expected)
    if start < 0:
        return False
    for i in range(len(expected)):  # pragma: no branch
        if bytes[start + i] != expected[i]:
            return False
    return True


def take_inline_sab(
    data: List[UInt8], mut c: BitCursor, limit: Int = 8000000
) raises -> List[UInt8]:
    """Consume an inline binary model through its typed end record.

    Args:
        data: The object section.
        c: The cursor at the first model byte.
        limit: The largest number of bytes kept before the stream is refused.

    Returns:
        The SAB bytes including the ACIS or ASM end marker.

    Raises:
        Error: If the object ends before the marker or the size limit is reached.
    """
    var bytes = List[UInt8]()
    while not c.failed and c.pos + 8 <= c.end and len(bytes) < limit:
        var b = UInt8(take(data, c, 8))
        bytes.append(b)
        if b == 0x61 and (
            _has_tail(bytes, "\x0E\x03End\x0E\x02of\x0E\x04ACIS\x0D\x04data")
            or _has_tail(bytes, "\x0E\x03End\x0E\x02of\x0E\x03ASM\x0D\x04data")
        ):
            return bytes^
    raise Error("A DWG SAB stream ends before the model terminator")


def _inline_modeler(
    data: List[UInt8], mut c: BitCursor
) raises -> Tuple[String, List[UInt8]]:
    """Return the SAT text or the SAB bytes of a modeler entity."""
    var text = String("")
    var bytes = List[UInt8]()
    if take(data, c, 1) == 1:
        return (text^, bytes^)
    _ = take(data, c, 1)
    var version = take_short(data, c)
    if version == 1:
        while True:
            var size = take_long(data, c)
            if c.failed or size > 1000000:
                raise Error("A DWG SAT block has a length that is not valid")
            if size == 0:
                break
            for _ in range(size):  # pragma: no branch
                var value = take(data, c, 8)
                if value > 32 and value <= 126:
                    value = 0x9F - value
                text += chr(value)
            text += "\n"
        return (text^, bytes^)
    if version != 2:
        raise Error("A DWG modeler stream has a version that is not read")
    return (text^, take_inline_sab(data, c))


def _leader_parts(
    data: List[UInt8],
    mut record: ObjectRecord,
    layer: LayerId,
    r14: Bool,
    r13: Bool,
    r2010: Bool,
    dim_handles: List[Int],
    dim_names: List[String],
    settings: Dict[String, DimensionStyle],
) raises -> List[Entity]:
    """Return the path of a leader, and its arrow when the arrow is on.

    A file of version `AC1024` or later does not store the text box.
    """
    var c = record.body
    _ = take(data, c, 1)
    var annotation = take_short(data, c)
    var path_type = take_short(data, c)
    var count = take_long(data, c)
    if c.failed or count < 2 or 6 * count > c.end - c.pos:
        raise Error("A DWG leader has a point count that is not valid")
    var points = List[V3]()
    var bulges = List[Float64]()
    for _ in range(count):  # pragma: no branch
        points.append(take_point(data, c))
        bulges.append(0.0)
    var out = List[Entity]()
    var tip = points[0]
    var mark = c.pos
    var failed = c.failed
    _ = take_point(data, c)
    var normal = take_point(data, c)
    var horizontal = take_point(data, c)
    var block_offset = take_point(data, c)
    var label_offset = v3(0, 0, 0)
    if not r13:
        label_offset = take_point(data, c)
    if r14:
        _ = take_bd(data, c)
    var height = 0.0
    var width = 0.0
    if not r2010:
        height = take_bd(data, c)
        width = take_bd(data, c)
    var hook_direction = take(data, c, 1)
    var arrow = take(data, c, 1) == 1
    if r14:
        _ = take_short(data, c)
        var dimasz = take_bd(data, c)
        if dimasz > 0.0:
            height = dimasz
    record.body = c
    out.append(polyline_entity(layer, points^, bulges^, False))
    if c.failed:
        c.pos = mark
        c.failed = failed
        record.body = c
        return out^
    var refs = record.refs
    var target = take_handle(data, refs, record.handle)
    var style = take_handle(data, refs, record.handle)
    var named = _find(dim_handles, style)
    var hook = target != 0 and annotation <= 1
    var arrow_length = 0.0
    if named >= 0 and dim_names[named].upper() in settings:
        arrow_length = settings[dim_names[named].upper()].arrow_length()
    # The paired DWG stores the landing endpoint. The DXF additionally
    # stores the bend one scaled arrow length along the horizontal axis.
    var axis_length = length(horizontal)
    if hook and path_type == 0 and arrow_length > 0.0 and axis_length > 0.0:
        var last = out[0].points[count - 1]
        var sign = -1.0 if hook_direction == 0 else 1.0
        var bend = last + horizontal * (sign * arrow_length / axis_length)
        if length(bend - out[0].points[count - 2]) > 1.0e-10:
            out[0].points[count - 1] = bend
            out[0].points.append(last)
            out[0].bulges.append(0.0)
            count += 1
    var span = length(out[0].points[1] - tip)
    var size = arrow_length if arrow_length > 0.0 else height
    if not size > 0.0:
        size = span / 8.0
    if size > span:
        size = span
    if arrow and size > 0.0:
        var mark_entity = leader_arrow(layer, tip, out[0].points[1], size)
        out.append(mark_entity^)
    var fields = MlTags()
    fields.add_mark(100, "AcDbLeader")
    if named >= 0:
        out[0].dim_style = dim_names[named]
        fields.add_text(3, dim_names[named])
    fields.add_short(71, Int(arrow))
    fields.add_short(72, path_type)
    fields.add_short(73, annotation if target != 0 else 3)
    fields.add_short(74, hook_direction)
    fields.add_short(75, Int(hook))
    if not r2010:
        fields.add_real(40, height)
        fields.add_real(41, width)
    fields.add_short(76, count)
    for i in range(count):  # pragma: no branch
        fields.add_point(10, out[0].points[i])
    if target != 0:
        fields.add_ref(340, target)
    fields.add_point(210, normal)
    fields.add_point(211, horizontal)
    fields.add_point(212, block_offset)
    fields.add_point(213, label_offset)
    retain_record(out, 0, "LEADER", dxf_tags(fields.to_dxf()))
    return out^


def _modeler_parts(
    file: DwgSections,
    data: List[UInt8],
    mut record: ObjectRecord,
    layer: LayerId,
    stored: Bool,
    r2007: Bool,
) raises -> List[Entity]:
    """Return the edges of a `3DSOLID`, a `REGION` or a `BODY`."""
    var c = record.body
    var text = String("")
    var bytes: List[UInt8]
    if stored:
        _skip_wireframe(data, c)
        bytes = _acds_bytes(file, record.handle)
    else:
        var payload = _inline_modeler(data, c)
        text = payload[0]
        bytes = payload[1].copy()
        _skip_wireframe(data, c)
        if take(data, c, 1) == 0:
            var extra = _inline_modeler_tail(data, c)
            if text.byte_length() == 0 and len(bytes) == 0:
                text = extra[0]
                bytes = extra[1].copy()
        if r2007:
            _ = take_long(data, c)
    record.body = c
    if len(bytes) >= 31:
        var signature = String(from_utf8_lossy=Span(bytes)[:15])
        if signature == "ACIS BinaryFile" or signature.startswith(
            "ASM BinaryFile"
        ):
            var name = "3DSOLID"
            if record.type == TYPE_REGION:
                name = "REGION"
            elif record.type == TYPE_BODY:
                name = "BODY"
            return model_projection(layer, name, "", bytes^)
    return modeler_entities(layer, text, bytes)


def _inline_modeler_tail(
    data: List[UInt8], mut c: BitCursor
) raises -> Tuple[String, List[UInt8]]:
    """Return a second modeler stream that follows the wireframe."""
    var text = String("")
    var bytes = List[UInt8]()
    _ = take(data, c, 1)
    var version = take_short(data, c)
    if version == 1:
        while True:
            var size = take_long(data, c)
            if size == 0:
                break
            if c.failed or size > 1000000:
                raise Error("A DWG SAT block has a length that is not valid")
            for _ in range(size):  # pragma: no branch
                var value = take(data, c, 8)
                if value > 32 and value <= 126:
                    value = 0x9F - value
                text += chr(value)
            text += "\n"
        return (text^, bytes^)
    if version == 2:
        return (text^, take_inline_sab(data, c))
    return (text^, bytes^)


def _raw_pair(data: List[UInt8], mut c: BitCursor) -> V3:
    """Return a point of two raw doubles."""
    return v3(take_double(data, c), take_double(data, c), 0.0)


def _keep_measure(mut entity: Entity, code: Int, point: V3):
    """Append one definition point of a dimension."""
    entity.measure_points.append(point)
    entity.measure_codes.append(code)


def _dimension_entity(
    data: List[UInt8],
    mut record: ObjectRecord,
    layer: LayerId,
    block: BlockId,
    type: Int,
    later: Bool,
    r2010: Bool,
    r2007: Bool,
    r2004: Bool,
    r14: Bool,
) raises -> Entity:
    """Return a dimension as an insert that keeps its definition points."""
    var entity = insert_entity(
        layer,
        block,
        v3(0.0, 0.0, 0.0),
        v3(1.0, 1.0, 1.0),
        Angle64(0.0, RADIAN),
    )
    var c = record.body
    var strings = record.strings
    if r2010:
        _ = take(data, c, 8)
    entity.extrusion = take_point(data, c)
    var mid = _raw_pair(data, c)
    mid.z = take_bd(data, c)
    _keep_measure(entity, 11, mid)
    _ = take(data, c, 8)
    entity.text = _label(data, c, strings, r2004)
    _ = take_bd(data, c)
    _ = take_bd(data, c)
    _ = take_bd(data, c)
    _ = take_bd(data, c)
    _ = take_bd(data, c)
    _ = take_bd(data, c)
    if not r14:
        _ = take_short(data, c)
        _ = take_short(data, c)
        _ = take_bd(data, c)
        entity.measure = take_bd(data, c)
    if r2007 or later or (not r2004):
        _ = take(data, c, 1)
    _ = take(data, c, 2)
    _ = _raw_pair(data, c)
    var kind = type - TYPE_DIMENSION
    entity.dim_type = kind
    if kind == 0:
        _keep_measure(entity, 10, take_point(data, c))
        _keep_measure(entity, 13, take_point(data, c))
        _keep_measure(entity, 14, take_point(data, c))
        entity.dim_type = 6
        if take(data, c, 8) & 1 != 0:
            entity.dim_type |= 64
    elif kind == 1:
        _keep_measure(entity, 13, take_point(data, c))
        _keep_measure(entity, 14, take_point(data, c))
        _keep_measure(entity, 10, take_point(data, c))
        _ = take_bd(data, c)
        _ = take_bd(data, c)
        entity.dim_type = 0
    elif kind == 2:
        _keep_measure(entity, 13, take_point(data, c))
        _keep_measure(entity, 14, take_point(data, c))
        _keep_measure(entity, 10, take_point(data, c))
        _ = take_bd(data, c)
        entity.dim_type = 1
    elif kind == 3:
        _keep_measure(entity, 10, take_point(data, c))
        _keep_measure(entity, 13, take_point(data, c))
        _keep_measure(entity, 14, take_point(data, c))
        _keep_measure(entity, 15, take_point(data, c))
        entity.dim_type = 5
    elif kind == 4:
        var arc = _raw_pair(data, c)
        _keep_measure(entity, 16, arc)
        _keep_measure(entity, 13, take_point(data, c))
        _keep_measure(entity, 14, take_point(data, c))
        _keep_measure(entity, 15, take_point(data, c))
        _keep_measure(entity, 10, take_point(data, c))
        entity.dim_type = 2
    elif kind == 5:
        _keep_measure(entity, 10, take_point(data, c))
        _keep_measure(entity, 15, take_point(data, c))
        entity.radius = take_bd(data, c)
        entity.dim_type = 4
    else:
        _keep_measure(entity, 15, take_point(data, c))
        _keep_measure(entity, 10, take_point(data, c))
        _ = take_bd(data, c)
        entity.dim_type = 3
    record.body = c
    if c.failed:
        raise Error("A DWG dimension ends before its data")
    return entity^


def dwg_drawing(
    file: DwgSections, skip_mleaders: Bool = False
) raises -> Drawing:
    """Return the drawing of the sections of a DWG file.

    Args:
        file: The sections.
        skip_mleaders: Skip emitting flattened multileader parts.

    Returns:
        The drawing. `Drawing.skipped` counts the records of a type that is not read, and the records
        that cannot be read.

    Raises:
        Error: If the file has no objects section or no handles section,
            or the handle map cannot be read.
    """
    var later = file.version == DWG_AC1027 or file.version == DWG_AC1032
    var newest = file.version == DWG_AC1032
    var r2010 = file.version == DWG_AC1024 or later
    var r2007 = file.version == DWG_AC1021
    var r14 = file.version == DWG_AC1014 or file.version == DWG_AC1012
    var r2000 = file.version == DWG_AC1015
    var r2004 = file.version == DWG_AC1018 or r2000 or r14
    var shaded = not r2000 and not r14
    var fitted = (
        file.version == DWG_AC1024
        or file.version == DWG_AC1027
        or file.version == DWG_AC1032
    )
    var objects_index = file.find("AcDb:AcDbObjects")
    var handles_index = file.find("AcDb:Handles")
    if objects_index < 0 or handles_index < 0:
        raise Error("The DWG file has no objects or no handles")
    ref data = file.sections[objects_index].data
    var places = dwg_object_map(file.sections[handles_index].data, len(data))
    var offsets = Dict[Int, Int]()
    for index in range(len(places)):
        offsets[places[index].handle] = places[index].offset
    var drawing = Drawing()
    drawing.unit = dwg_unit(file)
    drawing.line_scale = dwg_line_scale(file)
    var fill = True
    var scale = drawing.line_scale
    var entity_scale = 1.0
    var size = 0.0
    var mode = 0
    var point_size = 0.0
    var att_mode = 1
    var quick = False
    var mirror = False
    var frame = False
    var pline = False
    _ = _unit_code(
        file,
        scale,
        entity_scale,
        fill,
        size,
        mode,
        point_size,
        att_mode,
        quick,
        mirror,
        frame,
        pline,
    )
    drawing.entity_line_scale = entity_scale
    drawing.fill_mode = fill
    drawing.text_size = size
    drawing.point_mode = mode
    drawing.point_size = point_size
    drawing.qtext_mode = quick
    drawing.mirr_text = mirror
    drawing.spl_frame = frame
    drawing.pline_gen = pline
    if att_mode <= 2:
        drawing.att_mode = att_mode
    var shapes = Dict[Int, List[V3]]()
    var paragraphs = Dict[Int, String]()
    # A table is a type that the file names.
    var table_type = -1
    var multileader_type = -1
    var mesh_type = -1
    var image_type = -1
    var wipeout_type = -1
    var pdf_type = -1
    var dwf_type = -1
    var dgn_type = -1
    var helix_type = -1
    var imagedef_type = -1
    var pdfdef_type = -1
    var dwfdef_type = -1
    var dgndef_type = -1
    for item in dwg_classes(file).items():
        if item.value == "ACAD_TABLE":
            table_type = item.key
        elif item.value == "MULTILEADER":
            multileader_type = item.key
        elif item.value == "MESH":
            mesh_type = item.key
        elif item.value == "IMAGE":
            image_type = item.key
        elif item.value == "WIPEOUT":
            wipeout_type = item.key
        elif item.value == "PDFUNDERLAY":
            pdf_type = item.key
        elif item.value == "DWFUNDERLAY":
            dwf_type = item.key
        elif item.value == "DGNUNDERLAY":
            dgn_type = item.key
        elif item.value == "HELIX":
            helix_type = item.key
        elif item.value == "IMAGEDEF":
            imagedef_type = item.key
        elif item.value == "PDFDEFINITION":
            pdfdef_type = item.key
        elif item.value == "DWFDEFINITION":
            dwfdef_type = item.key
        elif item.value == "DGNDEFINITION":
            dgndef_type = item.key
    var color_type = -1
    for item in dwg_classes(file).items():
        if item.value == "DBCOLOR":
            color_type = item.key
    var dim_handles = List[Int]()
    var dim_names = List[String]()
    var dim_heights = List[Float64]()
    var layer_handles = List[Int]()
    var layer_ids = List[LayerId]()
    var block_handles = List[Int]()
    var block_ids = List[BlockId]()
    # A block record of a block without a name has a short name that
    # many blocks share. The `BLOCK` entity that it owns has the whole one.
    var whole = Dict[Int, String]()
    for index in range(len(places)):
        var record = open_object(data, places[index].offset, r2007, r2004, r14)
        if record.body.failed or record.type != TYPE_BLOCK_START:
            continue
        var strings = record.strings
        var head = entity_head(data, record, later, r2007, r2004, r2000, r14)
        var body = record.body
        var name = _label(data, body, strings, r2004)
        record.body = body
        if (
            (r2004 or not strings.failed)
            and not record.body.failed
            and name != ""
        ):
            whole[head.owner] = name
    var style_names = Dict[Int, String]()
    for index in range(len(places)):
        var record = open_object(data, places[index].offset, r2007, r2004, r14)
        if record.body.failed or record.type != TYPE_STYLE:
            continue
        var strings = record.strings
        var name = String("")
        if not r2004:
            name = take_text(data, strings)
            if strings.failed or name == "":
                continue
        _object_head(data, record, later, r2000, r14)
        if r2004:
            name = take_plain(data, record.body)
            if record.body.failed or name == "":
                continue
        style_names[record.handle] = name
    var line_types = Dict[Int, Int]()
    var type_names = Dict[Int, String]()
    var type_order = List[Int]()
    var year = 2018 if newest else (
        2013 if later else (2010 if r2010 else (2007 if r2007 else 2004))
    )
    for index in range(len(places)):
        var record = open_object(data, places[index].offset, r2007, r2004, r14)
        if (
            not record.body.failed
            and not r2004
            and record.type == TYPE_LINE_CONTROL
        ):
            type_order = decode_ltype_control(data, record, year)
            continue
        if record.body.failed or record.type != TYPE_LINE_TYPE:
            continue
        var strings = record.strings
        var name = String("")
        if not r2004:
            name = take_text(data, strings)
            if strings.failed or name == "":
                continue
        _object_head(data, record, later, r2000, r14)
        if r2004:
            var early = record.body
            name = take_plain(data, early)
            record.body = early
            if early.failed or name == "":
                continue
        var id = drawing.line_type(name)
        line_types[record.handle] = id.value
        type_names[record.handle] = name
        # The first three have a fixed meaning.
        if id.value > SOLID_LINE.value:
            var marks = List[LineMark]()
            drawing.line_types[id.value].pattern = _pattern(
                data, record, r2004, style_names, marks
            )
            drawing.line_types[id.value].marks = marks^
    var multiline_styles = Dict[Int, String]()
    var styles = Dict[Int, Int]()
    for index in range(len(places)):
        var record = open_object(data, places[index].offset, r2007, r2004, r14)
        if (
            not record.body.failed
            and not r2004
            and record.type == TYPE_MLINE_STYLE
        ):
            var decoded = decode_mline_style(data, record, year)
            if decoded:
                ref style = decoded.value()
                var fields = mline_style_fields(style, type_names, type_order)
                multiline_styles[record.handle] = style.name
                drawing.catalog.styles.append(
                    CompositeStyle(
                        "MLINESTYLE",
                        hex_upper(record.handle),
                        style.name,
                        dxf_tags(fields.to_dxf()),
                    )
                )
            continue
        if record.body.failed or record.type != TYPE_STYLE:
            continue
        var strings = record.strings
        var name = String("")
        if not r2004:
            name = take_text(data, strings)
            if strings.failed or name == "":
                continue
        _object_head(data, record, later, r2000, r14)
        var c = record.body
        if r2004:
            name = take_plain(data, c)
            if c.failed or name == "":
                continue
        # An `AC1015` object head already read the table flags of the style.
        if r14:
            _ = take(data, c, 1)
            _ = take_short(data, c)
            _ = take(data, c, 1)
        _ = take(data, c, 1)
        var shape = take(data, c, 1) == 1
        _ = take_bd(data, c)
        var width = take_bd(data, c)
        var oblique = take_bd(data, c)
        _ = take(data, c, 8)
        _ = take_bd(data, c)
        var font = take_plain(data, c) if r2004 else take_text(data, strings)
        _ = take_plain(data, c) if r2004 else take_text(data, strings)
        if c.failed or (not r2004 and strings.failed) or shape:
            continue
        var id = drawing.style(name)
        if width > 0.0:
            drawing.styles[id.value].width = width
        drawing.styles[id.value].oblique = Angle64(oblique, RADIAN)
        drawing.styles[id.value].font = font
        styles[record.handle] = id.value
    for index in range(len(places)):
        var record = open_object(data, places[index].offset, r2007, r2004, r14)
        if record.body.failed or record.type != TYPE_DIMSTYLE:
            continue
        var strings = record.strings
        var name = String("")
        if not r2004:
            name = take_text(data, strings)
            if strings.failed or name == "":
                continue
            record.strings = strings
        _object_head(data, record, later, r2000, r14)
        if r2004:
            name = take_plain(data, record.body)
            if record.body.failed or name == "":
                continue
        dim_handles.append(record.handle)
        dim_names.append(name)
        var settings = _dimstyle_settings(
            data, record, name, r14, r2007 or r2010, r2004
        )
        if settings:
            # An annotative scale of zero is stored as zero. A tolerance
            # still needs a positive multiplier for its displayed height.
            var factor = settings.value().scale
            dim_heights.append(
                settings.value().height * (factor if factor > 0.0 else 1.0)
            )
            drawing.dimension_styles[name.upper()] = settings.take()
        else:
            dim_heights.append(0.0)
    var book_rgb = Dict[Int, Int]()
    var book_name = Dict[Int, String]()
    var imagedefs = Dict[Int, String]()
    if imagedef_type >= 0:
        for index in range(len(places)):
            var record = open_object(
                data, places[index].offset, r2007, r2004, r14
            )
            if record.body.failed or record.type != imagedef_type:
                continue
            var strings = record.strings
            _object_head(data, record, later, r2000, r14, False)
            var c = record.body
            _ = take_long(data, c)
            _ = take_double(data, c)
            _ = take_double(data, c)
            var path = _label(data, c, strings, r2004)
            if not c.failed and path != "":
                imagedefs[record.handle] = path
    var underlay_paths = Dict[Int, String]()
    var underlay_pages = Dict[Int, String]()
    if pdfdef_type >= 0 or dwfdef_type >= 0 or dgndef_type >= 0:
        for index in range(len(places)):
            var record = open_object(
                data, places[index].offset, r2007, r2004, r14
            )
            if record.body.failed or (
                record.type != pdfdef_type
                and record.type != dwfdef_type
                and record.type != dgndef_type
            ):
                continue
            var strings = record.strings
            _object_head(data, record, later, r2000, r14, False)
            var c = record.body
            var path = _label(data, c, strings, r2004)
            var page = _label(data, c, strings, r2004)
            if not c.failed:
                underlay_paths[record.handle] = path
                underlay_pages[record.handle] = page
    if color_type >= 0 and not r2000 and not r14:
        for index in range(len(places)):
            var record = open_object(
                data, places[index].offset, r2007, r2004, r14
            )
            if record.body.failed or record.type != color_type:
                continue
            var strings = record.strings
            _object_head(data, record, later, r2000, r14, False)
            var c = record.body
            _ = take_short(data, c)
            var value = take_long(data, c)
            var name = _cmc_name(data, c, strings, r2004)
            if c.failed:
                continue
            book_rgb[record.handle] = _rgb(value)
            book_name[record.handle] = name
    # The layers and the blocks come first: an entity names them by handle.
    for index in range(len(places)):
        var record = open_object(data, places[index].offset, r2007, r2004, r14)
        if record.body.failed:
            continue
        if record.type != TYPE_LAYER and record.type != TYPE_BLOCK_HEADER:
            continue
        var strings = record.strings
        var name = String("")
        if not r2004:
            name = take_text(data, strings)
            if strings.failed or name == "":
                continue
        _object_head(data, record, later, r2000, r14)
        var c = record.body
        if r2004:
            name = take_plain(data, c)
            if c.failed or name == "":
                continue
        if record.type == TYPE_BLOCK_HEADER:
            name = whole.get(record.handle, name)
            # Two blocks do not become one because their names agree.
            var copies = 0
            var free = name
            while _has_block(drawing, free):
                copies += 1
                free = String(name, "~", copies)
            name = free
        if record.type == TYPE_LAYER:
            var state: Int
            if r14:
                _ = take(data, c, 1)
                _ = take_short(data, c)
                _ = take(data, c, 1)
                state = 1 if take(data, c, 1) == 1 else 0
                if take(data, c, 1) == 0:
                    state |= 2
                _ = take(data, c, 1)
                _ = take(data, c, 1)
            else:
                state = take_short(data, c)
            var color = take_short(data, c)
            var value = 0 if r2000 or r14 else take_long(data, c)
            # An index of zero says that the value has the color. A high
            # byte of 0xC3 is an index in the low byte.
            var rgb = _rgb(value)
            var color_name = String("")
            if not r2000 and not r14:
                color_name = _cmc_name(data, c, strings, r2004)
            if rgb >= 0 and color == 0:
                color = nearest_index(rgb)
            elif value >> 24 == 0xC3 and color == 0:
                color = value & 255
            var id = drawing.layer(name)
            if not c.failed and color >= 1 and color <= 255:
                drawing.layers[id.value].color = color
                drawing.layers[id.value].rgb = rgb
                drawing.layers[id.value].color_name = color_name
            # The handles of the plot style and the material come before
            # the handle of the line type.
            var refs = record.refs
            _ = take_handle(data, refs, record.handle)
            if not r2004:
                _ = take_handle(data, refs, record.handle)
            var line = line_types.get(
                take_handle(data, refs, record.handle), SOLID_LINE.value
            )
            if not refs.failed:
                drawing.layers[id.value].line_type = LineTypeId(line)
            if not c.failed:
                drawing.layers[id.value].frozen = state & 1 != 0
                drawing.layers[id.value].off = state & 2 != 0
                drawing.layers[id.value].line_weight = lineweight_from_index(
                    (state & 0x03E0) >> 5
                )
            layer_handles.append(record.handle)
            layer_ids.append(id)
        else:
            # A record that keeps its name in the data then has the table flags.
            if r2004:
                _ = take(data, c, 1)
                _ = take_short(data, c)
                _ = take(data, c, 1)
            var flags = take(data, c, 4)
            # The loaded bit starts in version `AC1015`.
            if not r14:
                _ = take(data, c, 1)
            # The low two bits mark an external reference, which owns nothing.
            # The count of the objects that a block owns starts in `AC1018`.
            if flags & 3 == 0 and not r14 and not r2000:
                _ = take_long(data, c)
            var base = take_point(data, c)
            var id = drawing.block(name)
            drawing.blocks[id.value].source_handle = record.handle
            if not c.failed:
                drawing.blocks[id.value].base = base
            block_handles.append(record.handle)
            block_ids.append(id)
    var marks = Dict[Int, _DwgMark]()
    for index in range(len(places)):
        var record = open_object(data, places[index].offset, r2007, r2004, r14)
        if record.body.failed or record.type != TYPE_DEFINITION:
            continue
        var head = entity_head(data, record, later, r2007, r2004, r2000, r14)
        try:
            var parts = _text_parts(data, record, newest, r2004, r14, r2010)
            var owner = _find(block_handles, head.owner)
            marks[record.handle] = _DwgMark(
                parts.tag,
                parts.text,
                parts.at,
                parts.height,
                parts.rotation,
                owner,
                parts.invisible,
            )
        except:
            continue
    for index in range(len(places)):
        var record = open_object(data, places[index].offset, r2007, r2004, r14)
        if record.body.failed:
            drawing.skipped += 1
            continue
        var type = record.type
        if (
            type != TYPE_TEXT
            and type != TYPE_INSERT
            and type != TYPE_GRID
            and type != TYPE_ARC
            and type != TYPE_CIRCLE
            and type != TYPE_LINE
            and type != TYPE_POINT
            and type != TYPE_ELLIPSE
            and type != TYPE_SPLINE
            and type != TYPE_PARAGRAPH
            and type != TYPE_HATCH
            and type != TYPE_FACE
            and type != TYPE_SOLID
            and type != TYPE_TRACE
            and type != TYPE_LEADER
            and type != TYPE_VIEWPORT
            and type != TYPE_RAY
            and type != TYPE_ENDLESS
            and type != table_type
            and type != multileader_type
            and type != TYPE_FACE_MESH
            and type != TYPE_MULTILINE
            and type != mesh_type
            and type != image_type
            and type != wipeout_type
            and type != pdf_type
            and type != dwf_type
            and type != dgn_type
            and type != helix_type
            and type != TYPE_SHAPE
            and type != TYPE_TOLERANCE
            and type != TYPE_REGION
            and type != TYPE_SOLID3
            and type != TYPE_BODY
            and not (type >= TYPE_DIMENSION and type < TYPE_DIMENSION + 7)
            and type != TYPE_LWPOLYLINE
            and type != TYPE_POLYLINE_2D
            and type != TYPE_POLYLINE_3D
            and type != TYPE_DEFINITION
        ):
            continue
        var head = entity_head(data, record, later, r2007, r2004, r2000, r14)
        var found = _find(layer_handles, head.layer)
        var target = -1
        if head.mode == 0:
            var owner = _find(block_handles, head.owner)
            if owner >= 0:
                target = block_ids[owner].value
        if record.body.failed or found < 0 or (head.mode == 0 and target < 0):
            drawing.skipped += 1
            continue
        var layer = layer_ids[found]
        var line_type = LAYER_LINE
        if head.line_flag == 1:
            line_type = BLOCK_LINE
        elif head.line_flag == 2:
            line_type = SOLID_LINE
        elif head.line_flag == 3:
            line_type = LineTypeId(line_types.get(head.line_type, 0))
        var line_scale = head.line_scale if head.line_scale > 0.0 else 1.0
        var c = record.body
        try:
            if type == TYPE_VIEWPORT:
                var viewport = _viewport(
                    data,
                    record,
                    layer_handles,
                    layer_ids,
                    r14,
                    not r2004,
                )
                # The first window of a sheet is the sheet itself.
                if head.mode == 1:
                    viewport.whole = len(drawing.viewports) == 0
                    drawing.viewports.append(viewport^)
                elif target >= 0:
                    ref block = drawing.blocks[target]
                    viewport.whole = len(block.viewports) == 0
                    block.viewports.append(viewport^)
                continue
            if type == TYPE_DEFINITION:
                var parts = _text_parts(data, record, newest, r2004, r14, r2010)
                if target >= 0:
                    drawing.blocks[target].definitions.append(
                        AttributeDefinition(
                            parts.tag,
                            parts.text,
                            parts.prompt,
                            parts.constant,
                            parts.invisible,
                        )
                    )
                continue
            if (
                type == multileader_type
                or type == TYPE_FACE_MESH
                or type == TYPE_MULTILINE
                or type == mesh_type
                or type == TYPE_REGION
                or type == TYPE_SOLID3
                or type == TYPE_BODY
                or type == TYPE_LEADER
            ):
                var parts: List[Entity]
                if type == TYPE_LEADER:
                    parts = _leader_parts(
                        data,
                        record,
                        layer,
                        r14,
                        file.version == DWG_AC1012,
                        r2010,
                        dim_handles,
                        dim_names,
                        drawing.dimension_styles,
                    )
                elif (
                    type == TYPE_REGION
                    or type == TYPE_SOLID3
                    or type == TYPE_BODY
                ):
                    parts = _modeler_parts(
                        file, data, record, layer, later, r2007 or r2010
                    )
                elif type == TYPE_MULTILINE:
                    parts = _multiline(
                        data, record, layer, year, multiline_styles
                    )
                elif type == mesh_type:
                    parts = _mesh(data, record, layer, r2004)
                elif type == TYPE_FACE_MESH:
                    parts = _face_mesh(
                        data,
                        offsets,
                        record,
                        later,
                        layer,
                        r2007,
                        r2004,
                        r2000,
                        r14,
                    )
                else:
                    if skip_mleaders:
                        continue
                    parts = _multileader(
                        data,
                        record,
                        layer,
                        block_handles,
                        block_ids,
                        drawing,
                        marks,
                        r2004,
                        r2010,
                    )
                for part in range(len(parts)):
                    parts[part].color = head.color
                    if part == 0:
                        parts[part].handle = record.handle
                    parts[part].rgb = head.rgb
                    if head.color_book != 0:
                        parts[part].rgb = book_rgb.get(
                            head.color_book, head.rgb
                        )
                        parts[part].color_name = book_name.get(
                            head.color_book, ""
                        )
                    parts[part].line_type = line_type
                    parts[part].line_scale = line_scale
                    parts[part].line_weight = head.line_weight
                    parts[part].transparency = head.transparency
                    if head.mode == 1:
                        drawing.add_to_paper(parts[part].copy())
                    elif target < 0:
                        drawing.add(parts[part].copy())
                    else:
                        drawing.add_to_block(
                            BlockId(target), parts[part].copy()
                        )
                    shapes[record.handle] = parts[part].points.copy()
                continue
            var entity: Entity
            if type == image_type or type == wipeout_type:
                entity = _image(data, c, layer, r2010)
                if type == image_type:
                    var refs = record.refs
                    var named = take_handle(data, refs, record.handle)
                    if named in imagedefs:
                        entity.text = imagedefs[named]
                else:
                    entity.attachment.value().record = "WIPEOUT"
            elif type == pdf_type or type == dwf_type or type == dgn_type:
                entity = _underlay(data, c, layer)
                if type == dwf_type:
                    entity.attachment.value().record = "DWFUNDERLAY"
                elif type == dgn_type:
                    entity.attachment.value().record = "DGNUNDERLAY"
                var refs = record.refs
                var named = take_handle(data, refs, record.handle)
                if named in underlay_paths:
                    entity.text = underlay_paths[named]
                    entity.page = underlay_pages[named]
            elif type == TYPE_SHAPE:
                entity = _shape(data, c, layer)
            elif type == TYPE_TOLERANCE:
                var refs = record.refs
                var style = take_handle(data, refs, record.handle)
                var named = _find(dim_handles, style)
                var height = 1.0
                if named >= 0 and dim_heights[named] > 0.0 and not r14:
                    height = dim_heights[named]
                entity = _tolerance(
                    data,
                    record,
                    layer,
                    r2004,
                    r14,
                    height,
                    dim_names[named] if named >= 0 else "",
                )
            elif type == TYPE_LINE:
                var thick = 0.0
                if r14:
                    entity = line_entity(
                        layer, take_point(data, c), take_point(data, c)
                    )
                    entity.extrusion = _plane(data, c, thick, True)
                else:
                    var flat = take(data, c, 1) == 1
                    var x = take_double(data, c)
                    var x2 = take_dd(data, c, x)
                    var y = take_double(data, c)
                    var y2 = take_dd(data, c, y)
                    var z = 0.0
                    var z2 = 0.0
                    if not flat:
                        z = take_double(data, c)
                        z2 = take_dd(data, c, z)
                    entity = line_entity(layer, v3(x, y, z), v3(x2, y2, z2))
                    entity.extrusion = _plane(data, c, thick, False)
                entity.thickness = thick
            elif type == TYPE_POINT:
                entity = point_entity(layer, take_point(data, c))
                var thick = 0.0
                entity.extrusion = _plane(data, c, thick, r14)
                entity.thickness = thick
                _ = take_bd(data, c)
            elif type == TYPE_RAY or type == TYPE_ENDLESS:
                var at = take_point(data, c)
                entity = ray_entity(
                    layer, at, take_point(data, c), type == TYPE_ENDLESS
                )
            elif type == TYPE_CIRCLE:
                var center = take_point(data, c)
                entity = circle_entity(layer, center, take_bd(data, c))
                var thick = 0.0
                entity.extrusion = _plane(data, c, thick, r14)
                entity.thickness = thick
            elif type == TYPE_ARC:
                var center = take_point(data, c)
                var radius = take_bd(data, c)
                var thick = 0.0
                var normal = _plane(data, c, thick, r14)
                var start = take_bd(data, c)
                var end = take_bd(data, c)
                entity = arc_entity(
                    layer,
                    center,
                    radius,
                    Angle64(start, RADIAN),
                    Angle64(end, RADIAN),
                )
                entity.extrusion = normal
                entity.thickness = thick
            elif type == TYPE_ELLIPSE:
                var center = take_point(data, c)
                var major = take_point(data, c)
                _ = take_point(data, c)
                var ratio = take_bd(data, c)
                var start = take_bd(data, c)
                var end = take_bd(data, c)
                entity = ellipse_entity(
                    layer,
                    center,
                    major,
                    ratio,
                    Angle64(start, RADIAN),
                    Angle64(end, RADIAN),
                )
            elif type == TYPE_SPLINE or type == helix_type:
                entity = _spline(data, c, later, layer)
            elif type == TYPE_PARAGRAPH:
                entity = _paragraph(
                    data, record, layer, r2004, not r2004, drawing.text_size
                )
                paragraphs[record.handle] = entity.text
                entity.paragraph = entity.text
                entity.text = plain_text(entity.text)
                var refs = record.refs
                var named = styles.get(
                    take_handle(data, refs, record.handle),
                    STANDARD_STYLE.value,
                )
                entity.style = TextStyleId(named)
                entity.scale = v3(drawing.styles[named].width, 1.0, 1.0)
                entity.oblique = drawing.styles[named].oblique
            elif type == TYPE_HATCH:
                entity = _hatch(data, record, layer, r2004, shaded, fitted)
            elif type == TYPE_SOLID or type == TYPE_TRACE:
                var thick = 0.0
                if r14:
                    thick = take_bd(data, c)
                elif take(data, c, 1) == 0:
                    thick = take_bd(data, c)
                var z = take_bd(data, c)
                var corners = List[V3]()
                for _ in range(4):
                    corners.append(_flat(data, c, z))
                # The third and fourth corners are across each other.
                entity = face_entity(
                    layer,
                    corners[0],
                    corners[1],
                    corners[3],
                    corners[2],
                    0,
                    2 if type == TYPE_TRACE else 1,
                )
                entity.thickness = thick
                if r14:
                    entity.extrusion = take_point(data, c)
                elif take(data, c, 1) == 0:
                    entity.extrusion = take_point(data, c)
            elif type == TYPE_FACE:
                if r14:
                    var corners = List[V3]()
                    for _ in range(4):
                        corners.append(take_point(data, c))
                    var hidden = take_short(data, c)
                    entity = face_entity(
                        layer,
                        corners[0],
                        corners[1],
                        corners[2],
                        corners[3],
                        hidden,
                    )
                else:
                    var plain = take(data, c, 1) == 1
                    var level = take(data, c, 1) == 1
                    var x = take_double(data, c)
                    var y = take_double(data, c)
                    var z = 0.0 if level else take_double(data, c)
                    var corners: List[V3] = [v3(x, y, z)]
                    for _ in range(3):
                        x = take_dd(data, c, x)
                        y = take_dd(data, c, y)
                        z = take_dd(data, c, z)
                        corners.append(v3(x, y, z))
                    var hidden = 0
                    if not plain:
                        hidden = take_short(data, c)
                    entity = face_entity(
                        layer,
                        corners[0],
                        corners[1],
                        corners[2],
                        corners[3],
                        hidden,
                    )
            elif type >= TYPE_DIMENSION and type < TYPE_DIMENSION + 7:
                # The seven kinds of dimension name a style, then the
                # block that holds their lines, arrows and text.
                var refs = record.refs
                var style = take_handle(data, refs, record.handle)
                var block = _find(
                    block_handles, take_handle(data, refs, record.handle)
                )
                # A handle that cannot be read is zero, which names no block.
                if block < 0:
                    raise Error("A DWG dimension names no block")
                entity = _dimension_entity(
                    data,
                    record,
                    layer,
                    block_ids[block],
                    type,
                    later,
                    r2010,
                    r2007,
                    r2004,
                    r14,
                )
                var named = _find(dim_handles, style)
                if named >= 0:
                    entity.dim_style = dim_names[named]
            elif type == TYPE_LWPOLYLINE:
                entity = _polyline(data, c, layer, r14)
            elif type == TYPE_POLYLINE_2D or type == TYPE_POLYLINE_3D:
                var refs = record.refs
                var flags: Int
                var normal = v3(0.0, 0.0, 1.0)
                var start_width = 0.0
                var end_width = 0.0
                var thick = 0.0
                if type == TYPE_POLYLINE_2D:
                    flags = take_short(data, c)
                    _ = take_short(data, c)
                    start_width = take_bd(data, c)
                    end_width = take_bd(data, c)
                    if r14:
                        thick = take_bd(data, c)
                        _ = take_bd(data, c)
                        normal = take_point(data, c)
                    else:
                        if take(data, c, 1) == 0:
                            thick = take_bd(data, c)
                        _ = take_bd(data, c)
                        if take(data, c, 1) == 0:
                            normal = take_point(data, c)
                else:
                    _ = take(data, c, 8)
                    flags = take(data, c, 8)
                var owned: List[Int]
                if r14 or r2000:
                    var first = take_handle(data, refs, record.handle)
                    var last = take_handle(data, refs, record.handle)
                    owned = _chain(
                        data,
                        offsets,
                        first,
                        last,
                        later,
                        r2007,
                        r2004,
                        r2000,
                        r14,
                    )
                else:
                    owned = _owned(data, c, refs, record.handle)
                entity = _vertices(
                    data,
                    offsets,
                    owned,
                    later,
                    layer,
                    flags & 1 == 1,
                    r2007,
                    r2004,
                    r2000,
                    r14,
                    start_width,
                    end_width,
                )
                if type == TYPE_POLYLINE_2D:
                    entity.pline_gen = flags & 128 != 0
                    entity.extrusion = normal
                    entity.thickness = thick
            elif type == TYPE_TEXT:
                var parts = _text_parts(data, record, newest, r2004, r14, r2010)
                var height = parts.height
                if not height > 0.0 and drawing.text_size > 0.0:
                    height = drawing.text_size
                entity = text_entity(
                    layer,
                    parts.at,
                    height,
                    Angle64(parts.rotation, RADIAN),
                    parts.text,
                )
                if parts.width > 0.0:
                    entity.scale = v3(parts.width, 1.0, 1.0)
                entity.extrusion = parts.extrusion
                entity.thickness = parts.thickness
                entity.backward = parts.generation & 2 != 0
                entity.upside_down = parts.generation & 4 != 0
                var refs = record.refs
                var named = styles.get(
                    take_handle(data, refs, record.handle),
                    STANDARD_STYLE.value,
                )
                entity.style = TextStyleId(named)
                if parts.width_default:
                    entity.scale = v3(drawing.styles[named].width, 1.0, 1.0)
                entity.oblique = drawing.styles[
                    named
                ].oblique if parts.oblique_default else parts.oblique
            else:
                var at = take_point(data, c)
                var sx = 1.0
                var sy: Float64
                var sz: Float64
                if r14:
                    sx = take_bd(data, c)
                    sy = take_bd(data, c)
                    sz = take_bd(data, c)
                else:
                    var kind = take(data, c, 2)
                    if kind == 0 or kind == 2:
                        sx = take_double(data, c)
                    sy = sx
                    sz = sx
                    if kind < 2:
                        sy = take_dd(data, c, sx)
                        sz = take_dd(data, c, sx)
                var rotation = take_bd(data, c)
                var normal = take_point(data, c)
                var has_attributes = take(data, c, 1) == 1
                var refs = record.refs
                var block = _find(
                    block_handles, take_handle(data, refs, record.handle)
                )
                if block < 0:
                    raise Error("A DWG insert names no block")
                var owned = List[Int]()
                if has_attributes:
                    if r14 or r2000:
                        var first = take_handle(data, refs, record.handle)
                        var last = take_handle(data, refs, record.handle)
                        owned = _chain(
                            data,
                            offsets,
                            first,
                            last,
                            later,
                            r2007,
                            r2004,
                            r2000,
                            r14,
                        )
                    else:
                        owned = _owned(data, c, refs, record.handle)
                # A table starts as an insert of the block that holds its
                # lines and text. The objects that it owns are not read.
                if type == table_type:
                    owned.clear()
                entity = insert_entity(
                    layer,
                    block_ids[block],
                    at,
                    v3(sx, sy, sz),
                    Angle64(rotation, RADIAN),
                )
                entity.extrusion = normal
                if type == TYPE_GRID:
                    var columns = take_short(data, c)
                    var rows = take_short(data, c)
                    var step = take_bd(data, c)
                    set_grid(entity, columns, rows, step, take_bd(data, c))
                for k in range(len(owned)):
                    var child = open_object(
                        data, offsets.get(owned[k], -1), r2007, r2004, r14
                    )
                    if child.body.failed or child.type != TYPE_ATTRIBUTE:
                        raise Error("A DWG insert owns no attribute there")
                    _ = entity_head(
                        data, child, later, r2007, r2004, r2000, r14
                    )
                    # An attribute that is not read does not take its
                    # insert with it.
                    try:
                        var parts = _text_parts(
                            data, child, newest, r2004, r14, r2010
                        )
                        entity.attributes.append(
                            Attribute(
                                parts.tag,
                                parts.text,
                                parts.at,
                                parts.height,
                                Angle64(parts.rotation, RADIAN),
                                parts.invisible,
                            )
                        )
                    except:
                        drawing.skipped += 1
            if c.failed:
                raise Error("A DWG entity ends before its data")
            entity.color = head.color
            entity.handle = record.handle
            if record.handle in paragraphs:
                var shade = paragraph_color(
                    paragraphs[record.handle], entity.color
                )
                if shade != entity.color:
                    entity.color = shade
                entity.font = paragraph_font(paragraphs[record.handle], "")
            entity.rgb = head.rgb
            if head.color_book != 0:
                entity.rgb = book_rgb.get(head.color_book, head.rgb)
                entity.color_name = book_name.get(head.color_book, "")
            entity.line_type = line_type
            entity.line_scale = line_scale
            entity.line_weight = head.line_weight
            entity.transparency = head.transparency
            shapes[record.handle] = entity.points.copy()
            if head.mode == 1:
                drawing.add_to_paper(entity^)
            elif target < 0:
                drawing.add(entity^)
            else:
                drawing.add_to_block(BlockId(target), entity^)
        except:
            drawing.skipped += 1
    for index in range(len(drawing.viewports)):
        if drawing.viewports[index].clip_id in shapes:
            drawing.viewports[index].clip = shapes[
                drawing.viewports[index].clip_id
            ].copy()
    for block in range(len(drawing.blocks)):
        for index in range(len(drawing.blocks[block].viewports)):
            if drawing.blocks[block].viewports[index].clip_id in shapes:
                drawing.blocks[block].viewports[index].clip = shapes[
                    drawing.blocks[block].viewports[index].clip_id
                ].copy()
    apply_text_size(drawing)
    return drawing^


def read_dwg(path: String) raises -> Drawing:
    """Return the drawing of a DWG file.

    Args:
        path: The file.

    Returns:
        The drawing.

    Raises:
        Error: If the file cannot be read, or `read_dwg_sections` or
            `dwg_drawing` refuses it.
    """
    return dwg_drawing(read_dwg_sections(path))
