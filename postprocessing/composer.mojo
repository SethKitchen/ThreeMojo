# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Post-processing: passes over the light a frame leaves in a target,
three.js's `EffectComposer` from `examples/jsm/postprocessing/` and the
passes and shaders beside it.

**What a pass is.** A render leaves linear light in a `RenderTarget`. A
pass reads every pixel of it and writes every pixel back: a blur, a bloom,
a film grain, a dot screen, a sepia, a vignette, a gray, a trail, a copy at
an opacity, the tone mapping curve, or an anti-aliasing: FXAA, SMAA, or
jittered samples averaged at once (SSAA) or over frames (TAA); see
`postprocessing.antialiasing`. Four more read the depth beside the light:
ambient occlusion (SSAO and SAO), reflections (SSR) and an outline around
chosen objects; see `postprocessing.screen_space`. Seven more blur by depth,
glitch, halftone, mask, clear, lay a texture over the frame and grade it
through a color lookup table; see `postprocessing.effects`. Eight more
draw a pixelated scene, occlusion by GTAO, a transition between two
views and a cube texture, save the frame, run a node program or one of
eighteen screen shaders, and lay god rays over the frame; see
`postprocessing.render_passes`, `postprocessing.gtao`,
`postprocessing.shader_pass` and `postprocessing.shaders`. The composer runs its passes in
order on one target and resolves it once at the end. three.js ping-pongs
between two targets because a shader cannot read the texture it writes;
a pass here reads the whole target before it writes, so one target serves.

**Where the curve is.** three.js applies its tone mapping in an
`OutputPass`, not in the render, once a composer is in use. So does this:
the composer resolves through no curve of its own, and `output_pass` puts
the renderer's curve wherever it is asked for, in the order it is asked,
on the light of every pixel that holds light. A composer without one shows
the light as it is, as three.js does.

**What operates on what.** A blur, a bloom, a copy and a trail work on the
premultiplied light, where a sum is a sum. A color transform -- the sepia,
the gray, the dot screen, the vignette, the grain and the curve -- works on
the straight color of each pixel and premultiplies it back, as a shader
sees a straight texel. Alpha is kept by every pass but the copy, which
scales it as three.js's `CopyShader` scales the whole texel.

