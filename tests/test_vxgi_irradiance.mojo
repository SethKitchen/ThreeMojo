# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Tests for `renderers.vxgi_irradiance`, three.js r187's `vxgiIrradiance`:
the light of a lamp whose share of the sky can be worked out by hand."""

from core.assets import Assets
from core.object3d import Object3D
from core.scene import Scene
from geometries.box import box
from lights.vxgi_volume import VXGIVolume
from materials.material import BASIC, LAMBERT, Material
from math.vector3 import Vector3
from objects.mesh import Mesh
from render.framebuffer import Color
from renderers.light_mapper import BakePoint
from renderers.vxgi_irradiance import VxgiIrradiance
from std.testing import (
    TestSuite,
    assert_almost_equal,
    assert_equal,
    assert_raises,
    assert_true,
)
from units.si import Length, METER


def slab(
    mut scene: Scene, mut assets: Assets, y: Float32, material: Material
) raises:
    """Add a slab eight meters wide and half a meter thick."""
    var node = Object3D()
    node.set_position(0, y, 0)
    var wide = Length(8.0, METER)
    scene.add_mesh(
        Mesh(
            assets.geometries.add(box(wide, Length(0.5, METER), wide)),
            assets.materials.add(material),
            scene.add(node^),
        )
    )
    scene.update()


def a_lamp_over_a_floor(cones: Int = 8) raises -> VxgiIrradiance:
    """Return the light between a black floor at y = 0 and a lamp of light
    one, green alone, at y = 2."""
    var scene = Scene()
    var assets = Assets()
    slab(scene, assets, -0.25, Material(Color(0, 0, 0), kind=LAMBERT))
    slab(scene, assets, 2.25, Material(Color(0, 255, 0), kind=BASIC))
    var volume = VXGIVolume(32)
    volume.update(scene, assets)
    return VxgiIrradiance(volume^, cones)


def a_point(normal: Vector3, column: Int = 0, sample: Int = 0) -> BakePoint:
    """Return a point at the middle of the floor."""
    return BakePoint(Vector3(0, 0, 0), normal, normal, column, 3, sample)


def test_a_lamp_lights_by_its_share_of_the_sky() raises:
    """A square lamp of half its width twice its height covers 0.831 of the
    cosine-weighted sky, so a light of one gives pi times 0.831."""
    var source = a_lamp_over_a_floor()
    var sum = Vector3(0, 0, 0)
    for sample in range(64):
        source.begin_sample()
        sum = sum + source.irradiance(a_point(Vector3(0, 1, 0), sample=sample))
    assert_equal(sum.x, 0)
    assert_almost_equal(sum.y / 64, 0.831 * 3.14159, atol=0.3)
    # The texel and the sample turn the cones.
    var one = source.irradiance(a_point(Vector3(1, 0, 0))).y
    assert_true(one != source.irradiance(a_point(Vector3(1, 0, 0), 1)).y)
    assert_true(one != source.irradiance(a_point(Vector3(1, 0, 0), 0, 1)).y)


def test_the_floor_and_no_normal_give_no_light() raises:
    var source = a_lamp_over_a_floor(4)
    assert_almost_equal(
        source.irradiance(a_point(Vector3(0, -1, 0))).y, 0, atol=1e-6
    )
    assert_equal(source.irradiance(a_point(Vector3(0, 0, 0))).y, 0)


def test_a_source_needs_an_updated_volume_and_a_cone() raises:
    with assert_raises(contains="needs an update"):
        _ = VxgiIrradiance(VXGIVolume(8))
    with assert_raises(contains="needs a cone"):
        _ = VxgiIrradiance(VXGIVolume(8), 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
