# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Screen-space reflections on the metal surfaces: three.js r188's
`SSRNode`, from `examples/jsm/tsl/display/SSRNode.js`, added over the frame
as a material's indirect specular light.

**The ray.** Each pixel that holds a surface with some metalness sends a
ray along its reflection. The ray is `max_distance` long along the view,
cut at the near plane and at the image's border. Its place on the image
and its window depth are linear along it, and `trace_linear` marches it.

**The hit.** At each step the frame's depth there is read. The ray hits
where it is not in front of the depth, the point there is within
`thickness` of the ray, and the surface there faces the ray. A mirror ray's
hit further from the pixel's plane than `max_distance` is a miss.

**The reflection.** A hit gives the frame's color there, and a coverage of
one in alpha. The node does not weigh the color by the surface. A mirror
ray fades with the square of how much of `max_distance` is left. The light
is capped at `max_luminance`. Then `intensity` scales the light and the
coverage. A miss is zero in all four.

**The surface.** `specular_albedo` is the share of the light that the
surface reflects, by its metalness, its roughness and the view. The frame
adds the reflection times that share, as a three.js r188 material does.

**The roughness.** The mirror reflections are copied into a mip chain of
five levels. Each level past the first is a box blur of the reflections, a
level's number of pixels apart. The frame reads the chain at the level its
roughness squared gives, times four, as three.js's
`getBlurredTextureNode` reads it.

**The stochastic mode.** With `stochastic` on, each pixel with a surface
draws its ray from the GGX lobe of its roughness, by an analytic noise
that moves each frame. `mirror_bias` pulls the ray toward the mirror
direction, and trades the unbiased lobe for less noise. The march takes
`quality` times 64 steps, closer together near the pixel by
`step_exponent`, and each step is moved by the noise. A hit near the
image's border fades out over `screen_edge_fade`, less on a rough surface.
The result is not blurred: a denoiser follows it. The denoiser reads the
second output, the hit distance. That is the distance to the hit times the
lobe's dominant factor, or `ENV_RAY_LENGTH` for a miss.

**The environment.** Give the pass an `EquirectEnvironment`, and the part
of a stochastic ray that has no coverage takes its light along the ray,
times `environment_intensity`. In three.js r188 the material does this.

**The refinement.** With `binary_refine` on, a coarse hit can be further
from the ray, up to a step's length. It is then bisected eight times toward
where the ray first passes behind the depth, and tested again.

**Inputs.** The frame's normal attachment gives the normals and its
`OUTPUT_METAL_ROUGH` attachment the metalness and roughness, as the
examples' `mrt` gives them. The frame has no base color attachment. So a
metal's base color is white.

