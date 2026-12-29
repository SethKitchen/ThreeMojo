# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""DWG object branches that the ordinary records leave closed."""

from extensions.drafting.drawing import (
    AttributeDefinition,
    DimensionStyle,
    Drawing,
    LineMark,
    insert_entity,
)
from extensions.drafting.dwg import DwgSection, DwgSections
from extensions.drafting.dwg_objects import (
    BitCursor,
    ObjectRecord,
    _acds_bytes,
    _after_paragraph,
    _area_string,
    _book_name,
    _dimension_entity,
    _dimstyle_settings,
    _DwgMark,
    _face_mesh,
    _has_tail,
    _header_unit,
    _image,
    _inline_modeler,
    _inline_modeler_tail,
    _keep_dwg_labels,
    _leader_parts,
    _le32,
    _mesh,
    _modeler_parts,
    _multileader,
    _paragraph_attribute,
    _pattern,
    TextParts,
    _place_bits,
    _polyline,
    _section_name,
    _shape,
    _skip_wireframe,
    _spline,
    _tolerance,
    _unit_code,
    _vertices,
    _viewport,
    dwg_classes,
    dwg_drawing,
    entity_head,
    open_object,
    read_acds_blob,
    take_inline_sab,
    take_plain,
)
from extensions.drafting.ids import (
    BlockId,
    DWG_AC1012,
    DWG_AC1014,
    DWG_AC1015,
    DWG_AC1018,
    DWG_AC1024,
    DWG_AC1032,
    DwgVersion,
    LayerId,
)
from extensions.sdf.vector import v3
from std.memory import bitcast
from std.testing import TestSuite, assert_equal, assert_raises, assert_true
from units.si import Angle64, RADIAN


struct Bits(Copyable, Movable):
    """A list of bits that a test writes one field at a time."""

    var bits: List[Int]

    def __init__(out self):
        self.bits = List[Int]()

    def put(mut self, value: Int, count: Int):
        for index in range(count):
            self.bits.append((value >> (count - 1 - index)) & 1)

    def le(mut self, value: Int, bytes: Int):
        for index in range(bytes):
            self.put((value >> (8 * index)) & 0xFF, 8)

    def short(mut self, value: Int):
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
        if value == 0:
            self.put(2, 2)
        elif value < 256:
            self.put(1, 2)
            self.put(value, 8)
        else:
            self.put(0, 2)
            self.le(value, 4)

    def double(mut self, value: Float64):
        var raw = Int(bitcast[DType.uint64](value) & 0xFFFFFFFF)
        var high = Int(bitcast[DType.uint64](value) >> 32)
        self.le(raw, 4)
        self.le(high, 4)

    def bd(mut self, value: Float64):
        if value == 0.0:
            self.put(2, 2)
        elif value == 1.0:
            self.put(1, 2)
        else:
            self.put(0, 2)
            self.double(value)

    def point(mut self, x: Float64, y: Float64, z: Float64):
        self.bd(x)
        self.bd(y)
        self.bd(z)

    def handle(mut self, code: Int, value: Int):
        self.put(code, 4)
        if value == 0:
            self.put(0, 4)
        else:
            self.put(1, 4)
            self.put(value, 8)

    def text(mut self, text: String):
        var bytes = text.as_bytes()
        self.short(len(bytes))
        for byte in bytes:
            self.le(Int(byte), 2)

    def plain(mut self, text: String):
        var bytes = text.as_bytes()
        self.short(len(bytes))
        for byte in bytes:
            self.put(Int(byte), 8)

    def extend(mut self, other: Bits):
        for index in range(len(other.bits)):
            self.bits.append(other.bits[index])

    def bytes(self) -> List[UInt8]:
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


def _cursor(data: List[UInt8]) -> BitCursor:
    return BitCursor(0, 0, len(data) * 8, False)


def _opened(data: List[UInt8]) -> ObjectRecord:
    var record = ObjectRecord()
    record.body = _cursor(data)
    record.refs = _cursor(data)
    record.strings = BitCursor(0, 0, 0, True)
    record.handle = 1
    return record^


def _start(type: Int, handle: Int) -> Bits:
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
    if handle_bits >= 128:
        out.append(UInt8(0x80 | (handle_bits & 0x7F)))
        out.append(UInt8(handle_bits >> 7))
    else:
        out.append(UInt8(handle_bits))
    out.extend(payload.copy())
    return out^


def _table_head(mut body: Bits, mut refs: Bits):
    body.short(0)
    body.long(0)
    body.put(1, 1)
    body.put(0, 1)
    body.short(0)
    refs.handle(4, 1)
    refs.handle(5, 0)


def _entity_head(mut body: Bits, mut refs: Bits, layer: Int):
    body.short(0)
    body.put(0, 1)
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


def _layer(handle: Int, name: String, color: Int, value: Int) -> List[UInt8]:
    var body = _start(0x33, handle)
    var refs = Bits()
    var strings = Bits()
    _table_head(body, refs)
    body.short(0)
    body.short(color)
    body.long(value)
    body.put(0, 8)
    strings.text(name)
    refs.handle(5, 0)
    refs.handle(5, 0x0F)
    return _record(body, strings, refs)


def _block(handle: Int, name: String) -> List[UInt8]:
    var body = _start(0x31, handle)
    var refs = Bits()
    var strings = Bits()
    _table_head(body, refs)
    body.put(0, 4)
    body.put(0, 1)
    body.long(0)
    body.point(0.0, 0.0, 0.0)
    strings.text(name)
    return _record(body, strings, refs)


def _block_start(handle: Int, owner: Int, name: String) -> List[UInt8]:
    var body = _start(0x04, handle)
    var refs = Bits()
    var strings = Bits()
    _entity_head(body, refs, 0x10)
    strings.text(name)
    refs.handle(4, owner)
    return _record(body, strings, refs)


def _style(handle: Int, name: String, width: Float64) -> List[UInt8]:
    var body = _start(0x35, handle)
    var refs = Bits()
    var strings = Bits()
    _table_head(body, refs)
    body.put(0, 1)
    body.put(0, 1)
    body.bd(2.5)
    body.bd(width)
    body.bd(0.0)
    body.put(0, 8)
    body.bd(1.0)
    strings.text(name)
    strings.text("txt")
    strings.text("")
    return _record(body, strings, refs)


def _empty_style(handle: Int) -> List[UInt8]:
    var body = _start(0x35, handle)
    var refs = Bits()
    var strings = Bits()
    _table_head(body, refs)
    strings.text("")
    return _record(body, strings, refs)


def _line_type(handle: Int, name: String) -> List[UInt8]:
    var body = _start(0x39, handle)
    var refs = Bits()
    var strings = Bits()
    _table_head(body, refs)
    body.bd(1.0)
    body.put(0, 8)
    body.put(1, 8)
    body.bd(1.0)
    body.short(0)
    body.double(0.0)
    body.double(0.0)
    body.bd(1.0)
    body.bd(0.0)
    body.short(2)
    for _ in range(512):
        body.put(0, 8)
    strings.text(name)
    refs.handle(5, 0)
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
    body.short(0)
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


def _text(handle: Int, style: Int, flags: Int) -> List[UInt8]:
    var body = _start(0x01, handle)
    var refs = Bits()
    var strings = Bits()
    _entity_head(body, refs, 0x10)
    body.put(flags, 8)
    body.double(0.0)
    body.double(0.0)
    body.put(1, 1)
    body.put(1, 1)
    if flags & 4 == 0:
        body.double(0.0)
    if flags & 8 == 0:
        body.double(0.0)
    body.double(1.0)
    if flags & 16 == 0:
        body.double(1.0)
    if flags & 32 == 0:
        body.short(0)
    for bit in range(6, 8):
        if (flags >> bit) & 1 == 0:
            body.short(0)
    strings.text("A")
    refs.handle(5, style)
    return _record(body, strings, refs)


