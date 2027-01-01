# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""A UV atlas for the meshes of a scene, from three.js r188's
`examples/jsm/utils/unwrapUVs.js`.

`unwrap_uvs` cuts the surfaces of a hierarchy into charts, flattens each
chart, and packs the charts into one square atlas with no overlaps. A light
map or a baked normal map needs such coordinates: each point of each surface
must have texels of its own.

## The steps

1. **Read.** Each mesh is measured in world space, in its present pose.
   Corners at exactly the same place are welded, for the topology only.
2. **Grow.** Faces join a chart while their normals stay near the normal of
   the chart's first face.
3. **Flatten.** A chart is projected along its mean normal. In
   `UNWRAP_NORMAL` mode a curved chart is then solved as a least squares
   conformal map. A chart that stretches, folds or overlaps is split in two
   and tried again.
4. **Pack.** `math.potpack` places the charts. Shelves are the fallback. A
   bisection finds the largest density that fits.
5. **Check.** The charts are measured again after they are rounded to
   `Float32`. A chart that the rounding broke is split and repacked.

## Geometries are replaced

Each mesh gets a new geometry in the `Assets`, because a vertex on the edge
of two charts needs two coordinates. The first geometry stays in the store
for the other meshes that use it. When the charts do not fit the atlas, no
mesh changes and the result is empty.

## What differs from three.js

- An instanced or batched mesh is skipped. three.js warns of each; here
  `UnwrapAtlas.skipped_meshes` counts them.
- World matrices are `Float32` here, so the points of a rotated mesh can
  differ from three.js in the last digits.
- A new geometry holds plain attributes. Interleaved buffers are taken
  apart.
"""

from core.assets import Assets
from core.buffer_attribute import BufferAttribute
from core.buffer_geometry import (
    BufferGeometry,
    POSITION,
    TANGENT,
    UV,
    require_vertex_index,
)
from core.deform import morphed_positions, skin_carriers, skin_pose
from core.geometry_store import GeometryId
from core.object3d import NO_PARENT, NodeId
from core.ordinal import ordinal_valid
from core.scene import Scene
from math.matrix4 import Matrix4
from math.potpack import PackedBox, potpack
from std.math import (
    atan2,
    ceil,
    cos,
    floor,
    inf,
    isfinite,
    sin,
    sqrt,
)
from std.memory import bitcast

# A point or direction in world space. The fourth lane is not used.
comptime _P3 = SIMD[DType.float64, 4]
# A texture coordinate.
comptime _P2 = SIMD[DType.float64, 2]
# Three local vertices of one triangle. The fourth lane is not used.
comptime _Tri = SIMD[DType.int64, 4]
# A key of up to four whole numbers.
comptime _Key = SIMD[DType.int64, 4]

# How many times the packer halves the range of densities.
comptime _PACK_STEPS = 24
# The most steps the conjugate gradient solver takes.
comptime _SOLVER_STEPS = 300
# The most a face's scale can differ from its chart's mean.
comptime _MAX_AREA_RATIO = Float64(2)


@fieldwise_init
struct UnwrapMode(Equatable, ImplicitlyCopyable, Writable):
    """What an atlas is for, three.js's `mode` option, as a type rather than
    a string."""

    var value: Int

    def is_valid(self) -> Bool:
        """Return True if this is `UNWRAP_LIGHTMAP` or `UNWRAP_NORMAL`.

        Returns:
            Whether the value names a mode.
        """
        return ordinal_valid(self.value, 1)


# three.js's `'lightmap'`: planar charts of up to 8192 faces, stretched by
# 1.5 at the most.
comptime UNWRAP_LIGHTMAP = UnwrapMode(0)
# three.js's `'normal'`: conformal charts of up to 2048 faces, stretched by
# 2 at the most, cut where the texture coordinates are cut.
comptime UNWRAP_NORMAL = UnwrapMode(1)


@fieldwise_init
struct UnwrapOptions(Copyable, Movable):
    """The options of `unwrap_uvs`, with three.js's defaults."""

    # Which attribute is written: `uv`, `uv1`, `uv2` or `uv3`.
    var attribute: String
    var mode: UnwrapMode
    # The width and height of the atlas, in pixels. Four or more.
    var resolution: Int
    # The gutter around each chart, in pixels.
    var padding: Float64
    # How many pixels one meter takes, or zero for as many as fit.
    var texels_per_meter: Float64
    # Whether a cut in `uv` cuts a chart. With none, `UNWRAP_NORMAL` does.
    var respect_uv_seams: Optional[Bool]
    # Whether the charts already in `uv` are kept where they are good.
    var use_input_uvs: Bool

    def __init__(out self, mode: UnwrapMode = UNWRAP_LIGHTMAP):
        """Create three.js's defaults: `uv1`, 1024 pixels and a gutter of 4.

        Args:
            mode: What the atlas is for.
        """
        self.attribute = "uv1"
        self.mode = mode
        self.resolution = 1024
        self.padding = 4
        self.texels_per_meter = 0
        self.respect_uv_seams = None
        self.use_input_uvs = False


@fieldwise_init
struct AtlasChart(ImplicitlyCopyable):
    """Where one chart is in the atlas, gutter included, in pixels."""

    var x: Float64
    var y: Float64
    var width: Float64
    var height: Float64


@fieldwise_init
struct UnwrappedMesh(Copyable, Movable):
    """What `unwrap_uvs` did to one mesh."""

    # Whether `mesh` is a place in `scene.skinned_meshes`, rather than in
    # `scene.meshes`.
    var skinned: Bool
    var mesh: Int
    # The new geometry.
    var geometry: GeometryId
    # Which vertex of the first geometry each new vertex copies.
    var source_vertices: List[Int]
    # The chart of each face, or -1 for a face left out of the atlas.
    var face_charts: List[Int]


@fieldwise_init
struct UnwrapAtlas(Copyable, Movable):
    """The atlas `unwrap_uvs` made, three.js's result object."""

    var attribute: String
    var resolution: Int
    var padding: Float64
    # The density of every chart. It is less than the density that was asked
    # for when that did not fit.
    var texels_per_meter: Float64
    var charts: List[AtlasChart]
    var meshes: List[UnwrappedMesh]
    # Faces with no area, or too thin to have texture coordinates.
    var excluded_faces: Int
    # Faces that cover less than a hundredth of a pixel.
    var tiny_faces: Int
    # Charts of one face. Many of them show that the atlas is in fragments.
    var single_triangle_charts: Int
    # Instanced and batched meshes, which are not unwrapped.
    var skipped_meshes: Int


