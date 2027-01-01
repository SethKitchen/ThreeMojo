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
| Scene nodes | `scene.backgroundNode` and `scene.environmentNode` | [Node materials](Node-materials#a-background-or-an-environment-of-nodes) |
| Nodes | `SkyNode`, `glsl_fn`, uniform arrays, storage structs, indirect lights | [Node materials](Node-materials) |
| Files | Corrections to most loaders and exporters, more MaterialX nodes | [Model files](Model-files) |

A picture can differ from one that an older version of this port drew. r188 changed how materials reflect their environment, how occlusion darkens them, and how the Sky and small splats look.

The pictures in this wiki are from before r188, except the picture of the Sky. Run an example to see what it draws now.

## Where the behavior differs

Each feature of r188 is here. Some act in a different way.

- An environment node is baked into a cube. It cannot read the position of the surface. Call `update` again when it changes. See [Node materials](Node-materials).
- A builtin context cannot read a custom attribute or the scene behind the surface. Lines, points, sprites and wireframes read no context.
- `LightMapper` does not bake a hidden light. It refuses a light of a cascaded shadow map.
- A storage struct cannot hold a matrix. An array of structs cannot hold a member that is an array.

## What three.js removed and this port keeps

three.js r188 removed these addons. They stay here, because they work and other code can use them.

- `SSRPass`, `GTAOPass`, `SAOPass`, `SSAOPass`, `TAARenderPass` and `SavePass`
- `Refractor`, `Water2` and `ReflectorForSSRPass`
- `ProgressiveLightMap`
- `vxgiIrradiance`, which is `VxgiIrradiance` here
- The shaders that only those passes used

New code can use the node passes. They get the corrections of later releases.