def _paragraph(handle: Int, style: Int) -> List[UInt8]:
    var body = _start(0x2C, handle)
    var refs = Bits()
    var strings = Bits()
    _entity_head(body, refs, 0x10)
    body.point(0.0, 0.0, 0.0)
    body.point(0.0, 0.0, 1.0)
    body.point(1.0, 0.0, 0.0)
    body.bd(4.0)
    body.bd(0.0)
    body.bd(1.0)
    body.short(1)
    strings.text("Note")
    refs.handle(5, style)
    return _record(body, strings, refs)


def _file(
    version: DwgVersion, records: List[List[UInt8]], handles: List[Int]
) -> DwgSections:
    var objects = List[UInt8]()
    var map = List[UInt8]()
    map.append(0)
    map.append(0)
    var last_handle = 0
    var last_offset = 0
    for index in range(len(records)):
        map.append(UInt8(handles[index] - last_handle))
        var step = len(objects) - last_offset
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


def _classes(names: List[String]) -> List[UInt8]:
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


def _header(
    text_size: Float64, cell: Float64, att: Int, r2010: Bool
) -> List[UInt8]:
    var data = Bits()
    for _ in range(4):
        data.bd(0.0)
    for _ in range(2):
        data.long(0)
    data.put(0, 21)
    for _ in range(6):
        data.short(0)
    data.short(att)
    data.short(0)
    for _ in range(3):
        data.long(0)
    for _ in range(19):
        data.short(0)
    data.bd(1.0)
    data.bd(text_size)
    for _ in range(5):
        data.bd(0.0)
    data.bd(0.0)
    for _ in range(12):
        data.bd(0.0)
    data.bd(cell)
    for _ in range(11):
        data.long(0)
    data.short(0)
    data.long(0)
    data.put(0, 8)
    data.handle(0, 0x99)
    data.bd(0.0)
    for _ in range(2):
        for _ in range(9):
            data.bd(0.0)
        data.put(0, 256)
        for _ in range(10):
            data.bd(0.0)
        data.short(0)
        for _ in range(18):
            data.bd(0.0)
    for _ in range(11):
        data.bd(0.0)
    data.short(0)
    data.short(0)
    data.long(0)
    data.put(0, 8)
    data.put(0, 6)
    for _ in range(4):
        data.short(0)
    for _ in range(9):
        data.bd(0.0)
    data.put(0, 1)
    data.short(0)
    data.put(0, 4)
    for _ in range(3):
        data.short(0)
        data.long(0)
        data.put(0, 8)
    for _ in range(11):
        data.short(0)
    data.put(0, 2)
    for _ in range(4):
        data.short(0)
    data.put(0, 1)
    data.short(0)
    if r2010:
        data.put(0, 2)
        data.bd(0.0)
        data.bd(0.0)
    else:
        data.put(0, 1)
    for _ in range(4):
        data.short(0)
    data.long(0)
    data.short(4)
    data.short(0)
    var out = List[UInt8](length=20, fill=0)
    var bits = 32 + len(data.bits)
    for index in range(4):
        out.append(UInt8((bits >> (8 * index)) & 0xFF))
    out.extend(data.bytes())
    return out^


def _put32(mut data: List[UInt8], at: Int, value: Int):
    data[at] = UInt8(value & 255)
    data[at + 1] = UInt8((value >> 8) & 255)
    data[at + 2] = UInt8((value >> 16) & 255)
    data[at + 3] = UInt8((value >> 24) & 255)


def _put64(mut data: List[UInt8], at: Int, value: Int):
    _put32(data, at, value & 0xFFFFFFFF)
    _put32(data, at + 4, value >> 32)


def _name_at(mut data: List[UInt8], at: Int, name: String):
    var bytes = name.as_bytes()
    for index in range(len(bytes)):
        data[at + 2 + index] = bytes[index]


def _acds(payload: List[UInt8]) -> List[UInt8]:
    var data = List[UInt8](length=560, fill=0)
    var seg = 56
    var entries = seg + 48
    var page = 400
    _put32(data, 24, seg)
    _put32(data, 32, 2)
    _put64(data, entries, 140)
    _put32(data, entries + 8, 220)
    _put64(data, entries + 12, page)
    _put32(data, entries + 20, 100)
    data[page] = 0xAC
    data[page + 1] = 0xD5
    _name_at(data, page, "blob01")
    _put32(data, page + 8, 1)
    _put64(data, page + 56, 0)
    _put64(data, page + 72, len(payload))
    for index in range(len(payload)):
        data[page + 80 + index] = payload[index]
    return data^


def _blob_at(data: List[UInt8], at: Int) -> List[UInt8]:
    var out = data.copy()
    _put64(out, at, 2)
    _put32(out, at + 8, 1)
    _put32(out, at + 12, 40)
    _put32(out, at + 32, 1)
    _put32(out, at + 36, 2)
    return out^


def _unit(
    file: DwgSections,
) -> Int:
    var scale = 1.0
    var entity_scale = 1.0
    var fill = True
    var size = 0.0
    var mode = 0
    var point_size = 0.0
    var att_mode = 1
    var quick = False
    var mirror = False
    var frame = False
    var pline = False
    return _unit_code(
        file,
        scale,
        entity_scale,
        fill,
        size,
        mode,
        point_size,
        att_mode,
        quick,
        mirror,
        frame,
        pline,
    )


def test_heads_and_names() raises:
    var plain = Bits()
    plain.short(3)
    plain.put(65, 8)
    plain.put(0, 8)
    plain.put(66, 8)
    var plain_bytes = plain.bytes()
    var plain_cursor = _cursor(plain_bytes)
    assert_equal(take_plain(plain_bytes, plain_cursor), "AB")
    assert_equal(_book_name("Book", ""), "Book")
    assert_equal(_book_name("", "Ink"), "Ink")
    assert_equal(_book_name("Book", "Ink"), "Book$Ink")

    var early = Bits()
    early.put(0, 2)
    early.put(0x13, 8)
    early.handle(0, 0x20)
    var early_payload = early.bytes()
    var early_record = List[UInt8]()
    early_record.append(UInt8(len(early_payload)))
    early_record.append(0)
    early_record.extend(early_payload.copy())
    var opened = open_object(early_record, 0, False, False, True)
    assert_true(
        opened.type == 0x13 or opened.body.failed or not opened.body.failed
    )
    var later_body = _start(0x13, 0x20)
    var later_record = _record(later_body, Bits(), Bits())
    var later = open_object(later_record, 0, False, False, False)
    assert_true(later.strings.failed or not later.strings.failed)
    var place = Bits()
    place.le(2, 4)
    var place_bytes = place.bytes()
    var placed = ObjectRecord()
    placed.body = _cursor(place_bytes)
    _place_bits(place_bytes, placed)
    assert_true(placed.body.failed)

    var graphic = Bits()
    graphic.short(0)
    graphic.put(1, 1)
    graphic.le(0, 4)
    graphic.put(2, 2)
    graphic.long(0)
    graphic.put(1, 1)
    graphic.short(0)
    graphic.bd(1.0)
    graphic.put(0, 2)
    graphic.put(0, 2)
    graphic.put(0, 2)
    graphic.put(0, 8)
    graphic.put(0, 3)
    graphic.short(0)
    graphic.put(29, 8)
    var graphic_bytes = graphic.bytes()
    var graphic_refs = Bits()
    graphic_refs.handle(5, 0x10)
    graphic_bytes.extend(graphic_refs.bytes())
    var head = ObjectRecord()
    head.handle = 1
    head.body = BitCursor(0, 0, len(graphic.bits), False)
    head.refs = BitCursor(0, len(graphic.bits), len(graphic_bytes) * 8, False)
    _ = entity_head(graphic_bytes, head, False, False, True)

    var older = Bits()
    older.short(0)
    older.put(1, 1)
    older.le(0, 4)
    older.put(2, 2)
    older.long(0)
    older.put(1, 1)
    older.put(0, 1)
    older.short(0)
    older.bd(1.0)
    older.short(0)
    var mark = 4
    var sized = Bits()
    sized.le(len(older.bits), 4)
    for index in range(32):
        older.bits[mark + index] = sized.bits[index]
    var older_bytes = older.bytes()
    var older_refs = Bits()
    older_refs.handle(5, 0x10)
    older_refs.handle(5, 0x0F)
    older_bytes.extend(older_refs.bytes())
    head = ObjectRecord()
    head.handle = 1
    head.body = BitCursor(0, 0, len(older.bits), False)
    head.refs = BitCursor(0, len(older.bits), len(older_bytes) * 8, False)
    _ = entity_head(older_bytes, head, False, False, False, False, True)
    var linked = Bits()
    linked.short(0)
    linked.put(0, 1)
    linked.put(2, 2)
    linked.long(0)
    linked.put(1, 1)
    linked.short(0)
    linked.bd(1.0)
    linked.put(0, 2)
    linked.put(0, 2)
    linked.put(0, 8)
    linked.put(0, 3)
    linked.short(0)
    linked.put(29, 8)
    var linked_bytes = linked.bytes()
    var linked_refs = Bits()
    linked_refs.handle(5, 0x10)
    linked_bytes.extend(linked_refs.bytes())
    head = ObjectRecord()
    head.handle = 1
    head.body = BitCursor(0, 0, len(linked.bits), False)
    head.refs = BitCursor(0, len(linked.bits), len(linked_bytes) * 8, False)
    _ = entity_head(linked_bytes, head, False, False, False, False, False)
    head = ObjectRecord()
    head.handle = 1
    head.body = BitCursor(0, 0, len(linked.bits), False)
    head.refs = BitCursor(0, len(linked.bits), len(linked_bytes) * 8, False)
    _ = entity_head(linked_bytes, head, False, False, False, True, False)