struct _Settings(ImplicitlyCopyable):
    """The options as the solver reads them."""

    var normal: Bool
    var resolution: Float64
    var padding: Float64
    var density: Float64
    var seams: Bool
    var use_input: Bool
    var max_stretch: Float64
    var max_area_ratio: Float64

    def __init__(out self, options: UnwrapOptions):
        """Read the options, which `_require_options` has checked."""
        self.normal = options.mode == UNWRAP_NORMAL
        self.resolution = Float64(options.resolution)
        self.padding = options.padding
        self.density = options.texels_per_meter
        self.seams = options.respect_uv_seams.or_else(self.normal)
        self.use_input = options.use_input_uvs
        self.max_stretch = 2 if self.normal else 1.5
        self.max_area_ratio = _MAX_AREA_RATIO

    def reads_uv(self) -> Bool:
        """Return whether a cut in the present coordinates is a cut."""
        return self.seams or self.use_input


struct _Face(Copyable, Movable):
    """One face of a mesh, measured in world space."""

    var vertices: SIMD[DType.int64, 4]
    var welds: SIMD[DType.int64, 4]
    var normal: _P3
    var area: Float64
    var ignored: Bool
    var neighbors: List[Int]

    def __init__(
        out self,
        vertices: SIMD[DType.int64, 4],
        welds: SIMD[DType.int64, 4],
        points: List[_P3],
    ):
        """Measure the face three vertices make."""
        var a = points[Int(vertices[0])]
        var b = points[Int(vertices[1])]
        var c = points[Int(vertices[2])]
        var crossed = _cross(b - a, c - a)
        var length = _length(crossed)
        var longest = max(
            max(_dot(a - b, a - b), _dot(b - c, b - c)), _dot(c - a, c - a)
        )
        self.vertices = vertices
        self.welds = welds
        self.area = length * 0.5
        # A sliver past the precision of a `Float32` has no place in the
        # atlas. The test is false for a NaN too.
        self.ignored = not (self.area > longest * 1e-6)
        self.normal = crossed * (1 / length) if length > 0 else crossed
        self.neighbors = List[Int]()


@fieldwise_init
struct _HalfEdge(ImplicitlyCopyable):
    """One side of a face: the face, which side, and the welds it joins."""

    var face: Int
    var side: Int
    var a: Int
    var b: Int


struct _Record(Copyable, Movable):
    """One mesh as the solver reads it."""

    var skinned: Bool
    var mesh: Int
    var geometry: GeometryId
    var points: List[_P3]
    var faces: List[_Face]
    # Which solver vertex each vertex is: its weld, or its weld and its
    # texture coordinate where a cut in those is a cut.
    var vertex_keys: List[Int]
    # The present texture coordinates, or none.
    var uv: List[_P2]
    var face_charts: List[Int]

    def __init__(out self, skinned: Bool, mesh: Int, geometry: GeometryId):
        """Start an empty record."""
        self.skinned = skinned
        self.mesh = mesh
        self.geometry = geometry
        self.points = List[_P3]()
        self.faces = List[_Face]()
        self.vertex_keys = List[Int]()
        self.uv = List[_P2]()
        self.face_charts = List[Int]()


struct _Chart(Copyable, Movable):
    """A flat piece of one mesh."""

    var record: Int
    var faces: List[Int]
    # Which local vertex each vertex key is.
    var places: Dict[Int, Int]
    var positions: List[_P3]
    var triangles: List[_Tri]
    var uv: List[_P2]
    # The coordinates as `Float32` holds them, in the atlas.
    var output: List[_P2]
    var world_area: Float64
    var width: Float64
    var height: Float64
    var box: AtlasChart
    # Which faces the last check left out.
    var dropped: List[Bool]

    def __init__(out self, record: Int, var faces: List[Int]):
        """Start a chart of some faces, not yet flattened."""
        self.record = record
        self.dropped = List[Bool](length=len(faces), fill=False)
        self.faces = faces^
        self.places = Dict[Int, Int]()
        self.positions = List[_P3]()
        self.triangles = List[_Tri]()
        self.uv = List[_P2]()
        self.output = List[_P2]()
        self.world_area = 0
        self.width = 0
        self.height = 0
        self.box = AtlasChart(0, 0, 0, 0)

    def kept(self) -> Int:
        """Return how many faces are not dropped."""
        var count = 0
        # A chart holds one face at least.
        for face in range(len(self.dropped)):  # pragma: no branch
            count += 0 if self.dropped[face] else 1
        return count


@fieldwise_init
struct _Quality(ImplicitlyCopyable):
    """What a good chart measures: its flat area and its worst stretch."""

    var area: Float64
    var max_stretch: Float64


@fieldwise_init
struct _Frame(ImplicitlyCopyable):
    """A triangle laid flat: its first side along x, its third corner at
    `(x, y)`, and twice its area."""

    var length: Float64
    var x: Float64
    var y: Float64
    var cross: Float64


struct _Bounds(ImplicitlyCopyable):
    """The rectangle around some texture coordinates."""

    var low: _P2
    var high: _P2

    def __init__(out self):
        """Start with an empty rectangle."""
        self.low = _P2(inf[DType.float64]())
        self.high = _P2(-inf[DType.float64]())

    def add(mut self, point: _P2):
        """Grow to hold a point."""
        self.low = min(self.low, point)
        self.high = max(self.high, point)

    def size(self) -> _P2:
        """Return the width and height."""
        return self.high - self.low


def _dot(a: _P3, b: _P3) -> Float64:
    """Return the dot product, summed in three.js's order."""
    return a[0] * b[0] + a[1] * b[1] + a[2] * b[2]


def _cross(a: _P3, b: _P3) -> _P3:
    """Return the cross product."""
    return _P3(
        a[1] * b[2] - a[2] * b[1],
        a[2] * b[0] - a[0] * b[2],
        a[0] * b[1] - a[1] * b[0],
        0,
    )


def _length(a: _P3) -> Float64:
    """Return the length."""
    return sqrt(_dot(a, a))


