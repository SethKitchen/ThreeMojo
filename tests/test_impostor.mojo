# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Tests for impostors: three.js r188's `ImpostorAtlas`, `Impostor` and
`ImpostorUtils`.

`assets/impostor/three.json` holds three.js's numbers for the layout, the
cameras of the bake, the cards and the blends.
`assets/impostor/three_impostor.mjs` writes it.
"""

from std.math import inf, pi
from std.pathlib import Path
from std.testing import (
    TestSuite,
    assert_almost_equal,
    assert_equal,
    assert_false,
    assert_raises,
    assert_true,
)

from cameras.orthographic_camera import OrthographicCamera
from cameras.perspective_camera import PerspectiveCamera
from core.assets import Assets
from core.buffer_attribute import BufferAttribute
from core.buffer_geometry import BufferGeometry
from core.object3d import NodeId, Object3D
from core.scene import Scene
from geometries.box import box
from geometries.plane import plane
from lights.light import Light, ambient_light, directional_light
from loaders.json import JsonDocument, parse_json
from materials.impostor_nodes import (
    IMPOSTOR_DITHER,
    IMPOSTOR_LINEAR,
    IMPOSTOR_TILE,
    ImpostorBlend,
    ImpostorViews,
    impostor_blend_linear,
    impostor_blend_row,
    impostor_dither_row,
)
from materials.material import (
    STANDARD,
    Material,
    MaterialId,
)
from materials.node_vm import NodeInputs, ProgramSource, run_nodes
from materials.nodes import (
    COLOR_NODE,
    FRAGMENT_NODE,
    OUTPUT_NODE,
    NodeGraph,
    NodeProgram,
)
from math.matrix4 import Matrix4
from math.vector3 import Vector3
from objects.impostor import Impostor, ImpostorView, view_of
from objects.impostor_atlas import (
    ImpostorAtlas,
    ImpostorOptions,
    fill_empty_texels,
)
from objects.impostor_layout import ImpostorLayout
from objects.instanced_mesh import InstancedMesh
from objects.mesh import Mesh
from objects.skeleton import Bone, Skeleton
from objects.skinned_mesh import SkinnedMesh
from render.framebuffer import Color, Framebuffer
from renderers.renderer import Renderer
from units.si import DEGREE, METER, RADIAN, Angle, Length


def _m(value: Float32) -> Length:
    """Return a length in meters."""
    return Length(value, METER)


def _reference() raises -> JsonDocument:
    """Return three.js's numbers."""
    return parse_json(Path("assets/impostor/three.json").read_text())


def _items(doc: JsonDocument, at: Int) raises -> List[Int]:
    """Return the entries of an array."""
    var out = List[Int]()
    for index in range(doc.length(at)):
        out.append(doc.at(at, index))
    return out^


def _near(doc: JsonDocument, at: Int, key: String, value: Float32) raises:
    """Assert that a number is three.js's."""
    assert_almost_equal(
        value, Float32(doc.number(doc.get(at, key))), key, atol=2e-5
    )


def _near(doc: JsonDocument, at: Int, values: List[Float32]) raises:
    """Assert that a list of numbers is three.js's."""
    var items = _items(doc, at)
    assert_equal(len(items), len(values))
    for index in range(len(values)):
        assert_almost_equal(
            values[index], Float32(doc.number(items[index])), atol=2e-5
        )


def _list(v: Vector3) -> List[Float32]:
    """Return the components of a vector."""
    return [v.x, v.y, v.z]


def _paint(
    mut assets: Assets, color: Color = Color(255, 255, 255)
) raises -> MaterialId:
    """Return a new rough material."""
    return assets.materials.add(Material(color, kind=STANDARD, roughness=1))


