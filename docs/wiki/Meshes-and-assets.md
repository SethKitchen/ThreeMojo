# Meshes and assets

`objects/mesh.mojo` and `core/assets.mojo`. A `Mesh` is three ids: a geometry, a material and a scene node. `Assets` owns the geometry, materials and textures that meshes name. An `InstancedMesh`, a `BatchedMesh` and an `Lod` draw at a node too, and are described below.

![Eight cubes share one geometry on a turning ring](out/instances.png)

three.js: `Mesh`. three.js has no assets store. A JavaScript mesh holds references; a Mojo mesh holds ids.

## Assets

```mojo
var assets = Assets()
var box = assets.geometries.add(cube(Length(1.0, METER)))
var paint = assets.materials.add(Material(Color(255, 140, 40)))
var board = assets.textures.add(checkerboard(64, 8, white, blue))
```

| Store | Id type | Holds |
|---|---|---|
| `assets.geometries` | `GeometryId` | `BufferGeometry` |
| `assets.materials` | `MaterialId` | `Material` |
| `assets.textures` | `TextureId` | `Texture` |

Each store is append-only. `add` returns the id. `get(id)` returns the item, or raises for an unknown id. `count()` returns how many items there are.

## Mesh

```mojo
scene.add_mesh(Mesh(box, paint, node))
```

`Mesh(geometry, material, node, frustum_culled=True)`. The first three arguments are typed ids. Swapping two of them does not compile.

A mesh holds no transform. The node holds it. One geometry can be drawn at many nodes without a copy.

`frustum_culled` lets the renderer skip the mesh when its bounds are out of view. It is on by default, as three.js's `Object3D.frustumCulled` is. See [Renderer](Renderer#frustum-culling).

`cast_shadow` and `receive_shadow` are three.js's `castShadow` and `receiveShadow`, both off by default. A `SkinnedMesh`, an `InstancedMesh`, a `BatchedMesh`, a `Line` and `Points` take the same two flags. An `Lod` level is a node, and its meshes have their own. See [What casts and what receives](Lights#what-casts-and-what-receives).

## Several materials

A mesh can wear a list of materials. Each group of its geometry then draws with the material that its `material_index` names. three.js: `Mesh.material` as an array, with `BufferGeometry.groups`.

![A turning box, each face a different color](out/faces.png)

`examples/faces.mojo` draws this picture.

```mojo
var faces = List[MaterialId]()
for face in range(6):
    faces.append(assets.materials.add(Material(Color(40 * face, 90, 200))))
scene.add_mesh(Mesh(box, faces, node))
```

| Member | Meaning |
|---|---|
| `Mesh(geometry, materials, node, ...)` | A mesh that wears a list. The list must hold one material or more. |
| `materials` | The list, or empty for a mesh with one material. |
| `material` | The one material, or the first entry of the list. |
| `is_multi_material() -> Bool` | True when the mesh wears a list. three.js: `Array.isArray(mesh.material)`. |
| `group_material(index) -> Optional[MaterialId]` | The material of a group's `MaterialIndex`, or none past the end of the list. |

These rules are three.js's:

- A group whose index is past the end of the list draws nothing.
- A mesh with a list and a geometry without groups draws nothing.
- A mesh with one material ignores the groups and draws every triangle.
- A group that runs past the end of the index stops there. A part of a triangle is not drawn. See `BufferGeometry.triangle_run`.

The renderer makes one draw for each group. The opaque groups and the blended groups go into their own lists, as three.js's `projectObject` puts them. So a blended group of a mesh draws after every opaque group of every mesh. Each group keeps the depth of its mesh. Both rasterizers take the same prepared triangles, so the GPU draws the groups as the CPU does.

A wireframe group draws the edges of its own triangles. A shadow map draws each group that casts. The raycaster tests each group with the side of its own material. See [Raycasting](Raycasting).

