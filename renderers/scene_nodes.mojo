# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Node programs for a scene's background and its environment, from
three.js's `scene.backgroundNode` and `scene.environmentNode`, in
`src/renderers/common/Background.js` and
`src/nodes/lighting/EnvironmentNode.js`.

**A background node colors each pixel behind the scene.** Set
`Scene.background_node` to a program that has a `COLOR_NODE`. It is drawn in
the place of `Scene.background`. three.js draws it on a unit sphere around
the camera, seen from inside, so the program reads the sphere here too:

- `position_world` is the direction that the pixel looks in, of unit length,
  three.js's `positionWorldDirection` and `normalWorldGeometry`.
- `normal_world` points the other way, at the camera, as three.js turns
  `normalWorld` on a back face.
- `background_direction` is the direction after `Scene.background_rotation`,
  where a three.js texture node with no coordinate of its own reads.
- `screen_uv`, `frag_coord`, `time`, `camera_position` and the derivatives
  are the pixel's and the frame's.

The color is multiplied by `Scene.background_intensity`. A cube in the
program is read at `Scene.background_blurriness`, as three.js's
`pmremTexture` is. Alpha is one, and fog and lights do not change it. The
host runs the program and gives both rasterizers the same picture; see
`Renderer.backdrop`.

**An environment node is drawn into a cube.** `EnvironmentNode.update` runs
a program once for each texel of a cube, prefilters the cube, and makes it
the scene's environment. three.js does the same with a texture node. It runs
any other node at each fragment instead. So a program here is a function of
a direction and of time, `position_world` and `normal_world` are both that
direction, and a rough surface reads the program blurred. A program that
reads where the surface is, such as a box projection, has no place to read.
"""

from core.assets import Assets
from core.scene import Scene
from materials.node_opcodes import (
    AT_RIGHT,
    AT_UP,
    COLOR_NODE,
    CORNER_A,
    CORNER_B,
    NodeContext,
)
from materials.node_program import NODE_VEC3, NodeProgram
from materials.node_program_id import NodeProgramId
from materials.node_vm import NodeInputs, NodeSource, run_nodes
from materials.nodes import NodeGraph, NodeRef
from math.matrix4 import Matrix4
from math.vector2 import Vector2
from math.vector3 import Vector3
from render.cube_texture import (
    FACE_COUNT,
    Basis3,
    CubeTexture,
    env_rotation,
    equirect_uv,
    face_direction,
)
from render.cube_texture_store import NO_CUBE_TEXTURE, CubeTextureId
from render.framebuffer import (
    Framebuffer,
    FloatColor,
    SrgbBytes,
    append_float_rgb,
)
from render.pmrem import PMREM_MIN_SIZE, pmrem_from_cube
from render.rasterizer import SHADE_TEXTURE, check_program_maps
from render.screen_coord import pixel_frag_coord, screen_size_coord
from render.tasks import TaskGroup
from render.texture import BILINEAR, CLAMP, IGNORED, Texture, float_texture
from renderers.renderer_prepare import (
    _BackdropRays,
    _brightened,
    _raise_band_errors,
    _set_backdrop,
)
from std.math import min
from units.si import Duration, SECOND

# The attribute that `background_direction` reads. Its value is made here,
# and no geometry holds it.
comptime BACKGROUND_DIRECTION = "backgroundDirection"
# How many texels a side a face of an environment node's cube is, the size
# of the sharpest copy of a three.js PMREM.
comptime ENVIRONMENT_NODE_SIZE = 256
# How many texels a side a face is where a bake reads a background node.
comptime BACKGROUND_NODE_SIZE = 64


def background_direction(mut graph: NodeGraph) raises -> NodeRef:
    """Return the direction a background node looks in, a unit `vec3`,
    turned by `Scene.background_rotation`: where three.js reads a texture
    node that has no coordinate of its own, such as `cubeTexture(map)`.

    A program of a surface that reads it gets zeros.

    Args:
        graph: The graph to add the node to.

    Returns:
        The node.

    Raises:
        Error: If the graph's attributes have no room for three floats.
    """
    return graph.attribute(
        String(BACKGROUND_DIRECTION),
        NODE_VEC3,
        SIMD[DType.float32, 4](0, 0, 0, 0),
    )


def require_color_program(assets: Assets, program: NodeProgramId) raises:
    """Refuse a program that cannot color a background or an environment.

    Nothing. The call returns when the program can run.

    Args:
        assets: Where the program and its textures live.
        program: The program.

    Raises:
        Error: If the program or a texture it reads is not in the assets, a
            texture uniform names none, or the program has no `COLOR_NODE`.
    """
    if program.value < 0 or program.value >= assets.programs.count():
        raise Error("A scene names a node program that is not there")
    if not assets.programs.get(program).has(COLOR_NODE):
        raise Error(
            "A background or environment node program needs a COLOR_NODE"
        )
    check_program_maps(
        program,
        SHADE_TEXTURE,
        assets.textures,
        assets.cube_textures,
        assets.programs,
        assets.data_3d_textures,
        assets.data_array_textures,
    )


struct _DirectionNodes[
    program_origin: Origin[mut=False], assets_origin: Origin[mut=False]
](NodeSource):
    """The `NodeSource` of a program that colors a direction. The three
    corners are the pixel, the pixel to its right and the pixel above it, so
    a derivative reads its neighbors exactly."""

    var program: Pointer[NodeProgram, Self.program_origin]
    var assets: Pointer[Assets, Self.assets_origin]
    # The picture's size in pixels.
    var width: Int
    var height: Int
    # How blurred a cube is read.
    var blur: Float32
    # One where `normal_world` is the direction, and minus one where it is
    # turned back to the camera.
    var side: Float32
    # The attribute floats with `background_direction` at zero, and where it
    # goes, or minus one for a program that does not read it.
    var custom: SIMD[DType.float32, 8]
    var turned_at: Int
    # The pixel, and the directions at it, to its right and above it, each
    # as it is and as `background_direction` gives it.
    var x: Int
    var y: Int
    var ways: Array[Vector3, 3]
    var turned: Array[Vector3, 3]

    def __init__(
        out self,
        program: Pointer[NodeProgram, Self.program_origin],
        assets: Pointer[Assets, Self.assets_origin],
        width: Int,
        height: Int,
        blur: Float32,
        side: Float32,
    ):
        """Borrow a program and the assets it reads, at no pixel yet."""
        self.program = program
        self.assets = assets
        self.width = width
        self.height = height
        self.blur = blur
        self.side = side
        self.custom = program[].attribute_defaults
        self.turned_at = -1
        for index in range(len(program[].attribute_names)):
            if program[].attribute_names[index] == BACKGROUND_DIRECTION:
                self.turned_at = program[].attribute_offsets[index]
        self.x = 0
        self.y = 0
        self.ways = Array[Vector3, 3](fill=Vector3(0, 0, 0))
        self.turned = Array[Vector3, 3](fill=Vector3(0, 0, 0))

    def look(mut self, x: Int, y: Int, ways: Array[Vector3, 3], spin: Basis3):
        """Move to a pixel that looks along `ways`, `spin` still to come."""
        self.x = x
        self.y = y
        for index in range(3):  # pragma: no branch
            var way = ways[index]
            way.normalize()
            self.ways[index] = way
            self.turned[index] = spin.turn(way)

    def seen(self) -> FloatColor:
        """Return the program's color at the pixel, opaque."""
        var made = run_nodes(self, COLOR_NODE, self._inputs(0))
        return FloatColor(made[0], made[1], made[2], 1)

    def _inputs(self, index: Int) -> NodeInputs:
        """Return what the program reads at the pixel or a neighbor."""
        var way = self.ways[index]
        # The coordinate of three.js's `SphereGeometry`.
        var place = equirect_uv(way)
        var custom = self.custom
        if self.turned_at >= 0:
            custom[self.turned_at] = self.turned[index].x
            custom[self.turned_at + 1] = self.turned[index].y
            custom[self.turned_at + 2] = self.turned[index].z
        return NodeInputs(
            1 - place.x,
            place.y,
            way,
            way * self.side,
            Vector3(1, 1, 1),
            Vector3(0, 0, 0),
            True,
            custom,
        )

    def word(self, at: Int) -> Float32:
        """Return one float of the program."""
        return self.program[].code[at]

    def sample(self, slot: Int, u: Float32, v: Float32) -> FloatColor:
        """Return a texture read at its full size, as a texture background
        is."""
        return self.assets[].textures.textures[slot].sample(u, v)

    def sample_level(
        self, slot: Int, u: Float32, v: Float32, level: Float32
    ) -> FloatColor:
        """Return a texture read at a mip level."""
        return self.assets[].textures.textures[slot].sample_level(u, v, level)

    def sample_grad(
        self, slot: Int, u: Float32, v: Float32, dx: Vector2, dy: Vector2
    ) -> FloatColor:
        """Return a texture read with its own gradients."""
        return self.assets[].textures.textures[slot]._sample_grad(u, v, dx, dy)

    def sample_cube(self, slot: Int, direction: Vector3) -> FloatColor:
        """Return a cube read in a direction, blurred as the background."""
        ref cube = self.assets[].cube_textures.textures[slot]
        if self.blur > 0:
            return cube.sample_rough(direction, self.blur)
        return cube.sample(direction)

    def sample_3d(self, slot: Int, at: Vector3) -> FloatColor:
        """Return a 3D texture read."""
        return (
            self.assets[]
            .data_3d_textures.textures[slot]
            .sample(at.x, at.y, at.z)
        )

    def sample_array(self, slot: Int, at: Vector3) -> FloatColor:
        """Return an array texture read."""
        return (
            self.assets[]
            .data_array_textures.textures[slot]
            .sample(at.x, at.y, at.z)
        )

    def fetch(self, slot: Int, x: Int, y: Int, level: Int) -> FloatColor:
        """Return a texel by its column and row."""
        return self.assets[].textures.textures[slot].fetch(x, y, level)

    def size(self, slot: Int, level: Int) -> SIMD[DType.float32, 4]:
        """Return a texture level's size."""
        return self.assets[].textures.textures[slot].fetch_size(level)

    def shares(self, context: NodeContext) -> SIMD[DType.float32, 4]:
        """Return all the weight on the corner that is the sample."""
        return SIMD[DType.float32, 4](
            Float32(0) if context == AT_RIGHT
            or context == AT_UP else Float32(1),
            Float32(1) if context == AT_RIGHT else Float32(0),
            Float32(1) if context == AT_UP else Float32(0),
            0,
        )

    def frag_coord(self, context: NodeContext) -> SIMD[DType.float32, 4]:
        """Return where the pixel is, at the far plane."""
        return pixel_frag_coord(self.x, self.y, self.height, 1, context)

    def screen_size(self) -> SIMD[DType.float32, 4]:
        """Return the picture's size in pixels."""
        return screen_size_coord(self.width, self.height)

    def seen_from_behind(self) -> Bool:
        """Return True: the sphere is seen from inside."""
        return True

    def flip_sided(self) -> Bool:
        """Return True: three.js draws the sphere with `BackSide`."""
        return True

    def corner(self, context: NodeContext) -> NodeInputs:
        """Return the pixel, the one to its right or the one above it."""
        return self._inputs(
            0 if context == CORNER_A else (1 if context == CORNER_B else 2)
        )


