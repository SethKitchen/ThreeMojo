# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Tests for `renderers.scene_nodes`: `Scene.background_node` and
`EnvironmentNode`, against the colors three.js r188's `WebGPURenderer` draws
in `assets/scene_nodes/three.json`, from
`assets/scene_nodes/three_scene_nodes.mjs`."""

from cameras.orthographic_camera import centered
from cameras.perspective_camera import PerspectiveCamera
from core.assets import Assets
from core.background import color_background
from core.object3d import Object3D
from core.scene import Scene
from geometries.plane import plane
from loaders.json import parse_json
from materials.material import PHYSICAL, SCENE_ENVIRONMENT, Material
from materials.node_opcodes import COLOR_NODE
from materials.node_program import NODE_FLOAT, OPACITY_NODE, NodeProgram
from materials.node_program_id import NO_NODES, NodeProgramId
from materials.nodes import NodeGraph, NodeRef
from math.euler import XYZ, Euler
from math.matrix4 import Matrix4
from math.vector3 import Vector3
from objects.mesh import Mesh
from render.cube_texture import CubeTexture, env_rotation
from render.cube_texture_store import NO_CUBE_TEXTURE
from render.framebuffer import Color, FloatColor, Framebuffer, SrgbBytes
from render.pmrem import pmrem_from_cube
from render.rasterizer import SHADE_LIT
from render.rect import Rect
from render.target import FLOAT_TARGET, RenderTarget
from render.tasks import TaskGroup
from render.texture import CLAMP, IGNORED, NEAREST, Texture, float_texture
from render.volume_texture import (
    Data3DTexture,
    DataArrayTexture,
    VolumeImage,
)
from renderers.renderer import Renderer
from renderers.renderer_prepare import _BackdropRays
from renderers.scene_nodes import (
    EnvironmentNode,
    _paint_band,
    background_direction,
    background_node_cube,
    require_color_program,
)
from std.testing import (
    TestSuite,
    assert_almost_equal,
    assert_equal,
    assert_false,
    assert_raises,
    assert_true,
)
from units.si import Angle, DEGREE, Duration, Length, METER, RADIAN, SECOND


def flat_cube(colors: List[Vector3]) raises -> CubeTexture:
    """Return a cube of six flat linear faces, as three.js reads the six
    images of a `CubeTexture`: the first two trade places."""
    var faces = List[Texture]()
    for index in range(6):
        var color = (
            colors[1 - index if index < 2 else index] if len(colors)
            == 6 else colors[0]
        )
        var data = List[Float32]()
        for _ in range(4):
            data.append(color.x)
            data.append(color.y)
            data.append(color.z)
            data.append(1)
        faces.append(float_texture(2, 2, data^, CLAMP, NEAREST, False, IGNORED))
    return CubeTexture(faces^)


def six() raises -> CubeTexture:
    """Return the cube of six colors in the reference."""
    return flat_cube(
        [
            Vector3(1, 0, 0),
            Vector3(0, 1, 1),
            Vector3(0, 1, 0),
            Vector3(1, 0, 1),
            Vector3(0, 0, 1),
            Vector3(1, 1, 0),
        ]
    )


def colored(mut graph: NodeGraph, color: NodeRef) raises -> NodeProgram:
    """Return a graph's program, with a color."""
    graph.set_output(COLOR_NODE, color)
    return graph.compile()


def halved(mut graph: NodeGraph, way: NodeRef) raises -> NodeProgram:
    """Return the program that packs a direction into a color."""
    return colored(
        graph, graph.add(graph.mul(way, graph.float(0.5)), graph.float(0.5))
    )


def shown() raises -> Scene:
    """Return the scene of the reference, which shows the first program."""
    var scene = Scene()
    scene.background = color_background(Color(255, 0, 0))
    scene.background_node = NodeProgramId(0)
    scene.background_intensity = 0.5
    scene.background_rotation = Euler(
        Angle(0.3, RADIAN), Angle(1.2, RADIAN), Angle(0.4, RADIAN), XYZ
    )
    scene.update()
    return scene^


