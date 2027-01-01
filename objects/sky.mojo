# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""A sky with clouds, from three.js `examples/jsm/objects/Sky.js`.

A unit box drawn from inside, whose shader computes the color of the sky in
each direction. It is Preetham's analytic model of Rayleigh and Mie
scattering, with a sun disc, ozone and a slab of clouds. Scale the box's node
up until it holds the scene, and set the sun with the `sunPosition` uniform.

The colors are linear light, and the sun disc is thousands of times brighter
than the sky. So give the renderer a tone mapping and an exposure, as three.js
does.

The shader is three.js r188's `SkyShader`, in the GLSL subset, with three
changes:

- **The long constants are shorter.** Each literal keeps seventeen digits,
  which is still more than a float holds. The GLSL compiler reads at most
  twenty digits of a number.
- **The box is not moved to the far plane.** three.js writes
  `gl_Position.z = gl_Position.w`, so the box is never cut by the far
  plane. The subset writes `gl_Position` once, in three.js's standard
  form. Keep the box inside the camera's far distance.
- **The cloud loop sums one vector.** three.js keeps three sums in three
  variables. One vector of the three needs fewer registers.

Set a uniform as three.js sets `uniforms[name].value`:

```mojo
assets.programs.get(sky.program).set_uniform("cloudCoverage", Float32(0.7))
```

The clouds read gradient noise from a texture. three.js draws that texture on
the GPU, before the first frame. `sky_noise_texture` computes the same texels.
"""

from cameras.camera import Camera
from core.assets import Assets
from core.object3d import NodeId
from core.scene import Scene
from geometries.box import box
from materials.glsl import compile_shader_material, glsl_fn
from materials.material import BACK_SIDE, shader_material
from materials.node_program_id import NodeProgramId
from materials.nodes import NodeGraph, NodeProgram, NodeRef
from math.vector2 import Vector2
from math.vector3 import Vector3
from objects.mesh import Mesh
from render.texture import BILINEAR, IGNORED, REPEAT, Texture, float_texture
from render.texture_store import TextureId
from std.math import floor
from units.si import Length, METER

# The noise texture has `NOISE_SIZE` texels a side, and holds `NOISE_CELLS`
# cells of noise a side. Both numbers also stand in the shader below.
comptime NOISE_SIZE = 512
comptime NOISE_CELLS = 32

# The two shaders of three.js's `Sky`, in parts, so that `sky_node` can run
# the same arithmetic in one function. The vertex shader finds what the sun
# and the air are, and the fragment shader finds the color of a direction.
comptime SKY_AIR_FUNCTIONS = """
uniform vec3 sunPosition;
uniform float rayleigh;
uniform float turbidity;
uniform float mieCoefficient;
uniform vec3 mieColor;
uniform vec3 mieAlbedo;
uniform float absorptionScale;
uniform vec3 absorptionColor;

// constants for atmospheric scattering
const float pi = 3.141592653589793;

// wavelength of used primaries, according to preetham
const vec3 lambda = vec3( 680E-9, 550E-9, 450E-9 );
// this pre-calculation replaces older TotalRayleigh(vec3 lambda) function:
// (8.0 * pow(pi, 3.0) * pow(pow(n, 2.0) - 1.0, 2.0) * (6.0 + 3.0 * pn)) / (3.0 * N * pow(lambda, vec3(4.0)) * (6.0 - 7.0 * pn))
const vec3 totalRayleigh = vec3( 5.804542996261093E-6, 1.3562911419845635E-5, 3.0265902468824876E-5 );

// mie stuff
// K coefficient for the primaries
const float v = 4.0;
const vec3 K = vec3( 0.686, 0.678, 0.666 );
// MieConst = pi * pow( ( 2.0 * pi ) / lambda, vec3( v - 2.0 ) ) * K
const float MieConst = 4.0790479543861094E14;

// earth shadow hack
// cutoffAngle = pi / 1.95;
const float cutoffAngle = 1.6110731556870734;
const float steepness = 1.5;
const float EE = 1000.0;
const float ozoneExtinction = 0.016;

float sunIntensity( float zenithAngleCos ) {
    zenithAngleCos = clamp( zenithAngleCos, -1.0, 1.0 );
    return EE * max( 0.0, 1.0 - exp( -( ( cutoffAngle - acos( zenithAngleCos ) ) / steepness ) ) );
}