The passes run on the host. Each pass's arithmetic for one pixel is a
function of its own, `copy_pixel`, `blur_pixel`, `bloom_glow` and the
rest, which `render.gpu.GpuComposer`'s kernels call as well, so a
composer can run with its frame on the GPU; see
`docs/wiki/GPU-backend.md`.
"""

from core.ordinal import require_index_in_count, require_valid, require_positive
from math.matrix4 import Matrix4
from postprocessing.sample_math import gaussian_pdf
from cameras.camera import Camera
from core.assets import Assets
from core.layers import Layers
from core.scene import Scene
from math.norm import squared_length2
from math.sine import fraction
from math.smoothstep import smoothstep
from math.utils import SeededRandom, rec709_luminance
from math.vector2 import Vector2
from math.vector3 import Vector3
from postprocessing.antialiasing import (
    JITTER_LEVELS,
    JitteredCamera,
    fxaa_light,
    jitter_offsets,
    require_sample_level,
    smaa_light,
)
from postprocessing.display_nodes import (
    DisplaySettings,
    anamorphic_light,
    box_blur_light,
    check_display,
    chromatic_aberration_light,
    gaussian_blur_light,
    dof_light,
    hash_blur_light,
    lensflare_light,
    motion_blur_light,
    scaled_size,
)
from postprocessing.denoise import (
    DenoiseSettings,
    check_denoise,
    denoise_light,
)
from postprocessing.importance_sampled_environment import EquirectEnvironment
from postprocessing.reprojected_beauty import (
    BeautyHistory,
    reprojected_beauty,
)
from postprocessing.ssr_node import (
    SsrNodeSettings,
    check_ssr_node,
    next_noise_index,
    ssr_node_add,
    ssr_node_light,
    ssr_node_signal,
)
from postprocessing.traa import TraaSettings, check_traa, traa_render
from postprocessing.upscaling import (
    UpscaleSettings,
    check_upscale,
    fsr1_light,
    sharpen_light,
)
from postprocessing.taau import (
    TaauSettings,
    check_taau,
    taau_input_size,
    taau_render,
)
from postprocessing.filter_nodes import (
    FilterSettings,
    bilateral_blur_light,
    check_filters,
    crt_light,
    depth_aware_blend_light,
    depth_aware_blur_light,
    radial_blur_light,
)
from postprocessing.ssgi import (
    ScreenInputs,
    SsgiSettings,
    SssSettings,
    check_ssgi,
    check_sss,
    ssgi_composite,
    ssgi_signal,
    ssgi_size,
    sss_light,
    sss_light_direction,
    widened,
)
from postprocessing.svgf import (
    COVERAGE_ALPHA,
    FAST_SVGF,
    SIGNAL_ALPHA,
    SvgfFrame,
    SvgfHistory,
    SvgfQuality,
    SvgfSettings,
    check_svgf,
    svgf_denoise,
)
from postprocessing.temporal_denoise import (
    NO_ALPHA,
    SPECULAR_DENOISE,
    TemporalDenoiseSettings,
    check_temporal_denoise,
    temporal_denoise,
)
from postprocessing.oit import oit_render
from postprocessing.retro import RetroSettings, check_retro, retro_render
from animation.keyframe_track import LightIndex
from postprocessing.effects import (
    BokehSettings,
    Bokeh2Settings,
    DofMipMapSettings,
    bokeh2_light,
    check_bokeh2,
    check_dof_mipmap,
    dof_mipmap_light,
    FrameCopy,
    GlitchSettings,
    HalftoneSettings,
    MaskSettings,
    bokeh_light,
    check_bokeh,
    check_glitch,
    check_halftone,
    clear_light,
    glitch_heightmap,
    glitch_light,
    glitch_uniforms,
    halftone_light,
    keep_outside_mask,
    lut_light,
    mask_stencil,
    texture_overlay,
    texture_light,
)
from postprocessing.gtao import GtaoSettings, check_gtao, gtao_light
from postprocessing.gtao_node import (
    GtaoNodeSettings,
    check_gtao_node,
    gtao_node_light,
)
from postprocessing.render_passes import (
    PixelatedSettings,
    TransitionSettings,
    check_pixelated,
    check_transition,
    cube_overlay,
    cube_texture_light,
    pixelated_light,
    pixelated_size,
    transition_light,
)
from postprocessing.sampling import LightView, mix, u_of, v_of
from postprocessing.shader_pass import (
    ShaderSettings,
    check_shader,
    shader_light,
)
from postprocessing.shaders import (
    BLEACH_BYPASS,
    BRIGHTNESS_CONTRAST,
    COLOR_CORRECTION,
    COLORIFY,
    EXPOSURE,
    FREI_CHEN,
    FOCUS,
    GAMMA_CORRECTION,
    NORMAL_MAP,
    TRIANGLE_BLUR,
    HORIZONTAL_TILT_SHIFT,
    HUE_SATURATION,
    KALEIDO,
    MIRROR,
    MIRROR_RIGHT,
    RGB_SHIFT,
    SOBEL,
    TECHNICOLOR,
    VERTICAL_TILT_SHIFT,
    EffectSettings,
    GodRaysSettings,
    MirrorSide,
    ShaderEffect,
    check_effect,
    check_god_rays,
    effect_light,
    god_rays_light,
    god_rays_sun,
)
from postprocessing.screen_space import (
    DepthView,
    OutlineSettings,
    SaoSettings,
    SsaoSettings,
    SsrSettings,
    check_outline,
    check_sao,
    check_ssao,
    check_ssr,
    glsl_rand,
    outline_light,
    sao_light,
    ssao_light,
    ssr_light,
)
from materials.material import MaterialId
from materials.node_program_id import NO_NODES, NodeProgramId
from render.antialias import SUPERSAMPLE
from render.cube_texture_store import NO_CUBE_TEXTURE, CubeTextureId
from render.color_math import safe_half_float
from render.framebuffer import (
    TRANSPARENT_BLACK,
    Color,
    FloatColor,
    Framebuffer,
)
from render.raster_state import cleared_depth, is_nearer
from render.srgb import linear_to_srgb
from render.target import (
    OUTPUT_COLOR,
    OUTPUT_NORMAL,
    OUTPUT_METAL_ROUGH,
    OUTPUT_VELOCITY,
    RenderTarget,
    TargetOutput,
    color_only,
)
from render.texture_store import NO_TEXTURE, TextureId
from render.tonemap import NO_TONE_MAPPING, ToneMapping, tone_map
from render.volume_texture_store import NO_DATA_3D_TEXTURE, Data3DTextureId
from renderers.renderer import Renderer
from math.finite import require_positive_finite, require_non_negative_finite
from std.math import ceil, cos, exp, floor, isfinite, sin
from units.si import Angle, Duration, Length, METER, RADIAN, SECOND


@fieldwise_init
struct PassKind(Equatable, ImplicitlyCopyable, Writable):
    """What a pass does, as a type rather than a bare int.

    three.js has a class per pass and this has a tag, for the reason
    `Material` has one: a composer holds one list of one type. The type
    stops a bare integer at compile time; it does not stop `PassKind(60)`,
    which `check_pass` refuses.
    """

    var value: Int

    def is_valid(self) -> Bool:
        """Return True if this is one of the kinds named below."""
        return (
            self == RENDER
            or self == COPY
            or self == BLUR
            or self == BLOOM
            or self == FILM
            or self == DOT_SCREEN
            or self == SEPIA
            or self == VIGNETTE
            or self == LUMINOSITY
            or self == AFTERIMAGE
            or self == OUTPUT
            or self == FXAA
            or self == SMAA
            or self == SSAA_RENDER
            or self == TAA_RENDER
            or self == SSAO
            or self == SAO
            or self == SSR
            or self == OUTLINE
            or self == BOKEH
            or self == GLITCH
            or self == HALFTONE
            or self == MASK
            or self == CLEAR_MASK
            or self == CLEAR
            or self == TEXTURE
            or self == LUT
            or self == RENDER_PIXELATED
            or self == GTAO
            or self == RENDER_TRANSITION
            or self == CUBE_TEXTURE
            or self == SAVE
            or self == SHADER
            or self == SHADER_EFFECT
            or self == GOD_RAYS
            or self == CLASSIC_BLOOM
            or self == DOF_MIPMAP
            or self == BOKEH2
            or self == GAUSSIAN_BLUR
            or self == BOX_BLUR
            or self == HASH_BLUR
            or self == CHROMATIC_ABERRATION
            or self == ANAMORPHIC
            or self == LENSFLARE
            or self == MOTION_BLUR
            or self == TRAA
            or self == DENOISE
            or self == DOF
            or self == SSR_NODE
            or self == SHARPEN
            or self == FSR1
            or self == TAAU
            or self == CRT
            or self == RADIAL_BLUR
            or self == BILATERAL_BLUR
            or self == DEPTH_AWARE_BLUR
            or self == DEPTH_AWARE_BLEND
            or self == SSGI
            or self == SSS
            or self == OIT
            or self == RETRO
            or self == GTAO_NODE
            or self == SVGF
        )


# Draw the scene, clearing first: three.js's `RenderPass`.
comptime RENDER = PassKind(0)
# Scale every channel by an opacity: `ShaderPass(CopyShader)`.
comptime COPY = PassKind(1)
# A nine-tap blur across and then down: `ShaderPass(HorizontalBlurShader)`
# followed by `ShaderPass(VerticalBlurShader)`.
comptime BLUR = PassKind(2)
# Bright light bleeding over its edges: `UnrealBloomPass`.
comptime BLOOM = PassKind(3)
# Grain, and gray if asked: `FilmPass`.
comptime FILM = PassKind(4)
# A halftone of dots: `DotScreenPass`.
comptime DOT_SCREEN = PassKind(5)
# An old photograph's tint: `ShaderPass(SepiaShader)`.
comptime SEPIA = PassKind(6)
# Darkened corners: `ShaderPass(VignetteShader)`.
comptime VIGNETTE = PassKind(7)
# Gray by luminance: `ShaderPass(LuminosityShader)`.
comptime LUMINOSITY = PassKind(8)
# The last frame fading under this one: `AfterimagePass`.
comptime AFTERIMAGE = PassKind(9)
# The renderer's tone mapping curve: `OutputPass`.
comptime OUTPUT = PassKind(10)
# Smooth the edges by their luminance: `FXAAPass`.
comptime FXAA = PassKind(11)
# Smooth the edges by their shape: `SMAAPass`.
comptime SMAA = PassKind(12)
# Draw the scene several times, each jittered, and average: `SSAARenderPass`.
comptime SSAA_RENDER = PassKind(13)
# The same, or over many frames, a few samples a frame: `TAARenderPass`.
comptime TAA_RENDER = PassKind(14)
# Draw the scene and darken where surfaces are hemmed in: `SSAOPass`.
comptime SSAO = PassKind(15)
# Darken by scalable ambient occlusion: `SAOPass`.
comptime SAO = PassKind(16)
# Draw the scene and lay reflections over it: `SSRPass`.
comptime SSR = PassKind(17)
# A glowing edge around chosen objects: `OutlinePass`.
comptime OUTLINE = PassKind(18)
# Blur by distance from the focus: `BokehPass`.
comptime BOKEH = PassKind(19)
# Shift, tear and snow at random moments: `GlitchPass`.
comptime GLITCH = PassKind(20)
# Each channel as a grid of dots: `HalftonePass`.
comptime HALFTONE = PassKind(21)
# Let the passes after it change only what some objects cover: `MaskPass`.
comptime MASK = PassKind(22)
# Let every pass change every pixel again: `ClearMaskPass`.
comptime CLEAR_MASK = PassKind(23)
# Clear the frame to a color: `ClearPass`.
comptime CLEAR = PassKind(24)
# Add a texture over the frame: `TexturePass`.
comptime TEXTURE = PassKind(25)
# Grade the frame through a color lookup table: `LUTPass`.
comptime LUT = PassKind(26)
# Draw the scene small and show it in blocks with drawn edges:
# `RenderPixelatedPass`.
comptime RENDER_PIXELATED = PassKind(27)
# Darken by ground-truth ambient occlusion: `GTAOPass`.
comptime GTAO = PassKind(28)
# Draw two views and mix them: `RenderTransitionPass`.
comptime RENDER_TRANSITION = PassKind(29)
# Draw a cube texture as the camera sees it: `CubeTexturePass`.
comptime CUBE_TEXTURE = PassKind(30)
# Keep a copy of the frame: `SavePass`.
comptime SAVE = PassKind(31)
# Run a node program over the screen: `ShaderPass`.
comptime SHADER = PassKind(32)
# Run one of eighteen of three.js's screen shaders: `ShaderPass` with
# `RGBShiftShader`, `SobelOperatorShader` and the rest.
comptime SHADER_EFFECT = PassKind(33)
# Lay god rays from a sun over the frame: the `GodRaysShader` chain.
comptime GOD_RAYS = PassKind(34)
# Blur the frame with a Gaussian and add it back: three.js's classic
# `BloomPass`, with its `ConvolutionShader`.
comptime CLASSIC_BLOOM = PassKind(35)
# Blur each pixel by its depth's distance from a focus: a `ShaderPass` of
# three.js's `DOFMipMapShader`, reading the frame's mip chain.
comptime DOF_MIPMAP = PassKind(36)
# Blur by depth with a lens's rings of taps: a `ShaderPass` of three.js's
# `BokehShader2`.
comptime BOKEH2 = PassKind(37)
# Blur the frame across and down by a Gaussian, at a resolution scale:
# three.js's `GaussianBlurNode`.
comptime GAUSSIAN_BLUR = PassKind(38)
# Average a square of taps: three.js's `boxBlur`.
comptime BOX_BLUR = PassKind(39)
# Average taps round a circle at hashed distances: three.js's `hashBlur`.
comptime HASH_BLUR = PassKind(40)
# Read red further out and blue further in: three.js's
# `ChromaticAberrationNode`.
comptime CHROMATIC_ABERRATION = PassKind(41)
# Add a blue streak of the bright light along each row: three.js's
# `AnamorphicNode`.
comptime ANAMORPHIC = PassKind(42)
# Add ghosts of the bright light mirrored through the center: three.js's
# `LensflareNode`.
comptime LENSFLARE = PassKind(43)
# Blur each pixel along its velocity: three.js's `motionBlur`, reading the
# frame's velocity attachment.
comptime MOTION_BLUR = PassKind(44)
# Draw the scene through a camera moved by a fraction of a pixel, and mix
# it into the last frames where each pixel was: three.js's `TRAANode`.
comptime TRAA = PassKind(45)
# Average each pixel with the taps around it that are like it, by
# luminance, depth and normal: three.js's `DenoiseNode`.
comptime DENOISE = PassKind(46)
# Blur the near and the far field apart by their circles of confusion,
# with a bokeh: three.js's `DepthOfFieldNode`.
comptime DOF = PassKind(47)
# Add what each metallic surface reflects, marched across the frame and
# blurred by its roughness: three.js's `SSRNode`.
comptime SSR_NODE = PassKind(48)
# The display nodes of issue 251, from 70 so that 60 stays a kind no pass
# has. Sharpen the frame by robust contrast-adaptive sharpening: three.js's
# `SharpenNode`.
comptime SHARPEN = PassKind(70)
# Upsample the frame by edge-adaptive spatial upsampling and sharpen it:
# three.js's `FSR1Node`.
comptime FSR1 = PassKind(71)
# Draw the scene jittered at a smaller size and resolve it into a history
# at the frame's size: three.js's `TAAUNode`.
comptime TAAU = PassKind(72)
# Bend, smear, line and darken the frame as a cathode-ray tube shows it:
# three.js's `CRT.js`.
comptime CRT = PassKind(73)
# Blur the frame toward a center: three.js's `radialBlur`.
comptime RADIAL_BLUR = PassKind(74)
# Blur the frame across and down, sparing its edges: three.js's
# `BilateralBlurNode`.
comptime BILATERAL_BLUR = PassKind(75)
# Blur the frame across and down, sparing its depth's edges: three.js's
# `depthAwareBlur`.
comptime DEPTH_AWARE_BLUR = PassKind(76)
# Mix a color over the frame by a texture's red, pushed off the depth's
# edges: three.js's `depthAwareBlend`.
comptime DEPTH_AWARE_BLEND = PassKind(77)
# Add the light the frame's surfaces bounce onto each other, and darken
# their creases: three.js's `SSGINode`.
comptime SSGI = PassKind(78)
# Shadow each pixel the frame's depth hides from the main light: three.js's
# `SSSNode`.
comptime SSS = PassKind(79)
# Draw the scene, weighing its transparent objects in any order: three.js's
# `OITPassNode`.
comptime OIT = PassKind(80)
# Draw the scene small, with its corners snapped to its pixels: three.js's
# `RetroPassNode`.
comptime RETRO = PassKind(81)
# Darken the frame by the ambient occlusion of its own depth and normals:
# three.js's `GTAONode`.
comptime GTAO_NODE = PassKind(82)
# Take the noise off the frame with an SVGF filter: three.js r188's
# `DenoiseNode`.
comptime SVGF = PassKind(83)


@fieldwise_init
struct PassDenoiser(Equatable, ImplicitlyCopyable, Writable):
    """Which nodes an SSGI or an SSR node pass that denoises runs its signal
    through."""

    var value: Int

    def is_valid(self) -> Bool:
        """Return True if this is one of the two denoisers."""
        return self == RECURRENT_DENOISER or self == SVGF_DENOISER


# `TemporalReprojectNode` and then `RecurrentDenoiseNode`; see
# `postprocessing.temporal_denoise`.
comptime RECURRENT_DENOISER = PassDenoiser(0)
# r188's `temporalDenoise`; see `postprocessing.svgf`.
comptime SVGF_DENOISER = PassDenoiser(1)

# `BloomPass.blurX` and `blurY`: how far apart the convolution's taps are,
# in texture widths or heights, whatever the frame's size.
comptime CONVOLUTION_STEP = Float32(0.001953125)
# `BloomPass`'s `buildKernel` stops growing a kernel at this many taps.
comptime MAX_BLOOM_KERNEL = 25

# three.js's `LuminosityHighPassShader` fades a pixel in over this much
# luminance above the threshold.
comptime BLOOM_SMOOTH_WIDTH = Float32(0.01)
# How many halved copies `UnrealBloomPass` blurs, and what each weighs.
comptime BLOOM_LEVELS = 5
# The dot screen measures its pattern over a fixed 256 by 256 grid, as
# three.js's `DotScreenPass` sets `tSize` once and never resizes it.
comptime DOT_SCREEN_SIZE = Float32(256)
# `AfterimageShader` keeps only the channels of the last frame above this.
comptime AFTERIMAGE_FLOOR = Float32(0.1)
# The weights three.js's blur shaders give their nine taps, four to each
# side of the pixel, summing to one.
comptime BLUR_WEIGHTS = SIMD[DType.float32, 8](
    0.051, 0.0918, 0.12245, 0.1531, 0.1633, 0.1531, 0.12245, 0.0918
)
comptime BLUR_LAST_WEIGHT = Float32(0.051)
# How many jittered samples `TAARenderPass` accumulates over frames: its
# sixth and largest pattern.
comptime TAA_SAMPLES = 32
# `SSAARenderPass`'s `roundingRange`: how far its unbiased weights spread.
comptime SSAA_ROUNDING_RANGE = Float32(1.0 / 32.0)


struct Pass(Copyable, Movable):
    """One step of a composer: its kind, whether it runs, and every
    setting any kind reads, named as three.js names them.

    Each kind reads the settings its builder takes and leaves the rest at
    their defaults. Build one with `render_pass`, `copy_pass`, `blur_pass`,
    `bloom_pass`, `film_pass`, `dot_screen_pass`, `sepia_pass`,
    `vignette_pass`, `luminosity_pass`, `afterimage_pass`, `output_pass`,
    `fxaa_pass`, `smaa_pass`, `ssaa_render_pass`, `taa_render_pass`,
    `ssao_pass`, `sao_pass`, `ssr_pass`, `outline_pass`, `bokeh_pass`,
    `glitch_pass`, `halftone_pass`, `mask_pass`, `clear_mask_pass`,
    `clear_pass`, `texture_pass`, `lut_pass`, `render_pixelated_pass`,
    `gtao_pass`, `render_transition_pass`, `cube_texture_pass`,
    `save_pass`, `shader_pass`, `effect_pass` or one of its eighteen
    shorthands, or `god_rays_pass`, and change a
    setting afterward as three.js changes a
    pass's uniforms; `EffectComposer.render` checks each again.
    """

    var kind: PassKind
    # three.js's `Pass.enabled`: a pass that is off is skipped.
    var enabled: Bool
    # The copy's opacity, the bloom's strength, the film's intensity, the
    # sepia's amount, the vignette's darkness or the afterimage's damp.
    var strength: Float32
    # The blur's spread in pixels per tap, or the bloom's radius, zero
    # to one.
    var radius: Float32
    # The bloom's luminance threshold.
    var threshold: Float32
    # The vignette's offset.
    var offset: Float32
    # The dot screen's scale.
    var scale: Float32
    # The dot screen's angle.
    var angle: Angle
    # The dot screen's center, in its 256-texel grid.
    var center: Vector2
    # Whether the film pass grays the frame.
    var grayscale: Bool
    # The film pass's noise seed, advanced by `EffectComposer.render`.
    var time: Float32
    # The supersampled passes' `sampleLevel`: two to this many samples,
    # zero through five.
    var sample_level: Int
    # Whether the supersampled passes vary each sample's weight so their
    # rounding cancels: `SSAARenderPass.unbiased`.
    var unbiased: Bool
    # Whether a TAA pass accumulates over frames: `TAARenderPass.accumulate`.
    var accumulate: Bool
    # How many of the TAA pass's samples are in, or minus one to start
    # over on the next frame: `TAARenderPass.accumulateIndex`.
    var accumulate_index: Int
    # What an SSAO, an SAO, an SSR or an outline pass reads; see
    # `postprocessing.screen_space`.
    var ssao: SsaoSettings
    var sao: SaoSettings
    var ssr: SsrSettings
    var outline: OutlineSettings
    # What a bokeh, a glitch, a halftone or a mask pass reads; see
    # `postprocessing.effects`.
    var bokeh: BokehSettings
    var glitch: GlitchSettings
    var halftone: HalftoneSettings
    var mask: MaskSettings
    # The clear pass's color and alpha, in sRGB: three.js's `clearColor`
    # and `clearAlpha`.
    var clear_color: Color
    # The texture pass's image, in the assets `render` is given; its
    # opacity is `strength`. The transition pass's mix texture.
    var texture: TextureId
    # The LUT pass's table, in the assets `render` is given; its
    # intensity is `strength`.
    var lut: Data3DTextureId
    # What a pixelated, a GTAO, a transition, a shader, a shader effect or
    # a god-rays pass reads; see `postprocessing.render_passes`,
    # `postprocessing.gtao`, `postprocessing.shader_pass` and
    # `postprocessing.shaders`.
    var pixelated: PixelatedSettings
    var gtao: GtaoSettings
    var transition: TransitionSettings
    var shader: ShaderSettings
    var effect: EffectSettings
    var god_rays: GodRaysSettings
    # The layers each view of a transition pass shows.
    var first: Layers
    var second: Layers
    # The cube texture pass's cube, in the assets `render` is given; its
    # opacity is `strength`.
    var cube: CubeTextureId
    # The classic bloom's `kernelSize`, how many taps its convolution
    # reads, and `sigma`, the Gaussian's spread, in taps. Its strength is
    # `strength`.
    var kernel_size: Int
    var sigma: Float32
    # What a mip map depth of field pass reads; see
    # `postprocessing.effects.dof_mipmap_light`.
    var dof: DofMipMapSettings
    # What a `BokehShader2` pass reads; see
    # `postprocessing.effects.bokeh2_light`.
    var bokeh2: Bokeh2Settings
    # What a display node pass reads; see `postprocessing.display_nodes`.
    var display: DisplaySettings
    # What a TRAA pass reads, and the history it keeps; see
    # `postprocessing.traa`.
    var traa: TraaSettings
    # What a denoise pass reads; see `postprocessing.denoise`.
    var denoise: DenoiseSettings
    # What an SSR node pass reads; see `postprocessing.ssr_node`. The
    # environment is the map its stochastic rays read where they hit
    # nothing, three.js's `environmentNode`, or none.
    var ssr_node: SsrNodeSettings
    var ssr_environment: Optional[EquirectEnvironment]
    # The last finished frame of an SSR node pass whose rays read it; see
    # `postprocessing.reprojected_beauty`.
    var beauty: BeautyHistory
    # What a sharpen, an FSR1, a TAAU, a filter, an SSGI, an SSS and a
    # retro pass read, and what the TAAU and the SSGI's denoiser keep. An
    # SSR node pass that denoises keeps its denoiser's state there too. See
    # `postprocessing.upscaling`, `postprocessing.taau`,
    # `postprocessing.filter_nodes`, `postprocessing.ssgi`,
    # `postprocessing.temporal_denoise` and `postprocessing.retro`.
    var upscale: UpscaleSettings
    var taau: TaauSettings
    var filters: FilterSettings
    var ssgi: SsgiSettings
    # What a GTAO node pass reads; see `postprocessing.gtao_node`.
    var gtao_node: GtaoNodeSettings
    var temporal_denoise: TemporalDenoiseSettings
    # Which denoiser an SSGI or an SSR node pass runs while it denoises.
    var denoiser: PassDenoiser
    # What an SVGF pass, and a pass with the SVGF denoiser, reads; whether
    # an SVGF pass mixes the frames; and the history they keep. See
    # `postprocessing.svgf`.
    var svgf: SvgfSettings
    var svgf_temporal: Bool
    var svgf_history: SvgfHistory
    var sss: SssSettings
    var retro: RetroSettings
    # A render pass's `overrideMaterial`, `clearColor` and `clearAlpha`,
    # each none by default, and three.js's `clear` and `clearDepth`:
    # whether a pass clears the frame before it draws, true for a render
    # and a mask pass and false for the rest, as three.js's classes set
    # it, and whether a render pass clears the depth first, false. The color is in sRGB, and only its red, green
    # and blue are read, as three.js's `setClearColor` keeps the alpha.
    var override_material: Optional[MaterialId]
    var render_clear_color: Optional[Color]
    var render_clear_alpha: Optional[Float32]
    var clear: Bool
    var clear_depth: Bool
    # A render pass's builtin contexts, three.js's `PassNode.contextNode`: a
    # program every surface of the pass reads, or `NO_NODES`. It goes before
    # the renderer's own. See `materials.context_nodes`.
    var context: NodeProgramId

    def __init__(out self, kind: PassKind):
        """Start a pass of `kind` with every setting at its default.

        Args:
            kind: What the pass does.
        """
        self.kind = kind
        self.enabled = True
        self.strength = 1.0
        self.radius = 1.0
        self.threshold = 0.0
        self.offset = 1.0
        self.scale = 1.0
        self.angle = Angle(1.57, RADIAN)
        self.center = Vector2(0.5, 0.5)
        self.grayscale = False
        self.time = 0.0
        self.sample_level = 0
        self.unbiased = True
        self.accumulate = False
        self.accumulate_index = -1
        self.ssao = SsaoSettings()
        self.sao = SaoSettings()
        self.ssr = SsrSettings()
        self.outline = OutlineSettings()
        self.bokeh = BokehSettings()
        self.glitch = GlitchSettings()
        self.halftone = HalftoneSettings()
        self.mask = MaskSettings()
        self.clear_color = Color(0, 0, 0, 0)
        self.texture = NO_TEXTURE
        self.lut = NO_DATA_3D_TEXTURE
        self.pixelated = PixelatedSettings()
        self.gtao = GtaoSettings()
        self.transition = TransitionSettings()
        self.shader = ShaderSettings()
        self.effect = EffectSettings()
        self.god_rays = GodRaysSettings()
        self.first = Layers()
        self.second = Layers()
        self.cube = NO_CUBE_TEXTURE
        self.kernel_size = 25
        self.sigma = 4
        self.dof = DofMipMapSettings()
        self.bokeh2 = Bokeh2Settings()
        self.display = DisplaySettings()
        self.traa = TraaSettings()
        self.denoise = DenoiseSettings()
        self.ssr_node = SsrNodeSettings()
        self.ssr_environment = None
        self.beauty = BeautyHistory()
        self.upscale = UpscaleSettings()
        self.taau = TaauSettings()
        self.filters = FilterSettings()
        self.ssgi = SsgiSettings()
        self.gtao_node = GtaoNodeSettings()
        self.temporal_denoise = TemporalDenoiseSettings()
        self.denoiser = RECURRENT_DENOISER
        self.svgf = SvgfSettings()
        self.svgf_temporal = True
        self.svgf_history = SvgfHistory()
        self.sss = SssSettings()
        self.retro = RetroSettings()
        self.override_material = None
        self.render_clear_color = None
        self.render_clear_alpha = None
        self.clear = kind == RENDER or kind == MASK
        self.clear_depth = False
        self.context = NO_NODES


def check_pass(step: Pass) raises:
    """Refuse a pass no kind could run.

    Args:
        step: The pass.

    Raises:
        Error: If the kind is none of the named ones; a strength, radius,
            threshold, offset, scale, angle or time is not finite; a
            strength, radius, threshold, offset or scale is negative; a
            bloom's radius or an afterimage's damp is above one; the sample
            level is outside zero through five; or the accumulate index is
            outside minus one through 32; or a texture pass names no
            texture, a LUT pass no table, a cube texture pass no cube, a
            transition pass that reads a texture no texture, or a shader
            pass no program. Everything `check_ssao`, `check_sao`,
            `check_ssr`, `check_outline`, `check_bokeh`, `check_glitch`,
            `check_halftone`, `check_pixelated`, `check_gtao`,
            `check_transition`, `check_effect` and `check_god_rays`
            raise, and `check_shader` for a shader pass. The denoiser is
            neither of the two, `check_svgf` refuses its settings, or the
            context is an id that is negative and not `NO_NODES`.
    """
    require_valid(
        step.kind.is_valid(), "A pass kind must be one of the named kinds"
    )
    if not (
        isfinite(step.strength)
        and isfinite(step.radius)
        and isfinite(step.threshold)
        and isfinite(step.offset)
        and isfinite(step.scale)
        and isfinite(step.angle.value)
        and isfinite(step.time)
        and step.center.is_finite()
    ):
        raise Error("A pass setting must be finite")
    if (
        step.strength < 0
        or step.radius < 0
        or step.threshold < 0
        or step.offset < 0
        or step.scale < 0
    ):
        raise Error("A pass setting must not be negative")
    if step.kind == BLOOM and step.radius > 1:
        raise Error("A bloom's radius runs from zero to one")
    if step.kind == AFTERIMAGE and step.strength > 1:
        raise Error("An afterimage's damp runs from zero to one")
    require_sample_level(step.sample_level)
    if step.accumulate_index < -1 or step.accumulate_index > TAA_SAMPLES:
        raise Error("An accumulate index runs from minus one to 32")
    check_ssao(step.ssao)
    check_sao(step.sao)
    check_ssr(step.ssr)
    check_outline(step.outline)
    check_bokeh(step.bokeh)
    check_glitch(step.glitch)
    check_halftone(step.halftone)
    if step.kind == TEXTURE and step.texture.value < 0:
        raise Error("A texture pass must name a texture")
    if step.kind == LUT and step.lut.value < 0:
        raise Error("A LUT pass must name a 3D texture")
    check_pixelated(step.pixelated)
    check_gtao(step.gtao)
    check_transition(step.transition)
    check_effect(step.effect)
    check_god_rays(step.god_rays)
    if step.kind == CUBE_TEXTURE and step.cube.value < 0:
        raise Error("A cube texture pass must name a cube texture")
    var mixes = step.kind == RENDER_TRANSITION and step.transition.use_texture
    if mixes and step.texture.value < 0:
        raise Error("A transition that reads a texture must name one")
    if step.kind == SHADER:
        check_shader(step.shader)
    check_dof_mipmap(step.dof)
    check_bokeh2(step.bokeh2)
    check_display(step.display)
    check_traa(step.traa)
    check_denoise(step.denoise)
    check_ssr_node(step.ssr_node)
    check_upscale(step.upscale)
    check_taau(step.taau)
    check_filters(step.filters)
    check_ssgi(step.ssgi)
    check_gtao_node(step.gtao_node)
    check_temporal_denoise(step.temporal_denoise)
    require_valid(
        step.denoiser.is_valid(), "A pass's denoiser must be one of the two"
    )
    require_valid(
        step.context.is_valid(), "A pass's context must name a program"
    )
    check_svgf(step.svgf)
    check_sss(step.sss)
    check_retro(step.retro)
    if step.kind == DEPTH_AWARE_BLEND and step.texture.value < 0:
        raise Error("A depth-aware blend pass must name a blend texture")
    var alpha = Bool(step.render_clear_alpha)
    if alpha:
        var value = step.render_clear_alpha.value()
        # A NaN is refused by the same test.
        if not (value >= 0 and value <= 1):
            raise Error("A render pass's clear alpha runs from zero to one")
    if step.kind == CLASSIC_BLOOM:
        require_positive(
            step.kernel_size, "A bloom's kernel needs at least one tap"
        )
        require_positive_finite(
            Float64(step.sigma), "A bloom's sigma must be positive and finite"
        )


def render_pass(
    override_material: Optional[MaterialId] = None,
    clear_color: Optional[Color] = None,
    clear_alpha: Optional[Float32] = None,
    context: NodeProgramId = NO_NODES,
) -> Pass:
    """Return a pass that draws the scene, clearing the frame first:
    three.js's `RenderPass`.

    Set `clear` false on the pass to draw over the frame it is given, and
    `clear_depth` true to clear the depth first, as three.js's properties
    of those names do. `EffectComposer.render` refuses a clear alpha
    outside zero to one.

    Args:
        override_material: A material to draw every object with in the
            place of its own, three.js's `overrideMaterial`, or none.
        clear_color: The color to clear to in the place of the renderer's
            background, `clearColor`, or none. Its alpha is not read.
        clear_alpha: The alpha to clear to, `clearAlpha`, zero to one, or
            none.
        context: A program of builtin contexts that every surface of the
            pass reads, three.js's `PassNode.contextNode`, or `NO_NODES`.
            See `materials.context_nodes`.

    Returns:
        The pass.
    """
    var step = Pass(RENDER)
    step.context = context
    step.override_material = override_material
    step.render_clear_color = clear_color
    step.render_clear_alpha = clear_alpha
    return step^


def copy_pass(opacity: Float32 = 1.0) raises -> Pass:
    """Return a pass that scales every channel of every pixel: three.js's
    `CopyShader`, alpha included.

    Args:
        opacity: What to scale by. One copies.

    Returns:
        The pass.

    Raises:
        Error: If the opacity is negative or not finite.
    """
    var step = Pass(COPY)
    step.strength = opacity
    check_pass(step)
    return step^


def blur_pass(spread: Float32 = 1.0) raises -> Pass:
    """Return a pass that blurs across and then down, nine taps each way:
    three.js's `HorizontalBlurShader` and `VerticalBlurShader`, one after
    the other.

    Args:
        spread: How many pixels apart the taps are. three.js's `h` and
            `v` are a five-hundred-and-twelfth of the frame; one pixel
            here.

    Returns:
        The pass.

    Raises:
        Error: If the spread is negative or not finite.
    """
    var step = Pass(BLUR)
    step.radius = spread
    check_pass(step)
    return step^


def bloom_pass(
    strength: Float32 = 1.0, radius: Float32 = 0.0, threshold: Float32 = 0.0
) raises -> Pass:
    """Return a pass that lets bright light bleed over its edges:
    three.js's `UnrealBloomPass`.

    The light above `threshold` is blurred at five halved sizes, the
    blurs are weighted and summed, and the sum is added to the frame.

    Args:
        strength: What the sum is scaled by.
        radius: How much the larger blurs weigh against the smaller, zero
            to one. Zero weighs the smallest most, as three.js does.
        threshold: The luminance a pixel must reach to bloom.

    Returns:
        The pass.

    Raises:
        Error: If a setting is negative or not finite, or the radius is
            above one.
    """
    var step = Pass(BLOOM)
    step.strength = strength
    step.radius = radius
    step.threshold = threshold
    check_pass(step)
    return step^


def film_pass(intensity: Float32 = 0.5, grayscale: Bool = False) raises -> Pass:
    """Return a pass that adds grain, and grays if asked: three.js's
    `FilmPass`.

    The grain is a hash of each pixel's coordinate and the pass's `time`,
    which `EffectComposer.render` advances by the frame time it is given.

    Args:
        intensity: How much grain, zero to one. Zero leaves the light.
        grayscale: Whether to gray the frame by luminance afterward.

    Returns:
        The pass.

    Raises:
        Error: If the intensity is negative or not finite.
    """
    var step = Pass(FILM)
    step.strength = intensity
    step.grayscale = grayscale
    check_pass(step)
    return step^


def dot_screen_pass(
    center: Vector2 = Vector2(0.5, 0.5),
    angle: Angle = Angle(1.57, RADIAN),
    scale: Float32 = 1.0,
) raises -> Pass:
    """Return a pass that turns the frame into a halftone of dots:
    three.js's `DotScreenPass`.

    Args:
        center: Where the pattern is measured from, in the 256-texel grid
            three.js measures it over.
        angle: The pattern's angle.
        scale: How fine the dots are.

    Returns:
        The pass.

    Raises:
        Error: If the scale is negative, or a setting is not finite.
    """
    var step = Pass(DOT_SCREEN)
    step.center = center
    step.angle = angle
    step.scale = scale
    check_pass(step)
    return step^


def sepia_pass(amount: Float32 = 1.0) raises -> Pass:
    """Return a pass that tints the frame like an old photograph:
    three.js's `SepiaShader`.

    Args:
        amount: How far toward sepia, zero to one.

    Returns:
        The pass.

    Raises:
        Error: If the amount is negative or not finite.
    """
    var step = Pass(SEPIA)
    step.strength = amount
    check_pass(step)
    return step^


def vignette_pass(
    offset: Float32 = 1.0, darkness: Float32 = 1.0
) raises -> Pass:
    """Return a pass that darkens the corners: three.js's `VignetteShader`.

    Args:
        offset: How far in from the corners the darkening reaches.
        darkness: How dark the corners go, zero to one.

    Returns:
        The pass.

    Raises:
        Error: If a setting is negative or not finite.
    """
    var step = Pass(VIGNETTE)
    step.offset = offset
    step.strength = darkness
    check_pass(step)
    return step^


def luminosity_pass() -> Pass:
    """Return a pass that grays the frame by luminance: three.js's
    `LuminosityShader`.

    Returns:
        The pass.
    """
    return Pass(LUMINOSITY)


def afterimage_pass(damp: Float32 = 0.96) raises -> Pass:
    """Return a pass that keeps the last frame fading under this one:
    three.js's `AfterimagePass`.

    Args:
        damp: What the last frame is scaled by each frame, zero to one.

    Returns:
        The pass.

    Raises:
        Error: If the damp is negative, above one or not finite.
    """
    var step = Pass(AFTERIMAGE)
    step.strength = damp
    check_pass(step)
    return step^


def output_pass() -> Pass:
    """Return a pass that applies the renderer's tone mapping curve to the
    light of every pixel that holds light: three.js's `OutputPass`.

    Returns:
        The pass.
    """
    return Pass(OUTPUT)


def fxaa_pass() -> Pass:
    """Return a pass that smooths jagged edges by their luminance:
    three.js's `FXAAPass`.

    Put it after the `output_pass`, as three.js's examples do, so it sees
    the light the curve leaves rather than the light the render leaves.

    Returns:
        The pass.
    """
    return Pass(FXAA)


def smaa_pass() -> Pass:
    """Return a pass that smooths jagged edges by their shape: three.js's
    `SMAAPass`.

    Put it after the `output_pass`, as three.js's examples do.

    Returns:
        The pass.
    """
    return Pass(SMAA)


def ssaa_render_pass(
    sample_level: Int = 4,
    unbiased: Bool = True,
    clear_color: Optional[Color] = None,
    clear_alpha: Optional[Float32] = None,
) raises -> Pass:
    """Return a pass that draws the scene once per jittered sample and
    averages the samples: three.js's `SSAARenderPass`.

    Args:
        sample_level: Zero through five, for 1, 2, 4, 8, 16 or 32 samples.
        unbiased: Whether to vary each sample's weight a little about the
            mean, as three.js does, so rounding cancels.
        clear_color: The color each sample clears to, three.js's
            `clearColor`, or none for the renderer's background. Its
            alpha is not read.
        clear_alpha: The alpha each sample clears to, `clearAlpha`, zero
            to one, or none for the background's.

    Returns:
        The pass.

    Raises:
        Error: If the sample level is outside zero through five, or the
            clear alpha outside zero to one.
    """
    var step = Pass(SSAA_RENDER)
    step.sample_level = sample_level
    step.unbiased = unbiased
    step.render_clear_color = clear_color
    step.render_clear_alpha = clear_alpha
    check_pass(step)
    return step^


def taa_render_pass(
    sample_level: Int = 0,
    accumulate: Bool = False,
    clear_color: Optional[Color] = None,
    clear_alpha: Optional[Float32] = None,
) raises -> Pass:
    """Return a pass that draws jittered samples and, once asked to,
    accumulates 32 of them over many frames: three.js's `TAARenderPass`.

    While `accumulate` is off it is an `ssaa_render_pass` of its sample
    level. Turned on, it draws two to the sample level of the 32 samples
    each frame, shows their running sum over the frame it drew when it
    started, and keeps the sum once all 32 are in. Set `accumulate_index`
    to minus one, or turn `accumulate` off, when the scene or the camera
    moves.

    Args:
        sample_level: Zero through five: how many samples a frame draws.
        accumulate: Whether to accumulate over frames.
        clear_color: The color each sample clears to, three.js's
            `clearColor`, or none for the renderer's background.
        clear_alpha: The alpha each sample clears to, `clearAlpha`, zero
            to one, or none for the background's.

    Returns:
        The pass.

    Raises:
        Error: If the sample level is outside zero through five, or the
            clear alpha outside zero to one.
    """
    var step = Pass(TAA_RENDER)
    step.sample_level = sample_level
    step.accumulate = accumulate
    step.render_clear_color = clear_color
    step.render_clear_alpha = clear_alpha
    check_pass(step)
    return step^


def ssao_pass(
    kernel_radius: Length = Length(8.0, METER),
    min_distance: Float32 = 0.005,
    max_distance: Float32 = 0.1,
) raises -> Pass:
    """Return a pass that draws the scene and darkens it where its surfaces
    are hemmed in: three.js's `SSAOPass`.

    Put it where a `render_pass` goes: it draws the frame itself, as
    three.js's does. Change `ssao.kernel_size`, `ssao.seed` or
    `ssao.output` afterward.

    Args:
        kernel_radius: How far from the surface the samples reach.
        min_distance: The least a sample must be hidden by to occlude, as
            a fraction of the camera's near-to-far range.
        max_distance: The most.

    Returns:
        The pass.

    Raises:
        Error: Everything `check_ssao` raises.
    """
    var step = Pass(SSAO)
    step.ssao.kernel_radius = kernel_radius
    step.ssao.min_distance = min_distance
    step.ssao.max_distance = max_distance
    check_pass(step)
    return step^


def sao_pass(
    intensity: Float32 = 0.18,
    scale: Float32 = 1.0,
    kernel_radius: Float32 = 100.0,
    blur: Bool = True,
) raises -> Pass:
    """Return a pass that darkens the frame by scalable ambient occlusion:
    three.js's `SAOPass`.

    Put it after a `render_pass`. It draws the scene's depth itself and
    darkens the frame it is given. Its other `params` are the fields of
    `sao`.

    Args:
        intensity: What the occlusion is scaled by: `saoIntensity`.
        scale: How fast it falls off with distance: `saoScale`.
        kernel_radius: How far the samples reach, in pixels:
            `saoKernelRadius`.
        blur: Whether the occlusion is blurred: `saoBlur`.

    Returns:
        The pass.

    Raises:
        Error: Everything `check_sao` raises.
    """
    var step = Pass(SAO)
    step.sao.intensity = intensity
    step.sao.scale = scale
    step.sao.kernel_radius = kernel_radius
    step.sao.blur = blur
    check_pass(step)
    return step^


def ssr_pass(
    opacity: Float32 = 0.5,
    max_distance: Length = Length(180.0, METER),
    thickness: Length = Length(0.018, METER),
) raises -> Pass:
    """Return a pass that draws the scene and lays what each surface
    reflects over it: three.js's `SSRPass`.

    Put it where a `render_pass` goes: it draws the frame itself, as
    three.js's does. Every surface reflects. The other settings are the
    fields of `ssr`.

    Args:
        opacity: How much of a reflection shows, at most.
        max_distance: How far from a surface a reflection is looked for.
        thickness: How thick each surface is taken to be.

    Returns:
        The pass.

    Raises:
        Error: Everything `check_ssr` raises.
    """
    var step = Pass(SSR)
    step.ssr.opacity = opacity
    step.ssr.max_distance = max_distance
    step.ssr.thickness = thickness
    check_pass(step)
    return step^


def outline_pass(
    selection: Layers,
    edge_strength: Float32 = 3.0,
    edge_thickness: Float32 = 1.0,
) raises -> Pass:
    """Return a pass that draws a glowing edge around the objects on some
    layers: three.js's `OutlinePass`.

    three.js takes a list of objects. This takes the layers they are on:
    the pass draws through a camera that sees those layers alone. Put it
    after a `render_pass`. The edge colors, the glow and the pulse are the
    fields of `outline`. The pulse follows the frame time `render` is
    given.

    Args:
        selection: The layers whose objects are outlined. An empty set
            outlines nothing.
        edge_strength: What the edge is scaled by.
        edge_thickness: How far the edge's narrow blur reaches.

    Returns:
        The pass.

    Raises:
        Error: Everything `check_outline` raises.
    """
    var step = Pass(OUTLINE)
    step.outline.selection = selection
    step.outline.edge_strength = edge_strength
    step.outline.edge_thickness = edge_thickness
    check_pass(step)
    return step^


def bokeh_pass(
    focus: Length = Length(1.0, METER),
    aperture: Float32 = 0.025,
    max_blur: Float32 = 1.0,
) raises -> Pass:
    """Return a pass that blurs the frame by each pixel's distance from the
    focus: three.js's `BokehPass`.

    Put it after a `render_pass`. It draws the scene's depth itself and
    blurs the frame it is given.

    Args:
        focus: The distance in focus.
        aperture: How fast the blur grows away from the focus.
        max_blur: The most blur, in texture widths.

    Returns:
        The pass.

    Raises:
        Error: Everything `check_bokeh` raises.
    """
    var step = Pass(BOKEH)
    step.bokeh.focus = focus
    step.bokeh.aperture = aperture
    step.bokeh.max_blur = max_blur
    check_pass(step)
    return step^


def glitch_pass(size: Int = 64, seed: Int = 0) raises -> Pass:
    """Return a pass that shifts the channels apart, tears the frame and
    adds snow at random moments: three.js's `GlitchPass`.

    Every frame `render` draws advances it. Set `glitch.go_wild` to glitch
    every frame hard.

    Args:
        size: How many texels a side the displacement map has: three.js's
            `dt_size`.
        seed: The seed of the map and of every frame's draw.

    Returns:
        The pass.

    Raises:
        Error: Everything `check_glitch` raises.
    """
    var step = Pass(GLITCH)
    step.glitch = GlitchSettings(size, seed)
    check_pass(step)
    return step^


def halftone_pass(radius: Float32 = 4.0) raises -> Pass:
    """Return a pass that redraws each channel as a grid of dots:
    three.js's `HalftonePass`.

    The shape, the angles, the scatter and the blending are the fields of
    `halftone`.

    Args:
        radius: How many pixels apart the dots are.

    Returns:
        The pass.

    Raises:
        Error: Everything `check_halftone` raises.
    """
    var step = Pass(HALFTONE)
    step.halftone.radius = radius
    check_pass(step)
    return step^


def mask_pass(selection: Layers, inverse: Bool = False) -> Pass:
    """Return a pass after which the passes change only what the objects
    on some layers cover: three.js's `MaskPass`.

    three.js takes a scene. This takes the layers its objects are on, as
    `outline_pass` does. A `clear_mask_pass` ends the mask.

    Args:
        selection: The layers whose objects make the mask.
        inverse: Whether the passes change what the objects do not cover.

    Returns:
        The pass.
    """
    var step = Pass(MASK)
    step.mask.selection = selection
    step.mask.inverse = inverse
    return step^


def clear_mask_pass() -> Pass:
    """Return a pass after which the passes change every pixel again:
    three.js's `ClearMaskPass`.

    Returns:
        The pass.
    """
    return Pass(CLEAR_MASK)


def clear_pass(color: Color = Color(0, 0, 0, 0)) -> Pass:
    """Return a pass that clears the frame to a color: three.js's
    `ClearPass`.

    Args:
        color: The color and its alpha, in sRGB. Transparent black, as
            three.js's defaults are.

    Returns:
        The pass.
    """
    var step = Pass(CLEAR)
    step.clear_color = color
    return step^


def texture_pass(texture: TextureId, opacity: Float32 = 1.0) raises -> Pass:
    """Return a pass that adds a texture over the frame: three.js's
    `TexturePass`.

    Args:
        texture: The image, in the assets `render` is given.
        opacity: What the texture is scaled by.

    Returns:
        The pass.

    Raises:
        Error: If the texture is `NO_TEXTURE`, or the opacity is negative
            or not finite.
    """
    var step = Pass(TEXTURE)
    step.texture = texture
    step.strength = opacity
    check_pass(step)
    return step^


def lut_pass(lut: Data3DTextureId, intensity: Float32 = 1.0) raises -> Pass:
    """Return a pass that grades the frame through a color lookup table:
    three.js's `LUTPass`.

    Put it after the `output_pass`, as three.js's examples do: a `.cube`
    table maps the colors a display shows. See
    `postprocessing.effects.lut_light`.

    Args:
        lut: The table, in the assets' `data_3d_textures`; three.js's
            `lut`. `loaders.lut_cube.read_lut_cube` reads one.
        intensity: How far toward the lookup, one replacing the color:
            three.js's `intensity`.

    Returns:
        The pass.

    Raises:
        Error: If the table is `NO_DATA_3D_TEXTURE`, or the intensity is
            negative or not finite.
    """
    var step = Pass(LUT)
    step.lut = lut
    step.strength = intensity
    check_pass(step)
    return step^


def render_pixelated_pass(
    pixel_size: Int = 6,
    normal_edge_strength: Float32 = 0.3,
    depth_edge_strength: Float32 = 0.4,
) raises -> Pass:
    """Return a pass that draws the scene a pixel size smaller each way and
    shows it in blocks, with its edges drawn: three.js's
    `RenderPixelatedPass`.

    Put it where a `render_pass` goes: it draws the frame itself.

    Args:
        pixel_size: How many frame pixels one drawn texel covers each way.
        normal_edge_strength: How much an edge between two normals
            lightens.
        depth_edge_strength: How much an edge in the depth darkens.

    Returns:
        The pass.

    Raises:
        Error: Everything `check_pixelated` raises.
    """
    var step = Pass(RENDER_PIXELATED)
    step.pixelated.pixel_size = pixel_size
    step.pixelated.normal_edge_strength = normal_edge_strength
    step.pixelated.depth_edge_strength = depth_edge_strength
    check_pass(step)
    return step^


def gtao_pass(
    radius: Length = Length(0.25, METER), blend_intensity: Float32 = 1.0
) raises -> Pass:
    """Return a pass that darkens the frame by ground-truth ambient
    occlusion: three.js's `GTAOPass`.

    Put it after a `render_pass`. It draws the scene's depth and normals
    itself and darkens the frame it is given. Its other parameters are
    the fields of `gtao`.

    Args:
        radius: How far the samples reach from the surface.
        blend_intensity: How much of the occlusion darkens the frame.

    Returns:
        The pass.

    Raises:
        Error: Everything `check_gtao` raises.
    """
    var step = Pass(GTAO)
    step.gtao.radius = radius
    step.gtao.blend_intensity = blend_intensity
    check_pass(step)
    return step^


def render_transition_pass(
    first: Layers,
    second: Layers,
    texture: TextureId = NO_TEXTURE,
    mix_ratio: Float32 = 0.0,
) raises -> Pass:
    """Return a pass that draws two views of the scene and mixes them:
    three.js's `RenderTransitionPass`.

    three.js takes two scenes and two cameras. This takes two sets of
    layers, each drawn through the composer's camera, as `outline_pass`
    takes one. `render_transition` draws two scenes through two cameras.
    Put it where a `render_pass` goes.

    Args:
        first: The layers the first view shows: three.js's `sceneA`.
        second: The layers the second view shows: `sceneB`.
        texture: The texture whose red leads the mix, in the assets
            `render` is given; `NO_TEXTURE` mixes evenly, as three.js's
            `useTexture( false )` does.
        mix_ratio: Zero shows the second view and one the first.

    Returns:
        The pass.

    Raises:
        Error: Everything `check_transition` raises.
    """
    var step = Pass(RENDER_TRANSITION)
    step.first = first
    step.second = second
    step.texture = texture
    step.transition.use_texture = texture != NO_TEXTURE
    step.transition.mix_ratio = mix_ratio
    check_pass(step)
    return step^


def cube_texture_pass(
    cube: CubeTextureId, opacity: Float32 = 1.0
) raises -> Pass:
    """Return a pass that draws a cube texture as the camera sees it, over
    the frame: three.js's `CubeTexturePass`.

    Args:
        cube: The cube texture, in the assets `render` is given.
        opacity: What the cube's alpha is scaled by. Below one the cube is
            blended over the frame; at one it replaces it.

    Returns:
        The pass.

    Raises:
        Error: If the cube is `NO_CUBE_TEXTURE` or another negative id, or
            the opacity is negative or not finite.
    """
    var step = Pass(CUBE_TEXTURE)
    step.cube = cube
    step.strength = opacity
    check_pass(step)
    return step^


def save_pass() -> Pass:
    """Return a pass that keeps a copy of the frame and changes nothing:
    three.js's `SavePass`.

    `EffectComposer.saved_image` returns the copy, and a `shader_pass`
    can read it through a sampler; see `ShaderSettings.saved`.

    Returns:
        The pass.
    """
    return Pass(SAVE)


def shader_pass(
    program: NodeProgramId, input: String = "tDiffuse"
) raises -> Pass:
    """Return a pass that runs a node program over the screen: three.js's
    `ShaderPass`.

    Build the program with `NodeGraph`, or compile GLSL with
    `materials.glsl.compile_shader_material` and
    `postprocessing.shader_pass.SCREEN_VERTEX_SHADER`, and add it to the
    assets' `programs`. Set its uniforms there, as three.js sets
    `pass.uniforms`.

    Args:
        program: The program, in the assets `render` is given.
        input: The sampler uniform that reads the frame: three.js's
            `textureID`.

    Returns:
        The pass.

    Raises:
        Error: Everything `check_shader` raises.
    """
    var step = Pass(SHADER)
    step.shader.program = program
    step.shader.input = input
    check_pass(step)
    return step^


def effect_pass(effect: ShaderEffect) raises -> Pass:
    """Return a pass that runs one of eighteen of three.js's screen shaders
    with its default uniforms: a `ShaderPass` of that shader.

    Change the uniforms in the fields of `effect` afterward.

    Args:
        effect: Which shader; see `postprocessing.shaders`.

    Returns:
        The pass.

    Raises:
        Error: Everything `check_effect` raises.
    """
    var step = Pass(SHADER_EFFECT)
    step.effect = EffectSettings(effect)
    check_pass(step)
    return step^


def rgb_shift_pass(
    amount: Float32 = 0.005, angle: Angle = Angle(0.0, RADIAN)
) raises -> Pass:
    """Return a pass of three.js's `RGBShiftShader`.

    Args:
        amount: How far red and blue move apart, in texture widths.
        angle: Which way red moves.

    Returns:
        The pass.

    Raises:
        Error: Everything `check_effect` raises.
    """
    var step = effect_pass(RGB_SHIFT)
    step.effect.amount = amount
    step.effect.angle = angle
    check_pass(step)
    return step^


def brightness_contrast_pass(
    brightness: Float32 = 0.0, contrast: Float32 = 0.0
) raises -> Pass:
    """Return a pass of three.js's `BrightnessContrastShader`.

    Args:
        brightness: Added to each channel, minus one to one.
        contrast: Minus one grays, zero keeps, toward one hardens.

    Returns:
        The pass.

    Raises:
        Error: Everything `check_effect` raises.
    """
    var step = effect_pass(BRIGHTNESS_CONTRAST)
    step.effect.brightness = brightness
    step.effect.contrast = contrast
    check_pass(step)
    return step^


def hue_saturation_pass(
    hue: Float32 = 0.0, saturation: Float32 = 0.0
) raises -> Pass:
    """Return a pass of three.js's `HueSaturationShader`.

    Args:
        hue: The turn about the gray axis, in half turns, minus one to
            one.
        saturation: Minus one grays, zero keeps, up to one saturates.

    Returns:
        The pass.

    Raises:
        Error: Everything `check_effect` raises.
    """
    var step = effect_pass(HUE_SATURATION)
    step.effect.hue = hue
    step.effect.saturation = saturation
    check_pass(step)
    return step^


def color_correction_pass(
    pow_rgb: Vector3 = Vector3(2, 2, 2),
    mul_rgb: Vector3 = Vector3(1, 1, 1),
    add_rgb: Vector3 = Vector3(0, 0, 0),
) raises -> Pass:
    """Return a pass of three.js's `ColorCorrectionShader`.

    Args:
        pow_rgb: The power of each channel.
        mul_rgb: The scale of each channel.
        add_rgb: The offset of each channel, added first.

    Returns:
        The pass.

    Raises:
        Error: Everything `check_effect` raises.
    """
    var step = effect_pass(COLOR_CORRECTION)
    step.effect.pow_rgb = pow_rgb
    step.effect.mul_rgb = mul_rgb
    step.effect.add_rgb = add_rgb
    check_pass(step)
    return step^


def colorify_pass(color: Color = Color(255, 255, 255)) raises -> Pass:
    """Return a pass of three.js's `ColorifyShader`.

    Args:
        color: The tint, in sRGB.

    Returns:
        The pass.

    Raises:
        Error: Never; every color is a tint.
    """
    var step = effect_pass(COLORIFY)
    step.effect.color = color
    return step^


def bleach_bypass_pass(opacity: Float32 = 1.0) raises -> Pass:
    """Return a pass of three.js's `BleachBypassShader`.

    Args:
        opacity: How much of the bleach shows.

    Returns:
        The pass.

    Raises:
        Error: Everything `check_effect` raises.
    """
    var step = effect_pass(BLEACH_BYPASS)
    step.effect.opacity = opacity
    check_pass(step)
    return step^


def technicolor_pass() raises -> Pass:
    """Return a pass of three.js's `TechnicolorShader`.

    Returns:
        The pass.

    Raises:
        Error: Never; the defaults are valid.
    """
    return effect_pass(TECHNICOLOR)


def sobel_pass() raises -> Pass:
    """Return a pass of three.js's `SobelOperatorShader`, its `resolution`
    the frame's size.

    Returns:
        The pass.

    Raises:
        Error: Never; the defaults are valid.
    """
    return effect_pass(SOBEL)


def frei_chen_pass() raises -> Pass:
    """Return a pass of three.js's `FreiChenShader`, its `aspect` the
    frame's size.

    Returns:
        The pass.

    Raises:
        Error: Never; the defaults are valid.
    """
    return effect_pass(FREI_CHEN)


def kaleido_pass(
    sides: Float32 = 6.0, angle: Angle = Angle(0.0, RADIAN)
) raises -> Pass:
    """Return a pass of three.js's `KaleidoShader`.

    Args:
        sides: How many wedges.
        angle: How far the wedges are turned.

    Returns:
        The pass.

    Raises:
        Error: Everything `check_effect` raises.
    """
    var step = effect_pass(KALEIDO)
    step.effect.sides = sides
    step.effect.angle = angle
    check_pass(step)
    return step^


def mirror_pass(side: MirrorSide = MIRROR_RIGHT) raises -> Pass:
    """Return a pass of three.js's `MirrorShader`.

    Args:
        side: Which half is kept.

    Returns:
        The pass.

    Raises:
        Error: Everything `check_effect` raises.
    """
    var step = effect_pass(MIRROR)
    step.effect.side = side
    check_pass(step)
    return step^


def tilt_shift_pass(
    across: Bool = True,
    spread: Float32 = Float32(1.0 / 512.0),
    focus: Float32 = 0.35,
) raises -> Pass:
    """Return a pass of three.js's `HorizontalTiltShiftShader`, or of its
    `VerticalTiltShiftShader` when not `across`.

    Args:
        across: Whether the blur runs along the row.
        spread: The shader's `h` or `v`.
        focus: The shader's `r`: the texture row in focus.

    Returns:
        The pass.

    Raises:
        Error: Everything `check_effect` raises.
    """
    var step = effect_pass(VERTICAL_TILT_SHIFT)
    if across:
        step.effect.effect = HORIZONTAL_TILT_SHIFT
    step.effect.spread = spread
    step.effect.focus = focus
    check_pass(step)
    return step^


def exposure_pass(exposure: Float32 = 1.0) raises -> Pass:
    """Return a pass of three.js's `ExposureShader`.

    Args:
        exposure: What the light is scaled by.

    Returns:
        The pass.

    Raises:
        Error: Everything `check_effect` raises.
    """
    var step = effect_pass(EXPOSURE)
    step.effect.exposure = exposure
    check_pass(step)
    return step^


def gamma_correction_pass() raises -> Pass:
    """Return a pass of three.js's `GammaCorrectionShader`.

    Returns:
        The pass.

    Raises:
        Error: Never; the defaults are valid.
    """
    return effect_pass(GAMMA_CORRECTION)


def triangle_blur_pass(
    delta_u: Float32 = 1.0, delta_v: Float32 = 1.0
) raises -> Pass:
    """Return a pass of three.js's `TriangleBlurShader`, reading the frame
    as its `texture`.

    Args:
        delta_u: How far the taps reach across, in texture widths.
        delta_v: How far they reach up, in texture heights.

    Returns:
        The pass.

    Raises:
        Error: Everything `check_effect` raises.
    """
    var step = effect_pass(TRIANGLE_BLUR)
    step.effect.delta_u = delta_u
    step.effect.delta_v = delta_v
    check_pass(step)
    return step^


def normal_map_pass(
    height: Float32 = 0.05,
    resolution_x: Float32 = 512,
    resolution_y: Float32 = 512,
) raises -> Pass:
    """Return a pass of three.js's `NormalMapShader`, reading the frame's
    red as its `heightMap`.

    Args:
        height: How tall a unit of red stands.
        resolution_x: The height map's width, as three.js's `resolution`
            gives it; positive.
        resolution_y: Its height; positive.

    Returns:
        The pass.

    Raises:
        Error: Everything `check_effect` raises.
    """
    var step = effect_pass(NORMAL_MAP)
    step.effect.height = height
    step.effect.resolution_x = resolution_x
    step.effect.resolution_y = resolution_y
    check_pass(step)
    return step^


def focus_pass(
    sample_distance: Float32 = 0.94,
    wave_factor: Float32 = 0.00125,
    screen_width: Float32 = 1024,
    screen_height: Float32 = 1024,
) raises -> Pass:
    """Return a pass of three.js's `FocusShader`.

    Args:
        sample_distance: How far the taps reach, three.js's
            `sampleDistance`.
        wave_factor: How far they reach at the center, `waveFactor`.
        screen_width: The width the taps are measured against,
            `screenWidth`; positive.
        screen_height: The height, `screenHeight`; positive.

    Returns:
        The pass.

    Raises:
        Error: Everything `check_effect` raises.
    """
    var step = effect_pass(FOCUS)
    step.effect.sample_distance = sample_distance
    step.effect.wave_factor = wave_factor
    step.effect.screen_width = screen_width
    step.effect.screen_height = screen_height
    check_pass(step)
    return step^


def classic_bloom_pass(
    strength: Float32 = 1.0, kernel_size: Int = 25, sigma: Float32 = 4.0
) raises -> Pass:
    """Return a pass of three.js's classic `BloomPass`: the frame blurred
    across and then up by a Gaussian, and added back over itself.

    `bloom_pass` is three.js's `UnrealBloomPass`.

    Args:
        strength: How much of the blur is added.
        kernel_size: How many taps each blur reads; at least one.
        sigma: How far the Gaussian spreads, in taps; positive.

    Returns:
        The pass.

    Raises:
        Error: Everything `check_pass` raises.
    """
    var step = Pass(CLASSIC_BLOOM)
    step.strength = strength
    step.kernel_size = kernel_size
    step.sigma = sigma
    check_pass(step)
    return step^


def dof_mipmap_pass(
    focus: Float32 = 1.0, max_blur: Float32 = 1.0
) raises -> Pass:
    """Return a pass of three.js's `DOFMipMapShader`. Put it after a
    `render_pass`: it draws the scene's depth itself, and blurs the frame
    it is given.

    Args:
        focus: The window depth that stays sharp, zero at the near plane
            and one at the far.
        max_blur: How many mip levels a unit of depth from the focus
            blurs by, halved; not negative.

    Returns:
        The pass.

    Raises:
        Error: Everything `check_dof_mipmap` raises.
    """
    var step = Pass(DOF_MIPMAP)
    step.dof = DofMipMapSettings(focus, max_blur)
    check_pass(step)
    return step^


def bokeh2_pass(settings: Bokeh2Settings = Bokeh2Settings()) raises -> Pass:
    """Return a pass of three.js's `BokehShader2`. Put it after a
    `render_pass`: it draws the scene's depth itself, and blurs the frame
    it is given.

    Args:
        settings: The shader's uniforms and its ring and sample counts.

    Returns:
        The pass.

    Raises:
        Error: Everything `check_bokeh2` raises.
    """
    var step = Pass(BOKEH2)
    step.bokeh2 = settings
    check_pass(step)
    return step^


def gaussian_blur_pass(
    sigma: Float32 = 4,
    resolution_scale: Float32 = 1,
    premultiplied_alpha: Bool = False,
) raises -> Pass:
    """Return a pass of three.js's `gaussianBlur( frame, null, sigma )`:
    the frame blurred across and then down, at a resolution scale, and
    read back at the frame's size.

    Args:
        sigma: The blur's `sigma`; its kernel is `3 + 2 * sigma` taps each
            way.
        resolution_scale: The size the blur works at, as a share of the
            frame's; positive.
        premultiplied_alpha: Whether the blur works on premultiplied
            light, three.js's `premultipliedAlpha`.

    Returns:
        The pass. Its `display.direction_x` and `direction_y` are the
        node's `directionNode`, one each.

    Raises:
        Error: Everything `check_display` raises.
    """
    var step = Pass(GAUSSIAN_BLUR)
    step.display.sigma = sigma
    step.display.resolution_scale = resolution_scale
    step.display.premultiplied_alpha = premultiplied_alpha
    check_pass(step)
    return step^


def motion_blur_pass(amount: Float32 = 1, samples: Int = 16) raises -> Pass:
    """Return a pass of three.js's `motionBlur`, over the frame's velocity
    attachment scaled by `amount`: three.js's example's
    `motionBlur(beauty, velocity.mul(blurAmount))`. The composer's frame
    gets a velocity attachment while the pass is enabled.

    Args:
        amount: What the velocity is scaled by, `blurAmount`.
        samples: How many taps each pixel takes, `numSamples`.

    Returns:
        The pass.

    Raises:
        Error: Everything `check_display` raises.
    """
    var step = Pass(MOTION_BLUR)
    step.display.motion_amount = amount
    step.display.motion_samples = samples
    check_pass(step)
    return step^


def ssr_node_pass(
    max_distance: Length = Length(1, METER),
    thickness: Length = Length(0.1, METER),
    intensity: Float32 = 1,
    quality: Float32 = 0.5,
    blur_quality: Int = 2,
    use_roughness: Bool = True,
    stochastic: Bool = False,
    denoise: Bool = False,
    environment: Optional[EquirectEnvironment] = None,
    multi_bounce: Bool = False,
    denoiser: PassDenoiser = RECURRENT_DENOISER,
) raises -> Pass:
    """Return a pass of three.js's `ssr`, added over the frame as the SSR
    examples add it. The composer's frame gets a normal attachment and a
    metalness attachment while the pass is enabled, and a velocity
    attachment too when it denoises or has more than one bounce.

    A pass that denoises runs the loop of three.js's stochastic SSR
    examples. The raw reflections go through `TemporalReprojectNode` and
    then `RecurrentDenoiseNode`, in their specular mode, with the coverage
    in alpha and the hit distances beside it. The denoised result is the
    next frame's history. The pass keeps the denoiser's settings in
    `temporal_denoise`.

    Args:
        max_distance: How far a ray reaches, `maxDistance`.
        thickness: How far from the ray a surface is hit, `thickness`.
        intensity: What the reflections are scaled by, `intensity`.
        quality: The share of a pixel's steps the march takes, `quality`.
        blur_quality: The roughness blur's reach, `blurQuality`.
        use_roughness: Whether the roughness blurs the reflections, as the
            example's `roughnessNode` does. A stochastic pass does not
            blur.
        stochastic: Whether each ray is drawn from the GGX lobe,
            `stochastic`.
        denoise: Whether the stochastic reflections run through the two
            denoise nodes first.
        environment: The map that fills the part of a stochastic ray that
            has no coverage, or none.
        multi_bounce: Whether the rays read the last finished frame with
            its reflections, as the mirror SSR example's
            `reprojectedBeauty` gives it. The first frame then has no
            reflections. The pass keeps that frame in `beauty`.
        denoiser: Which denoiser a pass that denoises runs. With
            `SVGF_DENOISER` it is r188's `temporalDenoise` with
            `coverage`, by the settings in `svgf`.

    Returns:
        The pass.

    Raises:
        Error: Everything `check_ssr_node` raises.
    """
    var step = Pass(SSR_NODE)
    step.ssr_node.max_distance = max_distance
    step.ssr_node.thickness = thickness
    step.ssr_node.intensity = intensity
    step.ssr_node.quality = quality
    step.ssr_node.blur_quality = blur_quality
    step.ssr_node.use_roughness = use_roughness
    step.ssr_node.stochastic = stochastic
    step.ssr_node.denoise = denoise
    step.ssr_node.multi_bounce = multi_bounce
    step.ssr_environment = environment.copy()
    # The stochastic SSR examples' nodes: specular, with the coverage in
    # alpha. Only a pass that denoises reads them.
    step.denoiser = denoiser
    step.svgf.alpha = COVERAGE_ALPHA
    step.temporal_denoise.mode = SPECULAR_DENOISE
    step.temporal_denoise.alpha_source = NO_ALPHA
    check_pass(step)
    return step^


def dof_pass(
    focus_distance: Length = Length(1, METER),
    focal_length: Length = Length(1, METER),
    bokeh_scale: Float32 = 1,
) raises -> Pass:
    """Return a pass of three.js's `dof`, over the frame and its depth.

    Args:
        focus_distance: How far from the camera the focus is,
            `focusDistance`.
        focal_length: How far from the focus the blur is whole,
            `focalLength`.
        bokeh_scale: How wide the bokeh is, in pixels, `bokehScale`.

    Returns:
        The pass.

    Raises:
        Error: Everything `check_display` raises.
    """
    var step = Pass(DOF)
    step.display.focus_distance = focus_distance
    step.display.focal_length = focal_length
    step.display.bokeh_scale = bokeh_scale
    check_pass(step)
    return step^


def denoise_pass(
    luma_phi: Float32 = 5,
    depth_phi: Float32 = 5,
    normal_phi: Float32 = 5,
    radius: Float32 = 5,
    seed: Int = 1,
) raises -> Pass:
    """Return a pass of three.js's `DenoiseNode` over the frame, with the
    frame's depth and normals. The composer's frame gets a normal
    attachment while the pass is enabled.

    Args:
        luma_phi: How unlike in luminance a tap may be, `lumaPhi`.
        depth_phi: How far along the normal, `depthPhi`.
        normal_phi: How sharply the normals must agree, `normalPhi`.
        radius: How far the outermost tap is, in pixels, `radius`.
        seed: The seed of the noise that turns the taps.

    Returns:
        The pass.

    Raises:
        Error: Everything `check_denoise` raises.
    """
    var step = Pass(DENOISE)
    step.denoise.luma_phi = luma_phi
    step.denoise.depth_phi = depth_phi
    step.denoise.normal_phi = normal_phi
    step.denoise.radius = radius
    step.denoise.seed = seed
    check_pass(step)
    return step^


def svgf_pass(
    quality: SvgfQuality = FAST_SVGF,
    temporal: Bool = True,
    max_frames: Float32 = 8,
    luminance_phi: Float32 = 3,
) raises -> Pass:
    """Return a pass of three.js r188's `temporalDenoise`, or `denoise`,
    over the frame. The composer draws its frame with a normal attachment
    while the pass is on, and with a velocity attachment too when the pass
    mixes the frames. A pixel with no surface, and every alpha, is kept.

    Args:
        quality: `quality`: `FAST_SVGF`, or `QUALITY_SVGF` for one more
            pass that fits a plane.
        temporal: Whether each frame is mixed into the last ones, which
            the pass keeps in `svgf_history`.
        max_frames: The longest history, `maxFrames`.
        luminance_phi: How many standard deviations of the noise two
            pixels may differ by, `luminancePhi`.

    Returns:
        The pass.

    Raises:
        Error: Everything `check_svgf` raises.
    """
    var step = Pass(SVGF)
    step.svgf.quality = quality
    step.svgf.max_frames = max_frames
    step.svgf.luminance_phi = luminance_phi
    step.svgf_temporal = temporal
    check_pass(step)
    return step^


def traa_pass(
    depth_threshold: Float32 = 0.0005,
    edge_depth_diff: Float32 = 0.001,
    max_velocity_length: Float32 = 128,
    use_subpixel_correction: Bool = True,
) raises -> Pass:
    """Return a pass of three.js's `TRAANode`, with the scene pass it reads:
    it draws the scene itself, as a TAA pass does. Put it where a render
    pass would go.

    Args:
        depth_threshold: How much nearer the last frame's surface may be
            before a pixel counts as uncovered, `depthThreshold`.
        edge_depth_diff: How far apart the depths are at an edge,
            `edgeDepthDiff`.
        max_velocity_length: The motion, in pixels, at which the new frame
            takes over, `maxVelocityLength`.
        use_subpixel_correction: Whether a velocity that is a fraction of
            a pixel weighs the new frame up, `useSubpixelCorrection`.

    Returns:
        The pass.

    Raises:
        Error: Everything `check_traa` raises.
    """
    var step = Pass(TRAA)
    step.traa.depth_threshold = depth_threshold
    step.traa.edge_depth_diff = edge_depth_diff
    step.traa.max_velocity_length = max_velocity_length
    step.traa.use_subpixel_correction = use_subpixel_correction
    check_pass(step)
    return step^


def sharpen_pass(
    sharpness: Float32 = 0.2, denoise: Bool = False
) raises -> Pass:
    """Return a pass of three.js's `sharpen`, robust contrast-adaptive
    sharpening over the frame.

    Args:
        sharpness: Zero sharpens most, two hardly at all, `sharpness`.
        denoise: Whether the sharpening is weighed down where the frame is
            noisy, `denoise`.

    Returns:
        The pass.

    Raises:
        Error: Everything `check_upscale` raises.
    """
    var step = Pass(SHARPEN)
    step.upscale.sharpness = sharpness
    step.upscale.denoise = denoise
    check_pass(step)
    return step^


def fsr1_pass(
    sharpness: Float32 = 0.2,
    denoise: Bool = False,
    resolution_scale: Float32 = 1,
) raises -> Pass:
    """Return a pass of three.js's `fsr1`: the frame read at a resolution
    scale, upsampled to its size by EASU, and sharpened by RCAS.

    Args:
        sharpness: RCAS's `sharpness`.
        denoise: RCAS's `denoise`.
        resolution_scale: The share of the frame's size the input is read
            at, as the scene pass before it would draw it.

    Returns:
        The pass.

    Raises:
        Error: Everything `check_upscale` raises.
    """
    var step = Pass(FSR1)
    step.upscale.sharpness = sharpness
    step.upscale.denoise = denoise
    step.upscale.resolution_scale = resolution_scale
    check_pass(step)
    return step^


def taau_pass(
    resolution_scale: Float32 = 0.5,
    depth_threshold: Float32 = 0.0005,
    edge_depth_diff: Float32 = 0.001,
    max_velocity_length: Float32 = 128,
    current_frame_weight: Float32 = 0.025,
) raises -> Pass:
    """Return a pass of three.js's `TAAUNode` with the scene pass it reads:
    it draws the scene at the resolution scale itself. Put it where a
    render pass would go.

    Args:
        resolution_scale: The share of the frame's size the scene is drawn
            at.
        depth_threshold: `depthThreshold`.
        edge_depth_diff: `edgeDepthDiff`.
        max_velocity_length: `maxVelocityLength`.
        current_frame_weight: `currentFrameWeight`.

    Returns:
        The pass.

    Raises:
        Error: Everything `check_taau` raises.
    """
    var step = Pass(TAAU)
    step.taau.resolution_scale = resolution_scale
    step.taau.depth_threshold = depth_threshold
    step.taau.edge_depth_diff = edge_depth_diff
    step.taau.max_velocity_length = max_velocity_length
    step.taau.current_frame_weight = current_frame_weight
    check_pass(step)
    return step^


def crt_pass(
    curvature: Float32 = 0.1,
    bleeding: Float32 = 0.002,
    scanline_intensity: Float32 = 0.3,
    scanline_count: Float32 = 240,
    scanline_speed: Float32 = 0,
    vignette_intensity: Float32 = 0.4,
    vignette_smoothness: Float32 = 0.5,
) raises -> Pass:
    """Return a pass of three.js's `CRT.js`: `barrelUV`, `colorBleeding`,
    `scanlines`, `vignette` and `barrelMask` over the frame. The composer
    moves its clock on by each frame's time.

    Args:
        curvature: `barrelUV`'s `curvature`.
        bleeding: `colorBleeding`'s `amount`.
        scanline_intensity: `scanlines`' `intensity`.
        scanline_count: `scanlines`' `count`.
        scanline_speed: `scanlines`' `speed`.
        vignette_intensity: `vignette`'s `intensity`.
        vignette_smoothness: `vignette`'s `smoothness`.

    Returns:
        The pass.

    Raises:
        Error: Everything `check_filters` raises.
    """
    var step = Pass(CRT)
    step.filters.curvature = curvature
    step.filters.bleeding = bleeding
    step.filters.scanline_intensity = scanline_intensity
    step.filters.scanline_count = scanline_count
    step.filters.scanline_speed = scanline_speed
    step.filters.vignette_intensity = vignette_intensity
    step.filters.vignette_smoothness = vignette_smoothness
    check_pass(step)
    return step^


def radial_blur_pass(
    center_u: Float32 = 0.5,
    center_v: Float32 = 0.5,
    weight: Float32 = 0.9,
    decay: Float32 = 0.95,
    count: Int = 32,
    exposure: Float32 = 5,
    premultiplied_alpha: Bool = False,
) raises -> Pass:
    """Return a pass of three.js's `radialBlur` over the frame.

    Args:
        center_u: The center across, `center.x`.
        center_v: The center down from the top, `center.y`.
        weight: The first tap's weight, `weight`.
        decay: What each tap's weight is scaled by, `decay`.
        count: How many taps, `count`.
        exposure: What the blur is scaled by, `exposure`.
        premultiplied_alpha: Whether the blur works on premultiplied
            light, `premultipliedAlpha`.

    Returns:
        The pass.

    Raises:
        Error: Everything `check_filters` raises.
    """
    var step = Pass(RADIAL_BLUR)
    step.filters.center_u = center_u
    step.filters.center_v = center_v
    step.filters.weight = weight
    step.filters.decay = decay
    step.filters.count = count
    step.filters.exposure = exposure
    step.filters.premultiplied_alpha = premultiplied_alpha
    check_pass(step)
    return step^


def bilateral_blur_pass(
    direction: Float32 = 1, sigma: Float32 = 4, sigma_color: Float32 = 0.1
) raises -> Pass:
    """Return a pass of three.js's `bilateralBlur` over the frame.

    Args:
        direction: What each pass's step is scaled by, `directionNode`.
        sigma: The spatial Gaussian's `sigma`.
        sigma_color: The luminance Gaussian's `sigmaColor`.

    Returns:
        The pass.

    Raises:
        Error: Everything `check_filters` raises.
    """
    var step = Pass(BILATERAL_BLUR)
    step.filters.direction = direction
    step.filters.sigma = sigma
    step.filters.sigma_color = sigma_color
    check_pass(step)
    return step^


def depth_aware_blur_pass(
    sharpness: Float32 = 2, radius: Length = Length(1, METER)
) raises -> Pass:
    """Return a pass of three.js's `depthAwareBlur`, across and then down,
    over the frame's red, green and blue.

    Args:
        sharpness: How strongly a depth step stops the blur, `sharpness`.
        radius: The depth the step is measured against, `radius`.

    Returns:
        The pass.

    Raises:
        Error: Everything `check_filters` raises.
    """
    var step = Pass(DEPTH_AWARE_BLUR)
    step.filters.sharpness = sharpness
    step.filters.radius = radius
    check_pass(step)
    return step^


def depth_aware_blend_pass(
    texture: TextureId,
    blend_color: Color = Color(255, 255, 255),
    edge_radius: Int = 2,
    edge_strength: Float32 = 2,
) raises -> Pass:
    """Return a pass of three.js's `depthAwareBlend`: a color mixed over the
    frame by a blend texture's red.

    Args:
        texture: The blend texture, in the assets `render` is given.
        blend_color: The color, in sRGB, `blendColor`.
        edge_radius: How far the edge search reaches, in pixels,
            `edgeRadius`.
        edge_strength: How far the read is pushed off an edge,
            `edgeStrength`.

    Returns:
        The pass.

    Raises:
        Error: If the texture is `NO_TEXTURE`, and everything
            `check_filters` raises.
    """
    var step = Pass(DEPTH_AWARE_BLEND)
    var linear = FloatColor(srgb=blend_color)
    step.texture = texture
    step.filters.blend_r = linear.r
    step.filters.blend_g = linear.g
    step.filters.blend_b = linear.b
    step.filters.edge_radius = edge_radius
    step.filters.edge_strength = edge_strength
    check_pass(step)
    return step^


def gtao_node_pass(
    radius: Length = Length(0.25, METER),
    thickness: Length = Length(1.0, METER),
    samples: Int = 16,
    resolution_scale: Float32 = 1,
    use_temporal_filtering: Bool = False,
) raises -> Pass:
    """Return a pass that darkens the frame by ground-truth ambient
    occlusion: three.js's `GTAONode`.

    Put it after a `render_pass`. It reads the frame's own depth and
    normals, and the composer draws its frame with a normal attachment
    while the pass is on. `gtao_pass` is the older `GTAOPass`, which draws
    the scene again and denoises.

    Args:
        radius: How far the samples reach from the surface.
        thickness: How far in depth a sample may lie from the surface.
        samples: How many samples a pixel takes, over all its slices.
        resolution_scale: The occlusion's size, as a share of the frame's.
        use_temporal_filtering: Whether the slices turn from frame to
            frame, for a `traa_pass` after it to average.

    Returns:
        The pass.

    Raises:
        Error: Everything `check_gtao_node` raises.
    """
    var step = Pass(GTAO_NODE)
    step.gtao_node.radius = radius
    step.gtao_node.thickness = thickness
    step.gtao_node.samples = samples
    step.gtao_node.resolution_scale = resolution_scale
    step.gtao_node.use_temporal_filtering = use_temporal_filtering
    check_pass(step)
    return step^


def ssgi_pass(
    slice_count: Int = 1,
    step_count: Int = 12,
    ao_intensity: Float32 = 1,
    gi_intensity: Float32 = 10,
    radius: Float32 = 12,
    thickness: Length = Length(1, METER),
    denoise: Bool = False,
    resolution_scale: Float32 = 1,
    denoiser: PassDenoiser = RECURRENT_DENOISER,
) raises -> Pass:
    """Return a pass of three.js's `ssgi`, mixed into the frame. The
    composer draws its frame with a normal attachment while the pass is
    on, and with a velocity attachment too when it denoises.

    Args:
        slice_count: `sliceCount`.
        step_count: `stepCount`.
        ao_intensity: `aoIntensity`.
        gi_intensity: `giIntensity`.
        radius: `radius`.
        thickness: `thickness`.
        denoise: Whether the raw signal runs through a denoiser first.
        resolution_scale: `resolutionScale`, in (0, 1]: the signal's size,
            as a share of the frame's.
        denoiser: Which denoiser a pass that denoises runs:
            `TemporalReprojectNode` and `RecurrentDenoiseNode`, or with
            `SVGF_DENOISER` r188's `temporalDenoise` with `alpha`, as the
            ball pool example runs it, by the settings in `svgf`.

    Returns:
        The pass.

    Raises:
        Error: Everything `check_ssgi` raises.
    """
    var step = Pass(SSGI)
    step.ssgi.slice_count = slice_count
    step.ssgi.step_count = step_count
    step.ssgi.ao_intensity = ao_intensity
    step.ssgi.gi_intensity = gi_intensity
    step.ssgi.radius = radius
    step.ssgi.thickness = thickness
    step.ssgi.denoise = denoise
    step.denoiser = denoiser
    step.svgf.alpha = SIGNAL_ALPHA
    step.ssgi.resolution_scale = resolution_scale
    check_pass(step)
    return step^


def sss_pass(
    light: LightIndex = LightIndex(0),
    max_distance: Length = Length(0.1, METER),
    thickness: Length = Length(0.01, METER),
    shadow_intensity: Float32 = 1,
    quality: Float32 = 0.5,
) raises -> Pass:
    """Return a pass of three.js's `sss`, multiplied into the frame.

    Args:
        light: The main light, one of the scene's `lights`.
        max_distance: How far the ray walks, `maxDistance`.
        thickness: How far behind the depth a hit may be, `thickness`.
        shadow_intensity: How dark a shadow is, `shadowIntensity`.
        quality: The share of a pixel's steps the walk takes, `quality`.

    Returns:
        The pass.

    Raises:
        Error: Everything `check_sss` raises.
    """
    var step = Pass(SSS)
    step.sss.light = light
    step.sss.max_distance = max_distance
    step.sss.thickness = thickness
    step.sss.shadow_intensity = shadow_intensity
    step.sss.quality = quality
    check_pass(step)
    return step^


def oit_pass() raises -> Pass:
    """Return a pass of three.js's `oitPass`: the scene drawn with its
    transparent objects weighed in any order. Put it where a render pass
    would go.

    Returns:
        The pass.

    Raises:
        Error: Never for this kind; `check_pass` runs as for every pass.
    """
    var step = Pass(OIT)
    check_pass(step)
    return step^


def retro_pass(resolution_scale: Float32 = 0.25) raises -> Pass:
    """Return a pass of three.js's `retroPass`: the scene drawn small with
    its corners snapped to its pixels. Put it where a render pass would
    go.

    Args:
        resolution_scale: The share of the frame's size the scene is drawn
            at.

    Returns:
        The pass.

    Raises:
        Error: Everything `check_retro` raises.
    """
    var step = Pass(RETRO)
    step.retro.resolution_scale = resolution_scale
    check_pass(step)
    return step^


def box_blur_pass(
    size: Int = 1, separation: Int = 1, premultiplied_alpha: Bool = False
) raises -> Pass:
    """Return a pass of three.js's `boxBlur`.

    Args:
        size: How many taps each way from the pixel.
        separation: How many pixels apart the taps are; at least one is
            used.
        premultiplied_alpha: Whether the blur works on premultiplied
            light.

    Returns:
        The pass.

    Raises:
        Error: Everything `check_display` raises.
    """
    var step = Pass(BOX_BLUR)
    step.display.size = size
    step.display.separation = separation
    step.display.premultiplied_alpha = premultiplied_alpha
    check_pass(step)
    return step^


def hash_blur_pass(
    blur_amount: Float32 = 0.1,
    repeats: Int = 45,
    premultiplied_alpha: Bool = False,
) raises -> Pass:
    """Return a pass of three.js's `hashBlur`.

    Args:
        blur_amount: How far the taps reach, `bluramount`.
        repeats: How many taps, `repeats`; at least one.
        premultiplied_alpha: Whether the blur works on premultiplied
            light.

    Returns:
        The pass.

    Raises:
        Error: Everything `check_display` raises.
    """
    var step = Pass(HASH_BLUR)
    step.display.blur_amount = blur_amount
    step.display.repeats = repeats
    step.display.premultiplied_alpha = premultiplied_alpha
    check_pass(step)
    return step^


def chromatic_aberration_pass(
    strength: Float32 = 1,
    center_u: Float32 = 0.5,
    center_v: Float32 = 0.5,
    scale: Float32 = 1.1,
) raises -> Pass:
    """Return a pass of three.js's `chromaticAberration`.

    Args:
        strength: How far the channels part.
        center_u: The center the channels part from, across.
        center_v: The center, up.
        scale: How much the red is scaled out and the blue in.

    Returns:
        The pass.

    Raises:
        Error: Everything `check_display` raises.
    """
    var step = Pass(CHROMATIC_ABERRATION)
    step.display.strength = strength
    step.display.center_u = center_u
    step.display.center_v = center_v
    step.display.scale = scale
    check_pass(step)
    return step^


def anamorphic_pass(
    threshold: Float32 = 0.9, scale: Float32 = 3, samples: Int = 32
) raises -> Pass:
    """Return a pass that adds three.js's `anamorphic` to the frame.

    Args:
        threshold: The luminance the streak starts above.
        scale: How many pixels apart the streak's taps are.
        samples: How many taps; at least two.

    Returns:
        The pass. Its `display.resolution_scale` is the node's
        `resolutionScale`, one.

    Raises:
        Error: Everything `check_display` raises.
    """
    var step = Pass(ANAMORPHIC)
    step.display.threshold = threshold
    step.display.anamorphic_scale = scale
    step.display.samples = samples
    check_pass(step)
    return step^


def lensflare_pass(
    threshold: Float32 = 0.5,
    ghost_samples: Int = 4,
    ghost_spacing: Float32 = 0.25,
    ghost_attenuation: Float32 = 25,
    down_sample_ratio: Float32 = 4,
) raises -> Pass:
    """Return a pass that adds three.js's `lensflare` to the frame.

    Args:
        threshold: The light the ghosts start above.
        ghost_samples: How many ghosts.
        ghost_spacing: How far apart they are.
        ghost_attenuation: How fast a ghost fades from the center.
        down_sample_ratio: How many times smaller the flare is drawn;
            positive.

    Returns:
        The pass. Its `display.ghost_tint_r`, `_g` and `_b` are the node's
        `ghostTint`, white.

    Raises:
        Error: Everything `check_display` raises.
    """
    var step = Pass(LENSFLARE)
    step.display.flare_threshold = threshold
    step.display.ghost_samples = ghost_samples
    step.display.ghost_spacing = ghost_spacing
    step.display.ghost_attenuation = ghost_attenuation
    step.display.down_sample_ratio = down_sample_ratio
    check_pass(step)
    return step^


def god_rays_pass(
    sun: Vector3, intensity: Float32 = 0.69, fake_sun: Bool = False
) raises -> Pass:
    """Return a pass that lays god rays from a sun over the frame:
    three.js's god-rays example, `GodRaysShader`'s four shaders.

    Put it after a `render_pass`. It draws the scene's depth itself. The
    other settings are the fields of `god_rays`.

    Args:
        sun: Where the sun is, in the world.
        intensity: How much the rays add: `fGodRayIntensity`.
        fake_sun: Whether to paint a glow about the sun behind the scene.

    Returns:
        The pass.

    Raises:
        Error: Everything `check_god_rays` raises.
    """
    var step = Pass(GOD_RAYS)
    step.god_rays.sun = sun
    step.god_rays.intensity = intensity
    step.god_rays.fake_sun = fake_sun
    check_pass(step)
    return step^


struct TaaMemory(Copyable, Movable):
    """What a TAA pass keeps between frames: three.js's `_holdRenderTarget`
    and `_sampleRenderTarget`.
    """

    # The frame drawn when accumulation started, which fills in for the
    # samples not in yet.
    var hold: List[FloatColor]
    # Which of its pixels held data.
    var hold_data: List[Bool]
    # Its depths.
    var hold_depth: List[Float32]
    # The samples drawn so far, each weighted by one in 32.
    var sum: List[FloatColor]

    def __init__(out self):
        """Start with nothing held."""
        self.hold = List[FloatColor]()
        self.hold_data = List[Bool]()
        self.hold_depth = List[Float32]()
        self.sum = List[FloatColor]()


struct EffectComposer(Movable):
    """The passes a frame goes through, in order: three.js's
    `EffectComposer`.

    ```
    var composer = EffectComposer()
    composer.add_pass(render_pass())
    composer.add_pass(bloom_pass(1.5, 0.4, 0.85))
    composer.add_pass(output_pass())
    var image = composer.render(renderer, scene, assets, camera)
    ```
    """

    var passes: List[Pass]
    # What an afterimage pass saw last, one entry per pass and empty for
    # every other kind and before the first frame.
    var memories: List[List[FloatColor]]
    # What a TAA pass has accumulated, one entry per pass and empty for
    # every other kind and before the first frame.
    var accumulations: List[TaaMemory]

    def __init__(out self):
        """Start with no passes."""
        self.passes = List[Pass]()
        self.memories = List[List[FloatColor]]()
        self.accumulations = List[TaaMemory]()

    def add_pass(mut self, var step: Pass) raises:
        """Append a pass: three.js's `addPass`.

        Args:
            step: The pass.

        Raises:
            Error: Everything `check_pass` raises.
        """
        check_pass(step)
        self.passes.append(step^)
        self.memories.append(List[FloatColor]())
        self.accumulations.append(TaaMemory())

    def insert_pass(mut self, var step: Pass, index: Int) raises:
        """Put a pass before the one at `index`: three.js's `insertPass`.

        Args:
            step: The pass.
            index: Where it goes, zero through the count.

        Raises:
            Error: Everything `check_pass` raises, or if the index is
                outside zero through the count.
        """
        check_pass(step)
        if index < 0 or index > len(self.passes):
            raise Error("A pass is inserted at zero through the count")
        self.passes.insert(index, step^)
        self.memories.insert(index, List[FloatColor]())
        self.accumulations.insert(index, TaaMemory())

    def _require_pass(self, index: Int) raises:
        """Refuse a pass index the composer does not have.

        Nothing. The call returns when the index names a pass.

        Args:
            index: Which pass.

        Raises:
            Error: If the index is outside the passes.
        """
        require_index_in_count(
            index, len(self.passes), "There is no pass at that index"
        )

    def remove_pass(mut self, index: Int) raises:
        """Take a pass out: three.js's `removePass`.

        Args:
            index: Which, in order.

        Raises:
            Error: If the index is outside the passes.
        """
        self._require_pass(index)
        _ = self.passes.pop(index)
        _ = self.memories.pop(index)
        _ = self.accumulations.pop(index)

    def pass_count(self) -> Int:
        """Return how many passes there are."""
        return len(self.passes)

    def saved_image(self, index: Int) raises -> List[FloatColor]:
        """Return the copy of the frame a save pass kept: three.js's
        `SavePass.renderTarget`.

        Args:
            index: Which pass, in order.

        Returns:
            The light, premultiplied, row by row from the top. Empty before
            the pass has run.

        Raises:
            Error: If the index names no save pass.
        """
        self._require_pass(index)
        if self.passes[index].kind != SAVE:
            raise Error("Only a save pass keeps an image")
        if index >= len(self.memories):
            return List[FloatColor]()
        return self.memories[index].copy()

    def _saved_for(self, shader: ShaderSettings) raises -> List[FloatColor]:
        """Return the image a shader pass's saved sampler reads, or none
        when it names no sampler."""
        if shader.saved.byte_length() == 0:
            return List[FloatColor]()
        return self.saved_image(shader.saved_pass)

    def fit_memories(mut self):
        """Give every pass a memory and an accumulation, and drop the ones
        past the last pass.

        `passes` is an open list, so a pass can be appended or popped
        without `add_pass` or `remove_pass`. Then the lists fall out of
        step, and a pass would read a memory past their end. `render`
        calls this first. A new memory is empty, as `add_pass` makes it.
        """
        while len(self.memories) < len(self.passes):
            self.memories.append(List[FloatColor]())
        while len(self.accumulations) < len(self.passes):
            self.accumulations.append(TaaMemory())
        while len(self.memories) > len(self.passes):
            _ = self.memories.pop()
        while len(self.accumulations) > len(self.passes):
            _ = self.accumulations.pop()

    def reset(mut self):
        """Forget what every afterimage pass saw, so the next frame
        starts a fresh trail: three.js's `reset`. Every TAA pass forgets
        its samples too, and starts accumulating again.
        """
        for index in range(len(self.memories)):
            self.memories[index] = List[FloatColor]()
            self.accumulations[index] = TaaMemory()

    def render[
        C: Camera
    ](
        mut self,
        renderer: Renderer,
        scene: Scene,
        assets: Assets,
        camera: C,
        delta_time: Float32 = 0.0,
    ) raises -> Framebuffer:
        """Run every enabled pass in order on one frame and return it:
        three.js's `render`.

        The frame starts cleared to the renderer's background. A render
        pass draws the scene into it, through the renderer's antialias
        when that is on. Every other pass reads and writes the light. The
        frame is resolved once at the end, through no curve: an
        `output_pass` is where the renderer's curve is applied.

        Args:
            renderer: What a render pass draws with, and whose size,
                background, workers and curve the frame takes.
            scene: The transform hierarchy, and the meshes and lights in it.
            assets: The geometry, materials and textures the meshes name.
            camera: The camera a render pass projects through.
            delta_time: How many seconds since the last frame, which
                advances each film pass's grain. Zero holds the grain.

        Returns:
            The rendered image.

        Raises:
            Error: Everything `check_pass` raises for a pass changed since
                it was added, everything `Renderer.render_into` raises,
                if a texture or a table a pass names is not in the assets
                or fails its `validate`, or if the frame time is negative
                or not finite.
        """
        check_frame_time(delta_time)
        self.fit_memories()
        # A frame with a normal attachment when a screen-space pass reads
        # normals, so the render that fills it leaves them in the same
        # pass, as three.js's multiple render targets would. See
        # `postprocessing.screen_space`.
        var outputs = frame_outputs(self.passes)
        var frame = RenderTarget(
            renderer.width,
            renderer.height,
            renderer.background,
            outputs=outputs,
        )
        # Whether a mask pass has run with no clear mask pass after it:
        # three.js's `maskActive`.
        var mask_active = False
        for index in range(len(self.passes)):
            check_pass(self.passes[index])
            if not self.passes[index].enabled:
                continue
            var kind = self.passes[index].kind
            if kind == CLEAR_MASK:
                mask_active = False
                continue
            if kind == MASK:
                self.run_step(
                    index, frame, renderer, scene, assets, camera, delta_time
                )
                mask_active = True
                continue
            var saved = FrameCopy()
            if mask_active:
                saved = FrameCopy(frame)
            self.run_step(
                index, frame, renderer, scene, assets, camera, delta_time
            )
            if mask_active:
                keep_outside_mask(frame, saved)
        return frame.resolve(
            renderer.workers,
            NO_TONE_MAPPING,
            1.0,
            output=renderer.output_encoding(),
        )

    def run_step[
        C: Camera
    ](
        mut self,
        index: Int,
        mut frame: RenderTarget,
        renderer: Renderer,
        scene: Scene,
        assets: Assets,
        camera: C,
        delta_time: Float32,
    ) raises:
        """Run one pass on the host, as `render` runs it, less the mask's
        bookkeeping: `render` saves the frame before a pass inside a mask
        and puts back what the mask keeps after it.

        The GPU backend runs this for a pass it has no kernel for, on a
        frame it has read back; see `render.gpu.GpuComposer`.

        Args:
            index: Which pass, in order.
            frame: The frame, changed in place.
            renderer: What a pass draws with.
            scene: The transform hierarchy, and the meshes and lights in it.
            assets: The geometry, materials and textures the meshes name.
            camera: The camera a pass projects through.
            delta_time: How many seconds since the last frame.

        Raises:
            Error: If `index` names no pass, everything
                `Renderer.render_into` raises, or if a texture or a table
                a pass names is not in the assets or fails its `validate`.
        """
        require_index_in_count(
            index,
            len(self.passes),
            "A composer step must name one of its passes",
        )
        # `passes` is open, so a pass appended since the last `render` has
        # no memory yet. `render` fits them too; a step run alone must.
        self.fit_memories()
        ref step = self.passes[index]
        # A data pixel is stored straight, and every pass that reads the
        # frame as light reads it premultiplied. See `reads_frame_as_light`.
        var wraps = reads_frame_as_light(step.kind)
        if wraps:
            _premultiply_data(frame)
        self._dispatch(
            index, frame, renderer, scene, assets, camera, delta_time
        )
        if wraps:
            _store_data_straight(frame)

    def _dispatch[
        C: Camera
    ](
        mut self,
        index: Int,
        mut frame: RenderTarget,
        renderer: Renderer,
        scene: Scene,
        assets: Assets,
        camera: C,
        delta_time: Float32,
    ) raises:
        """Run one pass on the host, on a frame whose data pixels are
        premultiplied if `reads_frame_as_light` says the pass reads light.
        """
        ref step = self.passes[index]
        if step.kind == MASK:
            _mask(frame, step, renderer, scene, assets, camera)
        elif step.kind == CLEAR_MASK:
            # Nothing to draw: `render` turns the mask off.
            pass
        elif step.kind == RENDER:
            _render_step(frame, renderer, scene, assets, camera, step)
        elif step.kind == COPY:
            copy_light(frame, step.strength)
        elif step.kind == BLUR:
            blur_light(frame, step.radius)
        elif step.kind == BLOOM:
            bloom_light(frame, step.strength, step.radius, step.threshold)
        elif step.kind == FILM:
            self.passes[index].time += delta_time
            film_light(
                frame,
                step.strength,
                step.grayscale,
                self.passes[index].time,
            )
        elif step.kind == DOT_SCREEN:
            dot_screen_light(frame, step.center, step.angle, step.scale)
        elif step.kind == SEPIA:
            sepia_light(frame, step.strength)
        elif step.kind == VIGNETTE:
            vignette_light(frame, step.offset, step.strength)
        elif step.kind == LUMINOSITY:
            luminosity_light(frame)
        elif step.kind == AFTERIMAGE:
            afterimage_light(frame, self.memories[index], step.strength)
        elif step.kind == FXAA:
            fxaa_light(frame)
        elif step.kind == SMAA:
            smaa_light(frame)
        elif step.kind == SSAA_RENDER:
            frame = supersample(
                _cleared_renderer(renderer, step),
                scene,
                assets,
                camera,
                step.sample_level,
                step.unbiased,
            )
        elif step.kind == SSAO:
            # The draw stores its data pixels straight again.
            _draw(frame, renderer, scene, assets, camera)
            _premultiply_data(frame)
            ssao_light(frame, _depth_view(frame, camera), step.ssao)
        elif step.kind == SAO:
            # The normals the SAO reads, as `render`'s frame carries them,
            # and no velocity: a second frame would move the history on.
            var drawn = RenderTarget(
                renderer.width,
                renderer.height,
                renderer.background,
                outputs=[OUTPUT_COLOR, OUTPUT_NORMAL],
            )
            _draw(drawn, renderer, scene, assets, camera)
            # three.js draws a fresh `randomSeed` every frame.
            var random = SeededRandom(step.sao.seed)
            var random_seed = Float32(random.next())
            self.passes[index].sao.seed = Int(random.state)
            sao_light(
                frame,
                _depth_view(drawn, camera),
                self.passes[index].sao,
                random_seed,
            )
        elif step.kind == SSR:
            _draw(frame, renderer, scene, assets, camera)
            _premultiply_data(frame)
            var selected = List[Bool]()
            if step.ssr.selective:
                selected = _covered(
                    renderer, scene, assets, camera, step.ssr.selects
                )
            # The ground mirror's pixels, which show their own reflection.
            var ground = List[Bool]()
            if step.ssr.ground.mask != 0:
                ground = _covered(
                    renderer, scene, assets, camera, step.ssr.ground
                )
            ssr_light(
                frame,
                _depth_view(frame, camera),
                step.ssr,
                selected,
                self.memories[index],
                ground,
            )
            if step.ssr.bouncing:
                self.memories[index] = frame.colors.copy()
        elif step.kind == OUTLINE:
            self.passes[index].time += delta_time
            _outline(
                frame,
                self.passes[index],
                renderer,
                scene,
                assets,
                camera,
            )
        elif step.kind == TAA_RENDER:
            taa_render(
                frame,
                self.passes[index],
                self.accumulations[index],
                _cleared_renderer(renderer, step),
                scene,
                assets,
                camera,
            )
        elif step.kind == GAUSSIAN_BLUR:
            gaussian_blur_light(frame, step.display)
        elif step.kind == BOX_BLUR:
            box_blur_light(frame, step.display)
        elif step.kind == HASH_BLUR:
            hash_blur_light(frame, step.display)
        elif step.kind == CHROMATIC_ABERRATION:
            chromatic_aberration_light(frame, step.display)
        elif step.kind == ANAMORPHIC:
            anamorphic_light(frame, step.display)
        elif step.kind == LENSFLARE:
            lensflare_light(frame, step.display)
        elif step.kind == MOTION_BLUR:
            motion_blur_light(frame, step.display)
        elif step.kind == SSR_NODE:
            _ssr_node(frame, self.passes[index], scene, camera)
        elif step.kind == DOF:
            dof_light(frame, _depth_view(frame, camera), step.display)
        elif step.kind == DENOISE:
            denoise_light(frame, _depth_view(frame, camera), step.denoise)
        elif step.kind == TRAA:
            traa_render(
                frame,
                self.passes[index].traa,
                renderer,
                scene,
                assets,
                camera,
            )
        elif step.kind == SHARPEN:
            sharpen_light(frame, step.upscale)
        elif step.kind == FSR1:
            fsr1_light(frame, step.upscale)
        elif step.kind == TAAU:
            var small = renderer.resized(
                taau_input_size(renderer.width, step.taau.resolution_scale),
                taau_input_size(renderer.height, step.taau.resolution_scale),
            )
            taau_render(
                frame, self.passes[index].taau, small, scene, assets, camera
            )
        elif step.kind == CRT:
            self.passes[index].filters.time += delta_time
            crt_light(frame, self.passes[index].filters)
        elif step.kind == RADIAL_BLUR:
            radial_blur_light(frame, step.filters)
        elif step.kind == BILATERAL_BLUR:
            bilateral_blur_light(frame, step.filters)
        elif step.kind == DEPTH_AWARE_BLUR:
            depth_aware_blur_light(
                frame, _depth_view(frame, camera), step.filters
            )
        elif step.kind == DEPTH_AWARE_BLEND:
            depth_aware_blend_light(
                frame,
                _depth_view(frame, camera),
                texture_overlay(
                    assets.textures.get(step.texture), frame.width, frame.height
                ),
                step.filters,
            )
        elif step.kind == SSGI:
            _ssgi(frame, self.passes[index], scene, camera)
        elif step.kind == GTAO_NODE:
            gtao_node_light(frame, _depth_view(frame, camera), step.gtao_node)
            self.passes[index].gtao_node.frame_id += 1
        elif step.kind == SVGF:
            _svgf(frame, self.passes[index], scene, camera)
        elif step.kind == SSS:
            var toward = sss_light_direction(
                scene, step.sss.light, camera.view_matrix_in(scene)
            )
            var inputs = ScreenInputs(frame, _depth_view(frame, camera))
            sss_light(frame, inputs, toward, step.sss)
            self.passes[index].sss.frame_id += 1
        elif step.kind == OIT:
            oit_render(frame, renderer, scene, assets, camera)
        elif step.kind == RETRO:
            retro_render(frame, renderer, scene, assets, camera, step.retro)
        elif step.kind == BOKEH2:
            bokeh2_light(
                frame, depth_view(renderer, scene, assets, camera), step.bokeh2
            )
        elif step.kind == DOF_MIPMAP:
            dof_mipmap_light(
                frame, depth_view(renderer, scene, assets, camera), step.dof
            )
        elif step.kind == CLASSIC_BLOOM:
            classic_bloom_light(
                frame, step.strength, step.kernel_size, step.sigma
            )
        elif step.kind == BOKEH:
            bokeh_light(
                frame, depth_view(renderer, scene, assets, camera), step.bokeh
            )
        elif step.kind == GLITCH:
            var uniforms = glitch_uniforms(self.passes[index].glitch)
            ref glitch = self.passes[index].glitch
            glitch_light(
                frame,
                glitch_heightmap(glitch.size, glitch.seed),
                glitch.size,
                uniforms,
            )
        elif step.kind == HALFTONE:
            halftone_light(frame, step.halftone)
        elif step.kind == CLEAR:
            clear_light(frame, step.clear_color)
        elif step.kind == TEXTURE:
            # three.js's `TexturePass` with `clear` on clears to the
            # renderer's color first.
            if step.clear:
                clear_light(frame, renderer.background)
            texture_light(
                frame, assets.textures.get(step.texture), step.strength
            )
        elif step.kind == LUT:
            lut_light(
                frame, assets.data_3d_textures.get(step.lut), step.strength
            )
        elif step.kind == RENDER_PIXELATED:
            _pixelated(frame, step, renderer, scene, assets, camera)
        elif step.kind == GTAO:
            var drawn = RenderTarget(
                renderer.width,
                renderer.height,
                renderer.background,
                outputs=frame_outputs(self.passes),
            )
            _draw(drawn, renderer, scene, assets, camera)
            var view = _depth_view(drawn, camera)
            gtao_light(frame, view, view.normals(), step.gtao)
        elif step.kind == RENDER_TRANSITION:
            _transition(frame, step, renderer, scene, assets, camera)
        elif step.kind == CUBE_TEXTURE:
            cube_texture_light(
                frame,
                cube_overlay(
                    assets.cube_textures.get(step.cube),
                    camera,
                    scene,
                    frame.width,
                    frame.height,
                ),
                step.strength,
            )
        elif step.kind == SAVE:
            self.memories[index] = frame.colors.copy()
        elif step.kind == SHADER:
            self.passes[index].time += delta_time
            ref shader = self.passes[index].shader
            shader_light(
                frame,
                assets.programs.get(shader.program),
                shader,
                self._saved_for(shader),
                assets.textures,
                self.passes[index].time,
            )
        elif step.kind == SHADER_EFFECT:
            effect_light(frame, step.effect)
        elif step.kind == GOD_RAYS:
            god_rays_light(
                frame,
                depth_view(renderer, scene, assets, camera),
                sun_on_screen(camera, scene, step.god_rays.sun),
                step.god_rays,
            )
        else:
            # `OUTPUT`: the only kind left once `check_pass` has had
            # its say.
            output_light(
                frame, renderer.tone_curve(), renderer.tone_mapping_exposure
            )


def reads_frame_as_light(kind: PassKind) -> Bool:
    """Return True if a pass of this kind reads the frame as premultiplied
    light, and so needs the frame's data pixels premultiplied first.

    A data pixel is stored straight; see `render.target`. Every pass that
    changes the frame's color reads it as light, and the per-pixel
    functions both backends call take premultiplied light. So both
    composers premultiply the data pixels before such a pass and store
    those still flagged as data straight after it. A data pixel of alpha
    zero keeps no color through the two.

    The passes that leave the frame's color alone or draw it new do not:
    a mask, a clear mask, a render, the SSAA, TAA, TRAA, TAAU, OIT,
    retro, pixelated and transition passes, which store their data
    straight themselves. Nor
    does the output pass, which leaves every data pixel as it is.

    Args:
        kind: The pass's kind.

    Returns:
        Whether the pass reads the frame as light.
    """
    return not (
        kind == MASK
        or kind == CLEAR_MASK
        or kind == RENDER
        or kind == SSAA_RENDER
        or kind == TAA_RENDER
        or kind == TRAA
        or kind == TAAU
        or kind == OIT
        or kind == RETRO
        or kind == OUTPUT
        or kind == RENDER_PIXELATED
        or kind == RENDER_TRANSITION
    )


def check_frame_time(delta_time: Float32) raises:
    """Refuse a frame time no composer could advance by.

    Args:
        delta_time: How many seconds since the last frame.

    Raises:
        Error: If the time is negative or not finite.
    """
    require_non_negative_finite(
        Float64(delta_time), "A frame time is a non-negative number of seconds"
    )


def depth_view[
    C: Camera
](
    renderer: Renderer, scene: Scene, assets: Assets, camera: C
) raises -> DepthView:
    """Draw the scene into a fresh target and return its depth read
    through the camera: what a bokeh pass reads, on either backend.

    Args:
        renderer: What the scene is drawn with.
        scene: The transform hierarchy, and the meshes and lights in it.
        assets: The geometry, materials and textures the meshes name.
        camera: The camera the scene is drawn through.

    Returns:
        The depth, with the camera's near and far distances.

    Raises:
        Error: Everything `Renderer.render_into` and `DepthView` raise.
    """
    var drawn = RenderTarget(
        renderer.width, renderer.height, renderer.background
    )
    _draw(drawn, renderer, scene, assets, camera)
    return _depth_view(drawn, camera)


def _render_step[
    C: Camera
](
    mut frame: RenderTarget,
    renderer: Renderer,
    scene: Scene,
    assets: Assets,
    camera: C,
    step: Pass,
) raises:
    """Draw the scene as three.js's `RenderPass` draws it: with its
    override material in the place of every object's, its clear color and
    alpha in the place of the renderer's, the depth cleared first when it
    asks, and the frame cleared first unless it asks not to be."""
    var plain = not (
        Bool(step.override_material)
        or Bool(step.render_clear_color)
        or Bool(step.render_clear_alpha)
        or step.clear_depth
        or not step.clear
        or step.context != NO_NODES
    )
    if plain:
        _draw(frame, renderer, scene, assets, camera)
        return
    var drawn = _cleared_renderer(renderer, step)
    drawn.override_material = step.override_material
    drawn.pass_context = step.context
    if step.clear_depth:
        drawn.clear(frame, False, True, False)
    # A frame that is not cleared keeps what it holds, so it is drawn at
    # its own size: supersampling draws into a fresh target.
    drawn.antialias = renderer.antialias and step.clear
    drawn.auto_clear = step.clear
    _draw(frame, drawn, scene, assets, camera)


def _cleared_renderer(renderer: Renderer, step: Pass) raises -> Renderer:
    """Return a copy of the renderer that clears to a pass's clear color
    and alpha where the pass sets them: what three.js's render, SSAA and
    TAA passes do with `setClearColor` and `setClearAlpha`.

    Args:
        renderer: The renderer.
        step: The pass, whose `render_clear_color` and
            `render_clear_alpha` are read.

    Returns:
        The copy, antialiased as the renderer is.
    """
    var drawn = renderer.scaled(1)
    drawn.antialias = renderer.antialias
    var tinted = Bool(step.render_clear_color)
    if tinted:
        var color = step.render_clear_color.value()
        drawn.background = Color(color.r, color.g, color.b, drawn.background.a)
    var faded = Bool(step.render_clear_alpha)
    if faded:
        drawn.background.a = UInt8(
            Int(step.render_clear_alpha.value() * 255 + 0.5)
        )
    return drawn^


def _draw[
    C: Camera
](
    mut frame: RenderTarget,
    renderer: Renderer,
    scene: Scene,
    assets: Assets,
    camera: C,
) raises:
    """Draw the scene into `frame` as `Renderer.render` would before it
    resolves: supersampled and averaged down when the renderer
    antialiases, straight in when it does not."""
    if renderer.antialias:
        var big = renderer.supersampled()
        var drawn = RenderTarget(big.width, big.height, renderer.background)
        big.render_into(drawn, scene, assets, camera)
        frame = drawn.downsampled(SUPERSAMPLE)
        return
    renderer.render_into(frame, scene, assets, camera)


def draw_scene[
    C: Camera
](
    mut frame: RenderTarget,
    renderer: Renderer,
    scene: Scene,
    assets: Assets,
    camera: C,
) raises:
    """Draw the scene into a target as a render pass draws it: through the
    renderer's antialias when that is on, clearing first. For an effect
    that draws the scene more than once and combines the views, as
    `renderers.stereo_effects` does.

    Args:
        frame: The target, the renderer's size.
        renderer: What the scene is drawn with.
        scene: The transform hierarchy, and the meshes and lights in it.
        assets: The geometry, materials and textures the meshes name.
        camera: The camera the scene is drawn through.

    Raises:
        Error: Everything `Renderer.render_into` raises.
    """
    _draw(frame, renderer, scene, assets, camera)


def frame_outputs(passes: List[Pass]) -> List[TargetOutput]:
    """Return the outputs a composer's frame is drawn with: the color; a
    normal attachment when an enabled SSAO, SAO, SSR, GTAO, denoise, SSR
    node, SSGI, GTAO node or SVGF pass reads normals; a velocity attachment
    when an enabled motion
    blur pass, an SSGI or SSR node pass that denoises, or an SSR node
    pass with more than one bounce, or an SVGF pass that mixes frames, reads
    velocities; and a metalness attachment when an enabled SSR node pass
    reads it.

    Args:
        passes: The composer's passes.

    Returns:
        The outputs.
    """
    var normals = False
    var velocities = False
    var surfaces = False
    for index in range(len(passes)):
        ref step = passes[index]
        var reads = (
            step.kind == SSAO
            or step.kind == SAO
            or step.kind == SSR
            or step.kind == GTAO
            or step.kind == DENOISE
            or step.kind == SSR_NODE
            or step.kind == SSGI
            or step.kind == GTAO_NODE
            or step.kind == SVGF
        )
        if step.enabled and reads:
            normals = True
        if step.enabled and step.kind == SSGI and step.ssgi.denoise:
            velocities = True
        if step.enabled and step.kind == SSR_NODE:
            surfaces = True
        var looks_back = step.ssr_node.denoise or step.ssr_node.multi_bounce
        if step.enabled and step.kind == SSR_NODE and looks_back:
            velocities = True
        if step.enabled and step.kind == SVGF and step.svgf_temporal:
            velocities = True
        if step.enabled and step.kind == MOTION_BLUR:
            velocities = True
    var outputs = color_only()
    if normals:
        outputs.append(OUTPUT_NORMAL)
    if velocities:
        outputs.append(OUTPUT_VELOCITY)
    if surfaces:
        outputs.append(OUTPUT_METAL_ROUGH)
    return outputs^


def _ssr_node[
    C: Camera
](mut frame: RenderTarget, mut step: Pass, scene: Scene, camera: C) raises:
    """Run an SSR node pass: the reflections, through the denoiser when
    the pass asks, added to the frame. A pass of more than one bounce reads
    the last finished frame, and keeps this one for the next."""
    # The frame has velocities while the pass looks back; see
    # `frame_outputs`.
    var beauty = List[FloatColor]()
    if step.ssr_node.multi_bounce:
        beauty = reprojected_beauty(
            frame, _depth_view(frame, camera), step.beauty
        )
    _ssr_node_with(frame, step, scene, camera, beauty)
    if step.ssr_node.multi_bounce:
        step.beauty.keep(frame, _depth_view(frame, camera))


def _ssr_node_with[
    C: Camera
](
    mut frame: RenderTarget,
    mut step: Pass,
    scene: Scene,
    camera: C,
    beauty: List[FloatColor],
) raises:
    """Add an SSR node pass's reflections of `beauty`, or of the frame
    itself when that is empty."""
    var camera_view = camera.view_matrix_in(scene)
    var world = camera_view
    world.invert()
    # three.js moves the noise on before it draws.
    step.ssr_node.noise_index = next_noise_index(step.ssr_node.noise_index)
    if not step.ssr_node.denoise:
        ssr_node_light(
            frame,
            _depth_view(frame, camera),
            world,
            step.ssr_node,
            step.ssr_environment,
            beauty,
        )
        return
    # The frame has velocities while the pass denoises; see
    # `frame_outputs`.
    var raw = ssr_node_signal(
        frame,
        _depth_view(frame, camera),
        world,
        step.ssr_node,
        step.ssr_environment,
        beauty,
    )
    if step.denoiser == SVGF_DENOISER:
        var clean = _svgf_signal(
            raw.light,
            scaled_size(frame.width, step.ssr_node.resolution_scale),
            scaled_size(frame.height, step.ssr_node.resolution_scale),
            frame,
            step,
            _depth_view(frame, camera),
            camera_view,
            raw.hit_distance,
        )
        # The node returns the light of the rays that hit, and the share of
        # them in alpha.
        for slot in range(len(clean)):  # pragma: no branch
            clean[slot] = clean[slot].premultiplied()
        ssr_node_add(
            frame,
            _depth_view(frame, camera),
            clean,
            scaled_size(frame.width, step.ssr_node.resolution_scale),
            scaled_size(frame.height, step.ssr_node.resolution_scale),
        )
        return
    var denoised = temporal_denoise(
        raw.light,
        _depth_view(frame, camera),
        frame.normals,
        frame.velocities,
        camera_view,
        step.temporal_denoise,
        frame.metal_roughs,
        scaled_size(frame.width, step.ssr_node.resolution_scale),
        scaled_size(frame.height, step.ssr_node.resolution_scale),
        raw.hit_distance,
    )
    ssr_node_add(
        frame,
        _depth_view(frame, camera),
        denoised,
        frame.width,
        frame.height,
    )


def _ssgi[
    C: Camera
](mut frame: RenderTarget, mut step: Pass, scene: Scene, camera: C) raises:
    """Run an SSGI pass: the raw signal, through the denoiser when the pass
    asks, mixed into the frame."""
    var inputs = ScreenInputs(frame, _depth_view(frame, camera))
    var width = ssgi_size(frame.width, step.ssgi)
    var height = ssgi_size(frame.height, step.ssgi)
    var raw = ssgi_signal(inputs, step.ssgi)
    var signal = widened(raw, width, height, frame.width, frame.height)
    if step.ssgi.denoise and step.denoiser == SVGF_DENOISER:
        var clean = _svgf_signal(
            raw,
            width,
            height,
            frame,
            step,
            _depth_view(frame, camera),
            camera.view_matrix_in(scene),
        )
        signal = widened(clean, width, height, frame.width, frame.height)
    elif step.ssgi.denoise:
        # The frame has velocities while the pass denoises; see
        # `frame_outputs`.
        var denoised = temporal_denoise(
            raw,
            _depth_view(frame, camera),
            frame.normals,
            frame.velocities,
            camera.view_matrix_in(scene),
            step.temporal_denoise,
            raw_width=width,
            raw_height=height,
        )
        # The AO is denoised with the light.
        signal = denoised^
    ssgi_composite(frame, signal)
    step.ssgi.frame_id += 1


def _svgf_signal(
    signal: List[FloatColor],
    width: Int,
    height: Int,
    frame: RenderTarget,
    mut step: Pass,
    var view: DepthView,
    camera_view: Matrix4,
    hit_distance: List[Float32] = List[Float32](),
) raises -> List[FloatColor]:
    """Return a pass's signal through the SVGF filter, mixed into the
    pass's history. A signal with hit distances is a reflection, and reads
    the frame's roughness."""
    var roughness = List[Float32]()
    if len(hit_distance) != 0:
        for slot in range(len(frame.metal_roughs)):  # pragma: no branch
            roughness.append(frame.metal_roughs[slot].y)
    var guides = SvgfFrame(
        view^, camera_view, frame.velocities.copy(), roughness^
    )
    return svgf_denoise(
        signal,
        width,
        height,
        guides,
        step.svgf,
        step.svgf_history,
        hit_distance,
    )


