# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Modern linked table streams (`AcDbLinkedData`, `AcDbLinkedTableData`,
`AcDbFormattedTableData`, `TABLECONTENT`, `TABLEGEOMETRY`, and round-trip
table extension dictionaries).

Linked streams store formatting, content, and geometry independently of the
older flat `AcDbTable` layout; `project_linked_cell` bridges each cell back
into legacy `AcDbTable` group codes so older readers can still inspect values,
spans, overrides, and border styling.
"""

from extensions.drafting.dwg_objects import (
    BitCursor,
    ObjectRecord,
    take,
    take_bd,
    take_double,
    take_handle,
    take_le,
    take_long,
    take_short,
)
from extensions.drafting.dwg_stream import (
    ML_LONG,
    ML_POINT,
    ML_REAL,
    ML_REF,
    ML_SHORT,
    ML_TEXT,
    MlDecoder,
    MlTag,
    MlTags,
    take_coord,
)
from extensions.drafting.table import TablePayload

# Color-method high bytes used by DXF/DWG entity colors.
comptime COLOR_METHOD_NONE: Int = 0xC8
comptime COLOR_METHOD_RGB: Int = 0xC2
comptime ACI_NONE: Int = 257

# Content-kind codes stored inside each linked cell content block.
comptime LINKED_CONTENT_EMPTY: Int = 0
comptime LINKED_CONTENT_VALUE: Int = 1
comptime LINKED_CONTENT_FIELD: Int = 2
comptime LINKED_CONTENT_BLOCK: Int = 4

# Format bitmask flags on `LinkedFormat.mask` and `LinkedStyle.mask`.
comptime FORMAT_MASK_DATA_TYPE: Int = 0x01
comptime FORMAT_MASK_UNIT_TYPE: Int = 0x02
comptime FORMAT_MASK_ROTATION: Int = 0x04
comptime FORMAT_MASK_ALIGNMENT: Int = 0x10
comptime FORMAT_MASK_COLOR: Int = 0x20
comptime FORMAT_MASK_TEXT_STYLE: Int = 0x40
comptime FORMAT_MASK_TEXT_HEIGHT: Int = 0x80
comptime FORMAT_MASK_BACKGROUND: Int = 0x200
comptime FORMAT_MASK_DISABLE_TITLE: Int = 0x10000
comptime FORMAT_FLAG_AUTO_WRAP: Int = 0x100

comptime RADIANS_TO_DEGREES: Float64 = 57.29577951308232

# Edge bit positions inside `LinkedBorder.edges`.
comptime BORDER_TOP: Int = 1
comptime BORDER_INSIDE_H: Int = 2
comptime BORDER_BOTTOM: Int = 4
comptime BORDER_LEFT: Int = 8
comptime BORDER_INSIDE_V: Int = 16
comptime BORDER_RIGHT: Int = 32
comptime BORDER_FULL_MASK: Int = 0x3F


struct LinkedFormat(Copyable, Movable):
    """Content formatting override shared by tables, rows, columns, and cells.
    """

    var mask: Int
    var flags: Int
    var kind: Int
    var unit: Int
    var alignment: Int
    var style_handle: Int
    var rotation: Float64
    var scale: Float64
    var height: Float64
    var color: Int
    var format_text: String

    def __init__(out self):
        self.mask = 0
        self.flags = 0
        self.kind = 0
        self.unit = 0
        self.alignment = 0
        self.style_handle = 0
        self.rotation = 0.0
        self.scale = 0.0
        self.height = 0.0
        self.color = 0
        self.format_text = String()


struct LinkedBorder(Copyable, Movable):
    """Border styling for one or more edges of a table cell or style row."""

    var edges: Int
    var mask: Int
    var visible: Int
    var color: Int
    var weight: Int

    def __init__(out self):
        self.edges = 0
        self.mask = 0
        self.visible = 0
        self.color = 0
        self.weight = 0


struct LinkedStyle(Copyable, Movable):
    """Formatting bundle combining content format, background, margins, and borders.
    """

    var content: LinkedFormat
    var mask: Int
    var flags: Int
    var margin_flags: Int
    var border_count: Int
    var background: Int
    var margins: List[Float64]
    var borders: List[LinkedBorder]

    def __init__(out self):
        self.content = LinkedFormat()
        self.mask = 0
        self.flags = 0
        self.margin_flags = 0
        self.border_count = 0
        self.background = 0
        self.margins = List[Float64](length=6, fill=0.0)
        self.borders = List[LinkedBorder]()
        for _ in range(6):
            self.borders.append(LinkedBorder())


struct LinkedCell(Copyable, Movable):
    """Decoded linked cell metadata and slice indices into the linked tag stream.
    """

    var first_value: Int
    var last_value: Int
    var first_attrs: Int
    var last_attrs: Int
    var kind: Int
    var row_span: Int
    var col_span: Int
    var merged: Int
    var attr_count: Int
    var target: Int
    var style: LinkedStyle
    var format: LinkedFormat

    def __init__(out self):
        self.first_value = 0
        self.last_value = 0
        self.first_attrs = 0
        self.last_attrs = 0
        self.kind = 0
        self.row_span = 0
        self.col_span = 0
        self.merged = 0
        self.attr_count = 0
        self.target = 0
        self.style = LinkedStyle()
        self.format = LinkedFormat()


struct LinkedTablePayload(Copyable, Movable):
    """Full modern table state covering both legacy projection and linked streams.
    """

    var legacy: TablePayload
    var linked: MlTags
    var content: MlTags
    var geometry: MlTags
    var roundtrip: MlTags
    var horizontal: List[Float64]
    var style_handle: Int
    var content_style: Int
    var content_handle: Int
    var geometry_handle: Int
    var record_handle: Int
    var cloning: Int

    def __init__(out self):
        self.legacy = TablePayload()
        self.linked = MlTags()
        self.content = MlTags()
        self.geometry = MlTags()
        self.roundtrip = MlTags()
        self.horizontal = List[Float64](length=3, fill=0.0)
        self.style_handle = 0
        self.content_style = 0
        self.content_handle = 0
        self.geometry_handle = 0
        self.record_handle = 0
        self.cloning = 0


def _check_linked_count(
    mut d: MlDecoder, count: Int, max_allowed: Int, min_bits: Int
) -> Bool:
    if (
        d.body.failed
        or count > max_allowed
        or count > (d.body.end - d.body.pos) // min_bits
    ):
        d.body.failed = True
        return False
    return True


def _copy_tag(mut dst: MlTags, src: MlTag, group: Int):
    if src.kind == ML_TEXT:
        dst.add_text(group, src.text)
    elif src.kind == ML_REF:
        dst.add_ref(group, src.target)
    elif src.kind == ML_REAL:
        dst.add_real_unchecked(group, src.real)
    elif src.kind == ML_LONG:
        dst.add_number(group, src.number, ML_LONG)
    else:
        dst.items.append(
            MlTag(
                group,
                src.kind,
                number=src.number,
                real=src.real,
                target=src.target,
                text=src.text,
            )
        )


def _read_linked_color(
    data: List[UInt8], mut d: MlDecoder, mut tags: MlTags, group: Int
) -> Int:
    var rgb = 0
    var aci = d.read_color(data, rgb)
    var method = (rgb >> 24) & 0xFF
    if method == COLOR_METHOD_NONE:
        aci = ACI_NONE
    tags.add_number(group, aci, ML_LONG)
    if method == COLOR_METHOD_RGB:
        tags.add_number(420, rgb & 0xFFFFFF, ML_LONG)
    return aci


def read_linked_format(
    data: List[UInt8],
    mut d: MlDecoder,
    mut tags: MlTags,
    mut fmt: LinkedFormat,
):
    """Read a `CONTENTFORMAT` block into `tags` and populate `fmt`."""
    tags.add_mark(300, "CONTENTFORMAT")
    tags.add_mark(1, "CONTENTFORMAT_BEGIN")
    fmt.mask = d.read_field(data, tags, 90, ML_LONG)
    fmt.flags = d.read_field(data, tags, 91, ML_LONG)
    fmt.kind = d.read_field(data, tags, 92, ML_LONG)
    fmt.unit = d.read_field(data, tags, 93, ML_LONG)
    var before = len(tags.items)
    _ = d.read_field(data, tags, 300, ML_TEXT)
    if len(tags.items) > before:
        fmt.format_text = tags.items[before].text
    fmt.rotation = take_bd(data, d.body)
    tags.add_real_unchecked(40, fmt.rotation)
    fmt.scale = take_bd(data, d.body)
    tags.add_real_unchecked(140, fmt.scale)
    fmt.alignment = d.read_field(data, tags, 94, ML_LONG)
    fmt.color = _read_linked_color(data, d, tags, 62)
    fmt.style_handle = take_handle(data, d.refs, d.handle)
    tags.add_ref(340, fmt.style_handle)
    fmt.height = take_bd(data, d.body)
    tags.add_real_unchecked(144, fmt.height)
    tags.add_mark(309, "CONTENTFORMAT_END")


def read_linked_style(
    data: List[UInt8],
    mut d: MlDecoder,
    mut tags: MlTags,
    mut style: LinkedStyle,
):
    """Read a `TABLEFORMAT` block including optional margins and borders."""
    tags.add_mark(1, "TABLEFORMAT_BEGIN")
    _ = d.read_field(data, tags, 90, ML_LONG)
    var present = d.read_field(data, tags, 170, ML_SHORT)
    if present != 0:
        style.mask = d.read_field(data, tags, 91, ML_LONG)
        style.flags = d.read_field(data, tags, 92, ML_LONG)
        style.background = _read_linked_color(data, d, tags, 62)
        _ = d.read_field(data, tags, 93, ML_LONG)
        read_linked_format(data, d, tags, style.content)
        style.margin_flags = d.read_field(data, tags, 171, ML_SHORT)
        if (style.margin_flags & 1) != 0:
            tags.add_mark(301, "MARGIN")
            tags.add_mark(1, "CELLMARGIN_BEGIN")
            for i in range(6):
                var margin = take_bd(data, d.body)
                style.margins[i] = margin
                tags.add_real_unchecked(40, margin)
            tags.add_mark(309, "CELLMARGIN_END")
        style.border_count = d.read_field(data, tags, 94, ML_LONG)
        if not _check_linked_count(d, style.border_count, 6, 2):
            return
        for i in range(style.border_count):
            var edges = d.read_field(data, tags, 95, ML_LONG)
            style.borders[i].edges = edges
            if edges == 0:
                continue
            tags.add_mark(302, "GRIDFORMAT")
            tags.add_mark(1, "GRIDFORMAT_BEGIN")
            style.borders[i].mask = d.read_field(data, tags, 90, ML_LONG)
            _ = d.read_field(data, tags, 91, ML_LONG)
            style.borders[i].color = _read_linked_color(data, d, tags, 62)
            style.borders[i].weight = d.read_field(data, tags, 92, ML_LONG)
            _ = d.read_field(data, tags, 340, ML_REF)
            style.borders[i].visible = d.read_field(data, tags, 93, ML_LONG)
            _ = d.read_field(data, tags, 40, ML_REAL)
            tags.add_mark(309, "GRIDFORMAT_END")
    tags.add_mark(309, "TABLEFORMAT_END")


def _read_custom_data(data: List[UInt8], mut d: MlDecoder, mut tags: MlTags):
    tags.add_mark(301, "CUSTOMDATA")
    tags.add_mark(1, "DATAMAP_BEGIN")
    var count = d.read_field(data, tags, 90, ML_LONG)
    if not _check_linked_count(d, count, 65535, 4):
        return
    for _ in range(count):
        if d.body.failed:
            break
        _ = d.read_field(data, tags, 300, ML_TEXT)
        tags.add_mark(301, "DATAMAP_VALUE")
        d.read_table_value(data, tags)
    tags.add_mark(309, "DATAMAP_END")


def _read_linked_cell(
    data: List[UInt8],
    mut d: MlDecoder,
    mut tags: MlTags,
    mut cell: LinkedCell,
):
    tags.add_mark(300, "CELL")
    tags.add_mark(1, "LINKEDTABLEDATACELL_BEGIN")
    _ = d.read_field(data, tags, 90, ML_LONG)
    _ = d.read_field(data, tags, 300, ML_TEXT)
    _ = d.read_field(data, tags, 91, ML_LONG)
    _read_custom_data(data, d, tags)
    var linked = take_long(data, d.body)
    tags.add_number(92, 1 if linked != 0 else 0)
    if linked != 0:
        _ = d.read_field(data, tags, 340, ML_REF)
        _ = d.read_field(data, tags, 93, ML_LONG)
        _ = d.read_field(data, tags, 94, ML_LONG)
        _ = d.read_field(data, tags, 96, ML_LONG)
    var count = d.read_field(data, tags, 95, ML_LONG)
    if not _check_linked_count(d, count, 65535, 6):
        return
    for i in range(count):
        if d.body.failed:
            break
        var fmt = LinkedFormat()
        var target = 0
        tags.add_mark(302, "CONTENT")
        tags.add_mark(1, "CELLCONTENT_BEGIN")
        var kind = d.read_field(data, tags, 90, ML_LONG)
        if kind == LINKED_CONTENT_VALUE:
            tags.add_mark(300, "VALUE")
            if i == 0:
                cell.first_value = len(tags.items)
            d.read_table_value(data, tags)
            if i == 0:
                cell.last_value = len(tags.items)
        elif kind == LINKED_CONTENT_FIELD or kind == LINKED_CONTENT_BLOCK:
            target = take_handle(data, d.refs, d.handle)
            tags.add_ref(340, target)
        elif kind != LINKED_CONTENT_EMPTY:
            d.body.failed = True
            return
        var attrs = d.read_field(data, tags, 91, ML_LONG)
        if not _check_linked_count(d, attrs, 65535, 2):
            return
        if i == 0:
            cell.first_attrs = len(tags.items)
        for _ in range(attrs):
            _ = d.read_field(data, tags, 330, ML_REF)
            _ = d.read_field(data, tags, 301, ML_TEXT)
            _ = d.read_field(data, tags, 92, ML_LONG)
        if i == 0:
            cell.last_attrs = len(tags.items)
            cell.attr_count = attrs
        tags.add_mark(309, "CELLCONTENT_END")
        tags.add_mark(1, "FORMATTEDCELLCONTENT_BEGIN")
        if d.read_field(data, tags, 170, ML_SHORT) != 0:
            read_linked_format(data, d, tags, fmt)
        tags.add_mark(309, "FORMATTEDCELLCONTENT_END")
        if i == 0:
            cell.kind = kind
            cell.target = target
            cell.format = fmt^
    tags.add_mark(309, "LINKEDTABLEDATACELL_END")
    tags.add_mark(1, "FORMATTEDTABLEDATACELL_BEGIN")
    tags.add_mark(300, "CELLTABLEFORMAT")
    read_linked_style(data, d, tags, cell.style)
    tags.add_mark(309, "FORMATTEDTABLEDATACELL_END")
    tags.add_mark(1, "TABLECELL_BEGIN")
    _ = d.read_field(data, tags, 90, ML_LONG)
    if d.read_field(data, tags, 91, ML_LONG) != 0:
        _ = d.read_field(data, tags, 91, ML_LONG)
        _ = d.read_field(data, tags, 40, ML_REAL)
        _ = d.read_field(data, tags, 41, ML_REAL)
        var geom_count = take_long(data, d.body)
        tags.add_ref(330, take_handle(data, d.refs, d.handle))
        tags.add_number(92, geom_count)
        if not _check_linked_count(d, geom_count, 65535, 22):
            return
        for _ in range(geom_count):
            if d.body.failed:
                break
            _ = d.read_field(data, tags, 10, ML_POINT)
            _ = d.read_field(data, tags, 11, ML_POINT)
            for grp in range(43, 47):
                _ = d.read_field(data, tags, grp, ML_REAL)
            _ = d.read_field(data, tags, 95, ML_LONG)
    tags.add_mark(309, "TABLECELL_END")


def _project_linked_cell(
    mut cells_out: MlTags, linked: MlTags, cell: LinkedCell
):
    """Project one linked cell into legacy `AcDbTable` group codes."""
    var f_mask = cell.format.mask
    var s_mask = cell.style.content.mask
    var mask = f_mask | s_mask | cell.style.mask
    var flags = 0
    if (mask & FORMAT_MASK_ALIGNMENT) != 0:
        flags |= 1
    if (mask & FORMAT_MASK_COLOR) != 0:
        flags |= 8
    if (mask & FORMAT_MASK_TEXT_STYLE) != 0:
        flags |= 16
    if (mask & FORMAT_MASK_TEXT_HEIGHT) != 0:
        flags |= 32
    if (mask & FORMAT_MASK_BACKGROUND) != 0:
        flags |= 6
    if (
        cell.kind == LINKED_CONTENT_VALUE or cell.kind == LINKED_CONTENT_FIELD
    ) and (f_mask & (FORMAT_MASK_DATA_TYPE | FORMAT_MASK_UNIT_TYPE)) == (
        FORMAT_MASK_DATA_TYPE | FORMAT_MASK_UNIT_TYPE
    ):
        flags |= 0x40000

    # Side ordering: top, right, bottom, left.
    var edge_bits: List[Int] = [
        BORDER_TOP,
        BORDER_RIGHT,
        BORDER_BOTTOM,
        BORDER_LEFT,
    ]
    var color_codes: List[Int] = [69, 65, 66, 68]
    var weight_codes: List[Int] = [279, 275, 276, 278]
    var side_border: List[Int] = [-1, -1, -1, -1]
    var edge_flags = 0
    for i in range(cell.style.border_count):
        if (
            cell.style.borders[i].mask != BORDER_FULL_MASK
            or cell.style.borders[i].visible != 0
        ):
            continue
        for side in range(4):
            if (cell.style.borders[i].edges & edge_bits[side]) != 0:
                edge_flags |= 1 << side
                flags |= 0x4440 << side
                side_border[side] = i

    cells_out.add_number(171, 2 if cell.kind == LINKED_CONTENT_BLOCK else 1)
    cells_out.add_number(172, edge_flags)
    cells_out.add_number(173, cell.merged)
    cells_out.add_number(
        174, 1 if (cell.format.flags & FORMAT_FLAG_AUTO_WRAP) != 0 else 0
    )
    cells_out.add_number(175, cell.col_span if cell.col_span != 0 else 1)
    cells_out.add_number(176, cell.row_span if cell.row_span != 0 else 1)
    cells_out.add_number(91, flags)
    cells_out.add_number(178, 0)
    var rot = (
        cell.format.rotation if (f_mask & FORMAT_MASK_ROTATION)
        != 0 else cell.style.content.rotation
    )
    cells_out.add_real_unchecked(145, rot * RADIANS_TO_DEGREES)

    if cell.kind == LINKED_CONTENT_BLOCK:
        cells_out.add_ref(340, cell.target)
        var blk_scale = cell.format.scale if cell.format.scale != 0.0 else (
            cell.style.content.scale if cell.style.content.scale != 0.0 else 1.0
        )
        cells_out.add_real_unchecked(144, blk_scale)
        cells_out.add_number(179, cell.attr_count)
        for i in range(cell.first_attrs, cell.last_attrs):
            var p = linked.items[i].copy()
            if p.group == 330 or p.group == 301:
                _copy_tag(cells_out, p, 331 if p.group == 330 else 300)
    elif cell.kind == LINKED_CONTENT_FIELD:
        cells_out.add_ref(344, cell.target)

    if (flags & 1) != 0:
        cells_out.add_number(
            170,
            cell.format.alignment if (f_mask & FORMAT_MASK_ALIGNMENT)
            != 0 else cell.style.content.alignment,
        )
    if (flags & 4) != 0:
        cells_out.add_number(63, cell.style.background)
    if (flags & 8) != 0:
        cells_out.add_number(
            64,
            cell.format.color if (f_mask & FORMAT_MASK_COLOR)
            != 0 else cell.style.content.color,
        )
    if (flags & 2) != 0:
        cells_out.add_number(283, 1 if cell.style.background == ACI_NONE else 0)
    if (flags & 16) != 0:
        cells_out.add_ref(
            7,
            cell.format.style_handle if (f_mask & FORMAT_MASK_TEXT_STYLE)
            != 0 else cell.style.content.style_handle,
        )
    if (flags & 32) != 0:
        cells_out.add_real_unchecked(
            140,
            cell.format.height if (f_mask & FORMAT_MASK_TEXT_HEIGHT)
            != 0 else cell.style.content.height,
        )

    for j in range(1, 5):
        var side = j % 4
        var b_idx = side_border[side]
        if b_idx >= 0:
            cells_out.add_number(
                weight_codes[side], cell.style.borders[b_idx].weight
            )
            cells_out.add_number(
                color_codes[side], cell.style.borders[b_idx].color
            )

    cells_out.add_number(92, 0)
    cells_out.add_mark(301, "CELL_VALUE")
    if cell.kind == LINKED_CONTENT_VALUE:
        for i in range(cell.first_value, cell.last_value):
            var p = linked.items[i].copy()
            _copy_tag(cells_out, p, p.group)
    else:
        cells_out.add_number(93, 1 if cell.kind != 0 else 7)
        cells_out.add_number(90, 4 if cell.kind != 0 else 0)
        cells_out.add_number(94, 0)
        cells_out.add_mark(300, "")
        cells_out.add_mark(302, "")
        cells_out.add_mark(304, "ACVALUE_END")


def project_linked_cell(mut payload: LinkedTablePayload, cell: LinkedCell):
    """Project one linked cell into `payload.legacy.cells`."""
    _project_linked_cell(payload.legacy.cells, payload.linked, cell)


def read_linked_table_stream(
    data: List[UInt8],
    mut d: MlDecoder,
    mut payload: LinkedTablePayload,
    mut style_out: Int,
) -> Bool:
    """Decode `AcDbLinkedData`, `AcDbLinkedTableData`, and `AcDbFormattedTableData`.
    """
    var widths = MlTags()
    var table_style = LinkedStyle()
    payload.linked.add_mark(100, "AcDbLinkedData")
    _ = d.read_field(data, payload.linked, 1, ML_TEXT)
    _ = d.read_field(data, payload.linked, 300, ML_TEXT)
    payload.linked.add_mark(100, "AcDbLinkedTableData")
    var cols = d.read_field(data, payload.linked, 90, ML_LONG)
    payload.legacy.cols = cols
    if cols <= 0 or not _check_linked_count(d, cols, 5000, 10):
        return False

    for _ in range(cols):  # pragma: no branch
        if d.body.failed:
            return False
        payload.linked.add_mark(300, "COLUMN")
        payload.linked.add_mark(1, "LINKEDTABLEDATACOLUMN_BEGIN")
        _ = d.read_field(data, payload.linked, 300, ML_TEXT)
        _ = d.read_field(data, payload.linked, 91, ML_LONG)
        _read_custom_data(data, d, payload.linked)
        payload.linked.add_mark(309, "LINKEDTABLEDATACOLUMN_END")
        payload.linked.add_mark(1, "FORMATTEDTABLEDATACOLUMN_BEGIN")
        payload.linked.add_mark(300, "COLUMNTABLEFORMAT")
        var col_style = LinkedStyle()
        read_linked_style(data, d, payload.linked, col_style)
        payload.linked.add_mark(309, "FORMATTEDTABLEDATACOLUMN_END")
        payload.linked.add_mark(1, "TABLECOLUMN_BEGIN")
        _ = d.read_field(data, payload.linked, 90, ML_LONG)
        var col_w = take_bd(data, d.body)
        payload.linked.add_real_unchecked(40, col_w)
        widths.add_real_unchecked(142, col_w)
        payload.linked.add_mark(309, "TABLECOLUMN_END")

    var rows = d.read_field(data, payload.linked, 91, ML_LONG)
    payload.legacy.rows = rows
    if (
        rows <= 0
        or not _check_linked_count(d, rows, 5000, 10)
        or not _check_linked_count(d, rows * cols, 50000, 14)
    ):
        return False

    var cells = List[LinkedCell]()
    for _ in range(rows * cols):  # pragma: no branch
        cells.append(LinkedCell())

    for row in range(rows):  # pragma: no branch
        if d.body.failed:
            return False
        payload.linked.add_mark(301, "ROW")
        payload.linked.add_mark(1, "LINKEDTABLEDATAROW_BEGIN")
        if d.read_field(data, payload.linked, 90, ML_LONG) != cols:
            return False
        for col in range(cols):  # pragma: no branch
            if d.body.failed:
                return False
            _read_linked_cell(data, d, payload.linked, cells[row * cols + col])
        _ = d.read_field(data, payload.linked, 91, ML_LONG)
        _read_custom_data(data, d, payload.linked)
        payload.linked.add_mark(309, "LINKEDTABLEDATAROW_END")
        payload.linked.add_mark(1, "FORMATTEDTABLEDATAROW_BEGIN")
        payload.linked.add_mark(300, "ROWTABLEFORMAT")
        var row_style = LinkedStyle()
        read_linked_style(data, d, payload.linked, row_style)
        if (
            (row_style.mask | row_style.content.mask) & FORMAT_MASK_TEXT_HEIGHT
        ) != 0:
            for col in range(cols):  # pragma: no branch
                var idx = row * cols + col
                var cell_mask = (
                    cells[idx].format.mask
                    | cells[idx].style.content.mask
                    | cells[idx].style.mask
                )
                if (cell_mask & FORMAT_MASK_TEXT_HEIGHT) == 0:
                    cells[idx].style.content.mask |= FORMAT_MASK_TEXT_HEIGHT
                    cells[idx].style.content.height = row_style.content.height
        payload.linked.add_mark(309, "FORMATTEDTABLEDATAROW_END")
        payload.linked.add_mark(1, "TABLEROW_BEGIN")
        _ = d.read_field(data, payload.linked, 90, ML_LONG)
        var row_h = take_bd(data, d.body)
        payload.linked.add_real_unchecked(40, row_h)
        payload.legacy.sizes.add_real_unchecked(141, row_h)
        payload.linked.add_mark(309, "TABLEROW_END")

    var link_count = d.read_field(data, payload.linked, 92, ML_LONG)
    if d.refs.failed or link_count > (d.refs.end - d.refs.pos) // 8:
        return False
    for _ in range(link_count):
        _ = d.read_field(data, payload.linked, 360, ML_REF)

    payload.linked.add_mark(100, "AcDbFormattedTableData")
    payload.linked.add_mark(300, "TABLEFORMAT")
    read_linked_style(data, d, payload.linked, table_style)

    var merge_count = d.read_field(data, payload.linked, 90, ML_LONG)
    if not _check_linked_count(d, merge_count, 50000, 8):
        return False
    for _ in range(merge_count):
        if d.body.failed:
            return False
        var top = d.read_field(data, payload.linked, 91, ML_LONG)
        var left = d.read_field(data, payload.linked, 92, ML_LONG)
        var bottom = d.read_field(data, payload.linked, 93, ML_LONG)
        var right = d.read_field(data, payload.linked, 94, ML_LONG)
        if top > bottom or left > right or bottom >= rows or right >= cols:
            return False
        for r in range(top, bottom + 1):  # pragma: no branch
            for c in range(left, right + 1):  # pragma: no branch
                var idx = r * cols + c
                if cells[idx].merged != 0 or cells[idx].row_span != 0:
                    return False
                if r == top and c == left:
                    cells[idx].row_span = bottom - top + 1
                    cells[idx].col_span = right - left + 1
                else:
                    cells[idx].merged = 1

    style_out = take_handle(data, d.refs, d.handle)
    if d.body.failed or d.refs.failed:
        return False

    payload.legacy.flags = 6 | (
        0 if (table_style.mask & FORMAT_MASK_DISABLE_TITLE) != 0 else 16
    )
    payload.legacy.rules.add_number(
        93, 24 if (table_style.margin_flags & 1) != 0 else 0
    )
    for grp in range(94, 97):
        payload.legacy.rules.add_number(grp, 0)
    if (table_style.margin_flags & 1) != 0:
        payload.legacy.rules.add_real_unchecked(40, table_style.margins[1])
        payload.legacy.rules.add_real_unchecked(41, table_style.margins[0])
    for i in range(len(widths.items)):  # pragma: no branch
        _copy_tag(payload.legacy.sizes, widths.items[i], 142)
    for i in range(rows * cols):  # pragma: no branch
        project_linked_cell(payload, cells[i])

    return True


def decode_modern_table(
    data: List[UInt8],
    mut d: MlDecoder,
    version: Int,
    mut payload: LinkedTablePayload,
) -> Bool:
    """Decode an AC1027/AC1032 linked table entity and its break metadata."""
    _ = take_le(data, d.body, 1)
    _ = take_handle(data, d.refs, d.handle)
    _ = take_long(data, d.body)
    if version >= 2013:
        _ = take_long(data, d.body)
    else:
        _ = take(data, d.body, 1)
    var style_h = 0
    if not read_linked_table_stream(data, d, payload, style_h):
        return False
    payload.style_handle = style_h
    _ = take_short(data, d.body)
    var horiz = take_coord(data, d.body)
    payload.horizontal[0] = horiz.x
    payload.horizontal[1] = horiz.y
    payload.horizontal[2] = horiz.z
    var breaks = take_long(data, d.body)
    if breaks != 0:
        _ = take_long(data, d.body)
        _ = take_long(data, d.body)
        _ = take_bd(data, d.body)
        _ = take_long(data, d.body)
        _ = take_long(data, d.body)
        var break_count = take_long(data, d.body)
        if not _check_linked_count(d, break_count, 5000, 10):
            return False
        for _ in range(break_count):
            _ = take_coord(data, d.body)
            _ = take_bd(data, d.body)
            _ = take_long(data, d.body)
    var extra = take_long(data, d.body)
    if not _check_linked_count(d, extra, 5000, 10):
        return False
    for _ in range(extra):
        _ = take_coord(data, d.body)
        _ = take_long(data, d.body)
        _ = take_long(data, d.body)
    return (
        not d.body.failed
        and d.body.pos == d.body.end
        and not d.refs.failed
        and not d.strings.failed
    )


def decode_table_roundtrip_xrecord(
    data: List[UInt8],
    mut r: ObjectRecord,
    mut payload: LinkedTablePayload,
) -> Bool:
    """Decode an `ACAD_ROUNDTRIP_2008_TABLE_ENTITY` XRecord payload."""
    var word_count = take_long(data, r.body)
    if r.body.failed or word_count > (r.body.end - r.body.pos) // 8:
        return False
    var c = BitCursor(
        r.body.base, r.body.pos, r.body.pos + word_count * 8, False
    )
    r.body.pos = c.end
    payload.cloning = take_short(data, r.body)
    if take_le(data, c, 2) != 102:
        return False
    var char_count = take_le(data, c, 2)
    var header = String()
    for _ in range(char_count):
        var unit = take_le(data, c, 2)
        if unit != 0:
            header += chr(0xFFFD if unit >= 0xD800 and unit <= 0xDFFF else unit)
    if c.failed or header != "ACAD_ROUNDTRIP_2008_TABLE_ENTITY":
        return False
    payload.roundtrip.add_mark(102, header)

    while c.pos < c.end and not c.failed:
        var group = take_le(data, c, 2)
        if group == 360 or group == 361:
            var target = take_le(data, c, 8)
            if group == 360:
                payload.content_handle = target
            else:
                payload.geometry_handle = target
            payload.roundtrip.add_ref(group, target)
        elif group == 70:
            var val = take_le(data, c, 2)
            if val >= 0x8000:
                val -= 0x10000
            payload.roundtrip.add_short(group, val)
        elif group == 90:
            var val = take_le(data, c, 4)
            if val >= 0x80000000:
                val -= 0x100000000
            payload.roundtrip.add_number(group, val)
        elif group == 10:
            for i in range(3):
                payload.roundtrip.add_real_unchecked(
                    group + 10 * i, take_double(data, c)
                )
        else:
            return False

    return (
        not c.failed
        and not r.body.failed
        and payload.content_handle != 0
        and payload.geometry_handle != 0
    )


def decode_table_geometry(
    data: List[UInt8],
    mut d: MlDecoder,
    expected_rows: Int,
    expected_cols: Int,
    mut out_tags: MlTags,
) -> Bool:
    """Decode a `TABLEGEOMETRY` object matching `expected_rows x expected_cols`.
    """
    var rows = d.read_field(data, out_tags, 90, ML_LONG)
    var cols = d.read_field(data, out_tags, 91, ML_LONG)
    var count = d.read_field(data, out_tags, 92, ML_LONG)
    if (
        rows != expected_rows
        or cols != expected_cols
        or count != rows * cols
        or not _check_linked_count(d, count, 50000, 8)
    ):
        return False
    for _ in range(count):
        if d.body.failed:
            return False
        _ = d.read_field(data, out_tags, 93, ML_LONG)
        _ = d.read_field(data, out_tags, 40, ML_REAL)
        _ = d.read_field(data, out_tags, 41, ML_REAL)
        var target = take_handle(data, d.refs, d.handle)
        out_tags.add_ref(330, target)
        var edge_count = d.read_field(data, out_tags, 94, ML_LONG)
        if not _check_linked_count(d, edge_count, 65535, 22):
            return False
        for _ in range(edge_count):
            if d.body.failed:
                return False
            _ = d.read_field(data, out_tags, 10, ML_POINT)
            _ = d.read_field(data, out_tags, 11, ML_POINT)
            for grp in range(43, 47):
                _ = d.read_field(data, out_tags, grp, ML_REAL)
            _ = d.read_field(data, out_tags, 95, ML_LONG)
    return not d.body.failed and not d.refs.failed


def decode_linked_table_style(
    data: List[UInt8],
    mut d: MlDecoder,
    mut out_tags: MlTags,
) -> Bool:
    """Decode a modern linked `TABLESTYLE` record into legacy DXF group codes.
    """
    var row_order: List[Int] = [3, 1, 2]
    var border_order: List[Int] = [1, 32, 4, 8, 16, 2]
    var linked = MlTags()
    var base = LinkedStyle()
    var rows = List[LinkedStyle]()
    for _ in range(4):
        rows.append(LinkedStyle())

    out_tags.add_number(280, take_le(data, d.body, 1))
    _ = d.read_field(data, out_tags, 3, ML_TEXT)
    _ = take_long(data, d.body)
    _ = take_long(data, d.body)
    _ = take_handle(data, d.refs, d.handle)
    read_linked_style(data, d, linked, base)
    _ = take_long(data, d.body)
    _ = take_long(data, d.body)
    _ = d.read_field(data, linked, 300, ML_TEXT)

    var count = take_long(data, d.body)
    if not _check_linked_count(d, count, 500, 10):
        return False
    var seen = 0
    for _ in range(count):
        if d.body.failed:
            return False
        var row_style = LinkedStyle()
        _ = take_long(data, d.body)  # row-style index
        read_linked_style(data, d, linked, row_style)
        var id = take_long(data, d.body)
        _ = take_long(data, d.body)  # row-style class
        _ = d.read_field(data, linked, 300, ML_TEXT)
        if id > 0 and id < 4:
            rows[id] = row_style^
            seen |= 1 << id

    if d.body.failed or d.body.pos != d.body.end or d.refs.failed or seen != 14:
        return False

    out_tags.add_number(
        70, 1 if (base.flags & FORMAT_MASK_DISABLE_TITLE) != 0 else 0
    )
    out_tags.add_number(71, 0)
    out_tags.add_real_unchecked(40, base.margins[1])
    out_tags.add_real_unchecked(41, base.margins[0])
    out_tags.add_number(280, 0)
    out_tags.add_number(281, 0)
    for i in range(3):
        var s = rows[row_order[i]].copy()
        var f = s.content.copy()
        out_tags.add_ref(
            7,
            f.style_handle if f.style_handle
            != 0 else base.content.style_handle,
        )
        out_tags.add_real_unchecked(140, f.height)
        out_tags.add_number(170, f.alignment)
        out_tags.add_number(62, f.color)
        out_tags.add_number(63, 7 if s.background == ACI_NONE else s.background)
        out_tags.add_number(283, 1 if s.background != ACI_NONE else 0)
        out_tags.add_number(90, f.kind)
        out_tags.add_number(91, f.unit)
        out_tags.add_text(1, f.format_text)
        for j in range(6):
            var found = -1
            for k in range(s.border_count):
                if (s.borders[k].edges & border_order[j]) != 0:
                    found = k
            out_tags.add_number(
                274 + j, s.borders[found].weight if found >= 0 else -2
            )
            out_tags.add_number(
                284 + j,
                (1 if s.borders[found].visible == 0 else 0) if found
                >= 0 else 1,
            )
            out_tags.add_number(
                64 + j, s.borders[found].color if found >= 0 else 0
            )
    return not out_tags.failed
