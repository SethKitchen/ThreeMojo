# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Dynamic block authoring graph metadata, XDATA, and parameter/action decoders.

Reads dynamic block extended entity data tags (`AcDbDynamicBlockTrueName`,
`AcDbDynamicBlockGUID`, `AcDbBlockRepETag`, `AcDbBlockRepBTag`,
`ACAUTHENVIRON`, `AcDbBlockArrayActionTag`), evaluation expressions
(`AcDbEvalExpr`), block elements (`AcDbBlockElement`), Lookup parameters and
tables, Polar/XY parameters (reordering X/Y value sets into DXF order), and
Array / Polar Stretch actions.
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
    MlTag,
    MlTags,
    object_header,
    record_strings,
    take_coord,
    utf16_units_to_string,
)

# Dynamic block node kinds.
comptime DYN_GENERIC = 0
comptime DYN_LOOKUP_PARAM = 1
comptime DYN_LOOKUP_ACTION = 2
comptime DYN_POLAR = 3
comptime DYN_XY = 4
comptime DYN_ARRAY = 5
comptime DYN_POLAR_STRETCH = 6
comptime DYN_FLIP = 7
comptime DYN_ALIGNMENT = 8
comptime DYN_LINEAR = 9
comptime DYN_ROTATION = 10
comptime DYN_BASE_POINT = 11
comptime DYN_LOOKUP = DYN_LOOKUP_PARAM
comptime DYN_POINT = 12
comptime DYN_VISIBILITY = 13
comptime DYN_MOVE = 14
comptime DYN_FLIP_ACTION = 15
comptime DYN_SCALE = 16
comptime DYN_ROTATE = 17
comptime DYN_STRETCH = 18
comptime DYN_GRIP_EXPR = 19
comptime DYN_FLIP_GRIP = 20
comptime DYN_VIS_GRIP = 21
comptime DYN_XY_GRIP = 22
comptime DYN_ALIGNMENT_GRIP = 23
comptime DYN_LINEAR_GRIP = 24
comptime DYN_ROTATION_GRIP = 25
comptime DYN_LOOKUP_GRIP = 26
comptime DYN_POLAR_GRIP = 27
comptime DYN_PROXY_NODE = 28

# Uninitialized expression sentinel value emitted in DXF.
comptime DYN_UNINITIALIZED_REAL = 1.797693134862314e99
comptime DYN_DBL_MAX = 1.7976931348623157e308
comptime DYN_LOOKUP_MAX_CELLS = 4096
comptime DYN_LINE_TYPE = 0x13


struct DynNodeLink(Copyable, Movable):
    """Link entry connecting an evaluation node ID to its object handle and kind.
    """

    var handle: Int
    var id: Int
    var kind: Int

    def __init__(out self, handle: Int, id: Int, kind: Int):
        self.handle = handle
        self.id = id
        self.kind = kind


struct DynObject(Copyable, Movable):
    """Decoded dynamic block graph object staged for export."""

    var handle: Int
    var owner: Int
    var reactor: Int
    var type_name: String
    var tags: MlTags

    def __init__(
        out self, handle: Int, owner: Int, reactor: Int, type_name: String
    ):
        self.handle = handle
        self.owner = owner
        self.reactor = reactor
        self.type_name = type_name
        self.tags = MlTags()


def is_dynamic_app_name(name: String) -> Bool:
    """Return True if `name` is one of the dynamic block XDATA app IDs."""
    return (
        name == "AcDbDynamicBlockTrueName"
        or name == "AcDbDynamicBlockGUID"
        or name == "AcDbBlockRepETag"
        or name == "AcDbBlockRepBTag"
        or name == "ACAUTHENVIRON"
        or name == "AcDbBlockArrayActionTag"
    )


def decode_dynamic_xdata(
    data: List[UInt8],
    prefix_start: BitCursor,
    app_names: Dict[Int, String],
    mut tags: MlTags,
    only_app: String = "",
) -> Bool:
    """Decode dynamic block XDATA chunks from an object record prefix."""
    var prefix = prefix_start
    while not prefix.failed:
        var size = take_short(data, prefix)
        if size == 0:
            break
        var app_handle = take_handle(data, prefix, 0)
        if prefix.failed or size > (prefix.end - prefix.pos) // 8:
            return False
        var chunk = prefix
        chunk.end = prefix.pos + size * 8
        prefix.pos += size * 8
        if app_handle == 0 or app_handle not in app_names:
            continue
        var app_name = app_names.get(app_handle, "")
        if not is_dynamic_app_name(app_name):
            continue
        if only_app.byte_length() > 0 and app_name != only_app:
            continue
        tags.add_mark(1001, app_name)
        while chunk.pos < chunk.end and not chunk.failed:
            var code = take(data, chunk, 8)
            if code == 0:
                var chars = take_le(data, chunk, 2)
                if chars * 16 > chunk.end - chunk.pos:
                    return False
                var units = List[Int](capacity=chars)
                for _ in range(chars):
                    units.append(take_le(data, chunk, 2))
                tags.add_text(1000, utf16_units_to_string(units))
            elif code == 5:
                var handle = 0
                for _ in range(8):
                    handle = (handle << 8) | take(data, chunk, 8)
                tags.add_ref(1005, handle)
            elif code == 10:
                for i in range(3):
                    tags.add_real_unchecked(
                        1010 + 10 * i, take_double(data, chunk)
                    )
            elif code == 70:
                var v = take_le(data, chunk, 2)
                if v >= 0x8000:
                    v -= 0x10000
                tags.add_number(1070, v, ML_LONG)
            elif code == 71:
                var v = take_le(data, chunk, 4)
                if v >= 0x80000000:
                    v -= 0x100000000
                tags.add_number(1071, v, ML_LONG)
            else:
                return False
        if chunk.failed:
            return False
    return not prefix.failed


