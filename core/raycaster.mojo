# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Picking, from three.js `src/core/Raycaster.js` and `Mesh.raycast`.

A raycaster carries a `Ray` through a scene and reports every mesh it
meets, nearest first: which thing a click landed on, and where. It is the
question a renderer answers backwards. The renderer takes every triangle
to the screen and asks which pixels it covers; the raycaster takes one
pixel back into the world and asks which triangles it passes through.

**Set it from a camera.** `set_from_camera` takes a point on the image in
normalized device coordinates, -1 to 1 each way with y up, as three.js's
does, and `set_from_pixel` takes a pixel of an image of a given size, y
counted down from the top as `Framebuffer` counts it. A perspective
camera's ray leaves the camera's own position toward the point, so that
distances are measured from the eye; an orthographic camera's leaves the
point's place on the camera's own plane down the view direction, so that
every ray is parallel. Both are three.js's. Which the camera is, is read
off its projection matrix: one that keeps `w` at one does not diverge.

**How a mesh is tested.** The geometry's bounding sphere, carried to
world space, is tested first, and a mesh the ray misses wholly costs
nothing more. The ray is then carried into the mesh's own space by the
inverse of its world matrix, tested against the local bounding box, and
then against every triangle, honoring the material's side: what the
renderer would draw, the raycaster hits, and a `FRONT_SIDE` mesh is not
picked through its back. A mirrored mesh needs no special case here,
where the renderer needed one: the inverse of a reflection reflects the
ray, and the triangles are met as they were wound. A hit's point and
distance are in world space, and a hit nearer than `near` or further than
`far` is dropped. three.js's `Mesh.raycast`, step for step.

**Several materials.** A mesh that wears a material list is picked
group by group, each group with the side of the material it wears, as
three.js's `Mesh.raycast` reads the groups. A group whose material index
is past the end of the list is not picked, as it is not drawn. A hit's
`mesh.material` is the material of the group struck, and its
`face.material_index` the group's index, three.js's `face.materialIndex`.

**Layers.** A raycaster has layers as a camera has, three.js's
`Raycaster.layers`, and a mesh whose node shares none is not tested.
Layer zero alone by default, as everywhere.

**Hidden nodes.** A node that is not shown is not tested either: one
hidden itself, or one under a hidden parent. three.js's `Raycaster` tests
only the layers, so it picks hidden objects too. To pick something that
is not drawn, keep its node shown and turn its material's `visible` off.
Neither raycaster reads that flag.

The two distances are `Length`s: this is the edge of the API, where the
units live, and a bare number here does not compile. The ray inside holds
meters, as the math does.

## What it sees

The mesh as it is drawn, not as it was modelled. A mesh wearing a morph
target is picked where the target has carried it, because both this and
`Renderer.prepare` ask `core.deform` the same question. They did not always:
rendering wore the targets and picking did not, so the drawn shape could
not be hit and the modelled one could be hit where nothing was.

**Groups and levels.** An instanced mesh is picked instance by instance,
each at the node's transform times its own, and the hit says which in
`instance`, three.js's `instanceId`; a batched mesh the same, with each
instance's own geometry, three.js's `batchId`. An LOD is picked on the
level its distance from the ray's origin picks, with the shown level's
hysteresis, three.js's `LOD.raycast` through `getObjectForDistance`, and
`instance` says which level. A hit's `kind` says which of the scene's lists `index` counts in,
and `mesh` is the shape struck as a `Mesh`: its node, geometry and
material, whatever list it came from.

**Rigs.** A skinned mesh is picked where its bones have carried it, as
the renderer draws it: `core.deform.skin_pose` reads the posed bones and
`skin_carriers` moves each vertex, in both. three.js's
`SkinnedMesh.raycast` does the same.

**Displacement.** A mesh whose material names a displacement map is
picked where the map has moved it, by `core.deform.displaced_positions`,
the call the renderer draws it with. three.js's `Mesh.raycast` reads the
geometry and not the map, so it picks the surface as it was modelled.

**Lines, points and sprites.** A line is met where the ray passes within
`line_threshold` of one of its segments, three.js's `params.Line.threshold`,
and points where it passes within `points_threshold` of a point,
`params.Points.threshold`. Both are a meter by default, as in three.js, so
set them to what a pointer should reach. As in three.js since r188, the
gap is measured in the object's own space, against the threshold over the
largest scale of the world matrix. So the threshold is a gap in the world
along the axis with the largest scale. Before that,
the ray must meet the bounding sphere grown by the threshold as it is, as
in three.js. A sprite is
met on its two triangles, laid flat to the camera as the renderer lays
them, so a sprite needs the camera that `set_from_camera` records. None
of the three has a face, so a hit's `normal` is zero, as three.js gives no
`face`. `triangle` says which segment, point or half of the sprite was
struck.

**What a mesh hit carries.** three.js's record, field for field. A hit on
a mesh of any kind has a `face`: the three vertices of the triangle
struck, its normal and its material index. It has a `barycoord`, the
point's weights on those three corners, and the `uv`, `uv1` and
`vertex_normal` the geometry's attributes give there, where it has them.
`vertex_normal` is three.js's `normal`: interpolated, not normalized, and
turned to face the ray. It and `face.normal` are in the mesh's own space,
as three.js gives them. `normal`, the port's own, is the face's front in
world space. A sprite's hit has a `uv` too, and a wide line's has a
`point_on_line`.

**Wide lines.** A `LineSegments2` is picked by `intersect_wide_line`,
three.js's `LineSegments2.raycast`: a segment is struck when the ray
passes within half the line's width of it, measured in the world or on the
image as the width is. A width on the image needs a camera and an image
size, which `intersect_scene` does not have, so it leaves wide lines out.

## Numerical range correction

