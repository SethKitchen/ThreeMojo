# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Tests for the sub-voxels inside closed meshes, three.js r188's
`computeSolidVoxels`. The counts and the checksums are what three.js 0.188
gives in Node for the same meshes, on a grid of eight voxels a side over
the cube from -1 to 1."""

from core.assets import Assets
from core.buffer_attribute import BufferAttribute
from core.buffer_geometry import BufferGeometry, POSITION
from core.layers import Layers
from core.object3d import Object3D
from core.scene import Scene
from geometries.box import box
from geometries.plane import plane
from geometries.sphere import sphere
from geometries.torus import torus
from lights.vxgi_cone_tracer import VxgiGrid
from lights.vxgi_solid_voxels import (
    compute_solid_voxels,
    faces_outwards,
    is_closed,
    is_solid_material,
)
from materials.material import BACK_SIDE, BLEND, DOUBLE_SIDE, Material
from math.matrix4 import Matrix4, translation
from math.vector3 import Vector3
from objects.instanced_mesh import InstancedMesh
from objects.mesh import Mesh
from objects.skeleton import Bone, Skeleton
from objects.skinned_mesh import SkinnedMesh
from render.framebuffer import Color
from std.math import nan
from std.testing import TestSuite, assert_equal, assert_false, assert_true
from units.si import Angle, Length, METER, RADIAN

comptime WHITE = Color(255, 255, 255)


def meters(value: Float32) -> Length:
    """Return a length."""
    return Length(value, METER)


def the_grid() -> VxgiGrid:
    """Return eight voxels a side over the cube from -1 to 1."""
    return VxgiGrid(
        Vector3(-1, -1, -1), Vector3(2, 2, 2), 0.25, 8, 8, 8, 1, 0.5
    )


def counted(scene: Scene, assets: Assets) raises -> Tuple[Int, Int]:
    """Return how many sub-voxels are inside, and a checksum of where."""
    var solid = compute_solid_voxels(scene, assets, the_grid(), Layers())
    assert_equal(len(solid), 512)
    var count = 0
    var checksum = 0
    for bits in solid:
        for bit in range(8):
            count += (Int(bits) >> bit) & 1
        checksum = (checksum * 31 + Int(bits)) % 1000003
    return (count, checksum)


def of_one(
    var geometry: BufferGeometry,
    var node: Object3D = Object3D(),
    material: Optional[Material] = None,
) raises -> Tuple[Int, Int]:
    """Count the inside of one mesh."""
    var assets = Assets()
    var scene = Scene()
    scene.add_mesh(
        Mesh(
            assets.geometries.add(geometry^),
            assets.materials.add(
                material.value() if material else Material(WHITE)
            ),
            scene.add(node^),
        )
    )
    scene.update()
    return counted(scene, assets)


def expect(found: Tuple[Int, Int], count: Int, checksum: Int) raises:
    """Check one count and one checksum."""
    assert_equal(found[0], count)
    assert_equal(found[1], checksum)


def test_the_insides_are_those_of_three_js() raises:
    expect(of_one(box(meters(1), meters(1), meters(1))), 512, 712275)
    # Its faces pass through centers of sub-voxels.
    expect(of_one(box(meters(1.25), meters(1.25), meters(1.25))), 1000, 751809)
    expect(of_one(sphere(meters(0.7), 16, 12)), 688, 515621)
    # A row through the hole of a torus crosses it four times.
    expect(of_one(torus(meters(0.6), meters(0.25), 12, 24)), 352, 896139)
    # Without an index, the corners at one place are one vertex.
    expect(
        of_one(box(meters(1), meters(1), meters(1)).to_non_indexed()),
        512,
        712275,
    )


def test_a_turned_box_past_the_grid_is_cut_to_it() raises:
    var node = Object3D()
    node.set_euler(Angle(0.3, RADIAN), Angle(0.5, RADIAN), Angle(0.0, RADIAN))
    node.set_position(0.6, 0.1, -0.2)
    expect(of_one(box(meters(1), meters(1), meters(1)), node^), 461, 40786)
    for x in [Float32(-5), Float32(5)]:
        var away = Object3D()
        away.set_position(x, 0, 0)
        expect(of_one(box(meters(1), meters(1), meters(1)), away^), 0, 0)
        var over = Object3D()
        over.set_position(0, x, 0)
        expect(of_one(box(meters(1), meters(1), meters(1)), over^), 0, 0)
        var past = Object3D()
        past.set_position(0, 0, x)
        expect(of_one(box(meters(1), meters(1), meters(1)), past^), 0, 0)


def test_an_open_or_inside_out_mesh_is_hollow() raises:
    var sheet = plane(meters(1), meters(1))
    assert_false(is_closed(sheet))
    expect(of_one(sheet^), 0, 0)
    var ball = sphere(meters(0.7), 16, 12)
    assert_true(is_closed(ball))
    assert_true(faces_outwards(ball))
    ball.scale(-1, 1, 1)
    assert_true(is_closed(ball))
    assert_false(faces_outwards(ball))
    expect(of_one(ball^), 0, 0)
    # No triangles, and a corner that is not a number.
    var points = BufferGeometry()
    points.set_attribute(POSITION, BufferAttribute([0, 0, 0], 3))
    assert_true(is_closed(points))
    assert_false(faces_outwards(points))
    var broken = BufferGeometry()
    broken.set_attribute(
        POSITION,
        BufferAttribute([0, 0, 0, 1, nan[DType.float32](), 0, 0, 1, 0], 3),
    )
    assert_false(is_closed(broken))


def test_a_node_scaled_out_of_range_fills_nothing() raises:
    var node = Object3D()
    node.set_position(3e38, 0, 0)
    node.set_scale(1e38, 1, 1)
    expect(of_one(box(meters(8), meters(1), meters(1)), node^), 0, 0)


def test_a_mesh_partly_out_of_range_fills_nothing() raises:
    # The far end is past the largest number, so its triangles cross no row.
    # The near end leaves each row with one crossing, which is no inside.
    var node = Object3D()
    node.set_position(3e38, 0, 0)
    node.set_scale(5e37, 1, 1)
    expect(of_one(box(meters(8), meters(1), meters(1)), node^), 0, 0)


def test_a_size_past_the_largest_number_is_not_closed() raises:
    var wide = BufferGeometry()
    wide.set_attribute(
        POSITION, BufferAttribute([-3e38, 0, 0, 3e38, 0, 0, 0, 1, 0], 3)
    )
    assert_false(is_closed(wide))
    # And no vertices leave nothing open.
    var nothing = BufferGeometry()
    nothing.set_attribute(POSITION, BufferAttribute(List[Float32](), 3))
    assert_true(is_closed(nothing))


def test_a_collapsed_triangle_does_not_open_a_surface() raises:
    var cube = box(meters(1), meters(1), meters(1))
    var a = cube.index[0]
    var b = cube.index[1]
    # Each of the three pairs of corners in turn.
    cube.index.extend([a, a, b, a, b, b, a, b, a])
    assert_true(is_closed(cube))
    expect(of_one(cube^), 512, 712275)


def test_an_empty_scene_fills_nothing() raises:
    var scene = Scene()
    scene.update()
    assert_equal(counted(scene, Assets())[0], 0)


def test_an_open_skinned_or_instanced_mesh_is_hollow() raises:
    var assets = Assets()
    var scene = Scene()
    var sheet = assets.geometries.add(plane(meters(1), meters(1)))
    var cube = assets.geometries.add(box(meters(1), meters(1), meters(1)))
    var solid = assets.materials.add(Material(WHITE))
    var node = scene.add(Object3D())
    scene.update()
    scene.add_skinned_mesh(
        SkinnedMesh(sheet, solid, node, Skeleton([Bone(node, Matrix4())]))
    )
    scene.add_instanced_mesh(InstancedMesh(sheet, solid, node, 1))
    # A solid geometry with no instances has no inside either.
    scene.add_instanced_mesh(InstancedMesh(cube, solid, node, 0))
    scene.update()
    assert_equal(counted(scene, assets)[0], 0)


def test_only_an_opaque_single_sided_material_is_solid() raises:
    assert_true(is_solid_material(Material(WHITE)))
    var cube = box(meters(1), meters(1), meters(1))
    for which in range(5):
        var paint = Material(WHITE)
        if which == 0:
            paint.side = BACK_SIDE
        elif which == 1:
            paint.side = DOUBLE_SIDE
        elif which == 2:
            paint.transparent = True
            paint.blending = BLEND
        elif which == 3:
            paint.alpha_test = 0.5
        else:
            paint.visible = False
        assert_false(is_solid_material(paint))
        expect(of_one(cube.clone(), Object3D(), paint), 0, 0)


def test_every_material_of_a_mesh_must_be_solid() raises:
    var assets = Assets()
    var scene = Scene()
    var solid = assets.materials.add(Material(WHITE))
    var glass = assets.materials.add(Material(WHITE, side=DOUBLE_SIDE))
    var mesh = Mesh(
        assets.geometries.add(box(meters(1), meters(1), meters(1))),
        solid,
        scene.add(Object3D()),
    )
    mesh.materials = [solid, solid]
    scene.add_mesh(mesh)
    scene.update()
    assert_equal(counted(scene, assets)[0], 512)
    scene.meshes[0].materials = [solid, glass]
    assert_equal(counted(scene, assets)[0], 0)


def test_each_instance_and_a_skinned_mesh_are_filled() raises:
    var assets = Assets()
    var scene = Scene()
    var cube = assets.geometries.add(box(meters(0.5), meters(0.5), meters(0.5)))
    var solid = assets.materials.add(Material(WHITE))
    var glass = assets.materials.add(Material(WHITE, side=DOUBLE_SIDE))
    for paint in [solid, glass]:
        var group = InstancedMesh(cube, paint, scene.add(Object3D()), 2)
        group.set_matrix_at(0, translation(-0.5, 0, 0))
        group.set_matrix_at(1, translation(0.5, 0, 0))
        scene.add_instanced_mesh(group^)
    scene.update()
    expect(counted(scene, assets), 128, 237407)
    var node = scene.add(Object3D())
    scene.update()
    for paint in [solid, glass]:
        scene.add_skinned_mesh(
            SkinnedMesh(cube, paint, node, Skeleton([Bone(node, Matrix4())]))
        )
    scene.update()
    assert_equal(counted(scene, assets)[0], 192)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