def viewer() raises -> PerspectiveCamera:
    """Return the camera of the reference."""
    var camera = PerspectiveCamera(
        Angle(60.0, DEGREE),
        Float32(8) / 6,
        Length(0.1, METER),
        Length(100.0, METER),
    )
    camera.place(Vector3(3, 1, 2), Vector3(-1, 2, -4))
    return camera^


def draw(
    var program: NodeProgram, var assets: Assets, workers: Int = 1
) raises -> Framebuffer:
    """Return the reference's scene drawn with one background node."""
    _ = assets.programs.add(program^)
    var renderer = Renderer(8, 6, workers)
    return renderer.render(shown(), assets, viewer())


def assert_like_three(
    image: Framebuffer, name: String, from_the_bottom: Bool = False
) raises:
    """Compare a picture with the reference, within a byte. The WebGPU
    renderer counts `screenUV` down from the top, and this port up."""
    var doc = parse_json(open("assets/scene_nodes/three.json", "r").read())
    var want = doc.finite_numbers(
        doc.get(doc.get(doc.root(), "backgrounds"), name), "a color"
    )
    assert_equal(len(want), 8 * 6 * 4)
    for y in range(6):
        for x in range(8):
            var at = ((5 - y if from_the_bottom else y) * 8 + x) * 4
            var pixel = image.get_pixel(x, y)
            var color = FloatColor(
                want[at], want[at + 1], want[at + 2], 1
            ).encode()
            assert_almost_equal(Float64(pixel.r), Float64(color.r), atol=1)
            assert_almost_equal(Float64(pixel.g), Float64(color.g), atol=1)
            assert_almost_equal(Float64(pixel.b), Float64(color.b), atol=1)
            assert_equal(pixel.a, 255)


# --- a background node --------------------------------------------------------


def test_the_directions_are_three_js_s() raises:
    var graph = NodeGraph()
    var normal = halved(graph, graph.normal_world())
    assert_like_three(draw(normal^, Assets()), "normal")
    var looking = NodeGraph()
    var direction = halved(looking, looking.position_world())
    var image = draw(direction.copy(), Assets())
    assert_like_three(image, "direction")
    assert_like_three(image, "geometry")
    # More workers paint the same picture.
    var banded = draw(direction^, Assets(), 4)
    for y in range(6):
        for x in range(8):
            assert_equal(image.get_pixel(x, y).g, banded.get_pixel(x, y).g)


def test_the_screen_place_is_read() raises:
    var graph = NodeGraph()
    var program = colored(
        graph, graph.join([graph.screen_uv(), graph.float(0.25)])
    )
    assert_like_three(draw(program^, Assets()), "screen", True)


def test_a_cube_is_turned_only_by_the_background_direction() raises:
    var assets = Assets()
    var cube = assets.cube_textures.add(six())
    var graph = NodeGraph()
    var map = graph.cube_uniform("sky", cube)
    var program = colored(
        graph,
        graph.swizzle(graph.texture_cube(map, graph.position_world()), "xyz"),
    )
    assert_like_three(draw(program^, assets^), "told")
    var others = Assets()
    cube = others.cube_textures.add(six())
    var turning = NodeGraph()
    map = turning.cube_uniform("sky", cube)
    var turned = colored(
        turning,
        turning.swizzle(
            turning.texture_cube(map, background_direction(turning)), "xyz"
        ),
    )
    assert_like_three(draw(turned^, others^), "turned")


def pixel_of(
    var program: NodeProgram, var assets: Assets, blur: Float32 = 0
) raises -> Framebuffer:
    """Return a program drawn behind nothing, unturned at full light."""
    _ = assets.programs.add(program^)
    var scene = Scene()
    scene.background_node = NodeProgramId(0)
    scene.background_blurriness = blur
    scene.update()
    var renderer = Renderer(8, 6, 1)
    renderer.time = Duration(0.25, SECOND)
    return renderer.render(scene, assets, viewer())