Finite norm-dependent directions and lengths use scale-safe arithmetic.
Extreme finite results can differ from direct three.js r180 arithmetic.
See `docs/wiki/Norm-consumers.md` for the changed operations, retained
limits, and explicit zero and nonfinite rules.
"""

from core.ordinal import require_index_in_count, require_non_negative
from math.norm import length2, squared_length2, _ordinary_squared

from math.triangle_normal import normal_or_zero

from cameras.camera import Camera
from core.assets import Assets
from core.deform import (
    displaced_positions,
    morphed_normals,
    morphed_positions,
    skin_carriers,
    skin_pose,
    sphere_of,
)
from core.extent import require_positive_extent
from core.layers import Layers
from core.buffer_geometry import (
    BufferGeometry,
    GeometryGroup,
    MaterialIndex,
    NORMAL,
    POSITION,
    UV,
    UV1,
)
from core.buffer_attribute import BufferAttribute
from core.scene import (
    Scene,
    require_instanced_mesh,
    require_lod_index,
    require_mesh,
)
from math.ray_query import RayQuery
from math.bounds import Sphere
from math.matrix4 import Matrix4
from math.ray import Ray
from math.triangle import Triangle
from math.vector2 import Vector2
from math.utils import mix_delta
from math.vector3 import Vector3
from math.sort_utils import radix_sort
from core.geometry_store import GeometryId
from materials.material import BACK_SIDE, FRONT_SIDE, MaterialId
from objects.line import SEGMENTS, segment_count, segment_ends
from objects.line_segments2 import drawn_segments
from objects.mesh import Mesh
from objects.sprite import sprite_place, sprite_span
from std.math import inf, isnan, max, min
from std.memory import bitcast
from units.si import Length, METER


@fieldwise_init
struct HitKind(Equatable, ImplicitlyCopyable, Writable):
    """Which of the scene's lists a hit's `index` counts in, as a type
    rather than a bare int.

    The same argument as `objects.line.LineMode`: nine small integers
    that mean nine different lists must not be interchangeable, and the
    type stops a bare integer at compile time. `is_valid` stops
    `HitKind(9)`.
    """

    var value: Int

    def is_valid(self) -> Bool:
        """Return True if this is one of the nine named kinds."""
        return (
            self.value >= MESH_HIT.value and self.value <= WIDE_LINE_HIT.value
        )


# `index` counts in `scene.meshes`, and `instance` is -1.
comptime MESH_HIT = HitKind(0)
# `index` counts in `scene.instanced_meshes`, and `instance` is which
# instance: three.js's `instanceId`.
comptime INSTANCED_HIT = HitKind(1)
# `index` counts in `scene.batched_meshes`, and `instance` is which
# instance: three.js's `batchId`.
comptime BATCHED_HIT = HitKind(2)
# `index` counts in `scene.lods`, and `instance` is which level was struck.
comptime LOD_HIT = HitKind(3)
# `index` counts in `scene.skinned_meshes`, and `instance` is -1.
comptime SKINNED_HIT = HitKind(4)
# `index` counts in `scene.lines`, `instance` is -1, and `triangle` is
# which segment.
comptime LINE_HIT = HitKind(5)
# `index` counts in `scene.points`, `instance` is -1, and `triangle` is
# which point: three.js's `index`.
comptime POINTS_HIT = HitKind(6)
# `index` counts in `scene.sprites`, `instance` is -1, and `triangle` is
# which of the two halves.
comptime SPRITE_HIT = HitKind(7)
# `index` counts in `scene.wide_lines`, `instance` is -1, and `triangle`
# is which segment was struck: three.js's `faceIndex` for a
# `LineSegments2`.
comptime WIDE_LINE_HIT = HitKind(8)


@fieldwise_init
struct HitFace(ImplicitlyCopyable):
    """The triangle a hit struck, three.js's `intersection.face`."""

    # Which vertices are its corners, through the index if there is one.
    var a: Int
    var b: Int
    var c: Int
    # Its unit normal, in the mesh's own space, from the corners as wound:
    # three.js's `Triangle.getNormal`. Zero for a triangle with no area.
    var normal: Vector3
    # Which of the mesh's materials it wears: the index of the group
    # struck on a mesh that wears a material list, and zero for a mesh of
    # one material, as three.js writes `face.materialIndex`.
    var material_index: MaterialIndex


struct Hit(ImplicitlyCopyable):
    """One place a ray meets a mesh, three.js's intersection record."""

    # How far along the ray, from its origin, in meters. What the hits are
    # sorted by.
    var distance: Float32
    # Where, in world space.
    var point: Vector3
    # The face's front, in world space and unit length: the normal of the
    # triangle as wound, whichever side the ray came from. A mirrored
    # mesh's is turned back, as the renderer turns its geometric normal.
    # Zero for a line, points or a sprite, which have no face.
    var normal: Vector3
    # Which of the scene's lists `index` counts in, and what `instance`
    # means there.
    var kind: HitKind
    var index: Int
    # Which instance of an instanced or batched mesh, or which level of an
    # LOD, was struck; -1 for a plain mesh.
    var instance: Int
    # The shape struck as a mesh: its node, its geometry and its material.
    # For a plain mesh, the mesh itself. A sprite names no geometry: its
    # `geometry` is -1.
    var mesh: Mesh
    # Which of the geometry's triangles, from zero; for a line, points or
    # a sprite, which segment, point or half.
    var triangle: Int
    # The texture coordinates at the point, three.js's `uv` and `uv1`:
    # mixed from the corners' by `barycoord`. None where the geometry has
    # no such attribute, and for a line or points.
    var uv: Optional[Vector2]
    var uv1: Optional[Vector2]
    # The geometry's normals mixed by `barycoord`, three.js's `normal`: in
    # the mesh's own space, not normalized, and turned to face the ray.
    # None where the geometry has no normals, and for anything but a mesh.
    var vertex_normal: Optional[Vector3]
    # The triangle struck, three.js's `face`. None for anything but a mesh.
    var face: Optional[HitFace]
    # The point's weights on the face's three corners, three.js's
    # `barycoord`. None for anything but a mesh.
    var barycoord: Optional[Vector3]
    # The point on a wide line's segment nearest the ray, three.js's
    # `pointOnLine`; `point` is on the ray. None for anything else.
    var point_on_line: Optional[Vector3]

    def __init__(
        out self,
        distance: Float32,
        point: Vector3,
        normal: Vector3,
        kind: HitKind,
        index: Int,
        instance: Int,
        mesh: Mesh,
        triangle: Int,
    ):
        """Create a hit that carries nothing beyond where it is and what it
        struck; the pickers fill in the rest.

        Args:
            distance: How far along the ray, in meters.
            point: Where, in world space.
            normal: The face's front in world space, or zero.
            kind: Which of the scene's lists `index` counts in.
            index: The position in that list.
            instance: Which instance or level, or -1.
            mesh: The shape struck.
            triangle: Which triangle, segment, point or half.
        """
        self.distance = distance
        self.point = point
        self.normal = normal
        self.kind = kind
        self.index = index
        self.instance = instance
        self.mesh = mesh
        self.triangle = triangle
        self.uv = None
        self.uv1 = None
        self.vertex_normal = None
        self.face = None
        self.barycoord = None
        self.point_on_line = None


def _barycoord(point: Vector3, a: Vector3, b: Vector3, c: Vector3) -> Vector3:
    """Return a point's weights on three corners, three.js's
    `Triangle.getBarycoord`, or zero for corners on one line, as three.js
    leaves its target."""
    var found = Triangle(a, b, c)._weights(point)
    return found.value() if Bool(found) else Vector3(0, 0, 0)


def _mixed_uv(
    attribute: BufferAttribute, corners: List[Int], weights: Vector3
) raises -> Vector2:
    """Return an attribute's first two numbers at three vertices, mixed by
    `weights`: three.js's `Triangle.getInterpolatedAttribute` for a
    `Vector2`.

    Args:
        attribute: The texture coordinates.
        corners: The three vertices.
        weights: Their weights.

    Returns:
        The mixed coordinates.

    Raises:
        Error: If a vertex is out of range or an item holds fewer than two
            numbers.
    """
    return (
        _uv_at(attribute, corners[0]) * weights.x
        + _uv_at(attribute, corners[1]) * weights.y
        + _uv_at(attribute, corners[2]) * weights.z
    )


def _uv_at(attribute: BufferAttribute, vertex: Int) raises -> Vector2:
    """Return an attribute's first two numbers at one vertex."""
    return Vector2(
        attribute.component(vertex, 0), attribute.component(vertex, 1)
    )


