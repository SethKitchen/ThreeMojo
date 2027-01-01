# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""A scene written as a USDZ file for AR Quick Look: three.js's
`USDZExporter`.

A USDZ file is a ZIP archive that is not compressed, with each file's
data at a multiple of 64 bytes. It holds `model.usda`, one
`geometries/Geometry_<id>.usda` for each geometry, and one
`textures/Texture_<id>_<flip_y>.png` for each texture. `usdz_files` gives
those files, and `export_usdz` gives the archive.

**The scene.** `model.usda` has a `Root` with a `Scenes` scope and a
`Scene` under it, which holds the AR anchoring properties. Each node in
the scene is written under it, in `Scene.children` order:

- A node that carries one mesh is an `Xform` that references its geometry
  file and binds its material. A mesh with a list of materials holds its
  geometry in place of the file, with a `GeomSubset` for each group. A
  skinned mesh and an instanced mesh are meshes here, as they are to
  three.js's `isMesh`: a skinned mesh at rest, and an instanced mesh as
  its one geometry at its node. The meshes of a node come first, then its
  skinned meshes, then its instanced meshes.
- A node that carries one camera of `cameras` is a `Camera`.
- Every other node is an `Xform`. Lights, lines and points are not
  written, as in three.js.
- A node that carries more than one mesh or camera is an `Xform`, with
  one child for each, named `Object` or `Camera`. three.js has no such
  node: one object is one mesh.

A name keeps only `A-Z`, `a-z`, `0-9` and `_`. It gets a `_` in front
of a digit, is `Object` or `Camera` when it is empty, and gets `_` and
the node's id after it when an earlier node has it. A hidden node and
all under it are left out, unless `only_visible` is off.

**The materials.** Each material, of any kind, is a `UsdPreviewSurface`,
with the inputs that three.js writes: the color or the `map`, the emissive color
or the `emissive_map`, the `normal_map`, the `ao_map`, the roughness,
the metalness and the opacity, or their maps. A `PHYSICAL` material also
writes its clear coat and its index of refraction. Each map is a
`UsdPrimvarReader_float2`, a `UsdTransform2d` of the texture's repeat,
offset and rotation, and a `UsdUVTexture`.

**The numbers.** A vertex value is written with seven significant
digits, as three.js writes it. Every other number, which three.js holds
as a double and this port holds as a `Float32`, is written as the
shortest text that reads back to the `Float32`, so `0.1` is written as
`0.1`. A color is held here as sRGB bytes. It is written as the linear
doubles that three.js's `setHex` of the same bytes holds. The sums of a texture transform are worked out in doubles from
those texts, as three.js works them out. So the text is three.js's text
for any scene whose numbers are short decimals. A matrix is this port's
`Float32` matrix. A turn that a `Float32` cannot hold exactly, such as
thirty degrees, is written a few units apart in the last digits.

**Textures.** A texture is written as a compressed PNG from
`render.png_compress`. One whose
longer side is past `max_texture_size`, 1024 by default, is scaled down
to it, keeping its shape, as three.js's `imageToCanvas` scales it: each
side times the size over the longer side, cut down to whole pixels. The
resampling is bilinear at each pixel's center, where three.js leaves it
to the canvas, so the pixels can differ.

**Where this port differs.** A texture file is
named for the texture's id, as three.js names it for its source's id.
Each file of the archive starts at a multiple of 64 bytes, as USDZ
asks. three.js pads each file by a count that is right only for the
first file. A geometry that is not whole triangles is refused. three.js
throws a `RangeError` for it.

Before 0.186, three.js wrote a reader's `inputs:varname` and a transform's
`inputs:in` as a `token`, and a normal map without a scale and a bias.
OpenUSD's validators report each one. This port writes what 0.188 writes:
a `string`, a `float2`, and a scale and a bias that turn a byte from 0 to 1
into a normal from -1 to 1.
"""

from cameras.orthographic_camera import OrthographicCamera
from cameras.perspective_camera import PerspectiveCamera
from core.assets import Assets
from core.buffer_attribute import BufferAttribute
from core.buffer_geometry import COLOR, NORMAL, POSITION, BufferGeometry
from core.geometry_store import GeometryId
from core.object3d import NO_PARENT, NodeId, Object3D
from core.ordinal import require_index_in_count, require_valid, require_positive
from core.scene import Scene
from core.search import first_match
from exporters.gltf import gltf_pixels
from loaders.js_text import is_js_word
from loaders.js_number import (
    js_float32_text,
    js_number_text,
    js_to_fixed,
    js_to_precision,
    srgb_to_linear,
)
from loaders.object_loader import ObjectCameras
from loaders.zip import ZIP_STORED, ZipEntry, zip_archive
from materials.material import (
    NO_TEXTURE,
    PHYSICAL,
    STANDARD,
    Material,
    MaterialId,
)
from math.matrix4 import Matrix4
from math.vector3 import Vector3
from render.framebuffer import Color, Framebuffer
from exporters.common import resized_image
from render.png_compress import encode_compressed
from render.srgb import SRGB
from render.texture import CLAMP, MIRROR, REPEAT, Texture, Wrap
from render.texture_store import TextureId
from std.math import cos, pi, sin, tan
from units.si import DEGREE, METER, MILLIMETER

# The significant digits of a vertex value: three.js's `PRECISION`.
comptime _PRECISION = 7


struct UsdzOptions(Copyable, Movable):
    """The options of three.js's `USDZExporter.parseAsync`."""

    # `ar.anchoring.type`: `plane`, `image`, `face` or `none`.
    var anchoring_type: String
    # `ar.planeAnchoring.alignment`: `horizontal`, `vertical` or `any`.
    var plane_alignment: String
    # Write the two anchoring properties on the scene.
    var include_anchoring_properties: Bool
    # Leave out a hidden node and all under it.
    var only_visible: Bool
    # Write texture transforms the way AR Quick Look reads them.
    var quick_look_compatible: Bool
    # The longest side a texture is written at, three.js's
    # `maxTextureSize`. A larger one is scaled down to it, keeping its
    # shape.
    var max_texture_size: Int

    def __init__(out self):
        """Take three.js's defaults."""
        self.anchoring_type = "plane"
        self.plane_alignment = "horizontal"
        self.include_anchoring_properties = True
        self.only_visible = True
        self.quick_look_compatible = False
        self.max_texture_size = 1024