def decode_eval_expr(
    data: List[UInt8], mut d: MlDecoder, mut tags: MlTags
) -> Int:
    """Decode an `AcDbEvalExpr` header and optional typed expression value."""
    _ = take_long(data, d.body)  # parent id
    var major = take_long(data, d.body)
    var minor = take_long(data, d.body)
    var raw_kind = take_short(data, d.body)
    var kind = raw_kind if raw_kind < 0x8000 else raw_kind - 0x10000

    tags.add_mark(100, "AcDbEvalExpr")
    var id_slot = len(tags.items)
    tags.add_number(90, 0, ML_LONG)
    tags.add_number(98, major, ML_LONG)
    tags.add_number(99, minor, ML_LONG)
    if kind != -9999:
        tags.add_mark(1, "")
        tags.add_number(70, kind, ML_LONG)
        if kind == 40:
            _ = d.read_field(data, tags, 140, ML_REAL)
            var last = len(tags.items) - 1
            var v = tags.items[last].real
            if v == DYN_DBL_MAX or v == DYN_DBL_MAX / 10.0:
                tags.items[last].real = DYN_UNINITIALIZED_REAL
        elif kind == 1:
            _ = d.read_field(data, tags, 1, ML_TEXT)
        elif kind == 70:
            _ = d.read_field(data, tags, 70, ML_SHORT)
        elif kind == 90:
            _ = d.read_field(data, tags, 90, ML_LONG)
        else:
            d.body.failed = True
            return 0
    var node_id = take_long(data, d.body)
    tags.items[id_slot].number = node_id
    return node_id


def decode_block_element(data: List[UInt8], mut d: MlDecoder, mut tags: MlTags):
    """Decode the common `AcDbBlockElement` fields."""
    tags.add_mark(100, "AcDbBlockElement")
    _ = d.read_field(data, tags, 300, ML_TEXT)
    _ = d.read_field(data, tags, 98, ML_LONG)
    _ = d.read_field(data, tags, 99, ML_LONG)
    _ = d.read_field(data, tags, 1071, ML_LONG)


def _find_node_link(nodes: List[DynNodeLink], id: Int) -> Int:
    if id == 0:
        return -1
    for i in range(len(nodes)):
        if nodes[i].id == id and nodes[i].handle != 0:
            return i
    return -1


def _read_lookup_cell_text(
    data: List[UInt8], mut d: MlDecoder, mut tags: MlTags, group: Int
) -> Bool:
    if d.body.failed:
        return False
    var text = take_text(data, d.strings)
    if d.strings.failed:
        d.body.failed = True
        return False
    var raw = text.as_bytes()
    for i in range(len(raw)):
        if raw[i] == 13 or raw[i] == 10:
            d.strings.failed = True
            d.body.failed = True
            return False
    tags.add_text(group, text)
    return True


def decode_lookup_parameter(
    data: List[UInt8],
    mut d: MlDecoder,
    mut tags: MlTags,
    nodes: List[DynNodeLink],
) -> Bool:
    """Decode an `AcDbBlockLookUpParameter` linking to a lookup action."""
    tags.add_mark(100, "AcDbBlockLookUpParameter")
    if not _read_lookup_cell_text(data, d, tags, 303):
        return False
    if not _read_lookup_cell_text(data, d, tags, 304):
        return False
    var action_id = d.read_field(data, tags, 94, ML_LONG)
    var idx = _find_node_link(nodes, action_id)
    if idx < 0 or nodes[idx].kind != DYN_LOOKUP_ACTION:
        d.body.failed = True
        return False
    return not d.body.failed


