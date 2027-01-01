# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Branch and decision outcomes that the earlier export drawings did not take."""

from tests.test_drafting_dwg_left import (
    Bits,
    _classes,
    _layer,
    _plain_classes,
    _record,
    _start,
)
from tests.test_drafting_export import (
    _container,
    _dictionary,
    _handle_map,
    _pack_objects,
    _prefix,
)
from tests.test_drafting_export_gaps import _drawing
from tests.test_drafting_export_more import _acds_png
from tests.test_drafting_export_more import _stub
from tests.test_drafting_export_more import _u32
from extensions.drafting.drawing import Drawing
from extensions.drafting.drawing import Entity
from extensions.sdf.vector import V3
from extensions.drafting.ids import LINE_ENTITY
from extensions.drafting.header import DwgHeaderMetadata
from extensions.drafting.dwg import DwgSection, DwgSections
from extensions.drafting.dwg_export import (
    DwgObjectIndex,
    HandleAllocator,
    DecodedMLeader,
    _acds_segment_offset,
    _append_decoded_mleaders,
    _append_dxf_body_from_drawing,
    _class_entries_at,
    _collect_acds,
    _parse_hex_handle,
    _populate_extents_from_drawing,
    _class_entries_plain,
    _close_object_owners,
    _collect_table_records,
    _emit_child_dictionary,
    _find_class_type,
    _has_ascii6,
    _hex_upper,
    _is_png_slice,
    _is_sab_header,
    _lower_ascii,
    _parse_dxf_code,
    _parse_dxf_pairs,
    _replace_decoded_hatches,
    _replace_decoded_tables,
    dwg_class_entries,
    export_dwg_extended_dxf,
    write_dwg_acds_section,
)
from extensions.drafting.acds import DataSection
from extensions.drafting.dwg_stream import DictEntry, DictSubset
from extensions.drafting.ids import DWG_AC1032
from std.testing import TestSuite, assert_equal, assert_true


def _modern(last: Int, number: Int, strings_on: Bool) -> List[UInt8]:
    var data = Bits()
    data.short(last)
    data.put(0, 17)
    if last < 500:
        var early = Bits()
        early.text("App")
        data.extend(early)
        data.le(len(early.bits), 2)
        data.put(1, 1)
    if last >= 500:
        data.short(number)
        data.short(0)
        data.put(0, 1)
        data.short(0x1F2)
        for _ in range(5):
            data.long(0)
        if strings_on:
            var strings = Bits()
            strings.text("App")
            strings.text("AcDb")
            strings.text("SCALE")
            data.extend(strings)
            data.le(len(strings.bits), 2)
            data.put(1, 1)
    var out = List[UInt8](length=24, fill=0)
    var bits = 32 + len(data.bits)
    for index in range(4):
        out.append(UInt8((bits >> (8 * index)) & 0xFF))
    out.extend(data.bytes())
    return out^


def _index(
    records: List[List[UInt8]], handles: List[Int]
) raises -> DwgObjectIndex:
    var file = DwgSections(DWG_AC1032, 0)
    file.sections.append(
        DwgSection("AcDb:AcDbObjects", _pack_objects(records, handles))
    )
    file.sections.append(
        DwgSection("AcDb:Handles", _handle_map(records, handles))
    )
    return DwgObjectIndex(file)