def _turn(a: _P2, b: _P2, c: _P2) -> Float64:
    """Return twice the signed area of a flat triangle."""
    return (b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0])


def _bits(value: Float64) -> Int64:
    """Return a number that is the same for equal floats. Zero has two
    signs, and JavaScript writes both as `0`."""
    return bitcast[DType.int64](value + 0.0)


def _require_options(options: UnwrapOptions) raises:
    """Refuse options that no atlas can have."""
    if not options.mode.is_valid():
        raise Error("unwrap_uvs: the mode is not a mode")
    if options.attribute not in [String("uv"), "uv1", "uv2", "uv3"]:
        raise Error("unwrap_uvs: the attribute must be uv, uv1, uv2 or uv3")
    if options.resolution < 4:
        raise Error("unwrap_uvs: the resolution must be 4 or more")
    # Written so that a NaN is refused too.
    if not (
        options.padding >= 0
        and 2 * options.padding + 1 < Float64(options.resolution)
    ):
        raise Error("unwrap_uvs: the padding must leave room for a chart")
    if not (
        options.texels_per_meter >= 0 and isfinite(options.texels_per_meter)
    ):
        raise Error("unwrap_uvs: the density must be finite, zero or more")


def unwrap_uvs(
    mut scene: Scene,
    mut assets: Assets,
    root: NodeId = NO_PARENT,
    options: UnwrapOptions = UnwrapOptions(),
) raises -> Optional[UnwrapAtlas]:
    """Give the meshes under a node texture coordinates that do not
    overlap, three.js's `unwrapUVs`.

    Each mesh gets a new geometry, in its node's order. Its faces keep their
    order. Skinned and morphed meshes are measured in their present pose. A
    face with no area collapses to one point, on a neighbor's coordinate
    when it has one.

    Args:
        scene: The scene, updated.
        assets: Where the geometries are, and where the new ones go.
        root: The node to start from, or `NO_PARENT` for the whole scene.
        options: The atlas and chart options.

    Returns:
        The atlas, or none if the charts do not fit. No mesh changes then.

    Raises:
        Error: If an option is out of range, the scene is stale, a geometry
            is missing, or a geometry has no positions or a part of a
            triangle.
    """
    _require_options(options)
    var settings = _Settings(options)
    var records = List[_Record]()
    var skipped = 0
    var inside = Dict[Int, Int]()
    var nodes = scene.traverse(root)
    for place in range(len(nodes)):
        inside[nodes[place].value] = place
    # One list a node, so that the meshes come in the order of the nodes.
    var plain = List[List[Int]](length=len(nodes), fill=List[Int]())
    var skins = List[List[Int]](length=len(nodes), fill=List[Int]())
    for which in range(len(scene.meshes)):
        var place = inside.get(scene.meshes[which].node.value)
        if place:
            plain[place.value()].append(which)
    for which in range(len(scene.skinned_meshes)):
        var place = inside.get(scene.skinned_meshes[which].node.value)
        if place:
            skins[place.value()].append(which)
    for which in range(len(scene.instanced_meshes)):
        if scene.instanced_meshes[which].node.value in inside:
            skipped += 1
    for which in range(len(scene.batched_meshes)):
        if scene.batched_meshes[which].node.value in inside:
            skipped += 1
    for place in range(len(nodes)):
        for which in plain[place]:
            records.append(_read_mesh(scene, assets, False, which, settings))
        for which in skins[place]:
            records.append(_read_mesh(scene, assets, True, which, settings))

    var charts = List[_Chart]()
    for index in range(len(records)):
        var grown = _grow_charts(records[index], settings)
        for faces in grown:
            _parameterize(records[index], index, faces, settings, charts)

    var density: Float64
    while True:
        var packed = _pack_charts(charts, settings)
        if not packed:
            return None
        density = packed.value()
        var failed = List[_Chart]()
        for index in reversed(range(len(charts))):
            if not _validate(charts[index], records, settings, density):
                failed.append(charts.pop(index))
        if len(failed) == 0:
            break
        # The rounding broke these charts at this density. Split them and
        # pack again.
        for chart in failed:  # pragma: no branch
            _split(
                records[chart.record],
                chart.record,
                chart.faces,
                settings,
                charts,
            )

    for index in reversed(range(len(charts))):
        if charts[index].kept() == 0:
            _ = charts.pop(index)
    var single = 0
    var tiny = 0
    var boxes = List[AtlasChart](capacity=len(charts))
    for index in range(len(charts)):
        ref chart = charts[index]
        boxes.append(chart.box)
        single += 1 if len(chart.faces) == 1 else 0
        # A chart holds one face at least.
        for at in range(len(chart.faces)):  # pragma: no branch
            if chart.dropped[at]:
                continue
            records[chart.record].face_charts[chart.faces[at]] = index
            var turn = _turn_of(chart.output, chart.triangles[at])
            var pixels = abs(turn) * settings.resolution**2 / 2
            tiny += 1 if pixels < 0.01 else 0

    var meshes = List[UnwrappedMesh](capacity=len(records))
    var excluded = 0
    for index in range(len(records)):
        ref record = records[index]
        var source = List[Int]()
        var built = _rebuild(
            assets.geometries.get(record.geometry),
            record,
            charts,
            options.attribute,
            source,
        )
        for chart in record.face_charts:
            excluded += 1 if chart == -1 else 0
        var id = assets.geometries.add(built^)
        if record.skinned:
            scene.skinned_meshes[record.mesh].geometry = id
        else:
            scene.meshes[record.mesh].geometry = id
        meshes.append(
            UnwrappedMesh(
                record.skinned,
                record.mesh,
                id,
                source^,
                record.face_charts.copy(),
            )
        )
    return UnwrapAtlas(
        options.attribute,
        options.resolution,
        options.padding,
        density,
        boxes^,
        meshes^,
        excluded,
        tiny,
        single,
        skipped,
    )


def carried_point(
    matrix: Matrix4, point: SIMD[DType.float64, 4]
) -> SIMD[DType.float64, 4]:
    """Return a point moved by a matrix, in `Float64` as three.js works:
    `Vector3.applyMatrix4`.

    Args:
        matrix: The matrix.
        point: The point, in the first three lanes.

    Returns:
        The point after the matrix. The fourth lane is not used.
    """
    var moved = _P3(0)
    var w = Float64(0)
    # The four rows and three columns are fixed.
    for row in range(4):  # pragma: no branch
        var sum = Float64(0)
        for column in range(3):  # pragma: no branch
            sum += Float64(matrix.elements[column * 4 + row]) * point[column]
        sum += Float64(matrix.elements[12 + row])
        if row < 3:
            moved[row] = sum
        else:
            w = 1 / sum
    return moved * w


