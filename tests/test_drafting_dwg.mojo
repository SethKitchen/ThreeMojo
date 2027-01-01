# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""The sections of a DWG file, read from a container built in the test."""

from extensions.drafting.dwg import (
    DATA_PAGE_MASK,
    DATA_PAGE_TYPE,
    PAGE_MAP_TYPE,
    SECTION_MAP_TYPE,
    dwg_decompress,
    dwg_file_header,
    dwg_u32,
    dwg_u64,
    dwg_version,
    parse_dwg_sections,
    read_dwg_sections,
)
from extensions.drafting.dwg_objects import read_dwg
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
    HATCH_ENTITY,
    dwg_version_name,
    require_dwg_version,
)
from std.pathlib import Path
from std.testing import (
    TestSuite,
    assert_almost_equal,
    assert_equal,
    assert_false,
    assert_raises,
    assert_true,
)
from tests._drafting_fixtures import sample_path
from tests.test_scratch import TestScratch, temporary_path


def _put32(mut out: List[UInt8], value: Int):
    for shift in range(4):
        out.append(UInt8((value >> (8 * shift)) & 0xFF))


def _set32(mut out: List[UInt8], at: Int, value: Int):
    for shift in range(4):
        out[at + shift] = UInt8((value >> (8 * shift)) & 0xFF)


def _text(text: String) -> List[UInt8]:
    var out = List[UInt8]()
    for byte in text.as_bytes():
        out.append(byte)
    return out^


def _same(a: List[UInt8], text: String) raises:
    var b = _text(text)
    assert_equal(len(a), len(b))
    for index in range(len(b)):
        assert_equal(a[index], b[index])


def _system_page(type: Int, body: List[UInt8]) -> List[UInt8]:
    """Return a system page that stores its bytes without compression."""
    var out = List[UInt8]()
    _put32(out, type)
    _put32(out, len(body))
    _put32(out, len(body))
    _put32(out, 1)
    _put32(out, 0)
    out.extend(body.copy())
    return out^


def _data_page(
    address: Int, type: Int, offset: Int, body: List[UInt8]
) -> List[UInt8]:
    """Return a data page with its 32 masked bytes."""
    var mask = DATA_PAGE_MASK ^ address
    var out = List[UInt8]()
    _put32(out, DATA_PAGE_TYPE ^ mask)
    _put32(out, type ^ mask)
    _put32(out, len(body) ^ mask)
    _put32(out, mask)
    _put32(out, offset ^ mask)
    for _ in range(12):
        out.append(0)
    out.extend(body.copy())
    return out^


def _description(
    mut map: List[UInt8],
    name: String,
    size: Int,
    capacity: Int,
    format: Int,
    type: Int,
    encrypted: Int,
    pages: List[Int],
    offsets: List[Int],
):
    """Append one section description and its page list to a section map."""
    _put32(map, size)
    _put32(map, 0)
    _put32(map, len(pages))
    _put32(map, capacity)
    _put32(map, 0)
    _put32(map, format)
    _put32(map, type)
    _put32(map, encrypted)
    var bytes = _text(name)
    for index in range(64):
        map.append(bytes[index] if index < len(bytes) else UInt8(0))
    for index in range(len(pages)):
        _put32(map, pages[index])
        _put32(map, 0)
        _put32(map, offsets[index])
        _put32(map, 0)