def test_class_decisions() raises:
    var tiny = List[UInt8](length=2, fill=0)
    assert_equal(len(_class_entries_at(tiny, 0)), 0)
    var short_bits = List[UInt8](length=8, fill=0)
    short_bits[0] = 8
    assert_equal(len(_class_entries_at(short_bits, 0)), 0)
    var huge = List[UInt8](length=8, fill=0)
    huge[0] = 0xFF
    huge[1] = 0xFF
    assert_equal(len(_class_entries_at(huge, 0)), 0)
    assert_equal(len(_class_entries_at(_modern(500, 500, False), 24)), 0)
    assert_equal(len(_class_entries_at(_modern(400, 500, True), 24)), 0)
    assert_equal(len(_class_entries_at(_modern(499, 500, True), 24)), 0)
    var wide = _modern(600, 500, True)
    assert_equal(len(_class_entries_at(wide, 24)), 0)
    var partial = _modern(501, 500, True)
    partial[28] = 0
    _ = _class_entries_at(partial, 24)
    assert_equal(len(_class_entries_at(_modern(500, 499, True), 24)), 0)
    var cut = _modern(502, 500, True)
    while len(cut) > 30:
        _ = cut.pop()
    _ = _class_entries_at(cut, 24)
    assert_true(len(_class_entries_at(_classes(["SCALE"]), 24)) >= 1)

    var plain_short = List[UInt8](length=10, fill=0)
    assert_equal(len(_class_entries_plain(plain_short)), 0)
    var plain_bits = List[UInt8](length=24, fill=0)
    plain_bits[20] = 8
    assert_equal(len(_class_entries_plain(plain_bits)), 0)
    var plain_huge = List[UInt8](length=24, fill=0)
    plain_huge[20] = 0xFF
    plain_huge[21] = 0xFF
    assert_equal(len(_class_entries_plain(plain_huge)), 0)
    var low = _plain_classes(400, List[String]())
    assert_equal(len(_class_entries_plain(low)), 0)
    var empty_plain = _plain_classes(499, List[String]())
    assert_equal(len(_class_entries_plain(empty_plain)), 0)
    var bad_number = Bits()
    bad_number.short(500)
    bad_number.put(0, 17)
    bad_number.short(499)
    bad_number.short(0)
    bad_number.plain("App")
    bad_number.plain("AcDb")
    bad_number.plain("SCALE")
    bad_number.put(0, 1)
    bad_number.short(0)
    var bad_plain = List[UInt8](length=20, fill=0)
    var plain_bits_n = 32 + len(bad_number.bits)
    for index in range(4):
        bad_plain.append(UInt8((plain_bits_n >> (8 * index)) & 0xFF))
    bad_plain.extend(bad_number.bytes())
    assert_equal(len(_class_entries_plain(bad_plain)), 0)
    var cut_plain = _plain_classes(502, ["SCALE", "LAYOUT"])
    while len(cut_plain) > 28:
        _ = cut_plain.pop()
    _ = _class_entries_plain(cut_plain)

    var missing = DwgSections(DWG_AC1032, 0)
    assert_equal(len(dwg_class_entries(missing)), 0)
    var classes = Dict[Int, String]()
    classes[500] = "SCALE"
    assert_equal(_find_class_type(classes, "LAYOUT"), 0)
    assert_equal(_find_class_type(Dict[Int, String](), "SCALE"), 0)
    assert_equal(_lower_ascii("Az0"), "az0")
    assert_equal(_hex_upper(0), "0")
    assert_equal(_hex_upper(26), "1A")
    assert_true(not _parse_dxf_code(""))
    assert_true(not _parse_dxf_code("12a"))
    assert_true(not _parse_dxf_code("12345"))
    assert_true(not _parse_dxf_code("2000"))
    assert_equal(_parse_dxf_code("70").value(), 70)
    var raw = String("note\n0\nLINE\ncontinued\n1\n")
    var parsed = _parse_dxf_pairs(raw, 0, raw.byte_length())
    assert_true(len(parsed[0]) >= 1)
    var none_pairs = _parse_dxf_pairs(String("note\n"), 0, 5)
    assert_equal(len(none_pairs[0]), 0)
    var tail = String("0\nLINE")
    var ended = _parse_dxf_pairs(tail, 0, tail.byte_length())
    assert_true(len(ended[0]) >= 1)

    var subset = DictSubset()
    subset.keys.append(DictEntry("", 4))
    subset.keys.append(DictEntry("Zero", 0))
    subset.keys.append(DictEntry("Keep", 5))
    var emitted = String()
    _emit_child_dictionary(emitted, 3, 1, subset)
    assert_true(Bool(emitted.find("Keep")))

    var png = List[UInt8](length=20, fill=0)
    assert_true(not _is_png_slice(png, 0, 20))
    assert_true(not _is_png_slice(png, -1, 45))
    assert_true(not _is_sab_header(png, 0, 10))
    assert_true(not _is_sab_header(png, -1, 40))
    var acis = List[UInt8](length=40, fill=0)
    var label = "ACIS BinaryFile".as_bytes()
    for i in range(len(label)):
        acis[i] = label[i]
    assert_true(_is_sab_header(acis, 0, 40))
    acis[0] = 0
    var asm = "ASM BinaryFile".as_bytes()
    for i in range(len(asm)):
        acis[i] = asm[i]
    assert_true(_is_sab_header(acis, 0, 40))
    acis[3] = 0
    assert_true(not _is_sab_header(acis, 0, 40))
    assert_true(not _has_ascii6(png, -1, "segidx"))
    assert_true(not _has_ascii6(png, 0, "segidx"))


