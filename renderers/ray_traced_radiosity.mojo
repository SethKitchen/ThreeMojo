# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Diffuse global illumination by ray traced radiosity: three.js r188's
`examples/jsm/lighting/RayTracedRadiosity.js`, a source of light for
`renderers.light_mapper.LightMapper`.

`update` reads the scene, builds a `TriangleBvh` of it, and solves the
bounces into a small light map of their own. Then a sample of a point casts
`rays` rays over the hemisphere, more of them near the normal. A ray that
hits a surface reads the bounced light there, times the surface's color. A
ray that leaves the scene reads the sky. Emissive surfaces, and the sky,
are also sampled with shadow rays, picked by their power, so a small lamp
or a sun converges quickly.

**What is baked.** The light of emissive surfaces and of unlit `BASIC`
materials, the light of a cube or an equirectangular `Scene.background`
times `background_intensity`, and every bounce. The bounces include those
of directional, point and spot lights. The direct light of these three is
left to the materials, unless `analytic_lights` is set.

**What is read.** Only the colors of the materials: a texture map is not
read, and every surface is opaque. A metal has no diffuse color. A mesh
with no `uv1` stops light and reflects none. Skinned, instanced and batched
meshes, and the other lights, are left out, as three.js leaves them out.

**What differs from three.js.** The rays are traced on the CPU, where
three.js needs WebGPU and the `three-mesh-bvh` package. The sky is read
from its own texels, where three.js reads the first level of its PMREM.
"""

from core.assets import Assets
from core.background import CUBE_BACKGROUND, TEXTURE_BACKGROUND
from core.buffer_geometry import POSITION, UV1
from core.object3d import NO_PARENT
from core.ordinal import require_non_negative, require_positive
from core.scene import Scene
from lights.light import DIRECTIONAL, POINT, SPOT
from lights.lighting import falloff
from lights.vxgi_cone_tracer import pcg_hash
from materials.material import (
    BACK_SIDE,
    BASIC,
    DEPTH,
    DISTANCE,
    FRONT_SIDE,
    Material,
    NORMALS,
    PHYSICAL,
    STANDARD,
)
from math.sine import fraction
from math.smoothstep import smoothstep
from math.triangle_bvh import BvhHit, TriangleBvh, UNBOUNDED_RAY
from math.utils import rec709_luminance
from math.vector2 import Vector2
from math.vector3 import Vector3
from render.cube_texture import (
    Basis3,
    CubeTexture,
    env_rotation,
    equirect_uv,
)
from render.framebuffer import Color, FloatColor
from render.srgb import srgb_to_linear
from render.texture import Texture
from renderers.light_mapper import (
    BakePoint,
    IrradianceSource,
    LightMapper,
    material_runs,
    stream_vertex,
)
from std.math import cos, pi, sin, sqrt
from units.si import Length, METER


# The cells of the sky, sampled by their power: around, and up. three.js's
# `SKY_COLUMNS` and `SKY_ROWS`. Each is a power of two.
comptime SKY_COLUMNS = 128
comptime SKY_ROWS = 64
# A cell's power is measured in a grid of this many directions a side.
comptime SKY_GRID = 8

comptime PI = Float32(pi)

# The steps of the additive sequences in two and in three dimensions,
# three.js's `R2_STEPS` and `R3_STEPS`.
comptime R2_X = UInt32(3242174889)
comptime R2_Y = UInt32(2447445414)
comptime R3_X = UInt32(3518319155)
comptime R3_Y = UInt32(2882110345)
comptime R3_Z = UInt32(2360945575)


def _step(step: UInt32, index: Int) -> Float32:
    """Return a term of one dimension of an additive sequence, from zero up
    to one: three.js's `rSequence`."""
    return Float32((step * UInt32(index)) >> 8) * Float32(1.0 / 16777216.0)


def r2_sequence(index: Int) -> Vector2:
    """Return a term of the R2 sequence, three.js's
    `rSequence( index, 2 )`.

    Args:
        index: The term, from zero.

    Returns:
        Two numbers from zero up to one.
    """
    return Vector2(_step(R2_X, index), _step(R2_Y, index))