**What differs from three.js.** A stochastic step before the first has a
negative base under `step_exponent`, which a GPU's `pow` does not define.
That step is the ray's start here. A ray whose end has no place on the
image hits nothing. three.js draws a stochastic ray that points into the
surface again. The sampler gives no such ray, so this port draws once.
"""

from lights.dfg import dfg_lookup, environment_brdf
from math.matrix4 import Matrix4
from math.cross import cross_vectors
from math.smoothstep import smoothstep
from math.vector3 import Vector3, reflect_vector
from math.utils import mix_delta, rec709_luminance
from postprocessing.display_nodes import scaled_size
from postprocessing.importance_sampled_environment import (
    ENV_RAY_LENGTH,
    EquirectEnvironment,
    ggx_reflection_sample,
    sample_reflect,
    specular_dominant_factor,
)
from postprocessing.rnoise import analytic_noise4
from postprocessing.sampling import LightView, u_of, v_of
from postprocessing.screen_space import DepthView
from postprocessing.trace_linear import (
    ray_view_position,
    TraceHit,
    trace_linear,
    window_position,
)
from render.framebuffer import FloatColor, TRANSPARENT_BLACK
from render.target import RenderTarget
from std.math import floor, isfinite, max, min, pow, sqrt
from units.si import Length, METER


# The blur chain's levels, three.js's five pushed mipmaps, and the level a
# roughness of one reads.
comptime SSR_NODE_LEVELS = 5
comptime SSR_NODE_TOP_LEVEL = SSR_NODE_LEVELS - 1
# `MAX_STEPS`: the steps a stochastic march takes at a quality of one.
comptime SSR_NODE_MAX_STEPS = 64
# The seed of the march's noise.
comptime SSR_MARCH_NOISE_SEED = 47
# Where the noise index starts again, as three.js's `_noiseIndex` does.
comptime SSR_NOISE_INDEX_LIMIT = 0x7FFFFFFF


struct SsrNodeSettings(ImplicitlyCopyable):
    """What an SSR node pass reads, named as three.js names its uniforms,
    with its defaults."""

    # `maxDistance`: how far a ray reaches, and past which a hit is left.
    var max_distance: Length
    # `thickness`: how far from the ray a surface may be and still be hit.
    var thickness: Length
    # `intensity`: what the reflections are scaled by.
    var intensity: Float32
    # `maxLuminance`: the brightest a reflection may be.
    var max_luminance: Float32
    # `quality`: the share of a pixel's steps the march takes.
    var quality: Float32
    # `blurQuality`: the box blur's reach, in taps each way.
    var blur_quality: Int
    # `resolutionScale`: the reflections' size, a share of the frame's.
    var resolution_scale: Float32
    # `reflectNonMetals`: whether a surface with no metalness reflects.
    var reflect_non_metals: Bool
    # Whether the roughness picks a level of the blur chain: the example
    # passes a `roughnessNode`. Off, the reflections are read as they are.
    var use_roughness: Bool
    # `stochastic`: whether each ray is drawn from the GGX lobe.
    var stochastic: Bool
    # `mirrorBias`: how far a stochastic ray is pulled toward the mirror
    # direction, zero to one.
    var mirror_bias: Float32
    # `stepExponent`: how much closer together a stochastic march's steps
    # are near the pixel. One spaces them evenly.
    var step_exponent: Float32
    # `binaryRefine`: whether a hit is bisected toward the crossing.
    var binary_refine: Bool
    # `screenEdgeFade`: how wide the fade at the image's border is, as a
    # share of the image.
    var screen_edge_fade: Float32
    # What the environment's light is scaled by, a material's
    # `envMapIntensity`.
    var environment_intensity: Float32
    # Whether the pass runs the SSR denoise example's
    # `TemporalReprojectNode` and `RecurrentDenoiseNode` over the
    # stochastic reflections. See `postprocessing.temporal_denoise`.
    var denoise: Bool
    # Whether the rays read the last finished frame, moved to where its
    # surfaces are now, in the place of this frame: the mirror SSR example's
    # `reprojectedBeauty`. A reflection then holds the reflections of the
    # frame before. See `postprocessing.reprojected_beauty`.
    var multi_bounce: Bool
    # The noise's frame, three.js's `_noiseIndex`. A composer pass moves it
    # on before each frame.
    var noise_index: Int

    def __init__(out self):
        """Start with three.js's defaults."""
        self.max_distance = Length(1, METER)
        self.thickness = Length(0.1, METER)
        self.intensity = 1
        self.max_luminance = 10
        self.quality = 0.5
        self.blur_quality = 2
        self.resolution_scale = 1
        self.reflect_non_metals = False
        self.use_roughness = True
        self.stochastic = False
        self.mirror_bias = 0
        self.step_exponent = 2
        self.binary_refine = False
        self.screen_edge_fade = 0.2
        self.environment_intensity = 1
        self.denoise = False
        self.multi_bounce = False
        self.noise_index = 0


def check_ssr_node(settings: SsrNodeSettings) raises:
    """Refuse settings no SSR node pass could run.

    Args:
        settings: The settings.

    Raises:
        Error: If a number is not finite, the distance or the scale is not
            positive, the thickness is negative, the blur's reach is
            negative, or the blur's reach is above 2047. Also if the
            mirror bias is outside zero to one, the step exponent is not
            positive, the border fade, the environment's intensity or the
            noise index is negative, or the pass denoises reflections that
            are not stochastic.
    """
    if not (
        isfinite(settings.max_distance.value)
        and isfinite(settings.thickness.value)
        and isfinite(settings.intensity)
        and isfinite(settings.max_luminance)
        and isfinite(settings.quality)
        and isfinite(settings.resolution_scale)
    ):
        raise Error("An SSR node setting must be finite")
    if settings.max_distance.value <= 0 or settings.resolution_scale <= 0:
        raise Error("An SSR node's distance and scale must be positive")
    if settings.thickness.value < 0 or settings.blur_quality < 0:
        raise Error("An SSR node's thickness and blur must not be negative")
    if settings.blur_quality > 2047:
        raise Error("An SSR blur's reach is larger than this port takes")
    if not (settings.mirror_bias >= 0 and settings.mirror_bias <= 1):
        raise Error("An SSR node's mirror bias is from zero to one")
    if not (settings.step_exponent > 0 and isfinite(settings.step_exponent)):
        raise Error("An SSR node's step exponent must be positive and finite")
    if not (
        settings.screen_edge_fade >= 0 and isfinite(settings.screen_edge_fade)
    ):
        raise Error("An SSR node's border fade must be finite, not negative")
    if not (
        settings.environment_intensity >= 0
        and isfinite(settings.environment_intensity)
    ):
        raise Error(
            "An SSR node's environment intensity must be finite, not negative"
        )
    if settings.noise_index < 0:
        raise Error("An SSR node's noise index must not be negative")
    if settings.denoise and not settings.stochastic:
        raise Error("An SSR node denoises its stochastic reflections only")