def _svgf[
    C: Camera
](mut frame: RenderTarget, mut step: Pass, scene: Scene, camera: C) raises:
    """Run an SVGF pass: the frame's own light through the filter, where
    there is a surface."""
    var light = List[FloatColor](capacity=len(frame.colors))
    for slot in range(len(frame.colors)):  # pragma: no branch
        light.append(frame.straight_at(slot))
    var window = _depth_view(frame, camera).depth.copy()
    var clean: List[FloatColor]
    if step.svgf_temporal:
        clean = _svgf_signal(
            light,
            frame.width,
            frame.height,
            frame,
            step,
            _depth_view(frame, camera),
            camera.view_matrix_in(scene),
        )
    else:
        clean = svgf_denoise(
            light,
            frame.width,
            frame.height,
            SvgfFrame(_depth_view(frame, camera), camera.view_matrix_in(scene)),
            step.svgf,
        )
    for slot in range(len(clean)):  # pragma: no branch
        # A window depth of one is no surface.
        if window[slot] >= 1 or frame.data[slot]:
            continue
        frame.colors[slot] = FloatColor(
            clean[slot].r, clean[slot].g, clean[slot].b, light[slot].a
        ).premultiplied()


def _depth_view[C: Camera](drawn: RenderTarget, camera: C) raises -> DepthView:
    """Return a target's depth read through the camera that drew it."""
    return DepthView(
        drawn.depth,
        drawn.width,
        drawn.height,
        camera.projection_matrix(),
        Length(camera.near_distance(), METER),
        Length(camera.far_distance(), METER),
        drawn.depth_mode,
        drawn.normals,
    )


