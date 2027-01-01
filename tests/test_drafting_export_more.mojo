# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""More synthetic drawings for extended DWG export coverage."""

from tests.test_drafting_dwg_left import (
    Bits,
    _block,
    _classes,
    _dimstyle,
    _entity_head,
    _layer,
    _plain_classes,
    _r2004_layer,
    _record,
    _start,
    _style,
    _text,
)
from tests.test_drafting_export import (
    _container,
    _dictionary,
    _handle_map,
    _layout,
    _mline,
    _pack_objects,
    _prefix,
    _scale,
    _visual,
)
from extensions.drafting.acds import DataSection
from extensions.drafting.dwg import DwgSection, DwgSections
from extensions.drafting.dwg_export import (
    DwgObjectIndex,
    _append_dxf_body_from_drawing,
    _class_entries_at,
    _class_entries_plain,
    _close_object_owners,
    _collect_acds,
    _collect_table_records,
    _version_code,
    _version_year,
    dwg_class_entries,
    export_dwg_extended_dxf,
    inspect_dwg_bytes,
    read_dwg_root_dictionary_from_sections,
    write_dwg_acds_section,
)
from extensions.drafting.drawing import Block, Drawing, LineMark, LineType
from extensions.drafting.dwg_export import HandleAllocator
from extensions.drafting.ids import (
    DWG_AC1018,
    DWG_AC1024,
    DWG_AC1032,
    DwgVersion,
)
from std.testing import TestSuite, assert_equal, assert_true


def _cmc(mut body: Bits, aci: Int, rgb: Int):
    body.short(aci)
    body.long(rgb)
    body.put(0, 8)


def _mat_color(mut body: Bits, flag: Int):
    body.put(flag, 8)
    body.bd(1.0)
    if flag != 0:
        body.long(0xC2FFFFFF)


def _mat_mapper(mut body: Bits, mut strings: Bits, source: Int):
    body.bd(1.0)
    body.put(1, 8)
    body.put(1, 8)
    body.put(0, 8)
    for _ in range(16):
        body.bd(1.0)
    body.put(source, 8)
    if source != 0:
        strings.text("tex.png")


def _prefix_xdict(mut body: Bits, mut refs: Bits, owner: Int, xdict: Int):
    body.short(0)
    body.long(0)
    body.put(0, 1)
    body.put(0, 1)
    refs.handle(4, owner)
    refs.handle(3, xdict)


def _packed(body: Bits, strings: Bits, refs: Bits) -> List[UInt8]:
    var data = body.copy()
    data.extend(strings)
    data.le(len(strings.bits), 2)
    data.put(1, 1)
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


def _material(handle: Int, owner: Int, xdict: Int = 0) -> List[UInt8]:
    var body = _start(504, handle)
    var refs = Bits()
    var strings = Bits()
    if xdict != 0:
        _prefix_xdict(body, refs, owner, xdict)
    else:
        _prefix(body, refs, owner)
    strings.text("Steel")
    strings.text("Metal")
    _mat_color(body, 1)
    _mat_color(body, 0)
    _mat_mapper(body, strings, 1)
    _mat_color(body, 1)
    _mat_mapper(body, strings, 0)
    body.bd(0.5)
    _mat_mapper(body, strings, 0)
    body.bd(1.0)
    _mat_mapper(body, strings, 0)
    _mat_mapper(body, strings, 0)
    body.bd(1.0)
    _mat_mapper(body, strings, 0)
    body.bd(1.0)
    body.bd(1.0)
    body.bd(1.0)
    body.long(0)
    body.long(0)
    body.long(0)
    return _record(body, strings, refs)


def _modeldoc(mut body: Bits, mut refs: Bits, mut strings: Bits, owner: Int):
    _prefix(body, refs, owner)
    body.short(0)
    body.put(0, 1)
    body.long(0)
    strings.text("Style1")
    strings.text("Desc1")


def _detail(handle: Int, owner: Int) -> List[UInt8]:
    var body = _start(507, handle)
    var refs = Bits()
    var strings = Bits()
    _modeldoc(body, refs, strings, owner)
    body.short(0)
    body.long(0)
    _cmc(body, 0, 0xC0000000)
    body.bd(2.5)
    body.bd(1.0)
    body.put(0, 8)
    _cmc(body, 0, 0xC0000000)
    body.bd(3.0)
    body.long(0)
    _cmc(body, 0, 0xC0000000)
    _cmc(body, 0, 0xC0000000)
    body.bd(2.0)
    body.long(0)
    body.bd(1.0)
    body.long(0)
    body.long(0)
    _cmc(body, 0, 0xC0000000)
    body.long(0)
    _cmc(body, 0, 0xC0000000)
    body.put(0, 8)
    strings.text("A")
    strings.text("PAT")
    for _ in range(6):
        refs.handle(4, 5)
    return _record(body, strings, refs)


def _section_style(handle: Int, owner: Int) -> List[UInt8]:
    var body = _start(508, handle)
    var refs = Bits()
    var strings = Bits()
    _modeldoc(body, refs, strings, owner)
    body.short(0)
    body.long(0)
    _cmc(body, 0, 0xC0000000)
    body.bd(2.5)
    _cmc(body, 0, 0xC0000000)
    body.bd(3.0)
    body.bd(1.0)
    body.long(0)
    _cmc(body, 0, 0xC0000000)
    body.long(0)
    _cmc(body, 0, 0xC0000000)
    body.bd(1.0)
    body.bd(1.0)
    _cmc(body, 0, 0xC0000000)
    body.bd(2.0)
    body.long(0)
    body.bd(1.0)
    body.long(0)
    _cmc(body, 0, 0xC0000000)
    _cmc(body, 0, 0xC0000000)
    body.bd(1.0)
    body.long(0)
    body.put(0, 1)
    body.put(1, 1)
    body.long(0)
    body.bd(1.0)
    body.long(0)
    body.bd(1.0)
    body.long(1)
    body.bd(45.0)
    strings.text("ex")
    strings.text("lbl")
    strings.text("ANSI31")
    for _ in range(6):
        refs.handle(4, 5)
    return _record(body, strings, refs)


