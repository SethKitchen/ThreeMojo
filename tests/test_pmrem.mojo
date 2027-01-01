# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Tests for `render.cube_uv` and `render.pmrem`, three.js's
`PMREMGenerator` and the flat image its copies are packed in.

The layout's arithmetic is checked one function at a time. The generator
is checked by what a PMREM must do: read the source unchanged at roughness
zero, keep a uniform sky uniform at every roughness, and blur a bright
patch wider the rougher the surface. `test_physical_reference` compares
whole surfaces under a PMREM with three.js's own.
"""

from math.vector3 import Vector3
from render.cube_texture import (
    NEGATIVE_X,
    NEGATIVE_Y,
    NEGATIVE_Z,
    POSITIVE_X,
    POSITIVE_Y,
    POSITIVE_Z,
    CubeTexture,
    face_forward,
    validate_cube_uv,
)
from render.cube_uv import (
    cube_uv_coordinate,
    cube_uv_direction,
    cube_uv_face,
    cube_uv_face_uv,
    cube_uv_height,
    cube_uv_lod_max,
    cube_uv_taps,
    cube_uv_width,
    roughness_to_mip,
    sample_cube_uv,
)
from render.pmrem import (
    _ggx_kernel,
    GGX_SAMPLES,
    lod_to_roughness,
    pmrem_from_cube,
    pmrem_from_equirectangular,
    pmrem_from_faces,
    pmrem_lod_max,
)
from render.texture import (
    EQUIRECTANGULAR_REFLECTION_MAPPING,
    BILINEAR,
    CLAMP,
    IGNORED,
    NEAREST,
    REPEAT,
    Texture,
    float_texture,
)
from render.srgb import SRGB
from std.testing import (
    TestSuite,
    assert_almost_equal,
    assert_equal,
    assert_false,
    assert_raises,
    assert_true,
)
from units.si import Angle, RADIAN


def test_a_rough_lobe_leaves_out_what_is_below_the_surface() raises:
    # At roughness one, `1 - share - alpha2 * share` is above zero for the
    # first half of the samples alone.
    assert_equal(_ggx_kernel(1, 8).count, GGX_SAMPLES // 2)
    # A sharp lobe keeps every sample.
    var sharp = _ggx_kernel(0.05, 8)
    assert_equal(sharp.count, GGX_SAMPLES)
    var taps = sharp.taps[0]
    assert_equal(taps.z[0], 1)


def a_colored_cube(size: Int, bright: Int = -1) raises -> CubeTexture:
    """Return a float cube whose face `f` holds red `f + 1`, green one and
    blue zero; or, with `bright`, one face at ten and the rest at zero."""
    var faces = List[Texture]()
    for face in range(6):
        var data = List[Float32]()
        for _ in range(size * size):
            var red = Float32(face + 1)
            var green = Float32(1)
            if bright >= 0:
                red = 10 if face == bright else 0
                green = red
            data.append(red)
            data.append(green)
            data.append(0)
            data.append(1)
        faces.append(
            float_texture(size, size, data^, CLAMP, BILINEAR, False, IGNORED)
        )
    return CubeTexture(faces^)


def a_layout() raises -> Texture:
    """Return a valid layout image for a sharpest copy of sixteen texels,
    54 by 56, whose texels rise along the rows: a stand-in for a PMREM
    where only the layout's shape and its reads matter."""
    var data = List[Float32]()
    for texel in range(54 * 56):
        var level = Float32(texel % 97) / 97
        data.append(level)
        data.append(2 * level)
        data.append(1 - level)
        data.append(1)
    return float_texture(54, 56, data^, CLAMP, BILINEAR, False, IGNORED)


def a_cube_with_a_layout() raises -> CubeTexture:
    """Return `a_colored_cube(16)` holding `a_layout` as its PMREM."""
    var cube = a_colored_cube(16)
    cube.cube_uv = a_layout()
    cube.validate()
    return cube^


# --- the layout ---------------------------------------------------------------


