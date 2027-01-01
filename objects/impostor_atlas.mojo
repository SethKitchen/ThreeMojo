# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""The views of an object baked into atlases, which impostors draw in its
place: three.js r188's `ImpostorAtlas`.

`bake_impostor` draws the object from `azimuths` directions around its y
axis for each of `elevations` elevations. It writes two atlases:

- The albedo: the diffuse color of the materials, unlit, with the coverage
  of each view in its alpha.
- The normal: the shading normal in the object's space, from zero to one.

Each view is multisampled. The texels around the outlines take the nearest
colors, so the mipmaps do not blend the background into the edges. The
atlas has a material that shows them, lit as the object is. It is a
`STANDARD` material with a roughness of one. The albedo is its color, the
normal atlas is its normal, and the coverage is its alpha.

**Order.** three.js bakes an atlas when a renderer first draws it. This
renderer does not change the assets it draws, so bake before a frame. After
a change of the object, bake it again with `ImpostorAtlas.bake`: the ids of
the textures, of the program and of the materials stay the same.

**Not ported.** three.js's `outputs` add atlases of other nodes. Here there
are the two. The materials' output and fragment nodes do not run, as they do
not reach three.js's `diffuseColor`.
"""

from core.assets import Assets
from core.object3d import NodeId, Object3D
from core.scene import Scene
from core.buffer_geometry import POSITION
from core.geometry_store import GeometryId
from materials.impostor_nodes import (
    IMPOSTOR_LINEAR,
    ImpostorBlend,
    impostor_normal,
    impostor_sample,
)
from materials.material import (
    BASIC,
    DOUBLE_SIDE,
    OPAQUE,
    STANDARD,
    Material,
    MaterialId,
)
from materials.node_program import NodeProgram
from materials.node_program_id import NO_NODES, NodeProgramId
from materials.nodes import (
    COLOR_NODE,
    FRAGMENT_NODE,
    NORMAL_NODE,
    OPACITY_NODE,
    OUTPUT_NODE,
    NodeGraph,
)
from math.matrix4 import Matrix4
from math.vector3 import Vector3
from objects.impostor_layout import ImpostorLayout
from objects.mesh import Mesh
from render.framebuffer import Color
from render.srgb import linear_to_srgb
from render.target import (
    FLOAT_TARGET,
    OUTPUT_COLOR,
    OUTPUT_NORMAL,
    RenderTarget,
    sample_grid,
)
from render.texture import CLAMP, IGNORED, LINEAR, SRGB, Texture
from render.texture_store import NO_TEXTURE, TextureId
from renderers.renderer import Renderer
from std.math import inf
from units.si import RADIAN, Angle

# A texel with less coverage than this is empty, and takes the colors of the
# covered texels at the first of these distances that has any.
comptime EMPTY_COVERAGE = Float32(0.02)
comptime _REACHES = 4


struct ImpostorOptions(ImplicitlyCopyable):
    """How an object is baked. The defaults are three.js's."""

    # How many views there are around the y axis: `azimuths`.
    var azimuths: Int
    # How many rows there are, from the horizon to `max_elevation`.
    var elevations: Int
    var max_elevation: Angle
    # The width of a view in texels. Its height follows the object's shape.
    var tile_width: Int
    # The samples of each texel: one, or a square a `RenderTarget` takes.
    var samples: Int
    # The alpha test of the material.
    var alpha_test: Float32
    # How the material blends the views nearest to the camera.
    var blend: ImpostorBlend

    def __init__(out self):
        """Take three.js's defaults: eight views in each of three rows, up
        to 0.8 radians, 128 texels wide, with four samples."""
        self.azimuths = 8
        self.elevations = 3
        self.max_elevation = Angle(0.8, RADIAN)
        self.tile_width = 128
        self.samples = 4
        self.alpha_test = 0.5
        self.blend = IMPOSTOR_LINEAR


