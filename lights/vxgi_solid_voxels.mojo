# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""The sub-voxels inside a scene's closed meshes: `computeSolidVoxels` of
three.js r188's `examples/jsm/lighting/vxgi/VXGISceneCollector.js`, after
Schwarz and Seidel, "Fast Parallel Surface and Solid Voxelization on GPUs",
2010.

Voxelization marks only the surface of a mesh. A cone that starts near the
place where two objects touch can start inside one of them, and it then
sees the light on the far side. The interior of a closed mesh is thus
opaque too.

**Which meshes are solid.** Every material of the mesh must be visible,
opaque and single-sided, with no alpha test. Every edge of the geometry
must belong to an even number of triangles, with the vertices at one place
taken as one vertex. The triangles must face outwards.

**How an interior is found.** Each row of sub-voxels along x is a ray
through the centers of the sub-voxels. The sub-voxels between its first
and second crossings of the surface are inside, then those between its
third and fourth, and so on. An edge that two triangles share belongs to
one of them, so a ray through it crosses once.
"""

from core.assets import Assets
from core.buffer_geometry import BufferGeometry, POSITION
from core.layers import Layers
from core.scene import Scene
from lights.vxgi_cone_tracer import VxgiGrid
from lights.vxgi_scene_collector import (
    _Placed,
    _stream_length,
    _voxelizable,
)
from materials.material import FRONT_SIDE, Material
from math.matrix4 import Matrix4
from math.vector3 import Vector3
from std.math import ceil, floor, isfinite, max, min

# How many steps an axis of a geometry's box has when two vertices are
# compared, three.js's `POSITION_QUANTIZATION`.
comptime POSITION_QUANTIZATION = 131072

# A row's or an edge's key packs its numbers this many bits apart. Each
# quantized coordinate is below two to this power.
comptime _KEY_SHIFT = 20


@fieldwise_init
struct _Place(ImplicitlyCopyable):
    """A corner in sub-voxels, in double precision as in three.js."""

    var x: Float64
    var y: Float64
    var z: Float64

    def is_finite(self) -> Bool:
        """Return True if no coordinate is infinite or not a number."""
        return isfinite(self.x + self.y + self.z)


def is_solid_material(material: Material) -> Bool:
    """Return True if a material draws an opaque, single-sided surface:
    three.js's `hasSolidMaterials`, for one material.

    Args:
        material: The material.

    Returns:
        Whether a closed mesh of it hides what is inside.
    """
    return (
        material.visible
        and material.side == FRONT_SIDE
        and not material.transparent
        and not material.alpha_test > 0
    )


def _corner(geometry: BufferGeometry, slot: Int) -> Int:
    """Return the vertex in one slot of a geometry's triangle stream."""
    if geometry.is_indexed():
        return geometry.index[slot]
    return slot


