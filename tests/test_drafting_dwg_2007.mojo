# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""The R2007 header decoder and its compressed streams."""

from extensions.drafting.dwg import parse_dwg_sections
from extensions.drafting.dwg_objects import read_dwg
from extensions.drafting.ids import LINE_ENTITY
from extensions.drafting.dwg_2007 import (
    dwg_r2007_decompress,
    dwg_r2007_header,
    dwg_r2007_payload,
    dwg_r2007_sections,
)
from std.pathlib import Path
from std.testing import TestSuite, assert_equal, assert_raises, assert_true
from tests._drafting_fixtures import sample_path


def test_payload_and_refusals() raises:
    var data = List[UInt8]()
    for index in range(765):
        data.append(UInt8(index & 255))
    var payload = dwg_r2007_payload(data, 3, 239)
    assert_equal(len(payload), 717)
    assert_equal(payload[0], 0)
    assert_equal(payload[1], 3)
    with assert_raises(contains="not valid"):
        _ = dwg_r2007_payload(data, 0, 239)
    with assert_raises(contains="too short"):
        _ = dwg_r2007_payload(List[UInt8](), 3, 239)
    with assert_raises(contains="too short"):
        _ = dwg_r2007_header(List[UInt8]())


def test_literal_stream() raises:
    # Opcode 2 gives a literal length of 10. The ten bytes use the
    # shuffled order of that count: source 9, then 1 to 8, then 0.
    var data: List[UInt8] = [2, 9, 1, 2, 3, 4, 5, 6, 7, 8, 0]
    var out = dwg_r2007_decompress(data, 0, len(data), 10)
    for index in range(10):
        assert_equal(out[index], UInt8(index))
    with assert_raises():
        _ = dwg_r2007_decompress(data, 0, len(data), 11)
    with assert_raises():
        _ = dwg_r2007_decompress(data, 0, 2, 10)


def test_sample_header() raises:
    var path = sample_path("sample_AC1021.dwg")
    if path == "":
        return
    var header = dwg_r2007_header(Path(path).read_bytes())
    assert_equal(len(header), 0x110)
    var size = (
        Int(header[0])
        | (Int(header[1]) << 8)
        | (Int(header[2]) << 16)
        | (Int(header[3]) << 24)
    )
    assert_equal(size, 0x70)
    var file_size = (
        Int(header[8])
        | (Int(header[9]) << 8)
        | (Int(header[10]) << 16)
        | (Int(header[11]) << 24)
    )
    assert_true(file_size > 0x400)


def test_sample_sections() raises:
    var path = sample_path("sample_AC1021.dwg")
    if path == "":
        return
    var data = Path(path).read_bytes()
    var decoded = dwg_r2007_sections(data)
    assert_true(len(decoded.names) >= 4)
    var file = parse_dwg_sections(data)
    var objects = file.find("AcDb:AcDbObjects")
    var handles = file.find("AcDb:Handles")
    var classes = file.find("AcDb:Classes")
    var header = file.find("AcDb:Header")
    assert_true(objects >= 0)
    assert_true(handles >= 0)
    assert_true(classes >= 0)
    assert_true(header >= 0)
    assert_equal(file.sections[objects].data[0], 0xCA)
    assert_equal(file.sections[objects].data[1], 0x0D)
    assert_equal(file.sections[classes].data[0], 0x8D)
    assert_equal(file.sections[header].data[0], 0xCF)
    assert_true(len(file.sections[handles].data) > 16)
    assert_true(len(file.sections[objects].data) > 1000)
    var drawing = read_dwg(path)
    assert_equal(len(drawing.entities), 363)
    assert_true(len(drawing.layers) > 1)
    assert_equal(drawing.skipped, 0)
    var lines = 0
    var matched = False
    for index in range(len(drawing.entities)):
        if drawing.entities[index].kind != LINE_ENTITY:
            continue
        lines += 1
        var a = drawing.entities[index].points[0]
        var b = drawing.entities[index].points[1]
        if (
            abs(a.x - 3.592533998909388) < 1e-9
            and abs(a.y - 1.477241896180196) < 1e-9
            and abs(b.x - 6.863547033979557) < 1e-9
            and abs(b.y - 1.477241896180196) < 1e-9
        ):
            matched = True
    assert_equal(lines, 26)
    assert_true(matched)


