# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""A glTF 2.0 file's nodes, meshes, materials and textures, read from a
`.gltf` or a `.glb` into a `Scene` and an `Assets`: three.js's
`GLTFLoader`.

**What a glTF file is.** A JSON document that names buffers of bytes, and
the bytes: beside it in `.bin` files, inside it as `data:` URIs, or after
it in the one binary container a `.glb` is. Accessors say how to read
numbers out of the buffers; meshes say which accessors are positions,
normals, texture coordinates, colors and indices; materials say what a
surface is made of in the metallic-roughness model this renderer already
shades; nodes hang meshes on a transform hierarchy; a scene names the
roots. `read_gltf` reads all of that into the scene and the assets it is
handed and returns a `GltfModel` that says what went where.

**What maps to what.** A primitive becomes a `BufferGeometry` with
`position`, and `normal`, `uv`, `uv1` and `color` when it has them,
`TEXCOORD_1` becoming `uv1`, indexed when it is; a material becomes a `standard_material`, which is three.js's
`MeshStandardMaterial` and what `GLTFLoader` builds; a texture becomes a
`Texture` at its sampler's wrap and filters, read as sRGB for a base color
or an emissive map and as linear for a metallic-roughness, a normal or an
occlusion map;
a node becomes an `Object3D` at its translation, rotation and scale, or at
its matrix decomposed; each primitive on a node becomes a `Mesh`. A glTF
mesh of several primitives is a `Group` of meshes in three.js, and here
the node is that group: its meshes are not joined into one mesh that
wears a material list, as three.js does not join them. The
metallic-roughness texture is one image read twice, as glTF stores it and
as the standard material reads it: roughness from green, metalness from
blue.

**Blending.** `alphaMode` `BLEND` sets `transparent` and turns
`depth_write` off, as three.js's `loadMaterial` does, so a blended surface
does not hide the blended surfaces behind it. A point or a line takes the
`depth_write` of the material it is made from, as three.js's
`Material.copy` copies `depthWrite`.

**Occlusion.** A material's `occlusionTexture` becomes its `ao_map`, and
its `strength` the `ao_map_intensity`, as three.js reads them. Its red
channel dims the indirect light. An unlit material reads no occlusion,
as in three.js.

**A normal map's green is flipped.** A `normalTexture`'s `scale` becomes
the `normal_scale` `(scale, -scale)`, and a clear coat's normal texture
does the same, as three.js's `assignFinalMaterial` does for a geometry
with no `tangent` attribute. This loader reads no `TANGENT`, so the
renderer always builds the tangent frame from the texture coordinates.
That frame's bitangent points where `v` grows, which is down a glTF
image, and a glTF normal map's green points up the image. A material with
no normal map keeps the scale `(1, 1)`, because a `Material` refuses a
scale with no map to scale; three.js flips that unused scale too.

**Each map is placed on its own.** A `texCoord` of one gives the texture
the channel `UV_CHANNEL_1`, so the renderer samples it at `uv1`, and a
`KHR_texture_transform` gives it a transform of its own, whatever the
other maps of the material say, as three.js's `assignTexture` does.

**Texture coordinates run down in glTF.** `(0, 0)` is an image's top
left, where an image texture's `v` runs up from the bottom. three.js
answers with `flipY = false` on every glTF texture, and so does this: each
texture's `flip_y` is off, so `v` reads down from the first row, and the
geometry's coordinates and any `KHR_texture_transform` are kept as the file
has them.

**Samplers.** A texture takes its sampler's `wrapS` and `wrapT` and its
`magFilter` and `minFilter`, as three.js's `GLTFLoader` reads them; see
`GltfSampler`. A mipmap `minFilter` builds the chain.

**Skins, morph targets and animations.** A node with a `skin` draws each
primitive as a `SkinnedMesh`, its skeleton made of the joints' nodes and
the skin's inverse bind matrices, bound at the identity as three.js's
`GLTFLoader` binds it. `JOINTS_0` and `WEIGHTS_0` become `skinIndex` and
`skinWeight`, the weights normalized as three.js's `normalizeSkinWeights`
does. A primitive's `targets` become the geometry's morph targets, which
glTF holds as offsets, so `morph_relative` is set. A target's `COLOR_0`
becomes a color target, and the mesh's `extras.targetNames` name the
targets, which fills each mesh's `morph_target_dictionary`. `weights` on
the node, or on the mesh when the node has none, become the influences. Each
animation becomes an `AnimationClip`: a `translation`, `rotation` or
`scale` channel a track on the node, and a `weights` channel one
morph influence track per mesh and target. A `weights` channel drives
every mesh, plain or skinned, at its node and at every node below it that
has morph targets, as three.js's `GLTFLoader` traverses the node. `STEP` and `LINEAR` samplers
keep their names, and `CUBICSPLINE` becomes `CUBIC_SPLINE` with the
tangents split out of the keys.

**Cameras.** A node with a `camera` gets a `PerspectiveCamera` or an
`OrthographicCamera` riding it, as three.js builds one: a perspective
camera with no `aspectRatio` is square and one with no `zfar` ends at two
million meters, and an orthographic one spans `xmag` and `ymag` either
side of its axis.

**Sparse accessors.** The values a sparse accessor names replace the
elements of its buffer view, or of zeros when it has none.

**Where this differs from three.js.** A morph target without a `POSITION`
moves nothing here, where three.js adds the base positions to it as if
they were offsets. A target without a `COLOR_0` changes no color, where
three.js adds the base colors the same way. A channel on a node
the default scene does not reach is left out, and so is an animation left
with no channel. An animation whose keys all lie at time zero holds a still
pose; its clip lasts one frame at 30 frames a second, where three.js makes
a clip of no length. A skin joint the scene does not reach is refused. So is a specular
color factor outside zero to one, which a `Color` cannot hold; and any
map that reads a third set of texture coordinates or past it, since a
geometry here has only `uv` and `uv1`.

**Names.** A node's name is made unique as three.js's `createUniqueName`
makes it. White space becomes `_`, and `[`, `]`, `.`, `:` and `/` are
dropped, as `PropertyBinding.sanitizeNodeName` drops them. A name used
before then takes `_1`, `_2` and on. The names count in the order
three.js's walk takes them: every scene in turn, its own name first, then
each node's, its camera's and its light's, then its children's and its
skin's joints'. `GltfModel.node_names` and `userData.name` keep the
file's names. So a scene that is not read must be whole, as three.js
reads it too.

**Extras.** An object's `extras` become user data, as three.js's
`assignExtrasToUserData` makes them. A node's become its `user_data`,
after its `name`, which three.js also keeps as `userData.name`. A node
whose mesh has one primitive, and that has no camera and no light and is
not a joint, takes the mesh's `extras` first, since three.js's node is
that mesh. A primitive's `extras` become its geometry's `user_data`, as
three.js's `geometry.userData`. A `Mesh`, a `Material` and a `Scene` here
hold no user data,
so `GltfModel.mesh_extras`, `material_extras` and `scene_extras` hold
theirs. `extras` that are not an object are skipped, as three.js skips
them.

**Points and lines.** A primitive of points or of lines becomes a
`Points` or a `Line`, as three.js's `GLTFLoader.loadMesh` builds them,
with a `BASIC` material made from the file's: see `unlit_material`. An
index here holds triangles, so an indexed one is read out in index
order. A mesh's `extras.targetNames` name its morph targets, the
geometry's `morph_names`.

**Extensions.** Twenty-one are read, the ones three.js's `GLTFLoader` reads
that map onto something this renderer has. `KHR_materials_unlit` makes a
`BASIC` material. `KHR_materials_ior`, `KHR_materials_specular` and
`KHR_materials_clearcoat` make a `PHYSICAL` one and set its factors and
maps: the specular texture's alpha, the specular color texture, and the
clear coat's red, roughness green and normal textures. A clear coat of
zero leaves its maps out, since three.js draws none of them then.
`KHR_materials_emissive_strength` sets `emissive_intensity`.
`KHR_materials_transmission`, `KHR_materials_volume` and
`KHR_materials_dispersion` make a `PHYSICAL` one that transmits, with the
transmission and thickness textures read as data.
`KHR_materials_sheen`, `KHR_materials_iridescence` and
`KHR_materials_anisotropy` make a `PHYSICAL` one and set its sheen, its
thin film and its stretched lobe, maps included, as three.js's plugins
set them. A film or a stretch of zero leaves its maps out, since three.js
draws none of them then.
`KHR_texture_transform` moves, turns and scales a map's coordinates.
`KHR_lights_punctual` adds directional, point and spot lights to the scene.
`EXT_mesh_gpu_instancing` draws a node's primitives as `InstancedMesh`es.
A skin on that node is dropped, as three.js drops it: its instanced
meshes are drawn in their bind pose.
`KHR_mesh_quantization` needs nothing: every attribute is read at any
component type already.
`EXT_meshopt_compression` decodes each buffer view it compresses with
`loaders.meshopt`, as three.js does with its `MeshoptDecoder` set, and
reads the view from the decoded bytes. A buffer it marks as a fallback is
not read.
`KHR_materials_variants` is read as the plugin three.js's documentation
names reads it, takahirox's `GLTFMaterialsVariantsExtension`: see
`select_variant`.
`KHR_draco_mesh_compression` decodes a primitive's Draco data with
`loaders.draco`, as three.js's `DRACOLoader` decodes it: each attribute
the extension names is read from the Draco data at its accessor's
component type, normalized as the accessor says, and the triangles come
from the Draco data too. An attribute the extension does not name is read
from its accessor. Draco would round a float attribute read at an
integer type; a file that asks for that is not valid glTF, and it is
refused.
`EXT_materials_bump` makes a `PHYSICAL` one with a bump map, as three.js
reads it. `KHR_texture_basisu` reads the KTX 2.0 image it names through
`render.ktx2`; see `ktx2_texture`. `EXT_texture_webp` reads the WebP
image it names through `render.webp`, before the texture's own `source`,
as three.js's plugin reads it.

**Not ported.** Every other extension: a file whose `extensionsRequired`
names one is refused, as three.js refuses it, and one that only uses an
extension is read without it. A primitive of triangle strips or fans is
refused.

**A point or a line on a skinned or an instanced node.** three.js has no
skinned line and no instanced line. Its loader binds a skeleton to a
`SkinnedMesh` alone, so a primitive of points or lines on a skinned node
is drawn unskinned. Its `GLTFMeshGpuInstancing` instances a mesh only
when every primitive is triangles, so a node whose mesh holds a point or
a line draws that mesh once, as if the node had no instancing. This
loader does the same.

## Numerical range correction