def _mleader_style(handle: Int, owner: Int) -> List[UInt8]:
    var body = _start(505, handle)
    var refs = Bits()
    var strings = Bits()
    _prefix(body, refs, owner)
    body.short(2)
    body.short(0)
    body.short(0)
    body.short(0)
    body.long(0)
    body.bd(0.0)
    body.bd(0.0)
    body.short(0)
    _cmc(body, 1, 0)
    refs.handle(4, 1)
    body.long(0)
    body.put(0, 1)
    body.bd(0.0)
    body.put(0, 1)
    body.bd(0.0)
    strings.text("MS")
    refs.handle(4, 1)
    body.bd(0.0)
    strings.text("T")
    refs.handle(4, 1)
    body.short(0)
    body.short(0)
    body.short(0)
    body.short(0)
    _cmc(body, 1, 0)
    body.bd(0.0)
    body.put(0, 1)
    body.put(0, 1)
    body.bd(0.0)
    refs.handle(4, 1)
    _cmc(body, 1, 0)
    body.bd(0.0)
    body.bd(0.0)
    body.bd(0.0)
    body.put(0, 1)
    body.bd(0.0)
    body.put(0, 1)
    body.short(0)
    body.bd(0.0)
    body.put(0, 1)
    body.put(0, 1)
    body.bd(0.0)
    body.short(0)
    body.short(0)
    body.short(0)
    body.put(0, 1)
    return _record(body, strings, refs)


def _linked_format(mut body: Bits, mut strings: Bits, mut refs: Bits):
    body.long(0)
    body.long(0x100)
    body.long(1)
    body.long(0)
    strings.text("fmt")
    body.bd(0.0)
    body.bd(1.0)
    body.long(1)
    _cmc(body, 0, 0xC20000FF)
    refs.handle(4, 5)
    body.bd(2.0)


def _linked_style(
    mut body: Bits,
    mut strings: Bits,
    mut refs: Bits,
    margins: Int,
    borders: Int,
    mask: Int,
):
    body.long(0)
    body.short(1)
    body.long(mask)
    body.long(0)
    _cmc(body, 0, 0xC8000000)
    body.long(0)
    _linked_format(body, strings, refs)
    body.short(margins)
    if (margins & 1) != 0:
        for _ in range(6):
            body.bd(0.5)
    body.long(borders)
    for _ in range(borders):
        body.long(0x3F)
        body.long(0x3F)
        body.long(0)
        _cmc(body, 0, 0xC0000000)
        body.long(15)
        refs.handle(4, 0)
        body.long(0)
        body.bd(0.0)


def _table_style(handle: Int, owner: Int) -> List[UInt8]:
    var body = _start(506, handle)
    var refs = Bits()
    var strings = Bits()
    _prefix(body, refs, owner)
    body.put(0, 8)
    strings.text("Std")
    body.long(0)
    body.long(0)
    refs.handle(4, 5)
    _linked_style(body, strings, refs, 1, 0, 0x10000)
    body.long(0)
    body.long(0)
    strings.text("")
    body.long(3)
    for rid in range(1, 4):
        body.long(rid)
        _linked_style(body, strings, refs, 0, 1 if rid == 1 else 0, 0)
        body.long(rid)
        body.long(0)
        strings.text("")
    return _record(body, strings, refs)


def _vport(handle: Int, table: Int) -> List[UInt8]:
    var body = _start(0x41, handle)
    var refs = Bits()
    var strings = Bits()
    body.short(0)
    body.long(0)
    body.put(0, 1)
    body.put(0, 1)
    body.short(0)
    refs.handle(4, table)
    refs.handle(4, 0x60)
    refs.handle(4, 0)
    strings.text("*Active")
    body.bd(10.0)
    body.bd(20.0)
    body.double(0.0)
    body.double(0.0)
    body.point(0.0, 0.0, 0.0)
    body.point(0.0, 0.0, 1.0)
    for _ in range(4):
        body.bd(0.0)
    for _ in range(4):
        body.put(0, 1)
    body.put(0, 8)
    body.put(0, 1)
    body.put(0, 8)
    body.bd(0.0)
    body.bd(0.0)
    _cmc(body, 0, 0xC0000000)
    for _ in range(4):
        body.double(0.0)
    body.put(0, 1)
    body.short(100)
    body.put(0, 1)
    body.put(0, 1)
    body.put(0, 1)
    body.put(0, 1)
    body.double(1.0)
    body.double(1.0)
    body.put(0, 1)
    body.put(0, 1)
    body.short(0)
    body.bd(0.0)
    for _ in range(4):
        body.double(1.0)
    body.put(0, 1)
    body.put(1, 1)
    for _ in range(10):
        body.bd(0.0)
    body.short(0)
    body.short(0)
    body.short(0)
    refs.handle(4, 0)
    refs.handle(4, 0x77)
    refs.handle(4, 0)
    refs.handle(4, 0)
    refs.handle(4, 0)
    return _record(body, strings, refs)


def _view(handle: Int, table: Int) -> List[UInt8]:
    var body = _start(0x3D, handle)
    var refs = Bits()
    var strings = Bits()
    body.short(0)
    body.long(0)
    body.put(0, 1)
    body.put(0, 1)
    body.short(0)
    refs.handle(4, table)
    refs.handle(4, 0x60)
    refs.handle(4, 0)
    strings.text("V1")
    body.bd(10.0)
    body.bd(20.0)
    body.double(0.0)
    body.double(0.0)
    body.point(0.0, 0.0, 0.0)
    body.point(0.0, 0.0, 1.0)
    body.bd(0.0)
    body.bd(50.0)
    body.bd(0.0)
    body.bd(0.0)
    for _ in range(3):
        body.put(0, 1)
    body.put(1, 1)
    body.put(0, 8)
    for _ in range(9):
        body.put(0, 1)
    body.bd(0.0)
    body.bd(0.0)
    body.short(0)
    body.long(0)
    body.put(0, 8)
    body.put(0, 1)
    body.put(1, 1)
    body.point(0.0, 0.0, 0.0)
    body.point(1.0, 0.0, 0.0)
    body.point(0.0, 1.0, 0.0)
    body.bd(0.0)
    body.short(0)
    body.put(0, 1)
    refs.handle(4, 0)
    refs.handle(4, 0x77)
    for _ in range(4):
        refs.handle(4, 0)
    return _record(body, strings, refs)