def decode_lookup_action(
    data: List[UInt8],
    mut d: MlDecoder,
    mut tags: MlTags,
    nodes: List[DynNodeLink],
) -> Bool:
    """Decode a lookup table action with bounded row/column cells."""
    var rows = d.read_field(data, tags, 92, ML_LONG)
    var cols = d.read_field(data, tags, 93, ML_LONG)
    if (
        d.body.failed
        or d.strings.failed
        or rows <= 0
        or cols <= 0
        or rows > DYN_LOOKUP_MAX_CELLS // cols
        or d.body.pos >= d.body.end
        or cols > (d.body.end - d.body.pos - 1) // 8
        or d.strings.pos > d.strings.end
        or rows * cols + 2 * cols > (d.strings.end - d.strings.pos) // 2
    ):
        d.body.failed = True
        return False
    tags.add_mark(301, "")
    for _ in range(rows * cols):  # pragma: no branch
        if not _read_lookup_cell_text(data, d, tags, 302):
            return False
    for _ in range(cols):  # pragma: no branch
        tags.add_mark(303, "")
        var target_id = d.read_field(data, tags, 94, ML_LONG)
        var value_type = d.read_field(data, tags, 95, ML_LONG)
        var idx = _find_node_link(nodes, target_id)
        if (
            idx < 0
            or nodes[idx].kind == DYN_LOOKUP_ACTION
            or (value_type != 1 and value_type != 40)
        ):
            d.body.failed = True
            return False
        var flags = take_long(data, d.body)
        var b282 = take(data, d.body, 1)
        var b281 = take(data, d.body, 1)
        if d.body.failed:
            return False
        tags.add_number(96, flags, ML_LONG)
        tags.add_number(282, b282, ML_LONG)
        if not _read_lookup_cell_text(data, d, tags, 305):
            return False
        tags.add_number(281, b281, ML_LONG)
        if not _read_lookup_cell_text(data, d, tags, 304):
            return False
    _ = d.read_field(data, tags, 280, ML_BIT)
    return not d.body.failed


def _read_value_set(
    data: List[UInt8],
    mut d: MlDecoder,
    mut tags: MlTags,
    description_group: Int,
    flags_group: Int,
    first_real_group: Int,
    count_group: Int,
) -> Bool:
    tags.add_mark(description_group, "")
    _ = d.read_field(data, tags, flags_group, ML_LONG)
    for i in range(3):
        _ = d.read_field(data, tags, first_real_group + i, ML_REAL)
    var count = d.read_field(data, tags, count_group, ML_SHORT)
    if d.body.failed or count > 32767 or count > (d.body.end - d.body.pos) // 2:
        d.body.failed = True
        return False
    for _ in range(count):
        if d.body.failed:
            return False
        _ = d.read_field(data, tags, first_real_group + 3, ML_REAL)
    return not d.body.failed


def decode_polar_or_xy_parameter(
    data: List[UInt8],
    mut d: MlDecoder,
    mut tags: MlTags,
    kind: Int,
) -> Bool:
    """Decode an `AcDbBlockPolarParameter` or `AcDbBlockXYParameter`.

    For XY parameters, DWG stores the X value set before the Y value set,
    whereas DXF emits Y before X.
    """
    if kind != DYN_POLAR and kind != DYN_XY:
        d.body.failed = True
        return False
    tags.add_mark(
        100,
        "AcDbBlockPolarParameter" if kind
        == DYN_POLAR else "AcDbBlockXYParameter",
    )
    for g in range(305, 309):
        _ = d.read_field(data, tags, g, ML_TEXT)
    if kind == DYN_POLAR:
        _ = d.read_field(data, tags, 140, ML_REAL)
        if not _read_value_set(data, d, tags, 309, 96, 141, 175):
            return False
        if not _read_value_set(data, d, tags, 410, 97, 145, 176):
            return False
        return True

    _ = d.read_field(data, tags, 141, ML_REAL)
    _ = d.read_field(data, tags, 140, ML_REAL)
    var x_tags = MlTags()
    var y_tags = MlTags()
    if not _read_value_set(data, d, x_tags, 410, 96, 142, 175):
        return False
    if not _read_value_set(data, d, y_tags, 309, 97, 146, 176):
        return False
    # Emit Y before X to match DXF serialization order.
    tags.extend_from(y_tags)
    tags.extend_from(x_tags)
    return True