def _container(version: String) -> List[UInt8]:
    """Return a file with four sections on six pages.

    `Plain` is stored on two pages. `Packed` is one compressed page.
    `Locked` is encrypted and `Lost` names a page that the file does not
    have, so neither is read.
    """
    var first = _text("Hello, ")
    var second = _text("pages")
    # A literal run of four, a copy of three from four back, and the end.
    var packed: List[UInt8] = [0x01, 97, 98, 99, 100, 0x21, 0x0C, 0x00, 0x11]
    var map = List[UInt8]()
    _put32(map, 4)
    for _ in range(16):
        map.append(0)
    var two: List[Int] = [2, 3]
    var two_offsets: List[Int] = [0, 7]
    var one: List[Int] = [4]
    var lost: List[Int] = [9]
    var zero: List[Int] = [0]
    _description(map, "Plain", 12, 7, 1, 5, 0, two, two_offsets)
    _description(map, "Packed", 7, 16, 2, 6, 0, one, zero)
    _description(map, "Locked", 7, 16, 2, 6, 1, one, zero)
    _description(map, "Lost", 7, 16, 1, 6, 0, lost, zero)
    var out = List[UInt8]()
    out.extend(_text(version))
    while len(out) < 0x100:
        out.append(0)
    out[11] = 3
    var sizes = List[Int]()
    var page = _system_page(SECTION_MAP_TYPE, map)
    sizes.append(len(page))
    out.extend(page.copy())
    page = _data_page(len(out), 5, 0, first)
    sizes.append(len(page))
    out.extend(page.copy())
    page = _data_page(len(out), 5, 7, second)
    sizes.append(len(page))
    out.extend(page.copy())
    page = _data_page(len(out), 6, 0, packed)
    sizes.append(len(page))
    out.extend(page.copy())
    var map_address = len(out) - 0x100
    var page_map = List[UInt8]()
    for index in range(4):
        _put32(page_map, index + 1)
        _put32(page_map, sizes[index])
    # A gap, and a last page that reserves more than the file holds.
    _put32(page_map, 0x80000001)
    _put32(page_map, 0)
    for _ in range(16):
        page_map.append(0)
    _put32(page_map, 5)
    _put32(page_map, 4096)
    out.extend(_system_page(PAGE_MAP_TYPE, page_map).copy())
    var header = _text("AcFssFcAJMB")
    while len(header) < 0x6C:
        header.append(0)
    _set32(header, 0x54, map_address)
    _set32(header, 0x5C, 1)
    var seed = 1
    for index in range(0x6C):
        seed = (seed * 0x343FD + 0x269EC3) & 0xFFFFFFFF
        out[0x80 + index] = header[index] ^ UInt8((seed >> 16) & 0xFF)
    return out^


def test_versions() raises:
    assert_true(dwg_version(_text("AC1012")) == DWG_AC1012)
    assert_true(dwg_version(_text("AC1014")) == DWG_AC1014)
    assert_true(dwg_version(_text("AC1015")) == DWG_AC1015)
    assert_true(dwg_version(_text("AC1018")) == DWG_AC1018)
    assert_true(dwg_version(_text("AC1024x")) == DWG_AC1024)
    assert_true(dwg_version(_text("AC1027")) == DWG_AC1027)
    assert_true(dwg_version(_text("AC1032")) == DWG_AC1032)
    assert_true(dwg_version(_text("AC1021")) == DWG_AC1021)
    assert_equal(dwg_version_name(DWG_AC1027), "AC1027")
    assert_equal(dwg_version_name(DWG_AC1021), "AC1021")
    assert_true(DwgVersion(7).is_valid())
    assert_false(DwgVersion(8).is_valid())
    with assert_raises(contains="from 0 to 7"):
        require_dwg_version(DwgVersion(-1))
    with assert_raises(contains="from 0 to 7"):
        _ = dwg_version_name(DwgVersion(8))
    with assert_raises(contains="not a DWG file of a version"):
        _ = dwg_version(_text("AC10"))


def test_integers() raises:
    var data: List[UInt8] = [0x78, 0x56, 0x34, 0x12, 1, 0, 0, 0, 0, 0, 0, 0x40]
    assert_equal(dwg_u32(data, 0), 0x12345678)
    assert_equal(dwg_u64(data, 0), 0x112345678)
    with assert_raises(contains="outside its data"):
        _ = dwg_u32(data, 9)
    with assert_raises(contains="outside its data"):
        _ = dwg_u32(data, -1)
    with assert_raises(contains="is too large"):
        _ = dwg_u64(data, 4)


