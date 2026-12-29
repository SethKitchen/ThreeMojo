# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""The objects of a DWG file, read from records built bit by bit."""

from extensions.drafting.dwg import DwgSection, DwgSections
from extensions.drafting.drawing import Drawing, parse_dxf, write_dxf
from extensions.drafting.dwg_objects import (
    BitCursor,
    dwg_classes,
    dwg_drawing,
    dwg_object_map,
    dwg_unit,
    open_object,
    take,
    take_bd,
    take_dd,
    take_double,
    take_handle,
    take_le,
    take_long,
    take_point,
    take_short,
    take_text,
    take_plain,
    ObjectRecord,
    _place_bits,
    entity_head,
    _unit_code,
    _area_string,
    _le32,
    _section_name,
    read_acds_blob,
    _acds_bytes,
    _skip_wireframe,
    _inline_modeler,
    _inline_modeler_tail,
    _keep_dwg_labels,
    _placed_dwg_mark,
    _DwgMark,
    _dimstyle_settings,
    _chain,
)
from extensions.drafting.ids import (
    ENDLESS_ENTITY,
    ARC_ENTITY,
    BlockId,
    CIRCLE_ENTITY,
    DWG_AC1012,
    DWG_AC1014,
    DWG_AC1015,
    DWG_AC1018,
    DWG_AC1024,
    DWG_AC1027,
    DWG_AC1021,
    DWG_AC1032,
    DwgVersion,
    CENTIMETER_UNIT,
    ELLIPSE_ENTITY,
    HATCH_ENTITY,
    INCH_UNIT,
    DEFAULT_WEIGHT,
    INSERT_ENTITY,
    LAYER_WEIGHT,
    LINE_ENTITY,
    LayerId,
    lineweight_from_index,
    valid_lineweight,
    METER_UNIT,
    MILLIMETER_UNIT,
    POINT_ENTITY,
    POLYLINE_ENTITY,
    SPLINE_ENTITY,
    TEXT_ENTITY,
    UNITLESS,
)
from std.math import pi
from std.memory import bitcast
from std.testing import (
    TestSuite,
    assert_almost_equal,
    assert_equal,
    assert_false,
    assert_raises,
    assert_true,
)
from units.si import RADIAN


struct Bits(Copyable, Movable):
    """A list of bits that a test writes one field at a time."""

    var bits: List[Int]

    def __init__(out self):
        self.bits = List[Int]()

    def put(mut self, value: Int, count: Int):
        """Append an integer, high bit first."""
        for index in range(count):
            self.bits.append((value >> (count - 1 - index)) & 1)

    def le(mut self, value: Int, bytes: Int):
        """Append an integer as bytes, low byte first."""
        for index in range(bytes):
            self.put((value >> (8 * index)) & 0xFF, 8)

    def short(mut self, value: Int):
        """Append a bit short."""
        if value == 0:
            self.put(2, 2)
        elif value == 256:
            self.put(3, 2)
        elif value < 256:
            self.put(1, 2)
            self.put(value, 8)
        else:
            self.put(0, 2)
            self.le(value, 2)

    def long(mut self, value: Int):
        """Append a bit long."""
        if value == 0:
            self.put(2, 2)
        elif value < 256:
            self.put(1, 2)
            self.put(value, 8)
        else:
            self.put(0, 2)
            self.le(value, 4)

    def double(mut self, value: Float64):
        """Append the eight bytes of a double."""
        var raw = Int(bitcast[DType.uint64](value) & 0xFFFFFFFF)
        var high = Int(bitcast[DType.uint64](value) >> 32)
        self.le(raw, 4)
        self.le(high, 4)

    def bd(mut self, value: Float64):
        """Append a bit double."""
        if value == 0.0:
            self.put(2, 2)
        elif value == 1.0:
            self.put(1, 2)
        else:
            self.put(0, 2)
            self.double(value)

    def point(mut self, x: Float64, y: Float64, z: Float64):
        """Append three bit doubles."""
        self.bd(x)
        self.bd(y)
        self.bd(z)

    def handle(mut self, code: Int, value: Int):
        """Append a handle reference of one byte, or of none for zero."""
        self.put(code, 4)
        if value == 0:
            self.put(0, 4)
        else:
            self.put(1, 4)
            self.put(value, 8)

    def text(mut self, text: String):
        """Append a text of a string stream."""
        var bytes = text.as_bytes()
        self.short(len(bytes))
        for byte in bytes:
            self.le(Int(byte), 2)

    def plain(mut self, text: String):
        """Append an 8-bit text."""
        var bytes = text.as_bytes()
        self.short(len(bytes))
        for byte in bytes:
            self.put(Int(byte), 8)

    def extend(mut self, other: Bits):
        """Append the bits of another list."""
        for index in range(len(other.bits)):
            self.bits.append(other.bits[index])

    def bytes(self) -> List[UInt8]:
        """Return the bits as bytes, with zero bits after the last."""
        var out = List[UInt8]()
        var at = 0
        while at < len(self.bits):
            var byte = 0
            for k in range(8):
                var bit = self.bits[at + k] if at + k < len(self.bits) else 0
                byte = (byte << 1) | bit
            out.append(UInt8(byte))
            at += 8
        return out^


def _start(type: Int, handle: Int) -> Bits:
    """Return the type and the handle that start a record."""
    var out = Bits()
    if type < 256:
        out.put(0, 2)
        out.put(type, 8)
    else:
        out.put(2, 2)
        out.le(type, 2)
    out.handle(0, handle)
    return out^


def _record(body: Bits, strings: Bits, refs: Bits) -> List[UInt8]:
    """Return a record: its length, its handle bit count and its bits."""
    var data = body.copy()
    if len(strings.bits) > 0:
        data.extend(strings)
        data.le(len(strings.bits), 2)
        data.put(1, 1)
    else:
        data.put(0, 1)
    var data_bits = len(data.bits)
    data.extend(refs)
    var payload = data.bytes()
    var handle_bits = len(payload) * 8 - data_bits
    var out = List[UInt8]()
    out.append(UInt8(len(payload) & 0xFF))
    out.append(UInt8(len(payload) >> 8))
    # A count of 128 or more takes a second byte.
    if handle_bits >= 128:
        out.append(UInt8(0x80 | (handle_bits & 0x7F)))
        out.append(UInt8(handle_bits >> 7))
    else:
        out.append(UInt8(handle_bits))
    out.extend(payload.copy())
    return out^


def _table_head(mut body: Bits, mut refs: Bits):
    """Append the common part of a layer or a block header."""
    body.short(0)
    body.long(0)
    body.put(1, 1)
    body.put(0, 1)
    body.short(0)
    refs.handle(4, 1)
    refs.handle(5, 0)


def _layer(
    handle: Int, name: String, color: Int, state: Int = 0
) -> List[UInt8]:
    var body = _start(0x33, handle)
    var refs = Bits()
    var strings = Bits()
    _table_head(body, refs)
    body.short(state)
    body.short(color)
    strings.text(name)
    return _record(body, strings, refs)


def _block(handle: Int, name: String, flags: Int = 0) -> List[UInt8]:
    """Return a block record. Flags 1 and 2 mark an external reference."""
    var body = _start(0x31, handle)
    var refs = Bits()
    var strings = Bits()
    _table_head(body, refs)
    body.put(flags, 4)
    body.put(0, 1)
    if flags & 3 == 0:
        body.long(9)
    body.point(1.0, 2.0, 0.0)
    strings.text(name)
    return _record(body, strings, refs)