float totalMie( float T ) {
    float c = ( 0.2 * T ) * 10E-18;
    return 0.434 * c * MieConst;
}
"""

comptime SKY_VARYINGS = """
varying vec3 vWorldPosition;
varying vec3 vSunDirection;
varying vec3 vBetaR;
varying vec3 vBetaM;
varying vec3 vBetaMExt;
varying vec3 vSunE;
varying vec3 vSunFex;
"""

comptime SKY_AIR = """
    vSunDirection = normalize( sunPosition );

    // stratospheric ozone (Chappuis band) absorption along incoming sun path
    float sunCos = max( 0.0, vSunDirection.y );
    float sunOzoneAirMass = 1.0 / sqrt( sunCos * sunCos + 0.004 );
    vSunE = sunIntensity( vSunDirection.y ) * exp( -( absorptionScale * ozoneExtinction ) * absorptionColor * sunOzoneAirMass );

    float sunfade = 1.0 - clamp( 1.0 - exp( vSunDirection.y ), 0.0, 1.0 );

    float rayleighCoefficient = max( 0.0, rayleigh - ( 1.0 - sunfade ) );

    // extinction (absorption + out scattering)
    // rayleigh coefficients
    vBetaR = totalRayleigh * rayleighCoefficient;

    // mie coefficients, the aerosols scatter mieAlbedo of the light they extinguish
    vBetaMExt = totalMie( turbidity ) * mieCoefficient * mieColor;
    vBetaM = vBetaMExt * mieAlbedo;

    // sun-path transmittance through lower troposphere to cloud altitude (~2km)
    float sunCloudCos = max( 0.0, vSunDirection.y + 0.03 );
    float sunCloudAirMass = 2.0 / ( sunCloudCos + sqrt( sunCloudCos * sunCloudCos + 0.012 ) );
    vSunFex = exp( -( ( vBetaR * 4600.0 + vBetaMExt * 190.0 ) * sunCloudAirMass ) );
"""

comptime SKY_FUNCTIONS = """
uniform float mieDirectionalG;
uniform float mieDirectionalGSpread;
uniform float sunSize;
uniform float cloudScale;
uniform float cloudSpeed;
uniform float cloudCoverage;
uniform float cloudDensity;
uniform float cloudElevation;
uniform float showSunDisc;
uniform float time;
uniform sampler2D noiseMap;
uniform float pixelAngle;
uniform vec3 cameraDirection;

const float NOISE_SIZE = 512.0;
const float NOISE_CELLS = 32.0;
const float OCTAVE_LEVEL = 1.0566; // log2( 2.08 ), the mipmap step between noise octaves

// gradient noise baked into a tiling texture; level picks the mipmap that fits the pixel footprint
float noise( vec2 p, float level ) {
    return textureLod( noiseMap, p / NOISE_CELLS, level ).r;
}

// Fast scalar value noise for low-frequency macro weather modulation
float hash( vec2 i ) {
    vec3 p = fract( vec3( i.xyx ) * 0.1031 );
    p += dot( p, p.yzx + 33.33 );
    return fract( ( p.x + p.y ) * p.z );
}

float vnoise( vec2 p ) {
    vec2 i = floor( p );
    vec2 f = fract( p );
    vec2 u = f * f * ( 3.0 - 2.0 * f );
    return mix(
        mix( hash( i ), hash( i + vec2( 1.0, 0.0 ) ), u.x ),
        mix( hash( i + vec2( 0.0, 1.0 ) ), hash( i + vec2( 1.0, 1.0 ) ), u.x ),
        u.y
    ) * 2.0 - 1.0;
}

// Advance one rotated FBM octave (3-4-5 Pythagorean rotation avoids grid alignment)
vec2 nextOctave( vec2 p, float drift ) {
    return vec2( p.x * 0.8 + p.y * 0.6, p.y * 0.8 - p.x * 0.6 ) * 2.08 + drift;
}

// 2-octave turret field for directional sun self-shadowing
float cloudShadow( vec2 uv, float drift, float level ) {
    vec2 p = uv * 600.0;
    float base = 0.58 * noise( p, level );
    p = nextOctave( p, drift );
    base += 0.32 * noise( p, level + OCTAVE_LEVEL );
    return base * 0.72 + 0.5;
}

// optical length at zenith for molecules
const float rayleighZenithLength = 8.4E3;
const float mieZenithLength = 1.25E3;
// angular radius of the sun disc in radians
const float sunAngularRadius = 0.009308389071322325;

// 3.0 / ( 16.0 * pi )
const float THREE_OVER_SIXTEENPI = 0.05968310365946075;
// 1.0 / ( 4.0 * pi )
const float ONE_OVER_FOURPI = 0.07957747154594767;

float rayleighPhase( float cosTheta ) {
    return THREE_OVER_SIXTEENPI * ( 1.0 + cosTheta * cosTheta );
}

