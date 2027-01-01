# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Legacy DWF / W2D (Whip 2D) vector stream decoder.

Handles both classic `(DWF V00.xx)` streams (ASCII and binary Whip/W2D
opcodes) and DWF V6 `(DWF V06.xx)` ZIP containers wrapping `.w2d` streams.
"""

from extensions.drafting.ids import LayerId
from extensions.drafting.strokes import Stroke
from extensions.sdf.vector import v3
from loaders.zip import unzip
from std.collections import List
from std.math import cos, pi, sin


def _i16_le(bytes: List[UInt8], offset: Int) -> Int:
    var v = Int(bytes[offset]) | (Int(bytes[offset + 1]) << 8)
    if v & 0x8000 != 0:
        return v - 0x10000
    return v


def _i32_le(bytes: List[UInt8], offset: Int) -> Int:
    var v = (
        Int(bytes[offset])
        | (Int(bytes[offset + 1]) << 8)
        | (Int(bytes[offset + 2]) << 16)
        | (Int(bytes[offset + 3]) << 24)
    )
    if v & 0x80000000 != 0:
        return v - 0x100000000
    return v


def _u8(bytes: List[UInt8], offset: Int) -> Int:
    return Int(bytes[offset])


def _is_space(ch: Int) -> Bool:
    return ch == 32 or ch == 9 or ch == 10 or ch == 13


def _read_ascii_int(bytes: List[UInt8], mut pos: Int, mut ok: Bool) -> Int:
    ok = False
    var n = len(bytes)
    while pos < n and (
        _is_space(Int(bytes[pos])) or bytes[pos] == UInt8(ord(","))
    ):
        pos += 1
    if pos >= n:
        return 0
    var sign = 1
    if bytes[pos] == UInt8(ord("-")):
        sign = -1
        pos += 1
    elif bytes[pos] == UInt8(ord("+")):
        pos += 1
    var digits = False
    var value = 0
    while (
        pos < n
        and bytes[pos] >= UInt8(ord("0"))
        and bytes[pos] <= UInt8(ord("9"))
    ):
        value = value * 10 + (Int(bytes[pos]) - ord("0"))
        digits = True
        pos += 1
    if not digits:
        return 0
    ok = True
    return sign * value


def _skip_paren(bytes: List[UInt8], mut pos: Int):
    """Skip a balanced parenthesized Whip/W2D metadata block `(...)`."""
    var depth = 0
    var n = len(bytes)
    while pos < n:
        var ch = Int(bytes[pos])
        pos += 1
        if ch == ord("\\") and pos < n:
            pos += 1
            continue
        if ch == ord("("):
            depth += 1
        elif ch == ord(")"):
            depth -= 1
            if depth <= 0:
                return


def _append_ellipse(
    cx: Float64,
    cy: Float64,
    rx: Float64,
    ry: Float64,
    start_ang: Float64,
    end_ang: Float64,
    steps: Int,
    mut out: List[Stroke],
):
    var count = max(4, steps)
    var prev = v3(cx + rx * cos(start_ang), cy + ry * sin(start_ang), 0.0)
    for i in range(1, count + 1):  # pragma: no branch
        var t = start_ang + (end_ang - start_ang) * (
            Float64(i) / Float64(count)
        )
        var next = v3(cx + rx * cos(t), cy + ry * sin(t), 0.0)
        out.append(Stroke(prev, next, LayerId(0)))
        prev = next


def _decode_w2d_stream(
    bytes: List[UInt8],
    curve_steps: Int,
    mut out: List[Stroke],
):
    """Decode ASCII and binary Whip/W2D opcodes from a single W2D stream."""
    var n = len(bytes)
    var pos = 0
    var cur_x = 0
    var cur_y = 0
    while pos < n:
        var op = _u8(bytes, pos)
        if _is_space(op):
            pos += 1
            continue
        if op == ord("("):
            _skip_paren(bytes, pos)
            continue
        # Binary 32-bit absolute Line: 0x0C? No, 0x0C = polygon(32); 0x4C = ASCII 'L', 0x6C = binary rel16 line.
        if op == ord("L"):
            pos += 1
            var ok0 = False
            var ok1 = False
            var ok2 = False
            var ok3 = False
            var x0 = _read_ascii_int(bytes, pos, ok0)
            var y0 = _read_ascii_int(bytes, pos, ok1)
            var x1 = _read_ascii_int(bytes, pos, ok2)
            var y1 = _read_ascii_int(bytes, pos, ok3)
            if ok0 and ok1 and ok2 and ok3:
                out.append(
                    Stroke(
                        v3(Float64(x0), Float64(y0), 0.0),
                        v3(Float64(x1), Float64(y1), 0.0),
                        LayerId(0),
                    )
                )
                cur_x = x1
                cur_y = y1
            continue
        if op == ord("R"):
            pos += 1
            var ok0 = False
            var ok1 = False
            var ok2 = False
            var ok3 = False
            var x0 = _read_ascii_int(bytes, pos, ok0)
            var y0 = _read_ascii_int(bytes, pos, ok1)
            var x1 = _read_ascii_int(bytes, pos, ok2)
            var y1 = _read_ascii_int(bytes, pos, ok3)
            if ok0 and ok1 and ok2 and ok3:
                var p0 = v3(Float64(x0), Float64(y0), 0.0)
                var p1 = v3(Float64(x1), Float64(y0), 0.0)
                var p2 = v3(Float64(x1), Float64(y1), 0.0)
                var p3 = v3(Float64(x0), Float64(y1), 0.0)
                out.append(Stroke(p0, p1, LayerId(0)))
                out.append(Stroke(p1, p2, LayerId(0)))
                out.append(Stroke(p2, p3, LayerId(0)))
                out.append(Stroke(p3, p0, LayerId(0)))
            continue
        if op == ord("P") or op == ord("G"):
            var closed = op == ord("G")
            pos += 1
            if op == ord("P") and pos < n and bytes[pos] == UInt8(ord("G")):
                closed = True
                pos += 1
            var okc = False
            var count = _read_ascii_int(bytes, pos, okc)
            if okc and count >= 2 and count < 100000:
                var first_x = 0
                var first_y = 0
                var prev_x = 0
                var prev_y = 0
                var valid = 0
                for i in range(count):  # pragma: no branch
                    var okx = False
                    var oky = False
                    var px = _read_ascii_int(bytes, pos, okx)
                    var py = _read_ascii_int(bytes, pos, oky)
                    if not (okx and oky):
                        break
                    if i == 0:
                        first_x = px
                        first_y = py
                    else:
                        out.append(
                            Stroke(
                                v3(Float64(prev_x), Float64(prev_y), 0.0),
                                v3(Float64(px), Float64(py), 0.0),
                                LayerId(0),
                            )
                        )
                    prev_x = px
                    prev_y = py
                    valid += 1
                if closed and valid >= 2:
                    out.append(
                        Stroke(
                            v3(Float64(prev_x), Float64(prev_y), 0.0),
                            v3(Float64(first_x), Float64(first_y), 0.0),
                            LayerId(0),
                        )
                    )
                    cur_x = first_x
                    cur_y = first_y
                elif valid > 0:
                    cur_x = prev_x
                    cur_y = prev_y
            continue
        if op == ord("C"):
            pos += 1
            var ok0 = False
            var ok1 = False
            var ok2 = False
            var cx = _read_ascii_int(bytes, pos, ok0)
            var cy = _read_ascii_int(bytes, pos, ok1)
            var r = _read_ascii_int(bytes, pos, ok2)
            if ok0 and ok1 and ok2 and r > 0:
                _append_ellipse(
                    Float64(cx),
                    Float64(cy),
                    Float64(r),
                    Float64(r),
                    0.0,
                    2.0 * pi,
                    curve_steps,
                    out,
                )
            continue
        if op == ord("E"):
            pos += 1
            var ok0 = False
            var ok1 = False
            var ok2 = False
            var ok3 = False
            var cx = _read_ascii_int(bytes, pos, ok0)
            var cy = _read_ascii_int(bytes, pos, ok1)
            var rx = _read_ascii_int(bytes, pos, ok2)
            var ry = _read_ascii_int(bytes, pos, ok3)
            var ok4 = False
            var ok5 = False
            var sa = _read_ascii_int(bytes, pos, ok4)
            var ea = _read_ascii_int(bytes, pos, ok5)
            if ok0 and ok1 and ok2 and ok3 and rx > 0 and ry > 0:
                var start = (Float64(sa) / 65536.0) * 2.0 * pi if ok4 else 0.0
                var stop = (
                    (Float64(ea) / 65536.0) * 2.0 * pi if ok5 else 2.0 * pi
                )
                _append_ellipse(
                    Float64(cx),
                    Float64(cy),
                    Float64(rx),
                    Float64(ry),
                    start,
                    stop,
                    curve_steps,
                    out,
                )
            continue
        # Binary Whip/W2D opcodes:
        if op == 0x06 and pos + 9 <= n:
            # Set 32-bit absolute origin
            cur_x = _i32_le(bytes, pos + 1)
            cur_y = _i32_le(bytes, pos + 5)
            pos += 9
            continue
        if op == 0x6C and pos + 9 <= n:
            # Binary 16-bit relative line: dx0, dy0, dx1, dy1
            var x0 = cur_x + _i16_le(bytes, pos + 1)
            var y0 = cur_y + _i16_le(bytes, pos + 3)
            var x1 = x0 + _i16_le(bytes, pos + 5)
            var y1 = y0 + _i16_le(bytes, pos + 7)
            out.append(
                Stroke(
                    v3(Float64(x0), Float64(y0), 0.0),
                    v3(Float64(x1), Float64(y1), 0.0),
                    LayerId(0),
                )
            )
            cur_x = x1
            cur_y = y1
            pos += 9
            continue
        if (op == 0x10 or op == 0x14 or op == 0x0C) and pos + 2 <= n:
            # Binary 32-bit absolute polyline / polygon (count byte + N*(i32,i32))
            var closed = op == 0x14 or op == 0x0C
            var count = _u8(bytes, pos + 1)
            pos += 2
            if count >= 2 and pos + count * 8 <= n:
                var first_x = _i32_le(bytes, pos)
                var first_y = _i32_le(bytes, pos + 4)
                var prev_x = first_x
                var prev_y = first_y
                for i in range(1, count):  # pragma: no branch
                    var px = _i32_le(bytes, pos + i * 8)
                    var py = _i32_le(bytes, pos + i * 8 + 4)
                    out.append(
                        Stroke(
                            v3(Float64(prev_x), Float64(prev_y), 0.0),
                            v3(Float64(px), Float64(py), 0.0),
                            LayerId(0),
                        )
                    )
                    prev_x = px
                    prev_y = py
                if closed:
                    out.append(
                        Stroke(
                            v3(Float64(prev_x), Float64(prev_y), 0.0),
                            v3(Float64(first_x), Float64(first_y), 0.0),
                            LayerId(0),
                        )
                    )
                cur_x = prev_x
                cur_y = prev_y
                pos += count * 8
            continue
        if (op == 0x12 or op == 0x16 or op == 0x70) and pos + 2 <= n:
            # Binary 16-bit relative polyline / polygon (count byte + N*(i16,i16))
            var closed = op == 0x16
            var count = _u8(bytes, pos + 1)
            pos += 2
            if count >= 2 and pos + count * 4 <= n:
                var first_x = cur_x + _i16_le(bytes, pos)
                var first_y = cur_y + _i16_le(bytes, pos + 2)
                var prev_x = first_x
                var prev_y = first_y
                for i in range(1, count):  # pragma: no branch
                    var px = prev_x + _i16_le(bytes, pos + i * 4)
                    var py = prev_y + _i16_le(bytes, pos + i * 4 + 2)
                    out.append(
                        Stroke(
                            v3(Float64(prev_x), Float64(prev_y), 0.0),
                            v3(Float64(px), Float64(py), 0.0),
                            LayerId(0),
                        )
                    )
                    prev_x = px
                    prev_y = py
                if closed:
                    out.append(
                        Stroke(
                            v3(Float64(prev_x), Float64(prev_y), 0.0),
                            v3(Float64(first_x), Float64(first_y), 0.0),
                            LayerId(0),
                        )
                    )
                cur_x = prev_x
                cur_y = prev_y
                pos += count * 4
            continue
        if op == 0x05 and pos + 13 <= n:
            # Binary 32-bit circle: cx, cy, r
            var cx = _i32_le(bytes, pos + 1)
            var cy = _i32_le(bytes, pos + 5)
            var r = _i32_le(bytes, pos + 9)
            if r > 0:
                _append_ellipse(
                    Float64(cx),
                    Float64(cy),
                    Float64(r),
                    Float64(r),
                    0.0,
                    2.0 * pi,
                    curve_steps,
                    out,
                )
            pos += 13
            continue
        pos += 1


def _find_zip_start(bytes: List[UInt8]) -> Int:
    """Find a `PK\\x03\\x04` signature inside a DWF V6 wrapper header."""
    var limit = min(len(bytes) - 4, 64)
    for i in range(max(0, limit + 1)):
        if (
            bytes[i] == 0x50
            and bytes[i + 1] == 0x4B
            and bytes[i + 2] == 0x03
            and bytes[i + 3] == 0x04
        ):
            return i
    return -1


def _ends_with_lower(text: String, suffix: String) -> Bool:
    var lower = text.lower()
    if lower.byte_length() < suffix.byte_length():
        return False
    var b = lower.as_bytes()
    return String(from_utf8_lossy=b[len(b) - suffix.byte_length() :]) == suffix


def sheet_index(names: List[String], page: String) raises -> Int:
    """Select a sheet by number before trying a name.

    Args:
        names: The geometry entries in archive order.
        page: A one-based number or a part of a sheet name.

    Returns:
        The index in `names`. An empty selector means the first sheet.

    Raises:
        Error: If the selected sheet does not exist.
    """
    if len(names) == 0:
        raise Error("The underlay has no sheets")
    if page == "":
        return 0
    var raw = page.as_bytes()
    var number = 0
    for i in range(len(raw)):  # pragma: no branch
        var ch = Int(raw[i])
        if ch < ord("0") or ch > ord("9"):
            var wanted = page.lower()
            for j in range(len(names)):  # pragma: no branch
                if wanted in names[j].lower():
                    return j
            raise Error("Unknown underlay sheet: " + page)
        if number <= len(names):
            number = number * 10 + ch - ord("0")
    if number < 1 or number > len(names):
        raise Error("Underlay sheet number out of range")
    return number - 1


def decode_w2d_strokes(
    bytes: List[UInt8],
    page: String = "1",
    curve_steps: Int = 24,
) raises -> List[Stroke]:
    """Decode vector strokes from a legacy DWF/W2D stream or DWF V6 ZIP package.

    Args:
        bytes: Raw DWF or W2D bytes.
        page: 1-based sheet index or substring matching a `.w2d` entry name.
        curve_steps: Segments per circle or ellipse.

    Returns:
        Decoded vector strokes in W2D coordinates.

    Raises:
        Error: If a DWF V6 container is invalid or holds no `.w2d` stream.
    """
    var out = List[Stroke]()
    var zip_at = _find_zip_start(bytes)
    if zip_at >= 0:
        var sliced = List[UInt8](capacity=len(bytes) - zip_at)
        for i in range(zip_at, len(bytes)):  # pragma: no branch
            sliced.append(bytes[i])
        var entries = unzip(sliced)
        var w2ds = List[Int]()
        for i in range(len(entries)):  # pragma: no branch
            if _ends_with_lower(entries[i].name, ".w2d"):
                w2ds.append(i)
        if len(w2ds) == 0:
            raise Error("DWF V6 archive contains no .w2d geometry streams")
        var names = List[String]()
        for i in range(len(w2ds)):  # pragma: no branch
            names.append(entries[w2ds[i]].name)
        var chosen = w2ds[sheet_index(names, page)]
        _decode_w2d_stream(entries[chosen].data, curve_steps, out)
        return out^
    _decode_w2d_stream(bytes, curve_steps, out)
    return out^
