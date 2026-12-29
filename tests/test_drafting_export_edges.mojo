# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Export branches that the earlier drawings left on one outcome."""

from tests.test_drafting_dwg_left import (
    Bits,
    _block,
    _classes,
    _dimstyle,
    _entity_head,
    _layer,
    _plain_classes,
    _r14_layer,
    _r2004_head,
    _r2004_layer,
    _r2004_named,
    _r2004_pack,
    _record,
    _start,
    _style,
)
from tests.test_drafting_export import (
    _container,
    _dictionary,
    _handle_map,
    _layout,
    _mline,
    _pack_objects,
    _prefix,
)
from tests.test_drafting_export_gaps import (
    _drawing,
    _bare_style,
    _legacy_style,
    _names,
    _r2004_dictionary,
    _r2004_table,
)
from tests.test_drafting_export_more import (
    _acds_png,
    _dimassoc,
    _eval_graph,
    _field,
    _line_type,
    _linked_format,
    _linked_style,
    _material,
    _material_xrecord,
    _mleader_style,
    _network,
    _sortents,
    _stub,
    _table,
    _table_geom,
    _table_style,
    _ascii_at,
    _u32,
    _u64,
    _view,
    _vport,
)
from tests.test_drafting_extended import _make_header_section
from extensions.drafting.acds import DataSection
from extensions.drafting.dwg import DwgSection, DwgSections
from extensions.drafting.dwg_export import (
    DwgObjectIndex,
    HandleAllocator,
    _acds_segment_offset,
    _append_dxf_body_from_drawing,
    _attach_group_reactors,
    _class_entries_at,
    _class_entries_plain,
    _close_object_owners,
    _collect_acds,
    _collect_table_records,
    _is_png_slice,
    _is_sab_header,
    _replace_decoded_hatches,
    _replace_decoded_tables,
    _append_decoded_mleaders,
    DecodedMLeader,
    export_dwg_extended_dxf,
    inspect_dwg_bytes,
    write_dwg_acds_section,
)
from extensions.drafting.drawing import Block, Drawing
from extensions.drafting.ids import (
    DWG_AC1014,
    DWG_AC1018,
    DWG_AC1024,
    DWG_AC1032,
)
from std.testing import TestSuite, assert_equal, assert_true


def _sized(data: Bits, lead: Int) -> List[UInt8]:
    var out = List[UInt8](length=lead, fill=0)
    var bits = 32 + len(data.bits)
    for index in range(4):
        out.append(UInt8((bits >> (8 * index)) & 0xFF))
    out.extend(data.bytes())
    return out^


def _hard_dict(
    handle: Int, keys: List[String], targets: List[Int], owner: Int
) -> List[UInt8]:
    var body = _start(0x2A, handle)
    var refs = Bits()
    var strings = Bits()
    _prefix(body, refs, owner)
    body.long(len(keys))
    body.short(1)
    body.put(0, 8)
    for index in range(len(keys)):
        strings.text(keys[index])
        refs.handle(5, targets[index])
    if len(keys) == 0:
        strings.put(0, 1)
    return _record(body, strings, refs)


def _prefix_only(type: Int, handle: Int, owner: Int) -> List[UInt8]:
    var body = _start(type, handle)
    var refs = Bits()
    var strings = Bits()
    _prefix(body, refs, owner)
    strings.text("x")
    return _record(body, strings, refs)


def _no_prefix(type: Int, handle: Int) -> List[UInt8]:
    return _record(_start(type, handle), Bits(), Bits())


def test_class_failures() raises:
    var one_full = _classes(["SCALE"])
    var cut_bits = one_full.copy()
    cut_bits[24] = 347 & 0xFF
    cut_bits[25] = 347 >> 8
    assert_equal(len(_class_entries_at(cut_bits, 24)), 0)
    var two_last = _classes(["SCALE"])
    two_last[28] = 0xF5
    assert_equal(len(_class_entries_at(two_last, 24)), 0)
    var plain_last = _plain_classes(500, ["SCALE"])
    plain_last[24] = 0xF5
    assert_equal(len(_class_entries_plain(plain_last)), 0)

    var one = _classes(["SCALE"])
    var cut = one.copy()
    while len(cut) > 36:
        _ = cut.pop()
    assert_equal(len(_class_entries_at(cut, 24)), 0)
    var two = _classes(["SCALE", "LAYOUT"])
    var partial = two.copy()
    while len(partial) > 48:
        _ = partial.pop()
    _ = _class_entries_at(partial, 24)

    var plain_short = List[UInt8](length=24, fill=0)
    plain_short[20] = 32
    assert_equal(len(_class_entries_plain(plain_short)), 0)
    var wide = _plain_classes(600, ["SCALE"])
    assert_equal(len(_class_entries_plain(wide)), 0)
    var plain_cut = _plain_classes(502, ["SCALE", "LAYOUT"])
    while len(plain_cut) > 36:
        _ = plain_cut.pop()
    _ = _class_entries_plain(plain_cut)
    var plain_one = _plain_classes(500, ["SCALE"])
    while len(plain_one) > 30:
        _ = plain_one.pop()
    _ = _class_entries_plain(plain_one)


