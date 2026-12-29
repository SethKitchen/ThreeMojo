# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Unit tests for associative 2D constraint groups and support objects."""

from extensions.drafting.constraints import (
    ASSOC_DIM_BODY,
    ASSOC_GEOM_DEP,
    ASSOC_NETWORK,
    ASSOC_VALUE_DEP,
    ASSOC_VARIABLE,
    ASSOC_WRITE_DEP,
    AssocClassInfo,
    AssocItemMeta,
    CONSTRAINT_CENTER,
    CONSTRAINT_CIRCLE,
    CONSTRAINT_COINCIDENCE,
    CONSTRAINT_COLLINEAR,
    CONSTRAINT_DATUM_LINE,
    CONSTRAINT_DISTANCE,
    CONSTRAINT_EQUAL_LENGTH,
    CONSTRAINT_HORIZONTAL,
    CONSTRAINT_IMPLICIT_POINT,
    CONSTRAINT_LINE,
    CONSTRAINT_MIDPOINT,
    CONSTRAINT_PARALLEL,
    CONSTRAINT_PERPENDICULAR,
    CONSTRAINT_POINT_CURVE,
    ConstraintDependency,
    MAX_CONSTRAINT_CLASSES,
    MAX_CONSTRAINT_DEPS,
    MAX_CONSTRAINT_NODES,
    constraint_class_name,
    decode_assoc_action,
    decode_assoc_dependency,
    decode_assoc_network,
    decode_assoc_proxy_tags,
    decode_assoc_support,
    decode_constraint_group,
    decode_constraint_group_v2,
    is_assoc_proxy_subclass,
    is_assoc_record_complete,
    is_geometry_node,
    parse_constraint_class_name,
    write_assoc_classes_dxf,
)
from extensions.drafting.dwg_objects import BitCursor, ObjectRecord
from extensions.drafting.dwg_stream import MlTags, record_strings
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


def _put_action(
    mut b: _BitBuf,
    mut r: _BitBuf,
    version: Int = 2,
    body_h: Int = 0,
    base_dep: Int = 0,
    owned_idx: Int = -1,
    owned_val: Int = 1,
):
    b.put_bs(version)
    b.put_bl(0)
    r.put_ref(4, 1)
    r.put_ref(3, body_h)
    b.put_bl(0)
    b.put_bl(0)
    b.put_bl(base_dep)
    if version != 1:
        for i in range(4):
            var v = owned_val if i == owned_idx else 0
            if (i & 1) != 0:
                b.put_bl(v)
            else:
                b.put_bs(v)


def test_constraint_names_and_classes() raises:
    for k in range(14):
        var nm = constraint_class_name(k)
        assert_true(nm.byte_length() > 0)
        assert_equal(parse_constraint_class_name(nm), k)
        assert_true(is_assoc_proxy_subclass(nm))
    assert_equal(constraint_class_name(99), "")
    assert_equal(parse_constraint_class_name("Unknown"), -1)
    assert_true(is_geometry_node(CONSTRAINT_LINE))
    assert_true(is_geometry_node(CONSTRAINT_IMPLICIT_POINT))
    assert_true(is_geometry_node(CONSTRAINT_DATUM_LINE))
    assert_true(is_geometry_node(CONSTRAINT_CIRCLE))
    assert_false(is_geometry_node(CONSTRAINT_DISTANCE))
    assert_true(is_assoc_proxy_subclass("AcDbAssocAction"))
    assert_true(is_assoc_proxy_subclass("AcDbAssocNetwork"))
    assert_true(is_assoc_proxy_subclass("AcDbAssocDependency"))
    assert_true(is_assoc_proxy_subclass("AcDbAssocGeomDependency"))
    assert_true(is_assoc_proxy_subclass("AcDbAssocSingleEdgePersSubentId"))
    assert_false(is_assoc_proxy_subclass("Bogus"))

    var out = String()
    var classes = List[AssocClassInfo]()
    classes.append(AssocClassInfo("DXF", "CPP", "APP", 1, 2, True))
    classes.append(AssocClassInfo("DXF2", "CPP2", "APP2", 0, 1, False))
    write_assoc_classes_dxf(out, classes, False)
    assert_true(Bool(out.find("DXF")))
    var out2 = String()
    write_assoc_classes_dxf(out2, classes, True)
    assert_true(Bool(out2.find("DXF2")))


def _put_v2_base(
    mut b: _BitBuf,
    mut r: _BitBuf,
    plane_ref: Int = 0,
    dep_handles: List[Int] = List[Int](),
    next_id: Int = 10,
    root_a: Int = 0,
    root_b: Int = 0,
    has_root: Int = 0,
):
    b.put_bl(2)
    b.put_bit(0)
    b.put_point(0.0, 0.0, 0.0)
    b.put_point(1.0, 0.0, 0.0)
    b.put_point(0.0, 1.0, 0.0)
    r.put_ref(3, plane_ref)
    b.put_bl(len(dep_handles))
    for i in range(len(dep_handles)):
        r.put_ref(3, dep_handles[i])
    b.put_bl(next_id)
    b.put_bl(root_a)
    b.put_bl(root_b)
    b.put_bit(has_root)