@fieldwise_init
struct _Property(Copyable, Movable):
    """A property line and the metadata lines under it."""

    var text: String
    var metadata: List[String]


struct _UsdNode(Copyable, Movable):
    """three.js's `USDNode`: a `def` with metadata, properties and
    children, written as text."""

    var name: String
    var type: String
    var metadata_keys: List[String]
    # A metadata value. When the entry's `metadata_lines` are not empty,
    # they are written in braces instead.
    var metadata_values: List[String]
    var metadata_lines: List[List[String]]
    var properties: List[_Property]
    # Each child's text at indent zero. A struct cannot hold a list of
    # itself, and a child's text at a deeper indent is its text with tabs
    # in front of each line that is not empty.
    var children: List[String]

    def __init__(out self, name: String, type: String = ""):
        """Start a node with nothing in it."""
        self.name = name
        self.type = type
        self.metadata_keys = List[String]()
        self.metadata_values = List[String]()
        self.metadata_lines = List[List[String]]()
        self.properties = List[_Property]()
        self.children = List[String]()

    def add_metadata(mut self, key: String, value: String):
        """Add a metadata entry of one value."""
        self.metadata_keys.append(key)
        self.metadata_values.append(value)
        self.metadata_lines.append(List[String]())

    def add_metadata_lines(mut self, key: String, var lines: List[String]):
        """Add a metadata entry of lines in braces."""
        self.metadata_keys.append(key)
        self.metadata_values.append("")
        self.metadata_lines.append(lines^)

    def add_property(
        mut self, text: String, var metadata: List[String] = List[String]()
    ):
        """Add a property, with metadata lines or none."""
        self.properties.append(_Property(text, metadata^))

    def add_child(mut self, child: _UsdNode):
        """Add a node under this one."""
        self.children.append(child.text())

    def text(self, indent: Int = 0) -> String:
        """Return the node as three.js's `toString` writes it."""
        var pad = "\t" * indent
        var meta = String()
        if len(self.metadata_keys) > 0:
            var lines = List[String]()
            # There is metadata here. The loop always runs.
            for i in range(len(self.metadata_keys)):  # pragma: no branch
                var entry: String
                if len(self.metadata_lines[i]) > 0:
                    entry = self.metadata_keys[i] + " = {"
                    # There are lines here. The loop always runs.
                    for line in self.metadata_lines[i]:  # pragma: no branch
                        entry += "\n" + pad + "\t\t" + line
                    entry += "\n" + pad + "\t}"
                else:
                    entry = (
                        self.metadata_keys[i] + " = " + self.metadata_values[i]
                    )
                lines.append(pad + "\t" + entry)
            meta = " (\n" + "\n".join(lines) + "\n" + pad + ")"
        var body = List[String]()
        for p in self.properties:
            var line = pad + "\t" + p.text
            if len(p.metadata) > 0:
                var inner = List[String]()
                # There is metadata here. The loop always runs.
                for m in p.metadata:  # pragma: no branch
                    inner.append(pad + "\t\t" + m)
                line += " (\n" + "\n".join(inner) + "\n" + pad + "\t)"
            body.append(line)
        if len(self.children) > 0 and len(self.properties) > 0:
            body.append("")
        for i in range(len(self.children)):
            body.append(_indented(self.children[i], "\t" * (indent + 1)))
            if i < len(self.children) - 1:
                body.append("")
        var kind = self.type + " " if self.type.byte_length() > 0 else ""
        return (
            pad
            + "def "
            + kind
            + '"'
            + self.name
            + '"'
            + meta
            + "\n"
            + pad
            + "{\n"
            + "\n".join(body)
            + "\n"
            + pad
            + "}"
        )


def _indented(text: String, pad: String) -> String:
    """Return text with `pad` in front of each line that is not empty."""
    var lines = List[String]()
    # A text has one line or more. The loop always runs.
    for line in text.split("\n"):  # pragma: no branch
        if line.byte_length() > 0:
            lines.append(pad + String(line))
        else:
            lines.append(String())
    return "\n".join(lines)


def usda_header() -> String:
    """Return the layer header that three.js writes at the top of each
    `.usda` file.

    Returns:
        The header, with its last new line.
    """
    return (
        "#usda 1.0\n(\n\tcustomLayerData = {\n\t\tstring creator ="
        ' "Three.js USDZExporter"\n\t}\n\tdefaultPrim = "Root"\n\t'
        'metersPerUnit = 1\n\tupAxis = "Y"\n)\n'
    )


def usd_name(name: String, fallback: String) -> String:
    """Return a name as three.js's `getName` cleans it, before a clash.

    Args:
        name: The node's name.
        fallback: `Object` or `Camera`, for a name with nothing left.

    Returns:
        The name with only `A-Z`, `a-z`, `0-9` and `_`, and a `_` in
        front of a digit.
    """
    var out = String()
    for b in name.as_bytes():
        var keep = is_js_word(b)
        if keep:
            out += chr(Int(b))
    if out.byte_length() == 0:
        return fallback
    # Every byte kept is `0` or above, so a digit is one up to `9`.
    if out.as_bytes()[0] <= 57:
        return "_" + out
    return out