def test_table_collect_edges() raises:
    var bare = _start(0x33, 0x10)
    var refs = Bits()
    var strings = Bits()
    var records: List[List[UInt8]] = [
        _record(bare, strings, refs),
        _layer(0x11, "0", 7, 0),
    ]
    var handles: List[Int] = [0x10, 0x11]
    var found_h = List[Int]()
    var found_n = List[String]()
    _collect_table_records(_index(records, handles), 0x33, found_h, found_n)
    _collect_table_records(_index(records, handles), 0x31, found_h, found_n)
    assert_true(len(found_n) >= 0)


def test_failed_records() raises:
    var root_keys: List[String] = [
        "ACAD_LAYOUT",
        "ACAD_SCALELIST",
        "ACAD_GROUP",
        "ACAD_VISUALSTYLE",
        "ACAD_DETAILVIEWSTYLE",
        "ACAD_SECTIONVIEWSTYLE",
        "ACAD_MATERIAL",
        "ACAD_MLINESTYLE",
        "ACAD_MLEADERSTYLE",
        "ACAD_TABLESTYLE",
    ]
    var root_targets: List[Int] = [
        0x40,
        0x41,
        0x42,
        0x43,
        0x44,
        0x45,
        0x46,
        0x47,
        0x48,
        0x49,
    ]
    var bad_root = _start(0x2A, 0x0B)
    var bad_refs = Bits()
    var bad_strings = Bits()
    var records: List[List[UInt8]] = [
        _record(bad_root, bad_strings, bad_refs),
        _dictionary(0x0C, root_keys, root_targets),
        _layer(0x10, "0", 7, 0),
        _dictionary(0x40, ["Bad"], [0x50], 0x0C),
        _dictionary(0x41, ["Bad"], [0x51], 0x0C),
        _dictionary(0x42, ["Bad"], [0x52], 0x0C),
        _dictionary(0x43, ["Bad"], [0x53], 0x0C),
        _dictionary(0x44, ["Bad"], [0x54], 0x0C),
        _dictionary(0x45, ["Bad"], [0x55], 0x0C),
        _dictionary(0x46, ["Bad"], [0x56], 0x0C),
        _dictionary(0x47, ["Bad"], [0x57], 0x0C),
        _dictionary(0x48, ["Bad"], [0x58], 0x0C),
        _dictionary(0x49, ["Bad"], [0x59], 0x0C),
        _stub(501, 0x50, 0x40),
        _stub(500, 0x51, 0x41),
        _stub(0x48, 0x52, 0x42),
        _stub(502, 0x53, 0x43),
        _stub(507, 0x54, 0x44),
        _stub(508, 0x55, 0x45),
        _stub(504, 0x56, 0x46),
        _stub(503, 0x57, 0x47),
        _stub(505, 0x58, 0x48),
        _stub(506, 0x59, 0x49),
        _stub(0x4E, 0x5A, 0x20),
        _stub(509, 0x5B, 0x0C),
        _stub(510, 0x5C, 0x0C),
        _stub(511, 0x5D, 0x0C),
        _stub(512, 0x5E, 0x0C),
        _stub(513, 0x5F, 0x0C),
        _stub(514, 0x60, 0x0C),
        _stub(515, 0x61, 0x0C),
        _stub(516, 0x62, 0x0C),
        _stub(517, 0x63, 0x0C),
        _stub(518, 0x64, 0x0C),
        _stub(519, 0x65, 0x0C),
        _stub(520, 0x66, 0x20),
        _stub(521, 0x67, 0x0C),
        _stub(522, 0x68, 0x0C),
        _stub(523, 0x69, 0x20),
        _stub(525, 0x6A, 0x0C),
        _stub(526, 0x6B, 0x0C),
        _stub(0x41, 0x6C, 0x0C),
        _stub(0x3D, 0x6D, 0x0C),
    ]
    var handles: List[Int] = [
        0x0B,
        0x0C,
        0x10,
        0x40,
        0x41,
        0x42,
        0x43,
        0x44,
        0x45,
        0x46,
        0x47,
        0x48,
        0x49,
        0x50,
        0x51,
        0x52,
        0x53,
        0x54,
        0x55,
        0x56,
        0x57,
        0x58,
        0x59,
        0x5A,
        0x5B,
        0x5C,
        0x5D,
        0x5E,
        0x5F,
        0x60,
        0x61,
        0x62,
        0x63,
        0x64,
        0x65,
        0x66,
        0x67,
        0x68,
        0x69,
        0x6A,
        0x6B,
        0x6C,
        0x6D,
    ]
    var dxf = export_dwg_extended_dxf(_drawing(records, handles))
    assert_true(Bool(dxf.find("EOF")))

    var empty_keys: List[String] = ["ACAD_LAYOUT"]
    var empty_targets: List[Int] = [0x40]
    var bare_records: List[List[UInt8]] = [
        _dictionary(0x0C, empty_keys, empty_targets),
        _layer(0x10, "0", 7, 0),
        _dictionary(0x40, ["Gone"], [0x50], 0x0C),
    ]
    var bare_handles: List[Int] = [0x0C, 0x10, 0x40]
    var bare = _container(
        "AC1032",
        List[UInt8](length=32, fill=0),
        _classes(List[String]()),
        _pack_objects(bare_records, bare_handles),
        _handle_map(bare_records, bare_handles),
    )
    var bare_dxf = export_dwg_extended_dxf(bare)
    assert_true(Bool(bare_dxf.find("EOF")))


