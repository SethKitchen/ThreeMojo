# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Tests for the renderer's output color space, three.js's
`outputColorSpace`: the encoding of each space, and the images it gives.

`assets/output_color_space/three_output.mjs` makes the reference with
three.js r187: the shader's matrix for each space, whether it applies
sRGB's curve, and the bytes a few linear colors come out as. r187 fixed
the order of the matrix, so a wide gamut output's bytes are not those of
three.js 0.180.
"""

from cameras.perspective_camera import PerspectiveCamera
from core.assets import Assets
from core.object3d import Object3D
from core.scene import Scene
from geometries.plane import plane
from loaders.json import parse_json
from materials.material import BASIC, Material, normal_material
from math.vector3 import Vector3
from objects.mesh import Mesh
from render.color_spaces import (
    ColorSpaceId,
    DISPLAY_P3_COLOR_SPACE,
    EXTENDED_SRGB_COLOR_SPACE,
    LINEAR_DISPLAY_P3_COLOR_SPACE,
    LINEAR_REC2020_COLOR_SPACE,
    LINEAR_SRGB_COLOR_SPACE,
    NO_COLOR_SPACE,
    OutputEncoding,
    SRGB_COLOR_SPACE,
    output_encoding,
    output_from,
)
from render.fragment_flags import dither_output
from render.framebuffer import Color, FloatColor
from render.target import RenderTarget
from renderers.renderer import Renderer
from std.pathlib import Path
from std.testing import (
    TestSuite,
    assert_almost_equal,
    assert_equal,
    assert_false,
    assert_raises,
    assert_true,
)
from units.si import Angle, DEGREE, Length, METER


def _spaces() -> List[ColorSpaceId]:
    """Return the spaces in the reference's order."""
    return [
        SRGB_COLOR_SPACE,
        LINEAR_SRGB_COLOR_SPACE,
        DISPLAY_P3_COLOR_SPACE,
        LINEAR_DISPLAY_P3_COLOR_SPACE,
        LINEAR_REC2020_COLOR_SPACE,
        EXTENDED_SRGB_COLOR_SPACE,
    ]


def test_each_space_encodes_as_three_js_shader_does() raises:
    var doc = parse_json(
        Path("assets/output_color_space/output.json").read_text()
    )
    var colors = doc.get(doc.root(), "colors")
    var entries = doc.get(doc.root(), "spaces")
    var spaces = _spaces()
    assert_equal(doc.length(entries), len(spaces))
    for at in range(len(spaces)):
        var entry = doc.at(entries, at)
        var encoding = output_encoding(spaces[at])
        var elements = doc.get(entry, "elements")
        for k in range(9):
            assert_almost_equal(
                Float64(encoding.elements[k]),
                doc.number(doc.at(elements, k)),
                atol=1e-6,
            )
        assert_equal(encoding.srgb, doc.boolean(doc.get(entry, "srgb")))
        var bytes = doc.get(entry, "bytes")
        for c in range(doc.length(colors)):
            var rgb = doc.at(colors, c)
            var light = FloatColor(
                Float32(doc.number(doc.at(rgb, 0))),
                Float32(doc.number(doc.at(rgb, 1))),
                Float32(doc.number(doc.at(rgb, 2))),
                1,
            )
            var shown = encoding.encode(light)
            var want = doc.at(bytes, c)
            # three.js's curve raises to 0.41666 rather than 1 / 2.4, so
            # a byte can round the other way.
            assert_true(abs(Int(shown.r) - doc.integer(doc.at(want, 0))) <= 1)
            assert_true(abs(Int(shown.g) - doc.integer(doc.at(want, 1))) <= 1)
            assert_true(abs(Int(shown.b) - doc.integer(doc.at(want, 2))) <= 1)
            assert_equal(Int(shown.a), 255)


def test_the_default_output_is_srgb_and_skips_the_matrix() raises:
    var default = OutputEncoding()
    var srgb = output_encoding(SRGB_COLOR_SPACE)
    assert_true(default.srgb and srgb.srgb)
    assert_true(default.identity and srgb.identity)
    assert_false(output_encoding(DISPLAY_P3_COLOR_SPACE).identity)
    var flat = output_encoding(DISPLAY_P3_COLOR_SPACE).flatten()
    assert_equal(len(flat), 11)
    assert_equal(flat[9], Float32(1))
    assert_equal(flat[10], Float32(0))
    # The device reads the floats back as the encoding they came from.
    var back = output_from(
        flat.unsafe_ptr().unsafe_origin_cast[MutAnyOrigin](), 0
    )
    var p3 = output_encoding(DISPLAY_P3_COLOR_SPACE)
    assert_true(back.srgb and not back.identity)
    for at in range(9):
        assert_equal(back.elements[at], p3.elements[at])


