# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Unit tests for dynamic block XDATA, graphs, parameters, and actions."""

from extensions.drafting.dwg_objects import BitCursor, ObjectRecord
from extensions.drafting.dwg_stream import MlDecoder, MlTags, record_strings
from extensions.drafting.dynamic import (
    DYN_ALIGNMENT,
    DYN_ALIGNMENT_GRIP,
    DYN_ARRAY,
    DYN_BASE_POINT,
    DYN_DBL_MAX,
    DYN_FLIP,
    DYN_FLIP_ACTION,
    DYN_FLIP_GRIP,
    DYN_GENERIC,
    DYN_GRIP_EXPR,
    DYN_LINEAR,
    DYN_LINEAR_GRIP,
    DYN_LINE_TYPE,
    DYN_LOOKUP_ACTION,
    DYN_LOOKUP_GRIP,
    DYN_LOOKUP_PARAM,
    DYN_MOVE,
    DYN_POINT,
    DYN_POLAR,
    DYN_POLAR_GRIP,
    DYN_POLAR_STRETCH,
    DYN_PROXY_NODE,
    DYN_ROTATE,
    DYN_ROTATION,
    DYN_ROTATION_GRIP,
    DYN_SCALE,
    DYN_STRETCH,
    DYN_VISIBILITY,
    DYN_VIS_GRIP,
    DYN_XY,
    DYN_XY_GRIP,
    DynNodeLink,
    DynObject,
    decode_array_or_polar_stretch_action,
    decode_block_element,
    decode_dynamic_action,
    decode_dynamic_node_record,
    decode_dynamic_parameter,
    decode_dynamic_xdata,
    decode_eval_expr,
    decode_eval_graph_record,
    decode_lookup_action,
    decode_lookup_parameter,
    decode_polar_or_xy_parameter,
    decode_sortents_table,
    dynamic_node_kind_from_name,
    is_dynamic_app_name,
    validate_alignment_graph_edges,
)
from std.collections import Dict
from std.memory import bitcast
from std.testing import TestSuite, assert_equal, assert_false, assert_true


struct _BitBuf(Copyable, Movable):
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

    def put_double(mut self, val: Float64):
        var raw = bitcast[DType.uint64](val)
        for i in range(8):
            self.put_byte(Int((raw >> UInt64(i * 8)) & UInt64(0xFF)))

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
            self.put_double(val)

    def put_point(mut self, x: Float64, y: Float64, z: Float64):
        self.put_bd(x)
        self.put_bd(y)
        self.put_bd(z)

    def put_text(mut self, s: String):
        var bs = s.as_bytes()
        self.put_bs(len(bs))
        for i in range(len(bs)):
            self.put_le16(Int(bs[i]))

    def put_ref(mut self, code: Int, h: Int):
        if h == 0:
            self.put_byte(code << 4)
        elif h <= 0xFF:
            self.put_byte((code << 4) | 1)
            self.put_byte(h)
        else:
            self.put_byte((code << 4) | 2)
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


def _put_obj_hdr(mut b: _BitBuf, mut r: _BitBuf, owner: Int, ver: Int = 2013):
    b.put_bs(0)  # no xdata
    b.put_bl(0)  # reactors=0
    b.put_bit(1)  # missing xdict
    if ver >= 2013:
        b.put_bit(0)
    r.put_ref(4, owner)


def _put_eval_expr(
    mut b: _BitBuf, mut s: _BitBuf, kind: Int, node_id: Int, dbl: Float64 = 1.0
):
    b.put_bl(0)  # parent
    b.put_bl(1)  # major
    b.put_bl(0)  # minor
    b.put_bs(kind & 0xFFFF)
    if kind == 40:
        b.put_bd(dbl)
    elif kind == 1:
        s.put_text("expr")
    elif kind == 70:
        b.put_bs(2)
    elif kind == 90:
        b.put_bl(3)
    b.put_bl(node_id)


def _put_block_elem(mut b: _BitBuf, mut s: _BitBuf):
    s.put_text("el")
    b.put_bl(1)
    b.put_bl(0)
    b.put_bl(0)


def _put_value_set(mut b: _BitBuf, count: Int = 1, vals_ok: Bool = True):
    b.put_bl(0)
    b.put_bd(0.0)
    b.put_bd(1.0)
    b.put_bd(1.0)
    b.put_bs(count)
    if vals_ok:
        for _ in range(count):
            b.put_bd(1.0)


def test_dynamic_names_structs_edges() raises:
    var dyn_obj = DynObject(1, 2, 3, "T")
    assert_equal(dyn_obj.handle, 1)
    var apps: List[String] = [
        "AcDbDynamicBlockTrueName",
        "AcDbDynamicBlockGUID",
        "AcDbBlockRepETag",
        "AcDbBlockRepBTag",
        "ACAUTHENVIRON",
        "AcDbBlockArrayActionTag",
    ]
    for i in range(len(apps)):
        assert_true(is_dynamic_app_name(apps[i]))
    assert_false(is_dynamic_app_name("OTHER"))

    var names: List[String] = [
        "BLOCKLINEARPARAMETER",
        "BLOCKROTATIONPARAMETER",
        "BLOCKFLIPPARAMETER",
        "BLOCKALIGNMENTPARAMETER",
        "BLOCKPOLARPARAMETER",
        "BLOCKXYPARAMETER",
        "BLOCKBASEPOINTPARAMETER",
        "BLOCKLOOKUPPARAMETER",
        "BLOCKPOINTPARAMETER",
        "BLOCKVISIBILITYPARAMETER",
        "BLOCKMOVEACTION",
        "BLOCKFLIPACTION",
        "BLOCKSCALEACTION",
        "BLOCKROTATIONACTION",
        "BLOCKLOOKUPACTION",
        "BLOCKSTRETCHACTION",
        "BLOCKPOLARSTRETCHACTION",
        "BLOCKARRAYACTION",
        "BLOCKGRIPLOCATIONCOMPONENT",
        "BLOCKFLIPGRIP",
        "BLOCKVISIBILITYGRIP",
        "BLOCKXYGRIP",
        "BLOCKALIGNMENTGRIP",
        "BLOCKLINEARGRIP",
        "BLOCKROTATIONGRIP",
        "BLOCKLOOKUPGRIP",
        "BLOCKPOLARGRIP",
        "ACDBEVALEXPR",
        "BLOCKPROPERTIESTABLE",
    ]
    for i in range(len(names)):
        assert_true(dynamic_node_kind_from_name(names[i]) >= 0)
    assert_equal(dynamic_node_kind_from_name("NOPE"), -1)

    # validate_alignment_graph_edges
    var ef: List[Int] = [2, 1, 1]
    var et: List[Int] = [1, 3, 4]
    assert_true(validate_alignment_graph_edges(1, 2, 3, 4, ef, et))
    var ef_short: List[Int] = [2]
    assert_false(validate_alignment_graph_edges(1, 2, 3, 4, ef_short, et))
    var et_short: List[Int] = [1]
    assert_false(validate_alignment_graph_edges(1, 2, 3, 4, ef, et_short))
    assert_false(validate_alignment_graph_edges(1, 2, 3, 3, ef, et))
    var ef_bad: List[Int] = [9, 1, 1]
    assert_false(validate_alignment_graph_edges(1, 2, 3, 4, ef_bad, et))
    var ef_dup: List[Int] = [2, 2, 1]
    var et_dup: List[Int] = [1, 1, 4]
    assert_false(validate_alignment_graph_edges(1, 2, 3, 4, ef_dup, et_dup))


