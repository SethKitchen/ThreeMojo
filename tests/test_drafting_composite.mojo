# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Native DXF records, their projected parts and the links between them."""

from extensions.drafting.acds import ModelerStream
from extensions.drafting.composite import (
    CompositeCatalog,
    CompositeRecord,
    CompositeStyle,
    composite_catalog,
    mapped_fields,
    multiline_cuts,
    multiline_segments,
    retain_record,
    retain_single,
    subclass_fields,
)
from extensions.drafting.drawing import (
    Attachment,
    Attribute,
    Drawing,
    Entity,
    line_entity,
    parse_dxf,
    read_dxf,
    write_dxf,
)
from extensions.drafting.dwg_export import export_dwg_extended_dxf
from extensions.drafting.ids import (
    LayerId,
    LINE_ENTITY,
    LineTypeId,
    TEXT_ENTITY,
)
from extensions.drafting.mesh import MeshTopology
from extensions.drafting.strokes import drawing_strokes
from extensions.drafting.tags import DxfTag, dxf_tags
from units.si import Angle64, DEGREE64
from extensions.sdf.vector import v3
from std.pathlib import Path
from std.testing import (
    TestSuite,
    assert_almost_equal,
    assert_equal,
    assert_false,
    assert_true,
)
from tests._drafting_fixtures import sample_path


def test_lightweight_widths_and_ids() raises:
    var drawing = parse_dxf(
        "0\nSECTION\n2\nENTITIES\n0\nLWPOLYLINE\n100\nAcDbPolyline\n"
        "90\n3\n70\n129\n43\n0.5\n38\n7\n39\n2\n"
        "10\n1\n20\n2\n91\n6\n42\n0.5\n10\n4\n20\n3\n91\n9\n"
        "10\n3\n20\n5\n91\n4\n210\n0\n220\n0\n230\n-1\n0\nEOF\n"
    )
    var text = write_dxf(drawing)
    assert_true("0\nLWPOLYLINE\n" in text)
    assert_true("43\n0.5\n" in text)
    var again = parse_dxf(text)
    assert_true(again.entities[0].lightweight)
    assert_true(again.entities[0].closed and again.entities[0].pline_gen)
    assert_almost_equal(again.entities[0].extrusion.z, -1.0)
    assert_almost_equal(again.entities[0].thickness, 2.0)
    assert_almost_equal(again.entities[0].points[2].z, 7.0)
    assert_almost_equal(again.entities[0].bulges[0], 0.5)
    assert_equal(again.entities[0].vertex_ids[1], 9)
    again.entities[0].end_widths[1] = 0.25
    var changed = write_dxf(again)
    assert_false("43\n0.5\n" in changed)
    assert_almost_equal(parse_dxf(changed).entities[0].end_widths[1], 0.25)


def test_leader_target_and_tolerance() raises:
    var drawing = parse_dxf(
        "0\nSECTION\n2\nTABLES\n0\nTABLE\n2\nDIMSTYLE\n"
        "0\nDIMSTYLE\n2\nDetail\n40\n2\n41\n0.5\n140\n1.5\n0\nENDTAB\n0\nENDSEC\n"
        "0\nSECTION\n2\nENTITIES\n0\nLEADER\n100\nAcDbLeader\n"
        "3\nDetail\n71\n1\n73\n1\n76\n2\n10\n0\n20\n0\n10\n8\n20\n0\n340\nA9\n"
        "0\nTOLERANCE\n5\nA9\n100\nAcDbFcf\n3\nDetail\n"
        "10\n8\n20\n0\n1\n{\\Fgdt;j}%%vA^JB\n11\n1\n21\n0\n0\nEOF\n"
    )
    assert_equal(len(drawing.entities), 3)
    assert_almost_equal(drawing.entities[1].points[1].x, 1.0)
    assert_almost_equal(drawing.entities[2].radius, 3.0)
    var text = write_dxf(drawing)
    assert_true("0\nLEADER\n" in text)
    assert_true("340\nA9\n" in text)
    assert_true("0\nTOLERANCE\n5\nA9\n" in text)
    assert_true("1\n{\\Fgdt;j}%%vA^JB\n" in text)
    assert_false("0\nSOLID\n" in text)
    var again = parse_dxf(text)
    assert_equal(again.entities[2].text, "j|A\nB")
    again.entities[2].text = "changed"
    var edited = write_dxf(again)
    assert_false("0\nTOLERANCE\n" in edited)
    assert_true("1\nchanged\n" in edited)
    _ = drawing.entities.pop()
    var removed = write_dxf(drawing)
    assert_false("340\nA9\n" in removed)
    assert_true("0\nSOLID\n" in removed)


