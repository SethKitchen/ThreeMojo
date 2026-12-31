# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Tests that a physical surface matches three.js r188's own shader.

Each expected color is what `WebGLRenderer` of three.js 0.188 wrote into a
float target, at the center pixel of a tilted plane: the material, the
lights and the camera here are the ones there, and no term of the port's
own arithmetic is in the numbers.
"""

from cameras.perspective_camera import PerspectiveCamera
from core.assets import Assets
from objects.mesh import Mesh
from core.object3d import Object3D
from core.scene import Scene
from geometries.plane import plane
from lights.light import (
    ambient_light,
    directional_light,
    hemisphere_light,
    rect_area_light,
)
from lights.ltc import load_ltc_tables
from materials.material import Material, physical_material
from math.euler import Euler, XYZ
from math.vector3 import Vector3
from render.cube_texture import CubeTexture
from render.cube_texture_store import SCENE_ENVIRONMENT
from render.framebuffer import Color, FloatColor
from render.pmrem import pmrem_from_equirectangular
from render.target import FLOAT_TARGET, RenderTarget
from render.texture import EQUIRECTANGULAR_REFLECTION_MAPPING, float_texture
from renderers.renderer import Renderer
from std.math import max
from std.testing import TestSuite, assert_true
from units.si import Angle, DEGREE, Length, METER, NANOMETER, RADIAN

comptime SIZE = 33
comptime DIRECT = 1
comptime AMBIENT = 2
comptime HEMISPHERE = 4
comptime RECT = 8
# The scene's environment is the reference page's panorama.
comptime SKY = 16


def surface(name: String) raises -> Material:
    """Return the named material of the reference page."""
    var base = Color(hex=0xCC6633)
    if name == "chalk":
        return physical_material(base, roughness=1)
    if name == "glossy":
        return physical_material(base, roughness=0.3)
    if name == "metal":
        return physical_material(base, roughness=0.4, metalness=1)
    if name == "half":
        return physical_material(base, roughness=0.5, metalness=0.5)
    if name == "smooth":
        return physical_material(base, roughness=0)
    if name == "eon":
        return physical_material(base, roughness=0.7, diffuse_roughness=0.8)
    if name == "eonmetal":
        return physical_material(
            base, roughness=0.5, metalness=0.3, diffuse_roughness=0.5
        )
    if name == "retro":
        return physical_material(base, roughness=0.4, retroreflectivity=0.6)
    if name == "coat":
        return physical_material(
            base, roughness=0.8, clearcoat=0.7, clearcoat_roughness=0.2
        )
    if name == "sheen":
        return physical_material(
            base,
            roughness=0.6,
            sheen=1,
            sheen_color=Color(hex=0x4080FF),
            sheen_roughness=0.4,
        )
    if name == "film":
        return physical_material(
            base,
            roughness=0.35,
            iridescence=1,
            iridescence_ior=1.4,
            iridescence_thickness_maximum=Length(380, NANOMETER),
        )
    if name == "filmmetal":
        return physical_material(
            base,
            roughness=0.35,
            metalness=0.7,
            iridescence=0.8,
            iridescence_ior=1.6,
            iridescence_thickness_maximum=Length(300, NANOMETER),
        )
    # The white metals of the environment, by their roughness.
    if name == "m0":
        return physical_material(Color(255, 255, 255), roughness=0, metalness=1)
    if name == "m2":
        return physical_material(
            Color(255, 255, 255), roughness=0.2, metalness=1
        )
    if name == "m4":
        return physical_material(
            Color(255, 255, 255), roughness=0.4, metalness=1
        )
    if name == "m6":
        return physical_material(
            Color(255, 255, 255), roughness=0.6, metalness=1
        )
    if name == "m8":
        return physical_material(
            Color(255, 255, 255), roughness=0.8, metalness=1
        )
    if name == "m10":
        return physical_material(Color(255, 255, 255), roughness=1, metalness=1)
    if name == "aniso":
        return physical_material(
            base,
            roughness=0.4,
            anisotropy=0.8,
            anisotropy_rotation=Angle(0.5, RADIAN),
        )
    return physical_material(
        base,
        roughness=0.4,
        specular_intensity=0.5,
        specular_color=Color(hex=0xFF8040),
    )


def the_sky() raises -> CubeTexture:
    """Return the reference page's panorama, prefiltered: two ramps, a
    checker, and one small bright sun."""
    var data = List[Float32]()
    for row in range(32):
        # three.js holds the bottom row first.
        var y = 31 - row
        for x in range(64):
            if 40 <= x < 44 and 20 <= y < 24:
                data.append(20)
                data.append(18)
                data.append(15)
            else:
                data.append(Float32(x) / 64)
                data.append(Float32(y) / 32)
                data.append(Float32((x // 4 + y // 4) % 2))
            data.append(1)
    var panorama = float_texture(64, 32, data^)
    panorama.mapping = EQUIRECTANGULAR_REFLECTION_MAPPING
    return pmrem_from_equirectangular(panorama)


def shown(
    name: String, lit: Int, sky: Optional[CubeTexture]
) raises -> FloatColor:
    """Return the light at the middle of the tilted plane.

    Args:
        name: The material's name on the reference page.
        lit: Which lights shine, the sum of their flags.
        sky: The scene's environment under `SKY`.
    """
    var assets = Assets()
    var shape = assets.geometries.add(plane(Length(2, METER), Length(2, METER)))
    var scene = Scene()
    var tilted = Object3D()
    tilted.set_rotation(
        Euler(Angle(-0.5, RADIAN), Angle(0.4, RADIAN), Angle(0, RADIAN), XYZ)
    )
    var node = scene.add(tilted^)
    var material = surface(name)
    # three.js's materials all reflect the scene's environment.
    if lit & SKY:
        material.env_map = SCENE_ENVIRONMENT
    scene.meshes.append(Mesh(shape, assets.materials.add(material^), node))
    if lit & SKY:
        scene.environment = assets.cube_textures.add(
            CubeTexture(copy=sky.value())
        )
    if lit & DIRECT:
        var sun = Object3D()
        sun.set_position(1, 2, 3)
        var held = scene.add(sun^)
        scene.add_light(directional_light(Color(hex=0xFFEEDD), held, 2))
    if lit & AMBIENT:
        scene.add_light(ambient_light(Color(hex=0x8080C0), 1))
    if lit & HEMISPHERE:
        var sky = Object3D()
        sky.set_position(0, 1, 0)
        var held = scene.add(sky^)
        scene.add_light(
            hemisphere_light(
                Color(hex=0x8090FF), Color(hex=0x402010), held, 1.5
            )
        )
    if lit & RECT:
        var panel = Object3D()
        panel.set_position(0.3, 1.2, 1.4)
        panel.look_at(Vector3(0, 0, 0), camera=True)
        var held = scene.add(panel^)
        scene.add_light(
            rect_area_light(
                Color(hex=0xFFEEDD),
                held,
                4,
                Length(1.5, METER),
                Length(1, METER),
            )
        )
    scene.update()
    var camera = PerspectiveCamera(
        Angle(50, DEGREE), 1, Length(0.1, METER), Length(10, METER)
    )
    camera.place(Vector3(0, 0, 3), Vector3(0, 0, 0))
    var renderer = Renderer(SIZE, SIZE)
    if lit & RECT:
        renderer.set_ltc_tables(load_ltc_tables())
    var target = RenderTarget(SIZE, SIZE, Color(0, 0, 0), FLOAT_TARGET)
    renderer.render_into(target, scene, assets, camera)
    return target.light_at((SIZE // 2) * SIZE + SIZE // 2)


struct Check(Movable):
    """Compares a list of materials under one set of lights, and reports
    every one that is wrong at once."""

    var lit: Int
    var sky: Optional[CubeTexture]
    # How far off a color can be, as a share of its brightest channel.
    var near: Float32
    var wrong: String

    def __init__(
        out self,
        lit: Int,
        var sky: Optional[CubeTexture] = None,
        near: Float32 = 1e-4,
    ):
        """Start with nothing wrong."""
        self.lit = lit
        self.sky = sky^
        self.near = near
        self.wrong = String()

    def like(
        mut self, name: String, red: Float32, green: Float32, blue: Float32
    ) raises:
        """Compare one material's color."""
        var seen = shown(name, self.lit, self.sky)
        var off = max(
            max(abs(seen.r - red), abs(seen.g - green)), abs(seen.b - blue)
        )
        if off > max(max(red, green), blue) * self.near:
            self.wrong += String(
                "\n",
                name,
                " shows ",
                seen.r,
                " ",
                seen.g,
                " ",
                seen.b,
                ", three.js ",
                red,
                " ",
                green,
                " ",
                blue,
            )