def _tree(mut scene: Scene, mut assets: Assets) raises -> NodeId:
    """Add the object of the fixture, a trunk, a crown and a hidden box,
    and return its node."""
    var root = Object3D()
    root.set_position(5, 0, -3)
    root.set_rotation_from_axis_angle(Vector3(0, 1, 0), Angle(0.5, RADIAN))
    root.set_scale(2, 2, 2)
    var place = scene.add(root^)
    var trunk = Object3D()
    trunk.set_position(0, 1, 0)
    var crown = Object3D()
    crown.set_position(0.25, 2.5, 0)
    var hidden = Object3D()
    hidden.visible = False
    var brown = _paint(assets, Color(120, 70, 30))
    var green = _paint(assets, Color(40, 200, 60))
    scene.add_mesh(
        Mesh(
            assets.geometries.add(box(_m(0.4), _m(2), _m(0.4))),
            brown,
            scene.attach(trunk^, place),
        )
    )
    scene.add_mesh(
        Mesh(
            assets.geometries.add(box(_m(2), _m(1.5), _m(1))),
            green,
            scene.attach(crown^, place),
        )
    )
    scene.add_mesh(
        Mesh(
            assets.geometries.add(box(_m(9), _m(9), _m(9))),
            brown,
            scene.attach(hidden^, place),
        )
    )
    scene.update()
    return place


def _options(azimuths: Int, elevations: Int, tile: Int) -> ImpostorOptions:
    """Return the options of a bake with one sample for each texel."""
    var options = ImpostorOptions()
    options.azimuths = azimuths
    options.elevations = elevations
    options.tile_width = tile
    options.samples = 1
    return options


def _check_layout(key: String, layout: ImpostorLayout) raises:
    """Assert that a layout and its cameras are three.js's."""
    var doc = _reference()
    var want = doc.get(doc.root(), key)
    _near(doc, doc.get(want, "center"), _list(layout.center))
    _near(doc, want, "halfWidth", layout.half_width.value)
    _near(doc, want, "radius", layout.radius().value)
    _near(
        doc,
        doc.get(want, "tileSize"),
        [Float32(layout.tile_width), Float32(layout.tile_height)],
    )
    var halves = List[Float32]()
    var anchors = List[Float32]()
    var elevations = List[Float32]()
    for row in range(layout.rows()):
        halves.append(layout.half_heights[row].value)
        anchors.append(layout.anchor(row).value)
        elevations.append(layout.elevations[row].to(RADIAN))
    _near(doc, doc.get(want, "halfHeights"), halves)
    _near(doc, doc.get(want, "anchors"), anchors)
    _near(doc, doc.get(want, "elevations"), elevations)
    var views = _items(doc, doc.get(want, "views"))
    assert_equal(len(views), layout.azimuths * layout.rows())
    for index in range(len(views)):
        var camera = layout.camera(
            index // layout.azimuths, index % layout.azimuths
        )
        _near(doc, doc.get(views[index], "position"), _list(camera.position))
        var matrix = camera.view_matrix()
        var projection = camera.projection_matrix()
        var turned = List[Float32]()
        var flattened = List[Float32]()
        for entry in range(16):
            turned.append(matrix.elements[entry])
            flattened.append(projection.elements[entry])
        _near(doc, doc.get(views[index], "matrix"), turned)
        _near(doc, doc.get(views[index], "projection"), flattened)


def _check_card(doc: JsonDocument, want: Int, layout: ImpostorLayout) raises:
    """Assert that a card is three.js's."""
    var at = _items(doc, doc.get(want, "toCamera"))
    var card = layout.card(
        Vector3(
            Float32(doc.number(at[0])),
            Float32(doc.number(at[1])),
            Float32(doc.number(at[2])),
        ),
        doc.boolean(doc.get(want, "perspective")),
    )
    _near(doc, doc.get(want, "forward"), _list(card.forward))
    _near(doc, want, "view", card.view)
    _near(doc, want, "blend", card.blend)
    _near(doc, want, "row", card.row)
    _near(doc, want, "bottom", card.bottom)
    _near(doc, want, "top", card.top)
    var corners = _items(doc, doc.get(want, "corners"))
    for corner in range(4):
        _near(doc, corners[corner], _list(card.corners[corner]))


