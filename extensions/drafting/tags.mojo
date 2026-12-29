# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Read and write the tags of a DXF file.

A DXF text file is a list of tags. Each tag is two lines. The first line
is an integer group code. The second line is the value. The group code
tells what the value means. Code 0 starts a record, and its value names
the record.

`dxf_tags` keeps each value as text. `tag_number` and `tag_integer` read
a value where the caller knows its type. Blanks around a group code and
around a number are ignored. A blank line in the place of a group code is
skipped. A line ends at a line feed, and a carriage
return before it is dropped.

A binary DXF file starts with the standard 22-byte binary DXF sentinel,
followed by a carriage return, a line feed, a substitute byte and a null byte.
`binary_dxf_tags` reads the same tags from that form. A group code is two
bytes, low byte first, in files of Release 13 and later, and one byte in
earlier files. The reader treats the file as the earlier form only when
the first group is a one-byte zero and the next byte starts a name. The
group code tells the type of the value that follows.
A binary chunk becomes a hexadecimal string, as in a text file.
"""

from std.math import isfinite
from std.memory import bitcast

# The 22-byte start of a binary DXF file.
comptime BINARY_DXF_SENTINEL_LENGTH = 22
# Value kinds of a binary DXF group.
comptime _KIND_STRING = 0
comptime _KIND_DOUBLE = 1
comptime _KIND_INT16 = 2
comptime _KIND_INT32 = 3
comptime _KIND_INT64 = 4
comptime _KIND_BOOL = 5
comptime _KIND_CHUNK = 6


@fieldwise_init
struct DxfTag(Copyable, Movable):
    """One group code and its value."""

    var code: Int
    """The group code."""
    var value: String
    """The value, without its line end."""
    var line: Int
    """The line of the group code, from one."""


def _trim(bytes: Span[UInt8, _], start: Int, end: Int) -> String:
    """Return the text of a byte range without blanks at its two ends."""
    var first = start
    var last = end
    while first < last and (bytes[first] == 32 or bytes[first] == 9):
        first += 1
    while last > first and (
        bytes[last - 1] == 32 or bytes[last - 1] == 9 or bytes[last - 1] == 13
    ):
        last -= 1
    return String(from_utf8_lossy=bytes[first:last])


def _line_end(bytes: Span[UInt8, _], start: Int) -> Int:
    """Return the index of the line feed at or after `start`, or the end."""
    var end = start
    while end < len(bytes) and bytes[end] != 10:
        end += 1
    return end


def dxf_tags(text: String) raises -> List[DxfTag]:
    """Return the tags of DXF text.

    Args:
        text: The text of the file.

    Returns:
        The tags, in order.

    Raises:
        Error: If a group code is not an integer, or the last group code
            has no value.
    """
    var bytes = text.as_bytes()
    var n = len(bytes)
    var out = List[DxfTag]()
    var at = 0
    var line = 1
    while at < n:
        var code_end = _line_end(bytes, at)
        var code_text = _trim(bytes, at, code_end)
        if code_text.byte_length() == 0:
            at = code_end + 1
            line += 1
            continue
        if code_end >= n:
            raise Error(String("Line ", line, ": a group code has no value"))
        var code: Int
        try:
            code = atol(code_text)
        except:
            raise Error(
                String("Line ", line, ": '", code_text, "' is not a group code")
            )
        var value_start = code_end + 1
        var value_end = _line_end(bytes, value_start)
        var stop = value_end
        if stop > value_start and bytes[stop - 1] == 13:
            stop -= 1
        out.append(
            DxfTag(code, String(from_utf8_lossy=bytes[value_start:stop]), line)
        )
        at = value_end + 1
        line += 2
    return out^


def tag_number(tag: DxfTag) raises -> Float64:
    """Return the value of a tag as a finite number.

    Args:
        tag: The tag.

    Returns:
        The number.

    Raises:
        Error: If the value is not a finite number.
    """
    var bytes = tag.value.as_bytes()
    var text = _trim(bytes, 0, len(bytes))
    var value: Float64
    try:
        value = atof(text)
    except:
        raise Error(
            String("Line ", tag.line + 1, ": '", text, "' is not a number")
        )
    if not isfinite(value):
        raise Error(String("Line ", tag.line + 1, ": a number is not finite"))
    return value


def tag_integer(tag: DxfTag) raises -> Int:
    """Return the value of a tag as an integer.

    Args:
        tag: The tag.

    Returns:
        The integer.

    Raises:
        Error: If the value is not an integer.
    """
    var bytes = tag.value.as_bytes()
    var text = _trim(bytes, 0, len(bytes))
    try:
        return atol(text)
    except:
        raise Error(
            String("Line ", tag.line + 1, ": '", text, "' is not an integer")
        )


def put_tag(mut out: String, code: Int, value: String):
    """Append one tag to DXF text.

    Args:
        out: The text to append to.
        code: The group code.
        value: The value.
    """
    out += String(code, "\n", value, "\n")


def put_number(mut out: String, code: Int, value: Float64):
    """Append one tag with a number to DXF text.

    Args:
        out: The text to append to.
        code: The group code.
        value: The number.
    """
    put_tag(out, code, String(value))


def is_binary_dxf(data: List[UInt8]) -> Bool:
    """Return whether bytes start with the binary DXF sentinel.

    Args:
        data: The bytes of a file.

    Returns:
        True when the first 22 bytes are the binary DXF sentinel.
    """
    if len(data) < BINARY_DXF_SENTINEL_LENGTH:
        return False
    var mark = String("AutoCAD Binary DXF\r\n")
    var bytes = mark.as_bytes()
    for index in range(20):
        if data[index] != bytes[index]:
            return False
    return data[20] == 26 and data[21] == 0


def _need(data: List[UInt8], at: Int, count: Int) raises:
    """Refuse a read that runs past the end of the bytes."""
    if count > len(data) - at:
        raise Error(String("Byte ", at, ": a binary DXF value ends early"))


def _u16(data: List[UInt8], at: Int) raises -> Int:
    """Return the unsigned 16-bit integer at an offset, low byte first."""
    _need(data, at, 2)
    return Int(data[at]) | (Int(data[at + 1]) << 8)


def _i16(data: List[UInt8], at: Int) raises -> Int:
    """Return the signed 16-bit integer at an offset, low byte first."""
    var value = _u16(data, at)
    return value - 65536 if value >= 32768 else value


def _i32(data: List[UInt8], at: Int) raises -> Int:
    """Return the signed 32-bit integer at an offset, low byte first."""
    _need(data, at, 4)
    var value = (
        Int(data[at])
        | (Int(data[at + 1]) << 8)
        | (Int(data[at + 2]) << 16)
        | (Int(data[at + 3]) << 24)
    )
    return value - 4294967296 if value >= 2147483648 else value


def _u64(data: List[UInt8], at: Int) raises -> UInt64:
    """Return the unsigned 64-bit integer at an offset, low byte first."""
    _need(data, at, 8)
    var value = UInt64(0)
    for index in range(8):
        value |= UInt64(data[at + index]) << UInt64(8 * index)
    return value


def _i64(data: List[UInt8], at: Int) raises -> Int:
    """Return the signed 64-bit integer at an offset, low byte first."""
    return Int(bitcast[DType.int64](_u64(data, at)))


def _f64(data: List[UInt8], at: Int) raises -> Float64:
    """Return the IEEE double at an offset, low byte first."""
    var value = bitcast[DType.float64](_u64(data, at))
    if not isfinite(value):
        raise Error(String("Byte ", at, ": a number is not finite"))
    return value


def _kind(code: Int) -> Int:
    """Return the binary value kind of a group code, or minus one."""
    if code <= 9 or code == 100 or code == 102 or code == 105:
        return _KIND_STRING
    if code == 999 or (code >= 300 and code <= 309):
        return _KIND_STRING
    if code >= 320 and code <= 369:
        return _KIND_STRING
    if code >= 390 and code <= 399:
        return _KIND_STRING
    if code >= 410 and code <= 419:
        return _KIND_STRING
    if code >= 430 and code <= 439:
        return _KIND_STRING
    if code >= 470 and code <= 481:
        return _KIND_STRING
    if code >= 1000 and code <= 1009 and code != 1004:
        return _KIND_STRING
    if code <= 59 or (code >= 110 and code <= 149):
        return _KIND_DOUBLE
    if code >= 210 and code <= 239:
        return _KIND_DOUBLE
    if code >= 460 and code <= 469:
        return _KIND_DOUBLE
    if code >= 1010 and code <= 1059:
        return _KIND_DOUBLE
    if code <= 79 or (code >= 170 and code <= 179):
        return _KIND_INT16
    if (code >= 270 and code <= 289) or (code >= 370 and code <= 389):
        return _KIND_INT16
    if (code >= 400 and code <= 409) or (code >= 1060 and code <= 1070):
        return _KIND_INT16
    if (code >= 90 and code <= 99) or (code >= 420 and code <= 429):
        return _KIND_INT32
    if (code >= 440 and code <= 459) or code == 1071:
        return _KIND_INT32
    if code >= 160 and code <= 169:
        return _KIND_INT64
    if code >= 290 and code <= 299:
        return _KIND_BOOL
    if (code >= 310 and code <= 319) or code == 1004:
        return _KIND_CHUNK
    return -1


def _chunk_text(data: List[UInt8], mut at: Int) raises -> String:
    """Return a binary chunk as a hexadecimal string, and advance `at`."""
    _need(data, at, 1)
    var count = Int(data[at])
    at += 1
    _need(data, at, count)
    comptime digits = "0123456789ABCDEF"
    var out = String("")
    for index in range(count):
        var byte = data[at + index]
        out += digits[byte=Int(byte >> 4)]
        out += digits[byte=Int(byte & 15)]
    at += count
    return out^


def _c_string(data: List[UInt8], mut at: Int) raises -> String:
    """Return a null-terminated string, and advance `at` past the null."""
    var start = at
    while at < len(data) and data[at] != 0:
        at += 1
    if at >= len(data):
        raise Error(String("Byte ", start, ": a binary DXF string has no end"))
    var out = String(from_utf8_lossy=Span(data)[start:at])
    at += 1
    return out^


def binary_dxf_tags(data: List[UInt8]) raises -> List[DxfTag]:
    """Return the tags of a binary DXF file.

    Args:
        data: The bytes of the file.

    Returns:
        The tags, in order. Each tag keeps its value as text.

    Raises:
        Error: If the sentinel is missing, a value ends early, a group
            code has no published binary type, a string has no end, or a
            number is not finite.
    """
    if not is_binary_dxf(data):
        raise Error("A binary DXF file needs its sentinel")
    var at = BINARY_DXF_SENTINEL_LENGTH
    if at >= len(data):
        raise Error("A binary DXF file has no tags")
    # Release 13 and later write a two-byte group code. Code 0 is then
    # two zero bytes. An earlier file writes one zero byte, then the text.
    var narrow = at + 1 < len(data) and data[at] == 0 and data[at + 1] != 0
    var wide = not narrow
    var out = List[DxfTag]()
    while at < len(data):
        var start = at
        var code: Int
        if wide:
            code = _u16(data, at)
            at += 2
        else:
            _need(data, at, 1)
            code = Int(data[at])
            at += 1
            if code == 255:
                code = _u16(data, at)
                at += 2
        var kind = _kind(code)
        if kind < 0:
            raise Error(
                String("Byte ", start, ": group ", code, " has no binary type")
            )
        var value: String
        if kind == _KIND_STRING:
            value = _c_string(data, at)
        elif kind == _KIND_DOUBLE:
            value = String(_f64(data, at))
            at += 8
        elif kind == _KIND_INT16:
            value = String(_i16(data, at))
            at += 2
        elif kind == _KIND_INT32:
            value = String(_i32(data, at))
            at += 4
        elif kind == _KIND_INT64:
            value = String(_i64(data, at))
            at += 8
        elif kind == _KIND_BOOL:
            _need(data, at, 1)
            value = String(Int(data[at]))
            at += 1
        else:
            value = _chunk_text(data, at)
        out.append(DxfTag(code, value^, start))
    return out^