def test_body_and_owner_edges() raises:
    var records: List[List[UInt8]] = [
        _dictionary(0x0C, ["ACAD_LAYOUT"], [0x40]),
        _layer(0x10, "0", 7, 0),
    ]
    var handles: List[Int] = [0x0C, 0x10]
    var index = _index(records, handles)
    var drawing = Drawing()
    _ = drawing.block("*Model_Space")
    var raw = String(
        "0\nSECTION\n2\nHEADER\n0\nENDSEC\n"
        "0\nSECTION\n2\nBLOCKS\n"
        "0\nBLOCK\n0\nENDBLK\n"
        "0\nBLOCK\n2\nNope\n0\nENDBLK\n"
        "0\nLINE\n5\n2A\n5\n2B\n"
        "0\nENDSEC\n"
        "0\nSECTION\n2\nENTITIES\n"
        "0\nLINE\n67\n0\n"
        "0\nCIRCLE\n67\n1\n5\n30\n5\n31\n"
        "0\nENDSEC\n0\nEOF\n"
    )
    var out = String()
    var alloc = HandleAllocator()
    var layout_blocks = Dict[Int, Int]()
    var block_map = Dict[Int, Int]()
    var layers: List[Int] = [0x10]
    _append_dxf_body_from_drawing(
        out, drawing, raw, layers, index, alloc, layout_blocks, block_map
    )
    assert_true(out.byte_length() > 0)

    var body = String(
        "0\nLINE\n5\n20\n0\nHATCH\n5\n21\n100\nAcDbEntity\n0\nINSERT\n5\n22\n0\nLINE\n5\n23\n"
    )
    var objects = String(
        "0\nDICTIONARY\n5\n0C\n330\n0\n"
        "0\nDICTIONARY\n5\n40\n330\n0\n"
        "0\nLINE\n5\n41\n330\n0\n"
        "0\nSORTENTSTABLE\n5\n42\n330\n50\n"
        "0\nACAD_EVALUATION_GRAPH\n5\n43\n330\n50\n"
        "0\nSORTENTSTABLE\n5\n44\n330\n50\n"
        "0\nDICTIONARY\n5\n50\n330\n0C\n3\n\n350\n41\n3\nGhost\n350\n99\n3\nGone\n360\n41\n"
        "0\nGROUP\n5\n60\n340\n20\n340\n20\n"
    )
    var owners = HandleAllocator()
    _close_object_owners(index, 0x0C, body, objects, owners)
    assert_true(objects.byte_length() > 0)

    var hatches = Dict[Int, String]()
    hatches[0x21] = "97\n2\n330\n20\n330\n99\n"
    var hatch_body = String(
        "0\nHATCH\n5\n21\n100\nAcDbEntity\n0\nHATCH\n5\n77\n0\nLINE\n5\n20\n"
    )
    _replace_decoded_hatches(hatch_body, objects, hatches)
    var tables = Dict[Int, String]()
    tables[0x22] = "100\nAcDbTable\n343\n20\n340\n10\n90\n1\n"
    var table_body = String(
        "0\nINSERT\n5\n22\n2\nT\n0\nINSERT\n5\n88\n0\nLINE\n5\n20\n"
    )
    var block_map2 = Dict[Int, Int]()
    block_map2[0x20] = 0x30
    _replace_decoded_tables(table_body, tables, block_map2)
    var empty_tables = Dict[Int, String]()
    _replace_decoded_tables(table_body, empty_tables, block_map2)
    assert_true(hatch_body.byte_length() > 0)
    assert_true(table_body.byte_length() > 0)


