# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Synthetic DWG bytes for the export and inspection entry points."""

from extensions.drafting.drawing import Drawing, circle_entity, line_entity
from extensions.drafting.ids import LayerId
from tests.test_drafting_dwg_left import (
    Bits,
    _acds,
    _block,
    _classes,
    _layer,
    _plain_classes,
    _record,
    _start,
    _style,
    _text,
)
from extensions.drafting.dwg import (
    DATA_PAGE_MASK,
    DATA_PAGE_TYPE,
    PAGE_MAP_TYPE,
    SECTION_MAP_TYPE,
    DwgSection,
    DwgSections,
)
from extensions.drafting.dwg_export import (
    DecodedMLeader,
    DwgClassEntry,
    DwgObjectIndex,
    HandleAllocator,
    _acds_segment_offset,
    _append_decoded_mleaders,
    _append_dxf_body_from_drawing,
    _attach_group_reactors,
    _class_entries_at,
    _class_entries_plain,
    _close_object_owners,
    _collect_emitted_handles,
    _collect_table_records,
    _emit_dict_entry,
    _emit_normalized_entity,
    _filter_hatch_boundary_refs,
    _find_class_type,
    _find_table_handle,
    _has_ascii6,
    _hex_upper,
    _is_png_slice,
    _is_sab_header,
    _lower_ascii,
    _parse_dxf_code,
    _parse_dxf_pairs,
    _parse_hex_handle,
    _populate_extents_from_drawing,
    _replace_decoded_hatches,
    _replace_decoded_tables,
    _version_code,
    _version_year,
    decode_dwg_header_from_sections,
    dwg_class_entries,
    export_dwg_extended_dxf,
    inspect_dwg_bytes,
    inspect_dwg_file,
    read_dwg_header_summary,
    read_dwg_root_dictionary_from_sections,
    write_dwg_acds_section,
    write_dwg_classes_section,
    write_dwg_header_dxf,
)
from extensions.drafting.header import DwgHeaderMetadata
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
from extensions.sdf.vector import v3
from std.pathlib import Path
from std.testing import TestSuite, assert_equal, assert_true


def _ascii(text: String) -> List[UInt8]:
    var out = List[UInt8]()
    for byte in text.as_bytes():
        out.append(byte)
    return out^


def _put32(mut out: List[UInt8], value: Int):
    out.append(UInt8(value & 0xFF))
    out.append(UInt8((value >> 8) & 0xFF))
    out.append(UInt8((value >> 16) & 0xFF))
    out.append(UInt8((value >> 24) & 0xFF))


def _set32(mut out: List[UInt8], at: Int, value: Int):
    out[at] = UInt8(value & 0xFF)
    out[at + 1] = UInt8((value >> 8) & 0xFF)
    out[at + 2] = UInt8((value >> 16) & 0xFF)
    out[at + 3] = UInt8((value >> 24) & 0xFF)


def _system_page(type: Int, body: List[UInt8]) -> List[UInt8]:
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
    page: Int,
):
    _put32(map, size)
    _put32(map, 0)
    _put32(map, 1)
    _put32(map, size if size > 0 else 1)
    _put32(map, 0)
    _put32(map, 1)
    _put32(map, page + 1)
    _put32(map, 0)
    var bytes = _ascii(name)
    for index in range(64):
        map.append(bytes[index] if index < len(bytes) else UInt8(0))
    _put32(map, page)
    _put32(map, 0)
    _put32(map, 0)
    _put32(map, 0)


def _handles() -> List[UInt8]:
    var out = List[UInt8]()
    out.append(0)
    out.append(2)
    out.append(0)
    out.append(0)
    return out^