def _hatch_min(handle: Int) -> List[UInt8]:
    var body = _start(0x4E, handle)
    var refs = Bits()
    var strings = Bits()
    _entity_head(body, refs, 0x10)
    body.long(0)
    body.long(0)
    body.bd(0.0)
    body.bd(0.0)
    body.long(0)
    body.bd(0.0)
    body.long(0)
    strings.text("LINEAR")
    body.bd(0.0)
    body.point(0.0, 0.0, 1.0)
    strings.text("SOLID")
    body.put(1, 1)
    body.put(0, 1)
    body.long(1)
    body.long(2)
    body.put(0, 1)
    body.put(0, 1)
    body.long(1)
    body.double(0.0)
    body.double(0.0)
    body.long(0)
    body.short(0)
    body.short(1)
    body.long(1)
    body.double(0.0)
    body.double(0.0)
    return _record(body, strings, refs)


def _dimassoc(handle: Int, owner: Int, dimension: Int) -> List[UInt8]:
    var body = _start(509, handle)
    var refs = Bits()
    var strings = Bits()
    body.short(0)
    body.long(1)
    body.put(1, 1)
    body.put(0, 1)
    refs.handle(4, owner)
    refs.handle(4, owner)
    refs.handle(4, dimension)
    body.long(1)
    body.put(0, 1)
    body.put(0, 8)
    strings.text("AcDbOsnapPointRef")
    body.put(1, 8)
    body.short(1)
    refs.handle(4, 0x30)
    body.short(2)
    body.long(1)
    body.short(0)
    body.bd(0.0)
    body.point(0.0, 0.0, 0.0)
    body.put(0, 1)
    return _record(body, strings, refs)


def _sortents(handle: Int, owner: Int, block: Int) -> List[UInt8]:
    var body = _start(510, handle)
    var refs = Bits()
    var strings = Bits()
    _prefix(body, refs, owner)
    body.long(1)
    body.handle(4, 0x40)
    refs.handle(4, block)
    refs.handle(4, 0x40)
    return _record(body, strings, refs)


def _mleader(handle: Int, type: Int) -> List[UInt8]:
    var body = _start(type, handle)
    var refs = Bits()
    var strings = Bits()
    _entity_head(body, refs, 0x10)
    body.short(2)
    body.long(0)
    body.bd(1.0)
    body.point(0.0, 0.0, 0.0)
    for _ in range(3):
        body.bd(1.0)
    for _ in range(4):
        body.short(0)
    body.put(0, 1)
    body.put(0, 1)
    body.point(0.0, 0.0, 0.0)
    body.point(1.0, 0.0, 0.0)
    body.point(0.0, 1.0, 0.0)
    body.put(0, 1)
    body.short(0)
    body.short(0)
    refs.handle(4, 1)
    body.long(0)
    body.short(0)
    _cmc(body, 1, 0)
    refs.handle(4, 1)
    body.long(0)
    body.put(0, 1)
    body.put(0, 1)
    body.bd(0.0)
    refs.handle(4, 1)
    body.bd(0.0)
    body.short(0)
    refs.handle(4, 1)
    body.short(0)
    body.short(0)
    body.short(0)
    body.short(0)
    _cmc(body, 1, 0)
    body.put(0, 1)
    refs.handle(4, 1)
    _cmc(body, 1, 0)
    body.point(0.0, 0.0, 0.0)
    body.bd(0.0)
    body.short(0)
    body.put(0, 1)
    body.long(0)
    body.put(0, 1)
    body.short(0)
    body.short(0)
    body.bd(0.0)
    body.short(0)
    body.short(0)
    body.short(0)
    body.put(0, 1)
    return _record(body, strings, refs)


def _table(handle: Int, type: Int, block: Int, style: Int = 1) -> List[UInt8]:
    var body = _start(type, handle)
    var refs = Bits()
    var strings = Bits()
    _entity_head(body, refs, 0x10)
    body.point(0.0, 0.0, 0.0)
    body.put(3, 2)
    body.bd(0.0)
    body.point(1.0, 0.0, 0.0)
    body.put(0, 1)
    refs.handle(4, block)
    body.put(0, 8)
    refs.handle(4, style)
    body.long(0)
    body.long(0)
    strings.text("name")
    strings.text("desc")
    body.long(1)
    strings.text("col0")
    body.long(0)
    body.long(0)
    _linked_style(body, strings, refs, 1, 2, 0)
    body.long(0)
    body.bd(10.0)
    body.long(1)
    body.long(1)
    body.long(0)
    strings.text("c")
    body.long(0)
    body.long(0)
    body.long(1)
    refs.handle(4, 8)
    body.long(0)
    body.long(0)
    body.long(0)
    body.long(1)
    body.long(1)
    body.long(0)
    body.long(0)
    body.long(42)
    body.long(0)
    strings.text("u")
    strings.text("v")
    body.long(0)
    body.short(1)
    _linked_format(body, strings, refs)
    _linked_style(body, strings, refs, 0, 1, 0)
    body.long(0)
    body.long(1)
    body.long(0)
    body.bd(1.0)
    body.bd(2.0)
    body.long(1)
    refs.handle(4, 12)
    body.point(0.0, 0.0, 0.0)
    body.point(1.0, 0.0, 0.0)
    for _ in range(4):
        body.bd(0.0)
    body.long(0)
    body.long(0)
    body.long(0)
    _linked_style(body, strings, refs, 1, 0, 0)
    body.long(0)
    body.bd(5.0)
    body.long(0)
    _linked_style(body, strings, refs, 1, 0, 0x10000)
    body.long(1)
    body.long(0)
    body.long(0)
    body.long(0)
    body.long(0)
    refs.handle(4, 0x67)
    body.short(0)
    body.point(1.0, 0.0, 0.0)
    body.long(0)
    body.long(0)
    return _record(body, strings, refs)


def _named(type: Int, handle: Int, name: String) -> List[UInt8]:
    var body = _start(type, handle)
    var refs = Bits()
    var strings = Bits()
    _prefix(body, refs, 1)
    strings.text(name)
    return _record(body, strings, refs)


def _stub(type: Int, handle: Int, owner: Int) -> List[UInt8]:
    var body = _start(type, handle)
    var refs = Bits()
    var strings = Bits()
    _prefix(body, refs, owner)
    strings.text("x")
    return _record(body, strings, refs)


