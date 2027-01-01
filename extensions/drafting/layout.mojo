# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""`AcDbLayout`, `AcDbViewport`, and named sheet `VIEW` decoders.

Preserves plot settings, paper limits/extents, layout tab ordering,
`AcadAnnoAV` annotation show-all metadata, viewport camera/clip/freeze
lists, and named view camera and animation metadata.
"""

from extensions.drafting.annotation import read_visualstyle_cmc
from extensions.drafting.dwg_objects import (
    BitCursor,
    ObjectRecord,
    take,
    take_bd,
    take_double,
    take_handle,
    take_long,
    take_short,
    take_text,
)
from extensions.drafting.dwg_stream import (
    ML_BIT,
    ML_LONG,
    ML_POINT,
    ML_REAL,
    ML_REF,
    ML_SHORT,
    ML_TEXT,
    MlDecoder,
    MlTags,
    object_prefix,
    record_strings,
    skip_xdata,
)

comptime RADIANS_TO_DEGREES = 57.29577951308232

# Sheet view extension XRecord kinds.
comptime VIEW_PAPER_INFO = 0
comptime VIEW_BITMAP = 1
comptime VIEW_INFO = 2
comptime VIEW_SCALE = 3
comptime VIEW_ANIMATION = 4
comptime VIEW_STATE_SCALE = 5


struct LayoutPayload(Copyable, Movable):
    """Decoded `AcDbLayout` object with plot and paper-setting tags."""

    var handle: Int
    var owner: Int
    var name: String
    var block_handle: Int
    var active_viewport: Int
    var shade_plot: Int
    var viewport_handles: List[Int]
    var plot_tags: MlTags
    var settings_tags: MlTags
    var thumbnail_tags: MlTags
    var anno_all_visible: Bool

    def __init__(out self):
        self.handle = 0
        self.owner = 0
        self.name = ""
        self.block_handle = 0
        self.active_viewport = 0
        self.shade_plot = 0
        self.viewport_handles = List[Int]()
        self.plot_tags = MlTags()
        self.settings_tags = MlTags()
        self.thumbnail_tags = MlTags()
        self.anno_all_visible = False


struct ViewportPayload(Copyable, Movable):
    """Decoded `AcDbViewport` entity tags, flags, and visual style link."""

    var tags: MlTags
    var flags: Int
    var visual_style: Int

    def __init__(out self):
        self.tags = MlTags()
        self.flags = 0
        self.visual_style = 0


struct NamedViewPayload(Copyable, Movable):
    """Decoded `AcDbViewTableRecord` metadata for model or paper space."""

    var handle: Int
    var owner: Int
    var name: String
    var is_paper: Bool
    var viewport_handle: Int
    var xdict_handle: Int
    var tags: MlTags

    def __init__(out self):
        self.handle = 0
        self.owner = 0
        self.name = ""
        self.is_paper = False
        self.viewport_handle = 0
        self.xdict_handle = 0
        self.tags = MlTags()


def _read_xy(
    data: List[UInt8],
    mut c: BitCursor,
    mut tags: MlTags,
    group: Int,
    raw_double: Bool,
):
    var x = take_double(data, c) if raw_double else take_bd(data, c)
    var y = take_double(data, c) if raw_double else take_bd(data, c)
    tags.add_real_unchecked(group, x)
    tags.add_real_unchecked(group + (10 if group < 20 else 1), y)


def decode_layout(
    data: List[UInt8], mut r: ObjectRecord, version: Int
) -> Optional[LayoutPayload]:
    """Decode an `AcDbLayout` record."""
    var strings = record_strings(data, r.body)
    if strings.failed:
        return None
    var layout = LayoutPayload()
    if not object_prefix(data, r, version, layout.owner):
        return None
    r.body.end = strings.pos
    var decoder = MlDecoder(r, strings, version)

    layout.handle = r.handle
    _ = decoder.read_field(data, layout.plot_tags, 1, ML_TEXT)
    _ = decoder.read_field(data, layout.plot_tags, 2, ML_TEXT)
    _ = decoder.read_field(data, layout.plot_tags, 4, ML_TEXT)
    _ = decoder.read_field(data, layout.plot_tags, 7, ML_TEXT)
    layout.name = take_text(data, decoder.strings)

    var flags = take_short(data, decoder.body)
    for g in range(40, 46):
        _ = decoder.read_field(data, layout.plot_tags, g, ML_REAL)
    _read_xy(data, decoder.body, layout.plot_tags, 46, False)
    var units = take_short(data, decoder.body)
    var rotation = take_short(data, decoder.body)
    var plot_type = take_short(data, decoder.body)
    _read_xy(data, decoder.body, layout.plot_tags, 48, False)
    _read_xy(data, decoder.body, layout.plot_tags, 140, False)
    _ = decoder.read_field(data, layout.plot_tags, 142, ML_REAL)
    _ = decoder.read_field(data, layout.plot_tags, 143, ML_REAL)
    layout.plot_tags.add_number(70, flags, ML_LONG)
    layout.plot_tags.add_number(72, units, ML_LONG)
    layout.plot_tags.add_number(73, rotation, ML_LONG)
    layout.plot_tags.add_number(74, plot_type, ML_LONG)
    _ = decoder.read_field(data, layout.plot_tags, 75, ML_SHORT)
    _ = decoder.read_field(data, layout.plot_tags, 147, ML_REAL)
    _read_xy(data, decoder.body, layout.plot_tags, 148, False)
    for g in range(76, 79):
        _ = decoder.read_field(data, layout.plot_tags, g, ML_SHORT)

    _ = take_handle(data, decoder.refs, decoder.handle)  # named plot view
    layout.shade_plot = take_handle(data, decoder.refs, decoder.handle)

    var tab_order = take_short(data, decoder.body)
    _ = decoder.read_field(data, layout.settings_tags, 70, ML_SHORT)
    layout.settings_tags.add_number(71, tab_order, ML_LONG)
    _ = decoder.read_field(data, layout.settings_tags, 12, ML_POINT)
    _read_xy(data, decoder.body, layout.settings_tags, 10, True)
    _read_xy(data, decoder.body, layout.settings_tags, 11, True)
    _ = decoder.read_field(data, layout.settings_tags, 13, ML_POINT)
    _ = decoder.read_field(data, layout.settings_tags, 16, ML_POINT)
    _ = decoder.read_field(data, layout.settings_tags, 17, ML_POINT)
    _ = decoder.read_field(data, layout.settings_tags, 146, ML_REAL)
    _ = decoder.read_field(data, layout.settings_tags, 76, ML_SHORT)
    _ = decoder.read_field(data, layout.settings_tags, 14, ML_POINT)
    _ = decoder.read_field(data, layout.settings_tags, 15, ML_POINT)

    var vp_count = take_long(data, decoder.body)
    layout.block_handle = take_handle(data, decoder.refs, decoder.handle)
    layout.active_viewport = take_handle(data, decoder.refs, decoder.handle)
    _ = take_handle(data, decoder.refs, decoder.handle)  # base UCS
    _ = take_handle(data, decoder.refs, decoder.handle)  # named UCS

    if (
        decoder.body.failed
        or decoder.refs.failed
        or decoder.strings.failed
        or layout.name.byte_length() == 0
        or layout.block_handle == 0
        or vp_count > 10000
        or vp_count > (decoder.refs.end - decoder.refs.pos) // 8
    ):
        return None
    for _ in range(vp_count):
        layout.viewport_handles.append(
            take_handle(data, decoder.refs, decoder.handle)
        )
    if decoder.refs.failed:
        return None
    return layout^


def decode_viewport_payload(
    data: List[UInt8], mut r: ObjectRecord, version: Int
) -> Optional[ViewportPayload]:
    """Decode the entity body of an `AcDbViewport`."""
    var strings = record_strings(data, r.body)
    if strings.failed:
        return None
    r.body.end = strings.pos
    var decoder = MlDecoder(r, strings, version)
    var out = ViewportPayload()
    var tags = MlTags()

    _ = decoder.read_field(data, tags, 10, ML_POINT)
    _ = decoder.read_field(data, tags, 40, ML_REAL)
    _ = decoder.read_field(data, tags, 41, ML_REAL)
    _ = decoder.read_field(data, tags, 17, ML_POINT)
    _ = decoder.read_field(data, tags, 16, ML_POINT)
    tags.add_real_unchecked(
        51, take_bd(data, decoder.body) * RADIANS_TO_DEGREES
    )
    _ = decoder.read_field(data, tags, 45, ML_REAL)
    for g in range(42, 45):
        _ = decoder.read_field(data, tags, g, ML_REAL)
    tags.add_real_unchecked(
        50, take_bd(data, decoder.body) * RADIANS_TO_DEGREES
    )
    for g in range(12, 16):
        _read_xy(data, decoder.body, tags, g, True)
    _ = decoder.read_field(data, tags, 72, ML_SHORT)
    _ = decoder.read_field(data, tags, 61, ML_SHORT)
    var frozen_count = take_long(data, decoder.body)
    out.flags = take_long(data, decoder.body)
    _ = decoder.read_field(data, tags, 1, ML_TEXT)
    tags.add_number(281, take(data, decoder.body, 8), ML_LONG)
    _ = decoder.read_field(data, tags, 74, ML_BIT)
    _ = decoder.read_field(data, tags, 71, ML_BIT)
    for g in range(110, 113):
        _ = decoder.read_field(data, tags, g, ML_POINT)
    _ = decoder.read_field(data, tags, 146, ML_REAL)
    _ = decoder.read_field(data, tags, 79, ML_SHORT)
    _ = decoder.read_field(data, tags, 170, ML_SHORT)
    _ = decoder.read_field(data, tags, 292, ML_BIT)
    tags.add_number(282, take(data, decoder.body, 8), ML_LONG)
    _ = decoder.read_field(data, tags, 141, ML_REAL)
    _ = decoder.read_field(data, tags, 142, ML_REAL)
    var _rgb = 0
    tags.add_number(63, decoder.read_color(data, _rgb), ML_LONG)

    if (
        decoder.body.failed
        or frozen_count > (decoder.refs.end - decoder.refs.pos) // 8
    ):
        return None
    for _ in range(frozen_count):
        _ = decoder.read_field(data, tags, 331, ML_REF)
    var clip = take_handle(data, decoder.refs, decoder.handle)
    if clip != 0:
        tags.add_ref(340, clip)
    if decoder.refs.end - decoder.refs.pos >= 32:
        _ = take_handle(data, decoder.refs, decoder.handle)  # named UCS
        _ = take_handle(data, decoder.refs, decoder.handle)  # base UCS
        _ = take_handle(data, decoder.refs, decoder.handle)  # background
        var vs = take_handle(data, decoder.refs, decoder.handle)
        if not decoder.refs.failed:
            out.visual_style = vs
    if decoder.refs.failed:
        return None
    out.tags = tags^
    return out^


def validate_sheet_view_xrecord(
    tags: MlTags,
    field_kind: Int,
    layout_handle: Int,
    valid_scales: List[Int],
) -> Bool:
    """Validate the tag schema of a sheet view extension XRecord."""
    if len(tags.items) < 3:
        return False
    if field_kind == VIEW_BITMAP:
        for i in range(2, len(tags.items)):  # pragma: no branch
            if tags.items[i].group != 310:
                return False
        return True
    if field_kind == VIEW_SCALE or field_kind == VIEW_STATE_SCALE:
        var expected = 340 if field_kind == VIEW_SCALE else 330
        if len(tags.items) != 3 or tags.items[2].group != expected:
            return False
        var target = tags.items[2].target
        for i in range(len(valid_scales)):
            if valid_scales[i] == target:
                return True
        return False
    if field_kind == VIEW_ANIMATION:
        if len(tags.items) != 21 or tags.items[2].group != 96:
            return False
        for i in range(5):
            if tags.items[3 + i].group != 91 + i:
                return False
        for i in range(13):
            if tags.items[8 + i].group != 41 + i:
                return False
        return True
    return (
        len(tags.items) == 6
        and tags.items[2].group == 300
        and tags.items[3].group == (302 if field_kind == VIEW_INFO else 292)
        and tags.items[4].group == 330
        and tags.items[4].target == layout_handle
        and tags.items[5].group == 294
    )


def _add_vector_bd(
    data: List[UInt8], mut body: BitCursor, mut tags: MlTags, base_group: Int
):
    for i in range(3):
        tags.add_real_unchecked(base_group + i * 10, take_bd(data, body))


def decode_named_view(
    data: List[UInt8],
    mut r: ObjectRecord,
    version: Int,
    viewport_handle: Int,
    model_table: Int,
    mut out_tags: MlTags,
) -> Bool:
    """Decode a named `VIEW` table record (model-space or paper-space sheet view).
    """
    var paper = 1 if viewport_handle != 0 else 0
    var strings = record_strings(data, r.body)
    if strings.failed:
        return False
    var c = r.body
    c.end = strings.pos
    if (
        not skip_xdata(data, c)
        or take_long(data, c) != paper
        or take(data, c, 1) != 0
    ):
        return False
    if version >= 2013:
        _ = take(data, c, 1)  # external data-store flag
    if take_short(data, c) != 0:
        return False
    var table = take_handle(data, r.refs, r.handle)
    if table == 0:
        return False
    if paper != 0:
        if take_handle(data, r.refs, r.handle) != viewport_handle:
            return False
    elif model_table != 0 and table != model_table:
        return False
    var dict_handle = take_handle(data, r.refs, r.handle)
    if dict_handle == 0 or take_handle(data, r.refs, r.handle) != 0:
        return False

    out_tags.add_mark(102, "{ACAD_XDICTIONARY")
    out_tags.add_ref(360, dict_handle)
    out_tags.add_mark(102, "}")
    if paper != 0:
        out_tags.add_mark(102, "{ACAD_REACTORS")
        out_tags.add_ref(330, viewport_handle)
        out_tags.add_mark(102, "}")
    out_tags.add_ref(330, table)
    out_tags.add_mark(100, "AcDbSymbolTableRecord")
    out_tags.add_mark(100, "AcDbViewTableRecord")
    var name = take_text(data, strings)
    if name.byte_length() == 0 or strings.pos != strings.end:
        return False
    out_tags.add_text(2, name)
    out_tags.add_number(70, paper)

    var height = take_bd(data, c)
    var width = take_bd(data, c)
    if height <= 0.0 or width <= 0.0:
        return False
    out_tags.add_real_unchecked(40, height)
    out_tags.add_real_unchecked(10, take_double(data, c))
    out_tags.add_real_unchecked(20, take_double(data, c))
    out_tags.add_real_unchecked(41, width)
    _add_vector_bd(data, c, out_tags, 12)  # target precedes direction
    _add_vector_bd(data, c, out_tags, 11)
    var rad_to_deg = 180.0 / 3.141592653589793
    out_tags.add_real_unchecked(50, take_bd(data, c) * rad_to_deg)
    out_tags.add_real_unchecked(42, take_bd(data, c))
    out_tags.add_real_unchecked(43, take_bd(data, c))
    out_tags.add_real_unchecked(44, take_bd(data, c))
    if take(data, c, 4) != 1:
        return False
    out_tags.add_number(71, 0)
    out_tags.add_number(281, take(data, c, 8))
    _ = take(data, c, 9)  # default lighting and lighting type
    _ = take_bd(data, c)
    _ = take_bd(data, c)
    _ = take_short(data, c)  # ambient color index
    _ = take_long(data, c)
    if (
        take(data, c, 8) != 0
        or take(data, c, 1) != paper
        or take(data, c, 1) == 0
    ):
        return False
    out_tags.add_number(72, 1)
    _add_vector_bd(data, c, out_tags, 110)
    _add_vector_bd(data, c, out_tags, 111)
    _add_vector_bd(data, c, out_tags, 112)
    out_tags.add_real_unchecked(146, take_bd(data, c))
    out_tags.add_number(79, take_short(data, c))
    out_tags.add_number(73, take(data, c, 1))
    if take_handle(data, r.refs, r.handle) != 0:
        return False
    var visual_style = take_handle(data, r.refs, r.handle)
    if visual_style != 0:
        out_tags.add_ref(348, visual_style)
    for _ in range(4):
        if take_handle(data, r.refs, r.handle) != 0:
            return False
    return (
        not c.failed
        and c.pos == c.end
        and not r.refs.failed
        and (r.refs.end - r.refs.pos) < 8
    )


def decode_vport_record(
    data: List[UInt8],
    mut r: ObjectRecord,
    version: Int,
    table_handle: Int,
    mut out_tags: MlTags,
) -> Bool:
    """Decode one `VPORT` table record with camera, grid, snap, UCS, and ambient lighting.
    """
    var strings = record_strings(data, r.body)
    if strings.failed:
        return False
    var c = r.body
    c.end = strings.pos
    if not skip_xdata(data, c):
        return False
    var reacts = take_long(data, c)
    var missing = take(data, c, 1)
    if version >= 2013:
        _ = take(data, c, 1)
    if c.failed or reacts != 0 or take_short(data, c) != 0:
        return False
    if take_handle(data, r.refs, r.handle) != table_handle:
        return False
    if missing == 0:
        _ = take_handle(data, r.refs, r.handle)
    if r.refs.failed or take_handle(data, r.refs, r.handle) != 0:
        return False
    var name = take_text(data, strings)
    if name.byte_length() == 0:
        return False

    var vh = take_bd(data, c)
    var vw = take_bd(data, c)
    var cx = take_double(data, c)
    var cy = take_double(data, c)
    var tgt_x = take_bd(data, c)
    var tgt_y = take_bd(data, c)
    var tgt_z = take_bd(data, c)
    var dir_x = take_bd(data, c)
    var dir_y = take_bd(data, c)
    var dir_z = take_bd(data, c)
    var twist = take_bd(data, c)
    var lens = take_bd(data, c)
    var fc = take_bd(data, c)
    var bc = take_bd(data, c)
    var vmode = take(data, c, 4)
    var rmode = take(data, c, 8)
    var use_dl = take(data, c, 1)
    var dl_type = take(data, c, 8)
    var bright = take_bd(data, c)
    var contrast = take_bd(data, c)
    var amb = MlTags()
    if c.failed or not read_visualstyle_cmc(data, c, strings, amb, 63, 421):
        return False

    var llx = take_double(data, c)
    var lly = take_double(data, c)
    var urx = take_double(data, c)
    var ury = take_double(data, c)
    var vfollow = take(data, c, 1)
    var czoom = take_short(data, c)
    var fzoom = take(data, c, 1)
    var ucsi_on = take(data, c, 1)
    var ucsi_orig = take(data, c, 1)
    var grid_on = take(data, c, 1)
    var gx = take_double(data, c)
    var gy = take_double(data, c)
    var snap_on = take(data, c, 1)
    var snap_style = take(data, c, 1)
    var snap_iso = take_short(data, c)
    var snap_ang = take_bd(data, c)
    var sbx = take_double(data, c)
    var sby = take_double(data, c)
    var ssx = take_double(data, c)
    var ssy = take_double(data, c)
    _ = take(data, c, 1)
    var ucs_per_vp = take(data, c, 1)
    var ucs_ox = take_bd(data, c)
    var ucs_oy = take_bd(data, c)
    var ucs_oz = take_bd(data, c)
    var ucs_xx = take_bd(data, c)
    var ucs_xy = take_bd(data, c)
    var ucs_xz = take_bd(data, c)
    var ucs_yx = take_bd(data, c)
    var ucs_yy = take_bd(data, c)
    var ucs_yz = take_bd(data, c)
    var ucs_elev = take_bd(data, c)
    var ucs_ortho = take_short(data, c)
    var grid_flags = take_short(data, c)
    var grid_major = take_short(data, c)
    var bg = take_handle(data, r.refs, r.handle)
    var vs = take_handle(data, r.refs, r.handle)
    var sun = take_handle(data, r.refs, r.handle)
    var named_ucs = take_handle(data, r.refs, r.handle)
    var base_ucs = take_handle(data, r.refs, r.handle)
    if (
        c.failed
        or c.pos != c.end
        or strings.pos != strings.end
        or r.refs.failed
        or (r.refs.end - r.refs.pos) >= 8
        or vh <= 0.0
        or vw <= 0.0
        or bg != 0
        or sun != 0
        or named_ucs != 0
        or base_ucs != 0
    ):
        return False

    var dxf_71 = (
        (1 if (vmode & 8) != 0 else 0)
        | (2 if (vmode & 4) != 0 else 0)
        | (4 if (vmode & 2) != 0 else 0)
        | (8 if vfollow != 0 else 0)
        | (0 if (vmode & 1) != 0 else 16)
    )
    var rad_to_deg = 180.0 / 3.141592653589793
    out_tags.add_ref(330, table_handle)
    out_tags.add_mark(100, "AcDbSymbolTableRecord")
    out_tags.add_mark(100, "AcDbViewportTableRecord")
    out_tags.add_text(2, name)
    out_tags.add_number(70, 0)
    out_tags.add_real_unchecked(10, llx)
    out_tags.add_real_unchecked(20, lly)
    out_tags.add_real_unchecked(11, urx)
    out_tags.add_real_unchecked(21, ury)
    out_tags.add_real_unchecked(12, cx)
    out_tags.add_real_unchecked(22, cy)
    out_tags.add_real_unchecked(13, sbx)
    out_tags.add_real_unchecked(23, sby)
    out_tags.add_real_unchecked(14, ssx)
    out_tags.add_real_unchecked(24, ssy)
    out_tags.add_real_unchecked(15, gx)
    out_tags.add_real_unchecked(25, gy)
    out_tags.add_real_unchecked(16, dir_x)
    out_tags.add_real_unchecked(26, dir_y)
    out_tags.add_real_unchecked(36, dir_z)
    out_tags.add_real_unchecked(17, tgt_x)
    out_tags.add_real_unchecked(27, tgt_y)
    out_tags.add_real_unchecked(37, tgt_z)
    out_tags.add_real_unchecked(40, vh)
    out_tags.add_real_unchecked(41, vw / vh)
    out_tags.add_real_unchecked(42, lens)
    out_tags.add_real_unchecked(43, fc)
    out_tags.add_real_unchecked(44, bc)
    out_tags.add_real_unchecked(50, snap_ang * rad_to_deg)
    out_tags.add_real_unchecked(51, twist * rad_to_deg)
    out_tags.add_number(71, dxf_71)
    out_tags.add_number(72, czoom)
    out_tags.add_number(73, fzoom)
    out_tags.add_number(74, ucsi_on | (ucsi_orig << 1))
    out_tags.add_number(75, snap_on)
    out_tags.add_number(76, grid_on)
    out_tags.add_number(77, snap_style)
    out_tags.add_number(78, snap_iso)
    out_tags.add_number(281, rmode)
    out_tags.add_number(65, ucs_per_vp)
    if ucs_per_vp != 0:
        out_tags.add_real_unchecked(110, ucs_ox)
        out_tags.add_real_unchecked(120, ucs_oy)
        out_tags.add_real_unchecked(130, ucs_oz)
        out_tags.add_real_unchecked(111, ucs_xx)
        out_tags.add_real_unchecked(121, ucs_xy)
        out_tags.add_real_unchecked(131, ucs_xz)
        out_tags.add_real_unchecked(112, ucs_yx)
        out_tags.add_real_unchecked(122, ucs_yy)
        out_tags.add_real_unchecked(132, ucs_yz)
        out_tags.add_number(79, ucs_ortho)
        out_tags.add_real_unchecked(146, ucs_elev)
    if vs != 0:
        out_tags.add_ref(348, vs)
    out_tags.add_number(60, grid_flags)
    out_tags.add_number(61, grid_major)
    out_tags.add_number(292, use_dl)
    out_tags.add_number(282, dl_type)
    out_tags.add_real_unchecked(141, bright)
    out_tags.add_real_unchecked(142, contrast)
    for i in range(len(amb.items)):  # pragma: no branch
        out_tags.add_number(amb.items[i].group, amb.items[i].number)
    return True


def validate_layer_state_xrecord(tags: MlTags) -> Bool:
    """Validate a `LAYERSTATES` XRecord schema and reject duplicate layer handles.
    """
    var prefix_groups: List[Int] = [91, 301, 290, 302]
    var row_groups: List[Int] = [330, 90, 62, 370, 331, 1, 440]
    if len(tags.items) < 13:
        return False
    for i in range(4):
        if tags.items[2 + i].group != prefix_groups[i]:
            return False
    var seen = List[Int]()
    var i = 6
    while i < len(tags.items):
        if len(tags.items) - i < 7:
            return False
        for j in range(7):
            if tags.items[i + j].group != row_groups[j]:
                return False
        var layer_handle = tags.items[i].target
        for k in range(len(seen)):
            if seen[k] == layer_handle:
                return False
        seen.append(layer_handle)
        i += 7
        if i < len(tags.items) and tags.items[i].group == 92:
            i += 1
            if i < len(tags.items) and tags.items[i].group == 300:
                i += 1
    return True