Finite norm-dependent directions and lengths use scale-safe arithmetic.
Extreme finite results can differ from direct three.js r180 arithmetic.
See `docs/wiki/Norm-consumers.md` for the changed operations, retained
limits, and explicit zero and nonfinite rules.
"""

from std.math import isfinite, inf, pi, sqrt

from core.ordinal import (
    index_in_count,
    ordinal_valid,
    require_index_in_count,
    require_valid,
    require_non_negative,
    require_positive,
)

from core.extent import require_closed_count

from core.binary import copy_bytes, little_endian_u16, little_endian_u32
from loaders.gltf_layout import AccessorLayout, check_buffer_range
from animation.animation_clip import AnimationClip
from animation.keyframe_track import (
    CUBIC_SPLINE,
    LINEAR as LINEAR_KEYS,
    QUATERNION,
    SCALE,
    STEP,
    Interpolation,
    KeyframeTrack,
    MORPH_INFLUENCE,
    MeshIndex,
    SkinnedMeshIndex,
    TrackKind,
    TrackTarget,
    rising_key_times,
    morph_target,
    node_target,
    skinned_morph_target,
    POSITION as TRANSLATION,
)
from cameras.orthographic_camera import OrthographicCamera
from cameras.perspective_camera import PerspectiveCamera
from core.assets import Assets
from core.buffer_attribute import BufferAttribute
from math.utils import (
    ComponentType,
    INT16_COMPONENT,
    INT8_COMPONENT,
    UINT16_COMPONENT,
    UINT32_COMPONENT,
    UINT8_COMPONENT,
)
from core.buffer_geometry import (
    COLOR,
    NORMAL,
    POSITION,
    UV,
    UV1,
    BufferGeometry,
)
from core.geometry_store import GeometryId
from core.object3d import NO_PARENT, NodeId, Object3D, _place_from_column_major
from core.scene import Scene
from core.user_data import UserData, user_data_of
from lights.light import directional_light, point_light, spot_light
from loaders.draco import (
    DRACO_TRIANGULAR_MESH,
    DracoGeometry,
    _decode_draco_owned,
)
from loaders.bytes import decode_base64
from loaders.js_text import without_bom
from loaders.image_file import decode_image
from loaders.fbx import sanitize_node_name
from loaders.file_path import confined_path, path_directory
from loaders.draco_attributes import DracoDataType
from loaders.meshopt import (
    FILTER_NONE,
    decode_gltf_buffer,
    meshopt_filter,
    meshopt_mode,
)
from loaders.json import (
    ARRAY,
    NO_NODE,
    NUMBER,
    OBJECT,
    STRING,
    JsonDocument,
    parse_json,
    present,
)
from materials.material import (
    BASIC,
    DEFAULT_IOR,
    DEFAULT_IRIDESCENCE_IOR,
    DEFAULT_THICKNESS_MAXIMUM,
    DEFAULT_THICKNESS_MINIMUM,
    DOUBLE_SIDE,
    FRONT_SIDE,
    NO_TEXTURE,
    PHYSICAL,
    STANDARD,
    Material,
    MaterialId,
    Side,
    points_material,
    standard_material,
)
from math.matrix4 import Matrix4
from objects.skeleton import Bone, Skeleton
from objects.instanced_mesh import InstancedMesh
from objects.skinned_mesh import (
    SKIN_INDEX,
    SKIN_WEIGHT,
    SkinnedMesh,
    normalized_skin_weights,
)
from math.quaternion import Quaternion
from math.vector2 import Vector2
from math.vector3 import Vector3
from objects.mesh import Mesh
from objects.line import LOOP, SEGMENTS, STRIP, Line, LineMode
from objects.points import Points
from render.framebuffer import Color, FloatColor
from render.srgb import LINEAR, SRGB, ColorSpace
from render import ktx2
from loaders.gltf_format import (
    COMPONENT_BYTE,
    COMPONENT_FLOAT,
    COMPONENT_SHORT,
    COMPONENT_UNSIGNED_BYTE,
    COMPONENT_UNSIGNED_INT,
    COMPONENT_UNSIGNED_SHORT,
    DRACO_MESH_COMPRESSION,
    EMISSIVE_STRENGTH,
    FILTER_LINEAR,
    FILTER_LINEAR_MIPMAP_LINEAR,
    GLB_BIN_CHUNK,
    GLB_CHUNK_HEADER_BYTES,
    GLB_HEADER_BYTES,
    GLB_JSON_CHUNK,
    GLB_MAGIC,
    GLB_VERSION,
    GPU_INSTANCING,
    LIGHTS_PUNCTUAL,
    MATERIALS_ANISOTROPY,
    MATERIALS_BUMP,
    MATERIALS_CLEARCOAT,
    MATERIALS_DIFFUSE_ROUGHNESS,
    MATERIALS_DISPERSION,
    MATERIALS_IOR,
    MATERIALS_IRIDESCENCE,
    MATERIALS_SHEEN,
    MATERIALS_SPECULAR,
    MATERIALS_TRANSMISSION,
    MATERIALS_UNLIT,
    MATERIALS_VARIANTS,
    MATERIALS_VOLUME,
    MESHOPT_COMPRESSION,
    MESH_QUANTIZATION,
    MODE_LINES,
    MODE_LINE_LOOP,
    MODE_POINTS,
    MODE_TRIANGLES,
    TEXTURE_BASISU,
    TEXTURE_TRANSFORM,
    TEXTURE_WEBP,
    WRAP_CLAMP,
    WRAP_MIRROR,
    WRAP_REPEAT,
    filter_of_gl,
)
from render.texture import (
    Alpha,
    BILINEAR,
    CLAMP,
    COVERAGE,
    IGNORED,
    MIRROR,
    NEAREST,
    REPEAT,
    LINEAR_MIPMAP_LINEAR,
    UV_CHANNEL_1,
    Filter,
    Texture,
    Wrap,
    texture_from,
)
from loaders.image_batch import TextureDecodeSource, decode_textures
from render.texture_store import TextureId
from std.memory import bitcast
from std.os import stat
from std.pathlib import Path
from units.si import Angle, Duration, Length, METER, NANOMETER, RADIAN, SECOND

# How long a clip of a still pose lasts: one frame at 30 frames a second.
comptime _STILL_POSE_SECONDS = Float32(1.0 / 30.0)


def require_sparse_indices(index_type: Int) raises:
    """Refuse a glTF sparse index type that is not an unsigned integer.

    Nothing. The call returns when the type is an unsigned byte, an
    unsigned short, or an unsigned int.

    Args:
        index_type: The accessor component type.

    Raises:
        Error: If the type is not one of those three.
    """
    if (
        index_type != COMPONENT_UNSIGNED_BYTE
        and index_type != COMPONENT_UNSIGNED_SHORT
        and index_type != COMPONENT_UNSIGNED_INT
    ):
        raise Error("glTF: sparse indices must be unsigned integers")


def require_rising_sparse_index(element: Int, last: Int, count: Int) raises:
    """Refuse a glTF sparse index that does not rise, or that falls outside
    the accessor.

    Nothing. The call returns when the index is above `last` and below
    `count`.

    Args:
        element: The index just read.
        last: The previous index, or -1 before the first.
        count: How many elements the accessor has.

    Raises:
        Error: If the index is at or below `last`, or at or past `count`.
    """
    if element <= last or element >= count:
        raise Error(
            "glTF: sparse indices must rise and stay inside the accessor"
        )


def require_gltf_mesh(mesh: Int, count: Int) raises:
    """Refuse a glTF node mesh that the file does not have.

    Nothing. The call returns when the index names a mesh.

    Args:
        mesh: The mesh index the node names.
        count: How many meshes the file has.

    Raises:
        Error: If the index is past the last mesh.
    """
    if mesh >= count:
        raise Error("glTF: a node names a mesh that is not there")


@fieldwise_init
struct GltfSampler(ImplicitlyCopyable):
    """A glTF sampler as a texture reads it: its two wraps and its two
    filters, three.js's `wrapS`, `wrapT`, `magFilter` and `minFilter`.

    What `read_gltf` gives every texture of the sampler, and what the
    exporter writes one from.
    """

    var wrap_s: Wrap
    var wrap_t: Wrap
    var mag_filter: Filter
    var min_filter: Filter

    def __init__(out self):
        """Create glTF's sampler when a texture names none: repeated both
        ways, linear, and trilinear down a chain, as three.js reads it."""
        self.wrap_s = REPEAT
        self.wrap_t = REPEAT
        self.mag_filter = BILINEAR
        self.min_filter = LINEAR_MIPMAP_LINEAR


# What a material's `alphaCutoff` is when `MASK` names none.
comptime DEFAULT_ALPHA_CUTOFF = Float32(0.5)

# What three.js's `GLTFLoader` gives a perspective camera that names no
# aspect ratio, and where it ends one that names no far plane: glTF's
# infinite projection, which a `PerspectiveCamera` cannot hold.
comptime DEFAULT_ASPECT = Float32(1)
comptime DEFAULT_FAR = Float32(2e6)

# A spot light's cone when `KHR_lights_punctual` names none: no inner cone,
# and an outer one of a quarter of a half turn, the specification's.
comptime DEFAULT_OUTER_CONE = Float32(pi / 4)


@fieldwise_init
struct GltfCameraKind(Equatable, ImplicitlyCopyable, Writable):
    """Which of glTF's two projections a camera has, as a type rather than a
    bare int.

    `GltfCamera.perspective` and `GltfCamera.orthographic` stop
    `GltfCameraKind(9)` with `is_valid`.
    """

    var value: Int

    def is_valid(self) -> Bool:
        """Return True if this is `GLTF_PERSPECTIVE` or `GLTF_ORTHOGRAPHIC`."""
        return ordinal_valid(self.value, GLTF_ORTHOGRAPHIC.value)


# A camera of glTF's `perspective` type, three.js's `PerspectiveCamera`.
comptime GLTF_PERSPECTIVE = GltfCameraKind(0)
# A camera of glTF's `orthographic` type, three.js's `OrthographicCamera`.
comptime GLTF_ORTHOGRAPHIC = GltfCameraKind(1)


def require_gltf_camera(kind: GltfCameraKind) raises:
    """Refuse a glTF camera kind that is not known.

    Nothing. The call returns when the kind is named.

    Args:
        kind: The camera kind.

    Raises:
        Error: If the kind is not known.
    """
    require_valid(kind.is_valid(), "glTF: a camera kind that is not known")


struct GltfCamera(Copyable, Movable):
    """One camera a node of the file carries, already riding that node."""

    var kind: GltfCameraKind
    # The camera's index in the file's `cameras`, and its `name`.
    var index: Int
    var name: String
    # The scene node the camera rides.
    var node: NodeId
    var _perspective: Optional[PerspectiveCamera]
    var _orthographic: Optional[OrthographicCamera]

    def __init__(
        out self,
        index: Int,
        name: String,
        node: NodeId,
        camera: PerspectiveCamera,
    ):
        """Hold a perspective camera.

        Args:
            index: The camera's index in the file.
            name: The camera's name, or empty.
            node: The scene node it rides.
            camera: The camera.
        """
        self.kind = GLTF_PERSPECTIVE
        self.index = index
        self.name = name
        self.node = node
        self._perspective = camera
        self._orthographic = None

    def __init__(
        out self,
        index: Int,
        name: String,
        node: NodeId,
        var camera: OrthographicCamera,
    ):
        """Hold an orthographic camera.

        Args:
            index: The camera's index in the file.
            name: The camera's name, or empty.
            node: The scene node it rides.
            camera: The camera, consumed.
        """
        self.kind = GLTF_ORTHOGRAPHIC
        self.index = index
        self.name = name
        self.node = node
        self._perspective = None
        self._orthographic = camera^

    def perspective(self) raises -> PerspectiveCamera:
        """Return the camera as a perspective camera.

        Returns:
            The camera, riding its node.

        Raises:
            Error: If the kind is not one there is, or it is not
                `GLTF_PERSPECTIVE`, or no perspective camera is held.
        """
        require_gltf_camera(self.kind)
        if self.kind != GLTF_PERSPECTIVE:
            raise Error("glTF: the camera is not a perspective camera")
        if not Bool(self._perspective):
            raise Error("glTF: the camera holds no perspective camera")
        return self._perspective.value()

    def orthographic(self) raises -> OrthographicCamera:
        """Return the camera as an orthographic camera.

        Returns:
            The camera, riding its node.

        Raises:
            Error: If the kind is not one there is, or it is not
                `GLTF_ORTHOGRAPHIC`, or no orthographic camera is held.
        """
        require_gltf_camera(self.kind)
        if self.kind != GLTF_ORTHOGRAPHIC:
            raise Error("glTF: the camera is not an orthographic camera")
        if not Bool(self._orthographic):
            raise Error("glTF: the camera holds no orthographic camera")
        return self._orthographic.value().copy()


@fieldwise_init
struct GltfObjectKind(Equatable, ImplicitlyCopyable, Writable):
    """Which of the scene's lists an object the loader drew is in, as a
    type rather than a bare int.

    `select_variant` stops `GltfObjectKind(9)` with `is_valid`.
    """

    var value: Int

    def is_valid(self) -> Bool:
        """Return True if this is one of the five kinds.

        Returns:
            Whether it is `GLTF_MESH`, `GLTF_SKINNED_MESH`,
            `GLTF_INSTANCED_MESH`, `GLTF_LINE` or `GLTF_POINTS`.
        """
        return self.value >= GLTF_MESH.value and self.value <= GLTF_POINTS.value


# In `scene.meshes`.
comptime GLTF_MESH = GltfObjectKind(0)
# In `scene.skinned_meshes`.
comptime GLTF_SKINNED_MESH = GltfObjectKind(1)
# In `scene.instanced_meshes`.
comptime GLTF_INSTANCED_MESH = GltfObjectKind(2)
# In `scene.lines`.
comptime GLTF_LINE = GltfObjectKind(3)
# In `scene.points`.
comptime GLTF_POINTS = GltfObjectKind(4)


@fieldwise_init
struct GltfVariantObject(Copyable, Movable):
    """An object whose primitive `KHR_materials_variants` maps, and the
    material it draws with for each variant: the plugin's
    `userData.variantMaterials`, with every material already made, as its
    `ensureLoadVariants` makes them."""

    # Which scene list the object is in, and where.
    var kind: GltfObjectKind
    var index: Int
    # The material it was drawn with, which no variant or an unknown one
    # puts back.
    var original: MaterialId
    # One per `GltfModel.variants`: the material the variant draws it
    # with, or `original` when the variant does not map the primitive.
    var materials: List[MaterialId]


struct GltfModel(Copyable, Movable):
    """What `read_gltf` put into the scene and the assets, by the file's
    own indices."""

    # One entry per glTF node: the scene node it became, or `NO_PARENT`
    # for a node the loaded scene does not reach.
    var nodes: List[NodeId]
    # Each node's `name`, or empty.
    var node_names: List[String]
    # One entry per glTF mesh: where its primitives' geometries begin in
    # `geometries`, and how many there are.
    var first_primitives: List[Int]
    var primitive_counts: List[Int]
    # One geometry per primitive, mesh by mesh.
    var geometries: List[GeometryId]
    # One entry per glTF material.
    var materials: List[MaterialId]
    # One entry per glTF texture, as read for a base color or an emissive
    # map, or `NO_TEXTURE` when no material read it that way.
    var color_textures: List[TextureId]
    # The same textures as read for a metallic-roughness or a normal map.
    var data_textures: List[TextureId]
    # Where the meshes this file added begin in `scene.meshes`, and how
    # many there are.
    var first_mesh: Int
    var mesh_count: Int
    # The same for the skinned meshes this file added to
    # `scene.skinned_meshes`.
    var first_skinned_mesh: Int
    var skinned_mesh_count: Int
    # The same for the instanced meshes `EXT_mesh_gpu_instancing` added to
    # `scene.instanced_meshes`.
    var first_instanced_mesh: Int
    var instanced_mesh_count: Int
    # The same for the lines and the points that primitives of lines and
    # of points added to `scene.lines` and `scene.points`.
    var first_line: Int
    var line_count: Int
    var first_points: Int
    var points_count: Int
    # The same for the lights `KHR_lights_punctual` added to
    # `scene.lights`, one per node that carries a light.
    var first_light: Int
    var light_count: Int
    # One entry per node that carries a camera and that the loaded scene
    # reaches, in the order the nodes were placed.
    var cameras: List[GltfCamera]
    # One clip per glTF animation that drives something the loaded scene
    # reaches, in the file's order.
    var animations: List[AnimationClip]
    # Each glTF mesh's `extras`, three.js's `mesh.userData`, or empty.
    var mesh_extras: List[UserData]
    # Each glTF material's `extras`, three.js's `material.userData`, or
    # empty. A `Material` here holds no user data; see `read_gltf`.
    var material_extras: List[UserData]
    # The loaded scene's `extras`, three.js's `scene.userData`, or empty.
    var scene_extras: UserData
    # `KHR_materials_variants`' variant names, made unique as the plugin's
    # `gltf.userData.variants` are: a second "red" is "red.1".
    var variants: List[String]
    # Each drawn object whose primitive the variants map.
    var variant_objects: List[GltfVariantObject]

    def __init__(out self):
        """Start empty."""
        self.nodes = List[NodeId]()
        self.node_names = List[String]()
        self.first_primitives = List[Int]()
        self.primitive_counts = List[Int]()
        self.geometries = List[GeometryId]()
        self.materials = List[MaterialId]()
        self.color_textures = List[TextureId]()
        self.data_textures = List[TextureId]()
        self.first_mesh = 0
        self.mesh_count = 0
        self.first_skinned_mesh = 0
        self.skinned_mesh_count = 0
        self.first_instanced_mesh = 0
        self.instanced_mesh_count = 0
        self.first_line = 0
        self.line_count = 0
        self.first_points = 0
        self.points_count = 0
        self.first_light = 0
        self.light_count = 0
        self.cameras = List[GltfCamera]()
        self.animations = List[AnimationClip]()
        self.mesh_extras = List[UserData]()
        self.material_extras = List[UserData]()
        self.scene_extras = UserData()
        self.variants = List[String]()
        self.variant_objects = List[GltfVariantObject]()

    def node_count(self) -> Int:
        """Return how many nodes the file has."""
        return len(self.nodes)

    def mesh_geometries(self, mesh: Int) raises -> List[GeometryId]:
        """Return the geometries of one glTF mesh's primitives.

        Args:
            mesh: The mesh's index in the file.

        Returns:
            One geometry id per primitive.

        Raises:
            Error: If the index names no mesh.
        """
        if not index_in_count(mesh, len(self.first_primitives)):
            raise Error("glTF: no mesh at index " + String(mesh))
        var found = List[GeometryId]()
        for offset in range(self.primitive_counts[mesh]):
            found.append(self.geometries[self.first_primitives[mesh] + offset])
        return found^


@fieldwise_init
struct _GltfDecodeSource[
    loader_origin: Origin[mut=False],
    texture_origin: Origin[mut=False],
    space_origin: Origin[mut=False],
](TextureDecodeSource):
    """Immutable image descriptors borrowed until all decode tasks join."""

    var loader: Pointer[_Loader, Self.loader_origin]
    var textures: Pointer[Int, Self.texture_origin]
    var spaces: Pointer[ColorSpace, Self.space_origin]

    def decode(self, index: Int) raises -> Texture:
        """Read and decode one core map using the serial loader's settings."""
        var texture = self.textures[unsafe_offset=index]
        # Read errors already carry their original source context. Keep
        # them separate from the decoder's glTF error prefix.
        var image = self.loader[].image_bytes(
            self.loader[].texture_images[texture]
        )
        var sampling = self.loader[].texture_samplers[texture]
        var space = self.spaces[unsafe_offset=index]
        var alpha = IGNORED if space == LINEAR else COVERAGE
        try:
            if is_ktx2(image):
                return ktx2_texture(image, sampling, space, alpha)
            return texture_from(
                decode_image(image),
                sampling.wrap_s,
                sampling.mag_filter,
                space,
                sampling.min_filter.is_mipmap(),
                alpha=alpha,
            )
        except e:
            raise Error("glTF: " + String(e))


def read_gltf(
    path: String, mut scene: Scene, mut assets: Assets, workers: Int = 1
) raises -> GltfModel:
    """Read a `.gltf` or a `.glb` file into a scene and its assets.

    A `.glb` is told by its magic; anything else is read as JSON, less
    one leading byte order mark, as three.js's `TextDecoder` drops it. A
    buffer or an image named by a relative URI is read from the file's
    own directory.

    Args:
        path: The file.
        scene: The scene to add the nodes and meshes to.
        assets: Where the geometries, materials and textures go.
        workers: How many images to decode at once; see `load_gltf`.

    Returns:
        What went where.

    Raises:
        Error: If the file cannot be read, or everything `load_gltf`
            raises.
    """
    var bytes = Path(path).read_bytes()
    var directory = path_directory(path)
    if len(bytes) >= 4 and little_endian_u32(bytes, 0) == GLB_MAGIC:
        var parts = split_glb(bytes)
        return load_gltf(parts[0], parts[1], directory, scene, assets, workers)
    return load_gltf(
        without_bom(String(from_utf8=Span(bytes))),
        List[UInt8](),
        directory,
        scene,
        assets,
        workers,
    )


def split_glb(bytes: List[UInt8]) raises -> Tuple[String, List[UInt8]]:
    """Return a `.glb` container's JSON text and its binary chunk.

    The JSON loses one leading byte order mark, as three.js's
    `TextDecoder` drops it. A chunk of a type that is neither JSON nor
    binary is skipped, as the specification says a reader must skip it
    and three.js's `GLTFBinaryExtension` skips it.

    Args:
        bytes: The whole file.

    Returns:
        The JSON, and the binary chunk's bytes, empty when there is none.

    Raises:
        Error: If the magic, the version or the length is wrong, the first
            chunk is not JSON, a chunk runs past the file, or there are two
            JSON chunks or two binary chunks.
    """
    if (
        len(bytes) < GLB_HEADER_BYTES
        or little_endian_u32(bytes, 0) != GLB_MAGIC
    ):
        raise Error("glTF: not a .glb container")
    if little_endian_u32(bytes, 4) != GLB_VERSION:
        raise Error("glTF: only version 2 of the binary container is read")
    if little_endian_u32(bytes, 8) != len(bytes):
        raise Error("glTF: the container's length does not match the file")
    var at = GLB_HEADER_BYTES
    var json = String()
    var bin = List[UInt8]()
    var seen_json = False
    while at < len(bytes):
        if at + GLB_CHUNK_HEADER_BYTES > len(bytes):
            raise Error("glTF: a chunk header runs past the file")
        var length = little_endian_u32(bytes, at)
        var kind = little_endian_u32(bytes, at + 4)
        var start = at + GLB_CHUNK_HEADER_BYTES
        if start + length > len(bytes):
            raise Error("glTF: a chunk runs past the file")
        var chunk = copy_bytes(bytes, start, length)
        if kind == GLB_JSON_CHUNK:
            if seen_json:
                raise Error("glTF: two JSON chunks")
            seen_json = True
            json = without_bom(String(from_utf8=Span(chunk)))
        elif kind == GLB_BIN_CHUNK:
            if not seen_json:
                raise Error("glTF: the first chunk must be JSON")
            if len(bin) > 0:
                raise Error("glTF: two binary chunks")
            bin = chunk^
        # A chunk of any other type is skipped: glTF 2.0 says a reader
        # must ignore it, and three.js's `GLTFBinaryExtension` does.
        at = start + length
    if not seen_json:
        raise Error("glTF: the container holds no JSON chunk")
    return (json^, bin^)


def load_gltf(
    text: String,
    bin: List[UInt8],
    directory: String,
    mut scene: Scene,
    mut assets: Assets,
    workers: Int = 1,
) raises -> GltfModel:
    """Read a glTF document into a scene and its assets.

    With more than one worker, every texture a material's core slots read
    (its base color and emissive maps in sRGB, its normal, occlusion and
    metal and roughness maps as numbers) is decoded and mipmapped first,
    `workers` at a time, and the materials find them built. A texture an
    extension reads is decoded when it is read, as with one worker.
    A free worker claims the next image without a batch barrier. Each
    worker reads compressed bytes only for its current image. Results
    move in first-use order after every job succeeds. A failed predecode
    adds no textures; other glTF load steps are not transactional.
    Read and decode failures use the first failing job in source order.

    Args:
        text: The JSON.
        bin: A `.glb`'s binary chunk, which the first buffer without a URI
            names; empty for a `.gltf`.
        directory: Where a relative URI is read from, ending in a slash,
            or empty for the working directory.
        scene: The scene to add the nodes and meshes to.
        assets: Where the geometries, materials and textures go.
        workers: How many images to decode at once.

    Returns:
        What went where.

    Raises:
        Error: If the JSON is not JSON or not glTF 2, an extension this
            loader does not read is required, a buffer, accessor, image, material, mesh, node,
            skin, camera or animation is malformed or names something the
            file does not have, a primitive is a strip or a fan of
            triangles, a skin names a joint the scene does not reach, or a
            camera, a skeleton, a morph target or a track is one its type
            refuses. Also if an extension is malformed, a material's
            texture transforms differ, a specular color factor is outside
            zero to one, `targetNames` do not name each target, a
            texture names no image, a KTX 2.0 image is
            refused by `render.ktx2`, a WebP image by `render.webp`, or a
            material, a
            light or an instance matrix is one its type refuses.
    """
    var document = parse_json(text)
    var root = document.root()
    if document.kind(root) != OBJECT:
        raise Error("glTF: the document is not an object")
    _check_asset(document, root)
    var required = document.get(root, "extensionsRequired")
    if required != NO_NODE:
        for slot in range(document.length(required)):
            var name = document.string(document.at(required, slot))
            if not is_supported_extension(name):
                raise Error(
                    "glTF: the file requires an extension that is not read: "
                    + name
                )
    var loader = _Loader(document^, bin, directory)
    loader.read_buffers()
    loader.read_textures()
    if workers > 1:
        loader.predecode(assets, workers)
    loader.read_materials(assets)
    loader.read_variants()
    loader.read_meshes(assets)
    loader.read_nodes(scene, assets)
    loader.read_animations()
    return loader.model.copy()


def select_variant(
    model: GltfModel, mut scene: Scene, name: Optional[String] = None
) raises:
    """Draw every object that `KHR_materials_variants` maps with a
    variant's material: the plugin's `selectVariant` over the whole
    scene.

    A variant that does not map an object's primitive, a name that is no
    variant, and no name at all each put the object's original material
    back, as the plugin does.

    Args:
        model: What `read_gltf` read, with its variants.
        scene: The scene it read them into.
        name: The variant, as `model.variants` names it, or none.

    Raises:
        If an object's kind is not one there is, or the scene no longer
        has the object.
    """
    var which = -1
    if Bool(name):
        for slot in range(len(model.variants)):
            if model.variants[slot] == name.value():
                which = slot
    for ref object in model.variant_objects:
        require_valid(
            object.kind.is_valid(), "glTF: an object kind that is not known"
        )
        var material = object.original
        if which >= 0:
            material = object.materials[which]
        var index = object.index
        var count: Int
        if object.kind == GLTF_MESH:
            count = len(scene.meshes)
        elif object.kind == GLTF_SKINNED_MESH:
            count = len(scene.skinned_meshes)
        elif object.kind == GLTF_INSTANCED_MESH:
            count = len(scene.instanced_meshes)
        elif object.kind == GLTF_LINE:
            count = len(scene.lines)
        else:
            count = len(scene.points)
        require_index_in_count(
            index,
            count,
            "glTF: the scene no longer has an object that a variant maps",
        )
        if object.kind == GLTF_MESH:
            scene.meshes[index].material = material
        elif object.kind == GLTF_SKINNED_MESH:
            scene.skinned_meshes[index].material = material
        elif object.kind == GLTF_INSTANCED_MESH:
            scene.instanced_meshes[index].material = material
        elif object.kind == GLTF_LINE:
            scene.lines[index].material = material
        else:
            scene.points[index].material = material