def _container(
    version: String,
    header: List[UInt8],
    classes: List[UInt8],
    objects: List[UInt8],
    handles: List[UInt8],
) -> List[UInt8]:
    var bodies: List[List[UInt8]] = [
        header.copy(),
        classes.copy(),
        objects.copy(),
        handles.copy(),
    ]
    var names: List[String] = [
        "AcDb:Header",
        "AcDb:Classes",
        "AcDb:AcDbObjects",
        "AcDb:Handles",
    ]
    var out = _ascii(version)
    while len(out) < 0x100:
        out.append(0)
    out[11] = 3
    var sizes = List[Int]()
    var pages = List[Int]()
    for index in range(len(bodies)):
        var page = _data_page(len(out), index + 2, 0, bodies[index])
        sizes.append(len(page))
        pages.append(index + 1)
        out.extend(page.copy())
    var map = List[UInt8]()
    _put32(map, len(bodies))
    for _ in range(16):
        map.append(0)
    for index in range(len(bodies)):
        _description(map, names[index], len(bodies[index]), pages[index])
    var info = _system_page(SECTION_MAP_TYPE, map)
    var info_id = len(bodies) + 1
    sizes.append(len(info))
    out.extend(info.copy())
    var map_address = len(out) - 0x100
    var page_map = List[UInt8]()
    for index in range(len(sizes)):
        _put32(page_map, index + 1)
        _put32(page_map, sizes[index])
    out.extend(_system_page(PAGE_MAP_TYPE, page_map).copy())
    var block = _ascii("AcFssFcAJMB")
    while len(block) < 0x6C:
        block.append(0)
    _set32(block, 0x54, map_address)
    _set32(block, 0x5C, info_id)
    var seed = 1
    for index in range(0x6C):
        seed = (seed * 0x343FD + 0x269EC3) & 0xFFFFFFFF
        out[0x80 + index] = block[index] ^ UInt8((seed >> 16) & 0xFF)
    return out^


def _file(version: String) -> List[UInt8]:
    return _container(
        version,
        List[UInt8](length=32, fill=0),
        List[UInt8](length=32, fill=0),
        List[UInt8](length=8, fill=0),
        _handles(),
    )


def _sections(version: DwgVersion) -> DwgSections:
    var file = DwgSections(version, 0)
    file.sections.append(
        DwgSection("AcDb:Header", List[UInt8](length=16, fill=0))
    )
    file.sections.append(
        DwgSection("AcDb:Classes", List[UInt8](length=32, fill=0))
    )
    file.sections.append(
        DwgSection("AcDb:AcDbObjects", List[UInt8](length=8, fill=0))
    )
    file.sections.append(DwgSection("AcDb:Handles", _handles()))
    return file^


def test_versions_and_helpers() raises:
    var versions: List[DwgVersion] = [
        DWG_AC1012,
        DWG_AC1014,
        DWG_AC1015,
        DWG_AC1018,
        DWG_AC1021,
        DWG_AC1024,
        DWG_AC1027,
        DWG_AC1032,
        DwgVersion(0),
    ]
    for index in range(len(versions)):
        _ = _version_code(versions[index])
        _ = _version_year(versions[index])
    assert_equal(_hex_upper(0), "0")
    assert_equal(_hex_upper(26), "1A")
    assert_equal(_parse_hex_handle("1a"), 26)
    assert_equal(_parse_hex_handle(" 1A"), 26)
    assert_equal(_parse_hex_handle("zz"), 0)
    assert_equal(_lower_ascii("Ab"), "ab")
    assert_true(not _parse_dxf_code(""))
    assert_true(not _parse_dxf_code("12345"))
    assert_true(not _parse_dxf_code("1a"))
    assert_true(not _parse_dxf_code("2000"))
    assert_equal(_parse_dxf_code("10").value(), 10)
    var empty = List[UInt8]()
    assert_true(not _has_ascii6(empty, 0, "blob01"))
    assert_true(not _is_sab_header(empty, 0, 0))
    assert_true(not _is_png_slice(empty, 0, 0))
    var known = Dict[Int, Bool]()
    _collect_emitted_handles("5\n1A\n105\n2\n0\nLINE\n", known)
    assert_true(26 in known)
    var dict_out = String()
    _emit_dict_entry(dict_out, "X", 0)
    _emit_dict_entry(dict_out, "Y", 3)
    var classes = Dict[Int, String]()
    classes[500] = "SCALE"
    assert_equal(_find_class_type(classes, "SCALE"), 500)
    assert_equal(_find_class_type(classes, "NONE"), 0)
    var meta = DwgHeaderMetadata()
    var drawing = Drawing()
    _populate_extents_from_drawing(meta, drawing)
    meta.model_max = v3(1.0, 0.0, 0.0)
    _populate_extents_from_drawing(meta, drawing)
    drawing.entities.append(
        line_entity(LayerId(0), v3(-1.0, 2.0, 0.0), v3(4.0, -3.0, 1.0))
    )
    drawing.entities.append(
        line_entity(LayerId(0), v3(-4.0, 5.0, -2.0), v3(1.0, 6.0, 3.0))
    )
    drawing.entities.append(circle_entity(LayerId(0), v3(0.0, 0.0, 0.5), 2.0))
    meta = DwgHeaderMetadata()
    _populate_extents_from_drawing(meta, drawing)
    assert_true(meta.model_min.x == -4.0)
    assert_true(meta.model_max.y == 6.0)
    var blank = List[UInt8](length=8, fill=0)
    assert_equal(len(_class_entries_at(blank, 0)), 0)
    assert_equal(len(_class_entries_at(blank, 24)), 0)
    assert_equal(len(_class_entries_plain(blank)), 0)
    var entries = List[DwgClassEntry]()
    var entry = DwgClassEntry()
    entry.dxf_name = "IMAGE"
    entry.cpp_name = "AcDbRasterImage"
    entry.app_name = "ISM"
    entries.append(entry^)
    var skipped = DwgClassEntry()
    entries.append(skipped^)
    var class_dxf = String()
    write_dwg_classes_section(class_dxf, entries)
    assert_true(Bool(class_dxf.find("IMAGE")))
    var acds = String()
    assert_equal(write_dwg_acds_section(acds, _sections(DWG_AC1032)), 0)