def test_multiline_cut_intervals() raises:
    var drawing = parse_dxf(
        "0\nSECTION\n2\nENTITIES\n0\nMLINE\n100\nAcDbMline\n"
        "2\nPair\n340\nB8\n40\n1\n70\n1\n71\n1\n72\n2\n73\n2\n10\n0\n20\n0\n"
        "11\n0\n21\n0\n12\n1\n22\n0\n13\n0\n23\n1\n"
        "74\n4\n41\n0.5\n41\n0\n41\n3\n41\n6\n75\n2\n42\n2\n42\n4\n"
        "74\n2\n41\n-0.5\n41\n2\n75\n0\n"
        "11\n10\n21\n0\n12\n1\n22\n0\n13\n0\n23\n1\n"
        "74\n2\n41\n0.5\n41\n0\n75\n0\n74\n2\n41\n-0.5\n41\n0\n75\n0\n"
        "0\nENDSEC\n0\nSECTION\n2\nOBJECTS\n0\nMLINESTYLE\n5\nB8\n"
        "100\nAcDbMlineStyle\n2\nPair\n70\n0\n51\n90\n52\n90\n71\n2\n"
        "49\n0.5\n62\n1\n6\nBYLAYER\n49\n-0.5\n62\n2\n6\nBYLAYER\n0\nEOF\n"
    )
    var text = write_dxf(drawing)
    assert_true("0\nMLINE\n" in text)
    assert_true("3\nACAD_MLINESTYLE\n" in text)
    assert_true("75\n2\n42\n2\n42\n4\n" in text)
    assert_false("340\nB8\n" in text)
    var again = parse_dxf(text)
    assert_equal(write_dxf(again), text)
    var strokes = drawing_strokes(again, 0.1)
    assert_equal(len(strokes), 3)
    assert_almost_equal(strokes[0].b.x, 3.0)
    assert_almost_equal(strokes[1].a.x, 6.0)
    assert_almost_equal(strokes[2].a.x, 2.0)
    again.entities[1].color = 4
    var split = write_dxf(again)
    assert_false("0\nMLINE\n" in split)
    var parts = drawing_strokes(parse_dxf(split), 0.1)
    assert_equal(len(parts), 3)
    assert_equal(parts[2].color, 4)
    assert_almost_equal(parts[1].a.x, 6.0)


def test_multileader_edit_and_missing_style() raises:
    var source = (
        "0\nSECTION\n2\nENTITIES\n0\nMULTILEADER\n100\nAcDbMLeader\n"
        "270\n2\n300\nCONTEXT_DATA{\n41\n2\n140\n0.2\n290\n1\n304\nNote\n"
        "12\n4\n22\n2\n302\nLEADER{\n304\nLEADER_LINE{\n10\n0\n20\n0\n"
        "10\n4\n20\n2\n305\n}\n303\n}\n301\n}\n340\n57\n0\nENDSEC\n"
        "0\nSECTION\n2\nOBJECTS\n0\nMLEADERSTYLE\n5\n57\n100\nAcDbMLeaderStyle\n"
        "3\nStandard\n0\nENDSEC\n0\nEOF\n"
    )
    var drawing = parse_dxf(source)
    assert_equal(len(drawing.entities), 3)
    var text = write_dxf(drawing)
    assert_true("0\nMULTILEADER\n" in text)
    assert_true("0\nMLEADERSTYLE\n" in text)
    assert_false("340\n57\n" in text)
    drawing.entities[0].points[1] = v3(8, 9, 0)
    var split = write_dxf(drawing)
    assert_false("0\nMULTILEADER\n" in split)
    assert_almost_equal(parse_dxf(split).entities[0].points[1].x, 8.0)
    var missing = parse_dxf(source.replace("340\n57\n", "340\n99\n"))
    assert_false("0\nMULTILEADER\n" in write_dxf(missing))