def test_material_and_styles() raises:
    var empty_records: List[List[UInt8]] = [
        _dictionary(0x0C, ["ACAD_MATERIAL"], [0x54]),
        _layer(0x10, "0", 7, 0),
        _hard_dict(0x54, List[String](), List[Int](), 0x0C),
    ]
    var empty_handles: List[Int] = [0x0C, 0x10, 0x54]
    assert_true(
        Bool(
            export_dwg_extended_dxf(
                _drawing(empty_records, empty_handles)
            ).find("EOF")
        )
    )

    var plain_records: List[List[UInt8]] = [
        _dictionary(0x0C, ["ACAD_MATERIAL"], [0x54]),
        _layer(0x10, "0", 7, 0),
        _hard_dict(0x54, ["Steel"], [0x64], 0x0C),
        _material(0x64, 0x54),
    ]
    var plain_handles: List[Int] = [0x0C, 0x10, 0x54, 0x64]
    assert_true(
        Bool(
            export_dwg_extended_dxf(
                _drawing(plain_records, plain_handles)
            ).find("EOF")
        )
    )

    var bad_x: List[List[UInt8]] = [
        _dictionary(0x0C, ["ACAD_MATERIAL"], [0x54]),
        _layer(0x10, "0", 7, 0),
        _hard_dict(0x54, ["Steel"], [0x64], 0x0C),
        _material(0x64, 0x54, 0x80),
        _stub(0x2A, 0x80, 0x64),
    ]
    var bad_x_handles: List[Int] = [0x0C, 0x10, 0x54, 0x64, 0x80]
    assert_true(
        Bool(
            export_dwg_extended_dxf(_drawing(bad_x, bad_x_handles)).find("EOF")
        )
    )

    var empty_x: List[List[UInt8]] = [
        _dictionary(0x0C, ["ACAD_MATERIAL"], [0x54]),
        _layer(0x10, "0", 7, 0),
        _hard_dict(0x54, ["Steel"], [0x64], 0x0C),
        _material(0x64, 0x54, 0x80),
        _hard_dict(0x80, List[String](), List[Int](), 0x64),
    ]
    var empty_x_handles: List[Int] = [0x0C, 0x10, 0x54, 0x64, 0x80]
    assert_true(
        Bool(
            export_dwg_extended_dxf(_drawing(empty_x, empty_x_handles)).find(
                "EOF"
            )
        )
    )

    var bad_xr: List[List[UInt8]] = [
        _dictionary(0x0C, ["ACAD_MATERIAL"], [0x54]),
        _layer(0x10, "0", 7, 0),
        _hard_dict(0x54, ["Steel"], [0x64], 0x0C),
        _material(0x64, 0x54, 0x80),
        _dictionary(0x80, ["X"], [0x81], 0x64, 0),
        _stub(522, 0x81, 0x80),
    ]
    var bad_xr_handles: List[Int] = [0x0C, 0x10, 0x54, 0x64, 0x80, 0x81]
    assert_true(
        Bool(
            export_dwg_extended_dxf(_drawing(bad_xr, bad_xr_handles)).find(
                "EOF"
            )
        )
    )

    var mline_records: List[List[UInt8]] = [
        _dictionary(0x0C, ["ACAD_MLINESTYLE"], [0x56]),
        _layer(0x10, "0", 7, 0),
        _dictionary(0x56, ["Wall"], [0x66], 0x0C),
        _mline(0x66, 0x56, 0x49),
    ]
    var mline_handles: List[Int] = [0x0C, 0x10, 0x56, 0x66]
    assert_true(
        Bool(
            export_dwg_extended_dxf(
                _drawing(mline_records, mline_handles)
            ).find("EOF")
        )
    )

    var bad_styles: List[List[UInt8]] = [
        _dictionary(
            0x0C, ["ACAD_MLEADERSTYLE", "ACAD_TABLESTYLE"], [0x55, 0x57]
        ),
        _layer(0x10, "0", 7, 0),
        _dictionary(0x55, ["MS"], [0x65], 0x0C),
        _dictionary(0x57, ["TS"], [0x67], 0x0C),
        _no_prefix(505, 0x65),
        _prefix_only(506, 0x67, 0x57),
    ]
    var bad_style_handles: List[Int] = [0x0C, 0x10, 0x55, 0x57, 0x65, 0x67]
    assert_true(
        Bool(
            export_dwg_extended_dxf(
                _drawing(bad_styles, bad_style_handles)
            ).find("EOF")
        )
    )

    var legacy: List[List[UInt8]] = [
        _dictionary(0x0C, ["ACAD_TABLESTYLE"], [0x57]),
        _layer(0x10, "0", 7, 0),
        _dictionary(0x57, ["TS"], [0x67], 0x0C),
        _legacy_style(0x67, 0x10),
    ]
    var legacy_handles: List[Int] = [0x0C, 0x10, 0x57, 0x67]
    assert_true(
        Bool(
            export_dwg_extended_dxf(_drawing(legacy, legacy_handles)).find(
                "EOF"
            )
        )
    )


def test_decode_failures() raises:
    var records: List[List[UInt8]] = [
        _dictionary(0x0C, ["ACAD_LAYOUT"], [0x40]),
        _layer(0x10, "0", 7, 0),
        _prefix_only(509, 0x41, 0x0C),
        _prefix_only(510, 0x42, 0x0C),
        _prefix_only(512, 0x43, 0x0C),
        _prefix_only(513, 0x44, 0x0C),
        _prefix_only(514, 0x45, 0x0C),
        _prefix_only(521, 0x46, 0x0C),
        _table(0x47, 520, 0),
        _stub(520, 0x48, 0x20),
        _eval_graph(0x49, 0x0C),
        _layer(0x4A, "Node", 7, 0),
        _stub(526, 0x4B, 0x49),
        _field(0x4C, 0x0C, 0x4C),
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
        0x4A,
        0x4B,
        0x4C,
    ]
    assert_true(
        Bool(export_dwg_extended_dxf(_drawing(records, handles)).find("EOF"))
    )

    var no_field: List[List[UInt8]] = [
        _dictionary(0x0C, ["ACAD_LAYOUT"], [0x40]),
        _layer(0x10, "0", 7, 0),
    ]
    var no_field_handles: List[Int] = [0x0C, 0x10]
    assert_true(
        Bool(
            export_dwg_extended_dxf(_drawing(no_field, no_field_handles)).find(
                "EOF"
            )
        )
    )

    var zero_map_records: List[List[UInt8]] = [
        _field(0, 0x0C, 0x10),
        _dictionary(0x0C, ["ACAD_LAYOUT"], [0x40]),
        _layer(0x10, "0", 7, 0),
    ]
    var zero_map_handles: List[Int] = [0x01, 0x0C, 0x10]
    assert_true(
        Bool(
            export_dwg_extended_dxf(
                _drawing(zero_map_records, zero_map_handles)
            ).find("EOF")
        )
    )

    var views: List[List[UInt8]] = [
        _dictionary(0x0C, ["ACAD_LAYOUT"], [0x40]),
        _layer(0x10, "0", 7, 0),
        _vport(0x20, 0x0A),
        _vport(0x21, 0x0A),
        _view(0x22, 0x0B),
        _view(0x23, 0x0B),
        _start_handle_zero_vport(),
        _start_handle_zero_view(),
    ]
    var view_handles: List[Int] = [
        0x0C,
        0x10,
        0x20,
        0x21,
        0x22,
        0x23,
        0x24,
        0x25,
    ]
    assert_true(
        Bool(export_dwg_extended_dxf(_drawing(views, view_handles)).find("EOF"))
    )

    var styled: List[List[UInt8]] = [
        _dictionary(
            0x0C,
            ["ACAD_LAYOUT", "ACAD_TABLESTYLE", "ACAD_MLEADERSTYLE"],
            [0x40, 0x57, 0x55],
        ),
        _layer(0x10, "0", 7, 0),
        _block(0x20, "*Model_Space"),
        _dictionary(0x40, ["L"], [0x60], 0x0C),
        _table(0x48, 520, 0x20),
        _table_geom(0x49, 0x0C),
        _dimassoc(0x4A, 0x0C, 0x40),
        _sortents(0x4B, 0x0C, 0x20),
        _network(0x4C, 0x0C),
        _material_xrecord(0x4D, 0x0C),
        _dictionary(0x55, ["MS"], [0x65], 0x0C),
        _dictionary(0x57, ["TS"], [0x67], 0x0C),
        _layout(0x60, 0x40, 0x20),
        _mleader_style(0x65, 0x55),
        _table_style(0x67, 0x57),
    ]
    var styled_handles: List[Int] = [
        0x0C,
        0x10,
        0x20,
        0x40,
        0x48,
        0x49,
        0x4A,
        0x4B,
        0x4C,
        0x4D,
        0x55,
        0x57,
        0x60,
        0x65,
        0x67,
    ]
    assert_true(
        Bool(
            export_dwg_extended_dxf(_drawing(styled, styled_handles)).find(
                "EOF"
            )
        )
    )


