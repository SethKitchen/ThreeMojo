# Geometry addons

The geometry addons of three.js's `examples/jsm/`: two more geometries, four modifiers, the rest of `BufferGeometryUtils`, MikkTSpace tangents, `SceneUtils`, NURBS and the named curves. It also covers the geometry tools of `misc/` and `GeometryUtils`. Each module is a line-by-line port. Its tests check it against values that three.js calculated under node.

| Module | three.js |
|---|---|
| `geometries/teapot.mojo` | `TeapotGeometry` |
| `geometries/box_line.mojo` | `BoxLineGeometry` |
| `geometries/tessellate.mojo` | `TessellateModifier` |
| `geometries/simplify.mojo` | `SimplifyModifier` |
| `geometries/edge_split.mojo` | `EdgeSplitModifier` |
| `geometries/curve_modifier.mojo` | `Flow`, `InstancedFlow` |
| `geometries/attribute_utils.mojo` | `mergeAttributes`, `interleaveAttributes`, `deinterleaveAttribute`, `deinterleaveGeometry`, `estimateBytesUsed`, `toTrianglesDrawMode`, `mergeGroups`, `computeMorphedAttributes` |
| `geometries/mikktspace.mojo` | `computeMikkTSpaceTangents`, and `mikktspace.c` |
| `core/scene_utils.mojo` | `createMeshesFromInstancedMesh`, `createMultiMaterialObject`, `sortInstancedMesh`, `reduceVertices` |
| `math/nurbs.mojo` | `NURBSUtils`, `NURBSCurve`, `NURBSSurface`, `NURBSVolume` |
| `math/curve_extras.mojo` | `CurveExtras` |
| `math/space_curve.mojo` | the base `Curve`: arc lengths, spaced points, Frenet frames |
| `geometries/curves.mojo` | `GeometryUtils`: `hilbert2D`, `hilbert3D`, `gosper` |
| `geometries/roller_coaster.mojo` | `RollerCoasterGeometry`, `RollerCoasterLiftersGeometry`, `RollerCoasterShadowGeometry`, `SkyGeometry`, `TreesGeometry` |
| `geometries/tube_painter.mojo` | `TubePainter` |
| `core/unwrap_uvs.mojo` | `unwrapUVs` |
| `render/baked_map.mojo` | `SeamStitchGenerator`, `GutterFillGenerator` |
| `geometries/convex_object_breaker.mojo` | `ConvexObjectBreaker` |

