# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""OLE2 / CFBF container reader and DGN V8 vector element decoder.

Reads Compound File Binary Format (CFBF v3 512-byte and v4 4096-byte sectors)
streams including FAT chains, mini-FAT, and UTF-16LE directory entries, then
decodes DGN V8 model streams (raw or zlib-compressed) containing IEEE-754
`Float64` Line (3), LineString (4), Shape (6), Ellipse (15), and Arc (16)
elements.
"""

from extensions.drafting.dwg_stream import utf16_units_to_string
from extensions.drafting.ids import LayerId
from extensions.drafting.strokes import Stroke
from extensions.sdf.vector import v3
from render.inflate import zlib_inflate
from std.collections import Dict, List
from std.math import cos, isfinite, pi, sin
from std.memory import bitcast

comptime _FREE_SECT = 0xFFFFFFFF
comptime _END_OF_CHAIN = 0xFFFFFFFE
comptime _FAT_SECT = 0xFFFFFFFD
comptime _DIFAT_SECT = 0xFFFFFFFC


def _u16_le(bytes: List[UInt8], offset: Int) -> Int:
    return Int(bytes[offset]) | (Int(bytes[offset + 1]) << 8)


def _u32_le(bytes: List[UInt8], offset: Int) -> Int:
    return (
        Int(bytes[offset])
        | (Int(bytes[offset + 1]) << 8)
        | (Int(bytes[offset + 2]) << 16)
        | (Int(bytes[offset + 3]) << 24)
    )


def _f64_le(bytes: List[UInt8], offset: Int) -> Float64:
    var bits = UInt64(0)
    for i in range(8):
        bits |= UInt64(bytes[offset + i]) << UInt64(i * 8)
    return bitcast[DType.float64, 1](bits)


def _is_ole2(bytes: List[UInt8]) -> Bool:
    if len(bytes) < 512:
        return False
    return (
        bytes[0] == 0xD0
        and bytes[1] == 0xCF
        and bytes[2] == 0x11
        and bytes[3] == 0xE0
        and bytes[4] == 0xA1
        and bytes[5] == 0xB1
        and bytes[6] == 0x1A
        and bytes[7] == 0xE1
    )


def _sect_offset(sect: Int, sect_size: Int) -> Int:
    return (sect + 1) * sect_size


def _read_chain(
    bytes: List[UInt8],
    fat: List[Int],
    start: Int,
    sect_size: Int,
    size_limit: Int,
) raises -> List[UInt8]:
    """Read bytes following a CFBF FAT sector chain."""
    var out = List[UInt8]()
    var cur = start
    var seen = Dict[Int, Bool]()
    while cur != _END_OF_CHAIN:
        if cur >= len(fat) or cur in seen:
            raise Error("CFBF: invalid FAT chain")
        seen[cur] = True
        var off = _sect_offset(cur, sect_size)
        if off + sect_size > len(bytes):
            raise Error("CFBF: missing sector")
        var take = sect_size
        if size_limit >= 0 and len(out) + take > size_limit:
            take = size_limit - len(out)
        for i in range(take):  # pragma: no branch
            out.append(bytes[off + i])
        if size_limit >= 0 and len(out) >= size_limit:
            break
        cur = fat[cur]
    if size_limit >= 0 and len(out) != size_limit:
        raise Error("CFBF: truncated stream")
    return out^


def _read_mini_chain(
    mini_stream: List[UInt8],
    mini_fat: List[Int],
    start: Int,
    mini_size: Int,
    size_limit: Int,
) raises -> List[UInt8]:
    """Read bytes following a CFBF mini-FAT sector chain."""
    var out = List[UInt8]()
    var cur = start
    var seen = Dict[Int, Bool]()
    while cur != _END_OF_CHAIN:
        if cur >= len(mini_fat) or cur in seen:
            raise Error("CFBF: invalid mini-FAT chain")
        seen[cur] = True
        var off = cur * mini_size
        if off + mini_size > len(mini_stream):
            raise Error("CFBF: missing mini-sector")
        var take = mini_size
        if len(out) + take > size_limit:
            take = size_limit - len(out)
        for i in range(take):  # pragma: no branch
            out.append(mini_stream[off + i])
        if len(out) >= size_limit:
            break
        cur = mini_fat[cur]
    if len(out) != size_limit:
        raise Error("CFBF: truncated mini-stream")
    return out^


def _utf16le_name(
    bytes: List[UInt8], offset: Int, byte_len: Int
) raises -> String:
    """Decode a null-terminated UTF-16LE CFBF directory entry name."""
    if byte_len < 4 or byte_len > 64 or byte_len % 2 != 0:
        raise Error("CFBF: invalid directory name length")
    if _u16_le(bytes, offset + byte_len - 2) != 0:
        raise Error("CFBF: missing directory name terminator")
    var units = List[Int]()
    for i in range(byte_len // 2 - 1):  # pragma: no branch
        var code = _u16_le(bytes, offset + i * 2)
        if code == 0 or code == ord("/"):
            raise Error("CFBF: invalid directory name")
        units.append(code)
    return utf16_units_to_string(units)


def cfbf_read_streams(bytes: List[UInt8]) raises -> Dict[String, List[UInt8]]:
    """Read named streams from an OLE2 / CFBF compound file.

    Args:
        bytes: Complete OLE2 / CFBF file bytes.

    Returns:
        Raw bytes by storage path. A slash separates names. A root
        stream keeps its name without a leading slash.

    Raises:
        Error: If the file is not a valid OLE2 / CFBF container.
    """
    if not _is_ole2(bytes):
        raise Error("CFBF: input is not a valid OLE2 compound file")
    var sect_shift = _u16_le(bytes, 30)
    var mini_shift = _u16_le(bytes, 32)
    if sect_shift != 9 and sect_shift != 12:
        raise Error("CFBF: unsupported sector shift")
    if mini_shift != 6:
        raise Error("CFBF: unsupported mini-sector shift")
    var sect_size = 1 << sect_shift
    var mini_size = 1 << mini_shift
    var fat_count = _u32_le(bytes, 44)
    var dir_start = _u32_le(bytes, 48)
    var mini_cutoff = _u32_le(bytes, 56)
    var mini_fat_start = _u32_le(bytes, 60)
    var mini_fat_count = _u32_le(bytes, 64)
    var difat_start = _u32_le(bytes, 68)
    var difat_count = _u32_le(bytes, 72)
    var sector_count = len(bytes) // sect_size - 1
    if fat_count < 1 or fat_count + difat_count > sector_count:
        raise Error("CFBF: invalid allocation table sizes")

    var fat_sects = List[Int]()
    for i in range(109):
        var s = _u32_le(bytes, 76 + i * 4)
        if s < _DIFAT_SECT:
            fat_sects.append(s)
    var difat = difat_start
    var dsteps = 0
    var seen_difat = Dict[Int, Bool]()
    while difat < _DIFAT_SECT and dsteps < difat_count:
        if difat in seen_difat:
            raise Error("CFBF: repeated DIFAT sector")
        seen_difat[difat] = True
        var off = _sect_offset(difat, sect_size)
        if off + sect_size > len(bytes):
            raise Error("CFBF: missing DIFAT sector")
        var per_sect = sect_size // 4 - 1
        for i in range(per_sect):  # pragma: no branch
            var s = _u32_le(bytes, off + i * 4)
            if s < _DIFAT_SECT:
                fat_sects.append(s)
        difat = _u32_le(bytes, off + per_sect * 4)
        dsteps += 1
    if len(fat_sects) != fat_count or dsteps != difat_count:
        raise Error("CFBF: incomplete sector table")

    var fat = List[Int]()
    for i in range(len(fat_sects)):  # pragma: no branch
        var off = _sect_offset(fat_sects[i], sect_size)
        if off + sect_size > len(bytes):
            raise Error("CFBF: missing FAT sector")
        for j in range(sect_size // 4):  # pragma: no branch
            fat.append(_u32_le(bytes, off + j * 4))

    var dir_bytes = _read_chain(bytes, fat, dir_start, sect_size, -1)
    var entry_count = len(dir_bytes) // 128
    if dir_bytes[66] != 5:
        raise Error("CFBF: missing root storage")
    var mini_stream = List[UInt8]()
    var mini_fat = List[Int]()
    if mini_fat_count > 0 and mini_fat_start < _DIFAT_SECT:
        var mf_bytes = _read_chain(
            bytes, fat, mini_fat_start, sect_size, mini_fat_count * sect_size
        )
        for i in range(len(mf_bytes) // 4):  # pragma: no branch
            mini_fat.append(_u32_le(mf_bytes, i * 4))
    var root_start = _u32_le(dir_bytes, 116)
    var root_size = _u32_le(dir_bytes, 120)
    if root_start < _DIFAT_SECT and root_size > 0:
        mini_stream = _read_chain(bytes, fat, root_start, sect_size, root_size)

    # MS-CFB 2.6.1: siblings have the same parent. Only the child link
    # descends a storage. Separate models often use the same leaf "$1".
    var out = Dict[String, List[UInt8]]()
    var pending = List[Tuple[Int, String]]()
    pending.append((_u32_le(dir_bytes, 76), String("")))
    var visited = List[Bool](length=entry_count, fill=False)
    visited[0] = True
    while len(pending) > 0:
        var entry = pending.pop()
        var i = entry[0]
        if i == _FREE_SECT:
            continue
        if i >= entry_count or visited[i]:
            raise Error("CFBF: invalid directory link")
        visited[i] = True
        var base = i * 128
        var obj_type = Int(dir_bytes[base + 66])
        var name_len = _u16_le(dir_bytes, base + 64)
        var name = entry[1] + _utf16le_name(dir_bytes, base, name_len)
        pending.append((_u32_le(dir_bytes, base + 68), entry[1]))
        pending.append((_u32_le(dir_bytes, base + 72), entry[1]))
        if obj_type == 1:
            pending.append((_u32_le(dir_bytes, base + 76), name + "/"))
            continue
        if obj_type != 2 or name in out:
            raise Error("CFBF: invalid stream directory entry")
        var start_sect = _u32_le(dir_bytes, base + 116)
        var stream_size = _u32_le(dir_bytes, base + 120)
        if sect_shift == 12 and _u32_le(dir_bytes, base + 124) != 0:
            raise Error("CFBF: streams above four gigabytes are not supported")
        if stream_size == 0:
            out[name] = List[UInt8]()
        elif stream_size < mini_cutoff:
            out[name] = _read_mini_chain(
                mini_stream, mini_fat, start_sect, mini_size, stream_size
            )
        else:
            out[name] = _read_chain(
                bytes, fat, start_sect, sect_size, stream_size
            )
    return out^


def _maybe_inflate(data: List[UInt8]) -> List[UInt8]:
    """Inflate a zlib-wrapped DGN V8 element stream if its header matches."""
    if (
        len(data) >= 6
        and data[0] == 0x78
        and (
            data[1] == 0x01
            or data[1] == 0x5E
            or data[1] == 0x9C
            or data[1] == 0xDA
        )
    ):
        try:
            return zlib_inflate(data)
        except:
            return data.copy()
    return data.copy()


def _decode_v8_element_stream(
    raw: List[UInt8], curve_steps: Int, mut out: List[Stroke]
):
    """Decode DGN V8 little-endian Float64 element records from a stream."""
    var data = _maybe_inflate(raw)
    var n = len(data)
    var pos = 0
    while pos + 4 <= n:
        var elem_type = _u16_le(data, pos) & 0x7F
        var size = _u16_le(data, pos + 2)
        if size < 4 or pos + size > n:
            break
        var payload = pos + 4
        if elem_type == 3 and payload + 48 <= pos + size:
            var a = v3(
                _f64_le(data, payload),
                _f64_le(data, payload + 8),
                _f64_le(data, payload + 16),
            )
            var b = v3(
                _f64_le(data, payload + 24),
                _f64_le(data, payload + 32),
                _f64_le(data, payload + 40),
            )
            if (
                isfinite(a.x)
                and isfinite(a.y)
                and isfinite(b.x)
                and isfinite(b.y)
            ):
                out.append(Stroke(a, b, LayerId(0)))
        elif (elem_type == 4 or elem_type == 6) and payload + 4 <= pos + size:
            var count = _u32_le(data, payload)
            var pbase = payload + 4
            if count >= 2 and pbase + count * 24 <= pos + size:
                var first = v3(
                    _f64_le(data, pbase),
                    _f64_le(data, pbase + 8),
                    _f64_le(data, pbase + 16),
                )
                var prev = first
                for i in range(1, count):  # pragma: no branch
                    var off = pbase + i * 24
                    var cur = v3(
                        _f64_le(data, off),
                        _f64_le(data, off + 8),
                        _f64_le(data, off + 16),
                    )
                    out.append(Stroke(prev, cur, LayerId(0)))
                    prev = cur
                if elem_type == 6:
                    out.append(Stroke(prev, first, LayerId(0)))
        elif (
            elem_type == 15 or elem_type == 16
        ) and payload + 48 <= pos + size:
            var cx = _f64_le(data, payload)
            var cy = _f64_le(data, payload + 8)
            var rx = _f64_le(data, payload + 16)
            var ry = _f64_le(data, payload + 24)
            var sa = _f64_le(data, payload + 32)
            var sw = _f64_le(data, payload + 40)
            if elem_type == 15:
                sa = 0.0
                sw = 2.0 * pi
            if isfinite(cx) and isfinite(cy) and rx > 0.0 and ry > 0.0:
                var steps = max(4, curve_steps)
                var prev = v3(cx + rx * cos(sa), cy + ry * sin(sa), 0.0)
                for i in range(1, steps + 1):  # pragma: no branch
                    var t = sa + sw * (Float64(i) / Float64(steps))
                    var next = v3(cx + rx * cos(t), cy + ry * sin(t), 0.0)
                    out.append(Stroke(prev, next, LayerId(0)))
                    prev = next
        pos += size


def decode_dgn_v8_strokes(
    bytes: List[UInt8], curve_steps: Int = 24
) raises -> List[Stroke]:
    """Decode vector strokes from an OLE2/CFBF DGN V8 file.

    Args:
        bytes: Complete DGN V8 compound file bytes.
        curve_steps: Segments per circle or ellipse.

    Returns:
        Decoded vector strokes from model streams (`Dgn~Mf`, `Dgn^G`, `Dgn-H`).

    Raises:
        Error: If the file is not a valid CFBF container.
    """
    var streams = cfbf_read_streams(bytes)
    var out = List[Stroke]()
    for item in streams.items():
        var name = item.key
        if name == "Dgn~Mf" or "Dgn^G/" in name or name.startswith("Dgn-H"):
            _decode_v8_element_stream(item.value, curve_steps, out)
    return out^
