# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Tests for the blurred background.

The colors come from three.js 0.188's `WebGLRenderer`, run in a browser: a
panorama as `Scene.background`, and the middle pixel of a camera that looks
in each direction, for six values of `Scene.backgroundBlurriness`.
"""

from math.vector3 import Vector3
from render.background_blur import (
    background_blur_sigma,
    background_blur_size,
    blur_background,
)
from render.cube_texture import (
    CubeTexture,
    cube_of_panorama,
    validate_cube_blur,
)
from render.framebuffer import FloatColor
from render.texture import (
    BILINEAR,
    CLAMP,
    EQUIRECTANGULAR_REFLECTION_MAPPING,
    IGNORED,
    NEAREST,
    Texture,
    data_texture,
    float_texture,
)
from std.testing import (
    TestSuite,
    assert_almost_equal,
    assert_equal,
    assert_false,
    assert_raises,
    assert_true,
)


def the_sky() raises -> CubeTexture:
    """Return the reference page's panorama: two ramps, a checker, and one
    small bright sun."""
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
    return cube_of_panorama(panorama)


struct Check(Movable):
    """Compares a blurred sky with three.js, and reports every color that
    is wrong at once."""

    var sky: CubeTexture
    var seen: CubeTexture
    var blurriness: Float32
    var wrong: String

    def __init__(out self) raises:
        """Start with nothing wrong."""
        self.sky = the_sky()
        self.seen = the_sky()
        self.blurriness = 0
        self.wrong = String()

    def at(mut self, blurriness: Float32) raises:
        """Blur the sky."""
        self.blurriness = blurriness
        self.seen = blur_background(self.sky, blurriness)

    def like(
        mut self,
        direction: Vector3,
        red: Float32,
        green: Float32,
        blue: Float32,
    ):
        """Compare one direction's color, to a two hundredth."""
        var color = self.seen.sample_blurred(direction, self.blurriness)
        var off = max(
            max(abs(color.r - red), abs(color.g - green)),
            abs(color.b - blue),
        )
        if off > 0.005:
            self.wrong += String(
                "\n",
                self.blurriness,
                " at ",
                direction.x,
                " ",
                direction.y,
                " ",
                direction.z,
                " shows ",
                color.r,
                " ",
                color.g,
                " ",
                color.b,
                ", three.js ",
                red,
                " ",
                green,
                " ",
                blue,
            )


def test_a_blurred_panorama_matches_three_js() raises:
    var check = Check()
    check.at(0.05)
    check.like(Vector3(0, 0, -1), 0.2421875, 0.4843750, 0.4998779)
    check.like(Vector3(1, 0.9, 0.1), 0.5080968, 0.7167865, 0.9936409)
    check.like(Vector3(-0.8, 0.6, 0.79), 0.8682346, 0.6403672, 0.5663785)
    check.like(Vector3(0.1, -1, 0.2), 0.6683421, 0.05438789, 0.04493993)
    check.at(0.2)
    check.like(Vector3(0, 0, -1), 0.2421849, 0.4843699, 0.4999900)
    check.like(Vector3(1, 0.9, 0.1), 0.5080753, 0.7166563, 0.9125103)
    check.like(Vector3(-0.8, 0.6, 0.79), 0.8681700, 0.6403816, 0.5589720)
    check.like(Vector3(0.1, -1, 0.2), 0.6686013, 0.05488031, 0.2987239)
    check.at(0.35)
    check.like(Vector3(0, 0, -1), 0.2421875, 0.4843750, 0.4999903)
    check.like(Vector3(1, 0.9, 0.1), 0.5083184, 0.7160566, 0.7010171)
    check.like(Vector3(-0.8, 0.6, 0.79), 0.8683349, 0.6400667, 0.5259826)
    check.like(Vector3(0.1, -1, 0.2), 0.6684167, 0.05788781, 0.4845652)
    check.at(0.5)
    check.like(Vector3(0, 0, -1), 0.2421875, 0.4843752, 0.4999998)
    check.like(Vector3(1, 0.9, 0.1), 0.5245258, 0.7269146, 0.5426894)
    check.like(Vector3(-0.8, 0.6, 0.79), 0.8682465, 0.6378444, 0.5029309)
    check.like(Vector3(0.1, -1, 0.2), 0.6399759, 0.07925086, 0.5004693)
    check.at(0.75)
    check.like(Vector3(0, 0, -1), 0.3108263, 0.4985785, 0.5114388)
    check.like(Vector3(1, 0.9, 0.1), 0.9928876, 1.056430, 0.8534800)
    check.like(Vector3(-0.8, 0.6, 0.79), 0.9123430, 0.8198432, 0.6945181)
    check.like(Vector3(0.1, -1, 0.2), 0.5832788, 0.3323110, 0.5373859)
    check.at(1.0)
    check.like(Vector3(0, 0, -1), 0.6594543, 0.6464994, 0.6311086)
    check.like(Vector3(1, 0.9, 0.1), 0.7048242, 0.6829733, 0.6529499)
    check.like(Vector3(-0.8, 0.6, 0.79), 0.7058542, 0.6751525, 0.6487850)
    check.like(Vector3(0.1, -1, 0.2), 0.6860006, 0.6413341, 0.6380941)
    assert_true(check.wrong.byte_length() == 0, check.wrong)


