# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Indexed surfaces, polyfaces, shared vertex edits and DWG/DXF comparisons."""

from extensions.drafting.acds import ModelerStream
from extensions.drafting.drawing import (
    Attachment,
    Drawing,
    parse_dxf,
    read_dxf,
    write_dxf,
)
from extensions.drafting.dwg_objects import read_dwg
from extensions.drafting.edit import move_placement, placed_entity
from extensions.drafting.ids import LINE_ENTITY, LayerId, LineTypeId
from extensions.drafting.mesh import mesh_vertices, set_mesh_vertex
from extensions.drafting.tags import DxfTag
from extensions.sdf.vector import distance, v3
from std.testing import (
    TestSuite,
    assert_almost_equal,
    assert_equal,
    assert_false,
    assert_raises,
    assert_true,
)
from tests._drafting_fixtures import sample_path


def _surface() raises -> Drawing:
    # The first 92 is the size of proxy graphics. The mesh has a pentagon
    # and a triangle. Vertex 5 coincides with 0 but is not shared with it.
    return parse_dxf(
        "0\nSECTION\n2\nENTITIES\n0\nPOINT\n10\n1\n20\n1\n"
        "0\nMESH\n100\nAcDbEntity\n8\nWalls\n62\n3\n92\n2\n310\n1234\n"
        "100\nAcDbSubDMesh\n71\n2\n72\n1\n91\n3\n92\n7\n"
        "10\n0\n20\n0\n10\n3\n20\n0\n10\n4\n20\n1\n"
        "10\n3\n20\n2\n10\n0\n20\n2\n10\n0\n20\n0\n10\n8\n20\n9\n"
        "93\n10\n90\n5\n90\n0\n90\n1\n90\n2\n90\n3\n90\n4\n"
        "90\n3\n90\n2\n90\n1\n90\n5\n"
        "94\n2\n90\n2\n90\n1\n90\n4\n90\n0\n95\n2\n140\n0.25\n140\n-1\n"
        "90\n0\n0\nENDSEC\n0\nEOF\n"
    )


def test_shared_vertex_edit() raises:
    var drawing = _surface()
    assert_equal(drawing.skipped, 0)
    assert_equal(len(drawing.entities), 3)
    assert_equal(drawing.entities[1].mesh_face, 1)
    assert_equal(drawing.entities[2].mesh_face, 2)
    set_mesh_vertex(drawing.entities, 1, 1, v3(3, 0, 6))
    set_mesh_vertex(drawing.entities, 1, 0, v3(0, 0, 2))
    assert_almost_equal(drawing.entities[1].points[1].z, 6.0)
    assert_almost_equal(drawing.entities[2].points[1].z, 6.0)
    assert_almost_equal(drawing.entities[2].points[2].z, 0.0)
    var move = move_placement(v3(2, 1, 0))
    for i in range(1, 3):
        var part = placed_entity(drawing.entities[i], move)
        drawing.entities[i] = part^
    var text = write_dxf(drawing)
    assert_equal(len(text.split("0\nMESH\n")), 2)
    assert_false("0\n3DFACE\n" in text)
    var again = parse_dxf(text)
    ref mesh = again.entities[1].mesh.value()
    assert_true(mesh.blend)
    assert_equal(mesh.levels, 3)
    assert_equal(len(mesh.vertices), 7)
    assert_almost_equal(mesh.vertices[0].z, 2.0)
    assert_almost_equal(mesh.vertices[1].x, 5.0)
    assert_almost_equal(mesh.vertices[1].z, 6.0)
    assert_almost_equal(mesh.vertices[5].z, 0.0)
    assert_almost_equal(mesh.vertices[6].x, 10.0)
    assert_equal(len(mesh.faces[0]), 5)
    assert_equal(mesh.faces[1][2], 5)
    assert_equal(mesh.edges[0][0], 2)
    assert_equal(mesh.edges[0][1], 1)
    assert_almost_equal(mesh.creases[0], 0.25)
    assert_almost_equal(mesh.creases[1], -1.0)
    assert_equal(again.entities[2].color, 3)
    assert_equal(write_dxf(again), text)


