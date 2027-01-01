# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""`AcDbTable` and `AcDbTableStyle` cell, border, and grid decoders.

Reads inline table geometry, row heights, column widths, typed cell values,
and border/rule overrides from DWG object, string, and handle streams.
"""

from extensions.drafting.dwg_objects import (
    ObjectRecord,
    take,
    take_bd,
    take_dd,
    take_double,
    take_handle,
    take_long,
    take_short,
)
from extensions.drafting.dwg_stream import (
    ML_BIT,
    ML_LONG,
    ML_REAL,
    ML_REF,
    ML_SHORT,
    ML_TEXT,
    MlDecoder,
    MlTags,
    object_prefix,
    record_strings,
    take_coord,
)
from extensions.sdf.vector import V3, v3

# Table cell types.
comptime TABLE_CELL_TEXT = 1
comptime TABLE_CELL_BLOCK = 2

# Cell override bit flags.
comptime CELL_HAS_ALIGNMENT = 1
comptime CELL_HAS_BG_FILL = 2
comptime CELL_HAS_BG_COLOR = 4
comptime CELL_HAS_CONTENT_COLOR = 8
comptime CELL_HAS_TEXT_STYLE = 16
comptime CELL_HAS_TEXT_HEIGHT = 32


struct TablePayload(Copyable, Movable):
    """Decoded `AcDbTable` entity metadata and staged cell/rule tags."""

    var block: Int
    var style: Int
    var insertion: V3
    var scale: V3
    var rotation: Float64
    var normal: V3
    var horizontal: V3
    var flags: Int
    var rows: Int
    var cols: Int
    var rules: MlTags
    var sizes: MlTags
    var cells: MlTags
    var linked: MlTags
    var roundtrip: MlTags
    var content: MlTags
    var geometry: MlTags

    def __init__(out self):
        self.block = 0
        self.style = 0
        self.insertion = v3(0.0, 0.0, 0.0)
        self.scale = v3(1.0, 1.0, 1.0)
        self.rotation = 0.0
        self.normal = v3(0.0, 0.0, 1.0)
        self.horizontal = v3(1.0, 0.0, 0.0)
        self.flags = 0
        self.rows = 0
        self.cols = 0
        self.rules = MlTags()
        self.sizes = MlTags()
        self.cells = MlTags()
        self.linked = MlTags()
        self.roundtrip = MlTags()
        self.content = MlTags()
        self.geometry = MlTags()


def _add_table_color(
    data: List[UInt8], mut d: MlDecoder, mut tags: MlTags, group: Int
):
    var _rgb = 0
    tags.add_number(group, d.read_color(data, _rgb), ML_LONG)


def decode_table_cell(data: List[UInt8], mut d: MlDecoder, mut tags: MlTags):
    """Decode one inline table cell and its typed `AcValue` payload."""
    var edge_color: List[Int] = [69, 65, 66, 68]
    var edge_weight: List[Int] = [279, 275, 276, 278]
    var edge_visible: List[Int] = [289, 285, 286, 288]

    var cell_type = d.read_field(data, tags, 171, ML_SHORT)
    tags.add_number(172, take(data, d.body, 8), ML_LONG)
    _ = d.read_field(data, tags, 173, ML_BIT)
    _ = d.read_field(data, tags, 174, ML_BIT)
    _ = d.read_field(data, tags, 175, ML_LONG)
    _ = d.read_field(data, tags, 176, ML_LONG)

    var rotation = take_bd(data, d.body)
    var content = take_handle(data, d.refs, d.handle)
    if cell_type != TABLE_CELL_TEXT and cell_type != TABLE_CELL_BLOCK:
        d.body.failed = True
        return
    if cell_type == TABLE_CELL_BLOCK:
        tags.add_ref(340, content)
        _ = d.read_field(data, tags, 144, ML_REAL)
        if take(data, d.body, 1) != 0:
            var attr_count = take_short(data, d.body)
            if attr_count > (d.refs.end - d.refs.pos) // 8:
                d.body.failed = True
                return
            tags.add_number(179, attr_count, ML_LONG)
            for _ in range(attr_count):
                if d.body.failed:
                    return
                _ = d.read_field(data, tags, 331, ML_REF)
                _ = take_short(data, d.body)  # attr-def index
                _ = d.read_field(data, tags, 300, ML_TEXT)

    var flags = 0
    var edge_flags = 0
    if take(data, d.body, 1) != 0:
        flags = take_long(data, d.body)
        edge_flags = take(data, d.body, 8)
    tags.add_number(91, flags, ML_LONG)
    tags.add_number(178, edge_flags, ML_LONG)
    tags.add_real_unchecked(145, rotation)

    if (flags & CELL_HAS_ALIGNMENT) != 0:
        _ = d.read_field(data, tags, 170, ML_SHORT)
    if (flags & CELL_HAS_BG_FILL) != 0:
        _ = d.read_field(data, tags, 283, ML_BIT)
    if (flags & CELL_HAS_BG_COLOR) != 0:
        _add_table_color(data, d, tags, 63)
    if (flags & CELL_HAS_CONTENT_COLOR) != 0:
        _add_table_color(data, d, tags, 64)
    if (flags & CELL_HAS_TEXT_STYLE) != 0:
        _ = d.read_field(data, tags, 344, ML_REF)
    elif cell_type == TABLE_CELL_TEXT and content != 0:
        tags.add_ref(344, content)
    if (flags & CELL_HAS_TEXT_HEIGHT) != 0:
        _ = d.read_field(data, tags, 140, ML_REAL)

    for i in range(4):
        if (flags & (64 << i)) != 0:
            _add_table_color(data, d, tags, edge_color[i])
        if (flags & (1024 << i)) != 0:
            _ = d.read_field(data, tags, edge_weight[i], ML_SHORT)
        if (flags & (16384 << i)) != 0:
            _ = d.read_field(
                data, tags, edge_visible[i], ML_LONG if i == 3 else ML_SHORT
            )

    _ = d.read_field(data, tags, 92, ML_LONG)
    tags.add_mark(301, "CELL_VALUE")
    d.read_table_value(data, tags)


def decode_table_rules(data: List[UInt8], mut d: MlDecoder, mut tags: MlTags):
    """Decode table-level override flags and border mask overrides."""
    var flags = take_long(data, d.body) if take(data, d.body, 1) != 0 else 0
    var body = MlTags()
    if (flags & 1) != 0:
        _ = d.read_field(data, body, 280, ML_BIT)
    if (flags & 2) != 0:
        body.add_number(281, 1, ML_LONG)
    if (flags & 4) != 0:
        _ = d.read_field(data, body, 70, ML_SHORT)
    if (flags & 8) != 0:
        _ = d.read_field(data, body, 40, ML_REAL)
    if (flags & 16) != 0:
        _ = d.read_field(data, body, 41, ML_REAL)
    for i in range(3):
        if (flags & (32 << i)) != 0:
            _add_table_color(data, d, body, 64)
    for i in range(3):
        if (flags & (256 << i)) != 0:
            _ = d.read_field(data, body, 283, ML_BIT)
    for i in range(3):
        if (flags & (2048 << i)) != 0:
            _add_table_color(data, d, body, 63)
    for i in range(3):
        if (flags & (16384 << i)) != 0:
            _ = d.read_field(data, body, 170, ML_SHORT)
    for i in range(3):
        if (flags & (131072 << i)) != 0:
            _ = d.read_field(data, body, 7, ML_REF)
    for i in range(3):
        if (flags & (1048576 << i)) != 0:
            _ = d.read_field(data, body, 140, ML_REAL)

    var borders = List[Int]()
    for i in range(3):
        var mask = take_long(data, d.body) if take(data, d.body, 1) != 0 else 0
        borders.append(mask)
        for bit in range(18):
            if (mask & (1 << bit)) == 0:
                continue
            if i == 0:
                _add_table_color(data, d, body, 64 + (bit % 6))
            else:
                var base = 274 if i == 1 else 284
                _ = d.read_field(data, body, base + (bit % 6), ML_SHORT)

    # DXF places the four override bitmasks before the override field values.
    tags.add_number(93, flags, ML_LONG)
    for i in range(3):
        tags.add_number(94 + i, borders[i], ML_LONG)
    tags.extend_from(body)


def decode_table_style_legacy(
    data: List[UInt8], mut r: ObjectRecord, version: Int, mut owner: Int
) -> Optional[MlTags]:
    """Decode a pre-2010 `AcDbTableStyle` dictionary record."""
    var strings = record_strings(data, r.body)
    if strings.failed or not object_prefix(data, r, version, owner):
        return None
    r.body.end = strings.pos
    var d = MlDecoder(r, strings, version)
    var tags = MlTags()
    _ = d.read_field(data, tags, 3, ML_TEXT)
    _ = d.read_field(data, tags, 70, ML_SHORT)
    _ = d.read_field(data, tags, 71, ML_SHORT)
    _ = d.read_field(data, tags, 40, ML_REAL)
    _ = d.read_field(data, tags, 41, ML_REAL)
    _ = d.read_field(data, tags, 280, ML_BIT)
    _ = d.read_field(data, tags, 281, ML_BIT)
    for _ in range(3):
        if d.body.failed:
            return None
        var borders = MlTags()
        _ = d.read_field(data, tags, 7, ML_REF)
        _ = d.read_field(data, tags, 140, ML_REAL)
        _ = d.read_field(data, tags, 170, ML_SHORT)
        _add_table_color(data, d, tags, 62)
        _add_table_color(data, d, tags, 63)
        _ = d.read_field(data, tags, 283, ML_BIT)
        for edge in range(6):
            var lw = take_short(data, d.body)
            if lw >= 0x8000:
                lw -= 0x10000
            borders.add_number(274 + edge, lw, ML_LONG)
            _ = d.read_field(data, borders, 284 + edge, ML_BIT)
            _add_table_color(data, d, borders, 64 + edge)
        _ = d.read_field(data, tags, 90, ML_LONG)
        _ = d.read_field(data, tags, 91, ML_LONG)
        _ = d.read_field(data, tags, 1, ML_TEXT)
        tags.extend_from(borders)
    if d.body.failed or d.refs.failed:
        return None
    return tags^


def decode_inline_table(
    data: List[UInt8], mut r: ObjectRecord, version: Int
) -> Optional[TablePayload]:
    """Decode a pre-2010 inline `AcDbTable` entity record."""
    var strings = record_strings(data, r.body)
    if strings.failed:
        return None
    r.body.end = strings.pos
    var d = MlDecoder(r, strings, version)
    var table = TablePayload()

    table.insertion = take_coord(data, d.body)
    var scale_mode = take(data, d.body, 2)
    var sx = take_double(data, d.body) if (
        scale_mode == 0 or scale_mode == 2
    ) else 1.0
    var sy = take_dd(data, d.body, sx) if scale_mode < 2 else sx
    var sz = take_dd(data, d.body, sx) if scale_mode < 2 else sx
    table.scale = v3(sx, sy, sz)
    table.rotation = take_bd(data, d.body)
    table.normal = take_coord(data, d.body)

    var has_attrs = take(data, d.body, 1) != 0
    var owned_count = take_long(data, d.body) if has_attrs else 0
    table.block = take_handle(data, d.refs, d.handle)
    if table.block == 0 or owned_count > (d.refs.end - d.refs.pos) // 8:
        return None
    for _ in range(owned_count):
        _ = take_handle(data, d.refs, d.handle)
    if has_attrs:
        _ = take_handle(data, d.refs, d.handle)

    table.style = take_handle(data, d.refs, d.handle)
    table.flags = take_short(data, d.body)
    table.horizontal = take_coord(data, d.body)
    table.cols = take_long(data, d.body)
    table.rows = take_long(data, d.body)
    if (
        d.body.failed
        or table.cols <= 0
        or table.rows <= 0
        or table.cols > 5000
        or table.rows > 5000
        or table.rows * table.cols > (d.body.end - d.body.pos) // 18
    ):
        return None

    # Record column widths first in DXF order after row heights.
    var columns_pos = d.body.pos
    for _ in range(table.cols):  # pragma: no branch
        _ = take_bd(data, d.body)
    for _ in range(table.rows):  # pragma: no branch
        _ = d.read_field(data, table.sizes, 141, ML_REAL)
    var after_rows = d.body.pos
    d.body.pos = columns_pos
    for _ in range(table.cols):  # pragma: no branch
        _ = d.read_field(data, table.sizes, 142, ML_REAL)
    d.body.pos = after_rows

    for _ in range(table.rows * table.cols):  # pragma: no branch
        if d.body.failed:
            return None
        decode_table_cell(data, d, table.cells)
    decode_table_rules(data, d, table.rules)

    if d.body.failed or d.refs.failed:
        return None
    return table^