def _put_u32_2007(mut b: List[UInt8], at: Int, v: Int):
    for k in range(4):
        b[at + k] = UInt8((v >> (k * 8)) & 0xFF)


def _put_u64_2007(mut b: List[UInt8], at: Int, v: Int):
    _put_u32_2007(b, at, v)
    _put_u32_2007(b, at + 4, 0)


def _rs_encode(data: List[UInt8], factor: Int, data_bytes: Int) -> List[UInt8]:
    var out = List[UInt8](length=factor * 255, fill=0)
    for part in range(factor):
        for i in range(data_bytes):
            var src = part * data_bytes + i
            if src < len(data):
                out[i * factor + part] = data[src]
    return out^


def _sec_entry(
    name: String,
    size: Int,
    encrypted: Int,
    encoding: Int,
    page_id: Int,
    packed: Int,
    unpacked: Int,
) -> List[UInt8]:
    var nb = name.as_bytes()
    var name_bytes = (len(nb) + 1) * 2
    var has_page = 1 if page_id > 0 else 0
    var e = List[UInt8](length=64 + name_bytes + has_page * 56, fill=0)
    _put_u64_2007(e, 0, size)
    _put_u64_2007(e, 0x10, encrypted)
    _put_u64_2007(e, 0x20, name_bytes)
    _put_u64_2007(e, 0x30, encoding)
    _put_u64_2007(e, 0x38, has_page)
    for i in range(len(nb)):
        e[64 + i * 2] = nb[i]
    if has_page != 0:
        var p = 64 + name_bytes
        _put_u64_2007(e, p, 0)
        _put_u64_2007(e, p + 16, page_id)
        _put_u64_2007(e, p + 24, unpacked)
        _put_u64_2007(e, p + 32, packed)
    return e^


def test_synthetic_ac1021() raises:
    var payload: List[UInt8] = [1, 2, 3, 4, 5, 6, 7, 8]
    # Section map: one plain section, one encrypted, one missing page
    var sec_map = List[UInt8]()
    sec_map.extend(
        _sec_entry("Plain", len(payload), 0, 1, 2, len(payload), len(payload))
    )
    sec_map.extend(_sec_entry("Enc", 8, 1, 1, 0, 0, 0))
    sec_map.extend(_sec_entry("Miss", 8, 0, 1, 77, 8, 8))
    # Page map: gap(-99) = 255 (covers page map itself), id 1 = 510 (sec_map, 2 RS blocks), id 2 = 255 (Plain)
    var page_map = List[UInt8](length=48, fill=0)
    _put_u64_2007(page_map, 0, 255)
    _put_u32_2007(page_map, 8, 0xFFFFFF9D)
    _put_u32_2007(page_map, 12, 0xFFFFFFFF)
    _put_u64_2007(page_map, 16, 510)
    _put_u64_2007(page_map, 24, 1)
    _put_u64_2007(page_map, 32, 255)
    _put_u64_2007(page_map, 40, 2)

    var hdr = List[UInt8](length=0x110, fill=0)
    _put_u64_2007(hdr, 0x18, 1)
    _put_u64_2007(hdr, 0x38, 0)
    _put_u64_2007(hdr, 0x50, len(page_map))
    _put_u64_2007(hdr, 0x58, len(page_map))
    _put_u64_2007(hdr, 0xB0, len(sec_map))
    _put_u64_2007(hdr, 0xC0, 1)
    _put_u64_2007(hdr, 0xC8, len(sec_map))
    _put_u64_2007(hdr, 0xD8, 1)

    var decoded = List[UInt8](length=3 * 239, fill=0)
    _put_u32_2007(decoded, 0x18, 0x100000000 - 0x110)
    for i in range(0x110):
        decoded[0x20 + i] = hdr[i]

    var file = List[UInt8](length=0x480, fill=0)
    var magic = String("AC1021").as_bytes()
    for i in range(6):
        file[i] = magic[i]
    file[11] = 2
    var hdr_rs = _rs_encode(decoded, 3, 239)
    for i in range(len(hdr_rs)):
        file[0x80 + i] = hdr_rs[i]
    file.extend(_rs_encode(page_map, 1, 239))
    file.extend(_rs_encode(sec_map, 2, 239))
    file.extend(_rs_encode(payload, 1, 251))

    var h = dwg_r2007_header(file)
    assert_equal(len(h), 0x110)
    var secs = dwg_r2007_sections(file)
    assert_equal(len(secs.names), 1)
    assert_equal(secs.names[0], "Plain")
    assert_equal(len(secs.unread), 2)
    # Also exercise dwg.mojo AC1021 dispatch (lines 512-520)
    var parsed = parse_dwg_sections(file)
    assert_equal(parsed.find("Plain"), 0)
    assert_equal(len(parsed.unread), 2)