def test_decompress() raises:
    var stream: List[UInt8] = [0x01, 97, 98, 99, 100, 0x21, 0x0C, 0x00, 0x11]
    _same(dwg_decompress(stream, 0, 9, 16, 7), "abcdabc")
    # The copy stops at the capacity.
    with assert_raises(contains="copies bytes that it does not have"):
        _ = dwg_decompress(stream, 0, 9, 6, 1)
    # A code from 0x40 copies its count from a short way back. This one
    # repeats the last byte four times, then adds two literal bytes.
    var near: List[UInt8] = [0x01, 97, 98, 99, 100, 0x52, 0x00, 120, 121, 0x11]
    _same(dwg_decompress(near, 0, 10, 32, 1), "abcdddddxy")
    # A literal run after a copy, with its own length code.
    var later: List[UInt8] = [
        0x01,
        97,
        98,
        99,
        100,
        0x21,
        0x0C,
        0x00,
        0x01,
        49,
        50,
        51,
        52,
        0x11,
    ]
    _same(dwg_decompress(later, 0, 14, 32, 1), "abcdabc1234")
    # A stream inside other bytes.
    var inside: List[UInt8] = [9, 9, 0x01, 97, 98, 99, 100, 0x11, 9]
    _same(dwg_decompress(inside, 2, 6, 8, 4), "abcd")
    # A literal run that fills the capacity ends the page.
    _same(dwg_decompress(inside, 2, 6, 3, 3), "abc")
    with assert_raises(contains="ends before its data"):
        _ = dwg_decompress(inside, 2, 6, 8, 5)
    with assert_raises(contains="no compressed data"):
        _ = dwg_decompress(inside, 2, 0, 8, 1)
    with assert_raises(contains="no compressed data"):
        _ = dwg_decompress(inside, 5, 9, 8, 1)
    # A far copy reaches back past the first byte.
    var far: List[UInt8] = [0x01, 97, 98, 99, 100, 0x11 + 1, 0x00, 0x00, 0x11]
    with assert_raises(contains="copies bytes that it does not have"):
        _ = dwg_decompress(far, 0, 9, 32, 1)
    # A literal run with no bytes left.
    var cut: List[UInt8] = [0x01, 97, 98, 99, 100, 0x21, 0x0F, 0x00]
    with assert_raises(contains="a literal run with no bytes"):
        _ = dwg_decompress(cut, 0, 8, 32, 1)
    # A long literal run: a zero count reads one more byte, here 1, for
    # a run of 0xF + 1 + 3 bytes.
    var long_run: List[UInt8] = [0x00, 0x01]
    for _ in range(19):
        long_run.append(65)
    long_run.append(0x11)
    assert_equal(len(dwg_decompress(long_run, 0, 22, 64, 19)), 19)


def test_sections() raises:
    var data = _container("AC1032")
    var header = dwg_file_header(data)
    assert_equal(len(header), 0x6C)
    assert_equal(header[0], 65)
    assert_equal(dwg_u32(header, 0x5C), 1)
    var file = parse_dwg_sections(data)
    assert_true(file.version == DWG_AC1032)
    assert_equal(file.maintenance, 3)
    assert_equal(len(file.sections), 2)
    assert_equal(file.find("Plain"), 0)
    assert_equal(file.find("Packed"), 1)
    assert_equal(file.find("Locked"), -1)
    _same(file.sections[0].data, "Hello, pages")
    _same(file.sections[1].data, "abcdabc")
    assert_equal(len(file.unread), 2)
    assert_equal(file.unread[0], "Locked")
    assert_equal(file.unread[1], "Lost")
    var path = temporary_path("drawing.dwg")
    Path(path).write_bytes(Span(data))
    assert_equal(len(read_dwg_sections(path).sections), 2)
    # The sections of this file are not those of a drawing.
    with assert_raises(contains="no objects or no handles"):
        _ = read_dwg(path)


def test_section_refusals() raises:
    with assert_raises(contains="at least 256 bytes"):
        _ = dwg_file_header(_text("AC1032"))
    var plain = _container("AC1032")
    var bad = plain.copy()
    bad[0x80] = bad[0x80] ^ 1
    with assert_raises(contains="does not have its name"):
        _ = parse_dwg_sections(bad)
    with assert_raises(contains="not a DWG file of a version"):
        _ = parse_dwg_sections(_container("AC1009"))
    # A file cut before its page map.
    var cut = List[UInt8]()
    for index in range(0x180):
        cut.append(plain[index])
    with assert_raises(contains="system page is outside the file"):
        _ = parse_dwg_sections(cut)
    # A section map that does not have its type.
    var wrong = plain.copy()
    wrong[0x100] = wrong[0x100] ^ 1
    with assert_raises(contains="does not have its type"):
        _ = parse_dwg_sections(wrong)


