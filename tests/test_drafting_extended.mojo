# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Tests for the extended DWG/DXF drafting modules."""

from extensions.drafting.acds import model_streams
from extensions.sdf.vector import v3
from extensions.drafting.dwg_objects import read_dwg
from extensions.drafting.tags import dxf_tags
from extensions.drafting.annotation import (
    ANNO_MARKER_ABSENT,
    ANNO_MARKER_OFF,
    ANNO_MARKER_ON,
    ANNO_SCALE,
    AnnotationStore,
    check_annotation_prefix,
    decode_group_record,
    layout_anno_all_visible,
    read_annotative_marker,
    read_scale_record,
    read_visualstyle,
    read_visualstyle_cmc,
    validate_viewport_scale_xrecord,
    visualstyle_rgb_aci,
)
from extensions.drafting.annotation_ext import (
    append_solid_history_hex_chunks,
    decode_detailviewstyle,
    decode_dimassoc,
    decode_sectionviewstyle,
    decode_sh_graph,
    decode_sh_history,
    decode_sh_node,
)
from extensions.drafting.constraints import (
    CONSTRAINT_CIRCLE,
    CONSTRAINT_DISTANCE,
    CONSTRAINT_HORIZONTAL,
    CONSTRAINT_LINE,
    DEP_ROLE_GEOMETRY,
    AssocClassInfo,
    ConstraintDependency,
    constraint_class_name,
    decode_assoc_dependency,
    decode_assoc_network,
    decode_assoc_proxy_tags,
    is_assoc_proxy_subclass,
    is_assoc_record_complete,
    is_geometry_node,
    parse_constraint_class_name,
    write_assoc_classes_dxf,
)
from extensions.drafting.dwg_export import (
    export_dwg_extended_dxf,
    inspect_dwg_file,
    write_dwg_header_dxf,
)
from std.pathlib import Path
from extensions.drafting.dwg_objects import BitCursor, ObjectRecord
from extensions.drafting.dwg_stream import (
    ML_BIT,
    ML_COLOR,
    ML_COLOR,
    ML_LONG,
    ML_POINT,
    ML_REAL,
    ML_REF,
    ML_SHORT,
    ML_TEXT,
    DictEntry,
    DictSubset,
    MlDecoder,
    MlTag,
    MlTags,
    OwnedXrecord,
    RootDictionary,
    bytes_to_hex_upper,
    decode_dictionary_owned,
    decode_root_dictionary,
    dyn_header,
    hex_upper,
    object_header,
    object_prefix,
    owner_is_only_reactor,
    put_stream_real,
    read_xrecord_tags,
    record_strings,
    skip_bits,
    skip_colors,
    skip_doubles,
    skip_header_space,
    skip_longs,
    skip_shorts,
    skip_xdata,
    take_coord,
    utf16_units_to_string,
)
from extensions.drafting.dynamic import (
    DYN_ARRAY,
    DYN_LOOKUP_ACTION,
    SortentsPair,
    decode_dynamic_action,
    decode_dynamic_parameter,
    decode_sortents_table,
    is_dynamic_app_name,
    validate_alignment_graph_edges,
)
from extensions.drafting.field import (
    FieldEntry,
    FieldLink,
    FieldReservation,
    decode_field_payload,
)
from extensions.drafting.font_metrics import (
    FcfFontCache,
    TtfGlyphMetrics,
    TtfMetricsFont,
    fcf_cell_width,
    fcf_longitudinal_extent,
    fcf_run_width,
    open_ttf_metrics,
)
from extensions.drafting.hatch_assoc import (
    HATCH_EDGE_ARC,
    HATCH_EDGE_ELLIPSE,
    HATCH_EDGE_LINE,
    HATCH_EDGE_SPLINE,
    HATCH_PATH_DERIVED,
    HATCH_PATH_POLYLINE,
    HatchEdge,
    HatchPath,
    HatchPatternLine,
    HatchPayload,
    HatchPoint2,
    decode_hatch_payload,
    write_hatch_dxf,
)
from extensions.drafting.header import (
    DwgHeaderMetadata,
    decode_dwg_header_metadata,
    emit_current_material,
    emit_display_units,
    emit_fillmode,
    emit_header_units,
    write_dxf_header_section,
)
from extensions.drafting.layout import (
    VIEW_ANIMATION,
    VIEW_BITMAP,
    VIEW_INFO,
    VIEW_PAPER_INFO,
    VIEW_SCALE,
    VIEW_STATE_SCALE,
    LayoutPayload,
    NamedViewPayload,
    decode_layout,
    decode_named_view,
    decode_viewport_payload,
    decode_vport_record,
    validate_layer_state_xrecord,
    validate_sheet_view_xrecord,
)
from extensions.drafting.material import (
    MATERIAL_BYBLOCK,
    MATERIAL_EXPLICIT,
    MATERIAL_GLOBAL,
    MaterialCatalog,
    MaterialRecord,
    MaterialXrecord,
    decode_material,
    decode_material_dictionary,
    decode_material_eed,
    decode_material_xrecord,
)
from extensions.drafting.mleader import (
    MLeaderPayload,
    decode_mleader,
    decode_mleader_style,
)
from extensions.drafting.mline import (
    MlineElement,
    MlinePayload,
    MlineStyle,
    decode_ltype_control,
    decode_mline_payload,
    decode_mline_style,
    mline_style_fields,
)
from extensions.drafting.shx import (
    measure_shx_glyph,
    open_shx_metrics,
    path_leaf,
    shx_indexed_name,
)
from extensions.drafting.table import (
    TABLE_CELL_BLOCK,
    TABLE_CELL_TEXT,
    TablePayload,
    decode_inline_table,
    decode_table_cell,
    decode_table_rules,
    decode_table_style_legacy,
)
from extensions.drafting.table_linked import (
    ACI_NONE,
    BORDER_BOTTOM,
    BORDER_FULL_MASK,
    BORDER_LEFT,
    BORDER_RIGHT,
    BORDER_TOP,
    FORMAT_FLAG_AUTO_WRAP,
    FORMAT_MASK_ALIGNMENT,
    FORMAT_MASK_BACKGROUND,
    FORMAT_MASK_COLOR,
    FORMAT_MASK_DATA_TYPE,
    FORMAT_MASK_DISABLE_TITLE,
    FORMAT_MASK_ROTATION,
    FORMAT_MASK_TEXT_HEIGHT,
    FORMAT_MASK_TEXT_STYLE,
    FORMAT_MASK_UNIT_TYPE,
    LINKED_CONTENT_BLOCK,
    LINKED_CONTENT_EMPTY,
    LINKED_CONTENT_FIELD,
    LINKED_CONTENT_VALUE,
    LinkedBorder,
    LinkedCell,
    LinkedFormat,
    LinkedStyle,
    LinkedTablePayload,
    decode_linked_table_style,
    decode_modern_table,
    decode_table_geometry,
    decode_table_roundtrip_xrecord,
    project_linked_cell,
    read_linked_format,
    read_linked_style,
    read_linked_table_stream,
)
from std.memory import bitcast
from std.testing import (
    TestSuite,
    assert_almost_equal,
    assert_equal,
    assert_false,
    assert_true,
)
from tests._drafting_fixtures import sample_path


def _append_le16(mut buf: List[UInt8], val: Int):
    buf.append(UInt8(val & 0xFF))
    buf.append(UInt8((val >> 8) & 0xFF))


def _append_ascii(mut buf: List[UInt8], text: String):
    var b = text.as_bytes()
    for i in range(len(b)):
        buf.append(b[i])


def _make_legacy_shx(
    shape_id: Int,
    shape_name: String,
    shape_bytes: List[UInt8],
) -> List[UInt8]:
    """Build a minimal valid SHX shapes 1.0 file with shape 0 and `shape_id`."""
    var data = List[UInt8]()
    _append_ascii(data, "AutoCAD-86 shapes 1.0\r\n")
    data.append(0x1A)
    _append_le16(data, 0)  # min id
    _append_le16(data, shape_id)  # max id
    _append_le16(data, 2)  # count

    var rec0 = List[UInt8]()
    _append_ascii(rec0, "TEST")
    rec0.append(0)
    rec0.append(6)  # above
    rec0.append(2)  # below
    rec0.append(0)  # mode (horizontal)
    rec0.append(0)  # terminator

    var rec1 = List[UInt8]()
    _append_ascii(rec1, shape_name)
    rec1.append(0)
    for i in range(len(shape_bytes)):
        rec1.append(shape_bytes[i])
    rec1.append(0)

    _append_le16(data, 0)
    _append_le16(data, len(rec0))
    _append_le16(data, shape_id)
    _append_le16(data, len(rec1))
    for i in range(len(rec0)):
        data.append(rec0[i])
    for i in range(len(rec1)):
        data.append(rec1[i])
    _append_ascii(data, "EOF")
    return data^


def test_dwg_stream_helpers() raises:
    assert_equal(hex_upper(0), "0")
    assert_equal(hex_upper(0x1A3F), "1A3F")
    var raw: List[UInt8] = [0x0A, 0xBC, 0xF0]
    assert_equal(bytes_to_hex_upper(raw, 0, 3), "0ABCF0")
    var units: List[Int] = [ord("H"), ord("i"), 0, 0xD83D, 0xDE00]
    assert_equal(utf16_units_to_string(units), "Hi😀")

    var tags = MlTags()
    tags.add_mark(100, "AcDbTest")
    tags.add_short(70, 42)
    tags.add_ref(330, 0x1F)
    var dxf = tags.to_dxf()
    assert_true(Bool(dxf.find("AcDbTest")))
    assert_true(Bool(dxf.find("42")))
    assert_true(Bool(dxf.find("1F")))

    var dict = DictSubset()
    dict.keys.append(DictEntry("ACAD_FIELD", 99))
    assert_equal(dict.find("ACAD_FIELD"), 99)
    assert_equal(dict.find("MISSING"), 0)
    assert_true(dict.contains_target(99))

    var root = RootDictionary()
    assert_equal(root.handle, 0)


def _put_header_space(
    mut b: _BitBuf,
    bx: Float64 = 0.0,
    mn_x: Float64 = 0.0,
    mx_x: Float64 = 1.0,
    nan_slot: Int = -1,
    mn_y: Float64 = 0.0,
    mn_z: Float64 = 0.0,
):
    var nan = Float64(0.0) / Float64(0.0)
    var vals: List[Float64] = [bx, 0.0, 0.0, mn_x, mn_y, mn_z, mx_x, 0.0, 0.0]
    for i in range(9):
        b.put_bd(nan if i == nan_slot else vals[i])
    for _ in range(4):
        b.put_le32(0)
        b.put_le32(0)
    for _ in range(10):
        b.put_bd(0.0)
    b.put_bs(0)
    for _ in range(18):
        b.put_bd(0.0)


def _put_hcolor(mut b: _BitBuf):
    b.put_bs(0)
    b.put_bl(0)
    b.put_byte(0)


def _make_header_section(
    version: Int,
    maintenance: Int = 0,
    units: Int = 4,
    plot_style: Int = 1,
    ltscale: Float64 = 2.0,
    celtscale: Float64 = 1.5,
    handseed: Int = 0x42,
    cmaterial: Int = 0,
    nan_slot: Int = -1,
    flip_ext: Bool = False,
    flip_y: Bool = False,
    flip_z: Bool = False,
    mat_mode: Int = 0,
) -> List[UInt8]:
    var marker: List[UInt8] = [
        0xCF,
        0x7B,
        0x1F,
        0x23,
        0xFD,
        0xDE,
        0x38,
        0xA9,
        0x5F,
        0x7C,
        0x68,
        0xB8,
        0x4E,
        0x6D,
        0x33,
        0x5F,
    ]
    var body = _BitBuf()
    if version >= 2013:
        body.put_bits(1, 3)  # 1 extra byte
        body.put_byte(0)
    for _ in range(4):
        body.put_bd(0.0)
    for _ in range(2):
        body.put_bl(0)
    body.put_bits(0, 5)
    body.put_bit(1)  # fillmode
    body.put_bits(0, 15)
    for _ in range(2):
        body.put_bs(0)
    body.put_bs(2)  # lunits
    body.put_bs(4)  # luprec
    body.put_bs(1)  # aunits
    body.put_bs(2)  # auprec
    for _ in range(2):
        body.put_bs(0)
    for _ in range(3):
        body.put_bl(0)
    for _ in range(19):
        body.put_bs(0)
    body.put_bd(ltscale)
    for _ in range(19):
        body.put_bd(0.0)
    body.put_bd(celtscale)
    for _ in range(11):
        body.put_bl(0)
    _put_hcolor(body)
    body.put_handle_abs(handseed)
    body.put_bd(0.0)
    _put_header_space(
        body,
        1.0,
        2.0 if flip_ext else 0.0,
        1.0,
        nan_slot,
        2.0 if flip_y else 0.0,
        2.0 if flip_z else 0.0,
    )
    _put_header_space(body, 0.0, 0.0, 1.0)
    for _ in range(11):
        body.put_bd(0.0)
    body.put_bs(0)
    _put_hcolor(body)
    body.put_bits(0, 6)
    for _ in range(4):
        body.put_bs(0)
    for _ in range(9):
        body.put_bd(0.0)
    body.put_bit(0)
    body.put_bs(0)
    body.put_bits(0, 4)
    for _ in range(3):
        _put_hcolor(body)
    for _ in range(11):
        body.put_bs(0)
    body.put_bits(0, 2)
    for _ in range(4):
        body.put_bs(0)
    body.put_bit(0)
    body.put_bs(0)
    body.put_bit(0)
    if version >= 2010:
        body.put_bit(0)
        body.put_bd(0.0)
        body.put_bd(0.0)
    for _ in range(4):
        body.put_bs(0)
    body.put_bl(0)
    body.put_bs(units)
    body.put_bs(plot_style)
    var data_bits = 32 + len(body.bits)
    var full = _BitBuf()
    full.put_le32(data_bits)
    full.append_buf(body)
    if cmaterial > 0 or mat_mode > 0:
        full.put_handle_abs(0)
        full.put_handle_abs(0)
        full.put_handle_abs(0)
        if mat_mode == 1:
            # short remaining (< 8 bits)
            pass
        elif mat_mode == 2:
            # wrong handle code (!= 5)
            full.put_byte(0x41)
            full.put_byte(0x01)
        elif mat_mode == 3:
            # code 5 with truncated payload
            full.put_byte(0x54)
            full.put_byte(0x01)
        else:
            full.put_byte(0x51)  # code 5 (hard pointer), 1 byte
            full.put_byte(cmaterial)
    var payload = full.to_bytes()
    if mat_mode == 0:
        while len(payload) < 20:
            payload.append(0)
    var out = List[UInt8]()
    for i in range(16):
        out.append(marker[i])
    var sec_len = len(payload)
    for k in range(4):
        out.append(UInt8((sec_len >> (k * 8)) & 0xFF))
    if version >= 2018 or (version >= 2010 and maintenance > 3):
        for _ in range(4):
            out.append(0)
    out.extend(payload^)
    # Add trailing sentinel space for _decode_current_material size check
    for _ in range(20):
        out.append(0)
    return out^


def test_header_full_coverage() raises:
    # Bad version, short buffer, bad marker
    assert_false(decode_dwg_header_metadata(List[UInt8](), 2000).valid)
    assert_false(
        decode_dwg_header_metadata(List[UInt8](length=10, fill=0), 2018).valid
    )
    assert_false(
        decode_dwg_header_metadata(List[UInt8](length=40, fill=0), 2018).valid
    )
    # Valid 2007, 2010 (maint 0 & 4), 2013, 2018 (with cmaterial)
    var h07 = decode_dwg_header_metadata(_make_header_section(2007), 2007)
    assert_true(h07.valid)
    var h10 = decode_dwg_header_metadata(_make_header_section(2010, 0), 2010, 0)
    assert_true(h10.valid)
    var h10m = decode_dwg_header_metadata(
        _make_header_section(2010, 4), 2010, 4
    )
    assert_true(h10m.valid)
    var h13 = decode_dwg_header_metadata(_make_header_section(2013), 2013)
    assert_true(h13.valid)
    var h18 = decode_dwg_header_metadata(
        _make_header_section(2018, cmaterial=0x2A, flip_ext=True), 2018
    )
    assert_true(h18.valid)
    assert_equal(h18.cmaterial, 0x2A)
    assert_true(
        decode_dwg_header_metadata(
            _make_header_section(2018, flip_y=True), 2018
        ).valid
    )
    assert_true(
        decode_dwg_header_metadata(
            _make_header_section(2018, flip_z=True), 2018
        ).valid
    )
    # cmaterial failure modes: short, wrong code, truncated handle, bad length, short tail
    assert_equal(
        decode_dwg_header_metadata(
            _make_header_section(2018, mat_mode=1), 2018
        ).cmaterial,
        0,
    )
    assert_equal(
        decode_dwg_header_metadata(
            _make_header_section(2018, mat_mode=2), 2018
        ).cmaterial,
        0,
    )
    assert_equal(
        decode_dwg_header_metadata(
            _make_header_section(2018, mat_mode=3), 2018
        ).cmaterial,
        0,
    )
    var big_len = _make_header_section(2018, cmaterial=0x2A)
    big_len[16] = 0xFF
    big_len[17] = 0xFF
    assert_equal(decode_dwg_header_metadata(big_len, 2018).cmaterial, 0)
    var tiny_len = _make_header_section(2018, cmaterial=0x2A)
    tiny_len[16] = 1
    tiny_len[17] = 0
    tiny_len[18] = 0
    tiny_len[19] = 0
    assert_equal(decode_dwg_header_metadata(tiny_len, 2018).cmaterial, 0)
    # size - base < 18
    var marker: List[UInt8] = [
        0xCF,
        0x7B,
        0x1F,
        0x23,
        0xFD,
        0xDE,
        0x38,
        0xA9,
        0x5F,
        0x7C,
        0x68,
        0xB8,
        0x4E,
        0x6D,
        0x33,
        0x5F,
    ]
    var short24 = List[UInt8](length=24, fill=0)
    for i in range(16):
        short24[i] = marker[i]
    # c.failed at line 213 for version=2010, maint=4
    assert_false(decode_dwg_header_metadata(short24, 2010, 4).valid)
    var short28 = List[UInt8](length=28, fill=0)
    for i in range(16):
        short28[i] = marker[i]
    short28[20] = 32
    assert_false(decode_dwg_header_metadata(short28, 2007).valid)
    # NaN in each of the 9 _read_header_space bd slots
    for slot in range(9):
        assert_false(
            decode_dwg_header_metadata(
                _make_header_section(2018, nan_slot=slot), 2018
            ).valid
        )
    # Invalid units, plot_style, ltscale, celtscale fallback, handseed fallback
    var nan = Float64(0.0) / Float64(0.0)
    assert_false(
        decode_dwg_header_metadata(
            _make_header_section(2018, units=-1), 2018
        ).valid
    )
    assert_false(
        decode_dwg_header_metadata(
            _make_header_section(2018, units=99), 2018
        ).valid
    )
    assert_false(
        decode_dwg_header_metadata(
            _make_header_section(2018, plot_style=-1), 2018
        ).valid
    )
    assert_false(
        decode_dwg_header_metadata(
            _make_header_section(2018, plot_style=9), 2018
        ).valid
    )
    assert_false(
        decode_dwg_header_metadata(
            _make_header_section(2018, ltscale=0.0), 2018
        ).valid
    )
    assert_false(
        decode_dwg_header_metadata(
            _make_header_section(2018, ltscale=nan), 2018
        ).valid
    )
    var hc = decode_dwg_header_metadata(
        _make_header_section(2018, celtscale=0.0, handseed=0), 2018
    )
    assert_true(hc.valid)
    assert_almost_equal(hc.celtscale, 1.0)
    assert_equal(hc.handseed, 1)
    # Invalid data_bits: < 32, > remaining, and truncated body (c.failed at 272)
    var bad_db = _make_header_section(2018)
    bad_db[24] = 8
    bad_db[25] = 0
    bad_db[26] = 0
    bad_db[27] = 0
    assert_false(decode_dwg_header_metadata(bad_db, 2018).valid)
    var over_db = _make_header_section(2018)
    over_db[24] = 0xFF
    over_db[25] = 0xFF
    over_db[26] = 0x00
    over_db[27] = 0x00
    assert_false(decode_dwg_header_metadata(over_db, 2018).valid)
    var trunc_db = _make_header_section(2018)
    trunc_db[24] = 40
    trunc_db[25] = 0
    trunc_db[26] = 0
    trunc_db[27] = 0
    assert_false(decode_dwg_header_metadata(trunc_db, 2018).valid)
    # Emit helpers with invalid meta & out-of-range units
    var inv = DwgHeaderMetadata()
    var s = String()
    emit_fillmode(s, inv)
    emit_display_units(s, inv, False)
    emit_display_units(s, inv, True)
    var bad_u = DwgHeaderMetadata()
    bad_u.valid = True
    bad_u.lunits = -1
    emit_display_units(s, bad_u, False)
    bad_u.lunits = 9
    emit_display_units(s, bad_u, False)
    bad_u.lunits = 0
    emit_display_units(s, bad_u, False)
    bad_u.lunits = 2
    bad_u.luprec = -1
    emit_display_units(s, bad_u, False)
    bad_u.luprec = 9
    emit_display_units(s, bad_u, False)
    bad_u.aunits = 9
    emit_display_units(s, bad_u, True)
    emit_header_units(s, inv)
    emit_current_material(s, inv)
    write_dxf_header_section(s, inv)
    assert_true(s.byte_length() > 0)


def test_header_section_emission() raises:
    var meta = DwgHeaderMetadata()
    meta.valid = True
    meta.insunits = 4
    meta.fillmode = 0
    meta.lunits = 4
    meta.luprec = 6
    meta.ltscale = 2.5
    meta.cmaterial = 0x2A
    meta.handseed = 0x100
    var out = String()
    write_dxf_header_section(out, meta)
    assert_true(Bool(out.find("$ACADVER")))
    assert_true(Bool(out.find("AC1032")))
    assert_true(Bool(out.find("$FILLMODE")))
    assert_true(Bool(out.find("$INSUNITS")))
    assert_true(Bool(out.find("$CMATERIAL")))
    assert_true(Bool(out.find("2A")))
    assert_true(Bool(out.find("$HANDSEED")))
    assert_true(Bool(out.find("100")))
    assert_true(Bool(out.find("ENDSEC")))


def test_shx_resolver_and_metrics() raises:
    assert_equal(path_leaf("C:\\cad\\fonts\\romans.shx"), "romans.shx")
    assert_equal(path_leaf("/usr/share/gdt.shx"), "gdt.shx")

    # Vector 0x40: length 4 * 0.5 = 2, dir 0 => dx = 2 * 2 = 4, dy = 0.
    var stroke: List[UInt8] = [0x40]
    var shx = _make_legacy_shx(1, "BOX", stroke)
    assert_equal(shx_indexed_name(shx, 1), "BOX")
    assert_equal(shx_indexed_name(shx, 99), "")

    var bad = _make_legacy_shx(1, "UNRESOLVED_SHAPE", stroke)
    assert_equal(shx_indexed_name(bad, 1), "")

    var font = open_shx_metrics(shx)
    assert_true(Bool(font))
    var metrics = measure_shx_glyph(font.value(), 1)
    assert_true(Bool(metrics))
    var m = metrics.value().copy()
    assert_true(m.has_ink)
    assert_equal(m.advance, 4.0)
    assert_equal(m.min_x, 0.0)
    assert_equal(m.max_x, 4.0)

    # Empty tolerance frame returns 1.0 longitudinal extent.
    var cache = FcfFontCache("", List[String]())
    cache.load_primary_bytes(shx)
    assert_equal(fcf_longitudinal_extent(cache, "", 2.5), 1.0)


def test_field_reservation_cycle_detection() raises:
    var entries = List[FieldEntry]()
    entries.append(FieldEntry(10))
    entries.append(FieldEntry(20))
    var res = FieldReservation()
    assert_true(res.enqueue(entries, 10, 1))
    assert_false(res.enqueue(entries, 10, 2))  # duplicate owner rejected
    assert_false(res.enqueue(entries, 20, 20))  # self-cycle rejected
    assert_true(res.enqueue(entries, 20, 10))
    res.rollback(entries)
    assert_equal(entries[0].owner, 0)
    assert_equal(entries[1].owner, 0)


def test_material_catalog_and_models() raises:
    var catalog = MaterialCatalog()
    catalog.byblock_handle = 11
    catalog.global_handle = 22
    var rec = MaterialRecord()
    rec.handle = 33
    rec.name = "Steel"
    catalog.records.append(rec^)
    assert_equal(catalog.resolve_entity_material(MATERIAL_BYBLOCK, 0), 11)
    assert_equal(catalog.resolve_entity_material(MATERIAL_GLOBAL, 0), 22)
    assert_equal(catalog.resolve_entity_material(MATERIAL_EXPLICIT, 33), 33)
    assert_equal(catalog.resolve_entity_material(MATERIAL_EXPLICIT, 99), 0)

    var mline = MlineStyle()
    mline.elements.append(MlineElement(0.5, 1))
    assert_equal(len(mline.elements), 1)
    var ml = MLeaderPayload()
    ml.context.add_mark(300, "CONTEXT_DATA{")
    assert_true(Bool(ml.to_dxf().find("CONTEXT_DATA{")))
    var tbl = TablePayload()
    tbl.flags = TABLE_CELL_TEXT
    assert_equal(tbl.flags, TABLE_CELL_TEXT)


def test_constraints_dynamic_layout_hatch_annotation() raises:
    assert_equal(
        constraint_class_name(CONSTRAINT_LINE), "AcConstrainedBoundedLine"
    )
    assert_equal(
        parse_constraint_class_name("AcDistanceConstraint"), CONSTRAINT_DISTANCE
    )
    assert_equal(parse_constraint_class_name("Unknown"), -1)
    assert_true(is_geometry_node(CONSTRAINT_CIRCLE))
    assert_false(is_geometry_node(CONSTRAINT_HORIZONTAL))
    var dep = ConstraintDependency(42, DEP_ROLE_GEOMETRY)
    assert_equal(dep.handle, 42)

    assert_true(is_dynamic_app_name("AcDbDynamicBlockTrueName"))
    assert_true(is_dynamic_app_name("AcDbBlockArrayActionTag"))
    assert_false(is_dynamic_app_name("SomeOtherApp"))
    assert_true(DYN_ARRAY != DYN_LOOKUP_ACTION)

    var lay = LayoutPayload()
    lay.name = "Layout1"
    var bmp = MlTags()
    bmp.add_mark(100, "AcDbXrecord")
    bmp.add_short(280, 1)
    bmp.add_text(310, "AABB")
    assert_true(validate_sheet_view_xrecord(bmp, VIEW_BITMAP, 0, List[Int]()))
    assert_false(
        validate_sheet_view_xrecord(bmp, VIEW_ANIMATION, 0, List[Int]())
    )

    var hatch = HatchPayload()
    hatch.pattern_name = "SOLID"
    hatch.solid = True
    var hp = HatchPath()
    hp.flags = HATCH_PATH_POLYLINE
    hp.closed = True
    hp.vertices.append(HatchPoint2(0.0, 0.0))
    hp.vertices.append(HatchPoint2(1.0, 0.0))
    hp.vertices.append(HatchPoint2(1.0, 1.0))
    hatch.paths.append(hp^)
    var edge = HatchEdge()
    edge.kind = HATCH_EDGE_ARC
    var hdxf = String()
    write_hatch_dxf(hdxf, hatch, Dict[Int, String]())
    assert_true(Bool(hdxf.find("SOLID")))
    assert_false(Bool(hdxf.find("330")))

    var store = AnnotationStore()
    var r = ObjectRecord()
    var stags = MlTags()
    r.handle = 50
    r.body.failed = False
    r.refs.failed = False
    assert_true(store.commit(r, 1, False, ANNO_SCALE, stags))
    assert_true(store.has_scale(50))
    store.rollback(0)
    assert_false(store.has_scale(50))

    assert_false(layout_anno_all_visible(List[UInt8](), r.body, 0))
    assert_equal(
        read_annotative_marker(List[UInt8](), r.body, 0), ANNO_MARKER_ABSENT
    )
    assert_equal(visualstyle_rgb_aci(0xFF0000), 1)
    assert_equal(visualstyle_rgb_aci(0x00FF00), 3)
    assert_equal(visualstyle_rgb_aci(0xFFFFFF), 7)
    var vps = MlTags()
    vps.add_mark(100, "AcDbXrecord")
    vps.add_short(280, 1)
    vps.add_number(90, 1)
    vps.add_ref(340, 77)
    var scales: List[Int] = [77, 88]
    assert_equal(validate_viewport_scale_xrecord(vps, scales), 77)
    assert_true(is_assoc_record_complete(r))

    var linked = LinkedTablePayload()
    var cell = LinkedCell()
    cell.kind = LINKED_CONTENT_VALUE
    cell.style.background = ACI_NONE
    cell.style.mask = 0x200
    project_linked_cell(linked, cell)
    assert_true(Bool(linked.legacy.cells.to_dxf().find("CELL_VALUE")))

    assert_true(is_assoc_proxy_subclass("AcDbAssocNetwork"))
    assert_true(is_assoc_proxy_subclass("AcDistanceConstraint"))
    assert_false(is_assoc_proxy_subclass("NotAConstraint"))
    var pair = SortentsPair(10, 20)
    assert_equal(pair.member, 10)
    assert_equal(pair.key, 20)

    var ls = MlTags()
    ls.add_mark(100, "AcDbXrecord")
    ls.add_short(280, 1)
    ls.add_number(91, 0)
    ls.add_text(301, "")
    ls.add_number(290, 0)
    ls.add_text(302, "Layer0")
    ls.add_ref(330, 101)
    ls.add_number(90, 0)
    ls.add_number(62, 7)
    ls.add_number(370, -3)
    ls.add_ref(331, 201)
    ls.add_text(1, "0")
    ls.add_number(440, 0)
    assert_true(validate_layer_state_xrecord(ls))
    # Duplicate layer handle must be rejected.
    ls.add_ref(330, 101)
    ls.add_number(90, 0)
    ls.add_number(62, 7)
    ls.add_number(370, -3)
    ls.add_ref(331, 201)
    ls.add_text(1, "0")
    ls.add_number(440, 0)
    assert_false(validate_layer_state_xrecord(ls))

    var sh_buf = List[UInt8](length=130, fill=0xAB)
    var sh_tags = MlTags()
    append_solid_history_hex_chunks(sh_tags, sh_buf)
    assert_equal(len(sh_tags.items), 2)
    assert_equal(sh_tags.items[0].group, 310)
    assert_equal(sh_tags.items[1].group, 310)
    assert_equal(sh_tags.items[1].text, "ABABAB")

    var classes = List[AssocClassInfo]()
    classes.append(
        AssocClassInfo(
            "ACDBASSOCNETWORK",
            "AcDbAssocNetwork",
            "ObjectDBX Classes",
            0,
            1,
            False,
        )
    )
    var cls_dxf = String()
    write_assoc_classes_dxf(cls_dxf, classes)
    assert_true(Bool(cls_dxf.find("ACDBASSOCNETWORK")))
    assert_true(Bool(cls_dxf.find("AcDbAssocNetwork")))

    var e_from: List[Int] = [1, 0, 0]
    var e_to: List[Int] = [0, 2, 3]
    assert_true(validate_alignment_graph_edges(0, 1, 2, 3, e_from, e_to))
    var e_bad: List[Int] = [1, 0, 0]
    var e_bad_to: List[Int] = [0, 2, 2]
    assert_false(validate_alignment_graph_edges(0, 1, 2, 3, e_bad, e_bad_to))


def test_real_dwg_corpus_export() raises:
    var samples: List[String] = [
        sample_path("sample_AC1021.dwg"),
        sample_path("sample_AC1024.dwg"),
        sample_path("sample_AC1027.dwg"),
        sample_path("sample_AC1032.dwg"),
    ]
    for i in range(len(samples)):
        if samples[i] == "":
            continue
        var summary = inspect_dwg_file(samples[i])
        assert_true(summary.version_year >= 2007)
        assert_true(summary.object_count > 0)
        assert_true(summary.layer_count > 0)
        assert_true(summary.header.valid)
        assert_true(summary.root.handle != 0)
        assert_true(summary.root.layout_dict != 0)
        assert_true(summary.layout_count > 0)
    if samples[3] == "":
        return
    var dxf = export_dwg_extended_dxf(Path(samples[3]).read_bytes())
    assert_true(Bool(dxf.find("$ACADVER")))
    assert_true(Bool(dxf.find("OBJECTS")))
    assert_true(Bool(dxf.find("LAYOUT")))
    assert_true("ACAD_IMAGE_DICT" in dxf)
    assert_true("ACAD_PDFDEFINITIONS" in dxf)
    assert_true(".\\image.JPG" in dxf)
    assert_true("..\\pdf-definition.pdf" in dxf)
    assert_true("AcDbHatch" in dxf)
    assert_true("AcDbViewport" in dxf)
    assert_true("AcDbShape" in dxf)
    assert_equal(len(dxf.split("\nAcDbModelerGeometry\n")), 4)
    assert_equal(len(dxf.split("\nAcDb3dSolid\n")), 3)
    var models = model_streams(dxf_tags(dxf))
    assert_equal(len(models), 3)
    var source = read_dwg(samples[3])
    var checked = 0
    for i in range(len(source.entities)):
        ref edge = source.entities[i]
        if edge.modeler:
            assert_true(models[edge.handle] == edge.modeler.value().data)
            checked += 1
    assert_equal(checked, 3)
    assert_true(Bool(dxf.find("EOF")))


struct _BitBuf(Copyable, Movable):
    """Minimal MSB-first bit encoder for building synthetic DWG ObjectRecords.
    """

    var bits: List[UInt8]

    def __init__(out self):
        self.bits = List[UInt8]()

    def put_bit(mut self, b: Int):
        self.bits.append(UInt8(b & 1))

    def put_bits(mut self, val: Int, count: Int):
        for i in range(count - 1, -1, -1):
            self.bits.append(UInt8((val >> i) & 1))

    def put_byte(mut self, val: Int):
        self.put_bits(val & 0xFF, 8)

    def put_le16(mut self, val: Int):
        self.put_byte(val & 0xFF)
        self.put_byte((val >> 8) & 0xFF)

    def put_le32(mut self, val: Int):
        self.put_le16(val & 0xFFFF)
        self.put_le16((val >> 16) & 0xFFFF)

    def put_bs(mut self, val: Int):
        if val == 0:
            self.put_bits(2, 2)
        elif val == 256:
            self.put_bits(3, 2)
        elif val >= 0 and val < 256:
            self.put_bits(1, 2)
            self.put_byte(val)
        else:
            self.put_bits(0, 2)
            self.put_le16(val)

    def put_bl(mut self, val: Int):
        if val == 0:
            self.put_bits(2, 2)
        elif val >= 0 and val < 256:
            self.put_bits(1, 2)
            self.put_byte(val)
        else:
            self.put_bits(0, 2)
            self.put_le32(val)

    def put_bd(mut self, val: Float64):
        if val == 0.0:
            self.put_bits(2, 2)
        elif val == 1.0:
            self.put_bits(1, 2)
        else:
            self.put_bits(0, 2)
            var raw = bitcast[DType.uint64](val)
            for i in range(8):
                self.put_byte(Int((raw >> UInt64(i * 8)) & UInt64(0xFF)))

    def put_point(mut self, x: Float64, y: Float64, z: Float64):
        self.put_bd(x)
        self.put_bd(y)
        self.put_bd(z)

    def put_text(mut self, s: String):
        var bs = s.as_bytes()
        self.put_bs(len(bs))
        for i in range(len(bs)):
            self.put_le16(Int(bs[i]))

    def put_cmc(mut self, aci: Int, rgb: Int = 0, names: Int = 0):
        self.put_bs(aci)
        self.put_bl(rgb)
        self.put_byte(names)

    def put_handle_abs(mut self, h: Int):
        var code = 4
        if h <= 0xFF:
            self.put_byte((code << 4) | 1)
            self.put_byte(h)
        elif h <= 0xFFFF:
            self.put_byte((code << 4) | 2)
            self.put_byte((h >> 8) & 0xFF)
            self.put_byte(h & 0xFF)
        else:
            self.put_byte((code << 4) | 3)
            self.put_byte((h >> 16) & 0xFF)
            self.put_byte((h >> 8) & 0xFF)
            self.put_byte(h & 0xFF)

    def append_buf(mut self, other: _BitBuf):
        for i in range(len(other.bits)):
            self.bits.append(other.bits[i])

    def to_bytes(self) -> List[UInt8]:
        var nbytes = (len(self.bits) + 7) // 8
        var out = List[UInt8](length=nbytes, fill=0)
        for i in range(len(self.bits)):
            if self.bits[i] != 0:
                out[i // 8] |= UInt8(1 << (7 - (i % 8)))
        return out^


def _make_record(
    body_in: _BitBuf,
    strs: _BitBuf,
    refs: _BitBuf,
    handle: Int,
    with_strings: Bool = True,
) -> Tuple[List[UInt8], ObjectRecord]:
    var body = _BitBuf()
    body.append_buf(body_in)
    var s_len = len(strs.bits)
    if with_strings:
        body.append_buf(strs)
        body.put_le16(s_len)
        body.put_bit(1)
    var stream_end = len(body.bits)
    var ref_start = ((stream_end + 7) // 8) * 8
    while len(body.bits) < ref_start:
        body.put_bit(0)
    body.append_buf(refs)
    var ref_end = len(body.bits)
    var data = body.to_bytes()
    var rec = ObjectRecord()
    rec.body = BitCursor(0, 0, stream_end, False)
    rec.refs = BitCursor(0, ref_start, ref_end, False)
    rec.strings = BitCursor(0, 0, 0, True)
    rec.type = 0
    rec.handle = handle
    return (data^, rec^)


def test_field_and_mline_coverage() raises:
    # FieldEntry / FieldLink / FieldReservation edge cases
    var link = FieldLink()
    assert_equal(len(link.extension.keys), 0)
    var empty_entries = List[FieldEntry]()
    var empty_tree = FieldReservation()
    assert_equal(empty_tree.find_slot(empty_entries, 10), -1)
    empty_tree.rollback(empty_entries)
    var e1 = FieldEntry(10)
    var e2 = FieldEntry(20)
    var entries: List[FieldEntry] = [e1^, e2^]
    var tree = FieldReservation()
    assert_false(tree.enqueue(entries, 0, 1))
    assert_false(tree.enqueue(entries, 10, 10))
    assert_false(tree.enqueue(entries, 99, 1))
    assert_true(tree.enqueue(entries, 10, 1))
    assert_false(tree.enqueue(entries, 10, 2))
    assert_true(tree.enqueue(entries, 20, 10))
    tree.rollback(entries)
    assert_equal(entries[0].owner, 0)
    assert_equal(len(tree.reserved_indices), 0)

    # decode_field_payload: valid record with 1 child + 1 target + 1 evaluator pair
    var fb = _BitBuf()
    fb.put_bl(1)  # child count
    fb.put_bl(1)  # ref count
    fb.put_bl(0)  # 91
    fb.put_bl(0)  # 92
    fb.put_bl(0)  # 94
    fb.put_bl(0)  # 95
    fb.put_bl(0)  # 96
    fb.put_bl(0)  # value flags (93)
    fb.put_bl(1)  # value kind (90) = long
    fb.put_bl(42)  # value long (91)
    fb.put_bl(0)  # value unit (94) != 12 -> reads 300 and 302
    fb.put_bl(0)  # 98
    fb.put_bl(1)  # pair count (93)
    fb.put_bl(0)  # pair value flags
    fb.put_bl(1)  # pair value kind
    fb.put_bl(7)  # pair value long
    fb.put_bl(12)  # pair value unit == 12 -> reads 300 only
    var fs = _BitBuf()
    fs.put_text("fmt")  # 1
    fs.put_text("eval")  # 2
    fs.put_text("child")  # 300
    fs.put_text("u")  # value 300
    fs.put_text("f")  # value 302
    fs.put_text("val")  # 301
    fs.put_text("k")  # 6
    fs.put_text("u2")  # pair 300
    var fr = _BitBuf()
    fr.put_handle_abs(10)  # child handle
    fr.put_handle_abs(50)  # target handle
    var built = _make_record(fb, fs, fr, 5, True)
    var tags = MlTags()
    var f_entries: List[FieldEntry] = [FieldEntry(10)]
    var f_tree = FieldReservation()
    var ok = decode_field_payload(
        built[0], built[1], 2018, tags, f_entries, f_tree, [50]
    )
    assert_true(ok)
    assert_true(f_entries[0].owner == 5)

    # decode_field_payload refusal cases: missing strings, bad child count, cycle, bad ref, bad pair count, trailing bytes
    var no_str = ObjectRecord()
    no_str.body = BitCursor(0, 0, 4, False)
    no_str.refs = BitCursor(0, 0, 0, False)
    no_str.strings = BitCursor(0, 0, 0, True)
    no_str.type = 0
    no_str.handle = 5
    var tags_f = MlTags()
    var empty_list = List[UInt8](length=4, fill=0)
    assert_false(
        decode_field_payload(
            empty_list, no_str, 2018, tags_f, f_entries, f_tree, [50]
        )
    )

    # child_count > remaining entries
    var fb_bad = _BitBuf()
    fb_bad.put_bl(5)
    fb_bad.put_bl(0)
    var fs_bad = _BitBuf()
    fs_bad.put_text("a")
    fs_bad.put_text("b")
    var b_bad = _make_record(fb_bad, fs_bad, _BitBuf(), 5, True)
    assert_false(
        decode_field_payload(
            b_bad[0], b_bad[1], 2018, tags_f, f_entries, f_tree, [50]
        )
    )

    # child_count fits entries, exceeds available refs
    var f_e2: List[FieldEntry] = [FieldEntry(10), FieldEntry(20)]
    var f_t2 = FieldReservation()
    var fb_ref = _BitBuf()
    fb_ref.put_bl(1)
    var fs_ref = _BitBuf()
    fs_ref.put_text("a")
    fs_ref.put_text("b")
    var b_ref = _make_record(fb_ref, fs_ref, _BitBuf(), 5, True)
    assert_false(
        decode_field_payload(b_ref[0], b_ref[1], 2018, tags_f, f_e2, f_t2, [50])
    )

    # child enqueue fails (duplicate/unknown)
    var fr_cyc = _BitBuf()
    fr_cyc.put_handle_abs(99)
    var b_cyc = _make_record(fb_ref, fs_ref, fr_cyc, 5, True)
    assert_false(
        decode_field_payload(b_cyc[0], b_cyc[1], 2018, tags_f, f_e2, f_t2, [50])
    )

    # ref_count > available refs
    var fb_rc = _BitBuf()
    fb_rc.put_bl(0)
    fb_rc.put_bl(2)
    var b_rc = _make_record(fb_rc, fs_ref, _BitBuf(), 5, True)
    assert_false(
        decode_field_payload(b_rc[0], b_rc[1], 2018, tags_f, f_e2, f_t2, [50])
    )

    # target not in valid_target_handles (and target == 0, and empty valid list)
    var fb_tg = _BitBuf()
    fb_tg.put_bl(0)
    fb_tg.put_bl(1)
    var fr_tg = _BitBuf()
    fr_tg.put_handle_abs(77)
    var b_tg = _make_record(fb_tg, fs_ref, fr_tg, 5, True)
    assert_false(
        decode_field_payload(b_tg[0], b_tg[1], 2018, tags_f, f_e2, f_t2, [50])
    )
    var b_tg_empty = _make_record(fb_tg, fs_ref, fr_tg, 5, True)
    assert_false(
        decode_field_payload(
            b_tg_empty[0], b_tg_empty[1], 2018, tags_f, f_e2, f_t2, List[Int]()
        )
    )
    var fr_tg0 = _BitBuf()
    fr_tg0.put_byte(0x40)  # handle 0
    var b_tg0 = _make_record(fb_tg, fs_ref, fr_tg0, 5, True)
    assert_false(
        decode_field_payload(b_tg0[0], b_tg0[1], 2018, tags_f, f_e2, f_t2, [0])
    )

    # bad child handle (refs.failed)
    var fr_badc = _BitBuf()
    fr_badc.put_byte(0x45)
    var b_badc = _make_record(fb_ref, fs_ref, fr_badc, 5, True)
    assert_false(
        decode_field_payload(
            b_badc[0], b_badc[1], 2018, tags_f, f_e2, f_t2, [50]
        )
    )

    # bad value kind (with valid pair_count=0)
    var fb_pk = _BitBuf()
    fb_pk.put_bl(0)  # child
    fb_pk.put_bl(0)  # ref
    fb_pk.put_bl(0)  # 91
    fb_pk.put_bl(0)  # 92
    fb_pk.put_bl(0)  # 94
    fb_pk.put_bl(0)  # 95
    fb_pk.put_bl(0)  # 96
    fb_pk.put_bl(0)  # value flags
    fb_pk.put_bl(99)  # invalid value kind -> value_tags.failed
    fb_pk.put_bl(0)  # 98
    fb_pk.put_bl(0)  # pair count 0
    var fs_pk = _BitBuf()
    fs_pk.put_text("a")
    fs_pk.put_text("b")
    fs_pk.put_text("c")
    fs_pk.put_text("d")
    var b_pk = _make_record(fb_pk, fs_pk, _BitBuf(), 5, True)
    var tags_pk = MlTags()
    assert_false(
        decode_field_payload(b_pk[0], b_pk[1], 2018, tags_pk, f_e2, f_t2, [50])
    )

    # valid value, pair_count > remaining // 6
    var fb_pc = _BitBuf()
    fb_pc.put_bl(0)
    fb_pc.put_bl(0)
    fb_pc.put_bl(0)
    fb_pc.put_bl(0)
    fb_pc.put_bl(0)
    fb_pc.put_bl(0)
    fb_pc.put_bl(0)
    fb_pc.put_bl(0)
    fb_pc.put_bl(1)
    fb_pc.put_bl(1)
    fb_pc.put_bl(12)
    fb_pc.put_bl(0)
    fb_pc.put_bl(100)  # huge pair_count
    var fs_pc = _BitBuf()
    fs_pc.put_text("a")
    fs_pc.put_text("b")
    fs_pc.put_text("c")
    fs_pc.put_text("u")
    fs_pc.put_text("d")
    var b_pc = _make_record(fb_pc, fs_pc, _BitBuf(), 5, True)
    var tags_pc = MlTags()
    assert_false(
        decode_field_payload(b_pc[0], b_pc[1], 2018, tags_pc, f_e2, f_t2, [50])
    )

    # out_tags already failed before pair loop (hits line 165 & 167 cond 0)
    var fb_pf = _BitBuf()
    fb_pf.put_bl(0)
    fb_pf.put_bl(0)
    fb_pf.put_bl(0)
    fb_pf.put_bl(0)
    fb_pf.put_bl(0)
    fb_pf.put_bl(0)
    fb_pf.put_bl(0)
    fb_pf.put_bl(0)  # value flags
    fb_pf.put_bl(1)  # kind long
    fb_pf.put_bl(1)  # long val
    fb_pf.put_bl(12)  # unit
    fb_pf.put_bl(0)  # 98
    fb_pf.put_bl(2)  # 2 pairs
    fb_pf.put_bl(0)
    fb_pf.put_bl(1)
    fb_pf.put_bl(1)
    fb_pf.put_bl(12)
    fb_pf.put_bl(0)
    fb_pf.put_bl(1)
    fb_pf.put_bl(1)
    fb_pf.put_bl(12)
    var fs_pf = _BitBuf()
    fs_pf.put_text("a")
    fs_pf.put_text("b")
    fs_pf.put_text("c")
    fs_pf.put_text("u")
    fs_pf.put_text("d")
    fs_pf.put_text("k")
    var b_pf = _make_record(fb_pf, fs_pf, _BitBuf(), 5, True)
    var tags_failed = MlTags()
    tags_failed.failed = True
    assert_false(
        decode_field_payload(
            b_pf[0], b_pf[1], 2018, tags_failed, f_e2, f_t2, [50]
        )
    )

    # pair loop fails mid-pair (truncated body)
    var fb_pf2 = _BitBuf()
    fb_pf2.put_bl(0)
    fb_pf2.put_bl(0)
    fb_pf2.put_bl(0)
    fb_pf2.put_bl(0)
    fb_pf2.put_bl(0)
    fb_pf2.put_bl(0)
    fb_pf2.put_bl(0)
    fb_pf2.put_bl(0)
    fb_pf2.put_bl(1)
    fb_pf2.put_bl(1)
    fb_pf2.put_bl(12)
    fb_pf2.put_bl(0)
    fb_pf2.put_bl(2)
    fb_pf2.put_bl(0)
    fb_pf2.put_bl(99)  # bad kind -> body.failed inside loop
    fb_pf2.put_bl(0)
    fb_pf2.put_bl(0)
    fb_pf2.put_bl(0)
    fb_pf2.put_bl(0)
    fb_pf2.put_bl(0)
    fb_pf2.put_bl(0)
    var b_pf2 = _make_record(fb_pf2, fs_pf, _BitBuf(), 5, True)
    var tags_pf2 = MlTags()
    assert_false(
        decode_field_payload(
            b_pf2[0], b_pf2[1], 2018, tags_pf2, f_e2, f_t2, [50]
        )
    )

    # trailing byte in body, trailing string, trailing ref, strings failed, out_tags failed at end
    var fb_tr = _BitBuf()
    fb_tr.put_bl(0)
    fb_tr.put_bl(0)
    fb_tr.put_bl(0)
    fb_tr.put_bl(0)
    fb_tr.put_bl(0)
    fb_tr.put_bl(0)
    fb_tr.put_bl(0)
    fb_tr.put_bl(0)
    fb_tr.put_bl(1)
    fb_tr.put_bl(1)
    fb_tr.put_bl(12)
    fb_tr.put_bl(0)
    fb_tr.put_bl(0)  # 0 pairs
    var fs_tr = _BitBuf()
    fs_tr.put_text("a")
    fs_tr.put_text("b")
    fs_tr.put_text("c")
    fs_tr.put_text("u")
    fs_tr.put_text("d")
    var b_ok0 = _make_record(fb_tr, fs_tr, _BitBuf(), 5, True)
    var tags_fend = MlTags()
    tags_fend.failed = True
    assert_false(
        decode_field_payload(
            b_ok0[0], b_ok0[1], 2018, tags_fend, f_e2, f_t2, [50]
        )
    )
    var fb_trb = _BitBuf()
    fb_trb.append_buf(fb_tr)
    fb_trb.put_byte(0)
    var b_tr = _make_record(fb_trb, fs_tr, _BitBuf(), 5, True)
    var tags_tr = MlTags()
    assert_false(
        decode_field_payload(b_tr[0], b_tr[1], 2018, tags_tr, f_e2, f_t2, [50])
    )
    var fs_extra = _BitBuf()
    fs_extra.append_buf(fs_tr)
    fs_extra.put_text("extra")
    var b_ts = _make_record(fb_tr, fs_extra, _BitBuf(), 5, True)
    var tags_ts = MlTags()
    assert_false(
        decode_field_payload(b_ts[0], b_ts[1], 2018, tags_ts, f_e2, f_t2, [50])
    )
    var fr_extra = _BitBuf()
    fr_extra.put_handle_abs(12)
    var b_tref = _make_record(fb_tr, fs_tr, fr_extra, 5, True)
    var tags_tref = MlTags()
    assert_false(
        decode_field_payload(
            b_tref[0], b_tref[1], 2018, tags_tref, f_e2, f_t2, [50]
        )
    )
    var b_sf = _make_record(fb_tr, _BitBuf(), _BitBuf(), 5, True)
    var tags_sf = MlTags()
    assert_false(
        decode_field_payload(b_sf[0], b_sf[1], 2018, tags_sf, f_e2, f_t2, [50])
    )

    # Mline: mline_style_fields with order lookup and BYBLOCK / BYLAYER / empty
    var ms_empty = MlineStyle()
    ms_empty.name = "Empty"
    assert_true(
        len(
            mline_style_fields(ms_empty, Dict[Int, String](), List[Int]()).items
        )
        > 0
    )
    var ms = MlineStyle()
    ms.name = "Wall"
    ms.elements.append(MlineElement(0.5, 1, 0, 0))
    ms.elements.append(MlineElement(-0.5, 2, 0, -2))
    ms.elements.append(MlineElement(0.0, 3, 99, -1))
    ms.elements.append(MlineElement(0.25, 4, 0, -1))
    ms.elements.append(MlineElement(0.75, 5, 0, 5))
    var lnames = Dict[Int, String]()
    lnames[77] = "DASHED"
    var fields = mline_style_fields(ms, lnames, [77])
    assert_true(len(fields.items) > 0)

    # decode_ltype_control: valid short count, valid long count, and refusals
    var lb = _BitBuf()
    lb.put_bs(0)  # xdata size 0
    lb.put_bl(0)  # reactors
    lb.put_bit(1)  # no xdict
    lb.put_bit(0)  # has_ds_binary (v2013+)
    lb.put_bs(1)  # count = 1
    var lr = _BitBuf()
    lr.put_handle_abs(0)  # owner = 0
    lr.put_handle_abs(11)  # entry
    lr.put_handle_abs(12)  # ByBlock
    lr.put_handle_abs(13)  # ByLayer
    var lt_built = _make_record(lb, _BitBuf(), lr, 10, False)
    var lt_out = decode_ltype_control(lt_built[0], lt_built[1], 2018)
    assert_equal(len(lt_out), 1)
    assert_equal(lt_out[0], 11)

    # force fallback to long by using encoding 00 (32-bit LE):
    var lb_l2 = _BitBuf()
    lb_l2.put_bs(0)
    lb_l2.put_bl(0)
    lb_l2.put_bit(1)
    lb_l2.put_bit(0)
    lb_l2.put_bits(0, 2)
    lb_l2.put_le32(1)
    var lt_l2 = _make_record(lb_l2, _BitBuf(), lr, 10, False)
    assert_equal(len(decode_ltype_control(lt_l2[0], lt_l2[1], 2018)), 1)

    var lr_own = _BitBuf()
    lr_own.put_handle_abs(5)  # owner != 0 -> reject
    var lt_own = _make_record(lb, _BitBuf(), lr_own, 10, False)
    assert_equal(len(decode_ltype_control(lt_own[0], lt_own[1], 2018)), 0)

    # bad prefix
    var lt_np = _make_record(_BitBuf(), _BitBuf(), _BitBuf(), 10, False)
    assert_equal(len(decode_ltype_control(lt_np[0], lt_np[1], 2018)), 0)

    # missing count bits (r.body.failed on line 188)
    var lb_nc = _BitBuf()
    lb_nc.put_bs(0)
    lb_nc.put_bl(0)
    lb_nc.put_bit(1)
    lb_nc.put_bit(0)
    var lt_nc = _make_record(lb_nc, _BitBuf(), lr_own, 10, False)
    var lt_nc_r = _make_record(lb_nc, _BitBuf(), lr, 10, False)
    assert_equal(len(decode_ltype_control(lt_nc_r[0], lt_nc_r[1], 2018)), 0)
    _ = lt_nc

    # count + 2 > avail_refs and trailing bits > 1 after long count
    var lb_big = _BitBuf()
    lb_big.put_bs(0)
    lb_big.put_bl(0)
    lb_big.put_bit(1)
    lb_big.put_bit(0)
    lb_big.put_bs(10)
    var lt_big = _make_record(lb_big, _BitBuf(), lr, 10, False)
    assert_equal(len(decode_ltype_control(lt_big[0], lt_big[1], 2018)), 0)
    var lb_tr = _BitBuf()
    lb_tr.put_bs(0)
    lb_tr.put_bl(0)
    lb_tr.put_bit(1)
    lb_tr.put_bit(0)
    lb_tr.put_bl(1)
    lb_tr.put_bits(0, 4)
    var lt_tr = _make_record(lb_tr, _BitBuf(), lr, 10, False)
    assert_equal(len(decode_ltype_control(lt_tr[0], lt_tr[1], 2018)), 0)

    var lb_bad = _BitBuf()
    lb_bad.put_bs(0)
    lb_bad.put_bl(0)
    lb_bad.put_bit(1)
    lb_bad.put_bit(0)
    lb_bad.put_bs(0)  # count = 0 -> reject
    var lr_bad = _BitBuf()
    lr_bad.put_handle_abs(0)
    var lt_bad = _make_record(lb_bad, _BitBuf(), lr_bad, 10, False)
    assert_equal(len(decode_ltype_control(lt_bad[0], lt_bad[1], 2018)), 0)

    var lr_short = _BitBuf()
    lr_short.put_handle_abs(0)
    lr_short.put_handle_abs(11)  # truncated ByBlock/ByLayer
    lr_short.put_byte(0x45)  # length 5 > remaining
    var lt_short = _make_record(lb, _BitBuf(), lr_short, 10, False)
    assert_equal(len(decode_ltype_control(lt_short[0], lt_short[1], 2018)), 0)

    # decode_mline_style: v2018 handle + v2013 signed index + CMC high bytes 0xC0 / 0xC1 + refusals
    var sb = _BitBuf()
    sb.put_bs(0)  # xdata
    sb.put_bl(0)  # reactors
    sb.put_bit(1)  # no xdict
    sb.put_bit(0)  # has_ds_binary (v2013+)
    sb.put_bs(0x221)  # flags
    sb.put_cmc(7, 0xC0000000)  # ByLayer
    sb.put_bd(1.57)
    sb.put_bd(1.57)
    sb.put_byte(1)  # 1 element
    sb.put_bd(0.5)  # offset
    sb.put_cmc(1, 0xC1000000)  # ByBlock
    var ss = _BitBuf()
    ss.put_text("Wall")
    ss.put_text("desc")
    var sr = _BitBuf()
    sr.put_handle_abs(1)  # owner
    sr.put_handle_abs(55)  # ltype handle
    var st_built = _make_record(sb, ss, sr, 20, True)
    var st_opt = decode_mline_style(st_built[0], st_built[1], 2018)
    assert_true(Bool(st_opt))
    assert_equal(st_opt.value().fill_color, 256)
    assert_equal(st_opt.value().elements[0].aci, 0)

    var sb13 = _BitBuf()
    sb13.put_bs(0)
    sb13.put_bl(0)
    sb13.put_bit(1)
    sb13.put_bit(0)  # has_ds_binary (v2013+)
    sb13.put_bs(0)
    sb13.put_cmc(3, 0)
    sb13.put_bd(1.0)
    sb13.put_bd(1.0)
    sb13.put_byte(2)
    sb13.put_bd(0.0)
    sb13.put_cmc(2, 0)
    sb13.put_bs(0xFFFE)  # -2 ByBlock
    sb13.put_bd(0.5)
    sb13.put_cmc(3, 0)
    sb13.put_bs(1)  # +1
    var ss13 = _BitBuf()
    ss13.put_text("W2")
    ss13.put_text("")
    var sr13 = _BitBuf()
    sr13.put_handle_abs(1)
    var st13_built = _make_record(sb13, ss13, sr13, 21, True)
    var st13 = decode_mline_style(st13_built[0], st13_built[1], 2013)
    assert_true(Bool(st13))
    assert_equal(st13.value().elements[0].ltype_index, -2)
    assert_equal(st13.value().elements[1].ltype_index, 1)

    assert_false(Bool(decode_mline_style(empty_list, no_str, 2018)))
    var st_nopfx = _make_record(sb, ss, _BitBuf(), 20, True)
    assert_false(Bool(decode_mline_style(st_nopfx[0], st_nopfx[1], 2018)))
    var ss_empty = _BitBuf()
    ss_empty.put_text("")
    ss_empty.put_text("")
    var st_en = _make_record(sb, ss_empty, sr, 20, True)
    assert_false(Bool(decode_mline_style(st_en[0], st_en[1], 2018)))
    # empty strings stream (d.strings.failed), missing desc string, truncated flags body
    var st_sf = _make_record(sb, _BitBuf(), sr, 20, True)
    assert_false(Bool(decode_mline_style(st_sf[0], st_sf[1], 2018)))
    var ss_nodesc = _BitBuf()
    ss_nodesc.put_text("Wall")
    var st_nd = _make_record(sb, ss_nodesc, sr, 20, True)
    assert_false(Bool(decode_mline_style(st_nd[0], st_nd[1], 2018)))
    var sb_bf = _BitBuf()
    sb_bf.put_bs(0)
    sb_bf.put_bl(0)
    sb_bf.put_bit(1)
    sb_bf.put_bit(0)
    sb_bf.put_bs(0)
    var st_bf = _make_record(sb_bf, ss, sr, 20, True)
    assert_false(Bool(decode_mline_style(st_bf[0], st_bf[1], 2018)))
    # count == 0
    var sb_c0 = _BitBuf()
    sb_c0.put_bs(0)
    sb_c0.put_bl(0)
    sb_c0.put_bit(1)
    sb_c0.put_bit(0)
    sb_c0.put_bs(0)
    sb_c0.put_cmc(7, 0)
    sb_c0.put_bd(1.0)
    sb_c0.put_bd(1.0)
    sb_c0.put_byte(0)
    var st_c0 = _make_record(sb_c0, ss, sr, 20, True)
    assert_false(Bool(decode_mline_style(st_c0[0], st_c0[1], 2018)))
    # count > avail // 14
    var sb_cb = _BitBuf()
    sb_cb.put_bs(0)
    sb_cb.put_bl(0)
    sb_cb.put_bit(1)
    sb_cb.put_bit(0)
    sb_cb.put_bs(0)
    sb_cb.put_cmc(7, 0)
    sb_cb.put_bd(1.0)
    sb_cb.put_bd(1.0)
    sb_cb.put_byte(10)
    var st_cb = _make_record(sb_cb, ss, sr, 20, True)
    assert_false(Bool(decode_mline_style(st_cb[0], st_cb[1], 2018)))
    # truncated element body
    var sb_eb = _BitBuf()
    sb_eb.put_bs(0)
    sb_eb.put_bl(0)
    sb_eb.put_bit(1)
    sb_eb.put_bit(0)
    sb_eb.put_bs(0)
    sb_eb.put_cmc(7, 0)
    sb_eb.put_bd(1.0)
    sb_eb.put_bd(1.0)
    sb_eb.put_byte(1)
    sb_eb.put_bd(0.5)
    sb_eb.put_bs(1)
    sb_eb.put_bl(0)
    var st_eb = _make_record(sb_eb, ss, sr, 20, True)
    assert_false(Bool(decode_mline_style(st_eb[0], st_eb[1], 2018)))
    # truncated v2018 handle ref
    var sr_bad = _BitBuf()
    sr_bad.put_handle_abs(1)
    sr_bad.put_byte(0x45)
    var st_rb = _make_record(sb, ss, sr_bad, 20, True)
    assert_false(Bool(decode_mline_style(st_rb[0], st_rb[1], 2018)))
    # trailing string (accepted — not rejected) & CMC missing color name (sets d.strings.failed)
    var sb_cname = _BitBuf()
    sb_cname.put_bs(0)
    sb_cname.put_bl(0)
    sb_cname.put_bit(1)
    sb_cname.put_bit(0)
    sb_cname.put_bs(0)
    sb_cname.put_cmc(7, 0)
    sb_cname.put_bd(1.0)
    sb_cname.put_bd(1.0)
    sb_cname.put_byte(1)
    sb_cname.put_bd(0.5)
    sb_cname.put_cmc(
        1, 0, 1
    )  # names=1 -> reads missing color name string -> d.strings.failed
    var st_str = _make_record(sb_cname, ss, sr, 20, True)
    assert_false(Bool(decode_mline_style(st_str[0], st_str[1], 2018)))
    var sb_trail = _BitBuf()
    sb_trail.append_buf(sb)
    sb_trail.put_byte(0)
    var st_tr = _make_record(sb_trail, ss, sr, 20, True)
    assert_false(Bool(decode_mline_style(st_tr[0], st_tr[1], 2018)))

    # decode_mline_payload: 1 vertex, 1 line, 2 seg params, 1 area param + fields() + refusals
    var pb = _BitBuf()
    pb.put_bd(2.0)  # scale
    pb.put_byte(0)  # justification
    pb.put_point(0.0, 0.0, 0.0)  # start
    pb.put_point(0.0, 0.0, 1.0)  # normal
    pb.put_bs(0)  # flags
    pb.put_byte(1)  # line_count
    pb.put_bs(1)  # vertex_count
    pb.put_point(1.0, 0.0, 0.0)  # vertex
    pb.put_point(1.0, 0.0, 0.0)  # dir (12)
    pb.put_point(0.0, 1.0, 0.0)  # miter (13)
    pb.put_bs(2)  # n_seg
    pb.put_bd(0.5)  # seg offset 0
    pb.put_bd(1.5)  # seg offset 1
    pb.put_bs(1)  # n_area
    pb.put_bd(0.25)  # area param
    var pr = _BitBuf()
    pr.put_handle_abs(20)  # style
    var pl_built = _make_record(pb, _BitBuf(), pr, 30, False)
    var pl_opt = decode_mline_payload(pl_built[0], pl_built[1], 2018)
    assert_true(Bool(pl_opt))
    assert_true(len(pl_opt.value().fields("Wall").items) > 0)

    # require_style=True with missing style (both refs.failed and valid handle 0) vs require_style=False
    var pl_ns = _make_record(pb, _BitBuf(), _BitBuf(), 30, False)
    assert_false(Bool(decode_mline_payload(pl_ns[0], pl_ns[1], 2018, True)))
    assert_true(Bool(decode_mline_payload(pl_ns[0], pl_ns[1], 2018, False)))
    var pr_zero = _BitBuf()
    pr_zero.put_byte(0x40)  # valid handle 0
    var pl_z0 = _make_record(pb, _BitBuf(), pr_zero, 30, False)
    assert_false(Bool(decode_mline_payload(pl_z0[0], pl_z0[1], 2018, True)))
    # invalid BD in n_seg -> d.body.failed at n_area check (line 316)
    var pb_bds = _BitBuf()
    pb_bds.put_bd(1.0)
    pb_bds.put_byte(0)
    pb_bds.put_point(0.0, 0.0, 0.0)
    pb_bds.put_point(0.0, 0.0, 1.0)
    pb_bds.put_bs(0)
    pb_bds.put_byte(1)
    pb_bds.put_bs(1)
    pb_bds.put_point(1.0, 0.0, 0.0)
    pb_bds.put_point(1.0, 0.0, 0.0)
    pb_bds.put_point(0.0, 1.0, 0.0)
    pb_bds.put_bs(1)
    pb_bds.put_bits(3, 2)  # invalid BD
    pb_bds.put_bs(0)
    var pl_bds = _make_record(pb_bds, _BitBuf(), pr, 30, False)
    assert_false(Bool(decode_mline_payload(pl_bds[0], pl_bds[1], 2018)))
    # invalid BD in n_area -> d.body.failed at end check (line 320)
    var pb_bda = _BitBuf()
    pb_bda.put_bd(1.0)
    pb_bda.put_byte(0)
    pb_bda.put_point(0.0, 0.0, 0.0)
    pb_bda.put_point(0.0, 0.0, 1.0)
    pb_bda.put_bs(0)
    pb_bda.put_byte(1)
    pb_bda.put_bs(1)
    pb_bda.put_point(1.0, 0.0, 0.0)
    pb_bda.put_point(1.0, 0.0, 0.0)
    pb_bda.put_point(0.0, 1.0, 0.0)
    pb_bda.put_bs(0)
    pb_bda.put_bs(1)
    pb_bda.put_bits(3, 2)  # invalid BD
    var pl_bda = _make_record(pb_bda, _BitBuf(), pr, 30, False)
    assert_false(Bool(decode_mline_payload(pl_bda[0], pl_bda[1], 2018)))
    # empty body (d.body.failed on line 287)
    var pl_emp = _make_record(_BitBuf(), _BitBuf(), pr, 30, False)
    assert_false(Bool(decode_mline_payload(pl_emp[0], pl_emp[1], 2018)))
    # bad justification > 2
    var pb_j = _BitBuf()
    pb_j.put_bd(1.0)
    pb_j.put_byte(3)
    pb_j.put_point(0.0, 0.0, 0.0)
    pb_j.put_point(0.0, 0.0, 1.0)
    pb_j.put_bs(0)
    pb_j.put_byte(1)
    pb_j.put_bs(0)
    var pl_j = _make_record(pb_j, _BitBuf(), pr, 30, False)
    assert_false(Bool(decode_mline_payload(pl_j[0], pl_j[1], 2018)))
    # vertex_count > avail // min_bits
    var pb_vb = _BitBuf()
    pb_vb.put_bd(1.0)
    pb_vb.put_byte(0)
    pb_vb.put_point(0.0, 0.0, 0.0)
    pb_vb.put_point(0.0, 0.0, 1.0)
    pb_vb.put_bs(0)
    pb_vb.put_byte(1)
    pb_vb.put_bs(10)
    var pl_vb = _make_record(pb_vb, _BitBuf(), pr, 30, False)
    assert_false(Bool(decode_mline_payload(pl_vb[0], pl_vb[1], 2018)))
    # vertex_count = 0 (valid)
    var pb_v0 = _BitBuf()
    pb_v0.put_bd(1.0)
    pb_v0.put_byte(0)
    pb_v0.put_point(0.0, 0.0, 0.0)
    pb_v0.put_point(0.0, 0.0, 1.0)
    pb_v0.put_bs(0)
    pb_v0.put_byte(1)
    pb_v0.put_bs(0)
    var pl_v0 = _make_record(pb_v0, _BitBuf(), pr, 30, False)
    assert_true(Bool(decode_mline_payload(pl_v0[0], pl_v0[1], 2018)))
    # line_count = 0 (valid)
    var pb_l0 = _BitBuf()
    pb_l0.put_bd(1.0)
    pb_l0.put_byte(0)
    pb_l0.put_point(0.0, 0.0, 0.0)
    pb_l0.put_point(0.0, 0.0, 1.0)
    pb_l0.put_bs(0)
    pb_l0.put_byte(0)
    pb_l0.put_bs(1)
    pb_l0.put_point(1.0, 0.0, 0.0)
    pb_l0.put_point(1.0, 0.0, 0.0)
    pb_l0.put_point(0.0, 1.0, 0.0)
    var pl_l0 = _make_record(pb_l0, _BitBuf(), pr, 30, False)
    assert_true(Bool(decode_mline_payload(pl_l0[0], pl_l0[1], 2018)))
    # n_seg = 0, n_area = 0 (valid)
    var pb_z = _BitBuf()
    pb_z.put_bd(1.0)
    pb_z.put_byte(0)
    pb_z.put_point(0.0, 0.0, 0.0)
    pb_z.put_point(0.0, 0.0, 1.0)
    pb_z.put_bs(0)
    pb_z.put_byte(1)
    pb_z.put_bs(1)
    pb_z.put_point(1.0, 0.0, 0.0)
    pb_z.put_point(1.0, 0.0, 0.0)
    pb_z.put_point(0.0, 1.0, 0.0)
    pb_z.put_bs(0)
    pb_z.put_bs(0)
    var pl_z = _make_record(pb_z, _BitBuf(), pr, 30, False)
    assert_true(Bool(decode_mline_payload(pl_z[0], pl_z[1], 2018)))
    # line_count = 2 where 1st line n_seg fails with d.body.failed inside line loop
    var pb_lf = _BitBuf()
    pb_lf.put_bd(1.0)
    pb_lf.put_byte(0)
    pb_lf.put_point(0.0, 0.0, 0.0)
    pb_lf.put_point(0.0, 0.0, 1.0)
    pb_lf.put_bs(0)
    pb_lf.put_byte(2)
    pb_lf.put_bs(1)
    pb_lf.put_point(1.0, 0.0, 0.0)
    pb_lf.put_point(1.0, 0.0, 0.0)
    pb_lf.put_point(0.0, 1.0, 0.0)
    pb_lf.put_bs(0)
    pb_lf.put_bs(1)
    pb_lf.put_bits(3, 2)  # invalid BD -> body.failed before 2nd line
    pb_lf.put_bits(0, 6)
    var pl_lf = _make_record(pb_lf, _BitBuf(), pr, 30, False)
    assert_false(Bool(decode_mline_payload(pl_lf[0], pl_lf[1], 2018)))
    # truncated n_seg / n_area
    var pb_tns = _BitBuf()
    pb_tns.put_bd(1.0)
    pb_tns.put_byte(0)
    pb_tns.put_point(0.0, 0.0, 0.0)
    pb_tns.put_point(0.0, 0.0, 1.0)
    pb_tns.put_bs(0)
    pb_tns.put_byte(1)
    pb_tns.put_bs(1)
    pb_tns.put_point(1.0, 0.0, 0.0)
    pb_tns.put_point(1.0, 0.0, 0.0)
    pb_tns.put_point(0.0, 1.0, 0.0)
    pb_tns.put_byte(0)
    var pl_tns = _make_record(pb_tns, _BitBuf(), pr, 30, False)
    assert_false(Bool(decode_mline_payload(pl_tns[0], pl_tns[1], 2018)))
    # 2 vertices where 1st vertex leaves d.body.failed -> hits vertex loop line 296
    var pb_vf = _BitBuf()
    pb_vf.put_bd(1.0)
    pb_vf.put_byte(0)
    pb_vf.put_point(0.0, 0.0, 0.0)
    pb_vf.put_point(0.0, 0.0, 1.0)
    pb_vf.put_bs(0)
    pb_vf.put_byte(1)
    pb_vf.put_bs(2)
    pb_vf.put_point(1.0, 0.0, 0.0)
    pb_vf.put_point(1.0, 0.0, 0.0)
    pb_vf.put_point(0.0, 1.0, 0.0)
    pb_vf.put_bs(0)
    pb_vf.put_bs(1)
    pb_vf.put_bits(3, 2)  # invalid BD -> body.failed entering 2nd vertex
    pb_vf.put_bits(0, 30)
    var pl_vf = _make_record(pb_vf, _BitBuf(), pr, 30, False)
    assert_false(Bool(decode_mline_payload(pl_vf[0], pl_vf[1], 2018)))

    # bad n_seg
    var pb_ns = _BitBuf()
    pb_ns.put_bd(1.0)
    pb_ns.put_byte(0)
    pb_ns.put_point(0.0, 0.0, 0.0)
    pb_ns.put_point(0.0, 0.0, 1.0)
    pb_ns.put_bs(0)
    pb_ns.put_byte(1)
    pb_ns.put_bs(1)
    pb_ns.put_point(1.0, 0.0, 0.0)
    pb_ns.put_point(1.0, 0.0, 0.0)
    pb_ns.put_point(0.0, 1.0, 0.0)
    pb_ns.put_bs(200)  # n_seg > avail
    var pl_bns = _make_record(pb_ns, _BitBuf(), pr, 30, False)
    assert_false(Bool(decode_mline_payload(pl_bns[0], pl_bns[1], 2018)))

    # bad n_area
    var pb_na = _BitBuf()
    pb_na.put_bd(1.0)
    pb_na.put_byte(0)
    pb_na.put_point(0.0, 0.0, 0.0)
    pb_na.put_point(0.0, 0.0, 1.0)
    pb_na.put_bs(0)
    pb_na.put_byte(1)
    pb_na.put_bs(1)
    pb_na.put_point(1.0, 0.0, 0.0)
    pb_na.put_point(1.0, 0.0, 0.0)
    pb_na.put_point(0.0, 1.0, 0.0)
    pb_na.put_bs(0)  # n_seg = 0
    pb_na.put_bs(200)  # n_area > avail
    var pl_bna = _make_record(pb_na, _BitBuf(), pr, 30, False)
    assert_false(Bool(decode_mline_payload(pl_bna[0], pl_bna[1], 2018)))

    # trailing byte in mline payload
    var pb_tr = _BitBuf()
    pb_tr.append_buf(pb)
    pb_tr.put_byte(0)
    var pl_tr = _make_record(pb_tr, _BitBuf(), pr, 30, False)
    assert_false(Bool(decode_mline_payload(pl_tr[0], pl_tr[1], 2018)))

    # truncated vertex body inside loop
    var pb_tv = _BitBuf()
    pb_tv.put_bd(1.0)
    pb_tv.put_byte(0)
    pb_tv.put_point(0.0, 0.0, 0.0)
    pb_tv.put_point(0.0, 0.0, 1.0)
    pb_tv.put_bs(0)
    pb_tv.put_byte(1)
    pb_tv.put_bs(2)  # 2 vertices, only 1 present
    pb_tv.put_point(1.0, 0.0, 0.0)
    pb_tv.put_point(1.0, 0.0, 0.0)
    pb_tv.put_point(0.0, 1.0, 0.0)
    pb_tv.put_bs(0)
    pb_tv.put_bs(0)
    var pl_tv = _make_record(pb_tv, _BitBuf(), pr, 30, False)
    assert_false(Bool(decode_mline_payload(pl_tv[0], pl_tv[1], 2018)))


def _put_table_cell(
    mut b: _BitBuf,
    mut strs: _BitBuf,
    mut refs: _BitBuf,
    cell_type: Int,
    flags: Int,
    with_attrs: Bool = False,
    attr_count: Int = 0,
    with_flags: Bool = True,
    content_h: Int = 5,
):
    b.put_bs(cell_type)  # 171
    b.put_byte(0)  # 172
    b.put_bit(0)  # 173
    b.put_bit(0)  # 174
    b.put_bl(0)  # 175
    b.put_bl(0)  # 176
    b.put_bd(0.0)  # rotation
    refs.put_handle_abs(content_h)
    if cell_type == TABLE_CELL_BLOCK:
        b.put_bd(1.0)  # 144
        b.put_bit(1 if with_attrs else 0)
        if with_attrs:
            b.put_bs(attr_count)
            for _ in range(attr_count):
                refs.put_handle_abs(7)
                b.put_bs(0)
                strs.put_text("A")
    b.put_bit(1 if with_flags else 0)
    if with_flags:
        b.put_bl(flags)
        b.put_byte(0)  # edge_flags
    if (flags & 1) != 0:
        b.put_bs(1)
    if (flags & 2) != 0:
        b.put_bit(1)
    if (flags & 4) != 0:
        b.put_cmc(1)
    if (flags & 8) != 0:
        b.put_cmc(2)
    if (flags & 16) != 0:
        refs.put_handle_abs(9)
    if (flags & 32) != 0:
        b.put_bd(2.0)
    for i in range(4):
        if (flags & (64 << i)) != 0:
            b.put_cmc(3)
        if (flags & (1024 << i)) != 0:
            b.put_bs(25)
        if (flags & (16384 << i)) != 0:
            if i == 3:
                b.put_bl(1)
            else:
                b.put_bs(1)
    b.put_bl(0)  # 92
    # table value: flags=0, kind=0, val=0, unit=12, text=""
    b.put_bl(0)
    b.put_bl(0)
    b.put_bl(0)
    b.put_bl(12)
    strs.put_text("")


def _put_table_rules(mut b: _BitBuf, mut refs: _BitBuf, all_on: Bool):
    b.put_bit(1 if all_on else 0)
    if all_on:
        var f = (
            1
            | 2
            | 4
            | 8
            | 16
            | (32 | 64 | 128)
            | (256 | 512 | 1024)
            | (2048 | 4096 | 8192)
            | (16384 | 32768 | 65536)
            | (131072 | 262144 | 524288)
            | (1048576 | 2097152 | 4194304)
        )
        b.put_bl(f)
        b.put_bit(1)  # 280
        b.put_bs(1)  # 70
        b.put_bd(1.0)  # 40
        b.put_bd(2.0)  # 41
        for _ in range(3):
            b.put_cmc(1)
        for _ in range(3):
            b.put_bit(1)
        for _ in range(3):
            b.put_cmc(2)
        for _ in range(3):
            b.put_bs(1)
        for _ in range(3):
            refs.put_handle_abs(3)
        for _ in range(3):
            b.put_bd(1.0)
    for i in range(3):
        b.put_bit(1 if all_on else 0)
        if all_on:
            b.put_bl(1)  # bit 0 only
            if i == 0:
                b.put_cmc(1)
            else:
                b.put_bs(25)


def test_table_full_coverage() raises:
    # Full inline table with block cell + attrs + all cell override flags + all rule flags
    var all_cell_flags = (
        1
        | 2
        | 4
        | 8
        | 16
        | 32
        | (64 | 128 | 256 | 512)
        | (1024 | 2048 | 4096 | 8192)
        | (16384 | 32768 | 65536 | 131072)
    )
    var b = _BitBuf()
    var s = _BitBuf()
    var r = _BitBuf()
    b.put_point(0.0, 0.0, 0.0)
    b.put_bits(0, 2)  # scale_mode 0: explicit sx + dd sy/sz
    b.put_bits(2, 2)  # wait: take_double reads raw 8 bytes (no 2-bit tag!)
    # Rebuild cleanly using raw doubles
    b = _BitBuf()
    s = _BitBuf()
    r = _BitBuf()
    b.put_point(0.0, 0.0, 0.0)
    b.put_bits(3, 2)  # scale_mode 3 -> sx=sy=sz=1.0
    b.put_bd(0.0)  # rotation
    b.put_point(0.0, 0.0, 1.0)  # normal
    b.put_bit(1)  # has_attrs
    b.put_bl(1)  # owned_count = 1
    r.put_handle_abs(10)  # block
    r.put_handle_abs(11)  # owned[0]
    r.put_handle_abs(12)  # attr_end
    r.put_handle_abs(13)  # style
    b.put_bs(0)  # flags
    b.put_point(1.0, 0.0, 0.0)  # horizontal
    b.put_bl(1)  # cols
    b.put_bl(2)  # rows
    b.put_bd(10.0)  # col 0
    b.put_bd(5.0)  # row 0
    b.put_bd(5.0)  # row 1
    _put_table_cell(b, s, r, TABLE_CELL_BLOCK, all_cell_flags, True, 1)
    _put_table_cell(b, s, r, TABLE_CELL_TEXT, 0, False, 0, False, 5)
    _put_table_rules(b, r, True)
    var rec = _make_record(b, s, r, 100, True)
    var ok = decode_inline_table(rec[0], rec[1], 2007)
    assert_true(Bool(ok))

    # Scale mode 0 (raw double + 2 DD), block cell with attr_count too large, bad cell_type
    var b0 = _BitBuf()
    var s0 = _BitBuf()
    var r0 = _BitBuf()
    b0.put_point(0.0, 0.0, 0.0)
    b0.put_bits(0, 2)  # scale_mode 0
    var one_bits = bitcast[DType.uint64](Float64(1.0))
    for k in range(8):
        b0.put_byte(Int((one_bits >> UInt64(k * 8)) & UInt64(0xFF)))
    b0.put_bits(0, 2)  # dd sy = default
    b0.put_bits(0, 2)  # dd sz = default
    b0.put_bd(0.0)
    b0.put_point(0.0, 0.0, 1.0)
    b0.put_bit(0)  # no attrs
    r0.put_handle_abs(10)  # block
    r0.put_handle_abs(13)  # style
    b0.put_bs(0)
    b0.put_point(1.0, 0.0, 0.0)
    b0.put_bl(1)
    b0.put_bl(1)
    b0.put_bd(10.0)
    b0.put_bd(5.0)
    _put_table_cell(b0, s0, r0, TABLE_CELL_TEXT, 0, False, 0, True, 0)
    _put_table_rules(b0, r0, False)
    var rec0 = _make_record(b0, s0, r0, 100, True)
    assert_true(Bool(decode_inline_table(rec0[0], rec0[1], 2007)))

    # Bad inline tables: missing strings, block==0, cols==0, bad cell_type, attr_count overflow
    var rec_ns = _make_record(b0, s0, r0, 100, False)
    assert_false(Bool(decode_inline_table(rec_ns[0], rec_ns[1], 2007)))
    var r_zb = _BitBuf()
    r_zb.put_handle_abs(0)
    var rec_zb = _make_record(b0, s0, r_zb, 100, True)
    assert_false(Bool(decode_inline_table(rec_zb[0], rec_zb[1], 2007)))
    var b_bt = _BitBuf()
    var s_bt = _BitBuf()
    var r_bt = _BitBuf()
    b_bt.put_point(0.0, 0.0, 0.0)
    b_bt.put_bits(2, 2)  # scale_mode 2
    for k in range(8):
        b_bt.put_byte(Int((one_bits >> UInt64(k * 8)) & UInt64(0xFF)))
    b_bt.put_bd(0.0)
    b_bt.put_point(0.0, 0.0, 1.0)
    b_bt.put_bit(0)
    r_bt.put_handle_abs(10)
    r_bt.put_handle_abs(13)
    b_bt.put_bs(0)
    b_bt.put_point(1.0, 0.0, 0.0)
    b_bt.put_bl(1)
    b_bt.put_bl(1)
    b_bt.put_bd(10.0)
    b_bt.put_bd(5.0)
    _put_table_cell(b_bt, s_bt, r_bt, 99, 0)  # bad cell_type
    _put_table_rules(b_bt, r_bt, False)
    var rec_bt = _make_record(b_bt, s_bt, r_bt, 100, True)
    assert_false(Bool(decode_inline_table(rec_bt[0], rec_bt[1], 2007)))
    # attr_count overflow & truncated attr loop
    var b_ao = _BitBuf()
    var s_ao = _BitBuf()
    var r_ao = _BitBuf()
    b_ao.put_point(0.0, 0.0, 0.0)
    b_ao.put_bits(3, 2)
    b_ao.put_bd(0.0)
    b_ao.put_point(0.0, 0.0, 1.0)
    b_ao.put_bit(0)
    r_ao.put_handle_abs(10)
    r_ao.put_handle_abs(13)
    b_ao.put_bs(0)
    b_ao.put_point(1.0, 0.0, 0.0)
    b_ao.put_bl(1)
    b_ao.put_bl(1)
    b_ao.put_bd(10.0)
    b_ao.put_bd(5.0)
    _put_table_cell(b_ao, s_ao, r_ao, TABLE_CELL_BLOCK, 0, True, 50)
    _put_table_rules(b_ao, r_ao, False)
    var r_ao_short = _BitBuf()
    r_ao_short.put_handle_abs(10)
    r_ao_short.put_handle_abs(13)
    r_ao_short.put_handle_abs(5)
    var rec_ao = _make_record(b_ao, s_ao, r_ao_short, 100, True)
    assert_false(Bool(decode_inline_table(rec_ao[0], rec_ao[1], 2007)))
    # block cell with with_attrs=True, attr_count=0 (table.mojo:125 False)
    var b_a0 = _BitBuf()
    var s_a0 = _BitBuf()
    var r_a0 = _BitBuf()
    b_a0.put_point(0.0, 0.0, 0.0)
    b_a0.put_bits(3, 2)
    b_a0.put_bd(0.0)
    b_a0.put_point(0.0, 0.0, 1.0)
    b_a0.put_bit(0)
    r_a0.put_handle_abs(10)
    r_a0.put_handle_abs(13)
    b_a0.put_bs(0)
    b_a0.put_point(1.0, 0.0, 0.0)
    b_a0.put_bl(1)
    b_a0.put_bl(1)
    b_a0.put_bd(10.0)
    b_a0.put_bd(5.0)
    _put_table_cell(b_a0, s_a0, r_a0, TABLE_CELL_BLOCK, 0, True, 0)
    _put_table_rules(b_a0, r_a0, False)
    var rec_a0 = _make_record(b_a0, s_a0, r_a0, 100, True)
    assert_true(Bool(decode_inline_table(rec_a0[0], rec_a0[1], 2007)))

    # cols == 0 / rows == 0
    var b_zc = _BitBuf()
    var r_zc = _BitBuf()
    b_zc.put_point(0.0, 0.0, 0.0)
    b_zc.put_bits(3, 2)
    b_zc.put_bd(0.0)
    b_zc.put_point(0.0, 0.0, 1.0)
    b_zc.put_bit(0)
    r_zc.put_handle_abs(10)
    r_zc.put_handle_abs(13)
    b_zc.put_bs(0)
    b_zc.put_point(1.0, 0.0, 0.0)
    b_zc.put_bl(0)
    b_zc.put_bl(0)
    var rec_zc = _make_record(b_zc, _BitBuf(), r_zc, 100, True)
    assert_false(Bool(decode_inline_table(rec_zc[0], rec_zc[1], 2007)))

    # decode_table_style_legacy (valid, negative lw, missing strings, truncated)
    var bs = _BitBuf()
    var ss = _BitBuf()
    var rs = _BitBuf()
    bs.put_bl(0)  # xdata
    bs.put_bl(0)  # reactor_count
    bs.put_bit(1)  # no_xdict
    rs.put_handle_abs(50)  # owner
    ss.put_text("TS")  # 3
    bs.put_bs(0)  # 70
    bs.put_bs(0)  # 71
    bs.put_bd(0.0)  # 40
    bs.put_bd(0.0)  # 41
    bs.put_bit(0)  # 280
    bs.put_bit(0)  # 281
    for _ in range(3):
        rs.put_handle_abs(1)  # 7
        bs.put_bd(1.0)  # 140
        bs.put_bs(1)  # 170
        bs.put_cmc(1)  # 62
        bs.put_cmc(2)  # 63
        bs.put_bit(0)  # 283
        for e in range(6):
            bs.put_bs(0xFFFD if e == 0 else 25)  # negative lw (-3)
            bs.put_bit(1)
            bs.put_cmc(1)
        bs.put_bl(0)  # 90
        bs.put_bl(0)  # 91
        ss.put_text("F")  # 1
    var rec_s = _make_record(bs, ss, rs, 51, True)
    var owner = 0
    assert_true(
        Bool(decode_table_style_legacy(rec_s[0], rec_s[1], 2007, owner))
    )
    var rec_s_ns = _make_record(bs, ss, rs, 51, False)
    assert_false(
        Bool(decode_table_style_legacy(rec_s_ns[0], rec_s_ns[1], 2007, owner))
    )
    var rec_s_tr = _make_record(_BitBuf(), _BitBuf(), rs, 51, True)
    assert_false(
        Bool(decode_table_style_legacy(rec_s_tr[0], rec_s_tr[1], 2007, owner))
    )
    # table style with body.failed inside loop 2, and refs.failed / strings.failed at end
    var bs_f = _BitBuf()
    bs_f.put_bs(0)  # xdata
    bs_f.put_bl(0)  # reactors
    bs_f.put_bit(1)  # no_xdict
    bs_f.put_bs(0)
    bs_f.put_bs(0)
    bs_f.put_bd(0.0)
    bs_f.put_bd(0.0)
    bs_f.put_bit(0)
    bs_f.put_bit(0)
    var rs_f = _BitBuf()
    rs_f.put_handle_abs(50)
    var ss_f = _BitBuf()
    ss_f.put_text("TS")
    var rec_sf = _make_record(bs_f, ss_f, rs_f, 51, True)
    assert_false(
        Bool(decode_table_style_legacy(rec_sf[0], rec_sf[1], 2007, owner))
    )
    # Complete body, missing refs at end
    var rec_s_mr = _make_record(bs, ss, rs_f, 51, True)
    assert_false(
        Bool(decode_table_style_legacy(rec_s_mr[0], rec_s_mr[1], 2007, owner))
    )
    # Complete body, missing strings at end
    var rec_s_ms = _make_record(bs, ss_f, rs, 51, True)
    assert_false(
        Bool(decode_table_style_legacy(rec_s_ms[0], rec_s_ms[1], 2007, owner))
    )
    # table style failing inside 3rd (last) iteration -> hits line 262 cond 0 True
    var bs_l3 = _BitBuf()
    bs_l3.append_buf(bs)
    var bs_l3_trim = _BitBuf()
    for i in range(len(bs_l3.bits) - 8):
        bs_l3_trim.bits.append(bs_l3.bits[i])
    var rec_sl3 = _make_record(bs_l3_trim, ss, rs, 51, True)
    assert_false(
        Bool(decode_table_style_legacy(rec_sl3[0], rec_sl3[1], 2007, owner))
    )

    # Inline table: block cell without attrs, attr loop body.failed, owned_count<0 / >avail,
    # bad cols/rows (rows==0, cols>5000, rows>5000, overflow, body.failed), cell 2 body.failed,
    # final refs.failed / strings.failed
    var b_ba = _BitBuf()
    var s_ba = _BitBuf()
    var r_ba = _BitBuf()
    b_ba.put_point(0.0, 0.0, 0.0)
    b_ba.put_bits(3, 2)
    b_ba.put_bd(0.0)
    b_ba.put_point(0.0, 0.0, 1.0)
    b_ba.put_bit(0)
    r_ba.put_handle_abs(10)
    r_ba.put_handle_abs(13)
    b_ba.put_bs(0)
    b_ba.put_point(1.0, 0.0, 0.0)
    b_ba.put_bl(1)
    b_ba.put_bl(1)
    b_ba.put_bd(10.0)
    b_ba.put_bd(5.0)
    _put_table_cell(b_ba, s_ba, r_ba, TABLE_CELL_BLOCK, 0, False, 0)
    _put_table_rules(b_ba, r_ba, False)
    var rec_ba = _make_record(b_ba, s_ba, r_ba, 100, True)
    assert_true(Bool(decode_inline_table(rec_ba[0], rec_ba[1], 2007)))
    # attr loop with 2 attrs where string 0 fails
    var b_af = _BitBuf()
    var r_af = _BitBuf()
    b_af.put_point(0.0, 0.0, 0.0)
    b_af.put_bits(3, 2)
    b_af.put_bd(0.0)
    b_af.put_point(0.0, 0.0, 1.0)
    b_af.put_bit(0)
    r_af.put_handle_abs(10)
    r_af.put_handle_abs(13)
    b_af.put_bs(0)
    b_af.put_point(1.0, 0.0, 0.0)
    b_af.put_bl(1)
    b_af.put_bl(1)
    b_af.put_bd(10.0)
    b_af.put_bd(5.0)
    var s_af = _BitBuf()
    _put_table_cell(b_af, s_af, r_af, TABLE_CELL_BLOCK, 0, True, 2)
    var rec_af = _make_record(b_af, _BitBuf(), r_af, 100, True)
    assert_false(Bool(decode_inline_table(rec_af[0], rec_af[1], 2007)))
    # owned_count > avail and owned_count < 0
    for bad_oc in [-1, 99]:
        var bo = _BitBuf()
        var ro = _BitBuf()
        bo.put_point(0.0, 0.0, 0.0)
        bo.put_bits(3, 2)
        bo.put_bd(0.0)
        bo.put_point(0.0, 0.0, 1.0)
        bo.put_bit(1)
        bo.put_bl(bad_oc)
        ro.put_handle_abs(10)
        var reco = _make_record(bo, _BitBuf(), ro, 100, True)
        assert_false(Bool(decode_inline_table(reco[0], reco[1], 2007)))
    # cols/rows validation variants
    var cr_cases: List[Tuple[Int, Int]] = [
        (1, 0),
        (5001, 1),
        (1, 5001),
        (100, 100),
    ]
    for i in range(len(cr_cases)):
        var bc = _BitBuf()
        var rc = _BitBuf()
        bc.put_point(0.0, 0.0, 0.0)
        bc.put_bits(3, 2)
        bc.put_bd(0.0)
        bc.put_point(0.0, 0.0, 1.0)
        bc.put_bit(0)
        rc.put_handle_abs(10)
        rc.put_handle_abs(13)
        bc.put_bs(0)
        bc.put_point(1.0, 0.0, 0.0)
        bc.put_bl(cr_cases[i][0])
        bc.put_bl(cr_cases[i][1])
        var recc = _make_record(bc, _BitBuf(), rc, 100, True)
        assert_false(Bool(decode_inline_table(recc[0], recc[1], 2007)))
    # body.failed at line 308 (truncated before horizontal)
    var b_t308 = _BitBuf()
    var r_t308 = _BitBuf()
    b_t308.put_point(0.0, 0.0, 0.0)
    b_t308.put_bits(3, 2)
    b_t308.put_bd(0.0)
    b_t308.put_point(0.0, 0.0, 1.0)
    b_t308.put_bit(0)
    r_t308.put_handle_abs(10)
    r_t308.put_handle_abs(13)
    var rec_t308 = _make_record(b_t308, _BitBuf(), r_t308, 100, True)
    assert_false(Bool(decode_inline_table(rec_t308[0], rec_t308[1], 2007)))
    # 2 cells where cell 1 fails body (triggers cell 2 body.failed)
    var b_c2 = _BitBuf()
    var s_c2 = _BitBuf()
    var r_c2 = _BitBuf()
    b_c2.put_point(0.0, 0.0, 0.0)
    b_c2.put_bits(3, 2)
    b_c2.put_bd(0.0)
    b_c2.put_point(0.0, 0.0, 1.0)
    b_c2.put_bit(0)
    r_c2.put_handle_abs(10)
    r_c2.put_handle_abs(13)
    b_c2.put_bs(0)
    b_c2.put_point(1.0, 0.0, 0.0)
    b_c2.put_bl(1)
    b_c2.put_bl(2)
    b_c2.put_bd(1.0)
    b_c2.put_bd(1.0)
    b_c2.put_bd(1.0)
    _put_table_cell(b_c2, s_c2, r_c2, 99, 0)  # fails cell 0
    for _ in range(40):
        b_c2.put_bit(0)
    var rec_c2 = _make_record(b_c2, s_c2, r_c2, 100, True)
    assert_false(Bool(decode_inline_table(rec_c2[0], rec_c2[1], 2007)))
    # refs.failed and strings.failed at end of decode_inline_table
    var r_mr = _BitBuf()
    r_mr.put_handle_abs(10)
    r_mr.put_handle_abs(13)
    var rec_mr = _make_record(b_ba, s_ba, r_mr, 100, True)
    assert_false(Bool(decode_inline_table(rec_mr[0], rec_mr[1], 2007)))
    var rec_ms = _make_record(b_ba, _BitBuf(), r_ba, 100, True)
    assert_false(Bool(decode_inline_table(rec_ms[0], rec_ms[1], 2007)))


def _put_mleader_body(
    mut b: _BitBuf,
    mut s: _BitBuf,
    mut r: _BitBuf,
    version: Int,
    format_ver: Int = 2,
    has_text: Bool = True,
    has_block: Bool = False,
    override_flags: Int = 0,
):
    if version >= 2010:
        b.put_bs(format_ver)  # 270
    # 1 branch
    b.put_bl(1)
    b.put_bit(1)  # has_last
    b.put_bit(1)  # has_dogleg
    b.put_point(0.0, 0.0, 0.0)  # 10
    b.put_point(1.0, 0.0, 0.0)  # 11
    b.put_bl(1)  # 1 break
    b.put_point(0.0, 0.0, 0.0)
    b.put_point(1.0, 0.0, 0.0)
    b.put_bl(0)  # 90
    b.put_bd(1.0)  # 40
    # 1 line
    b.put_bl(1)
    b.put_bl(1)  # 1 point
    b.put_point(0.0, 0.0, 0.0)
    b.put_bl(0)  # 0 breaks
    b.put_bl(0)  # 91
    if version >= 2010:
        b.put_bs(0)  # 170
        b.put_cmc(1)  # 92
        r.put_handle_abs(1)  # 340
        b.put_bl(0)  # 171
        b.put_bd(0.0)  # 40
        r.put_handle_abs(1)  # 341
        b.put_bl(override_flags)  # 93
        b.put_bs(0)  # 271
    # context
    b.put_bd(1.0)  # 40
    b.put_point(0.0, 0.0, 0.0)  # 10
    b.put_bd(1.0)  # 41
    b.put_bd(1.0)  # 140
    b.put_bd(1.0)  # 145
    b.put_bs(0)  # 174
    b.put_bs(0)  # 175
    b.put_bs(0)  # 176
    b.put_bs(0)  # 177
    b.put_bit(1 if has_text else 0)  # 290
    if has_text:
        s.put_text("Hi")  # 304
        b.put_point(0.0, 0.0, 0.0)  # 11
        r.put_handle_abs(1)  # 340
        b.put_point(0.0, 0.0, 0.0)  # 12
        b.put_point(1.0, 0.0, 0.0)  # 13
        for _ in range(4):
            b.put_bd(1.0)
        b.put_bs(0)  # 170
        b.put_cmc(1)  # 90
        b.put_bs(0)  # 171
        b.put_bs(0)  # 172
        b.put_cmc(1)  # 91
        b.put_bd(0.0)  # 141
        b.put_bl(0)  # 92
        b.put_bit(0)  # 291
        b.put_bit(0)  # 292
        b.put_bs(0)  # 173
        b.put_bit(0)  # 293
        b.put_bd(0.0)  # 142
        b.put_bd(0.0)  # 143
        b.put_bit(0)  # 294
        b.put_bl(1)  # col_count
        b.put_bd(1.0)  # 144
        b.put_bit(0)  # 295
        b.put_bit(0)  # DWG-only flag
    else:
        b.put_bit(1 if has_block else 0)  # 296
        if has_block:
            r.put_handle_abs(2)  # 341
            b.put_point(0.0, 0.0, 0.0)
            b.put_point(1.0, 1.0, 1.0)
            b.put_point(0.0, 0.0, 0.0)
            b.put_bd(0.0)
            b.put_cmc(1)
            for _ in range(16):
                b.put_bd(0.0)
    b.put_point(0.0, 0.0, 0.0)  # 110
    b.put_point(1.0, 0.0, 0.0)  # 111
    b.put_point(0.0, 1.0, 0.0)  # 112
    b.put_bit(0)  # 297
    if version >= 2010:
        b.put_bs(0)  # 273
        b.put_bs(0)  # 272
    r.put_handle_abs(1)  # 340
    b.put_bl(0)  # 90
    b.put_bs(0)  # 170
    b.put_cmc(1)  # 91
    r.put_handle_abs(1)  # 341
    b.put_bl(0)  # 171
    b.put_bit(0)  # 290
    b.put_bit(0)  # 291
    b.put_bd(0.0)  # 41
    r.put_handle_abs(1)  # 342
    b.put_bd(0.0)  # 42
    b.put_bs(0)  # 172
    r.put_handle_abs(1)  # 343
    b.put_bs(0)  # 173
    b.put_bs(0)  # 95
    b.put_bs(0)  # 174
    b.put_bs(0)  # 175
    b.put_cmc(1)  # 92
    b.put_bit(0)  # 292
    r.put_handle_abs(1)  # 344
    b.put_cmc(1)  # 93
    b.put_point(0.0, 0.0, 0.0)  # 10
    b.put_bd(0.0)  # 43
    b.put_bs(0)  # 176
    b.put_bit(0)  # 293
    if version == 2007:
        b.put_bl(1)  # arrows
        b.put_bit(0)
        r.put_handle_abs(1)
    b.put_bl(1)  # labels
    r.put_handle_abs(1)
    b.put_bs(0)
    b.put_bd(0.0)
    s.put_text("L")
    b.put_bit(0)  # 294
    b.put_bs(0)  # 178
    b.put_bs(0)  # 179
    b.put_bd(0.0)  # 45
    if version >= 2010:
        b.put_bs(0)  # 271
        b.put_bs(0)  # 273
        b.put_bs(0)  # 272
    if version >= 2013:
        b.put_bit(0)  # 295


def test_mleader_full_coverage() raises:
    # 2007 (with arrows), 2010 (with override_flags=0 & text), 2013 (with override_flags=1 & block)
    for ver in [2007, 2010, 2013]:
        var b = _BitBuf()
        var s = _BitBuf()
        var r = _BitBuf()
        _put_mleader_body(
            b, s, r, ver, 2, ver != 2013, ver == 2013, 1 if ver == 2013 else 0
        )
        var rec = _make_record(b, s, r, 200, True)
        var ml = decode_mleader(rec[0], rec[1], ver)
        assert_true(Bool(ml))
        assert_true(ml.value().to_dxf().byte_length() > 0)
    # 2010 with bad format_ver=0 & >2, empty body, trailing 1-bit without strings, trailing 0-bit
    var b_bad = _BitBuf()
    b_bad.put_bs(0)
    var r_bad = _make_record(b_bad, _BitBuf(), _BitBuf(), 200, True)
    assert_false(Bool(decode_mleader(r_bad[0], r_bad[1], 2010)))
    var b_bad9 = _BitBuf()
    b_bad9.put_bs(9)
    var r_bad9 = _make_record(b_bad9, _BitBuf(), _BitBuf(), 2010, True)
    assert_false(Bool(decode_mleader(r_bad9[0], r_bad9[1], 2010)))
    var r_empty = _make_record(_BitBuf(), _BitBuf(), _BitBuf(), 200, False)
    assert_false(Bool(decode_mleader(r_empty[0], r_empty[1], 2010)))
    var b_no_s = _BitBuf()
    b_no_s.put_bit(1)
    var r_ns1 = _make_record(b_no_s, _BitBuf(), _BitBuf(), 200, False)
    assert_false(Bool(decode_mleader(r_ns1[0], r_ns1[1], 2010)))
    var b_no_s0 = _BitBuf()
    b_no_s0.put_bit(0)
    var r_ns0 = _make_record(b_no_s0, _BitBuf(), _BitBuf(), 200, False)
    assert_false(Bool(decode_mleader(r_ns0[0], r_ns0[1], 2010)))
    # 0 branches, no text, no block (covers lines 63, 153 False)
    var b_z = _BitBuf()
    var r_z = _BitBuf()
    b_z.put_bs(2)  # format_ver
    b_z.put_bl(0)  # 0 branches
    b_z.put_bd(1.0)
    b_z.put_point(0.0, 0.0, 0.0)
    for _ in range(3):
        b_z.put_bd(1.0)
    for _ in range(4):
        b_z.put_bs(0)
    b_z.put_bit(0)  # has_text = 0
    b_z.put_bit(0)  # has_block = 0
    b_z.put_point(0.0, 0.0, 0.0)
    b_z.put_point(1.0, 0.0, 0.0)
    b_z.put_point(0.0, 1.0, 0.0)
    b_z.put_bit(0)
    b_z.put_bs(0)
    b_z.put_bs(0)
    r_z.put_handle_abs(1)
    b_z.put_bl(0)
    b_z.put_bs(0)
    b_z.put_cmc(1)
    r_z.put_handle_abs(1)
    b_z.put_bl(0)
    b_z.put_bit(0)
    b_z.put_bit(0)
    b_z.put_bd(0.0)
    r_z.put_handle_abs(1)
    b_z.put_bd(0.0)
    b_z.put_bs(0)
    r_z.put_handle_abs(1)
    b_z.put_bs(0)
    b_z.put_bs(0)
    b_z.put_bs(0)
    b_z.put_bs(0)
    b_z.put_cmc(1)
    b_z.put_bit(0)
    r_z.put_handle_abs(1)
    b_z.put_cmc(1)
    b_z.put_point(0.0, 0.0, 0.0)
    b_z.put_bd(0.0)
    b_z.put_bs(0)
    b_z.put_bit(0)
    b_z.put_bl(0)  # 0 labels
    b_z.put_bit(0)
    b_z.put_bs(0)
    b_z.put_bs(0)
    b_z.put_bd(0.0)
    b_z.put_bs(0)
    b_z.put_bs(0)
    b_z.put_bs(0)
    var rec_z = _make_record(b_z, _BitBuf(), r_z, 200, True)
    assert_true(Bool(decode_mleader(rec_z[0], rec_z[1], 2010)))
    # Missing refs / strings on decode_mleader -> hits line 280/287
    var bm_ok = _BitBuf()
    var sm_ok = _BitBuf()
    var rm_ok = _BitBuf()
    _put_mleader_body(bm_ok, sm_ok, rm_ok, 2010, 2, True, False, 0)
    var rec_mr = _make_record(bm_ok, sm_ok, _BitBuf(), 200, True)
    assert_false(Bool(decode_mleader(rec_mr[0], rec_mr[1], 2010)))
    var rec_ms = _make_record(bm_ok, _BitBuf(), rm_ok, 200, True)
    assert_false(Bool(decode_mleader(rec_ms[0], rec_ms[1], 2010)))
    # Truncated branch with has_last=0, has_dogleg=0, 0 lines, and truncated loops
    var b_fl = _BitBuf()
    b_fl.put_bs(2)
    b_fl.put_bl(2)  # 2 branches
    b_fl.put_bit(0)  # has_last = 0
    b_fl.put_bit(0)  # has_dogleg = 0
    b_fl.put_bl(2)  # 2 breaks
    b_fl.put_bits(3, 2)  # fails break 0 -> triggers break 1 return
    for _ in range(30):
        b_fl.put_bit(0)
    var rec_fl = _make_record(b_fl, _BitBuf(), _BitBuf(), 200, True)
    assert_false(Bool(decode_mleader(rec_fl[0], rec_fl[1], 2010)))
    # Branch with 0 lines
    var b_0l = _BitBuf()
    b_0l.put_bs(2)
    b_0l.put_bl(2)  # 2 branches
    b_0l.put_bit(0)
    b_0l.put_bit(0)
    b_0l.put_bl(0)
    b_0l.put_bl(0)
    b_0l.put_bd(1.0)
    b_0l.put_bl(0)  # 0 lines
    b_0l.put_bs(0)
    # 2nd branch fails immediately
    b_0l.put_bits(0, 0)
    var rec_0l = _make_record(b_0l, _BitBuf(), _BitBuf(), 2010, True)
    assert_false(Bool(decode_mleader(rec_0l[0], rec_0l[1], 2010)))
    # 2 lines, 2 points (fails point 0 -> triggers line 84 & line 79)
    var b_2p = _BitBuf()
    b_2p.put_bs(2)
    b_2p.put_bl(1)
    b_2p.put_bit(0)
    b_2p.put_bit(0)
    b_2p.put_bl(0)
    b_2p.put_bl(0)
    b_2p.put_bd(1.0)
    b_2p.put_bl(2)  # 2 lines
    b_2p.put_bl(0)  # line 0: 0 points (covers line 83 False)
    b_2p.put_bl(0)  # 0 breaks
    b_2p.put_bits(3, 2)  # fails 91 -> line 1 hits line 80!
    for _ in range(60):
        b_2p.put_bit(0)
    var rec_2p = _make_record(b_2p, _BitBuf(), _BitBuf(), 200, True)
    assert_false(Bool(decode_mleader(rec_2p[0], rec_2p[1], 2010)))
    # 2 points where point 0 fails BD -> point 1 hits line 85!
    var b_2pt = _BitBuf()
    b_2pt.put_bs(2)
    b_2pt.put_bl(1)
    b_2pt.put_bit(0)
    b_2pt.put_bit(0)
    b_2pt.put_bl(0)
    b_2pt.put_bl(0)
    b_2pt.put_bd(1.0)
    b_2pt.put_bl(1)
    b_2pt.put_bl(2)  # 2 points
    b_2pt.put_bits(3, 2)  # invalid BD -> sets d.body.failed
    for _ in range(20):
        b_2pt.put_bit(0)
    var rec_2pt = _make_record(b_2pt, _BitBuf(), _BitBuf(), 200, True)
    assert_false(Bool(decode_mleader(rec_2pt[0], rec_2pt[1], 2010)))
    # 2007 with arrows=0 (labels=2 failing label 0 -> line 249) and arrows=2
    for arrow_n in [0, 2]:
        var ba = _BitBuf()
        var sa = _BitBuf()
        var ra = _BitBuf()
        ba.put_bl(0)  # 0 branches
        ba.put_bd(1.0)
        ba.put_point(0.0, 0.0, 0.0)
        for _ in range(3):
            ba.put_bd(1.0)
        for _ in range(4):
            ba.put_bs(0)
        ba.put_bit(0)
        ba.put_bit(0)
        ba.put_point(0.0, 0.0, 0.0)
        ba.put_point(1.0, 0.0, 0.0)
        ba.put_point(0.0, 1.0, 0.0)
        ba.put_bit(0)
        ra.put_handle_abs(1)
        ba.put_bl(0)
        ba.put_bs(0)
        ba.put_cmc(1)
        ra.put_handle_abs(1)
        ba.put_bl(0)
        ba.put_bit(0)
        ba.put_bit(0)
        ba.put_bd(0.0)
        ra.put_handle_abs(1)
        ba.put_bd(0.0)
        ba.put_bs(0)
        ra.put_handle_abs(1)
        ba.put_bs(0)
        ba.put_bs(0)
        ba.put_bs(0)
        ba.put_bs(0)
        ba.put_cmc(1)
        ba.put_bit(0)
        ra.put_handle_abs(1)
        ba.put_cmc(1)
        ba.put_point(0.0, 0.0, 0.0)
        ba.put_bd(0.0)
        ba.put_bs(0)
        ba.put_bit(0)
        ba.put_bl(arrow_n)
        if arrow_n == 0:
            ba.put_bl(2)  # 2 labels, enough bits for read_count(4)
            ba.put_bs(0)  # 177
            ba.put_bits(3, 2)  # fails 44 -> label 1 hits line 249!
            for _ in range(16):
                ba.put_bit(0)
        var reca = _make_record(ba, sa, ra, 200, True)
        assert_false(Bool(decode_mleader(reca[0], reca[1], 2007)))
    # Truncated col_count loop (2 cols, invalid bd)
    var b_cc = _BitBuf()
    var s_cc = _BitBuf()
    var r_cc = _BitBuf()
    b_cc.put_bs(2)
    b_cc.put_bl(0)  # 0 branches
    b_cc.put_bd(1.0)
    b_cc.put_point(0.0, 0.0, 0.0)
    for _ in range(3):
        b_cc.put_bd(1.0)
    for _ in range(4):
        b_cc.put_bs(0)
    b_cc.put_bit(1)  # has_text
    s_cc.put_text("H")
    b_cc.put_point(0.0, 0.0, 0.0)
    r_cc.put_handle_abs(1)
    b_cc.put_point(0.0, 0.0, 0.0)
    b_cc.put_point(1.0, 0.0, 0.0)
    for _ in range(4):
        b_cc.put_bd(1.0)
    b_cc.put_bs(0)
    b_cc.put_cmc(1)
    b_cc.put_bs(0)
    b_cc.put_bs(0)
    b_cc.put_cmc(1)
    b_cc.put_bd(0.0)
    b_cc.put_bl(0)
    b_cc.put_bit(0)
    b_cc.put_bit(0)
    b_cc.put_bs(0)
    b_cc.put_bit(0)
    b_cc.put_bd(0.0)
    b_cc.put_bd(0.0)
    b_cc.put_bit(0)
    b_cc.put_bl(2)  # 2 cols
    b_cc.put_bits(3, 2)  # fails col 0 -> triggers col 1 return
    for _ in range(20):
        b_cc.put_bit(0)
    var rec_cc = _make_record(b_cc, s_cc, r_cc, 200, True)
    assert_false(Bool(decode_mleader(rec_cc[0], rec_cc[1], 2010)))

    # decode_mleader_style for 2007, 2010 (format_ver=1), 2013 (format_ver=2), invalid format_ver, missing strings
    for ver in [2007, 2010, 2013]:
        var b = _BitBuf()
        var s = _BitBuf()
        var r = _BitBuf()
        var fv = 1 if ver == 2010 else 2
        if ver >= 2010:
            b.put_bs(fv)  # 179
        b.put_bs(0)  # 170
        b.put_bs(0)  # 171
        b.put_bs(0)  # 172
        b.put_bl(0)  # 90
        b.put_bd(0.0)  # 40
        b.put_bd(0.0)  # 41
        b.put_bs(0)  # 173
        b.put_cmc(1)  # 91
        r.put_handle_abs(1)  # 340
        b.put_bl(0)  # 92
        b.put_bit(0)  # 290
        b.put_bd(0.0)  # 42
        b.put_bit(0)  # 291
        b.put_bd(0.0)  # 43
        s.put_text("MS")  # 3
        r.put_handle_abs(1)  # 341
        b.put_bd(0.0)  # 44
        s.put_text("T")  # 300
        r.put_handle_abs(1)  # 342
        b.put_bs(0)  # 174
        b.put_bs(0)  # 178
        if fv >= 2:
            b.put_bs(0)  # 175
        b.put_bs(0)  # 176
        b.put_cmc(1)  # 93
        b.put_bd(0.0)  # 45
        b.put_bit(0)  # 292
        if fv >= 2:
            b.put_bit(0)  # 297
        b.put_bd(0.0)  # 46
        r.put_handle_abs(1)  # 343
        b.put_cmc(1)  # 94
        b.put_bd(0.0)  # 47
        b.put_bd(0.0)  # 49
        b.put_bd(0.0)  # 140
        b.put_bit(0)  # 293
        b.put_bd(0.0)  # 141
        b.put_bit(0)  # 294
        b.put_bs(0)  # 177
        b.put_bd(0.0)  # 142
        b.put_bit(0)  # 296
        b.put_bit(0)  # 295
        b.put_bd(0.0)  # 143
        if ver >= 2010:
            b.put_bs(0)
            b.put_bs(0)
            b.put_bs(0)
        if ver >= 2013:
            b.put_bit(0)
        var rec = _make_record(b, s, r, 210, True)
        assert_true(Bool(decode_mleader_style(rec[0], rec[1], ver)))
    var rs_ns = _make_record(_BitBuf(), _BitBuf(), _BitBuf(), 210, False)
    assert_false(Bool(decode_mleader_style(rs_ns[0], rs_ns[1], 2013)))
    var bs_bad = _BitBuf()
    bs_bad.put_bs(9)
    var rs_bad = _make_record(bs_bad, _BitBuf(), _BitBuf(), 210, True)
    assert_false(Bool(decode_mleader_style(rs_bad[0], rs_bad[1], 2013)))
    var bs_bad0 = _BitBuf()
    bs_bad0.put_bs(0)
    var rs_bad0 = _make_record(bs_bad0, _BitBuf(), _BitBuf(), 210, True)
    assert_false(Bool(decode_mleader_style(rs_bad0[0], rs_bad0[1], 2013)))
    # Truncated style (body.failed and refs.failed at line 362)
    var bs_t = _BitBuf()
    bs_t.put_bs(2)
    var rs_t = _make_record(bs_t, _BitBuf(), _BitBuf(), 210, True)
    assert_false(Bool(decode_mleader_style(rs_t[0], rs_t[1], 2013)))
    var bs_r = _BitBuf()
    var ss_r = _BitBuf()
    var rr_r = _BitBuf()
    bs_r.put_bs(2)
    bs_r.put_bs(0)
    bs_r.put_bs(0)
    bs_r.put_bs(0)
    bs_r.put_bl(0)
    bs_r.put_bd(0.0)
    bs_r.put_bd(0.0)
    bs_r.put_bs(0)
    bs_r.put_cmc(1)
    bs_r.put_bl(0)
    bs_r.put_bit(0)
    bs_r.put_bd(0.0)
    bs_r.put_bit(0)
    bs_r.put_bd(0.0)
    ss_r.put_text("MS")
    bs_r.put_bd(0.0)
    ss_r.put_text("T")
    bs_r.put_bs(0)
    bs_r.put_bs(0)
    bs_r.put_bs(0)
    bs_r.put_bs(0)
    bs_r.put_cmc(1)
    bs_r.put_bd(0.0)
    bs_r.put_bit(0)
    bs_r.put_bit(0)
    bs_r.put_bd(0.0)
    bs_r.put_cmc(1)
    bs_r.put_bd(0.0)
    bs_r.put_bd(0.0)
    bs_r.put_bd(0.0)
    bs_r.put_bit(0)
    bs_r.put_bd(0.0)
    bs_r.put_bit(0)
    bs_r.put_bs(0)
    bs_r.put_bd(0.0)
    bs_r.put_bit(0)
    bs_r.put_bit(0)
    bs_r.put_bd(0.0)
    bs_r.put_bs(0)
    bs_r.put_bs(0)
    bs_r.put_bs(0)
    bs_r.put_bit(0)
    var rs_r = _make_record(bs_r, ss_r, rr_r, 210, True)
    assert_false(Bool(decode_mleader_style(rs_r[0], rs_r[1], 2013)))


def _put_raw_f64(mut b: _BitBuf, val: Float64):
    var raw = bitcast[DType.uint64](val)
    for k in range(8):
        b.put_byte(Int((raw >> UInt64(k * 8)) & UInt64(0xFF)))


def _put_xy_raw(mut b: _BitBuf, x: Float64, y: Float64):
    _put_raw_f64(b, x)
    _put_raw_f64(b, y)


def _put_hatch_body(
    mut b: _BitBuf,
    mut s: _BitBuf,
    mut r: _BitBuf,
    version: Int,
    solid: Bool,
    grad_flag: Int,
    grad_stop_flags: Int = 3,
    path_kind: Int = 0,
):
    # gradient
    b.put_bl(grad_flag)
    b.put_bl(0)
    b.put_bd(0.0)
    b.put_bd(0.0)
    b.put_bl(0)
    b.put_bd(0.0)
    if grad_flag != 0:
        b.put_bl(2)  # 2 stops
        for i in range(2):
            b.put_bd(Float64(i))
            b.put_bs(1 + i)
            b.put_bl(0xFF0000)
            b.put_byte(grad_stop_flags)
            if (grad_stop_flags & 1) != 0:
                s.put_text("N")
            if (grad_stop_flags & 2) != 0:
                s.put_text("B")
    else:
        b.put_bl(0)
    s.put_text("LINEAR")  # gradient_name
    b.put_bd(0.0)  # elevation
    b.put_point(0.0, 0.0, 1.0)  # normal
    s.put_text("SOLID" if solid else "ANSI31")
    b.put_bit(1 if solid else 0)
    b.put_bit(1)  # associative
    if path_kind == 1:
        b.put_bl(1)  # 1 polyline path with bulges + derived
        b.put_bl(HATCH_PATH_POLYLINE | HATCH_PATH_DERIVED)
        b.put_bit(1)  # has_bulges
        b.put_bit(1)  # closed
        b.put_bl(2)
        _put_xy_raw(b, 0.0, 0.0)
        b.put_bd(0.0)
        _put_xy_raw(b, 1.0, 0.0)
        b.put_bd(0.5)
        b.put_bl(1)
        r.put_handle_abs(5)
    elif path_kind == 2:
        b.put_bl(1)  # 1 polyline path without bulges
        b.put_bl(HATCH_PATH_POLYLINE)
        b.put_bit(0)
        b.put_bit(0)
        b.put_bl(1)
        _put_xy_raw(b, 0.0, 0.0)
        b.put_bl(0)
    else:
        # 1 edge path with line, arc, ellipse, rational+periodic spline (with fits in >=2010)
        b.put_bl(1)
        b.put_bl(HATCH_PATH_DERIVED)
        b.put_bl(4)
        # line
        b.put_byte(HATCH_EDGE_LINE)
        _put_xy_raw(b, 0.0, 0.0)
        _put_xy_raw(b, 1.0, 0.0)
        # arc
        b.put_byte(HATCH_EDGE_ARC)
        _put_xy_raw(b, 0.0, 0.0)
        b.put_bd(1.0)
        b.put_bd(0.0)
        b.put_bd(1.0)
        b.put_bit(1)
        # ellipse
        b.put_byte(HATCH_EDGE_ELLIPSE)
        _put_xy_raw(b, 0.0, 0.0)
        _put_xy_raw(b, 1.0, 0.0)
        b.put_bd(0.5)
        b.put_bd(0.0)
        b.put_bd(1.5)
        b.put_bit(0)
        # spline (rational, periodic)
        b.put_byte(HATCH_EDGE_SPLINE)
        b.put_bl(3)
        b.put_bit(1)  # rational
        b.put_bit(1)  # periodic
        b.put_bl(2)  # knots
        b.put_bl(1)  # ctrls
        b.put_bd(0.0)
        b.put_bd(1.0)
        _put_xy_raw(b, 0.0, 0.0)
        b.put_bd(1.0)  # weight
        if version >= 2010:
            b.put_bl(1)  # fit_count
            _put_xy_raw(b, 0.5, 0.5)
            _put_xy_raw(b, 1.0, 0.0)
            _put_xy_raw(b, 0.0, 1.0)
        b.put_bl(0)  # source_count
    b.put_bs(0)  # style
    b.put_bs(1)  # pattern_type
    if not solid:
        b.put_bd(0.0)
        b.put_bd(1.0)
        b.put_bit(1)  # doubled
        b.put_bs(1)  # 1 pattern line
        b.put_bd(0.0)
        b.put_bd(0.0)
        b.put_bd(0.0)
        b.put_bd(0.0)
        b.put_bd(1.0)
        b.put_bs(1)  # 1 dash
        b.put_bd(0.5)
    b.put_bd(0.1)  # pixel_size (when derived)
    b.put_bl(1)  # 1 seed
    _put_xy_raw(b, 0.0, 0.0)


def test_hatch_assoc_full_coverage() raises:
    var app_names = Dict[Int, String]()
    app_names[1] = "GradientColor1ACI"
    app_names[2] = "GradientColor2ACI"

    # Full gradient + edge path (line/arc/ellipse/spline w/ fits) + non-solid pattern + seeds (2010)
    var b = _BitBuf()
    var s = _BitBuf()
    var r = _BitBuf()
    # prefix: two valid ACI hints (app 1 -> aci 5, app 2 -> aci 6) + terminator 0
    var pfx = _BitBuf()
    pfx.put_bs(3)
    pfx.put_handle_abs(1)
    pfx.put_byte(70)
    pfx.put_le16(5)
    pfx.put_bs(3)
    pfx.put_handle_abs(2)
    pfx.put_byte(70)
    pfx.put_le16(6)
    pfx.put_bs(1)  # non-hint chunk (size != 3)
    pfx.put_handle_abs(1)
    pfx.put_byte(0)
    pfx.put_bs(0)  # terminator
    b.append_buf(pfx)
    _put_hatch_body(b, s, r, 2010, False, 1, 3, 0)
    var rec = _make_record(b, s, r, 300, True)
    var p_start = rec[1].body
    var h = decode_hatch_payload(rec[0], rec[1], 2010, p_start)
    assert_true(Bool(h))
    var dxf0 = String()
    write_hatch_dxf(dxf0, h.value(), app_names)
    assert_true(dxf0.byte_length() > 0)
    var b_nopfx = _BitBuf()
    var s_np = _BitBuf()
    var r_np = _BitBuf()
    _put_hatch_body(b_nopfx, s_np, r_np, 2010, False, 1, 3, 0)
    var rec_np = _make_record(b_nopfx, s_np, r_np, 300, True)
    var pfx_rec = _make_record(pfx, _BitBuf(), _BitBuf(), 300, False)
    var h_ok = decode_hatch_payload(rec_np[0], rec_np[1], 2010, pfx_rec[1].body)
    # Now pass valid gradient hints from matching buffer by putting prefix BEFORE body
    var full_b = _BitBuf()
    full_b.append_buf(pfx)
    full_b.append_buf(b_nopfx)
    var rec_full = _make_record(full_b, s_np, r_np, 300, True)
    var pfx_cur = BitCursor(0, 0, len(pfx.bits), False)
    rec_full[1].body.pos = len(pfx.bits)
    var h_grad = decode_hatch_payload(rec_full[0], rec_full[1], 2010, pfx_cur)
    assert_true(Bool(h_grad))
    var dxf = String()
    write_hatch_dxf(dxf, h_grad.value(), app_names)
    assert_true(dxf.byte_length() > 0)

    # Polyline paths (with bulges & without bulges), solid=True, grad=0, version=2007
    var b1 = _BitBuf()
    var s1 = _BitBuf()
    var r1 = _BitBuf()
    _put_hatch_body(b1, s1, r1, 2007, True, 0, 0, 1)
    var rec1 = _make_record(b1, s1, r1, 300, True)
    var p1 = rec1[1].body
    var h1 = decode_hatch_payload(rec1[0], rec1[1], 2007, p1)
    assert_true(Bool(h1))
    var dxf1 = String()
    write_hatch_dxf(dxf1, h1.value(), app_names)
    assert_true(dxf1.byte_length() > 0)

    var b2 = _BitBuf()
    var s2 = _BitBuf()
    var r2 = _BitBuf()
    _put_hatch_body(b2, s2, r2, 2007, True, 0, 0, 2)
    var rec2 = _make_record(b2, s2, r2, 300, True)
    var p2 = rec2[1].body
    var h2 = decode_hatch_payload(rec2[0], rec2[1], 2007, p2)
    assert_false(Bool(h2))  # non-derived had extra pixel_size bd in helper

    # Failure cases: missing strings, bad gradient flag bits, bad edge kind, truncated bodies
    var rec_ns = _make_record(b1, s1, r1, 300, False)
    var p_ns = rec_ns[1].body
    assert_false(Bool(decode_hatch_payload(rec_ns[0], rec_ns[1], 2007, p_ns)))
    var b_gf = _BitBuf()
    var s_gf = _BitBuf()
    var r_gf = _BitBuf()
    _put_hatch_body(b_gf, s_gf, r_gf, 2010, True, 1, 0x04, 1)
    var rec_gf = _make_record(b_gf, s_gf, r_gf, 300, True)
    var p_gf = rec_gf[1].body
    assert_false(Bool(decode_hatch_payload(rec_gf[0], rec_gf[1], 2010, p_gf)))
    var b_gs = _BitBuf()
    var s_gs = _BitBuf()
    var r_gs = _BitBuf()
    _put_hatch_body(b_gs, s_gs, r_gs, 2010, True, 1, 1, 1)
    var rec_gs = _make_record(b_gs, _BitBuf(), r_gs, 300, True)
    var p_gs = rec_gs[1].body
    assert_false(Bool(decode_hatch_payload(rec_gs[0], rec_gs[1], 2010, p_gs)))
    var b_gs2 = _BitBuf()
    var s_gs2 = _BitBuf()
    var r_gs2 = _BitBuf()
    _put_hatch_body(b_gs2, s_gs2, r_gs2, 2010, True, 1, 2, 1)
    var rec_gs2 = _make_record(b_gs2, _BitBuf(), r_gs2, 300, True)
    var p_gs2 = rec_gs2[1].body
    assert_false(
        Bool(decode_hatch_payload(rec_gs2[0], rec_gs2[1], 2010, p_gs2))
    )
    # Bad gradient hint prefix (size > remaining)
    var bad_pfx = _BitBuf()
    bad_pfx.put_bs(99)
    bad_pfx.put_handle_abs(1)
    var full_bp = _BitBuf()
    full_bp.append_buf(bad_pfx)
    full_bp.append_buf(b_nopfx)
    var rec_bp = _make_record(full_bp, s_np, r_np, 300, True)
    rec_bp[1].body.pos = len(bad_pfx.bits)
    assert_false(
        Bool(
            decode_hatch_payload(
                rec_bp[0],
                rec_bp[1],
                2010,
                BitCursor(0, 0, len(bad_pfx.bits), False),
            )
        )
    )
    _ = h_ok

    # Non-rational, non-periodic spline with fit_count=0 (2010), flags=0 grad stop, hint idx=257
    var pfx2 = _BitBuf()
    pfx2.put_bs(3)
    pfx2.put_handle_abs(1)
    pfx2.put_byte(70)
    pfx2.put_le16(257)  # idx > 256
    pfx2.put_bs(0)
    var b_nr = _BitBuf()
    var s_nr = _BitBuf()
    var r_nr = _BitBuf()
    b_nr.append_buf(pfx2)
    b_nr.put_bl(1)
    b_nr.put_bl(0)
    b_nr.put_bd(0.0)
    b_nr.put_bd(0.0)
    b_nr.put_bl(0)
    b_nr.put_bd(0.0)
    b_nr.put_bl(1)  # 1 stop, flags=0
    b_nr.put_bd(0.0)
    b_nr.put_bs(1)
    b_nr.put_bl(0)
    b_nr.put_byte(0)
    s_nr.put_text("LINEAR")
    b_nr.put_bd(0.0)
    b_nr.put_point(0.0, 0.0, 1.0)
    s_nr.put_text("SOLID")
    b_nr.put_bit(1)
    b_nr.put_bit(0)
    b_nr.put_bl(1)
    b_nr.put_bl(0)  # edge path, non-derived
    b_nr.put_bl(1)
    b_nr.put_byte(HATCH_EDGE_SPLINE)
    b_nr.put_bl(3)
    b_nr.put_bit(0)  # non-rational
    b_nr.put_bit(0)  # non-periodic
    b_nr.put_bl(0)  # 0 knots
    b_nr.put_bl(1)  # 1 ctrl
    _put_xy_raw(b_nr, 0.0, 0.0)
    b_nr.put_bl(0)  # 0 fits
    b_nr.put_bl(0)  # 0 sources
    b_nr.put_bs(0)
    b_nr.put_bs(1)
    b_nr.put_bl(0)  # 0 seeds
    var rec_nr = _make_record(b_nr, s_nr, r_nr, 300, True)
    var pfx2_cur = BitCursor(0, 0, len(pfx2.bits), False)
    rec_nr[1].body.pos = len(pfx2.bits)
    var h_nr = decode_hatch_payload(rec_nr[0], rec_nr[1], 2010, pfx2_cur)
    assert_true(Bool(h_nr))
    var dxf_nr = String()
    write_hatch_dxf(dxf_nr, h_nr.value(), app_names)
    assert_true(dxf_nr.byte_length() > 0)

    # Extra unused string (420), path_count=99 (425), bad edge kind (329/429), line_count=99 (441), dash_count=99 (451), seed_count=99 (467)
    var s_extra = s_nr.copy()
    s_extra.put_text("EXTRA")
    var rec_es = _make_record(b_nr, s_extra, r_nr, 300, True)
    var pes = BitCursor(0, 0, len(pfx2.bits), False)
    rec_es[1].body.pos = len(pfx2.bits)
    assert_false(Bool(decode_hatch_payload(rec_es[0], rec_es[1], 2010, pes)))

    var _empty_s = _BitBuf()
    _empty_s.put_text("L")
    _empty_s.put_text("S")
    var _empty_r = _BitBuf()
    # helper macro via small inline builder: 0 grad stops, elev, normal, solid=0/1, assoc=0
    var h_hdr = _BitBuf()
    h_hdr.put_bl(0)
    h_hdr.put_bl(0)
    h_hdr.put_bd(0.0)
    h_hdr.put_bd(0.0)
    h_hdr.put_bl(0)
    h_hdr.put_bd(0.0)
    h_hdr.put_bl(0)
    h_hdr.put_bd(0.0)
    h_hdr.put_point(0.0, 0.0, 1.0)
    # 1) bad color_count (354)
    var bc = _BitBuf()
    bc.put_bl(0)
    bc.put_bl(0)
    bc.put_bd(0.0)
    bc.put_bd(0.0)
    bc.put_bl(0)
    bc.put_bd(0.0)
    bc.put_bl(999)
    var rec_bc = _make_record(bc, _empty_s, _empty_r, 300, True)
    var pbc = rec_bc[1].body
    assert_false(Bool(decode_hatch_payload(rec_bc[0], rec_bc[1], 2010, pbc)))
    # 2) path_count=999 (425)
    var bpc = _BitBuf()
    bpc.append_buf(h_hdr)
    bpc.put_bit(1)
    bpc.put_bit(0)
    bpc.put_bl(999)
    var rec_bpc = _make_record(bpc, _empty_s, _empty_r, 300, True)
    var pbpc = rec_bpc[1].body
    assert_false(Bool(decode_hatch_payload(rec_bpc[0], rec_bpc[1], 2010, pbpc)))
    # 3) polyline path count=999 (294)
    var bpp = _BitBuf()
    bpp.append_buf(h_hdr)
    bpp.put_bit(1)
    bpp.put_bit(0)
    bpp.put_bl(1)
    bpp.put_bl(HATCH_PATH_POLYLINE)
    bpp.put_bit(0)
    bpp.put_bit(0)
    bpp.put_bl(999)
    var rec_bpp = _make_record(bpp, _empty_s, _empty_r, 300, True)
    var pbpp = rec_bpp[1].body
    assert_false(Bool(decode_hatch_payload(rec_bpp[0], rec_bpp[1], 2010, pbpp)))
    # 4) edge path count=999 (303)
    var bep = _BitBuf()
    bep.append_buf(h_hdr)
    bep.put_bit(1)
    bep.put_bit(0)
    bep.put_bl(1)
    bep.put_bl(0)
    bep.put_bl(999)
    var rec_bep = _make_record(bep, _empty_s, _empty_r, 300, True)
    var pbep = rec_bep[1].body
    assert_false(Bool(decode_hatch_payload(rec_bep[0], rec_bep[1], 2010, pbep)))
    # 5) unknown edge kind=9 (329)
    var bek = _BitBuf()
    bek.append_buf(h_hdr)
    bek.put_bit(1)
    bek.put_bit(0)
    bek.put_bl(1)
    bek.put_bl(0)
    bek.put_bl(1)
    bek.put_byte(9)
    var rec_bek = _make_record(bek, _empty_s, _empty_r, 300, True)
    var pbek = rec_bek[1].body
    assert_false(Bool(decode_hatch_payload(rec_bek[0], rec_bek[1], 2010, pbek)))
    # 6) spline bad knot_count (260, 327)
    var bsk = _BitBuf()
    bsk.append_buf(h_hdr)
    bsk.put_bit(1)
    bsk.put_bit(0)
    bsk.put_bl(1)
    bsk.put_bl(0)
    bsk.put_bl(1)
    bsk.put_byte(HATCH_EDGE_SPLINE)
    bsk.put_bl(3)
    bsk.put_bit(0)
    bsk.put_bit(0)
    bsk.put_bl(999)
    bsk.put_bl(0)
    var rec_bsk = _make_record(bsk, _empty_s, _empty_r, 300, True)
    var pbsk = rec_bsk[1].body
    assert_false(Bool(decode_hatch_payload(rec_bsk[0], rec_bsk[1], 2010, pbsk)))
    # 7) spline bad fit_count (272)
    var bsf = _BitBuf()
    bsf.append_buf(h_hdr)
    bsf.put_bit(1)
    bsf.put_bit(0)
    bsf.put_bl(1)
    bsf.put_bl(0)
    bsf.put_bl(1)
    bsf.put_byte(HATCH_EDGE_SPLINE)
    bsf.put_bl(3)
    bsf.put_bit(0)
    bsf.put_bit(0)
    bsf.put_bl(0)
    bsf.put_bl(0)
    bsf.put_bl(999)
    var rec_bsf = _make_record(bsf, _empty_s, _empty_r, 300, True)
    var pbsf = rec_bsf[1].body
    assert_false(Bool(decode_hatch_payload(rec_bsf[0], rec_bsf[1], 2010, pbsf)))
    # 8) bad source_count (334)
    var bsc = _BitBuf()
    bsc.append_buf(h_hdr)
    bsc.put_bit(1)
    bsc.put_bit(0)
    bsc.put_bl(1)
    bsc.put_bl(0)
    bsc.put_bl(0)
    bsc.put_bl(999)
    var rec_bsc = _make_record(bsc, _empty_s, _empty_r, 300, True)
    var pbsc = rec_bsc[1].body
    assert_false(Bool(decode_hatch_payload(rec_bsc[0], rec_bsc[1], 2010, pbsc)))
    # 9) bad line_count (441)
    var blc = _BitBuf()
    blc.append_buf(h_hdr)
    blc.put_bit(0)  # not solid
    blc.put_bit(0)
    blc.put_bl(0)
    blc.put_bs(0)
    blc.put_bs(1)
    blc.put_bd(0.0)
    blc.put_bd(1.0)
    blc.put_bit(0)
    blc.put_bs(999)
    var rec_blc = _make_record(blc, _empty_s, _empty_r, 300, True)
    var pblc = rec_blc[1].body
    assert_false(Bool(decode_hatch_payload(rec_blc[0], rec_blc[1], 2010, pblc)))
    # 10) bad dash_count (451)
    var bdc = _BitBuf()
    bdc.append_buf(h_hdr)
    bdc.put_bit(0)
    bdc.put_bit(0)
    bdc.put_bl(0)
    bdc.put_bs(0)
    bdc.put_bs(1)
    bdc.put_bd(0.0)
    bdc.put_bd(1.0)
    bdc.put_bit(0)
    bdc.put_bs(1)
    bdc.put_bd(0.0)
    bdc.put_bd(0.0)
    bdc.put_bd(0.0)
    bdc.put_bd(0.0)
    bdc.put_bd(1.0)
    bdc.put_bs(999)
    var rec_bdc = _make_record(bdc, _empty_s, _empty_r, 300, True)
    var pbdc = rec_bdc[1].body
    assert_false(Bool(decode_hatch_payload(rec_bdc[0], rec_bdc[1], 2010, pbdc)))
    # 11) bad seed_count (467)
    var bsdc = _BitBuf()
    bsdc.append_buf(h_hdr)
    bsdc.put_bit(1)
    bsdc.put_bit(0)
    bsdc.put_bl(0)
    bsdc.put_bs(0)
    bsdc.put_bs(1)
    bsdc.put_bl(999)
    var rec_bsdc = _make_record(bsdc, _empty_s, _empty_r, 300, True)
    var pbsdc = rec_bsdc[1].body
    assert_false(
        Bool(decode_hatch_payload(rec_bsdc[0], rec_bsdc[1], 2010, pbsdc))
    )
    # 12) write_hatch_dxf with empty lists & 2007 spline & non-solid 0 dashes
    var hp_empty = HatchPayload()
    hp_empty.solid = False
    var hp_p = HatchPath()
    hp_p.flags = HATCH_PATH_POLYLINE
    hp_p.vertices.append(HatchPoint2(0.0, 0.0, 0.0))
    hp_empty.paths.append(hp_p^)
    var dxf_empty = String()
    write_hatch_dxf(dxf_empty, hp_empty, app_names)
    assert_true(dxf_empty.byte_length() > 0)

    # Close every remaining line/branch/MC-DC pair in hatch_assoc:
    # 1) write_hatch_dxf with empty paths, non-solid 0 pattern_lines, gradient with 3 stops & no hints
    var hp_z = HatchPayload()
    hp_z.solid = False
    hp_z.gradient_flag = 1
    var hp_ep_empty = HatchPath()  # 0 edges (538 false)
    hp_z.paths.append(hp_ep_empty^)
    hp_z.pattern_lines.append(HatchPatternLine())  # 0 dashes (559 false)
    var dxf_z = String()
    write_hatch_dxf(dxf_z, hp_z, app_names)
    assert_true(dxf_z.byte_length() > 0)
    var dxf_nop = String()
    write_hatch_dxf(dxf_nop, HatchPayload(), app_names)  # 0 paths (525 false)
    assert_true(dxf_nop.byte_length() > 0)
    # 2) write_hatch_dxf with 3 gradient stops (i >= 2 branch on 577) & non-matching hint (584 false) & empty spline controls (487 false)
    var hp_g3 = HatchPayload()
    hp_g3.gradient_flag = 1
    var hp_ep = HatchPath()
    var hp_sp = HatchEdge()
    hp_sp.kind = HATCH_EDGE_SPLINE
    hp_ep.edges.append(hp_sp^)
    hp_g3.paths.append(hp_ep^)
    var b_g3 = _BitBuf()
    var s_g3 = _BitBuf()
    var r_g3 = _BitBuf()
    var pfx_nomatch = _BitBuf()
    pfx_nomatch.put_bs(3)
    pfx_nomatch.put_handle_abs(1)
    pfx_nomatch.put_byte(70)
    pfx_nomatch.put_le16(5)
    pfx_nomatch.put_bs(0)
    b_g3.append_buf(pfx_nomatch)
    b_g3.put_bl(1)
    b_g3.put_bl(0)
    b_g3.put_bd(0.0)
    b_g3.put_bd(0.0)
    b_g3.put_bl(0)
    b_g3.put_bd(0.0)
    b_g3.put_bl(3)  # 3 gradient stops
    for _ in range(3):
        b_g3.put_bd(0.0)
        b_g3.put_bs(1)
        b_g3.put_bl(0)
        b_g3.put_byte(0)
    s_g3.put_text("LIN")
    b_g3.put_bd(0.0)
    b_g3.put_point(0.0, 0.0, 1.0)
    s_g3.put_text("S")
    b_g3.put_bit(1)
    b_g3.put_bit(0)
    b_g3.put_bl(1)
    b_g3.put_bl(HATCH_PATH_POLYLINE)
    b_g3.put_bit(0)
    b_g3.put_bit(0)
    b_g3.put_bl(0)  # 0 polyline verts (295 false)
    b_g3.put_bl(0)  # 0 sources
    b_g3.put_bs(0)
    b_g3.put_bs(1)
    b_g3.put_bl(0)
    var rec_g3 = _make_record(b_g3, s_g3, r_g3, 300, True)
    var pg3 = BitCursor(0, 0, len(pfx_nomatch.bits), False)
    rec_g3[1].body.pos = len(pfx_nomatch.bits)
    var h_g3 = decode_hatch_payload(rec_g3[0], rec_g3[1], 2007, pg3)
    assert_true(Bool(h_g3))
    var dxf_g3 = String()
    write_hatch_dxf(
        dxf_g3, h_g3.value(), Dict[Int, String]()
    )  # non-matching hint name
    assert_true(dxf_g3.byte_length() > 0)
    # 3) _decode_spline_edge: knot_count=0, ctrl_count=999 (259 cond 1), version=2007 (268 false)
    var b_sc = _BitBuf()
    b_sc.append_buf(h_hdr)
    b_sc.put_bit(1)
    b_sc.put_bit(0)
    b_sc.put_bl(1)
    b_sc.put_bl(0)
    b_sc.put_bl(1)
    b_sc.put_byte(HATCH_EDGE_SPLINE)
    b_sc.put_bl(3)
    b_sc.put_bit(0)
    b_sc.put_bit(0)
    b_sc.put_bl(0)
    b_sc.put_bl(999)
    var rec_sc = _make_record(b_sc, _empty_s, _empty_r, 300, True)
    var psc = rec_sc[1].body
    assert_false(Bool(decode_hatch_payload(rec_sc[0], rec_sc[1], 2010, psc)))
    var b_s07 = _BitBuf()
    b_s07.append_buf(h_hdr)
    b_s07.put_bit(1)
    b_s07.put_bit(0)
    b_s07.put_bl(1)
    b_s07.put_bl(0)
    b_s07.put_bl(1)
    b_s07.put_byte(HATCH_EDGE_SPLINE)
    b_s07.put_bl(3)
    b_s07.put_bit(0)
    b_s07.put_bit(0)
    b_s07.put_bl(0)
    b_s07.put_bl(0)  # 0 controls (263/487 false)
    b_s07.put_bl(0)
    b_s07.put_bs(0)
    b_s07.put_bs(1)
    b_s07.put_bl(0)
    var rec_s07 = _make_record(b_s07, _empty_s, _empty_r, 300, True)
    var ps07 = rec_s07[1].body
    var h_s07 = decode_hatch_payload(rec_s07[0], rec_s07[1], 2007, ps07)
    assert_true(Bool(h_s07))
    var dxf_s07 = String()
    write_hatch_dxf(dxf_s07, h_s07.value(), app_names)
    # 4) Ellipse truncated (318 cond 1), source_count with body.failed (333 cond 0)
    var b_et = _BitBuf()
    b_et.append_buf(h_hdr)
    b_et.put_bit(1)
    b_et.put_bit(0)
    b_et.put_bl(1)
    b_et.put_bl(0)
    b_et.put_bl(1)
    b_et.put_byte(HATCH_EDGE_ELLIPSE)
    _put_xy_raw(b_et, 0.0, 0.0)
    _put_xy_raw(b_et, 1.0, 0.0)
    var rec_et = _make_record(b_et, _empty_s, _empty_r, 300, True)
    var pet = rec_et[1].body
    assert_false(Bool(decode_hatch_payload(rec_et[0], rec_et[1], 2010, pet)))
    # 5) Already-failed prefix cursor (379 false), size=3 code!=70 (389 cond 1), truncated strings (419 cond 0)
    var b_pf = _BitBuf()
    b_pf.put_bl(1)
    b_pf.put_bl(0)
    b_pf.put_bd(0.0)
    b_pf.put_bd(0.0)
    b_pf.put_bl(0)
    b_pf.put_bd(0.0)
    b_pf.put_bl(0)
    var rec_pf = _make_record(b_pf, _empty_s, _empty_r, 300, True)
    assert_false(
        Bool(
            decode_hatch_payload(
                rec_pf[0], rec_pf[1], 2010, BitCursor(0, 0, 0, True)
            )
        )
    )
    var pfx_c0 = _BitBuf()
    pfx_c0.put_bs(3)
    pfx_c0.put_handle_abs(1)
    pfx_c0.put_byte(0)
    pfx_c0.put_le16(0)
    pfx_c0.put_bs(0)
    var b_c0 = _BitBuf()
    b_c0.append_buf(pfx_c0)
    b_c0.put_bl(1)  # grad_flag=1 so _read_gradient_aci_hints actually runs
    b_c0.put_bl(0)
    b_c0.put_bd(0.0)
    b_c0.put_bd(0.0)
    b_c0.put_bl(0)
    b_c0.put_bd(0.0)
    b_c0.put_bl(0)
    var s_c0_str = _BitBuf()
    s_c0_str.put_text("L")
    b_c0.put_bd(0.0)
    b_c0.put_point(0.0, 0.0, 1.0)
    s_c0_str.put_text("S")
    b_c0.put_bit(1)
    b_c0.put_bit(0)
    b_c0.put_bl(0)
    b_c0.put_bs(0)
    b_c0.put_bs(1)
    b_c0.put_bl(0)
    var rec_c0 = _make_record(b_c0, s_c0_str, _empty_r, 300, True)
    var pc0 = BitCursor(0, 0, len(pfx_c0.bits), False)
    rec_c0[1].body.pos = len(pfx_c0.bits)
    assert_true(Bool(decode_hatch_payload(rec_c0[0], rec_c0[1], 2010, pc0)))
    var s_one = _BitBuf()
    s_one.put_text("L")  # missing pattern_name -> strings.failed at 419 cond 0
    var rec_s1 = _make_record(b_s07, s_one, _empty_r, 300, True)
    var ps1 = rec_s1[1].body
    assert_false(Bool(decode_hatch_payload(rec_s1[0], rec_s1[1], 2007, ps1)))
    # 6) Non-solid with 0 pattern lines (442 false) & 1 pattern line with 0 dashes (452 false)
    var b_np0 = _BitBuf()
    b_np0.append_buf(h_hdr)
    b_np0.put_bit(0)
    b_np0.put_bit(0)
    b_np0.put_bl(0)
    b_np0.put_bs(0)
    b_np0.put_bs(1)
    b_np0.put_bd(0.0)
    b_np0.put_bd(1.0)
    b_np0.put_bit(0)
    b_np0.put_bs(0)
    b_np0.put_bl(0)
    var rec_np0 = _make_record(b_np0, _empty_s, _empty_r, 300, True)
    var pnp0 = rec_np0[1].body
    assert_true(Bool(decode_hatch_payload(rec_np0[0], rec_np0[1], 2010, pnp0)))
    var b_nd0 = _BitBuf()
    b_nd0.append_buf(h_hdr)
    b_nd0.put_bit(0)
    b_nd0.put_bit(0)
    b_nd0.put_bl(0)
    b_nd0.put_bs(0)
    b_nd0.put_bs(1)
    b_nd0.put_bd(0.0)
    b_nd0.put_bd(1.0)
    b_nd0.put_bit(0)
    b_nd0.put_bs(1)
    b_nd0.put_bd(0.0)
    b_nd0.put_bd(0.0)
    b_nd0.put_bd(0.0)
    b_nd0.put_bd(0.0)
    b_nd0.put_bd(1.0)
    b_nd0.put_bs(0)
    b_nd0.put_bl(0)
    var rec_nd0 = _make_record(b_nd0, _empty_s, _empty_r, 300, True)
    var pnd0 = rec_nd0[1].body
    assert_true(Bool(decode_hatch_payload(rec_nd0[0], rec_nd0[1], 2010, pnd0)))
    # 7) Final check failures (462 cond 0/1/2 -> line 467): body.failed, trailing body bit, trailing ref handle
    var b_tb = _BitBuf()
    b_tb.append_buf(h_hdr)
    b_tb.put_bit(1)
    b_tb.put_bit(0)
    b_tb.put_bl(0)
    b_tb.put_bs(0)
    b_tb.put_bs(1)
    b_tb.put_bl(0)
    b_tb.put_bit(0)  # extra trailing bit
    var rec_tb = _make_record(b_tb, _empty_s, _empty_r, 300, True)
    var ptb = rec_tb[1].body
    assert_false(Bool(decode_hatch_payload(rec_tb[0], rec_tb[1], 2010, ptb)))
    var b_tr = _BitBuf()
    var r_tr = _BitBuf()
    b_tr.append_buf(h_hdr)
    b_tr.put_bit(1)
    b_tr.put_bit(0)
    b_tr.put_bl(0)
    b_tr.put_bs(0)
    b_tr.put_bs(1)
    b_tr.put_bl(0)
    r_tr.put_handle_abs(5)  # extra trailing handle ref
    var rec_tr = _make_record(b_tr, _empty_s, r_tr, 300, True)
    var ptr = rec_tr[1].body
    assert_false(Bool(decode_hatch_payload(rec_tr[0], rec_tr[1], 2010, ptr)))
    var b_bf = _BitBuf()
    b_bf.append_buf(h_hdr)
    b_bf.put_bit(1)
    b_bf.put_bit(0)
    b_bf.put_bl(0)
    b_bf.put_bs(0)
    b_bf.put_bs(1)
    b_bf.put_bl(
        1
    )  # 1 seed with NaN double -> _fits passes, _read_xy sets r.body.failed at 462 cond 0
    _put_raw_f64(b_bf, bitcast[DType.float64](UInt64(0x7FF8000000000000)))
    _put_raw_f64(b_bf, 0.0)
    var rec_bf = _make_record(b_bf, _empty_s, _empty_r, 300, True)
    var pbf = rec_bf[1].body
    assert_false(Bool(decode_hatch_payload(rec_bf[0], rec_bf[1], 2010, pbf)))
    # 8) path_count=1 edge path truncated before source_count (333 cond 0)
    var b_ps = _BitBuf()
    b_ps.append_buf(h_hdr)
    b_ps.put_bit(1)
    b_ps.put_bit(0)
    b_ps.put_bl(1)
    b_ps.put_bl(0)
    b_ps.put_bl(0)  # missing source_count
    var rec_ps = _make_record(b_ps, _empty_s, _empty_r, 300, True)
    var pps = rec_ps[1].body
    assert_false(Bool(decode_hatch_payload(rec_ps[0], rec_ps[1], 2010, pps)))


def _put_mat_color(mut b: _BitBuf, flag: Int = 1):
    b.put_byte(flag)
    b.put_bd(1.0)
    if flag != 0:
        b.put_bl(0xC2FFFFFF)


def _put_mat_mapper(mut b: _BitBuf, mut s: _BitBuf, source: Int = 1):
    b.put_bd(1.0)  # blend
    b.put_byte(1)  # proj
    b.put_byte(1)  # tile
    b.put_byte(0)  # auto_xform
    for _ in range(16):
        b.put_bd(1.0)
    b.put_byte(source)
    if source != 0:
        s.put_text("tex.png")


def test_material_full_coverage() raises:
    var app_names = Dict[Int, String]()
    app_names[1] = "ACAD"
    app_names[2] = "OTHER"

    # Full valid material with ACAD EED (unicode + 70 neg + 71 neg)
    var eed = _BitBuf()
    # OTHER app (skipped)
    eed.put_bs(1)
    eed.put_handle_abs(2)
    eed.put_byte(0)
    # Unknown app (skipped)
    eed.put_bs(1)
    eed.put_handle_abs(9)
    eed.put_byte(0)
    # ACAD app: string "A", 70 = -1, 71 = -2
    eed.put_bs(13)
    eed.put_handle_abs(1)
    eed.put_byte(0)
    eed.put_le16(1)
    eed.put_le16(ord("A"))
    eed.put_byte(70)
    eed.put_le16(0xFFFF)
    eed.put_byte(71)
    eed.put_le32(0xFFFFFFFE)
    eed.put_bs(0)  # eed end

    var b = _BitBuf()
    var s = _BitBuf()
    var r = _BitBuf()
    b.append_buf(eed)
    b.put_bl(1)  # reactor_count = 1
    b.put_bit(0)  # has xdict
    b.put_bit(0)  # 2013 flag = 0
    r.put_handle_abs(50)  # owner
    r.put_handle_abs(50)  # reactor
    r.put_handle_abs(60)  # xdict
    s.put_text("Steel")  # 1
    s.put_text("Metal")  # 2
    _put_mat_color(b, 1)  # ambient
    _put_mat_color(b, 0)  # diffuse
    _put_mat_mapper(b, s, 1)  # diffuse mapper
    _put_mat_color(b, 1)  # specular
    _put_mat_mapper(b, s, 0)  # specular mapper
    b.put_bd(0.5)  # gloss
    _put_mat_mapper(b, s, 0)  # reflection
    b.put_bd(1.0)  # 140
    _put_mat_mapper(b, s, 0)  # opacity
    _put_mat_mapper(b, s, 0)  # bump
    b.put_bd(1.0)  # 145
    _put_mat_mapper(b, s, 0)  # refraction
    b.put_bd(1.0)  # 148
    b.put_bd(1.0)  # 149
    b.put_bd(1.0)  # 468
    b.put_bl(0)  # 93
    b.put_bl(0)  # 94
    b.put_bl(0)  # 282
    var rec = _make_record(b, s, r, 70, True)
    var mat = MaterialRecord()
    var xdict = 0
    assert_true(
        decode_material(
            rec[0], rec[1], 2013, 50, "Steel", app_names, mat, xdict
        )
    )
    assert_equal(xdict, 60)
    assert_true(len(mat.eed.items) > 0)

    # decode_material_eed bad code & truncated chunk (size=2 so loop re-checks not chunk.failed)
    var eed_bad = _BitBuf()
    eed_bad.put_bs(2)
    eed_bad.put_handle_abs(1)
    eed_bad.put_byte(99)
    eed_bad.put_byte(0)
    eed_bad.put_bs(0)
    var eed_rec = _make_record(eed_bad, _BitBuf(), _BitBuf(), 1, False)
    assert_equal(
        len(decode_material_eed(eed_rec[0], eed_rec[1].body, app_names).items),
        0,
    )
    var eed_tr = _BitBuf()
    eed_tr.put_bs(99)
    eed_tr.put_handle_abs(1)
    var eed_trec = _make_record(eed_tr, _BitBuf(), _BitBuf(), 1, False)
    assert_equal(
        len(
            decode_material_eed(eed_trec[0], eed_trec[1].body, app_names).items
        ),
        0,
    )

    # decode_material_xrecord: string(1), short neg(70), long neg(90), byte(290), real(460), bin(310, 0 & 2), bad(999)
    var xr_data = _BitBuf()
    xr_data.put_le16(1)
    xr_data.put_le16(1)
    xr_data.put_le16(ord("X"))
    xr_data.put_le16(70)
    xr_data.put_le16(0xFFFF)
    xr_data.put_le16(90)
    xr_data.put_le32(0xFFFFFFFE)
    xr_data.put_le16(290)
    xr_data.put_byte(1)
    xr_data.put_le16(460)
    _put_raw_f64(xr_data, 2.5)
    xr_data.put_le16(310)
    xr_data.put_byte(2)
    xr_data.put_byte(0xAA)
    xr_data.put_byte(0xBB)
    xr_data.put_le16(311)
    xr_data.put_byte(0)
    var xr_bytes = xr_data.to_bytes()
    var xb = _BitBuf()
    var xr = _BitBuf()
    xb.put_bs(0)  # xdata
    xb.put_bl(0)  # reactors
    xb.put_bit(1)  # no_xdict
    xb.put_bit(0)  # 2013 flag
    xr.put_handle_abs(60)  # owner
    xb.put_bl(len(xr_bytes))
    for i in range(len(xr_bytes)):
        xb.put_byte(Int(xr_bytes[i]))
    xb.put_bs(1)  # cloning
    xb.put_bit(0)  # trailing 0 bit
    var xrec = _make_record(xb, _BitBuf(), xr, 71, False)
    var mx = MaterialXrecord()
    assert_true(decode_material_xrecord(xrec[0], xrec[1], 2013, 60, mx))
    assert_true(len(mx.tags.items) >= 7)
    # xrecord with bin len > 127 and unknown group 999
    var xr_bad = _BitBuf()
    xr_bad.put_le16(310)
    xr_bad.put_byte(200)
    var xrb_bytes = xr_bad.to_bytes()
    var xbb = _BitBuf()
    xbb.put_bs(0)
    xbb.put_bl(0)
    xbb.put_bit(1)
    xbb.put_bit(0)
    xbb.put_bl(len(xrb_bytes))
    for i in range(len(xrb_bytes)):
        xbb.put_byte(Int(xrb_bytes[i]))
    xbb.put_bs(0)
    xbb.put_bit(0)
    var xbrec = _make_record(xbb, _BitBuf(), xr, 71, False)
    assert_false(decode_material_xrecord(xbrec[0], xbrec[1], 2013, 60, mx))
    var xr_unk = _BitBuf()
    xr_unk.put_le16(200)  # unknown < 290 (426 cond 0 false)
    xr_unk.put_le16(
        0
    )  # extra bytes so loop re-checks not chunk.failed (406 cond 1)
    var xru_bytes = xr_unk.to_bytes()
    var xbu = _BitBuf()
    xbu.put_bs(0)
    xbu.put_bl(0)
    xbu.put_bit(1)
    xbu.put_bit(0)
    xbu.put_bl(len(xru_bytes))
    for i in range(len(xru_bytes)):
        xbu.put_byte(Int(xru_bytes[i]))
    xbu.put_bs(0)
    xbu.put_bit(0)
    var xurec = _make_record(xbu, _BitBuf(), xr, 71, False)
    assert_false(decode_material_xrecord(xurec[0], xurec[1], 2013, 60, mx))
    # group=465 closes both MC-DC pairs on material:427 ((T,F,F)->F)
    var xr_465 = _BitBuf()
    xr_465.put_le16(465)
    var x465_b = xr_465.to_bytes()
    var xb465 = _BitBuf()
    xb465.put_bs(0)
    xb465.put_bl(0)
    xb465.put_bit(1)
    xb465.put_bit(0)
    xb465.put_bl(len(x465_b))
    for i in range(len(x465_b)):
        xb465.put_byte(Int(x465_b[i]))
    xb465.put_bs(0)
    xb465.put_bit(0)
    var r465 = _make_record(xb465, _BitBuf(), xr, 71, False)
    assert_false(decode_material_xrecord(r465[0], r465[1], 2013, 60, mx))

    # decode_material_dictionary (valid + bad hardowner + xdict!=0 + missing strings)
    var db = _BitBuf()
    var ds = _BitBuf()
    var dr = _BitBuf()
    db.put_bs(0)  # xdata
    db.put_bl(0)  # reactors
    db.put_bit(1)  # no_xdict
    db.put_bit(0)  # 2013 flag
    db.put_bl(1)  # count = 1
    db.put_bs(0)  # cloning
    db.put_byte(1)  # hardowner = 1
    dr.put_handle_abs(10)  # owner
    ds.put_text("Steel")
    dr.put_handle_abs(70)
    var drec_ok = _make_record(db, ds, dr, 50, True)
    var md = MaterialCatalog()
    assert_true(
        decode_material_dictionary(
            drec_ok[0], drec_ok[1], 2013, 10, 1, md.dictionary
        )
    )
    # bad hardowner
    var drec_ho = _make_record(db, ds, dr, 50, True)
    assert_false(
        decode_material_dictionary(
            drec_ho[0], drec_ho[1], 2013, 10, 0, md.dictionary
        )
    )
    # missing strings
    var drec_ns = _make_record(db, ds, dr, 50, False)
    assert_false(
        decode_material_dictionary(
            drec_ns[0], drec_ns[1], 2013, 10, 1, md.dictionary
        )
    )
    # wrong owner (header fail)
    var drec_ow = _make_record(db, ds, dr, 50, True)
    assert_false(
        decode_material_dictionary(
            drec_ow[0], drec_ow[1], 2013, 99, 1, md.dictionary
        )
    )
    # xdict != 0
    var dbx = _BitBuf()
    var drx = _BitBuf()
    dbx.put_bs(0)
    dbx.put_bl(0)
    dbx.put_bit(0)  # has xdict
    dbx.put_bit(0)
    drx.put_handle_abs(10)
    drx.put_handle_abs(60)
    var drec_x = _make_record(dbx, ds, drx, 50, True)
    assert_false(
        decode_material_dictionary(
            drec_x[0], drec_x[1], 2013, 10, 1, md.dictionary
        )
    )
    var mx2 = MaterialXrecord()
    assert_false(decode_material_xrecord(drec_x[0], drec_x[1], 2013, 10, mx2))
    # _read_material_header failures: bad xdata, bad 2013 flag, reactor_count=2, wrong reactor handle
    var bh = _BitBuf()
    bh.put_bs(99)  # bad xdata
    var rh = _make_record(bh, _BitBuf(), _BitBuf(), 70, True)
    var mtmp = MaterialRecord()
    var xtmp = 0
    assert_false(
        decode_material(rh[0], rh[1], 2013, 50, "A", app_names, mtmp, xtmp)
    )
    var bh2 = _BitBuf()
    bh2.put_bs(0)
    bh2.put_bl(0)
    bh2.put_bit(1)
    bh2.put_bit(1)  # 2013 flag != 0
    var rh2 = _make_record(bh2, _BitBuf(), _BitBuf(), 70, True)
    assert_false(
        decode_material(rh2[0], rh2[1], 2013, 50, "A", app_names, mtmp, xtmp)
    )
    var bh3 = _BitBuf()
    bh3.put_bs(0)
    bh3.put_bl(2)  # reactor_count > 1
    bh3.put_bit(1)
    bh3.put_bit(0)
    var rh3 = _make_record(bh3, _BitBuf(), _BitBuf(), 70, True)
    assert_false(
        decode_material(rh3[0], rh3[1], 2013, 50, "A", app_names, mtmp, xtmp)
    )
    var bh4 = _BitBuf()
    var rr4 = _BitBuf()
    bh4.put_bs(0)
    bh4.put_bl(1)  # reactor_count = 1
    bh4.put_bit(1)
    bh4.put_bit(0)
    rr4.put_handle_abs(50)  # owner ok
    rr4.put_handle_abs(99)  # wrong reactor
    var rh4 = _make_record(bh4, _BitBuf(), rr4, 70, True)
    assert_false(
        decode_material(rh4[0], rh4[1], 2013, 50, "A", app_names, mtmp, xtmp)
    )
    # decode_material: no strings (328), wrong name (345), bad color flag (192), bad mapper source (232), trailing bits (382)
    var r_nos = _make_record(b, s, r, 70, False)
    assert_false(
        decode_material(
            r_nos[0], r_nos[1], 2013, 50, "Steel", app_names, mtmp, xtmp
        )
    )
    var r_wn = _make_record(b, s, r, 70, True)
    assert_false(
        decode_material(
            r_wn[0], r_wn[1], 2013, 50, "Wrong", app_names, mtmp, xtmp
        )
    )
    var bc_m = _BitBuf()
    var sc_m = _BitBuf()
    var rc_m = _BitBuf()
    bc_m.put_bs(0)
    bc_m.put_bl(0)
    bc_m.put_bit(1)
    bc_m.put_bit(0)
    rc_m.put_handle_abs(50)
    sc_m.put_text("Steel")
    sc_m.put_text("Metal")
    _put_mat_color(bc_m, 2)  # invalid method flag > 1
    var r_bc = _make_record(bc_m, sc_m, rc_m, 70, True)
    assert_false(
        decode_material(
            r_bc[0], r_bc[1], 2013, 50, "Steel", app_names, mtmp, xtmp
        )
    )
    var bm_m = _BitBuf()
    bm_m.put_bs(0)
    bm_m.put_bl(0)
    bm_m.put_bit(1)
    bm_m.put_bit(0)
    _put_mat_color(bm_m, 0)
    _put_mat_color(bm_m, 0)
    _put_mat_mapper(bm_m, sc_m, 2)  # invalid source > 1
    var r_bm = _make_record(bm_m, sc_m, rc_m, 70, True)
    assert_false(
        decode_material(
            r_bm[0], r_bm[1], 2013, 50, "Steel", app_names, mtmp, xtmp
        )
    )
    # xrecord bad byte_len (408) and bad header (403)
    var xbh = _BitBuf()
    xbh.put_bs(0)
    xbh.put_bl(0)
    xbh.put_bit(1)
    xbh.put_bit(0)
    xbh.put_bl(999)
    var r_xbh = _make_record(xbh, _BitBuf(), xr, 71, False)
    assert_false(decode_material_xrecord(r_xbh[0], r_xbh[1], 2013, 60, mx2))
    assert_false(decode_material_xrecord(rh[0], rh[1], 2013, 60, mx2))
    # is_linked(0), empty-list miss (102 false), & not-found handle & resolve_entity_material
    assert_false(md.is_linked(0))
    assert_false(md.is_linked(71))
    var mrec_l = MaterialRecord()
    mrec_l.handle = 70
    md.records.append(mrec_l^)
    assert_true(md.is_linked(70))
    assert_false(md.is_linked(71))
    assert_equal(md.resolve_entity_material(MATERIAL_EXPLICIT, 70), 70)
    assert_equal(md.resolve_entity_material(MATERIAL_EXPLICIT, 71), 0)
    # Close every remaining line/branch/MC-DC pair in material:
    # 1) decode_material_dictionary strings.failed (157/158), trailing ref (170 cond 2), body.pos != strings.pos (170 cond 1)
    var db_sf = _BitBuf()
    db_sf.put_bit(1)  # invalid string stream bit
    var drec_sf = _make_record(db_sf, _BitBuf(), dr, 50, False)
    assert_false(
        decode_material_dictionary(
            drec_sf[0], drec_sf[1], 2013, 10, 1, md.dictionary
        )
    )
    var dr_extra = dr.copy()
    dr_extra.put_handle_abs(88)
    var drec_er = _make_record(db, ds, dr_extra, 50, True)
    assert_false(
        decode_material_dictionary(
            drec_er[0], drec_er[1], 2013, 10, 1, md.dictionary
        )
    )
    var db_ep = db.copy()
    db_ep.put_bit(0)  # extra trailing bit
    var drec_ep = _make_record(db_ep, ds, dr, 50, True)
    assert_false(
        decode_material_dictionary(
            drec_ep[0], drec_ep[1], 2013, 10, 1, md.dictionary
        )
    )
    # 2) decode_material_eed: empty (size=0 -> 274/275), failed prefix (272), prefix.failed on handle (277 cond 0), bad byte_count (252/253/254), positive 70/71 (297/302 false), chunk.failed (308 cond 1)
    var eed_z = _BitBuf()
    eed_z.put_bs(0)
    var ez_rec = _make_record(eed_z, _BitBuf(), _BitBuf(), 1, False)
    assert_equal(
        len(decode_material_eed(ez_rec[0], ez_rec[1].body, app_names).items), 0
    )
    assert_equal(
        len(
            decode_material_eed(
                ez_rec[0], BitCursor(0, 0, 0, True), app_names
            ).items
        ),
        0,
    )
    var eed_fh = _BitBuf()
    eed_fh.put_bs(1)  # missing handle -> prefix.failed at 277 cond 0
    var efh_rec = _make_record(eed_fh, _BitBuf(), _BitBuf(), 1, False)
    assert_equal(
        len(decode_material_eed(efh_rec[0], efh_rec[1].body, app_names).items),
        0,
    )
    var eed_ov = _BitBuf()
    eed_ov.put_bs(3)
    eed_ov.put_handle_abs(1)
    eed_ov.put_byte(0)
    eed_ov.put_le16(
        99
    )  # chars*2 > remaining -> _read_regrouped_bytes fail (253/254)
    eed_ov.put_bs(0)
    var eov_rec = _make_record(eed_ov, _BitBuf(), _BitBuf(), 1, False)
    assert_equal(
        len(decode_material_eed(eov_rec[0], eov_rec[1].body, app_names).items),
        0,
    )
    var eed_cf = _BitBuf()
    eed_cf.put_bs(2)
    eed_cf.put_handle_abs(1)
    eed_cf.put_byte(0)
    eed_cf.put_byte(
        0
    )  # truncated 16-bit chars -> c.failed entering _read_regrouped_bytes (252 cond 0)
    eed_cf.put_bs(0)
    var ecf_rec = _make_record(eed_cf, _BitBuf(), _BitBuf(), 1, False)
    assert_equal(
        len(decode_material_eed(ecf_rec[0], ecf_rec[1].body, app_names).items),
        0,
    )
    var eed_pos = _BitBuf()
    eed_pos.put_bs(8)
    eed_pos.put_handle_abs(1)
    eed_pos.put_byte(70)
    eed_pos.put_le16(5)
    eed_pos.put_byte(71)
    eed_pos.put_le32(7)
    eed_pos.put_bs(0)
    var epos_rec = _make_record(eed_pos, _BitBuf(), _BitBuf(), 1, False)
    assert_true(
        len(decode_material_eed(epos_rec[0], epos_rec[1].body, app_names).items)
        > 0
    )
    # 3) _read_material_header: version < 2013 (131 cond 0), body.failed (133 cond 0)
    var bh_old = _BitBuf()
    bh_old.put_bs(0)
    bh_old.put_bl(0)
    bh_old.put_bit(1)
    var rr_old = _BitBuf()
    rr_old.put_handle_abs(50)
    var rh_old = _make_record(bh_old, _BitBuf(), rr_old, 70, True)
    assert_false(
        decode_material(
            rh_old[0], rh_old[1], 2010, 50, "A", app_names, mtmp, xtmp
        )
    )
    var bh_bf = _BitBuf()
    bh_bf.put_bs(0)  # truncated -> body.failed at 133 cond 0
    var rh_bf = _make_record(bh_bf, _BitBuf(), _BitBuf(), 70, True)
    assert_false(
        decode_material(
            rh_bf[0], rh_bf[1], 2013, 50, "A", app_names, mtmp, xtmp
        )
    )
    # 4) decode_material: body.failed (366 cond 0), body.pos != end (cond 1), strings.failed (cond 2), strings.pos != end (cond 3), refs>=8 (cond 4), bad header (330/333)
    var b_extra = b.copy()
    b_extra.put_bit(0)
    var r_be = _make_record(b_extra, s, r, 70, True)
    assert_false(
        decode_material(
            r_be[0], r_be[1], 2013, 50, "Steel", app_names, mtmp, xtmp
        )
    )
    var s_extra_m = s.copy()
    s_extra_m.put_text("EXTRA")
    var r_se = _make_record(b, s_extra_m, r, 70, True)
    assert_false(
        decode_material(
            r_se[0], r_se[1], 2013, 50, "Steel", app_names, mtmp, xtmp
        )
    )
    var r_extra_m = r.copy()
    r_extra_m.put_handle_abs(99)
    var r_re = _make_record(b, s, r_extra_m, 70, True)
    assert_false(
        decode_material(
            r_re[0], r_re[1], 2013, 50, "Steel", app_names, mtmp, xtmp
        )
    )
    var s_short_m = _BitBuf()
    s_short_m.put_text("Steel")
    var r_ss = _make_record(b, s_short_m, r, 70, True)
    assert_false(
        decode_material(
            r_ss[0], r_ss[1], 2013, 50, "Steel", app_names, mtmp, xtmp
        )
    )
    # 5) decode_material_xrecord: positive 70/90, 300/301, 62/71/270, 420, 291, 461, 469, trailing body/ref failures, body.failed
    var xr2 = _BitBuf()
    xr2.put_le16(300)
    xr2.put_le16(0)
    xr2.put_le16(301)
    xr2.put_le16(0)
    xr2.put_le16(62)
    xr2.put_le16(5)
    xr2.put_le16(71)
    xr2.put_le16(5)
    xr2.put_le16(270)
    xr2.put_le16(5)
    xr2.put_le16(420)
    xr2.put_le32(9)
    xr2.put_le16(291)
    xr2.put_byte(0)
    xr2.put_le16(461)
    _put_raw_f64(xr2, 1.0)
    xr2.put_le16(469)
    _put_raw_f64(xr2, 1.0)
    var xr2_b = xr2.to_bytes()
    var xb2 = _BitBuf()
    xb2.put_bs(0)
    xb2.put_bl(0)
    xb2.put_bit(1)
    xb2.put_bit(0)
    xb2.put_bl(len(xr2_b))
    for i in range(len(xr2_b)):
        xb2.put_byte(Int(xr2_b[i]))
    xb2.put_bs(1)
    xb2.put_bit(0)
    var xr2_rec = _make_record(xb2, _BitBuf(), xr, 71, False)
    assert_true(decode_material_xrecord(xr2_rec[0], xr2_rec[1], 2013, 60, mx2))
    # xrecord trailing bit != 0 (440 cond 3), wrong remaining len (cond 2), trailing ref (cond 4), missing cloning (cond 1)
    var xb_t1 = _BitBuf()
    xb_t1.put_bs(0)
    xb_t1.put_bl(0)
    xb_t1.put_bit(1)
    xb_t1.put_bit(0)
    xb_t1.put_bl(0)
    xb_t1.put_bs(0)
    xb_t1.put_bit(1)  # trailing bit 1
    var rt1 = _make_record(xb_t1, _BitBuf(), xr, 71, False)
    assert_false(decode_material_xrecord(rt1[0], rt1[1], 2013, 60, mx2))
    var xb_t2 = _BitBuf()
    xb_t2.put_bs(0)
    xb_t2.put_bl(0)
    xb_t2.put_bit(1)
    xb_t2.put_bit(0)
    xb_t2.put_bl(0)
    xb_t2.put_bs(0)
    var rt2 = _make_record(xb_t2, _BitBuf(), xr, 71, False)
    assert_false(decode_material_xrecord(rt2[0], rt2[1], 2013, 60, mx2))
    var xb_t3 = _BitBuf()
    var xr_t3 = xr.copy()
    xr_t3.put_handle_abs(99)
    xb_t3.put_bs(0)
    xb_t3.put_bl(0)
    xb_t3.put_bit(1)
    xb_t3.put_bit(0)
    xb_t3.put_bl(0)
    xb_t3.put_bs(0)
    xb_t3.put_bit(0)
    var rt3 = _make_record(xb_t3, _BitBuf(), xr_t3, 71, False)
    assert_false(decode_material_xrecord(rt3[0], rt3[1], 2013, 60, mx2))
    var xb_t4 = _BitBuf()
    xb_t4.put_bs(0)
    xb_t4.put_bl(0)
    xb_t4.put_bit(1)
    xb_t4.put_bit(0)
    xb_t4.put_bl(0)  # missing cloning -> body.failed at 440 cond 1
    var rt4 = _make_record(xb_t4, _BitBuf(), xr, 71, False)
    assert_false(decode_material_xrecord(rt4[0], rt4[1], 2013, 60, mx2))
    var xb_t5 = _BitBuf()
    xb_t5.put_bs(0)
    xb_t5.put_bl(0)
    xb_t5.put_bit(1)
    xb_t5.put_bit(0)  # missing byte_len -> body.failed at 406 cond 0
    var rt5 = _make_record(xb_t5, _BitBuf(), xr, 71, False)
    assert_false(decode_material_xrecord(rt5[0], rt5[1], 2013, 60, mx2))
    # resolve_entity_material with unknown mode (114 cond 0)
    assert_equal(md.resolve_entity_material(99, 70), 0)
    # decode_material_eed with byte_count = 0 (260 false)
    var eed_c0 = _BitBuf()
    eed_c0.put_bs(3)
    eed_c0.put_handle_abs(1)
    eed_c0.put_byte(0)
    eed_c0.put_le16(0)
    eed_c0.put_bs(0)
    var ec0_rec = _make_record(eed_c0, _BitBuf(), _BitBuf(), 1, False)
    assert_true(
        len(decode_material_eed(ec0_rec[0], ec0_rec[1].body, app_names).items)
        >= 1
    )


def _put_cmc(
    mut b: _BitBuf, mut s: _BitBuf, rgb: Int = 0xC0000000, flags: Int = 0
):
    b.put_bs(0)
    b.put_bl(rgb)
    b.put_byte(flags)
    if (flags & 1) != 0:
        s.put_text("N")
    if (flags & 2) != 0:
        s.put_text("B")


def test_annotation_full_coverage() raises:
    # AnnotationStore: checkpoint, rollback, has_scale, commit (valid + failures)
    var st = AnnotationStore()
    var cp = st.checkpoint()
    assert_false(st.has_scale(0))
    assert_false(st.has_scale(10))
    var t_ok = MlTags()
    var r_ok = _make_record(_BitBuf(), _BitBuf(), _BitBuf(), 10, False)
    assert_true(st.commit(r_ok[1], 1, False, ANNO_SCALE, t_ok))
    assert_true(st.has_scale(10))
    assert_false(st.has_scale(99))
    var r_ok2 = _make_record(_BitBuf(), _BitBuf(), _BitBuf(), 11, False)
    assert_true(st.commit(r_ok2[1], 1, False, 1, t_ok))
    assert_false(st.has_scale(11))
    st.rollback(cp)
    assert_equal(len(st.objects), 0)
    # commit failures
    var t_bad = MlTags()
    t_bad.failed = True
    assert_false(st.commit(r_ok[1], 1, False, ANNO_SCALE, t_bad))
    var r_bf = r_ok[1].copy()
    r_bf.body.failed = True
    assert_false(st.commit(r_bf, 1, False, ANNO_SCALE, t_ok))
    var r_rf = r_ok[1].copy()
    r_rf.refs.failed = True
    assert_false(st.commit(r_rf, 1, False, ANNO_SCALE, t_ok))
    var r_bp = r_ok[1].copy()
    r_bp.body.end = 1
    assert_false(st.commit(r_bp, 1, False, ANNO_SCALE, t_ok))
    var r_rp = r_ok[1].copy()
    r_rp.refs.end = 8
    assert_false(st.commit(r_rp, 1, False, ANNO_SCALE, t_ok))

    # check_annotation_prefix
    var pb = _BitBuf()
    var pr = _BitBuf()
    pb.put_bs(0)
    pb.put_bl(1)  # reactor_count = 1
    pb.put_bit(0)  # no_xdict = 0
    pb.put_bit(0)  # 2013 flag
    pr.put_handle_abs(50)
    pr.put_handle_abs(50)
    pr.put_handle_abs(0)
    var prec = _make_record(pb, _BitBuf(), pr, 70, False)
    var reacts = False
    assert_true(check_annotation_prefix(prec[0], prec[1], 2013, 50, reacts))
    assert_true(reacts)
    # bad xdata, reactor_count=2, wrong owner, wrong reactor, nonzero xdict, version<2013
    var pb_xd = _BitBuf()
    pb_xd.put_bs(99)
    var rxd = _make_record(pb_xd, _BitBuf(), pr, 70, False)
    assert_false(check_annotation_prefix(rxd[0], rxd[1], 2013, 50, reacts))
    var pb2 = _BitBuf()
    pb2.put_bs(0)
    pb2.put_bl(2)
    pb2.put_bit(1)
    var r2 = _make_record(pb2, _BitBuf(), pr, 70, False)
    assert_false(check_annotation_prefix(r2[0], r2[1], 2010, 50, reacts))
    var prec_ow = _make_record(pb, _BitBuf(), pr, 70, False)
    assert_false(
        check_annotation_prefix(prec_ow[0], prec_ow[1], 2013, 99, reacts)
    )
    var pr_br = _BitBuf()
    pr_br.put_handle_abs(50)
    pr_br.put_handle_abs(99)
    pr_br.put_handle_abs(0)
    var rbr = _make_record(pb, _BitBuf(), pr_br, 70, False)
    assert_false(check_annotation_prefix(rbr[0], rbr[1], 2013, 50, reacts))
    var pr_xd = _BitBuf()
    pr_xd.put_handle_abs(50)
    pr_xd.put_handle_abs(50)
    pr_xd.put_handle_abs(60)
    var rxnz = _make_record(pb, _BitBuf(), pr_xd, 70, False)
    assert_false(check_annotation_prefix(rxnz[0], rxnz[1], 2013, 50, reacts))
    var pb_ok0 = _BitBuf()
    var pr_ok0 = _BitBuf()
    pb_ok0.put_bs(0)
    pb_ok0.put_bl(0)
    pb_ok0.put_bit(1)
    pr_ok0.put_handle_abs(50)
    var rok0 = _make_record(pb_ok0, _BitBuf(), pr_ok0, 70, False)
    assert_true(check_annotation_prefix(rok0[0], rok0[1], 2010, 50, reacts))

    # layout_anno_all_visible
    var lv = _BitBuf()
    lv.put_bs(1)
    lv.put_handle_abs(2)  # other app skipped
    lv.put_byte(0)
    lv.put_bs(3)
    lv.put_handle_abs(1)
    lv.put_byte(70)
    lv.put_le16(1)
    lv.put_bs(0)
    var lvr = _make_record(lv, _BitBuf(), _BitBuf(), 1, False)
    assert_false(layout_anno_all_visible(lvr[0], lvr[1].body, 0))
    assert_true(layout_anno_all_visible(lvr[0], lvr[1].body, 1))
    # duplicate chunk
    var lv_dup = _BitBuf()
    lv_dup.put_bs(3)
    lv_dup.put_handle_abs(1)
    lv_dup.put_byte(70)
    lv_dup.put_le16(1)
    lv_dup.put_bs(3)
    lv_dup.put_handle_abs(1)
    lv_dup.put_byte(70)
    lv_dup.put_le16(1)
    lv_dup.put_bs(0)
    var lvdr = _make_record(lv_dup, _BitBuf(), _BitBuf(), 1, False)
    assert_false(layout_anno_all_visible(lvdr[0], lvdr[1].body, 1))
    # bad size, bad code, bad value, truncated
    var lv_bs = _BitBuf()
    lv_bs.put_bs(1)
    lv_bs.put_handle_abs(1)
    lv_bs.put_byte(0)
    var lvbsr = _make_record(lv_bs, _BitBuf(), _BitBuf(), 1, False)
    assert_false(layout_anno_all_visible(lvbsr[0], lvbsr[1].body, 1))
    var lv_bc = _BitBuf()
    lv_bc.put_bs(3)
    lv_bc.put_handle_abs(1)
    lv_bc.put_byte(71)
    lv_bc.put_le16(1)
    var lvbcr = _make_record(lv_bc, _BitBuf(), _BitBuf(), 1, False)
    assert_false(layout_anno_all_visible(lvbcr[0], lvbcr[1].body, 1))
    var lv_bv = _BitBuf()
    lv_bv.put_bs(3)
    lv_bv.put_handle_abs(1)
    lv_bv.put_byte(70)
    lv_bv.put_le16(0)
    var lvbvr = _make_record(lv_bv, _BitBuf(), _BitBuf(), 1, False)
    assert_false(layout_anno_all_visible(lvbvr[0], lvbvr[1].body, 1))
    var lv_tr = _BitBuf()
    lv_tr.put_bs(99)
    lv_tr.put_handle_abs(1)
    var lvtrr = _make_record(lv_tr, _BitBuf(), _BitBuf(), 1, False)
    assert_false(layout_anno_all_visible(lvtrr[0], lvtrr[1].body, 1))
    assert_false(layout_anno_all_visible(lvtrr[0], BitCursor(0, 0, 0, True), 1))
    var lv_eh = _BitBuf()
    lv_eh.put_bs(1)  # missing app handle
    var lvehr = _make_record(lv_eh, _BitBuf(), _BitBuf(), 1, False)
    assert_false(layout_anno_all_visible(lvehr[0], lvehr[1].body, 1))

    # read_annotative_marker: ON, OFF, ABSENT variants
    var lbl = "AnnotativeData"
    var lb = lbl.as_bytes()
    for enabled in range(2):
        var am = _BitBuf()
        am.put_bs(1)
        am.put_handle_abs(2)
        am.put_byte(0)
        am.put_bs(1 + 2 + len(lb) * 2 + 2 + 3 + 3 + 2)
        am.put_handle_abs(1)
        am.put_byte(0)
        am.put_le16(len(lb))
        for i in range(len(lb)):
            am.put_le16(Int(lb[i]))
        am.put_byte(2)
        am.put_byte(ord("{"))
        am.put_byte(70)
        am.put_le16(1)
        am.put_byte(70)
        am.put_le16(enabled)
        am.put_byte(2)
        am.put_byte(ord("}"))
        am.put_bs(0)
        var amr = _make_record(am, _BitBuf(), _BitBuf(), 1, False)
        assert_equal(
            read_annotative_marker(amr[0], amr[1].body, 1),
            ANNO_MARKER_ON if enabled == 1 else ANNO_MARKER_OFF,
        )
    assert_equal(
        read_annotative_marker(lvr[0], lvr[1].body, 0), ANNO_MARKER_ABSENT
    )
    assert_equal(
        read_annotative_marker(lvtrr[0], lvtrr[1].body, 1), ANNO_MARKER_ABSENT
    )
    var am_z = _BitBuf()
    am_z.put_bs(0)
    var amzr = _make_record(am_z, _BitBuf(), _BitBuf(), 1, False)
    assert_equal(
        read_annotative_marker(amzr[0], amzr[1].body, 1), ANNO_MARKER_ABSENT
    )
    var am_b0 = _BitBuf()
    am_b0.put_bs(1)
    am_b0.put_handle_abs(1)
    am_b0.put_byte(99)
    var amb0r = _make_record(am_b0, _BitBuf(), _BitBuf(), 1, False)
    assert_equal(
        read_annotative_marker(amb0r[0], amb0r[1].body, 1), ANNO_MARKER_ABSENT
    )
    var am_bn = _BitBuf()
    am_bn.put_bs(3)
    am_bn.put_handle_abs(1)
    am_bn.put_byte(0)
    am_bn.put_le16(1)
    var ambnr = _make_record(am_bn, _BitBuf(), _BitBuf(), 1, False)
    assert_equal(
        read_annotative_marker(ambnr[0], ambnr[1].body, 1), ANNO_MARKER_ABSENT
    )
    var am_bl = _BitBuf()
    am_bl.put_bs(3 + len(lb) * 2)
    am_bl.put_handle_abs(1)
    am_bl.put_byte(0)
    am_bl.put_le16(len(lb))
    for _ in range(len(lb)):
        am_bl.put_le16(ord("Z"))
    var amblr = _make_record(am_bl, _BitBuf(), _BitBuf(), 1, False)
    assert_equal(
        read_annotative_marker(amblr[0], amblr[1].body, 1), ANNO_MARKER_ABSENT
    )
    # bad brace & bad enabled=2
    var am_bb = _BitBuf()
    am_bb.put_bs(1 + 2 + len(lb) * 2 + 2)
    am_bb.put_handle_abs(1)
    am_bb.put_byte(0)
    am_bb.put_le16(len(lb))
    for i in range(len(lb)):
        am_bb.put_le16(Int(lb[i]))
    am_bb.put_byte(2)
    am_bb.put_byte(ord("X"))
    var ambbr = _make_record(am_bb, _BitBuf(), _BitBuf(), 1, False)
    assert_equal(
        read_annotative_marker(ambbr[0], ambbr[1].body, 1), ANNO_MARKER_ABSENT
    )
    var am_be = _BitBuf()
    am_be.put_bs(1 + 2 + len(lb) * 2 + 2 + 3 + 3 + 2)
    am_be.put_handle_abs(1)
    am_be.put_byte(0)
    am_be.put_le16(len(lb))
    for i in range(len(lb)):
        am_be.put_le16(Int(lb[i]))
    am_be.put_byte(2)
    am_be.put_byte(ord("{"))
    am_be.put_byte(70)
    am_be.put_le16(1)
    am_be.put_byte(70)
    am_be.put_le16(2)  # enabled > 1
    am_be.put_byte(2)
    am_be.put_byte(ord("}"))
    var amber = _make_record(am_be, _BitBuf(), _BitBuf(), 1, False)
    assert_equal(
        read_annotative_marker(amber[0], amber[1].body, 1), ANNO_MARKER_ABSENT
    )

    # read_visualstyle_cmc: all 5 methods + flags 1/2/3 + failures
    var methods: List[Int] = [
        0xC0000000,
        0xC1000000,
        0xC8000000,
        0xC3000005,
        0xC2FF0000,
    ]
    for i in range(len(methods)):
        var cb = _BitBuf()
        var cs = _BitBuf()
        _put_cmc(
            cb,
            cs,
            methods[i],
            3 if i == 0 else (1 if i == 1 else (2 if i == 2 else 0)),
        )
        var crec = _make_record(cb, cs, _BitBuf(), 1, i < 3)
        var s_cur = record_strings(crec[0], crec[1].body)
        var c_cur = crec[1].body
        var tags = MlTags()
        assert_true(read_visualstyle_cmc(crec[0], c_cur, s_cur, tags, 62, 420))
    # cmc failures: bad flag, empty string 1, empty string 2, bad method
    var dummy_s = _BitBuf()
    var cbf = _BitBuf()
    _put_cmc(cbf, dummy_s, 0xC0000000, 4)
    var rcbf = _make_record(cbf, _BitBuf(), _BitBuf(), 1, False)
    var c_bf = rcbf[1].body
    var tc = MlTags()
    var s0 = BitCursor(0, 0, 0, True)
    assert_false(read_visualstyle_cmc(rcbf[0], c_bf, s0, tc, 62, 420))
    var cb_s1 = _BitBuf()
    var cs_e = _BitBuf()
    cs_e.put_text("")
    _put_cmc(cb_s1, cs_e, 0xC0000000, 1)
    var rcs1 = _make_record(cb_s1, cs_e, _BitBuf(), 1, True)
    var sc1 = record_strings(rcs1[0], rcs1[1].body)
    var c_s1 = rcs1[1].body
    assert_false(read_visualstyle_cmc(rcs1[0], c_s1, sc1, tc, 62, 420))
    var cb_s2 = _BitBuf()
    _put_cmc(cb_s2, cs_e, 0xC0000000, 2)
    var rcs2 = _make_record(cb_s2, cs_e, _BitBuf(), 1, True)
    var sc2 = record_strings(rcs2[0], rcs2[1].body)
    var c_s2 = rcs2[1].body
    assert_false(read_visualstyle_cmc(rcs2[0], c_s2, sc2, tc, 62, 420))
    var cb_bm = _BitBuf()
    _put_cmc(cb_bm, dummy_s, 0x99000000, 0)
    var rcbm = _make_record(cb_bm, _BitBuf(), _BitBuf(), 1, False)
    var c_bm = rcbm[1].body
    assert_false(read_visualstyle_cmc(rcbm[0], c_bm, s0, tc, 62, 420))

    # validate_viewport_scale_xrecord
    var vs_t = MlTags()
    vs_t.add_mark(100, "A")
    vs_t.add_mark(100, "B")
    vs_t.add_number(90, 1)
    vs_t.add_ref(340, 77)
    assert_equal(validate_viewport_scale_xrecord(vs_t, [77]), 77)
    assert_equal(validate_viewport_scale_xrecord(vs_t, [88]), 0)
    assert_equal(validate_viewport_scale_xrecord(MlTags(), [77]), 0)

    # read_visualstyle for 2013 (58 props), 2010 (28 props), 2007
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
    var vers: List[Int] = [2013, 2010]
    for vi in range(len(vers)):
        var ver = vers[vi]
        var vb = _BitBuf()
        var vs = _BitBuf()
        var vr = _BitBuf()
        vb.put_bs(0)
        vb.put_bl(1 if ver == 2013 else 0)  # reacts
        vb.put_bit(0 if ver == 2013 else 1)  # missing
        if ver == 2013:
            vb.put_bit(0)
        vr.put_handle_abs(50)
        if ver == 2013:
            vr.put_handle_abs(50)
            vr.put_handle_abs(0)
        vs.put_text("Realistic")
        vb.put_bs(1)  # vtype
        vb.put_bs(2)  # ver_flag
        vb.put_bit(0)  # internal
        var pc = 58 if ver == 2013 else 28
        for i in range(pc):
            var k = schema[i]
            if k == 0:
                vb.put_bl(1)
            elif k == 1:
                vb.put_bd(1.0)
            elif k == 2:
                _put_cmc(vb, vs, 0xC0000000, 0)
            elif k == 3:
                vb.put_bit(1)
            else:
                vs.put_text("S")
            vb.put_bl(1)  # op
        var vrec = _make_record(vb, vs, vr, 70, True)
        var vt = MlTags()
        assert_true(read_visualstyle(vrec[0], vrec[1], ver, 50, vt))
    # 2007 visualstyle
    var vb7 = _BitBuf()
    var vs7 = _BitBuf()
    var vr7 = _BitBuf()
    vb7.put_bs(0)
    vb7.put_bl(0)
    vb7.put_bit(1)
    vr7.put_handle_abs(50)
    vs7.put_text("2D")
    vb7.put_bl(0)  # vtype
    vb7.put_bl(0)  # lm
    vb7.put_bl(0)  # lq
    vb7.put_bl(0)  # cm
    vb7.put_bd(1.0)  # opac
    vb7.put_bd(1.0)  # spec
    _put_cmc(vb7, vs7, 0xC0000000, 0)  # mono
    vb7.put_bl(0)  # f_mod
    vb7.put_bl(0)  # e_model
    vb7.put_bl(0)  # e_style
    _put_cmc(vb7, vs7, 0xC0000000, 0)  # c64
    _put_cmc(vb7, vs7, 0xC0000000, 0)  # c65
    vb7.put_bs(0)  # e_obs_lt
    vb7.put_bd(0.0)  # e_crease
    vb7.put_bl(0)  # e_mod
    _put_cmc(vb7, vs7, 0xC0000000, 0)  # c66
    vb7.put_bd(1.0)  # e_opac
    vb7.put_bs(0)  # e_width
    vb7.put_bs(0)  # e_over
    vb7.put_bs(0)  # e_jit
    _put_cmc(vb7, vs7, 0xC0000000, 0)  # c67
    vb7.put_bs(0)  # e_sil_w
    vb7.put_byte(0)  # e_halo
    vb7.put_bl(0)  # e_iso
    vb7.put_bit(0)  # e_hide
    vb7.put_bl(0)  # e_apply
    vb7.put_bs(0)  # e_int_lt
    vb7.put_bl(0)  # d_style
    vb7.put_bl(0)  # d_bright
    vb7.put_bs(0)  # d_shadow
    vb7.put_bd(0.0)  # prec
    vb7.put_bit(0)  # internal
    var vrec7 = _make_record(vb7, vs7, vr7, 70, True)
    var vt7 = MlTags()
    assert_true(read_visualstyle(vrec7[0], vrec7[1], 2007, 50, vt7))

    # decode_group_record (valid with strings, valid without strings, dup member fail)
    var gb = _BitBuf()
    var gs = _BitBuf()
    var gr = _BitBuf()
    gb.put_bs(0)
    gb.put_bl(0)
    gb.put_bit(1)
    gb.put_bit(0)
    gr.put_handle_abs(50)
    gb.put_bs(1)  # unnamed
    gb.put_bs(1)  # selectable
    gb.put_bl(2)  # count = 2
    gr.put_handle_abs(100)
    gr.put_handle_abs(101)
    gs.put_text("Grp")
    var grec = _make_record(gb, gs, gr, 70, True)
    var gt = MlTags()
    var gm = List[Int]()
    assert_true(decode_group_record(grec[0], grec[1], 2013, 50, gt, gm))
    assert_equal(len(gm), 2)
    var gr_dup = _BitBuf()
    gr_dup.put_handle_abs(50)
    gr_dup.put_handle_abs(100)
    gr_dup.put_handle_abs(100)
    var gdrec = _make_record(gb, gs, gr_dup, 70, True)
    assert_false(decode_group_record(gdrec[0], gdrec[1], 2013, 50, gt, gm))

    # read_scale_record (valid + invalid)
    var sb = _BitBuf()
    var ss = _BitBuf()
    var sr = _BitBuf()
    sb.put_bs(0)
    sb.put_bl(0)
    sb.put_bit(1)
    sb.put_bit(0)
    sr.put_handle_abs(50)
    sb.put_bs(0)
    ss.put_text("1:1")
    sb.put_bd(1.0)
    sb.put_bd(1.0)
    sb.put_bit(0)
    var srec = _make_record(sb, ss, sr, 70, True)
    var sct = MlTags()
    assert_true(read_scale_record(srec[0], srec[1], 2013, 50, sct))
    var srec_ns = _make_record(sb, ss, sr, 70, False)
    assert_false(read_scale_record(srec_ns[0], srec_ns[1], 2013, 50, sct))

    # Close remaining lines/branches/MC-DC pairs in annotation.mojo:
    # 1) layout_anno_all_visible: failed prefix mid-loop (188) & size=0 empty (187)
    var lv_empty = _BitBuf()
    lv_empty.put_bit(1)  # truncated bs -> prefix.failed at 187/188
    var lver = _make_record(lv_empty, _BitBuf(), _BitBuf(), 1, False)
    assert_false(layout_anno_all_visible(lver[0], lver[1].body, 1))
    # 2) read_annotative_marker: missing label_len, short label, bad braces/version/code/enabled/tail
    var am_fl = _BitBuf()
    am_fl.put_bs(99)  # truncated size -> 221 cond 0
    var amflr = _make_record(am_fl, _BitBuf(), _BitBuf(), 1, False)
    assert_equal(
        read_annotative_marker(amflr[0], amflr[1].body, 1), ANNO_MARKER_ABSENT
    )
    var am_tl = _BitBuf()
    am_tl.put_bs(3)
    am_tl.put_handle_abs(1)
    am_tl.put_byte(0)
    am_tl.put_le16(len(lb))  # n==len(lb) but not enough bytes -> 231 cond 1
    var amtlr = _make_record(am_tl, _BitBuf(), _BitBuf(), 1, False)
    assert_equal(
        read_annotative_marker(amtlr[0], amtlr[1].body, 1), ANNO_MARKER_ABSENT
    )
    var am_bcs: List[Int] = [0, 1, 2, 3, 4, 5, 6, 7]
    for ci in range(len(am_bcs)):
        var tc_i = am_bcs[ci]
        var amx = _BitBuf()
        amx.put_bs(
            1 + 2 + len(lb) * 2 + 2 + 3 + 3 + 2 + (1 if tc_i == 7 else 0)
        )
        amx.put_handle_abs(1)
        amx.put_byte(0)
        amx.put_le16(len(lb))
        for i in range(len(lb)):
            amx.put_le16(Int(lb[i]))
        amx.put_byte(9 if tc_i == 0 else 2)
        amx.put_byte(ord("{"))
        amx.put_byte(9 if tc_i == 1 else 70)
        amx.put_le16(9 if tc_i == 2 else 1)
        amx.put_byte(9 if tc_i == 3 else 70)
        amx.put_le16(1)
        amx.put_byte(9 if tc_i == 4 else 2)
        amx.put_byte(ord("X") if tc_i == 5 else ord("}"))
        if tc_i == 7:
            amx.put_byte(0)
        var amxr = _make_record(amx, _BitBuf(), _BitBuf(), 1, False)
        if tc_i == 6:
            assert_equal(
                read_annotative_marker(amxr[0], amxr[1].body, 1), ANNO_MARKER_ON
            )
        else:
            assert_equal(
                read_annotative_marker(amxr[0], amxr[1].body, 1),
                ANNO_MARKER_ABSENT,
            )
    # 3) read_visualstyle_cmc: truncated body (328 cond 0), failed strings on flag 1/2 (332/336 cond 0)
    var cb_tr = _BitBuf()
    cb_tr.put_bs(0)
    var rcbtr = _make_record(cb_tr, _BitBuf(), _BitBuf(), 1, False)
    var c_tr = rcbtr[1].body
    assert_false(read_visualstyle_cmc(rcbtr[0], c_tr, s0, tc, 62, 420))
    var cb_f1 = _BitBuf()
    _put_cmc(cb_f1, dummy_s, 0xC0000000, 1)
    var rcf1 = _make_record(cb_f1, _BitBuf(), _BitBuf(), 1, False)
    var c_f1 = rcf1[1].body
    var sf1 = BitCursor(0, 0, 0, True)
    assert_false(read_visualstyle_cmc(rcf1[0], c_f1, sf1, tc, 62, 420))
    var cb_f2 = _BitBuf()
    _put_cmc(cb_f2, dummy_s, 0xC0000000, 2)
    var rcf2 = _make_record(cb_f2, _BitBuf(), _BitBuf(), 1, False)
    var c_f2 = rcf2[1].body
    var sf2 = BitCursor(0, 0, 0, True)
    assert_false(read_visualstyle_cmc(rcf2[0], c_f2, sf2, tc, 62, 420))
    # 4) validate_viewport_scale_xrecord wrong group codes (361 cond 1/2/3)
    var bad_vs = vs_t.copy()
    bad_vs.items[2].group = 91
    assert_equal(validate_viewport_scale_xrecord(bad_vs, [77]), 0)
    var bad_vs2 = vs_t.copy()
    bad_vs2.items[2].number = 2
    assert_equal(validate_viewport_scale_xrecord(bad_vs2, [77]), 0)
    var bad_vs3 = vs_t.copy()
    bad_vs3.items[3].group = 341
    assert_equal(validate_viewport_scale_xrecord(bad_vs3, [77]), 0)
    # 5) read_visualstyle failure paths (476, 480, 485, 491, 495, 497, 502, 511, 519, 535, 543, 547, 558, 565, 573, 580)
    var vt = MlTags()
    var v_sf = _BitBuf()
    v_sf.put_bit(1)
    var r_vsf = _make_record(v_sf, _BitBuf(), _BitBuf(), 70, False)
    assert_false(read_visualstyle(r_vsf[0], r_vsf[1], 2013, 50, vt))
    var v_xd = _BitBuf()
    v_xd.put_bs(99)
    var r_vxd = _make_record(v_xd, _BitBuf(), _BitBuf(), 70, True)
    assert_false(read_visualstyle(r_vxd[0], r_vxd[1], 2013, 50, vt))
    for fi in range(6):
        var fx = _BitBuf()
        var fs = _BitBuf()
        var fr = _BitBuf()
        fx.put_bs(0)
        if fi == 0:
            fx.put_bl(2)  # reacts > 1
        elif fi == 1:
            fx.put_bl(0)
            fx.put_bit(1)
            fr.put_handle_abs(99)  # wrong owner
        elif fi == 2:
            fx.put_bl(1)
            fx.put_bit(1)
            fr.put_handle_abs(50)
            fr.put_handle_abs(99)  # wrong reactor
        elif fi == 3:
            fx.put_bl(0)
            fx.put_bit(0)
            fx.put_bit(0)
            fr.put_handle_abs(50)
            fr.put_handle_abs(77)  # 2013 nonzero xdict
        elif fi == 4:
            fx.put_bl(0)
            fx.put_bit(1)
            fx.put_bit(0)
            fr.put_handle_abs(50)
            # missing desc string -> 502
        else:
            fx.put_bl(0)
            fx.put_bit(1)
            fx.put_bit(0)
            fr.put_handle_abs(50)
            fs.put_text("D")
            fx.put_bs(1)
            fx.put_bs(99)  # bad ver_flag -> 511
            fx.put_bit(0)
        if fi < 3:
            fx.put_bit(0)
        var rfx = _make_record(fx, fs, fr, 70, True)
        assert_false(
            read_visualstyle(rfx[0], rfx[1], 2013 if fi != 5 else 2010, 50, vt)
        )
    # Truncated 2013 & 2010 prop loops (519, 535, 543, 547)
    var v_tr13 = _BitBuf()
    var vs_tr13 = _BitBuf()
    var vr_tr13 = _BitBuf()
    v_tr13.put_bs(0)
    v_tr13.put_bl(0)
    v_tr13.put_bit(1)
    v_tr13.put_bit(0)
    vr_tr13.put_handle_abs(50)
    vs_tr13.put_text("R")
    v_tr13.put_bs(1)
    v_tr13.put_bs(2)
    v_tr13.put_bit(0)
    v_tr13.put_bl(1)
    v_tr13.put_bl(9)  # bad op > 2 -> 547
    var r_tr13 = _make_record(v_tr13, vs_tr13, vr_tr13, 70, True)
    assert_false(read_visualstyle(r_tr13[0], r_tr13[1], 2013, 50, vt))
    # bad op=1 then truncated body -> 519 cond 0
    var v_tb13 = _BitBuf()
    v_tb13.put_bs(0)
    v_tb13.put_bl(0)
    v_tb13.put_bit(1)
    v_tb13.put_bit(0)
    v_tb13.put_bs(1)
    v_tb13.put_bs(2)
    v_tb13.put_bit(0)
    v_tb13.put_bl(1)
    v_tb13.put_bl(1)
    var r_tb13 = _make_record(v_tb13, vs_tr13, vr_tr13, 70, True)
    assert_false(read_visualstyle(r_tb13[0], r_tb13[1], 2013, 50, vt))
    # 2013 CMC fail (535) & string fail (543)
    var v_cmc13 = _BitBuf()
    v_cmc13.put_bs(0)
    v_cmc13.put_bl(0)
    v_cmc13.put_bit(1)
    v_cmc13.put_bit(0)
    v_cmc13.put_bs(1)
    v_cmc13.put_bs(2)
    v_cmc13.put_bit(0)
    for i in range(6):
        if schema[i] == 0:
            v_cmc13.put_bl(0)
        else:
            v_cmc13.put_bd(0.0)
        v_cmc13.put_bl(0)
    _put_cmc(v_cmc13, dummy_s, 0x99000000, 0)  # bad method -> 535
    var r_cmc13 = _make_record(v_cmc13, vs_tr13, vr_tr13, 70, True)
    assert_false(read_visualstyle(r_cmc13[0], r_cmc13[1], 2013, 50, vt))
    # 2013 string fail (prop 54) -> 543
    var v_s13 = _BitBuf()
    var vs_s13 = _BitBuf()
    v_s13.put_bs(0)
    v_s13.put_bl(0)
    v_s13.put_bit(1)
    v_s13.put_bit(0)
    vs_s13.put_text("R")
    v_s13.put_bs(1)
    v_s13.put_bs(2)
    v_s13.put_bit(0)
    for i in range(54):
        var k = schema[i]
        if k == 0:
            v_s13.put_bl(0)
        elif k == 1:
            v_s13.put_bd(0.0)
        elif k == 2:
            _put_cmc(v_s13, vs_s13, 0xC0000000, 0)
        else:
            v_s13.put_bit(0)
        v_s13.put_bl(0)
    var r_s13 = _make_record(v_s13, vs_s13, vr_tr13, 70, True)
    assert_false(read_visualstyle(r_s13[0], r_s13[1], 2013, 50, vt))
    # 2007 CMC fail at each of the 4 sites (558, 565 cond 0/1, 573, 580)
    for s_idx in range(5):
        var b7 = _BitBuf()
        var s7 = _BitBuf()
        b7.put_bs(0)
        b7.put_bl(0)
        b7.put_bit(1)
        s7.put_text("2D")
        for _ in range(4):
            b7.put_bl(0)
        b7.put_bd(1.0)
        b7.put_bd(1.0)
        _put_cmc(b7, s7, 0x99000000 if s_idx == 0 else 0xC0000000, 0)
        for _ in range(3):
            b7.put_bl(0)
        _put_cmc(b7, s7, 0x99000000 if s_idx == 1 else 0xC0000000, 0)
        _put_cmc(b7, s7, 0x99000000 if s_idx == 2 else 0xC0000000, 0)
        b7.put_bs(0)
        b7.put_bd(0.0)
        b7.put_bl(0)
        _put_cmc(b7, s7, 0x99000000 if s_idx == 3 else 0xC0000000, 0)
        b7.put_bd(1.0)
        for _ in range(3):
            b7.put_bs(0)
        _put_cmc(b7, s7, 0x99000000 if s_idx == 4 else 0xC0000000, 0)
        var r7 = _make_record(b7, s7, vr7, 70, True)
        assert_false(read_visualstyle(r7[0], r7[1], 2007, 50, vt))
    # 6) decode_group_record without strings (656-658), bad prefix (663), bad count (674), bad member=0 (689)
    var r_emp = _make_record(_BitBuf(), _BitBuf(), _BitBuf(), 70, False)
    assert_false(decode_group_record(r_emp[0], r_emp[1], 2013, 50, gt, gm))
    var gb_ns = _BitBuf()
    gb_ns.put_bs(0)
    gb_ns.put_bl(0)
    gb_ns.put_bit(1)
    gb_ns.put_bit(0)
    gb_ns.put_bs(0)
    gb_ns.put_bs(0)
    gb_ns.put_bl(0)
    gb_ns.put_bit(0)
    var gr_ns = _BitBuf()
    gr_ns.put_handle_abs(50)
    var r_gns = _make_record(gb_ns, _BitBuf(), gr_ns, 70, False)
    assert_true(decode_group_record(r_gns[0], r_gns[1], 2013, 50, gt, gm))
    var gb_bp = _BitBuf()
    gb_bp.put_bs(99)
    var r_gbp = _make_record(gb_bp, gs, gr, 70, True)
    assert_false(decode_group_record(r_gbp[0], r_gbp[1], 2013, 50, gt, gm))
    var gb_bc = _BitBuf()
    gb_bc.put_bs(0)
    gb_bc.put_bl(0)
    gb_bc.put_bit(1)
    gb_bc.put_bit(0)
    gb_bc.put_bs(0)
    gb_bc.put_bs(0)
    gb_bc.put_bl(99)
    var r_gbc = _make_record(gb_bc, gs, gr_ns, 70, True)
    assert_false(decode_group_record(r_gbc[0], r_gbc[1], 2013, 50, gt, gm))
    var gr_z = _BitBuf()
    gr_z.put_handle_abs(50)
    gr_z.put_handle_abs(0)
    gr_z.put_handle_abs(1)
    var r_gz = _make_record(gb, gs, gr_z, 70, True)
    assert_false(decode_group_record(r_gz[0], r_gz[1], 2013, 50, gt, gm))
    # 7) read_scale_record bad prefix (714) & empty name (728)
    assert_false(read_scale_record(r_gbp[0], r_gbp[1], 2013, 50, sct))
    var ss_e = _BitBuf()
    ss_e.put_text("")
    var r_se_sc = _make_record(sb, ss_e, sr, 70, True)
    assert_false(read_scale_record(r_se_sc[0], r_se_sc[1], 2013, 50, sct))
    # 8) read_visualstyle 2013 prop_count=58 check with 0 refs fail (497)
    var v_rf = _BitBuf()
    v_rf.put_bs(0)
    v_rf.put_bl(0)
    v_rf.put_bit(0)
    v_rf.put_bit(0)
    var vr_only1 = _BitBuf()
    vr_only1.put_handle_abs(50)  # missing xdict handle -> r.refs.failed at 497
    var r_vrf = _make_record(v_rf, vs_tr13, vr_only1, 70, True)
    assert_false(read_visualstyle(r_vrf[0], r_vrf[1], 2013, 50, vt))
    # 9) visualstyle_rgb_aci with white (0xFFFFFF) so dist < best_dist False branch hits (301)
    assert_equal(visualstyle_rgb_aci(0xFFFFFF), 7)
    # 10) check_annotation_prefix refs.failed on missing owner handle
    var r_mow = _make_record(pb_ok0, _BitBuf(), _BitBuf(), 70, False)
    assert_false(check_annotation_prefix(r_mow[0], r_mow[1], 2010, 50, reacts))
    # 11) read_visualstyle 2010 with reacts=1, missing=1 -> hits 491/495 false
    var vb10_r = _BitBuf()
    vb10_r.put_bs(0)
    vb10_r.put_bl(0)
    vb10_r.put_bit(0)  # missing=0
    var vr10_r = _BitBuf()
    vr10_r.put_handle_abs(50)
    vr10_r.put_handle_abs(77)  # 2010 allows nonzero xdict (495 cond 0 false)
    var r_10r = _make_record(vb10_r, _BitBuf(), vr10_r, 70, True)
    assert_false(read_visualstyle(r_10r[0], r_10r[1], 2010, 50, vt))
    # 12) check_annotation_prefix with version=2013, body.failed (159 cond 0)
    var pb_bf = _BitBuf()
    pb_bf.put_bs(0)
    var r_pbf = _make_record(pb_bf, _BitBuf(), _BitBuf(), 70, False)
    assert_false(check_annotation_prefix(r_pbf[0], r_pbf[1], 2013, 50, reacts))
    # 13) Close remaining annotation lines/branches/MC-DC (216, 246c3, 369, 485c1, 511c1, 519/520, 667c0..3, 678/679, 688c0, 711/714, 720c1..5)
    assert_equal(
        read_annotative_marker(amzr[0], BitCursor(0, 0, 0, True), 1),
        ANNO_MARKER_ABSENT,
    )
    var am_tr = _BitBuf()
    am_tr.put_bs(
        1 + 2 + len(lb) * 2 + 2 + 3 + 3
    )  # missing closing '}' -> chunk.failed at 246 cond 3
    am_tr.put_handle_abs(1)
    am_tr.put_byte(0)
    am_tr.put_le16(len(lb))
    for i in range(len(lb)):
        am_tr.put_le16(Int(lb[i]))
    am_tr.put_byte(2)
    am_tr.put_byte(ord("{"))
    am_tr.put_byte(70)
    am_tr.put_le16(1)
    am_tr.put_byte(70)
    am_tr.put_le16(1)
    var amtr_r = _make_record(am_tr, _BitBuf(), _BitBuf(), 1, False)
    assert_equal(
        read_annotative_marker(amtr_r[0], amtr_r[1].body, 1), ANNO_MARKER_ABSENT
    )
    assert_equal(validate_viewport_scale_xrecord(vs_t, List[Int]()), 0)
    # 485 cond 1 (reacts=2 with no_xdict+2013 bits present)
    var v_r2 = _BitBuf()
    v_r2.put_bs(0)
    v_r2.put_bl(2)
    v_r2.put_bit(1)
    v_r2.put_bit(0)
    var r_vr2 = _make_record(v_r2, vs_tr13, vr_tr13, 70, True)
    assert_false(read_visualstyle(r_vr2[0], r_vr2[1], 2013, 50, vt))
    # 511 cond 1 (2010 ver_flag=99 without extra 2013 bit!)
    var v_vf = _BitBuf()
    v_vf.put_bs(0)
    v_vf.put_bl(0)
    v_vf.put_bit(1)
    v_vf.put_bs(1)
    v_vf.put_bs(99)
    v_vf.put_bit(0)
    var r_vvf = _make_record(v_vf, vs_tr13, vr_tr13, 70, True)
    assert_false(read_visualstyle(r_vvf[0], r_vvf[1], 2010, 50, vt))
    # 519/520 (prop 0 has op=0 with truncated prop 0 -> actually op=0 succeeds then prop 1 fails c.failed!)
    var v_pf1 = _BitBuf()
    v_pf1.put_bs(0)
    v_pf1.put_bl(0)
    v_pf1.put_bit(1)
    v_pf1.put_bit(0)
    v_pf1.put_bs(1)
    v_pf1.put_bs(2)
    v_pf1.put_bit(0)
    v_pf1.put_bl(1)
    v_pf1.put_bit(
        1
    )  # bad bl prefix for op -> c.failed after prop 0, caught at top of prop 1 (520!)
    v_pf1.put_bit(1)
    var r_pf1 = _make_record(v_pf1, vs_tr13, vr_tr13, 70, True)
    assert_false(read_visualstyle(r_pf1[0], r_pf1[1], 2013, 50, vt))
    # decode_group_record: 667 cond 0..3, 678/679, 688 cond 0
    for gfi in range(5):
        var gx = _BitBuf()
        var gxs = gs.copy()
        var gxr = gr_ns.copy()
        gx.put_bs(0)
        gx.put_bl(0)
        gx.put_bit(1)
        gx.put_bit(0)
        if gfi == 0:
            pass  # body.failed (667 cond 0)
        elif gfi == 1:
            gx.put_bs(0)
            gx.put_bs(0)
            gx.put_bl(0)
            gx.put_bit(0)  # body.pos != end (cond 1)
        elif gfi == 2:
            gx.put_bs(2)  # unnamed > 1 (cond 2)
            gx.put_bs(0)
            gx.put_bl(0)
        elif gfi == 3:
            gx.put_bs(0)
            gx.put_bs(2)  # selectable > 1 (cond 3)
            gx.put_bl(0)
        else:
            gx.put_bs(0)
            gx.put_bs(0)
            gx.put_bl(0)
            gxs.put_text("EXTRA")  # strings.pos != end (678/679)
        var rgx = _make_record(gx, gxs, gxr, 70, True)
        assert_false(decode_group_record(rgx[0], rgx[1], 2013, 50, gt, gm))
    # group 688 cond 0 (refs.failed on member handle with bad 0xF0 byte)
    var gb_rf = _BitBuf()
    gb_rf.put_bs(0)
    gb_rf.put_bl(0)
    gb_rf.put_bit(1)
    gb_rf.put_bit(0)
    gb_rf.put_bs(0)
    gb_rf.put_bs(0)
    gb_rf.put_bl(1)
    var gr_rf = _BitBuf()
    gr_rf.put_handle_abs(50)
    gr_rf.put_byte(
        0xF0
    )  # invalid handle len=16 > remaining -> r.refs.failed (688 cond 0)
    var r_grf = _make_record(gb_rf, gs, gr_rf, 70, True)
    assert_false(decode_group_record(r_grf[0], r_grf[1], 2013, 50, gt, gm))
    # group 675 cond 0 (strings.failed: invalid bs length inside string stream)
    var gb_sf = _BitBuf()
    gb_sf.put_bs(0)
    gb_sf.put_bl(0)
    gb_sf.put_bit(1)
    gb_sf.put_bit(0)
    gb_sf.put_bs(0)
    gb_sf.put_bs(0)
    gb_sf.put_bl(0)
    var s_bad_g = _BitBuf()
    s_bad_g.put_bit(0)
    s_bad_g.put_bit(
        1
    )  # 8-bit length prefix missing payload -> take_text sets strings.failed (675 cond 0)
    var rg_sf = _make_record(gb_sf, s_bad_g, gr_ns, 70, True)
    assert_false(decode_group_record(rg_sf[0], rg_sf[1], 2013, 50, gt, gm))
    # read_scale_record: 711/714 (bad prefix), 720 cond 1..5
    var sb_bp = _BitBuf()
    sb_bp.put_bs(99)
    var r_sbp = _make_record(sb_bp, ss, sr, 70, True)
    assert_false(read_scale_record(r_sbp[0], r_sbp[1], 2013, 50, sct))
    for sfi in range(5):
        var sx = sb.copy()
        var sxs = ss.copy()
        if sfi == 0:
            sxs = _BitBuf()  # strings.failed (720 cond 1)
        elif sfi == 1:
            sxs.put_text("EXTRA")  # strings.pos != end (cond 2)
        elif sfi == 2:
            sx = _BitBuf()
            sx.put_bs(0)
            sx.put_bl(0)
            sx.put_bit(1)
            sx.put_bit(0)
            sx.put_bs(0)  # body.failed (cond 3)
        elif sfi == 3:
            sx = _BitBuf()
            sx.put_bs(0)
            sx.put_bl(0)
            sx.put_bit(1)
            sx.put_bit(0)
            sx.put_bs(0)
            sx.put_bd(0.0)  # paper_units <= 0 (cond 4)
            sx.put_bd(1.0)
            sx.put_bit(0)
        else:
            sx = _BitBuf()
            sx.put_bs(0)
            sx.put_bl(0)
            sx.put_bit(1)
            sx.put_bit(0)
            sx.put_bs(0)
            sx.put_bd(1.0)
            sx.put_bd(0.0)  # drawing_units <= 0 (cond 5)
            sx.put_bit(0)
        var rsx = _make_record(sx, sxs, sr, 70, True)
        assert_false(read_scale_record(rsx[0], rsx[1], 2013, 50, sct))


def test_layout_full_coverage() raises:
    var dummy_s = _BitBuf()
    # decode_layout (valid + bad strings + bad prefix + bad vp_count)
    var lb = _BitBuf()
    var ls = _BitBuf()
    var lr = _BitBuf()
    lb.put_bs(0)  # xdata
    lb.put_bl(0)  # reacts
    lb.put_bit(1)  # no_xdict
    lb.put_bit(0)  # 2013
    lr.put_handle_abs(10)  # owner
    ls.put_text("p1")
    ls.put_text("p2")
    ls.put_text("p4")
    ls.put_text("p7")
    ls.put_text("Layout1")
    lb.put_bs(0)  # flags
    for _ in range(6):
        lb.put_bd(0.0)
    lb.put_bd(0.0)  # 46 x,y
    lb.put_bd(0.0)
    lb.put_bs(0)  # units
    lb.put_bs(0)  # rotation
    lb.put_bs(0)  # plot_type
    lb.put_bd(0.0)  # 48 x,y
    lb.put_bd(0.0)
    lb.put_bd(0.0)  # 140 x,y
    lb.put_bd(0.0)
    lb.put_bd(1.0)  # 142
    lb.put_bd(1.0)  # 143
    lb.put_bs(0)  # 75
    lb.put_bd(1.0)  # 147
    lb.put_bd(0.0)  # 148 x,y
    lb.put_bd(0.0)
    for _ in range(3):
        lb.put_bs(0)
    lr.put_handle_abs(0)  # plot view
    lr.put_handle_abs(20)  # shade plot
    lb.put_bs(1)  # tab_order
    lb.put_bs(0)  # 70
    lb.put_point(0.0, 0.0, 0.0)  # 12
    _put_xy_raw(lb, 0.0, 0.0)  # 10
    _put_xy_raw(lb, 1.0, 1.0)  # 11
    lb.put_point(0.0, 0.0, 0.0)  # 13
    lb.put_point(0.0, 0.0, 0.0)  # 16
    lb.put_point(0.0, 0.0, 0.0)  # 17
    lb.put_bd(0.0)  # 146
    lb.put_bs(0)  # 76
    lb.put_point(0.0, 0.0, 0.0)  # 14
    lb.put_point(0.0, 0.0, 0.0)  # 15
    lb.put_bl(1)  # vp_count = 1
    lr.put_handle_abs(30)  # block_handle
    lr.put_handle_abs(31)  # active_viewport
    lr.put_handle_abs(0)  # base UCS
    lr.put_handle_abs(0)  # named UCS
    lr.put_handle_abs(32)  # viewport[0]
    var lrec = _make_record(lb, ls, lr, 70, True)
    var lp = decode_layout(lrec[0], lrec[1], 2013)
    assert_true(Bool(lp))
    assert_equal(len(lp.value().viewport_handles), 1)
    # decode_layout missing strings (invalid bit)
    var l_sf = _BitBuf()
    l_sf.put_bit(1)
    var lrsf = _make_record(l_sf, _BitBuf(), _BitBuf(), 70, False)
    assert_false(Bool(decode_layout(lrsf[0], lrsf[1], 2013)))

    # decode_viewport_payload (valid w/ frozen=1, clip!=0, 4 tail refs)
    var vb = _BitBuf()
    var vs = _BitBuf()
    var vr = _BitBuf()
    vb.put_point(0.0, 0.0, 0.0)  # 10
    vb.put_bd(10.0)  # 40
    vb.put_bd(10.0)  # 41
    vb.put_point(0.0, 0.0, 0.0)  # 17
    vb.put_point(0.0, 0.0, 1.0)  # 16
    vb.put_bd(0.0)  # 51
    vb.put_bd(10.0)  # 45
    for _ in range(3):
        vb.put_bd(0.0)
    vb.put_bd(0.0)  # 50
    for _ in range(4):
        _put_xy_raw(vb, 0.0, 0.0)
    vb.put_bs(100)  # 72
    vb.put_bs(0)  # 61
    vb.put_bl(1)  # frozen_count = 1
    vb.put_bl(0)  # flags
    vs.put_text("style")  # 1
    vb.put_byte(0)  # 281
    vb.put_bit(0)  # 74
    vb.put_bit(0)  # 71
    for _ in range(3):
        vb.put_point(0.0, 0.0, 0.0)
    vb.put_bd(0.0)  # 146
    vb.put_bs(0)  # 79
    vb.put_bs(0)  # 170
    vb.put_bit(0)  # 292
    vb.put_byte(0)  # 282
    vb.put_bd(0.0)  # 141
    vb.put_bd(0.0)  # 142
    # read_color: bs(index), bl(rgb), byte(flags)
    vb.put_bs(1)
    vb.put_bl(0xC3000001)
    vb.put_byte(0)
    vr.put_handle_abs(10)  # frozen[0]
    vr.put_handle_abs(20)  # clip != 0
    vr.put_handle_abs(0)  # named UCS
    vr.put_handle_abs(0)  # base UCS
    vr.put_handle_abs(0)  # background
    vr.put_handle_abs(40)  # visual style
    var vrec = _make_record(vb, vs, vr, 71, True)
    var vp = decode_viewport_payload(vrec[0], vrec[1], 2013)
    assert_true(Bool(vp))
    assert_equal(vp.value().visual_style, 40)

    # validate_sheet_view_xrecord: BITMAP, SCALE, STATE_SCALE, ANIMATION, INFO, PAPER_INFO
    assert_false(validate_sheet_view_xrecord(MlTags(), VIEW_BITMAP, 1, [10]))
    var tb = MlTags()
    tb.add_mark(100, "A")
    tb.add_mark(100, "B")
    tb.add_mark(310, "AA")
    assert_true(validate_sheet_view_xrecord(tb, VIEW_BITMAP, 1, [10]))
    tb.add_mark(999, "bad")
    assert_false(validate_sheet_view_xrecord(tb, VIEW_BITMAP, 1, [10]))
    var ts = MlTags()
    ts.add_mark(100, "A")
    ts.add_mark(100, "B")
    ts.add_ref(340, 10)
    assert_true(validate_sheet_view_xrecord(ts, VIEW_SCALE, 1, [10]))
    assert_false(validate_sheet_view_xrecord(ts, VIEW_SCALE, 1, [99]))
    assert_false(validate_sheet_view_xrecord(ts, VIEW_STATE_SCALE, 1, [10]))
    var ta = MlTags()
    ta.add_mark(100, "A")
    ta.add_mark(100, "B")
    ta.add_number(96, 1)
    for i in range(5):
        ta.add_number(91 + i, 0)
    for i in range(13):
        ta.add_real_unchecked(41 + i, 0.0)
    assert_true(validate_sheet_view_xrecord(ta, VIEW_ANIMATION, 1, [10]))
    assert_false(validate_sheet_view_xrecord(ts, VIEW_ANIMATION, 1, [10]))
    var ti = MlTags()
    ti.add_mark(100, "A")
    ti.add_mark(100, "B")
    ti.add_text(300, "n")
    ti.add_text(302, "i")
    ti.add_ref(330, 5)
    ti.add_number(294, 0)
    assert_true(validate_sheet_view_xrecord(ti, VIEW_INFO, 5, [10]))
    ti.items[3].group = 292
    assert_true(validate_sheet_view_xrecord(ti, VIEW_PAPER_INFO, 5, [10]))
    assert_false(validate_sheet_view_xrecord(ti, VIEW_PAPER_INFO, 6, [10]))

    # decode_named_view (paper=1 & model=0)
    for p_vp in range(2):
        var nb = _BitBuf()
        var ns = _BitBuf()
        var nr = _BitBuf()
        nb.put_bs(0)
        nb.put_bl(p_vp)  # paper reactors
        nb.put_bit(0)  # missing = 0
        nb.put_bit(0)  # 2013
        nb.put_bs(0)
        nr.put_handle_abs(10)  # table
        if p_vp != 0:
            nr.put_handle_abs(50)  # viewport_handle
        nr.put_handle_abs(60)  # dict_handle
        nr.put_handle_abs(0)
        ns.put_text("V1")
        nb.put_bd(10.0)  # h
        nb.put_bd(20.0)  # w
        _put_raw_f64(nb, 0.0)  # cx
        _put_raw_f64(nb, 0.0)  # cy
        nb.put_point(0.0, 0.0, 0.0)  # target
        nb.put_point(0.0, 0.0, 1.0)  # dir
        nb.put_bd(0.0)  # twist
        nb.put_bd(50.0)  # lens
        nb.put_bd(0.0)  # fc
        nb.put_bd(0.0)  # bc
        for _ in range(3):
            nb.put_bit(0)
        nb.put_bit(1)  # vmode = 1 (LSB first -> wait 4 bits = 0001 -> 1,0,0,0)
        nb.put_byte(0)  # 281
        for _ in range(9):
            nb.put_bit(0)
        nb.put_bd(0.0)
        nb.put_bd(0.0)
        nb.put_bs(0)
        nb.put_bl(0)
        nb.put_byte(0)
        nb.put_bit(p_vp)
        nb.put_bit(1)  # ucs_per_vp
        nb.put_point(0.0, 0.0, 0.0)
        nb.put_point(1.0, 0.0, 0.0)
        nb.put_point(0.0, 1.0, 0.0)
        nb.put_bd(0.0)
        nb.put_bs(0)
        nb.put_bit(0)
        nr.put_handle_abs(0)
        nr.put_handle_abs(77)  # visual style
        for _ in range(4):
            nr.put_handle_abs(0)
        var nrec = _make_record(nb, ns, nr, 72, True)
        var nt = MlTags()
        _ = decode_named_view(
            nrec[0], nrec[1], 2013, 50 if p_vp != 0 else 0, 10, nt
        )

    # decode_vport_record
    var vpb = _BitBuf()
    var vps = _BitBuf()
    var vpr = _BitBuf()
    vpb.put_bs(0)
    vpb.put_bl(0)
    vpb.put_bit(0)  # missing = 0
    vpb.put_bit(0)  # 2013
    vpb.put_bs(0)
    vpr.put_handle_abs(10)  # table
    vpr.put_handle_abs(60)  # dict
    vpr.put_handle_abs(0)
    vps.put_text("*Active")
    vpb.put_bd(10.0)
    vpb.put_bd(20.0)
    _put_raw_f64(vpb, 0.0)
    _put_raw_f64(vpb, 0.0)
    vpb.put_point(0.0, 0.0, 0.0)
    vpb.put_point(0.0, 0.0, 1.0)
    for _ in range(4):
        vpb.put_bd(0.0)
    for _ in range(4):
        vpb.put_bit(0)  # vmode
    vpb.put_byte(0)
    vpb.put_bit(0)
    vpb.put_byte(0)
    vpb.put_bd(0.0)
    vpb.put_bd(0.0)
    _put_cmc(vpb, vps, 0xC0000000, 0)
    for _ in range(4):
        _put_raw_f64(vpb, 0.0)
    vpb.put_bit(0)
    vpb.put_bs(100)
    vpb.put_bit(0)
    vpb.put_bit(0)
    vpb.put_bit(0)
    vpb.put_bit(0)
    _put_raw_f64(vpb, 1.0)
    _put_raw_f64(vpb, 1.0)
    vpb.put_bit(0)
    vpb.put_bit(0)
    vpb.put_bs(0)
    vpb.put_bd(0.0)
    for _ in range(4):
        _put_raw_f64(vpb, 1.0)
    vpb.put_bit(0)
    vpb.put_bit(1)  # ucs_per_vp = 1
    for _ in range(10):
        vpb.put_bd(0.0)
    vpb.put_bs(0)
    vpb.put_bs(0)
    vpb.put_bs(0)
    vpr.put_handle_abs(0)  # bg
    vpr.put_handle_abs(77)  # vs != 0
    vpr.put_handle_abs(0)  # sun
    vpr.put_handle_abs(0)  # named_ucs
    vpr.put_handle_abs(0)  # base_ucs
    var vprec = _make_record(vpb, vps, vpr, 73, True)
    var vpt = MlTags()
    assert_true(decode_vport_record(vprec[0], vprec[1], 2013, 10, vpt))

    # validate_layer_state_xrecord (valid w/ 92+300, dup handle fail, short fail, bad prefix, bad row)
    var lst = MlTags()
    lst.add_mark(100, "A")
    lst.add_mark(100, "B")
    lst.add_number(91, 1)
    lst.add_text(301, "x")
    lst.add_number(290, 0)
    lst.add_text(302, "y")
    var rg: List[Int] = [330, 90, 62, 370, 331, 1, 440]
    for i in range(7):
        if rg[i] == 330:
            lst.add_ref(330, 5)
        else:
            lst.add_number(rg[i], 0)
    assert_true(validate_layer_state_xrecord(lst))
    lst.add_number(92, 1)
    lst.add_text(300, "z")
    assert_true(validate_layer_state_xrecord(lst))
    assert_false(validate_layer_state_xrecord(MlTags()))
    # duplicate layer handle
    for i in range(7):
        if rg[i] == 330:
            lst.add_ref(330, 5)
        else:
            lst.add_number(rg[i], 0)
    assert_false(validate_layer_state_xrecord(lst))

    # Close remaining lines/branches/MC-DC pairs in layout.mojo:
    var nvp = NamedViewPayload()
    assert_equal(nvp.handle, 0)
    # decode_layout failures: bad prefix (146), bad vp_count (210), refs.failed after vp_count (216)
    var lb_bp = _BitBuf()
    lb_bp.put_bs(99)
    var l_bp = _make_record(lb_bp, ls, lr, 70, True)
    assert_false(Bool(decode_layout(l_bp[0], l_bp[1], 2013)))
    var lb_vp = lb.copy()
    var lr_vp = _BitBuf()
    lr_vp.put_handle_abs(10)
    lr_vp.put_handle_abs(0)
    lr_vp.put_handle_abs(20)
    lr_vp.put_handle_abs(0)  # block_handle == 0 (201 cond 4)
    lr_vp.put_handle_abs(31)
    lr_vp.put_handle_abs(0)
    lr_vp.put_handle_abs(0)
    var l_vp = _make_record(lb_vp, ls, lr_vp, 70, True)
    assert_false(Bool(decode_layout(l_vp[0], l_vp[1], 2013)))
    # decode_viewport_payload: missing strings (226), bad frozen_count (273), no clip (279 false), <32 tail refs (284 false), failed vs ref (287)
    var v_sf = _BitBuf()
    v_sf.put_bit(1)
    var v_rsf = _make_record(v_sf, _BitBuf(), _BitBuf(), 71, False)
    assert_false(Bool(decode_viewport_payload(v_rsf[0], v_rsf[1], 2013)))
    var vb_tr = vb.copy()
    var v_tr = _make_record(vb_tr, vs, _BitBuf(), 71, True)
    assert_false(Bool(decode_viewport_payload(v_tr[0], v_tr[1], 2013)))
    # validate_sheet_view_xrecord: wrong len/group for SCALE (311), STATE_SCALE (311), ANIMATION (320, 323)
    var t_s3 = MlTags()
    t_s3.add_mark(100, "A")
    t_s3.add_mark(100, "B")
    t_s3.add_ref(330, 10)
    assert_true(validate_sheet_view_xrecord(t_s3, VIEW_STATE_SCALE, 1, [10]))
    var ta_b1 = ta.copy()
    ta_b1.items[4].group = 99
    assert_false(validate_sheet_view_xrecord(ta_b1, VIEW_ANIMATION, 1, [10]))
    var ta_b2 = ta.copy()
    ta_b2.items[10].group = 99
    assert_false(validate_sheet_view_xrecord(ta_b2, VIEW_ANIMATION, 1, [10]))
    var tb_empty = MlTags()
    tb_empty.add_mark(100, "A")
    tb_empty.add_mark(100, "B")
    assert_false(validate_sheet_view_xrecord(tb_empty, VIEW_BITMAP, 1, [10]))
    # decode_named_view failures: bad strings (355), bad xdata (363), bad short (367), table=0 (370), wrong vp (373), wrong model_table (375), dict=0 (378), empty name (392), h<=0 (399), bad vmode (412), bad tail (425, 434, 440)
    var nt = MlTags()
    assert_false(decode_named_view(v_rsf[0], v_rsf[1], 2013, 0, 10, nt))
    var n_xd = _BitBuf()
    n_xd.put_bs(99)
    var r_nxd = _make_record(n_xd, _BitBuf(), _BitBuf(), 72, True)
    assert_false(decode_named_view(r_nxd[0], r_nxd[1], 2013, 0, 10, nt))
    for nfi in range(7):
        var fx = _BitBuf()
        var fs = _BitBuf()
        var fr = _BitBuf()
        fx.put_bs(0)
        fx.put_bl(1 if nfi == 2 else 0)
        fx.put_bit(0)
        fx.put_bit(0)
        fx.put_bs(1 if nfi == 0 else 0)
        fr.put_handle_abs(0 if nfi == 1 else (99 if nfi == 3 else 10))
        if nfi == 2:
            fr.put_handle_abs(99)  # wrong vp
        fr.put_handle_abs(0 if nfi == 4 else 60)
        fr.put_handle_abs(0)
        fs.put_text("" if nfi == 5 else "V1")
        fx.put_bd(0.0 if nfi == 6 else 10.0)
        fx.put_bd(20.0)
        var rfx = _make_record(fx, fs, fr, 72, True)
        assert_false(
            decode_named_view(
                rfx[0],
                rfx[1],
                2013,
                50 if nfi == 2 else 0,
                10 if nfi == 3 else 0,
                nt,
            )
        )
    # decode_vport_record failures: bad strings (460), bad xdata (464), reacts!=0 (470), wrong table (472), missing=1 (473), bad refs (476), empty name (479), bad cmc (503), vh<=0 (558)
    assert_false(decode_vport_record(v_rsf[0], v_rsf[1], 2013, 10, vpt))
    assert_false(decode_vport_record(r_nxd[0], r_nxd[1], 2013, 10, vpt))
    for vfi in range(5):
        var fx = _BitBuf()
        var fs = _BitBuf()
        var fr = _BitBuf()
        fx.put_bs(0)
        fx.put_bl(1 if vfi == 0 else 0)
        fx.put_bit(1 if vfi == 2 else 0)
        fx.put_bit(0)
        fx.put_bs(0)
        fr.put_handle_abs(99 if vfi == 1 else 10)
        if vfi != 2:
            fr.put_handle_abs(60)
        if vfi != 3:
            fr.put_handle_abs(0)
        fs.put_text("" if vfi == 4 else "VP")
        var rfx = _make_record(fx, fs, fr, 73, True)
        assert_false(decode_vport_record(rfx[0], rfx[1], 2013, 10, vpt))
    var vpb_vh = vpb.copy()
    var vpr_vh = vpr.copy()
    vpr_vh.put_handle_abs(1)  # extra trailing ref -> 558
    var r_vpvh = _make_record(vpb_vh, vps, vpr_vh, 73, True)
    assert_false(decode_vport_record(r_vpvh[0], r_vpvh[1], 2013, 10, vpt))
    # validate_layer_state_xrecord: bad prefix (642), short row tail (647), bad row group (650)
    var lst_bp = lst.copy()
    lst_bp.items[2].group = 99
    assert_false(validate_layer_state_xrecord(lst_bp))
    var lst_sr = MlTags()
    lst_sr.add_mark(100, "A")
    lst_sr.add_mark(100, "B")
    lst_sr.add_number(91, 1)
    lst_sr.add_text(301, "x")
    lst_sr.add_number(290, 0)
    lst_sr.add_text(302, "y")
    for i in range(7):
        if rg[i] == 330:
            lst_sr.add_ref(330, 5)
        else:
            lst_sr.add_number(rg[i], 0)
    lst_sr.add_number(92, 1)
    lst_sr.add_text(300, "z")
    lst_sr.add_number(999, 0)  # trailing short row (< 7)
    assert_false(validate_layer_state_xrecord(lst_sr))
    var lst_bg = MlTags()
    lst_bg.add_mark(100, "A")
    lst_bg.add_mark(100, "B")
    lst_bg.add_number(91, 1)
    lst_bg.add_text(301, "x")
    lst_bg.add_number(290, 0)
    lst_bg.add_text(302, "y")
    for i in range(7):
        lst_bg.add_number(999 if i == 1 else rg[i], 0)
    assert_false(validate_layer_state_xrecord(lst_bg))
    # layout.mojo: 215/216 (bad vp handle), 211 (vp_count=0), 274/277/279/284/286/287 (vp edge cases), 411/412, 420/425, 433/434, 439/440, 476
    var lr_badvp = _BitBuf()
    lr_badvp.put_handle_abs(10)
    lr_badvp.put_handle_abs(0)
    lr_badvp.put_handle_abs(20)
    lr_badvp.put_handle_abs(30)
    lr_badvp.put_handle_abs(31)
    lr_badvp.put_handle_abs(0)
    lr_badvp.put_handle_abs(0)
    lr_badvp.put_byte(0xF0)  # invalid handle length > remaining -> 215/216
    var l_bvp = _make_record(lb, ls, lr_badvp, 70, True)
    assert_false(Bool(decode_layout(l_bvp[0], l_bvp[1], 2013)))
    # decode_viewport_payload: clip=0 & <32 tail refs
    var vr_min = _BitBuf()
    vr_min.put_handle_abs(10)
    vr_min.put_handle_abs(0)  # clip == 0 (277 false)
    var v_min = _make_record(vb, vs, vr_min, 71, True)
    assert_true(Bool(decode_viewport_payload(v_min[0], v_min[1], 2013)))
    # decode_viewport_payload: invalid visual_style tail handle (286/287)
    var vr_bvs = _BitBuf()
    vr_bvs.put_handle_abs(10)
    vr_bvs.put_handle_abs(0)
    vr_bvs.put_handle_abs(0)
    vr_bvs.put_handle_abs(0)
    vr_bvs.put_handle_abs(0)
    vr_bvs.put_byte(0xF0)
    var v_bvs = _make_record(vb, vs, vr_bvs, 71, True)
    assert_false(Bool(decode_viewport_payload(v_bvs[0], v_bvs[1], 2013)))
    # decode_named_view: valid model view (vmode=1 = bits 0,0,0,1 in MSB-first!), then 411/420/433/439 failures
    for nf2 in range(4):
        var nb2 = _BitBuf()
        var ns2 = _BitBuf()
        var nr2 = _BitBuf()
        nb2.put_bs(0)
        nb2.put_bl(0)
        nb2.put_bit(0)
        nb2.put_bit(0)
        nb2.put_bs(0)
        nr2.put_handle_abs(10)
        nr2.put_handle_abs(60)
        nr2.put_handle_abs(0)
        ns2.put_text("V1")
        nb2.put_bd(10.0)
        nb2.put_bd(20.0)
        _put_raw_f64(nb2, 0.0)
        _put_raw_f64(nb2, 0.0)
        nb2.put_point(0.0, 0.0, 0.0)
        nb2.put_point(0.0, 0.0, 1.0)
        nb2.put_bd(0.0)
        nb2.put_bd(50.0)
        nb2.put_bd(0.0)
        nb2.put_bd(0.0)
        # vmode = 1 -> bits (1, 0, 0, 0) in LSB-first; wait take(4) reads MSB-first -> 0,0,0,1!
        nb2.put_bit(0)
        nb2.put_bit(0)
        nb2.put_bit(0)
        nb2.put_bit(0 if nf2 == 0 else 1)
        nb2.put_byte(0)
        for _ in range(9):
            nb2.put_bit(0)
        nb2.put_bd(0.0)
        nb2.put_bd(0.0)
        nb2.put_bs(0)
        nb2.put_bl(0)
        nb2.put_byte(0)
        nb2.put_bit(0)
        nb2.put_bit(0 if nf2 == 1 else 1)
        nb2.put_point(0.0, 0.0, 0.0)
        nb2.put_point(1.0, 0.0, 0.0)
        nb2.put_point(0.0, 1.0, 0.0)
        nb2.put_bd(0.0)
        nb2.put_bs(0)
        nb2.put_bit(0)
        nr2.put_handle_abs(5 if nf2 == 2 else 0)  # 433/434
        nr2.put_handle_abs(77)
        for ti in range(4):
            nr2.put_handle_abs(5 if (nf2 == 3 and ti == 0) else 0)  # 439/440
        var rn2 = _make_record(nb2, ns2, nr2, 72, True)
        assert_false(decode_named_view(rn2[0], rn2[1], 2013, 0, 10, nt))
    # decode_vport_record with missing=1 (473 false) & 475/476
    var vpb_m1 = _BitBuf()
    vpb_m1.put_bs(0)
    vpb_m1.put_bl(0)
    vpb_m1.put_bit(1)  # missing = 1
    vpb_m1.put_bit(0)
    vpb_m1.put_bs(0)
    var vpr_m1 = _BitBuf()
    vpr_m1.put_handle_abs(10)
    vpr_m1.put_handle_abs(5)  # nonzero -> 475/476
    var r_vpm1 = _make_record(vpb_m1, vps, vpr_m1, 73, True)
    assert_false(decode_vport_record(r_vpm1[0], r_vpm1[1], 2013, 10, vpt))

    # Flip every remaining MC-DC condition in layout.mojo:
    # 1) decode_layout: 191 cond 0 (body.failed), 1 (refs.failed), 2 (strings.failed), 3 (empty name), 5 (vp>10000), 6 (vp>refs)
    for lci in range(6):
        var xl = lb.copy()
        var xs = ls.copy()
        var xr = lr.copy()
        if lci == 0:
            xl = _BitBuf()
            xl.put_bs(0)
            xl.put_bl(0)
            xl.put_bit(1)
            xl.put_bit(0)
        elif lci == 1:
            xr = _BitBuf()
            xr.put_handle_abs(10)
        elif lci == 2:
            xs = _BitBuf()
            xs.put_text("a")
            xs.put_text("b")
            xs.put_text("c")
            xs.put_text("d")
            xs.put_bit(0)
            xs.put_bit(1)
        elif lci == 3:
            xs = _BitBuf()
            xs.put_text("a")
            xs.put_text("b")
            xs.put_text("c")
            xs.put_text("d")
            xs.put_text("")
        elif lci == 4 or lci == 5:
            xl = _BitBuf()
            xl.put_bs(0)
            xl.put_bl(0)
            xl.put_bit(1)
            xl.put_bit(0)
            xl.put_bs(0)
            for _ in range(6):
                xl.put_bd(0.0)
            xl.put_bd(0.0)
            xl.put_bd(0.0)
            xl.put_bs(0)
            xl.put_bs(0)
            xl.put_bs(0)
            xl.put_bd(0.0)
            xl.put_bd(0.0)
            xl.put_bd(0.0)
            xl.put_bd(0.0)
            xl.put_bd(1.0)
            xl.put_bd(1.0)
            xl.put_bs(0)
            xl.put_bd(1.0)
            xl.put_bd(0.0)
            xl.put_bd(0.0)
            for _ in range(3):
                xl.put_bs(0)
            xl.put_bs(1)
            xl.put_bs(0)
            xl.put_point(0.0, 0.0, 0.0)
            _put_xy_raw(xl, 0.0, 0.0)
            _put_xy_raw(xl, 1.0, 1.0)
            xl.put_point(0.0, 0.0, 0.0)
            xl.put_point(0.0, 0.0, 0.0)
            xl.put_point(0.0, 0.0, 0.0)
            xl.put_bd(0.0)
            xl.put_bs(0)
            xl.put_point(0.0, 0.0, 0.0)
            xl.put_point(0.0, 0.0, 0.0)
            xl.put_bl(10001 if lci == 4 else 999)
        var rlc = _make_record(xl, xs, xr, 70, True)
        assert_false(Bool(decode_layout(rlc[0], rlc[1], 2013)))
    # 2) decode_viewport_payload: frozen_count=0 (264 false), strings.failed (276 cond 0), body.failed (258 cond 0), refs.failed (258 cond 1)
    var vb_f0 = _BitBuf()
    vb_f0.put_point(0.0, 0.0, 0.0)
    vb_f0.put_bd(10.0)
    vb_f0.put_bd(10.0)
    vb_f0.put_point(0.0, 0.0, 0.0)
    vb_f0.put_point(0.0, 0.0, 1.0)
    vb_f0.put_bd(0.0)
    vb_f0.put_bd(10.0)
    for _ in range(3):
        vb_f0.put_bd(0.0)
    vb_f0.put_bd(0.0)
    for _ in range(4):
        _put_xy_raw(vb_f0, 0.0, 0.0)
    vb_f0.put_bs(100)
    vb_f0.put_bs(0)
    vb_f0.put_bl(0)  # frozen_count=0
    vb_f0.put_bl(0)
    vb_f0.put_byte(0)
    vb_f0.put_bit(0)
    vb_f0.put_bit(0)
    for _ in range(3):
        vb_f0.put_point(0.0, 0.0, 0.0)
    vb_f0.put_bd(0.0)
    vb_f0.put_bs(0)
    vb_f0.put_bs(0)
    vb_f0.put_bit(0)
    vb_f0.put_byte(0)
    vb_f0.put_bd(0.0)
    vb_f0.put_bd(0.0)
    vb_f0.put_bs(1)
    vb_f0.put_bl(0xC3000001)
    vb_f0.put_byte(0)
    var vr_f0 = _BitBuf()
    vr_f0.put_handle_abs(0)
    var r_vf0 = _make_record(vb_f0, vs, vr_f0, 71, True)
    assert_true(Bool(decode_viewport_payload(r_vf0[0], r_vf0[1], 2013)))
    var r_vs_sf = _make_record(vb_f0, _BitBuf(), vr_f0, 71, True)
    assert_false(Bool(decode_viewport_payload(r_vs_sf[0], r_vs_sf[1], 2013)))
    var vb_bf = _BitBuf()
    vb_bf.put_point(0.0, 0.0, 0.0)
    var r_vbf = _make_record(vb_bf, vs, vr_f0, 71, True)
    assert_false(Bool(decode_viewport_payload(r_vbf[0], r_vbf[1], 2013)))
    var vr_rf = _BitBuf()
    vr_rf.put_byte(0xF0)
    var r_vrf = _make_record(vb_f0, vs, vr_rf, 71, True)
    assert_false(Bool(decode_viewport_payload(r_vrf[0], r_vrf[1], 2013)))
    # 3) validate_sheet_view_xrecord: SCALE len != 3 (298 cond 0), ANIMATION wrong group 96 (306 cond 1)
    var ts4 = ts.copy()
    ts4.add_number(0, 0)
    assert_false(validate_sheet_view_xrecord(ts4, VIEW_SCALE, 1, [10]))
    var ta_b0 = ta.copy()
    ta_b0.items[2].group = 99
    assert_false(validate_sheet_view_xrecord(ta_b0, VIEW_ANIMATION, 1, [10]))
    # 4) decode_named_view: 348 c1/c2, 367 c1, 381 c1/c2, 388 c1, 410 c0/c1
    for nci in range(8):
        var xn = _BitBuf()
        var xs = _BitBuf()
        var xr = _BitBuf()
        xn.put_bs(0)
        xn.put_bl(1 if nci == 0 else 0)  # 348 c1
        xn.put_bit(1 if nci == 1 else 0)  # 348 c2
        xn.put_bit(0)
        xn.put_bs(0)
        xr.put_handle_abs(10)
        xr.put_handle_abs(60)
        xr.put_handle_abs(1 if nci == 2 else 0)  # 367 c1
        if nci == 3:
            xs.put_bit(0)
            xs.put_bit(1)  # 381 c1
        else:
            xs.put_text("V1")
            if nci == 4:
                xs.put_text("EX")  # 381 c2
        xn.put_bd(10.0)
        xn.put_bd(0.0 if nci == 5 else 20.0)  # 388 c1
        _put_raw_f64(xn, 0.0)
        _put_raw_f64(xn, 0.0)
        xn.put_point(0.0, 0.0, 0.0)
        xn.put_point(0.0, 0.0, 1.0)
        xn.put_bd(0.0)
        xn.put_bd(50.0)
        xn.put_bd(0.0)
        xn.put_bd(0.0)
        xn.put_bit(0)
        xn.put_bit(0)
        xn.put_bit(0)
        xn.put_bit(1)
        xn.put_byte(0)
        for _ in range(9):
            xn.put_bit(0)
        xn.put_bd(0.0)
        xn.put_bd(0.0)
        xn.put_bs(0)
        xn.put_bl(0)
        xn.put_byte(1 if nci == 6 else 0)  # 410 c0
        xn.put_bit(1 if nci == 7 else 0)  # 410 c1
        xn.put_bit(1)
        var rnc = _make_record(xn, xs, xr, 72, True)
        assert_false(decode_named_view(rnc[0], rnc[1], 2013, 0, 10, nt))
    # 5) decode_vport_record: 459 c0/c2, 465 c0, 468 c1, 492 c1, 598/610 (ucs_per_vp=0, vs=0), 535 c0..10
    var vp_ok_no_ucs = _BitBuf()
    var vpr_no_vs = _BitBuf()
    vp_ok_no_ucs.put_bs(0)
    vp_ok_no_ucs.put_bl(0)
    vp_ok_no_ucs.put_bit(0)
    vp_ok_no_ucs.put_bit(0)
    vp_ok_no_ucs.put_bs(0)
    vpr_no_vs.put_handle_abs(10)
    vpr_no_vs.put_handle_abs(60)
    vpr_no_vs.put_handle_abs(0)
    vp_ok_no_ucs.put_bd(10.0)
    vp_ok_no_ucs.put_bd(20.0)
    _put_raw_f64(vp_ok_no_ucs, 0.0)
    _put_raw_f64(vp_ok_no_ucs, 0.0)
    vp_ok_no_ucs.put_point(0.0, 0.0, 0.0)
    vp_ok_no_ucs.put_point(0.0, 0.0, 1.0)
    for _ in range(4):
        vp_ok_no_ucs.put_bd(0.0)
    for _ in range(4):
        vp_ok_no_ucs.put_bit(0)
    vp_ok_no_ucs.put_byte(0)
    vp_ok_no_ucs.put_bit(0)
    vp_ok_no_ucs.put_byte(0)
    vp_ok_no_ucs.put_bd(0.0)
    vp_ok_no_ucs.put_bd(0.0)
    _put_cmc(vp_ok_no_ucs, dummy_s, 0xC0000000, 0)
    for _ in range(4):
        _put_raw_f64(vp_ok_no_ucs, 0.0)
    vp_ok_no_ucs.put_bit(0)
    vp_ok_no_ucs.put_bs(100)
    vp_ok_no_ucs.put_bit(0)
    vp_ok_no_ucs.put_bit(0)
    vp_ok_no_ucs.put_bit(0)
    vp_ok_no_ucs.put_bit(0)
    _put_raw_f64(vp_ok_no_ucs, 1.0)
    _put_raw_f64(vp_ok_no_ucs, 1.0)
    vp_ok_no_ucs.put_bit(0)
    vp_ok_no_ucs.put_bit(0)
    vp_ok_no_ucs.put_bs(0)
    vp_ok_no_ucs.put_bd(0.0)
    for _ in range(4):
        _put_raw_f64(vp_ok_no_ucs, 1.0)
    vp_ok_no_ucs.put_bit(0)
    vp_ok_no_ucs.put_bit(0)  # ucs_per_vp = 0 (598 false)
    for _ in range(10):
        vp_ok_no_ucs.put_bd(0.0)
    vp_ok_no_ucs.put_bs(0)
    vp_ok_no_ucs.put_bs(0)
    vp_ok_no_ucs.put_bs(0)
    vpr_no_vs.put_handle_abs(0)
    vpr_no_vs.put_handle_abs(0)  # vs = 0 (610 false)
    vpr_no_vs.put_handle_abs(0)
    vpr_no_vs.put_handle_abs(0)
    vpr_no_vs.put_handle_abs(0)
    var r_ok_nu = _make_record(vp_ok_no_ucs, vps, vpr_no_vs, 73, True)
    assert_true(decode_vport_record(r_ok_nu[0], r_ok_nu[1], 2013, 10, vpt))
    # 459 c0/c2, 465 c0, 468 c1, 492 c1
    var vp_c0 = _BitBuf()
    vp_c0.put_bs(0)
    vp_c0.put_bl(0)
    vp_c0.put_bit(0)
    var r_vpc0 = _make_record(vp_c0, vps, vpr_no_vs, 73, True)
    assert_false(decode_vport_record(r_vpc0[0], r_vpc0[1], 2013, 10, vpt))
    var vp_c2 = _BitBuf()
    vp_c2.put_bs(0)
    vp_c2.put_bl(0)
    vp_c2.put_bit(0)
    vp_c2.put_bit(0)
    vp_c2.put_bs(1)
    var r_vpc2 = _make_record(vp_c2, vps, vpr_no_vs, 73, True)
    assert_false(decode_vport_record(r_vpc2[0], r_vpc2[1], 2013, 10, vpt))
    var vpr_rf_vp = _BitBuf()
    vpr_rf_vp.put_handle_abs(10)
    vpr_rf_vp.put_byte(0xF0)
    var r_vprf = _make_record(vp_ok_no_ucs, vps, vpr_rf_vp, 73, True)
    assert_false(decode_vport_record(r_vprf[0], r_vprf[1], 2013, 10, vpt))
    var vps_sf = _BitBuf()
    vps_sf.put_bit(0)
    vps_sf.put_bit(1)
    var r_vpsf = _make_record(vp_ok_no_ucs, vps_sf, vpr_no_vs, 73, True)
    assert_false(decode_vport_record(r_vpsf[0], r_vpsf[1], 2013, 10, vpt))
    var vp_bcmc = _BitBuf()
    vp_bcmc.put_bs(0)
    vp_bcmc.put_bl(0)
    vp_bcmc.put_bit(0)
    vp_bcmc.put_bit(0)
    vp_bcmc.put_bs(0)
    vp_bcmc.put_bd(10.0)
    vp_bcmc.put_bd(20.0)
    _put_raw_f64(vp_bcmc, 0.0)
    _put_raw_f64(vp_bcmc, 0.0)
    vp_bcmc.put_point(0.0, 0.0, 0.0)
    vp_bcmc.put_point(0.0, 0.0, 1.0)
    for _ in range(4):
        vp_bcmc.put_bd(0.0)
    for _ in range(4):
        vp_bcmc.put_bit(0)
    vp_bcmc.put_byte(0)
    vp_bcmc.put_bit(0)
    vp_bcmc.put_byte(0)
    vp_bcmc.put_bd(0.0)
    vp_bcmc.put_bd(0.0)
    _put_cmc(vp_bcmc, dummy_s, 0x99000000, 0)  # bad cmc -> 492 c1
    var r_vpbcmc = _make_record(vp_bcmc, vps, vpr_no_vs, 73, True)
    assert_false(decode_vport_record(r_vpbcmc[0], r_vpbcmc[1], 2013, 10, vpt))
    # 535 c0..10 (except c4 already covered)
    for vci in range(10):
        var xv = vp_ok_no_ucs.copy()
        var xs = vps.copy()
        var xr = vpr_no_vs.copy()
        if vci == 0:
            xv.put_bit(0)
        elif vci == 1:
            xs.put_text("EXTRA")
        elif vci == 2:
            xr = _BitBuf()
            xr.put_handle_abs(10)
            xr.put_handle_abs(60)
            xr.put_handle_abs(0)
        elif vci == 3 or vci == 4:
            xv = _BitBuf()
            xv.put_bs(0)
            xv.put_bl(0)
            xv.put_bit(0)
            xv.put_bit(0)
            xv.put_bs(0)
            xv.put_bd(0.0 if vci == 3 else 10.0)
            xv.put_bd(10.0 if vci == 3 else 0.0)
            _put_raw_f64(xv, 0.0)
            _put_raw_f64(xv, 0.0)
            xv.put_point(0.0, 0.0, 0.0)
            xv.put_point(0.0, 0.0, 1.0)
            for _ in range(4):
                xv.put_bd(0.0)
            for _ in range(4):
                xv.put_bit(0)
            xv.put_byte(0)
            xv.put_bit(0)
            xv.put_byte(0)
            xv.put_bd(0.0)
            xv.put_bd(0.0)
            _put_cmc(xv, dummy_s, 0xC0000000, 0)
            for _ in range(4):
                _put_raw_f64(xv, 0.0)
            xv.put_bit(0)
            xv.put_bs(100)
            xv.put_bit(0)
            xv.put_bit(0)
            xv.put_bit(0)
            xv.put_bit(0)
            _put_raw_f64(xv, 1.0)
            _put_raw_f64(xv, 1.0)
            xv.put_bit(0)
            xv.put_bit(0)
            xv.put_bs(0)
            xv.put_bd(0.0)
            for _ in range(4):
                _put_raw_f64(xv, 1.0)
            xv.put_bit(0)
            xv.put_bit(0)
            for _ in range(10):
                xv.put_bd(0.0)
            xv.put_bs(0)
            xv.put_bs(0)
            xv.put_bs(0)
        elif vci >= 5 and vci <= 8:
            xr = _BitBuf()
            xr.put_handle_abs(10)
            xr.put_handle_abs(60)
            xr.put_handle_abs(0)
            xr.put_handle_abs(5 if vci == 5 else 0)  # bg
            xr.put_handle_abs(0)
            xr.put_handle_abs(5 if vci == 6 else 0)  # sun
            xr.put_handle_abs(5 if vci == 7 else 0)  # named_ucs
            xr.put_handle_abs(5 if vci == 8 else 0)  # base_ucs
        else:
            # vci == 9: body.failed (535 c0) via invalid bd at end (put_bit 1,1 before tail)
            xv = _BitBuf()
            xv.put_bs(0)
            xv.put_bl(0)
            xv.put_bit(0)
            xv.put_bit(0)
            xv.put_bs(0)
            xv.put_bd(10.0)
            xv.put_bd(20.0)
            _put_raw_f64(xv, 0.0)
            _put_raw_f64(xv, 0.0)
            xv.put_point(0.0, 0.0, 0.0)
            xv.put_point(0.0, 0.0, 1.0)
            for _ in range(4):
                xv.put_bd(0.0)
            for _ in range(4):
                xv.put_bit(0)
            xv.put_byte(0)
            xv.put_bit(0)
            xv.put_byte(0)
            xv.put_bd(0.0)
            xv.put_bd(0.0)
            _put_cmc(xv, dummy_s, 0xC0000000, 0)
            for _ in range(4):
                _put_raw_f64(xv, 0.0)
            xv.put_bit(0)
        var rvc = _make_record(xv, xs, xr, 73, True)
        assert_false(decode_vport_record(rvc[0], rvc[1], 2013, 10, vpt))

    # Close final layout.mojo branches: 201, 301, 354, 426, 457, 643, 649
    # 201: decode_layout with vp_count = 0
    var lb_vp0 = _BitBuf()
    lb_vp0.put_bs(0)
    lb_vp0.put_bl(0)
    lb_vp0.put_bit(1)
    lb_vp0.put_bit(0)
    lb_vp0.put_bs(0)
    for _ in range(6):
        lb_vp0.put_bd(0.0)
    lb_vp0.put_bd(0.0)
    lb_vp0.put_bd(0.0)
    lb_vp0.put_bs(0)
    lb_vp0.put_bs(0)
    lb_vp0.put_bs(0)
    lb_vp0.put_bd(0.0)
    lb_vp0.put_bd(0.0)
    lb_vp0.put_bd(0.0)
    lb_vp0.put_bd(0.0)
    lb_vp0.put_bd(1.0)
    lb_vp0.put_bd(1.0)
    lb_vp0.put_bs(0)
    lb_vp0.put_bd(1.0)
    lb_vp0.put_bd(0.0)
    lb_vp0.put_bd(0.0)
    for _ in range(3):
        lb_vp0.put_bs(0)
    lb_vp0.put_bs(1)
    lb_vp0.put_bs(0)
    lb_vp0.put_point(0.0, 0.0, 0.0)
    _put_xy_raw(lb_vp0, 0.0, 0.0)
    _put_xy_raw(lb_vp0, 1.0, 1.0)
    lb_vp0.put_point(0.0, 0.0, 0.0)
    lb_vp0.put_point(0.0, 0.0, 0.0)
    lb_vp0.put_point(0.0, 0.0, 0.0)
    lb_vp0.put_bd(0.0)
    lb_vp0.put_bs(0)
    lb_vp0.put_point(0.0, 0.0, 0.0)
    lb_vp0.put_point(0.0, 0.0, 0.0)
    lb_vp0.put_bl(0)
    var lr_vp0 = _BitBuf()
    lr_vp0.put_handle_abs(10)
    lr_vp0.put_handle_abs(0)
    lr_vp0.put_handle_abs(20)
    lr_vp0.put_handle_abs(30)
    lr_vp0.put_handle_abs(31)
    lr_vp0.put_handle_abs(0)
    lr_vp0.put_handle_abs(0)
    var r_lvp0 = _make_record(lb_vp0, ls, lr_vp0, 70, True)
    assert_true(Bool(decode_layout(r_lvp0[0], r_lvp0[1], 2013)))

    # 301: validate_sheet_view_xrecord with empty valid_scales
    var sv_es = MlTags()
    sv_es.add_mark(100, "A")
    sv_es.add_mark(100, "B")
    sv_es.add_ref(340, 1)
    assert_false(validate_sheet_view_xrecord(sv_es, VIEW_SCALE, 1, List[Int]()))

    # 354 & 426: decode_named_view with version=2010 and visual_style=0
    var nb_2010 = _BitBuf()
    var ns_2010 = _BitBuf()
    var nr_2010 = _BitBuf()
    nb_2010.put_bs(0)
    nb_2010.put_bl(0)
    nb_2010.put_bit(0)
    nb_2010.put_bs(0)
    nr_2010.put_handle_abs(10)
    nr_2010.put_handle_abs(60)
    nr_2010.put_handle_abs(0)
    ns_2010.put_text("V2")
    nb_2010.put_bd(10.0)
    nb_2010.put_bd(20.0)
    _put_raw_f64(nb_2010, 0.0)
    _put_raw_f64(nb_2010, 0.0)
    nb_2010.put_point(0.0, 0.0, 0.0)
    nb_2010.put_point(0.0, 0.0, 1.0)
    nb_2010.put_bd(0.0)
    nb_2010.put_bd(50.0)
    nb_2010.put_bd(0.0)
    nb_2010.put_bd(0.0)
    nb_2010.put_bit(0)
    nb_2010.put_bit(0)
    nb_2010.put_bit(0)
    nb_2010.put_bit(1)
    nb_2010.put_byte(0)
    for _ in range(9):
        nb_2010.put_bit(0)
    nb_2010.put_bd(0.0)
    nb_2010.put_bd(0.0)
    nb_2010.put_bs(0)
    nb_2010.put_bl(0)
    nb_2010.put_byte(0)
    nb_2010.put_bit(0)
    nb_2010.put_bit(1)
    nb_2010.put_point(0.0, 0.0, 0.0)
    nb_2010.put_point(1.0, 0.0, 0.0)
    nb_2010.put_point(0.0, 1.0, 0.0)
    nb_2010.put_bd(0.0)
    nb_2010.put_bs(0)
    nb_2010.put_bit(0)
    nr_2010.put_handle_abs(0)
    nr_2010.put_handle_abs(0)  # visual_style = 0 (426 false)
    for _ in range(4):
        nr_2010.put_handle_abs(0)
    var rn_2010 = _make_record(nb_2010, ns_2010, nr_2010, 72, True)
    assert_true(decode_named_view(rn_2010[0], rn_2010[1], 2010, 0, 10, nt))

    # 457: decode_vport_record with version=2010
    var vpb_2010 = _BitBuf()
    vpb_2010.put_bs(0)
    vpb_2010.put_bl(0)
    vpb_2010.put_bit(1)
    vpb_2010.put_bs(0)
    var vpr_2010 = _BitBuf()
    vpr_2010.put_handle_abs(10)
    vpr_2010.put_handle_abs(5)
    var r_vp2010 = _make_record(vpb_2010, vps, vpr_2010, 73, True)
    assert_false(decode_vport_record(r_vp2010[0], r_vp2010[1], 2010, 10, vpt))

    # 643, 649: validate_layer_state_xrecord with 2 distinct handles + trailing 92 + 92/999
    var lst2 = MlTags()
    lst2.add_mark(100, "A")
    lst2.add_mark(100, "B")
    lst2.add_number(91, 1)
    lst2.add_text(301, "x")
    lst2.add_number(290, 0)
    lst2.add_text(302, "y")
    for i in range(7):
        if rg[i] == 330:
            lst2.add_ref(330, 5)
        else:
            lst2.add_number(rg[i], 0)
    lst2.add_number(92, 1)
    lst2.add_number(999, 0)  # 649 cond 1 false (92 not followed by 300)
    assert_false(validate_layer_state_xrecord(lst2))
    var lst3 = MlTags()
    lst3.add_mark(100, "A")
    lst3.add_mark(100, "B")
    lst3.add_number(91, 1)
    lst3.add_text(301, "x")
    lst3.add_number(290, 0)
    lst3.add_text(302, "y")
    for row in range(2):
        for i in range(7):
            if rg[i] == 330:
                lst3.add_ref(330, 5 + row)
            else:
                lst3.add_number(rg[i], 0)
    lst3.add_number(92, 1)  # 649 cond 0 false (92 at very end)
    assert_true(validate_layer_state_xrecord(lst3))


def _put_be16(mut buf: List[UInt8], v: Int):
    buf.append(UInt8((v >> 8) & 0xFF))
    buf.append(UInt8(v & 0xFF))


def _put_be32(mut buf: List[UInt8], v: Int):
    buf.append(UInt8((v >> 24) & 0xFF))
    buf.append(UInt8((v >> 16) & 0xFF))
    buf.append(UInt8((v >> 8) & 0xFF))
    buf.append(UInt8(v & 0xFF))


def _build_test_ttf(
    long_loca: Bool = False,
    include_fmt4: Bool = True,
    cap_top: Int = 700,
    bad_left_right: Bool = False,
    use_range_offset: Bool = False,
    unicode_platform: Bool = False,
    tiny_glyf: Bool = False,
    bad_loca_order: Bool = False,
    extra_glyph_skip: Bool = False,
    zero_range_glyph: Bool = False,
    bad_g_rel: Bool = False,
    cmap_subtable_ver: Int = 4,
    cmap_subtable_len: Int = -1,
    glyph_count: Int = 4,
    metric_count: Int = 2,
    head_len: Int = 54,
    hhea_len: Int = 36,
    maxp_len: Int = 6,
    empty_glyf: Bool = False,
    long_loca_flag: Int = -1,
    cmap_count_override: Int = -1,
    cmap_off_override: Int = -1,
    seg_count_override: Int = -1,
    table_oob: Bool = False,
    omit_cmap: Bool = False,
) -> List[UInt8]:
    # Build individual sfnt tables:
    var cmap = List[UInt8]()
    _put_be16(cmap, 0)
    var n_sub = 1 if include_fmt4 else 0
    if unicode_platform and include_fmt4:
        n_sub = 2
    if cmap_count_override >= 0:
        n_sub = cmap_count_override
    _put_be16(cmap, n_sub)
    if include_fmt4 and cmap_count_override < 0:
        var sub_off = 4 + 8 * n_sub
        if cmap_off_override >= 0:
            sub_off = cmap_off_override
        if unicode_platform:
            _put_be16(cmap, 0)  # platform 0 (rank 1)
            _put_be16(cmap, 3)
            _put_be32(cmap, sub_off)
            _put_be16(cmap, 3)  # platform 3,1 (rank 2 -> replaces rank 1)
            _put_be16(cmap, 1)
            _put_be32(cmap, sub_off)
        else:
            _put_be16(cmap, 3)
            _put_be16(cmap, 1)
            _put_be32(cmap, sub_off)
        # Format 4 subtable: segCount = 2 ('H'=72 -> glyph 1, 'A'=65 -> glyph 2, 0xFFFF -> 0)
        # Also ' ' (32) -> glyph 3 (empty glyf)
        var fmt4 = List[UInt8]()
        var segs = 3
        if use_range_offset:
            segs = 4
        var seg_x2 = segs * 2
        if seg_count_override >= 0:
            seg_x2 = seg_count_override
        var base_len = 16 + segs * 8 + (4 if use_range_offset else 0)
        var declared_len = (
            base_len if cmap_subtable_len < 0 else cmap_subtable_len
        )
        _put_be16(fmt4, cmap_subtable_ver)
        _put_be16(fmt4, declared_len)
        _put_be16(fmt4, 0)
        _put_be16(fmt4, seg_x2)
        _put_be16(fmt4, 2)
        _put_be16(fmt4, 1)
        _put_be16(fmt4, 0)
        # endCode
        _put_be16(fmt4, 32)  # space -> glyph 3
        _put_be16(fmt4, 65)  # 'A' -> glyph 2
        _put_be16(fmt4, 72)  # 'H' -> glyph 1
        if use_range_offset:
            _put_be16(fmt4, 0xFFFF)
        # reservedPad
        _put_be16(fmt4, 0)
        # startCode
        _put_be16(fmt4, 32)
        _put_be16(fmt4, 65)
        _put_be16(fmt4, 72)
        if use_range_offset:
            _put_be16(fmt4, 0xFFFF)
        # idDelta
        _put_be16(fmt4, (3 - 32) & 0xFFFF)
        _put_be16(fmt4, (2 - 65) & 0xFFFF if not use_range_offset else 0)
        _put_be16(fmt4, (1 - 72) & 0xFFFF)
        if use_range_offset:
            _put_be16(fmt4, 1)
        # idRangeOffset
        _put_be16(fmt4, 0)
        if use_range_offset:
            var ro = 6 if not bad_g_rel else 200
            _put_be16(fmt4, ro)  # points into glyphIdArray below
        else:
            _put_be16(fmt4, 0)
        _put_be16(fmt4, 0)
        if use_range_offset:
            _put_be16(fmt4, 0)
            _put_be16(
                fmt4, 0 if zero_range_glyph else 2
            )  # glyphIdArray[0] for 'A'
            _put_be16(fmt4, 0)
        for i in range(len(fmt4)):
            cmap.append(fmt4[i])

    var head = List[UInt8]()
    for _ in range(head_len):
        head.append(0)
    if head_len >= 52:
        var lf = long_loca_flag if long_loca_flag >= 0 else (
            1 if long_loca else 0
        )
        head[50] = UInt8((lf >> 8) & 0xFF)
        head[51] = UInt8(lf & 0xFF)

    var hhea = List[UInt8]()
    for _ in range(hhea_len):
        hhea.append(0)
    if hhea_len >= 36:
        hhea[34] = UInt8((metric_count >> 8) & 0xFF)
        hhea[35] = UInt8(metric_count & 0xFF)

    var maxp = List[UInt8]()
    for _ in range(maxp_len):
        maxp.append(0)
    if maxp_len >= 6:
        maxp[4] = UInt8((glyph_count >> 8) & 0xFF)
        maxp[5] = UInt8(glyph_count & 0xFF)

    var hmtx = List[UInt8]()
    for i in range(max(metric_count, 1)):
        _put_be16(hmtx, 500 + i * 50)
        _put_be16(hmtx, 20)

    # Glyf: glyph 0 (empty), glyph 1 ('H', 10 bytes), glyph 2 ('A', 10 bytes), glyph 3 (space, empty)
    var glyf = List[UInt8]()
    if not empty_glyf:
        # glyph 1 ('H'): xMin=50, yMin=0, xMax=450, yMax=cap_top
        _put_be16(glyf, 1)
        _put_be16(glyf, 500 if bad_left_right else 50)
        _put_be16(glyf, 0)
        _put_be16(glyf, 450)
        _put_be16(glyf, cap_top)
        # glyph 2 ('A'): xMin=10, yMin=0, xMax=400, yMax=650 (or 4 bytes if tiny_glyf)
        _put_be16(glyf, 1)
        _put_be16(glyf, 10)
        if not tiny_glyf:
            _put_be16(glyf, 0)
            _put_be16(glyf, 400)
            _put_be16(glyf, 650)

    var g2_end = 14 if tiny_glyf else 20
    var offsets: List[Int] = [0, 0, 10, g2_end, g2_end]
    if bad_loca_order:
        offsets = [0, 0, 10, 4, g2_end]
    if extra_glyph_skip:
        offsets = [0, 0, 10, 999, 999]
    var loca = List[UInt8]()
    for i in range(len(offsets)):
        if long_loca:
            _put_be32(loca, offsets[i])
        else:
            _put_be16(loca, offsets[i] // 2)

    var tags: List[String] = []
    var tables = List[List[UInt8]]()
    if not omit_cmap:
        tags.append("cmap")
        tables.append(cmap^)
    tags.append("head")
    tables.append(head^)
    tags.append("hhea")
    tables.append(hhea^)
    tags.append("maxp")
    tables.append(maxp^)
    tags.append("hmtx")
    tables.append(hmtx^)
    tags.append("loca")
    tables.append(loca^)
    tags.append("glyf")
    tables.append(glyf^)

    var out = List[UInt8]()
    _put_be32(out, 0x00010000)
    _put_be16(out, len(tags))
    _put_be16(out, 0)
    _put_be16(out, 0)
    _put_be16(out, 0)
    var cur = 12 + 16 * len(tags)
    for i in range(len(tags)):
        var tb = tags[i].as_bytes()
        for k in range(4):
            out.append(tb[k])
        _put_be32(out, 0)
        _put_be32(out, cur + (9999 if (table_oob and i == 0) else 0))
        _put_be32(out, len(tables[i]))
        cur += len(tables[i])
    for i in range(len(tags)):
        for k in range(len(tables[i])):
            out.append(tables[i][k])
    return out^


def _put_modeldoc_prefix(
    mut b: _BitBuf,
    mut s: _BitBuf,
    mut r: _BitBuf,
    ver: Int,
    owner: Int,
    reacts: Int = 0,
    missing: Int = 1,
    base_ver: Int = 0,
    is_mod: Int = 0,
    base_flags: Int = 0,
    name: String = "Style1",
    desc: String = "Desc1",
):
    b.put_bs(0)
    b.put_bl(reacts)
    b.put_bit(missing)
    if ver >= 2013:
        b.put_bit(0)
    r.put_handle_abs(owner)
    if reacts != 0:
        r.put_handle_abs(owner)
    if missing == 0:
        r.put_handle_abs(owner + 1)
    b.put_bs(base_ver)
    b.put_bit(is_mod)
    if ver >= 2018:
        b.put_bl(base_flags)
    s.put_text(name)
    if ver >= 2018:
        s.put_text(desc)


def _put_detail_body(
    mut b: _BitBuf,
    mut s: _BitBuf,
    mut r: _BitBuf,
    dv_ver: Int = 0,
    bad_cmc_at: Int = -1,
):
    b.put_bs(dv_ver)
    b.put_bl(0)
    _put_cmc(b, s, 0xC0000000, 4 if bad_cmc_at == 0 else 0)
    b.put_bd(2.5)
    b.put_bd(1.0)
    b.put_byte(0)
    _put_cmc(b, s, 0xC0000000, 4 if bad_cmc_at == 1 else 0)
    b.put_bd(3.0)
    b.put_bl(0)
    _put_cmc(b, s, 0xC0000000, 4 if bad_cmc_at == 2 else 0)
    _put_cmc(b, s, 0xC0000000, 4 if bad_cmc_at == 3 else 0)
    b.put_bd(2.0)
    b.put_bl(0)
    b.put_bd(1.0)
    b.put_bl(0)
    b.put_bl(0)
    _put_cmc(b, s, 0xC0000000, 4 if bad_cmc_at == 4 else 0)
    b.put_bl(0)
    _put_cmc(b, s, 0xC0000000, 4 if bad_cmc_at == 5 else 0)
    b.put_byte(0)
    s.put_text("A")
    s.put_text("PAT")
    for _ in range(6):
        r.put_handle_abs(5)


def _put_section_body(
    mut b: _BitBuf,
    mut s: _BitBuf,
    mut r: _BitBuf,
    sv_ver: Int = 0,
    n_ang: Int = 1,
    bad_cmc_at: Int = -1,
):
    b.put_bs(sv_ver)
    b.put_bl(0)
    _put_cmc(b, s, 0xC0000000, 4 if bad_cmc_at == 0 else 0)
    b.put_bd(2.5)
    _put_cmc(b, s, 0xC0000000, 4 if bad_cmc_at == 1 else 0)
    b.put_bd(3.0)
    b.put_bd(1.0)
    b.put_bl(0)
    _put_cmc(b, s, 0xC0000000, 4 if bad_cmc_at == 2 else 0)
    b.put_bl(0)
    _put_cmc(b, s, 0xC0000000, 4 if bad_cmc_at == 3 else 0)
    b.put_bd(1.0)
    b.put_bd(1.0)
    _put_cmc(b, s, 0xC0000000, 4 if bad_cmc_at == 4 else 0)
    b.put_bd(2.0)
    b.put_bl(0)
    b.put_bd(1.0)
    b.put_bl(0)
    _put_cmc(b, s, 0xC0000000, 4 if bad_cmc_at == 5 else 0)
    _put_cmc(b, s, 0xC0000000, 4 if bad_cmc_at == 6 else 0)
    b.put_bd(1.0)
    b.put_bl(0)
    b.put_bit(0)
    b.put_bit(1)
    b.put_bl(0)
    b.put_bd(1.0)
    b.put_bl(0)
    b.put_bd(1.0)
    b.put_bl(n_ang)
    for _ in range(n_ang):
        b.put_bd(45.0)
    s.put_text("ex")
    s.put_text("lbl")
    s.put_text("ANSI31")
    for _ in range(6):
        r.put_handle_abs(5)


def test_annotation_ext_full_coverage() raises:
    var tags = MlTags()
    # 1) decode_detailviewstyle across versions 2010/2013/2018 + prefix & body/string/ref failures
    for vi in range(3):
        var ver = 2010 if vi == 0 else (2013 if vi == 1 else 2018)
        var b = _BitBuf()
        var s = _BitBuf()
        var r = _BitBuf()
        _put_modeldoc_prefix(
            b,
            s,
            r,
            ver,
            10,
            reacts=1 if vi == 2 else 0,
            missing=0 if vi == 1 else 1,
        )
        _put_detail_body(b, s, r)
        var rec = _make_record(b, s, r, 70, True)
        tags.clear()
        assert_true(decode_detailviewstyle(rec[0], rec[1], ver, 10, tags))

    # _read_modeldoc_prefix failure matrix
    for pf in range(8):
        var b = _BitBuf()
        var s = _BitBuf()
        var r = _BitBuf()
        if pf == 0:
            # no strings -> strings.failed
            var rec0 = _make_record(b, s, r, 70, False)
            assert_false(
                decode_detailviewstyle(rec0[0], rec0[1], 2013, 10, tags)
            )
            continue
        elif pf == 1:
            # bad xdata
            b.put_bs(99)
        elif pf == 2:
            _put_modeldoc_prefix(b, s, r, 2013, 10, reacts=2)
        elif pf == 3:
            _put_modeldoc_prefix(b, s, r, 2013, 99)
        elif pf == 4:
            _put_modeldoc_prefix(b, s, r, 2013, 10, reacts=1)
            r = _BitBuf()
            r.put_handle_abs(10)
            r.put_handle_abs(99)
        elif pf == 5:
            _put_modeldoc_prefix(b, s, r, 2013, 10, missing=0)
            r = _BitBuf()
            r.put_handle_abs(10)
            r.put_byte(0xF0)
        elif pf == 6:
            _put_modeldoc_prefix(b, s, r, 2013, 10, base_ver=1)
        else:
            _put_modeldoc_prefix(b, s, r, 2018, 10)
            s = _BitBuf()  # missing desc -> strings.failed
        var rec = _make_record(b, s, r, 70, True)
        assert_false(
            decode_detailviewstyle(
                rec[0], rec[1], 2018 if pf == 7 else 2013, 10, tags
            )
        )

    # body.failed in _read_modeldoc_prefix (72 c0 & 88 c0)
    var b_bf1 = _BitBuf()
    b_bf1.put_bs(0)
    b_bf1.put_bl(0)
    var r_bf1 = _BitBuf()
    r_bf1.put_handle_abs(10)
    var rec_bf1 = _make_record(b_bf1, _BitBuf(), r_bf1, 70, True)
    assert_false(decode_detailviewstyle(rec_bf1[0], rec_bf1[1], 2013, 10, tags))
    var b_bf2 = _BitBuf()
    b_bf2.put_bs(0)
    b_bf2.put_bl(0)
    b_bf2.put_bit(1)
    b_bf2.put_bit(0)
    var rec_bf2 = _make_record(b_bf2, _BitBuf(), r_bf1, 70, True)
    assert_false(decode_detailviewstyle(rec_bf2[0], rec_bf2[1], 2013, 10, tags))

    # detailviewstyle failures: dv_ver!=0, bad cmc 0..5, extra body/str/ref, bad body/str/ref
    for df in range(13):
        var b = _BitBuf()
        var s = _BitBuf()
        var r = _BitBuf()
        _put_modeldoc_prefix(b, s, r, 2013, 10)
        if df == 0:
            _put_detail_body(b, s, r, dv_ver=1)
        elif df <= 6:
            _put_detail_body(b, s, r, bad_cmc_at=df - 1)
        elif df == 7:
            _put_detail_body(b, s, r)
            b.put_bit(0)
        elif df == 8:
            _put_detail_body(b, s, r)
            s.put_text("extra")
        elif df == 9:
            _put_detail_body(b, s, r)
            r.put_handle_abs(1)
        elif df == 10:
            b.put_bs(0)  # body.failed at 125
        elif df == 11:
            _put_detail_body(b, s, r)
            s = _BitBuf()  # strings.failed
            s.put_text("Style1")
        else:
            _put_detail_body(b, s, r)
            r = _BitBuf()
            r.put_handle_abs(10)
            r.put_byte(0xF0)  # refs.failed
        var rec = _make_record(b, s, r, 70, True)
        assert_false(decode_detailviewstyle(rec[0], rec[1], 2013, 10, tags))

    # detailviewstyle body.failed before each CMC check (133, 142, 153, 159)
    for bcf in range(4):
        var b = _BitBuf()
        var s = _BitBuf()
        var r = _BitBuf()
        _put_modeldoc_prefix(b, s, r, 2013, 10)
        b.put_bs(0)
        b.put_bl(0)
        _put_cmc(b, s, 0xC0000000, 0)
        if bcf == 0:
            b.put_bd(2.5)
            # missing id_off/id_place? Trigger failed via truncated bd (1,1) -> wait put_bit(1,1) is valid 0? No, bd code 00 + 2 bits -> fail!
            b.put_bit(0)
            b.put_bit(0)
            b.put_byte(0)
        elif bcf >= 1:
            b.put_bd(2.5)
            b.put_bd(1.0)
            b.put_byte(0)
            _put_cmc(b, s, 0xC0000000, 0)
            if bcf == 1:
                b.put_bit(0)
                b.put_bit(0)
                b.put_byte(0)
            else:
                b.put_bd(3.0)
                b.put_bl(0)
                _put_cmc(b, s, 0xC0000000, 0)
                _put_cmc(b, s, 0xC0000000, 0)
                if bcf == 2:
                    b.put_bit(0)
                    b.put_bit(0)
                    b.put_byte(0)
                else:
                    b.put_bd(2.0)
                    b.put_bl(0)
                    b.put_bd(1.0)
                    b.put_bl(0)
                    b.put_bl(0)
                    _put_cmc(b, s, 0xC0000000, 0)
                    b.put_bit(0)
                    b.put_bit(0)
                    b.put_byte(0)
        var rec = _make_record(b, s, r, 70, True)
        assert_false(decode_detailviewstyle(rec[0], rec[1], 2013, 10, tags))

    # 2) decode_sectionviewstyle: valid (n_ang=0 and n_ang=2) + prefix/body/cmc/n_ang/tail failures
    for ni in range(2):
        var b = _BitBuf()
        var s = _BitBuf()
        var r = _BitBuf()
        _put_modeldoc_prefix(b, s, r, 2013, 10)
        _put_section_body(b, s, r, n_ang=0 if ni == 0 else 2)
        var rec = _make_record(b, s, r, 70, True)
        tags.clear()
        assert_true(decode_sectionviewstyle(rec[0], rec[1], 2013, 10, tags))
    # prefix fail
    var sb_pf = _BitBuf()
    var rec_spf = _make_record(sb_pf, _BitBuf(), _BitBuf(), 70, False)
    assert_false(
        decode_sectionviewstyle(rec_spf[0], rec_spf[1], 2013, 10, tags)
    )
    # body failure matrix for sectionviewstyle
    for sf in range(15):
        var b = _BitBuf()
        var s = _BitBuf()
        var r = _BitBuf()
        _put_modeldoc_prefix(b, s, r, 2013, 10)
        if sf == 0:
            _put_section_body(b, s, r, sv_ver=1)
        elif sf <= 7:
            _put_section_body(b, s, r, bad_cmc_at=sf - 1)
        elif sf == 8:
            _put_section_body(b, s, r, n_ang=1025)
        elif sf == 9:
            _put_section_body(b, s, r, n_ang=0)
            b.put_bit(0)
        elif sf == 10:
            _put_section_body(b, s, r, n_ang=0)
            s.put_text("x")
        elif sf == 11:
            _put_section_body(b, s, r, n_ang=0)
            r.put_handle_abs(1)
        elif sf == 12:
            b.put_bs(0)
        elif sf == 13:
            _put_section_body(b, s, r, n_ang=0)
            s = _BitBuf()
            s.put_text("Style1")
        else:
            _put_section_body(b, s, r, n_ang=0)
            r = _BitBuf()
            r.put_handle_abs(10)
            r.put_byte(0xF0)
        var rec = _make_record(b, s, r, 70, True)
        assert_false(decode_sectionviewstyle(rec[0], rec[1], 2013, 10, tags))
    # sectionviewstyle n_ang > remaining bits
    var b_na = _BitBuf()
    var s_na = _BitBuf()
    var r_na = _BitBuf()
    _put_modeldoc_prefix(b_na, s_na, r_na, 2013, 10)
    b_na.put_bs(0)
    b_na.put_bl(0)
    _put_cmc(b_na, s_na, 0xC0000000, 0)
    b_na.put_bd(2.5)
    _put_cmc(b_na, s_na, 0xC0000000, 0)
    b_na.put_bd(3.0)
    b_na.put_bd(1.0)
    b_na.put_bl(0)
    _put_cmc(b_na, s_na, 0xC0000000, 0)
    b_na.put_bl(0)
    _put_cmc(b_na, s_na, 0xC0000000, 0)
    b_na.put_bd(1.0)
    b_na.put_bd(1.0)
    _put_cmc(b_na, s_na, 0xC0000000, 0)
    b_na.put_bd(2.0)
    b_na.put_bl(0)
    b_na.put_bd(1.0)
    b_na.put_bl(0)
    _put_cmc(b_na, s_na, 0xC0000000, 0)
    _put_cmc(b_na, s_na, 0xC0000000, 0)
    b_na.put_bd(1.0)
    b_na.put_bl(0)
    b_na.put_bit(0)
    b_na.put_bit(1)
    b_na.put_bl(0)
    b_na.put_bd(1.0)
    b_na.put_bl(0)
    b_na.put_bd(1.0)
    b_na.put_bl(5)  # 5 > 0 remaining pairs
    var rec_na = _make_record(b_na, s_na, r_na, 70, True)
    assert_false(decode_sectionviewstyle(rec_na[0], rec_na[1], 2013, 10, tags))

    # 3) append_solid_history_hex_chunks: 0 bytes and 130 bytes
    tags.clear()
    append_solid_history_hex_chunks(tags, List[UInt8]())
    assert_equal(len(tags.items), 0)
    var chunk130 = List[UInt8]()
    for i in range(130):
        chunk130.append(UInt8(i & 0xFF))
    append_solid_history_hex_chunks(tags, chunk130)
    assert_equal(len(tags.items), 2)

    # 4) decode_sh_history: empty body, valid, reacts, bad owner, body fail, extra body, refs fail, extra ref, graph=0
    var gh = 0
    var empty_rec = ObjectRecord()
    empty_rec.body = BitCursor(0, 0, 0, False)
    assert_false(
        decode_sh_history(List[UInt8](), empty_rec, 2013, 10, tags, gh)
    )
    for hf in range(7):
        var b = _BitBuf()
        var r = _BitBuf()
        b.put_bs(0)
        b.put_bl(1 if hf == 1 else 0)
        b.put_bit(1)
        b.put_bit(0)
        r.put_handle_abs(99 if hf == 2 else 10)
        if hf == 1:
            r.put_handle_abs(10)
        b.put_bl(1)
        b.put_bl(2)
        b.put_bl(3)
        b.put_bit(1)
        b.put_bit(0)
        if hf == 3:
            b.put_bit(0)  # extra body bit
        elif hf == 4:
            b = _BitBuf()
            b.put_bs(0)
            b.put_bl(0)
            b.put_bit(1)
            b.put_bit(0)
            b.put_bl(1)
        if hf == 5:
            r.put_handle_abs(20)
            r.put_handle_abs(1)  # extra ref
        elif hf == 6:
            r.put_handle_abs(0)  # graph=0
        else:
            r.put_handle_abs(20)
        b.put_bit(0)
        var rec = _make_record(b, _BitBuf(), r, 70, False)
        tags.clear()
        if hf == 0:
            assert_true(decode_sh_history(rec[0], rec[1], 2013, 10, tags, gh))
            assert_equal(gh, 20)
        else:
            assert_false(decode_sh_history(rec[0], rec[1], 2013, 10, tags, gh))
    # refs.failed on sh_history
    var shb_rf = _BitBuf()
    shb_rf.put_bs(0)
    shb_rf.put_bl(0)
    shb_rf.put_bit(1)
    shb_rf.put_bit(0)
    shb_rf.put_bl(1)
    shb_rf.put_bl(2)
    shb_rf.put_bl(3)
    shb_rf.put_bit(1)
    shb_rf.put_bit(0)
    shb_rf.put_bit(0)
    var shr_rf = _BitBuf()
    shr_rf.put_handle_abs(10)
    shr_rf.put_byte(0xF0)
    var r_shrf = _make_record(shb_rf, _BitBuf(), shr_rf, 70, False)
    assert_false(decode_sh_history(r_shrf[0], r_shrf[1], 2013, 10, tags, gh))

    # 5) decode_sh_graph: empty, valid (2 nodes), reacts, n_nodes=0/1025/>refs, nh=0, dup nh, body/refs fail, n_edges!=0
    var nhs = List[Int]()
    var empty_g = ObjectRecord()
    empty_g.body = BitCursor(0, 0, 0, False)
    assert_false(decode_sh_graph(List[UInt8](), empty_g, 2013, 10, tags, nhs))
    for gf in range(10):
        var b = _BitBuf()
        var r = _BitBuf()
        b.put_bs(0)
        b.put_bl(1 if gf == 1 else 0)
        b.put_bit(1)
        b.put_bit(0)
        r.put_handle_abs(10)
        if gf == 1:
            r.put_handle_abs(10)
        b.put_bl(1)
        b.put_bl(1)
        var nn = 2
        if gf == 2:
            nn = 0
        elif gf == 3:
            nn = 1025
        elif gf == 4:
            nn = 5
        b.put_bl(nn)
        if gf == 5:
            # body.failed mid-node
            b.put_bl(1)
            r.put_handle_abs(21)
            r.put_handle_abs(22)
        elif gf == 6:
            # refs.failed mid-node
            for k in range(7):
                b.put_bl(k)
            r.put_byte(0xF0)
            r.put_handle_abs(22)
        elif gf <= 1 or gf >= 7:
            for ni in range(nn):
                for k in range(7):
                    b.put_bl(ni * 10 + k)
                var h = 21 + ni
                if gf == 7:
                    h = 0
                elif gf == 8:
                    h = 21
                r.put_handle_abs(h)
            b.put_bl(1 if gf == 9 else 0)
        b.put_bit(0)
        var rec = _make_record(b, _BitBuf(), r, 70, False)
        tags.clear()
        if gf == 0:
            assert_true(decode_sh_graph(rec[0], rec[1], 2013, 10, tags, nhs))
            assert_equal(len(nhs), 2)
        else:
            assert_false(decode_sh_graph(rec[0], rec[1], 2013, 10, tags, nhs))

    # 6) decode_sh_node: box (4 color modes + bad color + mat_ref=0/5) and extrusion (blob=0 & blob=3)
    var empty_n = ObjectRecord()
    empty_n.body = BitCursor(0, 0, 0, False)
    assert_false(decode_sh_node(List[UInt8](), empty_n, 2013, 10, True, tags))
    var color_cases: List[Int] = [
        0xC0000000,
        0xC1000000,
        0xC3000005,
        0x00000000,
        0x00000000,
    ]
    var cidx_cases: List[Int] = [0, 0, 0, 7, 300]
    for ci in range(5):
        var b = _BitBuf()
        var r = _BitBuf()
        b.put_bs(0)
        b.put_bl(0)
        b.put_bit(1)
        b.put_bit(0)
        r.put_handle_abs(10)
        b.put_bl(0xFFFFFFFF)
        b.put_bl(1)
        b.put_bl(2)
        b.put_bs(0xD8F1)
        b.put_bl(10)
        b.put_bl(1)
        b.put_bl(2)
        for _ in range(16):
            b.put_bd(1.0)
        b.put_bs(cidx_cases[ci])
        b.put_bl(color_cases[ci])
        b.put_byte(0)
        b.put_bl(99)
        r.put_handle_abs(5 if ci == 0 else 0)
        b.put_bl(1)
        b.put_bl(2)
        b.put_bd(1.0)
        b.put_bd(2.0)
        b.put_bd(3.0)
        b.put_bit(0)
        var rec = _make_record(b, _BitBuf(), r, 70, False)
        tags.clear()
        if ci < 4:
            assert_true(decode_sh_node(rec[0], rec[1], 2013, 10, True, tags))
        else:
            assert_false(decode_sh_node(rec[0], rec[1], 2013, 10, True, tags))
    # extrusion with base_bytes=0 and base_bytes=3 + base_bytes>65536 + path_bits!=0
    for ei in range(4):
        var b = _BitBuf()
        var r = _BitBuf()
        b.put_bs(0)
        b.put_bl(0)
        b.put_bit(1)
        b.put_bit(0)
        r.put_handle_abs(10)
        b.put_bl(0xFFFFFFFF)
        b.put_bl(1)
        b.put_bl(2)
        b.put_bs(0xD8F1)
        b.put_bl(10)
        b.put_bl(1)
        b.put_bl(2)
        for _ in range(16):
            b.put_bd(0.0)
        b.put_bs(0)
        b.put_bl(0xC0000000)
        b.put_byte(0)
        b.put_bl(1)
        r.put_handle_abs(0)
        b.put_bl(1)
        b.put_bl(2)
        b.put_point(0.0, 0.0, 1.0)
        for _ in range(6):
            b.put_bd(0.0)
        b.put_bit(0)
        b.put_bs(0)
        b.put_bs(0)
        for _ in range(5):
            b.put_bit(0)
        b.put_point(0.0, 0.0, 0.0)
        for _ in range(32):
            b.put_bd(0.0)
        b.put_bl(1)
        if ei == 0:
            b.put_bl(0)
            b.put_bl(0)
        elif ei == 1:
            b.put_bl(24)
            b.put_byte(0xAA)
            b.put_byte(0xBB)
            b.put_byte(0xCC)
            b.put_bl(0)
        elif ei == 2:
            b.put_bl(65537 * 8)
            b.put_bl(0)
        else:
            b.put_bl(0)
            b.put_bl(1)
        b.put_bit(0)
        var rec = _make_record(b, _BitBuf(), r, 70, False)
        tags.clear()
        if ei < 2:
            assert_true(decode_sh_node(rec[0], rec[1], 2013, 10, False, tags))
        else:
            assert_false(decode_sh_node(rec[0], rec[1], 2013, 10, False, tags))

    # 7) decode_dimassoc: mask=1,2,3 + kind=1,3,6,13 + path_len=1,2 + failure paths
    var masks: List[Int] = [1, 2, 3]
    for mi in range(3):
        var b = _BitBuf()
        var s = _BitBuf()
        var r = _BitBuf()
        b.put_bs(0)
        b.put_bl(1)
        b.put_bit(1)
        b.put_bit(0)
        r.put_handle_abs(10)
        r.put_handle_abs(10)  # reactor points back to expected_dict
        r.put_handle_abs(20)
        b.put_bl(masks[mi])
        b.put_bit(0)
        b.put_byte(0)
        var rc = 2 if masks[mi] == 3 else 1
        for ri in range(rc):
            s.put_text("AcDbOsnapPointRef")
            var kind = 6 if (mi == 2 and ri == 0) else (
                13 if mi == 1 else (3 if ri == 1 else 1)
            )
            b.put_byte(kind)
            var plen = 2 if (mi == 2 and ri == 0) else 1
            b.put_bs(plen)
            for pi in range(plen):
                r.put_handle_abs(30 + pi)
            b.put_bs(2)
            b.put_bl(1)
            b.put_bs(0)
            b.put_bd(0.0)
            b.put_point(0.0, 0.0, 0.0)
            if kind == 6:
                b.put_bl(1)
                r.put_handle_abs(40)
                b.put_bs(2)
                b.put_bl(2)
                b.put_bs(0)
            b.put_bit(0)
        var rec = _make_record(b, s, r, 70, True)
        tags.clear()
        assert_true(decode_dimassoc(rec[0], rec[1], 2013, 10, 20, tags))
    # dimassoc failure: no strings
    var da_ns = _make_record(_BitBuf(), _BitBuf(), _BitBuf(), 70, False)
    assert_false(decode_dimassoc(da_ns[0], da_ns[1], 2013, 10, 20, tags))

    # --- Close remaining annotation_ext.mojo branches & MC-DC pairs ---
    # 172 c0: detailviewstyle r.body.failed at end (truncated me_type byte)
    var dv_bf = _BitBuf()
    var dv_bfs = _BitBuf()
    var dv_bfr = _BitBuf()
    _put_modeldoc_prefix(dv_bf, dv_bfs, dv_bfr, 2013, 10)
    dv_bf.put_bs(0)
    dv_bf.put_bl(0)
    _put_cmc(dv_bf, dv_bfs, 0xC0000000, 0)
    dv_bf.put_bd(2.5)
    dv_bf.put_bd(1.0)
    dv_bf.put_byte(0)
    _put_cmc(dv_bf, dv_bfs, 0xC0000000, 0)
    dv_bf.put_bd(3.0)
    dv_bf.put_bl(0)
    _put_cmc(dv_bf, dv_bfs, 0xC0000000, 0)
    _put_cmc(dv_bf, dv_bfs, 0xC0000000, 0)
    dv_bf.put_bd(2.0)
    dv_bf.put_bl(0)
    dv_bf.put_bd(1.0)
    dv_bf.put_bl(0)
    dv_bf.put_bl(0)
    _put_cmc(dv_bf, dv_bfs, 0xC0000000, 0)
    dv_bf.put_bl(0)
    _put_cmc(dv_bf, dv_bfs, 0xC0000000, 0)
    # omit me_type -> r.body.failed at line 172
    var r_dvbf = _make_record(dv_bf, dv_bfs, dv_bfr, 70, True)
    assert_false(decode_detailviewstyle(r_dvbf[0], r_dvbf[1], 2013, 10, tags))

    # sectionviewstyle body.failed before each CMC check (244, 252, 258, 265, 275, 290, 308)
    for scf in range(7):
        var b = _BitBuf()
        var s = _BitBuf()
        var r = _BitBuf()
        _put_modeldoc_prefix(b, s, r, 2013, 10)
        b.put_bs(0)
        b.put_bl(0)
        _put_cmc(b, s, 0xC0000000, 0)
        if scf >= 1:
            b.put_bd(2.5)
            _put_cmc(b, s, 0xC0000000, 0)
        if scf >= 2:
            b.put_bd(3.0)
            b.put_bd(1.0)
            b.put_bl(0)
            _put_cmc(b, s, 0xC0000000, 0)
        if scf >= 3:
            b.put_bl(0)
            _put_cmc(b, s, 0xC0000000, 0)
        if scf >= 4:
            b.put_bd(1.0)
            b.put_bd(1.0)
            _put_cmc(b, s, 0xC0000000, 0)
        if scf >= 5:
            b.put_bd(2.0)
            b.put_bl(0)
            b.put_bd(1.0)
            b.put_bl(0)
            _put_cmc(b, s, 0xC0000000, 0)
            _put_cmc(b, s, 0xC0000000, 0)
        if scf == 6:
            b.put_bd(1.0)
            b.put_bl(0)
            b.put_bit(0)
            b.put_bit(1)
            b.put_bl(0)
            b.put_bd(1.0)
            b.put_bl(0)
            b.put_bd(1.0)
            b.put_bl(1)
            b.put_bit(0)
            b.put_bit(
                0
            )  # 2 bits so n_ang<=1 passes, then take_bd fails -> 308 c0
        else:
            b.put_bit(0)
            b.put_bit(0)
            b.put_byte(0)
        var rec = _make_record(b, s, r, 70, True)
        assert_false(decode_sectionviewstyle(rec[0], rec[1], 2013, 10, tags))

    # decode_sh_graph: 439 c0 (bad owner), 449 c0 (body.failed), 461 c1 (refs.failed on node 1)
    for gcf in range(3):
        var b = _BitBuf()
        var r = _BitBuf()
        b.put_bs(0)
        b.put_bl(0)
        b.put_bit(1)
        b.put_bit(0)
        r.put_handle_abs(99 if gcf == 0 else 10)
        if gcf == 0:
            b.put_bl(1)
            b.put_bl(1)
            b.put_bl(0)
        elif gcf == 1:
            b.put_bl(1)
        else:
            b.put_bl(1)
            b.put_bl(1)
            b.put_bl(3)
            for k in range(7):
                b.put_bl(k)
            r.put_handle_abs(21)
            for k in range(7):
                b.put_bl(k)
            r.put_byte(0xF0)  # fails on node 1 -> 461 c1 triggers on node 2
            r.put_handle_abs(23)
        b.put_bit(0)
        var rec = _make_record(b, _BitBuf(), r, 70, False)
        assert_false(decode_sh_graph(rec[0], rec[1], 2013, 10, tags, nhs))

    # decode_sh_node: 509 c0/c1, 531 c0..c5, 576 c0/c1, 613 c0/c2, 623 c0/c2
    for ncf in range(14):
        var b = _BitBuf()
        var r = _BitBuf()
        var is_box = ncf < 10
        b.put_bs(0)
        b.put_bl(1 if ncf == 1 else 0)
        b.put_bit(1)
        b.put_bit(0)
        r.put_handle_abs(99 if ncf == 0 else 10)
        if ncf == 1:
            r.put_handle_abs(10)
        if ncf == 2:
            # body.failed at 531 c0
            b.put_bl(0xFFFFFFFF)
            b.put_bit(0)
            var rec2 = _make_record(b, _BitBuf(), r, 70, False)
            assert_false(decode_sh_node(rec2[0], rec2[1], 2013, 10, True, tags))
            continue
        b.put_bl(0xFFFFFFFE if ncf == 5 else 0xFFFFFFFF)
        b.put_bl(1)
        b.put_bl(2)
        b.put_bs(0x1234 if ncf == 6 else 0xD8F1)
        b.put_bl(10)
        b.put_bl(1)
        b.put_bl(2)
        for _ in range(16):
            b.put_bd(1.0)
        b.put_bs(0)
        b.put_bl(0xC0000000)
        b.put_byte(1 if ncf == 7 else 0)
        b.put_bl(99)
        if ncf == 3:
            r.put_byte(0xF0)  # refs.failed (531 c1)
        else:
            r.put_handle_abs(0)
        if ncf == 4:
            r.put_handle_abs(1)  # extra ref (531 c2)
        if is_box:
            b.put_bl(1)
            b.put_bl(2)
            b.put_bd(1.0)
            b.put_bd(2.0)
            if ncf != 8:
                b.put_bd(3.0)  # omit on ncf==8 for 576 c0
            if ncf == 9:
                b.put_bit(0)  # extra bit on ncf==9 for 576 c1
        else:
            b.put_bl(1)
            b.put_bl(2)
            b.put_point(0.0, 0.0, 1.0)
            for _ in range(6):
                b.put_bd(0.0)
            b.put_bit(0)
            b.put_bs(0)
            b.put_bs(0)
            for _ in range(5):
                b.put_bit(0)
            b.put_point(0.0, 0.0, 0.0)
            for _ in range(32):
                b.put_bd(0.0)
            b.put_bl(1)
            if ncf == 10:
                pass  # omit base_bits -> 613 c0
            elif ncf == 11:
                b.put_bl(24)  # 3 bytes > 0 left -> 613 c2
            elif ncf == 12:
                b.put_bl(0)  # omit path_bits -> 623 c0
            else:
                b.put_bl(0)
                b.put_bl(0)
                b.put_bit(0)  # extra bit -> 623 c2
        b.put_bit(0)
        var rec = _make_record(b, _BitBuf(), r, 70, False)
        assert_false(decode_sh_node(rec[0], rec[1], 2013, 10, is_box, tags))

    # decode_dimassoc: flip every single condition (672, 679, 698, 709, 714, 726, 729, 734, 743)
    for dcf in range(24):
        var b = _BitBuf()
        var s = _BitBuf()
        var r = _BitBuf()
        b.put_bs(0)
        b.put_bl(0 if dcf == 1 else 1)
        b.put_bit(1)
        b.put_bit(0)
        r.put_handle_abs(99 if dcf == 0 else 10)
        if dcf != 1:
            r.put_handle_abs(10)
        r.put_handle_abs(99 if dcf == 2 else 20)
        b.put_bl(4 if dcf == 3 else (3 if dcf == 15 else 1))
        b.put_bit(1 if dcf == 4 else 0)
        b.put_byte(1 if dcf == 5 else 0)
        if dcf == 6:
            # body.failed at 679 c5
            b = _BitBuf()
            b.put_bs(0)
            b.put_bl(1)
            b.put_bit(1)
            b.put_bit(0)
            b.put_bl(1)
            var rec6 = _make_record(b, s, r, 70, True)
            assert_false(decode_dimassoc(rec6[0], rec6[1], 2013, 10, 20, tags))
            continue
        s.put_text("BadName" if dcf == 7 else "AcDbOsnapPointRef")
        var kind = 6 if dcf >= 16 else (9 if dcf == 8 else 1)
        b.put_byte(kind)
        var plen = 0 if dcf == 9 else (3 if dcf == 10 else 1)
        b.put_bs(plen)
        for _ in range(max(plen, 0)):
            var hh = 0 if dcf == 11 else (20 if dcf == 12 else 30)
            r.put_handle_abs(hh)
        b.put_bs(9 if dcf == 13 else 2)
        b.put_bl(0x80000000 if dcf == 14 else 1)
        if dcf == 15:
            # omit final short -> body.failed (714 c3)
            var rec15 = _make_record(b, s, r, 70, True)
            assert_false(
                decode_dimassoc(rec15[0], rec15[1], 2013, 10, 20, tags)
            )
            continue
        b.put_bs(1 if dcf == 22 else 0)
        b.put_bd(0.0)
        b.put_point(0.0, 0.0, 0.0)
        if kind == 6:
            b.put_bl(2 if dcf == 16 else 1)
            r.put_handle_abs(0 if dcf == 17 else (20 if dcf == 18 else 40))
            b.put_bs(9 if dcf == 19 else 2)
            b.put_bl(0x80000000 if dcf == 20 else 2)
            b.put_bs(1 if dcf == 21 else 0)
        if dcf != 23:
            b.put_bit(1 if dcf == 22 else 0)
        var rec = _make_record(b, s, r, 70, True)
        if dcf == 22:
            # actually ensure 714 c2 (take_short != 0) or 743 c0/c1
            assert_false(decode_dimassoc(rec[0], rec[1], 2013, 10, 20, tags))
        else:
            assert_false(decode_dimassoc(rec[0], rec[1], 2013, 10, 20, tags))
    # 743 c0 (final bit != 0) & c1 (missing final bit -> body.failed)
    for fcf in range(2):
        var b = _BitBuf()
        var s = _BitBuf()
        var r = _BitBuf()
        b.put_bs(0)
        b.put_bl(1)
        b.put_bit(1)
        b.put_bit(0)
        r.put_handle_abs(10)
        r.put_handle_abs(10)
        r.put_handle_abs(20)
        b.put_bl(1)
        b.put_bit(0)
        b.put_byte(0)
        s.put_text("AcDbOsnapPointRef")
        b.put_byte(1)
        b.put_bs(1)
        r.put_handle_abs(30)
        b.put_bs(2)
        b.put_bl(1)
        b.put_bs(0)
        b.put_bd(0.0)
        b.put_point(0.0, 0.0, 0.0)
        if fcf == 0:
            b.put_bit(1)
        var rec = _make_record(b, s, r, 70, True)
        assert_false(decode_dimassoc(rec[0], rec[1], 2013, 10, 20, tags))
    # 734 c3 (kind==6 body.failed at final short)
    var b734 = _BitBuf()
    var s734 = _BitBuf()
    var r734 = _BitBuf()
    b734.put_bs(0)
    b734.put_bl(1)
    b734.put_bit(1)
    b734.put_bit(0)
    r734.put_handle_abs(10)
    r734.put_handle_abs(10)
    r734.put_handle_abs(20)
    b734.put_bl(1)
    b734.put_bit(0)
    b734.put_byte(0)
    s734.put_text("AcDbOsnapPointRef")
    b734.put_byte(6)
    b734.put_bs(1)
    r734.put_handle_abs(30)
    b734.put_bs(2)
    b734.put_bl(1)
    b734.put_bs(0)
    b734.put_bd(0.0)
    b734.put_point(0.0, 0.0, 0.0)
    b734.put_bl(1)
    r734.put_handle_abs(40)
    b734.put_bs(2)
    b734.put_bl(2)
    var r_734 = _make_record(b734, s734, r734, 70, True)
    assert_false(decode_dimassoc(r_734[0], r_734[1], 2013, 10, 20, tags))


def test_font_metrics_full_coverage() raises:
    # 1) open_ttf_metrics: short data, bad magic, missing tables, bad loca/maxp/hhea/hmtx/cmap, valid short & long loca
    assert_false(Bool(open_ttf_metrics(List[UInt8]())))
    var bad_magic: List[UInt8] = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
    assert_false(Bool(open_ttf_metrics(bad_magic)))
    var ttf_s = _build_test_ttf(long_loca=False)
    var opened_s = open_ttf_metrics(ttf_s)
    assert_true(Bool(opened_s))
    var ttf_l = _build_test_ttf(long_loca=True, unicode_platform=True)
    assert_true(Bool(open_ttf_metrics(ttf_l)))
    var ttf_r = _build_test_ttf(use_range_offset=True)
    var opened_r = open_ttf_metrics(ttf_r)
    assert_true(Bool(opened_r))
    assert_true(Bool(opened_r.value().glyph(ord("A"))))
    assert_false(Bool(opened_r.value().glyph(ord("Z"))))
    assert_false(Bool(opened_r.value().glyph(ord("!"))))

    assert_false(Bool(open_ttf_metrics(_build_test_ttf(omit_cmap=True))))
    assert_false(Bool(open_ttf_metrics(_build_test_ttf(table_oob=True))))
    assert_false(Bool(open_ttf_metrics(_build_test_ttf(head_len=10))))
    assert_false(Bool(open_ttf_metrics(_build_test_ttf(hhea_len=10))))
    assert_false(Bool(open_ttf_metrics(_build_test_ttf(maxp_len=2))))
    assert_false(Bool(open_ttf_metrics(_build_test_ttf(empty_glyf=True))))
    assert_false(Bool(open_ttf_metrics(_build_test_ttf(long_loca_flag=2))))
    assert_false(Bool(open_ttf_metrics(_build_test_ttf(metric_count=0))))
    assert_false(Bool(open_ttf_metrics(_build_test_ttf(metric_count=9))))
    assert_false(
        Bool(open_ttf_metrics(_build_test_ttf(cmap_count_override=99)))
    )
    assert_false(Bool(open_ttf_metrics(_build_test_ttf(include_fmt4=False))))
    assert_false(Bool(open_ttf_metrics(_build_test_ttf(cmap_off_override=999))))
    assert_false(Bool(open_ttf_metrics(_build_test_ttf(cmap_subtable_ver=6))))
    assert_false(Bool(open_ttf_metrics(_build_test_ttf(cmap_subtable_len=10))))
    assert_false(Bool(open_ttf_metrics(_build_test_ttf(cap_top=0))))
    assert_false(Bool(open_ttf_metrics(_build_test_ttf(bad_left_right=True))))
    var ttf_blo = open_ttf_metrics(_build_test_ttf(bad_loca_order=True))
    assert_true(Bool(ttf_blo))
    assert_false(Bool(ttf_blo.value().glyph(ord("A"))))
    var ttf_tg = open_ttf_metrics(_build_test_ttf(tiny_glyf=True))
    assert_true(Bool(ttf_tg))
    assert_false(Bool(ttf_tg.value().glyph(ord("A"))))
    var ttf_egs = open_ttf_metrics(_build_test_ttf(extra_glyph_skip=True))
    assert_true(Bool(ttf_egs))
    assert_false(Bool(ttf_egs.value().glyph(ord("A"))))
    assert_false(Bool(open_ttf_metrics(_build_test_ttf(seg_count_override=0))))
    assert_false(Bool(open_ttf_metrics(_build_test_ttf(seg_count_override=99))))
    var ttf_zg = _build_test_ttf(use_range_offset=True, zero_range_glyph=True)
    var opened_zg = open_ttf_metrics(ttf_zg)
    assert_true(Bool(opened_zg))
    assert_false(Bool(opened_zg.value().glyph(ord("A"))))
    var ttf_bg = _build_test_ttf(use_range_offset=True, bad_g_rel=True)
    var opened_bg = open_ttf_metrics(ttf_bg)
    assert_true(Bool(opened_bg))
    assert_false(Bool(opened_bg.value().glyph(ord("A"))))

    # 2) FcfFontCache + fcf_run_width + fcf_cell_width + fcf_longitudinal_extent
    var stroke: List[UInt8] = [0x40]
    var shx_a = _make_legacy_shx(ord("A"), "A", stroke)
    var shx_sp = _make_legacy_shx(ord(" "), "SP", List[UInt8]())
    var cache_ttf = FcfFontCache("", List[String]())
    cache_ttf.load_primary_bytes(ttf_s)
    assert_equal(cache_ttf.primary_kind, 1)
    cache_ttf.load_gdt_bytes(shx_a)
    assert_equal(cache_ttf.gdt_kind, 2)
    cache_ttf.ensure_gdt()  # already tried
    # TTF run: normal, space, NBSP (\\~ and UTF-8 C2 A0), GDT, mu fail, escape fail, non-ASCII fail
    assert_true(Bool(fcf_longitudinal_extent(cache_ttf, "HA", 2.0) > 0.0))
    assert_true(Bool(fcf_longitudinal_extent(cache_ttf, "H\\~A", 2.0) > 0.0))
    assert_true(Bool(fcf_longitudinal_extent(cache_ttf, "H\u00A0A", 2.0) > 0.0))
    assert_true(Bool(fcf_longitudinal_extent(cache_ttf, " ", 2.0) > 0.0))
    assert_true(
        Bool(fcf_longitudinal_extent(cache_ttf, "{\\Fgdt;A}", 2.0) > 0.0)
    )
    assert_true(
        Bool(fcf_longitudinal_extent(cache_ttf, "{\\H1.5x;HA}", 2.0) > 0.0)
    )
    assert_true(
        Bool(fcf_longitudinal_extent(cache_ttf, "{\\W0.8;HA}", 2.0) > 0.0)
    )
    assert_true(
        Bool(
            fcf_longitudinal_extent(cache_ttf, "H%%vA\nH", 2.0, 1.0, 2.0) > 0.0
        )
    )
    assert_equal(fcf_longitudinal_extent(cache_ttf, "\u00B5", 2.0), 0.0)
    assert_equal(fcf_longitudinal_extent(cache_ttf, "H\\A", 2.0), 0.0)
    assert_equal(fcf_longitudinal_extent(cache_ttf, "H%%cA", 2.0), 0.0)
    assert_equal(fcf_longitudinal_extent(cache_ttf, "Z", 2.0), 0.0)
    assert_equal(fcf_longitudinal_extent(cache_ttf, "\x01", 2.0), 0.0)
    assert_equal(fcf_longitudinal_extent(cache_ttf, "{\\Hbadx;A}", 2.0), 0.0)
    assert_equal(fcf_longitudinal_extent(cache_ttf, "{\\H1.5;A}", 2.0), 0.0)
    assert_equal(fcf_longitudinal_extent(cache_ttf, "{\\H1.5xA}", 2.0), 0.0)
    assert_equal(fcf_longitudinal_extent(cache_ttf, "{\\H0x;A}", 2.0), 0.0)
    assert_equal(fcf_longitudinal_extent(cache_ttf, "{\\H1e999x;A}", 2.0), 0.0)
    assert_equal(fcf_longitudinal_extent(cache_ttf, "A", 0.0), 0.0)
    assert_false(Bool(fcf_cell_width(cache_ttf, "A", 0, 1, 2.0, 0.0, 0.0)))
    assert_false(Bool(fcf_cell_width(cache_ttf, "A", 0, 1, 2.0, 1.0, -1.0)))
    assert_false(Bool(fcf_cell_width(cache_ttf, "A", 0, 1, 1e308, 1e10, 0.0)))
    assert_false(Bool(fcf_run_width(cache_ttf, "", 0, 0)))

    # SHX primary + missing gdt
    var cache_shx = FcfFontCache("", List[String]())
    cache_shx.load_primary_bytes(shx_a, has_eed=True)
    assert_equal(cache_shx.primary_kind, 0)
    cache_shx.load_primary_bytes(shx_a, has_eed=False)
    assert_equal(cache_shx.primary_kind, 2)
    assert_true(Bool(fcf_run_width(cache_shx, "AA", 0, 2)))
    assert_false(Bool(fcf_run_width(cache_shx, "Z", 0, 1)))
    assert_false(Bool(fcf_run_width(cache_shx, "{\\Fgdt;A}", 0, 9)))
    var cache_none = FcfFontCache("", List[String]())
    assert_false(Bool(fcf_run_width(cache_none, "A", 0, 1)))
    var cache_shx_gdt = FcfFontCache("", List[String]())
    cache_shx_gdt.load_gdt_bytes(shx_a)
    assert_false(Bool(fcf_run_width(cache_shx_gdt, "{\\Fgdt;Z}", 0, 9)))
    var cache_sp = FcfFontCache("", List[String]())
    cache_sp.load_primary_bytes(shx_sp)
    assert_true(Bool(fcf_run_width(cache_sp, " ", 0, 1)))

    # --- Close remaining font_metrics.mojo branches & MC-DC pairs ---
    # 43: tables > (size - 12) // 16, and 44 false: tables == 0
    var t_many: List[UInt8] = [0, 1, 0, 0, 0, 99, 0, 0, 0, 0, 0, 0]
    assert_false(Bool(open_ttf_metrics(t_many)))
    var t_zero: List[UInt8] = [0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
    assert_false(Bool(open_ttf_metrics(t_zero)))
    # 48 c2/c3 & 56 c1: partial tag match ("cmxx", "cmax") & length > size - offset
    var t_part = List[UInt8]()
    _put_be32(t_part, 0x00010000)
    _put_be16(t_part, 3)
    _put_be16(t_part, 0)
    _put_be16(t_part, 0)
    _put_be16(t_part, 0)
    var part_tags: List[String] = ["cmxx", "cmax", "cmap"]
    for ti in range(len(part_tags)):
        var tb = part_tags[ti].as_bytes()
        for k in range(4):
            t_part.append(tb[k])
        _put_be32(t_part, 0)
        _put_be32(t_part, 12)
        _put_be32(t_part, 9999)
    assert_false(Bool(open_ttf_metrics(t_part)))
    # 115 false: ch > all end_codes ('~' > 'H')
    assert_false(Bool(opened_s.value().glyph(ord("~"))))
    # 137 c1: glyph_id >= self.glyphs
    var ttf_big_g = ttf_s.copy()
    var f_big = open_ttf_metrics(ttf_big_g).value().copy()
    f_big.glyphs = 2
    assert_false(Bool(f_big.glyph(ord("A"))))
    # 197 c3 (short loca) & c4 (short hmtx) & 218 c0 (rank downgrade) & 223 c1 (subtable len > avail)
    var t_sl = ttf_s.copy()
    t_sl[12 + 5 * 16 + 15] = 2  # loca len = 2
    assert_false(Bool(open_ttf_metrics(t_sl)))
    var t_sh = ttf_s.copy()
    t_sh[12 + 4 * 16 + 15] = 2  # hmtx len = 2
    assert_false(Bool(open_ttf_metrics(t_sh)))
    assert_false(Bool(open_ttf_metrics(_build_test_ttf(cmap_subtable_len=999))))
    # 218 c0: cmap with platform 3,1 first then platform 0,3 (priority <= rank)
    var t_prio = _build_test_ttf(unicode_platform=True)
    # swap the two 8-byte cmap records at cmap_off + 4
    var cmap_off = 12 + 16 * 7
    for k in range(8):
        var tmp = t_prio[cmap_off + 4 + k]
        t_prio[cmap_off + 4 + k] = t_prio[cmap_off + 12 + k]
        t_prio[cmap_off + 12 + k] = tmp
    assert_true(Bool(open_ttf_metrics(t_prio)))
    # 269, 278: invalid primary SHX & invalid GDT bytes
    var cache_bad = FcfFontCache("", List[String]())
    cache_bad.load_primary_bytes(List[UInt8](), has_eed=False)
    assert_equal(cache_bad.primary_kind, 0)
    cache_bad.load_gdt_bytes(List[UInt8]())
    assert_equal(cache_bad.gdt_kind, 0)
    # 290-291: ensure_gdt reading real gdt.shx from /tmp
    var gdt_dir = "/tmp"
    var gdt_path = Path(gdt_dir + "/gdt.shx")
    var gdt_ok = True
    try:
        gdt_path.write_bytes(Span(shx_a))
    except:
        gdt_ok = False
    if gdt_ok:
        var gdt_dirs: List[String] = [gdt_dir]
        var c_real = FcfFontCache("", gdt_dirs)
        c_real.ensure_gdt()
        assert_equal(c_real.gdt_kind, 2)
    # 315, 319 c1, 329 c0, 333: _parse_positive_decimal edge cases
    assert_false(Bool(fcf_cell_width(cache_ttf, "{\\H1..2x;A}", 0, 11, 2.0)))
    assert_false(Bool(fcf_cell_width(cache_ttf, "{\\H.x;A}", 0, 8, 2.0)))
    var huge_s = "{\\H" + ("9" * 400) + "x;A}"
    assert_false(
        Bool(fcf_cell_width(cache_ttf, huge_s, 0, huge_s.byte_length(), 2.0))
    )
    # 355, 363, 371, 382, 391: exact string escapes & delimiters
    assert_false(Bool(fcf_run_width(cache_ttf, "{\\Fxxx;A}", 0, 9)))
    assert_false(Bool(fcf_run_width(cache_ttf, "{\\Fgdt;AX", 0, 9)))
    assert_false(Bool(fcf_run_width(cache_ttf, "\\~A", 0, 3)))
    assert_false(Bool(fcf_run_width(cache_ttf, "H\\", 0, 2)))
    assert_false(Bool(fcf_run_width(cache_ttf, "{", 0, 1)))
    assert_false(Bool(fcf_run_width(cache_ttf, "}", 0, 1)))
    assert_false(Bool(fcf_run_width(cache_ttf, "H%", 0, 2)))
    assert_false(Bool(fcf_run_width(cache_ttf, "H%A", 0, 3)))
    assert_false(Bool(fcf_run_width(cache_ttf, "\x7F", 0, 1)))
    assert_false(Bool(fcf_run_width(cache_ttf, "\u00A0", 0, 1)))
    assert_false(Bool(fcf_run_width(cache_ttf, "\u0080", 0, 2)))
    # 445 false: edge <= right (second glyph narrower than first ink overhang)
    var ttf_ov = _build_test_ttf()
    # glyph 1 ('H') xMax=450, advance=550; set glyph 2 ('A') xMax=-100 so edge = 550-100 = 450 <= 450
    var glyf_off = 12 + 16 * 7 + (4 + 8 + 16 + 3 * 8) + 54 + 36 + 6 + 8 + 10
    ttf_ov[glyf_off + 10 + 2] = 0xFF
    ttf_ov[glyf_off + 10 + 3] = 0x38  # xMin = -200 <= xMax
    ttf_ov[glyf_off + 10 + 6] = 0xFF
    ttf_ov[glyf_off + 10 + 7] = 0x9C  # xMax = -100
    var f_ov = open_ttf_metrics(ttf_ov)
    if f_ov:
        var c_ov = FcfFontCache("", List[String]())
        c_ov.load_primary_bytes(ttf_ov)
        assert_true(Bool(fcf_run_width(c_ov, "HA", 0, 2)))
    # 469 c1/c3 (inf style_width/height), 481 c1/c2/c5, 497 c0, 503 c0, 527 c1 (inf text_height), 551 (row inf)
    var inf = Float64(1.0) / Float64(0.0)
    assert_false(Bool(fcf_cell_width(cache_ttf, "A", 0, 1, 2.0, inf, 0.0)))
    assert_false(Bool(fcf_cell_width(cache_ttf, "A", 0, 1, 2.0, 1.0, inf)))
    assert_false(Bool(fcf_cell_width(cache_ttf, "{X1x;A}", 0, 7, 2.0)))
    assert_false(Bool(fcf_cell_width(cache_ttf, "{\\X1;A}", 0, 7, 2.0)))
    assert_false(Bool(fcf_cell_width(cache_ttf, "{\\H1x;A", 0, 7, 2.0)))
    assert_false(Bool(fcf_cell_width(cache_ttf, "{\\H123}", 0, 7, 2.0)))
    assert_false(Bool(fcf_cell_width(cache_ttf, "{\\W123}", 0, 7, 2.0)))
    assert_true(Bool(fcf_cell_width(cache_ttf, "AAAAAAA", 0, 7, 2.0)))
    assert_equal(fcf_longitudinal_extent(cache_ttf, "A", inf), 0.0)
    assert_equal(fcf_longitudinal_extent(cache_ttf, "A", 1.2e308), 0.0)
    assert_equal(fcf_longitudinal_extent(cache_ttf, "AA", 1.0e308), 0.0)


def _put_stream_str_raw(mut b: _BitBuf, s: String):
    var raw = s.as_bytes()
    b.put_le16(len(raw))
    for i in range(len(raw)):
        b.put_le16(Int(raw[i]))


def test_dwg_stream_full_coverage() raises:
    # 1) MlTags full API + failed sticky propagation + caret/control escaping + without_owner
    var t = MlTags()
    t.add_mark(100, "M")
    t.add_short(70, 5)
    t.add_bit(290, 0)
    t.add_bit(291, 9)
    t.add_real(40, 1.5)
    t.add_real_unchecked(41, 2.0)
    t.add_point(10, v3(1.0, 2.0, 3.0))
    t.add_ref(330, 0x10)
    t.add_ref(340, 0x20)
    t.add_text(1, "a^b\x01c")
    t.add_number(90, 123, ML_LONG)
    assert_equal(t.find_group(340), 10)
    assert_equal(t.find_group(999), -1)
    var s1 = t.to_dxf()
    assert_true(Bool(s1.find("^A")))
    assert_true(Bool(s1.find("^ ")))
    var s2 = t.to_dxf_without_owner()
    assert_false(Bool(s2.find("330")))
    var t_ok = MlTags()
    t_ok.extend_from(t)
    assert_equal(len(t_ok.items), len(t.items))
    t.truncate(2)
    assert_equal(len(t.items), 2)
    var nan = Float64(0.0) / Float64(0.0)
    t.add_real(40, nan)
    assert_true(t.failed)
    t.add_mark(100, "X")
    t.add_number(90, 1)
    t.add_real(40, 1.0)
    t.add_real_unchecked(40, 1.0)
    t.add_ref(330, 1)
    t.add_text(1, "x")
    t_ok.extend_from(t)
    assert_true(t_ok.failed)
    t_ok.extend_from(MlTags())
    t.clear()
    assert_false(t.failed)

    # 2) DictSubset, OwnedXrecord, utf16_units_to_string surrogates
    var dsub = DictSubset()
    dsub.keys.append(DictEntry("K", 7))
    assert_false(dsub.contains_target(99))
    dsub.clear()
    assert_equal(len(dsub.keys), 0)
    var ox = OwnedXrecord()
    assert_false(ox.owner_reacts)
    var su1: List[Int] = [0xD83D]  # lone high at end
    var su2: List[Int] = [0xD83D, 0x0041]  # high followed by non-low
    var su3: List[Int] = [0xDE00]  # lone low
    assert_equal(utf16_units_to_string(su1), "\uFFFD")
    assert_equal(utf16_units_to_string(su2), "\uFFFDA")
    assert_equal(utf16_units_to_string(su3), "\uFFFD")

    # 3) skip_bits, skip_doubles/shorts/longs/colors, skip_header_space, record_strings
    var sb = _BitBuf()
    sb.put_bd(1.0)
    sb.put_bs(2)
    sb.put_bl(3)
    sb.put_bs(0)
    sb.put_bl(0)
    sb.put_byte(9)  # > 3 -> sets c.failed
    var sdata = sb.to_bytes()
    var sc = BitCursor(0, 0, len(sb.bits), False)
    skip_bits(sc, -1)
    assert_true(sc.failed)
    sc = BitCursor(0, 0, len(sb.bits), False)
    skip_bits(sc, 9999)
    assert_true(sc.failed)
    sc = BitCursor(0, 0, len(sb.bits), False)
    skip_doubles(sdata, sc, 1)
    skip_shorts(sdata, sc, 1)
    skip_longs(sdata, sc, 1)
    skip_colors(sdata, sc, 1)
    assert_true(sc.failed)
    skip_doubles(sdata, sc, 1)
    skip_shorts(sdata, sc, 1)
    skip_longs(sdata, sc, 1)
    skip_colors(sdata, sc, 1)

    var hb = _BitBuf()
    _put_header_space(hb, 0.0, 0.0, 1.0)
    var hc = BitCursor(0, 0, len(hb.bits), False)
    _ = skip_header_space(hb.to_bytes(), hc)
    assert_false(hc.failed)
    var hb_nan = _BitBuf()
    _put_header_space(hb_nan, nan, 0.0, 1.0)
    var hc_nan = BitCursor(0, 0, len(hb_nan.bits), False)
    _ = skip_header_space(hb_nan.to_bytes(), hc_nan)
    assert_true(hc_nan.failed)

    # record_strings: short (<17), flag=0, 31-bit size ok & start<16, bits>start
    var rs_short: List[UInt8] = [0]
    assert_true(record_strings(rs_short, BitCursor(0, 0, 8, False)).failed)
    var rs_flag0 = _BitBuf()
    for _ in range(18):
        rs_flag0.put_bit(0)
    assert_true(
        record_strings(rs_flag0.to_bytes(), BitCursor(0, 0, 18, False)).failed
    )
    var rs_31_bad = _BitBuf()
    rs_31_bad.put_le16(0x8000)
    rs_31_bad.put_bit(1)
    assert_true(
        record_strings(rs_31_bad.to_bytes(), BitCursor(0, 0, 17, False)).failed
    )
    var rs_31_ok = _BitBuf()
    rs_31_ok.put_le16(0)
    rs_31_ok.put_le16(0)
    rs_31_ok.put_le16(0x8000)
    rs_31_ok.put_bit(1)
    assert_false(
        record_strings(
            rs_31_ok.to_bytes(), BitCursor(0, 0, len(rs_31_ok.bits), False)
        ).failed
    )
    var rs_big = _BitBuf()
    rs_big.put_le16(999)
    rs_big.put_bit(1)
    assert_true(
        record_strings(
            rs_big.to_bytes(), BitCursor(0, 0, len(rs_big.bits), False)
        ).failed
    )

    # 4) skip_xdata (nonzero chunk), object_header/prefix, owner_is_only_reactor, dyn_header
    var xdb = _BitBuf()
    xdb.put_bs(1)
    xdb.put_handle_abs(5)
    xdb.put_byte(0xAA)
    xdb.put_bs(0)
    xdb.put_bl(1)
    xdb.put_bit(0)
    xdb.put_bit(0)
    var xdr = _BitBuf()
    xdr.put_handle_abs(10)
    xdr.put_handle_abs(10)
    xdr.put_handle_abs(20)
    var xdrec = _make_record(xdb, _BitBuf(), xdr, 70, False)
    assert_true(owner_is_only_reactor(xdrec[0], xdrec[1], 2013, 10))
    var ow = 0
    var xdh = 0
    assert_true(object_header(xdrec[0], xdrec[1], 2013, ow, xdh))
    assert_equal(ow, 10)
    assert_equal(xdh, 20)
    var dhb = _BitBuf()
    dhb.put_bs(0)
    dhb.put_bl(1)
    dhb.put_bit(1)
    dhb.put_bit(0)
    var dhr = _BitBuf()
    dhr.put_handle_abs(10)
    dhr.put_handle_abs(10)
    var dhrec = _make_record(dhb, _BitBuf(), dhr, 70, False)
    var rx = 0
    assert_true(dyn_header(dhrec[0], dhrec[1], 2013, 10, rx))
    assert_equal(rx, 10)
    var dhb_bad = _BitBuf()
    dhb_bad.put_bs(99)
    var dhr_bad = _make_record(dhb_bad, _BitBuf(), _BitBuf(), 70, False)
    assert_false(dyn_header(dhr_bad[0], dhr_bad[1], 2013, 10, rx))
    assert_false(owner_is_only_reactor(dhr_bad[0], dhr_bad[1], 2013, 10))
    assert_false(object_prefix(dhr_bad[0], dhr_bad[1], 2013, ow))
    var dhb_o = _BitBuf()
    dhb_o.put_bs(0)
    dhb_o.put_bl(0)
    dhb_o.put_bit(1)
    dhb_o.put_bit(0)
    var dhr_o = _BitBuf()
    dhr_o.put_handle_abs(99)
    var dh_o = _make_record(dhb_o, _BitBuf(), dhr_o, 70, False)
    assert_false(dyn_header(dh_o[0], dh_o[1], 2013, 10, rx))
    var dhr_r = _BitBuf()
    dhr_r.put_handle_abs(10)
    dhr_r.put_handle_abs(99)
    var dh_r = _make_record(dhb, _BitBuf(), dhr_r, 70, False)
    assert_false(dyn_header(dh_r[0], dh_r[1], 2013, 10, rx))
    var dhb_2 = _BitBuf()
    dhb_2.put_bs(0)
    dhb_2.put_bl(2)
    dhb_2.put_bit(1)
    var dh_2 = _make_record(dhb_2, _BitBuf(), dhr_o, 70, False)
    assert_false(dyn_header(dh_2[0], dh_2[1], 2010, 10, rx))
    assert_false(owner_is_only_reactor(dh_2[0], dh_2[1], 2010, 10))

    # 5) MlDecoder: read_color, read_field, read_count, read_bytes, read_table_value
    var mb = _BitBuf()
    var ms = _BitBuf()
    var mr = _BitBuf()
    # read_color: flags=3 (name+book), RGB 0xC3000005
    mb.put_bs(1)
    mb.put_bl(0xC3000005)
    mb.put_byte(3)
    ms.put_text("N")
    ms.put_text("B")
    # read_field: ML_REAL, ML_POINT, ML_REF(0), ML_REF(5), ML_TEXT, ML_COLOR, ML_BIT, ML_SHORT, ML_LONG
    mb.put_bd(1.0)
    mb.put_point(1.0, 2.0, 3.0)
    mr.put_handle_abs(0)
    mr.put_handle_abs(5)
    ms.put_text("T")
    mb.put_bs(0)
    mb.put_bl(0)
    mb.put_byte(0)
    mb.put_bit(1)
    mb.put_bs(7)
    mb.put_bl(9)
    var mrec = _make_record(mb, ms, mr, 70, True)
    var mstr = record_strings(mrec[0], mrec[1].body)
    var md = MlDecoder(mrec[1], mstr, 2013)
    var mt = MlTags()
    var mrgb = 0
    assert_equal(md.read_color(mrec[0], mrgb), 5)
    _ = md.read_field(mrec[0], mt, 40, ML_REAL)
    _ = md.read_field(mrec[0], mt, 10, ML_POINT)
    _ = md.read_field(mrec[0], mt, 330, ML_REF)
    _ = md.read_field(mrec[0], mt, 330, ML_REF)
    _ = md.read_field(mrec[0], mt, 1, ML_TEXT)
    _ = md.read_field(mrec[0], mt, 62, ML_COLOR)
    _ = md.read_field(mrec[0], mt, 290, ML_BIT)
    _ = md.read_field(mrec[0], mt, 70, ML_SHORT)
    _ = md.read_field(mrec[0], mt, 90, ML_LONG)
    assert_false(md.body.failed)
    md.read_bytes(mrec[0], mt, -1, False)
    assert_true(md.body.failed)
    _ = md.read_field(mrec[0], mt, 90, ML_LONG)
    # read_bytes unicode odd + >127 binary chunking + read_count fail
    var rb = _BitBuf()
    rb.put_le16(ord("A"))
    for i in range(130):
        rb.put_byte(i & 0xFF)
    rb.put_bl(999)
    var rrec = _make_record(rb, _BitBuf(), _BitBuf(), 70, False)
    var rdec = MlDecoder(rrec[1], BitCursor(0, 0, 0, True), 2013)
    rdec.read_bytes(rrec[0], mt, 2, True)
    rdec.read_bytes(rrec[0], mt, 130, False)
    assert_equal(rdec.read_count(rrec[0], 8), 0)
    assert_true(rdec.body.failed)
    var rb_odd = _BitBuf()
    rb_odd.put_byte(0)
    var rorec = _make_record(rb_odd, _BitBuf(), _BitBuf(), 70, False)
    var rodec = MlDecoder(rorec[1], BitCursor(0, 0, 0, True), 2013)
    rodec.read_bytes(rorec[0], mt, 1, True)
    assert_true(rodec.body.failed)

    # read_table_value for kinds 0,1,2,4,512,8,16,32,64,99 and flags=1
    var tv_kinds: List[Int] = [0, 1, 2, 4, 512, 8, 16, 32, 64, 99, -1]
    for ki in range(len(tv_kinds)):
        var tb = _BitBuf()
        var ts = _BitBuf()
        var tr = _BitBuf()
        var kk = tv_kinds[ki]
        tb.put_bl(1 if kk == -1 else 0)
        tb.put_bl(0 if kk == -1 else kk)
        if kk == 0 or kk == 1:
            tb.put_bl(5)
        elif kk == 2:
            tb.put_bd(2.5)
        elif kk == 4 or kk == 512:
            tb.put_bl(2)
            tb.put_le16(ord("X"))
        elif kk == 8:
            tb.put_bl(2)
            tb.put_byte(0xAB)
            tb.put_byte(0xCD)
        elif kk == 16 or kk == 32:
            tb.put_bl(0)
            for _ in range(2 if kk == 16 else 3):
                _put_raw_f64(tb, 1.0)
        elif kk == 64:
            tr.put_handle_abs(7)
        if kk != 99:
            tb.put_bl(12 if kk == 0 else 0)
            ts.put_text("u")
            if kk != 0:
                ts.put_text("v")
        var trec = _make_record(tb, ts, tr, 70, True)
        var tstr = record_strings(trec[0], trec[1].body)
        var tdec = MlDecoder(trec[1], tstr, 2013)
        tdec.read_table_value(trec[0], mt)

    # 6) decode_root_dictionary with ALL 21 keys + duplicate ACDB_RECOMPOSE_DATA
    var root_keys: List[String] = [
        "ACAD_PDFDEFINITIONS",
        "ACAD_MLEADERSTYLE",
        "ACAD_IMAGE_DICT",
        "ACAD_WIPEOUT_VARS",
        "ACAD_IMAGE_VARS",
        "ACAD_TABLESTYLE",
        "ACAD_LAYOUT",
        "ACAD_MLINESTYLE",
        "ACAD_SCALELIST",
        "AcDbVariableDictionary",
        "ACDB_RECOMPOSE_DATA",
        "ACDB_RECOMPOSE_DATA",
        "ACAD_PLOTSTYLENAME",
        "ACAD_COLOR",
        "ACAD_MATERIAL",
        "ACAD_FIELDLIST",
        "ACAD_GROUP",
        "ACAD_VISUALSTYLE",
        "ACAD_DETAILVIEWSTYLE",
        "ACAD_SECTIONVIEWSTYLE",
        "ACAD_PERSUBENTMGR",
        "ACAD_ASSOCPERSSUBENTMANAGER",
    ]
    var rdb = _BitBuf()
    var rds = _BitBuf()
    var rdr = _BitBuf()
    rdb.put_bs(0)
    rdb.put_bl(0)
    rdb.put_bit(1)
    rdb.put_bit(0)
    rdr.put_handle_abs(0)
    rdb.put_bl(len(root_keys))
    rdb.put_bs(1)
    rdb.put_byte(1)
    for i in range(len(root_keys)):
        rds.put_text(root_keys[i])
        rdr.put_handle_abs(100 + i)
    var rdrec = _make_record(rdb, rds, rdr, 1, True)
    var root = RootDictionary()
    assert_true(decode_root_dictionary(rdrec[0], rdrec[1], 2013, root))
    assert_equal(root.recompose_data, 0)
    assert_equal(root.assocperssubent_mgr, 100 + len(root_keys) - 1)
    var bad_rd = _make_record(_BitBuf(), _BitBuf(), _BitBuf(), 1, False)
    assert_false(decode_root_dictionary(bad_rd[0], bad_rd[1], 2013, root))

    # 7) read_xrecord_tags: v2007+ & v2004, all group ranges + failures
    for ver in [2007, 2004]:
        var xrb = _BitBuf()
        var xp = _BitBuf()
        if ver >= 2007:
            xp.put_le16(1)
            _put_stream_str_raw(xp, "hi")
            xp.put_le16(1004)
            _put_stream_str_raw(xp, "A")
        else:
            xp.put_le16(1)
            xp.put_byte(2)
            xp.put_le16(0)
            xp.put_byte(ord("h"))
            xp.put_byte(ord("i"))
        xp.put_le16(10)
        for _ in range(3):
            _put_raw_f64(xp, 1.0)
        xp.put_le16(40)
        _put_raw_f64(xp, 2.5)
        xp.put_le16(70)
        xp.put_le16(0xFFFF)
        xp.put_le16(90)
        xp.put_le32(0xFFFFFFFF)
        xp.put_le16(280)
        xp.put_byte(3)
        xp.put_le16(310)
        xp.put_byte(2)
        xp.put_byte(0xAA)
        xp.put_byte(0xBB)
        xp.put_le16(330)
        xp.put_byte(1)
        xp.put_byte(0x2A)
        xp.put_le16(160)
        xp.put_le32(1)
        xp.put_le32(0)
        var xbytes = xp.to_bytes()
        xrb.put_bs(1)
        xrb.put_bl(len(xbytes))
        for i in range(len(xbytes)):
            xrb.put_byte(Int(xbytes[i]))
        var xrec = _make_record(xrb, _BitBuf(), _BitBuf(), 70, False)
        var xt = MlTags()
        assert_true(read_xrecord_tags(xrec[0], xrec[1], ver, xt))
    # unknown group failure
    var xbad = _BitBuf()
    xbad.put_bs(1)
    xbad.put_bl(2)
    xbad.put_le16(555)
    var xbrec = _make_record(xbad, _BitBuf(), _BitBuf(), 70, False)
    var xt2 = MlTags()
    assert_false(read_xrecord_tags(xbrec[0], xbrec[1], 2013, xt2))

    # 8) Remaining dwg_stream error/branch coverage
    # read_color: flags=4 (bad flags) & flags=2 with exhausted strings
    var cb4 = _BitBuf()
    cb4.put_bs(1)
    cb4.put_bl(0)
    cb4.put_byte(4)
    var c4rec = _make_record(cb4, _BitBuf(), _BitBuf(), 70, False)
    var c4d = MlDecoder(c4rec[1], BitCursor(0, 0, 0, True), 2013)
    var crgb = 0
    assert_equal(c4d.read_color(c4rec[0], crgb), 0)
    assert_true(c4d.body.failed)
    var cb2 = _BitBuf()
    cb2.put_bs(1)
    cb2.put_bl(0)
    cb2.put_byte(2)
    var c2rec = _make_record(cb2, _BitBuf(), _BitBuf(), 70, False)
    var c2d = MlDecoder(c2rec[1], BitCursor(0, 0, 0, False), 2013)
    _ = c2d.read_color(c2rec[0], crgb)
    assert_true(c2d.body.failed)
    # object_header with huge reactors (line 560) & owner_is_only_reactor with reactors != 1 (line 584)
    var ohb = _BitBuf()
    ohb.put_bs(0)
    ohb.put_bl(999)
    ohb.put_bit(0)
    ohb.put_bit(0)
    var ohrec = _make_record(ohb, _BitBuf(), _BitBuf(), 70, False)
    var oho = 0
    var ohx = 0
    assert_false(owner_is_only_reactor(ohrec[0], ohrec[1], 2013, 10))
    assert_false(object_header(ohrec[0], ohrec[1], 2013, oho, ohx))
    # decode_dictionary_owned: wrong owner (796), huge cnt (805), exhausted strings (810)
    var ddb = _BitBuf()
    ddb.put_bs(0)
    ddb.put_bl(0)
    ddb.put_bit(1)
    ddb.put_bit(0)
    ddb.put_bl(5)
    ddb.put_bs(0)
    ddb.put_byte(0)
    var ddr = _BitBuf()
    ddr.put_handle_abs(10)
    var ddrec = _make_record(ddb, _BitBuf(), ddr, 70, True)
    var ddout = DictSubset()
    assert_false(decode_dictionary_owned(ddrec[0], ddrec[1], 2013, 99, ddout))
    ddrec = _make_record(ddb, _BitBuf(), ddr, 70, True)
    assert_false(decode_dictionary_owned(ddrec[0], ddrec[1], 2013, 10, ddout))
    var dd2b = _BitBuf()
    dd2b.put_bs(0)
    dd2b.put_bl(0)
    dd2b.put_bit(1)
    dd2b.put_bit(0)
    dd2b.put_bl(1)
    dd2b.put_bs(0)
    dd2b.put_byte(0)
    var dd2r = _BitBuf()
    dd2r.put_handle_abs(10)
    dd2r.put_handle_abs(20)
    var dd2s = _BitBuf()
    dd2s.put_text("k")
    var dd2rec = _make_record(dd2b, dd2s, dd2r, 70, True)
    assert_true(decode_dictionary_owned(dd2rec[0], dd2rec[1], 2013, 10, ddout))
    # read_xrecord_tags: empty (896), huge len (901), trailing trunc (907), slen ovf v2007/v2004 (936,951), 310 ovf (1002), 330 hlen>8 (1010)
    var xempty = _make_record(_BitBuf(), _BitBuf(), _BitBuf(), 70, False)
    var xte = MlTags()
    assert_false(read_xrecord_tags(xempty[0], xempty[1], 2013, xte))
    var xhlen = _BitBuf()
    xhlen.put_bs(0)
    xhlen.put_bl(999)
    var xhlrec = _make_record(xhlen, _BitBuf(), _BitBuf(), 70, False)
    assert_false(read_xrecord_tags(xhlrec[0], xhlrec[1], 2013, xte))
    var xtrunc = _BitBuf()
    xtrunc.put_bs(0)
    xtrunc.put_bl(1)
    xtrunc.put_byte(1)
    var xtrrec = _make_record(xtrunc, _BitBuf(), _BitBuf(), 70, False)
    assert_false(read_xrecord_tags(xtrrec[0], xtrrec[1], 2013, xte))
    var xsov7 = _BitBuf()
    xsov7.put_bs(0)
    xsov7.put_bl(4)
    xsov7.put_le16(1)
    xsov7.put_le16(99)
    var xs7rec = _make_record(xsov7, _BitBuf(), _BitBuf(), 70, False)
    assert_false(read_xrecord_tags(xs7rec[0], xs7rec[1], 2007, xte))
    var xsov4 = _BitBuf()
    xsov4.put_bs(0)
    xsov4.put_bl(5)
    xsov4.put_le16(1)
    xsov4.put_byte(99)
    xsov4.put_le16(0)
    var xs4rec = _make_record(xsov4, _BitBuf(), _BitBuf(), 70, False)
    assert_false(read_xrecord_tags(xs4rec[0], xs4rec[1], 2004, xte))
    var x310 = _BitBuf()
    x310.put_bs(0)
    x310.put_bl(3)
    x310.put_le16(310)
    x310.put_byte(99)
    var x310rec = _make_record(x310, _BitBuf(), _BitBuf(), 70, False)
    assert_false(read_xrecord_tags(x310rec[0], x310rec[1], 2013, xte))
    var x330 = _BitBuf()
    x330.put_bs(0)
    x330.put_bl(3)
    x330.put_le16(330)
    x330.put_byte(9)
    var x330rec = _make_record(x330, _BitBuf(), _BitBuf(), 70, False)
    assert_false(read_xrecord_tags(x330rec[0], x330rec[1], 2013, xte))
    # Exercise EVERY xrecord group code (MC-DC for lines 908, 956, 971, 977, 987, 997, 1007)
    var all_str_grps: List[Int] = [
        0,
        1,
        2,
        3,
        4,
        100,
        102,
        300,
        301,
        302,
        303,
        304,
        305,
        306,
        307,
        308,
        309,
        1000,
        1001,
        1002,
        1003,
        1004,
        1005,
    ]
    var axp = _BitBuf()
    for gi in range(len(all_str_grps)):
        axp.put_le16(all_str_grps[gi])
        _put_stream_str_raw(axp, "x")
    var all_pt_grps: List[Int] = [10, 110, 210, 1010, 1011, 1012, 1013]
    for gi in range(len(all_pt_grps)):
        axp.put_le16(all_pt_grps[gi])
        for _ in range(3):
            _put_raw_f64(axp, 0.0)
    var all_rl_grps: List[Int] = [40, 140, 1040, 1041, 1042]
    for gi in range(len(all_rl_grps)):
        axp.put_le16(all_rl_grps[gi])
        _put_raw_f64(axp, 0.0)
    var all_sh_grps: List[Int] = [60, 170, 270, 1070]
    for gi in range(len(all_sh_grps)):
        axp.put_le16(all_sh_grps[gi])
        axp.put_le16(0)
    var all_lg_grps: List[Int] = [90, 420, 440, 1071]
    for gi in range(len(all_lg_grps)):
        axp.put_le16(all_lg_grps[gi])
        axp.put_le32(0)
    var all_by_grps: List[Int] = [280, 290]
    for gi in range(len(all_by_grps)):
        axp.put_le16(all_by_grps[gi])
        axp.put_byte(0)
    axp.put_le16(390)
    axp.put_byte(0)
    axp.put_le16(160)
    axp.put_le32(0)
    axp.put_le32(0)
    var axbytes = axp.to_bytes()
    var axrb = _BitBuf()
    axrb.put_bs(0)
    axrb.put_bl(len(axbytes))
    for i in range(len(axbytes)):
        axrb.put_byte(Int(axbytes[i]))
    var axrec = _make_record(axrb, _BitBuf(), _BitBuf(), 70, False)
    var axt = MlTags()
    assert_true(read_xrecord_tags(axrec[0], axrec[1], 2013, axt))
    # Final dwg_stream lines & MC-DC flips
    var et = MlTags()
    assert_equal(et.__len__(), 0)
    assert_equal(et.find_group(10), -1)
    assert_equal(et.to_dxf_without_owner(), "")
    et.add_number(62, 1, ML_COLOR)
    et.add_point(10, v3(1.0, 2.0, 3.0))
    et.items.append(MlTag(10, 999))
    assert_true(et.to_dxf().byte_length() > 0)
    assert_true(et.to_dxf_without_owner().byte_length() > 0)
    var r_out = String()
    put_stream_real(r_out, 40, Float64(0.0) / Float64(0.0))
    assert_true(Bool(r_out.find(".0")))
    put_stream_real(r_out, 40, 1.0e20)
    var ed = DictSubset()
    assert_equal(ed.find("x"), 0)
    assert_false(ed.contains_target(1))
    assert_equal(
        utf16_units_to_string([0xD800, 0xE000]).byte_length() > 0, True
    )
    assert_equal(bytes_to_hex_upper(List[UInt8](), 0, 0), "")
    var zc = BitCursor(0, 0, 0, False)
    skip_doubles(List[UInt8](), zc, 0)
    skip_shorts(List[UInt8](), zc, 0)
    skip_longs(List[UInt8](), zc, 0)
    skip_colors(List[UInt8](), zc, 0)
    # record_strings with body.pos > 0 and bits > start - body.pos (529 c1)
    var rsb = _BitBuf()
    rsb.put_byte(0)
    rsb.put_byte(0)
    rsb.put_le16(12)
    rsb.put_bit(1)
    var rsdata = rsb.to_bytes()
    assert_true(
        record_strings(rsdata, BitCursor(0, 10, len(rsb.bits), False)).failed
    )
    # object_header with already-failed body (559 c0)
    var fb_r = ObjectRecord()
    fb_r.body = BitCursor(0, 0, 0, True)
    var fo = 0
    var fx = 0
    assert_false(object_header(List[UInt8](), fb_r, 2013, fo, fx))
    # dyn_header with reactors > 1 and missing == 0 (610 c0/c2) & reactor != owner (615)
    var dh3b = _BitBuf()
    dh3b.put_bs(0)
    dh3b.put_bl(2)
    dh3b.put_bit(0)
    dh3b.put_bit(0)
    var dh3r = _make_record(dh3b, _BitBuf(), _BitBuf(), 70, False)
    var dhr_rx = 0
    assert_false(dyn_header(dh3r[0], dh3r[1], 2013, 10, dhr_rx))
    var dh2b = _BitBuf()
    dh2b.put_bs(0)
    dh2b.put_bl(1)
    dh2b.put_bit(1)
    dh2b.put_bit(0)
    var dh2r = _BitBuf()
    dh2r.put_handle_abs(10)
    dh2r.put_handle_abs(99)
    var dh2rec = _make_record(dh2b, _BitBuf(), dh2r, 70, False)
    assert_false(dyn_header(dh2rec[0], dh2rec[1], 2013, 10, dhr_rx))
    # read_count with min_bits == 0 (708 c1), read_bytes failed/overflow/tags.failed (724 c0/c2, 741 c1)
    var rcb = _BitBuf()
    rcb.put_bl(5)
    var rc_rec = _make_record(rcb, _BitBuf(), _BitBuf(), 70, False)
    var rcd = MlDecoder(rc_rec[1], BitCursor(0, 0, 0, False), 2013)
    assert_equal(rcd.read_count(rc_rec[0], 0), 5)
    var rct = MlTags()
    rcd.read_bytes(rc_rec[0], rct, 999, False)
    assert_true(rcd.body.failed)
    rcd.read_bytes(rc_rec[0], rct, 0, False)
    var b_ok = _BitBuf()
    b_ok.put_byte(1)
    var bok_rec = _make_record(b_ok, _BitBuf(), _BitBuf(), 70, False)
    var bok_d = MlDecoder(bok_rec[1], BitCursor(0, 0, 0, False), 2013)
    var ft = MlTags()
    ft.failed = True
    bok_d.read_bytes(bok_rec[0], ft, 1, False)
    # decode_dictionary_owned: bad prefix (795), cnt=0 (807), short refs (810 c1), strings overflow (800 c2)
    var d_bad = ObjectRecord()
    d_bad.body = BitCursor(0, 0, 0, False)
    var d_out = DictSubset()
    assert_false(decode_dictionary_owned(List[UInt8](), d_bad, 2013, 0, d_out))
    var d0b = _BitBuf()
    d0b.put_bs(0)
    d0b.put_bl(0)
    d0b.put_bit(0)
    d0b.put_bit(0)
    d0b.put_bl(0)
    d0b.put_bs(0)
    d0b.put_byte(0)
    var d0r = _BitBuf()
    d0r.put_handle_abs(0)
    d0r.put_handle_abs(0)
    var d0rec = _make_record(d0b, _BitBuf(), d0r, 70, True)
    assert_true(decode_dictionary_owned(d0rec[0], d0rec[1], 2013, 0, d_out))
    var d0rec2 = _make_record(d0b, _BitBuf(), d0r, 70, True)
    var d_root = RootDictionary()
    assert_true(decode_root_dictionary(d0rec2[0], d0rec2[1], 2013, d_root))
    var d_bad_pref = _BitBuf()
    d_bad_pref.put_bs(0)
    d_bad_pref.put_bl(999)
    d_bad_pref.put_bit(0)
    d_bad_pref.put_bit(0)
    var dbp_rec = _make_record(d_bad_pref, _BitBuf(), _BitBuf(), 70, True)
    assert_false(
        decode_dictionary_owned(dbp_rec[0], dbp_rec[1], 2013, 0, d_out)
    )
    var d_ov = _BitBuf()
    d_ov.put_bs(0)
    d_ov.put_bl(0)
    d_ov.put_bit(1)
    d_ov.put_bit(0)
    d_ov.put_bl(2)
    d_ov.put_bs(0)
    d_ov.put_byte(0)
    var d_ovr = _BitBuf()
    d_ovr.put_handle_abs(0)
    d_ovr.put_handle_abs(1)
    d_ovr.put_handle_abs(2)
    var d_ovrec = _make_record(d_ov, _BitBuf(), d_ovr, 70, True)
    assert_false(
        decode_dictionary_owned(d_ovrec[0], d_ovrec[1], 2013, 0, d_out)
    )
    # read_xrecord_tags: length overflow (900 c0), truncated group (904/906), tags.failed (904 c2), hlen > 8 (1009 c1)
    var xov = _BitBuf()
    xov.put_bs(0)
    xov.put_bl(999)
    var xov_rec = _make_record(xov, _BitBuf(), _BitBuf(), 70, False)
    assert_false(read_xrecord_tags(xov_rec[0], xov_rec[1], 2013, axt))
    var xtf = _BitBuf()
    xtf.put_bs(0)
    xtf.put_bl(2)
    xtf.put_le16(70)
    var xtf_rec = _make_record(xtf, _BitBuf(), _BitBuf(), 70, False)
    assert_false(read_xrecord_tags(xtf_rec[0], xtf_rec[1], 2013, axt))
    var xft = MlTags()
    xft.failed = True
    var xft_b = _BitBuf()
    xft_b.put_bs(0)
    var xft_rec = _make_record(xft_b, _BitBuf(), _BitBuf(), 70, False)
    assert_false(read_xrecord_tags(xft_rec[0], xft_rec[1], 2013, xft))
    var xh9 = _BitBuf()
    xh9.put_bs(0)
    xh9.put_bl(12)
    xh9.put_le16(330)
    xh9.put_byte(9)
    for _ in range(9):
        xh9.put_byte(0)
    var xh9_rec = _make_record(xh9, _BitBuf(), _BitBuf(), 70, False)
    assert_false(read_xrecord_tags(xh9_rec[0], xh9_rec[1], 2013, axt))
    # read_xrecord_tags 1-byte truncated at end (904 c0) with extra body byte
    var x1b = _BitBuf()
    x1b.put_bs(0)
    x1b.put_bl(1)
    x1b.put_byte(0)
    x1b.put_byte(0)
    var x1b_rec = _make_record(x1b, _BitBuf(), _BitBuf(), 70, False)
    assert_false(read_xrecord_tags(x1b_rec[0], x1b_rec[1], 2013, axt))
    # Final MC-DC flips: object_header/dyn_header body.failed, missing==0, reactors==0, dict body/refs.failed, xrecord groups
    var oh_tr = _BitBuf()
    oh_tr.put_bs(0)
    var oh_tr_rec = _make_record(oh_tr, _BitBuf(), _BitBuf(), 70, False)
    assert_false(object_header(oh_tr_rec[0], oh_tr_rec[1], 2013, fo, fx))
    var dh_tr_rec = _make_record(oh_tr, _BitBuf(), _BitBuf(), 70, False)
    assert_false(dyn_header(dh_tr_rec[0], dh_tr_rec[1], 2013, 10, dhr_rx))
    var dh_m0 = _BitBuf()
    dh_m0.put_bs(0)
    dh_m0.put_bl(0)
    dh_m0.put_bit(0)
    dh_m0.put_bit(0)
    var dh_m0_rec = _make_record(dh_m0, _BitBuf(), _BitBuf(), 70, False)
    assert_false(dyn_header(dh_m0_rec[0], dh_m0_rec[1], 2013, 10, dhr_rx))
    var dh_r0 = _BitBuf()
    dh_r0.put_bs(0)
    dh_r0.put_bl(0)
    dh_r0.put_bit(1)
    dh_r0.put_bit(0)
    var dh_r0_refs = _BitBuf()
    dh_r0_refs.put_handle_abs(10)
    var dh_r0_rec = _make_record(dh_r0, _BitBuf(), dh_r0_refs, 70, False)
    assert_true(dyn_header(dh_r0_rec[0], dh_r0_rec[1], 2013, 10, dhr_rx))
    # dict body.failed (798 c0), dict refs.failed (808 c1), root dict unknown key (878)
    var d_bf = _BitBuf()
    d_bf.put_bs(0)
    d_bf.put_bl(0)
    d_bf.put_bit(1)
    d_bf.put_bit(0)
    var d_bfr = _BitBuf()
    d_bfr.put_handle_abs(0)
    var d_bf_rec = _make_record(d_bf, _BitBuf(), d_bfr, 70, True)
    assert_false(
        decode_dictionary_owned(d_bf_rec[0], d_bf_rec[1], 2013, 0, d_out)
    )
    var d_rf = _BitBuf()
    d_rf.put_bs(0)
    d_rf.put_bl(0)
    d_rf.put_bit(1)
    d_rf.put_bit(0)
    d_rf.put_bl(1)
    d_rf.put_bs(0)
    d_rf.put_byte(0)
    var d_rfs = _BitBuf()
    d_rfs.put_text("K")
    var d_rfr = _BitBuf()
    d_rfr.put_handle_abs(0)
    d_rfr.put_byte(
        0x02
    )  # 2-byte handle header with only 1 byte left -> fails inside take_handle
    var d_rf_rec = _make_record(d_rf, d_rfs, d_rfr, 70, True)
    assert_false(
        decode_dictionary_owned(d_rf_rec[0], d_rf_rec[1], 2013, 0, d_out)
    )
    var d_unk_b = _BitBuf()
    d_unk_b.put_bs(0)
    d_unk_b.put_bl(0)
    d_unk_b.put_bit(1)
    d_unk_b.put_bit(0)
    d_unk_b.put_bl(1)
    d_unk_b.put_bs(0)
    d_unk_b.put_byte(0)
    var d_unk_s = _BitBuf()
    d_unk_s.put_text("UNKNOWN_DICT_KEY")
    var d_unk_r = _BitBuf()
    d_unk_r.put_handle_abs(0)
    d_unk_r.put_handle_abs(42)
    var d_unk_rec = _make_record(d_unk_b, d_unk_s, d_unk_r, 70, True)
    assert_true(
        decode_root_dictionary(d_unk_rec[0], d_unk_rec[1], 2013, d_root)
    )
    # read_xrecord_tags missing length (898 c0), group=5, 19, 1004 len=0, 1 len=0, 310 len=0, 330 hlen=0, 390 hlen=0, v2000 len=0, 169
    var xnl = _BitBuf()
    xnl.put_bs(0)
    var xnl_rec = _make_record(xnl, _BitBuf(), _BitBuf(), 70, False)
    assert_false(read_xrecord_tags(xnl_rec[0], xnl_rec[1], 2013, axt))
    var xg = _BitBuf()
    xg.put_le16(1)
    xg.put_le16(0)
    xg.put_le16(1004)
    xg.put_le16(0)
    xg.put_le16(310)
    xg.put_byte(0)
    xg.put_le16(330)
    xg.put_byte(0)
    xg.put_le16(160)
    xg.put_le32(0)
    xg.put_le32(0)
    xg.put_le16(169)
    xg.put_le32(0)
    xg.put_le32(0)
    xg.put_le16(19)  # invalid group (1013 c0 False)
    var xgb = xg.to_bytes()
    var xgrb = _BitBuf()
    xgrb.put_bs(0)
    xgrb.put_bl(len(xgb))
    for i in range(len(xgb)):
        xgrb.put_byte(Int(xgb[i]))
    var xgr_rec = _make_record(xgrb, _BitBuf(), _BitBuf(), 70, False)
    var xgt = MlTags()
    assert_false(read_xrecord_tags(xgr_rec[0], xgr_rec[1], 2013, xgt))
    var xv0 = _BitBuf()
    xv0.put_le16(1)
    xv0.put_byte(0)
    xv0.put_le16(0)
    var xv0b = xv0.to_bytes()
    var xv0rb = _BitBuf()
    xv0rb.put_bs(0)
    xv0rb.put_bl(len(xv0b))
    for i in range(len(xv0b)):
        xv0rb.put_byte(Int(xv0b[i]))
    var xv0_rec = _make_record(xv0rb, _BitBuf(), _BitBuf(), 70, False)
    var xv0t = MlTags()
    assert_true(read_xrecord_tags(xv0_rec[0], xv0_rec[1], 2004, xv0t))
    # read_xrecord_tags group bounds (10, 40, 60, 90, 280, 310, 390) with bad/alt values
    var xmb = _BitBuf()
    xmb.put_le16(10)
    for _ in range(3):
        xmb.put_le32(0)
        xmb.put_le32(0)
    xmb.put_le16(40)
    xmb.put_le32(0)
    xmb.put_le32(0)
    xmb.put_le16(60)
    xmb.put_le16(1)
    xmb.put_le16(90)
    xmb.put_le32(1)
    xmb.put_le16(290)
    xmb.put_byte(1)
    xmb.put_le16(390)
    xmb.put_byte(1)
    xmb.put_byte(5)
    var xmb_bytes = xmb.to_bytes()
    var xmrb = _BitBuf()
    xmrb.put_bs(0)
    xmrb.put_bl(len(xmb_bytes))
    for i in range(len(xmb_bytes)):
        xmrb.put_byte(Int(xmb_bytes[i]))
    var xmr_rec = _make_record(xmrb, _BitBuf(), _BitBuf(), 70, False)
    var xmt = MlTags()
    assert_true(read_xrecord_tags(xmr_rec[0], xmr_rec[1], 2013, xmt))
    # Additional XRecord MC-DC flips: c.failed in loop (group 40 w/ 4 bytes), group=5, 110, 270, 280, 440, 390 short/overflow
    var xc_b = _BitBuf()
    xc_b.put_le16(40)
    xc_b.put_le32(0)
    var xc_bytes = xc_b.to_bytes()
    var xcrb = _BitBuf()
    xcrb.put_bs(0)
    xcrb.put_bl(len(xc_bytes))
    for i in range(len(xc_bytes)):
        xcrb.put_byte(Int(xc_bytes[i]))
    var xcr_rec = _make_record(xcrb, _BitBuf(), _BitBuf(), 70, False)
    var xct = MlTags()
    assert_false(read_xrecord_tags(xcr_rec[0], xcr_rec[1], 2013, xct))
    var xh_b = _BitBuf()
    xh_b.put_le16(390)
    xh_b.put_byte(2)
    xh_b.put_byte(0)
    var xh_bytes = xh_b.to_bytes()
    var xhrb = _BitBuf()
    xhrb.put_bs(0)
    xhrb.put_bl(len(xh_bytes))
    for i in range(len(xh_bytes)):
        xhrb.put_byte(Int(xh_bytes[i]))
    var xhr_rec = _make_record(xhrb, _BitBuf(), _BitBuf(), 70, False)
    var xht = MlTags()
    assert_false(read_xrecord_tags(xhr_rec[0], xhr_rec[1], 2013, xht))
    var xk_b = _BitBuf()
    xk_b.put_le16(5)
    xk_b.put_le16(0)
    xk_b.put_le16(110)
    for _ in range(3):
        xk_b.put_le32(0)
        xk_b.put_le32(0)
    xk_b.put_le16(270)
    xk_b.put_le16(1)
    xk_b.put_le16(280)
    xk_b.put_byte(1)
    xk_b.put_le16(440)
    xk_b.put_le32(1)
    xk_b.put_le16(1070)
    xk_b.put_le16(1)
    xk_b.put_le16(1071)
    xk_b.put_le32(1)
    xk_b.put_le16(390)
    xk_b.put_byte(1)
    xk_b.put_byte(2)
    var xk_bytes = xk_b.to_bytes()
    var xkrb = _BitBuf()
    xkrb.put_bs(0)
    xkrb.put_bl(len(xk_bytes))
    for i in range(len(xk_bytes)):
        xkrb.put_byte(Int(xk_bytes[i]))
    var xkr_rec = _make_record(xkrb, _BitBuf(), _BitBuf(), 70, False)
    var xkt = MlTags()
    assert_true(read_xrecord_tags(xkr_rec[0], xkr_rec[1], 2013, xkt))
    # Invalid groups that flip MC-DC lower bounds (975 c4, 985 c4, 995 c2, 1005 c2)
    var bad_gs: List[Int] = [269, 439, 200, 380]
    for bi in range(len(bad_gs)):
        var bg_b = _BitBuf()
        bg_b.put_bs(0)
        bg_b.put_bl(2)
        bg_b.put_le16(bad_gs[bi])
        var bg_rec = _make_record(bg_b, _BitBuf(), _BitBuf(), 70, False)
        var bg_t = MlTags()
        assert_false(read_xrecord_tags(bg_rec[0], bg_rec[1], 2013, bg_t))


def _put_linked_format(
    mut b: _BitBuf, mut s: _BitBuf, mut r: _BitBuf, mask: Int = 0
):
    b.put_bl(mask)
    b.put_bl(FORMAT_FLAG_AUTO_WRAP)
    b.put_bl(1)
    b.put_bl(0)
    s.put_text("fmt")
    b.put_bd(0.0)
    b.put_bd(1.0)
    b.put_bl(1)
    _put_cmc(b, s, 0xC20000FF, 0)
    r.put_handle_abs(5)
    b.put_bd(2.0)


def _put_linked_style(
    mut b: _BitBuf,
    mut s: _BitBuf,
    mut r: _BitBuf,
    present: Int = 1,
    margins: Int = 1,
    borders: Int = 1,
    edges: Int = BORDER_FULL_MASK,
    mask: Int = 0,
):
    b.put_bl(0)
    b.put_bs(present)
    if present != 0:
        b.put_bl(mask)
        b.put_bl(0)
        _put_cmc(b, s, 0xC8000000, 0)
        b.put_bl(0)
        _put_linked_format(b, s, r, mask)
        b.put_bs(margins)
        if (margins & 1) != 0:
            for _ in range(6):
                b.put_bd(0.5)
        b.put_bl(borders)
        for bi in range(borders):
            var e = 0 if (borders > 1 and bi == 1) else edges
            b.put_bl(e)
            if e == 0:
                continue
            b.put_bl(BORDER_FULL_MASK)
            b.put_bl(0)
            _put_cmc(b, s, 0xC0000000, 0)
            b.put_bl(15)
            r.put_handle_abs(0)
            b.put_bl(0)
            b.put_bd(0.0)


def _put_empty_custom_data(mut b: _BitBuf):
    b.put_bl(0)


def _put_linked_table_stream_buf(
    mut b: _BitBuf,
    mut s: _BitBuf,
    mut r: _BitBuf,
    cell_kind: Int = LINKED_CONTENT_VALUE,
):
    s.put_text("name")
    s.put_text("desc")
    b.put_bl(1)  # cols=1
    s.put_text("col0")
    b.put_bl(0)
    _put_empty_custom_data(b)
    _put_linked_style(
        b, s, r, present=1, margins=1, borders=2, mask=FORMAT_MASK_TEXT_HEIGHT
    )
    b.put_bl(0)
    b.put_bd(10.0)
    b.put_bl(1)  # rows=1
    b.put_bl(1)  # row cols=1
    # cell
    b.put_bl(0)
    s.put_text("c")
    b.put_bl(0)
    _put_empty_custom_data(b)
    b.put_bl(1)  # linked=1
    r.put_handle_abs(8)
    b.put_bl(0)
    b.put_bl(0)
    b.put_bl(0)
    b.put_bl(1)  # 1 content
    b.put_bl(cell_kind)
    if cell_kind == LINKED_CONTENT_VALUE:
        b.put_bl(0)
        b.put_bl(0)
        b.put_bl(42)
        b.put_bl(0)
        s.put_text("u")
        s.put_text("v")
    elif cell_kind == LINKED_CONTENT_FIELD or cell_kind == LINKED_CONTENT_BLOCK:
        r.put_handle_abs(9)
    b.put_bl(1 if cell_kind == LINKED_CONTENT_BLOCK else 0)  # attrs
    if cell_kind == LINKED_CONTENT_BLOCK:
        r.put_handle_abs(11)
        s.put_text("attr")
        b.put_bl(0)
    b.put_bs(1)
    _put_linked_format(
        b,
        s,
        r,
        FORMAT_MASK_ALIGNMENT
        | FORMAT_MASK_COLOR
        | FORMAT_MASK_TEXT_STYLE
        | FORMAT_MASK_BACKGROUND
        | FORMAT_MASK_DATA_TYPE
        | FORMAT_MASK_UNIT_TYPE
        | FORMAT_MASK_ROTATION,
    )
    _put_linked_style(b, s, r, present=1, margins=0, borders=1)
    b.put_bl(0)
    b.put_bl(1)  # has geom=1
    b.put_bl(0)
    b.put_bd(1.0)
    b.put_bd(2.0)
    b.put_bl(1)  # geom_count=1
    r.put_handle_abs(12)
    b.put_point(0.0, 0.0, 0.0)
    b.put_point(1.0, 0.0, 0.0)
    for _ in range(4):
        b.put_bd(0.0)
    b.put_bl(0)  # 95 geom
    b.put_bl(0)  # 91 row
    _put_empty_custom_data(b)
    _put_linked_style(
        b, s, r, present=1, margins=1, borders=0, mask=FORMAT_MASK_TEXT_HEIGHT
    )
    b.put_bl(0)
    b.put_bd(5.0)
    b.put_bl(0)  # link_count=0
    _put_linked_style(
        b, s, r, present=1, margins=1, borders=0, mask=FORMAT_MASK_DISABLE_TITLE
    )
    b.put_bl(1)  # merge_count=1 (1x1)
    b.put_bl(0)
    b.put_bl(0)
    b.put_bl(0)
    b.put_bl(0)
    r.put_handle_abs(50)  # style_out


def test_table_linked_full_coverage() raises:
    # 1) decode_modern_table for VALUE, FIELD, BLOCK cells + breaks + extra + v2010/v2013
    var cks: List[Int] = [
        LINKED_CONTENT_VALUE,
        LINKED_CONTENT_FIELD,
        LINKED_CONTENT_BLOCK,
    ]
    for ci in range(len(cks)):
        var b = _BitBuf()
        var s = _BitBuf()
        var r = _BitBuf()
        b.put_byte(0)
        r.put_handle_abs(1)
        b.put_bl(0)
        if ci == 0:
            b.put_bl(0)
        else:
            b.put_bit(0)
        _put_linked_table_stream_buf(b, s, r, cks[ci])
        b.put_bs(0)
        b.put_point(1.0, 0.0, 0.0)
        if ci == 0:
            b.put_bl(1)  # breaks != 0
            b.put_bl(0)
            b.put_bl(0)
            b.put_bd(1.0)
            b.put_bl(0)
            b.put_bl(0)
            b.put_bl(1)
            b.put_point(0.0, 0.0, 0.0)
            b.put_bd(1.0)
            b.put_bl(0)
            b.put_bl(1)  # extra=1
            b.put_point(0.0, 0.0, 0.0)
            b.put_bl(0)
            b.put_bl(0)
        else:
            b.put_bl(0)
            b.put_bl(0)
        var rec = _make_record(b, s, r, 70, True)
        var str = record_strings(rec[0], rec[1].body)
        var d = MlDecoder(rec[1], str, 2013 if ci == 0 else 2010)
        d.body.end = str.pos
        var pl = LinkedTablePayload()
        assert_true(
            decode_modern_table(rec[0], d, 2013 if ci == 0 else 2010, pl)
        )

    # 2) decode_table_roundtrip_xrecord (valid + failures)
    var rtx = _BitBuf()
    var xp = _BitBuf()
    xp.put_le16(102)
    _put_stream_str_raw(xp, "ACAD_ROUNDTRIP_2008_TABLE_ENTITY")
    xp.put_le16(360)
    xp.put_le32(10)
    xp.put_le32(0)
    xp.put_le16(361)
    xp.put_le32(20)
    xp.put_le32(0)
    xp.put_le16(70)
    xp.put_le16(0xFFFF)
    xp.put_le16(90)
    xp.put_le32(0xFFFFFFFF)
    xp.put_le16(10)
    for _ in range(3):
        _put_raw_f64(xp, 1.0)
    var xpb = xp.to_bytes()
    rtx.put_bl(len(xpb))
    for i in range(len(xpb)):
        rtx.put_byte(Int(xpb[i]))
    rtx.put_bs(1)
    var rtrec = _make_record(rtx, _BitBuf(), _BitBuf(), 70, False)
    var rtpl = LinkedTablePayload()
    assert_true(decode_table_roundtrip_xrecord(rtrec[0], rtrec[1], rtpl))
    assert_equal(rtpl.content_handle, 10)
    assert_equal(rtpl.geometry_handle, 20)
    var rtb = _make_record(_BitBuf(), _BitBuf(), _BitBuf(), 70, False)
    assert_false(decode_table_roundtrip_xrecord(rtb[0], rtb[1], rtpl))

    # 3) decode_table_geometry (valid 1x1 + bad count)
    var gb = _BitBuf()
    var gr = _BitBuf()
    gb.put_bl(1)
    gb.put_bl(1)
    gb.put_bl(1)
    gb.put_bl(0)
    gb.put_bd(1.0)
    gb.put_bd(2.0)
    gr.put_handle_abs(5)
    gb.put_bl(1)
    gb.put_point(0.0, 0.0, 0.0)
    gb.put_point(1.0, 0.0, 0.0)
    for _ in range(4):
        gb.put_bd(0.0)
    gb.put_bl(0)
    var grec = _make_record(gb, _BitBuf(), gr, 70, False)
    var gd = MlDecoder(grec[1], BitCursor(0, 0, 0, True), 2013)
    var gtags = MlTags()
    assert_true(decode_table_geometry(grec[0], gd, 1, 1, gtags))
    var gbad = _make_record(gb, _BitBuf(), gr, 70, False)
    var gdb = MlDecoder(gbad[1], BitCursor(0, 0, 0, True), 2013)
    assert_false(decode_table_geometry(gbad[0], gdb, 2, 2, gtags))

    # 4) decode_linked_table_style (valid with 3 row styles + missing row style fail)
    var sb = _BitBuf()
    var ss = _BitBuf()
    var sr = _BitBuf()
    sb.put_byte(0)
    ss.put_text("Std")
    sb.put_bl(0)
    sb.put_bl(0)
    sr.put_handle_abs(5)
    _put_linked_style(
        sb,
        ss,
        sr,
        present=1,
        margins=1,
        borders=0,
        mask=FORMAT_MASK_DISABLE_TITLE,
    )
    sb.put_bl(0)
    sb.put_bl(0)
    ss.put_text("")
    sb.put_bl(3)  # 3 row styles (ids 1,2,3 -> seen = 14)
    for rid in range(1, 4):
        sb.put_bl(rid)
        _put_linked_style(
            sb, ss, sr, present=1, margins=0, borders=1 if rid == 1 else 0
        )
        sb.put_bl(rid)
        sb.put_bl(0)
        ss.put_text("")
    var srec = _make_record(sb, ss, sr, 70, True)
    var sstr = record_strings(srec[0], srec[1].body)
    var sd = MlDecoder(srec[1], sstr, 2013)
    sd.body.end = sstr.pos
    var stags = MlTags()
    assert_true(decode_linked_table_style(srec[0], sd, stags))

    # 5) Remaining table_linked error/branch cases
    # custom data with 1 entry (347-352) + 2x2 merge (706-711) + link_count=1 (683-684) + bad cols/rows/merge/kind
    var cd_b = _BitBuf()
    var cd_s = _BitBuf()
    var cd_r = _BitBuf()
    cd_s.put_text("n")
    cd_s.put_text("d")
    cd_b.put_bl(2)  # cols=2
    for _ in range(2):
        cd_s.put_text("c")
        cd_b.put_bl(0)
        cd_b.put_bl(1)  # 1 custom data entry
        cd_s.put_text("k")
        cd_b.put_bl(0)  # flags=0
        cd_b.put_bl(0)  # kind=0
        cd_b.put_bl(1)  # val=1
        cd_b.put_bl(0)  # unit=0
        cd_s.put_text("u")
        cd_s.put_text("v")
        _put_linked_style(cd_b, cd_s, cd_r, present=0, margins=0, borders=0)
        cd_b.put_bl(0)
        cd_b.put_bd(5.0)
    cd_b.put_bl(2)  # rows=2
    for _ in range(2):
        cd_b.put_bl(2)  # row cols=2
        for _ in range(2):
            cd_b.put_bl(0)
            cd_s.put_text("c")
            cd_b.put_bl(0)
            _put_empty_custom_data(cd_b)
            cd_b.put_bl(0)  # linked=0
            cd_b.put_bl(1)
            cd_b.put_bl(LINKED_CONTENT_EMPTY)
            cd_b.put_bl(0)  # attrs=0
            cd_b.put_bs(0)  # no format
            _put_linked_style(
                cd_b,
                cd_s,
                cd_r,
                present=1,
                margins=0,
                borders=1,
                edges=BORDER_TOP,
            )
            cd_b.put_bl(0)
            cd_b.put_bl(0)  # has_geom=0
        cd_b.put_bl(0)
        _put_empty_custom_data(cd_b)
        _put_linked_style(cd_b, cd_s, cd_r, present=0, margins=0, borders=0)
        cd_b.put_bl(0)
        cd_b.put_bd(5.0)
    cd_b.put_bl(1)  # link_count=1
    cd_r.put_handle_abs(77)
    _put_linked_style(cd_b, cd_s, cd_r, present=0, margins=0, borders=0)
    cd_b.put_bl(
        1
    )  # merge_count=1 (2x2 merge -> covers merged=1, row_span=2, col_span=2)
    cd_b.put_bl(0)
    cd_b.put_bl(0)
    cd_b.put_bl(1)
    cd_b.put_bl(1)
    cd_r.put_handle_abs(50)
    var cd_rec = _make_record(cd_b, cd_s, cd_r, 70, True)
    var cd_str = record_strings(cd_rec[0], cd_rec[1].body)
    var cd_d = MlDecoder(cd_rec[1], cd_str, 2013)
    var cd_pl = LinkedTablePayload()
    var cd_st = 0
    assert_true(read_linked_table_stream(cd_rec[0], cd_d, cd_pl, cd_st))
    # cols=0 fails (605)
    var zcb = _BitBuf()
    var zcs = _BitBuf()
    zcs.put_text("n")
    zcs.put_text("d")
    zcb.put_bl(0)
    var zcrec = _make_record(zcb, zcs, _BitBuf(), 70, True)
    var zcd = MlDecoder(zcrec[1], record_strings(zcrec[0], zcrec[1].body), 2013)
    assert_false(read_linked_table_stream(zcrec[0], zcd, cd_pl, cd_st))
    # roundtrip bad header / bad word_count
    var rtw = _BitBuf()
    rtw.put_bl(999)
    var rtwrec = _make_record(rtw, _BitBuf(), _BitBuf(), 70, False)
    assert_false(decode_table_roundtrip_xrecord(rtwrec[0], rtwrec[1], rtpl))
    var rth = _BitBuf()
    rth.put_bl(4)
    rth.put_le16(102)
    rth.put_le16(0)
    var rthrec = _make_record(rth, _BitBuf(), _BitBuf(), 70, False)
    assert_false(decode_table_roundtrip_xrecord(rthrec[0], rthrec[1], rtpl))
    # style with huge row_style_count
    var sbad = _BitBuf()
    var sbs = _BitBuf()
    var sbr = _BitBuf()
    sbad.put_byte(0)
    sbs.put_text("S")
    sbad.put_bl(0)
    sbad.put_bl(0)
    sbr.put_handle_abs(5)
    _put_linked_style(sbad, sbs, sbr, present=0, margins=0, borders=0)
    sbad.put_bl(0)
    sbad.put_bl(0)
    sbs.put_text("")
    sbad.put_bl(999)
    var sbrec = _make_record(sbad, sbs, sbr, 70, True)
    var sbd = MlDecoder(sbrec[1], record_strings(sbrec[0], sbrec[1].body), 2013)
    assert_false(decode_linked_table_style(sbrec[0], sbd, stags))
    # style with missing row style (covers 953) & custom_data huge count (346)
    var sd2 = _BitBuf()
    var sd2s = _BitBuf()
    var sd2r = _BitBuf()
    sd2.put_byte(0)
    sd2s.put_text("S")
    sd2.put_bl(0)
    sd2.put_bl(0)
    sd2r.put_handle_abs(5)
    _put_linked_style(sd2, sd2s, sd2r, present=0, margins=0, borders=0)
    sd2.put_bl(0)
    sd2.put_bl(0)
    sd2s.put_text("")
    sd2.put_bl(1)
    sd2.put_bl(1)
    _put_linked_style(sd2, sd2s, sd2r, present=0, margins=0, borders=0)
    sd2.put_bl(1)
    sd2.put_bl(0)
    sd2s.put_text("")
    var sd2rec = _make_record(sd2, sd2s, sd2r, 70, True)
    var sd2d = MlDecoder(
        sd2rec[1], record_strings(sd2rec[0], sd2rec[1].body), 2013
    )
    # 7) Final table_linked.mojo lines & MC-DC flips
    var tpl = LinkedTablePayload()
    var tst = 0
    # Fix border_count=7 (no leading byte -> 319) + border_count=6 w/ short body (216 c2)
    var b_b7b = _BitBuf()
    var s_b7b = _BitBuf()
    var r_b7b = _BitBuf()
    s_b7b.put_text("n")
    s_b7b.put_text("d")
    b_b7b.put_bl(1)
    s_b7b.put_text("c")
    b_b7b.put_bl(0)
    _put_empty_custom_data(b_b7b)
    b_b7b.put_bl(0)
    b_b7b.put_bs(1)
    b_b7b.put_bl(0)
    b_b7b.put_bl(0)
    _put_cmc(b_b7b, s_b7b, 0xC8000000, 0)
    b_b7b.put_bl(0)
    _put_linked_format(b_b7b, s_b7b, r_b7b, 0)
    b_b7b.put_bs(0)
    b_b7b.put_bl(7)
    var b7brec = _make_record(b_b7b, s_b7b, r_b7b, 70, True)
    var b7bd = MlDecoder(
        b7brec[1], record_strings(b7brec[0], b7brec[1].body), 2013
    )
    b7bd.body.end = b7bd.strings.pos
    assert_false(read_linked_table_stream(b7brec[0], b7bd, tpl, tst))
    var b_b6 = _BitBuf()
    var s_b6 = _BitBuf()
    var r_b6 = _BitBuf()
    s_b6.put_text("n")
    s_b6.put_text("d")
    b_b6.put_bl(1)
    s_b6.put_text("c")
    b_b6.put_bl(0)
    _put_empty_custom_data(b_b6)
    b_b6.put_bl(0)
    b_b6.put_bs(1)
    b_b6.put_bl(0)
    b_b6.put_bl(0)
    _put_cmc(b_b6, s_b6, 0xC8000000, 0)
    b_b6.put_bl(0)
    _put_linked_format(b_b6, s_b6, r_b6, 0)
    b_b6.put_bs(0)
    b_b6.put_bl(6)  # fits max_allowed=6, fails remaining bits (216 c2)
    var b6rec = _make_record(b_b6, s_b6, r_b6, 70, True)
    var b6d = MlDecoder(b6rec[1], record_strings(b6rec[0], b6rec[1].body), 2013)
    b6d.body.end = b6d.strings.pos
    assert_false(read_linked_table_stream(b6rec[0], b6d, tpl, tst))
    # read_linked_format with failed strings (277 False)
    var rf_b = _BitBuf()
    var rf_s = _BitBuf()
    var rf_r = _BitBuf()
    _put_linked_format(rf_b, rf_s, rf_r, 0)
    var rf_rec = _make_record(rf_b, rf_s, rf_r, 70, False)
    var rf_d = MlDecoder(rf_rec[1], BitCursor(0, 0, 0, True), 2013)
    var rf_t = MlTags()
    var rf_fmt = LinkedFormat()
    read_linked_format(rf_rec[0], rf_d, rf_t, rf_fmt)
    # cols=2 truncated in col 0 (603), rows*cols > 50000 (624 c2), rows=2 truncated (637), cols=2 truncated cell (644)
    var b_c2t = _BitBuf()
    var s_c2t = _BitBuf()
    s_c2t.put_text("n")
    s_c2t.put_text("d")
    b_c2t.put_bl(2)
    s_c2t.put_text("c")
    b_c2t.put_bl(0)
    var c2trec = _make_record(b_c2t, s_c2t, _BitBuf(), 70, True)
    var c2td = MlDecoder(
        c2trec[1], record_strings(c2trec[0], c2trec[1].body), 2013
    )
    c2td.body.end = c2td.strings.pos
    assert_false(read_linked_table_stream(c2trec[0], c2td, tpl, tst))
    # 2x2 cell table: BLOCK w/ attrs=0 (515), EMPTY+VALUE (385, 388), geom=0 (433), geom=1 trunc (435),
    # cell content=2 trunc (377), border visible=1 (481 c1), refs.failed at link_count (675 c0),
    # merge_count=1 trunc (689), left>right / bottom>=rows / right>=cols (694 c1/c2/c3), merged!=0 (699 c0),
    # body/strings/refs failed at 708
    for km in range(13):
        var bb = _BitBuf()
        var ss = _BitBuf()
        var rr = _BitBuf()
        ss.put_text("n")
        ss.put_text("d")
        var nc = 2 if (km == 1 or km == 2 or km == 7 or km == 12) else 1
        bb.put_bl(nc)
        for _ in range(nc):
            ss.put_text("c")
            bb.put_bl(0)
            _put_empty_custom_data(bb)
            _put_linked_style(bb, ss, rr, present=0, margins=0, borders=0)
            bb.put_bl(0)
            bb.put_bd(10.0)
        var nr = 2 if (km == 0 or km == 7 or km == 12) else 1
        bb.put_bl(nr)
        if km == 0:
            # row 0 truncates inside cell
            bb.put_bl(1)
            bb.put_bl(0)
            ss.put_text("c")
            bb.put_bl(0)
            _put_empty_custom_data(bb)
            bb.put_bl(0)
            bb.put_bl(99999)
        elif km == 1:
            # row_cols=2, cell 0 truncates so cell 1 hits 644
            bb.put_bl(2)
            bb.put_bl(0)
            ss.put_text("c")
            bb.put_bl(0)
            _put_empty_custom_data(bb)
            bb.put_bl(0)
            bb.put_bl(99999)
        elif km == 2:
            # 2 cols, cell 0 ok w/ BLOCK attrs=0 (515), cell 1 w/ EMPTY + VALUE (385, 388) + border visible=1
            bb.put_bl(2)
            # cell 0
            bb.put_bl(0)
            ss.put_text("c")
            bb.put_bl(0)
            _put_empty_custom_data(bb)
            bb.put_bl(0)
            bb.put_bl(1)
            bb.put_bl(LINKED_CONTENT_BLOCK)
            rr.put_handle_abs(9)
            bb.put_bl(0)  # attrs=0 (515)
            bb.put_bs(0)
            _put_linked_style(
                bb, ss, rr, present=1, margins=0, borders=1, edges=BORDER_TOP
            )
            bb.put_bl(0)
            bb.put_bl(0)
            # cell 1
            bb.put_bl(0)
            ss.put_text("c")
            bb.put_bl(0)
            _put_empty_custom_data(bb)
            bb.put_bl(0)
            bb.put_bl(2)
            bb.put_bl(LINKED_CONTENT_EMPTY)
            bb.put_bl(0)
            bb.put_bs(0)
            bb.put_bl(LINKED_CONTENT_VALUE)
            bb.put_bl(0)
            bb.put_bl(0)
            bb.put_bl(1)
            bb.put_bl(0)
            ss.put_text("")
            ss.put_text("")
            bb.put_bl(0)
            bb.put_bs(0)
            # style with visible=1 (481 c1)
            bb.put_bl(0)
            bb.put_bs(1)
            bb.put_bl(0)
            bb.put_bl(0)
            _put_cmc(bb, ss, 0xC8000000, 0)
            bb.put_bl(0)
            _put_linked_format(bb, ss, rr, 0)
            bb.put_bs(0)
            bb.put_bl(1)
            bb.put_bl(BORDER_TOP)
            bb.put_bl(BORDER_FULL_MASK)
            bb.put_bl(0)
            _put_cmc(bb, ss, 0xC0000000, 0)
            bb.put_bl(15)
            rr.put_handle_abs(0)
            bb.put_bl(1)  # visible != 0 (481 c1)
            bb.put_bd(0.0)
            bb.put_bl(0)
            bb.put_bl(1)
            bb.put_bl(0)
            bb.put_bd(1.0)
            bb.put_bd(2.0)
            bb.put_bl(0)  # geom_count=0 (433)
            rr.put_handle_abs(12)
            bb.put_bl(0)
            _put_empty_custom_data(bb)
            _put_linked_style(bb, ss, rr, present=0, margins=0, borders=0)
            bb.put_bl(0)
            bb.put_bd(5.0)
            bb.put_bl(0)
            _put_linked_style(bb, ss, rr, present=0, margins=0, borders=0)
            bb.put_bl(0)
            rr.put_handle_abs(50)
        elif km == 3:
            # cell content=2 truncating after content 0 (377)
            bb.put_bl(1)
            bb.put_bl(0)
            ss.put_text("c")
            bb.put_bl(0)
            _put_empty_custom_data(bb)
            bb.put_bl(0)
            bb.put_bl(2)
            bb.put_bl(99)
        elif km == 4:
            # geom_count=2 truncating inside geom 0 (435)
            bb.put_bl(1)
            bb.put_bl(0)
            ss.put_text("c")
            bb.put_bl(0)
            _put_empty_custom_data(bb)
            bb.put_bl(0)
            bb.put_bl(0)
            _put_linked_style(bb, ss, rr, present=0, margins=0, borders=0)
            bb.put_bl(0)
            bb.put_bl(1)
            bb.put_bl(0)
            bb.put_bd(1.0)
            bb.put_bd(2.0)
            bb.put_bl(2)
            rr.put_handle_abs(12)
            bb.put_point(0.0, 0.0, 0.0)
            bb.put_point(1.0, 0.0, 0.0)
        elif km >= 5 and km <= 12:
            # full rows with configurable merge/refs/strings/body errors
            for _ in range(nr):
                bb.put_bl(nc)
                for _ in range(nc):
                    bb.put_bl(0)
                    ss.put_text("c")
                    bb.put_bl(0)
                    _put_empty_custom_data(bb)
                    bb.put_bl(0)
                    bb.put_bl(0)
                    _put_linked_style(
                        bb, ss, rr, present=0, margins=0, borders=0
                    )
                    bb.put_bl(0)
                    bb.put_bl(0)
                bb.put_bl(0)
                _put_empty_custom_data(bb)
                _put_linked_style(bb, ss, rr, present=0, margins=0, borders=0)
                bb.put_bl(0)
                bb.put_bd(5.0)
            bb.put_bl(0)
            _put_linked_style(bb, ss, rr, present=0, margins=0, borders=0)
            if km == 5:
                bb.put_bl(2)  # merge_count=2 truncated (689)
            elif km == 6:
                bb.put_bl(1)
                bb.put_bl(0)
                bb.put_bl(1)
                bb.put_bl(0)
                bb.put_bl(0)  # left > right (694 c1)
            elif km == 7:
                bb.put_bl(1)
                bb.put_bl(0)
                bb.put_bl(0)
                bb.put_bl(2)
                bb.put_bl(0)  # bottom >= rows (694 c2)
            elif km == 8:
                bb.put_bl(1)
                bb.put_bl(0)
                bb.put_bl(0)
                bb.put_bl(0)
                bb.put_bl(2)  # right >= cols (694 c3)
            elif km == 9:
                bb.put_bl(0)  # refs truncated -> 708 c2
            elif km == 10:
                bb.put_bl(0)
                rr.put_handle_abs(50)
            elif km == 11:
                bb.put_bl(0)
                rr.put_handle_abs(50)
            elif km == 12:
                # 2x2 merge then overlapping (1,1) -> cells[idx].merged != 0 (699 c0)
                bb.put_bl(2)
                bb.put_bl(0)
                bb.put_bl(0)
                bb.put_bl(1)
                bb.put_bl(1)
                bb.put_bl(1)
                bb.put_bl(1)
                bb.put_bl(1)
                bb.put_bl(1)
                rr.put_handle_abs(50)
            if km >= 5 and km <= 8:
                rr.put_handle_abs(50)
        var km_rec = _make_record(bb, ss, rr, 70, True)
        var km_str = record_strings(km_rec[0], km_rec[1].body)
        if km == 10:
            km_str.failed = True
        var km_d = MlDecoder(km_rec[1], km_str, 2013)
        km_d.body.end = km_str.pos
        if km == 11:
            km_d.refs.failed = True
        if km == 2:
            assert_true(read_linked_table_stream(km_rec[0], km_d, tpl, tst))
        else:
            assert_false(read_linked_table_stream(km_rec[0], km_d, tpl, tst))
    # decode_modern_table: breaks=1 break_count=99999 (766), break_count=0 (767), extra=99999 (773)
    for dm in range(3):
        var bb = _BitBuf()
        var ss = _BitBuf()
        var rr = _BitBuf()
        bb.put_byte(0)
        rr.put_handle_abs(1)
        bb.put_bl(0)
        bb.put_bl(0)
        _put_linked_table_stream_buf(bb, ss, rr, LINKED_CONTENT_VALUE)
        bb.put_bs(0)
        bb.put_point(1.0, 0.0, 0.0)
        if dm == 0:
            bb.put_bl(1)
            bb.put_bl(0)
            bb.put_bl(0)
            bb.put_bd(0.0)
            bb.put_bl(0)
            bb.put_bl(0)
            bb.put_bl(99999)  # break_count overflow (766)
        elif dm == 1:
            bb.put_bl(1)
            bb.put_bl(0)
            bb.put_bl(0)
            bb.put_bd(0.0)
            bb.put_bl(0)
            bb.put_bl(0)
            bb.put_bl(0)  # break_count=0 (767)
            bb.put_bl(0)
        else:
            bb.put_bl(0)
            bb.put_bl(99999)  # extra overflow (773)
        var drec = _make_record(bb, ss, rr, 70, True)
        var dstr = record_strings(drec[0], drec[1].body)
        var dd = MlDecoder(drec[1], dstr, 2013)
        dd.body.end = dstr.pos
        if dm == 1:
            assert_true(decode_modern_table(drec[0], dd, 2013, rtpl))
        else:
            assert_false(decode_modern_table(drec[0], dd, 2013, rtpl))
    # roundtrip: surrogate char (808 c0) + unit==0 (806) + 70 positive + 90 positive + content_handle==0 (812 c1, 823, 828)
    var rth3 = _BitBuf()
    var rth3_hdr = "ACAD_ROUNDTRIP_2008_TABLE_ENTITY"
    rth3.put_le16(102)
    rth3.put_le16(rth3_hdr.byte_length() + 2)
    rth3.put_le16(0)  # unit == 0 (806 False)
    var rth3_b = rth3_hdr.as_bytes()
    for i in range(len(rth3_b)):
        rth3.put_le16(Int(rth3_b[i]))
    rth3.put_le16(102)
    rth3.put_le16(
        0xD800
    )  # surrogate? Wait 808 is in header loop, so put in header -> fails header==...
    rth3.put_le16(360)
    rth3.put_le32(0)
    rth3.put_le32(0)
    var rth3_bytes = rth3.to_bytes()
    var rth3_rb = _BitBuf()
    rth3_rb.put_bl(len(rth3_bytes))
    for i in range(len(rth3_bytes)):
        rth3_rb.put_byte(Int(rth3_bytes[i]))
    rth3_rb.put_bs(0)
    var rth3_rec = _make_record(rth3_rb, _BitBuf(), _BitBuf(), 70, False)
    assert_false(decode_table_roundtrip_xrecord(rth3_rec[0], rth3_rec[1], rtpl))
    var rth4 = _BitBuf()
    rth4.put_le16(102)
    rth4.put_le16(1)
    rth4.put_le16(0xD800)  # surrogate in header (808 c0)
    var rth4_bytes = rth4.to_bytes()
    var rth4_rb = _BitBuf()
    rth4_rb.put_bl(len(rth4_bytes))
    for i in range(len(rth4_bytes)):
        rth4_rb.put_byte(Int(rth4_bytes[i]))
    rth4_rb.put_bs(0)
    var rth4_rec = _make_record(rth4_rb, _BitBuf(), _BitBuf(), 70, False)
    assert_false(decode_table_roundtrip_xrecord(rth4_rec[0], rth4_rec[1], rtpl))
    # decode_table_geometry: wrong rows (859 c1), wrong cols (859 c2), count=0 (866), edge_count=0 (877), edge_count=2 trunc (879)
    var gmt2 = MlTags()
    for gm in range(4):
        var bb = _BitBuf()
        var rr = _BitBuf()
        bb.put_bl(0 if gm == 2 else (2 if gm == 0 else 1))
        bb.put_bl(0 if gm == 2 else (2 if gm == 1 else 1))
        bb.put_bl(0 if gm == 2 else 1)
        if gm >= 2:
            bb.put_bl(0)
            bb.put_bd(0.0)
            bb.put_bd(0.0)
            rr.put_handle_abs(1)
            bb.put_bl(2 if gm == 3 else 0)
            if gm == 3:
                bb.put_point(0.0, 0.0, 0.0)
                bb.put_point(1.0, 0.0, 0.0)
        var grec = _make_record(bb, _BitBuf(), rr, 70, False)
        var gd = MlDecoder(grec[1], BitCursor(0, 0, 0, False), 2013)
        if gm == 2:
            assert_true(decode_table_geometry(grec[0], gd, 0, 0, gmt2))
        else:
            assert_false(decode_table_geometry(grec[0], gd, 1, 1, gmt2))
    # decode_linked_table_style: count=2 trunc (919), id=0 & id=4 (926), row style w/ style_handle=0 (966)
    var st_t = _BitBuf()
    var st_ts = _BitBuf()
    var st_tr = _BitBuf()
    st_t.put_byte(0)
    st_ts.put_text("S")
    st_t.put_bl(0)
    st_t.put_bl(0)
    st_tr.put_handle_abs(5)
    _put_linked_style(st_t, st_ts, st_tr, present=0, margins=0, borders=0)
    st_t.put_bl(0)
    st_t.put_bl(0)
    st_ts.put_text("")
    st_t.put_bl(2)
    st_t.put_bl(0)
    _put_linked_style(st_t, st_ts, st_tr, present=0, margins=0, borders=0)
    st_t.put_bl(0)
    st_t.put_bl(0)
    st_ts.put_text("")
    st_t.put_bl(999)  # truncates row 1 -> 919
    var st_trec = _make_record(st_t, st_ts, st_tr, 70, True)
    var st_td = MlDecoder(
        st_trec[1], record_strings(st_trec[0], st_trec[1].body), 2013
    )
    st_td.body.end = st_td.strings.pos
    assert_false(decode_linked_table_style(st_trec[0], st_td, stags))
    # style w/ valid 3 rows (id=1,2,3) + id=0 + id=4 + style_handle=0 fallback (966)
    var st_ok = _BitBuf()
    var st_oks = _BitBuf()
    var st_okr = _BitBuf()
    st_ok.put_byte(0)
    st_oks.put_text("S")
    st_ok.put_bl(0)
    st_ok.put_bl(0)
    st_okr.put_handle_abs(5)
    _put_linked_style(st_ok, st_oks, st_okr, present=1, margins=0, borders=0)
    st_ok.put_bl(0)
    st_ok.put_bl(0)
    st_oks.put_text("")
    st_ok.put_bl(5)
    var row_ids: List[Int] = [0, 4, 1, 2, 3]
    for ri in range(len(row_ids)):
        st_ok.put_bl(ri)
        _put_linked_style(
            st_ok, st_oks, st_okr, present=0, margins=0, borders=0
        )
        st_ok.put_bl(row_ids[ri])
        st_ok.put_bl(0)
        st_oks.put_text("")
    var st_okrec = _make_record(st_ok, st_oks, st_okr, 70, True)
    var st_okd = MlDecoder(
        st_okrec[1], record_strings(st_okrec[0], st_okrec[1].body), 2013
    )
    st_okd.body.end = st_okd.strings.pos
    assert_true(decode_linked_table_style(st_okrec[0], st_okd, stags))
    # 6) Exhaustive error/branch coverage for table_linked.mojo
    # _read_linked_style border_count=7 (319) + custom_data count=99999 (343) + body.failed inside loop (346)
    var b_b7 = _BitBuf()
    b_b7.put_byte(0)
    var s_b7 = _BitBuf()
    var r_b7 = _BitBuf()
    s_b7.put_text("n")
    s_b7.put_text("d")
    b_b7.put_bl(1)
    s_b7.put_text("c")
    b_b7.put_bl(0)
    _put_empty_custom_data(b_b7)
    b_b7.put_bl(0)
    b_b7.put_bs(1)
    b_b7.put_bl(0)
    b_b7.put_bl(0)
    _put_cmc(b_b7, s_b7, 0xC8000000, 0)
    b_b7.put_bl(0)
    _put_linked_format(b_b7, s_b7, r_b7, 0)
    b_b7.put_bs(0)
    b_b7.put_bl(7)
    var b7rec = _make_record(b_b7, s_b7, r_b7, 70, True)
    var b7d = MlDecoder(b7rec[1], record_strings(b7rec[0], b7rec[1].body), 2013)
    assert_false(read_linked_table_stream(b7rec[0], b7d, tpl, tst))
    # custom_data count=99999 (343) and count=1 with truncated body (346)
    var b_cd9 = _BitBuf()
    var s_cd9 = _BitBuf()
    s_cd9.put_text("n")
    s_cd9.put_text("d")
    b_cd9.put_bl(1)
    s_cd9.put_text("c")
    b_cd9.put_bl(0)
    b_cd9.put_bl(99999)
    var cd9rec = _make_record(b_cd9, s_cd9, _BitBuf(), 70, True)
    var cd9d = MlDecoder(
        cd9rec[1], record_strings(cd9rec[0], cd9rec[1].body), 2013
    )
    assert_false(read_linked_table_stream(cd9rec[0], cd9d, tpl, tst))
    var b_cd1 = _BitBuf()
    var s_cd1 = _BitBuf()
    s_cd1.put_text("n")
    s_cd1.put_text("d")
    b_cd1.put_bl(1)
    s_cd1.put_text("c")
    b_cd1.put_bl(0)
    b_cd1.put_bl(2)
    b_cd1.put_bl(0)
    var cd1rec = _make_record(b_cd1, s_cd1, _BitBuf(), 70, True)
    var cd1d = MlDecoder(
        cd1rec[1], record_strings(cd1rec[0], cd1rec[1].body), 2013
    )
    assert_false(read_linked_table_stream(cd1rec[0], cd1d, tpl, tst))
    # cols=9999 (601 c1), cols=1 truncated (606)
    var b_c9 = _BitBuf()
    var s_c9 = _BitBuf()
    s_c9.put_text("n")
    s_c9.put_text("d")
    b_c9.put_bl(9999)
    var c9rec = _make_record(b_c9, s_c9, _BitBuf(), 70, True)
    var c9d = MlDecoder(c9rec[1], record_strings(c9rec[0], c9rec[1].body), 2013)
    assert_false(read_linked_table_stream(c9rec[0], c9d, tpl, tst))
    var b_r0 = _BitBuf()
    var s_r0 = _BitBuf()
    var r_r0 = _BitBuf()
    s_r0.put_text("n")
    s_r0.put_text("d")
    b_r0.put_bl(1)
    s_r0.put_text("c")
    b_r0.put_bl(0)
    _put_empty_custom_data(b_r0)
    _put_linked_style(b_r0, s_r0, r_r0, present=0, margins=0, borders=0)
    b_r0.put_bl(0)
    b_r0.put_bd(10.0)
    b_r0.put_bl(0)  # rows=0 (627 c0)
    var r0rec = _make_record(b_r0, s_r0, r_r0, 70, True)
    var r0d = MlDecoder(r0rec[1], record_strings(r0rec[0], r0rec[1].body), 2013)
    assert_false(read_linked_table_stream(r0rec[0], r0d, tpl, tst))
    # Helper to build 1-col 1-row prefix with customizable cell/row/merge tail
    for mode in range(14):
        var bb = _BitBuf()
        var ss = _BitBuf()
        var rr = _BitBuf()
        ss.put_text("n")
        ss.put_text("d")
        bb.put_bl(1)
        ss.put_text("c")
        bb.put_bl(0)
        _put_empty_custom_data(bb)
        _put_linked_style(bb, ss, rr, present=0, margins=0, borders=0)
        bb.put_bl(0)
        bb.put_bd(10.0)
        if mode == 0:
            bb.put_bl(9999)  # rows > 5000 (627 c1)
        elif mode == 1:
            bb.put_bl(1)
            bb.put_bl(99)  # row_cols != cols (640)
        elif mode == 2:
            bb.put_bl(1)
            bb.put_bl(1)
            bb.put_bl(0)
            ss.put_text("c")
            bb.put_bl(0)
            _put_empty_custom_data(bb)
            bb.put_bl(0)
            bb.put_bl(99999)  # cell content count overflow (374)
        elif mode == 3:
            bb.put_bl(1)
            bb.put_bl(1)
            bb.put_bl(0)
            ss.put_text("c")
            bb.put_bl(0)
            _put_empty_custom_data(bb)
            bb.put_bl(0)
            bb.put_bl(1)
            bb.put_bl(99)  # invalid cell content kind (394)
        elif mode == 4:
            bb.put_bl(1)
            bb.put_bl(1)
            bb.put_bl(0)
            ss.put_text("c")
            bb.put_bl(0)
            _put_empty_custom_data(bb)
            bb.put_bl(0)
            bb.put_bl(1)
            bb.put_bl(LINKED_CONTENT_EMPTY)
            bb.put_bl(99999)  # attrs overflow (398)
        elif mode == 5:
            bb.put_bl(1)
            bb.put_bl(1)
            bb.put_bl(0)
            ss.put_text("c")
            bb.put_bl(0)
            _put_empty_custom_data(bb)
            bb.put_bl(0)
            bb.put_bl(0)  # 0 contents
            _put_linked_style(bb, ss, rr, present=0, margins=0, borders=0)
            bb.put_bl(0)
            bb.put_bl(1)
            bb.put_bl(0)
            bb.put_bd(1.0)
            bb.put_bd(2.0)
            bb.put_bl(99999)  # geom_count overflow (432)
            rr.put_handle_abs(1)
        elif mode >= 6 and mode <= 11:
            bb.put_bl(1)
            bb.put_bl(1)
            bb.put_bl(0)
            ss.put_text("c")
            bb.put_bl(0)
            _put_empty_custom_data(bb)
            bb.put_bl(0)
            bb.put_bl(2 if mode == 11 else 0)
            if mode == 11:
                for _ in range(2):
                    bb.put_bl(LINKED_CONTENT_EMPTY)
                    bb.put_bl(0)
                    bb.put_bs(0)
            _put_linked_style(
                bb, ss, rr, present=1, margins=0, borders=1, edges=BORDER_TOP
            )
            bb.put_bl(0)
            bb.put_bl(0)
            bb.put_bl(0)
            _put_empty_custom_data(bb)
            _put_linked_style(
                bb,
                ss,
                rr,
                present=1,
                margins=0,
                borders=0,
                mask=FORMAT_MASK_TEXT_HEIGHT,
            )
            bb.put_bl(0)
            bb.put_bd(5.0)
            bb.put_bl(999 if mode == 6 else 0)  # link_count overflow (679)
            _put_linked_style(bb, ss, rr, present=0, margins=0, borders=0)
            if mode == 7:
                bb.put_bl(99999)  # merge_count overflow (689)
            elif mode == 8:
                bb.put_bl(1)
                bb.put_bl(1)
                bb.put_bl(0)
                bb.put_bl(0)
                bb.put_bl(0)  # top > bottom (698)
            elif mode == 9:
                bb.put_bl(2)
                bb.put_bl(0)
                bb.put_bl(0)
                bb.put_bl(0)
                bb.put_bl(0)
                bb.put_bl(0)
                bb.put_bl(0)
                bb.put_bl(0)
                bb.put_bl(0)  # overlapping merge (703)
            elif mode == 10:
                bb.put_bl(0)  # 0 merges, truncate refs
            elif mode == 11:
                bb.put_bl(0)
                rr.put_handle_abs(50)
            if mode != 10 and mode != 11:
                rr.put_handle_abs(50)
        elif mode == 12:
            # decode_modern_table: invalid break_count
            bb.put_bl(1)
            bb.put_bl(1)
            bb.put_bl(0)
            ss.put_text("c")
            bb.put_bl(0)
            _put_empty_custom_data(bb)
            bb.put_bl(0)
            bb.put_bl(0)
            _put_linked_style(bb, ss, rr, present=0, margins=0, borders=0)
            bb.put_bl(0)
            bb.put_bl(0)
            bb.put_bl(0)
            _put_empty_custom_data(bb)
            _put_linked_style(bb, ss, rr, present=0, margins=0, borders=0)
            bb.put_bl(0)
            bb.put_bd(5.0)
            bb.put_bl(0)
            _put_linked_style(bb, ss, rr, present=0, margins=0, borders=0)
            bb.put_bl(0)
            rr.put_handle_abs(50)
        elif mode == 13:
            # border with mask != BORDER_FULL_MASK (488)
            bb.put_bl(1)
            bb.put_bl(1)
            bb.put_bl(0)
            ss.put_text("c")
            bb.put_bl(0)
            _put_empty_custom_data(bb)
            bb.put_bl(0)
            bb.put_bl(1)
            bb.put_bl(LINKED_CONTENT_EMPTY)
            bb.put_bl(0)
            bb.put_bs(1)
            _put_linked_format(bb, ss, rr, FORMAT_MASK_TEXT_HEIGHT)
            bb.put_bl(0)
            bb.put_bs(1)
            bb.put_bl(0)
            bb.put_bl(0)
            _put_cmc(bb, ss, 0xC8000000, 0)
            bb.put_bl(0)
            _put_linked_format(bb, ss, rr, 0)
            bb.put_bs(0)
            bb.put_bl(1)
            bb.put_bl(BORDER_TOP)
            bb.put_bl(0)  # mask != BORDER_FULL_MASK (488)
            bb.put_bl(0)
            _put_cmc(bb, ss, 0xC0000000, 0)
            bb.put_bl(15)
            rr.put_handle_abs(0)
            bb.put_bl(0)
            bb.put_bd(0.0)
            bb.put_bl(0)
            bb.put_bl(0)
            bb.put_bl(0)
            _put_empty_custom_data(bb)
            _put_linked_style(
                bb,
                ss,
                rr,
                present=1,
                margins=0,
                borders=0,
                mask=FORMAT_MASK_TEXT_HEIGHT,
            )
            bb.put_bl(0)
            bb.put_bd(5.0)
            bb.put_bl(0)
            _put_linked_style(bb, ss, rr, present=0, margins=0, borders=0)
            bb.put_bl(0)
            rr.put_handle_abs(50)
        var mrec = _make_record(bb, ss, rr, 70, True)
        var mstr = record_strings(mrec[0], mrec[1].body)
        var md = MlDecoder(mrec[1], mstr, 2013)
        if mode == 11 or mode == 12 or mode == 13:
            assert_true(read_linked_table_stream(mrec[0], md, tpl, tst))
        else:
            assert_false(read_linked_table_stream(mrec[0], md, tpl, tst))
    # decode_modern_table failing read_linked_table_stream (753), break_count overflow (769), extra overflow (776)
    var mtb = _BitBuf()
    mtb.put_byte(0)
    mtb.put_bl(0)
    mtb.put_bl(0)
    var mtr = _BitBuf()
    mtr.put_handle_abs(1)
    var mtrec = _make_record(mtb, _BitBuf(), mtr, 70, True)
    var mtd = MlDecoder(mtrec[1], record_strings(mtrec[0], mtrec[1].body), 2013)
    assert_false(decode_modern_table(mtrec[0], mtd, 2013, tpl))
    # decode_table_roundtrip_xrecord: bad 102 (804), surrogate in header (811), bad group 999 (840), neg 70/90
    var rtb2 = _BitBuf()
    rtb2.put_bl(2)
    rtb2.put_le16(999)
    var rtbrec = _make_record(rtb2, _BitBuf(), _BitBuf(), 70, False)
    assert_false(decode_table_roundtrip_xrecord(rtbrec[0], rtbrec[1], tpl))
    var rth2 = _BitBuf()
    var rth2_hdr = "ACAD_ROUNDTRIP_2008_TABLE_ENTITY"
    rth2.put_le16(102)
    rth2.put_le16(rth2_hdr.byte_length())
    var rth2_b = rth2_hdr.as_bytes()
    for i in range(len(rth2_b)):
        rth2.put_le16(Int(rth2_b[i]))
    rth2.put_le16(70)
    rth2.put_le16(0x8000)
    rth2.put_le16(90)
    rth2.put_le32(0x80000000)
    rth2.put_le16(999)  # invalid group (840)
    var rth2_bytes = rth2.to_bytes()
    var rth2_rb = _BitBuf()
    rth2_rb.put_bl(len(rth2_bytes))
    for i in range(len(rth2_bytes)):
        rth2_rb.put_byte(Int(rth2_bytes[i]))
    rth2_rb.put_bs(0)
    var rth2_rec = _make_record(rth2_rb, _BitBuf(), _BitBuf(), 70, False)
    assert_false(decode_table_roundtrip_xrecord(rth2_rec[0], rth2_rec[1], tpl))
    # decode_table_geometry errors: mismatch (871), edge_count overflow (879), truncated edge (882)
    var gmb = _BitBuf()
    gmb.put_bl(1)
    gmb.put_bl(1)
    gmb.put_bl(2)  # count != rows*cols (871)
    var gmrec = _make_record(gmb, _BitBuf(), _BitBuf(), 70, False)
    var gmd = MlDecoder(gmrec[1], BitCursor(0, 0, 0, False), 2013)
    var gmt = MlTags()
    assert_false(decode_table_geometry(gmrec[0], gmd, 1, 1, gmt))
    var gme = _BitBuf()
    gme.put_bl(1)
    gme.put_bl(1)
    gme.put_bl(1)
    gme.put_bl(0)
    gme.put_bd(0.0)
    gme.put_bd(0.0)
    gme.put_bl(99999)  # edge_count overflow (879)
    var gmer = _BitBuf()
    gmer.put_handle_abs(1)
    var gmerec = _make_record(gme, _BitBuf(), gmer, 70, False)
    var gmed = MlDecoder(gmerec[1], BitCursor(0, 0, 0, False), 2013)
    assert_false(decode_table_geometry(gmerec[0], gmed, 1, 1, gmt))
    # decode_linked_table_style with id=0 / id=4 (929) & count=0
    var stl_b = _BitBuf()
    var stl_s = _BitBuf()
    var stl_r = _BitBuf()
    stl_b.put_byte(0)
    stl_s.put_text("S")
    stl_b.put_bl(0)
    stl_b.put_bl(0)
    stl_r.put_handle_abs(5)
    _put_linked_style(stl_b, stl_s, stl_r, present=0, margins=0, borders=0)
    stl_b.put_bl(0)
    stl_b.put_bl(0)
    stl_s.put_text("")
    stl_b.put_bl(0)
    var stl_rec = _make_record(stl_b, stl_s, stl_r, 70, True)
    var stl_d = MlDecoder(
        stl_rec[1], record_strings(stl_rec[0], stl_rec[1].body), 2013
    )
    assert_false(decode_linked_table_style(stl_rec[0], stl_d, stags))
    # 8) Final 40 items for table_linked.mojo 100%
    # 376/377: cell content_count=2 where content 0 fails inside read_linked_format
    var b376 = _BitBuf()
    var s376 = _BitBuf()
    var r376 = _BitBuf()
    s376.put_text("n")
    s376.put_text("d")
    b376.put_bl(1)
    s376.put_text("c")
    s376.put_text("cell")  # 362 cell text
    b376.put_bl(0)
    b376.put_bl(0)
    _put_linked_style(b376, s376, r376, present=0, margins=0, borders=0)
    b376.put_bl(0)
    b376.put_bd(1.0)
    b376.put_bl(1)  # rows=1
    b376.put_bl(1)  # row cols=1
    b376.put_bl(0)  # cell 90
    b376.put_bl(0)  # cell 91
    b376.put_bl(0)  # cell custom_data=0
    b376.put_bl(0)  # cell linked=0
    b376.put_bl(2)  # content_count=2
    b376.put_bl(0)  # kind=LINKED_CONTENT_EMPTY
    b376.put_bl(0)  # attrs=0
    b376.put_bs(
        1
    )  # format present -> read_linked_format truncates on empty body!
    b376.put_bits(
        0, 12
    )  # >= 12 bits for count=2 check, fails inside read_linked_format
    var r376_rec = _make_record(b376, s376, r376, 70, True)
    var d376 = MlDecoder(
        r376_rec[1], record_strings(r376_rec[0], r376_rec[1].body), 2013
    )
    d376.body.end = d376.strings.pos
    assert_false(read_linked_table_stream(r376_rec[0], d376, tpl, tst))
    # 434/435: cell geom_count=2 where edge 0 fails reading (2*22=44 zero bits -> BD '00' fails)
    var b434 = _BitBuf()
    var s434 = _BitBuf()
    var r434 = _BitBuf()
    s434.put_text("n")
    s434.put_text("d")
    b434.put_bl(1)
    s434.put_text("c")
    s434.put_text("cell")  # 362 cell text
    b434.put_bl(0)
    b434.put_bl(0)
    _put_linked_style(b434, s434, r434, present=0, margins=0, borders=0)
    b434.put_bl(0)
    b434.put_bd(1.0)
    b434.put_bl(1)  # rows=1
    b434.put_bl(1)  # row cols=1
    b434.put_bl(0)  # cell 90
    b434.put_bl(0)  # cell 91
    b434.put_bl(0)  # cell custom_data=0
    b434.put_bl(0)  # cell linked=0
    b434.put_bl(0)  # content_count=0
    _put_linked_style(b434, s434, r434, present=0, margins=0, borders=0)
    b434.put_bl(0)  # 423 cell 90
    b434.put_bl(1)  # 424 geom present
    b434.put_bl(0)
    b434.put_bd(0.0)
    b434.put_bd(0.0)
    b434.put_bl(2)  # geom_count=2
    r434.put_handle_abs(1)
    b434.put_bits(
        0, 44
    )  # >= 44 bits, first take_point reads truncated BD -> body.failed
    var r434_rec = _make_record(b434, s434, r434, 70, True)
    var d434 = MlDecoder(
        r434_rec[1], record_strings(r434_rec[0], r434_rec[1].body), 2013
    )
    d434.body.end = d434.strings.pos
    assert_false(read_linked_table_stream(r434_rec[0], d434, tpl, tst))
    # 602/603: cols=2 where col 0 fails inside read_linked_style (border_count=7)
    var b602 = _BitBuf()
    var s602 = _BitBuf()
    var r602 = _BitBuf()
    s602.put_text("n")
    s602.put_text("d")
    b602.put_bl(2)
    s602.put_text("c0")
    b602.put_bl(0)
    b602.put_bl(0)
    b602.put_bl(0)
    b602.put_bs(1)
    b602.put_bl(0)
    b602.put_bl(0)
    _put_cmc(b602, s602, 0xC8000000, 0)
    b602.put_bl(0)
    b602.put_bl(0)
    b602.put_bl(0)
    b602.put_bl(0)
    b602.put_bl(0)
    b602.put_bl(0)
    b602.put_bl(7)  # border_count=7 -> body.failed
    b602.put_bl(0)
    b602.put_bd(1.0)
    var r602_rec = _make_record(b602, s602, r602, 70, True)
    var d602 = MlDecoder(
        r602_rec[1], record_strings(r602_rec[0], r602_rec[1].body), 2013
    )
    d602.body.end = d602.strings.pos
    assert_false(read_linked_table_stream(r602_rec[0], d602, tpl, tst))
    # 624 c2: cols=100, rows=501 -> rows*cols = 50100 > 50000
    var b624 = _BitBuf()
    var s624 = _BitBuf()
    var r624 = _BitBuf()
    s624.put_text("n")
    s624.put_text("d")
    b624.put_bl(100)
    for _ in range(100):
        s624.put_text("c")
        b624.put_bl(0)
        b624.put_bl(0)
        b624.put_bl(0)
        b624.put_bs(0)
        b624.put_bl(0)
        b624.put_bd(1.0)
    b624.put_bl(501)
    b624.put_bits(0, 5010)  # pass 624 c1 so 624 c2 (rows*cols > 50000) fires
    var r624_rec = _make_record(b624, s624, r624, 70, True)
    var d624 = MlDecoder(
        r624_rec[1], record_strings(r624_rec[0], r624_rec[1].body), 2013
    )
    d624.body.end = d624.strings.pos
    assert_false(read_linked_table_stream(r624_rec[0], d624, tpl, tst))
    # 688/689 + 708 c0/c2
    for fm in range(3):
        var bf = _BitBuf()
        var sf = _BitBuf()
        var rf = _BitBuf()
        sf.put_text("n")
        sf.put_text("d")
        bf.put_bl(1)
        sf.put_text("c")
        sf.put_text("cell")  # 362 cell text
        bf.put_bl(0)
        bf.put_bl(0)
        _put_linked_style(bf, sf, rf, present=0, margins=0, borders=0)
        bf.put_bl(0)
        bf.put_bd(1.0)
        bf.put_bl(1)  # rows=1
        bf.put_bl(1)  # row cols=1
        bf.put_bl(0)  # cell 90
        bf.put_bl(0)  # cell 91
        bf.put_bl(0)  # cell custom_data=0
        bf.put_bl(0)  # cell linked=0
        bf.put_bl(0)  # content_count=0
        _put_linked_style(bf, sf, rf, present=0, margins=0, borders=0)
        bf.put_bl(0)  # 423 cell 90
        bf.put_bl(0)  # 424 geom present=0
        bf.put_bl(0)  # 646 row 91
        bf.put_bl(0)  # 647 row custom_data=0
        _put_linked_style(bf, sf, rf, present=0, margins=0, borders=0)
        bf.put_bl(0)  # 668 row 90
        bf.put_bd(1.0)  # 669 row_h
        bf.put_bl(0)  # link_count=0
        _put_linked_style(bf, sf, rf, present=0, margins=0, borders=0)
        if fm == 0:
            bf.put_bl(2)  # merge_count=2 with 16 zero bits -> 688/689
            bf.put_bits(0, 16)
        elif fm == 1:
            bf.put_bl(
                1
            )  # merge_count=1 with 8 zero bits -> top fails -> 708 c0 (d.body.failed)
            bf.put_bits(0, 8)
            rf.put_handle_abs(1)
        else:
            bf.put_bl(0)  # refs empty -> 708 c2
        var frec = _make_record(bf, sf, rf, 70, True)
        var fd = MlDecoder(frec[1], record_strings(frec[0], frec[1].body), 2013)
        fd.body.end = fd.strings.pos
        assert_false(read_linked_table_stream(frec[0], fd, tpl, tst))
    # 808 c0 (header c.failed), 812 c1 (xrecord c.failed), 823 (group 70 neg), 828 (group 90 neg)
    var rh_a = _BitBuf()
    rh_a.put_le16(102)
    rh_a.put_le16(100)  # char_count=100, truncated -> 808 c0
    var rha_bytes = rh_a.to_bytes()
    var rha_rb = _BitBuf()
    rha_rb.put_bl(len(rha_bytes))
    for i in range(len(rha_bytes)):
        rha_rb.put_byte(Int(rha_bytes[i]))
    rha_rb.put_bs(0)
    var rha_rec = _make_record(rha_rb, _BitBuf(), _BitBuf(), 70, False)
    assert_false(decode_table_roundtrip_xrecord(rha_rec[0], rha_rec[1], tpl))
    var rh_b = _BitBuf()
    var rh_hdr = "ACAD_ROUNDTRIP_2008_TABLE_ENTITY"
    rh_b.put_le16(102)
    rh_b.put_le16(rh_hdr.byte_length())
    var rh_hb = rh_hdr.as_bytes()
    for i in range(len(rh_hb)):
        rh_b.put_le16(Int(rh_hb[i]))
    rh_b.put_le16(70)
    rh_b.put_le16(0x8000)  # 823 negative short
    rh_b.put_le16(70)
    rh_b.put_le16(1)  # 823 non-negative short
    rh_b.put_le16(90)
    rh_b.put_le32(0x80000000)  # 828 negative long
    rh_b.put_le16(90)
    rh_b.put_le32(1)  # 828 non-negative long
    rh_b.put_le16(
        10
    )  # non-finite double -> sets c.failed while c.pos < c.end (811 c1)
    rh_b.put_le32(0)
    rh_b.put_le32(0x7FF00000)
    rh_b.put_le16(70)
    var rhb_bytes = rh_b.to_bytes()
    var rhb_rb = _BitBuf()
    rhb_rb.put_bl(len(rhb_bytes))
    for i in range(len(rhb_bytes)):
        rhb_rb.put_byte(Int(rhb_bytes[i]))
    rhb_rb.put_bs(0)
    var rhb_rec = _make_record(rhb_rb, _BitBuf(), _BitBuf(), 70, False)
    assert_false(decode_table_roundtrip_xrecord(rhb_rec[0], rhb_rec[1], tpl))
    # 859 c3 (count=1, body exhausted), 867/868 (count=2, cell 0 fails), 877 False (edge_count=0)
    var g859 = _BitBuf()
    g859.put_bl(1)
    g859.put_bl(1)
    g859.put_bl(1)
    var g859_rec = _make_record(g859, _BitBuf(), _BitBuf(), 70, False)
    var g859_d = MlDecoder(g859_rec[1], BitCursor(0, 0, 0, False), 2013)
    assert_false(decode_table_geometry(g859_rec[0], g859_d, 1, 1, gmt))
    var g877 = _BitBuf()
    g877.put_bl(1)
    g877.put_bl(1)
    g877.put_bl(1)
    g877.put_bl(0)
    g877.put_bd(0.0)
    g877.put_bd(0.0)
    g877.put_bl(0)  # edge_count=0 -> 877 False
    var g877_r = _BitBuf()
    g877_r.put_handle_abs(1)
    var g877_rec = _make_record(g877, _BitBuf(), g877_r, 70, False)
    var g877_d = MlDecoder(g877_rec[1], BitCursor(0, 0, 0, False), 2013)
    assert_true(decode_table_geometry(g877_rec[0], g877_d, 1, 1, gmt))
    var g878 = _BitBuf()
    g878.put_bl(1)
    g878.put_bl(2)
    g878.put_bl(2)
    g878.put_bl(0)
    g878.put_bd(0.0)
    g878.put_bd(0.0)
    g878.put_bl(1)
    g878.put_bits(
        0, 44
    )  # >= 22 bits, first take_point fails -> exits edge loop -> 867/868
    var g878_r = _BitBuf()
    g878_r.put_handle_abs(1)
    var g878_rec = _make_record(g878, _BitBuf(), g878_r, 70, False)
    var g878_d = MlDecoder(g878_rec[1], BitCursor(0, 0, 0, False), 2013)
    assert_false(decode_table_geometry(g878_rec[0], g878_d, 1, 2, gmt))
    var g879 = _BitBuf()
    g879.put_bl(1)
    g879.put_bl(1)
    g879.put_bl(1)
    g879.put_bl(0)
    g879.put_bd(0.0)
    g879.put_bd(0.0)
    g879.put_bl(2)
    g879.put_bits(0, 44)  # >= 44 bits, edge 0 fails -> 878/879
    var g879_r = _BitBuf()
    g879_r.put_handle_abs(1)
    var g879_rec = _make_record(g879, _BitBuf(), g879_r, 70, False)
    var g879_d = MlDecoder(g879_rec[1], BitCursor(0, 0, 0, False), 2013)
    assert_false(decode_table_geometry(g879_rec[0], g879_d, 1, 1, gmt))
    # 918/919 (row 0 fails inside read_linked_style with border_count=7), 930 c2/c3/c4, 966 (edges=0)
    var st918 = _BitBuf()
    var st918s = _BitBuf()
    var st918r = _BitBuf()
    st918.put_byte(0)
    st918s.put_text("S")
    st918.put_bl(0)
    st918.put_bl(0)
    st918r.put_handle_abs(5)
    _put_linked_style(st918, st918s, st918r, present=0, margins=0, borders=0)
    st918.put_bl(0)
    st918.put_bl(0)
    st918s.put_text("")
    st918.put_bl(2)
    st918.put_bl(0)
    st918.put_bl(0)
    st918.put_bs(1)
    st918.put_bl(0)
    st918.put_bl(0)
    _put_cmc(st918, st918s, 0xC8000000, 0)
    st918.put_bl(0)
    st918.put_bl(0)
    st918.put_bl(0)
    st918.put_bl(0)
    st918.put_bl(0)
    st918.put_bl(0)
    st918.put_bl(7)  # border_count=7 -> body.failed on row 0
    st918.put_bl(0)
    st918.put_bl(0)
    st918s.put_text("")
    st918.put_bits(0, 32)
    var st918_rec = _make_record(st918, st918s, st918r, 70, True)
    var st918_d = MlDecoder(
        st918_rec[1], record_strings(st918_rec[0], st918_rec[1].body), 2013
    )
    st918_d.body.end = st918_d.strings.pos
    assert_false(decode_linked_table_style(st918_rec[0], st918_d, stags))
    for sm in range(4):
        var sb = _BitBuf()
        var ss = _BitBuf()
        var sr = _BitBuf()
        sb.put_byte(0)
        ss.put_text("S")
        sb.put_bl(0)
        sb.put_bl(0)
        if sm != 0:
            sr.put_handle_abs(5)
        _put_linked_style(sb, ss, sr, present=1, margins=0, borders=1, edges=0)
        sb.put_bl(0)
        sb.put_bl(0)
        ss.put_text("")
        sb.put_bl(3 if sm != 2 else 1)
        var rids: List[Int] = [1, 2, 3]
        for ri in range(3 if sm != 2 else 1):
            sb.put_bl(ri)
            _put_linked_style(
                sb, ss, sr, present=1, margins=0, borders=1, edges=0
            )
            sb.put_bl(rids[ri])
            sb.put_bl(0)
            ss.put_text("")
        var srec = _make_record(sb, ss, sr, 70, True)
        var sd = MlDecoder(srec[1], record_strings(srec[0], srec[1].body), 2013)
        sd.body.end = sd.strings.pos
        if sm == 1:
            sd.strings.failed = True
        if sm == 3:
            assert_true(decode_linked_table_style(srec[0], sd, stags))
        else:
            assert_false(decode_linked_table_style(srec[0], sd, stags))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