def test_decode_dynamic_xdata() raises:
    var app_names = Dict[Int, String]()
    app_names[5] = "AcDbDynamicBlockTrueName"
    app_names[6] = "UNKNOWN_APP"
    var tags = MlTags()

    # Valid multi-chunk xdata: skip h=0, skip h=99, skip non-dyn h=6, skip only_app mismatch, decode all codes 0,5,10,70(pos&neg),71(pos&neg)
    var p = _BitBuf()
    var c = _BitBuf()
    c.put_byte(0)
    c.put_le16(1)
    c.put_le16(65)  # 'A'
    c.put_byte(5)
    for _ in range(8):
        c.put_byte(1)
    c.put_byte(10)
    for _ in range(3):
        c.put_double(1.0)
    c.put_byte(70)
    c.put_le16(5)
    c.put_byte(70)
    c.put_le16(0x8000)
    c.put_byte(71)
    c.put_le32(9)
    c.put_byte(71)
    c.put_le32(0x80000000)
    var cb = c.to_bytes()
    # unknown handle 0 & 99 & non-dynamic 6
    var skip_h: List[Int] = [0, 99, 6]
    for si in range(len(skip_h)):
        p.put_bs(1)
        p.put_ref(4, skip_h[si])
        p.put_byte(0)
    # real chunk
    p.put_bs(len(cb))
    p.put_ref(4, 5)
    for bi in range(len(cb)):
        p.put_byte(Int(cb[bi]))
    p.put_bs(0)
    var pb = p.to_bytes()
    assert_true(
        decode_dynamic_xdata(
            pb, BitCursor(0, 0, len(p.bits), False), app_names, tags
        )
    )
    # only_app match & mismatch
    assert_true(
        decode_dynamic_xdata(
            pb,
            BitCursor(0, 0, len(p.bits), False),
            app_names,
            tags,
            "AcDbDynamicBlockGUID",
        )
    )
    assert_true(
        decode_dynamic_xdata(
            pb,
            BitCursor(0, 0, len(p.bits), False),
            app_names,
            tags,
            "AcDbDynamicBlockTrueName",
        )
    )

    # Error paths: prefix.failed, size > remaining, chars*16 > remaining, bad code, chunk.failed
    for m in range(5):
        var ep = _BitBuf()
        if m == 0:
            ep.put_bs(1)
            ep.put_byte(0x49)  # bad handle -> prefix.failed
        elif m == 1:
            ep.put_bs(99)
            ep.put_ref(4, 5)
        elif m == 2:
            ep.put_bs(3)
            ep.put_ref(4, 5)
            ep.put_byte(0)
            ep.put_le16(9)  # chars*16 > remaining
        elif m == 3:
            ep.put_bs(1)
            ep.put_ref(4, 5)
            ep.put_byte(99)  # bad code
        else:
            ep.put_bs(1)
            ep.put_ref(4, 5)
            ep.put_byte(70)  # truncated 16-bit -> chunk.failed
        var epb = ep.to_bytes()
        assert_false(
            decode_dynamic_xdata(
                epb, BitCursor(0, 0, len(ep.bits), False), app_names, tags
            )
        )


def test_eval_expr_and_lookup() raises:
    var tags = MlTags()
    # decode_eval_expr: -9999, 40 (normal, DBL_MAX, DBL_MAX/10), 1, 70, 90, bad
    var kinds: List[Int] = [-9999, 40, 40, 40, 1, 70, 90, 99]
    for ki in range(len(kinds)):
        var b = _BitBuf()
        var s = _BitBuf()
        var dv = 1.0
        if ki == 2:
            dv = DYN_DBL_MAX
        elif ki == 3:
            dv = DYN_DBL_MAX / 10.0
        _put_eval_expr(b, s, kinds[ki], 7, dv)
        var rec = _make_record(b, s, _BitBuf(), 70, True)
        var d = MlDecoder(rec[1], record_strings(rec[0], rec[1].body), 2013)
        var nid = decode_eval_expr(rec[0], d, tags)
        if kinds[ki] == 99:
            assert_equal(nid, 0)
            assert_true(d.body.failed)
        else:
            assert_equal(nid, 7)

    # decode_block_element
    var bb = _BitBuf()
    var bs = _BitBuf()
    _put_block_elem(bb, bs)
    var brec = _make_record(bb, bs, _BitBuf(), 70, True)
    var bd = MlDecoder(brec[1], record_strings(brec[0], brec[1].body), 2013)
    decode_block_element(brec[0], bd, tags)

    # Nodes list
    var nodes = List[DynNodeLink]()
    nodes.append(DynNodeLink(0, 9, DYN_LOOKUP_ACTION))  # handle==0 skipped
    nodes.append(DynNodeLink(10, 1, DYN_LOOKUP_ACTION))
    nodes.append(DynNodeLink(11, 2, DYN_LINEAR))

    # decode_lookup_parameter: valid + errors (id=0, wrong kind, bad text bytes 0/13/10, truncated)
    for m in range(7):
        var b = _BitBuf()
        var s = _BitBuf()
        if m == 2:
            s.put_bs(1)
            s.put_le16(13)  # CR
        elif m == 3:
            s.put_bs(1)
            s.put_le16(13)  # CR
        elif m == 4:
            s.put_bs(1)
            s.put_le16(10)  # LF
        else:
            s.put_text("a")
        if m != 5:
            s.put_text("b")
        b.put_bl(2 if m == 1 else (0 if m == 6 else 1))
        var rec = _make_record(b, s, _BitBuf(), 70, True)
        var d = MlDecoder(rec[1], record_strings(rec[0], rec[1].body), 2013)
        if m == 0:
            assert_true(decode_lookup_parameter(rec[0], d, tags, nodes))
        else:
            assert_false(decode_lookup_parameter(rec[0], d, tags, nodes))
    var fb = _BitBuf()
    var frec = _make_record(fb, _BitBuf(), _BitBuf(), 70, False)
    var fd = MlDecoder(frec[1], BitCursor(0, 0, 0, False), 2013)
    fd.body.failed = True
    assert_false(decode_lookup_parameter(frec[0], fd, tags, nodes))

    # decode_lookup_action: valid (vtype 1 & 40) + errors
    for m in range(10):
        var b = _BitBuf()
        var s = _BitBuf()
        if m == 1:
            b.put_bl(0)
            b.put_bl(1)
        elif m == 2:
            b.put_bl(1)
            b.put_bl(0)
        elif m == 3:
            b.put_bl(5000)
            b.put_bl(1)
        elif m == 4:
            b.put_bl(1)
            b.put_bl(2)  # cols > body//8
        else:
            b.put_bl(1)
            b.put_bl(1)
            if m != 5:
                s.put_text("cell")
            if m == 6:
                b.put_bl(99)  # missing target
            elif m == 7:
                b.put_bl(1)  # target is LOOKUP_ACTION
            elif m == 8:
                b.put_bl(2)
                b.put_bl(99)  # bad vtype
            else:
                b.put_bl(2)
                b.put_bl(40 if m == 9 else 1)
                b.put_bl(0)
                b.put_bit(0)
                if m != 9:
                    b.put_bit(0)
                    s.put_text("u")
                    s.put_text("v")
                    b.put_bit(0)
        var rec = _make_record(b, s, _BitBuf(), 70, True)
        var d = MlDecoder(rec[1], record_strings(rec[0], rec[1].body), 2013)
        d.body.end = d.strings.pos
        if m == 0:
            assert_true(decode_lookup_action(rec[0], d, tags, nodes))
        else:
            assert_false(decode_lookup_action(rec[0], d, tags, nodes))


