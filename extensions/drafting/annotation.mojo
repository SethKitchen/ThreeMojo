# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Annotation scaling markers, layout Show All flags, and context storage.

Detects `AcadAnnotative` entity markers and `AcadAnnoAV` paper-space layout
Show All flags from object record prefixes, validates owned annotation
object headers, and stores decoded scale, dictionary, variable, and context
records with transactional rollback support.
"""

from extensions.drafting.dwg_objects import (
    BitCursor,
    ObjectRecord,
    take,
    take_bd,
    take_handle,
    take_le,
    take_long,
    take_short,
    take_text,
)
from extensions.drafting.dwg_stream import MlTags, record_strings, skip_xdata

# Annotation marker states.
comptime ANNO_MARKER_ABSENT = 0
comptime ANNO_MARKER_OFF = 1
comptime ANNO_MARKER_ON = 2

# Stored annotation object categories.
comptime ANNO_SCALE = 0
comptime ANNO_TEXT_CTX = 1
comptime ANNO_MTEXT_CTX = 2
comptime ANNO_MLEADER_CTX = 3
comptime ANNO_DIM_CTX = 4
comptime ANNO_DICT = 5
comptime ANNO_DICTVAR = 6
comptime ANNO_XRECORD = 7
comptime ANNO_VIEW = 8
comptime ANNO_VPORT = 9
comptime ANNO_GROUP = 10
comptime ANNO_VISUALSTYLE = 11
comptime ANNO_DETAILVIEWSTYLE = 12
comptime ANNO_SECTIONVIEWSTYLE = 13
comptime ANNO_PERSSUBENT = 14
comptime ANNO_ASSOCPERSSUBENT = 15


struct AnnotationObject(Copyable, Movable):
    """One committed annotation-related object or context record."""

    var handle: Int
    var owner: Int
    var kind: Int
    var owner_reacts: Bool
    var tags: MlTags
    var thumbnail: MlTags
    var xdict: Int

    def __init__(
        out self,
        handle: Int,
        owner: Int,
        kind: Int,
        owner_reacts: Bool,
        tags: MlTags,
        xdict: Int = 0,
    ):
        self.handle = handle
        self.owner = owner
        self.kind = kind
        self.owner_reacts = owner_reacts
        self.tags = tags.copy()
        self.thumbnail = MlTags()
        self.xdict = xdict


struct AnnotationStore(Copyable, Movable):
    """Transactional container of decoded annotation scale and context objects.
    """

    var objects: List[AnnotationObject]
    var scale_appid: Int
    var layout_anno_appid: Int
    var scale_list_dict: Int
    var variable_dict: Int
    var recompose_data: Int

    def __init__(out self):
        self.objects = List[AnnotationObject]()
        self.scale_appid = 0
        self.layout_anno_appid = 0
        self.scale_list_dict = 0
        self.variable_dict = 0
        self.recompose_data = 0

    def checkpoint(self) -> Int:
        """Return the current object count for later rollback."""
        return len(self.objects)

    def rollback(mut self, checkpoint: Int):
        """Discard objects appended after `checkpoint`."""
        while len(self.objects) > checkpoint:
            _ = self.objects.pop()

    def has_scale(self, handle: Int) -> Bool:
        """Return True if a scale record with `handle` is stored."""
        if handle == 0:
            return False
        for i in range(len(self.objects)):
            if (
                self.objects[i].kind == ANNO_SCALE
                and self.objects[i].handle == handle
            ):
                return True
        return False

    def commit(
        mut self,
        r: ObjectRecord,
        owner: Int,
        owner_reacts: Bool,
        kind: Int,
        tags: MlTags,
        xdict: Int = 0,
    ) -> Bool:
        """Validate that `r` was completely read and append it to the store."""
        if (
            tags.failed
            or r.body.failed
            or r.refs.failed
            or r.body.pos != r.body.end
            or r.refs.end - r.refs.pos >= 8
        ):
            return False
        self.objects.append(
            AnnotationObject(r.handle, owner, kind, owner_reacts, tags, xdict)
        )
        return True


def check_annotation_prefix(
    data: List[UInt8],
    mut r: ObjectRecord,
    version: Int,
    expected_owner: Int,
    mut owner_reacts: Bool,
) -> Bool:
    """Validate an annotation object's ownership prefix and optional owner reactor.
    """
    if not skip_xdata(data, r.body):
        return False
    var reactor_count = take_long(data, r.body)
    var no_xdict = take(data, r.body, 1)
    if version >= 2013:
        _ = take(data, r.body, 1)
    if r.body.failed or reactor_count > 1:
        return False
    if take_handle(data, r.refs, r.handle) != expected_owner:
        return False
    owner_reacts = reactor_count != 0
    if (
        reactor_count != 0
        and take_handle(data, r.refs, r.handle) != expected_owner
    ):
        return False
    if no_xdict == 0 and take_handle(data, r.refs, r.handle) != 0:
        return False
    return not r.refs.failed


def layout_anno_all_visible(
    data: List[UInt8], prefix_start: BitCursor, layout_anno_appid: Int
) -> Bool:
    """Return True when layout EED carries `AcadAnnoAV` with `1070 = 1`.

    Rejects duplicate or malformed `AcadAnnoAV` chunks.
    """
    if layout_anno_appid == 0:
        return False
    var prefix = prefix_start
    var found = False
    while not prefix.failed:
        var size = take_short(data, prefix)
        if prefix.failed:
            return False
        if size == 0:
            return found
        var app_handle = take_handle(data, prefix, 0)
        if prefix.failed or size > (prefix.end - prefix.pos) // 8:
            return False
        var chunk = prefix
        chunk.end = prefix.pos + size * 8
        prefix.pos += size * 8
        if app_handle != layout_anno_appid:
            continue
        if found or size != 3:
            return False
        if take(data, chunk, 8) != 70 or take_le(data, chunk, 2) != 1:
            return False
        found = True
    return False


def read_annotative_marker(
    data: List[UInt8], prefix_start: BitCursor, anno_appid: Int
) -> Int:
    """Return `ANNO_MARKER_ON`, `ANNO_MARKER_OFF`, or `ANNO_MARKER_ABSENT`."""
    if anno_appid == 0:
        return ANNO_MARKER_ABSENT
    var prefix = prefix_start
    var label = "AnnotativeData"
    var label_bytes = label.as_bytes()
    while not prefix.failed:
        var size = take_short(data, prefix)
        if size == 0:
            break
        var app_handle = take_handle(data, prefix, 0)
        if prefix.failed or size > (prefix.end - prefix.pos) // 8:
            break
        var chunk = prefix
        chunk.end = prefix.pos + size * 8
        prefix.pos += size * 8
        if app_handle != anno_appid:
            continue
        if take(data, chunk, 8) != 0:
            return ANNO_MARKER_ABSENT
        var n = take_le(data, chunk, 2)
        if n != len(label_bytes) or n * 16 > chunk.end - chunk.pos:
            return ANNO_MARKER_ABSENT
        for i in range(n):  # pragma: no branch
            if take_le(data, chunk, 2) != Int(label_bytes[i]):
                return ANNO_MARKER_ABSENT
        # Expect opening brace (code 2, '{'), version (code 70, 1), flag (code 70, 0/1), closing brace.
        if (
            take(data, chunk, 8) != 2
            or take(data, chunk, 8) != ord("{")
            or take(data, chunk, 8) != 70
            or take_le(data, chunk, 2) != 1
            or take(data, chunk, 8) != 70
        ):
            return ANNO_MARKER_ABSENT
        var enabled = take_le(data, chunk, 2)
        if (
            enabled > 1
            or take(data, chunk, 8) != 2
            or take(data, chunk, 8) != ord("}")
            or chunk.pos != chunk.end
        ):
            return ANNO_MARKER_ABSENT
        return ANNO_MARKER_ON if enabled == 1 else ANNO_MARKER_OFF
    return ANNO_MARKER_ABSENT


def visualstyle_rgb_aci(rgb: Int) -> Int:
    """Map a 24-bit RGB color to the closest palette DXF Color Index (ACI)."""
    var palette_rgb: List[Int] = [
        0xFF0000,
        0xFFFF00,
        0x00FF00,
        0x00FFFF,
        0x0000FF,
        0xFF00FF,
        0xFFFFFF,
        0x808080,
        0xC0C0C0,
        0x787878,
        0x000000,
        0x333333,
        0x5B5B5B,
        0x848484,
        0xADADAD,
        0xD6D6D6,
    ]
    var palette_aci: List[Int] = [
        1,
        2,
        3,
        4,
        5,
        6,
        7,
        8,
        9,
        8,
        18,
        250,
        251,
        252,
        253,
        254,
    ]
    var r = (rgb >> 16) & 0xFF
    var g = (rgb >> 8) & 0xFF
    var b = rgb & 0xFF
    var best = 7
    var best_dist = 0x7FFFFFFF
    for i in range(len(palette_rgb)):  # pragma: no branch
        var pr = (palette_rgb[i] >> 16) & 0xFF
        var pg = (palette_rgb[i] >> 8) & 0xFF
        var pb = palette_rgb[i] & 0xFF
        var dr = r - pr
        var dg = g - pg
        var db = b - pb
        var dist = dr * dr + dg * dg + db * db
        if dist < best_dist:
            best_dist = dist
            best = palette_aci[i]
    return best


def read_visualstyle_cmc(
    data: List[UInt8],
    mut body: BitCursor,
    mut strings: BitCursor,
    mut tags: MlTags,
    aci_group: Int,
    rgb_group: Int,
) -> Bool:
    """Decode a color entity (`CMC`) into ACI and optional true-color DXF tags.
    """
    _ = take_short(data, body)  # legacy index
    var rgb = take_long(data, body)
    var byte = take(data, body, 8)
    if body.failed or (byte & ~3) != 0:
        return False
    if (byte & 1) != 0:
        var s = take_text(data, strings)
        if strings.failed or s.byte_length() == 0:
            return False
    if (byte & 2) != 0:
        var s = take_text(data, strings)
        if strings.failed or s.byte_length() == 0:
            return False
    var method = (rgb >> 24) & 0xFF
    if method == 0xC0:
        tags.add_number(aci_group, 256)
    elif method == 0xC1:
        tags.add_number(aci_group, 0)
    elif method == 0xC8:
        tags.add_number(aci_group, 257)
    elif method == 0xC3:
        tags.add_number(aci_group, rgb & 0xFF)
    elif method == 0xC2:
        var color_rgb = rgb & 0xFFFFFF
        tags.add_number(aci_group, visualstyle_rgb_aci(color_rgb))
        tags.add_number(rgb_group, color_rgb)
    else:
        return False
    return True


def validate_viewport_scale_xrecord(
    tags: MlTags, valid_scales: List[Int]
) -> Int:
    """Validate a viewport annotation-scale XRecord and return its scale handle (0 if invalid).
    """
    if (
        len(tags.items) != 4
        or tags.items[2].group != 90
        or tags.items[2].number != 1
        or tags.items[3].group != 340
    ):
        return 0
    var scale_handle = tags.items[3].target
    for i in range(len(valid_scales)):
        if valid_scales[i] == scale_handle:
            return scale_handle
    return 0


def read_visualstyle(
    data: List[UInt8],
    mut r: ObjectRecord,
    dwg_version: Int,
    expected_owner: Int,
    mut out_tags: MlTags,
) -> Bool:
    """Decode an `AcDbVisualStyle` record for R2007, R2010, and R2013+ layouts.
    """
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
    var r2010_groups: List[Int] = [
        71,
        72,
        73,
        90,
        40,
        41,
        63,
        74,
        91,
        64,
        65,
        75,
        175,
        42,
        92,
        66,
        43,
        76,
        77,
        78,
        67,
        79,
        170,
        171,
        290,
        93,
        44,
        173,
    ]
    var strings = record_strings(data, r.body)
    if strings.failed:
        return False
    var c = r.body
    c.end = strings.pos
    if not skip_xdata(data, c):
        return False
    var reacts = take_long(data, c)
    var missing = take(data, c, 1)
    if dwg_version >= 2013:
        _ = take(data, c, 1)
    if (
        c.failed
        or reacts > 1
        or take_handle(data, r.refs, r.handle) != expected_owner
    ):
        return False
    if reacts != 0 and take_handle(data, r.refs, r.handle) != expected_owner:
        return False
    if missing == 0:
        var xdict = take_handle(data, r.refs, r.handle)
        if dwg_version >= 2013 and xdict != 0:
            return False
    if r.refs.failed:
        return False

    out_tags.add_mark(100, "AcDbVisualStyle")
    var desc = take_text(data, strings)
    if strings.failed:
        return False
    out_tags.add_text(2, desc)

    if dwg_version >= 2010:
        var prop_count = 58 if dwg_version >= 2013 else 28
        var vtype = take_short(data, c)
        var ver_flag = take_short(data, c)
        var internal = take(data, c, 1)
        if c.failed or ver_flag != 2:
            return False
        out_tags.add_number(70, vtype)
        out_tags.add_number(177, 3 if dwg_version >= 2013 else 2)
        out_tags.add_number(291, internal)
        if dwg_version >= 2013:
            out_tags.add_number(70, prop_count)
        for i in range(prop_count):  # pragma: no branch
            var kind = schema[i]
            var group = r2010_groups[i] if dwg_version < 2013 else (
                90 if kind
                == 0 else (
                    40 if kind
                    == 1 else (62 if kind == 2 else (290 if kind == 3 else 1))
                )
            )
            var rgb_group = 420 if dwg_version >= 2013 else (420 + (group - 62))
            if kind == 0:
                out_tags.add_number(group, take_long(data, c))
            elif kind == 1:
                out_tags.add_real_unchecked(group, take_bd(data, c))
            elif kind == 2:
                if not read_visualstyle_cmc(
                    data, c, strings, out_tags, group, rgb_group
                ):
                    return False
            elif kind == 3:
                out_tags.add_number(group, take(data, c, 1))
            else:
                var txt = take_text(data, strings)
                if strings.failed:
                    return False
                out_tags.add_text(group, txt)
            var op = take_long(data, c)
            if c.failed or op > 2:
                return False
            out_tags.add_number(176, op)
    else:
        var vtype = take_long(data, c)
        var f_lm = take_long(data, c)
        var f_lq = take_long(data, c)
        var f_cm = take_long(data, c)
        var f_opac = take_bd(data, c)
        var f_spec = take_bd(data, c)
        var mono = MlTags()
        if not read_visualstyle_cmc(data, c, strings, mono, 63, 421):
            return False
        var f_mod = take_long(data, c)
        var e_model = take_long(data, c)
        var e_style = take_long(data, c)
        var c64 = MlTags()
        var c65 = MlTags()
        if not read_visualstyle_cmc(
            data, c, strings, c64, 64, 422
        ) or not read_visualstyle_cmc(data, c, strings, c65, 65, 423):
            return False
        var e_obs_lt = take_short(data, c)
        var e_crease = take_bd(data, c)
        var e_mod = take_long(data, c)
        var c66 = MlTags()
        if not read_visualstyle_cmc(data, c, strings, c66, 66, 424):
            return False
        var e_opac = take_bd(data, c)
        var e_width = take_short(data, c)
        var e_over = take_short(data, c)
        var e_jit = take_short(data, c)
        var c67 = MlTags()
        if not read_visualstyle_cmc(data, c, strings, c67, 67, 425):
            return False
        var e_sil_w = take_short(data, c)
        var e_halo = take(data, c, 8)
        var e_iso = take_long(data, c)
        var e_hide = take(data, c, 1)
        var e_apply = take_long(data, c)
        var e_int_lt = take_short(data, c)
        var d_style = take_long(data, c)
        var d_bright = Float64(take_long(data, c))
        var d_shadow = take_short(data, c)
        var prec = take_bd(data, c)
        var internal = take(data, c, 1)
        out_tags.add_number(70, vtype)
        out_tags.add_number(71, f_lm)
        out_tags.add_number(72, f_lq)
        out_tags.add_number(73, f_cm)
        out_tags.add_number(90, f_mod)
        out_tags.add_real_unchecked(40, f_opac)
        out_tags.add_real_unchecked(41, f_spec)
        out_tags.add_number(62, 5)
        for i in range(len(mono.items)):  # pragma: no branch
            out_tags.add_number(mono.items[i].group, mono.items[i].number)
        out_tags.add_number(74, e_model)
        out_tags.add_number(91, e_style)
        for i in range(len(c64.items)):  # pragma: no branch
            out_tags.add_number(c64.items[i].group, c64.items[i].number)
        for i in range(len(c65.items)):  # pragma: no branch
            out_tags.add_number(c65.items[i].group, c65.items[i].number)
        out_tags.add_number(75, e_obs_lt)
        out_tags.add_number(175, e_int_lt)
        out_tags.add_real_unchecked(42, e_crease)
        out_tags.add_number(92, e_mod)
        for i in range(len(c66.items)):  # pragma: no branch
            out_tags.add_number(c66.items[i].group, c66.items[i].number)
        out_tags.add_real_unchecked(43, e_opac)
        out_tags.add_number(76, e_width)
        out_tags.add_number(77, e_over)
        out_tags.add_number(78, e_jit)
        for i in range(len(c67.items)):  # pragma: no branch
            out_tags.add_number(c67.items[i].group, c67.items[i].number)
        out_tags.add_number(79, e_sil_w)
        out_tags.add_number(170, e_halo)
        out_tags.add_number(171, e_iso)
        out_tags.add_number(290, e_hide)
        out_tags.add_number(174, e_apply)
        out_tags.add_number(93, d_style)
        out_tags.add_real_unchecked(44, d_bright)
        out_tags.add_number(173, d_shadow)
        out_tags.add_number(291, internal)
        out_tags.add_real_unchecked(45, prec)

    return (
        not c.failed
        and c.pos == c.end
        and not strings.failed
        and strings.pos == strings.end
        and not r.refs.failed
        and (r.refs.end - r.refs.pos) < 8
    )


def decode_group_record(
    data: List[UInt8],
    mut r: ObjectRecord,
    dwg_version: Int,
    expected_owner: Int,
    mut out_tags: MlTags,
    mut members_out: List[Int],
) -> Bool:
    """Decode an `AcDbGroup` record, rejecting duplicate member handles."""
    var strings = record_strings(data, r.body)
    var has_strings = not strings.failed
    if has_strings:
        r.body.end = strings.pos
    else:
        if r.body.pos >= r.body.end:
            return False
        r.body.end -= 1
    var reacts = False
    if not check_annotation_prefix(
        data, r, dwg_version, expected_owner, reacts
    ):
        return False
    var unnamed = take_short(data, r.body)
    var selectable = take_short(data, r.body)
    var count = take_long(data, r.body)
    if (
        r.body.failed
        or r.body.pos != r.body.end
        or unnamed > 1
        or selectable > 1
        or count > (r.refs.end - r.refs.pos) // 8
    ):
        return False
    var desc = String("")
    if has_strings:
        desc = take_text(data, strings)
        if strings.failed or strings.pos != strings.end:
            return False

    out_tags.add_mark(100, "AcDbGroup")
    out_tags.add_text(300, desc)
    out_tags.add_number(70, unnamed)
    out_tags.add_number(71, selectable)
    members_out.clear()
    for _ in range(count):
        var member = take_handle(data, r.refs, r.handle)
        if r.refs.failed or member == 0:
            return False
        for j in range(len(members_out)):
            if members_out[j] == member:
                return False
        members_out.append(member)
        out_tags.add_ref(340, member)
    return not out_tags.failed


def read_scale_record(
    data: List[UInt8],
    mut r: ObjectRecord,
    dwg_version: Int,
    expected_owner: Int,
    mut out_tags: MlTags,
) -> Bool:
    """Decode an `AcDbScale` record from the `ACAD_SCALELIST` dictionary."""
    var strings = record_strings(data, r.body)
    if strings.failed:
        return False
    r.body.end = strings.pos
    var reacts = False
    if not check_annotation_prefix(
        data, r, dwg_version, expected_owner, reacts
    ):
        return False
    out_tags.add_mark(100, "AcDbScale")
    out_tags.add_number(70, take_short(data, r.body))
    var name = take_text(data, strings)
    var paper_units = take_bd(data, r.body)
    var drawing_units = take_bd(data, r.body)
    if (
        name == ""
        or strings.pos != strings.end
        or r.body.failed
        or paper_units <= 0.0
        or drawing_units <= 0.0
    ):
        return False
    out_tags.add_text(300, name)
    out_tags.add_real(140, paper_units)
    out_tags.add_real(141, drawing_units)
    out_tags.add_number(290, take(data, r.body, 1))
    return not r.body.failed and not r.refs.failed and not out_tags.failed