def test_packed_output_preserves_every_matrix_and_flag_at_an_offset() raises:
    var light = FloatColor(0.18, 0.43, 0.72, 0.6)
    for space in _spaces():
        var encoding = output_encoding(space)
        var flat = List[Float32](length=7, fill=-123)
        flat.extend(encoding.flatten())
        var back = output_from(
            flat.unsafe_ptr().unsafe_origin_cast[MutAnyOrigin](), 7
        )
        assert_equal(back.srgb, encoding.srgb)
        assert_equal(back.identity, encoding.identity)
        for at in range(16):
            assert_equal(back.elements[at], encoding.elements[at])
        var actual = back.encode(light)
        var expected = encoding.encode(light)
        assert_equal(actual.r, expected.r)
        assert_equal(actual.g, expected.g)
        assert_equal(actual.b, expected.b)
        assert_equal(actual.a, expected.a)


def test_what_is_not_an_output_space_is_refused() raises:
    with assert_raises(contains="NO_COLOR_SPACE"):
        _ = output_encoding(NO_COLOR_SPACE)
    with assert_raises(contains="Not a color space"):
        _ = output_encoding(ColorSpaceId(40))
    var renderer = Renderer(4, 4)
    with assert_raises():
        renderer.set_output_color_space(NO_COLOR_SPACE)
    assert_true(renderer.output_color_space == SRGB_COLOR_SPACE)


def _sheet(material: Material) raises -> Tuple[Scene, Assets]:
    """Return a scene of one sheet filling the view."""
    var scene = Scene()
    var assets = Assets()
    var sheet = assets.geometries.add(plane(Length(4, METER), Length(4, METER)))
    var paint = assets.materials.add(material)
    scene.add_mesh(Mesh(sheet, paint, scene.add(Object3D())))
    scene.update()
    return (scene^, assets^)


def _center(scene: Scene, assets: Assets, space: ColorSpaceId) raises -> Color:
    """Return the middle pixel of the scene, written out in `space`."""
    var camera = PerspectiveCamera(
        Angle(60, DEGREE), 1, Length(0.1, METER), Length(10, METER)
    )
    camera.place(Vector3(0, 0, 2), Vector3(0, 0, 0))
    var renderer = Renderer(8, 8)
    renderer.set_output_color_space(space)
    var image = renderer.render(scene, assets, camera)
    return image.get_pixel(4, 4)


def test_a_linear_output_writes_the_light_itself() raises:
    var made = _sheet(Material(Color(128, 64, 200), kind=BASIC))
    var srgb = _center(made[0], made[1], SRGB_COLOR_SPACE)
    var linear = _center(made[0], made[1], LINEAR_SRGB_COLOR_SPACE)
    # The sheet's color, as sRGB bytes, and as the light they stand for.
    assert_equal(Int(srgb.r), 128)
    var want = FloatColor(srgb=Color(128, 64, 200)).quantize()
    assert_equal(Int(linear.r), Int(want.r))
    assert_equal(Int(linear.g), Int(want.g))
    assert_equal(Int(linear.b), Int(want.b))
    # Display P3 carries the light through three.js's matrix first.
    var p3 = _center(made[0], made[1], DISPLAY_P3_COLOR_SPACE)
    var through = output_encoding(DISPLAY_P3_COLOR_SPACE).encode(
        FloatColor(srgb=Color(128, 64, 200))
    )
    assert_equal(Int(p3.r), Int(through.r))
    assert_equal(Int(p3.g), Int(through.g))
    assert_equal(Int(p3.b), Int(through.b))


def test_data_is_written_as_it_is_in_any_space() raises:
    # A normal material's pixels are data, which three.js writes without
    # `linearToOutputTexel`, so every space shows the same bytes.
    var made = _sheet(normal_material())
    var srgb = _center(made[0], made[1], SRGB_COLOR_SPACE)
    for space in [LINEAR_SRGB_COLOR_SPACE, DISPLAY_P3_COLOR_SPACE]:
        var other = _center(made[0], made[1], space)
        assert_equal(Int(other.r), Int(srgb.r))
        assert_equal(Int(other.g), Int(srgb.g))
        assert_equal(Int(other.b), Int(srgb.b))


