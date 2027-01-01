# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Tests for three.js's `MaterialXLoader`: standard surfaces with values
and graphs, unlit node graphs, images, and what is refused."""

from core.assets import Assets
from loaders.materialx import (
    MaterialXNode,
    load_materialx,
    mtlx_numbers,
    read_materialx,
)
from materials.material import (
    BASIC,
    DOUBLE_SIDE,
    PHYSICAL,
    Material,
    MaterialId,
    custom_blending,
)
from materials.node_vm import (
    cell_noise,
    cell_noise_vec3,
    perlin_noise,
    perlin_noise_vec3,
    worley_noise,
)
from materials.nodes import (
    AO_NODE,
    AT_RIGHT,
    AT_UP,
    CORNER_B,
    CORNER_C,
    COLOR_NODE,
    EMISSIVE_NODE,
    METALNESS_NODE,
    NORMAL_NODE,
    NO_NODES,
    OPACITY_NODE,
    POSITION_NODE,
    ROUGHNESS_NODE,
    NodeContext,
    NodeInputs,
    NodeRef,
    NodeOutput,
    NodeProgram,
    NodeSource,
    ProgramSource,
    run_nodes,
)
from math.vector3 import Vector3
from render.blend import ONE_FACTOR, ONE_MINUS_SRC_ALPHA_FACTOR
from render.framebuffer import Color, FloatColor, Framebuffer
from render.png import encode as encode_png
from render.texture import CLAMP, MIRROR
from render.texture_store import TextureId
from std.math import sqrt
from std.os import remove
from test_scratch import TestScratch, temporary_path
from std.pathlib import Path
from units.si import METER, NANOMETER, RADIAN
from std.testing import (
    TestSuite,
    assert_almost_equal,
    assert_equal,
    assert_false,
    assert_raises,
    assert_true,
)


def at_uv(u: Float32, v: Float32) -> NodeInputs:
    """Return a fragment's inputs at a coordinate."""
    var none = Vector3(0, 0, 0)
    return NodeInputs(
        u, v, Vector3(1, 2, 3), Vector3(0, 0, 1), none, none, True
    )


def test_the_values_are_read_as_three_js_reads_them() raises:
    var numbers = mtlx_numbers("0.5, 1 |2 true false")
    assert_equal(len(numbers), 5)
    assert_equal(numbers[2], 2)
    assert_equal(numbers[3], 1)
    assert_equal(numbers[4], 0)


comptime SURFACE = """<?xml version="1.0"?>
<materialx version="1.38" colorspace="lin_rec709">
  <nodegraph name="NG_marble">
    <input name="scale" type="float" value="2.0" />
    <texcoord name="uv0" type="vector2" />
    <multiply name="scaled" type="vector2">
      <input name="in1" type="vector2" nodename="uv0" />
      <input name="in2" type="float" interfacename="scale" />
    </multiply>
    <separate2 name="parts" type="multioutput">
      <input name="in" type="vector2" nodename="scaled" />
    </separate2>
    <combine3 name="tint" type="color3">
      <input name="in1" type="float" nodename="parts" output="outx" />
      <input name="in2" type="float" nodename="parts" output="outy" />
      <input name="in3" type="float" value="0.25" />
    </combine3>
    <ramplr name="rough" type="float">
      <input name="valuel" type="float" value="0.2" />
      <input name="valuer" type="float" value="0.6" />
    </ramplr>
    <output name="color_out" type="color3" nodename="tint" />
    <output name="rough_out" type="float" nodename="rough" />
  </nodegraph>
  <standard_surface name="SR_marble" type="surfaceshader">
    <input name="base" type="float" value="0.5" />
    <input name="base_color" type="color3" nodegraph="NG_marble" output="color_out" />
    <input name="specular_roughness" type="float" nodegraph="NG_marble" output="rough_out" />
    <input name="metalness" type="float" value="0.3" />
    <input name="specular_IOR" type="float" value="1.4" />
    <input name="coat" type="float" value="0.5" />
    <input name="transmission" type="float" value="0.2" />
    <input name="emission" type="float" value="2.0" />
    <input name="emission_color" type="color3" value="0.1, 0.2, 0.3" />
  </standard_surface>
  <surfacematerial name="M_marble" type="material">
    <input name="surfaceshader" type="surfaceshader" nodename="SR_marble" />
  </surfacematerial>
</materialx>
"""


def test_a_standard_surface_is_a_physical_material() raises:
    var assets = Assets()
    var read = read_materialx(SURFACE, assets)
    assert_equal(len(read.names), 1)
    assert_equal(read.names[0], "M_marble")
    var material = assets.materials.get(read.ids[0])
    assert_true(material.kind == PHYSICAL)
    assert_almost_equal(material.metalness, 0.3)
    assert_almost_equal(material.ior, 1.4)
    assert_almost_equal(material.clearcoat, 0.5)
    assert_almost_equal(material.transmission, 0.2)
    assert_true(material.side == DOUBLE_SIDE)
    assert_true(material.transparent)
    ref program = assets.programs.get(material.nodes)
    var source = ProgramSource(Pointer(to=program))
    # The color: the base times the graph's color, the coordinates times
    # the scale in red and green, then a fifth of the way to the
    # transmission's white.
    var color = run_nodes(source, COLOR_NODE, at_uv(0.25, 0.125))
    assert_almost_equal(color[0], 0.4)
    assert_almost_equal(color[1], 0.3)
    assert_almost_equal(color[2], 0.3)
    # A thickness of one with no depth.
    assert_almost_equal(material.thickness.to(METER), 1)
    # The roughness a ramp across, from the graph.
    assert_almost_equal(
        run_nodes(source, ROUGHNESS_NODE, at_uv(0.5, 0))[0], 0.4
    )
    var glow = run_nodes(source, EMISSIVE_NODE, at_uv(0, 0))
    assert_almost_equal(glow[2], 0.6)
    assert_false(program.has(METALNESS_NODE))


comptime UNLIT = """<?xml version="1.0"?>
<materialx version="1.38">
  <nodegraph name="NG_checker">
    <position name="p" type="vector3" />
    <noise3d name="n" type="float">
      <input name="position" type="vector3" nodename="p" />
      <input name="amplitude" type="float" value="0.0" />
      <input name="pivot" type="float" value="0.5" />
    </noise3d>
    <ifgreater name="pick" type="color3">
      <input name="value1" type="float" nodename="n" />
      <input name="value2" type="float" value="0.25" />
      <input name="in1" type="color3" value="1, 0, 0" />
      <input name="in2" type="color3" value="0, 0, 1" />
    </ifgreater>
    <rgbtohsv name="hsv" type="color3">
      <input name="in" type="color3" nodename="pick" />
    </rgbtohsv>
    <hsvtorgb name="back" type="color3">
      <input name="in" type="color3" nodename="hsv" />
    </hsvtorgb>
    <output name="out" type="color3" nodename="back" />
  </nodegraph>
</materialx>
"""


def test_a_graph_with_no_surface_is_an_unlit_material() raises:
    var assets = Assets()
    var read = read_materialx(UNLIT, assets)
    assert_equal(read.names[0], "NG_checker")
    var material = assets.materials.get(read.ids[0])
    assert_true(material.kind == BASIC)
    ref program = assets.programs.get(material.nodes)
    var color = run_nodes(
        ProgramSource(Pointer(to=program)), COLOR_NODE, at_uv(0, 0)
    )
    # The noise is flattened to its pivot, above the threshold: red, and
    # back through hue, saturation and value unchanged.
    assert_almost_equal(color[0], 1, atol=1e-5)
    assert_almost_equal(color[1], 0, atol=1e-5)
    assert_almost_equal(color[2], 0, atol=1e-5)


comptime TILED = """<?xml version="1.0"?>
<materialx version="1.38">
  <tiledimage name="tile" type="color3">
    <input name="file" type="filename" value="threemojo_materialx_checker.png" colorspace="srgb_texture" />
    <input name="uvtiling" type="vector2" value="2, 2" />
  </tiledimage>
  <standard_surface name="SR" type="surfaceshader">
    <input name="base_color" type="color3" nodename="tile" />
    <input name="opacity" type="color3" value="0.5, 0.5, 0.5" />
  </standard_surface>
  <surfacematerial name="M" type="material">
    <input name="surfaceshader" type="surfaceshader" nodename="SR" />
  </surfacematerial>
</materialx>
"""


def test_an_image_is_read_from_beside_the_document() raises:
    var image = Framebuffer(2, 2, Color(255, 0, 0))
    image.set_pixel(1, 0, Color(0, 255, 0))
    image.set_pixel(0, 1, Color(0, 0, 255))
    var folder = temporary_path("threemojo_materialx_")
    Path(folder + "checker.png").write_bytes(encode_png(image))
    Path(folder + "tiled.mtlx").write_text(TILED)
    var assets = Assets()
    var read = load_materialx(folder + "tiled.mtlx", assets)
    assert_equal(assets.textures.count(), 1)
    var material = assets.materials.get(read.ids[0])
    ref program = assets.programs.get(material.nodes)
    assert_equal(program.textures[0].value, 0)
    assert_true(program.has(OPACITY_NODE))
    assert_true(material.transparent)


def test_what_is_not_ported_is_refused() raises:
    var assets = Assets()
    with assert_raises(contains="the node frame is not read"):
        _ = read_materialx(
            (
                '<materialx><nodegraph name="G"><frame name="n"'
                ' type="float" /><output name="out" type="color3"'
                ' nodename="n" /></nodegraph></materialx>'
            ),
            assets,
        )
    with assert_raises(contains="a graph that drives sheen is not ported"):
        _ = read_materialx(
            (
                '<materialx><nodegraph name="G"><constant name="c"'
                ' type="float"><input name="value" type="float" value="1"'
                ' /></constant><output name="o" type="float" nodename="c"'
                ' /></nodegraph><standard_surface name="S"'
                ' type="surfaceshader"><input name="sheen" type="float"'
                ' nodegraph="G" output="o"'
                ' /></standard_surface><surfacematerial name="M"'
                ' type="material"><input name="surfaceshader"'
                ' type="surfaceshader" nodename="S"'
                " /></surfacematerial></materialx>"
            ),
            assets,
        )
    with assert_raises(contains="nothing is named G/missing"):
        _ = read_materialx(
            (
                '<materialx><nodegraph name="G"><output name="out"'
                ' type="color3" nodename="missing" /></nodegraph></materialx>'
            ),
            assets,
        )