def _outline[
    C: Camera
](
    mut frame: RenderTarget,
    step: Pass,
    renderer: Renderer,
    scene: Scene,
    assets: Assets,
    camera: C,
) raises:
    """Run an outline pass: draw the scene's depth, and the depth of the
    selected layers alone through the same camera, and outline what the
    second holds. A selection of no layers outlines nothing, as three.js's
    pass does with no selected objects."""
    var selection = step.outline.selection
    if selection.mask == 0:
        return
    var everything = RenderTarget(
        renderer.width, renderer.height, renderer.background
    )
    _draw(everything, renderer, scene, assets, camera)
    var chosen = JitteredCamera(
        camera, scene, 0, 0, renderer.width, renderer.height
    )
    chosen.layers = selection
    var picked = RenderTarget(
        renderer.width, renderer.height, renderer.background
    )
    _draw(picked, renderer, scene, assets, chosen)
    var patterned = step.outline.use_pattern_texture
    if patterned:
        outline_light(
            frame,
            everything.depth,
            picked.depth,
            step.outline,
            Duration(step.time, SECOND),
            everything.depth_mode,
            assets.textures.get(step.outline.pattern_texture),
        )
        return
    outline_light(
        frame,
        everything.depth,
        picked.depth,
        step.outline,
        Duration(step.time, SECOND),
        everything.depth_mode,
    )