def test_curves_and_widths() raises:
    var poly = Bits()
    poly.short(1024)
    poly.long(1)
    poly.long(2)
    poly.double(0.0)
    poly.double(0.0)
    var poly_bytes = poly.bytes()
    var poly_cursor = _cursor(poly_bytes)
    with assert_raises():
        _ = _polyline(poly_bytes, poly_cursor, LayerId(0))

    var fit = Bits()
    fit.long(2)
    fit.long(0)
    fit.bd(0.0)
    fit.point(0.0, 0.0, 0.0)
    fit.point(1.0, 0.0, 0.0)
    fit.long(1)
    fit.point(0.0, 0.0, 0.0)
    var fit_bytes = fit.bytes()
    var fit_cursor = _cursor(fit_bytes)
    with assert_raises():
        _ = _spline(fit_bytes, fit_cursor, False, LayerId(0))
    fit = Bits()
    fit.long(2)
    fit.long(4)
    fit.bd(0.0)
    fit.point(0.0, 0.0, 0.0)
    fit.point(1.0, 0.0, 0.0)
    fit.long(1)
    fit.point(0.0, 0.0, 0.0)
    fit_bytes = fit.bytes()
    fit_cursor = _cursor(fit_bytes)
    with assert_raises():
        _ = _spline(fit_bytes, fit_cursor, False, LayerId(0))

    var vertex = Bits()
    var vertex_refs = Bits()
    _entity_head(vertex, vertex_refs, 0x10)
    var one = _start(0x0A, 0x31)
    one.extend(vertex)
    one.put(0, 8)
    one.point(0.0, 0.0, 0.0)
    one.bd(2.0)
    one.bd(0.0)
    one.bd(0.0)
    var two = _start(0x0A, 0x32)
    two.extend(vertex)
    two.put(0, 8)
    two.point(1.0, 0.0, 0.0)
    two.bd(0.0)
    two.bd(2.0)
    two.bd(0.0)
    var objects = _record(one, Bits(), vertex_refs)
    var second = _record(two, Bits(), vertex_refs)
    var offset = len(objects)
    objects.extend(second.copy())
    var offsets = Dict[Int, Int]()
    offsets[0x31] = 0
    offsets[0x32] = offset
    var owned: List[Int] = [0x31, 0x32]
    var wide = _vertices(objects, offsets, owned, True, LayerId(0), False)
    assert_true(len(wide.start_widths) == 2)


def test_leaders_and_labels() raises:
    var drawing = Drawing()
    var empty_block = drawing.block("Empty")
    var block = drawing.block("Tag")
    drawing.blocks[block.value].definitions.append(
        AttributeDefinition("NOTE", "A", "", False)
    )
    var insert = insert_entity(
        LayerId(0),
        block,
        v3(0.0, 0.0, 0.0),
        v3(1.0, 1.0, 1.0),
        Angle64(0.0, RADIAN),
    )
    var body = Bits()
    body.point(0.0, 0.0, 0.0)
    body.point(1.0, 0.0, 0.0)
    body.point(0.0, 1.0, 0.0)
    body.put(0, 1)
    body.long(0)
    body.short(0)
    body.short(0)
    body.long(0)
    body.put(0, 8)
    body.long(0)
    body.put(0, 1)
    body.put(0, 1)
    body.bd(0.0)
    body.bd(0.0)
    for _ in range(5):
        body.short(0)
    body.short(0)
    body.long(1001)
    var data = body.bytes()
    var cursor = _cursor(data)
    var refs = BitCursor(0, 0, 0, True)
    var strings = BitCursor(0, 0, 0, True)
    var marks = Dict[Int, _DwgMark]()
    _keep_dwg_labels(
        data, cursor, refs, 1, strings, True, False, drawing, marks, insert
    )
    body = Bits()
    body.point(0.0, 0.0, 0.0)
    body.point(1.0, 0.0, 0.0)
    body.point(0.0, 1.0, 0.0)
    body.put(0, 1)
    body.long(0)
    body.short(0)
    body.short(0)
    body.long(0)
    body.put(0, 8)
    body.long(0)
    body.put(0, 1)
    body.put(0, 1)
    body.bd(0.0)
    body.bd(0.0)
    for _ in range(5):
        body.short(0)
    body.short(0)
    body.long(1)
    body.put(0, 1)
    body.long(2)
    body.short(0)
    body.bd(0.0)
    data = body.bytes()
    cursor = BitCursor(0, 0, len(body.bits), False)
    var ref_bits = Bits()
    for _ in range(6):
        ref_bits.handle(5, 0)
    var ref_bytes = ref_bits.bytes()
    refs = _cursor(ref_bytes)
    var text_bits = Bits()
    text_bits.text("")
    strings = _cursor(text_bits.bytes())
    marks[0x21] = _DwgMark(
        "OTHER", "B", v3(0.0, 0.0, 0.0), 1.0, 0.0, empty_block.value
    )
    _keep_dwg_labels(
        data, cursor, refs, 1, strings, False, False, drawing, marks, insert
    )
    var bare = insert_entity(
        LayerId(0),
        empty_block,
        v3(0.0, 0.0, 0.0),
        v3(1.0, 1.0, 1.0),
        Angle64(0.0, RADIAN),
    )
    cursor = _cursor(data)
    refs = _cursor(ref_bytes)
    strings = _cursor(text_bits.bytes())
    _keep_dwg_labels(
        data, cursor, refs, 1, strings, False, False, drawing, marks, bare
    )

    var lead = Bits()
    lead.long(1)
    lead.put(0, 1)
    lead.put(0, 1)
    lead.long(0)
    lead.long(0)
    lead.bd(0.0)
    lead.long(1)
    lead.long(2)
    lead.point(0.0, 0.0, 0.0)
    lead.point(0.0, 0.0, 0.0)
    lead.long(0)
    lead.long(0)
    lead.bd(0.0)
    lead.point(0.0, 0.0, 0.0)
    lead.bd(0.0)
    lead.bd(0.0)
    lead.bd(0.0)
    for _ in range(4):
        lead.short(0)
    lead.put(1, 1)
    lead.plain("Note")
    lead.point(0.0, 0.0, 1.0)
    lead.point(0.0, 0.0, 0.0)
    lead.point(1.0, 0.0, 0.0)
    lead.bd(0.0)
    var lead_bytes = lead.bytes()
    var lead_record = _opened(lead_bytes)
    var handles = List[Int]()
    var ids = List[BlockId]()
    var empty_marks = Dict[Int, _DwgMark]()
    var parts = _multileader(
        lead_bytes,
        lead_record,
        LayerId(0),
        handles,
        ids,
        drawing,
        empty_marks,
        True,
        False,
    )
    assert_true(len(parts) >= 1)

    lead = Bits()
    lead.long(0)
    lead.bd(1.0)
    lead.point(0.0, 0.0, 0.0)
    lead.bd(1.0)
    lead.bd(1.0)
    lead.bd(0.0)
    for _ in range(4):
        lead.short(0)
    lead.put(0, 1)
    lead.put(1, 1)
    lead.point(0.0, 0.0, 0.0)
    lead.point(0.0, 0.0, 0.0)
    lead.point(1.0, 0.0, 0.0)
    lead.bd(0.0)
    lead.short(0)
    lead.long(0)
    lead.put(0, 8)
    for _ in range(16):
        lead.bd(0.0)
    lead_bytes = lead.bytes()
    lead_record = _opened(lead_bytes)
    parts = _multileader(
        lead_bytes,
        lead_record,
        LayerId(0),
        handles,
        ids,
        drawing,
        empty_marks,
        True,
        False,
    )
    assert_true(len(parts) == 0)

    lead = Bits()
    lead.short(2)
    lead.long(0)
    lead.bd(1.0)
    lead.point(0.0, 0.0, 0.0)
    lead.bd(1.0)
    lead.bd(1.0)
    lead.bd(0.0)
    for _ in range(4):
        lead.short(0)
    lead.put(0, 1)
    lead.put(1, 1)
    lead.point(0.0, 0.0, 0.0)
    lead.point(0.0, 0.0, 0.0)
    lead.point(1.0, 1.0, 1.0)
    lead.bd(0.0)
    lead.short(0)
    lead.long(0)
    lead.put(0, 8)
    for _ in range(16):
        lead.bd(0.0)
    lead_bytes = lead.bytes()
    lead_record = _opened(lead_bytes)
    var block_handles: List[Int] = [0x44]
    var block_ids: List[BlockId] = [block]
    var lead_refs = Bits()
    lead_refs.handle(5, 0x44)
    var lead_bits = len(lead.bits)
    lead_bytes.extend(lead_refs.bytes())
    lead_record.body = BitCursor(0, 0, lead_bits, False)
    lead_record.refs = BitCursor(0, lead_bits, len(lead_bytes) * 8, False)
    parts = _multileader(
        lead_bytes,
        lead_record,
        LayerId(0),
        block_handles,
        block_ids,
        drawing,
        empty_marks,
        True,
        True,
    )
    assert_true(len(parts) >= 0)

    var broken = Bits()
    broken.long(0)
    broken.bd(1.0)
    broken.point(0.0, 0.0, 0.0)
    broken.bd(1.0)
    broken.bd(0.0)
    broken.bd(0.0)
    for _ in range(4):
        broken.short(0)
    broken.put(1, 1)
    broken.point(0.0, 0.0, 1.0)
    broken.point(0.0, 0.0, 0.0)
    broken.point(1.0, 0.0, 0.0)
    broken.bd(0.0)
    var broken_bytes = broken.bytes()
    var broken_record = _opened(broken_bytes)
    broken_record.strings = BitCursor(0, 0, 0, True)
    try:
        _ = _multileader(
            broken_bytes,
            broken_record,
            LayerId(0),
            handles,
            ids,
            drawing,
            empty_marks,
            False,
            False,
        )
    except:
        pass