def _action(mut body: Bits, mut refs: Bits):
    body.short(2)
    body.long(0)
    refs.handle(4, 1)
    refs.handle(3, 0)
    body.long(0)
    body.long(0)
    body.long(0)
    body.short(0)
    body.long(0)
    body.short(0)
    body.long(0)


def _history(handle: Int, owner: Int) -> List[UInt8]:
    var body = _start(511, handle)
    var refs = Bits()
    var strings = Bits()
    body.short(0)
    body.long(0)
    body.put(1, 1)
    body.put(0, 1)
    refs.handle(4, 0)
    body.long(1)
    body.long(2)
    body.long(3)
    body.put(1, 1)
    body.put(0, 1)
    refs.handle(4, 0x20)
    _ = owner
    return _record(body, strings, refs)


def _network(handle: Int, owner: Int) -> List[UInt8]:
    var body = _start(512, handle)
    var refs = Bits()
    var strings = Bits()
    _prefix(body, refs, owner)
    _action(body, refs)
    body.short(0)
    body.long(0)
    body.long(0)
    body.long(0)
    return _record(body, strings, refs)


def _variable(handle: Int, owner: Int) -> List[UInt8]:
    var body = _start(515, handle)
    var refs = Bits()
    var strings = Bits()
    _prefix(body, refs, owner)
    _action(body, refs)
    body.short(2)
    strings.text("v")
    strings.text("v")
    strings.text("v")
    strings.text("v")
    body.short(90)
    body.long(7)
    body.put(0, 1)
    body.put(0, 1)
    body.long(1)
    refs.handle(4, 0x15)
    body.long(0)
    return _record(body, strings, refs)


def _dim_body(handle: Int, owner: Int) -> List[UInt8]:
    var body = _start(518, handle)
    var refs = Bits()
    var strings = Bits()
    _prefix(body, refs, owner)
    body.short(1)
    body.short(1)
    strings.text("d1")
    body.short(1)
    return _record(body, strings, refs)


def _eval_graph(handle: Int, owner: Int) -> List[UInt8]:
    var body = _start(519, handle)
    var refs = Bits()
    var strings = Bits()
    _prefix(body, refs, owner)
    body.long(1)
    body.long(0)
    body.long(2)
    body.long(0)
    body.long(32)
    body.long(1)
    refs.handle(3, 0x7E)
    for _ in range(4):
        body.long(0)
    body.long(1)
    body.long(32)
    body.long(2)
    refs.handle(3, 0x7F)
    for _ in range(4):
        body.long(0)
    body.long(0)
    return _record(body, strings, refs)


def _constraint_v1(handle: Int, owner: Int) -> List[UInt8]:
    var body = _start(513, handle)
    var refs = Bits()
    var strings = Bits()
    _prefix(body, refs, owner)
    _action(body, refs)
    body.long(2)
    body.put(0, 1)
    body.point(0.0, 0.0, 0.0)
    body.point(1.0, 0.0, 0.0)
    body.point(0.0, 1.0, 0.0)
    refs.handle(3, 0)
    body.long(0)
    body.long(0)
    body.long(0)
    body.long(0)
    body.put(0, 1)
    body.long(0)
    body.long(0)
    return _packed(body, strings, refs)


def _constraint_v2(handle: Int, owner: Int) -> List[UInt8]:
    var body = _start(513, handle)
    var refs = Bits()
    var strings = Bits()
    _prefix(body, refs, owner)
    _action(body, refs)
    body.long(2)
    body.put(0, 1)
    body.point(1.0, 0.0, 0.0)
    body.point(1.0, 0.0, 0.0)
    body.point(0.0, 1.0, 0.0)
    refs.handle(3, 0)
    body.long(0)
    body.long(10)
    body.long(0)
    body.long(0)
    body.put(0, 1)
    body.long(0)
    body.long(0)
    return _packed(body, strings, refs)


def _geom_dep(handle: Int, owner: Int) -> List[UInt8]:
    var body = _start(514, handle)
    var refs = Bits()
    var strings = Bits()
    _prefix(body, refs, owner)
    body.short(2)
    body.long(0)
    for _ in range(4):
        body.put(0, 1)
    body.long(0)
    refs.handle(4, 0x10)
    body.put(0, 1)
    refs.handle(4, 0)
    refs.handle(4, 0)
    refs.handle(3, 0)
    body.long(0)
    body.short(0)
    body.put(0, 1)
    body.put(0, 1)
    body.long(1)
    body.put(0, 1)
    return _record(body, strings, refs)


def _geom_support(handle: Int, owner: Int) -> List[UInt8]:
    var body = _start(514, handle)
    var refs = Bits()
    var strings = Bits()
    _prefix(body, refs, owner)
    body.short(2)
    body.long(0)
    for _ in range(4):
        body.put(0, 1)
    body.long(0)
    refs.handle(4, 0x10)
    body.put(0, 1)
    refs.handle(4, 0x11)
    refs.handle(4, 0)
    refs.handle(3, 0)
    body.long(0)
    body.short(0)
    body.put(0, 1)
    body.put(0, 1)
    body.long(1)
    body.put(0, 1)
    return _record(body, strings, refs)


def _value_dep(handle: Int, owner: Int) -> List[UInt8]:
    var body = _start(516, handle)
    var refs = Bits()
    var strings = Bits()
    _prefix(body, refs, owner)
    body.short(2)
    body.long(0)
    body.put(0, 1)
    body.put(1, 1)
    body.put(0, 1)
    body.put(0, 1)
    body.long(0)
    refs.handle(4, 0x10)
    body.put(0, 1)
    refs.handle(4, 0)
    refs.handle(4, 0)
    refs.handle(3, 0)
    body.long(0)
    body.short(0)
    strings.text("p")
    body.short(90)
    body.long(3)
    return _record(body, strings, refs)


def _write_dep(handle: Int, owner: Int) -> List[UInt8]:
    var body = _start(517, handle)
    var refs = Bits()
    var strings = Bits()
    _prefix(body, refs, owner)
    body.short(2)
    body.long(0)
    body.put(0, 1)
    body.put(1, 1)
    body.put(0, 1)
    body.put(0, 1)
    body.long(0)
    refs.handle(4, 0x10)
    body.put(0, 1)
    refs.handle(4, 0)
    refs.handle(4, 0)
    refs.handle(3, 0)
    body.long(0)
    return _record(body, strings, refs)