def _outcome(data: List[UInt8]) -> Int:
    """Return how many sections a file gives, or -1 when it is refused."""
    try:
        var file = parse_dwg_sections(data)
        return len(file.sections) + 100 * len(file.unread)
    except:
        return -1


def test_every_field_with_bad_values() raises:
    var plain = _container("AC1032")
    assert_equal(_outcome(plain), 202)
    var refused = 0
    var fewer = 0
    for at in range(0x100, len(plain) - 3, 4):
        var value = dwg_u32(plain, at)
        # The mask of a data page depends on its address, so a change of
        # some bits is a change of the value under the mask too.
        var others: List[Int] = [
            0,
            1,
            2,
            value ^ 1,
            value ^ 8,
            value ^ 0x40,
            0x7FFFFFFF,
            0xFFFFFFFF,
        ]
        for index in range(len(others)):
            var bad = plain.copy()
            _set32(bad, at, others[index])
            var outcome = _outcome(bad)
            if outcome < 0:
                refused += 1
            elif outcome % 100 < 2:
                fewer += 1
    # Some values refuse the file, and some lose one section only.
    assert_true(refused > 0)
    assert_true(fewer > 0)


def test_every_length_of_a_file() raises:
    var plain = _container("AC1027")
    var short = List[UInt8]()
    for index in range(len(plain)):
        # The page map is last, so no shorter file can be read.
        assert_equal(_outcome(short), -1)
        short.append(plain[index])


def test_header_fields() raises:
    var plain = _container("AC1032")
    for at in range(0x54, 0x64):
        for bit in range(8):
            var bad = plain.copy()
            bad[0x80 + at] = bad[0x80 + at] ^ UInt8(1 << bit)
            var outcome = _outcome(bad)
            # The map address and the section map number must be right.
            if at < 0x60:
                assert_equal(outcome, -1)
            else:
                assert_equal(outcome, 202)


def test_compressed_maps() raises:
    # A system page of format 2 that holds a compressed type and count.
    var plain = _container("AC1032")
    var out = List[UInt8]()
    for index in range(0x100):
        out.append(plain[index])
    # The section map has no sections: 20 zero bytes.
    var stream: List[UInt8] = [0x02]
    for _ in range(5):
        stream.append(0)
    # Copy 15 bytes from one back, and end.
    stream.extend([0x2D, 0x00, 0x00, 0x11])
    _put32(out, SECTION_MAP_TYPE)
    _put32(out, 20)
    _put32(out, len(stream))
    _put32(out, 2)
    _put32(out, 0)
    out.extend(stream.copy())
    var map_address = len(out) - 0x100
    var page_map = List[UInt8]()
    _put32(page_map, 1)
    _put32(page_map, map_address)
    out.extend(_system_page(PAGE_MAP_TYPE, page_map))
    var seed = 1
    var old = dwg_file_header(plain)
    _set32(old, 0x54, map_address)
    for index in range(0x6C):
        seed = (seed * 0x343FD + 0x269EC3) & 0xFFFFFFFF
        out[0x80 + index] = old[index] ^ UInt8((seed >> 16) & 0xFF)
    assert_equal(_outcome(out), 0)


def test_streams_of_every_code() raises:
    var tails: List[UInt8] = [0x00, 0x01, 0x04, 0x11, 0xFF]
    var good = 0
    for opcode in range(256):
        for first in range(len(tails)):
            for second in range(len(tails)):
                var stream: List[UInt8] = [
                    0x01,
                    97,
                    98,
                    99,
                    100,
                    UInt8(opcode),
                    tails[first],
                    tails[second],
                    0x01,
                    49,
                    50,
                    51,
                    52,
                    0x11,
                ]
                for size in range(6, len(stream) + 1):
                    for capacity in [5, 12, 4096]:
                        try:
                            var out = dwg_decompress(
                                stream, 0, size, capacity, 4
                            )
                            assert_true(len(out) >= 4 and len(out) <= capacity)
                            assert_equal(out[0], 97)
                            good += 1
                        except e:
                            assert_true("A DWG page" in String(e))
    assert_true(good > 0)