def test_detached_faces() raises:
    var drawing = _surface()
    with assert_raises(contains="no such vertex"):
        set_mesh_vertex(drawing.entities, 1, 7, v3(0, 0, 0))
    with assert_raises(contains="indexed mesh"):
        set_mesh_vertex(drawing.entities, 0, 1, v3(0, 0, 0))
    # The two corners that name vertex 2 no longer agree. Never lose
    # the fifth corner by writing the pentagon as a four-point 3DFACE.
    drawing.entities[2].points[0] = v3(4, 1, 9)
    assert_false(Bool(mesh_vertices(drawing.entities, 1)))
    var again = parse_dxf(write_dxf(drawing))
    assert_equal(len(again.entities[1].points), 5)
    assert_almost_equal(again.entities[1].points[4].y, 2.0)
    assert_almost_equal(again.entities[1].points[2].z, 0.0)
    assert_almost_equal(again.entities[2].points[0].z, 9.0)
    var separate = _surface()
    separate.entities[2].color = 5
    var styled = parse_dxf(write_dxf(separate))
    assert_equal(styled.entities[1].color, 3)
    assert_equal(styled.entities[2].color, 5)
    _ = separate.entities.pop()
    assert_false(Bool(mesh_vertices(separate.entities, 1)))


def test_polyface_indices() raises:
    # Deliberately wrong header counts and a face before the vertices.
    var drawing = parse_dxf(
        "0\nSECTION\n2\nBLOCKS\n0\nBLOCK\n2\nPart\n"
        "0\nPOLYLINE\n70\n64\n71\n9\n72\n5\n62\n4\n"
        "0\nVERTEX\n70\n128\n71\n1\n72\n-2\n73\n3\n"
        "0\nVERTEX\n70\n192\n10\n0\n20\n0\n"
        "0\nVERTEX\n70\n192\n10\n4\n20\n0\n"
        "0\nVERTEX\n70\n192\n10\n0\n20\n4\n"
        "0\nSEQEND\n0\nENDBLK\n0\nENDSEC\n0\nEOF\n"
    )
    assert_true(drawing.blocks[0].entities[0].mesh.value().polyface)
    assert_equal(drawing.blocks[0].entities[0].hidden, 2)
    drawing.blocks[0].entities[0].hidden = 5
    var text = write_dxf(drawing)
    assert_true("70\n64\n71\n3\n72\n1\n" in text)
    assert_true("71\n-1\n72\n2\n73\n-3\n" in text)
    var again = parse_dxf(text)
    assert_equal(again.blocks[0].entities[0].hidden, 5)
    assert_equal(again.blocks[0].entities[0].color, 4)
    assert_equal(write_dxf(again), text)


def test_mesh_list_boundaries() raises:
    var body = (
        "0\nSECTION\n2\nENTITIES\n0\nMESH\n92\n3\n"
        "10\n0\n20\n0\n10\n1\n20\n0\n10\n0\n20\n1\n"
        "93\n4\n90\n3\n90\n0\n90\n1\n90\n2\n"
    )
    var end = "0\nENDSEC\n0\nEOF\n"
    var invalid = parse_dxf(body + "94\n1\n90\n0\n90\n3\n95\n1\n140\n1\n" + end)
    assert_equal(len(invalid.entities[0].mesh.value().edges), 0)
    var short = parse_dxf(body + "94\n1\n90\n0\n90\n1\n95\n1\n90\n0\n" + end)
    assert_equal(len(short.entities[0].mesh.value().edges), 1)
    assert_equal(len(short.entities[0].mesh.value().creases), 0)
    var wrong = parse_dxf(
        body.replace("93\n4\n", "93\n5\n") + "94\n1\n90\n0\n90\n1\n" + end
    )
    assert_equal(wrong.skipped, 1)


def _compare_meshes(reference: Drawing, other: Drawing) raises:
    var found = List[Int]()
    for i in range(len(other.entities)):
        if other.entities[i].mesh:
            found.append(i)
    assert_equal(len(found), 3)
    # Independent counts from the paired drawing, not just reader parity.
    var vertices: List[Int] = [62, 64, 5]
    var faces: List[Int] = [72, 64, 2]
    var edges: List[Int] = [132, 128, 0]
    var which = 0
    for i in range(len(reference.entities)):
        if not reference.entities[i].mesh:
            continue
        ref a = reference.entities[i].mesh.value()
        assert_true(which < len(found))
        var start = found[which]
        ref b = other.entities[start].mesh.value()
        assert_equal(len(b.vertices), vertices[which])
        assert_equal(len(b.faces), faces[which])
        assert_equal(len(b.edges), edges[which])
        assert_equal(len(b.creases), edges[which])
        assert_equal(b.polyface, which == 2)
        assert_equal(a.version, b.version)
        assert_equal(a.polyface, b.polyface)
        assert_equal(a.levels, b.levels)
        assert_equal(a.blend, b.blend)
        assert_equal(len(a.vertices), len(b.vertices))
        for j in range(len(a.vertices)):
            assert_true(distance(a.vertices[j], b.vertices[j]) < 1.0e-10)
        assert_equal(len(a.faces), len(b.faces))
        for j in range(len(a.faces)):
            assert_true(a.faces[j] == b.faces[j])
            assert_equal(
                reference.entities[i + j].hidden,
                other.entities[start + j].hidden,
            )
        assert_equal(len(a.edges), len(b.edges))
        for j in range(len(a.edges)):
            assert_equal(a.edges[j][0], b.edges[j][0])
            assert_equal(a.edges[j][1], b.edges[j][1])
        assert_true(a.creases == b.creases)
        which += 1
    assert_equal(which, 3)