def _read_mesh(
    scene: Scene,
    assets: Assets,
    skinned: Bool,
    which: Int,
    settings: _Settings,
) raises -> _Record:
    """Measure one mesh in world space, and find which faces touch,
    three.js's `readMesh`."""
    var id = (
        scene.meshes[which]
        .geometry if not skinned else scene.skinned_meshes[which]
        .geometry
    )
    var node = (
        scene.meshes[which]
        .node if not skinned else scene.skinned_meshes[which]
        .node
    )
    var record = _Record(skinned, which, id)
    ref geometry = assets.geometries.get(id)
    if not geometry.has_attribute(POSITION):
        raise Error("unwrap_uvs: a mesh has no positions")
    ref positions = geometry.attribute_view(POSITION)
    var count = positions.count()
    var corners = len(geometry.index) if geometry.is_indexed() else count
    if corners % 3 != 0:
        raise Error("unwrap_uvs: a mesh must have whole triangles")
    var world = scene.world_matrix(node)
    var moved = morphed_positions(
        geometry,
        scene.skinned_meshes[which]
        .morph_influences if skinned else scene.meshes[which]
        .morph_influences,
    )
    if skinned:
        var carriers = skin_carriers(
            geometry, skin_pose(scene, which), len(moved)
        )
        for vertex in range(len(moved)):
            moved[vertex] = carriers[vertex].transform_point(moved[vertex])

    # Only corners at exactly one place are welded, and only for the
    # topology. The new attributes keep each vertex apart.
    var unique = Dict[_Key, Int]()
    var welds = List[Int](capacity=count)
    for vertex in range(count):
        var rest = positions.vector3(vertex)
        var key = _Key(
            _bits(Float64(rest.x)),
            _bits(Float64(rest.y)),
            _bits(Float64(rest.z)),
            0,
        )
        welds.append(unique.setdefault(key, len(unique)))
        var at = moved[vertex]
        record.points.append(
            carried_point(
                world, _P3(Float64(at.x), Float64(at.y), Float64(at.z), 0)
            )
        )

    var face_count = corners // 3
    var materials = List[Int](length=face_count, fill=0)
    for group in geometry.groups:
        for face in range(
            group.start // 3, min(group.end(corners) // 3, face_count)
        ):
            materials[face] = group.material_index.value

    record.face_charts = List[Int](length=face_count, fill=-1)
    var places = Dict[_Key, Int]()
    var edges = List[List[_HalfEdge]]()
    for face in range(face_count):
        var vertices = SIMD[DType.int64, 4](0)
        var joined = SIMD[DType.int64, 4](0)
        # A face has three corners.
        for corner in range(3):  # pragma: no branch
            var vertex = face * 3 + corner
            if geometry.is_indexed():
                vertex = geometry.index[vertex]
                require_vertex_index(vertex, count)
            vertices[corner] = Int64(vertex)
            joined[corner] = Int64(welds[vertex])
        var made = _Face(vertices, joined, record.points)
        var ignored = made.ignored
        record.faces.append(made^)
        if ignored:
            continue
        for side in range(3):  # pragma: no branch
            var a = joined[side]
            var b = joined[(side + 1) % 3]
            var key = _Key(min(a, b), max(a, b), 0, 0)
            var edge = places.setdefault(key, len(edges))
            if edge == len(edges):
                edges.append(List[_HalfEdge]())
            edges[edge].append(_HalfEdge(face, side, Int(a), Int(b)))

    if geometry.has_attribute(UV):
        ref uv = geometry.attribute_view(UV)
        for vertex in range(count):
            record.uv.append(
                _P2(
                    Float64(uv.component(vertex, 0)),
                    Float64(uv.component(vertex, 1)),
                )
            )
    var cuts = settings.reads_uv() and len(record.uv) > 0
    for edge in edges:
        _join(record, edge, materials, cuts)

    # A cut can be inside one connected chart, such as a cylinder with a
    # slit. The two ends that touch stay apart in the solver.
    var keys = Dict[_Key, Int]()
    for vertex in range(count):
        if cuts:
            var key = _Key(
                Int64(welds[vertex]),
                _bits(record.uv[vertex][0]),
                _bits(record.uv[vertex][1]),
                0,
            )
            record.vertex_keys.append(keys.setdefault(key, len(keys)))
        else:
            record.vertex_keys.append(welds[vertex])
    return record^


def _join(
    mut record: _Record,
    edge: List[_HalfEdge],
    materials: List[Int],
    cuts: Bool,
):
    """Make the faces on one edge neighbors, in pairs.

    A half-edge pairs with the opposite one whose normal is nearest. So a
    double-sided shell, with four faces on an edge, joins each side to
    itself.
    """
    var used = List[Bool](length=len(edge), fill=False)
    # An edge holds one half-edge at least.
    for x in range(len(edge)):  # pragma: no branch
        if used[x]:
            continue
        var best = -1
        var nearest = -inf[DType.float64]()
        ref first = edge[x]
        for y in range(len(edge)):  # pragma: no branch
            ref other = edge[y]
            # Both join the same two welds, so one test finds the opposite.
            if used[y] or other.a != first.b:
                continue
            if materials[first.face] != materials[other.face]:
                continue
            var dot = _dot(
                record.faces[first.face].normal,
                record.faces[other.face].normal,
            )
            if dot > nearest:
                best = y
                nearest = dot
        if best == -1:
            continue
        used[x] = True
        used[best] = True
        ref second = edge[best]
        if cuts:
            var a = record.faces[first.face].vertices
            var b = record.faces[second.face].vertices
            var start = record.uv[Int(a[first.side])]
            var end = record.uv[Int(a[(first.side + 1) % 3])]
            if (
                start != record.uv[Int(b[(second.side + 1) % 3])]
                or end != record.uv[Int(b[second.side])]
            ):
                continue
        record.faces[first.face].neighbors.append(second.face)
        record.faces[second.face].neighbors.append(first.face)