def test_a_derivative_reads_the_neighbors() raises:
    """The window place moves one pixel to the right and one up."""
    var graph = NodeGraph()
    var place = graph.frag_coord()
    var right = graph.dfdx(graph.swizzle(place, "x"))
    var up = graph.dfdy(graph.swizzle(place, "y"))
    var program = colored(graph, graph.join([right, up, graph.front_facing()]))
    var pixel = pixel_of(program^, Assets()).get_pixel(3, 3)
    assert_equal(pixel.r, 255)
    assert_equal(pixel.g, 255)
    assert_equal(pixel.b, 0)
    # The direction turns to the right and up too, and its two slopes are
    # the differences between pixels.
    var sloped = NodeGraph()
    var way = sloped.position_world()
    var slope = colored(
        sloped,
        sloped.abs(sloped.add(sloped.dfdx(way), sloped.dfdy(way))),
    )
    var assets = Assets()
    pixel = pixel_of(slope^, assets^).get_pixel(3, 3)
    var packed = NodeGraph()
    var plain = pixel_of(
        colored(packed, packed.abs(packed.position_world())), Assets()
    )
    assert_true(pixel.r > 0 and pixel.g > 0)
    assert_true(plain.get_pixel(3, 3).b > pixel.b)
    # WebGL's front face is turned round on a back side.
    var turned = NodeGraph()
    var facing = turned.gl_front_facing()
    pixel = pixel_of(
        colored(turned, turned.mul(turned.vec3(1, 1, 1), facing)), Assets()
    ).get_pixel(0, 0)
    assert_equal(pixel.r, 255)


def test_the_time_and_the_uv_are_the_frames() raises:
    var graph = NodeGraph()
    var program = colored(graph, graph.join([graph.uv(), graph.time()]))
    var image = pixel_of(program^, Assets())
    var pixel = image.get_pixel(4, 3)
    var quarter = FloatColor(0.25, 0.25, 0.25, 1).encode()
    assert_equal(pixel.b, quarter.b)
    # A SphereGeometry's v is one at the top, and the camera looks up.
    assert_true(image.get_pixel(4, 0).g > pixel.g)
    assert_true(pixel.g > FloatColor(0.5, 0.5, 0.5, 1).encode().g)


def test_every_kind_of_texture_is_read() raises:
    var assets = Assets()
    var map = assets.textures.add(
        float_texture(
            2,
            2,
            [
                Float32(1),
                0,
                0,
                1,
                1,
                0,
                0,
                1,
                1,
                0,
                0,
                1,
                1,
                0,
                0,
                1,
            ],
            CLAMP,
            NEAREST,
            True,
            IGNORED,
        )
    )
    var white: List[Float32] = [1, 1, 1, 1]
    var volume = assets.data_3d_textures.add(
        Data3DTexture(VolumeImage.of_floats(1, 1, 1, white, 4))
    )
    var stack = assets.data_array_textures.add(
        DataArrayTexture(VolumeImage.of_floats(1, 1, 1, white, 4))
    )
    var graph = NodeGraph()
    var uv = graph.uv()
    var sampler = graph.texture_uniform("map", map)
    var middle = graph.vec3(0.5, 0.5, 0)
    var reads = [
        graph.texture(sampler, uv),
        graph.texture_level(sampler, uv, graph.float(1)),
        graph.texture_grad(sampler, uv, graph.vec2(0, 0), graph.vec2(0, 0)),
        graph.texture_load(sampler, graph.vec2(1, 1), graph.float(0)),
        graph.texture_3d(graph.volume_uniform("volume", volume), middle),
        graph.texture_array(graph.array_uniform("stack", stack), middle),
    ]
    var product = reads[0]
    for index in range(1, len(reads)):
        product = graph.mul(product, reads[index])
    var wide = graph.swizzle(graph.texture_size(sampler, graph.float(0)), "x")
    var program = colored(
        graph,
        graph.add(
            graph.swizzle(product, "xyz"),
            graph.mul(graph.vec3(0, 0.5, 0), wide),
        ),
    )
    var pixel = pixel_of(program^, assets^).get_pixel(2, 2)
    assert_equal(pixel.r, 255)
    assert_equal(pixel.g, 255)
    assert_equal(pixel.b, 0)