def test_decode_constraint_group_v2_full() raises:
    # Full valid v2 graph exercising all node kinds + signed long negative
    var b = _BitBuf()
    var s = _BitBuf()
    var r = _BitBuf()
    var deps: List[Int] = [10, 20, 30]
    _put_v2_base(b, r, dep_handles=deps, next_id=20)
    var names: List[String] = [
        "AcConstrainedBoundedLine",
        "AcConstrainedImplicitPoint",
        "AcConstrainedDatumLine",
        "AcConstrainedCircle",
        "AcPointCurveConstraint",
        "AcPointCoincidenceConstraint",
        "AcParallelConstraint",
        "AcPerpendicularConstraint",
        "AcHorizontalConstraint",
        "AcColinearConstraint",
        "AcCenterPointConstraint",
        "AcDistanceConstraint",
        "AcMidPointConstraint",
        "AcEqualLengthConstraint",
    ]
    b.put_bl(len(names))
    for i in range(len(names)):
        s.put_text(names[i])
    b.put_bl(len(names))
    for i in range(len(names)):
        b.put_bit(0)
        b.put_bl(i + 1)
        b.put_bl(i + 1)
    # Emit each node with symmetric edges: 1 <-> 2 only
    for i in range(len(names)):
        var nid = i + 1
        b.put_bl(nid)
        if nid == 1:
            b.put_bl(1)
            b.put_bl(2)
        elif nid == 2:
            b.put_bl(1)
            b.put_bl(1)
        else:
            b.put_bl(0)
        b.put_byte(1)  # status
        if i <= 3:
            # geometry node
            r.put_ref(4, 10 if i == 0 else 0)
            b.put_bl(
                0xFFFFFFFF if i == 0 else 0
            )  # negative & zero _signed_long
        else:
            b.put_bl(0)  # owner
            b.put_bit(0)
            b.put_bit(1)
        if i == CONSTRAINT_LINE:
            b.put_point(0.0, 0.0, 0.0)
            b.put_point(1.0, 0.0, 0.0)
            b.put_bit(0)
            b.put_point(0.0, 0.0, 0.0)
            b.put_point(1.0, 0.0, 0.0)
        elif i == CONSTRAINT_IMPLICIT_POINT:
            b.put_byte(0)
            b.put_bl(0)
            b.put_bl(1)  # target line node 1
        elif i == CONSTRAINT_DATUM_LINE:
            b.put_point(0.0, 0.0, 0.0)
            b.put_point(1.0, 0.0, 0.0)
        elif i == CONSTRAINT_CIRCLE:
            for _ in range(3):
                b.put_point(0.0, 0.0, 0.0)
            for _ in range(4):
                b.put_bd(1.0)
        elif i == CONSTRAINT_HORIZONTAL:
            b.put_bl(3)  # datum line node 3
        elif i == CONSTRAINT_DISTANCE:
            r.put_ref(5, 20)
            r.put_ref(5, 30)
            b.put_byte(1)
            b.put_point(0.0, 0.0, 0.0)
    var rec = _make_record(b, s, r, 70, True)
    var str_c = record_strings(rec[0], rec[1].body)
    rec[1].body.end = str_c.pos
    var tags = MlTags()
    var out_deps = List[ConstraintDependency]()
    assert_true(
        decode_constraint_group_v2(rec[0], rec[1], str_c, 2018, tags, out_deps)
    )
    assert_equal(len(out_deps), 3)

    # Entry guard flips (327)
    var bad_r = rec[1].copy()
    assert_false(
        decode_constraint_group_v2(rec[0], bad_r, str_c, 2013, tags, out_deps)
    )
    var ft = MlTags()
    ft.failed = True
    assert_false(
        decode_constraint_group_v2(rec[0], bad_r, str_c, 2018, ft, out_deps)
    )
    bad_r.body.failed = True
    assert_false(
        decode_constraint_group_v2(rec[0], bad_r, str_c, 2018, tags, out_deps)
    )
    bad_r = rec[1].copy()
    bad_r.refs.failed = True
    assert_false(
        decode_constraint_group_v2(rec[0], bad_r, str_c, 2018, tags, out_deps)
    )
    bad_r = rec[1].copy()
    var bad_s = BitCursor(0, 0, 0, True)
    assert_false(
        decode_constraint_group_v2(rec[0], bad_r, bad_s, 2018, tags, out_deps)
    )
    bad_s = BitCursor(0, str_c.pos + 1, str_c.end, False)
    assert_false(
        decode_constraint_group_v2(rec[0], bad_r, bad_s, 2018, tags, out_deps)
    )

    # Bad header, plane_ref, dep_count, h=0, dup dep, next_id/root_a/root_b/has_root
    for m in range(13):
        var mb = _BitBuf()
        var ms = _BitBuf()
        var mr = _BitBuf()
        if m == 0:
            mb.put_bl(1)
        elif m == 1:
            mb.put_bl(2)
            mb.put_bit(1)
        elif m == 2:
            _put_v2_base(mb, mr, plane_ref=1)
        elif m == 3:
            _put_v2_base(mb, mr)
            mr = _BitBuf()
            mr.put_ref(4, 0)  # wrong wire kind
        elif m == 4:
            mb.put_bl(2)
            mb.put_bit(0)
            mb.put_point(0.0, 0.0, 0.0)
            mb.put_point(1.0, 0.0, 0.0)
            mb.put_point(0.0, 1.0, 0.0)
            mr.put_ref(3, 0)
            mb.put_bl(0xFFFFFFFF)  # dep_count < 0
        elif m == 5:
            mb.put_bl(2)
            mb.put_bit(0)
            mb.put_point(0.0, 0.0, 0.0)
            mb.put_point(1.0, 0.0, 0.0)
            mb.put_point(0.0, 1.0, 0.0)
            mr.put_ref(3, 0)
            mb.put_bl(MAX_CONSTRAINT_DEPS + 1)
        elif m == 6:
            mb.put_bl(2)
            mb.put_bit(0)
            mb.put_point(0.0, 0.0, 0.0)
            mb.put_point(1.0, 0.0, 0.0)
            mb.put_point(0.0, 1.0, 0.0)
            mr.put_ref(3, 0)
            mb.put_bl(1)  # dep_count > refs//8
        elif m == 7:
            var d0: List[Int] = [0]
            _put_v2_base(mb, mr, dep_handles=d0)
        elif m == 8:
            var dd: List[Int] = [5, 5]
            _put_v2_base(mb, mr, dep_handles=dd)
        elif m == 9:
            _put_v2_base(mb, mr, next_id=0xFFFFFFFF)
        elif m == 10:
            _put_v2_base(mb, mr, root_a=1)
        elif m == 11:
            _put_v2_base(mb, mr, root_b=1)
        else:
            _put_v2_base(mb, mr, has_root=1)
        var mr2 = _make_record(mb, ms, mr, 70, True)
        var mc = record_strings(mr2[0], mr2[1].body)
        mr2[1].body.end = mc.pos
        assert_false(
            decode_constraint_group_v2(mr2[0], mr2[1], mc, 2018, tags, out_deps)
        )

    # Class & node error paths + unused dep + asymmetric + node field errors
    for m in range(26):
        var mb = _BitBuf()
        var ms = _BitBuf()
        var mr = _BitBuf()
        var dlist: List[Int] = [10] if m == 20 else List[Int]()
        if m == 21 or m == 22:
            dlist = [10, 20, 30]
        elif m == 23 or m == 24:
            dlist = [10, 20]
        _put_v2_base(mb, mr, dep_handles=dlist, next_id=5)
        if m == 0:
            mb.put_bl(MAX_CONSTRAINT_CLASSES + 1)
        elif m == 1:
            mb.put_bl(1)
            ms.put_text("BadClass")
        elif m == 2:
            mb.put_bl(1)  # s.failed (no string)
        elif m == 3:
            mb.put_bl(0)
            ms.put_text("Extra")  # s.pos != s.end
        elif m == 4:
            mb.put_bl(0)
            mb.put_bl(0xFFFFFFFF)  # node_count < 0
        elif m == 5:
            mb.put_bl(0)
            mb.put_bl(MAX_CONSTRAINT_NODES + 1)
        elif m == 6:
            mb.put_bl(0)
            mb.put_bl(1)  # node_count > body//5
        elif m == 7:
            mb.put_bl(1)
            ms.put_text("AcConstrainedBoundedLine")
            mb.put_bl(1)
            mb.put_bit(1)  # node flag != 0
            mb.put_bl(1)
            mb.put_bl(1)
        elif m == 8:
            mb.put_bl(1)
            ms.put_text("AcConstrainedBoundedLine")
            mb.put_bl(1)
            mb.put_bit(0)
            mb.put_bl(0)  # cls_ord <= 0
            mb.put_bl(1)
        elif m == 9:
            mb.put_bl(1)
            ms.put_text("AcConstrainedBoundedLine")
            mb.put_bl(1)
            mb.put_bit(0)
            mb.put_bl(2)  # cls_ord > len(classes)
            mb.put_bl(1)
        elif m == 10:
            mb.put_bl(1)
            ms.put_text("AcConstrainedBoundedLine")
            mb.put_bl(1)
            mb.put_bit(0)
            mb.put_bl(1)
            mb.put_bl(0)  # node_id <= 0
        elif m == 11:
            mb.put_bl(1)
            ms.put_text("AcConstrainedBoundedLine")
            mb.put_bl(1)
            mb.put_bit(0)
            mb.put_bl(1)
            mb.put_bl(9)  # node_id >= next_id
        elif m == 12:
            mb.put_bl(1)
            ms.put_text("AcConstrainedBoundedLine")
            mb.put_bl(2)
            mb.put_bit(0)
            mb.put_bl(1)
            mb.put_bl(1)
            mb.put_bit(0)
            mb.put_bl(1)
            mb.put_bl(1)  # dup node_id
        elif m == 13:
            # unknown cur_id
            mb.put_bl(1)
            ms.put_text("AcConstrainedBoundedLine")
            mb.put_bl(1)
            mb.put_bit(0)
            mb.put_bl(1)
            mb.put_bl(1)
            mb.put_bl(2)
            mb.put_bl(0)
        elif m == 14:
            # dup cur_id
            mb.put_bl(1)
            ms.put_text("AcParallelConstraint")
            mb.put_bl(2)
            for ni in range(1, 3):
                mb.put_bit(0)
                mb.put_bl(1)
                mb.put_bl(ni)
            mb.put_bl(1)
            mb.put_bl(0)
            mb.put_byte(0)
            mb.put_bl(0)
            mb.put_bit(0)
            mb.put_bit(1)
            mb.put_bl(1)
            mb.put_bl(0)
        elif m == 15:
            # bad deg (< 0, >= node_count, > body//2)
            mb.put_bl(1)
            ms.put_text("AcParallelConstraint")
            mb.put_bl(1)
            mb.put_bit(0)
            mb.put_bl(1)
            mb.put_bl(1)
            mb.put_bl(1)
            mb.put_bl(0xFFFFFFFF)
        elif m == 16:
            mb.put_bl(1)
            ms.put_text("AcParallelConstraint")
            mb.put_bl(1)
            mb.put_bit(0)
            mb.put_bl(1)
            mb.put_bl(1)
            mb.put_bl(1)
            mb.put_bl(1)  # deg >= node_count
        elif m == 17:
            # unknown nbr / self nbr / dup nbr
            mb.put_bl(1)
            ms.put_text("AcParallelConstraint")
            mb.put_bl(2)
            for ni in range(1, 3):
                mb.put_bit(0)
                mb.put_bl(1)
                mb.put_bl(ni)
            mb.put_bl(1)
            mb.put_bl(1)
            mb.put_bl(1)  # self edge
        elif m == 18:
            # dup edge
            mb.put_bl(1)
            ms.put_text("AcParallelConstraint")
            mb.put_bl(3)
            for ni in range(1, 4):
                mb.put_bit(0)
                mb.put_bl(1)
                mb.put_bl(ni)
            mb.put_bl(1)
            mb.put_bl(2)
            mb.put_bl(2)
            mb.put_bl(2)  # dup
        elif m == 19:
            # asymmetric edges
            mb.put_bl(1)
            ms.put_text("AcParallelConstraint")
            mb.put_bl(2)
            for ni in range(1, 3):
                mb.put_bit(0)
                mb.put_bl(1)
                mb.put_bl(ni)
            for ni in range(1, 3):
                mb.put_bl(ni)
                mb.put_bl(1 if ni == 1 else 0)
                if ni == 1:
                    mb.put_bl(2)
                mb.put_byte(0)
                mb.put_bl(0)
                mb.put_bit(0)
                mb.put_bit(1)
        elif m == 20:
            # unused dep
            mb.put_bl(0)
            mb.put_bl(0)
        elif m == 21:
            # distance bad dim_h (dup role) & same role ok
            mb.put_bl(1)
            ms.put_text("AcDistanceConstraint")
            mb.put_bl(1)
            mb.put_bit(0)
            mb.put_bl(1)
            mb.put_bl(1)
            mb.put_bl(1)
            mb.put_bl(0)
            mb.put_byte(0)
            mb.put_bl(0)
            mb.put_bit(0)
            mb.put_bit(1)
            mr.put_ref(5, 20)
            mr.put_ref(5, 20)  # role conflict
            mb.put_byte(1)
            mb.put_point(0.0, 0.0, 0.0)
        elif m == 22:
            # distance bad mode != 1
            mb.put_bl(1)
            ms.put_text("AcDistanceConstraint")
            mb.put_bl(1)
            mb.put_bit(0)
            mb.put_bl(1)
            mb.put_bl(1)
            mb.put_bl(1)
            mb.put_bl(0)
            mb.put_byte(0)
            mb.put_bl(0)
            mb.put_bit(0)
            mb.put_bit(1)
            mr.put_ref(5, 20)
            mr.put_ref(5, 30)
            mb.put_byte(2)
        elif m == 23:
            # distance val_h not in deps
            mb.put_bl(1)
            ms.put_text("AcDistanceConstraint")
            mb.put_bl(1)
            mb.put_bit(0)
            mb.put_bl(1)
            mb.put_bl(1)
            mb.put_bl(1)
            mb.put_bl(0)
            mb.put_byte(0)
            mb.put_bl(0)
            mb.put_bit(0)
            mb.put_bit(1)
            mr.put_ref(5, 99)
            mr.put_ref(5, 20)
            mb.put_byte(1)
        elif m == 24:
            # geom dep not found + non-geom owner != 0
            mb.put_bl(1)
            ms.put_text("AcConstrainedBoundedLine")
            mb.put_bl(1)
            mb.put_bit(0)
            mb.put_bl(1)
            mb.put_bl(1)
            mb.put_bl(1)
            mb.put_bl(0)
            mb.put_byte(0)
            mr.put_ref(4, 99)
            mb.put_bl(0)
        else:
            # trailing ref byte nonzero
            mb.put_bl(0)
            mb.put_bl(0)
            mr.put_byte(1)
        var mr2 = _make_record(mb, ms, mr, 70, True)
        var mc = record_strings(mr2[0], mr2[1].body)
        mr2[1].body.end = mc.pos
        assert_false(
            decode_constraint_group_v2(mr2[0], mr2[1], mc, 2018, tags, out_deps)
        )

    # Extra tiny v2 flips: implicit point bad target, horizontal bad target, non-geom nonzero owner, deg<0/deg>body//2, dup dep role ok
    for m in range(6):
        var mb = _BitBuf()
        var ms = _BitBuf()
        var mr = _BitBuf()
        var dl: List[Int] = [10] if m == 5 else List[Int]()
        _put_v2_base(mb, mr, dep_handles=dl, next_id=5)
        if m == 0:
            mb.put_bl(1)
            ms.put_text("AcParallelConstraint")
            mb.put_bl(1)
            mb.put_bit(0)
            mb.put_bl(1)
            mb.put_bl(1)
            mb.put_bl(1)
            mb.put_bl(0)
            mb.put_byte(0)
            mb.put_bl(1)  # non-geom owner != 0
        elif m == 1:
            mb.put_bl(1)
            ms.put_text("AcConstrainedImplicitPoint")
            mb.put_bl(1)
            mb.put_bit(0)
            mb.put_bl(1)
            mb.put_bl(1)
            mb.put_bl(1)
            mb.put_bl(0)
            mb.put_byte(0)
            mr.put_ref(4, 0)
            mb.put_bl(0)
            mb.put_byte(0)
            mb.put_bl(0)
            mb.put_bl(99)  # missing target
        elif m == 2:
            mb.put_bl(2)
            ms.put_text("AcConstrainedImplicitPoint")
            ms.put_text("AcParallelConstraint")
            mb.put_bl(2)
            mb.put_bit(0)
            mb.put_bl(1)
            mb.put_bl(1)
            mb.put_bit(0)
            mb.put_bl(2)
            mb.put_bl(2)
            mb.put_bl(1)
            mb.put_bl(0)
            mb.put_byte(0)
            mr.put_ref(4, 0)
            mb.put_bl(0)
            mb.put_byte(0)
            mb.put_bl(0)
            mb.put_bl(2)  # non-geom target
        elif m == 3:
            mb.put_bl(1)
            ms.put_text("AcHorizontalConstraint")
            mb.put_bl(1)
            mb.put_bit(0)
            mb.put_bl(1)
            mb.put_bl(1)
            mb.put_bl(1)
            mb.put_bl(0)
            mb.put_byte(0)
            mb.put_bl(0)
            mb.put_bit(0)
            mb.put_bit(1)
            mb.put_bl(99)  # missing target
        elif m == 4:
            mb.put_bl(2)
            ms.put_text("AcHorizontalConstraint")
            ms.put_text("AcConstrainedBoundedLine")
            mb.put_bl(2)
            mb.put_bit(0)
            mb.put_bl(1)
            mb.put_bl(1)
            mb.put_bit(0)
            mb.put_bl(2)
            mb.put_bl(2)
            mb.put_bl(1)
            mb.put_bl(0)
            mb.put_byte(0)
            mb.put_bl(0)
            mb.put_bit(0)
            mb.put_bit(1)
            mb.put_bl(2)  # non-datum target
        else:
            # 2 lines sharing same dep handle 10 (role == DEP_ROLE_GEOMETRY twice -> OK)
            mb.put_bl(1)
            ms.put_text("AcConstrainedBoundedLine")
            mb.put_bl(2)
            mb.put_bit(0)
            mb.put_bl(1)
            mb.put_bl(1)
            mb.put_bit(0)
            mb.put_bl(1)
            mb.put_bl(2)
            for ni in range(1, 3):
                mb.put_bl(ni)
                mb.put_bl(0)
                mb.put_byte(0)
                mr.put_ref(4, 10)
                mb.put_bl(0)
                mb.put_point(0.0, 0.0, 0.0)
                mb.put_point(1.0, 0.0, 0.0)
                mb.put_bit(0)
                mb.put_point(0.0, 0.0, 0.0)
                mb.put_point(1.0, 0.0, 0.0)
        var mr2 = _make_record(mb, ms, mr, 70, True)
        var mc = record_strings(mr2[0], mr2[1].body)
        mr2[1].body.end = mc.pos
        if m == 5:
            assert_true(
                decode_constraint_group_v2(
                    mr2[0], mr2[1], mc, 2018, tags, out_deps
                )
            )
        else:
            assert_false(
                decode_constraint_group_v2(
                    mr2[0], mr2[1], mc, 2018, tags, out_deps
                )
            )

    # deg > (end - pos) // 2 + unknown nbr + trailing body + valid deg with empty tail
    var dbg = _BitBuf()
    var dgs = _BitBuf()
    var dgr = _BitBuf()
    _put_v2_base(dbg, dgr, next_id=5)
    dbg.put_bl(1)
    dgs.put_text("AcParallelConstraint")
    dbg.put_bl(3)
    for ni in range(1, 4):
        dbg.put_bit(0)
        dbg.put_bl(1)
        dbg.put_bl(ni)
    dbg.put_bl(1)
    dbg.put_bl(2)  # deg=2, 0 bits left
    var dgr2 = _make_record(dbg, dgs, dgr, 70, True)
    var dgc = record_strings(dgr2[0], dgr2[1].body)
    dgr2[1].body.end = dgc.pos
    assert_false(
        decode_constraint_group_v2(dgr2[0], dgr2[1], dgc, 2018, tags, out_deps)
    )

    var nb = _BitBuf()
    var ns = _BitBuf()
    var nr = _BitBuf()
    _put_v2_base(nb, nr, next_id=5)
    nb.put_bl(1)
    ns.put_text("AcParallelConstraint")
    nb.put_bl(2)
    for ni in range(1, 3):
        nb.put_bit(0)
        nb.put_bl(1)
        nb.put_bl(ni)
    nb.put_bl(1)
    nb.put_bl(1)
    nb.put_bl(99)  # unknown nbr
    var nr2 = _make_record(nb, ns, nr, 70, True)
    var nc = record_strings(nr2[0], nr2[1].body)
    nr2[1].body.end = nc.pos
    assert_false(
        decode_constraint_group_v2(nr2[0], nr2[1], nc, 2018, tags, out_deps)
    )