def _grow_charts(record: _Record, settings: _Settings) -> List[List[Int]]:
    """Return the faces of each chart, three.js's `growCharts`."""
    var assigned = List[Bool](length=len(record.faces), fill=False)
    var charts = List[List[Int]]()
    # A conformal solve costs more, so its charts are smaller. Its normals
    # can differ more, to give it curved patches to solve.
    var limit = 2048 if settings.normal else 8192
    var cosine = 0.35 if settings.normal else 1 / settings.max_stretch
    if settings.use_input and len(record.uv) > 0:
        cosine = -1
    for seed in range(len(record.faces)):
        if assigned[seed] or record.faces[seed].ignored:
            continue
        var faces: List[Int] = [seed]
        var normal = record.faces[seed].normal
        assigned[seed] = True
        var at = 0
        while at < len(faces) and len(faces) < limit:
            for neighbor in record.faces[faces[at]].neighbors:
                if (
                    assigned[neighbor]
                    or _dot(record.faces[neighbor].normal, normal) < cosine
                ):
                    continue
                assigned[neighbor] = True
                faces.append(neighbor)
                if len(faces) == limit:
                    break
            at += 1
        charts.append(faces^)
    return charts^


def _parameterize(
    mut record: _Record,
    index: Int,
    faces: List[Int],
    settings: _Settings,
    mut charts: List[_Chart],
) raises:
    """Flatten some faces into one chart, or into more where one stretches
    or folds, three.js's `parameterize`."""
    var chart = _Chart(index, faces.copy())
    var normal = _P3(0)
    # A chart holds one face at least.
    for face in faces:  # pragma: no branch
        normal += record.faces[face].normal * record.faces[face].area
    var size = _length(normal)
    if size > 0:
        normal = normal * (1 / size)
    var axis = _P3(1, 0, 0, 0) if abs(normal[0]) < 0.8 else _P3(0, 1, 0, 0)
    var u = _cross(axis, normal)
    u = u * (1 / _length(u))
    var v = _cross(normal, u)
    var use_input = settings.use_input and len(record.uv) > 0
    var origin = record.points[Int(record.faces[faces[0]].vertices[0])]
    for face in faces:  # pragma: no branch
        chart.world_area += record.faces[face].area
        var triangle = _Tri(0)
        for corner in range(3):  # pragma: no branch
            var vertex = Int(record.faces[face].vertices[corner])
            var local = len(chart.positions)
            var place = chart.places.setdefault(
                record.vertex_keys[vertex], local
            )
            if place == local:
                var point = record.points[vertex] - origin
                chart.positions.append(point)
                if use_input:
                    chart.uv.append(record.uv[vertex])
                else:
                    chart.uv.append(_P2(_dot(point, u), _dot(point, v)))
            triangle[corner] = Int64(place)
        chart.triangles.append(triangle)

    if use_input:
        var turned = Float64(0)
        for triangle in chart.triangles:  # pragma: no branch
            turned += _turn_of(chart.uv, triangle)
        if turned < 0:
            # The coordinates are mirrored. Turn them over.
            for vertex in range(len(chart.uv)):  # pragma: no branch
                chart.uv[vertex][1] = -chart.uv[vertex][1]

    var quality = _check_chart(
        chart.positions, chart.triangles, chart.uv, chart.world_area, settings
    )
    var flat = Bool(quality) and (
        use_input or quality.value().max_stretch < 1.000001
    )
    if settings.normal and len(faces) > 1 and not flat:
        var solved = _solve_lscm(chart.positions, chart.triangles, chart.uv)
        var better = Optional[_Quality](None)
        if solved:
            better = _check_chart(
                chart.positions,
                chart.triangles,
                solved.value(),
                chart.world_area,
                settings,
            )
        if better:
            chart.uv = solved.value().copy()
            quality = better

    if not quality:
        if use_input and (not settings.normal or len(faces) == 1):
            # Project a bad island again before it is split into one chart a
            # triangle. `UNWRAP_NORMAL` has tried a conformal solve.
            var projected = settings
            projected.use_input = False
            _parameterize(record, index, faces, projected, charts)
        elif len(faces) == 1:
            record.faces[faces[0]].ignored = True
        else:
            _split(record, index, faces, settings, charts)
        return

    var scale = sqrt(chart.world_area / quality.value().area)
    for vertex in range(len(chart.uv)):  # pragma: no branch
        chart.uv[vertex] *= scale
    _align(chart.uv)
    var bounds = _bounds_of(chart.uv)
    for vertex in range(len(chart.uv)):  # pragma: no branch
        chart.uv[vertex] -= bounds.low
    chart.width = bounds.size()[0]
    chart.height = bounds.size()[1]
    charts.append(chart^)


def _split(
    mut record: _Record,
    index: Int,
    faces: List[Int],
    settings: _Settings,
    mut charts: List[_Chart],
) raises:
    """Flatten each half of some faces, three.js's `splitFaces`."""
    var half = len(faces) // 2
    var halves = List[List[Int]]()
    halves.append(List[Int](faces[:half]))
    halves.append(List[Int](faces[half:]))
    for part in halves:  # pragma: no branch
        var components = _components(record, part)
        for component in components:  # pragma: no branch
            _parameterize(record, index, component, settings, charts)


def _components(record: _Record, faces: List[Int]) -> List[List[Int]]:
    """Return the connected parts of some faces."""
    var remaining = Dict[Int, Bool]()
    for face in faces:  # pragma: no branch
        remaining[face] = True
    var components = List[List[Int]]()
    for seed in faces:  # pragma: no branch
        if not remaining.get(seed).or_else(False):
            continue
        remaining[seed] = False
        var component: List[Int] = [seed]
        var at = 0
        while at < len(component):
            # Only a chart of two faces or more is split, and each of its
            # faces joined it through a neighbor.
            for neighbor in record.faces[  # pragma: no branch
                component[at]
            ].neighbors:
                if remaining.get(neighbor).or_else(False):
                    remaining[neighbor] = False
                    component.append(neighbor)
            at += 1
        components.append(component^)
    return components^


def _frame(positions: List[_P3], triangle: _Tri) -> _Frame:
    """Lay one triangle flat, three.js's `triangleFrame`."""
    var a = positions[Int(triangle[0])]
    var ab = positions[Int(triangle[1])] - a
    var ac = positions[Int(triangle[2])] - a
    var length = _length(ab)
    var cross = _length(_cross(ab, ac))
    return _Frame(length, _dot(ac, ab) / length, cross / length, cross)