def test_faces_are_three_js_order() raises:
    assert_equal(cube_uv_face(Vector3(2, 1, 1)), 0)
    assert_equal(cube_uv_face(Vector3(0.5, 2, 1)), 1)
    assert_equal(cube_uv_face(Vector3(0.5, 1, 2)), 2)
    assert_equal(cube_uv_face(Vector3(-2, 1, 1)), 3)
    assert_equal(cube_uv_face(Vector3(0.5, -2, 1)), 4)
    assert_equal(cube_uv_face(Vector3(0.5, 1, -2)), 5)
    # x beats z but not y.
    assert_equal(cube_uv_face(Vector3(1, -2, 0.5)), 4)
    # Ties go as three.js's strict comparisons send them: to y.
    assert_equal(cube_uv_face(Vector3(1, 1, 1)), 1)
    assert_equal(cube_uv_face(Vector3(0, 0, 0)), 4)


def test_directions_and_places_are_inverses() raises:
    for face in range(6):
        for place in [(0.25, 0.75), (0.9, 0.1), (0.5, 0.5)]:
            var u = Float32(place[0])
            var v = Float32(place[1])
            var direction = cube_uv_direction(u, v, face)
            assert_equal(cube_uv_face(direction), face)
            var back = cube_uv_face_uv(direction, face)
            assert_almost_equal(back.x, u, atol=1e-6)
            assert_almost_equal(back.y, v, atol=1e-6)


def test_the_zero_vector_lands_in_the_middle() raises:
    for face in range(6):
        var middle = cube_uv_face_uv(Vector3(0, 0, 0), face)
        assert_equal(middle.x, 0.5)
        assert_equal(middle.y, 0.5)


def test_roughness_maps_to_three_js_mips() raises:
    # A sharpest copy of 256 texels has five more: 5 * r * (2 - r).
    assert_equal(roughness_to_mip(0, 8), 0)
    assert_equal(roughness_to_mip(1, 8), 5)
    assert_equal(roughness_to_mip(0.5, 8), 3.75)
    # Held between zero and one.
    assert_equal(roughness_to_mip(-1, 8), 0)
    assert_equal(roughness_to_mip(2, 8), 5)
    # And back.
    for lod in range(6):
        assert_almost_equal(
            roughness_to_mip(lod_to_roughness(lod, 5), 8),
            Float32(lod),
            atol=1e-5,
        )
    assert_equal(lod_to_roughness(5, 5), 1)
    assert_equal(lod_to_roughness(0, 0), 0)


def test_the_sharpest_copy_is_read_from_the_height() raises:
    # Two rows of tiles a copy: 2 * (258 + 130 + 66 + 34 + 18 + 10).
    assert_equal(cube_uv_height(8), 1032)
    assert_equal(cube_uv_height(4), 56)
    assert_equal(cube_uv_height(2), 0)
    assert_equal(cube_uv_width(8), 774)
    assert_equal(cube_uv_lod_max(1032), 8)
    assert_equal(cube_uv_lod_max(1031), 7)
    assert_equal(cube_uv_lod_max(1), 3)
    assert_equal(cube_uv_lod_max(Int.max), 60)


def test_a_coordinate_lies_inside_the_border() raises:
    # Straight down +x in the sharpest copy is the middle of the first
    # tile, past its border.
    var place = cube_uv_coordinate(Vector3(1, 0, 0), 0, 8, 774, 1032)
    assert_almost_equal(place.x, Float32(129.0 / 774), atol=1e-6)
    assert_almost_equal(place.y, Float32(129.0 / 1032), atol=1e-6)
    # -z one copy on: the second row of tiles, the third column, 130
    # texels a tile, above the 516 rows of the sharpest copy.
    var next = cube_uv_coordinate(Vector3(0, 0, -1), 1, 8, 774, 1032)
    assert_almost_equal(next.x, Float32((2 * 130 + 65) / 774.0), atol=1e-6)
    assert_almost_equal(next.y, Float32((516 + 130 + 65) / 1032.0), atol=1e-6)
    # The last copy is the top twenty rows.
    var last = cube_uv_coordinate(Vector3(0, 1, 0), 5, 8, 774, 1032)
    assert_almost_equal(last.x, Float32(15.0 / 774), atol=1e-6)
    assert_almost_equal(last.y, Float32(1017.0 / 1032), atol=1e-6)


