# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Bounded `AcDbMlineStyle`, `LTYPE` control index, and `AcDbMline` decoders.

Preserves multiline element offsets, colors, linetype handles/indices,
start/end miter angles, reversed DWG style flags, and per-vertex
segment/area fill break parameters.
"""

from extensions.drafting.dwg_objects import (
    ObjectRecord,
    take,
    take_bd,
    take_handle,
    take_long,
    take_short,
    take_text,
)
from extensions.drafting.dwg_stream import (
    ML_POINT,
    ML_REAL,
    ML_SHORT,
    MlDecoder,
    MlTags,
    object_prefix,
    record_strings,
    take_coord,
)
from extensions.sdf.vector import V3, v3
from std.math import pi


struct MlineElement(Copyable, Movable):
    """One parallel line definition inside an `MLINESTYLE`."""

    var offset: Float64
    var linetype: Int
    var ltype_index: Int
    var aci: Int

    def __init__(
        out self,
        offset: Float64,
        aci: Int,
        linetype: Int = 0,
        ltype_index: Int = -1,
    ):
        self.offset = offset
        self.aci = aci
        self.linetype = linetype
        self.ltype_index = ltype_index


struct MlineStyle(Copyable, Movable):
    """Decoded `AcDbMlineStyle` record."""

    var handle: Int
    var owner: Int
    var name: String
    var description: String
    var flags: Int
    var fill_color: Int
    var start_angle: Float64
    var end_angle: Float64
    var elements: List[MlineElement]

    def __init__(out self):
        self.handle = 0
        self.owner = 0
        self.name = ""
        self.description = ""
        self.flags = 0
        self.fill_color = 256
        self.start_angle = 0.0
        self.end_angle = 0.0
        self.elements = List[MlineElement]()


struct MlinePayload(Copyable, Movable):
    """Decoded `AcDbMline` entity parameters and vertex break tags."""

    var style: Int
    var scale: Float64
    var justification: Int
    var start_point: V3
    var normal: V3
    var flags: Int
    var line_count: Int
    var vertex_count: Int
    var tags: MlTags
    var vertices: List[V3]
    var miters: List[V3]
    var offsets: List[Float64]

    def __init__(out self):
        self.style = 0
        self.scale = 1.0
        self.justification = 0
        self.start_point = v3(0.0, 0.0, 0.0)
        self.normal = v3(0.0, 0.0, 1.0)
        self.flags = 0
        self.line_count = 0
        self.vertex_count = 0
        self.tags = MlTags()
        self.vertices = List[V3]()
        self.miters = List[V3]()
        self.offsets = List[Float64]()

    def fields(self, name: String) -> MlTags:
        """Return the native DXF subclass with the complete parameter lists."""
        var out = MlTags()
        out.add_mark(100, "AcDbMline")
        out.add_text(2, name)
        out.add_ref(340, self.style)
        out.add_real(40, self.scale)
        out.add_short(70, self.justification)
        out.add_short(71, self.flags)
        out.add_short(72, self.vertex_count)
        out.add_short(73, self.line_count)
        out.add_point(10, self.start_point)
        out.add_point(210, self.normal)
        out.extend_from(self.tags)
        return out^


def mline_style_fields(
    style: MlineStyle,
    names: Dict[Int, String],
    order: List[Int],
) -> MlTags:
    """Return a multiline style with named line types and angles in degrees.

    Args:
        style: The decoded DWG style.
        names: Line type names by handle.
        order: Line type handles in control table order for older files.

    Returns:
        The DXF subclass fields of the style.
    """
    var out = MlTags()
    out.add_mark(100, "AcDbMlineStyle")
    out.add_text(2, style.name)
    out.add_short(70, style.flags)
    out.add_text(3, style.description)
    out.add_short(62, style.fill_color)
    out.add_real(51, style.start_angle * (180.0 / pi))
    out.add_real(52, style.end_angle * (180.0 / pi))
    out.add_short(71, len(style.elements))
    for i in range(len(style.elements)):
        ref element = style.elements[i]
        var handle = element.linetype
        if element.ltype_index >= 0 and element.ltype_index < len(order):
            handle = order[element.ltype_index]
        var line = names.get(handle, "BYLAYER")
        if handle == 0 and element.ltype_index == -2:
            line = "BYBLOCK"
        out.add_real(49, element.offset)
        out.add_short(62, element.aci)
        out.add_text(6, line)
    return out^


def _mline_color(data: List[UInt8], mut d: MlDecoder) -> Int:
    var rgb = 0
    var aci = d.read_color(data, rgb)
    var high = (UInt64(rgb) >> 24) & 0xFF
    if high == 0xC0:
        return 256
    if high == 0xC1:
        return 0
    return aci


def decode_ltype_control(
    data: List[UInt8], mut r: ObjectRecord, version: Int
) -> List[Int]:
    """Decode the `LTYPE` table control handle array (for pre-2018 mline indices).
    """
    var owner = 0
    if not object_prefix(data, r, version, owner) or owner != 0:
        return List[Int]()
    var saved = r.body
    var count = take_short(data, r.body)
    if r.body.failed or r.body.end - r.body.pos > 1:
        r.body = saved
        count = take_long(data, r.body)
    if (
        count == 0
        or r.body.end - r.body.pos > 1
        or count + 2 > (r.refs.end - r.refs.pos) // 8
    ):
        return List[Int]()
    var entries = List[Int](capacity=count)
    for _ in range(count):  # pragma: no branch
        entries.append(take_handle(data, r.refs, r.handle))
    _ = take_handle(data, r.refs, r.handle)  # ByBlock
    _ = take_handle(data, r.refs, r.handle)  # ByLayer
    if r.refs.failed:
        return List[Int]()
    return entries^


def decode_mline_style(
    data: List[UInt8], mut r: ObjectRecord, version: Int
) -> Optional[MlineStyle]:
    """Decode an `AcDbMlineStyle` record."""
    var strings = record_strings(data, r.body)
    if strings.failed:
        return None
    var owner = 0
    if not object_prefix(data, r, version, owner):
        return None
    r.body.end = strings.pos
    var d = MlDecoder(r, strings, version)
    var style = MlineStyle()
    style.handle = r.handle
    style.owner = owner
    style.name = take_text(data, d.strings)
    style.description = take_text(data, d.strings)
    var flags = take_short(data, d.body)
    var fill = _mline_color(data, d)
    var start = take_bd(data, d.body)
    var end = take_bd(data, d.body)
    var count = take(data, d.body, 8)
    if (
        style.name.byte_length() == 0
        or d.body.failed
        or d.strings.failed
        or count == 0
        or count > (d.body.end - d.body.pos) // 14
    ):
        return None
    # Fill/Miters and inner/outer arc flag pairs are reversed in DWG.
    style.flags = (
        (flags & ~0x663) | ((flags & 0x221) << 1) | ((flags & 0x442) >> 1)
    )
    style.fill_color = fill
    style.start_angle = start
    style.end_angle = end
    for _ in range(count):  # pragma: no branch
        var offset = take_bd(data, d.body)
        var aci = _mline_color(data, d)
        var ltype_handle = 0
        var ltype_index = -1
        if version >= 2018:
            ltype_handle = take_handle(data, d.refs, d.handle)
        else:
            var raw_idx = take_short(data, d.body)
            ltype_index = raw_idx if raw_idx < 0x8000 else raw_idx - 0x10000
        style.elements.append(
            MlineElement(offset, aci, ltype_handle, ltype_index)
        )
    if d.body.failed or d.body.pos != d.body.end or d.refs.failed:
        return None
    return style^


def decode_mline_payload(
    data: List[UInt8],
    mut r: ObjectRecord,
    version: Int,
    require_style: Bool = True,
) -> Optional[MlinePayload]:
    """Decode the bounded body of an `AcDbMline` entity."""
    var strings = record_strings(data, r.body)
    var d = MlDecoder(r, strings, version)
    var out = MlinePayload()
    out.style = take_handle(data, d.refs, d.handle)
    out.scale = take_bd(data, d.body)
    out.justification = take(data, d.body, 8)
    out.start_point = take_coord(data, d.body)
    out.normal = take_coord(data, d.body)
    out.flags = take_short(data, d.body)
    out.line_count = take(data, d.body, 8)
    out.vertex_count = take_short(data, d.body)
    var min_bits = 18 + 4 * out.line_count
    if (
        d.body.failed
        or (require_style and (d.refs.failed or out.style == 0))
        or out.justification > 2
        or out.vertex_count > (d.body.end - d.body.pos) // min_bits
    ):
        return None
    for _ in range(out.vertex_count):
        if d.body.failed:
            return None
        var vertex = take_coord(data, d.body)
        out.vertices.append(vertex)
        out.tags.add_point(11, vertex)
        _ = d.read_field(data, out.tags, 12, ML_POINT)
        var miter = take_coord(data, d.body)
        out.miters.append(miter)
        out.tags.add_point(13, miter)
        for _ in range(out.line_count):
            if d.body.failed:
                return None
            var n_seg = d.read_field(data, out.tags, 74, ML_SHORT)
            if d.body.failed or n_seg > (d.body.end - d.body.pos) // 2:
                return None
            var reach = 0.0
            for i in range(n_seg):
                var value = take_bd(data, d.body)
                out.tags.add_real(41, value)
                if i == 0:
                    reach = value
            out.offsets.append(reach)
            var n_area = d.read_field(data, out.tags, 75, ML_SHORT)
            if d.body.failed or n_area > (d.body.end - d.body.pos) // 2:
                return None
            for _ in range(n_area):
                _ = d.read_field(data, out.tags, 42, ML_REAL)
    if d.body.failed or d.body.end - d.body.pos > 1:
        return None
    return out^
