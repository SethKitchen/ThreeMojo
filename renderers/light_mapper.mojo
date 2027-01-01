# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Bakes indirect light into a light map: three.js r188's
`examples/jsm/lighting/LightMapper.js`.

The light comes from an `IrradianceSource`, which answers how much light
falls on a point of a surface. `renderers.ray_traced_radiosity` is one.

`add_object` names a mesh. Its geometry must have light map coordinates in
`uv1`, with no two triangles on one texel. `update` draws every mesh into
the map in the space of `uv1`, once a sample, each time moved by a part of
a texel. A texel holds the average of its samples, so the bake gets better
with each call. `reset` starts again: call it when a mesh or a light moves.

**The map.** `texture` returns the irradiance, linear and in lux, not
divided by pi, as `Material.light_map` reads it. Its alpha is one at a
texel that a sample reached and zero elsewhere. Each texel with no sample
and with a covered texel two steps away or less takes the average of those
texels, so that a filtered read at an edge does not bleed in black. Leave
three texels between two charts.

**The noise and the surface.** With `variance`, `variance_texture` returns
the variance of each texel's mean luminance, and minus one where there is
no sample. With `guides`, `position_texture` and `normal_texture` return
the surface each texel lies on. A denoiser reads all three.

**The direct light.** With `lights`, the map also holds the light that comes
straight from some of the scene's lights, three.js's `lights` option.
`bake_lights` resolves them, with their shadow maps. A mesh takes a shadow
only when it receives shadows. Take these lights out of the scene after the
bake, or they light each surface twice.

**What differs from three.js.** The sums are held as `Float64`, so there is
no limit of 1024 samples and no weighting for half floats. A source reads
the triangle's own plane, where three.js takes it from the change between
two pixels. three.js bakes a light of its list that is hidden, and here
`bake_lights` leaves it out.
"""

from core.assets import Assets
from core.buffer_geometry import NORMAL, POSITION, UV1, BufferGeometry
from core.ordinal import require_index_in_count, require_non_negative
from core.ordinal import require_positive
from core.scene import Scene
from lights.light import lights_of
from lights.lighting import Lighting
from materials.material import BACK_SIDE, MaterialId
from math.matrix3 import Matrix3
from math.utils import rec709_luminance
from math.vector3 import Vector3
from postprocessing.traa import halton
from render.framebuffer import FloatColor
from render.texture import IGNORED, NEAREST, Texture, UV_CHANNEL_1
from render.texture import float_texture
from renderers.renderer import Renderer
from std.math import ceil, floor, pi


@fieldwise_init
struct BakePoint(ImplicitlyCopyable):
    """The point of a surface that a source lights."""

    # Where it is, in the world.
    var position: Vector3
    # The surface's normal in the world, a unit, or zero for a surface
    # that has none.
    var normal: Vector3
    # The normal of the triangle's own plane, a unit, or zero for a
    # triangle of no size. It can point to either side.
    var face_normal: Vector3
    # The texel the point is drawn into: its column, and its row up from
    # the bottom of the light map.
    var column: Int
    var row: Int
    # Which sample of the bake this is, from zero.
    var sample: Int


trait IrradianceSource:
    """Something that answers how much light falls on a surface: the
    function three.js's `LightMapper` takes."""

    def begin_sample(mut self):
        """Get ready for the next sample. The light mapper calls this once
        before it draws the meshes for a sample."""
        ...

    def irradiance(self, point: BakePoint) raises -> Vector3:
        """Return the light that falls on a point.

        Args:
            point: The point.

        Returns:
            The irradiance: linear red, green and blue, in lux.

        Raises:
            Error: If the source cannot answer.
        """
        ...


def bake_lights(
    renderer: Renderer, scene: Scene, assets: Assets, lights: List[Int]
) raises -> Lighting:
    """Resolve some of the scene's lights for `LightMapper.lights`: draw the
    shadow maps of those that cast, and the pictures and the beams of the
    spot lights. three.js's `lights( directLights )`, whose shadows the
    caller renders first.

    Args:
        renderer: The renderer, for its kind of shadow map.
        scene: The scene, updated.
        assets: Where its geometries, materials and textures are.
        lights: The lights, by their places in `scene.lights`. A light that
            is hidden is left out.

    Returns:
        The lights. They do not follow the scene: resolve them again when it
        changes.

    Raises:
        Error: If there is no such light, a light is past the 64th or is a
            cascade, or anything `Renderer.shadow_maps` or `Lighting`
            raises.
    """
    for light in lights:
        require_index_in_count(
            light, len(scene.lights), "A baked light is not in the scene"
        )
        if scene.lights[light].cascade.is_cascade():
            raise Error(
                "A cascade lights a part of a camera's view, and cannot be"
                " baked"
            )
    return Lighting(
        scene,
        shadows=renderer.shadow_maps(scene, assets),
        ltc=renderer.ltc_tables(),
        spot_maps=renderer.spot_light_maps(scene, assets),
        chosen=lights_of(lights),
        profiles=renderer.spot_profiles(scene, assets),
    )


