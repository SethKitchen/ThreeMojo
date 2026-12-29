# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""End-to-end verification against external DWG corpus drawings."""

from extensions.drafting.dwg_export import (
    export_dwg_extended_dxf,
    inspect_dwg_file,
)
from std.pathlib import Path
from std.testing import TestSuite, assert_true
from tests._drafting_fixtures import fixture_path, sample_path


def test_complex_corpus_drawings() raises:
    var paths: List[String] = [
        fixture_path("groups/sample_2018.dwg"),
        sample_path("blocks_and_tables_-_imperial.dwg"),
        sample_path("architectural_-_annotation_scaling_and_multileaders.dwg"),
        sample_path("Dynblocks.dwg"),
        sample_path("constraints-2010/Constraints.dwg"),
        sample_path("constraints-2013/Constraints.dwg"),
        sample_path("constraints-2018/Constraints.dwg"),
        fixture_path("hatch/curves.dwg"),
        fixture_path("header/BLOCKFLIPPARAMETER.dwg"),
        fixture_path("header/BLOCKVISIBILITYPARAMETER.dwg"),
    ]
    for i in range(len(paths)):
        if paths[i] == "":
            print("The full external DWG corpus is not available")
            return
    for i in range(8):
        var s = inspect_dwg_file(paths[i])
        print(
            s.version_code,
            "objs=",
            s.object_count,
            "layers=",
            s.layer_count,
            "ents=",
            s.entity_count,
            "layouts=",
            s.layout_count,
            "vs=",
            s.visualstyle_count,
            "dvs=",
            s.detailviewstyle_count,
            "svs=",
            s.sectionviewstyle_count,
            "grp=",
            s.group_count,
            "mat=",
            s.material_decoded,
            "/",
            s.material_count,
            "ml=",
            s.mline_style_count,
            "mls=",
            s.mleader_style_count,
            "ts=",
            s.table_style_count,
            "dim=",
            s.dimassoc_decoded,
            "/",
            s.dimassoc_count,
            "se=",
            s.sortents_decoded,
            "/",
            s.sortents_count,
            "sc=",
            s.scale_decoded,
            "/",
            s.scale_count,
            "sh=",
            s.sh_history_decoded,
            "/",
            s.sh_history_count,
            "net=",
            s.assoc_network_decoded,
            "/",
            s.assoc_network_count,
            "cg=",
            s.constraint_group_decoded,
            "/",
            s.constraint_group_count,
            "dep=",
            s.assoc_dep_decoded,
            "/",
            s.assoc_dep_count,
            "dp=",
            s.dynamic_param_count,
            "da=",
            s.dynamic_action_count,
            "tbl=",
            s.table_entity_count,
            "mldr=",
            s.mleader_entity_count,
            "htch=",
            s.hatch_entity_count,
            "sp=",
            s.spatial_filter_count,
            "fld=",
            s.field_count,
            "hdr=",
            s.header.valid,
        )
        assert_true(s.object_count > 0)
        assert_true(s.layer_count > 0)
        assert_true(s.header.valid)
        assert_true(s.root.handle != 0)
        assert_true(s.layout_count > 0)

    var dxf = export_dwg_extended_dxf(Path(paths[1]).read_bytes())
    var p_hdr = dxf.find("HEADER")
    var p_cls = dxf.find("CLASSES")
    var p_tbl = dxf.find("TABLES")
    var p_blk = dxf.find("BLOCKS")
    var p_ent = dxf.find("ENTITIES")
    var p_obj = dxf.find("OBJECTS")
    var p_eof = dxf.find("EOF")
    assert_true(Bool(p_hdr) and Bool(p_cls) and Bool(p_tbl))
    assert_true(Bool(p_blk) and Bool(p_ent) and Bool(p_obj) and Bool(p_eof))
    assert_true(p_hdr.value() < p_cls.value())
    assert_true(p_cls.value() < p_tbl.value())
    assert_true(p_tbl.value() < p_blk.value())
    assert_true(p_blk.value() < p_ent.value())
    assert_true(p_ent.value() < p_obj.value())
    assert_true(p_obj.value() < p_eof.value())
    assert_true(Bool(dxf.find("CLASS")))
    assert_true(Bool(dxf.find("DICTIONARY")))
    assert_true(Bool(dxf.find("LAYOUT")))
    assert_true(Bool(dxf.find("MLINESTYLE")))
    assert_true(Bool(dxf.find("TABLESTYLE")))
    assert_true(Bool(dxf.find("VISUALSTYLE")))
    assert_true(Bool(dxf.find("SORTENTSTABLE")))

    var dxf_ml = export_dwg_extended_dxf(Path(paths[2]).read_bytes())
    assert_true(Bool(dxf_ml.find("MLEADERSTYLE")))
    assert_true(Bool(dxf_ml.find("VISUALSTYLE")))

    var dxf_c18 = export_dwg_extended_dxf(Path(paths[6]).read_bytes())
    assert_true(Bool(dxf_c18.find("ACDBASSOCNETWORK")))
    assert_true(Bool(dxf_c18.find("ACDBASSOC2DCONSTRAINTGROUP")))
    assert_true(Bool(dxf_c18.find("ACDBASSOCGEOMDEPENDENCY")))
    assert_true(Bool(dxf_c18.find("SCALE")))
    var dxf_c13 = export_dwg_extended_dxf(Path(paths[5]).read_bytes())
    assert_true(Bool(dxf_c13.find("ACDBASSOCNETWORK")))
    assert_true(Bool(dxf_c13.find("ACDBASSOC2DCONSTRAINTGROUP")))
    assert_true(Bool(dxf_c13.find("SCALE")))

    # Verify decoded associative networks, constraint groups, and dependencies.
    var s10 = inspect_dwg_file(paths[4])
    assert_true(
        s10.assoc_network_decoded == s10.assoc_network_count
        and s10.assoc_network_count == 2
    )
    assert_true(
        s10.constraint_group_decoded == s10.constraint_group_count
        and s10.constraint_group_count == 1
    )
    assert_true(
        s10.assoc_dep_decoded == s10.assoc_dep_count
        and s10.assoc_dep_count == 2
    )
    var s13 = inspect_dwg_file(paths[5])
    assert_true(
        s13.assoc_network_decoded == s13.assoc_network_count
        and s13.assoc_network_count == 2
    )
    assert_true(
        s13.constraint_group_decoded == s13.constraint_group_count
        and s13.constraint_group_count == 1
    )
    assert_true(
        s13.assoc_dep_decoded == s13.assoc_dep_count
        and s13.assoc_dep_count == 2
    )
    var s_dyn = inspect_dwg_file(paths[3])
    assert_true(
        s_dyn.assoc_network_decoded == s_dyn.assoc_network_count
        and s_dyn.assoc_network_count == 3
    )
    assert_true(
        s_dyn.constraint_group_decoded == s_dyn.constraint_group_count
        and s_dyn.constraint_group_count == 2
    )
    assert_true(
        s_dyn.assoc_dep_decoded == s_dyn.assoc_dep_count
        and s_dyn.assoc_dep_count == 28
    )
    assert_true(
        s_dyn.assoc_var_decoded == s_dyn.assoc_var_count
        and s_dyn.assoc_var_count == 22
    )
    assert_true(
        s_dyn.assoc_value_dep_decoded == s_dyn.assoc_value_dep_count
        and s_dyn.assoc_value_dep_count == 18
    )
    assert_true(
        s_dyn.assoc_write_dep_decoded == s_dyn.assoc_write_dep_count
        and s_dyn.assoc_write_dep_count == 18
    )
    assert_true(
        s_dyn.assoc_dim_body_decoded == s_dyn.assoc_dim_body_count
        and s_dyn.assoc_dim_body_count == 18
    )
    assert_true(
        s_dyn.detailviewstyle_count == 1
        and s_dyn.sectionviewstyle_count == 1
        and s_dyn.acds_record_count == 1
        and s_dyn.eval_graph_decoded == s_dyn.eval_graph_count
        and s_dyn.eval_graph_count == 6
        and s_dyn.dyn_node_decoded == 72
    )
    assert_true(
        s_dyn.dynamic_param_count > 0 and s_dyn.dynamic_action_count > 0
    )
    assert_true(s_dyn.sortents_count > 0 and s_dyn.dimassoc_count > 0)

    var s_flip = inspect_dwg_file(paths[8])
    assert_true(
        s_flip.eval_graph_decoded == 1
        and s_flip.eval_graph_count == 1
        and s_flip.dyn_node_decoded == 6
    )
    var s_vis = inspect_dwg_file(paths[9])
    assert_true(
        s_vis.eval_graph_decoded == 1
        and s_vis.eval_graph_count == 1
        and s_vis.dyn_node_decoded == 4
    )

    var s_sample = inspect_dwg_file(paths[0])
    assert_true(
        s_sample.detailviewstyle_count == 1
        and s_sample.sectionviewstyle_count == 1
        and s_sample.acds_record_count == 1
    )
    var dxf_s18 = export_dwg_extended_dxf(Path(paths[0]).read_bytes())
    assert_true(Bool(dxf_s18.find("ACDBDETAILVIEWSTYLE")))
    assert_true(Bool(dxf_s18.find("ACDBSECTIONVIEWSTYLE")))
    var p_obj_s = dxf_s18.find("OBJECTS")
    var p_acds_s = dxf_s18.find("ACDSDATA")
    var p_eof_s = dxf_s18.find("EOF")
    assert_true(Bool(p_obj_s) and Bool(p_acds_s) and Bool(p_eof_s))
    assert_true(p_obj_s.value() < p_acds_s.value())
    assert_true(p_acds_s.value() < p_eof_s.value())

    # Assert zero duplicate handles across TABLES, BLOCKS, ENTITIES, OBJECTS.
    var seen_handles = Dict[String, Bool]()
    var lines = dxf.split("\n")
    var in_checked = False
    var li = 0
    while li + 1 < len(lines):
        var code = String(lines[li].strip())
        var val = String(lines[li + 1].strip())
        li += 2
        if code == "0" and val == "SECTION" and li + 1 < len(lines):
            var sname = String(lines[li + 1].strip())
            li += 2
            in_checked = (
                sname == "TABLES"
                or sname == "BLOCKS"
                or sname == "ENTITIES"
                or sname == "OBJECTS"
            )
            continue
        if code == "0" and val == "ENDSEC":
            in_checked = False
            continue
        if in_checked and (code == "5" or code == "105") and val != "0":
            assert_true(val not in seen_handles)
            seen_handles[val] = True


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