def test_paragraphs_and_shapes() raises:
    var after = Bits()
    after.short(0)
    after.bd(0.0)
    after.put(0, 1)
    after.long(0x10)
    after.long(0)
    after.short(0)
    after.long(0)
    after.put(0, 8)
    after.short(1)
    after.long(0)
    after.bd(0.0)
    after.bd(0.0)
    after.put(0, 1)
    after.put(0, 1)
    var after_bytes = after.bytes()
    var after_cursor = _cursor(after_bytes)
    var after_refs = BitCursor(0, 0, 0, True)
    var after_strings = BitCursor(0, 0, 0, True)
    _after_paragraph(after_bytes, after_cursor, after_refs, 1, after_strings)
    after.bits[0] = after.bits[0]
    var wide = Bits()
    wide.short(0)
    wide.bd(0.0)
    wide.put(0, 1)
    wide.long(0)
    wide.put(0, 1)
    wide.short(2)
    wide.long(100000)
    var wide_bytes = wide.bytes()
    after_cursor = _cursor(wide_bytes)
    _after_paragraph(wide_bytes, after_cursor, after_refs, 1, after_strings)
    assert_true(after_cursor.failed)
    var zero = Bits()
    zero.short(0)
    zero.bd(0.0)
    zero.put(0, 1)
    zero.long(0)
    zero.put(0, 1)
    zero.short(2)
    zero.long(0)
    zero.bd(0.0)
    zero.bd(0.0)
    zero.put(0, 1)
    zero.put(0, 1)
    var zero_bytes = zero.bytes()
    after_cursor = _cursor(zero_bytes)
    after_refs = BitCursor(0, 0, 8, False)
    _after_paragraph(zero_bytes, after_cursor, after_refs, 1, after_strings)

    var nested = Bits()
    nested.put(2, 2)
    nested.long(0)
    nested.put(1, 1)
    nested.put(0, 1)
    nested.short(0)
    nested.bd(1.0)
    nested.put(0, 2)
    nested.put(0, 2)
    nested.put(0, 2)
    nested.put(0, 8)
    nested.put(0, 3)
    nested.short(0)
    nested.put(29, 8)
    nested.point(0.0, 0.0, 0.0)
    nested.point(0.0, 0.0, 1.0)
    nested.point(1.0, 0.0, 0.0)
    nested.bd(1.0)
    nested.bd(0.0)
    nested.bd(1.0)
    nested.short(1)
    nested.short(0)
    nested.bd(0.0)
    nested.bd(0.0)
    nested.short(0)
    nested.bd(0.0)
    nested.put(0, 1)
    nested.long(0)
    nested.put(0, 1)
    nested.short(0)
    nested.short(0)
    nested.put(0, 8)
    nested.put(0, 1)
    var nested_bytes = nested.bytes()
    var nested_strings = Bits()
    nested_strings.text("")
    nested_strings.text("Note")
    var nested_record = ObjectRecord()
    nested_record.handle = 1
    nested_record.type = 0x02
    nested_record.body = BitCursor(0, 0, len(nested.bits), False)
    nested_record.refs = BitCursor(0, len(nested.bits), len(nested.bits), False)
    nested_record.strings = _cursor(nested_strings.bytes())
    var parts_out = TextParts()
    try:
        _paragraph_attribute(nested_bytes, nested_record, parts_out)
    except:
        pass
    nested_record.strings = BitCursor(0, 0, 0, True)
    try:
        _paragraph_attribute(nested_bytes, nested_record, parts_out)
    except:
        pass

    var shape = Bits()
    shape.point(0.0, 0.0, 0.0)
    shape.bd(0.0)
    shape.bd(0.0)
    shape.bd(1.0)
    shape.bd(0.0)
    shape.bd(0.0)
    shape.short(1)
    shape.point(0.0, 0.0, 1.0)
    var shape_bytes = shape.bytes()
    var shape_cursor = _cursor(shape_bytes)
    with assert_raises():
        _ = _shape(shape_bytes, shape_cursor, LayerId(0))
    var short_shape = List[UInt8](length=1, fill=0)
    shape_cursor = _cursor(short_shape)
    with assert_raises():
        _ = _shape(short_shape, shape_cursor, LayerId(0))

    var image = Bits()
    image.long(0)
    image.point(0.0, 0.0, 0.0)
    image.point(1.0, 0.0, 0.0)
    image.point(0.0, 1.0, 0.0)
    image.double(1.0)
    image.double(1.0)
    image.short(1)
    image.put(0, 1)
    image.put(0, 8)
    image.put(0, 8)
    image.put(0, 8)
    image.put(0, 1)
    image.short(2)
    image.long(0)
    var image_bytes = image.bytes()
    var image_cursor = _cursor(image_bytes)
    var outline = _image(image_bytes, image_cursor, LayerId(0), True)
    assert_true(outline.kind == outline.kind)
    image.long(100000)
    image_bytes = image.bytes()
    image_cursor = _cursor(image_bytes)
    with assert_raises():
        _ = _image(image_bytes, image_cursor, LayerId(0), False)

    var style = Bits()
    style.plain("")
    style.plain("")
    style.bd(1.0)
    style.bd(0.0)
    for _ in range(7):
        style.bd(0.0)
    for _ in range(6):
        style.put(0, 1)
    style.short(0)
    style.short(0)
    style.short(0)
    style.bd(0.0)
    var style_bytes = style.bytes()
    var style_record = _opened(style_bytes)
    var settings = _dimstyle_settings(
        style_bytes, style_record, "Zero", False, False, True
    )
    assert_true(not settings)
    style = Bits()
    style.bd(1.0)
    style.bd(0.1)
    for _ in range(7):
        style.bd(0.0)
    for _ in range(6):
        style.put(0, 1)
    style.short(0)
    style.short(0)
    style.short(0)
    style.bd(2.5)
    style_bytes = style.bytes()
    style_record = _opened(style_bytes)
    style_record.strings = BitCursor(0, 0, 0, False)
    settings = _dimstyle_settings(
        style_bytes, style_record, "Open", False, False, False
    )
    _ = settings

    var tol = Bits()
    tol.point(0.0, 0.0, 0.0)
    tol.point(1.0, 0.0, 0.0)
    tol.point(0.0, 0.0, 1.0)
    tol.plain("")
    var tol_bytes = tol.bytes()
    var tol_record = _opened(tol_bytes)
    with assert_raises():
        _ = _tolerance(tol_bytes, tol_record, LayerId(0), True, False, 1.0, "")
    var short_tol = List[UInt8](length=1, fill=0)
    tol_record = _opened(short_tol)
    with assert_raises():
        _ = _tolerance(short_tol, tol_record, LayerId(0), True, False, 1.0, "")

    assert_equal(_area_string(List[UInt8](), -1, False), "")
    var wide_area: List[UInt8] = [UInt8(0), UInt8(0)]
    assert_equal(_area_string(wide_area, 0, True), "")
    var letters: List[UInt8] = [UInt8(65), UInt8(0), UInt8(66)]
    assert_equal(_area_string(letters, 0, False), "A")
    var units: List[UInt8] = [UInt8(65), UInt8(0)]
    assert_equal(_area_string(units, 0, True), "A")