@fieldwise_init
struct MaterialRun(ImplicitlyCopyable):
    """The slots of a geometry's triangle stream that one material wears."""

    var start: Int
    var end: Int
    var material: MaterialId


def material_runs(
    scene: Scene, geometry: BufferGeometry, mesh: Int
) raises -> List[MaterialRun]:
    """Return the runs of a mesh's triangles, one a material: the whole
    geometry for a mesh of one material, and one a group for a mesh of
    many, each cut to the draw range.

    Args:
        scene: The scene the mesh is in.
        geometry: The mesh's geometry.
        mesh: The mesh, by its place in `scene.meshes`.

    Returns:
        The runs. A group whose material the mesh has not got is left out.

    Raises:
        Error: If a group's material index is not valid.
    """
    ref worn = scene.meshes[mesh]
    var count = geometry.vertex_count()
    if geometry.is_indexed():
        count = len(geometry.index)
    var start = geometry.draw_range.start
    var end = count
    if Bool(geometry.draw_range.count):
        end = min(count, start + geometry.draw_range.count.value())
    var runs = List[MaterialRun]()
    if not worn.is_multi_material():
        runs.append(MaterialRun(start, end, worn.material))
        return runs^
    for group in geometry.groups:
        var material = worn.group_material(group.material_index)
        if not Bool(material):
            continue
        runs.append(
            MaterialRun(
                max(start, group.start),
                min(end, group.start + group.count),
                material.value(),
            )
        )
    return runs^


def stream_vertex(geometry: BufferGeometry, slot: Int) -> Int:
    """Return the vertex at one slot of a geometry's triangle stream.

    Args:
        geometry: The geometry.
        slot: The slot.

    Returns:
        The index there, or the slot itself for a geometry with no index.
    """
    if geometry.is_indexed():
        return Int(geometry.index[slot])
    return slot


@fieldwise_init
struct _Object(Copyable, Movable):
    """A mesh of the bake: its place in `scene.meshes`, and the chart of
    each of its vertices, or an empty list without guides."""

    var mesh: Int
    var charts: List[Int]


@fieldwise_init
struct _Corner(ImplicitlyCopyable):
    """A triangle's corner: in the world, and on the light map in texels,
    with its row counted down from the top."""

    var position: Vector3
    var normal: Vector3
    var x: Float64
    var y: Float64


def _crossing(a: _Corner, b: _Corner, x: Float64, y: Float64) -> Float64:
    """Return twice the area that an edge and a point enclose."""
    return (b.x - a.x) * (y - a.y) - (b.y - a.y) * (x - a.x)


def _holds(edge: Float64, a: _Corner, b: _Corner) -> Bool:
    """Return whether a point that is `edge` inside of an edge belongs to
    the triangle. A point on the edge belongs to it only on a top or a left
    edge, so that two triangles that share the edge draw it once."""
    if edge != 0:
        return edge > 0
    return b.y < a.y or (b.y == a.y and b.x > a.x)


