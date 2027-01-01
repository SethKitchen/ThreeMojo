# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Binary DXF tags, and a drawing read from those tags."""

from extensions.drafting.acds import model_streams
from extensions.drafting.drawing import parse_dxf, parse_dxf_bytes, read_dxf
from extensions.drafting.tags import (
    DxfTag,
    binary_dxf_tags,
    dxf_tags,
    is_binary_dxf,
    tag_integer,
    tag_number,
)
from loaders.bytes import hex_digit_value
from std.memory import bitcast
from std.pathlib import Path
from std.testing import (
    TestSuite,
    assert_almost_equal,
    assert_equal,
    assert_false,
    assert_raises,
    assert_true,
)
from tests.test_scratch import TestScratch, temporary_path

comptime TEXT = """0
SECTION
2
ENTITIES
0
LINE
8
0
10
1.5
20
2.5
30
0
11
4
21
6
31
0
0
ENDSEC
0
EOF
"""


def _sentinel() -> List[UInt8]:
    """Return the 22-byte start of a binary DXF file."""
    var out = List[UInt8]()
    for byte in String("AutoCAD Binary DXF\r\n").as_bytes():
        out.append(byte)
    out.append(26)
    out.append(0)
    return out^


def _put16(mut out: List[UInt8], value: Int):
    out.append(UInt8(value & 255))
    out.append(UInt8((value >> 8) & 255))


def _put32(mut out: List[UInt8], value: Int):
    for shift in range(4):
        out.append(UInt8((value >> (8 * shift)) & 255))


def _put64(mut out: List[UInt8], value: UInt64):
    for shift in range(8):
        out.append(UInt8((value >> UInt64(8 * shift)) & 255))


def _kind(code: Int) -> Int:
    """Return the same binary kind that the reader uses."""
    if (code >= 0 and code <= 9) or code == 100 or code == 102 or code == 105:
        return 0
    if code == 999 or (code >= 300 and code <= 309):
        return 0
    if (code >= 320 and code <= 369) or (code >= 390 and code <= 399):
        return 0
    if (code >= 410 and code <= 419) or (code >= 430 and code <= 439):
        return 0
    if code >= 470 and code <= 481:
        return 0
    if code >= 1000 and code <= 1009 and code != 1004:
        return 0
    if (code >= 10 and code <= 59) or (code >= 110 and code <= 149):
        return 1
    if (code >= 210 and code <= 239) or (code >= 460 and code <= 469):
        return 1
    if code >= 1010 and code <= 1059:
        return 1
    if (code >= 60 and code <= 79) or (code >= 170 and code <= 179):
        return 2
    if (code >= 270 and code <= 289) or (code >= 370 and code <= 389):
        return 2
    if (code >= 400 and code <= 409) or (code >= 1060 and code <= 1070):
        return 2
    if (code >= 90 and code <= 99) or (code >= 420 and code <= 459):
        return 3
    if code == 1071:
        return 3
    if code >= 160 and code <= 169:
        return 4
    if code >= 290 and code <= 299:
        return 5
    if (code >= 310 and code <= 319) or code == 1004:
        return 6
    return -1