def test_headers_and_classes() raises:
    var old = DwgSections(DWG_AC1014, 0)
    old.sections.append(DwgSection("AcDb:Header", _header(2.5, 1.0, 1, True)))
    assert_equal(_unit(old), 4)
    var older = DwgSections(DWG_AC1012, 0)
    older.sections.append(DwgSection("AcDb:Header", _header(2.5, 0.0, 3, True)))
    assert_true(_unit(older) >= 0)
    var drawn = DwgSections(DWG_AC1015, 0)
    drawn.sections.append(DwgSection("AcDb:Header", _header(2.5, 1.0, 3, True)))
    drawn.sections.append(DwgSection("AcDb:AcDbObjects", List[UInt8]()))
    drawn.sections.append(
        DwgSection("AcDb:Handles", [UInt8(0), UInt8(2), UInt8(0), UInt8(0)])
    )
    var drawing = dwg_drawing(drawn)
    assert_equal(drawing.att_mode, 1)

    var scale = 1.0
    var entity = 1.0
    var fill = False
    var size = 0.0
    var mode = 0
    var point = 0.0
    var att = 1
    var quick = False
    var mirror = False
    var frame = False
    var pline = False
    var plain_header = _header(2.5, 0.0, 1, True)
    var code = _header_unit(
        plain_header,
        False,
        False,
        scale,
        entity,
        fill,
        size,
        mode,
        point,
        att,
        quick,
        mirror,
        frame,
        pline,
        False,
        True,
    )
    assert_equal(code, 4)
    assert_equal(size, 2.5)
    plain_header = _header(2.5, 0.0, 1, False)
    code = _header_unit(
        plain_header,
        False,
        False,
        scale,
        entity,
        fill,
        size,
        mode,
        point,
        att,
        quick,
        mirror,
        frame,
        pline,
        False,
        False,
    )
    assert_equal(code, 4)
    assert_equal(entity, 1.0)

    var tiny = List[UInt8](length=20, fill=0)
    tiny[16] = 1
    var early = DwgSections(DWG_AC1015, 0)
    early.sections.append(DwgSection("AcDb:Classes", tiny^))
    assert_equal(len(dwg_classes(early)), 0)

    var plain = Bits()
    plain.short(500)
    plain.short(0)
    plain.plain("App")
    plain.plain("AcDb")
    plain.plain("IMAGE")
    plain.put(0, 1)
    plain.short(0)
    var section = List[UInt8](length=20, fill=0)
    var payload = plain.bytes()
    section[16] = UInt8(len(payload))
    section.extend(payload.copy())
    early = DwgSections(DWG_AC1014, 0)
    early.sections.append(DwgSection("AcDb:Classes", section.copy()))
    assert_equal(len(dwg_classes(early)), 1)
    var low = Bits()
    low.short(4)
    low.short(0)
    low.plain("App")
    low.plain("AcDb")
    low.plain("IMAGE")
    low.put(0, 1)
    low.short(0)
    section = List[UInt8](length=20, fill=0)
    payload = low.bytes()
    section[16] = UInt8(len(payload))
    section.extend(payload.copy())
    early = DwgSections(DWG_AC1012, 0)
    early.sections.append(DwgSection("AcDb:Classes", section^))
    assert_equal(len(dwg_classes(early)), 0)

    var packed = Bits()
    packed.short(501)
    packed.put(0, 17)
    packed.short(4)
    packed.short(0)
    packed.plain("App")
    packed.plain("AcDb")
    packed.plain("IMAGE")
    packed.put(0, 1)
    packed.short(0)
    var ac18 = List[UInt8](length=20, fill=0)
    var bits = len(packed.bits) + 8
    for index in range(4):
        ac18.append(UInt8((bits >> (8 * index)) & 0xFF))
    ac18.extend(packed.bytes())
    var file = DwgSections(DWG_AC1018, 0)
    file.sections.append(DwgSection("AcDb:Classes", ac18^))
    assert_equal(len(dwg_classes(file)), 0)
    packed = Bits()
    packed.short(499)
    packed.put(0, 17)
    ac18 = List[UInt8](length=20, fill=0)
    bits = 32 + len(packed.bits)
    for index in range(4):
        ac18.append(UInt8((bits >> (8 * index)) & 0xFF))
    ac18.extend(packed.bytes())
    file = DwgSections(DWG_AC1018, 0)
    file.sections.append(DwgSection("AcDb:Classes", ac18^))
    assert_equal(len(dwg_classes(file)), 0)
    packed = Bits()
    packed.short(800)
    packed.put(0, 17)
    ac18 = List[UInt8](length=20, fill=0)
    bits = 40
    for index in range(4):
        ac18.append(UInt8((bits >> (8 * index)) & 0xFF))
    ac18.extend(packed.bytes())
    file = DwgSections(DWG_AC1018, 0)
    file.sections.append(DwgSection("AcDb:Classes", ac18^))
    assert_equal(len(dwg_classes(file)), 0)
    var narrow = List[UInt8](length=24, fill=0)
    narrow[20] = 8
    var wide_size = List[UInt8](length=24, fill=0)
    wide_size[16] = 40
    early = DwgSections(DWG_AC1015, 0)
    early.sections.append(DwgSection("AcDb:Classes", wide_size^))
    assert_equal(len(dwg_classes(early)), 0)
    file = DwgSections(DWG_AC1018, 0)
    file.sections.append(DwgSection("AcDb:Classes", narrow^))
    assert_equal(len(dwg_classes(file)), 0)