def test_streams_that_are_out_of_place() raises:
    var stream: List[UInt8] = [0x01, 97, 98, 99, 100, 0x11]
    with assert_raises(contains="no compressed data"):
        _ = dwg_decompress(stream, -1, 3, 8, 1)
    # A count that has only zeros has no end of its own.
    var zeros = List[UInt8](length=8, fill=0)
    assert_equal(len(dwg_decompress(zeros, 0, 8, 4096, 0)), 0)
    # A stream can start with a copy, which has no bytes to copy.
    var early: List[UInt8] = [0x21, 0x00, 0x00, 0x11]
    with assert_raises(contains="copies bytes that it does not have"):
        _ = dwg_decompress(early, 0, 4, 8, 1)


def test_pages_and_names_at_their_limits() raises:
    var plain = _container("AC1032")
    # The section map starts at 0x114, and its first size at 0x128.
    var small = plain.copy()
    _set32(small, 0x128, 7)
    # The first page fills the section, so the second has no place.
    assert_equal(_outcome(small), 301)
    var named = plain.copy()
    for index in range(64):
        named[0x148 + index] = 65
    var file = parse_dwg_sections(named)
    assert_equal(file.sections[0].name.byte_length(), 64)
    # A stream that ends after its first run.
    var run: List[UInt8] = [0x01, 97, 98, 99, 100]
    _same(dwg_decompress(run, 0, 5, 9, 4), "abcd")
    with assert_raises(contains="ends before its data"):
        _ = dwg_decompress(run, 0, 5, 9, 5)


def test_a_page_map_with_no_pages() raises:
    var out = List[UInt8]()
    var plain = _container("AC1032")
    for index in range(0x100):
        out.append(plain[index])
    var page_map = List[UInt8]()
    _put32(page_map, 0x80000001)
    _put32(page_map, 0)
    for _ in range(16):
        page_map.append(0)
    out.extend(_system_page(PAGE_MAP_TYPE, page_map))
    var header = dwg_file_header(plain)
    _set32(header, 0x54, 0)
    var seed = 1
    for index in range(0x6C):
        seed = (seed * 0x343FD + 0x269EC3) & 0xFFFFFFFF
        out[0x80 + index] = header[index] ^ UInt8((seed >> 16) & 0xFF)
    with assert_raises(contains="no page for its section map"):
        _ = parse_dwg_sections(out)


def _put_u32(mut data: List[UInt8], at: Int, value: Int):
    for index in range(4):
        data[at + index] = UInt8((value >> (8 * index)) & 0xFF)


def test_r15_sections() raises:
    var data = List[UInt8](length=0x80, fill=0)
    var name = String("AC1012").as_bytes()
    for index in range(6):
        data[index] = name[index]
    data[11] = 3
    _put_u32(data, 0x15, 3)
    # Header, classes and object map, each four bytes.
    for index in range(3):
        var at = 0x19 + index * 9
        data[at] = UInt8(index)
        _put_u32(data, at + 1, 0x40 + index * 4)
        _put_u32(data, at + 5, 4)
        data[0x40 + index * 4] = UInt8(0xA0 + index)
    var file = parse_dwg_sections(data)
    assert_true(file.version == DWG_AC1012)
    assert_equal(file.maintenance, 3)
    assert_equal(file.sections[file.find("AcDb:Header")].data[0], 0xA0)
    assert_equal(file.sections[file.find("AcDb:Classes")].data[0], 0xA1)
    assert_equal(file.sections[file.find("AcDb:Handles")].data[0], 0xA2)
    assert_equal(
        len(file.sections[file.find("AcDb:AcDbObjects")].data), len(data)
    )
    var short = List[UInt8](length=0x10, fill=0)
    for index in range(6):
        short[index] = name[index]
    with assert_raises(contains="ends before its section table"):
        _ = parse_dwg_sections(short)


def test_sample_solids() raises:
    # These files are the dynblocks corpus of later DWG versions.
    var names: List[String] = [
        "sample_AC1024.dwg",
        "sample_AC1027.dwg",
    ]
    for index in range(len(names)):
        var path = sample_path(names[index])
        if path == "":
            continue
        var drawing = read_dwg(path)
        assert_equal(drawing.skipped, 0)
        assert_equal(len(drawing.entities), 363)


