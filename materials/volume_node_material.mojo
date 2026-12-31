# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""A port of three.js r188's `VolumeNodeMaterial`, `src/materials/nodes/
VolumeNodeMaterial.js`, and its `VolumetricLightingModel`: light and
shadow gathered along a ray through a mesh.

A `VOLUME` material marches a ray for each fragment, from the camera to the
fragment. The ray starts where it enters the box around the geometry, or at
the camera inside it: `VolumeBounds`. It ends at the fragment, or at the
opaque scene when that is nearer, so every step is spent on the part of the
volume that shows. A step is the box's diagonal over `steps`. A shorter ray
takes fewer steps of the same length. The graph's `OFFSET_NODE` moves the
start by that share of one step, which breaks up the bands.

At each step the point and spot lights add their color, times their shadow
twice: `Lighting.volume_light_at`. One sample of a shadow map is enough,
because the steps smooth the shadow. `SCATTERING_ANISOTROPY_NODE` scatters
that light forward or backward by the Henyey-Greenstein phase function.
Rectangles add the camera-space volume LTC term, raised to the power 1.5
per channel.

The graph's `SCATTERING_NODE` is the density, one without it; its
`position_world` node reads the step's position, as three.js hands
`positionRay` to `scatteringNode`. The density scatters that light and
absorbs what is behind it, lit or not. `SCATTERING_EMISSIVE_NODE` adds the
light the volume gives off. Beer's law thins what the ray lets through by
`exp(-density * 0.01 * step)`, and the light of a thick step is what leaves
the step. A ray stops when nothing behind it shows.

The surface shows the light the ray gathered, over what the ray lets
through. The light is multiplied by the coverage already, so the blend adds
it whole.

Both rasterizers call `volumetric_light` with their own `RayLights`: the
host's `LitRay` over a `Lighting`, and the kernel's over its light buffer.

**Differences from r188.** The density is one number and not three. The
opaque scene's depth is a distance along the camera's axis on both
projections, and three.js decodes it from the depth buffer. A ray's steps
are the ones of its WebGPU backend; its WebGL backend spreads all of them
over each ray. An instance's box is its geometry's own, and three.js takes
the box around every instance.
"""

from lights.lighting import Lighting
from materials.material import (
    BACK_SIDE,
    DEFAULT_STEPS,
    MAX_VOLUME_STEPS,
    VOLUME,
    Material,
)
from materials.nodes import (
    NO_NODES,
    NodeInputs,
    NodeOutput,
    NodeProgramId,
    NodeSource,
    SCATTERING_EMISSIVE_NODE,
    SCATTERING_NODE,
    has_output,
    run_nodes,
)
from math.bounds import Box3
from math.matrix4 import Matrix4
from math.utils import clamp
from math.vector3 import Vector3
from render.framebuffer import Color
from std.math import ceil, exp, inf, min
from units.si import Length, METER


# What three.js scales a volume's density and emission by.
comptime DENSITY_SCALE = Float32(0.01)
# The least share of what is behind that still shows: below it a ray stops.
comptime LEAST_THROUGH = Float32(1e-4)
# The optical depth below which a step loses none of its own light.
comptime THIN_STEP = Float32(1e-3)
# How far three.js lets the scattering's anisotropy go either way.
comptime MOST_ANISOTROPY = Float32(0.99)


@fieldwise_init
struct VolumeBounds(ImplicitlyCopyable):
    """The box around a volume's geometry, as a ray in world space meets
    it: three.js's `boundingBoxMin` and `boundingBoxMax` with the
    `modelWorldMatrixInverse` that takes the ray to them."""

    # The rows of the inverse world matrix, without its translation.
    var across: Vector3
    var up: Vector3
    var back: Vector3
    # The box, moved by that translation.
    var low: Vector3
    var high: Vector3
    # How long the box's diagonal is in world space, in meters.
    var diagonal: Float32

    @staticmethod
    def nowhere() -> Self:
        """Return the bounds of no volume: every ray starts at the camera
        and takes no step.

        Returns:
            The bounds.
        """
        var zero = Vector3(0, 0, 0)
        return Self(zero, zero, zero, zero, zero, 0)

    def is_valid(self) -> Bool:
        """Return True if the diagonal is a length.

        Returns:
            Whether it is zero or more, and finite.
        """
        return self.diagonal >= 0 and self.diagonal < inf[DType.float32]()

    def entry(self, eye: Vector3, place: Vector3) -> Float32:
        """Return where a ray enters the box, as a fraction of the way from
        the camera to a fragment: three.js's `near`.

        Args:
            eye: Where the camera is, in world space.
            place: Where the fragment is, in world space.

        Returns:
            The fraction, from zero, for a camera inside the box, to one.
        """
        var toward = place - eye
        var near = _enter(
            Float32(0), self.across, eye, toward, self.low.x, self.high.x
        )
        near = _enter(near, self.up, eye, toward, self.low.y, self.high.y)
        near = _enter(near, self.back, eye, toward, self.low.z, self.high.z)
        return min(near, Float32(1))


def _enter(
    near: Float32,
    row: Vector3,
    eye: Vector3,
    toward: Vector3,
    low: Float32,
    high: Float32,
) -> Float32:
    """Return the later of `near` and where a ray enters one pair of the
    box's faces. A ray along the faces enters neither."""
    var speed = row.dot(toward)
    if speed == 0:
        return near
    var from_low = (low - row.dot(eye)) / speed
    var from_high = (high - row.dot(eye)) / speed
    var entered = from_low if from_low < from_high else from_high
    return entered if entered > near else near


def volume_bounds(box: Box3, world: Matrix4) -> VolumeBounds:
    """Return the bounds a volume's rays read.

    Args:
        box: The box around the geometry, in its own space.
        world: The matrix that takes that space to the world.

    Returns:
        The bounds. An empty box, or a matrix with no inverse, gives
        `VolumeBounds.nowhere`.
    """
    if box.is_empty():
        return VolumeBounds.nowhere()
    var inverse = world
    inverse.invert()
    var e = inverse.elements.copy()
    if e[15] == 0:
        return VolumeBounds.nowhere()
    var shift = Vector3(e[12], e[13], e[14])
    var size = box.max - box.min
    var m = world.elements.copy()
    var diagonal = Vector3(
        m[0] * size.x + m[4] * size.y + m[8] * size.z,
        m[1] * size.x + m[5] * size.y + m[9] * size.z,
        m[2] * size.x + m[6] * size.y + m[10] * size.z,
    )
    return VolumeBounds(
        Vector3(e[0], e[4], e[8]),
        Vector3(e[1], e[5], e[9]),
        Vector3(e[2], e[6], e[10]),
        box.min - shift,
        box.max - shift,
        diagonal.length(),
    )


@fieldwise_init
struct VolumeRay(ImplicitlyCopyable):
    """What a volume's ray gathers for one fragment."""

    # The light, linear, multiplied by the coverage already.
    var light: Vector3
    # How much of what is behind the volume it hides, from zero to one.
    var coverage: Float32
    # Whether the fragment shows. The opaque scene hides one whose ray it
    # ends before the volume, three.js's `Discard`.
    var visible: Bool


trait RayLights:
    """What a volume's ray reads at each step: the light the lights with a
    distance send there. The host's is `LitRay`; the kernel has its own
    over its light buffer."""

    def light_at(self, position: Vector3) -> Vector3:
        """Return the light that reaches one step of the ray.

        Args:
            position: Where the step is, in world space.

        Returns:
            The light, linear: three.js's `incomingLight`.
        """
        ...


struct LitRay[origin: Origin[mut=False]](ImplicitlyCopyable, RayLights):
    """The host's `RayLights`: a `Lighting`, and the surface the ray
    ends at, for the shadow maps' normal bias."""

    var lighting: Pointer[Lighting, Self.origin]
    var normal: Vector3
    var receives: Bool
    var way: Vector3
    var anisotropy: Float32

    def __init__(
        out self,
        lighting: Pointer[Lighting, Self.origin],
        normal: Vector3,
        receives: Bool,
        way: Vector3 = Vector3(0, 0, 0),
        anisotropy: Float32 = 0,
    ):
        """Read the lights of a `Lighting`.

        Args:
            lighting: The lights.
            normal: The unit normal of the fragment the ray ends at.
            receives: Whether the lights' shadows fall on the volume.
            way: The unit direction the camera looks along through the
                fragment.
            anisotropy: How far the light scatters forward, or backward
                below zero; see `anisotropy_of`.
        """
        self.lighting = lighting
        self.normal = normal
        self.receives = receives
        self.way = way
        self.anisotropy = anisotropy

    def light_at(self, position: Vector3) -> Vector3:
        """Return `Lighting.volume_light_at` at one step.

        Args:
            position: Where the step is, in world space.

        Returns:
            The light, linear.
        """
        return self.lighting[].volume_light_at(
            position, self.normal, self.receives, self.way, self.anisotropy
        )


def anisotropy_of(given: Float32) -> Float32:
    """Return the anisotropy a volume scatters with: its node's, held
    inside minus one to one as three.js holds it.

    Args:
        given: What `SCATTERING_ANISOTROPY_NODE` gave.

    Returns:
        The anisotropy, from -0.99 to 0.99.
    """
    return clamp(given, -MOST_ANISOTROPY, MOST_ANISOTROPY)


def volumetric_light[
    L: RayLights, S: NodeSource
](
    lights: L,
    source: S,
    noded: Bool,
    inputs: NodeInputs,
    eye: Vector3,
    bounds: VolumeBounds,
    steps: Int,
    offset: Float32,
    scene_depth: Length = Length(inf[DType.float32](), METER),
    view_back: Vector3 = Vector3(0, 0, 1),
) -> VolumeRay:
    """Return the light a volume's ray gathers for one fragment: three.js
    r188's `VolumetricLightingModel`.

    Args:
        lights: The lights the ray reads at each step.
        source: The fragment's program.
        noded: Whether there is a program, which can set `SCATTERING_NODE`
            and `SCATTERING_EMISSIVE_NODE`.
        inputs: The fragment's attributes. Its `position` is the fragment's
            world position; each step runs the two nodes with the step's
            position in its place.
        eye: Where the camera is, in world space: three.js's
            `cameraPosition`.
        bounds: The box around the geometry.
        steps: How many steps the longest ray takes, from one. Above 4096
            the ray gathers nothing, so the march cannot fail to finish.
        offset: The share of a step the ray starts at: the graph's
            `OFFSET_NODE`, or zero.
        scene_depth: The opaque scene's signed camera-axis distance at this
            raster sample, where the ray ends if it is nearer than the
            fragment. Infinity means no depth input.
        view_back: The camera's unit world-space backward axis.

    Returns:
        The light and the coverage, before the material's alpha.
    """
    var nothing = VolumeRay(Vector3(0, 0, 0), 0, True)
    var near = bounds.entry(eye, inputs.position)
    var whole = inputs.position - eye
    var start = eye + whole * near
    var end = inputs.position
    if scene_depth.value < inf[DType.float32]():
        var far = min(scene_depth.value / (-whole).dot(view_back), Float32(1))
        if not far > near:
            nothing.visible = False
            return nothing
        end = eye + whole * far
    if steps > MAX_VOLUME_STEPS:
        return nothing
    var step = bounds.diagonal / Float32(steps)
    var view = end - start
    var length = view.length()
    if not (step > 0 and length > 0):
        return nothing
    var count = Int(min(ceil(length / step), Float32(steps)))
    var direction = view * (1 / length)
    var travelled = offset * step
    var light = Vector3(0, 0, 0)
    var through = Float32(1)
    var given = inputs
    # The density and the light the volume gives off, through one call: a
    # kernel copies the whole interpreter for each.
    var wanted: Array[NodeOutput, 2] = [
        SCATTERING_NODE,
        SCATTERING_EMISSIVE_NODE,
    ]
    for _ in range(count):  # pragma: no branch
        var at = start + direction * travelled
        var density = DENSITY_SCALE
        var glow = Vector3(0, 0, 0)
        if noded:
            given.position = at
            for which in range(2):  # pragma: no branch
                if not has_output(source, wanted[which]):
                    continue
                var made = run_nodes(source, wanted[which], given)
                if which == 0:
                    density = made[0] * DENSITY_SCALE
                else:
                    glow = Vector3(made[0], made[1], made[2]) * DENSITY_SCALE
        # The last step of a ray with an offset can lie past its end.
        var span = step if travelled < length else Float32(0)
        var optical = density * span
        var falloff = exp(-optical)
        var leaves = span
        if optical > THIN_STEP:
            leaves = (1 - falloff) / optical * span
        light = light + (lights.light_at(at) * density + glow) * (
            leaves * through
        )
        through = through * falloff
        if through < LEAST_THROUGH:
            break
        travelled += step
    return VolumeRay(light, 1 - through, True)


def volume_node_material(
    color: Color = Color(255, 255, 255),
    steps: Int = DEFAULT_STEPS,
    nodes: NodeProgramId = NO_NODES,
    opacity: Float32 = 1.0,
    scene_depth: Bool = False,
) raises -> Material:
    """Return three.js's `VolumeNodeMaterial` at its defaults: a `VOLUME`
    surface drawn from its back faces, blended, with no depth test and no
    depth write. Its light is multiplied by its coverage already, so
    `premultiplied_alpha` is on.

    Args:
        color: The color, as authored in sRGB. Only its alpha reaches the
            pixel, where it scales the ray's light and coverage.
        steps: How many steps the longest ray takes, three.js's `steps`:
            the one through the diagonal of the geometry's box.
        nodes: The graph with the `SCATTERING_NODE`, the
            `SCATTERING_EMISSIVE_NODE`, the `SCATTERING_ANISOTROPY_NODE`
            and the `OFFSET_NODE`, or `NO_NODES`.
        opacity: The alpha, from zero to one.
        scene_depth: Capture opaque scene depth before any volume and end
            the rays at it. False lets each ray reach its fragment.

    Returns:
        The material.

    Raises:
        Error: If `steps` is below one or above 4096, `opacity` is
            outside zero to one, or `nodes` is a negative other than
            `NO_NODES`.
    """
    var material = Material(
        color,
        side=BACK_SIDE,
        opacity=opacity,
        kind=VOLUME,
        transparent=True,
        nodes=nodes,
    )
    material.depth_test = False
    material.depth_write = False
    material.set_steps(steps)
    material.set_volume_scene_depth(scene_depth)
    return material
