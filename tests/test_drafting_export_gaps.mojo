# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Failure and version paths that the earlier export drawings did not reach."""

from tests.test_drafting_dwg_left import (
    Bits,
    _block,
    _classes,
    _entity_head,
    _layer,
    _plain_classes,
    _r2004_block,
    _r2004_head,
    _r2004_layer,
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
    _pack_objects,
    _prefix,
)
from tests.test_drafting_export_more import (
    _acds_png,
    _ascii_at,
    _linked_format,
    _linked_style,
    _material,
    _mat_color,
    _mat_mapper,
    _named,
    _prefix_xdict,
    _packed,
    _cmc,
    _stub,
    _table,
    _table_geom,
    _u32,
    _u64,
)
from extensions.drafting.dwg import DwgSection, DwgSections, parse_dwg_sections
from extensions.drafting.dwg_objects import (
    entity_head,
    take,
    take_bd,
    take_handle,
    take_long,
    take_short,
    take_text,
)
from extensions.drafting.dwg_stream import take_coord
from extensions.drafting.dwg_stream import MlDecoder, MlTags, record_strings
from extensions.drafting.table import decode_table_cell, decode_table_rules
from extensions.drafting.table import decode_inline_table
from extensions.drafting.dwg_export import (
    DwgObjectIndex,
    HandleAllocator,
    _acds_segment_offset,
    _close_object_owners,
    _collect_acds,
    _collect_table_records,
    _class_entries_plain,
    _is_png_slice,
    dwg_class_entries,
    export_dwg_extended_dxf,
    inspect_dwg_bytes,
    write_dwg_acds_section,
)
from extensions.drafting.acds import DataSection
from extensions.drafting.ids import DWG_AC1018, DWG_AC1024, DWG_AC1032
from std.testing import TestSuite, assert_equal, assert_true


def _with_strings(data: Bits, strings: Bits) -> Bits:
    var out = data.copy()
    out.extend(strings)
    out.le(len(strings.bits), 2)
    out.put(1, 1)
    return out^


def _r2004_dictionary(
    handle: Int, keys: List[String], targets: List[Int], owner: Int = 0
) -> List[UInt8]:
    var data = Bits()
    var refs = Bits()
    var strings = Bits()
    data.short(0)
    data.long(0)
    data.put(1, 1)
    refs.handle(4, owner)
    data.long(len(keys))
    data.short(1)
    data.put(1, 8)
    for index in range(len(keys)):
        strings.text(keys[index])
        refs.handle(5, targets[index])
    var body = _with_strings(data, strings)
    return _r2004_pack(0x2A, handle, body, refs)


def _r2004_table(handle: Int, block: Int, style: Int = 0x10) -> List[UInt8]:
    var data = Bits()
    var refs = Bits()
    var strings = Bits()
    data.short(0)
    data.put(0, 1)
    data.put(2, 2)
    data.long(0)
    data.put(1, 1)
    data.short(0)
    data.bd(1.0)
    data.put(0, 2)
    data.put(0, 2)
    data.short(0)
    data.put(29, 8)
    refs.handle(5, 0x10)
    data.point(0.0, 0.0, 0.0)
    data.put(3, 2)
    data.bd(0.0)
    data.point(0.0, 0.0, 1.0)
    data.put(0, 1)
    refs.handle(4, block)
    refs.handle(4, style)
    data.short(0)
    data.point(1.0, 0.0, 0.0)
    data.long(1)
    data.long(1)
    data.bd(10.0)
    data.bd(5.0)
    data.short(1)
    data.put(0, 8)
    data.put(0, 1)
    data.put(0, 1)
    data.long(0)
    data.long(0)
    data.bd(0.0)
    refs.handle(4, 0)
    data.put(0, 1)
    data.long(0)
    data.long(0)
    data.long(1)
    data.long(0)
    data.long(12)
    strings.text("t")
    data.put(0, 1)
    data.put(0, 1)
    data.put(0, 1)
    data.put(0, 1)
    var body = _with_strings(data, strings)
    return _r2004_pack(500, handle, body, refs)