def _describe_face(
    mut hit: Hit,
    geometry: BufferGeometry,
    slot: Int,
    material_index: MaterialIndex,
    a: Vector3,
    b: Vector3,
    c: Vector3,
    point: Vector3,
    direction: Vector3,
    normals: List[Vector3],
) raises:
    """Fill in what three.js's `checkGeometryIntersection` adds to a mesh
    hit: `barycoord`, `uv`, `uv1`, `vertex_normal` and `face`.

    Args:
        hit: The hit to fill in.
        geometry: The geometry struck.
        slot: The first slot of the triangle in the triangle stream: a
            group need not start at a multiple of three.
        material_index: The index of the group struck, or zero for a mesh
            with one material, as three.js writes it.
        a: The triangle's first corner, in the mesh's own space, as picked.
        b: Its second.
        c: Its third.
        point: Where it was struck, in the mesh's own space.
        direction: The ray's direction, in the mesh's own space.
        normals: Which way each vertex faces as worn, or none for a mesh
            that wears nothing or has no normals.

    Raises:
        Error: If an index entry points past the last vertex, or an
            attribute's items are too short.
    """
    var corners: List[Int] = [
        geometry.vertex_at(slot),
        geometry.vertex_at(slot + 1),
        geometry.vertex_at(slot + 2),
    ]
    var weights = _barycoord(point, a, b, c)
    if geometry.has_attribute(UV):
        hit.uv = _mixed_uv(geometry.attribute_view(UV), corners, weights)
    if geometry.has_attribute(UV1):
        hit.uv1 = _mixed_uv(geometry.attribute_view(UV1), corners, weights)
    if geometry.has_attribute(NORMAL):
        var facing = List[Vector3]()
        if len(normals) == 0:
            ref modeled = geometry.attribute_view(NORMAL)
            for corner in range(3):  # pragma: no branch
                facing.append(modeled.vector3(corners[corner]))
        else:
            facing = [
                normals[corners[0]],
                normals[corners[1]],
                normals[corners[2]],
            ]
        var mixed = (
            facing[0] * weights.x
            + facing[1] * weights.y
            + facing[2] * weights.z
        )
        if mixed.dot(direction) > 0:
            mixed = -mixed
        hit.vertex_normal = mixed
    var front = Triangle(a, b, c).raw_normal()
    front.normalize()
    hit.face = HitFace(
        corners[0], corners[1], corners[2], front, material_index
    )
    hit.barycoord = weights


def _worn_vertex(
    geometry: BufferGeometry,
    worn: List[Vector3],
    slot: Int,
) raises -> Vector3:
    """Return the vertex one slot of the triangle stream reads, worn
    targets included.

    `worn` is empty for a mesh wearing nothing, and then this is the
    geometry's own position. It exists so the triangle loop reads the
    same whichever the mesh is. It counts by slot, as a group does.

    Args:
        geometry: The geometry being picked.
        worn: Every vertex once its targets are worn, or empty.
        slot: An index entry, or a vertex for a geometry without an index.

    Returns:
        The vertex, in the geometry's own space.

    Raises:
        Error: If the slot is outside the stream.
    """
    var vertex = geometry.vertex_at(slot)
    if len(worn) == 0:
        return geometry.attribute_view(String(POSITION)).vector3(vertex)
    return worn[vertex]


def require_image_extent(width: Int, height: Int) raises:
    """Refuse an image whose width or height is not positive.

    Nothing. The call returns when both sizes are positive.

    Args:
        width: The image width, in pixels.
        height: The image height, in pixels.

    Raises:
        Error: If the width or the height is not positive.
    """
    require_positive_extent(
        width, height, "An image has a positive width and height"
    )