struct ImpostorAtlas(Copyable, Movable):
    """The baked views of an object, and the materials that show them."""

    # The object: the node its meshes hang from.
    var object: NodeId
    # What the last bake used. A change shows after the next one.
    var options: ImpostorOptions
    # The grid and the size of the views.
    var layout: ImpostorLayout
    # The two atlases.
    var albedo: TextureId
    var normal: TextureId
    # The program of the materials.
    var program: NodeProgramId
    # The material of the cards, and the one of the cards that only cast a
    # shadow. A material of your own can take its place.
    var material: MaterialId
    var shadow_material: MaterialId

    def __init__(
        out self,
        scene: Scene,
        mut assets: Assets,
        object: NodeId,
        options: ImpostorOptions = ImpostorOptions(),
    ) raises:
        """Bake an object, three.js's `new ImpostorAtlas(object)` and its
        first `bake`.

        The meshes under the node are drawn, in the node's own space. A
        mesh on a node that is not visible is left out. A skinned mesh is
        drawn at rest, and an instanced mesh as one instance, as in
        three.js.

        Args:
            scene: The scene the object is in, updated.
            assets: What the object names. The atlases, the program and the
                two materials are added.
            object: The node.
            options: How to bake it.

        Raises:
            Error: If there is no mesh under the node, `ImpostorLayout`
                refuses the options, the samples are not a square that a
                `RenderTarget` takes, or the node's transform has no
                inverse.
        """
        self.object = object
        self.options = options
        var parts = _parts(scene, object)
        self.layout = _layout(parts, assets, options)
        var maps = _bake(parts, assets, self.layout, options.samples)
        self.normal = assets.textures.add(maps.pop())
        self.albedo = assets.textures.add(maps.pop())
        self.program = assets.programs.add(
            _program(self.layout, self.albedo, self.normal, options.blend)
        )
        var paint = Material(
            Color(255, 255, 255), kind=STANDARD, roughness=1, metalness=0
        )
        paint.alpha_test = options.alpha_test
        paint.alpha_to_coverage = True
        paint.nodes = self.program
        paint.shadow_side = DOUBLE_SIDE
        self.material = assets.materials.add(paint)
        paint.color_write = False
        paint.depth_write = False
        self.shadow_material = assets.materials.add(paint)

    def bake(mut self, scene: Scene, mut assets: Assets) raises:
        """Bake the object again, after a change of it or of `options`,
        three.js's `bake` with `needsUpdate`.

        The atlases and the program are replaced at their ids. Make the
        program of a material of your own again. Turn each impostor again
        with `Impostor.face`.

        Args:
            scene: The scene the object is in, updated.
            assets: The assets of the first bake.

        Raises:
            Error: As the constructor raises. The atlas is then as it was.
        """
        var parts = _parts(scene, self.object)
        var layout = _layout(parts, assets, self.options)
        var maps = _bake(parts, assets, layout, self.options.samples)
        assets.programs.get(self.program) = _program(
            layout, self.albedo, self.normal, self.options.blend
        )
        assets.textures.textures[self.normal.value] = maps.pop()
        assets.textures.textures[self.albedo.value] = maps.pop()
        for id in [self.material, self.shadow_material]:  # pragma: no branch
            assets.materials.materials[
                id.value
            ].alpha_test = self.options.alpha_test
        self.layout = layout^


@fieldwise_init
struct _Part(Copyable, Movable):
    """One mesh of the object, in the object's space."""

    var geometry: GeometryId
    # One, or the list the geometry's groups pick from.
    var materials: List[MaterialId]
    var many: Bool
    var matrix: Matrix4


def _parts(scene: Scene, object: NodeId) raises -> List[_Part]:
    """Return the meshes under a node, as three.js's bake finds them.

    Raises:
        Error: If the node is not in the scene, or its transform has no
            inverse.
    """
    var inverse = scene.world_matrix(object)
    inverse.invert()
    var parts = List[_Part]()
    for node in scene.traverse(object):  # pragma: no branch
        if not scene.get(node).visible:
            continue
        var matrix = inverse * scene.world_matrix(node)
        for mesh in scene.meshes:
            if mesh.node == node:
                var many = mesh.is_multi_material()
                var worn: List[MaterialId] = [mesh.material]
                if many:
                    worn = mesh.materials.copy()
                parts.append(_Part(mesh.geometry, worn^, many, matrix))
        for mesh in scene.skinned_meshes:
            if mesh.node == node:
                parts.append(
                    _Part(mesh.geometry, [mesh.material], False, matrix)
                )
        for mesh in scene.instanced_meshes:
            if mesh.node == node:
                parts.append(
                    _Part(mesh.geometry, [mesh.material], False, matrix)
                )
    return parts^


def _layout(
    parts: List[_Part], assets: Assets, options: ImpostorOptions
) raises -> ImpostorLayout:
    """Lay out the views of the parts.

    Raises:
        Error: If `ImpostorLayout` refuses them.
    """
    var points = List[Vector3]()
    for part in parts:
        ref positions = assets.geometries.get(part.geometry).attribute_view(
            String(POSITION)
        )
        for index in range(positions.count()):
            points.append(
                part.matrix.transform_point(
                    Vector3(
                        positions.component(index, 0),
                        positions.component(index, 1),
                        positions.component(index, 2),
                    )
                )
            )
    return ImpostorLayout(
        points,
        options.azimuths,
        options.elevations,
        options.max_elevation,
        options.tile_width,
    )