def test_decode_assoc_support_full() raises:
    var tags = MlTags()
    # 1) ASSOC_VARIABLE valid (int & real variants, with 1 link)
    for vm in range(2):
        var b = _BitBuf()
        var s = _BitBuf()
        var r = _BitBuf()
        _put_action(b, r, version=2)
        b.put_bs(2)
        for _ in range(4):
            s.put_text("v")
        if vm == 0:
            b.put_bs(90)
            b.put_bl(7)
        else:
            b.put_bs(40)
            b.put_bd(1.5)
        b.put_bit(0)
        b.put_bit(0)
        b.put_bl(1)
        r.put_ref(4, 15)
        b.put_bl(0)
        var rec = _make_record(b, s, r, 70, True)
        var item = AssocItemMeta(ASSOC_VARIABLE, 70)
        assert_true(decode_assoc_support(rec[0], rec[1], 2018, tags, item))
        assert_equal(len(item.links), 1)

    # 2) ASSOC_DIM_BODY valid
    var db = _BitBuf()
    var ds = _BitBuf()
    var dr = _BitBuf()
    db.put_bs(1)
    db.put_bs(1)
    ds.put_text("d1")
    db.put_bs(1)
    var drec = _make_record(db, ds, dr, 70, True)
    var ditem = AssocItemMeta(ASSOC_DIM_BODY, 70)
    assert_true(decode_assoc_support(drec[0], drec[1], 2018, tags, ditem))

    # 3) ASSOC_VALUE_DEP valid (both variants)
    for vm in range(2):
        var b = _BitBuf()
        var s = _BitBuf()
        var r = _BitBuf()
        b.put_bs(2)
        b.put_bl(0)
        b.put_bit(1)
        b.put_bit(0)
        b.put_bit(0)
        b.put_bit(0)
        b.put_bl(0)
        r.put_ref(4, 10)
        b.put_bit(0)
        r.put_ref(4, 0)
        r.put_ref(4, 0)
        r.put_ref(3, 0)
        b.put_bl(0)
        b.put_bs(0)
        s.put_text("p")
        if vm == 0:
            b.put_bs(90)
            b.put_bl(3)
        else:
            b.put_bs(40)
            b.put_bd(2.0)
        var rec = _make_record(b, s, r, 70, True)
        var item = AssocItemMeta(ASSOC_VALUE_DEP, 70)
        assert_true(decode_assoc_support(rec[0], rec[1], 2018, tags, item))

    # 4) ASSOC_WRITE_DEP valid
    var wb = _BitBuf()
    var wr = _BitBuf()
    wb.put_bs(2)
    wb.put_bl(0)
    wb.put_bit(0)
    wb.put_bit(1)
    wb.put_bit(0)
    wb.put_bit(0)
    wb.put_bl(0)
    wr.put_ref(4, 10)
    wb.put_bit(0)
    wr.put_ref(4, 0)
    wr.put_ref(4, 0)
    wr.put_ref(3, 0)
    wb.put_bl(0)
    wb.put_bit(0)  # has_strings = 0
    var wrec = _make_record(wb, _BitBuf(), wr, 70, False)
    var witem = AssocItemMeta(ASSOC_WRITE_DEP, 70)
    assert_true(decode_assoc_support(wrec[0], wrec[1], 2018, tags, witem))

    # 5) ASSOC_GEOM_DEP flags=1 & flags=3
    for fl in range(2):
        var b = _BitBuf()
        var r = _BitBuf()
        b.put_bs(2)
        b.put_bl(0)
        b.put_bit(1)
        b.put_bit(0)
        b.put_bit(0)
        b.put_bit(0)
        b.put_bl(0)
        r.put_ref(4, 10)
        b.put_bit(0)
        r.put_ref(4, 0)
        r.put_ref(4, 0)
        r.put_ref(3, 0)
        b.put_bl(0)
        b.put_bs(0)
        b.put_bit(0)
        b.put_bit(0)
        if fl == 0:
            b.put_bl(1)
            b.put_bit(0)
        else:
            b.put_bl(3)
            b.put_bs(0)
            b.put_bl(1)
            b.put_bl(2)
            b.put_bit(0)
        b.put_bit(0)  # has_strings = 0
        var rec = _make_record(b, _BitBuf(), r, 70, False)
        var item = AssocItemMeta(ASSOC_GEOM_DEP, 70)
        assert_true(decode_assoc_support(rec[0], rec[1], 2018, tags, item))

    # 6) Entry & error paths for decode_assoc_support
    var it = AssocItemMeta(ASSOC_VARIABLE, 70)
    assert_false(decode_assoc_support(drec[0], drec[1], 2013, tags, it))
    var ft = MlTags()
    ft.failed = True
    assert_false(decode_assoc_support(drec[0], drec[1], 2018, ft, it))
    var br = drec[1].copy()
    br.body.failed = True
    assert_false(decode_assoc_support(drec[0], br, 2018, tags, it))
    br = drec[1].copy()
    br.refs.failed = True
    assert_false(decode_assoc_support(drec[0], br, 2018, tags, it))
    br = drec[1].copy()
    br.body.pos = br.body.end
    assert_false(decode_assoc_support(drec[0], br, 2018, tags, it))
    var bad_it = AssocItemMeta(ASSOC_NETWORK, 70)
    assert_false(decode_assoc_support(drec[0], drec[1], 2018, tags, bad_it))
    # has_strings mismatch
    assert_false(decode_assoc_support(wrec[0], wrec[1], 2018, tags, it))
    # strings.failed (single 1 bit with len < 17)
    var sb = _BitBuf()
    sb.put_bit(1)
    var srec = _make_record(sb, _BitBuf(), _BitBuf(), 70, False)
    assert_false(decode_assoc_support(srec[0], srec[1], 2018, tags, it))
    # ASSOC_VARIABLE failures (action, ver, names, variant, flag, count, lh==0)
    for m in range(10):
        var b = _BitBuf()
        var s = _BitBuf()
        var r = _BitBuf()
        if m == 0:
            b.put_bs(9)
        else:
            _put_action(b, r, version=2)
            b.put_bs(1 if m == 1 else 2)
            for _ in range(3 if m == 2 else 4):
                s.put_text("v")
            if m == 3:
                b.put_bs(99)  # bad variant
            else:
                b.put_bs(90)
                b.put_bl(1)
                b.put_bit(1 if m == 4 else 0)
                b.put_bit(0)
                if m == 5:
                    b.put_bl(MAX_CONSTRAINT_DEPS + 1)
                elif m == 6:
                    b.put_bl(1)  # count > refs//8
                elif m == 7:
                    b.put_bl(1)
                    r.put_ref(4, 0)  # lh == 0
                elif m == 8:
                    b.put_bl(0)
                    s.put_text("extra")  # strings.pos != end
                else:
                    b.put_bl(1)
                    r.put_byte(0x49)  # length 9 > 7 -> r.refs.failed
        var rec = _make_record(b, s, r, 70, True)
        var vit = AssocItemMeta(ASSOC_VARIABLE, 70)
        assert_false(decode_assoc_support(rec[0], rec[1], 2018, tags, vit))
    # DIM_BODY failures
    for m in range(4):
        var b = _BitBuf()
        var s = _BitBuf()
        b.put_bs(2 if m == 0 else 1)
        b.put_bs(2 if m == 1 else 1)
        if m != 2:
            s.put_text("d")
        b.put_bs(2 if m == 3 else 1)
        var rec = _make_record(b, s, _BitBuf(), 70, True)
        var dit = AssocItemMeta(ASSOC_DIM_BODY, 70)
        assert_false(decode_assoc_support(rec[0], rec[1], 2018, tags, dit))
    # VALUE_DEP / GEOM_DEP failures
    for m in range(8):
        var b = _BitBuf()
        var s = _BitBuf()
        var r = _BitBuf()
        b.put_bs(1 if m == 0 else 2)
        b.put_bl(0)
        b.put_bit(0)
        b.put_bit(0)
        b.put_bit(0)
        b.put_bit(0)
        b.put_bl(0)
        r.put_ref(4, 10)
        b.put_bit(1 if m == 1 else 0)
        r.put_ref(4, 0)
        r.put_ref(4, 0)
        r.put_ref(3, 0)
        b.put_bl(0)
        var kind = ASSOC_VALUE_DEP if m < 4 else ASSOC_GEOM_DEP
        if kind == ASSOC_VALUE_DEP:
            b.put_bs(1 if m == 2 else 0)
            if m != 3:
                s.put_text("p")
            b.put_bs(99)
        else:
            b.put_bs(1 if m == 4 else 0)
            b.put_bit(0)
            b.put_bit(1 if m == 5 else 0)
            b.put_bl(2 if m == 6 else 3)
            b.put_bs(1)
            b.put_bit(0)  # has_strings = 0
        var rec = _make_record(b, s, r, 70, kind == ASSOC_VALUE_DEP)
        var git = AssocItemMeta(kind, 70)
        assert_false(decode_assoc_support(rec[0], rec[1], 2018, tags, git))