def r3_sequence(index: Int) -> Vector3:
    """Return a term of the R3 sequence, three.js's
    `rSequence( index, 3 )`.

    Args:
        index: The term, from zero.

    Returns:
        Three numbers from zero up to one.
    """
    return Vector3(_step(R3_X, index), _step(R3_Y, index), _step(R3_Z, index))


def orthonormal_basis(normal: Vector3) -> Tuple[Vector3, Vector3]:
    """Return two unit directions square to a normal and to each other:
    three.js r188's TSL `orthonormalBasis`, from Duff et al. 2017,
    "Building an Orthonormal Basis, Revisited".

    Args:
        normal: The unit normal.

    Returns:
        The tangent and the bitangent. With the normal they are
        right-handed.
    """
    var sign = Float32(1) if normal.z >= 0 else Float32(-1)
    var a = -1 / (sign + normal.z)
    var b = normal.x * normal.y * a
    return (
        Vector3(normal.x * normal.x * a * sign + 1, b * sign, -normal.x * sign),
        Vector3(b, normal.y * normal.y * a + sign, -normal.y),
    )


def _linear(color: Color) -> Vector3:
    """Return a stored color as linear light."""
    return Vector3(
        srgb_to_linear(Float32(color.r) / 255),
        srgb_to_linear(Float32(color.g) / 255),
        srgb_to_linear(Float32(color.b) / 255),
    )


def _brightness(light: Vector3) -> Float32:
    """Return the luminance of linear light."""
    return rec709_luminance(light.x, light.y, light.z)


def _weight(density: Float32, other: Float32) -> Float32:
    """Return the power heuristic's share of one of two ways to sample the
    same light: three.js's `misWeight`."""
    return (
        density
        * density
        / max(density * density + other * other, Float32(1e-20))
    )


@fieldwise_init
struct _Surface(ImplicitlyCopyable):
    """What a triangle does to light: its diffuse color, the light it
    gives, and the sides it is seen from."""

    var color: Vector3
    var emission: Vector3
    var front: Bool
    var back: Bool

    def __init__(out self, material: Material, reflects: Bool):
        """Read a material. One that cannot reflect, for want of a light
        map, has no color."""
        self.color = Vector3(0, 0, 0)
        self.emission = Vector3(0, 0, 0)
        self.front = material.side != BACK_SIDE
        self.back = material.side != FRONT_SIDE
        if material.kind == BASIC:
            # An unlit surface gives its color.
            self.emission = _linear(material.color)
            return
        var colorless = (
            material.kind == NORMALS
            or material.kind == DEPTH
            or material.kind == DISTANCE
        )
        if colorless:
            return
        var metal = Float32(0)
        if material.kind == STANDARD or material.kind == PHYSICAL:
            metal = material.metalness
        if reflects:
            self.color = _linear(material.color) * (1 - metal)
        self.emission = _linear(material.emissive) * (
            material.emissive_intensity
        )


@fieldwise_init
struct _Emitter(ImplicitlyCopyable):
    """A triangle that gives light, picked by its power."""

    var corner: Vector3
    var edge1: Vector3
    var edge2: Vector3
    var normal: Vector3
    var area: Float32
    var front: Bool
    var back: Bool
    var emission: Vector3
    # Its part of the power of them all, and the sum of the parts up to it.
    var share: Float32
    var cumulative: Float32


@fieldwise_init
struct _Lamp(ImplicitlyCopyable):
    """A directional, point or spot light."""

    # Where it is, or the direction toward it for a directional light.
    var location: Vector3
    var is_local: Bool
    var is_spot: Bool
    var color: Vector3
    var distance: Float32
    var decay: Float32
    var cone: Float32
    var penumbra: Float32
    # From where the spot points back to the spot.
    var axis: Vector3