def test_polar_xy_array_stretch() raises:
    var tags = MlTags()
    var nodes = List[DynNodeLink]()
    nodes.append(DynNodeLink(10, 1, DYN_LINEAR))
    var etypes = Dict[Int, Int]()
    etypes[20] = 0x01  # valid rotate target
    etypes[21] = 0x05  # forbidden rotate target (0x04..0x06)
    etypes[22] = DYN_LINE_TYPE  # valid stretch target
    etypes[23] = 0x01  # non-line stretch target

    # decode_polar_or_xy_parameter: valid POLAR & XY + errors
    var bad_pd = MlDecoder(ObjectRecord(), BitCursor(0, 0, 0, False), 2013)
    assert_false(
        decode_polar_or_xy_parameter(List[UInt8](), bad_pd, tags, DYN_LINEAR)
    )
    for m in range(5):
        var b = _BitBuf()
        var s = _BitBuf()
        var k = DYN_POLAR if m < 3 else DYN_XY
        for _ in range(4):
            s.put_text("t")
        if k == DYN_POLAR:
            b.put_bd(1.0)
            if m == 1:
                _put_value_set(b, count=40000, vals_ok=False)
            elif m == 2:
                _put_value_set(b, count=1)
                _put_value_set(b, count=5, vals_ok=False)
            else:
                _put_value_set(b, count=1)
                _put_value_set(b, count=1)
        else:
            b.put_bd(1.0)
            b.put_bd(2.0)
            if m == 4:
                _put_value_set(b, count=1)
                _put_value_set(b, count=5, vals_ok=False)
            else:
                _put_value_set(b, count=1)
                _put_value_set(b, count=1)
        var rec = _make_record(b, s, _BitBuf(), 70, True)
        var d = MlDecoder(rec[1], record_strings(rec[0], rec[1].body), 2013)
        d.body.end = d.strings.pos
        if m == 0 or m == 3:
            assert_true(decode_polar_or_xy_parameter(rec[0], d, tags, k))
        else:
            assert_false(decode_polar_or_xy_parameter(rec[0], d, tags, k))

    # XY first value_set fail
    var xfb = _BitBuf()
    var xfs = _BitBuf()
    for _ in range(4):
        xfs.put_text("t")
    xfb.put_bd(1.0)
    xfb.put_bd(2.0)
    _put_value_set(xfb, count=5, vals_ok=False)
    var xfrec = _make_record(xfb, xfs, _BitBuf(), 70, True)
    var xfd = MlDecoder(xfrec[1], record_strings(xfrec[0], xfrec[1].body), 2013)
    xfd.body.end = xfd.strings.pos
    assert_false(decode_polar_or_xy_parameter(xfrec[0], xfd, tags, DYN_XY))

    # decode_array_or_polar_stretch_action: bad kind, valid ARRAY, valid POLAR_STRETCH, errors
    var bad_d = MlDecoder(ObjectRecord(), BitCursor(0, 0, 0, False), 2013)
    assert_false(
        decode_array_or_polar_stretch_action(
            List[UInt8](), bad_d, tags, DYN_MOVE, nodes, etypes
        )
    )
    var ab = _BitBuf()
    var as_ = _BitBuf()
    for _ in range(4):
        ab.put_bl(1)
    for _ in range(4):
        as_.put_text("a")
    ab.put_bd(1.0)
    ab.put_bd(2.0)
    var arec = _make_record(ab, as_, _BitBuf(), 70, True)
    var ad = MlDecoder(arec[1], record_strings(arec[0], arec[1].body), 2013)
    assert_true(
        decode_array_or_polar_stretch_action(
            arec[0], ad, tags, DYN_ARRAY, nodes, etypes
        )
    )
    # POLAR_STRETCH valid + errors
    for m in range(11):
        var b = _BitBuf()
        var s = _BitBuf()
        var r = _BitBuf()
        for ci in range(6):
            b.put_bl(99 if (m == 1 and ci == 0) else 1)
            s.put_text("p")
        if m == 2:
            b.put_bl(5000)
        else:
            b.put_bl(1)
            b.put_double(1.0)
            b.put_double(2.0)
            if m == 3:
                b.put_bl(5000)
            elif m == 4:
                b.put_bl(1)
                r.put_ref(4, 99)  # missing rotate target
            elif m == 5:
                b.put_bl(1)
                r.put_ref(4, 21)  # forbidden rotate etype
            else:
                b.put_bl(1)
                r.put_ref(4, 20)
                if m == 6:
                    b.put_bl(5000)
                elif m == 7:
                    b.put_bl(1)
                    r.put_ref(4, 99)  # missing stretch target
                elif m == 8:
                    b.put_bl(1)
                    r.put_ref(4, 23)  # non-line stretch target
                elif m == 9:
                    b.put_bl(2)
                    r.put_ref(4, 22)
                    r.put_ref(4, 22)  # dup stretch handle
                    b.put_bs(1)
                    b.put_bl(0)
                elif m == 10:
                    b.put_bl(1)
                    r.put_ref(4, 22)
                    b.put_bs(3)  # verts > 2
                else:
                    b.put_bl(1)
                    r.put_ref(4, 22)
                    b.put_bs(1)
                    b.put_bl(0)
                    b.put_bl(0)
                    b.put_bd(1.0)
                    b.put_bd(2.0)
                    b.put_bl(0)
        var rec = _make_record(b, s, r, 70, True)
        var d = MlDecoder(rec[1], record_strings(rec[0], rec[1].body), 2013)
        if m == 0:
            assert_true(
                decode_array_or_polar_stretch_action(
                    rec[0], d, tags, DYN_POLAR_STRETCH, nodes, etypes
                )
            )
        else:
            assert_false(
                decode_array_or_polar_stretch_action(
                    rec[0], d, tags, DYN_POLAR_STRETCH, nodes, etypes
                )
            )

    # bad v_idx >= 2
    var vb = _BitBuf()
    var vs = _BitBuf()
    var vr = _BitBuf()
    for _ in range(6):
        vb.put_bl(1)
        vs.put_text("p")
    vb.put_bl(0)
    vb.put_bl(0)
    vb.put_bl(1)
    vr.put_ref(4, 22)
    vb.put_bs(1)
    vb.put_bl(5)
    var vrec = _make_record(vb, vs, vr, 70, True)
    var vd = MlDecoder(vrec[1], record_strings(vrec[0], vrec[1].body), 2013)
    assert_false(
        decode_array_or_polar_stretch_action(
            vrec[0], vd, tags, DYN_POLAR_STRETCH, nodes, etypes
        )
    )


def _put_param_prop(mut b: _BitBuf, mut s: _BitBuf, present: Int = 0):
    b.put_bs(present)
    if present != 0:
        b.put_bl(1)
        s.put_text("lbl")