def test_action_network_dependency_proxy() raises:
    var tags = MlTags()
    # decode_assoc_action v2010 & v2018 + errors
    for vm in range(6):
        var b = _BitBuf()
        var r = _BitBuf()
        var ver = 2010 if vm == 0 else 2018
        if vm == 0:
            _put_action(b, r, version=1)
        elif vm == 1:
            _put_action(b, r, version=2)
        elif vm == 2:
            _put_action(b, r, version=9)
        elif vm == 3:
            _put_action(b, r, version=2, body_h=1)
        elif vm == 4:
            _put_action(b, r, version=2, base_dep=1)
        else:
            _put_action(b, r, version=2, owned_idx=1, owned_val=1)
        var rec = _make_record(b, _BitBuf(), r, 70, False)
        var owner = 0
        if vm < 2:
            assert_true(decode_assoc_action(rec[0], rec[1], ver, tags, owner))
        else:
            assert_false(decode_assoc_action(rec[0], rec[1], ver, tags, owner))

    # decode_assoc_network valid (owned & unowned) + errors
    for vm in range(5):
        var b = _BitBuf()
        var r = _BitBuf()
        var owner = 0
        var links = List[Int]()
        var mask = 0
        if vm == 1:
            _put_action(b, r, version=9)
        else:
            _put_action(b, r, version=2)
            b.put_bs(1 if vm == 2 else 0)
            b.put_bl(0)
            if vm == 3:
                b.put_bl(65)
            else:
                b.put_bl(2)
                b.put_bit(1)
                r.put_ref(3, 5)
                b.put_bit(0)
                r.put_ref(4, 6)
                b.put_bl(1 if vm == 4 else 0)
        var rec = _make_record(b, _BitBuf(), r, 70, False)
        if vm == 0:
            assert_true(
                decode_assoc_network(
                    rec[0], rec[1], 2018, tags, owner, links, mask
                )
            )
            assert_equal(mask, 1)
        else:
            assert_false(
                decode_assoc_network(
                    rec[0], rec[1], 2018, tags, owner, links, mask
                )
            )

    # decode_assoc_dependency v2010 & v2018 + errors
    for vm in range(9):
        var b = _BitBuf()
        var s = _BitBuf()
        var r = _BitBuf()
        var ver = 2010 if vm < 3 else 2018
        if ver == 2010:
            if vm == 1:
                pass  # missing strings
            else:
                s.put_text(
                    "Bad" if vm == 2 else "AcDbAssocSingleEdgePersSubentId"
                )
        b.put_bs(1 if vm == 4 else 2)
        b.put_bl(0)
        for _ in range(4):
            b.put_bit(0)
        b.put_bl(0)
        r.put_ref(4, 10)
        b.put_bit(1 if vm == 5 else 0)
        r.put_ref(4, 1 if vm == 6 else 0)
        r.put_ref(4, 0)
        r.put_ref(3, 0)
        b.put_bl(0)
        b.put_bs(0)
        b.put_bit(0)
        if ver != 2010:
            b.put_bit(1 if vm == 7 else 0)
            b.put_bl(2 if vm == 8 else 1)
        b.put_bit(0)
        var rec = _make_record(b, s, r, 70, vm != 1 and ver == 2010)
        var th = 0
        if vm == 0 or vm == 3:
            assert_true(decode_assoc_dependency(rec[0], rec[1], ver, tags, th))
        else:
            assert_false(decode_assoc_dependency(rec[0], rec[1], ver, tags, th))

    # is_assoc_record_complete false paths
    var rc = ObjectRecord()
    rc.body = BitCursor(0, 0, 0, True)
    assert_false(is_assoc_record_complete(rc))
    rc.body = BitCursor(0, 0, 0, False)
    rc.refs = BitCursor(0, 0, 0, True)
    assert_false(is_assoc_record_complete(rc))
    rc.refs = BitCursor(0, 0, 0, False)
    rc.body = BitCursor(0, 0, 1, False)
    assert_false(is_assoc_record_complete(rc))
    rc.body = BitCursor(0, 0, 0, False)
    rc.refs = BitCursor(0, 0, 8, False)
    assert_false(is_assoc_record_complete(rc))

    # decode_assoc_proxy_tags valid (all codes) + errors
    for vm in range(8):
        var b = _BitBuf()
        var s = _BitBuf()
        var r = _BitBuf()
        b.put_bl(30 if vm == 1 else 31)
        b.put_bl(256 if vm == 2 else 1)
        b.put_bit(0 if vm == 3 else 1)
        if vm != 4:
            for _ in range(4):
                b.put_bs(0)
            s.put_text("bad:x" if vm == 5 else "cn:test")
            if vm == 6:
                b.put_bs(100)
                s.put_text("NotAllowed")
            elif vm == 7:
                b.put_bs(999)
            else:
                b.put_bs(100)
                s.put_text("AcDbAssocAction")
                b.put_bs(1)
                s.put_text("AcParallelConstraint")
                b.put_bs(330)
                r.put_ref(4, 1)
                b.put_bs(360)
                r.put_ref(3, 2)
                b.put_bs(90)
                b.put_bl(3)
                b.put_bs(70)
                b.put_bs(4)
                b.put_bs(280)
                b.put_bs(5)
                b.put_bs(290)
                b.put_bs(6)
                b.put_bs(10)
                b.put_point(1.0, 2.0, 3.0)
                b.put_bs(11)
                b.put_point(4.0, 5.0, 6.0)
                b.put_bs(40)
                b.put_bd(7.0)
                b.put_bs(0)
        var rec = _make_record(b, s, r, 70, vm != 4)
        var pt = MlTags()
        if vm == 0:
            assert_true(decode_assoc_proxy_tags(rec[0], rec[1], pt))
        else:
            assert_false(decode_assoc_proxy_tags(rec[0], rec[1], pt))
    # out_tags.failed on proxy tags
    var pb = _BitBuf()
    var ps = _BitBuf()
    pb.put_bl(31)
    pb.put_bl(1)
    pb.put_bit(1)
    for _ in range(4):
        pb.put_bs(0)
    ps.put_text("cn:t")
    pb.put_bs(0)
    var prec = _make_record(pb, ps, _BitBuf(), 70, True)
    var ptf = MlTags()
    ptf.failed = True
    assert_false(decode_assoc_proxy_tags(prec[0], prec[1], ptf))