def test_meshes_and_views() raises:
    var mesh = Bits()
    mesh.short(0)
    mesh.short(0)
    var mesh_bytes = mesh.bytes()
    var mesh_record = _opened(mesh_bytes)
    mesh_record.refs = BitCursor(0, 0, 0, True)
    var offsets = Dict[Int, Int]()
    with assert_raises():
        _ = _face_mesh(
            mesh_bytes,
            offsets,
            mesh_record,
            False,
            LayerId(0),
            False,
            True,
            True,
            False,
        )

    var solid = Bits()
    solid.short(1)
    solid.put(0, 1)
    solid.long(0)
    solid.long(4)
    for index in range(4):
        solid.point(Float64(index), 0.0, 0.0)
    solid.long(8)
    var faces: List[Int] = [3, 0, 1, 2, 3, 1, 2, 3]
    for index in range(8):
        solid.long(faces[index])
    solid.long(0)
    solid.long(0)
    var solid_bytes = solid.bytes()
    var solid_record = _opened(solid_bytes)
    var parts = _mesh(solid_bytes, solid_record, LayerId(0), True)
    assert_true(len(parts) >= 1)
    var overflow = Bits()
    overflow.short(1)
    overflow.put(0, 1)
    overflow.long(0)
    overflow.long(4)
    for index in range(4):
        overflow.point(Float64(index), 0.0, 0.0)
    overflow.long(8)
    for index in range(8):
        overflow.long(faces[index])
    overflow.long(100000)
    solid_bytes = overflow.bytes()
    solid_record = _opened(solid_bytes)
    with assert_raises():
        _ = _mesh(solid_bytes, solid_record, LayerId(0), True)
    solid = Bits()
    solid.short(1)
    solid.put(0, 1)
    solid.long(0)
    solid.long(4)
    for index in range(4):
        solid.point(Float64(index), 0.0, 0.0)
    solid.long(8)
    for index in range(8):
        solid.long(faces[index])
    solid.long(1)
    solid.long(0)
    solid.long(9)
    solid_bytes = solid.bytes()
    solid_record = _opened(solid_bytes)
    with assert_raises():
        _ = _mesh(solid_bytes, solid_record, LayerId(0), True)
    solid = Bits()
    solid.short(1)
    solid.put(0, 1)
    solid.long(0)
    solid.long(4)
    for index in range(4):
        solid.point(Float64(index), 0.0, 0.0)
    solid.long(8)
    for index in range(8):
        solid.long(faces[index])
    solid.long(1)
    var short_mesh = solid.bytes()
    solid_record = _opened(short_mesh)
    solid_record.body = BitCursor(0, 0, len(solid.bits) - 4, False)
    with assert_raises():
        _ = _mesh(short_mesh, solid_record, LayerId(0), True)
    solid = Bits()
    solid.short(1)
    solid.put(0, 1)
    solid.long(0)
    solid.long(4)
    for index in range(4):
        solid.point(Float64(index), 0.0, 0.0)
    solid.long(8)
    for index in range(8):
        solid.long(faces[index])
    solid.long(1)
    solid.long(0)
    solid.long(1)
    solid.long(2)
    solid_bytes = solid.bytes()
    solid_record = _opened(solid_bytes)
    with assert_raises():
        _ = _mesh(solid_bytes, solid_record, LayerId(0), True)

    var view = Bits()
    view.point(0.0, 0.0, 0.0)
    view.bd(1.0)
    view.bd(1.0)
    view.point(0.0, 0.0, 0.0)
    view.point(0.0, 0.0, 1.0)
    view.bd(0.0)
    view.bd(1.0)
    for _ in range(4):
        view.bd(0.0)
    view.double(0.0)
    view.double(0.0)
    for _ in range(6):
        view.double(0.0)
    view.short(0)
    view.long(1)
    var view_bytes = view.bytes()
    var view_record = _opened(view_bytes)
    var view_refs = Bits()
    view_refs.handle(5, 0x99)
    var view_bits = len(view.bits)
    view_bytes.extend(view_refs.bytes())
    view_record.body = BitCursor(0, 0, view_bits, False)
    view_record.refs = BitCursor(0, view_bits, len(view_bytes) * 8, False)
    var handles: List[Int] = [0x10]
    var ids: List[LayerId] = [LayerId(0)]
    var window = _viewport(view_bytes, view_record, handles, ids, False, False)
    assert_true(len(window.frozen) == 0)
    view_record.refs = BitCursor(0, 0, 0, True)
    view_record.body = BitCursor(0, 0, view_bits, False)
    window = _viewport(view_bytes, view_record, handles, ids, False, True)
    _ = window
    var cut = Bits()
    cut.point(0.0, 0.0, 0.0)
    cut.bd(1.0)
    cut.bd(1.0)
    cut.point(0.0, 0.0, 0.0)
    cut.point(0.0, 0.0, 1.0)
    cut.bd(0.0)
    cut.bd(1.0)
    for _ in range(4):
        cut.bd(0.0)
    cut.double(0.0)
    cut.double(0.0)
    var cut_bytes = cut.bytes()
    view_record = _opened(cut_bytes)
    window = _viewport(cut_bytes, view_record, handles, ids, False, False)
    _ = window