def _paint_rows(
    mut image: Framebuffer,
    rays: _BackdropRays,
    program: NodeProgram,
    assets: Assets,
    bytes: SrgbBytes,
    first: Int,
    past: Int,
) raises:
    """Paint the rows `first` up to `past` of a background node.

    Raises:
        Error: If the picture has fewer pixels than the view.
    """
    var source = _DirectionNodes(
        Pointer(to=program),
        Pointer(to=assets),
        rays.width,
        rays.height,
        rays.blur,
        -1,
    )
    for y in range(first, past):  # pragma: no branch
        for x in range(rays.width):  # pragma: no branch
            if not rays.kept.contains_pixel(
                x, y, rays.height
            ) or not rays.viewport.contains_pixel(x, y, rays.height):
                continue
            source.look(
                x,
                y,
                [
                    rays.direction(x, y),
                    rays.direction(x + 1, y),
                    rays.direction(x, y - 1),
                ],
                rays.spin,
            )
            _set_backdrop(
                image, x, y, _brightened(source.seen(), rays.shown), bytes
            )


__async def _paint_band(
    image: MutPointer[Framebuffer, MutAnyOrigin],
    rays: Pointer[_BackdropRays, ImmAnyOrigin],
    program: Pointer[NodeProgram, ImmAnyOrigin],
    assets: Pointer[Assets, ImmAnyOrigin],
    bytes: Pointer[SrgbBytes, ImmAnyOrigin],
    errors: MutPointer[String, MutAnyOrigin],
    band: Int,
    first: Int,
    past: Int,
):
    """`_paint_rows` as a task, one band of rows; a task cannot raise, so an
    error is written into the band's slot."""
    try:
        _paint_rows(image[], rays[], program[], assets[], bytes[], first, past)
    except e:
        errors[unsafe_offset=band] = String(e)