def _put_cg_header(
    mut b: _BitBuf,
    mut r: _BitBuf,
    ver: Int,
    plane_count: Int = 2,
    plane_flag: Int = 0,
    bad_axis: Int = -1,
    plane_h: Int = 0,
    dep_count: Int = 0,
    trailing_a: Int = 0,
    trailing_b: Int = 0,
    trailing_f: Int = 0,
):
    _put_action(b, r, version=1 if ver == 2010 else 2)
    b.put_bl(plane_count)
    b.put_bit(plane_flag)
    for i in range(3):
        var x = 1.0 if i == 1 else 0.0
        var y = 1.0 if i == 2 else 0.0
        var z = 0.0
        if i == bad_axis:
            x += 1.0
        b.put_point(x, y, z)
    r.put_ref(3, plane_h)
    b.put_bl(dep_count)
    for _ in range(dep_count if dep_count <= MAX_CONSTRAINT_DEPS else 0):
        r.put_ref(3, 5)
    b.put_bl(0)
    if ver != 2010:
        b.put_bl(trailing_a)
        b.put_bl(trailing_b)
        b.put_bit(trailing_f)


def test_decode_constraint_group_full() raises:
    var tags = MlTags()
    var owner = 0
    var deps = List[Int]()

    # Valid modern 2018 with circle, line, implicit point, coincidence
    var b = _BitBuf()
    var s = _BitBuf()
    var r = _BitBuf()
    _put_cg_header(b, r, 2018, dep_count=1)
    b.put_bl(4)
    s.put_text("AcConstrainedCircle")
    s.put_text("AcConstrainedBoundedLine")
    s.put_text("AcConstrainedImplicitPoint")
    s.put_text("AcPointCoincidenceConstraint")
    b.put_bl(4)
    for i in range(4):
        b.put_bit(0)
        b.put_bl(i + 1)
        b.put_bl(i + 1)
    # node 1: circle
    b.put_bl(1)
    b.put_bl(1)
    b.put_bl(2)
    b.put_byte(1)
    r.put_ref(4, 11)
    b.put_bl(0)
    for _ in range(3):
        b.put_point(0.0, 0.0, 0.0)
    for _ in range(4):
        b.put_bd(1.0)
    # node 2: line
    b.put_bl(2)
    b.put_bl(2)
    b.put_bl(1)
    b.put_bl(3)
    b.put_byte(1)
    r.put_ref(4, 12)
    b.put_bl(0)
    for _ in range(2):
        b.put_point(0.0, 0.0, 0.0)
    b.put_bit(0)
    b.put_point(0.0, 0.0, 0.0)
    b.put_point(1.0, 0.0, 0.0)
    # node 3: implicit point
    b.put_bl(3)
    b.put_bl(1)
    b.put_bl(4)
    b.put_byte(1)
    r.put_ref(4, 0)
    b.put_bl(0)
    b.put_byte(0)
    b.put_bl(0xFFFFFFFF)
    b.put_bl(2)
    # node 4: coincidence
    b.put_bl(4)
    b.put_bl(1)
    b.put_bl(1)
    b.put_byte(0)
    b.put_bl(0)
    b.put_bit(0)
    b.put_bit(1)
    var rec = _make_record(b, s, r, 70, True)
    assert_true(
        decode_constraint_group(rec[0], rec[1], 2018, tags, owner, deps)
    )

    # Valid legacy 2010 with circle, parallel (want_implied=1)
    var lb = _BitBuf()
    var ls = _BitBuf()
    var lr = _BitBuf()
    _put_cg_header(lb, lr, 2010)
    lb.put_bl(2)
    lb.put_bl(1)
    ls.put_text("AcConstrainedCircle")
    lb.put_byte(1)
    lb.put_bl(1)
    lb.put_bl(2)
    lr.put_ref(4, 11)
    lb.put_bl(0)
    for _ in range(3):
        lb.put_point(0.0, 0.0, 0.0)
    for _ in range(3):
        lb.put_bd(1.0)
    lb.put_bl(2)
    ls.put_text("AcParallelConstraint")
    lb.put_byte(0)
    lb.put_bl(1)
    lb.put_bl(1)
    lb.put_bl(0)
    lb.put_bit(1)
    lb.put_bit(1)
    var lrec = _make_record(lb, ls, lr, 70, True)
    assert_true(
        decode_constraint_group(lrec[0], lrec[1], 2010, tags, owner, deps)
    )

    # Error paths for decode_constraint_group
    for m in range(28):
        var eb = _BitBuf()
        var es = _BitBuf()
        var er = _BitBuf()
        var ver = 2010 if m >= 24 else 2018
        if m == 1:
            _put_action(eb, er, version=9)
        elif m == 2:
            _put_cg_header(eb, er, ver, plane_count=1)
        elif m == 3:
            _put_cg_header(eb, er, ver, plane_flag=1)
        elif m == 4:
            _put_cg_header(eb, er, ver, bad_axis=0)
        elif m == 5:
            _put_cg_header(eb, er, ver, bad_axis=1)
        elif m == 6:
            _put_cg_header(eb, er, ver, bad_axis=2)
        elif m == 7:
            _put_cg_header(eb, er, ver, plane_h=1)
        elif m == 8:
            _put_cg_header(eb, er, ver, dep_count=MAX_CONSTRAINT_DEPS + 1)
        elif m == 9:
            _put_cg_header(eb, er, ver, trailing_a=1)
        elif m == 10:
            _put_cg_header(eb, er, ver, trailing_b=1)
        elif m == 11:
            _put_cg_header(eb, er, ver, trailing_f=1)
        else:
            _put_cg_header(eb, er, ver)
            if m == 12:
                eb.put_bl(MAX_CONSTRAINT_CLASSES + 1)
            elif m == 13:
                eb.put_bl(1)
                es.put_text("Bad")
            elif m == 14:
                eb.put_bl(0)
                es.put_text("extra")
            elif m == 15:
                eb.put_bl(0)
                eb.put_bl(MAX_CONSTRAINT_NODES + 1)
            elif m == 16:
                eb.put_bl(1)
                es.put_text("AcParallelConstraint")
                eb.put_bl(1)
                eb.put_bit(1)
            elif m == 17:
                eb.put_bl(1)
                es.put_text("AcParallelConstraint")
                eb.put_bl(1)
                eb.put_bit(0)
                eb.put_bl(0)
            elif m == 18:
                eb.put_bl(1)
                es.put_text("AcParallelConstraint")
                eb.put_bl(1)
                eb.put_bit(0)
                eb.put_bl(1)
                eb.put_bl(0)
            elif m == 19:
                eb.put_bl(1)
                es.put_text("AcParallelConstraint")
                eb.put_bl(2)
                eb.put_bit(0)
                eb.put_bl(1)
                eb.put_bl(1)
                eb.put_bit(0)
                eb.put_bl(1)
                eb.put_bl(1)
            elif m == 20:
                eb.put_bl(1)
                es.put_text("AcParallelConstraint")
                eb.put_bl(1)
                eb.put_bit(0)
                eb.put_bl(1)
                eb.put_bl(1)
                eb.put_bl(99)  # unknown node in pass 2
            elif m == 21:
                eb.put_bl(1)
                es.put_text("AcParallelConstraint")
                eb.put_bl(2)
                for i in range(2):
                    eb.put_bit(0)
                    eb.put_bl(1)
                    eb.put_bl(i + 1)
                eb.put_bl(1)
                eb.put_bl(1)
                eb.put_bl(2)
                eb.put_byte(0)
                eb.put_bl(0)
                eb.put_bit(1)
                eb.put_bit(1)
                eb.put_bl(1)  # dup seen
            elif m == 22:
                eb.put_bl(1)
                es.put_text("AcParallelConstraint")
                eb.put_bl(1)
                eb.put_bit(0)
                eb.put_bl(1)
                eb.put_bl(1)
                eb.put_bl(1)
                eb.put_bl(0)  # deg <= 0
            elif m == 23:
                eb.put_bl(1)
                es.put_text("AcParallelConstraint")
                eb.put_bl(1)
                eb.put_bit(0)
                eb.put_bl(1)
                eb.put_bl(1)
                eb.put_bl(1)
                eb.put_bl(1)
                eb.put_bl(1)
                eb.put_byte(1)  # raw_geom != geom
            elif m == 24:
                eb.put_bl(1)
                eb.put_bl(0)
                es.put_text("AcParallelConstraint")
            elif m == 25:
                eb.put_bl(2)
                eb.put_bl(1)
                es.put_text("AcParallelConstraint")
                eb.put_byte(0)
                eb.put_bl(1)
                eb.put_bl(2)
                eb.put_bl(0)
                eb.put_bit(1)
                eb.put_bit(1)
                eb.put_bl(1)
                es.put_text("AcParallelConstraint")  # dup id in legacy
            elif m == 26:
                eb.put_bl(1)
                eb.put_bl(1)
                es.put_text("AcConstrainedImplicitPoint")
                eb.put_byte(1)
                eb.put_bl(1)
                eb.put_bl(2)
                er.put_ref(4, 9)  # non-zero dep on implicit point
            else:
                eb.put_bl(1)
                eb.put_bl(1)
                es.put_text("AcConstrainedImplicitPoint")
                eb.put_byte(1)
                eb.put_bl(1)
                eb.put_bl(2)
                er.put_ref(4, 0)
                eb.put_bl(1)  # non-zero geom owner
        var erec = _make_record(eb, es, er, 70, m != 0)
        assert_false(
            decode_constraint_group(erec[0], erec[1], ver, tags, owner, deps)
        )

    # Bad implicit point sentinel (1099), bad non-geom owner/implied/active (1079), deg > 2 (1051)
    for m in range(5):
        var eb = _BitBuf()
        var es = _BitBuf()
        var er = _BitBuf()
        _put_cg_header(eb, er, 2018)
        eb.put_bl(1)
        if m == 0:
            es.put_text("AcConstrainedImplicitPoint")
        else:
            es.put_text("AcParallelConstraint")
        eb.put_bl(1)
        eb.put_bit(0)
        eb.put_bl(1)
        eb.put_bl(1)
        eb.put_bl(1)
        eb.put_bl(3 if m == 1 else 1)
        if m == 1:
            eb.put_bl(1)
            eb.put_bl(1)
            eb.put_bl(1)
        else:
            eb.put_bl(1)
        if m == 0:
            eb.put_byte(1)
            er.put_ref(4, 0)
            eb.put_bl(0)
            eb.put_byte(0)
            eb.put_bl(0)  # bad sentinel != 0xFFFFFFFF
        else:
            eb.put_byte(0)
            eb.put_bl(1 if m == 2 else 0)
            eb.put_bit(0 if m == 3 else 1)
            eb.put_bit(0 if m == 4 else 1)
        var erec = _make_record(eb, es, er, 70, True)
        assert_false(
            decode_constraint_group(erec[0], erec[1], 2018, tags, owner, deps)
        )