struct LightMapper(Movable):
    """Bakes a light map, sample by sample. See the module docstring."""

    # The map's width and height in texels.
    var size: Int
    # How many samples the map holds.
    var samples: Int
    # Whether the noise and the surface are kept too.
    var variance: Bool
    var guides: Bool
    # The lights whose direct light is baked too, or none: three.js's
    # `lights`. See `bake_lights`. Call `reset` after a change.
    var lights: Optional[Lighting]
    var _objects: List[_Object]
    # Four sums a texel: the light, and how many samples there are.
    var _sums: List[Float64]
    # Two sums a texel: the luminance and its square.
    var _moments: List[Float64]
    # Four floats a texel each, row by row from the top.
    var _positions: List[Float32]
    var _normals: List[Float32]
    var _charts: Int
    var _guides_need_update: Bool

    def __init__(
        out self,
        size: Int,
        *,
        variance: Bool = False,
        guides: Bool = False,
        var lights: Optional[Lighting] = None,
    ) raises:
        """Make an empty light map.

        Args:
            size: The map's width and height in texels.
            variance: Whether to measure each texel's noise.
            guides: Whether to keep the surface each texel lies on.
            lights: The lights whose direct light is baked too, from
                `bake_lights`. None by default.

        Raises:
            Error: If the size is not positive, or its sums do not fit in
                an integer.
        """
        require_positive(size, "A light map's size must be positive")
        if size > (Int.max // 4) // size:
            raise Error("A light map is larger than this port builds")
        var texels = size * size
        self.size = size
        self.samples = 0
        self.variance = variance
        self.guides = guides
        self.lights = lights^
        self._objects = List[_Object]()
        self._sums = List[Float64](length=texels * 4, fill=0)
        self._moments = List[Float64](
            length=texels * 2 if variance else 0, fill=0
        )
        var held = texels * 4 if guides else 0
        self._positions = List[Float32](length=held, fill=0)
        self._normals = List[Float32](length=held, fill=0)
        self._charts = 0
        self._guides_need_update = False

    def add_object(mut self, scene: Scene, assets: Assets, mesh: Int) raises:
        """Add a mesh to the light map: three.js's `addObjects`.

        Args:
            scene: The scene the mesh is in.
            assets: Where its geometry is.
            mesh: The mesh, by its place in `scene.meshes`.

        Raises:
            Error: If there is no such mesh, or its geometry has no `uv1`.
        """
        require_index_in_count(
            mesh, len(scene.meshes), "A light map's mesh is not in the scene"
        )
        ref geometry = assets.geometries.get(scene.meshes[mesh].geometry)
        if not geometry.has_attribute(UV1):
            raise Error("A mesh drawn into a light map needs a uv1")
        var charts = List[Int]()
        if self.guides:
            charts = light_map_charts(geometry)
            var most = 0
            for at in range(len(charts)):
                most = max(most, charts[at] + 1)
                charts[at] += self._charts
            self._charts += most
            self._guides_need_update = True
        self._objects.append(_Object(mesh, charts^))

    def reset(mut self):
        """Throw the samples away."""
        self.samples = 0
        self._guides_need_update = self.guides

    def update[
        S: IrradianceSource
    ](
        mut self,
        scene: Scene,
        assets: Assets,
        mut source: S,
        samples: Int = 1,
    ) raises:
        """Add samples to the light map.

        Args:
            scene: The scene. It must be current.
            assets: Where its geometries and materials are.
            source: What lights the surfaces.
            samples: How many samples to add.

        Raises:
            Error: If the count is negative, the scene is stale, or the
                source raises.
        """
        require_non_negative(samples, "A light map cannot lose samples")
        var first_guide = 0 if self._guides_need_update else self.samples
        if self.samples == 0:
            for at in range(len(self._sums)):  # pragma: no branch
                self._sums[at] = 0
            for at in range(len(self._moments)):
                self._moments[at] = 0
        for _ in range(samples):
            source.begin_sample()
            for which in range(len(self._objects)):
                self._draw(scene, assets, source, which)
            self.samples += 1
        if self.guides:
            self._draw_guides(scene, assets, first_guide)

    def _jitter(self, sample: Int) -> Tuple[Float64, Float64]:
        """Return how far a sample moves the meshes, in texels: right, and
        down from the top. three.js adds the second to a height that grows
        as v falls."""
        return (
            Float64(halton(sample + 1, 2)) - 0.5,
            Float64(halton(sample + 1, 3)) - 0.5,
        )

    def _draw[
        S: IrradianceSource
    ](mut self, scene: Scene, assets: Assets, source: S, which: Int) raises:
        """Add one sample of one mesh to the sums."""
        var jitter = self._jitter(self.samples)
        var size = self.size
        var sample = self.samples
        var receives = scene.meshes[self._objects[which].mesh].receive_shadow
        var triangles = _triangles(
            scene, assets, self._objects[which].mesh, size, jitter
        )
        for triangle in triangles:
            var edge = triangle.b.position - triangle.a.position
            var face = edge
            face.cross(triangle.c.position - triangle.a.position)
            face = _unit(face)
            for texel in _texels(triangle, size):
                var light = source.irradiance(
                    BakePoint(
                        texel.position,
                        texel.normal,
                        face,
                        texel.column,
                        size - 1 - texel.row,
                        sample,
                    )
                )
                if Bool(self.lights):
                    light = light + _direct(
                        self.lights.value(), texel, receives
                    )
                var at = texel.row * size + texel.column
                self._sums[at * 4] += Float64(light.x)
                self._sums[at * 4 + 1] += Float64(light.y)
                self._sums[at * 4 + 2] += Float64(light.z)
                self._sums[at * 4 + 3] += 1
                if self.variance:
                    var seen = Float64(
                        rec709_luminance(light.x, light.y, light.z)
                    )
                    self._moments[at * 2] += seen
                    self._moments[at * 2 + 1] += seen * seen

    def _draw_guides(mut self, scene: Scene, assets: Assets, start: Int) raises:
        """Draw the surface of each texel, moved as each sample from
        `start` was, and then not moved, so that the texels inside a chart
        keep their centers: three.js's `_renderGuides`."""
        var size = self.size
        if start == 0:
            for at in range(len(self._positions)):  # pragma: no branch
                self._positions[at] = 0
                self._normals[at] = 0
        # The last round, which is not moved, always runs.
        for sample in range(start, self.samples + 1):  # pragma: no branch
            var jitter = (Float64(0), Float64(0))
            if sample < self.samples:
                jitter = self._jitter(sample)
            for which in range(len(self._objects)):
                ref object = self._objects[which]
                for triangle in _triangles(
                    scene, assets, object.mesh, size, jitter
                ):
                    var chart = object.charts[triangle.vertex]
                    for texel in _texels(triangle, size):
                        var at = (texel.row * size + texel.column) * 4
                        self._positions[at] = texel.position.x
                        self._positions[at + 1] = texel.position.y
                        self._positions[at + 2] = texel.position.z
                        self._positions[at + 3] = Float32(chart + 1)
                        self._normals[at] = texel.normal.x
                        self._normals[at + 1] = texel.normal.y
                        self._normals[at + 2] = texel.normal.z
                        self._normals[at + 3] = 1
        self._guides_need_update = False

    def pixels(self) -> List[Float32]:
        """Return the light map as floats: the irradiance, and one in alpha
        where a sample reached the texel.

        Returns:
            Four floats a texel, row by row from the top.
        """
        var size = self.size
        var pixels = List[Float32](capacity=size * size * 4)
        for row in range(size):  # pragma: no branch
            for column in range(size):  # pragma: no branch
                var at = (row * size + column) * 4
                var count = self._sums[at + 3]
                if count > 0:
                    for channel in range(3):  # pragma: no branch
                        pixels.append(Float32(self._sums[at + channel] / count))
                    pixels.append(1)
                    continue
                var filled = self._padding(row, column)
                pixels.append(filled.r)
                pixels.append(filled.g)
                pixels.append(filled.b)
                pixels.append(0)
        return pixels^

    def _padding(self, row: Int, column: Int) -> FloatColor:
        """Return the average of the covered texels two steps away or less,
        or black."""
        var red = Float64(0)
        var green = Float64(0)
        var blue = Float64(0)
        var found = Float64(0)
        var last = self.size - 1
        # Five rows of five, each kept on the map, as three.js clamps them.
        for down in range(-2, 3):  # pragma: no branch
            for across in range(-2, 3):  # pragma: no branch
                var y = min(max(row + down, 0), last)
                var x = min(max(column + across, 0), last)
                var at = (y * self.size + x) * 4
                var count = self._sums[at + 3]
                if count > 0:
                    red += self._sums[at] / count
                    green += self._sums[at + 1] / count
                    blue += self._sums[at + 2] / count
                    found += 1
        if found == 0:
            return FloatColor(0, 0, 0, 0)
        return FloatColor(
            Float32(red / found),
            Float32(green / found),
            Float32(blue / found),
            0,
        )

    def texture(self) raises -> Texture:
        """Return the light map as a texture for `Material.light_map`. It
        reads `uv1`.

        Returns:
            The texture. Its alpha is each texel's coverage, and a material
            does not read it.

        Raises:
            Error: If the source gave light that is not finite.
        """
        var texture = float_texture(
            self.size, self.size, self.pixels(), alpha=IGNORED
        )
        texture.channel = UV_CHANNEL_1
        return texture^

    def _data_texture(self, var data: List[Float32]) raises -> Texture:
        """Return numbers a denoiser reads, each texel as it is."""
        var texture = float_texture(
            self.size, self.size, data^, filter=NEAREST, alpha=IGNORED
        )
        texture.channel = UV_CHANNEL_1
        return texture^

    def variance_texture(self) raises -> Texture:
        """Return the variance of the mean luminance of each texel, in its
        red channel, and minus one where there is no sample.

        Returns:
            The texture.

        Raises:
            Error: If the light mapper was made without `variance`.
        """
        if not self.variance:
            raise Error("A light map's variance needs the variance option")
        var data = List[Float32](capacity=len(self._sums))
        for texel in range(self.size * self.size):  # pragma: no branch
            var count = self._sums[texel * 4 + 3]
            var spread = Float64(-1)
            if count > 0:
                var mean = self._moments[texel * 2] / count
                var square = self._moments[texel * 2 + 1] / count
                spread = max(square - mean * mean, 0) / max(count - 1, 1)
            data.append(Float32(spread))
            data.append(0)
            data.append(0)
            data.append(1)
        return self._data_texture(data^)

    def position_texture(self) raises -> Texture:
        """Return where each texel's surface is in the world. Its alpha is
        the texel's chart, counted from one, and zero for no surface. A
        chart is a set of triangles joined on the light map.

        The alpha is a number and not a coverage: read it from the texture's
        `data`, as a sample returns one.

        Returns:
            The texture.

        Raises:
            Error: If the light mapper was made without `guides`.
        """
        self._require_guides()
        return self._data_texture(self._positions.copy())

    def normal_texture(self) raises -> Texture:
        """Return the normal of each texel's surface in the world.

        Returns:
            The texture.

        Raises:
            Error: If the light mapper was made without `guides`.
        """
        self._require_guides()
        return self._data_texture(self._normals.copy())

    def _require_guides(self) raises:
        """Refuse to return a surface that was not kept."""
        if not self.guides:
            raise Error("A light map's surfaces need the guides option")


@fieldwise_init
struct _Triangle(ImplicitlyCopyable):
    """A triangle of a mesh, moved into the world and onto the map, and one
    of its vertices."""

    var a: _Corner
    var b: _Corner
    var c: _Corner
    var vertex: Int


@fieldwise_init
struct _Texel(ImplicitlyCopyable):
    """A texel that a triangle covers, and the surface at its center. The
    row counts down from the top."""

    var column: Int
    var row: Int
    var position: Vector3
    var normal: Vector3


def _direct(lighting: Lighting, texel: _Texel, receives: Bool) -> Vector3:
    """Return the light that comes straight from the lights to a texel's
    surface, in lux. `intensity_at` divides by pi, as a white surface does,
    and three.js multiplies its white Lambert surface by pi."""
    var seen = lighting.intensity_at(texel.normal, texel.position, receives)
    return Vector3(seen.r, seen.g, seen.b) * Float32(pi)


def _unit(vector: Vector3) -> Vector3:
    """Return a vector one long, or zero for one of no length."""
    var length = vector.length()
    if not (length > 0):
        return Vector3(0, 0, 0)
    return vector / length


def _corner(
    geometry: BufferGeometry,
    vertex: Int,
    world: Matrix3,
    scene_matrix_point: Vector3,
    flip: Bool,
    size: Int,
    jitter: Tuple[Float64, Float64],
) raises -> _Corner:
    """Return one vertex as a corner."""
    var normal = Vector3(0, 0, 0)
    if geometry.has_attribute(NORMAL):
        normal = geometry.attribute_view(NORMAL).vector3(vertex)
        normal.apply_normal_matrix(world)
        if flip:
            normal = -normal
    ref uv = geometry.attribute_view(UV1)
    return _Corner(
        scene_matrix_point,
        normal,
        Float64(uv.component(vertex, 0)) * Float64(size) + jitter[0],
        (1 - Float64(uv.component(vertex, 1))) * Float64(size) + jitter[1],
    )


def _triangles(
    scene: Scene,
    assets: Assets,
    mesh: Int,
    size: Int,
    jitter: Tuple[Float64, Float64],
) raises -> List[_Triangle]:
    """Return a mesh's triangles, each corner in the world and on the map."""
    ref worn = scene.meshes[mesh]
    ref geometry = assets.geometries.get(worn.geometry)
    var world = scene.world_matrix(worn.node)
    var normals = Matrix3.normal_matrix(world)
    ref positions = geometry.attribute_view(POSITION)
    var found = List[_Triangle]()
    for run in material_runs(scene, geometry, mesh):
        var flip = assets.materials.get(run.material).side == BACK_SIDE
        var slot = run.start
        while slot + 2 < run.end:
            var corners = List[_Corner]()
            for step in range(3):  # pragma: no branch
                var vertex = stream_vertex(geometry, slot + step)
                corners.append(
                    _corner(
                        geometry,
                        vertex,
                        normals,
                        world.transform_point(positions.vector3(vertex)),
                        flip,
                        size,
                        jitter,
                    )
                )
            found.append(
                _Triangle(
                    corners[0],
                    corners[1],
                    corners[2],
                    stream_vertex(geometry, slot),
                )
            )
            slot += 3
    return found^


def _texels(triangle: _Triangle, size: Int) -> List[_Texel]:
    """Return the texels whose centers a triangle covers, whichever way it
    winds."""
    var a = triangle.a
    var b = triangle.b
    var c = triangle.c
    var found = List[_Texel]()
    var area = _crossing(a, b, c.x, c.y)
    if area < 0:
        b = triangle.c
        c = triangle.b
        area = -area
    if not (area > 0):
        return found^
    var limit = Float64(size)
    var left = min(max(min(a.x, min(b.x, c.x)), 0), limit)
    var right = min(max(max(a.x, max(b.x, c.x)), 0), limit)
    var top = min(max(min(a.y, min(b.y, c.y)), 0), limit)
    var bottom = min(max(max(a.y, max(b.y, c.y)), 0), limit)
    for row in range(Int(floor(top)), Int(ceil(bottom))):
        for column in range(Int(floor(left)), Int(ceil(right))):
            var x = Float64(column) + 0.5
            var y = Float64(row) + 0.5
            var of_a = _crossing(b, c, x, y)
            var of_b = _crossing(c, a, x, y)
            var of_c = _crossing(a, b, x, y)
            if not (
                _holds(of_a, b, c) and _holds(of_b, c, a) and _holds(of_c, a, b)
            ):
                continue
            var wa = Float32(of_a / area)
            var wb = Float32(of_b / area)
            var wc = Float32(of_c / area)
            found.append(
                _Texel(
                    column,
                    row,
                    a.position * wa + b.position * wb + c.position * wc,
                    _unit(a.normal * wa + b.normal * wb + c.normal * wc),
                )
            )
    return found^


def _root(mut parents: List[Int], vertex: Int) -> Int:
    """Return the vertex that names a vertex's chart, and shorten the way
    to it."""
    var at = vertex
    while parents[at] != at:
        parents[at] = parents[parents[at]]
        at = parents[at]
    return at


def _join(mut parents: List[Int], a: Int, b: Int):
    """Put two vertices in one chart."""
    var one = _root(parents, a)
    var two = _root(parents, b)
    parents[max(one, two)] = min(one, two)


def light_map_charts(geometry: BufferGeometry) raises -> List[Int]:
    """Return the chart of each vertex: three.js's `computeCharts`. Two
    vertices are in one chart when a triangle joins them, or when they are
    at the same place of the light map.

    Args:
        geometry: A geometry with `uv1`.

    Returns:
        A number a vertex, counted from zero in the order of the vertices.

    Raises:
        Error: If the geometry has no `uv1`.
    """
    ref uv = geometry.attribute_view(UV1)
    var count = uv.count()
    var parents = List[Int](capacity=count)
    var places = Dict[String, Int]()
    for vertex in range(count):  # pragma: no branch
        parents.append(vertex)
        var key = t"{uv.component(vertex, 0)},{uv.component(vertex, 1)}"
        var place = String(key)
        var other = places.get(place)
        if Bool(other):
            _join(parents, vertex, other.value())
        else:
            places[place] = vertex
    var slots = count
    if geometry.is_indexed():
        slots = len(geometry.index)
    var slot = 0
    while slot + 2 < slots:
        var first = stream_vertex(geometry, slot)
        _join(parents, first, stream_vertex(geometry, slot + 1))
        _join(parents, first, stream_vertex(geometry, slot + 2))
        slot += 3
    var numbers = Dict[Int, Int]()
    var charts = List[Int](capacity=count)
    for vertex in range(count):  # pragma: no branch
        var root = _root(parents, vertex)
        if root not in numbers:
            numbers[root] = len(numbers)
        charts.append(numbers[root])
    return charts^