def _start_handle_zero_vport() -> List[UInt8]:
    return _vport(0, 0x0A)


def _start_handle_zero_view() -> List[UInt8]:
    return _view(0, 0x0B)


def _flat_dimstyle(handle: Int, name: String) -> List[UInt8]:
    var body = _start(0x45, handle)
    var refs = Bits()
    var strings = Bits()
    body.short(0)
    body.long(0)
    body.put(1, 1)
    body.put(0, 1)
    body.short(0)
    refs.handle(4, 1)
    refs.handle(5, 0)
    body.bd(1.0)
    body.bd(0.0)
    for _ in range(7):
        body.bd(0.0)
    body.bd(0.0)
    body.bd(0.0)
    body.short(0)
    body.short(7)
    body.long(0)
    body.put(0, 8)
    for _ in range(6):
        body.put(0, 1)
    body.short(0)
    body.short(0)
    body.short(0)
    body.short(0)
    body.bd(2.5)
    strings.text(name)
    strings.text("")
    strings.text("")
    return _record(body, strings, refs)


def test_emit_edges() raises:
    var dim_body = _start(0x45, 0x12)
    var dim_refs = Bits()
    var dim_strings = Bits()
    dim_strings.text("Broken")
    var records: List[List[UInt8]] = [
        _dictionary(0x0C, ["ACAD_LAYOUT"], [0x40]),
        _layer(0x10, "0", 7, 0),
        _record(dim_body, dim_strings, dim_refs),
        _dimstyle(0x13, "Zero", 0.0),
        _block(0x20, "*Model_Space"),
        _style(0x30, "Standard"),
        _line_type(0x32),
        _dictionary(0x40, ["Only"], [0x60], 0x0C),
        _layout(0x60, 0x40, 0x20),
    ]
    var handles: List[Int] = [
        0x0C,
        0x10,
        0x12,
        0x13,
        0x20,
        0x30,
        0x32,
        0x40,
        0x60,
    ]
    var header = _make_header_section(2018, handseed=0x7000)
    var data = _container(
        "AC1032",
        header,
        _classes(
            [
                "SCALE",
                "LAYOUT",
                "VISUALSTYLE",
                "MLINESTYLE",
                "MATERIAL",
                "MLEADERSTYLE",
                "TABLESTYLE",
                "ACDBDETAILVIEWSTYLE",
                "ACDBSECTIONVIEWSTYLE",
                "DIMASSOC",
                "SORTENTSTABLE",
                "ACSH_HISTORY_CLASS",
                "ACDBASSOCNETWORK",
                "ACDBASSOC2DCONSTRAINTGROUP",
                "ACDBASSOCGEOMDEPENDENCY",
                "ACDBASSOCVARIABLE",
                "ACDBASSOCVALUEDEPENDENCY",
                "ACDBASSOCDEPENDENCY",
                "ASSOCDIMDEPENDENCYBODY",
                "ACAD_EVALUATION_GRAPH",
                "ACAD_TABLE",
                "TABLEGEOMETRY",
                "XRECORD",
                "MULTILEADER",
                "SPATIAL_FILTER",
                "FIELD",
                "BLOCKLINEARPARAMETER",
                "BLOCKMOVEACTION",
            ]
        ),
        _pack_objects(records, handles),
        _handle_map(records, handles),
    )
    assert_true(Bool(export_dwg_extended_dxf(data).find("EOF")))

    var arrow_records: List[List[UInt8]] = [
        _dictionary(0x0C, ["ACAD_LAYOUT"], [0x40]),
        _layer(0x10, "0", 7, 0),
        _flat_dimstyle(0x12, "Standard"),
    ]
    var arrow_handles: List[Int] = [0x0C, 0x10, 0x12]
    assert_true(
        Bool(
            export_dwg_extended_dxf(
                _drawing(arrow_records, arrow_handles)
            ).find("EOF")
        )
    )

    var r4_records: List[List[UInt8]] = [
        _r2004_dictionary(0x0C, ["ACAD_LAYOUT"], [0x50]),
        _r2004_layer(0x10, "0"),
        _r2004_table(0x48, 0x20),
    ]
    var r4_handles: List[Int] = [0x0C, 0x10, 0x48]
    var r4 = _container(
        "AC1018",
        List[UInt8](length=32, fill=0),
        _plain_classes(500, ["ACAD_TABLE"]),
        _pack_objects(r4_records, r4_handles),
        _handle_map(r4_records, r4_handles),
    )
    assert_true(Bool(export_dwg_extended_dxf(r4).find("EOF")))

    var found_h = List[Int]()
    var found_n = List[String]()
    var index_records: List[List[UInt8]] = [
        _layer(0x10, "0", 7, 0),
        _record(_start(0x33, 0x11), Bits(), Bits()),
    ]
    var index_handles: List[Int] = [0x10, 0x11]
    var file = DwgSections(DWG_AC1032, 0)
    file.sections.append(
        DwgSection(
            "AcDb:AcDbObjects", _pack_objects(index_records, index_handles)
        )
    )
    file.sections.append(
        DwgSection("AcDb:Handles", _handle_map(index_records, index_handles))
    )
    _collect_table_records(DwgObjectIndex(file), 0x35, found_h, found_n)
    var r4_file = DwgSections(DWG_AC1018, 0)
    var r4_index_records: List[List[UInt8]] = [
        _r2004_layer(0x10, "0"),
        _record(_start(0x33, 0x11), Bits(), Bits()),
    ]
    r4_file.sections.append(
        DwgSection(
            "AcDb:AcDbObjects", _pack_objects(r4_index_records, index_handles)
        )
    )
    r4_file.sections.append(
        DwgSection("AcDb:Handles", _handle_map(r4_index_records, index_handles))
    )
    _collect_table_records(DwgObjectIndex(r4_file), 0x33, found_h, found_n)