def _make_ac1021_raw(
    page_map: List[UInt8],
    sec_map: List[UInt8],
    payload: List[UInt8],
    sec_map_blocks: Int = 1,
    sec_id: Int = 1,
    hdr_packed: Int = 0x100000000 - 0x110,
    hdr_size: Int = 0x110,
    page_map_at: Int = 0,
    page_map_packed: Int = -1,
    sec_map_packed: Int = -1,
) -> List[UInt8]:
    var pm_p = len(page_map) if page_map_packed < 0 else page_map_packed
    var sm_p = len(sec_map) if sec_map_packed < 0 else sec_map_packed
    var hdr = List[UInt8](length=0x110, fill=0)
    _put_u64_2007(hdr, 0x18, 1)
    _put_u64_2007(hdr, 0x38, page_map_at)
    _put_u64_2007(hdr, 0x50, pm_p)
    _put_u64_2007(hdr, 0x58, len(page_map))
    _put_u64_2007(hdr, 0xB0, sm_p)
    _put_u64_2007(hdr, 0xC0, sec_id)
    _put_u64_2007(hdr, 0xC8, len(sec_map))
    _put_u64_2007(hdr, 0xD8, 1)
    var decoded = List[UInt8](length=3 * 239, fill=0)
    _put_u32_2007(decoded, 0x18, hdr_packed)
    for i in range(len(hdr) if len(hdr) < hdr_size else hdr_size):
        decoded[0x20 + i] = hdr[i]
    var file = List[UInt8](length=0x480, fill=0)
    var magic = String("AC1021").as_bytes()
    for i in range(6):
        file[i] = magic[i]
    file[11] = 2
    var hdr_rs = _rs_encode(decoded, 3, 239)
    for i in range(len(hdr_rs)):
        file[0x80 + i] = hdr_rs[i]
    if len(page_map) > 0:
        file.extend(_rs_encode(page_map, 1, 239))
    if len(sec_map) > 0:
        file.extend(_rs_encode(sec_map, sec_map_blocks, 239))
    if len(payload) > 0:
        file.extend(_rs_encode(payload, 1, 251))
    return file^


