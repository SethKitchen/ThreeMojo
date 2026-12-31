# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Baking a box of light probes, from three.js
`examples/jsm/lighting/LightProbeGrid.js`'s `bake` and
`examples/jsm/lighting/LightProbeGridUtils.js`.

`bake_light_probe_grid` is three.js's `LightProbeGrid.bake( renderer,
scene, options )`. For each probe it draws the scene into a cube at the
probe, three.js's `CubeCamera`, and projects the cube onto the nine
spherical harmonic terms with `project_sh`: every texel of the cube, times
the basis and the exact solid angle of the texel.

**Bounces.** With `bounces` above zero, the bake runs again that many
times. Each pass draws the scene lit by a copy of the grid as the pass
before left it, so light bounces once more each pass. The first pass
draws the scene without the grid. A count above 16777216 is refused.

**Suns.** A sun's shadow is fit to one view camera, and a cube has six.
So the bake does as three.js's `replaceSunLights` does. Each sun that
casts is drawn as one directional light, whose shadow camera is fit to
the sphere around every mesh that casts: `replace_sun_lights`. The sun
comes back after the bake, `restore_sun_lights`.

It is here, beside the renderer, and not in `lights/`, because it draws.
"""

from core.assets import Assets
from core.object3d import NodeId
from core.ordinal import require_non_negative
from core.scene import Scene
from lights.light import DIRECTIONAL, Light
from lights.light_probe_grid import LightProbeGrid
from lights.shadow import SUN_BLEND, ShadowCascade
from math.bounds import Box3
from math.spherical_harmonics3 import SH_COUNT, SphericalHarmonics3, sh_basis
from math.vector3 import Vector3
from render.cube_texture import FACE_COUNT, CubeTexture, face_direction
from renderers.environment import scene_cube
from renderers.renderer import Renderer
from std.math import atan2, max, sqrt
from units.si import Length, METER

# three.js's `bake` options: an 8-texel cube, and planes at a tenth of a
# meter and a hundred.
comptime DEFAULT_CUBEMAP_SIZE = 8
comptime DEFAULT_PROBE_NEAR = Length(0.1, METER)
comptime DEFAULT_PROBE_FAR = Length(100.0, METER)
# Extra passes this port runs. The maximum integer wraps `bounces + 1` into
# an empty bake, and one below that never finishes.
comptime MAX_LIGHT_PROBE_COUNT = 16777216
# What `count` means when it is left out: every probe from `start` on.
comptime ALL_PROBES = -1


def _corner_area(x: Float32, y: Float32) -> Float32:
    """Return the signed solid angle of the rectangle from a face's middle
    to a place on it, the face one unit away and two wide."""
    return atan2(x * y, sqrt(x * x + y * y + 1))


def texel_solid_angle(x: Int, y: Int, size: Int) -> Float32:
    """Return how much of the sphere one texel of a cube's face covers.

    Args:
        x: The texel's column.
        y: The texel's row.
        size: How many texels a side the face is.

    Returns:
        The solid angle in steradians. The texels of six faces add up to
        four pi.
    """
    var step = 2 / Float32(size)
    var left = Float32(x) * step - 1
    var low = Float32(y) * step - 1
    return (
        _corner_area(left + step, low + step)
        - _corner_area(left, low + step)
        - _corner_area(left + step, low)
        + _corner_area(left, low)
    )


def project_sh(cube: CubeTexture) raises -> SphericalHarmonics3:
    """Return the nine terms of a cube's light, three.js's `projectSHNode`:
    every texel of the faces times `sh_basis` and `texel_solid_angle`.

    Args:
        cube: The cube drawn at the probe.

    Returns:
        The coefficients, linear.

    Raises:
        Error: If the cube is refused by `CubeTexture.validate`.
    """
    cube.validate()
    var sh = SphericalHarmonics3()
    for face in range(FACE_COUNT):  # pragma: no branch
        for y in range(cube.size):  # pragma: no branch
            for x in range(cube.size):  # pragma: no branch
                var direction = face_direction(face, x, y, cube.size)
                var radiance = cube.sample(direction)
                direction.normalize()
                var share = texel_solid_angle(x, y, cube.size)
                for index in range(SH_COUNT):  # pragma: no branch
                    var basis = sh_basis(index, direction) * share
                    var at = index * 3
                    sh.lanes[at] += radiance.r * basis
                    sh.lanes[at + 1] += radiance.g * basis
                    sh.lanes[at + 2] += radiance.b * basis
    return sh


struct SunReplacement(Movable):
    """What `replace_sun_lights` changed, for `restore_sun_lights`."""

    # The lights as they were.
    var lights: List[Light]
    # The nodes that were moved, and where each stood.
    var nodes: List[NodeId]
    var positions: List[Vector3]

    def __init__(out self, var lights: List[Light]):
        """Remember the lights as they are.

        Args:
            lights: A copy of the scene's lights.
        """
        self.lights = lights^
        self.nodes = List[NodeId]()
        self.positions = List[Vector3]()


def caster_sphere(
    scene: Scene, assets: Assets
) raises -> Tuple[Vector3, Float32]:
    """Return the middle and the radius of the sphere around every mesh
    that casts, three.js's `_casterSphere`, the radius at least one.

    Args:
        scene: The scene, updated.
        assets: The geometry the meshes name.

    Returns:
        The middle, and the radius.

    Raises:
        Error: If a mesh names a geometry or a node that is not there.
    """
    var box = Box3.empty()
    for index in range(len(scene.meshes)):
        ref mesh = scene.meshes[index]
        if not mesh.cast_shadow:
            continue
        var bounds = assets.geometries.get(mesh.geometry).bounding_box()
        bounds.apply_matrix4(scene.world_matrix(mesh.node))
        box.union(bounds)
    var sphere = box.bounding_sphere()
    var center = sphere.center
    if box.is_empty():
        center = Vector3(0, 0, 0)
    return (center, max(sphere.radius, Float32(1)))


def replace_sun_lights(
    mut scene: Scene, assets: Assets
) raises -> SunReplacement:
    """Draw each sun that casts as one directional light fit to the
    casters, three.js's `replaceSunLights`.

    A sun is two directional lights of `SUN_BLEND`. The last becomes a
    plain directional light: no cascade, its shadow camera a square the
    casters' radius to each side, from half the radius to three and a
    half, standing two radii from their middle, back toward the sun. The
    others light nothing until `restore_sun_lights`. All replacement
    values and node references are checked before the first scene write.
    The snapshot keeps the entire light list for `restore_sun_lights`.

    Args:
        scene: The scene, updated.
        assets: The geometry the meshes name.

    Returns:
        What changed.

    Raises:
        Error: If a mesh or a light names a node that is not there.
    """
    var saved = SunReplacement(scene.lights.copy())
    var sphere = caster_sphere(scene, assets)
    var center = sphere[0]
    var radius = sphere[1]
    var changed_slots = List[Int]()
    var changed_lights = List[Light]()
    var moved_positions = List[Vector3]()
    for index in range(len(scene.lights)):
        var light = scene.lights[index]
        if (
            light.kind != DIRECTIONAL
            or light.cascade.blend != SUN_BLEND
            or not light.cascade.is_cascade()
            or not light.cast_shadow
        ):
            continue
        if not light.cascade.last:
            light.intensity = 0
        else:
            var toward = scene.world_position(
                light.node
            ) - scene.world_position(light.target)
            toward.normalize()
            saved.nodes.append(light.node)
            saved.positions.append(scene.get(light.node).position)
            saved.nodes.append(light.target)
            saved.positions.append(scene.get(light.target).position)
            light.cascade = ShadowCascade.none()
            light.shadow.set_extent(Length(radius, METER))
            light.shadow.near = Length(radius * 0.5, METER)
            light.shadow.far = Length(radius * 3.5, METER)
            moved_positions.append(center + toward * (radius * 2))
            moved_positions.append(center)
        light.validate()
        changed_slots.append(index)
        changed_lights.append(light)
    # Resolve every world transform before any node edit makes the scene
    # stale, and reject invalid references before changing the first sun.
    for index in range(len(changed_slots)):
        scene.lights[changed_slots[index]] = changed_lights[index]
    for index in range(len(saved.nodes)):
        var at = moved_positions[index]
        scene.node(saved.nodes[index]).set_position(at.x, at.y, at.z)
    scene.update()
    return saved^


def restore_sun_lights(mut scene: Scene, saved: SunReplacement) raises:
    """Put back the complete saved light list and moved node positions,
    three.js's `restoreSunLights`.

    Args:
        scene: The scene.
        saved: What `replace_sun_lights` returned.

    Raises:
        Error: If a node that was moved is gone.
    """
    scene.lights = saved.lights.copy()
    for index in range(len(saved.nodes)):
        var at = saved.positions[index]
        scene.node(saved.nodes[index]).set_position(at.x, at.y, at.z)
    scene.update()


def bake_light_probe_grid(
    mut grid: LightProbeGrid,
    renderer: Renderer,
    mut scene: Scene,
    assets: Assets,
    cubemap_size: Int = DEFAULT_CUBEMAP_SIZE,
    near: Length = DEFAULT_PROBE_NEAR,
    far: Length = DEFAULT_PROBE_FAR,
    bounces: Int = 0,
    start: Int = 0,
    count: Int = ALL_PROBES,
    lit_by: LightProbeGrid = LightProbeGrid.none(),
) raises:
    """Measure the light at the probes of a grid, three.js's
    `LightProbeGrid.bake`.

    Args:
        grid: The grid. The probes from `start` on are replaced.
        renderer: What to take the drawing settings from. Its grids light
            what is outside this grid's box, or inside a box of a higher
            priority. An earlier copy of this grid does no harm.
        scene: The scene to measure, updated. Its suns are replaced for
            the bake and put back after it.
        assets: The geometry, materials and textures it names.
        cubemap_size: How many texels a side each probe's cube is.
        near: Each cube's near plane.
        far: Each cube's far plane.
        bounces: How many more passes to draw, each lit by the grid the
            pass before left.
        start: The first step of the bake. The steps go along x, then z,
            then y, so they fill level layers from the bottom to the top.
        count: How many probes to bake, or `ALL_PROBES` for every probe
            from `start` on.
        lit_by: What the first pass is lit by, three.js's `pass` above zero.
            To bounce light over ranges, bake the whole grid, copy it, and
            give the copy to each range of the next pass. Empty, the
            default, takes direct light alone.

    Raises:
        Error: If the grid is refused by `LightProbeGrid.validate`; the
            range is outside the grid; `bounces` is negative, above
            16777216, or above zero for a range that is not the whole
            grid; `lit_by` holds another number of probes than the grid; or
            `scene_cube` refuses a probe's cube.
    """
    grid.validate()
    var total = grid.count()
    var amount = count
    if amount == ALL_PROBES:
        amount = total - start
    var end = start + amount
    if start < 0 or amount < 0 or end > total:
        raise Error("A light probe grid bake names probes the grid lacks")
    require_non_negative(
        bounces, "A light probe grid bake's bounces cannot be negative"
    )
    if bounces > MAX_LIGHT_PROBE_COUNT:
        raise Error(
            "A light probe grid bake's bounce count is larger than this port"
            + " bakes"
        )
    if bounces > 0 and amount != total:
        raise Error(
            "A light probe grid bakes every probe when the light bounces"
        )
    if not lit_by.is_empty():
        lit_by.validate()
        if lit_by.count() != total:
            raise Error("The light of a bake must have the grid's probes")
    if amount == 0:
        return
    var saved = replace_sun_lights(scene, assets)
    try:
        for bounce in range(bounces + 1):  # pragma: no branch
            # The grid's own light, the last to win: dark in the first
            # pass, and what the pass before left after it.
            var own = LightProbeGrid(copy=grid)
            if bounce == 0 and lit_by.is_empty():
                own.intensity = 0
            elif bounce == 0:
                own.probes = lit_by.probes.copy()
            var lit = renderer.probe_grids.copy()
            lit.append(own^)
            for step in range(start, end):  # pragma: no branch
                var index = grid.bake_order(step)
                var cube = scene_cube(
                    renderer,
                    scene,
                    assets,
                    near,
                    far,
                    cubemap_size,
                    grid.position_of(index),
                    lit,
                )
                grid.probes[index] = project_sh(cube)
    finally:
        restore_sun_lights(scene, saved)