def _table_geom(handle: Int, owner: Int) -> List[UInt8]:
    var body = _start(521, handle)
    var refs = Bits()
    var strings = Bits()
    _prefix(body, refs, owner)
    body.long(1)
    body.long(1)
    body.long(1)
    body.long(0)
    body.bd(1.0)
    body.bd(2.0)
    refs.handle(4, 0)
    body.long(0)
    return _record(body, strings, refs)


def _roundtrip(handle: Int, owner: Int) -> List[UInt8]:
    var body = _start(522, handle)
    var refs = Bits()
    var strings = Bits()
    _prefix(body, refs, owner)
    var words = Bits()
    words.le(102, 2)
    var title = String("ACAD_ROUNDTRIP_2008_TABLE_ENTITY")
    words.le(title.byte_length(), 2)
    for ch in title.as_bytes():
        words.le(Int(ch), 2)
    words.le(360, 2)
    words.le(8, 8)
    words.le(361, 2)
    words.le(9, 8)
    body.long(len(words.bits) // 8)
    body.extend(words)
    body.short(1)
    return _record(body, strings, refs)


def _linear(handle: Int, owner: Int, node_id: Int) -> List[UInt8]:
    var body = _start(526, handle)
    var refs = Bits()
    var strings = Bits()
    _prefix(body, refs, owner)
    body.long(0)
    body.long(1)
    body.long(0)
    body.short(0xD8F1)
    body.long(node_id)
    strings.text("el")
    body.long(1)
    body.long(0)
    body.long(0)
    body.put(0, 1)
    body.put(0, 1)
    body.point(0.0, 0.0, 0.0)
    body.point(1.0, 0.0, 0.0)
    for _ in range(4):
        body.short(0)
    for _ in range(4):
        body.long(0)
    body.short(0)
    strings.text("l1")
    strings.text("l2")
    body.bd(1.0)
    body.long(0)
    for _ in range(3):
        body.bd(0.0)
    body.short(1)
    body.bd(1.0)
    return _record(body, strings, refs)


def _move(handle: Int, owner: Int, node_id: Int) -> List[UInt8]:
    var body = _start(527, handle)
    var refs = Bits()
    var strings = Bits()
    _prefix(body, refs, owner)
    body.long(0)
    body.long(1)
    body.long(0)
    body.short(0xD8F1)
    body.long(node_id)
    strings.text("el")
    body.long(1)
    body.long(0)
    body.long(0)
    body.point(0.0, 0.0, 0.0)
    body.long(2)
    refs.handle(4, 0)
    refs.handle(4, 0x10)
    body.long(1)
    body.long(0)
    body.long(0)
    strings.text("m")
    body.long(0)
    strings.text("m")
    body.bd(1.0)
    body.bd(2.0)
    body.put(0, 8)
    return _record(body, strings, refs)


def _material_xrecord(handle: Int, owner: Int) -> List[UInt8]:
    var body = _start(522, handle)
    var refs = Bits()
    var strings = Bits()
    _prefix(body, refs, owner)
    body.long(0)
    body.short(1)
    return _record(body, strings, refs)


def _field(handle: Int, owner: Int, child: Int) -> List[UInt8]:
    var body = _start(525, handle)
    var refs = Bits()
    var strings = Bits()
    _prefix(body, refs, owner)
    body.long(1)
    body.long(1)
    for _ in range(5):
        body.long(0)
    body.long(0)
    body.long(1)
    body.long(42)
    body.long(0)
    body.long(0)
    body.long(1)
    body.long(0)
    body.long(1)
    body.long(7)
    body.long(12)
    strings.text("fmt")
    strings.text("eval")
    strings.text("child")
    strings.text("u")
    strings.text("f")
    strings.text("val")
    strings.text("k")
    strings.text("u2")
    refs.handle(4, child)
    refs.handle(4, 0x50)
    return _record(body, strings, refs)


def _line_type(handle: Int) -> List[UInt8]:
    var body = _start(0x39, handle)
    var refs = Bits()
    var strings = Bits()
    body.short(0)
    body.long(0)
    body.put(1, 1)
    body.put(0, 1)
    body.short(0)
    refs.handle(4, 1)
    refs.handle(5, 0)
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
    strings.text("Dashed")
    refs.handle(5, 0)
    return _record(body, strings, refs)


def test_styled_drawing() raises:
    var root_keys: List[String] = [
        "ACAD_LAYOUT",
        "ACAD_SCALELIST",
        "ACAD_VISUALSTYLE",
        "ACAD_GROUP",
        "ACAD_MATERIAL",
        "ACAD_MLEADERSTYLE",
        "ACAD_MLINESTYLE",
        "ACAD_TABLESTYLE",
        "ACAD_DETAILVIEWSTYLE",
        "ACAD_SECTIONVIEWSTYLE",
    ]
    var root_targets: List[Int] = [
        0x50,
        0x51,
        0x52,
        0x53,
        0x54,
        0x55,
        0x56,
        0x57,
        0x5A,
        0x5B,
    ]
    var one: List[String] = ["Item"]
    var records: List[List[UInt8]] = [
        _dictionary(0x0C, root_keys, root_targets),
        _layer(0x10, "0", 7, 0),
        _named(0x43, 0x11, "ACAD"),
        _dimstyle(0x12, "Standard", 2.5),
        _block(0x20, "Door"),
        _block(0x21, "*Model_Space"),
        _block(0x22, "*Paper_Space"),
        _style(0x30, "Standard"),
        _line_type(0x32),
        _text(0x40, 0x30),
        _hatch_min(0x41),
        _vport(0x42, 0x0A),
        _view(0x44, 0x0B),
        _dimassoc(0x45, 0x0C, 0x40),
        _sortents(0x46, 0x0C, 0x20),
        _mleader(0x47, 523),
        _table(0x48, 520, 0x20),
        _dictionary(0x50, one, [0x60], 0x0C),
        _dictionary(0x51, one, [0x61], 0x0C),
        _dictionary(0x52, one, [0x62], 0x0C),
        _dictionary(0x53, one, [0x63], 0x0C),
        _dictionary(0x54, ["Steel"], [0x64], 0x0C, 0),
        _dictionary(0x55, one, [0x65], 0x0C),
        _dictionary(0x56, one, [0x66], 0x0C),
        _dictionary(0x57, one, [0x67], 0x0C),
        _dictionary(0x5A, one, [0x6A], 0x0C),
        _dictionary(0x5B, one, [0x6B], 0x0C),
        _layout(0x60, 0x50, 0x20),
        _scale(0x61, 0x51),
        _visual(0x62, 0x52),
        _material(0x64, 0x54, 0x80),
        _mleader_style(0x65, 0x55),
        _mline(0x66, 0x56),
        _table_style(0x67, 0x57),
        _detail(0x6A, 0x5A),
        _section_style(0x6B, 0x5B),
        _history(0x70, 0x0C),
        _network(0x71, 0x0C),
        _constraint_v1(0x72, 0x0C),
        _geom_dep(0x73, 0x0C),
        _variable(0x74, 0x0C),
        _value_dep(0x75, 0x0C),
        _write_dep(0x76, 0x0C),
        _dim_body(0x77, 0x0C),
        _eval_graph(0x78, 0x0C),
        _table_geom(0x79, 0x0C),
        _roundtrip(0x7A, 0x0C),
        _stub(524, 0x7B, 0x0C),
        _field(0x7C, 0x0C, 0x7D),
        _field(0x7D, 0x0C, 0x7C),
        _linear(0x7E, 0x78, 1),
        _move(0x7F, 0x78, 2),
        _dictionary(0x80, ["X"], [0x81], 0x64, 0),
        _material_xrecord(0x81, 0x80),
        _constraint_v2(0x82, 0x0C),
        _geom_support(0x83, 0x0C),
        _mline(0x85, 0x56, 0x49),
    ]
    var handles: List[Int] = [
        0x0C,
        0x10,
        0x11,
        0x12,
        0x20,
        0x21,
        0x22,
        0x30,
        0x32,
        0x40,
        0x41,
        0x42,
        0x44,
        0x45,
        0x46,
        0x47,
        0x48,
        0x50,
        0x51,
        0x52,
        0x53,
        0x54,
        0x55,
        0x56,
        0x57,
        0x5A,
        0x5B,
        0x60,
        0x61,
        0x62,
        0x64,
        0x65,
        0x66,
        0x67,
        0x6A,
        0x6B,
        0x70,
        0x71,
        0x72,
        0x73,
        0x74,
        0x75,
        0x76,
        0x77,
        0x78,
        0x79,
        0x7A,
        0x7B,
        0x7C,
        0x7D,
        0x7E,
        0x7F,
        0x80,
        0x81,
        0x82,
        0x83,
        0x85,
    ]
    var names: List[String] = [
        "SCALE",
        "LAYOUT",
        "VISUALSTYLE",
        "MLINESTYLE",
        "MATERIAL",
        "MLEADERSTYLE",
        "TABLESTYLE",
        "ACDBDETAILVIEWSTYLE",
        "ACDBSECTIONVIEWSTYLE",
        "DIMASSOC",
        "SORTENTSTABLE",
        "ACSH_HISTORY_CLASS",
        "ACDBASSOCNETWORK",
        "ACDBASSOC2DCONSTRAINTGROUP",
        "ACDBASSOCGEOMDEPENDENCY",
        "ACDBASSOCVARIABLE",
        "ACDBASSOCVALUEDEPENDENCY",
        "ACDBASSOCDEPENDENCY",
        "ASSOCDIMDEPENDENCYBODY",
        "ACAD_EVALUATION_GRAPH",
        "ACAD_TABLE",
        "TABLEGEOMETRY",
        "XRECORD",
        "MULTILEADER",
        "SPATIAL_FILTER",
        "FIELD",
        "BLOCKLINEARPARAMETER",
        "BLOCKMOVEACTION",
    ]
    var data = _container(
        "AC1032",
        List[UInt8](length=32, fill=0),
        _classes(names),
        _pack_objects(records, handles),
        _handle_map(records, handles),
    )
    var summary = inspect_dwg_bytes(data)
    assert_true(summary.layout_count > 0)
    assert_true(summary.assoc_dep_decoded >= 2)
    var dxf = export_dwg_extended_dxf(data)
    assert_true(Bool(dxf.find("EOF")))


def test_r2004_tables() raises:
    var records: List[List[UInt8]] = [_r2004_layer(0x10, "0")]
    var handles: List[Int] = [0x10]
    var data = _container(
        "AC1018",
        List[UInt8](length=32, fill=0),
        _plain_classes(500, ["SCALE"]),
        _pack_objects(records, handles),
        _handle_map(records, handles),
    )
    var summary = inspect_dwg_bytes(data)
    assert_true(summary.version_year == 2004)
    var dxf = export_dwg_extended_dxf(data)
    assert_true(Bool(dxf.find("EOF")))
    var file = DwgSections(DWG_AC1018, 0)
    file.sections.append(
        DwgSection("AcDb:AcDbObjects", _pack_objects(records, handles))
    )
    file.sections.append(
        DwgSection("AcDb:Handles", _handle_map(records, handles))
    )
    var index = DwgObjectIndex(file)
    assert_true(index.r2004)
    var missing = DwgSections(DWG_AC1032, 0)
    missing.sections.append(
        DwgSection("AcDb:AcDbObjects", List[UInt8](length=4, fill=0))
    )
    _ = DwgObjectIndex(missing)


def _u32(mut data: List[UInt8], at: Int, value: Int):
    data[at] = UInt8(value & 0xFF)
    data[at + 1] = UInt8((value >> 8) & 0xFF)
    data[at + 2] = UInt8((value >> 16) & 0xFF)
    data[at + 3] = UInt8((value >> 24) & 0xFF)


def _u64(mut data: List[UInt8], at: Int, value: Int):
    _u32(data, at, value)
    _u32(data, at + 4, 0)


def _ascii_at(mut data: List[UInt8], at: Int, text: String):
    var bytes = text.as_bytes()
    for index in range(len(bytes)):
        data[at + index] = bytes[index]


def _acds_png() -> List[UInt8]:
    var data = List[UInt8](length=520, fill=0)
    data[0] = 106
    data[1] = 97
    data[2] = 114
    data[3] = 100
    _u32(data, 12, 2)
    _u32(data, 24, 64)
    _u32(data, 32, 3)
    _u32(data, 40, 1)
    data[64] = 0xAC
    data[65] = 0xD5
    _ascii_at(data, 66, "segidx")
    _u32(data, 72, 0)
    _u64(data, 124, 160)
    _u32(data, 132, 120)
    _u64(data, 136, 300)
    _u32(data, 144, 160)
    data[160] = 0xAC
    data[161] = 0xD5
    _ascii_at(data, 162, "datidx")
    _u32(data, 168, 1)
    _u32(data, 208, 1)
    _u32(data, 216, 2)
    _u32(data, 220, 0)
    data[300] = 0xAC
    data[301] = 0xD5
    _ascii_at(data, 302, "_data_")
    _u32(data, 308, 2)
    _u32(data, 348, 20)
    _u32(data, 352, 1)
    _u64(data, 356, 0x44)
    _u32(data, 364, 68)
    var png: List[Int] = [
        0x89,
        0x50,
        0x4E,
        0x47,
        0x0D,
        0x0A,
        0x1A,
        0x0A,
        0x00,
        0x00,
        0x00,
        0x0D,
        0x49,
        0x48,
        0x44,
        0x52,
    ]
    _u32(data, 368, 45)
    for index in range(len(png)):
        data[372 + index] = UInt8(png[index])
    var tail: List[Int] = [
        0x00,
        0x00,
        0x00,
        0x00,
        0x49,
        0x45,
        0x4E,
        0x44,
        0xAE,
        0x42,
        0x60,
        0x82,
    ]
    for index in range(len(tail)):
        data[372 + 45 - 12 + index] = UInt8(tail[index])
    return data^


def test_missing_refs() raises:
    var keys: List[String] = ["ACAD_LAYOUT", "ACAD_SCALELIST"]
    var targets: List[Int] = [0x50, 0x51]
    var records: List[List[UInt8]] = [
        _dictionary(0x0C, keys, targets),
        _layer(0x10, "0", 7, 0),
        _dictionary(0x50, ["Gone"], [0x90], 0x0C),
        _dictionary(0x51, [""], [0], 0x0C),
    ]
    var handles: List[Int] = [0x0C, 0x10, 0x50, 0x51]
    var names: List[String] = ["SCALE", "LAYOUT"]
    var data = _container(
        "AC1032",
        List[UInt8](length=32, fill=0),
        _classes(names),
        _pack_objects(records, handles),
        _handle_map(records, handles),
    )
    var dxf = export_dwg_extended_dxf(data)
    assert_true(Bool(dxf.find("EOF")))
    var zero_records: List[List[UInt8]] = [_dictionary(0, keys, targets)]
    var zero_handles: List[Int] = [0x0C]
    var zero_file = DwgSections(DWG_AC1032, 0)
    zero_file.sections.append(
        DwgSection(
            "AcDb:AcDbObjects", _pack_objects(zero_records, zero_handles)
        )
    )
    zero_file.sections.append(
        DwgSection("AcDb:Handles", _handle_map(zero_records, zero_handles))
    )
    var root = read_dwg_root_dictionary_from_sections(zero_file)
    assert_equal(root.handle, 0)


def test_export_edges() raises:
    assert_equal(_version_code(DwgVersion(9)), "")
    assert_equal(_version_year(DwgVersion(9)), 0)
    var records: List[List[UInt8]] = [_layer(0x10, "0", 7, 0)]
    var handles: List[Int] = [0x10]
    var file = DwgSections(DWG_AC1032, 0)
    file.sections.append(
        DwgSection("AcDb:AcDbObjects", _pack_objects(records, handles))
    )
    file.sections.append(
        DwgSection("AcDb:Handles", _handle_map(records, handles))
    )
    var index = DwgObjectIndex(file)
    assert_true(not index.find_record(0, 0x33))
    assert_true(not index.find_record(1, 0x33))
    assert_true(Bool(index.find_record(0x10, 0x33)))
    assert_true(not index.find_record(0x10, 0x35))
    index.by_handle[0x10] = -1
    assert_true(not index.find_record(0x10))
    index.by_handle[0x10] = 4
    assert_true(not index.find_record(0x10))
    var pair_records: List[List[UInt8]] = [
        _dictionary(0x0C, ["ACAD_LAYOUT"], [0x50]),
        _layer(0x10, "0", 7, 0),
        _layer(0x11, "A", 7, 0),
        _style(0x30, "Standard"),
        _dictionary(0x90, ["Item"], [0x10], 0x0C),
    ]
    var pair_handles: List[Int] = [0x0C, 0x10, 0x11, 0x30, 0x90]
    var pair_file = DwgSections(DWG_AC1032, 0)
    pair_file.sections.append(
        DwgSection(
            "AcDb:AcDbObjects", _pack_objects(pair_records, pair_handles)
        )
    )
    pair_file.sections.append(
        DwgSection("AcDb:Handles", _handle_map(pair_records, pair_handles))
    )
    var pair_index = DwgObjectIndex(pair_file)
    pair_index.by_handle[0x10] = 2
    assert_true(not pair_index.find_record(0x10))

    var drawing = Drawing()
    var dashed = LineType("Dashed")
    dashed.pattern.append(1.0)
    dashed.pattern.append(-1.0)
    dashed.pattern.append(0.5)
    var shape = LineMark()
    shape.kind = 1
    shape.absolute = True
    shape.shape = 2
    shape.style = "Standard"
    var text = LineMark()
    text.kind = 2
    text.text = "HW"
    text.style = ""
    var plain = LineMark()
    dashed.marks.append(shape^)
    dashed.marks.append(text^)
    dashed.marks.append(plain^)
    drawing.line_types.append(dashed^)
    drawing.blocks.append(Block("*Paper_Space"))
    var alloc = HandleAllocator()
    var raw = String(
        "0\nSECTION\n2\nBLOCKS\n8\n0\n0\nBLOCK\n2\nMissing\n0\nENDBLK\n0\nENDSEC\n0\nSECTION\n2\nENTITIES\n0\nLINE\n5\n20\n67\n1\n0\nENDSEC\n5\n21\n"
    )
    var out = String()
    var blocks = Dict[Int, Int]()
    blocks[0x99] = 0x60
    blocks[0x21] = 0x61
    var mapped = Dict[Int, Int]()
    var layers: List[Int] = [0x10]
    pair_index.by_handle[0x10] = 1
    _append_dxf_body_from_drawing(
        out, drawing, raw, layers, pair_index, alloc, blocks, mapped
    )
    assert_true(Bool(out.find("74")))
    var close_body = String("0\nLINE\n5\n20\n0\nDICTIONARY\n5\n30\n330\n0\n")
    var close_objects = String(
        "0\nSCALE\n5\n40\n330\n90\n0\nDICTIONARY\n5\n90\n330\n0C\n0\nSORTENTSTABLE\n5\n41\n330\n90\n0\nACAD_EVALUATION_GRAPH\n5\n42\n330\n90\n"
    )
    _close_object_owners(pair_index, 0x0C, close_body, close_objects, alloc)
    assert_true(close_objects.byte_length() > 0)

    var blank = List[UInt8](length=8, fill=0)
    assert_equal(len(_class_entries_at(blank, 0)), 0)
    var short_bits = List[UInt8](length=32, fill=0)
    short_bits[24] = 8
    assert_equal(len(_class_entries_at(short_bits, 24)), 0)
    var huge_bits = List[UInt8](length=32, fill=0)
    huge_bits[24] = 0xFF
    huge_bits[25] = 0xFF
    assert_equal(len(_class_entries_at(huge_bits, 24)), 0)
    var no_strings = _classes(["SCALE"])
    no_strings[len(no_strings) - 1] = 0
    assert_equal(len(_class_entries_at(no_strings, 24)), 0)
    var bad_last = _classes(["SCALE"])
    bad_last[28] = 0
    bad_last[29] = 0
    _ = _class_entries_at(bad_last, 24)
    var bad_number = Bits()
    bad_number.short(500)
    bad_number.put(0, 17)
    bad_number.short(1)
    bad_number.short(0)
    bad_number.put(0, 1)
    bad_number.short(0)
    for _ in range(5):
        bad_number.long(0)
    var bad_strings = Bits()
    bad_strings.text("App")
    bad_strings.text("AcDb")
    bad_strings.text("SCALE")
    bad_number.extend(bad_strings)
    bad_number.le(len(bad_strings.bits), 2)
    bad_number.put(1, 1)
    var bad_class = List[UInt8](length=24, fill=0)
    var bad_bits = 32 + len(bad_number.bits)
    for index in range(4):
        bad_class.append(UInt8((bad_bits >> (8 * index)) & 0xFF))
    bad_class.extend(bad_number.bytes())
    assert_equal(len(_class_entries_at(bad_class, 24)), 0)
    var plain_short = List[UInt8](length=24, fill=0)
    plain_short[20] = 8
    assert_equal(len(_class_entries_plain(plain_short)), 0)
    var plain_huge = List[UInt8](length=28, fill=0)
    plain_huge[20] = 0xFF
    plain_huge[21] = 0xFF
    assert_equal(len(_class_entries_plain(plain_huge)), 0)
    var plain_ok = _plain_classes(500, ["SCALE"])
    _ = _class_entries_plain(plain_ok)
    var shifted = DwgSections(DWG_AC1024, 0)
    var raw_classes = _classes(["IMAGE"])
    var at16 = List[UInt8]()
    for _ in range(16):
        at16.append(0)
    for index in range(24, len(raw_classes)):
        at16.append(raw_classes[index])
    shifted.sections.append(DwgSection("AcDb:Classes", at16^))
    assert_true(len(dwg_class_entries(shifted)) >= 1)
    var nowhere = DwgSections(DWG_AC1024, 0)
    nowhere.sections.append(
        DwgSection("AcDb:Classes", List[UInt8](length=40, fill=0))
    )
    assert_equal(len(dwg_class_entries(nowhere)), 0)

    var acds = _acds_png()
    var acds_file = DwgSections(DWG_AC1032, 0)
    acds_file.sections.append(DwgSection("AcDb:AcDsPrototype_1b", acds.copy()))
    var acds_out = String()
    assert_true(write_dwg_acds_section(acds_out, acds_file) >= 1)
    var hidden = DataSection()
    assert_true(_collect_acds(hidden, acds_file, False) >= 0)
    var bad_count = acds.copy()
    _u32(bad_count, 32, 0)
    var bad_file = DwgSections(DWG_AC1032, 0)
    bad_file.sections.append(DwgSection("AcDb:AcDsPrototype_1b", bad_count^))
    assert_equal(write_dwg_acds_section(acds_out, bad_file), 0)
    var bad_seg = acds.copy()
    bad_seg[64] = 0
    var seg_file = DwgSections(DWG_AC1032, 0)
    seg_file.sections.append(DwgSection("AcDb:AcDsPrototype_1b", bad_seg^))
    assert_equal(write_dwg_acds_section(acds_out, seg_file), 0)
    var bad_dat = acds.copy()
    bad_dat[160] = 0
    var dat_file = DwgSections(DWG_AC1032, 0)
    dat_file.sections.append(DwgSection("AcDb:AcDsPrototype_1b", bad_dat^))
    assert_equal(write_dwg_acds_section(acds_out, dat_file), 0)

    var broken = List[UInt8](length=12, fill=0)
    var broken_records: List[List[UInt8]] = [broken^]
    var broken_handles: List[Int] = [0x10]
    var broken_file = DwgSections(DWG_AC1032, 0)
    broken_file.sections.append(
        DwgSection(
            "AcDb:AcDbObjects", _pack_objects(broken_records, broken_handles)
        )
    )
    broken_file.sections.append(
        DwgSection("AcDb:Handles", _handle_map(broken_records, broken_handles))
    )
    var broken_index = DwgObjectIndex(broken_file)
    var broken_h = List[Int]()
    var broken_n = List[String]()
    _collect_table_records(broken_index, 0x33, broken_h, broken_n)
    var early = DwgSections(DWG_AC1018, 0)
    early.sections.append(
        DwgSection(
            "AcDb:AcDbObjects", _pack_objects(broken_records, broken_handles)
        )
    )
    early.sections.append(
        DwgSection("AcDb:Handles", _handle_map(broken_records, broken_handles))
    )
    var early_index = DwgObjectIndex(early)
    _collect_table_records(early_index, 0x33, broken_h, broken_n)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