def decode_array_or_polar_stretch_action(
    data: List[UInt8],
    mut d: MlDecoder,
    mut tags: MlTags,
    kind: Int,
    nodes: List[DynNodeLink],
    entity_types: Dict[Int, Int],
) -> Bool:
    """Decode an `Array` or `Polar Stretch` dynamic block action."""
    if kind != DYN_ARRAY and kind != DYN_POLAR_STRETCH:
        d.body.failed = True
        return False
    var connections = 4 if kind == DYN_ARRAY else 6
    for i in range(connections):  # pragma: no branch
        var target_id = d.read_field(data, tags, 92 + i, ML_LONG)
        if _find_node_link(nodes, target_id) < 0:
            d.body.failed = True
            return False
        if kind == DYN_POLAR_STRETCH:
            _ = d.read_field(data, tags, 301 + i, ML_TEXT)

    if kind == DYN_ARRAY:
        for i in range(connections):  # pragma: no branch
            _ = d.read_field(data, tags, 301 + i, ML_TEXT)
        _ = d.read_field(data, tags, 140, ML_REAL)
        _ = d.read_field(data, tags, 141, ML_REAL)
        return not d.body.failed

    var frame_count = d.read_field(data, tags, 73, ML_LONG)
    if (
        d.body.failed
        or frame_count > 4096
        or frame_count > (d.body.end - d.body.pos) // 128
    ):
        d.body.failed = True
        return False
    for _ in range(frame_count):
        tags.add_real_unchecked(1011, take_double(data, d.body))
        tags.add_real_unchecked(1021, take_double(data, d.body))

    var rotate_count = d.read_field(data, tags, 72, ML_LONG)
    if (
        d.body.failed
        or rotate_count > 4096
        or rotate_count > (d.refs.end - d.refs.pos) // 8
    ):
        d.body.failed = True
        return False
    for _ in range(rotate_count):
        var h = take_handle(data, d.refs, d.handle)
        if h == 0 or h not in entity_types:
            d.refs.failed = True
            return False
        var etype = entity_types.get(h, 0)
        if etype >= 0x04 and etype <= 0x06:
            d.refs.failed = True
            return False
        tags.add_ref(331, h)

    var stretch_count = d.read_field(data, tags, 74, ML_LONG)
    if (
        d.body.failed
        or stretch_count > 4096
        or stretch_count > (d.body.end - d.body.pos) // 2
        or stretch_count > (d.refs.end - d.refs.pos) // 8
    ):
        d.body.failed = True
        return False
    var seen_stretch = List[Int]()
    for _ in range(stretch_count):
        var h = take_handle(data, d.refs, d.handle)
        if h == 0 or h not in entity_types:
            d.refs.failed = True
            return False
        if entity_types.get(h, 0) != DYN_LINE_TYPE:
            d.body.failed = True
            return False
        for s_idx in range(len(seen_stretch)):
            if seen_stretch[s_idx] == h:
                d.refs.failed = True
                return False
        seen_stretch.append(h)
        tags.add_ref(332, h)
        var verts = d.read_field(data, tags, 75, ML_SHORT)
        if verts <= 0 or verts > 2 or verts > (d.body.end - d.body.pos) // 2:
            d.body.failed = True
            return False
        for _ in range(verts):  # pragma: no branch
            var v_idx = d.read_field(data, tags, 76, ML_LONG)
            if v_idx >= 2 or d.body.failed:
                d.body.failed = True
                return False

    _ = d.read_field(data, tags, 78, ML_LONG)
    _ = d.read_field(data, tags, 141, ML_REAL)
    _ = d.read_field(data, tags, 140, ML_REAL)
    _ = d.read_field(data, tags, 77, ML_LONG)
    return not d.body.failed and not d.refs.failed


def _dyn_class_name(kind: Int) -> String:
    if kind == DYN_LINEAR:
        return "AcDbBlockLinearParameter"
    if kind == DYN_ROTATION:
        return "AcDbBlockRotationParameter"
    if kind == DYN_MOVE:
        return "AcDbBlockMoveAction"
    if kind == DYN_FLIP_ACTION:
        return "AcDbBlockFlipAction"
    if kind == DYN_SCALE:
        return "AcDbBlockScaleAction"
    if kind == DYN_ROTATE:
        return "AcDbBlockRotationAction"
    if kind == DYN_LOOKUP_ACTION:
        return "AcDbBlockLookupAction"
    return "AcDbBlockStretchAction"


def _read_param_property(
    data: List[UInt8],
    mut d: MlDecoder,
    mut tags: MlTags,
    count_code: Int,
    index_code: Int,
    label_code: Int,
) -> Int:
    var present = d.read_field(data, tags, count_code, ML_SHORT)
    if present != 0:
        _ = d.read_field(data, tags, index_code, ML_LONG)
        _ = d.read_field(data, tags, label_code, ML_TEXT)
    return present