struct RayTracedRadiosity(IrradianceSource, Movable):
    """Diffuse global illumination of a scene. See the module docstring."""

    # The rays a point casts for each sample, three.js's `rays`. It can
    # change between samples.
    var rays: Int
    # How many rounds solve the bounces. Each round adds one bounce, and
    # none leaves the bounces out.
    var bounces: Int
    # The samples of the last round, and the size of its light map.
    var cache_samples: Int
    var cache_size: Int
    # How far above a surface a ray starts.
    var bias: Length
    # Whether the direct light of directional, point and spot lights is
    # baked too: three.js's option of `rayTracedRadiosityIrradiance`.
    var analytic_lights: Bool
    var _bvh: TriangleBvh
    # One surface a triangle, and three light map coordinates.
    var _surfaces: List[_Surface]
    var _uvs: List[Vector2]
    var _emitters: List[_Emitter]
    var _lamps: List[_Lamp]
    # The bounced light, or a blank texture.
    var _cache: Texture
    # The scene's background.
    var _sky: SkyLight
    # The number of the first ray of the next sample, and of this one.
    var _next_ray: Int
    var _first_ray: Int

    def __init__(
        out self,
        *,
        rays: Int = 8,
        bounces: Int = 16,
        cache_samples: Int = 32,
        cache_size: Int = 256,
    ) raises:
        """Make a source with no scene. It is dark until `update`.

        Args:
            rays: The rays a point casts for each sample.
            bounces: How many rounds solve the bounces.
            cache_samples: The samples of the last round.
            cache_size: The width of the bounces' light map in texels.

        Raises:
            Error: If the rays, the samples or the size are not positive,
                or the bounces are negative.
        """
        require_positive(rays, "A radiosity needs a ray")
        require_non_negative(bounces, "A radiosity cannot take bounces away")
        require_positive(cache_samples, "A radiosity's cache needs a sample")
        require_positive(cache_size, "A radiosity's cache needs a texel")
        self.rays = rays
        self.bounces = bounces
        self.cache_samples = cache_samples
        self.cache_size = cache_size
        self.bias = Length(0.001, METER)
        self.analytic_lights = False
        self._bvh = TriangleBvh(List[Vector3]())
        self._surfaces = List[_Surface]()
        self._uvs = List[Vector2]()
        self._emitters = List[_Emitter]()
        self._lamps = List[_Lamp]()
        self._cache = Texture()
        self._sky = SkyLight()
        self._next_ray = rays
        self._first_ray = 0

    def update(mut self, scene: Scene, assets: Assets) raises:
        """Read the scene and solve its bounces. Call it again when the
        scene or its light changes.

        Args:
            scene: The scene. It must be current.
            assets: Where its geometries, materials and textures are.

        Raises:
            Error: If the scene is stale, or names something that is not in
                the assets.
        """
        require_positive(self.rays, "A radiosity needs a ray")
        self._cache = Texture()
        var mapped = self._collect(scene, assets)
        self._lamps = _collect_lamps(scene)
        self._sky = SkyLight(scene, assets)
        if self.bounces == 0:
            return
        # The bounces hold the direct light of the lights, so that it is
        # reflected.
        var asked = self.analytic_lights
        self.analytic_lights = True
        var cache = LightMapper(self.cache_size)
        for mesh in mapped:
            cache.add_object(scene, assets, mesh)
        for _ in range(self.bounces):  # pragma: no branch
            cache.reset()
            cache.update(scene, assets, self)
            self._cache = cache.texture()
        cache.reset()
        cache.update(scene, assets, self, self.cache_samples)
        self._cache = cache.texture()
        self.analytic_lights = asked

    def _collect(mut self, scene: Scene, assets: Assets) raises -> List[Int]:
        """Gather the visible meshes' triangles in the world, and return
        the meshes with a light map: three.js's `_collect`."""
        var corners = List[Vector3]()
        var mapped = List[Int]()
        self._surfaces = List[_Surface]()
        self._uvs = List[Vector2]()
        self._emitters = List[_Emitter]()
        var shown = List[Bool](length=scene.count(), fill=False)
        for id in scene.traverse_visible():
            shown[id.value] = True
        for which in range(len(scene.meshes)):
            ref mesh = scene.meshes[which]
            if not shown[mesh.node.value]:
                continue
            ref geometry = assets.geometries.get(mesh.geometry)
            var has_uv = geometry.has_attribute(UV1)
            if has_uv:
                mapped.append(which)
            var world = scene.world_matrix(mesh.node)
            # A mirror turns a triangle over, so its corners are swapped
            # back.
            var second = 1
            if world.determinant() < 0:
                second = 2
            ref positions = geometry.attribute_view(POSITION)
            for run in material_runs(scene, geometry, which):
                ref material = assets.materials.get(run.material)
                if not material.visible:
                    continue
                var surface = _Surface(material, has_uv)
                var slot = run.start
                while slot + 2 < run.end:
                    var slots = [slot, slot + second, slot + 3 - second]
                    for at in slots:  # pragma: no branch
                        var vertex = stream_vertex(geometry, at)
                        corners.append(
                            world.transform_point(positions.vector3(vertex))
                        )
                        var uv = Vector2(0, 0)
                        if has_uv:
                            ref mapping = geometry.attribute_view(UV1)
                            uv = Vector2(
                                mapping.component(vertex, 0),
                                mapping.component(vertex, 1),
                            )
                        self._uvs.append(uv)
                    self._surfaces.append(surface)
                    var last = len(corners)
                    _add_emitter(
                        self._emitters,
                        corners[last - 3],
                        corners[last - 2],
                        corners[last - 1],
                        surface,
                    )
                    slot += 3
        _share_power(self._emitters)
        self._bvh = TriangleBvh(corners^)
        return mapped^

    def begin_sample(mut self):
        """Go on to the next rays of the sequences."""
        self._first_ray = self._next_ray
        self._next_ray += self.rays

    def irradiance(self, point: BakePoint) raises -> Vector3:
        """Return the light that falls on a point, from this sample's rays:
        three.js's `_gather`.

        Args:
            point: The point.

        Returns:
            The irradiance: linear red, green and blue, in lux.
        """
        var normal = point.normal
        if not (normal.length() > 1e-8):
            normal = Vector3(0, 1, 0)
        var face = point.face_normal
        if not (face.length() > 0):
            face = normal
        if face.dot(normal) < 0:
            face = -face
        var stand = _Stand(
            point.position + face * self.bias.to(METER), normal, face
        )
        # One of nine offsets a texel, which keeps the texels beside it from
        # casting the same rays. three.js counts a pixel's row from the
        # bottom of the light map.
        var texel = UInt32(point.column) + UInt32(point.row) * 65536
        var seed = min(UInt32(pcg_hash(texel) * 9), 8) * 8
        var offsets = Array[Float32, 8](fill=0)
        for at in range(8):  # pragma: no branch
            offsets[at] = pcg_hash(seed + UInt32(at))
        var gathered = Vector3(0, 0, 0)
        # There is a ray, as `update` asks.
        for ray in range(self.rays):  # pragma: no branch
            var index = self._first_ray + ray
            var u = r2_sequence(index)
            gathered = gathered + self._gather_ray(
                stand,
                fraction(offsets[0] + u.x),
                fraction(offsets[1] + u.y),
            )
            var w = r3_sequence(index)
            if len(self._emitters) > 0:
                gathered = gathered + self._gather_emitter(
                    stand,
                    Vector3(
                        fraction(offsets[2] + w.x),
                        fraction(offsets[3] + w.y),
                        fraction(offsets[4] + w.z),
                    ),
                )
            if self._sky.total > 0:
                gathered = gathered + self._gather_sky(
                    stand,
                    Vector3(
                        fraction(offsets[5] + w.x),
                        fraction(offsets[6] + w.y),
                        fraction(offsets[7] + w.z),
                    ),
                )
        var light = gathered / Float32(self.rays)
        if self.analytic_lights:
            for lamp in self._lamps:
                light = light + self._lit_by(stand, lamp)
        return light

    def _gather_ray(
        self, stand: _Stand, u: Float32, v: Float32
    ) raises -> Vector3:
        """Return the light along one ray over the hemisphere, times pi."""
        var basis = orthonormal_basis(stand.normal)
        var radius = sqrt(u)
        var phi = v * 2 * PI
        var direction = (
            basis[0] * (radius * cos(phi))
            + basis[1] * (radius * sin(phi))
            + stand.normal * sqrt(max(1 - u, 0))
        )
        if not (direction.dot(stand.face) > 0):
            return Vector3(0, 0, 0)
        var hit = self._bvh.first_hit(stand.origin, direction)
        if not Bool(hit):
            if not (self._sky.total > 0):
                return Vector3(0, 0, 0)
            # Weighed against the shadow rays to the sky.
            return self._sky.light(direction) * (
                PI
                * _weight(
                    stand.normal.dot(direction) / PI,
                    self._sky.density(direction),
                )
            )
        return self._reflected(hit.value())

    def _reflected(self, hit: BvhHit) -> Vector3:
        """Return the bounced light that leaves a surface, times pi. The
        light the surface gives is not in it: the shadow rays find it."""
        ref surface = self._surfaces[hit.triangle]
        var seen = surface.front if hit.front else surface.back
        if self._cache.is_blank() or not seen:
            return Vector3(0, 0, 0)
        ref a = self._uvs[hit.triangle * 3]
        ref b = self._uvs[hit.triangle * 3 + 1]
        ref c = self._uvs[hit.triangle * 3 + 2]
        var w = 1 - hit.u - hit.v
        var light = self._cache.sample(
            a.x * w + b.x * hit.u + c.x * hit.v,
            a.y * w + b.y * hit.u + c.y * hit.v,
        )
        return surface.color * Vector3(light.r, light.g, light.b)

    def _gather_emitter(self, stand: _Stand, v: Vector3) -> Vector3:
        """Return the light of a point on a surface that gives light, the
        surface picked by its power."""
        var low = 0
        var high = len(self._emitters) - 1
        while low < high:
            var middle = (low + high) // 2
            if self._emitters[middle].cumulative < v.x:
                low = middle + 1
            else:
                high = middle
        ref emitter = self._emitters[low]
        var s = sqrt(v.y)
        var at = (
            emitter.corner
            + emitter.edge1 * (s * (1 - v.z))
            + emitter.edge2 * (s * v.z)
        )
        var toward = at - stand.origin
        var squared = max(toward.length_sq(), Float32(1e-8))
        var distance = sqrt(squared)
        var direction = toward / distance
        var turned = -emitter.normal.dot(direction)
        if emitter.back:
            turned = abs(turned) if emitter.front else -turned
        var received = stand.normal.dot(direction)
        if not (received > 0 and turned > 0 and direction.dot(stand.face) > 0):
            return Vector3(0, 0, 0)
        if self._bvh.any_hit(stand.origin, direction, distance * 0.999):
            return Vector3(0, 0, 0)
        return emitter.emission * (
            received * turned * emitter.area / squared / emitter.share
        )

    def _gather_sky(self, stand: _Stand, v: Vector3) raises -> Vector3:
        """Return the light of a direction of the sky, its cell picked by
        its power."""
        var picked = self._sky.pick(v)
        var received = stand.normal.dot(picked.direction)
        if not (
            received > 0
            and picked.density > 0
            and picked.direction.dot(stand.face) > 0
        ):
            return Vector3(0, 0, 0)
        if self._bvh.any_hit(stand.origin, picked.direction):
            return Vector3(0, 0, 0)
        return self._sky.light(picked.direction) * (
            received * _weight(picked.density, received / PI) / picked.density
        )

    def _lit_by(self, stand: _Stand, lamp: _Lamp) -> Vector3:
        """Return the direct light of one light, behind a shadow ray."""
        var direction = lamp.location
        var reach = UNBOUNDED_RAY
        var strength = Float32(1)
        if lamp.is_local:
            var toward = lamp.location - stand.origin
            var distance = toward.length()
            direction = toward / max(distance, Float32(1e-8))
            # The ray ends before the light.
            reach = max(distance * 0.999, Float32(1e-6))
            strength = falloff(distance, lamp.decay, lamp.distance)
            if lamp.is_spot:
                strength *= smoothstep(
                    lamp.cone, lamp.penumbra, direction.dot(lamp.axis)
                )
        var received = stand.normal.dot(direction)
        if not (received > 0 and direction.dot(stand.face) > 0):
            return Vector3(0, 0, 0)
        var light = lamp.color * (received * strength)
        if not (light.x + light.y + light.z > 0):
            return Vector3(0, 0, 0)
        if self._bvh.any_hit(stand.origin, direction, reach):
            return Vector3(0, 0, 0)
        return light