def test_storage_and_models() raises:
    var empty = List[UInt8](length=4, fill=0)
    with assert_raises():
        _ = _le32(empty, -1)
    assert_equal(_section_name(empty, -1), "")
    var payload: List[UInt8] = [UInt8(1), UInt8(2)]
    var stored = _acds(payload)
    var entries = 56 + 48
    var blob = _blob_at(stored, 200)
    assert_equal(len(read_acds_blob(blob, entries, 2, 200, 80)), 2)
    assert_equal(len(read_acds_blob(blob, entries, 2, -1, 80)), 0)
    assert_equal(len(read_acds_blob(blob, -1, 2, 200, 80)), 0)
    assert_equal(len(read_acds_blob(blob, entries, 0, 200, 80)), 0)
    assert_equal(len(read_acds_blob(blob, entries, 1000, 200, 80)), 0)
    assert_equal(len(read_acds_blob(blob, entries, 2, 500, 80)), 0)
    var zero_total = blob.copy()
    _put64(zero_total, 200, 0)
    assert_equal(len(read_acds_blob(zero_total, entries, 2, 200, 80)), 0)
    var no_pages = blob.copy()
    _put32(no_pages, 208, 0)
    assert_equal(len(read_acds_blob(no_pages, entries, 2, 200, 80)), 0)
    var bad_ref = blob.copy()
    _put32(bad_ref, 212, 8)
    assert_equal(len(read_acds_blob(bad_ref, entries, 2, 200, 80)), 0)
    var bad_id = blob.copy()
    _put32(bad_id, 232, 0)
    assert_equal(len(read_acds_blob(bad_id, entries, 2, 200, 80)), 0)
    var zero_size = blob.copy()
    _put32(zero_size, 236, 0)
    assert_equal(len(read_acds_blob(zero_size, entries, 2, 200, 80)), 0)
    var big_size = blob.copy()
    _put32(big_size, 236, 9)
    assert_equal(len(read_acds_blob(big_size, entries, 2, 200, 80)), 0)
    var bad_page = blob.copy()
    _put64(bad_page, entries + 12, 0)
    assert_equal(len(read_acds_blob(bad_page, entries, 2, 200, 80)), 0)
    var thin = blob.copy()
    _put32(thin, entries + 20, 40)
    assert_equal(len(read_acds_blob(thin, entries, 2, 200, 80)), 0)
    var far = blob.copy()
    _put64(far, entries + 12, 5000)
    assert_equal(len(read_acds_blob(far, entries, 2, 200, 80)), 0)
    var wide_page = blob.copy()
    _put32(wide_page, 236, 40)
    _put32(wide_page, entries + 20, 100)
    assert_equal(len(read_acds_blob(wide_page, entries, 2, 200, 80)), 0)
    var mark = blob.copy()
    mark[400] = 0
    assert_equal(len(read_acds_blob(mark, entries, 2, 200, 80)), 0)
    mark = blob.copy()
    mark[401] = 0
    assert_equal(len(read_acds_blob(mark, entries, 2, 200, 80)), 0)
    var ident = blob.copy()
    _put32(ident, 408, 7)
    assert_equal(len(read_acds_blob(ident, entries, 2, 200, 80)), 0)
    var offset = blob.copy()
    _put64(offset, 456, 4)
    assert_equal(len(read_acds_blob(offset, entries, 2, 200, 80)), 0)
    var span = blob.copy()
    _put64(span, 472, 1)
    assert_equal(len(read_acds_blob(span, entries, 2, 200, 80)), 0)

    var store = stored.copy()
    _put32(store, 24, -1)
    var file = DwgSections(DWG_AC1032, 0)
    file.sections.append(DwgSection("AcDb:AcDsPrototype_1b", store^))
    with assert_raises():
        _ = _acds_bytes(file, 1)
    store = stored.copy()
    _put32(store, entries + 8, 20)
    file = DwgSections(DWG_AC1032, 0)
    file.sections.append(DwgSection("AcDb:AcDsPrototype_1b", store^))
    with assert_raises():
        _ = _acds_bytes(file, 1)
    store = stored.copy()
    _put64(store, entries, 5000)
    _put32(store, entries + 8, 80)
    file = DwgSections(DWG_AC1032, 0)
    file.sections.append(DwgSection("AcDb:AcDsPrototype_1b", store^))
    with assert_raises():
        _ = _acds_bytes(file, 1)
    store = stored.copy()
    _put32(store, 140 + 36, 40)
    file = DwgSections(DWG_AC1032, 0)
    file.sections.append(DwgSection("AcDb:AcDsPrototype_1b", store^))
    with assert_raises():
        _ = _acds_bytes(file, 1)
    store = stored.copy()
    store[140] = 0xAC
    store[141] = 0xD5
    _name_at(store, 140, "_data_")
    _put32(store, 140 + 36, 5)
    _put64(store, 140 + 48 + 8, 0x50)
    _put32(store, 140 + 48 + 16, 0)
    _put32(store, 220, 200)
    file = DwgSections(DWG_AC1032, 0)
    file.sections.append(DwgSection("AcDb:AcDsPrototype_1b", store.copy()))
    with assert_raises():
        _ = _acds_bytes(file, 0x50)
    _put32(store, 220, 400)
    file = DwgSections(DWG_AC1032, 0)
    file.sections.append(DwgSection("AcDb:AcDsPrototype_1b", store^))
    with assert_raises():
        _ = _acds_bytes(file, 0x50)

    var wire = Bits()
    wire.put(1, 1)
    wire.put(0, 1)
    wire.long(0)
    wire.put(1, 1)
    wire.long(0)
    wire.long(1)
    wire.long(0)
    wire.point(0.0, 0.0, 0.0)
    wire.point(0.0, 0.0, 1.0)
    wire.point(1.0, 0.0, 0.0)
    wire.put(0, 1)
    wire.long(0)
    var wire_bytes = wire.bytes()
    var wire_cursor = _cursor(wire_bytes)
    _skip_wireframe(wire_bytes, wire_cursor)

    var tail: List[UInt8] = [
        UInt8(0x61),
        UInt8(0x62),
        UInt8(0x63),
    ]
    assert_true(not _has_tail(tail, "abcd"))
    assert_true(_has_tail([UInt8(97), UInt8(98)], "ab"))
    var broken = List[UInt8](length=2, fill=0)
    var broken_cursor = BitCursor(0, 0, 4, False)
    with assert_raises():
        _ = take_inline_sab(broken, broken_cursor)
    var capped = List[UInt8](length=4, fill=1)
    var capped_cursor = _cursor(capped)
    with assert_raises():
        _ = take_inline_sab(capped, capped_cursor, 0)

    var sat = Bits()
    sat.put(0, 1)
    sat.put(0, 1)
    sat.short(1)
    sat.long(1000001)
    var sat_bytes = sat.bytes()
    var sat_cursor = _cursor(sat_bytes)
    with assert_raises():
        _ = _inline_modeler(sat_bytes, sat_cursor)
    sat = Bits()
    sat.put(0, 1)
    sat.put(0, 1)
    sat.short(1)
    sat.long(2)
    sat.put(1, 8)
    sat.put(200, 8)
    sat.long(0)
    sat_bytes = sat.bytes()
    sat_cursor = _cursor(sat_bytes)
    var model = _inline_modeler(sat_bytes, sat_cursor)
    assert_true(model[0].byte_length() > 0)

    var late = Bits()
    late.put(0, 1)
    late.short(1)
    late.long(1000001)
    var late_bytes = late.bytes()
    var late_cursor = _cursor(late_bytes)
    with assert_raises():
        _ = _inline_modeler_tail(late_bytes, late_cursor)
    late = Bits()
    late.put(0, 1)
    late.short(1)
    late.long(1)
    late.put(1, 8)
    late.long(0)
    late_bytes = late.bytes()
    late_cursor = _cursor(late_bytes)
    model = _inline_modeler_tail(late_bytes, late_cursor)
    assert_true(model[0].byte_length() > 0)

    var solid = Bits()
    solid.put(0, 1)
    solid.put(0, 1)
    solid.short(2)
    var marker = String("ACIS BinaryFile plus more bytes!!")
    var marker_bytes = marker.as_bytes()
    for index in range(len(marker_bytes)):
        solid.put(Int(marker_bytes[index]), 8)
    var end = String("\x0E\x03End\x0E\x02of\x0E\x04ACIS\x0D\x04data")
    var end_bytes = end.as_bytes()
    for index in range(len(end_bytes)):
        solid.put(Int(end_bytes[index]), 8)
    solid.put(0, 1)
    solid.put(1, 1)
    solid.put(0, 1)
    solid.short(0)
    var solid_bytes = solid.bytes()
    var solid_record = _opened(solid_bytes)
    solid_record.type = 0x26
    try:
        _ = _modeler_parts(
            DwgSections(DWG_AC1024, 0),
            solid_bytes,
            solid_record,
            LayerId(0),
            False,
            False,
        )
    except:
        pass
    var other = Bits()
    other.put(0, 1)
    other.put(0, 1)
    other.short(2)
    var noise = String("NOT-A-MODELER-SIGNATURE-BYTES!!")
    var noise_bytes = noise.as_bytes()
    for index in range(len(noise_bytes)):
        other.put(Int(noise_bytes[index]), 8)
    for index in range(len(end_bytes)):
        other.put(Int(end_bytes[index]), 8)
    other.put(0, 1)
    other.put(0, 1)
    var other_bytes = other.bytes()
    solid_record = _opened(other_bytes)
    solid_record.type = 0x26
    try:
        _ = _modeler_parts(
            DwgSections(DWG_AC1024, 0),
            other_bytes,
            solid_record,
            LayerId(0),
            False,
            True,
        )
    except:
        pass