def test_eval_graph_and_dynamic_nodes() raises:
    var tags = MlTags()
    var nodes = List[DynNodeLink]()
    nodes.append(DynNodeLink(10, 1, DYN_LOOKUP_ACTION))
    nodes.append(DynNodeLink(11, 2, DYN_LINEAR))

    # decode_eval_graph_record: valid + errors
    for m in range(7):
        var b = _BitBuf()
        var r = _BitBuf()
        if m == 1:
            b.put_bs(1)
            b.put_byte(0x49)  # bad header
        else:
            _put_obj_hdr(b, r, 5, 2013)
            b.put_bl(0)
            b.put_bl(0)
            if m == 2:
                b.put_bl(0)  # count <= 0
            elif m == 3:
                b.put_bl(1)
                b.put_bl(0)
                b.put_bl(99)  # flags != 32
                b.put_bl(1)
                r.put_ref(3, 10)
            elif m == 4:
                b.put_bl(1)
                b.put_bl(0)
                b.put_bl(32)
                b.put_bl(1)
                r.put_ref(3, 0)  # node_h == 0
            elif m == 5:
                b.put_bl(1)
                b.put_bl(0)
                b.put_bl(32)
                b.put_bl(1)
                r.put_ref(3, 10)
                for _ in range(4):
                    b.put_bl(0)
                b.put_bl(50000)  # edges > 32768
            elif m == 6:
                b.put_bl(1)
                b.put_bl(0)
                b.put_bl(32)
                b.put_bl(1)
                r.put_ref(3, 10)
                for _ in range(4):
                    b.put_bl(0)
                b.put_bl(1)
                for j in range(10):
                    b.put_bl(1 if j == 3 else 0)  # v >= count
            else:
                b.put_bl(1)
                b.put_bl(0)
                b.put_bl(32)
                b.put_bl(1)
                r.put_ref(3, 10)
                for _ in range(4):
                    b.put_bl(0)
                b.put_bl(1)
                for _ in range(10):
                    b.put_bl(0)
        var rec = _make_record(b, _BitBuf(), r, 70, False)
        var own = 0
        var nh = List[Int]()
        var ni = List[Int]()
        if m == 0:
            assert_true(
                decode_eval_graph_record(
                    rec[0], rec[1], 2013, own, tags, nh, ni
                )
            )
        else:
            assert_false(
                decode_eval_graph_record(
                    rec[0], rec[1], 2013, own, tags, nh, ni
                )
            )

    # decode_sortents_table: valid (unsorted 3 -> sorted) + errors
    for m in range(5):
        var b = _BitBuf()
        var r = _BitBuf()
        r.put_ref(4, 99 if m == 2 else 5)
        if m == 1:
            b.put_bl(5000)
        elif m == 3:
            b.put_bl(1)
            r.put_ref(4, 0)
            b.put_ref(4, 1)
        elif m == 4:
            b.put_bl(2)
            b.put_ref(4, 1)
            b.put_ref(4, 10)
            r.put_ref(4, 10)
            r.put_ref(4, 10)  # dup member
        else:
            b.put_bl(3)
            b.put_ref(4, 10)
            b.put_ref(4, 20)
            b.put_ref(4, 30)
            r.put_ref(4, 30)
            r.put_ref(4, 10)
            r.put_ref(4, 20)
        var rec = _make_record(b, _BitBuf(), r, 70, False)
        if m == 0:
            assert_true(decode_sortents_table(rec[0], rec[1], 5, tags))
        else:
            assert_false(decode_sortents_table(rec[0], rec[1], 5, tags))

    # decode_dynamic_node_record: proxy (no strings & with strings), grip_expr, all grips, all params, all actions
    var node_kinds: List[Int] = [
        DYN_PROXY_NODE,
        DYN_GRIP_EXPR,
        DYN_FLIP_GRIP,
        DYN_VIS_GRIP,
        DYN_XY_GRIP,
        DYN_ALIGNMENT_GRIP,
        DYN_LINEAR_GRIP,
        DYN_ROTATION_GRIP,
        DYN_LOOKUP_GRIP,
        DYN_POLAR_GRIP,
        DYN_GENERIC,
        DYN_FLIP,
        DYN_ALIGNMENT,
        DYN_LINEAR,
        DYN_ROTATION,
        DYN_POLAR,
        DYN_XY,
        DYN_BASE_POINT,
        DYN_LOOKUP_PARAM,
        DYN_POINT,
        DYN_VISIBILITY,
        DYN_MOVE,
        DYN_FLIP_ACTION,
        DYN_SCALE,
        DYN_ROTATE,
        DYN_STRETCH,
        DYN_LOOKUP_ACTION,
    ]
    for ki in range(len(node_kinds)):
        var k = node_kinds[ki]
        var b = _BitBuf()
        var s = _BitBuf()
        var r = _BitBuf()
        _put_obj_hdr(b, r, 5, 2013)
        _put_eval_expr(b, s, -9999, 1)
        if k != DYN_PROXY_NODE and k != DYN_GRIP_EXPR:
            _put_block_elem(b, s)
        if k == DYN_PROXY_NODE:
            pass
        elif k == DYN_GRIP_EXPR:
            b.put_bl(0)
            s.put_text("g")
        elif (
            k == DYN_FLIP
            or k == DYN_ALIGNMENT
            or k == DYN_LINEAR
            or k == DYN_ROTATION
            or k == DYN_POLAR
            or k == DYN_XY
        ):
            b.put_bit(0)
            b.put_bit(0)
            b.put_point(0.0, 0.0, 0.0)
            b.put_point(1.0, 0.0, 0.0)
            for pi in range(4):
                _put_param_prop(b, s, 1 if (k == DYN_FLIP and pi == 0) else 0)
            for _ in range(4):
                b.put_bl(0)
            b.put_bs(0)
            if k == DYN_POLAR:
                for _ in range(4):
                    s.put_text("p")
                b.put_bd(1.0)
                _put_value_set(b, count=0)
                _put_value_set(b, count=0)
            elif k == DYN_XY:
                for _ in range(4):
                    s.put_text("x")
                b.put_bd(1.0)
                b.put_bd(2.0)
                _put_value_set(b, count=0)
                _put_value_set(b, count=0)
            elif k == DYN_ALIGNMENT:
                b.put_bit(0)
            elif k == DYN_LINEAR or k == DYN_ROTATION:
                s.put_text("l1")
                s.put_text("l2")
                if k == DYN_ROTATION:
                    b.put_point(0.0, 0.0, 0.0)
                b.put_bd(1.0)
                b.put_bl(0)
                for _ in range(3):
                    b.put_bd(0.0)
                b.put_bs(1)
                b.put_bd(1.0)
            else:  # FLIP
                for _ in range(4):
                    s.put_text("f")
                b.put_point(0.0, 0.0, 0.0)
                b.put_bl(0)
                s.put_text("st")
        elif (
            k == DYN_BASE_POINT
            or k == DYN_LOOKUP_PARAM
            or k == DYN_POINT
            or k == DYN_VISIBILITY
        ):
            b.put_bit(0)
            b.put_bit(0)
            b.put_point(0.0, 0.0, 0.0)
            _put_param_prop(b, s, 0)
            _put_param_prop(b, s, 0)
            b.put_bl(0)
            if k == DYN_BASE_POINT:
                b.put_point(0.0, 0.0, 0.0)
                b.put_point(1.0, 0.0, 0.0)
            elif k == DYN_LOOKUP_PARAM:
                s.put_text("a")
                s.put_text("b")
                b.put_bl(1)
            elif k == DYN_POINT:
                s.put_text("a")
                s.put_text("b")
                b.put_point(0.0, 0.0, 0.0)
            else:
                b.put_bit(0)
                s.put_text("v1")
                s.put_text("v2")
                b.put_bit(0)
                b.put_bl(1)
                r.put_ref(4, 10)
                b.put_bl(1)
                s.put_text("st")
                b.put_bl(1)
                r.put_ref(4, 10)
                b.put_bl(0)
        elif (
            k == DYN_MOVE
            or k == DYN_FLIP_ACTION
            or k == DYN_SCALE
            or k == DYN_ROTATE
            or k == DYN_STRETCH
            or k == DYN_LOOKUP_ACTION
        ):
            b.put_point(0.0, 0.0, 0.0)
            b.put_bl(2)
            r.put_ref(4, 0)
            r.put_ref(4, 10)
            b.put_bl(1)
            b.put_bl(0)
            if k == DYN_SCALE or k == DYN_ROTATE:
                b.put_point(0.0, 0.0, 0.0)
                b.put_bl(0)
                b.put_bl(0)
                s.put_text("a")
                s.put_text("b")
                b.put_bit(0)
                b.put_point(0.0, 0.0, 0.0)
                var cc = 3 if k == DYN_SCALE else 1
                for _ in range(cc):
                    b.put_bl(0)
                for _ in range(cc):
                    s.put_text("c")
                if k == DYN_SCALE:
                    b.put_byte(0)
            elif k == DYN_LOOKUP_ACTION:
                b.put_bl(1)
                b.put_bl(1)
                s.put_text("cell")
                b.put_bl(2)
                b.put_bl(1)
                b.put_bl(0)
                b.put_bit(0)
                b.put_bit(0)
                s.put_text("u")
                s.put_text("v")
                b.put_bit(0)
            elif k == DYN_MOVE:
                for _ in range(2):
                    b.put_bl(0)
                    s.put_text("m")
                b.put_bd(1.0)
                b.put_bd(2.0)
                b.put_byte(0)
            else:
                for _ in range(4):
                    b.put_bl(0)
                for _ in range(4):
                    s.put_text("s")
        else:
            b.put_bl(0)
            b.put_bl(0)
            b.put_point(0.0, 0.0, 0.0)
            b.put_bit(0)
            b.put_bl(0)
            if k == DYN_FLIP_GRIP:
                b.put_bl(0)
                b.put_point(1.0, 0.0, 0.0)
            elif k == DYN_ALIGNMENT_GRIP or k == DYN_LINEAR_GRIP:
                b.put_point(1.0, 0.0, 0.0)
        var rec = _make_record(b, s, r, 70, k != DYN_PROXY_NODE)
        assert_true(
            decode_dynamic_node_record(
                rec[0], rec[1], 2013, k, 5, 1, nodes, tags
            )
        )

    # Extra dynamic node error flips
    for m in range(5):
        var b = _BitBuf()
        var s = _BitBuf()
        var r = _BitBuf()
        if m == 1:
            b.put_bs(1)
            b.put_byte(0x49)
        else:
            _put_obj_hdr(b, r, 99 if m == 2 else 5, 2013)
            _put_eval_expr(b, s, -9999, 99 if m == 3 else 1)
            if m == 4:
                s.put_text("extra")  # proxy with strings
        var rec = _make_record(b, s, r, 70, m == 4)
        assert_false(
            decode_dynamic_node_record(
                rec[0],
                rec[1],
                2013,
                DYN_PROXY_NODE if m == 4 else DYN_GENERIC,
                5,
                1,
                nodes,
                tags,
            )
        )

    # Parameter & action error branches (alignment props!=0, linear list_count>4096, base_point props!=0, vis refs/state/r_count overflow, action deps/count overflow, scale trailing!=0)
    for m in range(8):
        var b = _BitBuf()
        var s = _BitBuf()
        var r = _BitBuf()
        var k = DYN_ALIGNMENT
        if m == 0:
            k = DYN_ALIGNMENT
            b.put_bit(0)
            b.put_bit(0)
            b.put_point(0.0, 0.0, 0.0)
            b.put_point(1.0, 0.0, 0.0)
            _put_param_prop(b, s, 1)
            for _ in range(3):
                _put_param_prop(b, s, 0)
            for _ in range(4):
                b.put_bl(0)
            b.put_bs(0)
            b.put_bit(0)
        elif m == 1:
            k = DYN_LINEAR
            b.put_bit(0)
            b.put_bit(0)
            b.put_point(0.0, 0.0, 0.0)
            b.put_point(1.0, 0.0, 0.0)
            for _ in range(4):
                _put_param_prop(b, s, 0)
            for _ in range(4):
                b.put_bl(0)
            b.put_bs(0)
            s.put_text("a")
            s.put_text("b")
            b.put_bd(1.0)
            b.put_bl(0)
            for _ in range(3):
                b.put_bd(0.0)
            b.put_bs(9999)
        elif m == 2:
            k = DYN_BASE_POINT
            b.put_bit(0)
            b.put_bit(0)
            b.put_point(0.0, 0.0, 0.0)
            _put_param_prop(b, s, 0)
            _put_param_prop(b, s, 0)
            b.put_bl(1)  # id_val != 0
            b.put_point(0.0, 0.0, 0.0)
            b.put_point(1.0, 0.0, 0.0)
        elif m == 3:
            k = DYN_VISIBILITY
            b.put_bit(0)
            b.put_bit(0)
            b.put_point(0.0, 0.0, 0.0)
            _put_param_prop(b, s, 0)
            _put_param_prop(b, s, 0)
            b.put_bl(0)
            b.put_bit(0)
            s.put_text("v1")
            s.put_text("v2")
            b.put_bit(0)
            b.put_bl(5)  # refs overflow
        elif m == 4:
            k = DYN_VISIBILITY
            b.put_bit(0)
            b.put_bit(0)
            b.put_point(0.0, 0.0, 0.0)
            _put_param_prop(b, s, 0)
            _put_param_prop(b, s, 0)
            b.put_bl(0)
            b.put_bit(0)
            s.put_text("v1")
            s.put_text("v2")
            b.put_bit(0)
            b.put_bl(0)
            b.put_bl(5000)  # state_count overflow
        elif m == 5:
            k = DYN_VISIBILITY
            b.put_bit(0)
            b.put_bit(0)
            b.put_point(0.0, 0.0, 0.0)
            _put_param_prop(b, s, 0)
            _put_param_prop(b, s, 0)
            b.put_bl(0)
            b.put_bit(0)
            s.put_text("v1")
            s.put_text("v2")
            b.put_bit(0)
            b.put_bl(0)
            b.put_bl(1)
            s.put_text("st")
            b.put_bl(5)  # r_count overflow
        elif m == 6:
            k = DYN_MOVE
            b.put_point(0.0, 0.0, 0.0)
            b.put_bl(5)  # deps overflow
        else:
            k = DYN_SCALE
            b.put_point(0.0, 0.0, 0.0)
            b.put_bl(0)
            b.put_bl(0)
            b.put_point(0.0, 0.0, 0.0)
            b.put_bl(0)
            b.put_bl(0)
            s.put_text("a")
            s.put_text("b")
            b.put_bit(0)
            b.put_point(0.0, 0.0, 0.0)
            for _ in range(3):
                b.put_bl(0)
            for _ in range(3):
                s.put_text("c")
            b.put_byte(1)  # scale trailing != 0
        var rec = _make_record(b, s, r, 70, True)
        var d = MlDecoder(rec[1], record_strings(rec[0], rec[1].body), 2013)
        if m < 6:
            decode_dynamic_parameter(rec[0], d, tags, k, nodes)
        else:
            decode_dynamic_action(rec[0], d, tags, k, nodes)
        assert_true(d.body.failed)