def is_supported_extension(name: String) -> Bool:
    """Return True if this loader reads an extension, so a file can
    require it.

    Args:
        name: The extension's name, as `extensionsRequired` lists it.

    Returns:
        Whether it is one of the twenty-one this loader reads.
    """
    return (
        name == EMISSIVE_STRENGTH
        or name == MATERIALS_BUMP
        or name == TEXTURE_BASISU
        or name == MATERIALS_IOR
        or name == MATERIALS_SPECULAR
        or name == MATERIALS_CLEARCOAT
        or name == MATERIALS_SHEEN
        or name == MATERIALS_IRIDESCENCE
        or name == MATERIALS_ANISOTROPY
        or name == MATERIALS_UNLIT
        or name == MATERIALS_TRANSMISSION
        or name == MATERIALS_VOLUME
        or name == MATERIALS_DISPERSION
        or name == TEXTURE_TRANSFORM
        or name == LIGHTS_PUNCTUAL
        or name == MESH_QUANTIZATION
        or name == GPU_INSTANCING
        or name == MESHOPT_COMPRESSION
        or name == MATERIALS_VARIANTS
        or name == TEXTURE_WEBP
        or name == DRACO_MESH_COMPRESSION
    )


def _check_asset(document: JsonDocument, root: Int) raises:
    """Refuse a document that is not glTF 2.x."""
    var asset = document.required_kind(
        root, "asset", OBJECT, "glTF: no asset object"
    )
    var version = document.required_kind(
        asset, "version", STRING, "glTF: no asset version"
    )
    if not document.string(version).startswith("2."):
        raise Error("glTF: only version 2 is read")


comptime MAX_GLTF_BUFFER_BYTES = 536870912
"""The largest raw glTF buffer read into host memory: 512 MiB."""