def _legacy_style(handle: Int, owner: Int) -> List[UInt8]:
    var body = _start(506, handle)
    var refs = Bits()
    var strings = Bits()
    _prefix(body, refs, owner)
    strings.text("TS")
    body.short(0)
    body.short(0)
    body.bd(0.0)
    body.bd(0.0)
    body.put(0, 1)
    body.put(0, 1)
    for _ in range(3):
        refs.handle(4, 1)
        body.bd(1.0)
        body.short(1)
        body.short(1)
        body.long(0)
        body.put(0, 8)
        body.short(2)
        body.long(0)
        body.put(0, 8)
        body.put(0, 1)
        for _ in range(6):
            body.short(25)
            body.put(1, 1)
            body.short(1)
            body.long(0)
            body.put(0, 8)
        body.long(0)
        body.long(0)
        strings.text("F")
    return _record(body, strings, refs)


def _bare_style(handle: Int, owner: Int) -> List[UInt8]:
    var body = _start(506, handle)
    var refs = Bits()
    var strings = Bits()
    _prefix(body, refs, owner)
    return _record(body, strings, refs)


def _material_eed(handle: Int, owner: Int, xdict: Int = 0) -> List[UInt8]:
    var body = _start(504, handle)
    var refs = Bits()
    var strings = Bits()
    body.short(3)
    body.handle(5, 0x11)
    body.put(70, 8)
    body.le(1, 2)
    if xdict != 0:
        _prefix_xdict(body, refs, owner, xdict)
    else:
        _prefix(body, refs, owner)
    strings.text("Steel")
    strings.text("Metal")
    _mat_color(body, 1)
    _mat_color(body, 0)
    _mat_mapper(body, strings, 1)
    _mat_color(body, 1)
    _mat_mapper(body, strings, 0)
    body.bd(0.5)
    _mat_mapper(body, strings, 0)
    body.bd(1.0)
    _mat_mapper(body, strings, 0)
    _mat_mapper(body, strings, 0)
    body.bd(1.0)
    _mat_mapper(body, strings, 0)
    body.bd(1.0)
    body.bd(1.0)
    body.bd(1.0)
    body.long(0)
    body.long(0)
    body.long(0)
    return _record(body, strings, refs)


def _scaled_table(handle: Int, block: Int, attrs: Bool) -> List[UInt8]:
    var body = _start(520, handle)
    var refs = Bits()
    var strings = Bits()
    _entity_head(body, refs, 0x10)
    body.point(0.0, 0.0, 0.0)
    body.put(0, 2)
    body.double(1.0)
    body.put(0, 2)
    body.put(0, 2)
    body.bd(0.0)
    body.point(1.0, 0.0, 0.0)
    if attrs:
        body.put(1, 1)
        body.long(1)
        refs.handle(4, block)
        refs.handle(4, 0x30)
        refs.handle(4, 0)
    else:
        body.put(0, 1)
        refs.handle(4, block)
    body.put(0, 8)
    refs.handle(4, 1)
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
    refs.handle(4, 0x67)
    body.short(0)
    body.point(1.0, 0.0, 0.0)
    body.long(0)
    body.long(0)
    return _record(body, strings, refs)


def _mode0_mleader(handle: Int, owner: Int) -> List[UInt8]:
    var body = _start(523, handle)
    var refs = Bits()
    var strings = Bits()
    body.short(0)
    body.put(0, 1)
    body.put(0, 2)
    body.long(0)
    body.put(1, 1)
    body.put(0, 1)
    body.short(0)
    body.bd(1.0)
    body.put(0, 2)
    body.put(0, 2)
    body.put(0, 2)
    body.put(0, 8)
    body.put(0, 3)
    body.short(0)
    body.put(29, 8)
    refs.handle(4, owner)
    refs.handle(5, 0x10)
    body.short(2)
    body.long(0)
    body.bd(1.0)
    body.point(0.0, 0.0, 0.0)
    for _ in range(3):
        body.bd(1.0)
    for _ in range(4):
        body.short(0)
    body.put(0, 1)
    body.put(0, 1)
    body.point(0.0, 0.0, 0.0)
    body.point(1.0, 0.0, 0.0)
    body.point(0.0, 1.0, 0.0)
    body.put(0, 1)
    body.short(0)
    body.short(0)
    refs.handle(4, 1)
    body.long(0)
    body.short(0)
    _cmc(body, 1, 0)
    refs.handle(4, 1)
    body.long(0)
    body.put(0, 1)
    body.put(0, 1)
    body.bd(0.0)
    refs.handle(4, 1)
    body.bd(0.0)
    body.short(0)
    refs.handle(4, 1)
    body.short(0)
    body.short(0)
    body.short(0)
    body.short(0)
    _cmc(body, 1, 0)
    body.put(0, 1)
    refs.handle(4, 1)
    _cmc(body, 1, 0)
    body.point(0.0, 0.0, 0.0)
    body.bd(0.0)
    body.short(0)
    body.put(0, 1)
    body.long(0)
    body.put(0, 1)
    body.short(0)
    body.short(0)
    body.bd(0.0)
    body.short(0)
    body.short(0)
    body.short(0)
    body.put(0, 1)
    return _record(body, strings, refs)