def decode_dynamic_parameter(
    data: List[UInt8],
    mut d: MlDecoder,
    mut tags: MlTags,
    kind: Int,
    nodes: List[DynNodeLink],
):
    """Decode any 1-point or 2-point dynamic block parameter into `tags`."""
    tags.add_mark(100, "AcDbBlockParameter")
    _ = d.read_field(data, tags, 280, ML_BIT)
    _ = d.read_field(data, tags, 281, ML_BIT)

    var is_two_point = (
        kind == DYN_FLIP
        or kind == DYN_ALIGNMENT
        or kind == DYN_LINEAR
        or kind == DYN_ROTATION
        or kind == DYN_POLAR
        or kind == DYN_XY
    )
    if is_two_point:
        tags.add_mark(100, "AcDbBlock2PtParameter")
        _ = d.read_field(data, tags, 1010, ML_POINT)
        _ = d.read_field(data, tags, 1011, ML_POINT)
        tags.add_number(170, 4)
        var at = len(tags.items)
        for _ in range(4):
            tags.add_number(91, 0)
        var props = 0
        for i in range(4):
            props |= _read_param_property(
                data, d, tags, 171 + i, 92 + i, 301 + i
            )
        for i in range(4):
            var v = take_long(data, d.body)
            tags.items[at + i].number = v
        _ = d.read_field(data, tags, 177, ML_SHORT)
        if kind == DYN_POLAR or kind == DYN_XY:
            _ = decode_polar_or_xy_parameter(data, d, tags, kind)
            return
        if kind == DYN_ALIGNMENT:
            if props != 0:
                d.body.failed = True
            tags.add_mark(100, "AcDbBlockAlignmentParameter")
            _ = d.read_field(data, tags, 280, ML_BIT)
            return
        if kind == DYN_LINEAR or kind == DYN_ROTATION:
            tags.add_mark(100, _dyn_class_name(kind))
            _ = d.read_field(data, tags, 305, ML_TEXT)
            _ = d.read_field(data, tags, 306, ML_TEXT)
            if kind == DYN_ROTATION:
                _ = d.read_field(data, tags, 1011, ML_POINT)
            _ = d.read_field(data, tags, 140, ML_REAL)
            tags.add_mark(307, "")
            _ = d.read_field(data, tags, 96, ML_LONG)
            for grp in range(141, 144):
                _ = d.read_field(data, tags, grp, ML_REAL)
            var list_count = d.read_field(data, tags, 175, ML_SHORT)
            if list_count > 4096 or list_count > (d.body.end - d.body.pos) // 2:
                d.body.failed = True
                return
            for _ in range(list_count):
                if d.body.failed:
                    break
                _ = d.read_field(data, tags, 144, ML_REAL)
            return
        tags.add_mark(100, "AcDbBlockFlipParameter")
        for grp in range(305, 309):
            _ = d.read_field(data, tags, grp, ML_TEXT)
        _ = d.read_field(data, tags, 1012, ML_POINT)
        var flip_val = take_long(data, d.body)
        _ = d.read_field(data, tags, 309, ML_TEXT)
        tags.add_number(96, flip_val)
        return

    tags.add_mark(100, "AcDbBlock1PtParameter")
    _ = d.read_field(data, tags, 1010, ML_POINT)
    var at = len(tags.items)
    tags.add_number(93, 0)
    var props = _read_param_property(data, d, tags, 170, 91, 301)
    props |= _read_param_property(data, d, tags, 171, 92, 302)
    var id_val = take_long(data, d.body)
    tags.items[at].number = id_val
    if kind == DYN_BASE_POINT:
        if props != 0 or id_val != 0:
            d.body.failed = True
        tags.add_mark(100, "AcDbBlockBasepointParameter")
        _ = d.read_field(data, tags, 1011, ML_POINT)
        _ = d.read_field(data, tags, 1012, ML_POINT)
        return
    if kind == DYN_LOOKUP:
        _ = decode_lookup_parameter(data, d, tags, nodes)
        return
    if kind == DYN_POINT:
        tags.add_mark(100, "AcDbBlockPointParameter")
        _ = d.read_field(data, tags, 303, ML_TEXT)
        _ = d.read_field(data, tags, 304, ML_TEXT)
        _ = d.read_field(data, tags, 1011, ML_POINT)
        return
    tags.add_mark(100, "AcDbBlockVisibilityParameter")
    _ = d.read_field(data, tags, 281, ML_BIT)
    _ = d.read_field(data, tags, 301, ML_TEXT)
    _ = d.read_field(data, tags, 302, ML_TEXT)
    _ = d.read_field(data, tags, 91, ML_BIT)
    var refs = d.read_field(data, tags, 93, ML_LONG)
    if d.refs.failed or refs > (d.refs.end - d.refs.pos) // 8:
        d.body.failed = True
        return
    for _ in range(refs):
        _ = d.read_field(data, tags, 331, ML_REF)
    var state_count = d.read_field(data, tags, 92, ML_LONG)
    if state_count > 4096 or state_count > (d.body.end - d.body.pos) // 4:
        d.body.failed = True
        return
    for _ in range(state_count):
        if d.body.failed:
            break
        _ = d.read_field(data, tags, 303, ML_TEXT)
        for grp in range(94, 96):
            var r_count = d.read_field(data, tags, grp, ML_LONG)
            if d.refs.failed or r_count > (d.refs.end - d.refs.pos) // 8:
                d.body.failed = True
                return
            for _ in range(r_count):
                _ = d.read_field(data, tags, 332 + grp - 94, ML_REF)