def _js(value: Float32) raises -> Float64:
    """Return the double that the shortest text of a `Float32` spells:
    the number three.js holds when the scene said that text."""
    return Float64(js_float32_text(value))


def _f(value: Float32) raises -> String:
    """Return a `Float32` as three.js writes the double it holds."""
    return js_float32_text(value)


def _matrix(m: Matrix4) raises -> String:
    """Return three.js's `buildMatrix`: four rows of the column-major
    elements."""
    var rows = List[String]()
    # Four rows. The loop always runs.
    for r in range(4):  # pragma: no branch
        var items = List[String]()
        # Four columns. The loop always runs.
        for c in range(4):  # pragma: no branch
            items.append(_f(m.elements[r * 4 + c]))
        rows.append("(" + ", ".join(items) + ")")
    return "( " + ", ".join(rows) + " )"


def _channels(c: Color) raises -> List[String]:
    """Return the three linear channels that three.js's `setHex` of a
    color holds, as three.js writes them."""
    return [
        js_number_text(srgb_to_linear(c.r)),
        js_number_text(srgb_to_linear(c.g)),
        js_number_text(srgb_to_linear(c.b)),
    ]


def _color(c: Color) raises -> String:
    """Return three.js's `buildColor`."""
    return "(" + ", ".join(_channels(c)) + ")"


def _color4(r: String, g: String, b: String) -> String:
    """Return three.js's `buildColor4`."""
    return "(" + r + ", " + g + ", " + b + ", 1)"


def _vector3s(attribute: BufferAttribute) raises -> String:
    """Return three.js's `buildVector3Array` of an attribute."""
    var items = List[String]()
    for i in range(attribute.count()):
        var parts = List[String]()
        # Three values. The loop always runs.
        for k in range(3):  # pragma: no branch
            parts.append(
                js_to_precision(Float64(attribute.component(i, k)), _PRECISION)
            )
        items.append("(" + ", ".join(parts) + ")")
    return ", ".join(items)


def _vector2s(attribute: BufferAttribute) raises -> String:
    """Return three.js's `buildVector2Array`: `y` flipped, after it is cut
    to seven digits."""
    var items = List[String]()
    for i in range(attribute.count()):
        var x = js_to_precision(Float64(attribute.component(i, 0)), _PRECISION)
        var y = js_to_precision(Float64(attribute.component(i, 1)), _PRECISION)
        items.append("(" + x + ", " + js_number_text(1 - Float64(y)) + ")")
    return ", ".join(items)


def usda_geometry(
    geometry: BufferGeometry, flat_shading: Bool = False
) raises -> String:
    """Return a geometry's `.usda` file, as three.js writes it: the header
    and its `buildMeshObject`.

    Args:
        geometry: The geometry. It needs `position`.
        flat_shading: Write no normals, so a renderer shades each face
            flat.

    Returns:
        The file's text.

    Raises:
        Error: If the geometry has no `position`, or its triangles are not
            whole.
    """
    var node = _UsdNode("Geometry")
    node.add_child(_mesh_node(geometry, flat_shading))
    return usda_header() + "\n" + node.text()


def _mesh_node(
    geometry: BufferGeometry, flat_shading: Bool = False
) raises -> _UsdNode:
    """Return three.js's `buildMeshNode` of a geometry, without groups.

    Raises:
        Error: If the geometry has no `position`, or its triangles are not
            whole.
    """
    if not geometry.has_attribute(String(POSITION)):
        raise Error("USDZ: a geometry needs a position attribute")
    var position = geometry.clone_attribute(String(POSITION))
    var count = position.count()
    var indexed = len(geometry.index) > 0
    var corners = len(geometry.index) if indexed else count
    if corners % 3 != 0:
        raise Error(
            "USDZ: a geometry must be whole triangles, not "
            + String(corners)
            + " corners"
        )
    var mesh = _UsdNode("Geometry", "Mesh")
    var threes = List[String]()
    var indices = List[String]()
    for i in range(corners):
        if i % 3 == 0:
            threes.append("3")
        indices.append(String(geometry.index[i] if indexed else i))
    mesh.add_property("int[] faceVertexCounts = [" + ", ".join(threes) + "]")
    mesh.add_property("int[] faceVertexIndices = [" + ", ".join(indices) + "]")
    var vertex: List[String] = ['interpolation = "vertex"']
    if not flat_shading:
        var normals: String
        if geometry.has_attribute(String(NORMAL)):
            normals = _vector3s(geometry.clone_attribute(String(NORMAL)))
        else:
            var zeros = List[String]()
            for _ in range(count):
                zeros.append("(0, 0, 0)")
            normals = ", ".join(zeros)
        mesh.add_property(
            "normal3f[] normals = [" + normals + "]", vertex.copy()
        )
    mesh.add_property("point3f[] points = [" + _vector3s(position) + "]")
    # Four sets of coordinates. The loop always runs.
    for i in range(4):  # pragma: no branch
        var suffix = String(i) if i > 0 else ""
        if geometry.has_attribute("uv" + suffix):
            mesh.add_property(
                "texCoord2f[] primvars:st"
                + suffix
                + " = ["
                + _vector2s(geometry.clone_attribute("uv" + suffix))
                + "]",
                vertex.copy(),
            )
    if geometry.has_attribute(String(COLOR)):
        mesh.add_property(
            "color3f[] primvars:displayColor = ["
            + _vector3s(geometry.clone_attribute(String(COLOR)))
            + "]",
            vertex.copy(),
        )
    mesh.add_property('uniform token subdivisionScheme = "none"')
    return mesh^


