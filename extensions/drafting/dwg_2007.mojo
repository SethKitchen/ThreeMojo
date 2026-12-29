# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Read the R2007 header and sections of an AC1021 DWG file.

An AC1021 file keeps a 0x400-byte page at offset 0x80. The first 765
bytes of that page are Reed-Solomon coded in three interleaved blocks.
Each block holds 239 data bytes. The decoded bytes give a compressed
header. `dwg_r2007_header` returns the 0x110 decompressed bytes.

The header names the page map and the section map. Each of those is a
system page. A data section is one or more data pages. A page is
Reed-Solomon coded, and most pages are compressed.
`dwg_r2007_sections` returns the named sections.

The compression is the R2007 LZ77 variant of the Open Design
Specification. A literal run uses a shuffled byte order. A block of
two bytes swaps those bytes, and a larger block uses the same rule
on each of its parts.
"""


def _need(data: List[UInt8], at: Int, count: Int) raises:
    if at < 0 or count < 0 or at + count > len(data):
        raise Error("An AC1021 value is outside its data")


def dwg_r2007_payload(
    data: List[UInt8], factor: Int, data_bytes: Int
) raises -> List[UInt8]:
    """Return the data bytes of interleaved Reed-Solomon blocks.

    Args:
        data: The encoded bytes.
        factor: The number of interleaved blocks.
        data_bytes: The data bytes kept from each 255-byte block.

    Returns:
        The data bytes, block by block.

    Raises:
        Error: If the factor or the length is not valid.
    """
    if factor < 1 or data_bytes < 1 or data_bytes > 255:
        raise Error("An AC1021 Reed-Solomon block is not valid")
    if len(data) < factor * 255:
        raise Error("An AC1021 Reed-Solomon page is too short")
    var out = List[UInt8]()
    for part in range(factor):  # pragma: no branch
        for index in range(data_bytes):  # pragma: no branch
            out.append(data[index * factor + part])
    return out^


def _shuffle_table() -> List[Int]:
    """Return the source index of each shuffled literal byte."""
    return [
        0,
        1,
        0,
        2,
        1,
        0,
        0,
        1,
        2,
        3,
        4,
        0,
        1,
        2,
        3,
        5,
        1,
        2,
        3,
        4,
        0,
        6,
        5,
        1,
        2,
        3,
        4,
        0,
        0,
        1,
        2,
        3,
        4,
        5,
        6,
        7,
        8,
        0,
        1,
        2,
        3,
        4,
        5,
        6,
        7,
        9,
        1,
        2,
        3,
        4,
        5,
        6,
        7,
        8,
        0,
        10,
        9,
        1,
        2,
        3,
        4,
        5,
        6,
        7,
        8,
        0,
        8,
        9,
        10,
        11,
        0,
        1,
        2,
        3,
        4,
        5,
        6,
        7,
        12,
        8,
        9,
        10,
        11,
        0,
        1,
        2,
        3,
        4,
        5,
        6,
        7,
        13,
        9,
        10,
        11,
        12,
        1,
        2,
        3,
        4,
        5,
        6,
        7,
        8,
        0,
        14,
        13,
        9,
        10,
        11,
        12,
        1,
        2,
        3,
        4,
        5,
        6,
        7,
        8,
        0,
        8,
        9,
        10,
        11,
        12,
        13,
        14,
        15,
        0,
        1,
        2,
        3,
        4,
        5,
        6,
        7,
        9,
        10,
        11,
        12,
        13,
        14,
        15,
        16,
        8,
        0,
        1,
        2,
        3,
        4,
        5,
        6,
        7,
        17,
        9,
        10,
        11,
        12,
        13,
        14,
        15,
        16,
        1,
        2,
        3,
        4,
        5,
        6,
        7,
        8,
        0,
        18,
        17,
        16,
        8,
        9,
        10,
        11,
        12,
        13,
        14,
        15,
        0,
        1,
        2,
        3,
        4,
        5,
        6,
        7,
        16,
        17,
        18,
        19,
        8,
        9,
        10,
        11,
        12,
        13,
        14,
        15,
        0,
        1,
        2,
        3,
        4,
        5,
        6,
        7,
        20,
        16,
        17,
        18,
        19,
        8,
        9,
        10,
        11,
        12,
        13,
        14,
        15,
        0,
        1,
        2,
        3,
        4,
        5,
        6,
        7,
        21,
        20,
        16,
        17,
        18,
        19,
        8,
        9,
        10,
        11,
        12,
        13,
        14,
        15,
        0,
        1,
        2,
        3,
        4,
        5,
        6,
        7,
        22,
        21,
        20,
        16,
        17,
        18,
        19,
        8,
        9,
        10,
        11,
        12,
        13,
        14,
        15,
        0,
        1,
        2,
        3,
        4,
        5,
        6,
        7,
        16,
        17,
        18,
        19,
        20,
        21,
        22,
        23,
        8,
        9,
        10,
        11,
        12,
        13,
        14,
        15,
        0,
        1,
        2,
        3,
        4,
        5,
        6,
        7,
        17,
        18,
        19,
        20,
        21,
        22,
        23,
        24,
        16,
        8,
        9,
        10,
        11,
        12,
        13,
        14,
        15,
        0,
        1,
        2,
        3,
        4,
        5,
        6,
        7,
        25,
        17,
        18,
        19,
        20,
        21,
        22,
        23,
        24,
        16,
        8,
        9,
        10,
        11,
        12,
        13,
        14,
        15,
        0,
        1,
        2,
        3,
        4,
        5,
        6,
        7,
        26,
        25,
        17,
        18,
        19,
        20,
        21,
        22,
        23,
        24,
        16,
        8,
        9,
        10,
        11,
        12,
        13,
        14,
        15,
        0,
        1,
        2,
        3,
        4,
        5,
        6,
        7,
        24,
        25,
        26,
        27,
        16,
        17,
        18,
        19,
        20,
        21,
        22,
        23,
        8,
        9,
        10,
        11,
        12,
        13,
        14,
        15,
        0,
        1,
        2,
        3,
        4,
        5,
        6,
        7,
        28,
        24,
        25,
        26,
        27,
        16,
        17,
        18,
        19,
        20,
        21,
        22,
        23,
        8,
        9,
        10,
        11,
        12,
        13,
        14,
        15,
        0,
        1,
        2,
        3,
        4,
        5,
        6,
        7,
        29,
        28,
        24,
        25,
        26,
        27,
        16,
        17,
        18,
        19,
        20,
        21,
        22,
        23,
        8,
        9,
        10,
        11,
        12,
        13,
        14,
        15,
        0,
        1,
        2,
        3,
        4,
        5,
        6,
        7,
        30,
        26,
        27,
        28,
        29,
        18,
        19,
        20,
        21,
        22,
        23,
        24,
        25,
        10,
        11,
        12,
        13,
        14,
        15,
        16,
        17,
        2,
        3,
        4,
        5,
        6,
        7,
        8,
        9,
        1,
        0,
        24,
        25,
        26,
        27,
        28,
        29,
        30,
        31,
        16,
        17,
        18,
        19,
        20,
        21,
        22,
        23,
        8,
        9,
        10,
        11,
        12,
        13,
        14,
        15,
        0,
        1,
        2,
        3,
        4,
        5,
        6,
        7,
    ]


def _shuffle_index(table: List[Int], count: Int, at: Int) -> Int:
    """Return the source index of one shuffled literal byte."""
    return table[(count * (count - 1)) // 2 + at]


def _copy_literals(
    data: List[UInt8], mut at: Int, count: Int, end: Int, mut out: List[UInt8]
) raises:
    var left = count
    var table = _shuffle_table()
    while left > 0:
        var take = 32 if left >= 32 else left
        if at + take > end:
            raise Error("An AC1021 value is outside its data")
        _need(data, at, take)
        for index in range(take):  # pragma: no branch
            out.append(data[at + _shuffle_index(table, take, index)])
        at += take
        left -= take


def _literal_length(
    data: List[UInt8], mut at: Int, opcode: Int, end: Int
) raises -> Int:
    var length = opcode + 8
    if length != 0x17:
        return length
    if at >= end:
        raise Error("An AC1021 value is outside its data")
    _need(data, at, 1)
    var extra = Int(data[at])
    at += 1
    length += extra
    if extra == 0xFF:
        while True:
            _need(data, at, 2)
            if at + 2 > end:
                raise Error("An AC1021 value is outside its data")
            extra = Int(data[at]) | (Int(data[at + 1]) << 8)
            at += 2
            length += extra
            if extra != 0xFFFF:
                break
    return length


def dwg_r2007_decompress(
    data: List[UInt8], first: Int, size: Int, want: Int
) raises -> List[UInt8]:
    """Return the decompressed bytes of an R2007 stream.

    Args:
        data: The bytes that hold the stream.
        first: The offset of the stream.
        size: The number of compressed bytes.
        want: The number of bytes to produce.

    Returns:
        The decompressed bytes.

    Raises:
        Error: If the stream ends early, a copy is out of range, or the
            result is shorter than `want`.
    """
    var end = first + size
    _need(data, first, size)
    var at = first
    var out = List[UInt8]()
    _need(data, at, 1)
    var opcode = Int(data[at])
    at += 1
    var length: Int
    if opcode >> 4 == 2:
        if at + 3 > end:
            raise Error("An AC1021 value is outside its data")
        at += 2
        length = Int(data[at]) & 7
        at += 1
    else:
        length = _literal_length(data, at, opcode, end)
    if length == 0:
        if at >= end:
            raise Error("An AC1021 value is outside its data")
        opcode = Int(data[at])
        at += 1
        length = _literal_length(data, at, opcode, end)
    _copy_literals(data, at, length, end, out)
    var pending = -1
    while len(out) < want and (at < end or pending >= 0):
        var first_op: Int
        if pending >= 0:
            first_op = pending
            pending = -1
        else:
            first_op = Int(data[at])
            at += 1
        var hi = first_op >> 4
        var offset: Int
        if hi == 0:
            if at + 2 > end:
                raise Error("An AC1021 value is outside its data")
            _need(data, at, 2)
            var low = Int(data[at])
            at += 1
            opcode = Int(data[at])
            at += 1
            length = (first_op & 0xF) + 0x13 + ((opcode >> 3) & 0x10)
            offset = ((opcode & 0x78) << 5) + 1 + low
        elif hi == 1:
            if at + 2 > end:
                raise Error("An AC1021 value is outside its data")
            _need(data, at, 2)
            var low = Int(data[at])
            at += 1
            opcode = Int(data[at])
            at += 1
            length = (first_op & 0xF) + 3
            offset = ((opcode & 0xF8) << 5) + 1 + low
        elif hi == 2:
            if at + 2 > end:
                raise Error("An AC1021 value is outside its data")
            _need(data, at, 2)
            offset = Int(data[at]) | (Int(data[at + 1]) << 8)
            at += 2
            length = first_op & 7
            if first_op & 8 == 0:
                if at >= end:
                    raise Error("An AC1021 value is outside its data")
                opcode = Int(data[at])
                at += 1
                length += opcode & 0xF8
            else:
                offset += 1
                if at + 1 >= end:
                    raise Error("An AC1021 value is outside its data")
                length += Int(data[at]) << 3
                at += 1
                opcode = Int(data[at])
                at += 1
                length += ((opcode & 0xF8) << 8) + 0x100
        else:
            length = hi
            offset = first_op & 15
            if at >= end:
                raise Error("An AC1021 value is outside its data")
            opcode = Int(data[at])
            at += 1
            offset += ((opcode & 0xF8) << 1) + 1
        if offset < 1 or offset > len(out) or length < 1:
            raise Error("An AC1021 stream copies bytes that it does not have")
        for _ in range(length):  # pragma: no branch
            out.append(out[len(out) - offset])
        var lit = opcode & 7
        if lit == 0 and at < end:
            opcode = Int(data[at])
            at += 1
            if opcode >> 4 == 0:
                lit = _literal_length(data, at, opcode, end)
            else:
                pending = opcode & 15 if opcode >> 4 == 15 else opcode
        if lit > 0:
            _copy_literals(data, at, lit, end, out)
    if len(out) < want:
        raise Error("An AC1021 stream ends before its data")
    var kept = List[UInt8]()
    for index in range(want):  # pragma: no branch
        kept.append(out[index])
    return kept^


def _u32(data: List[UInt8], at: Int) -> Int:
    """Return the unsigned 32-bit integer at an offset."""
    return (
        Int(data[at])
        | (Int(data[at + 1]) << 8)
        | (Int(data[at + 2]) << 16)
        | (Int(data[at + 3]) << 24)
    )


def _u64(data: List[UInt8], at: Int) raises -> Int:
    """Return the unsigned 64-bit integer at an offset."""
    var high = _u32(data, at + 4)
    if high >= 0x40000000:
        raise Error("An AC1021 value is too large")
    return _u32(data, at) | (high << 32)


def _page_id(data: List[UInt8], at: Int) raises -> Int:
    """Return a page number. A negative number is a gap."""
    var low = _u32(data, at)
    var high = _u32(data, at + 4)
    if high == 0:
        return low
    if high == 0xFFFFFFFF and low >= 0x80000000:
        return low - 0x100000000
    raise Error("An AC1021 page number is not valid")


def _align8(size: Int) -> Int:
    """Return `size` rounded up to a multiple of 8."""
    return (size + 7) & ~7


def _decode_rs(
    data: List[UInt8], at: Int, stored: Int, data_bytes: Int, interleaved: Bool
) raises -> List[UInt8]:
    """Return the data bytes of one Reed-Solomon page."""
    var aligned = _align8(stored)
    var blocks = (aligned + data_bytes - 1) // data_bytes
    var encoded = blocks * 255
    _need(data, at, encoded)
    var raw = List[UInt8]()
    for index in range(encoded):  # pragma: no branch
        raw.append(data[at + index])
    var decoded: List[UInt8]
    if interleaved and blocks > 1:
        decoded = dwg_r2007_payload(raw, blocks, data_bytes)
    else:
        decoded = List[UInt8]()
        var take = aligned if aligned < len(raw) else len(raw)
        if not interleaved:
            for index in range(take):  # pragma: no branch
                decoded.append(raw[index])
        else:
            for index in range(  # pragma: no branch
                data_bytes if data_bytes < len(raw) else len(raw)
            ):
                decoded.append(raw[index])
    var out = List[UInt8]()
    _need(decoded, 0, stored)
    for index in range(stored):  # pragma: no branch
        out.append(decoded[index])
    return out^


def dwg_r2007_system(
    data: List[UInt8], at: Int, packed: Int, unpacked: Int, factor: Int
) raises -> List[UInt8]:
    """Return the bytes of an AC1021 system page.

    Args:
        data: The bytes of the file.
        at: The offset of the page.
        packed: The compressed size.
        unpacked: The decompressed size.
        factor: The number of copies of the page data.

    Returns:
        The decompressed bytes.

    Raises:
        Error: If the page is outside the file or cannot be read.
    """
    if packed < 1 or unpacked < 1 or factor < 1 or unpacked > 8 * 1024 * 1024:
        raise Error("An AC1021 system page has a size that is not valid")
    var stored = packed if packed < unpacked else unpacked
    var aligned = _align8(stored)
    var decoded = _decode_rs(data, at, aligned * factor, 239, True)
    var first = List[UInt8]()
    for index in range(stored):  # pragma: no branch
        first.append(decoded[index])
    if packed < unpacked:
        return dwg_r2007_decompress(first, 0, packed, unpacked)
    var out = List[UInt8]()
    _need(first, 0, unpacked)
    for index in range(unpacked):  # pragma: no branch
        out.append(first[index])
    return out^


def _data_page(
    data: List[UInt8],
    at: Int,
    packed: Int,
    unpacked: Int,
    encoding: Int,
) raises -> List[UInt8]:
    """Return the bytes of one AC1021 data page."""
    if unpacked < 1 or packed < 1 or unpacked > 8 * 1024 * 1024:
        raise Error("An AC1021 data page has a size that is not valid")
    var stored = packed if packed < unpacked else unpacked
    var decoded = _decode_rs(data, at, stored, 251, encoding == 4)
    if packed < unpacked:
        return dwg_r2007_decompress(decoded, 0, packed, unpacked)
    var out = List[UInt8]()
    for index in range(unpacked):  # pragma: no branch
        out.append(decoded[index])
    return out^


def _utf16_name(data: List[UInt8], at: Int, size: Int) raises -> String:
    """Return an ASCII name from UTF-16 bytes."""
    var bytes = List[UInt8]()
    var index = 0
    while index + 1 < size:
        if data[at + index] == 0 and data[at + index + 1] == 0:
            break
        if data[at + index + 1] != 0:
            raise Error("An AC1021 section name is not ASCII")
        bytes.append(data[at + index])
        index += 2
    return String(from_utf8_lossy=Span(bytes))


struct R2007Sections(Copyable, Movable):
    """The named sections of an AC1021 file."""

    var names: List[String]
    """The section names."""
    var bodies: List[List[UInt8]]
    """The bytes of each section, in the same order."""
    var unread: List[String]
    """The names of the sections that were not read."""
    var maintenance: Int
    """The maintenance version."""

    def __init__(out self, maintenance: Int):
        """Create an empty set of sections.

        Args:
            maintenance: The maintenance version.
        """
        self.names = List[String]()
        self.bodies = List[List[UInt8]]()
        self.unread = List[String]()
        self.maintenance = maintenance


def dwg_r2007_sections(data: List[UInt8]) raises -> R2007Sections:
    """Return the sections of an AC1021 file.

    Args:
        data: The bytes of the file.

    Returns:
        The sections. A section that cannot be put together is named in
        `unread`.

    Raises:
        Error: If the header, the page map or the section map cannot be
            read.
    """
    var header = dwg_r2007_header(data)
    var out = R2007Sections(Int(data[11]))
    var page_map = dwg_r2007_system(
        data,
        0x480 + _u64(header, 0x38),
        _u64(header, 0x50),
        _u64(header, 0x58),
        _u64(header, 0x18),
    )
    var ids = List[Int]()
    var places = List[Int]()
    var offset = 0
    var cursor = 0
    while cursor + 16 <= len(page_map):
        var size = _u64(page_map, cursor)
        var pid = _page_id(page_map, cursor + 8)
        cursor += 16
        var key = pid if pid > 0 else -pid
        ids.append(key)
        places.append(offset)
        offset += size
    var section_id = _u64(header, 0xC0)
    var section_at = -1
    for index in range(len(ids)):  # pragma: no branch
        if ids[index] == section_id:
            section_at = places[index]
    if section_at < 0:
        raise Error("The AC1021 file has no page for its section map")
    var section_map = dwg_r2007_system(
        data,
        0x480 + section_at,
        _u64(header, 0xB0),
        _u64(header, 0xC8),
        _u64(header, 0xD8),
    )
    var at = 0
    while at + 64 <= len(section_map):
        var size = _u64(section_map, at)
        var encrypted = _u64(section_map, at + 0x10)
        var name_size = _u64(section_map, at + 0x20)
        var encoding = _u64(section_map, at + 0x30)
        var pages = _u64(section_map, at + 0x38)
        at += 64
        if name_size > len(section_map) - at or pages > 100000:
            raise Error("The AC1021 section map ends inside a description")
        var name = _utf16_name(section_map, at, name_size)
        at += name_size
        if pages * 56 > len(section_map) - at:
            raise Error("The AC1021 section map ends inside a page list")
        var next = at + pages * 56
        if encrypted != 0 or size == 0 or size > 64 * 1024 * 1024:
            out.unread.append(name)
            at = next
            continue
        try:
            var body = List[UInt8]()
            for _ in range(pages):
                var page_offset = _u64(section_map, at)
                var page_id = _u64(section_map, at + 16)
                var unpacked = _u64(section_map, at + 24)
                var packed = _u64(section_map, at + 32)
                at += 56
                if page_offset > len(body):
                    while len(body) < page_offset:
                        body.append(0)
                var found = -1
                for index in range(len(ids)):  # pragma: no branch
                    if ids[index] == page_id:
                        found = places[index]
                if found < 0:
                    raise Error("An AC1021 section has a page that is missing")
                var part = _data_page(
                    data, 0x480 + found, packed, unpacked, encoding
                )
                for index in range(unpacked):  # pragma: no branch
                    if len(body) < size:
                        body.append(part[index])
            if len(body) < size:
                raise Error("The pages of an AC1021 section do not fill it")
            var kept = List[UInt8]()
            for index in range(size):  # pragma: no branch
                kept.append(body[index])
            out.names.append(name)
            out.bodies.append(kept^)
        except:
            out.unread.append(name)
        at = next
    return out^


def dwg_r2007_header(data: List[UInt8]) raises -> List[UInt8]:
    """Return the 0x110-byte file header of an AC1021 file.

    Args:
        data: The bytes of the file.

    Returns:
        The decompressed header.

    Raises:
        Error: If the file is too short or the header cannot be read.
    """
    if len(data) < 0x80 + 765:
        raise Error("An AC1021 file is too short for its header")
    var page = List[UInt8]()
    for index in range(765):
        page.append(data[0x80 + index])
    var decoded = dwg_r2007_payload(page, 3, 239)
    var packed = _u32(decoded, 0x18)
    if packed >= 0x80000000:
        var plain = 0x100000000 - packed
        var out = List[UInt8]()
        _need(decoded, 0x20, plain)
        for index in range(plain):  # pragma: no branch
            out.append(decoded[0x20 + index])
        if len(out) < 0x110:
            raise Error("An AC1021 header is too short")
        return out^
    return dwg_r2007_decompress(decoded, 0x20, packed, 0x110)