def test_the_layout_and_the_cards_are_three_js_s() raises:
    var scene = Scene()
    var assets = Assets()
    var tree = _tree(scene, assets)
    var options = _options(5, 3, 32)
    options.max_elevation = Angle(0.9, RADIAN)
    var atlas = ImpostorAtlas(scene, assets, tree, options)
    _check_layout("rows", atlas.layout)
    var doc = _reference()
    for card in _items(doc, doc.get(doc.root(), "cards")):
        _check_card(doc, card, atlas.layout)
    # One row is the horizon.
    var low = ImpostorAtlas(scene, assets, tree, _options(4, 1, 48))
    _check_layout("horizon", low.layout)
    _check_card(doc, doc.get(doc.root(), "flatCard"), low.layout)
    # The bake leaves only what it returns: two atlases for each, and two
    # materials and a program.
    assert_equal(assets.textures.count(), 4)
    assert_equal(assets.materials.count(), 2 + 4)
    assert_equal(assets.programs.count(), 2)
    ref albedo = assets.textures.get(atlas.albedo)
    assert_equal(albedo.width, 5 * 32)
    assert_equal(albedo.height, 3 * 56)


def _run(
    program: NodeProgram, blend: Float32, row: Float32
) raises -> List[Float32]:
    """Return what a program's fragment node gives on a card."""
    var custom = SIMD[DType.float32, 8](0, blend, row, 0, 0, 0, 0, 0)
    var none = Vector3(0, 0, 0)
    var place = NodeInputs(0, 0, none, none, none, none, False, custom)
    var out = run_nodes(
        ProgramSource(Pointer(to=program), place), FRAGMENT_NODE, place
    )
    return [out[0], out[1], out[2], out[3]]


def test_the_blends_are_three_js_s() raises:
    var doc = _reference()
    var g = NodeGraph()
    var lower = ImpostorViews(
        g.vec4(1, 0, 0, 1), g.vec4(0, 1, 0, 1), g.float(1), g.float(0.5)
    )
    var upper = ImpostorViews(
        g.vec4(0, 0, 1, 1), g.vec4(1, 1, 0, 1), g.float(0.25), g.float(1)
    )
    g.set_output(FRAGMENT_NODE, impostor_blend_linear(g, lower, upper))
    _near(
        doc,
        doc.get(doc.root(), "linear"),
        _run(g.compile(), 0.25, 1.4),
    )
    g.set_output(FRAGMENT_NODE, impostor_blend_row(g, lower))
    _near(doc, doc.get(doc.root(), "dither"), _run(g.compile(), 0.25, 1.4))