def test_a_blurred_background_reads_a_cube_blurred() raises:
    var sharp = Assets()
    var cube = sharp.cube_textures.add(six())
    var graph = NodeGraph()
    var map = graph.cube_uniform("sky", cube)
    var program = colored(
        graph,
        graph.swizzle(graph.texture_cube(map, graph.position_world()), "xyz"),
    )
    var soft = Assets()
    _ = soft.cube_textures.add(six())
    # Give the cube its PMREM, which a blurriness reads.
    soft.cube_textures.textures[0] = pmrem_from_cube(
        soft.cube_textures.get(cube), 16
    )
    var clear = pixel_of(program.copy(), sharp^)
    var blurred = pixel_of(program^, soft^, 1)
    var before = clear.get_pixel(4, 3)
    var after = blurred.get_pixel(4, 3)
    assert_equal(before.b, 0)
    assert_true(after.b > 0, "a blurred cube mixes its faces")


def test_a_background_node_needs_an_image_background_s_mode() raises:
    var graph = NodeGraph()
    var program = colored(graph, graph.vec3(0, 1, 0))
    var assets = Assets()
    _ = assets.programs.add(program^)
    var scene = Scene()
    scene.background = color_background(Color(255, 0, 0))
    scene.background_node = NodeProgramId(0)
    scene.update()
    var renderer = Renderer(8, 6, 1)
    renderer.set_background(Color(1, 2, 3))
    # Outside the viewport the renderer's own clear color shows, and not
    # the background that the node replaces.
    renderer.set_viewport(Rect(0, 0, 4, 6))
    var image = renderer.render(scene, assets, viewer())
    assert_equal(image.get_pixel(0, 0).g, 255)
    assert_equal(image.get_pixel(7, 0).g, 2)
    # A scissor keeps the clear color too.
    renderer.set_scissor(Rect(0, 0, 4, 3))
    renderer.set_scissor_test(True)
    var cut = renderer.backdrop(scene, assets, viewer())
    var above = cut.value().get_pixel(0, 0)
    var below = cut.value().get_pixel(0, 5)
    assert_equal(above.a, 0)
    assert_equal(below.g, 255)
    assert_equal(cut.value().get_pixel(7, 5).a, 0)
    renderer.shading = SHADE_LIT
    assert_false(Bool(renderer.backdrop(scene, assets, viewer())))
    scene.background_node = NO_NODES
    assert_equal(renderer.clear_color(scene).r, 255)


def test_a_program_that_cannot_color_is_refused() raises:
    var assets = Assets()
    with assert_raises(contains="is not there"):
        require_color_program(assets, NodeProgramId(0))
    with assert_raises(contains="is not there"):
        require_color_program(assets, NO_NODES)
    var graph = NodeGraph()
    graph.set_output(OPACITY_NODE, graph.float(1))
    var clear = assets.programs.add(graph.compile())
    with assert_raises(contains="needs a COLOR_NODE"):
        require_color_program(assets, clear)
    var empty = NodeGraph()
    var map = empty.cube_uniform("sky")
    var unset = assets.programs.add(
        colored(
            empty,
            empty.swizzle(
                empty.texture_cube(map, empty.position_world()), "xyz"
            ),
        )
    )
    with assert_raises(contains="set_cube"):
        require_color_program(assets, unset)
    var scene = Scene()
    scene.background_node = NodeProgramId(-7)
    with assert_raises(contains="names no node program"):
        scene.validate_environment()
    scene.background_node = clear
    scene.update()
    with assert_raises(contains="needs a COLOR_NODE"):
        _ = Renderer(8, 6, 1).render(scene, assets, viewer())