def next_noise_index(index: Int) -> Int:
    """Return the noise index of the next frame, as three.js's
    `updateBefore` moves `_noiseIndex` on.

    Args:
        index: This frame's index.

    Returns:
        One more, starting again at 2147483647.
    """
    return (index + 1) % SSR_NOISE_INDEX_LIMIT


struct SsrNodeFrame(ImplicitlyCopyable):
    """The views and numbers one frame's march reads."""

    var color: LightView
    var normals: LightView
    var metal_rough: LightView
    var width: Int
    var height: Int
    var camera_world: Matrix4
    var projection: Matrix4
    var perspective: Bool
    var near: Float32
    var far: Float32

    def __init__(
        out self,
        color: LightView,
        normals: LightView,
        metal_rough: LightView,
        width: Int,
        height: Int,
        camera_world: Matrix4,
        projection: Matrix4,
        near: Float32,
        far: Float32,
    ):
        """Gather a frame's inputs.

        Args:
            color: What the rays read: the frame, straight. Its alpha is
                the coverage of a hit there.
            normals: The view-space normals, in red, green and blue.
            metal_rough: The metalness in red and the roughness in green.
            width: The reflections' width in pixels.
            height: Their height.
            camera_world: The camera's world matrix.
            projection: The camera's projection.
            near: The camera's near distance, in meters.
            far: Its far distance.
        """
        self.color = color
        self.normals = normals
        self.metal_rough = metal_rough
        self.width = width
        self.height = height
        self.camera_world = camera_world
        self.projection = projection
        self.perspective = projection.elements[11] != 0
        self.near = near
        self.far = far


@fieldwise_init
struct SsrNodeSample(ImplicitlyCopyable):
    """What one ray gives: three.js's two outputs, `color` and
    `hitDistance`."""

    # The light, not weighed by the surface, and the coverage in alpha.
    var light: FloatColor
    # How far the ray went, in meters: `ENV_RAY_LENGTH` for a miss, and
    # zero where there is no surface.
    var hit_distance: Float32


@fieldwise_init
struct SsrNodeSignal(Movable):
    """Every pixel's `SsrNodeSample`, row by row from the top."""

    # Each pixel's light and coverage.
    var light: List[FloatColor]
    # Each pixel's hit distance, in meters.
    var hit_distance: List[Float32]


def _normal_at(view: LightView, u: Float32, v_down: Float32) -> Vector3:
    """Return the normal at a place, bilinear and made unit length."""
    var tap = view.sample(u, 1 - v_down)
    var n = Vector3(tap.r, tap.g, tap.b)
    var size = n.length()
    if size == 0:
        return n
    return n * (1 / size)


def screen_border_factor(
    u: Float32, v: Float32, border_width: Float32
) -> Float32:
    """Return three.js's `computeScreenBorderFactor`: how much of a
    reflection is kept near the image's border.

    Args:
        u: Across, zero to one.
        v: Down or up, zero to one.
        border_width: How wide the fade is, as a share of the image. It
            is at least a ten-thousandth.

    Returns:
        Zero at the border and one from `border_width` inward: two
        smoothsteps of the distance to the nearest edge, to the power of
        an eighth.
    """
    var border = max(border_width, Float32(1e-4))
    var edge = min(min(u, 1 - u), min(v, 1 - v))
    var t = smoothstep(0, border, edge)
    return pow(smoothstep(0, 1, t), Float32(0.125))


