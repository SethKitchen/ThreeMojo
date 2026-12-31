# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""PLY files, from three.js `examples/jsm/loaders/PLYLoader.js`.

The Stanford polygon format: a text header that lists elements and their
properties, then the elements' rows, as text or as binary in either byte
order. `parse_ply` turns a file into one indexed `BufferGeometry`, and
`read_ply` reads a file first.

The header is `ply`, `format ascii 1.0`, `format binary_little_endian 1.0`
or `format binary_big_endian 1.0`, then `element name count` lines, each
followed by its properties: `property type name` or `property list
count_type item_type name`. `comment` and `obj_info` lines are skipped,
and `end_header` ends it. Every PLY scalar type is read: `char`, `uchar`,
`short`, `ushort`, `int`, `uint`, `float` and `double`, and their other
names `int8` through `float64`.

What is read is what three.js's loader reads:

- The `vertex` element: `x`, `y` and `z` into `position`, or `px`,
  `py` and `pz`, or `posx`, `posy` and `posz`, which a file must have;
  `nx`, `ny` and `nz` into `normal`, or `normalx` and so on; `s` and `t` into `uv`,
  or `u` and `v`, `texture_u` and `texture_v`, or `tx` and `ty`; and
  `red`, `green` and `blue` into `color`, or their other names, `r` or
  `diffuse_red` and so on. A color is scaled by its type and decoded from
  sRGB to linear light, as three.js reads it since r187: a `ushort` is
  divided by 65535, a `float` or a `double` is taken as it is, and any
  other type is divided by 255. three.js then rounds the color back to
  the type of the file, and this keeps it. An `alpha` or `a` is scaled in
  the same way and kept as the color's fourth channel, which three.js
  leaves out.
- The `face` element: its `vertex_indices` or `vertex_index` list, into
  the geometry's index. A convex face of more than three corners is cut
  into a fan from its first corner. A face that is not convex is cut by
  earcut, as `loaders.obj` cuts an OBJ face, and a face with no area is
  refused. three.js cuts a quad on its other diagonal, and leaves out a
  face of five or more.
- A face's own `texcoord` list and its `red`, `green` and `blue`, or
  their other names: three.js's `faceVertexUvs` and `faceVertexColors`.
  The geometry then loses its index, as three.js's `toNonIndexed` makes
  it, and they replace `uv` and `color` at every corner of the face. A
  color is decoded from sRGB, as a vertex's is. A `texcoord` holds two
  numbers for each corner. three.js reads one only for a triangle.
- Every other element and property is read past and dropped.

A file without a `face` element is a point cloud: its geometry has no
index, as three.js's has none.

The header and an ASCII body are read as UTF-8. A byte that is not UTF-8
becomes U+FFFD, as three.js's `TextDecoder` decodes the body, so a
comment in another encoding does not refuse the file.

**Options.** `PlyOptions` holds three.js's two mappings.
`set_property_name` renames a property of the file as the header is
read, three.js's `setPropertyNameMapping`: `diffuse_red` to `red` reads
it as a color. `set_custom_attribute` reads vertex properties into an
attribute of their own, one number each, three.js's
`setCustomPropertyNameMapping`. The attribute's item size is its count
of properties. It is read after the named ones, so an attribute named
`position` replaces the positions, as in three.js. A property it names
must be a single value of the `vertex` element, after the renames: one
that is not there is refused, where three.js reads `NaN`.

A header that is not PLY, a type or a format that is not known, a row
too short or too long for its properties, a file that ends early, a
value that is not a number of its type, a coordinate that is not finite
as a `Float32`, a vertex with some channels of a color, a normal or a
texture coordinate and not all of them, and a face that names a vertex
the file does not have are refused, naming what is wrong.

## Numerical range correction

