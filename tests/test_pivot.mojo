# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""`Object3D.pivot`, against three.js 0.188.

Every number a test expects was read from three.js for the same node:
its `updateMatrix`, `applyMatrix4`, `ObjectLoader`, `GLTFExporter` and
`USDZExporter`.
"""

from std.testing import (
    TestSuite,
    assert_almost_equal,
    assert_equal,
    assert_false,
    assert_true,
)

from core.assets import Assets
from core.object3d import NodeId, Object3D
from core.scene import Scene
from exporters.gltf import export_gltf
from exporters.object_json import object_to_json
from exporters.usdz import usdz_files
from loaders.gltf import GltfModel, load_gltf
from loaders.object_loader import read_object_json
from math.matrix4 import Matrix4
from math.quaternion import Quaternion
from math.vector3 import Vector3
from units.si import Angle


def _node() raises -> Object3D:
    """Return the node of three.js's own pivot tests."""
    var node = Object3D()
    node.set_position(1, 2, 3)
    node.set_euler(Angle(0.3), Angle(-0.7), Angle(1.2))
    node.set_scale(2, 3, 4)
    node.pivot = Vector3(1, -2, 3)
    return node^


def _moved() raises -> Matrix4:
    """Return the matrix three.js's `applyMatrix4` test applies."""
    var turn = Object3D()
    turn.set_euler(Angle(0), Angle(0.4), Angle(0))
    turn.set_position(3, -2, 1)
    return turn.local_matrix()


def _assert_matrix(got: Matrix4, want: List[Float32]) raises:
    """Compare sixteen column-major numbers."""
    for i in range(16):
        assert_almost_equal(got.elements[i], want[i], atol=2e-6)


def _assert_vector(got: Vector3, want: Vector3) raises:
    """Compare three numbers."""
    assert_almost_equal(got.x, want.x, atol=2e-6)
    assert_almost_equal(got.y, want.y, atol=2e-6)
    assert_almost_equal(got.z, want.z, atol=2e-6)


def _local() -> List[Float32]:
    """Return the node's matrix as three.js's `updateMatrix` builds it."""
    return [
        0.5542929950268696,
        1.642851033001547,
        0.9968950591862171,
        0,
        -2.1385884394374255,
        1.570843724402334,
        -1.3996033295939245,
        0,
        -2.576870748950764,
        -0.9041052849984921,
        2.9227265997420493,
        0,
        4.899142372950571,
        4.211152270798598,
        -6.5642815176002145,
        1,
    ]


def test_the_matrix_turns_and_scales_about_the_pivot() raises:
    var node = _node()
    _assert_matrix(node.local_matrix(), _local())
    # The matrix takes the pivot to the position plus the pivot.
    _assert_vector(
        node.local_matrix().transform_point(Vector3(1, -2, 3)),
        Vector3(2, 0, 6),
    )
    # A copy keeps the pivot, and a new node has none.
    var copied = node.copy()
    assert_true(copied.pivot.value() == Vector3(1, -2, 3))
    assert_false(Bool(Object3D().pivot))


def test_apply_matrix4_keeps_the_pivot() raises:
    var node = _node()
    var want = _moved() * node.local_matrix()
    node.apply_matrix4(_moved())
    _assert_vector(node.position, Vector3(6.1786320418, 0, 2.7475292794))
    _assert_vector(node.scale, Vector3(2, 3, 4))
    for i in range(16):
        assert_almost_equal(
            node.local_matrix().elements[i], want.elements[i], atol=3e-6
        )


def test_a_node_moved_to_a_parent_stays_where_it_is() raises:
    # three.js's `attach` test with a pivot.
    var scene = Scene()
    var moving = scene.add(_node())
    var parent = Object3D()
    parent.set_position(4, 5, 6)
    parent.set_euler(Angle(0.2), Angle(0.4), Angle(0.6))
    var above = scene.add(parent^)
    scene.update()
    scene.attach(moving, parent=above)
    scene.update()
    var world = scene.world_matrix(moving)
    var want = _local()
    for i in range(16):
        assert_almost_equal(world.elements[i], want[i], atol=5e-6)


