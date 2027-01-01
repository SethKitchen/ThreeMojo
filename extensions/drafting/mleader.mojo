# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""`AcDbMLeader` and `AcDbMLeaderStyle` decoders.

DWG stores leader branch streams before context fields, whereas DXF wraps
branches inside `CONTEXT_DATA{ ... }`. Tags are staged into separate
context, branch, and tail buffers so truncated records never emit partial
DXF entities.
"""

from extensions.drafting.dwg_objects import ObjectRecord, take
from extensions.drafting.dwg_stream import (
    ML_BIT,
    ML_COLOR,
    ML_LONG,
    ML_POINT,
    ML_REAL,
    ML_REF,
    ML_SHORT,
    ML_TEXT,
    MlDecoder,
    MlTags,
    record_strings,
)


struct MLeaderPayload(Copyable, Movable):
    """Decoded `AcDbMLeader` staged in DXF section order."""

    var context: MlTags
    var branches: MlTags
    var tail: MlTags
    var complete: Bool

    def __init__(out self):
        self.context = MlTags()
        self.branches = MlTags()
        self.tail = MlTags()
        self.complete = False

    def to_dxf(self) -> String:
        """Emit context, branches, and trailing overrides in DXF order."""
        var out = self.context.to_dxf()
        out += self.branches.to_dxf()
        out += self.tail.to_dxf()
        return out^


def _read_breaks(data: List[UInt8], mut d: MlDecoder, mut tags: MlTags):
    var n = d.read_count(data, 12)
    for _ in range(n):
        if d.body.failed:
            return
        _ = d.read_field(data, tags, 11, ML_POINT)
        _ = d.read_field(data, tags, 12, ML_POINT)


def _read_branches(data: List[UInt8], mut d: MlDecoder, mut tags: MlTags):
    var branches = d.read_count(data, 12)
    for _ in range(branches):
        if d.body.failed:
            return
        tags.add_mark(302, "LEADER{")
        var has_last = d.read_field(data, tags, 290, ML_BIT)
        var has_dogleg = d.read_field(data, tags, 291, ML_BIT)
        if has_last != 0:
            _ = d.read_field(data, tags, 10, ML_POINT)
        if has_dogleg != 0:
            _ = d.read_field(data, tags, 11, ML_POINT)
        _read_breaks(data, d, tags)
        _ = d.read_field(data, tags, 90, ML_LONG)
        _ = d.read_field(data, tags, 40, ML_REAL)

        var lines = d.read_count(data, 20)
        for _ in range(lines):
            if d.body.failed:
                return
            var points = d.read_count(data, 6)
            tags.add_mark(304, "LEADER_LINE{")
            for _ in range(points):
                if d.body.failed:
                    return
                _ = d.read_field(data, tags, 10, ML_POINT)
            _read_breaks(data, d, tags)
            _ = d.read_field(data, tags, 91, ML_LONG)
            if d.version >= 2010:
                var override_mark = len(tags.items)
                _ = d.read_field(data, tags, 170, ML_SHORT)
                _ = d.read_field(data, tags, 92, ML_COLOR)
                _ = d.read_field(data, tags, 340, ML_REF)
                _ = d.read_field(data, tags, 171, ML_LONG)
                _ = d.read_field(data, tags, 40, ML_REAL)
                _ = d.read_field(data, tags, 341, ML_REF)
                var override_flags = d.read_field(data, tags, 93, ML_LONG)
                if override_flags == 0:
                    tags.truncate(override_mark)
            tags.add_mark(305, "}")

        if d.version >= 2010:
            _ = d.read_field(data, tags, 271, ML_SHORT)
        else:
            tags.add_short(271, 0)
        tags.add_mark(303, "}")


def _read_context(data: List[UInt8], mut d: MlDecoder, mut tags: MlTags):
    _ = d.read_field(data, tags, 40, ML_REAL)
    _ = d.read_field(data, tags, 10, ML_POINT)
    _ = d.read_field(data, tags, 41, ML_REAL)
    _ = d.read_field(data, tags, 140, ML_REAL)
    _ = d.read_field(data, tags, 145, ML_REAL)
    _ = d.read_field(data, tags, 174, ML_SHORT)
    _ = d.read_field(data, tags, 175, ML_SHORT)
    _ = d.read_field(data, tags, 176, ML_SHORT)
    _ = d.read_field(data, tags, 177, ML_SHORT)

    var has_text = d.read_field(data, tags, 290, ML_BIT)
    if has_text != 0:
        _ = d.read_field(data, tags, 304, ML_TEXT)
        _ = d.read_field(data, tags, 11, ML_POINT)
        _ = d.read_field(data, tags, 340, ML_REF)
        _ = d.read_field(data, tags, 12, ML_POINT)
        _ = d.read_field(data, tags, 13, ML_POINT)
        _ = d.read_field(data, tags, 42, ML_REAL)
        _ = d.read_field(data, tags, 43, ML_REAL)
        _ = d.read_field(data, tags, 44, ML_REAL)
        _ = d.read_field(data, tags, 45, ML_REAL)
        _ = d.read_field(data, tags, 170, ML_SHORT)
        _ = d.read_field(data, tags, 90, ML_COLOR)
        _ = d.read_field(data, tags, 171, ML_SHORT)
        _ = d.read_field(data, tags, 172, ML_SHORT)
        _ = d.read_field(data, tags, 91, ML_COLOR)
        _ = d.read_field(data, tags, 141, ML_REAL)
        _ = d.read_field(data, tags, 92, ML_LONG)
        _ = d.read_field(data, tags, 291, ML_BIT)
        _ = d.read_field(data, tags, 292, ML_BIT)
        _ = d.read_field(data, tags, 173, ML_SHORT)
        _ = d.read_field(data, tags, 293, ML_BIT)
        _ = d.read_field(data, tags, 142, ML_REAL)
        _ = d.read_field(data, tags, 143, ML_REAL)
        _ = d.read_field(data, tags, 294, ML_BIT)
        var col_count = d.read_count(data, 2)
        for _ in range(col_count):
            if d.body.failed:
                return
            _ = d.read_field(data, tags, 144, ML_REAL)
        _ = d.read_field(data, tags, 295, ML_BIT)
        _ = take(data, d.body, 1)  # DWG-only text flag
        tags.add_bit(296, 0)
    elif d.read_field(data, tags, 296, ML_BIT) != 0:
        _ = d.read_field(data, tags, 341, ML_REF)
        _ = d.read_field(data, tags, 14, ML_POINT)
        _ = d.read_field(data, tags, 15, ML_POINT)
        _ = d.read_field(data, tags, 16, ML_POINT)
        _ = d.read_field(data, tags, 46, ML_REAL)
        _ = d.read_field(data, tags, 93, ML_COLOR)
        for _ in range(16):
            _ = d.read_field(data, tags, 47, ML_REAL)

    _ = d.read_field(data, tags, 110, ML_POINT)
    _ = d.read_field(data, tags, 111, ML_POINT)
    _ = d.read_field(data, tags, 112, ML_POINT)
    _ = d.read_field(data, tags, 297, ML_BIT)


def decode_mleader(
    data: List[UInt8], mut r: ObjectRecord, version: Int
) -> Optional[MLeaderPayload]:
    """Decode an `AcDbMLeader` entity record."""
    var strings = record_strings(data, r.body)
    if not strings.failed:
        r.body.end = strings.pos
    elif r.body.end > r.body.pos:
        var flag_cursor = r.body
        flag_cursor.pos = r.body.end - 1
        if take(data, flag_cursor, 1) == 0:
            r.body.end -= 1
            strings.pos = r.body.end
            strings.end = r.body.end
            strings.failed = False
        else:
            return None
    else:
        return None

    var d = MlDecoder(r, strings, version)
    var ml = MLeaderPayload()

    var format_ver = 2
    if version >= 2010:
        format_ver = d.read_field(data, ml.context, 270, ML_SHORT)
    else:
        ml.context.add_short(270, format_ver)
    if format_ver == 0 or format_ver > 2:
        return None

    ml.context.add_mark(300, "CONTEXT_DATA{")
    _read_branches(data, d, ml.branches)
    _read_context(data, d, ml.context)

    if version >= 2010:
        _ = d.read_field(data, ml.tail, 273, ML_SHORT)
        _ = d.read_field(data, ml.tail, 272, ML_SHORT)
    else:
        ml.tail.add_short(273, 9)
        ml.tail.add_short(272, 9)
    ml.tail.add_mark(301, "}")

    _ = d.read_field(data, ml.tail, 340, ML_REF)
    _ = d.read_field(data, ml.tail, 90, ML_LONG)
    _ = d.read_field(data, ml.tail, 170, ML_SHORT)
    _ = d.read_field(data, ml.tail, 91, ML_COLOR)
    _ = d.read_field(data, ml.tail, 341, ML_REF)
    _ = d.read_field(data, ml.tail, 171, ML_LONG)
    _ = d.read_field(data, ml.tail, 290, ML_BIT)
    _ = d.read_field(data, ml.tail, 291, ML_BIT)
    _ = d.read_field(data, ml.tail, 41, ML_REAL)
    _ = d.read_field(data, ml.tail, 342, ML_REF)
    _ = d.read_field(data, ml.tail, 42, ML_REAL)
    _ = d.read_field(data, ml.tail, 172, ML_SHORT)
    _ = d.read_field(data, ml.tail, 343, ML_REF)
    _ = d.read_field(data, ml.tail, 173, ML_SHORT)
    _ = d.read_field(data, ml.tail, 95, ML_SHORT)
    _ = d.read_field(data, ml.tail, 174, ML_SHORT)
    _ = d.read_field(data, ml.tail, 175, ML_SHORT)
    _ = d.read_field(data, ml.tail, 92, ML_COLOR)
    _ = d.read_field(data, ml.tail, 292, ML_BIT)
    _ = d.read_field(data, ml.tail, 344, ML_REF)
    _ = d.read_field(data, ml.tail, 93, ML_COLOR)
    _ = d.read_field(data, ml.tail, 10, ML_POINT)
    _ = d.read_field(data, ml.tail, 43, ML_REAL)
    _ = d.read_field(data, ml.tail, 176, ML_SHORT)
    _ = d.read_field(data, ml.tail, 293, ML_BIT)

    if version == 2007:
        var arrows = d.read_count(data, 1)
        for _ in range(arrows):
            _ = d.read_field(data, ml.tail, 94, ML_BIT)
            _ = d.read_field(data, ml.tail, 345, ML_REF)

    var labels = d.read_count(data, 4)
    for _ in range(labels):
        if d.body.failed:
            return None
        _ = d.read_field(data, ml.tail, 330, ML_REF)
        _ = d.read_field(data, ml.tail, 177, ML_SHORT)
        _ = d.read_field(data, ml.tail, 44, ML_REAL)
        _ = d.read_field(data, ml.tail, 302, ML_TEXT)

    _ = d.read_field(data, ml.tail, 294, ML_BIT)
    _ = d.read_field(data, ml.tail, 178, ML_SHORT)
    _ = d.read_field(data, ml.tail, 179, ML_SHORT)
    _ = d.read_field(data, ml.tail, 45, ML_REAL)

    if version >= 2010:
        _ = d.read_field(data, ml.tail, 271, ML_SHORT)
        _ = d.read_field(data, ml.tail, 273, ML_SHORT)
        _ = d.read_field(data, ml.tail, 272, ML_SHORT)
    else:
        ml.tail.add_short(271, 0)
        ml.tail.add_short(273, 9)
        ml.tail.add_short(272, 9)

    if version >= 2013:
        _ = d.read_field(data, ml.tail, 295, ML_BIT)
    else:
        ml.tail.add_bit(295, 0)

    ml.complete = (
        d.body.pos == d.body.end
        and d.refs.end - d.refs.pos < 8
        and d.strings.pos == d.strings.end
    )
    if d.body.failed or d.refs.failed:
        return None
    return ml^


def decode_mleader_style(
    data: List[UInt8], mut r: ObjectRecord, version: Int
) -> Optional[MlTags]:
    """Decode an `AcDbMLeaderStyle` dictionary record into DXF tags."""
    var strings = record_strings(data, r.body)
    if strings.failed:
        return None
    r.body.end = strings.pos
    var d = MlDecoder(r, strings, version)
    var tags = MlTags()

    var format_ver = 2
    if version >= 2010:
        format_ver = d.read_field(data, tags, 179, ML_SHORT)
    else:
        tags.add_short(179, format_ver)
    if format_ver == 0 or format_ver > 2:
        return None

    _ = d.read_field(data, tags, 170, ML_SHORT)
    _ = d.read_field(data, tags, 171, ML_SHORT)
    _ = d.read_field(data, tags, 172, ML_SHORT)
    _ = d.read_field(data, tags, 90, ML_LONG)
    _ = d.read_field(data, tags, 40, ML_REAL)
    _ = d.read_field(data, tags, 41, ML_REAL)
    _ = d.read_field(data, tags, 173, ML_SHORT)
    _ = d.read_field(data, tags, 91, ML_COLOR)
    _ = d.read_field(data, tags, 340, ML_REF)
    _ = d.read_field(data, tags, 92, ML_LONG)
    _ = d.read_field(data, tags, 290, ML_BIT)
    _ = d.read_field(data, tags, 42, ML_REAL)
    _ = d.read_field(data, tags, 291, ML_BIT)
    _ = d.read_field(data, tags, 43, ML_REAL)
    _ = d.read_field(data, tags, 3, ML_TEXT)
    _ = d.read_field(data, tags, 341, ML_REF)
    _ = d.read_field(data, tags, 44, ML_REAL)
    _ = d.read_field(data, tags, 300, ML_TEXT)
    _ = d.read_field(data, tags, 342, ML_REF)
    _ = d.read_field(data, tags, 174, ML_SHORT)
    _ = d.read_field(data, tags, 178, ML_SHORT)
    if format_ver >= 2:
        _ = d.read_field(data, tags, 175, ML_SHORT)
    _ = d.read_field(data, tags, 176, ML_SHORT)
    _ = d.read_field(data, tags, 93, ML_COLOR)
    _ = d.read_field(data, tags, 45, ML_REAL)
    _ = d.read_field(data, tags, 292, ML_BIT)
    if format_ver >= 2:
        _ = d.read_field(data, tags, 297, ML_BIT)
    _ = d.read_field(data, tags, 46, ML_REAL)
    _ = d.read_field(data, tags, 343, ML_REF)
    _ = d.read_field(data, tags, 94, ML_COLOR)
    _ = d.read_field(data, tags, 47, ML_REAL)
    _ = d.read_field(data, tags, 49, ML_REAL)
    _ = d.read_field(data, tags, 140, ML_REAL)
    _ = d.read_field(data, tags, 293, ML_BIT)
    _ = d.read_field(data, tags, 141, ML_REAL)
    _ = d.read_field(data, tags, 294, ML_BIT)
    _ = d.read_field(data, tags, 177, ML_SHORT)
    _ = d.read_field(data, tags, 142, ML_REAL)
    # DWG stores annotative (296) before changed (295).
    _ = d.read_field(data, tags, 296, ML_BIT)
    _ = d.read_field(data, tags, 295, ML_BIT)
    _ = d.read_field(data, tags, 143, ML_REAL)

    if version >= 2010:
        _ = d.read_field(data, tags, 271, ML_SHORT)
        _ = d.read_field(data, tags, 273, ML_SHORT)
        _ = d.read_field(data, tags, 272, ML_SHORT)
    else:
        tags.add_short(271, 0)
        tags.add_short(273, 9)
        tags.add_short(272, 9)

    if version >= 2013:
        _ = d.read_field(data, tags, 298, ML_BIT)
    else:
        tags.add_bit(298, 0)

    if d.body.failed or d.refs.failed:
        return None
    return tags^