@fieldwise_init
struct _Stand(ImplicitlyCopyable):
    """Where rays start: above a surface, with its normal and the normal of
    its own plane, both unit and on the same side."""

    var origin: Vector3
    var normal: Vector3
    var face: Vector3


def _add_emitter(
    mut emitters: List[_Emitter],
    a: Vector3,
    b: Vector3,
    c: Vector3,
    surface: _Surface,
):
    """Keep a triangle that gives light and has a size. Its `share` holds
    its power until `_share_power`."""
    var power = _brightness(surface.emission)
    if not (power > 0):
        return
    var normal = b - a
    normal.cross(c - a)
    var area = normal.length() / 2
    if not (area > 0):
        return
    if surface.front and surface.back:
        power *= 2
    emitters.append(
        _Emitter(
            a,
            b - a,
            c - a,
            normal / (area * 2),
            area,
            surface.front,
            surface.back,
            surface.emission,
            power * area,
            0,
        )
    )


def _share_power(mut emitters: List[_Emitter]):
    """Turn each emitter's power into its share of them all: three.js's
    `createEmitters`."""
    var total = Float64(0)
    for emitter in emitters:
        total += Float64(emitter.share)
    var sum = Float64(0)
    for at in range(len(emitters)):
        sum += Float64(emitters[at].share)
        emitters[at].cumulative = Float32(sum / total)
        emitters[at].share = Float32(Float64(emitters[at].share) / total)