def test_section_readers() raises:
    var versions: List[DwgVersion] = [
        DWG_AC1012,
        DWG_AC1014,
        DWG_AC1015,
        DWG_AC1018,
        DWG_AC1021,
        DWG_AC1024,
        DWG_AC1027,
        DWG_AC1032,
    ]
    for index in range(len(versions)):
        var file = _sections(versions[index])
        _ = decode_dwg_header_from_sections(file)
        _ = dwg_class_entries(file)
        var root = read_dwg_root_dictionary_from_sections(file)
        assert_equal(root.handle, 0)
        var missing = DwgSections(versions[index], 0)
        _ = decode_dwg_header_from_sections(missing)
        _ = dwg_class_entries(missing)
        _ = DwgObjectIndex(missing)


def test_synthetic_file() raises:
    var names: List[String] = [
        "AC1018",
        "AC1024",
        "AC1027",
        "AC1032",
    ]
    for index in range(len(names)):
        var data = _file(names[index])
        var summary = inspect_dwg_bytes(data)
        assert_true(summary.version_year >= 2004)
        var header = read_dwg_header_summary(data)
        _ = header
        var dxf = write_dwg_header_dxf(data)
        assert_true(Bool(dxf.find("HEADER")))
        var exported = export_dwg_extended_dxf(data)
        assert_true(Bool(exported.find("EOF")))
    var path = Path("/tmp/threemojo_export.dwg")
    path.write_bytes(_file("AC1032"))
    var from_file = inspect_dwg_file("/tmp/threemojo_export.dwg")
    assert_equal(from_file.version_code, "AC1032")


def _prefix(mut body: Bits, mut refs: Bits, owner: Int):
    body.short(0)
    body.long(0)
    body.put(1, 1)
    body.put(0, 1)
    refs.handle(4, owner)


def _dictionary(
    handle: Int,
    keys: List[String],
    targets: List[Int],
    owner: Int = 0,
    hardowner: Int = 1,
) -> List[UInt8]:
    var body = _start(0x2A, handle)
    var refs = Bits()
    var strings = Bits()
    _prefix(body, refs, owner)
    body.long(len(keys))
    body.short(1)
    body.put(hardowner, 8)
    for index in range(len(keys)):
        strings.text(keys[index])
        refs.handle(5, targets[index])
    return _record(body, strings, refs)