def decode_dynamic_action(
    data: List[UInt8],
    mut d: MlDecoder,
    mut tags: MlTags,
    kind: Int,
    nodes: List[DynNodeLink],
):
    """Decode any dynamic block action (`Move`, `Flip`, `Scale`, `Rotate`, `Lookup`).
    """
    var loc_x = take_bd(data, d.body)
    var loc_y = take_bd(data, d.body)
    var loc_z = take_bd(data, d.body)
    var deps = take_long(data, d.body)
    if d.refs.failed or deps > (d.refs.end - d.refs.pos) // 8:
        d.body.failed = True
        return
    tags.add_mark(100, "AcDbBlockAction")
    var count = d.read_field(data, tags, 70, ML_LONG)
    if count > 4096 or count > (d.body.end - d.body.pos) // 2:
        d.body.failed = True
        return
    for _ in range(count):
        if d.body.failed:
            break
        _ = d.read_field(data, tags, 91, ML_LONG)
    tags.add_number(71, deps)
    for _ in range(deps):
        if d.refs.failed:
            break
        var target = take_handle(data, d.refs, d.handle)
        if target != 0:
            tags.add_ref(330, target)
    tags.add_real_unchecked(1010, loc_x)
    tags.add_real_unchecked(1020, loc_y)
    tags.add_real_unchecked(1030, loc_z)

    if kind == DYN_SCALE or kind == DYN_ROTATE:
        var ox = take_bd(data, d.body)
        var oy = take_bd(data, d.body)
        var oz = take_bd(data, d.body)
        tags.add_mark(100, "AcDbBlockActionWithBasePt")
        _ = d.read_field(data, tags, 92, ML_LONG)
        _ = d.read_field(data, tags, 93, ML_LONG)
        _ = d.read_field(data, tags, 301, ML_TEXT)
        _ = d.read_field(data, tags, 302, ML_TEXT)
        tags.add_real_unchecked(1011, ox)
        tags.add_real_unchecked(1021, oy)
        tags.add_real_unchecked(1031, oz)
        _ = d.read_field(data, tags, 280, ML_BIT)
        _ = d.read_field(data, tags, 1012, ML_POINT)
        tags.add_mark(100, _dyn_class_name(kind))
        var conn_count = 3 if kind == DYN_SCALE else 1
        for i in range(conn_count):  # pragma: no branch
            _ = d.read_field(data, tags, 94 + i, ML_LONG)
        for i in range(conn_count):  # pragma: no branch
            _ = d.read_field(data, tags, 303 + i, ML_TEXT)
        if kind == DYN_SCALE and take(data, d.body, 8) != 0:
            d.body.failed = True
        return

    tags.add_mark(100, _dyn_class_name(kind))
    if kind == DYN_LOOKUP_ACTION:
        if not d.body.failed and not d.refs.failed:
            _ = decode_lookup_action(data, d, tags, nodes)
        return
    if kind == DYN_MOVE:
        for i in range(2):
            _ = d.read_field(data, tags, 92 + i, ML_LONG)
            _ = d.read_field(data, tags, 301 + i, ML_TEXT)
        _ = d.read_field(data, tags, 140, ML_REAL)
        _ = d.read_field(data, tags, 141, ML_REAL)
        tags.add_number(280, take(data, d.body, 8))
        return
    for i in range(4):
        _ = d.read_field(data, tags, 92 + i, ML_LONG)
    for i in range(4):
        _ = d.read_field(data, tags, 301 + i, ML_TEXT)


struct SortentsPair(Copyable, Movable):
    """One `(entity handle, draw-order key)` pair from a `SORTENTSTABLE`."""

    var member: Int
    var key: Int

    def __init__(out self, member: Int, key: Int):
        self.member = member
        self.key = key


def decode_sortents_table(
    data: List[UInt8],
    mut r: ObjectRecord,
    expected_block: Int,
    mut out_tags: MlTags,
) -> Bool:
    """Decode a `SORTENTSTABLE` record sorted by entity handle, rejecting duplicates.
    """
    var count = take_long(data, r.body)
    if (
        r.body.failed
        or count > 4096
        or count > (r.body.end - r.body.pos) // 8
        or take_handle(data, r.refs, r.handle) != expected_block
        or r.refs.failed
        or count > (r.refs.end - r.refs.pos) // 8
    ):
        return False
    var pairs = List[SortentsPair](capacity=count)
    for _ in range(count):
        var key = take_handle(data, r.body, r.handle)
        var member = take_handle(data, r.refs, r.handle)
        if r.body.failed or r.refs.failed or key == 0 or member == 0:
            return False
        pairs.append(SortentsPair(member, key))
    # Insertion sort pairs by member handle (deterministic, no duplicate members).
    for i in range(1, len(pairs)):
        var cur = pairs[i].copy()
        var j = i - 1
        while j >= 0 and pairs[j].member > cur.member:
            pairs[j + 1] = pairs[j].copy()
            j -= 1
        pairs[j + 1] = cur^
    for i in range(1, len(pairs)):
        if pairs[i - 1].member == pairs[i].member:
            return False
    out_tags.add_mark(100, "AcDbSortentsTable")
    out_tags.add_ref(330, expected_block)
    for i in range(len(pairs)):
        out_tags.add_ref(331, pairs[i].member)
        out_tags.add_ref(5, pairs[i].key)
    return True