def test_taps_split_the_mip() raises:
    # Roughness 0.5 reads three quarters of the way to the second copy of
    # a layout that has two.
    var taps = cube_uv_taps(Vector3(0, 0, 1), 0.5, 54, 56)
    assert_almost_equal(taps.blend, Float32(0.75), atol=1e-6)
    var zero = cube_uv_coordinate(Vector3(0, 0, 1), 0, 4, 54, 56)
    var one = cube_uv_coordinate(Vector3(0, 0, 1), 1, 4, 54, 56)
    assert_equal(taps.near.x, zero.x)
    assert_equal(taps.far.x, one.x)
    # Roughness zero is the sharpest copy, and one the last.
    assert_equal(cube_uv_taps(Vector3(0, 0, 1), 0, 54, 56).blend, 0)
    var rough = cube_uv_taps(Vector3(0, 0, 1), 1, 54, 56)
    assert_equal(rough.blend, 0)
    assert_equal(rough.near.x, one.x)


# --- the generator ------------------------------------------------------------


def test_the_generator_sizes_as_three_js_does() raises:
    assert_equal(pmrem_lod_max(256), 8)
    assert_equal(pmrem_lod_max(300), 8)
    assert_equal(pmrem_lod_max(512), 9)
    # Smaller than 256 reads at 256, unless the caller asks for less.
    assert_equal(pmrem_lod_max(16), 8)
    assert_equal(pmrem_lod_max(2, 16), 4)
    assert_equal(pmrem_lod_max(33, 16), 5)
    # `2 << 62` wraps. The search stops at the last size that fits.
    assert_equal(pmrem_lod_max(2 << 61), 62)
    assert_equal(pmrem_lod_max(Int.max), 62)
    for minimum in [15, 0, -1]:
        with assert_raises(contains="sixteen texels"):
            _ = pmrem_from_cube(a_colored_cube(4), minimum)
        with assert_raises(contains="sixteen texels"):
            _ = pmrem_from_equirectangular(Texture(), minimum)


def test_roughness_zero_reads_the_source() raises:
    var cube = a_colored_cube(16)
    var prefiltered = pmrem_from_cube(cube)
    assert_true(prefiltered.is_prefiltered())
    assert_false(cube.is_prefiltered())
    # Read up to 256 texels a side, as three.js reads a small source.
    assert_equal(prefiltered.cube_uv.width, 774)
    assert_equal(prefiltered.cube_uv.height, 1032)
    validate_cube_uv(prefiltered.cube_uv)
    for face in [
        POSITIVE_X,
        NEGATIVE_X,
        POSITIVE_Y,
        NEGATIVE_Y,
        POSITIVE_Z,
        NEGATIVE_Z,
    ]:
        var direction = face_forward(face)
        var seen = prefiltered.sample_rough(direction, 0)
        assert_almost_equal(seen.r, Float32(face + 1), atol=1e-4)
        assert_almost_equal(seen.g, Float32(1), atol=1e-4)
        assert_equal(seen.a, 1)
        # The faces are the source's, for every other reader.
        assert_equal(prefiltered.sample(direction).r, Float32(face + 1))


def test_a_uniform_sky_stays_uniform_at_every_roughness() raises:
    var faces = List[Texture]()
    for _ in range(6):
        var data = List[Float32]()
        for _ in range(4 * 4):
            data.append(0.5)
            data.append(2)
            data.append(4)
            data.append(1)
        faces.append(float_texture(4, 4, data^))
    var prefiltered = pmrem_from_cube(CubeTexture(faces^))
    # Every copy of a 256 layout, and between two of them.
    for roughness in [Float32(0), 0.1056, 0.2, 0.3675, 0.5528, 0.9, 1]:
        for direction in [Vector3(0.3, 0.9, -0.2), Vector3(-1, 0.1, 0.4)]:
            var seen = prefiltered.sample_rough(direction, roughness)
            assert_almost_equal(seen.r, Float32(0.5), atol=1e-4)
            assert_almost_equal(seen.g, Float32(2), atol=1e-4)
            assert_almost_equal(seen.b, Float32(4), atol=1e-4)