def _encode(text: String, wide: Bool) raises -> List[UInt8]:
    """Return the binary form of DXF text."""
    var tags = dxf_tags(text)
    var out = _sentinel()
    for tag in tags:
        var kind = _kind(tag.code)
        if wide:
            _put16(out, tag.code)
        else:
            if tag.code > 254:
                out.append(255)
                _put16(out, tag.code)
            else:
                out.append(UInt8(tag.code))
        if kind == 0:
            for byte in tag.value.as_bytes():
                out.append(byte)
            out.append(0)
        elif kind == 1:
            _put64(out, bitcast[DType.uint64](tag_number(tag)))
        elif kind == 2:
            _put16(out, tag_integer(tag))
        elif kind == 3:
            _put32(out, tag_integer(tag))
        elif kind == 4:
            _put64(out, UInt64(tag_integer(tag)))
        elif kind == 5:
            out.append(UInt8(tag_integer(tag)))
        else:
            var raw = tag.value.as_bytes()
            out.append(UInt8(len(raw) // 2))
            for i in range(0, len(raw), 2):
                var high = hex_digit_value(Int(raw[i]))
                var low = hex_digit_value(Int(raw[i + 1]))
                out.append(UInt8(high * 16 + low))
    return out^


def test_sentinel() raises:
    var data = _sentinel()
    assert_true(is_binary_dxf(data))
    assert_false(is_binary_dxf(List[UInt8]()))
    var text = List[UInt8]()
    for byte in String("0\nEOF\n").as_bytes():
        text.append(byte)
    assert_false(is_binary_dxf(text))
    data[0] = 0
    assert_false(is_binary_dxf(data))


def test_wide_tags_and_drawing() raises:
    var data = _encode(String(TEXT), True)
    var tags = binary_dxf_tags(data)
    assert_equal(len(tags), 12)
    assert_equal(tags[0].code, 0)
    assert_equal(tags[0].value, "SECTION")
    assert_almost_equal(tag_number(tags[4]), 1.5)
    var drawing = parse_dxf_bytes(data)
    assert_equal(len(drawing.entities), 1)
    assert_almost_equal(drawing.entities[0].points[0].x, 1.5)
    assert_almost_equal(drawing.entities[0].points[1].y, 6.0)
    var again = parse_dxf(String(TEXT))
    assert_equal(len(again.entities), 1)


def test_narrow_tags() raises:
    var data = _encode(String(TEXT), False)
    var drawing = parse_dxf_bytes(data)
    assert_equal(len(drawing.entities), 1)
    assert_almost_equal(drawing.entities[0].points[0].y, 2.5)


def test_text_bytes_and_file() raises:
    var bytes = List[UInt8]()
    for byte in String(TEXT).as_bytes():
        bytes.append(byte)
    assert_equal(len(parse_dxf_bytes(bytes).entities), 1)
    var path = temporary_path("drawing-bin.dxf")
    Path(path).write_bytes(Span(_encode(String(TEXT), True)))
    assert_equal(len(read_dxf(path).entities), 1)


def test_other_kinds() raises:
    var text = String(
        "0\nSECTION\n2\nHEADER\n9\n$ACADVER\n1\nAC1027\n",
        "9\n$CELWEIGHT\n370\n25\n",
        "9\n$HANDSEED\n5\nFF\n",
        "0\nENDSEC\n0\nSECTION\n2\nENTITIES\n",
        "0\nLINE\n8\n0\n90\n7\n160\n9\n290\n1\n310\n\n",
        "62\n-1\n10\n0\n20\n0\n11\n1\n21\n0\n0\nENDSEC\n0\nEOF\n",
    )
    var tags = binary_dxf_tags(_encode(text, True))
    var saw_weight = False
    var saw_long = False
    var saw_wide = False
    var saw_flag = False
    var saw_chunk = False
    var saw_color = False
    for tag in tags:
        if tag.code == 370:
            assert_equal(tag_integer(tag), 25)
            saw_weight = True
        elif tag.code == 90:
            assert_equal(tag_integer(tag), 7)
            saw_long = True
        elif tag.code == 160:
            assert_equal(tag_integer(tag), 9)
            saw_wide = True
        elif tag.code == 290:
            assert_equal(tag_integer(tag), 1)
            saw_flag = True
        elif tag.code == 310:
            assert_equal(tag.value, "")
            saw_chunk = True
        elif tag.code == 62:
            assert_equal(tag_integer(tag), -1)
            saw_color = True
    assert_true(saw_weight)
    assert_true(saw_long)
    assert_true(saw_wide)
    assert_true(saw_flag)
    assert_true(saw_chunk)
    assert_true(saw_color)


def test_chunk_and_escape() raises:
    var data = _sentinel()
    # A one-byte file writes group 1071 after the escape byte 255.
    data.append(0)
    for byte in String("SECTION").as_bytes():
        data.append(byte)
    data.append(0)
    data.append(2)
    for byte in String("ENTITIES").as_bytes():
        data.append(byte)
    data.append(0)
    data.append(0)
    for byte in String("LINE").as_bytes():
        data.append(byte)
    data.append(0)
    data.append(255)
    _put16(data, 1071)
    _put32(data, 999999)
    data.append(0)
    for byte in String("ENDSEC").as_bytes():
        data.append(byte)
    data.append(0)
    data.append(0)
    for byte in String("EOF").as_bytes():
        data.append(byte)
    data.append(0)
    var tags = binary_dxf_tags(data)
    assert_equal(tags[3].code, 1071)
    assert_equal(tag_integer(tags[3]), 999999)
    var chunk = _sentinel()
    _put16(chunk, 310)
    chunk.append(2)
    chunk.append(0xAB)
    chunk.append(0xCD)
    var one = binary_dxf_tags(chunk)
    assert_equal(one[0].value, "ABCD")


def test_binary_model_chunks() raises:
    var text = (
        "0\nSECTION\n2\nACDSDATA\n0\nACDSRECORD\n90\n1\n"
        "2\nAcDbDs::ID\n280\n10\n320\n10B\n2\nASM_Data\n280\n15\n"
        "94\n31\n310\n414349532042696E61727946696C65\n"
        "310\n000000000000000000000000000000FF\n0\nENDSEC\n0\nEOF\n"
    )
    var models = model_streams(binary_dxf_tags(_encode(text, True)))
    assert_equal(len(models), 1)
    assert_equal(len(models[0x10B]), 31)
    assert_equal(Int(models[0x10B][30]), 255)


def test_refusals() raises:
    with assert_raises(contains="needs its sentinel"):
        _ = binary_dxf_tags(List[UInt8]())
    var empty = _sentinel()
    with assert_raises(contains="has no tags"):
        _ = binary_dxf_tags(empty)
    var cut = _encode(String(TEXT), True)
    _ = cut.pop()
    with assert_raises(contains="has no end"):
        _ = binary_dxf_tags(cut)
    var short_double = _sentinel()
    _put16(short_double, 10)
    short_double.append(0)
    short_double.append(0)
    with assert_raises(contains="ends early"):
        _ = binary_dxf_tags(short_double)
    var unknown = _sentinel()
    _put16(unknown, 80)
    _put16(unknown, 1)
    with assert_raises(contains="has no binary type"):
        _ = binary_dxf_tags(unknown)
    var open = _sentinel()
    _put16(open, 0)
    open.append(65)
    with assert_raises(contains="has no end"):
        _ = binary_dxf_tags(open)
    var bad = _sentinel()
    _put16(bad, 10)
    # Quiet NaN: exponent all ones and a nonzero fraction.
    var inf = (UInt64(0x7FF) << 52) | UInt64(1)
    _put64(bad, inf)
    with assert_raises(contains="not finite"):
        _ = binary_dxf_tags(bad)
    var short_chunk = _sentinel()
    _put16(short_chunk, 310)
    short_chunk.append(2)
    short_chunk.append(1)
    with assert_raises(contains="ends early"):
        _ = binary_dxf_tags(short_chunk)


def test_binary_dxf_all_code_ranges() raises:
    var b = _sentinel()
    # String codes (covering every branch and boundary in _kind).
    var str_codes: List[Int] = [
        0,
        9,
        100,
        102,
        105,
        999,
        300,
        309,
        320,
        369,
        390,
        399,
        410,
        419,
        430,
        439,
        470,
        481,
        1000,
        1009,
    ]
    for c in str_codes:
        _put16(b, c)
        b.append(65)
        b.append(0)
    # Double codes
    var dbl_codes: List[Int] = [
        10,
        59,
        110,
        149,
        210,
        239,
        460,
        469,
        1010,
        1059,
    ]
    for c in dbl_codes:
        _put16(b, c)
        _put64(b, 0)
    # Int16 codes
    var i16_codes: List[Int] = [
        60,
        79,
        170,
        179,
        270,
        289,
        370,
        389,
        400,
        409,
        1060,
        1070,
    ]
    for c in i16_codes:
        _put16(b, c)
        _put16(b, 1)
    # Int32 codes
    var i32_codes: List[Int] = [90, 99, 420, 429, 440, 459, 1071]
    for c in i32_codes:
        _put16(b, c)
        _put32(b, 1)
    # Int64 codes
    for c in [160, 169]:
        _put16(b, c)
        _put64(b, 1)
    # Bool codes
    for c in [290, 299]:
        _put16(b, c)
        b.append(1)
    # Chunk codes
    for c in [310, 319, 1004]:
        _put16(b, c)
        b.append(1)
        b.append(0xAB)
    var tags = binary_dxf_tags(b)
    assert_true(len(tags) > 40)
    # Invalid codes for MC-DC boundaries.
    for bad_code in [101, 269, 310 - 1, 370 - 1, 482, 1072, -1]:
        if bad_code == 309 or bad_code == 369:
            continue
        var u = _sentinel()
        _put16(u, bad_code if bad_code >= 0 else 0xFFFF)
        _put16(u, 0)
        with assert_raises(contains="has no binary type"):
            _ = binary_dxf_tags(u)
    # Edge cases in _need (negative/short already exercised; test truncated sentinel + R12 marker)
    var short_sent = _sentinel()
    short_sent.resize(10, 0)
    with assert_raises():
        _ = binary_dxf_tags(short_sent)
    assert_equal(tag_integer(DxfTag(90, "42", 1)), 42)
    assert_almost_equal(tag_number(DxfTag(10, "3.5", 1)), 3.5)
    assert_equal(len(dxf_tags("\t0\n\tEOF\n")), 1)


def main() raises:
    with TestScratch():
        TestSuite.discover_tests[__functions_in_module()]().run()