def _covered[
    C: Camera
](
    renderer: Renderer,
    scene: Scene,
    assets: Assets,
    camera: C,
    selection: Layers,
) raises -> List[Bool]:
    """Return whether each pixel shows an object on the selected layers,
    drawn alone through the same camera: the mask three.js's passes draw
    their selected objects into."""
    var chosen = JitteredCamera(
        camera, scene, 0, 0, renderer.width, renderer.height
    )
    chosen.layers = selection
    var picked = RenderTarget(
        renderer.width, renderer.height, renderer.background
    )
    _draw(picked, renderer, scene, assets, chosen)
    var covered = List[Bool](capacity=len(picked.depth))
    for depth in picked.depth:  # pragma: no branch
        covered.append(isfinite(depth))
    return covered^


def _mask[
    C: Camera
](
    mut frame: RenderTarget,
    step: Pass,
    renderer: Renderer,
    scene: Scene,
    assets: Assets,
    camera: C,
) raises:
    """Run a mask pass: draw the selected layers alone through the same
    camera and write where they cover into the frame's stencil. The
    frame's light and depth are left alone, as three.js's `MaskPass`
    turns off the color and the depth writes."""
    var chosen = JitteredCamera(
        camera, scene, 0, 0, renderer.width, renderer.height
    )
    chosen.layers = step.mask.selection
    var picked = RenderTarget(
        renderer.width, renderer.height, renderer.background
    )
    _draw(picked, renderer, scene, assets, chosen)
    mask_stencil(frame, picked.depth, step.mask.inverse, step.clear)