def is_closed(geometry: BufferGeometry) raises -> Bool:
    """Return True if every edge of a geometry belongs to an even number of
    triangles: three.js's `isClosed`. Vertices at one place are one vertex,
    so a seam of the texture coordinates does not open the surface.

    Args:
        geometry: The geometry.

    Returns:
        Whether the surface is closed. A geometry with a position that is
        not finite is not.

    Raises:
        Error: If the geometry has no positions or an index past them.
    """
    ref positions = geometry.attribute_view(POSITION)
    var count = positions.count()
    var low = Vector3(0, 0, 0)
    var high = low
    for vertex in range(count):
        var place = positions.vector3(vertex)
        if vertex == 0:
            low = place
            high = place
        low.min(place)
        high.max(place)
    var size = high - low
    if not isfinite(size.x + size.y + size.z):
        return False
    var steps = Float64(POSITION_QUANTIZATION)
    var scale_x = steps / max(Float64(size.x), 1e-9)
    var scale_y = steps / max(Float64(size.y), 1e-9)
    var scale_z = steps / max(Float64(size.z), 1e-9)
    var ids = List[Int](capacity=count)
    var seen = Dict[Int, Int]()
    for vertex in range(count):
        var place = positions.vector3(vertex)
        # `Math.round`, which rounds a half up.
        var x = Int(floor(Float64(place.x - low.x) * scale_x + 0.5))
        var y = Int(floor(Float64(place.y - low.y) * scale_y + 0.5))
        var z = Int(floor(Float64(place.z - low.z) * scale_z + 0.5))
        var key = ((x << _KEY_SHIFT) | y) << _KEY_SHIFT | z
        ids.append(seen.setdefault(key, vertex))
    var odd = Dict[Int, Bool]()
    var open = 0
    for triangle in range(_stream_length(geometry) // 3):
        var corners: List[Int] = [
            ids[_corner(geometry, 3 * triangle)],
            ids[_corner(geometry, 3 * triangle + 1)],
            ids[_corner(geometry, 3 * triangle + 2)],
        ]
        if (
            corners[0] == corners[1]
            or corners[1] == corners[2]
            or corners[2] == corners[0]
        ):
            continue
        for side in range(3):  # pragma: no branch
            var a = corners[side]
            var b = corners[(side + 1) % 3]
            var key = min(a, b) * count + max(a, b)
            var now = not odd.get(key, False)
            odd[key] = now
            open += 1 if now else -1
    return open == 0


def faces_outwards(geometry: BufferGeometry) raises -> Bool:
    """Return True if the triangles of a closed geometry face outwards:
    three.js's `facesOutwards`, a signed volume above zero.

    Args:
        geometry: The geometry.

    Returns:
        Whether they do. A geometry of no triangles has no volume.

    Raises:
        Error: If the geometry has no positions or an index past them.
    """
    ref positions = geometry.attribute_view(POSITION)
    var volume = Float64(0)
    for triangle in range(_stream_length(geometry) // 3):
        var first = positions.vector3(0)
        var a = positions.vector3(_corner(geometry, 3 * triangle)) - first
        var b = positions.vector3(_corner(geometry, 3 * triangle + 1)) - first
        var c = positions.vector3(_corner(geometry, 3 * triangle + 2)) - first
        b.cross(c)
        volume += Float64(a.dot(b))
    return volume > 0


def _edge(a: _Place, b: _Place, y: Float64, z: Float64) -> Float64:
    """Return the edge function from `a` to `b` at a point of the yz plane,
    three.js's `edgeFunction`. The corners are taken from the point, so an
    edge gives exactly opposite numbers to its two triangles."""
    return (a.y - y) * (b.z - z) - (a.z - z) * (b.y - y)


def _inside(weight: Float64, a: _Place, b: _Place) -> Bool:
    """Return True if a point is inside an edge, three.js's `isInside`. A
    point on the edge belongs to one of its two triangles."""
    if weight != 0:
        return weight > 0
    var rise = b.z - a.z
    return rise < 0 or (rise == 0 and b.y > a.y)


def _sub_voxel_place(
    matrix: Matrix4, corner: Vector3, grid: VxgiGrid
) -> _Place:
    """Return a corner in the world, in sub-voxels from the grid's corner."""
    var world = matrix.transform_point(corner)
    var scale = 2 / Float64(grid.voxel_size)
    return _Place(
        (Float64(world.x) - Float64(grid.bounds_min.x)) * scale,
        (Float64(world.y) - Float64(grid.bounds_min.y)) * scale,
        (Float64(world.z) - Float64(grid.bounds_min.z)) * scale,
    )


struct _Rows(Movable):
    """The crossings of each row of sub-voxels along x."""

    # Each row's place in `crossings`, by `j + k * tall`.
    var slots: Dict[Int, Int]
    var rows: List[Int]
    var crossings: List[List[Float64]]

    def __init__(out self):
        """Make an empty set."""
        self.slots = Dict[Int, Int]()
        self.rows = List[Int]()
        self.crossings = List[List[Float64]]()

    def add(mut self, row: Int, x: Float64) raises:
        """Add one crossing to a row."""
        var slot = self.slots.setdefault(row, len(self.rows))
        if slot == len(self.rows):
            self.rows.append(row)
            self.crossings.append(List[Float64]())
        self.crossings[slot].append(x)


def _cross_triangle(
    mut rows: _Rows, a: _Place, first: _Place, second: _Place, grid: VxgiGrid
) raises:
    """Add where one triangle crosses each row of sub-voxels."""
    if not (a.is_finite() and first.is_finite() and second.is_finite()):
        return
    var b = first
    var c = second
    var area = _edge(a, b, c.y, c.z)
    if area == 0:
        return
    if area < 0:
        b = second
        c = first
    var tall = grid.size_y * 2
    var deep = grid.size_z * 2
    # Held inside the grid before the numbers become integers.
    var j0 = max(ceil(min(a.y, min(b.y, c.y)) - 0.5), 0)
    var j1 = min(floor(max(a.y, max(b.y, c.y)) - 0.5), Float64(tall - 1))
    var k0 = max(ceil(min(a.z, min(b.z, c.z)) - 0.5), 0)
    var k1 = min(floor(max(a.z, max(b.z, c.z)) - 0.5), Float64(deep - 1))
    if j0 > j1 or k0 > k1:
        return
    for k in range(Int(k0), Int(k1) + 1):  # pragma: no branch
        for j in range(Int(j0), Int(j1) + 1):  # pragma: no branch
            var y = Float64(j) + 0.5
            var z = Float64(k) + 0.5
            var wa = _edge(b, c, y, z)
            var wb = _edge(c, a, y, z)
            var wc = _edge(a, b, y, z)
            if _inside(wa, b, c) and _inside(wb, c, a) and _inside(wc, a, b):
                rows.add(
                    j + k * tall,
                    (wa * a.x + wb * b.x + wc * c.x) / (wa + wb + wc),
                )


def _fill_interior(
    mut target: List[Int32],
    geometry: BufferGeometry,
    matrix: Matrix4,
    grid: VxgiGrid,
) raises:
    """Mark the sub-voxels between the pairs of crossings of each row:
    three.js's `fillInterior`."""
    ref positions = geometry.attribute_view(POSITION)
    var rows = _Rows()
    for triangle in range(_stream_length(geometry) // 3):  # pragma: no branch
        var slot = 3 * triangle
        _cross_triangle(
            rows,
            _sub_voxel_place(
                matrix, positions.vector3(_corner(geometry, slot)), grid
            ),
            _sub_voxel_place(
                matrix, positions.vector3(_corner(geometry, slot + 1)), grid
            ),
            _sub_voxel_place(
                matrix, positions.vector3(_corner(geometry, slot + 2)), grid
            ),
            grid,
        )
    var tall = grid.size_y * 2
    var wide = Float64(grid.size_x * 2)
    for slot in range(len(rows.rows)):
        ref crossings = rows.crossings[slot]
        if len(crossings) % 2 != 0:
            continue
        sort(crossings)
        var j = rows.rows[slot] % tall
        var k = rows.rows[slot] // tall
        var offset = grid.size_x * (j // 2 + grid.size_y * (k // 2))
        var row_bits = ((j & 1) << 1) | ((k & 1) << 2)
        for pair in range(len(crossings) // 2):  # pragma: no branch
            var i0 = max(ceil(crossings[2 * pair] - 0.5), 0)
            var i1 = min(ceil(crossings[2 * pair + 1] - 0.5), wide)
            if not i0 < i1:
                continue
            for i in range(Int(i0), Int(i1)):  # pragma: no branch
                var voxel = offset + i // 2
                target[voxel] = target[voxel] | Int32(1 << ((i & 1) | row_bits))


def compute_solid_voxels(
    scene: Scene, assets: Assets, grid: VxgiGrid, layers: Layers
) raises -> List[Int32]:
    """Return the sub-voxels inside a scene's closed meshes: three.js's
    `computeSolidVoxels`. See the module docstring.

    Args:
        scene: The scene. It must be current.
        assets: Where its geometries and materials are.
        grid: The grid to fill.
        layers: The layers a node must share one of.

    Returns:
        Eight bits for each voxel of level zero, as `sub_voxel_bit` numbers
        them.

    Raises:
        Error: If the scene is stale, or a mesh names a geometry or a
            material that is not there, or an index past its positions.
    """
    var target = List[Int32](length=grid.level_count(0), fill=0)
    # Whether each geometry read so far is closed and faces outwards.
    var known = Dict[Int, Bool]()
    var placed = _Placed(scene)
    for id in _voxelizable(scene, placed, layers):
        var matrix = scene.world_matrix(id)
        for which in placed.meshes[id.value]:
            ref mesh = scene.meshes[which]
            var solid = True
            if mesh.is_multi_material():
                for worn in mesh.materials:  # pragma: no branch
                    solid = solid and is_solid_material(
                        assets.materials.get(worn)
                    )
            else:
                solid = is_solid_material(assets.materials.get(mesh.material))
            ref geometry = assets.geometries.get(mesh.geometry)
            if solid and _is_solid(known, mesh.geometry.value, geometry):
                _fill_interior(target, geometry, matrix, grid)
        for which in placed.skinned[id.value]:
            ref skinned = scene.skinned_meshes[which]
            ref geometry = assets.geometries.get(skinned.geometry)
            if is_solid_material(
                assets.materials.get(skinned.material)
            ) and _is_solid(known, skinned.geometry.value, geometry):
                _fill_interior(target, geometry, matrix, grid)
        for which in placed.instanced[id.value]:
            ref group = scene.instanced_meshes[which]
            ref geometry = assets.geometries.get(group.geometry)
            if not is_solid_material(
                assets.materials.get(group.material)
            ) or not _is_solid(known, group.geometry.value, geometry):
                continue
            for instance in group.matrices:
                _fill_interior(target, geometry, matrix * instance, grid)
    return target^


def _is_solid(
    mut known: Dict[Int, Bool], id: Int, geometry: BufferGeometry
) raises -> Bool:
    """Return whether a geometry is closed and faces outwards, worked out
    once for each geometry."""
    if id not in known:
        known[id] = is_closed(geometry) and faces_outwards(geometry)
    return known[id]