def _turn_of(uv: List[_P2], triangle: _Tri) -> Float64:
    """Return twice the signed area of one triangle of a chart."""
    return _turn(
        uv[Int(triangle[0])], uv[Int(triangle[1])], uv[Int(triangle[2])]
    )


def _check_chart(
    positions: List[_P3],
    triangles: List[_Tri],
    uv: List[_P2],
    world_area: Float64,
    settings: _Settings,
) -> Optional[_Quality]:
    """Return how good a flat chart is, or none if it folds, stretches,
    or overlaps, three.js's `checkChart`."""
    # A chart holds one vertex and one face at least.
    for point in uv:  # pragma: no branch
        if not isfinite(point[0] + point[1]):
            return None
    var area = Float64(0)
    var worst = Float64(1)
    var least = inf[DType.float64]()
    var most = Float64(0)
    for triangle in triangles:  # pragma: no branch
        var frame = _frame(positions, triangle)
        var p = uv[Int(triangle[0])]
        var q = uv[Int(triangle[1])]
        var r = uv[Int(triangle[2])]
        var determinant = _turn(p, q, r)
        if not (determinant > 0):
            return None
        area += determinant * 0.5
        var along = (q - p) / frame.length
        var across = (r - p - along * frame.x) / frame.y
        var aa = along[0] * along[0] + along[1] * along[1]
        var bb = across[0] * across[0] + across[1] * across[1]
        var cc = along[0] * across[0] + along[1] * across[1]
        var difference = aa - bb
        var delta = sqrt(difference * difference + 4 * cc * cc)
        # The determinant gives the small eigenvalue without a subtraction
        # that cancels.
        var largest = (aa + bb + delta) * 0.5
        var scale = determinant / frame.cross
        var stretch = largest / scale
        # Written so that a NaN is refused too.
        if not (stretch <= settings.max_stretch * (1 + 1e-8)):
            return None
        worst = max(worst, stretch)
        least = min(least, scale)
        most = max(most, scale)
    var mean = area / world_area
    if (
        least / mean < 1 / settings.max_area_ratio - 1e-8
        or most / mean > settings.max_area_ratio + 1e-8
        or _has_overlap(uv, triangles)
    ):
        return None
    return _Quality(area, worst)


def _bounds_of(points: List[_P2]) -> _Bounds:
    """Return the rectangle around some points."""
    var bounds = _Bounds()
    # A chart holds one vertex at least.
    for point in points:  # pragma: no branch
        bounds.add(point)
    return bounds


def _has_overlap(uv: List[_P2], triangles: List[_Tri]) -> Bool:
    """Return whether two triangles of a chart share more than an edge.

    A grid of about one cell a triangle finds the pairs that can.
    """
    var bounds = _bounds_of(uv)
    var size = bounds.size()
    var extent = max(size[0], size[1])
    var cell = extent / sqrt(Float64(len(triangles)))
    var epsilon = extent * 1e-10
    var columns = Int(floor(size[0] / cell)) + 1
    var rows = Int(floor(size[1] / cell)) + 1
    var cells = List[List[Int]](length=columns * rows, fill=List[Int]())
    # Which triangle each triangle was last compared with.
    var seen = List[Int](length=len(triangles), fill=-1)
    # A chart holds one face, and a face covers one cell, at least.
    for at in range(len(triangles)):  # pragma: no branch
        var box = _Bounds()
        for corner in range(3):  # pragma: no branch
            box.add(uv[Int(triangles[at][corner])])
        var low = (box.low - bounds.low) / cell
        var high = (box.high - bounds.low) / cell
        for x in range(  # pragma: no branch
            Int(floor(low[0])), Int(floor(high[0])) + 1
        ):
            for y in range(  # pragma: no branch
                Int(floor(low[1])), Int(floor(high[1])) + 1
            ):
                ref here = cells[x * rows + y]
                for other in here:
                    if seen[other] == at:
                        continue
                    seen[other] = at
                    if _overlap(uv, triangles[at], triangles[other], epsilon):
                        return True
                here.append(at)
    return False


def _overlap(uv: List[_P2], a: _Tri, b: _Tri, epsilon: Float64) -> Bool:
    """Return whether two triangles share an inside. A shared edge or corner
    does not count."""
    # Two triangles of three sides and three corners each.
    for which in range(2):  # pragma: no branch
        var triangle = a if which == 0 else b
        for side in range(3):  # pragma: no branch
            var p = uv[Int(triangle[side])]
            var q = uv[Int(triangle[(side + 1) % 3])]
            var x = p[1] - q[1]
            var y = q[0] - p[0]
            var low = _P2(inf[DType.float64]())
            var high = _P2(-inf[DType.float64]())
            for corner in range(3):  # pragma: no branch
                var one = uv[Int(a[corner])]
                var two = uv[Int(b[corner])]
                var reach = _P2(
                    one[0] * x + one[1] * y, two[0] * x + two[1] * y
                )
                low = min(low, reach)
                high = max(high, reach)
            if min(high[0], high[1]) - max(low[0], low[1]) <= epsilon * sqrt(
                x * x + y * y
            ):
                return False
    return True


def _align(mut uv: List[_P2]):
    """Turn a chart to its long axis when that takes a smaller rectangle,
    three.js's `alignChart`."""
    var middle = _P2(0)
    # A chart holds one vertex at least.
    for point in uv:  # pragma: no branch
        middle += point
    middle = middle / Float64(len(uv))
    var xx = Float64(0)
    var yy = Float64(0)
    var xy = Float64(0)
    for point in uv:  # pragma: no branch
        var away = point - middle
        xx += away[0] * away[0]
        yy += away[1] * away[1]
        xy += away[0] * away[1]
    var angle = 0.5 * atan2(2 * xy, xx - yy)
    var cosine = cos(angle)
    var sine = sin(angle)
    var turned = List[_P2](capacity=len(uv))
    for point in uv:  # pragma: no branch
        turned.append(
            _P2(
                cosine * point[0] + sine * point[1],
                -sine * point[0] + cosine * point[1],
            )
        )
    var before = _bounds_of(uv).size()
    var after = _bounds_of(turned).size()
    if after[0] * after[1] < before[0] * before[1]:
        uv = turned^


