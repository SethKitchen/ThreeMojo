# Gaussian splats

A Gaussian splat is a small 3D Gaussian with a color and an opacity. Many of them make a scene that a 3D Gaussian Splatting trainer made from photos. This port reads the four splat file formats and the glTF extension, and draws the splats on both rasterizers. It follows three.js r188: `examples/jsm/objects/GaussianSplat.js`, the splat loaders and `utils/GaussianSplatUtils.js`.

![Colored splats turn in a loose cloud](out/gaussian.png)

`examples/cloud.mojo` draws this picture.

```mojo
var scene = Scene()
var node = scene.add(Object3D())
scene.update()
var splat = GaussianSplat(read_spz("garden.spz"), node)
var target = RenderTarget(640, 480, Color(0, 0, 0))
renderer.render_into(target, scene, assets, camera)
draw_gaussian_splat(target, scene, splat, camera)
var image = target.resolve()
```

## The data

`core/gaussian_splat_utils.mojo` holds the splats in a `GaussianSplatGeometry`. Each splat has these fields:

| Field | What |
|---|---|
| `centers` | Three floats: the center. |
| `covariances` | Six floats: `c00 c01 c02 c11 c12 c22`, the upper triangle of the 3D covariance. |
| `colors` | Four bytes: red, green, blue and opacity. A byte `b` is `b / 255`. |
| `sh1`, `sh2`, `sh3` | The bytes of the higher spherical harmonics bands. A byte `b` is `(b - 128) / 128`. |
| `antialiased` | Whether the splats were trained with antialiasing. None when the file does not say. |

A band of degree `d` has `2d + 1` coefficients, with three channels each. The bytes of one splat hold one coefficient after the other, and red, green and blue in each. `sh_band_words(d)` gives the 32-bit words of one splat in a band: 3, 4 or 6. `band_words` gives the words as three.js packs them. A band whose byte count does not fit in an integer is refused.

`create_gaussian_splat_geometry` checks the lengths. It refuses a band that has no band below it. `to_buffer_geometry` and `gaussian_splat_geometry_of` convert to and from three.js's splat `BufferGeometry`.

The file formats keep a scale and a rotation. `write_covariance` makes the covariance from them, as three.js does. It composes `M = R S` and writes `M M^T`. It calculates in 64-bit floats and keeps 32-bit floats. `clamped_byte` stores a number as a `Uint8ClampedArray` stores it: clamped, and rounded half to even.

## The object

`objects/gaussian_splat.mojo` has `GaussianSplat`. It holds the geometry and the scene node that places it.

- `compute_bounding_box` grows each splat by two standard deviations of its widest regularized coordinate axis. It rounds stored endpoints outward.
- `compute_bounding_sphere` uses the largest absolute regularized covariance row sum. This also covers a rotated long axis. It rounds the stored radius outward.
- `raycast(world, raycaster)` finds where a ray meets the ellipsoid of each splat at two standard deviations. It skips a splat with an opacity below 0.2. It returns one `SplatHit` for each splat that the ray meets, with the distance as a `Length`.
- `update_sort(world, view, near)` sorts the splats from far to near into `order`. It uses 4096 depth bins and a stable counting sort, as three.js's CPU sort does. It sorts again only when the view direction turns by more than the threshold of three.js.
- `spherical_harmonics_colors(camera)` gives the view-dependent color of each splat for a camera position in the object's space.

## Picking shape and bounds

Picking uses `C + max(diag(C)) * 1e-4 I` as the covariance. This is the
existing raycast regularization. The global box, global sphere and
per-splat spherical filter all include that same diagonal addition.
A grazing ray must not be rejected by an unregularized broad-phase bound.

Bound calculations use 64-bit arithmetic before storage. A compensated
endpoint sum retains a small extent beside a large center. Error bounds
and directed 32-bit conversion keep the stored bounds conservative.
An endpoint outside the 32-bit range is infinite. The sphere then uses
the midpoint of the splat centers, so its center can remain finite.
An empty object retains its zero-radius sphere and empty box.