def test_a_band_carries_its_error_back() raises:
    var assets = Assets()
    var graph = NodeGraph()
    var program = colored(graph, graph.vec3(1, 1, 1))
    var whole = Rect.whole(8, 6)
    var rays = _BackdropRays(
        color_background(Color(0, 0, 0)),
        whole,
        whole,
        0,
        8,
        6,
        Matrix4(),
        Matrix4(),
        env_rotation(Scene().background_rotation),
        0,
        1,
    )
    # A picture smaller than the view.
    var image = Framebuffer(1, 1, Color(0, 0, 0, 0))
    var bytes = SrgbBytes()
    var errors = List[String](length=2, fill=String(""))
    var group = TaskGroup()
    group.create_task(
        _paint_band(
            Pointer(to=image)
            .unsafe_mut_cast[True]()
            .unsafe_origin_cast[MutAnyOrigin](),
            Pointer(to=rays)
            .unsafe_mut_cast[False]()
            .unsafe_origin_cast[ImmAnyOrigin](),
            Pointer(to=program)
            .unsafe_mut_cast[False]()
            .unsafe_origin_cast[ImmAnyOrigin](),
            Pointer(to=assets)
            .unsafe_mut_cast[False]()
            .unsafe_origin_cast[ImmAnyOrigin](),
            Pointer(to=bytes)
            .unsafe_mut_cast[False]()
            .unsafe_origin_cast[ImmAnyOrigin](),
            errors.unsafe_ptr().unsafe_origin_cast[MutAnyOrigin](),
            1,
            0,
            6,
        )
    )
    group.wait()
    _ = len(bytes.thresholds)
    _ = rays.width
    _ = len(program.code)
    _ = assets.textures.count()
    # The one pixel it has was painted before the error.
    assert_equal(image.get_pixel(0, 0).r, 255)
    assert_equal(errors[0], "")
    assert_true(errors[1] != "")


def test_a_background_node_as_a_cube() raises:
    """The cube holds what a pixel shows, turned and brightened, with light
    above one kept."""
    var graph = NodeGraph()
    # An attribute that the scene does not make reads its default.
    var eight = graph.attribute(
        "eight", NODE_FLOAT, SIMD[DType.float32, 4](8, 0, 0, 0)
    )
    var program = colored(graph, graph.mul(background_direction(graph), eight))
    var assets = Assets()
    _ = assets.programs.add(program^)
    var scene = Scene()
    scene.background_node = NodeProgramId(0)
    scene.background_intensity = 0.5
    scene.background_rotation = Euler(
        Angle(0.0, RADIAN), Angle(90.0, DEGREE), Angle(0.0, RADIAN), XYZ
    )
    var cube = background_node_cube(scene, assets, 9)
    var looked = Vector3(0, 0, 1)
    var want = env_rotation(scene.background_rotation).turn(looked)
    var seen = cube.sample(looked)
    assert_almost_equal(seen.r, want.x * 4, atol=1e-5)
    assert_almost_equal(seen.g, 0, atol=1e-5)
    assert_almost_equal(abs(seen.r), 4, atol=1e-5)
    with assert_raises(contains="one or more texels"):
        _ = background_node_cube(scene, assets, 0)


# --- an environment node ------------------------------------------------------


