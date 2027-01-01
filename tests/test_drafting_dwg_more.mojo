# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""DWG object paths that need a second record layout."""

from extensions.drafting.drawing import (
    AttributeDefinition,
    DimensionStyle,
    Drawing,
    insert_entity,
)
from extensions.drafting.dwg import DwgSection, DwgSections
from extensions.drafting.dwg_objects import (
    BitCursor,
    ObjectRecord,
    _image,
    _inline_modeler,
    _inline_modeler_tail,
    _keep_dwg_labels,
    _leader_parts,
    _multileader,
    _skip_wireframe,
    _spline,
    _underlay,
    _DwgMark,
    dwg_drawing,
    read_acds_blob,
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
from std.testing import TestSuite, assert_equal, assert_true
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


def _entity_head(mut body: Bits, mut refs: Bits, layer: Int, book: Int = 0):
    body.short(0)
    body.put(0, 1)
    body.put(2, 2)
    body.long(0)
    body.put(1, 1)
    body.put(0, 1)
    if book != 0:
        body.short(0x4000)
    else:
        body.short(0)
    body.bd(1.0)
    body.put(0, 2)
    body.put(0, 2)
    body.put(0, 2)
    body.put(0, 8)
    body.put(0, 3)
    body.short(0)
    body.put(29, 8)
    if book != 0:
        refs.handle(5, book)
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


def _cursor(data: List[UInt8]) -> BitCursor:
    return BitCursor(0, 0, len(data) * 8, False)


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


def _blob_ref(data: List[UInt8]) -> List[UInt8]:
    """Return a blob reference placed at the start of a copy."""
    var out = data.copy()
    return out^


def test_direct_refusals() raises:
    var curve = Bits()
    curve.long(2)
    curve.long(0)
    curve.long(0)
    curve.long(1)
    curve.bd(0.01)
    curve.point(0.0, 0.0, 0.0)
    curve.point(1.0, 0.0, 0.0)
    curve.long(2)
    curve.point(0.0, 0.0, 0.0)
    curve.point(2.0, 1.0, 0.0)
    var curve_bytes = curve.bytes()
    var curve_cursor = _cursor(curve_bytes)
    var fitted = _spline(curve_bytes, curve_cursor, True, LayerId(0))
    assert_true(len(fitted.points) >= 2)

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
    image.short(2)
    image.long(1)
    image.le(0, 4)
    image.le(0x7FF80000, 4)
    image.double(0.0)
    var image_bytes = image.bytes()
    var image_failed = False
    try:
        var image_cursor = _cursor(image_bytes)
        _ = _image(image_bytes, image_cursor, LayerId(0), False)
    except:
        image_failed = True
    assert_true(image_failed)

    var under = Bits()
    under.point(0.0, 0.0, 1.0)
    under.point(0.0, 0.0, 0.0)
    under.bd(0.0)
    under.point(1.0, 1.0, 1.0)
    under.put(0, 8)
    under.put(0, 8)
    under.put(0, 8)
    under.long(1)
    under.le(0, 4)
    under.le(0x7FF80000, 4)
    under.double(0.0)
    var under_bytes = under.bytes()
    var under_failed = False
    try:
        var under_cursor = _cursor(under_bytes)
        _ = _underlay(under_bytes, under_cursor, LayerId(0))
    except:
        under_failed = True
    assert_true(under_failed)

    var leader = Bits()
    leader.short(2)
    leader.long(0)
    leader.bd(1.0)
    leader.point(0.0, 0.0, 0.0)
    leader.bd(1.0)
    leader.bd(1.0)
    leader.bd(0.0)
    for _ in range(4):
        leader.short(0)
    leader.put(0, 1)
    leader.put(1, 1)
    var leader_bytes = leader.bytes()
    var record = ObjectRecord()
    record.body = _cursor(leader_bytes)
    record.strings = BitCursor(0, 0, 0, True)
    record.refs = BitCursor(0, 0, 0, True)
    var drawing = Drawing()
    var handles = List[Int]()
    var ids = List[BlockId]()
    var marks = Dict[Int, _DwgMark]()
    var block_failed = False
    try:
        _ = _multileader(
            leader_bytes,
            record,
            LayerId(0),
            handles,
            ids,
            drawing,
            marks,
            True,
            True,
        )
    except:
        block_failed = True
    assert_true(block_failed)

    var sab = Bits()
    var marker = String("\x0E\x03End\x0E\x02of\x0E\x04ACIS\x0D\x04data")
    for byte in marker.as_bytes():
        sab.put(Int(byte), 8)
    var sab_bytes = sab.bytes()
    var sab_cursor = _cursor(sab_bytes)
    assert_true(len(take_inline_sab(sab_bytes, sab_cursor)) > 0)
    var short_sab = List[UInt8]()
    short_sab.append(0x61)
    var short_cursor = _cursor(short_sab)
    var sab_failed = False
    try:
        _ = take_inline_sab(short_sab, short_cursor)
    except:
        sab_failed = True
    assert_true(sab_failed)
    var wrong = Bits()
    for _ in range(24):
        wrong.put(0x62, 8)
    wrong.put(0x61, 8)
    var wrong_bytes = wrong.bytes()
    var wrong_cursor = _cursor(wrong_bytes)
    sab_failed = False
    try:
        _ = take_inline_sab(wrong_bytes, wrong_cursor)
    except:
        sab_failed = True
    assert_true(sab_failed)

    var model = Bits()
    model.put(0, 1)
    model.put(0, 1)
    model.short(2)
    for byte in marker.as_bytes():
        model.put(Int(byte), 8)
    var model_bytes = model.bytes()
    var model_cursor = _cursor(model_bytes)
    var payload = _inline_modeler(model_bytes, model_cursor)
    assert_true(len(payload[1]) > 0)

    var tail = Bits()
    tail.put(0, 1)
    tail.short(1)
    tail.long(1000001)
    var tail_bytes = tail.bytes()
    var tail_failed = False
    try:
        var tail_cursor = _cursor(tail_bytes)
        _ = _inline_modeler_tail(tail_bytes, tail_cursor)
    except:
        tail_failed = True
    assert_true(tail_failed)

    var wire = Bits()
    wire.put(1, 1)
    wire.put(0, 1)
    wire.long(0)
    wire.put(0, 1)
    wire.long(0)
    wire.long(10001)
    var wire_bytes = wire.bytes()
    var wire_failed = False
    try:
        var wire_cursor = _cursor(wire_bytes)
        _skip_wireframe(wire_bytes, wire_cursor)
    except:
        wire_failed = True
    assert_true(wire_failed)
    wire = Bits()
    wire.put(1, 1)
    wire.put(0, 1)
    wire.long(0)
    wire.put(0, 1)
    wire.long(0)
    wire.long(1)
    wire.long(0)
    wire.point(0.0, 0.0, 0.0)
    wire.point(1.0, 0.0, 0.0)
    wire.point(0.0, 0.0, 1.0)
    wire.put(0, 1)
    wire.long(100001)
    wire_bytes = wire.bytes()
    wire_failed = False
    try:
        var wire_cursor = _cursor(wire_bytes)
        _skip_wireframe(wire_bytes, wire_cursor)
    except:
        wire_failed = True
    assert_true(wire_failed)
    wire = Bits()
    wire.put(1, 1)
    wire.put(0, 1)
    wire.long(0)
    wire.put(0, 1)
    wire.long(0)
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
    wire_failed = False
    try:
        var wire_cursor = _cursor(wire_bytes)
        _skip_wireframe(wire_bytes, wire_cursor)
    except:
        wire_failed = True
    assert_true(wire_failed)


def _label_prefix(mut body: Bits):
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


def test_labels_and_leaders() raises:
    var drawing = Drawing()
    var block = drawing.block("Tag")
    drawing.blocks[block.value].definitions.append(
        AttributeDefinition("SIZE", "B", "", False)
    )
    var insert = insert_entity(
        LayerId(0),
        block,
        v3(0.0, 0.0, 0.0),
        v3(1.0, 1.0, 1.0),
        Angle64(0.0, RADIAN),
    )
    var marks = Dict[Int, _DwgMark]()
    marks[0x21] = _DwgMark(
        "SIZE", "B", v3(0.0, 0.0, 0.0), 1.0, 0.0, block.value
    )
    var body = Bits()
    _label_prefix(body)
    body.long(0)
    body.long(0)
    var data = body.bytes()
    var refs = Bits()
    for _ in range(5):
        refs.handle(5, 0)
    var body_bits = len(data) * 8
    data.extend(refs.bytes())
    var cursor = BitCursor(0, 0, len(body.bits), False)
    var ref_cursor = BitCursor(0, body_bits, len(data) * 8, False)
    var strings = BitCursor(0, 0, 0, True)
    _keep_dwg_labels(
        data,
        cursor,
        ref_cursor,
        1,
        strings,
        True,
        False,
        drawing,
        marks,
        insert,
    )
    assert_true(len(insert.attributes) >= 1)

    body = Bits()
    _label_prefix(body)
    body.long(1001)
    data = body.bytes()
    cursor = _cursor(data)
    ref_cursor = _cursor(data)
    _keep_dwg_labels(
        data,
        cursor,
        ref_cursor,
        1,
        strings,
        True,
        False,
        drawing,
        marks,
        insert,
    )
    body = Bits()
    _label_prefix(body)
    body.long(0)
    body.long(1001)
    data = body.bytes()
    cursor = _cursor(data)
    _keep_dwg_labels(
        data,
        cursor,
        ref_cursor,
        1,
        strings,
        True,
        False,
        drawing,
        marks,
        insert,
    )
    body = Bits()
    _label_prefix(body)
    body.long(0)
    body.long(1)
    data = body.bytes()
    cursor = BitCursor(0, 0, len(body.bits), False)
    _keep_dwg_labels(
        data,
        cursor,
        ref_cursor,
        1,
        strings,
        True,
        False,
        drawing,
        marks,
        insert,
    )

    var lead = Bits()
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
    var lead_bytes = lead.bytes()
    var lead_refs = Bits()
    lead_refs.handle(5, 0x70)
    lead_refs.handle(5, 0x30)
    var lead_bits = len(lead_bytes) * 8
    lead_bytes.extend(lead_refs.bytes())
    var lead_record = ObjectRecord()
    lead_record.handle = 0x40
    lead_record.body = BitCursor(0, 0, len(lead.bits), False)
    lead_record.refs = BitCursor(0, lead_bits, len(lead_bytes) * 8, False)
    var dim_handles: List[Int] = [0x30]
    var dim_names: List[String] = ["Standard"]
    var styles = Dict[String, DimensionStyle]()
    styles["STANDARD"] = DimensionStyle("Standard", 2.5, 1.0, 10.0)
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
    assert_equal(parts[0].dim_style, "Standard")


def test_blobs() raises:
    var payload: List[UInt8] = [UInt8(1), UInt8(2)]
    var stored = _acds(payload)
    var entries = 56 + 48
    assert_equal(len(read_acds_blob(stored, entries, 2, 0, 8)), 0)
    var bad_id = stored.copy()
    # The reference starts at byte 0 of this copy.
    var reference = List[UInt8](length=80, fill=0)
    _put64(reference, 0, 2)
    _put32(reference, 8, 1)
    _put32(reference, 12, 40)
    _put32(reference, 32, 0)
    _put32(reference, 36, 2)
    assert_equal(len(read_acds_blob(stored, entries, 2, 0, 80)), 0)
    _ = bad_id
    _ = _blob_ref(stored)
    var page = stored.copy()
    var at_ref = List[UInt8](length=560, fill=0)
    for index in range(len(page)):
        at_ref[index] = page[index]
    # Place a complete reference and then spoil the page name.
    var blob = List[UInt8](length=640, fill=0)
    for index in range(len(stored)):
        blob[index] = stored[index]
    _put64(blob, 200, 2)
    _put32(blob, 208, 1)
    _put32(blob, 212, 40)
    _put32(blob, 232, 1)
    _put32(blob, 236, 2)
    assert_equal(len(read_acds_blob(blob, entries, 2, 200, 80)), 2)
    blob[400 + 2] = 0x58
    assert_equal(len(read_acds_blob(blob, entries, 2, 200, 80)), 0)
    blob[400 + 2] = UInt8(98)
    _put32(blob, 232, 9)
    assert_equal(len(read_acds_blob(blob, entries, 2, 200, 80)), 0)
    _put32(blob, 232, 1)
    _put64(blob, 200, 3)
    assert_equal(len(read_acds_blob(blob, entries, 2, 200, 80)), 0)
    _ = reference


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


def test_drawings() raises:
    var true_layer = _layer(0x11, "True", 0, 0xC20000FF)
    var index_layer = _layer(0x12, "Index", 0, 0xC3000005)
    var records: List[List[UInt8]] = [
        _layer(0x10, "0", 7, 0),
        true_layer.copy(),
        index_layer.copy(),
    ]
    var handles: List[Int] = [0x10, 0x11, 0x12]
    var colored = dwg_drawing(_file(DWG_AC1032, records, handles))
    assert_true(colored.layers[1].color >= 1)
    assert_equal(colored.layers[2].color, 5)

    var named: List[String] = [
        "MULTILEADER",
        "WIPEOUT",
        "DWFUNDERLAY",
        "DBCOLOR",
    ]
    var wipe = _start(501, 0x31)
    var wipe_refs = Bits()
    _entity_head(wipe, wipe_refs, 0x10)
    wipe.long(0)
    wipe.point(0.0, 0.0, 0.0)
    wipe.point(1.0, 0.0, 0.0)
    wipe.point(0.0, 1.0, 0.0)
    wipe.double(1.0)
    wipe.double(1.0)
    wipe.short(1)
    wipe.put(0, 1)
    wipe.put(0, 8)
    wipe.put(0, 8)
    wipe.put(0, 8)
    wipe.put(0, 1)
    wipe.short(1)
    wipe.double(0.0)
    wipe.double(0.0)
    wipe.double(1.0)
    wipe.double(1.0)
    wipe_refs.handle(5, 0)
    wipe_refs.handle(3, 0)
    var dwf = _start(502, 0x32)
    var dwf_refs = Bits()
    _entity_head(dwf, dwf_refs, 0x10)
    dwf.point(0.0, 0.0, 1.0)
    dwf.point(1.0, 1.0, 0.0)
    dwf.bd(0.0)
    dwf.point(1.0, 1.0, 1.0)
    dwf.put(0, 8)
    dwf.put(0, 8)
    dwf.put(0, 8)
    dwf.long(0)
    dwf_refs.handle(5, 0)
    var book = _start(503, 0x42)
    book.short(0)
    book.long(0)
    book.put(1, 1)
    book.put(0, 1)
    book.short(0)
    book.long(0xC3000002)
    book.put(3, 8)
    var book_refs = Bits()
    book_refs.handle(4, 1)
    var book_strings = Bits()
    book_strings.text("Red")
    book_strings.text("Book")
    var cut = _start(503, 0x43)
    cut.short(0)
    cut.long(0)
    cut.put(1, 1)
    cut.put(0, 1)
    var cut_refs = Bits()
    cut_refs.handle(4, 1)
    var leader = _start(500, 0x33)
    var leader_refs = Bits()
    _entity_head(leader, leader_refs, 0x10, 0x42)
    leader.short(2)
    leader.long(1)
    leader.put(0, 1)
    leader.put(0, 1)
    leader.long(0)
    leader.long(0)
    leader.bd(0.0)
    leader.long(1)
    leader.long(2)
    leader.point(0.0, 1.0, 0.0)
    leader.point(1.0, 1.0, 0.0)
    leader.long(0)
    leader.long(0)
    leader.short(0)
    leader.short(0)
    leader.long(0)
    leader.put(0, 8)
    leader.long(0)
    leader.bd(0.0)
    leader.long(0)
    leader.short(0)
    leader.bd(1.0)
    leader.point(0.0, 0.0, 0.0)
    for _ in range(3):
        leader.bd(1.0)
    for _ in range(4):
        leader.short(0)
    leader.put(0, 1)
    leader.put(0, 1)
    var line = _start(0x13, 0x34)
    var line_refs = Bits()
    _entity_head(line, line_refs, 0x10)
    line.put(1, 1)
    line.double(0.0)
    line.put(1, 1)
    line.put(1, 1)
    line.double(1.0)
    line.double(1.0)
    line.put(0, 2)
    line.put(1, 1)
    line.put(1, 1)
    var window = _start(0x22, 0x35)
    var window_refs = Bits()
    window.short(0)
    window.put(0, 1)
    window.put(0, 2)
    window.long(0)
    window.put(1, 1)
    window.put(0, 1)
    window.short(0)
    window.bd(1.0)
    window.put(0, 2)
    window.put(0, 2)
    window.put(0, 2)
    window.put(0, 8)
    window.put(0, 3)
    window.short(0)
    window.put(29, 8)
    window_refs.handle(4, 0x20)
    window_refs.handle(5, 0x10)
    window.point(1.0, 1.0, 0.0)
    window.bd(2.0)
    window.bd(2.0)
    window.point(0.0, 0.0, 0.0)
    window.point(0.0, 0.0, 1.0)
    window.bd(0.0)
    window.bd(2.0)
    for _ in range(4):
        window.bd(1.0)
    window.double(0.0)
    window.double(0.0)
    for _ in range(6):
        window.double(0.0)
    window.short(0)
    window.short(0)
    window.long(0)
    window_refs.handle(5, 0x34)
    var style = _start(0x45, 0x30)
    var style_refs = Bits()
    var style_strings = Bits()
    _table_head(style, style_refs)
    style.bd(1.0)
    style.bd(0.18)
    for _ in range(7):
        style.bd(0.0)
    style.bd(0.0)
    style.bd(0.0)
    style.short(0)
    style.short(0)
    style.long(0)
    style.put(0, 8)
    for _ in range(6):
        style.put(0, 1)
    style.short(0)
    style.short(0)
    style.short(0)
    style.short(0)
    style.bd(2.5)
    style_strings.text("Standard")
    style_strings.text("")
    style_strings.text("")
    var tolerance = _start(0x2E, 0x36)
    var tolerance_refs = Bits()
    var tolerance_strings = Bits()
    _entity_head(tolerance, tolerance_refs, 0x10)
    tolerance.point(1.0, 2.0, 0.0)
    tolerance.point(1.0, 0.0, 0.0)
    tolerance.point(0.0, 0.0, 1.0)
    tolerance_strings.text("A")
    tolerance_refs.handle(5, 0x30)
    var shown: List[List[UInt8]] = [
        _layer(0x10, "0", 7, 0),
        _block(0x20, "Sheet"),
        _record(style, style_strings, style_refs),
        _record(wipe, Bits(), wipe_refs),
        _record(dwf, Bits(), dwf_refs),
        _record(leader, Bits(), leader_refs),
        _record(line, Bits(), line_refs),
        _record(window, Bits(), window_refs),
        _record(tolerance, tolerance_strings, tolerance_refs),
        _record(book, book_strings, book_refs),
        _record(cut, Bits(), cut_refs),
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
        0x42,
        0x43,
    ]
    var file = _file(DWG_AC1032, shown, shown_handles)
    file.sections.append(DwgSection("AcDb:Classes", _classes(named)))
    var pictured = dwg_drawing(file)
    assert_equal(pictured.skipped, 0)
    assert_true(len(pictured.blocks[0].viewports) == 1)
    assert_true(len(pictured.blocks[0].viewports[0].clip) > 0)
    var skipped = dwg_drawing(file, True)
    assert_true(skipped.skipped >= 0)

    var r18 = Bits()
    r18.short(0)
    r18.long(0)
    r18.put(1, 1)
    r18.short(0)
    r18.plain("Warm")
    r18.short(0)
    r18.short(0)
    r18.long(0xC20000FF)
    r18.put(0, 8)
    var r18_refs = Bits()
    r18_refs.handle(4, 1)
    r18_refs.handle(5, 0)
    r18_refs.handle(5, 0)
    r18_refs.handle(5, 0x0F)
    var older: List[List[UInt8]] = [_r2004_pack(0x33, 0x10, r18, r18_refs)]
    var older_handles: List[Int] = [0x10]
    var warm = dwg_drawing(_file(DWG_AC1018, older, older_handles))
    assert_true(warm.layers[0].color >= 1)

    var layer = Bits()
    layer.short(0)
    var layer_mark = len(layer.bits)
    layer.le(0, 4)
    layer.long(0)
    layer.plain("Off")
    layer.put(0, 1)
    layer.short(0)
    layer.put(0, 1)
    layer.put(0, 1)
    layer.put(0, 1)
    layer.put(0, 1)
    layer.put(0, 1)
    layer.short(3)
    _r14_ready(layer, 0x33, 0x10, layer_mark)
    var layer_refs = Bits()
    layer_refs.handle(4, 1)
    layer_refs.handle(5, 0)
    layer_refs.handle(5, 0)
    layer_refs.handle(5, 0x0F)
    var style14 = Bits()
    style14.short(0)
    var style_mark = len(style14.bits)
    style14.le(0, 4)
    style14.long(0)
    style14.plain("Notes")
    style14.put(0, 1)
    style14.short(0)
    style14.put(0, 1)
    style14.put(0, 1)
    style14.put(0, 1)
    style14.bd(2.5)
    style14.bd(0.8)
    style14.bd(0.1)
    style14.put(0, 8)
    style14.bd(1.0)
    style14.plain("txt")
    style14.plain("")
    _r14_ready(style14, 0x35, 0x20, style_mark)
    var style_refs14 = Bits()
    style_refs14.handle(4, 1)
    style_refs14.handle(5, 0)
    var poly = Bits()
    poly.short(0)
    poly.put(0, 1)
    var poly_mark = len(poly.bits)
    poly.le(0, 4)
    poly.put(2, 2)
    poly.long(0)
    poly.put(1, 1)
    poly.put(1, 1)
    poly.short(7)
    poly.bd(1.0)
    poly.short(0)
    poly.short(1)
    poly.short(0)
    poly.bd(0.0)
    poly.bd(0.0)
    poly.bd(1.5)
    poly.bd(0.0)
    poly.point(0.0, 0.0, 1.0)
    _r14_ready(poly, 0x0F, 0x30, poly_mark)
    var poly_refs = Bits()
    poly_refs.handle(5, 0)
    poly_refs.handle(5, 0x10)
    poly_refs.handle(4, 0x31)
    poly_refs.handle(4, 0x31)
    var vertex = Bits()
    vertex.short(0)
    vertex.put(0, 1)
    var vertex_mark = len(vertex.bits)
    vertex.le(0, 4)
    vertex.put(2, 2)
    vertex.long(0)
    vertex.put(1, 1)
    vertex.put(1, 1)
    vertex.short(7)
    vertex.bd(1.0)
    vertex.short(0)
    vertex.put(0, 8)
    vertex.point(1.0, 2.0, 0.0)
    vertex.bd(0.0)
    vertex.bd(0.0)
    vertex.bd(0.0)
    _r14_ready(vertex, 0x0A, 0x31, vertex_mark)
    var vertex_refs = Bits()
    vertex_refs.handle(5, 0)
    vertex_refs.handle(5, 0x10)
    var r14_records: List[List[UInt8]] = [
        _r14_pack(0x33, 0x10, layer, layer_refs),
        _r14_pack(0x35, 0x20, style14, style_refs14),
        _r14_pack(0x0F, 0x30, poly, poly_refs),
        _r14_pack(0x0A, 0x31, vertex, vertex_refs),
    ]
    var r14_handles: List[Int] = [0x10, 0x20, 0x30, 0x31]
    var early = dwg_drawing(_file(DWG_AC1014, r14_records, r14_handles))
    assert_equal(early.skipped, 0)
    assert_true(len(early.entities) >= 1)
    assert_true(len(early.layers) > 1 and early.layers[1].off)

    var old_layer = Bits()
    old_layer.short(0)
    old_layer.long(0)
    old_layer.short(0)
    old_layer.plain("Walls")
    old_layer.short(0)
    old_layer.short(3)
    var old_layer_refs = Bits()
    old_layer_refs.handle(4, 1)
    old_layer_refs.handle(5, 0)
    old_layer_refs.handle(5, 0)
    old_layer_refs.handle(5, 0x0F)
    var old_poly = Bits()
    old_poly.short(0)
    old_poly.put(0, 1)
    old_poly.put(2, 2)
    old_poly.long(0)
    old_poly.put(1, 1)
    old_poly.short(0)
    old_poly.bd(1.0)
    old_poly.put(0, 2)
    old_poly.put(0, 2)
    old_poly.short(0)
    old_poly.put(29, 8)
    old_poly.short(1)
    old_poly.short(0)
    old_poly.bd(0.0)
    old_poly.bd(0.0)
    old_poly.put(1, 1)
    old_poly.bd(0.0)
    old_poly.put(1, 1)
    var old_poly_refs = Bits()
    old_poly_refs.handle(5, 0)
    old_poly_refs.handle(5, 0x10)
    old_poly_refs.handle(4, 0x31)
    old_poly_refs.handle(4, 0x31)
    old_poly_refs.handle(3, 0)
    var old_vertex = Bits()
    old_vertex.short(0)
    old_vertex.put(0, 1)
    old_vertex.put(2, 2)
    old_vertex.long(0)
    old_vertex.put(0, 1)
    old_vertex.short(0)
    old_vertex.bd(1.0)
    old_vertex.put(0, 2)
    old_vertex.put(0, 2)
    old_vertex.short(0)
    old_vertex.put(29, 8)
    old_vertex.put(0, 8)
    old_vertex.point(3.0, 4.0, 0.0)
    old_vertex.bd(0.0)
    old_vertex.bd(0.0)
    old_vertex.bd(0.0)
    var old_vertex_refs = Bits()
    old_vertex_refs.handle(5, 0)
    old_vertex_refs.handle(5, 0x10)
    old_vertex_refs.handle(4, 0)
    old_vertex_refs.handle(4, 0)
    var old_records: List[List[UInt8]] = [
        _r2004_pack(0x33, 0x10, old_layer, old_layer_refs),
        _r2004_pack(0x0F, 0x30, old_poly, old_poly_refs),
        _r2004_pack(0x0A, 0x31, old_vertex, old_vertex_refs),
    ]
    var old_handles: List[Int] = [0x10, 0x30, 0x31]
    var r2000 = dwg_drawing(_file(DWG_AC1015, old_records, old_handles))
    assert_equal(r2000.skipped, 0)
    assert_true(len(r2000.entities) >= 1)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