def _solid(material: Material, mut assets: Assets) raises -> Material:
    """Return a material as the bake draws it: opaque, with no fog and no
    node that replaces the lit color."""
    var out = material
    out.blending = OPAQUE
    out.transparent = False
    out.transmission = 0
    out.transmission_map = NO_TEXTURE
    out.thickness_map = NO_TEXTURE
    out.alpha_to_coverage = False
    out.depth_test = True
    out.depth_write = True
    out.color_write = True
    out.fog = False
    if material.nodes != NO_NODES:
        var program = assets.programs.get(material.nodes).copy()
        program.clear_output(OUTPUT_NODE)
        program.clear_output(FRAGMENT_NODE)
        out.nodes = assets.programs.add(program^)
    return out


def _unlit(material: Material) raises -> Material:
    """Return the diffuse color of a material and nothing else."""
    var out = Material(Color(255, 255, 255), kind=BASIC)
    out.color = material.color
    out.map = material.map
    out.side = material.side
    out.opacity = material.opacity
    out.vertex_colors = material.vertex_colors
    out.alpha_map = material.alpha_map
    out.alpha_test = material.alpha_test
    out.alpha_hash = material.alpha_hash
    out.wireframe = material.wireframe
    out.nodes = material.nodes
    out.displacement_map = material.displacement_map
    out.displacement_scale = material.displacement_scale
    out.displacement_bias = material.displacement_bias
    out.fog = False
    return out


def _bake(
    parts: List[_Part],
    mut assets: Assets,
    layout: ImpostorLayout,
    samples: Int,
) raises -> List[Texture]:
    """Return the albedo and the normal atlas of the parts.

    Raises:
        Error: If the samples are not a square a `RenderTarget` takes, or
            the renderer refuses a part.
    """
    var grid = sample_grid(samples)
    if grid * grid != max(samples, 1):
        raise Error("An impostor's samples must be 0, 1, 4 or 16")
    var materials = assets.materials.count()
    var programs = assets.programs.count()
    # The object twice: with its materials, for the normals, and unlit.
    var shaded = Scene()
    var flat = Scene()
    for part in parts:  # pragma: no branch
        var solid = List[MaterialId]()
        var plain = List[MaterialId]()
        for id in part.materials:  # pragma: no branch
            var own = assets.materials.get(id)
            var bare = _solid(own, assets)
            solid.append(assets.materials.add(bare))
            plain.append(assets.materials.add(_unlit(bare)))
        var node = Object3D()
        node.matrix_auto_update = False
        node.matrix = part.matrix
        var place = shaded.add(Object3D(copy=node))
        _ = flat.add(node^)
        if part.many:
            shaded.add_mesh(
                Mesh(part.geometry, solid, place, frustum_culled=False)
            )
            flat.add_mesh(
                Mesh(part.geometry, plain, place, frustum_culled=False)
            )
        else:
            shaded.add_mesh(
                Mesh(part.geometry, solid[0], place, frustum_culled=False)
            )
            flat.add_mesh(
                Mesh(part.geometry, plain[0], place, frustum_culled=False)
            )
    shaded.update()
    flat.update()
    var width = layout.tile_width * layout.azimuths
    var height = layout.tile_height * layout.rows()
    var colors = List[Vector3](length=width * height, fill=Vector3(0, 0, 0))
    var normals = colors.copy()
    var coverage = List[Float32](length=width * height, fill=0)
    var renderer = Renderer(layout.tile_width * grid, layout.tile_height * grid)
    renderer.background = Color(0, 0, 0, 0)
    for tile in range(layout.azimuths * layout.rows()):  # pragma: no branch
        var view = tile % layout.azimuths
        var row = tile // layout.azimuths
        var camera = layout.camera(row, view)
        var target = RenderTarget(
            renderer.width, renderer.height, Color(0, 0, 0, 0), FLOAT_TARGET
        )
        renderer.render_into(target, flat, assets, camera)
        var facing = RenderTarget(
            renderer.width,
            renderer.height,
            Color(0, 0, 0, 0),
            FLOAT_TARGET,
            [OUTPUT_COLOR, OUTPUT_NORMAL],
        )
        renderer.render_into(facing, shaded, assets, camera)
        # The normals are in the camera's space, whose turn is the view
        # matrix's. The object's space is its transpose away.
        var turn = camera.view_matrix()
        turn.transpose()
        for slot in range(len(target.depth)):  # pragma: no branch
            if target.depth[slot] == inf[DType.float32]():
                continue
            var x = view * layout.tile_width + slot % target.width // grid
            var y = row * layout.tile_height + slot // target.width // grid
            var at = y * width + x
            var light = target.straight_at(slot)
            colors[at] = colors[at] + Vector3(light.r, light.g, light.b)
            normals[at] = (
                normals[at]
                + turn.transform_direction(facing.normals[slot]) * 0.5
                + Vector3(0.5, 0.5, 0.5)
            )
            coverage[at] += 1 / Float32(grid * grid)
    while assets.materials.count() > materials:
        _ = assets.materials.materials.pop()
    while assets.programs.count() > programs:
        _ = assets.programs.programs.pop()
    # The sums, over the samples that a mesh covers.
    for at in range(len(coverage)):  # pragma: no branch
        var weight = 1 / max(coverage[at] * Float32(grid * grid), 1)
        colors[at] = colors[at] * weight
        normals[at] = normals[at] * weight
    fill_empty_texels(colors, coverage, width, layout)
    fill_empty_texels(normals, coverage, width, layout)
    var pixels = List[UInt8](capacity=width * height * 4)
    var facings = List[UInt8](capacity=width * height * 4)
    for at in range(len(coverage)):  # pragma: no branch
        var color = colors[at]
        var normal = normals[at]
        for channel in [color.x, color.y, color.z]:  # pragma: no branch
            pixels.append(_byte(linear_to_srgb(channel)))
        for channel in [normal.x, normal.y, normal.z]:  # pragma: no branch
            facings.append(_byte(channel))
        pixels.append(_byte(coverage[at]))
        facings.append(255)
    var out = List[Texture]()
    out.append(Texture(width, height, pixels^, CLAMP, color_space=SRGB))
    out.append(
        Texture(
            width,
            height,
            facings^,
            CLAMP,
            color_space=LINEAR,
            alpha=IGNORED,
        )
    )
    for index in range(2):  # pragma: no branch
        # The views are stored from the top, as three.js reads a render
        # target.
        out[index].flip_y = False
        out[index].anisotropy = 4
    return out^