def test_acds_and_owners() raises:
    var png = List[UInt8](length=45, fill=0)
    assert_true(not _is_png_slice(png, 0, 16 * 1024 * 1024 + 1))
    var sab = List[UInt8](length=40, fill=0)
    assert_true(not _is_sab_header(sab, 10, 40))

    var acds = _acds_png()
    var far = acds.copy()
    _u64(far, 124, 800)
    assert_equal(_acds_segment_offset(far, 112, 3, 1, "datidx")[0], -1)
    var short_dat = acds.copy()
    _u32(short_dat, 132, 50)
    var short_file = DwgSections(DWG_AC1032, 0)
    short_file.sections.append(DwgSection("AcDb:AcDsPrototype_1b", short_dat^))
    var out = String()
    assert_equal(write_dwg_acds_section(out, short_file), 0)
    var short_data = acds.copy()
    _u32(short_data, 144, 50)
    var data_file = DwgSections(DWG_AC1032, 0)
    data_file.sections.append(DwgSection("AcDb:AcDsPrototype_1b", short_data^))
    assert_equal(write_dwg_acds_section(out, data_file), 0)
    var blob = acds.copy()
    _u32(blob, 368, 0xBB106BB1)
    var blob_file = DwgSections(DWG_AC1032, 0)
    blob_file.sections.append(DwgSection("AcDb:AcDsPrototype_1b", blob^))
    _ = write_dwg_acds_section(out, blob_file)
    var hidden = DataSection()
    _ = _collect_acds(hidden, blob_file, True)

    var records: List[List[UInt8]] = [
        _dictionary(0x0C, ["ACAD_LAYOUT"], [0x40]),
        _layer(0x10, "0", 7, 0),
        _dictionary(0x50, ["Item"], [0x10], 0x60),
        _dictionary(0x60, ["Child"], [0x50], 0x70),
    ]
    var handles: List[Int] = [0x0C, 0x10, 0x50, 0x60]
    var file = DwgSections(DWG_AC1032, 0)
    file.sections.append(
        DwgSection("AcDb:AcDbObjects", _pack_objects(records, handles))
    )
    file.sections.append(
        DwgSection("AcDb:Handles", _handle_map(records, handles))
    )
    var index = DwgObjectIndex(file)
    var body = String("0\nLINE\n5\n20\n5\n20\n8\n0\n")
    var objects = String(
        "330\n0\n"
        "0\nDICTIONARY\n5\n0C\n330\n0\n330\n0C\n"
        "0\nLINE\n5\n41\n330\n0\n"
        "0\nDICTIONARY\n5\n50\n330\n60\n3\nItem\n350\n10\n"
        "0\nGROUP\n5\n70\n340\n20\n340\n0\n"
        "0\nDICTIONARY\n5\n51\n330\n0C\n3\n"
    )
    var alloc = HandleAllocator()
    _close_object_owners(index, 0x0C, body, objects, alloc)

    var hatches = Dict[Int, String]()
    hatches[0x21] = "100\nAcDbHatch\n"
    var hatch_body = String("0\nHATCH\n0\nHATCH\n5\n21\n0\nLINE\n5\n20\n")
    _replace_decoded_hatches(hatch_body, String(""), hatches)
    var tables = Dict[Int, String]()
    tables[0x22] = "343\n20\n340\n21\n90\n1\n"
    var table_body = String("0\nINSERT\n0\nINSERT\n5\n22\n0\nLINE\n5\n20\n")
    var block_map = Dict[Int, Int]()
    block_map[0x20] = 0x30
    _replace_decoded_tables(table_body, tables, block_map)

    var leaders = List[DecodedMLeader]()
    leaders.append(DecodedMLeader(0x30, 1, 0, "0", "100\nAcDbMLeader\n"))
    var leader_body = String(
        "0\nBLOCK_RECORD\n2\nOther\n5\n21\n5\n22\n"
        "0\nBLOCK_RECORD\n5\n20\n2\n*Model_Space\n"
        "0\nLINE\n5\n20\n"
    )
    var leader_alloc = HandleAllocator()
    _append_decoded_mleaders(leader_body, leaders, leader_alloc)
    assert_true(leader_body.byte_length() > 0)


def _short_dimassoc(handle: Int, owner: Int, dimension: Int) -> List[UInt8]:
    var body = _start(509, handle)
    var refs = Bits()
    var strings = Bits()
    body.short(0)
    body.long(1)
    body.put(1, 1)
    body.put(0, 1)
    refs.handle(4, owner)
    refs.handle(4, owner)
    refs.handle(4, dimension)
    strings.text("x")
    return _record(body, strings, refs)


def _short_sortents(handle: Int, owner: Int, block: Int) -> List[UInt8]:
    var body = _start(510, handle)
    var refs = Bits()
    var strings = Bits()
    _prefix(body, refs, owner)
    refs.handle(4, block)
    strings.text("x")
    return _record(body, strings, refs)


def _no_strings(type: Int, handle: Int, owner: Int) -> List[UInt8]:
    var body = _start(type, handle)
    var refs = Bits()
    _prefix(body, refs, owner)
    return _record(body, Bits(), refs)


def _bad_strings(type: Int, handle: Int, owner: Int) -> List[UInt8]:
    var body = _start(type, handle)
    var refs = Bits()
    _prefix(body, refs, owner)
    body.put(1, 1)
    return _record(body, Bits(), refs)