def test_the_output_noise_is_three_js_s() raises:
    # `fract( dot( ( 171, 231 ), fragCoord ) / ( 103, 71, 97 ) ) - 0.5`,
    # over 255, worked out in Node from r188's `dither`.
    var places: List[Tuple[Int, Int]] = [(0, 0), (1, 0), (7, 3), (31, 20)]
    var want: List[Vector3] = [
        Vector3(0.00177042, 0.00129798, -0.00167778),
        Vector3(0.00043785, -0.00102182, 0.00131393),
        Vector3(-0.00078051, -0.00019332, 0.00022236),
        Vector3(-0.00089473, 0.00024855, -0.00058621),
    ]
    for at in range(4):
        var x = places[at][0]
        var y = places[at][1]
        var seen = dither_output(FloatColor(0.5, 0.5, 0.5, 1), x, y)
        assert_almost_equal(seen.r - 0.5, want[at].x, atol=2e-6)
        assert_almost_equal(seen.g - 0.5, want[at].y, atol=2e-6)
        assert_almost_equal(seen.b - 0.5, want[at].z, atol=2e-6)
        # Straight color takes twice the noise at half the alpha, as the
        # premultiplied color takes it once.
        seen = dither_output(FloatColor(0.5, 0.5, 0.5, 0.5), x, y)
        assert_almost_equal(seen.r - 0.5, want[at].x * 2, atol=2e-6)
        assert_equal(seen.a, 0.5)
    # The premultiplied color stays at or below its alpha, and a pixel of
    # no alpha keeps its color.
    assert_equal(dither_output(FloatColor(1, 1, 1, 0.5), 0, 0).r, 1)
    assert_equal(dither_output(FloatColor(0.25, 0, 0, 0), 0, 0).r, 0.25)


def test_dithering_keeps_a_level_between_two_bytes() raises:
    # A level of 100.4 bytes is 100 everywhere without the noise. With it,
    # four pixels in ten are 101, so the eye sees the level.
    var linear = output_encoding(LINEAR_SRGB_COLOR_SPACE)
    var level = Float32(100.4 / 255)
    var target = RenderTarget(64, 64, Color(0, 0, 0))
    for slot in range(64 * 64):
        target.colors[slot] = FloatColor(level, level, level, 1)
    var flat = target.resolve(output=linear)
    var noisy = target.resolve(output=linear, dithering=True)
    var bands = target.resolve(3, output=linear, dithering=True)
    var total = 0
    for slot in range(64 * 64):
        var x = slot % 64
        var y = slot // 64
        assert_equal(flat.get_pixel(x, y).g, 100)
        var byte = noisy.get_pixel(x, y).g
        assert_true(byte == 100 or byte == 101)
        assert_equal(bands.get_pixel(x, y).g, byte)
        total += Int(byte)
    assert_almost_equal(Float64(total) / 4096, 100.4, atol=0.05)
    # An sRGB output takes the noise after the curve, and so does a data
    # pixel, which always goes through the curve.
    var encoded = OutputEncoding().texel(FloatColor(level, level, level, 1))
    target.data[9] = True
    var data = target.resolve(output=linear, dithering=True).get_pixel(9, 0)
    var light = target.resolve(dithering=True).get_pixel(9, 0)
    var shown = dither_output(encoded, 9, 0).quantize()
    assert_equal(data.r, shown.r)
    assert_equal(light.b, shown.b)


def test_a_renderer_dithers_its_image_when_asked() raises:
    var renderer = Renderer(32, 32)
    # sRGB 95 is 29.18 bytes of light, so 18 pixels in a hundred take 30.
    renderer.set_background(Color(95, 95, 95))
    renderer.set_output_color_space(LINEAR_SRGB_COLOR_SPACE)
    var camera = PerspectiveCamera(
        Angle(50.0, DEGREE), 1, Length(0.1, METER), Length(10.0, METER)
    )
    var scene = Scene()
    var assets = Assets()
    assert_false(renderer.dithering)
    for antialias in range(2):
        renderer.antialias = antialias == 1
        renderer.dithering = False
        var flat = renderer.render(scene, assets, camera)
        renderer.dithering = True
        var noisy = renderer.render(scene, assets, camera)
        var other = 0
        for slot in range(32 * 32):
            var x = slot % 32
            var y = slot // 32
            assert_equal(flat.get_pixel(x, y).r, 29)
            if noisy.get_pixel(x, y).r == 30:
                other += 1
        assert_true(other > 140 and other < 230)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