def test_every_node_of_the_library() raises:
    # Each node alone in a graph, its inputs values, read at the made-up
    # fragment: coordinates (0.25, 0.5), position (1, 2, 3), normal +z.
    var elements: List[String] = [
        "add",
        "subtract",
        "multiply",
        "divide",
        "modulo",
        "power",
        "atan2",
        "min",
        "max",
        "dotproduct",
        "crossproduct",
        "distance",
        "safepower",
        "absval",
        "sign",
        "floor",
        "ceil",
        "round",
        "sin",
        "cos",
        "tan",
        "asin",
        "acos",
        "sqrt",
        "ln",
        "exp",
        "normalize",
        "magnitude",
        "clamp",
        "invert",
        "reflect",
        "refract",
        "remap",
        "smoothstep",
        "luminance",
        "saturate",
        "contrast",
        "mix",
        "combine2",
        "combine4",
        "extract",
        "ifgreatereq",
        "ifequal",
        "ramptb",
        "splitlr",
        "splittb",
        "ramp4",
        "noise2d",
        "noise3d",
        "fractal3d",
        "place2d",
        "rotate2d",
        "rotate3d",
        "position",
        "normal",
        "texcoord",
        "geomcolor",
        "time",
        "constant",
        "convert",
        "dot",
    ]
    var types: List[String] = [
        "float",
        "float",
        "float",
        "float",
        "float",
        "float",
        "float",
        "float",
        "float",
        "float",
        "vector3",
        "float",
        "float",
        "float",
        "float",
        "float",
        "float",
        "float",
        "float",
        "float",
        "float",
        "float",
        "float",
        "float",
        "float",
        "float",
        "vector3",
        "float",
        "float",
        "float",
        "vector3",
        "vector3",
        "float",
        "float",
        "color3",
        "color3",
        "float",
        "float",
        "vector2",
        "color4",
        "float",
        "float",
        "float",
        "float",
        "float",
        "float",
        "float",
        "float",
        "vector3",
        "float",
        "vector2",
        "vector2",
        "vector3",
        "vector3",
        "vector3",
        "vector2",
        "color3",
        "float",
        "float",
        "color3",
        "float",
    ]
    var bodies: List[String] = [
        (
            '<input name="in1" type="float" value="0.25" /><input name="in2"'
            ' type="float" value="0.5" />'
        ),
        (
            '<input name="in1" type="float" value="1" /><input name="in2"'
            ' type="float" value="0.25" />'
        ),
        (
            '<input name="in1" type="float" value="0.5" /><input name="in2"'
            ' type="float" value="0.5" />'
        ),
        (
            '<input name="in1" type="float" value="1" /><input name="in2"'
            ' type="float" value="4" />'
        ),
        (
            '<input name="in1" type="float" value="5" /><input name="in2"'
            ' type="float" value="3" />'
        ),
        (
            '<input name="in1" type="float" value="2" /><input name="in2"'
            ' type="float" value="3" />'
        ),
        (
            '<input name="iny" type="float" value="1" /><input name="inx"'
            ' type="float" value="1" />'
        ),
        (
            '<input name="in1" type="float" value="0.3" /><input name="in2"'
            ' type="float" value="0.7" />'
        ),
        (
            '<input name="in1" type="float" value="0.3" /><input name="in2"'
            ' type="float" value="0.7" />'
        ),
        (
            '<input name="in1" type="vector3" value="1, 2, 3" /><input'
            ' name="in2" type="vector3" value="1, 1, 1" />'
        ),
        (
            '<input name="in1" type="vector3" value="1, 0, 0" /><input'
            ' name="in2" type="vector3" value="0, 1, 0" />'
        ),
        (
            '<input name="in1" type="vector3" value="0, 0, 0" /><input'
            ' name="in2" type="vector3" value="3, 4, 0" />'
        ),
        (
            '<input name="in1" type="float" value="-2" /><input name="in2"'
            ' type="float" value="2" />'
        ),
        '<input name="in" type="float" value="-0.5" />',
        '<input name="in" type="float" value="-3" />',
        '<input name="in" type="float" value="1.7" />',
        '<input name="in" type="float" value="1.2" />',
        '<input name="in" type="float" value="1.6" />',
        '<input name="in" type="float" value="0" />',
        '<input name="in" type="float" value="0" />',
        '<input name="in" type="float" value="0" />',
        '<input name="in" type="float" value="1" />',
        '<input name="in" type="float" value="1" />',
        '<input name="in" type="float" value="4" />',
        '<input name="in" type="float" value="1" />',
        '<input name="in" type="float" value="0" />',
        '<input name="in" type="vector3" value="3, 4, 0" />',
        '<input name="in" type="vector3" value="3, 4, 0" />',
        '<input name="in" type="float" value="2" />',
        '<input name="in" type="float" value="0.25" />',
        (
            '<input name="in" type="vector3" value="1, -1, 0" /><input'
            ' name="normal" type="vector3" value="0, 1, 0" />'
        ),
        (
            '<input name="in" type="vector3" value="0, -1, 0" /><input'
            ' name="normal" type="vector3" value="0, 1, 0" />'
        ),
        (
            '<input name="in" type="float" value="0.5" /><input name="outlow"'
            ' type="float" value="2" /><input name="outhigh" type="float"'
            ' value="4" />'
        ),
        '<input name="in" type="float" value="0.5" />',
        '<input name="in" type="color3" value="1, 1, 1" />',
        (
            '<input name="in" type="color3" value="1, 0, 0" /><input'
            ' name="amount" type="float" value="0" />'
        ),
        (
            '<input name="in" type="float" value="0.75" /><input name="amount"'
            ' type="float" value="2" />'
        ),
        (
            '<input name="bg" type="float" value="0" /><input name="fg"'
            ' type="float" value="1" /><input name="mix" type="float"'
            ' value="0.25" />'
        ),
        (
            '<input name="in1" type="float" value="0.25" /><input name="in2"'
            ' type="float" value="0.5" />'
        ),
        (
            '<input name="in1" type="float" value="0.25" /><input name="in2"'
            ' type="float" value="0.5" /><input name="in3" type="float"'
            ' value="0.75" /><input name="in4" type="float" value="1" />'
        ),
        (
            '<input name="in" type="vector3" value="1, 2, 3" /><input'
            ' name="index" type="integer" value="2" />'
        ),
        (
            '<input name="value1" type="float" value="1" /><input name="value2"'
            ' type="float" value="1" /><input name="in1" type="float"'
            ' value="0.25" /><input name="in2" type="float" value="0.75" />'
        ),
        (
            '<input name="value1" type="float" value="1" /><input name="value2"'
            ' type="float" value="2" /><input name="in1" type="float"'
            ' value="0.25" /><input name="in2" type="float" value="0.75" />'
        ),
        (
            '<input name="valuet" type="float" value="0" /><input name="valueb"'
            ' type="float" value="1" />'
        ),
        (
            '<input name="valuel" type="float" value="0.25" /><input'
            ' name="valuer" type="float" value="1" />'
        ),
        (
            '<input name="valuet" type="float" value="0.25" /><input'
            ' name="valueb" type="float" value="1" />'
        ),
        (
            '<input name="valuetl" type="float" value="0" /><input'
            ' name="valuetr" type="float" value="1" /><input name="valuebl"'
            ' type="float" value="0" /><input name="valuebr" type="float"'
            ' value="1" />'
        ),
        (
            '<input name="amplitude" type="float" value="0" /><input'
            ' name="pivot" type="float" value="0.5" />'
        ),
        (
            '<input name="amplitude" type="float" value="0" /><input'
            ' name="pivot" type="float" value="0.25" />'
        ),
        '<input name="amplitude" type="float" value="0" />',
        "",
        (
            '<input name="in" type="vector2" value="1, 0" /><input'
            ' name="amount" type="float" value="90" />'
        ),
        (
            '<input name="in" type="vector3" value="1, 0, 0" /><input'
            ' name="amount" type="float" value="90" /><input name="axis"'
            ' type="vector3" value="0, 0, 1" />'
        ),
        "",
        "",
        "",
        "",
        "",
        '<input name="value" type="float" value="0.5" />',
        '<input name="in" type="float" value="0.5" />',
        '<input name="in" type="float" value="0.5" />',
    ]
    var reds: List[Float32] = [
        0.75,
        0.75,
        0.25,
        0.25,
        2.0,
        8.0,
        0.785398,
        0.3,
        0.7,
        6.0,
        0.0,
        5.0,
        -4.0,
        0.5,
        -1.0,
        1.0,
        2.0,
        2.0,
        0.0,
        1.0,
        0.0,
        1.570796,
        0.0,
        2.0,
        0.0,
        1.0,
        0.6,
        5.0,
        1.0,
        0.75,
        1.0,
        0.0,
        3.0,
        0.5,
        1.0,
        0.2126,
        1.0,
        0.25,
        0.25,
        0.25,
        3.0,
        0.25,
        0.75,
        0.5,
        0.25,
        # At the split itself, halfway.
        0.625,
        0.25,
        0.5,
        0.25,
        0.0,
        0.0,
        0.0,
        0.0,
        1.0,
        0.0,
        0.25,
        0.0,
        0.0,
        0.5,
        0.5,
        0.5,
    ]
    var greens: List[Float32] = [
        0.75,
        0.75,
        0.25,
        0.25,
        2.0,
        8.0,
        0.785398,
        0.3,
        0.7,
        6.0,
        0.0,
        5.0,
        -4.0,
        0.5,
        -1.0,
        1.0,
        2.0,
        2.0,
        0.0,
        1.0,
        0.0,
        1.570796,
        0.0,
        2.0,
        0.0,
        1.0,
        0.8,
        5.0,
        1.0,
        0.75,
        1.0,
        -1.0,
        3.0,
        0.5,
        1.0,
        0.2126,
        1.0,
        0.25,
        0.5,
        0.5,
        3.0,
        0.25,
        0.75,
        0.5,
        0.25,
        0.625,
        0.25,
        0.5,
        0.25,
        0.0,
        0.0,
        -1.0,
        -1.0,
        2.0,
        0.0,
        0.5,
        0.0,
        0.0,
        0.5,
        0.5,
        0.5,
    ]
    var blues: List[Float32] = [
        0.75,
        0.75,
        0.25,
        0.25,
        2.0,
        8.0,
        0.785398,
        0.3,
        0.7,
        6.0,
        1.0,
        5.0,
        -4.0,
        0.5,
        -1.0,
        1.0,
        2.0,
        2.0,
        0.0,
        1.0,
        0.0,
        1.570796,
        0.0,
        2.0,
        0.0,
        1.0,
        0.0,
        5.0,
        1.0,
        0.75,
        0.0,
        0.0,
        3.0,
        0.5,
        1.0,
        0.2126,
        1.0,
        0.25,
        0.0,
        0.75,
        3.0,
        0.25,
        0.75,
        0.5,
        0.25,
        0.625,
        0.25,
        0.5,
        0.25,
        0.0,
        0.0,
        0.0,
        0.0,
        3.0,
        1.0,
        0.0,
        0.0,
        0.0,
        0.5,
        0.5,
        0.5,
    ]
    for index in range(len(elements)):
        var text = (
            '<materialx><nodegraph name="G"><'
            + elements[index]
            + ' name="n" type="'
            + types[index]
            + '">'
            + bodies[index]
            + "</"
            + elements[index]
            + '><output name="out" type="color3" nodename="n" />'
            + "</nodegraph></materialx>"
        )
        var assets = Assets()
        var read = read_materialx(text, assets)
        ref program = assets.programs.get(
            assets.materials.get(read.ids[0]).nodes
        )
        var color = run_nodes(
            ProgramSource(Pointer(to=program)), COLOR_NODE, at_uv(0.25, 0.5)
        )
        assert_almost_equal(
            color[0], reds[index], atol=1e-4, msg=elements[index]
        )
        assert_almost_equal(
            color[1], greens[index], atol=1e-4, msg=elements[index]
        )
        assert_almost_equal(
            color[2], blues[index], atol=1e-4, msg=elements[index]
        )


def test_the_noises_are_in_their_ranges() raises:
    for element in [
        "cellnoise2d",
        "cellnoise3d",
        "worleynoise2d",
        "worleynoise3d",
    ]:
        var text = (
            '<materialx><nodegraph name="G"><'
            + element
            + ' name="n" type="float" /><output name="out" type="color3"'
            + ' nodename="n" /></nodegraph></materialx>'
        )
        var assets = Assets()
        var read = read_materialx(text, assets)
        ref program = assets.programs.get(
            assets.materials.get(read.ids[0]).nodes
        )
        var color = run_nodes(
            ProgramSource(Pointer(to=program)), COLOR_NODE, at_uv(0.25, 0.5)
        )
        assert_true(color[0] >= 0, element)


comptime EVERY_INPUT = """<materialx>
  <nodegraph name="G">
    <texcoord name="uv0" type="vector2" />
    <separate2 name="parts" type="multioutput">
      <input name="in" type="vector2" nodename="uv0" />
    </separate2>
    <combine3 name="up" type="vector3">
      <input name="in1" type="float" value="0" />
      <input name="in2" type="float" value="1" />
      <input name="in3" type="float" value="0" />
    </combine3>
    <output name="metal" type="float" nodename="parts" output="outy" />
    <output name="bent" type="vector3" nodename="up" />
  </nodegraph>
  <standard_surface name="S" type="surfaceshader">
    <input name="base_color" type="color3" value="0.5, 0.5, 0.5" />
    <input name="base" type="float" value="0.5" />
    <input name="coat" type="float" value="0.5" />
    <input name="coat_color" type="color3" value="1, 0.5, 1" />
    <input name="metalness" type="float" nodegraph="G" output="metal" />
    <input name="normal" type="vector3" nodegraph="G" output="bent" />
    <input name="specular_roughness" type="float" value="0.35" />
    <input name="specular" type="float" value="0.75" />
    <input name="specular_color" type="color3" value="1, 1, 1" />
    <input name="specular_anisotropy" type="float" value="0.4" />
    <input name="specular_rotation" type="float" value="0.25" />
    <input name="transmission" type="float" value="0" />
    <input name="thin_film_thickness" type="float" value="300" />
    <input name="thin_film_IOR" type="float" value="3" />
    <input name="sheen" type="float" value="0.6" />
    <input name="sheen_color" type="color3" value="0, 0, 0" />
    <input name="sheen_roughness" type="float" value="0.2" />
    <input name="coat_roughness" type="float" value="0.15" />
    <input name="emission" type="float" value="0.5" />
  </standard_surface>
  <gltf_pbr name="P" type="surfaceshader" />
  <surfacematerial name="M" type="material">
    <input name="surfaceshader" type="surfaceshader" nodename="S" />
    <input name="displacementshader" type="displacementshader" />
  </surfacematerial>
  <surfacematerial name="Q" type="material">
    <input name="surfaceshader" type="surfaceshader" nodename="P" />
  </surfacematerial>
</materialx>
"""


def test_every_surface_input_is_read() raises:
    var assets = Assets()
    var read = read_materialx(EVERY_INPUT, assets)
    assert_equal(len(read.names), 2)
    var material = assets.materials.get(read.ids[0])
    assert_almost_equal(material.roughness, 0.35)
    assert_almost_equal(material.specular_intensity, 0.75)
    assert_equal(material.specular_color.hex(), 0xFFFFFF)
    assert_almost_equal(material.anisotropy, 0.4)
    # Radians, as three.js reads it.
    assert_almost_equal(material.anisotropy_rotation.to(RADIAN), 0.25)
    assert_almost_equal(
        material.iridescence_thickness_maximum.to(NANOMETER), 300, atol=1e-3
    )
    assert_almost_equal(material.clearcoat, 0.5)
    assert_false(material.transparent)
    assert_equal(material.iridescence, 1)
    assert_almost_equal(material.iridescence_ior, 2.333)
    assert_almost_equal(material.sheen, 0.6)
    assert_equal(material.sheen_color.hex(), 0)
    assert_almost_equal(material.sheen_roughness, 0.2)
    assert_almost_equal(material.clearcoat_roughness, 0.15)
    ref program = assets.programs.get(material.nodes)
    var source = ProgramSource(Pointer(to=program))
    # The base color times the base, times the coat's color.
    var color = run_nodes(source, COLOR_NODE, at_uv(0.25, 0.5))
    assert_almost_equal(color[0], 0.25)
    assert_almost_equal(color[1], 0.125)
    assert_almost_equal(
        run_nodes(source, METALNESS_NODE, at_uv(0.25, 0.5))[0], 0.5
    )
    # The normal, as an offset from the surface's own.
    var bent = run_nodes(source, NORMAL_NODE, at_uv(0.25, 0.5))
    assert_almost_equal(bent[1], 1)
    assert_almost_equal(bent[2], -1)
    assert_almost_equal(run_nodes(source, EMISSIVE_NODE, at_uv(0, 0))[0], 0.5)
    # A glTF surface with no input is a white metal.
    var plain = assets.materials.get(read.ids[1])
    assert_equal(plain.metalness, 1)
    assert_equal(plain.roughness, 1)
    assert_equal(plain.thickness.to(METER), 0)
    ref white = assets.programs.get(plain.nodes)
    assert_equal(
        run_nodes(ProgramSource(Pointer(to=white)), COLOR_NODE, at_uv(0, 0))[0],
        1,
    )
    assert_false(white.has(EMISSIVE_NODE))
    assert_false(white.has(OPACITY_NODE))


def refused(text: String, why: String) raises:
    """Assert that a document is refused with a message."""
    var assets = Assets()
    with assert_raises(contains=why):
        _ = read_materialx(text, assets)