def _byte(value: Float32) -> UInt8:
    """Return a share from zero to one as a byte."""
    return UInt8(Int(min(max(value, Float32(0)), Float32(1)) * 255 + 0.5))


def fill_empty_texels(
    mut values: List[Vector3],
    coverage: List[Float32],
    width: Int,
    layout: ImpostorLayout,
) raises:
    """Give each empty texel of an atlas the mean of the nearest covered
    texels of its own view, as three.js's bake does.

    The texels at one distance are the eight around it, that many texels
    away along x and y. The distances are 1, 2, 4 and 8, and the first with
    a covered texel is taken. A texel with none becomes zero.

    Args:
        values: The atlas. Only its empty texels change.
        coverage: The coverage of each texel. Less than `EMPTY_COVERAGE` is
            empty.
        width: The width of the atlas, in texels.
        layout: The layout of the views, which stay apart.

    Raises:
        Error: If a list does not hold a texel for each of the views'.
    """
    var texels = (
        layout.tile_width * layout.azimuths * layout.tile_height * layout.rows()
    )
    if len(values) != texels or len(coverage) != texels:
        raise Error("An atlas holds one value for each texel of its views")
    for at in range(texels):  # pragma: no branch
        if coverage[at] >= EMPTY_COVERAGE:
            continue
        var x = at % width
        var y = at // width
        var left = x // layout.tile_width * layout.tile_width
        var above = y // layout.tile_height * layout.tile_height
        var sum = Vector3(0, 0, 0)
        var weight = Float32(0)
        for step in range(_REACHES * 9):  # pragma: no branch
            if step % 9 == 0 and weight > 0:
                break
            var reach = 1 << (step // 9)
            var side = x + (step % 3 - 1) * reach
            var down = y + (step % 9 // 3 - 1) * reach
            side = min(max(side, left), left + layout.tile_width - 1)
            down = min(max(down, above), above + layout.tile_height - 1)
            var near = down * width + side
            if coverage[near] >= EMPTY_COVERAGE:
                sum = sum + values[near]
                weight += 1
        values[at] = sum / max(weight, 1)


def _program(
    layout: ImpostorLayout,
    albedo: TextureId,
    normal: TextureId,
    blend: ImpostorBlend,
) raises -> NodeProgram:
    """Return the program of three.js's default material.

    Raises:
        Error: If the blend is none of the named ones.
    """
    var graph = NodeGraph()
    var color = impostor_sample(graph, layout, albedo, albedo, blend)
    graph.set_output(COLOR_NODE, graph.swizzle(color, "xyz"))
    graph.set_output(OPACITY_NODE, graph.swizzle(color, "w"))
    var facing = impostor_sample(graph, layout, albedo, normal, blend)
    graph.set_output(NORMAL_NODE, impostor_normal(graph, facing))
    return graph.compile()