def ray_fraction(
    index: Float32,
    jitter: Float32,
    total: Float32,
    length: Float32,
    exponent: Float32,
) -> Float32:
    """Return how far along a stochastic ray a step is, zero to one:
    three.js's `sampleFraction`.

    It is the step's share, moved by the noise, to the power of the
    exponent, and at least a pixel a step. A negative share has no power
    on a GPU, and reads as the pixel's floor here.

    Args:
        index: The step.
        jitter: The noise that moves the step, zero to one.
        total: How many steps the march counts.
        length: The ray's longer side on the image, in pixels.
        exponent: `step_exponent`.

    Returns:
        The share.
    """
    var floor_share = index / length
    var base = (index + (jitter - 0.5)) / total
    if base < 0:
        return floor_share
    return max(pow(base, exponent), floor_share)


def clipped_ray_end(origin: Vector3, end: Vector3) -> Vector3:
    """Return where a ray leaves the image, or its end if it stays inside.

    Args:
        origin: The ray's start: across, down and window depth.
        end: The ray's end.

    Returns:
        The end, moved back along the ray to the image's border.
    """
    var across = end.x - origin.x
    var down = end.y - origin.y
    var room_x = 1 - origin.x if across >= 0 else origin.x
    var room_y = 1 - origin.y if down >= 0 else origin.y
    var share = min(
        room_x / max(abs(across), Float32(1e-9)),
        room_y / max(abs(down), Float32(1e-9)),
    )
    return origin + (end - origin) * min(share, Float32(1))


@fieldwise_init
struct _SsrRay(ImplicitlyCopyable):
    """One pixel's ray, in the camera's space and across the image."""

    # The pixel's surface and the ray's end: three.js's `viewPosition` and
    # `d1viewPosition`.
    var here: Vector3
    var far_end: Vector3
    # The ray's direction, unit length.
    var direction: Vector3
    # The ray's start and its end inside the image: across, down and window
    # depth.
    var origin: Vector3
    var end: Vector3
    # How many steps the march counts, `totalStep`.
    var total: Int
    # The ray's longer side on the image, in pixels, at least one.
    var length: Float32
    # The noise that moves a stochastic step, `noise.z`.
    var jitter: Float32


def _march(
    frame: SsrNodeFrame,
    view: DepthView,
    ray: _SsrRay,
    settings: SsrNodeSettings,
) -> TraceHit:
    """Trace a ray toward its end, looking for a surface that faces it and
    is near enough to it."""
    var pixel = 1 / Float32(frame.width)
    var ray_size = (ray.far_end - ray.here).length()

    def parameter(index: Int) {imm} -> Float32:
        # The first sample is one step along: the ray's start is the
        # surface itself.
        var step = Float32(index + 1)
        if not settings.stochastic:
            return step / Float32(ray.total)
        return ray_fraction(
            step,
            ray.jitter,
            Float32(ray.total),
            ray.length,
            settings.step_exponent,
        )

    def faces(u: Float32, v: Float32) {imm} -> Bool:
        return ray.direction.dot(_normal_at(frame.normals, u, v)) < 0

    def accept(
        u: Float32, v: Float32, s: Float32, raw: Float32, last: Float32
    ) {imm} -> Bool:
        if raw >= 1:
            return False
        var there = view.position(u, 1 - v, raw)
        var beside = view.position(u + pixel, 1 - v, raw)
        var tolerance = max((beside.x - there.x) * 3, settings.thickness.value)
        # A hit that gets refined may use a wider coarse tolerance.
        if last >= 0:
            var stride = ray_view_position(
                view, ray.origin, ray.end, last
            ) - ray_view_position(view, ray.origin, ray.end, s)
            tolerance = max(tolerance, stride.length())
        var away = (
            cross_vectors(there - ray.here, there - ray.far_end).length()
            / ray_size
        )
        return away <= tolerance and faces(u, v)

    return trace_linear(
        view,
        ray.origin,
        ray.end,
        ray.total - 1,
        parameter,
        accept,
        settings.binary_refine,
        faces,
    )


def _hit_light(
    frame: SsrNodeFrame,
    hit: TraceHit,
    plane_distance: Float32,
    roughness: Float32,
    settings: SsrNodeSettings,
) -> FloatColor:
    """Return what a hit gives, before the luminance cap: the color there
    and its coverage, faded at the image's border or toward the ray's
    reach."""
    var seen = frame.color.sample(hit.u, 1 - hit.v)
    var light = seen.a
    var coverage = seen.a
    if settings.stochastic:
        var glossiness = 1 - min(roughness / 0.25, Float32(1))
        var kept = screen_border_factor(
            hit.u, hit.v, settings.screen_edge_fade * glossiness
        )
        light *= kept
        coverage *= kept
    else:
        var ratio = 1 - plane_distance / settings.max_distance.value
        light *= ratio * ratio
        # The fade is above one for a hit behind the surface's plane.
        coverage *= min(ratio * ratio, Float32(1))
    return FloatColor(seen.r * light, seen.g * light, seen.b * light, coverage)