def validate_alignment_graph_edges(
    parameter_slot: Int,
    grip_slot: Int,
    comp_a_slot: Int,
    comp_b_slot: Int,
    edge_from: List[Int],
    edge_to: List[Int],
) -> Bool:
    """Validate that an alignment graph contains exactly the three required edges.
    """
    if len(edge_from) != 3 or len(edge_to) != 3:
        return False
    if comp_a_slot == comp_b_slot:
        return False
    var seen = 0
    for i in range(3):
        var src = edge_from[i]
        var dst = edge_to[i]
        var role = 0
        if src == grip_slot and dst == parameter_slot:
            role = 1
        elif src == parameter_slot and dst == comp_a_slot:
            role = 2
        elif src == parameter_slot and dst == comp_b_slot:
            role = 4
        if role == 0 or (seen & role) != 0:
            return False
        seen |= role
    return seen == 7


def dynamic_node_kind_from_name(name: String) -> Int:
    """Map a dynamic block node DXF class name to a `DYN_*` constant, or -1."""
    if name == "BLOCKLINEARPARAMETER":
        return DYN_LINEAR
    if name == "BLOCKROTATIONPARAMETER":
        return DYN_ROTATION
    if name == "BLOCKFLIPPARAMETER":
        return DYN_FLIP
    if name == "BLOCKALIGNMENTPARAMETER":
        return DYN_ALIGNMENT
    if name == "BLOCKPOLARPARAMETER":
        return DYN_POLAR
    if name == "BLOCKXYPARAMETER":
        return DYN_XY
    if name == "BLOCKBASEPOINTPARAMETER":
        return DYN_BASE_POINT
    if name == "BLOCKLOOKUPPARAMETER":
        return DYN_LOOKUP_PARAM
    if name == "BLOCKPOINTPARAMETER":
        return DYN_POINT
    if name == "BLOCKVISIBILITYPARAMETER":
        return DYN_VISIBILITY
    if name == "BLOCKMOVEACTION":
        return DYN_MOVE
    if name == "BLOCKFLIPACTION":
        return DYN_FLIP_ACTION
    if name == "BLOCKSCALEACTION":
        return DYN_SCALE
    if name == "BLOCKROTATIONACTION":
        return DYN_ROTATE
    if name == "BLOCKLOOKUPACTION":
        return DYN_LOOKUP_ACTION
    if name == "BLOCKSTRETCHACTION":
        return DYN_STRETCH
    if name == "BLOCKPOLARSTRETCHACTION":
        return DYN_POLAR_STRETCH
    if name == "BLOCKARRAYACTION":
        return DYN_ARRAY
    if name == "BLOCKGRIPLOCATIONCOMPONENT":
        return DYN_GRIP_EXPR
    if name == "BLOCKFLIPGRIP":
        return DYN_FLIP_GRIP
    if name == "BLOCKVISIBILITYGRIP":
        return DYN_VIS_GRIP
    if name == "BLOCKXYGRIP":
        return DYN_XY_GRIP
    if name == "BLOCKALIGNMENTGRIP":
        return DYN_ALIGNMENT_GRIP
    if name == "BLOCKLINEARGRIP":
        return DYN_LINEAR_GRIP
    if name == "BLOCKROTATIONGRIP":
        return DYN_ROTATION_GRIP
    if name == "BLOCKLOOKUPGRIP":
        return DYN_LOOKUP_GRIP
    if name == "BLOCKPOLARGRIP":
        return DYN_POLAR_GRIP
    if name == "ACDBEVALEXPR" or name == "BLOCKPROPERTIESTABLE":
        return DYN_PROXY_NODE
    return -1


def _dyn_grip_subclass(kind: Int) -> String:
    if kind == DYN_FLIP_GRIP:
        return "AcDbBlockFlipGrip"
    if kind == DYN_VIS_GRIP:
        return "AcDbBlockVisibilityGrip"
    if kind == DYN_XY_GRIP:
        return "AcDbBlockXYGrip"
    if kind == DYN_ALIGNMENT_GRIP:
        return "AcDbBlockAlignmentGrip"
    if kind == DYN_LINEAR_GRIP:
        return "AcDbBlockLinearGrip"
    if kind == DYN_ROTATION_GRIP:
        return "AcDbBlockRotationGrip"
    if kind == DYN_LOOKUP_GRIP:
        return "AcDbBlockLookUpGrip"
    if kind == DYN_POLAR_GRIP:
        return "AcDbBlockPolarGrip"
    return "AcDbBlockGrip"