def test_a_physical_surface_under_a_directional_light_matches_three_js() raises:
    var check = Check(DIRECT)
    check.like("chalk", 0.3720807, 0.07501564, 0.01988830)
    check.like("glossy", 0.3697008, 0.07298085, 0.01816750)
    check.like("metal", 0.1916104, 0.03539213, 0.007478090)
    check.like("half", 0.3405237, 0.06976160, 0.01990066)
    check.like("smooth", 0.3645648, 0.06858962, 0.01445390)
    check.like("eon", 0.3622348, 0.07342792, 0.02517642)
    check.like("eonmetal", 0.3475043, 0.07073944, 0.02205425)
    check.like("retro", 0.3773941, 0.07955940, 0.02373105)
    check.like("coat", 0.3686360, 0.07914271, 0.02464545)
    check.like("sheen", 0.3703728, 0.08321277, 0.02885443)
    check.like("film", 0.3664440, 0.07499000, 0.02036394)
    check.like("filmmetal", 0.1695091, 0.03115743, 0.01025974)
    check.like("aniso", 0.4070664, 0.1049281, 0.04518488)
    check.like("dim", 0.3784513, 0.07233025, 0.01530522)
    assert_true(check.wrong.byte_length() == 0, check.wrong)


def test_a_physical_surface_under_an_ambient_light_matches_three_js() raises:
    var check = Check(AMBIENT)
    check.like("chalk", 0.04193925, 0.01011429, 0.008236109)
    check.like("glossy", 0.04258582, 0.01152950, 0.01208953)
    check.like("metal", 0.04085059, 0.008883788, 0.005535087)
    check.like("half", 0.04115434, 0.009894231, 0.008451818)
    check.like("smooth", 0.04258681, 0.01153166, 0.01209540)
    check.like("eon", 0.03933637, 0.009560077, 0.009455265)
    check.like("eonmetal", 0.04035832, 0.009867637, 0.009316694)
    check.like("retro", 0.04256781, 0.01149008, 0.01198219)
    check.like("coat", 0.04287192, 0.01222382, 0.01399616)
    check.like("sheen", 0.04088586, 0.01130745, 0.01726501)
    check.like("film", 0.04174555, 0.01123042, 0.01178996)
    check.like("filmmetal", 0.03061114, 0.006542838, 0.008060291)
    check.like("aniso", 0.04256781, 0.01149008, 0.01198219)
    check.like("dim", 0.04202812, 0.009411949, 0.005811511)
    assert_true(check.wrong.byte_length() == 0, check.wrong)