def paint_background_node(
    mut image: Framebuffer,
    rays: _BackdropRays,
    program: NodeProgram,
    assets: Assets,
    bytes: SrgbBytes,
    workers: Int,
) raises:
    """Paint a background node over the pixels that a view keeps.

    Args:
        image: The picture, of the size `rays` has.
        rays: The way each pixel looks, and how the background is shown.
        program: The program, checked by `require_color_program`, with the
            frame's time and view in it.
        assets: Where the program's textures live.
        bytes: The table each pixel is encoded through.
        workers: How many bands of rows to paint at once, one or more.

    Raises:
        Error: If `image` has fewer pixels than the view.
    """
    var bands = min(workers, rays.height)
    var errors = List[String](length=bands, fill=String(""))
    var group = TaskGroup()
    for band in range(bands):  # pragma: no branch
        group.create_task(
            _paint_band(
                Pointer(to=image)
                .unsafe_mut_cast[True]()
                .unsafe_origin_cast[MutAnyOrigin](),
                Pointer(to=rays).unsafe_origin_cast[ImmAnyOrigin](),
                Pointer(to=program).unsafe_origin_cast[ImmAnyOrigin](),
                Pointer(to=assets).unsafe_origin_cast[ImmAnyOrigin](),
                Pointer(to=bytes).unsafe_origin_cast[ImmAnyOrigin](),
                errors.unsafe_ptr().unsafe_origin_cast[MutAnyOrigin](),
                band,
                band * rays.height // bands,
                (band + 1) * rays.height // bands,
            )
        )
    group.wait()
    _raise_band_errors(errors)