def test_dynamic_remaining_coverage() raises:
    var tags = MlTags()
    var nodes = List[DynNodeLink]()
    nodes.append(DynNodeLink(0, 9, DYN_LINEAR))  # handle==0
    nodes.append(DynNodeLink(10, 1, DYN_LOOKUP_ACTION))
    nodes.append(DynNodeLink(11, 2, DYN_LINEAR))
    var etypes = Dict[Int, Int]()
    etypes[20] = 0x01
    etypes[21] = 0x10  # > 0x06
    etypes[22] = DYN_LINE_TYPE
    etypes[24] = DYN_LINE_TYPE

    # 138: prefix.failed entering decode_dynamic_xdata
    var apps = Dict[Int, String]()
    apps[5] = "AcDbDynamicBlockTrueName"
    assert_false(
        decode_dynamic_xdata(
            List[UInt8](), BitCursor(0, 0, 0, True), apps, tags
        )
    )
    # 156 c1 (chunk.failed with chunk.pos < chunk.end: non-finite double + trailing byte) & 163 (chars=0)
    var xp = _BitBuf()
    var xc = _BitBuf()
    xc.put_byte(0)
    xc.put_le16(0)  # chars = 0 (163 False)
    xc.put_byte(10)
    xc.put_le32(0)
    xc.put_le32(0x7FF00000)  # +Inf -> chunk.failed while pos < end (156 c1)
    xc.put_byte(0)
    var xcb = xc.to_bytes()
    xp.put_bs(len(xcb))
    xp.put_ref(4, 5)
    for bi in range(len(xcb)):
        xp.put_byte(Int(xcb[bi]))
    var xpb = xp.to_bytes()
    assert_false(
        decode_dynamic_xdata(
            xpb, BitCursor(0, 0, len(xp.bits), False), apps, tags
        )
    )

    # 243 (empty nodes), 244 (id==0) & 245 c1 (id==9, handle==0) & 260 (empty string "")
    var empty_nodes = List[DynNodeLink]()
    var lpb0 = _BitBuf()
    var lps0 = _BitBuf()
    lps0.put_text("a")
    lps0.put_text("b")
    lpb0.put_bl(9)
    var lp0rec = _make_record(lpb0, lps0, _BitBuf(), 70, True)
    var lp0d = MlDecoder(
        lp0rec[1], record_strings(lp0rec[0], lp0rec[1].body), 2013
    )
    assert_false(decode_lookup_parameter(lp0rec[0], lp0d, tags, empty_nodes))
    var lpb = _BitBuf()
    var lps = _BitBuf()
    lps.put_text("")
    lps.put_text("b")
    lpb.put_bl(0)
    var lprec = _make_record(lpb, lps, _BitBuf(), 70, True)
    var lpd = MlDecoder(lprec[1], record_strings(lprec[0], lprec[1].body), 2013)
    assert_false(decode_lookup_parameter(lprec[0], lpd, tags, nodes))
    var lp2b = _BitBuf()
    var lp2s = _BitBuf()
    lp2s.put_text("a")
    lp2s.put_text("b")
    lp2b.put_bl(9)  # handle==0 -> 245 c1
    var lp2rec = _make_record(lp2b, lp2s, _BitBuf(), 70, True)
    var lp2d = MlDecoder(
        lp2rec[1], record_strings(lp2rec[0], lp2rec[1].body), 2013
    )
    assert_false(decode_lookup_parameter(lp2rec[0], lp2d, tags, nodes))

    # 298 c0/c1/c6/c7/c8, 313/314, 334/335
    for m in range(8):
        var b = _BitBuf()
        var s = _BitBuf()
        b.put_bl(1)
        b.put_bl(1)
        if m == 2:
            pass  # body.pos >= body.end (c5)
        elif m == 7:
            b.put_bits(0, 8)  # (8-1)//8 = 0 < cols=1 (c6)
        elif m == 4:
            b.put_bits(0, 16)
            s.put_bs(1)
            s.put_le16(13)  # CR in cell -> 313/314
        elif m == 5:
            b.put_bl(2)
            b.put_bl(1)
            b.put_bl(0)
            b.put_bit(0)
            b.put_bit(0)
            s.put_text("cell")
            s.put_bs(1)
            s.put_le16(13)  # CR in col text 305 -> 334/335
            s.put_text("v")
        elif m == 6:
            b.put_bits(0, 16)
            # s empty -> rows*cols + 2*cols > (s.end - s.pos)//2 (298 c8)
        else:
            b.put_bits(0, 16)
        var rec = _make_record(b, s, _BitBuf(), 70, True)
        var sc = record_strings(rec[0], rec[1].body)
        if m == 0:
            rec[1].body.failed = True
        elif m == 1:
            sc.failed = True
        elif m == 3:
            sc.pos = sc.end + 1  # 298 c7
        var d = MlDecoder(rec[1], sc, 2013)
        if m != 3:
            d.body.end = d.strings.pos
        if m == 2 or m == 7:
            d.body.end = d.body.pos + len(b.bits)
        assert_false(decode_lookup_action(rec[0], d, tags, nodes))

    # 357 c0 (d.body.failed entering _read_value_set) & 365/366 (count=2 truncating in loop)
    var vsb = _BitBuf()
    var vss = _BitBuf()
    for _ in range(4):
        vss.put_text("t")
    vsb.put_bd(1.0)
    vsb.put_bl(0)
    vsb.put_bd(0.0)
    vsb.put_bd(1.0)
    vsb.put_bd(1.0)
    vsb.put_bs(2)
    vsb.put_bits(0, 4)  # >= 4 bits for count=2, fails BD '00' on i=0 -> 365/366
    var vsrec = _make_record(vsb, vss, _BitBuf(), 70, True)
    var vsd = MlDecoder(vsrec[1], record_strings(vsrec[0], vsrec[1].body), 2013)
    vsd.body.end = vsd.strings.pos
    assert_false(decode_polar_or_xy_parameter(vsrec[0], vsd, tags, DYN_POLAR))
    var vsfb = _BitBuf()
    var vsfs = _BitBuf()
    for _ in range(4):
        vsfs.put_text("t")
    var vsfrec = _make_record(vsfb, vsfs, _BitBuf(), 70, True)
    var vsfd = MlDecoder(
        vsfrec[1], record_strings(vsfrec[0], vsfrec[1].body), 2013
    )
    vsfd.body.end = vsfd.strings.pos
    assert_false(decode_polar_or_xy_parameter(vsfrec[0], vsfd, tags, DYN_POLAR))

    # 443..503: POLAR_STRETCH remaining MC-DC flips
    for m in range(13):
        var b = _BitBuf()
        var s = _BitBuf()
        var r = _BitBuf()
        for _ in range(6):
            b.put_bl(1)
            s.put_text("p")
        if m == 0:
            pass  # frame_count body.failed (443 c0)
        elif m == 1:
            b.put_bl(2)  # frame_count > body//128 (443 c2)
        elif m == 2:
            b.put_bl(0)  # rotate_count body.failed (455 c0)
        elif m == 3:
            b.put_bl(0)
            b.put_bl(2)  # rotate_count > refs//8 (455 c2)
        elif m == 4:
            b.put_bl(0)
            b.put_bl(1)
            r.put_ref(4, 0)  # rotate h == 0 (464 c0)
        elif m == 5:
            b.put_bl(0)
            b.put_bl(1)
            r.put_ref(4, 21)  # etype 0x10 > 0x06 (468 c1)
        elif m == 6:
            b.put_bl(0)
            b.put_bl(0)  # stretch_count body.failed (474 c0)
        elif m == 7:
            b.put_bl(0)
            b.put_bl(0)
            b.put_bl(2)  # stretch_count > body//2 (474 c2)
        elif m == 8:
            b.put_bl(0)
            b.put_bl(0)
            b.put_bl(2)
            b.put_bits(0, 4)  # stretch_count > refs//8 (474 c3)
        elif m == 9:
            b.put_bl(0)
            b.put_bl(0)
            b.put_bl(0)  # stretch_count=0 (483 False)
            b.put_bl(0)
            b.put_bd(1.0)
            b.put_bd(2.0)
            b.put_bl(0)
        elif m == 10:
            b.put_bl(0)
            b.put_bl(0)
            b.put_bl(1)
            b.put_bits(0, 2)  # allow stretch_count<=body//2
            r.put_ref(4, 0)  # stretch h == 0 (484 c0)
        elif m == 11:
            b.put_bl(0)
            b.put_bl(0)
            b.put_bl(2)
            r.put_ref(4, 22)
            r.put_ref(4, 24)  # 2 distinct stretch handles (492 False)
            b.put_bs(1)
            b.put_bl(0)
            b.put_bs(1)
            b.put_bl(0)
            b.put_bl(0)
            b.put_bd(1.0)
            b.put_bd(2.0)
            b.put_bl(0)
        else:
            b.put_bl(0)
            b.put_bl(0)
            b.put_bl(1)
            r.put_ref(4, 22)
            b.put_bs(0)  # verts <= 0 (498 c0)
        var rec = _make_record(b, s, r, 70, True)
        var d = MlDecoder(rec[1], record_strings(rec[0], rec[1].body), 2013)
        d.body.end = d.strings.pos
        if m == 9 or m == 11:
            assert_true(
                decode_array_or_polar_stretch_action(
                    rec[0], d, tags, DYN_POLAR_STRETCH, nodes, etypes
                )
            )
        else:
            assert_false(
                decode_array_or_polar_stretch_action(
                    rec[0], d, tags, DYN_POLAR_STRETCH, nodes, etypes
                )
            )
    # 498 c2 (verts > body//2) & 503 c1 (v_idx=0 with body.failed)
    for m in range(2):
        var b = _BitBuf()
        var s = _BitBuf()
        var r = _BitBuf()
        for _ in range(6):
            b.put_bl(1)
            s.put_text("p")
        b.put_bl(0)
        b.put_bl(0)
        b.put_bl(1)
        r.put_ref(4, 22)
        b.put_bs(2 if m == 0 else 1)
        b.put_bits(
            0, 2
        )  # m==0: verts=2 > 1; m==1: allow verts=1 then fail BD/BL on '00'
        var rec = _make_record(b, s, r, 70, True)
        var d = MlDecoder(rec[1], record_strings(rec[0], rec[1].body), 2013)
        d.body.end = d.strings.pos
        assert_false(
            decode_array_or_polar_stretch_action(
                rec[0], d, tags, DYN_POLAR_STRETCH, nodes, etypes
            )
        )

    # 627..692: LINEAR list_count (0, overflow, trunc), BASE_POINT props!=0, VISIBILITY (refs.failed, state_count 0/overflow/trunc, r_count refs.failed)
    for m in range(9):
        var b = _BitBuf()
        var s = _BitBuf()
        var r = _BitBuf()
        var k = DYN_LINEAR
        if m < 3:
            k = DYN_LINEAR
            b.put_bit(0)
            b.put_bit(0)
            b.put_point(0.0, 0.0, 0.0)
            b.put_point(1.0, 0.0, 0.0)
            for _ in range(4):
                _put_param_prop(b, s, 0)
            for _ in range(4):
                b.put_bl(0)
            b.put_bs(0)
            s.put_text("a")
            s.put_text("b")
            b.put_bd(1.0)
            b.put_bl(0)
            for _ in range(3):
                b.put_bd(0.0)
            if m == 0:
                b.put_bs(0)  # list_count = 0 (633 False)
            elif m == 1:
                b.put_bs(2)  # list_count > body//2 (627 c1)
            else:
                b.put_bs(2)
                b.put_bits(0, 4)  # list_count=2 truncates -> 634/635
        elif m == 3:
            k = DYN_BASE_POINT
            b.put_bit(0)
            b.put_bit(0)
            b.put_point(0.0, 0.0, 0.0)
            _put_param_prop(b, s, 1)  # props != 0 (656 c0)
            _put_param_prop(b, s, 0)
            b.put_bl(0)
            b.put_point(0.0, 0.0, 0.0)
            b.put_point(1.0, 0.0, 0.0)
        else:
            k = DYN_VISIBILITY
            b.put_bit(0)
            b.put_bit(0)
            b.put_point(0.0, 0.0, 0.0)
            _put_param_prop(b, s, 0)
            _put_param_prop(b, s, 0)
            b.put_bl(0)
            b.put_bit(0)
            s.put_text("v1")
            s.put_text("v2")
            b.put_bit(0)
            b.put_bl(1 if m == 8 else 0)
            if m == 8:
                r.put_byte(0x49)  # fails refs loop -> 669 c0
            if m == 5:
                b.put_bl(0)  # state_count=0
            elif m == 6:
                b.put_bl(2)  # state_count > body//4
            elif m == 7:
                b.put_bl(2)
                # no "st" string -> state 0 fails 303 (d.body.failed=True), state 1 hits 664/665
                b.put_bl(0)
                b.put_bl(0)
                b.put_bits(0, 8)
            elif m == 8:
                b.put_bl(1)
                s.put_text("st")
                b.put_bl(0)
                b.put_bl(
                    0
                )  # >= 4 bits so state_count=1 passes 660 -> reaches 669 c0
        var rec = _make_record(b, s, r, 70, True)
        var d = MlDecoder(rec[1], record_strings(rec[0], rec[1].body), 2013)
        d.body.end = d.strings.pos
        if m == 4:
            d.refs.failed = True
        decode_dynamic_parameter(rec[0], d, tags, k, nodes)

    # 698/699, 703/704, 738 c1
    for m in range(6):
        var b = _BitBuf()
        var s = _BitBuf()
        var r = _BitBuf()
        var k = DYN_LOOKUP_ACTION if m >= 4 else DYN_MOVE
        b.put_point(0.0, 0.0, 0.0)
        if m == 0:
            b.put_bl(0)  # refs.failed
        elif m == 1:
            b.put_bl(0)
            b.put_bl(5000)  # count > 4096
        elif m == 2:
            b.put_bl(0)
            b.put_bl(2)  # count > body//2
        elif m == 3:
            b.put_bl(2)
            r.put_byte(0x49)
            r.put_byte(0x49)  # 2 bytes for deps=2, invalid ref -> 703/704
            b.put_bl(2)
            b.put_bits(0, 4)  # 4 bits for count=2, fails BL on i=0 -> 698/699
        elif m == 4:
            b.put_bl(0)
            b.put_bl(0)
        else:
            b.put_bl(1)
            r.put_byte(0x49)  # sets d.refs.failed inside deps loop -> 738 c1
            b.put_bl(0)
        var rec = _make_record(b, s, r, 70, True)
        var d = MlDecoder(rec[1], record_strings(rec[0], rec[1].body), 2013)
        d.body.end = d.strings.pos
        if m == 0:
            d.refs.failed = True
        if m == 4:
            d.body.failed = True
        decode_dynamic_action(rec[0], d, tags, k, nodes)

    # 775 c4, 788 c2: SORTENTSTABLE remaining flips
    for m in range(9):
        var b = _BitBuf()
        var r = _BitBuf()
        var exp_blk = 5
        if m == 0:
            pass
        elif m == 1:
            b.put_bl(2)
            r.put_ref(4, 5)
        elif m == 2:
            b.put_bl(0)
            r.put_ref(4, 5)
        elif m == 3:
            exp_blk = 0
            b.put_bl(1)
            b.put_bits(0, 8)
            r.put_byte(
                0x49
            )  # returns 0 == exp_blk -> evaluates r.refs.failed (775 c4)
        elif m == 4:
            b.put_bl(1)
            b.put_bits(0, 8)
            r.put_ref(4, 5)
        elif m == 5:
            b.put_bl(1)
            b.put_byte(0x49)
            r.put_ref(4, 5)
            r.put_ref(4, 1)
        elif m == 6:
            b.put_bl(1)
            b.put_ref(4, 1)
            r.put_ref(4, 5)
            r.put_byte(0x49)
        elif m == 7:
            b.put_bl(1)
            b.put_ref(4, 1)
            r.put_ref(4, 5)
            r.put_ref(4, 0)  # member == 0
        else:
            b.put_bl(1)
            b.put_ref(4, 0)  # key == 0 (788 c2)
            r.put_ref(4, 5)
            r.put_ref(4, 1)
        var rec = _make_record(b, _BitBuf(), r, 70, False)
        if m == 2:
            assert_true(decode_sortents_table(rec[0], rec[1], exp_blk, tags))
        else:
            assert_false(decode_sortents_table(rec[0], rec[1], exp_blk, tags))

    # 829 c1, 852 c1, 856 c1: validate_alignment_graph_edges
    var ef1: List[Int] = [1, 1, 2]
    var et1: List[Int] = [9, 4, 1]
    assert_false(validate_alignment_graph_edges(1, 2, 3, 4, ef1, et1))
    var ef2: List[Int] = [2, 1, 1]
    var et2: List[Int] = [9, 3, 4]  # src==grip(2) && dst!=param(1) -> 829 c1
    assert_false(validate_alignment_graph_edges(1, 2, 3, 4, ef2, et2))

    # 963..998: decode_eval_graph_record remaining flips
    for m in range(7):
        var b = _BitBuf()
        var r = _BitBuf()
        _put_obj_hdr(b, r, 5, 2013)
        b.put_bl(0)
        b.put_bl(0)
        if m == 0:
            pass  # count body.failed (963 c0)
        elif m == 1:
            b.put_bl(5000)  # count > 4096 (963 c2)
        elif m == 2:
            b.put_bl(2)  # count > body//14 (963 c3)
        elif m == 3:
            b.put_bl(1)
            b.put_bits(0, 14)  # count > refs//8 (963 c4)
        elif m == 4:
            b.put_bl(1)
            b.put_bl(0)
            b.put_bl(32)
            b.put_bl(0)  # node_id == 0 (980 c1)
            r.put_ref(3, 10)
        elif m == 5:
            b.put_bl(1)
            b.put_bl(0)
            b.put_bl(32)
            b.put_bl(1)
            r.put_ref(3, 10)
            for _ in range(4):
                b.put_bl(0)
            b.put_bl(0)  # edges=0 (995 False)
        else:
            b.put_bl(1)
            b.put_bl(0)
            b.put_bl(32)
            b.put_bl(1)
            r.put_ref(3, 10)
            for _ in range(4):
                b.put_bl(0)
            b.put_bl(1)
            for j in range(10):
                b.put_bl(1 if j == 4 else 0)  # j==4 v>=count (998 c1)
        var rec = _make_record(b, _BitBuf(), r, 70, False)
        var own = 0
        var nh = List[Int]()
        var ni = List[Int]()
        if m == 5:
            assert_true(
                decode_eval_graph_record(
                    rec[0], rec[1], 2013, own, tags, nh, ni
                )
            )
        else:
            assert_false(
                decode_eval_graph_record(
                    rec[0], rec[1], 2013, own, tags, nh, ni
                )
            )
    # 980 c2 (refs.failed in node_h) & 988 c0/c2 (edges body.failed / edges > body//20)
    for m in range(3):
        var b = _BitBuf()
        var r = _BitBuf()
        _put_obj_hdr(b, r, 5, 2013)
        b.put_bl(0)
        b.put_bl(0)
        b.put_bl(1)
        b.put_bl(0)
        b.put_bl(32)
        b.put_bl(1)
        if m == 0:
            r.put_byte(
                0x61
            )  # code=6, len=1, 0 trailing bytes -> node_h=base+1 != 0 with refs.failed=True (957 c2)
        else:
            r.put_ref(3, 10)
            for _ in range(4):
                b.put_bl(0)
            if m == 2:
                b.put_bl(2)  # edges > body//20
        var rec = _make_record(b, _BitBuf(), r, 70, False)
        var own = 0
        var nh = List[Int]()
        var ni = List[Int]()
        assert_false(
            decode_eval_graph_record(rec[0], rec[1], 2013, own, tags, nh, ni)
        )

    # 1022/1023 (non-proxy without strings), 1024 c0 (expected_graph==0), 1049 c6/c7 (POLAR_STRETCH/ARRAY), 1084 c0/c1/c2/c3 (node failure paths)
    var npb = _BitBuf()
    var nprec = _make_record(npb, _BitBuf(), _BitBuf(), 70, False)
    assert_false(
        decode_dynamic_node_record(
            nprec[0], nprec[1], 2013, DYN_GENERIC, 5, 1, nodes, tags
        )
    )
    var pxb = _BitBuf()
    var pxs = _BitBuf()
    var pxr = _BitBuf()
    _put_obj_hdr(pxb, pxr, 5, 2013)
    _put_eval_expr(pxb, pxs, -9999, 1)
    var pxrec = _make_record(pxb, _BitBuf(), pxr, 70, False)
    assert_true(
        decode_dynamic_node_record(
            pxrec[0], pxrec[1], 2013, DYN_PROXY_NODE, 0, 1, nodes, tags
        )
    )
    # 1049 c6 (POLAR_STRETCH) & c7 (ARRAY)
    var ark = _BitBuf()
    var ars = _BitBuf()
    var arr = _BitBuf()
    _put_obj_hdr(ark, arr, 5, 2013)
    _put_eval_expr(ark, ars, -9999, 1)
    _put_block_elem(ark, ars)
    ark.put_point(0.0, 0.0, 0.0)
    ark.put_bl(0)
    ark.put_bl(0)
    for _ in range(4):
        ark.put_bl(0)
    var arrec = _make_record(ark, ars, arr, 70, True)
    assert_false(
        decode_dynamic_node_record(
            arrec[0], arrec[1], 2013, DYN_ARRAY, 5, 1, nodes, tags
        )
    )
    var psk = _BitBuf()
    var pss = _BitBuf()
    var psr = _BitBuf()
    _put_obj_hdr(psk, psr, 5, 2013)
    _put_eval_expr(psk, pss, -9999, 1)
    _put_block_elem(psk, pss)
    psk.put_point(0.0, 0.0, 0.0)
    psk.put_bl(0)
    psk.put_bl(0)
    for _ in range(4):
        psk.put_bl(0)
    var psrec = _make_record(psk, pss, psr, 70, True)
    assert_false(
        decode_dynamic_node_record(
            psrec[0], psrec[1], 2013, DYN_POLAR_STRETCH, 5, 1, nodes, tags
        )
    )
    # 999/1000 (object_header fail), 1001/1002 (owner mismatch), 1005/1006 (expr_id mismatch)
    var ohb = _BitBuf()
    var ohrec = _make_record(ohb, _BitBuf(), _BitBuf(), 70, True)
    assert_false(
        decode_dynamic_node_record(
            ohrec[0], ohrec[1], 2013, DYN_STRETCH, 5, 1, nodes, tags
        )
    )
    var pxrec1 = _make_record(pxb, pxs, pxr, 70, False)
    assert_false(
        decode_dynamic_node_record(
            pxrec1[0], pxrec1[1], 2013, DYN_PROXY_NODE, 999, 1, nodes, tags
        )
    )
    var pxrec2 = _make_record(pxb, pxs, pxr, 70, False)
    assert_false(
        decode_dynamic_node_record(
            pxrec2[0], pxrec2[1], 2013, DYN_PROXY_NODE, 5, 999, nodes, tags
        )
    )
    # 1061 c1 (d.refs.failed with d.body.failed==False)
    var rfb = _BitBuf()
    var rfs = _BitBuf()
    var rfr = _BitBuf()
    _put_obj_hdr(rfb, rfr, 5, 2013)
    _put_eval_expr(rfb, rfs, -9999, 1)
    _put_block_elem(rfb, rfs)
    rfb.put_point(0.0, 0.0, 0.0)
    rfb.put_bl(1)
    rfr.put_byte(0x49)
    rfb.put_bl(0)
    for _ in range(4):
        rfb.put_bl(0)
    for _ in range(4):
        rfs.put_text("s")
    var rfrec = _make_record(rfb, rfs, rfr, 70, True)
    assert_false(
        decode_dynamic_node_record(
            rfrec[0], rfrec[1], 2013, DYN_STRETCH, 5, 1, nodes, tags
        )
    )
    for m in range(3):
        var b = _BitBuf()
        var s = _BitBuf()
        var r = _BitBuf()
        _put_obj_hdr(b, r, 5, 2013)
        _put_eval_expr(b, s, -9999, 1)
        _put_block_elem(b, s)
        b.put_point(0.0, 0.0, 0.0)
        b.put_bl(1 if m == 0 else 0)
        if m == 0:
            r.put_byte(0x49)
        else:
            b.put_bl(0)
            for _ in range(4):
                b.put_bl(0)
            for _ in range(3 if m == 1 else 5):
                s.put_text("s")
        var rec = _make_record(b, s, r, 70, True)
        assert_false(
            decode_dynamic_node_record(
                rec[0], rec[1], 2013, DYN_STRETCH, 5, 1, nodes, tags
            )
        )


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