def test_what_a_document_cannot_say_is_refused() raises:
    var graph = String('<materialx><nodegraph name="G">')
    var tail = String(
        '<output name="out" type="color3" nodename="n"'
        " /></nodegraph></materialx>"
    )
    refused(
        graph
        + '<extract name="n" type="float">'
        + '<input name="in" type="vector3" value="1, 2, 3" />'
        + '<input name="index" type="integer" value="4" /></extract>'
        + tail,
        "extract reads a component zero to three",
    )
    refused(
        graph
        + '<extract name="n" type="float">'
        + '<input name="in" type="vector3" value="1, 2, 3" />'
        + '<input name="index" type="integer" value="1e20" /></extract>'
        + tail,
        "extract reads a component zero to three",
    )
    refused(
        graph
        + '<extract name="n" type="float">'
        + '<input name="in" type="vector3" value="1, 2, 3" />'
        + '<input name="index" type="integer" value="1.5" /></extract>'
        + tail,
        "extract reads a component zero to three",
    )
    refused(
        graph
        + '<fractal3d name="n" type="float">'
        + '<input name="octaves" type="integer" value="1e20" /></fractal3d>'
        + tail,
        "1024",
    )
    refused(
        graph
        + '<fractal3d name="n" type="float">'
        + '<input name="octaves" type="integer" value="2000" /></fractal3d>'
        + tail,
        "1024",
    )
    refused(
        graph
        + '<fractal3d name="n" type="float">'
        + '<input name="octaves" type="integer" value="3.5" /></fractal3d>'
        + tail,
        "1024",
    )
    refused(
        graph
        + '<fractal3d name="n" type="float">'
        + '<input name="octaves" type="integer" value="-1" /></fractal3d>'
        + tail,
        "1024",
    )
    refused(
        graph
        + '<extract name="n" type="float">'
        + '<input name="in" type="vector3" value="1, 2, 3" />'
        + '<input name="index" type="integer" nodename="n" /></extract>'
        + tail,
        "the input index of extract must be a value",
    )
    refused(
        graph
        + '<constant name="n" type="float">'
        + '<input name="value" type="stringarray" value="1, 0, 0" /></constant>'
        + tail,
        "a value of type stringarray that is not read",
    )
    refused(
        '<materialx><unlit_surface name="S" type="surfaceshader" />'
        + '<surfacematerial name="M" type="material">'
        + '<input name="surfaceshader" type="surfaceshader" nodename="S" />'
        + "</surfacematerial></materialx>",
        "the surface unlit_surface is not read",
    )
    # A graph with no output named out makes no material.
    var assets = Assets()
    var none = read_materialx(
        (
            '<materialx><nodegraph name="G"><output name="other" type="float"'
            ' nodename="x" /></nodegraph></materialx>'
        ),
        assets,
    )
    assert_equal(len(none.names), 0)


def test_an_image_reads_the_coordinates_by_default() raises:
    var image = Framebuffer(1, 1, Color(255, 255, 255))
    Path(temporary_path("threemojo_materialx_white.png")).write_bytes(
        encode_png(image)
    )
    var assets = Assets()
    var read = read_materialx(
        (
            '<materialx><nodegraph name="G"><image name="n"'
            ' type="color3"><input name="file" type="filename"'
            ' value="threemojo_materialx_white.png" /></image><output'
            ' name="out" type="color3" nodename="n" /></nodegraph></materialx>'
        ),
        assets,
        temporary_path(""),
    )
    ref program = assets.programs.get(assets.materials.get(read.ids[0]).nodes)
    assert_equal(len(program.textures), 1)
    assert_equal(assets.textures.count(), 1)


comptime CORNERS = """<materialx fileprefix="__TEST_PREFIX__">
  <image name="loose" type="color3">
    <input name="file" type="filename" value="px.png" />
  </image>
  <nodegraph name="G">
    <constant name="i" type="integer"><input name="value" type="integer" value="2" /></constant>
    <constant name="b" type="boolean"><input name="value" type="boolean" value="true" /></constant>
    <constant name="v4" type="vector4"><input name="value" type="vector4" value="0.1,0.2,0.3,0.4" /></constant>
    <constant name="c4" type="color4"><input name="value" type="color4" value="0.5|0.5|0.5|1" /></constant>
    <convert name="f" type="float"><input name="in" type="vector3" value="0.1, 0.2, 0.3" /></convert>
    <convert name="v2" type="vector2"><input name="in" type="vector3" value="0.1, 0.2, 0.3" /></convert>
    <separate3 name="s3" type="multioutput"><input name="in" type="color3" value="0.1,0.2,0.3" /></separate3>
    <separate4 name="s4" type="multioutput"><input name="in" type="color4" nodename="c4" /></separate4>
    <separate3 name="sf" type="float"><input name="in" type="vector3" value="1,2,3" /></separate3>
    <luminance name="lum" type="color3">
      <input name="in" type="color3" value="1,1,1" />
      <input name="lumacoeffs" type="color3" value="0.3,0.6,0.1" />
    </luminance>
    <image name="im" type="color3">
      <input name="file" type="filename" value="px.png" />
      <input name="texcoord" type="vector2" />
    </image>
    <tiledimage name="t" type="color3">
      <input name="file" type="filename" value="px.png" />
      <input name="texcoord" type="vector2" nodename="v2" />
    </tiledimage>
    <combine4 name="all" type="vector4">
      <input name="in1" type="float" nodename="s3" output="outr" />
      <input name="in2" type="float" nodename="s3" output="outg" />
      <input name="in3" type="float" nodename="s3" output="outb" />
      <input name="in4" type="float" nodename="s4" output="outa" />
    </combine4>
    <output name="mid" type="float" nodename="f" />
    <add name="a1" type="color3"><input name="in1" type="color3" nodename="all" /><input name="in2" type="color3" nodename="im" /></add>
    <add name="a2" type="color3"><input name="in1" type="color3" nodename="a1" /><input name="in2" type="color3" nodename="t" /></add>
    <add name="a3" type="color3"><input name="in1" type="color3" nodename="a2" /><input name="in2" type="color3" nodename="lum" /></add>
    <add name="a4" type="color3"><input name="in1" type="color3" nodename="a3" /><input name="in2" type="color3" nodename="i" /></add>
    <add name="a5" type="color3"><input name="in1" type="color3" nodename="a4" /><input name="in2" type="color3" nodename="b" /></add>
    <add name="a6" type="color3"><input name="in1" type="color3" nodename="a5" /><input name="in2" type="color3" nodename="v4" /></add>
    <add name="a7" type="color3"><input name="in1" type="color3" nodename="a6" /><input name="in2" type="color3" nodename="sf" output="outy" /></add>
    <add name="a8" type="color3"><input name="in1" type="color3" nodename="a7" /><input name="in2" type="color3" nodename="mid" output="outx" /></add>
    <add name="a9" type="color3"><input name="in1" type="color3" nodename="a8" /><input name="in2" type="color3" nodename="v2" /></add>
    <output name="out" type="color3" nodename="a9" />
  </nodegraph>
</materialx>
"""


comptime SURFACES = """<materialx>
  <standard_surface name="plain" type="surfaceshader">
    <extra name="ignored" />
    <input name="coat_color" type="color3" value="1, 0.5, 0.5" />
    <input name="thin_film_thickness" type="float" value="0" />
    <input name="subsurface" type="float" value="0.25" />
  </standard_surface>
  <standard_surface name="empty" type="surfaceshader" />
  <surfacematerial name="A" type="material">
    <input name="surfaceshader" type="surfaceshader" nodename="plain" />
  </surfacematerial>
  <surfacematerial name="B" type="material">
    <input name="surfaceshader" type="surfaceshader" nodename="missing" />
  </surfacematerial>
  <surfacematerial name="C" type="material" />
  <surfacematerial name="D" type="material">
    <input name="surfaceshader" type="surfaceshader" nodename="empty" />
  </surfacematerial>
</materialx>
"""


def test_the_corners_of_the_reader() raises:
    var numbers = mtlx_numbers("1\t2\n3|4")
    assert_equal(len(numbers), 4)
    assert_equal(numbers[3], 4)
    Path(temporary_path("threemojo_mtlx_px.png")).write_bytes(
        encode_png(Framebuffer(1, 1, Color(255, 255, 255)))
    )
    var assets = Assets()
    var read = read_materialx(
        String(CORNERS).replace(
            "__TEST_PREFIX__",
            temporary_path("threemojo_mtlx_")
            .replace("&", "&amp;")
            .replace('"', "&quot;"),
        ),
        assets,
    )
    assert_equal(len(read.ids), 1)
    # The one image, read once though three nodes name it.
    assert_equal(assets.textures.count(), 1)
    var surfaces = Assets()
    var four = read_materialx(SURFACES, surfaces)
    with assert_raises(contains="MaterialX: unsafe image path"):
        _ = read_materialx(
            String(CORNERS).replace("__TEST_PREFIX__", "../escape_"),
            surfaces,
        )
    assert_equal(len(four.ids), 4)
    # No base: three.js's gray, and no coat to color it.
    ref program = surfaces.programs.get(
        surfaces.materials.get(four.ids[0]).nodes
    )
    assert_almost_equal(
        run_nodes(ProgramSource(Pointer(to=program)), COLOR_NODE, at_uv(0, 0))[
            1
        ],
        0.8,
    )
    # A material with no shader that there is runs no program.
    assert_true(surfaces.materials.get(four.ids[1]).nodes == NO_NODES)
    assert_equal(surfaces.materials.get(four.ids[0]).iridescence, 0)
    # An empty document reads nothing.
    var none = Assets()
    assert_equal(len(read_materialx("<materialx></materialx>", none).ids), 0)
    # A graph beside other elements, with no surface, is read alone.
    var alone = Assets()
    var graphs = read_materialx(
        (
            '<materialx><constant name="c" type="float"><input name="value"'
            ' type="float" value="1" /></constant><nodegraph name="G">'
            '<output name="out" type="color3" nodename="k" /><constant'
            ' name="k" type="color3"><input name="value" type="color3"'
            ' value="1,0,0" /></constant></nodegraph></materialx>'
        ),
        alone,
    )
    assert_equal(len(graphs.ids), 1)
    # A file beside the working folder is read with no folder before it.
    Path("threemojo_mtlx_here.mtlx").write_text("<materialx></materialx>")
    var here = Assets()
    assert_equal(len(load_materialx("threemojo_mtlx_here.mtlx", here).ids), 0)
    remove("threemojo_mtlx_here.mtlx")


def test_values_and_components_that_are_not_read_are_refused() raises:
    var graph = String(
        '<materialx><nodegraph name="G"><output name="out" type="color3"'
        ' nodename="n" />'
    )
    var tail = String("</nodegraph></materialx>")
    refused(
        graph
        + '<constant name="n" type="color3"><input name="value"'
        ' type="string" value="1" /></constant>'
        + tail,
        "a value of type string that is not read",
    )
    refused(
        graph
        + '<constant name="n" type="color3"><input name="value"'
        ' type="vector3" value="1,2" /></constant>'
        + tail,
        "a value of type vector3 that is not read",
    )
    refused(
        graph
        + '<extract name="n" type="float"><input name="in" type="vector3"'
        ' value="1,2,3" /><input name="index" type="integer" value="-1" />'
        "</extract>"
        + tail,
        "extract reads a component zero to three",
    )
    var assets = Assets()
    with assert_raises():
        _ = read_materialx(
            graph
            + '<add name="n" type="color3"><input name="in1" type="filename"'
            ' value="px.png" /></add>'
            + tail,
            assets,
        )
    # A texcoord of another type than a vector2 is not the coordinates.
    with assert_raises():
        _ = read_materialx(
            graph
            + '<image name="n" type="color3"><input name="file"'
            ' type="filename" value="px.png" /><input name="texcoord"'
            ' type="vector3" /></image>'
            + tail,
            assets,
        )


def test_nodegraph_without_output_preserves_named_node_fallback() raises:
    var assets = Assets()
    with assert_raises(contains="nothing is named missing"):
        _ = read_materialx(
            (
                '<materialx><standard_surface name="S"'
                ' type="surfaceshader"><input name="base_color" type="color3"'
                ' nodegraph="G" nodename="missing"'
                ' /></standard_surface><surfacematerial name="M"'
                ' type="material"><input name="surfaceshader"'
                ' type="surfaceshader" nodename="S"'
                " /></surfacematerial></materialx>"
            ),
            assets,
        )


struct _Echo(NodeSource):
    """A program whose textures give back where they are read: the
    coordinate in red and green, and the texture's id in blue."""

    var code: List[Float32]

    def __init__(out self, program: NodeProgram):
        self.code = program.code.copy()

    def word(self, at: Int) -> Float32:
        return self.code[at]

    def sample(self, slot: Int, u: Float32, v: Float32) -> FloatColor:
        return FloatColor(u, v, Float32(slot))

    def sample_level(
        self, slot: Int, u: Float32, v: Float32, level: Float32
    ) -> FloatColor:
        return FloatColor(u, v, Float32(slot))

    def fetch(self, slot: Int, x: Int, y: Int, level: Int) -> FloatColor:
        return FloatColor(0, 0, Float32(slot))

    def size(self, slot: Int, level: Int) -> SIMD[DType.float32, 4]:
        return SIMD[DType.float32, 4](0)

    def shares(self, context: NodeContext) -> SIMD[DType.float32, 4]:
        return SIMD[DType.float32, 4](1, 0, 0, 0)

    def frag_coord(self, context: NodeContext) -> SIMD[DType.float32, 4]:
        return SIMD[DType.float32, 4](0, 0, 0, 1)

    def corner(self, context: NodeContext) -> NodeInputs:
        return at_uv(0, 0)


def input_of(name: String, type: String, value: String) -> String:
    """Return an input that holds a value."""
    return (
        '<input name="'
        + name
        + '" type="'
        + type
        + '" value="'
        + value
        + '" />'
    )


def node_of(tag: String, type: String, body: String) -> String:
    """Return a node named `n`."""
    return (
        "<" + tag + ' name="n" type="' + type + '">' + body + "</" + tag + ">"
    )


def shown(
    nodes: String,
    u: Float32 = 0.25,
    v: Float32 = 0.5,
    port: String = "",
    outside: String = "",
) raises -> SIMD[DType.float32, 4]:
    """Return what a graph's node `n` gives as a color."""
    var assets = Assets()
    var read = read_materialx(
        "<materialx>"
        + outside
        + '<nodegraph name="G">'
        + nodes
        + '<output name="out" type="color3" nodename="n"'
        + (' output="' + port + '"' if port != "" else String(""))
        + " /></nodegraph></materialx>",
        assets,
        temporary_path(""),
    )
    ref program = assets.programs.get(assets.materials.get(read.ids[0]).nodes)
    return run_nodes(_Echo(program), COLOR_NODE, at_uv(u, v))