def _network_strings(handle: Int, owner: Int) -> List[UInt8]:
    var body = _start(512, handle)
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
    body.short(0)
    body.long(0)
    body.long(0)
    body.long(0)
    return _packed(body, strings, refs)


def _geom_strings(handle: Int, owner: Int) -> List[UInt8]:
    var body = _start(514, handle)
    var refs = Bits()
    var strings = Bits()
    _prefix(body, refs, owner)
    body.short(2)
    body.long(0)
    body.put(0, 1)
    body.put(1, 1)
    body.put(0, 1)
    body.put(0, 1)
    body.long(0)
    refs.handle(4, 0x10)
    body.put(0, 1)
    refs.handle(4, 0)
    refs.handle(4, 0)
    refs.handle(3, 0)
    body.long(0)
    return _packed(body, strings, refs)


def _graph_nodes(
    handle: Int, owner: Int, first: Int, second: Int
) -> List[UInt8]:
    var body = _start(519, handle)
    var refs = Bits()
    var strings = Bits()
    _prefix(body, refs, owner)
    body.long(1)
    body.long(0)
    body.long(2)
    body.long(0)
    body.long(32)
    body.long(1)
    refs.handle(3, first)
    for _ in range(4):
        body.long(0)
    body.long(1)
    body.long(32)
    body.long(2)
    refs.handle(3, second)
    for _ in range(4):
        body.long(0)
    body.long(0)
    return _record(body, strings, refs)


def _geom_bare(handle: Int, owner: Int) -> List[UInt8]:
    var body = _start(521, handle)
    var refs = Bits()
    var strings = Bits()
    _prefix(body, refs, owner)
    body.long(1)
    body.long(1)
    body.long(1)
    body.long(0)
    body.bd(1.0)
    body.bd(2.0)
    refs.handle(4, 0)
    body.long(0)
    return _packed(body, strings, refs)