def _collect_lamps(scene: Scene) raises -> List[_Lamp]:
    """Return the scene's visible directional, point and spot lights."""
    var lamps = List[_Lamp]()
    for light in scene.lights:
        var is_spot = light.kind == SPOT
        var is_local = is_spot or light.kind == POINT
        if not (is_local or light.kind == DIRECTIONAL):
            continue
        if not scene.light_shown(light):
            continue
        var position = scene.world_position(light.node)
        var target = Vector3(0, 0, 0)
        if light.target != NO_PARENT:
            target = scene.world_position(light.target)
        var axis = position - target
        axis.normalize()
        var radiance = light.radiance()
        lamps.append(
            _Lamp(
                position if is_local else axis,
                is_local,
                is_spot,
                Vector3(radiance.r, radiance.g, radiance.b),
                light.distance,
                light.decay,
                cos(light.angle.value),
                cos(light.angle.value * (1 - light.penumbra)),
                axis,
            )
        )
    return lamps^


@fieldwise_init
struct SkyPick(ImplicitlyCopyable):
    """A direction of the sky, and how often it is picked over the sphere."""

    var direction: Vector3
    var density: Float32


def _sky_height(row: Float32) -> Float32:
    """Return the height of the lower edge of a row of the sky's cells."""
    return sin((row / SKY_ROWS - 0.5) * PI)