vec3 hgPhase( float cosTheta, vec3 g ) {
    vec3 g2 = g * g;
    vec3 invSqrt = inversesqrt( max( vec3( 1e-4 ), 1.0 - 2.0 * g * cosTheta + g2 ) );
    return ONE_OVER_FOURPI * ( 1.0 - g2 ) * ( invSqrt * invSqrt * invSqrt );
}
"""

comptime SKY_COLOR = """
    // optical length (rational Kasten-Young air mass fit, <0.06% error on [0, 1])
    float cosZenith = max( 0.0, direction.y );
    float inverse = 1.0 / ( cosZenith + 0.02739 / ( 1.0 + cosZenith * ( 18.6 + 26.0 * cosZenith ) ) );
    float sR = rayleighZenithLength * inverse;
    float sM = mieZenithLength * inverse;

    // combined extinction factor
    vec3 Fex = exp( -( vBetaR * sR + vBetaMExt * sM ) );

    // in scattering
    float cosTheta = dot( direction, vSunDirection );
    float horizonMask = smoothstep( -0.15, 0.0, direction.y );

    float rPhase = rayleighPhase( ( cosTheta * horizonMask ) * 0.5 + 0.5 );
    vec3 betaRTheta = vBetaR * rPhase;

    // shorter wavelengths can scatter more strongly forward
    vec3 g = clamp( mieDirectionalG + mieDirectionalGSpread * vec3( -1.0, 0.0, 1.0 ), -0.99, 0.99 );
    vec3 mPhase = hgPhase( cosTheta, g ) * smoothstep( -0.06, 0.0, direction.y );
    vec3 betaMTheta = vBetaM * mPhase;

    vec3 betaScatOverExt = ( betaRTheta + betaMTheta ) / ( vBetaR + vBetaMExt );
    vec3 LinBase = max( vec3( 0.0 ), vSunE * betaScatOverExt * ( 1.0 - Fex ) );
    vec3 Lin = LinBase * sqrt( LinBase );
    float sunHorizon = clamp( 1.0 - vSunDirection.y, 0.0, 1.0 );
    float sunHorizon2 = sunHorizon * sunHorizon;
    Lin *= mix( vec3( 1.0 ), sqrt( max( vec3( 0.0 ), vSunE * betaScatOverExt * Fex ) ), sunHorizon2 * sunHorizon2 * sunHorizon );

    // nightsky
    vec3 L0 = vec3( 0.1 ) * Fex;

    // composition + solar disc with photospheric limb darkening: a linear law per channel
    // ( u ~ 0.54, 0.62, 0.73 ), normalized so the disc keeps its average color
    // small angles: 1 - cos( x ) = x * x / 2
    float sunRadius = sunAngularRadius * sunSize;
    float mu2 = clamp( 1.0 - 2.0 * ( 1.0 - cosTheta ) / ( sunRadius * sunRadius ), 0.0, 1.0 );
    float mu = sqrt( mu2 );
    vec3 sundisc = smoothstep( 0.0, 0.1, mu2 ) * ( vec3( 0.561, 0.479, 0.3568 ) + vec3( 0.6585, 0.7815, 0.9648 ) * mu ) * showSunDisc * smoothstep( -0.002, 0.002, direction.y );
    vec3 sundiscColor = ( 760.0 * sundisc ) * min( vSunE * Fex, 80.0 );

    vec3 skyInscatter = Lin * 0.04 + vec3( 0.0, 0.0003, 0.00075 );
    vec3 texColor = skyInscatter + L0 * 0.04 + sundiscColor;

    // Volumetric Cloud Slab
    if ( direction.y > 0.0 && cloudCoverage > 0.0 ) {

        // Intersect view ray with base and top of a curved planetary cloud slab
        float elevation = mix( 1.0, 0.1, cloudElevation );
        float slabThickness = 0.26 * mix( 0.45, 1.0, smoothstep( 0.02, 0.20, direction.y ) );
        float shellBase = 2.0 / ( sqrt( direction.y * direction.y + 0.015 ) + direction.y );
        float shellTop = 2.0 * ( 1.0 + slabThickness ) / ( sqrt( direction.y * direction.y + 0.015 * ( 1.0 + slabThickness ) ) + direction.y );

        vec2 driftUV = vec2( time * cloudSpeed );
        vec2 uvBase = direction.xz * ( shellBase / elevation ) * cloudScale + driftUV;
        vec2 uvTop = direction.xz * ( shellTop / elevation ) * cloudScale + driftUV + vec2( 0.75, 0.3 ) * cloudScale;

        // mipmap level of the cloud noise, from the footprint of one pixel on the cloud layer:
        // the larger of the tangential and radial rates at which the shell coordinates change with view angle
        float shell = sqrt( direction.y * direction.y + 0.015 );
        float tangentialRate = 0.5 * shellBase;
        float radialRate = direction.y * tangentialRate + ( 1.0 - direction.y * direction.y ) * tangentialRate * tangentialRate * ( 1.0 + direction.y / shell );
        float footprint = pixelAngle * max( dot( direction, cameraDirection ), 0.05 ) * max( tangentialRate, radialRate );
        float noiseLevel = log2( footprint * cloudScale * ( 1200.0 * NOISE_SIZE / NOISE_CELLS ) / elevation + 1e-8 );

        float evolve = time * cloudSpeed * 200.0;
        float covEnv = cloudCoverage * ( 1.0 - cloudCoverage );
        float minThreshold = 1.0 - min( 1.0, cloudCoverage + covEnv * 0.75 );

        // Evaluate 2-octave macro field at slab base first to reject clear sky in 2 noise calls
        vec2 pBase = uvBase * 600.0;
        float macroBase = 0.55 * noise( pBase, noiseLevel );
        pBase = nextOctave( pBase, evolve );
        macroBase = ( macroBase + 0.275 * noise( pBase, noiseLevel + OCTAVE_LEVEL ) ) * 0.72 + 0.5;

        if ( macroBase + 0.34 > minThreshold ) {

            // Subtle large-scale weather modulation for natural cloud banks and storm breaks
            float weather = covEnv > 0.005 ? vnoise( ( uvBase + uvTop ) * 75.0 + vec2( 2.1, 1.3 ) ) : 0.0;
            float localCov = clamp( cloudCoverage + weather * covEnv * 0.65, 0.0, 1.0 );
            float threshold = 1.0 - localCov;

            if ( localCov > 0.005 && macroBase + 0.34 > threshold ) {

                vec2 pTop = uvTop * 600.0;
                float macroTop = 0.55 * noise( pTop, noiseLevel );
                pTop = nextOctave( pTop, evolve );
                macroTop = ( macroTop + 0.275 * noise( pTop, noiseLevel + OCTAVE_LEVEL ) ) * 0.72 + 0.5;

                if ( max( macroBase, macroTop ) + 0.24 > threshold ) {

                    // Estimate smooth front-surface hit height to sample turret & billow detail once in 3D
                    float baseHit = smoothstep( threshold - 0.12, threshold + 0.18, macroBase );
                    float slopeDiff = macroTop - macroBase;
                    float hPeak = clamp( 0.5 + 0.45 * slopeDiff / ( abs( slopeDiff ) + 0.12 ), 0.15, 0.82 );
                    float hProbe = mix( hPeak, 0.18, baseHit * 0.80 );

                    vec2 pHit = nextOctave( mix( pBase, pTop, hProbe ), evolve );
                    float n3 = noise( pHit, noiseLevel + 2.0 * OCTAVE_LEVEL );
                    pHit = nextOctave( pHit, evolve );
                    float n4 = noise( pHit, noiseLevel + 3.0 * OCTAVE_LEVEL );

                    // Feathery fractal wisps at fringes, transitioning to cauliflower billows on cumulus bodies
                    float detailFade = smoothstep( 0.025, 0.24, direction.y );
                    float micro = 0.0;
                    float midMax = max( macroBase, macroTop ) + 0.12 * n3 + 0.06 * n4 * detailFade;

                    if ( detailFade > 0.01 && midMax + 0.10 > threshold ) {

                        pHit = nextOctave( pHit, evolve );
                        float n5 = noise( pHit, noiseLevel + 4.0 * OCTAVE_LEVEL );
                        vec2 ep = vec2( pHit.x * 0.8 + pHit.y * 0.6, pHit.y * 0.8 - pHit.x * 0.6 ) * 2.15 - evolve * 0.7;
                        float n6 = noise( ep, noiseLevel + 4.0 * OCTAVE_LEVEL + 1.1043 ); // ep is scaled by 2.15, log2( 2.15 ) = 1.1043

                        float wispy = 0.65 * n5 + 0.35 * n6;
                        float billow = ( 0.66 * abs( n5 ) + 0.34 * abs( n6 ) - 0.46 ) * 1.45;
                        float bodyMask = smoothstep( threshold - 0.01, threshold + 0.15, midMax );
                        micro = mix( wispy * 0.09, billow * 0.16, bodyMask );

                    }

                    float sculpt = 0.12 * n3 + ( 0.06 * n4 + micro ) * detailFade;
                    float fieldBase = clamp( macroBase + sculpt * mix( 0.90, 0.60, clamp( macroBase, 0.0, 1.0 ) ), 0.0, 1.0 );
                    float fieldTop = clamp( macroTop + sculpt * mix( 1.20, 0.80, clamp( macroTop, 0.0, 1.0 ) ), 0.0, 1.0 );

                    if ( max( fieldBase, fieldTop ) > threshold ) {

                        float depthNorm = max( 0.18, 0.88 - threshold * 0.88 );
                        float pathStretch = 1.0 / max( direction.y, 0.28 );
                        float stepSigma = cloudDensity * ( 22.0 / 4.0 ) * mix( 1.0, pathStretch, 0.55 );

                        float vis = 1.0;
                        float densitySum = 0.0;
                        vec3 accum = vec3( 0.0 );

                        // Branchless 4-step slab integration (zero noise, sqrt, or exp inside loop)
                        for ( int i = 0; i < 4; i ++ ) {

                            float h = ( float( i ) + 0.5 ) * 0.25;
                            float colNoise = mix( fieldBase, fieldTop, h );
                            float colClamped = clamp( ( colNoise - threshold ) / depthNorm, 0.0, 1.0 );
                            float towerHeight = ( 2.25 * colClamped ) / ( 1.0 + 1.25 * colClamped );

                            float baseShape = smoothstep( 0.0, 0.13, h );
                            float crownCap = smoothstep( 0.0, 0.32, towerHeight - h + 0.07 );
                            float localDensity = colClamped * ( 0.45 + 0.75 * baseShape ) * crownCap;

                            float x = localDensity * stepSigma;
                            float stepTrans = 1.0 / ( 1.0 + x + 0.5 * x * x );
                            float w = vis * ( 1.0 - stepTrans );
                            accum += w * vec3( h, towerHeight, colNoise );
                            vis *= stepTrans;
                            densitySum += localDensity;

                        }

                        float horizonFade = smoothstep( 0.0, 0.015 + 0.03 * cloudElevation, direction.y );
                        float alpha = ( 1.0 - exp( -densitySum * stepSigma ) ) * horizonFade;

                        if ( alpha > 0.001 ) {

                            float invW = 1.0 / max( 1.0 - vis, 1e-4 );
                            float hEff = accum.x * invW;
                            float towerEff = accum.y * invW;
                            float fieldEff = accum.z * invW;

                            // Project from 3D scattering point toward the sun for turret & belly self-shadowing
                            vec2 uvHit = mix( uvBase, uvTop, hEff );
                            float sunDist = mix( 0.95, 0.50, max( 0.0, vSunDirection.y ) ) * ( 1.15 - 0.50 * hEff );
                            vec2 sunStep = vSunDirection.xz * ( ( sunDist / elevation ) * cloudScale );
                            float sunRaw = cloudShadow( uvHit + sunStep, evolve, noiseLevel );
                            float sunColDepth = clamp( ( sunRaw - threshold ) / depthNorm, 0.0, 1.0 );
                            float sunTower = ( 2.25 * sunColDepth ) / ( 1.0 + 1.25 * sunColDepth );

                            float sunRise = max( 0.0, vSunDirection.y ) * 0.26;
                            float shadow3D = max( 0.0, sunTower - ( hEff + sunRise ) );
                            float slopeShadow = max( 0.0, sunRaw - fieldEff );
                            float overheadDepth = max( 0.0, towerEff - hEff );
                            float densityExt = cloudDensity * ( 0.70 + 1.30 * cloudDensity );
                            float tau = densityExt * ( shadow3D * 3.8 + slopeShadow * 6.0 + overheadDepth * mix( 0.8, 3.0, max( 0.0, vSunDirection.y ) ) + sunColDepth * 0.8 );

                            // Dual-lobe Henyey-Greenstein phase + Beer-powder multiple scattering
                            float fwdInv = inversesqrt( 1.5184 - 1.44 * cosTheta );
                            float hgFwd = min( 0.4816 * fwdInv * fwdInv * fwdInv, 4.5 );
                            float backInv = inversesqrt( 1.0625 + 0.5 * cosTheta );
                            float hgBack = 0.9375 * backInv * backInv * backInv;
                            float phase = mix( hgBack, hgFwd, 0.6 );

                            float optDepth = densitySum * stepSigma;
                            float powder = mix( 1.0 - 0.36 * exp( -optDepth * 1.3 ), 1.0, max( 0.0, cosTheta ) );
                            // direct sunlight fades exponentially with depth; multiply scattered sunlight
                            // fades with the slower two-stream law, which keeps thick clouds gray
                            float scatter = exp( -tau ) * phase * powder
                                + 0.48 / ( 1.0 + 0.32 * tau ) * mix( 1.0, min( phase, 1.3 ), 0.28 );

                            // Attenuate overhead sky ambient through column above hEff to shade flat cloud bases
                            float dayFactor = max( smoothstep( -0.1, 0.02, vSunDirection.y ), 0.03 );
                            vec3 sunColor = vSunE * vSunFex * mix( 0.011, 0.028, smoothstep( 0.0, 0.5, vSunDirection.y ) );
                            vec3 ambientScat = ( vBetaR * ( THREE_OVER_SIXTEENPI * 1.5 ) + vBetaM * ONE_OVER_FOURPI ) / ( vBetaR + vBetaMExt );
                            vec3 ambientBase = max( vec3( 0.0 ), vSunE * ambientScat * ( 1.0 - Fex ) );
                            vec3 skyAmbientTop = ambientBase * sqrt( ambientBase ) * 0.04 + vec3( 0.0, 0.0003, 0.00075 );

                            float baseAlbedo = mix( 0.42, 0.20, cloudDensity );
                            float skyAccess = exp( -overheadDepth * ( 0.65 + 1.65 * cloudDensity ) );
                            float heightBounce = baseAlbedo + ( 1.08 - baseAlbedo ) * skyAccess * mix( 0.72, 1.0, hEff );
                            vec3 cloudColor = ( skyAmbientTop * heightBounce + sunColor * scatter ) * dayFactor;

                            // Composite through sub-cloud airlight while occluding solar disc and nightsky behind clouds
                            float airFraction = mix( 0.35, 0.08, cloudElevation );
                            float cloudOpticalDepth = dot( vBetaR * sR * airFraction + vBetaMExt * sM * min( 1.0, airFraction * 2.5 ), vec3( 0.2126, 0.7152, 0.0722 ) );
                            float cloudTransmittance = exp( -cloudOpticalDepth );
                            vec3 aerialCloud = mix( skyInscatter, cloudColor, cloudTransmittance );
                            texColor = mix( texColor, aerialCloud, alpha );

                        }

                    }

                }

            }

        }

    }