def _pack(
    charts: List[_Chart], settings: _Settings, density: Float64
) -> List[PackedBox]:
    """Return a place for each chart at one density, or an empty list if
    they do not fit."""
    # Half a pixel past the gutter keeps the texel centers inside.
    var border = settings.padding + 0.5
    var boxes = List[PackedBox](capacity=len(charts))
    for index in range(len(charts)):  # pragma: no branch
        var width = ceil(charts[index].width * density + border * 2)
        var height = ceil(charts[index].height * density + border * 2)
        boxes.append(PackedBox(width, height, 0, 0, index))
    var used = potpack(boxes)
    if used.w > settings.resolution or used.h > settings.resolution:
        if not _pack_shelves(boxes, settings.resolution):
            boxes.clear()
    return boxes^


def _pack_charts(
    mut charts: List[_Chart], settings: _Settings
) -> Optional[Float64]:
    """Place every chart, and return the density, or none if they do not
    fit, three.js's `packCharts`."""
    if len(charts) == 0:
        return 0.0
    var density = settings.density
    var boxes = List[PackedBox]()
    if density > 0:
        boxes = _pack(charts, settings, density)
    if len(boxes) == 0:
        var area = Float64(0)
        for index in range(len(charts)):  # pragma: no branch
            area += charts[index].width * charts[index].height
        var low = Float64(0)
        var high = settings.resolution / sqrt(area)
        for _ in range(_PACK_STEPS):  # pragma: no branch
            var middle = (low + high) * 0.5
            var trial = _pack(charts, settings, middle)
            if len(trial) > 0:
                low = middle
                boxes = trial^
            else:
                high = middle
        density = low
        if len(boxes) == 0:
            return None
    for box in boxes:  # pragma: no branch
        charts[box.index].box = AtlasChart(box.x, box.y, box.w, box.h)
    return density


def _pack_shelves(mut boxes: List[PackedBox], resolution: Float64) -> Bool:
    """Place the boxes on shelves of the atlas's width, and return whether
    they fit. `potpack` picks its own width, which can be too wide."""
    # Each shelf: where its next box goes, its foot and its height.
    var shelves = List[_P3]()
    var height = Float64(0)
    for index in range(len(boxes)):  # pragma: no branch
        var wide = boxes[index].w
        var tall = boxes[index].h
        if wide > resolution or tall > resolution:
            return False
        var best = -1
        for at in range(len(shelves)):
            # `potpack` leaves the tallest box first, so each shelf is tall
            # enough.
            if shelves[at][0] + wide <= resolution and (
                best == -1 or shelves[at][0] > shelves[best][0]
            ):
                best = at
        if best == -1:
            if height + tall > resolution:
                return False
            best = len(shelves)
            shelves.append(_P3(0, height, tall, 0))
            height += tall
        boxes[index].x = shelves[best][0]
        boxes[index].y = shelves[best][1]
        shelves[best][0] += wide
    return True


def _validate(
    mut chart: _Chart,
    records: List[_Record],
    settings: _Settings,
    density: Float64,
) -> Bool:
    """Round a chart to `Float32`, and return whether it is still good
    without the faces that the rounding loses, three.js's
    `validateFloat32Chart`."""
    var corner = _P2(chart.box.x, chart.box.y) + settings.padding + 0.5
    chart.output.clear()
    # A chart holds one vertex and one face at least.
    for point in chart.uv:  # pragma: no branch
        var placed = (corner + point * density) / settings.resolution
        chart.output.append(placed.cast[DType.float32]().cast[DType.float64]())
    var limits = settings
    limits.max_stretch = settings.max_stretch * (1 + 5e-4)
    limits.max_area_ratio = settings.max_area_ratio * (1 + 5e-4)
    # Each pass starts again, so a face can come back at another density.
    for at in range(len(chart.dropped)):  # pragma: no branch
        chart.dropped[at] = False
    if _check_chart(
        chart.positions,
        chart.triangles,
        chart.output,
        chart.world_area,
        limits,
    ):
        return True
    var kept = List[_Tri]()
    var world_area = chart.world_area
    for at in range(len(chart.triangles)):  # pragma: no branch
        var triangle = chart.triangles[at]
        ref face = records[chart.record].faces[chart.faces[at]]
        var lost = len(chart.triangles) == 1
        if not lost and face.area * density * density < 1:
            lost = not _check_chart(
                chart.positions, [triangle], chart.output, face.area, limits
            )
        if lost:
            chart.dropped[at] = True
            world_area -= face.area
        else:
            kept.append(triangle)
    return len(kept) == 0 or Bool(
        _check_chart(chart.positions, kept, chart.output, world_area, limits)
    )


def _rebuild(
    original: BufferGeometry,
    record: _Record,
    charts: List[_Chart],
    attribute: String,
    mut source: List[Int],
) raises -> BufferGeometry:
    """Return the geometry with one vertex for each chart that a vertex is
    in, three.js's `rebuildGeometry`. `source` gets the vertex that each new
    vertex copies."""
    # A face left out collapses onto the coordinate of a neighbor, to read
    # the light beside it, and not the gutter of some chart.
    var near = Dict[Int, _P2]()
    for face in range(len(record.faces)):
        var which = record.face_charts[face]
        if which == -1:
            continue
        for corner in range(3):  # pragma: no branch
            var vertex = Int(record.faces[face].vertices[corner])
            var place = charts[which].places[record.vertex_keys[vertex]]
            near[Int(record.faces[face].welds[corner])] = charts[which].output[
                place
            ]
    var lookup = Dict[_Key, Int]()
    var values = List[Float32]()
    var index = List[Int](capacity=len(record.faces) * 3)
    for face in range(len(record.faces)):
        var which = record.face_charts[face]
        var fallback = _P2(0)
        if which == -1:
            for corner in range(3):
                var found = near.get(Int(record.faces[face].welds[corner]))
                if found:
                    fallback = found.value()
                    break
        for corner in range(3):  # pragma: no branch
            var vertex = Int(record.faces[face].vertices[corner])
            var at = fallback
            var key = _Key(Int64(vertex), -1, _bits(at[0]), _bits(at[1]))
            if which != -1:
                at = charts[which].output[
                    charts[which].places[record.vertex_keys[vertex]]
                ]
                key = _Key(Int64(vertex), Int64(which), 0, 0)
            var next = len(source)
            var slot = lookup.setdefault(key, next)
            if slot == next:
                source.append(vertex)
                values.append(Float32(at[0]))
                values.append(Float32(at[1]))
            index.append(slot)

    var built = BufferGeometry()
    built.name = original.name
    built.user_data = original.user_data.copy()
    built.draw_range = original.draw_range
    built.groups = original.groups.copy()
    # A mesh has positions, so there is one attribute at least.
    for at in range(original.attribute_count()):  # pragma: no branch
        built.set_attribute(
            original.names[at], original.values[at].gather(source)
        )
    original.gather_morphs_into(built, source)
    built.set_index(index^)
    built.set_attribute(attribute, BufferAttribute(values^, 2))
    if attribute == UV and built.has_attribute(TANGENT):
        built.delete_attribute(TANGENT)
    return built^