def _sky_direction(column: Float32, height: Float32) -> Vector3:
    """Return the direction at a column of the sky's cells and a height."""
    var phi = (column / SKY_COLUMNS - 0.5) * 2 * PI
    var radius = sqrt(max(1 - height * height, 0))
    return Vector3(radius * cos(phi), height, radius * sin(phi))


struct SkyLight(Movable):
    """The scene's background as light: three.js's `_createSky`. Its table
    is dark, with a `total` of zero, for a scene with no sky."""

    # The background: a cube, or a panorama.
    var cube: Optional[CubeTexture]
    var panorama: Texture
    var intensity: Float32
    var rotation: Basis3
    # Each cell's power, and the sum of its row up to it.
    var powers: List[Float32]
    var sums: List[Float32]
    # Each row's power, and the sum of the rows up to it.
    var row_powers: List[Float32]
    var row_sums: List[Float32]
    var total: Float32

    def __init__(out self):
        """Make a sky with no light."""
        self.cube = None
        self.panorama = Texture()
        self.intensity = 0
        self.rotation = Basis3()
        self.powers = List[Float32]()
        self.sums = List[Float32]()
        self.row_powers = List[Float32]()
        self.row_sums = List[Float32]()
        self.total = 0

    def __init__(out self, scene: Scene, assets: Assets) raises:
        """Measure the power of a scene's background.

        Args:
            scene: The scene.
            assets: Where its background is.

        Raises:
            Error: If the background is not in the assets, or its rotation
                is not finite.
        """
        self = Self()
        ref background = scene.background
        if background.kind == CUBE_BACKGROUND:
            self.cube = CubeTexture(
                copy=assets.cube_textures.get(background.cube)
            )
        elif background.kind == TEXTURE_BACKGROUND:
            ref image = assets.textures.get(background.texture)
            if not image.mapping.is_equirectangular():
                return
            self.panorama = Texture(copy=image)
        else:
            return
        self.intensity = scene.background_intensity
        self.rotation = env_rotation(scene.background_rotation)
        for row in range(SKY_ROWS):  # pragma: no branch
            var lower = _sky_height(Float32(row))
            var upper = _sky_height(Float32(row + 1))
            var share = (upper - lower) * (
                2 * PI / (SKY_COLUMNS * SKY_GRID * SKY_GRID)
            )
            var sum = Float32(0)
            for column in range(SKY_COLUMNS):  # pragma: no branch
                var power = share * self._measure(column, lower, upper)
                # Light with no number counts as none.
                if not (power > 0 and power < 1e30):
                    power = 0
                sum += power
                self.powers.append(power)
                self.sums.append(sum)
            self.total += sum
            self.row_powers.append(sum)
            self.row_sums.append(self.total)

    def _measure(self, column: Int, lower: Float32, upper: Float32) -> Float32:
        """Return the sum of the luminance over a cell's grid."""
        var sum = Float32(0)
        for i in range(SKY_GRID):  # pragma: no branch
            for j in range(SKY_GRID):  # pragma: no branch
                var height = lower + (upper - lower) * (
                    (Float32(j) + 0.5) / SKY_GRID
                )
                sum += _brightness(
                    self._texel(
                        _sky_direction(
                            Float32(column) + (Float32(i) + 0.5) / SKY_GRID,
                            height,
                        )
                    )
                )
        return sum

    def _texel(self, direction: Vector3) -> Vector3:
        """Return the background's own color in a direction of its own."""
        var seen: FloatColor
        if Bool(self.cube):
            seen = self.cube.value().sample(direction)
        else:
            var at = equirect_uv(direction)
            seen = self.panorama.sample(at.x, at.y)
        return Vector3(seen.r, seen.g, seen.b)

    def light(self, direction: Vector3) -> Vector3:
        """Return the sky's light in a direction of the world.

        Args:
            direction: The unit direction.

        Returns:
            Its linear light. Ask only when `total` is above zero.
        """
        return self._texel(self.rotation.turn(direction)) * self.intensity

    def density(self, direction: Vector3) -> Float32:
        """Return how often `pick` gives a direction of the world.

        Args:
            direction: The unit direction.

        Returns:
            The density over the solid angle.
        """
        var at = equirect_uv(self.rotation.turn(direction))
        var column = min(Int(at.x * SKY_COLUMNS), SKY_COLUMNS - 1)
        var row = min(Int(at.y * SKY_ROWS), SKY_ROWS - 1)
        return self._cell_density(row, column)

    def _cell_density(self, row: Int, column: Int) -> Float32:
        """Return a cell's share of the power over its solid angle."""
        var solid = (
            _sky_height(Float32(row + 1)) - _sky_height(Float32(row))
        ) * (2 * PI / SKY_COLUMNS)
        return self.powers[row * SKY_COLUMNS + column] / (self.total * solid)

    def pick(self, v: Vector3) -> SkyPick:
        """Return a direction of the world, its cell picked by its power
        with the first number, and its place in the cell with the others.

        Args:
            v: Three numbers from zero up to one.

        Returns:
            The direction and its density.
        """
        var goal = v.x * self.total
        var row = _search(self.row_sums, 0, SKY_ROWS, goal)
        goal -= self.row_sums[row] - self.row_powers[row]
        var column = _search(self.sums, row * SKY_COLUMNS, SKY_COLUMNS, goal)
        var lower = _sky_height(Float32(row))
        var upper = _sky_height(Float32(row + 1))
        var own = _sky_direction(
            Float32(column) + v.y, lower + (upper - lower) * v.z
        )
        # The turn is a rotation, so its transpose turns back.
        ref r = self.rotation
        return SkyPick(
            Vector3(
                r.e0 * own.x + r.e1 * own.y + r.e2 * own.z,
                r.e3 * own.x + r.e4 * own.y + r.e5 * own.z,
                r.e6 * own.x + r.e7 * own.y + r.e8 * own.z,
            ),
            self._cell_density(row, column),
        )


def _search(sums: List[Float32], offset: Int, count: Int, goal: Float32) -> Int:
    """Return the first of some sums that is above a goal, or the last."""
    var low = 0
    var high = count - 1
    while low < high:
        var middle = (low + high) // 2
        if sums[offset + middle] > goal:
            high = middle
        else:
            low = middle + 1
    return low