def test_a_blur_doubles_at_every_ninth() raises:
    assert_equal(background_blur_sigma(0), 0)
    assert_almost_equal(background_blur_sigma(1.0 / 18), 0.5 / 64, atol=1e-7)
    assert_almost_equal(background_blur_sigma(1.0 / 9), 1.0 / 64, atol=1e-7)
    assert_almost_equal(background_blur_sigma(2.0 / 9), 2.0 / 64, atol=1e-7)
    assert_almost_equal(background_blur_sigma(1), 4, atol=1e-6)
    # The image shrinks as the blur widens.
    assert_equal(background_blur_size(0.001), 256)
    assert_equal(background_blur_size(6.0 / 256), 256)
    assert_equal(background_blur_size(0.024), 128)
    assert_equal(background_blur_size(6.0 / 32), 32)
    assert_equal(background_blur_size(4), 16)


def one_face_lit(size: Int) raises -> CubeTexture:
    """Return six dark faces, the one toward +x white."""
    var faces = List[Texture]()
    for face in range(6):
        var level = Float32(1 if face == 0 else 0)
        faces.append(
            data_texture(
                size,
                size,
                List[Float32](length=size * size * 3, fill=level),
                3,
                CLAMP,
                NEAREST,
                alpha=IGNORED,
            )
        )
    return CubeTexture(faces^)


def test_a_blurred_cube_reads_across_its_edges() raises:
    var cube = one_face_lit(4)
    var blurred = blur_background(cube, 0.5)
    assert_true(blurred.is_blurred_for(0.5))
    assert_false(blurred.is_blurred_for(0.4))
    assert_false(cube.is_blurred_for(0.5))
    # Lit ahead, dark behind, and half lit on the edge between two faces.
    var ahead = blurred.sample_blurred(Vector3(1, 0, 0), 0.5)
    assert_almost_equal(ahead.r, 1, atol=0.01)
    assert_equal(ahead.a, 1)
    assert_almost_equal(
        blurred.sample_blurred(Vector3(-1, 0, 0), 0.5).r, 0, atol=0.01
    )
    for edge in [
        Vector3(1, 1, 0),
        Vector3(1, -1, 0),
        Vector3(1, 0, 1),
        Vector3(1, 0, -1),
    ]:
        assert_almost_equal(blurred.sample_blurred(edge, 0.5).g, 0.5, atol=0.02)
    # Another blurriness than the image is for reads the faces.
    assert_equal(blurred.sample_blurred(Vector3(1, 0.9, 0), 0.4).r, 1)
    # A copy keeps the blur.
    var again = CubeTexture(copy=blurred)
    assert_true(again.is_blurred_for(0.5))


def test_what_a_blur_refuses() raises:
    var cube = one_face_lit(1)
    for wrong in [Float32(0), Float32(-0.5), Float32(1.5)]:
        with assert_raises(contains="above zero and at most one"):
            _ = blur_background(cube, wrong)
    with assert_raises(contains="finite"):
        _ = blur_background(cube, Float32(0) / Float32(0))
    var image = float_texture(
        9,
        6,
        List[Float32](length=9 * 6 * 4, fill=0),
        CLAMP,
        BILINEAR,
        False,
        IGNORED,
    )
    validate_cube_blur(image)
    image.flip_y = False
    with assert_raises(contains="from the bottom"):
        validate_cube_blur(image)
    with assert_raises(contains="holds floats"):
        validate_cube_blur(
            data_texture(9, 6, List[Float32](length=162, fill=0), 3)
        )
    for shape in [(6, 4), (12, 6)]:
        with assert_raises(contains="three tiles wide"):
            validate_cube_blur(
                float_texture(
                    shape[0],
                    shape[1],
                    List[Float32](length=shape[0] * shape[1] * 4, fill=0),
                )
            )
    cube.blurred = image^
    with assert_raises(contains="from the bottom"):
        cube.validate()


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