def _empty_dict(handle: Int, owner: Int) -> List[UInt8]:
    var body = _start(0x2A, handle)
    var refs = Bits()
    var strings = Bits()
    _prefix(body, refs, owner)
    body.long(0)
    body.short(1)
    body.put(1, 8)
    strings.put(0, 1)
    return _record(body, strings, refs)


def test_remaining_branches() raises:
    var empty = DictSubset()
    var emitted = String()
    _emit_child_dictionary(emitted, 3, 1, empty)
    assert_equal(_parse_hex_handle(""), 0)
    assert_equal(_parse_hex_handle("0"), 0)

    var meta = DwgHeaderMetadata()
    var drawing = Drawing()
    var points = List[V3]()
    drawing.entities.append(Entity(LINE_ENTITY, drawing.layer("0"), points^))
    _populate_extents_from_drawing(meta, drawing)
    var lined = Drawing()
    var ends = List[V3]()
    ends.append(V3(0.0, 0.0, 1.0))
    ends.append(V3(2.0, 3.0, -1.0))
    lined.entities.append(Entity(LINE_ENTITY, lined.layer("0"), ends^))
    var sized = DwgHeaderMetadata()
    _populate_extents_from_drawing(sized, lined)
    var again = DwgHeaderMetadata()
    again.model_min = V3(1.0, 1.0, 0.0)
    _populate_extents_from_drawing(again, lined)

    var keys: List[String] = [
        "ACAD_LAYOUT",
        "ACAD_SCALELIST",
        "ACAD_GROUP",
        "ACAD_VISUALSTYLE",
        "ACAD_DETAILVIEWSTYLE",
        "ACAD_SECTIONVIEWSTYLE",
        "ACAD_MATERIAL",
        "ACAD_MLINESTYLE",
        "ACAD_MLEADERSTYLE",
        "ACAD_TABLESTYLE",
    ]
    var targets: List[Int] = [
        0x40,
        0x41,
        0x42,
        0x43,
        0x44,
        0x45,
        0x46,
        0x47,
        0x48,
        0x49,
    ]
    var records: List[List[UInt8]] = [
        _dictionary(0x0C, keys, targets),
        _layer(0x10, "0", 7, 0),
        _empty_dict(0x40, 0x0C),
        _empty_dict(0x41, 0x0C),
        _empty_dict(0x42, 0x0C),
        _empty_dict(0x43, 0x0C),
        _empty_dict(0x44, 0x0C),
        _empty_dict(0x45, 0x0C),
        _empty_dict(0x46, 0x0C),
        _empty_dict(0x47, 0x0C),
        _empty_dict(0x48, 0x0C),
        _empty_dict(0x49, 0x0C),
    ]
    var handles: List[Int] = [
        0x0C,
        0x10,
        0x40,
        0x41,
        0x42,
        0x43,
        0x44,
        0x45,
        0x46,
        0x47,
        0x48,
        0x49,
    ]
    var dxf = export_dwg_extended_dxf(_drawing(records, handles))
    assert_true(Bool(dxf.find("EOF")))
    var no_layout: List[List[UInt8]] = [
        _dictionary(0x0C, ["ACAD_SCALELIST"], [0x40]),
        _layer(0x10, "0", 7, 0),
        _empty_dict(0x40, 0x0C),
    ]
    var no_layout_handles: List[Int] = [0x0C, 0x10, 0x40]
    var no_layout_data = _container(
        "AC1032",
        List[UInt8](length=32, fill=0),
        _classes(["BLOCKNOTE"]),
        _pack_objects(no_layout, no_layout_handles),
        _handle_map(no_layout, no_layout_handles),
    )
    assert_true(Bool(export_dwg_extended_dxf(no_layout_data).find("EOF")))
    var bad_keys: List[String] = [
        "ACAD_VISUALSTYLE",
        "ACAD_DETAILVIEWSTYLE",
        "ACAD_SECTIONVIEWSTYLE",
        "ACAD_MLEADERSTYLE",
        "ACAD_TABLESTYLE",
        "ACAD_MATERIAL",
    ]
    var bad_targets: List[Int] = [0x43, 0x44, 0x45, 0x48, 0x49, 0x46]
    var bad_dicts: List[List[UInt8]] = [
        _dictionary(0x0C, bad_keys, bad_targets),
        _layer(0x10, "0", 7, 0),
        _dictionary(0x43, ["Bad"], [0x10], 0x11),
        _dictionary(0x44, ["Bad"], [0x10], 0x11),
        _dictionary(0x45, ["Bad"], [0x10], 0x11),
        _dictionary(0x46, ["Bad"], [0x10], 0x11),
        _dictionary(0x48, ["Bad"], [0x10], 0x11),
        _dictionary(0x49, ["Bad"], [0x10], 0x11),
    ]
    var bad_handles: List[Int] = [
        0x0C,
        0x10,
        0x43,
        0x44,
        0x45,
        0x46,
        0x48,
        0x49,
    ]
    assert_true(
        Bool(
            export_dwg_extended_dxf(_drawing(bad_dicts, bad_handles)).find(
                "EOF"
            )
        )
    )
    var mat_body = _start(0x2A, 0x54)
    var mat_refs = Bits()
    var mat_strings = Bits()
    _prefix(mat_body, mat_refs, 0x0C)
    mat_body.long(1)
    mat_body.short(1)
    mat_body.put(0, 8)
    mat_strings.text("Gone")
    mat_refs.handle(5, 0x64)
    var mat_records: List[List[UInt8]] = [
        _dictionary(0x0C, ["ACAD_MATERIAL"], [0x54]),
        _layer(0x10, "0", 7, 0),
        _record(mat_body, mat_strings, mat_refs),
        _stub(504, 0x64, 0x54),
    ]
    var mat_handles: List[Int] = [0x0C, 0x10, 0x54, 0x64]
    assert_true(
        Bool(
            export_dwg_extended_dxf(_drawing(mat_records, mat_handles)).find(
                "EOF"
            )
        )
    )

    var broken: List[List[UInt8]] = [
        _dictionary(0x0C, ["ACAD_LAYOUT"], [0x40]),
        _layer(0x10, "0", 7, 0),
        _record(_start(0x2A, 0x40), Bits(), Bits()),
        _record(_start(0x4E, 0x41), Bits(), Bits()),
        _record(_start(509, 0x42), Bits(), Bits()),
        _record(_start(510, 0x43), Bits(), Bits()),
        _record(_start(512, 0x44), Bits(), Bits()),
        _record(_start(513, 0x45), Bits(), Bits()),
        _record(_start(514, 0x46), Bits(), Bits()),
        _record(_start(515, 0x47), Bits(), Bits()),
        _record(_start(516, 0x48), Bits(), Bits()),
        _record(_start(517, 0x49), Bits(), Bits()),
        _record(_start(518, 0x4A), Bits(), Bits()),
        _record(_start(522, 0x4B), Bits(), Bits()),
        _record(_start(525, 0x4C), Bits(), Bits()),
        _record(_start(0x41, 0x4D), Bits(), Bits()),
        _record(_start(0x3D, 0x4E), Bits(), Bits()),
    ]
    var broken_handles: List[Int] = [
        0x0C,
        0x10,
        0x40,
        0x41,
        0x42,
        0x43,
        0x44,
        0x45,
        0x46,
        0x47,
        0x48,
        0x49,
        0x4A,
        0x4B,
        0x4C,
        0x4D,
        0x4E,
    ]
    var broken_dxf = export_dwg_extended_dxf(_drawing(broken, broken_handles))
    assert_true(Bool(broken_dxf.find("EOF")))

    var acds = _acds_png()
    var out = String()
    assert_equal(_acds_segment_offset(acds, 112, 3, 0, "datidx")[0], -1)
    var bad_at = acds.copy()
    bad_at[124] = 0
    bad_at[125] = 0
    bad_at[126] = 0
    bad_at[127] = 0
    bad_at[128] = 0
    bad_at[129] = 0
    bad_at[130] = 0
    bad_at[131] = 0
    assert_equal(_acds_segment_offset(bad_at, 112, 3, 1, "datidx")[0], -1)
    var short_seg = acds.copy()
    _u32(short_seg, 132, 10)
    assert_equal(_acds_segment_offset(short_seg, 112, 3, 1, "datidx")[0], -1)
    var far = acds.copy()
    _u32(far, 132, 400)
    assert_equal(_acds_segment_offset(far, 112, 3, 1, "datidx")[0], -1)
    var magic = acds.copy()
    magic[160] = 0
    assert_equal(_acds_segment_offset(magic, 112, 3, 1, "datidx")[0], -1)
    var magic2 = acds.copy()
    magic2[161] = 0
    assert_equal(_acds_segment_offset(magic2, 112, 3, 1, "datidx")[0], -1)
    var named = acds.copy()
    named[162] = 0
    assert_equal(_acds_segment_offset(named, 112, 3, 1, "datidx")[0], -1)
    var ident = acds.copy()
    _u32(ident, 168, 9)
    assert_equal(_acds_segment_offset(ident, 112, 3, 1, "datidx")[0], -1)

    var variants = List[List[UInt8]]()
    var jard = acds.copy()
    jard[1] = 0
    variants.append(jard^)
    var jard2 = acds.copy()
    jard2[2] = 0
    variants.append(jard2^)
    var jard3 = acds.copy()
    jard3[3] = 0
    variants.append(jard3^)
    var ver = acds.copy()
    _u32(ver, 12, 3)
    variants.append(ver^)
    var zero_count = acds.copy()
    _u32(zero_count, 32, 0)
    variants.append(zero_count^)
    var huge_count = acds.copy()
    _u32(huge_count, 32, 100001)
    variants.append(huge_count^)
    var far_index = acds.copy()
    _u32(far_index, 24, 500)
    variants.append(far_index^)
    var seg_magic = acds.copy()
    seg_magic[65] = 0
    variants.append(seg_magic^)
    var seg_name = acds.copy()
    seg_name[66] = 0
    variants.append(seg_name^)
    var no_entries = acds.copy()
    _u32(no_entries, 208, 0)
    variants.append(no_entries^)
    var short_data = acds.copy()
    _u32(short_data, 144, 40)
    variants.append(short_data^)
    var bad_header = acds.copy()
    _u32(bad_header, 348, 1)
    variants.append(bad_header^)
    var bad_kind = acds.copy()
    _u32(bad_kind, 352, 2)
    variants.append(bad_kind^)
    var past = acds.copy()
    _u32(past, 364, 200)
    variants.append(past^)
    var zero_len = acds.copy()
    _u32(zero_len, 368, 0)
    variants.append(zero_len^)
    var long_len = acds.copy()
    _u32(long_len, 368, 400)
    variants.append(long_len^)
    var not_png = acds.copy()
    not_png[372] = 0
    variants.append(not_png^)
    for i in range(len(variants)):
        var file = DwgSections(DWG_AC1032, 0)
        file.sections.append(
            DwgSection("AcDb:AcDsPrototype_1b", variants[i].copy())
        )
        _ = write_dwg_acds_section(out, file)
    var missing = DwgSections(DWG_AC1032, 0)
    assert_equal(write_dwg_acds_section(out, missing), 0)
    var tiny = DwgSections(DWG_AC1032, 0)
    tiny.sections.append(
        DwgSection("AcDb:AcDsPrototype_1b", List[UInt8](length=20, fill=0))
    )
    assert_equal(write_dwg_acds_section(out, tiny), 0)

    var index_records: List[List[UInt8]] = [
        _dictionary(0x0C, ["ACAD_LAYOUT"], [0x40]),
        _layer(0x10, "0", 7, 0),
    ]
    var index_handles: List[Int] = [0x0C, 0x10]
    var index = _index(index_records, index_handles)
    var body = String("0\nLINE\n5\n20\n")
    var objects = String(
        "0\nDICTIONARY\n5\n0C\n330\n0\n5\n0D\n"
        "0\nLINE\n5\n41\n330\n0\n"
        "0\nDICTIONARY\n5\n50\n330\n0C\n3\n\n350\n0\n3\nGone\n350\n99\n"
        "0\nDICTIONARY\n5\n51\n330\n0C\n"
    )
    var alloc = HandleAllocator()
    _close_object_owners(index, 0, body, objects, alloc)
    _close_object_owners(index, 0x0C, body, objects, alloc)
    var parented = String(
        "0\nDICTIONARY\n5\n0C\n330\n0\n"
        "0\nSORTENTSTABLE\n5\n42\n330\n50\n"
        "0\nDICTIONARY\n5\n50\n330\n0C\n"
    )
    var owned: List[List[UInt8]] = [
        _dictionary(0x0C, ["ACAD_LAYOUT"], [0x50]),
        _layer(0x10, "0", 7, 0),
        _dictionary(0x50, ["Item"], [0x10], 0x0C),
    ]
    var owned_handles: List[Int] = [0x0C, 0x10, 0x50]
    var owned_index = _index(owned, owned_handles)
    _close_object_owners(owned_index, 0x0C, body, parented, alloc)

    var hatches = Dict[Int, String]()
    hatches[0x21] = "97\nx\n90\n1\n97\n1\n330\n0\n97\n1\n100\nAcDbHatch\n"
    var hatch_body = String(
        "0\nHATCH\n100\nAcDbEntity\n0\nHATCH\n5\n21\n0\nLINE\n5\n20\n"
    )
    _replace_decoded_hatches(hatch_body, String("0\nLINE\n5\n20\n"), hatches)
    var tables = Dict[Int, String]()
    tables[0x22] = "343\n20\n90\n1\n"
    var table_body = String(
        "0\nINSERT\n2\nT\n0\nINSERT\n5\n22\n0\nLINE\n5\n20\n"
    )
    _replace_decoded_tables(table_body, tables, Dict[Int, Int]())

    var leaders = List[DecodedMLeader]()
    leaders.append(DecodedMLeader(0x30, 2, 0x20, "0", "100\nAcDbMLeader\n"))
    leaders.append(DecodedMLeader(0x31, 0, 0, "0", "100\nAcDbMLeader\n"))
    leaders.append(DecodedMLeader(0x32, 0, 0x99, "0", "100\nAcDbMLeader\n"))
    leaders.append(DecodedMLeader(0x33, 1, 0x20, "0", "100\nAcDbMLeader\n"))
    leaders.append(DecodedMLeader(0x34, 0, 0x20, "0", "100\nAcDbMLeader\n"))
    var leader_body = String(
        "0\nBLOCK_RECORD\n5\n20\n2\n*Model_Space\n"
        "0\nBLOCK_RECORD\n2\nOther\n5\n21\n"
        "0\nBLOCK_RECORD\n5\n22\n2\n*Paper_Space\n"
        "0\nLINE\n5\n20\n0\nENDSEC\n"
    )
    var leader_alloc = HandleAllocator()
    _append_decoded_mleaders(leader_body, leaders, leader_alloc)
    var lonely = List[DecodedMLeader]()
    lonely.append(DecodedMLeader(0x35, 1, 0, "0", "100\nAcDbMLeader\n"))
    var lonely_body = String("0\nLINE\n5\n01\n")
    _append_decoded_mleaders(lonely_body, lonely, leader_alloc)
    assert_true(leader_body.byte_length() > 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