def _add_subsets(
    mut mesh: _UsdNode, geometry: BufferGeometry, materials: List[MaterialId]
) raises:
    """Add a `GeomSubset` to a mesh for each group of its geometry: the
    group's faces and the material they wear. A group whose material is
    past the end of the list is left out, as three.js leaves it."""
    var slots = len(geometry.index)
    if slots == 0:
        slots = geometry.vertex_count()
    for i in range(len(geometry.groups)):
        var group = geometry.groups[i]
        if group.material_index.value >= len(materials):
            continue
        var first = group.start // 3
        var last = slots // 3
        if not group.is_open():
            last = min(first + group.count // 3, last)
        var faces = List[String]()
        for face in range(first, last):
            faces.append(String(face))
        var subset = _UsdNode("subset_" + String(i), "GeomSubset")
        subset.add_metadata("prepend apiSchemas", '["MaterialBindingAPI"]')
        subset.add_property('uniform token elementType = "face"')
        subset.add_property('uniform token familyName = "materialBind"')
        subset.add_property("int[] indices = [" + ", ".join(faces) + "]")
        subset.add_property(_binding(materials[group.material_index.value]))
        mesh.add_child(subset)


def _binding(material: MaterialId) -> String:
    """Return the property that binds a material."""
    return (
        "rel material:binding = </Materials/Material_"
        + String(material.value)
        + ">"
    )


def _wrap_name(wrap: Wrap) raises -> String:
    """Return three.js's `WRAPPINGS` of a wrap."""
    if wrap == REPEAT:
        return "repeat"
    if wrap == CLAMP:
        return "clamp"
    if wrap == MIRROR:
        return "mirror"
    raise Error("USDZ: a texture's wrap is none of the three")


struct _Exporter(Movable):
    """What three.js's `parseAsync` keeps as it goes: the names used, the
    geometry files, the materials and the textures."""

    var names: List[String]
    # The name of each geometry's file, `Geometry_3` or `Geometry_3_flat`,
    # and its text.
    var geometry_names: List[String]
    var geometry_files: List[String]
    var materials: List[Int]
    var textures: List[Int]
    var options: UsdzOptions

    def __init__(out self, var options: UsdzOptions):
        """Start with nothing written."""
        self.names = List[String]()
        self.geometry_names = List[String]()
        self.geometry_files = List[String]()
        self.materials = List[Int]()
        self.textures = List[Int]()
        self.options = options^

    def name(mut self, node: NodeId, name: String, fallback: String) -> String:
        """Return three.js's `getName`, and keep it as used.

        A name in use takes the node's id, as three.js's takes the
        object's. Here one node can carry several meshes and cameras, so
        a name still in use then takes a count as well: sibling prims must
        have different names.
        """
        var out = usd_name(name, fallback)
        if first_match(self.names, out) >= 0:
            var base = out + "_" + String(node.value)
            out = base
            var count = 0
            while first_match(self.names, out) >= 0:
                count += 1
                out = base + "_" + String(count)
        self.names.append(out)
        return out

    def xform(
        mut self, node: NodeId, name: String, placed: Object3D
    ) raises -> _UsdNode:
        """Return three.js's `buildXform`."""
        var out = _UsdNode(self.name(node, name, "Object"), "Xform")
        _place(out, placed)
        return out^

    def mesh(
        mut self,
        node: NodeId,
        name: String,
        placed: Object3D,
        mesh: _Drawn,
        assets: Assets,
    ) raises -> _UsdNode:
        """Return three.js's `buildMesh`: a reference to the geometry's file
        for one material, and the geometry itself, with a `GeomSubset` for
        each group, for more than one."""
        var flat = True
        # One material, or a list that is not empty: the loop always runs.
        for id in mesh.materials:  # pragma: no branch
            flat = flat and assets.materials.get(id).flat_shading
            if first_match(self.materials, id.value) < 0:
                self.materials.append(id.value)
        var out = self.xform(node, name, placed)
        ref geometry = assets.geometries.get(mesh.geometry)
        if len(mesh.materials) > 1:
            var shape = _mesh_node(geometry, flat)
            _add_subsets(shape, geometry, mesh.materials)
            out.add_child(shape)
            return out^
        # A flat material's file has no normals, so it has a name of its own.
        var file = "Geometry_" + String(mesh.geometry.value)
        if flat:
            file += "_flat"
        if first_match(self.geometry_names, file) < 0:
            self.geometry_names.append(file)
            self.geometry_files.append(usda_geometry(geometry, flat))
        out.add_metadata(
            "prepend references",
            "@./geometries/" + file + ".usda@</Geometry>",
        )
        out.add_metadata("prepend apiSchemas", '["MaterialBindingAPI"]')
        out.add_property(_binding(mesh.materials[0]))
        return out^

    def _camera(
        mut self,
        node: NodeId,
        name: String,
        placed: Object3D,
        projection: String,
        near: Float32,
        far: Float32,
    ) raises -> _UsdNode:
        """Return the transform, projection and clipping of a camera."""
        var out = _UsdNode(self.name(node, name, "Camera"), "Camera")
        _place(out, placed)
        out.add_property('token projection = "' + projection + '"')
        out.add_property(
            "float2 clippingRange = ("
            + js_to_precision(_js(near), _PRECISION)
            + ", "
            + js_to_precision(_js(far), _PRECISION)
            + ")"
        )
        return out^

    def perspective(
        mut self,
        node: NodeId,
        name: String,
        placed: Object3D,
        camera: PerspectiveCamera,
    ) raises -> _UsdNode:
        """Return three.js's `buildCamera` for a perspective camera. USD has
        no zoom, so the focal length carries it."""
        var out = self._camera(
            node,
            name,
            placed,
            "perspective",
            Float32(camera.near.to(METER)),
            Float32(camera.far.to(METER)),
        )
        var aspect = _js(camera.aspect)
        var gauge = _js(Float32(camera.film_gauge.to(MILLIMETER)))
        var height = gauge / max(aspect, 1.0)
        out.add_property(
            "float horizontalAperture = "
            + js_to_precision(gauge * min(aspect, 1.0), _PRECISION)
        )
        out.add_property(
            "float verticalAperture = " + js_to_precision(height, _PRECISION)
        )
        var fov = _js(Float32(camera.fov.to(DEGREE)))
        var focal = 0.5 * height / tan(pi / 180 * 0.5 * fov)
        focal *= _js(camera.zoom)
        out.add_property(
            "float focalLength = " + js_to_precision(focal, _PRECISION)
        )
        out.add_property(
            "float focusDistance = "
            + js_to_precision(_js(Float32(camera.focus.to(METER))), _PRECISION)
        )
        return out^

    def orthographic(
        mut self,
        node: NodeId,
        name: String,
        placed: Object3D,
        camera: OrthographicCamera,
    ) raises -> _UsdNode:
        """Return three.js's `buildCamera` for an orthographic camera: the
        size the zoom leaves, and where the middle of the box is when it is
        not on the axis. USD counts both in tenths of a unit."""
        var out = self._camera(
            node,
            name,
            placed,
            "orthographic",
            Float32(camera.near.to(METER)),
            Float32(camera.far.to(METER)),
        )
        var left = _js(Float32(camera.left.to(METER)))
        var right = _js(Float32(camera.right.to(METER)))
        var top = _js(Float32(camera.top.to(METER)))
        var bottom = _js(Float32(camera.bottom.to(METER)))
        var zoom = _js(camera.zoom)
        var wide = (right - left) / zoom * 10
        var tall = (top - bottom) / zoom * 10
        out.add_property(
            "float horizontalAperture = " + js_to_precision(wide, _PRECISION)
        )
        out.add_property(
            "float verticalAperture = " + js_to_precision(tall, _PRECISION)
        )
        if left + right != 0:
            out.add_property(
                "float horizontalApertureOffset = "
                + js_to_precision((right + left) / 2 * 10, _PRECISION)
            )
        if top + bottom != 0:
            out.add_property(
                "float verticalApertureOffset = "
                + js_to_precision((top + bottom) / 2 * 10, _PRECISION)
            )
        return out^

    def texture_nodes(
        mut self,
        mut parent: _UsdNode,
        material: Material,
        material_id: Int,
        id: TextureId,
        map_type: String,
        color: String,
        assets: Assets,
    ) raises:
        """Add three.js's `buildTextureNodes`: a primvar reader, a 2D
        transform and a texture, with a scale when `color` is not empty.
        A `normal` texture has the scale and the bias of a normal map.
        """
        ref texture = assets.textures.get(id)
        require_valid(
            texture.channel.is_valid(), "USDZ: a texture's channel is not valid"
        )
        var wrap_s = _wrap_name(texture.wrap_s)
        var wrap_t = _wrap_name(texture.wrap_t)
        if first_match(self.textures, id.value) < 0:
            self.textures.append(id.value)
        var uv = "st"
        if texture.channel.value > 0:
            uv += String(texture.channel.value)
        var path = "</Materials/Material_" + String(material_id) + "/"
        var rx = _js(texture.repeat.x)
        var ry = _js(texture.repeat.y)
        var ox = _js(texture.offset.x)
        var oy = _js(texture.offset.y)
        var rotation = _js(Float32(texture.rotation.value))
        var sx = sin(rotation)
        var cy = cos(rotation)
        oy = 1 - oy - ry
        if self.options.quick_look_compatible:
            ox = ox / rx
            oy = oy / ry
            ox += sx / rx
            oy += cy - 1
        else:
            ox += sx * rx
            oy += (1 - cy) * ry
        var reader = _UsdNode("PrimvarReader_" + map_type, "Shader")
        reader.add_property('uniform token info:id = "UsdPrimvarReader_float2"')
        reader.add_property("float2 inputs:fallback = (0.0, 0.0)")
        reader.add_property('string inputs:varname = "' + uv + '"')
        reader.add_property("float2 outputs:result")
        var transform = _UsdNode("Transform2d_" + map_type, "Shader")
        transform.add_property('uniform token info:id = "UsdTransform2d"')
        transform.add_property(
            "float2 inputs:in.connect = "
            + path
            + "PrimvarReader_"
            + map_type
            + ".outputs:result>"
        )
        transform.add_property(
            "float inputs:rotation = "
            + js_to_fixed(rotation * (180 / pi), _PRECISION)
        )
        transform.add_property(
            "float2 inputs:scale = ("
            + js_number_text(rx)
            + ", "
            + js_number_text(ry)
            + ")"
        )
        transform.add_property(
            "float2 inputs:translation = ("
            + js_number_text(ox)
            + ", "
            + js_number_text(oy)
            + ")"
        )
        transform.add_property("float2 outputs:result")
        var node = _UsdNode(
            "Texture_" + String(id.value) + "_" + map_type, "Shader"
        )
        node.add_property('uniform token info:id = "UsdUVTexture"')
        node.add_property(
            "asset inputs:file = @" + _texture_file(id.value, texture) + "@"
        )
        node.add_property(
            "float2 inputs:st.connect = "
            + path
            + "Transform2d_"
            + map_type
            + ".outputs:result>"
        )
        if color.byte_length() > 0:
            node.add_property("float4 inputs:scale = " + color)
        if map_type == "normal":
            # A normal is from -1 to 1 and a byte reads as 0 to 1, so the
            # texture is scaled and moved. Only the x of the normal scale
            # is used, as in three.js.
            var strength = _js(material.normal_scale.x)
            var double = js_number_text(2 * strength)
            var less = js_number_text(-strength)
            node.add_property(
                "float4 inputs:scale = (" + double + ", " + double + ", 2, 1)"
            )
            node.add_property(
                "float4 inputs:bias = (" + less + ", " + less + ", -1, 0)"
            )
        var space = "sRGB" if texture.color_space == SRGB else "raw"
        node.add_property('token inputs:sourceColorSpace = "' + space + '"')
        node.add_property('token inputs:wrapS = "' + wrap_s + '"')
        node.add_property('token inputs:wrapT = "' + wrap_t + '"')
        node.add_property("float outputs:r")
        node.add_property("float outputs:g")
        node.add_property("float outputs:b")
        node.add_property("float3 outputs:rgb")
        if material.transparent or material.alpha_test > 0:
            node.add_property("float outputs:a")
        parent.add_child(reader)
        parent.add_child(transform)
        parent.add_child(node)

    def scalar(
        mut self,
        mut out: _UsdNode,
        mut surface: _UsdNode,
        material: Material,
        id: Int,
        map: TextureId,
        value: Float32,
        input: String,
        channel: String,
        assets: Assets,
    ) raises:
        """Add a one-number input: its map, scaled by the number, or the
        number."""
        if map == NO_TEXTURE:
            surface.add_property("float inputs:" + input + " = " + _f(value))
            return
        surface.add_property(
            "float inputs:"
            + input
            + ".connect = </Materials/Material_"
            + String(id)
            + "/Texture_"
            + String(map.value)
            + "_"
            + input
            + ".outputs:"
            + channel
            + ">"
        )
        var v = _f(value)
        self.texture_nodes(
            out, material, id, map, input, _color4(v, v, v), assets
        )

    def material(mut self, id: Int, assets: Assets) raises -> _UsdNode:
        """Return three.js's `buildMaterial`."""
        var material = assets.materials.get(MaterialId(id))
        var name = "Material_" + String(id)
        var out = _UsdNode(name, "Material")
        var path = "</Materials/" + name + "/Texture_"
        var surface = _UsdNode("PreviewSurface", "Shader")
        surface.add_property('uniform token info:id = "UsdPreviewSurface"')
        if material.map != NO_TEXTURE:
            var texture = (
                path + String(material.map.value) + "_diffuse.outputs:"
            )
            surface.add_property(
                "color3f inputs:diffuseColor.connect = " + texture + "rgb>"
            )
            if material.transparent:
                surface.add_property(
                    "float inputs:opacity.connect = " + texture + "a>"
                )
            elif material.alpha_test > 0:
                surface.add_property(
                    "float inputs:opacity.connect = " + texture + "a>"
                )
                surface.add_property(
                    "float inputs:opacityThreshold = " + _f(material.alpha_test)
                )
            var c = _channels(material.color)
            self.texture_nodes(
                out,
                material,
                id,
                material.map,
                "diffuse",
                _color4(c[0], c[1], c[2]),
                assets,
            )
        else:
            surface.add_property(
                "color3f inputs:diffuseColor = " + _color(material.color)
            )
        var k = _js(material.emissive_intensity)
        var e = material.emissive
        var glow: List[String] = [
            js_number_text(srgb_to_linear(e.r) * k),
            js_number_text(srgb_to_linear(e.g) * k),
            js_number_text(srgb_to_linear(e.b) * k),
        ]
        if material.emissive_map != NO_TEXTURE:
            surface.add_property(
                "color3f inputs:emissiveColor.connect = "
                + path
                + String(material.emissive_map.value)
                + "_emissive.outputs:rgb>"
            )
            self.texture_nodes(
                out,
                material,
                id,
                material.emissive_map,
                "emissive",
                _color4(glow[0], glow[1], glow[2]),
                assets,
            )
        elif material.emissive.hex() > 0:
            surface.add_property(
                "color3f inputs:emissiveColor = (" + ", ".join(glow) + ")"
            )
        if material.normal_map != NO_TEXTURE:
            surface.add_property(
                "normal3f inputs:normal.connect = "
                + path
                + String(material.normal_map.value)
                + "_normal.outputs:rgb>"
            )
            self.texture_nodes(
                out, material, id, material.normal_map, "normal", "", assets
            )
        if material.ao_map != NO_TEXTURE:
            surface.add_property(
                "float inputs:occlusion.connect = "
                + path
                + String(material.ao_map.value)
                + "_occlusion.outputs:r>"
            )
            var a = _f(material.ao_map_intensity)
            self.texture_nodes(
                out,
                material,
                id,
                material.ao_map,
                "occlusion",
                _color4(a, a, a),
                assets,
            )
        self.scalar(
            out,
            surface,
            material,
            id,
            material.roughness_map,
            material.roughness,
            "roughness",
            "g",
            assets,
        )
        self.scalar(
            out,
            surface,
            material,
            id,
            material.metalness_map,
            material.metalness,
            "metallic",
            "b",
            assets,
        )
        if material.alpha_map != NO_TEXTURE:
            surface.add_property(
                "float inputs:opacity.connect = "
                + path
                + String(material.alpha_map.value)
                + "_opacity.outputs:r>"
            )
            surface.add_property("float inputs:opacityThreshold = 0.0001")
            self.texture_nodes(
                out, material, id, material.alpha_map, "opacity", "", assets
            )
        else:
            surface.add_property(
                "float inputs:opacity = " + _f(material.opacity)
            )
        if material.kind == PHYSICAL:
            self.scalar(
                out,
                surface,
                material,
                id,
                material.clearcoat_map,
                material.clearcoat,
                "clearcoat",
                "r",
                assets,
            )
            self.scalar(
                out,
                surface,
                material,
                id,
                material.clearcoat_roughness_map,
                material.clearcoat_roughness,
                "clearcoatRoughness",
                "g",
                assets,
            )
            surface.add_property("float inputs:ior = " + _f(material.ior))
        surface.add_property("int inputs:useSpecularWorkflow = 0")
        surface.add_property("token outputs:surface")
        out.add_child(surface)
        out.add_property(
            "token outputs:surface.connect = </Materials/"
            + name
            + "/PreviewSurface.outputs:surface>"
        )
        return out^


@fieldwise_init
struct _Drawn(Copyable, Movable):
    """A mesh, a skinned mesh or an instanced mesh: the geometry and the
    materials it draws with, which is all `buildMesh` reads."""

    var geometry: GeometryId
    # One, or the list the geometry's groups pick from.
    var materials: List[MaterialId]


def _matrix_of(node: Object3D) raises -> Matrix4:
    """Return a node's own matrix, three.js's `object.matrix`."""
    if node.matrix_auto_update:
        return node.local_matrix()
    return node.matrix


def _float3(v: Vector3) raises -> String:
    """Return three numbers as a USD tuple, each three.js's
    `toPrecision(PRECISION)`."""
    return (
        "("
        + js_to_precision(_js(v.x), _PRECISION)
        + ", "
        + js_to_precision(_js(v.y), _PRECISION)
        + ", "
        + js_to_precision(_js(v.z), _PRECISION)
        + ")"
    )


def _place(mut out: _UsdNode, node: Object3D) raises:
    """Write a node's transform, three.js's `addTransformProperties`: one
    matrix, or the separate operations about a `pivot`."""
    if not node.pivot:
        out.add_property(
            "matrix4d xformOp:transform = " + _matrix(_matrix_of(node))
        )
        out.add_property('uniform token[] xformOpOrder = ["xformOp:transform"]')
        return
    var parts = node.copy()
    if not node.matrix_auto_update:
        # The matrix is what the caller set, so the parts come from it.
        parts.set_from_matrix(node.matrix)
    out.add_property("float3 xformOp:translate = " + _float3(parts.position))
    out.add_property(
        "float3 xformOp:translate:pivot = " + _float3(node.pivot.value())
    )
    var q = parts.quaternion
    out.add_property(
        "quatf xformOp:orient = ("
        + js_to_precision(_js(q.w), _PRECISION)
        + ", "
        + js_to_precision(_js(q.x), _PRECISION)
        + ", "
        + js_to_precision(_js(q.y), _PRECISION)
        + ", "
        + js_to_precision(_js(q.z), _PRECISION)
        + ")"
    )
    out.add_property("float3 xformOp:scale = " + _float3(parts.scale))
    out.add_property(
        'uniform token[] xformOpOrder = ["xformOp:translate",'
        ' "xformOp:translate:pivot", "xformOp:orient", "xformOp:scale",'
        ' "!invert!xformOp:translate:pivot"]'
    )


struct UsdzFiles(Movable):
    """The files of a USDZ archive, in the order three.js writes them."""

    var names: List[String]
    var data: List[List[UInt8]]

    def __init__(out self):
        """Start with no files."""
        self.names = List[String]()
        self.data = List[List[UInt8]]()

    def add(mut self, name: String, var data: List[UInt8]):
        """Add a file.

        Args:
            name: Its path in the archive.
            data: Its bytes.
        """
        self.names.append(name)
        self.data.append(data^)

    def text(self, name: String) raises -> String:
        """Return a `.usda` file's text.

        Args:
            name: The file's path, such as `model.usda`.

        Returns:
            The text.

        Raises:
            Error: If there is no such file, or its bytes are not UTF-8.
        """
        # There is always `model.usda`. The loop always runs.
        for i in range(len(self.names)):  # pragma: no branch
            if self.names[i] == name:
                return String(from_utf8=Span(self.data[i]))
        raise Error("USDZ: no file named " + name)


def _build(
    mut exporter: _Exporter,
    mut parent: _UsdNode,
    index: NodeId,
    scene: Scene,
    assets: Assets,
    cameras: ObjectCameras,
    meshes: List[List[_Drawn]],
) raises:
    """Add the nodes under `index` to `parent`: three.js's
    `buildHierarchy`."""
    for child in scene.children(index):
        var node = scene.get(child)
        if not node.visible and exporter.options.only_visible:
            continue
        ref carried = meshes[child.value]
        var perspective = List[Int]()
        for i in range(len(cameras.perspective)):
            if cameras.perspective[i].node == child:
                perspective.append(i)
        var orthographic = List[Int]()
        for i in range(len(cameras.orthographic)):
            if cameras.orthographic[i].node == child:
                orthographic.append(i)
        var things = len(carried) + len(perspective) + len(orthographic)
        var out: _UsdNode
        if things == 1 and len(carried) == 1:
            out = exporter.mesh(child, node.name, node, carried[0], assets)
        elif things == 1 and len(perspective) == 1:
            out = exporter.perspective(
                child, node.name, node, cameras.perspective[perspective[0]]
            )
        elif things == 1:
            out = exporter.orthographic(
                child,
                node.name,
                node,
                cameras.orthographic[orthographic[0]],
            )
        else:
            var group = exporter.xform(child, node.name, node)
            var still = Object3D()
            for m in carried:
                group.add_child(exporter.mesh(child, "", still, m, assets))
            for i in perspective:
                group.add_child(
                    exporter.perspective(
                        child, "", still, cameras.perspective[i]
                    )
                )
            for i in orthographic:
                group.add_child(
                    exporter.orthographic(
                        child, "", still, cameras.orthographic[i]
                    )
                )
            out = group^
        _build(exporter, out, child, scene, assets, cameras, meshes)
        parent.add_child(out)


def _file(
    mut meshes: List[List[_Drawn]], node: NodeId, var drawn: _Drawn
) raises:
    """File a mesh under its node, refusing a node the scene has not
    got."""
    require_index_in_count(
        node.value,
        len(meshes),
        "USDZ: a mesh names a node that is not in the scene",
    )
    meshes[node.value].append(drawn^)


def usdz_files(
    scene: Scene,
    assets: Assets,
    cameras: ObjectCameras = ObjectCameras(),
    options: UsdzOptions = UsdzOptions(),
) raises -> UsdzFiles:
    """Return the files of a scene's USDZ archive: `model.usda`, the
    geometry files and the textures.

    Args:
        scene: The scene. Its nodes are written by their own transforms.
        assets: Where its geometries, materials and textures are.
        cameras: The cameras that ride nodes of the scene.
        options: The options of three.js's `parseAsync`.

    Returns:
        The files, in the order three.js writes them.

    Raises:
        Error: If a mesh names a node, a geometry, a material or a
            texture that is not there, a geometry has no position or is
            not whole triangles, a texture is blank, holds floats, or
            has a wrap or a channel that is not valid, or
            `max_texture_size` is below one.
    """
    require_positive(
        options.max_texture_size, "USDZ: a max texture size must be one or more"
    )
    var count = scene.count()
    var meshes = List[List[_Drawn]](length=count, fill=List[_Drawn]())
    for mesh in scene.meshes:
        var worn = mesh.materials.copy()
        if not mesh.is_multi_material():
            worn = [mesh.material]
        _file(meshes, mesh.node, _Drawn(mesh.geometry, worn^))
    for mesh in scene.skinned_meshes:
        _file(meshes, mesh.node, _Drawn(mesh.geometry, [mesh.material]))
    for mesh in scene.instanced_meshes:
        _file(meshes, mesh.node, _Drawn(mesh.geometry, [mesh.material]))
    var exporter = _Exporter(options.copy())
    var top = _UsdNode("Scene", "Xform")
    top.add_metadata_lines(
        "customData",
        [
            "bool preliminary_collidesWithEnvironment = 0",
            'string sceneName = "Scene"',
        ],
    )
    top.add_metadata("sceneName", '"Scene"')
    if options.include_anchoring_properties:
        top.add_property(
            'token preliminary:anchoring:type = "'
            + options.anchoring_type
            + '"'
        )
        top.add_property(
            'token preliminary:planeAnchoring:alignment = "'
            + options.plane_alignment
            + '"'
        )
    _build(exporter, top, NO_PARENT, scene, assets, cameras, meshes)
    var scenes = _UsdNode("Scenes", "Scope")
    scenes.add_metadata("kind", '"sceneLibrary"')
    scenes.add_child(top)
    var root = _UsdNode("Root", "Xform")
    root.add_child(scenes)
    var materials = _UsdNode("Materials")
    for id in exporter.materials.copy():
        materials.add_child(exporter.material(id, assets))
    var files = UsdzFiles()
    var model = usda_header() + "\n" + root.text() + "\n\n" + materials.text()
    files.add("model.usda", List[UInt8](model.as_bytes()))
    for i in range(len(exporter.geometry_names)):
        files.add(
            "geometries/" + exporter.geometry_names[i] + ".usda",
            List[UInt8](exporter.geometry_files[i].as_bytes()),
        )
    for id in exporter.textures:
        ref texture = assets.textures.get(TextureId(id))
        var pixels = gltf_pixels(texture)
        var wide = texture.width
        var high = texture.height
        # three.js's `imageToCanvas`: both sides times the longest side's
        # share of `maxTextureSize`, never above one, and a canvas's size
        # is a whole number of pixels, cut down.
        var most = options.max_texture_size
        if max(wide, high) > most:
            var scale = Float64(most) / Float64(max(wide, high))
            wide = max(Int(Float64(texture.width) * scale), 1)
            high = max(Int(Float64(texture.height) * scale), 1)
            pixels = resized_image(
                pixels, texture.width, texture.height, wide, high
            )
        files.add(
            _texture_file(id, texture),
            encode_compressed(Framebuffer(wide, high, pixels^)),
        )
    return files^


def _texture_file(id: Int, texture: Texture) -> String:
    """Return a texture's file in the archive, named by its id and its
    `flip_y`, as three.js names it by its `flipY`."""
    var flip = "true" if texture.flip_y else "false"
    return "textures/Texture_" + String(id) + "_" + flip + ".png"


def export_usdz(
    scene: Scene,
    assets: Assets,
    cameras: ObjectCameras = ObjectCameras(),
    options: UsdzOptions = UsdzOptions(),
) raises -> List[UInt8]:
    """Return a scene as a USDZ archive, as three.js's `USDZExporter`
    writes it.

    Args:
        scene: The scene. Its nodes are written by their own transforms.
        assets: Where its geometries, materials and textures are.
        cameras: The cameras that ride nodes of the scene.
        options: The options of three.js's `parseAsync`.

    Returns:
        The archive: the files of `usdz_files`, stored, each at a
        multiple of 64 bytes.

    Raises:
        Error: Everything `usdz_files` raises.
    """
    var files = usdz_files(scene, assets, cameras, options)
    var entries = List[ZipEntry]()
    # There is always `model.usda`. The loop always runs.
    for i in range(len(files.names)):  # pragma: no branch
        entries.append(
            ZipEntry(files.names[i], ZIP_STORED, files.data[i].copy())
        )
    return zip_archive(entries, 64)
