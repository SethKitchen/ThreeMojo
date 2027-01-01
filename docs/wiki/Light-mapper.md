# Light mapper

`renderers/light_mapper.mojo` bakes indirect light into a light map. It is three.js r188's `LightMapper`. `renderers/ray_traced_radiosity.mojo` gives it the light. It is three.js r188's `RayTracedRadiosity`. Bake once, and then the light of lamps, skies and bounces costs one texture read.

```mojo
var radiosity = RayTracedRadiosity()
radiosity.update(scene, assets)

var mapper = LightMapper(256)
mapper.add_object(scene, assets, floor)
mapper.add_object(scene, assets, wall)
mapper.update(scene, assets, radiosity, samples=64)

var map = assets.textures.add(mapper.texture())
assets.materials.materials[paint.value].light_map = map
```

## The light map coordinates

Each mesh must have a `uv1`. No two triangles can cover the same texel. Leave three texels between two charts. A chart is a set of triangles that touch on the light map. `add_object` raises if there is no `uv1`.

## The samples

`update(scene, assets, source, samples)` adds samples. Each sample draws the meshes into the map, moved by a part of a texel. A texel holds the average of its samples. So you can call `update` once a frame, and the map gets better.

Call `reset` when a mesh or a light moves. The next `update` then starts a new map.

`texture` returns the map as a float texture. It holds linear irradiance in lux, not divided by pi. Its alpha is one where a sample reached the texel. The two texels around a chart take the average color of the covered texels near them.

## The radiosity

`RayTracedRadiosity.update(scene, assets)` reads the visible meshes and the lights. Then it solves the bounces into a light map of its own. Call it again when the scene changes.

| Setting | Default | Meaning |
| --- | --- | --- |
| `rays` | 8 | The rays of a point for each sample |
| `bounces` | 16 | The rounds that solve the bounces. Zero leaves the bounces out |
| `cache_samples` | 32 | The samples of the last round |
| `cache_size` | 256 | The width of the bounces' light map, in texels |
| `bias` | 0.001 m | The distance from the surface to the start of a ray |
| `analytic_lights` | off | Bake the direct light of directional, point and spot lights too |

These things give light:

- Each surface with an `emissive` color, and each `BASIC` material.
- A cube background or an equirectangular background, times `background_intensity`.
- Each surface that light bounces from. The bounces include the light of directional, point and spot lights.

The direct light of directional, point and spot lights is not in the map, because the materials add it. Set `analytic_lights` to bake it, and then take the lights out of the scene.

Only the colors of the materials are read. A texture map is not read. All surfaces are opaque. A mesh with no `uv1` stops light and reflects none.

## The direct light

The materials add the direct light of each lamp in each frame. For a lamp that does not move, bake this light too. Give the lights to the light mapper. This is three.js's `lights` option.

```mojo
var lights = bake_lights(renderer, scene, assets, [0, 2])
var mapper = LightMapper(256, lights=lights^)
```

- `bake_lights` takes places in `scene.lights`. It draws the shadow maps with the renderer's `shadow_map_type`.
- A mesh takes a shadow only when its `receive_shadow` is on.
- Directional, point, spot, hemisphere and ambient lights and light probes are baked. A rectangle light gives no light to a diffuse surface here, as in three.js.
- Call `bake_lights` again and call `reset` when a light or a mesh moves. Set the result in `mapper.lights`.
- Take the lights out of the scene after the bake. If you do not, they light each surface twice.
- Do not set `analytic_lights` for the same lights. It bakes the same light with shadow rays.

## Another source

`IrradianceSource` is a trait with two methods. `begin_sample` is called once before each sample. `irradiance(point)` returns the light on a `BakePoint`. Write a type with these methods to bake light from another method.

`renderers/vxgi_irradiance.mojo` bakes the light of a [voxel volume](Voxel-global-illumination). It is three.js r187's `vxgiIrradiance`. three.js r188 removed it.

```mojo
var volume = VXGIVolume()
volume.update(scene, assets)
var source = VxgiIrradiance(volume^)
mapper.update(scene, assets, source, samples=64)
```

Each sample traces 8 cones. Give `cones` for another count.

## The inputs of a denoiser

- `LightMapper(size, variance=True)` keeps the noise. `variance_texture` returns the variance of each texel's mean luminance, and minus one for a texel with no sample.
- `LightMapper(size, guides=True)` keeps the surface. `position_texture` returns the position, with the number of the chart in alpha. `normal_texture` returns the normal.

## Stitch the seams and fill the gutters

A smooth surface that is cut into two charts shows a line at the cut. `renderers/seam_stitch.mojo` removes it. It is three.js r188's `SeamStitchGenerator`. Empty texels between the charts make dark lines when a mip level reads them. `render/gutter_fill.mojo` fills them. It is three.js r188's `GutterFillGenerator`.

```mojo
var seams = find_seams(scene, assets, [floor, wall])
var stitched = stitch_seams(mapper.texture(), seams)
var map = assets.textures.add(fill_gutters(stitched, mipmapped=True))
```

- `find_seams` takes places in `scene.meshes`. A seam is an edge of two triangles that is at two places of the map. The normals must be within 26 degrees.
- `stitch_seams` changes the texels near a seam until both sides read the same. `iterations` is 64 by default.
- `fill_gutters` gives each texel outside of the charts the color of the nearest charts. A covered texel does not change.
- Find the seams once. Use them again for each map of the same meshes.

## The triangle hierarchy

`math/triangle_bvh.mojo` finds what a ray hits. It takes the place of the `three-mesh-bvh` package. `TriangleBvh(corners)` takes three corners for each triangle. `first_hit` returns the closest hit. `any_hit` returns whether something is in the way.

## Where this port differs

- The rays are traced on the CPU. three.js needs WebGPU.
- The sums are 64-bit floats. three.js can have half floats, and then it stops at 1024 samples.
- A light that is hidden is not baked. three.js bakes each light in its list. A cascade of a `CSM` is refused.
- The sky is read from its own texels. three.js reads the first level of its PMREM.
- `add_object` does not make `uv1`. three.js makes it with `unwrapUVs`. The port of that function is `core/unwrap_uvs.mojo`.
