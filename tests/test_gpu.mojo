# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Tests for `render.gpu`.

The important property is not that the kernel runs but that it agrees with the
CPU rasterizer exactly, pixel for pixel. Two implementations of the same edge
test can easily drift at the boundary, and a triangle whose edge falls half a
pixel differently is a bug that no aggregate check would catch.

Tests needing hardware return early when none is present, so the suite passes
on a machine without a GPU rather than failing for the wrong reason. They say
so on the way out: a silent early return is indistinguishable from a pass, and
"the GPU tests are green" must not be able to mean "they never ran".

Parity alone is not enough either. Every comparison that expects a visible
triangle also asserts the CPU image is partly covered, because two renderers
agree trivially when both draw nothing. Two of these tests did exactly that:
their corners lay entirely outside the image they were drawn into.

Images are kept small deliberately. Comparing two renders means reading every
pixel of both, and `Framebuffer.get_pixel` is instrumented when the coverage
tool runs, so each pixel costs a record written to stderr. A 320x240
comparison produced 112 MB of them and dominated the entire coverage run.

The tests that open no device, and only lay data out on the host, are in
`tests/test_gpu_layout.mojo`. CI runs that suite on a runner with no GPU.
"""

from max.gpu.host import DeviceContext, default_accelerator

from render.color_spaces import (
    ColorSpaceId,
    DISPLAY_P3_COLOR_SPACE,
    LINEAR_REC2020_COLOR_SPACE,
    LINEAR_SRGB_COLOR_SPACE,
    SRGB_COLOR_SPACE,
)
from materials.material import (
    ADDITIVE,
    Blending,
    MULTIPLY,
    MaterialKind,
    SUBTRACTIVE,
    custom_blending,
    Material,
    MaterialId,
    LineWidth,
    PointSize,
    line_dashed_material,
    line_material,
    points_material,
    sprite_material,
    BLEND,
    NO_TEXTURE,
    OPAQUE,
    ADD_OPERATION,
    MIX_OPERATION,
    MULTIPLY_OPERATION,
    Combine,
    BASIC,
    DEPTH,
    DISTANCE,
    DOUBLE_SIDE,
    LAMBERT,
    MATCAP,
    NORMALS,
    PHONG,
    PHYSICAL,
    STANDARD,
    TOON,
    depth_material,
    matcap_material,
    normal_material,
    phong_material,
    physical_material,
    shadow_material,
    standard_material,
    toon_material,
    shader_material,
    GOURAUD as GOURAUD_KIND,
    DEFAULT_REFRACTION_RATIO,
    OBJECT_SPACE_NORMAL_MAP,
    custom_blending as _custom_blending,
)
from render.blend import (
    DST_COLOR_FACTOR,
    ONE_MINUS_SRC_ALPHA_FACTOR,
    CONSTANT_COLOR_FACTOR as _CONSTANT_COLOR,
    ZERO_FACTOR as _ZERO_FACTOR,
)
from cameras.camera import Camera
from cameras.orthographic_camera import centered
from cameras.perspective_camera import PerspectiveCamera
from core.assets import Assets
from core.object3d import Object3D, NodeId
from core.scene import Scene
from lights.light import (
    ambient_light,
    directional_light,
    point_light,
    hemisphere_light,
    light_probe,
    rect_area_light,
    spot_light,
)
from lights.shadow import (
    BASIC_SHADOW_MAP,
    PCF_SHADOW_MAP,
    PCF_SOFT_SHADOW_MAP,
    VSM_SHADOW_MAP,
)
from lights.csm import CSM
from lights.csm_shadow_node import CSMShadowNode
from geometries.box import cube, box
from geometries.sphere import sphere
from math.matrix4 import translation, scaling, Matrix4, rotation_x
from math.vector2 import Vector2
from std.math import cos, inf, isinf, max, pi, sin
from math.vector3 import Vector3
from objects.instanced_mesh import InstancedMesh, BatchedMesh
from objects.line import LOOP, Line, SEGMENTS
from objects.line_segments2 import (
    Line2,
    LineSegments2,
    line_geometry,
    line_segments_geometry,
)
from objects.points import Points
from objects.sprite import Sprite
from objects.mesh import Mesh
from renderers.renderer import (
    Renderer,
    camera_back,
    camera_position,
    camera_up,
    toward_camera,
)
from units.si import (
    Angle,
    DEGREE,
    Length,
    METER,
    InverseLength,
    PER_METER,
    Duration,
    SECOND,
    RADIAN,
)
from render.framebuffer import Color, FloatColor, Framebuffer
from render.texture_store import NO_TEXTURE, TextureId, TextureStore
from render.srgb import SRGB, LINEAR, ColorSpace
from render.texture import (
    BILINEAR,
    COVERAGE,
    IGNORED,
    NEAREST,
    CLAMP,
    MIRROR,
    REPEAT,
    UV_CHANNEL_1,
    Texture,
    checkerboard,
    float_texture,
    Alpha,
    CUBE_REFRACTION_MAPPING,
    EQUIRECTANGULAR_REFLECTION_MAPPING,
    EQUIRECTANGULAR_REFRACTION_MAPPING,
    LINEAR_MIPMAP_LINEAR,
    LINEAR_MIPMAP_NEAREST,
    NEAREST_MIPMAP_LINEAR,
    NEAREST_MIPMAP_NEAREST,
    Filter,
    Mapping,
)
from std.memory import bitcast
from lights.light_probe import light_probe_from_cube
from lights.ies_spot_light import ies_spot_light
from lights.light_probe_grid import LightProbeGrid
from lights.projector_light import projector_light
from lights.sun_light import SunLight
from math.spherical_harmonics3 import SphericalHarmonics3
from render.pmrem import pmrem_from_cube
from lights.lighting import Lighting
from lights.ltc import load_ltc_tables
from core.fog import Fog, FogView, exp2_fog, linear_fog, no_fog
from render.tonemap import (
    ACES_FILMIC_TONE_MAPPING,
    AGX_TONE_MAPPING,
    CINEON_TONE_MAPPING,
    LINEAR_TONE_MAPPING,
    NEUTRAL_TONE_MAPPING,
    NO_TONE_MAPPING,
    REINHARD_TONE_MAPPING,
    ToneMapping,
    CUSTOM_TONE_MAPPING as _CUSTOM,
)
from render.rect import Rect, Rect as _Rect
from render.rasterizer import (
    DRAW_POINTS,
    DRAW_SEGMENTS,
    LayerFactors,
    Draw,
    rasterize_all,
    rasterize_frame,
    rasterize_lines_all,
    rasterize_points_all,
    SHADE_LIT,
    SHADE_SHADOW,
    SHADE_TEXTURE,
    SHADE_UV,
    RasterVertex,
    ShadeMode,
    Triangle,
    check_output_kinds,
    rasterize,
    rasterize_shaded,
    TextureFrames,
)
from core.layers import Layers
from render.packing import (
    BASIC_DEPTH_PACKING,
    RGBA_DEPTH_PACKING,
    RGB_DEPTH_PACKING,
    RG_DEPTH_PACKING,
    DepthPacking,
    unpack_rgba_to_depth,
)
from render.gpu import (
    FOG_FLOATS,
    GpuRenderer,
    available,
    render,
    render_triangles,
    GpuCompute,
    GpuComposer,
    GpuComputation,
    GpuSplats,
)
from render.raster_state import (
    EQUAL_STENCIL_FUNC,
    GREATER_DEPTH,
    INCREMENT_STENCIL_OP,
    LOGARITHMIC_DEPTH,
    RasterState,
    REPLACE_STENCIL_OP,
    REVERSED_DEPTH,
    STANDARD_DEPTH,
    DepthMode as _DepthMode,
    REVERSED_DEPTH as _REVERSED_DEPTH,
)
from render.cube_texture import (
    CubeTexture,
    Basis3,
    cube_of_panorama,
    env_rotation,
)
from render.cube_texture_store import (
    NO_CUBE_TEXTURE,
    SCENE_ENVIRONMENT,
    CubeTextureId,
    CubeTextureStore,
)
from core.background import cube_background
from render.antialias import SUPERSAMPLE, downsample
from geometries.plane import plane
from core.buffer_attribute import BufferAttribute
from core.buffer_geometry import (
    BufferGeometry,
    COLOR,
    NORMAL,
    POSITION,
    UV,
    UV1,
)
from objects.skeleton import Bone, Skeleton, bind_skeleton
from objects.skinned_mesh import SKIN_INDEX, SKIN_WEIGHT, SkinnedMesh
from objects.lod import Lod
from render.target import (
    FLOAT_TARGET,
    OUTPUT_COLOR,
    OUTPUT_METAL_ROUGH,
    OUTPUT_NORMAL,
    RenderTarget,
    TargetOutput,
    color_only as only_color,
    RenderTarget as HudTarget,
)
from std.testing import (
    TestSuite,
    assert_almost_equal,
    assert_equal,
    assert_false,
    assert_raises,
    assert_true,
)
from postprocessing.composer import (
    CUBE_TEXTURE,
    LUT,
    TEXTURE,
    EffectComposer,
    Pass,
    cube_texture_pass,
    effect_pass,
    god_rays_pass,
    save_pass,
    shader_pass,
    afterimage_pass,
    bloom_pass,
    blur_pass,
    bokeh_pass,
    clear_mask_pass,
    clear_pass,
    copy_pass,
    dot_screen_pass,
    film_pass,
    fxaa_pass,
    glitch_pass,
    halftone_pass,
    luminosity_pass,
    lut_pass,
    mask_pass,
    output_pass,
    render_pass,
    sepia_pass,
    sao_pass,
    smaa_pass,
    ssao_pass,
    ssr_pass,
    texture_pass,
    vignette_pass,
)
from postprocessing.effects import (
    HALFTONE_DOT,
    HALFTONE_ELLIPSE,
    HALFTONE_LINE,
    HALFTONE_MULTIPLY,
    HALFTONE_SQUARE,
    HalftoneShape,
)
from postprocessing.shader_pass import SCREEN_VERTEX_SHADER
from postprocessing.shaders import (
    MIRROR_TOP,
    ShaderEffect,
    MIRROR as MIRROR_SHADER,
)
from materials.glsl import compile_shader_material
from materials.nodes import (
    NodeProgram,
    NodeProgramId,
    NODE_FLOAT as COMPUTE_FLOAT,
    NODE_VEC4 as COMPUTE_VEC4,
    COLOR_NODE as NODES_COLOR,
    EMISSIVE_NODE as NODES_EMISSIVE,
    NORMAL_NODE as NODES_NORMAL,
    OPACITY_NODE as NODES_OPACITY,
    OUTPUT_NODE as NODES_OUTPUT,
    POSITION_NODE as NODES_POSITION,
    NodeGraph,
    NodeProgramStore,
    AO_NODE as NODES_AO,
    DEPTH_NODE as NODES_DEPTH,
    MASK_NODE as NODES_MASK,
    Fn as NodeFn,
    NODE_FLOAT as NODES_FLOAT,
    NodeRef,
    NODE_VEC3 as NODES_VEC3,
    NodeGraph as _NodeGraph,
    NO_NODES as _NO_NODES,
    OUTPUT_NODE as _OUTPUT_NODE,
    OFFSET_NODE,
    SCATTERING_ANISOTROPY_NODE,
    SCATTERING_EMISSIVE_NODE,
    SCATTERING_NODE,
    THICKNESS_COLOR_NODE,
    THICKNESS_POWER_NODE,
    NodeContext as _IntegerNodeContext,
    NodeInputs as _IntegerNodeInputs,
    NodeSource as _IntegerNodeSource,
    ProgramSource as _IntegerProgramSource,
    run_code as _integer_run_code,
)
from render.computation import GPUComputationRenderer
from materials.compute_ids import StorageBufferId
from materials.compute_nodes import (
    ComputeKernel,
    ComputeNode,
    HostCompute,
    StorageBufferNode,
    StorageBufferStore,
    run_compute,
)
from render.gpgpu_sort import BitonicSort, CountingSort
from render.volume_texture import (
    Data3DTexture,
    DataArrayTexture,
    VolumeImage,
)
from render.volume_texture_store import (
    Data3DTextureId,
    Data3DTextureStore,
    DataArrayTextureId,
    DataArrayTextureStore,
    NO_DATA_3D_TEXTURE,
    NO_DATA_ARRAY_TEXTURE,
)


def light_the(mut scene: Scene) raises:
    """Add the lighting these tests were written against.

    White ambient at a quarter plus a white directional at three quarters,
    from up and to the right. That is exactly the fixed light `Renderer` used
    to carry -- its `0.25 + 0.75 * lambert` is what an additive quarter and
    three quarters come to for a white lamp -- so every expected color in
    this file is unchanged by lights becoming scene objects. A color that
    moves here is a bug, not the redesign.

    Adds the lamp's node last, so the node ids meshes already name still
    point at the same nodes.
    """
    var lamp = Object3D()
    lamp.set_position(0.4, 0.8, 0.5)
    var node = scene.add(lamp^)
    scene.add_light(ambient_light(Color(255, 255, 255), 0.25))
    scene.add_light(directional_light(Color(255, 255, 255), node, 0.75))


comptime BACKGROUND = Color(20, 24, 32)
# The intensity that lights a facing white surface to full white: three.js
# divides a light's contribution by pi, as `lights.lighting` explains.
comptime FULL = Float32(pi)
comptime FOREGROUND = Color(255, 128, 32)


def _apart(a: UInt8, b: UInt8) -> Int:
    """Return how many levels apart two channel values are."""
    if a > b:
        return Int(a) - Int(b)
    return Int(b) - Int(a)


def count_mismatches(
    left: Framebuffer, right: Framebuffer, tolerance: Int = 0
) raises -> Int:
    """Return how many pixels differ between two same-sized framebuffers.

    **On tolerance.** Which pixels a triangle covers is decided in integer
    arithmetic by `render.fillrule`, so the two renderers agree there
    exactly, and every coverage test below demands it with the default of
    zero. What a covered pixel is *colored* is floating point, and there the
    two cannot be held to the last bit: a GPU contracts `a * b + c` into a
    fused multiply-add, which rounds once instead of twice, so an interpolated
    channel can land one ULP either side of the CPU's value. That is
    invisible until the exact result sits on a rounding midpoint, which is
    where it was first seen — a sphere's ambient green of 190 * 0.25 = 47.5,
    quantizing to 48 on one and 47 on the other.

    So tests that interpolate real shading allow one level, and say so. A
    tolerance wide enough to hide a genuine disagreement would defeat the
    point; one level cannot hide a wrong color, a wrong depth or a wrong
    pixel.

    Args:
        left: First image.
        right: Second image.
        tolerance: How many levels a channel may differ by and still count as
            a match. Zero, unless the test interpolates color.

    Returns:
        The number of differing pixels.

    Raises:
        Error: If a coordinate is out of bounds.
    """
    var differences = 0
    for y in range(left.height):
        for x in range(left.width):
            var a = left.get_pixel(x, y)
            var b = right.get_pixel(x, y)
            if (
                _apart(a.r, b.r) > tolerance
                or _apart(a.g, b.g) > tolerance
                or _apart(a.b, b.b) > tolerance
                or _apart(a.a, b.a) > tolerance
            ):
                differences += 1
    return differences


def count_foreground(image: Framebuffer) raises -> Int:
    """Return how many pixels hold the foreground color.

    Parity between two renderers says nothing if both drew nothing, so the
    comparison tests assert on this as well. Two of them used to fill zero
    pixels — their triangles lay entirely outside the image — and compared
    one blank image against another for months.

    Args:
        image: The framebuffer to inspect.

    Returns:
        The number of foreground pixels.

    Raises:
        Error: If a coordinate is out of bounds.
    """
    var filled = 0
    for y in range(image.height):
        for x in range(image.width):
            var pixel = image.get_pixel(x, y)
            if (
                pixel.r == FOREGROUND.r
                and pixel.g == FOREGROUND.g
                and pixel.b == FOREGROUND.b
            ):
                filled += 1
    return filled


def assert_partly_covered(image: Framebuffer) raises:
    """Assert the triangle is visible but does not fill the whole image.

    Args:
        image: The framebuffer to inspect.

    Raises:
        Error: If nothing was drawn, or everything was.
    """
    var filled = count_foreground(image)
    assert_true(filled > 0, "the triangle covered no pixels at all")
    assert_true(
        filled < image.width * image.height,
        "the triangle covered the entire image, so no edge was tested",
    )


def rendered[
    C: Camera
](
    renderer: Renderer,
    mut scene: Scene,
    assets: Assets,
    meshes: List[Mesh],
    camera: C,
) raises -> Framebuffer:
    """Render `meshes` in `scene`; see `prepared`.

    Args:
        renderer: The renderer to draw with.
        scene: The scene to draw; its mesh list is replaced.
        assets: The geometry, materials and textures the meshes name.
        meshes: What to draw.
        camera: The camera to project through.

    Returns:
        The rendered image.

    Raises:
        Error: If the render fails.
    """
    scene.meshes = meshes.copy()
    return renderer.render(scene, assets, camera)


def prepared[
    C: Camera
](
    renderer: Renderer,
    mut scene: Scene,
    assets: Assets,
    meshes: List[Mesh],
    camera: C,
) raises -> List[RasterVertex]:
    """`Renderer.prepare` with a mesh list, as `rendered` is for `render`.

    Args:
        renderer: The renderer to prepare with.
        scene: The scene to draw; its mesh list is replaced.
        assets: The geometry, materials and textures the meshes name.
        meshes: What to draw.
        camera: The camera to project through.

    Returns:
        Raster vertices, three per triangle.

    Raises:
        Error: If preparation fails.
    """
    scene.meshes = meshes.copy()
    return renderer.prepare(scene, assets, camera)


def skipped_for_lack_of_a_gpu(name: String) -> Bool:
    """Return True if there is no accelerator, saying so on the way out.

    A test that returns early looks identical to one that passed. Announcing
    the skip is what keeps "the GPU tests are green" from meaning "the GPU
    tests never ran".
    """
    if available():
        return False
    print("SKIP (no accelerator):", name)
    return True


def cpu_render(
    triangle: Triangle, width: Int, height: Int
) raises -> Framebuffer:
    """Return the CPU rasterizer's output for the same inputs.

    Args:
        triangle: Screen-space triangle to fill.
        width: Image width.
        height: Image height.

    Returns:
        The rendered framebuffer.

    Raises:
        Error: If the dimensions are invalid.
    """
    var target = Framebuffer(width, height, BACKGROUND)
    rasterize(triangle, target, FOREGROUND)
    return target^


def test_availability_is_answerable() raises:
    # Whatever the answer, asking must not raise.
    var present = available()
    assert_true(present or not present)


def test_gpu_matches_the_cpu_rasterizer() raises:
    if skipped_for_lack_of_a_gpu("gpu matches the cpu rasterizer"):
        return
    # These corners used to be (50,180), (160,40), (275,190) in an 80x60
    # image, which is entirely off the bottom and right. Both renderers
    # returned a cleared buffer and the parity check passed on nothing.
    var triangle = Triangle(Vector2(10, 50), Vector2(40, 8), Vector2(72, 54))
    var gpu = render(triangle, 80, 60, BACKGROUND, FOREGROUND)
    var cpu = cpu_render(triangle, 80, 60)
    assert_partly_covered(cpu)
    assert_equal(count_mismatches(cpu, gpu), 0)


def test_gpu_matches_the_cpu_on_a_clockwise_triangle() raises:
    if skipped_for_lack_of_a_gpu("gpu matches the cpu on a clockwise triangle"):
        return
    # Opposite winding takes the other side of the kernel's area test.
    var triangle = Triangle(Vector2(8, 40), Vector2(58, 44), Vector2(32, 6))
    var gpu = render(triangle, 64, 48, BACKGROUND, FOREGROUND)
    var cpu = cpu_render(triangle, 64, 48)
    assert_partly_covered(cpu)
    assert_equal(count_mismatches(cpu, gpu), 0)


def test_gpu_matches_the_cpu_on_a_degenerate_triangle() raises:
    if skipped_for_lack_of_a_gpu(
        "gpu matches the cpu on a degenerate triangle"
    ):
        return
    # Three collinear points have zero area and must cover nothing.
    var triangle = Triangle(Vector2(0, 0), Vector2(10, 10), Vector2(20, 20))
    var gpu = render(triangle, 32, 32, BACKGROUND, FOREGROUND)
    var cpu = cpu_render(triangle, 32, 32)
    assert_equal(count_mismatches(cpu, gpu), 0)


def test_gpu_matches_the_cpu_when_the_triangle_is_offscreen() raises:
    if skipped_for_lack_of_a_gpu(
        "gpu matches the cpu when the triangle is offscreen"
    ):
        return
    var triangle = Triangle(
        Vector2(-99, -99), Vector2(-80, -99), Vector2(-99, -80)
    )
    var gpu = render(triangle, 32, 32, BACKGROUND, FOREGROUND)
    var cpu = cpu_render(triangle, 32, 32)
    assert_equal(count_mismatches(cpu, gpu), 0)


def test_a_renderer_can_be_created_after_another_was_destroyed() raises:
    if skipped_for_lack_of_a_gpu(
        "a renderer can be created after another was destroyed"
    ):
        return
    # `render` builds a GpuRenderer, uses it and lets it die. Under CUDA on
    # WSL 2 the second one hung in its constructor for as long as the first
    # released its context before its buffers -- see GpuRenderer.__deinit__.
    # The Makefile's budget turns that hang into a failure; this names it.
    var triangle = Triangle(Vector2(2, 14), Vector2(8, 2), Vector2(14, 14))
    var first = render(triangle, 16, 16, BACKGROUND, FOREGROUND)
    var second = render(triangle, 16, 16, BACKGROUND, FOREGROUND)
    assert_partly_covered(first)
    assert_equal(count_mismatches(first, second), 0)


def test_they_agree_on_pixels_lying_exactly_on_an_edge() raises:
    # Corners on whole pixels put sample points exactly on the edges, which is
    # where the fill rule decides and where a difference between the two
    # implementations would show. Before both used the same fixed-point rule,
    # these tests passed only because their triangles avoided such pixels.
    if skipped_for_lack_of_a_gpu(
        "they agree on pixels lying exactly on an edge"
    ):
        return
    var triangle = Triangle(Vector2(4, 4), Vector2(28, 4), Vector2(28, 20))
    var gpu = render(triangle, 32, 24, BACKGROUND, FOREGROUND)
    var cpu = cpu_render(triangle, 32, 24)
    assert_partly_covered(cpu)
    assert_equal(count_mismatches(cpu, gpu), 0)


def test_they_agree_on_both_halves_of_a_shared_diagonal() raises:
    # The two triangles of a quad, drawn into one image by each renderer.
    if skipped_for_lack_of_a_gpu(
        "they agree on both halves of a shared diagonal"
    ):
        return
    var upper = Triangle(Vector2(2, 2), Vector2(26, 2), Vector2(26, 18))
    var gpu = render(upper, 32, 24, BACKGROUND, FOREGROUND)
    var cpu = cpu_render(upper, 32, 24)
    assert_partly_covered(cpu)
    assert_equal(count_mismatches(cpu, gpu), 0)
    var lower = Triangle(Vector2(2, 2), Vector2(26, 18), Vector2(2, 18))
    var gpu_lower = render(lower, 32, 24, BACKGROUND, FOREGROUND)
    var cpu_lower = cpu_render(lower, 32, 24)
    assert_partly_covered(cpu_lower)
    assert_equal(count_mismatches(cpu_lower, gpu_lower), 0)


def test_size_not_divisible_by_the_tile_is_handled() raises:
    if skipped_for_lack_of_a_gpu("size not divisible by the tile is handled"):
        return
    # 17x13 leaves a partial tile on both edges, which the kernel must clip.
    var triangle = Triangle(Vector2(2, 11), Vector2(8, 2), Vector2(15, 12))
    var gpu = render(triangle, 17, 13, BACKGROUND, FOREGROUND)
    var cpu = cpu_render(triangle, 17, 13)
    assert_equal(gpu.width, 17)
    assert_equal(gpu.height, 13)
    assert_partly_covered(cpu)
    assert_equal(count_mismatches(cpu, gpu), 0)


def test_zero_width_is_rejected() raises:
    with assert_raises():
        _ = render(
            Triangle(Vector2(0, 0), Vector2(1, 0), Vector2(0, 1)),
            0,
            8,
            BACKGROUND,
            FOREGROUND,
        )


def test_negative_height_is_rejected() raises:
    with assert_raises():
        _ = render(
            Triangle(Vector2(0, 0), Vector2(1, 0), Vector2(0, 1)),
            8,
            -1,
            BACKGROUND,
            FOREGROUND,
        )


# --- the multi-triangle path ------------------------------------------------


def corner(
    x: Float32,
    y: Float32,
    z: Float32,
    inv_w: Float32,
    color: Color,
    blend: Blending = OPAQUE,
) -> RasterVertex:
    """Return a raster vertex, for building test triangles.

    Whether the surface composites is stated rather than inferred from its
    alpha, because that is how the renderer states it.
    """
    return RasterVertex(
        x, y, z, inv_w, FloatColor(of=color), 0, 0, NO_TEXTURE, blend
    )


def cpu_render_triangles(
    corners: List[RasterVertex],
    width: Int,
    height: Int,
    clear: Color = BACKGROUND,
) raises -> Framebuffer:
    """Return the CPU rasterizer's output for the same prepared triangles.

    Args:
        corners: Raster vertices, three per triangle.
        width: Image width.
        height: Image height.
        clear: The color to clear to.

    Returns:
        The rendered framebuffer.

    Raises:
        Error: If the dimensions are invalid.
    """
    var target = RenderTarget(width, height, clear)
    for index in range(len(corners) // 3):
        rasterize_shaded(
            corners[index * 3],
            corners[index * 3 + 1],
            corners[index * 3 + 2],
            target,
        )
    return target.resolve()


def overlapping_pair() -> List[RasterVertex]:
    """Return two overlapping triangles, the red one nearer than the green."""
    var corners = List[RasterVertex]()
    # Far, green, drawn first.
    corners.append(corner(2, 2, 0.8, 1, Color(0, 255, 0)))
    corners.append(corner(30, 2, 0.8, 1, Color(0, 255, 0)))
    corners.append(corner(2, 22, 0.8, 1, Color(0, 255, 0)))
    # Near, red, overlapping it.
    corners.append(corner(8, 6, 0.2, 1, Color(255, 0, 0)))
    corners.append(corner(34, 6, 0.2, 1, Color(255, 0, 0)))
    corners.append(corner(8, 26, 0.2, 1, Color(255, 0, 0)))
    return corners^


def test_the_gpu_resolves_depth_between_overlapping_triangles() raises:
    if skipped_for_lack_of_a_gpu("gpu resolves depth between triangles"):
        return
    var corners = overlapping_pair()
    var gpu = render_triangles(corners, 36, 30, BACKGROUND)
    var cpu = cpu_render_triangles(corners, 36, 30)
    # Both colors are visible, so the overlap really is partial.
    var reds = 0
    var greens = 0
    for y in range(30):
        for x in range(36):
            var pixel = cpu.get_pixel(x, y)
            if pixel.r > 200:
                reds += 1
            elif pixel.g > 200:
                greens += 1
    assert_true(reds > 0 and greens > 0, "the triangles did not overlap")
    assert_equal(count_mismatches(cpu, gpu), 0)


def test_submitting_the_nearer_triangle_first_changes_nothing() raises:
    # Depth, not draw order, decides. On the GPU each thread owns its pixel
    # and keeps the nearest it finds, so order must not matter there either.
    if skipped_for_lack_of_a_gpu("submission order does not matter"):
        return
    var forwards = overlapping_pair()
    var backwards = List[RasterVertex]()
    for index in range(3):
        backwards.append(forwards[index + 3])
    for index in range(3):
        backwards.append(forwards[index])

    var first = render_triangles(forwards, 36, 30, BACKGROUND)
    var second = render_triangles(backwards, 36, 30, BACKGROUND)
    assert_equal(count_mismatches(first, second), 0)


def test_the_gpu_matches_the_cpu_on_a_perspective_gradient() raises:
    # Differing inv_w across the corners, so the perspective correction is
    # doing real work. Both implementations must apply it identically.
    if skipped_for_lack_of_a_gpu("gpu matches the cpu on a gradient"):
        return
    var corners = List[RasterVertex]()
    corners.append(corner(-5, -5, 0.5, 1.0, Color(255, 0, 0)))
    corners.append(corner(40, -5, 0.5, 0.25, Color(0, 0, 255)))
    corners.append(corner(-5, 40, 0.5, 0.6, Color(0, 255, 0)))
    var gpu = render_triangles(corners, 32, 24, BACKGROUND)
    var cpu = cpu_render_triangles(corners, 32, 24)
    # A gradient, not a flat fill: the corners must actually differ.
    assert_true(cpu.get_pixel(0, 0).r != cpu.get_pixel(31, 0).r)
    assert_equal(count_mismatches(cpu, gpu), 0)


def test_drawing_no_triangles_clears_to_the_background() raises:
    if skipped_for_lack_of_a_gpu("drawing nothing clears the target"):
        return
    var image = render_triangles(List[RasterVertex](), 16, 12, BACKGROUND)
    for y in range(12):
        for x in range(16):
            assert_equal(image.get_pixel(x, y).r, BACKGROUND.r)
            assert_equal(image.get_pixel(x, y).g, BACKGROUND.g)
            assert_equal(image.get_pixel(x, y).b, BACKGROUND.b)


def test_a_renderer_can_be_drawn_into_more_than_once() raises:
    # The reason `GpuRenderer` exists: an animation reuses one context and one
    # render target instead of allocating both per frame. A second draw must
    # completely replace the first, not blend with it.
    if skipped_for_lack_of_a_gpu("a renderer can be reused"):
        return
    var renderer = GpuRenderer(36, 30)
    var corners = overlapping_pair()
    renderer.draw(corners, BACKGROUND)
    var first = renderer.read_back()

    renderer.draw(List[RasterVertex](), BACKGROUND)
    var cleared = renderer.read_back()
    assert_equal(cleared.get_pixel(18, 15).r, BACKGROUND.r)

    # And drawing the original again reproduces it exactly.
    renderer.draw(corners, BACKGROUND)
    var again = renderer.read_back()
    assert_equal(count_mismatches(first, again), 0)


def test_a_renderer_grows_its_buffer_for_more_triangles() raises:
    # The vertex buffer starts at one triangle. Submitting more must grow it
    # rather than reading past the end or silently dropping the rest.
    if skipped_for_lack_of_a_gpu("a renderer grows its vertex buffer"):
        return
    var renderer = GpuRenderer(36, 30)
    renderer.draw(overlapping_pair(), BACKGROUND)
    var grown = renderer.read_back()
    var expected = cpu_render_triangles(overlapping_pair(), 36, 30)
    assert_equal(count_mismatches(expected, grown), 0)


def _strand_field() -> List[RasterVertex]:
    """Return thin, tiny and blended triangles on and across the 16-pixel
    tile seams, as strand hair draws them, over one far triangle too large
    to snap exactly."""
    var corners = List[RasterVertex]()
    # Behind everything, and past the binning's snap limit: it goes in
    # every tile.
    corners.append(corner(-3.0e7, -3.0e7, 0.99, 1, Color(20, 30, 40)))
    corners.append(corner(3.0e7, -3.0e7, 0.99, 1, Color(20, 30, 40)))
    corners.append(corner(0, 3.0e7, 0.99, 1, Color(20, 30, 40)))
    var seed = UInt64(298)
    for strand in range(300):
        var draws = SIMD[DType.float32, 4]()
        for lane in range(4):
            seed = seed * 6364136223846793005 + 1442695040888963407
            draws[lane] = Float32(Int((seed >> 33) % 10000)) / 10000
        var x = draws[0] * 60 - 3
        var y = draws[1] * 44 - 3
        var dx = draws[2] * 4 - 2
        var dy = draws[3] * 4 - 2
        var z = Float32(strand % 17) / 20
        var color = Color(
            UInt8(strand * 7 % 256),
            UInt8(strand * 13 % 256),
            UInt8(strand * 29 % 256),
            UInt8(64 + strand % 128),
        )
        var blend = BLEND if strand % 3 == 0 else OPAQUE
        corners.append(corner(x, y, z, 1, color, blend))
        corners.append(corner(x + dx, y + 0.25, z, 1, color, blend))
        corners.append(corner(x + dx * 0.5 + 0.3, y + dy, z, 1, color, blend))
    # Slivers along the seams at x = 16 and 32 and y = 16 and 32.
    for seam in range(1, 3):
        var at = Float32(16 * seam)
        corners.append(corner(at - 0.5, 0, 0.05, 1, Color(255, 255, 0)))
        corners.append(corner(at + 0.5, 0, 0.05, 1, Color(255, 255, 0)))
        corners.append(corner(at, 37, 0.05, 1, Color(255, 255, 0)))
        corners.append(corner(0, at - 0.03, 0.04, 1, Color(0, 255, 255)))
        corners.append(corner(53, at, 0.04, 1, Color(0, 255, 255)))
        corners.append(corner(0, at + 0.06, 0.04, 1, Color(0, 255, 255)))
    return corners^


def test_both_backends_agree_on_a_binned_strand_field() raises:
    # Each pixel walks only its tile's triangles. The field crosses every
    # seam of a 53 x 37 image, which is not a whole number of tiles, and
    # mixes depth-tested and blended triangles, so a triangle missing from
    # a tile or a tile's triangles out of order changes some pixel.
    if skipped_for_lack_of_a_gpu("both backends agree on a binned field"):
        return
    var corners = _strand_field()
    var renderer = GpuRenderer(53, 37)
    renderer.draw(corners, BACKGROUND)
    var gpu = renderer.read_back()
    var cpu = cpu_render_triangles(corners, 53, 37)
    assert_equal(count_mismatches(cpu, gpu), 0)
    # A second, smaller frame reuses the grown draw buffer.
    var fewer = List[RasterVertex]()
    for index in range(3, 3 + 60 * 3):
        fewer.append(corners[index])
    renderer.draw(fewer, BACKGROUND)
    assert_equal(
        count_mismatches(
            cpu_render_triangles(fewer, 53, 37), renderer.read_back()
        ),
        0,
    )


def test_both_backends_keep_the_pixels_outside_a_scissor() raises:
    # The pair drawn under a scissor on the left half, then under one on
    # the right half with another background. Each draw clears and draws
    # its own half and leaves the other's, on both backends alike.
    if skipped_for_lack_of_a_gpu("both backends keep pixels outside a scissor"):
        return
    var corners = overlapping_pair()
    var left = Rect(0, 0, 18, 30)
    var right = Rect(18, 0, 18, 30)
    var other = Color(0, 40, 0)
    var target = RenderTarget(36, 30, BACKGROUND)
    target.set_scissor(left)
    target.clear_inside(left, BACKGROUND)
    rasterize_all(
        corners,
        target,
        SHADE_LIT,
        TextureStore(),
        Lighting.uniform(),
        1,
        FogView.none(),
    )
    target.set_scissor(right)
    target.clear_inside(right, other)
    rasterize_all(
        corners,
        target,
        SHADE_LIT,
        TextureStore(),
        Lighting.uniform(),
        1,
        FogView.none(),
    )
    var cpu = target.resolve()
    var renderer = GpuRenderer(36, 30)
    renderer.draw(corners, BACKGROUND, scissor=left)
    renderer.draw(corners, other, scissor=right)
    var gpu = renderer.read_back()
    assert_equal(count_mismatches(cpu, gpu), 0)
    # Both halves hold the other's background at their corners, so each
    # draw cleared its own half and not the other's.
    assert_equal(gpu.get_pixel(0, 0).g, BACKGROUND.g)
    assert_equal(gpu.get_pixel(35, 0).g, other.g)
    # A scissor reaching outside the target is refused before a launch.
    with assert_raises(contains="inside the target"):
        renderer.draw(corners, BACKGROUND, scissor=Rect(20, 0, 20, 30))
    # And the first draw a fresh renderer makes under a scissor clears
    # the rest to the background rather than leaving it undefined.
    var fresh = GpuRenderer(36, 30)
    fresh.draw(corners, other, scissor=left)
    var first = fresh.read_back()
    assert_equal(first.get_pixel(30, 2).g, other.g)
    assert_equal(first.get_pixel(30, 2).r, other.r)


def test_a_fresh_scissored_draw_clears_the_rest_through_the_same_curve() raises:
    # A white background under Reinhard is a mid gray, inside the scissor
    # and outside it alike, as a fresh host target resolves whole through
    # one curve. The first clear used to take the defaults and leave the
    # outside white.
    if skipped_for_lack_of_a_gpu(
        "a fresh scissored draw clears through the curve"
    ):
        return
    var renderer = GpuRenderer(8, 4)
    renderer.draw(
        List[RasterVertex](),
        Color(255, 255, 255),
        tone_mapping=REINHARD_TONE_MAPPING,
        scissor=Rect(0, 0, 4, 4),
    )
    var image = renderer.read_back()
    var inside = image.get_pixel(1, 1)
    var outside = image.get_pixel(6, 1)
    assert_equal(inside.r, outside.r)
    assert_equal(inside.g, outside.g)
    assert_equal(inside.b, outside.b)
    assert_true(inside.r < 255, "the curve was not applied")
    var target = RenderTarget(8, 4, Color(255, 255, 255))
    var cpu = target.resolve(1, REINHARD_TONE_MAPPING, 1.0)
    assert_equal(count_mismatches(cpu, image), 0)
    # An invalid request is refused before the clear, on a fresh
    # renderer: nothing was drawn, and a later valid draw still clears.
    var untouched = GpuRenderer(8, 4)
    with assert_raises():
        untouched.draw(
            List[RasterVertex](),
            Color(255, 255, 255),
            exposure=-1,
            scissor=Rect(0, 0, 4, 4),
        )
    untouched.draw(
        List[RasterVertex](), Color(0, 0, 255), scissor=Rect(0, 0, 4, 4)
    )
    assert_equal(untouched.read_back().get_pixel(6, 1).b, 255)


def test_both_backends_agree_through_an_offset_viewport_and_a_scissor() raises:
    # A lit box, a translucent pane and a dashed line, through a viewport
    # off center and a scissor smaller than it, under a linear fog and the
    # ACES curve. The host draws it with `render`, the device with the
    # same prepared frame and the same scissor, and the two images agree
    # to a level, the untouched background included.
    if skipped_for_lack_of_a_gpu(
        "both backends agree through a viewport and a scissor"
    ):
        return
    var renderer = Renderer(48, 36)
    renderer.set_background(Color(30, 20, 40))
    renderer.set_viewport(Rect(6, 4, 30, 24))
    renderer.set_scissor(Rect(10, 6, 24, 20))
    renderer.set_scissor_test(True)
    renderer.set_tone_mapping(ACES_FILMIC_TONE_MAPPING, 0.9)

    var assets = Assets()
    var box = assets.geometries.add(cube(Length(1.2, METER)))
    var pane = assets.geometries.add(
        plane(Length(2.4, METER), Length(1.6, METER), 1, 1)
    )
    var path = BufferGeometry()
    path.set_attribute(
        String(POSITION),
        BufferAttribute([-3.0, -0.9, 0.5, 3.0, 0.9, 0.5], 3),
    )
    var stroke = assets.geometries.add(path^)
    var orange = assets.materials.add(Material(Color(255, 140, 40)))
    var glass = assets.materials.add(
        Material(
            Color(120, 255, 160),
            NO_TEXTURE,
            DOUBLE_SIDE,
            0.45,
            transparent=True,
        )
    )
    var dashed = assets.materials.add(
        line_dashed_material(
            Color(255, 255, 255),
            dash_size=Length(0.4, METER),
            gap_size=Length(0.2, METER),
        )
    )

    var scene = Scene()
    var block = Object3D()
    block.set_euler(
        Angle(25.0, DEGREE), Angle(35.0, DEGREE), Angle(0.0, DEGREE)
    )
    var block_node = scene.add(block^)
    var sheet = Object3D()
    sheet.set_position(0.2, 0.1, 1.0)
    var sheet_node = scene.add(sheet^)
    var sun = Object3D()
    sun.set_position(0.4, 0.8, 0.5)
    var sun_node = scene.add(sun^)
    scene.add_light(directional_light(Color(255, 255, 255), sun_node, 2.0))
    scene.add_light(ambient_light(Color(255, 255, 255), 0.4))
    scene.fog = linear_fog(
        Color(160, 170, 190), Length(2.0, METER), Length(8.0, METER)
    )
    scene.update()
    scene.add_mesh(Mesh(box, orange, block_node))
    scene.add_mesh(Mesh(pane, glass, sheet_node))
    scene.add_line(Line(stroke, dashed, block_node))

    var camera = PerspectiveCamera(
        Angle(50.0, DEGREE),
        Float32(30) / Float32(24),
        Length(0.1, METER),
        Length(100.0, METER),
    )
    camera.place(Vector3(0, 0.6, 3.4), Vector3(0, 0, 0))
    var cpu = renderer.render(scene, assets, camera)

    var frame = renderer.prepare_frame(scene, assets, camera)
    assert_true(len(frame.whole_corners()) > 0, "nothing was prepared")
    assert_true(len(frame.segments) > 0, "no segment was prepared")
    var lighting = Lighting(
        scene,
        camera.visible_layers(),
        camera_position(scene, camera),
        toward_camera(scene, camera),
    )
    var gpu = render_triangles(
        frame.whole_corners(),
        48,
        36,
        renderer.background,
        SHADE_TEXTURE,
        assets.textures,
        lighting,
        FogView(scene.fog),
        ACES_FILMIC_TONE_MAPPING,
        0.9,
        frame.segments,
        frame.draws,
        Rect(10, 6, 24, 20),
    )
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)
    # Something was drawn inside the scissor, and nothing outside it.
    var inside = 0
    var outside = 0
    for y in range(36):
        for x in range(48):
            var pixel = gpu.get_pixel(x, y)
            var untouched = pixel.r == cpu.get_pixel(0, 0).r and (
                pixel.g == cpu.get_pixel(0, 0).g
            )
            if Rect(10, 6, 24, 20).contains_pixel(x, y, 36):
                if not untouched:
                    inside += 1
            elif not untouched:
                outside += 1
    assert_true(inside > 0, "nothing was drawn inside the scissor")
    assert_equal(outside, 0)


def test_a_partial_triangle_is_rejected() raises:
    if skipped_for_lack_of_a_gpu("a partial triangle is rejected"):
        return
    var renderer = GpuRenderer(8, 8)
    var corners = List[RasterVertex]()
    corners.append(corner(0, 0, 0, 1, Color(255, 0, 0)))
    corners.append(corner(4, 0, 0, 1, Color(255, 0, 0)))
    with assert_raises():
        renderer.draw(corners, BACKGROUND)


def glowing(
    base: RasterVertex, glow: FloatColor, map: TextureId = NO_TEXTURE
) -> RasterVertex:
    """Return `base` giving off `glow`, through `map` if one is named."""
    return RasterVertex(
        base.x,
        base.y,
        base.z,
        base.inv_w,
        base.color,
        base.u,
        base.v,
        base.texture,
        base.blend,
        base.normal,
        base.world,
        base.kind,
        glow,
        map,
    )


# --- one prepared scene, both backends --------------------------------------


def test_both_backends_agree_on_a_whole_prepared_scene() raises:
    # The architecture claim, checked rather than asserted in a comment: the
    # renderer prepares triangles once, and the CPU and GPU rasterizers fill
    # exactly the same list. Anything that drifted between the two — the fill
    # rule, the depth test, the perspective correction, the quantization —
    # shows up here as differing pixels.
    if skipped_for_lack_of_a_gpu("both backends agree on a prepared scene"):
        return
    var renderer = Renderer(48, 36)
    renderer.set_background(BACKGROUND)

    var assets = Assets()
    var box = assets.geometries.add(cube(Length(1.0, METER)))
    var ball = assets.geometries.add(sphere(Length(0.7, METER), 12, 8))

    var scene = Scene()
    var left = Object3D()
    left.set_position(-0.9, 0, 0)
    left.set_euler(Angle(25.0, DEGREE), Angle(35.0, DEGREE), Angle(0.0, DEGREE))
    var left_node = scene.add(left^)
    var right = Object3D()
    right.set_position(0.9, 0, 0.4)
    var right_node = scene.add(right^)
    light_the(scene)
    scene.update()

    var camera = PerspectiveCamera(
        Angle(50.0, DEGREE),
        Float32(48) / Float32(36),
        Length(0.1, METER),
        Length(100.0, METER),
    )
    camera.place(Vector3(0, 0.6, 3.0), Vector3(0, 0, 0))

    var meshes = List[Mesh]()
    meshes.append(
        Mesh(
            box, assets.materials.add(Material(Color(255, 140, 40))), left_node
        )
    )
    meshes.append(
        Mesh(
            ball,
            assets.materials.add(Material(Color(90, 190, 255))),
            right_node,
        )
    )

    # Prepared once, filled twice.
    var corners = prepared(renderer, scene, assets, meshes, camera)
    assert_true(len(corners) > 0, "the scene prepared no triangles")
    assert_equal(len(corners) % 3, 0)

    # "Prepared once, filled twice" has to be literally true or the test is
    # weaker than it reads: calling `render` here would prepare the scene a
    # second time and compare two pipelines rather than two rasterizers.
    # Lighting is per fragment now and is no longer baked into the corners,
    # so both sides get the same resolved lights as well as the same list.
    var lighting = Lighting(scene)
    var target = RenderTarget(48, 36, BACKGROUND)
    for triangle in range(len(corners) // 3):  # pragma: no branch
        rasterize_shaded(
            corners[triangle * 3],
            corners[triangle * 3 + 1],
            corners[triangle * 3 + 2],
            target,
            SHADE_LIT,
            assets.textures,
            lighting,
        )
    var cpu = target.resolve()
    var gpu = render_triangles(
        corners, 48, 36, BACKGROUND, SHADE_LIT, TextureStore(), lighting
    )

    # A real image: both meshes visible, and plenty of background left.
    var drawn = 48 * 36 - count_background(cpu, BACKGROUND)
    assert_true(drawn > 100, "the scene barely drew anything")
    assert_true(drawn < 48 * 36, "the scene filled the whole image")
    # One level of tolerance: this scene interpolates real shading, and the
    # two do not round identically. See `count_mismatches`.
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)


def test_both_backends_agree_on_vertex_colors() raises:
    # A cube colored by its own vertices, each corner's color taken from
    # where it sits, lit and turned so several faces show: the per-corner
    # color both rasterizers interpolate now varies within a mesh, and
    # they must still fill the same list to the same pixels.
    if skipped_for_lack_of_a_gpu("both backends agree on vertex colors"):
        return
    var renderer = Renderer(48, 36)
    renderer.set_background(BACKGROUND)

    var assets = Assets()
    var box = cube(Length(1.2, METER))
    var tints = List[Float32]()
    ref positions = box.attribute_view(String(POSITION))
    for vertex in range(positions.count()):
        var at = positions.vector3(vertex)
        tints.append((at.x + 0.6) / 1.2)
        tints.append((at.y + 0.6) / 1.2)
        tints.append((at.z + 0.6) / 1.2)
    box.set_attribute(String(COLOR), BufferAttribute(tints^, 3))
    var tinted = assets.geometries.add(box^)

    var scene = Scene()
    var turned = Object3D()
    turned.set_euler(
        Angle(30.0, DEGREE), Angle(40.0, DEGREE), Angle(0.0, DEGREE)
    )
    var node = scene.add(turned^)
    light_the(scene)
    scene.update()

    var camera = PerspectiveCamera(
        Angle(50.0, DEGREE),
        Float32(48) / Float32(36),
        Length(0.1, METER),
        Length(100.0, METER),
    )
    camera.place(Vector3(0, 0.5, 3.0), Vector3(0, 0, 0))

    var meshes = List[Mesh]()
    meshes.append(
        Mesh(
            tinted,
            assets.materials.add(
                Material(Color(255, 255, 255), vertex_colors=True)
            ),
            node,
        )
    )

    var corners = prepared(renderer, scene, assets, meshes, camera)
    assert_true(len(corners) > 0, "the cube prepared no triangles")
    var lighting = Lighting(scene)
    var target = RenderTarget(48, 36, BACKGROUND)
    for triangle in range(len(corners) // 3):  # pragma: no branch
        rasterize_shaded(
            corners[triangle * 3],
            corners[triangle * 3 + 1],
            corners[triangle * 3 + 2],
            target,
            SHADE_LIT,
            assets.textures,
            lighting,
        )
    var cpu = target.resolve()
    var gpu = render_triangles(
        corners, 48, 36, BACKGROUND, SHADE_LIT, TextureStore(), lighting
    )
    var drawn = 48 * 36 - count_background(cpu, BACKGROUND)
    assert_true(drawn > 100, "the cube barely drew anything")
    assert_true(drawn < 48 * 36, "the cube filled the whole image")
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)


def test_both_backends_agree_on_a_layered_scene() raises:
    # The whole-scene test with the ball and a second sun moved to layer
    # one, which the camera does not watch. Both backends get the one list
    # `prepare` made without the ball and the one `Lighting` resolved
    # without that sun, and fill it to the same pixels.
    if skipped_for_lack_of_a_gpu("both backends agree on a layered scene"):
        return
    var renderer = Renderer(48, 36)
    renderer.set_background(BACKGROUND)

    var assets = Assets()
    var box = assets.geometries.add(cube(Length(1.0, METER)))
    var ball = assets.geometries.add(sphere(Length(0.7, METER), 12, 8))

    var scene = Scene()
    var left = Object3D()
    left.set_position(-0.9, 0, 0)
    left.set_euler(Angle(25.0, DEGREE), Angle(35.0, DEGREE), Angle(0.0, DEGREE))
    var left_node = scene.add(left^)
    var right = Object3D()
    right.set_position(0.9, 0, 0.4)
    right.layers.set(1)
    var right_node = scene.add(right^)
    light_the(scene)
    var extra = Object3D()
    extra.set_position(-1.0, 0.2, 2.0)
    var extra_node = scene.add(extra^)
    var unseen = directional_light(Color(255, 255, 255), extra_node)
    unseen.layers.set(1)
    scene.add_light(unseen)
    scene.update()

    var camera = PerspectiveCamera(
        Angle(50.0, DEGREE),
        Float32(48) / Float32(36),
        Length(0.1, METER),
        Length(100.0, METER),
    )
    camera.place(Vector3(0, 0.6, 3.0), Vector3(0, 0, 0))

    var meshes = List[Mesh]()
    meshes.append(
        Mesh(
            box, assets.materials.add(Material(Color(255, 140, 40))), left_node
        )
    )
    meshes.append(
        Mesh(
            ball,
            assets.materials.add(Material(Color(90, 190, 255))),
            right_node,
        )
    )
    var box_alone = List[Mesh]()
    box_alone.append(meshes[0])

    # The camera's list is the box's list: the ball is not in it.
    var corners = prepared(renderer, scene, assets, meshes, camera)
    var expected = prepared(renderer, scene, assets, box_alone, camera)
    assert_equal(len(corners), len(expected))
    assert_true(len(corners) > 0, "the scene prepared no triangles")

    # And the camera's lights are the two on layer zero, not the three.
    var lighting = Lighting(scene, visible=camera.visible_layers())
    assert_equal(lighting.count(), 1)
    assert_equal(Lighting(scene).count(), 2)

    var target = RenderTarget(48, 36, BACKGROUND)
    for triangle in range(len(corners) // 3):  # pragma: no branch
        rasterize_shaded(
            corners[triangle * 3],
            corners[triangle * 3 + 1],
            corners[triangle * 3 + 2],
            target,
            SHADE_LIT,
            assets.textures,
            lighting,
        )
    var cpu = target.resolve()
    var gpu = render_triangles(
        corners, 48, 36, BACKGROUND, SHADE_LIT, TextureStore(), lighting
    )
    var drawn = 48 * 36 - count_background(cpu, BACKGROUND)
    assert_true(drawn > 100, "the scene barely drew anything")
    assert_true(drawn < 48 * 36, "the scene filled the whole image")
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)


def test_both_backends_agree_under_point_lights() raises:
    # The whole-scene test again with bulbs instead of a sun: the fragment's
    # world position now matters, and so does `falloff`, on both sides. One
    # bulb falls off freely and one is cut off, so both branches run.
    if skipped_for_lack_of_a_gpu("both backends agree under point lights"):
        return
    var renderer = Renderer(48, 36)
    renderer.set_background(BACKGROUND)

    var assets = Assets()
    var box = assets.geometries.add(cube(Length(1.0, METER)))
    var ball = assets.geometries.add(sphere(Length(0.7, METER), 12, 8))

    var scene = Scene()
    var left = Object3D()
    left.set_position(-0.9, 0, 0)
    left.set_euler(Angle(25.0, DEGREE), Angle(35.0, DEGREE), Angle(0.0, DEGREE))
    var left_node = scene.add(left^)
    var right = Object3D()
    right.set_position(0.9, 0, 0.4)
    var right_node = scene.add(right^)
    var warm = Object3D()
    warm.set_position(0.5, 1.0, 1.5)
    var warm_node = scene.add(warm^)
    scene.add_light(point_light(Color(255, 220, 180), warm_node, 0.8))
    var cool = Object3D()
    cool.set_position(-1.5, 0.5, 1.0)
    var cool_node = scene.add(cool^)
    scene.add_light(point_light(Color(120, 160, 255), cool_node, 1.5, 1.0, 2.5))
    scene.add_light(ambient_light(Color(255, 255, 255), 0.1))
    scene.update()

    var camera = PerspectiveCamera(
        Angle(50.0, DEGREE),
        Float32(48) / Float32(36),
        Length(0.1, METER),
        Length(100.0, METER),
    )
    camera.place(Vector3(0, 0.6, 3.0), Vector3(0, 0, 0))

    var meshes = List[Mesh]()
    meshes.append(
        Mesh(
            box, assets.materials.add(Material(Color(255, 140, 40))), left_node
        )
    )
    meshes.append(
        Mesh(
            ball,
            assets.materials.add(Material(Color(90, 190, 255))),
            right_node,
        )
    )

    var corners = prepared(renderer, scene, assets, meshes, camera)
    var lighting = Lighting(scene)
    assert_equal(lighting.point_count(), 2)
    var target = RenderTarget(48, 36, BACKGROUND)
    for triangle in range(len(corners) // 3):  # pragma: no branch
        rasterize_shaded(
            corners[triangle * 3],
            corners[triangle * 3 + 1],
            corners[triangle * 3 + 2],
            target,
            SHADE_LIT,
            assets.textures,
            lighting,
        )
    var cpu = target.resolve()
    var gpu = render_triangles(
        corners, 48, 36, BACKGROUND, SHADE_LIT, TextureStore(), lighting
    )
    var drawn = 48 * 36 - count_background(cpu, BACKGROUND)
    assert_true(drawn > 100, "the scene barely drew anything")
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)


def test_both_backends_agree_under_hemisphere_and_spot_lights() raises:
    # The point-light scene again under a sky and two cones: one soft-edged
    # and aimed at the origin, one hard-edged with a cutoff and aimed at a
    # node. Every branch of both new kinds runs on both sides -- inside,
    # on the rim, outside, behind -- and the images must agree.
    if skipped_for_lack_of_a_gpu(
        "both backends agree under hemisphere and spot lights"
    ):
        return
    var renderer = Renderer(48, 36)
    renderer.set_background(BACKGROUND)

    var assets = Assets()
    var box = assets.geometries.add(cube(Length(1.0, METER)))
    var ball = assets.geometries.add(sphere(Length(0.7, METER), 12, 8))
    var floor = assets.geometries.add(
        plane(Length(6.0, METER), Length(6.0, METER), 2, 2)
    )

    var scene = Scene()
    var ground = Object3D()
    ground.set_position(0, -0.7, 0)
    ground.set_euler(
        Angle(-90.0, DEGREE), Angle(0.0, DEGREE), Angle(0.0, DEGREE)
    )
    var ground_node = scene.add(ground^)
    var left = Object3D()
    left.set_position(-0.9, 0, 0)
    left.set_euler(Angle(25.0, DEGREE), Angle(35.0, DEGREE), Angle(0.0, DEGREE))
    var left_node = scene.add(left^)
    var right = Object3D()
    right.set_position(0.9, 0, 0.4)
    var right_node = scene.add(right^)
    var sky = Object3D()
    sky.set_position(0.2, 3.0, 0.1)
    var sky_node = scene.add(sky^)
    scene.add_light(
        hemisphere_light(
            Color(120, 160, 255), Color(120, 80, 40), sky_node, 0.6 * FULL
        )
    )
    var soft = Object3D()
    soft.set_position(0.5, 2.5, 1.5)
    var soft_node = scene.add(soft^)
    scene.add_light(
        spot_light(
            Color(255, 220, 180),
            soft_node,
            3.0 * FULL,
            0.0,
            Angle(35.0, DEGREE),
            0.4,
        )
    )
    var hard = Object3D()
    hard.set_position(-1.8, 1.2, 1.2)
    var hard_node = scene.add(hard^)
    scene.add_light(
        spot_light(
            Color(255, 120, 120),
            hard_node,
            2.0 * FULL,
            4.0,
            Angle(25.0, DEGREE),
            0.0,
            2.0,
            left_node,
        )
    )
    scene.add_light(ambient_light(Color(255, 255, 255), 0.05 * FULL))
    scene.update()

    var camera = PerspectiveCamera(
        Angle(50.0, DEGREE),
        Float32(48) / Float32(36),
        Length(0.1, METER),
        Length(100.0, METER),
    )
    camera.place(Vector3(0, 0.8, 3.2), Vector3(0, 0, 0))

    var meshes = List[Mesh]()
    meshes.append(
        Mesh(
            floor,
            assets.materials.add(Material(Color(200, 200, 200))),
            ground_node,
        )
    )
    meshes.append(
        Mesh(
            box, assets.materials.add(Material(Color(255, 140, 40))), left_node
        )
    )
    meshes.append(
        Mesh(
            ball,
            assets.materials.add(Material(Color(90, 190, 255))),
            right_node,
        )
    )

    var corners = prepared(renderer, scene, assets, meshes, camera)
    var lighting = Lighting(scene)
    assert_equal(lighting.hemisphere_count(), 1)
    assert_equal(lighting.spot_count(), 2)
    var target = RenderTarget(48, 36, BACKGROUND)
    for triangle in range(len(corners) // 3):  # pragma: no branch
        rasterize_shaded(
            corners[triangle * 3],
            corners[triangle * 3 + 1],
            corners[triangle * 3 + 2],
            target,
            SHADE_LIT,
            assets.textures,
            lighting,
        )
    var cpu = target.resolve()
    var gpu = render_triangles(
        corners, 48, 36, BACKGROUND, SHADE_LIT, TextureStore(), lighting
    )
    var drawn = 48 * 36 - count_background(cpu, BACKGROUND)
    assert_true(drawn > 300, "the scene barely drew anything")
    # The cones really show: the floor is not lit evenly.
    var darkest = UInt8(255)
    var brightest = UInt8(0)
    for x in range(48):
        var shown = cpu.get_pixel(x, 30)
        if shown.r < darkest:
            darkest = shown.r
        if shown.r > brightest:
            brightest = shown.r
    assert_true(Int(brightest) - Int(darkest) > 40, "the cones left no pool")
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)


def compare_under_fog(fog: Fog, mode: ShadeMode) raises -> Framebuffer:
    """Render a floor, a box and a sphere lit by a sun and some fill on both
    backends under `fog`, assert they agree, and return the CPU image."""
    var renderer = Renderer(48, 36)
    renderer.set_background(BACKGROUND)
    var assets = Assets()
    var box = assets.geometries.add(cube(Length(1.0, METER)))
    var ball = assets.geometries.add(sphere(Length(0.7, METER), 12, 8))
    var floor = assets.geometries.add(
        plane(Length(30.0, METER), Length(30.0, METER), 3, 3)
    )
    var scene = Scene()
    var ground = Object3D()
    ground.set_position(0, -0.7, 0)
    ground.set_euler(
        Angle(-90.0, DEGREE), Angle(0.0, DEGREE), Angle(0.0, DEGREE)
    )
    var ground_node = scene.add(ground^)
    var left = Object3D()
    left.set_position(-0.9, 0, 0)
    left.set_euler(Angle(25.0, DEGREE), Angle(35.0, DEGREE), Angle(0.0, DEGREE))
    var left_node = scene.add(left^)
    var right = Object3D()
    right.set_position(0.9, 0, -3.0)
    var right_node = scene.add(right^)
    var sun = Object3D()
    sun.set_position(0.4, 0.8, 0.5)
    var sun_node = scene.add(sun^)
    scene.add_light(directional_light(Color(255, 255, 255), sun_node, 0.8))
    scene.add_light(ambient_light(Color(255, 255, 255), 0.15))
    scene.update()
    var meshes = List[Mesh]()
    meshes.append(
        Mesh(
            floor,
            assets.materials.add(Material(Color(200, 200, 200))),
            ground_node,
        )
    )
    meshes.append(
        Mesh(
            box, assets.materials.add(Material(Color(255, 140, 40))), left_node
        )
    )
    meshes.append(
        Mesh(
            ball,
            assets.materials.add(Material(Color(90, 190, 255), kind=BASIC)),
            right_node,
        )
    )
    scene.fog = fog
    var camera = PerspectiveCamera(
        Angle(50.0, DEGREE),
        Float32(48) / Float32(36),
        Length(0.1, METER),
        Length(100.0, METER),
    )
    camera.place(Vector3(0, 0.8, 3.2), Vector3(0, 0, 0))
    var corners = prepared(renderer, scene, assets, meshes, camera)
    var lighting = Lighting(scene)
    var view = FogView(scene.fog)
    var target = RenderTarget(48, 36, BACKGROUND)
    rasterize_all(corners, target, mode, assets.textures, lighting, 1, view)
    var cpu = target.resolve()
    var gpu = render_triangles(
        corners, 48, 36, BACKGROUND, mode, assets.textures, lighting, view
    )
    var drawn = 48 * 36 - count_background(cpu, BACKGROUND)
    assert_true(drawn > 300, "the scene barely drew anything")
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)
    return cpu^


def test_both_backends_agree_under_linear_and_exponential_fog() raises:
    # A floor running to the horizon, a lit box and an unlit sphere further
    # back, under each kind of fog: the depth is taken from the interpolated
    # world position on both sides, and every material is veiled.
    if skipped_for_lack_of_a_gpu("both backends agree under fog"):
        return
    var fog_color = Color(160, 170, 190)
    var clear = compare_under_fog(no_fog(), SHADE_LIT)
    var linear = compare_under_fog(
        linear_fog(fog_color, Length(2.0, METER), Length(9.0, METER)), SHADE_LIT
    )
    var thick = compare_under_fog(
        exp2_fog(fog_color, InverseLength(0.25, PER_METER)), SHADE_LIT
    )
    # And the fog really changed the frame, differently for each kind.
    assert_true(
        count_mismatches(clear, linear) > 200, "the linear fog did nothing"
    )
    assert_true(
        count_mismatches(clear, thick) > 200, "the exponential fog did nothing"
    )
    assert_true(count_mismatches(linear, thick) > 50, "the two fogs agreed")


def test_both_backends_leave_the_uv_view_unfogged() raises:
    if skipped_for_lack_of_a_gpu("both backends leave the uv view unfogged"):
        return
    var clear = compare_under_fog(no_fog(), SHADE_UV)
    var veiled = compare_under_fog(
        exp2_fog(Color(255, 255, 255), InverseLength(5.0, PER_METER)), SHADE_UV
    )
    assert_equal(count_mismatches(clear, veiled), 0)


def compare_tone_mapped(
    mode: ToneMapping, exposure: Float32
) raises -> Framebuffer:
    """Render an overexposed box and sphere on both backends through
    `mode`, assert they agree, and return the CPU image."""
    var renderer = Renderer(48, 36)
    renderer.set_background(BACKGROUND)
    var assets = Assets()
    var box = assets.geometries.add(cube(Length(1.0, METER)))
    var ball = assets.geometries.add(sphere(Length(0.7, METER), 12, 8))
    var scene = Scene()
    var left = Object3D()
    left.set_position(-0.9, 0, 0)
    left.set_euler(Angle(25.0, DEGREE), Angle(35.0, DEGREE), Angle(0.0, DEGREE))
    var left_node = scene.add(left^)
    var right = Object3D()
    right.set_position(0.9, 0, 0.4)
    var right_node = scene.add(right^)
    var sun = Object3D()
    sun.set_position(0.4, 0.8, 0.5)
    var sun_node = scene.add(sun^)
    scene.add_light(directional_light(Color(255, 240, 220), sun_node, 2.5))
    var bulb = Object3D()
    bulb.set_position(0.5, 1.0, 1.5)
    var bulb_node = scene.add(bulb^)
    scene.add_light(point_light(Color(255, 200, 160), bulb_node, 3.0))
    scene.add_light(ambient_light(Color(255, 255, 255), 0.3))
    scene.update()
    var meshes = List[Mesh]()
    meshes.append(
        Mesh(
            box, assets.materials.add(Material(Color(255, 140, 40))), left_node
        )
    )
    meshes.append(
        Mesh(
            ball,
            assets.materials.add(Material(Color(90, 190, 255))),
            right_node,
        )
    )
    var camera = PerspectiveCamera(
        Angle(50.0, DEGREE),
        Float32(48) / Float32(36),
        Length(0.1, METER),
        Length(100.0, METER),
    )
    camera.place(Vector3(0, 0.6, 3.0), Vector3(0, 0, 0))
    var corners = prepared(renderer, scene, assets, meshes, camera)
    var lighting = Lighting(scene)
    var target = RenderTarget(48, 36, BACKGROUND)
    rasterize_all(corners, target, SHADE_LIT, assets.textures, lighting)
    var cpu = target.resolve(1, mode, exposure)
    var gpu = render_triangles(
        corners,
        48,
        36,
        BACKGROUND,
        SHADE_LIT,
        TextureStore(),
        lighting,
        FogView.none(),
        mode,
        exposure,
    )
    var drawn = 0
    for y in range(36):
        for x in range(48):
            if cpu.depth_at(x, y) != inf[DType.float32]():
                drawn += 1
    assert_true(drawn > 200, "the scene barely drew anything")
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)
    return cpu^


def test_both_backends_tone_map_identically() raises:
    # An overexposed scene through every curve: each is applied to the
    # finished pixel on both sides from the same function, and each
    # visibly changes the frame.
    if skipped_for_lack_of_a_gpu("both backends tone map identically"):
        return
    var plain = compare_tone_mapped(NO_TONE_MAPPING, 1.0)
    var blown = 0
    for y in range(36):
        for x in range(48):
            if plain.get_pixel(x, y).r == 255:
                blown += 1
    assert_true(
        blown > 20, "nothing was overexposed, so there is nothing to compress"
    )
    for mode in [
        LINEAR_TONE_MAPPING,
        REINHARD_TONE_MAPPING,
        CINEON_TONE_MAPPING,
        ACES_FILMIC_TONE_MAPPING,
        AGX_TONE_MAPPING,
        NEUTRAL_TONE_MAPPING,
    ]:
        var curved = compare_tone_mapped(mode, 0.7)
        assert_true(
            count_mismatches(plain, curved) > 100, "the curve changed nothing"
        )


def test_the_gpu_refuses_an_unknown_curve_or_a_negative_exposure() raises:
    if skipped_for_lack_of_a_gpu("the gpu refuses an unknown curve"):
        return
    var renderer = GpuRenderer(8, 8)
    with assert_raises():
        renderer.draw(
            overlapping_pair(),
            BACKGROUND,
            SHADE_LIT,
            Lighting.uniform(),
            FogView.none(),
            ToneMapping(9),
        )
    with assert_raises():
        renderer.draw(
            overlapping_pair(),
            BACKGROUND,
            SHADE_LIT,
            Lighting.uniform(),
            FogView.none(),
            REINHARD_TONE_MAPPING,
            -1.0,
        )


def test_the_gpu_never_tone_maps_the_uv_view() raises:
    if skipped_for_lack_of_a_gpu("the gpu never tone maps the uv view"):
        return
    var plain = render_triangles(mapped_quad(16), 16, 16, BACKGROUND, SHADE_UV)
    var curved = render_triangles(
        mapped_quad(16),
        16,
        16,
        BACKGROUND,
        SHADE_UV,
        TextureStore(),
        Lighting.uniform(),
        FogView.none(),
        REINHARD_TONE_MAPPING,
        0.5,
    )
    assert_equal(count_mismatches(plain, curved), 0)


def test_the_gpu_never_tone_maps_the_uv_views_background() raises:
    # The host turns the curve off for the whole uv frame, background and
    # lines included; the device once tone mapped every pixel no uv
    # triangle had written, so an empty uv frame came back darker than the
    # clear color.
    if skipped_for_lack_of_a_gpu("the gpu never tone maps the uv background"):
        return
    var gpu = render_triangles(
        List[RasterVertex](),
        8,
        8,
        BACKGROUND,
        SHADE_UV,
        TextureStore(),
        Lighting.uniform(),
        FogView.none(),
        REINHARD_TONE_MAPPING,
        1.0,
    )
    var cpu = RenderTarget(8, 8, BACKGROUND).resolve(1, NO_TONE_MAPPING, 1.0)
    assert_equal(gpu.get_pixel(3, 3).r, BACKGROUND.r)
    assert_equal(count_mismatches(cpu, gpu), 0)


def test_both_backends_resolve_an_untouched_transparent_clear_alike() raises:
    # The host holds its clear color premultiplied and unpremultiplies it
    # on the way out, so a clear with no coverage resolves to transparent
    # black whatever its color. The device wrote the clear color's own
    # bytes where nothing was drawn, which kept the blue.
    if skipped_for_lack_of_a_gpu("both backends resolve a transparent clear"):
        return
    var clear = Color(0, 0, 255, 0)
    var gpu = render_triangles(List[RasterVertex](), 4, 4, clear)
    var cpu = RenderTarget(4, 4, clear).resolve()
    assert_equal(cpu.get_pixel(1, 1).b, UInt8(0))
    assert_equal(gpu.get_pixel(1, 1).b, UInt8(0))
    assert_equal(count_mismatches(cpu, gpu), 0)


def test_both_backends_claim_a_blended_lines_depth() raises:
    # A blended segment claims its depth, as three.js's transparent line
    # with `depthWrite` does. Of two blended segments crossing, the one
    # behind and drawn second is dropped at the crossing on both sides.
    if skipped_for_lack_of_a_gpu("both backends claim a blended line's depth"):
        return
    var lines = a_line(2.0, 8.5, 14.0, 8.5, 0.2, Color(255, 0, 0, 128), BLEND)
    for here in a_line(8.5, 2.0, 8.5, 14.0, 0.6, Color(0, 0, 255, 128), BLEND):
        lines.append(here)
    var target = RenderTarget(16, 16, BACKGROUND)
    rasterize_lines_all(lines, target, 1, FogView.none())
    var cpu = target.resolve(1, NO_TONE_MAPPING, 1.0)
    var gpu = render_triangles(
        List[RasterVertex](),
        16,
        16,
        BACKGROUND,
        SHADE_LIT,
        TextureStore(),
        Lighting.uniform(),
        FogView.none(),
        NO_TONE_MAPPING,
        1.0,
        lines,
    )
    # Only the first color reaches the crossing, and both sides claimed
    # its depth there. The red, blended at half, halves the background's
    # blue; the blue segment behind adds none.
    assert_true(
        cpu.get_pixel(8, 8).b <= BACKGROUND.b,
        "the segment behind reached the crossing",
    )
    assert_almost_equal(cpu.depth_at(8, 8), Float32(0.2), atol=Float64(1e-5))
    assert_almost_equal(gpu.depth_at(8, 8), Float32(0.2), atol=Float64(1e-5))
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)


def test_both_backends_refuse_a_blended_line_beside_data_under_a_curve() raises:
    # A blended segment over a data pixel decides that pixel's curve as a
    # blended triangle does, so it is refused the same way, on both sides.
    if skipped_for_lack_of_a_gpu("both backends refuse a blended line by data"):
        return
    var stroke = a_line(1.0, 8.5, 20.0, 8.5, 0.05, Color(0, 0, 0, 2), BLEND)
    var renderer = GpuRenderer(24, 18)
    with assert_raises():
        renderer.draw(
            data_pair(NORMALS),
            BACKGROUND,
            SHADE_TEXTURE,
            Lighting.uniform(),
            FogView(no_fog()),
            REINHARD_TONE_MAPPING,
            1.0,
            stroke,
        )
    with assert_raises():
        check_output_kinds(data_pair(NORMALS), True, stroke)
    # With no curve the same frame draws on the device.
    renderer.draw(
        data_pair(NORMALS),
        BACKGROUND,
        SHADE_TEXTURE,
        Lighting.uniform(),
        FogView(no_fog()),
        NO_TONE_MAPPING,
        1.0,
        stroke,
    )


def test_both_backends_draw_a_frame_in_its_one_order() raises:
    # An opaque line behind a translucent pane: drawn after every triangle
    # it landed on top, on both sides. The frame's draw order puts it
    # first, and both walk that order.
    if skipped_for_lack_of_a_gpu("both backends draw a frame in order"):
        return
    var renderer = Renderer(48, 36)
    renderer.set_background(BACKGROUND)
    var assets = Assets()
    var sheet = assets.geometries.add(
        plane(Length(2.0, METER), Length(2.0, METER))
    )
    var stroke = BufferGeometry()
    stroke.set_attribute(
        String(POSITION),
        BufferAttribute([-1.5, 0.0, 0.0, 1.5, 0.0, 0.0], 3),
    )
    var line_geometry = assets.geometries.add(stroke^)
    var glass = assets.materials.add(
        Material(
            Color(255, 0, 0),
            opacity=0.5,
            kind=BASIC,
            side=DOUBLE_SIDE,
            transparent=True,
        )
    )
    var blue = assets.materials.add(Material(Color(0, 0, 255), kind=BASIC))
    var scene = Scene()
    var near = Object3D()
    near.set_position(0, 0, 0.5)
    var near_node = scene.add(near^)
    var away = Object3D()
    away.set_position(0, 0, -0.5)
    var away_node = scene.add(away^)
    scene.update()
    scene.add_mesh(Mesh(sheet, glass, near_node))
    scene.add_line(Line(line_geometry, blue, away_node))
    var camera = PerspectiveCamera(
        Angle(50.0, DEGREE),
        Float32(48) / Float32(36),
        Length(0.5, METER),
        Length(12.0, METER),
    )
    camera.place(Vector3(0, 0, 4.0), Vector3(0, 0, 0))
    var cpu = renderer.render(scene, assets, camera)
    var frame = renderer.prepare_frame(scene, assets, camera)
    assert_true(frame.draws[0].kind == DRAW_SEGMENTS)
    var device = GpuRenderer(48, 36)
    device.set_textures(assets.textures)
    device.draw(
        frame.whole_corners(),
        BACKGROUND,
        SHADE_TEXTURE,
        Lighting(scene),
        FogView(scene.fog),
        NO_TONE_MAPPING,
        1.0,
        frame.segments,
        frame.draws,
    )
    var gpu = device.read_back()
    var center = cpu.get_pixel(24, 18)
    assert_true(center.r > 100 and center.b > 100, "the pane did not blend")
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)
    # Without an order the device draws every triangle and then every
    # segment, which is what the two-pass host functions draw.
    var target = RenderTarget(48, 36, BACKGROUND)
    rasterize_all(frame.whole_corners(), target, SHADE_TEXTURE, assets.textures)
    rasterize_lines_all(frame.segments, target)
    var two_passes = target.resolve()
    device.draw(
        frame.whole_corners(),
        BACKGROUND,
        SHADE_TEXTURE,
        Lighting(scene),
        FogView(scene.fog),
        NO_TONE_MAPPING,
        1.0,
        frame.segments,
    )
    assert_equal(
        count_mismatches(two_passes, device.read_back(), tolerance=1), 0
    )
    # The pane claims its depth, as three.js's `depthWrite` does, so the
    # line behind it, drawn after every triangle, is hidden there.
    assert_true(
        two_passes.get_pixel(24, 18).b < 100,
        "the line showed through a pane that claims its depth",
    )
    # And a draw the frame cannot hold is refused before the launch.
    with assert_raises():
        device.draw(
            frame.whole_corners(),
            BACKGROUND,
            SHADE_TEXTURE,
            Lighting(scene),
            FogView(scene.fog),
            NO_TONE_MAPPING,
            1.0,
            frame.segments,
            [Draw(DRAW_SEGMENTS, 0, 99)],
        )


def test_both_backends_draw_each_group_in_its_own_material() raises:
    # A lit box that wears six materials, one of them blended, turned so
    # three faces show. `prepare_frame` reads the groups once, sorts the
    # blended face after the opaque ones, and both backends walk that one
    # order to the same pixels.
    if skipped_for_lack_of_a_gpu("both backends draw a multi-material mesh"):
        return
    var renderer = Renderer(40, 40)
    renderer.set_background(BACKGROUND)
    var assets = Assets()
    var box = assets.geometries.add(cube(Length(1.2, METER)))
    var dressed = List[MaterialId]()
    for face in range(6):
        dressed.append(
            assets.materials.add(
                Material(
                    Color(UInt8(40 + 40 * face), 120, UInt8(250 - 40 * face))
                )
            )
        )
    dressed[4] = assets.materials.add(
        Material(
            Color(255, 255, 0),
            kind=BASIC,
            side=DOUBLE_SIDE,
            opacity=0.5,
            transparent=True,
        )
    )
    var scene = Scene()
    var turned = Object3D()
    turned.set_euler(
        Angle(25.0, DEGREE), Angle(35.0, DEGREE), Angle(0.0, DEGREE)
    )
    var node = scene.add(turned^)
    light_the(scene)
    scene.update()
    scene.add_mesh(Mesh(box, dressed, node))
    var camera = PerspectiveCamera(
        Angle(50.0, DEGREE), 1.0, Length(0.5, METER), Length(12.0, METER)
    )
    camera.place(Vector3(0, 0.4, 3.0), Vector3(0, 0, 0))
    var cpu = renderer.render(scene, assets, camera)
    var frame = renderer.prepare_frame(scene, assets, camera)
    # A run per group that shows, not one for the whole mesh.
    assert_true(len(frame.draws) > 1)
    var device = GpuRenderer(40, 40)
    device.set_textures(assets.textures)
    device.draw(
        frame.whole_corners(),
        BACKGROUND,
        SHADE_TEXTURE,
        Lighting(scene),
        FogView(scene.fog),
        NO_TONE_MAPPING,
        1.0,
        frame.segments,
        frame.draws,
    )
    var gpu = device.read_back()
    assert_true(
        count_background(cpu, BACKGROUND) < 40 * 40, "the box drew nothing"
    )
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)


def test_both_backends_honor_a_draw_range() raises:
    # three.js's `drawRange` on a box that wears six materials, a line
    # loop and a cloud of points. `prepare_frame` cuts each group by the
    # range, and the loop closes on the first point the range lets
    # through. Both backends draw the one cut list to the same pixels.
    if skipped_for_lack_of_a_gpu("both backends honor a draw range"):
        return
    var renderer = Renderer(40, 40)
    renderer.set_background(BACKGROUND)
    var assets = Assets()
    var shape = cube(Length(1.2, METER))
    # The second face from its second triangle on, then the third and the
    # fourth: three groups cut, and three left out whole.
    shape.set_draw_range(9, 15)
    var box = assets.geometries.add(shape^)
    var dressed = List[MaterialId]()
    for face in range(6):
        dressed.append(
            assets.materials.add(
                Material(
                    Color(UInt8(40 + 40 * face), 120, UInt8(250 - 40 * face)),
                    side=DOUBLE_SIDE,
                )
            )
        )
    var outline = BufferGeometry()
    outline.set_attribute(
        String(POSITION),
        BufferAttribute(
            [
                Float32(-0.9),
                -0.7,
                0.9,
                0.9,
                -0.7,
                0.9,
                0.8,
                0.75,
                0.9,
                -0.85,
                0.6,
                0.9,
                -0.95,
                0.0,
                0.9,
            ],
            3,
        ),
    )
    outline.set_draw_range(1, 3)
    var ring = assets.geometries.add(outline^)
    var ink = assets.materials.add(Material(Color(255, 210, 0), kind=BASIC))
    var cloud = BufferGeometry()
    var numbers = List[Float32]()
    for index in range(20):
        numbers.append(Float32(index) / 10 - 1)
        numbers.append(-0.8)
        numbers.append(0.8)
    cloud.set_attribute(String(POSITION), BufferAttribute(numbers^, 3))
    cloud.set_draw_range(5, 8)
    var dots = assets.geometries.add(cloud^)
    var green = assets.materials.add(
        points_material(Color(120, 255, 160), size=PointSize(2.0))
    )
    var scene = Scene()
    var turned = Object3D()
    turned.set_euler(
        Angle(25.0, DEGREE), Angle(35.0, DEGREE), Angle(0.0, DEGREE)
    )
    var node = scene.add(turned^)
    var root = scene.add(Object3D())
    light_the(scene)
    scene.update()
    scene.add_mesh(Mesh(box, dressed, node))
    scene.add_line(Line(ring, ink, root, mode=LOOP))
    scene.add_points(Points(dots, green, root))
    var camera = PerspectiveCamera(
        Angle(50.0, DEGREE), 1.0, Length(0.5, METER), Length(12.0, METER)
    )
    camera.place(Vector3(0, 0.4, 3.0), Vector3(0, 0, 0))
    var cpu = renderer.render(scene, assets, camera)
    var frame = renderer.prepare_frame(scene, assets, camera)
    # Three points of the loop make three segments, and the cloud draws
    # only the eight points in its range.
    assert_equal(len(frame.segments), 6)
    assert_true(len(frame.points) <= 8, "a point outside the range drew")
    var device = GpuRenderer(40, 40)
    device.set_textures(assets.textures)
    device.draw(
        frame.whole_corners(),
        BACKGROUND,
        SHADE_TEXTURE,
        Lighting(scene, eye=camera_position(scene, camera)),
        FogView(scene.fog),
        NO_TONE_MAPPING,
        1.0,
        frame.segments,
        frame.draws,
        None,
        frame.points,
    )
    var gpu = device.read_back()
    assert_true(
        count_background(cpu, BACKGROUND) < 40 * 40, "the box drew nothing"
    )
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)


def test_both_backends_agree_on_the_whole_pipeline_at_once() raises:
    # Every light kind, a mipmapped floor, a lit box, an unlit sphere and a
    # translucent pane, through a linear fog and the ACES curve: the whole
    # pipeline under the chosen conventions, in color and alpha to one
    # level and in depth to rounding.
    if skipped_for_lack_of_a_gpu("both backends agree on the whole pipeline"):
        return
    var renderer = Renderer(48, 36)
    renderer.set_background(BACKGROUND)

    var assets = Assets()
    var box = assets.geometries.add(cube(Length(1.0, METER)))
    var ball = assets.geometries.add(sphere(Length(0.6, METER), 12, 8))
    var floor = assets.geometries.add(
        plane(Length(20.0, METER), Length(20.0, METER), 4, 4)
    )
    var pane = assets.geometries.add(
        plane(Length(1.6, METER), Length(1.2, METER), 1, 1)
    )
    var board = assets.textures.add(
        checkerboard(
            64,
            8,
            Color(240, 240, 240),
            Color(40, 60, 120),
            REPEAT,
            BILINEAR,
            mipmapped=True,
        )
    )
    var tiled = assets.materials.add(
        Material(Color(255, 255, 255), board, DOUBLE_SIDE)
    )
    var orange = assets.materials.add(Material(Color(255, 140, 40)))
    var plain = assets.materials.add(Material(Color(90, 190, 255), kind=BASIC))
    var glass = assets.materials.add(
        Material(
            Color(120, 255, 160),
            NO_TEXTURE,
            DOUBLE_SIDE,
            0.45,
            transparent=True,
        )
    )

    var scene = Scene()
    var ground = Object3D()
    ground.set_position(0, -0.6, 0)
    ground.set_euler(
        Angle(-90.0, DEGREE), Angle(0.0, DEGREE), Angle(0.0, DEGREE)
    )
    var ground_node = scene.add(ground^)
    var left = Object3D()
    left.set_position(-0.9, 0, 0)
    left.set_euler(Angle(25.0, DEGREE), Angle(35.0, DEGREE), Angle(0.0, DEGREE))
    var left_node = scene.add(left^)
    var right = Object3D()
    right.set_position(0.9, 0, -0.4)
    var right_node = scene.add(right^)
    var sheet = Object3D()
    sheet.set_position(0.1, 0.2, 1.2)
    sheet.set_euler(Angle(0.0, DEGREE), Angle(15.0, DEGREE), Angle(0.0, DEGREE))
    var sheet_node = scene.add(sheet^)
    var sun = Object3D()
    sun.set_position(0.4, 0.8, 0.5)
    var sun_node = scene.add(sun^)
    scene.add_light(directional_light(Color(255, 255, 255), sun_node, 0.5))
    var bulb = Object3D()
    bulb.set_position(0.5, 1.0, 1.5)
    var bulb_node = scene.add(bulb^)
    scene.add_light(point_light(Color(255, 220, 180), bulb_node, 0.8))
    var sky = Object3D()
    sky.set_position(0.0, 3.0, 0.2)
    var sky_node = scene.add(sky^)
    scene.add_light(
        hemisphere_light(
            Color(120, 160, 255), Color(120, 80, 40), sky_node, 0.4
        )
    )
    var beam = Object3D()
    beam.set_position(-0.5, 2.5, 1.5)
    var beam_node = scene.add(beam^)
    scene.add_light(
        spot_light(
            Color(255, 240, 200), beam_node, 2.0, 0.0, Angle(35.0, DEGREE), 0.4
        )
    )
    scene.add_light(ambient_light(Color(255, 255, 255), 0.1))
    scene.fog = linear_fog(
        Color(160, 170, 190), Length(2.0, METER), Length(9.0, METER)
    )
    scene.update()

    var camera = PerspectiveCamera(
        Angle(50.0, DEGREE),
        Float32(48) / Float32(36),
        Length(0.1, METER),
        Length(100.0, METER),
    )
    camera.place(Vector3(0, 0.8, 3.4), Vector3(0, 0, 0))

    var meshes = List[Mesh]()
    meshes.append(Mesh(floor, tiled, ground_node))
    meshes.append(Mesh(box, orange, left_node))
    meshes.append(Mesh(ball, plain, right_node))
    meshes.append(Mesh(pane, glass, sheet_node))
    var corners = prepared(renderer, scene, assets, meshes, camera)
    var lighting = Lighting(scene)
    assert_equal(lighting.hemisphere_count(), 1)
    assert_equal(lighting.spot_count(), 1)
    var view = FogView(scene.fog)
    var target = RenderTarget(48, 36, BACKGROUND)
    rasterize_all(
        corners, target, SHADE_TEXTURE, assets.textures, lighting, 1, view
    )
    var cpu = target.resolve(1, ACES_FILMIC_TONE_MAPPING, 0.9)
    var gpu = render_triangles(
        corners,
        48,
        36,
        BACKGROUND,
        SHADE_TEXTURE,
        assets.textures,
        lighting,
        view,
        ACES_FILMIC_TONE_MAPPING,
        0.9,
    )
    var drawn = 0
    for y in range(36):
        for x in range(48):
            if cpu.depth_at(x, y) != inf[DType.float32]():
                drawn += 1
    assert_true(drawn > 300, "the scene barely drew anything")
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)
    for y in range(36):
        for x in range(48):
            var theirs = cpu.depth_at(x, y)
            var ours = gpu.depth_at(x, y)
            if theirs == inf[DType.float32]():
                assert_equal(ours, theirs)
            else:
                assert_almost_equal(ours, theirs, atol=Float64(1e-5))


def test_the_gpu_leaves_an_unlit_triangle_its_own_color() raises:
    # A BASIC material's triangles carry `kind=BASIC`, and the kernel must
    # skip the lights for them exactly as the host does.
    if skipped_for_lack_of_a_gpu("the gpu leaves an unlit triangle alone"):
        return
    var corners = List[RasterVertex]()
    for index in range(len(overlapping_pair())):
        var base = overlapping_pair()[index]
        corners.append(
            RasterVertex(
                base.x,
                base.y,
                base.z,
                base.inv_w,
                base.color,
                base.u,
                base.v,
                base.texture,
                base.blend,
                base.normal,
                base.world,
                BASIC,
            )
        )
    # Lighting that would halve everything if it were applied.
    var half = Lighting(ambient=FloatColor(0.5, 0.5, 0.5, 1.0))
    var target = RenderTarget(24, 18, BACKGROUND)
    for index in range(len(corners) // 3):  # pragma: no branch
        rasterize_shaded(
            corners[index * 3],
            corners[index * 3 + 1],
            corners[index * 3 + 2],
            target,
            SHADE_LIT,
            TextureStore(),
            half,
        )
    var cpu = target.resolve()
    var gpu = render_triangles(
        corners, 24, 18, BACKGROUND, SHADE_LIT, TextureStore(), half
    )
    assert_equal(count_mismatches(cpu, gpu), 0)
    # And the lit version really is different, or this proves nothing.
    var lit = render_triangles(
        overlapping_pair(), 24, 18, BACKGROUND, SHADE_LIT, TextureStore(), half
    )
    assert_true(count_mismatches(gpu, lit) > 0, "the lights changed nothing")


def glowing_pair() -> List[RasterVertex]:
    """Return `overlapping_pair` with every corner giving off a little light."""
    var corners = List[RasterVertex]()
    for base in overlapping_pair():
        corners.append(glowing(base, FloatColor(0.2, 0.1, 0.05)))
    return corners^


def test_both_backends_add_the_emissive_the_same_way() raises:
    # The glow is added after the lights on both sides, in the same order
    # of operations, so the two agree to the usual one ULP.
    if skipped_for_lack_of_a_gpu("both backends add the emissive"):
        return
    var half = Lighting(ambient=FloatColor(0.5, 0.5, 0.5, 1.0))
    var corners = glowing_pair()
    var target = RenderTarget(24, 18, BACKGROUND)
    for index in range(len(corners) // 3):  # pragma: no branch
        rasterize_shaded(
            corners[index * 3],
            corners[index * 3 + 1],
            corners[index * 3 + 2],
            target,
            SHADE_LIT,
            TextureStore(),
            half,
        )
    var cpu = target.resolve()
    var gpu = render_triangles(
        corners, 24, 18, BACKGROUND, SHADE_LIT, TextureStore(), half
    )
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)
    # And the glow really shows, or this proves nothing.
    var plain = render_triangles(
        overlapping_pair(), 24, 18, BACKGROUND, SHADE_LIT, TextureStore(), half
    )
    assert_true(count_mismatches(gpu, plain) > 0, "the glow changed nothing")


def dark() -> Lighting:
    """Return lighting under which only an emissive term shows."""
    return Lighting(ambient=FloatColor(0.0, 0.0, 0.0, 1.0))


def test_both_backends_sample_an_emissive_map_identically() raises:
    # With no light at all the glow is the whole image, so this is the
    # texture parity test again, through the emissive path.
    if skipped_for_lack_of_a_gpu("both backends sample an emissive map"):
        return
    var textures = TextureStore()
    var board = textures.add(
        checkerboard(
            16, 4, Color(240, 60, 20), Color(20, 40, 200), alpha=IGNORED
        )
    )
    var corners = List[RasterVertex]()
    for base in mapped_quad(24):
        corners.append(glowing(base, FloatColor(1, 1, 1), board))
    var cpu = cpu_textured_lit(corners, 24, textures, dark())
    var gpu = render_triangles(
        corners, 24, 24, BACKGROUND, SHADE_TEXTURE, textures, dark()
    )
    var light = 0
    var deep = 0
    for y in range(24):
        for x in range(24):
            if cpu.get_pixel(x, y).r > 200:
                light += 1
            if cpu.get_pixel(x, y).b > 150:
                deep += 1
    assert_true(light > 0 and deep > 0, "the emissive board did not appear")
    assert_equal(count_mismatches(cpu, gpu), 0)


def test_both_backends_agree_on_a_mipmapped_emissive_map() raises:
    # The receding surface again, with the board as the emissive map: the
    # level choice runs through the shared sampler on both sides.
    if skipped_for_lack_of_a_gpu("both backends agree on a mipmapped glow"):
        return
    var textures = TextureStore()
    var board = textures.add(
        checkerboard(
            32,
            8,
            Color(255, 255, 255),
            Color(0, 0, 0),
            REPEAT,
            BILINEAR,
            mipmapped=True,
            alpha=IGNORED,
        )
    )
    var flat = List[RasterVertex]()
    flat.append(lit_corner(2, 22, 1.0, 0, 0))
    flat.append(lit_corner(16, 4, 0.1, 0.3, 3))
    flat.append(lit_corner(22, 22, 1.0, 3, 0))
    flat.append(lit_corner(2, 22, 1.0, 0, 0))
    flat.append(lit_corner(8, 4, 0.1, 0.0, 3))
    flat.append(lit_corner(16, 4, 0.1, 0.3, 3))
    var corners = List[RasterVertex]()
    for base in flat:
        corners.append(glowing(base, FloatColor(1, 1, 1), board))
    var cpu = cpu_textured_lit(corners, 24, textures, dark())
    var gpu = render_triangles(
        corners, 24, 24, BACKGROUND, SHADE_TEXTURE, textures, dark()
    )
    var drawn = 0
    for y in range(24):
        for x in range(24):
            var shown = cpu.get_pixel(x, y)
            if shown.r != BACKGROUND.r or shown.b != BACKGROUND.b:
                drawn += 1
    assert_true(drawn > 100, "the surface did not appear")
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)


def test_both_backends_refuse_an_emissive_map_that_is_not_there() raises:
    if skipped_for_lack_of_a_gpu("both backends refuse a missing glow map"):
        return
    var corners = List[RasterVertex]()
    for base in mapped_quad(24):
        corners.append(glowing(base, FloatColor(1, 1, 1), TextureId(3)))
    var renderer = GpuRenderer(24, 24)
    with assert_raises():
        renderer.draw(corners, BACKGROUND, SHADE_TEXTURE)
    with assert_raises():
        _ = cpu_textured(corners, 24, TextureStore())
    # And corners that disagree about it are refused before any sampling.
    var textures = TextureStore()
    var board = textures.add(
        checkerboard(
            8, 2, Color(240, 60, 20), Color(20, 40, 200), alpha=IGNORED
        )
    )
    var mixed = List[RasterVertex]()
    for base in mapped_quad(24):
        mixed.append(glowing(base, FloatColor(1, 1, 1), board))
    mixed[1] = glowing(mixed[1], FloatColor(1, 1, 1), NO_TEXTURE)
    renderer.set_textures(textures)
    with assert_raises():
        renderer.draw(mixed, BACKGROUND, SHADE_TEXTURE)
    with assert_raises():
        _ = cpu_textured(mixed, 24, textures)


def test_both_backends_ignore_an_emissive_maps_alpha_alike() raises:
    # Opaque red beside transparent green as the emissive map, bilinear and
    # ignoring alpha: both backends filter the color straight, so the middle
    # of the quad is yellow rather than the red that coverage filtering
    # gives.
    if skipped_for_lack_of_a_gpu("both backends ignore a glow map's alpha"):
        return
    var textures = TextureStore()
    var pixels = List[UInt8]()
    for value in [UInt8(255), UInt8(0), UInt8(0), UInt8(255)]:
        pixels.append(value)
    for value in [UInt8(0), UInt8(255), UInt8(0), UInt8(0)]:
        pixels.append(value)
    var strip = textures.add(
        Texture(2, 1, pixels^, CLAMP, BILINEAR, LINEAR, False, IGNORED)
    )
    var corners = List[RasterVertex]()
    for base in mapped_quad(24):
        corners.append(glowing(base, FloatColor(1, 1, 1), strip))
    var cpu = cpu_textured_lit(corners, 24, textures, dark())
    var gpu = render_triangles(
        corners, 24, 24, BACKGROUND, SHADE_TEXTURE, textures, dark()
    )
    var middle = cpu.get_pixel(12, 12)
    assert_true(middle.r > 100 and middle.g > 100, "the hidden green was lost")
    assert_equal(middle.b, UInt8(0))
    assert_equal(middle.a, UInt8(255))
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)


def test_base_and_emissive_maps_of_different_sizes_agree() raises:
    # Each map picks its mip level from its own size, on a receding surface
    # under real lights, and the two backends still agree.
    if skipped_for_lack_of_a_gpu("maps of different sizes on one surface"):
        return
    var textures = TextureStore()
    var base = textures.add(
        checkerboard(
            16,
            4,
            Color(240, 60, 20),
            Color(20, 40, 200),
            REPEAT,
            BILINEAR,
            mipmapped=True,
        )
    )
    var glow = textures.add(
        checkerboard(
            32,
            8,
            Color(255, 255, 255),
            Color(0, 0, 0),
            REPEAT,
            BILINEAR,
            mipmapped=True,
            alpha=IGNORED,
        )
    )
    var flat = List[RasterVertex]()
    flat.append(lit_corner(2, 22, 1.0, 0, 0, base))
    flat.append(lit_corner(16, 4, 0.1, 0.3, 3, base))
    flat.append(lit_corner(22, 22, 1.0, 3, 0, base))
    flat.append(lit_corner(2, 22, 1.0, 0, 0, base))
    flat.append(lit_corner(8, 4, 0.1, 0.0, 3, base))
    flat.append(lit_corner(16, 4, 0.1, 0.3, 3, base))
    var corners = List[RasterVertex]()
    for corner in flat:
        corners.append(glowing(corner, FloatColor(0.4, 0.4, 0.4), glow))
    var lighting = gpu_lit_along_z()
    var cpu = cpu_textured_lit(corners, 24, textures, lighting)
    var gpu = render_triangles(
        corners, 24, 24, BACKGROUND, SHADE_TEXTURE, textures, lighting
    )
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)
    # Color, alpha and depth: the maps change what a fragment is colored,
    # never where it lands.
    for y in range(24):
        for x in range(24):
            var near = cpu.depth_at(x, y)
            if near < Float32(1e30):
                assert_almost_equal(
                    near, gpu.depth_at(x, y), atol=Float64(1e-5)
                )


def test_both_backends_refuse_an_emissive_map_that_reads_alpha_as_coverage() raises:
    if skipped_for_lack_of_a_gpu("both backends refuse a coverage glow map"):
        return
    var textures = TextureStore()
    var board = textures.add(
        checkerboard(8, 2, Color(240, 60, 20), Color(20, 40, 200))
    )
    var corners = List[RasterVertex]()
    for base in mapped_quad(24):
        corners.append(glowing(base, FloatColor(1, 1, 1), board))
    var renderer = GpuRenderer(24, 24)
    renderer.set_textures(textures)
    with assert_raises():
        renderer.draw(corners, BACKGROUND, SHADE_TEXTURE)
    with assert_raises():
        _ = cpu_textured(corners, 24, textures)
    # SHADE_LIT never opens the map, so neither refuses it there.
    renderer.draw(corners, BACKGROUND, SHADE_LIT)
    _ = cpu_render_triangles(corners, 24, 24)


def count_background(image: Framebuffer, background: Color) raises -> Int:
    """Return how many pixels still hold the clear color.

    Args:
        image: The rendered image.
        background: The color it was cleared to.

    Returns:
        The number of untouched pixels.

    Raises:
        Error: If a coordinate is out of bounds.
    """
    var untouched = 0
    for y in range(image.height):
        for x in range(image.width):
            var pixel = image.get_pixel(x, y)
            if (
                pixel.r == background.r
                and pixel.g == background.g
                and pixel.b == background.b
            ):
                untouched += 1
    return untouched


# --- the readback contract --------------------------------------------------


def test_the_gpu_reads_back_depth_and_not_just_color() raises:
    # `read_back` returns a Framebuffer, and a Framebuffer promises depth. It
    # used to hand back one whose depth was infinity everywhere, so drawing a
    # further depth-tested triangle into it would paint straight over a nearer
    # surface the GPU had already drawn.
    if skipped_for_lack_of_a_gpu("gpu reads back depth"):
        return
    var corners = overlapping_pair()
    var gpu = render_triangles(corners, 36, 30, BACKGROUND)
    var cpu = cpu_render_triangles(corners, 36, 30)

    var covered = 0
    for y in range(30):
        for x in range(36):
            var theirs = cpu.depth_at(x, y)
            var ours = gpu.depth_at(x, y)
            if theirs == inf[DType.float32]():
                # Nothing drawn here: the GPU must agree there is nothing.
                assert_equal(ours, inf[DType.float32]())
            else:
                covered += 1
                # Interpolated in floating point, so the same one-ULP caveat
                # applies as to color; see `count_mismatches`.
                assert_almost_equal(ours, theirs, atol=Float64(1e-5))
    assert_true(covered > 0, "nothing was drawn, so nothing was compared")


def test_depth_is_infinite_where_nothing_was_drawn() raises:
    if skipped_for_lack_of_a_gpu("depth is infinite where nothing was drawn"):
        return
    var image = render_triangles(List[RasterVertex](), 16, 12, BACKGROUND)
    for y in range(12):
        for x in range(16):
            assert_equal(image.depth_at(x, y), inf[DType.float32]())


def test_reading_back_before_drawing_is_rejected() raises:
    # The device target is allocated but not cleared, so this would otherwise
    # hand back whatever the allocation happened to contain.
    if skipped_for_lack_of_a_gpu("reading back before drawing is rejected"):
        return
    var renderer = GpuRenderer(8, 8)
    with assert_raises():
        _ = renderer.read_back()
    renderer.draw(List[RasterVertex](), BACKGROUND)
    # Drawing nothing still counts as drawing; the target is now defined.
    var image = renderer.read_back()
    assert_equal(image.get_pixel(0, 0).r, BACKGROUND.r)


# --- texture coordinates ----------------------------------------------------


def test_both_backends_agree_on_texture_coordinates() raises:
    # uv is unpacked from the flat buffer at ten-float strides on the device
    # and packed at the same strides on the host. Nothing but this would
    # notice the two drifting apart.
    if skipped_for_lack_of_a_gpu("both backends agree on texture coordinates"):
        return
    var corners = List[RasterVertex]()
    corners.append(
        RasterVertex(-4, -4, 0.5, 1.0, FloatColor(0, 0, 0), 0.0, 0.0)
    )
    corners.append(
        RasterVertex(40, -4, 0.5, 0.25, FloatColor(0, 0, 0), 1.0, 0.0)
    )
    corners.append(
        RasterVertex(-4, 40, 0.5, 0.6, FloatColor(0, 0, 0), 0.0, 1.0)
    )
    var gpu = render_triangles(corners, 32, 24, BACKGROUND, SHADE_UV)

    var drawn = RenderTarget(32, 24, BACKGROUND)
    rasterize_shaded(corners[0], corners[1], corners[2], drawn, SHADE_UV)
    var cpu = drawn.resolve()

    # A real gradient in both channels, not a flat fill.
    assert_true(cpu.get_pixel(0, 0).r != cpu.get_pixel(31, 0).r)
    assert_true(cpu.get_pixel(0, 0).g != cpu.get_pixel(0, 23).g)
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)


def test_the_gpu_ignores_texture_coordinates_when_shading_lit() raises:
    if skipped_for_lack_of_a_gpu("gpu ignores uv when shading lit"):
        return
    var corners = List[RasterVertex]()
    corners.append(
        RasterVertex(-4, -4, 0.5, 1.0, FloatColor(srgb=FOREGROUND), 1.0, 1.0)
    )
    corners.append(
        RasterVertex(40, -4, 0.5, 1.0, FloatColor(srgb=FOREGROUND), 1.0, 1.0)
    )
    corners.append(
        RasterVertex(-4, 40, 0.5, 1.0, FloatColor(srgb=FOREGROUND), 1.0, 1.0)
    )
    var image = render_triangles(corners, 16, 12, BACKGROUND)
    assert_equal(image.get_pixel(2, 2).r, FOREGROUND.r)
    assert_equal(image.get_pixel(2, 2).g, FOREGROUND.g)
    assert_equal(image.get_pixel(2, 2).b, FOREGROUND.b)


def test_both_backends_agree_on_a_prepared_orthographic_uv_scene() raises:
    # The widest path this project has: an orthographic camera, a scene graph,
    # clipping, texture coordinates, the ten-float GPU layout, interpolation
    # and depth readback, all at once. The other GPU uv test starts from
    # hand-built RasterVertex values and so covers only the last stage.
    if skipped_for_lack_of_a_gpu("both backends agree on an ortho uv scene"):
        return
    var renderer = Renderer(48, 36)
    renderer.set_background(BACKGROUND)
    renderer.set_shading(SHADE_UV)

    var assets = Assets()
    var box = assets.geometries.add(cube(Length(1.4, METER)))
    var ball = assets.geometries.add(sphere(Length(0.8, METER), 10, 6))

    var scene = Scene()
    var left = Object3D()
    left.set_position(-0.9, 0, 0)
    left.set_euler(Angle(20.0, DEGREE), Angle(30.0, DEGREE), Angle(0.0, DEGREE))
    var left_node = scene.add(left^)
    var right = Object3D()
    right.set_position(0.9, 0.2, -0.5)
    var right_node = scene.add(right^)
    light_the(scene)
    scene.update()

    var camera = centered(
        Length(4.0, METER),
        Float32(48) / Float32(36),
        Length(0.0, METER),
        Length(50.0, METER),
    )
    camera.place(Vector3(0, 0.5, 4), Vector3(0, 0, 0))

    var meshes = List[Mesh]()
    meshes.append(
        Mesh(
            box, assets.materials.add(Material(Color(255, 255, 255))), left_node
        )
    )
    meshes.append(
        Mesh(
            ball,
            assets.materials.add(Material(Color(255, 255, 255))),
            right_node,
        )
    )

    var corners = prepared(renderer, scene, assets, meshes, camera)
    assert_true(len(corners) > 0, "the scene prepared no triangles")

    var cpu = rendered(renderer, scene, assets, meshes, camera)
    var gpu = render_triangles(corners, 48, 36, BACKGROUND, SHADE_UV)

    # An orthographic camera leaves every inv_w at one, so the interpolation
    # is exactly affine and the two must agree to the last bit.
    assert_equal(count_mismatches(cpu, gpu), 0)

    # And it is a real image with real texture coordinates in it.
    var reds = 0
    var greens = 0
    for y in range(36):
        for x in range(48):
            var pixel = cpu.get_pixel(x, y)
            if pixel.r > 0 and pixel.b == 0:
                reds += 1
            if pixel.g > 0 and pixel.b == 0:
                greens += 1
    assert_true(reds > 0, "no u reached the image")
    assert_true(greens > 0, "no v reached the image")


# --- textures ---------------------------------------------------------------


def lit_corner(
    x: Float32,
    y: Float32,
    inv_w: Float32,
    u: Float32,
    v: Float32,
    texture: TextureId = NO_TEXTURE,
) -> RasterVertex:
    """Return a white raster vertex carrying texture coordinates."""
    return RasterVertex(x, y, 0.5, inv_w, FloatColor(1, 1, 1), u, v, texture)


def mapped_quad(
    size: Float32, texture: TextureId = NO_TEXTURE
) -> List[RasterVertex]:
    """Return two triangles covering a square image, mapped once across it."""
    var corners = List[RasterVertex]()
    corners.append(lit_corner(0, 0, 1, 0, 1, texture))
    corners.append(lit_corner(size, 0, 1, 1, 1, texture))
    corners.append(lit_corner(size, size, 1, 1, 0, texture))
    corners.append(lit_corner(0, 0, 1, 0, 1, texture))
    corners.append(lit_corner(size, size, 1, 1, 0, texture))
    corners.append(lit_corner(0, size, 1, 0, 0, texture))
    return corners^


def cpu_textured(
    corners: List[RasterVertex],
    size: Int,
    textures: TextureStore,
    clear: Color = BACKGROUND,
) raises -> Framebuffer:
    """Return the CPU rasterizer's textured output.

    Args:
        corners: Raster vertices, three per triangle.
        size: Image width and height.
        textures: The images to sample.
        clear: The color to start from, alpha included.

    Returns:
        The rendered framebuffer.

    Raises:
        Error: If the dimensions are invalid.
    """
    var target = RenderTarget(size, size, clear)
    for triangle in range(len(corners) // 3):
        rasterize_shaded(
            corners[triangle * 3],
            corners[triangle * 3 + 1],
            corners[triangle * 3 + 2],
            target,
            SHADE_TEXTURE,
            textures,
        )
    return target.resolve()


def test_both_backends_sample_a_texture_identically() raises:
    # Nearest-neighbor sampling is integer arithmetic once the coordinate is
    # floored, so unlike interpolated shading this has to agree exactly.
    if skipped_for_lack_of_a_gpu("both backends sample a texture"):
        return
    var textures = TextureStore()
    var board = textures.add(
        checkerboard(16, 4, Color(240, 60, 20), Color(20, 40, 200))
    )
    var corners = mapped_quad(24, board)
    var gpu = render_triangles(
        corners, 24, 24, BACKGROUND, SHADE_TEXTURE, textures
    )
    var cpu = cpu_textured(corners, 24, textures)

    # A real pattern: both colors present, so the mapping did something.
    var light = 0
    var dark = 0
    for y in range(24):
        for x in range(24):
            if cpu.get_pixel(x, y).r > 200:
                light += 1
            if cpu.get_pixel(x, y).b > 150:
                dark += 1
    assert_true(light > 0 and dark > 0, "the checkerboard did not appear")
    assert_equal(count_mismatches(cpu, gpu), 0)


def test_both_backends_choose_and_blend_mip_levels_identically() raises:
    # A 64-texel board tiled four times across 24 pixels: about ten texels to
    # a pixel, which is three or four levels down. The chain is the only
    # reason this is not a field of noise, and the level is chosen from an
    # analytic derivative that both backends have to compute the same way --
    # one level out on either would be plainly visible here.
    if skipped_for_lack_of_a_gpu("both backends agree on mip levels"):
        return
    var textures = TextureStore()
    var board = textures.add(
        checkerboard(
            64,
            8,
            Color(240, 60, 20),
            Color(20, 40, 200),
            REPEAT,
            BILINEAR,
            mipmapped=True,
        )
    )
    var corners = List[RasterVertex]()
    corners.append(lit_corner(0, 0, 1, 0, 4, board))
    corners.append(lit_corner(24, 0, 1, 4, 4, board))
    corners.append(lit_corner(24, 24, 1, 4, 0, board))
    corners.append(lit_corner(0, 0, 1, 0, 4, board))
    corners.append(lit_corner(24, 24, 1, 4, 0, board))
    corners.append(lit_corner(0, 24, 1, 0, 0, board))

    var cpu = cpu_textured(corners, 24, textures)
    var gpu = render_triangles(
        corners, 24, 24, BACKGROUND, SHADE_TEXTURE, textures
    )

    # The surface really is minified: level zero would be sampling one texel
    # in ten and the two colors would still be at full strength.
    var extreme = 0
    for y in range(24):
        for x in range(24):
            var shown = cpu.get_pixel(x, y)
            if shown.r > 220 or shown.b > 180:
                extreme += 1
    assert_equal(extreme, 0)
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)


def test_both_backends_agree_when_a_mipmapped_surface_recedes() raises:
    # Perspective: `inv_w` differs across the quad, so the footprint grows
    # towards the far edge and the level changes from pixel to pixel. That
    # exercises the part neither a flat quad nor a uniform level can -- the
    # neighboring coordinates are perspective-corrected before the
    # derivative is taken.
    if skipped_for_lack_of_a_gpu("both backends agree on a receding surface"):
        return
    var textures = TextureStore()
    var board = textures.add(
        checkerboard(
            32,
            8,
            Color(255, 255, 255),
            Color(0, 0, 0),
            REPEAT,
            BILINEAR,
            mipmapped=True,
        )
    )
    var corners = List[RasterVertex]()
    # Far edge at a tenth the near edge's inv_w: ten times the compression.
    corners.append(lit_corner(2, 22, 1.0, 0, 0, board))
    corners.append(lit_corner(16, 4, 0.1, 0.3, 3, board))
    corners.append(lit_corner(22, 22, 1.0, 3, 0, board))
    corners.append(lit_corner(2, 22, 1.0, 0, 0, board))
    corners.append(lit_corner(8, 4, 0.1, 0.0, 3, board))
    corners.append(lit_corner(16, 4, 0.1, 0.3, 3, board))

    var cpu = cpu_textured(corners, 24, textures)
    var gpu = render_triangles(
        corners, 24, 24, BACKGROUND, SHADE_TEXTURE, textures
    )
    # Anything that is not the clear color: a textured surface holds no one
    # foreground color, so `count_foreground` has nothing to count.
    var drawn = 0
    for y in range(24):
        for x in range(24):
            var shown = cpu.get_pixel(x, y)
            if shown.r != BACKGROUND.r or shown.b != BACKGROUND.b:
                drawn += 1
    assert_true(drawn > 100, "the surface did not appear")
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)


def test_a_mipmapped_and_a_plain_texture_can_be_drawn_together() raises:
    # The level count is per texture and travels in the table, so one image
    # with a chain and one without must not be read with each other's.
    if skipped_for_lack_of_a_gpu("a mipmapped and a plain texture together"):
        return
    var textures = TextureStore()
    var plain = textures.add(
        checkerboard(16, 4, Color(240, 60, 20), Color(20, 40, 200))
    )
    var chained = textures.add(
        checkerboard(
            16,
            4,
            Color(20, 240, 60),
            Color(200, 20, 40),
            REPEAT,
            BILINEAR,
            mipmapped=True,
        )
    )
    var corners = List[RasterVertex]()
    corners.append(lit_corner(0, 0, 1, 0, 1, plain))
    corners.append(lit_corner(24, 0, 1, 2, 1, plain))
    corners.append(lit_corner(24, 12, 1, 2, 0, plain))
    corners.append(lit_corner(0, 12, 1, 0, 1, chained))
    corners.append(lit_corner(24, 12, 1, 2, 1, chained))
    corners.append(lit_corner(24, 24, 1, 2, 0, chained))

    var cpu = cpu_textured(corners, 24, textures)
    var gpu = render_triangles(
        corners, 24, 24, BACKGROUND, SHADE_TEXTURE, textures
    )
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)


def test_both_backends_reject_corners_that_disagree() raises:
    if skipped_for_lack_of_a_gpu("both backends reject disagreeing corners"):
        return
    var textures = TextureStore()
    var board = textures.add(
        checkerboard(8, 2, Color(240, 60, 20), Color(20, 40, 200))
    )
    var corners = mapped_quad(24, board)
    # One corner of the first triangle names no texture at all.
    corners[1] = RasterVertex(
        corners[1].x,
        corners[1].y,
        corners[1].z,
        corners[1].inv_w,
        corners[1].color,
        corners[1].u,
        corners[1].v,
        NO_TEXTURE,
        corners[1].blend,
    )
    var renderer = GpuRenderer(24, 24)
    renderer.set_textures(textures)
    with assert_raises():
        renderer.draw(corners, BACKGROUND, SHADE_TEXTURE)
    with assert_raises():
        _ = cpu_textured(corners, 24, textures)


def test_both_backends_agree_on_mipmapped_transparency() raises:
    # Everything at once: a texture with varying alpha, a mipmapped chain, a
    # BLEND surface composited over a transparent clear color, and depth.
    # Each of those has its own test; this is the one that puts them in the
    # same fragment, where a premultiply applied once too often or a level
    # chosen from the wrong footprint would show.
    if skipped_for_lack_of_a_gpu("both backends agree on mipmapped alpha"):
        return
    var textures = TextureStore()
    # A checkerboard whose dark squares are half transparent.
    var pixels = List[UInt8]()
    for y in range(32):  # pragma: no branch
        for x in range(32):  # pragma: no branch
            if (x // 4 + y // 4) % 2 == 0:
                for value in [UInt8(240), UInt8(200), UInt8(60), UInt8(255)]:
                    pixels.append(value)
            else:
                for value in [UInt8(30), UInt8(60), UInt8(220), UInt8(128)]:
                    pixels.append(value)
    var board = textures.add(
        Texture(32, 32, pixels^, REPEAT, BILINEAR, SRGB, mipmapped=True)
    )

    # Minified two and a half times over, and translucent on top of that.
    var corners = List[RasterVertex]()
    var quad = mapped_quad(24, board)
    for corner in quad:
        corners.append(
            RasterVertex(
                corner.x,
                corner.y,
                corner.z,
                corner.inv_w,
                FloatColor(1, 1, 1, 0.6),
                corner.u * 2.5,
                corner.v * 2.5,
                corner.texture,
                BLEND,
            )
        )

    var clear = Color(0, 0, 0, 0)
    var cpu = cpu_textured(corners, 24, textures, clear)
    var gpu = render_triangles(corners, 24, 24, clear, SHADE_TEXTURE, textures)

    # It really is translucent over nothing, and really is filtered.
    var seen = cpu.get_pixel(12, 12)
    assert_true(seen.a > 0 and seen.a < 255, "the surface resolved opaque")
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)
    for y in range(24):
        for x in range(24):
            assert_equal(cpu.depth_at(x, y), gpu.depth_at(x, y))


def gpu_lit_along_z() raises -> Lighting:
    """Return one white directional light along +z, plus a little ambient."""
    var scene = Scene()
    var lamp = Object3D()
    lamp.set_position(0, 0, 1)
    _ = scene.add(lamp^)
    scene.update()
    scene.add_light(ambient_light(Color(40, 60, 90), 1.0))
    scene.add_light(directional_light(Color(255, 240, 200), NodeId(0)))
    return Lighting(scene)


def bent(x: Float32, y: Float32, normal: Vector3) -> RasterVertex:
    """Return a white corner carrying a normal of its own."""
    return RasterVertex(
        x, y, 0.5, 1, FloatColor(1, 1, 1), 0, 0, NO_TEXTURE, OPAQUE, normal
    )


def test_both_backends_shade_each_fragment_by_its_own_normal() raises:
    # Lighting is no longer baked into the corners, so both backends now
    # interpolate a normal, renormalize it and evaluate every light per
    # fragment. Two implementations of that -- one in Mojo, one in a kernel --
    # have to agree, and a colored ambient plus a colored lamp means a
    # channel swapped anywhere shows up.
    if skipped_for_lack_of_a_gpu("both backends shade per fragment"):
        return
    var lean = Float32(0.70710678)
    var corners = List[RasterVertex]()
    corners.append(bent(0, 0, Vector3(-lean, 0, lean)))
    corners.append(bent(31, 0, Vector3(lean, 0, lean)))
    corners.append(bent(16, 23, Vector3(0, lean, lean)))

    var lighting = gpu_lit_along_z()
    var target = RenderTarget(32, 24, BACKGROUND)
    rasterize_shaded(
        corners[0],
        corners[1],
        corners[2],
        target,
        SHADE_LIT,
        TextureStore(),
        lighting,
    )
    var cpu = target.resolve()
    var gpu = render_triangles(
        corners, 32, 24, BACKGROUND, SHADE_LIT, TextureStore(), lighting
    )

    # The shading really does vary across the face, so this is not two flat
    # fills agreeing.
    var lowest = UInt8(255)
    var highest = UInt8(0)
    for y in range(24):
        for x in range(32):
            var shown = cpu.get_pixel(x, y)
            if shown.r != BACKGROUND.r:
                if shown.r < lowest:
                    lowest = shown.r
                if shown.r > highest:
                    highest = shown.r
    assert_true(Int(highest) - Int(lowest) > 20, "the face shaded almost flat")
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)


def test_both_backends_agree_when_a_surface_faces_away() raises:
    # Every light behind the surface: both must land on the ambient term
    # alone, and on the same ambient.
    if skipped_for_lack_of_a_gpu("both backends agree on an unlit face"):
        return
    var away = Vector3(0, 0, -1)
    var corners = List[RasterVertex]()
    corners.append(bent(0, 0, away))
    corners.append(bent(23, 0, away))
    corners.append(bent(0, 23, away))
    var lighting = gpu_lit_along_z()
    var target = RenderTarget(24, 24, BACKGROUND)
    rasterize_shaded(
        corners[0],
        corners[1],
        corners[2],
        target,
        SHADE_LIT,
        TextureStore(),
        lighting,
    )
    var cpu = target.resolve()
    var gpu = render_triangles(
        corners, 24, 24, BACKGROUND, SHADE_LIT, TextureStore(), lighting
    )
    # The ambient is blue-ish, so an unlit face is not black.
    assert_true(cpu.get_pixel(4, 4).b > cpu.get_pixel(4, 4).r)
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)


def test_both_backends_light_a_texture_the_same_way() raises:
    if skipped_for_lack_of_a_gpu("both backends light a texture"):
        return
    var textures = TextureStore()
    var board = textures.add(
        checkerboard(8, 2, Color(240, 60, 20), Color(20, 40, 200))
    )
    var lean = Float32(0.70710678)
    var quad = mapped_quad(24, board)
    var corners = List[RasterVertex]()
    var slants = [
        Vector3(-lean, 0, lean),
        Vector3(lean, 0, lean),
        Vector3(0, lean, lean),
    ]
    for index in range(len(quad)):
        var corner = quad[index]
        corners.append(
            RasterVertex(
                corner.x,
                corner.y,
                corner.z,
                corner.inv_w,
                corner.color,
                corner.u,
                corner.v,
                corner.texture,
                corner.blend,
                slants[index % 3],
            )
        )
    var lighting = gpu_lit_along_z()
    var cpu = cpu_textured_lit(corners, 24, textures, lighting)
    var gpu = render_triangles(
        corners, 24, 24, BACKGROUND, SHADE_TEXTURE, textures, lighting
    )
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)


def cpu_textured_lit(
    corners: List[RasterVertex],
    size: Int,
    textures: TextureStore,
    lighting: Lighting,
) raises -> Framebuffer:
    """Return the CPU rasterizer's textured output under given lights."""
    var target = RenderTarget(size, size, BACKGROUND)
    for triangle in range(len(corners) // 3):  # pragma: no branch
        rasterize_shaded(
            corners[triangle * 3],
            corners[triangle * 3 + 1],
            corners[triangle * 3 + 2],
            target,
            SHADE_TEXTURE,
            textures,
            lighting,
        )
    return target.resolve()


def test_both_backends_match_a_hand_computed_shaded_pixel() raises:
    # An answer worked out on paper rather than taken from either backend,
    # which is what makes this different from the parity tests around it:
    # they prove the two agree, and this proves what they agree *on*.
    #
    # Three corners with inv_w of 1, 0.5 and 0.25, so the perspective
    # correction actually bites. At pixel (1, 1) the sample is (1.5, 1.5) and
    # the screen-space weights are (0.5, 0.25, 0.25); weighting each by its
    # own inv_w and renormalizing gives (8/11, 2/11, 1/11).
    #
    # The normals are the three axes, so the interpolated normal is
    # (2, 1, 8) / 11, whose length is sqrt(69) / 11. Against a white light
    # of intensity pi along +z, which the 1/pi of three.js's Lambert BRDF
    # brings back to one, the Lambert term is 8 / sqrt(69) = 0.963087, and
    # 0.963087 of the light displays as 251.
    #
    # Interpolating lighting computed at the corners instead would give
    # (8/11) * 1 + (2/11) * 0 + (1/11) * 0 = 0.727, which displays as 224.
    if skipped_for_lack_of_a_gpu("a hand-computed shaded pixel"):
        return
    var scene = Scene()
    var lamp = Object3D()
    lamp.set_position(0, 0, 1)
    _ = scene.add(lamp^)
    scene.update()
    scene.add_light(directional_light(Color(255, 255, 255), NodeId(0), FULL))
    var lighting = Lighting(scene)

    var corners = List[RasterVertex]()
    corners.append(
        RasterVertex(
            0.5,
            0.5,
            0.5,
            1.0,
            FloatColor(1, 1, 1),
            0,
            0,
            NO_TEXTURE,
            OPAQUE,
            Vector3(0, 0, 1),
        )
    )
    corners.append(
        RasterVertex(
            4.5,
            0.5,
            0.5,
            0.5,
            FloatColor(1, 1, 1),
            0,
            0,
            NO_TEXTURE,
            OPAQUE,
            Vector3(1, 0, 0),
        )
    )
    corners.append(
        RasterVertex(
            0.5,
            4.5,
            0.5,
            0.25,
            FloatColor(1, 1, 1),
            0,
            0,
            NO_TEXTURE,
            OPAQUE,
            Vector3(0, 1, 0),
        )
    )

    var target = RenderTarget(6, 6, BACKGROUND)
    rasterize_shaded(
        corners[0],
        corners[1],
        corners[2],
        target,
        SHADE_LIT,
        TextureStore(),
        lighting,
    )
    assert_equal(target.shown(1, 1).r, UInt8(251))

    var gpu = render_triangles(
        corners, 6, 6, BACKGROUND, SHADE_LIT, TextureStore(), lighting
    )
    assert_equal(gpu.get_pixel(1, 1).r, UInt8(251))


def test_both_backends_agree_on_every_wrap_mode() raises:
    # Coordinates outside the unit square, so the wrap arithmetic is what is
    # being compared rather than the sampling.
    if skipped_for_lack_of_a_gpu("both backends agree on wrapping"):
        return
    for mode in [REPEAT, CLAMP, MIRROR]:
        var textures = TextureStore()
        var board = textures.add(
            checkerboard(8, 2, Color(240, 60, 20), Color(20, 40, 200), mode)
        )
        var corners = List[RasterVertex]()
        # Three tiles across and up, and starting below zero.
        corners.append(lit_corner(0, 0, 1, -1.0, 2.0, board))
        corners.append(lit_corner(24, 0, 1, 2.0, 2.0, board))
        corners.append(lit_corner(24, 24, 1, 2.0, -1.0, board))
        corners.append(lit_corner(0, 0, 1, -1.0, 2.0, board))
        corners.append(lit_corner(24, 24, 1, 2.0, -1.0, board))
        corners.append(lit_corner(0, 24, 1, -1.0, -1.0, board))
        var gpu = render_triangles(
            corners, 24, 24, BACKGROUND, SHADE_TEXTURE, textures
        )
        var cpu = cpu_textured(corners, 24, textures)
        assert_equal(count_mismatches(cpu, gpu), 0)


def test_the_gpu_treats_no_texture_as_white() raises:
    # A width of zero is what the kernel reads to mean "blank", and blank has
    # to leave the lighting exactly alone.
    if skipped_for_lack_of_a_gpu("the gpu treats no texture as white"):
        return
    var corners = mapped_quad(16)
    var lit = render_triangles(corners, 16, 16, BACKGROUND)
    var textured = render_triangles(corners, 16, 16, BACKGROUND, SHADE_TEXTURE)
    assert_equal(count_mismatches(lit, textured), 0)


def test_a_texture_survives_being_drawn_twice() raises:
    # Uploaded once by set_texture rather than per draw, so the second frame
    # has to still find it there.
    if skipped_for_lack_of_a_gpu("a texture survives a second draw"):
        return
    var textures = TextureStore()
    var board = textures.add(
        checkerboard(16, 4, Color(240, 60, 20), Color(20, 40, 200))
    )
    var renderer = GpuRenderer(24, 24)
    renderer.set_textures(textures)
    var corners = mapped_quad(24, board)

    renderer.draw(corners, BACKGROUND, SHADE_TEXTURE)
    var first = renderer.read_back()
    renderer.draw(corners, BACKGROUND, SHADE_TEXTURE)
    var second = renderer.read_back()
    assert_equal(count_mismatches(first, second), 0)
    assert_equal(
        count_mismatches(cpu_textured(corners, 24, textures), first), 0
    )


def test_both_backends_filter_a_texture_identically() raises:
    # Bilinear is floating-point arithmetic, unlike nearest, so this is where
    # a fused multiply-add might have rounded differently. It does not: the
    # two agree exactly, and the assertion below says so rather than allowing
    # a level it does not need. That is measured, not guaranteed -- the blend
    # is a chain of multiply-adds and a device that contracts them differently
    # could land either side of a quantization midpoint. If this ever fails by
    # one level on some other hardware, that is what happened, and
    # `count_mismatches` takes a tolerance for exactly this reason.
    if skipped_for_lack_of_a_gpu("both backends filter a texture"):
        return
    var textures = TextureStore()
    var board = textures.add(
        checkerboard(
            8, 2, Color(240, 60, 20), Color(20, 40, 200), REPEAT, BILINEAR
        )
    )
    var corners = mapped_quad(24, board)
    var gpu = render_triangles(
        corners, 24, 24, BACKGROUND, SHADE_TEXTURE, textures
    )
    var cpu = cpu_textured(corners, 24, textures)

    # Blended, not stepped: there are colors between the two.
    var between = 0
    for y in range(24):
        for x in range(24):
            var pixel = cpu.get_pixel(x, y)
            if pixel.r > 60 and pixel.b > 60:
                between += 1
    assert_true(between > 0, "nothing was blended, so nothing was compared")
    assert_equal(count_mismatches(cpu, gpu), 0)


def a_float_ramp(size: Int) raises -> Texture:
    """Return a float texture whose red climbs from zero to three across
    and whose green falls from two to zero down, bilinear and chained."""
    var data = List[Float32]()
    for y in range(size):
        for x in range(size):
            data.append(Float32(x) * 3 / Float32(size - 1))
            data.append(Float32(size - 1 - y) * 2 / Float32(size - 1))
            data.append(0.25)
            data.append(1)
    return float_texture(size, size, data^, REPEAT, BILINEAR, mipmapped=True)


def test_both_backends_sample_a_float_texture_identically() raises:
    # Light above one, filtered and read down a chain: the floats cross as
    # bytes and are read back to the bit, and the filter is the shared one.
    if skipped_for_lack_of_a_gpu("both backends sample a float texture"):
        return
    var textures = TextureStore()
    var ramp = textures.add(a_float_ramp(16))
    var corners = mapped_quad(24, ramp)
    var gpu = render_triangles(
        corners, 24, 24, BACKGROUND, SHADE_TEXTURE, textures
    )
    var cpu = cpu_textured(corners, 24, textures)
    assert_equal(count_mismatches(cpu, gpu), 0)


# --- the texture table ------------------------------------------------------


def test_one_draw_can_use_several_different_textures() raises:
    # The machinery this commit introduced: every image crosses as one buffer
    # with a table saying where each starts. Different sizes, filters and wrap
    # modes in a single draw is what exercises the offsets and the selection;
    # one texture at a time never leaves the first descriptor.
    if skipped_for_lack_of_a_gpu("one draw, several textures"):
        return
    var textures = TextureStore()
    var small = textures.add(
        checkerboard(4, 2, Color(255, 0, 0), Color(60, 0, 0), CLAMP, NEAREST)
    )
    var large = textures.add(
        checkerboard(32, 8, Color(0, 0, 255), Color(0, 0, 60), MIRROR, BILINEAR)
    )
    var plain = textures.add(Texture())

    # Three strips side by side, each naming a different descriptor, plus a
    # fourth naming none at all.
    var corners = List[RasterVertex]()
    var ids = [small, large, plain, NO_TEXTURE]
    for slot in range(4):
        var left = Float32(slot) * 8
        var right = left + 8
        corners.append(lit_corner(left, 0, 1, 0, 1, ids[slot]))
        corners.append(lit_corner(right, 0, 1, 1, 1, ids[slot]))
        corners.append(lit_corner(right, 32, 1, 1, 0, ids[slot]))
        corners.append(lit_corner(left, 0, 1, 0, 1, ids[slot]))
        corners.append(lit_corner(right, 32, 1, 1, 0, ids[slot]))
        corners.append(lit_corner(left, 32, 1, 0, 0, ids[slot]))

    var gpu = render_triangles(
        corners, 32, 32, BACKGROUND, SHADE_TEXTURE, textures
    )
    var cpu = cpu_textured(corners, 32, textures)
    assert_equal(count_mismatches(cpu, gpu), 0)

    # And the strips really are different: red, blue, and two whites.
    assert_true(cpu.get_pixel(2, 16).r > cpu.get_pixel(2, 16).b)
    assert_true(cpu.get_pixel(10, 16).b > cpu.get_pixel(10, 16).r)
    assert_equal(cpu.get_pixel(18, 16).r, UInt8(255))
    assert_equal(cpu.get_pixel(26, 16).r, UInt8(255))


def test_a_stored_blank_texture_reads_as_white_on_both_backends() raises:
    # A blank texture is a legitimate thing to store and gets a real id. Left
    # as a zero-width descriptor the kernel reached a modulo by zero and
    # returned black where the CPU returned white.
    if skipped_for_lack_of_a_gpu("a stored blank texture reads as white"):
        return
    var textures = TextureStore()
    var nothing = textures.add(Texture())
    var corners = mapped_quad(16, nothing)
    var gpu = render_triangles(
        corners, 16, 16, BACKGROUND, SHADE_TEXTURE, textures
    )
    var cpu = cpu_textured(corners, 16, textures)
    assert_equal(cpu.get_pixel(4, 4).r, UInt8(255))
    assert_equal(count_mismatches(cpu, gpu), 0)

    # And it matches drawing with no texture at all, which is the contract.
    var untextured = render_triangles(
        mapped_quad(16), 16, 16, BACKGROUND, SHADE_TEXTURE, textures
    )
    assert_equal(count_mismatches(untextured, gpu), 0)


def test_drawing_a_texture_that_was_never_uploaded_is_rejected() raises:
    # The kernel indexes the table with a number that arrived on a vertex, so
    # an id past the end is an unchecked read of device memory. Nothing on the
    # device can tell; the host has to.
    if skipped_for_lack_of_a_gpu("an unuploaded texture is rejected"):
        return
    var renderer = GpuRenderer(16, 16)
    with assert_raises():
        renderer.draw(mapped_quad(16, TextureId(0)), BACKGROUND, SHADE_TEXTURE)

    var textures = TextureStore()
    _ = textures.add(checkerboard(4, 2, Color(255, 0, 0), Color(0, 0, 255)))
    renderer.set_textures(textures)
    # One texture uploaded, so id 0 is fine and id 1 is not.
    renderer.draw(mapped_quad(16, TextureId(0)), BACKGROUND, SHADE_TEXTURE)
    with assert_raises():
        renderer.draw(mapped_quad(16, TextureId(1)), BACKGROUND, SHADE_TEXTURE)


# --- blending ---------------------------------------------------------------


def translucent_pair() -> List[RasterVertex]:
    """Return an opaque pane with a translucent one in front of it."""
    var corners = List[RasterVertex]()
    # Opaque green, far. Opaque first is the order the renderer guarantees.
    corners.append(corner(0, 0, 0.8, 1, Color(0, 255, 0)))
    corners.append(corner(40, 0, 0.8, 1, Color(0, 255, 0)))
    corners.append(corner(0, 40, 0.8, 1, Color(0, 255, 0)))
    # Translucent red, nearer.
    corners.append(corner(0, 0, 0.3, 1, Color(255, 0, 0, 128), BLEND))
    corners.append(corner(40, 0, 0.3, 1, Color(255, 0, 0, 128), BLEND))
    corners.append(corner(0, 40, 0.3, 1, Color(255, 0, 0, 128), BLEND))
    return corners^


def test_both_backends_blend_identically() raises:
    if skipped_for_lack_of_a_gpu("both backends blend identically"):
        return
    var corners = translucent_pair()
    var gpu = render_triangles(corners, 16, 16, BACKGROUND)
    var cpu = cpu_render_triangles(corners, 16, 16)
    # Both colors present at once, which is what blending means.
    assert_true(cpu.get_pixel(2, 2).r > 0)
    assert_true(cpu.get_pixel(2, 2).g > 0)
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)


def test_both_backends_agree_on_every_blending_mode() raises:
    # Each mode's arithmetic is `render.blend.blend_pixel`, which both
    # backends call; this holds the plumbing on each side to it.
    if skipped_for_lack_of_a_gpu("both backends agree on every blending mode"):
        return
    var modes = List[Blending]()
    modes.append(ADDITIVE)
    modes.append(SUBTRACTIVE)
    modes.append(MULTIPLY)
    modes.append(custom_blending(DST_COLOR_FACTOR, ONE_MINUS_SRC_ALPHA_FACTOR))
    for index in range(len(modes)):
        var corners = List[RasterVertex]()
        corners.append(corner(0, 0, 0.8, 1, Color(40, 200, 90)))
        corners.append(corner(40, 0, 0.8, 1, Color(40, 200, 90)))
        corners.append(corner(0, 40, 0.8, 1, Color(40, 200, 90)))
        var tint = Color(255, 64, 128, 160)
        corners.append(corner(0, 0, 0.3, 1, tint, modes[index]))
        corners.append(corner(40, 0, 0.3, 1, tint, modes[index]))
        corners.append(corner(0, 40, 0.3, 1, tint, modes[index]))
        var gpu = render_triangles(corners, 16, 16, BACKGROUND)
        var cpu = cpu_render_triangles(corners, 16, 16)
        assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)


def test_both_backends_agree_that_a_blend_claims_its_depth() raises:
    # A translucent surface with the depth write on claims its depth, as
    # three.js's transparent material with `depthWrite` does.
    if skipped_for_lack_of_a_gpu("a blend claims its depth"):
        return
    var corners = translucent_pair()
    var gpu = render_triangles(corners, 16, 16, BACKGROUND)
    var cpu = cpu_render_triangles(corners, 16, 16)
    # The opaque pane is at 0.8; the translucent one at 0.3 claims it.
    assert_almost_equal(cpu.depth_at(2, 2), Float32(0.3), atol=Float64(1e-5))
    assert_almost_equal(gpu.depth_at(2, 2), Float32(0.3), atol=Float64(1e-5))


def test_both_backends_claim_the_depth_of_a_blend_that_covers_nothing() raises:
    # A source-over fragment with an alpha of zero adds no color, but it
    # claims its depth on both sides, as three.js writes it: a later
    # surface behind it is hidden. A clear translucent pane, then an
    # opaque pane behind it.
    if skipped_for_lack_of_a_gpu("a clear blend claims its depth"):
        return
    var corners = List[RasterVertex]()
    var clear = Color(255, 0, 0, 0)
    corners.append(corner(0, 0, 0.3, 1, clear, BLEND))
    corners.append(corner(40, 0, 0.3, 1, clear, BLEND))
    corners.append(corner(0, 40, 0.3, 1, clear, BLEND))
    corners.append(corner(0, 0, 0.8, 1, Color(0, 255, 0)))
    corners.append(corner(40, 0, 0.8, 1, Color(0, 255, 0)))
    corners.append(corner(0, 40, 0.8, 1, Color(0, 255, 0)))
    var gpu = render_triangles(corners, 16, 16, BACKGROUND)
    var cpu = cpu_render_triangles(corners, 16, 16)
    assert_equal(cpu.get_pixel(2, 2).g, BACKGROUND.g)
    assert_almost_equal(cpu.depth_at(2, 2), Float32(0.3), atol=Float64(1e-5))
    assert_almost_equal(gpu.depth_at(2, 2), Float32(0.3), atol=Float64(1e-5))
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)


def test_both_backends_blend_a_translucent_surface_over_nothing() raises:
    # Over the background rather than over black, which is what the kernel
    # has to decode the clear color for.
    if skipped_for_lack_of_a_gpu("a blend over the background"):
        return
    var corners = List[RasterVertex]()
    corners.append(corner(0, 0, 0.5, 1, Color(255, 255, 255, 128), BLEND))
    corners.append(corner(40, 0, 0.5, 1, Color(255, 255, 255, 128), BLEND))
    corners.append(corner(0, 40, 0.5, 1, Color(255, 255, 255, 128), BLEND))
    var gpu = render_triangles(corners, 16, 16, BACKGROUND)
    var cpu = cpu_render_triangles(corners, 16, 16)
    assert_true(cpu.get_pixel(2, 2).r > BACKGROUND.r)
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)


def test_both_backends_agree_on_depth_in_uv_mode() raises:
    # A debug view of texture coordinates is opaque on both sides: it shows
    # the nearest surface's coordinates, and averaging several surfaces'
    # would mean nothing. The CPU used to read the policy and skip the depth
    # write; the GPU always wrote it, so the two disagreed by an infinity.
    if skipped_for_lack_of_a_gpu("uv mode agrees on depth"):
        return
    var corners = List[RasterVertex]()
    for index in range(3):
        var at = mapped_quad(16)[index]
        corners.append(
            RasterVertex(
                at.x,
                at.y,
                0.5,
                1,
                FloatColor(1, 1, 1, 0.5),
                at.u,
                at.v,
                NO_TEXTURE,
                BLEND,
            )
        )
    var gpu = render_triangles(corners, 16, 16, BACKGROUND, SHADE_UV)
    var drawn = RenderTarget(16, 16, BACKGROUND)
    rasterize_shaded(corners[0], corners[1], corners[2], drawn, SHADE_UV)
    var cpu = drawn.resolve()

    assert_almost_equal(cpu.depth_at(2, 2), Float32(0.5), atol=Float64(1e-6))
    assert_almost_equal(gpu.depth_at(2, 2), Float32(0.5), atol=Float64(1e-6))
    assert_equal(count_mismatches(cpu, gpu), 0)


def test_both_backends_force_a_texture_alpha_to_one_on_an_opaque_surface() raises:
    # An opaque material sampling a partly transparent texture: the surface
    # replaces what is behind it, and its alpha is written as one, as
    # three.js's `opaque_fragment` chunk writes it. A blended surface keeps
    # the sampled alpha and mixes by it. Both backends, both ways.
    if skipped_for_lack_of_a_gpu("texture alpha on an opaque surface"):
        return
    var textures = TextureStore()
    var faded = List[UInt8]()
    for value in [UInt8(255), UInt8(255), UInt8(255), UInt8(128)]:
        faded.append(value)
    var half = textures.add(Texture(1, 1, faded^, REPEAT, NEAREST, LINEAR))

    var corners = mapped_quad(16, half)
    var gpu = render_triangles(
        corners, 16, 16, BACKGROUND, SHADE_TEXTURE, textures
    )
    var cpu = cpu_textured(corners, 16, textures)
    assert_equal(cpu.get_pixel(4, 4).a, UInt8(255))
    assert_equal(cpu.get_pixel(4, 4).r, UInt8(255))
    assert_equal(count_mismatches(cpu, gpu), 0)

    var blended = List[RasterVertex]()
    for base in corners:
        blended.append(blending_as(base, BLEND))
    gpu = render_triangles(blended, 16, 16, BACKGROUND, SHADE_TEXTURE, textures)
    cpu = cpu_textured(blended, 16, textures)
    assert_true(
        cpu.get_pixel(4, 4).r < UInt8(255), "the half alpha did not mix"
    )
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)


def test_both_backends_composite_over_a_transparent_clear_color() raises:
    # Nothing behind means nothing contributes, on both sides.
    if skipped_for_lack_of_a_gpu("compositing over a transparent clear"):
        return
    var clear = Color(0, 0, 255, 0)
    var corners = List[RasterVertex]()
    corners.append(corner(0, 0, 0.5, 1, Color(255, 0, 0, 128), BLEND))
    corners.append(corner(40, 0, 0.5, 1, Color(255, 0, 0, 128), BLEND))
    corners.append(corner(0, 40, 0.5, 1, Color(255, 0, 0, 128), BLEND))
    var gpu = render_triangles(corners, 16, 16, clear)
    var cpu = cpu_render_triangles(corners, 16, 16, clear)
    # The hidden blue contributes nothing, and coverage stays at a half.
    assert_equal(cpu.get_pixel(2, 2).b, UInt8(0))
    assert_equal(cpu.get_pixel(2, 2).a, UInt8(128))
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)


# --- the review's regressions ------------------------------------------------


def test_the_gpu_refuses_an_unknown_mode_or_blend_policy() raises:
    # `ShadeMode(99)` and `Blending(7)` construct, and each was once read
    # one way by the host and the other way by the kernel. Both backends now
    # refuse them before drawing.
    if skipped_for_lack_of_a_gpu("the gpu refuses unknown metadata"):
        return
    var corners = overlapping_pair()
    with assert_raises():
        _ = render_triangles(corners, 24, 18, BACKGROUND, ShadeMode(99))
    var odd = List[RasterVertex]()
    for index in range(3):
        var base = corners[index]
        odd.append(
            RasterVertex(
                base.x,
                base.y,
                base.z,
                base.inv_w,
                base.color,
                0,
                0,
                NO_TEXTURE,
                Blending(7),
            )
        )
    with assert_raises():
        _ = render_triangles(odd, 24, 18, BACKGROUND)
    with assert_raises():
        _ = cpu_render_triangles(odd, 24, 18)


def test_a_failed_texture_upload_leaves_the_old_set_in_place() raises:
    # The failure injected here is the one the host can inject -- a texture
    # that fails validation -- and it lands before any device work. What the
    # test pins is the invariant every failure point now shares: nothing on
    # the device has changed, so the previous upload is whole and the same
    # draw gives the same image. A device allocation failing between the two
    # buffers is not reproducible on demand; `set_textures` builds both as
    # locals and commits them together so that it lands on the same
    # invariant.
    if skipped_for_lack_of_a_gpu("a failed texture upload leaves the old set"):
        return
    var textures = TextureStore()
    var board = textures.add(
        checkerboard(
            8, 4, Color(255, 255, 255), Color(0, 0, 0), REPEAT, NEAREST
        )
    )
    var corners = mapped_quad(24, board)
    var renderer = GpuRenderer(24, 24)
    renderer.set_textures(textures)
    renderer.draw(corners, BACKGROUND, SHADE_TEXTURE)
    var before = renderer.read_back()

    var broken = TextureStore()
    _ = broken.add(
        checkerboard(8, 4, Color(255, 0, 0), Color(0, 0, 255), REPEAT, NEAREST)
    )
    var bad = checkerboard(
        4, 2, Color(255, 255, 255), Color(0, 0, 0), REPEAT, NEAREST
    )
    bad.color_space = ColorSpace(99)
    _ = broken.add(bad^)
    with assert_raises():
        renderer.set_textures(broken)

    renderer.draw(corners, BACKGROUND, SHADE_TEXTURE)
    var after = renderer.read_back()
    assert_equal(count_mismatches(before, after), 0)
    # And the old count still bounds what a vertex may name.
    with assert_raises():
        renderer.draw(mapped_quad(24, TextureId(1)), BACKGROUND, SHADE_TEXTURE)


def test_both_backends_agree_on_every_new_feature_at_once() raises:
    # A camera riding a node under a turned pivot, aimed by `Scene.look_at`;
    # a mipmapped checkerboard floor that runs behind the camera and is
    # clipped; an unlit sphere and a lit cube; a bulb, a sun and some fill.
    # Color to one level, depth to rounding.
    if skipped_for_lack_of_a_gpu("both backends agree on every new feature"):
        return
    var renderer = Renderer(48, 36)
    renderer.set_background(BACKGROUND)

    var assets = Assets()
    var box = assets.geometries.add(cube(Length(1.0, METER)))
    var ball = assets.geometries.add(sphere(Length(0.6, METER), 12, 8))
    var floor = assets.geometries.add(
        plane(Length(20.0, METER), Length(20.0, METER), 4, 4)
    )
    var board = assets.textures.add(
        checkerboard(
            64,
            8,
            Color(240, 240, 240),
            Color(40, 60, 120),
            REPEAT,
            BILINEAR,
            mipmapped=True,
        )
    )
    var tiled = assets.materials.add(
        Material(Color(255, 255, 255), board, DOUBLE_SIDE)
    )
    var orange = assets.materials.add(Material(Color(255, 140, 40)))
    var plain = assets.materials.add(Material(Color(90, 190, 255), kind=BASIC))

    var scene = Scene()
    var ground = Object3D()
    ground.set_position(0, -0.6, 0)
    ground.set_euler(
        Angle(-90.0, DEGREE), Angle(0.0, DEGREE), Angle(0.0, DEGREE)
    )
    var ground_node = scene.add(ground^)
    var left = Object3D()
    left.set_position(-0.9, 0, 0)
    left.set_euler(Angle(25.0, DEGREE), Angle(35.0, DEGREE), Angle(0.0, DEGREE))
    var left_node = scene.add(left^)
    var right = Object3D()
    right.set_position(0.9, 0, 0.4)
    var right_node = scene.add(right^)
    var bulb = Object3D()
    bulb.set_position(0.5, 1.0, 1.5)
    var bulb_node = scene.add(bulb^)
    scene.add_light(point_light(Color(255, 220, 180), bulb_node, 0.8))
    var sun = Object3D()
    sun.set_position(0.4, 0.8, 0.5)
    var sun_node = scene.add(sun^)
    scene.add_light(directional_light(Color(255, 255, 255), sun_node, 0.5))
    scene.add_light(ambient_light(Color(255, 255, 255), 0.1))
    var pivot = Object3D()
    pivot.set_euler(Angle(0.0, DEGREE), Angle(30.0, DEGREE), Angle(0.0, DEGREE))
    var rig = scene.add(pivot^)
    var eye = Object3D()
    eye.set_position(0, 0.6, 3.0)
    var eye_node = scene.attach(eye^, rig)
    scene.update()
    scene.look_at(eye_node, Vector3(0, 0, 0), camera=True)
    scene.update()

    var camera = PerspectiveCamera(
        Angle(50.0, DEGREE),
        Float32(48) / Float32(36),
        Length(0.1, METER),
        Length(100.0, METER),
    )
    camera.attach(eye_node)

    var meshes = List[Mesh]()
    meshes.append(Mesh(floor, tiled, ground_node))
    meshes.append(Mesh(box, orange, left_node))
    meshes.append(Mesh(ball, plain, right_node))
    var corners = prepared(renderer, scene, assets, meshes, camera)
    var lighting = Lighting(scene)
    var target = RenderTarget(48, 36, BACKGROUND)
    for triangle in range(len(corners) // 3):  # pragma: no branch
        rasterize_shaded(
            corners[triangle * 3],
            corners[triangle * 3 + 1],
            corners[triangle * 3 + 2],
            target,
            SHADE_TEXTURE,
            assets.textures,
            lighting,
        )
    var cpu = target.resolve()
    var gpu = render_triangles(
        corners, 48, 36, BACKGROUND, SHADE_TEXTURE, assets.textures, lighting
    )
    var drawn = 48 * 36 - count_background(cpu, BACKGROUND)
    assert_true(drawn > 300, "the scene barely drew anything")
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)
    for y in range(36):
        for x in range(48):
            var theirs = cpu.depth_at(x, y)
            var ours = gpu.depth_at(x, y)
            if theirs == inf[DType.float32]():
                assert_equal(ours, theirs)
            else:
                assert_almost_equal(ours, theirs, atol=Float64(1e-5))


def test_both_backends_agree_on_a_transformed_texture() raises:
    # A texture's offset, repeat, rotation and center are applied to the
    # coordinates in prepare, so both rasterizers are handed the same
    # turned and tiled coordinates and sample the same texels. Nearest
    # sampling, so exactly.
    if skipped_for_lack_of_a_gpu(
        "both backends agree on a transformed texture"
    ):
        return
    var renderer = Renderer(32, 32)
    renderer.set_background(BACKGROUND)
    var assets = Assets()
    var sheet = assets.geometries.add(
        plane(Length(2.0, METER), Length(2.0, METER))
    )
    var board = checkerboard(8, 4, Color(240, 60, 20), Color(20, 40, 200))
    board.repeat = Vector2(2, 1.5)
    board.rotation = Angle(30.0, DEGREE)
    board.center = Vector2(0.5, 0.5)
    board.offset = Vector2(0.1, -0.2)
    var skin = assets.materials.add(
        Material(Color(255, 255, 255), assets.textures.add(board^), kind=BASIC)
    )
    var scene = Scene()
    _ = scene.add(Object3D())
    scene.update()
    var camera = centered(
        Length(2.0, METER), 1.0, Length(0.1, METER), Length(10.0, METER)
    )
    camera.place(Vector3(0, 0, 3), Vector3(0, 0, 0))
    var meshes = List[Mesh]()
    meshes.append(Mesh(sheet, skin, NodeId(0)))
    var corners = prepared(renderer, scene, assets, meshes, camera)
    assert_equal(len(corners), 6)
    var cpu = cpu_textured(corners, 32, assets.textures)
    var gpu = render_triangles(
        corners, 32, 32, BACKGROUND, SHADE_TEXTURE, assets.textures
    )
    # A real pattern: both colors present, so the mapping did something.
    var light = 0
    var dark = 0
    for y in range(32):
        for x in range(32):
            if cpu.get_pixel(x, y).r > 200:
                light += 1
            if cpu.get_pixel(x, y).b > 150:
                dark += 1
    assert_true(light > 0 and dark > 0, "the checkerboard did not appear")
    assert_equal(count_mismatches(cpu, gpu), 0)


def test_both_backends_agree_on_an_instanced_scene() raises:
    # Instances are folded into world matrices in prepare, so both
    # rasterizers are handed one list of triangles for the whole forest
    # and fill it the same way.
    if skipped_for_lack_of_a_gpu("both backends agree on an instanced scene"):
        return
    var renderer = Renderer(48, 36)
    renderer.set_background(BACKGROUND)
    var assets = Assets()
    var box = assets.geometries.add(cube(Length(0.8, METER)))
    var paint = assets.materials.add(Material(Color(255, 140, 40)))
    var scene = Scene()
    var root = scene.add(Object3D())
    light_the(scene)
    scene.update()
    var group = InstancedMesh(box, paint, root, 4)
    group.set_matrix_at(0, translation(-1.2, 0, 0))
    group.set_matrix_at(1, translation(1.2, 0.3, -0.5))
    group.set_matrix_at(2, translation(0, -0.6, 0.4))
    group.set_matrix_at(3, translation(0, 0, 30))
    # An instance's color rides on its corners, so both see it.
    group.set_color_at(1, Color(60, 200, 90))
    # An instance past the colors is white on both, as in three.js.
    group.matrices.append(translation(0.6, 0.8, 0))
    scene.add_instanced_mesh(group^)
    var camera = PerspectiveCamera(
        Angle(50.0, DEGREE),
        Float32(48) / Float32(36),
        Length(0.1, METER),
        Length(100.0, METER),
    )
    camera.place(Vector3(0, 0.6, 4.0), Vector3(0, 0, 0))
    var corners = renderer.prepare(scene, assets, camera)
    assert_true(len(corners) > 0, "the instances prepared no triangles")
    var lighting = Lighting(scene)
    var target = RenderTarget(48, 36, BACKGROUND)
    for triangle in range(len(corners) // 3):  # pragma: no branch
        rasterize_shaded(
            corners[triangle * 3],
            corners[triangle * 3 + 1],
            corners[triangle * 3 + 2],
            target,
            SHADE_LIT,
            assets.textures,
            lighting,
        )
    var cpu = target.resolve()
    var gpu = render_triangles(
        corners, 48, 36, BACKGROUND, SHADE_LIT, TextureStore(), lighting
    )
    var drawn = 48 * 36 - count_background(cpu, BACKGROUND)
    assert_true(drawn > 100, "the forest barely drew anything")
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)


# --- normal and depth materials, both backends ------------------------------


def of_kind(
    base: RasterVertex,
    kind: MaterialKind,
    normal: Vector3 = Vector3(0, 0, 1),
    depth: Float32 = 0,
) -> RasterVertex:
    """Return `base` as a surface of `kind`, facing `normal`."""
    return RasterVertex(
        base.x,
        base.y,
        base.z,
        base.inv_w,
        base.color,
        base.u,
        base.v,
        base.texture,
        base.blend,
        normal,
        base.world,
        kind,
        base.emissive,
        base.emissive_map,
        depth,
    )


def data_pair(kind: MaterialKind, depth: Float32 = 0) -> List[RasterVertex]:
    """Return `overlapping_pair` as surfaces of `kind`, each corner facing a
    different way so the normal is really interpolated."""
    var normals: List[Vector3] = [
        Vector3(0, 0, 1),
        Vector3(1, 0, 0.5),
        Vector3(0, -1, 0.25),
        Vector3(-0.5, 0.5, 1),
        Vector3(0, 0.5, 0),
        Vector3(0.25, 0, -1),
    ]
    var corners = List[RasterVertex]()
    var base = overlapping_pair()
    for index in range(len(base)):
        corners.append(of_kind(base[index], kind, normals[index], depth))
    return corners^


def test_both_backends_agree_on_a_normal_material() raises:
    # The kernel packs the interpolated normal with the host's own
    # functions, from the state table's kind, and neither lights it.
    if skipped_for_lack_of_a_gpu("both backends agree on a normal material"):
        return
    var corners = data_pair(NORMALS)
    # Lighting that would halve everything if it reached these fragments.
    var half = Lighting(ambient=FloatColor(0.5, 0.5, 0.5, 1.0))
    var target = RenderTarget(24, 18, BACKGROUND)
    rasterize_all(corners, target, SHADE_TEXTURE, TextureStore(), half)
    var cpu = target.resolve()
    var gpu = render_triangles(
        corners, 24, 18, BACKGROUND, SHADE_TEXTURE, TextureStore(), half
    )
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)
    # And it really shows the normal rather than the corner colors: the
    # same triangles as a basic material differ.
    var plain = render_triangles(
        corners_of(BASIC),
        24,
        18,
        BACKGROUND,
        SHADE_TEXTURE,
        TextureStore(),
        half,
    )
    assert_true(count_mismatches(gpu, plain) > 50, "the normal changed nothing")


def corners_of(kind: MaterialKind) -> List[RasterVertex]:
    """Return `data_pair` of another kind, for comparing one against
    another."""
    return data_pair(kind)


def test_both_backends_agree_on_a_depth_material() raises:
    # The depth comes from the same interpolated z on both sides, packed by
    # the same function, and the normal is not read at all.
    if skipped_for_lack_of_a_gpu("both backends agree on a depth material"):
        return
    var corners = data_pair(DEPTH)
    var half = Lighting(ambient=FloatColor(0.5, 0.5, 0.5, 1.0))
    var target = RenderTarget(24, 18, BACKGROUND)
    rasterize_all(corners, target, SHADE_TEXTURE, TextureStore(), half)
    var cpu = target.resolve()
    var gpu = render_triangles(
        corners, 24, 18, BACKGROUND, SHADE_TEXTURE, TextureStore(), half
    )
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)
    # The near triangle is the paler gray on both, as one minus the depth.
    assert_true(
        cpu.get_pixel(12, 12).r > cpu.get_pixel(3, 3).r,
        "the nearer surface was not the paler gray",
    )
    var normals = render_triangles(
        corners_of(NORMALS),
        24,
        18,
        BACKGROUND,
        SHADE_TEXTURE,
        TextureStore(),
        half,
    )
    assert_true(
        count_mismatches(gpu, normals) > 50, "the depth and the normal agreed"
    )


def test_both_backends_keep_data_out_of_the_fog_and_the_curve() raises:
    # A fog veils light and a curve compresses it, and a normal is neither.
    # Both backends must leave the same pixels alone.
    if skipped_for_lack_of_a_gpu("both backends keep data out of the fog"):
        return
    var fog = FogView(
        linear_fog(Color(255, 0, 0), Length(1.0, METER), Length(4.0, METER))
    )
    for kind in [NORMALS, DEPTH]:
        var corners = data_pair(kind, 3.0)
        var target = RenderTarget(24, 18, BACKGROUND)
        rasterize_all(
            corners,
            target,
            SHADE_TEXTURE,
            TextureStore(),
            Lighting.uniform(),
            1,
            fog,
        )
        var cpu = target.resolve(1, REINHARD_TONE_MAPPING, 0.8)
        var gpu = render_triangles(
            corners,
            24,
            18,
            BACKGROUND,
            SHADE_TEXTURE,
            TextureStore(),
            Lighting.uniform(),
            fog,
            REINHARD_TONE_MAPPING,
            0.8,
        )
        assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)
        # And the data itself came through untouched by either: the same
        # triangles with no fog and no curve give the same covered pixels.
        var clear = render_triangles(
            data_pair(kind, 3.0),
            24,
            18,
            BACKGROUND,
            SHADE_TEXTURE,
            TextureStore(),
            Lighting.uniform(),
        )
        assert_equal(clear.get_pixel(12, 12).r, gpu.get_pixel(12, 12).r)
        assert_equal(clear.get_pixel(12, 12).g, gpu.get_pixel(12, 12).g)
        assert_equal(clear.get_pixel(12, 12).b, gpu.get_pixel(12, 12).b)


def test_the_gpu_refuses_a_material_kind_it_has_no_path_for() raises:
    if skipped_for_lack_of_a_gpu("the gpu refuses an unknown material kind"):
        return
    var renderer = GpuRenderer(8, 8)
    with assert_raises():
        renderer.draw(data_pair(MaterialKind(13)), BACKGROUND)
    # And corners that disagree, which is the check it shares with the CPU.
    var mixed = data_pair(NORMALS)
    mixed[1] = of_kind(mixed[1], DEPTH)
    with assert_raises():
        renderer.draw(mixed, BACKGROUND)


def test_both_backends_agree_on_a_scene_that_mixes_light_and_data() raises:
    # One frame holding a lit floor, a sphere showing its normals and a box
    # showing its depth, under a fog and a curve: the light is veiled and
    # compressed, the data is not, and the two backends decide that per
    # pixel in the same way.
    if skipped_for_lack_of_a_gpu("both backends agree on light and data"):
        return
    var renderer = Renderer(48, 36)
    renderer.set_background(BACKGROUND)
    var assets = Assets()
    var floor = assets.geometries.add(
        plane(Length(12.0, METER), Length(12.0, METER), 4, 4)
    )
    var ball = assets.geometries.add(sphere(Length(0.7, METER), 12, 8))
    var box = assets.geometries.add(cube(Length(1.0, METER)))

    var scene = Scene()
    var ground = Object3D()
    ground.set_position(0, -1.0, 0)
    ground.set_euler(
        Angle(-90.0, DEGREE), Angle(0.0, DEGREE), Angle(0.0, DEGREE)
    )
    var ground_node = scene.add(ground^)
    var left = Object3D()
    left.set_position(-1.0, 0, 0)
    var left_node = scene.add(left^)
    var right = Object3D()
    right.set_position(1.0, 0, -0.5)
    right.set_euler(
        Angle(20.0, DEGREE), Angle(35.0, DEGREE), Angle(0.0, DEGREE)
    )
    var right_node = scene.add(right^)
    light_the(scene)
    scene.fog = linear_fog(
        Color(160, 170, 190), Length(2.0, METER), Length(9.0, METER)
    )
    scene.update()

    var meshes = List[Mesh]()
    meshes.append(
        Mesh(
            floor,
            assets.materials.add(Material(Color(200, 200, 200))),
            ground_node,
        )
    )
    meshes.append(
        Mesh(ball, assets.materials.add(normal_material()), left_node)
    )
    meshes.append(Mesh(box, assets.materials.add(depth_material()), right_node))

    var camera = PerspectiveCamera(
        Angle(50.0, DEGREE),
        Float32(48) / Float32(36),
        Length(0.5, METER),
        Length(8.0, METER),
    )
    camera.place(Vector3(0, 0.8, 3.2), Vector3(0, 0, 0))

    var corners = prepared(renderer, scene, assets, meshes, camera)
    assert_true(len(corners) > 0, "the scene prepared no triangles")
    var lighting = Lighting(scene)
    var view = FogView(scene.fog)
    var target = RenderTarget(48, 36, BACKGROUND)
    rasterize_all(
        corners, target, SHADE_TEXTURE, assets.textures, lighting, 1, view
    )
    var cpu = target.resolve(1, ACES_FILMIC_TONE_MAPPING, 1.1)
    var gpu = render_triangles(
        corners,
        48,
        36,
        BACKGROUND,
        SHADE_TEXTURE,
        assets.textures,
        lighting,
        view,
        ACES_FILMIC_TONE_MAPPING,
        1.1,
    )
    var drawn = 48 * 36 - count_background(cpu, BACKGROUND)
    assert_true(drawn > 300, "the scene barely drew anything")
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)
    # Some pixel held data and some held light, or this proves nothing.
    var holds_data = 0
    for y in range(36):
        for x in range(48):
            if target.is_data(x, y):
                holds_data += 1
    assert_true(holds_data > 50, "no pixel held data")
    assert_true(holds_data < drawn, "every drawn pixel held data")


# --- alpha maps and the alpha test, both backends ---------------------------


def a_gpu_mask(
    green: UInt8,
    space: ColorSpace = LINEAR,
    alpha: Alpha = IGNORED,
) raises -> Texture:
    """Return a one-texel alpha map whose green channel is `green`."""
    var pixels = List[UInt8]()
    pixels.append(0)
    pixels.append(green)
    pixels.append(255)
    pixels.append(255)
    return Texture(1, 1, pixels^, REPEAT, NEAREST, space, False, alpha)


def thinned(
    base: RasterVertex, alpha_map: TextureId, alpha_test: Float32
) -> RasterVertex:
    """Return `base` thinned by `alpha_map` and cut by `alpha_test`."""
    return RasterVertex(
        base.x,
        base.y,
        base.z,
        base.inv_w,
        base.color,
        base.u,
        base.v,
        base.texture,
        base.blend,
        base.normal,
        base.world,
        base.kind,
        base.emissive,
        base.emissive_map,
        base.view_depth,
        alpha_map,
        alpha_test,
    )


def blending_as(base: RasterVertex, blend: Blending) -> RasterVertex:
    """Return `base` with its blending changed to `blend`."""
    return RasterVertex(
        base.x,
        base.y,
        base.z,
        base.inv_w,
        base.color,
        base.u,
        base.v,
        base.texture,
        blend,
        base.normal,
        base.world,
        base.kind,
        base.emissive,
        base.emissive_map,
        base.view_depth,
        base.alpha_map,
        base.alpha_test,
    )


def thinned_pair(
    alpha_map: TextureId, alpha_test: Float32, blend: Blending = BLEND
) -> List[RasterVertex]:
    """Return `mapped_quad` thinned and cut, so the uv really varies.

    The quad is blended unless asked otherwise: an opaque surface writes
    alpha one whatever its map says, as three.js's `opaque_fragment` does,
    so only a blended one shows the thinning without an alpha test.
    """
    var corners = List[RasterVertex]()
    for base in mapped_quad(24):
        corners.append(blending_as(thinned(base, alpha_map, alpha_test), blend))
    return corners^


def test_both_backends_thin_a_surface_by_the_same_green() raises:
    # The kernel reads the map's green channel and multiplies the alpha by
    # it, exactly as the host does, from the same sampler.
    if skipped_for_lack_of_a_gpu("both backends thin by the same green"):
        return
    var textures = TextureStore()
    var mask = textures.add(a_gpu_mask(128))
    var corners = thinned_pair(mask, 0.0)
    var target = RenderTarget(24, 24, BACKGROUND)
    rasterize_all(corners, target, SHADE_TEXTURE, textures)
    var cpu = target.resolve()
    var gpu = render_triangles(
        corners, 24, 24, BACKGROUND, SHADE_TEXTURE, textures
    )
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)
    # And the map really thinned it: the same draw with no map differs.
    var whole = render_triangles(
        thinned_pair(NO_TEXTURE, 0.0),
        24,
        24,
        BACKGROUND,
        SHADE_TEXTURE,
        textures,
    )
    assert_true(count_mismatches(gpu, whole) > 50, "the map thinned nothing")


def test_both_backends_cut_the_same_fragments_out() raises:
    # The alpha test discards on both sides, and a discarded fragment
    # claims no depth on either: the kernel leaves `nearest` alone where
    # the host defers its `claim_depth`.
    if skipped_for_lack_of_a_gpu("both backends cut the same fragments"):
        return
    var textures = TextureStore()
    var mask = textures.add(a_gpu_mask(128))
    # A test just above the map's green, so every fragment goes. Opaque,
    # so a survivor claims depth.
    var corners = thinned_pair(mask, 0.6, OPAQUE)
    var target = RenderTarget(24, 24, BACKGROUND)
    rasterize_all(corners, target, SHADE_TEXTURE, textures)
    var cpu = target.resolve()
    var renderer = GpuRenderer(24, 24)
    renderer.set_textures(textures)
    renderer.draw(corners, BACKGROUND, SHADE_TEXTURE)
    var gpu = renderer.read_back()
    assert_equal(count_mismatches(cpu, gpu), 0)
    # Nothing survived, so neither backend claimed a depth anywhere.
    for y in range(24):
        for x in range(24):
            assert_true(cpu.depth_at(x, y) > 1.0e30, "the host claimed a depth")
            assert_true(
                gpu.depth_at(x, y) > 1.0e30, "the kernel claimed a depth"
            )
    # A test just below it keeps every fragment, and both then claim depth.
    var kept = thinned_pair(mask, 0.4, OPAQUE)
    var second = RenderTarget(24, 24, BACKGROUND)
    rasterize_all(kept, second, SHADE_TEXTURE, textures)
    var solid = second.resolve()
    renderer.draw(kept, BACKGROUND, SHADE_TEXTURE)
    var device = renderer.read_back()
    assert_equal(count_mismatches(solid, device, tolerance=1), 0)
    assert_true(
        solid.depth_at(12, 12) < 1.0e30, "nothing survived the looser test"
    )
    assert_almost_equal(
        device.depth_at(12, 12), solid.depth_at(12, 12), atol=Float64(1e-6)
    )


def test_both_backends_show_what_is_behind_a_hole() raises:
    # The near surface is cut away entirely and the far one, submitted
    # after it and further away, is drawn in its place on both backends.
    if skipped_for_lack_of_a_gpu("both backends show what is behind a hole"):
        return
    var textures = TextureStore()
    var mask = textures.add(a_gpu_mask(0))
    var corners = List[RasterVertex]()
    for base in overlapping_pair():
        corners.append(thinned(base, mask, 0.5))
    for base in overlapping_pair():
        corners.append(thinned(base, NO_TEXTURE, 0.0))
    var target = RenderTarget(24, 18, BACKGROUND)
    rasterize_all(corners, target, SHADE_TEXTURE, textures)
    var cpu = target.resolve()
    var gpu = render_triangles(
        corners, 24, 18, BACKGROUND, SHADE_TEXTURE, textures
    )
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)
    # The surviving surface really is there, or the hole showed nothing.
    var drawn = 24 * 18 - count_background(cpu, BACKGROUND)
    assert_true(drawn > 100, "nothing was drawn through the hole")


def test_the_gpu_refuses_an_alpha_map_it_cannot_sample() raises:
    if skipped_for_lack_of_a_gpu("the gpu refuses a bad alpha map"):
        return
    var renderer = GpuRenderer(16, 16)
    # Never uploaded: the kernel would index the descriptor table past its
    # end, which is an unchecked read of device memory.
    with assert_raises():
        renderer.draw(
            thinned_pair(TextureId(0), 0.0), BACKGROUND, SHADE_TEXTURE
        )
    # Uploaded but not stored as data, each way round.
    var encoded = TextureStore()
    var wrong = encoded.add(a_gpu_mask(128, SRGB, IGNORED))
    renderer.set_textures(encoded)
    with assert_raises():
        renderer.draw(thinned_pair(wrong, 0.0), BACKGROUND, SHADE_TEXTURE)
    var covered = TextureStore()
    var alpha = covered.add(a_gpu_mask(128, LINEAR, COVERAGE))
    renderer.set_textures(covered)
    with assert_raises():
        renderer.draw(thinned_pair(alpha, 0.0), BACKGROUND, SHADE_TEXTURE)
    # `SHADE_LIT` never opens it, so it is not refused there.
    renderer.draw(thinned_pair(alpha, 0.0), BACKGROUND, SHADE_LIT)


def test_both_backends_refuse_an_alpha_test_they_cannot_reach() raises:
    if skipped_for_lack_of_a_gpu("both backends refuse a bad alpha test"):
        return
    var renderer = GpuRenderer(8, 8)
    var target = RenderTarget(8, 8, BACKGROUND)
    for bad in [Float32(-0.25), Float32(2.0)]:
        var corners = thinned_pair(NO_TEXTURE, bad)
        with assert_raises():
            renderer.draw(corners, BACKGROUND, SHADE_TEXTURE)
        with assert_raises():
            rasterize_all(corners, target, SHADE_TEXTURE)


# --- the phong highlight, both backends -------------------------------------


def phong_pair(specular: FloatColor, shininess: Float32) -> List[RasterVertex]:
    """Return `overlapping_pair` as phong surfaces, each corner facing a
    different way so the highlight really varies across the triangles."""
    var normals: List[Vector3] = [
        Vector3(0, 0, 1),
        Vector3(0.3, 0, 1),
        Vector3(0, 0.4, 1),
        Vector3(-0.2, 0.1, 1),
        Vector3(0.1, -0.3, 1),
        Vector3(0, 0, 1),
    ]
    var corners = List[RasterVertex]()
    var base = overlapping_pair()
    for index in range(len(base)):
        var here = base[index]
        corners.append(
            RasterVertex(
                here.x,
                here.y,
                here.z,
                here.inv_w,
                here.color,
                here.u,
                here.v,
                here.texture,
                here.blend,
                normals[index],
                Vector3(Float32(index) * 0.2 - 0.5, Float32(index) * 0.1, 0.0),
                PHONG,
                here.emissive,
                here.emissive_map,
                here.view_depth,
                NO_TEXTURE,
                0,
                specular,
                shininess,
            )
        )
    return corners^


def phong_lighting() raises -> Lighting:
    """Return a sun, a bulb and a cone, with the camera up the z axis."""
    var scene = Scene()
    var sun = Object3D()
    sun.set_position(0.4, 0.8, 0.6)
    var sun_node = scene.add(sun^)
    scene.add_light(directional_light(Color(255, 250, 240), sun_node, 0.9))
    var bulb = Object3D()
    bulb.set_position(-0.8, 0.5, 1.2)
    var bulb_node = scene.add(bulb^)
    scene.add_light(point_light(Color(255, 210, 170), bulb_node, 2.0))
    var beam = Object3D()
    beam.set_position(0.6, 1.0, 1.4)
    var beam_node = scene.add(beam^)
    scene.add_light(
        spot_light(
            Color(200, 220, 255), beam_node, 3.0, angle=Angle(50.0, DEGREE)
        )
    )
    scene.add_light(ambient_light(Color(255, 255, 255), 0.2))
    scene.update()
    return Lighting(scene, Layers.all(), Vector3(0, 0, 3))


def test_both_backends_agree_on_a_phong_highlight() raises:
    # Blinn's half vector, three.js's Fresnel, geometric term and lobe,
    # summed over the lights that have a direction: the kernel calls the
    # same function as the host and must reach the same pixels.
    if skipped_for_lack_of_a_gpu("both backends agree on a phong highlight"):
        return
    var lighting = phong_lighting()
    var corners = phong_pair(FloatColor(0.3, 0.3, 0.3), 30.0)
    var target = RenderTarget(24, 18, BACKGROUND)
    rasterize_all(corners, target, SHADE_LIT, TextureStore(), lighting)
    var cpu = target.resolve()
    var gpu = render_triangles(
        corners, 24, 18, BACKGROUND, SHADE_LIT, TextureStore(), lighting
    )
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)
    # And the highlight really is there: the same surfaces as lambert ones
    # differ.
    var plain = List[RasterVertex]()
    for here in phong_pair(FloatColor(0.3, 0.3, 0.3), 30.0):
        plain.append(of_kind(here, LAMBERT, here.normal))
    var flat = render_triangles(
        plain, 24, 18, BACKGROUND, SHADE_LIT, TextureStore(), lighting
    )
    assert_true(
        count_mismatches(gpu, flat) > 50, "the highlight changed nothing"
    )


def test_both_backends_agree_on_every_shininess() raises:
    # The lobe is a power, spelled as exp2 of log2 on both sides so the
    # two round alike, and a wide lobe and a tight one take that path
    # differently.
    if skipped_for_lack_of_a_gpu("both backends agree on every shininess"):
        return
    var lighting = phong_lighting()
    for shininess in [
        Float32(0.0),
        Float32(1.0),
        Float32(30.0),
        Float32(200.0),
    ]:
        var corners = phong_pair(FloatColor(0.6, 0.5, 0.4), shininess)
        var target = RenderTarget(24, 18, BACKGROUND)
        rasterize_all(corners, target, SHADE_LIT, TextureStore(), lighting)
        var cpu = target.resolve()
        var gpu = render_triangles(
            corners, 24, 18, BACKGROUND, SHADE_LIT, TextureStore(), lighting
        )
        assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)


def test_both_backends_agree_on_a_prepared_phong_scene() raises:
    # A whole frame: a lit floor, a phong sphere and a phong box, through a
    # fog and a curve, prepared once and filled twice.
    if skipped_for_lack_of_a_gpu("both backends agree on a phong scene"):
        return
    var renderer = Renderer(48, 36)
    renderer.set_background(BACKGROUND)
    var assets = Assets()
    var floor = assets.geometries.add(
        plane(Length(12.0, METER), Length(12.0, METER), 4, 4)
    )
    var ball = assets.geometries.add(sphere(Length(0.7, METER), 16, 12))
    var box = assets.geometries.add(cube(Length(1.0, METER)))

    var scene = Scene()
    var ground = Object3D()
    ground.set_position(0, -1.0, 0)
    ground.set_euler(
        Angle(-90.0, DEGREE), Angle(0.0, DEGREE), Angle(0.0, DEGREE)
    )
    var ground_node = scene.add(ground^)
    var left = Object3D()
    left.set_position(-1.0, 0, 0)
    var left_node = scene.add(left^)
    var right = Object3D()
    right.set_position(1.0, 0, -0.4)
    right.set_euler(
        Angle(20.0, DEGREE), Angle(35.0, DEGREE), Angle(0.0, DEGREE)
    )
    var right_node = scene.add(right^)
    light_the(scene)
    var bulb = Object3D()
    bulb.set_position(0.5, 1.2, 1.5)
    var bulb_node = scene.add(bulb^)
    scene.add_light(point_light(Color(255, 220, 180), bulb_node, 2.0))
    scene.fog = linear_fog(
        Color(160, 170, 190), Length(3.0, METER), Length(12.0, METER)
    )
    scene.update()

    var meshes = List[Mesh]()
    meshes.append(
        Mesh(
            floor,
            assets.materials.add(Material(Color(200, 200, 200))),
            ground_node,
        )
    )
    meshes.append(
        Mesh(
            ball,
            assets.materials.add(
                phong_material(
                    Color(200, 60, 60), NO_TEXTURE, Color(255, 255, 255), 60.0
                )
            ),
            left_node,
        )
    )
    meshes.append(
        Mesh(
            box,
            assets.materials.add(
                phong_material(
                    Color(60, 120, 200), NO_TEXTURE, Color(80, 80, 80), 8.0
                )
            ),
            right_node,
        )
    )

    var camera = PerspectiveCamera(
        Angle(50.0, DEGREE),
        Float32(48) / Float32(36),
        Length(0.5, METER),
        Length(12.0, METER),
    )
    camera.place(Vector3(0, 0.8, 3.2), Vector3(0, 0, 0))

    var corners = prepared(renderer, scene, assets, meshes, camera)
    assert_true(len(corners) > 0, "the scene prepared no triangles")
    var lighting = Lighting(
        scene, camera.visible_layers(), camera_position(scene, camera)
    )
    var view = FogView(scene.fog)
    var target = RenderTarget(48, 36, BACKGROUND)
    rasterize_all(
        corners, target, SHADE_TEXTURE, assets.textures, lighting, 1, view
    )
    var cpu = target.resolve(1, ACES_FILMIC_TONE_MAPPING, 1.0)
    var gpu = render_triangles(
        corners,
        48,
        36,
        BACKGROUND,
        SHADE_TEXTURE,
        assets.textures,
        lighting,
        view,
        ACES_FILMIC_TONE_MAPPING,
        1.0,
    )
    var drawn = 48 * 36 - count_background(cpu, BACKGROUND)
    assert_true(drawn > 300, "the scene barely drew anything")
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)


def test_both_backends_refuse_a_shininess_they_cannot_reach() raises:
    if skipped_for_lack_of_a_gpu("both backends refuse a bad shininess"):
        return
    var renderer = GpuRenderer(8, 8)
    var target = RenderTarget(8, 8, BACKGROUND)
    var corners = phong_pair(FloatColor(1, 1, 1), -1.0)
    with assert_raises():
        renderer.draw(corners, BACKGROUND)
    with assert_raises():
        rasterize_all(corners, target)


# --- a blend that covers nothing, on both backends --------------------------


def sheet_over(z: Float32, alpha: Float32) -> List[RasterVertex]:
    """Return two blended triangles covering everything, at `alpha`.

    White, so a backend that lets an empty source-over contribute shows it
    at once.

    Args:
        z: Depth to put them at, in front of what they cover.
        alpha: Coverage, zero for a fragment that must change nothing.

    Returns:
        Six raster vertices, three per triangle.
    """
    var places: List[Tuple[Float32, Float32]] = [
        (Float32(0), Float32(0)),
        (Float32(40), Float32(0)),
        (Float32(0), Float32(40)),
        (Float32(40), Float32(0)),
        (Float32(40), Float32(40)),
        (Float32(0), Float32(40)),
    ]
    var corners = List[RasterVertex]()
    for place in places:
        corners.append(
            RasterVertex(
                place[0],
                place[1],
                z,
                1,
                FloatColor(1, 1, 1, alpha),
                blend=BLEND,
            )
        )
    return corners^


def test_both_backends_ignore_a_blend_that_covers_nothing() raises:
    # Source-over at alpha zero adds no color. It claims its depth, as
    # three.js writes it; `test_both_backends_claim_the_depth_of_a_blend_
    # that_covers_nothing` holds both backends to that.
    #
    # The surfaces underneath are `BASIC` rather than `NORMALS`: a blended
    # fragment may not share a tone-mapped frame with a data material at
    # all now, and that refusal is what puts the flag half of this rule out
    # of reach here. `RenderTarget.blend` is still held to it directly, in
    # `tests/test_target.mojo`.
    if skipped_for_lack_of_a_gpu("both backends ignore an empty blend"):
        return
    var covered = data_pair(BASIC)
    for here in sheet_over(0.05, 0.0):
        covered.append(here)
    var alone = RenderTarget(24, 18, BACKGROUND)
    rasterize_all(
        data_pair(BASIC),
        alone,
        SHADE_TEXTURE,
        TextureStore(),
        Lighting.uniform(),
    )
    var under = RenderTarget(24, 18, BACKGROUND)
    rasterize_all(
        covered, under, SHADE_TEXTURE, TextureStore(), Lighting.uniform()
    )
    var plain = alone.resolve(1, REINHARD_TONE_MAPPING, 1.0)
    var veiled = under.resolve(1, REINHARD_TONE_MAPPING, 1.0)
    assert_equal(count_mismatches(plain, veiled), 0)
    var gpu = render_triangles(
        covered,
        24,
        18,
        BACKGROUND,
        SHADE_TEXTURE,
        TextureStore(),
        Lighting.uniform(),
        FogView(no_fog()),
        REINHARD_TONE_MAPPING,
        1.0,
    )
    assert_equal(count_mismatches(plain, gpu, tolerance=1), 0)
    # A sheet that does cover something changes both, so the rule is about
    # the alpha and not about the sheet.
    var faint = data_pair(BASIC)
    for here in sheet_over(0.05, 0.5):
        faint.append(here)
    var mixed = render_triangles(
        faint,
        24,
        18,
        BACKGROUND,
        SHADE_TEXTURE,
        TextureStore(),
        Lighting.uniform(),
        FogView(no_fog()),
        REINHARD_TONE_MAPPING,
        1.0,
    )
    assert_true(count_mismatches(plain, mixed) > 50, "a real blend did nothing")
    # And over nothing at all it leaves the background, rather than writing
    # a transparent black where it found no contribution.
    var empty = RenderTarget(24, 18, BACKGROUND)
    rasterize_all(sheet_over(0.05, 0.0), empty, SHADE_TEXTURE)
    var clear = empty.resolve()
    var device = render_triangles(
        sheet_over(0.05, 0.0), 24, 18, BACKGROUND, SHADE_TEXTURE
    )
    assert_equal(count_mismatches(clear, device), 0)
    assert_equal(device.get_pixel(12, 12).r, BACKGROUND.r)
    assert_equal(device.get_pixel(12, 12).a, UInt8(255))
    # Its depth is claimed on both sides, as three.js writes it.
    assert_almost_equal(
        device.depth_at(12, 12), clear.depth_at(12, 12), atol=Float64(1e-5)
    )


# --- a highlight under a parallel projection, on both backends --------------


def test_both_backends_agree_on_a_parallel_view_highlight() raises:
    # A parallel projection sees every point of a flat sheet from one
    # direction, so the sheet reflects evenly. The kernel reads that
    # direction from the light buffer rather than working it out from the
    # camera's position, and must reach the same even highlight.
    if skipped_for_lack_of_a_gpu("both backends agree on a parallel highlight"):
        return
    var renderer = Renderer(32, 24)
    renderer.set_background(BACKGROUND)
    var assets = Assets()
    var sheet = assets.geometries.add(
        plane(Length(6.0, METER), Length(6.0, METER), 4, 4)
    )
    var shiny = assets.materials.add(
        phong_material(Color(0, 0, 0), NO_TEXTURE, Color(255, 255, 255), 30.0)
    )
    var scene = Scene()
    _ = scene.add(Object3D())
    var lamp = Object3D()
    lamp.set_position(0, 0, 5)
    var node = scene.add(lamp^)
    scene.add_light(directional_light(Color(255, 255, 255), node, 1.0))
    scene.update()
    var camera = centered(
        Length(6.0, METER),
        Float32(32) / Float32(24),
        Length(0.1, METER),
        Length(100.0, METER),
    )
    camera.place(Vector3(0, 0, 4), Vector3(0, 0, 0))
    var meshes = List[Mesh]()
    meshes.append(Mesh(sheet, shiny, NodeId(0)))
    var corners = prepared(renderer, scene, assets, meshes, camera)
    assert_true(len(corners) > 0, "the sheet prepared no triangles")
    var lighting = Lighting(
        scene,
        camera.visible_layers(),
        camera_position(scene, camera),
        toward_camera(scene, camera),
    )
    var target = RenderTarget(32, 24, BACKGROUND)
    rasterize_all(corners, target, SHADE_TEXTURE, assets.textures, lighting)
    var cpu = target.resolve()
    var gpu = render_triangles(
        corners, 32, 24, BACKGROUND, SHADE_TEXTURE, assets.textures, lighting
    )
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)
    # Even across the sheet on the device too, which is what says the
    # kernel read the direction rather than the camera's position.
    var middle = gpu.get_pixel(16, 12)
    assert_true(middle.r > 200, "the sheet caught no highlight")
    for y in range(4, 20):
        for x in range(6, 26):
            assert_true(
                _apart(gpu.get_pixel(x, y).r, middle.r) <= 1,
                "the device highlight is not even across a parallel view",
            )


# --- the whole phong path at once, through either kind of camera ------------


def a_masked_phong_frame[
    C: Camera
](camera: C, alpha_test: Float32) raises -> Int:
    """Draw an alpha-tested phong sheet through `camera` on both backends.

    A turned and tiled mask cuts the holes, a fog veils what survives and a
    curve compresses it. Asserts the two agree in color and in depth, and
    returns how many pixels a fragment claimed the depth of, so a caller
    can say the mask really cut something out.

    Args:
        camera: The camera to project through.
        alpha_test: The cutoff, or zero to keep every fragment.

    Returns:
        How many pixels the host claimed a depth for.

    Raises:
        Error: If the two backends disagree, or the sheet barely drew.
    """
    var renderer = Renderer(32, 24)
    renderer.set_background(BACKGROUND)
    var assets = Assets()
    var sheet = assets.geometries.add(
        plane(Length(4.0, METER), Length(4.0, METER), 6, 6)
    )
    var mask = checkerboard(
        16,
        4,
        Color(0, 255, 0),
        Color(0, 0, 0),
        REPEAT,
        NEAREST,
        LINEAR,
        False,
        IGNORED,
    )
    mask.repeat = Vector2(2, 1.5)
    mask.rotation = Angle(25.0, DEGREE)
    mask.center = Vector2(0.5, 0.5)
    mask.offset = Vector2(0.1, -0.2)
    var cut = assets.materials.add(
        Material(
            Color(200, 90, 60),
            kind=PHONG,
            alpha_map=assets.textures.add(mask^),
            alpha_test=alpha_test,
            specular=Color(255, 255, 255),
            shininess=40.0,
        )
    )
    var scene = Scene()
    var tilted = Object3D()
    tilted.set_euler(
        Angle(-25.0, DEGREE), Angle(15.0, DEGREE), Angle(0.0, DEGREE)
    )
    var node = scene.add(tilted^)
    light_the(scene)
    var bulb = Object3D()
    bulb.set_position(0.5, 1.0, 2.0)
    var bulb_node = scene.add(bulb^)
    scene.add_light(point_light(Color(255, 220, 180), bulb_node, 2.0))
    scene.fog = linear_fog(
        Color(160, 170, 190), Length(2.0, METER), Length(9.0, METER)
    )
    scene.update()
    var meshes = List[Mesh]()
    meshes.append(Mesh(sheet, cut, node))
    var corners = prepared(renderer, scene, assets, meshes, camera)
    assert_true(len(corners) > 0, "the sheet prepared no triangles")
    var lighting = Lighting(
        scene,
        camera.visible_layers(),
        camera_position(scene, camera),
        toward_camera(scene, camera),
    )
    var view = FogView(scene.fog)
    var target = RenderTarget(32, 24, BACKGROUND)
    rasterize_all(
        corners, target, SHADE_TEXTURE, assets.textures, lighting, 1, view
    )
    var cpu = target.resolve(1, AGX_TONE_MAPPING, 1.0)
    var gpu = render_triangles(
        corners,
        32,
        24,
        BACKGROUND,
        SHADE_TEXTURE,
        assets.textures,
        lighting,
        view,
        AGX_TONE_MAPPING,
        1.0,
    )
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)
    # The depth agrees everywhere too, which is what says the late write
    # for a cut fragment happened on both.
    var claimed = 0
    for y in range(24):
        for x in range(32):
            var theirs = cpu.depth_at(x, y)
            if theirs > 1.0e30:
                assert_true(
                    gpu.depth_at(x, y) > 1.0e30,
                    "the kernel claimed a depth the host cut away",
                )
            else:
                claimed += 1
                assert_almost_equal(
                    gpu.depth_at(x, y), theirs, atol=Float64(1e-5)
                )
    return claimed


def test_both_backends_agree_on_a_masked_phong_frame() raises:
    # Every part of this change at once -- the highlight, the alpha map,
    # the cutoff and the late depth write -- through a fog and a curve, and
    # through both kinds of camera, because the highlight asks the
    # projection which direction the camera lies in.
    if skipped_for_lack_of_a_gpu("both backends agree on a masked phong frame"):
        return
    var camera = PerspectiveCamera(
        Angle(50.0, DEGREE),
        Float32(32) / Float32(24),
        Length(0.5, METER),
        Length(12.0, METER),
    )
    camera.place(Vector3(0.6, 0.8, 3.4), Vector3(0, 0, 0))
    var cut = a_masked_phong_frame(camera, 0.5)
    var whole = a_masked_phong_frame(camera, 0.0)
    assert_true(cut > 50, "the masked sheet barely drew anything")
    assert_true(cut < whole, "the mask cut nothing out of the near view")
    # The same frame through a parallel projection.
    var flat = centered(
        Length(4.0, METER),
        Float32(32) / Float32(24),
        Length(0.1, METER),
        Length(12.0, METER),
    )
    flat.place(Vector3(0.6, 0.8, 3.4), Vector3(0, 0, 0))
    var parallel = a_masked_phong_frame(flat, 0.5)
    var full = a_masked_phong_frame(flat, 0.0)
    assert_true(parallel > 50, "the parallel sheet barely drew anything")
    assert_true(parallel < full, "the mask cut nothing out of the flat view")


# --- a toon material, both backends -----------------------------------------


def a_gpu_ramp(
    tones: List[UInt8],
    space: ColorSpace = LINEAR,
    alpha: Alpha = IGNORED,
) raises -> Texture:
    """Return a one-row gradient map whose red channel holds `tones`."""
    var pixels = List[UInt8]()
    for tone in tones:
        pixels.append(tone)
        pixels.append(255)
        pixels.append(0)
        pixels.append(255)
    return Texture(len(tones), 1, pixels^, REPEAT, NEAREST, space, False, alpha)


def toon_pair(gradient_map: TextureId = NO_TEXTURE) -> List[RasterVertex]:
    """Return `overlapping_pair` as toon surfaces, each corner facing a
    different way so the ramp is really swept across the triangles."""
    var normals: List[Vector3] = [
        Vector3(0, 0, 1),
        Vector3(0.9, 0, 0.4),
        Vector3(0, 0.9, -0.4),
        Vector3(-0.8, 0.2, 0.5),
        Vector3(0.3, -0.9, 0.1),
        Vector3(0, 0, -1),
    ]
    var corners = List[RasterVertex]()
    var base = overlapping_pair()
    for index in range(len(base)):
        var here = base[index]
        corners.append(
            RasterVertex(
                here.x,
                here.y,
                here.z,
                here.inv_w,
                here.color,
                here.u,
                here.v,
                here.texture,
                here.blend,
                normals[index],
                Vector3(Float32(index) * 0.2 - 0.5, Float32(index) * 0.1, 0.0),
                TOON,
                here.emissive,
                here.emissive_map,
                here.view_depth,
                NO_TEXTURE,
                0,
                FloatColor(0, 0, 0),
                0,
                gradient_map,
            )
        )
    return corners^


def test_both_backends_agree_on_the_fallback_toon_ramp() raises:
    # No gradient map, so both step through three.js's two tones from the
    # same shared function. The kernel must reach the same pixels.
    if skipped_for_lack_of_a_gpu("both backends agree on the toon fallback"):
        return
    var lighting = phong_lighting()
    var corners = toon_pair()
    var target = RenderTarget(24, 18, BACKGROUND)
    rasterize_all(corners, target, SHADE_LIT, TextureStore(), lighting)
    var cpu = target.resolve()
    var gpu = render_triangles(
        corners, 24, 18, BACKGROUND, SHADE_LIT, TextureStore(), lighting
    )
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)
    # And the ramp really stepped: the same surfaces as lambert ones differ.
    var plain = List[RasterVertex]()
    for here in toon_pair():
        plain.append(of_kind(here, LAMBERT, here.normal))
    var faded = render_triangles(
        plain, 24, 18, BACKGROUND, SHADE_LIT, TextureStore(), lighting
    )
    assert_true(count_mismatches(gpu, faded) > 50, "the ramp changed nothing")


def test_both_backends_read_the_same_tone_off_a_gradient_map() raises:
    # The host reads texel (x, 0) of the map and the kernel reads the same
    # byte of the same row, so a ramp of three tones cannot step at one
    # coordinate on one side and another on the other.
    if skipped_for_lack_of_a_gpu("both backends read the same toon ramp"):
        return
    var textures = TextureStore()
    var tones: List[UInt8] = [0, 96, 176, 255]
    var ramp = textures.add(a_gpu_ramp(tones))
    var lighting = phong_lighting()
    var corners = toon_pair(ramp)
    var target = RenderTarget(24, 18, BACKGROUND)
    rasterize_all(corners, target, SHADE_LIT, textures, lighting)
    var cpu = target.resolve()
    var renderer = GpuRenderer(24, 18)
    renderer.set_textures(textures)
    renderer.draw(corners, BACKGROUND, SHADE_LIT, lighting)
    var gpu = renderer.read_back()
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)
    # And the map really replaced the fallback: the same surfaces without
    # it differ, and reach no black.
    var fallback = render_triangles(
        toon_pair(), 24, 18, BACKGROUND, SHADE_LIT, TextureStore(), lighting
    )
    assert_true(
        count_mismatches(gpu, fallback) > 50, "the gradient map did nothing"
    )


def test_the_gpu_refuses_a_gradient_map_it_cannot_sample() raises:
    # The same three refusals the host makes before its first fragment,
    # made here before the launch, plus the one only the device can make.
    if skipped_for_lack_of_a_gpu("the gpu refuses a bad gradient map"):
        return
    var tones: List[UInt8] = [0, 255]
    var textures = TextureStore()
    var good = textures.add(a_gpu_ramp(tones))
    var colored = textures.add(a_gpu_ramp(tones, SRGB, IGNORED))
    var weighted = textures.add(a_gpu_ramp(tones, LINEAR, COVERAGE))
    var empty = textures.add(Texture())
    var renderer = GpuRenderer(16, 12)
    renderer.set_textures(textures)
    var target = RenderTarget(16, 12, BACKGROUND)
    for slot in [colored, weighted, empty]:
        with assert_raises():
            renderer.draw(toon_pair(slot), BACKGROUND, SHADE_LIT)
        with assert_raises():
            rasterize_all(toon_pair(slot), target, SHADE_LIT, textures)
    # A ramp stored as data draws on both, which is what makes the three
    # above about the storage.
    renderer.draw(toon_pair(good), BACKGROUND, SHADE_LIT)
    rasterize_all(toon_pair(good), target, SHADE_LIT, textures)
    # A ramp that was never uploaded is refused rather than read off the
    # end of the descriptor table.
    with assert_raises():
        renderer.draw(toon_pair(TextureId(9)), BACKGROUND, SHADE_LIT)


def test_both_backends_agree_on_a_prepared_toon_scene() raises:
    # A whole frame: a lit floor, a toon sphere on the fallback and a toon
    # box on a ramp of its own, through a fog and a curve.
    if skipped_for_lack_of_a_gpu("both backends agree on a toon scene"):
        return
    var renderer = Renderer(48, 36)
    renderer.set_background(BACKGROUND)
    var assets = Assets()
    var floor = assets.geometries.add(
        plane(Length(12.0, METER), Length(12.0, METER), 4, 4)
    )
    var ball = assets.geometries.add(sphere(Length(0.7, METER), 16, 12))
    var box = assets.geometries.add(cube(Length(1.0, METER)))
    var tones: List[UInt8] = [0, 80, 160, 255]
    var ramp = assets.textures.add(a_gpu_ramp(tones))

    var scene = Scene()
    var ground = Object3D()
    ground.set_position(0, -1.0, 0)
    ground.set_euler(
        Angle(-90.0, DEGREE), Angle(0.0, DEGREE), Angle(0.0, DEGREE)
    )
    var ground_node = scene.add(ground^)
    var left = Object3D()
    left.set_position(-1.0, 0, 0)
    var left_node = scene.add(left^)
    var right = Object3D()
    right.set_position(1.0, 0, -0.4)
    right.set_euler(
        Angle(20.0, DEGREE), Angle(35.0, DEGREE), Angle(0.0, DEGREE)
    )
    var right_node = scene.add(right^)
    light_the(scene)
    var bulb = Object3D()
    bulb.set_position(0.5, 1.2, 1.5)
    var bulb_node = scene.add(bulb^)
    scene.add_light(point_light(Color(255, 220, 180), bulb_node, 2.0))
    scene.fog = linear_fog(
        Color(160, 170, 190), Length(3.0, METER), Length(12.0, METER)
    )
    scene.update()

    var meshes = List[Mesh]()
    meshes.append(
        Mesh(
            floor,
            assets.materials.add(Material(Color(200, 200, 200))),
            ground_node,
        )
    )
    meshes.append(
        Mesh(
            ball,
            assets.materials.add(toon_material(Color(200, 60, 60))),
            left_node,
        )
    )
    meshes.append(
        Mesh(
            box,
            assets.materials.add(
                toon_material(Color(60, 120, 200), NO_TEXTURE, ramp)
            ),
            right_node,
        )
    )

    var camera = PerspectiveCamera(
        Angle(50.0, DEGREE),
        Float32(48) / Float32(36),
        Length(0.5, METER),
        Length(12.0, METER),
    )
    camera.place(Vector3(0, 0.8, 3.2), Vector3(0, 0, 0))

    var corners = prepared(renderer, scene, assets, meshes, camera)
    assert_true(len(corners) > 0, "the scene prepared no triangles")
    var lighting = Lighting(
        scene, camera.visible_layers(), camera_position(scene, camera)
    )
    var view = FogView(scene.fog)
    var target = RenderTarget(48, 36, BACKGROUND)
    rasterize_all(
        corners, target, SHADE_TEXTURE, assets.textures, lighting, 1, view
    )
    var cpu = target.resolve(1, ACES_FILMIC_TONE_MAPPING, 1.0)
    var gpu = render_triangles(
        corners,
        48,
        36,
        BACKGROUND,
        SHADE_TEXTURE,
        assets.textures,
        lighting,
        view,
        ACES_FILMIC_TONE_MAPPING,
        1.0,
    )
    var drawn = 48 * 36 - count_background(cpu, BACKGROUND)
    assert_true(drawn > 300, "the scene barely drew anything")
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)


# --- morph targets, both backends -------------------------------------------


def _check_morphed_mesh(transform_normals: Bool) raises:
    # A morph target moves vertices in `Renderer.prepare`, which is the one
    # place both backends read from, so the two are drawing the same
    # triangles by construction. This is what says so: the same scene worn
    # at a weight that is neither nothing nor everything, through both.
    if skipped_for_lack_of_a_gpu("both backends agree on a morphed mesh"):
        return
    var renderer = Renderer(48, 36)
    renderer.set_background(BACKGROUND)
    var assets = Assets()

    var shape = cube(Length(1.0, METER))
    ref positions = shape.attribute_view(String(POSITION))
    var stretched = List[Float32]()
    for vertex in range(positions.count()):
        var point = positions.vector3(vertex)
        # A target that pulls the box out along x and up along y, so the
        # silhouette and the shading both change rather than just the size.
        stretched.append(point.x * 1.8)
        stretched.append(point.y + 0.4)
        stretched.append(point.z)
    if transform_normals:
        var normals = shape.clone_attribute(NORMAL)
        for vertex in range(normals.count()):
            normals.set_component(vertex, 0, normals.component(vertex, 0) + 0.5)
        var original = normals.packed()
        shape.add_morph_target(BufferAttribute(stretched^, 3), normals^)
        shape.apply_matrix4(Matrix4())
        assert_equal(shape.morph_normals[0].packed(), original)
        shape.apply_matrix4(scaling(1.2, 0.8, 1.1))
    else:
        shape.add_morph_target(BufferAttribute(stretched^, 3))
    var box = assets.geometries.add(shape^)

    var scene = Scene()
    var node = Object3D()
    node.set_euler(Angle(20.0, DEGREE), Angle(35.0, DEGREE), Angle(0.0, DEGREE))
    var placed = scene.add(node^)
    var lamp = Object3D()
    lamp.set_position(2, 3, 4)
    var lamp_node = scene.add(lamp^)
    scene.add_light(ambient_light(Color(60, 60, 60)))
    scene.add_light(directional_light(Color(220, 220, 220), lamp_node))
    scene.update()

    var meshes = List[Mesh]()
    var worn = Mesh(
        box, assets.materials.add(Material(Color(200, 120, 60))), placed
    )
    worn.set_morph_influence(0, 0.65)
    meshes.append(worn)

    var camera = PerspectiveCamera(
        Angle(50.0, DEGREE),
        Float32(48) / Float32(36),
        Length(0.5, METER),
        Length(12.0, METER),
    )
    camera.place(Vector3(0, 0.6, 3.4), Vector3(0, 0, 0))

    var corners = prepared(renderer, scene, assets, meshes, camera)
    assert_true(len(corners) > 0, "the morphed scene prepared no triangles")
    var lighting = Lighting(
        scene, camera.visible_layers(), camera_position(scene, camera)
    )
    var view = FogView(scene.fog)
    var target = RenderTarget(48, 36, BACKGROUND)
    rasterize_all(
        corners, target, SHADE_LIT, assets.textures, lighting, 1, view
    )
    var cpu = target.resolve(1, NO_TONE_MAPPING, 1.0)
    var gpu = render_triangles(
        corners,
        48,
        36,
        BACKGROUND,
        SHADE_LIT,
        assets.textures,
        lighting,
        view,
        NO_TONE_MAPPING,
        1.0,
    )
    var drawn = 48 * 36 - count_background(cpu, BACKGROUND)
    assert_true(drawn > 200, "the morphed box barely drew anything")
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)


def test_both_backends_agree_on_a_morphed_mesh() raises:
    _check_morphed_mesh(False)


def test_both_backends_agree_on_transformed_morph_normals() raises:
    _check_morphed_mesh(True)


def test_both_backends_agree_on_many_color_morphs() raises:
    # Twelve targets, past the eight this port once held, each moving the
    # box a little and turning its vertex colors toward one hue. The
    # colors are morphed in `prepare` too, so both backends read them.
    if skipped_for_lack_of_a_gpu("both backends agree on many color morphs"):
        return
    var renderer = Renderer(48, 36)
    renderer.set_background(BACKGROUND)
    var assets = Assets()

    var shape = cube(Length(1.0, METER))
    ref positions = shape.attribute_view(String(POSITION))
    var count = positions.count()
    var gray = List[Float32](length=count * 3, fill=0.5)
    shape.set_attribute(String(COLOR), BufferAttribute(gray^, 3))
    var tints = List[BufferAttribute]()
    for target in range(12):
        var moved = List[Float32]()
        var hue = List[Float32]()
        for vertex in range(count):
            var point = shape.attribute_view(String(POSITION)).vector3(vertex)
            moved.append(point.x * (1 + 0.05 * Float32(target)))
            moved.append(point.y)
            moved.append(point.z)
            hue.append(Float32(1) if target % 3 == 0 else Float32(0))
            hue.append(Float32(1) if target % 3 == 1 else Float32(0))
            hue.append(Float32(1) if target % 3 == 2 else Float32(0))
        shape.add_morph_target(BufferAttribute(moved^, 3))
        tints.append(BufferAttribute(hue^, 3))
    shape.set_morph_colors(tints^)
    var box = assets.geometries.add(shape^)

    var scene = Scene()
    var node = Object3D()
    node.set_euler(Angle(20.0, DEGREE), Angle(35.0, DEGREE), Angle(0.0, DEGREE))
    var placed = scene.add(node^)
    var lamp = Object3D()
    lamp.set_position(2, 3, 4)
    var lamp_node = scene.add(lamp^)
    scene.add_light(ambient_light(Color(60, 60, 60)))
    scene.add_light(directional_light(Color(220, 220, 220), lamp_node))
    scene.update()

    var meshes = List[Mesh]()
    var worn = Mesh(
        box,
        assets.materials.add(
            Material(Color(255, 255, 255), vertex_colors=True)
        ),
        placed,
    )
    for target in range(12):
        worn.set_morph_influence(target, 0.06)
    meshes.append(worn)

    var camera = PerspectiveCamera(
        Angle(50.0, DEGREE),
        Float32(48) / Float32(36),
        Length(0.5, METER),
        Length(12.0, METER),
    )
    camera.place(Vector3(0, 0.6, 3.4), Vector3(0, 0, 0))

    var corners = prepared(renderer, scene, assets, meshes, camera)
    assert_true(len(corners) > 0, "the morphed scene prepared no triangles")
    var lighting = Lighting(
        scene, camera.visible_layers(), camera_position(scene, camera)
    )
    var view = FogView(scene.fog)
    var target = RenderTarget(48, 36, BACKGROUND)
    rasterize_all(
        corners, target, SHADE_LIT, assets.textures, lighting, 1, view
    )
    var cpu = target.resolve(1, NO_TONE_MAPPING, 1.0)
    var gpu = render_triangles(
        corners,
        48,
        36,
        BACKGROUND,
        SHADE_LIT,
        assets.textures,
        lighting,
        view,
        NO_TONE_MAPPING,
        1.0,
    )
    var drawn = 48 * 36 - count_background(cpu, BACKGROUND)
    assert_true(drawn > 200, "the color-morphed box barely drew anything")
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)


# --- skinning, both backends ------------------------------------------------


def test_both_backends_agree_on_a_posed_rig() raises:
    # Skinning happens in `prepare`, which both backends read from, so
    # neither rasterizer knows a bone exists. This says so: a two-bone rig
    # with the far bone turned, drawn through both.
    if skipped_for_lack_of_a_gpu("both backends agree on a posed rig"):
        return
    var renderer = Renderer(48, 36)
    renderer.set_background(BACKGROUND)
    var assets = Assets()

    # A tall box, split top and bottom between two bones so the turn bends
    # it rather than carrying it whole.
    var shape = cube(Length(1.2, METER))
    ref points = shape.attribute_view(String(POSITION))
    var named = List[Float32]()
    var shares = List[Float32]()
    for vertex in range(points.count()):
        var point = points.vector3(vertex)
        named.append(0)
        named.append(1)
        named.append(0)
        named.append(0)
        # Everything above the middle leans on the second bone.
        var upper = Float32(0.5) + point.y / Float32(1.2)
        if upper < 0:
            upper = 0
        if upper > 1:
            upper = 1
        shares.append(1 - upper)
        shares.append(upper)
        shares.append(0)
        shares.append(0)
    shape.set_attribute(String(SKIN_INDEX), BufferAttribute(named^, 4))
    shape.set_attribute(String(SKIN_WEIGHT), BufferAttribute(shares^, 4))
    var box = assets.geometries.add(shape^)

    var scene = Scene()
    var body = Object3D()
    var body_node = scene.add(body^)
    var root = Object3D()
    root.set_position(0, -0.5, 0)
    var root_node = scene.add(root^)
    var tip = Object3D()
    tip.set_position(0, 0.5, 0)
    var tip_node = scene.add(tip^)
    var lamp = Object3D()
    lamp.set_position(2, 3, 4)
    var lamp_node = scene.add(lamp^)
    scene.add_light(ambient_light(Color(60, 60, 60)))
    scene.add_light(directional_light(Color(220, 220, 220), lamp_node))
    scene.update()

    var bones: List[NodeId] = [root_node, tip_node]
    var placed = List[Matrix4]()
    for index in range(len(bones)):
        placed.append(scene.world_matrix(bones[index]))
    var skeleton = bind_skeleton(bones, placed)
    scene.add_skinned_mesh(
        SkinnedMesh(
            box,
            assets.materials.add(Material(Color(200, 120, 60))),
            body_node,
            skeleton^,
        )
    )
    # Bend the top bone over, which is what the upper vertices follow.
    scene.node(tip_node).set_euler(
        Angle(0.0, DEGREE), Angle(0.0, DEGREE), Angle(40.0, DEGREE)
    )
    scene.update()

    var camera = PerspectiveCamera(
        Angle(50.0, DEGREE),
        Float32(48) / Float32(36),
        Length(0.5, METER),
        Length(12.0, METER),
    )
    # Off the axis, so several faces of the box show and the bend is
    # visible rather than edge on.
    camera.place(Vector3(1.8, 1.1, 2.4), Vector3(0, 0, 0))

    var corners = renderer.prepare(scene, assets, camera)
    assert_true(len(corners) > 0, "the rig prepared no triangles")
    var lighting = Lighting(
        scene, camera.visible_layers(), camera_position(scene, camera)
    )
    var view = FogView(scene.fog)
    var target = RenderTarget(48, 36, BACKGROUND)
    rasterize_all(
        corners, target, SHADE_LIT, assets.textures, lighting, 1, view
    )
    var cpu = target.resolve(1, NO_TONE_MAPPING, 1.0)
    var gpu = render_triangles(
        corners,
        48,
        36,
        BACKGROUND,
        SHADE_LIT,
        assets.textures,
        lighting,
        view,
        NO_TONE_MAPPING,
        1.0,
    )
    var drawn = 48 * 36 - count_background(cpu, BACKGROUND)
    assert_true(drawn > 300, "the rig barely drew anything")
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)


# --- points, both backends --------------------------------------------------


def a_point(
    x: Float32,
    y: Float32,
    size: Float32,
    z: Float32,
    color: Color,
    blend: Blending = OPAQUE,
    texture: TextureId = NO_TEXTURE,
    alpha_map: TextureId = NO_TEXTURE,
    alpha_test: Float32 = 0,
    depth: Float32 = 0,
) raises -> RasterVertex:
    """Return one point, unlit as a point must be."""
    return RasterVertex(
        x,
        y,
        z,
        1,
        FloatColor(srgb=color),
        0,
        0,
        texture,
        blend,
        kind=BASIC,
        view_depth=depth,
        alpha_map=alpha_map,
        alpha_test=alpha_test,
        point_size=size,
    )


def test_both_backends_draw_the_same_squares() raises:
    # The rule lives in `render.pointrule` and the two loops are shaped
    # differently: the host walks the square, the kernel asks each pixel
    # whether the point covers it. This is what says they agree.
    if skipped_for_lack_of_a_gpu("both backends draw the same squares"):
        return
    # Centered on pixel centers and on pixel corners, whole and fractional
    # sizes, one hanging off each edge, two overlapping at different
    # depths, and a blended one over an opaque one.
    var points: List[RasterVertex] = [
        a_point(4.5, 4.5, 3, 0.5, Color(255, 255, 255)),
        a_point(12.0, 6.0, 2, 0.5, Color(255, 0, 0)),
        a_point(20.3, 9.7, 3.7, 0.5, Color(0, 255, 0)),
        a_point(30.25, 12.5, 0.5, 0.5, Color(0, 0, 255)),
        a_point(40.5, 20.5, 1, 0.5, Color(255, 255, 0)),
        a_point(0.5, 30.5, 5, 0.5, Color(0, 255, 255)),
        a_point(47.5, 33.5, 5, 0.5, Color(255, 0, 255)),
        a_point(24.5, 24.5, 7, 0.6, Color(200, 200, 200)),
        a_point(26.5, 26.5, 7, 0.4, Color(90, 90, 200)),
        a_point(10.5, 26.5, 6, 0.3, Color(255, 128, 0, 128), BLEND),
        a_point(10.5, 26.5, 4, 0.5, Color(0, 128, 255)),
    ]
    var empty = List[RasterVertex]()
    var target = RenderTarget(48, 36, BACKGROUND)
    rasterize_points_all(points, target)
    var cpu = target.resolve(1, NO_TONE_MAPPING, 1.0)
    var gpu = render_triangles(
        empty,
        48,
        36,
        BACKGROUND,
        SHADE_LIT,
        TextureStore(),
        Lighting.uniform(),
        FogView.none(),
        NO_TONE_MAPPING,
        1.0,
        empty,
        List[Draw](),
        None,
        points,
    )
    var drawn = 48 * 36 - count_background(cpu, BACKGROUND)
    assert_true(drawn > 100, "the points barely drew anything")
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)
    for y in range(36):
        for x in range(48):
            assert_equal(cpu.depth_at(x, y), gpu.depth_at(x, y))


def test_both_backends_map_and_cut_and_fog_a_point_alike() raises:
    # A mipmapped map read at the level the size chooses, an alpha map
    # thinning and a test cutting, the fog by the point's own depth, and
    # the uv view of the point's coordinate: everything a point's pixel
    # goes through on the host, done by the device from the same lanes.
    if skipped_for_lack_of_a_gpu("both backends map a point alike"):
        return
    var textures = TextureStore()
    var board = textures.add(
        checkerboard(
            32, 4, Color(240, 200, 120), Color(30, 60, 120), REPEAT, BILINEAR
        )
    )
    var sharp = textures.add(
        checkerboard(
            8,
            2,
            Color(255, 255, 255),
            Color(0, 0, 0),
            REPEAT,
            NEAREST,
            SRGB,
            False,
        )
    )
    var thin_pixels = List[UInt8]()
    for texel in range(4):
        thin_pixels.append(0)
        thin_pixels.append(UInt8(40 + texel * 60))
        thin_pixels.append(255)
        thin_pixels.append(255)
    var thin = textures.add(
        Texture(2, 2, thin_pixels^, REPEAT, NEAREST, LINEAR, False, IGNORED)
    )
    var points: List[RasterVertex] = [
        a_point(8.5, 8.5, 12, 0.5, Color(255, 255, 255), texture=board),
        a_point(24.5, 8.5, 5, 0.5, Color(255, 255, 255), texture=board),
        a_point(40.5, 8.5, 9, 0.5, Color(255, 255, 255), texture=sharp),
        a_point(
            8.5,
            26.5,
            10,
            0.5,
            Color(255, 255, 255, 200),
            BLEND,
            texture=board,
            alpha_map=thin,
        ),
        a_point(
            24.5,
            26.5,
            10,
            0.5,
            Color(255, 255, 255),
            alpha_map=thin,
            alpha_test=0.5,
        ),
        a_point(
            40.5, 26.5, 10, 0.5, Color(255, 255, 255), texture=sharp, depth=6
        ),
    ]
    var fog = FogView(
        linear_fog(Color(160, 170, 190), Length(2.0, METER), Length(9.0, METER))
    )
    for mode in [SHADE_TEXTURE, SHADE_LIT, SHADE_UV]:
        var target = RenderTarget(48, 36, BACKGROUND)
        rasterize_points_all(points, target, mode, textures, 1, fog)
        var cpu = target.resolve(1, NO_TONE_MAPPING, 1.0)
        var gpu = render_triangles(
            List[RasterVertex](),
            48,
            36,
            BACKGROUND,
            mode,
            textures,
            Lighting.uniform(),
            fog,
            NO_TONE_MAPPING,
            1.0,
            List[RasterVertex](),
            List[Draw](),
            None,
            points,
        )
        var drawn = 48 * 36 - count_background(cpu, BACKGROUND)
        assert_true(drawn > 100, "the points barely drew anything")
        assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)
        for y in range(36):
            for x in range(48):
                assert_equal(cpu.depth_at(x, y), gpu.depth_at(x, y))
    # A checked point: the level the map is read at has to differ between
    # the big point and the small one, or the mip lane was not exercised.
    var target = RenderTarget(48, 36, BACKGROUND)
    rasterize_points_all(points, target, SHADE_TEXTURE, textures)
    # Read at a quarter of the way across and up each point: the middle
    # of one square at the level the big point reads, and a mix of two
    # at the level the small one reads.
    var big = target.shown(5, 11)
    var small = target.shown(23, 9)
    assert_true(
        _apart(big.r, small.r) > 8 or _apart(big.b, small.b) > 8,
        "the two sizes read one level",
    )


def test_both_backends_draw_wide_lines_in_a_scene() raises:
    # Wide lines through the whole pipeline: a path in pixels with round
    # caps and vertex colors, dashed sticks in world units that blend over
    # a lit box, and a stick cut by the near plane, under a fog and a curve.
    # Both backends fill the same triangles, so they agree by construction;
    # this proves the triangles are ordinary ones.
    if skipped_for_lack_of_a_gpu("both backends draw wide lines"):
        return
    var renderer = Renderer(48, 36)
    renderer.set_background(BACKGROUND)
    renderer.set_tone_mapping(ACES_FILMIC_TONE_MAPPING, 0.9)
    var assets = Assets()
    var box = assets.geometries.add(cube(Length(0.8, METER)))
    var path_points = List[Vector3]()
    var path_colors = List[FloatColor]()
    for index in range(9):
        var share = Float32(index) / 8
        path_points.append(
            Vector3(1.8 * share - 0.9, 0.6 * sin(share * 7), 0.4 - share)
        )
        path_colors.append(FloatColor(1.0 - share, 0.4, share))
    var path = assets.geometries.add(line_geometry(path_points, path_colors))
    var stick_points: List[Vector3] = [
        Vector3(-1.2, -0.7, 0.8),
        Vector3(1.1, 0.8, -1.0),
        Vector3(-0.8, 0.9, 0.2),
        Vector3(0.9, -0.9, 0.5),
        Vector3(0.2, -0.3, 3.2),
        Vector3(0.3, 0.2, -0.5),
    ]
    var sticks = assets.geometries.add(line_segments_geometry(stick_points))
    var orange = assets.materials.add(Material(Color(255, 140, 40)))
    var ribbon = assets.materials.add(
        line_material(
            Color(255, 255, 255),
            LineWidth(pixels=3.5),
            vertex_colors=True,
        )
    )
    var dashes = assets.materials.add(
        line_material(
            Color(120, 220, 255),
            LineWidth(world=Length(0.08, METER)),
            dash_size=Length(0.3, METER),
            gap_size=Length(0.15, METER),
            dash_offset=Length(0.05, METER),
            opacity=0.7,
            transparent=True,
        )
    )
    var scene = Scene()
    var block = Object3D()
    block.set_euler(
        Angle(25.0, DEGREE), Angle(35.0, DEGREE), Angle(0.0, DEGREE)
    )
    var block_node = scene.add(block^)
    var line_node = scene.add(Object3D())
    var sun = Object3D()
    sun.set_position(0.4, 0.8, 0.5)
    var sun_node = scene.add(sun^)
    scene.add_light(directional_light(Color(255, 255, 255), sun_node, 0.8))
    scene.add_light(ambient_light(Color(255, 255, 255), 0.2))
    scene.fog = linear_fog(
        Color(160, 170, 190), Length(2.0, METER), Length(9.0, METER)
    )
    scene.update()
    scene.add_mesh(Mesh(box, orange, block_node))
    scene.add_wide_line(Line2(path, ribbon, line_node))
    scene.add_wide_line(LineSegments2(sticks, dashes, line_node))
    var camera = PerspectiveCamera(
        Angle(50.0, DEGREE),
        Float32(48) / Float32(36),
        Length(0.1, METER),
        Length(100.0, METER),
    )
    camera.place(Vector3(0, 0.3, 3.2), Vector3(0, 0, 0))
    var cpu = renderer.render(scene, assets, camera)
    var frame = renderer.prepare_frame(scene, assets, camera)
    var device = GpuRenderer(48, 36)
    device.set_textures(assets.textures)
    device.draw(
        frame.whole_corners(),
        BACKGROUND,
        SHADE_TEXTURE,
        Lighting(scene, eye=camera_position(scene, camera)),
        FogView(scene.fog),
        ACES_FILMIC_TONE_MAPPING,
        0.9,
        frame.segments,
        frame.draws,
        None,
        frame.points,
    )
    var gpu = device.read_back()
    var drawn = 48 * 36 - count_background(cpu, BACKGROUND)
    assert_true(drawn > 300, "the scene barely drew anything")
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)
    for y in range(36):
        for x in range(48):
            var theirs = cpu.depth_at(x, y)
            var ours = gpu.depth_at(x, y)
            if theirs == inf[DType.float32]():
                assert_equal(ours, theirs)
            else:
                assert_almost_equal(ours, theirs, atol=Float64(1e-5))


def test_both_backends_draw_points_and_sprites_in_a_scene() raises:
    # Points and sprites through the whole pipeline: attenuated sizes, a
    # sprite turned and held to its image size, a translucent sprite over
    # a lit box, opaque points behind the box and blended ones in front,
    # in the frame's one order, under a fog and a curve.
    if skipped_for_lack_of_a_gpu("both backends draw points and sprites"):
        return
    var renderer = Renderer(48, 36)
    renderer.set_background(BACKGROUND)
    renderer.set_tone_mapping(ACES_FILMIC_TONE_MAPPING, 0.9)
    var assets = Assets()
    var box = assets.geometries.add(cube(Length(1.0, METER)))
    var cloud = BufferGeometry()
    var numbers = List[Float32]()
    for index in range(40):
        var share = Float32(index) / 40
        numbers.append(1.6 * share - 0.8)
        numbers.append(0.7 * sin(share * 12))
        numbers.append(-1.5 + 3 * cos(share * 7))
    cloud.set_attribute(String(POSITION), BufferAttribute(numbers^, 3))
    var dots = assets.geometries.add(cloud^)
    var board = assets.textures.add(
        checkerboard(16, 4, Color(255, 240, 200), Color(60, 40, 120))
    )
    var orange = assets.materials.add(Material(Color(255, 140, 40)))
    var solid_dots = assets.materials.add(
        points_material(Color(120, 255, 160), size=PointSize(3.0))
    )
    var glass_dots = assets.materials.add(
        points_material(
            Color(255, 80, 80),
            size=PointSize(2.5),
            size_attenuation=False,
            opacity=0.6,
            transparent=True,
        )
    )
    var badge = assets.materials.add(
        sprite_material(
            Color(255, 255, 255),
            map=board,
            rotation=Angle(20.0, DEGREE),
            opacity=0.7,
        )
    )
    var pinned = assets.materials.add(
        sprite_material(Color(90, 190, 255), size_attenuation=False)
    )
    var scene = Scene()
    var block = Object3D()
    block.set_euler(
        Angle(25.0, DEGREE), Angle(35.0, DEGREE), Angle(0.0, DEGREE)
    )
    var block_node = scene.add(block^)
    var cloud_node = scene.add(Object3D())
    var label = Object3D()
    label.set_position(0.4, 0.5, 0.9)
    label.set_scale(0.8, 0.6, 1.0)
    var label_node = scene.add(label^)
    var pin = Object3D()
    pin.set_position(-0.9, -0.4, -2.0)
    pin.set_scale(0.3, 0.3, 1.0)
    var pin_node = scene.add(pin^)
    var sun = Object3D()
    sun.set_position(0.4, 0.8, 0.5)
    var sun_node = scene.add(sun^)
    scene.add_light(directional_light(Color(255, 255, 255), sun_node, 0.8))
    scene.add_light(ambient_light(Color(255, 255, 255), 0.2))
    scene.fog = linear_fog(
        Color(160, 170, 190), Length(2.0, METER), Length(9.0, METER)
    )
    scene.update()
    scene.add_mesh(Mesh(box, orange, block_node))
    scene.add_points(Points(dots, solid_dots, cloud_node))
    scene.add_points(Points(dots, glass_dots, label_node))
    scene.add_sprite(Sprite(badge, label_node))
    scene.add_sprite(Sprite(pinned, pin_node))
    var camera = PerspectiveCamera(
        Angle(50.0, DEGREE),
        Float32(48) / Float32(36),
        Length(0.1, METER),
        Length(100.0, METER),
    )
    camera.place(Vector3(0, 0.6, 3.4), Vector3(0, 0, 0))
    var cpu = renderer.render(scene, assets, camera)
    var frame = renderer.prepare_frame(scene, assets, camera)
    assert_true(len(frame.points) > 20, "the points were culled away")
    var saw_points = False
    for index in range(len(frame.draws)):
        if frame.draws[index].kind == DRAW_POINTS:
            saw_points = True
    assert_true(saw_points, "the frame holds no points")
    var device = GpuRenderer(48, 36)
    device.set_textures(assets.textures)
    device.draw(
        frame.whole_corners(),
        BACKGROUND,
        SHADE_TEXTURE,
        Lighting(scene, eye=camera_position(scene, camera)),
        FogView(scene.fog),
        ACES_FILMIC_TONE_MAPPING,
        0.9,
        frame.segments,
        frame.draws,
        None,
        frame.points,
    )
    var gpu = device.read_back()
    var drawn = 48 * 36 - count_background(cpu, BACKGROUND)
    assert_true(drawn > 300, "the scene barely drew anything")
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)
    for y in range(36):
        for x in range(48):
            var theirs = cpu.depth_at(x, y)
            var ours = gpu.depth_at(x, y)
            if theirs == inf[DType.float32]():
                assert_equal(ours, theirs)
            else:
                assert_almost_equal(ours, theirs, atol=Float64(1e-5))
    # And a point naming a map that was never uploaded is refused before
    # the launch, as a triangle's is.
    var stray = List[RasterVertex]()
    stray.append(
        a_point(4.5, 4.5, 3, 0.5, Color(255, 0, 0), texture=TextureId(9))
    )
    with assert_raises(contains="has not been uploaded"):
        device.draw(
            frame.whole_corners(),
            BACKGROUND,
            SHADE_TEXTURE,
            Lighting(scene),
            FogView(scene.fog),
            NO_TONE_MAPPING,
            1.0,
            frame.segments,
            List[Draw](),
            None,
            stray,
        )
    # A point whose alpha map is not stored as data is refused too, under
    # the mode that would open it.
    var pixels: List[UInt8] = [0, 128, 255, 255]
    var wrong = assets.textures.add(
        Texture(1, 1, pixels^, REPEAT, NEAREST, SRGB, False, COVERAGE)
    )
    device.set_textures(assets.textures)
    var masked = List[RasterVertex]()
    masked.append(a_point(4.5, 4.5, 3, 0.5, Color(255, 0, 0), alpha_map=wrong))
    with assert_raises(contains="holds data"):
        device.draw(
            frame.whole_corners(),
            BACKGROUND,
            SHADE_TEXTURE,
            Lighting(scene),
            FogView(scene.fog),
            NO_TONE_MAPPING,
            1.0,
            frame.segments,
            List[Draw](),
            None,
            masked,
        )
    var ignored = List[UInt8]()
    for _ in range(4):
        ignored.append(128)
    var not_ignoring = assets.textures.add(
        Texture(1, 1, ignored^, REPEAT, NEAREST, LINEAR, False, COVERAGE)
    )
    device.set_textures(assets.textures)
    masked[0].alpha_map = not_ignoring
    with assert_raises(contains="ignore its own alpha"):
        device.draw(
            frame.whole_corners(),
            BACKGROUND,
            SHADE_TEXTURE,
            Lighting(scene),
            FogView(scene.fog),
            NO_TONE_MAPPING,
            1.0,
            frame.segments,
            List[Draw](),
            None,
            masked,
        )
    # A lit point is refused by the same check the host makes.
    masked[0].alpha_map = NO_TEXTURE
    masked[0].kind = LAMBERT
    with assert_raises(contains="unlit"):
        device.draw(
            frame.whole_corners(),
            BACKGROUND,
            SHADE_LIT,
            Lighting(scene),
            FogView(scene.fog),
            NO_TONE_MAPPING,
            1.0,
            frame.segments,
            List[Draw](),
            None,
            masked,
        )


# --- lines, both backends ---------------------------------------------------


def a_line(
    ax: Float32,
    ay: Float32,
    bx: Float32,
    by: Float32,
    z: Float32,
    color: Color,
    blend: Blending = OPAQUE,
) raises -> List[RasterVertex]:
    """Return one segment's two ends, unlit as a line must be."""
    return [
        RasterVertex(
            ax,
            ay,
            z,
            1,
            FloatColor(srgb=color),
            0,
            0,
            NO_TEXTURE,
            blend,
            kind=BASIC,
        ),
        RasterVertex(
            bx,
            by,
            z,
            1,
            FloatColor(srgb=color),
            0,
            0,
            NO_TEXTURE,
            blend,
            kind=BASIC,
        ),
    ]


def test_both_backends_draw_the_same_staircase() raises:
    # The rule lives in `render.linerule` and the two loops are shaped
    # differently: the host walks the line, the kernel asks each pixel
    # whether the line lights it. This is what says they agree.
    if skipped_for_lack_of_a_gpu("both backends draw the same staircase"):
        return
    var lines = List[RasterVertex]()
    # Flat, upright, diagonal, shallow, steep, and two drawn backwards, on
    # ends that are not on pixel centers.
    for segment in [
        a_line(2.0, 2.0, 44.0, 2.0, 0.5, Color(255, 255, 255)),
        a_line(2.0, 4.0, 2.0, 33.0, 0.5, Color(255, 0, 0)),
        a_line(3.3, 6.7, 40.1, 30.2, 0.5, Color(0, 255, 0)),
        a_line(44.0, 8.0, 4.0, 12.0, 0.5, Color(0, 0, 255)),
        a_line(30.0, 34.0, 36.0, 3.0, 0.5, Color(255, 255, 0)),
        a_line(10.5, 30.5, 10.5, 30.5, 0.5, Color(0, 255, 255)),
    ]:
        for corner in segment:
            lines.append(corner)

    var empty = List[RasterVertex]()
    var target = RenderTarget(48, 36, BACKGROUND)
    rasterize_lines_all(lines, target, 1, FogView.none())
    var cpu = target.resolve(1, NO_TONE_MAPPING, 1.0)
    var gpu = render_triangles(
        empty,
        48,
        36,
        BACKGROUND,
        SHADE_LIT,
        TextureStore(),
        Lighting.uniform(),
        FogView.none(),
        NO_TONE_MAPPING,
        1.0,
        lines,
    )
    var drawn = 48 * 36 - count_background(cpu, BACKGROUND)
    assert_true(drawn > 100, "the lines barely drew anything")
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)


def test_both_backends_put_lines_over_the_same_surface() raises:
    # A line has to test its depth against the triangles, and a blended one
    # has to mix with what they left. Both passes run in one kernel for
    # that reason, in the order the host draws them.
    if skipped_for_lack_of_a_gpu("both backends put lines over a surface"):
        return
    var renderer = Renderer(48, 36)
    renderer.set_background(BACKGROUND)
    var assets = Assets()
    var floor = assets.geometries.add(
        plane(Length(4.0, METER), Length(4.0, METER), 2, 2)
    )
    var scene = Scene()
    var node = Object3D()
    node.set_euler(Angle(-60.0, DEGREE), Angle(0.0, DEGREE), Angle(0.0, DEGREE))
    var placed = scene.add(node^)
    scene.add_light(ambient_light(Color(200, 200, 200)))
    scene.update()
    var meshes = List[Mesh]()
    meshes.append(
        Mesh(floor, assets.materials.add(Material(Color(90, 90, 120))), placed)
    )
    var camera = PerspectiveCamera(
        Angle(50.0, DEGREE),
        Float32(48) / Float32(36),
        Length(0.5, METER),
        Length(12.0, METER),
    )
    camera.place(Vector3(0, 0.5, 4.0), Vector3(0, 0, 0))
    var corners = prepared(renderer, scene, assets, meshes, camera)

    var lines = List[RasterVertex]()
    # One in front of the floor, one behind it, and one blended over it.
    for segment in [
        a_line(4.0, 6.0, 44.0, 30.0, 0.2, Color(255, 240, 120)),
        a_line(4.0, 30.0, 44.0, 6.0, 0.95, Color(255, 0, 0)),
        a_line(6.0, 18.0, 42.0, 18.0, 0.25, Color(0, 255, 255), BLEND),
    ]:
        for corner in segment:
            lines.append(corner)

    var lighting = Lighting(
        scene, camera.visible_layers(), camera_position(scene, camera)
    )
    var view = FogView(scene.fog)
    var target = RenderTarget(48, 36, BACKGROUND)
    rasterize_all(
        corners, target, SHADE_LIT, assets.textures, lighting, 1, view
    )
    rasterize_lines_all(lines, target, 1, view)
    var cpu = target.resolve(1, NO_TONE_MAPPING, 1.0)
    var gpu = render_triangles(
        corners,
        48,
        36,
        BACKGROUND,
        SHADE_LIT,
        assets.textures,
        lighting,
        view,
        NO_TONE_MAPPING,
        1.0,
        lines,
    )
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)


# --- a matcap material, both backends ---------------------------------------


def a_gpu_matcap(
    left: Color, right: Color, alpha: Alpha = IGNORED
) raises -> Texture:
    """Return a two-texel matcap: `left` on the left, `right` on the
    right."""
    var pixels = List[UInt8]()
    for tint in [left, right]:
        pixels.append(tint.r)
        pixels.append(tint.g)
        pixels.append(tint.b)
        pixels.append(255)
    return Texture(2, 1, pixels^, CLAMP, NEAREST, SRGB, False, alpha)


def matcap_pair(matcap: TextureId = NO_TEXTURE) -> List[RasterVertex]:
    """Return `overlapping_pair` as matcap surfaces, each corner facing a
    different way so the lookup really sweeps the image."""
    var normals: List[Vector3] = [
        Vector3(0, 0, 1),
        Vector3(0.9, 0, 0.4),
        Vector3(0, 0.9, -0.4),
        Vector3(-0.8, 0.2, 0.5),
        Vector3(0.3, -0.9, 0.1),
        Vector3(0, -0.6, 0.8),
    ]
    var corners = List[RasterVertex]()
    var base = overlapping_pair()
    for index in range(len(base)):
        var here = base[index]
        corners.append(
            RasterVertex(
                here.x,
                here.y,
                here.z,
                here.inv_w,
                # White, because a matcap multiplies the surface color:
                # a green corner under a red image would show neither.
                FloatColor(1, 1, 1),
                here.u,
                here.v,
                here.texture,
                here.blend,
                normals[index],
                Vector3(Float32(index) * 0.2 - 0.5, Float32(index) * 0.1, 0.0),
                MATCAP,
                here.emissive,
                here.emissive_map,
                here.view_depth,
                NO_TEXTURE,
                0,
                FloatColor(0, 0, 0),
                0,
                NO_TEXTURE,
                matcap,
            )
        )
    return corners^


def watching() raises -> Lighting:
    """Return lighting with a camera off to one side and no lights, so
    nothing but the matcap decides a pixel."""
    return Lighting(Scene(), Layers.all(), Vector3(0.4, 0.3, 3.0))


def test_both_backends_look_a_matcap_up_in_the_same_place() raises:
    # The frame comes from the same shared function on both sides, and the
    # image is read at the same level, so the two must reach the same
    # texels.
    if skipped_for_lack_of_a_gpu("both backends look a matcap up alike"):
        return
    var textures = TextureStore()
    var ball = textures.add(
        a_gpu_matcap(Color(255, 40, 40), Color(40, 40, 255))
    )
    var lighting = watching()
    var corners = matcap_pair(ball)
    var target = RenderTarget(24, 18, BACKGROUND)
    rasterize_all(corners, target, SHADE_LIT, textures, lighting)
    var cpu = target.resolve()
    var renderer = GpuRenderer(24, 18)
    renderer.set_textures(textures)
    renderer.draw(corners, BACKGROUND, SHADE_LIT, lighting)
    var gpu = renderer.read_back()
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)
    # Both halves of the image really arrived, so the lookup swept it.
    var reds = 0
    var blues = 0
    for y in range(18):
        for x in range(24):
            var here = gpu.get_pixel(x, y)
            if here.r > 200:
                reds += 1
            elif here.b > 200:
                blues += 1
    assert_true(reds > 20 and blues > 20, "the lookup did not sweep the image")


def test_both_backends_agree_on_the_fallback_matcap() raises:
    # No image, so both take three.js's gray gradient from the same shared
    # function.
    if skipped_for_lack_of_a_gpu("both backends agree on the matcap gradient"):
        return
    var lighting = watching()
    var corners = matcap_pair()
    var target = RenderTarget(24, 18, BACKGROUND)
    rasterize_all(corners, target, SHADE_LIT, TextureStore(), lighting)
    var cpu = target.resolve()
    var gpu = render_triangles(
        corners, 24, 18, BACKGROUND, SHADE_LIT, TextureStore(), lighting
    )
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)
    # And it is a gradient, not one flat gray: the corners face different
    # ways, so the lookup reaches different heights.
    var low = UInt8(255)
    var high = UInt8(0)
    for y in range(18):
        for x in range(24):
            var here = gpu.get_pixel(x, y)
            if here.r == BACKGROUND.r and here.g == BACKGROUND.g:
                continue
            if here.r < low:
                low = here.r
            if here.r > high:
                high = here.r
    assert_true(high > low + 8, "the fallback matcap was flat")


def test_the_gpu_refuses_a_matcap_it_cannot_sample() raises:
    if skipped_for_lack_of_a_gpu("the gpu refuses a bad matcap"):
        return
    var textures = TextureStore()
    var good = textures.add(a_gpu_matcap(Color(255, 0, 0), Color(0, 0, 255)))
    var weighted = textures.add(
        a_gpu_matcap(Color(255, 0, 0), Color(0, 0, 255), COVERAGE)
    )
    var renderer = GpuRenderer(16, 12)
    renderer.set_textures(textures)
    var target = RenderTarget(16, 12, BACKGROUND)
    with assert_raises():
        renderer.draw(matcap_pair(weighted), BACKGROUND, SHADE_LIT)
    with assert_raises():
        rasterize_all(matcap_pair(weighted), target, SHADE_LIT, textures)
    # One that ignores its alpha draws on both.
    renderer.draw(matcap_pair(good), BACKGROUND, SHADE_LIT)
    rasterize_all(matcap_pair(good), target, SHADE_LIT, textures)
    # And one that was never uploaded is refused rather than read off the
    # end of the descriptor table.
    with assert_raises():
        renderer.draw(matcap_pair(TextureId(9)), BACKGROUND, SHADE_LIT)


def test_both_backends_agree_on_a_prepared_matcap_scene() raises:
    # A whole frame: a lit floor, a matcap sphere on an image and a matcap
    # box on the gradient, through a fog and a curve.
    if skipped_for_lack_of_a_gpu("both backends agree on a matcap scene"):
        return
    var renderer = Renderer(48, 36)
    renderer.set_background(BACKGROUND)
    var assets = Assets()
    var floor = assets.geometries.add(
        plane(Length(12.0, METER), Length(12.0, METER), 4, 4)
    )
    var ball = assets.geometries.add(sphere(Length(0.7, METER), 16, 12))
    var box = assets.geometries.add(cube(Length(1.0, METER)))
    var image = assets.textures.add(
        a_gpu_matcap(Color(255, 190, 120), Color(40, 60, 110))
    )

    var scene = Scene()
    var ground = Object3D()
    ground.set_position(0, -1.0, 0)
    ground.set_euler(
        Angle(-90.0, DEGREE), Angle(0.0, DEGREE), Angle(0.0, DEGREE)
    )
    var ground_node = scene.add(ground^)
    var left = Object3D()
    left.set_position(-1.0, 0, 0)
    var left_node = scene.add(left^)
    var right = Object3D()
    right.set_position(1.0, 0, -0.4)
    right.set_euler(
        Angle(20.0, DEGREE), Angle(35.0, DEGREE), Angle(0.0, DEGREE)
    )
    var right_node = scene.add(right^)
    light_the(scene)
    scene.fog = linear_fog(
        Color(160, 170, 190), Length(3.0, METER), Length(12.0, METER)
    )
    scene.update()

    var meshes = List[Mesh]()
    meshes.append(
        Mesh(
            floor,
            assets.materials.add(Material(Color(200, 200, 200))),
            ground_node,
        )
    )
    meshes.append(
        Mesh(ball, assets.materials.add(matcap_material(image)), left_node)
    )
    meshes.append(
        Mesh(box, assets.materials.add(matcap_material()), right_node)
    )

    var camera = PerspectiveCamera(
        Angle(50.0, DEGREE),
        Float32(48) / Float32(36),
        Length(0.5, METER),
        Length(12.0, METER),
    )
    camera.place(Vector3(0, 0.8, 3.2), Vector3(0, 0, 0))

    var corners = prepared(renderer, scene, assets, meshes, camera)
    assert_true(len(corners) > 0, "the scene prepared no triangles")
    var lighting = Lighting(
        scene,
        camera.visible_layers(),
        camera_position(scene, camera),
        toward_camera(scene, camera),
        camera_up(scene, camera),
        back=camera_back(scene, camera),
    )
    var view = FogView(scene.fog)
    var target = RenderTarget(48, 36, BACKGROUND)
    rasterize_all(
        corners, target, SHADE_TEXTURE, assets.textures, lighting, 1, view
    )
    var cpu = target.resolve(1, ACES_FILMIC_TONE_MAPPING, 1.0)
    var gpu = render_triangles(
        corners,
        48,
        36,
        BACKGROUND,
        SHADE_TEXTURE,
        assets.textures,
        lighting,
        view,
        ACES_FILMIC_TONE_MAPPING,
        1.0,
    )
    var drawn = 48 * 36 - count_background(cpu, BACKGROUND)
    assert_true(drawn > 300, "the scene barely drew anything")
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)


# --- the same two contracts, on the device ----------------------------------


def a_tall_gpu_ramp(tones: List[UInt8]) raises -> Texture:
    """Return a two-row gradient map, which both backends refuse."""
    var pixels = List[UInt8]()
    for tone in tones:
        pixels.append(tone)
        pixels.append(255)
        pixels.append(0)
        pixels.append(255)
    for _ in tones:
        pixels.append(17)
        pixels.append(17)
        pixels.append(17)
        pixels.append(255)
    return Texture(
        len(tones), 2, pixels^, REPEAT, NEAREST, LINEAR, False, IGNORED
    )


def test_both_backends_refuse_a_ramp_taller_than_one_row() raises:
    # A `v` of zero is the bottom row here and the first stored row in
    # three.js, so a taller ramp has two defensible readings. Both backends
    # refuse it rather than each picking one.
    if skipped_for_lack_of_a_gpu("both backends refuse a tall ramp"):
        return
    var tones: List[UInt8] = [0, 255]
    var textures = TextureStore()
    var flat = textures.add(a_gpu_ramp(tones))
    var tall = textures.add(a_tall_gpu_ramp(tones))
    var renderer = GpuRenderer(16, 12)
    renderer.set_textures(textures)
    var target = RenderTarget(16, 12, BACKGROUND)
    with assert_raises():
        renderer.draw(toon_pair(tall), BACKGROUND, SHADE_LIT)
    with assert_raises():
        rasterize_all(toon_pair(tall), target, SHADE_LIT, textures)
    # One row draws on both, which is what makes the refusal about height.
    renderer.draw(toon_pair(flat), BACKGROUND, SHADE_LIT)
    rasterize_all(toon_pair(flat), target, SHADE_LIT, textures)


def test_both_backends_refuse_data_beside_a_blend_under_a_curve() raises:
    # The host asks this before it draws and the device before it launches,
    # from the same function, because a kernel cannot raise part way
    # through a frame. See `check_output_kinds`.
    if skipped_for_lack_of_a_gpu("both backends refuse a mixed curve frame"):
        return
    var mixed = data_pair(NORMALS)
    for here in sheet_over(0.05, 0.5):
        mixed.append(here)
    var renderer = GpuRenderer(24, 18)
    var target = RenderTarget(24, 18, BACKGROUND)
    with assert_raises():
        renderer.draw(
            mixed,
            BACKGROUND,
            SHADE_TEXTURE,
            Lighting.uniform(),
            FogView(no_fog()),
            REINHARD_TONE_MAPPING,
            1.0,
        )
    with assert_raises():
        check_output_kinds(mixed, True)
    # With no curve the same frame draws on the device, as it always did.
    renderer.draw(mixed, BACKGROUND, SHADE_TEXTURE)
    # And the uv view is data throughout, so it is never refused.
    renderer.draw(
        mixed,
        BACKGROUND,
        SHADE_UV,
        Lighting.uniform(),
        FogView(no_fog()),
        REINHARD_TONE_MAPPING,
        1.0,
    )
    _ = target


def a_four_corner_matcap() raises -> Texture:
    """Return a two-by-two matcap, a different color in every quadrant."""
    var pixels = List[UInt8]()
    var corners: List[Color] = [
        Color(255, 0, 0),
        Color(0, 255, 0),
        Color(0, 0, 255),
        Color(255, 255, 0),
    ]
    for tint in corners:
        pixels.append(tint.r)
        pixels.append(tint.g)
        pixels.append(tint.b)
        pixels.append(255)
    return Texture(2, 2, pixels^, CLAMP, NEAREST, SRGB, False, IGNORED)


def test_both_backends_orient_a_matcap_the_same_way() raises:
    # A two-texel image only pins left against right. Four quadrants pin the
    # other axis, so a flipped `v` on one backend alone would show here.
    if skipped_for_lack_of_a_gpu("both backends orient a matcap alike"):
        return
    var textures = TextureStore()
    var ball = textures.add(a_four_corner_matcap())
    var lighting = watching()
    var corners = matcap_pair(ball)
    var target = RenderTarget(24, 18, BACKGROUND)
    rasterize_all(corners, target, SHADE_LIT, textures, lighting)
    var cpu = target.resolve()
    var renderer = GpuRenderer(24, 18)
    renderer.set_textures(textures)
    renderer.draw(corners, BACKGROUND, SHADE_LIT, lighting)
    var gpu = renderer.read_back()
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)
    # Three of the four quadrants at least reached the image, or the
    # normals never swept it and the comparison proves nothing.
    var seen = 0
    for want in [
        Color(255, 0, 0),
        Color(0, 255, 0),
        Color(0, 0, 255),
        Color(255, 255, 0),
    ]:
        var found = False
        for y in range(18):
            for x in range(24):
                var here = gpu.get_pixel(x, y)
                if (
                    _apart(here.r, want.r) < 40
                    and _apart(here.g, want.g) < 40
                    and _apart(here.b, want.b) < 40
                ):
                    found = True
        if found:
            seen += 1
    assert_true(seen >= 3, "the lookup did not sweep the image")


def test_both_backends_agree_on_a_scene_with_lines_in_it() raises:
    # The whole path, not hand-built corners: one scene, one camera, and
    # both halves of the renderer reading what `prepare` and
    # `prepare_lines` produce. A line drawn over a lit box is where the
    # two passes have to meet, because the segment tests the depth the
    # triangles wrote.
    if skipped_for_lack_of_a_gpu("both backends agree on a scene with lines"):
        return
    var renderer = Renderer(48, 36)
    renderer.set_background(BACKGROUND)
    var assets = Assets()
    var box = assets.geometries.add(cube(Length(1.2, METER)))
    var paint = assets.materials.add(Material(Color(60, 120, 220)))
    var outline = BufferGeometry()
    outline.set_attribute(
        String(POSITION),
        BufferAttribute(
            [
                Float32(-0.9),
                -0.7,
                0.9,
                0.9,
                -0.7,
                0.9,
                0.8,
                0.75,
                0.9,
                -0.85,
                0.6,
                0.9,
            ],
            3,
        ),
    )
    var ring = assets.geometries.add(outline^)
    var ink = assets.materials.add(Material(Color(255, 210, 0), kind=BASIC))
    var scene = Scene()
    var root = scene.add(Object3D())
    light_the(scene)
    scene.update()
    scene.add_mesh(Mesh(box, paint, root))
    scene.add_line(Line(ring, ink, root, mode=LOOP))
    var camera = PerspectiveCamera(
        Angle(50.0, DEGREE),
        Float32(48) / Float32(36),
        Length(0.1, METER),
        Length(100.0, METER),
    )
    camera.place(Vector3(0, 0.4, 3.2), Vector3(0, 0, 0))
    var corners = renderer.prepare(scene, assets, camera)
    var segments = renderer.prepare_lines(scene, assets, camera)
    assert_equal(len(segments), 8)
    var cpu = renderer.render(scene, assets, camera)
    var gpu = render_triangles(
        corners,
        48,
        36,
        BACKGROUND,
        SHADE_LIT,
        assets.textures,
        Lighting(scene),
        FogView(scene.fog),
        NO_TONE_MAPPING,
        1.0,
        segments,
    )
    # The line is really on top of the box, not beside it.
    var ink_pixels = 0
    for y in range(36):
        for x in range(48):
            var pixel = cpu.get_pixel(x, y)
            if pixel.r > 200 and pixel.g > 150 and pixel.b < 100:
                ink_pixels += 1
    assert_true(ink_pixels > 20, "the outline barely drew anything")
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)


def a_varying_line(
    ax: Float32,
    bx: Float32,
    near: FloatColor,
    far: FloatColor,
    near_inv_w: Float32 = 1,
    far_inv_w: Float32 = 1,
    depth: Float32 = 0,
    blend: Blending = OPAQUE,
) raises -> List[RasterVertex]:
    """Return one flat segment whose two ends differ in color and in w.

    `a_line` gives both ends one color, which is exactly the case that
    cannot tell one interpolation convention from another.
    """
    return [
        RasterVertex(
            ax,
            8.5,
            0.5,
            near_inv_w,
            near,
            0,
            0,
            NO_TEXTURE,
            blend,
            kind=BASIC,
            view_depth=depth,
        ),
        RasterVertex(
            bx,
            8.5,
            0.5,
            far_inv_w,
            far,
            0,
            0,
            NO_TEXTURE,
            blend,
            kind=BASIC,
            view_depth=depth,
        ),
    ]


def test_both_backends_veil_a_line_with_the_same_fog() raises:
    # The kernel used to read the fog buffer by literal slot, which took
    # the color out of the near, far and density lanes: a white line in
    # black fog came back yellow. Its own test because a parity test on a
    # scene with no fog cannot see it, and one with gray fog barely can.
    if skipped_for_lack_of_a_gpu("both backends veil a line with one fog"):
        return
    var lines = a_varying_line(
        2.5,
        13.5,
        FloatColor(1, 1, 1),
        FloatColor(1, 1, 1),
        depth=2.0,
    )
    var view = FogView(
        linear_fog(Color(0, 0, 0), Length(1.0, METER), Length(3.0, METER))
    )
    var target = RenderTarget(16, 16, BACKGROUND)
    rasterize_lines_all(lines, target, 1, view)
    var cpu = target.resolve(1, NO_TONE_MAPPING, 1.0)
    var gpu = render_triangles(
        List[RasterVertex](),
        16,
        16,
        BACKGROUND,
        SHADE_LIT,
        TextureStore(),
        Lighting.uniform(),
        view,
        NO_TONE_MAPPING,
        1.0,
        lines,
    )
    # Halfway through a one-to-three fog, so half the white survives over
    # black. The number is here so that a change of convention has to be
    # deliberate rather than merely agreed on by both backends.
    var painted = cpu.get_pixel(8, 8)
    assert_equal(Int(painted.r), 188)
    assert_equal(Int(painted.g), 188)
    assert_equal(Int(painted.b), 188)
    assert_equal(count_mismatches(cpu, gpu), 0)


def test_both_backends_interpolate_a_line_color_the_same_way() raises:
    # Ends that differ in color and in alpha, with unequal w, which is the
    # only case that tells a straight interpolation from a premultiplied
    # one. The host used to premultiply and the kernel never did.
    if skipped_for_lack_of_a_gpu("both backends interpolate a line alike"):
        return
    var lines = a_varying_line(
        2.5,
        13.5,
        FloatColor(1, 0, 0, 0),
        FloatColor(0, 0, 1, 1),
        near_inv_w=1,
        far_inv_w=3,
        blend=BLEND,
    )
    var target = RenderTarget(16, 16, BACKGROUND)
    rasterize_lines_all(lines, target, 1, FogView.none())
    var cpu = target.resolve(1, NO_TONE_MAPPING, 1.0)
    var gpu = render_triangles(
        List[RasterVertex](),
        16,
        16,
        BACKGROUND,
        SHADE_LIT,
        TextureStore(),
        Lighting.uniform(),
        FogView.none(),
        NO_TONE_MAPPING,
        1.0,
        lines,
    )
    # The transparent red still lends its red, which is what a varying
    # does and what premultiplying would have thrown away.
    var reds = 0
    for x in range(16):
        if cpu.get_pixel(x, 8).r > 40:
            reds += 1
    assert_true(reds > 0, "the transparent end lent no color")
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)


def a_dashed_line(
    dash: Float32,
    gap: Float32,
    near_inv_w: Float32 = 1,
    far_inv_w: Float32 = 1,
    z: Float32 = 0.5,
) raises -> List[RasterVertex]:
    """Return one flat segment across the image, sixteen units long along
    itself, dashed."""
    return [
        RasterVertex(
            0,
            8.5,
            z,
            near_inv_w,
            FloatColor(1, 1, 1),
            0,
            0,
            NO_TEXTURE,
            OPAQUE,
            kind=BASIC,
            line_distance=0,
            dash_size=dash,
            gap_size=gap,
        ),
        RasterVertex(
            16,
            8.5,
            z,
            far_inv_w,
            FloatColor(1, 1, 1),
            0,
            0,
            NO_TEXTURE,
            OPAQUE,
            kind=BASIC,
            line_distance=16,
            dash_size=dash,
            gap_size=gap,
        ),
    ]


def test_both_backends_dash_a_line_the_same_way() raises:
    # A dash of four and a gap of four across sixteen columns, with the
    # near end three times as close, so the fold is asked of a
    # perspective-corrected distance on both sides. Then a solid line
    # behind it, which shows through the gaps on both sides: a gap
    # claims no depth on either.
    if skipped_for_lack_of_a_gpu("both backends dash a line alike"):
        return
    var lines = a_dashed_line(4, 4, near_inv_w=3, far_inv_w=1, z=0.2)
    var behind = a_varying_line(
        0, 16, FloatColor(0, 0, 1, 1), FloatColor(0, 0, 1, 1), depth=0
    )
    lines.append(
        RasterVertex(
            behind[0].x,
            behind[0].y,
            0.6,
            1,
            behind[0].color,
            0,
            0,
            NO_TEXTURE,
            OPAQUE,
            kind=BASIC,
        )
    )
    lines.append(
        RasterVertex(
            behind[1].x,
            behind[1].y,
            0.6,
            1,
            behind[1].color,
            0,
            0,
            NO_TEXTURE,
            OPAQUE,
            kind=BASIC,
        )
    )
    var target = RenderTarget(16, 16, BACKGROUND)
    rasterize_lines_all(lines, target, 1, FogView.none())
    var cpu = target.resolve(1, NO_TONE_MAPPING, 1.0)
    var gpu = render_triangles(
        List[RasterVertex](),
        16,
        16,
        BACKGROUND,
        SHADE_LIT,
        TextureStore(),
        Lighting.uniform(),
        FogView.none(),
        NO_TONE_MAPPING,
        1.0,
        lines,
    )
    # Some of the row is white dash and some is the blue line behind, and
    # nothing in it is the background.
    var white = 0
    var blue = 0
    for x in range(16):
        var pixel = cpu.get_pixel(x, 8)
        if pixel.r > 200:
            white += 1
        elif pixel.b > 200:
            blue += 1
    assert_true(white > 0, "no dash was drawn")
    assert_true(blue > 0, "no gap let the line behind show")
    assert_equal(white + blue, 16)
    assert_equal(count_mismatches(cpu, gpu), 0)


def test_both_backends_show_a_line_the_same_way_in_the_uv_view() raises:
    # A line carries light, not coordinates, and the uv view has to encode
    # it like any other light. The kernel used to quantize the whole frame
    # instead, which showed the line's linear value as a byte.
    if skipped_for_lack_of_a_gpu("both backends show a line in the uv view"):
        return
    var gray = Color(128, 128, 128)
    var lines = a_varying_line(
        2.5, 13.5, FloatColor(srgb=gray), FloatColor(srgb=gray)
    )
    var target = RenderTarget(16, 16, BACKGROUND)
    rasterize_lines_all(lines, target, 1, FogView.none())
    var cpu = target.resolve(1, NO_TONE_MAPPING, 1.0)
    var gpu = render_triangles(
        List[RasterVertex](),
        16,
        16,
        BACKGROUND,
        SHADE_UV,
        TextureStore(),
        Lighting.uniform(),
        FogView.none(),
        NO_TONE_MAPPING,
        1.0,
        lines,
    )
    assert_equal(Int(cpu.get_pixel(8, 8).r), 128)
    assert_equal(count_mismatches(cpu, gpu), 0)


def test_a_second_upload_describes_its_own_textures() raises:
    # `set_textures` replaces the store, so every list that describes it is
    # replaced. The heights were appended to instead, so a second upload
    # validated its gradient maps against the first upload's rows.
    if skipped_for_lack_of_a_gpu("a second upload describes its own textures"):
        return
    var renderer = GpuRenderer(36, 30)
    var tones: List[UInt8] = [0, 255]
    var tall = TextureStore()
    _ = tall.add(a_tall_gpu_ramp(tones))
    renderer.set_textures(tall)
    # The same id, now a one-row ramp, which is the only shape a gradient
    # map is allowed. It has to be judged on its own rows.
    var flat = TextureStore()
    _ = flat.add(a_gpu_ramp(tones))
    renderer.set_textures(flat)
    renderer.draw(
        toon_pair(TextureId(0)), BACKGROUND, SHADE_LIT, Lighting.uniform()
    )
    assert_equal(renderer.read_back().width, 36)


# --- a surface that reflects, both backends ------------------------------------


def a_gpu_face(color: Color) raises -> Texture:
    """Return a 2x2 face of one color, clamped and nearest."""
    var pixels = List[UInt8]()
    for _ in range(4):
        pixels.append(color.r)
        pixels.append(color.g)
        pixels.append(color.b)
        pixels.append(255)
    return Texture(2, 2, pixels^, CLAMP, NEAREST, SRGB, False)


def a_gpu_cube() raises -> CubeTexture:
    """Return a cube of six flat faces: red +x, green -x, blue +y, yellow
    -y, cyan +z, magenta -z."""
    var faces = List[Texture]()
    for color in [
        Color(255, 0, 0),
        Color(0, 255, 0),
        Color(0, 0, 255),
        Color(255, 255, 0),
        Color(0, 255, 255),
        Color(255, 0, 255),
    ]:
        faces.append(a_gpu_face(color))
    return CubeTexture(faces^)


def a_cube_store() raises -> CubeTextureStore:
    """Return a store holding two of `a_gpu_cube`."""
    var store = CubeTextureStore()
    _ = store.add(a_gpu_cube())
    _ = store.add(a_gpu_cube())
    return store^


def mirror_pair(
    env: CubeTextureId,
    reflectivity: Float32 = 1,
    combine: Combine = MULTIPLY_OPERATION,
) -> List[RasterVertex]:
    """Return `overlapping_pair` as basic surfaces reflecting `env`, each
    corner facing a different way so the reflection sweeps the faces."""
    var normals: List[Vector3] = [
        Vector3(0, 0, 1),
        Vector3(0.9, 0, 0.4),
        Vector3(0, 0.9, -0.4),
        Vector3(-0.8, 0.2, 0.5),
        Vector3(0.3, -0.9, 0.1),
        Vector3(0, -0.6, 0.8),
    ]
    var corners = List[RasterVertex]()
    var base = overlapping_pair()
    for index in range(len(base)):
        var here = base[index]
        corners.append(
            RasterVertex(
                here.x,
                here.y,
                here.z,
                here.inv_w,
                here.color,
                here.u,
                here.v,
                here.texture,
                here.blend,
                normals[index],
                Vector3(Float32(index) * 0.2 - 0.5, Float32(index) * 0.1, 0.0),
                BASIC,
                env_map=env,
                reflectivity=reflectivity,
                combine=combine,
            )
        )
    return corners^


def test_both_backends_reflect_the_same_faces() raises:
    if skipped_for_lack_of_a_gpu("both backends reflect the same faces"):
        return
    var cubes = a_cube_store()
    for combine in [MULTIPLY_OPERATION, MIX_OPERATION, ADD_OPERATION]:
        var corners = mirror_pair(CubeTextureId(1), 0.75, combine)
        var target = RenderTarget(36, 30, BACKGROUND)
        rasterize_all(
            corners,
            target,
            SHADE_TEXTURE,
            TextureStore(),
            watching(),
            1,
            cubes=cubes,
        )
        var cpu = target.resolve()
        var gpu = render_triangles(
            corners,
            36,
            30,
            BACKGROUND,
            SHADE_TEXTURE,
            TextureStore(),
            watching(),
            cubes=cubes,
        )
        # The reflection reaches the pixels: some are neither of the two
        # flat colors nor the background.
        var changed = 0
        for y in range(30):
            for x in range(36):
                var pixel = cpu.get_pixel(x, y)
                var red = pixel.r == 255 and pixel.g == 0 and pixel.b == 0
                var green = pixel.r == 0 and pixel.g == 255 and pixel.b == 0
                var clear = (
                    pixel.r == BACKGROUND.r
                    and pixel.g == BACKGROUND.g
                    and pixel.b == BACKGROUND.b
                )
                if not (red or green or clear):
                    changed += 1
        assert_true(changed >= 20, "the reflection left the surfaces flat")
        assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)


def test_the_gpu_refuses_a_cube_it_cannot_sample() raises:
    if skipped_for_lack_of_a_gpu("gpu refuses a cube it cannot sample"):
        return
    var renderer = GpuRenderer(36, 30)
    renderer.set_textures(TextureStore(), a_cube_store())
    # Two cubes were uploaded: the third is a read past the table.
    with assert_raises():
        renderer.draw(mirror_pair(CubeTextureId(2)), BACKGROUND, SHADE_TEXTURE)
    # And none at all after an upload without cubes.
    renderer.set_textures(TextureStore())
    with assert_raises():
        renderer.draw(mirror_pair(CubeTextureId(0)), BACKGROUND, SHADE_TEXTURE)
    # The scene's environment is the renderer's to resolve, and a corner
    # carrying it is refused by the shared check, as on the host.
    with assert_raises():
        renderer.draw(mirror_pair(SCENE_ENVIRONMENT), BACKGROUND, SHADE_TEXTURE)
    # A mode that never opens the cube still checks the id, as it checks
    # a texture's: the kernel reads the table at whatever index it holds.
    with assert_raises():
        renderer.draw(mirror_pair(CubeTextureId(0)), BACKGROUND, SHADE_LIT)
    renderer.draw(mirror_pair(NO_CUBE_TEXTURE), BACKGROUND, SHADE_TEXTURE)
    # A backdrop of the wrong size is refused before the launch.
    with assert_raises():
        renderer.draw(
            List[RasterVertex](),
            BACKGROUND,
            backdrop=Framebuffer(8, 8, BACKGROUND),
        )


def test_both_backends_agree_on_a_mirror_ball_under_a_sky() raises:
    # A whole frame: a lit floor, a chrome sphere reflecting the sky, and
    # the sky itself behind everything, painted as the backdrop.
    if skipped_for_lack_of_a_gpu("both backends agree on a mirror ball"):
        return
    var renderer = Renderer(48, 36)
    renderer.set_background(BACKGROUND)
    var assets = Assets()
    var floor = assets.geometries.add(
        plane(Length(12.0, METER), Length(12.0, METER), 4, 4)
    )
    var ball = assets.geometries.add(sphere(Length(0.8, METER), 16, 12))
    var sky = assets.cube_textures.add(a_gpu_cube())

    var scene = Scene()
    var ground = Object3D()
    ground.set_position(0, -1.0, 0)
    ground.set_euler(
        Angle(-90.0, DEGREE), Angle(0.0, DEGREE), Angle(0.0, DEGREE)
    )
    var ground_node = scene.add(ground^)
    var middle = scene.add(Object3D())
    light_the(scene)
    scene.background = cube_background(sky)
    scene.environment = sky
    scene.update()

    var meshes = List[Mesh]()
    meshes.append(
        Mesh(
            floor,
            assets.materials.add(
                Material(
                    Color(200, 200, 200),
                    env_map=SCENE_ENVIRONMENT,
                    reflectivity=0.3,
                    combine=MIX_OPERATION,
                )
            ),
            ground_node,
        )
    )
    meshes.append(
        Mesh(
            ball,
            assets.materials.add(
                Material(Color(255, 255, 255), kind=BASIC, env_map=sky)
            ),
            middle,
        )
    )

    var camera = PerspectiveCamera(
        Angle(50.0, DEGREE),
        Float32(48) / Float32(36),
        Length(0.5, METER),
        Length(12.0, METER),
    )
    camera.place(Vector3(0.6, 0.8, 3.2), Vector3(0, 0, 0))

    var corners = prepared(renderer, scene, assets, meshes, camera)
    assert_true(len(corners) > 0, "the scene prepared no triangles")
    var lighting = Lighting(
        scene,
        camera.visible_layers(),
        camera_position(scene, camera),
        toward_camera(scene, camera),
        camera_up(scene, camera),
        back=camera_back(scene, camera),
    )
    var backdrop = renderer.backdrop(scene, assets, camera)
    assert_true(Bool(backdrop), "the sky painted no backdrop")
    var cpu = renderer.render(scene, assets, camera)
    var gpu = render_triangles(
        corners,
        48,
        36,
        BACKGROUND,
        SHADE_TEXTURE,
        assets.textures,
        lighting,
        cubes=assets.cube_textures,
        backdrop=backdrop,
    )
    # The sky shows: no pixel holds the clear color.
    assert_equal(count_background(cpu, BACKGROUND), 0)
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)


def test_both_backends_agree_on_a_background_node() raises:
    # The host runs the program, and both rasterizers start from its bytes.
    if skipped_for_lack_of_a_gpu("both backends agree on a background node"):
        return
    from materials.nodes import COLOR_NODE, NodeGraph

    var renderer = Renderer(24, 18)
    renderer.set_background(BACKGROUND)
    var assets = Assets()
    var graph = NodeGraph()
    graph.set_output(
        COLOR_NODE,
        graph.add(
            graph.mul(graph.position_world(), graph.float(0.4)),
            graph.float(0.5),
        ),
    )
    var scene = Scene()
    scene.background_node = assets.programs.add(graph.compile())
    scene.update()
    var camera = PerspectiveCamera(
        Angle(50.0, DEGREE),
        Float32(24) / Float32(18),
        Length(0.5, METER),
        Length(12.0, METER),
    )
    camera.place(Vector3(0.6, 0.8, 3.2), Vector3(0, 0, 0))
    var backdrop = renderer.backdrop(scene, assets, camera)
    assert_true(Bool(backdrop), "the program painted no backdrop")
    var cpu = renderer.render(scene, assets, camera)
    var gpu = render_triangles(
        List[RasterVertex](),
        24,
        18,
        BACKGROUND,
        SHADE_TEXTURE,
        backdrop=backdrop,
    )
    assert_equal(count_background(cpu, BACKGROUND), 0)
    assert_equal(count_mismatches(cpu, gpu, tolerance=0), 0)


# --- anisotropy and supersampling, both backends ----------------------------------


def gpu_striped_store(anisotropy: Int) raises -> TextureStore:
    """Return a store holding an 8x8 image of vertical stripes with the
    given anisotropy."""
    var pixels = List[UInt8]()
    for _ in range(8):
        for x in range(8):
            var tone = UInt8(255) if x % 2 == 0 else UInt8(0)
            pixels.append(tone)
            pixels.append(tone)
            pixels.append(tone)
            pixels.append(255)
    var image = Texture(8, 8, pixels^, CLAMP, NEAREST, LINEAR, True)
    image.anisotropy = anisotropy
    var store = TextureStore()
    _ = store.add(image^)
    return store^


def gpu_stretched_quad() -> List[RasterVertex]:
    """Return two basic triangles covering a 36x30 target whose
    coordinates run once across and six times down."""
    var corners = List[RasterVertex]()
    var places: List[Tuple[Float32, Float32, Float32, Float32]] = [
        (Float32(0), Float32(0), Float32(0), Float32(6)),
        (Float32(36), Float32(0), Float32(1), Float32(6)),
        (Float32(36), Float32(30), Float32(1), Float32(0)),
        (Float32(0), Float32(0), Float32(0), Float32(6)),
        (Float32(36), Float32(30), Float32(1), Float32(0)),
        (Float32(0), Float32(30), Float32(0), Float32(0)),
    ]
    for place in places:
        corners.append(
            RasterVertex(
                place[0],
                place[1],
                0.5,
                1,
                FloatColor(1, 1, 1),
                place[2],
                place[3],
                TextureId(0),
                kind=BASIC,
            )
        )
    return corners^


def test_both_backends_take_the_same_taps() raises:
    if skipped_for_lack_of_a_gpu("both backends take the same taps"):
        return
    for anisotropy in [1, 4, 16]:
        var store = gpu_striped_store(anisotropy)
        var corners = gpu_stretched_quad()
        var target = RenderTarget(36, 30, BACKGROUND)
        rasterize_all(corners, target, SHADE_TEXTURE, store)
        var cpu = target.resolve()
        var gpu = render_triangles(
            corners, 36, 30, BACKGROUND, SHADE_TEXTURE, store
        )
        assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)
        if anisotropy > 1:
            # The taps keep the stripes: the columns alternate.
            assert_equal(cpu.get_pixel(2, 15).r, UInt8(255))
            assert_equal(cpu.get_pixel(6, 15).r, UInt8(0))


def test_both_backends_supersample_to_the_same_image() raises:
    # What is compared here is the *rasterization*, so both sides take the
    # same resolve: each draws the large frame, encodes it, and averages
    # the bytes with `downsample`.
    #
    # `Renderer.render` no longer takes that route. It averages the linear
    # target before the tone mapping and the encode, which is the correct
    # resolve and the one an HDR edge needs; see `render.antialias`. The
    # GPU cannot follow yet, because `GpuRenderer` hands back a resolved
    # image rather than the linear target behind it. Comparing the two
    # resolves would measure that gap rather than whether the two
    # rasterizers agree, which is what this test is for. The gap itself is
    # pinned in `tests/test_antialias.mojo`.
    if skipped_for_lack_of_a_gpu("both backends supersample alike"):
        return
    var renderer = Renderer(48, 36)
    renderer.set_background(BACKGROUND)
    renderer.set_antialias(True)
    var assets = Assets()
    var ball = assets.geometries.add(sphere(Length(0.8, METER), 12, 8))
    var scene = Scene()
    var middle = scene.add(Object3D())
    light_the(scene)
    scene.update()
    scene.add_mesh(
        Mesh(ball, assets.materials.add(Material(Color(220, 120, 60))), middle)
    )
    var camera = PerspectiveCamera(
        Angle(50.0, DEGREE),
        Float32(48) / Float32(36),
        Length(0.5, METER),
        Length(12.0, METER),
    )
    camera.place(Vector3(0.6, 0.8, 3.2), Vector3(0, 0, 0))
    var big = renderer.supersampled()
    # The host's large frame through the byte resolve, which is the route
    # the device is held to.
    var cpu = downsample(big.render(scene, assets, camera), SUPERSAMPLE)
    var corners = big.prepare(scene, assets, camera)
    var lighting = Lighting(
        scene,
        camera.visible_layers(),
        camera_position(scene, camera),
        toward_camera(scene, camera),
        camera_up(scene, camera),
        back=camera_back(scene, camera),
    )
    var gpu = downsample(
        render_triangles(
            corners,
            48 * SUPERSAMPLE,
            36 * SUPERSAMPLE,
            BACKGROUND,
            SHADE_TEXTURE,
            assets.textures,
            lighting,
        ),
        SUPERSAMPLE,
    )
    assert_equal(cpu.width, 48)
    assert_equal(gpu.width, 48)
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)
    # And the renderer's own antialiased frame, which resolves in linear
    # light, is the same picture to within the byte round trip the two
    # above both paid. It is not asserted equal: it is the better answer,
    # and where the two differ this is the side that is right.
    var linear = renderer.render(scene, assets, camera)
    assert_equal(linear.width, 48)
    assert_equal(count_mismatches(linear, gpu, tolerance=4), 0)


# --- physical surfaces and normal maps, both backends ------------------------


def physical_pair(
    kind: MaterialKind,
    roughness: Float32,
    metalness: Float32,
    clearcoat: Float32 = 0,
    clearcoat_roughness: Float32 = 0,
    env: CubeTextureId = NO_CUBE_TEXTURE,
    normal_map: TextureId = NO_TEXTURE,
    bump_map: TextureId = NO_TEXTURE,
    roughness_map: TextureId = NO_TEXTURE,
    metalness_map: TextureId = NO_TEXTURE,
    texture: TextureId = NO_TEXTURE,
) -> List[RasterVertex]:
    """Return `overlapping_pair` as physical surfaces, each corner facing
    a different way with its own coordinates, so the lobe, the maps and
    the reflection all vary across the triangles."""
    var normals: List[Vector3] = [
        Vector3(0, 0, 1),
        Vector3(0.3, 0, 1),
        Vector3(0, 0.4, 1),
        Vector3(-0.2, 0.1, 1),
        Vector3(0.1, -0.3, 1),
        Vector3(0, 0, 1),
    ]
    var corners = List[RasterVertex]()
    var base = overlapping_pair()
    for index in range(len(base)):
        var here = base[index]
        corners.append(
            RasterVertex(
                here.x,
                here.y,
                here.z,
                here.inv_w,
                here.color,
                here.x / 36,
                1 - here.y / 30,
                texture,
                here.blend,
                normals[index],
                Vector3(here.x / 36 - 0.5, 0.5 - here.y / 30, 0.0),
                kind,
                here.emissive,
                here.emissive_map,
                here.view_depth,
                NO_TEXTURE,
                0,
                FloatColor(0.04, 0.04, 0.04),
                0,
                env_map=env,
                roughness=roughness,
                metalness=metalness,
                clearcoat=clearcoat,
                clearcoat_roughness=clearcoat_roughness,
                normal_map=normal_map,
                normal_scale=Vector2(1.5, 0.5),
                bump_map=bump_map,
                bump_scale=0.3,
                roughness_map=roughness_map,
                metalness_map=metalness_map,
            )
        )
    return corners^


def a_gpu_data_map(mipmapped: Bool = True) raises -> Texture:
    """Return a 2x2 map of four different texels, stored as data: read
    as normals they point four ways, as heights they step, and as
    roughness and metalness their green and blue differ."""
    var pixels = List[UInt8]()
    for texel in [
        Color(255, 128, 128),
        Color(128, 255, 128),
        Color(128, 128, 255),
        Color(64, 40, 200),
    ]:
        pixels.append(texel.r)
        pixels.append(texel.g)
        pixels.append(texel.b)
        pixels.append(255)
    return Texture(2, 2, pixels^, REPEAT, BILINEAR, LINEAR, mipmapped, IGNORED)


def test_both_backends_agree_on_a_physical_lobe() raises:
    # GGX with Smith's correlated visibility and Schlick's Fresnel, summed
    # over a sun, a bulb and a cone, with the ambient scattered through the
    # diffuse color: the kernel calls the host's own functions and must
    # reach the same pixels, for a rough dielectric, a half metal and a
    # smooth coated surface.
    if skipped_for_lack_of_a_gpu("both backends agree on a physical lobe"):
        return
    var lighting = phong_lighting()
    var pairs = List[List[RasterVertex]]()
    pairs.append(physical_pair(STANDARD, 1.0, 0.0))
    pairs.append(physical_pair(STANDARD, 0.4, 0.5))
    pairs.append(physical_pair(PHYSICAL, 0.2, 1.0, 1.0, 0.1))
    pairs.append(physical_pair(PHYSICAL, 0.7, 0.0, 0.5, 0.6))
    for index in range(len(pairs)):
        ref corners = pairs[index]
        var target = RenderTarget(36, 30, BACKGROUND)
        rasterize_all(corners, target, SHADE_LIT, TextureStore(), lighting)
        var cpu = target.resolve()
        var gpu = render_triangles(
            corners, 36, 30, BACKGROUND, SHADE_LIT, TextureStore(), lighting
        )
        assert_true(
            count_background(cpu, BACKGROUND) < 36 * 30,
            "the triangles drew nothing",
        )
        assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)
    # And the lobe really is there: a lambert surface differs.
    var plain = List[RasterVertex]()
    for here in physical_pair(STANDARD, 0.4, 0.5):
        plain.append(of_kind(here, LAMBERT, here.normal))
    var flat = render_triangles(
        plain, 36, 30, BACKGROUND, SHADE_LIT, TextureStore(), lighting
    )
    var shiny = render_triangles(
        physical_pair(STANDARD, 0.4, 0.5),
        36,
        30,
        BACKGROUND,
        SHADE_LIT,
        TextureStore(),
        lighting,
    )
    assert_true(count_mismatches(shiny, flat) > 50, "the lobe changed nothing")


def test_both_backends_take_a_graphs_roughness_and_metalness_alike() raises:
    # The graph's roughness and metalness in place of the material's, from
    # the coordinates, on both backends.
    if skipped_for_lack_of_a_gpu("both backends take a graph's roughness"):
        return
    from materials.nodes import METALNESS_NODE, ROUGHNESS_NODE

    var graph = NodeGraph()
    var uv = graph.uv()
    graph.set_output(ROUGHNESS_NODE, graph.swizzle(uv, "x"))
    graph.set_output(METALNESS_NODE, graph.swizzle(uv, "y"))
    var store = NodeProgramStore()
    var id = store.add(graph.compile())
    var corners = with_nodes(
        physical_pair(PHYSICAL, 0.5, 0.5, 1.0, 0.3), id.value
    )
    var lighting = phong_lighting()
    for mode in [SHADE_LIT, SHADE_TEXTURE]:
        var target = RenderTarget(36, 30, BACKGROUND)
        rasterize_all(
            corners, target, mode, TextureStore(), lighting, 1, programs=store
        )
        var cpu = target.resolve()
        var gpu = render_triangles(
            corners,
            36,
            30,
            BACKGROUND,
            mode,
            TextureStore(),
            lighting,
            programs=store,
        )
        assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)


def test_both_backends_take_light_from_another_pass_alike() raises:
    # An irradiance and a radiance that cover a part of the surface's own,
    # from the coordinates, on a matte, a toon and a layered surface.
    if skipped_for_lack_of_a_gpu("both backends take another pass's light"):
        return
    from materials.node_program import (
        INDIRECT_DIFFUSE_NODE,
        INDIRECT_SPECULAR_NODE,
    )

    var graph = NodeGraph()
    var uv = graph.uv()
    var u = graph.swizzle(uv, "x")
    var v = graph.swizzle(uv, "y")
    var half = graph.float(0.5)
    graph.set_output(INDIRECT_DIFFUSE_NODE, graph.join([u, half, v, v]))
    graph.set_output(INDIRECT_SPECULAR_NODE, graph.join([v, u, half, u]))
    graph.set_output(NODES_AO, half)
    var store = NodeProgramStore()
    var id = store.add(graph.compile())
    var lighting = phong_lighting()
    var made = physical_pair(PHYSICAL, 0.5, 0.5, 1.0, 0.3)
    for kind in [PHYSICAL, LAMBERT, TOON]:
        var corners = List[RasterVertex]()
        for here in made:
            corners.append(of_kind(here, kind, here.normal))
        corners = with_nodes(corners^, id.value)
        var target = RenderTarget(36, 30, BACKGROUND)
        rasterize_all(
            corners,
            target,
            SHADE_TEXTURE,
            TextureStore(),
            lighting,
            1,
            programs=store,
        )
        var gpu = render_triangles(
            corners,
            36,
            30,
            BACKGROUND,
            SHADE_TEXTURE,
            TextureStore(),
            lighting,
            programs=store,
        )
        assert_equal(count_mismatches(target.resolve(), gpu, tolerance=1), 0)


def test_both_backends_reflect_a_physical_environment_alike() raises:
    # The split sum, the multiple scattering and the rough reflection read
    # down the cube's chain, on a metal, a dielectric and a coated
    # surface, with the maps that multiply the roughness and metalness.
    if skipped_for_lack_of_a_gpu("both backends reflect physically alike"):
        return
    var lighting = phong_lighting()
    var textures = TextureStore()
    var map = textures.add(a_gpu_data_map())
    var cubes = CubeTextureStore()
    var faces = List[Texture]()
    for color in [
        Color(255, 0, 0),
        Color(0, 255, 0),
        Color(0, 0, 255),
        Color(255, 255, 0),
        Color(0, 255, 255),
        Color(255, 0, 255),
    ]:
        var pixels = List[UInt8]()
        for corner in range(4):
            pixels.append(color.r if corner % 2 == 0 else 0)
            pixels.append(color.g)
            pixels.append(color.b if corner < 2 else 0)
            pixels.append(255)
        faces.append(Texture(2, 2, pixels^, CLAMP, BILINEAR, SRGB, True))
    _ = cubes.add(CubeTexture(faces^))
    var pairs = List[List[RasterVertex]]()
    pairs.append(physical_pair(STANDARD, 0.0, 1.0, env=CubeTextureId(0)))
    pairs.append(physical_pair(STANDARD, 0.5, 0.0, env=CubeTextureId(0)))
    pairs.append(
        physical_pair(PHYSICAL, 0.3, 0.5, 1.0, 0.4, env=CubeTextureId(0))
    )
    pairs.append(
        physical_pair(
            STANDARD,
            1.0,
            1.0,
            env=CubeTextureId(0),
            roughness_map=map,
            metalness_map=map,
            texture=map,
        )
    )
    for index in range(len(pairs)):
        ref corners = pairs[index]
        var target = RenderTarget(36, 30, BACKGROUND)
        rasterize_all(
            corners, target, SHADE_TEXTURE, textures, lighting, cubes=cubes
        )
        var cpu = target.resolve()
        var gpu = render_triangles(
            corners,
            36,
            30,
            BACKGROUND,
            SHADE_TEXTURE,
            textures,
            lighting,
            cubes=cubes,
        )
        assert_true(
            count_background(cpu, BACKGROUND) < 36 * 30,
            "the triangles drew nothing",
        )
        assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)


def test_both_backends_perturb_the_normal_alike() raises:
    # The tangent frame from the derivatives one pixel over and one up,
    # the map's texel through the same footprint, and the bump's slope
    # from three taps: on every kind that reads a normal, on both sides.
    if skipped_for_lack_of_a_gpu("both backends perturb the normal alike"):
        return
    var lighting = phong_lighting()
    var textures = TextureStore()
    var chained = textures.add(a_gpu_data_map())
    var single = textures.add(a_gpu_data_map(False))
    for kind in [LAMBERT, PHONG, TOON, MATCAP, STANDARD]:
        for map in [chained, single]:
            var pairs = List[List[RasterVertex]]()
            var mapped = physical_pair(kind, 0.5, 0.5, normal_map=map)
            var bumped = physical_pair(kind, 0.5, 0.5, bump_map=map)
            if kind != STANDARD:
                for index in range(len(mapped)):
                    mapped[index].roughness = 1
                    mapped[index].metalness = 0
                    bumped[index].roughness = 1
                    bumped[index].metalness = 0
            pairs.append(mapped^)
            pairs.append(bumped^)
            for index in range(len(pairs)):
                ref corners = pairs[index]
                var target = RenderTarget(36, 30, BACKGROUND)
                rasterize_all(
                    corners, target, SHADE_TEXTURE, textures, lighting
                )
                var cpu = target.resolve()
                var gpu = render_triangles(
                    corners,
                    36,
                    30,
                    BACKGROUND,
                    SHADE_TEXTURE,
                    textures,
                    lighting,
                )
                assert_true(
                    count_background(cpu, BACKGROUND) < 36 * 30,
                    "the triangles drew nothing",
                )
                assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)
    # And the maps change the picture: a sheet without one differs.
    var plain = physical_pair(LAMBERT, 1, 0)
    var flat = render_triangles(
        plain, 36, 30, BACKGROUND, SHADE_TEXTURE, textures, lighting
    )
    var tilted = physical_pair(LAMBERT, 1, 0, normal_map=chained)
    var mapped_image = render_triangles(
        tilted, 36, 30, BACKGROUND, SHADE_TEXTURE, textures, lighting
    )
    assert_true(
        count_mismatches(flat, mapped_image) > 50, "the map did nothing"
    )


def test_both_backends_agree_on_a_prepared_physical_scene() raises:
    # A whole frame: a normal-mapped floor, a metal ball under a sky and a
    # coated bumpy ball, prepared once and filled twice.
    if skipped_for_lack_of_a_gpu("both backends agree on a physical scene"):
        return
    var renderer = Renderer(48, 36)
    renderer.set_background(BACKGROUND)
    var assets = Assets()
    var floor = assets.geometries.add(
        plane(Length(12.0, METER), Length(12.0, METER), 4, 4)
    )
    var ball = assets.geometries.add(sphere(Length(0.7, METER), 16, 12))
    var sky = assets.cube_textures.add(a_gpu_cube())
    var map = assets.textures.add(a_gpu_data_map())

    var scene = Scene()
    var ground = Object3D()
    ground.set_position(0, -1.0, 0)
    ground.set_euler(
        Angle(-90.0, DEGREE), Angle(0.0, DEGREE), Angle(0.0, DEGREE)
    )
    var ground_node = scene.add(ground^)
    var left = Object3D()
    left.set_position(-1.0, 0, 0)
    var left_node = scene.add(left^)
    var right = Object3D()
    right.set_position(1.0, 0, -0.4)
    var right_node = scene.add(right^)
    light_the(scene)
    var up = Object3D()
    up.set_position(0, 1, 0)
    var up_node = scene.add(up^)
    scene.add_light(
        hemisphere_light(Color(200, 220, 255), Color(80, 60, 40), up_node, 0.5)
    )
    scene.environment = sky
    scene.update()

    var meshes = List[Mesh]()
    meshes.append(
        Mesh(
            floor,
            assets.materials.add(
                standard_material(
                    Color(200, 200, 200),
                    roughness=0.6,
                    normal_map=map,
                    normal_scale=Vector2(0.8, 0.8),
                    env_map=SCENE_ENVIRONMENT,
                )
            ),
            ground_node,
        )
    )
    meshes.append(
        Mesh(
            ball,
            assets.materials.add(
                standard_material(
                    Color(255, 220, 120),
                    roughness=0.2,
                    metalness=1.0,
                    env_map=sky,
                    roughness_map=map,
                )
            ),
            left_node,
        )
    )
    meshes.append(
        Mesh(
            ball,
            assets.materials.add(
                physical_material(
                    Color(180, 40, 40),
                    roughness=0.5,
                    clearcoat=1.0,
                    clearcoat_roughness=0.2,
                    bump_map=map,
                    bump_scale=0.05,
                    env_map=sky,
                    emissive=Color(20, 0, 0),
                )
            ),
            right_node,
        )
    )

    var camera = PerspectiveCamera(
        Angle(50.0, DEGREE),
        Float32(48) / Float32(36),
        Length(0.5, METER),
        Length(12.0, METER),
    )
    camera.place(Vector3(0.6, 0.8, 3.2), Vector3(0, 0, 0))

    var corners = prepared(renderer, scene, assets, meshes, camera)
    assert_true(len(corners) > 0, "the scene prepared no triangles")
    var lighting = Lighting(
        scene,
        camera.visible_layers(),
        camera_position(scene, camera),
        toward_camera(scene, camera),
        camera_up(scene, camera),
        back=camera_back(scene, camera),
    )
    var cpu = renderer.render(scene, assets, camera)
    var gpu = render_triangles(
        corners,
        48,
        36,
        BACKGROUND,
        SHADE_TEXTURE,
        assets.textures,
        lighting,
        cubes=assets.cube_textures,
    )
    assert_true(
        count_background(cpu, BACKGROUND) < 48 * 36, "the scene drew nothing"
    )
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)


def test_the_gpu_refuses_a_data_map_it_cannot_sample() raises:
    # Each of the four maps: encoded as color, reading its alpha as
    # coverage, or never uploaded, refused before the launch as the host
    # refuses it before the first fragment.
    if skipped_for_lack_of_a_gpu("the gpu refuses a bad data map"):
        return
    var textures = TextureStore()
    var good = textures.add(a_gpu_data_map())
    var encoded = textures.add(
        Texture(
            2,
            2,
            [
                UInt8(128),
                128,
                255,
                255,
                128,
                128,
                255,
                255,
                128,
                128,
                255,
                255,
                128,
                128,
                255,
                255,
            ],
            REPEAT,
            NEAREST,
            SRGB,
            False,
            IGNORED,
        )
    )
    var covered = textures.add(
        Texture(
            2,
            2,
            [
                UInt8(128),
                128,
                255,
                255,
                128,
                128,
                255,
                255,
                128,
                128,
                255,
                255,
                128,
                128,
                255,
                255,
            ],
            REPEAT,
            NEAREST,
            LINEAR,
            False,
            COVERAGE,
        )
    )
    var renderer = GpuRenderer(36, 30)
    renderer.set_textures(textures)
    var target = RenderTarget(36, 30, BACKGROUND)
    for wrong in [encoded, covered, TextureId(9)]:
        var pairs = List[List[RasterVertex]]()
        pairs.append(physical_pair(STANDARD, 1, 0, roughness_map=wrong))
        pairs.append(physical_pair(STANDARD, 1, 0, metalness_map=wrong))
        pairs.append(physical_pair(STANDARD, 1, 0, normal_map=wrong))
        pairs.append(physical_pair(STANDARD, 1, 0, bump_map=wrong))
        for index in range(len(pairs)):
            ref corners = pairs[index]
            with assert_raises():
                renderer.draw(corners, BACKGROUND, SHADE_TEXTURE)
            with assert_raises():
                rasterize_all(corners, target, SHADE_TEXTURE, textures)
            # Not opened under lit shading, so not refused there, unless
            # it was never uploaded at all.
            if wrong != TextureId(9):
                renderer.draw(corners, BACKGROUND, SHADE_LIT)
                rasterize_all(corners, target, SHADE_LIT, textures)
    # One stored as data draws on both.
    renderer.draw(
        physical_pair(STANDARD, 1, 0, normal_map=good),
        BACKGROUND,
        SHADE_TEXTURE,
    )
    rasterize_all(
        physical_pair(STANDARD, 1, 0, normal_map=good),
        target,
        SHADE_TEXTURE,
        textures,
    )


# --- shadows, both backends -------------------------------------------------


def a_shadowed_scene(mut assets: Assets, catcher: Bool = False) raises -> Scene:
    """Return a floor and a block above it under a sun off to one side
    that casts, the block casting and the floor receiving, the floor a
    shadow material when `catcher`; and a spot light from the other side
    that casts too."""
    var scene = Scene()
    var ground = Object3D()
    ground.set_euler(
        Angle(-90.0, DEGREE), Angle(0.0, DEGREE), Angle(0.0, DEGREE)
    )
    var ground_node = scene.add(ground^)
    var lift = Object3D()
    lift.set_position(0, 1.0, 0)
    var lift_node = scene.add(lift^)
    var floor = assets.geometries.add(
        plane(Length(6.0, METER), Length(6.0, METER), 2, 2)
    )
    var block = assets.geometries.add(cube(Length(1.0, METER)))
    var paint = assets.materials.add(Material(Color(200, 200, 200)))
    if catcher:
        paint = assets.materials.add(shadow_material())
    var red = assets.materials.add(
        phong_material(Color(200, 60, 60), specular=Color(80, 80, 80))
    )
    scene.add_mesh(Mesh(floor, paint, ground_node, receive_shadow=True))
    scene.add_mesh(
        Mesh(block, red, lift_node, cast_shadow=True, receive_shadow=True)
    )
    var lamp = Object3D()
    lamp.set_position(-3, 4, 0)
    var lamp_node = scene.add(lamp^)
    var sun = directional_light(Color(255, 250, 240), lamp_node, 2.5)
    sun.cast_shadow = True
    sun.shadow.map_size = 48
    sun.shadow.bias = -0.002
    sun.shadow.radius = 1.5
    scene.add_light(sun)
    var beam = Object3D()
    beam.set_position(2.5, 4, 1)
    var beam_node = scene.add(beam^)
    var spot = spot_light(
        Color(200, 220, 255), beam_node, 30.0, angle=Angle(45.0, DEGREE)
    )
    spot.cast_shadow = True
    spot.shadow.map_size = 32
    spot.shadow.normal_bias = 0.02
    scene.add_light(spot)
    scene.add_light(ambient_light(Color(255, 255, 255), 0.15))
    scene.update()
    return scene^


def test_both_backends_agree_on_a_shadowed_scene() raises:
    # Two maps, nine taps each, a bias on one and a normal bias on the
    # other, read by a lambert floor and a phong block: the kernel calls
    # the host's own five functions and must reach the same pixels.
    if skipped_for_lack_of_a_gpu("both backends agree on a shadowed scene"):
        return
    for catcher in [False, True]:
        var assets = Assets()
        var scene = a_shadowed_scene(assets, catcher)
        var renderer = Renderer(48, 36)
        renderer.set_background(BACKGROUND)
        var camera = PerspectiveCamera(
            Angle(45.0, DEGREE),
            Float32(48) / Float32(36),
            Length(0.1, METER),
            Length(50.0, METER),
        )
        camera.place(Vector3(1, 5, 5), Vector3(0, 0, 0))
        var corners = renderer.prepare(scene, assets, camera)
        var lighting = Lighting(
            scene,
            camera.visible_layers(),
            camera_position(scene, camera),
            toward_camera(scene, camera),
            camera_up(scene, camera),
            back=camera_back(scene, camera),
            shadows=renderer.shadow_maps(scene, assets),
        )
        var cpu = renderer.render(scene, assets, camera)
        var gpu = render_triangles(
            corners, 48, 36, BACKGROUND, SHADE_LIT, TextureStore(), lighting
        )
        assert_true(
            count_background(cpu, BACKGROUND) < 48 * 36,
            "the scene drew nothing",
        )
        assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)
        # And the shadow is there: the same scene with the lights not
        # casting differs.
        scene.lights[0].cast_shadow = False
        scene.lights[1].cast_shadow = False
        var unshadowed = renderer.render(scene, assets, camera)
        assert_true(count_mismatches(cpu, unshadowed) > 20, "no shadow fell")


def every_kind_of_caster(mut assets: Assets) raises -> Scene:
    """Return a floor drawn as an instanced mesh that receives, under a
    skinned block, a batched ball, an LOD's ball and a translucent block
    that all cast, with a sun and a bulb that cast."""
    var scene = Scene()
    var root = scene.add(Object3D())
    var lift = Object3D()
    lift.set_position(0, 1.0, 0)
    var lift_node = scene.add(lift^)
    var aside = Object3D()
    aside.set_position(1.4, 0.6, -1)
    var aside_node = scene.add(aside^)
    var floor = assets.geometries.add(
        plane(Length(6.0, METER), Length(6.0, METER), 2, 2)
    )
    var ball = assets.geometries.add(sphere(Length(0.5, METER), 12, 8))
    var paint = assets.materials.add(Material(Color(200, 200, 200)))
    var red = assets.materials.add(
        phong_material(Color(200, 60, 60), specular=Color(80, 80, 80))
    )
    var glass = assets.materials.add(
        Material(Color(90, 200, 250), opacity=0.5, transparent=True)
    )
    var ground = InstancedMesh(floor, paint, root, 1, receive_shadow=True)
    ground.set_matrix_at(0, rotation_x(Angle(-90.0, DEGREE)))
    scene.add_instanced_mesh(ground^)
    # A block the first bone carries a meter up.
    var block = cube(Length(1.0, METER))
    var count = block.attribute_view(String(POSITION)).count()
    var first = List[Float32]()
    var second = List[Float32]()
    for _ in range(count):
        first.extend([Float32(0), 0, 0, 0])
        second.extend([Float32(1), 0, 0, 0])
    block.set_attribute(String(SKIN_INDEX), BufferAttribute(first^, 4))
    block.set_attribute(String(SKIN_WEIGHT), BufferAttribute(second^, 4))
    scene.add_skinned_mesh(
        SkinnedMesh(
            assets.geometries.add(block^),
            red,
            root,
            Skeleton([Bone(lift_node, Matrix4())]),
            cast_shadow=True,
            receive_shadow=True,
        )
    )
    var batch = BatchedMesh(red, root, cast_shadow=True, receive_shadow=True)
    _ = batch.add_instance(ball, translation(-1.5, 0.6, 1))
    scene.add_batched_mesh(batch^)
    # An LOD's level is a node, casting and receiving by its mesh.
    var level = scene.add(Object3D())
    scene.add_mesh(
        Mesh(ball, red, level, cast_shadow=True, receive_shadow=True)
    )
    var lod = Lod(aside_node)
    lod.add_level(level)
    scene.add_lod(lod^)
    var pane = Object3D()
    pane.set_position(-0.5, 2.2, 1.2)
    scene.add_mesh(
        Mesh(
            assets.geometries.add(cube(Length(0.6, METER))),
            glass,
            scene.add(pane^),
            cast_shadow=True,
        )
    )
    var lamp = Object3D()
    lamp.set_position(-3, 4, 0)
    var sun = directional_light(Color(255, 250, 240), scene.add(lamp^), 2.5)
    sun.cast_shadow = True
    sun.shadow.map_size = 48
    sun.shadow.bias = -0.002
    scene.add_light(sun)
    var bulb_at = Object3D()
    bulb_at.set_position(2, 3, 1)
    var bulb = point_light(Color(255, 240, 220), scene.add(bulb_at^), 30.0)
    bulb.cast_shadow = True
    bulb.shadow.map_size = 16
    bulb.shadow.bias = -0.005
    scene.add_light(bulb)
    scene.add_light(ambient_light(Color(255, 255, 255), 0.15))
    scene.update()
    return scene^


def test_both_backends_agree_on_the_shadows_of_every_kind() raises:
    # A skinned block, a batched ball, an LOD's ball and a translucent
    # block cast onto an instanced floor that receives, from a sun and a
    # bulb: the host draws the maps, and the kernel reads them for each
    # kind as the host does.
    if skipped_for_lack_of_a_gpu("both backends agree on every kind's shadow"):
        return
    var assets = Assets()
    var scene = every_kind_of_caster(assets)
    var renderer = Renderer(48, 36)
    renderer.set_background(BACKGROUND)
    var camera = PerspectiveCamera(
        Angle(45.0, DEGREE),
        Float32(48) / Float32(36),
        Length(0.1, METER),
        Length(50.0, METER),
    )
    camera.place(Vector3(1, 5, 5), Vector3(0, 0, 0))
    var corners = renderer.prepare(scene, assets, camera)
    var lighting = Lighting(
        scene,
        camera.visible_layers(),
        camera_position(scene, camera),
        toward_camera(scene, camera),
        camera_up(scene, camera),
        back=camera_back(scene, camera),
        shadows=renderer.shadow_maps(scene, assets),
    )
    var cpu = renderer.render(scene, assets, camera)
    var gpu = render_triangles(
        corners, 48, 36, BACKGROUND, SHADE_LIT, TextureStore(), lighting
    )
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)
    # And the shadows are there: with the lights not casting, the
    # picture changes.
    scene.lights[0].cast_shadow = False
    scene.lights[1].cast_shadow = False
    var unshadowed = renderer.render(scene, assets, camera)
    assert_true(count_mismatches(cpu, unshadowed) > 20, "no shadow fell")


def test_both_backends_add_the_bias_before_the_far_plane() raises:
    # The sun's far plane cuts the floor, and a large negative bias pulls
    # a band past it back into the map, as three.js's `getShadow` adds
    # the bias first. The kernel tests the same biased depth.
    if skipped_for_lack_of_a_gpu("both backends add the bias first"):
        return
    var assets = Assets()
    var scene = a_shadowed_scene(assets)
    scene.lights[0].shadow.far = Length(5.5, METER)
    scene.lights[0].shadow.bias = -0.05
    var renderer = Renderer(48, 36)
    renderer.set_background(BACKGROUND)
    var camera = PerspectiveCamera(
        Angle(45.0, DEGREE),
        Float32(48) / Float32(36),
        Length(0.1, METER),
        Length(50.0, METER),
    )
    camera.place(Vector3(1, 5, 5), Vector3(0, 0, 0))
    var corners = renderer.prepare(scene, assets, camera)
    var lighting = Lighting(
        scene,
        camera.visible_layers(),
        camera_position(scene, camera),
        toward_camera(scene, camera),
        camera_up(scene, camera),
        shadows=renderer.shadow_maps(scene, assets),
    )
    var cpu = renderer.render(scene, assets, camera)
    var gpu = render_triangles(
        corners, 48, 36, BACKGROUND, SHADE_LIT, TextureStore(), lighting
    )
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)


def a_bulb_and_slide_scene(mut assets: Assets) raises -> Scene:
    """Return a floor under a phong block and a standard and a toon ball,
    all casting, with a bulb off to one side casting through its six
    faces, and a spot light from the other side projecting a checkerboard
    and casting too."""
    var scene = Scene()
    var ground = Object3D()
    ground.set_euler(
        Angle(-90.0, DEGREE), Angle(0.0, DEGREE), Angle(0.0, DEGREE)
    )
    var ground_node = scene.add(ground^)
    var lift = Object3D()
    lift.set_position(0, 1.0, 0)
    var lift_node = scene.add(lift^)
    var left = Object3D()
    left.set_position(-1.5, 0.6, 1)
    var left_node = scene.add(left^)
    var right = Object3D()
    right.set_position(1.4, 0.5, -1)
    var right_node = scene.add(right^)
    var floor = assets.geometries.add(
        plane(Length(6.0, METER), Length(6.0, METER), 2, 2)
    )
    var block = assets.geometries.add(cube(Length(1.0, METER)))
    var ball = assets.geometries.add(sphere(Length(0.5, METER), 12, 8))
    var paint = assets.materials.add(Material(Color(200, 200, 200)))
    var red = assets.materials.add(
        phong_material(Color(200, 60, 60), specular=Color(80, 80, 80))
    )
    var metal = assets.materials.add(
        standard_material(Color(180, 200, 220), roughness=0.4, metalness=0.3)
    )
    var cartoon = assets.materials.add(toon_material(Color(90, 200, 120)))
    scene.add_mesh(Mesh(floor, paint, ground_node, receive_shadow=True))
    scene.add_mesh(
        Mesh(block, red, lift_node, cast_shadow=True, receive_shadow=True)
    )
    scene.add_mesh(
        Mesh(ball, metal, left_node, cast_shadow=True, receive_shadow=True)
    )
    scene.add_mesh(
        Mesh(ball, cartoon, right_node, cast_shadow=True, receive_shadow=True)
    )
    var lamp = Object3D()
    lamp.set_position(-2, 3, 1)
    var lamp_node = scene.add(lamp^)
    var bulb = point_light(Color(255, 240, 220), lamp_node, 40.0)
    bulb.cast_shadow = True
    bulb.shadow.map_size = 16
    bulb.shadow.bias = -0.005
    bulb.shadow.normal_bias = 0.01
    bulb.shadow.radius = 1.5
    scene.add_light(bulb)
    var beam_at = Object3D()
    beam_at.set_position(2.5, 4, 1)
    var beam_node = scene.add(beam_at^)
    var spot = spot_light(
        Color(255, 255, 255), beam_node, 40.0, angle=Angle(45.0, DEGREE)
    )
    spot.map = assets.textures.add(
        checkerboard(
            16,
            4,
            Color(250, 220, 120),
            Color(40, 80, 200),
            REPEAT,
            BILINEAR,
            mipmapped=True,
        )
    )
    spot.cast_shadow = True
    spot.shadow.map_size = 8
    spot.shadow.normal_bias = 0.02
    scene.add_light(spot)
    scene.add_light(ambient_light(Color(255, 255, 255), 0.15))
    scene.update()
    return scene^


def test_both_backends_agree_on_a_cube_shadow_and_a_spot_lights_map() raises:
    # Six faces read by nine taps along directions near a seam, and a
    # checkerboard projected through a casting spot light, on a lambert
    # floor, a phong block, a standard ball and a toon ball: the kernel
    # calls the host's own functions and must reach the same pixels.
    if skipped_for_lack_of_a_gpu(
        "both backends agree on a cube shadow and a spot light's map"
    ):
        return
    var assets = Assets()
    var scene = a_bulb_and_slide_scene(assets)
    var renderer = Renderer(48, 36)
    renderer.set_background(BACKGROUND)
    var camera = PerspectiveCamera(
        Angle(45.0, DEGREE),
        Float32(48) / Float32(36),
        Length(0.1, METER),
        Length(50.0, METER),
    )
    camera.place(Vector3(1, 5, 5), Vector3(0, 0, 0))
    var corners = renderer.prepare(scene, assets, camera)
    var lighting = Lighting(
        scene,
        camera.visible_layers(),
        camera_position(scene, camera),
        toward_camera(scene, camera),
        camera_up(scene, camera),
        back=camera_back(scene, camera),
        shadows=renderer.shadow_maps(scene, assets),
        spot_maps=renderer.spot_light_maps(scene, assets),
    )
    var cpu = renderer.render(scene, assets, camera)
    var gpu = render_triangles(
        corners, 48, 36, BACKGROUND, SHADE_TEXTURE, assets.textures, lighting
    )
    assert_true(
        count_background(cpu, BACKGROUND) < 48 * 36,
        "the scene drew nothing",
    )
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)
    # And both are there: without the cube, or without the map, the
    # picture changes.
    scene.lights[0].cast_shadow = False
    assert_true(
        count_mismatches(cpu, renderer.render(scene, assets, camera)) > 20,
        "no cube shadow fell",
    )
    scene.lights[0].cast_shadow = True
    scene.lights[1].map = NO_TEXTURE
    assert_true(
        count_mismatches(cpu, renderer.render(scene, assets, camera)) > 20,
        "no map was projected",
    )


def test_both_backends_agree_under_every_shadow_map_type() raises:
    # The basic tap, the sixteen soft taps and the variance map's linear
    # read and bound, from a sun, a spot light and a bulb's cube: the
    # kernel calls the host's own functions and must reach the same
    # pixels under each of three.js's four types.
    if skipped_for_lack_of_a_gpu(
        "both backends agree under every shadow map type"
    ):
        return
    var camera = PerspectiveCamera(
        Angle(45.0, DEGREE),
        Float32(48) / Float32(36),
        Length(0.1, METER),
        Length(50.0, METER),
    )
    camera.place(Vector3(1, 5, 5), Vector3(0, 0, 0))
    for kind in [
        BASIC_SHADOW_MAP,
        PCF_SHADOW_MAP,
        PCF_SOFT_SHADOW_MAP,
        VSM_SHADOW_MAP,
    ]:
        for bulb in [False, True]:
            var assets = Assets()
            var scene = a_shadowed_scene(assets)
            if bulb:
                scene = a_bulb_and_slide_scene(assets)
            var renderer = Renderer(48, 36)
            renderer.set_background(BACKGROUND)
            renderer.shadow_map_type = kind
            var corners = renderer.prepare(scene, assets, camera)
            var lighting = Lighting(
                scene,
                camera.visible_layers(),
                camera_position(scene, camera),
                toward_camera(scene, camera),
                camera_up(scene, camera),
                back=camera_back(scene, camera),
                shadows=renderer.shadow_maps(scene, assets),
                spot_maps=renderer.spot_light_maps(scene, assets),
            )
            var cpu = renderer.render(scene, assets, camera)
            var gpu = render_triangles(
                corners,
                48,
                36,
                BACKGROUND,
                SHADE_TEXTURE,
                assets.textures,
                lighting,
            )
            assert_true(
                count_background(cpu, BACKGROUND) < 48 * 36,
                "the scene drew nothing",
            )
            assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)
            # And the shadow is there.
            scene.lights[0].cast_shadow = False
            scene.lights[1].cast_shadow = False
            assert_true(
                count_mismatches(cpu, renderer.render(scene, assets, camera))
                > 20,
                "no shadow fell",
            )


def test_both_backends_agree_on_a_shadow_nodes_cascades() raises:
    # A `CSMShadowNode`'s three cascade lights over the bulb and slide
    # scene, with and without fade. Both rasterizers take the camera's
    # near plane from the depth and weigh the cascades by the host's own
    # `csm_node_reach`.
    if skipped_for_lack_of_a_gpu(
        "both backends agree on a shadow node's cascades"
    ):
        return
    var camera = PerspectiveCamera(
        Angle(45.0, DEGREE),
        Float32(48) / Float32(36),
        Length(0.5, METER),
        Length(14.0, METER),
    )
    camera.place(Vector3(1, 5, 5), Vector3(0, 0, 0))
    for fade in [False, True]:
        for kind in [PCF_SHADOW_MAP, BASIC_SHADOW_MAP]:
            var assets = Assets()
            var scene = a_bulb_and_slide_scene(assets)
            scene.lights[0].shadow.intensity = 0.6
            scene.lights[1].shadow.intensity = 0.3
            var high = Object3D()
            high.set_position(-4, 8, -3)
            var sun = directional_light(
                Color(255, 240, 220), scene.add(high^), 1.5
            )
            sun.cast_shadow = True
            sun.shadow.map_size = 24
            sun.shadow.near = Length(0.5, METER)
            sun.shadow.far = Length(40.0, METER)
            sun.shadow.intensity = 0.8
            var csm = CSMShadowNode(
                scene, camera, sun, light_margin=Length(10.0, METER)
            )
            csm.fade = fade
            csm.update_frustums(scene, camera)
            csm.update(scene, camera)
            var renderer = Renderer(48, 36)
            renderer.set_background(BACKGROUND)
            renderer.shadow_map_type = kind
            var corners = renderer.prepare(scene, assets, camera)
            var lighting = Lighting(
                scene,
                camera.visible_layers(),
                camera_position(scene, camera),
                toward_camera(scene, camera),
                camera_up(scene, camera),
                back=camera_back(scene, camera),
                shadows=renderer.shadow_maps(scene, assets),
                spot_maps=renderer.spot_light_maps(scene, assets),
            )
            var cpu = renderer.render(scene, assets, camera)
            var gpu = render_triangles(
                corners,
                48,
                36,
                BACKGROUND,
                SHADE_TEXTURE,
                assets.textures,
                lighting,
            )
            assert_true(
                count_background(cpu, BACKGROUND) < 48 * 36,
                "the scene drew nothing",
            )
            assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)


def test_both_backends_agree_on_cascades_and_shadow_intensity() raises:
    # A CSM's three lights over the bulb and slide scene, with and without
    # fade, every map at a partial intensity: the phong, standard, toon
    # and lambert sums each weigh the cascades by the host's own
    # `cascade_reach` and `shadow_strength`.
    if skipped_for_lack_of_a_gpu(
        "both backends agree on cascades and shadow intensity"
    ):
        return
    var camera = PerspectiveCamera(
        Angle(45.0, DEGREE),
        Float32(48) / Float32(36),
        Length(0.5, METER),
        Length(14.0, METER),
    )
    camera.place(Vector3(1, 5, 5), Vector3(0, 0, 0))
    for fade in [False, True]:
        for kind in [PCF_SHADOW_MAP, BASIC_SHADOW_MAP]:
            var assets = Assets()
            var scene = a_bulb_and_slide_scene(assets)
            scene.lights[0].shadow.intensity = 0.6
            scene.lights[1].shadow.intensity = 0.3
            var csm = CSM(
                scene,
                camera,
                shadow_map_size=24,
                light_intensity=1.5,
                light_near=Length(0.5, METER),
                light_far=Length(40.0, METER),
                light_margin=Length(10.0, METER),
            )
            csm.fade = fade
            csm.update_frustums(scene, camera)
            csm.update(scene, camera)
            for index in range(3):
                scene.lights[csm.lights[index]].shadow.intensity = 0.8
            var renderer = Renderer(48, 36)
            renderer.set_background(BACKGROUND)
            renderer.shadow_map_type = kind
            var corners = renderer.prepare(scene, assets, camera)
            var lighting = Lighting(
                scene,
                camera.visible_layers(),
                camera_position(scene, camera),
                toward_camera(scene, camera),
                camera_up(scene, camera),
                back=camera_back(scene, camera),
                shadows=renderer.shadow_maps(scene, assets),
                spot_maps=renderer.spot_light_maps(scene, assets),
            )
            var cpu = renderer.render(scene, assets, camera)
            var gpu = render_triangles(
                corners,
                48,
                36,
                BACKGROUND,
                SHADE_TEXTURE,
                assets.textures,
                lighting,
            )
            assert_true(
                count_background(cpu, BACKGROUND) < 48 * 36,
                "the scene drew nothing",
            )
            assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)


def test_a_spot_lights_map_must_be_uploaded() raises:
    # The kernel samples the map through the texture table, so a map past
    # what was uploaded is refused before the launch.
    if skipped_for_lack_of_a_gpu("a spot light's map must be uploaded"):
        return
    var assets = Assets()
    var scene = a_bulb_and_slide_scene(assets)
    var renderer = Renderer(24, 18)
    var lighting = Lighting(
        scene, spot_maps=renderer.spot_light_maps(scene, assets)
    )
    var device = GpuRenderer(24, 18)
    with assert_raises():
        device.draw(data_pair(LAMBERT), BACKGROUND, SHADE_LIT, lighting)


def with_a_rectangle(
    mut scene: Scene, x: Float32, y: Float32, z: Float32
) raises:
    """Add a warm two-by-one-meter rectangle of light at a point, shining
    down -z, to a scene."""
    var lamp = Object3D()
    lamp.set_position(x, y, z)
    var node = scene.add(lamp^)
    scene.add_light(
        rect_area_light(
            Color(255, 220, 180),
            node,
            1.5,
            Length(2.0, METER),
            Length(1.0, METER),
        )
    )


def test_both_backends_agree_on_a_rectangle_of_light() raises:
    # The tables looked up in the buffer, the corners taken through the
    # frame and the transform, the edges summed and clipped: the kernel
    # calls the host's own functions and must reach the same pixels, on
    # a rough dielectric, a half metal and a smooth coated surface, with
    # the other lights there as well.
    if skipped_for_lack_of_a_gpu("both backends agree on a rectangle of light"):
        return
    var scene = Scene()
    var sun = Object3D()
    sun.set_position(0.4, 0.8, 0.6)
    var sun_node = scene.add(sun^)
    scene.add_light(directional_light(Color(255, 250, 240), sun_node, 0.4))
    with_a_rectangle(scene, 0.3, -0.2, 1.2)
    with_a_rectangle(scene, -1.0, 0.8, 0.9)
    scene.add_light(ambient_light(Color(255, 255, 255), 0.1))
    scene.update()
    var lighting = Lighting(
        scene, Layers.all(), Vector3(0, 0, 3), ltc=load_ltc_tables()
    )
    var pairs = List[List[RasterVertex]]()
    pairs.append(physical_pair(STANDARD, 1.0, 0.0))
    pairs.append(physical_pair(STANDARD, 0.4, 0.5))
    pairs.append(physical_pair(PHYSICAL, 0.1, 1.0, 1.0, 0.1))
    for index in range(len(pairs)):
        ref corners = pairs[index]
        var target = RenderTarget(36, 30, BACKGROUND)
        rasterize_all(corners, target, SHADE_LIT, TextureStore(), lighting)
        var cpu = target.resolve()
        var gpu = render_triangles(
            corners, 36, 30, BACKGROUND, SHADE_LIT, TextureStore(), lighting
        )
        assert_true(
            count_background(cpu, BACKGROUND) < 36 * 30,
            "the triangles drew nothing",
        )
        assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)
    # And the rectangles are there: without them the pixels differ.
    var without = Scene()
    var lone = Object3D()
    lone.set_position(0.4, 0.8, 0.6)
    var lone_node = without.add(lone^)
    without.add_light(directional_light(Color(255, 250, 240), lone_node, 0.4))
    without.add_light(ambient_light(Color(255, 255, 255), 0.1))
    without.update()
    var dim = render_triangles(
        physical_pair(STANDARD, 0.4, 0.5),
        36,
        30,
        BACKGROUND,
        SHADE_LIT,
        TextureStore(),
        Lighting(without, Layers.all(), Vector3(0, 0, 3)),
    )
    var glowing = render_triangles(
        physical_pair(STANDARD, 0.4, 0.5),
        36,
        30,
        BACKGROUND,
        SHADE_LIT,
        TextureStore(),
        lighting,
    )
    assert_true(
        count_mismatches(glowing, dim) > 50, "the rectangles changed nothing"
    )


# --- depth, color and stencil state ------------------------------------------


def _stencil_mask(reference: Int) -> RasterState:
    """Return a state that writes `reference` wherever it is drawn, and
    no color and no depth: a mask pass."""
    return RasterState(
        depth_write=False,
        color_write=False,
        stencil_write=True,
        stencil_ref=reference,
        stencil_z_pass=REPLACE_STENCIL_OP,
    )


def _stenciled(
    x: Float32,
    y: Float32,
    z: Float32,
    color: Color,
    state: RasterState,
    blend: Blending = OPAQUE,
    alpha_test: Float32 = 0,
    size: Float32 = 0,
) -> RasterVertex:
    """Return an unlit corner, end or point under a depth, color and
    stencil state."""
    return RasterVertex(
        x,
        y,
        z,
        1,
        FloatColor(of=color),
        blend=blend,
        kind=BASIC,
        alpha_test=alpha_test,
        point_size=size,
        state=state,
    )


def test_both_backends_agree_on_depth_color_and_stencil_state() raises:
    # A mask pass over the left half, a surface drawn only inside it, one
    # drawn only behind it, one that writes no color, an alpha-tested
    # counter behind, then a line and a point under their own states: every
    # rule of `render.raster_state`, walked by both backends.
    if skipped_for_lack_of_a_gpu("both backends agree on stencil state"):
        return
    var corners = List[RasterVertex]()

    def add(
        mut corners: List[RasterVertex],
        right: Float32,
        z: Float32,
        color: Color,
        state: RasterState,
        alpha_test: Float32 = 0,
    ):
        corners.append(
            _stenciled(-1, -1, z, color, state, alpha_test=alpha_test)
        )
        corners.append(
            _stenciled(right, -1, z, color, state, alpha_test=alpha_test)
        )
        corners.append(
            _stenciled(-1, 40, z, color, state, alpha_test=alpha_test)
        )

    add(corners, 18, 0.5, Color(255, 255, 255), _stencil_mask(1))
    add(
        corners,
        40,
        0.5,
        Color(255, 0, 0),
        RasterState(
            stencil_write=True, stencil_func=EQUAL_STENCIL_FUNC, stencil_ref=1
        ),
    )
    add(
        corners,
        40,
        0.75,
        Color(0, 0, 255),
        RasterState(depth_func=GREATER_DEPTH),
    )
    add(corners, 12, 0.25, Color(0, 255, 0), RasterState(color_write=False))
    add(
        corners,
        40,
        0.9,
        Color(0, 255, 0, 100),
        RasterState(stencil_write=True, stencil_z_fail=INCREMENT_STENCIL_OP),
        alpha_test=0.5,
    )
    add(
        corners,
        40,
        0.1,
        Color(255, 255, 0),
        RasterState(
            stencil_write=True, stencil_func=EQUAL_STENCIL_FUNC, stencil_ref=2
        ),
    )
    var lines = List[RasterVertex]()
    var hidden = RasterState(depth_test=False)
    lines.append(_stenciled(0, 5.5, 0.95, Color(255, 0, 255), hidden))
    lines.append(_stenciled(16, 5.5, 0.95, Color(255, 0, 255), hidden))
    var points = List[RasterVertex]()
    points.append(
        _stenciled(
            8,
            10,
            0.95,
            Color(0, 255, 255),
            RasterState(
                depth_test=False,
                stencil_write=True,
                stencil_func=EQUAL_STENCIL_FUNC,
                stencil_ref=1,
            ),
            size=6,
        )
    )
    var gpu = render_triangles(
        corners, 16, 16, BACKGROUND, lines=lines, points=points
    )
    var target = RenderTarget(16, 16, BACKGROUND)
    rasterize_all(corners, target)
    rasterize_lines_all(lines, target)
    rasterize_points_all(points, target)
    var cpu = target.resolve()
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)
    # And the depth each left: none where only the mask, the color-less
    # surface's own where it hid what was behind.
    for y in range(16):
        for x in range(16):
            var left = cpu.depth_at(x, y)
            var right = gpu.depth_at(x, y)
            if left == inf[DType.float32]():
                assert_equal(right, left)
            else:
                assert_almost_equal(right, left, atol=Float64(1e-5))


def test_both_backends_agree_on_a_stencil_mask_and_a_polygon_offset() raises:
    # Through the renderer: a mask quad, a larger quad drawn only inside
    # it, and two coplanar quads the polygon offset settles.
    if skipped_for_lack_of_a_gpu("both backends agree on a stencil mask"):
        return
    var assets = Assets()
    var scene = Scene()
    var small = assets.geometries.add(
        plane(Length(1.0, METER), Length(1.0, METER))
    )
    var large = assets.geometries.add(
        plane(Length(2.0, METER), Length(2.0, METER))
    )
    var mask = Material(Color(255, 255, 255), kind=BASIC)
    mask.color_write = False
    mask.depth_write = False
    mask.stencil_write = True
    mask.stencil_ref = 1
    mask.stencil_z_pass = REPLACE_STENCIL_OP
    var shown = Material(Color(255, 0, 0), kind=BASIC)
    shown.stencil_write = True
    shown.stencil_func = EQUAL_STENCIL_FUNC
    shown.stencil_ref = 1
    var pulled = Material(Color(0, 0, 255), kind=BASIC)
    pulled.polygon_offset = True
    pulled.polygon_offset_factor = -1
    pulled.polygon_offset_units = -4
    var first = scene.add(Object3D())
    var second = scene.add(Object3D())
    scene.node(second).set_position(0, 0, -0.5)
    scene.node(second).render_order = 1
    var third = scene.add(Object3D())
    scene.node(third).set_position(0.75, 0.75, 0.25)
    scene.add_mesh(Mesh(small, assets.materials.add(mask), first))
    scene.add_mesh(Mesh(large, assets.materials.add(shown), second))
    scene.add_mesh(
        Mesh(
            small,
            assets.materials.add(Material(Color(0, 255, 0), kind=BASIC)),
            third,
        )
    )
    scene.add_mesh(Mesh(small, assets.materials.add(pulled), third))
    scene.update()
    var camera = PerspectiveCamera(
        Angle(45.0, DEGREE), 1.0, Length(0.1, METER), Length(100.0, METER)
    )
    camera.place(Vector3(0, 0, 4), Vector3(0, 0, 0))
    var renderer = Renderer(32, 32)
    renderer.set_background(BACKGROUND)
    var cpu = renderer.render(scene, assets, camera)
    var frame = renderer.prepare_frame(scene, assets, camera)
    var device = GpuRenderer(32, 32)
    device.draw(
        frame.whole_corners(),
        BACKGROUND,
        SHADE_TEXTURE,
        Lighting(scene),
        FogView(scene.fog),
        NO_TONE_MAPPING,
        1.0,
        frame.segments,
        frame.draws,
    )
    var gpu = device.read_back()
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)
    assert_equal(cpu.get_pixel(16, 16).r, 255)


# --- ambient occlusion and light maps ---------------------------------------


def baked_pair(
    kind: MaterialKind,
    ao_map: TextureId,
    light_map: TextureId,
    env: CubeTextureId = NO_CUBE_TEXTURE,
) -> List[RasterVertex]:
    """Return `physical_pair` with an ao map and a light map, sampled at
    second coordinates that run across the pair the other way round from
    the first, so reading the wrong pair shows."""
    var corners = physical_pair(
        kind,
        Float32(0.4) if kind.is_physical() else Float32(1),
        Float32(0.3) if kind.is_physical() else Float32(0),
        env=env,
    )
    for index in range(len(corners)):
        corners[index].u1 = 1 - corners[index].u
        corners[index].v1 = corners[index].v * 2
        corners[index].ao_map = ao_map
        corners[index].ao_map_intensity = 0.8
        corners[index].light_map = light_map
        corners[index].light_map_intensity = 1.5
    return corners^


def test_both_backends_occlude_and_bake_alike() raises:
    # The ao map's red through three.js's `aomap_fragment`, the light map
    # joined to the indirect light, and the specular occlusion of a
    # reflection, sampled at the second coordinates with and without a
    # chain: on every kind that has an indirect term.
    if skipped_for_lack_of_a_gpu("both backends occlude and bake alike"):
        return
    var lighting = phong_lighting()
    var textures = TextureStore()
    var chained = textures.add(a_gpu_data_map())
    var single = textures.add(a_gpu_data_map(False))
    var cubes = CubeTextureStore()
    _ = cubes.add(a_gpu_cube())
    for kind in [BASIC, LAMBERT, PHONG, TOON, STANDARD, PHYSICAL]:
        var pairs = List[List[RasterVertex]]()
        pairs.append(baked_pair(kind, chained, NO_TEXTURE))
        pairs.append(baked_pair(kind, NO_TEXTURE, single))
        pairs.append(baked_pair(kind, single, chained))
        if kind.is_physical():
            pairs.append(
                baked_pair(kind, chained, chained, env=CubeTextureId(0))
            )
        for index in range(len(pairs)):
            ref corners = pairs[index]
            var target = RenderTarget(36, 30, BACKGROUND)
            rasterize_all(
                corners, target, SHADE_TEXTURE, textures, lighting, cubes=cubes
            )
            var cpu = target.resolve()
            var gpu = render_triangles(
                corners,
                36,
                30,
                BACKGROUND,
                SHADE_TEXTURE,
                textures,
                lighting,
                cubes=cubes,
            )
            assert_true(
                count_background(cpu, BACKGROUND) < 36 * 30,
                "the triangles drew nothing",
            )
            assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)
    # And the maps change the picture: a sheet without them differs.
    var plain = render_triangles(
        baked_pair(LAMBERT, NO_TEXTURE, NO_TEXTURE),
        36,
        30,
        BACKGROUND,
        SHADE_TEXTURE,
        textures,
        lighting,
    )
    var baked = render_triangles(
        baked_pair(LAMBERT, chained, chained),
        36,
        30,
        BACKGROUND,
        SHADE_TEXTURE,
        textures,
        lighting,
    )
    assert_true(count_mismatches(plain, baked) > 50, "the maps did nothing")


def test_both_backends_refuse_a_baked_map_stored_the_wrong_way() raises:
    # The host's two rules, asked before the launch.
    if skipped_for_lack_of_a_gpu("both backends refuse a wrong baked map"):
        return
    var textures = TextureStore()
    var encoded = textures.add(
        Texture(1, 1, [UInt8(255), 255, 255, 255], REPEAT, NEAREST, SRGB, False)
    )
    with assert_raises(contains="An ao map"):
        _ = render_triangles(
            baked_pair(LAMBERT, encoded, NO_TEXTURE),
            36,
            30,
            BACKGROUND,
            SHADE_TEXTURE,
            textures,
        )
    with assert_raises(contains="A light map must ignore"):
        _ = render_triangles(
            baked_pair(LAMBERT, NO_TEXTURE, encoded),
            36,
            30,
            BACKGROUND,
            SHADE_TEXTURE,
            textures,
        )
    with assert_raises(contains="has not been uploaded"):
        _ = render_triangles(
            baked_pair(LAMBERT, TextureId(7), NO_TEXTURE),
            36,
            30,
            BACKGROUND,
            SHADE_TEXTURE,
            textures,
        )


def test_both_backends_agree_under_every_depth_mode() raises:
    # A near square over a far one, a line behind the near one and a
    # point in front of it, under the standard, the logarithmic and the
    # reversed depth: the same pixels and the same stored depth on both
    # backends, the clear included.
    if skipped_for_lack_of_a_gpu("both backends agree under every depth mode"):
        return
    var assets = Assets()
    var scene = Scene()
    var small = assets.geometries.add(
        plane(Length(1.0, METER), Length(1.0, METER))
    )
    var large = assets.geometries.add(
        plane(Length(2.0, METER), Length(2.0, METER))
    )
    var near = scene.add(Object3D())
    scene.node(near).set_position(0, 0, 0.5)
    var far = scene.add(Object3D())
    scene.node(far).set_position(0, 0, -0.5)
    scene.node(far).render_order = 1
    scene.add_mesh(
        Mesh(
            small,
            assets.materials.add(Material(Color(0, 255, 0), kind=BASIC)),
            near,
        )
    )
    scene.add_mesh(
        Mesh(
            large,
            assets.materials.add(Material(Color(0, 0, 255), kind=BASIC)),
            far,
        )
    )
    var segment = BufferGeometry()
    segment.set_attribute(
        POSITION, BufferAttribute([Float32(-2), 0.1, 0, 2, 0.1, 0], 3)
    )
    scene.add_line(
        Line(
            assets.geometries.add(segment^),
            assets.materials.add(Material(Color(255, 0, 0), kind=BASIC)),
            far,
            mode=SEGMENTS,
        )
    )
    var dot = BufferGeometry()
    dot.set_attribute(POSITION, BufferAttribute([Float32(0.3), 0.3, 1.5], 3))
    scene.add_points(
        Points(
            assets.geometries.add(dot^),
            assets.materials.add(points_material(Color(255, 255, 0))),
            far,
        )
    )
    scene.update()
    var camera = PerspectiveCamera(
        Angle(45.0, DEGREE), 1.0, Length(0.1, METER), Length(100.0, METER)
    )
    camera.place(Vector3(0, 0, 4), Vector3(0, 0, 0))
    for mode in [STANDARD_DEPTH, LOGARITHMIC_DEPTH, REVERSED_DEPTH]:
        var renderer = Renderer(32, 32)
        renderer.set_background(BACKGROUND)
        renderer.set_depth_mode(mode)
        var target = RenderTarget(32, 32, BACKGROUND)
        renderer.render_into(target, scene, assets, camera)
        var cpu = target.resolve()
        var frame = renderer.prepare_frame(scene, assets, camera)
        var device = GpuRenderer(32, 32)
        device.draw(
            frame.whole_corners(),
            BACKGROUND,
            SHADE_TEXTURE,
            Lighting(scene),
            FogView(scene.fog),
            NO_TONE_MAPPING,
            1.0,
            frame.segments,
            frame.draws,
            points=frame.points,
            depth_mode=renderer.depth_mode_for(camera),
        )
        var gpu = device.read_back()
        assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)
        assert_equal(cpu.get_pixel(16, 16).g, 255)
        for y in range(32):
            for x in range(32):
                var left = cpu.depth_at(x, y)
                var right = gpu.depth_at(x, y)
                if isinf(left):
                    assert_equal(right, left)
                else:
                    assert_almost_equal(right, left, atol=Float64(1e-5))


# --- float and multiple render targets --------------------------------------


def test_both_backends_fill_a_float_target_and_its_normals_alike() raises:
    # A bright lit ball, a flat box and a normal material, seen by a
    # turned camera: the light above one survives in the float target,
    # and the normal attachment holds the same view-space normals on
    # both sides.
    if skipped_for_lack_of_a_gpu("both backends fill a float target alike"):
        return
    var renderer = Renderer(48, 36)
    var assets = Assets()
    var ball = assets.geometries.add(sphere(Length(0.7, METER), 16, 12))
    var box = assets.geometries.add(cube(Length(0.8, METER)))
    var scene = Scene()
    var left = Object3D()
    left.set_position(-0.8, 0, 0)
    var left_node = scene.add(left^)
    var right = Object3D()
    right.set_position(0.9, 0, -0.3)
    right.set_euler(
        Angle(20.0, DEGREE), Angle(35.0, DEGREE), Angle(0.0, DEGREE)
    )
    var right_node = scene.add(right^)
    var lamp = Object3D()
    lamp.set_position(0.4, 0.8, 0.5)
    var lamp_node = scene.add(lamp^)
    scene.add_light(
        directional_light(Color(255, 255, 255), lamp_node, 4 * FULL)
    )
    scene.update()
    var meshes = List[Mesh]()
    meshes.append(
        Mesh(
            ball,
            assets.materials.add(Material(Color(255, 220, 200))),
            left_node,
        )
    )
    meshes.append(
        Mesh(box, assets.materials.add(normal_material()), right_node)
    )
    var camera = PerspectiveCamera(
        Angle(50.0, DEGREE),
        Float32(48) / Float32(36),
        Length(0.5, METER),
        Length(12.0, METER),
    )
    camera.place(Vector3(0.6, 0.8, 3.2), Vector3(0, 0, 0))
    var corners = prepared(renderer, scene, assets, meshes, camera)
    var lighting = Lighting(
        scene,
        camera.visible_layers(),
        camera_position(scene, camera),
        toward_camera(scene, camera),
        camera_up(scene, camera),
        back=camera_back(scene, camera),
    )
    var outputs: List[TargetOutput] = [OUTPUT_COLOR, OUTPUT_NORMAL]
    var target = RenderTarget(48, 36, BACKGROUND, FLOAT_TARGET, outputs)
    rasterize_all(corners, target, SHADE_LIT, assets.textures, lighting)
    var gpu = GpuRenderer(48, 36)
    gpu.set_textures(assets.textures, assets.cube_textures)
    gpu.draw(corners, BACKGROUND, SHADE_LIT, lighting)
    var device = gpu.read_back_target(FLOAT_TARGET, outputs)
    var bright = 0
    var turned = 0
    for index in range(2):
        var cpu_image = target.attachment(index)
        var gpu_image = device.attachment(index)
        for at in range(len(cpu_image.pixels)):
            var want = cpu_image.pixels[at]
            var got = gpu_image.pixels[at]
            assert_true(
                abs(want - got) <= 1e-3 * max(Float32(1), abs(want)),
                "the backends' attachments differ",
            )
            if index == 0 and want > 1:
                bright += 1
            if index == 1 and want != 0:
                turned += 1
    assert_true(bright > 20, "no light above one survived")
    assert_true(turned > 300, "the normal attachment is nearly empty")
    for y in range(36):
        for x in range(48):
            assert_equal(target.is_data(x, y), device.is_data(x, y))
            assert_equal(target.depth_at(x, y), device.depth_at(x, y))


# --- multisampled and layered render targets ---------------------------------

from render.layered_target import array_render_target
from render.texture_copy import (
    TexelPoint,
    copy_framebuffer_to_texture as host_framebuffer_copy,
    framebuffer_texture,
)


def a_turned_square_frame(
    renderer: Renderer,
) raises -> Tuple[List[RasterVertex], Lighting]:
    """Return the corners and the lights of a lit square turned about z,
    its edges crossing pixels, prepared by `renderer`."""
    var assets = Assets()
    var square = assets.geometries.add(
        plane(Length(1.0, METER), Length(1.0, METER))
    )
    var scene = Scene()
    var stand = Object3D()
    stand.set_euler(Angle(0.0, DEGREE), Angle(0.0, DEGREE), Angle(30.0, DEGREE))
    var node = scene.add(stand^)
    var lamp = Object3D()
    lamp.set_position(0.3, 0.5, 1)
    var lamp_node = scene.add(lamp^)
    scene.add_light(directional_light(Color(255, 255, 255), lamp_node, 3.0))
    scene.update()
    var meshes = List[Mesh]()
    meshes.append(
        Mesh(square, assets.materials.add(Material(Color(250, 200, 120))), node)
    )
    var camera = centered(
        Length(2.0, METER), 1.0, Length(0.1, METER), Length(10.0, METER)
    )
    camera.place(Vector3(0, 0, 4), Vector3(0, 0, 0))
    var corners = prepared(renderer, scene, assets, meshes, camera)
    var lighting = Lighting(
        scene,
        camera.visible_layers(),
        camera_position(scene, camera),
        toward_camera(scene, camera),
        camera_up(scene, camera),
        back=camera_back(scene, camera),
    )
    return (corners^, lighting^)


def assert_targets_agree(cpu: RenderTarget, gpu: RenderTarget) raises:
    """Assert two targets hold the same light, depth and data flags."""
    assert_equal(cpu.width, gpu.width)
    assert_equal(cpu.height, gpu.height)
    var cpu_image = cpu.attachment(0)
    var gpu_image = gpu.attachment(0)
    for at in range(len(cpu_image.pixels)):
        var want = cpu_image.pixels[at]
        assert_true(
            abs(want - gpu_image.pixels[at])
            <= 1e-3 * max(Float32(1), abs(want)),
            "the backends' resolved light differs",
        )
    for y in range(cpu.height):
        for x in range(cpu.width):
            assert_equal(cpu.is_data(x, y), gpu.is_data(x, y))
            assert_equal(cpu.depth_at(x, y), gpu.depth_at(x, y))


def test_both_backends_resolve_a_multisampled_target_alike() raises:
    # The samples are drawn at twice the size each way on both backends,
    # and each resolves them with `resolve_block`: the host through
    # `RenderTarget.resolve_samples`, the device in its resolve kernel.
    if skipped_for_lack_of_a_gpu("both backends resolve samples alike"):
        return
    var renderer = Renderer(12, 12)
    var big = renderer.multisampled(4)
    var frame = a_turned_square_frame(big)
    var samples = RenderTarget(24, 24, BACKGROUND, FLOAT_TARGET)
    rasterize_all(frame[0], samples, SHADE_LIT, TextureStore(), frame[1])
    var cpu = RenderTarget(12, 12, BACKGROUND, FLOAT_TARGET, samples=4)
    cpu.resolve_samples(samples, Rect.whole(12, 12))
    var gpu = GpuRenderer(24, 24)
    gpu.draw(
        frame[0], BACKGROUND, SHADE_LIT, frame[1], line_width=big.render_scale
    )
    var device = gpu.read_back_target(FLOAT_TARGET, only_color(), 4)
    assert_equal(device.samples, 4)
    var between = 0
    for y in range(12):
        for x in range(12):
            var alpha = cpu.color_at(x, y).a
            if (
                alpha > 0.99
                and cpu.color_at(x, y).r < 0.9 * cpu.color_at(6, 6).r
            ):
                between += 1
    assert_true(between > 2, "no edge pixel was averaged")
    assert_targets_agree(cpu, device)
    with assert_raises(contains="a square"):
        _ = gpu.read_back_target(FLOAT_TARGET, only_color(), 2)


def test_both_backends_fill_a_layer_of_an_array_target_alike() raises:
    if skipped_for_lack_of_a_gpu("both backends fill a layer alike"):
        return
    var renderer = Renderer(12, 12)
    var frame = a_turned_square_frame(renderer)
    var cpu = array_render_target(12, 12, 3, BACKGROUND, FLOAT_TARGET)
    rasterize_all(frame[0], cpu.image(1), SHADE_LIT, TextureStore(), frame[1])
    var device = array_render_target(12, 12, 3, BACKGROUND, FLOAT_TARGET)
    var gpu = GpuRenderer(12, 12)
    gpu.draw(frame[0], BACKGROUND, SHADE_LIT, frame[1])
    gpu.read_back_layer(device, 1)
    assert_targets_agree(cpu.image(1), device.image(1))
    with assert_raises(contains="no such layer"):
        gpu.read_back_layer(device, 3)


def test_both_backends_copy_their_framebuffer_to_a_texture_alike() raises:
    if skipped_for_lack_of_a_gpu("both backends copy a framebuffer alike"):
        return
    var renderer = Renderer(12, 12)
    var frame = a_turned_square_frame(renderer)
    var gpu = GpuRenderer(12, 12)
    gpu.draw(frame[0], BACKGROUND, SHADE_LIT, frame[1])
    var want = framebuffer_texture(6, 6)
    host_framebuffer_copy(gpu.read_back(), want, TexelPoint(3, 3, 0))
    var got = framebuffer_texture(6, 6)
    gpu.copy_framebuffer_to_texture(got, TexelPoint(3, 3, 0))
    for at in range(len(want.pixels)):
        assert_equal(want.pixels[at], got.pixels[at])


def _computation() raises -> GPUComputationRenderer:
    """Return a computation of a position moved by a velocity read across
    a wrapped edge, and a velocity that halves and gains, each texel
    starting where it is."""
    var computation = GPUComputationRenderer(6, 3)
    var start = computation.create_texture()
    for y in range(3):
        for x in range(6):
            var at = (y * 6 + x) * 4
            start[at] = Float32(x) * 0.3
            start[at + 1] = Float32(y) - 0.7
            start[at + 3] = Float32(x % 2)
    var position = computation.add_variable(
        "position",
        """
void main() {
    vec2 uv = gl_FragCoord.xy / resolution.xy;
    vec2 right = ( gl_FragCoord.xy + vec2( 1.0, 0.0 ) ) / resolution.xy;
    vec4 p = texture2D( position, uv );
    vec4 v = texture2D( velocity, right );
    if ( p.w < 0.5 && gl_FragCoord.y > 2.0 ) discard;
    gl_FragColor = vec4( p.xyz + v.xyz * 0.1, p.w );
}
""",
        start^,
    )
    var velocity = computation.add_variable(
        "velocity",
        """
uniform float gain;
void main() {
    vec2 uv = gl_FragCoord.xy / resolution.xy;
    vec4 v = texture2D( velocity, uv );
    gl_FragColor = v * 0.5 + vec4( gain, sin( gl_FragCoord.x ), 0.0, 0.0 );
}
""",
        computation.create_texture(),
    )
    computation.set_variable_dependencies(position, [position, velocity])
    computation.set_variable_dependencies(velocity, [velocity])
    computation.variables[velocity].wrap_s = REPEAT
    computation.init()
    computation.programs[velocity].set_uniform("gain", Float32(1.5))
    return computation^


def test_both_backends_step_a_computation_alike() raises:
    # `GPUComputationRenderer`: the device steps each variable with the
    # host's own `compute_texel`. The device's `sin` can differ from the
    # host's in the last bit, so the images agree to a few ulps.
    var host = _computation()
    var device_steps = _computation()
    var device = GpuComputation()
    for _ in range(4):
        host.compute()
        device.compute(device_steps)
    for variable in range(2):
        var want = host.current_image(variable)
        var got = device_steps.current_image(variable)
        assert_equal(len(got), len(want))
        for at in range(len(want)):
            assert_almost_equal(got[at], want[at], atol=1e-5)
    assert_equal(device_steps.current, host.current)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()


# --- PMREM and light probes --------------------------------------------------


def a_pmrem_store() raises -> CubeTextureStore:
    """Return a store holding `a_gpu_cube` prefiltered, then the same cube
    plain."""
    var store = CubeTextureStore()
    _ = store.add(pmrem_from_cube(a_gpu_cube(), minimum=16))
    _ = store.add(a_gpu_cube())
    return store^


def probe_lighting() raises -> Lighting:
    """Return `phong_lighting`'s lights and a light probe of `a_gpu_cube`,
    with the camera up the z axis."""
    var scene = Scene()
    var sun = Object3D()
    sun.set_position(0.4, 0.8, 0.6)
    var sun_node = scene.add(sun^)
    scene.add_light(directional_light(Color(255, 250, 240), sun_node, 0.9))
    scene.add_light(ambient_light(Color(255, 255, 255), 0.2))
    scene.add_light(light_probe_from_cube(a_gpu_cube(), 0.8))
    scene.update()
    return Lighting(scene, Layers.all(), Vector3(0, 0, 3))


def test_both_backends_reflect_a_pmrem_alike() raises:
    # The cube UV taps, the two copies and their mix, for the radiance at
    # the roughness, the irradiance at one and the coat's own.
    if skipped_for_lack_of_a_gpu("both backends reflect a PMREM alike"):
        return
    var lighting = phong_lighting()
    var cubes = a_pmrem_store()
    var pairs = List[List[RasterVertex]]()
    pairs.append(physical_pair(STANDARD, 0.0, 1.0, env=CubeTextureId(0)))
    pairs.append(physical_pair(STANDARD, 0.35, 1.0, env=CubeTextureId(0)))
    pairs.append(physical_pair(STANDARD, 0.9, 0.0, env=CubeTextureId(0)))
    pairs.append(
        physical_pair(PHYSICAL, 0.3, 0.5, 1.0, 0.1, env=CubeTextureId(0))
    )
    for index in range(len(pairs)):
        ref corners = pairs[index]
        var target = RenderTarget(36, 30, BACKGROUND)
        rasterize_all(
            corners,
            target,
            SHADE_TEXTURE,
            TextureStore(),
            lighting,
            cubes=cubes,
        )
        var cpu = target.resolve()
        var gpu = render_triangles(
            corners,
            36,
            30,
            BACKGROUND,
            SHADE_TEXTURE,
            TextureStore(),
            lighting,
            cubes=cubes,
        )
        assert_true(
            count_background(cpu, BACKGROUND) < 36 * 30,
            "the triangles drew nothing",
        )
        assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)


def test_both_backends_light_a_probe_alike() raises:
    # The nine weights and the sum in index order, added to the ambient
    # term, on every kind that catches indirect light.
    if skipped_for_lack_of_a_gpu("both backends light a probe alike"):
        return
    var lighting = probe_lighting()
    for kind in [LAMBERT, PHONG, TOON, STANDARD]:
        var corners = physical_pair(kind, 0.6, 0.2)
        var target = RenderTarget(36, 30, BACKGROUND)
        rasterize_all(corners, target, SHADE_LIT, TextureStore(), lighting)
        var cpu = target.resolve()
        var gpu = render_triangles(
            corners, 36, 30, BACKGROUND, SHADE_LIT, TextureStore(), lighting
        )
        assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)


# --- specular maps and flat shading ----------------------------------------


def with_specular_map(
    corners: List[RasterVertex], map: TextureId
) -> List[RasterVertex]:
    """Return `corners` with every corner naming `map` as its specular map."""
    var mapped = corners.copy()
    for index in range(len(mapped)):
        mapped[index].specular_map = map
    return mapped^


def test_both_backends_scale_the_highlight_and_the_reflection_alike() raises:
    # The specular map's red scales the phong highlight and the
    # reflectivity, three.js's `specularStrength`: the kernel samples it
    # as the host does and must reach the same pixels.
    if skipped_for_lack_of_a_gpu("both backends read a specular map alike"):
        return
    var textures = TextureStore()
    var map = textures.add(a_gpu_data_map())
    var cubes = a_cube_store()
    var lighting = phong_lighting()
    var pairs = List[List[RasterVertex]]()
    pairs.append(
        with_specular_map(phong_pair(FloatColor(0.3, 0.3, 0.3), 30.0), map)
    )
    for combine in [MULTIPLY_OPERATION, MIX_OPERATION, ADD_OPERATION]:
        pairs.append(
            with_specular_map(mirror_pair(CubeTextureId(1), 0.75, combine), map)
        )
    for index in range(len(pairs)):
        ref corners = pairs[index]
        var target = RenderTarget(36, 30, BACKGROUND)
        rasterize_all(
            corners, target, SHADE_TEXTURE, textures, lighting, 1, cubes=cubes
        )
        var cpu = target.resolve()
        var gpu = render_triangles(
            corners,
            36,
            30,
            BACKGROUND,
            SHADE_TEXTURE,
            textures,
            lighting,
            cubes=cubes,
        )
        assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)


def test_the_gpu_refuses_a_specular_map_it_cannot_sample() raises:
    # Encoded as color, or never uploaded: refused before the launch, as
    # the host refuses it before the first fragment.
    if skipped_for_lack_of_a_gpu("the gpu refuses a bad specular map"):
        return
    var textures = TextureStore()
    var encoded = textures.add(
        Texture(1, 1, [UInt8(255), 255, 255, 255], REPEAT, NEAREST, SRGB, False)
    )
    var renderer = GpuRenderer(36, 30)
    renderer.set_textures(textures)
    var sheen = FloatColor(0.3, 0.3, 0.3)
    with assert_raises(contains="A specular map holds data"):
        renderer.draw(
            with_specular_map(phong_pair(sheen, 30.0), encoded),
            BACKGROUND,
            SHADE_TEXTURE,
        )
    with assert_raises():
        renderer.draw(
            with_specular_map(phong_pair(sheen, 30.0), TextureId(5)),
            BACKGROUND,
            SHADE_TEXTURE,
        )


def test_both_backends_agree_on_a_flat_shaded_scene() raises:
    # Flat shading puts the face's normal on every corner in `prepare`,
    # so the kernel lights each face as the host does: on a lambert, a
    # phong, a physical ball under a normal map, and a normal material.
    if skipped_for_lack_of_a_gpu("both backends agree on flat shading"):
        return
    var renderer = Renderer(48, 36)
    renderer.set_background(BACKGROUND)
    var assets = Assets()
    var ball = assets.geometries.add(sphere(Length(0.5, METER), 12, 8))
    var tilt = assets.textures.add(a_gpu_data_map(False))
    var scene = Scene()
    var places: List[Float32] = [-1.2, -0.4, 0.4, 1.2]
    var nodes = List[NodeId]()
    for index in range(len(places)):
        var holder = Object3D()
        holder.set_position(places[index], 0, 0)
        holder.set_euler(
            Angle(20.0, DEGREE), Angle(30.0, DEGREE), Angle(0.0, DEGREE)
        )
        nodes.append(scene.add(holder^))
    light_the(scene)
    scene.update()
    var camera = PerspectiveCamera(
        Angle(50.0, DEGREE),
        Float32(48) / Float32(36),
        Length(0.1, METER),
        Length(100.0, METER),
    )
    camera.place(Vector3(0, 0.4, 3.0), Vector3(0, 0, 0))
    var white = Color(255, 255, 255)
    var materials = List[Material]()
    materials.append(Material(white, flat_shading=True))
    materials.append(
        Material(white, kind=PHONG, specular=white, flat_shading=True)
    )
    materials.append(
        Material(
            white,
            kind=PHYSICAL,
            roughness=0.4,
            normal_map=tilt,
            flat_shading=True,
        )
    )
    materials.append(Material(white, kind=NORMALS, flat_shading=True))
    var meshes = List[Mesh]()
    for index in range(len(materials)):
        meshes.append(
            Mesh(ball, assets.materials.add(materials[index]), nodes[index])
        )
    var corners = prepared(renderer, scene, assets, meshes, camera)
    assert_true(len(corners) > 0, "the scene prepared no triangles")
    var lighting = Lighting(scene)
    var target = RenderTarget(48, 36, BACKGROUND)
    rasterize_all(corners, target, SHADE_TEXTURE, assets.textures, lighting)
    var cpu = target.resolve()
    var gpu = render_triangles(
        corners,
        48,
        36,
        BACKGROUND,
        SHADE_TEXTURE,
        assets.textures,
        lighting,
    )
    assert_true(
        count_background(cpu, BACKGROUND) < 48 * 36, "nothing was drawn"
    )
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)


# --- transmission -----------------------------------------------------------

from render.transmission import TransmissionTarget


def glass_pair(
    transmission_map: TextureId = NO_TEXTURE,
    thickness_map: TextureId = NO_TEXTURE,
    dispersion: Float32 = 0,
) -> List[RasterVertex]:
    """Return `physical_pair` as a transmissive volume: half a meter deep,
    tinted, and dispersing when asked."""
    var corners = physical_pair(PHYSICAL, 0.35, 0.1)
    for index in range(len(corners)):
        corners[index].transmission = 0.9
        corners[index].transmission_map = transmission_map
        corners[index].thickness = Vector3(0.5, 0.4, 0.3)
        corners[index].thickness_map = thickness_map
        corners[index].attenuation_color = FloatColor(0.8, 0.5, 0.3)
        corners[index].attenuation_distance = 0.7
        corners[index].dispersion = dispersion
        corners[index].ior = 1.4
    return corners^


def a_scene_behind() raises -> TransmissionTarget:
    """Return a 36x30 target of a gradient, over a view that takes the
    pairs' world square onto it."""
    var drawn = RenderTarget(36, 30, Color(0, 0, 0))
    for y in range(30):
        for x in range(36):
            drawn.write(
                x,
                y,
                FloatColor(Float32(x) / 36, Float32(y) / 30, 0.5, 1.0),
                False,
            )
    var view = Matrix4()
    view.elements[12] = 0.5
    view.elements[13] = 0.5
    return TransmissionTarget(drawn, view)


def test_both_backends_look_through_a_volume_alike() raises:
    # The kernel reads the target out of the backdrop buffer and runs the
    # host's own `volume_refraction` over it: refracted, dimmed, blurred,
    # dispersed and mapped, the two must reach the same pixels.
    if skipped_for_lack_of_a_gpu("both backends look through a volume"):
        return
    var textures = TextureStore()
    var map = textures.add(a_gpu_data_map())
    var scene = a_scene_behind()
    var lighting = phong_lighting()
    var pairs = List[List[RasterVertex]]()
    pairs.append(glass_pair())
    pairs.append(glass_pair(dispersion=4))
    pairs.append(glass_pair(map, map))
    for index in range(len(pairs)):
        ref corners = pairs[index]
        var target = RenderTarget(36, 30, BACKGROUND)
        rasterize_all(
            corners,
            target,
            SHADE_TEXTURE,
            textures,
            lighting,
            1,
            transmission=scene,
        )
        var cpu = target.resolve()
        var gpu = render_triangles(
            corners,
            36,
            30,
            BACKGROUND,
            SHADE_TEXTURE,
            textures,
            lighting,
            transmission=scene,
        )
        assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)


def test_both_backends_draw_a_ground_mirror_for_ssr_alike() raises:
    # three.js's `ReflectorForSSRPass` with its depth texture: the mirror
    # reads the mirrored scene and its depth projectively and fades by the
    # reflected point's height, on both backends.
    if skipped_for_lack_of_a_gpu("both backends draw a ground mirror"):
        return
    from test_reflector_for_ssr import a_ground
    from test_reflector import high_camera
    from core.layers import Layers

    var assets = Assets()
    var scene = Scene()
    var mirror = a_ground(assets, scene, True)
    var renderer = Renderer(24, 24)
    renderer.set_background(BACKGROUND)
    var camera = high_camera()
    camera.layers = Layers(UInt32(0xFFFFFFFF))
    _ = mirror.update(renderer, scene, assets, camera)
    var cpu = renderer.render(scene, assets, camera)
    var frame = renderer.prepare_frame(scene, assets, camera)
    var device = GpuRenderer(24, 24)
    device.set_textures(assets.textures)
    device.draw(
        frame.whole_corners(),
        BACKGROUND,
        SHADE_TEXTURE,
        Lighting(scene, eye=camera_position(scene, camera)),
        lines=frame.segments,
        draws=frame.draws,
        points=frame.points,
        programs=frame.programs,
    )
    assert_equal(count_mismatches(cpu, device.read_back(), tolerance=1), 0)


def test_both_backends_read_the_scene_behind_in_a_graph_alike() raises:
    # The kernel reads the scene behind from the backdrop buffer where the
    # host reads the target: as a backdrop mixed into a lit surface's
    # diffuse light, and as a fragment node's whole color.
    if skipped_for_lack_of_a_gpu("both backends read the scene behind"):
        return
    from materials.nodes import (
        BACKDROP_ALPHA_NODE,
        BACKDROP_NODE,
        FRAGMENT_NODE,
    )

    var scene = a_scene_behind()
    var store = NodeProgramStore()
    var mixed = NodeGraph()
    var place = mixed.screen_uv()
    var behind = mixed.viewport_texture(place)
    mixed.set_output(NODES_COLOR, mixed.vec3(0.8, 0.3, 0.2))
    mixed.set_output(BACKDROP_NODE, mixed.swizzle(behind, "rgb"))
    mixed.set_output(
        BACKDROP_ALPHA_NODE,
        mixed.mul(mixed.swizzle(place, "x"), mixed.float(0.9)),
    )
    var backdrop_id = store.add(mixed.compile())
    var own = NodeGraph()
    var own_place = own.screen_uv()
    var own_behind = own.viewport_texture(own.swizzle(own_place, "yx"))
    own.set_output(
        FRAGMENT_NODE,
        own.join(
            [
                own.mul(own.swizzle(own_behind, "rgb"), own.float(0.5)),
                own.swizzle(own_place, "y"),
            ]
        ),
    )
    var fragment_id = store.add(own.compile())
    var lighting = phong_lighting()
    for id in [backdrop_id, fragment_id]:
        var corners = with_nodes(
            phong_pair(FloatColor(0.3, 0.3, 0.3), 30.0), id.value
        )
        for mode in [SHADE_TEXTURE, SHADE_LIT]:
            var target = RenderTarget(36, 30, BACKGROUND)
            rasterize_all(
                corners,
                target,
                mode,
                TextureStore(),
                lighting,
                1,
                transmission=scene,
                programs=store,
            )
            var cpu = target.resolve()
            var gpu = render_triangles(
                corners,
                36,
                30,
                BACKGROUND,
                mode,
                TextureStore(),
                lighting,
                transmission=scene,
                programs=store,
            )
            assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)


def test_both_backends_draw_wood_and_a_post_processing_material_alike() raises:
    # three.js's two procedural materials on a lit plank: the wood's graph
    # of warps, noise and Voronoi cells, and the ambient occlusion a pass's
    # target gives a physical surface at its own pixels.
    if skipped_for_lack_of_a_gpu("both backends draw the wood alike"):
        return
    from materials.material import PHYSICAL
    from materials.post_processing_material import (
        mesh_post_processing_program,
    )
    from materials.wood import GLOSS, WALNUT, wood_material, wood_preset
    from materials.wood import wood_program

    for which in range(2):
        var assets = Assets()
        var material: Material
        if which == 0:
            var params = wood_preset(WALNUT, GLOSS)
            material = wood_material(
                assets.programs.add(wood_program(params)), params
            )
        else:
            var pixels = List[UInt8]()
            for y in range(36):
                for x in range(48):
                    var shade = UInt8((x * 5 + y * 3) % 256)
                    pixels.append(shade)
                    pixels.append(shade)
                    pixels.append(shade)
                    pixels.append(255)
            var target = assets.textures.add(
                Texture(48, 36, pixels^, CLAMP, NEAREST, LINEAR, False)
            )
            material = Material(
                Color(200, 180, 160),
                kind=PHYSICAL,
                nodes=assets.programs.add(mesh_post_processing_program(target)),
            )
        var scene = Scene()
        var node = scene.add(Object3D())
        scene.add_mesh(
            Mesh(
                assets.geometries.add(
                    plane(Length(1.2, METER), Length(0.9, METER), 2, 2)
                ),
                assets.materials.add(material),
                node,
            )
        )
        var lamp = Object3D()
        lamp.set_position(0.3, 0.4, 2)
        var lamp_node = scene.add(lamp^)
        scene.add_light(directional_light(Color(255, 255, 255), lamp_node, 2.0))
        scene.add_light(ambient_light(Color(255, 255, 255), 0.8))
        scene.update()
        var camera = PerspectiveCamera(
            Angle(50.0, DEGREE),
            Float32(48) / Float32(36),
            Length(0.1, METER),
            Length(100.0, METER),
        )
        camera.place(Vector3(0, 0, 1.2), Vector3(0, 0, 0))
        var renderer = Renderer(48, 36)
        renderer.set_background(BACKGROUND)
        var cpu = renderer.render(scene, assets, camera)
        var frame = renderer.prepare_frame(scene, assets, camera)
        var device = GpuRenderer(48, 36)
        device.set_textures(assets.textures)
        device.draw(
            frame.whole_corners(),
            BACKGROUND,
            SHADE_TEXTURE,
            Lighting(scene, eye=camera_position(scene, camera)),
            lines=frame.segments,
            draws=frame.draws,
            points=frame.points,
            programs=frame.programs,
        )
        assert_true(48 * 36 - count_background(cpu, BACKGROUND) > 500)
        assert_equal(count_mismatches(cpu, device.read_back(), tolerance=1), 0)


def test_both_backends_run_the_tsl_function_library_alike() raises:
    # TSL's functions build nodes of the one bytecode: a triplanar texture,
    # Voronoi cells, PCG's hash on 32-bit words, a sprite sheet turned by
    # `rotate`, a packing and an oscillator must reach the same pixels.
    if skipped_for_lack_of_a_gpu("both backends run the TSL library alike"):
        return
    from materials.nodes import COLOR_NODE, NodeGraph
    from materials.tsl_bits import hash, pack_unorm_4x8, unpack_unorm_4x8
    from materials.tsl_noise import voronoi2d
    from materials.tsl_utils import (
        osc_sine,
        rotate,
        spritesheet_uv,
        triplanar_texture,
    )

    var assets = Assets()
    var pixels = List[UInt8]()
    for y in range(16):
        for x in range(16):
            pixels.append(UInt8((x * 16) % 256))
            pixels.append(UInt8((y * 16) % 256))
            pixels.append(UInt8(((x + y) * 8) % 256))
            pixels.append(255)
    var map = assets.textures.add(
        Texture(16, 16, pixels^, REPEAT, NEAREST, LINEAR, False)
    )
    var g = NodeGraph()
    var sampler = g.texture_uniform("map", map)
    var projected = triplanar_texture(g, sampler, scale=g.float(2))
    var cells = voronoi2d(g, g.mul(g.uv(), g.float(4)), g.float(0.3))
    var grain = hash(g, g.floor(g.mul(g.swizzle(g.uv(), "x"), g.float(16))))
    var sheet = spritesheet_uv(g, g.vec2(4, 4), frame=g.float(5))
    var turned = rotate(g, sheet, g.float(0.4))
    var packed = pack_unorm_4x8(
        g, g.join([turned, grain, osc_sine(g, g.float(0.2))])
    )
    var unpacked = unpack_unorm_4x8(g, packed)
    var color = g.add(
        g.mul(g.swizzle(projected, "rgb"), g.saturate(cells)),
        g.mul(g.swizzle(unpacked, "xyz"), g.float(0.4)),
    )
    g.set_output(COLOR_NODE, color)
    var scene = Scene()
    var node = scene.add(Object3D())
    scene.add_mesh(
        Mesh(
            assets.geometries.add(
                plane(Length(1.2, METER), Length(0.9, METER), 2, 2)
            ),
            assets.materials.add(
                Material(
                    Color(255, 255, 255),
                    nodes=assets.programs.add(g.compile()),
                )
            ),
            node,
        )
    )
    scene.update()
    var camera = PerspectiveCamera(
        Angle(50.0, DEGREE),
        Float32(48) / Float32(36),
        Length(0.1, METER),
        Length(100.0, METER),
    )
    camera.place(Vector3(0, 0, 1.2), Vector3(0, 0, 0))
    var renderer = Renderer(48, 36)
    renderer.set_background(BACKGROUND)
    var cpu = renderer.render(scene, assets, camera)
    var frame = renderer.prepare_frame(scene, assets, camera)
    var device = GpuRenderer(48, 36)
    device.set_textures(assets.textures)
    device.draw(
        frame.whole_corners(),
        BACKGROUND,
        SHADE_TEXTURE,
        Lighting(scene, eye=camera_position(scene, camera)),
        lines=frame.segments,
        draws=frame.draws,
        points=frame.points,
        programs=frame.programs,
    )
    assert_true(48 * 36 - count_background(cpu, BACKGROUND) > 500)
    assert_equal(count_mismatches(cpu, device.read_back(), tolerance=1), 0)


def test_both_backends_draw_a_materialx_surface_alike() raises:
    # A MaterialX standard surface, its color and roughness from a graph,
    # on a lit sphere: the node outputs the loader sets, on both backends.
    if skipped_for_lack_of_a_gpu("both backends draw a materialx surface"):
        return
    from loaders.materialx import read_materialx
    from test_materialx import SURFACE

    var assets = Assets()
    var read = read_materialx(SURFACE, assets)
    var scene = Scene()
    var node = scene.add(Object3D())
    scene.add_mesh(
        Mesh(
            assets.geometries.add(sphere(Length(0.8, METER), 18, 12)),
            read.ids[0],
            node,
        )
    )
    var lamp = Object3D()
    lamp.set_position(0.3, 0.8, 2)
    var lamp_node = scene.add(lamp^)
    scene.add_light(directional_light(Color(255, 255, 255), lamp_node, 2.0))
    scene.update()
    var camera = PerspectiveCamera(
        Angle(50.0, DEGREE),
        Float32(48) / Float32(36),
        Length(0.1, METER),
        Length(100.0, METER),
    )
    camera.place(Vector3(0, 0.3, 2.6), Vector3(0, 0, 0))
    var renderer = Renderer(48, 36)
    renderer.set_background(BACKGROUND)
    var cpu = renderer.render(scene, assets, camera)
    var frame = renderer.prepare_frame(scene, assets, camera)
    var device = GpuRenderer(48, 36)
    device.set_textures(assets.textures)
    var capture = renderer.transmission_target(scene, assets, camera)
    device.draw(
        frame.whole_corners(),
        BACKGROUND,
        SHADE_TEXTURE,
        Lighting(scene, eye=camera_position(scene, camera)),
        lines=frame.segments,
        draws=frame.draws,
        points=frame.points,
        transmission=capture,
        programs=frame.programs,
    )
    assert_true(48 * 36 - count_background(cpu, BACKGROUND) > 300)
    assert_equal(count_mismatches(cpu, device.read_back(), tolerance=1), 0)


def test_both_backends_draw_a_light_map_in_texture_space_alike() raises:
    # Two planes drawn where their uv1 puts them, with the light map's
    # material mixing their light into a map one update has filled.
    if skipped_for_lack_of_a_gpu("both backends draw a light map alike"):
        return
    from renderers.progressive_light_map import ProgressiveLightMap
    from test_progressive_light_map import a_camera, two_planes

    var assets = Assets()
    var scene = Scene()
    two_planes(assets, scene)
    var light_map = ProgressiveLightMap(assets, 48)
    light_map.add_objects_to_light_map(scene, assets, [0, 1])
    var renderer = Renderer(48, 48)
    renderer.set_background(BACKGROUND)
    light_map.update(renderer, scene, assets, a_camera(), 2)
    ref program = assets.programs.get(light_map.program)
    program.set_texture("previousShadowMap", light_map.maps[1])
    for index in range(2):
        scene.meshes[index].material = light_map.uv_material
    renderer.uv_space_meshes = light_map.meshes.copy()
    var camera = a_camera()
    var cpu = renderer.render(scene, assets, camera)
    var frame = renderer.prepare_frame(scene, assets, camera)
    var device = GpuRenderer(48, 48)
    device.set_textures(assets.textures)
    device.draw(
        frame.whole_corners(),
        BACKGROUND,
        SHADE_TEXTURE,
        Lighting(scene, eye=camera_position(scene, camera)),
        lines=frame.segments,
        draws=frame.draws,
        points=frame.points,
        programs=frame.programs,
    )
    assert_true(48 * 48 - count_background(cpu, BACKGROUND) > 1000)
    assert_equal(count_mismatches(cpu, device.read_back(), tolerance=1), 0)


def test_both_backends_keep_the_same_velocities() raises:
    # A square that moves and turns between two frames, seen in
    # perspective, so the last frame's place is interpolated as a varying
    # and divided at each fragment on both backends.
    if skipped_for_lack_of_a_gpu("both backends keep velocities alike"):
        return
    from test_velocity import a_square, moving

    var assets = Assets()
    var scene = Scene()
    a_square(assets, scene)
    var camera = PerspectiveCamera(
        Angle(50.0, DEGREE), 1, Length(0.1, METER), Length(20.0, METER)
    )
    camera.place(Vector3(0.3, 0.4, 2.5), Vector3(0, 0, 0))
    # The host draws into a target; the device's frames are prepared by a
    # renderer of their own, with its own history.
    var host = Renderer(32, 32)
    var prepares = Renderer(32, 32)
    var first = RenderTarget(32, 32, BACKGROUND, FLOAT_TARGET, moving())
    host.render_into(first, scene, assets, camera)
    _ = prepares.prepare_frame(scene, assets, camera, True)
    var id = scene.meshes[0].node
    var held = scene.get(id)
    held.set_position(0.2, -0.1, 0.3)
    held.set_euler(Angle(20.0, DEGREE), Angle(35.0, DEGREE), Angle(0.0, DEGREE))
    scene.set(id, held^)
    scene.update()
    var cpu = RenderTarget(32, 32, BACKGROUND, FLOAT_TARGET, moving())
    host.render_into(cpu, scene, assets, camera)
    var frame = prepares.prepare_frame(scene, assets, camera, True)
    var gpu = GpuRenderer(32, 32)
    gpu.draw(
        frame.whole_corners(),
        BACKGROUND,
        SHADE_TEXTURE,
        Lighting(scene, eye=camera_position(scene, camera)),
        draws=frame.draws,
        programs=frame.programs,
    )
    var device = gpu.read_back_target(FLOAT_TARGET, moving())
    var moved = 0
    for y in range(32):
        for x in range(32):
            var want = cpu.velocity_at(x, y)
            var got = device.velocity_at(x, y)
            assert_true(
                abs(want.x - got.x) <= 1e-5 and abs(want.y - got.y) <= 1e-5,
                "the backends' velocities differ",
            )
            assert_almost_equal(
                cpu.depth_motion_at(x, y),
                device.depth_motion_at(x, y),
                atol=1e-5,
            )
            if want.length() > 0.01:
                moved += 1
    assert_true(moved > 100, "too little of the square moved")


def test_both_backends_keep_the_same_metalness_and_roughness() raises:
    # A rough metal floor and a basic box: the floor keeps its metalness
    # and its roughness after the floor and the geometry roughness, the
    # box keeps zeros, on both backends.
    if skipped_for_lack_of_a_gpu("both backends keep metalness alike"):
        return
    from test_ssr_node import a_camera as ssr_camera, a_scene as ssr_scene

    var assets = Assets()
    var scene = ssr_scene(assets, 0.6)
    var camera = ssr_camera()
    var outputs: List[TargetOutput] = [OUTPUT_COLOR, OUTPUT_METAL_ROUGH]
    var renderer = Renderer(32, 32)
    var cpu = RenderTarget(32, 32, BACKGROUND, FLOAT_TARGET, outputs)
    renderer.render_into(cpu, scene, assets, camera)
    var frame = renderer.prepare_frame(scene, assets, camera)
    var gpu = GpuRenderer(32, 32)
    gpu.draw(
        frame.whole_corners(),
        BACKGROUND,
        SHADE_TEXTURE,
        Lighting(scene, eye=camera_position(scene, camera)),
        draws=frame.draws,
        programs=frame.programs,
    )
    var device = gpu.read_back_target(FLOAT_TARGET, outputs)
    var metal = 0
    for y in range(32):
        for x in range(32):
            var want = cpu.metal_rough_at(x, y)
            var got = device.metal_rough_at(x, y)
            assert_true(
                abs(want.x - got.x) <= 1e-5 and abs(want.y - got.y) <= 1e-5,
                "the backends' metalness and roughness differ",
            )
            if want.x == 1:
                metal += 1
    assert_true(metal > 100, "too little of the floor is metal")


def test_both_backends_shape_received_shadows_alike() raises:
    # A sun, a spot and a bulb cast on surfaces of each kind of lighting,
    # which turn every shadow red: the kernel runs the graph once a light,
    # as the host does.
    if skipped_for_lack_of_a_gpu("both backends shape shadows alike"):
        return
    from test_received_shadow import a_camera as shadow_camera
    from test_received_shadow import a_shadowed_scene as shaped_scene
    from test_received_shadow import paints, red_shadows

    for paint in paints():
        var assets = Assets()
        var painted = paint.copy()
        painted.nodes = assets.programs.add(red_shadows().compile())
        var scene = shaped_scene(assets, painted, painted)
        var camera = shadow_camera()
        var renderer = Renderer(48, 36)
        renderer.set_background(BACKGROUND)
        var cpu = renderer.render(scene, assets, camera)
        var frame = renderer.prepare_frame(scene, assets, camera)
        var lighting = Lighting(
            scene,
            camera.visible_layers(),
            camera_position(scene, camera),
            toward_camera(scene, camera),
            camera_up(scene, camera),
            back=camera_back(scene, camera),
            shadows=renderer.shadow_maps(scene, assets),
        )
        var device = GpuRenderer(48, 36)
        device.draw(
            frame.whole_corners(),
            BACKGROUND,
            SHADE_TEXTURE,
            lighting,
            draws=frame.draws,
            programs=frame.programs,
        )
        assert_equal(count_mismatches(cpu, device.read_back(), tolerance=1), 0)


def test_both_backends_read_a_renderers_contexts_alike() raises:
    # An occlusion and a colored shadow from the fragment's place on the
    # frame, for the sun, the spot and the bulb in turn, on surfaces of each
    # kind of lighting whose own graphs shape every shadow.
    if skipped_for_lack_of_a_gpu("both backends read contexts alike"):
        return
    from materials.context_nodes import (
        ShadowLight,
        builtin_ao_context,
        builtin_shadow_context,
    )
    from test_received_shadow import a_camera as shadow_camera
    from test_received_shadow import a_shadowed_scene as shaped_scene
    from test_received_shadow import paints, red_shadows

    for paint in paints():
        for light in range(3):
            var assets = Assets()
            var painted = paint.copy()
            painted.nodes = assets.programs.add(red_shadows().compile())
            var scene = shaped_scene(assets, painted, paint)
            var camera = shadow_camera()
            var graph = NodeGraph()
            var place = graph.screen_uv()
            var across = graph.swizzle(place, "x")
            var down = graph.swizzle(place, "y")
            builtin_ao_context(graph, down)
            builtin_shadow_context(
                graph,
                graph.join([across, down, graph.float(0.5)]),
                ShadowLight(light),
            )
            var renderer = Renderer(48, 36)
            renderer.set_background(BACKGROUND)
            var bare = renderer.render(scene, assets, camera)
            renderer.context = assets.programs.add(graph.compile())
            var cpu = renderer.render(scene, assets, camera)
            assert_true(count_mismatches(cpu, bare) > 20, "no context was read")
            var frame = renderer.prepare_frame(scene, assets, camera)
            var lighting = Lighting(
                scene,
                camera.visible_layers(),
                camera_position(scene, camera),
                toward_camera(scene, camera),
                camera_up(scene, camera),
                back=camera_back(scene, camera),
                shadows=renderer.shadow_maps(scene, assets),
            )
            var device = GpuRenderer(48, 36)
            device.draw(
                frame.whole_corners(),
                BACKGROUND,
                SHADE_TEXTURE,
                lighting,
                draws=frame.draws,
                programs=frame.programs,
            )
            assert_equal(
                count_mismatches(cpu, device.read_back(), tolerance=1), 0
            )


def test_both_backends_read_transmitted_shadows_alike() raises:
    # The block casts red through a sun's and a spot's squares and a
    # bulb's cube: the kernel reads each map's colors as the host does.
    if skipped_for_lack_of_a_gpu("both backends read colored shadows alike"):
        return
    from test_cast_shadow import casting
    from test_received_shadow import a_camera as shadow_camera
    from test_received_shadow import a_shadowed_scene as shaped_scene
    from test_received_shadow import paints

    for paint in paints():
        var assets = Assets()
        var block = casting(assets, 1, 0)
        var scene = shaped_scene(assets, paint.copy(), block)
        var camera = shadow_camera()
        var renderer = Renderer(48, 36)
        renderer.set_background(BACKGROUND)
        renderer.shadow_map_transmitted = True
        var cpu = renderer.render(scene, assets, camera)
        var frame = renderer.prepare_frame(scene, assets, camera)
        var lighting = Lighting(
            scene,
            camera.visible_layers(),
            camera_position(scene, camera),
            toward_camera(scene, camera),
            camera_up(scene, camera),
            back=camera_back(scene, camera),
            shadows=renderer.shadow_maps(scene, assets),
        )
        var device = GpuRenderer(48, 36)
        device.draw(
            frame.whole_corners(),
            BACKGROUND,
            SHADE_TEXTURE,
            lighting,
            draws=frame.draws,
            programs=frame.programs,
        )
        assert_equal(count_mismatches(cpu, device.read_back(), tolerance=1), 0)
        # The shadow pass's own mode is the host's alone.
        with assert_raises(contains="drawn on the host"):
            device.draw(frame.whole_corners(), BACKGROUND, SHADE_SHADOW)


def test_both_backends_light_each_material_by_its_own_lights() raises:
    # A plane lit by the red light alone beside one lit by the red and the
    # blue: the device reads each triangle's light block.
    if skipped_for_lack_of_a_gpu("both backends light by masks alike"):
        return
    from renderers.renderer import light_masks
    from test_light_masks import a_camera as masked_camera
    from test_light_masks import a_scene as masked_scene

    var assets = Assets()
    var scene = masked_scene(assets)
    var camera = masked_camera()
    var renderer = Renderer(16, 16)
    renderer.set_background(BACKGROUND)
    var cpu = renderer.render(scene, assets, camera)
    var frame = renderer.prepare_frame(scene, assets, camera)
    var eye = camera_position(scene, camera)
    var lightings = List[Lighting]()
    var masks = light_masks(assets)
    for index in range(len(masks)):
        lightings.append(Lighting(scene, eye=eye, chosen=masks[index]))
    var device = GpuRenderer(16, 16)
    device.draw(
        frame.whole_corners(),
        BACKGROUND,
        SHADE_TEXTURE,
        Lighting(scene, eye=eye),
        draws=frame.draws,
        programs=frame.programs,
        lightings=lightings,
    )
    assert_equal(count_mismatches(cpu, device.read_back(), tolerance=1), 0)
    # A triangle that names a lighting the frame lacks is refused.
    with assert_raises(contains="names a lighting the frame does not have"):
        device.draw(frame.whole_corners(), BACKGROUND, SHADE_TEXTURE)


def test_both_backends_draw_a_glass_box_in_a_scene_alike() raises:
    # The host draws the transmission pass, and both backends draw the
    # frame looking through it.
    if skipped_for_lack_of_a_gpu("both backends draw a glass box alike"):
        return
    var renderer = Renderer(48, 36)
    renderer.set_background(BACKGROUND)
    var assets = Assets()
    var box = assets.geometries.add(cube(Length(0.8, METER)))
    var scene = Scene()
    var glass_node = scene.add(Object3D())
    var wall = Object3D()
    wall.set_position(0, 0, -1.5)
    var wall_node = scene.add(wall^)
    light_the(scene)
    scene.update()
    scene.add_mesh(
        Mesh(
            box,
            assets.materials.add(
                physical_material(
                    Color(230, 240, 255),
                    roughness=0.2,
                    transmission=1.0,
                    thickness=Length(0.5, METER),
                    attenuation_color=Color(200, 230, 255),
                    attenuation_distance=Length(1.0, METER),
                    dispersion=2.0,
                    side=DOUBLE_SIDE,
                )
            ),
            glass_node,
        )
    )
    scene.add_mesh(
        Mesh(box, assets.materials.add(Material(Color(220, 90, 40))), wall_node)
    )
    var camera = PerspectiveCamera(
        Angle(50.0, DEGREE),
        Float32(48) / Float32(36),
        Length(0.1, METER),
        Length(100.0, METER),
    )
    camera.place(Vector3(0.4, 0.5, 3.0), Vector3(0, 0, 0))
    var cpu = renderer.render(scene, assets, camera)
    var frame = renderer.prepare_frame(scene, assets, camera)
    var device = GpuRenderer(48, 36)
    device.set_textures(assets.textures)
    device.draw(
        frame.whole_corners(),
        BACKGROUND,
        SHADE_TEXTURE,
        Lighting(scene, eye=camera_position(scene, camera)),
        lines=frame.segments,
        draws=frame.draws,
        points=frame.points,
        transmission=renderer.transmission_target(scene, assets, camera),
    )
    assert_equal(count_mismatches(cpu, device.read_back(), tolerance=1), 0)


def test_the_gpu_refuses_a_volume_it_cannot_draw() raises:
    # No scene to look through, or a volume map encoded as color: refused
    # before the launch, as the host refuses them before a fragment.
    if skipped_for_lack_of_a_gpu("the gpu refuses a volume it cannot draw"):
        return
    var textures = TextureStore()
    var encoded = textures.add(
        Texture(1, 1, [UInt8(255), 255, 255, 255], REPEAT, NEAREST, SRGB, False)
    )
    var renderer = GpuRenderer(36, 30)
    renderer.set_textures(textures)
    with assert_raises(contains="needs the opaque scene"):
        renderer.draw(glass_pair(), BACKGROUND, SHADE_TEXTURE)
    with assert_raises(contains="A transmission map holds data"):
        renderer.draw(
            glass_pair(encoded),
            BACKGROUND,
            SHADE_TEXTURE,
            transmission=a_scene_behind(),
        )
    with assert_raises(contains="A thickness map holds data"):
        renderer.draw(
            glass_pair(thickness_map=encoded),
            BACKGROUND,
            SHADE_TEXTURE,
            transmission=a_scene_behind(),
        )
    with assert_raises(contains="has not been uploaded"):
        renderer.draw(
            glass_pair(TextureId(7)),
            BACKGROUND,
            SHADE_TEXTURE,
            transmission=a_scene_behind(),
        )
    # A second draw with a target reuses the room the first one made.
    renderer.draw(
        glass_pair(), BACKGROUND, SHADE_TEXTURE, transmission=a_scene_behind()
    )
    renderer.draw(
        glass_pair(), BACKGROUND, SHADE_TEXTURE, transmission=a_scene_behind()
    )


# --- post-processing on the GPU -----------------------------------------------
#
# Each pass runs twice, once in an `EffectComposer` on the host and once in
# a `GpuComposer`, after a render pass of the same scene, and the two
# images must agree. A pass that runs on the device must do so without a
# round trip: the render pass is the only one.

comptime POST_WIDTH = 40
comptime POST_HEIGHT = 30


def post_scene(mut assets: Assets) raises -> Scene:
    """Return a lit cube and a ball in front of it, on layers one and two:
    edges for the anti-aliasing, light for the bloom and depth for the
    bokeh."""
    var scene = Scene()
    var box = Object3D()
    box.set_position(-0.6, 0, -0.5)
    box.set_euler(Angle(25.0, DEGREE), Angle(35.0, DEGREE), Angle(0.0, DEGREE))
    box.layers.enable(1)
    var box_node = scene.add(box^)
    var ball = Object3D()
    ball.set_position(0.6, 0.1, 0.4)
    ball.layers.enable(2)
    var ball_node = scene.add(ball^)
    light_the(scene)
    var white = assets.materials.add(Material(Color(255, 255, 255)))
    var orange = assets.materials.add(Material(FOREGROUND))
    scene.add_mesh(
        Mesh(assets.geometries.add(cube(Length(1.0, METER))), white, box_node)
    )
    scene.add_mesh(
        Mesh(
            assets.geometries.add(sphere(Length(0.5, METER), 16, 12)),
            orange,
            ball_node,
        )
    )
    scene.update()
    return scene^


def post_camera() raises -> PerspectiveCamera:
    """Return a camera looking at the scene from three meters up z."""
    var camera = PerspectiveCamera(
        Angle(50.0, DEGREE),
        Float32(POST_WIDTH) / Float32(POST_HEIGHT),
        Length(0.1, METER),
        Length(20.0, METER),
    )
    camera.place(Vector3(0, 0.3, 3.0), Vector3(0, 0, 0))
    return camera^


def post_renderer() raises -> Renderer:
    """Return a renderer of the test size, tone mapped."""
    var renderer = Renderer(POST_WIDTH, POST_HEIGHT)
    renderer.set_background(BACKGROUND)
    renderer.set_tone_mapping(ACES_FILMIC_TONE_MAPPING)
    return renderer^


def compare_post(
    steps: List[Pass],
    tolerance: Int = 1,
    frames: Int = 1,
    programs: List[NodeProgram] = List[NodeProgram](),
) raises -> Int:
    """Run `steps` after a render pass on both backends for `frames`
    frames, assert every frame agrees, and return the GPU composer's
    round trips on the last one.

    Args:
        steps: The passes after the render pass.
        tolerance: How many levels a channel may differ by.
        frames: How many frames to run, a quarter second apart.
        programs: The node programs a shader pass names, added to the
            assets in order, so the first is `NodeProgramId(0)`.

    Returns:
        How many passes of the last frame ran on the host.

    Raises:
        Error: If the images differ.
    """
    var assets = Assets()
    var scene = post_scene(assets)
    var lut = assets.data_3d_textures.add(a_post_lut())
    var tint = assets.textures.add(
        checkerboard(8, 2, Color(255, 255, 255), Color(0, 0, 255))
    )
    var sky = assets.cube_textures.add(a_gpu_cube())
    for index in range(len(programs)):
        _ = assets.programs.add(programs[index].copy())
    var camera = post_camera()
    var renderer = post_renderer()
    var host = EffectComposer()
    var device_side = EffectComposer()
    host.add_pass(render_pass())
    device_side.add_pass(render_pass())
    for index in range(len(steps)):
        var step = steps[index].copy()
        # The two tables the tests name by a placeholder.
        if step.kind == LUT:
            step.lut = lut
        if step.kind == TEXTURE:
            step.texture = tint
        if step.kind == CUBE_TEXTURE:
            step.cube = sky
        host.add_pass(step.copy())
        device_side.add_pass(step^)
    var device = GpuComposer(POST_WIDTH, POST_HEIGHT)
    for _ in range(frames):
        var cpu = host.render(renderer, scene, assets, camera, 0.25)
        var gpu = device.render(
            device_side, renderer, scene, assets, camera, 0.25
        )
        assert_equal(count_mismatches(cpu, gpu, tolerance), 0)
    return device.round_trips


def a_post_lut() raises -> Data3DTexture:
    """Return a four-texel-a-side table that swaps red and blue and darks
    green, filtered, so the lookup blends."""
    var data = List[Float32]()
    for b in range(4):
        for g in range(4):
            for r in range(4):
                data.append(Float32(b) / 3)
                data.append(Float32(g) / 6)
                data.append(Float32(r) / 3)
                data.append(1)
    return Data3DTexture(VolumeImage.of_floats(4, 4, 4, data), filter=BILINEAR)


def one_pass(step: Pass) -> List[Pass]:
    """Return a list of one pass."""
    var steps = List[Pass]()
    steps.append(step.copy())
    return steps^


def test_a_gpu_composer_refuses_a_bad_size() raises:
    if skipped_for_lack_of_a_gpu("gpu composer size"):
        return
    with assert_raises():
        _ = GpuComposer(0, 4)
    var device = GpuComposer(8, 8)
    var composer = EffectComposer()
    composer.add_pass(render_pass())
    var assets = Assets()
    var scene = post_scene(assets)
    with assert_raises():
        _ = device.render(
            composer, post_renderer(), scene, assets, post_camera()
        )
    with assert_raises():
        _ = device.render(
            composer, Renderer(8, 8), scene, assets, post_camera(), -1.0
        )
    var wrong = RenderTarget(4, 4, BACKGROUND)
    with assert_raises():
        device.upload(wrong)
    with assert_raises():
        device.download(wrong)


def test_the_gpu_composer_matches_the_host_on_a_render_alone() raises:
    if skipped_for_lack_of_a_gpu("post render"):
        return
    assert_equal(compare_post(List[Pass]()), 1)


def test_the_gpu_composer_matches_the_host_on_a_motion_blur() raises:
    # The camera slides between frames, so the second frame's velocities
    # blur it. Each composer draws with a renderer of its own, which keeps
    # its own history.
    if skipped_for_lack_of_a_gpu("post motion blur"):
        return
    var assets = Assets()
    var scene = post_scene(assets)
    var host_renderer = post_renderer()
    var device_renderer = post_renderer()
    var host = EffectComposer()
    var device_side = EffectComposer()
    from postprocessing.composer import motion_blur_pass

    host.add_pass(render_pass())
    host.add_pass(motion_blur_pass(2, 8))
    device_side.add_pass(render_pass())
    device_side.add_pass(motion_blur_pass(2, 8))
    var device = GpuComposer(POST_WIDTH, POST_HEIGHT)
    var still = EffectComposer()
    still.add_pass(render_pass())
    for frame in range(2):
        var camera = post_camera()
        camera.place(
            Vector3(Float32(frame) * 0.2, 0.3, 3.0),
            Vector3(Float32(frame) * 0.2, 0, 0),
        )
        var cpu = host.render(host_renderer, scene, assets, camera, 0.25)
        var gpu = device.render(
            device_side, device_renderer, scene, assets, camera, 0.25
        )
        assert_equal(count_mismatches(cpu, gpu, 1), 0)
        if frame == 1:
            var sharp = still.render(
                post_renderer(), scene, assets, camera, 0.25
            )
            assert_true(count_mismatches(cpu, sharp, 2) > 20)


def test_the_gpu_composer_matches_the_host_on_a_sharpen() raises:
    # RCAS runs on the device through `rcas_pixel`, with and without its
    # noise attenuation.
    if skipped_for_lack_of_a_gpu("post sharpen"):
        return
    from postprocessing.composer import sharpen_pass

    assert_equal(compare_post(one_pass(sharpen_pass())), 1)
    assert_equal(compare_post(one_pass(sharpen_pass(0, True))), 1)


def test_the_gpu_composer_matches_the_host_on_a_crt() raises:
    # The CRT runs on the device through `crt_pixel`; its clock moves on
    # alike over two frames.
    if skipped_for_lack_of_a_gpu("post crt"):
        return
    from postprocessing.composer import crt_pass

    assert_equal(
        compare_post(one_pass(crt_pass(scanline_speed=0.5)), frames=2), 1
    )


def test_the_gpu_composer_matches_the_host_on_a_radial_blur() raises:
    # The radial blur runs on the device through `radial_blur_pixel`,
    # straight and premultiplied.
    if skipped_for_lack_of_a_gpu("post radial blur"):
        return
    from postprocessing.composer import radial_blur_pass

    assert_equal(compare_post(one_pass(radial_blur_pass())), 1)
    assert_equal(
        compare_post(
            one_pass(radial_blur_pass(0.3, 0.6, premultiplied_alpha=True))
        ),
        1,
    )


def test_the_gpu_composer_runs_the_other_display_nodes_on_the_host() raises:
    # The upsampling, the bilateral and depth-aware filters, the SSGI and
    # the SSS read the frame on the host, and agree with it.
    if skipped_for_lack_of_a_gpu("post display nodes on the host"):
        return
    from postprocessing.composer import (
        bilateral_blur_pass,
        depth_aware_blur_pass,
        fsr1_pass,
        ssgi_pass,
        sss_pass,
    )
    from animation.keyframe_track import LightIndex

    var steps = List[Pass]()
    steps.append(fsr1_pass(resolution_scale=0.5))
    steps.append(bilateral_blur_pass())
    steps.append(depth_aware_blur_pass())
    steps.append(ssgi_pass())
    # The scene's second light is its sun.
    steps.append(sss_pass(LightIndex(1)))
    assert_equal(compare_post(steps), 6)


def test_the_gpu_composer_matches_the_host_on_a_copy() raises:
    if skipped_for_lack_of_a_gpu("post copy"):
        return
    assert_equal(compare_post(one_pass(copy_pass(0.6))), 1)


def test_the_gpu_composer_matches_the_host_on_a_blur() raises:
    if skipped_for_lack_of_a_gpu("post blur"):
        return
    assert_equal(compare_post(one_pass(blur_pass(1.5))), 1)


def test_the_gpu_composer_matches_the_host_on_a_bloom() raises:
    if skipped_for_lack_of_a_gpu("post bloom"):
        return
    assert_equal(compare_post(one_pass(bloom_pass(1.2, 0.4, 0.3))), 1)


def test_the_gpu_composer_matches_the_host_on_a_film() raises:
    if skipped_for_lack_of_a_gpu("post film"):
        return
    # Two levels: the grain is a sine hash, and a device's `sin` may
    # differ from the host's in the last place, which the hash magnifies.
    assert_equal(compare_post(one_pass(film_pass(0.6)), 2, 2), 1)
    assert_equal(compare_post(one_pass(film_pass(0.6, True)), 2), 1)


def test_the_gpu_composer_matches_the_host_on_a_dot_screen() raises:
    if skipped_for_lack_of_a_gpu("post dot screen"):
        return
    assert_equal(compare_post(one_pass(dot_screen_pass())), 1)


def test_the_gpu_composer_matches_the_host_on_sepia_and_vignette() raises:
    if skipped_for_lack_of_a_gpu("post sepia and vignette"):
        return
    var steps = List[Pass]()
    steps.append(sepia_pass(0.8))
    steps.append(vignette_pass(1.2, 1.4))
    steps.append(luminosity_pass())
    assert_equal(compare_post(steps), 1)


def test_the_gpu_composer_matches_the_host_on_an_afterimage() raises:
    if skipped_for_lack_of_a_gpu("post afterimage"):
        return
    # Three frames: the first starts the trail, the others fade it.
    assert_equal(compare_post(one_pass(afterimage_pass(0.9)), 1, 3), 1)


def test_the_gpu_composer_fits_the_memories_to_an_open_pass_list() raises:
    if skipped_for_lack_of_a_gpu("post memories of an open pass list"):
        return
    # `passes` is an open list, so a pass can arrive without `add_pass`.
    # The GPU composer makes its memory before the frame runs, as the host
    # composer does, rather than read past the end of the memories.
    var assets = Assets()
    var scene = post_scene(assets)
    var camera = post_camera()
    var renderer = post_renderer()
    var host = EffectComposer()
    var device_side = EffectComposer()
    host.passes.append(render_pass())
    host.passes.append(afterimage_pass(0.9))
    device_side.passes.append(render_pass())
    device_side.passes.append(afterimage_pass(0.9))
    var device = GpuComposer(POST_WIDTH, POST_HEIGHT)
    for _ in range(2):
        var cpu = host.render(renderer, scene, assets, camera, 0.25)
        var gpu = device.render(
            device_side, renderer, scene, assets, camera, 0.25
        )
        assert_equal(count_mismatches(cpu, gpu, 1), 0)
    assert_equal(len(device_side.memories), 2)
    assert_equal(len(device_side.accumulations), 2)
    assert_equal(len(device_side.memories[1]), POST_WIDTH * POST_HEIGHT)
    # A pass popped from the list takes its memory with it.
    _ = device_side.passes.pop()
    _ = device.render(device_side, renderer, scene, assets, camera)
    assert_equal(len(device_side.memories), 1)
    assert_equal(len(device_side.accumulations), 1)


def test_the_gpu_composer_matches_the_host_on_an_output_pass() raises:
    if skipped_for_lack_of_a_gpu("post output"):
        return
    assert_equal(compare_post(one_pass(output_pass())), 1)


def test_the_gpu_composer_matches_the_host_on_fxaa() raises:
    if skipped_for_lack_of_a_gpu("post fxaa"):
        return
    var steps = List[Pass]()
    steps.append(output_pass())
    steps.append(fxaa_pass())
    assert_equal(compare_post(steps), 1)


def test_the_gpu_composer_runs_smaa_on_the_host() raises:
    if skipped_for_lack_of_a_gpu("post smaa"):
        return
    var steps = List[Pass]()
    steps.append(output_pass())
    steps.append(smaa_pass())
    steps.append(copy_pass(0.9))
    assert_equal(compare_post(steps), 2)


def test_the_gpu_composer_matches_the_host_on_a_bokeh() raises:
    if skipped_for_lack_of_a_gpu("post bokeh"):
        return
    var step = bokeh_pass(Length(3.0, METER), 0.05, 0.02)
    assert_equal(compare_post(one_pass(step)), 1)


def test_the_gpu_composer_matches_the_host_on_a_glitch() raises:
    if skipped_for_lack_of_a_gpu("post glitch"):
        return
    var wild = glitch_pass(16, 7)
    wild.glitch.go_wild = True
    # Two frames: the tear and the shift change, and the snow is a hash.
    assert_equal(compare_post(one_pass(wild), 2, 2), 1)
    # A bypassed frame launches nothing.
    var still = glitch_pass(16, 7)
    still.glitch.frame = 50
    still.glitch.trigger = 200
    assert_equal(compare_post(one_pass(still)), 1)


def test_the_gpu_composer_matches_the_host_on_each_halftone() raises:
    if skipped_for_lack_of_a_gpu("post halftone"):
        return
    var shapes: List[HalftoneShape] = [
        HALFTONE_DOT,
        HALFTONE_ELLIPSE,
        HALFTONE_LINE,
        HALFTONE_SQUARE,
    ]
    for index in range(len(shapes)):
        var step = halftone_pass(3.0)
        step.halftone.shape = shapes[index]
        step.halftone.scatter = 0.5
        step.halftone.blending = 0.7
        step.halftone.blending_mode = HALFTONE_MULTIPLY
        step.halftone.grayscale = index == 3
        assert_equal(compare_post(one_pass(step), 2), 1)
    var off = halftone_pass()
    off.halftone.disable = True
    assert_equal(compare_post(one_pass(off)), 1)
    # `HalftonePass.setSize`: a grid laid over another size.
    var sized = halftone_pass(3.0)
    sized.halftone.set_size(96, 64)
    assert_equal(compare_post(one_pass(sized), 2), 1)


def test_the_gpu_composer_matches_the_host_on_a_clear_and_a_texture() raises:
    if skipped_for_lack_of_a_gpu("post clear and texture"):
        return
    var steps = List[Pass]()
    steps.append(clear_pass(Color(40, 80, 120, 200)))
    # `compare_post` puts its checkerboard in place of the first texture.
    steps.append(texture_pass(TextureId(0), 0.5))
    assert_equal(compare_post(steps), 1)
    # A texture pass that clears first, as three.js's `clear` has it.
    var cleared = texture_pass(TextureId(0), 0.5)
    cleared.clear = True
    assert_equal(compare_post(one_pass(cleared)), 1)


def test_the_gpu_composer_matches_the_host_on_a_lut() raises:
    if skipped_for_lack_of_a_gpu("post lut"):
        return
    var steps = List[Pass]()
    steps.append(output_pass())
    # `compare_post` puts its table in place of the first one.
    steps.append(lut_pass(Data3DTextureId(0), 0.75))
    assert_equal(compare_post(steps), 1)


def test_the_gpu_composer_matches_the_host_on_each_shader_effect() raises:
    if skipped_for_lack_of_a_gpu("post shader effects"):
        return
    for value in range(18):
        var step = effect_pass(ShaderEffect(value))
        if step.effect.effect == MIRROR_SHADER:
            step.effect.side = MIRROR_TOP
        assert_equal(compare_post(one_pass(step)), 1)


def test_the_gpu_composer_matches_the_host_on_god_rays() raises:
    if skipped_for_lack_of_a_gpu("post god rays"):
        return
    var steps = List[Pass]()
    steps.append(god_rays_pass(Vector3(0.5, 2, -5), 0.4, True))
    # The depth is drawn on the host; the mask, the rays and the combine
    # run on the device.
    assert_equal(compare_post(steps), 1)
    steps[0].god_rays.fake_sun = False
    steps[0].god_rays.resolution_scale = 0.5
    assert_equal(compare_post(steps), 1)


def test_the_gpu_composer_matches_the_host_on_a_cube_texture() raises:
    if skipped_for_lack_of_a_gpu("post cube texture"):
        return
    # `compare_post` puts its cube in place of the first one.
    assert_equal(
        compare_post(one_pass(cube_texture_pass(CubeTextureId(0), 0.5))), 1
    )
    assert_equal(compare_post(one_pass(cube_texture_pass(CubeTextureId(0)))), 1)


comptime SCREEN_FRAGMENT = """
uniform sampler2D tDiffuse;
uniform sampler2D tSaved;
uniform float amount;
varying vec2 vUv;
void main() {
    vec4 now = texture2D(tDiffuse, vec2(1.0 - vUv.x, vUv.y));
    vec4 kept = texture2D(tSaved, vUv);
    gl_FragColor = vec4(mix(now.rgb, kept.bgr, amount), now.a);
}
"""


def test_the_gpu_composer_matches_the_host_on_a_save_and_a_shader() raises:
    if skipped_for_lack_of_a_gpu("post save and shader"):
        return
    var program = compile_shader_material(SCREEN_VERTEX_SHADER, SCREEN_FRAGMENT)
    program.set_uniform("amount", Float32(0.25))
    var programs = List[NodeProgram]()
    programs.append(program^)
    var steps = List[Pass]()
    steps.append(save_pass())
    steps.append(sepia_pass(0.8))
    var shader = shader_pass(NodeProgramId(0))
    shader.shader.saved = "tSaved"
    shader.shader.saved_pass = 1
    steps.append(shader^)
    assert_equal(compare_post(steps, programs=programs), 1)
    # Before the save pass has run, its image is transparent black.
    var early = List[Pass]()
    var first = shader_pass(NodeProgramId(0))
    first.shader.saved = "tSaved"
    first.shader.saved_pass = 2
    early.append(first^)
    early.append(save_pass())
    assert_equal(compare_post(early, programs=programs), 1)


def test_the_gpu_composer_runs_a_shader_that_reads_a_texture_on_the_host() raises:
    if skipped_for_lack_of_a_gpu("post shader texture"):
        return
    var program = compile_shader_material(
        SCREEN_VERTEX_SHADER,
        """
        uniform sampler2D tDiffuse;
        uniform sampler2D map;
        varying vec2 vUv;
        void main() {
            gl_FragColor = texture2D(tDiffuse, vUv) * texture2D(map, vUv);
        }
        """,
    )
    # `compare_post` adds its checkerboard as the first texture.
    program.set_texture("map", TextureId(0))
    var programs = List[NodeProgram]()
    programs.append(program^)
    assert_equal(
        compare_post(
            one_pass(shader_pass(NodeProgramId(0))), programs=programs
        ),
        2,
    )


def test_the_gpu_composer_masks_on_the_device() raises:
    if skipped_for_lack_of_a_gpu("post mask"):
        return
    var steps = List[Pass]()
    steps.append(mask_pass(Layers(UInt32(2))))
    steps.append(sepia_pass(1.0))
    steps.append(clear_pass(Color(0, 255, 0)))
    steps.append(clear_mask_pass())
    var inverse = mask_pass(Layers(UInt32(4)), True)
    steps.append(inverse^)
    steps.append(blur_pass(2.0))
    steps.append(clear_mask_pass())
    var disabled = copy_pass(0.1)
    disabled.enabled = False
    steps.append(disabled^)
    # The render pass and the two masks draw on the host.
    assert_equal(compare_post(steps), 3)


def test_the_gpu_composer_keeps_the_normals_the_screen_space_passes_read() raises:
    if skipped_for_lack_of_a_gpu("post screen space"):
        return
    # SSAO, SAO and SSR read the normal attachment, which the host frame
    # keeps through every round trip; a copy on the device sits between.
    var steps = List[Pass]()
    steps.append(ssao_pass())
    steps.append(copy_pass(0.9))
    steps.append(sao_pass())
    steps.append(ssr_pass())
    # The render pass and the three screen-space passes run on the host.
    assert_equal(compare_post(steps), 4)


# --- depth packing, distance and the fog switch ------------------------------


def packed_pair(
    kind: MaterialKind, packing: DepthPacking
) -> List[RasterVertex]:
    """Return `data_pair` of `kind` with a depth packing, each corner at its
    own world position, measured from a reference between one and nine
    meters."""
    var corners = data_pair(kind)
    for index in range(len(corners)):
        corners[index].depth_packing = packing
        corners[index].world = Vector3(
            Float32(index), Float32(index % 3) * 1.5, -2 - Float32(index)
        )
        corners[index].reference = Vector3(0.5, 0.25, 1)
        corners[index].near_distance = 1
        corners[index].far_distance = 9
    return corners^


def test_both_backends_agree_on_every_depth_packing() raises:
    # The kernel packs by the state table's packing with the host's own
    # function, and keeps a packed alpha, often zero, straight as the host
    # keeps it.
    if skipped_for_lack_of_a_gpu("both backends agree on the packings"):
        return
    for packing in [
        BASIC_DEPTH_PACKING,
        RGBA_DEPTH_PACKING,
        RGB_DEPTH_PACKING,
        RG_DEPTH_PACKING,
    ]:
        var corners = packed_pair(DEPTH, packing)
        var target = RenderTarget(36, 30, BACKGROUND)
        rasterize_all(corners, target, SHADE_TEXTURE)
        var cpu = target.resolve()
        var gpu = render_triangles(corners, 36, 30, BACKGROUND, SHADE_TEXTURE)
        assert_equal(count_mismatches(cpu, gpu), 0)


def unpacked(pixel: Color) -> Float32:
    """Return the number a pixel packed by `pack_depth_to_rgba` holds."""
    return unpack_rgba_to_depth(
        SIMD[DType.float32, 4](
            Float32(pixel.r) / 255,
            Float32(pixel.g) / 255,
            Float32(pixel.b) / 255,
            Float32(pixel.a) / 255,
        )
    )


def test_both_backends_agree_on_a_distance_material() raises:
    # The distance comes from the same interpolated world position on both
    # sides, measured and packed by the same function, and no fog reaches
    # it on either.
    if skipped_for_lack_of_a_gpu("both backends agree on a distance"):
        return
    var corners = packed_pair(DISTANCE, BASIC_DEPTH_PACKING)
    var fog = FogView(
        linear_fog(Color(255, 0, 0), Length(0.5, METER), Length(2.0, METER))
    )
    var target = RenderTarget(36, 30, BACKGROUND)
    rasterize_all(
        corners,
        target,
        SHADE_TEXTURE,
        TextureStore(),
        Lighting.uniform(),
        1,
        fog,
    )
    var cpu = target.resolve()
    var gpu = render_triangles(
        corners,
        36,
        30,
        BACKGROUND,
        SHADE_TEXTURE,
        TextureStore(),
        Lighting.uniform(),
        fog,
    )
    # Four bytes hold 32 bits, and a float has 24. The last byte is the
    # last places of the interpolation, which the two backends round
    # differently. So the two unpack to one distance, to a float's
    # precision, rather than agreeing byte for byte.
    for y in range(30):
        for x in range(36):
            assert_almost_equal(
                unpacked(cpu.get_pixel(x, y)),
                unpacked(gpu.get_pixel(x, y)),
                atol=Float64(1e-6),
            )
    # Light blended over packed pixels mixes with them as light on both
    # sides: a data pixel is premultiplied before it mixes. Over a packed
    # depth, whose four bytes agree exactly, since a distance's last
    # byte, its alpha, is rounding.
    var over = overlapping_pair()
    for index in range(len(over)):
        over[index].blend = BLEND
        over[index].color = FloatColor(1, 1, 1, 0.5)
    var both = packed_pair(DEPTH, RGBA_DEPTH_PACKING)
    for index in range(len(over)):
        both.append(over[index])
    var mixed = RenderTarget(36, 30, BACKGROUND)
    rasterize_all(both, mixed, SHADE_TEXTURE)
    var gpu_mixed = render_triangles(both, 36, 30, BACKGROUND, SHADE_TEXTURE)
    assert_equal(count_mismatches(mixed.resolve(), gpu_mixed, tolerance=1), 0)


def test_both_backends_leave_a_primitive_with_its_fog_off_unfogged() raises:
    # three.js's `fog = false`, on a triangle, a line and a point, read by
    # the kernel from the three state tables.
    if skipped_for_lack_of_a_gpu("both backends honor the fog switch"):
        return
    var view = FogView(
        linear_fog(Color(0, 0, 0), Length(1.0, METER), Length(3.0, METER))
    )
    var corners = data_pair(BASIC, 2.0)
    for index in range(3):
        corners[index].fog = False
    var lines = a_varying_line(
        2.5, 28.5, FloatColor(1, 1, 1), FloatColor(1, 1, 1), depth=2.0
    )
    lines[0].fog = False
    lines[1].fog = False
    var dot = a_point(30.5, 4.5, 3, 0.1, Color(255, 255, 255), depth=2)
    dot.fog = False
    var points: List[RasterVertex] = [dot]
    var target = RenderTarget(36, 30, BACKGROUND)
    rasterize_all(
        corners,
        target,
        SHADE_LIT,
        TextureStore(),
        Lighting.uniform(),
        1,
        view,
    )
    rasterize_lines_all(lines, target, 1, view)
    rasterize_points_all(points, target, SHADE_LIT, TextureStore(), 1, view)
    var cpu = target.resolve()
    var gpu = render_triangles(
        corners,
        36,
        30,
        BACKGROUND,
        SHADE_LIT,
        TextureStore(),
        Lighting.uniform(),
        view,
        NO_TONE_MAPPING,
        1.0,
        lines,
        points=points,
    )
    assert_equal(count_mismatches(cpu, gpu), 0)


# --- sheen, iridescence and anisotropy --------------------------------------


def with_gpu_layers(
    corners: List[RasterVertex], layers: LayerFactors
) -> List[RasterVertex]:
    """Return `corners` with every corner carrying `layers`."""
    var layered = corners.copy()
    for index in range(len(layered)):
        layered[index].layers = layers
    return layered^


def a_gpu_alpha_map() raises -> Texture:
    """Return a 2x2 linear map whose alpha is read and differs per texel,
    as a sheen roughness map is stored."""
    var pixels = List[UInt8]()
    for alpha in [255, 40, 160, 90]:
        pixels.append(200)
        pixels.append(100)
        pixels.append(50)
        pixels.append(UInt8(alpha))
    return Texture(2, 2, pixels^, REPEAT, BILINEAR, LINEAR, True, COVERAGE)


def gpu_layer_cases(
    map: TextureId, cloth: TextureId, env: CubeTextureId
) -> List[List[RasterVertex]]:
    """Return a sheen, a film and a stretch, each with and without its
    maps, over a rough dielectric and a smooth metal."""
    var cases = List[List[RasterVertex]]()
    var sheen = LayerFactors()
    sheen.sheen_color = Vector3(0.8, 0.3, 0.1)
    sheen.sheen_roughness = 0.4
    var film = LayerFactors()
    film.iridescence = 1
    film.iridescence_ior = 1.8
    var stretch = LayerFactors()
    stretch.anisotropy = Vector2(0.3, 0.6)
    var mapped_sheen = sheen
    mapped_sheen.sheen_color_map = map
    mapped_sheen.sheen_roughness_map = cloth
    var mapped_film = film
    mapped_film.iridescence_map = map
    mapped_film.thickness_map = map
    mapped_film.thickness_minimum = 0
    var mapped_stretch = stretch
    mapped_stretch.anisotropy_map = map
    for layers in [
        sheen,
        film,
        stretch,
        mapped_sheen,
        mapped_film,
        mapped_stretch,
    ]:
        cases.append(
            with_gpu_layers(physical_pair(PHYSICAL, 0.6, 0.0, env=env), layers)
        )
        cases.append(
            with_gpu_layers(physical_pair(PHYSICAL, 0.2, 1.0, env=env), layers)
        )
    return cases^


def test_both_backends_agree_on_a_sheen_a_film_and_a_stretch() raises:
    # The Charlie lobe, the thin film's Fresnel term and the stretched
    # GGX lobe, from the host's own functions, with and without their
    # maps, lit by every light and reflecting an environment along the
    # bent normal.
    if skipped_for_lack_of_a_gpu("both backends agree on the layers"):
        return
    var lighting = phong_lighting()
    var textures = TextureStore()
    var map = textures.add(a_gpu_data_map())
    var cloth = textures.add(a_gpu_alpha_map())
    var cubes = a_cube_store()
    for env in [NO_CUBE_TEXTURE, CubeTextureId(1)]:
        var cases = gpu_layer_cases(map, cloth, env)
        for index in range(len(cases)):
            ref corners = cases[index]
            for mode in [SHADE_LIT, SHADE_TEXTURE]:
                var target = RenderTarget(36, 30, BACKGROUND)
                rasterize_all(
                    corners,
                    target,
                    mode,
                    textures,
                    lighting,
                    cubes=cubes,
                )
                var cpu = target.resolve()
                var gpu = render_triangles(
                    corners,
                    36,
                    30,
                    BACKGROUND,
                    mode,
                    textures,
                    lighting,
                    cubes=cubes,
                )
                assert_true(
                    count_background(cpu, BACKGROUND) < 36 * 30,
                    "the triangles drew nothing",
                )
                assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)
    # And the layers change the picture.
    var plain = render_triangles(
        physical_pair(PHYSICAL, 0.6, 0.0),
        36,
        30,
        BACKGROUND,
        SHADE_LIT,
        textures,
        lighting,
    )
    var layered = render_triangles(
        gpu_layer_cases(map, cloth, NO_CUBE_TEXTURE)[0],
        36,
        30,
        BACKGROUND,
        SHADE_LIT,
        textures,
        lighting,
    )
    assert_true(count_mismatches(plain, layered) > 50, "the sheen did nothing")


def test_the_gpu_refuses_a_layer_map_it_cannot_sample() raises:
    # Each map stored the wrong way, or never uploaded: refused before the
    # launch, as the host refuses it before the first fragment.
    if skipped_for_lack_of_a_gpu("the gpu refuses a bad layer map"):
        return
    var textures = TextureStore()
    var covered_color = textures.add(
        Texture(1, 1, [UInt8(255), 255, 255, 255], REPEAT, NEAREST, SRGB, False)
    )
    var data = textures.add(a_gpu_data_map())
    var covered_srgb = textures.add(
        Texture(
            1,
            1,
            [UInt8(255), 255, 255, 255],
            REPEAT,
            NEAREST,
            SRGB,
            False,
            COVERAGE,
        )
    )
    var renderer = GpuRenderer(36, 30)
    renderer.set_textures(textures)
    var wrongs = List[LayerFactors]()
    var tint = LayerFactors()
    tint.sheen_color = Vector3(1, 1, 1)
    tint.sheen_color_map = covered_color
    wrongs.append(tint)
    for map in [covered_srgb, data]:
        var cloth = LayerFactors()
        cloth.sheen_color = Vector3(1, 1, 1)
        cloth.sheen_roughness_map = map
        wrongs.append(cloth)
    for map in [covered_srgb, TextureId(9)]:
        var film = LayerFactors()
        film.iridescence = 1
        film.iridescence_map = map
        wrongs.append(film)
        var thick = LayerFactors()
        thick.iridescence = 1
        thick.thickness_map = map
        wrongs.append(thick)
        var stretch = LayerFactors()
        stretch.anisotropy = Vector2(1, 0)
        stretch.anisotropy_map = map
        wrongs.append(stretch)
    for index in range(len(wrongs)):
        with assert_raises():
            renderer.draw(
                with_gpu_layers(
                    physical_pair(PHYSICAL, 0.5, 0.5), wrongs[index]
                ),
                BACKGROUND,
                SHADE_TEXTURE,
            )


# --- node materials ---------------------------------------------------------


def every_node(map: TextureId) raises -> NodeGraph:
    """Return a graph that reads every attribute and runs every operation,
    into all five fragment outputs."""
    var graph = NodeGraph()
    var uv = graph.uv()
    var texel = graph.texture(map, graph.mul(uv, graph.float(2)))
    var bands = graph.smoothstep(
        graph.float(0.2),
        graph.float(0.8),
        graph.fract(graph.mul(graph.swizzle(uv, "x"), graph.float(3))),
    )
    var wave = graph.mul(graph.sin(graph.time()), graph.float(0.1))
    var color = graph.add(
        graph.mix(graph.vertex_color(), graph.swizzle(texel, "rgb"), bands),
        wave,
    )
    graph.set_output(
        NODES_COLOR, graph.clamp(color, graph.float(0), graph.float(1))
    )
    var place = graph.position_world()
    graph.set_output(
        NODES_NORMAL,
        graph.mul(
            graph.vec3(0.3, 0.1, 0),
            graph.cos(graph.mul(graph.swizzle(place, "xyz"), graph.float(4))),
        ),
    )
    graph.set_output(
        NODES_OPACITY,
        graph.sub(
            graph.float(1),
            graph.mul(graph.swizzle(texel, "a"), graph.float(0.1)),
        ),
    )
    var seen = graph.normalize(graph.position_view())
    var rim = graph.sub(graph.float(1), graph.dot(seen, graph.normal_view()))
    graph.set_output(
        NODES_EMISSIVE, graph.mul(graph.uniform("rim", Color(40, 80, 160)), rim)
    )
    var bright = graph.step(
        graph.float(0.3), graph.length(graph.normal_world())
    )
    graph.set_output(
        NODES_OUTPUT,
        graph.mul(graph.pow(graph.lit(), graph.float(1.1)), bright),
    )
    return graph^


def with_nodes(var corners: List[RasterVertex], id: Int) -> List[RasterVertex]:
    """Return the corners naming a node program."""
    for index in range(len(corners)):
        corners[index].nodes = NodeProgramId(id)
    return corners^


def test_both_backends_run_a_node_graph_alike() raises:
    # The kernel reads the program out of the fog buffer and runs the
    # host's own interpreter over it: every attribute, every operation and
    # all five fragment outputs must reach the same pixels.
    if skipped_for_lack_of_a_gpu("both backends run a node graph alike"):
        return
    var textures = TextureStore()
    var map = textures.add(a_gpu_data_map())
    var store = NodeProgramStore()
    var id = store.add(every_node(map).compile())
    var view = Matrix4()
    view.elements[14] = -3
    store.set_frame(Duration(0.7, SECOND), view)
    var lighting = phong_lighting()
    var fog = FogView(
        linear_fog(Color(90, 100, 120), Length(0.0, METER), Length(2.0, METER))
    )
    var pairs = List[List[RasterVertex]]()
    pairs.append(
        with_nodes(phong_pair(FloatColor(0.3, 0.3, 0.3), 30.0), id.value)
    )
    pairs.append(with_nodes(physical_pair(PHYSICAL, 0.35, 0.4), id.value))
    # A sheen, a film and a stretch over the graph's color, normal and
    # emissive: the layers read what the graph wrote.
    var layered = LayerFactors()
    layered.sheen_color = Vector3(0.8, 0.3, 0.1)
    layered.sheen_roughness = 0.4
    layered.iridescence = 1
    layered.iridescence_ior = 1.8
    layered.anisotropy = Vector2(0.3, 0.6)
    pairs.append(
        with_nodes(
            with_gpu_layers(physical_pair(PHYSICAL, 0.35, 0.4), layered),
            id.value,
        )
    )
    for mode in [SHADE_TEXTURE, SHADE_LIT]:
        for index in range(len(pairs)):
            ref corners = pairs[index]
            var target = RenderTarget(36, 30, BACKGROUND)
            rasterize_all(
                corners,
                target,
                mode,
                textures,
                lighting,
                1,
                fog,
                programs=store,
            )
            var cpu = target.resolve()
            var gpu = render_triangles(
                corners,
                36,
                30,
                BACKGROUND,
                mode,
                textures,
                lighting,
                fog,
                programs=store,
            )
            assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)
            # And the graph really did something.
            var plain = render_triangles(
                with_nodes(corners.copy(), -1),
                36,
                30,
                BACKGROUND,
                mode,
                textures,
                lighting,
                fog,
            )
            assert_true(count_mismatches(gpu, plain) > 50)


def test_both_backends_draw_a_node_material_scene_alike() raises:
    # A shader material and a lit node material with a position node, in
    # a prepared frame: the host moves the vertices, and both backends
    # shade them with the frame's time and view.
    if skipped_for_lack_of_a_gpu("both backends draw a node scene alike"):
        return
    var renderer = Renderer(48, 36)
    renderer.set_background(BACKGROUND)
    renderer.time = Duration(1.25, SECOND)
    var assets = Assets()
    var map = assets.textures.add(a_gpu_data_map())
    var waves = NodeGraph()
    waves.set_output(
        NODES_POSITION,
        waves.mul(
            waves.normal_local(),
            waves.mul(
                waves.sin(
                    waves.add(
                        waves.time(), waves.swizzle(waves.position_local(), "x")
                    )
                ),
                waves.float(0.1),
            ),
        ),
    )
    waves.set_output(NODES_COLOR, waves.uniform("tint", Color(200, 120, 60)))
    var lit = assets.programs.add(waves.compile())
    var flat = assets.programs.add(every_node(map).compile())
    var box = assets.geometries.add(sphere(Length(0.6, METER), 16, 12))
    var scene = Scene()
    var left = Object3D()
    left.set_position(-0.6, 0, 0)
    var left_node = scene.add(left^)
    var right = Object3D()
    right.set_position(0.7, 0, 0)
    var right_node = scene.add(right^)
    light_the(scene)
    scene.update()
    scene.add_mesh(
        Mesh(
            box,
            assets.materials.add(
                Material(
                    Color(255, 255, 255),
                    kind=PHONG,
                    shininess=20,
                    specular=Color(60, 60, 60),
                    nodes=lit,
                )
            ),
            left_node,
        )
    )
    scene.add_mesh(
        Mesh(box, assets.materials.add(shader_material(flat)), right_node)
    )
    var camera = PerspectiveCamera(
        Angle(50.0, DEGREE),
        Float32(48) / Float32(36),
        Length(0.1, METER),
        Length(100.0, METER),
    )
    camera.place(Vector3(0.2, 0.4, 3.0), Vector3(0, 0, 0))
    var cpu = renderer.render(scene, assets, camera)
    var frame = renderer.prepare_frame(scene, assets, camera)
    var device = GpuRenderer(48, 36)
    device.set_textures(assets.textures)
    device.draw(
        frame.whole_corners(),
        BACKGROUND,
        SHADE_TEXTURE,
        Lighting(scene, eye=camera_position(scene, camera)),
        lines=frame.segments,
        draws=frame.draws,
        points=frame.points,
        programs=frame.programs,
    )
    assert_equal(count_mismatches(cpu, device.read_back(), tolerance=1), 0)


def test_the_gpu_refuses_a_program_it_cannot_run() raises:
    # A program that is not there, or one that reads a texture that is not
    # uploaded: refused before the launch, as the host refuses them before
    # a fragment.
    if skipped_for_lack_of_a_gpu("the gpu refuses a program it cannot run"):
        return
    var store = NodeProgramStore()
    _ = store.add(every_node(TextureId(3)).compile())
    var renderer = GpuRenderer(36, 30)
    with assert_raises(contains="No node program has that id"):
        renderer.draw(
            with_nodes(overlapping_pair(), 1),
            BACKGROUND,
            SHADE_LIT,
            programs=store,
        )
    with assert_raises(contains="reads a texture that has not been uploaded"):
        renderer.draw(
            with_nodes(overlapping_pair(), 0),
            BACKGROUND,
            SHADE_TEXTURE,
            programs=store,
        )
    # The uv view runs no program, and `SHADE_LIT` opens no texture.
    renderer.draw(
        with_nodes(overlapping_pair(), 1), BACKGROUND, SHADE_UV, programs=store
    )
    renderer.draw(
        with_nodes(overlapping_pair(), 0), BACKGROUND, SHADE_LIT, programs=store
    )
    # A second draw reuses the room the first made after the fog.
    renderer.draw(
        with_nodes(overlapping_pair(), 0), BACKGROUND, SHADE_LIT, programs=store
    )


from math.matrix3 import Matrix3


def the_node_library(map: TextureId) raises -> NodeGraph:
    """Return a graph that runs the rest of the node library on both
    backends: the new math, a loop and a branch, a discard, a varying, the
    derivatives, a texture uniform, the matrices, the noise, and the mask,
    ambient occlusion and depth outputs."""
    var graph = NodeGraph()
    var uv = graph.uv()
    var place = graph.position_world()
    var u = graph.swizzle(uv, "x")
    var v = graph.swizzle(uv, "y")
    # A texture uniform read at a coordinate the graph bends.
    var sampler = graph.texture_uniform("map", map)
    var texel = graph.texture(
        sampler, graph.fract(graph.mul(uv, graph.float(3)))
    )
    # A loop of octaves and a branch in it.
    var sum = graph.Var(graph.float(0))
    var index = graph.Loop(3, 1, 1)
    var octave = graph.perlin_noise(graph.mul(uv, index))
    graph.If(graph.greater_than(octave, graph.float(0)))
    graph.assign(sum, graph.add(graph.get(sum), graph.abs(octave)))
    graph.Else()
    graph.assign(
        sum,
        graph.sub(graph.get(sum), graph.mul(octave, graph.float(0.5))),
    )
    graph.End()
    graph.End()
    var solid = graph.mx_fractal_noise_float(place, 2)
    # The arc functions, the rounding and the logic.
    var angle = graph.atan2(
        graph.sub(v, graph.float(0.5)), graph.sub(u, graph.float(0.5))
    )
    var arcs = graph.add(
        graph.asin(graph.saturate(u)), graph.acos(graph.saturate(v))
    )
    var bands = graph.select(
        graph.logical_and(
            graph.less_than(
                graph.fract(graph.mul(angle, graph.float(2))), graph.float(0.5)
            ),
            graph.not_equal(
                graph.round(graph.mul(u, graph.float(7))), graph.float(3)
            ),
        ),
        graph.float(1),
        graph.float(0.25),
    )
    # The derivatives, and a varying of what the plane does not carry.
    var slope = graph.fwidth(graph.mul(uv, graph.float(40)))
    var bent = graph.varying(graph.mul(place, place))
    var turn = graph.uniform("turn", Matrix3())
    var turned = graph.mul(
        turn, graph.normalize(graph.add(bent, graph.vec3(0.1, 0.2, 0.3)))
    )
    var seen = graph.swizzle(
        graph.mul(
            graph.camera_view_matrix(), graph.join([place, graph.float(1)])
        ),
        "z",
    )
    var color = graph.join(
        [
            graph.mix(graph.swizzle(texel, "r"), bands, graph.float(0.5)),
            graph.saturate(
                graph.add(graph.get(sum), graph.swizzle(slope, "x"))
            ),
            graph.saturate(
                graph.add(
                    graph.mul(arcs, graph.float(0.2)),
                    graph.mul(graph.abs(solid), graph.swizzle(turned, "z")),
                )
            ),
        ]
    )
    graph.set_output(
        NODES_COLOR, graph.clamp(color, graph.float(0), graph.float(1))
    )
    graph.set_output(
        NODES_EMISSIVE,
        graph.mul(
            graph.vec3(0.1, 0.05, 0),
            graph.add(
                graph.sign(seen),
                graph.trunc(
                    graph.mod(graph.mul(v, graph.float(9)), graph.float(2))
                ),
            ),
        ),
    )
    graph.set_output(
        NODES_AO,
        graph.smoothstep(graph.float(0), graph.float(1), graph.length(uv)),
    )
    graph.set_output(
        NODES_DEPTH,
        graph.add(
            graph.float(0.3),
            graph.mul(graph.swizzle(slope, "y"), graph.float(0.01)),
        ),
    )
    # A hole where the coordinates' step lands on a band.
    graph.If(
        graph.greater_than(
            graph.fract(graph.mul(graph.add(u, v), graph.float(5))),
            graph.float(0.9),
        )
    )
    graph.Discard()
    graph.End()
    graph.set_output(
        NODES_MASK,
        graph.greater_than(
            graph.distance(uv, graph.vec2(0.5, 0.5)), graph.float(0.05)
        ),
    )
    return graph^


def test_both_backends_run_the_node_library_alike() raises:
    # The kernel runs the host's interpreter over the program in the fog
    # buffer: the new math, the control flow, the derivatives by the
    # triangle's plane, a varying's corners, and the three new outputs must
    # reach the same pixels.
    if skipped_for_lack_of_a_gpu("both backends run the node library alike"):
        return
    var textures = TextureStore()
    var map = textures.add(a_gpu_data_map())
    var store = NodeProgramStore()
    var id = store.add(the_node_library(map).compile())
    var turn = Matrix3()
    turn.elements[1] = 0.5
    store.get(id).set_uniform("turn", turn)
    var view = Matrix4()
    view.elements[14] = -3
    store.set_frame(Duration(0.4, SECOND), view)
    var lighting = phong_lighting()
    var pairs = List[List[RasterVertex]]()
    pairs.append(
        with_nodes(phong_pair(FloatColor(0.3, 0.3, 0.3), 30.0), id.value)
    )
    pairs.append(with_nodes(physical_pair(PHYSICAL, 0.35, 0.4), id.value))
    for mode in [SHADE_TEXTURE, SHADE_LIT]:
        for index in range(len(pairs)):
            ref corners = pairs[index]
            var target = RenderTarget(36, 30, BACKGROUND)
            rasterize_all(
                corners,
                target,
                mode,
                textures,
                lighting,
                1,
                programs=store,
            )
            var cpu = target.resolve()
            var gpu = render_triangles(
                corners,
                36,
                30,
                BACKGROUND,
                mode,
                textures,
                lighting,
                programs=store,
            )
            assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)
            var plain = render_triangles(
                with_nodes(corners.copy(), -1),
                36,
                30,
                BACKGROUND,
                mode,
                textures,
                lighting,
            )
            assert_true(count_mismatches(gpu, plain) > 50)


def stops_at_a_square(
    mut graph: NodeGraph, args: List[NodeRef]
) raises -> NodeRef:
    """Return the first whole number whose square passes `args[0]`, or
    eight: a `Return` inside a loop."""
    var i = graph.Loop(8)
    graph.If(graph.greater_than(graph.mul(i, i), args[0]))
    graph.Return(i)
    graph.End()
    graph.End()
    return graph.float(8)


def the_node_control_flow() raises -> NodeGraph:
    """Return a graph of `Break`, `Continue`, `Return` and the matrix
    functions, each driven by where the fragment is."""
    var graph = NodeGraph()
    var uv = graph.uv()
    var u = graph.swizzle(uv, "x")
    var v = graph.swizzle(uv, "y")
    var scaled = graph.mul(u, graph.float(10))
    # Odd steps skipped, and the loop left once past the scaled u.
    var sum = graph.Var(graph.float(0))
    var index = graph.Loop(10)
    graph.If(graph.greater_than(index, scaled))
    graph.Break()
    graph.End()
    graph.If(
        graph.greater_than(graph.mod(index, graph.float(2)), graph.float(0.5))
    )
    graph.Continue()
    graph.End()
    graph.assign(sum, graph.add(graph.get(sum), index))
    graph.End()
    var search = NodeFn("stops", [NODES_FLOAT], NODES_FLOAT, stops_at_a_square)
    var found = graph.call(search, [graph.mul(v, graph.float(40))])
    # A matrix of the coordinates, its inverse, transpose and determinant.
    var m = graph.mat3(
        graph.join([graph.add(u, graph.float(1)), v, graph.float(0)]),
        graph.join([graph.float(0), graph.add(v, graph.float(1)), u]),
        graph.vec3(0.2, 0, 1),
    )
    var solved = graph.mul(graph.inverse(m), graph.vec3(1, 1, 1))
    var turned = graph.mul(graph.transpose(m), graph.vec3(0.5, 0.25, 1))
    # The noises and the bits, each at a point the fragment moves.
    var cells = graph.mul(uv, graph.float(6))
    var noise = graph.add(
        graph.swizzle(graph.perlin_noise_vec3(cells), "x"),
        graph.add(
            graph.swizzle(graph.worley_noise(cells, graph.float(0.8), 2), "y"),
            graph.cell_noise_float(graph.join([cells, u])),
        ),
    )
    var bits = graph.bit_xor(
        graph.integer(graph.mul(u, graph.float(16))),
        graph.shift_left(
            graph.unsigned(graph.mul(v, graph.float(4))), graph.float(2)
        ),
    )
    var color = graph.join(
        [
            graph.saturate(graph.mul(graph.get(sum), graph.float(0.05))),
            graph.saturate(graph.mul(found, graph.float(0.125))),
            graph.saturate(
                graph.add(
                    graph.mul(graph.determinant(m), graph.float(0.2)),
                    graph.mul(
                        graph.add(
                            graph.swizzle(graph.add(solved, turned), "z"),
                            graph.add(
                                noise, graph.mul(bits, graph.float(0.02))
                            ),
                        ),
                        graph.float(0.2),
                    ),
                )
            ),
        ]
    )
    graph.set_output(NODES_COLOR, color)
    return graph^


def test_both_backends_run_node_control_flow_and_matrices_alike() raises:
    # Break, Continue and Return are flags and selects, and the matrix
    # functions are vector operations: the kernel's interpreter must give
    # the host's pixels.
    if skipped_for_lack_of_a_gpu("both backends run node control flow alike"):
        return
    var textures = TextureStore()
    var store = NodeProgramStore()
    var id = store.add(the_node_control_flow().compile())
    var lighting = phong_lighting()
    var corners = with_nodes(
        phong_pair(FloatColor(0.3, 0.3, 0.3), 30.0), id.value
    )
    for mode in [SHADE_TEXTURE, SHADE_LIT]:
        var target = RenderTarget(36, 30, BACKGROUND)
        rasterize_all(
            corners, target, mode, textures, lighting, 1, programs=store
        )
        var cpu = target.resolve()
        var gpu = render_triangles(
            corners,
            36,
            30,
            BACKGROUND,
            mode,
            textures,
            lighting,
            programs=store,
        )
        assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)
        var plain = render_triangles(
            with_nodes(corners.copy(), -1),
            36,
            30,
            BACKGROUND,
            mode,
            textures,
            lighting,
        )
        assert_true(count_mismatches(gpu, plain) > 50)


def test_both_backends_read_a_triangles_facing_alike() raises:
    # TSL's frontFacing and GLSL's gl_FrontFacing ride in the triangle's
    # state: the kernel must read them as the host does.
    if skipped_for_lack_of_a_gpu("both backends read the facing alike"):
        return
    var graph = NodeGraph()
    graph.set_output(
        NODES_COLOR,
        graph.join(
            [
                graph.front_facing(),
                graph.gl_front_facing(),
                graph.mul(graph.face_direction(), graph.float(-1)),
            ]
        ),
    )
    var textures = TextureStore()
    var store = NodeProgramStore()
    var id = store.add(graph.compile())
    var lighting = phong_lighting()
    for flip in [False, True]:
        var corners = with_nodes(
            phong_pair(FloatColor(0.3, 0.3, 0.3), 30.0), id.value
        )
        # The first triangle is seen from behind, the second from the front.
        corners[0].seen_from_behind = True
        corners[0].flip_sided = flip
        corners[3].flip_sided = flip
        var target = RenderTarget(36, 30, BACKGROUND)
        rasterize_all(
            corners, target, SHADE_LIT, textures, lighting, 1, programs=store
        )
        var cpu = target.resolve()
        var gpu = render_triangles(
            corners,
            36,
            30,
            BACKGROUND,
            SHADE_LIT,
            textures,
            lighting,
            programs=store,
        )
        # The facing is exact; the phong shading of it rounds.
        assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)


def test_both_backends_read_a_texture_at_a_level_alike() raises:
    # textureLod: the graph gives the level, not the footprint, and both
    # backends read it through the host's plan of levels.
    if skipped_for_lack_of_a_gpu("both backends read a texture level alike"):
        return
    var textures = TextureStore()
    var board = textures.add(
        checkerboard(
            64,
            8,
            Color(240, 60, 20),
            Color(20, 40, 200),
            REPEAT,
            BILINEAR,
            mipmapped=True,
        )
    )
    var graph = NodeGraph()
    var uv = graph.uv()
    var level = graph.mul(graph.swizzle(uv, "x"), graph.float(1.5))
    graph.set_output(
        NODES_COLOR,
        graph.swizzle(graph.texture_level(board, uv, level), "rgb"),
    )
    var store = NodeProgramStore()
    var id = store.add(graph.compile())
    var corners = List[RasterVertex]()
    corners.append(lit_corner(0, 0, 1, 0, 4, board))
    corners.append(lit_corner(24, 0, 1, 4, 4, board))
    corners.append(lit_corner(24, 24, 1, 4, 0, board))
    corners.append(lit_corner(0, 0, 1, 0, 4, board))
    corners.append(lit_corner(24, 24, 1, 4, 0, board))
    corners.append(lit_corner(0, 24, 1, 0, 0, board))
    corners = with_nodes(corners^, id.value)
    var lighting = phong_lighting()
    var target = RenderTarget(24, 24, BACKGROUND)
    rasterize_all(
        corners, target, SHADE_TEXTURE, textures, lighting, 1, programs=store
    )
    var cpu = target.resolve()
    var gpu = render_triangles(
        corners,
        24,
        24,
        BACKGROUND,
        SHADE_TEXTURE,
        textures,
        lighting,
        programs=store,
    )
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)
    # The left edge reads the full-size board, whose colors the footprint's
    # level would have blended away.
    var extreme = 0
    for y in range(24):
        var shown = cpu.get_pixel(0, y)
        if shown.r > 150 or shown.b > 150:
            extreme += 1
    assert_true(extreme > 0)


def test_both_backends_read_explicit_texture_gradients_alike() raises:
    if skipped_for_lack_of_a_gpu(
        "both backends read explicit texture gradients"
    ):
        return
    for anisotropy in [1, 8]:
        var image = checkerboard(
            64,
            8,
            Color(240, 60, 20, 192),
            Color(20, 40, 200, 64),
            REPEAT,
            BILINEAR,
            mipmapped=True,
        )
        image.anisotropy = anisotropy
        image.flip_y = anisotropy == 8
        # Explicit nodes receive placed UVs. These fields must not add a
        # second transform when their sampler uses explicit gradients.
        image.repeat = Vector2(3, 2)
        image.offset = Vector2(0.2, 0.1)
        var textures = TextureStore()
        var board = textures.add(image^)
        var graph = NodeGraph()
        var uv = graph.add(
            graph.mul(graph.uv(), graph.vec2(0.5, 2)), graph.vec2(0.125, 0)
        )
        var dx = graph.mul(
            graph.uniform("dx", Vector2(0.125, 0.03125)),
            graph.add(graph.float(1), graph.swizzle(graph.uv(), "x")),
        )
        var dy = graph.uniform("dy", Vector2(0.03125, 0.0625))
        var sampled = graph.texture_grad(
            graph.texture_uniform("map", board), uv, dx, dy
        )
        graph.set_output(NODES_COLOR, graph.swizzle(sampled, "rgb"))
        graph.set_output(NODES_OPACITY, graph.swizzle(sampled, "a"))
        var store = NodeProgramStore()
        var id = store.add(graph.compile())
        var corners = List[RasterVertex]()
        corners.append(lit_corner(0, 0, 1, 0, 4, board))
        corners.append(lit_corner(24, 0, 1, 4, 4, board))
        corners.append(lit_corner(24, 24, 1, 4, 0, board))
        corners.append(lit_corner(0, 0, 1, 0, 4, board))
        corners.append(lit_corner(24, 24, 1, 4, 0, board))
        corners.append(lit_corner(0, 24, 1, 0, 0, board))
        corners = with_nodes(corners^, id.value)
        var lighting = phong_lighting()
        var target = RenderTarget(24, 24, BACKGROUND)
        rasterize_all(
            corners,
            target,
            SHADE_TEXTURE,
            textures,
            lighting,
            1,
            programs=store,
        )
        var cpu = target.resolve()
        var gpu = render_triangles(
            corners,
            24,
            24,
            BACKGROUND,
            SHADE_TEXTURE,
            textures,
            lighting,
            programs=store,
        )
        assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)
        var center = cpu.get_pixel(12, 12)
        assert_true(
            center.r != BACKGROUND.r
            or center.g != BACKGROUND.g
            or center.b != BACKGROUND.b
        )


def test_both_backends_fetch_a_texel_and_a_size_alike() raises:
    # texelFetch and textureSize: whole numbers name the texel, wrapped,
    # at a level held inside the chain.
    if skipped_for_lack_of_a_gpu("both backends fetch a texel alike"):
        return
    var textures = TextureStore()
    var board = textures.add(
        checkerboard(
            64,
            8,
            Color(240, 60, 20),
            Color(20, 40, 200),
            REPEAT,
            BILINEAR,
            mipmapped=True,
        )
    )
    var graph = NodeGraph()
    var named = graph.texture_uniform("board", board)
    var cells = graph.floor(graph.mul(graph.uv(), graph.float(20)))
    var level = graph.floor(
        graph.mul(graph.swizzle(graph.uv(), "y"), graph.float(8))
    )
    var texel = graph.texture_load(named, cells, level)
    var size = graph.texture_size(named, level)
    graph.set_output(
        NODES_COLOR,
        graph.join(
            [
                graph.swizzle(texel, "r"),
                graph.swizzle(texel, "b"),
                graph.div(graph.swizzle(size, "x"), graph.float(64)),
            ]
        ),
    )
    var store = NodeProgramStore()
    var id = store.add(graph.compile())
    var corners = List[RasterVertex]()
    corners.append(lit_corner(0, 0, 1, 0, 4, board))
    corners.append(lit_corner(24, 0, 1, 4, 4, board))
    corners.append(lit_corner(24, 24, 1, 4, 0, board))
    corners.append(lit_corner(0, 0, 1, 0, 4, board))
    corners.append(lit_corner(24, 24, 1, 4, 0, board))
    corners.append(lit_corner(0, 24, 1, 0, 0, board))
    corners = with_nodes(corners^, id.value)
    var lighting = phong_lighting()
    var target = RenderTarget(24, 24, BACKGROUND)
    rasterize_all(
        corners, target, SHADE_TEXTURE, textures, lighting, 1, programs=store
    )
    var cpu = target.resolve()
    var gpu = render_triangles(
        corners,
        24,
        24,
        BACKGROUND,
        SHADE_TEXTURE,
        textures,
        lighting,
        programs=store,
    )
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)


def test_both_backends_read_a_custom_attribute_alike() raises:
    # Each corner carries its own custom floats, which the kernel packs in
    # its lanes and interpolates as the host does.
    if skipped_for_lack_of_a_gpu("both backends read an attribute alike"):
        return
    var graph = NodeGraph()
    var tint = graph.attribute("tint", NODES_VEC3)
    var glow = graph.attribute("glow", NODES_FLOAT)
    graph.set_output(
        NODES_COLOR, graph.add(tint, graph.join([glow, glow, glow]))
    )
    var textures = TextureStore()
    var store = NodeProgramStore()
    var id = store.add(graph.compile())
    var lighting = phong_lighting()
    var corners = with_nodes(
        phong_pair(FloatColor(0.3, 0.3, 0.3), 30.0), id.value
    )
    for index in range(len(corners)):
        var k = Float32(index)
        corners[index].custom = SIMD[DType.float32, 8](
            0.1 * k, 0.9 - 0.1 * k, 0.05 * k, 0.02 * k, 0, 0, 0, 0
        )
    var target = RenderTarget(36, 30, BACKGROUND)
    rasterize_all(
        corners, target, SHADE_LIT, textures, lighting, 1, programs=store
    )
    var cpu = target.resolve()
    var gpu = render_triangles(
        corners,
        36,
        30,
        BACKGROUND,
        SHADE_LIT,
        textures,
        lighting,
        programs=store,
    )
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)


def test_both_backends_read_a_cube_in_a_graph_alike() raises:
    # The kernel keeps a cube read's first row in the texture table where
    # the host keeps its id; both read the same face in the same place.
    if skipped_for_lack_of_a_gpu("both backends read a cube alike"):
        return
    var textures = TextureStore()
    var cubes = CubeTextureStore()
    _ = cubes.add(a_gpu_cube())
    var sky = cubes.add(a_gpu_cube())
    var graph = NodeGraph()
    var uv = graph.uv()
    var direction = graph.join(
        [
            graph.sub(graph.swizzle(uv, "x"), graph.float(0.5)),
            graph.sub(graph.swizzle(uv, "y"), graph.float(0.5)),
            graph.float(0.3),
        ]
    )
    var read = graph.texture_cube(graph.cube_uniform("sky", sky), direction)
    graph.set_output(NODES_COLOR, graph.swizzle(read, "rgb"))
    var store = NodeProgramStore()
    var id = store.add(graph.compile())
    var corners = with_nodes(
        phong_pair(FloatColor(0.3, 0.3, 0.3), 30.0), id.value
    )
    var lighting = phong_lighting()
    var target = RenderTarget(36, 30, BACKGROUND)
    rasterize_all(
        corners,
        target,
        SHADE_TEXTURE,
        textures,
        lighting,
        1,
        cubes=cubes,
        programs=store,
    )
    var cpu = target.resolve()
    var gpu = render_triangles(
        corners,
        36,
        30,
        BACKGROUND,
        SHADE_TEXTURE,
        textures,
        lighting,
        cubes=cubes,
        programs=store,
    )
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)


def a_gpu_stack() raises -> VolumeImage:
    """Return four texels a side and three deep, each its own color."""
    var texels = List[UInt8]()
    for z in range(3):
        for y in range(4):
            for x in range(4):
                texels.append(UInt8(40 + 60 * x))
                texels.append(UInt8(30 + 50 * y))
                texels.append(UInt8(60 + 80 * z))
                texels.append(255)
    return VolumeImage.of_bytes(4, 4, 3, texels)


def a_stack_program(
    cloud: Data3DTextureId, layers: DataArrayTextureId
) raises -> NodeProgram:
    """Return a program that reads a 3D texture and an array texture at
    the surface's coordinate and multiplies the two."""
    var graph = NodeGraph()
    var uv = graph.uv()
    var u = graph.swizzle(uv, "x")
    var v = graph.swizzle(uv, "y")
    var deep = graph.texture_3d(
        graph.volume_uniform("cloud", cloud),
        graph.join([u, v, graph.float(0.4)]),
    )
    var layered = graph.texture_array(
        graph.array_uniform("layers", layers),
        graph.join([v, u, graph.float(1.2)]),
    )
    graph.set_output(
        NODES_COLOR, graph.swizzle(graph.mul(deep, layered), "rgb")
    )
    return graph.compile()


def test_both_backends_read_a_3d_and_an_array_texture_alike() raises:
    # The kernel reads each texture's decoded block after the programs in
    # the fog buffer, through the same filters the host reads.
    if skipped_for_lack_of_a_gpu("both backends read stacked textures alike"):
        return
    var textures = TextureStore()
    var volumes = Data3DTextureStore()
    _ = volumes.add(Data3DTexture(a_gpu_stack()))
    var cloud = volumes.add(Data3DTexture(a_gpu_stack(), filter=BILINEAR))
    var arrays = DataArrayTextureStore()
    var layers = arrays.add(
        DataArrayTexture(a_gpu_stack(), wrap=REPEAT, filter=BILINEAR)
    )
    var store = NodeProgramStore()
    var id = store.add(a_stack_program(cloud, layers))
    var corners = with_nodes(
        phong_pair(FloatColor(0.3, 0.3, 0.3), 30.0), id.value
    )
    var lighting = phong_lighting()
    var target = RenderTarget(36, 30, BACKGROUND)
    rasterize_all(
        corners,
        target,
        SHADE_TEXTURE,
        textures,
        lighting,
        1,
        programs=store,
        volumes=volumes,
        arrays=arrays,
    )
    var cpu = target.resolve()
    var gpu = render_triangles(
        corners,
        36,
        30,
        BACKGROUND,
        SHADE_TEXTURE,
        textures,
        lighting,
        programs=store,
        volumes=volumes,
        arrays=arrays,
    )
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)


def test_a_rejected_volume_upload_keeps_the_previous_texture_state() raises:
    from render.texture import data_texture

    if skipped_for_lack_of_a_gpu(
        "a rejected volume upload keeps its old state"
    ):
        return
    var renderer = GpuRenderer(2, 2)
    renderer.set_textures(TextureStore())
    var textures = TextureStore()
    _ = textures.add(data_texture(1, 1, [1.0, 0.0, 0.0, 1.0]))
    var volumes = Data3DTextureStore()
    _ = volumes.add(Data3DTexture(a_gpu_stack()))
    volumes.textures[0].image.width = (1 << 24) + 1
    with assert_raises(contains="exactly representable"):
        renderer.set_textures(textures, volumes=volumes)
    assert_equal(renderer.uploaded, 0)
    assert_equal(len(renderer.volume_starts), 0)
    assert_equal(len(renderer.volume_floats), 0)


def test_the_gpu_refuses_a_stacked_texture_or_a_cube_it_cannot_read() raises:
    if skipped_for_lack_of_a_gpu("the gpu refuses a stacked texture"):
        return
    var store = NodeProgramStore()
    var no_cloud = store.add(
        a_stack_program(NO_DATA_3D_TEXTURE, DataArrayTextureId(0))
    )
    var no_layers = store.add(
        a_stack_program(Data3DTextureId(0), NO_DATA_ARRAY_TEXTURE)
    )
    var both = store.add(
        a_stack_program(Data3DTextureId(0), DataArrayTextureId(0))
    )
    var graph = NodeGraph()
    var read = graph.texture_cube(
        graph.cube_uniform("sky"), graph.vec3(0, 0, 1)
    )
    graph.set_output(NODES_COLOR, graph.swizzle(read, "rgb"))
    var sky = store.add(graph.compile())
    var pair = phong_pair(FloatColor(0.3, 0.3, 0.3), 30.0)
    var renderer = GpuRenderer(36, 30)
    with assert_raises(contains="names no texture; call set_volume() first"):
        renderer.draw(
            with_nodes(pair.copy(), no_cloud.value),
            BACKGROUND,
            SHADE_TEXTURE,
            programs=store,
        )
    with assert_raises(contains="reads a 3D texture that has not been"):
        renderer.draw(
            with_nodes(pair.copy(), both.value),
            BACKGROUND,
            SHADE_TEXTURE,
            programs=store,
        )
    var volumes = Data3DTextureStore()
    _ = volumes.add(Data3DTexture(a_gpu_stack()))
    renderer.set_textures(TextureStore(), volumes=volumes)
    with assert_raises(contains="names no texture; call set_array() first"):
        renderer.draw(
            with_nodes(pair.copy(), no_layers.value),
            BACKGROUND,
            SHADE_TEXTURE,
            programs=store,
        )
    with assert_raises(contains="reads an array texture that has not been"):
        renderer.draw(
            with_nodes(pair.copy(), both.value),
            BACKGROUND,
            SHADE_TEXTURE,
            programs=store,
        )
    with assert_raises(contains="names no cube; call set_cube() first"):
        renderer.draw(
            with_nodes(pair.copy(), sky.value),
            BACKGROUND,
            SHADE_TEXTURE,
            programs=store,
        )
    store.get(sky).set_cube("sky", CubeTextureId(0))
    with assert_raises(contains="reads a cube that has not been uploaded"):
        renderer.draw(
            with_nodes(pair.copy(), sky.value),
            BACKGROUND,
            SHADE_TEXTURE,
            programs=store,
        )


def test_both_backends_run_a_graph_on_points_alike() raises:
    # A texture read at gl_PointCoord, the coordinate's step across a
    # pixel, a custom attribute, a round mask, an opacity and an output
    # that reads the pixel's place: all from the point's own lanes.
    if skipped_for_lack_of_a_gpu("both backends run a graph on points"):
        return
    var textures = TextureStore()
    var board = textures.add(
        checkerboard(
            32, 4, Color(240, 200, 120), Color(30, 60, 120), REPEAT, BILINEAR
        )
    )
    var graph = NodeGraph()
    var place = graph.point_coord()
    var across = graph.swizzle(place, "x")
    var read = graph.texture(graph.texture_uniform("map", board), place)
    var tinted = graph.mul(
        graph.swizzle(read, "rgb"),
        graph.add(
            graph.attribute("tint", NODES_VEC3),
            graph.join([across, graph.dfdx(across), graph.float(0.2)]),
        ),
    )
    graph.set_output(NODES_COLOR, tinted)
    graph.set_output(NODES_OPACITY, graph.float(0.7))
    graph.set_output(
        NODES_MASK,
        graph.less_than(
            graph.length(graph.sub(place, graph.vec2(0.5, 0.5))),
            graph.float(0.5),
        ),
    )
    graph.set_output(
        NODES_OUTPUT,
        graph.mul(
            graph.lit(),
            graph.add(
                graph.vec3(0.5, 0.5, 0.5),
                graph.mul(
                    graph.swizzle(graph.frag_coord(), "xyz"),
                    graph.float(0.01),
                ),
            ),
        ),
    )
    var store = NodeProgramStore()
    var id = store.add(graph.compile())
    var points: List[RasterVertex] = [
        a_point(8.5, 8.5, 12, 0.5, Color(255, 255, 255)),
        a_point(24.5, 10.5, 7, 0.4, Color(255, 255, 255), BLEND),
        a_point(40.5, 20.5, 14, 0.6, Color(255, 255, 255), alpha_test=0.5),
    ]
    for index in range(len(points)):
        points[index].nodes = id
        points[index].custom = SIMD[DType.float32, 8](
            0.2 * Float32(index), 0.5, 1 - 0.3 * Float32(index), 0, 0, 0, 0, 0
        )
    for mode in [SHADE_TEXTURE, SHADE_LIT, SHADE_UV]:
        var target = RenderTarget(48, 36, BACKGROUND)
        rasterize_frame(
            List[RasterVertex](),
            List[RasterVertex](),
            [Draw(DRAW_POINTS, 0, len(points))],
            target,
            mode,
            textures,
            Lighting.uniform(),
            1,
            points=points,
            programs=store,
        )
        var cpu = target.resolve(1, NO_TONE_MAPPING, 1.0)
        var gpu = render_triangles(
            List[RasterVertex](),
            48,
            36,
            BACKGROUND,
            mode,
            textures,
            Lighting.uniform(),
            points=points,
            programs=store,
        )
        var drawn = 48 * 36 - count_background(cpu, BACKGROUND)
        assert_true(drawn > 100, "the points barely drew anything")
        assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)


def test_both_backends_run_a_graph_on_lines_alike() raises:
    # A texture read along each segment, the coordinate's step across a
    # pixel, a custom attribute, a dashed mask, an opacity, the fog and an
    # output that reads the pixel's place, two pixels wide.
    if skipped_for_lack_of_a_gpu("both backends run a graph on lines"):
        return
    var textures = TextureStore()
    var board = textures.add(
        checkerboard(
            32, 4, Color(240, 200, 120), Color(30, 60, 120), REPEAT, BILINEAR
        )
    )
    var graph = NodeGraph()
    var u = graph.swizzle(graph.uv(), "x")
    var read = graph.texture(
        graph.texture_uniform("map", board),
        graph.join([u, graph.float(0.3)]),
    )
    graph.set_output(
        NODES_COLOR,
        graph.mul(
            graph.swizzle(read, "rgb"),
            graph.add(
                graph.attribute("tint", NODES_VEC3),
                graph.join([u, graph.mul(graph.dfdx(u), graph.float(8)), u]),
            ),
        ),
    )
    graph.set_output(NODES_OPACITY, graph.float(0.8))
    graph.set_output(
        NODES_MASK,
        graph.less_than(
            graph.fract(graph.mul(u, graph.float(5))), graph.float(0.7)
        ),
    )
    graph.set_output(
        NODES_OUTPUT,
        graph.add(
            graph.lit(),
            graph.mul(
                graph.swizzle(graph.frag_coord(), "xyz"), graph.float(0.005)
            ),
        ),
    )
    var store = NodeProgramStore()
    var id = store.add(graph.compile())
    var segments = List[RasterVertex]()
    segments.extend(a_line(3.5, 4.5, 44.5, 9.5, 0.4, Color(255, 255, 255)))
    segments.extend(
        a_line(6.5, 30.5, 12.5, 3.5, 0.5, Color(255, 255, 255), BLEND)
    )
    segments.extend(a_line(40.5, 32.5, 20.5, 18.5, 0.6, Color(255, 255, 255)))
    for index in range(len(segments)):
        segments[index].nodes = id
        segments[index].u = Float32(index % 2)
        segments[index].view_depth = 1.5 + Float32(index) * 0.2
        segments[index].custom = SIMD[DType.float32, 8](
            0.1 * Float32(index), 0.4, 0.9 - 0.1 * Float32(index), 0, 0, 0, 0, 0
        )
    var view = FogView(
        linear_fog(Color(20, 30, 60), Length(1.0, METER), Length(3.0, METER))
    )
    var draws: List[Draw] = [Draw(DRAW_SEGMENTS, 0, len(segments) // 2)]
    for mode in [SHADE_TEXTURE, SHADE_LIT, SHADE_UV]:
        var target = RenderTarget(48, 36, BACKGROUND)
        rasterize_frame(
            List[RasterVertex](),
            segments,
            draws,
            target,
            mode,
            textures,
            Lighting.uniform(),
            1,
            view,
            line_width=2,
            programs=store,
        )
        var cpu = target.resolve(1, NO_TONE_MAPPING, 1.0)
        var device = GpuRenderer(48, 36)
        device.set_textures(textures)
        device.draw(
            List[RasterVertex](),
            BACKGROUND,
            mode,
            Lighting.uniform(),
            view,
            lines=segments,
            draws=draws,
            line_width=2,
            programs=store,
        )
        var drawn = 48 * 36 - count_background(cpu, BACKGROUND)
        assert_true(drawn > 60, "the lines barely drew anything")
        assert_equal(count_mismatches(cpu, device.read_back(), tolerance=1), 0)


def test_both_backends_shade_a_gouraud_surface_alike() raises:
    # Each corner carries its own light, which the kernel packs in its
    # lanes and interpolates as the host does; the shadows darken the
    # direct part of it and an ao map the indirect part.
    if skipped_for_lack_of_a_gpu("both backends shade Gouraud alike"):
        return
    var textures = TextureStore()
    var corners = phong_pair(FloatColor(0.3, 0.3, 0.3), 30.0)
    for index in range(len(corners)):
        var k = Float32(index)
        corners[index].kind = GOURAUD_KIND
        corners[index].gouraud_direct = Vector3(
            0.2 + 0.1 * k, 0.5, 0.9 - 0.1 * k
        )
        corners[index].gouraud_indirect = Vector3(0.05, 0.02 * k, 0.1)
    var lighting = phong_lighting()
    for mode in [SHADE_TEXTURE, SHADE_LIT]:
        var target = RenderTarget(36, 30, BACKGROUND)
        rasterize_all(corners, target, mode, textures, lighting, 1)
        var cpu = target.resolve()
        var gpu = render_triangles(
            corners, 36, 30, BACKGROUND, mode, textures, lighting
        )
        assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)


def test_both_backends_let_light_through_a_phong_surface_alike() raises:
    # The thickness map's red, read at the raw coordinates, scales the
    # light through, which each light adds by `scattering_through`.
    if skipped_for_lack_of_a_gpu("both backends scatter alike"):
        return
    var textures = TextureStore()
    var thick = textures.add(
        checkerboard(
            8,
            2,
            Color(255, 255, 255),
            Color(90, 90, 90),
            REPEAT,
            BILINEAR,
            color_space=LINEAR,
            alpha=IGNORED,
        )
    )
    var corners = phong_pair(FloatColor(0.3, 0.3, 0.3), 30.0)
    for index in range(len(corners)):
        corners[index].scatter_map = thick
        corners[index].scatter_color = FloatColor(0.8, 0.4, 0.2, 1.0)
        corners[index].scatter_ambient = 0.2
    var lighting = phong_lighting()
    var target = RenderTarget(36, 30, BACKGROUND)
    rasterize_all(corners, target, SHADE_TEXTURE, textures, lighting, 1)
    var cpu = target.resolve()
    var gpu = render_triangles(
        corners, 36, 30, BACKGROUND, SHADE_TEXTURE, textures, lighting
    )
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)
    var plain = render_triangles(
        phong_pair(FloatColor(0.3, 0.3, 0.3), 30.0),
        36,
        30,
        BACKGROUND,
        SHADE_TEXTURE,
        textures,
        lighting,
    )
    assert_true(count_mismatches(gpu, plain) > 50)


def test_both_backends_draw_a_glsl_shader_material_alike() raises:
    # GLSL compiled to the node program: a vertex shader that lifts the
    # sphere and hands its coordinates and world position on, and a
    # fragment shader with a loop, a branch, a discard, a texture and a
    # derivative.
    if skipped_for_lack_of_a_gpu("both backends draw a glsl material alike"):
        return
    var renderer = Renderer(48, 36)
    renderer.set_background(BACKGROUND)
    var assets = Assets()
    var map = assets.textures.add(a_gpu_data_map())
    var program = compile_shader_material(
        """
        uniform float lift;
        varying vec2 vUv;
        varying vec3 vWorld;
        void main() {
            vUv = uv;
            vec3 moved = position + normal * lift * sin(position.x * 6.0);
            vec4 world = modelMatrix * vec4(moved, 1.0);
            vWorld = world.xyz;
            gl_Position = projectionMatrix * viewMatrix * world;
        }
        """,
        """
        uniform sampler2D map;
        uniform vec3 tint;
        varying vec2 vUv;
        varying vec3 vWorld;
        float bands(float x) {
            float sum = 0.0;
            for (int i = 1; i <= 3; i++) {
                sum += abs(sin(x * float(i) * 4.0)) / float(i);
            }
            return sum;
        }
        void main() {
            if (fract(vUv.x * 12.0) < 0.15) discard;
            vec4 texel = texture2D(map, vUv * 2.0);
            float edge = fwidth(vUv.y) * 30.0;
            vec3 base = mix(tint, texel.rgb, 0.5) * (0.5 + 0.25 * bands(vWorld.y));
            gl_FragColor = vec4(base + vec3(edge), 1.0);
        }
        """,
    )
    program.set_uniform("lift", Float32(0.05))
    program.set_uniform("tint", Vector3(0.9, 0.4, 0.2))
    program.set_texture("map", map)
    var id = assets.programs.add(program^)
    var ball = assets.geometries.add(sphere(Length(0.8, METER), 18, 12))
    var scene = Scene()
    var node = scene.add(Object3D())
    scene.update()
    scene.add_mesh(Mesh(ball, assets.materials.add(shader_material(id)), node))
    var camera = PerspectiveCamera(
        Angle(50.0, DEGREE),
        Float32(48) / Float32(36),
        Length(0.1, METER),
        Length(100.0, METER),
    )
    camera.place(Vector3(0.2, 0.4, 3.0), Vector3(0, 0, 0))
    var cpu = renderer.render(scene, assets, camera)
    var frame = renderer.prepare_frame(scene, assets, camera)
    var device = GpuRenderer(48, 36)
    device.set_textures(assets.textures)
    device.draw(
        frame.whole_corners(),
        BACKGROUND,
        SHADE_TEXTURE,
        Lighting(scene, eye=camera_position(scene, camera)),
        lines=frame.segments,
        draws=frame.draws,
        points=frame.points,
        programs=frame.programs,
    )
    assert_equal(count_mismatches(cpu, device.read_back(), tolerance=1), 0)


def test_both_backends_draw_a_glsl_shader_material_on_points_alike() raises:
    # three.js's usual points shader: each point sized by an attribute and
    # its distance, round, and shaded across by gl_PointCoord.
    if skipped_for_lack_of_a_gpu("both backends draw glsl points alike"):
        return
    var renderer = Renderer(48, 36)
    renderer.set_background(BACKGROUND)
    var assets = Assets()
    var program = compile_shader_material(
        """
        attribute float scale;
        varying vec3 vColor;
        void main() {
            vColor = vec3(scale * 0.1, 0.5, 1.0 - scale * 0.1);
            vec4 mv = modelViewMatrix * vec4(position, 1.0);
            gl_PointSize = scale * 12.0 / -mv.z;
            gl_Position = projectionMatrix * mv;
        }
        """,
        """
        varying vec3 vColor;
        void main() {
            vec2 d = gl_PointCoord - vec2(0.5);
            if (dot(d, d) > 0.25) discard;
            gl_FragColor = vec4(vColor * (0.5 + gl_PointCoord.y), 1.0);
        }
        """,
    )
    var id = assets.programs.add(program^)
    var cloud = BufferGeometry()
    var places = List[Float32]()
    var scales = List[Float32]()
    for index in range(6):
        places.append(Float32(index) * 0.4 - 1.0)
        places.append(Float32(index % 3) * 0.3 - 0.3)
        places.append(Float32(index % 2) * -0.5)
        scales.append(Float32(3 + index))
    cloud.set_attribute(String(POSITION), BufferAttribute(places^, 3))
    cloud.set_attribute("scale", BufferAttribute(scales^, 1))
    var shape = assets.geometries.add(cloud^)
    var scene = Scene()
    var node = scene.add(Object3D())
    scene.update()
    scene.add_points(
        Points(shape, assets.materials.add(shader_material(id)), node)
    )
    var camera = PerspectiveCamera(
        Angle(50.0, DEGREE),
        Float32(48) / Float32(36),
        Length(0.1, METER),
        Length(100.0, METER),
    )
    camera.place(Vector3(0.0, 0.0, 3.0), Vector3(0, 0, 0))
    var cpu = renderer.render(scene, assets, camera)
    var drawn = 48 * 36 - count_background(cpu, BACKGROUND)
    assert_true(drawn > 60, "the points barely drew anything")
    var frame = renderer.prepare_frame(scene, assets, camera)
    var device = GpuRenderer(48, 36)
    device.set_textures(assets.textures)
    device.draw(
        frame.whole_corners(),
        BACKGROUND,
        SHADE_TEXTURE,
        Lighting(scene, eye=camera_position(scene, camera)),
        lines=frame.segments,
        draws=frame.draws,
        points=frame.points,
        programs=frame.programs,
    )
    assert_equal(count_mismatches(cpu, device.read_back(), tolerance=1), 0)


def test_both_backends_draw_a_glsl_shader_material_on_a_line_alike() raises:
    # A line strip colored by a varying from an attribute, dashed by the
    # fragment shader with its distance along, and tinted by its place.
    if skipped_for_lack_of_a_gpu("both backends draw a glsl line alike"):
        return
    var renderer = Renderer(48, 36)
    renderer.set_background(BACKGROUND)
    var assets = Assets()
    var program = compile_shader_material(
        """
        attribute float heat;
        varying float vHeat;
        varying vec3 vWorld;
        void main() {
            vHeat = heat;
            vWorld = (modelMatrix * vec4(position, 1.0)).xyz;
            gl_Position = projectionMatrix * modelViewMatrix * vec4(position, 1.0);
        }
        """,
        """
        varying float vHeat;
        varying vec3 vWorld;
        void main() {
            if (fract(vWorld.x * 3.0) > 0.8) discard;
            gl_FragColor = vec4(vHeat, 0.4 + 0.2 * vWorld.y, 1.0 - vHeat, 1.0)
                + vec4(gl_FragCoord.xy * 0.002, 0.0, 0.0);
        }
        """,
    )
    var id = assets.programs.add(program^)
    var strip = BufferGeometry()
    var places = List[Float32]()
    var heats = List[Float32]()
    for index in range(7):
        places.append(Float32(index) * 0.35 - 1.05)
        places.append(Float32(index % 2) * 0.6 - 0.3)
        places.append(Float32(index % 3) * -0.3)
        heats.append(Float32(index) / 6)
    strip.set_attribute(String(POSITION), BufferAttribute(places^, 3))
    strip.set_attribute("heat", BufferAttribute(heats^, 1))
    var shape = assets.geometries.add(strip^)
    var scene = Scene()
    var node = scene.add(Object3D())
    scene.update()
    scene.add_line(Line(shape, assets.materials.add(shader_material(id)), node))
    var camera = PerspectiveCamera(
        Angle(50.0, DEGREE),
        Float32(48) / Float32(36),
        Length(0.1, METER),
        Length(100.0, METER),
    )
    camera.place(Vector3(0.0, 0.0, 3.0), Vector3(0, 0, 0))
    var cpu = renderer.render(scene, assets, camera)
    var drawn = 48 * 36 - count_background(cpu, BACKGROUND)
    assert_true(drawn > 30, "the line barely drew anything")
    var frame = renderer.prepare_frame(scene, assets, camera)
    var device = GpuRenderer(48, 36)
    device.set_textures(assets.textures)
    device.draw(
        frame.whole_corners(),
        BACKGROUND,
        SHADE_TEXTURE,
        Lighting(scene, eye=camera_position(scene, camera)),
        lines=frame.segments,
        draws=frame.draws,
        points=frame.points,
        programs=frame.programs,
    )
    assert_equal(count_mismatches(cpu, device.read_back(), tolerance=1), 0)


def test_both_backends_draw_the_toon_shaders_alike() raises:
    # three.js's four toon shaders on a sphere under one light: the rim,
    # the bands, the hatching and the dots, from the same GLSL.
    if skipped_for_lack_of_a_gpu("both backends draw the toon shaders"):
        return
    from materials.toon_shaders import (
        toon_shader_1,
        toon_shader_2,
        toon_shader_dotted,
        toon_shader_hatching,
    )

    var programs = List[NodeProgram]()
    programs.append(toon_shader_1())
    programs.append(toon_shader_2())
    programs.append(toon_shader_hatching())
    programs.append(toon_shader_dotted())
    for index in range(len(programs)):
        var assets = Assets()
        var program = programs[index].copy()
        program.set_uniform("uDirLightPos", Vector3(0.6, 0.48, 0.64))
        var id = assets.programs.add(program^)
        var scene = Scene()
        var node = scene.add(Object3D())
        scene.add_mesh(
            Mesh(
                assets.geometries.add(sphere(Length(0.9, METER), 16, 12)),
                assets.materials.add(shader_material(id)),
                node,
            )
        )
        scene.update()
        var camera = PerspectiveCamera(
            Angle(45.0, DEGREE), 1, Length(0.1, METER), Length(100.0, METER)
        )
        camera.place(Vector3(0, 0.5, 3), Vector3(0, 0, 0))
        var renderer = Renderer(32, 32)
        renderer.set_background(BACKGROUND)
        var cpu = renderer.render(scene, assets, camera)
        var frame = renderer.prepare_frame(scene, assets, camera)
        var device = GpuRenderer(32, 32)
        device.set_textures(assets.textures)
        device.draw(
            frame.whole_corners(),
            BACKGROUND,
            SHADE_TEXTURE,
            Lighting(scene, eye=camera_position(scene, camera)),
            lines=frame.segments,
            draws=frame.draws,
            points=frame.points,
            programs=frame.programs,
        )
        assert_true(32 * 32 - count_background(cpu, BACKGROUND) > 200)
        assert_equal(count_mismatches(cpu, device.read_back(), tolerance=1), 0)


def test_both_backends_march_a_volume_alike() raises:
    # three.js's volume shader through a ball of intensity, both styles:
    # the kernel reads the 3D texture from the fog buffer and runs the
    # unrolled march the host runs.
    if skipped_for_lack_of_a_gpu("both backends march a volume alike"):
        return
    from test_volume_shader import a_camera as volume_camera
    from test_volume_shader import a_volume_scene
    from materials.volume_shader import VOLUME_ISO, VOLUME_MIP

    for style in [VOLUME_MIP, VOLUME_ISO]:
        var made = a_volume_scene(style)
        ref assets = made[0]
        ref scene = made[1]
        var camera = volume_camera()
        var renderer = Renderer(16, 16)
        renderer.set_background(BACKGROUND)
        var cpu = renderer.render(scene, assets, camera)
        var frame = renderer.prepare_frame(scene, assets, camera)
        var device = GpuRenderer(16, 16)
        device.set_textures(
            assets.textures,
            assets.cube_textures,
            assets.data_3d_textures,
            assets.data_array_textures,
        )
        device.draw(
            frame.whole_corners(),
            BACKGROUND,
            SHADE_TEXTURE,
            Lighting(scene, eye=camera_position(scene, camera)),
            lines=frame.segments,
            draws=frame.draws,
            points=frame.points,
            programs=frame.programs,
        )
        assert_true(16 * 16 - count_background(cpu, BACKGROUND) > 4)
        assert_equal(count_mismatches(cpu, device.read_back(), tolerance=1), 0)


def test_the_gpu_refuses_a_texture_uniform_that_names_none() raises:
    # A texture uniform never set reads nothing the kernel can index.
    if skipped_for_lack_of_a_gpu("the gpu refuses an unset texture uniform"):
        return
    var graph = NodeGraph()
    var map = graph.texture_uniform("map")
    graph.set_output(
        NODES_COLOR, graph.swizzle(graph.texture(map, graph.uv()), "rgb")
    )
    var store = NodeProgramStore()
    _ = store.add(graph.compile())
    var renderer = GpuRenderer(36, 30)
    renderer.set_textures(TextureStore())
    with assert_raises(contains="names no texture; call set_texture() first"):
        renderer.draw(
            with_nodes(overlapping_pair(), 0),
            BACKGROUND,
            SHADE_TEXTURE,
            programs=store,
        )
    renderer.draw(
        with_nodes(overlapping_pair(), 0), BACKGROUND, SHADE_LIT, programs=store
    )


# --- specular and clearcoat maps --------------------------------------------


def a_gpu_tint_map() raises -> Texture:
    """Return a 2x2 sRGB map of four colors whose alpha is ignored, as a
    specular color map is stored."""
    var pixels = List[UInt8]()
    for texel in [
        Color(255, 200, 100),
        Color(40, 255, 180),
        Color(128, 64, 255),
        Color(255, 255, 255),
    ]:
        pixels.append(texel.r)
        pixels.append(texel.g)
        pixels.append(texel.b)
        pixels.append(90)
    return Texture(2, 2, pixels^, REPEAT, BILINEAR, SRGB, True, IGNORED)


def gpu_coat_cases(
    data: TextureId, tint: TextureId, alpha: TextureId, env: CubeTextureId
) -> List[List[RasterVertex]]:
    """Return specular maps and clearcoat maps, each alone and together,
    over a coated rough dielectric and a coated smooth metal, and one
    uncoated surface that names a coat normal map."""
    var cases = List[List[RasterVertex]]()
    var specular = LayerFactors()
    specular.specular_color = Vector3(0.9, 0.5, 0.2)
    specular.specular_color_map = tint
    specular.specular_intensity_map = alpha
    var intensity = LayerFactors()
    intensity.specular_intensity_map = alpha
    var coat = LayerFactors()
    coat.clearcoat_map = data
    coat.clearcoat_roughness_map = data
    var normals = LayerFactors()
    normals.clearcoat_normal_map = data
    normals.clearcoat_normal_scale = Vector2(1.5, -0.7)
    var every = specular
    every.clearcoat_map = data
    every.clearcoat_roughness_map = data
    every.clearcoat_normal_map = data
    every.clearcoat_normal_scale = Vector2(-1, -1)
    for layers in [specular, intensity, coat, normals, every]:
        cases.append(
            with_gpu_layers(
                physical_pair(PHYSICAL, 0.6, 0.0, 0.9, 0.2, env=env), layers
            )
        )
        cases.append(
            with_gpu_layers(
                physical_pair(PHYSICAL, 0.2, 1.0, 0.7, 0.6, env=env), layers
            )
        )
    cases.append(
        with_gpu_layers(physical_pair(PHYSICAL, 0.4, 0.3, env=env), normals)
    )
    return cases^


def test_both_backends_agree_on_specular_and_clearcoat_maps() raises:
    # The specular color map's color and the specular intensity map's
    # alpha, the clearcoat map's red and the clearcoat roughness map's
    # green, and the coat's own normal map, from the host's own functions,
    # lit by every light and reflecting an environment on the coat.
    if skipped_for_lack_of_a_gpu("both backends agree on the coat maps"):
        return
    var lighting = phong_lighting()
    var textures = TextureStore()
    var data = textures.add(a_gpu_data_map())
    var tint = textures.add(a_gpu_tint_map())
    var alpha = textures.add(a_gpu_alpha_map())
    var cubes = a_cube_store()
    for env in [NO_CUBE_TEXTURE, CubeTextureId(1)]:
        var cases = gpu_coat_cases(data, tint, alpha, env)
        for index in range(len(cases)):
            ref corners = cases[index]
            for mode in [SHADE_LIT, SHADE_TEXTURE]:
                var target = RenderTarget(36, 30, BACKGROUND)
                rasterize_all(
                    corners,
                    target,
                    mode,
                    textures,
                    lighting,
                    cubes=cubes,
                )
                var cpu = target.resolve()
                var gpu = render_triangles(
                    corners,
                    36,
                    30,
                    BACKGROUND,
                    mode,
                    textures,
                    lighting,
                    cubes=cubes,
                )
                assert_true(
                    count_background(cpu, BACKGROUND) < 36 * 30,
                    "the triangles drew nothing",
                )
                assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)
    # And the maps change the picture.
    var plain = render_triangles(
        physical_pair(PHYSICAL, 0.6, 0.0, 0.9, 0.2),
        36,
        30,
        BACKGROUND,
        SHADE_TEXTURE,
        textures,
        lighting,
    )
    var mapped = render_triangles(
        gpu_coat_cases(data, tint, alpha, NO_CUBE_TEXTURE)[6],
        36,
        30,
        BACKGROUND,
        SHADE_TEXTURE,
        textures,
        lighting,
    )
    assert_true(
        count_mismatches(plain, mapped) > 50, "the coat's normals did nothing"
    )


def test_the_gpu_refuses_a_coat_map_it_cannot_sample() raises:
    # Each map stored the wrong way, or never uploaded: refused before the
    # launch, as the host refuses it before the first fragment.
    if skipped_for_lack_of_a_gpu("the gpu refuses a bad coat map"):
        return
    var textures = TextureStore()
    var covered_color = textures.add(
        Texture(1, 1, [UInt8(255), 255, 255, 255], REPEAT, NEAREST, SRGB, False)
    )
    var data = textures.add(a_gpu_data_map())
    var covered_srgb = textures.add(
        Texture(
            1,
            1,
            [UInt8(255), 255, 255, 255],
            REPEAT,
            NEAREST,
            SRGB,
            False,
            COVERAGE,
        )
    )
    var renderer = GpuRenderer(36, 30)
    renderer.set_textures(textures)
    var wrongs = List[LayerFactors]()
    var tint = LayerFactors()
    tint.specular_color_map = covered_color
    wrongs.append(tint)
    for map in [covered_srgb, data, TextureId(9)]:
        var intensity = LayerFactors()
        intensity.specular_intensity_map = map
        wrongs.append(intensity)
    for map in [covered_srgb, TextureId(9)]:
        var coat = LayerFactors()
        coat.clearcoat_map = map
        wrongs.append(coat)
        var rough = LayerFactors()
        rough.clearcoat_roughness_map = map
        wrongs.append(rough)
        var normals = LayerFactors()
        normals.clearcoat_normal_map = map
        wrongs.append(normals)
    for index in range(len(wrongs)):
        with assert_raises():
            renderer.draw(
                with_gpu_layers(
                    physical_pair(PHYSICAL, 0.5, 0.5, 0.8), wrongs[index]
                ),
                BACKGROUND,
                SHADE_TEXTURE,
            )


# --- per-map placement and geometric roughness -------------------------------


def a_two_set_sheet() raises -> BufferGeometry:
    """Return a two-meter sheet whose `uv1` is its `uv` turned a quarter
    and scaled, so a map on the second set lands elsewhere."""
    var sheet = plane(Length(2.0, METER), Length(2.0, METER))
    ref first = sheet.attribute_view(String(UV))
    var second = List[Float32]()
    for vertex in range(first.count()):
        second.append(1.5 * first.component(vertex, 1))
        second.append(0.5 * first.component(vertex, 0))
    sheet.set_attribute(String(UV1), BufferAttribute(second^, 2))
    return sheet^


def test_both_backends_agree_on_maps_placed_apart() raises:
    # A map, an emissive map on the second set and an alpha map, each
    # moved, tiled or turned its own way: both backends place each at its
    # own coordinate from one texture table.
    if skipped_for_lack_of_a_gpu("both backends agree on maps placed apart"):
        return
    var renderer = Renderer(32, 32)
    renderer.set_background(BACKGROUND)
    var assets = Assets()
    var sheet = assets.geometries.add(a_two_set_sheet())
    var board = checkerboard(
        8, 4, Color(240, 60, 20), Color(20, 40, 200), REPEAT, NEAREST
    )
    board.repeat = Vector2(2, 1.5)
    board.rotation = Angle(30.0, DEGREE)
    board.center = Vector2(0.5, 0.5)
    var glow = checkerboard(
        4,
        2,
        Color(255, 255, 255),
        Color(0, 0, 0),
        REPEAT,
        NEAREST,
        alpha=IGNORED,
    )
    glow.offset = Vector2(0.25, 0)
    glow.channel = UV_CHANNEL_1
    var cut = a_gpu_data_map(False)
    cut.repeat = Vector2(3, 3)
    var skin = assets.materials.add(
        Material(
            Color(255, 255, 255),
            assets.textures.add(board^),
            kind=BASIC,
            alpha_map=assets.textures.add(cut^),
            alpha_test=0.6,
        )
    )
    var lit = assets.materials.add(
        Material(
            Color(40, 40, 40),
            emissive=Color(255, 255, 255),
            emissive_map=assets.textures.add(glow^),
        )
    )
    var scene = Scene()
    var left = Object3D()
    left.set_position(-0.6, 0, 0)
    var left_node = scene.add(left^)
    var right = Object3D()
    right.set_position(0.6, 0, -0.1)
    var right_node = scene.add(right^)
    scene.update()
    var camera = centered(
        Length(2.0, METER), 1.0, Length(0.1, METER), Length(10.0, METER)
    )
    camera.place(Vector3(0, 0, 3), Vector3(0, 0, 0))
    var meshes = List[Mesh]()
    meshes.append(Mesh(sheet, skin, left_node))
    meshes.append(Mesh(sheet, lit, right_node))
    var corners = prepared(renderer, scene, assets, meshes, camera)
    var cpu = cpu_textured(corners, 32, assets.textures)
    var gpu = render_triangles(
        corners, 32, 32, BACKGROUND, SHADE_TEXTURE, assets.textures
    )
    assert_true(
        count_background(cpu, BACKGROUND) < 32 * 32, "the scene drew nothing"
    )
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)


def test_both_backends_agree_on_geometric_roughness() raises:
    # A coarse, coated, anisotropic ball with a turned coat normal map,
    # nearly mirror smooth: its roughness is mostly the curve's, worked
    # out from the normal one pixel over on both backends.
    if skipped_for_lack_of_a_gpu("both backends agree on geometric roughness"):
        return
    var renderer = Renderer(40, 40)
    renderer.set_background(BACKGROUND)
    var assets = Assets()
    var ball = assets.geometries.add(sphere(Length(0.9, METER), 10, 8))
    var bumps = a_gpu_data_map()
    bumps.repeat = Vector2(3, 2)
    bumps.rotation = Angle(40.0, DEGREE)
    var map = assets.textures.add(bumps^)
    var scene = Scene()
    _ = scene.add(Object3D())
    light_the(scene)
    scene.update()
    var meshes = List[Mesh]()
    meshes.append(
        Mesh(
            ball,
            assets.materials.add(
                physical_material(
                    Color(200, 160, 90),
                    roughness=0.0,
                    metalness=0.5,
                    clearcoat=1.0,
                    clearcoat_roughness=0.0,
                    clearcoat_normal_map=map,
                    anisotropy=0.6,
                )
            ),
            NodeId(0),
        )
    )
    var camera = PerspectiveCamera(
        Angle(50.0, DEGREE), 1.0, Length(0.5, METER), Length(12.0, METER)
    )
    camera.place(Vector3(0.3, 0.4, 3.0), Vector3(0, 0, 0))
    var corners = prepared(renderer, scene, assets, meshes, camera)
    var lighting = Lighting(
        scene,
        camera.visible_layers(),
        camera_position(scene, camera),
        toward_camera(scene, camera),
        camera_up(scene, camera),
        back=camera_back(scene, camera),
    )
    var cpu = renderer.render(scene, assets, camera)
    var gpu = render_triangles(
        corners,
        40,
        40,
        BACKGROUND,
        SHADE_TEXTURE,
        assets.textures,
        lighting,
    )
    assert_true(
        count_background(cpu, BACKGROUND) < 40 * 40, "the ball drew nothing"
    )
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)


# --- samplers, panoramas, refraction and the environment's turn ---------------

from math.euler import XYZ, Euler


def a_gpu_panorama(mapping: Mapping) raises -> Texture:
    """Return a 6x3 panorama whose every texel differs, with a chain."""
    var pixels = List[UInt8]()
    for texel in range(18):
        pixels.append(UInt8((texel * 41) % 256))
        pixels.append(UInt8((texel * 97 + 30) % 256))
        pixels.append(UInt8((texel * 13 + 90) % 256))
        pixels.append(255)
    var image = Texture(6, 3, pixels^, CLAMP, BILINEAR, SRGB, True)
    image.mapping = mapping
    return image^


def test_both_backends_sample_each_axis_and_each_filter_alike() raises:
    # A board tiled past the unit square both ways, far enough to be
    # minified: each pair of wraps, each way `v` runs, and each filter.
    if skipped_for_lack_of_a_gpu("both backends sample each axis alike"):
        return
    var minifiers: List[Filter] = [
        NEAREST,
        BILINEAR,
        NEAREST_MIPMAP_NEAREST,
        LINEAR_MIPMAP_NEAREST,
        NEAREST_MIPMAP_LINEAR,
        LINEAR_MIPMAP_LINEAR,
    ]
    for index in range(len(minifiers)):
        for flipped in [True, False]:
            var textures = TextureStore()
            var board = checkerboard(
                64,
                8,
                Color(240, 60, 20),
                Color(20, 40, 200),
                REPEAT,
                BILINEAR,
                mipmapped=True,
            )
            board.wrap_t = MIRROR
            board.mag_filter = NEAREST if index % 2 == 0 else BILINEAR
            board.min_filter = minifiers[index]
            board.flip_y = flipped
            var id = textures.add(board^)
            var corners = List[RasterVertex]()
            corners.append(lit_corner(0, 0, 1, -1.5, 3.5, id))
            corners.append(lit_corner(24, 0, 1, 3.5, 3.5, id))
            corners.append(lit_corner(24, 24, 1, 3.5, -1.5, id))
            corners.append(lit_corner(0, 0, 1, -1.5, 3.5, id))
            corners.append(lit_corner(24, 24, 1, 3.5, -1.5, id))
            corners.append(lit_corner(0, 24, 1, -1.5, -1.5, id))
            var cpu = cpu_textured(corners, 24, textures)
            var gpu = render_triangles(
                corners, 24, 24, BACKGROUND, SHADE_TEXTURE, textures
            )
            assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)


def turned_frames(
    corners: List[RasterVertex], ratio: Float32
) raises -> List[RasterVertex]:
    """Return corners with their environment turned and a refraction
    ratio, the same on every corner."""
    var frames = TextureFrames()
    frames.env_rotation = env_rotation(
        Euler(Angle(0.3, RADIAN), Angle(1.1, RADIAN), Angle(-0.4, RADIAN), XYZ)
    )
    frames.refraction_ratio = ratio
    var out = List[RasterVertex]()
    for index in range(len(corners)):
        var corner = corners[index]
        corner.frames = frames
        out.append(corner)
    return out^


def test_both_backends_refract_and_turn_an_environment_alike() raises:
    # A cube read by reflection and by refraction, and a panorama read
    # both ways, each turned, on basic surfaces facing every way.
    if skipped_for_lack_of_a_gpu("both backends refract alike"):
        return
    var cubes = CubeTextureStore()
    _ = cubes.add(a_gpu_cube())
    var refracting = a_gpu_cube()
    refracting.mapping = CUBE_REFRACTION_MAPPING
    _ = cubes.add(refracting^)
    _ = cubes.add(
        cube_of_panorama(a_gpu_panorama(EQUIRECTANGULAR_REFLECTION_MAPPING))
    )
    _ = cubes.add(
        cube_of_panorama(a_gpu_panorama(EQUIRECTANGULAR_REFRACTION_MAPPING))
    )
    for cube in range(4):
        for ratio in [Float32(0.66), Float32(1.5)]:
            var corners = turned_frames(
                mirror_pair(CubeTextureId(cube), 0.8, MIX_OPERATION), ratio
            )
            var target = RenderTarget(36, 30, BACKGROUND)
            rasterize_all(
                corners,
                target,
                SHADE_TEXTURE,
                TextureStore(),
                watching(),
                1,
                cubes=cubes,
            )
            var cpu = target.resolve()
            var gpu = render_triangles(
                corners,
                36,
                30,
                BACKGROUND,
                SHADE_TEXTURE,
                TextureStore(),
                watching(),
                cubes=cubes,
            )
            assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)


def test_both_backends_turn_a_physical_environment_alike() raises:
    # The rough reflection, the irradiance and the coat, each turned: from
    # a PMREM, down a cube's chain, and down a panorama's.
    if skipped_for_lack_of_a_gpu("both backends turn a physical env alike"):
        return
    var lighting = phong_lighting()
    var cubes = a_pmrem_store()
    _ = cubes.add(
        cube_of_panorama(a_gpu_panorama(EQUIRECTANGULAR_REFLECTION_MAPPING))
    )
    for cube in range(3):
        var pairs = List[List[RasterVertex]]()
        pairs.append(
            turned_frames(
                physical_pair(STANDARD, 0.2, 1.0, env=CubeTextureId(cube)),
                DEFAULT_REFRACTION_RATIO,
            )
        )
        pairs.append(
            turned_frames(
                physical_pair(
                    PHYSICAL, 0.6, 0.3, 1.0, 0.2, env=CubeTextureId(cube)
                ),
                DEFAULT_REFRACTION_RATIO,
            )
        )
        for index in range(len(pairs)):
            ref corners = pairs[index]
            var target = RenderTarget(36, 30, BACKGROUND)
            rasterize_all(
                corners,
                target,
                SHADE_TEXTURE,
                TextureStore(),
                lighting,
                cubes=cubes,
            )
            var cpu = target.resolve()
            var gpu = render_triangles(
                corners,
                36,
                30,
                BACKGROUND,
                SHADE_TEXTURE,
                TextureStore(),
                lighting,
                cubes=cubes,
            )
            assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)


def test_both_backends_read_an_object_space_normal_map_alike() raises:
    # The texel turned by the mesh's normal matrix, and by its negation
    # for a face turned round, on a lit and a physical surface.
    if skipped_for_lack_of_a_gpu("both backends read object normals alike"):
        return
    var lighting = phong_lighting()
    var textures = TextureStore()
    var map = textures.add(a_gpu_data_map())
    var frames = TextureFrames()
    frames.normal_map_type = OBJECT_SPACE_NORMAL_MAP
    frames.object_normal = Basis3(0.8, 0, -0.6, 0, 1, 0, 0.6, 0, 0.8)
    var turned = frames
    turned.object_normal = Basis3(-0.8, 0, 0.6, 0, -1, 0, -0.6, 0, -0.8)
    var choices = [frames, turned]
    for kind in [LAMBERT, STANDARD]:
        for choice in range(2):
            var corners = physical_pair(kind, 0.5, 0.5, normal_map=map)
            for index in range(len(corners)):
                if kind != STANDARD:
                    corners[index].roughness = 1
                    corners[index].metalness = 0
                corners[index].frames = choices[choice]
            var target = RenderTarget(36, 30, BACKGROUND)
            rasterize_all(corners, target, SHADE_TEXTURE, textures, lighting)
            var cpu = target.resolve()
            var gpu = render_triangles(
                corners,
                36,
                30,
                BACKGROUND,
                SHADE_TEXTURE,
                textures,
                lighting,
            )
            assert_true(
                count_background(cpu, BACKGROUND) < 36 * 30,
                "the triangles drew nothing",
            )
            assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)


# --- helpers drawn as meshes --------------------------------------------------

from animation.keyframe_track import LightIndex
from helpers.light_probe import LightProbeHelper
from helpers.shadow_map_viewer import ShadowMapViewer
from helpers.texture import texture_helper


def test_both_backends_draw_the_texture_and_probe_helpers_alike() raises:
    # A stack of a volume's slices, translucent and baked to float maps,
    # beside a light probe's sphere, which runs three.js's shader.
    if skipped_for_lack_of_a_gpu("both backends draw the texture helpers"):
        return
    var renderer = Renderer(48, 36)
    renderer.set_background(BACKGROUND)
    var assets = Assets()
    var texels = List[UInt8]()
    for z in range(3):
        for y in range(4):
            for x in range(4):
                texels.append(UInt8(40 + 60 * x))
                texels.append(UInt8(30 + 50 * y))
                texels.append(UInt8(60 + 80 * z))
                texels.append(255)
    var volume = assets.data_3d_textures.add(
        Data3DTexture(VolumeImage.of_bytes(4, 4, 3, texels), filter=BILINEAR)
    )
    var stack = texture_helper(volume, assets)
    var sh = SphericalHarmonics3()
    sh.set_coefficient(0, Vector3(0.6, 0.5, 0.4))
    sh.set_coefficient(1, Vector3(0.2, 0.1, 0.0))
    sh.set_coefficient(5, Vector3(0.0, 0.1, 0.2))
    var probe = LightProbeHelper(
        light_probe(sh, 1.5), assets, Length(0.5, METER)
    )
    var scene = Scene()
    var left = Object3D()
    left.set_position(-0.6, 0, 0)
    left.set_euler(Angle(20.0, DEGREE), Angle(30.0, DEGREE), Angle(0.0, DEGREE))
    var left_node = scene.add(left^)
    var right = Object3D()
    right.set_position(0.8, 0, 0)
    var right_node = scene.add(right^)
    scene.update()
    stack.add_to(scene, left_node)
    scene.add_mesh(probe.mesh(right_node))
    var camera = PerspectiveCamera(
        Angle(50.0, DEGREE),
        Float32(48) / Float32(36),
        Length(0.1, METER),
        Length(100.0, METER),
    )
    camera.place(Vector3(0, 0.3, 3.0), Vector3(0, 0, 0))
    var cpu = renderer.render(scene, assets, camera)
    assert_true(count_background(cpu, BACKGROUND) < 48 * 36, "nothing drawn")
    var frame = renderer.prepare_frame(scene, assets, camera)
    var device = GpuRenderer(48, 36)
    device.set_textures(assets.textures)
    device.draw(
        frame.whole_corners(),
        BACKGROUND,
        SHADE_TEXTURE,
        Lighting(scene, eye=camera_position(scene, camera)),
        lines=frame.segments,
        draws=frame.draws,
        points=frame.points,
        programs=frame.programs,
    )
    assert_equal(count_mismatches(cpu, device.read_back(), tolerance=1), 0)


def test_both_backends_draw_the_shadow_map_viewer_alike() raises:
    # The viewer's plane, drawn inside its rectangle by the scissor.
    if skipped_for_lack_of_a_gpu("both backends draw the shadow map viewer"):
        return
    var renderer = Renderer(48, 36)
    renderer.set_background(BACKGROUND)
    var assets = Assets()
    var scene = Scene()
    var lamp = Object3D()
    lamp.set_position(0.5, 4, 0.2)
    var lamp_node = scene.add(lamp^)
    var block = scene.add(Object3D())
    scene.update()
    scene.add_mesh(
        Mesh(
            assets.geometries.add(
                box(Length(1.0, METER), Length(1.0, METER), Length(1.0, METER))
            ),
            assets.materials.add(Material(Color(200, 200, 200))),
            block,
            cast_shadow=True,
        )
    )
    var sun = directional_light(Color(255, 255, 255), lamp_node)
    sun.cast_shadow = True
    sun.shadow.map_size = 32
    scene.add_light(sun)
    var viewer = ShadowMapViewer(LightIndex(0))
    viewer.x = 6
    viewer.y = 3
    viewer.width = 28
    viewer.height = 24
    var target = HudTarget(48, 36, BACKGROUND)
    viewer.render(renderer, target, scene, assets)
    var cpu = target.resolve(1, renderer.tone_curve(), 1)
    assert_true(count_background(cpu, BACKGROUND) < 48 * 36, "nothing drawn")
    var hud = viewer.hud(renderer, scene, assets)
    var frame = renderer.prepare_frame(hud.scene, hud.assets, hud.camera)
    var device = GpuRenderer(48, 36)
    device.set_textures(hud.assets.textures)
    device.draw(
        frame.whole_corners(),
        BACKGROUND,
        SHADE_TEXTURE,
        lines=frame.segments,
        draws=frame.draws,
        scissor=viewer.rect(48, 36),
        points=frame.points,
    )
    assert_equal(count_mismatches(cpu, device.read_back(), tolerance=1), 0)


# --- material flags, the blend constant and the custom curve (#170) --------


def _flagged_scene(mut assets: Assets, blended: Bool) raises -> Scene:
    """Return sheets side by side under the camera, each with one flag:
    dithered, covering by its alpha, hashed with a clear and an opaque
    alpha, and a blend with a premultiplied color and a constant factor,
    or with the tone mapping off when not `blended`."""
    var scene = Scene()
    var sheet = assets.geometries.add(
        plane(Length(0.9, METER), Length(0.9, METER))
    )
    var dithered = Material(Color(120, 120, 120), kind=BASIC)
    dithered.dithering = True
    var covering = Material(Color(200, 80, 40), kind=BASIC, opacity=0.5)
    covering.alpha_to_coverage = True
    var clear = Material(Color(40, 200, 80), kind=BASIC, opacity=0.0)
    clear.alpha_hash = True
    var solid = Material(Color(40, 80, 200), kind=BASIC)
    solid.alpha_hash = True
    var last = Material(Color(250, 250, 250), kind=BASIC)
    if blended:
        last = Material(
            Color(250, 250, 250),
            kind=BASIC,
            opacity=0.5,
            blending=_custom_blending(_CONSTANT_COLOR, _ZERO_FACTOR),
        )
        last.premultiplied_alpha = True
        last.blend_color = Color(128, 255, 64)
        last.blend_alpha = 0.5
    else:
        last.tone_mapped = False
    var materials = [dithered, covering, clear, solid, last]
    for index in range(len(materials)):
        var spot = Object3D()
        spot.set_position(Float32(index % 3) - 1, Float32(index // 3) - 0.5, 0)
        var node = scene.add(spot^)
        scene.add_mesh(
            Mesh(sheet, assets.materials.add(materials[index]), node)
        )
    scene.update()
    return scene^


def _flags_on_both(
    renderer: Renderer, scene: Scene, assets: Assets
) raises -> Tuple[Framebuffer, Framebuffer]:
    """Return the scene drawn by the renderer and by the device from the
    one prepared frame, through the renderer's curve and program."""
    var camera = PerspectiveCamera(
        Angle(60.0, DEGREE),
        Float32(48) / Float32(36),
        Length(0.1, METER),
        Length(20.0, METER),
    )
    camera.place(Vector3(0, 0, 2.5), Vector3(0, 0, 0))
    var cpu = renderer.render(scene, assets, camera)
    var frame = renderer.prepare_frame(scene, assets, camera)
    var device = GpuRenderer(48, 36)
    device.set_textures(assets.textures)
    device.draw(
        frame.whole_corners(),
        BACKGROUND,
        SHADE_TEXTURE,
        Lighting(scene),
        FogView(scene.fog),
        renderer.tone_curve(),
        renderer.tone_mapping_exposure,
        frame.segments,
        frame.draws,
        points=frame.points,
        programs=frame.programs,
        custom_tone_mapping=renderer.custom_tone_mapping,
        output_color_space=renderer.output_color_space,
        dithering=renderer.dithering,
    )
    return (cpu^, device.read_back())


def test_both_backends_write_every_output_color_space_alike() raises:
    if skipped_for_lack_of_a_gpu("both backends write each output space"):
        return
    var assets = Assets()
    var scene = _flagged_scene(assets, True)
    var spaces: List[ColorSpaceId] = [
        SRGB_COLOR_SPACE,
        LINEAR_SRGB_COLOR_SPACE,
        DISPLAY_P3_COLOR_SPACE,
        LINEAR_REC2020_COLOR_SPACE,
    ]
    for space in spaces:
        var renderer = Renderer(48, 36)
        renderer.set_background(BACKGROUND)
        renderer.set_output_color_space(space)
        var both = _flags_on_both(renderer, scene, assets)
        # The matrix and the curve are `OutputEncoding`'s on both sides.
        assert_equal(count_mismatches(both[0], both[1], tolerance=1), 0)
        renderer.dithering = True
        var dithered = _flags_on_both(renderer, scene, assets)
        assert_equal(count_mismatches(dithered[0], dithered[1], tolerance=1), 0)


def test_both_backends_agree_on_the_material_flags() raises:
    if skipped_for_lack_of_a_gpu("both backends agree on the material flags"):
        return
    var assets = Assets()
    var scene = _flagged_scene(assets, True)
    var renderer = Renderer(48, 36)
    renderer.set_background(BACKGROUND)
    var both = _flags_on_both(renderer, scene, assets)
    assert_true(
        count_background(both[0], BACKGROUND) < 48 * 36 - 100,
        "the sheets drew nothing",
    )
    # Dithering, coverage, the hash of a clear and of an opaque alpha, and
    # the premultiplied constant blend are the same arithmetic on both
    # sides, from `render.fragment_flags` and `render.blend`.
    assert_equal(count_mismatches(both[0], both[1], tolerance=1), 0)


def test_both_backends_keep_the_curve_off_an_untoned_surface() raises:
    if skipped_for_lack_of_a_gpu("both backends keep the curve off untoned"):
        return
    var assets = Assets()
    var scene = _flagged_scene(assets, False)
    var renderer = Renderer(48, 36)
    renderer.set_background(BACKGROUND)
    renderer.set_tone_mapping(REINHARD_TONE_MAPPING)
    var both = _flags_on_both(renderer, scene, assets)
    assert_equal(count_mismatches(both[0], both[1], tolerance=1), 0)


def test_both_backends_map_through_a_custom_curve() raises:
    if skipped_for_lack_of_a_gpu("both backends map through a custom curve"):
        return
    var assets = Assets()
    var scene = _flagged_scene(assets, False)
    var graph = _NodeGraph()
    graph.set_output(
        _OUTPUT_NODE, graph.mul(graph.lit(), graph.vec3(0.5, 0.25, 1))
    )
    var renderer = Renderer(48, 36)
    renderer.set_background(BACKGROUND)
    renderer.set_tone_mapping(_CUSTOM)
    renderer.custom_tone_mapping = assets.programs.add(graph.compile())
    var both = _flags_on_both(renderer, scene, assets)
    assert_equal(count_mismatches(both[0], both[1], tolerance=1), 0)
    # And with no program, three.js's default curve leaves the light alone.
    renderer.custom_tone_mapping = _NO_NODES
    var plain = _flags_on_both(renderer, scene, assets)
    assert_equal(count_mismatches(plain[0], plain[1], tolerance=1), 0)


from math.bounds import Plane as _ClipPlane
from objects.clipping_group import ClippingGroup as _ClippingGroup
from objects.group import group as _group


def test_both_backends_cut_what_a_clipping_group_holds() raises:
    if skipped_for_lack_of_a_gpu("both backends cut by a clipping group"):
        return
    # A lit cube under two nested groups: the outer cuts at x = 0.2, and
    # the inner keeps what is above y = 0.1 or in front of z = 0.3. The
    # cut is made on the host, before either rasterizer, so both fill the
    # same clipped triangles.
    var assets = Assets()
    var scene = Scene()
    var outer = scene.add(_group())
    var inner = scene.attach(_group(), outer)
    var turned = Object3D()
    turned.rotate_y(Angle(35.0, DEGREE))
    turned.rotate_x(Angle(20.0, DEGREE))
    var node = scene.attach(turned^, inner)
    scene.add_clipping_group(
        _ClippingGroup(outer, [_ClipPlane(Vector3(-1, 0, 0), 0.2)])
    )
    scene.add_clipping_group(
        _ClippingGroup(
            inner,
            [
                _ClipPlane(Vector3(0, 1, 0), -0.1),
                _ClipPlane(Vector3(0, 0, 1), -0.3),
            ],
            clip_intersection=True,
        )
    )
    var box = assets.geometries.add(cube(Length(1.0, METER)))
    scene.add_mesh(
        Mesh(box, assets.materials.add(Material(Color(200, 120, 60))), node)
    )
    scene.add_light(ambient_light(Color(255, 255, 255), 0.3))
    var lamp = scene.add(Object3D())
    scene.node(lamp).set_position(1, 2, 3)
    scene.add_light(directional_light(Color(255, 255, 255), lamp, 1.0))
    scene.update()
    var renderer = Renderer(48, 36)
    renderer.set_background(BACKGROUND)
    var both = _flags_on_both(renderer, scene, assets)
    assert_true(
        count_background(both[0], BACKGROUND) < 48 * 36 - 50,
        "the cube drew nothing",
    )
    assert_equal(count_mismatches(both[0], both[1], tolerance=1), 0)


# --- Gaussian splats ----------------------------------------------------------

from core.gaussian_splat_utils import (
    create_gaussian_splat_geometry as _splat_geometry,
    packed_band as _packed_band,
)
from objects.gaussian_splat import GaussianSplat as _GaussianSplat
from render.splatrule import ProjectedSplat as _ProjectedSplat
from render.splat_raster import (
    draw_gaussian_splat as _draw_gaussian_splat,
    prepare_gaussian_splat as _prepare_gaussian_splat,
    rasterize_splats as _rasterize_splats,
)


def _splat_cloud(node: NodeId) raises -> _GaussianSplat:
    """Return a dozen overlapping splats of every shape, color and
    opacity, with a band of spherical harmonics, at a node."""
    var centers = List[Float32]()
    var covariances = List[Float32]()
    var colors = List[UInt8]()
    for index in range(12):
        var f = Float32(index)
        centers.extend([f * 0.15 - 0.8, 0.5 - f * 0.08, f * 0.1 - 0.6])
        covariances.extend(
            [0.02 + f * 0.004, 0.01 - f * 0.002, 0.003, 0.03, 0.002, 0.01]
        )
        colors.extend(
            [
                UInt8(index * 20),
                UInt8(255 - index * 15),
                UInt8(90),
                UInt8(120 + index * 10),
            ]
        )
    var band = _packed_band(12, 1)
    for at in range(len(band)):
        band[at] = UInt8((at * 37) % 256)
    return _GaussianSplat(
        _splat_geometry(centers^, covariances^, colors^, band^), node
    )


def _splat_target(reversed: Bool) raises -> RenderTarget:
    """Return a target with a band of nearer depth and a scissor."""
    var target = RenderTarget(40, 30, BACKGROUND)
    if reversed:
        target.clear_inside(_Rect.whole(40, 30), BACKGROUND, _REVERSED_DEPTH)
    for x in range(40):
        for y in range(12, 16):
            target.depth[y * 40 + x] = 0.0 if reversed else 0.9
    target.set_scissor(_Rect(2, 1, 36, 27))
    return target^


def test_both_backends_draw_gaussian_splats_alike() raises:
    # The host sorts and projects; each backend blends the same list, the
    # CPU splat by splat and the device pixel by pixel. The device's `exp`
    # can differ from the host's in the last bit.
    if skipped_for_lack_of_a_gpu("both backends draw Gaussian splats alike"):
        return
    var device = GpuSplats()
    for reversed in range(2):
        var scene = Scene()
        var node = scene.add(Object3D())
        scene.update()
        var camera = PerspectiveCamera(
            Angle(60, DEGREE), 4.0 / 3.0, Length(0.5, METER), Length(20, METER)
        )
        camera.place(Vector3(0.3, 0.2, 3), Vector3(0, 0, 0))
        var splat = _splat_cloud(node)
        var host = _splat_target(reversed == 1)
        var gpu = _splat_target(reversed == 1)
        var before = _splat_target(reversed == 1)
        var splats = _prepare_gaussian_splat(
            scene, splat, camera, 40, 30, host.depth_mode
        )
        assert_true(len(splats) > 6)
        _rasterize_splats(host, splats)
        device.draw(gpu, splats)
        var drawn = 0
        for slot in range(40 * 30):
            var want = host.colors[slot]
            var got = gpu.colors[slot]
            assert_almost_equal(got.r, want.r, atol=1e-5)
            assert_almost_equal(got.g, want.g, atol=1e-5)
            assert_almost_equal(got.b, want.b, atol=1e-5)
            assert_almost_equal(got.a, want.a, atol=1e-5)
            assert_equal(gpu.data[slot], host.data[slot])
            if want != before.colors[slot]:
                drawn += 1
        assert_true(drawn > 100)


def test_the_device_draws_a_splat_object_as_the_host_does() raises:
    if skipped_for_lack_of_a_gpu("the device draws a splat object"):
        return
    var scene = Scene()
    var node = scene.add(Object3D())
    scene.update()
    var camera = PerspectiveCamera(
        Angle(60, DEGREE), 4.0 / 3.0, Length(0.5, METER), Length(20, METER)
    )
    camera.place(Vector3(0, 0, 3), Vector3(0, 0, 0))
    var on_host = _splat_cloud(node)
    var on_device = _splat_cloud(node)
    var host = RenderTarget(40, 30, BACKGROUND)
    var gpu = RenderTarget(40, 30, BACKGROUND)
    _draw_gaussian_splat(host, scene, on_host, camera)
    var device = GpuSplats()
    device.draw_gaussian_splat(gpu, scene, on_device, camera)
    for slot in range(40 * 30):
        assert_almost_equal(gpu.colors[slot].r, host.colors[slot].r, atol=1e-5)
        assert_almost_equal(gpu.colors[slot].a, host.colors[slot].a, atol=1e-5)
    gpu.depth_mode = _DepthMode(7)
    with assert_raises(contains="valid depth mode"):
        device.draw(gpu, List[_ProjectedSplat]())


# --- IES spot lights, projectors, probe grids and suns ------------------------


def a_ramp_profile() raises -> Texture:
    """Return an IES profile 180 texels wide and two high, as
    `loaders.ies.ies_texture` lays one out: the first row rises from zero
    on the axis to one straight back, and the second row is a half, so a
    read of the wrong row shows. It repeats down."""
    var data = List[Float32]()
    for row in range(2):
        for column in range(180):
            var red = Float32(column) / 179 if row == 0 else Float32(0.5)
            data.append(red)
            data.append(0)
            data.append(0)
            data.append(1)
    var profile = float_texture(180, 2, data^)
    profile.wrap_t = REPEAT
    return profile^


def a_wide_slide() raises -> Texture:
    """Return a picture twice as wide as high, in four colored columns."""
    var pixels = List[UInt8]()
    for _ in range(8):
        for column in range(16):
            var band = column // 4
            pixels.append(UInt8(250 if band == 0 else 60 * band))
            pixels.append(UInt8(200 if band % 2 == 0 else 40))
            pixels.append(UInt8(40 + 50 * band))
            pixels.append(255)
    return Texture(16, 8, pixels^)


def a_shaped_spot_scene(mut assets: Assets) raises -> Scene:
    """Return a floor under a phong block and a standard and a toon ball,
    all casting, with an IES spot light over one side that casts, and a
    projector over the other that projects a wide picture."""
    var scene = Scene()
    var ground = Object3D()
    ground.set_euler(
        Angle(-90.0, DEGREE), Angle(0.0, DEGREE), Angle(0.0, DEGREE)
    )
    var ground_node = scene.add(ground^)
    var lift = Object3D()
    lift.set_position(0, 0.5, 0)
    var lift_node = scene.add(lift^)
    var left = Object3D()
    left.set_position(-1.5, 0.6, 1)
    var left_node = scene.add(left^)
    var right = Object3D()
    right.set_position(1.4, 0.5, -1)
    var right_node = scene.add(right^)
    var floor = assets.geometries.add(
        plane(Length(6.0, METER), Length(6.0, METER), 2, 2)
    )
    var block = assets.geometries.add(cube(Length(1.0, METER)))
    var ball = assets.geometries.add(sphere(Length(0.5, METER), 12, 8))
    var paint = assets.materials.add(Material(Color(200, 200, 200)))
    var red = assets.materials.add(
        phong_material(Color(200, 60, 60), specular=Color(80, 80, 80))
    )
    var metal = assets.materials.add(
        standard_material(Color(180, 200, 220), roughness=0.4, metalness=0.3)
    )
    var cartoon = assets.materials.add(toon_material(Color(90, 200, 120)))
    scene.add_mesh(Mesh(floor, paint, ground_node, receive_shadow=True))
    scene.add_mesh(
        Mesh(block, red, lift_node, cast_shadow=True, receive_shadow=True)
    )
    scene.add_mesh(
        Mesh(ball, metal, left_node, cast_shadow=True, receive_shadow=True)
    )
    scene.add_mesh(
        Mesh(ball, cartoon, right_node, cast_shadow=True, receive_shadow=True)
    )
    var lamp = Object3D()
    lamp.set_position(-1, 3, 0.5)
    var lamp_node = scene.add(lamp^)
    var profile = assets.textures.add(a_ramp_profile())
    var ies = ies_spot_light(
        Color(255, 240, 220),
        lamp_node,
        profile,
        60.0,
        angle=Angle(70.0, DEGREE),
    )
    ies.cast_shadow = True
    ies.shadow.map_size = 16
    ies.shadow.normal_bias = 0.02
    scene.add_light(ies)
    var beam_at = Object3D()
    beam_at.set_position(2, 4, 1)
    var beam_node = scene.add(beam_at^)
    var projector = projector_light(
        Color(255, 255, 255),
        beam_node,
        40.0,
        angle=Angle(35.0, DEGREE),
        penumbra=0.4,
    )
    projector.map = assets.textures.add(a_wide_slide())
    scene.add_light(projector)
    scene.add_light(ambient_light(Color(255, 255, 255), 0.1))
    scene.update()
    return scene^


def shaped_camera() raises -> PerspectiveCamera:
    """Return the camera the shaped spot lights are seen through."""
    var camera = PerspectiveCamera(
        Angle(45.0, DEGREE),
        Float32(48) / Float32(36),
        Length(0.1, METER),
        Length(50.0, METER),
    )
    camera.place(Vector3(1, 5, 5), Vector3(0, 0, 0))
    return camera^


def test_both_backends_agree_on_ies_spot_lights_and_projectors() raises:
    # A profile read through the texture table and a projector's fade
    # through its frame, on a lambert floor, a phong block, a standard
    # ball and a toon ball, with a shadow and a wide picture: the kernel
    # calls the host's own functions and must reach the same pixels.
    if skipped_for_lack_of_a_gpu(
        "both backends agree on IES spot lights and projectors"
    ):
        return
    var assets = Assets()
    var scene = a_shaped_spot_scene(assets)
    var renderer = Renderer(48, 36)
    renderer.set_background(BACKGROUND)
    var camera = shaped_camera()
    var corners = renderer.prepare(scene, assets, camera)
    var lighting = Lighting(
        scene,
        camera.visible_layers(),
        camera_position(scene, camera),
        toward_camera(scene, camera),
        camera_up(scene, camera),
        back=camera_back(scene, camera),
        shadows=renderer.shadow_maps(scene, assets),
        spot_maps=renderer.spot_light_maps(scene, assets),
        profiles=renderer.spot_profiles(scene, assets),
    )
    var cpu = renderer.render(scene, assets, camera)
    var gpu = render_triangles(
        corners, 48, 36, BACKGROUND, SHADE_TEXTURE, assets.textures, lighting
    )
    assert_true(
        count_background(cpu, BACKGROUND) < 48 * 36,
        "the scene drew nothing",
    )
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)
    # And the profile is there: as a cone, the picture changes.
    scene.lights[0].ies_map = NO_TEXTURE
    assert_true(
        count_mismatches(cpu, renderer.render(scene, assets, camera)) > 20,
        "the IES profile shaped nothing",
    )


def test_an_ies_profile_must_be_uploaded() raises:
    # The kernel reads the profile through the texture table, so one past
    # what was uploaded is refused before the launch.
    if skipped_for_lack_of_a_gpu("an IES profile must be uploaded"):
        return
    var assets = Assets()
    var scene = a_shaped_spot_scene(assets)
    var renderer = Renderer(24, 18)
    var lighting = Lighting(
        scene, profiles=renderer.spot_profiles(scene, assets)
    )
    var device = GpuRenderer(24, 18)
    with assert_raises(contains="IES"):
        device.draw(data_pair(LAMBERT), BACKGROUND, SHADE_LIT, lighting)


def a_probe_grid() raises -> LightProbeGrid:
    """Return a grid of two probes a side over the scene, each with its own
    colors in band zero and band one."""
    var grid = LightProbeGrid(
        Length(6.0, METER),
        Length(3.0, METER),
        Length(6.0, METER),
        2,
        2,
        2,
        Vector3(0, 1.5, 0),
    )
    grid.intensity = 1.5
    for index in range(grid.count()):
        var sh = SphericalHarmonics3()
        var shade = Float32(index) / 8
        sh.set_coefficient(0, Vector3(0.2 + shade, 0.3, 0.5 - shade * 0.5))
        sh.set_coefficient(1, Vector3(0.1, 0.05 * shade, 0.0))
        sh.set_coefficient(3, Vector3(0.0, 0.1, 0.05))
        grid.probes[index] = sh
    return grid^


def a_corner_grid() raises -> LightProbeGrid:
    """Return a grid of one probe over a corner of `a_probe_grid`."""
    var grid = LightProbeGrid(
        Length(3.0, METER),
        Length(3.0, METER),
        Length(6.0, METER),
        1,
        1,
        1,
        Vector3(1.5, 1.5, 0),
    )
    grid.probes[0].set_coefficient(0, Vector3(0.1, 0.9, 0.2))
    return grid^


def test_both_backends_agree_on_a_light_probe_grid() raises:
    # The eight probes from `grid_taps`, blended lane by lane, and their
    # irradiance in index order, on every lit kind: the kernel reads the
    # block the host lays out and must reach the same pixels.
    if skipped_for_lack_of_a_gpu("both backends agree on a light probe grid"):
        return
    var assets = Assets()
    var scene = a_shaped_spot_scene(assets)
    var renderer = Renderer(48, 36)
    renderer.set_background(BACKGROUND)
    renderer.set_light_probe_grid(a_probe_grid())
    # A second grid over a corner of the first, and it wins there.
    renderer.add_light_probe_grid(a_corner_grid())
    var camera = shaped_camera()
    var corners = renderer.prepare(scene, assets, camera)
    var lighting = Lighting(
        scene,
        camera.visible_layers(),
        camera_position(scene, camera),
        toward_camera(scene, camera),
        camera_up(scene, camera),
        back=camera_back(scene, camera),
        shadows=renderer.shadow_maps(scene, assets),
        spot_maps=renderer.spot_light_maps(scene, assets),
        profiles=renderer.spot_profiles(scene, assets),
        probe_grids=[a_probe_grid(), a_corner_grid()],
    )
    var cpu = renderer.render(scene, assets, camera)
    var gpu = render_triangles(
        corners, 48, 36, BACKGROUND, SHADE_TEXTURE, assets.textures, lighting
    )
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)
    # And the grid is there: without it the picture changes.
    renderer.set_light_probe_grid(LightProbeGrid.none())
    assert_true(
        count_mismatches(cpu, renderer.render(scene, assets, camera)) > 20,
        "the grid lit nothing",
    )


def test_both_backends_agree_under_a_sun_fit_to_the_view() raises:
    # A sun is two directional cascades fit to the view each frame, which
    # share its light and blend its shadows by `sun_reach` on both
    # backends.
    if skipped_for_lack_of_a_gpu("both backends agree under a sun"):
        return
    var assets = Assets()
    var scene = a_shaped_spot_scene(assets)
    scene.lights.clear()
    var sun = SunLight(scene, Color(255, 250, 240), 3.0)
    sun.cast_shadow = True
    sun.shadow.map_size = 64
    sun.shadow.far = Length(12.0, METER)
    sun.shadow.bias = -0.002
    scene.node(sun.node).set_position(-1, 2, 1)
    scene.update()
    var renderer = Renderer(48, 36)
    renderer.set_background(BACKGROUND)
    var camera = shaped_camera()
    sun.update(scene, camera)
    var corners = renderer.prepare(scene, assets, camera)
    var lighting = Lighting(
        scene,
        camera.visible_layers(),
        camera_position(scene, camera),
        toward_camera(scene, camera),
        camera_up(scene, camera),
        back=camera_back(scene, camera),
        shadows=renderer.shadow_maps(scene, assets),
    )
    var cpu = renderer.render(scene, assets, camera)
    var gpu = render_triangles(
        corners, 48, 36, BACKGROUND, SHADE_LIT, TextureStore(), lighting
    )
    assert_true(
        count_background(cpu, BACKGROUND) < 48 * 36,
        "the scene drew nothing",
    )
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)


# --- Voxel global illumination -----------------------------------------------


def _vxgi_disagreements(
    want: List[Float32], got: List[Float32], tolerance: Float32
) raises -> Int:
    """Return how many floats of two lists differ by more than a
    tolerance, the lists being of one length."""
    assert_equal(len(got), len(want))
    var count = 0
    for at in range(len(want)):
        if abs(want[at] - got[at]) > tolerance:
            count += 1
    return count


def test_both_backends_voxelize_and_light_a_corner_alike() raises:
    # The kernel asks every triangle of each voxel what the host's walk
    # sets, and lights and bounces each voxel with the host's functions.
    # A cone's steps can end a hair apart where a device's `pow`, `cos` or
    # `log2` differs in the last bit, so a few texels may differ.
    if skipped_for_lack_of_a_gpu("both backends voxelize a corner alike"):
        return
    from lights.vxgi_volume import VXGIVolume
    from render.gpu_vxgi import GpuVxgi
    from test_vxgi_node import a_corner

    var assets = Assets()
    var scene = a_corner(assets)
    var host = VXGIVolume(8)
    host.update(scene, assets)
    var on_device = VXGIVolume(8)
    var device = GpuVxgi()
    device.update(on_device, scene, assets)
    assert_equal(len(on_device.occupancy), len(host.occupancy))
    var bits = 0
    var ids = 0
    for at in range(len(host.occupancy)):
        if host.occupancy[at] != on_device.occupancy[at]:
            bits += 1
        if host.triangle_ids[at] != on_device.triangle_ids[at]:
            ids += 1
    assert_equal(bits, 0)
    assert_equal(ids, 0)
    assert_equal(_vxgi_disagreements(host.opacity, on_device.opacity, 1e-6), 0)
    var loose = len(host.radiance) // 100
    assert_true(
        _vxgi_disagreements(host.direct, on_device.direct, 1e-3) <= loose
    )
    assert_true(
        _vxgi_disagreements(host.radiance, on_device.radiance, 1e-3) <= loose
    )


def test_both_backends_gather_a_corner_alike() raises:
    # Every pixel runs `vxgi_pixel` on the device, over the volume the
    # host built.
    if skipped_for_lack_of_a_gpu("both backends gather a corner alike"):
        return
    from postprocessing.vxgi_node import VXGINode
    from render.gpu_vxgi import GpuVxgi
    from test_vxgi_node import a_corner, drawn, view_of, world_of

    var assets = Assets()
    var scene = a_corner(assets)
    var target = drawn(scene, assets)
    var host = VXGINode(8)
    var want = host.render(view_of(target), world_of(), scene, assets, 3)
    var on_device = VXGINode(8)
    var device = GpuVxgi()
    var got = device.render(
        on_device, view_of(target), world_of(), scene, assets, 3
    )
    var loose = len(want.ao) // 100
    var ao = 0
    var gi = 0
    for slot in range(len(want.ao)):
        if abs(want.ao[slot] - got.ao[slot]) > 1e-3:
            ao += 1
        var a = want.gi[slot]
        var b = got.gi[slot]
        if (
            abs(a.r - b.r) > 1e-3
            or abs(a.g - b.g) > 1e-3
            or abs(a.b - b.b) > 1e-3
        ):
            gi += 1
    assert_true(ao <= loose)
    assert_true(gi <= loose)


# --- node lighting models: MeshSSSNodeMaterial and VolumeNodeMaterial ------

from materials.volume_node_material import volume_node_material


def _models_on_both(
    scene: Scene, assets: Assets, eye: Vector3
) raises -> Tuple[Framebuffer, Framebuffer]:
    """Return the scene drawn by the renderer and by the device from one
    prepared frame, seen from `eye` toward the origin."""
    var renderer = Renderer(48, 36)
    renderer.set_background(BACKGROUND)
    var camera = PerspectiveCamera(
        Angle(50.0, DEGREE),
        Float32(48) / Float32(36),
        Length(0.1, METER),
        Length(100.0, METER),
    )
    camera.place(eye, Vector3(0, 0, 0))
    var cpu = renderer.render(scene, assets, camera)
    var frame = renderer.prepare_frame(scene, assets, camera)
    var device = GpuRenderer(48, 36)
    device.set_textures(assets.textures)
    device.draw(
        frame.whole_corners(),
        BACKGROUND,
        SHADE_TEXTURE,
        Lighting(
            scene,
            eye=camera_position(scene, camera),
            profiles=renderer.spot_profiles(scene, assets),
        ),
        lines=frame.segments,
        draws=frame.draws,
        points=frame.points,
        programs=frame.programs,
    )
    return (cpu^, device.read_back())


def test_both_backends_let_light_through_a_sss_node_material_alike() raises:
    # A physical sphere with a thickness color and power, lit from behind
    # and aside by a sun and a bulb: the light through joins the direct
    # diffuse light on both.
    if skipped_for_lack_of_a_gpu("both backends scatter a sss material"):
        return
    var assets = Assets()
    var graph = NodeGraph()
    graph.set_output(
        THICKNESS_COLOR_NODE,
        graph.mul(graph.vertex_color(), graph.vec3(1, 0.5, 0.25)),
    )
    graph.set_output(THICKNESS_POWER_NODE, graph.float(1.5))
    var program = assets.programs.add(graph.compile())
    var scene = Scene()
    var node = scene.add(Object3D())
    scene.add_mesh(
        Mesh(
            assets.geometries.add(sphere(Length(0.8, METER), 18, 12)),
            assets.materials.add(
                Material(
                    Color(200, 180, 160),
                    kind=PHYSICAL,
                    roughness=0.6,
                    nodes=program,
                )
            ),
            node,
        )
    )
    var sun = scene.add(Object3D())
    scene.node(sun).set_position(0.3, 0.2, -1)
    scene.add_light(directional_light(Color(255, 240, 220), sun, 1.5))
    var bulb = scene.add(Object3D())
    scene.node(bulb).set_position(-1.2, 0.4, -0.8)
    scene.add_light(point_light(Color(200, 220, 255), bulb, 3.0))
    scene.add_light(ambient_light(Color(255, 255, 255), 0.1))
    scene.update()
    var both = _models_on_both(scene, assets, Vector3(0.2, 0.3, 3))
    assert_true(
        count_background(both[0], BACKGROUND) < 48 * 36 - 50,
        "the sphere drew nothing",
    )
    assert_equal(count_mismatches(both[0], both[1], tolerance=1), 0)


def test_both_backends_march_a_volume_node_material_alike() raises:
    # A box of light around a bulb and under a spot, with a scattering
    # node that reads each step's position, light of its own, scattering
    # that leans forward, and an offset: from outside, and from inside,
    # where the ray starts at the camera.
    if skipped_for_lack_of_a_gpu("both backends march a volume alike"):
        return
    var assets = Assets()
    var graph = NodeGraph()
    graph.set_output(
        SCATTERING_NODE,
        graph.add(
            graph.float(0.6),
            graph.mul(
                graph.float(0.4),
                graph.sin(
                    graph.mul(
                        graph.swizzle(graph.position_world(), "x"),
                        graph.float(4),
                    )
                ),
            ),
        ),
    )
    graph.set_output(OFFSET_NODE, graph.float(0.3))
    graph.set_output(
        SCATTERING_EMISSIVE_NODE,
        graph.mul(graph.abs(graph.position_world()), graph.vec3(4, 2, 1)),
    )
    graph.set_output(SCATTERING_ANISOTROPY_NODE, graph.float(0.4))
    var program = assets.programs.add(graph.compile())
    var scene = Scene()
    var node = scene.add(Object3D())
    scene.add_mesh(
        Mesh(
            assets.geometries.add(cube(Length(2.0, METER))),
            assets.materials.add(volume_node_material(steps=12, nodes=program)),
            node,
        )
    )
    var bulb = scene.add(Object3D())
    scene.node(bulb).set_position(0.3, -0.2, 0.1)
    scene.add_light(point_light(Color(255, 200, 150), bulb, 2.0))
    var lamp = scene.add(Object3D())
    scene.node(lamp).set_position(0, 2.5, 0)
    scene.add_light(
        spot_light(
            Color(150, 200, 255),
            lamp,
            4.0,
            angle=Angle(25.0, DEGREE),
            penumbra=0.3,
        )
    )
    scene.update()
    for eye in [Vector3(0.4, 0.3, 4), Vector3(0.1, 0.1, 0.5)]:
        var both = _models_on_both(scene, assets, eye)
        assert_true(
            count_background(both[0], BACKGROUND) < 48 * 36 - 50,
            "the volume drew nothing",
        )
        assert_equal(count_mismatches(both[0], both[1], tolerance=1), 0)


def test_both_backends_shape_volume_rays_with_spot_profiles() raises:
    # Each beam must change the image from an ordinary spot cone, and
    # the host/device must still agree through the volume's full ray.
    if skipped_for_lack_of_a_gpu("volume rays use spot profiles"):
        return
    from lights.light import CONE_SPOT
    from tests.test_volume_profile_rendering import profiled_volume_scene

    for style in range(2):
        var assets = Assets()
        var scene = profiled_volume_scene(assets, style == 1)
        var eye = Vector3(0.4, 0.3, 4)
        var shaped = _models_on_both(scene, assets, eye)
        assert_equal(count_mismatches(shaped[0], shaped[1], tolerance=1), 0)
        scene.lights[0].spot_shape = CONE_SPOT
        scene.lights[0].ies_map = NO_TEXTURE
        var plain = _models_on_both(scene, assets, eye)
        assert_equal(count_mismatches(plain[0], plain[1], tolerance=1), 0)
        assert_true(
            count_mismatches(shaped[0], plain[0], tolerance=1) > 20,
            "the volume ignored its spot beam profile",
        )


# --- compute nodes -----------------------------------------------------------


def _compute_store() raises -> StorageBufferStore:
    """Return the buffers `_compute_node` reads: twelve floats, and room for
    what it writes."""
    var store = StorageBufferStore()
    var values = List[Float32]()
    for at in range(12):
        values.append(Float32((at * 7) % 12))
    _ = store.instanced_array(values^, COMPUTE_FLOAT)
    _ = store.instanced_array(12, COMPUTE_VEC4)
    _ = store.instanced_array(4, COMPUTE_FLOAT)
    return store^


def _compute_node() raises -> ComputeNode:
    """Return a kernel over `_compute_store`'s buffers that reads the
    invocation's numbers, reverses each workgroup's span through a
    workgroup array after a barrier, keeps a value across it, stores in a
    branch, and counts with an atomic function."""
    var data = StorageBufferNode(StorageBufferId(0), COMPUTE_FLOAT, 12)
    var out = StorageBufferNode(StorageBufferId(1), COMPUTE_VEC4, 12)
    var counts = StorageBufferNode(StorageBufferId(2), COMPUTE_FLOAT, 4)
    var kernel = ComputeKernel()
    var local = kernel.workgroup_array(COMPUTE_FLOAT, 4)
    var i = kernel.instance_index()
    var here = kernel.invocation_local_index()
    var value = kernel.element(data, i)
    var bin = kernel.graph.mod(value, kernel.graph.float(4))
    _ = kernel.atomic_add(counts, bin, kernel.graph.float(1))
    var held = kernel.to_const(kernel.graph.mul(value, kernel.graph.float(3)))
    kernel.assign(local, here, value)
    kernel.workgroup_barrier()
    var mirrored = kernel.element(
        local, kernel.graph.sub(kernel.graph.float(3), here)
    )
    kernel.graph.If(kernel.graph.greater_than(mirrored, kernel.graph.float(5)))
    kernel.assign(data, i, kernel.graph.float(-1))
    kernel.graph.End()
    var workgroup = kernel.workgroup_id()
    kernel.assign(
        out,
        i,
        kernel.graph.join(
            [mirrored, held, kernel.graph.swizzle(workgroup, "x"), here]
        ),
    )
    return kernel.compute(10, 4)


def test_both_backends_run_a_compute_node_alike() raises:
    # Ten invocations in workgroups of four: the last workgroup has two,
    # and its array's other two elements stay zero. The arithmetic is
    # whole numbers, and the atomics only count, so the two agree exactly.
    if skipped_for_lack_of_a_gpu("both backends run a compute node alike"):
        return
    var node = _compute_node()
    var host = _compute_store()
    var device = _compute_store()
    run_compute(host, node)
    var gpu = GpuCompute()
    gpu.compute(device, node)
    for buffer in range(3):
        var want = host.buffers[buffer].array.copy()
        var got = device.buffers[buffer].array.copy()
        assert_equal(len(got), len(want))
        for at in range(len(want)):
            assert_equal(got[at], want[at])


def test_both_backends_fill_a_storage_struct_alike() raises:
    # A queue: ten invocations count its length and write their own padded
    # element.
    if skipped_for_lack_of_a_gpu("both backends fill a storage struct alike"):
        return
    from materials.compute_nodes import StorageStruct, StorageStructMember

    var type = StorageStruct(
        [
            StorageStructMember("length", COMPUTE_FLOAT),
            StorageStructMember.runtime_array("points", NODES_VEC3),
        ]
    )
    var host = StorageBufferStore()
    var device = StorageBufferStore()
    var zeros = List[Float32](length=4 + 10 * 4, fill=0)
    var queue = host.storage_struct(zeros.copy(), type)
    var same = device.storage_struct(zeros^, type)
    var kernel = ComputeKernel()
    var index = kernel.instance_index()
    var one = kernel.graph.float(1)
    _ = kernel.atomic_add(queue.member("length"), kernel.graph.float(0), one)
    kernel.assign(
        queue.member("points"),
        index,
        kernel.graph.join([index, one, index]),
    )
    var node = kernel.compute(10, 4)
    run_compute(host, node)
    var gpu = GpuCompute()
    gpu.compute(device, node)
    var want = host.array(queue)
    var got = device.array(same)
    for at in range(len(want)):
        assert_equal(got[at], want[at])


def test_both_backends_move_an_array_of_structs_alike() raises:
    # Each invocation reads one padded struct and writes another, and all of
    # them count on a member of the first.
    if skipped_for_lack_of_a_gpu("both backends move an array of structs"):
        return
    from materials.compute_nodes import StorageStruct, StorageStructMember

    var type = StorageStruct(
        [
            StorageStructMember("position", NODES_VEC3),
            StorageStructMember("life", COMPUTE_FLOAT),
            StorageStructMember("mass", COMPUTE_FLOAT),
        ]
    )
    var floats = List[Float32]()
    for at in range(10 * 8):
        floats.append(Float32(at) * 0.5)
    var host = StorageBufferStore()
    var device = StorageBufferStore()
    var source = host.instanced_array(floats.copy(), type)
    var out = host.instanced_array(10, type)
    _ = device.instanced_array(floats^, type)
    var same = device.instanced_array(10, type)
    var kernel = ComputeKernel()
    var index = kernel.instance_index()
    kernel.assign(
        out,
        kernel.graph.sub(kernel.graph.float(9), index),
        kernel.element(source, index),
    )
    kernel.storage_barrier()
    _ = kernel.atomic_add(
        out.member("life"), kernel.graph.float(0), kernel.graph.float(1)
    )
    var node = kernel.compute(10, 4)
    run_compute(host, node)
    var gpu = GpuCompute()
    gpu.compute(device, node)
    var want = host.array(out)
    var got = device.array(same)
    for at in range(len(want)):
        assert_equal(got[at], want[at])


def test_both_backends_bitonic_sort_alike() raises:
    if skipped_for_lack_of_a_gpu("both backends bitonic sort alike"):
        return
    var values = List[Float32]()
    for at in range(64):
        values.append(Float32((at * 37 + 11) % 64) - 20)
    var host = StorageBufferStore()
    var host_data = host.instanced_array(values.copy(), COMPUTE_FLOAT)
    var device = StorageBufferStore()
    var device_data = device.instanced_array(values^, COMPUTE_FLOAT)
    var host_sort = BitonicSort(host, host_data, 4)
    var device_sort = BitonicSort(device, device_data, 4)
    var runner = HostCompute()
    host_sort.compute(runner, host)
    var gpu = GpuCompute()
    device_sort.compute(gpu, device)
    var want = host.array(host_data)
    var got = device.array(device_data)
    for at in range(64):
        assert_equal(got[at], want[at])
    for at in range(63):
        assert_true(want[at] <= want[at + 1])


def _counting_bin(mut kernel: ComputeKernel) raises -> NodeRef:
    """Return the invocation's place times five, modulo seven."""
    return kernel.graph.mod(
        kernel.graph.mul(kernel.instance_index(), kernel.graph.float(5)),
        kernel.graph.float(7),
    )


def test_both_backends_counting_sort_alike() raises:
    # Places in one bin can come in any order on the device, as three.js
    # says; the bins in order, and the counts, agree.
    if skipped_for_lack_of_a_gpu("both backends counting sort alike"):
        return
    var host = StorageBufferStore()
    var device = StorageBufferStore()
    var host_sort = CountingSort(host, 40, 7, 8)
    var device_sort = CountingSort(device, 40, 7, 8)
    host_sort.set_bin_node(_counting_bin)
    device_sort.set_bin_node(_counting_bin)
    var runner = HostCompute()
    host_sort.compute(runner, host)
    var gpu = GpuCompute()
    device_sort.compute(gpu, device)
    var want = host.array(host_sort.histogram)
    var got = device.array(device_sort.histogram)
    for at in range(7):
        assert_equal(got[at], want[at])
    var order = device.array(device_sort.order)
    var seen = List[Bool](length=40, fill=False)
    var last = -1
    for at in range(40):
        var place = Int(order[at])
        assert_true(not seen[place])
        seen[place] = True
        var bin = (place * 5) % 7
        assert_true(bin >= last)
        last = bin


def test_scene_splats_mix_with_transparent_meshes_on_both_backends() raises:
    if skipped_for_lack_of_a_gpu("scene splats mix with transparent meshes"):
        return
    var scene = Scene()
    var node = scene.add(Object3D())
    scene.add_gaussian_splat(_splat_cloud(node))
    var assets = Assets()
    var shape = assets.geometries.add(plane(Length(2, METER), Length(2, METER)))
    var green = assets.materials.add(
        Material(Color(0, 255, 0), opacity=0.4, kind=BASIC, transparent=True)
    )
    var front = Object3D()
    front.set_position(0, 0, 1)
    var front_node = scene.add(front^)
    scene.add_mesh(Mesh(shape, green, front_node))
    scene.update()
    var camera = PerspectiveCamera(
        Angle(60, DEGREE), 1, Length(0.1, METER), Length(20, METER)
    )
    camera.place(Vector3(0, 0, 4), Vector3(0, 0, 0))
    var renderer = Renderer(40, 30)
    renderer.background = BACKGROUND
    renderer.viewport = Rect(4, 3, 28, 24)
    var host = renderer.render(scene, assets, camera)
    var frame = renderer.prepare_frame(scene, assets, camera)
    assert_true(len(frame.splats) > 0)
    var device = render_triangles(
        frame.whole_corners(),
        40,
        30,
        BACKGROUND,
        draws=frame.draws,
        points=frame.points,
        splats=frame.splats,
    )
    assert_equal(count_mismatches(host, device, tolerance=1), 0)


def test_both_backends_draw_marschner_strand_colors() raises:
    from extensions.humanoid.skeleton.head.hair.shading import (
        HairLook,
        marschner,
    )

    if skipped_for_lack_of_a_gpu("Marschner strand colors"):
        return
    var color = marschner(
        HairLook(Vector3(0.3, 0.1, 0.05)),
        Vector3(0, 0.8, 0.6),
        Vector3(0, -0.8, 0.6),
        Vector3(0, 1, 0),
    )
    var assets = Assets()
    var tint = FloatColor(color.x, color.y, color.z)
    var shape = assets.geometries.add(
        line_segments_geometry(
            [Vector3(0, -0.8, 0), Vector3(0, 0.8, 0)], [tint, tint]
        )
    )
    var material = assets.materials.add(
        line_material(line_width=LineWidth(pixels=3), vertex_colors=True)
    )
    var scene = Scene()
    var node = scene.add(Object3D())
    scene.add_wide_line(LineSegments2(shape, material, node))
    scene.update()
    var camera = PerspectiveCamera(
        Angle(60, DEGREE), 1, Length(0.1, METER), Length(20, METER)
    )
    camera.place(Vector3(0, 0, 3), Vector3(0, 0, 0))
    var renderer = Renderer(32, 32)
    renderer.background = BACKGROUND
    var host = renderer.render(scene, assets, camera)
    var frame = renderer.prepare_frame(scene, assets, camera)
    var device = render_triangles(
        frame.whole_corners(), 32, 32, BACKGROUND, draws=frame.draws
    )
    assert_true(count_background(host, BACKGROUND) < 32 * 32)
    assert_equal(count_mismatches(host, device, tolerance=1), 0)


def test_both_backends_draw_partial_hashed_strand_coverage() raises:
    from objects.line_segments2 import STRAND_LINE_COVERAGE

    if skipped_for_lack_of_a_gpu("partial hashed strand coverage and motion"):
        return
    var assets = Assets()
    var scene = Scene()
    for index in range(3):
        var z = Float32(index) * -0.15
        var points: List[Vector3] = [
            Vector3(-0.8, -0.5 + Float32(index) * 0.4, z),
            Vector3(0.8, 0.5 - Float32(index) * 0.3, z),
        ]
        var geometry = assets.geometries.add(line_segments_geometry(points))
        var material = assets.materials.add(
            line_material(
                Color(220, UInt8(80 + index * 60), 30),
                LineWidth(pixels=Float32(index + 1) * 0.7),
                opacity=0.55,
                blending=OPAQUE,
            )
        )
        var node = scene.add(Object3D())
        scene.add_wide_line(
            LineSegments2(
                geometry,
                material,
                node,
                coverage=STRAND_LINE_COVERAGE,
                cast_shadow=True,
            )
        )
    scene.update()
    var camera = centered(
        Length(2, METER), 1, Length(0.1, METER), Length(10, METER)
    )
    var renderer = Renderer(48, 48)
    renderer.set_background(BACKGROUND)
    var gpu = GpuRenderer(48, 48)
    for frame_index in range(3):
        camera.place(
            Vector3(Float32(frame_index) * 0.03, 0, 4), Vector3(0, 0, 0)
        )
        var cpu = renderer.render(scene, assets, camera)
        var frame = renderer.prepare_frame(scene, assets, camera)
        gpu.draw(frame.whole_corners(), BACKGROUND, draws=frame.draws)
        var device = gpu.read_back()
        assert_true(count_background(cpu, BACKGROUND) < 48 * 48 - 15)
        # One byte only permits interpolation/color rounding. A wrong
        # kept/discarded strand sample is far outside that tolerance.
        assert_equal(count_mismatches(cpu, device, tolerance=1), 0)


def test_both_backends_receive_hashed_strand_cast_shadows() raises:
    from objects.line_segments2 import STRAND_LINE_COVERAGE

    if skipped_for_lack_of_a_gpu("hashed strand cast shadow on a receiver"):
        return
    var assets = Assets()
    var scene = Scene()
    var shape = assets.geometries.add(
        line_segments_geometry([Vector3(-0.8, 0, 0), Vector3(0.8, 0, 0)])
    )
    var material = assets.materials.add(
        line_material(
            Color(220, 70, 20),
            LineWidth(pixels=5),
            opacity=0.6,
            blending=OPAQUE,
        )
    )
    var node = scene.add(Object3D())
    scene.add_wide_line(
        LineSegments2(
            shape,
            material,
            node,
            coverage=STRAND_LINE_COVERAGE,
            cast_shadow=True,
        )
    )
    var receiver = Object3D()
    receiver.set_position(0, 0, -0.4)
    var receiver_node = scene.add(receiver^)
    var plane_id = assets.geometries.add(
        plane(Length(2, METER), Length(2, METER))
    )
    var paint = assets.materials.add(
        Material(Color(150, 170, 210), side=DOUBLE_SIDE)
    )
    scene.add_mesh(Mesh(plane_id, paint, receiver_node, receive_shadow=True))
    var lamp = Object3D()
    lamp.set_position(0.5, 1, 4)
    var lamp_node = scene.add(lamp^)
    var light = directional_light(Color(255, 255, 255), lamp_node)
    light.cast_shadow = True
    light.shadow.map_size = 48
    light.shadow.set_extent(Length(1.2, METER))
    light.shadow.near = Length(0.1, METER)
    light.shadow.far = Length(10, METER)
    scene.add_light(light)
    scene.update()
    var camera = centered(
        Length(2.2, METER), 1, Length(0.1, METER), Length(10, METER)
    )
    camera.place(Vector3(0, 0, 4), Vector3(0, 0, 0))
    var renderer = Renderer(48, 48)
    renderer.set_background(BACKGROUND)
    var cpu = renderer.render(scene, assets, camera)
    var frame = renderer.prepare_frame(scene, assets, camera)
    var lighting = Lighting(
        scene,
        camera.visible_layers(),
        camera_position(scene, camera),
        toward_camera(scene, camera),
        camera_up(scene, camera),
        back=camera_back(scene, camera),
        shadows=renderer.shadow_maps(scene, assets),
    )
    var gpu = render_triangles(
        frame.whole_corners(),
        48,
        48,
        BACKGROUND,
        lighting=lighting,
        draws=frame.draws,
    )
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)
    scene.wide_lines[0].cast_shadow = False
    var unshadowed = renderer.render(scene, assets, camera)
    assert_true(count_mismatches(cpu, unshadowed) > 5)


def test_both_backends_keep_subpixel_wide_line_caps() raises:
    if skipped_for_lack_of_a_gpu("subpixel wide-line caps"):
        return
    var assets = Assets()
    var scene = Scene()
    var node = scene.add(Object3D())
    for index in range(3):
        var y = Float32(index - 1) * 0.4
        var shape = assets.geometries.add(
            line_segments_geometry(
                [Vector3(-0.8, y, 0), Vector3(0.8, y + 0.15, 0)]
            )
        )
        var paint = assets.materials.add(
            line_material(
                Color(240, 160, 90),
                LineWidth(pixels=Float32(index + 1) * 0.5),
            )
        )
        scene.add_wide_line(LineSegments2(shape, paint, node))
    scene.update()
    var camera = PerspectiveCamera(
        Angle(60, DEGREE), 1, Length(0.1, METER), Length(20, METER)
    )
    camera.place(Vector3(0, 0, 3), Vector3(0, 0, 0))
    var renderer = Renderer(32, 32, workers=3)
    renderer.background = BACKGROUND
    var frame = renderer.prepare_frame(scene, assets, camera)
    # Each of the three solid segments needs more than its two triangles.
    assert_true(len(frame.corners) > 3 * 6)
    var host = renderer.render(scene, assets, camera)
    var device = render_triangles(
        frame.whole_corners(), 32, 32, BACKGROUND, draws=frame.draws
    )
    assert_true(count_background(host, BACKGROUND) < 32 * 32)
    assert_equal(count_mismatches(host, device, tolerance=1), 0)


# --- screen-space widths: a matcap's chain, the alpha test's ramp and a
# wide line's edge. The toon fallback's edge is held by
# `test_both_backends_agree_on_the_fallback_toon_ramp` and by the
# prepared toon scene, under a sun, a bulb and a cone.


def _a_checker_matcap(mipmapped: Bool) raises -> Texture:
    """Return a 64 by 64 matcap of four-texel red and blue squares, with
    a chain or with one level."""
    var pixels = List[UInt8]()
    for y in range(64):
        for x in range(64):
            var red = (x // 4 + y // 4) % 2 == 0
            pixels.append(UInt8(255) if red else UInt8(30))
            pixels.append(40)
            pixels.append(UInt8(30) if red else UInt8(255))
            pixels.append(255)
    return Texture(64, 64, pixels^, CLAMP, BILINEAR, SRGB, mipmapped, IGNORED)


def test_both_backends_read_a_matcap_down_its_chain_alike() raises:
    # The lookup's own footprint picks the level, from the function both
    # backends call, so the two must read the same level at every pixel.
    if skipped_for_lack_of_a_gpu("both backends read a matcap's chain alike"):
        return
    var lighting = watching()
    var images = List[Framebuffer]()
    for mipmapped in [True, False]:
        var textures = TextureStore()
        var ball = textures.add(_a_checker_matcap(mipmapped))
        var corners = matcap_pair(ball)
        var target = RenderTarget(24, 18, BACKGROUND)
        rasterize_all(corners, target, SHADE_LIT, textures, lighting)
        var cpu = target.resolve()
        var renderer = GpuRenderer(24, 18)
        renderer.set_textures(textures)
        renderer.draw(corners, BACKGROUND, SHADE_LIT, lighting)
        var gpu = renderer.read_back()
        assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)
        images.append(gpu^)
    # And the chain was really read: one level gives a different image.
    assert_true(
        count_mismatches(images[0], images[1]) > 20, "the chain changed nothing"
    )


def _a_fading_map() raises -> Texture:
    """Return a four-texel map whose alpha rises from left to right, read
    as coverage and filtered."""
    var pixels: List[UInt8] = [
        255,
        200,
        120,
        0,
        255,
        200,
        120,
        80,
        255,
        200,
        120,
        170,
        255,
        200,
        120,
        255,
    ]
    return Texture(4, 1, pixels^, CLAMP, BILINEAR, SRGB, False, COVERAGE)


def test_both_backends_ramp_an_alpha_test_under_alpha_to_coverage() raises:
    # three.js's `smoothstep(alphaTest, alphaTest + fwidth(alpha), alpha)`.
    # Each backend measures the width on its own samples of the map at
    # the pixel and the two beside it, and the two must agree.
    if skipped_for_lack_of_a_gpu("both backends ramp an alpha test alike"):
        return
    var textures = TextureStore()
    var fade = textures.add(_a_fading_map())
    var state = RasterState(alpha_to_coverage=True)
    var corners = List[RasterVertex]()
    var base = overlapping_pair()
    var across: List[Float32] = [0, 1, 0, 0.1, 0.9, 0.5]
    var up: List[Float32] = [0, 0, 1, 0.2, 0.3, 0.9]
    for index in range(len(base)):
        var here = base[index]
        here.u = across[index]
        here.v = up[index]
        here.texture = fade
        here.alpha_test = 0.4
        here.state = state
        here.color.a = 0.6 + 0.08 * Float32(index % 3)
        corners.append(here)
    var points = List[RasterVertex]()
    for index in range(3):
        var dot = corner(
            6 + 10 * Float32(index), 24, 0.1, 1, Color(255, 255, 255)
        )
        dot.point_size = 5 + 2 * Float32(index)
        dot.kind = BASIC
        dot.texture = fade
        dot.alpha_test = 0.3 + 0.2 * Float32(index)
        dot.state = state
        points.append(dot)
    var target = RenderTarget(36, 30, BACKGROUND)
    rasterize_all(corners, target, SHADE_TEXTURE, textures)
    rasterize_points_all(points, target, SHADE_TEXTURE, textures)
    var cpu = target.resolve()
    var gpu = render_triangles(
        corners, 36, 30, BACKGROUND, SHADE_TEXTURE, textures, points=points
    )
    assert_true(count_background(cpu, BACKGROUND) < 36 * 30 - 100)
    assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)
    # The ramp was really taken: the same primitives without the
    # coverage keep a hard edge and their own alpha, and differ.
    var plain = List[RasterVertex]()
    for index in range(len(corners)):
        var here = corners[index]
        here.state = RasterState()
        plain.append(here)
    var hard = render_triangles(
        plain, 36, 30, BACKGROUND, SHADE_TEXTURE, textures
    )
    assert_true(count_mismatches(gpu, hard) > 20, "the ramp changed nothing")


def test_both_backends_ramp_a_covered_wide_line_alike() raises:
    # three.js's `LineMaterial` under alpha to coverage: the disc's ramp
    # on the square caps of a line in pixels, and the capsule's ramp on a
    # line in the world. Both backends read the ramp from one function
    # and the coverage from another.
    if skipped_for_lack_of_a_gpu("covered wide lines"):
        return
    var assets = Assets()
    var scene = Scene()
    var node = scene.add(Object3D())
    for index in range(4):
        var y = Float32(index) * 0.45 - 0.7
        var shape = assets.geometries.add(
            line_segments_geometry(
                [Vector3(-0.7, y, 0), Vector3(0.7, y + 0.2, -0.5)]
            )
        )
        var width = LineWidth(pixels=3 + 2 * Float32(index))
        if index % 2 == 1:
            width = LineWidth(world=Length(0.08 * Float32(index + 1), METER))
        var paint = line_material(
            Color(240, 160, 90), width, opacity=1.0 - 0.1 * Float32(index)
        )
        paint.alpha_to_coverage = True
        scene.add_wide_line(
            LineSegments2(shape, assets.materials.add(paint), node)
        )
    scene.update()
    var camera = PerspectiveCamera(
        Angle(60, DEGREE), 1, Length(0.1, METER), Length(20, METER)
    )
    camera.place(Vector3(0, 0, 3), Vector3(0, 0, 0))
    var renderer = Renderer(32, 32, workers=3)
    renderer.background = BACKGROUND
    var frame = renderer.prepare_frame(scene, assets, camera)
    # Each segment is a body and two square caps: eighteen corners.
    assert_equal(len(frame.corners), 4 * 18)
    var host = renderer.render(scene, assets, camera)
    var device = render_triangles(
        frame.whole_corners(), 32, 32, BACKGROUND, draws=frame.draws
    )
    assert_true(count_background(host, BACKGROUND) < 32 * 32 - 60)
    assert_equal(count_mismatches(host, device, tolerance=1), 0)


struct _ScalarMathKernels:
    """Keep device-only entries out of the host test discovery list."""

    @staticmethod
    def scalar_math_kernel(
        output: MutPointer[Float32, MutAnyOrigin],
        inputs: MutPointer[Float32, MutAnyOrigin],
        count: Int32,
    ):
        """Evaluate shared scalar trigonometry on device inputs."""
        from max.gpu import global_idx
        from math.arc_tangent import atan2_float32, atan_float32
        from math.sine import sin_float32

        var at = Int(global_idx.x)
        if at >= Int(count):
            return
        var x = inputs[unsafe_offset=at]
        output[unsafe_offset=3 * at] = sin_float32(x)
        output[unsafe_offset=3 * at + 1] = atan_float32(x)
        output[unsafe_offset=3 * at + 2] = atan2_float32(
            x, inputs[unsafe_offset=(at + 1) % Int(count)]
        )

    @staticmethod
    def norm_kernel[
        dtype: DType
    ](
        output: MutPointer[SIMD[dtype, 1], MutAnyOrigin],
        inputs: MutPointer[SIMD[dtype, 1], MutAnyOrigin],
        count: Int32,
    ):
        """Evaluate shared scalar norms on device inputs."""
        from max.gpu import global_idx

        var at = Int(global_idx.x)
        if at >= Int(count):
            return
        var values = norm_sample(inputs[unsafe_offset=at])
        for component in range(12):
            output[unsafe_offset=12 * at + component] = values[component]

    @staticmethod
    def matrix_inverse_kernel(
        output: MutPointer[Float32, MutAnyOrigin],
        inputs: MutPointer[Float32, MutAnyOrigin],
        count: Int32,
    ):
        """Evaluate shared matrix inverse paths on device inputs."""
        from max.gpu import global_idx

        var at = Int(global_idx.x)
        if at >= Int(count):
            return
        var values = matrix_inverse_sample(inputs[unsafe_offset=at])
        for component in range(3):
            output[unsafe_offset=3 * at + component] = values[component]

    @staticmethod
    def wide_inverse_kernel(
        output: MutPointer[Float32, MutAnyOrigin],
        inputs: MutPointer[Float32, MutAnyOrigin],
        count: Int32,
    ):
        """Invert 2 x 2 matrices through the wide path on the device."""
        from max.gpu import global_idx
        from math.matrix_inverse import _inverse_wide

        var at = Int(global_idx.x)
        if at >= Int(count):
            return
        var entries = Array[Float32, 4](fill=0)
        for index in range(4):
            entries[index] = inputs[unsafe_offset=4 * at + index]
        var inverse = _inverse_wide[2](entries)
        output[unsafe_offset=5 * at] = Float32(1) if inverse[0] else Float32(0)
        for index in range(4):
            output[unsafe_offset=5 * at + 1 + index] = inverse[1][index]

    @staticmethod
    def norm_consumers_kernel(
        output: MutPointer[Float32, MutAnyOrigin],
        inputs: MutPointer[Float32, MutAnyOrigin],
        count: Int32,
    ):
        """Evaluate range-safe shared render consumers on device inputs."""
        from max.gpu import global_idx

        var at = Int(global_idx.x)
        if at >= Int(count):
            return
        var sample = norm_consumer_sample(
            inputs[unsafe_offset=at * 2], inputs[unsafe_offset=at * 2 + 1]
        )
        for component in range(5):
            output[unsafe_offset=at * 5 + component] = sample[component]

    @staticmethod
    def rect_volume_kernel(
        output: MutPointer[Float32, MutAnyOrigin],
        inputs: MutPointer[Float32, MutAnyOrigin],
        count: Int32,
    ):
        """Evaluate exact rectangle degeneracy from device dimensions."""
        from max.gpu import global_idx
        from lights.ltc import ltc_evaluate_volume

        var at = Int(global_idx.x)
        if at >= Int(count):
            return
        var width = inputs[unsafe_offset=at * 2]
        var height = inputs[unsafe_offset=at * 2 + 1]
        output[unsafe_offset=at] = ltc_evaluate_volume(
            Vector3(0, 0, 0),
            Vector3(width, -height, 1),
            Vector3(-width, -height, 1),
            Vector3(-width, height, 1),
            Vector3(width, height, 1),
        )


def test_shared_scalar_math_handles_finite_range_and_ieee_edges() raises:
    from math.arc_tangent import atan2_float32, atan_float32
    from math.sine import sin_float32
    from std.math import isnan, nan

    if skipped_for_lack_of_a_gpu("shared scalar finite range and IEEE edges"):
        return
    var inputs: List[Float32] = [
        0,
        -0.0,
        1,
        -1,
        inf[DType.float32](),
        -inf[DType.float32](),
        inf[DType.float32](),
        nan[DType.float32](),
        8192,
        8192.0009765625,
        1e8,
        -1e9,
        1e10,
        1e15,
        -1e30,
        3e38,
    ]
    var context = DeviceContext()
    var device_inputs = context.enqueue_create_buffer[DType.float32](
        len(inputs)
    )
    var output = context.enqueue_create_buffer[DType.float32](3 * len(inputs))
    with device_inputs.map_to_host() as host:
        for at in range(len(inputs)):
            host[at] = inputs[at]
    context.enqueue_function[_ScalarMathKernels.scalar_math_kernel](
        output.unsafe_ptr(),
        device_inputs.unsafe_ptr(),
        Int32(len(inputs)),
        grid_dim=(1,),
        block_dim=(32,),
    )
    context.synchronize()
    with output.map_to_host() as host:
        for at in range(len(inputs)):
            var expected: Array[Float32, 3] = [
                sin_float32(inputs[at]),
                atan_float32(inputs[at]),
                atan2_float32(inputs[at], inputs[(at + 1) % len(inputs)]),
            ]
            for component in range(3):
                var actual = host[3 * at + component]
                if isnan(expected[component]):
                    assert_true(isnan(actual))
                else:
                    assert_equal(
                        bitcast[DType.uint32](actual),
                        bitcast[DType.uint32](expected[component]),
                    )


def test_shared_sine_large_angle_phase_neighbors_match_bits() raises:
    from math.sine import sin_float32
    from tests.test_sine import large_angle_phase_cases

    if skipped_for_lack_of_a_gpu("shared sine large-angle phase neighbors"):
        return
    var inputs = List[Float32]()
    for sample in large_angle_phase_cases():
        var angle = bitcast[DType.float32](UInt32(sample[0]))
        inputs.append(angle)
        inputs.append(-angle)
    var context = DeviceContext()
    var device_inputs = context.enqueue_create_buffer[DType.float32](
        len(inputs)
    )
    var output = context.enqueue_create_buffer[DType.float32](3 * len(inputs))
    with device_inputs.map_to_host() as host:
        for at in range(len(inputs)):
            host[at] = inputs[at]
    context.enqueue_function[_ScalarMathKernels.scalar_math_kernel](
        output.unsafe_ptr(),
        device_inputs.unsafe_ptr(),
        Int32(len(inputs)),
        grid_dim=((len(inputs) + 31) // 32,),
        block_dim=(32,),
    )
    context.synchronize()
    with output.map_to_host() as host:
        for at in range(len(inputs)):
            assert_equal(
                bitcast[DType.uint32](host[3 * at]),
                bitcast[DType.uint32](sin_float32(inputs[at])),
            )


def norm_sample[
    dtype: DType
](value: SIMD[dtype, 1]) -> Array[SIMD[dtype, 1], 12]:
    """Evaluate the shared norm helpers in either scalar precision."""
    from math.norm import (
        length2,
        length3,
        length4,
        normalized2,
        normalized3,
        normalized4,
    )

    var n2 = normalized2(value, -value)
    var n3 = normalized3(value, -value, value)
    var n4 = normalized4(value, -value, value, -value)
    var divisor = value if value != 0 else SIMD[dtype, 1](1)
    var result: Array[SIMD[dtype, 1], 12] = [
        n2[0],
        n2[1],
        n3[0],
        n3[1],
        n3[2],
        n4[0],
        n4[1],
        n4[2],
        n4[3],
        length2(value, value) / divisor,
        length3(value, value, value) / divisor,
        length4(value, value, value, value) / divisor,
    ]
    return result^


def check_norm_parity[
    dtype: DType
](inputs: List[SIMD[dtype, 1]], tolerance: Float64) raises:
    """Compare CPU and GPU helpers over finite extreme scales."""

    var context = DeviceContext()
    var device_inputs = context.enqueue_create_buffer[dtype](len(inputs))
    var output = context.enqueue_create_buffer[dtype](12 * len(inputs))
    with device_inputs.map_to_host() as host:
        for at in range(len(inputs)):
            host[at] = inputs[at]
    context.enqueue_function[_ScalarMathKernels.norm_kernel[dtype]](
        output.unsafe_ptr(),
        device_inputs.unsafe_ptr(),
        Int32(len(inputs)),
        grid_dim=(1,),
        block_dim=(32,),
    )
    context.synchronize()
    with output.map_to_host() as host:
        for at in range(len(inputs)):
            var expected = norm_sample(inputs[at])
            for component in range(12):
                assert_almost_equal(
                    host[12 * at + component],
                    expected[component],
                    atol=tolerance,
                )


def test_shared_norms_preserve_tiny_and_large_directions() raises:
    if skipped_for_lack_of_a_gpu("shared norms across scalar ranges"):
        return
    var f32: List[Float32] = [0, 1e-30, 1, 1e30]
    var f64: List[Float64] = [0, 1e-200, 1, 1e200]
    check_norm_parity(f32, 1e-6)
    # Metal has no Float64, so the Float64 kernel cannot even be built.
    comptime if default_accelerator().is_apple_gpu():
        print("SKIP (Apple GPU has no Float64): shared Float64 norms")
    else:
        check_norm_parity(f64, 1e-13)


def matrix_inverse_sample(value: Float32) -> Array[Float32, 3]:
    """Scale the inverses back to unit entries for CPU/GPU comparison."""
    from math.matrix_inverse import _inverse_wide
    from math.matrix3 import Matrix3
    from math.matrix4 import scaling

    var entries: Array[Float32, 4] = [0, value, value, 0]
    var inverse2 = _inverse_wide[2](entries)
    var inverse3 = Matrix3()
    inverse3.set(0, value, 0, value, 0, 0, 0, 0, value)
    inverse3.invert()
    var inverse4 = scaling(-value, value, value)
    inverse4.invert()
    var result: Array[Float32, 3] = [
        inverse2[1][1] * value,
        inverse3.elements[1] * value,
        inverse4.elements[0] * value,
    ]
    return result^


def test_shared_matrix_inverses_preserve_finite_extreme_scales() raises:
    if skipped_for_lack_of_a_gpu("shared matrix inverses across scales"):
        return
    # Apple GPUs have no Float64; their kernels invert in Float32 alone.
    from std.math import isfinite

    var inputs: List[Float32] = [0, 1e-30, 1, 1e30]
    var context = DeviceContext()
    var device_inputs = context.enqueue_create_buffer[DType.float32](
        len(inputs)
    )
    var output = context.enqueue_create_buffer[DType.float32](3 * len(inputs))
    with device_inputs.map_to_host() as host:
        for at in range(len(inputs)):
            host[at] = inputs[at]
    context.enqueue_function[_ScalarMathKernels.matrix_inverse_kernel](
        output.unsafe_ptr(),
        device_inputs.unsafe_ptr(),
        Int32(len(inputs)),
        grid_dim=(1,),
        block_dim=(32,),
    )
    context.synchronize()
    with output.map_to_host() as host:
        for at in range(len(inputs)):
            var expected = matrix_inverse_sample(inputs[at])
            for component in range(3):
                var actual = host[3 * at + component]
                var unit = Float32(0) if inputs[at] == 0 else (
                    Float32(-1) if component == 2 else Float32(1)
                )
                assert_true(isfinite(actual) and isfinite(expected[component]))
                assert_almost_equal(actual, unit, atol=1e-6)
                assert_almost_equal(actual, expected[component], atol=1e-6)


def test_wide_inverses_keep_extreme_exponents_on_the_device() raises:
    # An Apple GPU inverts these without Float64 and flushes subnormals.
    # 2 ** 127 needs a factor of 2 ** -127, and row scaling first would
    # flush the small second column of the mixed matrix.
    from math.matrix_inverse import _inverse_exact_cofactors

    if skipped_for_lack_of_a_gpu("wide inverses at exponent extremes"):
        return
    var top = Float32(1.7014118346046923e38)
    var inputs: List[Float32] = [
        top,
        0,
        0,
        1,
        1e30,
        1e30,
        1e-10,
        2e-10,
        1e30,
        0,
        0,
        1e-30,
    ]
    var count = len(inputs) // 4
    var context = DeviceContext()
    var device_inputs = context.enqueue_create_buffer[DType.float32](
        len(inputs)
    )
    var output = context.enqueue_create_buffer[DType.float32](5 * count)
    with device_inputs.map_to_host() as host:
        for at in range(len(inputs)):
            host[at] = inputs[at]
    context.enqueue_function[_ScalarMathKernels.wide_inverse_kernel](
        output.unsafe_ptr(),
        device_inputs.unsafe_ptr(),
        Int32(count),
        grid_dim=(1,),
        block_dim=(32,),
    )
    context.synchronize()
    with output.map_to_host() as host:
        for at in range(count):
            var entries = Array[Float32, 4](fill=0)
            for index in range(4):
                entries[index] = inputs[4 * at + index]
            var exact = _inverse_exact_cofactors[2](entries)
            assert_true(exact[0])
            assert_equal(host[5 * at], Float32(1), String(at))
            for index in range(4):
                var want = exact[1][index]
                var got = host[5 * at + 1 + index]
                # 2 ** -127 is subnormal; a flushing device may return 0.
                if abs(want) < Float32(1.1754943508222875e-38):
                    assert_true(abs(got) <= abs(want), String(at, index))
                else:
                    assert_true(
                        abs(got - want) <= abs(want) * Float32(1e-5),
                        String(at, " ", index, ": ", got, " against ", want),
                    )


def norm_consumer_sample(high: Float32, low: Float32) -> Array[Float32, 5]:
    """Evaluate mixed-exponent frames, light directions, and mip levels."""
    from lights.lighting import light_vector
    from render.rasterizer import tangent_frame, mip_level

    var frame = tangent_frame(
        Vector3(0, 0, 1),
        Vector3(high, 0, 0),
        Vector3(0, low, 0),
        Vector2(high, 0),
        Vector2(0, low),
    )
    var tiny = tangent_frame(
        Vector3(1, 0, 0),
        Vector3(high, 0, 0),
        Vector3(high, low, 0),
        Vector2(low, 0),
        Vector2(0, 0),
    )
    var light = light_vector(Vector3(high, high, 0), Vector3(-high, -high, 0))
    return [
        frame.tangent.x,
        frame.bitangent.y,
        tiny.tangent.z,
        light[0].x / light[2],
        mip_level(Vector2(high, high), Vector2(0, 0), 8, 8),
    ]


def test_shared_norm_consumers_preserve_extreme_product_directions() raises:
    from std.math import isfinite, ldexp

    if skipped_for_lack_of_a_gpu("shared norm consumers across product ranges"):
        return
    var inputs: List[Float32] = [
        1,
        1,
        1e-30,
        1e-30,
        1e30,
        1e30,
        ldexp(Float32(1), 120),
        ldexp(Float32(1), -40),
        ldexp(Float32(1), 120),
        ldexp(Float32(1), -120),
        3e38,
        bitcast[DType.float32](UInt32(1)),
    ]
    var count = len(inputs) // 2
    var context = DeviceContext()
    var device_inputs = context.enqueue_create_buffer[DType.float32](
        len(inputs)
    )
    var output = context.enqueue_create_buffer[DType.float32](5 * count)
    with device_inputs.map_to_host() as host:
        for at in range(len(inputs)):
            host[at] = inputs[at]
    context.enqueue_function[_ScalarMathKernels.norm_consumers_kernel](
        output.unsafe_ptr(),
        device_inputs.unsafe_ptr(),
        Int32(count),
        grid_dim=(1,),
        block_dim=(32,),
    )
    context.synchronize()
    with output.map_to_host() as host:
        for at in range(count):
            var cpu = norm_consumer_sample(inputs[at * 2], inputs[at * 2 + 1])
            var expected: Array[Float32, 4] = [1, 1, -1, 0.7071067811865475]
            for component in range(5):
                var actual = host[at * 5 + component]
                assert_true(isfinite(actual))
                assert_almost_equal(actual, cpu[component], atol=2e-5)
                if component < 4:
                    assert_almost_equal(actual, expected[component], atol=2e-6)


# --- rectangle volume lighting, three.js r186 ---------------------------------


def test_both_backends_keep_collapsed_rectangle_volume_lights_zero() raises:
    if skipped_for_lack_of_a_gpu("zero-area rectangle volume lights"):
        return
    from lights.ltc import ltc_evaluate_volume

    var inputs: List[Float32] = [0, 1, 1, 0, 0, 0, 1, 1, 1e-25, 1]
    var count = len(inputs) // 2
    var context = DeviceContext()
    var device_inputs = context.enqueue_create_buffer[DType.float32](
        len(inputs)
    )
    var output = context.enqueue_create_buffer[DType.float32](count)
    with device_inputs.map_to_host() as host:
        for at in range(len(inputs)):
            host[at] = inputs[at]
    context.enqueue_function[_ScalarMathKernels.rect_volume_kernel](
        output.unsafe_ptr(),
        device_inputs.unsafe_ptr(),
        Int32(count),
        grid_dim=(1,),
        block_dim=(32,),
    )
    context.synchronize()
    with output.map_to_host() as host:
        for at in range(count):
            var width = inputs[at * 2]
            var height = inputs[at * 2 + 1]
            var cpu = ltc_evaluate_volume(
                Vector3(0, 0, 0),
                Vector3(width, -height, 1),
                Vector3(-width, -height, 1),
                Vector3(-width, height, 1),
                Vector3(width, height, 1),
            )
            if at < 3:
                assert_equal(cpu, Float32(0))
                assert_equal(host[at], Float32(0))
            else:
                assert_true(cpu > 0 and host[at] > 0)
                assert_almost_equal(host[at], cpu, atol=2e-6)
                if at == 3:
                    assert_almost_equal(
                        host[at], Float32(0.5541262649761671), atol=2e-6
                    )


def test_both_backends_march_rectangle_volume_lights_alike() raises:
    # The camera frame must reach volume LTC on both paths. Exercise a
    # rectangle-only ray and a ray that also gathers point and spot lights.
    if skipped_for_lack_of_a_gpu("volume rays use rectangle lights"):
        return
    from tests.test_volume_rect_lighting import rect_volume_scene

    for mixed in [False, True]:
        var assets = Assets()
        var scene = rect_volume_scene(assets, mixed)
        var renderer = Renderer(24, 18)
        renderer.set_background(BACKGROUND)
        renderer.set_ltc_tables(load_ltc_tables())
        var camera = PerspectiveCamera(
            Angle(50, DEGREE),
            Float32(24) / Float32(18),
            Length(0.1, METER),
            Length(100, METER),
        )
        for eye in [Vector3(0.4, 0.3, 4), Vector3(3, 0.4, 2)]:
            camera.place(eye, Vector3(0, 0, 0))
            var cpu = renderer.render(scene, assets, camera)
            var frame = renderer.prepare_frame(scene, assets, camera)
            var device = GpuRenderer(24, 18)
            device.set_textures(assets.textures)
            device.draw(
                frame.whole_corners(),
                BACKGROUND,
                SHADE_TEXTURE,
                Lighting(
                    scene,
                    eye=camera_position(scene, camera),
                    up=camera_up(scene, camera),
                    back=camera_back(scene, camera),
                    ltc=load_ltc_tables(),
                ),
                lines=frame.segments,
                draws=frame.draws,
                points=frame.points,
                programs=frame.programs,
            )
            var gpu = device.read_back()
            assert_true(
                count_background(cpu, BACKGROUND) < 24 * 18 - 15,
                "the rectangle-lit volume drew nothing",
            )
            assert_equal(count_mismatches(cpu, gpu, tolerance=1), 0)


# --- opaque depth for volume scattering, issue #616 --------------------------


def test_both_backends_gate_mixed_volume_lights_at_opaque_depth() raises:
    if skipped_for_lack_of_a_gpu("volume scattering uses opaque scene depth"):
        return
    from tests.test_volume_rect_lighting import rect_volume_scene

    var assets = Assets()
    var scene = rect_volume_scene(assets, mixed=True)
    assets.materials.materials[0].set_volume_scene_depth(True)
    var wall = scene.add(Object3D())
    scene.add_mesh(
        Mesh(
            assets.geometries.add(plane(Length(8, METER), Length(8, METER))),
            assets.materials.add(Material(Color(0, 0, 0), kind=BASIC)),
            wall,
        )
    )
    var renderer = Renderer(15, 15)
    renderer.set_ltc_tables(load_ltc_tables())
    renderer.set_background(Color(0, 0, 0))
    var camera = PerspectiveCamera(
        Angle(50, DEGREE), 1, Length(0.1, METER), Length(20, METER)
    )
    var device = GpuRenderer(15, 15)
    device.set_textures(assets.textures)
    for mode in [STANDARD_DEPTH, REVERSED_DEPTH, LOGARITHMIC_DEPTH]:
        renderer.set_depth_mode(mode)
        for eye in [Vector3(0.2, 0.1, 4), Vector3(0.1, 0.1, 0.4)]:
            camera.place(eye, Vector3(0, 0, -1))
            for z in [Float32(2), Float32(0), Float32(-2)]:
                scene.node(wall).set_position(0, 0, z)
                scene.update()
                var cpu = renderer.render(scene, assets, camera)
                var frame = renderer.prepare_frame(scene, assets, camera)
                var captured = renderer.transmission_target(
                    scene, assets, camera
                )
                device.draw(
                    frame.whole_corners(),
                    Color(0, 0, 0),
                    SHADE_TEXTURE,
                    Lighting(
                        scene,
                        eye=camera_position(scene, camera),
                        up=camera_up(scene, camera),
                        back=camera_back(scene, camera),
                        ltc=load_ltc_tables(),
                    ),
                    draws=frame.draws,
                    programs=frame.programs,
                    depth_mode=mode,
                    transmission=captured,
                )
                assert_equal(
                    count_mismatches(cpu, device.read_back(), tolerance=1), 0
                )
    # No stale snapshot can affect the next draw after opt-out.
    assets.materials.materials[0].set_volume_scene_depth(False)
    var frame = renderer.prepare_frame(scene, assets, camera)
    device.draw(
        frame.whole_corners(),
        Color(0, 0, 0),
        SHADE_TEXTURE,
        Lighting(
            scene,
            eye=camera_position(scene, camera),
            up=camera_up(scene, camera),
            back=camera_back(scene, camera),
            ltc=load_ltc_tables(),
        ),
        draws=frame.draws,
        programs=frame.programs,
        depth_mode=renderer.depth_mode_for(camera),
    )
    assert_equal(
        count_mismatches(
            renderer.render(scene, assets, camera),
            device.read_back(),
            tolerance=1,
        ),
        0,
    )


def test_gpu_refuses_missing_or_wrong_sized_volume_scene_depth() raises:
    if skipped_for_lack_of_a_gpu(
        "volume depth is validated before a GPU launch"
    ):
        return
    from tests.test_volume_rect_lighting import rect_volume_scene

    var assets = Assets()
    var scene = rect_volume_scene(assets)
    assets.materials.materials[0].set_volume_scene_depth(True)
    var renderer = Renderer(15, 15)
    renderer.set_ltc_tables(load_ltc_tables())
    var camera = PerspectiveCamera(
        Angle(50, DEGREE), 1, Length(0.1, METER), Length(20, METER)
    )
    camera.place(Vector3(0, 0, 4), Vector3(0, 0, 0))
    var frame = renderer.prepare_frame(scene, assets, camera)
    var captured = renderer.transmission_target(scene, assets, camera)
    var device = GpuRenderer(15, 15)
    with assert_raises(contains="raster target size"):
        device.draw(frame.whole_corners(), Color(0, 0, 0), draws=frame.draws)
    assert_false(device.drawn)
    # A first scissored draw must validate before its full-target clear.
    # Otherwise a refused snapshot still launches an empty frame.
    with assert_raises(contains="raster target size"):
        device.draw(
            frame.whole_corners(),
            Color(0, 0, 0),
            draws=frame.draws,
            scissor=Rect(2, 2, 11, 11),
        )
    assert_false(device.drawn)
    _ = captured.volume_depth.pop()
    with assert_raises(contains="raster target size"):
        device.draw(
            frame.whole_corners(),
            Color(0, 0, 0),
            draws=frame.draws,
            transmission=captured,
        )
    assert_false(device.drawn)
    with assert_raises(contains="raster target size"):
        device.draw(
            frame.whole_corners(),
            Color(0, 0, 0),
            draws=frame.draws,
            transmission=captured,
            scissor=Rect(2, 2, 11, 11),
        )
    assert_false(device.drawn)


# --- exact integer node register transport ------------------------------------


@fieldwise_init
struct _IntegerDeviceSource[origin: Origin[mut=True]](_IntegerNodeSource):
    """Read the actual Float32 program buffer without changing payload bits."""

    var code: MutPointer[Float32, Self.origin]

    def word(self, at: Int) -> Float32:
        return self.code[unsafe_offset=at]

    def sample(self, slot: Int, u: Float32, v: Float32) -> FloatColor:
        return FloatColor(1, 1, 1, 1)

    def sample_level(
        self, slot: Int, u: Float32, v: Float32, level: Float32
    ) -> FloatColor:
        return FloatColor(1, 1, 1, 1)

    def fetch(self, slot: Int, x: Int, y: Int, level: Int) -> FloatColor:
        return FloatColor(1, 1, 1, 1)

    def size(self, slot: Int, level: Int) -> SIMD[DType.float32, 4]:
        return SIMD[DType.float32, 4](0)

    def shares(self, context: _IntegerNodeContext) -> SIMD[DType.float32, 4]:
        return SIMD[DType.float32, 4](1, 0, 0, 0)

    def frag_coord(
        self, context: _IntegerNodeContext
    ) -> SIMD[DType.float32, 4]:
        return SIMD[DType.float32, 4](0)

    def corner(self, context: _IntegerNodeContext) -> _IntegerNodeInputs:
        return _IntegerNodeInputs(
            0,
            0,
            Vector3(0, 0, 0),
            Vector3(0, 0, 0),
            Vector3(0, 0, 0),
            Vector3(0, 0, 0),
            False,
        )


struct _IntegerNodeKernels:
    """Keep the device-only bytecode entry out of host test discovery."""

    @staticmethod
    def run(
        output: MutPointer[UInt32, MutAnyOrigin],
        code: MutPointer[Float32, MutAnyOrigin],
        starts: MutPointer[Int32, MutAnyOrigin],
        roots: Int32,
        textured: Int32,
    ):
        from max.gpu import global_idx

        var root = Int(global_idx.x)
        if root >= Int(roots):
            return
        var source = _IntegerDeviceSource(code)
        var input = _IntegerNodeInputs(
            0,
            0,
            Vector3(0, 0, 0),
            Vector3(0, 0, 0),
            Vector3(0, 0, 0),
            Vector3(0, 0, 0),
            textured != 0,
        )
        var result = _integer_run_code(
            source,
            Int(starts[unsafe_offset=2 * root]),
            Int(starts[unsafe_offset=2 * root + 1]),
            input,
        )
        var bits = bitcast[DType.uint32, 4](result)
        for lane in range(4):
            output[unsafe_offset=4 * root + lane] = bits[lane]


def test_exact_integer_node_words_survive_cpu_and_gpu_registers() raises:
    # Expected answers are independent integer identities. They are never
    # stored as numeric Float32s. The words include signaling and quiet
    # NaNs, negative zero, and a subnormal when viewed as floats.
    if skipped_for_lack_of_a_gpu("exact integer node register words"):
        return
    comptime Words = SIMD[DType.uint32, 4]
    var g = NodeGraph()
    var roots = List[NodeRef]()
    var expected = List[Words]()
    var input = g.uniform_uint(
        "word_bits", Words(0xFFFFFFFF, 0x80000000, 0x7F800001, 1)
    )
    roots.append(input)
    expected.append(Words(0xFFFFFFFF, 0x80000000, 0x7F800001, 1))
    roots.append(g.add(input, g.uint(1)))
    expected.append(Words(0, 0x80000001, 0x7F800002, 2))
    roots.append(g.mul(input, g.uint(2)))
    expected.append(Words(0xFFFFFFFE, 0, 0xFF000002, 2))
    var divisors = g.uvec4(2, 3, 0, 1)
    roots.append(g.div(input, divisors))
    expected.append(Words(0x7FFFFFFF, 0x2AAAAAAA, 0, 1))
    roots.append(g.mod(input, divisors))
    expected.append(Words(1, 2, 0, 0))
    roots.append(g.swizzle(input, "wzyx"))
    expected.append(Words(1, 0x7F800001, 0x80000000, 0xFFFFFFFF))
    roots.append(
        g.join(
            [
                g.swizzle(input, "y"),
                g.swizzle(input, "zw"),
                g.swizzle(input, "x"),
            ]
        )
    )
    expected.append(Words(0x80000000, 0x7F800001, 1, 0xFFFFFFFF))
    roots.append(g.select(g.vec4(1, 0, 1, 0), input, g.uint(16777217)))
    expected.append(Words(0xFFFFFFFF, 16777217, 0x7F800001, 16777217))
    roots.append(g.to_uint(g.uint_to_int(input)))
    expected.append(Words(0xFFFFFFFF, 0x80000000, 0x7F800001, 1))
    roots.append(g.div(g.int32(-7), g.int32(2)))
    expected.append(Words(0xFFFFFFFD, 0, 0, 0))
    roots.append(g.shift_right(g.int32(-2147483648), g.uint(1)))
    expected.append(Words(0xC0000000, 0, 0, 0))
    roots.append(g.to_uint(g.vec4(-1.75, 16777216, 4294967040.0, 0.5)))
    expected.append(Words(0, 16777216, 0xFFFFFF00, 0))
    roots.append(g.to_uint(g.uint_to_float(input)))
    expected.append(Words(0, 0x80000000, 0x7F800000, 1))
    roots.append(g.bit_xor(input, g.uint(0xFFFFFFFF)))
    expected.append(Words(0, 0x7FFFFFFF, 0x807FFFFE, 0xFFFFFFFE))
    roots.append(g.to_uint(g.less_than(input, g.uint(0xFFFFFFFF))))
    expected.append(Words(0, 1, 1, 1))
    roots.append(g.shift_left(g.uint(1), g.uint(32)))
    expected.append(Words(0))
    var starts = List[Int]()
    var program = g.compile_roots(roots, starts)
    # Update after compilation, as a renderer does between frames.
    program.set_uniform_uint(
        "word_bits", Words(0xFFFFFFFF, 0x80000000, 0x7F800001, 1)
    )
    var context = DeviceContext()
    var device_code = context.enqueue_create_buffer[DType.float32](
        len(program.code)
    )
    var device_starts = context.enqueue_create_buffer[DType.int32](len(starts))
    var output = context.enqueue_create_buffer[DType.uint32](4 * len(roots))
    with device_code.map_to_host() as host:
        for at in range(len(program.code)):
            host[at] = program.code[at]
    with device_starts.map_to_host() as host:
        for at in range(len(starts)):
            host[at] = Int32(starts[at])
    context.enqueue_function[_IntegerNodeKernels.run](
        output.unsafe_ptr(),
        device_code.unsafe_ptr(),
        device_starts.unsafe_ptr(),
        Int32(len(roots)),
        Int32(0),
        grid_dim=((len(roots) + 31) // 32,),
        block_dim=(32,),
    )
    context.synchronize()
    var attributes = _IntegerNodeInputs(
        0,
        0,
        Vector3(0, 0, 0),
        Vector3(0, 0, 0),
        Vector3(0, 0, 0),
        Vector3(0, 0, 0),
        False,
    )
    with output.map_to_host() as host:
        for root in range(len(roots)):
            var cpu = bitcast[DType.uint32, 4](
                _integer_run_code(
                    _IntegerProgramSource(Pointer(to=program)),
                    starts[2 * root],
                    starts[2 * root + 1],
                    attributes,
                )
            )
            for lane in range(4):
                assert_equal(cpu[lane], expected[root][lane])
                assert_equal(host[4 * root + lane], expected[root][lane])


def test_gpu_rejects_nonfinite_explicit_gradients_before_sampling() raises:
    """Keep invalid runtime gradients out of both texture samplers."""
    from materials.nodes import FRAGMENT_NODE
    from std.math import isfinite, nan

    if skipped_for_lack_of_a_gpu("nonfinite explicit texture gradients"):
        return
    var graph = NodeGraph()
    var uv = graph.uniform("uv", Vector2(0.5, 0.5))
    var dx = graph.uniform("dx", Vector2(0, 0))
    var dy = graph.uniform("dy", Vector2(0, 0))
    var sampled = graph.texture_grad(TextureId(0), uv, dx, dy)
    graph.set_output(FRAGMENT_NODE, sampled)
    var program = graph.compile()
    var starts: List[Int32] = [
        Int32(program.code[FRAGMENT_NODE.value * 2]),
        Int32(program.code[FRAGMENT_NODE.value * 2 + 1]),
    ]
    var context = DeviceContext()
    var code = context.enqueue_create_buffer[DType.float32](len(program.code))
    var offsets = context.enqueue_create_buffer[DType.int32](2)
    var output = context.enqueue_create_buffer[DType.uint32](4)
    with offsets.map_to_host() as host:
        host[0] = starts[0]
        host[1] = starts[1]
    # The finite value is the control: it shows that texture reads are on.
    # Without them, the node returns 1 before it checks its gradients.
    var values: List[Float32] = [
        Float32(0.25),
        nan[DType.float32](),
        inf[DType.float32](),
        -inf[DType.float32](),
    ]
    var none = Vector3(0, 0, 0)
    var inputs = _IntegerNodeInputs(0, 0, none, none, none, none, True)
    for component in range(3):
        for value in values:
            program.set_uniform("uv", Vector2(0.5, 0.5))
            program.set_uniform("dx", Vector2(0, 0))
            program.set_uniform("dy", Vector2(0, 0))
            var name = "uv" if component == 0 else (
                "dx" if component == 1 else "dy"
            )
            program.set_uniform(name, Vector2(value, 0.5))
            with code.map_to_host() as host:
                for at in range(len(program.code)):
                    host[at] = program.code[at]
            context.enqueue_function[_IntegerNodeKernels.run](
                output.unsafe_ptr(),
                code.unsafe_ptr(),
                offsets.unsafe_ptr(),
                Int32(1),
                Int32(1),
                grid_dim=(1,),
                block_dim=(1,),
            )
            context.synchronize()
            var source = _IntegerProgramSource(Pointer(to=program))
            var cpu = _integer_run_code(
                source, Int(starts[0]), Int(starts[1]), inputs
            )
            # Both samplers read opaque white, which is 1.0 in every lane.
            var expected = UInt32(0x3F800000) if isfinite(value) else UInt32(0)
            with output.map_to_host() as host:
                for lane in range(4):
                    assert_equal(bitcast[DType.uint32](cpu[lane]), expected)
                    assert_equal(host[lane], expected)
