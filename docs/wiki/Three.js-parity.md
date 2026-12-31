# Three.js parity

ThreeMojo follows three.js r188. A feature that three.js r187 or r188 added or corrected is here, unless this page names it.

The port covers the parts of three.js that do not need a browser. The [README](https://github.com/SethKitchen/ThreeMojo#out-of-scope) lists what is out of scope.

## What changed for r188

| Area | Changes | Page |
|---|---|---|
| Materials | EON diffuse roughness, multiple scattering, multi-bounce occlusion, PMREM | [Materials](Materials) |
| Renderer | Background blur, dithering | [Renderer](Renderer) |
| Volumes | Emission, anisotropy, adaptive steps | [Node materials](Node-materials#volume-rendering) |
| Sky and water | Clouds, planet presets, sun size, water shading | [Scene objects](Scene-objects#sky) |
| Light probes | Overlapping grids, voxel baker | [Lighting addons](Lighting-addons#light-probe-grid) |
| Light maps | Light mapper, radiosity, seams, gutters | [Light mapper](Light-mapper) |
| Post-processing | GTAO, SSR, SVGF denoiser, TRAA, TAAU | [Post-processing](Post-processing) |
| Splats | Mip-splatting | [Gaussian splats](Gaussian-splats) |
| Objects | Pivot, LOD crossfade, impostors | [Meshes and assets](Meshes-and-assets) |
| Nodes | `SkyNode`, `glsl_fn`, uniform arrays, storage structs, indirect lights | [Node materials](Node-materials) |
| Files | Corrections to most loaders and exporters, more MaterialX nodes | [Model files](Model-files) |

A picture can differ from one that an older version of this port drew. r188 changed how materials reflect their environment, how occlusion darkens them, and how the Sky and small splats look.

The pictures in this wiki are from before r188, except the picture of the Sky. Run an example to see what it draws now.

## What is not here yet

These changes apply to this port. [Issue 1172](https://github.com/SethKitchen/ThreeMojo/issues/1172) tracks them.

- `backgroundNode` and `environmentNode` of a scene. Both rasterizers read a background without a node program. Draw the nodes on a box that is seen from inside, or into a cube texture with `scene_cube`.
- A builtin context that acts on a whole pass or on one light. The [indirect lights](Node-materials#light-from-another-pass) are outputs of a material's graph. `RECEIVED_SHADOW_NODE` shapes the shadow of every light, and `builtinShadowContext` shapes one.
- The `lights` option of `LightMapper`. Use `analytic_lights` of `RayTracedRadiosity`.
- Arrays of structs in a storage buffer. See [Compute nodes](Compute-nodes#a-buffer-that-is-one-struct).

## What three.js removed and this port keeps

three.js r188 removed these addons. They stay here, because they work and other code can use them.

- `SSRPass`, `GTAOPass`, `SAOPass`, `SSAOPass`, `TAARenderPass` and `SavePass`
- `Refractor`, `Water2` and `ReflectorForSSRPass`
- `ProgressiveLightMap`
- `vxgiIrradiance`, which is `VxgiIrradiance` here
- The shaders that only those passes used

New code can use the node passes. They get the corrections of later releases.