struct Raycaster(ImplicitlyCopyable, RayQuery):
    """A ray with a range, that asks a scene what it meets."""

    var ray: Ray
    # Hits nearer than `near` or further than `far` are dropped.
    var near: Length
    var far: Length
    # Which layers this raycaster tests. A mesh on none of them is skipped.
    var layers: Layers
    # How near a line or a point the ray must pass to meet it, three.js's
    # `params.Line.threshold` and `params.Points.threshold`.
    var line_threshold: Length
    var points_threshold: Length
    # The camera `set_from_camera` last aimed through, three.js's
    # `Raycaster.camera`: its world matrix and whether its rays converge.
    # A sprite faces it, so a sprite is picked only once one is set.
    var has_camera: Bool
    var camera_world: Matrix4
    var camera_perspective: Bool

    def query_ray(self) -> Ray:
        """Return the world-space ray for an object's ray query."""
        return self.ray

    def query_near(self) -> Length:
        """Return the nearest distance for an object's ray query."""
        return self.near

    def query_far(self) -> Length:
        """Return the furthest distance for an object's ray query."""
        return self.far

    def __init__(
        out self,
        origin: Vector3,
        direction: Vector3,
        near: Length = Length(0.0, METER),
        far: Length = Length(inf[DType.float32](), METER),
    ) raises:
        """Create a raycaster from an origin and a direction, on layer zero.

        Args:
            origin: Where the ray starts, in world space.
            direction: Which way it goes; any length but zero.
            near: How far from the origin hits start to count. Zero by
                default, so they count from the origin.
            far: How far they stop counting. Unbounded by default.

        Raises:
            Error: If the direction has no length, `near` is negative, or
                `far` is below `near`, or either is not a number: a NaN
                passes both of the other tests and then stops the range
                filtering anything, silently.
        """
        if isnan(near.value) or isnan(far.value):
            raise Error("A raycaster's range must be made of numbers")
        require_non_negative(
            near.value, "A raycaster's near distance cannot be negative"
        )
        if far.value < near.value:
            raise Error("A raycaster's far distance cannot be below its near")
        self.ray = Ray(origin, direction)
        self.near = near
        self.far = far
        self.layers = Layers()
        self.line_threshold = Length(1.0, METER)
        self.points_threshold = Length(1.0, METER)
        self.has_camera = False
        self.camera_world = Matrix4()
        self.camera_perspective = False

    def set(mut self, origin: Vector3, direction: Vector3) raises:
        """Point this raycaster somewhere else, three.js's `set`.

        Args:
            origin: Where the ray starts, in world space.
            direction: Which way it goes; any length but zero.

        Raises:
            Error: If the direction has no length.
        """
        self.ray = Ray(origin, direction)

    def set_from_camera[
        C: Camera
    ](mut self, coords: Vector2, camera: C, scene: Scene) raises:
        """Aim this raycaster through a point of a camera's image,
        three.js's `setFromCamera`.

        Args:
            coords: The point in normalized device coordinates: -1 to 1
                each way, with x to the right and y up, as three.js takes
                a mouse position.
            camera: The camera, perspective or orthographic, placed or
                riding a node of `scene`.
            scene: The scene the camera looks at, updated.

        Raises:
            Error: If the camera's view cannot be read; see
                `Camera.view_matrix_in`.
        """
        var view = camera.view_matrix_in(scene)
        var projection = camera.projection_matrix()
        # NDC back to camera space, and camera space back to the world,
        # kept apart. One inverse of their product mixes a camera meters
        # away with a near plane millimeters deep, and a Float32 has digits
        # for one of them: from ten kilometers out, a ray built that way
        # landed a meter and a half wide at ten meters. In camera space the
        # point sits at the eye's own scale, and it goes to the world as a
        # direction, through the rotation alone, with no translation added
        # and taken away again.
        var unproject = Matrix4(copy=projection)
        unproject.invert()
        # The camera's own place and facing, in the world.
        var world = Matrix4(copy=view)
        world.invert()
        self.has_camera = True
        self.camera_world = Matrix4(copy=world)
        self.camera_perspective = not projection.is_affine()
        if projection.is_affine():
            # Orthographic. The origin sits on the camera's own plane, the
            # NDC depth that camera-space zero projects to, and every ray
            # goes the way the camera looks.
            var near = camera.near_distance()
            var far = camera.far_distance()
            var origin = unproject.transform_point(
                Vector3(coords.x, coords.y, (near + far) / (near - far))
            )
            self.ray = Ray(
                world.transform_point(origin),
                world.transform_direction(Vector3(0, 0, -1)),
            )
            return
        # Perspective. From the eye, which is camera space's origin, toward
        # where the point is at any depth in front of it: a direction.
        var toward = unproject.transform_point(Vector3(coords.x, coords.y, 0.5))
        self.ray = Ray(
            world.transform_point(Vector3(0, 0, 0)),
            world.transform_direction(toward),
        )

    def set_from_pixel[
        C: Camera
    ](
        mut self,
        x: Float32,
        y: Float32,
        width: Int,
        height: Int,
        camera: C,
        scene: Scene,
    ) raises:
        """Aim this raycaster through a pixel of an image the camera would
        render at `width` by `height`.

        The undoing of `PerspectiveCamera.project`: x runs from zero at the
        left edge, y from zero at the top, and the center of pixel (i, j)
        is at (i + 0.5, j + 0.5). A side past 2^24 is divided in `Float64`.

        Args:
            x: How far across the image, in pixels.
            y: How far down it, in pixels.
            width: The image's width in pixels.
            height: Its height in pixels.
            camera: The camera the image is seen through.
            scene: The scene the camera looks at, updated.

        Raises:
            Error: If either dimension is not positive, or the camera's
                view cannot be read.
        """
        require_image_extent(width, height)
        # A `Float32` side past 2^24 is not that side, so the last pixel
        # reads as the edge. A smaller image keeps the `Float32` quotient.
        var nx: Float32
        var ny: Float32
        if width > 16777216 or height > 16777216:
            nx = Float32(Float64(x) / Float64(width) * 2 - 1)
            ny = Float32(1 - Float64(y) / Float64(height) * 2)
        else:
            nx = x / Float32(width) * 2 - 1
            ny = 1 - y / Float32(height) * 2
        self.set_from_camera(Vector2(nx, ny), camera, scene)

    def intersect_mesh(
        self, scene: Scene, assets: Assets, index: Int
    ) raises -> List[Hit]:
        """Return every place this ray meets one mesh, nearest first,
        three.js's `intersectObject` without the recursion.

        Args:
            scene: The scene the mesh is in, updated.
            assets: The geometry and materials the mesh names.
            index: Which mesh, as its position in `scene.meshes`.

        Returns:
            The hits, nearest first. None for a mesh on a layer this
            raycaster does not test, or whose bounds the ray misses.

        Raises:
            Error: If no mesh has that index, the mesh names a node, a
                geometry or a material that is not there, its geometry has
                no positions, the scene is stale, or its world transform
                flattens a dimension, which leaves no inverse to carry the
                ray through.
        """
        require_mesh(index, len(scene.meshes))
        var mesh = scene.meshes[index]
        return self._intersect_shape(
            scene,
            assets,
            mesh,
            scene.world_matrix(mesh.node),
            MESH_HIT,
            index,
            -1,
        )

    def intersect_instanced_mesh(
        self, scene: Scene, assets: Assets, index: Int
    ) raises -> List[Hit]:
        """Return every place this ray meets one instanced mesh, nearest
        first, three.js's `InstancedMesh.raycast`: each instance is tested
        with its own morph weights at the node's transform times its own.
        A hit's `instance` says which was struck.

        Args:
            scene: The scene the instanced mesh is in, updated.
            assets: The geometry and material it names.
            index: Which, as its position in `scene.instanced_meshes`.

        Returns:
            The hits, nearest first, across every instance. An instance
            whose transform projects or scales an axis to nothing has none.

        Raises:
            Error: If no instanced mesh has that index, or for anything
                `intersect_mesh` raises for, per instance.
        """
        require_instanced_mesh(index, len(scene.instanced_meshes))
        ref group = scene.instanced_meshes[index]
        var mesh = Mesh(group.geometry, group.material, group.node)
        var world = scene.world_matrix(group.node)
        var hits = List[Hit]()
        for instance in range(group.count()):
            mesh.morph_influences = group.morph_at(instance)
            var placed = Matrix4(copy=world)
            placed.multiply(group.matrix_at(instance))
            if not _pickable(placed):
                continue
            hits.extend(
                self._intersect_shape(
                    scene, assets, mesh, placed, INSTANCED_HIT, index, instance
                )
            )
        _sort_by_distance(hits)
        return hits^

    def intersect_batched_mesh(
        self, scene: Scene, assets: Assets, index: Int
    ) raises -> List[Hit]:
        """Return every place this ray meets one batched mesh, nearest
        first, three.js's `BatchedMesh.raycast`: each instance is tested
        with its own geometry at the node's transform times its own, and
        a hit's `instance` says which was struck.

        Args:
            scene: The scene the batched mesh is in, updated.
            assets: The geometries and material it names.
            index: Which, as its position in `scene.batched_meshes`.

        Returns:
            The hits, nearest first, across every instance. An instance
            whose transform projects or scales an axis to nothing has none.

        Raises:
            Error: If no batched mesh has that index, or for anything
                `intersect_mesh` raises for, per instance.
        """
        require_index_in_count(
            index,
            len(scene.batched_meshes),
            "No batched mesh has that index",
        )
        ref batch = scene.batched_meshes[index]
        var world = scene.world_matrix(batch.node)
        var hits = List[Hit]()
        for instance in range(batch.count()):
            # three.js's `BatchedMesh.raycast` skips a deleted or hidden
            # instance.
            if not batch.is_drawn(instance):
                continue
            var mesh = Mesh(
                batch.geometry_at(instance), batch.material, batch.node
            )
            var placed = Matrix4(copy=world)
            placed.multiply(batch.matrix_at(instance))
            if not _pickable(placed):
                continue
            hits.extend(
                self._intersect_shape(
                    scene, assets, mesh, placed, BATCHED_HIT, index, instance
                )
            )
        _sort_by_distance(hits)
        return hits^

    def intersect_lod(
        self, scene: Scene, assets: Assets, index: Int
    ) raises -> List[Hit]:
        """Return every place this ray meets one LOD, nearest first,
        three.js's `LOD.raycast`: the level tested is the one
        `Lod.level_for` picks from the distance between the ray's origin
        and the node, and a hit's `instance` says which level that was.

        three.js calls the level object's own `raycast`, so the meshes on
        the level's node are tested and its descendants are not. A level
        the scene hides is not picked here, as a hidden mesh is not.

        Args:
            scene: The scene the LOD is in, updated.
            assets: The geometries and materials its levels name.
            index: Which, as its position in `scene.lods`.

        Returns:
            The hits, nearest first. None for an LOD with no levels.

        Raises:
            Error: If no LOD has that index, or for anything
                `intersect_mesh` raises for.
        """
        require_lod_index(index, len(scene.lods))
        ref lod = scene.lods[index]
        var world = scene.world_matrix(lod.node)
        var origin = world.transform_point(Vector3(0, 0, 0))
        var level = lod.level_for(
            Length((self.ray.origin - origin).length(), METER)
        )
        var hits = List[Hit]()
        if level < 0:
            return hits^
        var shown = lod.levels[level].object
        for at in range(len(scene.meshes)):
            ref mesh = scene.meshes[at]
            if mesh.node == shown:
                hits.extend(
                    self._intersect_shape(
                        scene,
                        assets,
                        mesh,
                        scene.world_matrix(shown),
                        LOD_HIT,
                        index,
                        level,
                    )
                )
        _sort_by_distance(hits)
        return hits^

    def intersect_skinned_mesh(
        self, scene: Scene, assets: Assets, index: Int
    ) raises -> List[Hit]:
        """Return every place this ray meets one skinned mesh, nearest
        first, three.js's `SkinnedMesh.raycast`: the mesh is tested where
        its bones have carried it, and its morph targets before that.

        Args:
            scene: The scene the mesh is in, updated.
            assets: The geometry and material it names.
            index: Which, as its position in `scene.skinned_meshes`.

        Returns:
            The hits, nearest first.

        Raises:
            Error: If no skinned mesh has that index, its bones cannot be
                posed or its skin attributes are refused (see
                `core.deform.skin_carriers`), or for anything
                `intersect_mesh` raises for.
        """
        var pose = skin_pose(scene, index)
        ref skinned = scene.skinned_meshes[index]
        var mesh = Mesh(skinned.geometry, skinned.material, skinned.node)
        mesh.morph_influences = skinned.morph_influences
        ref geometry = assets.geometries.get(skinned.geometry)
        var carriers = skin_carriers(geometry, pose, geometry.vertex_count())
        return self._intersect_shape(
            scene,
            assets,
            mesh,
            scene.world_matrix(skinned.node),
            SKINNED_HIT,
            index,
            -1,
            carriers,
        )

    def intersect_line(
        self, scene: Scene, assets: Assets, index: Int
    ) raises -> List[Hit]:
        """Return every place this ray passes within `line_threshold` of
        one line, nearest first, three.js's `Line.raycast`.

        Each segment is met at its point nearest the ray. The hit's
        `distance` is along the ray to the ray's nearest point, and its
        `point` is on the segment, as three.js reports them.

        Args:
            scene: The scene the line is in, updated.
            assets: The geometry the line names.
            index: Which, as its position in `scene.lines`.

        Returns:
            The hits, nearest first. None for a line on a layer this
            raycaster does not test, or whose bounds the ray misses.

        Raises:
            Error: If no line has that index, it names a node or a geometry
                that is not there, its geometry has no positions or is
                indexed, the point count does not suit the mode, or the
                threshold is negative or not a number.
        """
        require_index_in_count(
            index, len(scene.lines), "No line has that index"
        )
        var line = scene.lines[index]
        var reach = self._reach(self.line_threshold)
        var hits = List[Hit]()
        if not scene.shows(line.node, self.layers):
            return hits^
        ref geometry = assets.geometries.get(line.geometry)
        if geometry.is_indexed():
            raise Error("A line geometry cannot be indexed")
        var world = scene.world_matrix(line.node)
        # three.js grows the bound by the threshold as it is, and scales
        # the threshold only for the test of each segment. A shape flattened to
        # nothing is met nowhere, as its inverse is the zero matrix there.
        if not _pickable(world) or not self._near_bound(
            geometry.bounding_sphere(), world, reach
        ):
            return hits^
        reach = reach / world.max_scale()
        var local = _into_object(self.ray, world)
        var vertices = geometry.vertex_count()
        ref positions = geometry.attribute_view(String("position"))
        var mesh = Mesh(line.geometry, line.material, line.node)
        # The whole line must suit its mode; then only the points the
        # draw range lets through are tested, as three.js's `Line.raycast`
        # bounds its loop by it.
        _ = segment_count(line.mode, vertices)
        var drawn = geometry.drawn_vertices()
        var shown = drawn[1]
        if line.mode == SEGMENTS:
            shown -= shown % 2
        for step in range(segment_count(line.mode, shown)):
            var ends = segment_ends(line.mode, shown, step)
            var start = drawn[0] + ends[0]
            # The segment's number in the whole line: the one its first
            # point begins.
            var segment = start // 2 if line.mode == SEGMENTS else start
            var met = local.distance_sq_to_segment(
                positions.vector3(start),
                positions.vector3(drawn[0] + ends[1]),
            )
            if met.distance_sq > reach * reach:
                continue
            var on_ray = world.transform_point(met.on_ray)
            var distance = (on_ray - self.ray.origin).length()
            if distance < self.near.value or distance > self.far.value:
                continue
            hits.append(
                Hit(
                    distance,
                    world.transform_point(met.on_segment),
                    Vector3(0, 0, 0),
                    LINE_HIT,
                    index,
                    -1,
                    mesh,
                    segment,
                )
            )
        _sort_by_distance(hits)
        return hits^

    def intersect_points(
        self, scene: Scene, assets: Assets, index: Int
    ) raises -> List[Hit]:
        """Return every point of one points object the ray passes within
        `points_threshold` of, nearest first, three.js's `Points.raycast`.

        A hit's `point` is the ray's point nearest the vertex, and its
        `triangle` is which vertex, as three.js reports them.

        Args:
            scene: The scene the points are in, updated.
            assets: The geometry they name.
            index: Which, as its position in `scene.points`.

        Returns:
            The hits, nearest first. None for points on a layer this
            raycaster does not test, or whose bounds the ray misses.

        Raises:
            Error: If no points object has that index, it names a node or
                a geometry that is not there, its geometry has no positions
                or is indexed, or the threshold is negative or not a
                number.
        """
        require_index_in_count(
            index, len(scene.points), "No points object has that index"
        )
        var cloud = scene.points[index]
        var reach = self._reach(self.points_threshold)
        var hits = List[Hit]()
        if not scene.shows(cloud.node, self.layers):
            return hits^
        ref geometry = assets.geometries.get(cloud.geometry)
        if geometry.is_indexed():
            raise Error("A points geometry cannot be indexed")
        var world = scene.world_matrix(cloud.node)
        # three.js grows the bound by the threshold as it is, and scales
        # the threshold only for the test of each point. A shape flattened to
        # nothing is met nowhere, as its inverse is the zero matrix there.
        if not _pickable(world) or not self._near_bound(
            geometry.bounding_sphere(), world, reach
        ):
            return hits^
        reach = reach / world.max_scale()
        var local = _into_object(self.ray, world)
        ref positions = geometry.attribute_view(String("position"))
        var mesh = Mesh(cloud.geometry, cloud.material, cloud.node)
        # Only the points the draw range lets through, as three.js's
        # `Points.raycast` bounds its loop by it.
        var drawn = geometry.drawn_vertices()
        for vertex in range(drawn[0], drawn[0] + drawn[1]):
            var place = positions.vector3(vertex)
            # Strictly inside, as three.js's test is.
            if not (local.distance_sq_to_point(place) < reach * reach):
                continue
            var point = world.transform_point(
                local.closest_point_to_point(place)
            )
            var distance = (point - self.ray.origin).length()
            if distance < self.near.value or distance > self.far.value:
                continue
            hits.append(
                Hit(
                    distance,
                    point,
                    Vector3(0, 0, 0),
                    POINTS_HIT,
                    index,
                    -1,
                    mesh,
                    vertex,
                )
            )
        _sort_by_distance(hits)
        return hits^

    def intersect_sprite(
        self, scene: Scene, assets: Assets, index: Int
    ) raises -> List[Hit]:
        """Return where this ray meets one sprite, three.js's
        `Sprite.raycast`: its two triangles, laid flat to the camera
        `set_from_camera` last aimed through, as the renderer lays them.

        Args:
            scene: The scene the sprite is in, updated.
            assets: The material the sprite names.
            index: Which, as its position in `scene.sprites`.

        Returns:
            One hit, or none.

        Raises:
            Error: If no sprite has that index, it names a node or a
                material that is not there, or no camera has been set.
        """
        require_index_in_count(
            index, len(scene.sprites), "No sprite has that index"
        )
        if not self.has_camera:
            raise Error(
                "A sprite faces a camera: set_from_camera must set one"
                " before a sprite is picked"
            )
        var sprite = scene.sprites[index]
        var hits = List[Hit]()
        if not scene.shows(sprite.node, self.layers):
            return hits^
        var material = assets.materials.get(sprite.material)
        var world = scene.world_matrix(sprite.node)
        var view = Matrix4(copy=self.camera_world)
        view.invert()
        var center = view.transform_point(
            Vector3(world.elements[12], world.elements[13], world.elements[14])
        )
        var scale_x, scale_y, turned_x, turned_y = sprite_span(
            world,
            center,
            material.size_attenuation,
            self.camera_perspective,
            material.rotation,
        )
        # The unit square's corners, counterclockwise from the bottom
        # left, carried to the world: three.js's `transformVertex`.
        var xs: List[Float32] = [-0.5, 0.5, 0.5, -0.5]
        var ys: List[Float32] = [-0.5, -0.5, 0.5, 0.5]
        var corners = List[Vector3]()
        for corner in range(4):  # pragma: no branch
            corners.append(
                self.camera_world.transform_point(
                    sprite_place(
                        center,
                        sprite.center,
                        xs[corner],
                        ys[corner],
                        scale_x,
                        scale_y,
                        turned_x,
                        turned_y,
                    )
                )
            )
        var half = 0
        # The texture's corners at the triangle's three, three.js's `_uvA`,
        # `_uvB` and `_uvC`.
        var third = 1
        var met = self.ray.intersect_triangle(
            corners[0], corners[1], corners[2], False
        )
        if not Bool(met):
            half = 1
            third = 3
            met = self.ray.intersect_triangle(
                corners[0], corners[2], corners[3], False
            )
            if not Bool(met):
                return hits^
        var point = met.value()
        var distance = (point - self.ray.origin).length()
        if distance < self.near.value or distance > self.far.value:
            return hits^
        # A sprite names no geometry, as its draw names none.
        var mesh = Mesh(GeometryId(0), sprite.material, sprite.node)
        mesh.geometry = GeometryId(-1)
        var hit = Hit(
            distance, point, Vector3(0, 0, 0), SPRITE_HIT, index, -1, mesh, half
        )
        # The unit square's texture, mixed at the point: three.js's
        # `Triangle.getInterpolation` over the half that was struck.
        var weights = _barycoord(point, corners[0], corners[third], corners[2])
        var uvs_x: List[Float32] = [0, 1, 1, 0]
        var uvs_y: List[Float32] = [0, 0, 1, 1]
        hit.uv = Vector2(
            uvs_x[third] * weights.y + weights.z,
            uvs_y[third] * weights.y + weights.z,
        )
        hits.append(hit)
        return hits^

    def _reach(self, threshold: Length) raises -> Float32:
        """Return a line or points threshold in meters, checked.

        Args:
            threshold: The threshold.

        Returns:
            It, in meters.

        Raises:
            Error: If it is negative or not a number.
        """
        var reach = threshold.value
        if not (reach >= 0):
            raise Error("A raycaster's threshold must be a number, not below 0")
        return reach

    def _near_bound(
        self, bound: Sphere, world: Matrix4, reach: Float32
    ) raises -> Bool:
        """Return whether the ray passes within `reach` of a bound.

        Args:
            bound: The geometry's bounding sphere, in its own space.
            world: Where the geometry is.
            reach: How near counts.

        Returns:
            False when nothing of the geometry can be met.

        Raises:
            Error: If the bound cannot be carried by the matrix.
        """
        var sphere = bound
        if sphere.is_empty():
            return False
        sphere.apply_matrix4(world)
        sphere.radius += reach
        return self.ray.intersects_sphere(sphere)

    def _intersect_shape(
        self,
        scene: Scene,
        assets: Assets,
        mesh: Mesh,
        world: Matrix4,
        kind: HitKind,
        index: Int,
        instance: Int,
        carriers: List[Matrix4] = List[Matrix4](),
    ) raises -> List[Hit]:
        """Return every place this ray meets one shape at one transform,
        nearest first: three.js's `Mesh.raycast`, which every picker above
        comes down to.

        Args:
            scene: The scene, for the node's layers.
            assets: The geometry and materials the mesh names.
            mesh: The shape: its node, geometry, material and worn targets.
            world: Where it is, in world space.
            kind: Which list the hits say `index` counts in.
            index: The position in that list.
            instance: Which instance or level, or -1 for a plain mesh.
            carriers: One matrix per vertex that the bones carry it by, or
                none for a mesh no skeleton moves.

        Returns:
            The hits, nearest first. None for a node on a layer this
            raycaster does not test, or a shape whose bounds the ray
            misses.

        Raises:
            Error: If the mesh names a node, a geometry or a material that
                is not there, its geometry has no positions, or `world`
                flattens a dimension, which leaves no inverse to carry the
                ray through.
        """
        var hits = List[Hit]()
        if not scene.shows(mesh.node, self.layers):
            return hits^
        ref geometry = assets.geometries.get(mesh.geometry)
        # A mesh wearing a material list is picked group by group, each
        # with the side of the material its index names, as three.js's
        # `Mesh.raycast` reads the groups. A group past the end of the
        # list is not picked, as it is not drawn. A mesh with one material
        # is one run over the whole stream.
        var runs = List[GeometryGroup]()
        var wears = List[MaterialId]()
        if mesh.is_multi_material():
            for group in geometry.groups:
                var worn = mesh.group_material(group.material_index)
                if Bool(worn):
                    runs.append(group)
                    wears.append(worn.value())
        else:
            runs.append(GeometryGroup(0, -1, MaterialIndex(0)))
            wears.append(mesh.material)
        for run in range(len(runs)):
            self._intersect_run(
                hits,
                assets,
                mesh,
                geometry,
                wears[run],
                runs[run],
                world,
                kind,
                index,
                instance,
                carriers,
            )
        _sort_by_distance(hits)
        return hits^

    def _intersect_run(
        self,
        mut hits: List[Hit],
        assets: Assets,
        mesh: Mesh,
        geometry: BufferGeometry,
        wears: MaterialId,
        run: GeometryGroup,
        world: Matrix4,
        kind: HitKind,
        index: Int,
        instance: Int,
        carriers: List[Matrix4],
    ) raises:
        """Add every place this ray meets one run of a shape's triangles
        in one material to `hits`.

        Args:
            hits: The hits so far; this run's are appended.
            assets: The geometry and materials the mesh names.
            mesh: The shape: its node, geometry, material and worn targets.
            geometry: The shape's geometry.
            wears: The material the run is picked with.
            run: The run of the triangle stream, or a count of minus one
                for the whole stream.
            world: Where it is, in world space.
            kind: Which list the hits say `index` counts in.
            index: The position in that list.
            instance: Which instance or level, or -1 for a plain mesh.
            carriers: One matrix per vertex that the bones carry it by, or
                none for a mesh no skeleton moves.

        Raises:
            Error: If the material is not there, the geometry has no
                positions, or `world` flattens a dimension.
        """
        var material = assets.materials.get(wears)
        # The hit names the material the run wears, so a pick on a mesh
        # with a material list says which one it struck.
        var struck = mesh
        struck.material = wears
        # The whole mesh first, in world space: a miss here is the common
        # case and costs six multiplies. An empty sphere, of a geometry
        # with no vertices, is met nowhere.
        # Where the vertices actually are. A mesh wearing a morph target
        # is not where its geometry says it is, and picking the geometry
        # instead answered for a shape nobody could see: the drawn one was
        # missed, and the modelled one was hit where nothing was. Only a
        # morphed mesh pays for this; an unmorphed one keeps the bound the
        # geometry already worked out, and never touches a vertex when the
        # ray misses it.
        var worn = List[Vector3]()
        var skinned = len(carriers) > 0
        # A displacement map moves the vertices last, along their normals,
        # by the call the renderer makes, which morphs and carries them
        # first. three.js picks the undisplaced geometry; this picks what
        # is drawn.
        material.check_displacement()
        if material.has_displacement_map():
            worn = displaced_positions(
                geometry,
                mesh.morph_influences,
                carriers,
                material,
                assets.textures,
            )
        elif mesh.is_morphed() or skinned:
            worn = morphed_positions(geometry, mesh.morph_influences)
            # Then where the bones carry them, after the targets, as
            # three.js's `skinning_vertex` follows `morphtarget_vertex`.
            if skinned:
                # Not empty: there is a carrier for every vertex, and there
                # are some.
                for vertex in range(len(worn)):  # pragma: no branch
                    worn[vertex] = carriers[vertex].transform_point(
                        worn[vertex]
                    )
        var bound = geometry.bounding_sphere()
        if len(worn) > 0:
            bound = sphere_of(worn)
        bound.apply_matrix4(world)
        if not self.ray.intersects_sphere(bound):
            return
        # Then into the mesh's own space, where its triangles are.
        var local = _into_object(self.ray, world)
        # The box is skipped for a morphed mesh: the sphere above was built
        # from the same worn vertices and has already done the rejecting,
        # and the geometry's own box describes the shape it has left.
        if len(worn) == 0:
            if not local.intersects_box(geometry.bounding_box()):
                return
        # Which way the vertices face as worn: three.js r188 reads the
        # normal through `getVertexAttribute`, morphed and carried.
        var facing = List[Vector3]()
        if (mesh.is_morphed() or skinned) and geometry.has_attribute(NORMAL):
            facing = morphed_normals(geometry, mesh.morph_influences)
            if skinned:
                # Not empty: every carrier has a vertex.
                for vertex in range(len(facing)):  # pragma: no branch
                    facing[vertex] = carriers[vertex].transform_direction(
                        facing[vertex]
                    )
        var mirrored = world.determinant() < 0
        var near = self.near.value
        var far = self.far.value
        var span = geometry.drawn_run(run.start, run.count)
        for step in range(span[1]):
            var slot = span[0] + step * 3
            var a = _worn_vertex(geometry, worn, slot)
            var b = _worn_vertex(geometry, worn, slot + 1)
            var c = _worn_vertex(geometry, worn, slot + 2)
            var met: Optional[Vector3]
            if material.side == BACK_SIDE:
                # Wound the other way, so the back is the side that counts.
                met = local.intersect_triangle(c, b, a, True)
            else:
                met = local.intersect_triangle(
                    a, b, c, material.side == FRONT_SIDE
                )
            if not Bool(met):
                continue
            var point = world.transform_point(met.value())
            var distance = (point - self.ray.origin).length()
            if distance < near or distance > far:
                continue
            # The face's front in the world, from its world corners, as the
            # renderer finds a geometric normal; turned back for a mirrored
            # mesh, whose winding the reflection reversed.
            var first = world.transform_point(a)
            var normal = normal_or_zero(
                first, world.transform_point(b), world.transform_point(c)
            )
            if mirrored:
                normal = -normal
            var hit = Hit(
                distance,
                point,
                normal,
                kind,
                index,
                instance,
                struck,
                slot // 3,
            )
            _describe_face(
                hit,
                geometry,
                slot,
                run.material_index,
                a,
                b,
                c,
                met.value(),
                local.direction,
                facing,
            )
            hits.append(hit)

    def intersect_wide_line[
        C: Camera
    ](
        self,
        scene: Scene,
        assets: Assets,
        index: Int,
        camera: C,
        width: Int,
        height: Int,
    ) raises -> List[Hit]:
        """Return every segment of one wide line this ray passes within
        half its width of, nearest first, three.js's `LineSegments2.raycast`.

        A width in the world is measured in the world: a segment is struck
        when the ray passes nearer to it than half the width. A width in
        pixels is measured on the image the camera draws at `width` by
        `height`: a segment is struck when the point one meter along the ray
        lands nearer to it than half the width, on that image. That is why
        three.js asks for `raycaster.camera` and the material's
        `resolution`, and why this asks for a camera and a size. Either
        way the hit's point is where the ray passes nearest the segment, as
        three.js's `point` is, and its `triangle` says which segment.

        A wide line has no face, so a hit's `normal` is the ray's own
        direction, reversed. The whole line is first tested by the bound
        of its points, grown by half the width at the bound's distance, as
        three.js's is. A hit nearer than `near` or further than `far` is
        dropped, which three.js's `LineSegments2` does not do; a mesh's
        hit is dropped the same way in both.

        Args:
            scene: The scene the line is in, updated.
            assets: The geometry and the material the line names.
            index: Which, as its position in `scene.wide_lines`.
            camera: The camera the image is seen through. Read only for a
                width in pixels.
            width: The image's width in pixels.
            height: Its height in pixels.

        Returns:
            The hits, nearest first. None for a line on a layer this
            raycaster does not test, or whose grown bound the ray misses.

        Raises:
            Error: If no wide line has that index, either dimension is not
                positive, the line names a node, a geometry or a material
                that is not there, its geometry is indexed, has no
                positions or an odd count of them, its draw range is
                invalid, or the camera's view cannot be read.
        """
        require_index_in_count(
            index, len(scene.wide_lines), "No wide line has that index"
        )
        require_image_extent(width, height)
        var hits = List[Hit]()
        ref line = scene.wide_lines[index]
        if not scene.shows(line.node, self.layers):
            return hits^
        ref geometry = assets.geometries.get(line.geometry)
        var material = assets.materials.get(line.material)
        ref positions = geometry.attribute_view(String(POSITION))
        var visible = drawn_segments(geometry)
        var first_vertex = visible[0]
        var segments = visible[1]
        if segments == 0:
            return hits^
        var world = scene.world_matrix(line.node)
        var size = material.line_width.size
        var bound = geometry.bounding_sphere()
        bound.apply_matrix4(world)
        # A drawn segment has two positions, so its sphere is nonempty.
        # An affine transform preserves its nonnegative radius.
        var view = camera.view_matrix_in(scene)
        var projection = camera.projection_matrix()
        # How much to grow the bound: half the width, in the world, or
        # at the bound's own distance, three.js's `getWorldSpaceHalfWidth`.
        var margin = size * 0.5
        if not material.line_width.world_units:
            var reach = max(
                camera.near_distance(), bound.distance_to_point(self.ray.origin)
            )
            var unproject = Matrix4(copy=projection)
            unproject.invert()
            var depth = projection.transform_point(Vector3(0, 0, -reach)).z
            var edge = unproject.transform_point(
                Vector3(size / Float32(width), size / Float32(height), depth)
            )
            margin = abs(max(edge.x, edge.y))
        bound.radius += margin
        if not self.ray.intersects_sphere(bound):
            return hits^
        var shape = Mesh(line.geometry, line.material, line.node)
        var near = self.near.value
        var far = self.far.value
        # The screen-space test's origin: one meter along the ray, on the
        # image, in pixels from its middle. One meter and not the origin,
        # which is the eye and projects nowhere.
        var half_x = Float32(width) / 2
        var half_y = Float32(height) / 2
        var aim = projection.transform_point(
            view.transform_point(self.ray.at(1))
        )
        var target = Vector2(aim.x * half_x, aim.y * half_y)
        var closest_z = -camera.near_distance()
        # At least one: an empty drawn range returned before the bound.
        for segment in range(segments):  # pragma: no branch
            var vertex = first_vertex + segment * 2
            var start = world.transform_point(positions.vector3(vertex))
            var end = world.transform_point(positions.vector3(vertex + 1))
            var nearest = self.ray.distance_sq_to_segment(start, end)
            var struck: Bool
            if material.line_width.world_units:
                struck = (
                    nearest.on_ray - nearest.on_segment
                ).length() < size * 0.5
            else:
                struck = _within_on_image(
                    view.transform_point(start),
                    view.transform_point(end),
                    closest_z,
                    projection,
                    target,
                    half_x,
                    half_y,
                    size * 0.5,
                )
            if not struck:
                continue
            var distance = (nearest.on_ray - self.ray.origin).length()
            if distance < near or distance > far:
                continue
            var hit = Hit(
                distance,
                nearest.on_ray,
                -self.ray.direction,
                WIDE_LINE_HIT,
                index,
                -1,
                shape,
                vertex // 2,
            )
            hit.point_on_line = nearest.on_segment
            hits.append(hit)
        _sort_by_distance(hits)
        return hits^

    def intersect_scene(self, scene: Scene, assets: Assets) raises -> List[Hit]:
        """Return every place this ray meets anything of the scene it can
        pick, nearest first, three.js's `intersectObjects`: meshes, among
        them an LOD's levels, skinned, instanced and batched meshes, lines,
        points and
        sprites. Sprites are left out until a camera is set.

        Args:
            scene: The scene, updated.
            assets: The geometry and materials its objects name.

        Returns:
            The hits, nearest first, across every object on a layer this
            raycaster tests.

        A mesh, a skinned mesh or an instance whose world transform
        projects, as a shadow mesh's does, or scales an axis to nothing has
        no hit, as in three.js, where its inverse is the zero matrix.
        `intersect_mesh` and `intersect_skinned_mesh` refuse such a mesh.

        Raises:
            Error: For anything the pickers above raise for.
        """
        var hits = List[Hit]()
        for index in range(len(scene.meshes)):
            if not _pickable(scene.world_matrix(scene.meshes[index].node)):
                continue
            hits.extend(self.intersect_mesh(scene, assets, index))
        for index in range(len(scene.instanced_meshes)):
            hits.extend(self.intersect_instanced_mesh(scene, assets, index))
        for index in range(len(scene.batched_meshes)):
            hits.extend(self.intersect_batched_mesh(scene, assets, index))
        # An LOD's levels are nodes whose meshes are in `scene.meshes`:
        # the shown level is picked there, once.
        for index in range(len(scene.skinned_meshes)):
            ref node = scene.skinned_meshes[index].node
            if not _pickable(scene.world_matrix(node)):
                continue
            hits.extend(self.intersect_skinned_mesh(scene, assets, index))
        for index in range(len(scene.lines)):
            hits.extend(self.intersect_line(scene, assets, index))
        for index in range(len(scene.points)):
            hits.extend(self.intersect_points(scene, assets, index))
        if self.has_camera:
            for index in range(len(scene.sprites)):
                hits.extend(self.intersect_sprite(scene, assets, index))
        _sort_by_distance(hits)
        return hits^


