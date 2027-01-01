# Lighting addons

This page describes five lighting addons from three.js. They are a sun, an IES spot light, a projector, a grid of light probes and an environment of one color. Each one lights a surface on both rasterizers, and the parity tests hold the two to the same pixels.

![A low sun walks around a cube and throws a long shadow](out/lighting.png)

`examples/sunlight.mojo` draws this picture.

three.js: `SunLight` and `SunLightShadow`, `IESSpotLight`, `ProjectorLight`, `LightProbeGrid` with `LightProbeGridUtils` and `LightProbeGridHelper`, and `ColorEnvironment`.

| Addon | Module | Builder |
|---|---|---|
| Sun | `lights/sun_light.mojo` | `SunLight(scene, color, intensity)` |
| IES spot light | `lights/ies_spot_light.mojo` | `ies_spot_light(color, node, ies_map, ...)` |
| Projector | `lights/projector_light.mojo` | `projector_light(color, node, ..., aspect)` |
| Light probe grid | `lights/light_probe_grid.mojo` | `LightProbeGrid(width, height, depth, ...)` |
| Grid bake | `renderers/light_probe_grid_utils.mojo` | `bake_light_probe_grid(grid, renderer, scene, assets)` |
| Grid helper | `helpers/light_probe_grid.mojo` | `LightProbeGridHelper(grid, scene, assets)` |
| Color environment | `environments/color_environment.mojo` | `color_environment(assets, color)` |

## Sun

A `SunLight` is a light with a position and no target. Its light travels from its position toward the world origin. Its shadow is two cascades, each fit to one slice of what the camera sees.

```mojo
var sun = SunLight(scene, Color(255, 250, 240), 3.0)
sun.cast_shadow = True
scene.node(sun.node).set_position(-1, 2, 1)
# For each frame, after the camera moves:
sun.update(scene, camera)
var frame = renderer.render(scene, assets, camera)
```

three.js: `new SunLight( color, intensity )`. The sun's node is its `position`, and it starts at `(0, 1, 0)`, as three.js's `Object3D.DEFAULT_UP`. `cast_shadow` is off by default, as on every three.js light. `sun.shadow` is a `LightShadow` with three.js's `SunLightShadow` defaults. The map is 1024 texels, the near plane 0.5 m and the far plane 500 m.

The constructor adds the node and two directional lights, one for each cascade. `update` gives both lights the sun's color, intensity, shadow and `cast_shadow`, and fits their cameras. `fit_sun` is three.js's `SunLightShadow.updateMatrices`:

1. It splits the view's depth halfway between an even and a logarithmic split. The depth ends at the nearer of the two far planes.
2. It turns the view's eight corners into the light's frame. Up is `+y`, or `+z` when the light is within about eight degrees of vertical.
3. Each cascade reaches from the fade start of the cascade before it to its split. Its corners are enclosed in a sphere: their middle, and the distance to the furthest.
4. It pads the radius by half a texel and rounds the middle to whole texels.
5. It puts the camera half a near plane above the caster ceiling: the highest corner, raised by the view's depth. The far plane reaches the lowest corner of the cascade.

The cascades blend as three.js's `SunShadowNode` blends them. The last tenth of each cascade fades into the next. Past the last cascade the light has no shadow. Each cascade light carries a `ShadowCascade` of `SUN_BLEND`, and `sun_reach` splits the light between the two. The shares add to one light at every depth.

three.js draws both cascades into one atlas, each tile inset by `ceil( radius ) + 1` texels. Here each cascade has a map of its own, the size of the tile less its inset: 1020 texels for a map of 1024.