def _inventory(text: String) raises:
    """Check model records, ignoring child records and the paper space."""
    var tags = dxf_tags(text)
    var model = False
    var counts = Dict[String, Int]()
    var blocks = Dict[String, String]()
    var cell_blocks = List[String]()
    var table_styles = List[String]()
    var targets = Dict[String, String]()
    var style_refs = List[Tuple[String, String]]()
    var total = 0
    var i = 0
    while i < len(tags):
        if tags[i].code != 0:
            i += 1
            continue
        var name = tags[i].value
        i += 1
        var paper = False
        var handle = String("")
        var symbol = String("")
        var geometry = String("")
        while i < len(tags) and tags[i].code != 0:
            if name == "SECTION" and tags[i].code == 2:
                model = tags[i].value == "ENTITIES"
            elif tags[i].code == 67:
                paper = tags[i].value.strip() == "1"
            elif tags[i].code == 5:
                handle = tags[i].value
            elif tags[i].code == 2 and symbol == "":
                symbol = tags[i].value
            elif model and name == "ACAD_TABLE":
                if tags[i].code == 343:
                    geometry = tags[i].value
                elif tags[i].code == 342:
                    table_styles.append(tags[i].value)
                elif tags[i].code == 340:
                    cell_blocks.append(tags[i].value)
            elif model and name == "MLINE" and tags[i].code == 340:
                style_refs.append((tags[i].value, String("MLINESTYLE")))
            elif model and name == "LEADER" and tags[i].code == 340:
                style_refs.append((tags[i].value, String("MTEXT")))
            elif model and name == "MULTILEADER" and tags[i].code == 343:
                style_refs.append((tags[i].value, String("STYLE")))
            i += 1
        if handle != "":
            targets[handle] = name
        if name == "BLOCK_RECORD":
            blocks[handle] = symbol
        if name == "ENDSEC":
            model = False
        if (
            not model
            or paper
            or name == "SECTION"
            or name == "ATTRIB"
            or name == "VERTEX"
            or name == "SEQEND"
        ):
            continue
        var count = counts.get(name, 0)
        counts[name] = count + 1
        total += 1
        if name == "ACAD_TABLE":
            assert_true(geometry != "")
            assert_equal(blocks[geometry], symbol)
    assert_equal(total, 163)
    assert_equal(counts["LWPOLYLINE"], 21)
    assert_equal(counts["POLYLINE"], 2)
    assert_equal(counts["MLINE"], 3)
    assert_equal(counts["LEADER"], 1)
    assert_equal(counts["MULTILEADER"], 15)
    assert_equal(counts["TOLERANCE"], 3)
    assert_equal(counts["ACAD_TABLE"], 2)
    assert_equal(counts["3DSOLID"], 2)
    assert_equal(counts["REGION"], 1)
    assert_equal(len(cell_blocks), 2)
    assert_equal(blocks[cell_blocks[0]], "my_block")
    assert_equal(blocks[cell_blocks[1]], "*U25")
    assert_equal(len(table_styles), 2)
    for h in table_styles:
        assert_equal(targets[h], "TABLESTYLE")
    assert_equal(len(style_refs), 19)
    for item in style_refs:
        assert_equal(targets[item[0]], item[1])


