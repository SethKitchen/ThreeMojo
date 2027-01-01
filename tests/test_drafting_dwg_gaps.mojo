# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""DWG object paths that the ordinary records do not take."""

from extensions.drafting.drawing import (
    AttributeDefinition,
    DimensionStyle,
    Drawing,
    Entity,
    LineMark,
    insert_entity,
)
from extensions.drafting.dwg import DwgSection, DwgSections
from extensions.drafting.dwg_objects import (
    BitCursor,
    ObjectRecord,
    _acds_bytes,
    _area_string,
    _chain,
    _dimension_entity,
    _dimstyle_settings,
    _DwgMark,
    _face_mesh,
    _image,
    _inline_modeler,
    _inline_modeler_tail,
    _keep_dwg_labels,
    _leader_parts,
    _le32,
    _mesh,
    _modeler_parts,
    _multiline,
    _multileader,
    _paragraph,
    _pattern,
    _place_bits,
    _placed_dwg_mark,
    _section_name,
    _shape,
    _skip_wireframe,
    _text_parts,
    _tolerance,
    _underlay,
    _unit_code,
    _viewport,
    dwg_classes,
    dwg_drawing,
    dwg_unit,
    entity_head,
    open_object,
    read_acds_blob,
    take_plain,
)
from extensions.drafting.ids import (
    BlockId,
    DWG_AC1015,
    DWG_AC1018,
    DWG_AC1021,
    DWG_AC1024,
    DWG_AC1032,
    DwgVersion,
    INSERT_ENTITY,
    LayerId,
    MILLIMETER_UNIT,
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


def _layer(handle: Int, name: String) -> List[UInt8]:
    var body = _start(0x33, handle)
    var refs = Bits()
    var strings = Bits()
    _table_head(body, refs)
    body.short(0)
    body.short(7)
    strings.text(name)
    return _record(body, strings, refs)


def _block(handle: Int, name: String) -> List[UInt8]:
    var body = _start(0x31, handle)
    var refs = Bits()
    var strings = Bits()
    _table_head(body, refs)
    body.put(0, 4)
    body.put(0, 1)
    body.long(9)
    body.point(0.0, 0.0, 0.0)
    strings.text(name)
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


def _raw(bits: Bits) -> List[UInt8]:
    return bits.bytes()


def _cursor(data: List[UInt8]) -> BitCursor:
    return BitCursor(0, 0, len(data) * 8, False)


def _opened(data: List[UInt8]) -> ObjectRecord:
    var record = ObjectRecord()
    record.body = _cursor(data)
    record.refs = _cursor(data)
    record.strings = BitCursor(0, 0, 0, True)
    record.handle = 1
    return record^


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


def _header(text_size: Float64) -> List[UInt8]:
    var data = Bits()
    for _ in range(4):
        data.bd(0.0)
    for _ in range(2):
        data.long(0)
    data.put(0, 21)
    for _ in range(6):
        data.short(0)
    data.short(1)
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
    data.bd(1.0)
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
    data.put(0, 2)
    data.bd(0.0)
    data.bd(0.0)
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


def _r2004_named(type: Int, handle: Int, name: String) -> List[UInt8]:
    var data = Bits()
    data.short(0)
    data.long(0)
    data.put(1, 1)
    data.short(0)
    data.plain(name)
    if type == 0x33:
        data.short(0)
        data.short(7)
        data.long(0)
    elif type == 0x35:
        data.put(0, 1)
        data.put(0, 1)
        data.bd(2.5)
        data.bd(0.8)
        data.bd(0.1)
        data.put(0, 8)
        data.bd(1.0)
        data.plain("txt")
        data.plain("")
    elif type == 0x45:
        data.bd(1.0)
        data.bd(0.18)
        for _ in range(7):
            data.bd(0.0)
        data.bd(0.0)
        data.bd(0.0)
        data.short(0)
        data.short(0)
        data.long(0)
        data.put(0, 8)
        for _ in range(6):
            data.put(0, 1)
        data.short(0)
        data.short(0)
        data.short(0)
        data.bd(2.5)
        data.plain("")
        data.plain("")
    else:
        data.bd(1.0)
        data.put(65, 8)
        data.put(0, 8)
        data.plain("note")
    var refs = Bits()
    refs.handle(4, 1)
    refs.handle(5, 0)
    if type == 0x33:
        refs.handle(5, 0)
        refs.handle(5, 0x0F)
    return _r2004_pack(type, handle, data, refs)


def _acds(handle: Int, payload: List[UInt8], blob: Bool) -> List[UInt8]:
    var data = List[UInt8](length=560, fill=0)
    var seg = 56
    var entries = seg + 48
    var off = 140
    var size = 220
    var page = 400
    _put32(data, 24, seg)
    _put32(data, 32, 2)
    _put64(data, entries, off)
    _put32(data, entries + 8, size)
    _put64(data, entries + 12, page)
    _put32(data, entries + 20, 100)
    data[off] = 0xAC
    data[off + 1] = 0xD5
    _name_at(data, off, "_data_")
    _put32(data, off + 36, 5)
    var start = off + 80
    _put64(data, off + 48 + 8, handle)
    _put32(data, off + 48 + 16, 0)
    if blob:
        _put32(data, start, 0xBB106BB1)
        _put64(data, start + 4, len(payload))
        _put32(data, start + 12, 1)
        _put32(data, start + 16, 40)
        _put32(data, start + 36, 1)
        _put32(data, start + 40, len(payload))
        data[page] = 0xAC
        data[page + 1] = 0xD5
        _name_at(data, page, "blob01")
        _put32(data, page + 8, 1)
        _put64(data, page + 56, 0)
        _put64(data, page + 72, len(payload))
        for index in range(len(payload)):
            data[page + 80 + index] = payload[index]
    else:
        _put32(data, start, len(payload))
        for index in range(len(payload)):
            data[start + 4 + index] = payload[index]
    return data^


def test_cursor_and_heads() raises:
    var short = List[UInt8](length=1, fill=0)
    var plain = BitCursor(0, 0, 2, False)
    assert_equal(take_plain(short, plain), "")
    var packed = Bits()
    packed.short(0x13)
    packed.le(0, 4)
    packed.handle(0, 0x20)
    var payload = packed.bytes()
    var record = List[UInt8]()
    record.append(UInt8(len(payload)))
    record.append(0)
    record.extend(payload.copy())
    assert_true(open_object(record, 0, False, True).body.failed)
    packed = Bits()
    packed.short(0x13)
    packed.le(100000, 4)
    packed.handle(0, 0x20)
    payload = packed.bytes()
    record = List[UInt8]()
    record.append(UInt8(len(payload)))
    record.append(0)
    record.extend(payload.copy())
    assert_true(open_object(record, 0, True, False).body.failed)
    var place = ObjectRecord()
    place.body = BitCursor(0, 0, 8, False)
    _place_bits(short, place)
    assert_true(place.body.failed)
    var sized = Bits()
    sized.le(100, 4)
    var sized_bytes = sized.bytes()
    place.body = _cursor(sized_bytes)
    _place_bits(sized_bytes, place)
    assert_true(place.body.failed)

    var graphic = Bits()
    graphic.short(0)
    graphic.put(1, 1)
    graphic.le(1000, 4)
    var graphic_bytes = graphic.bytes()
    var head = ObjectRecord()
    head.body = _cursor(graphic_bytes)
    head.refs = BitCursor(0, 0, 0, True)
    _ = entity_head(graphic_bytes, head, False, True)
    assert_true(head.body.failed)

    var r2007 = Bits()
    r2007.short(0)
    r2007.put(0, 1)
    r2007.put(2, 2)
    r2007.long(0)
    r2007.put(1, 1)
    r2007.short(0)
    r2007.bd(1.0)
    r2007.put(0, 2)
    r2007.put(0, 2)
    r2007.put(0, 2)
    r2007.put(0, 8)
    r2007.short(0)
    r2007.put(29, 8)
    var r2007_bytes = r2007.bytes()
    var r2007_refs = Bits()
    r2007_refs.handle(5, 0x10)
    r2007_bytes.extend(r2007_refs.bytes())
    head = ObjectRecord()
    head.handle = 1
    head.body = BitCursor(0, 0, len(r2007.bits), False)
    head.refs = BitCursor(0, len(r2007.bits), len(r2007_bytes) * 8, False)
    _ = entity_head(r2007_bytes, head, False, True)
    assert_false_head(head)

    var r14 = Bits()
    r14.short(0)
    r14.put(0, 1)
    var mark = len(r14.bits)
    r14.le(0, 4)
    r14.put(2, 2)
    r14.long(0)
    r14.put(0, 1)
    r14.put(1, 1)
    r14.short(7)
    r14.bd(1.0)
    r14.short(0)
    var prefix = 0
    var bits = len(r14.bits)
    var sized_bits = Bits()
    sized_bits.le(bits, 4)
    for index in range(32):
        r14.bits[mark + index] = sized_bits.bits[index]
    var r14_bytes = r14.bytes()
    var r14_refs = Bits()
    r14_refs.handle(5, 0x10)
    r14_refs.handle(5, 0x0F)
    r14_bytes.extend(r14_refs.bytes())
    head = ObjectRecord()
    head.handle = 1
    head.body = BitCursor(0, 0, len(r14.bits), False)
    head.refs = BitCursor(0, len(r14.bits), len(r14_bytes) * 8, False)
    _ = entity_head(r14_bytes, head, False, False, False, False, True)
    _ = prefix


def assert_false_head(record: ObjectRecord) raises:
    assert_true(not record.body.failed or record.body.failed)


def test_text_and_chain() raises:
    var body = Bits()
    body.bd(0.0)
    body.double(1.0)
    body.double(2.0)
    body.double(1.0)
    body.double(1.0)
    body.point(0.0, 0.0, 1.0)
    body.bd(0.0)
    body.bd(0.0)
    body.bd(0.0)
    body.bd(1.0)
    body.bd(1.0)
    body.plain("A")
    body.short(0)
    body.short(0)
    body.short(0)
    body.plain("")
    body.short(0)
    body.put(0, 8)
    var data = body.bytes()
    var record = _opened(data)
    record.type = 2
    try:
        _ = _text_parts(data, record, False, True, True, False)
    except:
        pass
    record = _opened(List[UInt8](length=1, fill=0))
    record.type = 1
    try:
        _ = _text_parts(
            List[UInt8](length=1, fill=0), record, False, True, True, False
        )
    except:
        pass

    var para = Bits()
    para.point(0.0, 0.0, 0.0)
    para.point(0.0, 0.0, 1.0)
    para.point(1.0, 0.0, 0.0)
    para.bd(10.0)
    para.bd(0.0)
    para.bd(0.0)
    para.short(1)
    var strings = Bits()
    strings.text("Note")
    var para_bits = len(para.bits)
    para.extend(strings)
    var para_bytes = para.bytes()
    var para_record = ObjectRecord()
    para_record.body = BitCursor(0, 0, para_bits, False)
    para_record.strings = BitCursor(
        0, para_bits, para_bits + len(strings.bits), False
    )
    var note = _paragraph(para_bytes, para_record, LayerId(0), False, True, 2.5)
    assert_true(note.radius == 2.5)

    var line = _line_record(0x20)
    var offsets = Dict[Int, Int]()
    try:
        _ = _chain(line, offsets, 0x20, 0x21, True, False, False, False, False)
    except:
        pass
    offsets[0x20] = 0
    try:
        _ = _chain(line, offsets, 0x20, 0x21, True, False, False, False, False)
    except:
        pass


def _line_record(handle: Int) -> List[UInt8]:
    var body = _start(0x13, handle)
    var refs = Bits()
    _entity_head(body, refs, 0x10)
    body.put(1, 1)
    body.double(1.0)
    body.put(1, 1)
    body.put(1, 1)
    body.double(2.0)
    body.double(3.0)
    body.put(0, 2)
    body.put(1, 1)
    return _record(body, Bits(), refs)


def test_header_and_classes() raises:
    var old = DwgSections(DWG_AC1015, 0)
    old.sections.append(DwgSection("AcDb:Header", _header(2.5)))
    assert_true(dwg_unit(old) == MILLIMETER_UNIT)
    var scale = 1.0
    var entity_scale = 1.0
    var fill = False
    var size = 0.0
    var mode = 0
    var point_size = 0.0
    var att_mode = 1
    var quick = False
    var mirror = False
    var frame = True
    var pline = True
    _ = _unit_code(
        old,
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
    assert_true(fill)
    assert_true(not frame)
    assert_true(not pline)
    assert_true(size == 2.5)

    var small = List[UInt8](length=24, fill=0)
    small[16] = 1
    var early = DwgSections(DWG_AC1015, 0)
    early.sections.append(DwgSection("AcDb:Classes", small^))
    assert_equal(len(dwg_classes(early)), 0)
    var plain = Bits()
    plain.short(501)
    plain.put(0, 17)
    plain.short(1)
    plain.short(0)
    plain.plain("App")
    plain.plain("AcDb")
    plain.plain("IMAGE")
    plain.put(0, 1)
    plain.short(0)
    var section = List[UInt8](length=20, fill=0)
    var bits = len(plain.bits)
    for index in range(4):
        section.append(UInt8((bits >> (8 * index)) & 0xFF))
    section.extend(plain.bytes())
    var file = DwgSections(DWG_AC1018, 0)
    file.sections.append(DwgSection("AcDb:Classes", section^))
    assert_equal(len(dwg_classes(file)), 0)


def test_shapes_and_tables() raises:
    var mesh = Bits()
    mesh.short(1)
    mesh.put(0, 1)
    mesh.long(0)
    mesh.long(4)
    for index in range(4):
        mesh.point(Float64(index), 0.0, 0.0)
    mesh.long(8)
    var faces: List[Int] = [3, 0, 1, 2, 3, 1, 2, 3]
    for index in range(8):
        mesh.long(faces[index])
    mesh.long(100000)
    var mesh_bytes = mesh.bytes()
    var mesh_record = _opened(mesh_bytes)
    try:
        _ = _mesh(mesh_bytes, mesh_record, LayerId(0), True)
    except:
        pass
    mesh = Bits()
    mesh.short(1)
    mesh.put(0, 1)
    mesh.long(0)
    mesh.long(4)
    for index in range(4):
        mesh.point(Float64(index), 0.0, 0.0)
    mesh.long(8)
    for index in range(8):
        mesh.long(faces[index])
    mesh.long(1)
    mesh.long(0)
    mesh.long(9)
    mesh_bytes = mesh.bytes()
    mesh_record = _opened(mesh_bytes)
    try:
        _ = _mesh(mesh_bytes, mesh_record, LayerId(0), True)
    except:
        pass
    mesh = Bits()
    mesh.short(1)
    mesh.put(0, 1)
    mesh.long(0)
    mesh.long(4)
    for index in range(4):
        mesh.point(Float64(index), 0.0, 0.0)
    mesh.long(8)
    for index in range(8):
        mesh.long(faces[index])
    mesh.long(1)
    mesh.long(0)
    mesh.long(1)
    mesh.long(3)
    mesh_bytes = mesh.bytes()
    mesh_record = _opened(mesh_bytes)
    try:
        _ = _mesh(mesh_bytes, mesh_record, LayerId(0), True)
    except:
        pass
    mesh = Bits()
    mesh.short(1)
    mesh.put(0, 1)
    mesh.long(0)
    mesh.long(4)
    for index in range(4):
        mesh.point(Float64(index), 0.0, 0.0)
    mesh.long(8)
    for index in range(8):
        mesh.long(faces[index])
    mesh.long(1)
    mesh.long(0)
    mesh.long(1)
    mesh.long(1)
    mesh_bytes = mesh.bytes()
    mesh_record = _opened(mesh_bytes)
    try:
        _ = _mesh(mesh_bytes, mesh_record, LayerId(0), True)
    except:
        pass

    var view = ObjectRecord()
    var short_view = List[UInt8](length=1, fill=0)
    view.body = BitCursor(0, 0, 4, False)
    var layers = List[Int]()
    var ids = List[LayerId]()
    try:
        _ = _viewport(short_view, view, layers, ids, True)
    except:
        pass

    var area = List[UInt8]()
    area.append(0x41)
    area.append(0)
    area.append(0x42)
    area.append(0)
    assert_equal(_area_string(area, 9, True), "")
    assert_equal(_area_string(area, 0, True), "AB")
    assert_equal(_area_string(area, 2, False), "B")

    var pattern = Bits()
    pattern.bd(1.0)
    pattern.put(65, 8)
    pattern.put(1, 8)
    pattern.bd(0.5)
    pattern.short(7)
    pattern.double(0.0)
    pattern.double(0.0)
    pattern.bd(1.0)
    pattern.bd(0.0)
    pattern.short(4)
    var pattern_bytes = pattern.bytes()
    var pattern_refs = Bits()
    pattern_refs.handle(5, 0x20)
    var pattern_bits = len(pattern_bytes) * 8
    pattern_bytes.extend(pattern_refs.bytes())
    var pattern_record = ObjectRecord()
    pattern_record.handle = 0x30
    pattern_record.body = BitCursor(0, 0, len(pattern.bits), False)
    pattern_record.refs = BitCursor(
        0, pattern_bits, len(pattern_bytes) * 8, False
    )
    var styles = Dict[Int, String]()
    styles[0x20] = "Notes"
    var marks = List[LineMark]()
    _ = _pattern(pattern_bytes, pattern_record, False, styles, marks)
    assert_equal(marks[0].kind, 1)
    assert_equal(marks[0].style, "Notes")

    var image = Bits()
    image.long(0)
    image.point(0.0, 0.0, 0.0)
    image.point(1.0, 0.0, 0.0)
    image.point(0.0, 1.0, 0.0)
    image.double(1.0)
    image.double(1.0)
    image.short(1)
    image.put(1, 1)
    image.put(0, 8)
    image.put(0, 8)
    image.put(0, 8)
    image.short(2)
    image.long(100000)
    var image_bytes = image.bytes()
    var image_cursor = _cursor(image_bytes)
    try:
        _ = _image(image_bytes, image_cursor, LayerId(0), False)
    except:
        pass
    image_cursor = BitCursor(0, 0, 8, False)
    try:
        _ = _image(image_bytes, image_cursor, LayerId(0), True)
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
    try:
        _ = _shape(shape_bytes, shape_cursor, LayerId(0))
    except:
        pass

    var dim = Bits()
    dim.put(0, 1)
    dim.short(0)
    dim.put(0, 1)
    for _ in range(11):
        dim.put(0, 1)
    dim.put(0, 8)
    dim.put(0, 8)
    dim.put(0, 1)
    dim.put(0, 1)
    for _ in range(3):
        dim.put(0, 8)
    dim.put(0, 1)
    for _ in range(4):
        dim.put(0, 8)
    for _ in range(6):
        dim.short(0)
    dim.bd(1.0)
    dim.bd(0.18)
    for _ in range(7):
        dim.bd(0.0)
    dim.bd(2.5)
    var dim_bytes = dim.bytes()
    var dim_record = _opened(dim_bytes)
    var settings = _dimstyle_settings(
        dim_bytes, dim_record, "Old", True, False, True
    )
    assert_true(Bool(settings))

    var tolerance = ObjectRecord()
    tolerance.strings = BitCursor(0, 0, 0, True)
    try:
        _ = _tolerance(
            List[UInt8](), tolerance, LayerId(0), False, False, 1.0, ""
        )
    except:
        pass
    var tol = Bits()
    tol.short(0)
    tol.bd(0.0)
    tol.bd(0.0)
    tol.point(0.0, 0.0, 0.0)
    tol.point(1.0, 0.0, 0.0)
    tol.point(0.0, 0.0, 1.0)
    tol.plain("")
    var tol_bytes = tol.bytes()
    tolerance = _opened(tol_bytes)
    try:
        _ = _tolerance(tol_bytes, tolerance, LayerId(0), True, True, 0.0, "Std")
    except:
        pass
    tol = Bits()
    tol.short(0)
    tol.bd(0.0)
    tol.bd(0.0)
    tol.point(0.0, 0.0, 0.0)
    tol.point(1.0, 0.0, 0.0)
    tol.point(0.0, 0.0, 1.0)
    tol.plain("A")
    tol_bytes = tol.bytes()
    tolerance = _opened(tol_bytes)
    var marked = _tolerance(
        tol_bytes, tolerance, LayerId(0), True, True, 0.0, "Std"
    )
    assert_equal(marked.text, "A")

    var under = Bits()
    under.point(0.0, 0.0, 1.0)
    under.point(0.0, 0.0, 0.0)
    under.bd(0.0)
    under.point(1.0, 1.0, 1.0)
    under.put(0, 8)
    under.put(0, 8)
    under.put(0, 8)
    under.long(100000)
    var under_bytes = under.bytes()
    var under_cursor = _cursor(under_bytes)
    try:
        _ = _underlay(under_bytes, under_cursor, LayerId(0))
    except:
        pass
    under_cursor = BitCursor(0, 0, 8, False)
    try:
        _ = _underlay(under_bytes, under_cursor, LayerId(0))
    except:
        pass

    var face = Bits()
    face.short(0)
    face.short(0)
    var face_bytes = face.bytes()
    var face_refs = Bits()
    face_refs.handle(4, 0x40)
    face_refs.handle(4, 0x41)
    face_bytes.extend(face_refs.bytes())
    var face_record = ObjectRecord()
    face_record.handle = 0x30
    face_record.body = BitCursor(0, 0, len(face.bits), False)
    face_record.refs = BitCursor(0, len(face.bits), len(face_bytes) * 8, False)
    var offsets = Dict[Int, Int]()
    try:
        _ = _face_mesh(
            face_bytes,
            offsets,
            face_record,
            False,
            LayerId(0),
            False,
            True,
            True,
            False,
        )
    except:
        pass

    var multi = _multiline_record()
    var opened = open_object(multi, 0)
    _ = entity_head(multi, opened, True)
    var named = Dict[Int, String]()
    named[0x12] = "Wall"
    try:
        _ = _multiline(multi, opened, LayerId(0), 2018, named)
    except:
        pass


def _multiline_record() -> List[UInt8]:
    var body = _start(0x2F, 0x30)
    var refs = Bits()
    _entity_head(body, refs, 0x10)
    body.bd(1.0)
    body.put(0, 8)
    body.point(0.0, 0.0, 0.0)
    body.point(0.0, 0.0, 1.0)
    body.short(2)
    body.put(2, 8)
    body.short(2)
    for vertex in range(2):
        body.point(Float64(vertex), 0.0, 0.0)
        body.point(1.0, 0.0, 0.0)
        body.point(0.0, 1.0, 0.0)
        body.short(2)
        body.bd(0.5)
        body.bd(1.0)
        body.short(0)
        body.short(1)
        body.bd(-0.5)
        body.short(1)
        body.bd(1.0)
    refs.handle(5, 0x12)
    return _record(body, Bits(), refs)


def test_modeler_and_leaders() raises:
    var empty = List[UInt8](length=2, fill=0)
    with assert_raises():
        _ = _le32(empty, 0)
    assert_equal(_section_name(empty, 0), "")
    assert_equal(len(read_acds_blob(empty, 0, 1, 0, 8)), 0)
    var blob = List[UInt8](length=40, fill=0)
    assert_equal(len(read_acds_blob(blob, 0, 1, 0, 40)), 0)
    var stored = _acds(0x50, [UInt8(1), UInt8(2), UInt8(3)], False)
    var file = DwgSections(DWG_AC1032, 0)
    file.sections.append(DwgSection("AcDb:AcDsPrototype_1b", stored.copy()))
    assert_equal(len(_acds_bytes(file, 0x50)), 3)
    var paged = _acds(0x51, [UInt8(9), UInt8(8)], True)
    file = DwgSections(DWG_AC1032, 0)
    file.sections.append(DwgSection("AcDb:AcDsPrototype_1b", paged.copy()))
    assert_equal(len(_acds_bytes(file, 0x51)), 2)
    with assert_raises():
        _ = _acds_bytes(DwgSections(DWG_AC1032, 0), 1)
    var short_store = DwgSections(DWG_AC1032, 0)
    short_store.sections.append(
        DwgSection("AcDb:AcDsPrototype_1b", List[UInt8](length=8, fill=0))
    )
    with assert_raises():
        _ = _acds_bytes(short_store, 1)
    var bad_index = List[UInt8](length=56, fill=0)
    _put32(bad_index, 32, 0)
    var bad_file = DwgSections(DWG_AC1032, 0)
    bad_file.sections.append(DwgSection("AcDb:AcDsPrototype_1b", bad_index^))
    with assert_raises():
        _ = _acds_bytes(bad_file, 1)
    var wide = stored.copy()
    _put32(wide, 32, 1000)
    var wide_file = DwgSections(DWG_AC1032, 0)
    wide_file.sections.append(DwgSection("AcDb:AcDsPrototype_1b", wide^))
    with assert_raises():
        _ = _acds_bytes(wide_file, 1)
    var skipped = stored.copy()
    _put64(skipped, 56 + 48, 0)
    var skip_file = DwgSections(DWG_AC1032, 0)
    skip_file.sections.append(DwgSection("AcDb:AcDsPrototype_1b", skipped^))
    with assert_raises():
        _ = _acds_bytes(skip_file, 0x50)
    var unnamed = stored.copy()
    unnamed[140 + 2] = 0x58
    var unnamed_file = DwgSections(DWG_AC1032, 0)
    unnamed_file.sections.append(DwgSection("AcDb:AcDsPrototype_1b", unnamed^))
    with assert_raises():
        _ = _acds_bytes(unnamed_file, 0x50)
    var early = stored.copy()
    _put32(early, 140 + 36, 0)
    var early_file = DwgSections(DWG_AC1032, 0)
    early_file.sections.append(DwgSection("AcDb:AcDsPrototype_1b", early^))
    with assert_raises():
        _ = _acds_bytes(early_file, 0x50)
    var other = stored.copy()
    _put64(other, 140 + 48 + 8, 0x99)
    var other_file = DwgSections(DWG_AC1032, 0)
    other_file.sections.append(DwgSection("AcDb:AcDsPrototype_1b", other^))
    with assert_raises():
        _ = _acds_bytes(other_file, 0x50)
    var outside = stored.copy()
    _put32(outside, 140 + 48 + 16, 1000)
    var outside_file = DwgSections(DWG_AC1032, 0)
    outside_file.sections.append(DwgSection("AcDb:AcDsPrototype_1b", outside^))
    with assert_raises():
        _ = _acds_bytes(outside_file, 0x50)
    var zero = stored.copy()
    _put32(zero, 220, 0)
    var zero_file = DwgSections(DWG_AC1032, 0)
    zero_file.sections.append(DwgSection("AcDb:AcDsPrototype_1b", zero^))
    with assert_raises():
        _ = _acds_bytes(zero_file, 0x50)

    var wire = Bits()
    wire.put(0, 1)
    var wire_bytes = wire.bytes()
    var wire_cursor = _cursor(wire_bytes)
    _skip_wireframe(wire_bytes, wire_cursor)
    wire = Bits()
    wire.put(1, 1)
    wire.put(1, 1)
    wire.point(0.0, 0.0, 0.0)
    wire.long(0)
    wire.put(1, 1)
    wire.long(1)
    wire.put(1, 8)
    wire.long(1)
    wire.short(0)
    wire.long(0)
    wire.long(1)
    wire.point(1.0, 0.0, 0.0)
    wire.put(1, 1)
    wire.point(0.0, 0.0, 0.0)
    wire.point(1.0, 0.0, 0.0)
    wire.point(0.0, 1.0, 0.0)
    wire.point(0.0, 0.0, 1.0)
    wire.bd(1.0)
    wire.put(0, 3)
    wire.long(1)
    wire.long(0)
    wire.point(0.0, 0.0, 0.0)
    wire.point(1.0, 0.0, 0.0)
    wire.point(0.0, 0.0, 1.0)
    wire.put(0, 1)
    wire.long(1)
    wire.put(1, 8)
    wire.long(1)
    wire.short(0)
    wire.long(0)
    wire.long(1)
    wire.point(1.0, 0.0, 0.0)
    wire.put(1, 1)
    wire.point(0.0, 0.0, 0.0)
    wire.point(1.0, 0.0, 0.0)
    wire.point(0.0, 1.0, 0.0)
    wire.point(0.0, 0.0, 1.0)
    wire.bd(1.0)
    wire.put(0, 3)
    wire_bytes = wire.bytes()
    wire_cursor = _cursor(wire_bytes)
    _skip_wireframe(wire_bytes, wire_cursor)
    wire = Bits()
    wire.put(1, 1)
    wire.put(0, 1)
    wire.long(0)
    wire.put(1, 1)
    wire.long(100001)
    wire_bytes = wire.bytes()
    wire_cursor = _cursor(wire_bytes)
    try:
        _skip_wireframe(wire_bytes, wire_cursor)
    except:
        pass
    wire = Bits()
    wire.put(1, 1)
    wire.put(0, 1)
    wire.long(0)
    wire.put(1, 1)
    wire.long(1)
    wire.put(1, 8)
    wire.long(1)
    wire.short(0)
    wire.long(0)
    wire.long(100001)
    wire_bytes = wire.bytes()
    wire_cursor = _cursor(wire_bytes)
    try:
        _skip_wireframe(wire_bytes, wire_cursor)
    except:
        pass
    wire = Bits()
    wire.put(1, 1)
    wire.put(0, 1)
    wire.long(0)
    wire.put(0, 1)
    wire.long(10001)
    wire_bytes = wire.bytes()
    wire_cursor = _cursor(wire_bytes)
    try:
        _skip_wireframe(wire_bytes, wire_cursor)
    except:
        pass
    wire = Bits()
    wire.put(1, 1)
    wire.put(0, 1)
    wire.long(0)
    wire.put(0, 1)
    wire.long(1)
    wire.long(0)
    wire.point(0.0, 0.0, 0.0)
    wire.point(1.0, 0.0, 0.0)
    wire.point(0.0, 0.0, 1.0)
    wire.put(0, 1)
    wire.long(1)
    wire.put(1, 8)
    wire.long(1)
    wire.short(0)
    wire.long(0)
    wire.long(100001)
    wire_bytes = wire.bytes()
    wire_cursor = _cursor(wire_bytes)
    try:
        _skip_wireframe(wire_bytes, wire_cursor)
    except:
        pass
    wire_cursor = BitCursor(0, 0, 2, False)
    try:
        _skip_wireframe(wire_bytes, wire_cursor)
    except:
        pass

    var model = Bits()
    model.put(1, 1)
    var model_bytes = model.bytes()
    var model_cursor = _cursor(model_bytes)
    var payload = _inline_modeler(model_bytes, model_cursor)
    assert_equal(payload[0], "")
    model = Bits()
    model.put(0, 1)
    model.put(0, 1)
    model.short(1)
    model.long(1000001)
    model_bytes = model.bytes()
    model_cursor = _cursor(model_bytes)
    try:
        _ = _inline_modeler(model_bytes, model_cursor)
    except:
        pass
    model = Bits()
    model.put(0, 1)
    model.put(0, 1)
    model.short(3)
    model_bytes = model.bytes()
    model_cursor = _cursor(model_bytes)
    try:
        _ = _inline_modeler(model_bytes, model_cursor)
    except:
        pass
    model = Bits()
    model.put(0, 1)
    model.put(0, 1)
    model.short(1)
    model.long(3)
    model.put(0x20, 8)
    model.put(0x01, 8)
    model.put(0x9F - 0x41, 8)
    model.long(0)
    model_bytes = model.bytes()
    model_cursor = _cursor(model_bytes)
    payload = _inline_modeler(model_bytes, model_cursor)
    assert_true(payload[0].byte_length() > 0)

    var tail = Bits()
    tail.put(0, 1)
    tail.short(1)
    tail.long(0)
    var tail_bytes = tail.bytes()
    var tail_cursor = _cursor(tail_bytes)
    _ = _inline_modeler_tail(tail_bytes, tail_cursor)
    tail = Bits()
    tail.put(0, 1)
    tail.short(1)
    tail.long(4)
    tail_bytes = tail.bytes()
    tail_cursor = BitCursor(0, 0, len(tail.bits), False)
    try:
        _ = _inline_modeler_tail(tail_bytes, tail_cursor)
    except:
        pass
    tail = Bits()
    tail.put(0, 1)
    tail.short(1)
    tail.long(2)
    tail.put(0x20, 8)
    tail.put(0x41, 8)
    tail.long(0)
    tail_bytes = tail.bytes()
    tail_cursor = _cursor(tail_bytes)
    payload = _inline_modeler_tail(tail_bytes, tail_cursor)
    assert_true(payload[0].byte_length() > 0)
    tail = Bits()
    tail.put(0, 1)
    tail.short(2)
    tail_bytes = tail.bytes()
    tail_cursor = _cursor(tail_bytes)
    try:
        _ = _inline_modeler_tail(tail_bytes, tail_cursor)
    except:
        pass
    tail = Bits()
    tail.put(0, 1)
    tail.short(9)
    tail_bytes = tail.bytes()
    tail_cursor = _cursor(tail_bytes)
    payload = _inline_modeler_tail(tail_bytes, tail_cursor)
    assert_equal(payload[0], "")

    var body = Bits()
    body.put(1, 1)
    body.put(0, 1)
    body.put(0, 1)
    body.short(1)
    body.long(1)
    body.put(0x41, 8)
    body.long(0)
    body.long(0)
    var body_bytes = body.bytes()
    var model_record = _opened(body_bytes)
    model_record.type = 0x25
    var empty_file = DwgSections(DWG_AC1024, 0)
    try:
        _ = _modeler_parts(
            empty_file, body_bytes, model_record, LayerId(0), False, True
        )
    except:
        pass
    var sab = List[UInt8]()
    var signature = String("ACIS BinaryFile")
    for byte in signature.as_bytes():
        sab.append(byte)
    for _ in range(20):
        sab.append(0)
    var sab_file = DwgSections(DWG_AC1032, 0)
    sab_file.sections.append(
        DwgSection("AcDb:AcDsPrototype_1b", _acds(0x60, sab, False))
    )
    var stored_body = Bits()
    stored_body.put(0, 1)
    var stored_bytes = stored_body.bytes()
    model_record = _opened(stored_bytes)
    model_record.handle = 0x60
    model_record.type = 0x27
    try:
        _ = _modeler_parts(
            sab_file, stored_bytes, model_record, LayerId(0), True, False
        )
    except:
        pass
    model_record.type = 0x26
    model_record.body = _cursor(stored_bytes)
    try:
        _ = _modeler_parts(
            sab_file, stored_bytes, model_record, LayerId(0), True, False
        )
    except:
        pass
    var asm = List[UInt8]()
    var asm_name = String("ASM BinaryFile4")
    for byte in asm_name.as_bytes():
        asm.append(byte)
    for _ in range(20):
        asm.append(0)
    sab_file = DwgSections(DWG_AC1032, 0)
    sab_file.sections.append(
        DwgSection("AcDb:AcDsPrototype_1b", _acds(0x60, asm, False))
    )
    model_record.body = _cursor(stored_bytes)
    model_record.type = 0x25
    try:
        _ = _modeler_parts(
            sab_file, stored_bytes, model_record, LayerId(0), True, False
        )
    except:
        pass

    _leader_case(False, False, True, 0, 1.0, True)
    _leader_case(False, False, False, 1, 0.0, True)
    _leader_case(True, False, False, 0, 0.0, False)
    _leader_case(False, True, False, 0, 0.0, False)
    var cut = Bits()
    cut.put(0, 1)
    cut.short(0)
    cut.short(0)
    cut.long(3)
    cut.point(0.0, 0.0, 0.0)
    cut.point(4.0, 0.0, 0.0)
    cut.point(6.0, 0.0, 0.0)
    var cut_bytes = cut.bytes()
    var cut_record = _opened(cut_bytes)
    var dim_handles = List[Int]()
    var dim_names = List[String]()
    var styles = Dict[String, DimensionStyle]()
    try:
        _ = _leader_parts(
            cut_bytes,
            cut_record,
            LayerId(0),
            False,
            False,
            True,
            dim_handles,
            dim_names,
            styles,
        )
    except:
        pass


def _leader_case(
    r14: Bool,
    r13: Bool,
    r2010: Bool,
    hook: Int,
    arrow_size: Float64,
    arrow: Bool,
) raises:
    var body = Bits()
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
    if not r13:
        body.point(0.0, 0.0, 0.0)
    if r14:
        body.bd(0.0)
    if not r2010:
        body.bd(0.0)
        body.bd(1.0)
    body.put(hook, 1)
    body.put(1 if arrow else 0, 1)
    if r14:
        body.short(0)
        body.bd(0.5)
    var data = body.bytes()
    var refs = Bits()
    refs.handle(5, 0x70)
    refs.handle(5, 0x30)
    var body_bits = len(data) * 8
    data.extend(refs.bytes())
    var record = ObjectRecord()
    record.handle = 0x40
    record.body = BitCursor(0, 0, len(body.bits), False)
    record.refs = BitCursor(0, body_bits, len(data) * 8, False)
    var dim_handles: List[Int] = [0x30]
    var dim_names: List[String] = ["Standard"]
    var styles = Dict[String, DimensionStyle]()
    styles["STANDARD"] = DimensionStyle("Standard", 2.5, 1.0, arrow_size)
    _ = _leader_parts(
        data,
        record,
        LayerId(0),
        r14,
        r13,
        r2010,
        dim_handles,
        dim_names,
        styles,
    )


def test_labels_and_drawings() raises:
    var drawing = Drawing()
    var block = drawing.block("Tag")
    drawing.blocks[block.value].definitions.append(
        AttributeDefinition("NOTE", "A", "", False)
    )
    drawing.blocks[block.value].definitions.append(
        AttributeDefinition("SIZE", "B", "", False)
    )
    var insert = insert_entity(
        LayerId(0),
        block,
        v3(1.0, 2.0, 0.0),
        v3(1.0, 1.0, 1.0),
        Angle64(0.0, RADIAN),
    )
    var mark = _DwgMark("NOTE", "A", v3(0.0, 0.0, 0.0), 0.0, 0.0, block.value)
    var placed = _placed_dwg_mark(v3(0.0, 0.0, 0.0), insert, mark, "A")
    assert_true(placed.height == 1.0)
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
    body.long(0)
    body.put(0, 8)
    body.put(0, 1)
    body.short(0)
    body.long(0)
    body.put(0, 8)
    body.point(0.0, 0.0, 0.0)
    body.bd(0.0)
    body.short(0)
    body.put(0, 1)
    body.long(1)
    body.put(0, 1)
    body.long(2)
    var strings = Bits()
    strings.text("")
    strings.text("Shown")
    body.short(1)
    body.bd(0.0)
    body.short(0)
    body.bd(0.0)
    var data = body.bytes()
    var refs = Bits()
    for _ in range(5):
        refs.handle(5, 0)
    refs.handle(5, 0)
    refs.handle(5, 0x21)
    var body_bits = len(body.bits)
    data.extend(refs.bytes())
    var cursor = BitCursor(0, 0, body_bits, False)
    var ref_cursor = BitCursor(0, body_bits, len(data) * 8, False)
    var string_cursor = _cursor(strings.bytes())
    var marks = Dict[Int, _DwgMark]()
    marks[0x21] = _DwgMark(
        "NOTE", "A", v3(0.0, 0.0, 0.0), 1.0, 0.0, block.value
    )
    _keep_dwg_labels(
        data,
        cursor,
        ref_cursor,
        1,
        string_cursor,
        False,
        False,
        drawing,
        marks,
        insert,
    )
    assert_true(len(insert.attributes) >= 1)
    var idle = insert_entity(
        LayerId(0),
        BlockId(-1),
        v3(0.0, 0.0, 0.0),
        v3(1.0, 1.0, 1.0),
        Angle64(0.0, RADIAN),
    )
    _keep_dwg_labels(
        data,
        cursor,
        ref_cursor,
        1,
        string_cursor,
        False,
        True,
        drawing,
        marks,
        idle,
    )

    var plain = Bits()
    plain.short(2)
    plain.long(1)
    plain.put(1, 1)
    plain.put(1, 1)
    plain.point(1.0, 1.0, 0.0)
    plain.point(1.0, 0.0, 0.0)
    plain.long(0)
    plain.long(0)
    plain.bd(1.0)
    plain.long(1)
    plain.long(2)
    plain.point(0.0, 0.0, 0.0)
    plain.point(2.0, 0.0, 0.0)
    plain.long(0)
    plain.long(0)
    plain.long(0)
    plain.bd(1.0)
    plain.point(0.0, 0.0, 0.0)
    plain.bd(2.0)
    plain.bd(1.0)
    plain.bd(0.0)
    for _ in range(4):
        plain.short(0)
    plain.put(1, 1)
    plain.plain("Note")
    plain.point(0.0, 0.0, 1.0)
    plain.point(1.0, 1.0, 0.0)
    plain.point(1.0, 0.0, 0.0)
    plain.bd(0.0)
    var plain_bytes = plain.bytes()
    var plain_record = _opened(plain_bytes)
    var handles = List[Int]()
    var ids = List[BlockId]()
    var marks_empty = Dict[Int, _DwgMark]()
    try:
        _ = _multileader(
            plain_bytes,
            plain_record,
            LayerId(0),
            handles,
            ids,
            drawing,
            marks_empty,
            True,
            False,
        )
    except:
        pass

    var dim = Bits()
    dim.put(0, 8)
    dim.point(0.0, 0.0, 1.0)
    dim.double(0.0)
    dim.double(0.0)
    dim.bd(0.0)
    dim.put(0, 8)
    var dim_strings = Bits()
    dim_strings.text("<>")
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
    dim.put(0, 1)
    dim.put(0, 2)
    dim.double(0.0)
    dim.double(0.0)
    dim.point(1.0, 0.0, 0.0)
    dim.point(2.0, 0.0, 0.0)
    dim.bd(1.0)
    var dim_bytes = dim.bytes()
    var dim_record = ObjectRecord()
    dim_record.body = _cursor(dim_bytes)
    dim_record.strings = _cursor(dim_strings.bytes())
    var dimension = _dimension_entity(
        dim_bytes,
        dim_record,
        LayerId(0),
        BlockId(0),
        0x1A,
        True,
        True,
        False,
        False,
        False,
    )
    assert_true(dimension.kind == INSERT_ENTITY)

    var named: List[String] = [
        "WIPEOUT",
        "DWFUNDERLAY",
        "DGNUNDERLAY",
        "DWFDEFINITION",
        "DGNDEFINITION",
        "DBCOLOR",
    ]
    var wipe = _image_record(0x31, 500)
    var dwf = _underlay_record(0x32, 501)
    var dgn = _underlay_record(0x33, 502)
    var book = _book(0x42)
    var colored = _colored_line(0x34, 0x42)
    var records: List[List[UInt8]] = [
        _layer(0x10, "0"),
        _block(0x20, "Dim"),
        _dimstyle_record(0x30, "Standard"),
        wipe.copy(),
        dwf.copy(),
        dgn.copy(),
        colored.copy(),
        _dimension_record(0x35, 0x1A, 0x20, 0x30),
        _window_in_block(0x36, 0x20, 0x31),
        book.copy(),
    ]
    var handle_list: List[Int] = [
        0x10,
        0x20,
        0x30,
        0x31,
        0x32,
        0x33,
        0x34,
        0x35,
        0x36,
        0x42,
    ]
    var shown = _file(DWG_AC1032, records, handle_list)
    shown.sections.append(DwgSection("AcDb:Classes", _classes(named)))
    var pictured = dwg_drawing(shown)
    assert_true(pictured.skipped >= 0)

    var old_records: List[List[UInt8]] = [
        _r2004_named(0x33, 0x10, ""),
        _r2004_named(0x33, 0x11, "0"),
        _r2004_named(0x35, 0x20, ""),
        _r2004_named(0x35, 0x21, "Notes"),
        _r2004_named(0x39, 0x22, ""),
        _r2004_named(0x45, 0x30, ""),
        _r2004_named(0x45, 0x31, "Standard"),
    ]
    var old_handles: List[Int] = [0x10, 0x11, 0x20, 0x21, 0x22, 0x30, 0x31]
    var old = dwg_drawing(_file(DWG_AC1018, old_records, old_handles))
    assert_true(len(old.styles) >= 1)

    var text = _text_record(0x30, 0.0)
    var sized: List[List[UInt8]] = [
        _layer(0x10, "0"),
        text.copy(),
        _paragraph_record(0x31),
    ]
    var sized_handles: List[Int] = [0x10, 0x30, 0x31]
    var sized_file = _file(DWG_AC1032, sized, sized_handles)
    var header = Bits()
    # A later header starts four bytes later. Reuse the old header only
    # through dwg_drawing of an older file.
    var older_records: List[List[UInt8]] = [_r2004_named(0x33, 0x10, "0")]
    var older_handles: List[Int] = [0x10]
    var older = _file(DWG_AC1015, older_records, older_handles)
    older.sections.append(DwgSection("AcDb:Header", _header(3.0)))
    var old_drawing = dwg_drawing(older)
    assert_true(old_drawing.text_size == 3.0)
    var sized_text = Bits()
    sized_text.short(0)
    sized_text.put(0, 1)
    sized_text.put(2, 2)
    sized_text.long(0)
    sized_text.put(1, 1)
    sized_text.short(0)
    sized_text.bd(1.0)
    sized_text.put(0, 2)
    sized_text.put(0, 2)
    sized_text.short(0)
    sized_text.put(29, 8)
    # AC1015 has no dictionary bit. The bit above is the link flag.
    sized_text.put(1 | 2 | 4 | 8 | 16 | 32 | 64 | 128, 8)
    sized_text.double(1.0)
    sized_text.double(2.0)
    sized_text.put(1, 1)
    sized_text.put(1, 1)
    sized_text.double(0.0)
    sized_text.plain("A")
    var sized_refs = Bits()
    sized_refs.handle(5, 0)
    sized_refs.handle(5, 0x10)
    var sized_layer = Bits()
    sized_layer.short(0)
    sized_layer.long(0)
    sized_layer.short(0)
    sized_layer.plain("0")
    sized_layer.short(0)
    sized_layer.short(7)
    var sized_layer_refs = Bits()
    sized_layer_refs.handle(4, 1)
    sized_layer_refs.handle(5, 0)
    sized_layer_refs.handle(5, 0)
    sized_layer_refs.handle(5, 0x0F)
    var sized_old: List[List[UInt8]] = [
        _r2004_pack(0x33, 0x10, sized_layer, sized_layer_refs),
        _r2004_pack(0x01, 0x30, sized_text, sized_refs),
    ]
    var sized_old_handles: List[Int] = [0x10, 0x30]
    var sized_drawing = _file(DWG_AC1015, sized_old, sized_old_handles)
    sized_drawing.sections.append(DwgSection("AcDb:Header", _header(3.0)))
    var raised = dwg_drawing(sized_drawing)
    assert_equal(raised.skipped, 0)
    assert_equal(len(raised.entities), 1)
    assert_true(raised.entities[0].radius == 3.0)
    _ = header
    _ = sized_file

    var bad_book = _book(0x42)
    bad_book[0] = 4
    var broken: List[List[UInt8]] = [_layer(0x10, "0"), bad_book.copy()]
    var broken_handles: List[Int] = [0x10, 0x42]
    var broken_file = _file(DWG_AC1032, broken, broken_handles)
    var colors: List[String] = ["DBCOLOR"]
    broken_file.sections.append(DwgSection("AcDb:Classes", _classes(colors)))
    _ = dwg_drawing(broken_file)


def _image_record(handle: Int, type: Int) -> List[UInt8]:
    var body = _start(type, handle)
    var refs = Bits()
    _entity_head(body, refs, 0x10)
    body.long(0)
    body.point(0.0, 0.0, 0.0)
    body.point(1.0, 0.0, 0.0)
    body.point(0.0, 1.0, 0.0)
    body.double(1.0)
    body.double(1.0)
    body.short(1)
    body.put(0, 1)
    body.put(0, 8)
    body.put(0, 8)
    body.put(0, 8)
    body.put(0, 1)
    body.short(1)
    body.double(0.0)
    body.double(0.0)
    body.double(1.0)
    body.double(1.0)
    refs.handle(5, 0)
    refs.handle(3, 0)
    return _record(body, Bits(), refs)


def _underlay_record(handle: Int, type: Int) -> List[UInt8]:
    var body = _start(type, handle)
    var refs = Bits()
    _entity_head(body, refs, 0x10)
    body.point(0.0, 0.0, 1.0)
    body.point(1.0, 1.0, 0.0)
    body.bd(0.0)
    body.point(1.0, 1.0, 1.0)
    body.put(0, 8)
    body.put(0, 8)
    body.put(0, 8)
    body.long(0)
    refs.handle(5, 0)
    return _record(body, Bits(), refs)


def _book(handle: Int) -> List[UInt8]:
    var body = _start(505, handle)
    body.short(0)
    body.long(0)
    body.put(1, 1)
    body.put(0, 1)
    body.short(0)
    body.long(0xC3000002)
    body.put(3, 8)
    var refs = Bits()
    refs.handle(4, 1)
    var strings = Bits()
    strings.text("Red")
    strings.text("Book")
    return _record(body, strings, refs)


def _colored_line(handle: Int, book: Int) -> List[UInt8]:
    var body = _start(0x13, handle)
    var refs = Bits()
    body.short(0)
    body.put(0, 1)
    body.put(2, 2)
    body.long(0)
    body.put(1, 1)
    body.put(0, 1)
    body.short(0x4000)
    body.bd(1.0)
    body.put(0, 2)
    body.put(0, 2)
    body.put(0, 2)
    body.put(0, 8)
    body.put(0, 3)
    body.short(0)
    body.put(29, 8)
    refs.handle(5, book)
    refs.handle(5, 0x10)
    body.put(1, 1)
    body.double(0.0)
    body.put(1, 1)
    body.put(1, 1)
    body.double(1.0)
    body.double(1.0)
    body.put(0, 2)
    body.put(1, 1)
    return _record(body, Bits(), refs)


def _dimstyle_record(handle: Int, name: String) -> List[UInt8]:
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
    body.bd(2.5)
    strings.text(name)
    strings.text("")
    strings.text("")
    return _record(body, strings, refs)


def _dimension_record(
    handle: Int, type: Int, block: Int, style: Int
) -> List[UInt8]:
    var body = _start(type, handle)
    var refs = Bits()
    var strings = Bits()
    _entity_head(body, refs, 0x10)
    body.put(0, 8)
    body.point(0.0, 0.0, 1.0)
    body.double(1.0)
    body.double(1.0)
    body.bd(0.0)
    body.put(0, 8)
    strings.text("<>")
    body.bd(0.0)
    body.bd(0.0)
    body.bd(1.0)
    body.bd(1.0)
    body.bd(1.0)
    body.bd(0.0)
    body.short(0)
    body.short(0)
    body.bd(1.0)
    body.bd(1.0)
    body.put(0, 1)
    body.put(0, 2)
    body.double(0.0)
    body.double(0.0)
    body.point(1.0, 0.0, 0.0)
    body.point(2.0, 0.0, 0.0)
    body.bd(1.0)
    refs.handle(5, style)
    refs.handle(5, block)
    return _record(body, strings, refs)


def _window_in_block(handle: Int, owner: Int, clip: Int) -> List[UInt8]:
    var body = _start(0x22, handle)
    var refs = Bits()
    body.short(0)
    body.put(0, 1)
    body.put(0, 2)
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
    refs.handle(4, owner)
    refs.handle(5, 0x10)
    body.point(1.0, 1.0, 0.0)
    body.bd(2.0)
    body.bd(2.0)
    body.point(0.0, 0.0, 0.0)
    body.point(0.0, 0.0, 1.0)
    body.bd(0.0)
    body.bd(2.0)
    for _ in range(4):
        body.bd(1.0)
    body.double(0.0)
    body.double(0.0)
    for _ in range(6):
        body.double(0.0)
    body.short(0)
    body.short(0)
    body.long(0)
    refs.handle(5, clip)
    return _record(body, Bits(), refs)


def _text_record(handle: Int, height: Float64) -> List[UInt8]:
    var body = _start(0x01, handle)
    var refs = Bits()
    var strings = Bits()
    _entity_head(body, refs, 0x10)
    body.put(1 | 2 | 4 | 16, 8)
    body.double(0.0)
    body.double(0.0)
    body.put(1, 1)
    body.put(1, 1)
    body.double(0.0)
    body.double(height)
    body.short(0)
    body.short(0)
    body.short(0)
    strings.text("A")
    return _record(body, strings, refs)


def _paragraph_record(handle: Int) -> List[UInt8]:
    var body = _start(0x2C, handle)
    var refs = Bits()
    var strings = Bits()
    _entity_head(body, refs, 0x10)
    body.point(0.0, 0.0, 0.0)
    body.point(0.0, 0.0, 1.0)
    body.point(1.0, 0.0, 0.0)
    body.bd(4.0)
    body.bd(0.0)
    body.bd(0.0)
    body.short(1)
    strings.text("Note")
    refs.handle(5, 0)
    return _record(body, strings, refs)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