def lit_by(
    mut environment: EnvironmentNode,
    mut assets: Assets,
    roughness: Float32,
    metalness: Float32,
) raises -> FloatColor:
    """Return the light at the middle of a plane under an environment
    node, as the reference draws it."""
    var scene = Scene()
    var node = scene.add(Object3D())
    var paint = Material(
        FloatColor(0.6, 0.4, 0.2, 1).encode(),
        kind=PHYSICAL,
        roughness=roughness,
        metalness=metalness,
        env_map=SCENE_ENVIRONMENT,
    )
    scene.add_mesh(
        Mesh(
            assets.geometries.add(
                plane(Length(50.0, METER), Length(50.0, METER))
            ),
            assets.materials.add(paint),
            node,
        )
    )
    scene.environment_intensity = 0.5
    environment.update(scene, assets)
    assert_equal(scene.environment.value, environment.cube.value)
    scene.update()
    var camera = centered(
        Length(6.0, METER),
        Float32(8) / 6,
        Length(0.1, METER),
        Length(100.0, METER),
    )
    camera.place(Vector3(0, 0, 5), Vector3(0, 0, 0))
    var target = RenderTarget(8, 6, Color(0, 0, 0), FLOAT_TARGET)
    Renderer(8, 6, 1).render_into(target, scene, assets, camera)
    return target.straight_at(3 * 8 + 4)


def assert_lit(name: String, got: FloatColor) raises:
    """Compare one color with the reference. The material's color is held
    in bytes here, which moves the light by less than one percent."""
    var doc = parse_json(open("assets/scene_nodes/three.json", "r").read())
    var want = doc.finite_numbers(
        doc.get(doc.get(doc.root(), "environments"), name), "a color"
    )
    assert_almost_equal(got.r, want[0], rtol=0.01)
    assert_almost_equal(got.g, want[1], rtol=0.01)
    assert_almost_equal(got.b, want[2], rtol=0.01)


def test_an_environment_node_lights_a_surface_as_three_js() raises:
    var assets = Assets()
    var graph = NodeGraph()
    var program = colored(graph, graph.vec3(0.2, 0.5, 0.8))
    var plain = EnvironmentNode(assets.programs.add(program^), 4, 16)
    assert_equal(plain.cube.value, NO_CUBE_TEXTURE.value)
    assert_lit("color 0.5 0", lit_by(plain, assets, 0.5, 0))
    var kept = plain.cube
    assert_lit("color 0.3 1", lit_by(plain, assets, 0.3, 1))
    # A second update keeps the cube it has.
    assert_equal(plain.cube.value, kept.value)
    assert_equal(assets.cube_textures.count(), 1)
    # Two cubes mixed by a node.
    var a = assets.cube_textures.add(flat_cube([Vector3(0.2, 0.5, 0.8)]))
    var b = assets.cube_textures.add(flat_cube([Vector3(1, 0.1, 0)]))
    var mixing = NodeGraph()
    var way = mixing.position_world()
    var mixed = mixing.mix(
        mixing.texture_cube(mixing.cube_uniform("a", a), way),
        mixing.texture_cube(mixing.cube_uniform("b", b), way),
        mixing.float(0.25),
    )
    program = colored(mixing, mixing.swizzle(mixed, "xyz"))
    var both = EnvironmentNode(assets.programs.add(program^), 4, 16)
    assert_lit("mixed 0.5 0", lit_by(both, assets, 0.5, 0))
    assert_lit("mixed 0.3 1", lit_by(both, assets, 0.3, 1))


def test_an_environment_node_reads_its_time_and_direction() raises:
    var assets = Assets()
    var scene = Scene()
    var graph = NodeGraph()
    # The normal and the position are both the direction, and light above
    # one is kept.
    var way = graph.add(graph.normal_world(), graph.position_world())
    var program = colored(graph, graph.add(way, graph.time()))
    var node = EnvironmentNode(assets.programs.add(program^), 5, 16)
    node.update(scene, assets, Duration(3.0, SECOND))
    var seen = assets.cube_textures.get(node.cube).sample(Vector3(0, 1, 0))
    assert_almost_equal(seen.r, 3, atol=1e-5)
    assert_almost_equal(seen.g, 5, atol=1e-5)
    assert_true(assets.cube_textures.get(node.cube).is_prefiltered())
    var broken = EnvironmentNode(NodeProgramId(9))
    with assert_raises(contains="is not there"):
        broken.update(scene, assets)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