`CascadeBlend` is a type, so a bare integer does not compile. `CSM_BLEND` is the blend of a `CSM`, and `SUN_BLEND` is the blend of a sun. `NODE_BLEND` is the blend of a [`CSMShadowNode`](Lights#a-cascaded-shadow-for-one-light).

A rejected `SunLight.update` leaves the scene's cascade lights and node transforms unchanged. The update validates both candidate lights and their node mappings before it writes to the scene. `fit_sun` checks its shadow settings before it fits the cameras.

## IES spot light

An IES spot light is a spot light whose beam comes from a measured profile, not from a cone. `loaders/ies.mojo` reads the profile, and `ies_texture` stores it as a texture.

```mojo
var lamp = read_ies("assets/ies/full.ies")
var profile = assets.textures.add(ies_texture(lamp, IES_FLOAT))
scene.add_light(ies_spot_light(Color(255, 240, 220), lamp_node, profile, 40.0))
```

The light reads the profile across at the angle off its axis, and down at the angle around its axis, linearly. The angle around the axis comes from the place of the surface in the light's shadow camera. So a profile that is not the same all around turns with the light. A profile of one row is the same all around. This is three.js's `IESSpotLightNode.getSpotAttenuation`.

The profile replaces the cone. The light keeps its distance falloff, its shadow and its map.

`ies_spot_light` takes the numbers of `spot_light`, in the same order, after `ies_map`. The angle still sets the shadow camera and the frame of the map. With `ies_map` set to `NO_TEXTURE`, the light keeps its cone, as three.js's does when `iesMap` is null.

## Projector

A projector is a spot light whose beam is the rectangle that its shadow camera sees. `aspect` is the width of the rectangle over its height.

```mojo
var projector = projector_light(Color(255, 255, 255), beam_node, 40.0, angle=Angle(35.0, DEGREE))
projector.map = assets.textures.add(slide)
scene.add_light(projector)
```

With `aspect` set to `ASPECT_FROM_MAP`, the default, the aspect is the width of the map over its height. With no map, it is one. `projector_aspect` gives the value. The shadow camera and the frame of the map use the same aspect, so a picture keeps its proportions.

The beam fades in from the edge of the rectangle. `projector_attenuation` is three.js's `ProjectorLightNode.getSpotAttenuation`:

| Step | Arithmetic |
|---|---|
| Position | The fragment's world position through the shadow camera. Behind the light, where `w` is not positive, the beam is zero. |
| Distance | `sd_box(uv - 0.5, 0.5)`: negative inside the rectangle, zero on its edge. |
| Fade | `saturate(-2 * distance / acos(penumbra_cos))`. |
| Cap | `penumbra_cos` is `min(cos(angle * (1 - penumbra)), 0.99999)`. |

A narrow cone gives a factor above one, so most of the rectangle is at full light. A penumbra of one gives a thin band at the edge.

## Spot shapes and profiles

`SpotShape` says what shapes the beam of a spot light: `CONE_SPOT`, `IES_SPOT` or `PROJECTOR_SPOT`. It is a type, so a bare integer does not compile. The light holds it in `spot_shape`, with `ies_map` and `aspect`.

The beam of an IES spot light or a projector needs the textures, which `Lighting` does not hold. `Renderer.spot_profiles` builds one `SpotProfile` for each such light, as `Renderer.spot_light_maps` builds the maps. `Lighting` takes them in its `profiles` argument. `Renderer.render` builds them in every shading mode, because the beam is not the texture of a surface.

```mojo
var lighting = Lighting(
    scene,
    shadows=renderer.shadow_maps(scene, assets),
    spot_maps=renderer.spot_light_maps(scene, assets),
    profiles=renderer.spot_profiles(scene, assets),
)
```

`Lighting.spot_attenuation` gives the beam of one spot light. Every lit kind reads it where it read the cone. That is the diffuse term, the highlight, the toon ramp, the scattered light, the physical lobe, the Gouraud vertex and each volume ray step.

## Light probe grid

A `LightProbeGrid` is a box around its `position`, with a light probe at each point of a regular grid in the box. Each probe holds nine spherical harmonic colors. A surface takes the probes around it and adds their irradiance at its normal to its indirect light.

```mojo
var grid = LightProbeGrid(Length(10.0, METER), Length(3.0, METER), Length(10.0, METER))
bake_light_probe_grid(grid, renderer, scene, assets)
renderer.set_light_probe_grid(grid^)
```

three.js: `new LightProbeGrid( width, height, depth, widthProbes, heightProbes, depthProbes )`. A count left at `AUTO_PROBES` is `max( 1, round( size ) )`, as in three.js. The box is split into one cell for each probe. `get_probe_position(x, y, z)` gives where a probe stands: in the middle of its cell.

So the outermost probes are half a cell inside the box, and not in the walls that the box follows. This changed in r187. `index(x, y, z)` gives the place of a probe in `probes`, with x fastest.

| Member | three.js | Meaning |
|---|---|---|
| `width`, `height`, `depth` | the same | The size of the box. |
| `resolution_x`, `resolution_y`, `resolution_z` | `resolution` | How many probes along each axis. |
| `position` | `position` | The middle of the box. |
| `intensity` | `intensity` | What the irradiance is multiplied by. |
| `priority` | `priority` | Which grid wins where boxes overlap. The highest wins. |

`validate()` requires one stored probe per grid point and finite coefficients before and after intensity scaling. Call it after edits to the counts or probe array. The renderer and `Lighting` check a nonempty grid before they adopt it. Counts must fit the shared host and device indices; invalid counts fail before allocation.

### More than one grid

One grid lights a surface. Where boxes overlap, the grid with the highest `priority` wins. On a tie, the last grid that you added wins, as in three.js. `set_light_probe_grid` replaces each grid that the renderer holds. `add_light_probe_grid` adds one.

```mojo
renderer.set_light_probe_grid(city^)
renderer.add_light_probe_grid(room^)
```

### The bake

`bake_light_probe_grid` is three.js's `LightProbeGrid.bake`. For each probe it draws the scene into a cube with `scene_cube`. Then `project_sh` adds up every texel of the cube, times the basis and the solid angle of the texel. A bounce count above 16777216 is refused.

| Option | Default | Meaning |
|---|---|---|
| `cubemap_size` | `8` | How many texels a side each cube is. |
| `near`, `far` | `0.1 m`, `100 m` | The planes of each cube. |
| `bounces` | `0` | How many more passes to draw. Each pass is lit by the grid that the pass before left. |
| `start`, `count` | `0`, `ALL_PROBES` | Which steps of the bake to do. The steps go along x, then z, then y. |
| `lit_by` | none | The grid that lights the first pass. This is three.js's `pass` above zero. |

The renderer's other grids light the bake outside the box of the grid. The first pass does not see the grid's own light.

To bounce light over ranges, bake the whole grid first. Then copy it, and give the copy as `lit_by` to each range of the next pass.

A sun's shadow is fit to one view camera, and a cube has six. So `replace_sun_lights` draws each sun that casts as one directional light, as three.js's `LightProbeGridUtils` does. Its shadow camera is fit to the sphere around every mesh that casts. `restore_sun_lights` puts the sun back after the bake, also when the bake raises.

Replacement reads all suns before it changes the scene. A failed replacement leaves all suns unchanged.

### The bake from voxels

`renderers/light_probe_voxel_baker.mojo` is three.js r188's `LightProbeGridVoxelBaker`. It fills a box of voxels with the colors of the scene, and walks rays from each probe through them. It draws nothing, so its cost does not grow with the triangles. Use it for a city or a hall.

```mojo
var baker = LightProbeGridVoxelBaker(grid)
baker.voxelize_scene(grid, scene, assets)
baker.start_bake(scene, assets)
while baker.baking:
    baker.step(grid)
renderer.set_light_probe_grid(grid)
```

- It reads the first directional light or sun, the surfaces that give light, and the diffuse bounces. It also reads the background, or the background node at time zero. It does not read the other lights. Use `bake_light_probe_grid` for them.
- `voxelize_boxes(grid, boxes)` takes a list of `VoxelBox` in place of a scene. Each tower of a [city](Procedural-generators) has such a box: `box_center`, `box_size` and `color`.
- `voxel_size` is the grid's longest side over 128 by default. `rays` is 128 and `bounces` is 2.
- A voxel is solid when a triangle goes through it. A thin railing blocks light as a wall does. Put it on another layer, and give `layers` to `voxelize_scene`.
- A probe in a solid voxel traces no ray. It takes the light of the probes around it.
- `seeds` are points in open air. With seeds, a probe that their air does not reach is filled in the same way.
- `step` traces `layers_per_step` level layers. Call it once a frame to spread the bake. `progress` returns how much is done.
- To light the probes with a `Sky`, draw it with `scene_cube` and give the cube to `start_bake`. Hide the sun's disc first, because the sun is a light of its own.

### The lookup

The lookup is three.js's `LightProbeGridNode`:

1. The surface moves half a probe spacing along its normal, so it does not read the probe behind it.
2. `grid_holds` tells if the moved position is in the box. A surface outside the box takes nothing. On an axis with one probe, this test does not move the surface.
3. The position is clamped to the outermost probes. `grid_taps` gives the eight probes around it and their weights, a trilinear read.
4. Both rasterizers blend the coefficients lane by lane over the eight corners, then sum the irradiance in index order.
5. The irradiance is held at zero or above and multiplied by `intensity`.

`Lighting.ambient_at` adds the result to the ambient term and the light probes. `Lighting` holds each grid with the intensity already multiplied in. The intensity is not negative, so the order does not change the result.

### The helper

`LightProbeGridHelper(grid, scene, assets, sphere_size, parent)` adds a sphere at each probe. Each sphere shows the irradiance of its probe at its normal, held at zero or above. It is not divided by pi and the intensity is not applied, as in three.js's helper. The default `sphere_size` is 0.12 m, and each sphere has sixteen segments each way. Call `update(grid, assets)` after a new bake.

## Color environment

`color_environment(assets, color)` is a scene that is one color in every direction. It holds one unlit sphere of radius one with sixteen segments each way, seen from inside: three.js's `ColorEnvironment`. Draw it into a cube with `pmrem_from_scene` to get an even environment with no image file.

```mojo
var white = color_environment(assets, Color(255, 255, 255))
scene.environment = assets.cube_textures.add(pmrem_from_scene(renderer, white, assets))
```

The color is decoded from sRGB to linear light. A probe baked in it holds an irradiance of pi times the color in every direction.

## The GPU

A spot light takes sixteen floats in the light buffer. The sixteenth is where its profile begins, or `NO_SHADOW` for a cone. The profiles follow the spot light maps. Each is its shape, the slot of its IES profile in the texture table, and the sixteen floats of its frame.

The kernel reads an IES profile from the texture buffer that it already has, through the same filter as the host. `GpuRenderer.draw` refuses a profile that names a texture it did not upload.

The grids follow the profiles, as `LightProbeGrid.flatten` lays each out. Each has the two corners, the three counts, a flag that tells if another grid follows, and 27 floats for each probe. The winner of an overlap is first. The header float `LIGHTS_GRID` says where the first grid begins, or holds `NO_SHADOW`. Nothing is added to the kernel's arguments. See [GPU backend](GPU-backend).

A directional light takes fifteen floats. The last three of its cascade are its `CascadeBlend`, its fade start and where the cascade before it ends. A `NODE_BLEND` cascade has no fade start, so that float holds its near plane as a fraction of its span.

## Errors

- `Light.validate` refuses a `SpotShape` that is none of the three. It refuses a shape other than `CONE_SPOT` on a light that is not a spot light.
- `Light.validate` refuses an `ies_map` on a light that is not an `IES_SPOT`. It refuses a projector's aspect that is negative or not finite.
- `Lighting` refuses an IES spot light with a profile, or a projector, that has no `SpotProfile`. It refuses a profile that names a missing light or a light of another shape.
- `SpotProfile` refuses a shape that is not `IES_SPOT` or `PROJECTOR_SPOT`, and an IES profile with no texture or a blank one.
- `LightProbeGrid.validate` refuses a count below one, a size that is not a positive length and a position that is not finite. It refuses an intensity that is negative or not finite, a priority that is not finite, and a coefficient that is not finite.
- `bake_light_probe_grid` refuses a range outside the grid, negative bounces, and bounces over part of the grid.
- A bounce count above 16777216 is refused.
- `SunLight.update` refuses a scene that does not hold the sun's cascades, a sun at the origin, and a shadow that `LightShadow.validate` refuses.
- `ShadowCascade.validate` refuses a `CascadeBlend` that is none of the three. It refuses a `SUN_BLEND` cascade that fades after it ends or ramps in before it starts.

## What is not ported

- three.js adds a `LightProbeGrid` to the scene. Here the renderer holds the grids, as it holds the LTC tables. Call `Renderer.set_light_probe_grid`.
- three.js keeps the probes in seven 3D textures of half floats and bakes them on the GPU. Here the probes are a list of 32-bit floats, and the bake draws each cube on the host.
- The bake takes the casters from the meshes alone, not from instanced, skinned or batched meshes.
- A sun's cascade cameras look along the light with this project's `up`. Their square can turn about the axis relative to three.js's, so the texels are snapped on another grid.
- `lighting/` in three.js has no package here. The grid is in `lights/`, beside `light_probe.mojo`, and its bake is in `renderers/`, because it draws.
- An IES spot light, a projector, a sun and a grid cannot be read from or written to Scene JSON.
- The color environment has no `dispose`, because the assets own the geometry and the material.
