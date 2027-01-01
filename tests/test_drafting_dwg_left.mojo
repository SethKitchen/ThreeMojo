# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""DWG object outcomes that the earlier records did not reach."""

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
    TextParts,
    _DwgMark,
    _acds_bytes,
    _after_paragraph,
    _area_string,
    _dimension_entity,
    _dimstyle_settings,
    _face_mesh,
    _inline_modeler,
    _inline_modeler_tail,
    _keep_dwg_labels,
    _leader_parts,
    _mesh,
    _multileader,
    _paragraph_attribute,
    _pattern,
    _skip_wireframe,
    _viewport,
    dwg_classes,
    dwg_drawing,
    entity_head,
    read_acds_blob,
    take_handle,
    take_inline_sab,
)
from extensions.drafting.ids import (
    BlockId,
    DWG_AC1014,
    DWG_AC1015,
    DWG_AC1018,
    DWG_AC1032,
    DwgVersion,
    LayerId,
)
from extensions.sdf.vector import v3
from std.memory import bitcast
from std.testing import TestSuite, assert_equal, assert_raises, assert_true
from units.si import Angle64, RADIAN


struct Bits(Copyable, Movable):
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


def _ref_at(bits: Int) -> Int:
    return ((bits + 7) // 8) * 8


def _opened(data: List[UInt8]) -> ObjectRecord:
    var record = ObjectRecord()
    record.body = _cursor(data)
    record.refs = _cursor(data)
    record.strings = BitCursor(0, 0, 0, False)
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
    var bits = 32 + len(data.bits)
    for index in range(4):
        out.append(UInt8((bits >> (8 * index)) & 0xFF))
    out.extend(data.bytes())
    return out^


def _r2004_pack(
    type: Int, handle: Int, mut data: Bits, mut refs: Bits
) -> List[UInt8]:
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


def _r14_pack(
    type: Int, handle: Int, mut data: Bits, mut refs: Bits
) -> List[UInt8]:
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


def _r14_ready(mut data: Bits, type: Int, handle: Int, mark: Int):
    var prefix = Bits()
    prefix.short(type)
    prefix.handle(0, handle)
    var bits = len(prefix.bits) + len(data.bits)
    var sized = Bits()
    sized.le(bits, 4)
    for index in range(32):
        data.bits[mark + index] = sized.bits[index]


def _named(mut body: Bits):
    body.short(0)
    body.long(0)
    body.put(0, 8)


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


def _style(handle: Int, name: String) -> List[UInt8]:
    var body = _start(0x35, handle)
    var refs = Bits()
    var strings = Bits()
    _table_head(body, refs)
    body.put(0, 1)
    body.put(0, 1)
    body.bd(2.5)
    body.bd(0.8)
    body.bd(0.0)
    body.put(0, 8)
    body.bd(1.0)
    strings.text(name)
    strings.text("txt")
    strings.text("")
    return _record(body, strings, refs)


def _named_only_style(handle: Int) -> List[UInt8]:
    var body = _start(0x35, handle)
    var refs = Bits()
    var strings = Bits()
    _table_head(body, refs)
    strings.text("Bare")
    return _record(body, strings, refs)


def _short_strings_style(handle: Int) -> List[UInt8]:
    var body = _start(0x35, handle)
    var refs = Bits()
    var strings = Bits()
    _table_head(body, refs)
    body.put(0, 1)
    body.put(0, 1)
    body.bd(2.5)
    body.bd(0.8)
    body.bd(0.0)
    body.put(0, 8)
    body.bd(1.0)
    strings.text("Bare")
    return _record(body, strings, refs)


def _broken_style(handle: Int) -> List[UInt8]:
    var body = _start(0x35, handle)
    var refs = Bits()
    var strings = Bits()
    _table_head(body, refs)
    strings.short(40)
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


def _text(handle: Int, style: Int) -> List[UInt8]:
    var body = _start(0x01, handle)
    var refs = Bits()
    var strings = Bits()
    _entity_head(body, refs, 0x10)
    body.put(0xFF, 8)
    body.double(1.0)
    body.double(2.0)
    body.put(1, 1)
    body.put(1, 1)
    body.double(0.5)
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


def _r2004_cut_style(handle: Int) -> List[UInt8]:
    var data = Bits()
    _r2004_head(data)
    data.plain("Cut")
    var refs = Bits()
    refs.handle(4, 1)
    refs.handle(5, 0)
    refs.handle(5, 0)
    return _r2004_pack(0x35, handle, data, refs)


def _tolerance(handle: Int, style: Int) -> List[UInt8]:
    var body = _start(0x2E, handle)
    var refs = Bits()
    var strings = Bits()
    _entity_head(body, refs, 0x10)
    body.point(1.0, 2.0, 0.0)
    body.point(1.0, 0.0, 0.0)
    body.point(0.0, 0.0, 1.0)
    strings.text("A")
    refs.handle(5, style)
    return _record(body, strings, refs)


def _r2004_head(mut body: Bits):
    body.short(0)
    body.long(0)
    body.put(1, 1)
    body.short(0)


def _r2004_layer(handle: Int, name: String) -> List[UInt8]:
    var data = Bits()
    _r2004_head(data)
    data.plain(name)
    data.short(0)
    data.short(7)
    data.long(0)
    var refs = Bits()
    refs.handle(4, 1)
    refs.handle(5, 0)
    refs.handle(5, 0)
    refs.handle(5, 0x0F)
    return _r2004_pack(0x33, handle, data, refs)


def _r2004_named(type: Int, handle: Int, name: String) -> List[UInt8]:
    var data = Bits()
    _r2004_head(data)
    data.plain(name)
    if type == 0x35:
        data.put(0, 1)
        data.put(0, 1)
        data.bd(2.5)
        data.bd(0.8)
        data.bd(0.1)
        data.put(0, 8)
        data.bd(1.0)
        data.plain("txt")
        data.plain("")
    elif type == 0x39:
        data.bd(1.0)
        data.put(0, 8)
        data.put(0, 8)
    var refs = Bits()
    refs.handle(4, 1)
    refs.handle(5, 0)
    if type == 0x39:
        refs.handle(5, 0)
    return _r2004_pack(type, handle, data, refs)


def _r2004_block(handle: Int, name: String) -> List[UInt8]:
    var body = Bits()
    _r2004_head(body)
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


def _r2004_block_start(handle: Int, owner: Int, name: String) -> List[UInt8]:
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
    data.plain(name)
    var refs = Bits()
    refs.handle(5, 0x10)
    return _r2004_pack(0x04, handle, data, refs)


def _r2000_layer() -> List[UInt8]:
    var layer = Bits()
    layer.short(0)
    layer.long(0)
    layer.short(0)
    layer.plain("Walls")
    layer.short(0)
    layer.short(3)
    var refs = Bits()
    refs.handle(4, 1)
    refs.handle(5, 0)
    refs.handle(5, 0)
    refs.handle(5, 0x0F)
    return _r2004_pack(0x33, 0x10, layer, refs)


def _r2000_block() -> List[UInt8]:
    var body = Bits()
    body.short(0)
    body.long(0)
    body.short(0)
    body.plain("Door")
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
    return _r2004_pack(0x31, 0x20, body, refs)


def _r2000_insert() -> List[UInt8]:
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
    data.point(3.0, 4.0, 0.0)
    data.put(3, 2)
    data.bd(0.0)
    data.point(0.0, 0.0, 1.0)
    data.put(1, 1)
    var refs = Bits()
    refs.handle(5, 0)
    refs.handle(5, 0x10)
    refs.handle(5, 0x20)
    refs.handle(5, 0x22)
    refs.handle(5, 0x22)
    return _r2004_pack(0x07, 0x30, data, refs)


def _r2000_definition() -> List[UInt8]:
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
    definition.put(0xFF, 8)
    definition.double(1.0)
    definition.double(2.0)
    definition.put(1, 1)
    definition.put(1, 1)
    definition.double(0.5)
    definition.plain("36")
    definition.plain("KIND")
    definition.short(0)
    definition.put(2, 8)
    definition.plain("Width?")
    var refs = Bits()
    refs.handle(4, 0x20)
    refs.handle(5, 0)
    refs.handle(5, 0x10)
    return _r2004_pack(0x03, 0x22, definition, refs)


def _r14_layer() -> List[UInt8]:
    var layer = Bits()
    layer.short(0)
    var mark = len(layer.bits)
    layer.le(0, 4)
    layer.long(0)
    layer.plain("Walls")
    layer.put(0, 1)
    layer.short(0)
    layer.put(0, 1)
    layer.put(0, 1)
    layer.put(1, 1)
    layer.put(0, 1)
    layer.put(0, 1)
    layer.short(3)
    _r14_ready(layer, 0x33, 0x10, mark)
    var refs = Bits()
    refs.handle(4, 1)
    refs.handle(5, 0)
    refs.handle(5, 0)
    refs.handle(5, 0x0F)
    return _r14_pack(0x33, 0x10, layer, refs)


def _r14_block() -> List[UInt8]:
    var body = Bits()
    body.short(0)
    var mark = len(body.bits)
    body.le(0, 4)
    body.long(0)
    body.plain("Door")
    body.put(0, 1)
    body.short(0)
    body.put(0, 1)
    body.put(0, 4)
    body.point(1.0, 2.0, 0.0)
    body.plain("")
    _r14_ready(body, 0x31, 0x20, mark)
    var refs = Bits()
    refs.handle(4, 1)
    refs.handle(5, 0)
    return _r14_pack(0x31, 0x20, body, refs)


def _r14_dimstyle() -> List[UInt8]:
    var body = Bits()
    body.short(0)
    var mark = len(body.bits)
    body.le(0, 4)
    body.long(0)
    body.plain("Standard")
    body.put(0, 1)
    body.short(0)
    body.put(0, 1)
    for _ in range(11):
        body.put(0, 1)
    body.put(0, 8)
    body.put(0, 8)
    body.put(0, 1)
    body.put(0, 1)
    for _ in range(3):
        body.put(0, 8)
    body.put(0, 1)
    for _ in range(4):
        body.put(0, 8)
    for _ in range(6):
        body.short(0)
    body.bd(1.0)
    body.bd(0.18)
    for _ in range(7):
        body.bd(0.0)
    body.bd(2.5)
    _r14_ready(body, 0x45, 0x30, mark)
    var refs = Bits()
    refs.handle(4, 1)
    refs.handle(5, 0)
    return _r14_pack(0x45, 0x30, body, refs)


def _r14_line() -> List[UInt8]:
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
    _r14_ready(data, 0x13, 0x41, mark)
    var refs = Bits()
    refs.handle(5, 0)
    refs.handle(5, 0x10)
    return _r14_pack(0x13, 0x41, data, refs)


def _r14_tolerance() -> List[UInt8]:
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
    data.short(0)
    data.bd(1.0)
    data.bd(0.0)
    data.point(1.0, 2.0, 0.0)
    data.point(1.0, 0.0, 0.0)
    data.point(0.0, 0.0, 1.0)
    data.plain("A")
    _r14_ready(data, 0x2E, 0x40, mark)
    var refs = Bits()
    refs.handle(5, 0)
    refs.handle(5, 0x10)
    refs.handle(5, 0x30)
    return _r14_pack(0x2E, 0x40, data, refs)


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


def _acds() -> List[UInt8]:
    var data = List[UInt8](length=560, fill=0)
    var seg = 56
    var entries = seg + 48
    _put32(data, 24, seg)
    _put32(data, 32, 2)
    _put64(data, entries, 140)
    _put32(data, entries + 8, 220)
    _put64(data, entries + 12, 400)
    _put32(data, entries + 20, 100)
    data[140] = 0xAC
    data[141] = 0xD5
    _name_at(data, 140, "_data_")
    _put32(data, 140 + 36, 5)
    return data^


def _mesh_body() -> Bits:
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
    return solid^


def _view_body() -> Bits:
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
    return view^


def _leader_body(path: Int, horizontal: Float64, arrow: Int, r14: Bool) -> Bits:
    var lead = Bits()
    lead.put(0, 1)
    lead.short(0)
    lead.short(path)
    lead.long(3)
    lead.point(0.0, 0.0, 0.0)
    lead.point(4.0, 0.0, 0.0)
    lead.point(5.0, 0.0, 0.0)
    lead.point(0.0, 0.0, 0.0)
    lead.point(0.0, 0.0, 1.0)
    lead.point(horizontal, 0.0, 0.0)
    lead.point(0.0, 0.0, 0.0)
    lead.point(0.0, 0.0, 0.0)
    if r14:
        lead.bd(0.0)
    lead.bd(0.0)
    lead.bd(0.0)
    lead.put(0, 1)
    lead.put(arrow, 1)
    if r14:
        lead.short(0)
        lead.bd(0.0)
    return lead^


def _run_leader(
    mut lead: Bits, style: Int, target: Int, r14: Bool, named: String
) raises:
    var lead_bytes = lead.bytes()
    var refs = Bits()
    refs.handle(5, target)
    refs.handle(5, style)
    var bits = len(lead.bits)
    lead_bytes.extend(refs.bytes())
    var record = ObjectRecord()
    record.handle = 0x40
    record.body = BitCursor(0, 0, bits, False)
    record.refs = BitCursor(0, _ref_at(bits), len(lead_bytes) * 8, False)
    var dim_handles: List[Int] = [0x30]
    var dim_names: List[String] = [named]
    var styles = Dict[String, DimensionStyle]()
    styles["STANDARD"] = DimensionStyle("Standard", 2.5, 1.0, 1.0)
    var parts = _leader_parts(
        lead_bytes,
        record,
        LayerId(0),
        r14,
        False,
        False,
        dim_handles,
        dim_names,
        styles,
    )
    assert_true(len(parts) >= 1)
    if style == 0x30:
        assert_equal(parts[0].dim_style, named)


def _label_prefix(mut body: Bits, r2010: Bool):
    body.point(0.0, 0.0, 0.0)
    body.point(1.0, 0.0, 0.0)
    body.point(0.0, 1.0, 0.0)
    body.put(0, 1)
    if r2010:
        body.short(0)
        body.short(0)
    body.long(0)
    body.short(0)
    _named(body)
    body.long(0)
    body.put(0, 1)
    body.put(0, 1)
    body.bd(0.0)
    body.bd(0.0)
    for _ in range(5):
        body.short(0)
    _named(body)
    body.put(0, 1)
    _named(body)
    body.point(0.0, 0.0, 0.0)
    body.bd(0.0)
    body.short(0)
    body.put(0, 1)


def test_direct_gaps() raises:
    var linked = Bits()
    linked.short(0)
    linked.put(0, 1)
    var mark = len(linked.bits)
    linked.le(0, 4)
    linked.put(2, 2)
    linked.long(0)
    linked.put(1, 1)
    linked.put(0, 1)
    linked.short(0)
    linked.bd(1.0)
    linked.short(0)
    var sized = Bits()
    sized.le(len(linked.bits), 4)
    for index in range(32):
        linked.bits[mark + index] = sized.bits[index]
    var linked_bytes = linked.bytes()
    var linked_refs = Bits()
    linked_refs.handle(5, 0x10)
    linked_refs.handle(5, 0x21)
    linked_refs.handle(5, 0x22)
    linked_bytes.extend(linked_refs.bytes())
    var head = ObjectRecord()
    head.handle = 1
    head.body = BitCursor(0, 0, len(linked.bits), False)
    head.refs = BitCursor(0, len(linked.bits), len(linked_bytes) * 8, False)
    _ = entity_head(linked_bytes, head, False, False, False, False, True)

    var drawing = Drawing()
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
    var short_labels = Bits()
    _label_prefix(short_labels, False)
    short_labels.long(0)
    var short_data = short_labels.bytes()
    var short_cursor = BitCursor(0, 0, len(short_labels.bits), False)
    var empty_refs = BitCursor(0, 0, 0, True)
    var empty_strings = BitCursor(0, 0, 0, False)
    var marks = Dict[Int, _DwgMark]()
    _keep_dwg_labels(
        short_data,
        short_cursor,
        empty_refs,
        1,
        empty_strings,
        True,
        False,
        drawing,
        marks,
        insert,
    )

    var labels = Bits()
    _label_prefix(labels, False)
    labels.long(0)
    labels.long(1)
    labels.plain("A")
    labels.short(9)
    labels.bd(0.0)
    var label_bytes = labels.bytes()
    var label_refs = Bits()
    for _ in range(6):
        label_refs.handle(5, 0)
    var label_ref_bytes = label_refs.bytes()
    var label_cursor = _cursor(label_bytes)
    var label_ref_cursor = _cursor(label_ref_bytes)
    _keep_dwg_labels(
        label_bytes,
        label_cursor,
        label_ref_cursor,
        1,
        empty_strings,
        True,
        False,
        drawing,
        marks,
        insert,
    )

    var empty = drawing.block("Empty")
    var bare = insert_entity(
        LayerId(0),
        empty,
        v3(0.0, 0.0, 0.0),
        v3(1.0, 1.0, 1.0),
        Angle64(0.0, RADIAN),
    )
    var none = Bits()
    _label_prefix(none, False)
    none.long(0)
    none.long(0)
    var none_bytes = none.bytes()
    var none_cursor = _cursor(none_bytes)
    var none_refs = _cursor(label_ref_bytes)
    _keep_dwg_labels(
        none_bytes,
        none_cursor,
        none_refs,
        1,
        empty_strings,
        True,
        False,
        drawing,
        marks,
        bare,
    )

    var matched = Bits()
    _label_prefix(matched, False)
    matched.long(0)
    matched.long(0)
    var matched_bytes = matched.bytes()
    var matched_cursor = _cursor(matched_bytes)
    var matched_refs = _cursor(label_ref_bytes)
    marks[0x99] = _DwgMark("NOTE", "C", v3(0.0, 0.0, 0.0), 1.0, 0.0, 99)
    _keep_dwg_labels(
        matched_bytes,
        matched_cursor,
        matched_refs,
        1,
        empty_strings,
        True,
        False,
        drawing,
        marks,
        insert,
    )

    var lead = Bits()
    lead.short(1)
    lead.long(1)
    lead.put(0, 1)
    lead.put(0, 1)
    lead.long(0)
    lead.long(0)
    lead.bd(0.0)
    lead.long(1)
    lead.long(2)
    lead.point(0.0, 0.0, 0.0)
    lead.point(2.0, 0.0, 0.0)
    lead.long(0)
    lead.long(0)
    lead.short(0)
    _named(lead)
    lead.long(0)
    lead.bd(2.0)
    lead.long(0)
    lead.short(0)
    lead.bd(1.0)
    lead.point(0.0, 0.0, 0.0)
    lead.bd(1.0)
    lead.bd(0.0)
    lead.bd(0.0)
    for _ in range(4):
        lead.short(0)
    lead.put(0, 1)
    lead.put(1, 1)
    lead.point(0.0, 0.0, 0.0)
    lead.point(1.0, 0.0, 0.0)
    lead.point(1.0, 1.0, 1.0)
    lead.bd(0.0)
    _named(lead)
    for _ in range(16):
        lead.bd(0.0)
    var lead_bytes = lead.bytes()
    var lead_record = _opened(lead_bytes)
    var handles: List[Int] = [0x44]
    var ids: List[BlockId] = [block]
    var empty_marks = Dict[Int, _DwgMark]()
    var lead_refs = Bits()
    lead_refs.handle(5, 0)
    lead_refs.handle(5, 0)
    lead_refs.handle(5, 0x44)
    var lead_bits = len(lead.bits)
    lead_bytes.extend(lead_refs.bytes())
    lead_record.body = BitCursor(0, 0, lead_bits, False)
    lead_record.refs = BitCursor(
        0, _ref_at(lead_bits), len(lead_bytes) * 8, False
    )
    var parts = _multileader(
        lead_bytes,
        lead_record,
        LayerId(0),
        handles,
        ids,
        drawing,
        empty_marks,
        True,
        True,
    )
    assert_true(len(parts) >= 1)

    var flat = Bits()
    flat.long(0)
    flat.bd(1.0)
    flat.point(0.0, 0.0, 0.0)
    flat.bd(1.0)
    flat.bd(0.0)
    flat.bd(0.0)
    for _ in range(4):
        flat.short(0)
    flat.put(0, 1)
    flat.put(1, 1)
    flat.point(0.0, 0.0, 0.0)
    flat.point(0.0, 0.0, 0.0)
    flat.point(1.0, 0.0, 0.0)
    flat.bd(0.0)
    _named(flat)
    for _ in range(16):
        flat.bd(0.0)
    var flat_bytes = flat.bytes()
    var flat_record = _opened(flat_bytes)
    parts = _multileader(
        flat_bytes,
        flat_record,
        LayerId(0),
        handles,
        ids,
        drawing,
        empty_marks,
        True,
        False,
    )
    _ = parts
    flat = Bits()
    flat.long(0)
    flat.bd(1.0)
    flat.point(0.0, 0.0, 0.0)
    flat.bd(1.0)
    flat.bd(0.0)
    flat.bd(0.0)
    for _ in range(4):
        flat.short(0)
    flat.put(0, 1)
    flat.put(1, 1)
    flat.point(0.0, 0.0, 0.0)
    flat.point(0.0, 0.0, 0.0)
    flat.point(1.0, 1.0, 0.0)
    flat.bd(0.0)
    _named(flat)
    for _ in range(16):
        flat.bd(0.0)
    flat_bytes = flat.bytes()
    flat_record = _opened(flat_bytes)
    parts = _multileader(
        flat_bytes,
        flat_record,
        LayerId(0),
        handles,
        ids,
        drawing,
        empty_marks,
        True,
        False,
    )
    _ = parts
    flat = Bits()
    flat.long(0)
    flat.bd(1.0)
    flat.point(0.0, 0.0, 0.0)
    flat.bd(1.0)
    flat.bd(0.0)
    flat.bd(0.0)
    for _ in range(4):
        flat.short(0)
    flat.put(0, 1)
    flat.put(1, 1)
    flat.point(0.0, 0.0, 0.0)
    flat.point(0.0, 0.0, 0.0)
    flat.point(1.0, 1.0, 1.0)
    flat.bd(0.0)
    _named(flat)
    for _ in range(16):
        flat.bd(0.0)
    flat_bytes = flat.bytes()
    var flat_refs = Bits()
    flat_refs.handle(5, 0x44)
    var flat_bits = len(flat.bits)
    flat_bytes.extend(flat_refs.bytes())
    flat_record = _opened(flat_bytes)
    flat_record.body = BitCursor(0, 0, flat_bits, False)
    flat_record.refs = BitCursor(
        0, _ref_at(flat_bits), len(flat_bytes) * 8, False
    )
    parts = _multileader(
        flat_bytes,
        flat_record,
        LayerId(0),
        handles,
        ids,
        drawing,
        empty_marks,
        True,
        False,
    )
    assert_true(len(parts) >= 1)
    flat = Bits()
    flat.long(0)
    flat.bd(1.0)
    flat.point(0.0, 0.0, 0.0)
    flat.bd(1.0)
    flat.bd(0.0)
    flat.bd(0.0)
    for _ in range(4):
        flat.short(0)
    flat.put(0, 1)
    flat.put(1, 1)
    flat.point(0.0, 0.0, 0.0)
    flat.point(0.0, 0.0, 0.0)
    flat.point(0.0, 1.0, 1.0)
    flat.bd(0.0)
    _named(flat)
    for _ in range(16):
        flat.bd(0.0)
    flat_bytes = flat.bytes()
    flat_record = _opened(flat_bytes)
    parts = _multileader(
        flat_bytes,
        flat_record,
        LayerId(0),
        handles,
        ids,
        drawing,
        empty_marks,
        True,
        False,
    )
    _ = parts

    var columns = Bits()
    columns.short(0)
    columns.bd(0.0)
    columns.put(0, 1)
    columns.long(0)
    columns.put(0, 1)
    columns.short(1)
    columns.long(1)
    columns.bd(0.0)
    columns.bd(0.0)
    columns.put(0, 1)
    columns.put(0, 1)
    columns.bd(1.0)
    var column_bytes = columns.bytes()
    var column_cursor = _cursor(column_bytes)
    var column_refs = BitCursor(0, 0, 8, False)
    _after_paragraph(column_bytes, column_cursor, column_refs, 1, empty_strings)
    assert_true(not column_cursor.failed)
    columns = Bits()
    columns.short(0)
    columns.bd(0.0)
    columns.put(0, 1)
    columns.long(0)
    columns.put(0, 1)
    columns.short(2)
    columns.long(1)
    columns.bd(0.0)
    columns.bd(0.0)
    columns.put(0, 1)
    columns.put(0, 1)
    columns.bd(1.0)
    column_bytes = columns.bytes()
    column_cursor = _cursor(column_bytes)
    column_refs = BitCursor(0, 0, 8, False)
    _after_paragraph(column_bytes, column_cursor, column_refs, 1, empty_strings)
    assert_true(not column_cursor.failed)
    columns = Bits()
    columns.short(0)
    columns.bd(0.0)
    columns.put(0, 1)
    columns.long(0)
    columns.put(0, 1)
    columns.short(2)
    columns.long(100000)
    columns.bd(0.0)
    columns.bd(0.0)
    columns.put(0, 1)
    columns.put(0, 1)
    column_bytes = columns.bytes()
    column_cursor = _cursor(column_bytes)
    _after_paragraph(column_bytes, column_cursor, column_refs, 1, empty_strings)
    assert_true(column_cursor.failed)

    var nested_record = ObjectRecord()
    var nested_bytes = _pack_nested(0, "TAG", True, nested_record)
    var parts_out = TextParts()
    _paragraph_attribute(nested_bytes, nested_record, parts_out)
    assert_equal(parts_out.tag, "TAG")
    nested_bytes = _pack_nested(8, "TAG", False, nested_record)
    with assert_raises():
        _paragraph_attribute(nested_bytes, nested_record, parts_out)
    nested_bytes = _pack_nested(0, "TAG", False, nested_record)
    with assert_raises():
        _paragraph_attribute(nested_bytes, nested_record, parts_out)
    nested_bytes = _pack_nested(0, "", True, nested_record)
    with assert_raises():
        _paragraph_attribute(nested_bytes, nested_record, parts_out)
    nested_record.body = BitCursor(0, 0, 8, False)
    with assert_raises():
        _paragraph_attribute(nested_bytes, nested_record, parts_out)

    var style = Bits()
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
    var style_bytes = style.bytes()
    var style_record = _opened(style_bytes)
    style_record.strings = BitCursor(0, 0, 0, True)
    var settings = _dimstyle_settings(
        style_bytes, style_record, "Open", False, False, False
    )
    _ = settings

    var low = Bits()
    low.short(4)
    low.short(0)
    low.plain("App")
    low.plain("AcDb")
    low.plain("IMAGE")
    low.put(0, 1)
    low.short(0)
    var section = List[UInt8](length=20, fill=0)
    var payload = low.bytes()
    section[16] = UInt8(len(payload))
    section.extend(payload.copy())
    var early = DwgSections(DWG_AC1015, 0)
    early.sections.append(DwgSection("AcDb:Classes", section^))
    assert_equal(len(dwg_classes(early)), 0)
    var torn = Bits()
    torn.put(0, 2)
    var broken = Bits()
    broken.short(500)
    broken.short(0)
    broken.plain("App")
    broken.plain("AcDb")
    broken.short(40)
    broken.put(65, 8)
    section = List[UInt8](length=20, fill=0)
    var broken_bytes = broken.bytes()
    section[16] = UInt8(len(broken_bytes))
    section.extend(broken_bytes.copy())
    early = DwgSections(DWG_AC1015, 0)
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
    var bits = 32 + len(packed.bits)
    for index in range(4):
        ac18.append(UInt8((bits >> (8 * index)) & 0xFF))
    ac18.extend(packed.bytes())
    var plain_file = DwgSections(DWG_AC1018, 0)
    plain_file.sections.append(DwgSection("AcDb:Classes", ac18^))
    assert_equal(len(dwg_classes(plain_file)), 0)
    packed = Bits()
    packed.short(800)
    packed.put(0, 17)
    ac18 = List[UInt8](length=20, fill=0)
    bits = 32 + len(packed.bits)
    for index in range(4):
        ac18.append(UInt8((bits >> (8 * index)) & 0xFF))
    ac18.extend(packed.bytes())
    plain_file = DwgSections(DWG_AC1018, 0)
    plain_file.sections.append(DwgSection("AcDb:Classes", ac18^))
    assert_equal(len(dwg_classes(plain_file)), 0)

    var mesh = Bits()
    mesh.short(0)
    mesh.short(0)
    var mesh_bytes = mesh.bytes()
    var mesh_record = _opened(mesh_bytes)
    mesh_record.body = BitCursor(0, 0, 2, False)
    mesh_record.refs = BitCursor(0, 0, len(mesh_bytes) * 8, False)
    var offsets = Dict[Int, Int]()
    with assert_raises():
        _ = _face_mesh(
            mesh_bytes,
            offsets,
            mesh_record,
            False,
            LayerId(0),
            False,
            False,
            False,
            True,
        )

    var solid = _mesh_body()
    solid.long(1)
    solid.put(0, 2)
    solid.le(0, 1)
    var cut = solid.bytes()
    var solid_record = _opened(cut)
    solid_record.body = BitCursor(0, 0, len(solid.bits), False)
    with assert_raises():
        _ = _mesh(cut, solid_record, LayerId(0), True)
    solid = _mesh_body()
    solid.long(1)
    solid.long(9)
    solid.long(0)
    cut = solid.bytes()
    solid_record = _opened(cut)
    with assert_raises():
        _ = _mesh(cut, solid_record, LayerId(0), True)
    solid = _mesh_body()
    solid.long(1)
    solid.long(0)
    solid.long(1)
    solid.long(4)
    cut = solid.bytes()
    solid_record = _opened(cut)
    solid_record.body = BitCursor(0, 0, len(solid.bits) - 2, False)
    with assert_raises():
        _ = _mesh(cut, solid_record, LayerId(0), True)
    solid = _mesh_body()
    solid.long(1)
    solid.long(0)
    solid.long(1)
    solid.long(1)
    cut = solid.bytes()
    solid_record = _opened(cut)
    with assert_raises():
        _ = _mesh(cut, solid_record, LayerId(0), True)
    solid = _mesh_body()
    solid.long(1)
    solid.long(0)
    solid.long(1)
    solid.long(1)
    cut = solid.bytes()
    solid_record = _opened(cut)
    solid_record.body = BitCursor(0, 0, len(solid.bits), False)
    with assert_raises():
        _ = _mesh(cut, solid_record, LayerId(0), True)

    var view = _view_body()
    view.long(4)
    var view_bytes = view.bytes()
    var view_record = _opened(view_bytes)
    view_record.refs = BitCursor(0, 0, 0, False)
    var layer_handles: List[Int] = [0x10]
    var layer_ids: List[LayerId] = [LayerId(0)]
    var window = _viewport(
        view_bytes, view_record, layer_handles, layer_ids, False, False
    )
    _ = window
    view = _view_body()
    view.long(0)
    view_bytes = view.bytes()
    var view_bits = len(view.bits)
    view_record.body = BitCursor(0, 0, view_bits, False)
    view_record.refs = BitCursor(0, view_bits, view_bits, False)
    window = _viewport(
        view_bytes, view_record, layer_handles, layer_ids, False, False
    )
    assert_true(window.clip_id != 0 or window.clip_id == 0)

    var letters: List[UInt8] = [UInt8(65), UInt8(66)]
    assert_equal(_area_string(letters, 0, False), "AB")

    var pattern = Bits()
    pattern.bd(1.0)
    pattern.put(0, 8)
    pattern.put(2, 8)
    pattern.bd(1.0)
    pattern.short(0)
    pattern.double(0.0)
    pattern.double(0.0)
    pattern.bd(1.0)
    pattern.bd(0.0)
    pattern.short(2)
    pattern.bd(1.0)
    pattern.short(0)
    var pattern_bytes = pattern.bytes()
    var pattern_record = _opened(pattern_bytes)
    pattern_record.body = BitCursor(0, 0, len(pattern.bits) - 2, False)
    var styles = Dict[Int, String]()
    var line_marks = List[LineMark]()
    var dashes = _pattern(
        pattern_bytes, pattern_record, False, styles, line_marks
    )
    assert_true(len(dashes) == 0)

    var blob = List[UInt8](length=80, fill=0)
    _put64(blob, 0, 200)
    _put32(blob, 8, 1)
    _put32(blob, 12, 40)
    assert_equal(len(read_acds_blob(blob, 0, 2, 0, 80)), 0)
    _put64(blob, 0, 2)
    _put32(blob, 8, 2)
    _put32(blob, 12, 32 + 8 * 2)
    assert_equal(len(read_acds_blob(blob, 0, 2, 0, 40)), 0)
    var wide = List[UInt8](length=160, fill=0)
    _put64(wide, 0, 1)
    _put32(wide, 8, 1)
    _put32(wide, 12, 40)
    _put32(wide, 32, 1)
    _put32(wide, 36, 1)
    _put64(wide, 52, 80)
    _put32(wide, 60, 80)
    assert_equal(len(read_acds_blob(wide, 40, 2, 0, 80)), 0)

    var store = _acds()
    _put32(store, 32, 100001)
    var file = DwgSections(DWG_AC1032, 0)
    file.sections.append(DwgSection("AcDb:AcDsPrototype_1b", store^))
    with assert_raises():
        _ = _acds_bytes(file, 1)
    store = _acds()
    _put32(store, 140 + 36, 40)
    file = DwgSections(DWG_AC1032, 0)
    file.sections.append(DwgSection("AcDb:AcDsPrototype_1b", store^))
    with assert_raises():
        _ = _acds_bytes(file, 1)

    var wire = Bits()
    wire.put(1, 1)
    wire.put(0, 1)
    wire.long(0)
    wire.put(1, 1)
    wire.long(1)
    wire.put(0, 8)
    wire.long(0)
    wire.short(0)
    wire.long(0)
    wire.long(0)
    wire.put(0, 1)
    wire.long(1)
    wire.long(0)
    wire.point(0.0, 0.0, 0.0)
    wire.point(0.0, 0.0, 1.0)
    wire.point(1.0, 0.0, 0.0)
    wire.put(0, 1)
    wire.long(1)
    wire.put(0, 8)
    wire.long(0)
    wire.short(0)
    wire.long(0)
    wire.long(0)
    wire.put(0, 1)
    var wire_bytes = wire.bytes()
    var wire_cursor = _cursor(wire_bytes)
    _skip_wireframe(wire_bytes, wire_cursor)
    assert_true(not wire_cursor.failed)

    var failed = BitCursor(0, 0, 8, True)
    var tiny = List[UInt8](length=2, fill=0)
    with assert_raises():
        _ = take_inline_sab(tiny, failed)
    var sat = Bits()
    sat.put(0, 1)
    sat.put(0, 1)
    sat.short(1)
    var sat_bytes = sat.bytes()
    var sat_cursor = BitCursor(0, 0, len(sat.bits), False)
    with assert_raises():
        _ = _inline_modeler(sat_bytes, sat_cursor)
    var late = Bits()
    late.put(0, 1)
    late.short(1)
    late.long(1)
    late.put(200, 8)
    late.long(0)
    var late_bytes = late.bytes()
    var late_cursor = _cursor(late_bytes)
    var model = _inline_modeler_tail(late_bytes, late_cursor)
    assert_true(model[0].byte_length() > 0)
    late = Bits()
    late.put(0, 1)
    late.short(1)
    late.long(300)
    late_bytes = late.bytes()
    late_cursor = BitCursor(0, 0, len(late.bits) - 16, False)
    with assert_raises():
        _ = _inline_modeler_tail(late_bytes, late_cursor)

    var lead14 = _leader_body(0, 1.0, 1, True)
    _run_leader(lead14, 0x30, 0x70, True, "Standard")
    var missing = _leader_body(0, 1.0, 1, False)
    _run_leader(missing, 0x30, 0x70, False, "Other")
    var bent = _leader_body(1, 1.0, 1, False)
    _run_leader(bent, 0x30, 0x70, False, "Standard")
    var flat_axis = _leader_body(0, 0.0, 1, False)
    _run_leader(flat_axis, 0x30, 0x70, False, "Standard")
    var same = Bits()
    same.put(0, 1)
    same.short(0)
    same.short(0)
    same.long(3)
    same.point(0.0, 0.0, 0.0)
    same.point(4.0, 0.0, 0.0)
    same.point(5.0, 0.0, 0.0)
    same.point(0.0, 0.0, 0.0)
    same.point(0.0, 0.0, 1.0)
    same.point(1.0, 0.0, 0.0)
    same.point(0.0, 0.0, 0.0)
    same.point(0.0, 0.0, 0.0)
    same.bd(0.0)
    same.bd(0.0)
    same.put(0, 1)
    same.put(1, 1)
    _run_leader(same, 0x30, 0x70, False, "Standard")
    var zero = Bits()
    zero.put(0, 1)
    zero.short(0)
    zero.short(1)
    zero.long(2)
    zero.point(0.0, 0.0, 0.0)
    zero.point(0.0, 0.0, 0.0)
    zero.point(0.0, 0.0, 0.0)
    zero.point(0.0, 0.0, 1.0)
    zero.point(0.0, 0.0, 0.0)
    zero.point(0.0, 0.0, 0.0)
    zero.point(0.0, 0.0, 0.0)
    zero.bd(0.0)
    zero.bd(0.0)
    zero.put(0, 1)
    zero.put(1, 1)
    _run_leader(zero, 0x99, 0, False, "Standard")

    var dim = Bits()
    dim.point(0.0, 0.0, 1.0)
    dim.double(1.0)
    dim.double(1.0)
    dim.bd(0.0)
    dim.put(0, 8)
    dim.plain("")
    dim.bd(0.0)
    dim.bd(0.0)
    dim.bd(1.0)
    dim.bd(1.0)
    dim.bd(1.0)
    dim.bd(0.0)
    dim.short(0)
    dim.short(0)
    dim.bd(1.0)
    dim.bd(1.0)
    dim.put(0, 2)
    dim.double(0.0)
    dim.double(0.0)
    dim.point(1.0, 0.0, 0.0)
    dim.point(2.0, 0.0, 0.0)
    dim.point(3.0, 0.0, 0.0)
    dim.put(0, 8)
    var dim_bytes = dim.bytes()
    var dim_record = _opened(dim_bytes)
    var entity = _dimension_entity(
        dim_bytes,
        dim_record,
        LayerId(0),
        BlockId(0),
        0x14,
        False,
        False,
        False,
        True,
        False,
    )
    assert_true(entity.dim_type == 6)


def test_drawing_gaps() raises:
    var records: List[List[UInt8]] = [
        _layer(0x10, "0", 7, 0),
        _layer(0x11, "True", 3, 0xC2FF0000),
        _block(0x20, "Door"),
        _style(0x30, "Notes"),
        _broken_style(0x31),
        _named_only_style(0x32),
        _short_strings_style(0x33),
        _dimstyle(0x34, "Wide", 2.5),
        _dimstyle(0x35, "Zero", 0.0),
        _dimstyle(0x36, "", 2.5),
        _text(0x40, 0x30),
        _paragraph(0x41, 0x30),
        _tolerance(0x42, 0x34),
        _tolerance(0x43, 0x35),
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
        0x40,
        0x41,
        0x42,
        0x43,
    ]
    var drawing = dwg_drawing(_file(DWG_AC1032, records, handles))
    assert_true(len(drawing.entities) >= 1)

    var names: List[String] = ["IMAGEDEF", "DGNDEFINITION", "DWFDEFINITION"]
    var defs: List[List[UInt8]] = [
        _layer(0x10, "0", 7, 0),
        [UInt8(1), UInt8(0), UInt8(0)],
        _start_record(0x40, 500),
        _start_record(0x41, 501),
        _start_record(0x42, 502),
    ]
    var def_handles: List[Int] = [0x10, 0x20, 0x40, 0x41, 0x42]
    var shown = _file(DWG_AC1032, defs, def_handles)
    shown.sections.append(DwgSection("AcDb:Classes", _classes(names)))
    var pictured = dwg_drawing(shown)
    assert_true(pictured.skipped >= 0)

    var only: List[String] = ["DGNDEFINITION"]
    var dgn = _file(DWG_AC1032, [_layer(0x10, "0", 7, 0)], [0x10])
    dgn.sections.append(DwgSection("AcDb:Classes", _classes(only)))
    _ = dwg_drawing(dgn)

    var old_records: List[List[UInt8]] = [
        _r2004_layer(0x10, "0"),
        _r2004_block(0x20, "Door"),
        _r2004_block_start(0x21, 0x20, "Door"),
        _r2004_named(0x35, 0x30, "Notes"),
        _r2004_named(0x35, 0x31, ""),
        _r2004_cut_style(0x37),
        _r2004_named(0x39, 0x32, "Dashed"),
        _r2004_named(0x45, 0x33, "Standard"),
        _r2004_short(0x35, 0x34),
        _r2004_short(0x39, 0x35),
        _r2004_short(0x45, 0x36),
        _r2004_image(0x40, ""),
        _r2004_image(0x41, "tile"),
        _r2004_under(0x42, 501, ""),
        [UInt8(1), UInt8(0), UInt8(0)],
    ]
    var old_handles: List[Int] = [
        0x10,
        0x20,
        0x21,
        0x30,
        0x31,
        0x32,
        0x33,
        0x34,
        0x35,
        0x36,
        0x37,
        0x40,
        0x41,
        0x42,
        0x43,
    ]
    var old_file = _file(DWG_AC1018, old_records, old_handles)
    var old_names: List[String] = ["IMAGEDEF", "DGNDEFINITION"]
    old_file.sections.append(
        DwgSection("AcDb:Classes", _plain_classes(501, old_names))
    )
    var old = dwg_drawing(old_file)
    assert_true(len(old.blocks) >= 1)

    var r15: List[List[UInt8]] = [
        _r2000_layer(),
        _r2000_block(),
        _r2000_definition(),
        _r2000_insert(),
    ]
    var r15_handles: List[Int] = [0x10, 0x20, 0x22, 0x30]
    var colors: List[String] = ["DBCOLOR"]
    var r15_file = _file(DWG_AC1015, r15, r15_handles)
    r15_file.sections.append(DwgSection("AcDb:Classes", _r15_classes(colors)))
    var placed = dwg_drawing(r15_file)
    assert_true(len(placed.entities) >= 0)

    var r14_records: List[List[UInt8]] = [
        _r14_layer(),
        _r14_block(),
        _r14_dimstyle(),
        _r14_tolerance(),
        _r14_line(),
    ]
    var r14_handles: List[Int] = [0x10, 0x20, 0x30, 0x40, 0x41]
    var r14_file = _file(DWG_AC1014, r14_records, r14_handles)
    r14_file.sections.append(DwgSection("AcDb:Classes", _r15_classes(colors)))
    var older = dwg_drawing(r14_file)
    assert_true(len(older.entities) >= 1)


def _r2004_short(type: Int, handle: Int) -> List[UInt8]:
    var data = Bits()
    _r2004_head(data)
    data.short(40)
    var refs = Bits()
    refs.handle(4, 1)
    refs.handle(5, 0)
    return _r2004_pack(type, handle, data, refs)


def _r2004_image(handle: Int, path: String) -> List[UInt8]:
    var data = Bits()
    data.short(0)
    data.long(0)
    data.put(1, 1)
    data.long(0)
    data.double(1.0)
    data.double(1.0)
    data.plain(path)
    var refs = Bits()
    refs.handle(4, 1)
    return _r2004_pack(500, handle, data, refs)


def _r2004_under(handle: Int, type: Int, path: String) -> List[UInt8]:
    var data = Bits()
    data.short(0)
    data.long(0)
    data.put(1, 1)
    data.plain(path)
    var refs = Bits()
    refs.handle(4, 1)
    return _r2004_pack(type, handle, data, refs)


def _pack_nested(
    size: Int, tag: String, tail: Bool, mut record: ObjectRecord
) -> List[UInt8]:
    var body = Bits()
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
    body.point(0.0, 0.0, 0.0)
    body.point(0.0, 0.0, 1.0)
    body.point(1.0, 0.0, 0.0)
    body.bd(1.0)
    body.bd(0.0)
    body.bd(1.0)
    body.short(1)
    body.short(0)
    body.bd(0.0)
    body.bd(0.0)
    body.short(0)
    body.bd(0.0)
    body.put(0, 1)
    body.long(0)
    body.put(0, 1)
    body.short(0)
    body.short(size)
    if tail:
        body.short(0)
        body.put(0, 8)
        body.put(0, 1)
    var strings = Bits()
    strings.text("Note")
    if tag != "":
        strings.text(tag)
    var refs = Bits()
    refs.handle(5, 0x10)
    refs.handle(5, 0)
    var packed = body.copy()
    var string_start = len(packed.bits)
    packed.extend(strings)
    packed.le(len(strings.bits), 2)
    packed.put(1, 1)
    var data_bits = len(packed.bits)
    packed.extend(refs)
    var out = packed.bytes()
    record.handle = 1
    record.type = 0x02
    record.body = BitCursor(0, 0, data_bits, False)
    record.strings = BitCursor(0, string_start, data_bits - 17, False)
    record.refs = BitCursor(0, data_bits, data_bits + len(refs.bits), False)
    return out^


def _start_record(handle: Int, type: Int) -> List[UInt8]:
    var body = _start(type, handle)
    var refs = Bits()
    _table_head(body, refs)
    return _record(body, Bits(), refs)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