def _handle_map(records: List[List[UInt8]], handles: List[Int]) -> List[UInt8]:
    var objects = List[UInt8]()
    var map = List[UInt8]()
    map.append(0)
    map.append(0)
    var last_handle = 0
    var last_offset = 0
    for index in range(len(records)):
        map.append(UInt8(handles[index] - last_handle))
        var step = len(objects) - last_offset
        if step >= 64:
            map.append(UInt8(0x80 | (step & 0x7F)))
            map.append(UInt8(step >> 7))
        else:
            map.append(UInt8(step))
        last_handle = handles[index]
        last_offset = len(objects)
        objects.extend(records[index].copy())
    map[1] = UInt8(len(map))
    map.append(0)
    map.append(0)
    return map^


def test_drawing_file() raises:
    var keys: List[String] = [
        "ACAD_LAYOUT",
        "ACAD_SCALELIST",
        "ACAD_VISUALSTYLE",
        "ACAD_GROUP",
        "ACAD_MATERIAL",
        "ACAD_MLEADERSTYLE",
        "ACAD_MLINESTYLE",
        "ACAD_TABLESTYLE",
        "ACAD_IMAGE_DICT",
        "ACAD_COLOR",
    ]
    var targets: List[Int] = [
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
    ]
    var records: List[List[UInt8]] = [
        _dictionary(0x0C, keys, targets),
        _layer(0x10, "0", 7, 0),
        _block(0x20, "Door"),
        _text(0x40, 0x30),
    ]
    var handles: List[Int] = [0x0C, 0x10, 0x20, 0x40]
    var objects = List[UInt8]()
    for index in range(len(records)):
        objects.extend(records[index].copy())
    var names: List[String] = ["IMAGE", "LAYOUT"]
    var data = _container(
        "AC1032",
        List[UInt8](length=32, fill=0),
        _classes(names),
        objects,
        _handle_map(records, handles),
    )
    var summary = inspect_dwg_bytes(data)
    assert_true(summary.object_count >= 4)
    var dxf = export_dwg_extended_dxf(data)
    assert_true(Bool(dxf.find("EOF")))


def _scale(handle: Int, owner: Int) -> List[UInt8]:
    var body = _start(500, handle)
    var refs = Bits()
    var strings = Bits()
    _prefix(body, refs, owner)
    body.short(0)
    strings.text("1:1")
    body.bd(1.0)
    body.bd(1.0)
    body.put(0, 1)
    return _record(body, strings, refs)


def _group(handle: Int, owner: Int, member: Int) -> List[UInt8]:
    var body = _start(0x48, handle)
    var refs = Bits()
    var strings = Bits()
    _prefix(body, refs, owner)
    body.short(1)
    body.short(1)
    body.long(1)
    refs.handle(4, member)
    strings.text("Grp")
    return _record(body, strings, refs)


def _layout(handle: Int, owner: Int, block: Int) -> List[UInt8]:
    var body = _start(501, handle)
    var refs = Bits()
    var strings = Bits()
    _prefix(body, refs, owner)
    strings.text("p1")
    strings.text("p2")
    strings.text("p4")
    strings.text("p7")
    strings.text("Layout1")
    body.short(0)
    for _ in range(6):
        body.bd(0.0)
    body.bd(0.0)
    body.bd(0.0)
    body.short(0)
    body.short(0)
    body.short(0)
    body.bd(0.0)
    body.bd(0.0)
    body.bd(0.0)
    body.bd(0.0)
    body.bd(1.0)
    body.bd(1.0)
    body.short(0)
    body.bd(1.0)
    body.bd(0.0)
    body.bd(0.0)
    for _ in range(3):
        body.short(0)
    refs.handle(4, 0)
    refs.handle(4, 0)
    body.short(1)
    body.short(0)
    body.point(0.0, 0.0, 0.0)
    body.double(0.0)
    body.double(0.0)
    body.double(1.0)
    body.double(1.0)
    body.point(0.0, 0.0, 0.0)
    body.point(0.0, 0.0, 0.0)
    body.point(0.0, 0.0, 0.0)
    body.bd(0.0)
    body.short(0)
    body.point(0.0, 0.0, 0.0)
    body.point(0.0, 0.0, 0.0)
    body.long(1)
    refs.handle(4, block)
    refs.handle(4, 0)
    refs.handle(4, 0)
    refs.handle(4, 0)
    refs.handle(4, 0)
    return _record(body, strings, refs)