def _solve_lscm(
    positions: List[_P3], triangles: List[_Tri], start: List[_P2]
) -> Optional[List[_P2]]:
    """Return the least squares conformal map of a chart, or none on
    failure, three.js's `solveLSCM`.

    A conjugate gradient solver finds it, with the diagonal as its
    preconditioner. Two vertices stay where they are, since a map that is
    turned, moved or scaled is just as conformal.
    """
    var first = 0
    # A chart holds three vertices at least.
    for vertex in range(1, len(start)):  # pragma: no branch
        if start[vertex][0] < start[first][0]:
            first = vertex
    var second = 0
    var distance = Float64(0)
    for vertex in range(len(start)):  # pragma: no branch
        var away = start[vertex] - start[first]
        var apart = away[0] * away[0] + away[1] * away[1]
        if apart > distance:
            distance = apart
            second = vertex
    if distance == 0:
        return None
    var count = len(positions) * 2
    var fixed = List[Bool](length=count, fill=False)
    fixed[first * 2] = True
    fixed[first * 2 + 1] = True
    fixed[second * 2] = True
    fixed[second * 2 + 1] = True

    # Two rows a triangle, of six columns and six values each.
    var columns = List[Int](capacity=len(triangles) * 12)
    var values = List[Float64](capacity=len(triangles) * 12)
    for triangle in triangles:  # pragma: no branch
        var frame = _frame(positions, triangle)
        # Each face has an area, or no chart would hold it.
        var weight = sqrt(frame.length * frame.y * 0.5)
        var twice = frame.length * frame.y
        var gx = _P3(-1 / frame.length, 1 / frame.length, 0, 0)
        var gy = _P3(
            (frame.x - frame.length) / twice, -frame.x / twice, 1 / frame.y, 0
        )
        for row in range(2):  # pragma: no branch
            for corner in range(3):  # pragma: no branch
                columns.append(Int(triangle[corner]) * 2)
                columns.append(Int(triangle[corner]) * 2 + 1)
                if row == 0:
                    values.append(gx[corner] * weight)
                    values.append(-gy[corner] * weight)
                else:
                    values.append(gy[corner] * weight)
                    values.append(gx[corner] * weight)

    var diagonal = List[Float64](length=count, fill=0)
    var right = List[Float64](length=count, fill=0)
    for row in range(0, len(columns), 6):  # pragma: no branch
        var offset = Float64(0)
        for at in range(row, row + 6):  # pragma: no branch
            var column = columns[at]
            if fixed[column]:
                offset += values[at] * start[column // 2][column % 2]
        for at in range(row, row + 6):  # pragma: no branch
            var column = columns[at]
            if not fixed[column]:
                diagonal[column] += values[at] * values[at]
                right[column] -= values[at] * offset

    var solution = List[Float64](length=count, fill=0)
    for column in range(count):  # pragma: no branch
        if not fixed[column]:
            solution[column] = start[column // 2][column % 2]
    var product = List[Float64](length=count, fill=0)
    _multiply(columns, values, solution, product)
    var residual = List[Float64](length=count, fill=0)
    var direction = List[Float64](length=count, fill=0)
    var power = Float64(0)
    for column in range(count):  # pragma: no branch
        residual[column] = right[column] - product[column]
        # A fixed vertex has no diagonal, so it never moves.
        if diagonal[column] > 0:
            direction[column] = residual[column] / diagonal[column]
        power += residual[column] * direction[column]
    var tolerance = power * 1e-12
    # A chart holds three vertices at least.
    for _ in range(min(count, _SOLVER_STEPS)):  # pragma: no branch
        if not (power > tolerance and power > 1e-24):
            break
        _multiply(columns, values, direction, product)
        var denominator = Float64(0)
        for column in range(count):  # pragma: no branch
            denominator += direction[column] * product[column]
        # Two fixed vertices leave one solution, so this is above zero. A
        # step that rounding spoils gives a map that `_check_chart` refuses.
        var alpha = power / denominator
        var next = Float64(0)
        for column in range(count):  # pragma: no branch
            solution[column] += alpha * direction[column]
            residual[column] -= alpha * product[column]
            if diagonal[column] > 0:
                next += residual[column] * residual[column] / diagonal[column]
        var beta = next / power
        for column in range(count):  # pragma: no branch
            var step = Float64(0)
            if diagonal[column] > 0:
                step = residual[column] / diagonal[column]
            direction[column] = step + beta * direction[column]
        power = next

    var out = List[_P2](capacity=len(start))
    for vertex in range(len(start)):  # pragma: no branch
        if fixed[vertex * 2]:
            out.append(start[vertex])
        else:
            out.append(_P2(solution[vertex * 2], solution[vertex * 2 + 1]))
    return out^


def _multiply(
    columns: List[Int],
    values: List[Float64],
    input: List[Float64],
    mut output: List[Float64],
):
    """Write the matrix's square times a vector. The entries of the fixed
    vertices are zero in `input`, and nothing reads them in `output`."""
    for at in range(len(output)):  # pragma: no branch
        output[at] = 0
    for row in range(0, len(columns), 6):  # pragma: no branch
        var sum = Float64(0)
        for at in range(row, row + 6):  # pragma: no branch
            sum += values[at] * input[columns[at]]
        for at in range(row, row + 6):  # pragma: no branch
            output[columns[at]] += values[at] * sum