def test_dwg_2007_full_coverage() raises:
    # _need negative args & dwg_r2007_payload bad data_bytes
    var d10: List[UInt8] = [2, 9, 1, 2, 3, 4, 5, 6, 7, 8, 0]
    with assert_raises():
        _ = dwg_r2007_decompress(d10, -1, 1, 1)
    with assert_raises():
        _ = dwg_r2007_decompress(d10, 0, -1, 1)
    with assert_raises():
        _ = dwg_r2007_decompress(d10, 0, 99, 1)
    with assert_raises():
        _ = dwg_r2007_payload(List[UInt8](length=255, fill=0), 1, 0)
    with assert_raises():
        _ = dwg_r2007_payload(List[UInt8](length=255, fill=0), 1, 256)

    # _literal_length: 0x0F (extra 1 byte), 0x0F + 0xFF + 0xFFFF + 0x0001
    # Opcode 0x20 -> 2-byte skip + (byte & 7)
    var lit2: List[UInt8] = [0x20, 0, 0, 2, 0xAA, 0xBB]
    assert_equal(len(dwg_r2007_decompress(lit2, 0, len(lit2), 2)), 2)
    var b20: List[UInt8] = [0x20, 0]
    with assert_raises():
        _ = dwg_r2007_decompress(b20, 0, 2, 1)
    # 0x0F extra 1 byte: length = 23 + 1 = 24
    var lit24: List[UInt8] = [0x0F, 1]
    for i in range(24):
        lit24.append(UInt8(i))
    assert_equal(len(dwg_r2007_decompress(lit24, 0, len(lit24), 24)), 24)
    # Literal run > 32 bytes (exercises take == 32 loop)
    var lit40: List[UInt8] = [0x0F, 17]
    for i in range(40):
        lit40.append(UInt8(i))
    assert_equal(len(dwg_r2007_decompress(lit40, 0, len(lit40), 40)), 40)
    # Truncated _literal_length cases
    var b0f: List[UInt8] = [0x0F]
    with assert_raises():
        _ = dwg_r2007_decompress(b0f, 0, 1, 1)
    var b0f_tr: List[UInt8] = [0x0F, 0xFF, 0x01, 0x00]
    with assert_raises():
        _ = dwg_r2007_decompress(b0f_tr, 0, 3, 1)
    # Truncated length == 0 second opcode & valid length == 0 second opcode
    var b20_z: List[UInt8] = [0x20, 0, 0, 0]
    with assert_raises():
        _ = dwg_r2007_decompress(b20_z, 0, 4, 1)
    var b20_ok: List[UInt8] = [0x20, 0, 0, 0, 2, 9, 1, 2, 3, 4, 5, 6, 7, 8, 0]
    assert_equal(len(dwg_r2007_decompress(b20_ok, 0, len(b20_ok), 10)), 10)
    # pending set right when at == end
    var s_pe: List[UInt8] = [12]
    for i in range(20):
        s_pe.append(UInt8(i + 1))
    s_pe.extend([0x30, 0x00, 0xF3])
    with assert_raises():
        _ = dwg_r2007_decompress(s_pe, 0, len(s_pe), 30)
    # 0x0F + 0xFF + 0x0001 (extra != 0xFFFF exits loop; short buffer raises after exercising loop)
    var b0f_e1: List[UInt8] = [0x0F, 0xFF, 0x01, 0x00]
    with assert_raises():
        _ = dwg_r2007_decompress(b0f_e1, 0, 4, 1)
    var b0f_e2: List[UInt8] = [0x0F, 0xFF, 0xFF, 0xFF, 0x01, 0x00]
    with assert_raises():
        _ = dwg_r2007_decompress(b0f_e2, 0, 6, 1)

    # All copy opcodes (hi=0, hi=1, hi=2 plain & bit8, hi>=3) + pending + bad offset + lit==0 branches
    # Seed 20 literal bytes: [0x0C, 20 bytes] (opcode 12 -> len 20)
    var seed: List[UInt8] = [12]
    for i in range(20):
        seed.append(UInt8(i + 1))
    # hi=3 (0x30): len=3, off=(0)+(0)+1=1, lit=0 -> then next opcode 0x01 (lit=9)
    var s_hi3 = seed.copy()
    s_hi3.extend([0x30, 0x00, 0x01])
    for i in range(9):
        s_hi3.append(UInt8(i))
    assert_equal(len(dwg_r2007_decompress(s_hi3, 0, len(s_hi3), 32)), 32)
    # hi=3 with pending opcode (0xF3 -> pending=3 -> hi=0, len=22, off=1) and direct opcode (0x30)
    var s_pend = seed.copy()
    s_pend.extend([0x30, 0x00, 0xF3, 0x00, 0x00])
    assert_equal(len(dwg_r2007_decompress(s_pend, 0, len(s_pend), 45)), 45)
    var s_pend2 = seed.copy()
    s_pend2.extend([0x30, 0x00, 0x30, 0x00])
    assert_equal(len(dwg_r2007_decompress(s_pend2, 0, len(s_pend2), 26)), 26)
    # hi=3 with lit > 0
    var s_lit = seed.copy()
    s_lit.extend([0x30, 0x01, 0xAA])
    assert_equal(len(dwg_r2007_decompress(s_lit, 0, len(s_lit), 24)), 24)
    # hi=0 (0x00, low=0, opcode=0x01 -> len=19, off=1, lit=1)
    var s_hi0 = seed.copy()
    s_hi0.extend([0x00, 0x00, 0x01, 0xAA])
    assert_equal(len(dwg_r2007_decompress(s_hi0, 0, len(s_hi0), 40)), 40)
    # hi=1 (0x10, low=0, opcode=0x01 -> len=3, off=1, lit=1)
    var s_hi1 = seed.copy()
    s_hi1.extend([0x10, 0x00, 0x01, 0xAA])
    assert_equal(len(dwg_r2007_decompress(s_hi1, 0, len(s_hi1), 24)), 24)
    # hi=2 plain (0x21, off=1,0, opcode=0x01 -> len=1, off=1, lit=1)
    var s_hi2a = seed.copy()
    s_hi2a.extend([0x21, 0x01, 0x00, 0x01, 0xAA])
    assert_equal(len(dwg_r2007_decompress(s_hi2a, 0, len(s_hi2a), 22)), 22)
    # hi=2 bit8 (0x29, off=0,0, len_lo=0, opcode=0x01 -> len=257, off=1, lit=1)
    var s_hi2b = seed.copy()
    s_hi2b.extend([0x29, 0x00, 0x00, 0x00, 0x01, 0xAA])
    assert_equal(len(dwg_r2007_decompress(s_hi2b, 0, len(s_hi2b), 278)), 278)
    # Truncated copy opcodes & bad offset
    for bad_op in [0x00, 0x10, 0x20, 0x21, 0x29, 0x30]:
        var tr = seed.copy()
        tr.append(UInt8(bad_op))
        with assert_raises():
            _ = dwg_r2007_decompress(tr, 0, len(tr), 25)
    var tr2 = seed.copy()
    tr2.extend([0x21, 0x01, 0x00])
    with assert_raises():
        _ = dwg_r2007_decompress(tr2, 0, len(tr2), 25)
    var tr3 = seed.copy()
    tr3.extend([0x29, 0x00, 0x00])
    with assert_raises():
        _ = dwg_r2007_decompress(tr3, 0, len(tr3), 25)
    # offset == 0 (hi=2 plain with off=0) -> invalid
    var bad_off = seed.copy()
    bad_off.extend([0x21, 0x00, 0x00, 0x00])
    with assert_raises():
        _ = dwg_r2007_decompress(bad_off, 0, len(bad_off), 25)
    # offset > len(out)
    var far_off = seed.copy()
    far_off.extend([0x3F, 0xF8])
    with assert_raises():
        _ = dwg_r2007_decompress(far_off, 0, len(far_off), 25)
    # length == 0 (hi=2 plain with len=0) -> invalid
    var zero_len = seed.copy()
    zero_len.extend([0x20, 0x01, 0x00, 0x00])
    with assert_raises():
        _ = dwg_r2007_decompress(zero_len, 0, len(zero_len), 25)

    # Empty section map (exercises dwg.mojo lines 513 & 518 False!)
    var pm_empty = List[UInt8](length=32, fill=0)
    _put_u64_2007(pm_empty, 0, 255)
    _put_u32_2007(pm_empty, 8, 0xFFFFFF9D)
    _put_u32_2007(pm_empty, 12, 0xFFFFFFFF)
    _put_u64_2007(pm_empty, 16, 255)
    _put_u64_2007(pm_empty, 24, 1)
    var empty_sm = List[UInt8](length=16, fill=0)
    var f_empty = _make_ac1021_raw(pm_empty, empty_sm, List[UInt8]())
    var pe = parse_dwg_sections(f_empty)
    assert_equal(len(pe.sections), 0)
    assert_equal(len(pe.unread), 0)

    # Missing section map page
    with assert_raises():
        _ = dwg_r2007_sections(
            _make_ac1021_raw(pm_empty, empty_sm, List[UInt8](), sec_id=55)
        )
    # Invalid page number in page_map (high == 1)
    var pm_bad = List[UInt8](length=16, fill=0)
    _put_u64_2007(pm_bad, 0, 255)
    _put_u32_2007(pm_bad, 12, 1)
    with assert_raises():
        _ = dwg_r2007_sections(
            _make_ac1021_raw(pm_bad, empty_sm, List[UInt8]())
        )
    # Invalid negative page_id (high == 0xFFFFFFFF, low < 0x80000000)
    _put_u32_2007(pm_bad, 8, 1)
    _put_u32_2007(pm_bad, 12, 0xFFFFFFFF)
    with assert_raises():
        _ = dwg_r2007_sections(
            _make_ac1021_raw(pm_bad, empty_sm, List[UInt8]())
        )
    # _u64 high >= 0x40000000
    var pm_huge = List[UInt8](length=16, fill=0)
    _put_u32_2007(pm_huge, 4, 0x40000000)
    with assert_raises():
        _ = dwg_r2007_sections(
            _make_ac1021_raw(pm_huge, empty_sm, List[UInt8]())
        )
    # Compressed header (hdr_packed = 11) and short uncompressed header (0x100)
    with assert_raises():
        _ = dwg_r2007_header(
            _make_ac1021_raw(pm_empty, empty_sm, List[UInt8](), hdr_packed=11)
        )
    with assert_raises():
        _ = dwg_r2007_header(
            _make_ac1021_raw(
                pm_empty,
                empty_sm,
                List[UInt8](),
                hdr_packed=0x100000000 - 0x100,
            )
        )
    # Invalid system page sizes: packed == 0, unpacked == 0, factor == 0, unpacked > 8MB
    with assert_raises():
        _ = dwg_r2007_sections(
            _make_ac1021_raw(
                pm_empty, empty_sm, List[UInt8](), page_map_packed=4
            )
        )
    with assert_raises():
        _ = dwg_r2007_sections(
            _make_ac1021_raw(
                pm_empty, empty_sm, List[UInt8](), page_map_packed=0
            )
        )
    var pm_zlen = List[UInt8]()
    with assert_raises():
        _ = dwg_r2007_sections(
            _make_ac1021_raw(
                pm_zlen, empty_sm, List[UInt8](), page_map_packed=8
            )
        )
    var bad_hdr_f = _make_ac1021_raw(pm_empty, empty_sm, List[UInt8]())
    # Set factor (0x18) = 0 in hdr (with valid packed/unpacked so cond 2 is reached)
    var hdr_f0 = List[UInt8](length=0x110, fill=0)
    _put_u64_2007(hdr_f0, 0x18, 0)
    _put_u64_2007(hdr_f0, 0x50, 8)
    _put_u64_2007(hdr_f0, 0x58, 8)
    var dec_f0 = List[UInt8](length=3 * 239, fill=0)
    _put_u32_2007(dec_f0, 0x18, 0x100000000 - 0x110)
    for i in range(0x110):
        dec_f0[0x20 + i] = hdr_f0[i]
    var rs_f0 = _rs_encode(dec_f0, 3, 239)
    for i in range(len(rs_f0)):
        bad_hdr_f[0x80 + i] = rs_f0[i]
    with assert_raises():
        _ = dwg_r2007_sections(bad_hdr_f)
    # unpacked > 8MB
    var hdr_big = List[UInt8](length=0x110, fill=0)
    _put_u64_2007(hdr_big, 0x18, 1)
    _put_u64_2007(hdr_big, 0x50, 8)
    _put_u64_2007(hdr_big, 0x58, 9000000)
    var dec_big = List[UInt8](length=3 * 239, fill=0)
    _put_u32_2007(dec_big, 0x18, 0x100000000 - 0x110)
    for i in range(0x110):
        dec_big[0x20 + i] = hdr_big[i]
    var rs_big = _rs_encode(dec_big, 3, 239)
    for i in range(len(rs_big)):
        bad_hdr_f[0x80 + i] = rs_big[i]
    with assert_raises():
        _ = dwg_r2007_sections(bad_hdr_f)
    # Truncated section map description (name_size & pages > 100000) & page list & non-ASCII name
    var sm_bad_name = _sec_entry("A", 8, 0, 1, 0, 0, 0)
    _put_u64_2007(sm_bad_name, 0x20, 999)
    with assert_raises():
        _ = dwg_r2007_sections(
            _make_ac1021_raw(pm_empty, sm_bad_name, List[UInt8]())
        )
    var sm_many_pages = _sec_entry("A", 8, 0, 1, 0, 0, 0)
    _put_u64_2007(sm_many_pages, 0x38, 100001)
    with assert_raises():
        _ = dwg_r2007_sections(
            _make_ac1021_raw(pm_empty, sm_many_pages, List[UInt8]())
        )
    var sm_bad_pages = _sec_entry("A", 8, 0, 1, 2, 8, 8)
    _put_u64_2007(sm_bad_pages, 0x38, 10)
    with assert_raises():
        _ = dwg_r2007_sections(
            _make_ac1021_raw(pm_empty, sm_bad_pages, List[UInt8]())
        )
    var sm_nonascii = _sec_entry("A", 8, 0, 1, 0, 0, 0)
    sm_nonascii[64] = 0
    sm_nonascii[65] = 1
    with assert_raises():
        _ = dwg_r2007_sections(
            _make_ac1021_raw(pm_empty, sm_nonascii, List[UInt8]())
        )
    # Empty UTF-16 name (size=0) & odd UTF-16 name (size=1) & huge section size & pages==0
    var sm_odd = List[UInt8](length=65, fill=0)
    _put_u64_2007(sm_odd, 0x20, 1)
    var r_odd = dwg_r2007_sections(
        _make_ac1021_raw(pm_empty, sm_odd, List[UInt8]())
    )
    assert_equal(len(r_odd.unread), 1)
    var pm_data = List[UInt8](length=48, fill=0)
    _put_u64_2007(pm_data, 0, 255)
    _put_u32_2007(pm_data, 8, 0xFFFFFF9D)
    _put_u32_2007(pm_data, 12, 0xFFFFFFFF)
    _put_u64_2007(pm_data, 16, 1275)
    _put_u64_2007(pm_data, 24, 1)
    _put_u64_2007(pm_data, 32, 255)
    _put_u64_2007(pm_data, 40, 2)
    var sm_mix = List[UInt8]()
    # size == 0 -> unread
    sm_mix.extend(_sec_entry("Zero", 0, 0, 1, 0, 0, 0))
    # size > 0 with pages == 0 -> unread (covers dwg_2007:992 False)
    sm_mix.extend(_sec_entry("NoP", 8, 0, 1, 0, 0, 0))
    # gap page_offset > 0 & len(body) < size
    var sm_gap = _sec_entry("Gap", 20, 0, 1, 2, 4, 4)
    _put_u64_2007(sm_gap, 64 + 8, 4)
    sm_mix.extend(sm_gap^)
    # encoding == 4 (interleaved 1 block) + truly compressed data page (packed=25 < unpacked=40)
    sm_mix.extend(_sec_entry("Comp4", 40, 0, 4, 2, len(s_hi0), 40))
    # 1-page section where unpacked (40) > size (10) (covers dwg_2007:1011 False)
    sm_mix.extend(_sec_entry("Over", 10, 0, 1, 2, len(s_hi0), 40))
    # invalid data page (unpacked == 0, packed == 0, unpacked > 8MB)
    sm_mix.extend(_sec_entry("BadU0", 8, 0, 1, 2, 8, 0))
    sm_mix.extend(_sec_entry("BadP0", 8, 0, 1, 2, 0, 8))
    sm_mix.extend(_sec_entry("BadUB", 8, 0, 1, 2, 8, 9000000))
    var sm_huge = _sec_entry("Huge", 65 * 1024 * 1024, 0, 1, 0, 0, 0)
    sm_mix.extend(sm_huge^)
    var f_mix = _make_ac1021_raw(pm_data, sm_mix, s_hi0, sec_map_blocks=5)
    var res_mix = dwg_r2007_sections(f_mix)
    assert_equal(len(res_mix.names), 2)
    assert_equal(res_mix.names[0], "Comp4")
    assert_equal(len(res_mix.unread), 7)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