def test_scene_json_round_trips_the_pivot() raises:
    for auto in [True, False]:
        var scene = Scene()
        var node = _node()
        node.name = "door"
        node.matrix = node.local_matrix()
        node.matrix_auto_update = auto
        _ = scene.add(node^)
        _ = scene.add(Object3D())
        scene.update()
        var text = object_to_json(scene, Assets())
        assert_equal(text.count('"pivot":'), 1)
        assert_true('"pivot":[1.0,-2.0,3.0]' in text)
        var read = Scene()
        var assets = Assets()
        _ = read_object_json(text, read, assets)
        read.update()
        ref back = read.get(NodeId(0))
        assert_equal(back.name, "door")
        assert_true(back.pivot.value() == Vector3(1, -2, 3))
        _assert_matrix(read.world_matrix(NodeId(0)), _local())
        if auto:
            _assert_vector(back.position, Vector3(1, 2, 3))
        assert_false(Bool(read.get(NodeId(1)).pivot))


def _read(
    text: String, mut scene: Scene, mut assets: Assets
) raises -> GltfModel:
    """Read glTF JSON that names no file."""
    return load_gltf(text, List[UInt8](), "", scene, assets)


def _door(auto: Bool = True) raises -> Scene:
    """Return a door that turns about its hinge, with a knob on it."""
    var scene = Scene()
    var door = Object3D()
    door.name = "door"
    door.set_position(1, 2, 3)
    door.set_quaternion(Quaternion(0, 0.70710678, 0, 0.70710678))
    door.set_scale(2, 2, 2)
    door.pivot = Vector3(1, -2, 0.5)
    door.user_data.set_string("made", "oak")
    door.matrix = door.local_matrix()
    if not auto:
        # The parts no longer say where the node is: the matrix does.
        door.matrix_auto_update = False
        door.set_position(9, 9, 9)
    var above = scene.add(door^)
    var knob = Object3D()
    knob.name = "knob"
    knob.set_position(0.25, 0, 0)
    _ = scene.attach(knob^, above)
    scene.update()
    return scene^


def test_gltf_writes_a_container_and_reads_it_back() raises:
    for auto in [True, False]:
        var scene = _door(auto)
        var want = scene.world_matrix(NodeId(1))
        var files = export_gltf(scene, Assets())
        var text = String(from_utf8=Span(files.document))
        # three.js writes a node at the position plus the pivot, over one
        # moved back by the pivot that holds the children.
        assert_true('"translation":[2.0,0.0,3.5' in text, text)
        assert_true('"translation":[-1.0,2.0,-0.5]' in text)
        assert_true('"pivot":[1,-2,0.5]' in text)
        assert_true('"made":"oak"' in text)
        var read = Scene()
        var assets = Assets()
        var model = _read(text, read, assets)
        read.update()
        assert_equal(model.node_count(), 3)
        # The door was written first and its inner node last.
        ref door = read.get(model.nodes[0])
        assert_true(door.pivot.value() == Vector3(1, -2, 0.5))
        _assert_vector(door.position, Vector3(1, 2, 3))
        assert_false(door.user_data.has("pivot"))
        assert_equal(door.user_data.string("made"), "oak")
        _assert_vector(read.get(model.nodes[2]).position, Vector3(0, 0, 0))
        var world = read.world_matrix(model.nodes[1])
        for i in range(16):
            assert_almost_equal(world.elements[i], want.elements[i], atol=3e-6)


def test_gltf_leaves_another_program_s_pivot_alone() raises:
    # Only three numbers on a node with children are three.js's pattern.
    for extras in ['"hinge"', "[1,2]", '[1,2,"z"]']:
        var text = (
            '{"asset":{"version":"2.0"},"scenes":[{"nodes":[0]}],'
            '"nodes":[{"extras":{"pivot":'
            + String(extras)
            + '},"translation":[1,2,3],"children":[1]},'
            '{"translation":[4,5,6],"extras":{"pivot":[1,2,3]}}]}'
        )
        var scene = Scene()
        var assets = Assets()
        var model = _read(text, scene, assets)
        for at in range(2):
            ref node = scene.get(model.nodes[at])
            assert_false(Bool(node.pivot))
            assert_true(node.user_data.has("pivot"))
        assert_equal(scene.get(model.nodes[1]).position.x, 4)


def test_usdz_writes_the_operations_about_the_pivot() raises:
    for auto in [True, False]:
        var text = usdz_files(_door(auto), Assets()).text("model.usda")
        for line in [
            "float3 xformOp:translate = (1.000000, 2.000000, 3.000000)",
            "float3 xformOp:translate:pivot = (1.000000, -2.000000, 0.5000000)",
            "quatf xformOp:orient = (0.70710",
            "float3 xformOp:scale = (2.000000, 2.000000, 2.000000)",
            (
                'uniform token[] xformOpOrder = ["xformOp:translate",'
                ' "xformOp:translate:pivot", "xformOp:orient",'
                ' "xformOp:scale", "!invert!xformOp:translate:pivot"]'
            ),
        ]:
            assert_true(line in text, text)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