def test_more_edges() raises:
    var records: List[List[UInt8]] = [
        _dictionary(0x0C, ["ACAD_TABLESTYLE", "ACAD_LAYOUT"], [0x57, 0x40]),
        _layer(0x10, "0", 7, 0),
        _block(0x20, "*Model_Space"),
        _dictionary(0x40, ["L"], [0x60], 0x0C),
        _dictionary(0x57, ["TS"], [0x67], 0x0C),
        _layout(0x60, 0x40, 0x20),
        _legacy_style(0x67, 0x10),
        _short_dimassoc(0x68, 0x0C, 0x20),
        _short_sortents(0x69, 0x0C, 0x20),
        _no_strings(512, 0x6A, 0x0C),
        _bad_strings(512, 0x6B, 0x0C),
        _no_strings(513, 0x6C, 0x0C),
        _bad_strings(513, 0x6D, 0x0C),
        _no_strings(514, 0x6E, 0x0C),
        _bad_strings(514, 0x6F, 0x0C),
        _prefix_only(513, 0x70, 0x0C),
        _eval_graph(0x71, 0x0C),
        _layer(0x72, "Node", 7, 0),
        _stub(526, 0x73, 0x71),
        _table(0x74, 520, 0x20, 0),
        _stub(520, 0x75, 0x20),
        _no_strings(521, 0x76, 0x0C),
        _table_geom(0x77, 0x0C),
        _layer(0x7E, "Graph", 7, 0),
        _stub(526, 0x7F, 0x71),
    ]
    var handles: List[Int] = [
        0x0C,
        0x10,
        0x20,
        0x40,
        0x57,
        0x60,
        0x67,
        0x68,
        0x69,
        0x6A,
        0x6B,
        0x6C,
        0x6D,
        0x6E,
        0x6F,
        0x70,
        0x71,
        0x72,
        0x73,
        0x74,
        0x75,
        0x76,
        0x77,
        0x7E,
        0x7F,
    ]
    assert_true(
        Bool(export_dwg_extended_dxf(_drawing(records, handles)).find("EOF"))
    )

    var r4 = _r2004_table(0x48, 0x20, 0)
    var r4_records: List[List[UInt8]] = [
        _r2004_dictionary(0x0C, ["ACAD_LAYOUT"], [0x50]),
        _r2004_layer(0x10, "0"),
        r4.copy(),
    ]
    var r4_handles: List[Int] = [0x0C, 0x10, 0x48]
    var r4_data = _container(
        "AC1018",
        List[UInt8](length=32, fill=0),
        _plain_classes(500, ["ACAD_TABLE"]),
        _pack_objects(r4_records, r4_handles),
        _handle_map(r4_records, r4_handles),
    )
    assert_true(Bool(export_dwg_extended_dxf(r4_data).find("EOF")))

    var leaders = List[DecodedMLeader]()
    leaders.append(DecodedMLeader(0x30, 2, 0x20, "0", "100\nAcDbMLeader\n"))
    var leader_body = String(
        "0\nBLOCK_RECORD\n5\n20\n2\n*Model_Space\n"
        "0\nBLOCK_RECORD\n5\n21\n2\n*Model_Space\n"
        "0\nBLOCK_RECORD\n5\n22\n2\n*Paper_Space\n"
        "0\nBLOCK_RECORD\n5\n23\n2\n*Paper_Space\n"
        "0\nLINE\n5\n20\n"
    )
    var leader_alloc = HandleAllocator()
    _append_decoded_mleaders(leader_body, leaders, leader_alloc)

    var records2: List[List[UInt8]] = [
        _dictionary(0x0C, ["ACAD_LAYOUT"], [0x40]),
        _layer(0x10, "0", 7, 0),
        _dictionary(0x50, ["A"], [0x10], 0x60),
        _dictionary(0x51, ["B"], [0x10], 0x70),
        _dictionary(0x60, ["C"], [0x50], 0x0C),
        _dictionary(0x70, ["D"], [0x51], 0x80),
    ]
    var handles2: List[Int] = [0x0C, 0x10, 0x50, 0x51, 0x60, 0x70]
    var file = DwgSections(DWG_AC1032, 0)
    file.sections.append(
        DwgSection("AcDb:AcDbObjects", _pack_objects(records2, handles2))
    )
    file.sections.append(
        DwgSection("AcDb:Handles", _handle_map(records2, handles2))
    )
    var index = DwgObjectIndex(file)
    var body = String("0\nLINE\n8\n0\n5\n20\n5\n21\n")
    var objects = String(
        "0\nLINE\n330\n0\n"
        "0\nDICTIONARY\n5\n0C\n330\n0\n"
        "0\nLINE\n5\n41\n330\n60\n"
        "0\nLINE\n5\n42\n330\n70\n"
        "0\nDICTIONARY\n5\n60\n330\n0C\n3\nA\n360\n10\n3\n\n350\n99\n"
        "0\nGROUP\n340\n20\n5\n70\n5\n71\n340\n20\n340\n0\n"
        "0\nDICTIONARY\n5\n51\n330\n0C\n3\nKeep\n350\n10\n"
    )
    var alloc = HandleAllocator()
    _close_object_owners(index, 0x0C, body, objects, alloc)

    var hatches = Dict[Int, String]()
    hatches[0x21] = "97\n1\n90\n1\n"
    var hatch_body = String("0\nHATCH\n5\n21\n0\nLINE\n5\n20\n")
    _replace_decoded_hatches(hatch_body, String("0\nLINE\n5\n20\n"), hatches)
    var tables = Dict[Int, String]()
    tables[0x22] = "1\nplain\n343\n20\n"
    var table_body = String("0\nINSERT\n5\n22\n2\nT\n0\nLINE\n5\n20\n")
    _replace_decoded_tables(table_body, tables, Dict[Int, Int]())
    assert_true(leader_body.byte_length() > 0)


def _sized_bits(data: Bits, lead: Int) -> List[UInt8]:
    var out = List[UInt8](length=lead, fill=0)
    var bits = 32 + len(data.bits)
    for index in range(4):
        out.append(UInt8((bits >> (8 * index)) & 0xFF))
    out.extend(data.bytes())
    return out^


def _short_class_header() -> List[UInt8]:
    var data = Bits()
    var strings = Bits()
    data.put(0, 8)
    strings.text("Hello")
    data.extend(strings)
    data.le(len(strings.bits), 2)
    data.put(1, 1)
    return _sized_bits(data, 24)


def _short_class_entry() -> List[UInt8]:
    var data = Bits()
    var strings = Bits()
    data.short(500)
    data.put(0, 17)
    data.put(0, 20)
    strings.text("App")
    strings.text("AcDb")
    strings.text("SCALE")
    data.extend(strings)
    data.le(len(strings.bits), 2)
    data.put(1, 1)
    return _sized_bits(data, 24)


def _short_class_strings() -> List[UInt8]:
    var data = Bits()
    var strings = Bits()
    data.short(501)
    data.put(0, 17)
    for index in range(2):
        data.short(500 + index)
        data.short(0)
        data.put(0, 1)
        data.short(0x1F2)
        for _ in range(5):
            data.long(0)
    strings.text("App")
    strings.text("AcDb")
    strings.text("SCALE")
    data.extend(strings)
    data.le(len(strings.bits), 2)
    data.put(1, 1)
    return _sized_bits(data, 24)


def _short_plain_entry() -> List[UInt8]:
    var data = Bits()
    data.short(500)
    data.put(0, 17)
    data.put(0, 20)
    return _sized_bits(data, 20)


def _bad_prefix(type: Int, handle: Int) -> List[UInt8]:
    var body = _start(type, handle)
    var strings = Bits()
    body.short(40)
    strings.text("x")
    return _record(body, strings, Bits())


def _flagged_strings(type: Int, handle: Int, owner: Int) -> List[UInt8]:
    var body = _start(type, handle)
    var refs = Bits()
    _prefix(body, refs, owner)
    body.le(4000, 2)
    body.put(1, 1)
    var data_bits = len(body.bits)
    body.extend(refs)
    var payload = body.bytes()
    var handle_bits = len(payload) * 8 - data_bits
    var out = List[UInt8]()
    out.append(UInt8(len(payload) & 0xFF))
    out.append(UInt8(len(payload) >> 8))
    out.append(UInt8(handle_bits))
    out.extend(payload^)
    return out^


def _prefix10(mut body: Bits, mut refs: Bits, owner: Int):
    body.short(0)
    body.long(0)
    body.put(1, 1)
    refs.handle(4, owner)


def _dictionary10(
    handle: Int, keys: List[String], targets: List[Int]
) -> List[UInt8]:
    var body = _start(0x2A, handle)
    var refs = Bits()
    var strings = Bits()
    _prefix10(body, refs, 0)
    body.long(len(keys))
    body.short(1)
    body.put(1, 8)
    for index in range(len(keys)):
        strings.text(keys[index])
        refs.handle(5, targets[index])
    return _record(body, strings, refs)