def _into_object(ray: Ray, world: Matrix4) raises -> Ray:
    """Return a ray in the space of an object at `world`, which must have an
    extent along every axis.

    The inverse of an affine matrix is affine. The general inverse can
    round its bottom row to (1e-9, 0, 0, 0.99999994) under a turn and a
    stretch, which the ray refuses, so the row is set exactly.
    """
    var into = Matrix4(copy=world)
    into.invert()
    into.elements[3] = 0
    into.elements[7] = 0
    into.elements[11] = 0
    into.elements[15] = 1
    var local = ray
    local.apply_matrix4(into)
    return local


def _within_on_image(
    start: Vector3,
    end: Vector3,
    closest_z: Float32,
    projection: Matrix4,
    target: Vector2,
    half_x: Float32,
    half_y: Float32,
    reach: Float32,
) -> Bool:
    """Return True if a segment passes within `reach` pixels of `target`
    on the image, three.js's `raycastScreenSpace` for one segment.

    The segment is trimmed where it crosses the near plane, projected, and
    measured to on the image from its nearest point. That point must also
    lie between the near and the far planes.

    Args:
        start: One end, in camera space.
        end: The other end.
        closest_z: The near plane's camera-space z, minus the near distance.
        projection: The camera's projection.
        target: The point on the image to measure from, in pixels from
            the middle, y up.
        half_x: Half the image's width, in pixels.
        half_y: Half its height.
        reach: Half the line's width, in pixels.

    Returns:
        Whether the segment passes that near.
    """
    if start.z > closest_z and end.z > closest_z:
        return False
    var first = start
    var second = end
    if first.z > closest_z:
        first = start + (end - start) * (
            (start.z - closest_z) / (start.z - end.z)
        )
    elif second.z > closest_z:
        second = end + (start - end) * ((end.z - closest_z) / (end.z - start.z))
    var near_end = projection.transform_point(first)
    var far_end = projection.transform_point(second)
    var from_point = Vector2(near_end.x * half_x, near_end.y * half_y)
    var span = Vector2(far_end.x * half_x, far_end.y * half_y) - from_point
    var length_sq = span.dot(span)
    # three.js divides by the length unguarded, and a segment that is a
    # point on the image gives it nothing to divide by. It is measured to
    # as the point it is.
    var share: Float32
    if _ordinary_squared(length_sq):
        share = (target - from_point).dot(span) / length_sq
    else:
        var ax = Float64(near_end.x) * Float64(half_x)
        var ay = Float64(near_end.y) * Float64(half_y)
        var bx = Float64(far_end.x) * Float64(half_x)
        var by = Float64(far_end.y) * Float64(half_y)
        var sx = bx - ax
        var sy = by - ay
        var squared = squared_length2[DType.float64](sx, sy)
        var fraction = Float64(0)
        if squared > 0:
            fraction = (
                (Float64(target.x) - ax) * sx + (Float64(target.y) - ay) * sy
            ) / squared
        fraction = min(max(fraction, Float64(0)), Float64(1))
        var cx = (1 - fraction) * ax + fraction * bx
        var cy = (1 - fraction) * ay + fraction * by
        var depth = (1 - fraction) * Float64(near_end.z) + fraction * Float64(
            far_end.z
        )
        return (
            depth >= -1
            and depth <= 1
            and length2(Float64(target.x) - cx, Float64(target.y) - cy)
            < Float64(reach)
        )
    share = min(max(share, Float32(0)), Float32(1))
    var closest = from_point + span * share
    var depth = mix_delta(near_end.z, far_end.z, share)
    return depth >= -1 and depth <= 1 and (target - closest).length() < reach