def test_a_physical_surface_under_a_hemisphere_light_matches_three_js() raises:
    var check = Check(HEMISPHERE)
    check.like("chalk", 0.04951594, 0.01441214, 0.01692729)
    check.like("glossy", 0.05114274, 0.01781596, 0.03006567)
    check.like("metal", 0.06045035, 0.01692848, 0.01547421)
    check.like("half", 0.05448030, 0.01655589, 0.02134743)
    check.like("smooth", 0.05116514, 0.01785317, 0.03020614)
    check.like("eon", 0.04687046, 0.01430950, 0.02201764)
    check.like("eonmetal", 0.05147110, 0.01599627, 0.02326924)
    check.like("retro", 0.05020735, 0.01629105, 0.02431990)
    check.like("coat", 0.05149725, 0.01883219, 0.03408538)
    check.like("sheen", 0.04883254, 0.01701253, 0.03887053)
    check.like("film", 0.04948553, 0.01719588, 0.02912448)
    check.like("filmmetal", 0.04198123, 0.01127635, 0.02146811)
    check.like("aniso", 0.05095395, 0.01749062, 0.02883249)
    check.like("dim", 0.05002772, 0.01356792, 0.01214092)
    assert_true(check.wrong.byte_length() == 0, check.wrong)


def test_a_physical_surface_under_a_rectangle_of_light_matches_three_js() raises:
    var check = Check(RECT)
    check.like("chalk", 0.2796559, 0.05615468, 0.01471534)
    check.like("glossy", 0.2832139, 0.05919677, 0.01728799)
    check.like("metal", 0.2292723, 0.04342416, 0.009385748)
    check.like("half", 0.2760901, 0.05811090, 0.01726628)
    check.like("smooth", 0.2743527, 0.05162055, 0.01088089)
    check.like("eon", 0.2886809, 0.06387106, 0.02124096)
    check.like("eonmetal", 0.2825281, 0.06161336, 0.01986961)
    check.like("retro", 0.2899390, 0.06494670, 0.02215063)
    check.like("coat", 0.2787389, 0.06069285, 0.01950663)
    check.like("sheen", 0.2912728, 0.06608705, 0.02311500)
    check.like("film", 0.2869337, 0.06237720, 0.01997763)
    check.like("filmmetal", 0.2163214, 0.04334778, 0.01129109)
    check.like("aniso", 0.2899390, 0.06494670, 0.02215063)
    check.like("dim", 0.2821421, 0.05319880, 0.01131356)
    assert_true(check.wrong.byte_length() == 0, check.wrong)