def near(
    got: SIMD[DType.float32, 4],
    r: Float32,
    g: Float32,
    b: Float32,
    what: String,
    atol: Float64 = 2e-5,
) raises:
    """Assert a color."""
    assert_almost_equal(got[0], r, atol=atol, msg=what)
    assert_almost_equal(got[1], g, atol=atol, msg=what)
    assert_almost_equal(got[2], b, atol=atol, msg=what)


def test_an_input_left_out_has_the_library_default() raises:
    # From the nodedefs that three.js r188 reads.
    var tags: List[String] = [
        "add",
        "multiply",
        "divide",
        "ln",
        "clamp",
        "invert",
        "remap",
        "contrast",
        "atan2",
        "ifgreater",
        "ifequal",
        "circle",
        "place2d",
        "blackbody",
        "dotproduct",
        "distance",
        "mix",
        "burn",
    ]
    var gives: List[Float32] = [
        0,
        0,
        0,
        0,
        0,
        1,
        0,
        0,
        0,
        0,
        0,
        1,
        0,
        1.212318,
        0,
        0,
        0,
        0,
    ]
    for index in range(len(tags)):
        near(
            shown(node_of(tags[index], "float", ""), 0.5, 0),
            gives[index],
            gives[index],
            gives[index],
            tags[index],
        )
    # A checkerboard is eight by eight, and a separate is its first output.
    near(shown(node_of("checkerboard", "color3", ""), 0.1), 0, 0, 0, "even")
    near(shown(node_of("checkerboard", "color3", ""), 0.15), 1, 1, 1, "odd")
    near(
        shown(
            node_of(
                "separate3", "multioutput", input_of("in", "color3", "4,5,6")
            )
        ),
        4,
        4,
        4,
        "separate",
    )
    # An unpremult of nothing is clear black, and refract looks along x.
    near(shown(node_of("unpremult", "color4", "")), 0, 0, 0, "unpremult")
    near(shown(node_of("reflect", "vector3", "")), 1, 0, 0, "reflect")
    # `length` is no node of the library.
    with assert_raises(contains="the node length is not read"):
        _ = shown(node_of("length", "float", ""))