def sized_renderer(
    renderer: Renderer, width: Int, height: Int
) raises -> Renderer:
    """Return a renderer of another size with the same settings, drawing
    over its whole target: what a pixelated pass draws its small scene
    with, as three.js's pass draws into a smaller target.

    Args:
        renderer: The renderer whose settings are taken.
        width: The new width in pixels.
        height: The new height in pixels.

    Returns:
        The renderer.

    Raises:
        Error: If a size is not positive.
    """
    var sized = Renderer(width, height, renderer.workers)
    sized.background = renderer.background
    sized.shading = renderer.shading
    sized.tone_mapping = renderer.tone_mapping
    sized.tone_mapping_exposure = renderer.tone_mapping_exposure
    sized.clipping_planes = renderer.clipping_planes.copy()
    sized.local_clipping_enabled = renderer.local_clipping_enabled
    sized.shadow_map_type = renderer.shadow_map_type
    sized.depth_mode = renderer.depth_mode
    sized.time = renderer.time
    sized.antialias = renderer.antialias
    sized.render_scale = renderer.render_scale
    return sized^


def _pixelated[
    C: Camera
](
    mut frame: RenderTarget,
    step: Pass,
    renderer: Renderer,
    scene: Scene,
    assets: Assets,
    camera: C,
) raises:
    """Run a pixelated pass: draw the scene, with its normals, a pixel
    size smaller each way, and show it over the frame."""
    var width = pixelated_size(renderer.width, step.pixelated.pixel_size)
    var height = pixelated_size(renderer.height, step.pixelated.pixel_size)
    var small = sized_renderer(renderer, width, height)
    var drawn = RenderTarget(
        width,
        height,
        renderer.background,
        outputs=[OUTPUT_COLOR, OUTPUT_NORMAL],
    )
    _draw(drawn, small, scene, assets, camera)
    pixelated_light(frame, drawn, _depth_view(drawn, camera), step.pixelated)