Finite norm-dependent directions and lengths use scale-safe arithmetic.
Extreme finite results can differ from direct three.js r180 arithmetic.
See `docs/wiki/Norm-consumers.md` for the changed operations, retained
limits, and explicit zero and nonfinite rules.
"""

from std.math import isfinite

from core.ordinal import (
    index_in_count,
    ordinal_valid,
    require_valid,
    require_non_negative,
)

from core.binary import copy_byte_range
from loaders.bytes import bytes_match
from loaders.text_number import file_line
from loaders.js_text import split_fields

from loaders.fan import cut_polygon

from core.buffer_attribute import BufferAttribute
from core.buffer_geometry import COLOR, NORMAL, POSITION, UV, BufferGeometry
from math.vector3 import Vector3
from render.srgb import srgb_to_linear
from std.memory import bitcast
from std.pathlib import Path


@fieldwise_init
struct PlyFormat(Equatable, ImplicitlyCopyable, Writable):
    """How a PLY file stores its rows, as a type rather than a bare int.

    Three small integers that mean three encodings must not be
    interchangeable with a count. The type stops a bare integer at compile
    time, and `decode_ply_scalar` stops `PlyFormat(7)` with `is_valid`.
    """

    var value: Int

    def is_valid(self) -> Bool:
        """Return True if this is one of the three formats there are."""
        return ordinal_valid(self.value, PLY_BINARY_BIG_ENDIAN.value)


# Rows as lines of text, values split by white space.
comptime PLY_ASCII = PlyFormat(0)
# Rows as packed values, least significant byte first.
comptime PLY_BINARY_LITTLE_ENDIAN = PlyFormat(1)
# Rows as packed values, most significant byte first.
comptime PLY_BINARY_BIG_ENDIAN = PlyFormat(2)


@fieldwise_init
struct PlyScalar(Equatable, ImplicitlyCopyable, Writable):
    """The type of one PLY value, as a type rather than a bare int.

    `size` refuses a value that is not one of the eight types, which is
    the check every read goes through.
    """

    var value: Int

    def is_valid(self) -> Bool:
        """Return True if this is one of the eight types there are."""
        return self.value >= PLY_INT8.value and self.value <= PLY_FLOAT64.value

    def size(self) raises -> Int:
        """Return how many bytes a value of this type takes in a binary
        file.

        Returns:
            One, two, four or eight.

        Raises:
            Error: If this is not one of the eight types.
        """
        if not self.is_valid():
            raise Error("PLY: a scalar type that is not known: " + String(self))
        if self.value <= PLY_UINT8.value:
            return 1
        if self.value <= PLY_UINT16.value:
            return 2
        if self.value <= PLY_FLOAT32.value:
            return 4
        return 8

    def is_integer(self) -> Bool:
        """Return True for the six integer types, False for `float` and
        `double`, and for a type that is not valid."""
        return self.value >= PLY_INT8.value and self.value <= PLY_UINT32.value

    def is_signed(self) -> Bool:
        """Return True for `char`, `short` and `int`, the signed integer
        types."""
        return self.is_integer() and self.value % 2 == 0


comptime PLY_INT8 = PlyScalar(0)
comptime PLY_UINT8 = PlyScalar(1)
comptime PLY_INT16 = PlyScalar(2)
comptime PLY_UINT16 = PlyScalar(3)
comptime PLY_INT32 = PlyScalar(4)
comptime PLY_UINT32 = PlyScalar(5)
comptime PLY_FLOAT32 = PlyScalar(6)
comptime PLY_FLOAT64 = PlyScalar(7)


def ply_format(name: String) raises -> PlyFormat:
    """Return the format a header's `format` line names.

    Args:
        name: `ascii`, `binary_little_endian` or `binary_big_endian`.

    Returns:
        The format.

    Raises:
        Error: If the name is none of the three.
    """
    if name == "ascii":
        return PLY_ASCII
    if name == "binary_little_endian":
        return PLY_BINARY_LITTLE_ENDIAN
    if name == "binary_big_endian":
        return PLY_BINARY_BIG_ENDIAN
    raise Error("PLY: a format that is not known: " + name)


def ply_scalar(name: String) raises -> PlyScalar:
    """Return the type a `property` line names.

    Args:
        name: `char`, `uchar`, `short`, `ushort`, `int`, `uint`, `float`
            or `double`, or `int8`, `uint8`, `int16`, `uint16`, `int32`,
            `uint32`, `float32` or `float64`.

    Returns:
        The type.

    Raises:
        Error: If the name is none of these.
    """
    if name == "char" or name == "int8":
        return PLY_INT8
    if name == "uchar" or name == "uint8":
        return PLY_UINT8
    if name == "short" or name == "int16":
        return PLY_INT16
    if name == "ushort" or name == "uint16":
        return PLY_UINT16
    if name == "int" or name == "int32":
        return PLY_INT32
    if name == "uint" or name == "uint32":
        return PLY_UINT32
    if name == "float" or name == "float32":
        return PLY_FLOAT32
    if name == "double" or name == "float64":
        return PLY_FLOAT64
    raise Error("PLY: a scalar type that is not known: " + name)


def decode_ply_scalar(
    bytes: List[UInt8], at: Int, scalar: PlyScalar, format: PlyFormat
) raises -> Float64:
    """Read one value of a binary PLY file.

    Every type fits a `Float64` exactly, the 32-bit integers included.

    Args:
        bytes: The file.
        at: Where the value starts.
        scalar: Its type.
        format: The file's byte order: `PLY_BINARY_LITTLE_ENDIAN` or
            `PLY_BINARY_BIG_ENDIAN`.

    Returns:
        The value.

    Raises:
        Error: If the type is not valid, the format is not one of the two
            binary ones, or the value runs past the end of the file.
    """
    var size = scalar.size()
    if not format.is_valid() or format == PLY_ASCII:
        raise Error(
            "PLY: only a binary format has binary values, and this one is "
            + String(format)
        )
    if at < 0 or at + size > len(bytes):
        raise Error(
            "PLY: the file ends inside a value, at byte "
            + String(at)
            + " of "
            + String(len(bytes))
        )
    var big = format == PLY_BINARY_BIG_ENDIAN
    var raw = UInt64(0)
    # Every type takes a byte or more: the loop always runs.
    for index in range(size):  # pragma: no branch
        var byte = bytes[at + index] if big else bytes[at + size - 1 - index]
        raw = (raw << 8) | UInt64(byte)
    if scalar == PLY_FLOAT32:
        return Float64(bitcast[DType.float32](UInt32(raw)))
    if scalar == PLY_FLOAT64:
        return bitcast[DType.float64](raw)
    var value = Int(raw)
    var half = 1 << (size * 8 - 1)
    if scalar.is_signed() and value >= half:
        value -= half * 2
    return Float64(value)


@fieldwise_init
struct _Property(Copyable, Movable):
    """One `property` line: a value, or a list of them."""

    var name: String
    # The type of the value, or of each item of a list.
    var scalar: PlyScalar
    var is_list: Bool
    # The type of a list's length. Meaningless for a value.
    var count: PlyScalar


@fieldwise_init
struct _Element(Copyable, Movable):
    """One `element` line and the properties under it."""

    var name: String
    var rows: Int
    var properties: List[_Property]

    def find(self, names: List[String]) raises -> Int:
        """Return which property has one of `names`, trying them in
        order, or -1 when none does.

        Args:
            names: The names to look for.

        Returns:
            The property's position in a row, or -1.

        Raises:
            Error: If the property found is a list.
        """
        # Every call names at least one: the loop always runs.
        for name in names:  # pragma: no branch
            for index in range(len(self.properties)):
                if self.properties[index].name == name:
                    if self.properties[index].is_list:
                        raise Error(
                            "PLY: the property `"
                            + name
                            + "` of `"
                            + self.name
                            + "` must be a single value, not a list"
                        )
                    return index
        return -1


def _find_bytes(bytes: List[UInt8], word: String) -> Int:
    """Return where `word` first starts in the file, or -1.

    Args:
        bytes: The file.
        word: The ASCII text to look for, not empty.

    Returns:
        Its first byte, or -1 when the file does not hold it.
    """
    var count = word.byte_length()
    var limit = len(bytes)
    for at in range(limit - count + 1):
        if bytes_match(Span(bytes), at, limit, word):
            return at
    return -1


def _text(bytes: List[UInt8], start: Int, end: Int) -> String:
    """Return part of the file as text, as three.js's `TextDecoder` reads
    it: a byte that is not UTF-8 becomes U+FFFD.

    Args:
        bytes: The file.
        start: The first byte.
        end: One past the last byte.

    Returns:
        The text.
    """
    var part = copy_byte_range(bytes, start, end)
    return String(from_utf8_lossy=Span(part))


def _where(line: Int) -> String:
    """Return the prefix a header error names its line with."""
    return file_line("PLY header", line)


struct PlyOptions(Copyable, Movable):
    """How `parse_ply` names what it reads: three.js's
    `setPropertyNameMapping` and `setCustomPropertyNameMapping`."""

    # Each property renamed: `renamed_from[i]` is read as `renamed_to[i]`.
    var renamed_from: List[String]
    var renamed_to: List[String]
    # Each custom attribute's name and the vertex properties it reads, in
    # order.
    var custom_names: List[String]
    var custom_properties: List[List[String]]

    def __init__(out self):
        """Start with no renames and no custom attributes."""
        self.renamed_from = List[String]()
        self.renamed_to = List[String]()
        self.custom_names = List[String]()
        self.custom_properties = List[List[String]]()

    def set_property_name(mut self, name: String, read_as: String):
        """Read a property of the file under another name.

        Args:
            name: The name in the file.
            read_as: The name it is read as, such as `red`.
        """
        for at in range(len(self.renamed_from)):
            if self.renamed_from[at] == name:
                self.renamed_to[at] = read_as
                return
        self.renamed_from.append(name)
        self.renamed_to.append(read_as)

    def set_custom_attribute(
        mut self, attribute: String, var properties: List[String]
    ):
        """Read vertex properties into an attribute of their own.

        Args:
            attribute: The attribute's name in the geometry.
            properties: The vertex properties, by their names after the
                renames, one number each. An empty list reads nothing,
                as three.js reads nothing for it.
        """
        for at in range(len(self.custom_names)):
            if self.custom_names[at] == attribute:
                self.custom_properties[at] = properties^
                return
        self.custom_names.append(attribute)
        self.custom_properties.append(properties^)

    def renamed(self, name: String) -> String:
        """Return the name a property of the file is read as.

        Args:
            name: The name in the file.

        Returns:
            Its new name, or the name itself when it is not renamed.
        """
        for at in range(len(self.renamed_from)):
            if self.renamed_from[at] == name:
                return self.renamed_to[at]
        return name


def _parse_header(
    text: String, mut elements: List[_Element], options: PlyOptions
) raises -> PlyFormat:
    """Read the header, up to and not including `end_header`.

    Args:
        text: The header's text.
        elements: Where the elements go, in file order.
        options: The renames, applied to every property.

    Returns:
        The format.

    Raises:
        Error: If the first line is not `ply`, the format is missing or
            not known, an `element` or `property` line is malformed or
            names a type that is not known, a property comes before any
            element, an element is named twice, a list has a length that
            is not an integer type, or a line is not a header line.
    """
    var lines = List[String]()
    # A split yields at least one piece: the loop always runs.
    for raw in text.split("\n"):  # pragma: no branch
        lines.append(String(String(raw).strip()))
    if lines[0] != "ply":
        raise Error("PLY: the file does not start with `ply`")
    var format = PlyFormat(-1)
    for index in range(1, len(lines)):
        var fields = split_fields(lines[index])
        if len(fields) == 0:
            continue
        var line = index + 1
        var keyword = fields[0]
        if keyword == "comment" or keyword == "obj_info":
            continue
        if keyword == "format":
            if len(fields) != 3:
                raise Error(_where(line) + "`format` takes a name and 1.0")
            format = ply_format(fields[1])
        elif keyword == "element":
            if len(fields) != 3:
                raise Error(_where(line) + "`element` takes a name and a count")
            var rows: Int
            try:
                rows = Int(fields[2])
            except:
                raise Error(_where(line) + "not a count: " + fields[2])
            if rows < 0:
                raise Error(_where(line) + "a negative count: " + fields[2])
            for element in elements:
                if element.name == fields[1]:
                    raise Error(
                        _where(line) + "an element named twice: " + fields[1]
                    )
            elements.append(_Element(fields[1], rows, List[_Property]()))
        elif keyword == "property":
            if len(elements) <= 0:
                raise Error(_where(line) + "a property before any element")
            if len(fields) == 5 and fields[1] == "list":
                var count = ply_scalar(fields[2])
                if not count.is_integer():
                    raise Error(
                        _where(line)
                        + "a list's length must be an integer type, not "
                        + fields[2]
                    )
                elements[len(elements) - 1].properties.append(
                    _Property(
                        options.renamed(fields[4]),
                        ply_scalar(fields[3]),
                        True,
                        count,
                    )
                )
            elif len(fields) == 3 and fields[1] != "list":
                elements[len(elements) - 1].properties.append(
                    _Property(
                        options.renamed(fields[2]),
                        ply_scalar(fields[1]),
                        False,
                        PLY_UINT8,
                    )
                )
            else:
                raise Error(
                    _where(line)
                    + "`property` takes a type and a name, or `list`, two"
                    " types and a name"
                )
        else:
            raise Error(_where(line) + "not a header line: " + keyword)
    require_valid(format.is_valid(), "PLY: the header has no `format` line")
    return format


struct _Rows:
    """Reads the values of rows, one after the other, from text or binary."""

    var format: PlyFormat
    # Binary: where the next value starts.
    var at: Int
    # Text: the body's lines, the next to read, and the fields of the row
    # being read and the next of those.
    var lines: List[String]
    var line: Int
    var fields: List[String]
    var field: Int

    def __init__(out self, format: PlyFormat, var lines: List[String], at: Int):
        """Start at the first row.

        Args:
            format: The file's format.
            lines: A text body's lines, or none for a binary one.
            at: Where a binary body starts.
        """
        self.format = format
        self.at = at
        self.lines = lines^
        self.line = 0
        self.fields = List[String]()
        self.field = 0

    def begin(mut self) raises:
        """Start a row: for text, the next line with anything on it.

        Raises:
            Error: If a text body has no line left.
        """
        if self.format != PLY_ASCII:
            return
        while self.line < len(self.lines):
            self.fields = split_fields(self.lines[self.line])
            self.line += 1
            self.field = 0
            if len(self.fields) > 0:
                return
        raise Error("the file ends before the row")

    def end(self) raises:
        """Finish a row.

        Raises:
            Error: If a text row has values left over.
        """
        if self.field < len(self.fields):
            raise Error(
                "the row has more values than its properties: "
                + self.fields[self.field]
            )

    def value(
        mut self, bytes: List[UInt8], scalar: PlyScalar
    ) raises -> Float64:
        """Read the next value of the row.

        Args:
            bytes: The file.
            scalar: The value's type.

        Returns:
            The value.

        Raises:
            Error: If the row or the file ends first, or a text value is
                not a number of its type.
        """
        if self.format != PLY_ASCII:
            var value = decode_ply_scalar(bytes, self.at, scalar, self.format)
            self.at += scalar.size()
            return value
        if self.field >= len(self.fields):
            raise Error("the row has fewer values than its properties")
        var field = self.fields[self.field]
        self.field += 1
        if not scalar.is_integer():
            try:
                return Float64(field)
            except:
                raise Error("not a number: " + field)
        var whole: Int
        try:
            whole = Int(field)
        except:
            raise Error("not a whole number: " + field)
        var size = scalar.size()
        var low = 0
        var high = (1 << (size * 8)) - 1
        if scalar.is_signed():
            low = -(1 << (size * 8 - 1))
            high = (1 << (size * 8 - 1)) - 1
        if whole < low or whole > high:
            raise Error(
                "out of range for its type: "
                + field
                + ", which must be from "
                + String(low)
                + " to "
                + String(high)
            )
        return Float64(whole)


def _coordinate(value: Float64, what: String) raises -> Float32:
    """Return a vertex value narrowed to the `Float32` a geometry holds.

    Args:
        value: The value as read.
        what: Its property's name, for the error.

    Returns:
        The value.

    Raises:
        Error: If it is not finite as a `Float32`.
    """
    var narrow = Float32(value)
    if not isfinite(narrow):
        raise Error(
            "`" + what + "` must be a finite number, and it is " + String(value)
        )
    return narrow


def _color_range(scalar: PlyScalar) -> Float32:
    """Return the number that a full color channel of a type holds, one
    over three.js's `getColorScale`."""
    if scalar == PLY_FLOAT32 or scalar == PLY_FLOAT64:
        return 1
    return 65535 if scalar == PLY_UINT16 else 255