def test_native_sample_records() raises:
    var partner = sample_path("sample_AC1032_ascii.dxf")
    if partner == "":
        return
    var original = read_dxf(partner)
    var text = write_dxf(original)
    _inventory(text)
    _inventory(write_dxf(parse_dxf(text)))
    var legacy = sample_path("sample_AC1021_ascii.dxf")
    if legacy != "":
        var older = write_dxf(read_dxf(legacy))
        assert_true("9\n$ACADVER\n1\nAC1024\n" in older)
        _inventory(older)
        _inventory(write_dxf(parse_dxf(older)))
    for version in [1021, 1024, 1027, 1032]:
        var path = sample_path(String("sample_AC", version, ".dwg"))
        if path == "":
            continue
        var exported = export_dwg_extended_dxf(Path(path).read_bytes())
        _inventory(exported)
        var drawing = parse_dxf(exported)
        var leaders = 0
        for i in range(len(drawing.entities)):
            ref entity = drawing.entities[i]
            if entity.composite and entity.composite.value().name == "LEADER":
                leaders += 1
                assert_equal(len(entity.points), 4)
                assert_almost_equal(entity.points[2].x, 737.8987500252849)
                assert_almost_equal(entity.points[3].x, 740.3987500252849)
                assert_equal(entity.dim_style, "ISO-25")
        assert_equal(leaders, 1)