def _data_uri_bytes(
    uri: String, limit: Int = MAX_GLTF_BUFFER_BYTES
) raises -> List[UInt8]:
    """Return the bytes of a `data:` URI, which must be base64."""
    var comma = uri.find(",").or_else(-1)
    require_non_negative(comma, "glTF: a data URI without a comma")
    var header = _slice(uri, 0, comma)
    if not header.endswith(";base64"):
        raise Error("glTF: only a base64 data URI is read")
    var encoded_length = uri.byte_length() - (comma + 1)
    if encoded_length > ((limit + 2) // 3) * 4:
        raise Error("glTF: a data URI exceeds the buffer byte limit")
    return decode_base64(_slice(uri, comma + 1, uri.byte_length()))


def _slice(text: String, start: Int, end: Int) -> String:
    """Return the bytes of `text` from `start` to `end` as a string."""
    var out = List[UInt8]()
    var bytes = text.as_bytes()
    for index in range(start, end):
        out.append(bytes[index])
    return String(unsafe_from_utf8=out)


def _hex_value(byte: UInt8) -> Int:
    """Return the value of one hexadecimal digit, or -1."""
    if byte >= UInt8(ord("0")) and byte <= UInt8(ord("9")):
        return Int(byte - UInt8(ord("0")))
    var lower = byte | 0x20
    if lower >= UInt8(ord("a")) and lower <= UInt8(ord("f")):
        return Int(lower - UInt8(ord("a"))) + 10
    return -1


def _percent_decoded(uri: String) raises -> String:
    """Return a relative URI with its `%XX` escapes decoded, as RFC 3986
    writes a space or a non-ASCII byte in a file name.

    Raises:
        Error: If a `%` is not followed by two hexadecimal digits.
    """
    var raw = uri.as_bytes()
    var out = List[UInt8](capacity=len(raw))
    var index = 0
    while index < len(raw):
        if raw[index] != UInt8(ord("%")):
            out.append(raw[index])
            index += 1
            continue
        var high = _hex_value(raw[index + 1]) if index + 2 < len(raw) else -1
        var low = _hex_value(raw[index + 2]) if index + 2 < len(raw) else -1
        if high < 0 or low < 0:
            raise Error("glTF: a URI has a malformed percent escape: " + uri)
        out.append(UInt8(high * 16 + low))
        index += 3
    return String(from_utf8_lossy=out)


def _uri_bytes(
    uri: String, directory: String, limit: Int = MAX_GLTF_BUFFER_BYTES
) raises -> List[UInt8]:
    """Return the bytes a URI names: decoded from a `data:` URI, or read
    from a file beside the document, its percent escapes decoded. A file
    larger than `limit` is refused before it is read."""
    if uri.startswith("data:"):
        return _data_uri_bytes(uri, limit)
    if ":" in uri:
        raise Error("glTF: only a data URI or a relative path is read: " + uri)
    var decoded = _percent_decoded(uri)
    var resolved = confined_path(directory, decoded, "glTF")
    var file = Path(resolved)
    # A file that is not there fails in `read_bytes`, with its own message.
    if file.exists():
        if Int(stat(resolved).st_size) > limit:
            raise Error(
                "glTF: a file exceeds the buffer byte limit: " + decoded
            )
    return file.read_bytes()


struct _DracoPrimitive(Movable):
    """A primitive's decoded `KHR_draco_mesh_compression` data, and the
    Draco unique id of each glTF attribute it holds."""

    var geometry: DracoGeometry
    var names: List[String]
    var ids: List[Int]

    def __init__(
        out self,
        var geometry: DracoGeometry,
        var names: List[String],
        var ids: List[Int],
    ):
        self.geometry = geometry^
        self.names = names^
        self.ids = ids^


struct UniqueNames(Movable):
    """The names used so far, three.js's `GLTFParser.nodeNamesUsed`.

    `unique` is three.js's `createUniqueName`: a name sanitized as
    `PropertyBinding.sanitizeNodeName` sanitizes it, then `_1`, `_2` and on
    for a name used before. The glTF and the gaussian splat loaders share
    it.
    """

    var names: List[String]
    var uses: List[Int]

    def __init__(out self):
        """Start with none used."""
        self.names = List[String]()
        self.uses = List[Int]()

    def unique(mut self, original: String) -> String:
        """Return a name made unique, three.js's `createUniqueName`.

        Args:
            original: The name wanted.

        Returns:
            The sanitized name, or it with `_N` after it when it was used
            before.
        """
        var name = sanitize_node_name(original)
        for at in range(len(self.names)):
            if self.names[at] == name:
                self.uses[at] += 1
                return name + "_" + String(self.uses[at])
        self.names.append(name)
        self.uses.append(0)
        return name


struct _Reached(Movable):
    """What three.js's naming walk has reached so far: each node shallow,
    as `_loadNodeShallow` reads it, and deep, as `loadNode` reads it with
    its children; each camera and light; and each node's name."""

    var shallow: List[Bool]
    var deep: List[Bool]
    var cameras: List[Int]
    var lights: List[Int]
    var names: List[String]

    def __init__(out self, count: Int):
        """Start with none of `count` nodes reached."""
        self.shallow = List[Bool](length=count, fill=False)
        self.deep = List[Bool](length=count, fill=False)
        self.cameras = List[Int]()
        self.lights = List[Int]()
        self.names = List[String](length=count, fill=String())


struct _Loader(Movable):
    """The document, its bytes, and the ids handed out so far."""

    var document: JsonDocument
    var bin: List[UInt8]
    var directory: String
    var buffers: List[List[UInt8]]
    # Per buffer, whether it holds no bytes: one with no URI past a
    # `.glb`'s binary chunk, or one `EXT_meshopt_compression` marks as a
    # fallback. Only a compressed buffer view can name it.
    var placeholders: List[Bool]
    # Per buffer view, the buffer that holds its decoded bytes when
    # `EXT_meshopt_compression` compresses it, or -1.
    var decoded_views: List[Int]
    # Whether the root has `KHR_materials_variants`; without it, the
    # plugin reads no primitive's mappings.
    var has_variants: Bool
    var model: GltfModel
    # The material a primitive without one draws with, made once.
    var default_material: MaterialId
    var has_default_material: Bool
    # A material with vertex colors on, made once per material that a
    # colored primitive asks for; `NO_MATERIAL_VARIANT` until then.
    var tinted_materials: List[MaterialId]
    var has_tinted: List[Bool]
    # Each glTF texture's image index and sampler settings, resolved once
    # and read twice when both a color and a data map ask for it.
    var texture_images: List[Int]
    var texture_samplers: List[GltfSampler]
    # One number for each glTF texture's image and sampler together: two
    # textures with the same number read the same image the same way.
    var texture_keys: List[Int]
    # Each glTF texture read linear with its alpha kept, as a sheen
    # roughness texture is, or `NO_TEXTURE` until one asks for it.
    var alpha_textures: List[TextureId]
    # How many morph targets each glTF mesh's primitives carry.
    var morph_counts: List[Int]
    # Each primitive's mode, mesh by mesh, as `model.geometries` lists them.
    var primitive_modes: List[Int]
    # Per glTF node, the indices in `scene.meshes` of the meshes drawn at
    # it, which a `weights` channel drives.
    var node_meshes: List[List[Int]]
    # Per glTF node, the indices in `scene.skinned_meshes` of the skinned
    # meshes drawn at it, which a `weights` channel drives too.
    var node_skins: List[List[Int]]
    # Each skinned node waiting for every joint to be placed: its glTF
    # index and the scene node it became.
    var skinned_nodes: List[Int]
    var skinned_ids: List[NodeId]
    # The node names given out, in the order the scene's walk reaches the
    # nodes, as three.js's `loadNode` gives them out.
    var node_names_used: UniqueNames

    def __init__(
        out self,
        var document: JsonDocument,
        bin: List[UInt8],
        directory: String,
    ):
        self.document = document^
        self.bin = bin.copy()
        self.directory = directory
        self.buffers = List[List[UInt8]]()
        self.placeholders = List[Bool]()
        self.decoded_views = List[Int]()
        self.has_variants = False
        self.model = GltfModel()
        self.default_material = MaterialId(0)
        self.has_default_material = False
        self.tinted_materials = List[MaterialId]()
        self.has_tinted = List[Bool]()
        self.texture_images = List[Int]()
        self.texture_keys = List[Int]()
        self.texture_samplers = List[GltfSampler]()
        self.alpha_textures = List[TextureId]()
        self.morph_counts = List[Int]()
        self.primitive_modes = List[Int]()
        self.node_meshes = List[List[Int]]()
        self.node_skins = List[List[Int]]()
        self.skinned_nodes = List[Int]()
        self.skinned_ids = List[NodeId]()
        self.node_names_used = UniqueNames()

    def list(self, key: String) raises -> Int:
        """Return the root's array under `key`, or `NO_NODE`."""
        var found = self.document.get(self.document.root(), key)
        if found != NO_NODE and self.document.kind(found) != ARRAY:
            raise Error("glTF: " + key + " must be an array")
        return found

    def count(self, key: String) raises -> Int:
        """Return how many entries the root's array under `key` has."""
        var found = self.list(key)
        if found == NO_NODE:
            return 0
        return self.document.length(found)

    def entry(self, key: String, index: Int) raises -> Int:
        """Return one object of the root's array under `key`."""
        var found = self.list(key)
        if (
            found == NO_NODE
            or index < 0
            or index >= self.document.length(found)
        ):
            raise Error("glTF: no " + key + " entry at index " + String(index))
        var node = self.document.at(found, index)
        if self.document.kind(node) != OBJECT:
            raise Error("glTF: a " + key + " entry must be an object")
        return node

    def integer(self, node: Int, key: String, default: Int) raises -> Int:
        """Return an object's whole number under `key`, or `default`."""
        return self.document.optional_integer(node, key, default)

    def required_integer(self, node: Int, key: String) raises -> Int:
        """Return an object's whole number under `key`, which must be there."""
        var found = self.document.get(node, key)
        if found == NO_NODE:
            raise Error("glTF: " + key + " is required")
        return self.document.integer(found)

    def number(
        self, node: Int, key: String, default: Float32
    ) raises -> Float32:
        """Return an object's number under `key`, or `default`."""
        return self.document.optional_finite(node, key, default, "glTF")

    def required_number(self, node: Int, key: String) raises -> Float32:
        """Return an object's number under `key`, which must be there."""
        if not self.document.has(node, key):
            raise Error("glTF: " + key + " is required")
        return self.number(node, key, 0)

    def number_list(self, node: Int, key: String) raises -> List[Float32]:
        """Return an object's array of numbers under `key`, of any length,
        or an empty list when the key is absent."""
        var found = self.document.get(node, key)
        var out = List[Float32]()
        if found == NO_NODE:
            return out^
        if self.document.kind(found) != ARRAY:
            raise Error("glTF: " + key + " must be an array of numbers")
        for index in range(self.document.length(found)):
            var value = Float32(
                self.document.number(self.document.at(found, index))
            )
            if not isfinite(value):
                raise Error("glTF: " + key + " must be finite")
            out.append(value)
        return out^

    def object_at(self, array: Int, index: Int) raises -> Int:
        """Return one entry of an array, which must be an object."""
        var node = self.document.at(array, index)
        if self.document.kind(node) != OBJECT:
            raise Error("glTF: an entry that must be an object is not")
        return node

    def array_of(self, node: Int, key: String) raises -> Int:
        """Return an object's array under `key`, which must be there."""
        var found = self.document.get(node, key)
        if found == NO_NODE or self.document.kind(found) != ARRAY:
            raise Error("glTF: " + key + " must be an array")
        return found

    def text(self, node: Int, key: String) raises -> String:
        """Return an object's string under `key`, or empty."""
        return self.document.optional_string(node, key, String())

    def extras(self, node: Int) raises -> UserData:
        """Return an object's `extras` as user data, three.js's
        `assignExtrasToUserData`: empty when there are none, and when they
        are not an object, which three.js ignores."""
        var found = self.document.get(node, "extras")
        if not self.document.has_kind(found, OBJECT):
            return UserData()
        return user_data_of(self.document, found)

    def is_joint(self, index: Int) raises -> Bool:
        """Return True if a skin names a node as a joint, which three.js's
        `GLTFLoader` makes a `Bone` rather than the node's mesh."""
        for skin in range(self.count("skins")):
            var joints = self.array_of(self.entry("skins", skin), "joints")
            for slot in range(self.document.length(joints)):
                if self.document.integer(self.document.at(joints, slot)) == (
                    index
                ):
                    return True
        return False

    def flag(self, node: Int, key: String) raises -> Bool:
        """Return an object's boolean under `key`, or False."""
        return self.document.optional_boolean(node, key, False)

    def extension(self, node: Int, name: String) raises -> Int:
        """Return the object an extension keeps under an object's
        `extensions`, or `NO_NODE` when it keeps none there."""
        var all = self.document.optional_kind(
            node, "extensions", OBJECT, "glTF: extensions must be an object"
        )
        if all == NO_NODE:
            return NO_NODE
        var found = self.document.get(all, name)
        if found != NO_NODE and self.document.kind(found) != OBJECT:
            raise Error("glTF: " + name + " must be an object")
        return found

    def numbers(
        self, node: Int, key: String, count: Int
    ) raises -> List[Float32]:
        """Return an object's array of `count` numbers under `key`, or an
        empty list when the key is absent."""
        var found = self.document.get(node, key)
        var out = List[Float32]()
        if found == NO_NODE:
            return out^
        if (
            self.document.kind(found) != ARRAY
            or self.document.length(found) != count
        ):
            raise Error(
                "glTF: " + key + " must hold " + String(count) + " numbers"
            )
        for index in range(count):  # pragma: no branch
            var value = Float32(
                self.document.number(self.document.at(found, index))
            )
            if not isfinite(value):
                raise Error("glTF: " + key + " must be finite")
            out.append(value)
        return out^

    # --- buffers and accessors ----------------------------------------------

    def read_buffers(mut self) raises:
        """Read every buffer's bytes: the binary chunk for the first without
        a URI, the URI otherwise."""
        for index in range(self.count("buffers")):
            var buffer = self.entry("buffers", index)
            var length = self.required_integer(buffer, "byteLength")
            if length < 0:
                raise Error("glTF: buffer byteLength must not be negative")
            if length > MAX_GLTF_BUFFER_BYTES:
                raise Error("glTF: buffer byteLength exceeds the buffer limit")
            var uri = self.text(buffer, "uri")
            var meshopt = self.extension(buffer, MESHOPT_COMPRESSION)
            var fallback = meshopt != NO_NODE and self.flag(meshopt, "fallback")
            var bytes = List[UInt8]()
            var placeholder = False
            if fallback or (uri == "" and (index != 0 or len(self.bin) == 0)):
                # three.js loads a buffer only when a view reads it, and a
                # compressed view reads its compressed buffer instead.
                placeholder = True
            elif uri == "":
                bytes = self.bin.copy()
            else:
                bytes = _uri_bytes(uri, self.directory)
            if not placeholder:
                if len(bytes) < length:
                    raise Error("glTF: a buffer is shorter than its byteLength")
                if len(bytes) > length:
                    bytes = copy_bytes(bytes, 0, length)
            self.buffers.append(bytes^)
            self.placeholders.append(placeholder)
        self.decode_views()

    def decode_views(mut self) raises:
        """Decode every buffer view that `EXT_meshopt_compression`
        compresses into a buffer of its own, as three.js's
        `GLTFMeshoptCompression.loadBufferView` does with the decoder set.
        """
        for index in range(self.count("bufferViews")):
            var view = self.entry("bufferViews", index)
            var found = self.extension(view, MESHOPT_COMPRESSION)
            if found == NO_NODE:
                self.decoded_views.append(-1)
                continue
            var buffer = self.required_integer(found, "buffer")
            if (
                buffer < 0
                or buffer >= len(self.buffers)
                or self.placeholders[buffer]
            ):
                raise Error(
                    "glTF: a compressed buffer view names a buffer that is"
                    " not there"
                )
            var offset = self.integer(found, "byteOffset", 0)
            var length = self.required_integer(found, "byteLength")
            var stride = self.required_integer(found, "byteStride")
            var count = self.required_integer(found, "count")
            if (
                offset < 0
                or length < 0
                or offset > len(self.buffers[buffer])
                or length > len(self.buffers[buffer]) - offset
            ):
                raise Error(
                    "glTF: a compressed buffer view runs past its buffer"
                )
            if self.required_integer(view, "byteLength") != count * stride:
                raise Error(
                    "glTF: a compressed buffer view's byteLength must be its"
                    " count times its byteStride"
                )
            if self.integer(view, "byteStride", stride) != stride:
                raise Error(
                    "glTF: a compressed buffer view's byteStride must match"
                    " the extension's"
                )
            var mode = meshopt_mode(self.text(found, "mode"))
            var filter = FILTER_NONE
            if self.document.has(found, "filter"):
                filter = meshopt_filter(self.text(found, "filter"))
            var source = copy_bytes(self.buffers[buffer], offset, length)
            var decoded = decode_gltf_buffer(
                count, stride, source, mode, filter
            )
            self.decoded_views.append(len(self.buffers))
            self.buffers.append(decoded^)
            self.placeholders.append(False)

    def view_bytes(self, index: Int) raises -> Tuple[Int, Int, Int, Int]:
        """Return a buffer view's buffer, byte offset, byte length and byte
        stride, checked against the buffer."""
        var view = self.entry("bufferViews", index)
        var length = self.required_integer(view, "byteLength")
        var stride = self.integer(view, "byteStride", 0)
        if self.decoded_views[index] >= 0:
            # Checked against the decoded bytes when they were decoded.
            return (self.decoded_views[index], 0, length, stride)
        var buffer = self.required_integer(view, "buffer")
        require_index_in_count(
            buffer,
            len(self.buffers),
            "glTF: a buffer view names a buffer that is not there",
        )
        if self.placeholders[buffer]:
            raise Error(
                "glTF: only the first buffer of a .glb can have no URI, and"
                " only a compressed buffer view can name a fallback buffer"
            )
        var offset = self.integer(view, "byteOffset", 0)
        check_buffer_range(len(self.buffers[buffer]), offset, length)
        return (buffer, offset, length, stride)

    def accessor_floats(
        mut self, index: Int, raw: Bool = False
    ) raises -> Tuple[List[Float32], Int]:
        """Return decoded accessor values, normalized unless raw is set."""
        return self._accessor_values[DType.float32](index, raw)

    def _accessor_values[
        dtype: DType
    ](mut self, index: Int, raw: Bool = False) raises -> Tuple[
        List[SIMD[dtype, 1]], Int
    ]:
        """Return an accessor's numbers as floats, normalized when it says
        so and `raw` is not set, and how many make one element, with its
        sparse values put in place."""
        var accessor = self.entry("accessors", index)
        var component = self.required_integer(accessor, "componentType")
        var count = self.required_integer(accessor, "count")
        var kind = self.text(accessor, "type")
        var size = _component_size(component)
        var layout = AccessorLayout(kind, size)
        var width = layout.width
        var offsets = layout.offsets()
        var element_size = layout.element_size
        var alignment = layout.alignment
        var normalized = self.flag(accessor, "normalized") and not raw
        var out = List[SIMD[dtype, 1]]()
        var view_index = self.integer(accessor, "bufferView", -1)
        var offset = self.integer(accessor, "byteOffset", 0)
        layout.check(count, offset)
        if view_index < -1 or (view_index == -1 and offset != 0):
            raise Error(
                "glTF: an accessor without a buffer view cannot have a"
                " byteOffset"
            )
        if view_index < 0:
            # No view: every number is zero, as the specification has it.
            for _ in range(count * width):
                out.append(0)
        else:
            var view = self.view_bytes(view_index)
            var span = layout.span(
                count,
                offset,
                view[1],
                view[2],
                view[3],
                self.document.has(
                    self.entry("bufferViews", view_index), "byteStride"
                ),
            )
            var start = span[0]
            var stride = span[1]
            ref bytes = self.buffers[view[0]]
            for element in range(count):
                var at = start + element * stride
                for lane in range(width):  # pragma: no branch
                    out.append(
                        _read_component[dtype](
                            bytes, at + offsets[lane], component, normalized
                        )
                    )
        var sparse = self.document.get(accessor, "sparse")
        if sparse != NO_NODE:
            self.apply_sparse(
                sparse,
                out,
                count,
                width,
                component,
                normalized,
                offsets,
                element_size,
                alignment,
            )
        return (out^, width)

    def sparse_view(
        self, part: Int, length: Int, alignment: Int = 1
    ) raises -> Tuple[Int, Int]:
        """Return the buffer and the first byte of a sparse accessor's
        `indices` or `values`, checked to hold `length` bytes."""
        var view_index = self.required_integer(part, "bufferView")
        var view = self.view_bytes(view_index)
        var offset = self.integer(part, "byteOffset", 0)
        if (
            length < 0
            or offset < 0
            or offset > view[2]
            or length > view[2] - offset
        ):
            raise Error("glTF: a sparse accessor runs past its buffer view")
        if view[3] != 0 or (view[1] + offset) % alignment != 0:
            raise Error("glTF: a sparse accessor must be packed and aligned")
        return (view[0], view[1] + offset)

    def apply_sparse[
        dtype: DType
    ](
        self,
        sparse: Int,
        mut out: List[SIMD[dtype, 1]],
        count: Int,
        width: Int,
        component: Int,
        normalized: Bool,
        offsets: List[Int],
        element_size: Int,
        alignment: Int,
    ) raises:
        """Put a sparse accessor's values over the elements its indices
        name, as three.js's `GLTFLoader` does."""
        if self.document.kind(sparse) != OBJECT:
            raise Error("glTF: sparse must be an object")
        var changed = self.required_integer(sparse, "count")
        if changed < 1 or changed > count:
            raise Error(
                "glTF: a sparse count must be at least one and at most the"
                " accessor's"
            )
        var indices = self.document.get(sparse, "indices")
        var values = self.document.get(sparse, "values")
        if (
            indices == NO_NODE
            or values == NO_NODE
            or self.document.kind(indices) != OBJECT
            or self.document.kind(values) != OBJECT
        ):
            raise Error("glTF: sparse needs indices and values objects")
        var index_type = self.required_integer(indices, "componentType")
        require_sparse_indices(index_type)
        var index_size = _component_size(index_type)
        var found = self.sparse_view(indices, changed * index_size, index_size)
        var occupied_size = offsets[width - 1] + _component_size(component)
        var what = self.sparse_view(
            values, (changed - 1) * element_size + occupied_size, alignment
        )
        ref index_bytes = self.buffers[found[0]]
        ref value_bytes = self.buffers[what[0]]
        var last = -1
        for slot in range(changed):  # pragma: no branch
            var element = Int(
                _read_component[DType.int64](
                    index_bytes,
                    found[1] + slot * index_size,
                    index_type,
                    False,
                )
            )
            # The specification has them strictly rising, which also keeps
            # each one inside the accessor once the last is.
            require_rising_sparse_index(element, last, count)
            last = element
            for lane in range(width):  # pragma: no branch
                out[element * width + lane] = _read_component[dtype](
                    value_bytes,
                    what[1] + slot * element_size + offsets[lane],
                    component,
                    normalized,
                )

    def component_of(self, index: Int) raises -> Int:
        """Return an accessor's component type."""
        return self.required_integer(
            self.entry("accessors", index), "componentType"
        )

    def accessor_indices(mut self, index: Int) raises -> List[Int]:
        """Return an accessor's numbers as whole indices."""
        var accessor = self.entry("accessors", index)
        var component = self.required_integer(accessor, "componentType")
        if (
            component != COMPONENT_UNSIGNED_BYTE
            and component != COMPONENT_UNSIGNED_SHORT
            and component != COMPONENT_UNSIGNED_INT
        ):
            raise Error("glTF: indices must be unsigned integers")
        if self.text(accessor, "type") != "SCALAR":
            raise Error("glTF: indices must be scalars")
        var floats = self._accessor_values[DType.int64](index, True)
        var out = List[Int]()
        for at in range(len(floats[0])):
            out.append(Int(floats[0][at]))
        return out^

    # --- images and textures ------------------------------------------------

    def read_textures(mut self) raises:
        """Resolve each texture's image and sampler, reading nothing yet."""
        for index in range(self.count("textures")):
            var texture = self.entry("textures", index)
            var image = self.image_of(texture)
            if image < 0 or image >= self.count("images"):
                raise Error("glTF: a texture names an image that is not there")
            # glTF's defaults, three.js's `GLTFLoader` reads them: repeat
            # both ways, linear, and trilinear down a chain.
            var sampling = GltfSampler()
            var sampler_index = self.integer(texture, "sampler", -1)
            if sampler_index >= 0:
                var sampler = self.entry("samplers", sampler_index)
                sampling.wrap_s = _wrap_of(
                    self.integer(sampler, "wrapS", WRAP_REPEAT)
                )
                sampling.wrap_t = _wrap_of(
                    self.integer(sampler, "wrapT", WRAP_REPEAT)
                )
                sampling.mag_filter = filter_of_gl(
                    self.integer(sampler, "magFilter", FILTER_LINEAR)
                )
                if not sampling.mag_filter.magnifies():
                    raise Error("glTF: a magFilter must be NEAREST or LINEAR")
                sampling.min_filter = filter_of_gl(
                    self.integer(
                        sampler, "minFilter", FILTER_LINEAR_MIPMAP_LINEAR
                    )
                )
            self.texture_images.append(image)
            self.texture_samplers.append(sampling)
            # A texture with no sampler has the index -1.
            self.texture_keys.append(
                image * (self.count("samplers") + 1) + sampler_index + 1
            )
            self.alpha_textures.append(NO_TEXTURE)
            self.model.color_textures.append(NO_TEXTURE)
            self.model.data_textures.append(NO_TEXTURE)

    def predecode(mut self, mut assets: Assets, workers: Int) raises:
        """Decode and mipmap each texture a material's core slots read, in
        the color space the slot reads it in, `workers` at a time, and
        record each as `texture` would, so the materials find it built.
        """
        var textures = List[Int]()
        var spaces = List[ColorSpace]()
        for material in range(self.count("materials")):
            var node = self.entry("materials", material)
            var slots = List[Tuple[Int, String, ColorSpace]]()
            var pbr = self.document.get(node, "pbrMetallicRoughness")
            if pbr != NO_NODE:
                slots.append((pbr, "baseColorTexture", SRGB))
                slots.append((pbr, "metallicRoughnessTexture", LINEAR))
            slots.append((node, "emissiveTexture", SRGB))
            slots.append((node, "normalTexture", LINEAR))
            slots.append((node, "occlusionTexture", LINEAR))
            # Three slots at least, appended above.
            for slot in slots:  # pragma: no branch
                var index = self.texture_reference(slot[0], slot[1])
                if index < 0 or index >= len(self.texture_images):
                    continue
                # A texture of the same image and sampler is decoded
                # once: `texture` copies the one that is built.
                var fresh = True
                for k in range(len(textures)):
                    if (
                        self.texture_keys[textures[k]]
                        == self.texture_keys[index]
                        and spaces[k] == slot[2]
                    ):
                        fresh = False
                if fresh:
                    textures.append(index)
                    spaces.append(slot[2])
        var decoded = self.decode_jobs(textures, spaces, workers)
        # The shared queue has joined and checked every job. Publish
        # move-owned results in the same first-use order as the inputs.
        decoded.reverse()
        for index in range(len(textures)):
            var texture = decoded.pop()
            var sampling = self.texture_samplers[textures[index]]
            texture.wrap_t = sampling.wrap_t
            texture.min_filter = sampling.min_filter
            texture.flip_y = False
            var id = assets.textures.add(texture^)
            if spaces[index] == SRGB:
                self.model.color_textures[textures[index]] = id
            else:
                self.model.data_textures[textures[index]] = id

    def decode_jobs(
        self, textures: List[Int], spaces: List[ColorSpace], workers: Int
    ) raises -> List[Texture]:
        """Borrow immutable source owners for the complete queue call."""
        var source = _GltfDecodeSource(
            Pointer(to=self),
            textures.unsafe_ptr(),
            spaces.unsafe_ptr(),
        )
        return decode_textures(source, len(textures), workers)

    def image_of(self, texture: Int) raises -> Int:
        """Return the image a texture reads: its `KHR_texture_basisu`
        source when it has one, as three.js's plugin reads it first, and
        its `EXT_texture_webp` source next, and its own `source`
        otherwise, in the order three.js's plugins are registered."""
        var basis = self.extension(texture, TEXTURE_BASISU)
        if basis != NO_NODE:
            return self.required_integer(basis, "source")
        var webp = self.extension(texture, TEXTURE_WEBP)
        if webp != NO_NODE:
            return self.required_integer(webp, "source")
        if self.document.has(texture, "source"):
            return self.required_integer(texture, "source")
        raise Error("glTF: source is required")

    def image_bytes(self, index: Int) raises -> List[UInt8]:
        """Return an image's file bytes, from its URI or its buffer view."""
        var image = self.entry("images", index)
        var uri = self.text(image, "uri")
        if uri != "":
            return _uri_bytes(uri, self.directory)
        var view_index = self.integer(image, "bufferView", -1)
        require_non_negative(
            view_index, "glTF: an image needs a uri or a bufferView"
        )
        var view = self.view_bytes(view_index)
        return copy_bytes(self.buffers[view[0]], view[1], view[2])

    def texture(
        mut self,
        index: Int,
        space: ColorSpace,
        mut assets: Assets,
        keep_alpha: Bool = False,
    ) raises -> TextureId:
        """Return a glTF texture as read in one color space, decoding its
        image the first time that space asks for it. `keep_alpha` reads a
        linear texture's alpha as a number, as a sheen roughness texture
        holds one, rather than ignoring it."""
        # Never negative: `texture_reference` refused that already.
        if index >= len(self.texture_images):
            raise Error("glTF: a material names a texture that is not there")
        if keep_alpha and self.alpha_textures[index] != NO_TEXTURE:
            return self.alpha_textures[index]
        if (
            not keep_alpha
            and space == SRGB
            and self.model.color_textures[index] != NO_TEXTURE
        ):
            return self.model.color_textures[index]
        if (
            not keep_alpha
            and space == LINEAR
            and self.model.data_textures[index] != NO_TEXTURE
        ):
            return self.model.data_textures[index]
        var id = self.twin(index, space, keep_alpha)
        if id != NO_TEXTURE:
            # The same image, read the same way, is built already. A copy
            # of it is this texture: the image is not decoded again.
            id = assets.textures.add(Texture(copy=assets.textures.get(id)))
        else:
            var bytes = self.image_bytes(self.texture_images[index])
            # A linear texture holds numbers -- metalness and roughness, a
            # normal, occlusion -- and its alpha is not coverage: the
            # renderer refuses a data map that reads alpha as coverage, so
            # one built with the default could not be drawn.
            ref sampling = self.texture_samplers[index]
            var alpha = (
                IGNORED if space == LINEAR and not keep_alpha else COVERAGE
            )
            var built: Texture
            if is_ktx2(bytes):
                built = ktx2_texture(bytes, sampling, space, alpha)
            else:
                built = texture_from(
                    decode_image(bytes),
                    sampling.wrap_s,
                    sampling.mag_filter,
                    space,
                    sampling.min_filter.is_mipmap(),
                    alpha=alpha,
                )
            built.wrap_t = sampling.wrap_t
            built.min_filter = sampling.min_filter
            # glTF's `v` runs down from the top, as the image's rows do:
            # three.js reads it with `flipY = false`, and so does this.
            built.flip_y = False
            id = assets.textures.add(built^)
        if keep_alpha:
            self.alpha_textures[index] = id
        elif space == SRGB:
            self.model.color_textures[index] = id
        else:
            self.model.data_textures[index] = id
        return id

    def twin(
        self, index: Int, space: ColorSpace, keep_alpha: Bool
    ) -> TextureId:
        """Return a texture that is built from the same image, with the
        same sampler, read the same way, or `NO_TEXTURE`.

        A file can name one image in several textures. kira.glb, which
        three.js ships, names an image of 4096 by 4096 pixels in 24 of
        them. three.js decodes the image once and each texture shares it.
        Here each texture holds its own pixels, so each other texture is
        a copy of the first one built.

        Args:
            index: The glTF texture.
            space: The color space it is read in.
            keep_alpha: Whether its alpha is read as a number.

        Returns:
            The texture another glTF texture built, or `NO_TEXTURE`.
        """
        for other in range(len(self.texture_keys)):  # pragma: no branch
            if self.texture_keys[other] != self.texture_keys[index]:
                continue
            var built = self.model.data_textures[other]
            if keep_alpha:
                built = self.alpha_textures[other]
            elif space == SRGB:
                built = self.model.color_textures[other]
            if built != NO_TEXTURE:
                return built
        return NO_TEXTURE

    def texture_set(self, found: Int) raises -> Int:
        """Return the set of texture coordinates a texture reference reads:
        its `texCoord`, or its `KHR_texture_transform`'s when that names
        one, as three.js lets the transform's win.

        Args:
            found: The texture reference object.

        Returns:
            The set: zero for `TEXCOORD_0`, one for `TEXCOORD_1`.

        Raises:
            Error: If a `texCoord` is not a whole number.
        """
        var set = self.integer(found, "texCoord", 0)
        var transform = self.extension(found, TEXTURE_TRANSFORM)
        if transform != NO_NODE:
            set = self.integer(transform, "texCoord", set)
        return set

    def texture_reference(self, material: Int, key: String) raises -> Int:
        """Return the texture index a material's `key` object names, or -1.

        The texture coordinates it reads must be the first set or the
        second, `uv` or `uv1`: a geometry here has no third. See
        `texture_set`.
        """
        var found = self.document.get(material, key)
        if found == NO_NODE:
            return -1
        if self.document.kind(found) != OBJECT:
            raise Error("glTF: " + key + " must be an object")
        var set = self.texture_set(found)
        require_closed_count(
            set,
            0,
            1,
            (
                "glTF: a texture reads only the first two sets of texture"
                " coordinates"
            ),
        )
        var index = self.required_integer(found, "index")
        require_non_negative(
            index, "glTF: a texture index must not be negative"
        )
        return index

    def map_of(
        mut self,
        material: Int,
        key: String,
        space: ColorSpace,
        mut assets: Assets,
        keep_alpha: Bool = False,
    ) raises -> TextureId:
        """Return the texture a material's `key` object names, read in one
        color space, or `NO_TEXTURE`. `keep_alpha` is `texture`'s.

        A `KHR_texture_transform` that moves, turns or scales it makes a
        copy of the texture, as three.js's `GLTFTextureTransformExtension`
        clones it. The copy's transform is the file's, as three.js's
        `offset`, `repeat` and `rotation`: every glTF texture has
        `flip_y` off, so glTF's coordinates need no flip. A reference that
        reads the second set of coordinates makes a copy whose `channel`
        is `UV_CHANNEL_1`, as three.js's `assignTexture` clones one. Each
        map keeps its own transform and channel, as in three.js.
        """
        var index = self.texture_reference(material, key)
        if index < 0:
            return NO_TEXTURE
        var id = self.texture(index, space, assets, keep_alpha)
        var found = self.document.get(material, key)
        if self.texture_set(found) == 1:
            var second = Texture(copy=assets.textures.get(id))
            second.channel = UV_CHANNEL_1
            id = assets.textures.add(second^)
        var transform = self.extension(found, TEXTURE_TRANSFORM)
        if transform == NO_NODE:
            return id
        var offset = self.numbers(transform, "offset", 2)
        var scale = self.numbers(transform, "scale", 2)
        var turned = self.document.has(transform, "rotation")
        if len(offset) == 0 and len(scale) == 0 and not turned:
            # Only a `texCoord`, which the channel above settled.
            return id
        if len(offset) == 0:
            offset = [0, 0]
        if len(scale) == 0:
            scale = [1, 1]
        var moved = Texture(copy=assets.textures.get(id))
        moved.offset = Vector2(offset[0], offset[1])
        moved.repeat = Vector2(scale[0], scale[1])
        moved.rotation = Angle(self.number(transform, "rotation", 0), RADIAN)
        return assets.textures.add(moved^)

    def data_map_of(
        mut self, owner: Int, key: String, mut assets: Assets
    ) raises -> TextureId:
        """Return the texture an object's `key` names, read as data: linear,
        and with its alpha ignored, as the renderer reads a map that holds
        numbers. Or `NO_TEXTURE` when there is none.

        Args:
            owner: The object that holds the texture reference.
            key: The reference's name.
            assets: Where the texture is added.

        Returns:
            The texture's id.

        Raises:
            Error: Everything `map_of` raises.
        """
        var id = self.map_of(owner, key, LINEAR, assets)
        if id == NO_TEXTURE:
            return id
        return assets.textures.add(assets.textures.get(id).ignoring_alpha())

    def occlusion_of(
        mut self, material: Int, mut assets: Assets
    ) raises -> Tuple[TextureId, Float32]:
        """Return a material's `occlusionTexture` as an ao map and its
        intensity, as three.js's `GLTFLoader` reads it: the texture as
        data and `strength` as `aoMapIntensity`. Its channel is what
        `map_of` gives every map.

        Args:
            material: The glTF material object.
            assets: Where the texture is added.

        Returns:
            The texture's id and the intensity: `NO_TEXTURE` and one for
            a material with no occlusion texture.

        Raises:
            Error: Everything `map_of` raises.
        """
        var id = self.map_of(material, "occlusionTexture", LINEAR, assets)
        if id == NO_TEXTURE:
            return (id, Float32(1))
        var found = self.document.get(material, "occlusionTexture")
        return (id, self.number(found, "strength", 1))

    # --- materials ----------------------------------------------------------

    def read_materials(mut self, mut assets: Assets) raises:
        """Build a material per glTF material, of the kind three.js's
        `GLTFLoader` picks: `BASIC` for one that is unlit, `PHYSICAL` for
        one with an index of refraction, a specular or a clear coat, and
        `STANDARD` for the rest."""
        for index in range(self.count("materials")):
            var material = self.entry("materials", index)
            var color = Color(255, 255, 255)
            var opacity = Float32(1)
            var map = NO_TEXTURE
            var pbr = self.document.get(material, "pbrMetallicRoughness")
            if pbr != NO_NODE:
                var factor = self.numbers(pbr, "baseColorFactor", 4)
                if len(factor) == 4:
                    color = FloatColor(
                        factor[0], factor[1], factor[2], 1
                    ).encode()
                    opacity = factor[3]
                map = self.map_of(pbr, "baseColorTexture", SRGB, assets)
            var side = FRONT_SIDE
            if self.flag(material, "doubleSided"):
                side = DOUBLE_SIDE
            var mode = self.text(material, "alphaMode")
            var transparent = mode == "BLEND"
            var built: Material
            if self.extension(material, MATERIALS_UNLIT) != NO_NODE:
                # three.js's `MeshBasicMaterial`: the base color alone,
                # with no emissive, normal or metallic-roughness term and
                # no other material extension read.
                built = Material(
                    color,
                    map=map,
                    side=side,
                    opacity=opacity,
                    transparent=transparent,
                    kind=BASIC,
                )
            else:
                built = self.lit_material(
                    material,
                    pbr,
                    color,
                    map,
                    side,
                    opacity,
                    transparent,
                    assets,
                )
            if mode == "MASK":
                built.alpha_test = self.number(
                    material, "alphaCutoff", DEFAULT_ALPHA_CUTOFF
                )
            elif mode != "" and mode != "OPAQUE" and mode != "BLEND":
                raise Error("glTF: alphaMode must be OPAQUE, MASK or BLEND")
            # three.js's `loadMaterial` sets `depthWrite = false` for BLEND.
            built.depth_write = not transparent
            self.model.materials.append(assets.materials.add(built))
            self.model.material_extras.append(self.extras(material))
            self.tinted_materials.append(MaterialId(0))
            self.has_tinted.append(False)

    def lit_material(
        mut self,
        material: Int,
        pbr: Int,
        color: Color,
        map: TextureId,
        side: Side,
        opacity: Float32,
        transparent: Bool,
        mut assets: Assets,
    ) raises -> Material:
        """Build a material that is not unlit: `STANDARD`, or `PHYSICAL`
        when `KHR_materials_ior`, `KHR_materials_specular`,
        `KHR_materials_clearcoat`, `KHR_materials_transmission`,
        `KHR_materials_volume`, `KHR_materials_dispersion`,
        `KHR_materials_sheen`, `KHR_materials_iridescence`,
        `KHR_materials_diffuse_roughness` or `KHR_materials_anisotropy` is
        on it, with the emissive scaled by
        `KHR_materials_emissive_strength` and the occlusion texture read as
        its ao map; see `occlusion_of`.

        The volume is three.js's reading of it: a thickness of zero and an
        infinite attenuation distance unless the file says otherwise, and
        an attenuation distance of zero read as infinite, as three.js's
        `|| Infinity` reads it."""
        var roughness = Float32(1)
        var metalness = Float32(1)
        var roughness_map = NO_TEXTURE
        if pbr != NO_NODE:
            roughness = self.number(pbr, "roughnessFactor", 1)
            metalness = self.number(pbr, "metallicFactor", 1)
            roughness_map = self.map_of(
                pbr, "metallicRoughnessTexture", LINEAR, assets
            )
        var normal_map = self.map_of(material, "normalTexture", LINEAR, assets)
        var normal_scale = Vector2(1, 1)
        if normal_map != NO_TEXTURE:
            # three.js's `assignFinalMaterial` flips y with no tangents.
            var scale = self.number(
                self.document.get(material, "normalTexture"), "scale", 1
            )
            normal_scale = Vector2(scale, -scale)
        var occlusion = self.occlusion_of(material, assets)
        var emissive = Color(0, 0, 0)
        var glow = self.numbers(material, "emissiveFactor", 3)
        if len(glow) == 3:
            emissive = FloatColor(glow[0], glow[1], glow[2], 1).encode()
        var emissive_map = self.map_of(
            material, "emissiveTexture", SRGB, assets
        )
        var strength = Float32(1)
        var bright = self.extension(material, EMISSIVE_STRENGTH)
        if bright != NO_NODE:
            strength = self.number(bright, "emissiveStrength", 1)
        var kind = STANDARD
        # three.js's `GLTFMaterialsBumpExtension`: a physical material with
        # a height map read as data. three.js draws the normal map of a
        # material that has both and ignores the bump map, and a material
        # here holds one or the other; a bump factor with no map draws
        # nothing.
        var bump_map = NO_TEXTURE
        var bump_scale = Float32(1)
        var bump = self.extension(material, MATERIALS_BUMP)
        if bump != NO_NODE:
            kind = PHYSICAL
            if normal_map == NO_TEXTURE:
                bump_map = self.data_map_of(bump, "bumpTexture", assets)
            if bump_map != NO_TEXTURE:
                bump_scale = self.number(bump, "bumpFactor", 1)
        var ior = DEFAULT_IOR
        var refraction = self.extension(material, MATERIALS_IOR)
        if refraction != NO_NODE:
            kind = PHYSICAL
            ior = self.number(refraction, "ior", DEFAULT_IOR)
        var specular_color = Color(255, 255, 255)
        var specular_intensity = Float32(1)
        var specular_intensity_map = NO_TEXTURE
        var specular_color_map = NO_TEXTURE
        var specular = self.extension(material, MATERIALS_SPECULAR)
        if specular != NO_NODE:
            kind = PHYSICAL
            specular_intensity = self.number(specular, "specularFactor", 1)
            var tint = self.numbers(specular, "specularColorFactor", 3)
            if len(tint) == 3:
                specular_color = _unit_color(tint, "specularColorFactor")
            # A number held in the alpha, and a color whose alpha means
            # nothing, each read as the renderer reads it, as the sheen's
            # two maps are.
            specular_intensity_map = self.map_of(
                specular, "specularTexture", LINEAR, assets, keep_alpha=True
            )
            specular_color_map = self.map_of(
                specular, "specularColorTexture", SRGB, assets
            )
            if specular_color_map != NO_TEXTURE:
                specular_color_map = assets.textures.add(
                    assets.textures.get(specular_color_map).ignoring_alpha()
                )
        var clearcoat = Float32(0)
        var clearcoat_roughness = Float32(0)
        var clearcoat_map = NO_TEXTURE
        var clearcoat_roughness_map = NO_TEXTURE
        var clearcoat_normal_map = NO_TEXTURE
        var clearcoat_normal_scale = Vector2(1, 1)
        var coat = self.extension(material, MATERIALS_CLEARCOAT)
        if coat != NO_NODE:
            kind = PHYSICAL
            clearcoat = self.number(coat, "clearcoatFactor", 0)
            clearcoat_roughness = self.number(
                coat, "clearcoatRoughnessFactor", 0
            )
            # three.js's `GLTFMaterialsClearcoatExtension`: three maps of
            # data, and the normal texture's `scale` on both axes, with y
            # then flipped as the base normal map's is.
            if clearcoat > 0:
                clearcoat_map = self.data_map_of(
                    coat, "clearcoatTexture", assets
                )
                clearcoat_roughness_map = self.data_map_of(
                    coat, "clearcoatRoughnessTexture", assets
                )
                clearcoat_normal_map = self.data_map_of(
                    coat, "clearcoatNormalTexture", assets
                )
            if clearcoat_normal_map != NO_TEXTURE:
                var scale = self.number(
                    self.document.get(coat, "clearcoatNormalTexture"),
                    "scale",
                    1,
                )
                clearcoat_normal_scale = Vector2(scale, -scale)
        var transmission = Float32(0)
        var transmission_map = NO_TEXTURE
        var through = self.extension(material, MATERIALS_TRANSMISSION)
        if through != NO_NODE:
            kind = PHYSICAL
            transmission = self.number(through, "transmissionFactor", 0)
            transmission_map = self.data_map_of(
                through, "transmissionTexture", assets
            )
        var thickness = Float32(0)
        var thickness_map = NO_TEXTURE
        var attenuation_color = Color(255, 255, 255)
        var attenuation_distance = inf[DType.float32]()
        var volume = self.extension(material, MATERIALS_VOLUME)
        if volume != NO_NODE:
            kind = PHYSICAL
            thickness = self.number(volume, "thicknessFactor", 0)
            thickness_map = self.data_map_of(volume, "thicknessTexture", assets)
            attenuation_distance = self.number(
                volume, "attenuationDistance", inf[DType.float32]()
            )
            if attenuation_distance == 0:
                attenuation_distance = inf[DType.float32]()
            var tint = self.numbers(volume, "attenuationColor", 3)
            if len(tint) == 3:
                attenuation_color = _unit_color(tint, "attenuationColor")
        var dispersion = Float32(0)
        var spread = self.extension(material, MATERIALS_DISPERSION)
        if spread != NO_NODE:
            kind = PHYSICAL
            dispersion = self.number(spread, "dispersion", 0)
        # three.js's `GLTFMaterialsSheenExtension`: a sheen of one, black
        # and smooth unless the file says otherwise.
        var sheen = Float32(0)
        var sheen_color = Color(0, 0, 0)
        var sheen_roughness = Float32(1)
        var sheen_color_map = NO_TEXTURE
        var sheen_roughness_map = NO_TEXTURE
        var cloth = self.extension(material, MATERIALS_SHEEN)
        if cloth != NO_NODE:
            kind = PHYSICAL
            sheen = 1
            sheen_roughness = self.number(cloth, "sheenRoughnessFactor", 0)
            var tint = self.numbers(cloth, "sheenColorFactor", 3)
            if len(tint) == 3:
                sheen_color = _unit_color(tint, "sheenColorFactor")
            # A color whose alpha means nothing, and a number held in the
            # alpha, which the linear textures above ignore: each read as
            # the renderer reads it.
            sheen_color_map = self.map_of(
                cloth, "sheenColorTexture", SRGB, assets
            )
            if sheen_color_map != NO_TEXTURE:
                sheen_color_map = assets.textures.add(
                    assets.textures.get(sheen_color_map).ignoring_alpha()
                )
            sheen_roughness_map = self.map_of(
                cloth, "sheenRoughnessTexture", LINEAR, assets, keep_alpha=True
            )
        # three.js's `GLTFMaterialsIridescenceExtension`.
        var iridescence = Float32(0)
        var iridescence_ior = DEFAULT_IRIDESCENCE_IOR
        var thinnest = DEFAULT_THICKNESS_MINIMUM
        var thickest = DEFAULT_THICKNESS_MAXIMUM
        var iridescence_map = NO_TEXTURE
        var film_thickness_map = NO_TEXTURE
        var film = self.extension(material, MATERIALS_IRIDESCENCE)
        if film != NO_NODE:
            kind = PHYSICAL
            iridescence = self.number(film, "iridescenceFactor", 0)
            iridescence_ior = self.number(
                film, "iridescenceIor", DEFAULT_IRIDESCENCE_IOR
            )
            thinnest = Length(
                self.number(film, "iridescenceThicknessMinimum", 100),
                NANOMETER,
            )
            thickest = Length(
                self.number(film, "iridescenceThicknessMaximum", 400),
                NANOMETER,
            )
            if iridescence > 0:
                iridescence_map = self.data_map_of(
                    film, "iridescenceTexture", assets
                )
                film_thickness_map = self.data_map_of(
                    film, "iridescenceThicknessTexture", assets
                )
        # three.js's `GLTFMaterialsAnisotropyExtension`.
        var anisotropy = Float32(0)
        var anisotropy_rotation = Angle(0.0, RADIAN)
        var anisotropy_map = NO_TEXTURE
        var stretch = self.extension(material, MATERIALS_ANISOTROPY)
        if stretch != NO_NODE:
            kind = PHYSICAL
            anisotropy = self.number(stretch, "anisotropyStrength", 0)
            anisotropy_rotation = Angle(
                self.number(stretch, "anisotropyRotation", 0), RADIAN
            )
            if anisotropy > 0:
                anisotropy_map = self.data_map_of(
                    stretch, "anisotropyTexture", assets
                )
        # three.js's `GLTFMaterialsDiffuseRoughnessExtension`.
        var diffuse_roughness = Float32(0)
        var diffuse_roughness_map = NO_TEXTURE
        var chalk = self.extension(material, MATERIALS_DIFFUSE_ROUGHNESS)
        if chalk != NO_NODE:
            kind = PHYSICAL
            diffuse_roughness = self.number(chalk, "diffuseRoughnessFactor", 0)
            if diffuse_roughness > 0:
                diffuse_roughness_map = self.data_map_of(
                    chalk, "diffuseRoughnessTexture", assets
                )
        return Material(
            color,
            map=map,
            side=side,
            opacity=opacity,
            transparent=transparent,
            kind=kind,
            emissive=emissive,
            emissive_intensity=strength,
            emissive_map=emissive_map,
            roughness=roughness,
            metalness=metalness,
            roughness_map=roughness_map,
            metalness_map=roughness_map,
            normal_map=normal_map,
            normal_scale=normal_scale,
            bump_map=bump_map,
            bump_scale=bump_scale,
            ao_map=occlusion[0],
            ao_map_intensity=occlusion[1],
            ior=ior,
            specular_color=specular_color,
            specular_intensity=specular_intensity,
            clearcoat=clearcoat,
            clearcoat_roughness=clearcoat_roughness,
            transmission=transmission,
            transmission_map=transmission_map,
            thickness=Length(thickness, METER),
            thickness_map=thickness_map,
            attenuation_color=attenuation_color,
            attenuation_distance=Length(attenuation_distance, METER),
            dispersion=dispersion,
            sheen=sheen,
            sheen_color=sheen_color,
            sheen_color_map=sheen_color_map,
            sheen_roughness=sheen_roughness,
            sheen_roughness_map=sheen_roughness_map,
            iridescence=iridescence,
            iridescence_ior=iridescence_ior,
            iridescence_thickness_minimum=thinnest,
            iridescence_thickness_maximum=thickest,
            iridescence_map=iridescence_map,
            iridescence_thickness_map=film_thickness_map,
            anisotropy=anisotropy,
            anisotropy_rotation=anisotropy_rotation,
            anisotropy_map=anisotropy_map,
            specular_intensity_map=specular_intensity_map,
            specular_color_map=specular_color_map,
            clearcoat_map=clearcoat_map,
            clearcoat_roughness_map=clearcoat_roughness_map,
            clearcoat_normal_map=clearcoat_normal_map,
            clearcoat_normal_scale=clearcoat_normal_scale,
            diffuse_roughness=diffuse_roughness,
            diffuse_roughness_map=diffuse_roughness_map,
        )

    def material_for(
        mut self, index: Int, tinted: Bool, mut assets: Assets
    ) raises -> MaterialId:
        """Return the material a primitive draws with: the file's, the
        default when it names none, and a copy with vertex colors on when
        the primitive carries them."""
        if index < 0:
            if not self.has_default_material:
                # glTF's default material, as three.js's
                # `createDefaultMaterial` makes it: fully metallic and rough.
                self.default_material = assets.materials.add(
                    standard_material(
                        Color(255, 255, 255), roughness=1.0, metalness=1.0
                    )
                )
                self.has_default_material = True
            if not tinted:
                return self.default_material
            var plain = assets.materials.get(self.default_material)
            plain.vertex_colors = True
            return assets.materials.add(plain)
        if index >= len(self.model.materials):
            raise Error("glTF: a primitive names a material that is not there")
        if not tinted:
            return self.model.materials[index]
        if not self.has_tinted[index]:
            var copy = assets.materials.get(self.model.materials[index])
            copy.vertex_colors = True
            self.tinted_materials[index] = assets.materials.add(copy)
            self.has_tinted[index] = True
        return self.tinted_materials[index]

    # --- material variants --------------------------------------------------

    def read_variants(mut self) raises:
        """Read `KHR_materials_variants`' variant names, made unique as the
        plugin's `ensureUniqueNames` makes them: a name already taken gets
        ".1", then ".2", until it is free."""
        var found = self.extension(self.document.root(), MATERIALS_VARIANTS)
        if found == NO_NODE:
            return
        self.has_variants = True
        if not self.document.has(found, "variants"):
            return
        var variants = self.array_of(found, "variants")
        for slot in range(self.document.length(variants)):
            var entry = self.object_at(variants, slot)
            if not self.document.has(entry, "name"):
                raise Error("glTF: a material variant needs a name")
            var name = self.text(entry, "name")
            var unique = name
            var suffix = 0
            while unique in self.model.variants:
                suffix += 1
                unique = name + "." + String(suffix)
            self.model.variants.append(unique)

    def note_variants(
        mut self,
        primitive: Int,
        kind: GltfObjectKind,
        index: Int,
        original: MaterialId,
        tinted: Bool,
        mode: Int,
        mut assets: Assets,
    ) raises:
        """Record the material each variant draws a primitive's object
        with, as the plugin's `mappingsArrayToTable` and
        `ensureLoadVariants` do: the mapped material made final as
        three.js's `assignFinalMaterial` makes it, and a later mapping of
        a variant over an earlier one."""
        var found = self.extension(primitive, MATERIALS_VARIANTS)
        if found == NO_NODE or not self.has_variants:
            return
        var materials = List[MaterialId](
            length=len(self.model.variants), fill=original
        )
        var mappings = self.array_of(found, "mappings")
        for slot in range(self.document.length(mappings)):
            var mapping = self.object_at(mappings, slot)
            var material = self.required_integer(mapping, "material")
            var chosen: MaterialId
            if mode == MODE_TRIANGLES:
                chosen = self.material_for(material, tinted, assets)
            else:
                chosen = self.unlit_material(material, tinted, mode, assets)
            var variants = self.array_of(mapping, "variants")
            for at in range(self.document.length(variants)):
                var variant = self.document.integer(
                    self.document.at(variants, at)
                )
                require_index_in_count(
                    variant,
                    len(materials),
                    (
                        "glTF: a mapping names a material variant that is"
                        " not there"
                    ),
                )
                materials[variant] = chosen
        self.model.variant_objects.append(
            GltfVariantObject(kind, index, original, materials^)
        )

    # --- meshes -------------------------------------------------------------

    def read_meshes(mut self, mut assets: Assets) raises:
        """Build one geometry per primitive of every mesh."""
        for index in range(self.count("meshes")):
            var mesh = self.entry("meshes", index)
            var primitives = self.document.get(mesh, "primitives")
            if not self.document.has_kind(primitives, ARRAY):
                raise Error("glTF: a mesh needs a primitives array")
            self.model.first_primitives.append(len(self.model.geometries))
            var count = self.document.length(primitives)
            self.model.primitive_counts.append(count)
            self.model.mesh_extras.append(self.extras(mesh))
            var targets = 0
            var names = self.target_names(mesh)
            for slot in range(count):
                var primitive = self.document.at(primitives, slot)
                var mode = self.integer(primitive, "mode", MODE_TRIANGLES)
                if mode < MODE_POINTS or mode > MODE_TRIANGLES:
                    raise Error(
                        "glTF: a primitive must be points, lines, a line"
                        " loop, a line strip or triangles: strips and fans"
                        " of triangles are not read"
                    )
                var geometry = self.geometry_of(primitive, mode)
                # three.js's `assignExtrasToUserData( geometry,
                # primitiveDef )`.
                geometry.user_data = self.extras(primitive)
                if len(names) > 0:
                    if len(names) != geometry.morph_count():
                        raise Error(
                            "glTF: targetNames must hold one name per morph"
                            " target"
                        )
                    geometry.morph_names = names.copy()
                self.primitive_modes.append(mode)
                if slot == 0:
                    targets = geometry.morph_count()
                elif geometry.morph_count() != targets:
                    raise Error(
                        "glTF: every primitive of a mesh must carry as many"
                        " morph targets"
                    )
                self.model.geometries.append(assets.geometries.add(geometry^))
            self.morph_counts.append(targets)

    def draco_of(mut self, primitive: Int) raises -> Optional[_DracoPrimitive]:
        """Decode a primitive's `KHR_draco_mesh_compression` data, as
        three.js's `GLTFDracoMeshCompressionExtension` does, or return
        None when it has none."""
        var found = self.extension(primitive, DRACO_MESH_COMPRESSION)
        if found == NO_NODE:
            return None
        var view = self.view_bytes(self.required_integer(found, "bufferView"))
        var ids = self.document.get(found, "attributes")
        if not self.document.has_kind(ids, OBJECT):
            raise Error("glTF: KHR_draco_mesh_compression needs attributes")
        var names = List[String]()
        var uids = List[Int]()
        for slot in range(self.document.length(ids)):
            names.append(self.document.key(ids, slot))
            uids.append(self.document.integer(self.document.at(ids, slot)))
        var data = copy_bytes(self.buffers[view[0]], view[1], view[2])
        return _DracoPrimitive(_decode_draco_owned(data^), names^, uids^)

    def attribute_floats(
        mut self,
        name: String,
        accessor: Int,
        draco: Optional[_DracoPrimitive],
        raw: Bool = False,
    ) raises -> Tuple[List[Float32], Int]:
        """Return an attribute's numbers: from the Draco data when the
        primitive's `KHR_draco_mesh_compression` names it, and from its
        accessor otherwise. With `raw` set, an integer is not
        normalized."""
        if Bool(draco):
            ref found = draco.value()
            for slot in range(len(found.names)):
                if found.names[slot] == name:
                    return self.draco_floats(found, slot, accessor, raw)
        return self.accessor_floats(accessor, raw)

    def vertex_attribute(
        mut self,
        name: String,
        accessor: Int,
        draco: Optional[_DracoPrimitive],
    ) raises -> BufferAttribute:
        """Return an attribute as three.js's `GLTFLoader` builds it: in
        the typed array of its accessor's component type, normalized as
        the accessor says. A quantized attribute of `KHR_mesh_quantization`
        keeps its integers, so an exporter writes them back."""
        var component = self.component_of(accessor)
        if component == COMPONENT_FLOAT:
            var floats = self.attribute_floats(name, accessor, draco)
            return BufferAttribute(floats[0].copy(), floats[1])
        # Decode integer storage directly; Float32 cannot hold every UInt32.
        var stored = List[Int]()
        var width = 0
        var compressed = False
        if Bool(draco):
            ref found = draco.value()
            for slot in range(len(found.names)):
                if found.names[slot] == name:
                    var index = found.geometry.unique_attribute(found.ids[slot])
                    require_non_negative(
                        index,
                        "glTF: a Draco attribute id is not in the Draco data",
                    )
                    width = found.geometry.attributes[index].components
                    stored = found.geometry.integer_values(
                        index, _draco_type_of(component)
                    )
                    compressed = True
        if not compressed:
            var raw = self._accessor_values[DType.int64](accessor, True)
            width = raw[1]
            for value in raw[0]:
                stored.append(Int(value))
        # glTF forbids a normalized unsigned int, and one is read as it
        # is, as `_integer_component` reads it.
        var normalized = (
            self.flag(self.entry("accessors", accessor), "normalized")
            and component != COMPONENT_UNSIGNED_INT
        )
        return BufferAttribute(
            stored, width, _component_type_of(component), normalized
        )

    def draco_floats(
        self,
        draco: _DracoPrimitive,
        slot: Int,
        accessor_index: Int,
        raw: Bool = False,
    ) raises -> Tuple[List[Float32], Int]:
        """Return a Draco attribute's values at its accessor's component
        type, as three.js's `DRACOLoader` decodes them, then normalized as
        the accessor says unless `raw` is set. The attribute's own
        components make an element, as they make three.js's item size."""
        var accessor = self.entry("accessors", accessor_index)
        var component = self.required_integer(accessor, "componentType")
        var normalized = self.flag(accessor, "normalized") and not raw
        ref geometry = draco.geometry
        var index = geometry.unique_attribute(draco.ids[slot])
        require_non_negative(
            index, "glTF: a Draco attribute id is not in the Draco data"
        )
        var width = geometry.attributes[index].components
        if component == COMPONENT_FLOAT:
            return (geometry.float32_values(index), width)
        var values = geometry.integer_values(index, _draco_type_of(component))
        var out = List[Float32](capacity=len(values))
        for value in values:
            out.append(_integer_component(value, component, normalized))
        return (out^, width)

    def target_names(self, mesh: Int) raises -> List[String]:
        """Return the morph target names a mesh's `extras` holds in
        `targetNames`, as three.js's `GLTFLoader` reads them into
        `morphTargetDictionary`, or none when it holds no such array."""
        var names = List[String]()
        var extras = self.document.get(mesh, "extras")
        if not self.document.has_kind(extras, OBJECT):
            return names^
        var found = self.document.get(extras, "targetNames")
        if not self.document.has_kind(found, ARRAY):
            return names^
        for slot in range(self.document.length(found)):
            names.append(self.document.string(self.document.at(found, slot)))
        return names^

    def geometry_of(
        mut self, primitive: Int, mode: Int
    ) raises -> BufferGeometry:
        """Build a primitive's geometry. A primitive of points or lines
        with indices is read out in index order, since an index here is a
        triangle index."""
        var attributes = self.document.get(primitive, "attributes")
        if not self.document.has_kind(attributes, OBJECT):
            raise Error("glTF: a primitive needs attributes")
        var geometry = BufferGeometry()
        var position = self.integer(attributes, "POSITION", -1)
        require_non_negative(position, "glTF: a primitive needs a POSITION")
        var draco = self.draco_of(primitive)
        var positions = self.vertex_attribute("POSITION", position, draco)
        if positions.item_size != 3:
            raise Error("glTF: POSITION must be a VEC3")
        var floats = positions.count() * 3
        geometry.set_attribute(String(POSITION), positions^)
        var normal = self.integer(attributes, "NORMAL", -1)
        if normal >= 0:
            var normals = self.vertex_attribute("NORMAL", normal, draco)
            if normals.item_size != 3:
                raise Error("glTF: NORMAL must be a VEC3")
            geometry.set_attribute(String(NORMAL), normals^)
        var uv = self.integer(attributes, "TEXCOORD_0", -1)
        if uv >= 0:
            var uvs = self.vertex_attribute("TEXCOORD_0", uv, draco)
            if uvs.item_size != 2:
                raise Error("glTF: TEXCOORD_0 must be a VEC2")
            geometry.set_attribute(String(UV), uvs^)
        var uv1 = self.integer(attributes, "TEXCOORD_1", -1)
        if uv1 >= 0:
            var second = self.vertex_attribute("TEXCOORD_1", uv1, draco)
            if second.item_size != 2:
                raise Error("glTF: TEXCOORD_1 must be a VEC2")
            geometry.set_attribute(String(UV1), second^)
        var color = self.integer(attributes, "COLOR_0", -1)
        if color >= 0:
            var colors = self.vertex_attribute("COLOR_0", color, draco)
            if colors.item_size != 3 and colors.item_size != 4:
                raise Error("glTF: COLOR_0 must be a VEC3 or a VEC4")
            geometry.set_attribute(String(COLOR), colors^)
        var joints = self.integer(attributes, "JOINTS_0", -1)
        if joints >= 0:
            var component = self.component_of(joints)
            if (
                component != COMPONENT_UNSIGNED_BYTE
                and component != COMPONENT_UNSIGNED_SHORT
            ):
                raise Error(
                    "glTF: JOINTS_0 must be unsigned bytes or unsigned shorts"
                )
            var bones = self.vertex_attribute("JOINTS_0", joints, draco)
            if bones.item_size != 4:
                raise Error("glTF: JOINTS_0 must be a VEC4")
            geometry.set_attribute(String(SKIN_INDEX), bones^)
        var weights = self.integer(attributes, "WEIGHTS_0", -1)
        if weights >= 0:
            var shares = self.attribute_floats("WEIGHTS_0", weights, draco)
            if shares[1] != 4:
                raise Error("glTF: WEIGHTS_0 must be a VEC4")
            geometry.set_attribute(
                String(SKIN_WEIGHT),
                BufferAttribute(_normalize_skin_weights(shares[0]), 4),
            )
        self.read_targets(primitive, geometry, floats)
        var indices = self.integer(primitive, "indices", -1)
        # three.js keeps a Draco mesh's own triangles over the accessor's.
        if Bool(draco) and (
            draco.value().geometry.geometry_type == DRACO_TRIANGULAR_MESH
        ):
            geometry.set_index(draco.value().geometry.faces.copy())
            return geometry^
        if indices < 0:
            return geometry^
        var order = self.accessor_indices(indices)
        if mode == MODE_TRIANGLES:
            geometry.set_index(order^)
            return geometry^
        return _gathered(geometry, order)

    def read_targets(
        mut self, primitive: Int, mut geometry: BufferGeometry, floats: Int
    ) raises:
        """Add a primitive's morph targets to its geometry, as offsets.

        Every target carries normals when any one does, since a geometry
        takes them for all or for none; a target that names no `POSITION`
        or no `NORMAL` moves that attribute by nothing.
        """
        var targets = self.document.get(primitive, "targets")
        if targets == NO_NODE:
            return
        if self.document.kind(targets) != ARRAY:
            raise Error("glTF: a primitive's targets must be an array")
        var count = self.document.length(targets)
        var any_normals = False
        var any_colors = False
        for slot in range(count):
            var target = self.object_at(targets, slot)
            if self.document.has(target, "COLOR_0"):
                any_colors = True
            if self.document.has(target, "NORMAL"):
                any_normals = True
        geometry.morph_relative = True
        var tints = List[BufferAttribute]()
        for slot in range(count):
            var target = self.document.at(targets, slot)
            var moved = self.target_offsets(target, "POSITION", floats)
            if any_normals:
                var turned = self.target_offsets(target, "NORMAL", floats)
                geometry.add_morph_target(
                    BufferAttribute(moved^, 3), BufferAttribute(turned^, 3)
                )
            else:
                geometry.add_morph_target(BufferAttribute(moved^, 3))
            if any_colors:
                tints.append(self.target_colors(target, geometry))
        if any_colors:
            geometry.set_morph_colors(tints^)

    def target_colors(
        mut self, target: Int, geometry: BufferGeometry
    ) raises -> BufferAttribute:
        """Return one morph target's `COLOR_0` offsets, or zeros when it
        names none: a target without a color changes no color, as one
        without a `POSITION` moves nothing."""
        var index = self.integer(target, "COLOR_0", -1)
        if index < 0:
            return BufferAttribute(
                List[Float32](length=geometry.vertex_count() * 4, fill=0), 4
            )
        var colors = self.accessor_floats(index)
        if colors[1] != 3 and colors[1] != 4:
            raise Error(
                "glTF: a morph target's COLOR_0 must be a VEC3 or a VEC4"
            )
        return BufferAttribute(colors[0].copy(), colors[1])

    def target_offsets(
        mut self, target: Int, key: String, floats: Int
    ) raises -> List[Float32]:
        """Return one morph target's offsets under `key`, or zeros when it
        names none."""
        var index = self.integer(target, key, -1)
        if index < 0:
            return List[Float32](length=floats, fill=0)
        var offsets = self.accessor_floats(index)
        if offsets[1] != 3:
            raise Error("glTF: a morph target's " + key + " must be a VEC3")
        return offsets[0].copy()

    # --- nodes --------------------------------------------------------------

    def read_nodes(mut self, mut scene: Scene, mut assets: Assets) raises:
        """Walk the default scene's roots and add every node they reach,
        each after its parent, with its meshes and cameras, then the
        skinned meshes, once every joint is in the scene."""
        var count = self.count("nodes")
        for _ in range(count):
            self.model.nodes.append(NO_PARENT)
            self.model.node_names.append(String())
            self.node_meshes.append(List[Int]())
            self.node_skins.append(List[Int]())
        for index in range(count):
            self.model.node_names[index] = self.text(
                self.entry("nodes", index), "name"
            )
        self.model.first_mesh = len(scene.meshes)
        self.model.first_skinned_mesh = len(scene.skinned_meshes)
        self.model.first_instanced_mesh = len(scene.instanced_meshes)
        self.model.first_light = len(scene.lights)
        self.model.first_line = len(scene.lines)
        self.model.first_points = len(scene.points)
        var scenes = self.count("scenes")
        if scenes == 0:
            return
        var chosen = self.integer(self.document.root(), "scene", 0)
        var top = self.entry("scenes", chosen)
        self.model.scene_extras = self.extras(top)
        if not self.document.has(top, "nodes"):
            return
        for root in self.listed(top, "nodes", "a scene's nodes"):
            self.place(root, NO_PARENT, scene, assets)
        self.model.mesh_count = len(scene.meshes) - self.model.first_mesh
        self.model.instanced_mesh_count = (
            len(scene.instanced_meshes) - self.model.first_instanced_mesh
        )
        self.model.light_count = len(scene.lights) - self.model.first_light
        for slot in range(len(self.skinned_nodes)):
            var index = self.skinned_nodes[slot]
            var id = self.skinned_ids[slot]
            self.draw_skinned(index, id, scene, assets)
        self.model.skinned_mesh_count = (
            len(scene.skinned_meshes) - self.model.first_skinned_mesh
        )
        # A skinned node can hold a line or points, so these come last.
        self.model.line_count = len(scene.lines) - self.model.first_line
        self.model.points_count = len(scene.points) - self.model.first_points
        self.name_nodes(scene)

    def listed(self, node: Int, key: String, what: String) raises -> List[Int]:
        """Return an object's array of indices under `key`, or none when
        the key is absent. `what` names the array in the error."""
        var out = List[Int]()
        var found = self.document.get(node, key)
        if found == NO_NODE:
            return out^
        if self.document.kind(found) != ARRAY:
            raise Error("glTF: " + what + " must be an array")
        for slot in range(self.document.length(found)):
            out.append(self.document.integer(self.document.at(found, slot)))
        return out^

    def name_nodes(mut self, mut scene: Scene) raises:
        """Name every node placed as three.js's `GLTFLoader` names it.

        three.js reads every scene, in order, in one walk that names as it
        goes. A scene takes its name first. A node takes its name, then its
        camera's and its light's the first time the walk reaches them, then
        its children theirs, then its skin's joints theirs. Each name is
        made unique by `createUniqueName`, so a node named as a scene, a
        camera or a light that came before takes `_1` and on.
        """
        var reached = _Reached(len(self.model.nodes))
        # `read_nodes` names only a document with a scene or more.
        for index in range(self.count("scenes")):  # pragma: no branch
            var entry = self.entry("scenes", index)
            var name = self.text(entry, "name")
            if name != "":
                _ = self.node_names_used.unique(name)
            for root in self.listed(entry, "nodes", "a scene's nodes"):
                self.name_deep(root, reached)
        for index in range(len(self.model.nodes)):
            var id = self.model.nodes[index]
            if id != NO_PARENT and reached.names[index] != "":
                var placed = scene.get(id)
                placed.name = reached.names[index]
                scene.set(id, placed^)

    def name_deep(mut self, index: Int, mut reached: _Reached) raises:
        """Name a node and what it holds, three.js's `loadNode`: the node,
        then its children, then its skin's joints. A node is read once."""
        _ = self.entry("nodes", index)
        if reached.deep[index]:
            return
        reached.deep[index] = True
        self.name_shallow(index, reached)
        var node = self.entry("nodes", index)
        for child in self.listed(node, "children", "a node's children"):
            self.name_deep(child, reached)
        var skin = self.integer(node, "skin", -1)
        if skin >= 0:
            var joints = self.entry("skins", skin)
            for joint in self.listed(joints, "joints", "a skin's joints"):
                self.name_shallow(joint, reached)

    def name_shallow(mut self, index: Int, mut reached: _Reached) raises:
        """Name a node, then its camera and its light the first time they
        are reached, three.js's `_loadNodeShallow`. A node is read once."""
        var node = self.entry("nodes", index)
        if reached.shallow[index]:
            return
        reached.shallow[index] = True
        var name = self.model.node_names[index]
        if name != "":
            reached.names[index] = self.node_names_used.unique(name)
        var camera = self.integer(node, "camera", -1)
        if camera >= 0:
            var lens = self.text(self.entry("cameras", camera), "name")
            if camera not in reached.cameras:
                reached.cameras.append(camera)
                if lens != "":
                    _ = self.node_names_used.unique(lens)
        var lamp = self.extension(node, LIGHTS_PUNCTUAL)
        if lamp != NO_NODE:
            var light = self.required_integer(lamp, "light")
            var label = self.text(self.light_entry(light), "name")
            if light not in reached.lights:
                reached.lights.append(light)
                _ = self.node_names_used.unique(
                    label if label != "" else "light_" + String(light)
                )

    def place(
        mut self,
        index: Int,
        parent: NodeId,
        mut scene: Scene,
        mut assets: Assets,
    ) raises:
        """Add one node under its parent, then its meshes and its camera,
        then its children. A skinned node's meshes wait for its joints."""
        require_index_in_count(
            index,
            len(self.model.nodes),
            "glTF: a node index that is not there",
        )
        # A hierarchy that loops reaches a node twice before it can go
        # deeper than there are nodes, so this is the one check needed.
        if self.model.nodes[index] != NO_PARENT:
            raise Error("glTF: a node is reached twice")
        var node = self.entry("nodes", index)
        var placed = Object3D()
        # `name_nodes` names it once the scene is read. The file's name
        # stays in `userData.name`.
        placed.user_data = self.node_user_data(node, index)
        var matrix = self.numbers(node, "matrix", 16)
        if len(matrix) == 16:
            _place_from_column_major(placed, matrix, _FLAT_NODE_MATRIX)
        else:
            var translation = self.numbers(node, "translation", 3)
            if len(translation) == 3:
                placed.set_position(
                    translation[0], translation[1], translation[2]
                )
            var rotation = self.numbers(node, "rotation", 4)
            if len(rotation) == 4:
                placed.set_quaternion(
                    Quaternion(
                        rotation[0], rotation[1], rotation[2], rotation[3]
                    )
                )
            var scale = self.numbers(node, "scale", 3)
            if len(scale) == 3:
                placed.set_scale(scale[0], scale[1], scale[2])
        var id: NodeId
        if parent == NO_PARENT:
            id = scene.add(placed^)
        else:
            id = scene.attach(placed^, parent)
        self.model.nodes[index] = id
        var mesh = self.integer(node, "mesh", -1)
        var instancing = self.extension(node, GPU_INSTANCING)
        if mesh >= 0:
            var skinned = self.document.has(node, "skin")
            if instancing != NO_NODE and self.instances(mesh, instancing):
                # three.js builds each `InstancedMesh` from the node's
                # mesh and binds a skeleton to a `SkinnedMesh` alone. So
                # the skin of an instanced node is read and then dropped.
                if skinned:
                    _ = self.entry("skins", self.required_integer(node, "skin"))
                self.draw_instanced(mesh, id, instancing, scene, assets)
            elif skinned:
                self.skinned_nodes.append(index)
                self.skinned_ids.append(id)
            else:
                self.draw(mesh, index, id, scene, assets)
        var camera = self.integer(node, "camera", -1)
        if camera >= 0:
            self.model.cameras.append(self.camera_of(camera, id))
        var lamp = self.extension(node, LIGHTS_PUNCTUAL)
        if lamp != NO_NODE:
            self.add_light(self.required_integer(lamp, "light"), id, scene)
        var below = self.listed(node, "children", "a node's children")
        for child in below:
            self.place(child, id, scene, assets)
        if len(below) > 0:
            self.restore_pivot(id, self.model.nodes[below[0]], scene)

    def restore_pivot(
        self, container: NodeId, held: NodeId, mut scene: Scene
    ) raises:
        """Turn the two nodes three.js's `GLTFExporter` writes for an
        object with a pivot back into one that turns about it.

        The container's `extras.pivot` says it is one. The container was
        moved by the pivot and its first child back by it, so both moves
        are undone, and the key is removed from the user data. A node
        without three numbers under that key is left as it was: the key
        is then the file's own.

        Args:
            container: The node with children.
            held: Its first child.
            scene: The scene both are in.

        Raises:
            Error: If one of the numbers does not fit in a `Float32`.
        """
        ref node = scene.node(container)
        if not node.user_data.has("pivot"):
            return
        var document = parse_json(node.user_data.json("pivot"))
        var list = document.root()
        if not document.has_kind(list, ARRAY) or document.length(list) != 3:
            return
        for at in range(3):  # pragma: no branch
            if not document.has_kind(document.at(list, at), NUMBER):
                return
        var pivot = document.finite_numbers(
            list, "glTF: a node's extras.pivot must hold finite numbers"
        )
        var point = Vector3(pivot[0], pivot[1], pivot[2])
        node.pivot = point
        node.position = node.position - point
        _ = node.user_data.remove("pivot")
        scene.node(held).set_position(0, 0, 0)

    def node_user_data(self, node: Int, index: Int) raises -> UserData:
        """Return a node's user data as three.js's `GLTFLoader.loadNode`
        leaves it: its mesh's `extras` when the mesh is the node, its
        `name`, and its own `extras`, each over the one before."""
        var data = UserData()
        var mesh = self.integer(node, "mesh", -1)
        # three.js's node is its mesh when the mesh is the one object it
        # makes: one primitive, no camera, no light, and not a joint.
        var alone = (
            mesh >= 0
            and mesh < len(self.model.mesh_extras)
            and self.model.primitive_counts[mesh] == 1
            and not self.document.has(node, "camera")
            and self.extension(node, LIGHTS_PUNCTUAL) == NO_NODE
        )
        if alone and not self.is_joint(index):
            data = UserData(copy=self.model.mesh_extras[mesh])
        var name = self.model.node_names[index]
        if name != "":
            data.set_string("name", name)
        var own = self.extras(node)
        for at in range(own.count()):
            var key = own.key(at)
            data.set_json(key, own.json(key))
        return data^

    def morph_weights(self, node: Int, mesh: Int) raises -> List[Float32]:
        """Return the morph influences a node's mesh starts at: the node's
        `weights`, or the mesh's when the node has none, or none at all."""
        var weights = self.number_list(node, "weights")
        if not self.document.has(node, "weights"):
            weights = self.number_list(self.entry("meshes", mesh), "weights")
        if len(weights) > 0 and len(weights) != self.morph_counts[mesh]:
            raise Error("glTF: weights must hold one number per morph target")
        return weights^

    def draw(
        mut self,
        mesh: Int,
        index: Int,
        node: NodeId,
        mut scene: Scene,
        mut assets: Assets,
    ) raises:
        """Add a `Mesh` per primitive of triangles of a glTF mesh at a
        node, a `Line` per primitive of lines and a `Points` per primitive
        of points, as three.js's `GLTFLoader.loadMesh` builds them."""
        # `place` asks only for a mesh the node named, zero or more.
        require_gltf_mesh(mesh, len(self.model.first_primitives))
        var weights = self.morph_weights(self.entry("nodes", index), mesh)
        var entry = self.entry("meshes", mesh)
        var primitives = self.document.get(entry, "primitives")
        for slot in range(self.model.primitive_counts[mesh]):
            var primitive = self.document.at(primitives, slot)
            var at = self.model.first_primitives[mesh] + slot
            if self.primitive_modes[at] != MODE_TRIANGLES:
                self.draw_unlit(primitive, at, node, scene, assets)
                continue
            var geometry = self.model.geometries[at]
            var tinted = assets.geometries.get(geometry).has_attribute(
                String(COLOR)
            )
            var chosen = self.integer(primitive, "material", -1)
            var material = self.material_for(chosen, tinted, assets)
            var drawn = Mesh(geometry, material, node)
            drawn.update_morph_targets(assets.geometries.get(geometry))
            for target in range(len(weights)):
                drawn.set_morph_influence(target, weights[target])
            self.node_meshes[index].append(len(scene.meshes))
            self.note_variants(
                primitive,
                GLTF_MESH,
                len(scene.meshes),
                material,
                tinted,
                MODE_TRIANGLES,
                assets,
            )
            scene.add_mesh(drawn)

    def unlit_material(
        mut self, index: Int, tinted: Bool, mode: Int, mut assets: Assets
    ) raises -> MaterialId:
        """Return the material a primitive of points or lines draws with,
        as three.js's `GLTFLoader` makes a `PointsMaterial` or a
        `LineBasicMaterial` from the file's: its color, opacity and
        transparency and its depth writes, vertex colors when the
        primitive carries them, and for points its map and alpha test, at
        a size of one pixel that does not shrink with distance. A line
        here carries no map."""
        var base = assets.materials.get(self.material_for(index, False, assets))
        var built: Material
        if mode == MODE_POINTS:
            built = points_material(
                base.color,
                size_attenuation=False,
                map=base.map,
                alpha_test=base.alpha_test,
                opacity=base.opacity,
                transparent=base.transparent,
                vertex_colors=tinted,
            )
        else:
            built = Material(
                base.color,
                kind=BASIC,
                opacity=base.opacity,
                transparent=base.transparent,
                vertex_colors=tinted,
            )
        # three.js's `Material.copy` copies `depthWrite` too.
        built.depth_write = base.depth_write
        return assets.materials.add(built)

    def draw_unlit(
        mut self,
        primitive: Int,
        at: Int,
        node: NodeId,
        mut scene: Scene,
        mut assets: Assets,
    ) raises:
        """Add the `Points` or the `Line` of one primitive that is not
        triangles, at a node, with the unlit material `unlit_material`
        makes for it.

        A plain node, a skinned node and an instanced node all draw such
        a primitive this way. three.js binds a skeleton to a
        `SkinnedMesh` alone, and its `GLTFMeshGpuInstancing` instances
        triangles alone, so a point or a line has neither."""
        var geometry = self.model.geometries[at]
        var mode = self.primitive_modes[at]
        var tinted = assets.geometries.get(geometry).has_attribute(
            String(COLOR)
        )
        var worn = self.unlit_material(
            self.integer(primitive, "material", -1), tinted, mode, assets
        )
        if mode == MODE_POINTS:
            self.note_variants(
                primitive,
                GLTF_POINTS,
                len(scene.points),
                worn,
                tinted,
                mode,
                assets,
            )
            scene.add_points(Points(geometry, worn, node))
            return
        self.note_variants(
            primitive, GLTF_LINE, len(scene.lines), worn, tinted, mode, assets
        )
        scene.add_line(Line(geometry, worn, node, mode=_line_mode(mode)))

    def only_triangles(self, mesh: Int) raises -> Bool:
        """Return True if every primitive of a glTF mesh is triangles.

        three.js's `GLTFMeshGpuInstancing.createNodeMesh` returns null
        for a mesh with a primitive of points or lines. The node then
        draws its mesh once, as a node with no instancing draws it."""
        require_gltf_mesh(mesh, len(self.model.first_primitives))
        var first = self.model.first_primitives[mesh]
        for slot in range(self.model.primitive_counts[mesh]):
            if self.primitive_modes[first + slot] != MODE_TRIANGLES:
                return False
        return True

    def instances(self, mesh: Int, instancing: Int) raises -> Bool:
        """Return True if `EXT_mesh_gpu_instancing` draws a node's mesh
        as instanced meshes.

        It does when every primitive of the mesh is triangles and the
        extension names an attribute. Otherwise three.js's
        `GLTFMeshGpuInstancing.createNodeMesh` returns null, and the node
        is drawn as a node with no instancing: skinned when it names a
        skin, plain when it does not. An extension is read only for a
        mesh of triangles, and one with no `attributes` object is refused
        then."""
        if not self.only_triangles(mesh):
            return False
        var attributes = self.document.get(instancing, "attributes")
        if not self.document.has_kind(attributes, OBJECT):
            raise Error("glTF: " + GPU_INSTANCING + " needs attributes")
        return self.document.length(attributes) > 0

    def draw_instanced(
        mut self,
        mesh: Int,
        node: NodeId,
        instancing: Int,
        mut scene: Scene,
        mut assets: Assets,
    ) raises:
        """Add an `InstancedMesh` per primitive of a glTF mesh at a node
        that `EXT_mesh_gpu_instancing` places many times, as three.js's
        `GLTFMeshGpuInstancing` builds one.

        Each instance is `TRANSLATION`, `ROTATION` and `SCALE` composed,
        each the identity's part when the file names none. `_COLOR_0`
        colors the instances, as three.js reads it into `instanceColor`.
        Any other attribute is for a custom shader, which this renderer
        has not got, and is only counted. `instances` has checked that
        the mesh is triangles and that the extension names an attribute.
        A skin on the node is not bound, as three.js binds none to an
        `InstancedMesh`.
        """
        var attributes = self.document.get(instancing, "attributes")
        var count = -1
        var moves = List[Float32]()
        var turns = List[Float32]()
        var sizes = List[Float32]()
        var tints = List[Float32]()
        # `instances` passes only an extension that names an attribute.
        var named = self.document.length(attributes)
        for slot in range(named):  # pragma: no branch
            var name = self.document.key(attributes, slot)
            var values = self.accessor_floats(
                self.document.integer(self.document.at(attributes, slot))
            )
            var elements = len(values[0]) // values[1]
            if count >= 0 and elements != count:
                raise Error(
                    "glTF: every instancing attribute must hold as many"
                    " elements"
                )
            count = elements
            if name == "TRANSLATION":
                moves = _instance_attribute(values, 3, name)
            elif name == "ROTATION":
                turns = _instance_attribute(values, 4, name)
            elif name == "SCALE":
                sizes = _instance_attribute(values, 3, name)
            elif name == "_COLOR_0":
                tints = _instance_attribute(values, 3, name)
        var placings = List[Matrix4]()
        for at in range(count):
            var placed = Object3D()
            if len(moves) > 0:
                placed.set_position(
                    moves[at * 3], moves[at * 3 + 1], moves[at * 3 + 2]
                )
            if len(turns) > 0:
                placed.set_quaternion(
                    Quaternion(
                        turns[at * 4],
                        turns[at * 4 + 1],
                        turns[at * 4 + 2],
                        turns[at * 4 + 3],
                    )
                )
            if len(sizes) > 0:
                placed.set_scale(
                    sizes[at * 3], sizes[at * 3 + 1], sizes[at * 3 + 2]
                )
            placings.append(placed.local_matrix())
        # `instances` passes only a mesh whose primitives are triangles.
        var primitives = self.document.get(
            self.entry("meshes", mesh), "primitives"
        )
        for slot in range(self.model.primitive_counts[mesh]):
            var primitive = self.document.at(primitives, slot)
            var geometry = self.model.geometries[
                self.model.first_primitives[mesh] + slot
            ]
            var tinted = assets.geometries.get(geometry).has_attribute(
                String(COLOR)
            )
            var material = self.material_for(
                self.integer(primitive, "material", -1), tinted, assets
            )
            var drawn = InstancedMesh(geometry, material, node, count)
            for at in range(count):
                drawn.set_matrix_at(at, placings[at])
                if len(tints) > 0:
                    drawn.set_color_at(
                        at,
                        FloatColor(
                            tints[at * 3],
                            tints[at * 3 + 1],
                            tints[at * 3 + 2],
                            1,
                        ).encode(),
                    )
            self.note_variants(
                primitive,
                GLTF_INSTANCED_MESH,
                len(scene.instanced_meshes),
                material,
                tinted,
                MODE_TRIANGLES,
                assets,
            )
            scene.add_instanced_mesh(drawn^)

    # --- lights -------------------------------------------------------------

    def light_entry(self, index: Int) raises -> Int:
        """Return one `KHR_lights_punctual` light's object."""
        var root = present(
            self.extension(self.document.root(), LIGHTS_PUNCTUAL),
            "glTF: a node names a light and the file has none",
        )
        var lights = self.array_of(root, "lights")
        require_index_in_count(
            index,
            self.document.length(lights),
            "glTF: a node names a light that is not there",
        )
        return self.object_at(lights, index)

    def add_light(mut self, index: Int, node: NodeId, mut scene: Scene) raises:
        """Add a `KHR_lights_punctual` light riding a scene node, as
        three.js's `GLTFLightsExtension` builds it.

        The color is linear, as glTF writes it, and the intensity one when
        the file names none. A point or spot light's `range` is its
        `distance`, and it falls off at the physical decay of two. A spot
        light's cone is its `outerConeAngle`, and its penumbra is the part
        of that cone outside `innerConeAngle`. A directional or spot light
        shines down the node's -z axis: toward a target node one meter down
        it, as three.js adds its `target` to the light.
        """
        var entry = self.light_entry(index)
        var color = Color(255, 255, 255)
        var hue = self.numbers(entry, "color", 3)
        if len(hue) == 3:
            color = FloatColor(hue[0], hue[1], hue[2], 1).encode()
        var intensity = self.number(entry, "intensity", 1)
        var distance = self.number(entry, "range", 0)
        if self.document.has(entry, "range") and distance <= 0:
            raise Error("glTF: a light's range must be above zero")
        var kind = self.text(entry, "type")
        if kind == "point":
            scene.add_light(
                point_light(color, node, intensity, distance=distance)
            )
            return
        if kind != "directional" and kind != "spot":
            raise Error(
                "glTF: a light's type must be directional, point or spot"
            )
        var aim = Object3D()
        aim.set_position(0, 0, -1)
        var target = scene.attach(aim^, node)
        if kind == "directional":
            scene.add_light(directional_light(color, node, intensity, target))
            return
        var cone = self.document.get(entry, "spot")
        if not self.document.has_kind(cone, OBJECT):
            raise Error("glTF: a spot light needs a spot object")
        var inner = self.number(cone, "innerConeAngle", 0)
        var outer = self.number(cone, "outerConeAngle", DEFAULT_OUTER_CONE)
        scene.add_light(
            spot_light(
                color,
                node,
                intensity,
                distance=distance,
                angle=Angle(outer, RADIAN),
                penumbra=1 - inner / outer,
                target=target,
            )
        )

    # --- skins --------------------------------------------------------------

    def skeleton_of(mut self, skin: Int) raises -> Skeleton:
        """Build a skin's skeleton from its joints, which must all be in
        the scene, and its inverse bind matrices, or the identity for each
        joint when it names none."""
        var entry = self.entry("skins", skin)
        var joints = self.array_of(entry, "joints")
        var count = self.document.length(joints)
        var inverses = List[Float32]()
        var accessor = self.integer(entry, "inverseBindMatrices", -1)
        if accessor >= 0:
            var read = self.accessor_floats(accessor)
            if read[1] != 16 or len(read[0]) != count * 16:
                raise Error(
                    "glTF: inverseBindMatrices must be one MAT4 per joint"
                )
            inverses = read[0].copy()
        var bones = List[Bone]()
        for slot in range(count):
            var joint = self.document.integer(self.document.at(joints, slot))
            require_index_in_count(
                joint,
                len(self.model.nodes),
                "glTF: a skin names a joint that is not there",
            )
            var id = self.model.nodes[joint]
            if id == NO_PARENT:
                raise Error(
                    "glTF: a skin names a joint the loaded scene does not reach"
                )
            var inverse = Matrix4()
            if len(inverses) > 0:
                for element in range(16):  # pragma: no branch
                    inverse.elements[element] = inverses[slot * 16 + element]
            bones.append(Bone(id, inverse^))
        return Skeleton(bones^)

    def draw_skinned(
        mut self,
        index: Int,
        node: NodeId,
        mut scene: Scene,
        mut assets: Assets,
    ) raises:
        """Add a `SkinnedMesh` per primitive of triangles of a skinned
        node's mesh, bound at the identity as three.js's `GLTFLoader`
        binds it. A primitive of points or lines is drawn unskinned, as
        three.js draws it."""
        var entry = self.entry("nodes", index)
        var mesh = self.required_integer(entry, "mesh")
        require_gltf_mesh(mesh, len(self.model.first_primitives))
        var skeleton = self.skeleton_of(self.required_integer(entry, "skin"))
        var weights = self.morph_weights(entry, mesh)
        var primitives = self.document.get(
            self.entry("meshes", mesh), "primitives"
        )
        for slot in range(self.model.primitive_counts[mesh]):
            var primitive = self.document.at(primitives, slot)
            var at = self.model.first_primitives[mesh] + slot
            if self.primitive_modes[at] != MODE_TRIANGLES:
                # three.js binds the skeleton to a `SkinnedMesh` alone.
                self.draw_unlit(primitive, at, node, scene, assets)
                continue
            var geometry = self.model.geometries[at]
            ref shape = assets.geometries.get(geometry)
            var bones = shape.has_attribute(String(SKIN_INDEX))
            var shares = shape.has_attribute(String(SKIN_WEIGHT))
            if not bones or not shares:
                raise Error(
                    "glTF: a skinned primitive needs JOINTS_0 and WEIGHTS_0"
                )
            var tinted = shape.has_attribute(String(COLOR))
            var material = self.material_for(
                self.integer(primitive, "material", -1), tinted, assets
            )
            var drawn = SkinnedMesh(geometry, material, node, skeleton.copy())
            drawn.update_morph_targets(assets.geometries.get(geometry))
            for target in range(len(weights)):
                drawn.set_morph_influence(target, weights[target])
            self.node_skins[index].append(len(scene.skinned_meshes))
            self.note_variants(
                primitive,
                GLTF_SKINNED_MESH,
                len(scene.skinned_meshes),
                material,
                tinted,
                MODE_TRIANGLES,
                assets,
            )
            scene.add_skinned_mesh(drawn^)

    # --- cameras ------------------------------------------------------------

    def camera_of(self, index: Int, node: NodeId) raises -> GltfCamera:
        """Build a glTF camera riding a scene node, as three.js's
        `GLTFLoader.loadCamera` builds it."""
        var entry = self.entry("cameras", index)
        var name = self.text(entry, "name")
        var kind = self.text(entry, "type")
        if kind == "perspective":
            var lens = self.document.get(entry, "perspective")
            if not self.document.has_kind(lens, OBJECT):
                raise Error("glTF: a perspective camera needs a perspective")
            var camera = PerspectiveCamera(
                Angle(self.required_number(lens, "yfov"), RADIAN),
                self.number(lens, "aspectRatio", DEFAULT_ASPECT),
                Length(self.required_number(lens, "znear"), METER),
                Length(self.number(lens, "zfar", DEFAULT_FAR), METER),
            )
            camera.attach(node)
            return GltfCamera(index, name, node, camera)
        if kind == "orthographic":
            var box = self.document.get(entry, "orthographic")
            if not self.document.has_kind(box, OBJECT):
                raise Error(
                    "glTF: an orthographic camera needs an orthographic"
                )
            var x = self.required_number(box, "xmag")
            var y = self.required_number(box, "ymag")
            var camera = OrthographicCamera(
                Length(-x, METER),
                Length(x, METER),
                Length(y, METER),
                Length(-y, METER),
                Length(self.required_number(box, "znear"), METER),
                Length(self.required_number(box, "zfar"), METER),
            )
            camera.attach(node)
            return GltfCamera(index, name, node, camera^)
        raise Error("glTF: a camera type must be perspective or orthographic")

    # --- animations ---------------------------------------------------------

    def read_animations(mut self) raises:
        """Build one clip per animation that drives something the loaded
        scene reaches."""
        for index in range(self.count("animations")):
            var animation = self.entry("animations", index)
            var channels = self.array_of(animation, "channels")
            var samplers = self.array_of(animation, "samplers")
            var tracks = List[KeyframeTrack]()
            for slot in range(self.document.length(channels)):
                var channel = self.object_at(channels, slot)
                var sampler = self.required_integer(channel, "sampler")
                require_index_in_count(
                    sampler,
                    self.document.length(samplers),
                    "glTF: a channel names a sampler that is not there",
                )
                var target = self.document.get(channel, "target")
                if not self.document.has_kind(target, OBJECT):
                    raise Error("glTF: a channel needs a target object")
                self.channel_tracks(
                    self.object_at(samplers, sampler), target, tracks
                )
            if len(tracks) == 0:
                continue
            var name = self.text(animation, "name")
            if name == "":
                name = "animation_" + String(index)
            # Keys that all lie at time zero hold a still pose, which glTF
            # allows. A clip here must last some time, so it gets one frame.
            var still = True
            # The clip has a track here: an empty one was skipped above.
            for track in tracks:  # pragma: no branch
                if track.duration().to(SECOND) > 0:
                    still = False
            var duration = Optional[Duration](None)
            if still:
                duration = Duration(_STILL_POSE_SECONDS, SECOND)
            self.model.animations.append(
                AnimationClip(name, tracks^, duration=duration)
            )

    def channel_tracks(
        mut self, sampler: Int, target: Int, mut tracks: List[KeyframeTrack]
    ) raises:
        """Add the tracks one channel makes: one for a node's translation,
        rotation or scale, and one per mesh and morph target for its
        weights. A channel on no node, or on a node the scene does not
        reach, adds none."""
        var node = self.integer(target, "node", -1)
        if node < 0:
            # An extension's channel, which names its target elsewhere.
            return
        if node >= len(self.model.nodes):
            raise Error("glTF: a channel names a node that is not there")
        var path = self.text(target, "path")
        var kind = _path_kind(path)
        var id = self.model.nodes[node]
        if id == NO_PARENT:
            return
        var input = self.accessor_floats(
            self.required_integer(sampler, "input")
        )
        if input[1] != 1:
            raise Error("glTF: a sampler's input must be a SCALAR")
        require_positive(
            len(input[0]), "glTF: a sampler needs at least one key"
        )
        var how = _interpolation_of(self.text(sampler, "interpolation"))
        # Keys that share a time are a jump, as three.js reads them. A
        # track's times rise, so the key before the jump moves to the
        # nearest time below, and a key that is never read is dropped.
        var rising = rising_key_times(input[0], how == STEP)
        var times = List[Duration]()
        for key in range(len(rising.times)):  # pragma: no branch
            times.append(Duration(rising.times[key], SECOND))
        var output_index = self.required_integer(sampler, "output")
        var output = self.accessor_floats(output_index)
        if len(rising.keys) != len(input[0]):
            output = (
                _values_of_keys(output[0], len(input[0]), rising.keys),
                output[1],
            )
        if (
            path == "rotation"
            and self.required_integer(
                self.entry("accessors", output_index), "componentType"
            )
            != COMPONENT_FLOAT
        ):
            # KHR_mesh_quantization rounds a key's components to 1/127 or
            # 1/32767, which moves its length off one. Rescale each key.
            _normalize_quaternion_keys(
                output[0], 3 if how == CUBIC_SPLINE else 1
            )
        if path != "weights":
            var width = kind.component_count()
            if output[1] != width:
                raise Error(
                    "glTF: a " + path + " output must be a VEC" + String(width)
                )
            tracks.append(
                _track(node_target(id, kind), times, output[0], how, width, 0)
            )
            return
        if output[1] != 1:
            raise Error("glTF: a weights output must be a SCALAR")
        var parts = 3 if how == CUBIC_SPLINE else 1
        var keys = len(times) * parts
        if len(output[0]) % keys != 0:
            raise Error(
                "glTF: a weights output must hold the same number of weights"
                " for every key"
            )
        var stride = len(output[0]) // keys
        # Every mesh, plain or skinned, at the node and at every node below
        # it that has morph targets, as three.js's `GLTFLoader` traverses
        # the node for `morphTargetInfluences`. Each takes as many weights
        # as it has targets, and as the sampler has.
        var below: List[Int] = [node]
        var at = 0
        while at < len(below):
            var children = self.document.get(
                self.entry("nodes", below[at]), "children"
            )
            at += 1
            if children == NO_NODE:
                continue
            for slot in range(self.document.length(children)):
                below.append(
                    self.document.integer(self.document.at(children, slot))
                )
        for each in range(len(below)):  # pragma: no branch
            var reached = below[each]
            var mesh = self.integer(self.entry("nodes", reached), "mesh", -1)
            if mesh < 0:
                continue
            var morphs = min(self.morph_counts[mesh], stride)
            var drawn = List[TrackTarget]()
            for slot in range(len(self.node_meshes[reached])):
                drawn.append(
                    morph_target(MeshIndex(self.node_meshes[reached][slot]), 0)
                )
            for slot in range(len(self.node_skins[reached])):
                drawn.append(
                    skinned_morph_target(
                        SkinnedMeshIndex(self.node_skins[reached][slot]), 0
                    )
                )
            # A node with a mesh draws at least one primitive of it.
            for slot in range(len(drawn)):  # pragma: no branch
                for target in range(morphs):
                    tracks.append(
                        _track(
                            TrackTarget(
                                drawn[slot].kind, drawn[slot].index, target
                            ),
                            times,
                            output[0],
                            how,
                            stride,
                            target,
                        )
                    )


def _line_mode(mode: Int) -> LineMode:
    """Return a primitive mode of lines as a line's mode."""
    if mode == MODE_LINES:
        return SEGMENTS
    if mode == MODE_LINE_LOOP:
        return LOOP
    return STRIP


def _gathered(
    geometry: BufferGeometry, order: List[Int]
) raises -> BufferGeometry:
    """Return a geometry's vertices copied out in index order, its morph
    targets with them, as three.js's `toNonIndexed` copies them."""
    var out = BufferGeometry()
    # A primitive has a POSITION, so the loop always runs.
    for slot in range(len(geometry.names)):  # pragma: no branch
        out.set_attribute(
            geometry.names[slot], geometry.values[slot].gather(order)
        )
    geometry.gather_morphs_into(out, order)
    return out^


def _path_kind(path: String) raises -> TrackKind:
    """Return the track kind a channel's path drives: `MORPH_INFLUENCE` for
    `weights`, whose target is made per morph target."""
    if path == "translation":
        return TRANSLATION
    if path == "rotation":
        return QUATERNION
    if path == "scale":
        return SCALE
    if path == "weights":
        return MORPH_INFLUENCE
    raise Error(
        "glTF: a channel path must be translation, rotation, scale or weights"
    )


def _interpolation_of(name: String) raises -> Interpolation:
    """Return a sampler's interpolation as a track's: `LINEAR` when it
    names none."""
    if name == "" or name == "LINEAR":
        return LINEAR_KEYS
    if name == "STEP":
        return STEP
    if name == "CUBICSPLINE":
        return CUBIC_SPLINE
    raise Error("glTF: an interpolation must be LINEAR, STEP or CUBICSPLINE")


def _normalize_quaternion_keys(mut output: List[Float32], parts: Int):
    """Scale each key's quaternion to unit length, leaving any tangents.

    Args:
        output: Four numbers a value, `parts` values a key, the quaternion
            of a cubic spline key in the middle.
        parts: One for a plain key, three for a cubic spline key.
    """
    var value = 1 if parts == 3 else 0
    var key = 0
    while (key * parts + value) * 4 + 3 < len(output):
        var at = (key * parts + value) * 4
        var length = sqrt(
            Float64(output[at]) ** 2
            + Float64(output[at + 1]) ** 2
            + Float64(output[at + 2]) ** 2
            + Float64(output[at + 3]) ** 2
        )
        if length > 0:
            for lane in range(4):
                output[at + lane] = Float32(Float64(output[at + lane]) / length)
        key += 1


def _values_of_keys(
    output: List[Float32], count: Int, keys: List[Int]
) raises -> List[Float32]:
    """Return the values of some of a sampler's keys, in the order asked.

    Args:
        output: Every key's values end to end: the same number for each
            key, with a cubic spline's two tangents among them.
        count: How many keys the output is for. One or more.
        keys: The keys to keep, each below `count`.

    Returns:
        The values of those keys, end to end.

    Raises:
        Error: If the output does not hold the same number of values for
            every key.
    """
    var each = len(output) // count
    if each * count != len(output):
        raise Error(
            "glTF: a sampler's output must hold the same number of values"
            " for every key"
        )
    var kept = List[Float32](capacity=each * len(keys))
    for key in keys:  # pragma: no branch
        kept.extend(output[key * each : (key + 1) * each])
    return kept^


def _track(
    target: TrackTarget,
    times: List[Duration],
    output: List[Float32],
    how: Interpolation,
    stride: Int,
    lane: Int,
) raises -> KeyframeTrack:
    """Return one track read out of a sampler's output.

    Each key holds `stride` numbers, of which the track takes
    `target.kind.component_count()` from `lane` on. A cubic spline key holds
    three such runs, in-tangent, value and out-tangent, as glTF lays them
    out.
    """
    var width = target.kind.component_count()
    var parts = 3 if how == CUBIC_SPLINE else 1
    if len(output) != len(times) * parts * stride:
        raise Error(
            "glTF: a sampler's output must hold one value per key, and a"
            " cubic spline's two tangents as well"
        )
    var runs = List[List[Float32]]()
    for part in range(parts):  # pragma: no branch
        var run = List[Float32]()
        # A sampler has at least one key; `channel_tracks` refuses none.
        for key in range(len(times)):  # pragma: no branch
            var at = (key * parts + part) * stride + lane
            for offset in range(width):  # pragma: no branch
                run.append(output[at + offset])
        runs.append(run^)
    if how == CUBIC_SPLINE:
        return KeyframeTrack(
            target,
            times,
            in_tangents=runs[0].copy(),
            values=runs[1].copy(),
            out_tangents=runs[2].copy(),
        )
    return KeyframeTrack(target, times, runs[0].copy(), how)


def _instance_attribute(
    values: Tuple[List[Float32], Int], width: Int, name: String
) raises -> List[Float32]:
    """Return an instancing attribute's numbers, which must come `width`
    to an element."""
    if values[1] != width:
        raise Error(
            "glTF: an instancing " + name + " must be a VEC" + String(width)
        )
    return values[0].copy()


def _unit_color(factors: List[Float32], key: String) raises -> Color:
    """Return three linear factors as the sRGB color a material holds,
    refusing one outside zero to one, which a `Color` cannot hold."""
    for lane in range(3):  # pragma: no branch
        if factors[lane] < 0 or factors[lane] > 1:
            raise Error("glTF: " + key + " must be from zero to one")
    return FloatColor(factors[0], factors[1], factors[2], 1).encode()


def _normalize_skin_weights(weights: List[Float32]) -> List[Float32]:
    """Return each vertex's four weights scaled to sum to one, by
    `normalized_skin_weights`, three.js's `normalizeSkinWeights`."""
    var out = List[Float32]()
    for vertex in range(len(weights) // 4):
        var four = SIMD[DType.float32, 4](0)
        for lane in range(4):  # pragma: no branch
            four[lane] = weights[vertex * 4 + lane]
        var scaled = normalized_skin_weights(four)
        for lane in range(4):  # pragma: no branch
            out.append(scaled[lane])
    return out^


def _component_size(component: Int) raises -> Int:
    """Return how many bytes a component type takes."""
    if component == COMPONENT_BYTE or component == COMPONENT_UNSIGNED_BYTE:
        return 1
    if component == COMPONENT_SHORT or component == COMPONENT_UNSIGNED_SHORT:
        return 2
    if component == COMPONENT_UNSIGNED_INT or component == COMPONENT_FLOAT:
        return 4
    raise Error("glTF: a component type that is not known")


def _read_component[
    dtype: DType
](bytes: List[UInt8], at: Int, component: Int, normalized: Bool) -> SIMD[
    dtype, 1
]:
    """Return one component as a number, normalized to zero through one or
    minus one through one when the accessor says so."""
    if component == COMPONENT_FLOAT:
        return bitcast[DType.float32](
            UInt32(little_endian_u32(bytes, at))
        ).cast[dtype]()
    var raw: Int
    if component == COMPONENT_UNSIGNED_BYTE:
        raw = Int(bytes[at])
    elif component == COMPONENT_BYTE:
        raw = Int(bytes[at])
        if raw >= 128:
            raw -= 256
    elif component == COMPONENT_UNSIGNED_SHORT:
        raw = little_endian_u16(bytes, at)
    elif component == COMPONENT_SHORT:
        raw = little_endian_u16(bytes, at)
        if raw >= 32768:
            raw -= 65536
    else:
        # `COMPONENT_UNSIGNED_INT`, the last `_component_size` admits.
        raw = little_endian_u32(bytes, at)
    if normalized:
        return _integer_component(raw, component, True).cast[dtype]()
    return SIMD[dtype, 1](raw)


def _component_type_of(component: Int) -> ComponentType:
    """Return the typed array an integer accessor's component type is
    read into, as three.js's `WEBGL_COMPONENT_TYPES` maps it."""
    if component == COMPONENT_BYTE:
        return INT8_COMPONENT
    if component == COMPONENT_UNSIGNED_BYTE:
        return UINT8_COMPONENT
    if component == COMPONENT_SHORT:
        return INT16_COMPONENT
    if component == COMPONENT_UNSIGNED_SHORT:
        return UINT16_COMPONENT
    # `COMPONENT_UNSIGNED_INT`, the last `_component_size` admits: the
    # accessor has been read by the time this is asked.
    return UINT32_COMPONENT


def _draco_type_of(component: Int) raises -> DracoDataType:
    """Return the Draco type an integer accessor's component type asks
    for, as three.js's `DRACOLoader` maps a typed array."""
    if component == COMPONENT_BYTE:
        return DracoDataType(1)
    if component == COMPONENT_UNSIGNED_BYTE:
        return DracoDataType(2)
    if component == COMPONENT_SHORT:
        return DracoDataType(3)
    if component == COMPONENT_UNSIGNED_SHORT:
        return DracoDataType(4)
    if component == COMPONENT_UNSIGNED_INT:
        return DracoDataType(6)
    raise Error("glTF: a component type that is not known")


def _integer_component(value: Int, component: Int, normalized: Bool) -> Float32:
    """Return an integer component as a float, normalized to zero through
    one or minus one through one when the accessor says so. An unsigned
    int is never normalized: glTF allows none, and three.js reads one as
    it is."""
    var number = Float32(value)
    if not normalized:
        return number
    if component == COMPONENT_UNSIGNED_BYTE:
        return number / 255
    if component == COMPONENT_BYTE:
        return max(number / 127, Float32(-1))
    if component == COMPONENT_UNSIGNED_SHORT:
        return number / 65535
    if component == COMPONENT_SHORT:
        return max(number / 32767, Float32(-1))
    return number


def _wrap_of(mode: Int) raises -> Wrap:
    """Return a sampler's wrap as a texture's."""
    if mode == WRAP_REPEAT:
        return REPEAT
    if mode == WRAP_CLAMP:
        return CLAMP
    if mode == WRAP_MIRROR:
        return MIRROR
    raise Error("glTF: a wrap mode that is not known")


def is_ktx2(bytes: List[UInt8]) -> Bool:
    """Return True if bytes begin with the KTX 2.0 identifier, as the image
    a `KHR_texture_basisu` texture names does.

    Args:
        bytes: An image file.

    Returns:
        Whether it is a KTX 2.0 file.
    """
    var magic = ktx2.identifier()
    if len(bytes) < len(magic):
        return False
    # The identifier is twelve bytes, so the loop always runs.
    for at in range(len(magic)):  # pragma: no branch
        if bytes[at] != magic[at]:
            return False
    return True


def ktx2_texture(
    bytes: List[UInt8], sampling: GltfSampler, space: ColorSpace, alpha: Alpha
) raises -> Texture:
    """Return a KTX 2.0 image as a glTF texture, as three.js's
    `KTX2Loader` decodes the one a `KHR_texture_basisu` texture names.

    The first level of the first face is read, through `render.ktx2`. A
    byte texture takes the color space the material asks for, as every
    other glTF image does here, and builds its own chain when the sampler
    reads one. A texture that decodes to floats, UASTC HDR for one, is
    linear whatever the material asks.

    Args:
        bytes: The KTX 2.0 file.
        sampling: The glTF sampler's wraps and filters.
        space: `SRGB` for a color map, `LINEAR` for data.
        alpha: `COVERAGE` or `IGNORED`.

    Returns:
        The texture. `flip_y` is off, as glTF has it.

    Raises:
        Error: If `render.ktx2` refuses the file or cannot decode it.
    """
    var container = ktx2.read(bytes)
    var chain = sampling.min_filter.is_mipmap()
    if container.decodes_to_floats():
        return container.texture(
            wrap=sampling.wrap_s,
            filter=sampling.mag_filter,
            mipmapped=chain,
            alpha=alpha,
        )
    var first = container.texture()
    return Texture(
        first.width,
        first.height,
        first.pixels.copy(),
        sampling.wrap_s,
        sampling.mag_filter,
        space,
        chain,
        alpha,
    )


# The error when a glTF node matrix has an axis of length zero.
comptime _FLAT_NODE_MATRIX = "glTF: a node matrix that flattens an axis"
