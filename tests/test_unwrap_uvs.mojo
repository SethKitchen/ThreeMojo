# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Tests for `unwrap_uvs`. The numbers come from three.js r188's
`unwrapUVs` run in node on the same shapes, and the cases from its unit
tests."""

from core.assets import Assets
from core.buffer_attribute import BufferAttribute
from core.buffer_geometry import BufferGeometry, DrawRange, MaterialIndex
from core.object3d import NodeId, Object3D
from core.scene import Scene
from core.unwrap_uvs import (
    UNWRAP_LIGHTMAP,
    UNWRAP_NORMAL,
    UnwrapAtlas,
    UnwrapMode,
    UnwrapOptions,
    unwrap_uvs,
)
from geometries.box import box
from geometries.cylinder import cylinder
from geometries.plane import plane
from loaders.json import JsonDocument, parse_json
from geometries.torus import torus
from materials.material import Material
from math.matrix4 import Matrix4
from math.vector3 import Vector3
from objects.instanced_mesh import BatchedMesh, InstancedMesh
from objects.mesh import Mesh
from objects.skeleton import Bone, Skeleton
from objects.skinned_mesh import SkinnedMesh
from materials.material import Color
from std.math import cos, inf, nan, pi, sin, sqrt
from std.pathlib import Path
from std.testing import (
    TestSuite,
    assert_almost_equal,
    assert_equal,
    assert_false,
    assert_raises,
    assert_true,
)
from units.si import METER, Length


def _m(value: Float32) -> Length:
    return Length(value, METER)


def _add(
    mut scene: Scene,
    mut assets: Assets,
    var geometry: BufferGeometry,
    scale: Float32 = 1,
) raises:
    """Put a mesh of a geometry on a node of its own."""
    var paint = assets.materials.add(Material(Color(255, 255, 255)))
    var place = Object3D()
    place.set_scale(scale, scale, scale)
    var node = scene.add(place^)
    scene.add_mesh(Mesh(assets.geometries.add(geometry^), paint, node))


def _corners(points: List[Float32], index: List[Int]) raises -> BufferGeometry:
    """Return an indexed geometry with positions only."""
    var out = BufferGeometry()
    out.set_attribute("position", BufferAttribute(points.copy(), 3))
    if len(index) > 0:
        out.set_index(index.copy())
    return out^


def _box() raises -> BufferGeometry:
    return box(_m(1), _m(1), _m(1))


def _torus() raises -> BufferGeometry:
    return torus(_m(1), _m(0.4), 12, 36)


def _tube() raises -> BufferGeometry:
    return cylinder(_m(1), _m(1), _m(6.4), 32, 1, True)


def _unwrap(
    var geometry: BufferGeometry, options: UnwrapOptions
) raises -> UnwrapAtlas:
    """Unwrap one mesh and audit the atlas."""
    var scene = Scene()
    var assets = Assets()
    _add(scene, assets, geometry^)
    scene.update()
    var atlas = unwrap_uvs(scene, assets, options=options)
    _audit(scene, assets, atlas.value(), options.mode == UNWRAP_NORMAL)
    return atlas.value().copy()


def _audit(
    scene: Scene, assets: Assets, atlas: UnwrapAtlas, normal: Bool
) raises:
    """Check every face of an atlas: inside its chart's gutter, not folded,
    and of the density the atlas says. A face left out is one point."""
    var side = Float64(atlas.resolution)
    for record in atlas.meshes:
        ref geometry = assets.geometries.get(record.geometry)
        ref uv = geometry.attribute_view(atlas.attribute)
        assert_equal(len(record.source_vertices), geometry.vertex_count())
        assert_equal(len(record.face_charts), geometry.triangle_count())
        for face in range(len(record.face_charts)):
            var x = List[Float64]()
            var y = List[Float64]()
            for corner in range(3):
                var vertex = geometry.corner_index(face, corner)
                x.append(Float64(uv.component(vertex, 0)) * side)
                y.append(Float64(uv.component(vertex, 1)) * side)
            var which = record.face_charts[face]
            if which == -1:
                for corner in range(3):
                    assert_equal(x[corner], x[0])
                    assert_equal(y[corner], y[0])
                continue
            var chart = atlas.charts[which]
            for corner in range(3):
                var left = x[corner] - chart.x
                var top = y[corner] - chart.y
                assert_true(left >= atlas.padding - 1e-4)
                assert_true(top >= atlas.padding - 1e-4)
                assert_true(left <= chart.width - atlas.padding + 1e-4)
                assert_true(top <= chart.height - atlas.padding + 1e-4)
            var turn = (x[1] - x[0]) * (y[2] - y[0]) - (y[1] - y[0]) * (
                x[2] - x[0]
            )
            assert_true(turn > 0)
            if record.skinned:
                continue
            var world = scene.world_matrix(scene.meshes[record.mesh].node)
            var a = world.transform_point(geometry.corner(face, 0))
            var b = world.transform_point(geometry.corner(face, 1))
            var c = world.transform_point(geometry.corner(face, 2))
            var crossed = b - a
            crossed.cross(c - a)
            var area = Float64(crossed.length())
            var density = sqrt(turn / area) / atlas.texels_per_meter
            assert_true(density > 0.70 and density < 1.42)


def _matches(
    atlas: UnwrapAtlas,
    density: Float64,
    charts: Int,
    vertices: Int,
    index: Int,
    faces: Int,
    uv: Float64,
    geometry: BufferGeometry,
    atol: Float64 = 1e-3,
) raises:
    """Check an atlas of one mesh against three.js: its density, how many
    charts and vertices it has, and the sums of its index, of its face
    charts and of its coordinates."""
    assert_almost_equal(atlas.texels_per_meter, density, rtol=1e-5)
    assert_equal(len(atlas.charts), charts)
    ref record = atlas.meshes[0]
    assert_equal(len(record.source_vertices), vertices)
    var total = 0
    for corner in geometry.index:
        total += corner
    assert_equal(total, index)
    total = 0
    for chart in record.face_charts:
        total += chart
    assert_equal(total, faces)
    var sum = Float64(0)
    ref written = geometry.attribute_view(atlas.attribute)
    for vertex in range(vertices):
        sum += Float64(written.component(vertex, 0))
        sum += Float64(written.component(vertex, 1))
    assert_almost_equal(sum, uv, atol=atol)


def _compare(
    var geometry: BufferGeometry,
    options: UnwrapOptions,
    density: Float64,
    charts: Int,
    vertices: Int,
    index: Int,
    faces: Int,
    uv: Float64,
    atol: Float64 = 1e-3,
) raises -> UnwrapAtlas:
    """Unwrap one mesh, audit it, and compare it with three.js."""
    var scene = Scene()
    var assets = Assets()
    _add(scene, assets, geometry^)
    scene.update()
    var atlas = unwrap_uvs(scene, assets, options=options).value().copy()
    _audit(scene, assets, atlas, options.mode == UNWRAP_NORMAL)
    assert_true(scene.meshes[0].geometry == atlas.meshes[0].geometry)
    _matches(
        atlas,
        density,
        charts,
        vertices,
        index,
        faces,
        uv,
        assets.geometries.get(atlas.meshes[0].geometry),
        atol,
    )
    return atlas^


def test_a_box_gets_a_chart_a_side() raises:
    var atlas = _compare(
        _box(), UnwrapOptions(), 331.99999845531, 6, 24, 414, 30, 19.98046875
    )
    assert_equal(atlas.attribute, "uv1")
    assert_equal(atlas.charts[1].x, 341)
    assert_equal(atlas.charts[2].y, 341)
    assert_equal(atlas.charts[2].width, 341)
    assert_equal(atlas.charts[2].height, 341)
    assert_equal(atlas.excluded_faces, 0)
    assert_equal(atlas.tiny_faces, 0)
    assert_equal(atlas.single_triangle_charts, 0)
    assert_equal(atlas.skipped_meshes, 0)


def _numbers(
    doc: JsonDocument, parent: Int, name: String
) raises -> List[Float32]:
    """Return a list of numbers of the reference."""
    var list = doc.get(parent, name)
    var out = List[Float32]()
    for at in range(doc.length(list)):
        out.append(Float32(doc.number(doc.at(list, at))))
    return out^


def test_curved_surfaces_match_three_js() raises:
    """Each chart, face and coordinate is three.js's, on three.js's own
    vertices. The conformal solve needs fewer charts."""
    var doc = parse_json(Path("assets/unwrap_uvs/atlases.json").read_text())
    for name in [String("sphere"), "torus"]:
        var shape = doc.get(doc.root(), name)
        var charts = List[Int]()
        for mode in [UNWRAP_LIGHTMAP, UNWRAP_NORMAL]:
            var index = List[Int]()
            for corner in _numbers(doc, shape, "index"):
                index.append(Int(corner))
            var geometry = _corners(_numbers(doc, shape, "position"), index)
            geometry.set_attribute(
                "uv", BufferAttribute(_numbers(doc, shape, "uv"), 2)
            )
            var scene = Scene()
            var assets = Assets()
            _add(scene, assets, geometry^)
            scene.update()
            var atlas = (
                unwrap_uvs(scene, assets, options=UnwrapOptions(mode))
                .value()
                .copy()
            )
            _audit(scene, assets, atlas, mode == UNWRAP_NORMAL)
            var want = doc.get(
                shape, "normal" if mode == UNWRAP_NORMAL else "lightmap"
            )
            assert_almost_equal(
                atlas.texels_per_meter,
                doc.number(doc.get(want, "density")),
                rtol=1e-8,
            )
            assert_equal(
                atlas.single_triangle_charts,
                doc.integer(doc.get(want, "single")),
            )
            var boxes = _numbers(doc, want, "boxes")
            charts.append(len(atlas.charts))
            assert_equal(len(atlas.charts) * 4, len(boxes))
            for at in range(len(atlas.charts)):
                var chart = atlas.charts[at]
                assert_equal(chart.x, Float64(boxes[at * 4]))
                assert_equal(chart.y, Float64(boxes[at * 4 + 1]))
                assert_equal(chart.width, Float64(boxes[at * 4 + 2]))
                assert_equal(chart.height, Float64(boxes[at * 4 + 3]))
            ref record = atlas.meshes[0]
            var faces = _numbers(doc, want, "faces")
            assert_equal(len(record.face_charts), len(faces))
            for at in range(len(faces)):
                assert_equal(record.face_charts[at], Int(faces[at]))
            var source = _numbers(doc, want, "source")
            var uv = _numbers(doc, want, "result")
            ref built = assets.geometries.get(record.geometry)
            ref written = built.attribute_view("uv1")
            assert_equal(len(record.source_vertices), len(source))
            for at in range(len(source)):
                assert_equal(record.source_vertices[at], Int(source[at]))
                for axis in range(2):
                    assert_almost_equal(
                        written.component(at, axis),
                        uv[at * 2 + axis],
                        atol=1e-5,
                    )
        assert_true(charts[1] < charts[0])


def test_authored_charts_are_kept_where_they_are_good() raises:
    var options = UnwrapOptions(UNWRAP_NORMAL)
    options.use_input_uvs = True
    # A tube with a slit stays one island.
    var atlas = _compare(
        _tube(), options, 160.18987229153447, 1, 66, 6240, 0, 66
    )
    assert_equal(atlas.charts[0].width, 1024)
    # A torus folds onto itself, so its parts are solved.
    _ = _compare(
        _torus(),
        options,
        149.15210600540144,
        12,
        614,
        742403,
        3768,
        580.3888053088449,
        atol=1,
    )
    # Coordinates with no area are not used.
    var bad = plane(_m(1), _m(1))
    bad.set_attribute(
        "uv", BufferAttribute([Float32(0), 0, 0, 0, 0, 0, 0, 0], 2)
    )
    var split = _compare(
        bad^, options, 502.99995994997255, 2, 6, 15, 1, 4.499999761581421
    )
    assert_equal(split.single_triangle_charts, 2)


def test_a_bad_island_is_projected_before_it_is_split() raises:
    var options = UnwrapOptions()
    options.use_input_uvs = True
    var wide = plane(_m(1), _m(1), 8, 8)
    var stretched = List[Float32]()
    for vertex in range(81):
        ref uv = wide.attribute_view("uv")
        stretched.append(uv.component(vertex, 0) * 10)
        stretched.append(uv.component(vertex, 1))
    wide.set_attribute("uv", BufferAttribute(stretched^, 2))
    _ = _compare(wide^, options, 1015, 1, 81, 15268, 0, 81)
    # Mirrored coordinates are turned over, and kept.
    var flip = plane(_m(1), _m(1), 2, 2)
    var mirrored = List[Float32]()
    for vertex in range(9):
        ref uv = flip.attribute_view("uv")
        mirrored.append(1 - uv.component(vertex, 0))
        mirrored.append(uv.component(vertex, 1))
    flip.set_attribute("uv", BufferAttribute(mirrored^, 2))
    _ = _compare(flip^, options, 1015, 1, 9, 91, 0, 9)


def test_a_cut_in_the_coordinates_cuts_a_chart() raises:
    var options = UnwrapOptions()
    options.respect_uv_seams = True
    _ = _compare(
        _tube(), options, 99.76041957965107, 7, 78, 7284, 174, 65.2319, atol=1
    )


def test_a_large_flat_chart_is_bounded() raises:
    _ = _compare(
        plane(_m(1), _m(1), 40, 40),
        UnwrapOptions(UNWRAP_NORMAL),
        550.9999991360125,
        2,
        1719,
        8204687,
        1152,
        1177.185172509402,
        atol=0.1,
    )


def test_an_atlas_that_does_not_fit_changes_nothing() raises:
    var scene = Scene()
    var assets = Assets()
    _add(scene, assets, _box())
    _add(scene, assets, _box())
    scene.update()
    var before = scene.meshes[0].geometry
    var options = UnwrapOptions()
    options.resolution = 16
    options.padding = 7
    assert_false(Bool(unwrap_uvs(scene, assets, options=options)))
    assert_true(scene.meshes[0].geometry == before)
    # A density that does not fit gives the largest one that does.
    options = UnwrapOptions()
    options.texels_per_meter = 100000
    var atlas = unwrap_uvs(scene, assets, options=options).value().copy()
    _audit(scene, assets, atlas, False)
    assert_almost_equal(atlas.texels_per_meter, 246.99998778950362, rtol=1e-6)
    assert_equal(len(atlas.charts), 12)
    assert_equal(atlas.meshes[1].face_charts[0], 6)


def test_shelves_use_the_whole_width() raises:
    """Three squares fit at 500 texels a meter only on shelves."""
    for wanted in [Float64(500), 0]:
        var scene = Scene()
        var assets = Assets()
        for _ in range(3):
            _add(scene, assets, plane(_m(1), _m(1)))
        scene.update()
        var options = UnwrapOptions()
        options.texels_per_meter = wanted
        var atlas = unwrap_uvs(scene, assets, options=options).value().copy()
        _audit(scene, assets, atlas, False)
        assert_true(atlas.texels_per_meter >= 500 - 1e-4)
        assert_equal(atlas.charts[0].y, 0)
        assert_equal(atlas.charts[1].y, 0)
        assert_equal(atlas.charts[2].x, 0)
        assert_equal(atlas.charts[2].y, atlas.charts[0].height)


def test_nonmanifold_and_empty_faces_are_kept() raises:
    var scene = Scene()
    var assets = Assets()
    _add(
        scene,
        assets,
        _corners(
            [0, 0, 0, 1, 0, 0, 0, 1, 0, 0, -1, 0, 0, 0, 1],
            [0, 1, 2, 1, 0, 3, 1, 0, 4, 0, 0, 0],
        ),
    )
    scene.update()
    var atlas = unwrap_uvs(scene, assets).value().copy()
    _audit(scene, assets, atlas, False)
    assert_equal(len(atlas.charts), 2)
    assert_equal(atlas.excluded_faces, 1)
    assert_equal(atlas.meshes[0].face_charts[3], -1)
    assert_equal(len(atlas.meshes[0].source_vertices), 8)
    # A face with a neighbor takes a coordinate of its neighbor.
    var beside = _unwrap(
        _corners([0, 0, 0, 1, 0, 0, 0, 1, 0, 0.5, 1e-8, 0], [0, 1, 2, 0, 1, 3]),
        UnwrapOptions(),
    )
    assert_equal(beside.meshes[0].face_charts[0], 0)
    assert_equal(beside.meshes[0].face_charts[1], -1)
    assert_equal(len(beside.meshes[0].source_vertices), 6)
    # And with no good face there is no chart.
    var none = _unwrap(
        _corners([0, 0, 0, 0, 0, 0, 0, 0, 0], List[Int]()), UnwrapOptions()
    )
    assert_equal(len(none.charts), 0)
    assert_equal(none.texels_per_meter, 0)
    assert_equal(none.excluded_faces, 1)


def test_faces_that_rounding_loses_are_left_out() raises:
    # Some faces cannot be held at this density. The rest are packed again.
    var options = UnwrapOptions()
    options.texels_per_meter = 0.0000013182567385564074
    var scene = Scene()
    var assets = Assets()
    _add(scene, assets, plane(_m(1), _m(1), 2, 2))
    scene.update()
    var atlas = unwrap_uvs(scene, assets, options=options).value().copy()
    var expected: List[Int] = [0, 0, -1, -1, -1, 1, -1, -1]
    for face in range(8):
        assert_equal(atlas.meshes[0].face_charts[face], expected[face])
    assert_equal(atlas.excluded_faces, 5)
    assert_equal(atlas.tiny_faces, 3)
    # A chart of one lost face is no chart.
    var other = Scene()
    _add(other, assets, plane(_m(1), _m(1)))
    _add(
        other,
        assets,
        _corners([0, 0, 0, 1, 0, 0, 0.5, 2e-5, 0], List[Int]()),
    )
    other.update()
    options.texels_per_meter = 0.001
    var small = unwrap_uvs(other, assets, options=options).value().copy()
    assert_equal(len(small.charts), 1)
    assert_equal(small.excluded_faces, 1)
    assert_equal(small.tiny_faces, 2)
    assert_equal(small.meshes[1].face_charts[0], -1)


def test_a_split_vertex_copies_every_attribute() raises:
    var shape = _box()
    var tangents = List[Float32]()
    var lifted = List[Float32]()
    for vertex in range(shape.vertex_count()):
        tangents.extend([Float32(vertex), 0, 0, 1])
        lifted.extend([Float32(vertex), 2, 3])
    shape.set_attribute("tangent", BufferAttribute(tangents^, 4))
    shape.add_morph_target(BufferAttribute(lifted^, 3))
    shape.draw_range = DrawRange(3, 12)
    shape.name = "authored"
    var scene = Scene()
    var assets = Assets()
    _add(scene, assets, shape^)
    scene.update()
    var before = scene.meshes[0].geometry
    var atlas = unwrap_uvs(scene, assets).value().copy()
    ref built = assets.geometries.get(atlas.meshes[0].geometry)
    ref original = assets.geometries.get(before)
    assert_false(original.has_attribute("uv1"))
    assert_equal(built.name, "authored")
    assert_equal(built.draw_range.start, 3)
    assert_equal(len(built.groups), len(original.groups))
    for vertex in range(built.vertex_count()):
        var source = atlas.meshes[0].source_vertices[vertex]
        assert_equal(
            built.attribute_view("tangent").component(vertex, 0),
            Float32(source),
        )
        assert_equal(built.morph_position(0, vertex).x, Float32(source))
        assert_equal(
            built.attribute_view("normal").component(vertex, 1),
            original.attribute_view("normal").component(source, 1),
        )
    # New `uv` coordinates make the tangents wrong.
    var options = UnwrapOptions()
    options.attribute = "uv"
    atlas = unwrap_uvs(scene, assets, options=options).value().copy()
    ref last = assets.geometries.get(atlas.meshes[0].geometry)
    assert_false(last.has_attribute("tangent"))
    assert_true(last.has_attribute("uv1"))


def test_two_sides_of_a_shell_and_two_materials_stay_apart() raises:
    # Each side of a doubled quad is one chart.
    var shell = _unwrap(
        _corners(
            [0, 0, 0, 1, 0, 0, 1, 1, 0, 0, 1, 0],
            [0, 1, 2, 0, 2, 3, 0, 2, 1, 0, 3, 2],
        ),
        UnwrapOptions(),
    )
    assert_equal(len(shell.charts), 2)
    # A change of material cuts a chart.
    var quad = plane(_m(1), _m(1))
    quad.add_group(0, 3, MaterialIndex(0))
    quad.add_group(3, 3, MaterialIndex(1))
    assert_equal(len(_unwrap(quad^, UnwrapOptions()).charts), 2)


def test_only_the_meshes_under_a_node_are_unwrapped() raises:
    var scene = Scene()
    var assets = Assets()
    _add(scene, assets, _box())
    var root = scene.add(Object3D())
    var paint = assets.materials.add(Material(Color(255, 255, 255)))
    var shape = assets.geometries.add(plane(_m(1), _m(1)))
    var inner = Object3D()
    inner.parent = root
    var inside = scene.add(inner^)
    scene.add_mesh(Mesh(shape, paint, inside))
    scene.add_instanced_mesh(InstancedMesh(shape, paint, inside, 2))
    scene.add_instanced_mesh(InstancedMesh(shape, paint, NodeId(0), 2))
    for node in [inside, NodeId(0)]:
        scene.add_batched_mesh(BatchedMesh(paint, node))
    # A skinned plane, whose bone carries it twice as wide.
    var skin = plane(_m(1), _m(1))
    skin.set_attribute(
        "skinIndex", BufferAttribute(List[Float32](length=16, fill=0), 4)
    )
    var weights = List[Float32]()
    for _ in range(4):
        weights.extend([Float32(1), 0, 0, 0])
    skin.set_attribute("skinWeight", BufferAttribute(weights^, 4))
    var bone = Object3D()
    bone.scale = Vector3(2, 1, 1)
    bone.parent = inside
    var joint = scene.add(bone^)
    var skinned = assets.geometries.add(skin^)
    var posed = SkinnedMesh(
        skinned, paint, inside, Skeleton([Bone(joint, Matrix4())])
    )
    scene.add_skinned_mesh(posed^)
    scene.update()
    var options = UnwrapOptions()
    options.texels_per_meter = 100
    var atlas = unwrap_uvs(scene, assets, root, options).value().copy()
    _audit(scene, assets, atlas, False)
    assert_equal(atlas.skipped_meshes, 2)
    assert_equal(len(atlas.meshes), 2)
    assert_equal(atlas.meshes[0].mesh, 1)
    assert_true(atlas.meshes[1].skinned)
    assert_equal(atlas.charts[0].width, 109)
    assert_equal(atlas.charts[1].height, 209)
    assert_true(scene.skinned_meshes[0].geometry == atlas.meshes[1].geometry)


def test_a_ramp_over_itself_is_cut() raises:
    """A turn and a half of a flat ramp folds nowhere, but its end is over
    its start. So it is two charts, as in three.js."""
    var points = List[Float32]()
    var index = List[Int]()
    for step in range(49):
        var angle = Float64(step) / 32 * 2 * pi
        for radius in [Float64(1), 2]:
            points.append(Float32(radius * cos(angle)))
            points.append(Float32(radius * sin(angle)))
            points.append(Float32(Float64(step) * 0.005))
    for step in range(48):
        var a = 2 * step
        index.extend([a, a + 1, a + 2, a + 2, a + 1, a + 3])
    var atlas = _unwrap(_corners(points, index), UnwrapOptions())
    assert_equal(len(atlas.charts), 2)
    assert_almost_equal(atlas.texels_per_meter, 147.31415155638751, rtol=1e-4)
    assert_equal(len(atlas.meshes[0].source_vertices), 100)
    assert_equal(atlas.charts[1].y, 512)
    for face in range(96):
        assert_equal(atlas.meshes[0].face_charts[face], face // 48)


def _folded(uv: List[Float32]) raises -> BufferGeometry:
    """Return two triangles folded flat onto each other, with no mean
    normal."""
    var out = _corners([0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 1, 0], [0, 1, 2, 1, 0, 3])
    out.set_attribute("uv", BufferAttribute(uv.copy(), 2))
    return out^


def test_a_sheet_folded_flat_has_no_mean_normal() raises:
    var options = UnwrapOptions()
    options.use_input_uvs = True
    # Good coordinates keep it in one chart.
    _ = _compare(
        _folded([0, 0, 1, 0, 0, 1, 0, -1]),
        options,
        507.4999971729193,
        1,
        4,
        7,
        0,
        2.51318359375,
    )
    # With bad ones there is nothing to project along, so it is split.
    _ = _compare(
        _folded([0, 0, 0, 0, 0, 0, 0, 0]),
        options,
        502.99995994997255,
        2,
        6,
        15,
        1,
        4.008788883686066,
    )


def test_a_face_past_the_largest_number_is_left_out() raises:
    var scene = Scene()
    var assets = Assets()
    _add(
        scene,
        assets,
        _corners(
            [-3e38, -3e38, 0, 3e38, -3e38, 0, -3e38, 3e38, 0], List[Int]()
        ),
        3e38,
    )
    scene.update()
    var atlas = unwrap_uvs(scene, assets).value().copy()
    assert_equal(len(atlas.charts), 0)
    assert_equal(atlas.excluded_faces, 1)
    assert_equal(atlas.meshes[0].face_charts[0], -1)


def test_rounding_loses_a_sliver_and_keeps_its_neighbor() raises:
    """The sliver is thinner than a step of `Float32` beside wide charts."""
    var scene = Scene()
    var assets = Assets()
    for _ in range(3):
        _add(scene, assets, plane(_m(200), _m(200)))
    _add(
        scene,
        assets,
        _corners(
            [0, 0, 0, 1, 0, 0, 0, 1, 0, 0.5, -2.2e-6, 0], [0, 1, 2, 1, 0, 3]
        ),
    )
    scene.update()
    var options = UnwrapOptions()
    options.texels_per_meter = 2
    var atlas = unwrap_uvs(scene, assets, options=options).value().copy()
    assert_equal(len(atlas.charts), 4)
    assert_equal(atlas.meshes[3].face_charts[0], 3)
    assert_equal(atlas.meshes[3].face_charts[1], -1)
    assert_equal(atlas.excluded_faces, 1)


def test_a_tall_chart_sets_the_density() raises:
    # Ten by one. At the first densities it is taller than the atlas.
    var atlas = _unwrap(plane(_m(10), _m(1)), UnwrapOptions())
    assert_almost_equal(atlas.texels_per_meter, 101.4999835131502, rtol=1e-6)
    assert_equal(atlas.charts[0].width, 111)
    assert_equal(atlas.charts[0].height, 1024)


def test_a_surface_a_billionth_of_a_meter_wide_is_solved() raises:
    """The solver stops at a floor here, and not at a share of its start."""
    var scene = Scene()
    var assets = Assets()
    _add(scene, assets, _torus(), 1e-9)
    scene.update()
    var atlas = (
        unwrap_uvs(scene, assets, options=UnwrapOptions(UNWRAP_NORMAL))
        .value()
        .copy()
    )
    assert_equal(atlas.excluded_faces, 0)
    # three.js packs 1.534e11 texels a meter.
    assert_almost_equal(atlas.texels_per_meter / 1.534e11, 1, atol=0.05)


def test_what_is_empty_gives_an_empty_atlas() raises:
    var assets = Assets()
    var bare_scene = Scene()
    var nothing = unwrap_uvs(bare_scene, assets).value().copy()
    assert_equal(len(nothing.charts), 0)
    assert_equal(len(nothing.meshes), 0)
    assert_equal(nothing.texels_per_meter, 0)
    # A mesh and a skinned mesh with no vertices. Each still gets its
    # attribute.
    var scene = Scene()
    var bare = BufferGeometry()
    for name in [String("position"), "uv", "skinIndex", "skinWeight"]:
        var size = 3 if name == "position" else (2 if name == "uv" else 4)
        bare.set_attribute(name, BufferAttribute(List[Float32](), size))
    _add(scene, assets, bare.clone())
    var node = scene.add(Object3D())
    scene.update()
    scene.add_skinned_mesh(
        SkinnedMesh(
            assets.geometries.add(bare^),
            scene.meshes[0].material,
            node,
            Skeleton([Bone(node, Matrix4())]),
        )
    )
    scene.update()
    var options = UnwrapOptions(UNWRAP_NORMAL)
    var atlas = unwrap_uvs(scene, assets, options=options).value().copy()
    assert_equal(len(atlas.charts), 0)
    assert_equal(len(atlas.meshes), 2)
    assert_equal(atlas.excluded_faces, 0)
    for mesh in atlas.meshes:
        ref built = assets.geometries.get(mesh.geometry)
        assert_equal(built.attribute_view("uv1").count(), 0)


def test_input_coordinates_and_groups_can_be_absent() raises:
    # Kept coordinates are asked for, and the mesh has none.
    var options = UnwrapOptions()
    options.use_input_uvs = True
    var triangle = _corners([0, 0, 0, 1, 0, 0, 0, 1, 0], List[Int]())
    triangle.add_group(0, 0, MaterialIndex(1))
    _ = _compare(triangle^, options, 1015, 1, 3, 3, 0, 3)
    # Written to `uv`, with no tangents to take away.
    options = UnwrapOptions()
    options.attribute = "uv"
    _ = _compare(plane(_m(1), _m(1)), options, 1015, 1, 4, 9, 0, 4)


def test_a_skinned_mesh_elsewhere_is_left_alone() raises:
    var scene = Scene()
    var assets = Assets()
    _add(scene, assets, _box())
    var skin = plane(_m(1), _m(1))
    skin.set_attribute(
        "skinIndex", BufferAttribute(List[Float32](length=16, fill=0), 4)
    )
    skin.set_attribute(
        "skinWeight", BufferAttribute(List[Float32](length=16, fill=0.25), 4)
    )
    var node = scene.add(Object3D())
    scene.update()
    var id = assets.geometries.add(skin^)
    scene.add_skinned_mesh(
        SkinnedMesh(
            id,
            scene.meshes[0].material,
            node,
            Skeleton([Bone(node, Matrix4())]),
        )
    )
    scene.update()
    var atlas = unwrap_uvs(scene, assets, NodeId(0)).value().copy()
    assert_equal(len(atlas.meshes), 1)
    assert_true(scene.skinned_meshes[0].geometry == id)


def test_options_and_geometries_are_checked() raises:
    var scene = Scene()
    var assets = Assets()
    _add(scene, assets, _box())
    scene.update()
    var options = UnwrapOptions()
    options.mode = UnwrapMode(2)
    with assert_raises(contains="mode"):
        _ = unwrap_uvs(scene, assets, options=options)
    options = UnwrapOptions(UNWRAP_LIGHTMAP)
    options.attribute = "color"
    with assert_raises(contains="attribute"):
        _ = unwrap_uvs(scene, assets, options=options)
    options = UnwrapOptions()
    options.resolution = 3
    with assert_raises(contains="resolution"):
        _ = unwrap_uvs(scene, assets, options=options)
    for padding in [Float64(-1), 511.5, nan[DType.float64]()]:
        options = UnwrapOptions()
        options.padding = padding
        with assert_raises(contains="padding"):
            _ = unwrap_uvs(scene, assets, options=options)
    for density in [
        Float64(-1),
        nan[DType.float64](),
        inf[DType.float64](),
    ]:
        options = UnwrapOptions()
        options.texels_per_meter = density
        with assert_raises(contains="density"):
            _ = unwrap_uvs(scene, assets, options=options)
    _add(scene, assets, BufferGeometry())
    scene.update()
    with assert_raises(contains="no positions"):
        _ = unwrap_uvs(scene, assets)
    var ragged = Scene()
    _add(ragged, assets, _corners([0, 0, 0, 1, 0, 0], List[Int]()))
    ragged.update()
    with assert_raises(contains="whole triangles"):
        _ = unwrap_uvs(ragged, assets)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