def _pickable(world: Matrix4) -> Bool:
    """Return whether a shape at `world` can be struck at all.

    A transform that projects, as a shadow mesh's does, or that scales an
    axis to nothing has no hit, as in three.js, where its inverse is the
    zero matrix. Scaling an instance to nothing is how three.js hides one.
    """
    return world.is_affine() and world.has_extent()


def _sort_by_distance(mut hits: List[Hit]) raises:
    """Sort `hits` by distance, ascending, in place and stably.

    A short pick uses insertion sort without another allocation. A large
    pick uses the shared radix sorter, so a dense point cloud or many
    overlapping meshes do not take quadratic work. Distances come from
    lengths and are nonnegative: their Float32 bits have the same order.
    Equal distances keep the order in which the hits were found.

    Args:
        hits: The hits produced by the pickers, with nonnegative distances.

    Raises:
        Error: Never; every item names a key in the radix sort.
    """
    if len(hits) > 32:
        var keys = List[UInt32](capacity=len(hits))
        var order = List[Int](capacity=len(hits))
        for position in range(len(hits)):  # pragma: no branch
            keys.append(bitcast[DType.uint32](hits[position].distance))
            order.append(position)
        radix_sort(order, keys)
        var sorted = List[Hit](capacity=len(hits))
        for position in range(len(order)):  # pragma: no branch
            sorted.append(hits[order[position]])
        hits = sorted^
        return
    for position in range(len(hits)):
        var hit = hits[position]
        var slot = position
        while slot > 0 and hits[slot - 1].distance > hit.distance:
            hits[slot] = hits[slot - 1]
            slot -= 1
        hits[slot] = hit