def test_the_dither_picks_three_js_s_rows() raises:
    var graph = NodeGraph()
    var row = graph.sub(impostor_dither_row(graph), graph.float(1))
    graph.set_output(FRAGMENT_NODE, graph.join([row, row, row, graph.float(1)]))
    var assets = Assets()
    var paint = Material(Color(255, 255, 255))
    paint.nodes = assets.programs.add(graph.compile())
    var sheet = plane(_m(20), _m(20))
    var tiles = List[Float32]()
    for _ in range(4):
        tiles.extend([0, 0, 1.4])
    sheet.set_attribute(String(IMPOSTOR_TILE), BufferAttribute(tiles^, 3))
    var scene = Scene()
    scene.add_mesh(
        Mesh(
            assets.geometries.add(sheet^),
            assets.materials.add(paint),
            scene.add(Object3D()),
        )
    )
    scene.update()
    var image = Renderer(16, 16).render(scene, assets, _camera(5))
    var doc = _reference()
    var rows = _items(doc, doc.get(doc.root(), "ditherRows"))
    for index in range(len(rows)):
        var shown = image.get_pixel(index % 16, index // 16)
        assert_equal(Int(shown.r) > 0, doc.number(rows[index]) == 2)


def test_empty_texels_take_the_nearest_colors_of_their_view() raises:
    # Two views of one row, 20 by 20 texels.
    var points: List[Vector3] = [Vector3(-1, -1, 0), Vector3(1, 1, 0)]
    var layout = ImpostorLayout(points, 2, 1, Angle(0.0, RADIAN), 20)
    assert_equal(layout.tile_height, 20)
    var values = List[Vector3](length=800, fill=Vector3(9, 9, 9))
    var coverage = List[Float32](length=800, fill=0)
    # Two covered texels in the first view.
    for at in [5 * 40 + 5, 5 * 40 + 7]:
        coverage[at] = 1
    values[5 * 40 + 5] = Vector3(1, 0, 0)
    values[5 * 40 + 7] = Vector3(0, 1, 0)
    # A texel of low coverage is empty too.
    coverage[30 * 0 + 0] = 0.01
    fill_empty_texels(values, coverage, 40, layout)
    assert_true(values[5 * 40 + 5] == Vector3(1, 0, 0))
    # One texel away from both, two away from one, and eight away.
    assert_true(values[4 * 40 + 6] == Vector3(0.5, 0.5, 0))
    assert_true(values[5 * 40 + 3] == Vector3(1, 0, 0))
    assert_true(values[13 * 40 + 13] == Vector3(1, 0, 0))
    # Nothing near, and nothing from the view beside it.
    assert_true(values[19 * 40 + 19] == Vector3(0, 0, 0))
    assert_true(values[5 * 40 + 20] == Vector3(0, 0, 0))
    with assert_raises(contains="one value for each texel"):
        fill_empty_texels(values, [Float32(1)], 40, layout)
    var short = List[Vector3](length=799, fill=Vector3(0, 0, 0))
    with assert_raises(contains="one value for each texel"):
        fill_empty_texels(short, coverage, 40, layout)


def _camera(distance: Float32) raises -> PerspectiveCamera:
    """Return a camera up the z axis."""
    var camera = PerspectiveCamera(Angle(30.0, DEGREE), 1, _m(0.1), _m(1000))
    camera.place(Vector3(0, 0, distance), Vector3(0, 0, 0))
    return camera^


def _sun(mut scene: Scene, position: Vector3) raises -> Light:
    """Return a sun that shines from a place toward the origin."""
    var node = Object3D()
    node.set_position(position.x, position.y, position.z)
    return directional_light(Color(255, 255, 255), scene.add(node^), 2.5)


comptime SIZE = 48


struct _Stage(Movable):
    """The tree and its impostor on one node, in the light of a sun."""

    var scene: Scene
    var assets: Assets
    var tree: NodeId
    var stand: NodeId
    var atlas: ImpostorAtlas
    var impostor: Impostor

    def __init__(out self, options: ImpostorOptions) raises:
        """Bake the tree and hang the card on a node like the tree's."""
        self.scene = Scene()
        self.assets = Assets()
        self.tree = _tree(self.scene, self.assets)
        self.atlas = ImpostorAtlas(self.scene, self.assets, self.tree, options)
        var stand = self.scene.get(self.tree)
        self.stand = self.scene.add(stand^)
        self.impostor = Impostor(
            self.scene, self.assets, self.atlas, self.stand
        )
        self.scene.add_light(ambient_light(Color(60, 60, 60)))
        var sun = _sun(self.scene, Vector3(2, 3, 1))
        self.scene.add_light(sun)
        self.scene.update()

    def draw(
        mut self, view: PerspectiveCamera, card: Bool
    ) raises -> Framebuffer:
        """Return an image of the tree or of its impostor."""
        for id in self.scene.traverse(self.tree):
            var node = self.scene.get(id)
            node.layers.disable_all()
            if not card:
                node.layers.enable(0)
            self.scene.set(id, node^)
        var stand = self.scene.get(self.stand)
        stand.visible = card
        self.scene.set(self.stand, stand^)
        self.scene.update()
        self.impostor.face(
            self.scene, self.assets, self.atlas, view_of(view, self.scene)
        )
        var renderer = Renderer(SIZE, SIZE)
        renderer.background = Color(0, 0, 0)
        return renderer.render(self.scene, self.assets, view)


def _difference(a: Framebuffer, b: Framebuffer) raises -> Float32:
    """Return the mean difference of two images, over the pixels that either
    shows, in bytes."""
    var sum = Float32(0)
    var seen = 0
    for index in range(SIZE * SIZE):
        var p = a.get_pixel(index % SIZE, index // SIZE)
        var q = b.get_pixel(index % SIZE, index // SIZE)
        var most = 0
        for pair in [(p.r, q.r), (p.g, q.g), (p.b, q.b)]:
            most = max(most, abs(Int(pair[0]) - Int(pair[1])))
        if Int(p.r) + Int(p.g) + Int(q.r) + Int(q.g) > 0:
            seen += 1
        sum += Float32(most)
    assert_true(seen > 200)
    return sum / Float32(seen)


def test_an_impostor_looks_like_its_object() raises:
    var options = _options(8, 3, 64)
    options.samples = 4
    var stage = _Stage(options)
    var world = stage.scene.world_matrix(stage.stand)
    var middle = stage.atlas.layout.center
    var view = _camera(60)
    view.fov = Angle(10.0, DEGREE)
    # From where the bake looked, only the texels of the edges differ. From
    # between four views, the four outlines blend.
    var spots = [Vector3(0, 0, 30), Vector3(15, 14, 21)]
    var limits: List[Float32] = [3, 40]
    for index in range(2):
        view.place(
            world.transform_point(middle + spots[index]),
            world.transform_point(middle),
        )
        var real = stage.draw(view, False)
        var card = stage.draw(view, True)
        var off = _difference(real, card)
        assert_true(off < limits[index], "off by " + String(off))
    # The other blend shows the same object.
    stage.atlas.options.blend = IMPOSTOR_DITHER
    var linear = stage.draw(view, True)
    stage.atlas.bake(stage.scene, stage.assets)
    var dithered = stage.draw(view, True)
    var off = _difference(linear, dithered)
    assert_true(off > 0 and off < 40, "off by " + String(off))


def test_another_bake_shows_the_change() raises:
    var stage = _Stage(_options(4, 1, 32))
    var view = _camera(60)
    view.place(Vector3(5, 3, 60), Vector3(5, 3, -3))
    view.fov = Angle(10.0, DEGREE)
    var before = stage.draw(view, True)
    # The crown turns red.
    stage.assets.materials.materials[1].color = Color(255, 0, 0)
    _ = stage.draw(view, False)
    stage.atlas.options.alpha_test = 0.25
    stage.atlas.bake(stage.scene, stage.assets)
    var after = stage.draw(view, True)
    var crown = before.get_pixel(SIZE // 2, SIZE // 3)
    assert_true(crown.g > crown.r)
    crown = after.get_pixel(SIZE // 2, SIZE // 3)
    assert_true(crown.r > crown.g)
    assert_equal(
        stage.assets.materials.get(stage.atlas.material).alpha_test, 0.25
    )
    assert_equal(stage.assets.textures.count(), 2)


def test_a_card_faces_a_light_to_cast_a_shadow() raises:
    var scene = Scene()
    var assets = Assets()
    # A thin wall that faces +x, over a floor. The sun is along +x, so only
    # a card that faces the sun has a wide shadow for the camera above.
    var wall = scene.add(Object3D())
    var lifted = Object3D()
    lifted.set_position(0, 1, 0)
    scene.add_mesh(
        Mesh(
            assets.geometries.add(box(_m(0.1), _m(2), _m(4))),
            _paint(assets),
            scene.attach(lifted^, wall),
        )
    )
    scene.update()
    var atlas = ImpostorAtlas(scene, assets, wall, _options(4, 1, 32))
    var hidden = scene.get(wall)
    hidden.visible = False
    scene.set(wall, hidden^)
    var stand = scene.add(Object3D())
    var impostor = Impostor(scene, assets, atlas, stand, receive_shadow=True)
    var ground = Object3D()
    ground.set_rotation_from_axis_angle(Vector3(1, 0, 0), Angle(-90.0, DEGREE))
    scene.add_mesh(
        Mesh(
            assets.geometries.add(plane(_m(20), _m(20))),
            _paint(assets),
            scene.add(ground^),
            receive_shadow=True,
        )
    )
    var sun = _sun(scene, Vector3(30, 20, 0))
    sun.cast_shadow = True
    scene.add_light(sun)
    scene.update()
    var view = OrthographicCamera(_m(-6), _m(6), _m(6), _m(-6), _m(0), _m(50))
    view.up = Vector3(0, 0, -1)
    view.place(Vector3(0, 20, 0), Vector3(0, 0, 0))
    var sight = view_of(view, scene)
    assert_false(sight.perspective)
    assert_almost_equal(sight.toward.y, 1, atol=1e-6)
    var renderer = Renderer(SIZE, SIZE)
    renderer.background = Color(0, 0, 0)
    var toward = ImpostorView(Vector3(3, 2, 0), False)
    var bright = renderer.render(scene, assets, view)
    for _ in range(2):
        impostor.cast(scene, assets, atlas, toward)
    var dark = renderer.render(scene, assets, view)
    # A second call turns the same card.
    assert_equal(len(scene.meshes), 4)
    var shaded = 0
    for index in range(SIZE * SIZE):
        var x = index % SIZE
        var y = index // SIZE
        if Int(dark.get_pixel(x, y).r) + 40 < Int(bright.get_pixel(x, y).r):
            shaded += 1
            # On the far side of the wall from the sun.
            assert_true(x < SIZE // 2 + 2)
    # Three meters by four, at four pixels a meter.
    assert_true(shaded > 130 and shaded < 260, String(shaded))


def test_every_kind_of_mesh_is_baked() raises:
    var scene = Scene()
    var assets = Assets()
    var root = scene.add(Object3D())
    var cube = box(_m(1), _m(1), _m(1))
    var shape = assets.geometries.add(cube^)
    var nodes = List[NodeId]()
    for index in range(4):
        var node = Object3D()
        node.set_position(Float32(index) * 2 - 3, 0, 0)
        nodes.append(scene.attach(node^, root))
    # A list of materials, whose +z face is the fifth group.
    var red = _paint(assets, Color(255, 0, 0))
    var green = _paint(assets, Color(0, 255, 0))
    scene.add_mesh(Mesh(shape, [red, red, red, red, green, red], nodes[0]))
    # A program: its color stays, and its output node does not run.
    var graph = NodeGraph()
    graph.set_output(COLOR_NODE, graph.vec3(0, 0, 1))
    graph.set_output(OUTPUT_NODE, graph.vec3(1, 1, 1))
    var noded = Material(Color(255, 255, 255), kind=STANDARD)
    noded.nodes = assets.programs.add(graph.compile())
    scene.add_mesh(Mesh(shape, assets.materials.add(noded), nodes[1]))
    # An instanced mesh is one instance, and a skinned one is at rest.
    var copies = InstancedMesh(shape, red, nodes[2], 2)
    var far = Matrix4()
    far.set_position(Vector3(0, 50, 0))
    copies.set_matrix_at(0, far)
    scene.add_instanced_mesh(copies^)
    var skinned = _skinned_box()
    scene.add_skinned_mesh(
        SkinnedMesh(
            assets.geometries.add(skinned^),
            green,
            nodes[3],
            Skeleton([Bone(nodes[3], Matrix4())]),
        )
    )
    scene.update()
    var atlas = ImpostorAtlas(scene, assets, root, _options(1, 1, 64))
    assert_almost_equal(atlas.layout.half_y.value, 0.5)
    ref map = assets.textures.get(atlas.albedo)
    var middle = map.height // 2 * map.width
    var want: List[SIMD[DType.uint8, 4]] = [
        SIMD[DType.uint8, 4](0, 255, 0, 255),
        SIMD[DType.uint8, 4](0, 0, 255, 255),
        SIMD[DType.uint8, 4](255, 0, 0, 255),
        SIMD[DType.uint8, 4](0, 255, 0, 255),
    ]
    for index in range(4):
        # Four boxes a meter wide, two apart, over 7.1 meters and a margin.
        var x = Int((Float32(index) * 2 - 3) / 7.23 * 64 + 32)
        for channel in range(4):
            assert_equal(
                map.pixels[(middle + x) * 4 + channel],
                want[index][channel],
                String(index),
            )
    ref facing = assets.textures.get(atlas.normal)
    var at = (middle + 5) * 4
    assert_equal(Int(facing.pixels[at]), 128)
    assert_equal(Int(facing.pixels[at + 2]), 255)


def _skinned_box() raises -> BufferGeometry:
    """Return a box whose vertices all follow the first bone."""
    var cube = box(_m(1), _m(1), _m(1))
    var count = cube.vertex_count()
    var joints = List[Float32]()
    var weights = List[Float32]()
    for _ in range(count):
        joints.extend([0, 0, 0, 0])
        weights.extend([1, 0, 0, 0])
    cube.set_attribute("skinIndex", BufferAttribute(joints^, 4))
    cube.set_attribute("skinWeight", BufferAttribute(weights^, 4))
    return cube^


def test_refusals() raises:
    var scene = Scene()
    var assets = Assets()
    var empty = scene.add(Object3D())
    scene.update()
    with assert_raises(contains="needs an object to bake"):
        _ = ImpostorAtlas(scene, assets, empty)
    var tree = _tree(scene, assets)
    var options = _options(4, 1, 8)
    options.samples = 5
    with assert_raises(contains="must be 0, 1, 4 or 16"):
        _ = ImpostorAtlas(scene, assets, tree, options)
    options.samples = 1
    options.blend = ImpostorBlend(2)
    with assert_raises(contains="none of the named"):
        _ = ImpostorAtlas(scene, assets, tree, options)
    assert_true(IMPOSTOR_LINEAR.is_valid())
    var points: List[Vector3] = [Vector3(0, 0, 0), Vector3(1, 1, 1)]
    var level = Angle(0.0, RADIAN)
    with assert_raises(contains="one azimuth"):
        _ = ImpostorLayout(points, 0, 1, level, 8)
    with assert_raises(contains="one elevation"):
        _ = ImpostorLayout(points, 1, 0, level, 8)
    with assert_raises(contains="one texel"):
        _ = ImpostorLayout(points, 1, 1, level, 0)
    with assert_raises(contains="quarter turn"):
        _ = ImpostorLayout(points, 1, 1, Angle(Float32(pi) / 2, RADIAN), 8)
    with assert_raises(contains="quarter turn"):
        _ = ImpostorLayout(points, 1, 1, Angle(-0.1, RADIAN), 8)
    var layout = ImpostorLayout(points, 2, 2, level, 8)
    with assert_raises(contains="no such view"):
        _ = layout.camera(0, 2)
    with assert_raises(contains="no such row"):
        _ = layout.anchor(2)
    with assert_raises(contains="direction to its camera"):
        _ = layout.card(Vector3(0, 0, 0), True)
    with assert_raises(contains="direction to its camera"):
        _ = layout.card(Vector3(inf[DType.float32](), 0, 0), True)
    # Every row at the horizon: a camera above reads the first.
    assert_equal(layout.card(Vector3(0, 1, 1), True).row, 0)
    points.append(Vector3(inf[DType.float32](), 0, 0))
    with assert_raises(contains="must be finite"):
        _ = ImpostorLayout(points, 1, 1, level, 8)
    # An object about the origin has its card behind only above the center.
    var about = ImpostorLayout(
        [Vector3(-1, -1, 0), Vector3(1, 1, 0)], 1, 1, level, 8
    )
    var card = about.card(Vector3(0, 0, 1), False)
    assert_equal(card.corners[0].z, 0)
    assert_almost_equal(card.corners[2].z, -about.half_width.value)


def test_a_mesh_with_no_vertices_does_not_change_the_layout() raises:
    var scene = Scene()
    var assets = Assets()
    var tree = _tree(scene, assets)
    var options = _options(2, 1, 8)
    var before = ImpostorAtlas(scene, assets, tree, options)
    var nothing = BufferGeometry()
    nothing.set_attribute("position", BufferAttribute(List[Float32](), 3))
    nothing.set_attribute("normal", BufferAttribute(List[Float32](), 3))
    var paint = _paint(assets)
    scene.add_mesh(
        Mesh(
            assets.geometries.add(nothing^),
            paint,
            scene.attach(Object3D(), tree),
        )
    )
    scene.update()
    var after = ImpostorAtlas(scene, assets, tree, options)
    assert_true(after.layout.center == before.layout.center)
    assert_equal(after.layout.half_width.value, before.layout.half_width.value)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