def _node_cube(
    program: NodeProgram,
    assets: Assets,
    size: Int,
    blur: Float32,
    side: Float32,
    spin: Basis3,
    shown: Float32,
) raises -> CubeTexture:
    """Return a program run in the direction of each texel of a cube.

    Raises:
        Error: If the size is not one or more.
    """
    if size < 1:
        raise Error("A node's cube needs a face one or more texels wide")
    var source = _DirectionNodes(
        Pointer(to=program), Pointer(to=assets), size, size, blur, side
    )
    var faces = List[Texture](capacity=FACE_COUNT)
    for face in range(FACE_COUNT):  # pragma: no branch
        var data = List[Float32](capacity=size * size * 4)
        for y in range(size):  # pragma: no branch
            for x in range(size):  # pragma: no branch
                source.look(
                    x,
                    y,
                    [
                        face_direction(face, x, y, size),
                        face_direction(face, x + 1, y, size),
                        face_direction(face, x, y - 1, size),
                    ],
                    spin,
                )
                append_float_rgb(data, _brightened(source.seen(), shown))
                data.append(1)
        faces.append(
            float_texture(size, size, data^, CLAMP, BILINEAR, False, IGNORED)
        )
    return CubeTexture(faces^)


def background_node_cube(
    scene: Scene,
    assets: Assets,
    size: Int = BACKGROUND_NODE_SIZE,
    time: Duration = Duration(0.0, SECOND),
) raises -> CubeTexture:
    """Return a scene's background node seen in every direction, turned,
    blurred and brightened as the scene asks, in linear light. A light probe
    bake reads the sky from it.

    Args:
        scene: The scene, with a `background_node`.
        assets: Where the program and its textures live.
        size: How many texels a side each face is.
        time: What the program's `time` is.

    Returns:
        Six float faces with no mip chain and no PMREM.

    Raises:
        Error: If the size is not one or more, `Scene.validate_environment`
            refuses the scene or `require_color_program` the program.
    """
    scene.validate_environment()
    require_color_program(assets, scene.background_node)
    var program = assets.programs.get(scene.background_node).copy()
    program.set_frame(time, Matrix4())
    return _node_cube(
        program,
        assets,
        size,
        scene.background_blurriness,
        -1,
        env_rotation(scene.background_rotation),
        scene.background_intensity,
    )


