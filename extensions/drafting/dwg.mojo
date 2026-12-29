# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Read the sections of a DWG file.

A DWG file of version `AC1012`, `AC1014`, `AC1015`, `AC1018`, `AC1021`,
`AC1024`, `AC1027` or `AC1032` keeps its data in named sections, such as
the header, the classes, the handles and the objects. An `AC1012`,
`AC1014` or `AC1015` file names those sections with a table of places. A later file cuts each section into
pages, and most pages are compressed. `parse_dwg_sections` puts the
pages of each section back together and returns the bytes. An `AC1021`
file uses the R2007 pages of `dwg_2007`.

The file starts with its version. A block of 108 bytes at offset 128 is
mixed with a fixed stream of bytes, and `dwg_file_header` takes the
stream off. That block gives the place of the page map. The page map
gives the place and the size of each page. One page holds the section
map, which names each section and lists its pages. A data page starts
with 32 bytes that are mixed with a mask made from the page's place.

`dwg_decompress` reads the compression of the pages. A stream holds
literal runs and copies of bytes that are already written.

This module reads the container only. It does not read the objects in
the sections. An encrypted section is not read.
"""

from extensions.drafting.dwg_2007 import dwg_r2007_sections
from extensions.drafting.ids import (
    DWG_AC1012,
    DWG_AC1014,
    DWG_AC1015,
    DWG_AC1018,
    DWG_AC1021,
    DWG_AC1024,
    DWG_AC1027,
    DWG_AC1032,
    DwgVersion,
)
from std.pathlib import Path

# The most bytes that one section or one system page can hold.
comptime SECTION_LIMIT = 64 * 1024 * 1024
# The number at the start of the page map.
comptime PAGE_MAP_TYPE = 0x41630E3B
# The number at the start of the section map.
comptime SECTION_MAP_TYPE = 0x4163003B
# The number at the start of a data page, under its mask.
comptime DATA_PAGE_TYPE = 0x4163043B
# The number that a data page's place is mixed with to make its mask.
comptime DATA_PAGE_MASK = 0x4164536B


def dwg_u32(data: List[UInt8], at: Int) raises -> Int:
    """Return the unsigned 32-bit integer at an offset, low byte first.

    Args:
        data: The bytes.
        at: The offset of the low byte.

    Returns:
        The integer.

    Raises:
        Error: If the four bytes are not all inside the data.
    """
    if at < 0 or at + 4 > len(data):
        raise Error("A DWG value is outside its data")
    return (
        Int(data[at])
        | (Int(data[at + 1]) << 8)
        | (Int(data[at + 2]) << 16)
        | (Int(data[at + 3]) << 24)
    )


def dwg_u64(data: List[UInt8], at: Int) raises -> Int:
    """Return the unsigned 64-bit integer at an offset, low byte first.

    Args:
        data: The bytes.
        at: The offset of the low byte.

    Returns:
        The integer.

    Raises:
        Error: If the eight bytes are not all inside the data, or the
            value does not fit in 62 bits.
    """
    var low = dwg_u32(data, at)
    var high = dwg_u32(data, at + 4)
    if high >= 0x40000000:
        raise Error("A DWG value is too large")
    return low | (high << 32)


def dwg_file_header(data: List[UInt8]) raises -> List[UInt8]:
    """Return the 108 bytes of the file header, without their mask.

    The mask is a stream of bytes from a fixed start. Each step
    multiplies a 32-bit seed by 0x343FD and adds 0x269EC3. The third
    byte of the seed is the next byte of the stream.

    Args:
        data: The bytes of the file.

    Returns:
        The header. It starts with `AcFssFcAJMB`.

    Raises:
        Error: If the file is shorter than 256 bytes, or the header does
            not start with its name.
    """
    if len(data) < 0x100:
        raise Error("A DWG file needs at least 256 bytes")
    var out = List[UInt8](capacity=0x6C)
    var seed = 1
    for index in range(0x6C):  # pragma: no branch
        seed = (seed * 0x343FD + 0x269EC3) & 0xFFFFFFFF
        out.append(data[0x80 + index] ^ UInt8((seed >> 16) & 0xFF))
    var name = String("AcFssFcAJMB").as_bytes()
    for index in range(len(name)):  # pragma: no branch
        if out[index] != name[index]:
            raise Error("The DWG file header does not have its name")
    return out^


def _count(
    data: List[UInt8], mut pos: Int, end: Int, start: Int, base: Int
) -> Int:
    """Return a run length. A start of zero reads more bytes of the count."""
    var count = start
    if count == 0:
        var last = 0
        while pos < end:
            last = Int(data[pos])
            pos += 1
            if last != 0:
                break
            count += 0xFF
        count += last + base
    return count


def _enough(var out: List[UInt8], minimum: Int) raises -> List[UInt8]:
    """Return the bytes when they reach a minimum count."""
    if len(out) < minimum:
        raise Error("A DWG page ends before its data")
    return out^


def dwg_decompress(
    data: List[UInt8], first: Int, size: Int, capacity: Int, minimum: Int
) raises -> List[UInt8]:
    """Return the bytes of a compressed page.

    The stream starts with a literal run. Then each code copies bytes
    that are already written, from a distance back, and can add a
    literal run after them. The code 0x11 ends the stream.

    Args:
        data: The bytes that hold the stream.
        first: The offset of the stream.
        size: The number of bytes in the stream.
        capacity: The most bytes to write.
        minimum: The fewest bytes that the caller needs.

    Returns:
        The bytes. From `minimum` to `capacity` of them.

    Raises:
        Error: If the stream is empty or outside the data, a copy starts
            before the first byte or runs past the capacity, a literal
            run has no bytes left, or the stream ends before `minimum`.
    """
    var end = first + size
    if size <= 0 or first < 0 or end > len(data):
        raise Error("A DWG page has no compressed data")
    var out = List[UInt8](capacity=capacity)
    var pos = first
    var opcode = Int(data[pos])
    pos += 1
    if opcode & 0xF0 == 0:
        var run = _count(data, pos, end, opcode & 0xF, 0xF) + 3
        for _ in range(run):  # pragma: no branch
            if pos >= end or len(out) >= capacity:
                return _enough(out^, minimum)
            out.append(data[pos])
            pos += 1
        if pos >= end:
            return _enough(out^, minimum)
        opcode = Int(data[pos])
        pos += 1
    while len(out) < capacity and opcode != 0x11:
        var copy = 0
        var back: Int
        if opcode < 0x10 or opcode >= 0x40:
            if pos >= end:
                break
            var second = Int(data[pos])
            pos += 1
            if opcode >= 0x10:
                copy = (opcode >> 4) - 1
            back = (((opcode >> 2) & 3) | (second << 2)) + 1
        else:
            var far = opcode < 0x20
            var high = ((opcode & 8) << 11) if far else 0
            if far:
                copy = _count(data, pos, end, opcode & 7, 7) + 2
            else:
                copy = _count(data, pos, end, opcode & 0x1F, 0x1F) + 2
            if pos + 1 >= end:
                break
            var low = Int(data[pos])
            var second = Int(data[pos + 1])
            pos += 2
            opcode = low
            back = high | (low >> 2) | (second << 6)
            back += 0x4000 if far else 1
        if copy > 0 and (len(out) < back or len(out) + copy > capacity):
            raise Error("A DWG page copies bytes that it does not have")
        for _ in range(copy):
            out.append(out[len(out) - back])
        var run = opcode & 3
        if run == 0 and pos < end:
            opcode = Int(data[pos])
            pos += 1
            if opcode & 0xF0 == 0:
                run = _count(data, pos, end, opcode & 0xF, 0xF) + 3
        if run > 0:
            for _ in range(run):  # pragma: no branch
                if len(out) >= capacity:
                    break
                if pos >= end:
                    raise Error("A DWG page has a literal run with no bytes")
                out.append(data[pos])
                pos += 1
            if len(out) >= capacity:
                return out^
            if pos < end:
                opcode = Int(data[pos])
                pos += 1
    return _enough(out^, minimum)


@fieldwise_init
struct DwgPage(ImplicitlyCopyable):
    """The place of one page of a DWG file."""

    var id: Int
    """The number of the page."""
    var address: Int
    """The offset of the page in the file."""
    var size: Int
    """The number of bytes of the page that the file holds."""


struct DwgSection(Copyable, Movable):
    """One named section of a DWG file."""

    var name: String
    """The name, such as `AcDb:Header`."""
    var data: List[UInt8]
    """The bytes of the section."""

    def __init__(out self, name: String, var data: List[UInt8]):
        """Create a section.

        Args:
            name: The name.
            data: The bytes.
        """
        self.name = name
        self.data = data^


struct DwgSections(Copyable, Movable):
    """The sections of a DWG file."""

    var version: DwgVersion
    """The file version."""
    var maintenance: Int
    """The maintenance version, the byte at offset 11 of the file."""
    var sections: List[DwgSection]
    """The sections that were read, in the order of the section map."""
    var unread: List[String]
    """The names of the sections that were not read."""

    def __init__(out self, version: DwgVersion, maintenance: Int):
        """Create a file with no sections.

        Args:
            version: The file version.
            maintenance: The maintenance version.
        """
        self.version = version
        self.maintenance = maintenance
        self.sections = List[DwgSection]()
        self.unread = List[String]()

    def find(self, name: String) -> Int:
        """Return the index of the first section of a name.

        Args:
            name: The name, such as `AcDb:AcDbObjects`.

        Returns:
            The index in `sections`, or -1 when no section has the name.
        """
        for index in range(len(self.sections)):
            if self.sections[index].name == name:
                return index
        return -1


def dwg_version(data: List[UInt8]) raises -> DwgVersion:
    """Return the version that starts a DWG file.

    Args:
        data: The bytes of the file.

    Returns:
        The version.

    Raises:
        Error: If the file does not start with `AC1012`, `AC1014`,
            `AC1015`, `AC1018`, `AC1021`, `AC1024`, `AC1027` or `AC1032`.
    """
    var versions: List[DwgVersion] = [
        DWG_AC1018,
        DWG_AC1024,
        DWG_AC1027,
        DWG_AC1032,
        DWG_AC1021,
        DWG_AC1015,
        DWG_AC1014,
        DWG_AC1012,
    ]
    var names: List[String] = [
        "AC1018",
        "AC1024",
        "AC1027",
        "AC1032",
        "AC1021",
        "AC1015",
        "AC1014",
        "AC1012",
    ]
    for index in range(len(names)):  # pragma: no branch
        var name = names[index].as_bytes()
        var same = len(data) >= 6
        for k in range(6):
            if same and data[k] != name[k]:
                same = False
        if same:
            return versions[index]
    raise Error("The file is not a DWG file of a version that is read")


def _system_page(
    data: List[UInt8], address: Int, type: Int
) raises -> List[UInt8]:
    """Return the bytes of the page map or the section map."""
    if address + 20 > len(data):
        raise Error("A DWG system page is outside the file")
    if dwg_u32(data, address) != type:
        raise Error("A DWG system page does not have its type")
    var unpacked = dwg_u32(data, address + 4)
    var packed = dwg_u32(data, address + 8)
    var format = dwg_u32(data, address + 12)
    if (
        unpacked == 0
        or unpacked > SECTION_LIMIT
        or packed > len(data) - address - 20
    ):
        raise Error("A DWG system page has a size that the file cannot hold")
    if format == 1 and packed == unpacked:
        var out = List[UInt8](capacity=unpacked)
        for index in range(unpacked):  # pragma: no branch
            out.append(data[address + 20 + index])
        return out^
    if format != 2:
        raise Error("A DWG system page has a format that is not read")
    return dwg_decompress(data, address + 20, packed, unpacked, unpacked)


def _find_page(pages: List[DwgPage], id: Int) -> Int:
    """Return the index of the page of a number, or -1."""
    for index in range(len(pages)):
        if pages[index].id == id:
            return index
    return -1


def _pages(data: List[UInt8], map: List[UInt8]) raises -> List[DwgPage]:
    """Return the pages that a page map lists.

    Pages follow each other from offset 256. A number with its top bit
    set is a gap: it takes its size, and 16 more bytes of the map.
    """
    var pages = List[DwgPage]()
    var address = 0x100
    var offset = 0
    while offset + 8 <= len(map):
        var id = dwg_u32(map, offset)
        var size = dwg_u32(map, offset + 4)
        offset += 8
        if id >= 0x80000000:
            if len(map) - offset < 16:
                raise Error("The DWG page map ends inside a gap")
            offset += 16
            continue
        if address < len(data):
            # The last entry can reserve more bytes than the file holds.
            var available = len(data) - address
            pages.append(
                DwgPage(id, address, size if size < available else available)
            )
        address += size
    return pages^


def _section(
    data: List[UInt8], pages: List[DwgPage], map: List[UInt8], at: Int
) raises -> List[UInt8]:
    """Return the bytes of the section whose description is at an offset."""
    var size = dwg_u64(map, at)
    var count = dwg_u32(map, at + 8)
    var capacity = dwg_u32(map, at + 12)
    var format = dwg_u32(map, at + 20)
    var type = dwg_u32(map, at + 24)
    var encrypted = dwg_u32(map, at + 28)
    if (
        size == 0
        or size > SECTION_LIMIT
        or capacity == 0
        or capacity > SECTION_LIMIT
        or count == 0
        or encrypted != 0
        or (format != 1 and format != 2)
    ):
        raise Error("A DWG section has a description that is not read")
    var out = List[UInt8](capacity=size)
    for index in range(count):  # pragma: no branch
        var entry = at + 96 + index * 16
        var found = _find_page(pages, dwg_u32(map, entry))
        var offset = dwg_u64(map, entry + 8)
        if found < 0 or offset != len(out) or len(out) >= size:
            raise Error("A DWG section has a page that is out of place")
        var page = pages[found]
        if page.size < 32:
            raise Error("A DWG data page is too short")
        var mask = DATA_PAGE_MASK ^ page.address
        var packed = dwg_u32(data, page.address + 8) ^ mask
        if (
            dwg_u32(data, page.address) ^ mask != DATA_PAGE_TYPE
            or dwg_u32(data, page.address + 4) ^ mask != type
            or dwg_u32(data, page.address + 16) ^ mask != offset
            or packed > page.size - 32
        ):
            raise Error("A DWG data page does not match its section")
        var bytes = size - len(out)
        if bytes > capacity:
            bytes = capacity
        if format == 2:
            var part = dwg_decompress(
                data, page.address + 32, packed, capacity, bytes
            )
            for k in range(bytes):  # pragma: no branch
                out.append(part[k])
        else:
            if bytes > packed:
                raise Error("A DWG data page is shorter than its data")
            for k in range(bytes):  # pragma: no branch
                out.append(data[page.address + 32 + k])
    if len(out) != size:
        raise Error("The pages of a DWG section do not fill it")
    return out^


def _name(map: List[UInt8], at: Int) -> String:
    """Return the name in the 64 bytes at an offset, up to its first zero."""
    var end = at
    while end < at + 64 and map[end] != 0:
        end += 1
    return String(from_utf8_lossy=Span(map)[at:end])


def parse_dwg_sections(data: List[UInt8]) raises -> DwgSections:
    """Return the sections of the bytes of a DWG file.

    Args:
        data: The bytes of the file.

    Returns:
        The sections. A section that cannot be put together is named in
        `unread` and the others are still returned.

    Raises:
        Error: If the version is not one that is read, the file header
            does not have its name, or the page map or the section map
            cannot be read.
    """
    var version = dwg_version(data)
    if version == DWG_AC1015 or version == DWG_AC1014 or version == DWG_AC1012:
        return _r15_sections(data, version)
    if version == DWG_AC1021:
        var decoded = dwg_r2007_sections(data)
        var r2007 = DwgSections(version, decoded.maintenance)
        for index in range(len(decoded.names)):
            var body = List[UInt8]()
            for byte in decoded.bodies[index]:  # pragma: no branch
                body.append(byte)
            r2007.sections.append(DwgSection(decoded.names[index], body^))
        for index in range(len(decoded.unread)):
            r2007.unread.append(decoded.unread[index])
        return r2007^
    var header = dwg_file_header(data)
    var out = DwgSections(version, Int(data[11]))
    var map_address = dwg_u64(header, 0x54)
    var info_id = dwg_u32(header, 0x5C)
    var page_map = _system_page(data, map_address + 0x100, PAGE_MAP_TYPE)
    var pages = _pages(data, page_map)
    var info_page = _find_page(pages, info_id)
    if info_page < 0:
        raise Error("The DWG file has no page for its section map")
    var map = _system_page(data, pages[info_page].address, SECTION_MAP_TYPE)
    var count = dwg_u32(map, 0)
    var offset = 20
    for _ in range(count):
        if len(map) - offset < 96:
            raise Error("The DWG section map ends inside a description")
        var page_count = dwg_u32(map, offset + 8)
        if page_count > (len(map) - offset - 96) // 16:
            raise Error("The DWG section map ends inside a page list")
        var name = _name(map, offset + 32)
        try:
            var bytes = _section(data, pages, map, offset)
            out.sections.append(DwgSection(name, bytes^))
        except:
            out.unread.append(name)
        offset += 96 + page_count * 16
    return out^


def _r15_sections(data: List[UInt8], version: DwgVersion) raises -> DwgSections:
    """Return the sections of an `AC1012`, `AC1014` or `AC1015` file.

    The table at offset 21 gives the place and the size of the header,
    the classes and the object map. The objects stay in the file, and
    the object map gives their places in the file.
    """
    if len(data) < 0x19:
        raise Error("An AC1014 file ends before its section table")
    var count = dwg_u32(data, 0x15)
    if count < 3 or count > 6 or 0x19 + count * 9 + 18 > len(data):
        raise Error("An AC1014 section table has a length that is not valid")
    var out = DwgSections(version, Int(data[11]) if len(data) > 11 else 0)
    var names: List[String] = ["AcDb:Header", "AcDb:Classes", "AcDb:Handles"]
    for index in range(3):
        var at = 0x19 + index * 9
        var seeker = dwg_u32(data, at + 1)
        var size = dwg_u32(data, at + 5)
        if seeker + size > len(data):
            raise Error("An AC1014 section is outside the file")
        var body = List[UInt8]()
        for offset in range(size):
            body.append(data[seeker + offset])
        out.sections.append(DwgSection(names[index], body^))
    var whole = List[UInt8]()
    for index in range(len(data)):  # pragma: no branch
        whole.append(data[index])
    out.sections.append(DwgSection("AcDb:AcDbObjects", whole^))
    return out^


def read_dwg_sections(path: String) raises -> DwgSections:
    """Return the sections of a DWG file.

    Args:
        path: The file.

    Returns:
        The sections.

    Raises:
        Error: If the file cannot be read, or `parse_dwg_sections`
            refuses it.
    """
    return parse_dwg_sections(Path(path).read_bytes())