def _all_or_none(
    found: List[Int], what: String, owner: String = "vertex"
) raises -> Bool:
    """Return whether a vertex or a face has every channel of something,
    refusing some of them without the rest.

    Args:
        found: Each channel's position in a row, or -1.
        what: What the channels are, for the error.
        owner: The element, `vertex` or `face`, for the error.

    Returns:
        True when every channel is there, False when none is.

    Raises:
        Error: If some are there and some are not.
    """
    var count = 0
    # Every call names two channels or more: the loop always runs.
    for position in found:  # pragma: no branch
        if position >= 0:
            count += 1
    if count > 0 and count < len(found):
        raise Error(
            "PLY: a " + owner + " has some channels of its " + what + " only"
        )
    return count > 0


def _append_run(
    mut out: List[Float32], values: List[Float32], start: Int, count: Int
):
    """Append `count` values from `start`."""
    for at in range(start, start + count):  # pragma: no branch
        out.append(values[at])


def _names(*names: String) -> List[String]:
    """Return the names given, as a list."""
    var out = List[String]()
    # Every call names one or more: the loop always runs.
    for name in names:  # pragma: no branch
        out.append(name)
    return out^


def parse_ply(
    bytes: List[UInt8], options: PlyOptions = PlyOptions()
) raises -> BufferGeometry:
    """Read a PLY file's bytes into a geometry.

    Args:
        bytes: The whole file.
        options: The renames and the custom attributes.

    Returns:
        A geometry with `position`, and `normal`, `uv` and `color` when
        the vertices have them, indexed by the faces when the file has a
        `face` element. When the faces have texture coordinates or colors
        of their own, the geometry has no index, and those give `uv` and
        `color`.

    Raises:
        Error: If the header is refused (see the module docstring), the
            file has no `vertex` element or its vertices no `x`, `y` and
            `z`, a row is short, long or not numbers of its types, the
            file ends early, a coordinate is not finite, a vertex has only
            some channels of a normal, a texture coordinate or a color, or
            a face has fewer than three corners, names a vertex the file
            does not have, has no area, has some channels of a color,
            or has a `texcoord` without two numbers for each corner. Also
            if a custom attribute names a property the vertex element has
            not got, or a list.
    """
    var end = _find_bytes(bytes, "end_header")
    require_non_negative(end, "PLY: the file has no `end_header`")
    var elements = List[_Element]()
    var format = _parse_header(_text(bytes, 0, end), elements, options)
    var body = end + 10  # the length of `end_header`
    if body < len(bytes) and bytes[body] == 13:
        body += 1
    if body < len(bytes) and bytes[body] == 10:
        body += 1
    var lines = List[String]()
    if format == PLY_ASCII:
        var text = _text(bytes, body, len(bytes))
        # A split yields at least one piece: the loop always runs.
        for raw in text.split("\n"):  # pragma: no branch
            lines.append(String(raw))
    var rows = _Rows(format, lines^, body)

    var vertices = -1
    for index in range(len(elements)):
        if elements[index].name == "vertex":
            vertices = index
    require_non_negative(vertices, "PLY: the file has no `vertex` element")
    ref vertex = elements[vertices]
    var x = vertex.find(_names("x", "px", "posx"))
    var y = vertex.find(_names("y", "py", "posy"))
    var z = vertex.find(_names("z", "pz", "posz"))
    if x < 0 or y < 0 or z < 0:
        raise Error("PLY: a vertex must have `x`, `y` and `z`")
    var nx = vertex.find(_names("nx", "normalx"))
    var ny = vertex.find(_names("ny", "normaly"))
    var nz = vertex.find(_names("nz", "normalz"))
    var with_normal = _all_or_none([nx, ny, nz], "normal")
    var s = vertex.find(_names("s", "u", "texture_u", "tx"))
    var t = vertex.find(_names("t", "v", "texture_v", "ty"))
    var with_uv = _all_or_none([s, t], "texture coordinate")
    var r = vertex.find(_names("red", "diffuse_red", "r", "diffuse_r"))
    var g = vertex.find(_names("green", "diffuse_green", "g", "diffuse_g"))
    var b = vertex.find(_names("blue", "diffuse_blue", "b", "diffuse_b"))
    var with_color = _all_or_none([r, g, b], "color")
    var a = vertex.find(_names("alpha", "a"))
    if a >= 0 and not with_color:
        raise Error("PLY: a vertex has an alpha and no red, green and blue")
    var channels = 4 if a >= 0 else 3
    # three.js takes the type of red for all three.
    var color_range = Float32(255)
    if with_color:
        color_range = _color_range(vertex.properties[r].scalar)
    var vertex_count = vertex.rows
    # Each custom attribute's properties, by their places in a row.
    var custom_at = List[List[Int]]()
    var custom_values = List[List[Float32]]()
    for attribute in range(len(options.custom_names)):
        var places = List[Int]()
        for name in options.custom_properties[attribute]:
            var place = vertex.find(_names(name))
            if place < 0:
                raise Error(
                    "PLY: the custom attribute `"
                    + options.custom_names[attribute]
                    + "` reads `"
                    + name
                    + "`, which a vertex has not got"
                )
            places.append(place)
        custom_at.append(places^)
        custom_values.append(List[Float32]())

    var positions = List[Float32]()
    var normals = List[Float32]()
    var uvs = List[Float32]()
    var colors = List[Float32]()
    # Every face's corners, one after the other, and how many each has.
    var corners = List[Int]()
    var sizes = List[Int]()
    # A face's own texture coordinates and color, three.js's
    # `faceVertexUvs` and `faceVertexColors`: each face's `texcoord`
    # numbers and their count, and the places of its red, green and blue.
    var face_uvs = List[Float32]()
    var uv_sizes = List[Int]()
    var fr = -1
    var fg = -1
    var fb = -1
    var face_rgb = List[Float32]()
    # The `vertex` element is there: the loop always runs.
    for element in elements:  # pragma: no branch
        var is_vertex = element.name == "vertex"
        var is_face = element.name == "face"
        var list = -1
        # The face's `texcoord` list, read only in the face element.
        var uv_list = -1
        if is_face:
            for index in range(len(element.properties)):
                ref property = element.properties[index]
                if (
                    property.name == "vertex_indices"
                    or property.name == "vertex_index"
                ):
                    list = index
            require_non_negative(
                list, "PLY: a face must have `vertex_indices` or `vertex_index`"
            )
            if not element.properties[list].is_list:
                raise Error("PLY: a face's vertex indices must be a list")
            if not element.properties[list].scalar.is_integer():
                raise Error(
                    "PLY: a face's vertex indices must be an integer type"
                )
            # A face has its vertex indices: the loop always runs.
            for index in range(len(element.properties)):  # pragma: no branch
                ref property = element.properties[index]
                if property.name == "texcoord" and property.is_list:
                    uv_list = index
            fr = element.find(_names("red", "diffuse_red", "r", "diffuse_r"))
            fg = element.find(
                _names("green", "diffuse_green", "g", "diffuse_g")
            )
            fb = element.find(_names("blue", "diffuse_blue", "b", "diffuse_b"))
            _ = _all_or_none([fr, fg, fb], "color", "face")
        for row in range(element.rows):
            try:
                rows.begin()
                var values = List[Float64]()
                for index in range(len(element.properties)):
                    ref property = element.properties[index]
                    if not property.is_list:
                        values.append(rows.value(bytes, property.scalar))
                        continue
                    var length = Int(rows.value(bytes, property.count))
                    require_non_negative(
                        length, "a list with a negative length"
                    )
                    values.append(Float64(length))
                    for _ in range(length):
                        var item = rows.value(bytes, property.scalar)
                        if index == list:
                            corners.append(Int(item))
                        elif index == uv_list:
                            face_uvs.append(
                                _coordinate(item, "a texture coordinate")
                            )
                    if index == list:
                        sizes.append(length)
                    elif index == uv_list:
                        uv_sizes.append(length)
                rows.end()
                if is_face and fr >= 0:
                    # Three channels: the loop always runs.
                    for channel in [fr, fg, fb]:  # pragma: no branch
                        var value = _coordinate(
                            values[channel], "red, green or blue"
                        )
                        face_rgb.append(
                            srgb_to_linear(
                                value
                                / _color_range(element.properties[fr].scalar)
                            )
                        )
                if is_vertex:
                    positions.append(_coordinate(values[x], "x"))
                    positions.append(_coordinate(values[y], "y"))
                    positions.append(_coordinate(values[z], "z"))
                    if with_normal:
                        normals.append(_coordinate(values[nx], "nx"))
                        normals.append(_coordinate(values[ny], "ny"))
                        normals.append(_coordinate(values[nz], "nz"))
                    if with_uv:
                        uvs.append(_coordinate(values[s], "s"))
                        uvs.append(_coordinate(values[t], "t"))
                    if with_color:
                        # Three channels: the loop always runs.
                        for channel in [r, g, b]:  # pragma: no branch
                            var value = _coordinate(
                                values[channel], "red, green or blue"
                            )
                            colors.append(srgb_to_linear(value / color_range))
                        if a >= 0:
                            colors.append(
                                _coordinate(values[a], "alpha")
                                / _color_range(vertex.properties[a].scalar)
                            )
                    for attribute in range(len(custom_at)):
                        for place in custom_at[attribute]:
                            custom_values[attribute].append(
                                _coordinate(values[place], "a custom value")
                            )
            except reason:
                raise Error(
                    "PLY element `"
                    + element.name
                    + "` row "
                    + String(row)
                    + ": "
                    + String(reason)
                )

    var index = List[Int]()
    var first = 0
    # A texture coordinate and a color for each corner of each triangle.
    var with_face_uv = len(face_uvs) > 0
    var corner_uvs = List[Float32]()
    var corner_rgb = List[Float32]()
    var uv_first = 0
    for face in range(len(sizes)):
        var count = sizes[face]
        if count < 3:
            raise Error(
                "PLY face " + String(face) + ": a face needs three corners"
            )
        # A face has three corners or more here, and makes a triangle or
        # more: this loop and the three below always run.
        for corner in range(first, first + count):  # pragma: no branch
            if not index_in_count(corners[corner], vertex_count):
                raise Error(
                    "PLY face "
                    + String(face)
                    + ": it names vertex "
                    + String(corners[corner])
                    + ", and the file has "
                    + String(vertex_count)
                )
        # The face's corners in the order of its triangles, three each.
        var order: List[Int] = [0, 1, 2]
        if count > 3:
            var points = List[Vector3]()
            for corner in range(first, first + count):  # pragma: no branch
                var at = corners[corner] * 3
                points.append(
                    Vector3(positions[at], positions[at + 1], positions[at + 2])
                )
            var cut = cut_polygon(points)
            if cut.problem:
                raise Error("PLY face " + String(face) + ": " + cut.problem)
            order = cut.triangles.copy()
        if with_face_uv and uv_sizes[face] != 2 * count:
            raise Error(
                "PLY face "
                + String(face)
                + ": its `texcoord` must hold two numbers for each corner"
            )
        # A face has a triangle at least: `cut_polygon` gives none only
        # with a problem. The loop runs.
        for corner in order:  # pragma: no branch
            index.append(corners[first + corner])
            if with_face_uv:
                _append_run(corner_uvs, face_uvs, uv_first + 2 * corner, 2)
            if len(face_rgb) > 0:
                # The face's color, at each corner of each triangle.
                _append_run(corner_rgb, face_rgb, face * 3, 3)
        first += count
        if with_face_uv:
            uv_first += uv_sizes[face]

    var geometry = BufferGeometry()
    geometry.set_attribute(String(POSITION), BufferAttribute(positions^, 3))
    if with_normal:
        geometry.set_attribute(String(NORMAL), BufferAttribute(normals^, 3))
    if with_uv:
        geometry.set_attribute(String(UV), BufferAttribute(uvs^, 2))
    if with_color:
        geometry.set_attribute(
            String(COLOR), BufferAttribute(colors^, channels)
        )
    for attribute in range(len(custom_at)):
        # three.js sets no attribute for a buffer left empty.
        if len(custom_values[attribute]) > 0:
            geometry.set_attribute(
                options.custom_names[attribute],
                BufferAttribute(
                    custom_values[attribute].copy(),
                    len(custom_at[attribute]),
                ),
            )
    geometry.set_index(index^)
    if with_face_uv or len(corner_rgb) > 0:
        # three.js's `postProcess`: a face's own data needs a vertex for
        # each corner, so the geometry loses its index first.
        var flat = geometry.to_non_indexed()
        if with_face_uv:
            flat.set_attribute(String(UV), BufferAttribute(corner_uvs^, 2))
        if len(corner_rgb) > 0:
            flat.set_attribute(String(COLOR), BufferAttribute(corner_rgb^, 3))
        return flat^
    return geometry^


def read_ply(
    path: String, options: PlyOptions = PlyOptions()
) raises -> BufferGeometry:
    """Read a PLY file into a geometry.

    Args:
        path: The file to read.
        options: The renames and the custom attributes; see `parse_ply`.

    Returns:
        Its geometry; see `parse_ply`.

    Raises:
        Error: If the file cannot be read, or for anything `parse_ply`
            refuses.
    """
    return parse_ply(Path(path).read_bytes(), options)