def test_sample_ac1032() raises:
    # This file is sample_AC1032.dwg of the dynblocks corpus.
    var path = sample_path("sample_AC1032.dwg")
    if path == "":
        return
    var drawing = read_dwg(path)
    assert_equal(drawing.skipped, 0)
    assert_equal(len(drawing.entities), 363)
    assert_true(drawing.fill_mode)
    assert_almost_equal(drawing.text_size, 0.5)
    assert_equal(drawing.point_mode, 34)
    assert_almost_equal(drawing.point_size, 0.1)
    assert_false(drawing.qtext_mode)
    assert_false(drawing.mirr_text)
    assert_false(drawing.spl_frame)
    assert_false(drawing.pline_gen)
    var pictured = False
    for index in range(len(drawing.entities)):
        if drawing.entities[index].text == ".\\image.JPG":
            pictured = True
    assert_true(pictured)
    var underlaid = False
    for index in range(len(drawing.entities)):
        if (
            drawing.entities[index].text == "..\\pdf-definition.pdf"
            and drawing.entities[index].page == "1"
        ):
            underlaid = True
    assert_true(underlaid)
    var edge = False
    for index in range(len(drawing.entities)):
        ref item = drawing.entities[index]
        if (
            len(item.points) == 2
            and abs(item.points[0].x - 20.27672546982376) < 1e-9
            and abs(item.points[0].y + 223.35012266071593) < 1e-9
            and abs(item.points[0].z - 5.0) < 1e-9
        ):
            edge = True
    assert_true(edge)
    var found = False
    for index in range(len(drawing.entities)):
        for item in range(len(drawing.entities[index].attributes)):
            ref attribute = drawing.entities[index].attributes[item]
            if attribute.tag == "MULTI_LINE_ATT":
                assert_equal(
                    attribute.value, "my multi line text for the attrrib"
                )
                found = True
    assert_true(found)
    var image = False
    for index in range(len(drawing.entities)):
        ref entity = drawing.entities[index]
        if (
            entity.closed
            and len(entity.points) == 4
            and abs(entity.points[0].x) < 1e-9
            and abs(entity.points[0].y - 15.0) < 1e-9
        ):
            assert_almost_equal(entity.points[2].x, 10.354166666666667)
            image = True
    assert_true(image)
    var under = False
    for index in range(len(drawing.entities)):
        ref entity = drawing.entities[index]
        if (
            len(entity.points) == 1
            and abs(entity.points[0].x - 16.28692563580262) < 1e-9
            and abs(entity.points[0].y - 15.0) < 1e-9
        ):
            under = True
    assert_true(under)
    var style = False
    for index in range(len(drawing.styles)):
        if drawing.styles[index].name == "custom_text_style":
            assert_equal(drawing.styles[index].font, "consola.ttf")
            style = True
    assert_true(style)
    var named = False
    for index in range(len(drawing.entities)):
        ref entity = drawing.entities[index]
        if (
            entity.text == "Hello this is a single line text"
            and drawing.styles[entity.style.value].name == "custom_text_style"
        ):
            named = True
    assert_true(named)
    assert_almost_equal(drawing.styles[1].width, 1.0)
    var book = False
    for index in range(len(drawing.layers)):
        if drawing.layers[index].name == "Layer_color_book":
            assert_equal(
                drawing.layers[index].color_name, "DIC COLOR GUIDE(R)$DIC 7"
            )
            book = True
    assert_true(book)
    var named_color = False
    for index in range(len(drawing.entities)):
        ref entity = drawing.entities[index]
        if entity.color_name == "RAL CLASSIC$RAL 1006":
            assert_equal(entity.rgb, 14848000)
            named_color = True
    assert_true(named_color)
    var measured = False
    for index in range(len(drawing.entities)):
        ref item = drawing.entities[index]
        if item.dim_type >= 0 and item.dim_style == "ISO-25":
            if abs(item.measure - 46.71561670814134) < 1e-9:
                assert_almost_equal(item.measure_points[0].x, 339.0659510877516)
                measured = True
    assert_true(measured)
    var shaded = False
    for index in range(len(drawing.entities)):
        ref item = drawing.entities[index]
        if item.gradient and item.gradient_name == "LINEAR":
            assert_equal(len(item.gradient_rgb), 2)
            shaded = True
    assert_true(shaded)
    var seeded = False
    for index in range(len(drawing.entities)):
        ref item = drawing.entities[index]
        if item.kind == HATCH_ENTITY and len(item.seeds) > 0:
            seeded = True
    assert_true(seeded)
    var faded = False
    for index in range(len(drawing.entities)):
        if drawing.entities[index].transparency >= 0:
            faded = True
    for block in range(len(drawing.blocks)):
        for index in range(len(drawing.blocks[block].entities)):
            if drawing.blocks[block].entities[index].transparency >= 0:
                faded = True
    assert_true(faded)
    var arrow = False
    for index in range(len(drawing.entities)):
        ref item = drawing.entities[index]
        if (
            item.closed
            and len(item.points) == 3
            and abs(item.points[0].x - 717.8687154323397) < 1e-9
            and abs(item.points[0].y - 2.941179455067987) < 1e-9
        ):
            arrow = True
    assert_true(arrow)
    var multi = False
    for index in range(len(drawing.entities)):
        ref item = drawing.entities[index]
        if (
            item.closed
            and len(item.points) == 3
            and abs(item.points[0].x - 1050.241562773277) < 1e-9
            and abs(item.points[0].y - 8.17554702864777) < 1e-9
        ):
            multi = True
    assert_true(multi)
    var tall = False
    for index in range(len(drawing.entities)):
        ref item = drawing.entities[index]
        if item.text == "99\na":
            assert_almost_equal(item.radius, 0.18)
            tall = True
    assert_true(tall)