The built-in geometries write the groups that three.js writes. See [Geometry](Geometry#groups). `create_meshes_from_multi_material_mesh` splits a mesh that wears a list into one mesh for each material. See [Geometry addons](Geometry-addons).

The loaders keep a list where three.js keeps one: OBJ `usemtl`, [Collada](Model-files#collada), [FBX](Model-files#fbx) and [Scene JSON](Scene-JSON). A glTF mesh of several primitives is a node of several meshes, as three.js makes a `Group` of them. The glTF, OBJ and Scene JSON exporters write a list. See [Exporters](Exporters).

A skinned mesh, an instanced mesh, a batched mesh, a line and points wear one material. three.js lets each of them wear a list. An LOD level is a node, so a mesh on it can wear a list. The FBX and Collada loaders cut a skinned geometry of several materials into one skinned mesh for each group. `BufferGeometry.group_part` gives the corners of one group as a geometry of their own.

## InstancedMesh

`objects/instanced_mesh.mojo`. An `InstancedMesh` draws one geometry with one material at many transforms, each relative to one node. three.js: `InstancedMesh`, `instanceMatrix`, `setMatrixAt`, `getMatrixAt`.

```mojo
var forest = InstancedMesh(tree, bark, node, 200)
forest.set_matrix_at(0, translation(3, 0, -4))
scene.add_instanced_mesh(forest^)
```

| Member | Meaning |
|---|---|
| `InstancedMesh(geometry, material, node, count, frustum_culled=True)` | `count` instances, each at the identity. |
| `count() -> Int` | How many instances. |
| `matrix_at(index) -> Matrix4`, `set_matrix_at(index, matrix)` | One instance's transform, relative to the node. |
| `color_at(index) -> Color`, `set_color_at(index, color)` | One instance's color. three.js: `getColorAt`, `setColorAt`. |
| `matrices` | Every transform, in order. |
| `colors` | Every color, in order, or none. three.js: `instanceColor`. |
| `morph_at(index) -> MorphInfluences`, `set_morph_at(index, influences)` | One instance's morph weights. three.js: `getMorphAt`, `setMorphAt`. |
| `morphs` | Every instance's morph weights, in order, or none. three.js: `morphTexture`. |

Moving the node moves every instance. The renderer orders every instance on its own: opaque nearest first, translucent furthest first. three.js keeps an instanced mesh's instances together. That draws a translucent instance over one it is behind when the two were added the other way round. It culls each instance on its own, so an instance out of view costs nothing. three.js culls the whole group by one bound.

An instance matrix must be affine and finite. It moves, turns, scales, shears or mirrors, and keeps `w` at one. A matrix that projects, or holds an infinity or a not-a-number, raises at `set_matrix_at`, and again when the scene renders, because the list is open.

An instance index is a plain number, as three.js's `instanceId` is. An index that names no instance raises.

### Instance colors

An instance's color multiplies the material's color, as a vertex color does. The two rasterizers see the same result, because the color is on each prepared corner. A geometry's own vertex colors multiply it again. The alpha is not changed.

An instance's morph weights work as a mesh's do: the renderer morphs each instance by its own weights. An instanced mesh has no weights until the first `set_morph_at`. That call gives every other instance no weights, so it wears no target. A weight that is not a number raises.

An instanced mesh has no colors until the first `set_color_at`. That call gives every other instance white, as three.js does. An instance appended to `matrices` after the colors has no color. `color_at` reads it as white, and the next `set_color_at` gives it white. The renderer also draws an instance past the end of `colors` in white, as three.js does. It ignores a color past the last instance.

Picking reads each instance's morph weights. Sorting instances moves those weights with their matrices. `create_meshes_from_instanced_mesh` copies each instance's weights to its new mesh.

## BatchedMesh

A `BatchedMesh` draws many geometries with one material at many transforms, each relative to one node. Each instance names its own geometry. three.js: `BatchedMesh`, `addInstance`, `deleteInstance`, `setVisibleAt`, `addGeometry`, `deleteGeometry`, `optimize`, `setCustomSort`, `setInstanceCount`, `setGeometrySize`.

```mojo
var batch = BatchedMesh(bark, node)
var oak = batch.add_instance(oak_shape, translation(-2, 0, 0))
var pine = batch.add_instance(pine_shape, translation(2, 0, 0))
scene.add_batched_mesh(batch^)
```

| Member | Meaning |
|---|---|
| `BatchedMesh(material, node, frustum_culled=True, per_object_frustum_culled=True, max_instance_count=NO_LIMIT, max_vertex_count=NO_LIMIT, max_index_count=NO_LIMIT)` | An empty batch. |
| `add_instance(geometry, matrix=Matrix4()) -> Int` | Add an instance and return its index. The lowest free index is used first. |
| `delete_instance(index)` | Delete an instance and free its index. |
| `set_visible_at(index, visible)`, `visible_at(index) -> Bool` | Show or hide an instance. |
| `is_drawn(index) -> Bool` | Whether an instance exists and is visible. |
| `geometry_at(index)`, `set_geometry_at(index, geometry)` | Which geometry one instance draws. three.js: `getGeometryIdAt`, `setGeometryIdAt`. |
| `matrix_at(index)`, `set_matrix_at(index, matrix)` | One instance's transform. Affine and finite, as an instanced mesh's. |
| `color_at(index)`, `set_color_at(index, color)` | One instance's color, white until set. It multiplies the material's color. |
| `count() -> Int` | How many indices are in use or free. |
| `instance_count() -> Int` | How many instances exist. three.js's `instanceCount`. |
| `add_geometry(id, geometry, reserved_vertex_count=-1, reserved_index_count=-1)` | Give a geometry a range of the batch's buffers. |
| `delete_geometry(id)` | Delete every instance of a geometry, and free its range. |
| `get_geometry_range_at(id) -> BatchedGeometry` | A geometry's starts, counts and reservations. |
| `optimize()` | Move the ranges in use down to close the gaps. |
| `set_instance_count(count)` | Change the largest instance count. |
| `set_geometry_size(vertices, indices)` | Change the largest vertex and index counts. |
| `unused_vertex_count()`, `unused_index_count()` | What the ranges have left. |
| `set_custom_sort(sort)`, `clear_custom_sort()` | Order the instances in view with a function of your own. |
| `instances` | Every `BatchedInstance`, by index: a geometry id, a matrix, a color and two flags. |

three.js copies the geometries into one shared buffer. Here every geometry is in the store already, so an instance names one by id. The renderer orders each instance on its own, as it orders an instanced mesh's.

### Deleting and hiding

A deleted instance keeps its index until `add_instance` uses the index again. The lowest free index goes first, as in three.js. An index that names a deleted instance raises in every method that reads one instance. A hidden instance is not drawn and not picked, as in three.js. `object_bounds` counts a hidden instance and skips a deleted one, as three.js's `computeBoundingBox` does.

### Geometry ranges

three.js's ranges are memory in the shared buffers. Here they are bookkeeping only: the same starts, counts and refusals, with no copy behind them. `add_geometry` refuses a range that does not fit in `max_vertex_count` and `max_index_count`. It also refuses a geometry with an index when the ranges before it have none, and the other way round. A freed range slot is used again by the next `add_geometry`. `optimize` moves the ranges in use down, in the order they lie, as three.js does.

An empty batch regains all of its reserved capacity. Reservation checks occur before endpoint addition, so large counts cannot wrap past the capacity limit.

`set_instance_count` first drops the deleted instances at the end, as three.js does. It refuses a count below an index in use. `set_geometry_size` refuses a negative size or a size below a range in use. An instance can still draw a geometry that has no range, as before the ranges were ported.

### Culling

With `per_object_frustum_culled`, each instance out of view is left out, as in three.js. Without it, the batch is left out only when every instance is out of view. three.js tests one sphere around all of them, which can keep a batch whose instances are all out of view. `frustum_culled` off tests nothing.

### A custom sort

`set_custom_sort` takes a function that reorders a `List[BatchedDrawItem]` in place. Each item has the instance's index and its distance in front of the camera, `z`. three.js measures `z` to the bounding sphere's center; here it is to the instance's origin, as the renderer measures every draw.

With a custom sort, the batch draws as one object at its node's depth, in the order the function leaves. three.js draws a batch as one object too. Without one, each instance sorts on its own among the scene's draws. An item that names an instance that is not drawn raises.

### Merge meshes into batches

`SceneOptimizer.to_batched_mesh(scene, assets)` in `core/scene_optimizer.mojo` merges the meshes that can be drawn as one. It is three.js's `SceneOptimizer.toBatchedMesh`. Two meshes can merge when their materials agree in everything but their color, and their geometries have the same attributes.

Each set of two or more meshes becomes one `BatchedMesh` beside the first mesh. The batch wears the first mesh's material in white. Each mesh becomes an instance: its geometry, its place relative to the batch, and its material's color. The meshes leave the scene. Then every node that carries nothing and holds nothing leaves too. The result tells how many meshes merged, into how many batches.

Only static plain meshes of one material merge. Each batch shares its parent, visibility, layers, render order, culling, and shadow settings. Material keys compare every rendering field except RGB. Geometry equality compares every attribute and its stored values, including typed and interleaved attributes.

Meshes with children, other objects on the same node, user data, morphs, custom shadow materials, instanced attributes, or a restricted draw range stay in place. Gyroscopes, clipping groups, light targets, LOD levels, and skeleton bones also stay in place. Nodes listed in `keep` also stay in place.

List camera nodes and nodes used by animation or application code in `keep`. The optimizer captures each eligible node's current transform. Later changes to its shared parent move the batch; later changes to the original mesh node do not.

three.js also merges skinned and instanced meshes as plain ones. This port keeps them intact. `to_instancing_mesh` raises, because three.js does not have it either.

## LOD

`objects/lod.mojo`. An `Lod` shows one of several objects under a node, by the camera's distance to the node. A level is any object: a node, with what it carries and what hangs under it. three.js: `LOD`, `addLevel`, `removeLevel`, `getCurrentLevel`, `getObjectForDistance`, `update`, `autoUpdate`.

```mojo
var tree = Lod(node)
tree.add_level(full_tree)                           # a node with a mesh
tree.add_level(rough_tree, Length(20.0, METER))     # a group of meshes
tree.add_level(billboard, Length(80.0, METER), 0.1)
scene.add_lod(tree^)                                # the levels become children
scene.update()
scene.update_lods(camera_position)                  # before each frame
```

| Member | Meaning |
|---|---|
| `Lod(node, auto_update=True)` | An LOD with no levels. |
| `add_level(object, distance=Length(0.0, METER), hysteresis=0)` | A node to show from `distance` on. The levels stay in order of distance. |
| `remove_level(distance) -> Optional[NodeId]` | Remove the first level at a distance, and return its node. |
| `count() -> Int`, `level_at(index) -> LodLevel` | The levels, nearest first. |
| `current_level() -> Int` | The level last chosen. three.js's `getCurrentLevel`. |
| `level_for(distance) -> Int` | Which level shows from `distance`, or -1 with no levels. The shown level keeps its hysteresis. three.js's `getObjectForDistance`. |
| `level_from(distance, shown) -> Int` | Which level shows from `distance` when `shown` shows now. Hysteresis applies. |
| `update(distance) -> Int` | Choose the level from `distance` and remember it in `shown`. |
| `shown` | The level last chosen. Zero at first. |
| `auto_update` | Whether `scene.update_lods` updates the LOD. three.js's `autoUpdate`. |
| `scene.add_lod(lod)` | Add an LOD. Each level becomes a child of its node, and only level zero shows. |
| `transition`, `transition_progress()`, `level_state(index)` | Whether adjacent levels crossfade, how far the crossfade is, and the state of one level in it. |
| `lod_opacity(state)`, `lod_dither(state, noise)` | The opacity of a level, and whether a fragment of it is drawn. three.js's `lodTransition` and `lodDither`. |
| `scene.add_lod_level(index, object, distance, hysteresis)` | Add a level to an LOD in the scene. |
| `scene.remove_lod_level(index, distance) -> Bool` | Remove a level, and take its node off the LOD's node. |
| `scene.update_lods(eye, zoom=1)` | Choose, show and hide the levels of every LOD with `auto_update`, for a camera at `eye`. |
| `scene.update_lod(index, eye, zoom=1)` | The same for one LOD, whatever its `auto_update`. |

Choosing a level shows its node and hides the other levels' nodes, as three.js's `LOD.update` sets `visible`. The renderer, the raycaster and the bounds need nothing more: they see the level that is shown, as they see any node. A hidden level casts no shadow and is not picked.

`update_lods` measures the distance from `eye` to the node's world origin and divides it by `zoom`, as three.js divides it by `camera.zoom`. It shows the last level whose distance has been reached. Below the second level's distance it shows the first. An LOD with one level or none does not change, as in three.js. `update_lods` updates the scene when it is done.

three.js's renderer calls `LOD.update(camera)` on every LOD while it draws. This renderer does not change the scene it draws. So call `scene.update_lods` before each frame, as you call `scene.update`. A scene never given `update_lods` shows level zero.

A level's `hysteresis` is a fraction of its distance, from zero to one. Once the level is shown, it keeps showing until the camera comes that fraction nearer than its distance. That stops the level flipping every frame when the camera hovers at the distance. three.js's `addLevel` takes the same fraction.

To crossfade adjacent levels, set `transition=True` on the `Lod`, as in three.js r188. The hysteresis of a level is then the band before its distance. In the band, both levels are visible and `transition_progress()` goes from zero to one. A material shows the crossfade when it asks for it, with a node of `materials/lod_nodes.mojo`:

```mojo
var graph = NodeGraph()
graph.set_output(MASK_NODE, lod_dither(graph))
material.nodes = assets.programs.add(graph.compile())
```

| Function | Meaning |
|---|---|
| `lod_dither(graph, noise=None)` | Give it to `MASK_NODE`. Each pixel shows one of the two levels, with no blending. three.js's `lodDither`. |
| `lod_transition(graph)` | Give it to `OPACITY_NODE` of a transparent material. The two opacities add up to one. three.js's `lodTransition`. |
| `lod_transition_state(graph)` | The state that both read: one for a level drawn alone. three.js's `lodTransitionState`. |

Give both levels a material with the node. The levels can share one material. Meshes, lines, points and sprites fade, and so do their shadows. The renderer gives each level in a crossfade its own copy of the program for the frame. So the CPU and the GPU need no other rule.

`Renderer.prepare` returns the corners without the copies. Use `prepare_frame` for a crossfade. A `POSITION_NODE` or a `SIZE_NODE` that reads the state reads one.

Without a node, both levels draw whole. `lod_opacity(state)` and `lod_dither(state, noise)` give the same numbers to a program of your own.

A distance is a `Length`. A bare number does not compile. A negative distance raises. A hysteresis outside zero to one raises. A level that is the LOD's own node, a node that is a level already, or a node above the LOD's node raises.

`raycaster.intersect_lod(scene, assets, index)` is three.js's `LOD.raycast`. It tests the meshes on the node of the level that the ray's origin picks. `intersect_scene` finds the level meshes as meshes, once.

## Impostors

An impostor is a card of two triangles that shows baked views of an object. Use it as the last level of an LOD, or for each tree of a far forest. `objects/impostor_atlas.mojo` bakes the views, and `objects/impostor.mojo` draws the card. three.js: `ImpostorAtlas`, `Impostor` and `ImpostorUtils`.

```mojo
scene.update()
var atlas = ImpostorAtlas(scene, assets, tree)      # bake the node and all under it
var far = scene.add(Object3D())
var impostor = Impostor(scene, assets, atlas, far)  # hang a card on a node
scene.add_lod_level(lod, far, Length(80.0, METER), 0)

scene.update()                                      # before each frame
impostor.face(scene, assets, atlas, view_of(camera, scene))
```

The atlas has one column of views for each azimuth around the y axis of the object, and one row for each elevation. The bake writes two textures: the unlit color with the coverage in its alpha, and the normal in the space of the object. So the scene's lights light the card.

| `ImpostorOptions` field | Meaning | Default |
|---|---|---|
| `azimuths` | The views around the y axis. | 8 |
| `elevations` | The rows, from the horizon up. | 3 |
| `max_elevation` | The elevation of the highest row, an `Angle`. | 0.8 radians |
| `tile_width` | The width of a view in texels. The height follows the shape of the object. | 128 |
| `samples` | The samples of each texel: 0, 1, 4 or 16. | 4 |
| `alpha_test` | The alpha test of the material. | 0.5 |
| `blend` | `IMPOSTOR_LINEAR` blends the four nearest views. `IMPOSTOR_DITHER` picks one of the two rows for each pixel, and reads half the views. | `IMPOSTOR_LINEAR` |

| Function | Meaning |
|---|---|
| `ImpostorAtlas(scene, assets, node, options)` | Bake a node. A mesh on a node that is not visible is left out. A skinned mesh is baked at rest, and an instanced mesh as one instance. |
| `atlas.bake(scene, assets)` | Bake again, after a change of the object or of `atlas.options`. The ids stay the same. |
| `atlas.material`, `atlas.albedo`, `atlas.normal` | The material of the cards and the two textures. |
| `atlas.layout` | The size and the place of each view, an `ImpostorLayout`. |
| `impostor.face(scene, assets, atlas, view)` | Turn the card toward a camera. |
| `impostor.cast(scene, assets, atlas, view)` | Turn a second card toward a light. It casts the shadow, and draws nothing. |
| `view_of(camera, scene)` | Where a camera sees impostors from. For a directional light, use `ImpostorView(toward_the_light, False)`. |

Make a material of your own with `impostor_sample(graph, layout, albedo, map, blend)` from `materials/impostor_nodes.mojo`. It is three.js's `ImpostorAtlas.sample`. Set `atlas.material` before you make the impostors.

### Differences from three.js

- three.js bakes an atlas and turns its cards while it draws. This renderer does not change the scene or the assets it draws. Bake before a frame, and call `face` for each camera.
- One card casts a shadow for one light.
- The bake has no other outputs. three.js's `outputs` adds atlases of nodes.
- `screenRadius` and `shadowScreenRadius` are not here. Only the WebGPU meshlet pipeline of three.js reads them.

## Rules

- The node must exist in the scene when `add_mesh` is called.
- The geometry and material are checked when the scene renders. The scene does not see the assets.
- A material's texture id is checked when the scene renders too.

## Ids

Every id wraps one integer in a struct. The wrapper costs nothing at run time. The compiler refuses a bare integer, and `tests/compile_fail/` proves it. See [Why types and checks both exist](Why-types-and-checks-both-exist).