def _solid(handle: Int, type: Int, thick: Bool) -> List[UInt8]:
    """Return a solid or a trace of four corners."""
    var body = _start(type, handle)
    var refs = Bits()
    _entity_head(body, refs, 2, 0, 0x10)
    body.put(0 if thick else 1, 1)
    if thick:
        body.bd(0.5)
    body.bd(3.0)
    for index in range(4):
        body.double(Float64(2 * (index % 2)))
        body.double(Float64(index // 2))
    body.put(1, 1)
    return _record(body, Bits(), refs)


def _face(handle: Int, level: Bool, hidden: Int = 0) -> List[UInt8]:
    """Return a face of three corners."""
    var body = _start(0x1C, handle)
    var refs = Bits()
    _entity_head(body, refs, 2, 0, 0x10)
    body.put(1 if level else 0, 1)
    body.put(1 if level else 0, 1)
    body.double(1.0)
    body.double(1.0)
    if not level:
        body.double(4.0)
    # Each later corner: x and y as whole doubles, z as before.
    for index in range(3):
        body.put(3, 2)
        body.double(5.0 if index == 0 else 6.0)
        body.put(3, 2)
        body.double(1.0 if index == 0 else 8.0)
        body.put(0, 2)
    if not level:
        body.short(hidden)
    return _record(body, Bits(), refs)


def _leader(handle: Int, count: Int) -> List[UInt8]:
    """Return a leader that claims some points and holds three."""
    var body = _start(0x2D, handle)
    var refs = Bits()
    _entity_head(body, refs, 2, 0, 0x10)
    body.put(0, 1)
    body.short(0)
    body.short(0)
    body.long(count)
    body.point(0.0, 0.0, 0.0)
    body.point(3.0, 4.0, 1.0)
    body.point(5.0, 4.0, 1.0)
    return _record(body, Bits(), refs)


def _arrow_leader(handle: Int, arrow: Int) -> List[UInt8]:
    """Return a leader of a later version, with its arrow flag."""
    var body = _start(0x2D, handle)
    var refs = Bits()
    _entity_head(body, refs, 2, 0, 0x10)
    body.put(0, 1)
    body.short(0)
    body.short(0)
    body.long(3)
    body.point(0.0, 0.0, 0.0)
    body.point(4.0, 0.0, 0.0)
    body.point(6.0, 0.0, 0.0)
    body.point(0.0, 0.0, 0.0)
    body.point(0.0, 0.0, 1.0)
    body.point(1.0, 0.0, 0.0)
    body.point(0.0, 0.0, 0.0)
    body.point(0.0, 0.0, 0.0)
    body.put(0, 1)
    body.put(arrow, 1)
    return _record(body, Bits(), refs)


def _fit_spline(
    handle: Int, degree: Int, method: Int, spacing: Int, count: Int
) -> List[UInt8]:
    """Return a spline of two fit points and two tangents."""
    var body = _start(0x24, handle)
    var refs = Bits()
    _entity_head(body, refs, 2, 0, 0x10)
    body.long(2)
    body.long(method)
    body.long(spacing)
    body.long(degree)
    body.bd(0.01)
    body.point(3.0, 0.0, 0.0)
    body.point(0.0, 3.0, 0.0)
    body.long(count)
    body.point(0.0, 0.0, 1.0)
    body.point(4.0, 4.0, 1.0)
    if count == 3:
        body.point(0.0, 4.0, 1.0)
    return _record(body, Bits(), refs)


def _block_start(handle: Int, owner: Int, name: String) -> List[UInt8]:
    """Return the `BLOCK` entity that a block record owns."""
    var body = _start(0x04, handle)
    var refs = Bits()
    var strings = Bits()
    _entity_head(body, refs, 0, owner, 0x10)
    if name != "":
        strings.text(name)
    return _record(body, strings, refs)


def _dimension(handle: Int, type: Int, block: Int) -> List[UInt8]:
    """Return a dimension that names a style and a block."""
    var body = _start(type, handle)
    var refs = Bits()
    var strings = Bits()
    _entity_head(body, refs, 2, 0, 0x10)
    body.put(0, 8)
    body.point(0.0, 0.0, 1.0)
    body.double(1.5)
    body.double(2.5)
    body.bd(0.0)
    body.put(0, 8)
    strings.text("<>")
    body.bd(0.0)
    body.bd(0.0)
    body.bd(1.0)
    body.bd(1.0)
    body.bd(1.0)
    body.bd(0.0)
    body.short(5)
    body.short(1)
    body.bd(1.0)
    body.bd(10.0)
    body.put(0, 1)
    body.put(0, 2)
    body.double(0.0)
    body.double(0.0)
    if type == 0x15:
        body.point(1.0, 2.0, 0.0)
        body.point(3.0, 4.0, 0.0)
        body.point(2.0, 5.0, 0.0)
        body.bd(0.0)
        body.bd(0.0)
    else:
        body.point(6.0, 7.0, 0.0)
        body.point(8.0, 9.0, 0.0)
        body.bd(1.0)
    refs.handle(5, 0x12)
    refs.handle(5, block)
    return _record(body, strings, refs)


def _entity_head(
    mut body: Bits,
    mut refs: Bits,
    mode: Int,
    owner: Int,
    layer: Int,
    weight: Int = 29,
):
    """Append the common part of an entity."""
    body.short(0)
    body.put(0, 1)
    body.put(mode, 2)
    body.long(0)
    body.put(1, 1)
    body.put(0, 1)
    body.short(0)
    body.bd(1.0)
    body.put(0, 2)
    body.put(0, 2)
    body.put(0, 2)
    body.put(0, 8)
    body.put(0, 3)
    body.short(0)
    body.put(weight, 8)
    if mode == 0:
        refs.handle(4, owner)
    refs.handle(5, layer)


def _line(handle: Int, mode: Int, owner: Int, layer: Int) -> List[UInt8]:
    var body = _start(0x13, handle)
    var refs = Bits()
    _entity_head(body, refs, mode, owner, layer)
    body.put(1, 1)
    body.double(1.5)
    body.put(3, 2)
    body.double(4.5)
    body.double(2.5)
    body.put(0, 2)
    body.put(1, 1)
    body.put(1, 1)
    return _record(body, Bits(), refs)


def _circle(handle: Int, type: Int, owner: Int, layer: Int) -> List[UInt8]:
    """Return a circle, or an arc from zero to a quarter turn."""
    var body = _start(type, handle)
    var refs = Bits()
    _entity_head(body, refs, 0 if owner > 0 else 2, owner, layer)
    body.point(3.0, 4.0, 0.0)
    body.bd(2.5)
    body.put(1, 1)
    body.put(1, 1)
    if type == 0x11:
        body.bd(0.0)
        body.bd(0.5 * pi)
    return _record(body, Bits(), refs)


def _point(handle: Int, layer: Int) -> List[UInt8]:
    var body = _start(0x1B, handle)
    var refs = Bits()
    _entity_head(body, refs, 2, 0, layer)
    body.point(7.0, 8.0, 9.0)
    body.put(1, 1)
    body.put(1, 1)
    body.bd(0.0)
    return _record(body, Bits(), refs)


def _ray(handle: Int, type: Int, mode: Int) -> List[UInt8]:
    """Return a ray or an endless line."""
    var body = _start(type, handle)
    var refs = Bits()
    _entity_head(body, refs, mode, 0, 0x10)
    body.point(7.0, 8.0, 0.0)
    body.point(0.0, 1.0, 0.0)
    return _record(body, Bits(), refs)


def _ellipse(handle: Int, layer: Int, ratio: Float64) -> List[UInt8]:
    var body = _start(0x23, handle)
    var refs = Bits()
    _entity_head(body, refs, 2, 0, layer)
    body.point(0.0, 0.0, 0.0)
    body.point(4.0, 0.0, 0.0)
    body.point(0.0, 0.0, 1.0)
    body.bd(ratio)
    body.bd(0.0)
    body.bd(pi)
    return _record(body, Bits(), refs)


def _spline(
    handle: Int, scenario: Int, method: Int, parameter: Int, claimed: Int
) -> List[UInt8]:
    """Return a rational spline of degree two that claims some knots."""
    var body = _start(0x24, handle)
    var refs = Bits()
    _entity_head(body, refs, 2, 0, 0x10)
    body.long(scenario)
    body.long(method)
    body.long(parameter)
    body.long(2)
    body.put(1, 1)
    body.put(1, 1)
    body.put(0, 1)
    body.bd(0.000000001)
    body.bd(0.0000000001)
    body.long(claimed)
    body.long(3)
    body.put(1, 1)
    for index in range(6):
        body.bd(0.0 if index < 3 else 1.0)
    body.point(0.0, 0.0, 0.0)
    body.bd(1.0)
    body.point(1.0, 2.0, 0.0)
    body.bd(0.5)
    body.point(2.0, 0.0, 0.0)
    body.bd(1.0)
    return _record(body, Bits(), refs)


def _helix(handle: Int) -> List[UInt8]:
    """Return a helix whose spline data is a rational spline of degree two."""
    var body = _start(500, handle)
    var refs = Bits()
    _entity_head(body, refs, 2, 0, 0x10)
    body.long(1)
    body.long(0)
    body.long(15)
    body.long(2)
    body.put(1, 1)
    body.put(1, 1)
    body.put(0, 1)
    body.bd(0.0)
    body.bd(0.0)
    body.long(6)
    body.long(3)
    body.put(1, 1)
    for index in range(6):
        body.bd(0.0 if index < 3 else 1.0)
    body.point(0.0, 0.0, 0.0)
    body.bd(1.0)
    body.point(1.0, 2.0, 0.0)
    body.bd(0.5)
    body.point(2.0, 0.0, 0.0)
    body.bd(1.0)
    # The axis and the turns follow the spline. The reader keeps the spline.
    body.long(33)
    body.long(427)
    body.point(0.0, 0.0, 0.0)
    body.point(1.0, 0.0, 0.0)
    body.point(0.0, 0.0, 1.0)
    body.bd(1.0)
    body.bd(3.0)
    body.bd(0.6666666666666666)
    body.put(1, 1)
    body.put(1, 8)
    return _record(body, Bits(), refs)


def _polyline(handle: Int, layer: Int, count: Int) -> List[UInt8]:
    var body = _start(0x4D, handle)
    var refs = Bits()
    _entity_head(body, refs, 2, 0, layer)
    # Closed, with an elevation and one bulge. A polyline that has
    # vertices also has the two widths of its first vertex.
    var wide = 32 if count > 0 else 0
    body.short(512 | 256 | 16 | 8 | wide)
    body.bd(6.0)
    body.long(count)
    body.long(1)
    if count > 0:
        body.long(1)
    body.double(1.0)
    body.double(2.0)
    body.put(3, 2)
    body.double(5.0)
    body.put(0, 2)
    body.bd(1.0)
    if count > 0:
        body.bd(0.25)
        body.bd(0.25)
    return _record(body, Bits(), refs)


def _text(handle: Int, layer: Int, height: Float64) -> List[UInt8]:
    var body = _start(0x01, handle)
    var refs = Bits()
    var strings = Bits()
    _entity_head(body, refs, 2, 0, layer)
    # No elevation, no alignment point, no oblique angle, no width.
    body.put(1 | 2 | 4 | 16, 8)
    body.double(10.0)
    body.double(20.0)
    body.put(1, 1)
    body.put(1, 1)
    body.double(0.5 * pi)
    body.double(height)
    # The generation and the two alignments.
    body.short(0)
    body.short(1)
    body.short(0)
    strings.text("Room")
    return _record(body, strings, refs)


def _hatch(handle: Int, kind: Int) -> List[UInt8]:
    """Return a hatch of two loops.

    A kind of one has no string stream. A kind of two has an edge of a
    type that is not known. A kind of three claims more loops than its
    record holds.
    """
    var body = _start(0x4E, handle)
    var refs = Bits()
    var strings = Bits()
    _entity_head(body, refs, 2, 0, 0x10)
    # The gradient: one color that has a name and a book.
    body.long(1)
    body.long(0)
    body.bd(0.0)
    body.bd(0.0)
    body.long(0)
    body.bd(0.0)
    body.long(1)
    body.bd(0.5)
    body.short(5)
    body.long(0)
    body.put(3, 8)
    body.bd(2.0)
    body.point(0.0, 0.0, 1.0)
    body.put(1, 1)
    body.put(0, 1)
    body.long(100000 if kind == 3 else 3)
    # A loop of three vertices with bulges.
    body.long(2)
    body.put(1, 1)
    body.put(1, 1)
    body.long(3)
    for index in range(3):
        body.double(Float64(4 * (index % 2)))
        body.double(Float64(3 * (index // 2)))
        body.bd(0.5 if index == 0 else 0.0)
    body.long(0)
    # A loop of one vertex and no bulges, which is not kept.
    body.long(2)
    body.put(0, 1)
    body.put(1, 1)
    body.long(1)
    body.double(9.0)
    body.double(9.0)
    body.long(0)
    # A loop of edges: a line, an arc, two arcs of an ellipse and two
    # splines.
    body.long(1)
    body.long(6)
    body.put(9 if kind == 2 else 1, 8)
    body.double(0.0)
    body.double(0.0)
    body.double(2.0)
    body.double(0.0)
    body.put(2, 8)
    body.double(2.0)
    body.double(1.0)
    body.bd(1.0)
    body.bd(1.5 * pi)
    body.bd(0.5 * pi)
    body.put(1, 1)
    for ratio in range(2):
        body.put(3, 8)
        body.double(1.0)
        body.double(2.0)
        body.double(1.0)
        body.double(0.0)
        body.bd(0.5 * Float64(ratio))
        body.bd(0.0)
        body.bd(pi)
        body.put(1, 1)
    # A rational spline of control points.
    body.put(4, 8)
    body.long(2)
    body.put(1, 1)
    body.put(0, 1)
    body.long(6)
    body.long(3)
    for index in range(6):
        body.bd(0.0 if index < 3 else 1.0)
    body.double(0.0)
    body.double(2.0)
    body.bd(1.0)
    body.double(-1.0)
    body.double(1.0)
    body.bd(2.0)
    body.double(0.0)
    body.double(0.0)
    body.bd(1.0)
    body.long(0)
    # A spline of two fit points and two tangents.
    body.put(4, 8)
    body.long(3)
    body.put(0, 1)
    body.put(0, 1)
    body.long(0)
    body.long(0)
    body.long(2)
    for index in range(4):
        body.double(Float64(index))
        body.double(0.0)
    body.long(0)
    if kind != 1:
        strings.text("Red")
        strings.text("Book")
        strings.text("LINEAR")
        strings.text("ANSI31")
    return _record(body, strings, refs)


def _lined_hatch(handle: Int, dashes: Int) -> List[UInt8]:
    """Return a square hatch with one family of dashed lines."""
    var body = _start(0x4E, handle)
    var refs = Bits()
    var strings = Bits()
    _entity_head(body, refs, 2, 0, 0x10)
    body.long(0)
    body.long(0)
    body.bd(0.0)
    body.bd(0.0)
    body.long(0)
    body.bd(0.0)
    body.long(0)
    body.bd(0.0)
    body.point(0.0, 0.0, 1.0)
    body.put(0, 1)
    body.put(0, 1)
    body.long(1)
    body.long(2)
    body.put(0, 1)
    body.put(1, 1)
    body.long(4)
    for index in range(4):
        body.double(4.0 if index == 1 or index == 2 else 0.0)
        body.double(4.0 if index > 1 else 0.0)
    body.long(0)
    body.short(1)
    body.short(1)
    body.bd(0.0)
    body.bd(1.0)
    body.put(0, 1)
    body.short(1)
    body.bd(0.5 * pi)
    body.bd(1.0)
    body.bd(2.0)
    body.bd(0.25)
    body.bd(0.0)
    body.short(dashes)
    body.bd(0.5)
    body.bd(-0.5)
    body.long(1)
    body.double(1.5)
    body.double(2.5)
    strings.text("")
    strings.text("LINES")
    return _record(body, strings, refs)


def test_hatch_lines() raises:
    var records: List[List[UInt8]] = [
        _layer(0x10, "0", 7),
        _lined_hatch(0x30, 2),
        # More dashes than the record holds: the loops stay.
        _lined_hatch(0x31, 9000),
    ]
    var handles: List[Int] = [0x10, 0x30, 0x31]
    var drawing = dwg_drawing(_file(DWG_AC1032, records, handles))
    assert_equal(len(drawing.entities), 2)
    ref lines = drawing.entities[0].pattern
    assert_equal(drawing.entities[0].hatch_style, 1)
    assert_equal(len(lines), 1)
    assert_almost_equal(lines[0].angle.to(RADIAN), 0.5 * pi)
    assert_almost_equal(lines[0].base.y, 2.0)
    assert_almost_equal(lines[0].step.x, 0.25)
    assert_almost_equal(lines[0].dashes[1], -0.5)
    assert_equal(len(drawing.entities[0].seeds), 1)
    assert_almost_equal(drawing.entities[0].seeds[0].x, 1.5)
    assert_almost_equal(drawing.entities[0].seeds[0].y, 2.5)
    assert_equal(len(drawing.entities[1].pattern), 0)


def _paragraph(handle: Int, height: Float64, worded: Bool) -> List[UInt8]:
    """Return a paragraph whose lines go up the page."""
    var body = _start(0x2C, handle)
    var refs = Bits()
    var strings = Bits()
    _entity_head(body, refs, 2, 0, 0x10)
    body.point(3.0, 4.0, 0.0)
    body.point(0.0, 0.0, 1.0)
    body.point(0.0, 1.0, 0.0)
    body.bd(40.0)
    body.bd(0.0)
    body.bd(height)
    body.short(5)
    if worded:
        strings.text("{\\fArial;Up}\\PDown")
    return _record(body, strings, refs)


def _insert(handle: Int, layer: Int, block: Int, kind: Int) -> List[UInt8]:
    var body = _start(0x07, handle)
    var refs = Bits()
    _entity_head(body, refs, 2, 0, layer)
    body.point(5.0, 6.0, 0.0)
    body.put(kind, 2)
    if kind == 0:
        body.double(2.0)
        body.put(3, 2)
        body.double(3.0)
        body.put(0, 2)
    body.bd(0.0)
    body.point(0.0, 0.0, 1.0)
    body.put(0, 1)
    refs.handle(5, block)
    return _record(body, Bits(), refs)


def _insert_with(
    handle: Int, layer: Int, block: Int, owned: List[Int]
) -> List[UInt8]:
    """Return an insert that owns attributes."""
    var body = _start(0x07, handle)
    var refs = Bits()
    _entity_head(body, refs, 2, 0, layer)
    body.point(5.0, 6.0, 0.0)
    body.put(3, 2)
    body.bd(0.0)
    body.point(0.0, 0.0, 1.0)
    body.put(1, 1)
    body.long(len(owned))
    refs.handle(5, block)
    for index in range(len(owned)):
        refs.handle(4, owned[index])
    refs.handle(4, 0x7F)
    return _record(body, Bits(), refs)


def _attribute(
    handle: Int, type: Int, owner: Int, layer: Int, tag: String, kind: Int
) -> List[UInt8]:
    """Return an attribute, or an attribute definition that is constant."""
    var body = _start(type, handle)
    var refs = Bits()
    var strings = Bits()
    _entity_head(body, refs, 0, owner, layer)
    body.put(0xFF, 8)
    body.double(1.0)
    body.double(2.0)
    body.put(1, 1)
    body.put(1, 1)
    body.double(0.5)
    body.put(0, 8)
    body.put(kind, 8)
    body.short(0)
    body.put(2 if type == 0x03 else 0, 8)
    body.put(0, 1)
    strings.text("36")
    strings.text(tag)
    if type == 0x03:
        strings.text("Width?")
    return _record(body, strings, refs)


def _vertex(
    handle: Int, type: Int, owner: Int, layer: Int, x: Float64
) -> List[UInt8]:
    var body = _start(type, handle)
    var refs = Bits()
    _entity_head(body, refs, 0, owner, layer)
    body.put(0, 8)
    body.point(x, 2.0, 0.0)
    if type == 0x0A:
        # A width below zero is the only width. Then the bulge.
        body.bd(-1.0 if x > 3.0 else 0.0)
        if x <= 3.0:
            body.bd(0.0)
        body.bd(0.5)
    return _record(body, Bits(), refs)


def _old_polyline(
    handle: Int, type: Int, layer: Int, owned: List[Int]
) -> List[UInt8]:
    var body = _start(type, handle)
    var refs = Bits()
    _entity_head(body, refs, 2, 0, layer)
    if type == 0x0F:
        body.short(1)
        body.short(0)
        body.bd(0.0)
        body.bd(0.0)
        body.put(0, 1)
        body.bd(0.0)
        body.bd(0.0)
        body.put(0, 1)
        body.point(0.0, 0.0, 1.0)
    else:
        body.put(0, 8)
        body.put(0, 8)
    body.long(len(owned))
    for index in range(len(owned)):
        refs.handle(4, owned[index])
    refs.handle(4, 0x7F)
    return _record(body, Bits(), refs)


def _file(
    version: DwgVersion, records: List[List[UInt8]], handles: List[Int]
) -> DwgSections:
    """Return the sections of a file that holds some records."""
    var objects = List[UInt8]()
    var map = List[UInt8]()
    map.append(0)
    map.append(0)
    var last_handle = 0
    var last_offset = 0
    for index in range(len(records)):
        map.append(UInt8(handles[index] - last_handle))
        var step = len(objects) - last_offset
        # A signed number: seven bits and a flag, then six bits.
        if step >= 64:
            map.append(UInt8(0x80 | (step & 0x7F)))
            map.append(UInt8(step >> 7))
        else:
            map.append(UInt8(step))
        last_handle = handles[index]
        last_offset = len(objects)
        objects.extend(records[index].copy())
    map[1] = UInt8(len(map))
    map.append(0)
    map.append(0)
    var file = DwgSections(version, 0)
    file.sections.append(DwgSection("AcDb:AcDbObjects", objects^))
    file.sections.append(DwgSection("AcDb:Handles", map^))
    return file^


def test_cursor() raises:
    var bits = Bits()
    bits.put(5, 3)
    bits.short(0)
    bits.short(256)
    bits.short(7)
    bits.short(1000)
    bits.long(0)
    bits.long(9)
    bits.long(70000)
    bits.bd(0.0)
    bits.bd(1.0)
    bits.bd(2.25)
    bits.point(1.0, 0.0, -3.5)
    var data = bits.bytes()
    var c = BitCursor(0, 0, len(bits.bits), False)
    assert_equal(take(data, c, 3), 5)
    assert_equal(take_short(data, c), 0)
    assert_equal(take_short(data, c), 256)
    assert_equal(take_short(data, c), 7)
    assert_equal(take_short(data, c), 1000)
    assert_equal(take_long(data, c), 0)
    assert_equal(take_long(data, c), 9)
    assert_equal(take_long(data, c), 70000)
    assert_almost_equal(take_bd(data, c), 0.0)
    assert_almost_equal(take_bd(data, c), 1.0)
    assert_almost_equal(take_bd(data, c), 2.25)
    var p = take_point(data, c)
    assert_almost_equal(p.x, 1.0)
    assert_almost_equal(p.z, -3.5)
    assert_false(c.failed)
    assert_equal(take(data, c, 1), 0)
    assert_true(c.failed)
    assert_equal(take_le(data, c, 2), 0)
    # The code 3 has no meaning in a bit long or a bit double.
    var bad = Bits()
    bad.put(3, 2)
    bad.put(3, 2)
    var bad_data = bad.bytes()
    var b = BitCursor(0, 0, 4, False)
    assert_equal(take_long(bad_data, b), 0)
    assert_true(b.failed)
    b = BitCursor(0, 2, 4, False)
    assert_almost_equal(take_bd(bad_data, b), 0.0)
    assert_true(b.failed)
    # A double that is not finite.
    var wild = Bits()
    wild.le(0, 4)
    wild.le(0x7FF00000, 4)
    wild.put(3, 2)
    wild.le(0, 4)
    wild.le(0x7FF00000, 4)
    var wild_data = wild.bytes()
    var w = BitCursor(0, 0, 64, False)
    assert_almost_equal(take_double(wild_data, w), 0.0)
    assert_true(w.failed)
    w = BitCursor(0, 64, 130, False)
    assert_almost_equal(take_dd(wild_data, w, 1.0), 0.0)
    assert_true(w.failed)


def test_default_double() raises:
    var base = 1234.5
    # One step of the low four bytes, and one that also changes byte 4.
    var near = 1234.5 + 1.0 / 1048576.0
    var far = 1234.75 + 1.0 / 1048576.0
    var near_raw = bitcast[DType.uint64](near)
    var far_raw = bitcast[DType.uint64](far)
    var bits = Bits()
    bits.put(0, 2)
    bits.put(3, 2)
    bits.double(-8.0)
    bits.put(1, 2)
    bits.le(Int(near_raw & 0xFFFFFFFF), 4)
    bits.put(2, 2)
    bits.le(Int((far_raw >> 32) & 0xFFFF), 2)
    bits.le(Int(far_raw & 0xFFFFFFFF), 4)
    # Low bytes that make a number that is not finite.
    bits.put(1, 2)
    bits.le(0, 4)
    var data = bits.bytes()
    var c = BitCursor(0, 0, len(bits.bits), False)
    assert_almost_equal(take_dd(data, c, base), 1234.5)
    assert_almost_equal(take_dd(data, c, base), -8.0)
    assert_equal(take_dd(data, c, base), near)
    assert_equal(take_dd(data, c, base), far)
    assert_false(c.failed)
    var infinite = bitcast[DType.float64](UInt64(0x7FF0000012345678))
    assert_almost_equal(take_dd(data, c, infinite), 0.0)
    assert_true(c.failed)


def test_handles() raises:
    var bits = Bits()
    bits.handle(2, 0x21)
    bits.handle(5, 0)
    bits.handle(6, 0)
    bits.handle(8, 0)
    bits.handle(10, 3)
    bits.handle(12, 3)
    bits.put(4, 4)
    bits.put(2, 4)
    bits.put(0x0102, 16)
    var data = bits.bytes()
    var c = BitCursor(0, 0, len(bits.bits), False)
    assert_equal(take_handle(data, c, 0x10), 0x21)
    assert_equal(take_handle(data, c, 0x10), 0)
    assert_equal(take_handle(data, c, 0x10), 0x11)
    assert_equal(take_handle(data, c, 0x10), 0x0F)
    assert_equal(take_handle(data, c, 0x10), 0x13)
    assert_equal(take_handle(data, c, 0x10), 0x0D)
    assert_equal(take_handle(data, c, 0x10), 0x0102)
    assert_false(c.failed)
    # A code with no meaning, a base that cannot go down, a long handle.
    var refusals: List[List[Int]] = [[7, 0], [8, 0], [12, 5], [2, 8]]
    for index in range(len(refusals)):
        var bad = Bits()
        bad.put(refusals[index][0], 4)
        if refusals[index][1] == 8:
            bad.put(8, 4)
        else:
            bad.handle(refusals[index][0], refusals[index][1])
        var bad_data = bad.bytes()
        var b = BitCursor(0, 4 if refusals[index][1] != 8 else 0, 64, False)
        if refusals[index][1] == 8:
            b = BitCursor(0, 0, 64, False)
        assert_equal(take_handle(bad_data, b, 0), 0)
        assert_true(b.failed)


def test_object_map() raises:
    # Two entries: handle 5 at offset 10, and handle 7 at offset 300.
    var map: List[UInt8] = [0, 7, 5, 10, 2, 0xA2, 0x02, 0, 0, 0, 2, 0, 0]
    var places = dwg_object_map(map, 400)
    assert_equal(len(places), 2)
    assert_equal(places[0].handle, 5)
    assert_equal(places[0].offset, 10)
    assert_equal(places[1].handle, 7)
    assert_equal(places[1].offset, 300)
    with assert_raises(contains="outside the objects section"):
        _ = dwg_object_map(map, 300)
    # An offset that goes down below zero.
    var back: List[UInt8] = [0, 4, 5, 0x45, 0, 0]
    with assert_raises(contains="outside the objects section"):
        _ = dwg_object_map(back, 300)
    var short: List[UInt8] = [0, 1, 0, 0]
    with assert_raises(contains="a length that is not valid"):
        _ = dwg_object_map(short, 300)
    var open: List[UInt8] = [0, 4, 0x85, 0x80, 0, 0]
    with assert_raises(contains="A DWG number has no end"):
        _ = dwg_object_map(open, 300)
    var half: List[UInt8] = [0, 3, 5, 0, 0]
    with assert_raises(contains="A DWG number has no end"):
        _ = dwg_object_map(half, 300)
    assert_equal(len(dwg_object_map(List[UInt8](), 300)), 0)


def test_open_object() raises:
    var record = _layer(0x21, "Walls", 3)
    var opened = open_object(record, 0)
    assert_false(opened.body.failed)
    assert_equal(opened.type, 0x33)
    assert_equal(opened.handle, 0x21)
    var strings = opened.strings
    assert_equal(take_text(record, strings), "Walls")
    assert_equal(take_text(record, strings), "")
    assert_true(strings.failed)
    # A type above 255 takes two bytes.
    var wide = _record(_start(0x1F4, 9), Bits(), Bits())
    assert_equal(open_object(wide, 0).type, 0x1F4)
    assert_true(open_object(wide, 0).strings.failed)
    # Records that cannot be opened.
    assert_true(open_object(record, len(record)).body.failed)
    assert_true(open_object(record, -1).body.failed)
    var cut = record.copy()
    cut[0] = 200
    assert_true(open_object(cut, 0).body.failed)
    var none = _record(_start(0x33, 0), Bits(), Bits())
    assert_true(open_object(none, 0).body.failed)


def test_drawing() raises:
    var records: List[List[UInt8]] = [
        _layer(0x10, "0", 7),
        _layer(0x11, "Walls", 3),
        _block(0x20, "Door"),
        _line(0x30, 2, 0, 0x11),
        _circle(0x31, 0x12, 0x20, 0x10),
        _circle(0x32, 0x11, 0, 0x11),
        _point(0x33, 0x10),
        _ellipse(0x34, 0x10, 0.5),
        _polyline(0x35, 0x11, 2),
        _text(0x36, 0x11, 2.0),
        _insert(0x37, 0x10, 0x20, 0),
        _insert(0x38, 0x10, 0x20, 3),
        # The paper space.
        _line(0x40, 1, 0, 0x11),
        # Not kept: a layer that is not there, a block that is not there,
        # a radius of zero and a type that is not read.
        _line(0x41, 2, 0, 0x99),
        _line(0x42, 0, 0x99, 0x11),
        _insert(0x43, 0x10, 0x99, 3),
        _ellipse(0x44, 0x10, 0.0),
        _text(0x45, 0x11, 0.0),
        _polyline(0x46, 0x11, 0),
        _record(_start(0x2A, 0x47), Bits(), Bits()),
        _vertex(0x50, 0x0A, 0x52, 0x11, 1.0),
        _vertex(0x51, 0x0A, 0x52, 0x11, 4.0),
        _old_polyline(0x52, 0x0F, 0x11, [0x50, 0x51]),
        _vertex(0x53, 0x0B, 0x54, 0x11, 1.0),
        _old_polyline(0x54, 0x10, 0x11, [0x53]),
        _attribute(0x55, 0x02, 0x57, 0x10, "WIDTH", 1),
        _attribute(0x56, 0x02, 0x57, 0x10, "NOTE", 2),
        _insert_with(0x57, 0x10, 0x20, [0x55, 0x56]),
        _attribute(0x58, 0x03, 0x20, 0x10, "KIND", 1),
        # A definition that no block owns is read and not kept.
        _attribute(0x59, 0x03, 0, 0x10, "LOOSE", 1),
        _old_polyline(0x5A, 0x0F, 0x11, [0x30]),
        _old_polyline(0x5B, 0x0F, 0x11, [0x77]),
        _insert_with(0x5C, 0x10, 0x20, [0x30]),
        _attribute(0x5D, 0x03, 0x20, 0x10, "", 1),
        _spline(0x5E, 1, 0, 0, 6),
        # A fit-point form that still carries its control points.
        _spline(0x5F, 2, 0, 15, 6),
        # Not kept: two fit-point forms, more knots than the record
        # holds, and more knots than the values that follow.
        _spline(0x60, 2, 0, 0, 6),
        _spline(0x61, 1, 1, 0, 6),
        _spline(0x62, 1, 0, 0, 100000),
        _spline(0x63, 1, 0, 0, 40),
        _paragraph(0x64, 2.5, True),
        # Not kept: a height of zero, and no string stream.
        _paragraph(0x65, 0.0, True),
        _paragraph(0x66, 2.5, False),
        _hatch(0x67, 0),
        # Not kept: no string stream, an edge of a type that is not
        # known, and more loops than the record holds.
        _hatch(0x68, 1),
        _hatch(0x69, 2),
        _hatch(0x6A, 3),
        # Three blocks with one short name. The first has a `BLOCK`
        # entity that gives its whole name.
        _block(0x6B, "*D"),
        _block_start(0x6C, 0x6B, "*D7"),
        _block(0x6D, "*D"),
        _block(0x6E, "*D"),
        _dimension(0x6F, 0x15, 0x6B),
        # Not kept: a dimension whose block is not there.
        _dimension(0x70, 0x1A, 0x99),
        _block_start(0x71, 0x6D, ""),
        _solid(0x72, 0x1F, False),
        _solid(0x73, 0x20, True),
        _face(0x74, True),
        _face(0x75, False, 2),
        _leader(0x76, 3),
        # Not kept: a leader of one point, and one with more points
        # than its record holds.
        _leader(0x77, 1),
        _leader(0x78, 100000),
        _fit_spline(0x79, 3, 9, 2, 2),
        # Not kept: a spacing that is not known and more points than
        # the record holds.
        _fit_spline(0x7A, 2, 9, 0, 2),
        _fit_spline(0x7B, 3, 13, 0, 3),
        _fit_spline(0x7C, 3, 9, 3, 2),
        _fit_spline(0x7D, 3, 9, 0, 100000),
        _ray(0x7E, 0x28, 2),
        _ray(0x7F, 0x29, 1),
    ]
    # Each record gives its own handle to the map.
    var handles = List[Int]()
    for index in range(len(records)):
        handles.append(open_object(records[index], 0).handle)
    var drawing = dwg_drawing(_file(DWG_AC1032, records, handles))
    assert_equal(len(drawing.layers), 2)
    assert_equal(drawing.layers[1].name, "Walls")
    assert_equal(drawing.layers[1].color, 3)
    assert_equal(len(drawing.blocks), 4)
    assert_equal(drawing.blocks[1].name, "*D7")
    assert_equal(drawing.blocks[2].name, "*D")
    assert_equal(drawing.blocks[3].name, "*D~1")
    assert_equal(drawing.blocks[0].name, "Door")
    assert_almost_equal(drawing.blocks[0].base.y, 2.0)
    assert_equal(len(drawing.blocks[0].entities), 1)
    assert_true(drawing.blocks[0].entities[0].kind == CIRCLE_ENTITY)
    assert_almost_equal(drawing.blocks[0].entities[0].radius, 2.5)
    assert_equal(len(drawing.blocks[0].definitions), 1)
    assert_equal(drawing.blocks[0].definitions[0].tag, "KIND")
    assert_equal(drawing.blocks[0].definitions[0].value, "36")
    assert_equal(drawing.blocks[0].definitions[0].prompt, "Width?")
    assert_true(drawing.blocks[0].definitions[0].constant)
    assert_equal(len(drawing.entities), 25)
    assert_equal(drawing.skipped, 26)
    assert_equal(len(drawing.paper), 2)
    assert_true(drawing.paper[0].kind == LINE_ENTITY)
    assert_true(drawing.paper[1].kind == ENDLESS_ENTITY)
    assert_almost_equal(drawing.paper[1].points[1].y, 1.0)
    ref fitted = drawing.entities[21]
    assert_true(fitted.kind == SPLINE_ENTITY)
    assert_equal(fitted.degree, 3)
    assert_equal(len(fitted.points), 4)
    assert_almost_equal(fitted.knots[4], 1.0)
    assert_almost_equal(fitted.points[1].x, 1.0)
    assert_almost_equal(fitted.points[1].y, 0.0)
    assert_almost_equal(fitted.points[2].x, 4.0)
    assert_almost_equal(fitted.points[2].y, 3.0)
    assert_almost_equal(fitted.points[2].z, 1.0)
    assert_almost_equal(fitted.fit_tolerance, 0.01)
    assert_equal(drawing.entities[22].degree, 3)
    assert_true(drawing.entities[23].closed)
    ref solid = drawing.entities[16]
    assert_true(solid.kind == POLYLINE_ENTITY)
    assert_true(solid.closed)
    assert_true(solid.filled)
    assert_equal(solid.face, 1)
    assert_equal(drawing.entities[17].face, 2)
    assert_equal(len(solid.points), 4)
    assert_almost_equal(solid.points[2].x, 2.0)
    assert_almost_equal(solid.points[2].y, 1.0)
    assert_almost_equal(solid.points[3].x, 0.0)
    assert_almost_equal(solid.points[3].z, 3.0)
    assert_equal(len(drawing.entities[17].points), 4)
    ref face = drawing.entities[18]
    assert_true(face.closed)
    assert_true(face.filled)
    assert_equal(face.face, 3)
    assert_equal(len(face.points), 3)
    assert_almost_equal(face.points[1].x, 5.0)
    assert_almost_equal(face.points[2].y, 8.0)
    assert_almost_equal(face.points[2].z, 0.0)
    assert_almost_equal(drawing.entities[19].points[2].z, 4.0)
    assert_equal(drawing.entities[19].hidden, 2)
    ref leader = drawing.entities[20]
    assert_false(leader.closed)
    assert_equal(len(leader.points), 3)
    assert_almost_equal(leader.points[1].y, 4.0)
    ref measured = drawing.entities[15]
    assert_true(measured.kind == INSERT_ENTITY)
    assert_true(measured.block == BlockId(1))
    assert_almost_equal(measured.points[0].x, 0.0)
    assert_almost_equal(measured.scale.y, 1.0)
    assert_equal(measured.text, "<>")
    assert_equal(measured.dim_type, 0)
    assert_almost_equal(measured.measure, 10.0)
    assert_almost_equal(measured.measure_points[0].x, 1.5)
    assert_almost_equal(measured.measure_points[1].x, 1.0)
    ref hatch = drawing.entities[14]
    assert_true(hatch.kind == HATCH_ENTITY)
    assert_true(hatch.closed)
    assert_equal(hatch.text, "ANSI31")
    assert_true(hatch.gradient)
    assert_equal(hatch.gradient_name, "LINEAR")
    assert_equal(len(hatch.gradient_rgb), 1)
    assert_equal(hatch.gradient_aci[0], 5)
    assert_equal(len(hatch.loops), 2)
    assert_equal(hatch.loops[0], 3)
    assert_equal(hatch.loops[1], 28)
    assert_almost_equal(hatch.points[2].y, 3.0)
    assert_almost_equal(hatch.points[2].z, 2.0)
    assert_almost_equal(hatch.bulges[0], 0.5)
    # The arc starts below its center and is half a circle.
    assert_almost_equal(hatch.points[4].x, 2.0)
    assert_almost_equal(hatch.points[4].y, 0.0)
    assert_almost_equal(hatch.bulges[4], 1.0)
    assert_almost_equal(hatch.points[13].x, 1.0)
    assert_almost_equal(hatch.points[13].y, 2.5)
    assert_almost_equal(hatch.points[21].y, 2.0)
    assert_almost_equal(hatch.points[30].x, 1.0)
    ref paragraph = drawing.entities[13]
    assert_true(paragraph.kind == TEXT_ENTITY)
    assert_equal(paragraph.text, "Up\nDown")
    assert_almost_equal(paragraph.points[0].x, 3.0)
    assert_almost_equal(paragraph.radius, 2.5)
    assert_almost_equal(paragraph.start.to(RADIAN), 0.5 * pi)
    ref curve = drawing.entities[11]
    assert_true(curve.kind == SPLINE_ENTITY)
    assert_true(curve.closed)
    assert_equal(curve.degree, 2)
    assert_equal(len(curve.knots), 6)
    assert_almost_equal(curve.knots[3], 1.0)
    assert_almost_equal(curve.points[1].y, 2.0)
    assert_almost_equal(curve.weights[1], 0.5)
    assert_almost_equal(curve.knot_tolerance, 0.000000001)
    assert_almost_equal(curve.control_tolerance, 0.0000000001)
    assert_true(drawing.entities[12].kind == SPLINE_ENTITY)
    ref old = drawing.entities[8]
    assert_true(old.kind == POLYLINE_ENTITY)
    assert_true(old.closed)
    assert_equal(len(old.points), 2)
    assert_almost_equal(old.points[1].x, 4.0)
    assert_almost_equal(old.bulges[1], 0.5)
    ref space = drawing.entities[9]
    assert_false(space.closed)
    assert_equal(len(space.points), 1)
    assert_almost_equal(space.bulges[0], 0.0)
    ref tagged = drawing.entities[10]
    assert_true(tagged.kind == INSERT_ENTITY)
    assert_equal(len(tagged.attributes), 1)
    assert_equal(tagged.attributes[0].tag, "WIDTH")
    assert_equal(tagged.attributes[0].value, "36")
    assert_almost_equal(tagged.attributes[0].at.y, 2.0)
    assert_almost_equal(tagged.attributes[0].height, 0.5)
    ref line = drawing.entities[0]
    assert_true(line.kind == LINE_ENTITY)
    assert_true(line.layer == LayerId(1))
    assert_almost_equal(line.points[0].x, 1.5)
    assert_almost_equal(line.points[1].x, 4.5)
    assert_almost_equal(line.points[1].y, 2.5)
    ref arc = drawing.entities[1]
    assert_true(arc.kind == ARC_ENTITY)
    assert_almost_equal(arc.end.to(RADIAN), 0.5 * pi)
    assert_true(drawing.entities[2].kind == POINT_ENTITY)
    assert_almost_equal(drawing.entities[2].points[0].z, 9.0)
    ref ellipse = drawing.entities[3]
    assert_true(ellipse.kind == ELLIPSE_ENTITY)
    assert_almost_equal(ellipse.points[1].x, 4.0)
    assert_almost_equal(ellipse.radius, 0.5)
    ref polyline = drawing.entities[4]
    assert_true(polyline.kind == POLYLINE_ENTITY)
    assert_true(polyline.closed)
    assert_equal(len(polyline.points), 2)
    assert_almost_equal(polyline.points[1].x, 5.0)
    assert_almost_equal(polyline.points[1].y, 2.0)
    assert_almost_equal(polyline.points[1].z, 6.0)
    assert_almost_equal(polyline.bulges[0], 1.0)
    assert_almost_equal(polyline.bulges[1], 0.0)
    assert_almost_equal(polyline.start_widths[0], 0.25)
    assert_almost_equal(polyline.end_widths[0], 0.25)
    assert_true(polyline.pline_gen)
    ref text = drawing.entities[5]
    assert_true(text.kind == TEXT_ENTITY)
    assert_equal(text.text, "Room")
    assert_almost_equal(text.points[0].y, 20.0)
    assert_almost_equal(text.radius, 2.0)
    assert_almost_equal(text.start.to(RADIAN), 0.5 * pi)
    ref scaled = drawing.entities[6]
    assert_true(scaled.kind == INSERT_ENTITY)
    assert_true(scaled.block == BlockId(0))
    assert_almost_equal(scaled.scale.x, 2.0)
    assert_almost_equal(scaled.scale.y, 3.0)
    assert_almost_equal(scaled.scale.z, 2.0)
    assert_almost_equal(drawing.entities[7].scale.y, 1.0)
    # An earlier version has one bit less in each common part, so the
    # records of this file do not read as the same drawing.
    var early = dwg_drawing(_file(DWG_AC1024, records, handles))
    assert_true(early.skipped > 0)


def _table(handle: Int, block: Int) -> List[UInt8]:
    """Return a table: an insert of a block that owns one object."""
    var body = _start(500, handle)
    var refs = Bits()
    _entity_head(body, refs, 2, 0, 0x10)
    body.point(5.0, 6.0, 0.0)
    body.put(3, 2)
    body.bd(0.0)
    body.point(0.0, 0.0, 1.0)
    body.put(1, 1)
    body.long(1)
    refs.handle(5, block)
    refs.handle(4, 0x30)
    refs.handle(4, 0x7F)
    return _record(body, Bits(), refs)


def _classes(
    offset: Int,
    last: Int,
    number: Int,
    named: Bool,
    name: String = "ACAD_TABLE",
) -> List[UInt8]:
    """Return a classes section of one class, with its bit count at an offset.
    """
    var data = Bits()
    data.short(last)
    data.put(0, 17)
    data.short(number)
    data.short(0)
    data.put(0, 1)
    data.short(0x1F2)
    for _ in range(5):
        data.long(0)
    if named:
        var strings = Bits()
        strings.text("App")
        strings.text("AcDbTable")
        strings.text(name)
        data.extend(strings)
        data.le(len(strings.bits), 2)
        data.put(1, 1)
    else:
        data.put(0, 1)
    var out = List[UInt8](length=offset, fill=0)
    var bits = 32 + len(data.bits)
    for index in range(4):
        out.append(UInt8((bits >> (8 * index)) & 0xFF))
    out.extend(data.bytes())
    return out^


def _classed(section: List[UInt8]) -> DwgSections:
    var file = DwgSections(DWG_AC1032, 0)
    file.sections.append(DwgSection("AcDb:Classes", section.copy()))
    return file^


def _color(mut data: Bits, flag: Int):
    data.short(7)
    data.long(0)
    data.put(flag, 8)


def _doubles(mut data: Bits, count: Int):
    for _ in range(count):
        data.bd(0.0)


def _shorts(mut data: Bits, count: Int):
    for _ in range(count):
        data.short(0)


def _longs(mut data: Bits, count: Int):
    for _ in range(count):
        data.long(0)


def _header(
    offset: Int,
    later: Bool,
    unit: Int,
    plot_style: Int,
    scale: Float64,
    flag: Int,
    mode: Int = 0,
    point_size: Float64 = 0.0,
    att_mode: Int = 1,
    qtext: Bool = False,
    mirr: Bool = False,
    frame: Bool = False,
    pline: Bool = False,
    entity_scale: Float64 = 1.0,
    text_size: Float64 = 0.0,
) -> List[UInt8]:
    """Return a header section with its bit count at an offset."""
    var data = Bits()
    if later:
        data.put(0, 3)
    _doubles(data, 4)
    _longs(data, 2)
    var flags = 0
    if qtext:
        flags |= 1 << 14
    if mirr:
        flags |= 1 << 6
    if frame:
        flags |= 1 << 7
    if pline:
        flags |= 1 << 18
    data.put(flags, 21)
    _shorts(data, 6)
    data.short(att_mode)
    data.short(mode)
    _longs(data, 3)
    _shorts(data, 19)
    data.bd(scale)
    data.bd(text_size)
    _doubles(data, 5)
    data.bd(point_size)
    _doubles(data, 12)
    data.bd(entity_scale)
    _longs(data, 11)
    _color(data, flag)
    data.handle(0, 0x99)
    _doubles(data, 1)
    for _ in range(2):
        _doubles(data, 9)
        data.put(0, 256)
        _doubles(data, 10)
        _shorts(data, 1)
        _doubles(data, 18)
    _doubles(data, 11)
    _shorts(data, 1)
    _color(data, 0)
    data.put(0, 6)
    _shorts(data, 4)
    _doubles(data, 9)
    data.put(0, 1)
    _shorts(data, 1)
    data.put(0, 4)
    for _ in range(3):
        _color(data, 0)
    _shorts(data, 11)
    data.put(0, 2)
    _shorts(data, 4)
    data.put(0, 1)
    _shorts(data, 1)
    data.put(0, 2)
    _doubles(data, 2)
    _shorts(data, 4)
    _longs(data, 1)
    data.short(unit)
    data.short(plot_style)
    var out = List[UInt8](length=offset, fill=0)
    var bits = 32 + len(data.bits)
    for index in range(4):
        out.append(UInt8((bits >> (8 * index)) & 0xFF))
    out.extend(data.bytes())
    return out^


def _headed(version: DwgVersion, section: List[UInt8]) -> DwgSections:
    var file = DwgSections(version, 0)
    file.sections.append(DwgSection("AcDb:Header", section.copy()))
    return file^


def test_unit() raises:
    var newest = _headed(DWG_AC1032, _header(24, True, 4, 0, 1.0, 0))
    assert_true(dwg_unit(newest) == MILLIMETER_UNIT)
    # An earlier file has its bit count four bytes before.
    var earlier = _headed(DWG_AC1027, _header(20, True, 6, 1, 2.5, 0))
    assert_true(dwg_unit(earlier) == METER_UNIT)
    var first = _headed(DWG_AC1024, _header(20, False, 1, 0, 1.0, 0))
    assert_true(dwg_unit(first) == INCH_UNIT)
    # A unit that a `DrawingUnit` does not have.
    var yards = _headed(DWG_AC1032, _header(24, True, 10, 0, 1.0, 0))
    assert_true(dwg_unit(yards) == UNITLESS)
    var old = _headed(DWG_AC1018, _header(20, False, 4, 0, 1.0, 0))
    assert_true(dwg_unit(old) == MILLIMETER_UNIT)
    # Not read: no section, a unit code, a plot style kind, a line type
    # scale or a color that is not valid, and a section that is too short.
    assert_true(dwg_unit(DwgSections(DWG_AC1032, 0)) == UNITLESS)
    var wrong = _headed(DWG_AC1032, _header(24, True, 30, 0, 1.0, 0))
    assert_true(dwg_unit(wrong) == UNITLESS)
    var style = _headed(DWG_AC1032, _header(24, True, 4, 9, 1.0, 0))
    assert_true(dwg_unit(style) == UNITLESS)
    var scale = _headed(DWG_AC1032, _header(24, True, 4, 0, 0.0, 0))
    assert_true(dwg_unit(scale) == UNITLESS)
    var color = _headed(DWG_AC1032, _header(24, True, 4, 0, 1.0, 9))
    assert_true(dwg_unit(color) == UNITLESS)
    var short = _headed(DWG_AC1032, List[UInt8](length=30, fill=0))
    assert_true(dwg_unit(short) == UNITLESS)
    var marks = _file(DWG_AC1032, [_layer(0x10, "0", 7)], [0x10])
    marks.sections.append(
        DwgSection(
            "AcDb:Header",
            _header(
                24, True, 4, 0, 1.0, 0, 34, 0.1, 2, True, True, True, True, 3.5
            ),
        )
    )
    var drawing = dwg_drawing(marks)
    assert_equal(drawing.point_mode, 34)
    assert_almost_equal(drawing.point_size, 0.1)
    assert_equal(drawing.att_mode, 2)
    assert_true(drawing.qtext_mode)
    assert_true(drawing.mirr_text)
    assert_almost_equal(drawing.entity_line_scale, 3.5)
    assert_true(drawing.spl_frame)
    assert_true(drawing.pline_gen)


def test_classes() raises:
    var later = dwg_classes(_classed(_classes(24, 500, 500, True)))
    assert_equal(len(later), 1)
    assert_equal(later.get(500, ""), "ACAD_TABLE")
    var earlier = dwg_classes(_classed(_classes(20, 500, 500, True)))
    assert_equal(earlier.get(500, ""), "ACAD_TABLE")
    assert_equal(len(dwg_classes(DwgSections(DWG_AC1032, 0))), 0)
    # Not read: no string stream, a last number below 500, a class
    # number below 500, more classes than the section holds, a section
    # that is too short and a bit count that is not valid.
    assert_equal(len(dwg_classes(_classed(_classes(24, 500, 500, False)))), 0)
    assert_equal(len(dwg_classes(_classed(_classes(24, 499, 500, True)))), 0)
    assert_equal(len(dwg_classes(_classed(_classes(24, 500, 499, True)))), 0)
    assert_equal(len(dwg_classes(_classed(_classes(24, 9000, 500, True)))), 0)
    assert_equal(len(dwg_classes(_classed(List[UInt8](length=10, fill=0)))), 0)
    assert_equal(len(dwg_classes(_classed(List[UInt8](length=40, fill=0)))), 0)
    assert_equal(
        len(dwg_classes(_classed(List[UInt8](length=40, fill=255)))), 0
    )


def test_table() raises:
    var records: List[List[UInt8]] = [
        _layer(0x10, "0", 7),
        _block(0x20, "*T1"),
        _line(0x30, 0, 0x20, 0x10),
        _table(0x40, 0x20),
    ]
    var handles: List[Int] = [0x10, 0x20, 0x30, 0x40]
    var file = _file(DWG_AC1032, records, handles)
    # A file that does not name the type does not read the record.
    assert_equal(len(dwg_drawing(file).entities), 0)
    file.sections.append(
        DwgSection("AcDb:Classes", _classes(24, 500, 500, True))
    )
    file.sections.append(
        DwgSection("AcDb:Header", _header(24, True, 5, 0, 1.0, 0))
    )
    var drawing = dwg_drawing(file)
    assert_true(drawing.unit == CENTIMETER_UNIT)
    assert_equal(drawing.skipped, 0)
    assert_equal(len(drawing.entities), 1)
    ref table = drawing.entities[0]
    assert_true(table.kind == INSERT_ENTITY)
    assert_true(table.block == BlockId(0))
    assert_almost_equal(table.points[0].y, 6.0)
    assert_equal(len(table.attributes), 0)
    assert_equal(len(drawing.blocks[0].entities), 1)


def _multileader(handle: Int, owner: Int, kind: Int) -> List[UInt8]:
    """Return a multileader of one branch with two leader lines.

    A kind of one has a version that is not read. Two claims more
    branches than its record holds. Three has no text and no string
    stream. Four has a text height of zero. Five has a color that is
    not valid. Six claims more points than its record holds. Seven has
    a block as its content.
    """
    var body = _start(500, handle)
    var refs = Bits()
    var strings = Bits()
    _entity_head(body, refs, 0 if owner > 0 else 2, owner, 0x10)
    body.short(5 if kind == 1 else 2)
    body.long(100000 if kind == 2 else 1)
    body.put(1, 1)
    body.put(1, 1)
    body.point(5.0, 5.0, 0.0)
    body.point(1.0, 0.0, 0.0)
    # One break of two points, an index and the length of the landing.
    body.long(1)
    body.point(0.0, 0.0, 0.0)
    body.point(0.0, 0.0, 0.0)
    body.long(0)
    body.bd(2.0)
    body.long(2)
    for line in range(2):
        if line == 0:
            body.long(100000 if kind == 6 else 2)
            body.point(0.0, 0.0, 0.0)
            body.point(2.0, 5.0, 0.0)
        else:
            body.long(0)
        body.long(0)
        body.long(0)
        body.short(0)
        body.short(0)
        body.long(0)
        if kind == 5:
            body.put(9, 8)
        elif line == 0 and kind != 3:
            body.put(3, 8)
            strings.text("Red")
            strings.text("Book")
        else:
            body.put(0, 8)
        body.long(0)
        body.bd(0.0)
        body.long(0)
    body.short(0)
    body.bd(1.0)
    body.point(9.0, 9.0, 0.0)
    body.bd(0.0 if kind == 4 else 2.5)
    body.bd(4.0)
    body.bd(2.0)
    for _ in range(4):
        body.short(0)
    if kind == 3 or kind == 7:
        body.put(0, 1)
        if kind == 7:
            body.put(1, 1)
            body.point(0.0, 0.0, 1.0)
            body.point(4.0, 5.0, 0.0)
            body.point(2.0, 2.0, 2.0)
            body.bd(0.5)
            body.short(0)
            body.long(0)
            body.put(0, 8)
            for _ in range(16):
                body.bd(0.0)
            # The rest of the context, then the style fields and one label.
            body.point(0.0, 0.0, 0.0)
            body.point(1.0, 0.0, 0.0)
            body.point(0.0, 1.0, 0.0)
            body.put(0, 1)
            body.short(9)
            body.short(9)
            body.long(0)
            body.short(1)
            body.short(0)
            body.long(0)
            body.put(0, 8)
            body.long(0)
            body.put(1, 1)
            body.put(1, 1)
            body.bd(0.0)
            body.bd(0.0)
            body.short(1)
            for _ in range(4):
                body.short(0)
            body.short(0)
            body.long(0)
            body.put(0, 8)
            body.put(0, 1)
            body.short(0)
            body.long(0)
            body.put(0, 8)
            body.point(1.0, 1.0, 1.0)
            body.bd(0.0)
            body.short(0)
            body.put(0, 1)
            body.long(1)
            strings.text("B7")
            body.short(1)
            body.bd(0.0)
            refs.handle(5, 0)
            refs.handle(5, 0)
            refs.handle(5, 0)
            refs.handle(5, 0)
            refs.handle(5, 0x20)
            refs.handle(5, 0)
            refs.handle(5, 0)
            refs.handle(5, 0)
            refs.handle(5, 0)
            refs.handle(5, 0)
            refs.handle(5, 0x21)
        else:
            body.put(0, 1)
    else:
        body.put(1, 1)
        strings.text("Note\\Pmore")
        body.point(0.0, 0.0, 1.0)
        body.point(6.0, 7.0, 0.0)
        body.point(1.0, 0.0, 0.0)
        body.bd(0.5)
    return _record(body, strings, refs)


def test_multileader() raises:
    var records: List[List[UInt8]] = [
        _layer(0x10, "0", 7),
        _block(0x20, "Detail"),
        _attribute(0x21, 0x03, 0x20, 0x10, "TAG", 1),
        _multileader(0x30, 0, 0),
        _multileader(0x31, 0x20, 0),
        _multileader(0x32, 0, 3),
        _multileader(0x33, 0, 4),
        _multileader(0x34, 0, 1),
        _multileader(0x35, 0, 2),
        _multileader(0x36, 0, 5),
        _multileader(0x37, 0, 6),
        _multileader(0x38, 0, 7),
    ]
    var handles = List[Int]()
    for index in range(len(records)):
        handles.append(open_object(records[index], 0).handle)
    var file = _file(DWG_AC1032, records, handles)
    file.sections.append(
        DwgSection("AcDb:Classes", _classes(24, 500, 500, True, "MULTILEADER"))
    )
    var drawing = dwg_drawing(file)
    assert_equal(drawing.skipped, 4)
    assert_equal(len(drawing.entities), 18)
    assert_equal(len(drawing.blocks[0].entities), 5)
    # The first line ends at the content and then at its landing.
    ref first = drawing.entities[0]
    assert_true(first.kind == POLYLINE_ENTITY)
    assert_false(first.closed)
    assert_equal(len(first.points), 4)
    assert_almost_equal(first.points[1].y, 5.0)
    assert_almost_equal(first.points[3].x, 7.0)
    assert_true(drawing.entities[1].closed)
    assert_equal(len(drawing.entities[1].points), 3)
    assert_equal(len(drawing.entities[2].points), 2)
    assert_true(drawing.entities[3].closed)
    ref note = drawing.entities[4]
    assert_true(note.kind == TEXT_ENTITY)
    assert_equal(note.text, "Note\nmore")
    assert_almost_equal(note.points[0].y, 7.0)
    assert_almost_equal(note.radius, 2.5)
    assert_almost_equal(note.start.to(RADIAN), 0.5)
    assert_true(drawing.entities[5].kind == POLYLINE_ENTITY)
    assert_true(drawing.entities[6].closed)
    assert_true(drawing.entities[7].kind == POLYLINE_ENTITY)
    assert_true(drawing.entities[8].closed)
    assert_true(drawing.entities[9].kind == POLYLINE_ENTITY)
    assert_true(drawing.entities[10].closed)
    assert_true(drawing.entities[11].kind == POLYLINE_ENTITY)
    assert_true(drawing.entities[12].closed)
    assert_true(drawing.entities[13].kind == POLYLINE_ENTITY)
    assert_true(drawing.entities[14].closed)
    assert_true(drawing.entities[15].kind == POLYLINE_ENTITY)
    assert_true(drawing.entities[16].closed)
    ref placed = drawing.entities[17]
    assert_true(placed.kind == INSERT_ENTITY)
    assert_true(placed.block == BlockId(0))
    assert_almost_equal(placed.points[0].x, 4.0)
    assert_almost_equal(placed.points[0].y, 5.0)
    assert_almost_equal(placed.scale.x, 2.0)
    assert_almost_equal(placed.start.to(RADIAN), 0.5)
    assert_equal(len(placed.attributes), 1)
    assert_equal(placed.attributes[0].tag, "TAG")
    assert_equal(placed.attributes[0].value, "B7")
    assert_true(drawing.blocks[0].entities[4].kind == TEXT_ENTITY)


def _face_record(handle: Int, owner: Int, corners: List[Int]) -> List[UInt8]:
    """Return a face of a mesh of faces: four vertex numbers."""
    var body = _start(0x0E, handle)
    var refs = Bits()
    _entity_head(body, refs, 0, owner, 0x10)
    for index in range(4):
        var number = corners[index]
        body.short(number + 65536 if number < 0 else number)
    return _record(body, Bits(), refs)


def _mesh(handle: Int, owned: List[Int]) -> List[UInt8]:
    """Return a mesh of faces that owns vertices and faces."""
    var body = _start(0x1D, handle)
    var refs = Bits()
    _entity_head(body, refs, 2, 0, 0x10)
    body.short(4)
    body.short(2)
    body.long(len(owned))
    for index in range(len(owned)):
        refs.handle(4, owned[index])
    refs.handle(4, 0x7F)
    return _record(body, Bits(), refs)


def _multiline(handle: Int, count: Int, values: Int) -> List[UInt8]:
    """Return a closed multiline of two lines that holds two vertices."""
    var body = _start(0x2F, handle)
    var refs = Bits()
    _entity_head(body, refs, 2, 0, 0x10)
    body.bd(1.0)
    body.put(0, 8)
    body.point(0.0, 0.0, 4.0)
    body.point(0.0, 0.0, 1.0)
    body.short(2)
    body.put(2, 8)
    body.short(count)
    for vertex in range(2):
        body.point(Float64(6 * vertex), 0.0, 4.0)
        body.point(1.0, 0.0, 0.0)
        body.point(0.0, 1.0, 0.0)
        # The first line has two distances, and the second has one
        # distance and one fill distance.
        body.short(values)
        body.bd(0.5)
        body.bd(7.0)
        body.short(0)
        body.short(1)
        body.bd(-0.5)
        body.short(1)
        body.bd(3.0)
    refs.handle(5, 0x12)
    return _record(body, Bits(), refs)


def _smooth_mesh(
    handle: Int, count: Int, size: Int, named: Bool
) -> List[UInt8]:
    """Return a mesh that holds four vertices and two faces."""
    var body = _start(500, handle)
    var refs = Bits()
    var strings = Bits()
    _entity_head(body, refs, 2, 0, 0x10)
    body.short(2)
    body.put(1 if named else 0, 1)
    body.long(3 if named else 0)
    body.long(count)
    for index in range(4):
        body.point(Float64(2 * (index % 2)), Float64(index // 2), 0.0)
    body.long(size)
    var faces: List[Int] = [3, 0, 1, 2, 3, 1, 2, 3]
    for index in range(8):
        body.long(faces[index])
    if named:
        body.long(2)
        body.long(0)
        body.long(1)
        body.long(2)
        body.long(3)
        body.long(2)
        body.bd(0.25)
        body.bd(-1.0)
        body.long(0)
        strings.text("Name")
    else:
        body.long(0)
    return _record(body, strings, refs)


def test_multiline_and_mesh() raises:
    var records: List[List[UInt8]] = [
        _layer(0x10, "0", 7),
        _multiline(0x30, 2, 2),
        _smooth_mesh(0x31, 4, 8, False),
        _smooth_mesh(0x32, 4, 8, True),
        # Not kept: more vertices, values or faces than the record
        # holds, and a face list that ends in a face.
        _multiline(0x33, 30000, 2),
        _multiline(0x34, 2, 30000),
        _smooth_mesh(0x35, 100000, 8, False),
        _smooth_mesh(0x36, 4, 100000, False),
        _smooth_mesh(0x37, 4, 7, False),
    ]
    var handles = List[Int]()
    for index in range(len(records)):
        handles.append(open_object(records[index], 0).handle)
    var file = _file(DWG_AC1032, records, handles)
    file.sections.append(
        DwgSection("AcDb:Classes", _classes(24, 500, 500, True, "MESH"))
    )
    var drawing = dwg_drawing(file)
    assert_equal(drawing.skipped, 5)
    assert_equal(len(drawing.entities), 6)
    ref upper = drawing.entities[0]
    assert_true(upper.kind == POLYLINE_ENTITY)
    assert_true(upper.closed)
    assert_equal(len(upper.points), 2)
    assert_almost_equal(upper.points[0].y, 0.5)
    assert_almost_equal(upper.points[1].x, 6.0)
    assert_almost_equal(upper.points[1].z, 4.0)
    assert_almost_equal(drawing.entities[1].points[1].y, -0.5)
    ref face = drawing.entities[3]
    assert_true(face.closed)
    assert_equal(len(face.points), 3)
    assert_almost_equal(face.points[0].x, 2.0)
    assert_almost_equal(face.points[2].y, 1.0)
    assert_equal(len(drawing.entities[5].points), 3)
    var saved = parse_dxf(write_dxf(drawing))
    # The style is missing. The upper element starts at distance 7 on
    # each six-unit segment, so only the lower line precedes the meshes.
    assert_equal(len(saved.entities), 5)
    assert_almost_equal(saved.entities[0].points[0].y, -0.5)
    assert_true(Bool(saved.entities[1].mesh))
    assert_true(Bool(saved.entities[3].mesh))
    ref mesh = saved.entities[3].mesh.value()
    assert_true(mesh.blend)
    assert_equal(mesh.levels, 3)
    assert_equal(len(mesh.edges), 2)
    assert_equal(mesh.edges[1][0], 2)
    assert_equal(mesh.edges[1][1], 3)
    assert_almost_equal(mesh.creases[0], 0.25)
    assert_almost_equal(mesh.creases[1], -1.0)


def test_face_mesh() raises:
    var records: List[List[UInt8]] = [
        _layer(0x10, "0", 7),
        _vertex(0x30, 0x0D, 0x37, 0x10, 0.0),
        _vertex(0x31, 0x0D, 0x37, 0x10, 1.0),
        _vertex(0x32, 0x0D, 0x37, 0x10, 2.0),
        _vertex(0x33, 0x0D, 0x37, 0x10, 3.0),
        _face_record(0x34, 0x37, [1, 2, 3, 4]),
        # A number below zero hides an edge, and zero is no corner.
        _face_record(0x35, 0x37, [1, -2, 3, 0]),
        _face_record(0x36, 0x37, [1, 2, 0, 0]),
        _mesh(0x37, [0x30, 0x31, 0x32, 0x33, 0x34, 0x35, 0x36]),
        # Not kept: a mesh that owns a layer, and a face that names a
        # vertex that is not there.
        _mesh(0x38, [0x10]),
        _face_record(0x39, 0x3A, [9, 1, 2, 3]),
        _mesh(0x3A, [0x30, 0x39]),
    ]
    var handles = List[Int]()
    for index in range(len(records)):
        handles.append(open_object(records[index], 0).handle)
    var drawing = dwg_drawing(_file(DWG_AC1032, records, handles))
    assert_equal(drawing.skipped, 2)
    assert_equal(len(drawing.entities), 2)
    ref square = drawing.entities[0]
    assert_true(square.kind == POLYLINE_ENTITY)
    assert_true(square.closed)
    assert_true(square.filled)
    assert_equal(len(square.points), 4)
    assert_almost_equal(square.points[3].x, 3.0)
    ref triangle = drawing.entities[1]
    assert_true(triangle.filled)
    assert_equal(triangle.hidden, 2)
    assert_equal(len(triangle.points), 3)
    assert_almost_equal(triangle.points[1].x, 1.0)
    assert_almost_equal(triangle.points[2].x, 2.0)
    var saved = parse_dxf(write_dxf(drawing))
    assert_true(saved.entities[0].mesh.value().polyface)
    assert_equal(len(saved.entities[0].mesh.value().faces), 2)
    assert_equal(saved.entities[1].hidden, 2)


def test_drawing_refusals() raises:
    var empty = DwgSections(DWG_AC1032, 0)
    with assert_raises(contains="no objects or no handles"):
        _ = dwg_drawing(empty)
    empty.sections.append(DwgSection("AcDb:AcDbObjects", List[UInt8]()))
    with assert_raises(contains="no objects or no handles"):
        _ = dwg_drawing(empty)


def _line_type(handle: Int, name: String, parts: Int) -> List[UInt8]:
    """Return a line type of dashes and gaps. A negative count is false."""
    var body = _start(0x39, handle)
    var refs = Bits()
    var strings = Bits()
    _table_head(body, refs)
    body.bd(3.0)
    body.put(65, 8)
    body.put(abs(parts), 8)
    for index in range(max(parts, 0)):
        body.bd(2.0 if index % 2 == 0 else -1.0)
        body.short(0)
        body.double(0.0)
        body.double(0.0)
        body.bd(1.0)
        body.bd(0.0)
        body.short(0)
    strings.text(name)
    strings.text("A description")
    return _record(body, strings, refs)


def _text_type(handle: Int, name: String) -> List[UInt8]:
    """Return a line type with one text mark."""
    var body = _start(0x39, handle)
    var refs = Bits()
    var strings = Bits()
    _table_head(body, refs)
    body.bd(1.0)
    body.put(65, 8)
    body.put(2, 8)
    body.bd(0.5)
    body.short(0)
    body.double(0.0)
    body.double(0.0)
    body.bd(1.0)
    body.bd(0.0)
    body.short(0)
    body.bd(0.0)
    body.short(0)
    body.double(0.0)
    body.double(0.0)
    body.bd(0.1)
    body.bd(0.0)
    body.short(2)
    body.put(0x48, 8)
    body.put(0, 8)
    body.put(0, 8)
    body.put(0, 8)
    for _ in range(508):
        body.put(0, 8)
    strings.text(name)
    strings.text("A description")
    return _record(body, strings, refs)


def _styled_line(
    handle: Int, flag: Int, line_type: Int, scale: Float64
) -> List[UInt8]:
    """Return a line with a color and a line type of its own."""
    var body = _start(0x13, handle)
    var refs = Bits()
    body.short(0)
    body.put(0, 1)
    body.put(2, 2)
    body.long(0)
    body.put(1, 1)
    body.put(0, 1)
    body.short(5)
    body.bd(scale)
    body.put(flag, 2)
    body.put(0, 4)
    body.put(0, 8)
    body.put(0, 3)
    body.short(0)
    body.put(29, 8)
    refs.handle(5, 0x11)
    if flag == 3:
        refs.handle(5, line_type)
    body.put(1, 1)
    body.double(0.0)
    body.put(0, 2)
    body.double(1.0)
    body.put(0, 2)
    body.put(1, 1)
    body.put(1, 1)
    return _record(body, Bits(), refs)


def _lined_layer(handle: Int, line_type: Int) -> List[UInt8]:
    """Return a layer that names its line type."""
    var body = _start(0x33, handle)
    var refs = Bits()
    var strings = Bits()
    _table_head(body, refs)
    body.short(0)
    body.short(2)
    refs.handle(5, 0x70)
    refs.handle(5, 0x71)
    refs.handle(5, line_type)
    strings.text("Hidden")
    return _record(body, strings, refs)


def test_block_flags() raises:
    # No name, attributes, an external reference and one laid over.
    var flags: List[Int] = [0, 8, 4, 12, 2, 3]
    var records = List[List[UInt8]]()
    var handles = List[Int]()
    for index in range(len(flags)):
        records.append(_block(0x20 + index, String("B", index), flags[index]))
        handles.append(0x20 + index)
    var drawing = dwg_drawing(_file(DWG_AC1032, records, handles))
    assert_equal(len(drawing.blocks), len(flags))
    for index in range(len(flags)):
        assert_almost_equal(drawing.blocks[index].base.x, 1.0)
        assert_almost_equal(drawing.blocks[index].base.y, 2.0)


def test_line_types() raises:
    var records: List[List[UInt8]] = [
        _line_type(0x08, "ByLayer", 0),
        _line_type(0x09, "Dashed", 2),
        # A pattern that is longer than its record, and no name.
        _line_type(0x0A, "Broken", -40),
        _line_type(0x0B, "", 2),
        _lined_layer(0x11, 0x09),
        _styled_line(0x30, 0, 0, 1.0),
        _styled_line(0x31, 1, 0, 1.0),
        _styled_line(0x32, 2, 0, 1.0),
        _styled_line(0x33, 3, 0x09, 2.5),
        # A line type that is not there, and a scale below zero.
        _styled_line(0x34, 3, 0x77, -1.0),
    ]
    var handles = List[Int]()
    for index in range(len(records)):
        handles.append(open_object(records[index], 0).handle)
    var file = _file(DWG_AC1032, records, handles)
    file.sections.append(
        DwgSection("AcDb:Header", _header(24, True, 5, 0, 0.5, 0))
    )
    var drawing = dwg_drawing(file)
    assert_equal(drawing.skipped, 0)
    assert_almost_equal(drawing.line_scale, 0.5)
    assert_equal(len(drawing.line_types), 5)
    assert_equal(drawing.line_types[3].name, "Dashed")
    assert_equal(len(drawing.line_types[3].pattern), 2)
    assert_almost_equal(drawing.line_types[3].pattern[1], -1.0)
    assert_equal(len(drawing.line_types[4].pattern), 0)
    assert_equal(drawing.layers[1].line_type.value, 3)
    var expected: List[Int] = [0, 1, 2, 3, 0]
    for index in range(len(expected)):
        assert_equal(drawing.entities[index].line_type.value, expected[index])
        assert_equal(drawing.entities[index].color, 5)
    assert_almost_equal(drawing.entities[3].line_scale, 2.5)
    var marked: List[List[UInt8]] = [
        _text_type(0x09, "Gas"),
        _lined_layer(0x11, 0x09),
        _styled_line(0x30, 3, 0x09, 1.0),
    ]
    var marked_handles = List[Int]()
    for index in range(len(marked)):
        marked_handles.append(open_object(marked[index], 0).handle)
    var gas = dwg_drawing(_file(DWG_AC1032, marked, marked_handles))
    assert_equal(gas.line_types[3].name, "Gas")
    assert_equal(len(gas.line_types[3].marks), 2)
    assert_equal(gas.line_types[3].marks[1].kind, 2)
    assert_equal(gas.line_types[3].marks[1].text, "H")
    assert_almost_equal(gas.line_types[3].marks[1].scale, 0.1)
    assert_almost_equal(drawing.entities[4].line_scale, 1.0)


def _rich_head(mut body: Bits, mut refs: Bits, mode: Int, color: Int):
    """Append a common part that has each of its optional fields."""
    # Extended data: three bytes for one application.
    body.short(3)
    body.handle(5, 0x99)
    body.put(0xABCDEF, 24)
    body.short(0)
    # A preview of two bytes.
    body.put(1, 1)
    body.put(1, 3)
    body.put(2, 8)
    body.put(0xBEEF, 16)
    body.put(mode, 2)
    body.long(2)
    body.put(0, 1)
    body.put(0, 1)
    body.short(color)
    if color & 0xC000 == 0x8000:
        body.long(0x12345678)
    if color & 0x2000 != 0:
        body.long(0x20000FF)
    body.bd(1.5)
    # A line type, a material, a plot style and a shadow of its own, and
    # the three visual styles.
    body.put(3, 2)
    body.put(3, 2)
    body.put(3, 2)
    body.put(3, 8)
    body.put(7, 3)
    body.short(0)
    body.put(29, 8)
    # Two reactors, a dictionary and the handle of a named color.
    refs.handle(4, 0x91)
    refs.handle(4, 0x92)
    refs.handle(3, 0x93)
    if color & 0x4000 != 0:
        refs.handle(5, 0x94)
    refs.handle(5, 0x10)
    refs.handle(5, 0x12)
    for _ in range(6):
        refs.handle(5, 0x95)


def _rich_line(handle: Int, mode: Int, color: Int) -> List[UInt8]:
    """Return a line that has a height at each end."""
    var body = _start(0x13, handle)
    var refs = Bits()
    _rich_head(body, refs, mode, color)
    body.put(0, 1)
    for value in range(1, 4):
        body.double(Float64(value))
        body.put(3, 2)
        body.double(Float64(10 * value))
    body.put(1, 1)
    body.put(1, 1)
    return _record(body, Bits(), refs)


def _rich_text(handle: Int) -> List[UInt8]:
    """Return a text that has each of its optional fields."""
    var body = _start(0x01, handle)
    var refs = Bits()
    var strings = Bits()
    _rich_head(body, refs, 2, 256)
    body.put(0, 8)
    body.double(3.0)
    body.double(1.0)
    body.double(2.0)
    # The alignment point, the direction, the thickness and the slant.
    body.put(0, 2)
    body.put(0, 2)
    body.put(0, 1)
    body.point(0.0, 0.0, 1.0)
    body.put(0, 1)
    body.bd(0.5)
    body.double(0.25)
    body.double(0.5)
    body.double(4.0)
    body.double(0.8)
    body.short(2)
    body.short(1)
    body.short(3)
    strings.text("Rich")
    return _record(body, strings, refs)


def _rich_polyline(handle: Int) -> List[UInt8]:
    """Return a light polyline that has each of its optional fields."""
    var body = _start(0x4D, handle)
    var refs = Bits()
    _rich_head(body, refs, 2, 256)
    body.short(1 | 2 | 4 | 8 | 16 | 32 | 512 | 1024)
    body.bd(0.2)
    body.bd(7.0)
    body.bd(0.3)
    body.point(0.0, 0.0, 1.0)
    body.long(3)
    body.long(1)
    body.long(3)
    body.long(3)
    body.double(1.0)
    body.double(2.0)
    for index in range(2):
        body.put(3, 2)
        body.double(Float64(5 + index))
        body.put(0, 2)
    body.bd(0.5)
    for i in range(3):
        body.long(10 + i)
    for _ in range(6):
        body.bd(0.0)
    return _record(body, Bits(), refs)


def _rich_arc(handle: Int) -> List[UInt8]:
    """Return an arc that has a thickness and a direction."""
    var body = _start(0x11, handle)
    var refs = Bits()
    _rich_head(body, refs, 2, 256)
    body.point(1.0, 2.0, 3.0)
    body.bd(4.0)
    body.put(0, 1)
    body.bd(0.5)
    body.put(0, 1)
    body.point(0.0, 0.0, 1.0)
    body.bd(0.25)
    body.bd(1.25)
    return _record(body, Bits(), refs)


def _rich_layer(handle: Int) -> List[UInt8]:
    """Return a layer that has reactors and a dictionary."""
    var body = _start(0x33, handle)
    var refs = Bits()
    var strings = Bits()
    body.short(0)
    body.long(2)
    body.put(0, 1)
    body.put(0, 1)
    refs.handle(4, 0x02)
    refs.handle(4, 0x91)
    refs.handle(4, 0x92)
    refs.handle(3, 0x93)
    body.short(0)
    refs.handle(5, 0)
    body.short(0)
    body.short(3)
    refs.handle(5, 0x70)
    refs.handle(5, 0x71)
    refs.handle(5, 0x12)
    strings.text("Rich")
    return _record(body, strings, refs)


def test_records_with_every_option() raises:
    var records: List[List[UInt8]] = [
        _rich_layer(0x10),
        _line_type(0x12, "Dashed", 2),
        _rich_line(0x30, 2, 0x8000 | 0x2000 | 5),
        _rich_line(0x31, 1, 0x4000 | 6),
        _rich_text(0x32),
        _rich_polyline(0x33),
        _rich_arc(0x34),
    ]
    var handles: List[Int] = [0x10, 0x12, 0x30, 0x31, 0x32, 0x33, 0x34]
    var drawing = dwg_drawing(_file(DWG_AC1032, records, handles))
    assert_equal(drawing.skipped, 0)
    assert_equal(drawing.layers[1].name, "Rich")
    assert_equal(drawing.layers[1].color, 3)
    assert_equal(drawing.layers[1].line_type.value, 3)
    assert_equal(len(drawing.entities), 4)
    assert_equal(len(drawing.paper), 1)
    for index in range(len(drawing.entities)):
        ref entity = drawing.entities[index]
        assert_equal(entity.layer.value, 1)
        assert_equal(entity.line_type.value, 3)
        assert_almost_equal(entity.line_scale, 1.5)
    ref line = drawing.entities[0]
    assert_equal(line.color, 5)
    assert_almost_equal(line.points[0].x, 1.0)
    assert_almost_equal(line.points[1].x, 10.0)
    assert_almost_equal(line.points[0].z, 3.0)
    assert_almost_equal(line.points[1].z, 30.0)
    assert_equal(drawing.paper[0].color, 6)
    ref text = drawing.entities[1]
    assert_equal(text.text, "Rich")
    assert_almost_equal(text.points[0].z, 3.0)
    assert_almost_equal(text.points[0].y, 2.0)
    assert_almost_equal(text.start.to(RADIAN), 0.5)
    assert_almost_equal(text.radius, 4.0)
    assert_almost_equal(text.scale.x, 0.8)
    ref path = drawing.entities[2]
    assert_true(path.closed)
    assert_almost_equal(path.points[2].x, 6.0)
    assert_almost_equal(path.points[2].y, 2.0)
    assert_almost_equal(path.points[0].z, 7.0)
    assert_almost_equal(path.bulges[0], 0.5)
    assert_almost_equal(path.bulges[1], 0.0)
    assert_true(path.lightweight)
    assert_equal(path.vertex_ids[1], 11)
    var again = parse_dxf(write_dxf(drawing))
    assert_equal(again.entities[2].vertex_ids[2], 12)
    ref arc = drawing.entities[3]
    assert_almost_equal(arc.radius, 4.0)
    assert_almost_equal(arc.start.to(RADIAN), 0.25)
    assert_almost_equal(arc.end.to(RADIAN), 1.25)


def _window(handle: Int, mode: Int, owner: Int, width: Float64) -> List[UInt8]:
    """Return a viewport."""
    var body = _start(0x22, handle)
    var refs = Bits()
    _entity_head(body, refs, mode, owner, 0x10)
    body.point(1.0, 2.0, 0.0)
    body.bd(width)
    body.bd(3.0)
    body.point(5.0, 6.0, 7.0)
    body.point(0.0, 0.0, 1.0)
    body.bd(0.25)
    body.bd(9.0)
    for _ in range(4):
        body.bd(50.0)
    body.double(11.0)
    body.double(12.0)
    return _record(body, Bits(), refs)


def test_viewports_and_layer_states() raises:
    var off = _start(0x33, 0x11)
    var refs = Bits()
    var strings = Bits()
    _table_head(off, refs)
    # Frozen, and off.
    off.short(3)
    off.short(4)
    for _ in range(3):
        refs.handle(5, 0)
    strings.text("Off")
    var cut = _window(0x35, 1, 0, 4.0)
    cut[0] = 30
    var records: List[List[UInt8]] = [
        _layer(0x10, "0", 7),
        _record(off, strings, refs),
        _block(0x20, "*Paper_Space0"),
        _window(0x30, 1, 0, 4.0),
        _window(0x31, 1, 0, 4.0),
        _window(0x32, 0, 0x20, 4.0),
        _window(0x33, 0, 0x20, 4.0),
        # A window in the model has no sheet, and is not kept.
        _window(0x34, 2, 0, 4.0),
        # Not kept: a record that is cut, and a width of zero.
        cut^,
        _window(0x36, 1, 0, 0.0),
    ]
    var handles: List[Int] = [
        0x10,
        0x11,
        0x20,
        0x30,
        0x31,
        0x32,
        0x33,
        0x34,
        0x35,
        0x36,
    ]
    var drawing = dwg_drawing(_file(DWG_AC1032, records, handles))
    assert_equal(drawing.skipped, 2)
    assert_true(drawing.layers[1].off and drawing.layers[1].frozen)
    assert_false(drawing.layers[0].off or drawing.layers[0].frozen)
    assert_equal(len(drawing.viewports), 2)
    assert_equal(len(drawing.blocks[0].viewports), 2)
    assert_true(drawing.viewports[0].whole)
    assert_false(drawing.viewports[1].whole)
    assert_true(drawing.blocks[0].viewports[0].whole)
    assert_false(drawing.blocks[0].viewports[1].whole)
    ref view = drawing.viewports[1]
    assert_almost_equal(view.center.y, 2.0)
    assert_almost_equal(view.width, 4.0)
    assert_almost_equal(view.height, 3.0)
    assert_almost_equal(view.target.z, 7.0)
    assert_almost_equal(view.direction.z, 1.0)
    assert_almost_equal(view.twist.to(RADIAN), 0.25)
    assert_almost_equal(view.view_height, 9.0)
    assert_almost_equal(view.middle.x, 11.0)
    assert_almost_equal(view.middle.y, 12.0)


def test_viewport_frozen_layers() raises:
    var body = _start(0x22, 0x31)
    var refs = Bits()
    _entity_head(body, refs, 1, 0, 0x10)
    body.point(1.0, 2.0, 0.0)
    body.bd(4.0)
    body.bd(3.0)
    body.point(5.0, 6.0, 7.0)
    body.point(0.0, 0.0, 1.0)
    body.bd(0.25)
    body.bd(9.0)
    for _ in range(4):
        body.bd(50.0)
    body.double(11.0)
    body.double(12.0)
    for _ in range(6):
        body.double(0.0)
    body.short(1000)
    body.short(5)
    body.long(1)
    refs.handle(5, 0x11)
    var records: List[List[UInt8]] = [
        _layer(0x10, "0", 7),
        _layer(0x11, "Hidden", 7),
        _window(0x30, 1, 0, 4.0),
        _record(body, Bits(), refs),
    ]
    var handles: List[Int] = [0x10, 0x11, 0x30, 0x31]
    var drawing = dwg_drawing(_file(DWG_AC1032, records, handles))
    assert_equal(len(drawing.viewports), 2)
    assert_equal(len(drawing.viewports[1].frozen), 1)
    assert_equal(
        drawing.layers[drawing.viewports[1].frozen[0].value].name, "Hidden"
    )


def _samples() raises -> List[List[UInt8]]:
    """Return one record of each kind, after a layer and a block."""
    return [
        _layer(0x10, "0", 7),
        _line_type(0x12, "Dashed", 2),
        _block(0x20, "Part"),
        _line(0x30, 2, 0, 0x10),
        _point(0x31, 0x10),
        _circle(0x32, 0x12, 0, 0x10),
        _circle(0x33, 0x11, 0, 0x10),
        _ellipse(0x34, 0x10, 0.5),
        _polyline(0x35, 0x10, 2),
        _text(0x36, 0x10, 2.0),
        _insert(0x37, 0x10, 0x20, 0),
        _insert(0x38, 0x10, 0x20, 1),
        _insert(0x39, 0x10, 0x20, 2),
        _spline(0x3A, 1, 0, 0, 6),
        _fit_spline(0x3B, 3, 9, 2, 2),
        _paragraph(0x3C, 2.5, True),
        _hatch(0x3D, 0),
        _lined_hatch(0x3E, 2),
        _solid(0x3F, 0x1F, True),
        _face(0x40, False),
        _leader(0x41, 3),
        _dimension(0x42, 0x15, 0x20),
        _ray(0x43, 0x28, 2),
        _styled_line(0x44, 3, 0x12, 1.0),
        _attribute(0x45, 0x03, 0x20, 0x10, "KIND", 1),
        _vertex(0x46, 0x0A, 0x47, 0x10, 1.0),
        _old_polyline(0x47, 0x0F, 0x10, [0x46]),
        _attribute(0x48, 0x02, 0x49, 0x10, "WIDTH", 1),
        _insert_with(0x49, 0x10, 0x20, [0x48]),
        _multileader(0x4A, 0, 0),
        _table(0x4B, 0x20),
    ]


def _sample_handles() -> List[Int]:
    """Return the handles of `_samples`."""
    var out: List[Int] = [0x10, 0x12, 0x20]
    for handle in range(0x30, 0x4C):
        out.append(handle)
    return out^


def _read_with(
    records: List[List[UInt8]],
    which: Int,
    bad: List[UInt8],
    version: DwgVersion,
) raises:
    """Check that a file with one bad record is read.

    The file has the layer, the line type, the block, the vertex and the
    attribute that the other records name.
    """
    var all = _sample_handles()
    var some = List[List[UInt8]]()
    var handles = List[Int]()
    for index in range(len(records)):
        var shared = index < 3 or all[index] == 0x46 or all[index] == 0x48
        if index == which:
            some.append(bad.copy())
        elif shared:
            some.append(records[index].copy())
        else:
            continue
        handles.append(all[index])
    var file = _file(version, some, handles)
    # The two last records have a type that the file names.
    var name = "MULTILEADER" if all[which] == 0x4A else "ACAD_TABLE"
    file.sections.append(
        DwgSection("AcDb:Classes", _classes(24, 500, 500, True, name))
    )
    var drawing = dwg_drawing(file)
    for index in range(len(drawing.entities)):
        drawing.check(drawing.entities[index])


def test_records_that_are_cut_short() raises:
    var records = _samples()
    for which in range(len(records)):
        # The first two bytes are the length of the record in bytes.
        var size = Int(records[which][0]) | (Int(records[which][1]) << 8)
        for shorter in range(size):
            var bad = records[which].copy()
            bad[0] = UInt8(shorter & 255)
            bad[1] = UInt8(shorter >> 8)
            _read_with(records, which, bad, DWG_AC1032)


def test_records_with_a_bad_byte() raises:
    var records = _samples()
    for which in range(len(records)):
        for at in range(len(records[which])):
            # Two changes for each byte, and other bits for the next one.
            for change in range(2):
                var bad = records[which].copy()
                bad[at] = bad[at] ^ UInt8(1 << ((3 * at + 5 * change) % 8))
                _read_with(
                    records,
                    which,
                    bad,
                    DWG_AC1024 if at % 5 == 0 else DWG_AC1032,
                )


def _shortened(record: List[UInt8], less: Int) -> List[UInt8]:
    """Return a record whose data ends some bits early.

    The strings and the handles stay whole. The list is empty when the
    data has no more bits.
    """
    var at = 3 if record[2] < 128 else 4
    var handle_bits = Int(record[2]) & 0x7F
    if at == 4:
        handle_bits |= Int(record[3]) << 7
    var all = Bits()
    for index in range(at, len(record)):
        all.put(Int(record[index]), 8)
    var data_end = len(all.bits) - handle_bits
    var body = Bits()
    var strings = Bits()
    var refs = Bits()
    var stop = data_end - 1
    if all.bits[data_end - 1] == 1:
        var size = 0
        for index in range(16):
            # The low byte comes first, and each byte high bit first.
            var place = 8 * (index // 8) + 7 - index % 8
            size |= Int(all.bits[data_end - 17 + index]) << place
        stop = data_end - 17 - size
        for index in range(stop, data_end - 17):
            strings.bits.append(all.bits[index])
    if less >= stop:
        return List[UInt8]()
    for index in range(stop - less):
        body.bits.append(all.bits[index])
    for index in range(data_end, len(all.bits)):
        refs.bits.append(all.bits[index])
    return _record(body, strings, refs)


def test_data_that_ends_at_each_bit() raises:
    var samples: List[List[UInt8]] = [
        _multileader(0x40, 0, 0),
        _multileader(0x40, 0, 3),
        _smooth_mesh(0x40, 4, 8, False),
        _multiline(0x40, 2, 2),
        _mesh(0x40, [0x30, 0x31]),
        _hatch(0x40, 0),
        _lined_hatch(0x40, 2),
        _fit_spline(0x40, 3, 9, 2, 2),
        _spline(0x40, 1, 0, 0, 6),
        _paragraph(0x40, 2.5, True),
        _rich_text(0x40),
        _rich_polyline(0x40),
        _rich_line(0x40, 2, 0x8000 | 5),
        _window(0x40, 1, 0, 4.0),
        _table(0x40, 0x20),
        _leader(0x40, 3),
    ]
    for which in range(len(samples)):
        # The bits that are taken from a long record are farther apart.
        var stride = 1 + len(samples[which]) // 60
        var less = 1
        while True:
            var bad = _shortened(samples[which], less)
            if len(bad) == 0:
                break
            less += stride
            var records: List[List[UInt8]] = [
                _layer(0x10, "0", 7),
                _block(0x20, "Part"),
                _vertex(0x30, 0x0D, 0x40, 0x10, 0.0),
                _face_record(0x31, 0x40, [1, 1, 1, 0]),
                bad^,
            ]
            var handles: List[Int] = [0x10, 0x20, 0x30, 0x31, 0x40]
            var file = _file(DWG_AC1032, records, handles)
            var name = "MESH" if which == 2 else "MULTILEADER"
            file.sections.append(
                DwgSection("AcDb:Classes", _classes(24, 500, 500, True, name))
            )
            var drawing = dwg_drawing(file)
            for index in range(len(drawing.entities)):
                drawing.check(drawing.entities[index])


def test_owned_records_that_are_cut() raises:
    # The vertices and the faces that a mesh or a polyline owns.
    # The end bits of a record can stand for a few of its last ones.
    for less in range(8, 200):
        var vertex = _shortened(_vertex(0x30, 0x0D, 0x40, 0x10, 1.5), less)
        var face = _shortened(_face_record(0x31, 0x40, [1, 1, 1, 0]), less)
        var corner = _shortened(_vertex(0x32, 0x0A, 0x41, 0x10, 1.5), less)
        if len(vertex) == 0 or len(face) == 0 or len(corner) == 0:
            break
        var records: List[List[UInt8]] = [
            _layer(0x10, "0", 7),
            vertex^,
            face^,
            corner^,
            _mesh(0x40, [0x30, 0x31]),
            _old_polyline(0x41, 0x0F, 0x10, [0x32]),
        ]
        var handles: List[Int] = [0x10, 0x30, 0x31, 0x32, 0x40, 0x41]
        var drawing = dwg_drawing(_file(DWG_AC1032, records, handles))
        assert_true(drawing.skipped > 0)


def test_empty_reads() raises:
    var data: List[UInt8] = [0xFF, 0xFF, 0xFF, 0xFF]
    var c = BitCursor(0, 0, 32, False)
    assert_equal(take(data, c, 0), 0)
    assert_equal(take_le(data, c, 0), 0)
    assert_equal(c.pos, 0)
    # A cursor that is past its end has no bits.
    c = BitCursor(0, 9, 8, False)
    assert_equal(take(data, c, 0), 0)
    assert_true(c.failed)
    # No records, and an entity with no layer in the file.
    var none = List[List[UInt8]]()
    var drawing = dwg_drawing(_file(DWG_AC1032, none, List[Int]()))
    assert_equal(len(drawing.entities), 0)
    var alone: List[List[UInt8]] = [_line(0x30, 2, 0, 0x10)]
    drawing = dwg_drawing(_file(DWG_AC1032, alone, [0x30]))
    assert_equal(drawing.skipped, 1)
    # Handle pages with a length that they cannot have.
    with assert_raises(contains="a length that is not valid"):
        _ = dwg_object_map([0x07, 0xFF, 0, 0, 0, 0], 100)
    with assert_raises(contains="a length that is not valid"):
        _ = dwg_object_map([0x00, 0x09, 1, 1, 0, 0], 100)
    # Numbers that go on for too long.
    var long_number: List[UInt8] = [0x00, 0x0E]
    for _ in range(14):
        long_number.append(0x80)
    with assert_raises(contains="has no end"):
        _ = dwg_object_map(long_number, 100)
    long_number[2] = 1
    with assert_raises(contains="has no end"):
        _ = dwg_object_map(long_number, 100)


def test_long_records() raises:
    # A length of two bytes with the top bit set has two more bytes.
    var line = _line(0x30, 2, 0, 0x10)
    var size = len(line) - 3
    var out: List[UInt8] = [UInt8(size), 0x80, 0x00, 0x00]
    for index in range(2, len(line)):
        out.append(line[index])
    var record = open_object(out, 0)
    assert_false(record.body.failed)
    assert_equal(record.handle, 0x30)
    out[3] = 0x80
    assert_true(open_object(out, 0).body.failed)
    assert_true(open_object([0x00, 0x80, 0x00], 0).body.failed)
    # A count of handle bits that has no end.
    assert_true(open_object([0x01, 0x00, 0x80], 0).body.failed)
    # No bytes, and more handle bits than bits.
    assert_true(open_object([0x00, 0x00, 0x00, 0x00], 0).body.failed)
    assert_true(open_object([0x01, 0x00, 0x09, 0x00], 0).body.failed)


def test_attributes_of_an_older_file() raises:
    var records: List[List[UInt8]] = [
        _layer(0x10, "0", 7),
        _block(0x20, "Part"),
        _insert(0x30, 0x10, 0x20, 0),
        _paragraph(0x31, 2.5, True),
    ]
    # A paragraph of the paper space, and leader parts there too.
    var handles: List[Int] = [0x10, 0x20, 0x30, 0x31]
    var drawing = dwg_drawing(_file(DWG_AC1027, records, handles))
    assert_equal(len(drawing.entities), 2)
    assert_equal(drawing.entities[1].anchor.value, 5)


def _bare_spline(handle: Int, points: Int) -> List[UInt8]:
    """Return a spline with no weights. It has no knots without points."""
    var body = _start(0x24, handle)
    var refs = Bits()
    _entity_head(body, refs, 2, 0, 0x10)
    body.long(1)
    body.long(0)
    body.long(0)
    body.long(1)
    body.put(0, 3)
    body.bd(0.0)
    body.bd(0.0)
    body.long(2 * points)
    body.long(points)
    body.put(0, 1)
    for index in range(2 * points):
        body.bd(Float64(index // 2))
    for index in range(points):
        body.point(Float64(index), 0.0, 0.0)
    return _record(body, Bits(), refs)


def _bare_hatch(handle: Int) -> List[UInt8]:
    """Return a hatch with a spline edge that has no weights and has the
    fit points that it was made from."""
    var body = _start(0x4E, handle)
    var refs = Bits()
    var strings = Bits()
    _entity_head(body, refs, 2, 0, 0x10)
    body.long(0)
    body.long(0)
    body.bd(0.0)
    body.bd(0.0)
    body.long(0)
    body.bd(0.0)
    body.long(0)
    body.bd(0.0)
    body.point(0.0, 0.0, 1.0)
    body.put(1, 1)
    body.put(0, 1)
    body.long(1)
    body.long(1)
    body.long(1)
    body.put(4, 8)
    body.long(1)
    body.put(0, 2)
    body.long(4)
    body.long(2)
    for index in range(4):
        body.bd(Float64(index // 2))
    for value in range(4):
        body.double(Float64(value))
    body.long(1)
    for _ in range(6):
        body.double(0.0)
    body.long(0)
    strings.text("")
    strings.text("SOLID")
    return _record(body, strings, refs)


def _bare_multileader(
    handle: Int, mode: Int, ends: Bool = False
) -> List[UInt8]:
    """Return a multileader whose branch has no end and no landing.

    Its first line has two points and its second has one. `ends` gives the
    branch an end.
    """
    var body = _start(500, handle)
    var refs = Bits()
    _entity_head(body, refs, mode, 0, 0x10)
    body.short(2)
    body.long(1)
    body.put(1 if ends else 0, 1)
    body.put(0, 1)
    if ends:
        body.point(9.0, 9.0, 0.0)
    body.long(0)
    body.long(0)
    body.bd(0.0)
    body.long(2)
    for line in range(2):
        body.long(2 - line)
        for index in range(2 - line):
            body.point(Float64(index), 1.0, 0.0)
        body.long(0)
        body.long(0)
        body.short(0)
        body.short(0)
        body.long(0)
        body.put(0, 8)
        body.long(0)
        body.bd(0.0)
        body.long(0)
    body.short(0)
    body.bd(1.0)
    body.point(0.0, 0.0, 0.0)
    for _ in range(3):
        body.bd(1.0)
    for _ in range(4):
        body.short(0)
    body.put(0, 1)
    body.put(0, 1)
    return _record(body, Bits(), refs)


def _bare_multiline(handle: Int, count: Int) -> List[UInt8]:
    """Return a multiline that has no lines."""
    var body = _start(0x2F, handle)
    var refs = Bits()
    _entity_head(body, refs, 2, 0, 0x10)
    body.bd(1.0)
    body.put(0, 8)
    body.point(0.0, 0.0, 0.0)
    body.point(0.0, 0.0, 1.0)
    body.short(0)
    body.put(0, 8)
    body.short(count)
    for _ in range(count):
        for _ in range(3):
            body.point(0.0, 0.0, 0.0)
    return _record(body, Bits(), refs)


def _bare_old_polyline(handle: Int, owned: Int) -> List[UInt8]:
    """Return a polyline with no thickness and the usual direction."""
    var body = _start(0x0F, handle)
    var refs = Bits()
    _entity_head(body, refs, 2, 0, 0x10)
    body.short(0)
    body.short(0)
    body.bd(0.0)
    body.bd(0.0)
    body.put(1, 1)
    body.bd(0.0)
    body.put(1, 1)
    body.long(1 if owned > 0 else 0)
    if owned > 0:
        refs.handle(4, owned)
    refs.handle(4, 0x7F)
    return _record(body, Bits(), refs)


def _flat_text(handle: Int, text: String, width: Float64) -> List[UInt8]:
    """Return a text that gives the width of its characters."""
    var body = _start(0x01, handle)
    var refs = Bits()
    var strings = Bits()
    _entity_head(body, refs, 2, 0, 0x10)
    body.put(0xEF, 8)
    body.double(0.0)
    body.double(0.0)
    body.put(3, 2)
    body.double(1.0)
    body.double(width)
    strings.text(text)
    return _record(body, strings, refs)


def _one_vertex(handle: Int) -> List[UInt8]:
    """Return a light polyline that has one vertex."""
    var body = _start(0x4D, handle)
    var refs = Bits()
    _entity_head(body, refs, 2, 0, 0x10)
    body.short(0)
    body.long(1)
    body.double(1.0)
    body.double(2.0)
    return _record(body, Bits(), refs)


def _anchored(handle: Int, anchor: Int) -> List[UInt8]:
    """Return a paragraph with an anchor."""
    var body = _start(0x2C, handle)
    var refs = Bits()
    var strings = Bits()
    _entity_head(body, refs, 2, 0, 0x10)
    body.point(0.0, 0.0, 0.0)
    body.point(0.0, 0.0, 1.0)
    body.point(1.0, 0.0, 0.0)
    body.bd(0.0)
    body.bd(0.0)
    body.bd(1.0)
    body.short(anchor)
    strings.text("P")
    return _record(body, strings, refs)


def _old_attribute(handle: Int, type: Int, mode: Int) -> List[UInt8]:
    """Return an attribute as a file of version `AC1027` has it."""
    var body = _start(type, handle)
    var refs = Bits()
    var strings = Bits()
    _entity_head(body, refs, mode, 0x31, 0x10)
    body.put(0xFF, 8)
    body.double(1.0)
    body.double(2.0)
    body.put(3, 2)
    body.double(0.5)
    body.put(0, 8)
    body.short(0)
    body.put(0, 8)
    body.put(0, 1)
    strings.text("36")
    strings.text("WIDTH")
    if type == 0x03:
        strings.text("Width?")
    return _record(body, strings, refs)


def _read(
    records: List[List[UInt8]], version: DwgVersion, name: String
) raises -> Drawing:
    """Return the drawing of records and one named type."""
    var handles = List[Int]()
    for index in range(len(records)):
        handles.append(open_object(records[index], 0).handle)
    var file = _file(version, records, handles)
    file.sections.append(
        DwgSection("AcDb:Classes", _classes(24, 500, 500, True, name))
    )
    return dwg_drawing(file)


def test_records_with_no_options() raises:
    var records: List[List[UInt8]] = [
        _layer(0x10, "0", 7),
        _vertex(0x11, 0x0A, 0x35, 0x10, 1.0),
        _block(0x20, "Part"),
        # A `BLOCK` entity whose name is there and is empty.
        _named_start(0x21, 0x20),
        _bare_spline(0x30, 2),
        _bare_hatch(0x31),
        _bare_multileader(0x32, 2),
        _bare_multileader(0x33, 1),
        _one_vertex(0x34),
        _bare_old_polyline(0x35, 0x11),
        _bare_old_polyline(0x36, 0),
        _flat_text(0x37, "A" + chr(0) + "B", 2.0),
        _flat_text(0x38, "C", 0.0),
        _anchored(0x39, 0),
        _anchored(0x3A, 12),
        _anchored(0x3B, 9),
        _mesh(0x3C, List[Int]()),
        _bare_multiline(0x3D, 2),
        _bare_multileader(0x3E, 2, True),
    ]
    var drawing = _read(records, DWG_AC1032, "MULTILEADER")
    assert_equal(drawing.skipped, 0)
    assert_equal(drawing.blocks[0].name, "Part")
    assert_equal(len(drawing.paper), 2)
    assert_true(drawing.paper[1].closed)
    assert_equal(len(drawing.entities), 16)
    # Each line of the last one goes on to the end of its branch.
    assert_equal(len(drawing.entities[12].points), 3)
    assert_true(drawing.entities[13].closed)
    assert_equal(len(drawing.entities[14].points), 2)
    assert_almost_equal(drawing.entities[14].points[1].x, 9.0)
    assert_true(drawing.entities[15].closed)
    assert_equal(len(drawing.entities[0].weights), 0)
    assert_equal(drawing.entities[1].loops[0], 8)
    assert_equal(len(drawing.entities[2].points), 2)
    assert_true(drawing.entities[3].closed)
    assert_equal(len(drawing.entities[4].points), 1)
    assert_equal(len(drawing.entities[5].points), 1)
    assert_equal(len(drawing.entities[6].points), 0)
    assert_equal(drawing.entities[7].text, "AB")
    assert_almost_equal(drawing.entities[7].scale.x, 2.0)
    assert_almost_equal(drawing.entities[8].scale.x, 1.0)
    assert_equal(drawing.entities[9].anchor.value, 1)
    assert_equal(drawing.entities[10].anchor.value, 1)
    assert_equal(drawing.entities[11].anchor.value, 9)


def _named_start(handle: Int, owner: Int) -> List[UInt8]:
    """Return a `BLOCK` entity that has an empty name."""
    var body = _start(0x04, handle)
    var refs = Bits()
    var strings = Bits()
    _entity_head(body, refs, 0, owner, 0x10)
    strings.text("")
    return _record(body, strings, refs)


def test_records_with_nothing_in_them() raises:
    var records: List[List[UInt8]] = [
        _layer(0x10, "0", 7),
        # Not kept: splines and multilines need points, an owner that is
        # not known, and an object that is not there.
        _bare_spline(0x30, 0),
        _fit_spline(0x31, 3, 9, 0, 0),
        _bare_multiline(0x32, 0),
        _line(0x33, 3, 0, 0x10),
        _mesh(0x34, [0x77]),
        # A mesh with no faces has nothing to draw.
        _smooth_mesh(0x35, 0, 0, False),
        # A definition in the model has no block to go to.
        _old_attribute(0x36, 0x03, 2),
    ]
    var drawing = _read(records, DWG_AC1032, "MESH")
    assert_equal(len(drawing.entities), 0)
    assert_equal(drawing.skipped, 6)
    drawing = _read(records, DWG_AC1032, "SOMETHING")
    assert_equal(drawing.skipped, 6)
    var older: List[List[UInt8]] = [
        _layer(0x10, "0", 7),
        _block(0x20, "Part"),
        _old_attribute(0x30, 0x02, 0),
        _insert_with(0x31, 0x10, 0x20, [0x30]),
        _old_attribute(0x36, 0x03, 2),
    ]
    drawing = _read(older, DWG_AC1027, "MESH")
    assert_equal(drawing.skipped, 0)
    assert_equal(drawing.entities[0].attributes[0].tag, "WIDTH")
    # A record whose own handle is zero.
    assert_true(open_object(_point(0, 0x10), 0).body.failed)


def test_sections_that_are_damaged() raises:
    var classes = _classes(24, 501, 500, True)
    for at in range(24, len(classes)):
        for bit in range(8):
            var bad = classes.copy()
            bad[at] = bad[at] ^ UInt8(1 << bit)
            _ = dwg_classes(_classed(bad))
    # A section that has its strings right after its last number.
    var data = Bits()
    var strings = Bits()
    data.short(500)
    strings.text("Name")
    data.extend(strings)
    data.le(len(strings.bits), 2)
    data.put(1, 1)
    var tight = List[UInt8](length=24, fill=0)
    var bits = 32 + len(data.bits)
    for index in range(4):
        tight.append(UInt8((bits >> (8 * index)) & 0xFF))
    tight.extend(data.bytes())
    assert_equal(len(dwg_classes(_classed(tight))), 0)
    var header = _header(24, True, 4, 0, 1.0, 0)
    var short = List[UInt8]()
    for index in range(len(header)):
        assert_true(dwg_unit(_headed(DWG_AC1032, short)) == UNITLESS)
        short.append(header[index])


def test_lineweight() raises:
    assert_true(valid_lineweight(25))
    assert_true(valid_lineweight(LAYER_WEIGHT))
    assert_false(valid_lineweight(1))
    assert_equal(lineweight_from_index(7), 25)
    assert_equal(lineweight_from_index(28), LAYER_WEIGHT)
    assert_equal(lineweight_from_index(29), LAYER_WEIGHT)
    assert_equal(lineweight_from_index(30), -2)
    assert_equal(lineweight_from_index(31), DEFAULT_WEIGHT)
    assert_equal(lineweight_from_index(40), DEFAULT_WEIGHT)
    var body = _start(0x13, 0x20)
    var refs = Bits()
    _entity_head(body, refs, 2, 0, 0x10, 7)
    body.put(1, 1)
    body.double(1.5)
    body.put(3, 2)
    body.double(4.5)
    body.double(2.5)
    body.put(0, 2)
    body.put(1, 1)
    body.put(1, 1)
    var records: List[List[UInt8]] = [
        _layer(0x10, "0", 7, 7 << 5),
        _record(body, Bits(), refs),
        _line(0x21, 2, 0, 0x10),
    ]
    var handles: List[Int] = [0x10, 0x20, 0x21]
    var drawing = dwg_drawing(_file(DWG_AC1032, records, handles))
    assert_equal(drawing.layers[0].line_weight, 25)
    assert_equal(drawing.entities[0].line_weight, 25)
    assert_equal(drawing.entities[1].line_weight, LAYER_WEIGHT)


def _r2004_pack(
    type: Int, handle: Int, mut data: Bits, mut refs: Bits
) -> List[UInt8]:
    """Return an `AC1018` record with its bit size written after the type."""
    var body = Bits()
    body.short(type)
    var mark = len(body.bits)
    body.le(0, 4)
    body.handle(0, handle)
    body.extend(data)
    var bits = len(body.bits)
    var sized = Bits()
    sized.le(bits, 4)
    for index in range(32):
        body.bits[mark + index] = sized.bits[index]
    body.extend(refs)
    var payload = body.bytes()
    var out = List[UInt8]()
    out.append(UInt8(len(payload) & 0xFF))
    out.append(UInt8(len(payload) >> 8))
    out.extend(payload^)
    return out^


def test_r2004_line() raises:
    var data = Bits()
    data.short(0)
    data.put(0, 1)
    data.put(2, 2)
    data.long(0)
    data.put(1, 1)
    data.short(0)
    data.bd(1.0)
    data.put(0, 2)
    data.put(0, 2)
    data.short(0)
    data.put(29, 8)
    data.put(1, 1)
    data.double(1.5)
    data.put(3, 2)
    data.double(4.5)
    data.double(2.5)
    data.put(0, 2)
    data.put(1, 1)
    data.put(1, 1)
    var refs = Bits()
    refs.handle(5, 0x10)
    var record = _r2004_pack(0x13, 0x20, data, refs)
    var opened = open_object(record, 0, False, True)
    assert_false(opened.body.failed)
    assert_equal(opened.type, 0x13)
    assert_equal(opened.handle, 0x20)
    var records: List[List[UInt8]] = [
        _r2004_layer(0x10, "Walls", 3),
        record.copy(),
    ]
    var handles: List[Int] = [0x10, 0x20]
    var drawing = dwg_drawing(_file(DWG_AC1018, records, handles))
    assert_equal(drawing.layers[1].name, "Walls")
    assert_equal(len(drawing.entities), 1)
    assert_true(drawing.entities[0].kind == LINE_ENTITY)
    assert_almost_equal(drawing.entities[0].points[0].x, 1.5)
    assert_almost_equal(drawing.entities[0].points[1].x, 4.5)
    assert_almost_equal(drawing.entities[0].points[1].y, 2.5)


def _r2004_layer(handle: Int, name: String, color: Int) -> List[UInt8]:
    var data = Bits()
    data.short(0)
    data.long(0)
    data.put(1, 1)
    data.short(0)
    var bytes = name.as_bytes()
    data.short(len(bytes))
    for byte in bytes:
        data.put(Int(byte), 8)
    data.short(0)
    data.short(color)
    data.long(0)
    var refs = Bits()
    refs.handle(4, 1)
    refs.handle(5, 0)
    refs.handle(5, 0)
    refs.handle(5, 0x0F)
    return _r2004_pack(0x33, handle, data, refs)


def test_r2000_line() raises:
    var data = Bits()
    data.short(0)
    data.put(0, 1)
    data.put(2, 2)
    data.long(0)
    data.put(1, 1)
    data.short(0)
    data.bd(1.0)
    data.put(0, 2)
    data.put(0, 2)
    data.short(0)
    data.put(29, 8)
    data.put(1, 1)
    data.double(1.5)
    data.put(3, 2)
    data.double(4.5)
    data.double(2.5)
    data.put(0, 2)
    data.put(1, 1)
    data.put(1, 1)
    var refs = Bits()
    refs.handle(5, 0)
    refs.handle(5, 0x10)
    var record = _r2004_pack(0x13, 0x20, data, refs)
    var layer = Bits()
    layer.short(0)
    layer.long(0)
    layer.short(0)
    var bytes = String("Walls").as_bytes()
    layer.short(len(bytes))
    for byte in bytes:
        layer.put(Int(byte), 8)
    layer.short(0)
    layer.short(3)
    var layer_refs = Bits()
    layer_refs.handle(4, 1)
    layer_refs.handle(5, 0)
    layer_refs.handle(5, 0)
    layer_refs.handle(5, 0x0F)
    var records: List[List[UInt8]] = [
        _r2004_pack(0x33, 0x10, layer, layer_refs),
        record.copy(),
    ]
    var handles: List[Int] = [0x10, 0x20]
    var drawing = dwg_drawing(_file(DWG_AC1015, records, handles))
    assert_equal(drawing.layers[1].name, "Walls")
    assert_equal(drawing.layers[1].color, 3)
    assert_equal(len(drawing.entities), 1)
    assert_true(drawing.entities[0].kind == LINE_ENTITY)
    assert_almost_equal(drawing.entities[0].points[0].x, 1.5)
    assert_almost_equal(drawing.entities[0].points[1].x, 4.5)


def _r14_pack(
    type: Int, handle: Int, mut data: Bits, mut refs: Bits
) -> List[UInt8]:
    """Return an `AC1014` record whose bit size follows the common data."""
    var body = Bits()
    body.short(type)
    body.handle(0, handle)
    body.extend(data)
    body.extend(refs)
    var payload = body.bytes()
    var out = List[UInt8]()
    out.append(UInt8(len(payload) & 0xFF))
    out.append(UInt8(len(payload) >> 8))
    out.extend(payload^)
    return out^


def test_r14_line() raises:
    var data = Bits()
    data.short(0)
    data.put(0, 1)
    var mark = len(data.bits)
    data.le(0, 4)
    data.put(2, 2)
    data.long(0)
    data.put(1, 1)
    data.put(1, 1)
    data.short(7)
    data.bd(1.0)
    data.short(0)
    data.point(1.5, 0.0, 0.0)
    data.point(4.5, 2.5, 0.0)
    data.bd(0.0)
    data.point(0.0, 0.0, 1.0)
    var prefix = Bits()
    prefix.short(0x13)
    prefix.handle(0, 0x20)
    var bits = len(prefix.bits) + len(data.bits)
    var sized = Bits()
    sized.le(bits, 4)
    for index in range(32):
        data.bits[mark + index] = sized.bits[index]
    var refs = Bits()
    refs.handle(5, 0)
    refs.handle(5, 0x10)
    var layer = Bits()
    layer.short(0)
    var layer_mark = len(layer.bits)
    layer.le(0, 4)
    layer.long(0)
    var bytes = String("Walls").as_bytes()
    layer.short(len(bytes))
    for byte in bytes:
        layer.put(Int(byte), 8)
    layer.put(0, 1)
    layer.short(0)
    layer.put(0, 1)
    layer.put(0, 1)
    layer.put(1, 1)
    layer.put(0, 1)
    layer.put(0, 1)
    layer.short(3)
    var layer_prefix = Bits()
    layer_prefix.short(0x33)
    layer_prefix.handle(0, 0x10)
    var layer_bits = len(layer_prefix.bits) + len(layer.bits)
    var layer_sized = Bits()
    layer_sized.le(layer_bits, 4)
    for index in range(32):
        layer.bits[layer_mark + index] = layer_sized.bits[index]
    var layer_refs = Bits()
    layer_refs.handle(4, 1)
    layer_refs.handle(5, 0)
    layer_refs.handle(5, 0)
    layer_refs.handle(5, 0x0F)
    var records: List[List[UInt8]] = [
        _r14_pack(0x33, 0x10, layer, layer_refs),
        _r14_pack(0x13, 0x20, data, refs),
    ]
    var handles: List[Int] = [0x10, 0x20]
    var drawing = dwg_drawing(_file(DWG_AC1014, records, handles))
    var older = dwg_drawing(_file(DWG_AC1012, records, handles))
    assert_equal(older.layers[1].name, "Walls")
    assert_equal(len(older.entities), 1)
    assert_almost_equal(older.entities[0].points[1].x, 4.5)
    assert_equal(drawing.layers[1].name, "Walls")
    assert_equal(drawing.layers[1].color, 3)
    assert_equal(len(drawing.entities), 1)
    assert_true(drawing.entities[0].kind == LINE_ENTITY)
    assert_almost_equal(drawing.entities[0].points[0].x, 1.5)
    assert_almost_equal(drawing.entities[0].points[1].y, 2.5)
    var circle = Bits()
    circle.short(0)
    circle.put(0, 1)
    var circle_mark = len(circle.bits)
    circle.le(0, 4)
    circle.put(2, 2)
    circle.long(0)
    circle.put(1, 1)
    circle.put(1, 1)
    circle.short(7)
    circle.bd(1.0)
    circle.short(0)
    circle.point(2.0, 3.0, 0.0)
    circle.bd(1.25)
    circle.bd(0.0)
    circle.point(0.0, 0.0, 1.0)
    var circle_prefix = Bits()
    circle_prefix.short(0x12)
    circle_prefix.handle(0, 0x21)
    var circle_bits = len(circle_prefix.bits) + len(circle.bits)
    var circle_sized = Bits()
    circle_sized.le(circle_bits, 4)
    for index in range(32):
        circle.bits[circle_mark + index] = circle_sized.bits[index]
    var circle_refs = Bits()
    circle_refs.handle(5, 0)
    circle_refs.handle(5, 0x10)
    var more: List[List[UInt8]] = [
        _r14_pack(0x33, 0x10, layer, layer_refs),
        _r14_pack(0x12, 0x21, circle, circle_refs),
    ]
    var circle_handles: List[Int] = [0x10, 0x21]
    var circles = dwg_drawing(_file(DWG_AC1014, more, circle_handles))
    assert_equal(len(circles.entities), 1)
    assert_true(circles.entities[0].kind == CIRCLE_ENTITY)
    assert_almost_equal(circles.entities[0].radius, 1.25)
    assert_almost_equal(circles.entities[0].points[0].x, 2.0)


def _r14_head(mut data: Bits, mode: Int = 2) -> Int:
    """Append the common part of an `AC1014` entity and return the size mark."""
    data.short(0)
    data.put(0, 1)
    var mark = len(data.bits)
    data.le(0, 4)
    data.put(mode, 2)
    data.long(0)
    data.put(1, 1)
    data.put(1, 1)
    data.short(7)
    data.bd(1.0)
    data.short(0)
    return mark


def _r14_ready(mut data: Bits, type: Int, handle: Int, mark: Int):
    """Write the bit size of an `AC1014` entity into its common part."""
    var prefix = Bits()
    prefix.short(type)
    prefix.handle(0, handle)
    var bits = len(prefix.bits) + len(data.bits)
    var sized = Bits()
    sized.le(bits, 4)
    for index in range(32):
        data.bits[mark + index] = sized.bits[index]


def _r14_layer() -> List[UInt8]:
    """Return the `Walls` layer of an `AC1014` file."""
    var layer = Bits()
    layer.short(0)
    var layer_mark = len(layer.bits)
    layer.le(0, 4)
    layer.long(0)
    var bytes = String("Walls").as_bytes()
    layer.short(len(bytes))
    for byte in bytes:
        layer.put(Int(byte), 8)
    layer.put(0, 1)
    layer.short(0)
    layer.put(0, 1)
    layer.put(0, 1)
    layer.put(1, 1)
    layer.put(0, 1)
    layer.put(0, 1)
    layer.short(3)
    _r14_ready(layer, 0x33, 0x10, layer_mark)
    var layer_refs = Bits()
    layer_refs.handle(4, 1)
    layer_refs.handle(5, 0)
    layer_refs.handle(5, 0)
    layer_refs.handle(5, 0x0F)
    return _r14_pack(0x33, 0x10, layer, layer_refs)


def _r14_refs() -> Bits:
    var refs = Bits()
    refs.handle(5, 0)
    refs.handle(5, 0x10)
    return refs^


def test_r14_shapes() raises:
    var layer = _r14_layer()
    var solid = Bits()
    var solid_mark = _r14_head(solid)
    solid.bd(0.0)
    solid.bd(3.0)
    solid.double(0.0)
    solid.double(0.0)
    solid.double(2.0)
    solid.double(0.0)
    solid.double(2.0)
    solid.double(1.0)
    solid.double(0.0)
    solid.double(1.0)
    solid.point(0.0, 0.0, 1.0)
    _r14_ready(solid, 0x1F, 0x21, solid_mark)
    var face = Bits()
    var face_mark = _r14_head(face)
    face.point(1.0, 1.0, 0.0)
    face.point(5.0, 1.0, 0.0)
    face.point(5.0, 4.0, 0.0)
    face.point(1.0, 4.0, 0.0)
    face.short(0)
    _r14_ready(face, 0x1C, 0x22, face_mark)
    var poly = Bits()
    var poly_mark = _r14_head(poly)
    poly.short(8)
    poly.bd(6.0)
    poly.long(2)
    poly.double(1.0)
    poly.double(2.0)
    poly.double(4.0)
    poly.double(5.0)
    _r14_ready(poly, 0x4D, 0x23, poly_mark)
    var text = Bits()
    var text_mark = _r14_head(text)
    text.bd(0.0)
    text.double(10.0)
    text.double(20.0)
    text.double(10.0)
    text.double(20.0)
    text.point(0.0, 0.0, 1.0)
    text.bd(0.0)
    text.bd(0.0)
    text.bd(0.0)
    text.bd(2.5)
    text.bd(1.0)
    text.plain("Room")
    text.short(0)
    text.short(0)
    text.short(0)
    _r14_ready(text, 0x01, 0x24, text_mark)
    var note = Bits()
    var note_mark = _r14_head(note)
    note.point(3.0, 4.0, 0.0)
    note.point(0.0, 0.0, 1.0)
    note.point(1.0, 0.0, 0.0)
    note.bd(40.0)
    note.bd(2.5)
    note.short(5)
    note.short(1)
    note.bd(2.5)
    note.bd(8.0)
    note.plain("Note")
    _r14_ready(note, 0x2C, 0x25, note_mark)
    var hatch = Bits()
    var hatch_mark = _r14_head(hatch)
    hatch.bd(0.0)
    hatch.point(0.0, 0.0, 1.0)
    hatch.plain("SOLID")
    hatch.put(1, 1)
    hatch.put(0, 1)
    hatch.long(1)
    hatch.long(2)
    hatch.put(0, 1)
    hatch.put(1, 1)
    hatch.long(3)
    hatch.double(0.0)
    hatch.double(0.0)
    hatch.double(4.0)
    hatch.double(0.0)
    hatch.double(4.0)
    hatch.double(3.0)
    hatch.long(0)
    _r14_ready(hatch, 0x4E, 0x26, hatch_mark)
    var point = Bits()
    var point_mark = _r14_head(point)
    point.point(7.0, 8.0, 0.0)
    point.bd(0.0)
    point.point(0.0, 1.0, 0.0)
    point.bd(0.0)
    _r14_ready(point, 0x1B, 0x27, point_mark)
    var window = Bits()
    var window_mark = _r14_head(window, 1)
    window.point(1.0, 2.0, 0.0)
    window.bd(4.0)
    window.bd(3.0)
    _r14_ready(window, 0x22, 0x28, window_mark)
    var arc = Bits()
    var arc_mark = _r14_head(arc)
    arc.point(0.0, 0.0, 0.0)
    arc.bd(2.0)
    arc.bd(0.0)
    arc.point(0.0, 0.0, 1.0)
    arc.bd(0.0)
    arc.bd(0.5 * pi)
    _r14_ready(arc, 0x11, 0x29, arc_mark)
    var solid_refs = _r14_refs()
    var face_refs = _r14_refs()
    var poly_refs = _r14_refs()
    var text_refs = _r14_refs()
    var note_refs = _r14_refs()
    var hatch_refs = _r14_refs()
    var point_refs = _r14_refs()
    var window_refs = _r14_refs()
    var arc_refs = _r14_refs()
    var records: List[List[UInt8]] = [
        layer.copy(),
        _r14_pack(0x1F, 0x21, solid, solid_refs),
        _r14_pack(0x1C, 0x22, face, face_refs),
        _r14_pack(0x4D, 0x23, poly, poly_refs),
        _r14_pack(0x01, 0x24, text, text_refs),
        _r14_pack(0x2C, 0x25, note, note_refs),
        _r14_pack(0x4E, 0x26, hatch, hatch_refs),
        _r14_pack(0x1B, 0x27, point, point_refs),
        _r14_pack(0x22, 0x28, window, window_refs),
        _r14_pack(0x11, 0x29, arc, arc_refs),
    ]
    var handles: List[Int] = [
        0x10,
        0x21,
        0x22,
        0x23,
        0x24,
        0x25,
        0x26,
        0x27,
        0x28,
        0x29,
    ]
    var drawing = dwg_drawing(_file(DWG_AC1014, records, handles))
    assert_equal(drawing.skipped, 0)
    assert_equal(len(drawing.entities), 8)
    assert_true(drawing.entities[0].kind == POLYLINE_ENTITY)
    assert_almost_equal(drawing.entities[0].points[2].x, 0.0)
    assert_almost_equal(drawing.entities[0].points[3].x, 2.0)
    assert_almost_equal(drawing.entities[0].points[0].z, 3.0)
    assert_true(drawing.entities[1].kind == POLYLINE_ENTITY)
    assert_almost_equal(drawing.entities[1].points[1].x, 5.0)
    assert_true(drawing.entities[2].kind == POLYLINE_ENTITY)
    assert_almost_equal(drawing.entities[2].points[1].x, 4.0)
    assert_almost_equal(drawing.entities[2].points[0].z, 6.0)
    assert_true(drawing.entities[3].kind == TEXT_ENTITY)
    assert_equal(drawing.entities[3].text, "Room")
    assert_almost_equal(drawing.entities[3].radius, 2.5)
    assert_true(drawing.entities[4].kind == TEXT_ENTITY)
    assert_equal(drawing.entities[4].text, "Note")
    assert_almost_equal(drawing.entities[4].radius, 2.5)
    assert_true(drawing.entities[5].kind == HATCH_ENTITY)
    assert_equal(drawing.entities[5].text, "SOLID")
    assert_true(drawing.entities[6].kind == POINT_ENTITY)
    assert_almost_equal(drawing.entities[6].points[0].x, 7.0)
    assert_almost_equal(drawing.entities[6].extrusion.y, 1.0)
    assert_true(drawing.entities[7].kind == ARC_ENTITY)
    assert_almost_equal(drawing.entities[7].radius, 2.0)
    assert_equal(len(drawing.paper), 0)
    assert_equal(len(drawing.viewports), 1)
    assert_almost_equal(drawing.viewports[0].width, 4.0)
    assert_almost_equal(drawing.viewports[0].height, 3.0)


def _r2000_head(mut data: Bits, linked: Bool = False):
    """Append the common part of an `AC1015` entity."""
    data.short(0)
    data.put(0, 1)
    data.put(2, 2)
    data.long(0)
    data.put(0 if linked else 1, 1)
    data.short(0)
    data.bd(1.0)
    data.put(0, 2)
    data.put(0, 2)
    data.short(0)
    data.put(29, 8)


def test_r2000_polyface() raises:
    # AC1015 stores a first/last pair, not a list of owned handles.
    var layer = Bits()
    layer.short(0)
    layer.long(0)
    layer.short(0)
    layer.plain("Walls")
    layer.short(0)
    layer.short(3)
    var layer_refs = Bits()
    layer_refs.handle(4, 1)
    layer_refs.handle(5, 0)
    layer_refs.handle(5, 0)
    layer_refs.handle(5, 0x0F)
    var records = List[List[UInt8]]()
    records.append(_r2004_pack(0x33, 0x10, layer, layer_refs))
    var body = Bits()
    _r2000_head(body)
    body.short(3)
    body.short(1)
    var refs = Bits()
    refs.handle(5, 0)
    refs.handle(5, 0x10)
    refs.handle(4, 0x30)
    refs.handle(4, 0x33)
    refs.handle(3, 0x34)
    records.append(_r2004_pack(0x1D, 0x20, body, refs))
    for i in range(4):
        var child = Bits()
        _r2000_head(child, True)
        if i < 3:
            child.put(192, 8)
            child.point(Float64(i), Float64(i % 2), 0.0)
        else:
            child.short(1)
            child.short(65534)
            child.short(3)
            child.short(0)
        var links = Bits()
        links.handle(5, 0)
        links.handle(5, 0x10)
        links.handle(4, 0 if i == 0 else 0x30 + i - 1)
        links.handle(4, 0 if i == 3 else 0x30 + i + 1)
        records.append(
            _r2004_pack(0x0D if i < 3 else 0x0E, 0x30 + i, child, links)
        )
    var handles: List[Int] = [0x10, 0x20, 0x30, 0x31, 0x32, 0x33]
    var drawing = dwg_drawing(_file(DWG_AC1015, records, handles))
    assert_equal(drawing.skipped, 0)
    assert_equal(len(drawing.entities), 1)
    assert_true(drawing.entities[0].mesh.value().polyface)
    assert_equal(drawing.entities[0].hidden, 2)
    assert_almost_equal(drawing.entities[0].points[2].x, 2.0)


def test_r2000_shapes() raises:
    var layer = Bits()
    layer.short(0)
    layer.long(0)
    layer.short(0)
    var bytes = String("Walls").as_bytes()
    layer.short(len(bytes))
    for byte in bytes:
        layer.put(Int(byte), 8)
    layer.short(0)
    layer.short(3)
    var layer_refs = Bits()
    layer_refs.handle(4, 1)
    layer_refs.handle(5, 0)
    layer_refs.handle(5, 0)
    layer_refs.handle(5, 0x0F)
    var note = Bits()
    _r2000_head(note)
    note.point(3.0, 4.0, 0.0)
    note.point(0.0, 0.0, 1.0)
    note.point(1.0, 0.0, 0.0)
    note.bd(40.0)
    note.bd(2.5)
    note.short(5)
    note.short(1)
    note.bd(2.5)
    note.bd(8.0)
    note.plain("Note")
    var note_refs = Bits()
    note_refs.handle(5, 0)
    note_refs.handle(5, 0x10)
    var hatch = Bits()
    _r2000_head(hatch)
    hatch.bd(0.0)
    hatch.point(0.0, 0.0, 1.0)
    hatch.plain("SOLID")
    hatch.put(1, 1)
    hatch.put(0, 1)
    hatch.long(1)
    hatch.long(2)
    hatch.put(0, 1)
    hatch.put(1, 1)
    hatch.long(3)
    hatch.double(0.0)
    hatch.double(0.0)
    hatch.double(4.0)
    hatch.double(0.0)
    hatch.double(4.0)
    hatch.double(3.0)
    hatch.long(0)
    var hatch_refs = Bits()
    hatch_refs.handle(5, 0)
    hatch_refs.handle(5, 0x10)
    var records: List[List[UInt8]] = [
        _r2004_pack(0x33, 0x10, layer, layer_refs),
        _r2004_pack(0x2C, 0x21, note, note_refs),
        _r2004_pack(0x4E, 0x22, hatch, hatch_refs),
    ]
    var handles: List[Int] = [0x10, 0x21, 0x22]
    var drawing = dwg_drawing(_file(DWG_AC1015, records, handles))
    assert_equal(drawing.skipped, 0)
    assert_equal(len(drawing.entities), 2)
    assert_true(drawing.entities[0].kind == TEXT_ENTITY)
    assert_equal(drawing.entities[0].text, "Note")
    assert_almost_equal(drawing.entities[0].radius, 2.5)
    assert_true(drawing.entities[1].kind == HATCH_ENTITY)
    assert_equal(drawing.entities[1].text, "SOLID")
    assert_equal(len(drawing.entities[1].points), 3)


def test_r2004_note() raises:
    var layer = _r2004_layer(0x10, "Walls", 3)
    var note = Bits()
    note.short(0)
    note.put(0, 1)
    note.put(2, 2)
    note.long(0)
    note.put(1, 1)
    note.short(0)
    note.bd(1.0)
    note.put(0, 2)
    note.put(0, 2)
    note.short(0)
    note.put(29, 8)
    note.point(3.0, 4.0, 0.0)
    note.point(0.0, 0.0, 1.0)
    note.point(1.0, 0.0, 0.0)
    note.bd(40.0)
    note.bd(2.5)
    note.short(5)
    note.short(1)
    note.bd(2.5)
    note.bd(8.0)
    note.plain("Note")
    var refs = Bits()
    refs.handle(5, 0x10)
    var records: List[List[UInt8]] = [
        layer^,
        _r2004_pack(0x2C, 0x21, note, refs),
    ]
    var handles: List[Int] = [0x10, 0x21]
    var drawing = dwg_drawing(_file(DWG_AC1018, records, handles))
    assert_equal(drawing.skipped, 0)
    assert_equal(len(drawing.entities), 1)
    assert_equal(drawing.entities[0].text, "Note")
    assert_almost_equal(drawing.entities[0].radius, 2.5)


def _r14_text(mut data: Bits, value: String):
    """Append the text fields of an `AC1014` text."""
    data.bd(0.0)
    data.double(1.0)
    data.double(2.0)
    data.double(1.0)
    data.double(2.0)
    data.point(0.0, 0.0, 1.0)
    data.bd(0.0)
    data.bd(0.0)
    data.bd(0.0)
    data.bd(0.5)
    data.bd(1.0)
    data.plain(value)
    data.short(0)
    data.short(0)
    data.short(0)


def _r14_block(handle: Int, name: String) -> List[UInt8]:
    """Return a block header of an `AC1014` file."""
    var body = Bits()
    body.short(0)
    var mark = len(body.bits)
    body.le(0, 4)
    body.long(0)
    body.plain(name)
    body.put(0, 1)
    body.short(0)
    body.put(0, 1)
    body.put(0, 4)
    body.point(1.0, 2.0, 0.0)
    body.plain("")
    _r14_ready(body, 0x31, handle, mark)
    var refs = Bits()
    refs.handle(4, 1)
    refs.handle(5, 0)
    return _r14_pack(0x31, handle, body, refs)


def test_r14_attributes() raises:
    var definition = Bits()
    var definition_mark = _r14_head(definition, 0)
    _r14_text(definition, "36")
    definition.plain("KIND")
    definition.short(0)
    definition.put(2, 8)
    definition.plain("Width?")
    _r14_ready(definition, 0x03, 0x22, definition_mark)
    var definition_refs = Bits()
    definition_refs.handle(4, 0x20)
    definition_refs.handle(5, 0)
    definition_refs.handle(5, 0x10)
    var insert = Bits()
    var insert_mark = _r14_head(insert)
    insert.point(5.0, 6.0, 0.0)
    insert.bd(1.0)
    insert.bd(1.0)
    insert.bd(1.0)
    insert.bd(0.0)
    insert.point(0.0, 0.0, 1.0)
    insert.put(1, 1)
    _r14_ready(insert, 0x07, 0x30, insert_mark)
    var insert_refs = Bits()
    insert_refs.handle(5, 0)
    insert_refs.handle(5, 0x10)
    insert_refs.handle(5, 0x20)
    insert_refs.handle(4, 0x31)
    insert_refs.handle(4, 0x31)
    insert_refs.handle(3, 0x32)
    var attribute = Bits()
    var attribute_mark = _r14_head(attribute, 0)
    _r14_text(attribute, "36")
    attribute.plain("WIDTH")
    attribute.short(0)
    attribute.put(0, 8)
    _r14_ready(attribute, 0x02, 0x31, attribute_mark)
    var attribute_refs = Bits()
    attribute_refs.handle(4, 0x30)
    attribute_refs.handle(5, 0)
    attribute_refs.handle(5, 0x10)
    var layer = _r14_layer()
    var block = _r14_block(0x20, "Door")
    var records: List[List[UInt8]] = [
        layer^,
        block^,
        _r14_pack(0x03, 0x22, definition, definition_refs),
        _r14_pack(0x07, 0x30, insert, insert_refs),
        _r14_pack(0x02, 0x31, attribute, attribute_refs),
    ]
    var handles: List[Int] = [0x10, 0x20, 0x22, 0x30, 0x31]
    var drawing = dwg_drawing(_file(DWG_AC1014, records, handles))
    assert_equal(drawing.skipped, 0)
    assert_equal(drawing.blocks[0].name, "Door")
    assert_almost_equal(drawing.blocks[0].base.y, 2.0)
    assert_equal(len(drawing.blocks[0].definitions), 1)
    assert_equal(drawing.blocks[0].definitions[0].tag, "KIND")
    assert_equal(drawing.blocks[0].definitions[0].value, "36")
    assert_equal(drawing.blocks[0].definitions[0].prompt, "Width?")
    assert_true(drawing.blocks[0].definitions[0].constant)
    assert_equal(len(drawing.entities), 1)
    assert_true(drawing.entities[0].kind == INSERT_ENTITY)
    assert_equal(len(drawing.entities[0].attributes), 1)
    assert_equal(drawing.entities[0].attributes[0].tag, "WIDTH")
    assert_equal(drawing.entities[0].attributes[0].value, "36")


def _r2000_block(handle: Int, name: String) -> List[UInt8]:
    """Return a block header of an `AC1015` file."""
    var body = Bits()
    body.short(0)
    body.long(0)
    body.short(0)
    body.plain(name)
    body.put(0, 1)
    body.short(0)
    body.put(0, 1)
    body.put(0, 4)
    body.put(1, 1)
    body.point(1.0, 2.0, 0.0)
    body.plain("")
    var refs = Bits()
    refs.handle(4, 1)
    refs.handle(5, 0)
    refs.handle(5, 0)
    return _r2004_pack(0x31, handle, body, refs)


def test_r2000_block() raises:
    var layer = Bits()
    layer.short(0)
    layer.long(0)
    layer.short(0)
    var bytes = String("Walls").as_bytes()
    layer.short(len(bytes))
    for byte in bytes:
        layer.put(Int(byte), 8)
    layer.short(0)
    layer.short(3)
    var layer_refs = Bits()
    layer_refs.handle(4, 1)
    layer_refs.handle(5, 0)
    layer_refs.handle(5, 0)
    layer_refs.handle(5, 0x0F)
    var records: List[List[UInt8]] = [
        _r2004_pack(0x33, 0x10, layer, layer_refs),
        _r2000_block(0x20, "Door"),
    ]
    var handles: List[Int] = [0x10, 0x20]
    var drawing = dwg_drawing(_file(DWG_AC1015, records, handles))
    assert_equal(len(drawing.blocks), 1)
    assert_equal(drawing.blocks[0].name, "Door")
    assert_almost_equal(drawing.blocks[0].base.x, 1.0)
    assert_almost_equal(drawing.blocks[0].base.y, 2.0)


def _plain_text(mut data: Bits, value: String):
    """Append the packed text fields of a version after `AC1014`."""
    data.put(0xFF, 8)
    data.double(1.0)
    data.double(2.0)
    data.put(1, 1)
    data.put(1, 1)
    data.double(0.5)
    data.plain(value)


def _r2004_block(handle: Int, name: String) -> List[UInt8]:
    """Return a block header of an `AC1018` file."""
    var body = Bits()
    body.short(0)
    body.long(0)
    body.put(1, 1)
    body.short(0)
    body.plain(name)
    body.put(0, 1)
    body.short(0)
    body.put(0, 1)
    body.put(0, 4)
    body.put(1, 1)
    body.long(1)
    body.point(1.0, 2.0, 0.0)
    body.plain("")
    var refs = Bits()
    refs.handle(4, 1)
    refs.handle(5, 0)
    refs.handle(5, 0)
    return _r2004_pack(0x31, handle, body, refs)


def test_r2000_attributes() raises:
    var layer = Bits()
    layer.short(0)
    layer.long(0)
    layer.short(0)
    var bytes = String("Walls").as_bytes()
    layer.short(len(bytes))
    for byte in bytes:
        layer.put(Int(byte), 8)
    layer.short(0)
    layer.short(3)
    var layer_refs = Bits()
    layer_refs.handle(4, 1)
    layer_refs.handle(5, 0)
    layer_refs.handle(5, 0)
    layer_refs.handle(5, 0x0F)
    var definition = Bits()
    definition.short(0)
    definition.put(0, 1)
    definition.put(0, 2)
    definition.long(0)
    definition.put(1, 1)
    definition.short(0)
    definition.bd(1.0)
    definition.put(0, 2)
    definition.put(0, 2)
    definition.short(0)
    definition.put(29, 8)
    _plain_text(definition, "36")
    definition.plain("KIND")
    definition.short(0)
    definition.put(2, 8)
    definition.plain("Width?")
    var definition_refs = Bits()
    definition_refs.handle(4, 0x20)
    definition_refs.handle(5, 0)
    definition_refs.handle(5, 0x10)
    var records: List[List[UInt8]] = [
        _r2004_pack(0x33, 0x10, layer, layer_refs),
        _r2000_block(0x20, "Door"),
        _r2004_pack(0x03, 0x22, definition, definition_refs),
    ]
    var handles: List[Int] = [0x10, 0x20, 0x22]
    var drawing = dwg_drawing(_file(DWG_AC1015, records, handles))
    assert_equal(drawing.skipped, 0)
    assert_equal(len(drawing.blocks[0].definitions), 1)
    assert_equal(drawing.blocks[0].definitions[0].tag, "KIND")
    assert_equal(drawing.blocks[0].definitions[0].value, "36")
    assert_equal(drawing.blocks[0].definitions[0].prompt, "Width?")
    assert_true(drawing.blocks[0].definitions[0].constant)


def _embedded_head(mut body: Bits, mut refs: Bits, layer: Int):
    """Append the common part of an embedded entity, from its mode."""
    body.put(2, 2)
    body.long(0)
    body.put(1, 1)
    body.put(0, 1)
    body.short(0)
    body.bd(1.0)
    body.put(0, 2)
    body.put(0, 2)
    body.put(0, 2)
    body.put(0, 8)
    body.put(0, 3)
    body.short(0)
    body.put(29, 8)
    refs.handle(5, layer)


def _paragraph_attribute(
    handle: Int,
    type: Int,
    owner: Int,
    layer: Int,
    tag: String,
    text: String,
    kind: Int = 0,
) -> List[UInt8]:
    """Return an `AC1032` attribute whose text is a paragraph.

    Kind 1 has a background. Kind 2 is annotative. Kind 3 has static
    columns. Kind 4 has dynamic columns. Kind 5 has annotative bytes.
    Kind 6 ends after its kind. Kind 7 ends in its paragraph. Kind 8
    has no tag.
    """
    var body = _start(type, handle)
    var refs = Bits()
    var strings = Bits()
    _entity_head(body, refs, 0, owner, layer)
    body.put(0xFF, 8)
    body.double(1.0)
    body.double(2.0)
    body.put(1, 1)
    body.put(1, 1)
    body.double(0.5)
    body.put(0, 8)
    body.put(4 if type == 0x03 else 2, 8)
    if kind == 6:
        return _record(body, strings, refs)
    _embedded_head(body, refs, layer)
    body.point(3.0, 4.0, 0.0)
    body.point(0.0, 0.0, 1.0)
    body.point(1.0, 0.0, 0.0)
    body.bd(10.0)
    body.bd(4.0)
    body.bd(0.5)
    body.short(1)
    strings.text("")
    strings.text(text)
    if kind == 7:
        return _record(body, strings, refs)
    body.short(1)
    body.bd(2.0)
    body.bd(8.0)
    body.short(1)
    body.bd(1.0)
    body.put(0, 1)
    if kind == 1:
        body.long(1)
        body.long(1)
        body.short(0)
        body.long(0)
        body.put(0, 8)
        body.long(0)
    else:
        body.long(0)
    if kind == 2:
        body.put(0, 1)
    else:
        body.put(1, 1)
        body.short(0)
        body.put(1, 1)
        refs.handle(5, 0)
        body.long(1)
        body.point(1.0, 0.0, 0.0)
        body.point(3.0, 4.0, 0.0)
        body.bd(10.0)
        body.bd(4.0)
        body.bd(8.0)
        body.bd(2.0)
    if kind == 3 or kind == 4 or kind == 9:
        body.short(2 if kind == 4 or kind == 9 else 1)
        body.long(100000 if kind == 9 else 1)
        body.bd(5.0)
        body.bd(1.0)
        body.put(0 if kind == 4 or kind == 9 else 1, 1)
        body.put(0, 1)
        if kind == 4:
            body.bd(4.0)
    else:
        body.short(0)
    refs.handle(5, 0)
    if kind == 5:
        body.short(2)
        body.put(1, 8)
        body.put(2, 8)
        refs.handle(5, 0)
        body.short(0)
    else:
        body.short(0)
    strings.text("" if kind == 8 else tag)
    body.short(0)
    body.put(2 if type == 0x03 else 0, 8)
    body.put(0, 1)
    if type == 0x03:
        strings.text("Width?")
    return _record(body, strings, refs)


def test_paragraph_attributes() raises:
    var records: List[List[UInt8]] = [
        _layer(0x10, "0", 7),
        _block(0x20, "Door"),
        _paragraph_attribute(
            0x30, 0x03, 0x20, 0x10, "NOTE", "{\\fArial;Up}\\PDown"
        ),
        _paragraph_attribute(0x31, 0x02, 0x33, 0x10, "NOTE", "Line one", 1),
        _insert_with(0x33, 0x10, 0x20, [0x31]),
        _paragraph_attribute(0x34, 0x03, 0x20, 0x10, "BACK", "Fill", 1),
        _paragraph_attribute(0x35, 0x03, 0x20, 0x10, "ANNO", "Mark", 2),
        _paragraph_attribute(0x36, 0x03, 0x20, 0x10, "COLS", "Wide", 3),
        _paragraph_attribute(0x37, 0x03, 0x20, 0x10, "DYN", "Tall", 4),
        _paragraph_attribute(0x38, 0x03, 0x20, 0x10, "DATA", "Bytes", 5),
        _paragraph_attribute(0x39, 0x03, 0x20, 0x10, "CUT", "Gone", 6),
        _paragraph_attribute(0x3A, 0x03, 0x20, 0x10, "CUT", "Gone", 7),
        _paragraph_attribute(0x3B, 0x03, 0x20, 0x10, "", "Gone", 8),
        _paragraph_attribute(0x3C, 0x03, 0x20, 0x10, "WIDE", "Gone", 9),
    ]
    var handles = List[Int]()
    for index in range(len(records)):
        handles.append(open_object(records[index], 0).handle)
    var drawing = dwg_drawing(_file(DWG_AC1032, records, handles))
    assert_true(drawing.skipped >= 3)
    assert_equal(len(drawing.blocks[0].definitions), 6)
    assert_equal(drawing.blocks[0].definitions[0].tag, "NOTE")
    assert_equal(drawing.blocks[0].definitions[0].value, "Up\nDown")
    assert_equal(drawing.blocks[0].definitions[0].prompt, "Width?")
    assert_true(drawing.blocks[0].definitions[0].constant)
    assert_equal(drawing.blocks[0].definitions[1].tag, "BACK")
    assert_equal(drawing.blocks[0].definitions[5].value, "Bytes")
    assert_equal(len(drawing.entities), 1)
    assert_equal(len(drawing.entities[0].attributes), 1)
    assert_equal(drawing.entities[0].attributes[0].tag, "NOTE")
    assert_equal(drawing.entities[0].attributes[0].value, "Line one")
    assert_almost_equal(drawing.entities[0].attributes[0].height, 0.5)


def _image_record(handle: Int, kind: Int) -> List[UInt8]:
    """Return an image. Kind 1 is a rectangle. Kind 2 is a polygon."""
    var body = _start(500, handle)
    var refs = Bits()
    _entity_head(body, refs, 2, 0, 0x10)
    body.long(0)
    body.point(0.0, 15.0, 0.0)
    body.point(0.5, 0.0, 0.0)
    body.point(0.0, 0.5, 0.0)
    body.double(4.0)
    body.double(2.0)
    body.short(7)
    body.put(0, 1)
    body.put(50, 8)
    body.put(50, 8)
    body.put(0, 8)
    body.put(0, 1)
    body.short(kind)
    if kind == 1:
        body.double(-0.5)
        body.double(-0.5)
        body.double(3.5)
        body.double(1.5)
    else:
        body.long(4)
        body.double(-0.5)
        body.double(-0.5)
        body.double(3.5)
        body.double(-0.5)
        body.double(3.5)
        body.double(1.5)
        body.double(-0.5)
        body.double(1.5)
    refs.handle(5, 0)
    refs.handle(3, 0)
    return _record(body, Bits(), refs)


def _shape_record(handle: Int) -> List[UInt8]:
    """Return a shape of index 7."""
    var body = _start(0x21, handle)
    var refs = Bits()
    _entity_head(body, refs, 2, 0, 0x10)
    body.point(3.0, 4.0, 0.0)
    body.bd(2.0)
    body.bd(0.0)
    body.bd(1.0)
    body.bd(0.0)
    body.bd(0.0)
    body.short(7)
    body.point(0.0, 0.0, 1.0)
    refs.handle(5, 0)
    return _record(body, Bits(), refs)


def _tolerance_record(handle: Int) -> List[UInt8]:
    """Return a tolerance whose text has a bar and a line break."""
    var body = _start(0x2E, handle)
    var refs = Bits()
    var strings = Bits()
    _entity_head(body, refs, 2, 0, 0x10)
    body.point(1.0, 2.0, 0.0)
    body.point(0.0, 1.0, 0.0)
    body.point(0.0, 0.0, 1.0)
    strings.text("A%%vB^JC")
    refs.handle(5, 0)
    return _record(body, strings, refs)


def test_images_and_marks() raises:
    var records: List[List[UInt8]] = [
        _layer(0x10, "0", 7),
        _image_record(0x30, 1),
        _image_record(0x31, 2),
        _shape_record(0x32),
        _tolerance_record(0x33),
    ]
    var drawing = _read(records, DWG_AC1032, "IMAGE")
    assert_equal(drawing.skipped, 0)
    assert_equal(len(drawing.entities), 4)
    ref image = drawing.entities[0]
    assert_true(image.kind == POLYLINE_ENTITY)
    assert_true(image.closed)
    assert_almost_equal(image.points[0].y, 15.0)
    assert_almost_equal(image.points[2].x, 2.0)
    assert_almost_equal(image.points[2].y, 16.0)
    assert_equal(len(drawing.entities[1].points), 4)
    assert_equal(drawing.entities[2].text, "7")
    assert_almost_equal(drawing.entities[2].radius, 2.0)
    assert_equal(drawing.entities[3].text, "A|B\nC")
    assert_almost_equal(drawing.entities[3].start.to(RADIAN), 0.5 * pi)
    assert_almost_equal(drawing.entities[3].radius, 1.0)


def _underlay_record(handle: Int, clips: Int) -> List[UInt8]:
    """Return a PDF underlay. Two clip points make a rectangle."""
    var body = _start(500, handle)
    var refs = Bits()
    _entity_head(body, refs, 2, 0, 0x10)
    body.point(0.0, 0.0, 1.0)
    body.point(4.0, 5.0, 0.0)
    body.bd(0.0)
    body.point(1.0, 1.0, 1.0)
    body.put(3, 8)
    body.put(100, 8)
    body.put(0, 8)
    body.long(clips)
    if clips == 2:
        body.double(0.0)
        body.double(0.0)
        body.double(3.0)
        body.double(1.0)
    refs.handle(5, 0)
    return _record(body, Bits(), refs)


def test_underlays() raises:
    var records: List[List[UInt8]] = [
        _layer(0x10, "0", 7),
        _underlay_record(0x30, 0),
        _underlay_record(0x31, 2),
    ]
    var drawing = _read(records, DWG_AC1032, "PDFUNDERLAY")
    assert_equal(drawing.skipped, 0)
    assert_equal(len(drawing.entities), 2)
    assert_true(drawing.entities[0].kind == POINT_ENTITY)
    assert_almost_equal(drawing.entities[0].points[0].x, 4.0)
    assert_almost_equal(drawing.entities[0].points[0].y, 5.0)
    assert_true(drawing.entities[1].closed)
    assert_equal(len(drawing.entities[1].points), 4)
    assert_almost_equal(drawing.entities[1].points[2].x, 7.0)
    assert_almost_equal(drawing.entities[1].points[2].y, 6.0)


def test_r2004_attributes() raises:
    var layer = _r2004_layer(0x10, "Walls", 3)
    var definition = Bits()
    definition.short(0)
    definition.put(0, 1)
    definition.put(0, 2)
    definition.long(0)
    definition.put(1, 1)
    definition.short(0)
    definition.bd(1.0)
    definition.put(0, 2)
    definition.put(0, 2)
    definition.short(0)
    definition.put(29, 8)
    _plain_text(definition, "36")
    definition.plain("KIND")
    definition.short(0)
    definition.put(2, 8)
    definition.plain("Width?")
    var refs = Bits()
    refs.handle(4, 0x20)
    refs.handle(5, 0x10)
    var records: List[List[UInt8]] = [
        layer^,
        _r2004_block(0x20, "Door"),
        _r2004_pack(0x03, 0x22, definition, refs),
    ]
    var handles: List[Int] = [0x10, 0x20, 0x22]
    var drawing = dwg_drawing(_file(DWG_AC1018, records, handles))
    assert_equal(drawing.skipped, 0)
    assert_equal(drawing.blocks[0].name, "Door")
    assert_almost_equal(drawing.blocks[0].base.y, 2.0)
    assert_equal(len(drawing.blocks[0].definitions), 1)
    assert_equal(drawing.blocks[0].definitions[0].tag, "KIND")
    assert_equal(drawing.blocks[0].definitions[0].prompt, "Width?")


def test_leader_arrow() raises:
    var records: List[List[UInt8]] = [
        _layer(0x10, "0", 7),
        _arrow_leader(0x40, 1),
        _arrow_leader(0x41, 0),
    ]
    var handles: List[Int] = [0x10, 0x40, 0x41]
    var drawing = dwg_drawing(_file(DWG_AC1032, records, handles))
    assert_equal(drawing.skipped, 0)
    assert_equal(len(drawing.entities), 3)
    ref path = drawing.entities[0]
    assert_false(path.closed)
    assert_equal(len(path.points), 3)
    ref arrow = drawing.entities[1]
    assert_true(arrow.closed)
    assert_true(arrow.filled)
    assert_equal(len(arrow.points), 3)
    assert_almost_equal(arrow.points[0].x, 0.0)
    assert_almost_equal(arrow.points[1].x, 0.5)
    ref plain = drawing.entities[2]
    assert_false(plain.closed)
    assert_equal(len(plain.points), 3)


def test_paragraph_format() raises:
    var body = _start(0x2C, 0x40)
    var refs = Bits()
    var strings = Bits()
    _entity_head(body, refs, 2, 0, 0x10)
    body.point(1.0, 2.0, 0.0)
    body.point(0.0, 0.0, 1.0)
    body.point(1.0, 0.0, 0.0)
    body.bd(40.0)
    body.bd(0.0)
    body.bd(1.0)
    body.short(5)
    strings.text("{\\fArial;\\H2.5;\\C1;Big}")
    var records: List[List[UInt8]] = [
        _layer(0x10, "0", 7),
        _record(body, strings, refs),
    ]
    var handles: List[Int] = [0x10, 0x40]
    var drawing = dwg_drawing(_file(DWG_AC1032, records, handles))
    assert_equal(len(drawing.entities), 1)
    assert_equal(drawing.entities[0].text, "Big")
    assert_almost_equal(drawing.entities[0].radius, 2.5)
    assert_equal(drawing.entities[0].color, 1)
    assert_equal(drawing.entities[0].font, "Arial")


def test_helix() raises:
    var records: List[List[UInt8]] = [
        _layer(0x10, "0", 7),
        _helix(0x40),
    ]
    var handles: List[Int] = [0x10, 0x40]
    var file = _file(DWG_AC1032, records, handles)
    # A file that does not name the type does not read the record.
    assert_equal(len(dwg_drawing(file).entities), 0)
    file.sections.append(
        DwgSection("AcDb:Classes", _classes(24, 500, 500, True, "HELIX"))
    )
    var drawing = dwg_drawing(file)
    assert_equal(drawing.skipped, 0)
    assert_equal(len(drawing.entities), 1)
    ref curve = drawing.entities[0]
    assert_true(curve.kind == SPLINE_ENTITY)
    assert_equal(curve.degree, 2)
    assert_equal(len(curve.points), 3)
    assert_almost_equal(curve.points[1].y, 2.0)
    assert_almost_equal(curve.weights[1], 0.5)


def _style_fields(mut body: Bits, shape: Bool):
    body.put(0, 1)
    body.put(1 if shape else 0, 1)
    body.bd(2.5)
    body.bd(0.8)
    body.bd(0.1)
    body.put(0, 8)
    body.bd(1.0)


def _style(handle: Int, name: String, shape: Bool = False) -> List[UInt8]:
    var body = _start(0x35, handle)
    var refs = Bits()
    var strings = Bits()
    _table_head(body, refs)
    _style_fields(body, shape)
    strings.text(name)
    strings.text("txt")
    strings.text("")
    return _record(body, strings, refs)


def _dimstyle(handle: Int, name: String, height: Float64) -> List[UInt8]:
    var body = _start(0x45, handle)
    var refs = Bits()
    var strings = Bits()
    _table_head(body, refs)
    body.bd(1.0)
    body.bd(0.18)
    for _ in range(7):
        body.bd(0.0)
    body.bd(0.0)
    body.bd(0.0)
    body.short(0)
    body.short(7)
    body.long(0)
    body.put(0, 8)
    for _ in range(6):
        body.put(0, 1)
    body.short(0)
    body.short(0)
    body.short(0)
    body.short(0)
    body.bd(height)
    strings.text(name)
    strings.text("")
    strings.text("")
    return _record(body, strings, refs)


def _line_control(handle: Int) -> List[UInt8]:
    var body = _start(0x38, handle)
    var refs = Bits()
    body.short(0)
    body.long(0)
    body.put(1, 1)
    body.put(0, 1)
    body.short(1)
    refs.handle(4, 0)
    refs.handle(5, 0x09)
    refs.handle(5, 0x08)
    refs.handle(5, 0x08)
    return _record(body, Bits(), refs)


def _mline_style(handle: Int, name: String) -> List[UInt8]:
    var body = _start(0x49, handle)
    var refs = Bits()
    var strings = Bits()
    body.short(0)
    body.long(0)
    body.put(1, 1)
    body.put(0, 1)
    body.short(0x221)
    body.short(7)
    body.long(0)
    body.put(0, 8)
    body.bd(1.57)
    body.bd(1.57)
    body.put(1, 8)
    body.bd(0.5)
    body.short(1)
    body.long(0)
    body.put(0, 8)
    strings.text(name)
    strings.text("desc")
    refs.handle(4, 1)
    refs.handle(5, 0x09)
    return _record(body, strings, refs)


def _plain_classes(last: Int, names: List[String]) -> List[UInt8]:
    var data = Bits()
    data.short(last)
    data.put(0, 17)
    for index in range(len(names)):
        data.short(500 + index)
        data.short(0)
        data.plain("App")
        data.plain("AcDb")
        data.plain(names[index])
        data.put(0, 1)
        data.short(0)
    var out = List[UInt8](length=20, fill=0)
    var bits = len(data.bits)
    for index in range(4):
        out.append(UInt8((bits >> (8 * index)) & 0xFF))
    out.extend(data.bytes())
    return out^


def _r15_classes(names: List[String]) -> List[UInt8]:
    var data = Bits()
    for index in range(len(names)):
        data.short(500 + index)
        data.short(0)
        data.plain("App")
        data.plain("AcDb")
        data.plain(names[index])
        data.put(0, 1)
        data.short(0)
    var out = List[UInt8](length=16, fill=0)
    var size = len(data.bytes())
    for index in range(4):
        out.append(UInt8((size >> (8 * index)) & 0xFF))
    out.extend(data.bytes())
    return out^


def _masked(text: String) -> List[Int]:
    var out = List[Int]()
    for byte in text.as_bytes():
        var value = Int(byte)
        if value > 32 and value <= 126:
            value = 0x9F - value
        out.append(value)
    return out^


def _early_head(mut body: Bits, layer: Int, mut refs: Bits):
    """Append an `AC1024` entity head, which has no later-version bit."""
    body.short(0)
    body.put(0, 1)
    body.put(2, 2)
    body.long(0)
    body.put(1, 1)
    body.short(0)
    body.bd(1.0)
    body.put(0, 2)
    body.put(0, 2)
    body.put(0, 2)
    body.put(0, 8)
    body.put(0, 3)
    body.short(0)
    body.put(29, 8)
    refs.handle(5, layer)


def _sat_body() -> String:
    return String(
        "700 4 1 0\n"
        "16 Example 4 ACIS 1 Date\n"
        "1 1e-6 1e-10\n"
        "body $-1 -1 $-1 $-1 $-1 $1 #\n"
        "transform $-1 -1 1 0 0 0 1 0 0 0 1 10 20 30 1"
        " no_rotate no_reflect no_shear #\n"
        "edge $-1 -1 $-1 $3 0 $4 1 $5 $6 forward unknown #\n"
        "vertex $-1 -1 $-1 $2 0 $6 #\n"
        "vertex $-1 -1 $-1 $2 1 $7 #\n"
        "straight-curve $-1 -1 0 0 0 1 0 0 #\n"
        "point $-1 -1 0 0 0 #\n"
        "point $-1 -1 1 0 0 #\n"
        "End-of-ACIS-data\n"
    )


def _modeler(handle: Int, type: Int, wire: Bool, tail: Bool) -> List[UInt8]:
    var body = _start(type, handle)
    var refs = Bits()
    _early_head(body, 0x10, refs)
    body.put(0, 1)
    body.put(0, 1)
    body.short(1)
    var sat = _sat_body()
    for line in sat.split("\n"):
        var coded = _masked(String(line))
        if len(coded) == 0:
            continue
        body.long(len(coded))
        for value in coded:
            body.put(value, 8)
    body.long(0)
    if wire:
        body.put(1, 1)
        body.put(0, 1)
        body.long(0)
        body.put(1, 1)
        body.long(1)
        body.put(1, 8)
        body.long(1)
        body.short(0)
        body.long(0)
        body.long(1)
        body.point(0.0, 0.0, 0.0)
        body.put(0, 1)
        body.long(1)
        body.long(0)
        body.point(0.0, 0.0, 0.0)
        body.point(1.0, 0.0, 0.0)
        body.point(0.0, 0.0, 1.0)
        body.put(0, 1)
        body.long(1)
        body.put(1, 8)
        body.long(1)
        body.short(0)
        body.long(0)
        body.long(1)
        body.point(1.0, 0.0, 0.0)
        body.put(1, 1)
        body.point(0.0, 0.0, 0.0)
        body.point(1.0, 0.0, 0.0)
        body.point(0.0, 1.0, 0.0)
        body.point(0.0, 0.0, 1.0)
        body.bd(1.0)
        body.put(0, 3)
    else:
        body.put(0, 1)
    if tail:
        body.put(0, 1)
        body.short(1)
        body.long(0)
    else:
        body.put(1, 1)
    body.long(0)
    return _record(body, Bits(), refs)


def _r2004_style(handle: Int, name: String) -> List[UInt8]:
    var data = Bits()
    data.short(0)
    data.long(0)
    data.put(1, 1)
    data.short(0)
    data.plain(name)
    _style_fields(data, False)
    data.plain("txt")
    data.plain("")
    var refs = Bits()
    refs.handle(4, 1)
    refs.handle(5, 0)
    return _r2004_pack(0x35, handle, data, refs)


def _classes_many(names: List[String]) -> List[UInt8]:
    var data = Bits()
    var strings = Bits()
    data.short(499 + len(names))
    data.put(0, 17)
    for index in range(len(names)):
        data.short(500 + index)
        data.short(0)
        data.put(0, 1)
        data.short(0x1F2)
        for _ in range(5):
            data.long(0)
        strings.text("App")
        strings.text("AcDb")
        strings.text(names[index])
    data.extend(strings)
    data.le(len(strings.bits), 2)
    data.put(1, 1)
    var out = List[UInt8](length=24, fill=0)
    var bits = 32 + len(data.bits)
    for index in range(4):
        out.append(UInt8((bits >> (8 * index)) & 0xFF))
    out.extend(data.bytes())
    return out^


def _image_named(handle: Int, definition: Int) -> List[UInt8]:
    var body = _start(500, handle)
    var refs = Bits()
    _entity_head(body, refs, 2, 0, 0x10)
    body.long(0)
    body.point(0.0, 15.0, 0.0)
    body.point(0.5, 0.0, 0.0)
    body.point(0.0, 0.5, 0.0)
    body.double(4.0)
    body.double(2.0)
    body.short(7)
    body.put(0, 1)
    body.put(50, 8)
    body.put(50, 8)
    body.put(0, 8)
    body.put(0, 1)
    body.short(1)
    body.double(-0.5)
    body.double(-0.5)
    body.double(3.5)
    body.double(1.5)
    refs.handle(5, definition)
    refs.handle(3, 0)
    return _record(body, Bits(), refs)


def _underlay_kind(handle: Int, type: Int, clips: Int) -> List[UInt8]:
    var body = _start(type, handle)
    var refs = Bits()
    _entity_head(body, refs, 2, 0, 0x10)
    body.point(0.0, 0.0, 1.0)
    body.point(4.0, 5.0, 0.0)
    body.bd(0.0)
    body.point(1.0, 1.0, 1.0)
    body.put(3, 8)
    body.put(100, 8)
    body.put(0, 8)
    body.long(clips)
    if clips == 2:
        body.double(0.0)
        body.double(0.0)
        body.double(3.0)
        body.double(1.0)
    refs.handle(5, 0x41)
    return _record(body, Bits(), refs)


def _dimension_kind(handle: Int, type: Int, block: Int) -> List[UInt8]:
    var body = _start(type, handle)
    var refs = Bits()
    var strings = Bits()
    _entity_head(body, refs, 2, 0, 0x10)
    body.put(0, 8)
    body.point(0.0, 0.0, 1.0)
    body.double(1.5)
    body.double(2.5)
    body.bd(0.0)
    body.put(0, 8)
    strings.text("<>")
    body.bd(0.0)
    body.bd(0.0)
    body.bd(1.0)
    body.bd(1.0)
    body.bd(1.0)
    body.bd(0.0)
    body.short(5)
    body.short(1)
    body.bd(1.0)
    body.bd(10.0)
    body.put(0, 1)
    body.put(0, 2)
    body.double(0.0)
    body.double(0.0)
    if type == 0x14:
        body.point(1.0, 0.0, 0.0)
        body.point(2.0, 0.0, 0.0)
        body.point(3.0, 0.0, 0.0)
        body.put(1, 8)
    elif type == 0x16:
        body.point(1.0, 0.0, 0.0)
        body.point(2.0, 0.0, 0.0)
        body.point(3.0, 0.0, 0.0)
        body.bd(0.0)
    elif type == 0x17:
        body.point(1.0, 0.0, 0.0)
        body.point(2.0, 0.0, 0.0)
        body.point(3.0, 0.0, 0.0)
        body.point(4.0, 0.0, 0.0)
    elif type == 0x18:
        body.double(0.0)
        body.double(0.0)
        body.point(1.0, 0.0, 0.0)
        body.point(2.0, 0.0, 0.0)
        body.point(3.0, 0.0, 0.0)
        body.point(4.0, 0.0, 0.0)
    else:
        body.point(1.0, 0.0, 0.0)
        body.point(2.0, 0.0, 0.0)
        body.bd(1.0)
    refs.handle(5, 0x30)
    refs.handle(5, block)
    return _record(body, strings, refs)


def _grid(handle: Int, block: Int) -> List[UInt8]:
    var body = _start(0x08, handle)
    var refs = Bits()
    _entity_head(body, refs, 2, 0, 0x10)
    body.point(5.0, 6.0, 0.0)
    body.put(3, 2)
    body.bd(0.0)
    body.point(0.0, 0.0, 1.0)
    body.put(0, 1)
    body.short(2)
    body.short(3)
    body.bd(1.0)
    body.bd(1.5)
    refs.handle(5, block)
    return _record(body, Bits(), refs)


def _clipped_window(handle: Int, clip: Int) -> List[UInt8]:
    var body = _start(0x22, handle)
    var refs = Bits()
    _entity_head(body, refs, 1, 0, 0x10)
    body.point(1.0, 2.0, 0.0)
    body.bd(4.0)
    body.bd(3.0)
    body.point(5.0, 6.0, 7.0)
    body.point(0.0, 0.0, 1.0)
    body.bd(0.25)
    body.bd(9.0)
    for _ in range(4):
        body.bd(50.0)
    body.double(11.0)
    body.double(12.0)
    for _ in range(6):
        body.double(0.0)
    body.short(1000)
    body.short(5)
    body.long(0)
    refs.handle(5, clip)
    return _record(body, Bits(), refs)


def _object_record(type: Int, handle: Int) -> Bits:
    var body = _start(type, handle)
    body.short(0)
    body.long(0)
    body.put(1, 1)
    body.put(0, 1)
    return body^


def _imagedef(handle: Int, path: String) -> List[UInt8]:
    var body = _object_record(505, handle)
    var refs = Bits()
    var strings = Bits()
    refs.handle(4, 1)
    body.long(0)
    body.double(4.0)
    body.double(2.0)
    strings.text(path)
    return _record(body, strings, refs)


def _underlay_def(
    handle: Int, type: Int, path: String, page: String
) -> List[UInt8]:
    var body = _object_record(type, handle)
    var refs = Bits()
    var strings = Bits()
    refs.handle(4, 1)
    strings.text(path)
    strings.text(page)
    return _record(body, strings, refs)


def _book_color(handle: Int, book: String, name: String) -> List[UInt8]:
    var body = _object_record(509, handle)
    var refs = Bits()
    var strings = Bits()
    refs.handle(4, 1)
    body.short(0)
    body.long(0xC3000001)
    body.put(3, 8)
    strings.text(name)
    strings.text(book)
    return _record(body, strings, refs)


def test_tables_classes_and_modelers() raises:
    var named: List[String] = [
        "IMAGE",
        "WIPEOUT",
        "PDFUNDERLAY",
        "DWFUNDERLAY",
        "DGNUNDERLAY",
        "IMAGEDEF",
        "PDFDEFINITION",
        "DWFDEFINITION",
        "DGNDEFINITION",
        "DBCOLOR",
    ]
    var later = DwgSections(DWG_AC1032, 0)
    later.sections.append(DwgSection("AcDb:Classes", _classes_many(named)))
    assert_equal(dwg_classes(later).get(500, ""), "IMAGE")
    var plain = DwgSections(DWG_AC1018, 0)
    plain.sections.append(
        DwgSection("AcDb:Classes", _plain_classes(500, named))
    )
    assert_equal(dwg_classes(plain).get(500, ""), "IMAGE")
    var early = DwgSections(DWG_AC1015, 0)
    early.sections.append(DwgSection("AcDb:Classes", _r15_classes(named)))
    assert_equal(dwg_classes(early).get(500, ""), "IMAGE")
    var older = DwgSections(DWG_AC1014, 0)
    older.sections.append(DwgSection("AcDb:Classes", _r15_classes(named)))
    assert_equal(len(dwg_classes(older)), 10)
    var bad_r15 = List[String]()
    bad_r15.append("IMAGE")
    var broken = _r15_classes(bad_r15)
    # A class number below 500 ends the `AC1015` list.
    broken[20] = 0
    broken[21] = 0
    var broken_file = DwgSections(DWG_AC1015, 0)
    broken_file.sections.append(DwgSection("AcDb:Classes", broken^))
    _ = dwg_classes(broken_file)
    var bad_plain = _plain_classes(500, bad_r15)
    bad_plain[24] = 0
    bad_plain[25] = 0
    var bad_plain_file = DwgSections(DWG_AC1018, 0)
    bad_plain_file.sections.append(DwgSection("AcDb:Classes", bad_plain^))
    assert_equal(len(dwg_classes(bad_plain_file)), 0)
    var wide_plain = DwgSections(DWG_AC1018, 0)
    wide_plain.sections.append(
        DwgSection("AcDb:Classes", List[UInt8](length=40, fill=255))
    )
    assert_equal(len(dwg_classes(wide_plain)), 0)
    assert_equal(len(dwg_classes(_classed(List[UInt8](length=8, fill=0)))), 0)
    var short_plain = DwgSections(DWG_AC1018, 0)
    short_plain.sections.append(
        DwgSection("AcDb:Classes", List[UInt8](length=10, fill=0))
    )
    assert_equal(len(dwg_classes(short_plain)), 0)
    var short_r15 = DwgSections(DWG_AC1015, 0)
    short_r15.sections.append(
        DwgSection("AcDb:Classes", List[UInt8](length=8, fill=0))
    )
    assert_equal(len(dwg_classes(short_r15)), 0)

    var records: List[List[UInt8]] = [
        _line_control(0x08),
        _line_type(0x09, "Dashed", 2),
        _layer(0x10, "0", 7),
        _style(0x20, "Notes"),
        _style(0x21, "Shapes", True),
        _style(0x22, ""),
        _dimstyle(0x30, "Standard", 2.5),
        _dimstyle(0x31, "Flat", 0.0),
        _mline_style(0x40, "Wall"),
    ]
    var handles: List[Int] = [
        0x08,
        0x09,
        0x10,
        0x20,
        0x21,
        0x22,
        0x30,
        0x31,
        0x40,
    ]
    var file = _file(DWG_AC1032, records, handles)
    file.sections.append(DwgSection("AcDb:Classes", _classes_many(named)))
    var drawing = dwg_drawing(file)
    assert_true(len(drawing.styles) >= 2)
    assert_true("STANDARD" in drawing.dimension_styles)
    assert_equal(len(drawing.catalog.styles), 1)

    var shown: List[List[UInt8]] = [
        _layer(0x10, "0", 7),
        _block(0x20, "Dim"),
        _line(0x30, 2, 0, 0x10),
        _image_named(0x31, 0x40),
        _underlay_kind(0x32, 502, 2),
        _dimension_kind(0x33, 0x14, 0x20),
        _dimension_kind(0x34, 0x16, 0x20),
        _dimension_kind(0x35, 0x17, 0x20),
        _dimension_kind(0x36, 0x18, 0x20),
        _dimension_kind(0x37, 0x19, 0x20),
        _grid(0x38, 0x20),
        _clipped_window(0x39, 0x30),
        _imagedef(0x40, "tile.png"),
        _underlay_def(0x41, 506, "sheet.pdf", "1"),
        _book_color(0x42, "Book", "Red"),
    ]
    var shown_handles: List[Int] = [
        0x10,
        0x20,
        0x30,
        0x31,
        0x32,
        0x33,
        0x34,
        0x35,
        0x36,
        0x37,
        0x38,
        0x39,
        0x40,
        0x41,
        0x42,
    ]
    var shown_file = _file(DWG_AC1032, shown, shown_handles)
    shown_file.sections.append(DwgSection("AcDb:Classes", _classes_many(named)))
    var pictured = dwg_drawing(shown_file)
    assert_true(len(pictured.entities) >= 4)
    assert_true(len(pictured.viewports) >= 1)

    var old_records: List[List[UInt8]] = [
        _r2004_layer(0x10, "0", 7),
        _r2004_style(0x20, "Notes"),
    ]
    var old_handles: List[Int] = [0x10, 0x20]
    var old = dwg_drawing(_file(DWG_AC1018, old_records, old_handles))
    assert_true(len(old.styles) >= 2)

    var solids: List[List[UInt8]] = [
        _layer(0x10, "0", 7),
        _modeler(0x50, 0x26, False, False),
        _modeler(0x51, 0x25, True, True),
        _modeler(0x52, 0x27, False, True),
    ]
    var solid_handles: List[Int] = [0x10, 0x50, 0x51, 0x52]
    var modeled = dwg_drawing(_file(DWG_AC1024, solids, solid_handles))
    assert_true(len(modeled.entities) >= 3)
    assert_true(modeled.skipped >= 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
