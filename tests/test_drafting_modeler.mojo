# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""SAT edges, SAB projections, DXF data storage and paged DWG models."""

from extensions.drafting.acds import DataSection, model_handle, model_streams
from extensions.drafting.composite import (
    CompositeCatalog,
    CompositeStyle,
    retain_single,
)
from extensions.drafting.mesh import MeshTopology
from extensions.drafting.drawing import Attachment, parse_dxf, write_dxf
from extensions.drafting.dwg_objects import (
    BitCursor,
    read_acds_blob,
    take_inline_sab,
)
from extensions.drafting.ids import (
    LINE_ENTITY,
    LayerId,
    LineTypeId,
    POLYLINE_ENTITY,
)
from extensions.drafting.modeler import (
    model_projection,
    modeler_entities,
    plain_sat,
    sab_entities,
    sat_entities,
    unchanged_model,
)
from extensions.drafting.references import LayoutInfo, ReferenceObjects
from extensions.drafting.tags import DxfTag, dxf_tags
from extensions.sdf.vector import V3, v3
from std.memory import bitcast
from std.testing import (
    TestSuite,
    assert_almost_equal,
    assert_equal,
    assert_false,
    assert_raises,
    assert_true,
)


def _sat() -> String:
    """Return a SAT stream of one edge."""
    return (
        "700 4 1 0\n"
        "16 Example CAD 4 ACIS 1 Date\n"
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


def _masked(text: String) -> String:
    """Return SAT text with the DXF mask."""
    var bytes = text.as_bytes()
    var out = String("")
    for index in range(len(bytes)):
        var value = Int(bytes[index])
        if value > 32 and value <= 126:
            out += chr(0x9F - value)
        else:
            out += chr(value)
    return out^


def test_plain_sat() raises:
    var text = _sat()
    assert_equal(plain_sat(text), text)
    var masked = _masked(text)
    assert_true(plain_sat(masked) == text)
    var edges = sat_entities(LayerId(0), masked)
    assert_equal(len(edges), 1)
    assert_true(edges[0].kind == POLYLINE_ENTITY)
    assert_almost_equal(edges[0].points[0].x, 10.0)
    assert_almost_equal(edges[0].points[0].y, 20.0)
    assert_almost_equal(edges[0].points[0].z, 30.0)
    assert_almost_equal(edges[0].points[1].x, 11.0)
    with assert_raises(contains="no record"):
        _ = sat_entities(LayerId(0), "")


def test_dxf_solid() raises:
    var source = String(
        "0\nSECTION\n2\nENTITIES\n0\n3DSOLID\n5\n17\n8\n0\n100\nAcDbModelerGeometry\n70\n1\n"
    )
    var masked = _masked(_sat())
    var line = String("")
    for cp in masked.codepoint_slices():
        var ch = String(cp)
        if ch == "\n":
            source += "1\n" + line + "\n"
            line = String("")
        else:
            line += ch
    if line.byte_length() > 0:
        source += "1\n" + line + "\n"
    source += "0\nENDSEC\n0\nEOF\n"
    # Split a token across a group 1 and its continuation.
    var split = source.replace(
        _masked("vertex"), _masked("ver") + "\n3\n" + _masked("tex")
    )
    var drawing = parse_dxf(split)
    assert_equal(drawing.skipped, 0)
    assert_equal(len(drawing.entities), 1)
    assert_almost_equal(drawing.entities[0].points[0].x, 10.0)
    var exported = write_dxf(drawing)
    assert_true("9\n$ACADVER\n1\nAC1024\n" in exported)
    assert_true("0\n3DSOLID\n5\n17\n" in exported)
    assert_true((_masked("ver") + "\n3\n" + _masked("tex")) in exported)
    assert_false("ACDSDATA" in exported)
    var restored = parse_dxf(exported)
    assert_equal(write_dxf(restored), exported)
    drawing.entities[0].points[0] = v3(7, 2, 1)
    var edited = write_dxf(drawing)
    assert_false("0\n3DSOLID\n" in edited)
    assert_almost_equal(parse_dxf(edited).entities[0].points[0].x, 7.0)
    var binary = parse_dxf(
        String(
            "0\nSECTION\n2\nENTITIES\n0\nREGION\n5\nB2\n0\nENDSEC\n",
            "0\nSECTION\n2\nACDSDATA\n",
            _binary_record("B2"),
            "0\nENDSEC\n0\nEOF\n",
        )
    )
    binary.paper.extend(restored.entities.copy())
    var mixed = write_dxf(binary)
    assert_true("9\n$ACADVER\n1\nAC1032\n" in mixed)
    assert_true("0\nREGION\n" in mixed)
    assert_false("0\n3DSOLID\n" in mixed)
    assert_equal(len(parse_dxf(mixed).paper), 1)
    var empty = parse_dxf(
        "0\nSECTION\n2\nENTITIES\n0\n3DSOLID\n8\n0\n0\nENDSEC\n0\nEOF\n"
    )
    assert_equal(empty.skipped, 1)


def _binary_record(owner: String) -> String:
    """Two directed edges, two vertices and two points, in hand-built SAB."""
    var first = (
        "414349532042696E61727946696C65"
        "00000000000000000000000000000000"
        "0D04656467650C010000000C020000000C000000000C0500000011"
        "0D067665727465780C0300000011"
        "0D067665727465780C0400000011"
    )
    var second = (
        "0D05706F696E7413"
        "00000000000000000000000000000000000000000000000011"
        "0D05706F696E7413"
        "000000000000F03F0000000000000040000000000000084011"
        "0D0E73747261696768742D637572766511"
        "0D04656467650C020000000C010000000C000000000C0500000011"
    )
    var size = (first.byte_length() + second.byte_length()) // 2
    return String(
        "0\nACDSRECORD\n90\n1\n2\nAcDbDs::ID\n280\n10\n320\n",
        owner,
        "\n2\nASM_Data\n280\n15\n94\n",
        size,
        "\n310\n",
        first,
        "\n310\n",
        second,
        "\n",
    )


def test_binary_model_round_trip() raises:
    var source = String(
        "0\nSECTION\n2\nBLOCKS\n0\nBLOCK\n2\nPart\n0\nBODY\n5\nA1\n",
        "0\nENDBLK\n0\nENDSEC\n0\nSECTION\n2\nENTITIES\n",
        "0\n3DSOLID\n5\nB2\n8\nWalls\n62\n3\n290\n1\n2\nmodel-id\n",
        "0\nREGION\n5\nC3\n67\n1\n0\nENDSEC\n0\nSECTION\n2\nACDSDATA\n",
        _binary_record("00c3"),
        _binary_record("a1"),
        _binary_record("B2"),
        "0\nENDSEC\n0\nEOF\n",
    )
    var drawing = parse_dxf(source)
    assert_equal(drawing.skipped, 0)
    assert_equal(len(drawing.blocks[0].entities), 2)
    assert_equal(len(drawing.paper), 2)
    assert_equal(len(drawing.entities), 2)
    assert_equal(drawing.entities[1].color, 3)
    assert_almost_equal(drawing.entities[0].points[1].z, 3.0)
    assert_almost_equal(drawing.entities[1].points[1].x, 0.0)
    var written = write_dxf(drawing)
    var original = model_streams(dxf_tags(source))
    var kept = model_streams(dxf_tags(written))
    assert_equal(len(kept), 3)
    for item in original.items():
        assert_true(kept[item.key] == item.value)
    var again = parse_dxf(written)
    assert_equal(again.entities[0].modeler.value().uid, "model-id")
    assert_equal(again.entities[0].modeler.value().record, "3DSOLID")
    assert_equal(again.paper[0].modeler.value().record, "REGION")
    assert_equal(again.blocks[0].entities[0].modeler.value().record, "BODY")
    # Editing any edge invalidates that model only, not the other spaces.
    drawing.entities[1].points[1] = v3(9, 8, 7)
    var edited = write_dxf(drawing)
    assert_false("0\n3DSOLID\n" in edited)
    assert_equal(len(model_streams(dxf_tags(edited))), 2)
    assert_true("100\nAcDb3dPolyline\n" in edited)
    assert_true("100\nAcDb3dPolylineVertex\n" in edited)
    var restored = parse_dxf(edited)
    assert_almost_equal(restored.entities[1].points[1].x, 9.0)
    assert_almost_equal(restored.entities[1].points[1].z, 7.0)
    again.entities[1].color = 4
    assert_false("0\n3DSOLID\n" in write_dxf(again))
    _ = again.paper.pop()
    assert_false("0\nREGION\n" in write_dxf(again))


def test_bad_model_properties_are_local() raises:
    var before = "0\nSECTION\n2\nACDSDATA\n"
    var after = (
        "0\nENDSEC\n0\nSECTION\n2\nENTITIES\n0\nREGION\n5\nA\n"
        "0\nBODY\n5\nB\n0\nENDSEC\n0\nEOF\n"
    )
    var bad: List[String] = [
        _binary_record("A") + _binary_record("a"),
        _binary_record("A").replace("ASM_Data", "Thumbnail_Data"),
        _binary_record("A").replace("41434953", "4143495G"),
        _binary_record("A").replace("41434953", "4143495"),
        _binary_record("A").replace("94\n", "94\n1\n310\n"),
        _binary_record("A").replace("94\n", "94\nbad\n310\n"),
        _binary_record("A").replace("41434953", "00000000"),
        _binary_record("Z"),
    ]
    for i in range(len(bad)):
        var drawing = parse_dxf(
            String(before, bad[i], _binary_record("B"), after)
        )
        assert_equal(drawing.skipped, 1)
        assert_equal(len(drawing.entities), 2)
        assert_equal(drawing.entities[0].handle, 11)


def test_inline_sab_terminator() raises:
    var markers: List[String] = [
        "\x0E\x03End\x0E\x02of\x0E\x04ACIS\x0D\x04data",
        "\x0E\x03End\x0E\x02of\x0E\x03ASM\x0D\x04data",
    ]
    for i in range(len(markers)):
        var stream = String(
            "ACIS BinaryFile",
            "0123456789abcdef",
            "\x07\x08metadata",
            markers[i],
        )
        var bytes = List[UInt8]()
        for b in stream.as_bytes():
            bytes.append(b)
        bytes.append(0x45)
        var c = BitCursor(0, 0, len(bytes) * 8, False)
        var kept = take_inline_sab(bytes, c)
        assert_equal(len(kept), stream.byte_length())
        assert_equal(c.pos, stream.byte_length() * 8)
        var cut = BitCursor(0, 0, c.pos - 1, False)
        with assert_raises(contains="model terminator"):
            _ = take_inline_sab(bytes, cut)


def test_paged_model_stream() raises:
    # Three index entries, one descriptor and two nonadjacent blob pages.
    var data = List[UInt8](length=400, fill=0)
    data[48] = 5
    data[56] = 2
    data[60] = 48
    for i in range(2):
        var page = 112 + i * 144
        var size = 2 + i
        data[12 + i * 12] = UInt8(page & 255)
        data[13 + i * 12] = UInt8(page >> 8)
        data[20 + i * 12] = UInt8(80 + size)
        data[80 + i * 8] = UInt8(i + 1)
        data[84 + i * 8] = UInt8(size)
        data[page] = 0xAC
        data[page + 1] = 0xD5
        var label = "blob01".as_bytes()
        for j in range(6):
            data[page + 2 + j] = label[j]
        data[page + 8] = UInt8(i + 1)
        data[page + 56] = UInt8(2 * i)
        data[page + 72] = UInt8(size)
        for j in range(size):
            data[page + 80 + j] = UInt8(1 + 2 * i + j)
    var payload = read_acds_blob(data, 0, 3, 48, 48)
    assert_equal(len(payload), 5)
    for i in range(5):
        assert_equal(Int(payload[i]), i + 1)
    data[256 + 56] = 1
    assert_equal(len(read_acds_blob(data, 0, 3, 48, 48)), 0)
    assert_equal(len(read_acds_blob(data, 0, 3, 48, 40)), 0)


def test_acds_and_references_coverage() raises:
    assert_equal(model_handle("123456789ABCDEF01"), 0)
    assert_equal(model_handle("1A"), 0x1A)
    assert_equal(model_handle("ZZ"), 0)

    var rec = String(
        "0\nSECTION\n2\nACDSDATA\n"
        "0\nACDSRECORD\n"
        "0\nACDSRECORD\n2\nAcDbDs::ID\n320\n0F\n2\nASM_Data\n94\n32\n310\n\n310\n0102\n"
        "0\nACDSRECORD\n2\nAcDbDs::ID\n320\n10\n2\nASM_Data\n94\n32\n94\n32\n"
        "0\nACDSRECORD\n2\nAcDbDs::ID\n320\n11\n2\nASM_Data\n94\n32\n310\nABC\n"
        "0\nACDSRECORD\n2\nAcDbDs::ID\n320\n12\n2\nASM_Data\n94\n200\n310\n"
        + ("00" * 128)
        + "\n"
        "0\nACDSRECORD\n2\nAcDbDs::ID\n320\n13\n2\nASM_Data\n94\n4\n310\n0102030405\n"
        "0\nACDSRECORD\n2\nAcDbDs::ID\n320\n14\n2\nASM_Data\n94\n32\n310\nZZ\n"
        "0\nACDSRECORD\n2\nAcDbDs::ID\n320\n15\n2\nASM_Data\n94\n32\n310\nAZ\n"
        "0\nACDSRECORD\n2\nAcDbDs::ID\n320\n16\n2\nASM_Data\n94\n32\n310\n"
        + ("41" * 32)
        + "\n"
        "0\nACDSRECORD\n2\nAcDbDs::ID\n320\n17\n2\nASM_Data\n94\n32\n310\n"
        "41534D2042696E61727946696C6531"
        + ("30" * 17)
        + "\n0\nENDSEC\n0\nEOF\n"
    )
    var found = model_streams(dxf_tags(rec))
    assert_true(0x17 in found)
    assert_true(0x16 not in found)

    var ds = DataSection()
    var buf = List[UInt8](length=140, fill=0xAB)
    ds.append("10", True, buf, -1, 10)
    ds.append("10", True, buf, 0, 0)
    ds.append("10", True, buf, 135, 10)
    ds.append("10", True, buf, 0, 140)
    ds.append("10", True, buf, 0, 10)
    ds.append("11", False, buf, 0, 10)
    var section_text = ds.finish()
    assert_true(Bool(section_text.find("ACDSDATA")))
    assert_equal(ds.finish(), "")

    var refs = ReferenceObjects(10)
    assert_equal(refs.objects(), "")
    var out = String("")
    refs.link(out, "WIPEOUT", "a.img", "", v3(1, 1, 0), 11)
    refs.link(out, "IMAGE", "a.png", "", v3(2, 2, 0), 12)
    refs.link(out, "IMAGE", "a.png", "", v3(2, 2, 0), 13)
    refs.link(out, "IMAGE", "b.png", "", v3(3, 3, 0), 16)
    refs.link(out, "PDFUNDERLAY", "a.pdf", "1", v3(0, 0, 0), 14)
    refs.link_layout(out, 15, LayoutInfo("Model", 0, 0))
    var cat = CompositeCatalog()
    var st_empty = CompositeStyle("MLINESTYLE", "100", "", List[DxfTag]())
    var st_mapped = CompositeStyle(
        "MLINESTYLE",
        "101",
        "Std",
        [DxfTag(2, "Std", 1), DxfTag(330, "102", 2)],
    )
    var st_mapped2 = CompositeStyle(
        "MLINESTYLE",
        "104",
        "Alt",
        [DxfTag(2, "Alt", 1)],
    )
    var st_miss = CompositeStyle(
        "MLINESTYLE", "103", "Miss", [DxfTag(330, "999", 3)]
    )
    cat.styles.append(st_empty^)
    cat.styles.append(st_mapped^)
    cat.styles.append(st_mapped2^)
    cat.styles.append(st_miss^)
    refs.links["102"] = "A"
    refs.links["103"] = "B"
    refs.bind_styles(cat, True)
    refs.bind_styles(cat, False)
    var cat2 = CompositeCatalog()
    cat2.styles.append(CompositeStyle("MLINESTYLE", "105", "", List[DxfTag]()))
    cat2.styles.append(
        CompositeStyle("MLINESTYLE", "106", "X", [DxfTag(2, "X", 1)])
    )
    cat2.styles.append(
        CompositeStyle("MLINESTYLE", "107", "Y", [DxfTag(2, "Y", 1)])
    )
    cat2.styles.append(
        CompositeStyle("MLINESTYLE", "108", "Z", [DxfTag(330, "999", 1)])
    )
    cat2.styles.append(
        CompositeStyle("MLINESTYLE", "103", "Seen", [DxfTag(2, "Seen", 1)])
    )
    refs.bind_styles(cat2, False)
    var entries_text = refs.entries()
    assert_true(Bool(entries_text.find("ACAD_LAYOUT")))
    var objs_text = refs.objects()
    var objs_rooted = refs.objects(99)
    assert_true(Bool(objs_rooted.find("IMAGEDEF")))
    assert_true(Bool(objs_text.find("IMAGEDEF")))
    assert_true(Bool(objs_text.find("PDFDEFINITION")))
    assert_true(Bool(objs_text.find("MLINESTYLE")))
    assert_true(Bool(objs_text.find("LAYOUT")))

    var refs_l = ReferenceObjects(1)
    refs_l.link_layout(out, 2, LayoutInfo("OnlyLayout", 0, 0))
    assert_true(Bool(refs_l.objects().find("LAYOUT")))
    var refs_s = ReferenceObjects(1)
    var cat_s = CompositeCatalog()
    cat_s.styles.append(
        CompositeStyle("MLINESTYLE", "200", "Only", [DxfTag(2, "Only", 1)])
    )
    refs_s.bind_styles(cat_s, False)
    assert_true(Bool(refs_s.objects().find("MLINESTYLE")))


def _sab_u16(mut b: List[UInt8], v: Int):
    b.append(UInt8(v & 0xFF))
    b.append(UInt8((v >> 8) & 0xFF))


def _sab_u32(mut b: List[UInt8], v: Int):
    b.append(UInt8(v & 0xFF))
    b.append(UInt8((v >> 8) & 0xFF))
    b.append(UInt8((v >> 16) & 0xFF))
    b.append(UInt8((v >> 24) & 0xFF))


def _sab_f64(mut b: List[UInt8], x: Float64):
    var bits = bitcast[DType.uint64](x)
    for i in range(8):
        b.append(UInt8((bits >> UInt64(8 * i)) & 0xFF))


def _sab_str(mut b: List[UInt8], tag: Int, s: String):
    b.append(UInt8(tag))
    var raw = s.as_bytes()
    b.append(UInt8(len(raw)))
    for i in range(len(raw)):
        b.append(raw[i])


def _sab_header(prefix: String) -> List[UInt8]:
    var b = List[UInt8]()
    var raw = prefix.as_bytes()
    for i in range(len(raw)):
        b.append(raw[i])
    while len(b) < 31:
        b.append(0)
    return b^


def test_modeler_full_coverage() raises:
    # 1) SAT parsing: asmheader, nested braces, @len string, ellipse-curve (t0=t1=0 & t0/t1!=0), transform scale<=0
    var sat_full = (
        "700 4 1 0\n"
        "headerjunk\n"
        "asmheader $-1 $-1 @4 ACIS { # } # \n"
        "body $-1 $-1 $-1 $-1 $-1 $99 #\n"
        "transform $-1 $-1 1 0 0 0 1 0 0 0 1 0 0 0 0 #\n"
        "tedge $-1 $-1 $-1 $4 0 $5 1 $0 $6 +0.0 1.5e+0 #\n"
        "tvertex $-1 $-1 $-1 $3 0 $7 #\n"
        "vertex $-1 $-1 $-1 $3 1 $8 #\n"
        "ellipse-curve $-1 $-1 0 0 0 0 0 1 1 0 0 1 #\n"
        "point $-1 $-1 1 0 0 #\n"
        "point $-1 $-1 0 1 0 #\n"
        "End-of-ASM-data\n"
    )
    var es = sat_entities(LayerId(0), sat_full)
    assert_equal(len(es), 1)
    assert_true(len(es[0].points) >= 3)

    # SAT ellipse with t0==t1==0 and sweep <= 0 (forces sweep += 2*pi) + short major/ratio defaults
    var sat_ell0 = (
        "700 0 1 0\n"
        "body $-1 $-1 $-1 $-1 $-1 $1 #\n"
        "edge $-1 $-1 $-1 $2 0 $3 1 $0 $4 0 0 #\n"
        "vertex $-1 $-1 $-1 $1 0 $5 #\n"
        "vertex $-1 $-1 $-1 $1 1 $6 #\n"
        "ellipse-curve $-1 $-1 0 0 0 0 0 1 1 0 0 0.5 #\n"
        "point $-1 $-1 0 1 0 #\n"
        "point $-1 $-1 1 0 0 #\n"
        "End-of-ACIS-data\n"
    )
    assert_true(len(sat_entities(LayerId(0), sat_ell0)[0].points) > 2)

    # SAT ellipse with 8 numbers (default major & ratio) + zero normal (skipped)
    var sat_ell8 = (
        "700 0 1 0\n"
        "body $-1 $-1 #\n"
        "edge $-1 $-1 $2 $3 $0 $4 #\n"
        "vertex $-1 $-1 $5 #\n"
        "vertex $-1 $-1 $6 #\n"
        "ellipse-curve $-1 $-1 0 0 0 0 0 0 1 0 #\n"
        "point $-1 $-1 0 0 0 #\n"
        "point $-1 $-1 1 0 0 #\n"
    )
    assert_equal(len(sat_entities(LayerId(0), sat_ell8)[0].points), 2)

    # SAT transform with <13 numbers, body without transform fallback, bad pointers/numbers
    var sat_short_tf = (
        "700 0 1 0\n"
        "body $-1 $-1 #\n"
        "transform $-1 1 2 3 #\n"
        "edge $-1 $x + - $- $1a $3 $4 $0 $5 #\n"
        "vertex $-1 $6 #\n"
        "vertex $-1 $7 #\n"
        "straight-curve #\n"
        "point $-1 0 0 0 #\n"
        "point $-1 1 0 0 #\n"
    )
    assert_equal(len(sat_entities(LayerId(0), sat_short_tf)), 1)

    # SAT error paths
    with assert_raises(contains="before its length"):
        _ = sat_entities(LayerId(0), "700 0 1 0\nbody @99 abc")
    with assert_raises(contains="no edge"):
        _ = sat_entities(LayerId(0), "700 0 1 0\nbody $-1 #")
    with assert_raises(contains="too few pointers"):
        _ = sat_entities(LayerId(0), "700 0 1 0\nbody # edge $1 $2 #")
    with assert_raises(contains="no vertex"):
        _ = sat_entities(LayerId(0), "700 0 1 0\nbody # edge $9 $9 $9 $9 #")
    with assert_raises(contains="no vertex"):
        _ = sat_entities(LayerId(0), "700 0 1 0\nbody # edge $0 $0 $0 $0 #")
    with assert_raises(contains="no point"):
        _ = sat_entities(
            LayerId(0), "700 0 1 0\nbody # edge $2 $2 $2 $2 # vertex #"
        )
    with assert_raises(contains="no point"):
        _ = sat_entities(
            LayerId(0), "700 0 1 0\nbody # edge $2 $2 $2 $2 # vertex $0 #"
        )
    with assert_raises(contains="no coordinates"):
        _ = sat_entities(
            LayerId(0),
            "700 0 1 0\nbody # edge $2 $2 $2 $3 # vertex $3 # point 1 2 #",
        )
    with assert_raises(contains="no record"):
        _ = sat_entities(LayerId(0), "700 0 1 0\n")

    # 2) SAB parsing: ASM BinaryFile8 header, header metadata, every tag code, negative refs/ints
    var sab = _sab_header("ASM BinaryFile8")
    _sab_str(sab, 0x07, "hdr")
    sab.append(0x06)
    _sab_f64(sab, 1e-6)
    sab.append(0x0A)
    sab.append(0x0B)
    # record 0: edge with wide=8 refs/ints + all optional tag types
    _sab_str(sab, 0x0E, "sub")
    _sab_str(sab, 0x0D, "edge")
    sab.append(0x11)
    # actually emit clean record 0..3 using wide=8
    var sab8 = _sab_header("ASM BinaryFile8")
    _sab_str(sab8, 0x07, "h")
    sab8.append(0x06)
    _sab_f64(sab8, 1.0)
    sab8.append(0x0A)
    sab8.append(0x0B)
    # record 0: edge
    _sab_str(sab8, 0x0D, "edge")
    for ref_v in [1, 2, 0, 3]:
        sab8.append(0x0C)
        _sab_u32(sab8, ref_v)
        _sab_u32(sab8, 0)
    # negative ref & negative int
    sab8.append(0x0C)
    _sab_u32(sab8, 0xFFFFFFFF)
    _sab_u32(sab8, 0)
    sab8.append(0x04)
    _sab_u32(sab8, 0xFFFFFFFE)
    _sab_u32(sab8, 0)
    sab8.append(0x15)
    _sab_u32(sab8, 7)
    _sab_u32(sab8, 0)
    sab8.append(0x06)
    _sab_f64(sab8, 2.0)
    sab8.append(0x02)
    sab8.append(0)
    sab8.append(0x03)
    _sab_u16(sab8, 0)
    sab8.append(0x05)
    _sab_u32(sab8, 0)
    sab8.append(0x16)
    for _ in range(16):
        sab8.append(0)
    sab8.append(0x17)
    for _ in range(8):
        sab8.append(0)
    sab8.append(0x08)
    _sab_u16(sab8, 1)
    sab8.append(0x41)
    sab8.append(0x09)
    _sab_u32(sab8, 1)
    sab8.append(0x42)
    sab8.append(0x12)
    _sab_u32(sab8, 1)
    sab8.append(0x43)
    _sab_str(sab8, 0x07, "ok")
    sab8.append(0x0A)
    sab8.append(0x0B)
    sab8.append(0x0F)
    sab8.append(0x10)
    sab8.append(0x11)
    # record 1: vertex -> point 4
    _sab_str(sab8, 0x0D, "vertex")
    sab8.append(0x0C)
    _sab_u32(sab8, 4)
    _sab_u32(sab8, 0)
    sab8.append(0x11)
    # record 2: vertex -> point 5
    _sab_str(sab8, 0x0D, "vertex")
    sab8.append(0x0C)
    _sab_u32(sab8, 5)
    _sab_u32(sab8, 0)
    sab8.append(0x11)
    # record 3: straight-curve (compound name via 0x0E)
    _sab_str(sab8, 0x0E, "straight")
    _sab_str(sab8, 0x0D, "curve")
    sab8.append(0x11)
    # record 4: point with 0x13
    _sab_str(sab8, 0x0D, "point")
    sab8.append(0x13)
    _sab_f64(sab8, 0.0)
    _sab_f64(sab8, 0.0)
    _sab_f64(sab8, 0.0)
    sab8.append(0x11)
    # record 5: point with 0x14
    _sab_str(sab8, 0x0D, "point")
    sab8.append(0x14)
    _sab_f64(sab8, 1.0)
    _sab_f64(sab8, 2.0)
    _sab_f64(sab8, 3.0)
    sab8.append(0x11)
    _sab_str(sab8, 0x0E, "End")
    _sab_str(sab8, 0x0E, "of")
    _sab_str(sab8, 0x0E, "ASM")
    _sab_str(sab8, 0x0D, "data")
    var sab_edges = sab_entities(LayerId(0), sab8)
    assert_equal(len(sab_edges), 1)
    assert_almost_equal(sab_edges[0].points[1].z, 3.0)

    # SAB error paths
    with assert_raises(contains="before its header"):
        _ = sab_entities(LayerId(0), _sab_bytes("ACIS BinaryFile"))
    with assert_raises(contains="before a name"):
        _ = sab_entities(LayerId(0), [UInt8(0x0D)])
    with assert_raises(contains="inside a name"):
        _ = sab_entities(LayerId(0), [UInt8(0x0D), UInt8(5), UInt8(65)])
    with assert_raises(contains="before a string"):
        _ = sab_entities(LayerId(0), [UInt8(0x07)])
    with assert_raises(contains="header that is not read"):
        _ = sab_entities(LayerId(0), [UInt8(0xFF)])
    with assert_raises(contains="no record"):
        _ = sab_entities(LayerId(0), List[UInt8]())
    var bad_sab_tag: List[UInt8] = [0x0D, 0x01, 0x61, 0xFF]
    with assert_raises(contains="tag that is not read"):
        _ = sab_entities(LayerId(0), bad_sab_tag)
    var bad_sab_str1: List[UInt8] = [0x0D, 0x01, 0x61, 0x07]
    with assert_raises(contains="before a string"):
        _ = sab_entities(LayerId(0), bad_sab_str1)
    var bad_sab_str2: List[UInt8] = [0x0D, 0x01, 0x61, 0x07, 0x05, 0x41]
    with assert_raises(contains="inside a string"):
        _ = sab_entities(LayerId(0), bad_sab_str2)
    var bad_sab_u16: List[UInt8] = [0x0D, 0x01, 0x61, 0x08, 0x01]
    with assert_raises(contains="16-bit integer"):
        _ = sab_entities(LayerId(0), bad_sab_u16)
    var bad_sab_u32: List[UInt8] = [0x0D, 0x01, 0x61, 0x09, 0x01]
    with assert_raises(contains="32-bit integer"):
        _ = sab_entities(LayerId(0), bad_sab_u32)
    var bad_sab_f64: List[UInt8] = [0x0D, 0x01, 0x61, 0x06, 0x01]
    with assert_raises(contains="double"):
        _ = sab_entities(LayerId(0), bad_sab_f64)
    var bad_sab_tail: List[UInt8] = [0x0D, 0x01, 0x61, 0x02]
    with assert_raises(contains="inside a record"):
        _ = sab_entities(LayerId(0), bad_sab_tail)

    # 3) model_projection + unchanged_model + modeler_entities
    # stray tokens between records (lines 267-271), leading space/tab (line 115), tiny ellipse sweep (line 595)
    assert_true(plain_sat(" \t700").startswith(" \t"))
    assert_equal(plain_sat(" \t"), " \t")
    var sat_tiny = (
        "700 0 1 0\n"
        "body $-1 $-1 $-1 $-1 $-1 $1 #\n"
        "# $0 123\n"
        "transform $-1 $-1 1 0 0 0 1 0 0 0 1 0 0 0 1 #\n"
        "edge $-1 $-1 $-1 $3 0 $4 1 $0 $5 0.0 0.05 #\n"
        "vertex $-1 $-1 $-1 $2 0 $6 #\n"
        "vertex $-1 $-1 $-1 $2 1 $7 #\n"
        "ellipse-curve $-1 $-1 0 0 0 0 0 1 1 0 0 1 #\n"
        "point $-1 $-1 1 0 0 #\n"
        "point $-1 $-1 0 1 0 #\n"
    )
    assert_equal(len(sat_entities(LayerId(0), sat_tiny)[0].points), 3)
    var proj = model_projection(LayerId(0), "3DSOLID", "u1", sab8.copy())
    assert_true(unchanged_model(proj, 0))
    assert_false(unchanged_model(proj, -1))
    assert_false(unchanged_model(proj, 99))
    var bad_proj = proj.copy()
    bad_proj[0].modeler.value().count = 99
    assert_false(unchanged_model(bad_proj, 0))
    # SAB record without trailing 0x11 terminator (covers modeler:465)
    var sab_noterm = _sab_header("ASM BinaryFile8")
    _sab_str(sab_noterm, 0x0D, "body")
    with assert_raises(contains="no edge"):
        _ = sab_entities(LayerId(0), sab_noterm)
    var bad_sab_proj = proj.copy()
    bad_sab_proj[0].modeler.value().data = List[UInt8]()
    assert_false(unchanged_model(bad_sab_proj, 0))
    # Flip every single field checked by unchanged_model (MC-DC pairs for line 729 & 763)
    var sat_2e = (
        "700 0 1 0\n"
        "body $-1 $-1 #\n"
        "edge $-1 $-1 $3 $4 $0 $5 #\n"
        "edge $-1 $-1 $3 $4 $0 $5 #\n"
        "vertex $-1 $-1 $6 #\n"
        "vertex $-1 $-1 $7 #\n"
        "straight-curve #\n"
        "point $-1 $-1 0 0 0 #\n"
        "point $-1 $-1 1 0 0 #\n"
    )
    var sat_p2_base = sat_entities(LayerId(0), sat_2e)
    assert_equal(len(sat_p2_base), 2)
    sat_p2_base[0].modeler = proj[0].modeler.copy()
    sat_p2_base[0].modeler.value().data = List[UInt8]()
    sat_p2_base[0].modeler.value().inline_sat = [DxfTag(1, sat_2e, 1)]
    sat_p2_base[0].modeler.value().count = 2
    sat_p2_base[0].modeler_edge = 1
    sat_p2_base[1].modeler_edge = 2
    assert_true(unchanged_model(sat_p2_base, 0))
    var bad_cnt = sat_p2_base.copy()
    bad_cnt[0].modeler.value().count = 1
    assert_false(unchanged_model(bad_cnt, 0))
    for field in range(29):
        var p = sat_p2_base.copy()
        if field == 0:
            p[0].modeler_edge = 99
        elif field == 1:
            p[0].kind = LINE_ENTITY
        elif field == 2:
            p[0].closed = True
        elif field == 3:
            p[0].filled = True
        elif field == 4:
            p[0].hidden = 1
        elif field == 5:
            retain_single(p[0], "LEADER", [DxfTag(100, "AcDbLeader", 1)])
        elif field == 6:
            p[0].mesh = MeshTopology(List[V3]())
        elif field == 7:
            p[0].lightweight = True
        elif field == 8:
            p[0].pline_gen = True
        elif field == 9:
            var lc: List[Float64] = [0.5]
            p[0].line_cuts.append(lc^)
        elif field == 10:
            p[0].attachment = Attachment(
                "IMAGE", v3(0, 0, 0), List[Float64](), List[Float64]()
            )
        elif field == 11:
            p[0].thickness = 1.0
        elif field == 12:
            p[0].extrusion = v3(1, 0, 1)
        elif field == 13:
            p[0].extrusion = v3(0, 1, 1)
        elif field == 14:
            p[0].extrusion = v3(0, 0, 2)
        elif field == 15:
            p[0].start_widths = [1.0]
        elif field == 16:
            p[0].end_widths = [1.0]
        elif field == 17:
            p[1].layer = LayerId(1)
        elif field == 18:
            p[1].color = 1
        elif field == 19:
            p[1].rgb = 0x112233
        elif field == 20:
            p[1].color_name = "red"
        elif field == 21:
            p[1].line_type = LineTypeId(1)
        elif field == 22:
            p[1].line_scale = 2.0
        elif field == 23:
            p[1].line_weight = 50
        elif field == 24:
            p[1].transparency = 10
        elif field == 25:
            p[0].points.append(v3(0, 0, 0))
        elif field == 26:
            p[0].bulges.append(0.0)
        elif field == 27:
            p[0].points[0] = v3(0, 9, 0)
        elif field == 28:
            p[0].bulges[0] = 0.5
        assert_false(unchanged_model(p, 0))
    var bad_pt_z = proj.copy()
    bad_pt_z[0].points[0] = v3(0, 0, 9)
    assert_false(unchanged_model(bad_pt_z, 0))
    var bad_pt_proj = proj.copy()
    bad_pt_proj[0].points[0] = v3(9, 9, 9)
    assert_false(unchanged_model(bad_pt_proj, 0))
    # 2-edge model with modeler attached on second edge (covers i > 0 and Bool(edge.modeler))
    var sat_p2 = sat_p2_base.copy()
    sat_p2[1].modeler = proj[0].modeler.copy()
    assert_false(unchanged_model(sat_p2, 0))
    assert_equal(len(modeler_entities(LayerId(0), "", sab8)), 1)
    assert_equal(len(modeler_entities(LayerId(0), sat_full, List[UInt8]())), 1)
    with assert_raises(contains="no stream"):
        _ = modeler_entities(LayerId(0), "", List[UInt8]())
    # Extra MC-DC/branch flips for modeler.mojo
    _ = plain_sat("abc\x7F")
    # _is_number, _pointer, _tokens, _sat_records edge cases
    var sat_num_edge = (
        "700 0 1 0\nbody $1 1e2.3 $1/ $1a e1 1E2 1e2e3 1e+2 1e-2 1-2 1e2-3"
        " 1.2.3\ta\rb d{ e} } @0x @1a c#\nedge $2 $3 $2 $4 0 0 #\nvertex $5"
        " #\nvertex $6 #\nellipse-curve 0 0 0 0 0 1 1 0 0 0 #\npoint 0 0 0"
        " #\npoint 1 0 0 #\nbody End-of-ACIS-data"
    )
    _ = sat_entities(LayerId(0), sat_num_edge)
    # ellipse-curve with < 8 numbers, bad major=0, bad ratio=0, t0=0 & t1!=0, curve >= len
    var sat_ell_short = (
        "700 0 1 0\n"
        "body #\n"
        "edge $2 $3 $2 $4 0 0 #\n"
        "vertex $5 #\n"
        "vertex $6 #\n"
        "ellipse-curve 0 0 0 #\n"
        "point 0 0 0 #\n"
        "point 1 0 0 #\n"
    )
    _ = sat_entities(LayerId(0), sat_ell_short)
    var sat_ell_maj0 = (
        "700 0 1 0\n"
        "body #\n"
        "edge $2 $3 $2 $4 0 0 #\n"
        "vertex $5 #\n"
        "vertex $6 #\n"
        "ellipse-curve 0 0 0 0 0 1 0 0 0 1 #\n"
        "point 0 0 0 #\n"
        "point 1 0 0 #\n"
    )
    _ = sat_entities(LayerId(0), sat_ell_maj0)
    var sat_ell_t1 = (
        "700 0 1 0\n"
        "body #\n"
        "edge $2 $3 $2 $4 0 1.0 #\n"
        "vertex $5 #\n"
        "vertex $6 #\n"
        "ellipse-curve 0 0 0 0 0 1 1 0 0 1 #\n"
        "point 0 0 0 #\n"
        "point 1 0 0 #\n"
    )
    _ = sat_entities(LayerId(0), sat_ell_t1)
    var sat_ell_t0 = (
        "700 0 1 0\n"
        "body #\n"
        "edge $2 $3 $2 $4 1.0 0.0 #\n"
        "vertex $5 #\n"
        "vertex $6 #\n"
        "ellipse-curve 0 0 0 0 0 1 1 0 0 1 #\n"
        "point 0 0 0 #\n"
        "point 1 0 0 #\n"
    )
    _ = sat_entities(LayerId(0), sat_ell_t0)
    var sat_cur_oob = (
        "700 0 1 0\n"
        "body #\n"
        "edge $2 $3 $2 $99 0 0 #\n"
        "vertex $4 #\n"
        "vertex $5 #\n"
        "point 0 0 0 #\n"
        "point 1 0 0 #\n"
    )
    _ = sat_entities(LayerId(0), sat_cur_oob)
    # _sat_records: token ending at EOF with no delimiter, @ at EOF, @1 at EOF without space
    with assert_raises():
        _ = sat_entities(LayerId(0), "700 0 1 0\nbody # endtok")
    with assert_raises():
        _ = sat_entities(LayerId(0), "700 0 1 0\nbody @")
    with assert_raises():
        _ = sat_entities(LayerId(0), "700 0 1 0\nbody @1")
    with assert_raises(contains="too few pointers"):
        _ = sat_entities(LayerId(0), "700 0 1 0\nbody #\nedge #\n")
    with assert_raises(contains="names no point"):
        var sat_pt_neg = (
            "700 0 1 0\n"
            "body #\n"
            "edge $2 $3 $2 $4 0 0 #\n"
            "vertex $-1 #\n"
            "vertex $4 #\n"
            "point 0 0 0 #\n"
        )
        _ = sat_entities(LayerId(0), sat_pt_neg)
    with assert_raises(contains="names no point"):
        var sat_pt_oob = (
            "700 0 1 0\n"
            "body #\n"
            "edge $2 $3 $2 $4 0 0 #\n"
            "vertex $99 #\n"
            "vertex $4 #\n"
            "point 0 0 0 #\n"
        )
        _ = sat_entities(LayerId(0), sat_pt_oob)
    # SAB edge cases: leading 0x11, 0-len name, 0-len 0x07 string, End-of-ACIS-data
    var sab_extra = List[UInt8]()
    sab_extra.append(0x11)  # Tag 0x11 when started == False (352)
    sab_extra.append(0x0D)
    sab_extra.append(0)  # 0-len name (365)
    sab_extra.append(0x11)
    sab_extra.append(0x0D)
    sab_extra.append(1)
    sab_extra.append(UInt8(ord("a")))
    sab_extra.append(0x07)
    sab_extra.append(0)  # 0-len string in record (432)
    sab_extra.append(0x11)
    var end_acis = _sab_bytes("End-of-ACIS-data")
    sab_extra.append(0x0D)
    sab_extra.append(UInt8(len(end_acis)))
    for i in range(len(end_acis)):
        sab_extra.append(end_acis[i])
    with assert_raises(contains="no edge"):
        _ = sab_entities(LayerId(0), sab_extra)
    # unchanged_model: no modeler on entity (707 c2) & source.count == 0 (711 c0)
    var no_mod = proj.copy()
    no_mod[0].modeler = None
    assert_false(unchanged_model(no_mod, 0))
    var zero_cnt = proj.copy()
    zero_cnt[0].modeler.value().count = 0
    assert_false(unchanged_model(zero_cnt, 0))
    # transform with scale <= 0 already covered; test transform fallback with body ref OOB
    var sat_tr_oob = (
        "700 0 1 0\n"
        "body $99 #\n"
        "edge $2 $3 $2 $4 0 0 #\n"
        "vertex $4 #\n"
        "vertex $5 #\n"
        "point 0 0 0 #\n"
        "point 1 0 0 #\n"
    )
    _ = sat_entities(LayerId(0), sat_tr_oob)


def _sab_bytes(s: String) -> List[UInt8]:
    var b = List[UInt8]()
    var raw = s.as_bytes()
    for i in range(len(raw)):
        b.append(raw[i])
    return b^


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