"""

comptime SKY_VERTEX = (
    SKY_AIR_FUNCTIONS
    + SKY_VARYINGS
    + """
void main() {

    vec4 worldPosition = modelMatrix * vec4( position, 1.0 );
    vWorldPosition = worldPosition.xyz;

    gl_Position = projectionMatrix * modelViewMatrix * vec4( position, 1.0 );
"""
    + SKY_AIR
    + "}"
)

comptime SKY_FRAGMENT = (
    SKY_VARYINGS
    + SKY_FUNCTIONS
    + """
void main() {

    vec3 direction = normalize( vWorldPosition - cameraPosition );
"""
    + SKY_COLOR
    + """
    gl_FragColor = vec4( texColor, 1.0 );

}
"""
)

# three.js r188's `SkyNode`: both shaders in one function of a direction.
comptime SKY_FUNCTION = (
    SKY_AIR_FUNCTIONS
    + SKY_FUNCTIONS
    + """
vec4 skyColor( vec3 viewDirection ) {

    vec3 vSunDirection;
    vec3 vBetaR;
    vec3 vBetaM;
    vec3 vBetaMExt;
    vec3 vSunE;
    vec3 vSunFex;
"""
    + SKY_AIR
    + """
    vec3 direction = normalize( viewDirection );
"""
    + SKY_COLOR
    + """
    return vec4( texColor, 1.0 );

}
"""
)


struct Atmosphere(ImplicitlyCopyable):
    """The uniforms of the sky that make one planet's air.

    The presets are those of three.js's `webgl_shaders_sky` example.
    """

    # How strongly the air molecules scatter light: `rayleigh`.
    var rayleigh: Float32
    # How strongly the dust and haze scatter light: `mieCoefficient`.
    var mie_coefficient: Float32
    # How far forward the haze scatters, near one for a small glow around the
    # sun: `mieDirectionalG`.
    var mie_directional_g: Float32
    # How much further forward blue is scattered than red:
    # `mieDirectionalGSpread`.
    var mie_directional_g_spread: Float32
    # The spectrum of the haze: `mieColor`.
    var mie_color: Vector3
    # The share of the light that the haze scatters and does not absorb:
    # `mieAlbedo`.
    var mie_albedo: Vector3
    # How strongly the high air absorbs sunlight: `absorptionScale`.
    var absorption_scale: Float32
    # What the high air absorbs: `absorptionColor`. On the Earth it is ozone.
    var absorption_color: Vector3
    # The size of the sun's disc, as a multiple of the disc from the Earth:
    # `sunSize`.
    var sun_size: Float32
    # The share of the sky that clouds cover: `cloudCoverage`.
    var cloud_coverage: Float32
    # How solid the clouds are: `cloudDensity`.
    var cloud_density: Float32
    # How high the clouds are, from zero to one: `cloudElevation`.
    var cloud_elevation: Float32

    def __init__(out self):
        """Create the air of the Earth."""
        self.rayleigh = 3
        self.mie_coefficient = 0.025
        self.mie_directional_g = 0.7
        self.mie_directional_g_spread = 0
        self.mie_color = Vector3(0.451084, 0.681483, 1)
        self.mie_albedo = Vector3(1, 1, 1)
        self.absorption_scale = 1
        self.absorption_color = Vector3(0.3125, 1, 0.04375)
        self.sun_size = 1
        self.cloud_coverage = 0.4
        self.cloud_density = 0.4
        self.cloud_elevation = 0.5


def earth_atmosphere() -> Atmosphere:
    """Return the air of the Earth, three.js's `Earth` preset.

    Returns:
        The preset.
    """
    return Atmosphere()


def mars_atmosphere() -> Atmosphere:
    """Return the air of Mars, three.js's `Mars` preset: thin air, large dust
    grains, thin clouds and blue sunsets.

    Returns:
        The preset.
    """
    var air = Atmosphere()
    air.rayleigh = 0.05
    air.mie_coefficient = 0.75
    air.mie_directional_g = 0.55
    air.mie_directional_g_spread = 0.22
    air.mie_color = Vector3(1, 1, 1)
    air.mie_albedo = Vector3(0.95, 0.6, 0.48)
    air.absorption_scale = 0
    air.sun_size = 0.66
    air.cloud_coverage = 0.35
    air.cloud_density = 0.05
    air.cloud_elevation = 0.8
    return air


def titan_atmosphere() -> Atmosphere:
    """Return the air of Titan, three.js's `Titan` preset: orange smog under a
    high haze that absorbs blue.

    Returns:
        The preset.
    """
    var air = Atmosphere()
    air.rayleigh = 1
    air.mie_coefficient = 0.5
    air.mie_color = Vector3(1, 1, 1)
    air.mie_albedo = Vector3(0.9, 0.55, 0.25)
    air.absorption_scale = 50
    air.absorption_color = Vector3(0.1, 0.4, 1)
    air.sun_size = 0.11
    air.cloud_coverage = 0.2
    return air


def _fract(value: Float32) -> Float32:
    """Return the part of a number above its floor."""
    return value - floor(value)


def _wrap_cell(cell: Int) -> Float32:
    """Return a lattice coordinate, wrapped so that the texture tiles."""
    return Float32(cell % NOISE_CELLS)


def _gradient(x: Int, y: Int) -> Vector2:
    """Return the gradient at a lattice corner, three.js's `gradient`."""
    var a = _wrap_cell(x)
    var b = _wrap_cell(y)
    var p = Vector3(_fract(a * 0.1031), _fract(b * 0.1030), _fract(a * 0.0973))
    var lift = p.x * (p.y + 33.33) + p.y * (p.z + 33.33) + p.z * (p.x + 33.33)
    p = p + Vector3(lift, lift, lift)
    return Vector2(
        _fract((p.x + p.y) * p.z) * 2 - 1, _fract((p.x + p.z) * p.y) * 2 - 1
    )


def _corner(x: Int, y: Int, fx: Float32, fy: Float32) -> Float32:
    """Return the ramp of one corner's gradient at an offset from it."""
    var slope = _gradient(x, y)
    return slope.x * fx + slope.y * fy


def _fade(t: Float32) -> Float32:
    """Return the quintic fade of a fraction of a cell."""
    return t * t * t * (t * (t * 6 - 15) + 10)


def sky_noise(x: Float32, y: Float32) -> Float32:
    """Return the tiling gradient noise of the clouds, three.js's
    `SkyNoiseShader`.

    Args:
        x: The first coordinate, in cells. The noise repeats each
            `NOISE_CELLS`.
        y: The second coordinate, in cells.

    Returns:
        The noise, about -1 to 1.
    """
    var column = Int(floor(x))
    var row = Int(floor(y))
    var fx = x - Float32(column)
    var fy = y - Float32(row)
    var u = _fade(fx)
    var v = _fade(fy)
    var a = _corner(column, row, fx, fy)
    var b = _corner(column + 1, row, fx - 1, fy)
    var c = _corner(column, row + 1, fx, fy - 1)
    var d = _corner(column + 1, row + 1, fx - 1, fy - 1)
    var low = a + (b - a) * u
    var high = c + (d - c) * u
    return (low + (high - low) * v) * 1.6


def sky_noise_texture() raises -> Texture:
    """Return the texture that the clouds read their noise from.

    Returns:
        A float texture of `NOISE_SIZE` texels a side that repeats, with a mip
        chain. The noise is in the red channel.

    Raises:
        Error: Never in practice: the size is fixed.
    """
    var data = List[Float32](capacity=NOISE_SIZE * NOISE_SIZE * 4)
    var cell = Float32(NOISE_CELLS) / Float32(NOISE_SIZE)
    # Row zero of a texture is its top, and three.js draws its first row at
    # the bottom.
    for row in range(NOISE_SIZE):  # pragma: no branch
        var y = (Float32(NOISE_SIZE - 1 - row) + 0.5) * cell
        for column in range(NOISE_SIZE):  # pragma: no branch
            data.append(sky_noise((Float32(column) + 0.5) * cell, y))
            data.append(0)
            data.append(0)
            data.append(1)
    return float_texture(
        NOISE_SIZE,
        NOISE_SIZE,
        data^,
        REPEAT,
        BILINEAR,
        mipmapped=True,
        alpha=IGNORED,
    )


struct SkyNode(Copyable, Movable):
    """The sky as a function of a direction in a node graph: three.js r188's
    `sky( directionNode )`.

    ```mojo
    var sky = SkyNode()
    var graph = NodeGraph()
    var color = sky.build(graph, graph.normal_world())
    graph.set_output(COLOR_NODE, graph.swizzle(color, "xyz"))
    var program = graph.compile()
    sky.prepare(program, assets.textures.add(sky_noise_texture()))
    program.set_uniform("sunPosition", Vector3(0, 0.3, -1))
    ```

    It has the uniforms of `Sky`, and runs the same arithmetic.
    """

    # What goes before the name of each uniform. Two skies of one graph need
    # two prefixes.
    var prefix: String

    def __init__(out self, prefix: String = ""):
        """Name a sky.

        Args:
            prefix: What goes before the name of each of its uniforms, such
                as `"mars_"` for `mars_sunPosition`.
        """
        self.prefix = prefix

    def build(self, mut graph: NodeGraph, direction: NodeRef) raises -> NodeRef:
        """Build the sky into a graph.

        Args:
            graph: The graph.
            direction: The direction to look in, a `vec3` in the world. It
                can have any length but zero.

        Returns:
            The linear color, a `vec4` with an alpha of one.

        Raises:
            Error: If the direction is not a `vec3`, or the graph has a
                uniform of one of the sky's names.
        """
        return glsl_fn(
            graph, SKY_FUNCTION, "skyColor", [direction], self.prefix
        )

    def prepare(self, mut program: NodeProgram, noise: TextureId) raises:
        """Set each uniform to three.js's default. Call it after `compile`,
        and then set `sunPosition`: it starts at the origin.

        Args:
            program: The compiled graph.
            noise: The `sky_noise_texture`, in the texture store.

        Raises:
            Error: If the graph does not read this sky.
        """
        program.set_uniform(self.prefix + "turbidity", Float32(2))
        program.set_uniform(self.prefix + "sunPosition", Vector3(0, 0, 0))
        program.set_uniform(self.prefix + "cloudScale", Float32(0.0002))
        program.set_uniform(self.prefix + "cloudSpeed", Float32(0.00002))
        program.set_uniform(self.prefix + "showSunDisc", Float32(1))
        program.set_uniform(self.prefix + "time", Float32(0))
        program.set_uniform(self.prefix + "pixelAngle", Float32(0.001))
        program.set_uniform(self.prefix + "cameraDirection", Vector3(0, 0, -1))
        program.set_texture(self.prefix + "noiseMap", noise)
        # three.js's defaults are the Earth with clearer air.
        var air = Atmosphere()
        air.rayleigh = 1
        air.mie_coefficient = 0.005
        air.mie_directional_g = 0.8
        self.set_atmosphere(program, air)

    def set_atmosphere(self, mut program: NodeProgram, air: Atmosphere) raises:
        """Set the uniforms that make one planet's air.

        Args:
            program: The compiled graph.
            air: The air, such as `mars_atmosphere()`.

        Raises:
            Error: If the graph does not read this sky.
        """
        var at = self.prefix
        program.set_uniform(at + "rayleigh", air.rayleigh)
        program.set_uniform(at + "mieCoefficient", air.mie_coefficient)
        program.set_uniform(at + "mieDirectionalG", air.mie_directional_g)
        program.set_uniform(
            at + "mieDirectionalGSpread", air.mie_directional_g_spread
        )
        program.set_uniform(at + "mieColor", air.mie_color)
        program.set_uniform(at + "mieAlbedo", air.mie_albedo)
        program.set_uniform(at + "absorptionScale", air.absorption_scale)
        program.set_uniform(at + "absorptionColor", air.absorption_color)
        program.set_uniform(at + "sunSize", air.sun_size)
        program.set_uniform(at + "cloudCoverage", air.cloud_coverage)
        program.set_uniform(at + "cloudDensity", air.cloud_density)
        program.set_uniform(at + "cloudElevation", air.cloud_elevation)

    def update[
        C: Camera
    ](
        self, mut program: NodeProgram, scene: Scene, camera: C, height: Int
    ) raises:
        """Fit the clouds' detail to a view, as `Sky.update` does.

        Parameters:
            C: The camera type.

        Args:
            program: The compiled graph.
            scene: The scene the camera is in, updated.
            camera: The camera the frame is drawn through.
            height: The number of pixels in a column of the picture.

        Raises:
            Error: If `height` is not positive, the camera has no view of the
                scene, or the graph does not read this sky.
        """
        if height <= 0:
            raise Error("A sky's picture must have a positive height")
        var view = camera.view_matrix_in(scene)
        var zoom = camera.projection_matrix().get(1, 1)
        program.set_uniform(
            self.prefix + "pixelAngle", 2 / (zoom * Float32(height))
        )
        program.set_uniform(
            self.prefix + "cameraDirection",
            Vector3(-view.get(2, 0), -view.get(2, 1), -view.get(2, 2)),
        )


struct Sky(ImplicitlyCopyable):
    """A daylight sky with clouds on a box seen from inside, three.js's `Sky`.

    Put `mesh` in the scene, and scale its node up to hold the scene.
    """

    # The unit box, the shader material and the node.
    var mesh: Mesh
    # The compiled shader, in `assets.programs`: three.js's
    # `material.uniforms`.
    var program: NodeProgramId
    # The noise that the clouds read.
    var noise: TextureId

    def __init__(out self, mut assets: Assets, node: NodeId) raises:
        """Create a sky and add its box, noise, program and material to the
        stores.

        The uniforms start at three.js's defaults: `rayleigh` 1,
        `mieCoefficient` 0.005, `mieDirectionalG` 0.8, `cloudCoverage` 0.4,
        `cloudDensity` 0.4, `cloudElevation` 0.5, `cloudScale` 0.0002,
        `cloudSpeed` 0.00002, `sunSize` 1, `showSunDisc` 1 and `sunPosition`
        at the origin. `turbidity` is 2. three.js r188 deprecates it: multiply
        `mieCoefficient` by half the turbidity instead.

        Args:
            assets: The stores. The box, the noise, the program and the
                material are added to them.
            node: The scene node the sky is drawn at.

        Raises:
            Error: Never in practice: the box and the shaders are fixed.
        """
        self.noise = assets.textures.add(sky_noise_texture())
        var program = compile_shader_material(SKY_VERTEX, SKY_FRAGMENT)
        SkyNode().prepare(program, self.noise)
        self.program = assets.programs.add(program^)
        var material = shader_material(self.program, side=BACK_SIDE)
        material.depth_write = False
        var one = Length(1.0, METER)
        self.mesh = Mesh(
            assets.geometries.add(box(one, one, one)),
            assets.materials.add(material),
            node,
        )

    def set_atmosphere(self, mut assets: Assets, air: Atmosphere) raises:
        """Set the uniforms that make one planet's air.

        Args:
            assets: The stores that hold the program.
            air: The air, such as `mars_atmosphere()`.

        Raises:
            Error: If the program is not in the stores.
        """
        SkyNode().set_atmosphere(assets.programs.get(self.program), air)

    def update[
        C: Camera
    ](self, mut assets: Assets, scene: Scene, camera: C, height: Int) raises:
        """Fit the clouds' detail to a view, three.js's `onBeforeRender`.

        It sets `pixelAngle` and `cameraDirection`, which choose the mip level
        of the noise. Call it before each frame, after `Scene.update`.

        Parameters:
            C: The camera type.

        Args:
            assets: The stores that hold the program.
            scene: The scene the camera is in, updated.
            camera: The camera the frame is drawn through.
            height: The number of pixels in a column of the picture.

        Raises:
            Error: If `height` is not positive, or the camera has no view of
                the scene.
        """
        SkyNode().update(
            assets.programs.get(self.program), scene, camera, height
        )
