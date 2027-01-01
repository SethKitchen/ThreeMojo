# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Extended annotation objects: view styles, solid history, and `AcDbDimAssoc`.

Decodes `AcDbDetailViewStyle`, `AcDbSectionViewStyle`, solid-history records
(`AcDbShHistory`, `AcDbEvalGraph`, `AcDbShBox`, `AcDbShExtrusion`), and
associative dimension metadata (`AcDbDimAssoc` / `AcDbOsnapPointRef`).
"""

from extensions.drafting.annotation import (
    check_annotation_prefix,
    read_visualstyle_cmc,
)
from extensions.drafting.dwg_objects import (
    BitCursor,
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
    MlDecoder,
    MlTags,
    bytes_to_hex_upper,
    record_strings,
    skip_xdata,
    take_coord,
)

# Color-method flags encoded in the top byte of a 32-bit color word.
comptime SH_COLOR_BYLAYER: Int = 0xC0
comptime SH_COLOR_BYBLOCK: Int = 0xC1
comptime SH_COLOR_INDEX: Int = 0xC3
comptime SH_NODE_MAGIC: Int = 0xD8F1
comptime SH_NODE_PARENT_NONE: Int = 0xFFFFFFFF
comptime RADIANS_TO_DEGREES: Float64 = 57.29577951308232


def _append_number_tags(mut dst: MlTags, src: MlTags):
    for i in range(len(src.items)):  # pragma: no branch
        dst.add_number(src.items[i].group, src.items[i].number)


def _read_modeldoc_prefix(
    data: List[UInt8],
    mut r: ObjectRecord,
    dwg_version: Int,
    expected_owner: Int,
    mut strings: BitCursor,
    mut reacts: Int,
    mut tags: MlTags,
) -> Bool:
    strings = record_strings(data, r.body)
    if strings.failed:
        return False
    r.body.end = strings.pos
    if not skip_xdata(data, r.body):
        return False
    reacts = take_long(data, r.body)
    var missing = take(data, r.body, 1)
    if dwg_version >= 2013:
        _ = take(data, r.body, 1)
    if (
        r.body.failed
        or reacts > 1
        or take_handle(data, r.refs, r.handle) != expected_owner
    ):
        return False
    if reacts != 0 and take_handle(data, r.refs, r.handle) != expected_owner:
        return False
    if missing == 0:
        _ = take_handle(data, r.refs, r.handle)
    if r.refs.failed:
        return False
    var base_ver = take_short(data, r.body)
    var is_mod = take(data, r.body, 1)
    var base_flags = 0
    if dwg_version >= 2018:
        base_flags = take_long(data, r.body)
    if r.body.failed or base_ver != 0:
        return False
    var name = take_text(data, strings)
    var desc = String()
    if dwg_version >= 2018:
        desc = take_text(data, strings)
    if strings.failed:
        return False
    tags.add_mark(100, "AcDbModelDocViewStyle")
    tags.add_number(70, base_ver)
    tags.add_text(3, name)
    tags.add_number(290, is_mod)
    if dwg_version >= 2018:
        tags.add_text(300, desc)
        tags.add_number(90, base_flags)
    return True


def decode_detailviewstyle(
    data: List[UInt8],
    mut r: ObjectRecord,
    dwg_version: Int,
    expected_owner: Int,
    mut out_tags: MlTags,
) -> Bool:
    """Decode an `AcDbDetailViewStyle` record into DXF group tags."""
    var strings = BitCursor(r.body.base, 0, 0, True)
    var reacts = 0
    if not _read_modeldoc_prefix(
        data, r, dwg_version, expected_owner, strings, reacts, out_tags
    ):
        return False
    var dv_ver = take_short(data, r.body)
    var flags = take_long(data, r.body)
    var id_col = MlTags()
    if (
        r.body.failed
        or dv_ver != 0
        or not read_visualstyle_cmc(data, r.body, strings, id_col, 62, 420)
    ):
        return False
    var id_ht = take_bd(data, r.body)
    var id_off = take_bd(data, r.body)
    var id_place = take(data, r.body, 8)
    var arr_col = MlTags()
    if r.body.failed or not read_visualstyle_cmc(
        data, r.body, strings, arr_col, 62, 420
    ):
        return False
    var arr_sz = take_bd(data, r.body)
    var bnd_lw = take_long(data, r.body)
    var bnd_col = MlTags()
    var lbl_col = MlTags()
    if (
        r.body.failed
        or not read_visualstyle_cmc(data, r.body, strings, bnd_col, 62, 420)
        or not read_visualstyle_cmc(data, r.body, strings, lbl_col, 62, 420)
    ):
        return False
    var lbl_ht = take_bd(data, r.body)
    var lbl_att = take_long(data, r.body)
    var lbl_off = take_bd(data, r.body)
    var lbl_aln = take_long(data, r.body)
    var me_lw = take_long(data, r.body)
    var me_col = MlTags()
    if r.body.failed or not read_visualstyle_cmc(
        data, r.body, strings, me_col, 62, 420
    ):
        return False
    var brd_lw = take_long(data, r.body)
    var brd_col = MlTags()
    if r.body.failed or not read_visualstyle_cmc(
        data, r.body, strings, brd_col, 62, 420
    ):
        return False
    var me_type = take(data, r.body, 8)
    var id_str = take_text(data, strings)
    var lbl_pat = take_text(data, strings)
    var id_style = take_handle(data, r.refs, r.handle)
    var arr_sym = take_handle(data, r.refs, r.handle)
    var bnd_lt = take_handle(data, r.refs, r.handle)
    var lbl_style = take_handle(data, r.refs, r.handle)
    var me_lt = take_handle(data, r.refs, r.handle)
    var brd_lt = take_handle(data, r.refs, r.handle)
    if (
        r.body.failed
        or r.body.pos != r.body.end
        or strings.failed
        or strings.pos != strings.end
        or r.refs.failed
        or (r.refs.end - r.refs.pos) >= 8
    ):
        return False

    out_tags.add_mark(100, "AcDbDetailViewStyle")
    out_tags.add_number(70, dv_ver)
    out_tags.add_number(71, 0)
    out_tags.add_number(90, flags)
    out_tags.add_number(71, 1)
    out_tags.add_ref(340, id_style)
    _append_number_tags(out_tags, id_col)
    out_tags.add_real_unchecked(40, id_ht)
    out_tags.add_ref(340, arr_sym)
    _append_number_tags(out_tags, arr_col)
    out_tags.add_real_unchecked(40, arr_sz)
    out_tags.add_text(300, id_str)
    out_tags.add_real_unchecked(40, id_off)
    out_tags.add_number(280, id_place)
    out_tags.add_number(71, 2)
    out_tags.add_ref(340, bnd_lt)
    out_tags.add_number(90, bnd_lw)
    _append_number_tags(out_tags, bnd_col)
    out_tags.add_number(71, 3)
    out_tags.add_ref(340, lbl_style)
    _append_number_tags(out_tags, lbl_col)
    out_tags.add_real_unchecked(40, lbl_ht)
    out_tags.add_number(90, lbl_att)
    out_tags.add_real_unchecked(40, lbl_off)
    out_tags.add_number(90, lbl_aln)
    out_tags.add_text(300, lbl_pat)
    out_tags.add_number(71, 4)
    out_tags.add_ref(340, me_lt)
    out_tags.add_number(90, me_lw)
    _append_number_tags(out_tags, me_col)
    out_tags.add_ref(340, brd_lt)
    out_tags.add_number(90, brd_lw)
    _append_number_tags(out_tags, brd_col)
    out_tags.add_number(280, me_type)
    return True


def decode_sectionviewstyle(
    data: List[UInt8],
    mut r: ObjectRecord,
    dwg_version: Int,
    expected_owner: Int,
    mut out_tags: MlTags,
) -> Bool:
    """Decode an `AcDbSectionViewStyle` record into DXF group tags."""
    var strings = BitCursor(r.body.base, 0, 0, True)
    var reacts = 0
    if not _read_modeldoc_prefix(
        data, r, dwg_version, expected_owner, strings, reacts, out_tags
    ):
        return False
    var sv_ver = take_short(data, r.body)
    var flags = take_long(data, r.body)
    var id_col = MlTags()
    if (
        r.body.failed
        or sv_ver != 0
        or not read_visualstyle_cmc(data, r.body, strings, id_col, 62, 420)
    ):
        return False
    var id_ht = take_bd(data, r.body)
    var arr_col = MlTags()
    if r.body.failed or not read_visualstyle_cmc(
        data, r.body, strings, arr_col, 62, 420
    ):
        return False
    var arr_sz = take_bd(data, r.body)
    var arr_ext = take_bd(data, r.body)
    var pl_lw = take_long(data, r.body)
    var pl_col = MlTags()
    if r.body.failed or not read_visualstyle_cmc(
        data, r.body, strings, pl_col, 62, 420
    ):
        return False
    var bn_lw = take_long(data, r.body)
    var bn_col = MlTags()
    if r.body.failed or not read_visualstyle_cmc(
        data, r.body, strings, bn_col, 62, 420
    ):
        return False
    var bn_len = take_bd(data, r.body)
    var el_len = take_bd(data, r.body)
    var lbl_col = MlTags()
    if r.body.failed or not read_visualstyle_cmc(
        data, r.body, strings, lbl_col, 62, 420
    ):
        return False
    var lbl_ht = take_bd(data, r.body)
    var lbl_att = take_long(data, r.body)
    var lbl_off = take_bd(data, r.body)
    var lbl_aln = take_long(data, r.body)
    var h_col = MlTags()
    var h_bg = MlTags()
    if (
        r.body.failed
        or not read_visualstyle_cmc(data, r.body, strings, h_col, 62, 420)
        or not read_visualstyle_cmc(data, r.body, strings, h_bg, 62, 420)
    ):
        return False
    var h_scale = take_bd(data, r.body)
    var h_trans = take_long(data, r.body)
    var h_cont = take(data, r.body, 1)
    var h_show = take(data, r.body, 1)
    var id_pos = take_long(data, r.body)
    var id_off = take_bd(data, r.body)
    var arr_dir = take_long(data, r.body)
    var el_over = take_bd(data, r.body)
    var n_ang = take_long(data, r.body)
    if r.body.failed or n_ang > 1024 or n_ang > (r.body.end - r.body.pos) // 2:
        return False
    var angs = List[Float64](capacity=n_ang)
    for _ in range(n_ang):
        angs.append(take_bd(data, r.body))
    var excluded = take_text(data, strings)
    var lbl_pat = take_text(data, strings)
    var h_pat = take_text(data, strings)
    var id_style = take_handle(data, r.refs, r.handle)
    var start_arr = take_handle(data, r.refs, r.handle)
    var end_arr = take_handle(data, r.refs, r.handle)
    var pl_lt = take_handle(data, r.refs, r.handle)
    var bn_lt = take_handle(data, r.refs, r.handle)
    var lbl_style = take_handle(data, r.refs, r.handle)
    if (
        r.body.failed
        or r.body.pos != r.body.end
        or strings.failed
        or strings.pos != strings.end
        or r.refs.failed
        or (r.refs.end - r.refs.pos) >= 8
    ):
        return False

    out_tags.add_mark(100, "AcDbSectionViewStyle")
    out_tags.add_number(70, sv_ver)
    out_tags.add_number(71, 0)
    out_tags.add_number(90, flags)
    out_tags.add_number(71, 1)
    out_tags.add_ref(340, id_style)
    _append_number_tags(out_tags, id_col)
    out_tags.add_real_unchecked(40, id_ht)
    out_tags.add_ref(340, start_arr)
    out_tags.add_ref(340, end_arr)
    _append_number_tags(out_tags, arr_col)
    out_tags.add_real_unchecked(40, arr_sz)
    out_tags.add_text(300, excluded)
    out_tags.add_real_unchecked(40, arr_ext)
    out_tags.add_number(90, id_pos)
    out_tags.add_real_unchecked(40, id_off)
    out_tags.add_number(90, arr_dir)
    out_tags.add_number(71, 2)
    out_tags.add_ref(340, pl_lt)
    out_tags.add_number(90, pl_lw)
    _append_number_tags(out_tags, pl_col)
    out_tags.add_ref(340, bn_lt)
    out_tags.add_number(90, bn_lw)
    _append_number_tags(out_tags, bn_col)
    out_tags.add_real_unchecked(40, bn_len)
    out_tags.add_real_unchecked(40, el_over)
    out_tags.add_real_unchecked(40, el_len)
    out_tags.add_number(71, 3)
    out_tags.add_ref(340, lbl_style)
    _append_number_tags(out_tags, lbl_col)
    out_tags.add_real_unchecked(40, lbl_ht)
    out_tags.add_number(90, lbl_att)
    out_tags.add_real_unchecked(40, lbl_off)
    out_tags.add_number(90, lbl_aln)
    out_tags.add_text(300, lbl_pat)
    out_tags.add_number(71, 4)
    _append_number_tags(out_tags, h_col)
    _append_number_tags(out_tags, h_bg)
    out_tags.add_text(300, h_pat)
    out_tags.add_real_unchecked(40, h_scale)
    out_tags.add_number(90, h_trans)
    out_tags.add_number(290, h_cont)
    out_tags.add_number(290, h_show)
    out_tags.add_number(90, n_ang)
    for i in range(n_ang):
        out_tags.add_real_unchecked(40, angs[i])
    return True


def append_solid_history_hex_chunks(mut tags: MlTags, buf: List[UInt8]):
    """Emit raw binary bytes as DXF group-310 uppercase hex lines (max 127 bytes each).
    """
    var pos = 0
    var total = len(buf)
    while pos < total:
        var chunk = total - pos
        if chunk > 127:
            chunk = 127
        tags.add_text(310, bytes_to_hex_upper(buf, pos, chunk))
        pos += chunk


def decode_sh_history(
    data: List[UInt8],
    mut r: ObjectRecord,
    dwg_version: Int,
    expected_owner: Int,
    mut out_tags: MlTags,
    mut graph_handle_out: Int,
) -> Bool:
    """Decode an `AcDbShHistory` header and return its `AcDbEvalGraph` handle.
    """
    if r.body.pos >= r.body.end:
        return False
    r.body.end -= 1
    var reacts = False
    if (
        not check_annotation_prefix(
            data, r, dwg_version, expected_owner, reacts
        )
        or reacts
    ):
        return False
    var maj = take_long(data, r.body)
    var minv = take_long(data, r.body)
    var flg92 = take_long(data, r.body)
    var show_hist = take(data, r.body, 1)
    var rec_hist = take(data, r.body, 1)
    graph_handle_out = take_handle(data, r.refs, r.handle)
    if (
        r.body.failed
        or r.body.pos != r.body.end
        or r.refs.failed
        or (r.refs.end - r.refs.pos) >= 8
        or graph_handle_out == 0
    ):
        return False
    out_tags.add_mark(100, "AcDbShHistory")
    out_tags.add_number(90, maj)
    out_tags.add_number(91, minv)
    out_tags.add_ref(360, graph_handle_out)
    out_tags.add_number(92, flg92)
    out_tags.add_number(280, show_hist)
    out_tags.add_number(281, rec_hist)
    return True


def decode_sh_graph(
    data: List[UInt8],
    mut r: ObjectRecord,
    dwg_version: Int,
    expected_owner: Int,
    mut out_tags: MlTags,
    mut node_handles_out: List[Int],
) -> Bool:
    """Decode a solid-history `AcDbEvalGraph`, rejecting duplicate node handles.
    """
    if r.body.pos >= r.body.end:
        return False
    r.body.end -= 1
    var reacts = False
    if (
        not check_annotation_prefix(
            data, r, dwg_version, expected_owner, reacts
        )
        or reacts
    ):
        return False
    var v1 = take_long(data, r.body)
    var v2 = take_long(data, r.body)
    var n_nodes = take_long(data, r.body)
    if (
        r.body.failed
        or n_nodes == 0
        or n_nodes > 1024
        or n_nodes > (r.refs.end - r.refs.pos) // 8
    ):
        return False
    out_tags.add_mark(100, "AcDbEvalGraph")
    out_tags.add_number(96, v1)
    out_tags.add_number(97, v2)
    node_handles_out.clear()
    for _ in range(n_nodes):  # pragma: no branch
        if r.body.failed:
            return False
        var nid = take_long(data, r.body)
        var flg = take_long(data, r.body)
        var act = take_long(data, r.body)
        var prev_idx = take_long(data, r.body)
        var next_idx = take_long(data, r.body)
        var ein = take_long(data, r.body)
        var eout = take_long(data, r.body)
        var nh = take_handle(data, r.refs, r.handle)
        if nh == 0:
            return False
        for j in range(len(node_handles_out)):
            if node_handles_out[j] == nh:
                return False
        node_handles_out.append(nh)
        out_tags.add_number(91, nid)
        out_tags.add_number(93, flg)
        out_tags.add_number(95, act)
        out_tags.add_ref(360, nh)
        out_tags.add_number(92, prev_idx)
        out_tags.add_number(92, next_idx)
        out_tags.add_number(92, ein)
        out_tags.add_number(92, eout)
    var n_edges = take_long(data, r.body)
    return (
        not r.body.failed
        and n_edges == 0
        and r.body.pos == r.body.end
        and not r.refs.failed
        and (r.refs.end - r.refs.pos) < 8
    )


def decode_sh_node(
    data: List[UInt8],
    mut r: ObjectRecord,
    dwg_version: Int,
    expected_owner: Int,
    is_box: Bool,
    mut out_tags: MlTags,
) -> Bool:
    """Decode an `AcDbShBox` or `AcDbShExtrusion` solid-history primitive node.
    """
    if r.body.pos >= r.body.end:
        return False
    r.body.end -= 1
    var reacts = False
    if (
        not check_annotation_prefix(
            data, r, dwg_version, expected_owner, reacts
        )
        or reacts
    ):
        return False
    var parent = take_long(data, r.body)
    var e_maj = take_long(data, r.body)
    var e_min = take_long(data, r.body)
    var vcode = take_short(data, r.body)
    var node_id = take_long(data, r.body)
    var h_maj = take_long(data, r.body)
    var h_min = take_long(data, r.body)
    var mat = List[Float64](capacity=16)
    for _ in range(16):
        mat.append(take_bd(data, r.body))
    var c_idx = take_short(data, r.body)
    var c_rgb = take_long(data, r.body)
    var c_flg = take(data, r.body, 8)
    var step_id = take_long(data, r.body)
    var mat_ref = take_handle(data, r.refs, r.handle)
    if (
        r.body.failed
        or r.refs.failed
        or (r.refs.end - r.refs.pos) >= 8
        or (parent & 0xFFFFFFFF) != SH_NODE_PARENT_NONE
        or vcode != SH_NODE_MAGIC
        or (c_flg & 3) != 0
    ):
        return False
    var method = (c_rgb >> 24) & 0xFF
    var color: Int
    if method == SH_COLOR_BYLAYER:
        color = 256
    elif method == SH_COLOR_BYBLOCK:
        color = 0
    elif method == SH_COLOR_INDEX:
        color = c_rgb & 0xFF
    elif c_idx <= 256:
        color = c_idx
    else:
        return False

    out_tags.add_mark(100, "AcDbEvalExpr")
    out_tags.add_number(90, node_id)
    out_tags.add_number(98, e_maj)
    out_tags.add_number(99, e_min)
    out_tags.add_mark(100, "AcDbShHistoryNode")
    out_tags.add_number(90, h_maj)
    out_tags.add_number(91, h_min)
    for i in range(16):
        out_tags.add_real_unchecked(
            40 + i, mat[i] * RADIANS_TO_DEGREES if i >= 10 else mat[i]
        )
    out_tags.add_number(62, color)
    out_tags.add_number(92, step_id)
    if mat_ref != 0:
        out_tags.add_ref(347, mat_ref)
    out_tags.add_mark(100, "AcDbShPrimitive")

    if is_box:
        var b_maj = take_long(data, r.body)
        var b_min = take_long(data, r.body)
        var dx = take_bd(data, r.body)
        var dy = take_bd(data, r.body)
        var dz = take_bd(data, r.body)
        if r.body.failed or r.body.pos != r.body.end:
            return False
        out_tags.add_mark(100, "AcDbShBox")
        out_tags.add_number(90, b_maj)
        out_tags.add_number(91, b_min)
        out_tags.add_real_unchecked(40, dx)
        out_tags.add_real_unchecked(41, dy)
        out_tags.add_real_unchecked(42, dz)
        return True

    var s_maj = take_long(data, r.body)
    var s_min = take_long(data, r.body)
    var dir = take_coord(data, r.body)
    var d42 = take_bd(data, r.body)
    var d43 = take_bd(data, r.body)
    var d44 = take_bd(data, r.body)
    var d45 = take_bd(data, r.body)
    var d48 = take_bd(data, r.body)
    var d49 = take_bd(data, r.body)
    var b290 = take(data, r.body, 1)
    var s70 = take_short(data, r.body)
    var s71 = take_short(data, r.body)
    var b292 = take(data, r.body, 1)
    var b293 = take(data, r.body, 1)
    var b294 = take(data, r.body, 1)
    var b295 = take(data, r.body, 1)
    var b296 = take(data, r.body, 1)
    var v11 = take_coord(data, r.body)
    var m46 = List[Float64](capacity=16)
    for _ in range(16):
        m46.append(take_bd(data, r.body))
    var m47 = List[Float64](capacity=16)
    for _ in range(16):
        m47.append(take_bd(data, r.body))
    var base_type = take_long(data, r.body)
    var base_bits = take_long(data, r.body)
    var base_bytes = (base_bits + 7) // 8
    if (
        r.body.failed
        or base_bytes > 65536
        or base_bytes > (r.body.end - r.body.pos) // 8
    ):
        return False
    var blob = List[UInt8](capacity=base_bytes)
    for _ in range(base_bytes):
        blob.append(UInt8(take(data, r.body, 8)))
    var path_bits = take_long(data, r.body)
    if r.body.failed or path_bits != 0 or r.body.pos != r.body.end:
        return False

    out_tags.add_mark(100, "AcDbShSweepBase")
    out_tags.add_number(90, s_maj)
    out_tags.add_number(91, s_min)
    out_tags.add_point(10, dir)
    out_tags.add_number(92, base_type)
    out_tags.add_number(90, base_bits)
    if base_bytes > 0:
        append_solid_history_hex_chunks(out_tags, blob)
    out_tags.add_number(93, path_bits)
    out_tags.add_real_unchecked(42, d42)
    out_tags.add_real_unchecked(43, d43)
    out_tags.add_real_unchecked(44, d44)
    out_tags.add_real_unchecked(45, d45)
    out_tags.add_real_unchecked(48, d48)
    out_tags.add_real_unchecked(49, d49)
    for i in range(16):
        out_tags.add_real_unchecked(46, m46[i])
    for i in range(16):
        out_tags.add_real_unchecked(47, m47[i])
    out_tags.add_number(290, b290)
    out_tags.add_number(70, s70)
    out_tags.add_number(71, s71)
    out_tags.add_number(292, b292)
    out_tags.add_number(293, b293)
    out_tags.add_number(294, b294)
    out_tags.add_number(295, b295)
    out_tags.add_number(296, b296)
    out_tags.add_point(11, v11)
    out_tags.add_mark(100, "AcDbShExtrusion")
    return True


def decode_dimassoc(
    data: List[UInt8],
    mut r: ObjectRecord,
    dwg_version: Int,
    expected_dict: Int,
    expected_dimension: Int,
    mut out_tags: MlTags,
) -> Bool:
    """Decode an `AcDbDimAssoc` object and its `AcDbOsnapPointRef` entries."""
    var strings = record_strings(data, r.body)
    if strings.failed:
        return False
    r.body.end = strings.pos
    var reacts = False
    if (
        not check_annotation_prefix(data, r, dwg_version, expected_dict, reacts)
        or not reacts
        or take_handle(data, r.refs, r.handle) != expected_dimension
    ):
        return False
    var mask = take_long(data, r.body)
    if (
        (mask != 1 and mask != 2 and mask != 3)
        or take(data, r.body, 1) != 0
        or take(data, r.body, 8) != 0
        or r.body.failed
    ):
        return False

    var decoder = MlDecoder(r, strings, dwg_version)
    out_tags.add_mark(100, "AcDbDimAssoc")
    out_tags.add_ref(330, expected_dimension)
    out_tags.add_number(90, mask)
    out_tags.add_number(70, 0)
    out_tags.add_number(71, 0)
    var ref_count = 2 if mask == 3 else 1
    for _ in range(ref_count):  # pragma: no branch
        var name = take_text(data, decoder.strings)
        var kind = take(data, decoder.body, 8)
        var path_len = take_short(data, decoder.body)
        if (
            name != "AcDbOsnapPointRef"
            or (kind != 1 and kind != 3 and kind != 6 and kind != 13)
            or path_len < 1
            or path_len > 2
        ):
            return False
        out_tags.add_text(1, "AcDbOsnapPointRef")
        out_tags.add_number(72, kind)
        for _ in range(path_len):  # pragma: no branch
            var h = take_handle(data, decoder.refs, decoder.handle)
            if h == 0 or h == expected_dimension:
                return False
            out_tags.add_ref(331, h)
        var subent = take_short(data, decoder.body)
        var marker = take_long(data, decoder.body)
        if (
            subent != 2
            or marker > 0x7FFFFFFF
            or take_short(data, decoder.body) != 0
            or decoder.body.failed
        ):
            return False
        out_tags.add_number(73, subent)
        out_tags.add_number(91, marker)
        _ = decoder.read_field(data, out_tags, 40, ML_REAL)
        _ = decoder.read_field(data, out_tags, 10, ML_POINT)
        if kind == 6:
            if take_long(data, decoder.body) != 1:
                return False
            var h2 = take_handle(data, decoder.refs, decoder.handle)
            if h2 == 0 or h2 == expected_dimension:
                return False
            out_tags.add_ref(332, h2)
            var sub2 = take_short(data, decoder.body)
            var mark2 = take_long(data, decoder.body)
            if (
                sub2 != 2
                or mark2 > 0x7FFFFFFF
                or take_short(data, decoder.body) != 0
                or decoder.body.failed
            ):
                return False
            out_tags.add_number(74, sub2)
            out_tags.add_number(92, mark2)
        if take(data, decoder.body, 1) != 0 or decoder.body.failed:
            return False
        out_tags.add_number(75, 0)
    return decoder.strings.pos == decoder.strings.end