Zero covariance is accepted and gives a point bound. If outward radius
arithmetic crosses the finite limit, an exact test checks these point
centers against the largest finite radius. It uses that radius only when
every splat has zero reach and every center fits. Positive-reach splats
and points outside that sphere keep an infinite bound.

Rasterization still uses the original covariance. The larger global sphere
also sets the depth-sort range. Bin boundaries can therefore move slightly;
the stable counting-sort algorithm and projected splat shape do not change.

## Ray query precision

Ray sphere tests and local box intervals use 64-bit intermediates. Box
intervals use a nearby point on the ray as their parameter origin. The
per-splat sphere test shares the ray distance calculation. The calculation
uses the stored direction's actual norm. It does not assume that a stored
32-bit unit direction has an exact norm of one.

Ray-only products are prepared once after the ray enters local space.
Every splat in that query shares the snapshot. A later query prepares a
new snapshot, so edits to the ray or world transform remain visible.

The ellipsoid equation is solved about its nearest point to the ray. This
avoids subtraction of large squared terms at a distant origin. Surface
points are formed relative to the splat center before conversion to 32-bit
coordinates. The world distance still controls the near and far filters.

Tests cover large and small covariances, rotated axes, exact misses, and
scaled and sheared world transforms. These tests do not establish correct
results for every finite input. Box midpoints use wide sums, so a large
finite center does not overflow during bound construction. Tests include
an end-to-end ray hit at a center of `3e38`. See
[issue #498](https://github.com/SethKitchen/ThreeMojo/issues/498) for the
squared-distance audit.

## The draw

Register a splat with `scene.add_gaussian_splat(splat^)`. `Renderer.render`
and `render_into` then draw it in the transparent object list. Render order,
object depth, visibility, layers, viewport, scissor, and custom transparent
comparators apply. The splats inside one object keep their own depth order.
`Scene.clone` copies their geometry and gives each copy its own sort cache.

The standalone `draw_gaussian_splat` API still draws into an existing target.
Pass its optional `viewport` to project into a rectangle. By default, it uses
the whole target. Call it in the order required by other transparent draws.

`prepare_gaussian_splat` sorts the splats when `auto_sort` is on. It adds the spherical harmonics to the colors. Then it projects each splat with `render/splatrule.mojo`. `rasterize_splats` blends the projected splats in draw order. A center that does not fit in an integer lies past the image.

Each of the three takes a count of `workers`, one by default. `Renderer` passes its own. The sort counts its bins in runs of the splats. Then each run puts its splats after the earlier runs' splats in each bin, so the order is the order of one thread. The projection reads the splats in their own order, front to back, and then gathers them in draw order.

The fill shares the rows out in bands, eight to a worker. It sorts the splats by the bands that their rows reach, in draw order, and each band blends its own splats. So each pixel takes the same blends in the same order as on one thread, and the picture is the same to the bit. `tests/test_splat_workers.mojo` checks it.

A splat visits only the rows of its disc. `splat_disc_rows` keeps the rows where the quadratic of the next step has a root. A tiny splat takes one row, where its box takes five.

A row of a splat visits only the columns of its disc. `splat_row_span` solves `u^2 + v^2 <= 4` along the row, for a disc wider by `SPLAT_SPAN_SLACK`, and takes the pixels whose centers are inside it. `splat_alpha` still decides each pixel, so the span draws what the whole box draws. The span skips the corners of the box, where a splat has no opacity.

`splat_alphas` gives the opacities of eight pixels of a row at once. It runs the expression of `splat_alpha`, whose fused products round once in any width. So each lane is `splat_alpha` of its pixel to the bit. `blend_splat_pixel` blends source over with fused products too. So the fill gives a pixel the same bits in any band, and on any count of workers. It can differ from `RenderTarget.blend` in the last bit.

The projection takes the ellipse's axis from the half-angle formulas, with two square roots, where three.js calls `atan2`, `cos` and `sin`. A round splat keeps the axis (1, 0), as `atan2(0, 0)` gives it.

On four cores, the tomatoes at 640 by 360 take about 46 milliseconds a frame, and 145 on one thread. To draw a larger scan in real time, draw it with [levels of detail](Splat-level-of-detail).

The projection is the vertex shader of three.js. The 3D covariance goes into view space, and the Jacobian of the perspective divide takes it onto the screen. The 2D covariance gets `filter_size` on its diagonal. The axes of the ellipse are the eigenvectors of the 2D covariance.

`GaussianSplat.antialiased` and `filter_size` are the `antialiased` and `filterSize` options of three.js r188. They must match how the splats were trained:

| Training | `antialiased` | `filter_size` | Opacity |
|---|---|---|---|
| Mip-Splatting | `True` | 0.1 pixels squared | Scaled by `sqrt(det / det')`, so the filter does not make a splat brighter |
| 3D Gaussian Splatting | `False` | 0.3 pixels squared | Not scaled |

A `.spz` file says how its splats were trained, and the loader puts that in `GaussianSplatGeometry.antialiased`. When a file does not say, the splats count as `True`. Give the constructor `antialiased` or `filter_size` to replace either value.

The fragment is the fragment shader of three.js. A pixel center has an offset of `u` and `v` standard deviations along the two axes. The pixel is discarded where `u^2 + v^2` is more than 4. Other pixels get the opacity `a exp(-(u^2 + v^2) / 2)`.

A splat blends source over with straight alpha. It tests depth with less-or-equal and writes no depth. So an opaque surface in front of a splat hides it, and the splat hides nothing behind it.

A splat is not drawn when its center is behind the camera or outside the near and far planes. It is also not drawn more than 1.4 `w` to a side.

## The GPU

For a scan of a building, draw on the device a tile at a time with `render.gpu_splat_lod.GpuSplatScene`. It keeps the scan on the device and draws 850,000 splats at 1920 by 1080 in 21 milliseconds. See [GPU splats](GPU-splats).

`render.gpu.GpuSplats` draws the same list on the device, with one thread for each pixel. The thread walks the splats in draw order. The host and the device share `splat_alpha` and `splat_depth_passes`, so the two images agree. `tests/test_gpu.mojo` compares them pixel by pixel.

```mojo
var device = GpuSplats()
device.draw_gaussian_splat(target, scene, splat, camera)
```

For a scene frame, pass `frame.splats` with `frame.draws` to the `splats`
argument of `GpuRenderer.draw` or `render_triangles`. These APIs keep splat
runs between other transparent runs.


## Three tomatoes

`examples/tomatoes.mojo` draws a real scan: three tomatoes on a slate. It is the scan of the three.js example `webgpu_gaussian_splat`. The file is `assets/tomatoes/tomatoes.v4.spz`. It has 445,409 splats, with spherical harmonics of degree 3. Grail made the scan, and it is under CC BY 4.0. `assets/tomatoes/ATTRIBUTION.md` has the credit.

![Three tomatoes on a slate, scanned as Gaussian splats, with the camera circling them](out/tomatoes.png)

The example does what the three.js example does:

1. It reads the file with `read_spz` and makes a `GaussianSplat`.
2. It takes the bounding sphere of the scan.
3. `fit_sphere` puts the camera on a side of the sphere. See [Fit a sphere](Cameras#fit-a-sphere).
4. It draws in a working color space of sRGB. See below.
5. It turns the camera around the scan, 36 frames for one turn, and writes an animated PNG.

The render takes about 7 seconds on one Apple Silicon Mac. The file loads in about 170 milliseconds. The sort takes 3 milliseconds.

### The working color space

The renderer works in linear light. It decodes an authored color from sRGB when it makes a target, and it encodes the light to sRGB when it makes the image. A splat scan is different. Its colors look right when they blend as stored. The three.js example sets `ColorManagement.workingColorSpace` to `SRGBColorSpace` for this reason. Its background, its blending and its output are all sRGB values.

`render/working_space.mojo` does the same:

```mojo
var target = srgb_working_target(640, 360, Color(7, 8, 15))
draw_gaussian_splat(target, scene, splat, camera)
var image = resolve_srgb_working(target)
```

`srgb_working_target` clears the target to the color as it is. `resolve_srgb_working` writes the target out with no transfer function. A color that goes in comes out unchanged. A frame in the renderer's own target gives (1, 1, 1) for the same background color.

### In a window and in a browser

The scan also runs in the C ABI hosts, and a host with a GPU draws it there. The library sorts the splats and keeps the camera. The GPU projects, shades and blends them. See [C ABI and hosts](C-ABI-and-hosts#splats).

```bash
examples/capi/run.sh native splat
examples/capi/run.sh web splat
```

## The file formats

| Format | Reader | What it is |
|---|---|---|
| `.splat` | `loaders/splat.mojo`: `read_splat`, `parse_splat` | Rows of 32 bytes: a center, a scale, a color and a rotation in bytes. |
| `.ksplat` | `loaders/ksplat.mojo`: `read_ksplat`, `parse_ksplat` | GaussianSplats3D sections, at compression level 0, 1 or 2, with buckets and harmonics. |
| `.spz` | `loaders/spz.mojo`: `read_spz`, `parse_spz` | Niantic's format: gzip for versions 1 to 3, Zstandard streams for version 4. |
| `.ply` | `loaders/gaussian_splat_ply.mojo`: `read_gaussian_splat_ply` | The GraphDECO and INRIA splat PLY, with `f_rest` harmonics up to degree 3. |
| glTF | `loaders/gltf_gaussian_splat.mojo`: `read_gltf_gaussian_splats` | Meshes with the `KHR_gaussian_splatting` extension, from `.gltf` or `.glb`. |
| `.sog` | `extensions/scan/sog.mojo`: `read_sog` | PlayCanvas's SOG files; see [SOG files](SOG-files). |
| `.compressed.ply` | `extensions/scan/compressed_ply.mojo`: `read_compressed_ply` | PlayCanvas's compressed PLY; see [Compressed PLY files](Compressed-PLY-files). |

`extensions/scan/files.mojo` reads a file of any of these formats but glTF by its first bytes or its name: `read_scan(path)`. See [Compressed PLY files](Compressed-PLY-files#scan-files).

`KsplatCompressionLevel` is a type with `is_valid`. `ksplat_layout` refuses a level that is not 0, 1 or 2.

The SPZ reader uses `loaders.nrrd.gunzip` for gzip and `render.zstd` for Zstandard. A version 4 file needs no other decoder. Gzip output stops at the most bytes a supported file can hold.

`read_gltf_gaussian_splat_scene(path, scene)` places splat meshes on the selected
scene's nodes. It reads matrix or TRS transforms, node names and extras.
It copies geometry when two nodes use one mesh. Other mesh types are not
loaded by this entry point. Sparse attributes overlay stored or zero values.

The glTF mesh reader returns one `GltfGaussianSplatMesh` for each mesh that has splat primitives. Each primitive gets a name that is unique, as three.js makes it. The mesh keeps its `extras` as user data.

Each reader refuses a file with the problems that three.js refuses. The module docstrings list them.

The glTF splat reader checks counts, buffer references, offsets, alignment and strides before it allocates or reads attributes. Each accessor can hold up to ten million splats. An accessor with no buffer view must have no byte offset. Buffer views cannot read padding beyond the buffer's declared length.

SPZ uses the same splat limit in every version. The SPZ v4 parser checks its magic, version and unsigned stream lengths. Compressed KSPLAT sections must have complete bucket centers and consistent bucket counts.

## Tests

`assets/gaussian_splat/make_splats.mjs` writes the test files. It reads each file with the loaders of three.js r186 into `expected.json`. It also writes the bounds, a raycast and the sort of three.js's `GaussianSplat` for one object and one camera. `tests/test_gaussian_splat_loaders.mojo` and `tests/test_gaussian_splat.mojo` compare the port with these values.

The box, sphere and sort range instead use conservative regularized bounds. Analytic tests check their extents and public hit containment. three.js uses only the diagonal for its sphere, which can exclude part of a rotated splat.

## What is not ported

- Names reserve node names before mesh names. Mesh allocation uses file order; three.js can allocate meshes in node traversal order.
- Scene JSON and glTF exporters reject scenes with registered splats. They cannot serialize this data yet. Ray picking still uses `GaussianSplat.raycast` directly.
- The GPU sort of three.js runs on the CPU here, as the WebGL fallback of three.js does.
- A `.ksplat` section that holds more splats than its rows is refused. three.js reads on into the next section.