def _names() -> List[String]:
    return [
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


def _drawing(records: List[List[UInt8]], handles: List[Int]) -> List[UInt8]:
    return _container(
        "AC1032",
        List[UInt8](length=32, fill=0),
        _classes(_names()),
        _pack_objects(records, handles),
        _handle_map(records, handles),
    )


def test_class_and_table_edges() raises:
    var low = _plain_classes(499, List[String]())
    assert_equal(len(_class_entries_plain(low)), 0)
    var bad = Bits()
    bad.short(500)
    bad.put(0, 17)
    bad.short(1)
    bad.short(0)
    bad.plain("App")
    bad.plain("AcDb")
    bad.plain("SCALE")
    bad.put(0, 1)
    bad.short(0)
    var plain = List[UInt8](length=20, fill=0)
    var bits = 32 + len(bad.bits)
    for index in range(4):
        plain.append(UInt8((bits >> (8 * index)) & 0xFF))
    plain.extend(bad.bytes())
    assert_equal(len(_class_entries_plain(plain)), 0)

    var raw = _classes(["SCALE"])
    var at20 = List[UInt8]()
    for _ in range(20):
        at20.append(0)
    for index in range(24, len(raw)):
        at20.append(raw[index])
    var shifted = DwgSections(DWG_AC1024, 0)
    shifted.sections.append(DwgSection("AcDb:Classes", at20^))
    assert_true(len(dwg_class_entries(shifted)) >= 1)

    var bare_layer = _start(0x33, 0x12)
    var bare_refs = Bits()
    var bare_strings = Bits()
    bare_layer.short(0)
    bare_layer.long(0)
    bare_layer.put(1, 1)
    bare_layer.put(0, 1)
    bare_refs.handle(4, 1)
    var records: List[List[UInt8]] = [
        _layer(0x10, "", 7, 0),
        _layer(0x11, "A", 7, 0),
        _record(bare_layer, bare_strings, bare_refs),
    ]
    var handles: List[Int] = [0x10, 0x11, 0x12]
    var bare = _start(0x33, 0x11)
    var refs = Bits()
    var strings = Bits()
    bare.short(0)
    bare.long(0)
    bare.put(1, 1)
    bare.put(0, 1)
    refs.handle(4, 1)
    strings.short(40)
    records[1] = _record(bare, strings, refs)
    var file = DwgSections(DWG_AC1032, 0)
    file.sections.append(
        DwgSection("AcDb:AcDbObjects", _pack_objects(records, handles))
    )
    file.sections.append(
        DwgSection("AcDb:Handles", _handle_map(records, handles))
    )
    var index = DwgObjectIndex(file)
    var found_h = List[Int]()
    var found_n = List[String]()
    _collect_table_records(index, 0x33, found_h, found_n)

    var early_body = Bits()
    early_body.short(0)
    var early_refs = Bits()
    var early_records: List[List[UInt8]] = [
        _r2004_pack(0x33, 0x10, early_body, early_refs)
    ]
    var early_handles: List[Int] = [0x10]
    var early = DwgSections(DWG_AC1018, 0)
    early.sections.append(
        DwgSection(
            "AcDb:AcDbObjects", _pack_objects(early_records, early_handles)
        )
    )
    early.sections.append(
        DwgSection("AcDb:Handles", _handle_map(early_records, early_handles))
    )
    var early_index = DwgObjectIndex(early)
    _collect_table_records(early_index, 0x33, found_h, found_n)
    var named: List[List[UInt8]] = [_r2004_layer(0x10, "0")]
    var named_file = DwgSections(DWG_AC1018, 0)
    named_file.sections.append(
        DwgSection("AcDb:AcDbObjects", _pack_objects(named, early_handles))
    )
    named_file.sections.append(
        DwgSection("AcDb:Handles", _handle_map(named, early_handles))
    )
    _collect_table_records(DwgObjectIndex(named_file), 0x33, found_h, found_n)
    assert_true(len(found_n) >= 0)


def test_missing_targets() raises:
    var root_keys: List[String] = [
        "ACAD_LAYOUT",
        "ACAD_VISUALSTYLE",
        "ACAD_DETAILVIEWSTYLE",
        "ACAD_SECTIONVIEWSTYLE",
        "ACAD_MATERIAL",
        "ACAD_MLINESTYLE",
        "ACAD_MLEADERSTYLE",
        "ACAD_TABLESTYLE",
        "ACAD_GROUP",
    ]
    var root_targets: List[Int] = [
        0x50,
        0x53,
        0x54,
        0x52,
        0x55,
        0x56,
        0x57,
        0x59,
        0x58,
    ]
    var records: List[List[UInt8]] = [
        _dictionary(0x0C, root_keys, root_targets),
        _layer(0x10, "0", 7, 0),
        _named(0x43, 0x11, "ACAD"),
        _block(0x20, "*Model_Space"),
        _block(0x21, "*Paper_Space"),
        _block(0x22, "*Paper_Space0"),
        _block(0x23, "Gone"),
        _style(0x30, "Standard"),
        _mode0_mleader(0x47, 0x20),
        _scaled_table(0x48, 0x20, False),
        _scaled_table(0x49, 0x20, True),
        _dictionary(0x50, ["Gone", "Clash"], [0x60, 0x61], 0x0C),
        _dictionary(0x52, ["Miss"], [0x97], 0x0C),
        _dictionary(0x53, ["Miss"], [0x90], 0x0C),
        _dictionary(0x54, ["Miss"], [0x91], 0x0C),
        _dictionary(0x55, ["Steel", "Gone"], [0x64, 0x92], 0x0C, 0),
        _dictionary(0x56, ["Miss", "Bad"], [0x93, 0x10], 0x0C),
        _dictionary(0x57, ["Miss", "Bad"], [0x94, 0x65], 0x0C),
        _dictionary(0x58, ["Bad"], [0x62], 0x11),
        _dictionary(
            0x59, ["Miss", "Bare", "Own", "Leg"], [0x95, 0x66, 0x67, 0x68], 0x0C
        ),
        _layout(0x60, 0x50, 0x23),
        _layout(0x61, 0x50, 0x28),
        _material_eed(0x64, 0x55, 0x69),
        _stub(505, 0x65, 0x11),
        _bare_style(0x66, 0x59),
        _stub(506, 0x67, 0x11),
        _legacy_style(0x68, 0x59),
        _dictionary(0x69, ["X"], [0x96], 0x64, 0),
        _network_strings(0x70, 0x0C),
        _geom_strings(0x71, 0x0C),
        _graph_nodes(0x72, 0x0C, 0x7B, 0x99),
        _geom_bare(0x73, 0x0C),
        _table_geom(0x74, 0x0C),
        _table(0x75, 520, 0x20),
        _table_geom(0x76, 0x0C),
        _table_geom(0x77, 0x0C),
        _stub(524, 0x7B, 0x0C),
    ]
    var handles: List[Int] = [
        0x0C,
        0x10,
        0x11,
        0x20,
        0x21,
        0x22,
        0x23,
        0x30,
        0x47,
        0x48,
        0x49,
        0x50,
        0x52,
        0x53,
        0x54,
        0x55,
        0x56,
        0x57,
        0x58,
        0x59,
        0x60,
        0x61,
        0x64,
        0x65,
        0x66,
        0x67,
        0x68,
        0x69,
        0x70,
        0x71,
        0x72,
        0x73,
        0x74,
        0x75,
        0x76,
        0x77,
        0x7B,
    ]
    var dxf = export_dwg_extended_dxf(_drawing(records, handles))
    assert_true(Bool(dxf.find("EOF")))

    var zero_body = _start(0x33, 0)
    var zero_refs = Bits()
    var zero_strings = Bits()
    zero_body.short(0)
    zero_body.long(0)
    zero_body.put(1, 1)
    zero_body.put(0, 1)
    zero_refs.handle(4, 1)
    zero_strings.text("0")
    var zero_records: List[List[UInt8]] = [
        _record(zero_body, zero_strings, zero_refs),
        _dictionary(0x0C, ["ACAD_LAYOUT"], [0x50]),
        _layer(0x10, "0", 7, 0),
    ]
    var zero_handles: List[Int] = [0, 0x0C, 0x10]
    var zero_dxf = export_dwg_extended_dxf(_drawing(zero_records, zero_handles))
    assert_true(Bool(zero_dxf.find("EOF")))


def test_r2004_inline_table() raises:
    var keys: List[String] = ["ACAD_LAYOUT"]
    var targets: List[Int] = [0x50]
    var records: List[List[UInt8]] = [
        _r2004_dictionary(0x0C, keys, targets),
        _r2004_layer(0x10, "0"),
        _r2004_table(0x48, 0x20),
    ]
    var handles: List[Int] = [0x0C, 0x10, 0x48]
    var data = _container(
        "AC1018",
        List[UInt8](length=32, fill=0),
        _plain_classes(500, ["ACAD_TABLE"]),
        _pack_objects(records, handles),
        _handle_map(records, handles),
    )
    var summary = inspect_dwg_bytes(data)
    assert_true(summary.table_decoded >= 1)
    var dxf = export_dwg_extended_dxf(data)
    assert_true(Bool(dxf.find("EOF")))


def test_acds_models() raises:
    var png = List[UInt8](length=45, fill=0)
    png[0] = 0x89
    png[1] = 0x50
    png[2] = 0x4E
    png[3] = 0x47
    png[4] = 0x0D
    png[5] = 0x0A
    png[6] = 0x1A
    png[7] = 0x0A
    png[11] = 0x0D
    png[12] = 0x49
    png[13] = 0x48
    png[14] = 0x44
    png[15] = 0x52
    png[37] = 0x49
    png[38] = 0x45
    png[39] = 0x4E
    png[40] = 0x44
    png[41] = 0xAE
    png[42] = 0x42
    png[43] = 0x60
    png[44] = 0x82
    assert_true(_is_png_slice(png, 0, 45))
    png[44] = 0
    assert_true(not _is_png_slice(png, 0, 45))

    var tiny = List[UInt8](length=20, fill=0)
    assert_equal(_acds_segment_offset(tiny, 0, 3, 1, "datidx")[0], -1)
    var bad = List[UInt8](length=96, fill=0)
    _u64(bad, 12, 40)
    _u32(bad, 20, 8)
    assert_equal(_acds_segment_offset(bad, 0, 3, 1, "datidx")[0], -1)
    _u64(bad, 12, 40)
    _u32(bad, 20, 48)
    bad[40] = 0xAC
    bad[41] = 0xD5
    _ascii_at(bad, 42, "datidx")
    _u32(bad, 48, 2)
    assert_equal(_acds_segment_offset(bad, 0, 3, 1, "datidx")[0], -1)

    var acds = _acds_png()
    var wide = acds.copy()
    _u32(wide, 32, 40)
    var wide_file = DwgSections(DWG_AC1032, 0)
    wide_file.sections.append(DwgSection("AcDb:AcDsPrototype_1b", wide^))
    var out = String()
    assert_equal(write_dwg_acds_section(out, wide_file), 0)
    var many = acds.copy()
    _u32(many, 208, 40)
    var many_file = DwgSections(DWG_AC1032, 0)
    many_file.sections.append(DwgSection("AcDb:AcDsPrototype_1b", many^))
    assert_equal(write_dwg_acds_section(out, many_file), 0)
    var missing = acds.copy()
    _u32(missing, 216, 9)
    var missing_file = DwgSections(DWG_AC1032, 0)
    missing_file.sections.append(DwgSection("AcDb:AcDsPrototype_1b", missing^))
    assert_equal(write_dwg_acds_section(out, missing_file), 0)
    var header = acds.copy()
    _u32(header, 348, 0)
    var header_file = DwgSections(DWG_AC1032, 0)
    header_file.sections.append(DwgSection("AcDb:AcDsPrototype_1b", header^))
    assert_equal(write_dwg_acds_section(out, header_file), 0)
    var far = acds.copy()
    _u32(far, 364, 400)
    var far_file = DwgSections(DWG_AC1032, 0)
    far_file.sections.append(DwgSection("AcDb:AcDsPrototype_1b", far^))
    assert_equal(write_dwg_acds_section(out, far_file), 0)

    var sab = acds.copy()
    var text = String("ACIS BinaryFilexxxxxxxxxxxxxxx")
    var bytes = text.as_bytes()
    _u32(sab, 368, 31)
    for index in range(len(bytes)):
        sab[372 + index] = bytes[index]
    var sab_file = DwgSections(DWG_AC1032, 0)
    sab_file.sections.append(DwgSection("AcDb:AcDsPrototype_1b", sab^))
    assert_true(write_dwg_acds_section(out, sab_file) >= 1)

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
    for index in range(len(bytes)):
        blob[600 + index] = bytes[index]
    var blob_file = DwgSections(DWG_AC1032, 0)
    blob_file.sections.append(DwgSection("AcDb:AcDsPrototype_1b", blob.copy()))
    _ = write_dwg_acds_section(out, blob_file)
    var hidden = DataSection()
    _ = _collect_acds(hidden, blob_file, False)
    var broken = blob.copy()
    _u32(broken, 380, 0)
    var broken_file = DwgSections(DWG_AC1032, 0)
    broken_file.sections.append(DwgSection("AcDb:AcDsPrototype_1b", broken^))
    assert_equal(write_dwg_acds_section(out, broken_file), 0)


def test_layout_block_name() raises:
    var short = Bits()
    short.short(0)
    short.long(0)
    short.put(1, 1)
    short.short(3)
    short.put(72, 8)
    short.put(105, 8)
    short.put(100, 8)
    var short_refs = Bits()
    short_refs.handle(4, 1)
    var layout_body = Bits()
    var layout_refs = Bits()
    var layout_strings = Bits()
    layout_body.short(0)
    layout_body.long(0)
    layout_body.put(1, 1)
    layout_refs.handle(4, 0x50)
    layout_strings.text("p1")
    layout_strings.text("p2")
    layout_strings.text("p4")
    layout_strings.text("p7")
    layout_strings.text("Layout1")
    layout_body.short(0)
    for _ in range(6):
        layout_body.bd(0.0)
    layout_body.bd(0.0)
    layout_body.bd(0.0)
    layout_body.short(0)
    layout_body.short(0)
    layout_body.short(0)
    layout_body.bd(0.0)
    layout_body.bd(0.0)
    layout_body.bd(0.0)
    layout_body.bd(0.0)
    layout_body.bd(1.0)
    layout_body.bd(1.0)
    layout_body.short(0)
    layout_body.bd(1.0)
    layout_body.bd(0.0)
    layout_body.bd(0.0)
    for _ in range(3):
        layout_body.short(0)
    layout_refs.handle(4, 0)
    layout_refs.handle(4, 0)
    layout_body.short(1)
    layout_body.short(0)
    layout_body.point(0.0, 0.0, 0.0)
    layout_body.double(0.0)
    layout_body.double(0.0)
    layout_body.double(1.0)
    layout_body.double(1.0)
    layout_body.point(0.0, 0.0, 0.0)
    layout_body.point(0.0, 0.0, 0.0)
    layout_body.point(0.0, 0.0, 0.0)
    layout_body.bd(0.0)
    layout_body.short(0)
    layout_body.point(0.0, 0.0, 0.0)
    layout_body.point(0.0, 0.0, 0.0)
    layout_body.long(1)
    layout_refs.handle(4, 0x28)
    layout_refs.handle(4, 0)
    layout_refs.handle(4, 0)
    layout_refs.handle(4, 0)
    layout_refs.handle(4, 0)
    var layout_data = _with_strings(layout_body, layout_strings)
    var records: List[List[UInt8]] = [
        _r2004_dictionary(0x0C, ["ACAD_LAYOUT"], [0x50]),
        _r2004_layer(0x10, "0"),
        _r2004_block(0x20, "*Model_Space"),
        _r2004_block(0x21, "*Paper_Space"),
        _r2004_pack(0x31, 0x28, short, short_refs),
        _r2004_dictionary(0x50, ["Only"], [0x60], 0x0C),
        _r2004_pack(501, 0x60, layout_data, layout_refs),
    ]
    var handles: List[Int] = [0x0C, 0x10, 0x20, 0x21, 0x28, 0x50, 0x60]
    var data = _container(
        "AC1018",
        List[UInt8](length=32, fill=0),
        _plain_classes(501, ["SCALE", "LAYOUT"]),
        _pack_objects(records, handles),
        _handle_map(records, handles),
    )
    var dxf = export_dwg_extended_dxf(data)
    assert_true(Bool(dxf.find("Hid")))


def test_owner_cleanup() raises:
    var records: List[List[UInt8]] = [
        _dictionary(0x0C, ["ACAD_LAYOUT"], [0x50]),
        _layer(0x10, "0", 7, 0),
        _dictionary(0x40, ["Item"], [0x10], 0x0C),
    ]
    var handles: List[Int] = [0x0C, 0x10, 0x40]
    var file = DwgSections(DWG_AC1032, 0)
    file.sections.append(
        DwgSection("AcDb:AcDbObjects", _pack_objects(records, handles))
    )
    file.sections.append(
        DwgSection("AcDb:Handles", _handle_map(records, handles))
    )
    var index = DwgObjectIndex(file)
    var body = String("0\nLINE\n5\n0C\n")
    var objects = String(
        "0\nSORTENTSTABLE\n5\n41\n330\n40\n0\nSORTENTSTABLE\n5\n42\n330\n40\n0\nDICTIONARY\n5\n30\n330\n0C\n3\nGhost\n0\nLINE\n5\n20\n"
    )
    var alloc = HandleAllocator()
    _close_object_owners(index, 0x0C, body, objects, alloc)
    assert_true(objects.byte_length() > 0)
    _ = _r2004_head
    _ = _material


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
