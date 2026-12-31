# Render target and framebuffer

`render/target.mojo`, `render/framebuffer.mojo` and `render/tonemap.mojo`. A `RenderTarget` is the workspace: premultiplied linear RGBA and depth, at float precision. A `Framebuffer` is the result: bytes and depth. `resolve` turns the first into the second once, through a tone mapping curve when one is asked for.

![ACES tone mapping holds a bright sphere as exposure rises](out/exposure.png)

three.js: `WebGLRenderTarget` and the canvas. A render target can be read back as a texture; see [Textures](Textures#from-a-render). A target can keep light above one; see [Float render targets](#float-render-targets). A target can also keep a normal beside the light in the same pass; see [Multiple render targets](#multiple-render-targets).

A target can take several samples a pixel; see [Multisampled render targets](#multisampled-render-targets). A target can have layers, faces and mip levels; see [Layered render targets](#layered-render-targets). A texture can be copied into another texture; see [Texture copies](#texture-copies).

## Color and FloatColor

`Color(r, g, b, a=255)` is four bytes, as authored in sRGB. `Color(hex=0xFF8000)` builds one from a 24-bit value, and `hex()` gives it back. A value outside 24 bits raises.

`FloatColor(r, g, b, a)` is four floats in linear light. It is also three.js's `Color`, with an alpha added. Each setter and getter keeps its three.js default color space. Hex is sRGB, decoded on the way in and encoded on the way out. HSL is the linear working space, unless you pass `space=SRGB`.

| Constructor or method | Meaning |
|---|---|
| `FloatColor(srgb=color)` | Decode an sRGB color to linear. Alpha is not decoded. |
| `FloatColor(of=color)` | Divide each byte by 255 without decoding. |
| `FloatColor(hex=0xFF8000)` | Decode a 24-bit sRGB value. three.js's `setHex`. |
| `FloatColor(hue=h, saturation=s, lightness=l, space=LINEAR)` | A color from HSL in the linear working space. three.js's `setHSL`. Pass `space=SRGB` to describe an sRGB color, decoded. The hue wraps. The other two clamp. |
| `encode() -> Color` | Encode linear light to sRGB bytes, clamped. |
| `encode_with(bytes) -> Color` | The same bytes as `encode`, read from an `SrgbBytes` table. See [The sRGB table](#the-srgb-table). |
| `hex() -> Int` | The encoded color as a 24-bit value. three.js's `getHex`. |
| `hsl(space=LINEAR) -> HSL` | Hue, saturation and lightness of the linear channels. three.js's `getHSL`. Pass `space=SRGB` for those of the encoded color. |
| `quantize() -> Color` | Bytes without the transfer function, for data. |
| `premultiplied()`, `unpremultiplied()` | Convert between straight and premultiplied alpha. |
| `scaled(factor)` | Multiply every channel. |
| `lerp(other, alpha)` | Move toward `other`, every channel. three.js's `lerp`. |
| `lerp_hsl(other, alpha)` | Move toward `other` in linear HSL. The hue goes the long way, as in three.js. |
| `offset_hsl(h, s, l)` | Add to the linear hue, saturation and lightness. three.js's `offsetHSL`. |
| `multiply(other)`, `add(other)` | Red, green and blue only. Alpha is kept. |
| `sub(other)` | Subtract red, green and blue. A channel stops at zero, as in three.js. Alpha is kept. |
| `add_scalar(s)`, `set_scalar(s)` | Add a number to red, green and blue, or set all three to it. Alpha is kept. |
| `lerp_colors(a, b, alpha)` | Set this color a fraction of the way from `a` to `b`, every channel. three.js's `lerpColors`. |
| `set_rgb(r, g, b, space=LINEAR)` | Set red, green and blue as given in `space`. three.js's `setRGB`. `SRGB` decodes them. Alpha is kept. |
| `rgb(space=LINEAR) -> FloatColor` | The channels in `space`, with this color's alpha. three.js's `getRGB`. |
| `a == b` | Every channel equal. three.js's `equals`. |

`HSL(hue, saturation, lightness)` holds the three floats `hsl()` returns. A gray has a hue and a saturation of zero. A half-lightness gray is linear 0.5, which encodes to 188. In sRGB it is the gray that `0x808080` decodes to.


### The sRGB table

`SrgbBytes()` holds the least light that encodes to each byte, found with `encode` itself. `byte(value)` returns the byte `encode` gives for one channel, with no power. `RenderTarget.resolve` builds one table for each image and encodes every pixel with it.

The table gives the same bytes as `encode`. The encoded byte never falls as the light rises, so each byte starts at one threshold. The tests check each threshold against the encoding on every platform that runs them.

### CSS strings

`render/css_color.mojo` reads and writes CSS color strings, as three.js's `Color` does. These functions are not methods of `FloatColor`, so a module that only draws does not build the CSS reader. `parse_style(style, space=SRGB)` returns a `FloatColor`. It reads every form that three.js's `setStyle` reads:

- `rgb(255, 0, 0)` and `rgba(255, 0, 0, 0.5)`. Each number is a whole number. A number above 255 becomes 255.
- `rgb(100%, 0%, 0%)` and `rgba(...)`. Each share can have a fraction. A share above 100 becomes 100.
- `hsl(120, 50%, 50%)` and `hsla(...)`. Each number can have a fraction, and the hue can have a sign.
- `#ff0` and `#ff0000`.
- The 148 CSS color names, in any case. `COLOR_NAMES` and `COLOR_NAME_HEXES` hold them, in three.js's order. `color_name_hex(name)` looks one up.

The function name must be lowercase and must touch its parenthesis. Text after the closing parenthesis is ignored, as in three.js. The numbers describe an sRGB color unless you pass `space=LINEAR`.

This port differs from three.js in three ways:

- A string that three.js cannot read makes three.js warn and keep the old color. Here it raises.
- The alpha of `rgba` and `hsla` is read and then dropped, as in three.js. The color is opaque.
- A space is an ASCII space, tab or line break. JavaScript also accepts the Unicode spaces.

`format_style(color, space=SRGB)` writes a color back as three.js's `getStyle` does: `rgb(r,g,b)`, or `color(srgb-linear r g b)` for `LINEAR`. `hex_string(color)` writes six lowercase hexadecimal digits, as `getHexString` does. `format_style` does not clamp a channel above one or below zero, as three.js does not. A channel whose rounded value does not fit in an integer is written as `toFixed` writes it.

## RenderTarget

A width or a height below one is refused. A pixel count that does not fit in an integer is refused.

| Member | Meaning |
|---|---|
| `RenderTarget(width, height, clear, type=UNSIGNED_BYTE_TARGET, outputs=color_only(), samples=0)` | A target cleared to a color. See [Float render targets](#float-render-targets), [Multiple render targets](#multiple-render-targets) and [Multisampled render targets](#multisampled-render-targets). |
| `write(x, y, color, data=False, normal=Vector3(0, 0, 0), velocity=Vector2(0, 0), depth_motion=0)` | Replace a pixel. The normal attachment keeps `normal`, and the velocity attachment keeps `velocity` and `depth_motion`. |
| `blend(x, y, color)` | Source-over in premultiplied linear light. |
| `is_data(x, y) -> Bool` | Whether the pixel holds data rather than light. |
| `test_depth(x, y, z) -> Bool` | Keep and record `z` when it is nearer. |
| `depth_passes(x, y, z) -> Bool` | Compare without recording. |
| `claim_depth(x, y, z)` | Record without comparing, for a late depth write. |
| `set_scissor(rect)` | Draw only inside `rect` from now on. Every test and write outside it does nothing. |
| `clear_inside(rect, clear)` | Reset the pixels inside `rect`, stencil included, and leave the rest. |
| `test_fragment(x, y, z, state) -> FragmentTest` | Run the stencil and the depth tests without writing. |
| `keep_stencil(x, y, test)` | Write the stencil value a test returned. |
| `depth_at(x, y)`, `color_at(x, y)`, `stencil_at(x, y)` | Read a pixel. |
| `shown(x, y, tone_mapping=NO_TONE_MAPPING, exposure=1.0) -> Color` | One pixel as it will resolve. |
| `resolve(workers=1, tone_mapping=NO_TONE_MAPPING, exposure=1.0) -> Framebuffer` | Unpremultiply, tone map and encode every pixel. |
| `texture(wrap=CLAMP, filter=BILINEAR, mipmapped=True, alpha=COVERAGE, workers=1, tone_mapping=NO_TONE_MAPPING, exposure=1.0) -> Texture` | `resolve`, then the image as a texture a later draw can sample. three.js's `WebGLRenderTarget.texture`. |
| `depth_texture(wrap=CLAMP, type=UNSIGNED_BYTE_TARGET) -> Texture` | The depth as it stands, as a gray texture. three.js's `DepthTexture`. Pass `type=FLOAT_TARGET` for the depth itself. |
| `count() -> Int` | How many color attachments the target has. three.js's `count`. |
| `attachment(index) -> FloatImage` | One color attachment, as the target's type stores it. |
| `attachment_texture(index, wrap=CLAMP, filter=BILINEAR, mipmapped=False) -> Texture` | One color attachment as a float texture. three.js's `textures[index]`. |
| `has_normals() -> Bool`, `normal_at(x, y) -> Vector3` | Whether the target has a normal attachment, and the normal at a pixel. |
| `has_velocities() -> Bool`, `velocity_at(x, y) -> Vector2` | Whether the target has a velocity attachment, and the velocity at a pixel. |
| `depth_motion_at(x, y) -> Float32` | How far the surface at a pixel came toward the camera since the frame before. |
| `downsampled(factor) -> RenderTarget` | Each block of `factor` by `factor` pixels averaged into one, in linear light. |
| `multisample_buffer() -> RenderTarget` | The buffer a draw takes its samples in. |
| `resolve_samples(buffer, rect)` | Resolve a sample buffer into the pixels inside `rect`. |

Nothing is clamped before `resolve`. Overexposed light survives every step.

`set_scissor` is three.js's scissor with the test on. A fragment outside it is neither depth tested nor written, as a GPU discards it before the depth test. `clear_inside` is what a clear under that scissor does. The two are what let several viewports share one target; see [Renderer](Renderer#viewport-and-scissor). The rectangle's corner counts up from the bottom left, as three.js's does.

The target holds an eight-bit stencil buffer beside the depth. It starts at zero, and `clear_inside` clears it to zero with the frame, as three.js clears it. Only a primitive whose state has `stencil_write` on reads it or writes it. `test_fragment` runs the stencil and the depth tests in OpenGL's order and writes nothing. The rasterizer writes the stencil, the depth and the color once the fragment survives its alpha test.

The kernel keeps the stencil as one local number per pixel, because one launch draws the whole frame. See [Materials](Materials#depth-color-and-stencil).

`claim_depth` is the other half of a late depth write. A fragment an alpha test can throw away tests with `depth_passes` and claims only once it survives. See [Rasterization](Rasterization#depth).

Pass `data=True` to `write` when the color is not light. A normal material, a depth material and the `SHADE_UV` view all do. `resolve` encodes such a pixel without tone mapping it. See [Why a normal is not a color](Why-a-normal-is-not-a-color).

A write replaces the pixel, so the pixel takes the fragment's answer about what it holds. A blend mixes into what is there, and a mixture with light in it is light. Only light blends, because the rasterizers refuse a blended data triangle. So `blend` takes no flag and always leaves the pixel holding light.

A blend whose effective alpha is zero changes nothing at all. Source-over hides nothing and adds nothing there, so it adds no color, no depth and no answer about what the pixel holds. It used to take the data flag before it read the alpha. An invisible fragment could then put the tone mapping curve back onto a normal's bytes. The rule applies to `blend` alone. A `write` at alpha zero still replaces the pixel.

## Float render targets

A `FLOAT_TARGET` keeps light above one, with no clamp, no tone mapping and no sRGB encode. three.js: `WebGLRenderTarget` with `type: FloatType`. Pass the type to the constructor, draw into the target, and read it with `attachment` or `attachment_texture`.

![A float target's light sits above the view-space normals](out/targets.png)

`examples/targets.mojo` draws this picture. The bottom band is the normal attachment.

```mojo
var target = RenderTarget(WIDTH, HEIGHT, Color(0, 0, 0), FLOAT_TARGET)
renderer.render_into(target, scene, assets, camera)
var light = target.attachment_texture(0)
```

`TargetType` is a type. `is_valid` names the three values. A bare integer does not compile. `check_target` refuses any other value.

| Type | three.js | What a readout holds |
|---|---|---|
| `UNSIGNED_BYTE_TARGET` | `UnsignedByteType` | Each channel clamped to zero through one and rounded to a 255th. The default. |
| `HALF_FLOAT_TARGET` | `HalfFloatType` | Each channel rounded to the nearest half float. A value past 65504 is held at 65504. |
| `FLOAT_TARGET` | `FloatType` | Each channel as the target holds it. |

`attachment(0)` gives the light with straight alpha, row-major from the top, four floats a pixel. `stored(value, type)` is the rounding each type applies. `attachment_texture(0)` gives the same numbers in a `FLOAT_TYPE`, `LINEAR` texture, so a later draw samples them as they are.

A pixel that holds data, such as a normal material's bytes, reads as the fractions its bytes show. `resolve` and `texture` do not change with the type. A display always gets bytes.

`depth_texture(type=FLOAT_TARGET)` gives the window depth in a float texture. Zero is the near plane and one is the far plane. A pixel where nothing was drawn holds one. three.js: a `DepthTexture` with `type: FloatType`. The default type gives the eight-bit preview.

This port differs from three.js in two ways:

- Every target accumulates in 32-bit floats, whatever its type. The type applies once, when you read the target. three.js rounds at each write, so a byte target that blends many layers can lose more there.
- A half float target holds 65504 for a larger value. A GPU writes infinity. A texture refuses infinity, so the port keeps the largest finite half.

## Multiple render targets

A target with the `OUTPUT_NORMAL` output keeps the view-space normal of each pixel beside its light. One pass fills both. three.js: `WebGLRenderTarget` with `count: 2`, and a shader that writes `gNormal`.

```mojo
var outputs: List[TargetOutput] = [OUTPUT_COLOR, OUTPUT_NORMAL]
var target = RenderTarget(WIDTH, HEIGHT, Color(0, 0, 0), FLOAT_TARGET, outputs)
renderer.render_into(target, scene, assets, camera)
var normals = target.attachment_texture(1)
```

A [shader material](Node-materials) has one `out vec4`, its color, and cannot declare another output. So `TargetOutput` names what a fragment can write. `is_valid` names the four values. A bare integer does not compile.

| Output | Attachment holds |
|---|---|
| `OUTPUT_COLOR` | The lit color. It must be the first output. |
| `OUTPUT_NORMAL` | The unit normal of the nearest opaque surface, in view space. It is the normal after any normal map or bump map. |
| `OUTPUT_VELOCITY` | How far the nearest opaque surface moved on the screen since the frame before. See [Velocity](#velocity). |
| `OUTPUT_METAL_ROUGH` | The metalness in red and the roughness in green of the nearest opaque surface. See [Metalness and roughness](#metalness-and-roughness). |

`check_target` refuses an empty list and a first output that is not the color. It also refuses an output that is none of the four, and an output that repeats. `color_only()` is the default list.

Every opaque triangle writes its normal where it writes its color. That includes an unlit triangle and the `SHADE_UV` view. A blended triangle keeps no depth, so it leaves the normal alone too. A line or a point has no surface, so it clears the normal. `clear_inside` clears it too. A pixel with no normal holds zero.

`attachment(1)` holds the normal with an alpha of one, or zero where no surface wrote one. In a float or half float target the normal is raw, from minus one to one. A byte target cannot hold a negative number, so it packs the normal as three.js's `packNormalToRGB` does: halved and moved up by a half.

The renderer turns each normal into view space with the camera's up and back axes. `Lighting.back` and `camera_back` give the back axis. `view_direction` does the turn, and both rasterizers call it.

The screen-space passes read the attachment. The composer draws its frame with a normal attachment when an SSAO, SAO or SSR pass is on. See [Post-processing](Post-processing#the-depth-and-the-normals).

On the GPU, `GpuRenderer.read_back_target(type, outputs)` copies the light, the normal, the depth and the data flag into a `RenderTarget`. The result is the target the CPU fills from the same draw. `tests/test_gpu.mojo` compares the two. See [GPU backend](GPU-backend#gpurenderer).

This port differs from three.js in three ways:

- Only four outputs exist. three.js lets a shader write anything to any attachment.
- A blend does not touch the normal. WebGL blends every attachment with the same equation. A blended normal means nothing, so the port keeps the normal of the surface that owns the depth.
- A clear sets the normal to zero. WebGL clears every attachment to the clear color.

### Velocity

A target with the `OUTPUT_VELOCITY` output keeps the velocity of each pixel beside its light. It is three.js's `velocity` node in a pass's `mrt`. The velocity is in normalized device coordinates: the place of the surface now, less its place in the frame before.

```mojo
var outputs: List[TargetOutput] = [OUTPUT_COLOR, OUTPUT_VELOCITY]
var target = RenderTarget(WIDTH, HEIGHT, Color(0, 0, 0), FLOAT_TARGET, outputs)
renderer.render_into(target, scene, assets, camera)
var moved = target.velocity_at(x, y)
```

A frame drawn into a target with the attachment keeps velocities. The renderer keeps the matrices of the last such frame:

- The camera's view and projection. They move on once for each frame that keeps velocities, as three.js's `VelocityNode` moves them once a frame.
- The world matrix of each object that the frame drew, by its node.
- The morph weights of each object, and of each instance, that the frame drew. A vertex is where those weights put it in the frame before, as three.js r188's `positionPrevious`. So a morph leaves a velocity.

Each corner of a mesh carries its clip-space place under the last frame's matrices. Both rasterizers interpolate it and divide it at each fragment, and `fragment_velocity` gives the difference. The first frame has not moved, so its velocities are zero. `prepare_frame(scene, assets, camera, keeps_velocity=True)` prepares such a frame for the GPU.

The attachment also keeps the change of the view-space z of each pixel, three.js r188's `velocityViewZ`. `depth_motion_at(x, y)` reads it, in the scene's units. It is positive for a surface that came nearer. `depth_motions` holds the whole image. [`reprojected_beauty`](Post-processing#reprojected-beauty) reads it.

`attachment(index)` holds the velocity in red and green, zero in blue and one in alpha. A byte target clamps a negative velocity to zero, as WebGL does. A resolve and a downsample average the velocities of a block.

The velocity attachment differs from three.js in four ways:

- A line, a point and a sprite leave no velocity. three.js computes one for every object.
- A skinned mesh moves by its object's matrix alone. Its vertices carry this frame's pose into the last frame's place. The matrix of an instance is this frame's too.
- A frame in texture space, a [light map's](Progressive-light-map), keeps no velocity.
- The renderer keeps one camera's history. three.js keeps one for each camera.

### Metalness and roughness

A target with the `OUTPUT_METAL_ROUGH` output keeps the metalness and the roughness of each pixel's nearest opaque surface. three.js's SSR example writes `vec2( metalness, roughness )` into its `mrt` for its [SSR node](Post-processing#ssr-node). `metal_rough_at(x, y)` reads the two.

The values are the ones that the lighting uses: after the maps and the node graph. The roughness is also after the floor and the geometry roughness. A surface that is not standard or physical keeps zero for both, as a WebGPU variable that nothing sets is zero. Both rasterizers write the attachment the same way. A resolve and a downsample average a block.

## Multisampled render targets

A target with `samples` takes several samples a pixel and resolves them into its own pixels. three.js: `WebGLRenderTarget` with `samples: 4`. Pass the count to the constructor and draw with `Renderer.render_into`.

```mojo
var target = RenderTarget(WIDTH, HEIGHT, Color(0, 0, 0), FLOAT_TARGET, samples=4)
renderer.render_into(target, scene, assets, camera)
```

The samples lie on a regular grid inside each pixel. So the count must be zero, one, or a square: 4, 9 or 16. `check_samples` refuses any other count, and `MAX_SAMPLES` is 16. `sample_grid(samples)` gives the side of the grid. A count past sixteen still gives a side of four.

`render_into` draws the frame with `Renderer.multisampled(samples)`, a renderer `sample_grid(samples)` times the size. It draws into `multisample_buffer()`, then calls `resolve_samples`. Each sample of that buffer starts as its pixel. Only the pixels inside the scissor are resolved, so a scissored draw keeps the other pixels.

`resolve_block` is the resolve. It is one function, and three callers share it: `resolve_samples`, `downsampled` and the GPU's resolve kernel. For each pixel it does these steps:

- It adds the premultiplied light of the samples, row by row, and scales the sum by the share of one sample.
- It keeps the nearest depth, in the target's depth mode.
- It marks the pixel as data only if every sample holds data.
- It adds the normals and makes the sum unit length again.

The stencil takes the first sample of each block. A blit of a stencil takes one sample and never an average.

This port differs from three.js in three ways:

- The samples live only while one draw lasts. three.js keeps a multisampled renderbuffer between draws. Here, each sample starts as the pixel it belongs to. So a draw with `auto_clear` off draws over what the target holds, but an edge resolved by an earlier draw stays resolved.
- Each sample is shaded. A GPU's multisampling shades a pixel once and tests coverage per sample. The result is the supersampled image, which is at least as sharp.
- three.js accepts any count and the driver rounds it. Here, a count that is not a square is refused.

## Layered render targets

A `LayeredRenderTarget` holds one `RenderTarget` for each layer and each mip level. A draw goes into one of those images. three.js: `setRenderTarget(target, activeCubeFace, activeMipmapLevel)`.

| Function | three.js | Layers | Levels |
|---|---|---|---|
| `render_target_3d(width, height, depth, clear, type, samples)` | `WebGL3DRenderTarget`, `RenderTarget3D` | `depth` slices of a volume | One |
| `array_render_target(width, height, depth, clear, type, samples)` | `WebGLArrayRenderTarget` | `depth` images | One |
| `cube_render_target(size, clear, type, samples, levels=1)` | `WebGLCubeRenderTarget` | Six faces | One or more |
| `mipmapped_render_target(size, levels, clear, type, samples)` | `WebGLRenderTarget` with a mip chain | One | One or more |

`TargetKind` is a type. `is_valid` names the four values: `TARGET_2D`, `TARGET_3D`, `TARGET_ARRAY` and `TARGET_CUBE`. A bare integer does not compile. `validate` refuses any other value.

```mojo
var stack = array_render_target(64, 64, 4, Color(0, 0, 0), FLOAT_TARGET)
renderer.render_into_layer(stack, 2, 0, scene, assets, camera)
var layers = stack.array_texture()
```

| Member | Meaning |
|---|---|
| `image(layer, level=0) -> RenderTarget` | The image of one layer and one level, by reference. A draw goes into it. |
| `set_image(layer, level, image)` | Replace one image. The GPU read back uses it. The new image must match the old one in size, type, outputs and samples. |
| `clear(color)` | Clear every image. three.js's `WebGLCubeRenderTarget.clear`. |
| `generate_mipmaps()` | Fill every level from the level above it, with `downsampled(2)`. |
| `from_equirectangular_texture(panorama)` | Fill every face and level of a cube from a panorama. three.js's `fromEquirectangularTexture`. |
| `texture(filter=BILINEAR) -> Texture` | A 2D target's levels as one texture. |
| `cube_texture(filter=BILINEAR) -> CubeTexture` | A cube target's faces, each with the target's levels. |
| `texture_3d(filter=BILINEAR) -> Data3DTexture` | A 3D target's layers as a volume. |
| `array_texture(filter=BILINEAR) -> DataArrayTexture` | An array target's layers as an array texture. |

Each texture holds `attachment(0)` of each image: the light as the type stores it. A byte target gives `LINEAR` bytes. A half float or float target gives floats. A volume's rows run up, as three.js stores a 3D texture. So the bottom row of a drawn layer is row zero of that layer.

`Renderer.render_into_layer(target, layer, level, scene, assets, camera)` draws into one image. The renderer must be the size of that level. three.js has the same rule for its viewport, which you set by hand. `Renderer.render_cube_into(target, scene, assets, cube_camera)` draws the six faces of level zero, as three.js's `CubeCamera.update` does.

These draws use each image's `samples`, independent of the renderer's `antialias`. For example, `cube_render_target(64, Color(0, 0, 0), FLOAT_TARGET, samples=4)` captures four samples per pixel and keeps their linear average, including HDR light. It does not apply the renderer's supersampling as a second pass. `render_cube` instead returns byte faces and uses the renderer setting. See [Cube capture sampling](Renderer#cube-capture-sampling).

`from_equirectangular_texture` samples the panorama at `equirect_uv` of the direction through each pixel center. It uses the panorama's filter at full size, as `cube_from_equirectangular` does. three.js draws a box from the cube's center with the same shader.

This port differs from three.js in four ways:

- A mip chain needs a square target whose side is a power of two, so that each level halves exactly. three.js also allows other sizes.
- `generate_mipmaps` is a call you make. three.js generates the chain after each draw into a target whose texture has `generateMipmaps` on.
- `from_equirectangular_texture` keeps the target's type. three.js copies the panorama's type and color space onto the target's texture.
- `from_equirectangular_texture` samples each level at its own size. It does not average the level above.

## Texture copies

`render/texture_copy.mojo` copies texels from one texture into another. It copies stored numbers and converts nothing, as WebGL does. So a byte texture takes bytes and a float texture takes floats, and a copy between the two is refused.

| Function | three.js |
|---|---|
| `copy_texture_to_texture(source, destination, region=None, position=TexelPoint(0, 0, 0), source_level=0, destination_level=0)` | `copyTextureToTexture` between two 2D textures. |
| `copy_texture_to_volume(source, destination.image, region=None, position, source_level=0)` | `copyTextureToTexture` from a 2D texture into a layer of a `Data3DTexture` or a `DataArrayTexture`. |
| `copy_volume_to_volume(source.image, destination.image, region=None, position)` | `copyTextureToTexture` between two volumes, with a `Box3` source region. |
| `copy_volume_to_texture(source.image, destination, region=None, position=TexelPoint(0, 0, 0), destination_level=0)` | `copyTextureToTexture` from a `Data3DTexture` or a `DataArrayTexture` into a 2D texture. |
| `framebuffer_texture(width, height, texel_type=UNSIGNED_BYTE_TYPE, color_space=SRGB)` | `new FramebufferTexture(width, height)`: nearest, no chain, clamped. |
| `copy_framebuffer_to_texture(source, texture, position=TexelPoint(0, 0, 0), level=0)` | `copyFramebufferToTexture`. The source is a displayed `Framebuffer` or a `RenderTarget`. |

The coordinates are WebGL's. A row counts up from `v = 0`. For a `Texture` with `flip_y`, the default for an image, row zero is the last stored row. A volume's rows already run up. A framebuffer's rows count up from its bottom, as a scissor's do.

A 2D source region is a `Rect`. A volume source region is a `TexelBox`: a corner and a size in three dimensions. A destination is a `TexelPoint`. A region that is empty or reaches outside either image is refused.

A copy into level zero of a texture with a chain rebuilds the chain with `Texture.regenerate_mipmaps`. three.js calls `generateMipmap` in the same case.

`copy_volume_to_texture` writes the last layer of its region. three.js copies each layer in turn, and each layer lands on the same texels of the 2D texture. So only the last layer stays. Pass a `TexelBox` one layer deep to copy the layer that you want. The default region is the whole volume, which leaves its last layer. The position's `z` must be zero, as for every copy into a 2D texture.

`copy_framebuffer_to_texture` copies a rectangle the size of the texture's level. From a `Framebuffer` it copies the sRGB bytes into a byte texture. The default `SRGB` color space of `framebuffer_texture` reads them back as the light they show. From a `RenderTarget` it copies `attachment(0)`: a byte target fills a byte texture, and a half float or float target fills a float texture. A byte target's channel is held from zero to one and rounded to a byte. NaN and positive infinity are 255, and negative infinity is zero.

`GpuRenderer.copy_framebuffer_to_texture(texture, position, level)` does the same copy from the device's image. See [GPU backend](GPU-backend#gpurenderer).

This port differs from three.js in one way. A compressed texture is not a copy source, because the port has no compressed textures on the device.

## Tone mapping

`resolve` can compress the light into what a display can show instead of clamping it. Pass one of the seven curves and an exposure. The curve is applied to each pixel's straight color, after the unpremultiply and before the sRGB encode. Alpha is left alone.

three.js: `WebGLRenderer.toneMapping` and `toneMappingExposure`.

| Curve | Meaning |
|---|---|
| `NO_TONE_MAPPING` | Clamp and nothing else. The exposure is not applied. The default. |
| `LINEAR_TONE_MAPPING` | Scale by the exposure and clamp. |
| `REINHARD_TONE_MAPPING` | `c / (1 + c)`. Nothing reaches white. |
| `CINEON_TONE_MAPPING` | The Hejl and Burgess-Dawson filmic curve. |
| `ACES_FILMIC_TONE_MAPPING` | Hill's fit of the ACES transform, brightened as three.js brightens it. |
| `AGX_TONE_MAPPING` | Blender's AgX through rec. 2020, as Filament and three.js carry it. |
| `NEUTRAL_TONE_MAPPING` | The Khronos PBR neutral curve. |

`tone_map(color, mode, exposure)` is the function itself. The GPU kernel calls the same one. `ToneMapping` is a type. `is_valid` names the seven. A bare integer does not compile.

`check_tone_mapping(mode, exposure)` refuses any other value, and an exposure that is negative or not finite. `resolve`, `shown`, `Renderer.set_tone_mapping` and `GpuRenderer.draw` all call it.

The curve is applied once, to the composited light of each pixel. three.js applies it to each fragment before blending. On an opaque pixel that no fog reaches, the two orders agree up to rounding. A fogged pixel differs: the fog is mixed in linear light before the curve here, and after the encode in three.js. A translucent pixel differs by design. A pixel that holds data is not tone mapped at all.

Bit-for-bit equality with another implementation is not promised, because `exp2` of `log2` rounds differently from a `pow`. The background is light in the target and goes through the curve too. The `SHADE_UV` view is never tone mapped. See [Renderer](Renderer#tone-mapping).

## Framebuffer

| Member | Meaning |
|---|---|
| `Framebuffer(width, height, clear)` | An image cleared to a color, with infinite depth. |
| `get_pixel(x, y) -> Color`, `set_pixel(x, y, color)` | Read and write a pixel. |
| `depth_at(x, y) -> Float32` | The depth, or infinity where nothing was drawn. |
| `test_depth(x, y, z) -> Bool` | The depth test, for the flat rasterizer. |
| `CHANNELS` | Four. |

The pixel layout is row-major RGBA from the top, the same as a `Texture`. An image this renderer produces can be fed back in as a texture.

A width or a height below one is refused. A byte count that does not fit in an integer is refused. Every accessor raises for a coordinate outside the image.

## Why

See [Why color is linear](Why-color-is-linear).