def _layer_view[
    C: Camera
](
    renderer: Renderer,
    scene: Scene,
    assets: Assets,
    camera: C,
    layers: Layers,
) raises -> RenderTarget:
    """Return the objects on some layers drawn through the camera."""
    var chosen = JitteredCamera(
        camera, scene, 0, 0, renderer.width, renderer.height
    )
    chosen.layers = layers
    var drawn = RenderTarget(
        renderer.width, renderer.height, renderer.background
    )
    _draw(drawn, renderer, scene, assets, chosen)
    return drawn^


def _transition[
    C: Camera
](
    mut frame: RenderTarget,
    step: Pass,
    renderer: Renderer,
    scene: Scene,
    assets: Assets,
    camera: C,
) raises:
    """Run a transition pass: draw the two sets of layers and mix them."""
    var first = _layer_view(renderer, scene, assets, camera, step.first)
    var second = _layer_view(renderer, scene, assets, camera, step.second)
    var texels = List[FloatColor]()
    if step.transition.use_texture:
        texels = texture_overlay(
            assets.textures.get(step.texture), frame.width, frame.height
        )
    transition_light(frame, first, second, texels, step.transition)


def render_transition[
    A: Camera, B: Camera
](
    renderer: Renderer,
    first_scene: Scene,
    first_camera: A,
    second_scene: Scene,
    second_camera: B,
    assets: Assets,
    settings: TransitionSettings,
    texture: TextureId = NO_TEXTURE,
) raises -> Framebuffer:
    """Draw two scenes, each through its own camera, and mix them: three.js's
    `RenderTransitionPass` with its `sceneA`, `cameraA`, `sceneB` and
    `cameraB`, drawn to the screen.

    Args:
        renderer: What both scenes are drawn with, and whose size,
            background and curve the image takes.
        first_scene: The first scene: `sceneA`.
        first_camera: Its camera.
        second_scene: The second scene: `sceneB`.
        second_camera: Its camera.
        assets: The geometry, materials and textures both scenes name.
        settings: The ratio, the threshold and whether the texture leads.
        texture: The texture whose red leads the mix; read only with
            `use_texture` on.

    Returns:
        The image, through the renderer's curve.

    Raises:
        Error: Everything `check_transition` raises and everything
            `Renderer.render_into` raises, or if the texture is read and
            not in the assets.
    """
    check_transition(settings)
    var first = RenderTarget(
        renderer.width, renderer.height, renderer.background
    )
    _draw(first, renderer, first_scene, assets, first_camera)
    var second = RenderTarget(
        renderer.width, renderer.height, renderer.background
    )
    _draw(second, renderer, second_scene, assets, second_camera)
    var texels = List[FloatColor]()
    if settings.use_texture:
        texels = texture_overlay(
            assets.textures.get(texture), renderer.width, renderer.height
        )
    var frame = RenderTarget(
        renderer.width, renderer.height, renderer.background
    )
    transition_light(frame, first, second, texels, settings)
    return frame.resolve(
        renderer.workers,
        renderer.tone_curve(),
        renderer.tone_mapping_exposure,
        output=renderer.output_encoding(),
    )


def sun_on_screen[
    C: Camera
](camera: C, scene: Scene, sun: Vector3) raises -> Vector3:
    """Return a god-ray sun as the camera sees it: `god_rays_sun` through
    the camera's projection and view.

    Args:
        camera: The camera.
        scene: The scene the camera's placement is read from.
        sun: The sun, in the world.

    Returns:
        The sun's texture coordinate across and up, and its clip z.

    Raises:
        Error: If the camera's matrices cannot be built.
    """
    var projection_view = camera.projection_matrix()
    projection_view.multiply(camera.view_matrix_in(scene))
    return god_rays_sun(projection_view, sun)


def supersample[
    C: Camera
](
    renderer: Renderer,
    scene: Scene,
    assets: Assets,
    camera: C,
    sample_level: Int,
    unbiased: Bool,
) raises -> RenderTarget:
    """Draw the scene once per jittered sample of a level and return the
    weighted sum: three.js's `SSAARenderPass.render`.

    Each sample is drawn as a render pass draws, cleared to the renderer's
    background, through `JitteredCamera`, and added in by its weight. The
    weights are one over the count. Unbiased, they are spread evenly over
    a thirty-second about that, as three.js spreads them, and still sum to
    one. A pixel is data only if it is data in every sample, and its depth
    is the nearest.

    Args:
        renderer: What to draw with, and whose size and background to take.
        scene: The transform hierarchy, and the meshes and lights in it.
        assets: The geometry, materials and textures the meshes name.
        camera: The camera to jitter.
        sample_level: Zero through five, for 1, 2, 4, 8, 16 or 32 samples.
        unbiased: Whether to spread the weights.

    Returns:
        The averaged frame.

    Raises:
        Error: Everything `jitter_offsets` and `Renderer.render_into` raise.
    """
    var offsets = jitter_offsets(sample_level)
    var count = len(offsets)
    var frame = RenderTarget(
        renderer.width, renderer.height, renderer.background
    )
    var pixels = len(frame.colors)
    # The samples are stored in the mode the renderer draws them in, and
    # the nearest of them is the nearest in that mode.
    frame.depth_mode = renderer.depth_mode_for(camera)
    for slot in range(pixels):  # pragma: no branch
        frame.colors[slot] = TRANSPARENT_BLACK
        frame.data[slot] = True
        frame.depth[slot] = cleared_depth(frame.depth_mode)
    for index in range(count):  # pragma: no branch
        var weight = 1 / Float32(count)
        if unbiased:
            weight += SSAA_ROUNDING_RANGE * (
                -0.5 + (Float32(index) + 0.5) / Float32(count)
            )
        var drawn = _jittered(renderer, scene, assets, camera, offsets[index])
        for slot in range(pixels):  # pragma: no branch
            var sum = frame.colors[slot]
            var add = drawn.light_at(slot)
            frame.colors[slot] = FloatColor(
                sum.r + add.r * weight,
                sum.g + add.g * weight,
                sum.b + add.b * weight,
                sum.a + add.a * weight,
            )
            frame.data[slot] = frame.data[slot] and drawn.data[slot]
            if is_nearer(
                frame.depth_mode, drawn.depth[slot], frame.depth[slot]
            ):
                frame.depth[slot] = drawn.depth[slot]
    _store_data_straight(frame)
    return frame^


def _premultiply_data(mut frame: RenderTarget):
    """Premultiply every data pixel of a frame, for a pass that reads and
    writes the whole frame as premultiplied light.

    A data pixel is stored straight; see `render.target`. A pass that
    `reads_frame_as_light` reads every pixel as light, so the data pixels
    are turned into light first, and `_store_data_straight` turns those
    still flagged as data back after the pass. A data pixel of alpha zero
    keeps no color through the two.

    Args:
        frame: The frame, changed in place.
    """
    # A frame is at least one pixel, so this never runs zero times.
    for slot in range(len(frame.colors)):  # pragma: no branch
        if frame.data[slot]:
            frame.colors[slot] = frame.colors[slot].premultiplied()


def _store_data_straight(mut frame: RenderTarget):
    """Unpremultiply every data pixel of a frame summed as light.

    A data pixel is stored straight; see `render.target`. A sum of frames
    is taken in premultiplied light, so the pixels that stayed data
    throughout are turned back here.

    Args:
        frame: The summed frame, changed in place.
    """
    # A frame is at least one pixel, so this never runs zero times.
    for slot in range(len(frame.colors)):  # pragma: no branch
        if frame.data[slot]:
            frame.colors[slot] = frame.colors[slot].unpremultiplied()


def _jittered[
    C: Camera
](
    renderer: Renderer,
    scene: Scene,
    assets: Assets,
    camera: C,
    offset: Vector2,
) raises -> RenderTarget:
    """Return the scene drawn as a render pass draws it, the camera's view
    moved by `offset` pixels."""
    var frame = RenderTarget(
        renderer.width, renderer.height, renderer.background
    )
    var moved = JitteredCamera(
        camera, scene, offset.x, offset.y, renderer.width, renderer.height
    )
    _draw(frame, renderer, scene, assets, moved)
    return frame^


def taa_render[
    C: Camera
](
    mut frame: RenderTarget,
    mut step: Pass,
    mut memory: TaaMemory,
    renderer: Renderer,
    scene: Scene,
    assets: Assets,
    camera: C,
) raises:
    """Run one frame of a TAA pass: three.js's `TAARenderPass.render`.

    Not accumulating, the frame is `supersample` at the pass's level and
    the index goes back to minus one. Accumulating, a first frame, or one
    of another size, is supersampled and held, and the index starts at
    zero. Then, while fewer than 32 samples are in, up to two to the level
    of them are drawn, each weighted one in 32. The frame is their sum
    plus the held frame weighted by what is still missing. The held frame's
    data flags and depths are kept.

    Args:
        frame: The frame, replaced.
        step: The pass, whose index advances.
        memory: What the pass holds between frames.
        renderer: What to draw with.
        scene: The transform hierarchy, and the meshes and lights in it.
        assets: The geometry, materials and textures the meshes name.
        camera: The camera to jitter.

    Raises:
        Error: Everything `supersample` raises.
    """
    if not step.accumulate:
        frame = supersample(
            renderer, scene, assets, camera, step.sample_level, step.unbiased
        )
        step.accumulate_index = -1
        return
    var pixels = renderer.width * renderer.height
    if step.accumulate_index == -1 or len(memory.hold) != pixels:
        var held = supersample(
            renderer, scene, assets, camera, step.sample_level, step.unbiased
        )
        memory.hold = List[FloatColor](capacity=pixels)
        for slot in range(pixels):  # pragma: no branch
            memory.hold.append(held.light_at(slot))
        memory.hold_data = held.data.copy()
        memory.hold_depth = held.depth.copy()
        memory.sum = List[FloatColor](length=pixels, fill=TRANSPARENT_BLACK)
        step.accumulate_index = 0
    var weight = 1 / Float32(TAA_SAMPLES)
    var offsets = jitter_offsets(JITTER_LEVELS - 1)
    var per_frame = 1 << step.sample_level
    var drawn = 0
    while drawn < per_frame and step.accumulate_index < TAA_SAMPLES:
        var jittered = _jittered(
            renderer, scene, assets, camera, offsets[step.accumulate_index]
        )
        for slot in range(pixels):  # pragma: no branch
            var sum = memory.sum[slot]
            var add = jittered.light_at(slot)
            memory.sum[slot] = FloatColor(
                sum.r + add.r * weight,
                sum.g + add.g * weight,
                sum.b + add.b * weight,
                sum.a + add.a * weight,
            )
        step.accumulate_index += 1
        drawn += 1
    var missing = 1 - Float32(step.accumulate_index) * weight
    frame = RenderTarget(renderer.width, renderer.height, renderer.background)
    for slot in range(pixels):  # pragma: no branch
        var sum = memory.sum[slot]
        var held = memory.hold[slot]
        frame.colors[slot] = FloatColor(
            sum.r + held.r * missing,
            sum.g + held.g * missing,
            sum.b + held.b * missing,
            sum.a + held.a * missing,
        )
    frame.data = memory.hold_data.copy()
    frame.depth = memory.hold_depth.copy()
    _store_data_straight(frame)


def luminance(color: FloatColor) -> Float32:
    """Return a color's luminance: three.js's `luminance`, rec. 709's
    weights on the linear channels.

    Args:
        color: The color, straight or premultiplied.

    Returns:
        The weighted sum of red, green and blue.
    """
    return rec709_luminance(color.r, color.g, color.b)


def copy_pixel(color: FloatColor, opacity: Float32) -> FloatColor:
    """Return one pixel of `CopyShader`: every channel scaled.

    Args:
        color: The pixel's light, premultiplied.
        opacity: What to scale by.

    Returns:
        The scaled light.
    """
    return FloatColor(
        color.r * opacity,
        color.g * opacity,
        color.b * opacity,
        color.a * opacity,
    )


def copy_light(mut frame: RenderTarget, opacity: Float32):
    """Scale every channel of every pixel: three.js's `CopyShader`.

    Args:
        frame: The frame, changed in place.
        opacity: What to scale by.
    """
    for index in range(len(frame.colors)):  # pragma: no branch
        frame.colors[index] = copy_pixel(frame.colors[index], opacity)


def blur_pixel(
    source: LightView, x: Int, y: Int, spread: Float32, across: Bool
) -> FloatColor:
    """Return one pixel of three.js's nine-tap blur along one axis, the
    taps `spread` pixels apart and held at the edges:
    `HorizontalBlurShader` when `across`, `VerticalBlurShader` otherwise.

    Args:
        source: The frame before the pass.
        x: The column.
        y: The row, down from the top.
        spread: How many pixels apart the taps are.
        across: Whether the taps run along the row.

    Returns:
        The weighted sum of the nine taps.
    """
    var sum = TRANSPARENT_BLACK
    var tap = 0
    while tap < 9:
        var weight = BLUR_LAST_WEIGHT
        if tap < 8:
            weight = BLUR_WEIGHTS[tap]
        var step = Float32(tap - 4) * spread
        var tx = Float32(x)
        var ty = Float32(y)
        if across:
            tx += step
        else:
            ty += step
        var here = source.tap(tx, ty)
        sum = FloatColor(
            sum.r + here.r * weight,
            sum.g + here.g * weight,
            sum.b + here.b * weight,
            sum.a + here.a * weight,
        )
        tap += 1
    return sum


def _blur_along(mut frame: RenderTarget, spread: Float32, across: Bool):
    """Blur the frame with three.js's nine taps along one axis, the taps
    `spread` pixels apart and held at the edges."""
    var width = frame.width
    var height = frame.height
    var source = frame.colors.copy()
    var view = LightView(source, width, height)
    # Spelled with `while`: three nested `for` loops over computed
    # bounds send the compiler into the hang described in
    # docs/wiki/The-Mojo-compiler-hang.md.
    var y = 0
    while y < height:
        var x = 0
        while x < width:
            frame.colors[y * width + x] = blur_pixel(view, x, y, spread, across)
            x += 1
        y += 1
    # The view does not keep the copy alive; this does.
    _ = source^


def blur_light(mut frame: RenderTarget, spread: Float32):
    """Blur the frame across and then down, nine taps each way: three.js's
    `HorizontalBlurShader` and then its `VerticalBlurShader`.

    Args:
        frame: The frame, changed in place.
        spread: How many pixels apart the taps are.
    """
    _blur_along(frame, spread, True)
    _blur_along(frame, spread, False)


def separable_blur_pixel(
    source: LightView,
    x: Int,
    y: Int,
    width: Int,
    height: Int,
    kernel: Int,
    across: Bool,
) -> FloatColor:
    """Return one pixel of `UnrealBloomPass`'s separable blur at one size:
    a Gaussian of `kernel` taps to each side whose sigma is the kernel,
    read from `source` at the pixel's texture coordinate.

    Args:
        source: The image blurred, of any size.
        x: The column of the image written.
        y: The row of the image written, down from the top.
        width: The width of the image written.
        height: The height of the image written.
        kernel: How many taps to each side, the center included.
        across: Whether the taps run along the row.

    Returns:
        The blurred light, opaque.
    """
    var sigma = Float32(kernel)
    var step_u = Float32(0)
    var step_v = Float32(0)
    if across:
        step_u = 1 / Float32(width)
    else:
        step_v = 1 / Float32(height)
    var u = u_of(x, width)
    var v = v_of(y, height)
    var weight = gaussian_pdf(0, sigma)
    var center = source.sample(u, v)
    var sum = center.scaled(weight)
    var total = weight
    var tap = 1
    while tap < kernel:
        var offset = Float32(tap)
        var w = gaussian_pdf(offset, sigma)
        var ahead = source.sample(u + step_u * offset, v + step_v * offset)
        var behind = source.sample(u - step_u * offset, v - step_v * offset)
        sum = FloatColor(
            sum.r + (ahead.r + behind.r) * w,
            sum.g + (ahead.g + behind.g) * w,
            sum.b + (ahead.b + behind.b) * w,
            1,
        )
        total += 2 * w
        tap += 1
    return FloatColor(sum.r / total, sum.g / total, sum.b / total, 1)


def _separable_blur(
    source: List[FloatColor],
    source_width: Int,
    source_height: Int,
    width: Int,
    height: Int,
    kernel: Int,
    across: Bool,
) -> List[FloatColor]:
    """Return `source` blurred along one axis into a `width` by `height`
    image: `separable_blur_pixel` at every pixel."""
    var out = List[FloatColor](
        length=width * height, fill=FloatColor(0, 0, 0, 1)
    )
    var view = LightView(source, source_width, source_height)
    var y = 0
    while y < height:
        var x = 0
        while x < width:
            out[y * width + x] = separable_blur_pixel(
                view, x, y, width, height, kernel, across
            )
            x += 1
        y += 1
    return out^


def _bloom_factor(level: Int, radius: Float32) -> Float32:
    """Return what a bloom level weighs: three.js's `lerpBloomFactor` of
    its `bloomFactors`, one down to a fifth, mirrored about 0.6 by the
    radius."""
    var factor = 1 - 0.2 * Float32(level)
    var mirror = 1.2 - factor
    return factor + (mirror - factor) * radius


def halved_size(size: Int) -> Int:
    """Return a size halved and rounded as three.js's `Math.round(x / 2)`
    rounds it: never below one, since no target is narrower than one.

    Args:
        size: A width or a height, positive.

    Returns:
        Half of it, rounded up.
    """
    return (size + 1) // 2


def bloom_kernel(level: Int) -> Int:
    """Return how many taps to each side a bloom level's blur reads:
    three.js's `kernelSizeArray`, three and two more a level.

    Args:
        level: The level, zero through four.

    Returns:
        The taps to each side, the center included.
    """
    return 3 + 2 * level


def bright_pixel(color: FloatColor, threshold: Float32) -> FloatColor:
    """Return one pixel of `LuminosityHighPassShader` as the bloom runs
    it: the light kept by how far its luminance passes `threshold`, faded
    in over a hundredth. The light is first held in the half-float range,
    so a NaN, a negative or an infinite value does not spread.

    Args:
        color: The pixel's light, premultiplied.
        threshold: The luminance the pixel must reach.

    Returns:
        The light kept.
    """
    var safe = safe_half_float(color)
    var alpha = smoothstep(
        threshold, threshold + BLOOM_SMOOTH_WIDTH, luminance(safe)
    )
    return FloatColor(
        safe.r * alpha, safe.g * alpha, safe.b * alpha, safe.a * alpha
    )