def _visual(handle: Int, owner: Int) -> List[UInt8]:
    var schema: List[Int] = [
        0,
        0,
        0,
        0,
        1,
        1,
        2,
        0,
        0,
        2,
        2,
        0,
        0,
        1,
        0,
        2,
        1,
        0,
        0,
        0,
        2,
        0,
        0,
        0,
        3,
        0,
        1,
        0,
        3,
        3,
        3,
        3,
        3,
        3,
        3,
        3,
        3,
        0,
        1,
        1,
        0,
        2,
        0,
        0,
        2,
        3,
        0,
        0,
        0,
        3,
        0,
        2,
        1,
        0,
        4,
        3,
        1,
        1,
    ]
    var body = _start(502, handle)
    var refs = Bits()
    var strings = Bits()
    body.short(0)
    body.long(1)
    body.put(0, 1)
    body.put(0, 1)
    refs.handle(4, owner)
    refs.handle(4, owner)
    refs.handle(4, 0)
    strings.text("Realistic")
    body.short(1)
    body.short(2)
    body.put(0, 1)
    for index in range(58):
        var kind = schema[index]
        if kind == 0:
            body.long(1)
        elif kind == 1:
            body.bd(1.0)
        elif kind == 2:
            body.short(0)
            body.long(0xC0000000)
            body.put(0, 8)
        elif kind == 3:
            body.put(1, 1)
        else:
            strings.text("S")
        body.long(1)
    return _record(body, strings, refs)


def _mline(handle: Int, owner: Int, type: Int = 503) -> List[UInt8]:
    var body = _start(type, handle)
    var refs = Bits()
    var strings = Bits()
    _prefix(body, refs, owner)
    body.short(0x221)
    body.short(7)
    body.long(0xC0000000)
    body.put(0, 8)
    body.bd(1.57)
    body.bd(1.57)
    body.put(1, 8)
    body.bd(0.5)
    body.short(1)
    body.long(0xC1000000)
    body.put(0, 8)
    strings.text("Wall")
    strings.text("desc")
    refs.handle(4, 0x0F)
    return _record(body, strings, refs)


def _pack_objects(
    records: List[List[UInt8]], handles: List[Int]
) -> List[UInt8]:
    var objects = List[UInt8]()
    for index in range(len(records)):
        objects.extend(records[index].copy())
    return objects^


def test_rich_drawing() raises:
    var root_keys: List[String] = [
        "ACAD_LAYOUT",
        "ACAD_SCALELIST",
        "ACAD_VISUALSTYLE",
        "ACAD_GROUP",
        "ACAD_MLINESTYLE",
        "ACAD_DETAILVIEWSTYLE",
        "ACAD_SECTIONVIEWSTYLE",
    ]
    var root_targets: List[Int] = [0x50, 0x51, 0x52, 0x53, 0x56, 0x5A, 0x5B]
    var one: List[String] = ["Item"]
    var records: List[List[UInt8]] = [
        _dictionary(0x0C, root_keys, root_targets),
        _layer(0x10, "0", 7, 0),
        _block(0x20, "Door"),
        _style(0x30, "Standard"),
        _text(0x40, 0x30),
        _dictionary(0x50, one, [0x60], 0x0C),
        _dictionary(0x51, one, [0x61], 0x0C),
        _dictionary(0x52, one, [0x62], 0x0C),
        _dictionary(0x53, one, [0x63], 0x0C),
        _dictionary(0x56, one, [0x66], 0x0C),
        _dictionary(0x5A, one, [0x6A], 0x0C),
        _dictionary(0x5B, one, [0x6B], 0x0C),
        _layout(0x60, 0x50, 0x20),
        _scale(0x61, 0x51),
        _visual(0x62, 0x52),
        _group(0x63, 0x53, 0x40),
        _mline(0x66, 0x56),
    ]
    var handles: List[Int] = [
        0x0C,
        0x10,
        0x20,
        0x30,
        0x40,
        0x50,
        0x51,
        0x52,
        0x53,
        0x56,
        0x5A,
        0x5B,
        0x60,
        0x61,
        0x62,
        0x63,
        0x66,
    ]
    var names: List[String] = [
        "SCALE",
        "LAYOUT",
        "VISUALSTYLE",
        "MLINESTYLE",
    ]
    var data = _container(
        "AC1032",
        List[UInt8](length=32, fill=0),
        _classes(names),
        _pack_objects(records, handles),
        _handle_map(records, handles),
    )
    var summary = inspect_dwg_bytes(data)
    assert_true(summary.root.handle == 0x0C)
    assert_true(summary.layout_count >= 1)
    assert_true(summary.scale_decoded >= 1)
    assert_true(summary.visualstyle_count >= 1)
    assert_true(summary.group_count >= 1)
    assert_true(summary.mline_style_count >= 1)
    var dxf = export_dwg_extended_dxf(data)
    assert_true(Bool(dxf.find("LAYOUT")))
    assert_true(Bool(dxf.find("SCALE")))
    assert_true(Bool(dxf.find("GROUP")))
    assert_true(Bool(dxf.find("MLINESTYLE")))