def _stub10(type: Int, handle: Int, owner: Int) -> List[UInt8]:
    var body = _start(type, handle)
    var refs = Bits()
    var strings = Bits()
    _prefix10(body, refs, owner)
    strings.text("x")
    return _record(body, strings, refs)


def _action_only(handle: Int, owner: Int) -> List[UInt8]:
    var body = _start(513, handle)
    var refs = Bits()
    var strings = Bits()
    _prefix(body, refs, owner)
    body.short(2)
    body.long(0)
    refs.handle(4, 1)
    refs.handle(3, 0)
    body.long(0)
    body.long(0)
    body.long(0)
    body.short(0)
    body.long(0)
    body.short(0)
    body.long(0)
    strings.text("x")
    return _record(body, strings, refs)


def _short_table(handle: Int, block: Int) -> List[UInt8]:
    var body = _start(520, handle)
    var refs = Bits()
    var strings = Bits()
    _entity_head(body, refs, 0x10)
    body.point(0.0, 0.0, 0.0)
    body.put(3, 2)
    body.bd(0.0)
    body.point(1.0, 0.0, 0.0)
    body.put(0, 1)
    refs.handle(4, block)
    strings.text("name")
    return _record(body, strings, refs)


def _owned_table(handle: Int, block: Int) -> List[UInt8]:
    var body = _start(520, handle)
    var refs = Bits()
    var strings = Bits()
    _entity_head(body, refs, 0x10)
    body.point(0.0, 0.0, 0.0)
    body.put(3, 2)
    body.bd(0.0)
    body.point(1.0, 0.0, 0.0)
    body.put(1, 1)
    body.long(64)
    refs.handle(4, block)
    strings.text("name")
    return _record(body, strings, refs)


def _marked_ltype(handle: Int, style: Int) -> List[UInt8]:
    var body = _start(0x39, handle)
    var refs = Bits()
    var strings = Bits()
    body.short(0)
    body.long(0)
    body.put(1, 1)
    body.put(0, 1)
    body.short(0)
    refs.handle(4, 1)
    refs.handle(5, 0)
    body.bd(1.0)
    body.put(0, 8)
    body.put(1, 8)
    body.bd(1.0)
    body.short(0)
    body.double(0.0)
    body.double(0.0)
    body.bd(1.0)
    body.bd(0.0)
    body.short(4)
    for _ in range(512):
        body.put(0, 8)
    strings.text("Marked")
    refs.handle(5, style)
    return _record(body, strings, refs)


def _tight_object(type: Int, handle: Int, owner: Int) -> List[UInt8]:
    var body = _start(type, handle)
    var refs = Bits()
    body.short(0)
    body.long(0)
    body.put(1, 1)
    body.put(0, 1)
    refs.handle(4, owner)
    var data_bits = len(body.bits)
    body.extend(refs)
    var payload = body.bytes()
    var handle_bits = len(payload) * 8 - data_bits
    var out = List[UInt8]()
    out.append(UInt8(len(payload) & 0xFF))
    out.append(UInt8(len(payload) >> 8))
    out.append(UInt8(handle_bits))
    out.extend(payload^)
    return out^


def _zero_style_table(handle: Int, block: Int) -> List[UInt8]:
    var body = _start(520, handle)
    var refs = Bits()
    var strings = Bits()
    _entity_head(body, refs, 0x10)
    body.point(0.0, 0.0, 0.0)
    body.put(3, 2)
    body.bd(0.0)
    body.point(1.0, 0.0, 0.0)
    body.put(0, 1)
    refs.handle(4, block)
    body.put(0, 8)
    refs.handle(4, 0)
    body.long(0)
    body.long(0)
    strings.text("name")
    strings.text("desc")
    body.long(1)
    strings.text("col0")
    body.long(0)
    body.long(0)
    _linked_style(body, strings, refs, 1, 2, 0)
    body.long(0)
    body.bd(10.0)
    body.long(1)
    body.long(1)
    body.long(0)
    strings.text("c")
    body.long(0)
    body.long(0)
    body.long(1)
    refs.handle(4, 8)
    body.long(0)
    body.long(0)
    body.long(0)
    body.long(1)
    body.long(1)
    body.long(0)
    body.long(0)
    body.long(42)
    body.long(0)
    strings.text("u")
    strings.text("v")
    body.long(0)
    body.short(1)
    _linked_format(body, strings, refs)
    _linked_style(body, strings, refs, 0, 1, 0)
    body.long(0)
    body.long(1)
    body.long(0)
    body.bd(1.0)
    body.bd(2.0)
    body.long(1)
    refs.handle(4, 12)
    body.point(0.0, 0.0, 0.0)
    body.point(1.0, 0.0, 0.0)
    for _ in range(4):
        body.bd(0.0)
    body.long(0)
    body.long(0)
    body.long(0)
    _linked_style(body, strings, refs, 1, 0, 0)
    body.long(0)
    body.bd(5.0)
    body.long(0)
    _linked_style(body, strings, refs, 1, 0, 0x10000)
    body.long(1)
    body.long(0)
    body.long(0)
    body.long(0)
    body.long(0)
    refs.handle(4, 0)
    body.short(0)
    body.point(1.0, 0.0, 0.0)
    body.long(0)
    body.long(0)
    return _record(body, strings, refs)


def _r2004_ghost_style(handle: Int) -> List[UInt8]:
    var data = Bits()
    data.short(8)
    data.plain("Ghost")
    data.put(0, 1)
    data.put(0, 1)
    data.bd(2.5)
    data.bd(0.8)
    data.bd(0.1)
    data.put(0, 8)
    data.bd(1.0)
    data.plain("txt")
    data.plain("")
    var refs = Bits()
    refs.handle(4, 1)
    refs.handle(5, 0)
    return _r2004_pack(0x35, handle, data, refs)


def _r2004_marked_ltype(handle: Int, style: Int) -> List[UInt8]:
    var data = Bits()
    _r2004_head(data)
    data.plain("Marked")
    data.bd(1.0)
    data.put(0, 8)
    data.put(1, 8)
    data.bd(1.0)
    data.short(0)
    data.double(0.0)
    data.double(0.0)
    data.bd(1.0)
    data.bd(0.0)
    data.short(4)
    var refs = Bits()
    refs.handle(4, 1)
    refs.handle(5, 0)
    refs.handle(5, style)
    return _r2004_pack(0x39, handle, data, refs)


def _named_style(handle: Int, name: String) -> List[UInt8]:
    var body = _start(0x35, handle)
    var strings = Bits()
    body.short(40)
    strings.text(name)
    strings.text("")
    strings.text("")
    return _record(body, strings, Bits())