def bright_sample(
    view: LightView, x: Int, y: Int, width: Int, height: Int, threshold: Float32
) -> FloatColor:
    """Return one pixel of the bloom's bright light, as three.js's
    `UnrealBloomPass` renders it: `LuminosityHighPassShader` into a target
    half the frame's size, which reads the frame through a linear filter.

    So the frame is filtered first and the threshold is passed after. A
    bright pixel whose filtered light is below the threshold does not
    bloom.

    Args:
        view: The frame.
        x: The column of the bright target.
        y: The row of the bright target, down from the top.
        width: The bright target's width: `halved_size` of the frame's.
        height: The bright target's height: `halved_size` of the frame's.
        threshold: The luminance the light must reach.

    Returns:
        The light kept.
    """
    return bright_pixel(view.sample(u_of(x, width), v_of(y, height)), threshold)


def bloom_glow(
    glow: FloatColor,
    level: LightView,
    index: Int,
    u: Float32,
    v: Float32,
    radius: Float32,
    strength: Float32,
) -> FloatColor:
    """Return `glow` with one more bloom level added: one term of
    `UnrealBloomPass`'s composite shader.

    The alpha is summed as the color is. Each level is opaque, so the sum's
    alpha is the strength times the level weights, as in three.js's
    composite target. `glow_pixel` reads it.

    Args:
        glow: The sum of the levels before this one.
        level: This level's blurred light.
        index: Which level, zero through four.
        u: The pixel's texture coordinate across.
        v: The pixel's texture coordinate up.
        radius: How much the larger blurs weigh against the smaller.
        strength: What every level is scaled by.

    Returns:
        The sum with this level.
    """
    var weight = _bloom_factor(index, radius) * strength
    var here = level.sample(u, v)
    return FloatColor(
        glow.r + here.r * weight,
        glow.g + here.g * weight,
        glow.b + here.b * weight,
        glow.a + here.a * weight,
    )


def glow_pixel(color: FloatColor, glow: FloatColor) -> FloatColor:
    """Return a pixel with the bloom's glow added to its red, green and
    blue, times the glow's own alpha; alpha is kept.

    three.js blends the composite over the frame with `AdditiveBlending`,
    whose color factors are `SRC_ALPHA` and `ONE`, so the glow is added
    times its alpha: the strength times the level weights. Twice the
    strength is four times the glow. three.js also adds the glow's alpha
    to the frame's. This frame is premultiplied, where a larger alpha
    would dim the color when it is resolved, so alpha is kept instead. An
    opaque pixel comes out the same, since three.js's alpha is clamped
    to one on display.

    Args:
        color: The pixel's light, premultiplied.
        glow: The sum of the five levels, from `bloom_glow`.

    Returns:
        The light with the glow.
    """
    return FloatColor(
        color.r + glow.r * glow.a,
        color.g + glow.g * glow.a,
        color.b + glow.b * glow.a,
        color.a,
    )


def bloom_kernel(sigma: Float32, size: Int) -> List[Float32]:
    """Return `BloomPass`'s `buildKernel`: a Gaussian of `sigma` taps,
    at most 25 wide and summing to one, laid in `size` uniforms, the ones
    past the kernel zero as a shader's unset uniforms are. A ceil past
    2^63 uses that cap.

    Args:
        sigma: How far the Gaussian spreads, in taps.
        size: How many taps the convolution reads, `kernelSize`.

    Returns:
        `size` weights.
    """
    # `2 * ceil(sigma * 3) + 1` is 25 at a ceil of 12, and three.js cuts a
    # wider kernel there. A ceil past 2^63 is not that product: `Int` of
    # it is a garbage index, so the old cap compared the wrong number.
    var wide = ceil(sigma * 3)
    var built: Int
    if not (wide < Float32((MAX_BLOOM_KERNEL - 1) // 2)) or not (
        wide > -Float32(Int.max)
    ):
        built = MAX_BLOOM_KERNEL
    else:
        built = 2 * Int(wide) + 1
    var half = Float32(built - 1) * 0.5
    var values = List[Float32]()
    var total = Float32(0)
    for i in range(built):  # pragma: no branch
        var x = Float32(i) - half
        var value = exp(-(x * x) / (2 * sigma * sigma))
        values.append(value)
        total += value
    var out = List[Float32](length=size, fill=0)
    for i in range(min(built, size)):  # pragma: no branch
        out[i] = values[i] / total
    return out^


def convolution_pixel(
    source: LightView,
    x: Int,
    y: Int,
    kernel: List[Float32],
    step_u: Float32,
    step_v: Float32,
) -> FloatColor:
    """Return one pixel of three.js's `ConvolutionShader`: `len(kernel)`
    taps a step apart, centered on the pixel, each weighted.

    Args:
        source: The frame, premultiplied.
        x: The column.
        y: The row, down from the top.
        kernel: The weights, `bloom_kernel`.
        step_u: How far apart the taps are across, in texture widths.
        step_v: How far apart they are up, in texture heights.

    Returns:
        The weighted sum.
    """
    var size = Float32(len(kernel))
    var u = u_of(x, source.width) - (size - 1) / 2 * step_u
    var v = v_of(y, source.height) - (size - 1) / 2 * step_v
    var sum = TRANSPARENT_BLACK
    for i in range(len(kernel)):  # pragma: no branch
        var tap = source.sample(u, v)
        var weight = kernel[i]
        sum = FloatColor(
            sum.r + tap.r * weight,
            sum.g + tap.g * weight,
            sum.b + tap.b * weight,
            sum.a + tap.a * weight,
        )
        u += step_u
        v += step_v
    return sum


def _convolve(
    colors: List[FloatColor],
    width: Int,
    height: Int,
    kernel: List[Float32],
    step_u: Float32,
    step_v: Float32,
) -> List[FloatColor]:
    """Return `ConvolutionShader` run over every pixel of a frame."""
    var view = LightView(colors, width, height)
    var out = List[FloatColor](capacity=width * height)
    # Spelled with `while`; see `_blur_along`.
    var y = 0
    while y < height:
        var x = 0
        while x < width:
            out.append(convolution_pixel(view, x, y, kernel, step_u, step_v))
            x += 1
        y += 1
    return out^


def classic_bloom_light(
    mut frame: RenderTarget, strength: Float32, kernel_size: Int, sigma: Float32
):
    """Blur the frame across and then up with `ConvolutionShader`, and add
    `strength` of it back: three.js's classic `BloomPass`.

    The taps are 1/512 of the texture apart whatever its size, as
    three.js's `blurX` and `blurY` are. The blur is added with three.js's
    `CombineShader` and its additive blend, as `glow_pixel` adds it.

    Args:
        frame: The frame, changed in place.
        strength: How much of the blur is added.
        kernel_size: How many taps each blur reads.
        sigma: How far the Gaussian spreads, in taps.
    """
    var kernel = bloom_kernel(sigma, kernel_size)
    var across = _convolve(
        frame.colors, frame.width, frame.height, kernel, CONVOLUTION_STEP, 0
    )
    var blurred = _convolve(
        across, frame.width, frame.height, kernel, 0, CONVOLUTION_STEP
    )
    for index in range(len(frame.colors)):  # pragma: no branch
        var glow = blurred[index]
        frame.colors[index] = glow_pixel(
            frame.colors[index],
            FloatColor(
                glow.r * strength,
                glow.g * strength,
                glow.b * strength,
                glow.a * strength,
            ),
        )


def bloom_light(
    mut frame: RenderTarget,
    strength: Float32,
    radius: Float32,
    threshold: Float32,
):
    """Add the frame's bright light back over its edges: three.js's
    `UnrealBloomPass`.

    The light whose luminance is above `threshold` is kept, faded in over
    a hundredth, at half the frame's size; see `bright_sample`. It is
    blurred at five sizes, the first its own and each after half the
    last, each blur across and then down with a kernel two taps wider
    than the last. The five are weighted by `radius` and summed, and the
    sum, scaled by `strength`, is added to the red, green and blue of
    every pixel, times its own alpha, as three.js's additive blend adds
    it; see `glow_pixel`. Alpha is kept.

    Args:
        frame: The frame, changed in place.
        strength: What the sum is scaled by.
        radius: How much the larger blurs weigh against the smaller.
        threshold: The luminance a pixel must reach to bloom.
    """
    var width = frame.width
    var height = frame.height
    # The bright light is half the frame's size; see `bright_sample`.
    var bright_width = halved_size(width)
    var bright_height = halved_size(height)
    var frame_view = LightView(frame.colors, width, height)
    var bright = List[FloatColor](capacity=bright_width * bright_height)
    var row = 0
    while row < bright_height:
        var column = 0
        while column < bright_width:
            bright.append(
                bright_sample(
                    frame_view,
                    column,
                    row,
                    bright_width,
                    bright_height,
                    threshold,
                )
            )
            column += 1
        row += 1
    # Each level blurs the one before it into half its size, the first
    # blurring the bright light at its own size.
    var levels = List[List[FloatColor]]()
    var level_widths = List[Int]()
    var level_heights = List[Int]()
    var source = bright^
    var source_width = bright_width
    var source_height = bright_height
    var level_width = bright_width
    var level_height = bright_height
    for level in range(BLOOM_LEVELS):  # pragma: no branch
        var kernel = bloom_kernel(level)
        var across = _separable_blur(
            source,
            source_width,
            source_height,
            level_width,
            level_height,
            kernel,
            True,
        )
        var down = _separable_blur(
            across,
            level_width,
            level_height,
            level_width,
            level_height,
            kernel,
            False,
        )
        levels.append(down.copy())
        level_widths.append(level_width)
        level_heights.append(level_height)
        source = down^
        source_width = level_width
        source_height = level_height
        level_width = halved_size(level_width)
        level_height = halved_size(level_height)
    var y = 0
    while y < height:
        var x = 0
        while x < width:
            var u = u_of(x, width)
            var v = v_of(y, height)
            var glow = TRANSPARENT_BLACK
            var level = 0
            while level < BLOOM_LEVELS:
                glow = bloom_glow(
                    glow,
                    LightView(
                        levels[level], level_widths[level], level_heights[level]
                    ),
                    level,
                    u,
                    v,
                    radius,
                    strength,
                )
                level += 1
            var index = y * width + x
            frame.colors[index] = glow_pixel(frame.colors[index], glow)
            x += 1
        y += 1
    # The views do not keep the levels alive; this does.
    _ = levels^


def film_pixel(
    color: FloatColor,
    x: Int,
    y: Int,
    width: Int,
    height: Int,
    intensity: Float32,
    grayscale: Bool,
    time: Float32,
) -> FloatColor:
    """Return one pixel of three.js's `FilmShader`.

    Args:
        color: The pixel's light, premultiplied.
        x: The column.
        y: The row, down from the top.
        width: The frame's width in pixels.
        height: The frame's height in pixels.
        intensity: How much of the grain shows, zero to one.
        grayscale: Whether to gray the result by luminance.
        time: The grain's seed.

    Returns:
        The grained light, premultiplied.
    """
    var base = color.unpremultiplied()
    # three.js's `rand( fract( vUv + time ) )`: the coordinate wraps, so
    # the grain repeats each whole second, and `rand` takes its dot modulo
    # pi before the sine.
    var noise = glsl_rand(
        fraction(u_of(x, width) + time), fraction(v_of(y, height) + time)
    )
    var grain = noise + 0.1
    if grain > 1:
        grain = 1
    var grained = FloatColor(
        base.r + base.r * grain,
        base.g + base.g * grain,
        base.b + base.b * grain,
        base.a,
    )
    grained = mix(base, grained, intensity)
    if grayscale:
        var gray = luminance(grained)
        grained = FloatColor(gray, gray, gray, base.a)
    return grained.premultiplied()


def film_light(
    mut frame: RenderTarget, intensity: Float32, grayscale: Bool, time: Float32
):
    """Add grain to the frame, and gray it if asked: three.js's
    `FilmShader`.

    Each pixel's straight color is brightened by itself times a hash of
    its coordinate and the time, from a tenth to one and a tenth, and
    the brightened color is mixed in by `intensity`. Alpha is kept.

    Args:
        frame: The frame, changed in place.
        intensity: How much of the grain shows, zero to one.
        grayscale: Whether to gray the result by luminance.
        time: The grain's seed.
    """
    var width = frame.width
    var height = frame.height
    var y = 0
    while y < height:
        var x = 0
        while x < width:
            var index = y * width + x
            frame.colors[index] = film_pixel(
                frame.colors[index],
                x,
                y,
                width,
                height,
                intensity,
                grayscale,
                time,
            )
            x += 1
        y += 1


def dot_screen_pixel(
    color: FloatColor,
    x: Int,
    y: Int,
    width: Int,
    height: Int,
    center: Vector2,
    sine: Float32,
    cosine: Float32,
    scale: Float32,
) -> FloatColor:
    """Return one pixel of three.js's `DotScreenShader`.

    The host takes the sine and the cosine of the grid's angle once a
    frame, so both backends read the same two numbers.

    Args:
        color: The pixel's light, premultiplied.
        x: The column.
        y: The row, down from the top.
        width: The frame's width in pixels.
        height: The frame's height in pixels.
        center: Where the grid is measured from, in its 256-texel square.
        sine: The sine of the grid's angle.
        cosine: The cosine of the grid's angle.
        scale: How fine the dots are.

    Returns:
        The dotted light, premultiplied.
    """
    var base = color.unpremultiplied()
    var tx = u_of(x, width) * DOT_SCREEN_SIZE - center.x
    var ty = v_of(y, height) * DOT_SCREEN_SIZE - center.y
    var px = (cosine * tx - sine * ty) * scale
    var py = (sine * tx + cosine * ty) * scale
    var pattern = sin(px) * sin(py) * 4
    # The dots grow evenly in the encoding, so the average is encoded.
    var average = linear_to_srgb(
        max((base.r + base.g + base.b) / 3, Float32(0))
    )
    var value = min(max(average * 10 - 5 + pattern, Float32(0)), Float32(1))
    return FloatColor(value, value, value, base.a).premultiplied()


def dot_screen_light(
    mut frame: RenderTarget, center: Vector2, angle: Angle, scale: Float32
):
    """Turn the frame into a halftone of dots: three.js's
    `DotScreenShader`.

    Each pixel's straight color becomes its average in the sRGB encoding,
    stretched ten times about a half, plus a sine grid turned by `angle`
    and scaled by `scale` over a 256-texel square, as three.js's pass
    measures it. The result is clamped to zero and one. Alpha is kept.

    Args:
        frame: The frame, changed in place.
        center: Where the grid is measured from, in that square.
        angle: The grid's angle.
        scale: How fine the dots are.
    """
    var width = frame.width
    var height = frame.height
    var s = sin(angle.value)
    var c = cos(angle.value)
    var y = 0
    while y < height:
        var x = 0
        while x < width:
            var index = y * width + x
            frame.colors[index] = dot_screen_pixel(
                frame.colors[index], x, y, width, height, center, s, c, scale
            )
            x += 1
        y += 1


def sepia_pixel(color: FloatColor, amount: Float32) -> FloatColor:
    """Return one pixel of three.js's `SepiaShader`.

    Args:
        color: The pixel's light, premultiplied.
        amount: How far toward sepia, zero to one.

    Returns:
        The tinted light, premultiplied.
    """
    var base = color.unpremultiplied()
    var r = (
        base.r * (1 - 0.607 * amount)
        + base.g * (0.769 * amount)
        + base.b * (0.189 * amount)
    )
    var g = (
        base.r * (0.349 * amount)
        + base.g * (1 - 0.314 * amount)
        + base.b * (0.168 * amount)
    )
    var b = (
        base.r * (0.272 * amount)
        + base.g * (0.534 * amount)
        + base.b * (1 - 0.869 * amount)
    )
    if r > 1:
        r = 1
    if g > 1:
        g = 1
    if b > 1:
        b = 1
    return FloatColor(r, g, b, base.a).premultiplied()


def sepia_light(mut frame: RenderTarget, amount: Float32):
    """Tint the frame like an old photograph: three.js's `SepiaShader`.

    Args:
        frame: The frame, changed in place.
        amount: How far toward sepia, zero to one.
    """
    for index in range(len(frame.colors)):  # pragma: no branch
        frame.colors[index] = sepia_pixel(frame.colors[index], amount)


def vignette_pixel(
    color: FloatColor,
    x: Int,
    y: Int,
    width: Int,
    height: Int,
    offset: Float32,
    darkness: Float32,
) -> FloatColor:
    """Return one pixel of three.js's `VignetteShader`.

    Args:
        color: The pixel's light, premultiplied.
        x: The column.
        y: The row, down from the top.
        width: The frame's width in pixels.
        height: The frame's height in pixels.
        offset: How far in from the corners the darkening reaches.
        darkness: How dark the corners go.

    Returns:
        The darkened light, premultiplied.
    """
    var edge = FloatColor(1 - darkness, 1 - darkness, 1 - darkness, 0)
    var base = color.unpremultiplied()
    var u = (u_of(x, width) - 0.5) * offset
    var v = (v_of(y, height) - 0.5) * offset
    var mixed = mix(base, edge, squared_length2[DType.float32](u, v))
    return FloatColor(mixed.r, mixed.g, mixed.b, base.a).premultiplied()


def vignette_light(mut frame: RenderTarget, offset: Float32, darkness: Float32):
    """Darken the frame's corners: three.js's `VignetteShader`.

    Each pixel's straight color is mixed toward one minus `darkness` by
    the square of its distance from the center, that distance scaled by
    `offset`. Alpha is kept.

    Args:
        frame: The frame, changed in place.
        offset: How far in from the corners the darkening reaches.
        darkness: How dark the corners go.
    """
    var width = frame.width
    var height = frame.height
    var y = 0
    while y < height:
        var x = 0
        while x < width:
            var index = y * width + x
            frame.colors[index] = vignette_pixel(
                frame.colors[index], x, y, width, height, offset, darkness
            )
            x += 1
        y += 1


def luminosity_pixel(color: FloatColor) -> FloatColor:
    """Return one pixel of three.js's `LuminosityShader`.

    Args:
        color: The pixel's light, premultiplied.

    Returns:
        The gray of the same luminance, premultiplied.
    """
    var base = color.unpremultiplied()
    var gray = luminance(base)
    return FloatColor(gray, gray, gray, base.a).premultiplied()


def luminosity_light(mut frame: RenderTarget):
    """Gray the frame by luminance: three.js's `LuminosityShader`.

    Args:
        frame: The frame, changed in place.
    """
    for index in range(len(frame.colors)):  # pragma: no branch
        frame.colors[index] = luminosity_pixel(frame.colors[index])


def afterimage_pixel(
    new: FloatColor, old: FloatColor, damp: Float32
) -> FloatColor:
    """Return one pixel of three.js's `AfterimageShader`: each channel the
    new one, or the old one damped when it was above a tenth and is still
    the larger.

    Args:
        new: This frame's light.
        old: The last frame's light.
        damp: What the last frame is scaled by.

    Returns:
        The trail.
    """
    return FloatColor(
        _trail(new.r, old.r, damp),
        _trail(new.g, old.g, damp),
        _trail(new.b, old.b, damp),
        _trail(new.a, old.a, damp),
    )


def afterimage_light(
    mut frame: RenderTarget, mut memory: List[FloatColor], damp: Float32
):
    """Keep the last frame fading under this one: three.js's
    `AfterimageShader`.

    Each channel of the last frame above a tenth is scaled by `damp`, and
    each channel of this frame is the larger of its own and that. The
    result is what the next frame sees as its last. A first frame, or one
    of another size, starts the trail.

    Args:
        frame: The frame, changed in place.
        memory: What the pass saw last, replaced by the result.
        damp: What the last frame is scaled by.
    """
    if len(memory) == len(frame.colors):
        for index in range(len(frame.colors)):  # pragma: no branch
            frame.colors[index] = afterimage_pixel(
                frame.colors[index], memory[index], damp
            )
    memory = frame.colors.copy()


def _trail(new: Float32, old: Float32, damp: Float32) -> Float32:
    """Return one channel of `AfterimageShader`: the new value, or the
    old one damped when it was above the floor and is still the larger."""
    var kept = Float32(0)
    if old > AFTERIMAGE_FLOOR:
        kept = old * damp
    if kept > new:
        return kept
    return new


def output_pixel(
    color: FloatColor, curve: ToneMapping, exposure: Float32
) -> FloatColor:
    """Return one pixel of three.js's `OutputPass`, less its encode: the
    light through the curve. A pixel that holds data is not passed here.

    Args:
        color: The pixel's light, premultiplied.
        curve: Which curve.
        exposure: What the light is scaled by first.

    Returns:
        The mapped light, premultiplied.
    """
    return tone_map(color.unpremultiplied(), curve, exposure).premultiplied()


def output_light(
    mut frame: RenderTarget, curve: ToneMapping, exposure: Float32
):
    """Apply a tone mapping curve to the light of every pixel that holds
    light: three.js's `OutputPass`, less its encode, which `resolve` does.

    Args:
        frame: The frame, changed in place.
        curve: Which curve; `NO_TONE_MAPPING` changes nothing.
        exposure: What the light is scaled by first.
    """
    if curve == NO_TONE_MAPPING:
        return
    for index in range(len(frame.colors)):  # pragma: no branch
        if frame.data[index]:
            continue
        frame.colors[index] = output_pixel(frame.colors[index], curve, exposure)