def test_a_bright_face_spreads_with_roughness() raises:
    # Only +y is lit. Looking at the horizon, a mirror sees black and a
    # rough surface sees the sky bleed in, more the rougher it is.
    var prefiltered = pmrem_from_cube(a_colored_cube(32, POSITIVE_Y))
    var horizon = Vector3(1, 0.3, 0)
    var last = Float32(-1)
    for roughness in [Float32(0.05), 0.3, 0.5, 0.7, 1]:
        var seen = prefiltered.sample_rough(horizon, roughness).r
        assert_true(seen > last, "the blur did not widen")
        last = seen
    assert_almost_equal(
        prefiltered.sample_rough(horizon, 0).r, Float32(0), atol=1e-4
    )
    # Straight up keeps most of the light, and loses some to the dark as
    # the lobe widens.
    var up = Vector3(0, 1, 0)
    assert_almost_equal(
        prefiltered.sample_rough(up, 0).r, Float32(10), atol=1e-3
    )
    assert_true(prefiltered.sample_rough(up, 1).r < 10)
    assert_true(prefiltered.sample_rough(up, 1).r > 2)


def test_a_read_crosses_the_edge_of_a_face() raises:
    # Exactly between +x, red one, and +y, red three: the mean of both, as
    # a cube sampler reads it. A tile without its border would show one.
    var prefiltered = pmrem_from_cube(a_colored_cube(16), 16)
    for direction in [Vector3(1, 0.9999, 0), Vector3(0.9999, 1, 0)]:
        assert_almost_equal(
            prefiltered.sample_rough(direction, 0).r, Float32(2), atol=2e-3
        )
    # And in the corner of three faces, their mean: (1 + 3 + 5) / 3.
    assert_almost_equal(
        prefiltered.sample_rough(Vector3(1, 1, 1), 0).r, Float32(3), atol=1e-3
    )
    # A small source is read across its edges too.
    var small = pmrem_from_cube(a_colored_cube(4), 16)
    assert_almost_equal(
        small.sample_rough(Vector3(1, 0.9, 0), 0).r, Float32(1.6), atol=1e-3
    )


def test_an_unfiltered_source_stays_unfiltered() raises:
    var cube = a_colored_cube(4)
    for face in range(6):
        cube.faces[face].mag_filter = NEAREST
    var prefiltered = pmrem_from_cube(cube, 16)
    assert_equal(prefiltered.sample_rough(Vector3(1, 0.8, 0), 0).r, 1)


def test_a_blur_softens_the_source_first() raises:
    # A lit +y seen just below its edge: black in a mirror, and lit once
    # the source is blurred.
    var cube = a_colored_cube(16, POSITIVE_Y)
    var below = Vector3(1, 0.7, 0)
    var sharp = pmrem_from_faces(cube, Angle(0.0, RADIAN), 16)
    var soft = pmrem_from_faces(cube, Angle(0.3, RADIAN), 16)
    assert_almost_equal(sharp.sample_rough(below, 0).r, Float32(0), atol=1e-4)
    assert_true(soft.sample_rough(below, 0).r > 1)
    # No blur is wider than the sphere: past pi, every sigma is the same.
    var widest = pmrem_from_faces(cube, Angle(4.0, RADIAN), 16)
    var wider = pmrem_from_faces(cube, Angle(9.0, RADIAN), 16)
    assert_equal(
        widest.sample_rough(below, 0).r, wider.sample_rough(below, 0).r
    )
    with assert_raises():
        _ = pmrem_from_faces(cube, Angle(-1.0, RADIAN), 16)


def test_a_small_bright_sun_is_not_lost() raises:
    # Stripes two texels of the cube wide: four reads a texel keep half.
    var data = List[Float32](length=512 * 256 * 4, fill=1)
    for y in range(256):
        for x in range(512):
            # Four columns in each eight are lit.
            data[(y * 512 + x) * 4] = 4 if x % 8 < 4 else 0
    var image = float_texture(512, 256, data^)
    image.mapping = EQUIRECTANGULAR_REFLECTION_MAPPING
    var prefiltered = pmrem_from_equirectangular(image, 16)
    assert_equal(prefiltered.size, 128)
    assert_true(prefiltered.has_panorama())
    # A cube that holds a panorama is prefiltered from it the same way.
    var again = pmrem_from_cube(prefiltered, 16)
    assert_equal(again.cube_uv.width, prefiltered.cube_uv.width)
    assert_equal(
        again.sample_rough(Vector3(1, 0.2, 0.3), 0.5).r,
        prefiltered.sample_rough(Vector3(1, 0.2, 0.3), 0.5).r,
    )
    # Half the sky is lit.
    assert_almost_equal(
        prefiltered.sample_rough(Vector3(1, 0, 0), 1).r, Float32(2), atol=0.05
    )