def ssr_node_pixel(
    frame: SsrNodeFrame,
    view: DepthView,
    x: Int,
    y: Int,
    settings: SsrNodeSettings,
    environment: Optional[EquirectEnvironment] = None,
) -> SsrNodeSample:
    """Return one pixel of `SSRNode`'s reflections, unblurred.

    Args:
        frame: The frame's views and numbers.
        view: The frame's depth.
        x: The column of the reflections.
        y: The row, down from the top.
        settings: The pass's settings.
        environment: The map that fills the part of a stochastic ray that
            has no coverage, or none.

    Returns:
        The reflected light, its coverage and the hit distance. All zero
        where there is no surface, and for a mirror ray where there is no
        metalness. A miss has a coverage of zero and a distance of
        `ENV_RAY_LENGTH`. An environment brings the coverage to one.
    """
    var nothing = SsrNodeSample(TRANSPARENT_BLACK, 0)
    # The node's `uv`, down from the top.
    var u = (Float32(x) + 0.5) / Float32(frame.width)
    var v_down = (Float32(y) + 0.5) / Float32(frame.height)
    # The surface at the center of the depth texel there.
    var wide = Float32(view.width)
    var tall = Float32(view.height)
    var start_u = (floor(u * wide) + 0.5) / wide
    var start_v = (floor(v_down * tall) + 0.5) / tall
    var depth = view.depth_at(start_u, 1 - start_v)
    if depth >= 1:
        return nothing
    var here = view.position(start_u, 1 - start_v, depth)
    var normal = _normal_at(frame.normals, u, v_down)
    var incident = Vector3(0, 0, -1)
    if frame.perspective:
        incident = here * (1 / here.length())
    var surface = frame.metal_rough.sample(u, 1 - v_down)
    var mirror = not settings.stochastic
    if mirror and not settings.reflect_non_metals and surface.r <= 0:
        return nothing
    var direction: Vector3
    var dominant = Float32(1)
    var jitter = Float32(0)
    if mirror:
        direction = reflect_vector(incident, normal)
        direction.normalize()
    else:
        var view_dir = -incident
        view_dir.normalize()
        var noise = analytic_noise4(
            x, y, settings.noise_index, SSR_MARCH_NOISE_SEED
        )
        jitter = noise.z
        # three.js draws a ray that points into the surface again, with
        # other numbers. The sampler bounds its cap so that no ray does:
        # the reflection's cosine with the normal is
        # `2 (v.h) (h.n) - v.n`, and the bound keeps that at zero or above.
        var lobe = ggx_reflection_sample(
            normal,
            view_dir,
            surface.g,
            0,
            Vector3(1, 1, 1),
            noise.x,
            mix_delta(noise.y, 0, settings.mirror_bias * sqrt(noise.w)),
        )
        direction = lobe.reflect_dir
        dominant = specular_dominant_factor(lobe.n_dot_v, surface.g)
    var reach = settings.max_distance.value / max(
        (-incident).dot(normal), Float32(1e-4)
    )
    var far_end = here + direction * reach
    if frame.perspective and far_end.z > -frame.near:
        far_end = here + direction * ((-frame.near - here.z) / direction.z)
    var origin = Vector3(start_u, start_v, depth)
    var beyond = window_position(frame.projection.transform_point(far_end))
    var hit = TraceHit(0, 0, 0, 0, 0)
    # A ray whose end has no place on the image hits nothing: its step
    # count would mean nothing.
    if isfinite(abs(beyond.x) + abs(beyond.y) + abs(beyond.z)):
        var end = clipped_ray_end(origin, beyond)
        var pixels = max(
            abs(end.x - start_u) * Float32(frame.width),
            abs(end.y - start_v) * Float32(frame.height),
        )
        var quality = min(max(settings.quality, 0), 1)
        # A mirror ray takes steps by its length on the image. The noise
        # needs one count for every stochastic ray.
        var total = max(Int(pixels * quality), 1)
        if settings.stochastic:
            total = max(Int(quality * Float32(SSR_NODE_MAX_STEPS)), 1)
        hit = _march(
            frame,
            view,
            _SsrRay(
                here,
                far_end,
                direction,
                origin,
                end,
                total,
                max(pixels, Float32(1)),
                jitter,
            ),
            settings,
        )
    var out = TRANSPARENT_BLACK
    var hit_distance = ENV_RAY_LENGTH
    if hit.found == 1:
        var there = view.position(hit.u, 1 - hit.v, hit.depth)
        var plane_distance = normal.dot(there) - normal.dot(here)
        if settings.stochastic or plane_distance <= settings.max_distance.value:
            out = _hit_light(frame, hit, plane_distance, surface.g, settings)
            hit_distance = (
                frame.camera_world.transform_point(here)
                - frame.camera_world.transform_point(there)
            ).length() * dominant
    var light = max(rec709_luminance(out.r, out.g, out.b), 1e-4)
    var cap = min(settings.max_luminance / light, 1) * settings.intensity
    var r = max(out.r * cap, 0)
    var g = max(out.g * cap, 0)
    var b = max(out.b * cap, 0)
    var coverage = max(out.a * settings.intensity, 0)
    if settings.stochastic and environment:
        var past = sample_reflect(
            environment.value(),
            frame.camera_world,
            direction,
            settings.environment_intensity * max(1 - coverage, 0),
        )
        r += past.x
        g += past.y
        b += past.z
        coverage = 1
    return SsrNodeSample(FloatColor(r, g, b, coverage), hit_distance)