def test_mesh_coverage() raises:
    var d = _surface()
    # Hit read_edges refusal paths directly on a MeshTopology.
    var m = d.entities[1].mesh.value().copy()
    var tags_empty = List[DxfTag]()
    m.read_edges(tags_empty, 0, 0)
    m.read_edges([DxfTag(99, "1", 1)], 0, 1)
    m.read_edges([DxfTag(94, "1", 1)], 0, 1)
    m.read_edges([DxfTag(94, "-1", 1)], 0, 1)
    m.read_edges(
        [
            DxfTag(94, "1", 1),
            DxfTag(90, "0", 1),
            DxfTag(90, "1", 1),
            DxfTag(99, "0", 1),
        ],
        0,
        4,
    )
    m.read_edges(
        [
            DxfTag(94, "1", 1),
            DxfTag(90, "0", 1),
            DxfTag(90, "1", 1),
            DxfTag(95, "1", 1),
        ],
        0,
        4,
    )
    m.read_edges(
        [DxfTag(94, "1", 1), DxfTag(99, "0", 1), DxfTag(90, "1", 1)], 0, 3
    )
    m.read_edges(
        [DxfTag(94, "1", 1), DxfTag(90, "0", 1), DxfTag(99, "1", 1)], 0, 3
    )
    m.read_edges(
        [DxfTag(94, "1", 1), DxfTag(90, "-1", 1), DxfTag(90, "1", 1)], 0, 3
    )
    m.read_edges(
        [DxfTag(94, "1", 1), DxfTag(90, "0", 1), DxfTag(90, "99", 1)], 0, 3
    )
    m.read_edges(
        [DxfTag(94, "1", 1), DxfTag(90, "0", 1), DxfTag(90, "1", 1)], 0, 3
    )
    m.read_edges(
        [
            DxfTag(94, "1", 1),
            DxfTag(90, "0", 1),
            DxfTag(90, "1", 1),
            DxfTag(95, "2", 1),
            DxfTag(140, "1.0", 1),
            DxfTag(140, "1.0", 1),
        ],
        0,
        6,
    )
    m.read_edges(
        [
            DxfTag(94, "1", 1),
            DxfTag(90, "0", 1),
            DxfTag(90, "1", 1),
            DxfTag(95, "1", 1),
            DxfTag(99, "1.0", 1),
        ],
        0,
        5,
    )

    # Hit mesh_vertices edge cases (bad first, no mesh, bad creases, bad edges, bad face fields).
    assert_false(Bool(mesh_vertices(d.entities, -1)))
    assert_false(Bool(mesh_vertices(d.entities, 99)))
    assert_false(Bool(mesh_vertices(d.entities, 0)))

    var d_no_faces = _surface()
    d_no_faces.entities[1].mesh.value().faces.clear()
    assert_false(Bool(mesh_vertices(d_no_faces.entities, 1)))

    var d_short = _surface()
    _ = d_short.entities.pop()
    assert_false(Bool(mesh_vertices(d_short.entities, 1)))

    var d_crease = _surface()
    d_crease.entities[1].mesh.value().creases.append(1.0)
    d_crease.entities[1].mesh.value().creases.append(2.0)
    assert_false(Bool(mesh_vertices(d_crease.entities, 1)))

    var d_edge_bad = _surface()
    d_edge_bad.entities[1].mesh.value().creases.clear()
    d_edge_bad.entities[1].mesh.value().edges.append((-1, 0))
    assert_false(Bool(mesh_vertices(d_edge_bad.entities, 1)))
    var d_edge_hi = _surface()
    d_edge_hi.entities[1].mesh.value().creases.clear()
    d_edge_hi.entities[1].mesh.value().edges.append((0, 999))
    assert_false(Bool(mesh_vertices(d_edge_hi.entities, 1)))
    var d_edge_ok = _surface()
    d_edge_ok.entities[1].mesh.value().edges.append((0, 1))
    d_edge_ok.entities[1].mesh.value().creases.clear()
    assert_true(Bool(mesh_vertices(d_edge_ok.entities, 1)))

    var d_face = _surface()
    d_face.entities[1].mesh.value().polyface = True
    assert_false(Bool(mesh_vertices(d_face.entities, 1)))
    var d_plen = _surface()
    _ = d_plen.entities[1].points.pop()
    assert_false(Bool(mesh_vertices(d_plen.entities, 1)))
    var d_pf_hid = _surface()
    d_pf_hid.entities[1].mesh.value().polyface = True
    d_pf_hid.entities[1].mesh.value().faces[0] = [0, 1, 2]
    d_pf_hid.entities[1].points.resize(3, v3(0, 0, 0))
    d_pf_hid.entities[1].bulges.resize(3, 0.0)
    d_pf_hid.entities[1].hidden = 1
    _ = mesh_vertices(d_pf_hid.entities, 1)
    var d_att = _surface()
    d_att.entities[1].attachment = Attachment(
        "IMAGE", v3(0, 0, 0), [0.0, 1.0], [0.0, 1.0]
    )
    assert_false(Bool(mesh_vertices(d_att.entities, 1)))
    var d_mod = _surface()
    d_mod.entities[1].modeler = ModelerStream("3DSOLID", "", List[UInt8](), 1)
    assert_false(Bool(mesh_vertices(d_mod.entities, 1)))
    var d_small_idx = _surface()
    d_small_idx.entities[1].mesh.value().faces[0] = [0, 1]
    assert_false(Bool(mesh_vertices(d_small_idx.entities, 1)))
    var d_blen = _surface()
    _ = d_blen.entities[1].bulges.pop()
    assert_false(Bool(mesh_vertices(d_blen.entities, 1)))
    var d_lay = _surface()
    d_lay.entities[2].layer = LayerId(0)
    assert_false(Bool(mesh_vertices(d_lay.entities, 1)))
    var d_rgb = _surface()
    d_rgb.entities[2].rgb = 123
    assert_false(Bool(mesh_vertices(d_rgb.entities, 1)))
    var d_cn = _surface()
    d_cn.entities[2].color_name = "Red"
    assert_false(Bool(mesh_vertices(d_cn.entities, 1)))
    var d_lt = _surface()
    d_lt.entities[2].line_type = LineTypeId(2)
    assert_false(Bool(mesh_vertices(d_lt.entities, 1)))
    var d_ls = _surface()
    d_ls.entities[2].line_scale = 2.0
    assert_false(Bool(mesh_vertices(d_ls.entities, 1)))
    var d_lw = _surface()
    d_lw.entities[2].line_weight = 50
    assert_false(Bool(mesh_vertices(d_lw.entities, 1)))
    var d_tr = _surface()
    d_tr.entities[2].transparency = 10
    assert_false(Bool(mesh_vertices(d_tr.entities, 1)))
    var d_pt_hi = _surface()
    d_pt_hi.entities[1].mesh.value().faces[0][0] = 999
    assert_false(Bool(mesh_vertices(d_pt_hi.entities, 1)))
    var d_misy = _surface()
    d_misy.entities[2].points[0] = v3(
        d_misy.entities[2].points[0].x,
        99,
        d_misy.entities[2].points[0].z,
    )
    assert_false(Bool(mesh_vertices(d_misy.entities, 1)))
    var d_misz = _surface()
    d_misz.entities[2].points[0] = v3(
        d_misz.entities[2].points[0].x,
        d_misz.entities[2].points[0].y,
        99,
    )
    assert_false(Bool(mesh_vertices(d_misz.entities, 1)))

    var d_idx = _surface()
    d_idx.entities[1].mesh_face = 9
    assert_false(Bool(mesh_vertices(d_idx.entities, 1)))

    var d_dup = _surface()
    d_dup.entities[2].mesh = d_dup.entities[1].mesh.value().copy()
    assert_false(Bool(mesh_vertices(d_dup.entities, 1)))

    var d_kind = _surface()
    d_kind.entities[1].kind = LINE_ENTITY
    assert_false(Bool(mesh_vertices(d_kind.entities, 1)))
    var d_closed = _surface()
    d_closed.entities[1].closed = False
    assert_false(Bool(mesh_vertices(d_closed.entities, 1)))
    var d_filled = _surface()
    d_filled.entities[1].filled = False
    assert_false(Bool(mesh_vertices(d_filled.entities, 1)))
    var d_fnum = _surface()
    d_fnum.entities[1].face = 0
    assert_false(Bool(mesh_vertices(d_fnum.entities, 1)))
    var d_col = _surface()
    d_col.entities[2].color = 1
    assert_false(Bool(mesh_vertices(d_col.entities, 1)))
    var d_th = _surface()
    d_th.entities[1].thickness = 1.0
    assert_false(Bool(mesh_vertices(d_th.entities, 1)))
    var d_hid = _surface()
    d_hid.entities[1].hidden = 1
    assert_false(Bool(mesh_vertices(d_hid.entities, 1)))
    var d_hid3 = _surface()
    d_hid3.entities[1].mesh.value().faces[0] = [0, 1, 2]
    d_hid3.entities[1].points.resize(3, v3(0, 0, 0))
    d_hid3.entities[1].bulges.resize(3, 0.0)
    d_hid3.entities[1].hidden = 1
    assert_false(Bool(mesh_vertices(d_hid3.entities, 1)))
    var d_ex = _surface()
    d_ex.entities[1].extrusion = v3(1, 0, 0)
    assert_false(Bool(mesh_vertices(d_ex.entities, 1)))
    var d_ey = _surface()
    d_ey.entities[1].extrusion = v3(0, 1, 0)
    assert_false(Bool(mesh_vertices(d_ey.entities, 1)))
    var d_ez = _surface()
    d_ez.entities[1].extrusion = v3(0, 0, -1)
    assert_false(Bool(mesh_vertices(d_ez.entities, 1)))
    var d_sw = _surface()
    d_sw.entities[1].start_widths.append(1.0)
    assert_false(Bool(mesh_vertices(d_sw.entities, 1)))
    var d_ew = _surface()
    d_ew.entities[1].end_widths.append(1.0)
    assert_false(Bool(mesh_vertices(d_ew.entities, 1)))
    var d_bulge = _surface()
    d_bulge.entities[1].bulges[0] = 0.5
    assert_false(Bool(mesh_vertices(d_bulge.entities, 1)))
    var d_badpt = _surface()
    d_badpt.entities[1].mesh.value().faces[0][0] = -1
    assert_false(Bool(mesh_vertices(d_badpt.entities, 1)))
    var d_mis = _surface()
    d_mis.entities[2].points[0] = v3(99, 99, 99)
    assert_false(Bool(mesh_vertices(d_mis.entities, 1)))

    # set_mesh_vertex refusals
    var d_set = _surface()
    with assert_raises(contains="no such vertex"):
        set_mesh_vertex(d_set.entities, 1, -1, v3(0, 0, 0))
    with assert_raises(contains="no such vertex"):
        set_mesh_vertex(d_set.entities, 1, 99, v3(0, 0, 0))
    with assert_raises(contains="finite"):
        set_mesh_vertex(d_set.entities, 1, 0, v3(Float64(1) / Float64(0), 0, 0))
    with assert_raises(contains="finite"):
        set_mesh_vertex(d_set.entities, 1, 0, v3(0, Float64(1) / Float64(0), 0))
    with assert_raises(contains="finite"):
        set_mesh_vertex(d_set.entities, 1, 0, v3(0, 0, Float64(1) / Float64(0)))


def test_paired_meshes() raises:
    var path = sample_path("sample_AC1032_ascii.dxf")
    if path == "":
        return
    var source = read_dxf(path)
    _compare_meshes(source, parse_dxf(write_dxf(source)))
    var older = sample_path("sample_AC1021_ascii.dxf")
    if older != "":
        var proxy = read_dxf(older)
        _compare_meshes(source, proxy)
        _compare_meshes(source, parse_dxf(write_dxf(proxy)))
    for version in [1021, 1024, 1027, 1032]:
        var sample = sample_path(String("sample_AC", version, ".dwg"))
        if sample != "":
            var drawing = read_dwg(sample)
            _compare_meshes(source, drawing)
            _compare_meshes(source, parse_dxf(write_dxf(drawing)))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