def test_composite_coverage() raises:
    var d = Drawing()
    var base = line_entity(LayerId(0), v3(0, 0, 0), v3(1, 0, 0))
    retain_single(base, "LEADER", [DxfTag(100, "AcDbLeader", 1)])
    var rec = base.composite.value().copy()
    var ents: List[Entity] = [base.copy()]
    assert_true(rec.matches(ents, 0))
    assert_false(rec.matches(ents, -1))
    assert_false(rec.matches(ents, 1))
    var empty_rec = CompositeRecord("LEADER", List[DxfTag](), rec.parts.copy())
    empty_rec.parts.clear()
    assert_false(empty_rec.matches(ents, 0))

    # Exercise every single mismatch field in _Part.matches (line 64).
    var b1 = base.copy()
    b1.kind = TEXT_ENTITY
    assert_false(rec.matches([b1^], 0))
    var b2 = base.copy()
    b2.closed = True
    assert_false(rec.matches([b2^], 0))
    var b3 = base.copy()
    b3.filled = True
    assert_false(rec.matches([b3^], 0))
    var b4 = base.copy()
    b4.face = 1
    assert_false(rec.matches([b4^], 0))
    var b5 = base.copy()
    b5.block = base.block
    b5.block = d.block("B")
    assert_false(rec.matches([b5^], 0))
    var b6 = base.copy()
    b6.scale = v3(2, 1, 1)
    assert_false(rec.matches([b6^], 0))
    var b7 = base.copy()
    b7.extrusion = v3(1, 0, 0)
    assert_false(rec.matches([b7^], 0))
    var b8 = base.copy()
    b8.start = Angle64(10, DEGREE64)
    assert_false(rec.matches([b8^], 0))
    var b9 = base.copy()
    b9.radius = 2.0
    assert_false(rec.matches([b9^], 0))
    var b10 = base.copy()
    b10.text = "x"
    assert_false(rec.matches([b10^], 0))
    var b11 = base.copy()
    b11.dim_style = "D"
    assert_false(rec.matches([b11^], 0))
    var b12 = base.copy()
    b12.anchor.value = 1
    assert_false(rec.matches([b12^], 0))
    var b13 = base.copy()
    b13.style.value = 1
    assert_false(rec.matches([b13^], 0))
    var b14 = base.copy()
    b14.line_cuts.append([0.5])
    assert_false(rec.matches([b14^], 0))
    var b15 = base.copy()
    b15.points.append(v3(2, 0, 0))
    assert_false(rec.matches([b15^], 0))
    var b16 = base.copy()
    b16.oblique = Angle64(5, DEGREE64)
    assert_false(rec.matches([b16^], 0))
    var b17 = base.copy()
    b17.wrap = 1.0
    assert_false(rec.matches([b17^], 0))
    var b18 = base.copy()
    b18.backward = True
    assert_false(rec.matches([b18^], 0))
    var b19 = base.copy()
    b19.upside_down = True
    assert_false(rec.matches([b19^], 0))
    var b20 = base.copy()
    b20.hidden = 1
    assert_false(rec.matches([b20^], 0))
    var b21 = base.copy()
    b21.paragraph = "p"
    assert_false(rec.matches([b21^], 0))
    var b22 = base.copy()
    b22.font = "f"
    assert_false(rec.matches([b22^], 0))
    var b23 = base.copy()
    b23.shape = True
    assert_false(rec.matches([b23^], 0))
    var b24 = base.copy()
    b24.rows = 2
    assert_false(rec.matches([b24^], 0))
    var b25 = base.copy()
    b25.columns = 2
    assert_false(rec.matches([b25^], 0))
    var b26 = base.copy()
    b26.attributes.append(
        Attribute("T", "V", v3(0, 0, 0), 1.0, Angle64(0, DEGREE64))
    )
    assert_false(rec.matches([b26^], 0))
    var b27 = base.copy()
    b27.attachment = Attachment("IMAGE", v3(0, 0, 0), [0.0, 1.0], [0.0, 1.0])
    assert_false(rec.matches([b27^], 0))
    var b28 = base.copy()
    b28.mesh = MeshTopology([v3(0, 0, 0)])
    assert_false(rec.matches([b28^], 0))
    var b29 = base.copy()
    b29.start_widths.append(1.0)
    assert_false(rec.matches([b29^], 0))
    var b30 = base.copy()
    b30.end_widths.append(1.0)
    assert_false(rec.matches([b30^], 0))
    var b31 = base.copy()
    b31.points[0] = v3(9, 0, 0)
    assert_false(rec.matches([b31^], 0))
    var b32 = base.copy()
    b32.bulges.append(0.5)
    assert_false(rec.matches([b32^], 0))
    var b33 = base.copy()
    b33.modeler = ModelerStream("3DSOLID", "", List[UInt8](), 1)
    assert_false(rec.matches([b33^], 0))

    # Exercise CompositeRecord.matches 2-part mismatches (line 210).
    var p2: List[Entity] = [
        line_entity(LayerId(0), v3(0, 0, 0), v3(1, 0, 0)),
        line_entity(LayerId(0), v3(1, 0, 0), v3(2, 0, 0)),
    ]
    retain_record(p2, 0, "MLINE", [DxfTag(100, "AcDbMline", 1)])
    var rec2 = p2[0].composite.value().copy()
    assert_true(rec2.matches(p2, 0))
    var q1 = p2.copy()
    q1[0].part = 9
    assert_false(rec2.matches(q1, 0))
    var q2 = p2.copy()
    q2[1].composite = rec2.copy()
    assert_false(rec2.matches(q2, 0))
    var q3 = p2.copy()
    q3[1].layer = LayerId(1)
    assert_false(rec2.matches(q3, 0))
    var q4 = p2.copy()
    q4[1].color = 1
    assert_false(rec2.matches(q4, 0))
    var q5 = p2.copy()
    q5[1].rgb = 123
    assert_false(rec2.matches(q5, 0))
    var q6 = p2.copy()
    q6[1].color_name = "Red"
    assert_false(rec2.matches(q6, 0))
    var q7 = p2.copy()
    q7[1].line_type = LineTypeId(2)
    assert_false(rec2.matches(q7, 0))
    var q8 = p2.copy()
    q8[1].line_scale = 2.0
    assert_false(rec2.matches(q8, 0))
    var q9 = p2.copy()
    q9[1].line_weight = 50
    assert_false(rec2.matches(q9, 0))
    var q10 = p2.copy()
    q10[1].transparency = 5
    assert_false(rec2.matches(q10, 0))
    var q11 = p2.copy()
    q11[1].thickness = 3.0
    assert_false(rec2.matches(q11, 0))

    # Exercise retain_record refusals, multiline_cuts/segments, subclass_fields, composite_catalog, mapped_fields.
    var m_ents: List[Entity] = [
        line_entity(LayerId(0), v3(0, 0, 0), v3(10, 0, 0))
    ]
    retain_record(m_ents, -1, "X", [DxfTag(100, "X", 1)])
    retain_record(m_ents, 5, "X", [DxfTag(100, "X", 1)])
    retain_record(m_ents, 0, "X", List[DxfTag]())
    var ml_tags: List[DxfTag] = [
        DxfTag(11, "0", 1),
        DxfTag(74, "1", 2),
        DxfTag(74, "3", 3),
        DxfTag(41, "0", 4),
        DxfTag(41, "2", 5),
        DxfTag(41, "5", 6),
        DxfTag(74, "99", 7),
        DxfTag(11, "0", 8),
        DxfTag(74, "2", 9),
        DxfTag(41, "0", 10),
        DxfTag(41, "1", 11),
    ]
    multiline_cuts(m_ents, 0, ml_tags, 0, len(ml_tags))
    var segs = multiline_segments(m_ents[0])
    assert_true(len(segs) > 0)
    var m_zero: List[Entity] = [
        line_entity(LayerId(0), v3(0, 0, 0), v3(0, 0, 0))
    ]
    multiline_cuts(
        m_zero,
        0,
        [
            DxfTag(11, "0", 1),
            DxfTag(74, "2", 2),
            DxfTag(41, "0", 3),
            DxfTag(41, "1", 4),
        ],
        0,
        4,
    )
    var m_brk: List[Entity] = [
        line_entity(LayerId(0), v3(0, 0, 0), v3(10, 0, 0))
    ]
    multiline_cuts(m_brk, 0, List[DxfTag](), 0, 0)
    multiline_cuts(m_brk, 0, [DxfTag(74, "2", 1)], 0, 1)
    multiline_cuts(
        m_brk,
        0,
        [
            DxfTag(11, "0", 1),
            DxfTag(11, "0", 2),
            DxfTag(74, "2", 3),
            DxfTag(41, "0", 4),
            DxfTag(41, "1", 5),
        ],
        0,
        5,
    )
    multiline_cuts(
        m_brk,
        0,
        [
            DxfTag(11, "0", 1),
            DxfTag(11, "0", 2),
            DxfTag(11, "0", 3),
            DxfTag(74, "2", 4),
            DxfTag(41, "0", 5),
            DxfTag(41, "1", 6),
        ],
        0,
        6,
    )
    multiline_cuts(
        m_brk,
        0,
        [
            DxfTag(11, "0", 1),
            DxfTag(74, "2", 2),
            DxfTag(99, "x", 3),
            DxfTag(41, "1", 4),
        ],
        0,
        4,
    )
    multiline_cuts(
        m_brk,
        0,
        [
            DxfTag(11, "0", 1),
            DxfTag(74, "2", 2),
            DxfTag(41, "0", 3),
            DxfTag(41, "0", 4),
        ],
        0,
        4,
    )
    multiline_cuts(
        m_brk,
        0,
        [
            DxfTag(11, "0", 1),
            DxfTag(74, "2", 2),
            DxfTag(41, "0", 3),
            DxfTag(41, "5", 4),
        ],
        0,
        4,
    )
    multiline_cuts(
        m_brk,
        0,
        [DxfTag(11, "0", 1), DxfTag(74, "5", 2), DxfTag(41, "0", 3)],
        0,
        3,
    )
    multiline_cuts(
        m_brk,
        0,
        [
            DxfTag(11, "0", 1),
            DxfTag(74, "3", 2),
            DxfTag(41, "0", 3),
            DxfTag(41, "5", 4),
            DxfTag(99, "x", 5),
        ],
        0,
        5,
    )
    m_brk[0].line_cuts[0] = [0.5, 0.2]
    assert_equal(len(multiline_segments(m_brk[0])), 0)
    m_brk[0].line_cuts[0] = List[Float64]()
    assert_equal(len(multiline_segments(m_brk[0])), 1)
    var m_empty = line_entity(LayerId(0), v3(0, 0, 0), v3(10, 0, 0))
    m_empty.points.clear()
    assert_equal(len(multiline_segments(m_empty)), 0)
    var m_closed = line_entity(LayerId(0), v3(0, 0, 0), v3(10, 0, 0))
    m_closed.closed = True
    var m_cl: List[Entity] = [m_closed.copy()]
    multiline_cuts(
        m_cl,
        0,
        [
            DxfTag(11, "0", 1),
            DxfTag(11, "0", 2),
            DxfTag(74, "2", 3),
            DxfTag(41, "0", 4),
            DxfTag(41, "1", 5),
        ],
        0,
        5,
    )
    assert_equal(len(multiline_segments(m_closed)), 2)

    assert_equal(len(subclass_fields(List[DxfTag](), 0, 0, "A")), 0)
    var sc_tags: List[DxfTag] = [
        DxfTag(100, "AcDbMlineStyle", 1),
        DxfTag(5, "FF", 2),
        DxfTag(999, "cmt", 3),
        DxfTag(2, "Std", 4),
        DxfTag(1000, "xdata", 5),
    ]
    assert_equal(
        len(subclass_fields(sc_tags, 0, len(sc_tags), "AcDbMlineStyle")), 2
    )
    assert_equal(
        len(
            subclass_fields(
                [DxfTag(100, "A", 1), DxfTag(330, "1", 2)], 0, 2, "A"
            )
        ),
        0,
    )
    assert_equal(
        len(
            subclass_fields(
                [DxfTag(100, "A", 1), DxfTag(102, "{", 2)], 0, 2, "A"
            )
        ),
        0,
    )

    var cat = composite_catalog(
        dxf_tags(
            "999\nleading\n0\nSECTION\n2\nTABLES\n0\nLTYPE\n0\nLTYPE\n5\n20\n0\nENDSEC\n"
            "0\nSECTION\n2\nOBJECTS\n"
            "0\nDICTIONARY\n0\nDICTIONARY\n3\nMyKey\n350\n10\n360\n11\n3\nK2\n360\n12\n"
            "0\nMLINESTYLE\n0\nMLINESTYLE\n5\n10\n2\nMyML\n100\nAcDbMlineStyle\n2\nMyML\n"
            "0\nMLINESTYLE\n5\n14\n2\nNoSub\n"
            "0\nMLINESTYLE\n5\n13\n100\nAcDbMlineStyle\n2\n\n"
            "0\nMLEADERSTYLE\n5\n11\n3\nMyMLD\n100\nAcDbMLeaderStyle\n3\nMyMLD\n"
            "0\nTABLESTYLE\n5\n12\n2\nNo\n3\nMyTS\n100\nAcDbTableStyle\n3\nMyTS\n"
            "0\nENDSEC\n0\nSECTION\n2\nENTITIES\n0\nLEADER\n0\nENDSEC\n"
            "0\nSECTION\n2\nBLOCKS\n0\nLEADER\n340\n99\n0\nENDSEC\n0\nSECTION\n"
        )
    )
    assert_equal(len(cat.styles), 4)
    var hmap = Dict[String, String]()
    hmap["10"] = "AA"
    assert_true(Bool(mapped_fields(List[DxfTag](), hmap)))
    assert_true(
        Bool(mapped_fields([DxfTag(330, "10", 1), DxfTag(370, "5", 2)], hmap))
    )
    assert_false(Bool(mapped_fields([DxfTag(330, "99", 1)], hmap)))
    assert_true(Bool(mapped_fields([DxfTag(330, "0", 1)], hmap)))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
