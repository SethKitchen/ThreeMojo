# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Bakes a light probe grid from voxels: three.js r188's
`examples/jsm/lighting/LightProbeGridVoxelBaker.js`.

`bake_light_probe_grid` draws the scene into a cube at each probe. This
baker draws nothing. It fills a box of voxels with the scene's colors, and
walks rays through the voxels from each probe. Its cost does not grow with
the scene's triangles, so a city or a hall bakes in much less time.

```mojo
var baker = LightProbeGridVoxelBaker(grid)
baker.voxelize_scene(grid, scene, assets)
baker.start_bake(scene, assets)
while baker.baking:
    baker.step(grid)
```

**What is read.** The first directional light or sun, the background or a
captured sky, the light of emissive surfaces and unlit materials, and the
diffuse light that surfaces bounce. A metal keeps three tenths of its
color, which stands for the light it would mirror. Other lights are not
read: draw the grid with `bake_light_probe_grid` for them.

**A voxel is solid** when a triangle passes through it. So a railing blocks
light as a wall of voxels does. Leave thin things out with `layers`.

**A probe inside of a solid voxel** traces no ray. It takes the average of
the probes around it, spread over twelve rounds. With `seeds`, points in
open air, a probe that no seed's air reaches is filled in the same way.

**What differs from three.js.** Each pass runs on the CPU, and a value is a
`Float32` where three.js keeps half floats. three.js finds a `SkyMesh` in
the scene and draws it into a cube. Here you draw it, with `scene_cube`,
and give the cube to `start_bake`. A `Scene.background_node`
colors the sky at time zero. A background with no direction, a texture
stretched over the view, gives no light.
"""

from core.assets import Assets
from core.background import COLOR_BACKGROUND
from core.layers import Layers
from core.object3d import NO_PARENT
from core.ordinal import require_non_negative, require_positive
from core.scene import Scene
from lights.light import DIRECTIONAL
from lights.light_probe_grid import LightProbeGrid
from lights.vxgi_cone_tracer import pcg_hash
from lights.vxgi_scene_collector import (
    TRIANGLE_STRIDE,
    collect_scene_triangles,
)
from materials.node_program_id import NO_NODES
from math.bounds import Box3
from math.finite import require_positive_finite
from math.sine import fraction
from math.spherical_harmonics3 import (
    SH_COUNT,
    SphericalHarmonics3,
    sh_basis,
)
from math.vector3 import Vector3
from render.cube_texture import CubeTexture
from render.framebuffer import FloatColor
from render.srgb import srgb_to_linear
from renderers.ray_traced_radiosity import SkyLight
from renderers.scene_nodes import BACKGROUND_NODE_SIZE, background_node_cube
from std.math import ceil, cos, floor, pi, sin, sqrt
from units.si import Length, METER


comptime PI = Float32(pi)
# How often the light of the lit probes spreads into the ones with none.
comptime DILATION_PASSES = 12
# How many voxels the grid's longest side takes when no size is asked for.
comptime DEFAULT_VOXELS = 128
# What a metal's color loses, three.js's `1 - metalness * 0.7`.
comptime METAL_LOSS = Float32(0.7)
# The most voxels a baker holds.
comptime MAX_VOXELS = 1 << 28


@fieldwise_init
struct VoxelBox(ImplicitlyCopyable):
    """A solid box for `voxelize_boxes`, its sides along the axes."""

    # Its middle and its size, in meters.
    var center: Vector3
    var size: Vector3
    # Its diffuse color and the light it gives, linear.
    var color: FloatColor
    var emissive: FloatColor


@fieldwise_init
struct _March(ImplicitlyCopyable):
    """Where a ray through the voxels stops."""

    var hit: Bool
    var x: Int
    var y: Int
    var z: Int
    # How far it went, in meters, and the side of the voxel it came to.
    var distance: Float32
    var normal: Vector3


def _byte(value: Float32) -> Int:
    """Return a fraction as a byte, rounded and held in range."""
    return min(255, max(0, Int(floor(value * 255 + 0.5))))


def _root_byte(value: Float32) -> UInt8:
    """Return a color as the byte of its square root, as three.js stores
    it."""
    return UInt8(_byte(sqrt(max(value, 0))))


def fibonacci_ray(probe: Int, ray: Int, rays: Int, seed: Int) -> Vector3:
    """Return a ray of an even spread over the sphere, turned about two
    axes by a hash of the probe: three.js's `rayDir`.

    Args:
        probe: The probe's number.
        ray: The ray, from zero.
        rays: How many rays there are.
        seed: The pass's own number.

    Returns:
        The unit direction.
    """
    var one = pcg_hash(UInt32(probe) * 7 + UInt32(seed) * 7919)
    var two = pcg_hash(UInt32(probe) * 13 + UInt32(seed) * 104729 + 3)
    var z = 1 - (Float32(ray) * 2 + 1) / Float32(rays)
    var radius = sqrt(max(1 - z * z, 0))
    var phi = fraction(Float32(ray) * Float32(0.6180339887) + one) * PI * 2
    var x = radius * cos(phi)
    var y = radius * sin(phi)
    var turn = two * PI * 2
    return Vector3(
        x, y * cos(turn) - z * sin(turn), y * sin(turn) + z * cos(turn)
    )


struct LightProbeGridVoxelBaker(Movable):
    """Fills a grid's probes from voxels. See the module docstring."""

    # The edge of a voxel, and how many there are along each axis: the
    # grid's box and one voxel around it.
    var voxel_size: Length
    var count_x: Int
    var count_y: Int
    var count_z: Int
    # The rays a probe traces in a pass, the passes after the first, and
    # the level layers of probes one `step` traces.
    var rays: Int
    var bounces: Int
    var layers_per_step: Int
    # Points in open air, or none for every voxel with nothing in it.
    var seeds: List[Vector3]
    # Four bytes a voxel, x fastest and then y: the square root of its
    # linear color, and 255 when it is solid. They can be changed: call
    # `update_probe_validity` after that.
    var voxels: List[UInt8]
    # Three floats a voxel, the light it gives, or an empty list.
    var emissive: List[Float32]
    # Which probes trace rays.
    var valid: List[Bool]
    # How many triangles the last `voxelize_scene` read.
    var triangles: Int
    # Whether `step` has work left, and whether a bake is done.
    var baking: Bool
    var done: Bool
    var _low: Vector3
    var _toward_sun: Vector3
    var _sun: Vector3
    var _shadows: Bool
    var _sky: SkyLight
    var _cube: Optional[CubeTexture]
    var _color: Vector3
    var _pass: Int
    var _layer: Int
    var _layers: Int
    # The probes of the pass in work.
    var _fresh: List[SphericalHarmonics3]

    def __init__(
        out self,
        grid: LightProbeGrid,
        *,
        voxel_size: Optional[Length] = None,
        rays: Int = 128,
        bounces: Int = 2,
        layers_per_step: Int = 8,
        var seeds: List[Vector3] = [],
    ) raises:
        """Make a baker for a grid, with no solid voxel.

        Args:
            grid: The grid. A grid of another size or resolution needs
                another baker.
            voxel_size: The edge of a voxel, or none for the grid's
                longest side over 128.
            rays: The rays a probe traces in a pass.
            bounces: How many times light bounces after the first pass.
            layers_per_step: The level layers of probes one `step` traces.
            seeds: Points in open air, or none.

        Raises:
            Error: If the grid is refused by its `validate`, a count is out
                of range, the voxel size is not positive, or there are more
                than 2^28 voxels.
        """
        grid.validate()
        require_positive(rays, "A voxel baker needs a ray")
        require_non_negative(
            bounces, "A voxel baker's bounces cannot be negative"
        )
        require_positive(layers_per_step, "A voxel baker's step needs a layer")
        var width = Float64(grid.width.to(METER))
        var height = Float64(grid.height.to(METER))
        var depth = Float64(grid.depth.to(METER))
        var edge = max(width, max(height, depth)) / DEFAULT_VOXELS
        if Bool(voxel_size):
            edge = Float64(voxel_size.value().to(METER))
        require_positive_finite(edge, "A voxel's size must be positive")
        var spans = [width / edge, height / edge, depth / edge]
        var total = Float64(1)
        for span in spans:  # pragma: no branch
            total *= span + 3
        if not (total <= Float64(MAX_VOXELS)):
            raise Error("A voxel baker's voxels are more than this port holds")
        self.voxel_size = Length(Float32(edge), METER)
        self.count_x = Int(ceil(spans[0])) + 2
        self.count_y = Int(ceil(spans[1])) + 2
        self.count_z = Int(ceil(spans[2])) + 2
        self.rays = rays
        self.bounces = bounces
        self.layers_per_step = layers_per_step
        self.seeds = seeds^
        self.voxels = List[UInt8](
            length=self.count_x * self.count_y * self.count_z * 4, fill=0
        )
        self.emissive = List[Float32]()
        self.valid = List[Bool](length=grid.count(), fill=True)
        self.triangles = 0
        self.baking = False
        self.done = False
        self._low = grid.low() - Vector3(
            Float32(edge), Float32(edge), Float32(edge)
        )
        self._toward_sun = Vector3(0, 1, 0)
        self._sun = Vector3(0, 0, 0)
        self._shadows = False
        self._sky = SkyLight()
        self._cube = None
        self._color = Vector3(0, 0, 0)
        self._pass = 0
        self._layer = 0
        self._layers = grid.resolution_y
        self._fresh = List[SphericalHarmonics3]()

    def _fit(mut self, grid: LightProbeGrid) raises:
        """Follow a grid that was moved, and refuse one that was cut
        another way."""
        grid.validate()
        if grid.count() != len(self.valid) or grid.resolution_y != self._layers:
            raise Error("A voxel baker's grid cannot change its resolution")
        var edge = self.voxel_size.to(METER)
        self._low = grid.low() - Vector3(edge, edge, edge)

    def _slot(self, point: Vector3) -> Optional[Int]:
        """Return the voxel that holds a point, or none outside."""
        var edge = self.voxel_size.to(METER)
        var from_low = (point - self._low) / edge
        var x = floor(from_low.x)
        var y = floor(from_low.y)
        var z = floor(from_low.z)
        if not (
            x >= 0
            and y >= 0
            and z >= 0
            and x < Float32(self.count_x)
            and y < Float32(self.count_y)
            and z < Float32(self.count_z)
        ):
            return None
        return self._at(Int(x), Int(y), Int(z))

    def _at(self, x: Int, y: Int, z: Int) -> Int:
        """Return a voxel's place."""
        return x + self.count_x * (y + self.count_y * z)

    def _solid(self, x: Int, y: Int, z: Int) -> Float32:
        """Return one for a solid voxel and zero for air, the voxels at the
        edges going on outside."""
        var at = self._at(
            min(max(x, 0), self.count_x - 1),
            min(max(y, 0), self.count_y - 1),
            min(max(z, 0), self.count_z - 1),
        )
        return 1 if self.voxels[at * 4 + 3] > 0 else 0

    def voxelize_scene(
        mut self,
        grid: LightProbeGrid,
        scene: Scene,
        assets: Assets,
        layers: Layers = Layers(),
        min_opacity: Float32 = 0.2,
    ) raises:
        """Fill the voxels from the visible meshes. Each voxel takes the
        average of the colors that pass through it.

        Args:
            grid: The grid, where it is now.
            scene: The scene. It must be current.
            assets: Where its geometries, materials and textures are.
            layers: The layers a mesh must share one of. Put what must not
                block light, a sky's box or a helper, on another layer.
            min_opacity: A triangle less opaque than this is left out.

        Raises:
            Error: If the grid was cut another way, or the scene is refused
                by `collect_scene_triangles`.
        """
        self._fit(grid)
        var edge = self.voxel_size.to(METER)
        var high = self._low + Vector3(
            Float32(self.count_x) * edge,
            Float32(self.count_y) * edge,
            Float32(self.count_z) * edge,
        )
        # A longest edge of a million voxels: a triangle is not split.
        var records = collect_scene_triangles(
            scene,
            assets,
            Box3(self._low, high),
            layers,
            edge,
            1 << 20,
            min_opacity,
            METAL_LOSS,
            True,
        )
        var count = self.count_x * self.count_y * self.count_z
        # Red, green, blue and the light, and how many points fell there.
        var sums = List[Float32](length=count * 7, fill=0)
        self.triangles = len(records) // TRIANGLE_STRIDE
        var glows = False
        for triangle in range(self.triangles):
            var at = triangle * TRIANGLE_STRIDE
            var light = SIMD[DType.float32, 8](
                Float32(_byte(records[at + 12])),
                Float32(_byte(records[at + 13])),
                Float32(_byte(records[at + 14])),
                max(records[at + 16], 0),
                max(records[at + 17], 0),
                max(records[at + 18], 0),
                1,
                0,
            )
            glows = glows or light[3] + light[4] + light[5] > 0
            self._fill_triangle(
                sums,
                Vector3(records[at], records[at + 1], records[at + 2]),
                Vector3(records[at + 4], records[at + 5], records[at + 6]),
                Vector3(records[at + 8], records[at + 9], records[at + 10]),
                light,
            )
        self.emissive = List[Float32]()
        if glows:
            self.emissive = List[Float32](length=count * 3, fill=0)
        for voxel in range(count):  # pragma: no branch
            var points = sums[voxel * 7 + 6]
            var share = Float32(0)
            if points > 0:
                share = 1 / points
            for channel in range(3):  # pragma: no branch
                self.voxels[voxel * 4 + channel] = _root_byte(
                    sums[voxel * 7 + channel] * share / 255
                )
                if glows:
                    self.emissive[voxel * 3 + channel] = (
                        sums[voxel * 7 + 3 + channel] * share
                    )
            self.voxels[voxel * 4 + 3] = 255 if points > 0 else 0
        self.update_probe_validity(grid)

    def _fill_triangle(
        self,
        mut sums: List[Float32],
        a: Vector3,
        b: Vector3,
        c: Vector3,
        light: SIMD[DType.float32, 8],
    ):
        """Add a triangle's color at points a third of a voxel apart, row by
        row from its longest edge: three.js's `rasterizeTriangle`."""
        var low = a
        var right = b
        var top = c
        var ab = a.distance_to_squared(b)
        var bc = b.distance_to_squared(c)
        var ca = c.distance_to_squared(a)
        if bc >= ab and bc >= ca:
            low = b
            right = c
            top = a
            ab = bc
        elif ca >= ab:
            low = c
            right = a
            top = b
            ab = ca
        var along = right - low
        var up = top - low
        var base = sqrt(ab)
        var normal = along
        normal.cross(up)
        # The collector leaves out a triangle of no size, so the base is
        # not zero.
        var altitude = normal.length() / base
        var gap = self.voxel_size.to(METER) / 3
        var rows = max(1, Int(ceil(altitude / gap)))
        for row in range(rows + 1):  # pragma: no branch
            var v = Float32(row) / Float32(rows)
            var columns = max(1, Int(ceil(base * (1 - v) / gap)))
            for column in range(columns + 1):  # pragma: no branch
                var u = Float32(column) / Float32(columns)
                var slot = self._slot(low + up * v + along * ((1 - v) * u))
                if not Bool(slot):
                    continue
                var at = slot.value() * 7
                for lane in range(7):  # pragma: no branch
                    sums[at + lane] += light[lane]

    def voxelize_boxes(
        mut self, grid: LightProbeGrid, boxes: List[VoxelBox]
    ) raises:
        """Fill the voxels from boxes, the last one winning. It costs less
        than a scene: a `generators.city` tower has such a box.

        Args:
            grid: The grid, where it is now.
            boxes: The boxes.

        Raises:
            Error: If the grid was cut another way.
        """
        self._fit(grid)
        var count = self.count_x * self.count_y * self.count_z
        self.voxels = List[UInt8](length=count * 4, fill=0)
        self.emissive = List[Float32]()
        self.triangles = 0
        for box in boxes:
            var light = box.emissive
            if light.r > 0 or light.g > 0 or light.b > 0:
                self.emissive = List[Float32](length=count * 3, fill=0)
                break
        var edge = self.voxel_size.to(METER)
        for box in boxes:
            var low = (box.center - box.size / 2 - self._low) / edge
            var high = (box.center + box.size / 2 - self._low) / edge
            for z in range(_first(low.z), _last(high.z, self.count_z) + 1):
                for y in range(_first(low.y), _last(high.y, self.count_y) + 1):
                    for x in range(
                        _first(low.x), _last(high.x, self.count_x) + 1
                    ):
                        self._fill(self._at(x, y, z), box)
        self.update_probe_validity(grid)

    def _fill(mut self, voxel: Int, box: VoxelBox):
        """Make a voxel a part of a box."""
        self.voxels[voxel * 4] = _root_byte(box.color.r)
        self.voxels[voxel * 4 + 1] = _root_byte(box.color.g)
        self.voxels[voxel * 4 + 2] = _root_byte(box.color.b)
        self.voxels[voxel * 4 + 3] = 255
        if len(self.emissive) > 0:
            self.emissive[voxel * 3] = max(box.emissive.r, 0)
            self.emissive[voxel * 3 + 1] = max(box.emissive.g, 0)
            self.emissive[voxel * 3 + 2] = max(box.emissive.b, 0)

    def update_probe_validity(mut self, grid: LightProbeGrid) raises:
        """Find the probes in open air. Both voxelizers call it. Call it
        after a change to `voxels` or `seeds`.

        Args:
            grid: The grid, where it is now.

        Raises:
            Error: If the grid was cut another way, or no seed is in open
                air.
        """
        self._fit(grid)
        var air = List[Bool]()
        if len(self.seeds) > 0:
            air = self._reach_air()
        for index in range(len(self.valid)):  # pragma: no branch
            # A probe is in the grid's box, and the voxels go around it.
            var voxel = self._slot(grid.position_of(index)).value()
            if len(air) > 0:
                self.valid[index] = air[voxel]
            else:
                self.valid[index] = self.voxels[voxel * 4 + 3] == 0

    def valid_probes(self) -> Int:
        """Return how many probes trace rays.

        Returns:
            The count.
        """
        var count = 0
        for valid in self.valid:  # pragma: no branch
            if valid:
                count += 1
        return count

    def _reach_air(self) raises -> List[Bool]:
        """Return which voxels the air of the seeds reaches, side by side:
        three.js's `floodFillAir`. A seed outside goes to the nearest
        voxel."""
        var reached = List[Bool](length=len(self.voxels) // 4, fill=False)
        var queue = List[Int]()
        var edge = self.voxel_size.to(METER)
        for seed in self.seeds:  # pragma: no branch
            var at = (seed - self._low) / edge
            self._visit(
                reached,
                queue,
                self._at(
                    _held(at.x, self.count_x),
                    _held(at.y, self.count_y),
                    _held(at.z, self.count_z),
                ),
            )
        if len(queue) == 0:
            raise Error("A voxel baker's seeds must be in open air")
        var row = self.count_x
        var sheet = self.count_x * self.count_y
        var head = 0
        while head < len(queue):
            var at = queue[head]
            head += 1
            var x = at % row
            var y = at // row % self.count_y
            var z = at // sheet
            if x > 0:
                self._visit(reached, queue, at - 1)
            if x < self.count_x - 1:
                self._visit(reached, queue, at + 1)
            if y > 0:
                self._visit(reached, queue, at - row)
            if y < self.count_y - 1:
                self._visit(reached, queue, at + row)
            if z > 0:
                self._visit(reached, queue, at - sheet)
            if z < self.count_z - 1:
                self._visit(reached, queue, at + sheet)
        return reached^

    def _visit(self, mut reached: List[Bool], mut queue: List[Int], at: Int):
        """Mark an air voxel, once."""
        if not reached[at] and self.voxels[at * 4 + 3] == 0:
            reached[at] = True
            queue.append(at)

    def start_bake(
        mut self,
        scene: Scene,
        assets: Assets,
        var sky: Optional[CubeTexture] = None,
    ) raises:
        """Read the light of a scene, and start a bake from the first pass.

        Args:
            scene: The scene. It must be current.
            assets: Where its background is.
            sky: What a ray that leaves the voxels sees, in place of the
                scene's background. Draw it with `scene_cube`, and hide the
                sun's disc first: the sun is a light of its own.

        Raises:
            Error: If the scene is stale, its background is not in the
                assets, or `background_node_cube` refuses its node.
        """
        self._sun = Vector3(0, 0, 0)
        self._shadows = False
        for light in scene.lights:
            if light.kind != DIRECTIONAL or not scene.light_shown(light):
                continue
            var toward = scene.world_position(light.node)
            if light.target != NO_PARENT:
                toward = toward - scene.world_position(light.target)
            if toward.length() > 0:
                toward.normalize()
            else:
                toward = Vector3(0, 1, 0)
            var radiance = light.radiance()
            self._toward_sun = toward
            self._sun = Vector3(radiance.r, radiance.g, radiance.b)
            self._shadows = light.cast_shadow
            break
        self._color = Vector3(0, 0, 0)
        self._sky = SkyLight()
        if not Bool(sky) and scene.background_node != NO_NODES:
            sky = background_node_cube(scene, assets, BACKGROUND_NODE_SIZE)
        if not Bool(sky):
            if scene.background.kind == COLOR_BACKGROUND:
                ref color = scene.background.color
                self._color = Vector3(
                    srgb_to_linear(Float32(color.r) / 255),
                    srgb_to_linear(Float32(color.g) / 255),
                    srgb_to_linear(Float32(color.b) / 255),
                )
            else:
                self._sky = SkyLight(scene, assets)
        self._cube = sky^
        self._pass = 0
        self._layer = 0
        self._fresh = List[SphericalHarmonics3](
            length=len(self.valid), fill=SphericalHarmonics3()
        )
        self.baking = True
        self.done = False

    def progress(self) -> Float32:
        """Return how much of the bake is done.

        Returns:
            A share from zero to one: the layers traced of all the passes.
        """
        if not self.baking:
            return 1 if self.done else 0
        var traced = self._pass * self._layers + self._layer
        return Float32(traced) / Float32((self.bounces + 1) * self._layers)

    def step(mut self, mut grid: LightProbeGrid) raises:
        """Trace the next layers. The last layer of a pass puts the pass
        into the grid. Nothing happens when no bake is in work.

        Args:
            grid: The grid. Its probes are replaced at the end of a pass.

        Raises:
            Error: If the grid was cut another way.
        """
        if not self.baking:
            return
        self._fit(grid)
        # The light of the pass before, at its own strength.
        var lit = LightProbeGrid.none()
        if self._pass > 0:
            lit = LightProbeGrid(copy=grid)
        var end = min(self._layer + self.layers_per_step, self._layers)
        for y in range(self._layer, end):  # pragma: no branch
            for z in range(grid.resolution_z):  # pragma: no branch
                for x in range(grid.resolution_x):  # pragma: no branch
                    var index = grid.index(x, y, z)
                    if self.valid[index]:
                        # three.js counts the probes layer by layer.
                        var number = x + grid.resolution_x * (
                            z + grid.resolution_z * y
                        )
                        var light = self._trace_probe(
                            grid.position_of(index), number, lit
                        )
                        self._fresh[index] = light
        self._layer = end
        if end < self._layers:
            return
        _spread(grid, self._fresh, self.valid)
        self._layer = 0
        self._pass += 1
        if self._pass > self.bounces:
            self.baking = False
            self.done = True

    def _trace_probe(
        self, origin: Vector3, number: Int, lit: LightProbeGrid
    ) -> SphericalHarmonics3:
        """Return the light around a probe, from its rays."""
        var sh = SphericalHarmonics3()
        for ray in range(self.rays):  # pragma: no branch
            var direction = fibonacci_ray(
                number, ray, self.rays, self._pass * 131 + 1
            )
            var light = self._trace_ray(origin, direction, lit)
            for index in range(SH_COUNT):  # pragma: no branch
                var basis = sh_basis(index, direction)
                sh.lanes[index * 3] += light.x * basis
                sh.lanes[index * 3 + 1] += light.y * basis
                sh.lanes[index * 3 + 2] += light.z * basis
        sh.scale(4 * PI / Float32(self.rays))
        return sh

    def _trace_ray(
        self, origin: Vector3, direction: Vector3, lit: LightProbeGrid
    ) -> Vector3:
        """Return the light along a ray: three.js's `traceRay`."""
        var edge = self.voxel_size.to(METER)
        var end = self._march(origin, direction)
        if not end.hit:
            if Bool(self._cube):
                var seen = self._cube.value().sample(direction)
                return Vector3(seen.r, seen.g, seen.b)
            if self._sky.total > 0:
                return self._sky.light(direction)
            return self._color
        # The normal is the slope of the voxels around, unless it is flat
        # or faces away from the side the ray came to.
        var slope = Vector3(
            self._solid(end.x - 1, end.y, end.z)
            - self._solid(end.x + 1, end.y, end.z),
            self._solid(end.x, end.y - 1, end.z)
            - self._solid(end.x, end.y + 1, end.z),
            self._solid(end.x, end.y, end.z - 1)
            - self._solid(end.x, end.y, end.z + 1),
        )
        var normal = end.normal
        if slope.dot(normal) > 0:
            slope.normalize()
            normal = slope
        var position = origin + direction * end.distance
        var received = Vector3(0, 0, 0)
        var facing = normal.dot(self._toward_sun)
        if facing > 0 and not (
            self._shadows
            and self._march(
                position + normal * (edge * 0.75), self._toward_sun
            ).hit
        ):
            received = self._sun * facing
        if not lit.is_empty():
            var bounced = lit.sh_at(position, normal).get_irradiance_at(normal)
            received = received + Vector3(
                max(bounced.x, 0), max(bounced.y, 0), max(bounced.z, 0)
            )
        var at = self._at(end.x, end.y, end.z)
        var red = Float32(self.voxels[at * 4]) / 255
        var green = Float32(self.voxels[at * 4 + 1]) / 255
        var blue = Float32(self.voxels[at * 4 + 2]) / 255
        var light = (
            Vector3(red * red, green * green, blue * blue) * received / PI
        )
        if len(self.emissive) > 0:
            light = light + Vector3(
                self.emissive[at * 3],
                self.emissive[at * 3 + 1],
                self.emissive[at * 3 + 2],
            )
        return light

    def _march(self, origin: Vector3, direction: Vector3) -> _March:
        """Walk a ray from voxel to voxel until a solid one, or out of
        them: three.js's `marchVoxels`."""
        var edge = self.voxel_size.to(METER)
        var start = (origin - self._low) / edge
        var way = Vector3(
            _slanted(direction.x),
            _slanted(direction.y),
            _slanted(direction.z),
        )
        var x = Int(floor(start.x))
        var y = Int(floor(start.y))
        var z = Int(floor(start.z))
        var step_x = 1 if way.x > 0 else -1
        var step_y = 1 if way.y > 0 else -1
        var step_z = 1 if way.z > 0 else -1
        var next = Vector3(
            (Float32(x + max(step_x, 0)) - start.x) / way.x,
            (Float32(y + max(step_y, 0)) - start.y) / way.y,
            (Float32(z + max(step_z, 0)) - start.z) / way.z,
        )
        var end = _March(False, 0, 0, 0, 0, Vector3(0, 1, 0))
        # A step leaves one voxel, so the walk ends.
        while (
            x >= 0
            and y >= 0
            and z >= 0
            and x < self.count_x
            and y < self.count_y
            and z < self.count_z
        ):
            if self.voxels[self._at(x, y, z) * 4 + 3] > 0:
                end.hit = True
                end.x = x
                end.y = y
                end.z = z
                return end
            if next.x < next.y and next.x < next.z:
                end.distance = next.x * edge
                end.normal = Vector3(Float32(-step_x), 0, 0)
                x += step_x
                next.x += abs(1 / way.x)
            elif next.y < next.z:
                end.distance = next.y * edge
                end.normal = Vector3(0, Float32(-step_y), 0)
                y += step_y
                next.y += abs(1 / way.y)
            else:
                end.distance = next.z * edge
                end.normal = Vector3(0, 0, Float32(-step_z))
                z += step_z
                next.z += abs(1 / way.z)
        return end


def _slanted(value: Float32) -> Float32:
    """Return a part of a direction that is not zero."""
    return Float32(1e-6) if abs(value) < 1e-6 else value


def _held(value: Float32, count: Int) -> Int:
    """Return the voxel of a coordinate, held in the voxels."""
    return Int(min(max(floor(value), 0), Float32(count - 1)))


def _first(value: Float32) -> Int:
    """Return the first voxel of a box along an axis."""
    return Int(max(floor(value), 0))


def _last(value: Float32, count: Int) -> Int:
    """Return the last voxel of a box along an axis, minus one for a box
    before them all."""
    return Int(max(min(floor(value), Float32(count - 1)), -1))


def _spread(
    mut grid: LightProbeGrid,
    fresh: List[SphericalHarmonics3],
    valid: List[Bool],
):
    """Put a pass's probes into the grid. A probe that traced no ray takes
    the average of the lit ones beside it, the near ones counting more, and
    the light goes one probe farther each round: three.js's
    `dilateMaterial`."""
    var probes = fresh.copy()
    var lit = valid.copy()
    var nx = grid.resolution_x
    var ny = grid.resolution_y
    var nz = grid.resolution_z
    for _ in range(DILATION_PASSES):  # pragma: no branch
        var before = probes.copy()
        var was = lit.copy()
        for index in range(len(probes)):  # pragma: no branch
            if was[index]:
                continue
            var x = index % nx
            var y = index // nx % ny
            var z = index // (nx * ny)
            var sum = SphericalHarmonics3()
            var weights = Float32(0)
            for k in range(max(z - 1, 0), min(z + 2, nz)):  # pragma: no branch
                for j in range(  # pragma: no branch
                    max(y - 1, 0), min(y + 2, ny)
                ):
                    for i in range(  # pragma: no branch
                        max(x - 1, 0), min(x + 2, nx)
                    ):
                        var beside = i + nx * (j + ny * k)
                        if not was[beside]:
                            continue
                        # Itself is not lit, so the way is one or more.
                        var way = abs(i - x) + abs(j - y) + abs(k - z)
                        sum.add_scaled(before[beside], 1 / Float32(way))
                        weights += 1 / Float32(way)
            if weights > 0:
                sum.scale(1 / weights)
                probes[index] = sum
                lit[index] = True
    grid.probes = probes^