struct EnvironmentNode(ImplicitlyCopyable):
    """An environment that a node program draws, three.js's
    `scene.environmentNode`. See the module.

    Call `update` before the first frame, and again before a frame that the
    program changes in.
    """

    # The program, with a `COLOR_NODE`.
    var program: NodeProgramId
    # How many texels a side a face is, and the least size of the sharpest
    # copy in the PMREM; see `render.pmrem.pmrem_from_cube`.
    var size: Int
    var minimum: Int
    # The cube in the assets, or `NO_CUBE_TEXTURE` before the first update.
    var cube: CubeTextureId

    def __init__(
        out self,
        program: NodeProgramId,
        size: Int = ENVIRONMENT_NODE_SIZE,
        minimum: Int = PMREM_MIN_SIZE,
    ):
        """Name the program of an environment, not drawn yet.

        Args:
            program: The program.
            size: How many texels a side each face of the cube is.
            minimum: The least size of the PMREM's sharpest copy, at least
                sixteen. A small one is quicker to make.
        """
        self.program = program
        self.size = size
        self.minimum = minimum
        self.cube = NO_CUBE_TEXTURE

    def update(
        mut self,
        mut scene: Scene,
        mut assets: Assets,
        time: Duration = Duration(0.0, SECOND),
    ) raises:
        """Draw the program into the cube, prefilter it, and make it the
        scene's environment. `Scene.environment_rotation` and
        `environment_intensity` then act on it as on any other.

        The first call adds the cube to the assets. A later one replaces it,
        so an animated environment keeps one cube.

        Args:
            scene: The scene whose `environment` is set.
            assets: Where the program is, and where the cube goes.
            time: What the program's `time` is.

        Raises:
            Error: If the size is not one or more, `require_color_program`
                refuses the program, or `pmrem_from_cube` the minimum.
        """
        require_color_program(assets, self.program)
        var program = assets.programs.get(self.program).copy()
        program.set_frame(time, Matrix4())
        var made = pmrem_from_cube(
            _node_cube(program, assets, self.size, 0, 1, Basis3(), 1),
            self.minimum,
        )
        if self.cube == NO_CUBE_TEXTURE:
            self.cube = assets.cube_textures.add(made^)
        else:
            assets.cube_textures.textures[self.cube.value] = made^
        scene.environment = self.cube