def test_constraints_remaining_coverage() raises:
    var tags = MlTags()
    var out_deps = List[ConstraintDependency]()
    # 520/527: invalid kind & 531/532: has_strings mismatch on fresh records
    var fk_b = _BitBuf()
    fk_b.put_bit(0)
    var fk_rec = _make_record(fk_b, _BitBuf(), _BitBuf(), 70, False)
    var bad_it = AssocItemMeta(ASSOC_NETWORK, 70)
    assert_false(decode_assoc_support(fk_rec[0], fk_rec[1], 2018, tags, bad_it))
    var var_it = AssocItemMeta(ASSOC_VARIABLE, 70)
    assert_false(decode_assoc_support(fk_rec[0], fk_rec[1], 2018, tags, var_it))
    # 194 c1: _read_typed_ref with empty refs & expected_wire_kind=0 (peek.failed=True)
    # Use v2 graph where plane_ref has 0 bits (wait expected=3 -> hit via decode_constraint_group_v2)
    # Actually 194 c1 checks peek.failed when take==expected_wire_kind (3), so put 4 bits '0011' -> fails length? No, peek takes 4 bits!
    # 214 c1: ASSOC_VALUE_DEP with empty body after dep header -> _read_version_tag(expected=0) reads val=0, b.failed=True!
    var v214 = _BitBuf()
    var s214 = _BitBuf()
    var r214 = _BitBuf()
    v214.put_bs(2)
    v214.put_bl(0)
    v214.put_bit(1)
    v214.put_bit(0)
    v214.put_bit(0)
    v214.put_bit(0)
    v214.put_bl(0)
    r214.put_ref(4, 10)
    v214.put_bit(0)
    r214.put_ref(4, 0)
    r214.put_ref(4, 0)
    r214.put_ref(3, 0)
    v214.put_bl(0)
    var rec214 = _make_record(v214, s214, r214, 70, True)
    var it214 = AssocItemMeta(ASSOC_VALUE_DEP, 70)
    assert_false(decode_assoc_support(rec214[0], rec214[1], 2018, tags, it214))
    # 243: _assign_dep_role with empty deps (distance node with dep_count=0)
    var b243 = _BitBuf()
    var s243 = _BitBuf()
    var r243 = _BitBuf()
    _put_v2_base(b243, r243, next_id=5)
    b243.put_bl(1)
    s243.put_text("AcDistanceConstraint")
    b243.put_bl(1)
    b243.put_bit(0)
    b243.put_bl(1)
    b243.put_bl(1)
    b243.put_bl(1)
    b243.put_bl(0)
    b243.put_byte(0)
    b243.put_bl(0)
    b243.put_bit(0)
    b243.put_bit(1)
    r243.put_ref(5, 20)
    var rec243 = _make_record(b243, s243, r243, 70, True)
    var sc243 = record_strings(rec243[0], rec243[1].body)
    rec243[1].body.end = sc243.pos
    assert_false(
        decode_constraint_group_v2(
            rec243[0], rec243[1], sc243, 2018, tags, out_deps
        )
    )
    # 482 c1 (node_count truncated -> r.body.failed) & c2 (trailing bit in body)
    var b482 = _BitBuf()
    var r482 = _BitBuf()
    _put_v2_base(b482, r482, next_id=5)
    b482.put_bl(0)
    var rec482 = _make_record(b482, _BitBuf(), r482, 70, True)
    var sc482 = record_strings(rec482[0], rec482[1].body)
    rec482[1].body.end = sc482.pos
    assert_false(
        decode_constraint_group_v2(
            rec482[0], rec482[1], sc482, 2018, tags, out_deps
        )
    )
    var b482t = _BitBuf()
    var r482t = _BitBuf()
    _put_v2_base(b482t, r482t, next_id=5)
    b482t.put_bl(0)
    b482t.put_bl(0)
    b482t.put_bit(0)  # trailing bit
    var rec482t = _make_record(b482t, _BitBuf(), r482t, 70, True)
    var sc482t = record_strings(rec482t[0], rec482t[1].body)
    rec482t[1].body.end = sc482t.pos
    assert_false(
        decode_constraint_group_v2(
            rec482t[0], rec482t[1], sc482t, 2018, tags, out_deps
        )
    )
    # 565 c0 (ASSOC_VARIABLE body truncated at count) & 634 c1 (ASSOC_VARIABLE body truncated inside link _read_bl_tag)
    for vm in range(2):
        var bv = _BitBuf()
        var sv = _BitBuf()
        var rv = _BitBuf()
        _put_action(bv, rv, version=2)
        bv.put_bs(2)
        for _ in range(4):
            sv.put_text("v")
        bv.put_bs(90)
        bv.put_bl(7)
        bv.put_bit(0)
        bv.put_bit(0)
        if vm == 1:
            bv.put_bl(1)
            rv.put_ref(
                4, 15
            )  # valid link handle, missing _read_bl_tag -> 634 c1
        var recv = _make_record(bv, sv, rv, 70, True)
        var itv = AssocItemMeta(ASSOC_VARIABLE, 70)
        assert_false(decode_assoc_support(recv[0], recv[1], 2018, tags, itv))
    # 634 c2 (ASSOC_DIM_BODY trailing body bit) & c4 (trailing string)
    for vm in range(2):
        var bd = _BitBuf()
        var sd = _BitBuf()
        bd.put_bs(1)
        bd.put_bs(1)
        sd.put_text("d")
        bd.put_bs(1)
        if vm == 0:
            bd.put_bit(0)
        else:
            sd.put_text("extra")
        var recd = _make_record(bd, sd, _BitBuf(), 70, True)
        var itd = AssocItemMeta(ASSOC_DIM_BODY, 70)
        assert_false(decode_assoc_support(recd[0], recd[1], 2018, tags, itd))
    # 723: decode_assoc_network with count=0
    var bn = _BitBuf()
    var rn = _BitBuf()
    _put_action(bn, rn, version=2)
    bn.put_bs(0)
    bn.put_bl(0)
    bn.put_bl(0)
    bn.put_bl(0)
    var recn = _make_record(bn, _BitBuf(), rn, 70, False)
    var own = 0
    var lnks = List[Int]()
    var hmask = 0
    assert_true(
        decode_assoc_network(recn[0], recn[1], 2018, tags, own, lnks, hmask)
    )
    # 750 c1/c2: decode_assoc_dependency 2010 strings.failed & trailing string
    for vm in range(2):
        var bd = _BitBuf()
        var sd = _BitBuf()
        var rd = _BitBuf()
        if vm == 1:
            sd.put_text("AcDbAssocSingleEdgePersSubentId")
            sd.put_text("extra")
        bd.put_bs(2)
        bd.put_bl(0)
        for _ in range(4):
            bd.put_bit(0)
        bd.put_bl(0)
        rd.put_ref(4, 10)
        bd.put_bit(0)
        rd.put_ref(4, 0)
        rd.put_ref(4, 0)
        rd.put_ref(3, 0)
        bd.put_bl(0)
        bd.put_bs(0)
        bd.put_bit(0)
        bd.put_bit(0)
        var recd = _make_record(bd, sd, rd, 70, True)
        var th = 0
        assert_false(decode_assoc_dependency(recd[0], recd[1], 2010, tags, th))
    # 821 c0: decode_assoc_proxy_tags truncated body after code 90
    var pb = _BitBuf()
    var ps = _BitBuf()
    pb.put_bl(31)
    pb.put_bl(1)
    pb.put_bit(1)
    for _ in range(4):
        pb.put_bs(0)
    ps.put_text("cn:t")
    pb.put_bs(90)  # missing take_long -> sets r.body.failed without breaking
    var prec = _make_record(pb, ps, _BitBuf(), 70, True)
    var pt = MlTags()
    assert_false(decode_assoc_proxy_tags(prec[0], prec[1], pt))
    # 888: write_assoc_classes_dxf empty classes
    var empty_out = String()
    var empty_cls = List[AssocClassInfo]()
    write_assoc_classes_dxf(empty_out, empty_cls)
    assert_equal(empty_out.byte_length(), 0)
    # 945 c1/c2: decode_constraint_group axis y & z mismatch
    for vm in range(2):
        var bb = _BitBuf()
        var rr = _BitBuf()
        _put_action(bb, rr, version=2)
        bb.put_bl(2)
        bb.put_bit(0)
        bb.put_point(0.0, 1.0 if vm == 0 else 0.0, 1.0 if vm == 1 else 0.0)
        bb.put_point(1.0, 0.0, 0.0)
        bb.put_point(0.0, 1.0, 0.0)
        var recg = _make_record(bb, _BitBuf(), rr, 70, True)
        var dl = List[Int]()
        assert_false(
            decode_constraint_group(recg[0], recg[1], 2018, tags, own, dl)
        )
    # 981 c1 (strings.failed with class_count=1), 992/1017 (node_count=0), 1003 c1 (cidx>class_count), 1024 c1 (legacy bad kind)
    for vm in range(4):
        var bb = _BitBuf()
        var ss = _BitBuf()
        var rr = _BitBuf()
        var ver = 2010 if vm == 3 else 2018
        _put_cg_header(bb, rr, ver)
        if vm == 0:
            bb.put_bl(
                1
            )  # missing string -> 981 c1 (WAIT parse returns -1 first; test 981 via class_count=0? no)
        elif vm == 1:
            bb.put_bl(0)
            bb.put_bl(0)  # node_count=0 -> 992, 1017
        elif vm == 2:
            bb.put_bl(1)
            ss.put_text("AcParallelConstraint")
            bb.put_bl(1)
            bb.put_bit(0)
            bb.put_bl(2)  # cidx > class_count -> 1003 c1
            bb.put_bl(1)
        else:
            bb.put_bl(1)
            bb.put_bl(1)
            ss.put_text("Bad")  # legacy kind < 0 -> 1024 c1
        var recg = _make_record(bb, ss, rr, 70, True)
        var dl = List[Int]()
        if vm == 1:
            assert_true(
                decode_constraint_group(recg[0], recg[1], ver, tags, own, dl)
            )
        else:
            assert_false(
                decode_constraint_group(recg[0], recg[1], ver, tags, own, dl)
            )


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