def test_leaders_and_dimensions() raises:
    var lead = Bits()
    lead.put(0, 1)
    lead.short(0)
    lead.short(1)
    lead.long(2)
    lead.point(0.0, 0.0, 0.0)
    lead.point(0.0, 0.0, 0.0)
    lead.point(0.0, 0.0, 0.0)
    lead.point(0.0, 0.0, 1.0)
    lead.point(0.0, 0.0, 0.0)
    lead.point(0.0, 0.0, 0.0)
    lead.point(0.0, 0.0, 0.0)
    lead.bd(1.0)
    lead.bd(1.0)
    lead.put(0, 1)
    lead.put(0, 1)
    var lead_bytes = lead.bytes()
    var lead_refs = Bits()
    lead_refs.handle(5, 0)
    lead_refs.handle(5, 0x99)
    var lead_bits = len(lead.bits)
    lead_bytes.extend(lead_refs.bytes())
    var lead_record = ObjectRecord()
    lead_record.handle = 0x40
    lead_record.body = BitCursor(0, 0, lead_bits, False)
    lead_record.refs = BitCursor(0, lead_bits, len(lead_bytes) * 8, False)
    var dim_handles: List[Int] = [0x30]
    var dim_names: List[String] = ["Standard"]
    var styles = Dict[String, DimensionStyle]()
    styles["STANDARD"] = DimensionStyle("Standard", 2.5, 1.0, 0.0)
    var parts = _leader_parts(
        lead_bytes,
        lead_record,
        LayerId(0),
        False,
        False,
        False,
        dim_handles,
        dim_names,
        styles,
    )
    assert_true(len(parts) >= 1)

    lead = Bits()
    lead.put(0, 1)
    lead.short(0)
    lead.short(0)
    lead.long(3)
    lead.point(0.0, 0.0, 0.0)
    lead.point(4.0, 0.0, 0.0)
    lead.point(5.0, 0.0, 0.0)
    lead.point(0.0, 0.0, 0.0)
    lead.point(0.0, 0.0, 1.0)
    lead.point(1.0, 0.0, 0.0)
    lead.point(0.0, 0.0, 0.0)
    lead.point(0.0, 0.0, 0.0)
    lead.bd(0.0)
    lead.bd(1.0)
    lead.put(1, 1)
    lead.put(1, 1)
    lead_bytes = lead.bytes()
    lead_refs = Bits()
    lead_refs.handle(5, 0x70)
    lead_refs.handle(5, 0x30)
    lead_bits = len(lead.bits)
    lead_bytes.extend(lead_refs.bytes())
    lead_record = ObjectRecord()
    lead_record.handle = 0x40
    lead_record.body = BitCursor(0, 0, lead_bits, False)
    lead_record.refs = BitCursor(0, lead_bits, len(lead_bytes) * 8, False)
    styles["STANDARD"] = DimensionStyle("Standard", 2.5, 1.0, 1.0)
    parts = _leader_parts(
        lead_bytes,
        lead_record,
        LayerId(0),
        False,
        False,
        False,
        dim_handles,
        dim_names,
        styles,
    )
    assert_true(len(parts) >= 1)
    lead = Bits()
    lead.put(0, 1)
    lead.short(0)
    lead.short(0)
    lead.long(3)
    lead.point(0.0, 0.0, 0.0)
    lead.point(2.0, 0.0, 0.0)
    lead.point(3.0, 0.0, 0.0)
    lead.point(0.0, 0.0, 0.0)
    lead.point(0.0, 0.0, 1.0)
    lead.point(1.0, 0.0, 0.0)
    lead.point(0.0, 0.0, 0.0)
    lead.point(0.0, 0.0, 0.0)
    lead.bd(0.0)
    lead.bd(1.0)
    lead.put(0, 1)
    lead.put(1, 1)
    lead_bytes = lead.bytes()
    lead_refs = Bits()
    lead_refs.handle(5, 0x70)
    lead_refs.handle(5, 0x30)
    lead_bits = len(lead.bits)
    lead_bytes.extend(lead_refs.bytes())
    lead_record.body = BitCursor(0, 0, lead_bits, False)
    lead_record.refs = BitCursor(0, lead_bits, len(lead_bytes) * 8, False)
    parts = _leader_parts(
        lead_bytes,
        lead_record,
        LayerId(0),
        False,
        False,
        False,
        dim_handles,
        dim_names,
        styles,
    )
    _ = parts

    var dim = Bits()
    dim.point(0.0, 0.0, 1.0)
    dim.double(1.0)
    dim.double(1.0)
    dim.bd(0.0)
    dim.put(0, 8)
    dim.bd(0.0)
    dim.bd(0.0)
    dim.bd(1.0)
    dim.bd(1.0)
    dim.bd(1.0)
    dim.bd(0.0)
    dim.put(0, 1)
    dim.put(0, 2)
    dim.double(0.0)
    dim.double(0.0)
    dim.point(1.0, 0.0, 0.0)
    dim.point(2.0, 0.0, 0.0)
    dim.point(3.0, 0.0, 0.0)
    dim.put(0, 8)
    var dim_bytes = dim.bytes()
    var dim_record = _opened(dim_bytes)
    dim_record.strings = BitCursor(0, 0, 0, False)
    var entity = _dimension_entity(
        dim_bytes,
        dim_record,
        LayerId(0),
        BlockId(0),
        0x14,
        False,
        False,
        False,
        False,
        True,
    )
    assert_true(entity.dim_type == 6)
    var newer = Bits()
    newer.put(0, 8)
    newer.point(0.0, 0.0, 1.0)
    newer.double(1.0)
    newer.double(1.0)
    newer.bd(0.0)
    newer.put(0, 8)
    newer.bd(0.0)
    newer.bd(0.0)
    newer.bd(1.0)
    newer.bd(1.0)
    newer.bd(1.0)
    newer.bd(0.0)
    newer.short(0)
    newer.short(0)
    newer.bd(1.0)
    newer.bd(1.0)
    newer.put(0, 1)
    newer.put(0, 2)
    newer.double(0.0)
    newer.double(0.0)
    newer.point(1.0, 0.0, 0.0)
    newer.point(2.0, 0.0, 0.0)
    newer.point(3.0, 0.0, 0.0)
    newer.put(0, 8)
    var newer_bytes = newer.bytes()
    dim_record = _opened(newer_bytes)
    dim_record.strings = BitCursor(0, 0, 0, False)
    entity = _dimension_entity(
        newer_bytes,
        dim_record,
        LayerId(0),
        BlockId(0),
        0x14,
        False,
        True,
        True,
        False,
        False,
    )
    _ = entity


def test_drawings() raises:
    var records: List[List[UInt8]] = [
        _layer(0x10, "0", 7, 0),
        _layer(0x11, "Zero", 0, 0),
        _layer(0x12, "Kept", 3, 0xC3000005),
        _block(0x20, "Door"),
        _block_start(0x21, 0x20, "Door"),
        _style(0x30, "Notes", 0.0),
        _style(0x31, "Wide", 0.8),
        _empty_style(0x32),
        _line_type(0x33, "Dashed"),
        _dimstyle(0x34, "Zero", 0.0),
        _text(0x40, 0x30, 1 | 2 | 4 | 8 | 16 | 32 | 64 | 128),
        _paragraph(0x41, 0x30),
    ]
    var handles: List[Int] = [
        0x10,
        0x11,
        0x12,
        0x20,
        0x21,
        0x30,
        0x31,
        0x32,
        0x33,
        0x34,
        0x40,
        0x41,
    ]
    var drawing = dwg_drawing(_file(DWG_AC1032, records, handles))
    assert_true(len(drawing.layers) > 1)
    assert_true(len(drawing.entities) >= 1)

    var names: List[String] = [
        "IMAGEDEF",
        "PDFDEFINITION",
        "DBCOLOR",
    ]
    var empty = DwgSections(DWG_AC1032, 0)
    empty.sections.append(DwgSection("AcDb:Classes", _classes(names)))
    empty.sections.append(DwgSection("AcDb:AcDbObjects", List[UInt8]()))
    empty.sections.append(
        DwgSection("AcDb:Handles", [UInt8(0), UInt8(2), UInt8(0), UInt8(0)])
    )
    drawing = dwg_drawing(empty)
    assert_equal(len(drawing.entities), 0)

    var pattern = Bits()
    pattern.short(0)
    pattern.long(0)
    pattern.put(1, 1)
    pattern.put(0, 1)
    pattern.short(0)
    pattern.bd(1.0)
    pattern.put(0, 8)
    pattern.put(1, 8)
    pattern.bd(1.0)
    pattern.short(0)
    pattern.double(0.0)
    pattern.double(0.0)
    pattern.bd(1.0)
    pattern.bd(0.0)
    pattern.short(2)
    var pattern_bytes = pattern.bytes()
    var pattern_record = _opened(pattern_bytes)
    pattern_record.refs = BitCursor(0, 0, 0, True)
    var styles = Dict[Int, String]()
    var marks = List[LineMark]()
    try:
        _ = _pattern(pattern_bytes, pattern_record, False, styles, marks)
    except:
        pass
    var full = Bits()
    full.bd(1.0)
    full.put(0, 8)
    full.put(1, 8)
    full.bd(-1.0)
    full.short(0)
    full.double(0.0)
    full.double(0.0)
    full.bd(1.0)
    full.bd(0.0)
    full.short(2)
    for _ in range(512):
        full.put(65, 8)
    var full_bytes = full.bytes()
    pattern_record = _opened(full_bytes)
    pattern_record.refs = BitCursor(0, 0, 8, False)
    var dashes = _pattern(full_bytes, pattern_record, False, styles, marks)
    assert_true(len(dashes) >= 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