def test_a_channel_of_any_output_is_picked() raises:
    var body = input_of("value", "color4", "0.1,0.2,0.3,0.4")
    var ports: List[String] = [
        "outx",
        "outr",
        "outy",
        "outg",
        "outz",
        "outb",
        "outw",
        "outa",
    ]
    for index in range(len(ports)):
        var want = Float32(index // 2 + 1) / 10
        near(
            shown(node_of("constant", "color4", body), port=ports[index]),
            want,
            want,
            want,
            ports[index],
        )


def test_the_math_of_r188() raises:
    var two = input_of("in1", "float", "1") + input_of("in2", "float", "0")
    near(shown(node_of("and", "boolean", two)), 0, 0, 0, "and")
    near(shown(node_of("or", "boolean", two)), 1, 1, 1, "or")
    near(shown(node_of("xor", "boolean", two)), 1, 1, 1, "xor")
    near(
        shown(node_of("not", "boolean", input_of("in", "boolean", "True"))),
        0,
        0,
        0,
        "not",
    )
    near(
        shown(node_of("fract", "float", input_of("in", "float", "2.25"))),
        0.25,
        0.25,
        0.25,
        "fract",
    )
    # A vector of no length has no direction.
    near(shown(node_of("normalize", "vector3", "")), 0, 0, 0, "normalize")
    # A `boolean` comparison is the test itself.
    near(
        shown(
            node_of("ifgreater", "boolean", input_of("value1", "float", "2"))
        ),
        1,
        1,
        1,
        "test",
    )
    # Hue moves, and saturation and value multiply.
    near(
        shown(
            node_of(
                "hsvadjust",
                "color3",
                input_of("in", "color3", "0.8,0.4,0.2")
                + input_of("amount", "vector3", "0.25,0.5,2"),
            )
        ),
        1.1,
        1.6,
        1,
        "hsvadjust",
        1e-4,
    )
    near(
        shown(
            node_of(
                "hsvadjust",
                "color4",
                input_of("in", "color4", "0.8,0.4,0.2,0.5"),
            ),
            port="outa",
        ),
        0.5,
        0.5,
        0.5,
        "hsvadjust keeps alpha",
    )
    near(
        shown(
            node_of(
                "colorcorrect",
                "color3",
                input_of("in", "color3", "0.8,0.4,0.2")
                + input_of("hue", "float", "0.1")
                + input_of("saturation", "float", "0.5")
                + input_of("gamma", "float", "2")
                + input_of("lift", "float", "0.1")
                + input_of("gain", "float", "1.5")
                + input_of("contrast", "float", "0.8")
                + input_of("contrastpivot", "float", "0.25")
                + input_of("exposure", "float", "1"),
            )
        ),
        2.228038,
        2.203162,
        1.811396,
        "colorcorrect",
        1e-3,
    )
    near(
        shown(
            node_of(
                "unpremult",
                "color4",
                input_of("in", "color4", "0.1,0.2,0.3,0.5"),
            )
        ),
        0.2,
        0.4,
        0.6,
        "unpremult",
    )
    var warm = input_of("temperature", "float", "3000")
    near(
        shown(node_of("blackbody", "color3", warm)),
        1.766763,
        0.84557,
        0.272628,
        "3000 K",
        2e-3,
    )
    var cool = input_of("temperature", "float", "1000")
    near(
        shown(node_of("blackbody", "color3", cool)),
        2.867483,
        0.548988,
        0,
        "1000 K",
        4e-3,
    )
    near(
        shown(node_of("artistic_ior", "multioutput", ""), port="ior"),
        0.167577,
        0.423812,
        1.373296,
        "ior",
        1e-3,
    )
    near(
        shown(node_of("artistic_ior", "multioutput", ""), port="extinction"),
        3.256773,
        2.353898,
        1.768764,
        "extinction",
        1e-3,
    )
    near(
        shown(
            node_of(
                "open_pbr_anisotropy",
                "vector2",
                input_of("roughness", "float", "0.5")
                + input_of("anisotropy", "float", "0.4"),
            )
        ),
        0.30317,
        0.181902,
        0,
        "anisotropy",
    )


def test_a_range_with_no_span_is_its_low_end() raises:
    var ends = input_of("outlow", "float", "2") + input_of(
        "outhigh", "float", "4"
    )
    var flat = input_of("inlow", "float", "1") + ends
    near(shown(node_of("remap", "float", flat)), 2, 2, 2, "remap")
    near(shown(node_of("range", "float", flat)), 2, 2, 2, "range")
    var bent = input_of("in", "float", "0.25") + input_of("gamma", "float", "2")
    near(shown(node_of("range", "float", bent + ends)), 3, 3, 3, "gamma")
    var past = input_of("in", "float", "9") + ends
    near(shown(node_of("range", "float", past)), 20, 20, 20, "open")
    near(
        shown(
            node_of(
                "range", "float", past + input_of("doclamp", "boolean", "true")
            )
        ),
        4,
        4,
        4,
        "held",
    )
    # A smoothstep whose ends meet is a step at the high one.
    var met = input_of("low", "float", "0.5") + input_of("high", "float", "0.5")
    near(
        shown(
            node_of("smoothstep", "float", input_of("in", "float", "0.4") + met)
        ),
        0,
        0,
        0,
        "under",
    )
    near(
        shown(
            node_of("smoothstep", "float", input_of("in", "float", "0.6") + met)
        ),
        1,
        1,
        1,
        "over",
    )


def test_the_blends_of_two_colors() raises:
    var colors = input_of("fg", "color3", "0.5,0.25,0") + input_of(
        "bg", "color3", "0.25,0.75,0.5"
    )
    var tags: List[String] = [
        "minus",
        "difference",
        "screen",
        "overlay",
        "burn",
        "dodge",
    ]
    var wants: List[Vector3] = [
        Vector3(-0.25, 0.5, 0.5),
        Vector3(0.25, 0.5, 0.5),
        Vector3(0.625, 0.8125, 0.5),
        Vector3(0.25, 0.625, 0),
        # Nothing burns through a channel of zero.
        Vector3(-0.5, 0, 0),
        Vector3(0.5, 1, 0.5),
    ]
    for index in range(len(tags)):
        near(
            shown(node_of(tags[index], "color3", colors)),
            wants[index].x,
            wants[index].y,
            wants[index].z,
            tags[index],
        )
    near(
        shown(
            node_of("minus", "color3", colors + input_of("mix", "float", "0"))
        ),
        0.25,
        0.75,
        0.5,
        "no mix",
    )
    near(
        shown(node_of("dodge", "color3", input_of("fg", "color3", "1,1,1"))),
        0,
        0,
        0,
        "dodge by one",
    )


def test_a_switch_picks_an_input() raises:
    var inputs = input_of("in1", "float", "10") + input_of("in3", "float", "30")
    var which: List[String] = ["0", "2.5", "-4", "99"]
    var wants: List[Float32] = [10, 30, 10, 0]
    for index in range(len(which)):
        near(
            shown(
                node_of(
                    "switch",
                    "float",
                    inputs + input_of("which", "float", which[index]),
                )
            ),
            wants[index],
            wants[index],
            wants[index],
            which[index],
        )


def test_the_placement_orders() raises:
    var body = (
        '<input name="texcoord" type="vector2" nodename="t" />'
        + input_of("pivot", "vector2", "0.5,0.5")
        + input_of("scale", "vector2", "2,4")
        + input_of("rotate", "float", "30")
        + input_of("offset", "vector2", "0.1,0.2")
    )
    var uv = String('<texcoord name="t" type="vector2" />')
    near(
        shown(uv + node_of("place2d", "vector2", body)),
        0.291747,
        0.3625,
        0,
        "scale first",
    )
    near(
        shown(
            uv
            + node_of(
                "place2d",
                "vector2",
                body + input_of("operationorder", "integer", "1"),
            )
        ),
        0.298446,
        0.500449,
        0,
        "move first",
    )


def missing_of(type: String, body: String) raises -> SIMD[DType.float32, 8]:
    """Return what a `geompropvalue` gives for a geometry that does not
    have its attribute."""
    var assets = Assets()
    var read = read_materialx(
        '<materialx><nodegraph name="G">'
        + node_of("geompropvalue", type, body)
        + '<output name="out" type="color3" nodename="n"'
        + " /></nodegraph></materialx>",
        assets,
    )
    return assets.programs.get(
        assets.materials.get(read.ids[0]).nodes
    ).attribute_defaults


def test_the_geometry_nodes() raises:
    var space = input_of("space", "string", "world")
    near(shown(node_of("position", "vector3", space)), 1, 2, 3, "world")
    near(shown(node_of("normal", "vector3", "")), 0, 0, 1, "normal")
    # A space that is not one is the default.
    near(
        shown(node_of("position", "vector3", input_of("space", "string", "x"))),
        1,
        2,
        3,
        "other",
    )
    near(
        shown(
            node_of("position", "vector3", input_of("space", "string", "model"))
        ),
        1,
        2,
        3,
        "model",
    )
    near(
        shown(node_of("position", "vector3", input_of("space", "string", ""))),
        1,
        2,
        3,
        "no space",
    )
    # The camera is at the origin.
    near(
        shown(node_of("viewdirection", "vector3", "")),
        0.267261,
        0.534522,
        0.801784,
        "view",
    )
    near(
        shown(node_of("facingratio", "float", "")),
        0.801784,
        0.801784,
        0.801784,
        "facing",
    )
    near(
        shown(
            node_of(
                "facingratio",
                "float",
                input_of("faceforward", "boolean", "false")
                + input_of("invert", "boolean", "true"),
            )
        ),
        1.801784,
        1.801784,
        1.801784,
        "facing away",
    )
    for name in ["UV0", "Pworld", "Pobject", "Nworld", "Nobject", "Vworld"]:
        var got = shown(
            node_of(
                "geompropvalue",
                "vector3",
                input_of("geomprop", "string", name),
            )
        )
        if name == "UV0":
            near(got, 0.25, 0.5, 0, name)
        elif name == "Vworld":
            near(got, 0.267261, 0.534522, 0.801784, name)
        elif name.startswith("P"):
            near(got, 1, 2, 3, name)
        else:
            near(got, 0, 0, 1, name)
    # Another name is the geometry's attribute, zero here, and the node's
    # default for a geometry that does not have it.
    var heat = input_of("geomprop", "string", "heat")
    near(shown(node_of("geompropvalue", "float", heat)), 0, 0, 0, "attribute")
    near(shown(node_of("geompropvalue", "integer", heat)), 0, 0, 0, "whole")
    var given = missing_of(
        "vector4", heat + input_of("default", "vector4", "1,2,3,4")
    )
    assert_equal(given, SIMD[DType.float32, 8](1, 2, 3, 4, 0, 0, 0, 0))
    given = missing_of("vector4", heat)
    assert_equal(given, SIMD[DType.float32, 8](0))
    given = missing_of("boolean", heat + input_of("default", "boolean", "true"))
    assert_equal(given, SIMD[DType.float32, 8](1, 0, 0, 0, 0, 0, 0, 0))
    with assert_raises(contains="the default of the geompropvalue heat must"):
        _ = shown(
            '<time name="t" type="float" />'
            + node_of(
                "geompropvalue",
                "float",
                heat + '<input name="default" type="float" nodename="t" />',
            )
        )
    near(
        shown(
            node_of("geompropvalue", "float", input_of("default", "float", "3"))
        ),
        3,
        3,
        3,
        "no name",
    )
    with assert_raises(contains="the property Tobject is not read"):
        _ = shown(
            node_of(
                "geompropvalue",
                "vector3",
                input_of("geomprop", "string", "Tobject"),
            )
        )
    with assert_raises(contains="only the first texcoord is read"):
        _ = shown(
            node_of("texcoord", "vector2", input_of("index", "integer", "1"))
        )


def spot(x: Float32, y: Float32, z: Float32 = 0) -> SIMD[DType.float32, 4]:
    """Return a noise's point."""
    return SIMD[DType.float32, 4](x, y, z, 0)


def test_each_noise_has_a_width() raises:
    var place = input_of("position", "vector3", "1.3,2.6,3.2")
    var at = spot(1.3, 2.6, 3.2)
    var three = perlin_noise_vec3(at, 3)
    var bias = input_of("amplitude", "float", "2") + input_of(
        "pivot", "float", "0.5"
    )
    near(
        shown(node_of("noise3d", "vector2", place + bias)),
        three[0] * 2 + 0.5,
        three[1] * 2 + 0.5,
        0,
        "noise3d vector2",
    )
    near(
        shown(node_of("noise3d", "color3", place + bias)),
        three[0] * 2 + 0.5,
        three[1] * 2 + 0.5,
        three[2] * 2 + 0.5,
        "color3",
    )
    var four = perlin_noise(spot(20.3, 75.6, 32.2), 3)
    var got = shown(node_of("noise3d", "vector4", place), port="outw")
    near(got, four, four, four, "noise3d vector4")
    var flat = input_of("texcoord", "vector2", "1.3,2.6")
    four = perlin_noise(spot(20.3, 75.6), 2)
    got = shown(node_of("noise2d", "color4", flat), port="outa")
    near(got, four, four, four, "noise2d color4")
    # Octaves: each half as strong at twice the frequency.
    var once = input_of("octaves", "integer", "2")
    var sum = perlin_noise(spot(1.3, 2.6), 2) + 0.5 * perlin_noise(
        spot(2.6, 5.2), 2
    )
    near(
        shown(node_of("fractal2d", "float", flat + once)),
        sum,
        sum,
        sum,
        "fractal2d",
    )
    var last = perlin_noise(spot(20.3, 195.6), 2) + 0.5 * perlin_noise(
        spot(40.6, 391.2), 2
    )
    near(
        shown(node_of("fractal2d", "vector2", flat + once)),
        sum,
        last,
        0,
        "fractal2d vector2",
        1e-3,
    )
    var deep = perlin_noise(spot(20.3, 195.6, 20.2), 3)
    got = shown(
        node_of(
            "fractal3d",
            "vector4",
            place + input_of("octaves", "integer", "1"),
        ),
        port="outw",
    )
    near(got, deep, deep, deep, "fractal3d vector4", 1e-4)
    var cells = cell_noise_vec3(at, 3)
    near(
        shown(node_of("cellnoise3d", "vector3", place)),
        cells[0],
        cells[1],
        cells[2],
        "cellnoise3d vector3",
    )


def test_worley_noise_has_a_width() raises:
    var place = input_of("texcoord", "vector2", "1.3,2.6")
    var far = worley_noise(spot(1.3, 2.6), 2, 1, 2)
    near(
        shown(node_of("worleynoise2d", "vector2", place)),
        far[0],
        far[1],
        0,
        "two distances",
    )
    # One is a distance, and not its square.
    var one = sqrt(far[0])
    near(shown(node_of("worleynoise2d", "float", place)), one, one, one, "one")
    with assert_raises(contains="only a Worley style of zero is read"):
        _ = shown(
            node_of("worleynoise2d", "float", input_of("style", "integer", "1"))
        )


def test_random_numbers_and_colors() raises:
    var seed = input_of("seed", "integer", "3")
    var drawn = cell_noise(spot(0.3 * 4096, 3), 2) * 4 + 1
    near(
        shown(
            node_of(
                "randomfloat",
                "float",
                input_of("in", "float", "0.3")
                + input_of("min", "float", "1")
                + input_of("max", "float", "5")
                + seed,
            )
        ),
        drawn,
        drawn,
        drawn,
        "randomfloat",
    )
    # A whole number is not scaled.
    drawn = cell_noise(spot(7, 3), 2)
    near(
        shown(
            node_of(
                "randomfloat", "float", input_of("in", "integer", "7") + seed
            )
        ),
        drawn,
        drawn,
        drawn,
        "randomfloat of an integer",
    )
    # A brightness of one alone, and no saturation: white.
    var plain = input_of("saturationlow", "float", "0") + input_of(
        "saturationhigh", "float", "0"
    )
    near(shown(node_of("randomcolor", "color3", plain)), 1, 1, 1, "randomcolor")
    # The brightness is drawn at the seed moved by 1813.8, rounded up.
    var bright = cell_noise(spot(0.3 * 4096, 1817), 2)
    near(
        shown(
            node_of(
                "randomcolor",
                "color3",
                plain
                + input_of("in", "float", "0.3")
                + input_of("brightnesslow", "float", "0")
                + seed,
            )
        ),
        bright,
        bright,
        bright,
        "brightness",
    )


def picture() raises -> String:
    """Write an image, and return the input that names it."""
    Path(temporary_path("threemojo_mtlx_dot.png")).write_bytes(
        encode_png(Framebuffer(1, 1, Color(255, 255, 255)))
    )
    return input_of("file", "filename", "threemojo_mtlx_dot.png")


def test_images_are_read_from_the_bottom() raises:
    var file = picture()
    near(shown(node_of("image", "color3", file)), 0.25, 0.5, 0, "middle")
    near(
        shown(node_of("image", "color3", file), 0.25, 0.125),
        0.25,
        0.875,
        0,
        "from the bottom",
    )
    # Tiled: the scale, less the offset, by the sizes.
    near(
        shown(
            node_of(
                "tiledimage",
                "color3",
                file
                + input_of("uvtiling", "vector2", "2,2")
                + input_of("uvoffset", "vector2", "0.25,0.5")
                + input_of("realworldimagesize", "vector2", "0.5,1")
                + input_of("realworldtilesize", "vector2", "1,2"),
            ),
            0.25,
            0.375,
        ),
        0.5,
        0.5,
        0,
        "tiled",
    )
    # No file, or an empty one, is the default.
    var fallback = input_of("default", "color3", "0.1,0.2,0.3")
    near(shown(node_of("image", "color3", fallback)), 0.1, 0.2, 0.3, "none")
    near(
        shown(
            node_of(
                "image", "color3", fallback + input_of("file", "filename", "")
            )
        ),
        0.1,
        0.2,
        0.3,
        "empty",
    )
    near(
        shown(
            node_of("image", "vector2", input_of("default", "vector2", "1,2"))
        ),
        1,
        2,
        0,
        "two",
    )
    near(
        shown(node_of("image", "float", input_of("default", "float", "3"))),
        3,
        3,
        3,
        "one",
    )


def test_images_wrap_by_their_address_modes() raises:
    var file = picture()
    var assets = Assets()
    var body = (
        file
        + input_of("uaddressmode", "string", "mirror")
        + input_of("vaddressmode", "string", "clamp")
    )
    _ = read_materialx(
        '<materialx><nodegraph name="G">'
        + node_of("image", "color3", body)
        + '<output name="out" type="color3" nodename="n"'
        " /></nodegraph></materialx>",
        assets,
        temporary_path(""),
    )
    ref image = assets.textures.get(TextureId(0))
    assert_true(image.wrap_s == MIRROR)
    assert_true(image.wrap_t == CLAMP)
    # Outside the image, `constant` is the default.
    body = (
        file
        + input_of("uaddressmode", "string", "constant")
        + input_of("vaddressmode", "string", "constant")
        + input_of("default", "color3", "7,8,9")
    )
    var constant = node_of("image", "color3", body)
    near(shown(constant, 0.25, 0.5), 0.25, 0.5, 0, "inside")
    near(shown(constant, 1.25, 0.5), 7, 8, 9, "across")
    near(shown(constant, 0.25, -0.5), 7, 8, 9, "below")
    with assert_raises(contains="the address mode far is not one"):
        _ = shown(
            node_of(
                "image",
                "color3",
                file + input_of("uaddressmode", "string", "far"),
            )
        )


def test_an_image_from_three_sides() raises:
    var file = picture()
    var files = (
        file.replace('"file"', '"filex"')
        + file.replace('"file"', '"filey"')
        + file.replace('"file"', '"filez"')
    )
    var place = input_of("position", "vector3", "0.1,0.2,0.3")
    var up: List[String] = ["0", "1", "2"]
    var wants: List[Vector3] = [
        # Each side's coordinate, its second part from the top.
        Vector3(-0.2, 0.9, 0),
        Vector3(0.1, 0.8, 0),
        Vector3(0.1, 0.8, 0),
    ]
    for index in range(3):
        near(
            shown(
                node_of(
                    "triplanarprojection",
                    "color3",
                    files + place + input_of("upaxis", "integer", up[index]),
                )
            ),
            wants[index].x,
            wants[index].y,
            wants[index].z,
            up[index],
        )
    # A slanted normal mixes the sides by its square at a blend of a half.
    var slanted = (
        place
        + input_of("normal", "vector3", "1,2,2")
        + input_of("blend", "float", "0.5")
    )
    near(
        shown(node_of("triplanarprojection", "color3", files + slanted)),
        0.2 / 9 + 0.1 * 4 / 9 + 0.1 * 4 / 9,
        0.7 / 9 + 0.7 * 4 / 9 + 0.8 * 4 / 9,
        0,
        "slanted",
    )


comptime DOUBLER = """
  <nodedef name="ND_twice" node="twice" version="1.0" isdefaultversion="true">
    <input name="amount" type="float" value="0.5" />
    <input name="place" type="vector3" defaultgeomprop="Pworld" />
    <output name="big" type="color3" />
    <output name="small" type="float" />
  </nodedef>
  <nodegraph name="NG_twice" nodedef="ND_twice">
    <multiply name="m" type="float">
      <input name="in1" type="float" interfacename="amount" />
      <input name="in2" type="float" value="2" />
    </multiply>
    <multiply name="p" type="color3">
      <input name="in1" type="color3" interfacename="place" />
      <input name="in2" type="float" nodename="m" />
    </multiply>
    <output name="big" type="color3" nodename="p" />
    <output name="small" type="float" nodename="m" />
  </nodegraph>
  <nodedef name="ND_quad" node="quad" type="float">
    <input name="of" type="float" value="1" />
  </nodedef>
  <implementation name="IM_quad" nodedef="ND_quad" nodegraph="NG_quad" />
  <nodegraph name="NG_quad">
    <twice name="t" type="multioutput">
      <input name="amount" type="float" interfacename="of" />
    </twice>
    <twice name="u" type="multioutput">
      <input name="amount" type="float" nodename="t" output="small" />
    </twice>
    <output name="out" type="float" nodename="u" output="small" />
  </nodegraph>
  <nodedef name="ND_loop" node="loop" type="float" />
  <nodegraph name="NG_loop" nodedef="ND_loop">
    <loop name="again" type="float" />
    <output name="out" type="float" nodename="again" />
  </nodegraph>
  <nodedef name="ND_mute" node="mute" type="float" />
  <nodegraph name="NG_mute" nodedef="ND_mute">
    <add name="a" type="float"><input name="in1" type="float" interfacename="who" /></add>
    <output name="spoken" type="float" nodename="a" />
  </nodegraph>
  <nodedef name="ND_ask" node="ask" type="float" />
  <nodegraph name="NG_ask" nodedef="ND_ask">
    <add name="a" type="float"><input name="in1" type="float" interfacename="who" /></add>
    <output name="out" type="float" nodename="a" />
  </nodegraph>
"""


def test_a_node_that_a_graph_implements() raises:
    var amount = input_of("amount", "float", "3")
    # The first output, of the inputs given and of the ones left out.
    near(
        shown(node_of("twice", "color3", amount), outside=DOUBLER),
        6,
        12,
        18,
        "twice",
    )
    near(
        shown(node_of("twice", "color3", ""), outside=DOUBLER),
        1,
        2,
        3,
        "twice, left out",
    )
    near(
        shown(
            node_of("twice", "color3", amount), port="small", outside=DOUBLER
        ),
        6,
        6,
        6,
        "small",
    )
    near(
        shown(node_of("twice", "color3", amount), port="outy", outside=DOUBLER),
        12,
        12,
        12,
        "a channel of the first",
    )
    # One in another, each with inputs of its own.
    near(
        shown(
            node_of("quad", "float", input_of("of", "float", "5")),
            outside=DOUBLER,
        ),
        20,
        20,
        20,
        "quad",
    )
    near(
        shown(node_of("quad", "float", ""), outside=DOUBLER),
        4,
        4,
        4,
        "quad, left out",
    )
    # By its nodedef's name, by its version, and with a type that differs.
    var named = '<twice name="n" type="color3" nodedef="ND_twice" />'
    near(shown(named, outside=DOUBLER), 1, 2, 3, "by name")
    var dated = '<twice name="n" type="color3" version="1.0" />'
    near(shown(dated, outside=DOUBLER), 1, 2, 3, "by version")
    var whole = node_of("twice", "color3", input_of("amount", "integer", "2"))
    near(shown(whole, outside=DOUBLER), 4, 8, 12, "loosely")
    with assert_raises(contains="the node twice is not read"):
        _ = shown(
            '<twice name="n" type="color3" version="2.0" />', outside=DOUBLER
        )
    with assert_raises(contains="the node quad is not read"):
        _ = shown(node_of("quad", "color3", ""), outside=DOUBLER)
    with assert_raises(contains="uses the node it implements"):
        _ = shown(node_of("loop", "float", ""), outside=DOUBLER)
    with assert_raises(contains="the graph of mute has no output out"):
        _ = shown(node_of("mute", "float", ""), outside=DOUBLER)
    with assert_raises(contains="nothing is named who"):
        _ = shown(node_of("ask", "float", ""), outside=DOUBLER)
    # An input that the nodedef does not declare changes nothing.
    near(
        shown(
            node_of("twice", "color3", amount + input_of("odd", "float", "9")),
            outside=DOUBLER,
        ),
        6,
        12,
        18,
        "an input of its own",
    )
    # Two outputs of one node read one scope: 2 * 3, and 2 * 2 * 3.
    near(
        shown(
            '<twice name="t" type="multioutput">'
            + amount
            + "</twice>"
            + node_of(
                "add",
                "color3",
                (
                    '<input name="in1" type="color3" nodename="t" output="big"'
                    ' /><input name="in2" type="float" nodename="t"'
                    ' output="small" />'
                ),
            ),
            outside=DOUBLER,
        ),
        12,
        18,
        24,
        "two outputs",
    )
    # Such a graph is not a material of its own.
    var assets = Assets()
    var none = read_materialx("<materialx>" + DOUBLER + "</materialx>", assets)
    assert_equal(len(none.ids), 0)


def test_which_graph_implements_a_node() raises:
    # The first graph of a nodedef is its implementation, and a nodedef that
    # only other source implements has none.
    var graphs = (
        '<nodedef name="ND_h" node="host" type="float" />'
        '<nodedef name="ND_s" node="shaded" type="float" />'
        '<implementation name="IM_s" nodedef="ND_s" file="shaded.glsl" />'
        '<nodedef name="ND_a" node="aged" type="float" version="2.0" />'
    )
    for entry in ["h:0.25", "h:0.75", "a:0.5"]:
        var parts = String(entry).split(":")
        graphs += (
            '<nodegraph name="NG_'
            + String(parts[1])
            + '" nodedef="ND_'
            + String(parts[0])
            + '"><constant name="c" type="float">'
            + input_of("value", "float", String(parts[1]))
            + '</constant><output name="out" type="float" nodename="c" />'
            + "</nodegraph>"
        )
    var first = shown(node_of("host", "float", ""), outside=graphs)
    near(first, 0.25, 0.25, 0.25, "the first")
    with assert_raises(contains="the node shaded is not read"):
        _ = shown(node_of("shaded", "float", ""), outside=graphs)
    # A version that is not the default must be asked for.
    var dated = '<aged name="n" type="float" version="2.0" />'
    near(shown(dated, outside=graphs), 0.5, 0.5, 0.5, "asked for")
    with assert_raises(contains="the node aged is not read"):
        _ = shown(node_of("aged", "float", ""), outside=graphs)


comptime IMAGED = """
  <nodedef name="ND_pic" node="pic" type="color3">
    <input name="from" type="filename" value="threemojo_mtlx_dot.png" />
  </nodedef>
  <nodegraph name="NG_pic" nodedef="ND_pic">
    <image name="i" type="color3">
      <input name="file" type="filename" interfacename="from" />
    </image>
    <output name="out" type="color3" nodename="i" />
  </nodegraph>
"""


def test_an_image_whose_file_an_interface_names() raises:
    var file = picture().replace('"file"', '"from"')
    near(
        shown(node_of("pic", "color3", file), outside=IMAGED),
        0.25,
        0.5,
        0,
        "given",
    )
    near(
        shown(node_of("pic", "color3", ""), outside=IMAGED),
        0.25,
        0.5,
        0,
        "left out",
    )
    # A plain graph's inputs name each other.
    var chain = (
        file
        + '<input name="round" type="float" interfacename="about" />'
        + '<input name="about" type="float" interfacename="round" />'
        + '<image name="n" type="color3"><input name="file" type="filename"'
        ' interfacename="from" /></image>'
    )
    near(shown(chain), 0.25, 0.5, 0, "graph input")
    with assert_raises(contains="must be a value"):
        _ = shown(
            chain.replace('"n"', '"k"')
            + '<extract name="n" type="float"><input name="index"'
            ' type="integer" interfacename="round" /></extract>'
        )
    with assert_raises(contains="must be a value"):
        _ = shown(
            '<extract name="n" type="float"><input name="index"'
            ' type="integer" interfacename="nobody" /></extract>'
        )
    # An input that names itself has no value.
    with assert_raises(contains="must be a value"):
        _ = shown(
            '<input name="self" type="integer" interfacename="self" />'
            '<extract name="n" type="float"><input name="index"'
            ' type="integer" interfacename="self" /></extract>'
        )
    with assert_raises(contains="is an input of itself"):
        _ = shown(
            '<dot name="n" type="float"><input name="in" type="float"'
            ' nodename="n" /></dot>'
        )


def surfaced(shader: String, mut assets: Assets) raises -> Material:
    """Return the material of a shader named `S`."""
    var read = read_materialx(
        "<materialx>"
        + shader
        + '<surfacematerial name="M" type="material"><input'
        ' name="surfaceshader" type="surfaceshader" nodename="S" /><input'
        ' name="backsurfaceshader" type="surfaceshader" nodename="gone"'
        ' /><input name="displacementshader" type="displacementshader"'
        ' nodename="D" /></surfacematerial></materialx>',
        assets,
    )
    return assets.materials.get(read.ids[0]).copy()


def surface_of(tag: String, body: String) -> String:
    """Return a shader named `S`."""
    return (
        "<" + tag + ' name="S" type="surfaceshader">' + body + "</" + tag + ">"
    )


def lane(
    assets: Assets, material: Material, output: NodeOutput
) raises -> SIMD[DType.float32, 4]:
    """Return what a material's program gives an output."""
    ref program = assets.programs.get(material.nodes)
    return run_nodes(_Echo(program), output, at_uv(0.25, 0.5))


def test_a_gltf_surface() raises:
    var assets = Assets()
    var material = surfaced(
        surface_of(
            "gltf_pbr",
            input_of("base_color", "color3", "0.5,0.25,0")
            + input_of("metallic", "float", "0.25")
            + input_of("roughness", "float", "0.75")
            + input_of("occlusion", "float", "0.5")
            + input_of("transmission", "float", "0.5")
            + input_of("specular", "float", "0.6")
            + input_of("ior", "float", "1.3")
            + input_of("alpha", "float", "0.4")
            + input_of("alpha_mode", "integer", "2")
            + input_of("iridescence", "float", "0.7")
            + input_of("sheen_color", "color3", "1,0,1")
            + input_of("sheen_roughness", "float", "0.2")
            + input_of("clearcoat", "float", "0.3")
            + input_of("clearcoat_roughness", "float", "0.1")
            + input_of("emissive", "color3", "0,1,0")
            + input_of("emissive_strength", "float", "3")
            + input_of("attenuation_color", "color3", "1,0,0")
            + input_of("thickness", "float", "0.2")
            + input_of("dispersion", "float", "0.9")
            + input_of("anisotropy_strength", "float", "0.8")
            + input_of("anisotropy_rotation", "float", "1.5"),
        ),
        assets,
    )
    assert_true(material.kind == PHYSICAL)
    near(lane(assets, material, COLOR_NODE), 0.5, 0.25, 0, "color")
    near(lane(assets, material, EMISSIVE_NODE), 0, 3, 0, "glow")
    assert_almost_equal(lane(assets, material, AO_NODE)[0], 0.5)
    assert_almost_equal(lane(assets, material, OPACITY_NODE)[0], 0.4)
    assert_true(material.transparent)
    assert_true(material.side == DOUBLE_SIDE)
    assert_almost_equal(material.metalness, 0.25)
    assert_almost_equal(material.roughness, 0.75)
    assert_almost_equal(material.transmission, 0.5)
    assert_almost_equal(material.specular_intensity, 0.6)
    assert_almost_equal(material.ior, 1.3)
    assert_almost_equal(material.iridescence, 0.7)
    assert_almost_equal(material.iridescence_ior, 1.3)
    assert_almost_equal(
        material.iridescence_thickness_minimum.to(NANOMETER), 100, atol=1e-3
    )
    assert_equal(material.sheen, 1)
    assert_equal(material.sheen_color.hex(), 0xFF00FF)
    assert_almost_equal(material.sheen_roughness, 0.2)
    assert_almost_equal(material.clearcoat, 0.3)
    assert_almost_equal(material.clearcoat_roughness, 0.1)
    assert_equal(material.attenuation_color.hex(), 0xFF0000)
    # A color with no distance is absorbed in a meter.
    assert_almost_equal(material.attenuation_distance.to(METER), 1)
    assert_almost_equal(material.thickness.to(METER), 0.2)
    assert_almost_equal(material.dispersion, 0.9)
    assert_almost_equal(material.anisotropy, 0.8)
    assert_almost_equal(material.anisotropy_rotation.to(RADIAN), 1.5)


def test_the_alpha_modes_of_a_gltf_surface() raises:
    var assets = Assets()
    var alpha = input_of("alpha", "float", "0.4")
    var opaque = surfaced(surface_of("gltf_pbr", alpha), assets)
    assert_false(opaque.transparent)
    assert_false(assets.programs.get(opaque.nodes).has(OPACITY_NODE))
    var masked = surfaced(
        surface_of(
            "gltf_pbr",
            alpha
            + input_of("alpha_mode", "integer", "1")
            + input_of("attenuation_distance", "float", "2"),
        ),
        assets,
    )
    assert_false(masked.transparent)
    assert_almost_equal(masked.alpha_test, 0.5)
    assert_almost_equal(lane(assets, masked, OPACITY_NODE)[0], 0.4)
    assert_almost_equal(masked.attenuation_distance.to(METER), 2)
    var solid = surfaced(
        surface_of("gltf_pbr", input_of("alpha_mode", "integer", "2")), assets
    )
    assert_false(solid.transparent)


def test_an_open_pbr_surface() raises:
    var assets = Assets()
    var body = (
        input_of("base_weight", "float", "0.5")
        + input_of("base_color", "color3", "0.5,0.25,1")
        + input_of("base_metalness", "float", "0.1")
        + input_of("specular_weight", "float", "0.9")
        + input_of("specular_roughness_anisotropy", "float", "0.35")
        + input_of("coat_weight", "float", "0.5")
        + input_of("coat_ior", "float", "1.4")
        + input_of("coat_roughness", "float", "0.15")
        + input_of("fuzz_weight", "float", "0.6")
        + input_of("fuzz_color", "color3", "0,1,1")
        + input_of("fuzz_roughness", "float", "0.25")
        + input_of("transmission_weight", "float", "0.8")
        + input_of("transmission_color", "color3", "0,0,1")
        + input_of("transmission_depth", "float", "3")
        + input_of("transmission_dispersion_scale", "float", "0.5")
        + input_of("transmission_dispersion_abbe_number", "float", "40")
        + input_of("geometry_opacity", "float", "0.5")
        + input_of("thin_film_weight", "float", "0.3")
        + input_of("emission_color", "color3", "1,0,0")
        + input_of("emission_luminance", "float", "2")
    )
    var material = surfaced(surface_of("open_pbr_surface", body), assets)
    near(lane(assets, material, COLOR_NODE), 0.25, 0.125, 0.5, "color")
    near(lane(assets, material, EMISSIVE_NODE), 2, 0, 0, "glow")
    assert_almost_equal(lane(assets, material, OPACITY_NODE)[0], 0.5)
    assert_almost_equal(material.metalness, 0.1)
    assert_almost_equal(material.specular_intensity, 0.9)
    assert_almost_equal(material.roughness, 0.3)
    assert_almost_equal(material.anisotropy, 0.35)
    # Half of (0.4 / 2.4) squared, over 0.04.
    assert_almost_equal(material.clearcoat, 0.347222, atol=1e-5)
    assert_almost_equal(material.clearcoat_roughness, 0.15)
    assert_almost_equal(material.sheen, 0.6)
    assert_equal(material.sheen_color.hex(), 0x00FFFF)
    assert_almost_equal(material.sheen_roughness, 0.125, atol=1e-5)
    assert_almost_equal(material.transmission, 0.8)
    assert_equal(material.attenuation_color.hex(), 0x0000FF)
    assert_almost_equal(material.attenuation_distance.to(METER), 3)
    assert_almost_equal(material.thickness.to(METER), 3)
    assert_almost_equal(material.dispersion, 0.25)
    assert_true(material.transparent)
    assert_almost_equal(material.iridescence, 0.3)
    assert_almost_equal(material.iridescence_ior, 1.4)
    assert_almost_equal(
        material.iridescence_thickness_maximum.to(NANOMETER), 500, atol=1e-3
    )
    # A thin wall has no thickness, and no depth is a thickness of one.
    var thin = surfaced(
        surface_of(
            "open_pbr_surface",
            body + input_of("geometry_thin_walled", "boolean", "true"),
        ),
        assets,
    )
    assert_equal(thin.thickness.to(METER), 0)
    var shallow = surfaced(
        surface_of(
            "open_pbr_surface", input_of("transmission_weight", "float", "1")
        ),
        assets,
    )
    assert_almost_equal(shallow.thickness.to(METER), 1)
    var plain = surfaced(surface_of("open_pbr_surface", ""), assets)
    assert_false(plain.transparent)
    assert_equal(plain.clearcoat, 0)
    assert_equal(plain.metalness, 0)
    with assert_raises(contains="geometry_coat_normal, is not read"):
        _ = surfaced(
            surface_of(
                "open_pbr_surface",
                input_of("geometry_coat_normal", "vector3", "0,0,1"),
            ),
            assets,
        )


def test_an_unlit_surface() raises:
    var assets = Assets()
    var plain = surfaced(
        surface_of(
            "surface_unlit",
            input_of("emission", "float", "0.5")
            + input_of("emission_color", "color3", "1,0.5,0"),
        ),
        assets,
    )
    assert_true(plain.kind == BASIC)
    assert_false(plain.transparent)
    near(lane(assets, plain, COLOR_NODE), 0.5, 0.25, 0, "plain")
    assert_false(assets.programs.get(plain.nodes).has(OPACITY_NODE))
    var clear = surfaced(
        surface_of(
            "surface_unlit",
            input_of("opacity", "float", "0.25")
            + input_of("transmission", "float", "1")
            + input_of("transmission_color", "color3", "0,0.5,1"),
        ),
        assets,
    )
    near(lane(assets, clear, COLOR_NODE), 0.25, 0.25, 0.25, "covered")
    # One less the mean of what passes: 0.75, 0.875 and 1.
    assert_almost_equal(lane(assets, clear, OPACITY_NODE)[0], 0.125, atol=1e-6)
    assert_true(clear.transparent)
    assert_true(
        clear.blending
        == custom_blending(ONE_FACTOR, ONE_MINUS_SRC_ALPHA_FACTOR)
    )
    var passing = surfaced(
        surface_of("surface_unlit", input_of("transmission", "float", "1")),
        assets,
    )
    assert_true(passing.transparent)


def test_a_displacement_moves_the_vertices() raises:
    var plain = surface_of("standard_surface", "")
    var scaled = input_of("scale", "float", "2")
    var assets = Assets()
    var high = surfaced(
        plain
        + '<displacement name="D" type="displacementshader">'
        + input_of("displacement", "float", "0.25")
        + scaled
        + "</displacement>",
        assets,
    )
    near(lane(assets, high, POSITION_NODE), 1, 2, 3.5, "along the normal")
    # A vector's last part is along the normal.
    var bent = surfaced(
        plain
        + '<displacement name="D" type="displacementshader">'
        + input_of("displacement", "vector3", "5,6,0.5")
        + scaled
        + "</displacement>",
        assets,
    )
    near(lane(assets, bent, POSITION_NODE), 1, 2, 4, "a vector")
    var flat = surfaced(
        plain + '<displacement name="D" type="displacementshader" />', assets
    )
    assert_false(assets.programs.get(flat.nodes).has(POSITION_NODE))
    # A graph reads the vertex: its place and its normal before the mesh's.
    var waves = surfaced(
        plain
        + '<position name="p" type="vector3" />'
        + '<normal name="q" type="vector3" />'
        + '<dotproduct name="w" type="float"><input name="in1" type="vector3"'
        ' nodename="p" /><input name="in2" type="vector3" nodename="q"'
        " /></dotproduct>"
        + '<displacement name="D" type="displacementshader"><input'
        ' name="displacement" type="float" nodename="w" /></displacement>',
        assets,
    )
    near(lane(assets, waves, POSITION_NODE), 1, 2, 6, "waves")
    # A vertex has no slope, so it has no tangent.
    for name in ["Tworld", "Bworld"]:
        with assert_raises(contains="the property " + String(name)):
            _ = surfaced(
                plain
                + '<geompropvalue name="t" type="vector3">'
                + input_of("geomprop", "string", String(name))
                + '</geompropvalue><displacement name="D"'
                ' type="displacementshader"><input name="displacement"'
                ' type="vector3" nodename="t" /></displacement>',
                assets,
            )


def test_a_graph_drives_a_surface() raises:
    var assets = Assets()
    var driven = (
        '<constant name="c" type="float">'
        + input_of("value", "float", "0.5")
        + "</constant>"
    )
    var by = String(' type="float" nodename="c" />')
    var material = surfaced(
        driven
        + surface_of(
            "gltf_pbr",
            '<input name="roughness"'
            + by
            + '<input name="metallic"'
            + by
            + '<input name="alpha"'
            + by
            + '<input name="occlusion"'
            + by
            + input_of("alpha_mode", "integer", "2")
            + input_of("normal", "vector3", "1,0,0"),
        ),
        assets,
    )
    assert_almost_equal(lane(assets, material, ROUGHNESS_NODE)[0], 0.5)
    assert_almost_equal(lane(assets, material, METALNESS_NODE)[0], 0.5)
    assert_almost_equal(lane(assets, material, OPACITY_NODE)[0], 0.5)
    assert_almost_equal(lane(assets, material, AO_NODE)[0], 0.5)
    near(lane(assets, material, NORMAL_NODE), 1, 0, -1, "normal")
    with assert_raises(contains="coat_normal, is not read"):
        _ = surfaced(
            surface_of(
                "standard_surface", input_of("coat_normal", "vector3", "0,0,1")
            ),
            assets,
        )


comptime WRAPPED = """<materialx>
  <nodedef name="ND_paint" node="paint" type="surfaceshader">
    <input name="tint" type="color3" value="0,1,0" />
    <input name="shine" type="float" value="0.25" />
  </nodedef>
  <nodegraph name="NG_paint" nodedef="ND_paint">
    <gltf_pbr name="g" type="surfaceshader">
      <input name="base_color" type="color3" interfacename="tint" />
      <input name="roughness" type="float" interfacename="shine" />
      <input name="metallic" type="float" value="0" />
    </gltf_pbr>
    <output name="out" type="surfaceshader" nodename="g" />
  </nodegraph>
  <nodegraph name="NG_ready">
    <paint name="p" type="surfaceshader">
      <input name="tint" type="color3" value="0,0,1" />
    </paint>
    <output name="shader" type="surfaceshader" nodename="p" />
  </nodegraph>
  <nodegraph name="NG_bare" />
  <nodegraph name="NG_round">
    <output name="out" type="surfaceshader" nodename="out" />
  </nodegraph>
  <paint name="direct" type="surfaceshader" />
  <surfacematerial name="A" type="material">
    <input name="surfaceshader" type="surfaceshader" nodename="direct" />
  </surfacematerial>
  <surfacematerial name="B" type="material">
    <input name="surfaceshader" type="surfaceshader" nodegraph="NG_ready" />
  </surfacematerial>
  <surfacematerial name="C" type="material">
    <input name="surfaceshader" type="surfaceshader" nodegraph="NG_ready" output="shader" />
  </surfacematerial>
  <surfacematerial name="D" type="material">
    <input name="surfaceshader" type="surfaceshader" nodegraph="NG_bare" />
  </surfacematerial>
  <surfacematerial name="E" type="material">
    <input name="surfaceshader" type="surfaceshader" nodegraph="NG_round" />
  </surfacematerial>
  <surfacematerial name="F" type="material">
    <input name="surfaceshader" type="surfaceshader" nodegraph="NG_gone" />
  </surfacematerial>
</materialx>
"""


def test_a_shader_that_a_graph_implements() raises:
    var assets = Assets()
    var read = read_materialx(WRAPPED, assets)
    assert_equal(len(read.ids), 6)
    var direct = assets.materials.get(read.ids[0]).copy()
    near(lane(assets, direct, COLOR_NODE), 0, 1, 0, "the default")
    assert_almost_equal(direct.roughness, 0.25)
    for index in range(1, 3):
        var ready = assets.materials.get(read.ids[index]).copy()
        near(lane(assets, ready, COLOR_NODE), 0, 0, 1, "the first output")
        assert_almost_equal(ready.roughness, 0.25)
    # A graph with no output, one that names itself, and none at all.
    for index in range(3, 6):
        assert_true(assets.materials.get(read.ids[index]).nodes == NO_NODES)


struct _Slope(NodeSource):
    """A program on a triangle whose first coordinate grows along world y
    and whose second grows along minus x, seen from plus z. One pixel to
    the right adds a quarter to the first, and one up to the second."""

    var code: List[Float32]
    # One, or minus one to see the back.
    var side: Float32

    def __init__(out self, program: NodeProgram, side: Float32):
        self.code = program.code.copy()
        self.side = side

    def word(self, at: Int) -> Float32:
        return self.code[at]

    def sample(self, slot: Int, u: Float32, v: Float32) -> FloatColor:
        return FloatColor(u, v, Float32(slot))

    def sample_level(
        self, slot: Int, u: Float32, v: Float32, level: Float32
    ) -> FloatColor:
        return FloatColor(u, v, Float32(slot))

    def fetch(self, slot: Int, x: Int, y: Int, level: Int) -> FloatColor:
        return FloatColor(0, 0, Float32(slot))

    def size(self, slot: Int, level: Int) -> SIMD[DType.float32, 4]:
        return SIMD[DType.float32, 4](0)

    def shares(self, context: NodeContext) -> SIMD[DType.float32, 4]:
        if context == AT_RIGHT:
            return SIMD[DType.float32, 4](0.25, 0.5, 0.25, 0)
        if context == AT_UP:
            return SIMD[DType.float32, 4](0.25, 0.25, 0.5, 0)
        return SIMD[DType.float32, 4](0.5, 0.25, 0.25, 0)

    def frag_coord(self, context: NodeContext) -> SIMD[DType.float32, 4]:
        return SIMD[DType.float32, 4](0, 0, 0, 1)

    def seen_from_behind(self) -> Bool:
        return self.side < 0

    def corner(self, context: NodeContext) -> NodeInputs:
        var none = Vector3(0, 0, 0)
        var normal = Vector3(0, 0, self.side)
        if context == CORNER_B:
            return NodeInputs(1, 0, Vector3(0, 4, 0), normal, none, none, True)
        if context == CORNER_C:
            return NodeInputs(0, 1, Vector3(-4, 0, 0), normal, none, none, True)
        return NodeInputs(0, 0, none, normal, none, none, True)


def sloped(nodes: String, side: Float32 = 1) raises -> SIMD[DType.float32, 4]:
    """Return what a graph's node `n` gives on the sloped triangle."""
    var assets = Assets()
    var read = read_materialx(
        '<materialx><nodegraph name="G">'
        + nodes
        + '<output name="out" type="color3" nodename="n"'
        + " /></nodegraph></materialx>",
        assets,
    )
    ref program = assets.programs.get(assets.materials.get(read.ids[0]).nodes)
    var at = NodeInputs(
        0.25,
        0.25,
        Vector3(-1, 1, 0),
        Vector3(0, 0, side),
        Vector3(0, 0, 0),
        Vector3(0, 0, 0),
        True,
    )
    return run_nodes(_Slope(program, side), COLOR_NODE, at)


# The first coordinate times 32, whose slope the filter's 1/16 brings to a
# half, as the input of a node.
comptime CLIMB = (
    '<texcoord name="uv" type="vector2" /><multiply name="h" type="float">'
    '<input name="in1" type="float" nodename="uv" output="outx" />'
    '<input name="in2" type="float" value="32" /></multiply>'
)


def test_the_tangents_follow_the_coordinates() raises:
    var world = input_of("space", "string", "world")
    near(sloped(node_of("tangent", "vector3", world)), 0, 1, 0, "tangent")
    near(sloped(node_of("bitangent", "vector3", world)), -1, 0, 0, "bitangent")
    # From behind, the normal is turned round and the tangent stays.
    near(sloped(node_of("tangent", "vector3", world), -1), 0, 1, 0, "back")
    near(sloped(node_of("bitangent", "vector3", world), -1), 1, 0, 0, "back")
    for tag in ["tangent", "bitangent"]:
        with assert_raises(contains="object is not read"):
            _ = sloped(node_of(tag, "vector3", ""))


def test_a_normal_map_turns_from_the_tangents() raises:
    # The library's default texel is the normal.
    near(sloped(node_of("normalmap", "vector3", "")), 0, 0, 1, "default")
    var half = Float32(0.70710677)
    near(
        sloped(
            node_of("normalmap", "vector3", input_of("in", "vector3", "1,.5,1"))
        ),
        0,
        half,
        half,
        "along the tangent",
    )
    near(
        sloped(
            node_of("normalmap", "vector3", input_of("in", "vector3", ".5,1,1"))
        ),
        -half,
        0,
        half,
        "along the bitangent",
    )
    # A scale of each axis, and a frame of its own.
    near(
        shown(
            node_of(
                "normalmap",
                "vector3",
                input_of("in", "vector3", "1,1,1")
                + input_of("scale", "vector2", "2,-2")
                + input_of("normal", "vector3", "1,0,0")
                + input_of("tangent", "vector3", "0,1,0")
                + input_of("bitangent", "vector3", "0,0,1"),
            )
        ),
        1.0 / 3.0,
        2.0 / 3.0,
        -2.0 / 3.0,
        "scaled",
    )
    # A black texel is no texel.
    near(
        sloped(
            node_of("normalmap", "vector3", input_of("in", "vector3", "0,0,0"))
        ),
        0,
        0,
        1,
        "black",
    )


def test_a_height_becomes_a_normal() raises:
    var height = '<input name="in" type="float" nodename="h" />'
    near(
        sloped(CLIMB + node_of("heighttonormal", "vector3", height)),
        0.0527864,
        0.5,
        0.7236068,
        "a climb",
    )
    # Coordinates the other way round climb down, and stay in front.
    var turned = (
        '<multiply name="t" type="vector2"><input name="in1" type="vector2"'
        ' nodename="uv" /><input name="in2" type="vector2" value="-1,1"'
        " /></multiply>"
    )
    near(
        sloped(
            CLIMB
            + turned
            + node_of(
                "heighttonormal",
                "vector3",
                height
                + input_of("scale", "float", "1")
                + '<input name="texcoord" type="vector2" nodename="t" />',
            )
        ),
        0.9472136,
        0.5,
        0.7236068,
        "mirrored",
    )
    # Coordinates that do not change give no slope.
    near(
        sloped(
            CLIMB
            + node_of(
                "heighttonormal",
                "vector3",
                height + input_of("texcoord", "vector2", "0,0"),
            )
        ),
        0.5,
        0.5,
        1,
        "flat",
    )
    near(
        sloped(
            CLIMB
            + node_of(
                "bump",
                "vector3",
                '<input name="height" type="float" nodename="h" />',
            )
        ),
        0,
        -0.8944272,
        0.4472136,
        "bump",
    )


def test_a_ramp_of_colors() raises:
    # The library's default is black to white, smooth.
    near(shown(node_of("ramp", "color4", "")), 0.15625, 0.15625, 0.15625, "")
    var three = (
        input_of("num_intervals", "integer", "3")
        + input_of("interval2", "float", "0.5")
        + input_of("color1", "color4", "1,0,0,1")
        + input_of("color2", "color4", "0,1,0,1")
        + input_of("color3", "color4", "0,0,1,1")
    )
    var smooth = node_of("ramp", "color4", three)
    near(shown(smooth, 0.125), 0.84375, 0.15625, 0, "smooth")
    near(shown(smooth, 0), 1, 0, 0, "the start")
    near(shown(smooth, 2), 0, 0, 1, "past the end")
    var linear = three + input_of("interpolation", "integer", "0")
    near(shown(node_of("ramp", "color4", linear)), 0.5, 0.5, 0, "linear")
    near(shown(node_of("ramp", "color4", linear), 0.75), 0, 0.5, 0.5, "second")
    var step = node_of(
        "ramp", "color4", three + input_of("interpolation", "integer", "2")
    )
    near(shown(step, 0.25), 1, 0, 0, "before the step")
    near(shown(step, 0.5), 0, 1, 0, "at the step")
    # One interval has no second color.
    near(
        shown(
            node_of(
                "ramp",
                "color4",
                input_of("num_intervals", "integer", "1")
                + input_of("color1", "color4", "0.25,0.5,0.75,1"),
            )
        ),
        0.25,
        0.5,
        0.75,
        "one",
    )
    # From the center out, round it, and in a square.
    var gray = input_of("interpolation", "integer", "0")
    var kinds: List[String] = ["1", "2", "2", "3"]
    var us: List[Float32] = [0.75, 0.75, 0.5, 0.625]
    var vs: List[Float32] = [0.5, 0.5, 0.75, 0.875]
    var found: List[Float32] = [0.5, 0.5, 0.75, 0.75]
    for index in range(4):
        near(
            shown(
                node_of(
                    "ramp",
                    "color4",
                    gray + input_of("type", "integer", kinds[index]),
                ),
                us[index],
                vs[index],
            ),
            found[index],
            found[index],
            found[index],
            "type " + kinds[index],
        )


def test_one_interval_of_a_ramp() raises:
    # A default place is at the low end, which keeps the color before.
    near(shown(node_of("ramp_gradient", "color4", "")), 0, 0, 0, "default")
    var colors = input_of("prev_color", "color4", "0.1,0.2,0.3,1") + input_of(
        "interpolation", "integer", "0"
    )
    var here = colors + input_of("x", "float", "0.75")
    near(
        shown(node_of("ramp_gradient", "color4", here)), 0.75, 0.75, 0.75, "in"
    )
    near(
        shown(
            node_of(
                "ramp_gradient",
                "color4",
                here + input_of("interval1", "float", "0.8"),
            )
        ),
        0.1,
        0.2,
        0.3,
        "before",
    )
    near(
        shown(
            node_of(
                "ramp_gradient",
                "color4",
                here + input_of("interval_num", "integer", "2"),
            )
        ),
        0.1,
        0.2,
        0.3,
        "past the count",
    )


def test_a_transform_in_one_space() raises:
    var three = input_of("in", "vector3", "3,0,4")
    near(
        shown(node_of("transformnormal", "vector3", three)), 0.6, 0, 0.8, "unit"
    )
    var object = input_of("fromspace", "string", "model") + input_of(
        "tospace", "string", "object"
    )
    near(
        shown(node_of("transformvector", "vector3", three + object)),
        3,
        0,
        4,
        "vector",
    )
    near(shown(node_of("transformpoint", "vector3", three)), 3, 0, 4, "point")
    for tag in ["transformnormal", "transformpoint", "transformvector"]:
        with assert_raises(contains="from one space to another is not read"):
            _ = shown(
                node_of(tag, "vector3", input_of("tospace", "string", "object"))
            )


def test_the_matrix_nodes() raises:
    # A matrix value is a column at a time.
    var moved = input_of("mat", "matrix33", "1,0,0, 0,1,0, 5,6,1")
    near(
        shown(
            node_of(
                "transformmatrix",
                "vector2",
                input_of("in", "vector2", "1,2") + moved,
            )
        ),
        6,
        8,
        0,
        "vector2",
    )
    var wide = input_of("mat", "matrix44", "1,0,0,0,0,1,0,0,0,0,1,0,10,20,30,1")
    near(
        shown(
            node_of(
                "transformmatrix",
                "vector3",
                input_of("in", "vector3", "1,2,3") + wide,
            )
        ),
        11,
        22,
        33,
        "vector3",
    )
    near(
        shown(
            node_of(
                "transformmatrix",
                "vector2",
                input_of("in", "vector2", "1,2") + wide,
            )
        ),
        11,
        22,
        0,
        "vector2 and a matrix44",
    )
    near(
        shown(
            node_of(
                "transformmatrix",
                "vector4",
                input_of("in", "vector4", "1,2,3,0") + wide,
            )
        ),
        1,
        2,
        3,
        "vector4",
    )
    # With no matrix, or one of too few numbers, the identity.
    for matrix in ["", input_of("mat", "matrix33", "2,3")]:
        near(
            shown(
                node_of(
                    "transformmatrix",
                    "vector3",
                    input_of("in", "vector3", "1,2,3") + matrix,
                )
            ),
            1,
            2,
            3,
            "identity",
        )
    var value = input_of("in", "matrix33", "1,2,3,4,5,6,7,8,10")
    near(shown(node_of("determinant", "float", value)), -3, -3, -3, "size")
    near(shown(node_of("determinant", "float", "")), 1, 1, 1, "one")

    var by = '<input name="mat" type="matrix33" nodename="m" />'
    var turned = value.replace(
        "<input", '<transpose name="m" type="matrix33"><input'
    )
    turned += "</transpose>"
    var times = input_of("in", "vector3", "1,2,3") + by
    near(
        shown(turned + node_of("transformmatrix", "vector3", times)),
        14,
        32,
        53,
        "transpose",
    )
    var back = turned.replace("transpose", "invertmatrix")
    times = input_of("in", "vector3", "30,36,45") + by
    near(
        shown(back + node_of("transformmatrix", "vector3", times)),
        1,
        2,
        3,
        "inverse",
        1e-3,
    )
    # A value with no inverse gives the identity.
    # So does one of too few numbers.
    for flat in ["0,0,0,0,0,0,0,0,0", "1,2,3,4,5,6,7,8,9", "2,3"]:
        near(
            shown(
                back.replace("1,2,3,4,5,6,7,8,10", String(flat))
                + node_of("transformmatrix", "vector3", times)
            ),
            30,
            36,
            45,
            "no inverse",
        )
    # Of nothing, and of a matrix that a node makes.
    near(
        shown(
            '<invertmatrix name="m" type="matrix33" />'
            + node_of("transformmatrix", "vector3", times)
        ),
        30,
        36,
        45,
        "inverse of nothing",
    )


def test_a_matrix_is_made_of_its_columns() raises:
    var made = (
        '<creatematrix name="c" type="matrix33"><input name="in1"'
        ' type="vector3" value="0,2,0" /><input name="in2" type="vector3"'
        ' value="4,0,0" /></creatematrix>'
    )
    var by = '<input name="mat" type="matrix33" nodename="c" />'
    var point = input_of("in", "vector3", "1,2,3")
    near(
        shown(made + node_of("transformmatrix", "vector3", point + by)),
        8,
        2,
        3,
        "columns",
    )
    near(
        shown(
            made
            + '<invertmatrix name="i" type="matrix33"><input name="in"'
            ' type="matrix33" nodename="c" /></invertmatrix>'
            + node_of(
                "transformmatrix",
                "vector3",
                input_of("in", "vector3", "8,2,3") + by.replace('"c"', '"i"'),
            )
        ),
        1,
        2,
        3,
        "inverse",
    )
    # Four columns of three numbers have zeros and one for the last row.
    var wide = (
        '<creatematrix name="c" type="matrix44"><input name="in1"'
        ' type="vector3" value="2,0,0" /><input name="in4" type="vector3"'
        ' value="10,20,30" /></creatematrix>'
    )
    near(
        shown(wide + node_of("transformmatrix", "vector3", point + by)),
        12,
        22,
        33,
        "moved",
    )
    # Four columns of four numbers are used as they are: the last number of
    # the first column moves `w`, which the vector3 drops.
    var full = (
        '<creatematrix name="c" type="matrix44">'
        + input_of("in1", "vector4", "2,0,0,7")
        + input_of("in4", "vector4", "10,20,30,2")
        + "</creatematrix>"
    )
    near(
        shown(
            full
            + node_of(
                "transformmatrix",
                "vector4",
                input_of("in", "vector4", "1,2,3,1") + by,
            ),
            port="outw",
        ),
        9,
        9,
        9,
        "the last row",
    )
    with assert_raises(contains="creatematrix makes a matrix"):
        _ = shown(node_of("creatematrix", "vector3", ""))


def hosted(nodes: String, port: String = "", more: String = "") -> String:
    """Return a document whose color is its node `n`."""
    return (
        "<materialx>"
        + more
        + '<nodegraph name="G">'
        + nodes
        + '<output name="out" type="color3" nodename="n"'
        + (' output="' + port + '"' if port != "" else String(""))
        + " /></nodegraph></materialx>"
    )


def first_color(
    assets: Assets, material: Material
) raises -> SIMD[DType.float32, 4]:
    """Return a material's color at (0.25, 0.5)."""
    ref program = assets.programs.get(material.nodes)
    return run_nodes(_Echo(program), COLOR_NODE, at_uv(0.25, 0.5))


# three.js's own test of the resolver.
comptime DOUBLED = (
    '<custom_double name="doubled" type="float">'
    '<input name="in" type="float" value="0.25" /></custom_double>'
    '<add name="n" type="float">'
    '<input name="in1" type="float" nodename="doubled" />'
    '<input name="in2" type="float" value="0.5" /></add>'
)


def test_a_resolver_makes_the_nodes_of_a_host() raises:
    var asked = List[String]()

    def twice(
        node: MaterialXNode, output: String
    ) raises {mut asked} -> Optional[NodeRef]:
        asked.append(node.tag() + ":" + output)
        if node.tag() != "custom_double":
            return None
        assert_equal(node.attribute("name"), "doubled")
        assert_equal(node.value("in").value(), "0.25")
        assert_false(Bool(node.value("missing")))
        var x = node.input("in")
        ref g = node.graph()
        return g.mul(x, g.float(2))

    var assets = Assets()
    var read = read_materialx(hosted(DOUBLED), assets, "", twice)
    var material = assets.materials.get(read.ids[0]).copy()
    near(first_color(assets, material), 1, 1, 1, "doubled")
    # Every node is asked for, from the output back, and once.
    assert_equal(len(asked), 2)
    assert_equal(asked[0], "add:")
    assert_equal(asked[1], "custom_double:")
    # Without the resolver the node is not read.
    with assert_raises(contains="the node custom_double is not read"):
        _ = read_materialx(hosted(DOUBLED), assets)
    # From a file too.
    var path = temporary_path("threemojo_resolver.mtlx")
    Path(path).write_text(hosted(DOUBLED))
    read = load_materialx(path, assets, twice)
    material = assets.materials.get(read.ids[0]).copy()
    near(first_color(assets, material), 1, 1, 1, "from a file")


def test_a_channel_is_of_the_resolved_node() raises:
    var asked = List[String]()

    def three(
        node: MaterialXNode, output: String
    ) raises {mut asked} -> Optional[NodeRef]:
        asked.append(output)
        ref g = node.graph()
        return g.vec3(1, 2, 3)

    var assets = Assets()
    # The node says it is a float, and the resolver makes a vector.
    var text = hosted(node_of("host", "float", ""), "outy")
    var read = read_materialx(text, assets, "", three)
    var material = assets.materials.get(read.ids[0]).copy()
    near(first_color(assets, material), 2, 2, 2, "outy")
    assert_equal(len(asked), 1)
    assert_equal(asked[0], "outy")
    # With no channel, the node takes its type.
    text = hosted(node_of("host", "float", ""))
    read = read_materialx(text, assets, "", three)
    material = assets.materials.get(read.ids[0]).copy()
    near(first_color(assets, material), 1, 1, 1, "cast")


def test_a_resolver_comes_before_the_loader() raises:
    # A node of the library, and one that a graph implements.
    var graphs = (
        '<nodedef name="ND_h" node="host"><input name="in" type="float"'
        ' value="0.75" /><output name="out" type="float" /></nodedef>'
        '<nodegraph name="NG_h" nodedef="ND_h"><constant name="c"'
        ' type="float"><input name="value" type="float" value="0.125"'
        ' /></constant><output name="out" type="float" nodename="c" />'
        "</nodegraph>"
    )
    var take = String("nothing")

    def picks(
        node: MaterialXNode, output: String
    ) raises {imm take} -> Optional[NodeRef]:
        if node.tag() != take:
            return None
        ref g = node.graph()
        if take == "host":
            # Left out, so the document's default.
            return node.input("in")
        # Left out, so the library's default, which is one.
        return g.mul(node.input("in2"), g.float(3))

    var assets = Assets()
    var host = hosted(node_of("host", "float", ""), "", graphs)
    var multiply = hosted(node_of("multiply", "float", ""))
    var ids = List[MaterialId]()
    ids.append(read_materialx(host, assets, "", picks).ids[0])
    ids.append(read_materialx(multiply, assets, "", picks).ids[0])
    take = "host"
    ids.append(read_materialx(host, assets, "", picks).ids[0])
    take = "multiply"
    ids.append(read_materialx(multiply, assets, "", picks).ids[0])
    var wanted: List[Float32] = [0.125, 0, 0.75, 3]
    for index in range(4):
        var material = assets.materials.get(ids[index]).copy()
        var want = wanted[index]
        near(first_color(assets, material), want, want, want, String(index))


def test_a_resolver_reads_the_library_defaults() raises:
    def asks(
        node: MaterialXNode, output: String
    ) raises {} -> Optional[NodeRef]:
        # The nodedef of `host` does not declare `max`. Only the surfaces
        # have a `base_color`.
        return node.input("max" if node.tag() == "host" else "base_color")

    var graphs = (
        '<nodedef name="ND_h" node="host" type="float" />'
        '<nodegraph name="NG_h" nodedef="ND_h"><output name="out"'
        ' type="float" nodename="c" /></nodegraph>'
    )
    var assets = Assets()
    var wanted: List[Float32] = [1, 0.8]
    var tags: List[String] = ["host", "standard_surface"]
    for index in range(2):
        var text = hosted(node_of(tags[index], "color3", ""), "", graphs)
        if index == 0:
            text = hosted(node_of(tags[index], "float", ""), "", graphs)
        var read = read_materialx(text, assets, "", asks)
        var material = assets.materials.get(read.ids[0]).copy()
        var want = wanted[index]
        near(first_color(assets, material), want, want, want, tags[index])


def test_what_a_resolver_cannot_do_is_refused() raises:
    var assets = Assets()
    var text = hosted(
        '<time name="t" type="float" />'
        + node_of(
            "host",
            "float",
            '<input name="in" type="float" nodename="t" />',
        )
    )

    def driven(
        node: MaterialXNode, output: String
    ) raises {} -> Optional[NodeRef]:
        if node.tag() != "host":
            return None
        # A graph drives the input, so it has no text.
        assert_false(Bool(node.value("in")))
        return node.input("missing")

    with assert_raises(contains="host has no input missing"):
        _ = read_materialx(text, assets, "", driven)

    def lost(
        node: MaterialXNode, output: String
    ) raises {} -> Optional[NodeRef]:
        return NodeRef(100000)

    with assert_raises(contains="no node with that ref"):
        _ = read_materialx(text, assets, "", lost)

    def silent(
        node: MaterialXNode, output: String
    ) raises {} -> Optional[NodeRef]:
        assert_true(not node.tag().startswith("separate"))
        return None

    # It is not asked for the parts of a vector, and nothing leaves the
    # node to the loader, which refuses it.
    with assert_raises(contains="the node host is not read"):
        _ = read_materialx(text, assets, "", silent)
    var parts = hosted(
        node_of("separate2", "multioutput", input_of("in", "vector2", "3,4")),
        "outy",
    )
    var read = read_materialx(parts, assets, "", silent)
    var material = assets.materials.get(read.ids[0]).copy()
    near(first_color(assets, material), 4, 4, 4, "separate")


def main() raises:
    with TestScratch():
        TestSuite.discover_tests[__functions_in_module()]().run()
