# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""High-level orchestration for extended DWG metadata and DXF export.

Combines container section parsing, versioned header metadata decoding,
handle-indexed object lookup, recursive root-dictionary traversal across
layouts, visual styles, detail/section view styles, groups, materials,
multiline styles, multileader styles, and table styles, and ASCII DXF
section emission into a single acyclic entry point.
"""

from extensions.drafting.annotation import (
    decode_group_record,
    read_scale_record,
    read_visualstyle,
)
from extensions.drafting.annotation_ext import (
    decode_detailviewstyle,
    decode_dimassoc,
    decode_sectionviewstyle,
    decode_sh_history,
)
from extensions.drafting.constraints import (
    ASSOC_DIM_BODY,
    ASSOC_GEOM_DEP,
    ASSOC_VALUE_DEP,
    ASSOC_VARIABLE,
    ASSOC_WRITE_DEP,
    AssocItemMeta,
    ConstraintDependency,
    decode_assoc_action,
    decode_assoc_dependency,
    decode_assoc_network,
    decode_assoc_support,
    decode_constraint_group,
    decode_constraint_group_v2,
)
from extensions.drafting.acds import DataSection
from extensions.drafting.composite import mapped_fields
from extensions.drafting.drawing import Drawing, write_dxf_sections
from extensions.drafting.references import ReferenceObjects
from std.math import pi
from units.si import DEGREE64
from extensions.drafting.dynamic import (
    DynNodeLink,
    decode_dynamic_node_record,
    decode_eval_graph_record,
    decode_sortents_table,
    dynamic_node_kind_from_name,
)
from extensions.drafting.dwg import (
    DwgSections,
    dwg_u32,
    dwg_u64,
    dwg_version,
    parse_dwg_sections,
)
from extensions.drafting.dwg_objects import (
    BitCursor,
    ObjectPlace,
    ObjectRecord,
    dwg_classes,
    dwg_drawing,
    dwg_object_map,
    entity_head,
    open_object,
    read_acds_blob,
    take,
    take_bd,
    take_dd,
    take_double,
    take_handle,
    take_long,
    take_plain,
    take_short,
    take_text,
)
from extensions.drafting.hatch_assoc import (
    decode_hatch_payload,
    write_hatch_dxf,
)
from extensions.drafting.dwg_stream import (
    DictSubset,
    MlDecoder,
    MlTags,
    RootDictionary,
    decode_dictionary_owned,
    decode_root_dictionary,
    object_prefix,
    put_stream_handle,
    put_stream_int,
    put_stream_real,
    put_stream_string,
    record_strings,
    skip_bits,
    take_coord,
)
from extensions.drafting.header import (
    DwgHeaderMetadata,
    decode_dwg_header_metadata,
    write_dxf_header_section,
)
from extensions.drafting.ids import (
    DWG_AC1012,
    DWG_AC1014,
    DWG_AC1015,
    DWG_AC1018,
    DWG_AC1021,
    DWG_AC1024,
    DWG_AC1027,
    DWG_AC1032,
    DrawingUnit,
    DwgVersion,
    UNITLESS,
)
from extensions.drafting.field import (
    FieldEntry,
    FieldReservation,
    decode_field_payload,
)
from extensions.drafting.layout import (
    decode_layout,
    decode_named_view,
    decode_vport_record,
)
from extensions.drafting.material import (
    MaterialRecord,
    MaterialXrecord,
    decode_material,
    decode_material_dictionary,
    decode_material_xrecord,
)
from extensions.drafting.mleader import decode_mleader, decode_mleader_style
from extensions.drafting.mline import decode_mline_style, mline_style_fields
from extensions.drafting.tags import dxf_tags, put_tag
from extensions.drafting.table import (
    decode_inline_table,
    decode_table_style_legacy,
)
from extensions.drafting.table_linked import (
    LinkedTablePayload,
    decode_linked_table_style,
    decode_modern_table,
    decode_table_geometry,
    decode_table_roundtrip_xrecord,
)
from extensions.sdf.vector import V3
from std.pathlib import Path

comptime DWG_TYPE_DICTIONARY: Int = 0x2A
comptime DWG_TYPE_BLOCK_RECORD: Int = 0x31
comptime DWG_TYPE_LAYER: Int = 0x33
comptime DWG_TYPE_STYLE: Int = 0x35
comptime DWG_TYPE_LTYPE: Int = 0x39
comptime DWG_TYPE_VIEW: Int = 0x3D
comptime DWG_TYPE_UCS: Int = 0x3F
comptime DWG_TYPE_VPORT: Int = 0x41
comptime DWG_TYPE_APPID: Int = 0x43
comptime DWG_TYPE_DIMSTYLE: Int = 0x45
comptime DWG_TYPE_GROUP: Int = 0x48
comptime DWG_TYPE_HATCH: Int = 0x4E


struct HandleAllocator(Copyable, Movable):
    """Centralized handle tracker ensuring zero duplicate handles in DXF output.
    """

    var emitted: Dict[Int, Bool]
    var max_handle: Int

    def __init__(out self):
        self.emitted = Dict[Int, Bool]()
        self.max_handle = 0x10

    def reserve_existing(mut self, index: DwgObjectIndex):
        """Advance `max_handle` past every real handle present in the DWG."""
        for i in range(len(index.places)):
            var rec = open_object(
                index.data,
                index.places[i].offset,
                r2007=index.r2007,
                r2004=index.r2004,
                r14=index.r14,
            )
            if rec.handle > self.max_handle:
                self.max_handle = rec.handle

    def mark_used(mut self, handle: Int):
        """Mark a handle emitted directly from the source DWG as occupied."""
        if handle > 0:
            self.emitted[handle] = True
            if handle > self.max_handle:
                self.max_handle = handle

    def alloc(mut self) -> Int:
        """Allocate a strictly fresh handle greater than all known handles."""
        self.max_handle += 1
        var h = self.max_handle
        self.emitted[h] = True
        return h

    def claim(mut self, preferred: Int) -> Int:
        """Preserve `preferred` if positive and not yet emitted; else allocate fresh.
        """
        if preferred > 0 and preferred not in self.emitted:
            self.emitted[preferred] = True
            if preferred > self.max_handle:
                self.max_handle = preferred
            return preferred
        return self.alloc()

    def next_seed(self) -> Int:
        """Return a valid `$HANDSEED` value strictly greater than every handle.
        """
        return self.max_handle + 1


struct DwgClassEntry(Copyable, Movable):
    """Full class metadata entry parsed from the `AcDb:Classes` section."""

    var class_number: Int
    var proxy_flags: Int
    var is_zombie: Bool
    var item_class_id: Int
    var instance_count: Int
    var app_name: String
    var cpp_name: String
    var dxf_name: String

    def __init__(out self):
        self.class_number = 0
        self.proxy_flags = 0
        self.is_zombie = False
        self.item_class_id = 0
        self.instance_count = 0
        self.app_name = String()
        self.cpp_name = String()
        self.dxf_name = String()

    def is_entity(self) -> Bool:
        """Return True when this class represents a drawable entity."""
        return self.item_class_id == 0x1F2


struct DwgExtendedSummary(Copyable, Movable):
    """Aggregated metadata and decoded extended object counts from a DWG file.
    """

    var version_code: String
    var version_year: Int
    var header: DwgHeaderMetadata
    var root: RootDictionary
    var class_count: Int
    var object_count: Int
    var layer_count: Int
    var block_count: Int
    var entity_count: Int
    var paper_count: Int
    var viewport_count: Int
    var skipped_count: Int
    var layout_count: Int
    var visualstyle_count: Int
    var detailviewstyle_count: Int
    var sectionviewstyle_count: Int
    var group_count: Int
    var material_count: Int
    var material_decoded: Int
    var mline_style_count: Int
    var mleader_style_count: Int
    var table_style_count: Int
    var dimassoc_count: Int
    var dimassoc_decoded: Int
    var sortents_count: Int
    var sortents_decoded: Int
    var scale_count: Int
    var scale_decoded: Int
    var sh_history_count: Int
    var sh_history_decoded: Int
    var assoc_network_count: Int
    var assoc_network_decoded: Int
    var constraint_group_count: Int
    var constraint_group_decoded: Int
    var assoc_dep_count: Int
    var assoc_dep_decoded: Int
    var assoc_var_count: Int
    var assoc_var_decoded: Int
    var assoc_value_dep_count: Int
    var assoc_value_dep_decoded: Int
    var assoc_write_dep_count: Int
    var assoc_write_dep_decoded: Int
    var assoc_dim_body_count: Int
    var assoc_dim_body_decoded: Int
    var dynamic_param_count: Int
    var dynamic_action_count: Int
    var eval_graph_count: Int
    var eval_graph_decoded: Int
    var dyn_node_decoded: Int
    var table_entity_count: Int
    var table_decoded: Int
    var table_geometry_decoded: Int
    var table_roundtrip_decoded: Int
    var mleader_entity_count: Int
    var mleader_decoded: Int
    var hatch_entity_count: Int
    var hatch_decoded: Int
    var spatial_filter_count: Int
    var field_count: Int
    var field_decoded: Int
    var material_xrecord_count: Int
    var view_count: Int
    var vport_decoded: Int
    var acds_record_count: Int
    var unit: DrawingUnit

    def __init__(out self):
        self.version_code = String()
        self.version_year = 0
        self.header = DwgHeaderMetadata()
        self.root = RootDictionary()
        self.class_count = 0
        self.object_count = 0
        self.layer_count = 0
        self.block_count = 0
        self.entity_count = 0
        self.paper_count = 0
        self.viewport_count = 0
        self.skipped_count = 0
        self.layout_count = 0
        self.visualstyle_count = 0
        self.detailviewstyle_count = 0
        self.sectionviewstyle_count = 0
        self.group_count = 0
        self.material_count = 0
        self.material_decoded = 0
        self.mline_style_count = 0
        self.mleader_style_count = 0
        self.table_style_count = 0
        self.dimassoc_count = 0
        self.dimassoc_decoded = 0
        self.sortents_count = 0
        self.sortents_decoded = 0
        self.scale_count = 0
        self.scale_decoded = 0
        self.sh_history_count = 0
        self.sh_history_decoded = 0
        self.assoc_network_count = 0
        self.assoc_network_decoded = 0
        self.constraint_group_count = 0
        self.constraint_group_decoded = 0
        self.assoc_dep_count = 0
        self.assoc_dep_decoded = 0
        self.assoc_var_count = 0
        self.assoc_var_decoded = 0
        self.assoc_value_dep_count = 0
        self.assoc_value_dep_decoded = 0
        self.assoc_write_dep_count = 0
        self.assoc_write_dep_decoded = 0
        self.assoc_dim_body_count = 0
        self.assoc_dim_body_decoded = 0
        self.dynamic_param_count = 0
        self.dynamic_action_count = 0
        self.eval_graph_count = 0
        self.eval_graph_decoded = 0
        self.dyn_node_decoded = 0
        self.table_entity_count = 0
        self.table_decoded = 0
        self.table_geometry_decoded = 0
        self.table_roundtrip_decoded = 0
        self.mleader_entity_count = 0
        self.mleader_decoded = 0
        self.hatch_entity_count = 0
        self.hatch_decoded = 0
        self.spatial_filter_count = 0
        self.field_count = 0
        self.field_decoded = 0
        self.material_xrecord_count = 0
        self.view_count = 0
        self.vport_decoded = 0
        self.acds_record_count = 0
        self.unit = UNITLESS


struct DwgObjectIndex(Copyable, Movable):
    """Handle-to-offset index over the `AcDb:AcDbObjects` section."""

    var data: List[UInt8]
    var places: List[ObjectPlace]
    var by_handle: Dict[Int, Int]
    var version_year: Int
    var r2007: Bool
    var r2004: Bool
    var r14: Bool

    def __init__(out self, sections: DwgSections) raises:
        var objects_idx = sections.find("AcDb:AcDbObjects")
        var handles_idx = sections.find("AcDb:Handles")
        self.version_year = _version_year(sections.version)
        self.r2007 = sections.version == DWG_AC1021
        self.r2004 = sections.version == DWG_AC1018
        self.r14 = (
            sections.version == DWG_AC1012 or sections.version == DWG_AC1014
        )
        self.data = List[UInt8]()
        self.places = List[ObjectPlace]()
        self.by_handle = Dict[Int, Int]()
        if objects_idx >= 0 and handles_idx >= 0:
            self.data = sections.sections[objects_idx].data.copy()
            self.places = dwg_object_map(
                sections.sections[handles_idx].data, len(self.data)
            )
            for i in range(len(self.places)):
                self.by_handle[self.places[i].handle] = i

    def find_record(
        self, handle: Int, expected_type: Int = 0
    ) -> Optional[ObjectRecord]:
        """Open the object record for `handle`, optionally checking its type code.
        """
        if handle == 0 or handle not in self.by_handle:
            return None
        var idx = self.by_handle.get(handle, -1)
        if idx < 0 or idx >= len(self.places):
            return None
        var rec = open_object(
            self.data,
            self.places[idx].offset,
            r2007=self.r2007,
            r2004=self.r2004,
            r14=self.r14,
        )
        if rec.handle != handle or (
            expected_type != 0 and rec.type != expected_type
        ):
            return None
        return rec^


def _version_code(ver: DwgVersion) -> String:
    if ver == DWG_AC1012:
        return "AC1012"
    if ver == DWG_AC1014:
        return "AC1014"
    if ver == DWG_AC1015:
        return "AC1015"
    if ver == DWG_AC1018:
        return "AC1018"
    if ver == DWG_AC1021:
        return "AC1021"
    if ver == DWG_AC1024:
        return "AC1024"
    if ver == DWG_AC1027:
        return "AC1027"
    if ver == DWG_AC1032:
        return "AC1032"
    return ""


def _version_year(ver: DwgVersion) -> Int:
    if ver == DWG_AC1012:
        return 1995
    if ver == DWG_AC1014:
        return 1998
    if ver == DWG_AC1015:
        return 2000
    if ver == DWG_AC1018:
        return 2004
    if ver == DWG_AC1021:
        return 2007
    if ver == DWG_AC1024:
        return 2010
    if ver == DWG_AC1027:
        return 2013
    if ver == DWG_AC1032:
        return 2018
    return 0


def decode_dwg_header_from_sections(sections: DwgSections) -> DwgHeaderMetadata:
    """Extract versioned header metadata from parsed DWG sections."""
    var idx = sections.find("AcDb:Header")
    if idx < 0:
        return DwgHeaderMetadata()
    return decode_dwg_header_metadata(
        sections.sections[idx].data,
        _version_year(sections.version),
        sections.maintenance,
    )


def read_dwg_header_summary(data: List[UInt8]) raises -> DwgHeaderMetadata:
    """Parse a DWG byte buffer and decode its `AcDb:Header` metadata."""
    var sections = parse_dwg_sections(data)
    return decode_dwg_header_from_sections(sections)


def write_dwg_header_dxf(data: List[UInt8]) raises -> String:
    """Render an ASCII DXF `HEADER` section directly from DWG bytes."""
    var meta = read_dwg_header_summary(data)
    var out = String()
    write_dxf_header_section(out, meta)
    return out^


def read_dwg_root_dictionary_from_sections(
    sections: DwgSections,
) raises -> RootDictionary:
    """Locate and decode the root named-object dictionary from parsed sections.
    """
    var index = DwgObjectIndex(sections)
    for i in range(len(index.places)):
        var rec = open_object(
            index.data,
            index.places[i].offset,
            r2007=index.r2007,
            r2004=index.r2004,
            r14=index.r14,
        )
        if rec.type != DWG_TYPE_DICTIONARY or rec.handle == 0:
            continue
        var root = RootDictionary()
        if decode_root_dictionary(index.data, rec, index.version_year, root):
            return root^
    return RootDictionary()


def _class_entries_at(data: List[UInt8], offset: Int) -> List[DwgClassEntry]:
    var out = List[DwgClassEntry]()
    if len(data) < offset + 4:
        return out^
    var bits = 0
    for idx in range(4):
        bits |= Int(data[offset + idx]) << (8 * idx)
    if bits < 32 or bits > (len(data) - offset) * 8:
        return out^
    var c = BitCursor(0, (offset + 4) * 8, offset * 8 + bits, False)
    var strings = record_strings(data, c)
    if strings.failed:
        return out^
    c.end = strings.pos
    var last = take_short(data, c)
    skip_bits(c, 17)
    if c.failed or last < 500 or 17 * (last - 499) > c.end - c.pos:
        return out^
    for _ in range(499, last):  # pragma: no branch
        var entry = DwgClassEntry()
        entry.class_number = take_short(data, c)
        entry.proxy_flags = take_short(data, c)
        entry.is_zombie = take(data, c, 1) != 0
        entry.item_class_id = take_short(data, c)
        entry.instance_count = take_long(data, c)
        _ = take_long(data, c)
        _ = take_long(data, c)
        _ = take_long(data, c)
        _ = take_long(data, c)
        entry.app_name = take_text(data, strings)
        entry.cpp_name = take_text(data, strings)
        entry.dxf_name = take_text(data, strings)
        if c.failed or strings.failed or entry.class_number < 500:
            return List[DwgClassEntry]()
        out.append(entry^)
    return out^


def _class_entries_plain(data: List[UInt8]) -> List[DwgClassEntry]:
    var out = List[DwgClassEntry]()
    if len(data) < 24:
        return out^
    var bits = 0
    for idx in range(4):
        bits |= Int(data[20 + idx]) << (8 * idx)
    if bits < 32 or bits > (len(data) - 20) * 8:
        return out^
    var c = BitCursor(0, 24 * 8, 20 * 8 + bits, False)
    var last = take_short(data, c)
    skip_bits(c, 17)
    if c.failed or last < 500 or 17 * (last - 499) > c.end - c.pos:
        return out^
    for _ in range(499, last):  # pragma: no branch
        var entry = DwgClassEntry()
        entry.class_number = take_short(data, c)
        entry.proxy_flags = take_short(data, c)
        entry.app_name = take_plain(data, c)
        entry.cpp_name = take_plain(data, c)
        entry.dxf_name = take_plain(data, c)
        entry.is_zombie = take(data, c, 1) != 0
        entry.item_class_id = take_short(data, c)
        if c.failed or entry.class_number < 500:
            return List[DwgClassEntry]()
        out.append(entry^)
    return out^


def dwg_class_entries(sections: DwgSections) -> List[DwgClassEntry]:
    """Parse full DXF class metadata records from the `AcDb:Classes` section."""
    var at = sections.find("AcDb:Classes")
    if at < 0:
        return List[DwgClassEntry]()
    var data = sections.sections[at].data.copy()
    if sections.version == DWG_AC1018:
        return _class_entries_plain(data)
    var res = _class_entries_at(data, 24)
    if len(res) > 0:
        return res^
    res = _class_entries_at(data, 20)
    if len(res) > 0:
        return res^
    return _class_entries_at(data, 16)


def write_dwg_classes_section(mut out: String, entries: List[DwgClassEntry]):
    """Emit a DXF `CLASSES` section from parsed `AcDb:Classes` entries."""
    put_stream_string(out, 0, "SECTION")
    put_stream_string(out, 2, "CLASSES")
    for i in range(len(entries)):
        if entries[i].dxf_name == "":
            continue
        put_stream_string(out, 0, "CLASS")
        put_stream_string(out, 1, entries[i].dxf_name)
        put_stream_string(out, 2, entries[i].cpp_name)
        put_stream_string(out, 3, entries[i].app_name)
        put_stream_int(out, 90, entries[i].proxy_flags)
        put_stream_int(out, 91, entries[i].instance_count)
        put_stream_int(out, 280, 0)
        put_stream_int(out, 281, 1 if entries[i].is_entity() else 0)
    put_stream_string(out, 0, "ENDSEC")


def _find_class_type(classes: Dict[Int, String], target_name: String) -> Int:
    for entry in classes.items():
        if entry.value == target_name:
            return entry.key
    return 0


def _read_owned_dict(
    index: DwgObjectIndex, dict_handle: Int, expected_owner: Int
) -> Optional[DictSubset]:
    var maybe = index.find_record(dict_handle, DWG_TYPE_DICTIONARY)
    if not maybe:
        return None
    var rec = maybe.value().copy()
    var out = DictSubset()
    if not decode_dictionary_owned(
        index.data, rec, index.version_year, expected_owner, out
    ):
        return None
    return out^


def _emit_object_tags(
    mut out: String,
    dxf_name: String,
    handle: Int,
    owner: Int,
    tags: MlTags,
):
    put_stream_string(out, 0, dxf_name)
    put_stream_handle(out, 5, handle)
    put_stream_handle(out, 330, owner)
    out += tags.to_dxf()


def _emit_dict_entry(mut out: String, key: String, handle: Int):
    if handle != 0:
        put_stream_string(out, 3, key)
        put_stream_handle(out, 350, handle)


def _emit_root_dictionary(mut out: String, root: RootDictionary):
    put_stream_string(out, 0, "DICTIONARY")
    put_stream_handle(out, 5, root.handle)
    put_stream_handle(out, 330, 0)
    put_stream_string(out, 100, "AcDbDictionary")
    put_stream_int(out, 281, 1)
    _emit_dict_entry(out, "ACAD_DETAILVIEWSTYLE", root.detailviewstyle_dict)
    _emit_dict_entry(out, "ACAD_GROUP", root.group_dict)
    _emit_dict_entry(out, "ACAD_LAYOUT", root.layout_dict)
    _emit_dict_entry(out, "ACAD_MATERIAL", root.material_dict)
    _emit_dict_entry(out, "ACAD_MLEADERSTYLE", root.mleader_style_dict)
    _emit_dict_entry(out, "ACAD_MLINESTYLE", root.mline_style_dict)
    _emit_dict_entry(out, "ACAD_SCALELIST", root.scale_list_dict)
    _emit_dict_entry(out, "ACAD_SECTIONVIEWSTYLE", root.sectionviewstyle_dict)
    _emit_dict_entry(out, "ACAD_TABLESTYLE", root.table_style_dict)
    _emit_dict_entry(out, "ACAD_VISUALSTYLE", root.visualstyle_dict)


def _emit_child_dictionary(
    mut out: String, handle: Int, owner: Int, dict: DictSubset
):
    put_stream_string(out, 0, "DICTIONARY")
    put_stream_handle(out, 5, handle)
    put_stream_handle(out, 330, owner)
    put_stream_string(out, 100, "AcDbDictionary")
    put_stream_int(out, 281, 1)
    for i in range(len(dict.keys)):
        if dict.keys[i].name == "" or dict.keys[i].target == 0:
            continue
        put_stream_string(out, 3, dict.keys[i].name)
        put_stream_handle(out, 350, dict.keys[i].target)


struct DecodedMLeader(Copyable, Movable):
    """One decoded `AcDbMLeader` ready for emission in `ENTITIES` or `BLOCKS`.
    """

    var handle: Int
    var mode: Int
    var owner: Int
    var layer_name: String
    var body_dxf: String

    def __init__(
        out self,
        handle: Int,
        mode: Int,
        owner: Int,
        layer_name: String,
        body_dxf: String,
    ):
        self.handle = handle
        self.mode = mode
        self.owner = owner
        self.layer_name = layer_name
        self.body_dxf = body_dxf


def _collect_extended_objects(
    index: DwgObjectIndex,
    classes: Dict[Int, String],
    root: RootDictionary,
    mut summary: DwgExtendedSummary,
    mut objects_dxf: String,
    mut layout_blocks: Dict[Int, Int],
    mut decoded_hatches: Dict[Int, String],
    mut decoded_tables: Dict[Int, String],
    mut decoded_mleaders: List[DecodedMLeader],
    reference_entries: String = "",
    multiline_fields: Dict[Int, String] = Dict[Int, String](),
):
    _emit_root_dictionary(objects_dxf, root)
    objects_dxf += reference_entries
    var scale_type = _find_class_type(classes, "SCALE")
    if root.scale_list_dict != 0:
        var sd = _read_owned_dict(index, root.scale_list_dict, root.handle)
        if sd:
            var sdict = sd.value().copy()
            summary.scale_count = len(sdict.keys)
            _emit_child_dictionary(
                objects_dxf, root.scale_list_dict, root.handle, sdict
            )
            if scale_type != 0:
                for i in range(len(sdict.keys)):
                    var sh = sdict.keys[i].target
                    var s_maybe = index.find_record(sh, scale_type)
                    if not s_maybe:
                        continue
                    var srec = s_maybe.value().copy()
                    var stags = MlTags()
                    if read_scale_record(
                        index.data,
                        srec,
                        index.version_year,
                        root.scale_list_dict,
                        stags,
                    ):
                        summary.scale_decoded += 1
                        _emit_object_tags(
                            objects_dxf,
                            "SCALE",
                            sh,
                            root.scale_list_dict,
                            stags,
                        )

    var vs_type = _find_class_type(classes, "VISUALSTYLE")
    var dvs_type = _find_class_type(classes, "ACDBDETAILVIEWSTYLE")
    var svs_type = _find_class_type(classes, "ACDBSECTIONVIEWSTYLE")
    var mls_type = _find_class_type(classes, "MLEADERSTYLE")
    var ts_type = _find_class_type(classes, "TABLESTYLE")

    if root.layout_dict != 0:
        var d = _read_owned_dict(index, root.layout_dict, root.handle)
        if d:
            var dict = d.value().copy()
            _emit_child_dictionary(
                objects_dxf, root.layout_dict, root.handle, dict
            )
            for i in range(len(dict.keys)):
                var h = dict.keys[i].target
                var maybe = index.find_record(h)
                if not maybe:
                    continue
                var rec = maybe.value().copy()
                var layout = decode_layout(index.data, rec, index.version_year)
                if layout:
                    var lay = layout.value().copy()
                    summary.layout_count += 1
                    put_stream_string(objects_dxf, 0, "LAYOUT")
                    put_stream_handle(objects_dxf, 5, h)
                    put_stream_handle(objects_dxf, 330, root.layout_dict)
                    put_stream_string(objects_dxf, 100, "AcDbPlotSettings")
                    objects_dxf += lay.plot_tags.to_dxf()
                    put_stream_string(objects_dxf, 100, "AcDbLayout")
                    put_stream_string(objects_dxf, 1, lay.name)
                    objects_dxf += lay.settings_tags.to_dxf()
                    if lay.block_handle != 0:  # pragma: no branch
                        put_stream_handle(objects_dxf, 330, lay.block_handle)
                        layout_blocks[lay.block_handle] = h

    if root.visualstyle_dict != 0 and vs_type != 0:
        var d = _read_owned_dict(index, root.visualstyle_dict, root.handle)
        if d:
            var dict = d.value().copy()
            _emit_child_dictionary(
                objects_dxf, root.visualstyle_dict, root.handle, dict
            )
            for i in range(len(dict.keys)):
                var h = dict.keys[i].target
                var maybe = index.find_record(h, vs_type)
                if not maybe:
                    continue
                var rec = maybe.value().copy()
                var tags = MlTags()
                if read_visualstyle(
                    index.data,
                    rec,
                    index.version_year,
                    root.visualstyle_dict,
                    tags,
                ):
                    summary.visualstyle_count += 1
                    _emit_object_tags(
                        objects_dxf,
                        "VISUALSTYLE",
                        h,
                        root.visualstyle_dict,
                        tags,
                    )

    if root.detailviewstyle_dict != 0 and dvs_type != 0:
        var d = _read_owned_dict(index, root.detailviewstyle_dict, root.handle)
        if d:
            var dict = d.value().copy()
            _emit_child_dictionary(
                objects_dxf, root.detailviewstyle_dict, root.handle, dict
            )
            for i in range(len(dict.keys)):
                var h = dict.keys[i].target
                var maybe = index.find_record(h, dvs_type)
                if not maybe:
                    continue
                var rec = maybe.value().copy()
                var tags = MlTags()
                if decode_detailviewstyle(
                    index.data,
                    rec,
                    index.version_year,
                    root.detailviewstyle_dict,
                    tags,
                ):
                    summary.detailviewstyle_count += 1
                    _emit_object_tags(
                        objects_dxf,
                        "ACDBDETAILVIEWSTYLE",
                        h,
                        root.detailviewstyle_dict,
                        tags,
                    )

    if root.sectionviewstyle_dict != 0 and svs_type != 0:
        var d = _read_owned_dict(index, root.sectionviewstyle_dict, root.handle)
        if d:
            var dict = d.value().copy()
            _emit_child_dictionary(
                objects_dxf, root.sectionviewstyle_dict, root.handle, dict
            )
            for i in range(len(dict.keys)):
                var h = dict.keys[i].target
                var maybe = index.find_record(h, svs_type)
                if not maybe:
                    continue
                var rec = maybe.value().copy()
                var tags = MlTags()
                if decode_sectionviewstyle(
                    index.data,
                    rec,
                    index.version_year,
                    root.sectionviewstyle_dict,
                    tags,
                ):
                    summary.sectionviewstyle_count += 1
                    _emit_object_tags(
                        objects_dxf,
                        "ACDBSECTIONVIEWSTYLE",
                        h,
                        root.sectionviewstyle_dict,
                        tags,
                    )

    if root.group_dict != 0:
        var d = _read_owned_dict(index, root.group_dict, root.handle)
        if d:
            var dict = d.value().copy()
            _emit_child_dictionary(
                objects_dxf, root.group_dict, root.handle, dict
            )
            for i in range(len(dict.keys)):
                var h = dict.keys[i].target
                var maybe = index.find_record(h, DWG_TYPE_GROUP)
                if not maybe:
                    continue
                var rec = maybe.value().copy()
                var tags = MlTags()
                var members = List[Int]()
                if decode_group_record(
                    index.data,
                    rec,
                    index.version_year,
                    root.group_dict,
                    tags,
                    members,
                ):
                    summary.group_count += 1
                    _emit_object_tags(
                        objects_dxf, "GROUP", h, root.group_dict, tags
                    )

    if root.material_dict != 0:
        var mat_type = _find_class_type(classes, "MATERIAL")
        var maybe = index.find_record(root.material_dict, DWG_TYPE_DICTIONARY)
        if maybe:
            var rec = maybe.value().copy()
            var mat_dict = DictSubset()
            if decode_material_dictionary(
                index.data, rec, index.version_year, root.handle, 0, mat_dict
            ):
                _emit_child_dictionary(
                    objects_dxf, root.material_dict, root.handle, mat_dict
                )
                summary.material_count = len(mat_dict.keys)
                var app_h = List[Int]()
                var app_n = List[String]()
                _collect_table_records(index, DWG_TYPE_APPID, app_h, app_n)
                var app_names = Dict[Int, String]()
                for ai in range(len(app_h)):
                    app_names[app_h[ai]] = app_n[ai]
                for i in range(len(mat_dict.keys)):
                    var mh = mat_dict.keys[i].target
                    var m_maybe = index.find_record(mh, mat_type)
                    if not m_maybe:
                        continue
                    var mrec = m_maybe.value().copy()
                    var mat_out = MaterialRecord()
                    var mxdict = 0
                    if decode_material(
                        index.data,
                        mrec,
                        index.version_year,
                        root.material_dict,
                        mat_dict.keys[i].name,
                        app_names,
                        mat_out,
                        mxdict,
                    ):
                        summary.material_decoded += 1
                        _emit_object_tags(
                            objects_dxf,
                            "MATERIAL",
                            mh,
                            root.material_dict,
                            mat_out.tags,
                        )
                        if len(mat_out.eed.items) > 0:
                            objects_dxf += mat_out.eed.to_dxf()
                        if mxdict != 0:
                            var xd = _read_owned_dict(index, mxdict, mh)
                            if xd:
                                var xdict_sub = xd.value().copy()
                                _emit_child_dictionary(
                                    objects_dxf, mxdict, mh, xdict_sub
                                )
                                for xi in range(len(xdict_sub.keys)):
                                    var xh = xdict_sub.keys[xi].target
                                    var xm = index.find_record(xh)
                                    if not xm:
                                        continue
                                    var xrec = xm.value().copy()
                                    var xout = MaterialXrecord()
                                    if decode_material_xrecord(
                                        index.data,
                                        xrec,
                                        index.version_year,
                                        mxdict,
                                        xout,
                                    ):
                                        summary.material_xrecord_count += 1
                                        put_stream_string(
                                            objects_dxf, 0, "XRECORD"
                                        )
                                        put_stream_handle(objects_dxf, 5, xh)
                                        put_stream_handle(
                                            objects_dxf, 330, mxdict
                                        )
                                        put_stream_string(
                                            objects_dxf, 100, "AcDbXrecord"
                                        )
                                        objects_dxf += xout.tags.to_dxf()

    if root.mline_style_dict != 0:
        var d = _read_owned_dict(index, root.mline_style_dict, root.handle)
        if d:
            var dict = d.value().copy()
            _emit_child_dictionary(
                objects_dxf, root.mline_style_dict, root.handle, dict
            )
            for i in range(len(dict.keys)):
                var h = dict.keys[i].target
                var body = multiline_fields.get(h, "")
                if body == "":
                    var maybe = index.find_record(h)
                    if not maybe:
                        continue
                    var rec = maybe.value().copy()
                    var style = decode_mline_style(
                        index.data, rec, index.version_year
                    )
                    if not style:
                        continue
                    body = mline_style_fields(
                        style.value(), Dict[Int, String](), List[Int]()
                    ).to_dxf()
                summary.mline_style_count += 1
                put_stream_string(objects_dxf, 0, "MLINESTYLE")
                put_stream_handle(objects_dxf, 5, h)
                put_stream_handle(objects_dxf, 330, root.mline_style_dict)
                objects_dxf += body

    if root.mleader_style_dict != 0 and mls_type != 0:
        var d = _read_owned_dict(index, root.mleader_style_dict, root.handle)
        if d:
            var dict = d.value().copy()
            _emit_child_dictionary(
                objects_dxf, root.mleader_style_dict, root.handle, dict
            )
            for i in range(len(dict.keys)):
                var h = dict.keys[i].target
                var maybe = index.find_record(h, mls_type)
                if not maybe:
                    continue
                var rec = maybe.value().copy()
                var owner = 0
                if (
                    not object_prefix(
                        index.data, rec, index.version_year, owner
                    )
                    or owner != root.mleader_style_dict
                ):
                    continue
                var tags = decode_mleader_style(
                    index.data, rec, index.version_year
                )
                if tags:
                    summary.mleader_style_count += 1
                    _emit_object_tags(
                        objects_dxf,
                        "MLEADERSTYLE",
                        h,
                        root.mleader_style_dict,
                        tags.value(),
                    )

    if root.table_style_dict != 0 and ts_type != 0:
        var d = _read_owned_dict(index, root.table_style_dict, root.handle)
        if d:
            var dict = d.value().copy()
            _emit_child_dictionary(
                objects_dxf, root.table_style_dict, root.handle, dict
            )
            for i in range(len(dict.keys)):
                var h = dict.keys[i].target
                var maybe = index.find_record(h, ts_type)
                if not maybe:
                    continue
                var orig_rec = maybe.value().copy()
                var rec = orig_rec.copy()
                var strings = record_strings(index.data, rec.body)
                if strings.failed:
                    continue
                var owner = 0
                if (
                    not object_prefix(
                        index.data, rec, index.version_year, owner
                    )
                    or owner != root.table_style_dict
                ):
                    continue
                rec.body.end = strings.pos
                var decoder = MlDecoder(rec, strings, index.version_year)
                var tags = MlTags()
                var ok = decode_linked_table_style(index.data, decoder, tags)
                if not ok:
                    var leg_owner = 0
                    var leg_tags = decode_table_style_legacy(
                        index.data, orig_rec, index.version_year, leg_owner
                    )
                    if leg_tags:
                        # The owner check above already required this owner.
                        if (
                            leg_owner == root.table_style_dict
                        ):  # pragma: no branch
                            tags = leg_tags.value().copy()
                            ok = True
                if ok:
                    summary.table_style_count += 1
                    _emit_object_tags(
                        objects_dxf,
                        "TABLESTYLE",
                        h,
                        root.table_style_dict,
                        tags,
                    )

    _scan_typed_extended_objects(
        index,
        classes,
        summary,
        objects_dxf,
        decoded_hatches,
        decoded_tables,
        decoded_mleaders,
    )


def _scan_typed_extended_objects(
    index: DwgObjectIndex,
    classes: Dict[Int, String],
    mut summary: DwgExtendedSummary,
    mut objects_dxf: String,
    mut decoded_hatches: Dict[Int, String],
    mut decoded_tables: Dict[Int, String],
    mut decoded_mleaders: List[DecodedMLeader],
):
    var dimassoc_type = _find_class_type(classes, "DIMASSOC")
    var sortents_type = _find_class_type(classes, "SORTENTSTABLE")
    var sh_history_type = _find_class_type(classes, "ACSH_HISTORY_CLASS")
    var assoc_net_type = _find_class_type(classes, "ACDBASSOCNETWORK")
    var constraint_grp_type = _find_class_type(
        classes, "ACDBASSOC2DCONSTRAINTGROUP"
    )
    var assoc_dep_type = _find_class_type(classes, "ACDBASSOCGEOMDEPENDENCY")
    var assoc_var_type = _find_class_type(classes, "ACDBASSOCVARIABLE")
    var assoc_value_dep_type = _find_class_type(
        classes, "ACDBASSOCVALUEDEPENDENCY"
    )
    var assoc_write_dep_type = _find_class_type(classes, "ACDBASSOCDEPENDENCY")
    var assoc_dim_body_type = _find_class_type(
        classes, "ASSOCDIMDEPENDENCYBODY"
    )
    var eval_graph_type = _find_class_type(classes, "ACAD_EVALUATION_GRAPH")
    var table_type = _find_class_type(classes, "ACAD_TABLE")
    var table_geom_type = _find_class_type(classes, "TABLEGEOMETRY")
    var xrecord_type = _find_class_type(classes, "XRECORD")
    var mleader_type = _find_class_type(classes, "MULTILEADER")
    var spatial_type = _find_class_type(classes, "SPATIAL_FILTER")
    var field_type = _find_class_type(classes, "FIELD")
    var table_rows = List[Int]()
    var table_cols = List[Int]()
    var table_geom_recs = List[Int]()

    var dyn_param_types = List[Int]()
    var dyn_action_types = List[Int]()
    for item in classes.items():
        if item.value.startswith("BLOCK") and item.value.endswith("PARAMETER"):
            dyn_param_types.append(item.key)
        elif item.value.startswith("BLOCK") and item.value.endswith("ACTION"):
            dyn_action_types.append(item.key)

    var app_h_all = List[Int]()
    var app_n_all = List[String]()
    _collect_table_records(index, DWG_TYPE_APPID, app_h_all, app_n_all)
    var global_app_names = Dict[Int, String]()
    for ai in range(len(app_h_all)):
        global_app_names[app_h_all[ai]] = app_n_all[ai]

    var layer_h_all = List[Int]()
    var layer_n_all = List[String]()
    _collect_table_records(index, DWG_TYPE_LAYER, layer_h_all, layer_n_all)
    var global_layer_names = Dict[Int, String]()
    for li in range(len(layer_h_all)):
        global_layer_names[layer_h_all[li]] = layer_n_all[li]

    var all_field_entries = List[FieldEntry]()
    var all_valid_handles = List[Int]()
    if field_type != 0:
        for i in range(len(index.places)):  # pragma: no branch
            var frec = open_object(
                index.data,
                index.places[i].offset,
                r2007=index.r2007,
                r2004=index.r2004,
                r14=index.r14,
            )
            if frec.type == field_type and frec.handle != 0:
                all_field_entries.append(FieldEntry(frec.handle))
        if len(all_field_entries) > 0:
            for item in index.by_handle.items():  # pragma: no branch
                all_valid_handles.append(item.key)

    for i in range(len(index.places)):  # pragma: no branch
        var rec = open_object(
            index.data,
            index.places[i].offset,
            r2007=index.r2007,
            r2004=index.r2004,
            r14=index.r14,
        )
        if rec.handle == 0:
            continue
        var t = rec.type
        if t == DWG_TYPE_HATCH:
            summary.hatch_entity_count += 1
            var orig_hh = rec.handle
            var prefix_start = rec.body
            var _ = entity_head(
                index.data,
                rec,
                index.version_year >= 2013,
                index.r2007,
                index.r2004,
                index.version_year == 2000,
                index.r14,
            )
            var hp = decode_hatch_payload(
                index.data, rec, index.version_year, prefix_start
            )
            if hp:
                summary.hatch_decoded += 1
                var hatch_buf = String()
                write_hatch_dxf(hatch_buf, hp.value(), global_app_names)
                decoded_hatches[orig_hh] = hatch_buf^
        elif dimassoc_type != 0 and t == dimassoc_type:
            summary.dimassoc_count += 1
            var orig_da = rec.copy()
            var owner_dict = 0
            if object_prefix(index.data, rec, index.version_year, owner_dict):
                var probe_refs = rec.refs
                var target_dim = take_handle(index.data, probe_refs, rec.handle)
                var tags = MlTags()
                if target_dim != 0 and decode_dimassoc(
                    index.data,
                    orig_da,
                    index.version_year,
                    owner_dict,
                    target_dim,
                    tags,
                ):
                    summary.dimassoc_decoded += 1
                    _emit_object_tags(
                        objects_dxf,
                        "DIMASSOC",
                        orig_da.handle,
                        owner_dict,
                        tags,
                    )
        elif sortents_type != 0 and t == sortents_type:
            summary.sortents_count += 1
            var owner = 0
            if object_prefix(index.data, rec, index.version_year, owner):
                var probe_refs = rec.refs
                var block_h = take_handle(index.data, probe_refs, rec.handle)
                var tags = MlTags()
                if block_h != 0 and decode_sortents_table(
                    index.data, rec, block_h, tags
                ):
                    summary.sortents_decoded += 1
                    _emit_object_tags(
                        objects_dxf, "SORTENTSTABLE", rec.handle, owner, tags
                    )
        elif sh_history_type != 0 and t == sh_history_type:
            summary.sh_history_count += 1
            var tags = MlTags()
            var graph_h = 0
            if decode_sh_history(
                index.data, rec, index.version_year, 0, tags, graph_h
            ):
                summary.sh_history_decoded += 1
        elif assoc_net_type != 0 and t == assoc_net_type:
            summary.assoc_network_count += 1
            var strings = record_strings(index.data, rec.body)
            var owner = 0
            if object_prefix(index.data, rec, index.version_year, owner):
                if not strings.failed:
                    rec.body.end = strings.pos
                elif rec.body.end > rec.body.pos:
                    var flag = BitCursor(
                        rec.body.base, rec.body.end - 1, rec.body.end, False
                    )
                    if take(index.data, flag, 1) == 0:
                        rec.body.end -= 1
                var tags = MlTags()
                var owning_net = 0
                var links = List[Int]()
                var mask = 0
                if decode_assoc_network(
                    index.data,
                    rec,
                    index.version_year,
                    tags,
                    owning_net,
                    links,
                    mask,
                ):
                    summary.assoc_network_decoded += 1
                    _emit_object_tags(
                        objects_dxf,
                        "ACDBASSOCNETWORK",
                        rec.handle,
                        owning_net,
                        tags,
                    )
        elif constraint_grp_type != 0 and t == constraint_grp_type:
            summary.constraint_group_count += 1
            var orig_cg = rec.copy()
            var owner = 0
            if object_prefix(index.data, rec, index.version_year, owner):
                var tags = MlTags()
                var owning_net = 0
                var deps_h = List[Int]()
                if decode_constraint_group(
                    index.data,
                    rec,
                    index.version_year,
                    tags,
                    owning_net,
                    deps_h,
                ):
                    summary.constraint_group_decoded += 1
                    _emit_object_tags(
                        objects_dxf,
                        "ACDBASSOC2DCONSTRAINTGROUP",
                        orig_cg.handle,
                        owner,
                        tags,
                    )
                elif index.version_year == 2018:
                    var r2 = orig_cg.copy()
                    var owner2 = 0
                    if object_prefix(  # pragma: no branch
                        index.data, r2, index.version_year, owner2
                    ):
                        var s2 = record_strings(index.data, r2.body)
                        if not s2.failed:
                            r2.body.end = s2.pos
                            var tags2 = MlTags()
                            var owning2 = 0
                            var out_deps = List[ConstraintDependency]()
                            if decode_assoc_action(
                                index.data,
                                r2,
                                index.version_year,
                                tags2,
                                owning2,
                            ) and decode_constraint_group_v2(
                                index.data,
                                r2,
                                s2,
                                index.version_year,
                                tags2,
                                out_deps,
                            ):
                                summary.constraint_group_decoded += 1
                                _emit_object_tags(
                                    objects_dxf,
                                    "ACDBASSOC2DCONSTRAINTGROUP",
                                    orig_cg.handle,
                                    owner2,
                                    tags2,
                                )
        elif assoc_dep_type != 0 and t == assoc_dep_type:
            summary.assoc_dep_count += 1
            var orig_dep = rec.copy()
            var strings = record_strings(index.data, rec.body)
            var owner = 0
            if object_prefix(index.data, rec, index.version_year, owner):
                var decoded_dep = False
                var dep_tags = MlTags()
                var dep_copy = rec.copy()
                if index.version_year != 2010:
                    if not strings.failed:
                        dep_copy.body.end = strings.pos
                    elif dep_copy.body.end > dep_copy.body.pos:
                        var flag = BitCursor(
                            dep_copy.body.base,
                            dep_copy.body.end - 1,
                            dep_copy.body.end,
                            False,
                        )
                        if take(index.data, flag, 1) == 0:
                            dep_copy.body.end -= 1
                var target_h = 0
                if decode_assoc_dependency(
                    index.data, dep_copy, index.version_year, dep_tags, target_h
                ):
                    decoded_dep = True
                elif index.version_year == 2018:
                    var r2 = orig_dep.copy()
                    var owner2 = 0
                    if object_prefix(  # pragma: no branch
                        index.data, r2, index.version_year, owner2
                    ):
                        dep_tags = MlTags()
                        var item = AssocItemMeta(
                            ASSOC_GEOM_DEP, orig_dep.handle
                        )
                        item.owner = owner2
                        if decode_assoc_support(
                            index.data, r2, index.version_year, dep_tags, item
                        ):
                            owner = owner2
                            decoded_dep = True
                if decoded_dep:
                    summary.assoc_dep_decoded += 1
                    _emit_object_tags(
                        objects_dxf,
                        "ACDBASSOCGEOMDEPENDENCY",
                        orig_dep.handle,
                        owner,
                        dep_tags,
                    )
        elif assoc_var_type != 0 and t == assoc_var_type:
            summary.assoc_var_count += 1
            var orig_h = rec.handle
            var owner = 0
            if object_prefix(index.data, rec, index.version_year, owner):
                var tags = MlTags()
                var item = AssocItemMeta(ASSOC_VARIABLE, orig_h)
                item.owner = owner
                if decode_assoc_support(
                    index.data, rec, index.version_year, tags, item
                ):
                    summary.assoc_var_decoded += 1
                    _emit_object_tags(
                        objects_dxf, "ACDBASSOCVARIABLE", orig_h, owner, tags
                    )
        elif assoc_value_dep_type != 0 and t == assoc_value_dep_type:
            summary.assoc_value_dep_count += 1
            var orig_h = rec.handle
            var owner = 0
            if object_prefix(index.data, rec, index.version_year, owner):
                var tags = MlTags()
                var item = AssocItemMeta(ASSOC_VALUE_DEP, orig_h)
                item.owner = owner
                if decode_assoc_support(
                    index.data, rec, index.version_year, tags, item
                ):
                    summary.assoc_value_dep_decoded += 1
                    _emit_object_tags(
                        objects_dxf,
                        "ACDBASSOCVALUEDEPENDENCY",
                        orig_h,
                        owner,
                        tags,
                    )
        elif assoc_write_dep_type != 0 and t == assoc_write_dep_type:
            summary.assoc_write_dep_count += 1
            var orig_h = rec.handle
            var owner = 0
            if object_prefix(index.data, rec, index.version_year, owner):
                var tags = MlTags()
                var item = AssocItemMeta(ASSOC_WRITE_DEP, orig_h)
                item.owner = owner
                if decode_assoc_support(
                    index.data, rec, index.version_year, tags, item
                ):
                    summary.assoc_write_dep_decoded += 1
                    _emit_object_tags(
                        objects_dxf,
                        "ACDBASSOCDEPENDENCY",
                        orig_h,
                        owner,
                        tags,
                    )
        elif assoc_dim_body_type != 0 and t == assoc_dim_body_type:
            summary.assoc_dim_body_count += 1
            var orig_h = rec.handle
            var owner = 0
            if object_prefix(index.data, rec, index.version_year, owner):
                var tags = MlTags()
                var item = AssocItemMeta(ASSOC_DIM_BODY, orig_h)
                item.owner = owner
                if decode_assoc_support(
                    index.data, rec, index.version_year, tags, item
                ):
                    summary.assoc_dim_body_decoded += 1
                    _emit_object_tags(
                        objects_dxf,
                        "ASSOCDIMDEPENDENCYBODY",
                        orig_h,
                        owner,
                        tags,
                    )
        elif eval_graph_type != 0 and t == eval_graph_type:
            summary.eval_graph_count += 1
            var orig_gh = rec.handle
            var g_owner = 0
            var g_tags = MlTags()
            var node_handles = List[Int]()
            var node_ids = List[Int]()
            if decode_eval_graph_record(
                index.data,
                rec,
                index.version_year,
                g_owner,
                g_tags,
                node_handles,
                node_ids,
            ):
                summary.eval_graph_decoded += 1
                _emit_object_tags(
                    objects_dxf,
                    "ACAD_EVALUATION_GRAPH",
                    orig_gh,
                    g_owner,
                    g_tags,
                )
                var links = List[DynNodeLink]()
                var node_names = List[String]()
                for j in range(len(node_handles)):  # pragma: no branch
                    var nh = node_handles[j]
                    var nid = node_ids[j]
                    var found = index.find_record(nh, 0)
                    var dname = String()
                    var nkind = -1
                    if found:
                        var ntype = found.value().type
                        if ntype in classes:
                            dname = classes.get(ntype, String())
                            nkind = dynamic_node_kind_from_name(dname)
                    links.append(DynNodeLink(nh, nid, nkind))
                    node_names.append(dname)
                for j in range(len(links)):  # pragma: no branch
                    var nkind = links[j].kind
                    if nkind < 0:
                        continue
                    var nrec = (
                        index.find_record(links[j].handle, 0).value().copy()
                    )
                    var ntags = MlTags()
                    if decode_dynamic_node_record(
                        index.data,
                        nrec,
                        index.version_year,
                        nkind,
                        orig_gh,
                        links[j].id,
                        links,
                        ntags,
                    ):
                        summary.dyn_node_decoded += 1
                        _emit_object_tags(
                            objects_dxf,
                            node_names[j],
                            links[j].handle,
                            orig_gh,
                            ntags,
                        )
        elif table_type != 0 and t == table_type:
            summary.table_entity_count += 1
            var orig_trec = rec.copy()
            var _ = entity_head(
                index.data,
                rec,
                index.version_year >= 2013,
                index.r2007,
                index.r2004,
                index.version_year == 2000,
                index.r14,
            )
            if index.version_year < 2010:
                var inline_tbl = decode_inline_table(
                    index.data, rec, index.version_year
                )
                if inline_tbl:
                    summary.table_decoded += 1
                    var tp = inline_tbl.value().copy()
                    var tbuf = String()
                    put_stream_string(tbuf, 100, "AcDbTable")
                    put_stream_int(tbuf, 280, 0)
                    if tp.style != 0:
                        put_stream_handle(tbuf, 342, tp.style)
                    put_stream_handle(tbuf, 343, tp.block)
                    put_stream_real(tbuf, 11, tp.horizontal.x)
                    put_stream_real(tbuf, 21, tp.horizontal.y)
                    put_stream_real(tbuf, 31, tp.horizontal.z)
                    put_stream_int(tbuf, 90, tp.flags)
                    put_stream_int(tbuf, 91, tp.rows)
                    put_stream_int(tbuf, 92, tp.cols)
                    tbuf += tp.rules.to_dxf()
                    tbuf += tp.sizes.to_dxf()
                    tbuf += tp.cells.to_dxf()
                    decoded_tables[orig_trec.handle] = tbuf^
            else:
                var t_strings = record_strings(index.data, rec.body)
                if not t_strings.failed:
                    rec.body.end = t_strings.pos
                    var td = MlDecoder(rec, t_strings, index.version_year)
                    _ = take_coord(index.data, td.body)
                    var t_scale_flag = take(index.data, td.body, 2)
                    var t_sx = (
                        take_double(index.data, td.body) if t_scale_flag == 0
                        or t_scale_flag == 2 else 1.0
                    )
                    if t_scale_flag < 2:
                        _ = take_dd(index.data, td.body, t_sx)
                        _ = take_dd(index.data, td.body, t_sx)
                    _ = take_bd(index.data, td.body)
                    _ = take_coord(index.data, td.body)
                    var t_attrs = take(index.data, td.body, 1) != 0
                    var t_owned = take_long(
                        index.data, td.body
                    ) if t_attrs else 0
                    var t_block = take_handle(index.data, td.refs, td.handle)
                    if (
                        t_block != 0
                        and t_owned <= (td.refs.end - td.refs.pos) // 8
                    ):
                        for _ in range(t_owned):
                            _ = take_handle(index.data, td.refs, td.handle)
                        if t_attrs:
                            _ = take_handle(index.data, td.refs, td.handle)
                        var tpayload = LinkedTablePayload()
                        if decode_modern_table(
                            index.data, td, index.version_year, tpayload
                        ):
                            summary.table_decoded += 1
                            table_rows.append(tpayload.legacy.rows)
                            table_cols.append(tpayload.legacy.cols)
                            var tbuf = String()
                            put_stream_string(tbuf, 100, "AcDbTable")
                            put_stream_int(tbuf, 280, 0)
                            if tpayload.style_handle != 0:
                                put_stream_handle(
                                    tbuf, 342, tpayload.style_handle
                                )
                            put_stream_handle(tbuf, 343, t_block)
                            put_stream_real(tbuf, 11, tpayload.horizontal[0])
                            put_stream_real(tbuf, 21, tpayload.horizontal[1])
                            put_stream_real(tbuf, 31, tpayload.horizontal[2])
                            put_stream_int(tbuf, 90, tpayload.legacy.flags)
                            put_stream_int(tbuf, 91, tpayload.legacy.rows)
                            put_stream_int(tbuf, 92, tpayload.legacy.cols)
                            tbuf += tpayload.legacy.rules.to_dxf()
                            tbuf += tpayload.legacy.sizes.to_dxf()
                            tbuf += tpayload.legacy.cells.to_dxf()
                            decoded_tables[orig_trec.handle] = tbuf^
            _ = orig_trec
        elif table_geom_type != 0 and t == table_geom_type:
            table_geom_recs.append(index.places[i].offset)
        elif xrecord_type != 0 and t == xrecord_type:
            var xr_owner = 0
            if object_prefix(index.data, rec, index.version_year, xr_owner):
                var rt_payload = LinkedTablePayload()
                if decode_table_roundtrip_xrecord(index.data, rec, rt_payload):
                    summary.table_roundtrip_decoded += 1
                    put_stream_string(objects_dxf, 0, "XRECORD")
                    put_stream_handle(objects_dxf, 5, rec.handle)
                    put_stream_handle(objects_dxf, 330, xr_owner)
                    put_stream_string(objects_dxf, 100, "AcDbXrecord")
                    objects_dxf += rt_payload.roundtrip.to_dxf()
        elif mleader_type != 0 and t == mleader_type:
            summary.mleader_entity_count += 1
            var orig_ml_h = rec.handle
            var ml_head = entity_head(
                index.data,
                rec,
                index.version_year >= 2013,
                index.r2007,
                index.r2004,
                index.version_year == 2000,
                index.r14,
            )
            var ml_maybe = decode_mleader(index.data, rec, index.version_year)
            if ml_maybe:
                summary.mleader_decoded += 1
                var ml_layer = global_layer_names.get(ml_head.layer, "0")
                decoded_mleaders.append(
                    DecodedMLeader(
                        orig_ml_h,
                        ml_head.mode,
                        ml_head.owner,
                        ml_layer,
                        ml_maybe.value().to_dxf(),
                    )
                )
        elif spatial_type != 0 and t == spatial_type:
            summary.spatial_filter_count += 1
        elif field_type != 0 and t == field_type:
            summary.field_count += 1
            var orig_fh = rec.handle
            var f_owner = 0
            if object_prefix(index.data, rec, index.version_year, f_owner):
                var f_tags = MlTags()
                var tree = FieldReservation()
                if decode_field_payload(
                    index.data,
                    rec,
                    index.version_year,
                    f_tags,
                    all_field_entries,
                    tree,
                    all_valid_handles,
                ):
                    summary.field_decoded += 1
                    _emit_object_tags(
                        objects_dxf, "FIELD", orig_fh, f_owner, f_tags
                    )
                tree.rollback(all_field_entries)
        else:
            var matched = False
            for j in range(len(dyn_param_types)):
                if t == dyn_param_types[j]:
                    summary.dynamic_param_count += 1
                    matched = True
                    break
            if not matched:
                for j in range(len(dyn_action_types)):
                    if t == dyn_action_types[j]:
                        summary.dynamic_action_count += 1
                        break

    if len(table_geom_recs) > 0 and len(table_rows) > 0:
        for gi in range(len(table_geom_recs)):  # pragma: no branch
            if gi >= len(table_rows):
                break
            var grec = open_object(
                index.data,
                table_geom_recs[gi],
                r2007=index.r2007,
                r2004=index.r2004,
                r14=index.r14,
            )
            var g_orig_h = grec.handle
            var g_owner = 0
            if object_prefix(index.data, grec, index.version_year, g_owner):
                var g_str = record_strings(index.data, grec.body)
                if not g_str.failed:
                    grec.body.end = g_str.pos
                else:
                    g_str = BitCursor(
                        grec.body.base, grec.body.end, grec.body.end, False
                    )
                var gd = MlDecoder(grec, g_str, index.version_year)
                var g_tags = MlTags()
                if decode_table_geometry(
                    index.data,
                    gd,
                    table_rows[gi],
                    table_cols[gi],
                    g_tags,
                ):
                    summary.table_geometry_decoded += 1
                    _emit_object_tags(
                        objects_dxf, "TABLEGEOMETRY", g_orig_h, g_owner, g_tags
                    )


def inspect_dwg_bytes(data: List[UInt8]) raises -> DwgExtendedSummary:
    """Decode header metadata, classes, root dictionary, extended objects, and drawing counts.
    """
    var summary = DwgExtendedSummary()
    var ver = dwg_version(data)
    summary.version_code = _version_code(ver)
    summary.version_year = _version_year(ver)

    var sections = parse_dwg_sections(data)
    summary.header = decode_dwg_header_from_sections(sections)
    summary.root = read_dwg_root_dictionary_from_sections(sections)

    var classes = dwg_classes(sections)
    summary.class_count = len(classes)

    var index = DwgObjectIndex(sections)
    summary.object_count = len(index.places)
    var objects_dxf = String()
    var layout_blocks = Dict[Int, Int]()
    var decoded_hatches = Dict[Int, String]()
    var decoded_tables = Dict[Int, String]()
    var decoded_mleaders = List[DecodedMLeader]()
    var root_copy = summary.root.copy()
    if root_copy.handle != 0:
        _collect_extended_objects(
            index,
            classes,
            root_copy,
            summary,
            objects_dxf,
            layout_blocks,
            decoded_hatches,
            decoded_tables,
            decoded_mleaders,
        )

    var acds_dxf = String()
    summary.acds_record_count = write_dwg_acds_section(acds_dxf, sections)

    var drawing = dwg_drawing(sections)
    summary.layer_count = len(drawing.layers)
    summary.block_count = len(drawing.blocks)
    summary.entity_count = len(drawing.entities)
    summary.paper_count = len(drawing.paper)
    summary.viewport_count = len(drawing.viewports)
    summary.skipped_count = drawing.skipped
    summary.unit = drawing.unit
    return summary^


def _emit_table_head(mut out: String, name: String, handle: Int, count: Int):
    put_stream_string(out, 0, "TABLE")
    put_stream_string(out, 2, name)
    put_stream_handle(out, 5, handle)
    put_stream_handle(out, 330, 0)
    put_stream_string(out, 100, "AcDbSymbolTable")
    put_stream_int(out, 70, count)


def _populate_extents_from_drawing(
    mut meta: DwgHeaderMetadata, drawing: Drawing
):
    """Fill zero model extents from decoded entity points when header extents are absent.
    """
    var is_zero = (
        meta.model_min.x == 0.0
        and meta.model_min.y == 0.0
        and meta.model_max.x == 0.0
        and meta.model_max.y == 0.0
    )
    if not is_zero or len(drawing.entities) == 0:
        return
    var have = False
    var min_x = 0.0
    var min_y = 0.0
    var min_z = 0.0
    var max_x = 0.0
    var max_y = 0.0
    var max_z = 0.0
    for i in range(len(drawing.entities)):  # pragma: no branch
        ref e = drawing.entities[i]
        var r = e.radius if len(e.points) == 1 and e.radius > 0.0 else 0.0
        for j in range(len(e.points)):
            var p = e.points[j]
            var lx = p.x - r
            var ly = p.y - r
            var hx = p.x + r
            var hy = p.y + r
            if not have:
                min_x = lx
                min_y = ly
                min_z = p.z
                max_x = hx
                max_y = hy
                max_z = p.z
                have = True
            else:
                if lx < min_x:
                    min_x = lx
                if ly < min_y:
                    min_y = ly
                if p.z < min_z:
                    min_z = p.z
                if hx > max_x:
                    max_x = hx
                if hy > max_y:
                    max_y = hy
                if p.z > max_z:
                    max_z = p.z
    if have:
        meta.model_min = V3(min_x, min_y, min_z)
        meta.model_max = V3(max_x, max_y, max_z)


def _parse_dxf_code(line: String) -> Optional[Int]:
    var b = line.as_bytes()
    var n = len(b)
    if n == 0 or n > 4:
        return None
    var val = 0
    for i in range(n):  # pragma: no branch
        var ch = Int(b[i])
        if ch < 48 or ch > 57:
            return None
        val = val * 10 + (ch - 48)
    if val > 1071:
        return None
    return val


def _collect_table_records(
    index: DwgObjectIndex,
    target_type: Int,
    mut handles: List[Int],
    mut names: List[String],
):
    """Collect handle/name pairs for a fixed-type DWG symbol table."""
    handles.clear()
    names.clear()
    for i in range(len(index.places)):
        var rec = open_object(
            index.data,
            index.places[i].offset,
            r2007=index.r2007,
            r2004=index.r2004,
            r14=index.r14,
        )
        if rec.body.failed or rec.type != target_type:
            continue
        var name: String
        if index.r2004 or index.r14:
            var owner = 0
            if not object_prefix(index.data, rec, index.version_year, owner):
                continue
            name = take_plain(index.data, rec.body)
        else:
            var strings = record_strings(index.data, rec.body)
            if strings.failed:
                continue
            name = take_text(index.data, strings)
            if strings.failed:
                continue
        if name == "":
            continue
        handles.append(rec.handle)
        names.append(name)


def _lower_ascii(s: String) -> String:
    var b = s.as_bytes()
    var out = List[UInt8](capacity=len(b))
    for i in range(len(b)):
        var ch = b[i]
        if ch >= 65 and ch <= 90:
            out.append(ch + 32)
        else:
            out.append(ch)
    return String(from_utf8_lossy=Span(out))


def _find_table_handle(
    handles: List[Int], names: List[String], target: String
) -> Int:
    var key = _lower_ascii(target)
    for i in range(len(names)):
        if _lower_ascii(names[i]) == key:
            return handles[i]
    return 0


def _parse_dxf_pairs(
    raw: String, start: Int, end: Int
) -> Tuple[List[Int], List[String]]:
    var codes = List[Int]()
    var vals = List[String]()
    var bytes = raw.as_bytes()
    var pos = start
    var expect_code = True
    var have_pair = False
    var cur_code = 0
    var cur_val = String()
    while pos < end:
        var nl = pos
        while nl < end and bytes[nl] != 10:
            nl += 1
        var line = String(from_utf8_lossy=Span(bytes)[pos:nl])
        pos = nl + 1 if nl < end else end
        if expect_code:
            var parsed = _parse_dxf_code(line)
            if parsed:
                if have_pair:
                    codes.append(cur_code)
                    vals.append(cur_val)
                cur_code = parsed.value()
                cur_val = String()
                have_pair = True
                expect_code = False
            elif have_pair:
                cur_val += "\\P"
                cur_val += line
        else:
            cur_val = line
            expect_code = True
    if have_pair:
        codes.append(cur_code)
        vals.append(cur_val)
    return (codes^, vals^)


def _emit_normalized_entity(
    mut out: String,
    dxf_type: String,
    codes: List[Int],
    vals: List[String],
    first: Int,
    last: Int,
    handle: Int,
    owner: Int,
    layer_map: Dict[String, Int],
):
    """Keep the common writer's subclasses, coordinates and nested records.

    The extended tables use source DWG handles. Only the record identity,
    space owner and frozen layer pointers need to be mapped here.
    """
    put_stream_string(out, 0, dxf_type)
    put_stream_handle(out, 5, handle)
    var child = (
        dxf_type == "ATTRIB" or dxf_type == "VERTEX" or dxf_type == "SEQEND"
    )
    if not child and owner != 0:
        put_stream_handle(out, 330, owner)
    for i in range(first, last):
        var c = codes[i]
        if c == 5 or (c == 330 and not child):
            continue
        if c == 331 and dxf_type == "VIEWPORT":
            put_stream_handle(out, c, layer_map.get(vals[i], 0))
        elif dxf_type == "TOLERANCE" and c == 1:
            # The tolerance frame already uses DXF control sequences such as ^J.
            put_tag(out, c, vals[i])
        else:
            put_stream_string(out, c, vals[i])


def _append_dxf_body_from_drawing(
    mut out: String,
    drawing: Drawing,
    raw: String,
    layer_handles: List[Int],
    index: DwgObjectIndex,
    mut alloc: HandleAllocator,
    layout_blocks: Dict[Int, Int],
    mut block_map: Dict[Int, Int],
) raises:
    """Emit all 9 standard DXF `TABLES` plus `BLOCKS` and `ENTITIES` with unique handles.
    """
    var blocks_pos = raw.find("0\nSECTION\n2\nBLOCKS\n")

    # Collect real DWG handles for symbol tables where present.
    var real_blk_h = List[Int]()
    var real_blk_n = List[String]()
    _collect_table_records(index, DWG_TYPE_BLOCK_RECORD, real_blk_h, real_blk_n)
    var real_lay_h = List[Int]()
    var real_lay_n = List[String]()
    _collect_table_records(index, DWG_TYPE_LAYER, real_lay_h, real_lay_n)
    var real_st_h = List[Int]()
    var real_st_n = List[String]()
    _collect_table_records(index, DWG_TYPE_STYLE, real_st_h, real_st_n)
    var real_lt_h = List[Int]()
    var real_lt_n = List[String]()
    _collect_table_records(index, DWG_TYPE_LTYPE, real_lt_h, real_lt_n)
    var real_app_h = List[Int]()
    var real_app_n = List[String]()
    _collect_table_records(index, DWG_TYPE_APPID, real_app_h, real_app_n)
    var real_dim_h = List[Int]()
    var real_dim_n = List[String]()
    _collect_table_records(index, DWG_TYPE_DIMSTYLE, real_dim_h, real_dim_n)

    put_stream_string(out, 0, "SECTION")
    put_stream_string(out, 2, "TABLES")

    # 1. VPORT — decode real DWG VPORT records, falling back to *Active.
    var vport_tbl = alloc.alloc()
    var vport_handles = List[Int]()
    var vport_tags = List[MlTags]()
    var vport_real_tbl = 0
    for i in range(len(index.places)):
        var rec = open_object(
            index.data,
            index.places[i].offset,
            r2007=index.r2007,
            r2004=index.r2004,
            r14=index.r14,
        )
        if rec.type != DWG_TYPE_VPORT or rec.handle == 0:
            continue
        if vport_real_tbl == 0:
            var probe = rec.copy()
            var owner_p = 0
            if object_prefix(index.data, probe, index.version_year, owner_p):
                vport_real_tbl = owner_p
        var tags = MlTags()
        if vport_real_tbl != 0 and decode_vport_record(
            index.data, rec, index.version_year, vport_real_tbl, tags
        ):
            vport_handles.append(alloc.claim(rec.handle))
            vport_tags.append(tags^)
    if len(vport_handles) > 0:
        _emit_table_head(out, "VPORT", vport_tbl, len(vport_handles))
        for i in range(len(vport_handles)):  # pragma: no branch
            put_stream_string(out, 0, "VPORT")
            put_stream_handle(out, 5, vport_handles[i])
            put_stream_handle(out, 330, vport_tbl)
            out += vport_tags[i].to_dxf_without_owner()
    else:
        _emit_table_head(out, "VPORT", vport_tbl, 1)
        put_stream_string(out, 0, "VPORT")
        put_stream_handle(out, 5, alloc.alloc())
        put_stream_handle(out, 330, vport_tbl)
        put_stream_string(out, 100, "AcDbSymbolTableRecord")
        put_stream_string(out, 100, "AcDbViewportTableRecord")
        put_stream_string(out, 2, "*Active")
        put_stream_int(out, 70, 0)
        put_stream_string(out, 10, "0.0")
        put_stream_string(out, 20, "0.0")
        put_stream_string(out, 11, "1.0")
        put_stream_string(out, 21, "1.0")
        put_stream_string(out, 40, "297.0")
        put_stream_string(out, 41, "210.0")
    put_stream_string(out, 0, "ENDTAB")

    # 2. LTYPE
    var ltype_tbl = alloc.alloc()
    var lt_count = len(drawing.line_types)
    _emit_table_head(out, "LTYPE", ltype_tbl, lt_count)
    for i in range(lt_count):  # pragma: no branch
        ref lt = drawing.line_types[i]
        var total = 0.0
        for p in range(len(lt.pattern)):
            total += abs(lt.pattern[p])
        var lt_h = alloc.claim(
            _find_table_handle(real_lt_h, real_lt_n, lt.name)
        )
        put_stream_string(out, 0, "LTYPE")
        put_stream_handle(out, 5, lt_h)
        put_stream_handle(out, 330, ltype_tbl)
        put_stream_string(out, 100, "AcDbSymbolTableRecord")
        put_stream_string(out, 100, "AcDbLinetypeTableRecord")
        put_stream_string(out, 2, lt.name)
        put_stream_int(out, 70, 0)
        put_stream_string(
            out, 3, "Solid line" if lt.name == "Continuous" else ""
        )
        put_stream_int(out, 72, 65)
        put_stream_int(out, 73, len(lt.pattern))
        put_stream_real(out, 40, total)
        for p in range(len(lt.pattern)):
            put_stream_real(out, 49, lt.pattern[p])
            if lt.marks[p].kind != 0:
                ref mk = lt.marks[p]
                var flags = 1 if mk.absolute else 0
                if mk.kind == 2:
                    flags |= 2
                else:
                    flags |= 4
                put_stream_int(out, 74, flags)
                put_stream_int(out, 75, mk.shape)
                if mk.style != "":
                    var st_h = _find_table_handle(
                        real_st_h, real_st_n, mk.style
                    )
                    if st_h > 0:
                        put_stream_handle(out, 340, st_h)
                put_stream_real(out, 46, mk.scale)
                put_stream_real(out, 50, mk.rotation * (180.0 / pi))
                put_stream_real(out, 44, mk.dx)
                put_stream_real(out, 45, mk.dy)
                if mk.kind == 2:
                    put_stream_string(out, 9, mk.text)
    put_stream_string(out, 0, "ENDTAB")

    # 3. LAYER
    var layer_tbl = alloc.alloc()
    var layer_map = Dict[String, Int]()
    _emit_table_head(out, "LAYER", layer_tbl, len(drawing.layers))
    for i in range(len(drawing.layers)):  # pragma: no branch
        ref lay = drawing.layers[i]
        var lay_h = alloc.claim(
            _find_table_handle(real_lay_h, real_lay_n, lay.name)
        )
        layer_map[_hex_upper(layer_handles[i])] = lay_h
        put_stream_string(out, 0, "LAYER")
        put_stream_handle(out, 5, lay_h)
        put_stream_handle(out, 330, layer_tbl)
        put_stream_string(out, 100, "AcDbSymbolTableRecord")
        put_stream_string(out, 100, "AcDbLayerTableRecord")
        put_stream_string(out, 2, lay.name)
        put_stream_int(out, 70, 1 if lay.frozen else 0)
        put_stream_int(out, 62, -lay.color if lay.off else lay.color)
        put_stream_string(out, 6, drawing.line_types[lay.line_type.value].name)
    put_stream_string(out, 0, "ENDTAB")

    # 4. STYLE
    var style_tbl = alloc.alloc()
    _emit_table_head(out, "STYLE", style_tbl, len(drawing.styles))
    for i in range(len(drawing.styles)):  # pragma: no branch
        ref st = drawing.styles[i]
        var st_h = alloc.claim(
            _find_table_handle(real_st_h, real_st_n, st.name)
        )
        put_stream_string(out, 0, "STYLE")
        put_stream_handle(out, 5, st_h)
        put_stream_handle(out, 330, style_tbl)
        put_stream_string(out, 100, "AcDbSymbolTableRecord")
        put_stream_string(out, 100, "AcDbTextStyleTableRecord")
        put_stream_string(out, 2, st.name)
        put_stream_int(out, 70, 0)
        put_stream_real(out, 40, 0.0)
        put_stream_real(out, 41, st.width)
        put_stream_real(out, 50, st.oblique.to(DEGREE64))
        put_stream_int(out, 71, 0)
        put_stream_real(out, 42, 0.5)
        put_stream_string(out, 3, st.font if st.font != "" else "txt")
        put_stream_string(out, 4, "")
    put_stream_string(out, 0, "ENDTAB")

    # 5. VIEW — decode real named VIEW table records.
    var view_tbl = alloc.alloc()
    var view_handles = List[Int]()
    var view_tags = List[MlTags]()
    var view_real_tbl = 0
    for i in range(len(index.places)):
        var rec = open_object(
            index.data,
            index.places[i].offset,
            r2007=index.r2007,
            r2004=index.r2004,
            r14=index.r14,
        )
        if rec.type != DWG_TYPE_VIEW or rec.handle == 0:
            continue
        if view_real_tbl == 0:
            var probe = rec.copy()
            var owner_p = 0
            if object_prefix(index.data, probe, index.version_year, owner_p):
                view_real_tbl = owner_p
        var tags = MlTags()
        if view_real_tbl != 0 and decode_named_view(
            index.data, rec, index.version_year, 0, view_real_tbl, tags
        ):
            view_handles.append(alloc.claim(rec.handle))
            view_tags.append(tags^)
    _emit_table_head(out, "VIEW", view_tbl, len(view_handles))
    for i in range(len(view_handles)):
        put_stream_string(out, 0, "VIEW")
        put_stream_handle(out, 5, view_handles[i])
        put_stream_handle(out, 330, view_tbl)
        out += view_tags[i].to_dxf_without_owner()
    put_stream_string(out, 0, "ENDTAB")

    # 6. UCS
    _emit_table_head(out, "UCS", alloc.alloc(), 0)
    put_stream_string(out, 0, "ENDTAB")

    # 7. APPID
    var app_tbl = alloc.alloc()
    if len(real_app_n) == 0:
        _emit_table_head(out, "APPID", app_tbl, 1)
        put_stream_string(out, 0, "APPID")
        put_stream_handle(out, 5, alloc.alloc())
        put_stream_handle(out, 330, app_tbl)
        put_stream_string(out, 100, "AcDbSymbolTableRecord")
        put_stream_string(out, 100, "AcDbRegAppTableRecord")
        put_stream_string(out, 2, "ACAD")
        put_stream_int(out, 70, 0)
    else:
        _emit_table_head(out, "APPID", app_tbl, len(real_app_n))
        for i in range(len(real_app_n)):  # pragma: no branch
            put_stream_string(out, 0, "APPID")
            put_stream_handle(out, 5, alloc.claim(real_app_h[i]))
            put_stream_handle(out, 330, app_tbl)
            put_stream_string(out, 100, "AcDbSymbolTableRecord")
            put_stream_string(out, 100, "AcDbRegAppTableRecord")
            put_stream_string(out, 2, real_app_n[i])
            put_stream_int(out, 70, 0)
    put_stream_string(out, 0, "ENDTAB")

    # 8. DIMSTYLE
    var dim_tbl = alloc.alloc()
    if len(real_dim_n) == 0:
        _emit_table_head(out, "DIMSTYLE", dim_tbl, 1)
        put_stream_string(out, 100, "AcDbDimStyleTable")
        put_stream_int(out, 71, 1)
        put_stream_string(out, 0, "DIMSTYLE")
        put_stream_handle(out, 105, alloc.alloc())
        put_stream_handle(out, 330, dim_tbl)
        put_stream_string(out, 100, "AcDbSymbolTableRecord")
        put_stream_string(out, 100, "AcDbDimStyleTableRecord")
        put_stream_string(out, 2, "Standard")
        put_stream_int(out, 70, 0)
    else:
        _emit_table_head(out, "DIMSTYLE", dim_tbl, len(real_dim_n))
        put_stream_string(out, 100, "AcDbDimStyleTable")
        put_stream_int(out, 71, 1)
        for i in range(len(real_dim_n)):  # pragma: no branch
            put_stream_string(out, 0, "DIMSTYLE")
            put_stream_handle(out, 105, alloc.claim(real_dim_h[i]))
            put_stream_handle(out, 330, dim_tbl)
            put_stream_string(out, 100, "AcDbSymbolTableRecord")
            put_stream_string(out, 100, "AcDbDimStyleTableRecord")
            put_stream_string(out, 2, real_dim_n[i])
            put_stream_int(out, 70, 0)
            var key = real_dim_n[i].upper()
            if key in drawing.dimension_styles:
                ref settings = drawing.dimension_styles[key]
                put_stream_real(out, 40, settings.scale)
                if settings.arrow_size > 0.0:
                    put_stream_real(out, 41, settings.arrow_size)
                put_stream_real(out, 140, settings.height)
    put_stream_string(out, 0, "ENDTAB")

    # 9. BLOCK_RECORD — preserve real DWG handles and cover every LAYOUT block_handle.
    var blk_tbl = alloc.alloc()
    var blk_names = List[String]()
    var blk_handles = List[Int]()
    var blk_layouts = List[Int]()
    var emitted_blk_h = Dict[Int, Bool]()
    var blk_name_to_handle = Dict[String, Int]()
    var paper_suffix = 0
    for i in range(len(drawing.blocks)):
        var bname = drawing.blocks[i].name
        var lk = _lower_ascii(bname)
        # The symbol table can store a short name such as *T while the
        # block entity supplies *T9. Match its handle before its name.
        var real_h = drawing.blocks[i].source_handle
        if real_h <= 0:
            real_h = _find_table_handle(real_blk_h, real_blk_n, bname)
        if lk.startswith("*paper_space") and real_h == 0:
            # Skip synthetic paper-space block names that do not match a layout record.
            continue
        var bh = alloc.claim(real_h)
        if real_h > 0:
            block_map[real_h] = bh
        var lay_h = 0
        if bh in layout_blocks:
            lay_h = layout_blocks[bh]
        blk_names.append(bname)
        blk_handles.append(bh)
        blk_layouts.append(lay_h)
        emitted_blk_h[bh] = True
        blk_name_to_handle[lk] = bh
    var extra_blk_names = List[String]()
    var extra_blk_handles = List[Int]()
    for item in layout_blocks.items():
        var bh = item.key
        var lay_h = item.value
        if bh in emitted_blk_h:
            continue
        var bname = String()
        for j in range(len(real_blk_h)):
            if real_blk_h[j] == bh:
                bname = real_blk_n[j]
                break
        if bname == "" or _lower_ascii(bname) in blk_name_to_handle:
            bname = "*Paper_Space" + String(paper_suffix)
            while _lower_ascii(bname) in blk_name_to_handle:
                paper_suffix += 1
                bname = "*Paper_Space" + String(paper_suffix)
            paper_suffix += 1
        var claimed = alloc.claim(bh)
        blk_names.append(bname)
        blk_handles.append(claimed)
        blk_layouts.append(lay_h)
        emitted_blk_h[claimed] = True
        blk_name_to_handle[_lower_ascii(bname)] = claimed
        extra_blk_names.append(bname)
        extra_blk_handles.append(claimed)

    var model_handle = 0
    var paper_handle = 0
    if "*model_space" in blk_name_to_handle:
        model_handle = blk_name_to_handle["*model_space"]
    if "*paper_space" in blk_name_to_handle:
        paper_handle = blk_name_to_handle["*paper_space"]
    if model_handle == 0:
        model_handle = alloc.alloc()
        blk_names.append("*Model_Space")
        blk_handles.append(model_handle)
        blk_layouts.append(0)
        blk_name_to_handle["*model_space"] = model_handle
        extra_blk_names.append("*Model_Space")
        extra_blk_handles.append(model_handle)
    if paper_handle == 0:
        for item in layout_blocks.items():
            if item.key != model_handle:
                paper_handle = item.key
                break
    if paper_handle == 0:
        paper_handle = alloc.alloc()
        blk_names.append("*Paper_Space")
        blk_handles.append(paper_handle)
        blk_layouts.append(0)
        blk_name_to_handle["*paper_space"] = paper_handle
        extra_blk_names.append("*Paper_Space")
        extra_blk_handles.append(paper_handle)

    _emit_table_head(out, "BLOCK_RECORD", blk_tbl, len(blk_names))
    for i in range(len(blk_names)):  # pragma: no branch
        put_stream_string(out, 0, "BLOCK_RECORD")
        put_stream_handle(out, 5, blk_handles[i])
        put_stream_handle(out, 330, blk_tbl)
        put_stream_string(out, 100, "AcDbSymbolTableRecord")
        put_stream_string(out, 100, "AcDbBlockTableRecord")
        put_stream_string(out, 2, blk_names[i])
        if blk_layouts[i] != 0:
            put_stream_handle(out, 340, blk_layouts[i])
    put_stream_string(out, 0, "ENDTAB")
    put_stream_string(out, 0, "ENDSEC")

    if not blocks_pos:
        return
    var parsed = _parse_dxf_pairs(raw, blocks_pos.value(), raw.byte_length())
    ref codes = parsed[0]
    ref vals = parsed[1]
    var n = len(codes)
    var i = 0
    var cur_section = String()
    var cur_block_owner = model_handle
    while i < n:
        var rec_type = vals[i]
        var next_i = i + 1
        while next_i < n and codes[next_i] != 0:
            next_i += 1
        if rec_type == "SECTION":
            for k in range(i + 1, next_i):  # pragma: no branch
                if codes[k] == 2:  # pragma: no branch
                    cur_section = vals[k]
            put_stream_string(out, 0, "SECTION")
            put_stream_string(out, 2, cur_section)
        elif rec_type == "ENDSEC":
            if cur_section == "BLOCKS":
                # Emit empty BLOCK/ENDBLK pairs for any extra layout BLOCK_RECORDs.
                for e in range(len(extra_blk_names)):
                    var eowner = extra_blk_handles[e]
                    put_stream_string(out, 0, "BLOCK")
                    put_stream_handle(out, 5, alloc.alloc())
                    put_stream_handle(out, 330, eowner)
                    put_stream_string(out, 100, "AcDbEntity")
                    put_stream_string(out, 8, "0")
                    put_stream_string(out, 100, "AcDbBlockBegin")
                    put_stream_string(out, 2, extra_blk_names[e])
                    put_stream_int(out, 70, 0)
                    put_stream_string(out, 10, "0.0")
                    put_stream_string(out, 20, "0.0")
                    put_stream_string(out, 30, "0.0")
                    put_stream_string(out, 3, extra_blk_names[e])
                    put_stream_string(out, 1, "")
                    put_stream_string(out, 0, "ENDBLK")
                    put_stream_handle(out, 5, alloc.alloc())
                    put_stream_handle(out, 330, eowner)
                    put_stream_string(out, 100, "AcDbEntity")
                    put_stream_string(out, 8, "0")
                    put_stream_string(out, 100, "AcDbBlockEnd")
            put_stream_string(out, 0, "ENDSEC")
            cur_section = String()
        elif rec_type == "BLOCK":
            var bname = String()
            for k in range(i + 1, next_i):
                if codes[k] == 2:
                    bname = vals[k]
            var lk = _lower_ascii(bname)
            if lk in blk_name_to_handle:
                cur_block_owner = blk_name_to_handle[lk]
            else:
                cur_block_owner = model_handle
            _emit_normalized_entity(
                out,
                rec_type,
                codes,
                vals,
                i + 1,
                next_i,
                alloc.alloc(),
                cur_block_owner,
                layer_map,
            )
        elif rec_type == "ENDBLK":
            _emit_normalized_entity(
                out,
                rec_type,
                codes,
                vals,
                i + 1,
                next_i,
                alloc.alloc(),
                cur_block_owner,
                layer_map,
            )
            cur_block_owner = model_handle
        elif cur_section == "ENTITIES":
            var is_paper = False
            var pref_h = 0
            for k in range(i + 1, next_i):  # pragma: no branch
                if codes[k] == 67 and vals[k] == "1":
                    is_paper = True
                elif codes[k] == 5 and pref_h == 0:
                    pref_h = _parse_hex_handle(vals[k])
            _emit_normalized_entity(
                out,
                rec_type,
                codes,
                vals,
                i + 1,
                next_i,
                alloc.claim(pref_h),
                paper_handle if is_paper else model_handle,
                layer_map,
            )
        else:
            var pref_h = 0
            for k in range(i + 1, next_i):
                if codes[k] == 5 and pref_h == 0:
                    pref_h = _parse_hex_handle(vals[k])
            _emit_normalized_entity(
                out,
                rec_type,
                codes,
                vals,
                i + 1,
                next_i,
                alloc.claim(pref_h),
                cur_block_owner,
                layer_map,
            )
        i = next_i


def _has_ascii6(data: List[UInt8], off: Int, name: String) -> Bool:
    if off < 0 or off + 6 > len(data):
        return False
    var b = name.as_bytes()
    for i in range(6):
        if data[off + i] != b[i]:
            return False
    return True


def _acds_segment_offset(
    data: List[UInt8], seg_index: Int, seg_count: Int, id: Int, name: String
) raises -> Tuple[Int, Int]:
    if id <= 0 or id >= seg_count:
        return (-1, 0)
    var entry = seg_index + id * 12
    if entry + 12 > len(data):
        return (-1, 0)
    var at = dwg_u64(data, entry)
    var seg_len = dwg_u32(data, entry + 8)
    if at <= 0 or at > len(data) or seg_len < 48 or seg_len > len(data) - at:
        return (-1, 0)
    if data[at] != 0xAC or data[at + 1] != 0xD5:
        return (-1, 0)
    if not _has_ascii6(data, at + 2, name) or dwg_u32(data, at + 8) != id:
        return (-1, 0)
    return (at, seg_len)


def _is_sab_header(data: List[UInt8], off: Int, length: Int) -> Bool:
    if length < 31 or off < 0 or off + length > len(data):
        return False
    var acis = "ACIS BinaryFile".as_bytes()
    var ok_acis = True
    for i in range(len(acis)):  # pragma: no branch
        if data[off + i] != acis[i]:
            ok_acis = False
            break
    if ok_acis:
        return True
    var asm = "ASM BinaryFile".as_bytes()
    for i in range(len(asm)):  # pragma: no branch
        if data[off + i] != asm[i]:
            return False
    return True


def _is_png_slice(data: List[UInt8], off: Int, length: Int) -> Bool:
    if length < 45 or length > 16 * 1024 * 1024 or off + length > len(data):
        return False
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
    for i in range(len(head)):  # pragma: no branch
        if data[off + i] != head[i]:
            return False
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
    var base = off + length - 12
    for i in range(len(tail)):  # pragma: no branch
        if data[base + i] != tail[i]:
            return False
    return True


def write_dwg_acds_section(
    mut out: String, sections: DwgSections
) raises -> Int:
    """Emit an `ACDSDATA` section from `AcDb:AcDsPrototype_1b` data segments.

    Follows the `jard` container header, `segidx`, `datidx`, and `_data_`
    segment records, emitting PNG preview thumbnails under schema `0` and
    validated direct or `blob01`-paged SAB modeler streams under schema `1`.
    Returns the number of emitted `ACDSRECORD` entries.
    """
    var section = DataSection()
    var count = _collect_acds(section, sections, True)
    out += section.finish()
    return count


def _collect_acds(
    mut section: DataSection, sections: DwgSections, include_models: Bool
) raises -> Int:
    """Collect data properties. The drawing writer already links intact models.
    """
    var idx = sections.find("AcDb:AcDsPrototype_1b")
    if idx < 0:
        return 0
    ref data = sections.sections[idx].data
    if len(data) < 56:
        return 0
    if (
        data[0] != 106
        or data[1] != 97
        or data[2] != 114
        or data[3] != 100
        or dwg_u32(data, 12) != 2
    ):
        return 0
    var seg_index = dwg_u32(data, 24)
    var seg_count = dwg_u32(data, 32)
    if seg_count < 1 or seg_count > 100000 or seg_index > len(data) - 48:
        return 0
    if (
        data[seg_index] != 0xAC
        or data[seg_index + 1] != 0xD5
        or not _has_ascii6(data, seg_index + 2, "segidx")
    ):
        return 0
    seg_index += 48
    if seg_count > (len(data) - seg_index) // 12:
        return 0
    var datidx = _acds_segment_offset(
        data, seg_index, seg_count, dwg_u32(data, 40), "datidx"
    )
    if datidx[0] < 0 or datidx[1] < 56:
        return 0
    var entries = dwg_u32(data, datidx[0] + 48)
    if entries > (datidx[1] - 56) // 12:
        return 0

    var emitted = 0
    for i in range(entries):
        var entry = datidx[0] + 56 + i * 12
        var data_seg_id = dwg_u32(data, entry)
        var at = dwg_u32(data, entry + 4)
        var seg = _acds_segment_offset(
            data, seg_index, seg_count, data_seg_id, "_data_"
        )
        var seg_off = seg[0]
        var seg_size = seg[1]
        if seg_off < 0 or seg_size < 68 or at > seg_size - 68:
            continue
        var header = seg_off + 48 + at
        if dwg_u32(data, header) != 20 or dwg_u32(data, header + 4) != 1:
            continue
        var handle = dwg_u64(data, header + 8)
        var start = dwg_u32(data, seg_off + 36) * 16 + dwg_u32(
            data, header + 16
        )
        if start > seg_size - 4:
            continue
        var rec_off = seg_off + start
        var avail = seg_size - start - 4
        var length = dwg_u32(data, rec_off)
        var payload_off = rec_off + 4
        if length == 0xBB106BB1:
            if not include_models:
                continue
            var blob = read_acds_blob(
                data, seg_index, seg_count, payload_off, avail
            )
            if len(blob) > 0 and _is_sab_header(blob, 0, len(blob)):
                section.append(_hex_upper(handle), True, blob, 0, len(blob))
                emitted += 1
        elif length > 0 and length <= avail:
            if include_models and _is_sab_header(data, payload_off, length):
                section.append(
                    _hex_upper(handle), True, data, payload_off, length
                )
                emitted += 1
            elif _is_png_slice(data, payload_off, length):
                section.append(
                    _hex_upper(handle), False, data, payload_off, length
                )
                emitted += 1
    return emitted


def _parse_hex_handle(s: String) -> Int:
    var b = s.as_bytes()
    var out = 0
    for i in range(len(b)):
        var ch = Int(b[i])
        var digit: Int
        if ch >= 48 and ch <= 57:
            digit = ch - 48
        elif ch >= 65 and ch <= 70:
            digit = ch - 55
        elif ch >= 97 and ch <= 102:
            digit = ch - 87
        elif ch == 32 or ch == 9 or ch == 13:
            continue
        else:
            return 0
        out = (out << 4) | digit
    return out


def _collect_emitted_handles(dxf: String, mut known: Dict[Int, Bool]):
    var lines = dxf.split("\n")
    var i = 0
    while i + 1 < len(lines):
        var c = String(lines[i].strip())
        var v = String(lines[i + 1].strip())
        i += 2
        if c == "5" or c == "105":
            var h = _parse_hex_handle(v)
            if h > 0:
                known[h] = True


def _hex_upper(value: Int) -> String:
    var v = value
    if v <= 0:
        return "0"
    var digits = "0123456789ABCDEF"
    var rev = List[UInt8]()
    var db = digits.as_bytes()
    while v > 0:
        rev.append(db[v & 15])
        v = v >> 4
    var buf = List[UInt8](capacity=len(rev))
    for i in range(len(rev) - 1, -1, -1):  # pragma: no branch
        buf.append(rev[i])
    return String(unsafe_from_utf8=buf)


def _close_object_owners(
    index: DwgObjectIndex,
    root_handle: Int,
    body_dxf: String,
    mut objects_dxf: String,
    mut alloc: HandleAllocator,
):
    """Emit owning `DICTIONARY` wrappers for any `OBJECTS` entry whose `330` owner is absent, link them from their parent dictionaries, and drop dangling dictionary entries.
    """
    if root_handle == 0:
        return
    var known = Dict[Int, Bool]()
    _collect_emitted_handles(body_dxf, known)
    _collect_emitted_handles(objects_dxf, known)

    # First, redirect any non-root object whose owner handle is 0 into a dedicated wrapper dictionary.
    var zero_owner_dict = 0
    var lines0 = objects_dxf.split("\n")
    var has_zero_owner = False
    var cur_h0 = 0
    var got_ow0 = False
    var i0 = 0
    while i0 + 1 < len(lines0):
        var c = String(lines0[i0].strip())
        var v = String(lines0[i0 + 1].strip())
        i0 += 2
        if c == "0":
            cur_h0 = 0
            got_ow0 = False
        elif c == "5" and cur_h0 == 0:
            cur_h0 = _parse_hex_handle(v)
        elif c == "330" and cur_h0 != 0 and not got_ow0:
            got_ow0 = True
            var ow = _parse_hex_handle(v)
            if ow == 0 and cur_h0 != root_handle:
                has_zero_owner = True
                break
    if has_zero_owner:
        zero_owner_dict = alloc.alloc()
        var rewritten = String()
        var zero_children = List[Int]()
        var zero_keys = List[String]()
        var cur_t = String()
        var cur_h = 0
        var got_ow = False
        var idx = 0
        while idx + 1 < len(lines0):
            var c = String(lines0[idx].strip())
            var v = String(lines0[idx + 1].strip())
            idx += 2
            if c == "0":
                cur_t = v
                cur_h = 0
                got_ow = False
            elif c == "5" and cur_h == 0:
                cur_h = _parse_hex_handle(v)
            elif c == "330" and cur_h != 0 and not got_ow:
                got_ow = True
                var ow = _parse_hex_handle(v)
                if ow == 0 and cur_h != root_handle:
                    rewritten += "330\n" + _hex_upper(zero_owner_dict) + "\n"
                    zero_children.append(cur_h)
                    zero_keys.append(cur_t)
                    continue
            rewritten += c + "\n" + v + "\n"
        objects_dxf = rewritten
        var zdict = String()
        put_stream_string(zdict, 0, "DICTIONARY")
        put_stream_handle(zdict, 5, zero_owner_dict)
        put_stream_handle(zdict, 330, root_handle)
        put_stream_string(zdict, 100, "AcDbDictionary")
        put_stream_int(zdict, 281, 1)
        for zi in range(len(zero_children)):  # pragma: no branch
            var zkey = zero_keys[zi] + "_" + _hex_upper(zero_children[zi])
            put_stream_string(zdict, 3, zkey)
            put_stream_handle(zdict, 350, zero_children[zi])
        known[zero_owner_dict] = True
        objects_dxf += zdict

    var dict_handles = Dict[Int, Bool]()
    var extra_parent = List[Int]()
    var extra_key = List[String]()
    var extra_target = List[Int]()

    if zero_owner_dict != 0:
        extra_parent.append(root_handle)
        extra_key.append("ACAD_EXT_ROOT_" + _hex_upper(zero_owner_dict))
        extra_target.append(zero_owner_dict)

    for _pass in range(16):
        var lines = objects_dxf.split("\n")
        var missing_owners = List[Int]()
        var missing_seen = Dict[Int, Bool]()
        var child_map_h = List[Int]()
        var child_map_owner = List[Int]()
        var child_map_key = List[String]()
        var cur_type = String()
        var cur_handle = 0
        var got_owner = False
        var i = 0
        while i + 1 < len(lines):
            var c = String(lines[i].strip())
            var v = String(lines[i + 1].strip())
            i += 2
            if c == "0":
                cur_type = v
                cur_handle = 0
                got_owner = False
            elif c == "5" and cur_handle == 0:
                cur_handle = _parse_hex_handle(v)
                if cur_type == "DICTIONARY" and cur_handle > 0:
                    dict_handles[cur_handle] = True
            elif c == "330" and cur_handle != 0 and not got_owner:
                got_owner = True
                var ow = _parse_hex_handle(v)
                if ow > 0 and ow not in known:
                    if ow not in missing_seen:
                        missing_seen[ow] = True
                        missing_owners.append(ow)
                    child_map_h.append(cur_handle)
                    child_map_owner.append(ow)
                    child_map_key.append(cur_type)
        if len(missing_owners) == 0:
            break
        var added = String()
        for mi in range(len(missing_owners)):  # pragma: no branch
            var ow = missing_owners[mi]
            var parent_h = root_handle
            var real_rec = index.find_record(ow, DWG_TYPE_DICTIONARY)
            if real_rec:
                var rec = real_rec.value().copy()
                var rp = 0
                if (
                    object_prefix(index.data, rec, index.version_year, rp)
                    and rp > 0
                    and rp != ow
                ):
                    if rp in known:
                        parent_h = rp
            put_stream_string(added, 0, "DICTIONARY")
            put_stream_handle(added, 5, ow)
            put_stream_handle(added, 330, parent_h)
            put_stream_string(added, 100, "AcDbDictionary")
            put_stream_int(added, 281, 1)
            var seen_keys = Dict[String, Bool]()
            for ci in range(len(child_map_owner)):  # pragma: no branch
                if child_map_owner[ci] == ow:
                    var key = child_map_key[ci]
                    if key == "SORTENTSTABLE":
                        key = "ACAD_SORTENTS"
                    elif key == "ACAD_EVALUATION_GRAPH":
                        key = "ACAD_ENHANCEDBLOCK"
                    if key in seen_keys:
                        key = key + "_" + _hex_upper(child_map_h[ci])
                    seen_keys[key] = True
                    put_stream_string(added, 3, key)
                    put_stream_handle(added, 350, child_map_h[ci])
            known[ow] = True
            dict_handles[ow] = True
            alloc.mark_used(ow)
            if parent_h in dict_handles or parent_h == root_handle:
                extra_parent.append(parent_h)
                extra_key.append("ACAD_EXT_" + _hex_upper(ow))
                extra_target.append(ow)
        objects_dxf += added

    # Rebuild objects_dxf: drop dangling dictionary entries (key=="" or target not in known),
    # and append synthesized wrapper dictionary links into their parent dictionaries.
    var final_lines = objects_dxf.split("\n")
    var cleaned = String()
    var cur_handle = 0
    var in_dict = False
    var pending_key = String()
    var has_pending_key = False
    var emitted_extra = Dict[Int, Bool]()
    var k = 0
    while k + 1 < len(final_lines):
        var c = String(final_lines[k].strip())
        var v = String(final_lines[k + 1].strip())
        k += 2
        if c == "0":
            if has_pending_key:
                has_pending_key = False
            if in_dict and cur_handle != 0 and cur_handle not in emitted_extra:
                emitted_extra[cur_handle] = True
                for ei in range(len(extra_parent)):
                    if extra_parent[ei] == cur_handle:
                        put_stream_string(cleaned, 3, extra_key[ei])
                        put_stream_handle(cleaned, 350, extra_target[ei])
            cur_handle = 0
            in_dict = v == "DICTIONARY"
        elif c == "5" and cur_handle == 0:
            cur_handle = _parse_hex_handle(v)
        elif in_dict and c == "3":
            pending_key = v
            has_pending_key = True
            continue
        elif in_dict and (c == "350" or c == "360") and has_pending_key:
            has_pending_key = False
            var th = _parse_hex_handle(v)
            if pending_key != "" and th > 0 and th in known:
                put_stream_string(cleaned, 3, pending_key)
                put_stream_handle(cleaned, 350, th)
            continue
        cleaned += c + "\n" + v + "\n"
    if in_dict and cur_handle != 0 and cur_handle not in emitted_extra:
        for ei in range(len(extra_parent)):
            if extra_parent[ei] == cur_handle:
                put_stream_string(cleaned, 3, extra_key[ei])
                put_stream_handle(cleaned, 350, extra_target[ei])
    objects_dxf = cleaned


def _attach_group_reactors(mut body_dxf: String, objects_dxf: String) raises:
    """Attach `{ACAD_REACTORS` persistent reactor back-links from `GROUP` `340` members.
    """
    var member_to_group = Dict[Int, List[Int]]()
    var olines = objects_dxf.split("\n")
    var cur_type = String()
    var cur_group = 0
    var oi = 0
    while oi + 1 < len(olines):
        var c = String(olines[oi].strip())
        var v = String(olines[oi + 1].strip())
        oi += 2
        if c == "0":
            cur_type = v
            cur_group = 0
        elif cur_type == "GROUP" and c == "5" and cur_group == 0:
            cur_group = _parse_hex_handle(v)
        elif cur_type == "GROUP" and c == "340" and cur_group > 0:
            var mh = _parse_hex_handle(v)
            if mh > 0:
                if mh in member_to_group:
                    member_to_group[mh].append(cur_group)
                else:
                    var lst = List[Int]()
                    lst.append(cur_group)
                    member_to_group[mh] = lst^
    if len(member_to_group) == 0:
        return
    var blines = body_dxf.split("\n")
    var out = String()
    var cur_ent = 0
    var injected = False
    var bi = 0
    while bi + 1 < len(blines):
        var c = String(blines[bi].strip())
        var v = String(blines[bi + 1].strip())
        bi += 2
        if c == "0":
            cur_ent = 0
            injected = False
        elif c == "5" and cur_ent == 0:
            cur_ent = _parse_hex_handle(v)
        out += c + "\n" + v + "\n"
        if (
            not injected
            and c == "5"
            and cur_ent > 0
            and cur_ent in member_to_group
        ):
            injected = True
            put_stream_string(out, 102, "{ACAD_REACTORS")
            ref groups = member_to_group[cur_ent]
            for gi in range(len(groups)):  # pragma: no branch
                put_stream_handle(out, 330, groups[gi])
            put_stream_string(out, 102, "}")
    body_dxf = out


def _filter_hatch_boundary_refs(
    hatch_body: String, known: Dict[Int, Bool]
) raises -> String:
    """Keep only `330` associative source handles present in `known`, updating `97` counts.
    """
    var lines = hatch_body.split("\n")
    var out = String()
    var i = 0
    while i + 1 < len(lines):
        var c = String(lines[i].strip())
        var v = String(lines[i + 1].strip())
        i += 2
        if c == "97":
            var raw_n: Int
            try:
                raw_n = Int(v)
            except:
                raw_n = 0
            var kept = List[Int]()
            for _ in range(raw_n):
                if i + 1 < len(lines) and String(lines[i].strip()) == "330":
                    var th = _parse_hex_handle(String(lines[i + 1].strip()))
                    i += 2
                    if th > 0 and th in known:
                        kept.append(th)
                else:
                    break
            put_stream_int(out, 97, len(kept))
            for ki in range(len(kept)):
                put_stream_handle(out, 330, kept[ki])
            continue
        out += c + "\n" + v + "\n"
    return out^


def _replace_decoded_hatches(
    mut body_dxf: String,
    objects_dxf: String,
    decoded_hatches: Dict[Int, String],
) raises:
    """Substitute decoded associative `HATCH` payloads for flattened records in `body_dxf`.
    """
    if len(decoded_hatches) == 0:
        return
    var known = Dict[Int, Bool]()
    _collect_emitted_handles(body_dxf, known)
    _collect_emitted_handles(objects_dxf, known)

    var lines = body_dxf.split("\n")
    var out = String()
    var i = 0
    while i + 1 < len(lines):
        var c = String(lines[i].strip())
        var v = String(lines[i + 1].strip())
        if c == "0" and v == "HATCH":
            var end_i = i + 2
            while (
                end_i + 1 < len(lines) and String(lines[end_i].strip()) != "0"
            ):
                end_i += 2
            var hh = 0
            for k in range(i + 2, end_i, 2):
                if String(lines[k].strip()) == "5":
                    hh = _parse_hex_handle(String(lines[k + 1].strip()))
                    break
            if hh > 0 and hh in decoded_hatches:
                var k = i
                var past_hatch_mark = False
                while k < end_i:
                    var lc = String(lines[k].strip())
                    var lv = String(lines[k + 1].strip())
                    k += 2
                    out += lc + "\n" + lv + "\n"
                    if lc == "100" and lv == "AcDbHatch":
                        past_hatch_mark = True
                        break
                if not past_hatch_mark:
                    put_stream_string(out, 100, "AcDbHatch")
                out += _filter_hatch_boundary_refs(decoded_hatches[hh], known)
                i = end_i
                continue
            for k in range(i, end_i, 2):  # pragma: no branch
                out += (
                    String(lines[k].strip())
                    + "\n"
                    + String(lines[k + 1].strip())
                    + "\n"
                )
            i = end_i
            continue
        out += c + "\n" + v + "\n"
        i += 2
    body_dxf = out


def _replace_decoded_tables(
    mut body_dxf: String,
    decoded_tables: Dict[Int, String],
    block_map: Dict[Int, Int],
) raises:
    """Upgrade `INSERT` records matching decoded `ACAD_TABLE` handles to full `ACAD_TABLE` entities.
    """
    if len(decoded_tables) == 0:
        return
    var lines = body_dxf.split("\n")
    var out = String()
    var i = 0
    while i + 1 < len(lines):
        var c = String(lines[i].strip())
        var v = String(lines[i + 1].strip())
        if c == "0" and v == "INSERT":
            var end_i = i + 2
            while (
                end_i + 1 < len(lines) and String(lines[end_i].strip()) != "0"
            ):
                end_i += 2
            var th = 0
            for k in range(i + 2, end_i, 2):
                if String(lines[k].strip()) == "5":
                    th = _parse_hex_handle(String(lines[k + 1].strip()))
                    break
            if th > 0 and th in decoded_tables:
                put_stream_string(out, 0, "ACAD_TABLE")
                for k in range(i + 2, end_i, 2):  # pragma: no branch
                    out += (
                        String(lines[k].strip())
                        + "\n"
                        + String(lines[k + 1].strip())
                        + "\n"
                    )
                var fields = dxf_tags(decoded_tables[th])
                for field in fields:
                    if field.code == 343 or field.code == 340:
                        var old = _parse_hex_handle(String(field.value.strip()))
                        put_stream_handle(
                            out, field.code, block_map.get(old, old)
                        )
                    else:
                        put_tag(out, field.code, field.value)
                i = end_i
                continue
            for k in range(i, end_i, 2):  # pragma: no branch
                out += (
                    String(lines[k].strip())
                    + "\n"
                    + String(lines[k + 1].strip())
                    + "\n"
                )
            i = end_i
            continue
        out += c + "\n" + v + "\n"
        i += 2
    body_dxf = out


def _append_decoded_mleaders(
    mut body_dxf: String,
    decoded_mleaders: List[DecodedMLeader],
    mut alloc: HandleAllocator,
):
    """Insert decoded `MULTILEADER` entities into the `ENTITIES` section."""
    if len(decoded_mleaders) == 0:
        return
    var lines = body_dxf.split("\n")
    var model_h = 0
    var paper_h = 0
    var cur_br = 0
    var in_br = False
    var i = 0
    while i + 1 < len(lines):
        var c = String(lines[i].strip())
        var v = String(lines[i + 1].strip())
        i += 2
        if c == "0":
            in_br = v == "BLOCK_RECORD"
            cur_br = 0
        elif in_br and c == "5" and cur_br == 0:
            cur_br = _parse_hex_handle(v)
        elif in_br and c == "2" and cur_br > 0:
            var lv = _lower_ascii(v)
            if lv == "*model_space" and model_h == 0:
                model_h = cur_br
            elif lv == "*paper_space" and paper_h == 0:
                paper_h = cur_br
    var known = Dict[Int, Bool]()
    _collect_emitted_handles(body_dxf, known)

    var extra = String()
    for mi in range(len(decoded_mleaders)):  # pragma: no branch
        ref ml = decoded_mleaders[mi]
        if ml.mode == 0 and (ml.owner == 0 or ml.owner not in known):
            continue
        var owner_h = model_h
        var is_paper = False
        if ml.mode == 1:
            owner_h = paper_h if paper_h != 0 else model_h
            is_paper = True
        elif ml.mode == 0:
            owner_h = ml.owner
        var ml_h = alloc.claim(ml.handle)
        put_stream_string(extra, 0, "MULTILEADER")
        put_stream_handle(extra, 5, ml_h)
        put_stream_handle(extra, 330, owner_h)
        put_stream_string(extra, 100, "AcDbEntity")
        put_stream_string(
            extra, 8, ml.layer_name if ml.layer_name != "" else "0"
        )
        if is_paper:
            put_stream_int(extra, 67, 1)
        put_stream_string(extra, 100, "AcDbMLeader")
        extra += ml.body_dxf

    if extra == "":
        return
    var marker = "0\nENDSEC\n"
    var pos = body_dxf.rfind(marker)
    if pos:
        var p = pos.value()
        body_dxf = String(body_dxf[byte=:p]) + extra + String(body_dxf[byte=p:])


def export_dwg_extended_dxf(data: List[UInt8]) raises -> String:
    """Emit complete ASCII DXF (`HEADER`, `CLASSES`, `TABLES`, `BLOCKS`, `ENTITIES`, `OBJECTS`, and optional `ACDSDATA`).
    """
    var sections = parse_dwg_sections(data)
    var meta = decode_dwg_header_from_sections(sections)
    var root = read_dwg_root_dictionary_from_sections(sections)
    var classes = dwg_classes(sections)
    var class_entries = dwg_class_entries(sections)
    var index = DwgObjectIndex(sections)
    var drawing = dwg_drawing(sections, skip_mleaders=True)
    _populate_extents_from_drawing(meta, drawing)
    var summary = DwgExtendedSummary()

    var alloc = HandleAllocator()
    alloc.reserve_existing(index)
    var references = ReferenceObjects(alloc.max_handle)
    var raw = write_dxf_sections(drawing, references, include_layouts=False)
    var reference_objects = references.objects(root.handle)
    alloc.max_handle = references.last
    var multiline_fields = Dict[Int, String]()
    for i in range(len(drawing.catalog.styles)):
        ref style = drawing.catalog.styles[i]
        if style.record == "MLINESTYLE":  # pragma: no branch
            var body = mapped_fields(style.fields, references.links)
            if body:  # pragma: no branch
                multiline_fields[_parse_hex_handle(style.handle)] = body.take()

    var objects_dxf = String()
    var layout_blocks = Dict[Int, Int]()
    var decoded_hatches = Dict[Int, String]()
    var decoded_tables = Dict[Int, String]()
    var decoded_mleaders = List[DecodedMLeader]()
    if root.handle != 0:
        _collect_extended_objects(
            index,
            classes,
            root,
            summary,
            objects_dxf,
            layout_blocks,
            decoded_hatches,
            decoded_tables,
            decoded_mleaders,
            references.entries(),
            multiline_fields,
        )
    objects_dxf += reference_objects
    _collect_emitted_handles(objects_dxf, alloc.emitted)

    var body_dxf = String()
    var block_map = Dict[Int, Int]()
    _append_dxf_body_from_drawing(
        body_dxf,
        drawing,
        raw,
        references.layer_handles,
        index,
        alloc,
        layout_blocks,
        block_map,
    )
    _replace_decoded_hatches(body_dxf, objects_dxf, decoded_hatches)
    _replace_decoded_tables(body_dxf, decoded_tables, block_map)
    _append_decoded_mleaders(body_dxf, decoded_mleaders, alloc)
    _close_object_owners(index, root.handle, body_dxf, objects_dxf, alloc)
    _attach_group_reactors(body_dxf, objects_dxf)

    _ = _collect_acds(references.data_section, sections, False)
    var acds_dxf = references.data_section.finish()

    var seed = alloc.next_seed()
    if seed > meta.handseed:
        meta.handseed = seed

    var out = String()
    write_dxf_header_section(out, meta)
    write_dwg_classes_section(out, class_entries)
    out += body_dxf
    put_stream_string(out, 0, "SECTION")
    put_stream_string(out, 2, "OBJECTS")
    out += objects_dxf
    put_stream_string(out, 0, "ENDSEC")
    out += acds_dxf
    put_stream_string(out, 0, "EOF")
    return out^


def inspect_dwg_file(path: String) raises -> DwgExtendedSummary:
    """Read a DWG file from disk and return its aggregated metadata summary."""
    var data = Path(path).read_bytes()
    return inspect_dwg_bytes(data)