def test_r15_sections_and_refusals() raises:
    var short_r14 = List[UInt8](length=12, fill=0)
    var magic14 = String("AC1014").as_bytes()
    for i in range(6):
        short_r14[i] = magic14[i]
    with assert_raises(contains="section table"):
        _ = parse_dwg_sections(short_r14)

    var bad_count = List[UInt8](length=80, fill=0)
    for i in range(6):
        bad_count[i] = magic14[i]
    bad_count[0x15] = 2
    with assert_raises(contains="not valid"):
        _ = parse_dwg_sections(bad_count)
    bad_count[0x15] = 7
    with assert_raises(contains="not valid"):
        _ = parse_dwg_sections(bad_count)
    bad_count[0x15] = 6
    var tiny_bad = List[UInt8](length=60, fill=0)
    for i in range(6):
        tiny_bad[i] = magic14[i]
    tiny_bad[0x15] = 6
    with assert_raises(contains="not valid"):
        _ = parse_dwg_sections(tiny_bad)

    var bad_sec = List[UInt8](length=80, fill=0)
    for i in range(6):
        bad_sec[i] = magic14[i]
    bad_sec[0x15] = 3
    bad_sec[0x19 + 1] = 200  # seeker past EOF
    bad_sec[0x19 + 5] = 10
    with assert_raises(contains="outside the file"):
        _ = parse_dwg_sections(bad_sec)

    var ok = List[UInt8](length=96, fill=0)
    var magic12 = String("AC1012").as_bytes()
    for i in range(6):
        ok[i] = magic12[i]
    ok[0x15] = 3
    for idx in range(3):
        var at = 0x19 + idx * 9
        ok[at + 1] = UInt8(70 + idx * 4)
        ok[at + 5] = 4
    var parsed12 = parse_dwg_sections(ok)
    assert_true(parsed12.find("AcDb:Header") >= 0)
    assert_true(parsed12.find("AcDb:AcDbObjects") >= 0)
    var magic15 = String("AC1015").as_bytes()
    for i in range(6):
        ok[i] = magic15[i]
    ok[0x19 + 5] = 0
    var parsed15 = parse_dwg_sections(ok)
    assert_true(parsed15.find("AcDb:Header") >= 0)
    parsed15.sections.clear()
    assert_equal(parsed15.find("AcDb:Header"), -1)

    var r21 = List[UInt8](length=32, fill=0)
    var magic21 = String("AC1021").as_bytes()
    for i in range(6):
        r21[i] = magic21[i]
    with assert_raises():
        _ = parse_dwg_sections(r21)


def main() raises:
    with TestScratch():
        TestSuite.discover_tests[__functions_in_module()]().run()