def specular_albedo(
    normal: Vector3, view_dir: Vector3, metalness: Float32, roughness: Float32
) -> Vector3:
    """Return the share of the light around its reflection that a surface
    sends toward the viewer: what a three.js r188 material multiplies its
    indirect specular light by. A metal's base color is white here.

    Args:
        normal: The surface's normal, unit length.
        view_dir: The direction toward the viewer, unit length.
        metalness: The surface's metalness, zero to one.
        roughness: Its roughness, zero to one.

    Returns:
        The share of each channel.
    """
    var n_dot_v = min(max(normal.dot(view_dir), Float32(0)), Float32(1))
    var f0 = mix_delta(Float32(0.04), 1, metalness)
    return environment_brdf(
        dfg_lookup(n_dot_v, roughness), Vector3(f0, f0, f0), 1
    )


def _surface_share(frame: RenderTarget, view: DepthView, slot: Int) -> Vector3:
    """Return a pixel's specular albedo, or zero where it holds no
    surface or no normal."""
    var depth = view.depth[slot]
    var normal = frame.normals[slot]
    if depth >= 1 or normal.length() == 0:
        return Vector3(0, 0, 0)
    var toward = Vector3(0, 0, 1)
    if view.perspective:
        toward = -view.position(
            u_of(slot % frame.width, frame.width),
            v_of(slot // frame.width, frame.height),
            depth,
        )
        toward.normalize()
    normal.normalize()
    var surface = frame.metal_roughs[slot]
    return specular_albedo(normal, toward, surface.x, surface.y)


def ssr_node_blur(
    source: LightView, width: Int, height: Int, size: Int, separation: Int
) raises -> List[FloatColor]:
    """Return three.js's `boxBlur` of raw values at another size: the mean
    of a square of `2 * size + 1` taps a side, `separation` of the
    source's pixels apart, at least one.

    Args:
        source: The values, read bilinear as they are.
        width: The output's width in pixels.
        height: Its height.
        size: How many taps each way.
        separation: How many source pixels apart the taps are.

    Returns:
        The blur, row by row from the top.

    Raises:
        Error: If a side is below one, the pixel count does not fit, or
            the reach is above 2047 taps from the center.
    """
    if size > 2047:
        raise Error("An SSR blur's reach is larger than this port takes")
    if width < 1 or height < 1:
        raise Error("An SSR blur must be at least one pixel each way")
    if width > Int.max // height:
        raise Error("An SSR blur is larger than this port builds")
    var sep = Float32(max(separation, 1))
    var step_u = sep / Float32(source.width)
    var step_v = sep / Float32(source.height)
    var out = List[FloatColor](capacity=width * height)
    # Two loops here and two in `_box_mean`: four in one function is the
    # nesting that hangs codegen; see `render.target._resolve_blocks`.
    for y in range(height):  # pragma: no branch
        for x in range(width):  # pragma: no branch
            out.append(
                _box_mean(
                    source,
                    u_of(x, width),
                    v_of(y, height),
                    size,
                    step_u,
                    step_v,
                )
            )
    return out^


def _box_mean(
    source: LightView,
    u: Float32,
    v: Float32,
    size: Int,
    step_u: Float32,
    step_v: Float32,
) -> FloatColor:
    """Return the mean of the square of taps around one place, raw.

    Summed in four floats: a `FloatColor` rebuilt in this nest of loops
    hangs codegen."""
    var r = Float32(0)
    var g = Float32(0)
    var b = Float32(0)
    var a = Float32(0)
    for i in range(-size, size + 1):  # pragma: no branch
        for j in range(-size, size + 1):  # pragma: no branch
            # The node's `uv` grows down.
            var tap = source.sample(
                u + Float32(i) * step_u, v - Float32(j) * step_v
            )
            r += tap.r
            g += tap.g
            b += tap.b
            a += tap.a
    var count = Float32((2 * size + 1) * (2 * size + 1))
    return FloatColor(r / count, g / count, b / count, a / count)


def ssr_node_signal(
    frame: RenderTarget,
    view: DepthView,
    camera_world: Matrix4,
    settings: SsrNodeSettings,
    environment: Optional[EquirectEnvironment] = None,
    beauty: List[FloatColor] = List[FloatColor](),
) raises -> SsrNodeSignal:
    """Return `SSRNode`'s reflections as the node's own target holds
    them, unblurred, at `resolution_scale` of the frame's size.

    Args:
        frame: The frame. It must have a normal attachment and an
            `OUTPUT_METAL_ROUGH` one.
        view: The frame's depth, and the camera's projection.
        camera_world: The camera's world matrix.
        settings: The pass's settings.
        environment: The map that fills the part of a stochastic ray that
            has no coverage, or none.
        beauty: What the rays read, straight, at the frame's size, as the
            node's `colorNode`. Its alpha is the coverage. Empty for the
            frame itself, with a coverage of one.

    Returns:
        The light, the coverage and the hit distances.

    Raises:
        Error: If the frame lacks either attachment, or the beauty does
            not have one entry a pixel.
    """
    if not (frame.has_normals() and frame.has_metal_roughs()):
        raise Error(
            "An SSR node reads the frame's normal and metalness attachments"
        )
    var w = frame.width
    var h = frame.height
    if len(beauty) > 0 and len(beauty) != w * h:
        raise Error("An SSR node's beauty needs one entry a pixel")
    var straight = List[FloatColor](capacity=w * h)
    var turned = List[FloatColor](capacity=w * h)
    var surfaces = List[FloatColor](capacity=w * h)
    for slot in range(w * h):  # pragma: no branch
        if len(beauty) > 0:
            straight.append(beauty[slot])
        else:
            var c = frame.straight_at(slot)
            straight.append(FloatColor(c.r, c.g, c.b, 1))
        var n = frame.normals[slot]
        turned.append(FloatColor(n.x, n.y, n.z, 0))
        var s = frame.metal_roughs[slot]
        surfaces.append(FloatColor(s.x, s.y, 0, 0))
    var width = scaled_size(w, settings.resolution_scale)
    var height = scaled_size(h, settings.resolution_scale)
    var inputs = SsrNodeFrame(
        LightView(straight, w, h),
        LightView(turned, w, h),
        LightView(surfaces, w, h),
        width,
        height,
        camera_world,
        view.projection,
        view.near,
        view.far,
    )
    var light = List[FloatColor](capacity=width * height)
    var distances = List[Float32](capacity=width * height)
    for y in range(height):  # pragma: no branch
        for x in range(width):  # pragma: no branch
            var seen = ssr_node_pixel(inputs, view, x, y, settings, environment)
            light.append(seen.light)
            distances.append(seen.hit_distance)
    _ = straight^
    _ = turned^
    _ = surfaces^
    return SsrNodeSignal(light^, distances^)


def ssr_node_add(
    mut frame: RenderTarget,
    view: DepthView,
    light: List[FloatColor],
    width: Int,
    height: Int,
) raises:
    """Add reflections to the frame, read bilinear at each of its pixels
    and scaled by the specular albedo of the surface there.

    Args:
        frame: The frame, with normal and `OUTPUT_METAL_ROUGH` attachments.
        view: The frame's depth.
        light: The reflections, row by row from the top.
        width: The reflections' width in pixels.
        height: Their height.

    Raises:
        Error: If a size is below one, the reflections do not have one
            entry a pixel, or the frame lacks either attachment.
    """
    if width < 1 or height < 1 or len(light) != width * height:
        raise Error("An SSR node adds an image of one entry a pixel")
    if not (frame.has_normals() and frame.has_metal_roughs()):
        raise Error(
            "An SSR node reads the frame's normal and metalness attachments"
        )
    var w = frame.width
    var h = frame.height
    var source = LightView(light, width, height)
    for y in range(h):  # pragma: no branch
        for x in range(w):  # pragma: no branch
            var added = source.sample(u_of(x, w), v_of(y, h))
            _add_light(frame, view, y * w + x, added)


def _add_light(
    mut frame: RenderTarget, view: DepthView, slot: Int, light: FloatColor
):
    """Add one reflection to a pixel, scaled by the surface's albedo."""
    var share = _surface_share(frame, view, slot)
    var was = frame.straight_at(slot)
    frame.colors[slot] = FloatColor(
        was.r + light.r * share.x,
        was.g + light.g * share.y,
        was.b + light.b * share.z,
        was.a,
    ).premultiplied()
    frame.data[slot] = False


def ssr_node_light(
    mut frame: RenderTarget,
    view: DepthView,
    camera_world: Matrix4,
    settings: SsrNodeSettings,
    environment: Optional[EquirectEnvironment] = None,
    beauty: List[FloatColor] = List[FloatColor](),
) raises:
    """Add `SSRNode`'s reflections to the frame. Mirror reflections are
    read through their blur chain at each pixel's roughness where the
    settings ask. Stochastic reflections are added as they are.

    Args:
        frame: The frame. It must have a normal attachment and an
            `OUTPUT_METAL_ROUGH` one.
        view: The frame's depth, and the camera's projection.
        camera_world: The camera's world matrix.
        settings: The pass's settings.
        environment: The map that fills the part of a stochastic ray that
            has no coverage, or none.
        beauty: What the rays read, as `ssr_node_signal` takes it. Empty
            for the frame itself.

    Raises:
        Error: If the frame lacks either attachment, or the beauty does
            not have one entry a pixel.
    """
    var signal = ssr_node_signal(
        frame, view, camera_world, settings, environment, beauty
    )
    var w = frame.width
    var h = frame.height
    var surfaces = List[FloatColor](capacity=w * h)
    for slot in range(w * h):  # pragma: no branch
        var s = frame.metal_roughs[slot]
        surfaces.append(FloatColor(s.x, s.y, 0, 0))
    var width = scaled_size(w, settings.resolution_scale)
    var height = scaled_size(h, settings.resolution_scale)
    # three.js blurs a mirror's reflections only: `stochastic === false`
    # and a `roughnessNode`.
    var blurred = settings.use_roughness and not settings.stochastic
    # The chain: the reflections, then a blur a level's pixels apart at
    # each smaller level.
    var levels = List[List[FloatColor]]()
    var sizes = List[Int]()
    for level in range(SSR_NODE_LEVELS):  # pragma: no branch
        if level == 0:
            levels.append(signal.light.copy())
        elif blurred:
            var level_w = max(width >> level, 1)
            var level_h = max(height >> level, 1)
            levels.append(
                ssr_node_blur(
                    LightView(signal.light, width, height),
                    level_w,
                    level_h,
                    settings.blur_quality,
                    level,
                )
            )
        sizes.append(max(width >> level, 1))
        sizes.append(max(height >> level, 1))
    var surface_view = LightView(surfaces, w, h)
    for y in range(h):  # pragma: no branch
        for x in range(w):  # pragma: no branch
            var u = u_of(x, w)
            var v = v_of(y, h)
            var added: FloatColor
            if blurred:
                var rough = surface_view.sample(u, v).g
                var lod = min(
                    max(rough * rough * Float32(SSR_NODE_TOP_LEVEL), 0),
                    Float32(SSR_NODE_TOP_LEVEL),
                )
                var low = Int(floor(lod))
                var high = min(low + 1, SSR_NODE_TOP_LEVEL)
                var t = lod - Float32(low)
                var a = LightView(
                    levels[low], sizes[low * 2], sizes[low * 2 + 1]
                ).sample(u, v)
                var b = LightView(
                    levels[high], sizes[high * 2], sizes[high * 2 + 1]
                ).sample(u, v)
                var mixed = a.mix(b, t)
                added = mixed
            else:
                added = LightView(signal.light, width, height).sample(u, v)
            _add_light(frame, view, y * w + x, added)
    _ = surfaces^
    _ = signal^
    _ = levels^