def test_a_cube_without_a_pmrem_reads_down_its_chain() raises:
    var faces = List[Texture]()
    for face in range(6):
        var pixels = List[UInt8]()
        for texel in range(16):
            var bright = UInt8(255) if (texel + face) % 2 == 0 else 0
            pixels.append(bright)
            pixels.append(bright)
            pixels.append(bright)
            pixels.append(255)
        faces.append(Texture(4, 4, pixels^, CLAMP, BILINEAR, SRGB, True))
    var cube = CubeTexture(faces^)
    var direction = Vector3(0.2, 0.1, 1)
    var chained = cube.sample_rough(direction, 1)
    var level = cube.sample_level(direction, Float32(cube.levels() - 1))
    assert_equal(chained.r, level.r)


def test_a_sample_reads_the_layout_directly() raises:
    # Any valid layout proves the dispatch; no blur is needed for it.
    var prefiltered = a_cube_with_a_layout()
    var direct = sample_cube_uv(prefiltered.cube_uv, Vector3(0, 0, 1), 0.45)
    var through = prefiltered.sample_rough(Vector3(0, 0, 1), 0.45)
    assert_true(direct.r > 0)
    assert_equal(direct.r, through.r)
    assert_equal(direct.g, through.g)
    assert_equal(direct.b, through.b)


def test_a_copy_keeps_the_pmrem() raises:
    var prefiltered = a_cube_with_a_layout()
    var copied = CubeTexture(copy=prefiltered)
    assert_true(copied.is_prefiltered())
    assert_equal(copied.cube_uv.width, prefiltered.cube_uv.width)


def test_a_panorama_prefilters_too() raises:
    # A panorama gray at two everywhere: a quarter of 64 is 16.
    var data = List[Float32]()
    for _ in range(64 * 32):
        data.append(2)
        data.append(2)
        data.append(2)
        data.append(1)
    var prefiltered = pmrem_from_equirectangular(
        float_texture(64, 32, data^), 16
    )
    assert_equal(prefiltered.size, 16)
    assert_equal(prefiltered.cube_uv.height, 56)
    for roughness in [Float32(0), 0.5, 1]:
        assert_almost_equal(
            prefiltered.sample_rough(Vector3(0.2, -0.7, 0.1), roughness).g,
            Float32(2),
            atol=1e-4,
        )
    with assert_raises():
        _ = pmrem_from_equirectangular(Texture())


def test_a_source_refused_by_the_cube_is_refused() raises:
    var cube = a_colored_cube(4)
    cube.faces[1].set_wrap(REPEAT)
    with assert_raises():
        _ = pmrem_from_cube(cube)


def test_a_layout_image_is_checked() raises:
    var prefiltered = a_cube_with_a_layout()
    validate_cube_uv(prefiltered.cube_uv)
    # Bytes.
    var bytes = List[UInt8](length=54 * 56 * 4, fill=0)
    with assert_raises():
        validate_cube_uv(Texture(54, 56, bytes^, CLAMP, BILINEAR, SRGB, False))
    # Wrapped, filtered or chained otherwise.
    var wrapped = Texture(copy=prefiltered.cube_uv)
    wrapped.set_wrap(REPEAT)
    with assert_raises():
        validate_cube_uv(wrapped)
    var nearest = Texture(copy=prefiltered.cube_uv)
    nearest.mag_filter = NEAREST
    with assert_raises():
        validate_cube_uv(nearest)
    var chained = Texture(copy=prefiltered.cube_uv)
    chained.levels = 2
    with assert_raises():
        validate_cube_uv(chained)
    # The wrong height or width.
    for size in [(54, 16), (54, 60), (60, 56)]:
        var data = List[Float32](length=size[0] * size[1] * 4, fill=0)
        with assert_raises():
            validate_cube_uv(float_texture(size[0], size[1], data^))
    # A cube with a bad one is refused.
    var edited = CubeTexture(copy=prefiltered)
    edited.cube_uv.mag_filter = NEAREST
    with assert_raises():
        edited.validate()


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
