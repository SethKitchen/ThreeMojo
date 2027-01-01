# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Associative 2D constraint groups, driving variables, and dependencies.

Decodes `ACDBASSOC2DCONSTRAINTGROUP` v2 graphs (geometry nodes, implicit
points, datum lines, circles, distance/coincidence/parallel/perpendicular/
horizontal/collinear/center/midpoint/equal-length constraints), along with
`ACDBASSOCVARIABLE`, `ACDBASSOCDEPENDENCY`, `ACDBASSOCGEOMDEPENDENCY`,
`ACDBASSOCVALUEDEPENDENCY`, and `ASSOCDIMDEPENDENCYBODY` support objects.
"""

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
from extensions.drafting.dwg_stream import MlTags, record_strings, take_coord

# Constraint group node kinds.
comptime CONSTRAINT_LINE = 0
comptime CONSTRAINT_IMPLICIT_POINT = 1
comptime CONSTRAINT_DATUM_LINE = 2
comptime CONSTRAINT_CIRCLE = 3
comptime CONSTRAINT_POINT_CURVE = 4
comptime CONSTRAINT_COINCIDENCE = 5
comptime CONSTRAINT_PARALLEL = 6
comptime CONSTRAINT_PERPENDICULAR = 7
comptime CONSTRAINT_HORIZONTAL = 8
comptime CONSTRAINT_COLLINEAR = 9
comptime CONSTRAINT_CENTER = 10
comptime CONSTRAINT_DISTANCE = 11
comptime CONSTRAINT_MIDPOINT = 12
comptime CONSTRAINT_EQUAL_LENGTH = 13

# Dependency role tags.
comptime DEP_ROLE_UNUSED = 0
comptime DEP_ROLE_GEOMETRY = 1
comptime DEP_ROLE_VALUE = 2
comptime DEP_ROLE_DIMENSION = 3

# Associative object kinds.
comptime ASSOC_NETWORK = 0
comptime ASSOC_GROUP = 1
comptime ASSOC_GEOM_DEP = 2
comptime ASSOC_VARIABLE = 3
comptime ASSOC_VALUE_DEP = 4
comptime ASSOC_WRITE_DEP = 5
comptime ASSOC_DIM_BODY = 6

comptime MAX_CONSTRAINT_CLASSES = 64
comptime MAX_CONSTRAINT_DEPS = 64
comptime MAX_CONSTRAINT_NODES = 512


def constraint_class_name(kind: Int) -> String:
    """Return the DXF class name for a constraint node kind."""
    if kind == CONSTRAINT_LINE:
        return "AcConstrainedBoundedLine"
    if kind == CONSTRAINT_IMPLICIT_POINT:
        return "AcConstrainedImplicitPoint"
    if kind == CONSTRAINT_DATUM_LINE:
        return "AcConstrainedDatumLine"
    if kind == CONSTRAINT_CIRCLE:
        return "AcConstrainedCircle"
    if kind == CONSTRAINT_POINT_CURVE:
        return "AcPointCurveConstraint"
    if kind == CONSTRAINT_COINCIDENCE:
        return "AcPointCoincidenceConstraint"
    if kind == CONSTRAINT_PARALLEL:
        return "AcParallelConstraint"
    if kind == CONSTRAINT_PERPENDICULAR:
        return "AcPerpendicularConstraint"
    if kind == CONSTRAINT_HORIZONTAL:
        return "AcHorizontalConstraint"
    if kind == CONSTRAINT_COLLINEAR:
        return "AcColinearConstraint"
    if kind == CONSTRAINT_CENTER:
        return "AcCenterPointConstraint"
    if kind == CONSTRAINT_DISTANCE:
        return "AcDistanceConstraint"
    if kind == CONSTRAINT_MIDPOINT:
        return "AcMidPointConstraint"
    if kind == CONSTRAINT_EQUAL_LENGTH:
        return "AcEqualLengthConstraint"
    return ""


def parse_constraint_class_name(name: String) -> Int:
    """Map a constraint class name to its kind constant, or -1 if unknown."""
    for kind in range(14):
        if constraint_class_name(kind) == name:
            return kind
    return -1


def is_geometry_node(kind: Int) -> Bool:
    """Return True if `kind` represents a constrained geometry node."""
    return (
        kind == CONSTRAINT_LINE
        or kind == CONSTRAINT_IMPLICIT_POINT
        or kind == CONSTRAINT_DATUM_LINE
        or kind == CONSTRAINT_CIRCLE
    )


struct ConstraintDependency(Copyable, Movable):
    """One dependency handle referenced by a constraint group and its role."""

    var handle: Int
    var role: Int

    def __init__(out self, handle: Int, role: Int = DEP_ROLE_UNUSED):
        self.handle = handle
        self.role = role


struct ConstraintNode(Copyable, Movable):
    """One registered node in a 2D constraint group graph."""

    var id: Int
    var kind: Int
    var seen: Bool

    def __init__(out self, id: Int, kind: Int):
        self.id = id
        self.kind = kind
        self.seen = False


struct AssocItemMeta(Copyable, Movable):
    """Decoded metadata for an associative dependency, variable, or body."""

    var kind: Int
    var handle: Int
    var owner: Int
    var target: Int
    var previous: Int
    var next: Int
    var body_handle: Int
    var dep_mode: Int
    var flags: Int
    var subent_start: Int
    var subent_end: Int
    var links: List[Int]

    def __init__(out self, kind: Int = 0, handle: Int = 0):
        self.kind = kind
        self.handle = handle
        self.owner = 0
        self.target = 0
        self.previous = 0
        self.next = 0
        self.body_handle = 0
        self.dep_mode = 0
        self.flags = 0
        self.subent_start = 0
        self.subent_end = 0
        self.links = List[Int]()


def _signed_long(raw: Int) -> Int:
    var v = raw & 0xFFFFFFFF
    return v if v < 0x80000000 else v - 0x100000000


def _read_bl_tag(data: List[UInt8], mut b: BitCursor, mut tags: MlTags) -> Int:
    var val = _signed_long(take_long(data, b))
    tags.add_number(90, val)
    return val


def _read_point_tag(
    data: List[UInt8], mut b: BitCursor, mut tags: MlTags, group: Int
):
    tags.add_point(group, take_coord(data, b))


def _read_typed_ref(
    data: List[UInt8],
    mut r: ObjectRecord,
    mut tags: MlTags,
    dxf_code: Int,
    expected_wire_kind: Int,
) -> Int:
    var peek = r.refs
    if take(data, peek, 4) != expected_wire_kind:
        r.refs.failed = True
        return 0
    var handle = take_handle(data, r.refs, r.handle)
    tags.add_ref(dxf_code, handle)
    return handle


def _read_flag_tag(
    data: List[UInt8], mut b: BitCursor, mut tags: MlTags
) -> Int:
    var val = take(data, b, 1)
    tags.add_number(290, val)
    return val


def _read_version_tag(
    data: List[UInt8], mut b: BitCursor, mut tags: MlTags, expected: Int
) -> Bool:
    var val = take_short(data, b)
    if val != expected or b.failed:
        return False
    tags.add_number(90, expected)
    return True


def _read_variant_tag(
    data: List[UInt8], mut b: BitCursor, mut tags: MlTags
) -> Bool:
    var kind = take_short(data, b)
    if kind == 90:
        _ = _read_bl_tag(data, b, tags)
    elif kind == 40:
        tags.add_real_unchecked(40, take_bd(data, b))
    else:
        return False
    return not b.failed


def _find_node(nodes: List[ConstraintNode], id: Int) -> Int:
    for i in range(len(nodes)):
        if nodes[i].id == id:
            return i
    return -1


def _assign_dep_role(
    mut deps: List[ConstraintDependency], handle: Int, role: Int
) -> Bool:
    for i in range(len(deps)):
        if deps[i].handle == handle:
            if deps[i].role != DEP_ROLE_UNUSED and deps[i].role != role:
                return False
            deps[i].role = role
            return True
    return False


def _decode_node_fields(
    data: List[UInt8],
    mut r: ObjectRecord,
    mut tags: MlTags,
    mut deps: List[ConstraintDependency],
    nodes: List[ConstraintNode],
    kind: Int,
) -> Bool:
    tags.add_number(70, take(data, r.body, 8))
    if is_geometry_node(kind):
        var dep_h = _read_typed_ref(data, r, tags, 330, 4)
        if dep_h != 0 and not _assign_dep_role(deps, dep_h, DEP_ROLE_GEOMETRY):
            return False
        _ = _read_bl_tag(data, r.body, tags)
    else:
        if _read_bl_tag(data, r.body, tags) != 0:
            return False
        _ = _read_flag_tag(data, r.body, tags)
        _ = _read_flag_tag(data, r.body, tags)

    if kind == CONSTRAINT_LINE:
        _read_point_tag(data, r.body, tags, 10)
        _read_point_tag(data, r.body, tags, 10)
        _ = _read_flag_tag(data, r.body, tags)
        _read_point_tag(data, r.body, tags, 10)
        _read_point_tag(data, r.body, tags, 11)
    elif kind == CONSTRAINT_IMPLICIT_POINT:
        tags.add_number(280, take(data, r.body, 8))
        _ = _read_bl_tag(data, r.body, tags)
        var target_id = _read_bl_tag(data, r.body, tags)
        var idx = _find_node(nodes, target_id)
        if idx < 0 or not is_geometry_node(nodes[idx].kind):
            return False
    elif kind == CONSTRAINT_DATUM_LINE:
        _read_point_tag(data, r.body, tags, 10)
        _read_point_tag(data, r.body, tags, 10)
    elif kind == CONSTRAINT_CIRCLE:
        for _ in range(3):
            _read_point_tag(data, r.body, tags, 10)
        for _ in range(4):
            tags.add_real_unchecked(40, take_bd(data, r.body))
    elif kind == CONSTRAINT_HORIZONTAL:
        var target_id = _read_bl_tag(data, r.body, tags)
        var idx = _find_node(nodes, target_id)
        if idx < 0 or nodes[idx].kind != CONSTRAINT_DATUM_LINE:
            return False
    elif kind == CONSTRAINT_DISTANCE:
        var val_h = _read_typed_ref(data, r, tags, 340, 5)
        if not _assign_dep_role(deps, val_h, DEP_ROLE_VALUE):
            return False
        var dim_h = _read_typed_ref(data, r, tags, 340, 5)
        if not _assign_dep_role(deps, dim_h, DEP_ROLE_DIMENSION):
            return False
        var mode = take(data, r.body, 8)
        if mode != 1:
            return False
        tags.add_number(280, mode)
        _read_point_tag(data, r.body, tags, 10)

    return not r.body.failed and not r.refs.failed


def decode_constraint_group_v2(
    data: List[UInt8],
    mut record: ObjectRecord,
    mut strings: BitCursor,
    version: Int,
    mut tags: MlTags,
    mut out_deps: List[ConstraintDependency],
) -> Bool:
    """Decode an AC1032 `ACDBASSOC2DCONSTRAINTGROUP` v2 graph transactionally.
    """
    var r = record.copy()
    var s = strings
    var tag_start = len(tags.items)
    if (
        version != 2018
        or tags.failed
        or r.body.failed
        or r.refs.failed
        or s.failed
        or r.body.end != s.pos
    ):
        return False

    var deps = List[ConstraintDependency]()
    var ok = False

    if _read_bl_tag(data, r.body, tags) == 2 and take(data, r.body, 1) == 0:
        tags.add_number(70, 0)
        for _ in range(3):
            _read_point_tag(data, r.body, tags, 10)
        var plane_ref = _read_typed_ref(data, r, tags, 360, 3)
        if plane_ref == 0 and not r.refs.failed:
            var dep_count = _read_bl_tag(data, r.body, tags)
            var valid = (
                dep_count >= 0
                and dep_count <= MAX_CONSTRAINT_DEPS
                and dep_count <= (r.refs.end - r.refs.pos) // 8
            )
            if valid:
                for _ in range(dep_count):
                    var h = _read_typed_ref(data, r, tags, 360, 3)
                    if h == 0:
                        valid = False
                        break
                    for j in range(len(deps)):
                        if deps[j].handle == h:
                            valid = False
                            break
                    if not valid:
                        break
                    deps.append(ConstraintDependency(h))
            var next_id = _read_bl_tag(data, r.body, tags)
            var root_a = _read_bl_tag(data, r.body, tags)
            var root_b = _read_bl_tag(data, r.body, tags)
            var has_root = take(data, r.body, 1)
            if (
                valid
                and next_id >= 0
                and root_a == 0
                and root_b == 0
                and has_root == 0
            ):
                tags.add_number(290, 0)
                var class_count = take_long(data, r.body)
                var classes = List[Int]()
                if class_count <= MAX_CONSTRAINT_CLASSES:
                    for _ in range(class_count):
                        var cname = take_text(data, s)
                        var kind = parse_constraint_class_name(cname)
                        if s.failed or kind < 0:
                            valid = False
                            break
                        classes.append(kind)
                else:
                    valid = False
                if valid and s.pos == s.end:
                    var node_count = _read_bl_tag(data, r.body, tags)
                    if (
                        node_count >= 0
                        and node_count <= MAX_CONSTRAINT_NODES
                        and node_count <= (r.body.end - r.body.pos) // 5
                    ):
                        var nodes = List[ConstraintNode]()
                        for _ in range(node_count):
                            if take(data, r.body, 1) != 0:
                                valid = False
                                break
                            var cls_ord = take_long(data, r.body)
                            var node_id = take_long(data, r.body)
                            if (
                                cls_ord <= 0
                                or cls_ord > len(classes)
                                or node_id <= 0
                                or node_id >= next_id
                                or _find_node(nodes, node_id) >= 0
                            ):
                                valid = False
                                break
                            var kind = classes[cls_ord - 1]
                            nodes.append(ConstraintNode(node_id, kind))
                            tags.add_text(1, constraint_class_name(kind))
                            tags.add_number(90, node_id)

                        var stride = (node_count + 7) // 8
                        var edges = List[UInt8](capacity=node_count * stride)
                        for _ in range(node_count * stride):
                            edges.append(0)

                        if valid:
                            for _ in range(node_count):
                                var cur_id = _read_bl_tag(data, r.body, tags)
                                var idx = _find_node(nodes, cur_id)
                                if idx < 0 or nodes[idx].seen:
                                    valid = False
                                    break
                                nodes[idx].seen = True
                                var deg = _read_bl_tag(data, r.body, tags)
                                if (
                                    deg < 0
                                    or deg >= node_count
                                    or deg > (r.body.end - r.body.pos) // 2
                                ):
                                    valid = False
                                    break
                                for _ in range(deg):
                                    var nbr_id = _read_bl_tag(
                                        data, r.body, tags
                                    )
                                    var nbr = _find_node(nodes, nbr_id)
                                    if nbr < 0 or nbr == idx:
                                        valid = False
                                        break
                                    var cell = idx * stride + (nbr // 8)
                                    var bit = UInt8(1 << (nbr & 7))
                                    if (edges[cell] & bit) != 0:
                                        valid = False
                                        break
                                    edges[cell] |= bit
                                if not valid or not _decode_node_fields(
                                    data, r, tags, deps, nodes, nodes[idx].kind
                                ):
                                    valid = False
                                    break

                        # Adjacency must be symmetric.
                        if valid:
                            for i in range(node_count):
                                for j in range(i + 1, node_count):
                                    var ab = (
                                        edges[i * stride + (j // 8)]
                                        & UInt8(1 << (j & 7))
                                    ) != 0
                                    var ba = (
                                        edges[j * stride + (i // 8)]
                                        & UInt8(1 << (i & 7))
                                    ) != 0
                                    if ab != ba:
                                        valid = False
                                        break
                                if not valid:
                                    break

                        if valid:
                            for i in range(len(deps)):
                                if deps[i].role == DEP_ROLE_UNUSED:
                                    valid = False
                                    break

                        if (
                            valid
                            and not r.body.failed
                            and r.body.pos == r.body.end
                            and take(data, r.refs, r.refs.end - r.refs.pos) == 0
                        ):
                            ok = True

    if not ok:
        tags.truncate(tag_start)
        return False

    record = r^
    strings = s
    out_deps = deps^
    return True


def decode_assoc_support(
    data: List[UInt8],
    mut record: ObjectRecord,
    version: Int,
    mut tags: MlTags,
    mut item: AssocItemMeta,
) -> Bool:
    """Decode AC1032 support objects for dimensional constraint groups."""
    var r = record.copy()
    if version != 2018 or tags.failed or r.body.failed or r.refs.failed:
        return False
    if r.body.pos >= r.body.end:
        return False

    var wants_strings = (
        item.kind == ASSOC_VARIABLE
        or item.kind == ASSOC_VALUE_DEP
        or item.kind == ASSOC_DIM_BODY
    )
    if (
        item.kind != ASSOC_VARIABLE
        and item.kind != ASSOC_VALUE_DEP
        and item.kind != ASSOC_DIM_BODY
        and item.kind != ASSOC_WRITE_DEP
        and item.kind != ASSOC_GEOM_DEP
    ):
        return False

    var flag_c = r.body
    flag_c.pos = r.body.end - 1
    var has_strings = take(data, flag_c, 1) != 0
    if has_strings != wants_strings:
        return False

    var strings = BitCursor(r.body.base, 0, 0, True)
    if has_strings:
        strings = record_strings(data, r.body)
        if strings.failed:
            return False
        r.body.end = strings.pos
    else:
        r.body.end -= 1

    var ok = False
    if item.kind == ASSOC_VARIABLE:
        var owning_net = 0
        if not decode_assoc_action(data, r, version, tags, owning_net):
            return False
        tags.add_mark(100, "AcDbAssocVariable")
        if _read_version_tag(data, r.body, tags, 2):
            var names_ok = True
            for _ in range(4):
                var t = take_text(data, strings)
                if strings.failed:
                    names_ok = False
                    break
                tags.add_text(1, t)
            if (
                names_ok
                and _read_variant_tag(data, r.body, tags)
                and _read_flag_tag(data, r.body, tags) == 0
            ):
                _ = _read_flag_tag(data, r.body, tags)
                var count = take_long(data, r.body)
                if (
                    not r.body.failed
                    and count <= MAX_CONSTRAINT_DEPS
                    and count <= (r.refs.end - r.refs.pos) // 8
                ):
                    tags.add_number(90, count)
                    ok = True
                    item.links.clear()
                    for _ in range(count):
                        var lh = _read_typed_ref(data, r, tags, 330, 4)
                        if lh == 0:
                            ok = False
                            break
                        item.links.append(lh)
                        _ = _read_bl_tag(data, r.body, tags)
    elif item.kind == ASSOC_DIM_BODY:
        tags.add_mark(100, "AcDbAssocDependencyBody")
        if _read_version_tag(data, r.body, tags, 1):
            tags.add_mark(100, "AcDbImpAssocDimDependencyBodyBase")
            if _read_version_tag(data, r.body, tags, 1):
                var expr = take_text(data, strings)
                if not strings.failed:
                    tags.add_text(1, expr)
                    tags.add_mark(100, "AcDbAssocDimDependencyBody")
                    ok = _read_version_tag(data, r.body, tags, 1)
    else:
        tags.add_mark(100, "AcDbAssocDependency")
        if _read_version_tag(data, r.body, tags, 2):
            _ = _read_bl_tag(data, r.body, tags)
            var can_read = _read_flag_tag(data, r.body, tags)
            var can_write = _read_flag_tag(data, r.body, tags)
            item.dep_mode = can_read | (can_write << 1)
            _ = _read_flag_tag(data, r.body, tags)
            _ = _read_flag_tag(data, r.body, tags)
            _ = _read_bl_tag(data, r.body, tags)
            item.target = _read_typed_ref(data, r, tags, 330, 4)
            if _read_flag_tag(data, r.body, tags) == 0:
                item.previous = _read_typed_ref(data, r, tags, 330, 4)
                item.next = _read_typed_ref(data, r, tags, 330, 4)
                item.body_handle = _read_typed_ref(data, r, tags, 360, 3)
                _ = _read_bl_tag(data, r.body, tags)
                ok = not r.body.failed and not r.refs.failed
        if ok and item.kind == ASSOC_VALUE_DEP:
            tags.add_mark(100, "AcDbAssocValueDependency")
            ok = False
            if _read_version_tag(data, r.body, tags, 0):
                var prop = take_text(data, strings)
                if not strings.failed:
                    tags.add_text(1, prop)
                    ok = _read_variant_tag(data, r.body, tags)
        elif ok and item.kind == ASSOC_GEOM_DEP:
            tags.add_mark(100, "AcDbAssocGeomDependency")
            ok = False
            if _read_version_tag(data, r.body, tags, 0):
                _ = _read_flag_tag(data, r.body, tags)
                if take(data, r.body, 1) == 0:
                    item.flags = take_long(data, r.body)
                    if item.flags == 1:
                        tags.add_text(1, "AcDbAssocSingleEdgePersSubentId")
                        _ = _read_flag_tag(data, r.body, tags)
                        ok = not r.body.failed
                    elif item.flags == 3:
                        tags.add_text(1, "AcDbAssocEdgePersSubentId")
                        if _read_version_tag(data, r.body, tags, 0):
                            item.subent_start = _read_bl_tag(data, r.body, tags)
                            item.subent_end = _read_bl_tag(data, r.body, tags)
                            _ = _read_flag_tag(data, r.body, tags)
                            ok = not r.body.failed

    if (
        not ok
        or r.body.failed
        or r.body.pos != r.body.end
        or (has_strings and strings.pos != strings.end)
    ):
        return False

    _ = take(data, r.refs, r.refs.end - r.refs.pos)
    record = r^
    return True


def is_assoc_record_complete(r: ObjectRecord) -> Bool:
    """Return True when body and reference streams are fully consumed without error.
    """
    return (
        not r.body.failed
        and not r.refs.failed
        and r.body.pos == r.body.end
        and (r.refs.end - r.refs.pos) < 8
    )


def decode_assoc_action(
    data: List[UInt8],
    mut r: ObjectRecord,
    dwg_version: Int,
    mut tags: MlTags,
    mut owning_network: Int,
) -> Bool:
    """Decode the common `AcDbAssocAction` header for a constraint or network.
    """
    var expected_version = 1 if dwg_version == 2010 else 2
    var version = take_short(data, r.body)
    if version != expected_version:
        return False
    tags.add_mark(100, "AcDbAssocAction")
    tags.add_number(90, 2)
    tags.add_number(90, take_long(data, r.body))  # geometry status
    owning_network = take_handle(data, r.refs, r.handle)
    tags.add_ref(330, owning_network)
    if take_handle(data, r.refs, r.handle) != 0:
        return False  # action bodies are unsupported
    tags.add_ref(360, 0)
    tags.add_number(90, take_long(data, r.body))  # action index
    tags.add_number(90, take_long(data, r.body))  # dependency index seed
    if take_long(data, r.body) != 0:
        return False  # base-action dependency list must be empty
    tags.add_number(90, 0)
    # Versioned owned parameter and value lists must be empty.
    for i in range(4):
        var value = 0
        if version != 1:
            value = take_long(data, r.body) if (i & 1) != 0 else take_short(
                data, r.body
            )
        if value != 0:
            return False
        tags.add_number(90, 0)
    return not r.body.failed and not r.refs.failed


def decode_assoc_network(
    data: List[UInt8],
    mut r: ObjectRecord,
    dwg_version: Int,
    mut tags: MlTags,
    mut owning_network: Int,
    mut links: List[Int],
    mut hard_link_mask: Int,
) -> Bool:
    """Decode an `AcDbAssocNetwork` and its owned or referenced action handles.
    """
    if not decode_assoc_action(data, r, dwg_version, tags, owning_network):
        return False
    if take_short(data, r.body) != 0:
        return False
    tags.add_mark(100, "AcDbAssocNetwork")
    tags.add_number(90, 0)
    tags.add_number(90, take_long(data, r.body))
    var count = take_long(data, r.body)
    if count > 64:
        return False
    tags.add_number(90, count)
    links.clear()
    hard_link_mask = 0
    for i in range(count):
        var owned = take(data, r.body, 1)
        if owned != 0:
            hard_link_mask |= 1 << i
        var target = take_handle(data, r.refs, r.handle)
        links.append(target)
        tags.add_ref(360 if owned != 0 else 330, target)
    if take_long(data, r.body) != 0:
        return False  # extra owned actions unsupported
    tags.add_number(90, 0)
    return is_assoc_record_complete(r)


def decode_assoc_dependency(
    data: List[UInt8],
    mut r: ObjectRecord,
    dwg_version: Int,
    mut tags: MlTags,
    mut target_handle: Int,
) -> Bool:
    """Decode a single-edge `AcDbAssocGeomDependency` record."""
    if dwg_version == 2010:
        var strings = record_strings(data, r.body)
        if strings.failed:
            return False
        r.body.end = strings.pos
        var name = take_text(data, strings)
        if (
            name != "AcDbAssocSingleEdgePersSubentId"
            or strings.pos != strings.end
        ):
            return False
    var version = take_short(data, r.body)
    if version != 2:
        return False
    tags.add_mark(100, "AcDbAssocDependency")
    tags.add_number(90, version)
    tags.add_number(90, take_long(data, r.body))  # status
    for _ in range(4):
        tags.add_number(290, take(data, r.body, 1))
    tags.add_number(90, take_long(data, r.body))  # evaluation order
    target_handle = take_handle(data, r.refs, r.handle)
    tags.add_ref(330, target_handle)
    if take(data, r.body, 1) != 0:
        return False  # named dependencies unsupported
    tags.add_number(290, 0)
    for _ in range(3):
        if take_handle(data, r.refs, r.handle) != 0:
            return False  # chained dependencies and bodies unsupported
    tags.add_ref(330, 0)
    tags.add_ref(330, 0)
    tags.add_ref(360, 0)
    tags.add_number(90, take_long(data, r.body))  # dependency ID
    tags.add_mark(100, "AcDbAssocGeomDependency")
    tags.add_number(90, take_short(data, r.body))
    tags.add_number(290, take(data, r.body, 1))
    if dwg_version != 2010 and (
        take(data, r.body, 1) != 0 or take_long(data, r.body) != 1
    ):
        return False
    tags.add_text(1, "AcDbAssocSingleEdgePersSubentId")
    tags.add_number(290, take(data, r.body, 1))
    return is_assoc_record_complete(r)


def is_assoc_proxy_subclass(name: String) -> Bool:
    """Return True if `name` is an allowed associative proxy subclass marker."""
    if (
        name == "AcDbAssocAction"
        or name == "AcDbAssocNetwork"
        or name == "AcDbAssocDependency"
        or name == "AcDbAssocGeomDependency"
        or name == "AcDbAssocSingleEdgePersSubentId"
    ):
        return True
    return parse_constraint_class_name(name) >= 0


def decode_assoc_proxy_tags(
    data: List[UInt8],
    mut r: ObjectRecord,
    mut out_tags: MlTags,
) -> Bool:
    """Decode framed DXF filer tags from an R2018 associative proxy object."""
    var format_id = take_long(data, r.body)
    var maintenance = take_long(data, r.body)
    var from_dxf = take(data, r.body, 1)
    if format_id != 31 or maintenance > 255 or from_dxf == 0:
        return False
    var strings = record_strings(data, r.body)
    if strings.failed:
        return False
    r.body.end = strings.pos
    _ = take_short(data, r.body)  # proxy object class code
    _ = take_short(data, r.body)
    _ = take_short(data, r.body)  # original class code
    _ = take_short(data, r.body)
    var original_class = take_text(data, strings)
    if not original_class.startswith("cn:"):
        return False
    while not r.body.failed and not out_tags.failed:
        var code = take_short(data, r.body)
        if code == 0:
            break
        if code == 1 or code == 100:
            var name = take_text(data, strings)
            if not is_assoc_proxy_subclass(name):
                return False
            out_tags.add_text(code, name)
        elif code == 330 or code == 360:
            out_tags.add_ref(code, take_handle(data, r.refs, r.handle))
        elif code == 90:
            out_tags.add_number(code, take_long(data, r.body))
        elif code == 70 or code == 280 or code == 290:
            out_tags.add_number(code, take_short(data, r.body))
        elif code == 10 or code == 11:
            out_tags.add_point(code, take_coord(data, r.body))
        elif code == 40:
            out_tags.add_real_unchecked(code, take_bd(data, r.body))
        else:
            return False
    return (
        not out_tags.failed
        and not strings.failed
        and strings.pos == strings.end
        and is_assoc_record_complete(r)
    )


struct AssocClassInfo(Copyable, Movable):
    """Metadata describing an associative object class for the DXF `CLASSES` section.
    """

    var dxf_name: String
    var cpp_name: String
    var app_name: String
    var flags: Int
    var instance_count: Int
    var is_proxy: Bool

    def __init__(
        out self,
        dxf_name: String,
        cpp_name: String,
        app_name: String,
        flags: Int,
        instance_count: Int,
        is_proxy: Bool,
    ):
        self.dxf_name = dxf_name
        self.cpp_name = cpp_name
        self.app_name = app_name
        self.flags = flags
        self.instance_count = instance_count
        self.is_proxy = is_proxy


def write_assoc_classes_dxf(
    mut out: String,
    classes: List[AssocClassInfo],
    from_proxy_source: Bool = False,
):
    """Emit DXF `CLASS` records for validated associative constraint classes."""
    var tags = MlTags()
    for i in range(len(classes)):
        var c = classes[i].copy()
        tags.add_mark(0, "CLASS")
        tags.add_text(1, c.dxf_name)
        tags.add_text(2, c.cpp_name)
        tags.add_text(3, c.app_name)
        tags.add_number(90, c.flags)
        tags.add_number(91, c.instance_count)
        tags.add_number(
            280, 0 if from_proxy_source else (1 if c.is_proxy else 0)
        )
        tags.add_number(281, 0)
    out += tags.to_dxf()


def _is_coincidence_geom_node(kind: Int) -> Bool:
    return (
        kind == CONSTRAINT_CIRCLE
        or kind == CONSTRAINT_IMPLICIT_POINT
        or kind == CONSTRAINT_LINE
    )


def decode_constraint_group(
    data: List[UInt8],
    mut r: ObjectRecord,
    dwg_version: Int,
    mut tags: MlTags,
    mut owning_network: Int,
    mut out_deps: List[Int],
) -> Bool:
    """Decode an `ACDBASSOC2DCONSTRAINTGROUP` record across 2010, 2013, and 2018.

    Supports both legacy inline-class node records (`dwg_version == 2010`) and
    the two-pass class-table layout (`dwg_version >= 2013`).
    """
    var strings = record_strings(data, r.body)
    if strings.failed:
        return False
    r.body.end = strings.pos
    if not decode_assoc_action(data, r, dwg_version, tags, owning_network):
        return False
    var legacy = dwg_version == 2010

    var plane_count = take_long(data, r.body)
    if plane_count != 2 or take(data, r.body, 1) != 0:
        return False
    tags.add_number(90, plane_count)
    tags.add_number(70, 0)
    for i in range(3):
        var axis = take_coord(data, r.body)
        tags.add_real(10, axis.x)
        tags.add_real(20, axis.y)
        tags.add_real(30, axis.z)
        var ex = 1.0 if i == 1 else 0.0
        var ey = 1.0 if i == 2 else 0.0
        var ez = 0.0
        if axis.x != ex or axis.y != ey or axis.z != ez:
            return False
    if take_handle(data, r.refs, r.handle) != 0:
        return False
    tags.add_ref(360, 0)

    var dep_count = take_long(data, r.body)
    if dep_count > MAX_CONSTRAINT_DEPS:
        return False
    tags.add_number(90, dep_count)
    out_deps.clear()
    for _ in range(dep_count):
        var h = take_handle(data, r.refs, r.handle)
        out_deps.append(h)
        tags.add_ref(360, h)
    tags.add_number(90, take_long(data, r.body))
    if not legacy and (
        take_long(data, r.body) != 0
        or take_long(data, r.body) != 0
        or take(data, r.body, 1) != 0
    ):
        return False
    tags.add_number(90, 0)
    tags.add_number(90, 0)
    tags.add_number(290, 0)

    var class_count = 0 if legacy else take_long(data, r.body)
    if class_count > MAX_CONSTRAINT_CLASSES:
        return False
    var class_kinds = List[Int]()
    for _ in range(class_count):
        var cname = take_text(data, strings)
        var kind = parse_constraint_class_name(cname)
        if kind < 0:
            return False
        class_kinds.append(kind)
    if not legacy and strings.pos != strings.end:
        return False

    var node_count = take_long(data, r.body)
    if node_count > MAX_CONSTRAINT_NODES:
        return False
    tags.add_number(90, node_count)
    var ids = List[Int]()
    var kinds = List[Int]()
    var seen = List[Bool]()
    var registry_start = len(tags.items)
    for i in range(node_count):
        ids.append(0)
        kinds.append(0)
        seen.append(False)
        if legacy:
            tags.add_text(1, "")
            tags.add_number(90, 0)
            continue
        if take(data, r.body, 1) != 0:
            return False
        var cidx = take_long(data, r.body)
        if cidx <= 0 or cidx > class_count:
            return False
        var kind = class_kinds[cidx - 1]
        var nid = take_long(data, r.body)
        if nid == 0:
            return False
        for k in range(i):
            if ids[k] == nid:
                return False
        kinds[i] = kind
        ids[i] = nid
        tags.add_text(1, constraint_class_name(kind))
        tags.add_number(90, nid)

    for i in range(node_count):
        var nid = take_long(data, r.body)
        var status = 0
        var j = i
        if legacy:
            var cname = take_text(data, strings)
            var kind = parse_constraint_class_name(cname)
            if nid == 0 or kind < 0:
                return False
            for k in range(i):
                if ids[k] == nid:
                    return False
            ids[i] = nid
            kinds[i] = kind
            tags.items[registry_start + 2 * i].text = constraint_class_name(
                kind
            )
            tags.items[registry_start + 2 * i + 1].number = nid
            status = take(data, r.body, 8)
        else:
            j = -1
            for k in range(node_count):  # pragma: no branch
                if ids[k] == nid:
                    j = k
                    break
            if j < 0 or seen[j]:
                return False
            seen[j] = True

        tags.add_number(90, nid)
        var deg = take_long(data, r.body)
        if deg <= 0 or deg > 2:
            return False
        tags.add_number(90, deg)
        for _ in range(deg):  # pragma: no branch
            tags.add_number(90, take_long(data, r.body))

        var geom = 1 if _is_coincidence_geom_node(kinds[j]) else 0
        var raw_geom = status if legacy else take(data, r.body, 8)
        if raw_geom != geom:
            return False
        tags.add_number(70, geom)
        if geom != 0:
            var dep = take_handle(data, r.refs, r.handle)
            if (
                kinds[j] != CONSTRAINT_CIRCLE
                and kinds[j] != CONSTRAINT_LINE
                and dep != 0
            ):
                return False
            tags.add_ref(330, dep)
            if take_long(data, r.body) != 0:
                return False
            tags.add_number(90, 0)
        else:
            var owner_id = take_long(data, r.body)
            var implied = take(data, r.body, 1)
            var active = take(data, r.body, 1)
            var want_implied = 1 if kinds[j] != CONSTRAINT_COINCIDENCE else 0
            if owner_id != 0 or implied != want_implied or active == 0:
                return False
            tags.add_number(90, owner_id)
            tags.add_number(290, implied)
            tags.add_number(290, active)

        if kinds[j] == CONSTRAINT_CIRCLE:
            for _ in range(3):
                _read_point_tag(data, r.body, tags, 10)
            for _ in range(3):
                tags.add_real(40, take_bd(data, r.body))
            tags.add_real(40, 0.0 if legacy else take_bd(data, r.body))
        elif kinds[j] == CONSTRAINT_LINE:
            for _ in range(2):
                _read_point_tag(data, r.body, tags, 10)
            tags.add_number(290, take(data, r.body, 1))
            _read_point_tag(data, r.body, tags, 10)
            _read_point_tag(data, r.body, tags, 11)
        elif kinds[j] == CONSTRAINT_IMPLICIT_POINT:
            tags.add_number(280, take(data, r.body, 8))
            if (take_long(data, r.body) & 0xFFFFFFFF) != 0xFFFFFFFF:
                return False
            tags.add_number(90, -1)
            tags.add_number(90, take_long(data, r.body))

    return (
        not strings.failed
        and strings.pos == strings.end
        and is_assoc_record_complete(r)
    )