def decode_eval_graph_record(
    data: List[UInt8],
    mut r: ObjectRecord,
    version_year: Int,
    mut out_owner: Int,
    mut out_tags: MlTags,
    mut out_node_handles: List[Int],
    mut out_node_ids: List[Int],
) -> Bool:
    """Decode an `ACAD_EVALUATION_GRAPH` record and its node table and edges."""
    var xdict = 0
    if not object_header(data, r, version_year, out_owner, xdict):
        return False
    var d = MlDecoder(r, BitCursor(r.body.base, 0, 0, True), version_year)
    out_tags.add_mark(100, "AcDbEvalGraph")
    _ = d.read_field(data, out_tags, 96, ML_LONG)
    _ = d.read_field(data, out_tags, 97, ML_LONG)
    var count = take_long(data, d.body)
    if (
        d.body.failed
        or count <= 0
        or count > 4096
        or count > (d.body.end - d.body.pos) // 14
        or count > (d.refs.end - d.refs.pos) // 8
    ):
        return False
    out_node_handles.clear()
    out_node_ids.clear()
    for _ in range(count):  # pragma: no branch
        var _slot = d.read_field(data, out_tags, 91, ML_LONG)
        var node_flags = d.read_field(data, out_tags, 93, ML_LONG)
        if node_flags != 32:
            return False
        var node_id = d.read_field(data, out_tags, 95, ML_LONG)
        var node_h = take_handle(data, d.refs, d.handle)
        if node_h == 0 or node_id == 0 or d.refs.failed:
            return False
        out_node_handles.append(node_h)
        out_node_ids.append(node_id)
        out_tags.add_ref(360, node_h)
        for _ in range(4):
            _ = d.read_field(data, out_tags, 92, ML_LONG)
    var edges = take_long(data, d.body)
    if (
        d.body.failed
        or edges > 32768
        or edges > (d.body.end - d.body.pos) // 20
    ):
        return False
    var edge_codes: List[Int] = [92, 93, 94, 91, 91, 92, 92, 92, 92, 92]
    for _ in range(edges):
        for j in range(len(edge_codes)):  # pragma: no branch
            var v = d.read_field(data, out_tags, edge_codes[j], ML_LONG)
            if (j == 3 or j == 4) and v >= count:
                return False
    return not d.body.failed and not d.refs.failed


def decode_dynamic_node_record(
    data: List[UInt8],
    mut r: ObjectRecord,
    version_year: Int,
    kind: Int,
    expected_graph: Int,
    expected_id: Int,
    nodes: List[DynNodeLink],
    mut out_tags: MlTags,
) -> Bool:
    """Decode one dynamic block parameter, action, grip, or expression node."""
    var strings = record_strings(data, r.body)
    var has_strings = not strings.failed
    if not has_strings and kind != DYN_PROXY_NODE:
        return False
    if has_strings:
        r.body.end = strings.pos
    var owner = 0
    var xdict = 0
    if not object_header(data, r, version_year, owner, xdict):
        return False
    if expected_graph != 0 and owner != expected_graph:
        return False
    var d = MlDecoder(r, strings, version_year)
    var expr_id = decode_eval_expr(data, d, out_tags)
    if expr_id != expected_id:
        return False
    if kind == DYN_PROXY_NODE:
        return not has_strings or (
            not d.strings.failed and d.strings.pos == d.strings.end
        )
    if kind != DYN_GRIP_EXPR:
        decode_block_element(data, d, out_tags)
    if (
        kind == DYN_FLIP
        or kind == DYN_VISIBILITY
        or kind == DYN_POINT
        or kind == DYN_BASE_POINT
        or kind == DYN_ALIGNMENT
        or kind == DYN_LINEAR
        or kind == DYN_ROTATION
        or kind == DYN_LOOKUP_PARAM
        or kind == DYN_POLAR
        or kind == DYN_XY
    ):
        decode_dynamic_parameter(data, d, out_tags, kind, nodes)
    elif (
        kind == DYN_FLIP_ACTION
        or kind == DYN_MOVE
        or kind == DYN_SCALE
        or kind == DYN_ROTATE
        or kind == DYN_STRETCH
        or kind == DYN_LOOKUP_ACTION
        or kind == DYN_POLAR_STRETCH
        or kind == DYN_ARRAY
    ):
        decode_dynamic_action(data, d, out_tags, kind, nodes)
    elif kind == DYN_GRIP_EXPR:
        out_tags.add_mark(100, "AcDbBlockGripExpr")
        _ = d.read_field(data, out_tags, 91, ML_LONG)
        _ = d.read_field(data, out_tags, 300, ML_TEXT)
    else:
        out_tags.add_mark(100, "AcDbBlockGrip")
        _ = d.read_field(data, out_tags, 91, ML_LONG)
        _ = d.read_field(data, out_tags, 92, ML_LONG)
        _ = d.read_field(data, out_tags, 1010, ML_POINT)
        _ = d.read_field(data, out_tags, 280, ML_BIT)
        _ = d.read_field(data, out_tags, 93, ML_LONG)
        out_tags.add_mark(100, _dyn_grip_subclass(kind))
        if kind == DYN_FLIP_GRIP:
            var state = take_long(data, d.body)
            var orient = take_coord(data, d.body)
            out_tags.add_real_unchecked(140, orient.x)
            out_tags.add_real_unchecked(141, orient.y)
            out_tags.add_real_unchecked(142, orient.z)
            out_tags.add_number(93, state)
        elif kind == DYN_ALIGNMENT_GRIP or kind == DYN_LINEAR_GRIP:
            var dir = take_coord(data, d.body)
            out_tags.add_real_unchecked(140, dir.x)
            out_tags.add_real_unchecked(141, dir.y)
            out_tags.add_real_unchecked(142, dir.z)
    if d.body.failed or d.refs.failed or d.strings.pos != d.strings.end:
        return False
    return True