def _png() -> List[UInt8]:
    var data = List[UInt8](length=45, fill=0)
    var head: List[UInt8] = [
        0x89,
        0x50,
        0x4E,
        0x47,
        0x0D,
        0x0A,
        0x1A,
        0x0A,
        0x00,
        0x00,
        0x00,
        0x0D,
        0x49,
        0x48,
        0x44,
        0x52,
    ]
    var tail: List[UInt8] = [
        0x00,
        0x00,
        0x00,
        0x00,
        0x49,
        0x45,
        0x4E,
        0x44,
        0xAE,
        0x42,
        0x60,
        0x82,
    ]
    for index in range(len(head)):
        data[index] = head[index]
    for index in range(len(tail)):
        data[33 + index] = tail[index]
    return data^


def _sab() -> List[UInt8]:
    var text = String("ACIS BinaryFilexxxxxxxxxxxxxxx")
    var data = List[UInt8]()
    for byte in text.as_bytes():
        data.append(byte)
    while len(data) < 31:
        data.append(0)
    return data^


def test_helpers_and_postprocess() raises:
    assert_equal(_parse_hex_handle("a"), 10)
    assert_equal(_parse_hex_handle("\tB\r"), 11)
    assert_equal(_parse_hex_handle("G"), 0)
    assert_equal(_parse_dxf_code("0").value(), 0)
    assert_equal(_parse_dxf_code("1071").value(), 1071)
    assert_true(not _parse_dxf_code("-1"))
    assert_equal(_lower_ascii("a1"), "a1")
    var named = _ascii("xxblob01yy")
    assert_true(_has_ascii6(named, 2, "blob01"))
    assert_true(not _has_ascii6(named, 3, "blob01"))
    assert_true(not _has_ascii6(named, -1, "blob01"))
    var sab = _sab()
    assert_true(_is_sab_header(sab, 0, len(sab)))
    var asm = _ascii("ASM BinaryFilexxxxxxxxxxxxxxxxx")
    assert_true(_is_sab_header(asm, 0, len(asm)))
    var bad = _ascii("NOT BinaryFilexxxxxxxxxxxxxxxxx")
    assert_true(not _is_sab_header(bad, 0, len(bad)))
    assert_true(not _is_sab_header(sab, 0, 4))
    var png = _png()
    assert_true(_is_png_slice(png, 0, len(png)))
    png[0] = 0
    assert_true(not _is_png_slice(png, 0, len(png)))
    assert_true(not _is_png_slice(png, 0, 10))
    var known = Dict[Int, Bool]()
    _collect_emitted_handles("5\n0\n105\nA\n", known)
    assert_true(10 in known)
    var raw_pairs = String("0\nLINE\nhello\n1\nA")
    var pairs = _parse_dxf_pairs(raw_pairs, 0, raw_pairs.byte_length())
    assert_true(len(pairs[0]) >= 1)
    var layer_map = Dict[String, Int]()
    layer_map["A"] = 9
    var codes: List[Int] = [5, 330, 331, 1, 8]
    var vals: List[String] = ["1", "2", "A", "frame", "0"]
    var emitted = String()
    _emit_normalized_entity(
        emitted, "ATTRIB", codes, vals, 0, 5, 3, 4, layer_map
    )
    _emit_normalized_entity(
        emitted, "VIEWPORT", codes, vals, 0, 5, 3, 4, layer_map
    )
    _emit_normalized_entity(
        emitted, "TOLERANCE", codes, vals, 0, 5, 3, 0, layer_map
    )
    var handles: List[Int] = [1, 2]
    var names: List[String] = ["Zero", "Door"]
    assert_equal(_find_table_handle(handles, names, "door"), 2)
    assert_equal(_find_table_handle(handles, names, "none"), 0)

    var alloc = HandleAllocator()
    alloc.mark_used(0)
    alloc.mark_used(0x20)
    assert_equal(alloc.claim(0), 0x21)
    assert_equal(alloc.claim(0x20), 0x22)
    assert_equal(alloc.claim(0x40), 0x40)
    assert_true(alloc.next_seed() > 0x40)

    var file = _sections(DWG_AC1032)
    file.sections[1] = DwgSection("AcDb:Classes", _classes(["SCALE"]))
    var entries = dwg_class_entries(file)
    assert_true(len(entries) >= 1)
    var shifted = DwgSections(DWG_AC1024, 0)
    var raw_classes = _classes(["IMAGE"])
    var at20 = List[UInt8]()
    for _ in range(4):
        at20.append(0)
    for index in range(len(raw_classes) - 4):
        at20.append(raw_classes[index + 4])
    shifted.sections.append(DwgSection("AcDb:Classes", at20^))
    _ = dwg_class_entries(shifted)
    var plain = DwgSections(DWG_AC1018, 0)
    plain.sections.append(
        DwgSection("AcDb:Classes", _plain_classes(500, ["SCALE"]))
    )
    _ = dwg_class_entries(plain)
    var short_plain = List[UInt8](length=24, fill=0)
    assert_equal(len(_class_entries_plain(short_plain)), 0)
    short_plain[20] = 1
    assert_equal(len(_class_entries_plain(short_plain)), 0)

    var acds_file = DwgSections(DWG_AC1032, 0)
    acds_file.sections.append(DwgSection("AcDb:AcDsPrototype_1b", _acds()))
    var acds_out = String()
    _ = write_dwg_acds_section(acds_out, acds_file)
    var short_acds = DwgSections(DWG_AC1032, 0)
    short_acds.sections.append(
        DwgSection("AcDb:AcDsPrototype_1b", List[UInt8](length=8, fill=0))
    )
    assert_equal(write_dwg_acds_section(acds_out, short_acds), 0)
    var bad_magic = List[UInt8](length=56, fill=0)
    var magic_file = DwgSections(DWG_AC1032, 0)
    magic_file.sections.append(DwgSection("AcDb:AcDsPrototype_1b", bad_magic^))
    assert_equal(write_dwg_acds_section(acds_out, magic_file), 0)
    var seg = _acds()
    _ = _acds_segment_offset(seg, 104, 2, 1, "_data_")
    assert_equal(_acds_segment_offset(seg, 104, 2, 0, "_data_")[0], -1)
    assert_equal(_acds_segment_offset(seg, 104, 2, 9, "_data_")[0], -1)

    var index = DwgObjectIndex(_sections(DWG_AC1032))
    alloc.reserve_existing(index)
    assert_true(not index.find_record(0))
    assert_true(not index.find_record(99))
    var table_h = List[Int]()
    var table_n = List[String]()
    _collect_table_records(index, 0x33, table_h, table_n)

    var hatch = String(
        "97\n2\n330\nA\n330\nB\n1\nx\n97\nbad\n330\nC\n97\n1\n8\n0\n"
    )
    var hatch_known = Dict[Int, Bool]()
    hatch_known[10] = True
    var filtered = _filter_hatch_boundary_refs(hatch, hatch_known)
    assert_true(Bool(filtered.find("97")))
    var body = String("0\nHATCH\n5\nA\n100\nAcDbEntity\n0\nLINE\n5\nB\n")
    var decoded = Dict[Int, String]()
    decoded[10] = String("97\n1\n330\nA\n")
    _replace_decoded_hatches(body, String(), decoded)
    var body2 = String("0\nHATCH\n5\nA\n100\nAcDbHatch\n62\n1\n0\nLINE\n5\nB\n")
    _replace_decoded_hatches(body2, String(), decoded)
    var untouched = String("0\nHATCH\n5\nC\n100\nAcDbHatch\n")
    _replace_decoded_hatches(untouched, String(), decoded)
    var empty_h = Dict[Int, String]()
    _replace_decoded_hatches(untouched, String(), empty_h)

    var insert = String("0\nINSERT\n5\nA\n2\nT\n0\nLINE\n5\nB\n")
    var tables = Dict[Int, String]()
    tables[10] = String("343\n20\n340\n21\n90\n1\n")
    var block_map = Dict[Int, Int]()
    block_map[0x20] = 0x30
    _replace_decoded_tables(insert, tables, block_map)
    var insert2 = String("0\nINSERT\n5\nC\n2\nT\n")
    _replace_decoded_tables(insert2, tables, block_map)
    _replace_decoded_tables(insert2, empty_h, block_map)

    var leaders = List[DecodedMLeader]()
    leaders.append(DecodedMLeader(0x40, 2, 0, "", "1\nx\n"))
    leaders.append(DecodedMLeader(0x41, 1, 0, "0", "1\ny\n"))
    leaders.append(DecodedMLeader(0x42, 0, 0, "0", "1\nz\n"))
    leaders.append(DecodedMLeader(0x43, 0, 0x99, "0", "1\nw\n"))
    var leader_body = String(
        "0\nBLOCK_RECORD\n5\n1\n2\n*Model_Space\n0\nBLOCK_RECORD\n5\n2\n2\n*Paper_Space\n0\nENDSEC\n"
    )
    _append_decoded_mleaders(leader_body, leaders, alloc)
    var none = List[DecodedMLeader]()
    _append_decoded_mleaders(leader_body, none, alloc)
    var skipped = List[DecodedMLeader]()
    skipped.append(DecodedMLeader(0x44, 0, 0, "0", "1\nq\n"))
    _append_decoded_mleaders(leader_body, skipped, alloc)

    var groups = String("0\nGROUP\n5\n10\n340\n20\n340\n20\n0\nLINE\n5\n1\n")
    var member_body = String("0\nLINE\n5\n20\n8\n0\n0\nLINE\n5\n21\n")
    _attach_group_reactors(member_body, groups)
    var no_group = String("0\nLINE\n5\n1\n")
    _attach_group_reactors(member_body, no_group)

    var objects = String(
        "0\nDICTIONARY\n5\nC\n330\n0\n3\nKEEP\n350\n20\n3\n\n350\n21\n3\nGONE\n350\n99\n"
        + "0\nSCALE\n5\n20\n330\n0\n"
        + "0\nSORTENTSTABLE\n5\n30\n330\n77\n"
        + "0\nACAD_EVALUATION_GRAPH\n5\n31\n330\n77\n"
        + "0\nSCALE\n5\n32\n330\n77\n"
    )
    var close_body = String("0\nLINE\n5\n20\n")
    _close_object_owners(index, 0, close_body, objects, alloc)
    _close_object_owners(index, 0x0C, close_body, objects, alloc)

    var drawing = Drawing()
    var raw = String(
        "0\nSECTION\n2\nBLOCKS\n0\nBLOCK\n2\nMissing\n0\nENDBLK\n0\nENDSEC\n0\nSECTION\n2\nENTITIES\n0\nLINE\n5\n20\n67\n1\n0\nATTRIB\n5\n21\n0\nENDSEC\n0\nLINE\n5\n22\n"
    )
    var layout_blocks = Dict[Int, Int]()
    layout_blocks[0x20] = 0x60
    layout_blocks[0x70] = 0x61
    var layer_handles: List[Int] = [0x10]
    var out_body = String()
    var out_map = Dict[Int, Int]()
    _append_dxf_body_from_drawing(
        out_body,
        drawing,
        raw,
        layer_handles,
        index,
        alloc,
        layout_blocks,
        out_map,
    )
    var no_blocks = String("0\nSECTION\n2\nENTITIES\n0\nENDSEC\n")
    _append_dxf_body_from_drawing(
        out_body,
        drawing,
        no_blocks,
        layer_handles,
        index,
        alloc,
        layout_blocks,
        out_map,
    )


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