`mergeGeometries`, `mergeVertices` and `toCreasedNormals` are in `geometries/utils.mojo`. See [Geometry](Geometry#merge-weld-and-tangents).

## Teapot

`teapot(size, segments, bottom, lid, body, fit_lid, blinn)` is the Utah teapot. It has 32 bicubic Bezier patches. Each patch is a grid of `segments + 1` by `segments + 1` vertices. A patch of more than 16777216 cells is refused.

![The Utah teapot turns under a lamp](out/teapot.png)

`examples/utah.mojo` draws this picture.

| Argument | Meaning |
|---|---|
| `size` | Half the height. 50 meters by default, as three.js has 50 units. |
| `segments` | Cells along each side of a patch, two or more. Ten by default. |
| `bottom`, `lid`, `body` | Which parts to make. |
| `fit_lid` | Widen the lid by 7.7 % so that it meets the rim. |
| `blinn` | Keep Jim Blinn's shorter proportions. |

A triangle with two corners in one place is dropped, as in three.js. three.js raises a count of segments below two to two. This port refuses it.

## Box lines

`box_line(width, height, depth, width_segments, height_segments, depth_segments)` is a box as line segments. Draw it with a `LineSegments`. Each segment boundary gives a ring of four sticks round the box. The three extents must be finite and positive. More than 16777216 segments on one side is refused.

## Tessellate

`tessellate(geometry, max_edge_length, max_iterations)` cuts every triangle in two across its longest edge until no edge is longer than the limit. The passes stop after `max_iterations`, so an edge can stay long. A pass count above 20 is refused.

The midpoint takes the average position, normal, color and both texture coordinates. Only `position`, `normal`, `color`, `uv` and `uv1` are kept. The result has no index.

## Simplify

`simplify(geometry, count)` removes `count` vertices, one edge at a time. It is Stan Melax's progressive mesh reduction. The cost of a vertex is the distance to a neighbor times the curvature there.

The geometry is welded first with `merge_vertices`. `position`, `uv`, `normal`, `tangent` and `color` are kept. Every search is a walk down a list, as in three.js. So ties go to the same vertex, and the result is three.js's, vertex for vertex.

## Edge split

`edge_split(geometry, cut_off_angle, try_keep_normals)` gives a vertex a copy for each group of triangles that turn from each other by the cut-off angle or more. Then the normals are calculated again. A vertex that was not split keeps its normal if `try_keep_normals` is set.

The copies go after a run as long as the index, as in three.js. So the result has unused vertices of zeros. A vertex keeps its normal unless one of its corners started a split group, as in three.js since r188.

## Curve modifier

`Flow` bends a mesh along a curve. three.js writes the curve into a data texture and bends the mesh in a vertex shader. This port writes the same texture, and bends the mesh on the CPU.

| Member | Meaning |
|---|---|
| `Flow(curve_count)` | An empty spine texture with room for some curves. |
| `update_curve(index, curve)` | Write a `SpaceCurve` into its four rows: points, tangents, normals, binormals. |
| `spine` | The half floats of the texture, the same bits as three.js's. |
| `move_along_curve(amount)` | Move the mesh along the path, in shares of the path. |
| `path_offset`, `path_segment`, `spine_offset`, `spine_length`, `flow` | The shader's uniforms. |
| `deform(geometry, model)` | The geometry bent as the shader bends it. |
| `InstancedFlow(count, curve_count)` | A flow whose instances each ride their own curve. |
| `set_curve(i, curve)`, `move_individual_along_curve(i, offset)` | Put an instance on a curve, and move it along. |
| `deform_instance(geometry, i, model)` | The geometry bent as one instance is drawn. |

`deform` reads the texture with linear filtering and wraps at the ends of a row. The result is in the space of the shader's `transformed`. Draw it with the mesh's own matrix. `to_half_float` is three.js's `DataUtils.toHalfFloat`, which cuts off the extra bits and does not round.

To bend a `Curve3`, wrap it in a `SpaceCurve3`.

## Attribute utilities

| Function | Meaning |
|---|---|
| `merge_attributes(list)` | Join attributes end to end. |
| `interleave_attributes(list)` | Put attributes side by side in one `InterleavedBuffer`. |
| `deinterleave_attribute(a)` | Give an interleaved attribute an array of its own. |
| `deinterleave_geometry(g)` | Do that to every attribute and morph target of a geometry. |
| `estimate_bytes_used(g)` | The bytes of the arrays and the index. |
| `to_triangles_draw_mode(g, mode)` | Turn a strip or a fan into a list of triangles. |
| `merge_groups(g)` | Sort the groups by material and join the groups of one material. |
| `compute_morphed_attributes(g, influences)` | The positions and normals with the morph targets worn. |
| `compute_morphed_attributes(g, influences, carriers)` | The same, carried by the bones of a skinned mesh. |

`DrawMode` is a type: `TRIANGLES_DRAW_MODE`, `TRIANGLE_STRIP_DRAW_MODE` or `TRIANGLE_FAN_DRAW_MODE`. An index of a `BufferGeometry` holds whole triangles. So a strip or a fan is the vertices in order, or an index that you give beside the geometry.

An index takes two bytes an entry in `estimate_bytes_used`, or four bytes if an entry is 65535 or more. This is what three.js's `setIndex` chooses.

## MikkTSpace

`compute_mikktspace_tangents(geometry, negate_sign)` gives a geometry the tangents that normal-map bakers use. `generate_tangents(positions, normals, uvs, angular_threshold)` gives the tangents of a list of triangles.

three.js runs a JavaScript port of MikkTSpace since r187. Before that it ran a WebAssembly build of a Rust port. This module ports Morten Mikkelsen's `mikktspace.c`, function for function, in floats. The tests compare it with the WebAssembly build, and with the C built by `gcc`. The C and the WebAssembly build agree to 5e-10.

The C leaves the last edges out of order and can miss a pair of triangles. three.js corrects this since r187, and this port does the same.

The tangents are stored as the normals are. Normalized `Int8` or `Int16` normals get tangents of that type, as in three.js since r187. Other normals get `Float32` tangents.

The quad paths of the C are not ported, because three.js gives only triangles. An indexed geometry becomes non-indexed, as in three.js.

## Scene utilities

A three.js group holds its children. Here a group is a scene node, and a mesh names its node. So each function adds nodes and meshes to a `Scene` and returns the node of the group.

| Function | Meaning |
|---|---|
| `create_meshes_from_instanced_mesh(scene, i)` | One mesh for each instance, under a copy of the instanced mesh's node. |
| `create_meshes_from_multi_material_mesh(scene, assets, i)` | One mesh for each material of a mesh that wears a list, under a copy of its node. three.js: `createMeshesFromMultiMaterialMesh`. |
| `create_multi_material_object(scene, geometry, materials)` | One mesh for each material, all of one geometry. |
| `sort_instanced_mesh(scene, assets, i, keys)` | Sort the instances by one key each, and move the per-instance attributes too. |
| `reduce_vertices[func](scene, assets, root, initial)` | Fold `func` over every vertex under a node, in world space. |
| `visible_nodes(scene, root)` | The visible nodes under a node, depth first. |
| `node_vertices(scene, assets, node)` | The vertices of everything a node draws. |
| `compute_mesh_morphed_attributes`, `compute_skinned_morphed_attributes` | `compute_morphed_attributes` for a mesh and for a skinned mesh. |

`reduce_vertices` needs a current scene. Call `scene.update()` first.

`sort_instanced_mesh` keeps each instance's matrix, color, and morph weights together. Instances appended after colors were set keep their default white. A mesh without colors keeps its empty color list.

## NURBS

`NURBSCurve(degree, knots, control_points, start_knot, end_knot)` is a NURBS curve. Each control point is a `Vector4` with its weight in `w`. The functions of `NURBSUtils` are there too, in doubles: `find_span`, `basis_functions`, `bspline_point`, `nurbs_derivatives` and more.

`NURBSSurface` is a `ParametricSurface`, so `parametric(surface, slices, stacks)` makes a mesh of it. `NURBSVolume.point(u, v, w)` gives a point inside a volume.

The knots must be finite and must not fall. Their count must be the number of control points, plus the degree, plus one. The degree must be less than the control point count. The active interval, from `knots[degree]` to `knots[control_point_count]`, must have positive width.

These checks apply to every axis of a surface or volume. Repeated knots are allowed when the active interval stays nonempty. three.js does not check these conditions.

Object evaluation checks each parameter in its original precision. Parameters must be finite and in the closed interval from zero through one. Curve points and tangents, surface `point64` and `point`, and volume `point64` and `point` raise an error if the homogeneous denominator is zero or nonfinite. They also refuse a nonfinite projected result. Zero and negative control weights remain valid when the requested point is defined.

The surface and volume evaluation methods now have raising signatures. `ParametricSurface.point` permits an error, so `parametric` propagates a NURBS error. Existing surfaces with nonraising methods still satisfy the trait. The Float32 methods refuse coordinates outside Float32 before conversion. The low-level NURBS utility functions remain unchecked.

Mapping and basis functions divide scaled knot differences when a direct subtraction would overflow. The stored knots do not change. A curve point retains its selected or reversed knot mapping. Its tangent retains three.js's mapping over the whole knot vector. Finite knots such as `[-1e308, -1e308, 1e308, 1e308]` can therefore define an ordinary line.

A tangent uses a scaled homogeneous control-polygon derivative. It does not form the derivative's magnitude in the original knot units. A finite unit direction therefore survives when that magnitude would underflow or overflow. A constant curve still gives a zero tangent.

`k_over_i` uses a symmetric product recurrence. Near the Float64 limit, a bounded exact-integer fallback distinguishes true overflow from accumulated rounding error. It returns positive infinity only when the exact coefficient exceeds Float64, and stops at that point. Finite fallback results round once to nearest-even. It does not form factorials. A zero weight derivative contributes zero even if its unused binomial coefficient would overflow.

Basis derivatives apply degree multipliers to each derivative value. They do not form an integer factorial or multiply zero by an overflowing Float64 factorial.

Weighted derivatives above the polynomial degree are zero, including the weight component. three.js 0.188 does the same. Constant NURBS curves have zero tangents. Rational curves can still have nonzero higher derivatives when their weights vary.

## Named curves

`math/curve_extras.mojo` has three.js's fourteen named curves. `ExtraCurveKind` is a type, and each curve has a function that makes it.

| Function | three.js |
|---|---|
| `granny_knot()`, `knot_curve()`, `helix_curve()` | `GrannyKnot`, `KnotCurve`, `HelixCurve` |
| `heart_curve(scale)`, `viviani_curve(scale)` | `HeartCurve`, `VivianiCurve` |
| `trefoil_knot`, `torus_knot`, `cinquefoil_knot` | `TrefoilKnot`, `TorusKnot`, `CinquefoilKnot` |
| `trefoil_polynomial_knot`, `figure_eight_polynomial_knot` | `TrefoilPolynomialKnot`, `FigureEightPolynomialKnot` |
| `decorated_torus_knot_4a`, `_4b`, `_5a`, `_5c` | `DecoratedTorusKnot4a`, `4b`, `5a`, `5c` |

## Space curves

A named curve and a NURBS curve are each a `SpaceCurve`. The functions of `math/space_curve.mojo` are three.js's base `Curve`, in doubles:

| Function | three.js |
|---|---|
| `lengths_of`, `length_of` | `getLengths`, `getLength` |
| `u_to_t` | `getUtoTmapping` |
| `points_of`, `spaced_points_of` | `getPoints`, `getSpacedPoints` |
| `point_at`, `tangent_at` | `getPointAt`, `getTangentAt` |
| `frames_of`, `frames3_of` | `computeFrenetFrames` |
| `chord_tangent` | the base `getTangent`: a chord a ten-thousandth either side |

## Space-filling curves

`hilbert2d(center, size, iterations, order)` and `hilbert3d(...)` return the corners of a Hilbert curve across a square in the xz plane or through a cube. The points come in the order that the curve visits them. `order` is three.js's `v0` to `v7`. `gosper(size)` returns the points of a Gosper curve in the xy plane, three numbers for each point. Draw each as a line strip.

A square of more than 11 iterations is refused. A cube of more than 7 iterations is refused.

## Roller coaster

`geometries/roller_coaster.mojo` builds three.js's roller coaster example. Each function takes a `SpaceCurve` and a number of divisions, and samples the curve at even steps of its length. The track leans into each turn. A division count above 16777216 is refused.

| Function | What it builds |
|---|---|
| `roller_coaster_geometry(curve, divisions)` | Three rails and a sleeper at every second step, with `normal` and `color` |
| `roller_coaster_lifters_geometry(curve, divisions)` | A post from each step down to the ground. A step above ten meters has a crossbar and two posts. |
| `roller_coaster_shadow_geometry(curve, divisions)` | A flat band on the ground under the track |
| `sky_geometry(random)` | A hundred flat clouds |
| `trees_geometry(scene, assets, random)` | Crossed triangles that stand on the meshes of a scene |

The arithmetic is in doubles, as in three.js. The sky and the trees take their random numbers from a `SeededRandom`. three.js's geometry first takes four numbers for its uuid. A geometry here has no uuid, so it does not take them.

`math.space_curve.length3` and `normalized3` use the shared scalar norms in
`Float64`. A finite nonzero direction remains valid when its squared norm
underflows or overflows. This corrects three.js 0.180 range behavior. Ordinary
inputs keep the reciprocal-multiply order used by existing fixtures. Zero
components keep their signs, including the unused fourth component. Nonfinite
inputs keep direct reciprocal-multiply behavior.

## Tube painter

A `TubePainter` is a pen that draws tubes. `move_to` and `line_to` refuse a nonfinite position before changing the pen.

`move_to` lifts the pen to a point. `line_to` draws a tube of fifteen sides from the pen to a point. A half ball closes each end of a line. The tube does not twist where the line turns. `set_size` scales the radius, which is one centimeter at a size of one. `geometry()` returns what the pen drew, with `position`, `normal` and `color`. `update()` returns the vertices drawn since the last update.

Only equal endpoints skip a stroke. A nonzero subnormal displacement still
draws a stroke; a squared-length test can incorrectly erase it. This corrects
the finite-range behavior of three.js 0.180. The stored mesh can still round
coincident coordinates when a stroke is much smaller than its radius.

three.js fills a buffer of a million vertices. Here the lists grow. Draw the geometry with a `STANDARD` material that reads the vertex colors, and turn frustum culling off, as three.js does.

## Convex object breaker

A `ConvexObjectBreaker` cuts convex objects and breaks them. A `BreakableObject` holds a convex geometry, a place and a turn, a mass and two velocities, as three.js's mesh and its `userData` do.

- `cut_by_plane(object, plane)` cuts an object in two. Each side's corners, and the points where edges cross the plane, become the convex hull of a new piece at their mean. Each piece has half the mass. A side of four points or fewer gives none.
- `subdivide_by_impact(object, point, normal, max_radial_iterations, max_random_iterations, random)` cuts an object again and again about a point of impact, and returns the debris.

The breaker keeps three.js's quirks. A piece's size is its largest coordinate about its mean. A piece is placed by the object's position, not turned. The test for faces in one plane reads the normals as three.js reads them.

## Where this port differs

- `deinterleave_geometry` does the morph targets too. three.js reads a field that a geometry does not have, and so leaves them.
- `deinterleave_attribute` keeps the instancing of an attribute on an instanced buffer. three.js loses it.
- `interleave_attributes` refuses attributes of different counts, and an item of more than four numbers.
- `sort_instanced_mesh` takes one key for each instance, and not a comparison function.
- `Flow` measures a curve over 200 runs every time. three.js uses 512 runs for the second update of one curve object.
- `generate_tangents` gives the C's default frame on a surface where every triangle is degenerate. The WebAssembly build fails there.
- `merge_groups`, `edge_split` and the modifiers refuse the input that makes three.js read past the end of an array.
- A cut in `ConvexObjectBreaker` works in doubles, as three.js's does. A corner within `small_delta` of a cut is on the knife's edge: the last bit of a double decides its side. So a piece of a piece can differ from three.js's by a corner, and its place by some centimeters.

## What is not ported

- `traverseGenerator` and its kin are JavaScript generators. `Scene.descendants` and `visible_nodes` walk the scene.
- `CurveModifierGPU` is the WebGPU form of `Flow`. `Flow.deform` does its work on the CPU.

## Unwrap a scene into one atlas

`unwrap_uvs(scene, assets, root, options)` gives the meshes under a node one shared UV atlas. It cuts the surfaces into charts, flattens each chart, and packs the charts into one square with no overlap. A light map or a baked normal map needs such an atlas.

```mojo
var options = UnwrapOptions(UNWRAP_LIGHTMAP)
options.resolution = 2048
var atlas = unwrap_uvs(scene, assets, options=options)
```

Update the scene first. Each mesh gets a new geometry, because a vertex on a cut must be in two charts. The coordinates go in `uv1`. The first geometry stays in the store.

| Option | What it does | Default |
|---|---|---|
| `mode` | `UNWRAP_LIGHTMAP` keeps each chart almost flat. `UNWRAP_NORMAL` lets a chart bend, and makes fewer charts. | `UNWRAP_LIGHTMAP` |
| `attribute` | The attribute to write: `uv`, `uv1`, `uv2` or `uv3` | `uv1` |
| `resolution` | The width and height of the atlas, in pixels | 1024 |
| `padding` | The gutter around each chart, in pixels | 4 |
| `texels_per_meter` | The density. Zero is as many as fit. | 0 |
| `respect_uv_seams` | Whether a cut in `uv` cuts a chart | only for `UNWRAP_NORMAL` |
| `use_input_uvs` | Whether to keep the charts of `uv` that are good | `False` |

The result is an `UnwrapAtlas`. It has the density, the place of each chart, and, for each mesh, the vertex that each new vertex copies. It also counts the faces that it left out. The result is `None` when the charts do not fit, and then no mesh changes. Instanced and batched meshes are skipped and counted.

## Finish a baked map

A baked map shows a line at each cut of a smooth surface, and a dark outline where a filter reads past a chart. `render/baked_map.mojo` corrects both. Do the steps in this order:

1. Find the cuts with `find_seams(scene, assets, root, channel)`. One list serves every map of the atlas.
2. Stitch the map with `SeamStitch(seams).generate(map)`. The two sides of each cut then read the same light.
3. Fill the gutters with `gutter_fill(map)`. Each texel outside the charts takes the color of the nearest ones.

A map is a `FloatImage`. An alpha above zero marks a texel that a chart covers. An edge sharper than about 26 degrees is not stitched, because the light changes there.

three.js does these steps in compute passes on a WebGPU device. This port does the same arithmetic on the host.