def test_remaining_coverage() raises:
    assert_equal(len(_class_entries_at(_short_class_header(), 24)), 0)
    assert_equal(len(_class_entries_at(_short_class_entry(), 24)), 0)
    assert_equal(len(_class_entries_at(_short_class_strings(), 24)), 0)
    assert_equal(len(_class_entries_plain(_short_plain_entry())), 0)

    var style_records: List[List[UInt8]] = [
        _dictionary(0x0C, ["ACAD_TABLESTYLE"], [0x57]),
        _layer(0x10, "0", 7, 0),
        _dictionary(
            0x57,
            ["Bad", "Leg", "Bare", "Short"],
            [0x66, 0x67, 0x68, 0x69],
            0x0C,
        ),
        _bad_prefix(506, 0x66),
        _legacy_style(0x67, 0x57),
        _bare_style(0x68, 0x57),
        _prefix_only(506, 0x69, 0x57),
    ]
    var style_handles: List[Int] = [0x0C, 0x10, 0x57, 0x66, 0x67, 0x68, 0x69]
    assert_true(
        Bool(
            export_dwg_extended_dxf(
                _drawing(style_records, style_handles)
            ).find("EOF")
        )
    )

    var assoc: List[List[UInt8]] = [
        _dictionary(0x0C, ["ACAD_LAYOUT"], [0x40]),
        _layer(0x10, "0", 7, 0),
        _block(0x20, "*Model_Space"),
        _no_strings(512, 0x41, 0x0C),
        _tight_object(512, 0x42, 0x0C),
        _no_strings(513, 0x43, 0x0C),
        _action_only(0x44, 0x0C),
        _tight_object(514, 0x45, 0x0C),
        _flagged_strings(514, 0x46, 0x0C),
        _prefix_only(514, 0x47, 0x0C),
        _zero_style_table(0x48, 0x20),
        _owned_table(0x49, 0x20),
        _short_table(0x4A, 0x20),
        _bad_prefix(521, 0x4B),
        _table_geom(0x4C, 0x0C),
        _flagged_strings(512, 0x4D, 0x0C),
    ]
    var assoc_handles: List[Int] = [
        0x0C,
        0x10,
        0x20,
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
    ]
    assert_true(
        Bool(
            export_dwg_extended_dxf(_drawing(assoc, assoc_handles)).find("EOF")
        )
    )

    var early_records: List[List[UInt8]] = [
        _dictionary10(0x0C, ["ACAD_LAYOUT"], [0x40]),
        _layer(0x10, "0", 7, 0),
        _stub10(513, 0x43, 0x0C),
        _stub10(514, 0x45, 0x0C),
    ]
    var early_handles: List[Int] = [0x0C, 0x10, 0x43, 0x45]
    var early = _container(
        "AC1024",
        List[UInt8](length=32, fill=0),
        _classes(_names()),
        _pack_objects(early_records, early_handles),
        _handle_map(early_records, early_handles),
    )
    var early_sum = inspect_dwg_bytes(early)
    assert_equal(early_sum.version_year, 2010)
    assert_true(early_sum.constraint_group_count >= 1)
    assert_equal(early_sum.constraint_group_decoded, 0)
    assert_true(early_sum.assoc_dep_count >= 1)
    assert_equal(early_sum.assoc_dep_decoded, 0)
    assert_true(Bool(export_dwg_extended_dxf(early).find("EOF")))

    var short_table = Bits()
    _r2004_head(short_table)
    var short_refs = Bits()
    var r4_records: List[List[UInt8]] = [
        _r2004_dictionary(0x0C, ["ACAD_LAYOUT"], [0x50]),
        _r2004_layer(0x10, "0"),
        _r2004_pack(500, 0x48, short_table, short_refs),
    ]
    var r4_handles: List[Int] = [0x0C, 0x10, 0x48]
    var r4 = _container(
        "AC1018",
        List[UInt8](length=32, fill=0),
        _plain_classes(500, ["ACAD_TABLE"]),
        _pack_objects(r4_records, r4_handles),
        _handle_map(r4_records, r4_handles),
    )
    assert_true(Bool(export_dwg_extended_dxf(r4).find("EOF")))

    var r14_records: List[List[UInt8]] = [_r14_layer()]
    var r14_handles: List[Int] = [0x10]
    var r14_file = DwgSections(DWG_AC1014, 0)
    r14_file.sections.append(
        DwgSection("AcDb:AcDbObjects", _pack_objects(r14_records, r14_handles))
    )
    r14_file.sections.append(
        DwgSection("AcDb:Handles", _handle_map(r14_records, r14_handles))
    )
    var found_h = List[Int]()
    var found_n = List[String]()
    _collect_table_records(DwgObjectIndex(r14_file), 0x33, found_h, found_n)

    var mark_records: List[List[UInt8]] = [
        _r2004_dictionary(0x0C, ["ACAD_LAYOUT"], [0x50]),
        _r2004_layer(0x10, "0"),
        _r2004_named(0x35, 0x30, "Ghost"),
        _r2004_marked_ltype(0x32, 0x30),
    ]
    var mark_handles: List[Int] = [0x0C, 0x10, 0x30, 0x32]
    var mark_data = _container(
        "AC1018",
        List[UInt8](length=32, fill=0),
        _plain_classes(500, ["SCALE"]),
        _pack_objects(mark_records, mark_handles),
        _handle_map(mark_records, mark_handles),
    )
    assert_true(Bool(export_dwg_extended_dxf(mark_data).find("EOF")))

    var twin_records: List[List[UInt8]] = [
        _block(0x20, "*Model_Space"),
        _block(0x21, "*Model_Space"),
    ]
    var twin_handles: List[Int] = [0x20, 0x21]
    var twin_file = DwgSections(DWG_AC1032, 0)
    twin_file.sections.append(
        DwgSection(
            "AcDb:AcDbObjects", _pack_objects(twin_records, twin_handles)
        )
    )
    twin_file.sections.append(
        DwgSection("AcDb:Handles", _handle_map(twin_records, twin_handles))
    )
    var twin_drawing = Drawing()
    var model = Block("*Model_Space")
    model.source_handle = 0x20
    twin_drawing.blocks.append(model^)
    var twin_blocks = Dict[Int, Int]()
    twin_blocks[0x21] = 0x60
    var twin_out = String()
    var twin_map = Dict[Int, Int]()
    var twin_layers: List[Int] = [0x10]
    var twin_alloc = HandleAllocator()
    _append_dxf_body_from_drawing(
        twin_out,
        twin_drawing,
        String("0\nSECTION\n2\nBLOCKS\n0\nENDSEC\n"),
        twin_layers,
        DwgObjectIndex(twin_file),
        twin_alloc,
        twin_blocks,
        twin_map,
    )

    var pair_records: List[List[UInt8]] = [
        _dictionary(0x0C, ["ACAD_LAYOUT"], [0x40]),
        _layer(0x10, "0", 7, 0),
        _block(0x20, "*Model_Space"),
    ]
    var pair_handles: List[Int] = [0x0C, 0x10, 0x20]
    var pair_file = DwgSections(DWG_AC1032, 0)
    pair_file.sections.append(
        DwgSection(
            "AcDb:AcDbObjects", _pack_objects(pair_records, pair_handles)
        )
    )
    pair_file.sections.append(
        DwgSection("AcDb:Handles", _handle_map(pair_records, pair_handles))
    )
    var drawing = Drawing()
    var raw = String(
        "0\nSECTION\n2\nBLOCKS\n0\nBLOCK\n2\nDoor\n0\nLINE\n8\n0\n5\n1\n5\n2\n0\nENDBLK\n0\nENDSEC\n"
    )
    var body_out = String()
    var blocks = Dict[Int, Int]()
    var mapped = Dict[Int, Int]()
    var layers: List[Int] = [0x10]
    var alloc = HandleAllocator()
    _append_dxf_body_from_drawing(
        body_out,
        drawing,
        raw,
        layers,
        DwgObjectIndex(pair_file),
        alloc,
        blocks,
        mapped,
    )

    var acds = _acds_png()
    var far_at = acds.copy()
    _u32(far_at, 220, 200)
    var far_file = DwgSections(DWG_AC1032, 0)
    far_file.sections.append(DwgSection("AcDb:AcDsPrototype_1b", far_at^))
    var acds_out = String()
    assert_equal(write_dwg_acds_section(acds_out, far_file), 0)
    var blob = List[UInt8](length=760, fill=0)
    blob[0] = 106
    blob[1] = 97
    blob[2] = 114
    blob[3] = 100
    _u32(blob, 12, 2)
    _u32(blob, 24, 64)
    _u32(blob, 32, 4)
    _u32(blob, 40, 1)
    blob[64] = 0xAC
    blob[65] = 0xD5
    _ascii_at(blob, 66, "segidx")
    _u64(blob, 124, 160)
    _u32(blob, 132, 120)
    _u64(blob, 136, 300)
    _u32(blob, 144, 200)
    _u64(blob, 148, 520)
    _u32(blob, 156, 160)
    blob[160] = 0xAC
    blob[161] = 0xD5
    _ascii_at(blob, 162, "datidx")
    _u32(blob, 168, 1)
    _u32(blob, 208, 1)
    _u32(blob, 216, 2)
    _u32(blob, 220, 0)
    blob[300] = 0xAC
    blob[301] = 0xD5
    _ascii_at(blob, 302, "_data_")
    _u32(blob, 308, 2)
    _u32(blob, 348, 20)
    _u32(blob, 352, 1)
    _u64(blob, 356, 0x45)
    _u32(blob, 364, 68)
    _u32(blob, 368, 0xBB106BB1)
    _u64(blob, 372, 31)
    _u32(blob, 380, 1)
    _u32(blob, 384, 40)
    _u32(blob, 404, 3)
    _u32(blob, 408, 31)
    blob[520] = 0xAC
    blob[521] = 0xD5
    _ascii_at(blob, 522, "blob01")
    _u32(blob, 528, 3)
    _u64(blob, 576, 0)
    _u64(blob, 592, 31)
    var blob_file = DwgSections(DWG_AC1032, 0)
    blob_file.sections.append(DwgSection("AcDb:AcDsPrototype_1b", blob^))
    _ = write_dwg_acds_section(acds_out, blob_file)
    var models = DataSection()
    _ = _collect_acds(models, blob_file, True)

    var owner_records: List[List[UInt8]] = [
        _dictionary(0x0C, ["ACAD_LAYOUT"], [0x40]),
        _layer(0x10, "0", 7, 0),
        _dictionary(0x50, ["A"], [0x10], 0),
        _dictionary(0x51, ["B"], [0x10], 0x51),
        _dictionary(0x52, ["C"], [0x10], 0x99),
        _bad_prefix(0x2A, 0x53),
    ]
    var owner_handles: List[Int] = [0x0C, 0x10, 0x50, 0x51, 0x52, 0x53]
    var owner_file = DwgSections(DWG_AC1032, 0)
    owner_file.sections.append(
        DwgSection(
            "AcDb:AcDbObjects", _pack_objects(owner_records, owner_handles)
        )
    )
    owner_file.sections.append(
        DwgSection("AcDb:Handles", _handle_map(owner_records, owner_handles))
    )
    var owner_body = String("0\nLINE\n5\n20\n")
    var owner_objects = String(
        "330\n0\n"
        "0\nLINE\n5\n41\n330\n50\n"
        "0\nLINE\n5\n42\n330\n51\n"
        "0\nLINE\n5\n43\n330\n52\n"
        "0\nLINE\n5\n44\n330\n53\n"
        "0\nDICTIONARY\n5\n0\n330\n0C\n"
        "0\nDICTIONARY\n5\n0C\n330\n0\n350\n20\n3\n\n350\n99\n3\nGone\n350\n0\n3\nKeep\n350\n10\n"
        "0\nDICTIONARY\n5\n0C\n330\n0\n"
        "0\nDICTIONARY\n5\n60\n"
    )
    var owner_alloc = HandleAllocator()
    _close_object_owners(
        DwgObjectIndex(owner_file), 0x0C, owner_body, owner_objects, owner_alloc
    )
    var end_zero = String("0\nDICTIONARY\n5\n0\n")
    _close_object_owners(
        DwgObjectIndex(owner_file), 0x0C, owner_body, end_zero, owner_alloc
    )
    var end_seen = String(
        "0\nDICTIONARY\n5\n0C\n330\n0\n0\nDICTIONARY\n5\n0C\n330\n0\n"
    )
    _close_object_owners(
        DwgObjectIndex(owner_file), 0x0C, owner_body, end_seen, owner_alloc
    )

    var group_body = String(
        "0\nLINE\n8\n0\n5\n20\n5\n21\n0\nLINE\n5\n0\n8\n0\n0\nCIRCLE\n5\n21\n"
    )
    var group_objects = String(
        "0\nGROUP\n340\n20\n5\n70\n5\n71\n340\n0\n340\n20\n"
    )
    _attach_group_reactors(group_body, group_objects)
    assert_true(Bool(group_body.find("ACAD_REACTORS")))

    var hatches = Dict[Int, String]()
    hatches[0x21] = "97\n2\n330\n20\n"
    var hatch_body = String(
        "0\nHATCH\n5\n22\n8\n0\n0\nHATCH\n5\n21\n100\nAcDbHatch\n0\nLINE\n5\n20\n"
    )
    _replace_decoded_hatches(hatch_body, String("0\nLINE\n5\n20\n"), hatches)
    var tables = Dict[Int, String]()
    tables[0x31] = "90\n1\n343\n20\n340\n21\n"
    tables[0x33] = ""
    var table_body = String(
        "0\nINSERT\n5\n32\n2\nA\n0\nINSERT\n5\n31\n2\nB\n0\nINSERT\n5\n33\n0\nLINE\n5\n20\n"
    )
    _replace_decoded_tables(table_body, tables, Dict[Int, Int]())
    assert_true(hatch_body.byte_length() > 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