def test_a_physical_surface_under_three_lights_at_once_matches_three_js() raises:
    var check = Check(DIRECT | AMBIENT | HEMISPHERE)
    check.like("chalk", 0.4635359, 0.09954208, 0.04505170)
    check.like("glossy", 0.4634294, 0.1023263, 0.06032270)
    check.like("metal", 0.2929114, 0.06120440, 0.02848739)
    check.like("half", 0.4361584, 0.09621173, 0.04969991)
    check.like("smooth", 0.4583168, 0.09797444, 0.05675544)
    check.like("eon", 0.4484417, 0.09729750, 0.05664933)
    check.like("eonmetal", 0.4393336, 0.09660335, 0.05464018)
    check.like("retro", 0.4701692, 0.1073405, 0.06003314)
    check.like("coat", 0.4630051, 0.1101987, 0.07272699)
    check.like("sheen", 0.4600911, 0.1115327, 0.08498996)
    check.like("film", 0.4576750, 0.1034163, 0.06127838)
    check.like("filmmetal", 0.2421014, 0.04897663, 0.03978814)
    check.like("aniso", 0.5005882, 0.1339088, 0.08599956)
    check.like("dim", 0.4705072, 0.09531012, 0.03325766)
    assert_true(check.wrong.byte_length() == 0, check.wrong)


def test_a_physical_surface_under_an_environment_matches_three_js() raises:
    var check = Check(SKY, the_sky(), 0.01)
    check.like("chalk", 0.8675293, 0.1874631, 0.05153383)
    check.like("glossy", 0.8728040, 0.2153373, 0.07252517)
    check.like("metal", 0.9846716, 0.2190877, 0.04226941)
    check.like("half", 0.9935329, 0.2320756, 0.06652864)
    check.like("smooth", 0.8467047, 0.1924201, 0.05737965)
    check.like("eon", 0.8249021, 0.1915035, 0.06888878)
    check.like("eonmetal", 0.9271019, 0.2212449, 0.07243524)
    check.like("retro", 0.8723070, 0.2047464, 0.06864392)
    check.like("coat", 0.8740210, 0.2241323, 0.08189013)
    check.like("sheen", 0.8622969, 0.2300859, 0.1220135)
    check.like("film", 0.8641561, 0.2179173, 0.07804935)
    check.like("filmmetal", 0.6518635, 0.1372554, 0.05472047)
    check.like("aniso", 0.8672049, 0.1988292, 0.06378544)
    check.like("dim", 0.8740177, 0.1764416, 0.03672966)
    check.like("m0", 0.5725641, 0.7448907, 0.5959082)
    check.like("m2", 0.7685397, 0.9166918, 0.6678836)
    check.like("m4", 1.656214, 1.694506, 1.281319)
    check.like("m6", 1.926346, 1.899068, 1.476432)
    check.like("m8", 1.658393, 1.594985, 1.264433)
    check.like("m10", 1.421303, 1.273514, 1.049847)
    assert_true(check.wrong.byte_length() == 0, check.wrong)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
