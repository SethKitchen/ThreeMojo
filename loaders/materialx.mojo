# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""A MaterialX document's materials as node materials: three.js's
`MaterialXLoader`, `examples/jsm/loaders/MaterialXLoader.js` (r188).

A `surfacematerial` whose shader is a `standard_surface`, a `gltf_pbr` or an
`open_pbr_surface` becomes a `PHYSICAL` material, as three.js maps it to a
`MeshPhysicalNodeMaterial`. A `surface_unlit` becomes a `BASIC` one. Its
`displacementshader` moves the vertices. A document with no surface
material makes a `BASIC` material of each `nodegraph`, its `out` output the
color. Each node of a graph becomes the node program's node that three.js's
library maps it to. A node that a `nodedef` of the document declares, and a
`nodegraph` of the document implements, is that graph with the node's
inputs. An input that is left out takes the value of the MaterialX standard
library.

**Where this differs from three.js.**

- A surface input that is a value sets the material's own number. One
  that a graph drives becomes a node output: the color, the opacity, the
  roughness, the metalness, the occlusion, the glow and the normal, the
  node outputs this port has. Any other input that a graph drives is
  refused.
- In a surface, `position` and `normal` in object space read the world
  ones: a fragment here has no object space. For a mesh at the origin the
  two agree. In a displacement they read the object ones.
- A displacement that is a vector moves along the normal alone, as in
  three.js for a geometry with no tangents.
- The tangent and the bitangent are the ones that the texture coordinates
  give, as in three.js for a geometry with no tangents. A geometry's own
  tangents are not read, and neither has an object space.
- The `default` of a `geompropvalue` that names an attribute must be a
  value. One that a graph drives is refused.
- A transform from one space to another is refused, because a graph here
  has no model matrix. One whose two spaces are the same is read.
- The type, the interpolation and the counts of a ramp must be values.
- What three.js warns of and reads as zero is refused: a node it does not
  know, and a name that nothing has.
- `frame`, the unified noises, the hexagon tiles and the `gltf_` images
  are refused. So is a Worley noise whose `style` is not zero.
"""

from core.assets import Assets
from core.ordinal import require_non_negative
from loaders.file_path import confined_path, path_directory
from loaders.model_nodes import texture_from_file
from loaders.xml import XmlDocument, parse_xml
from materials.material import (
    BASIC,
    DOUBLE_SIDE,
    PHYSICAL,
    Material,
    MaterialId,
    custom_blending,
)
from materials.nodes import (
    AO_NODE,
    COLOR_NODE,
    EMISSIVE_NODE,
    MAX_LOOP_COUNT,
    METALNESS_NODE,
    NORMAL_NODE,
    OPACITY_NODE,
    POSITION_NODE,
    ROUGHNESS_NODE,
    NodeGraph,
    NodeRef,
    ValueType,
)
from render.blend import ONE_FACTOR, ONE_MINUS_SRC_ALPHA_FACTOR
from render.framebuffer import Color
from render.srgb import LINEAR, SRGB, linear_to_srgb
from render.texture import (
    CLAMP,
    COVERAGE,
    IGNORED,
    MIRROR,
    REPEAT,
    Texture,
    Wrap,
)
from render.texture_store import TextureId
from std.collections import Dict
from math.utils import clamp
from std.math import max, min, pi
from std.memory import OpaquePointer
from std.pathlib import Path
from units.si import METER, NANOMETER, RADIAN, Angle, Length


# The standard library's default of each input that `_Reader.library` and the
# surfaces read, from `MaterialXNodeInterfaceRegistry.js`: `name=value`, or
# `node.name=value` where one node differs. One number is every component. A
# value after an `@` is a geometric property.
comptime _DEFAULTS = (
    "in=0;in1=0;in2=0;in3=0;in4=0;in5=0;in6=0;in7=0;in8=0;in9=0;in10=0;iny=0;"
    "inx=1;low=0;high=1;amount=1;inlow=0;inhigh=1;outlow=0;outhigh=1;gamma=1;"
    "doclamp=0;pivot=0;fg=0;bg=0;mix=1;value=0;value1=1;value2=0;which=0;"
    "valuel=0;valuer=0;valuet=0;valueb=0;valuetl=0;valuetr=0;valuebl=0;"
    "valuebr=0;center=0.5;amplitude=1;lacunarity=2;diminish=0.5;jitter=1;"
    "min=0;max=1;seed=0;texcoord=@UV0;position=@Pobject;normal=@Nworld;"
    "viewdirection=@Vworld;faceforward=1;invert=0;default=0;scale=1;offset=0;"
    "rotate=0;ior=1;lumacoeffs=0.2722287,0.6740818,0.0536895;huelow=0;"
    "huehigh=1;saturationlow=0.825;saturationhigh=1;brightnesslow=1;"
    "brightnesshigh=1;uvtiling=1;uvoffset=0;realworldimagesize=1;"
    "realworldtilesize=1;upaxis=2;blend=1;color1=1;color2=0;radius=0.5;"
    "temperature=5000;reflectivity=0.944,0.776,0.373;"
    "edge_color=0.998,0.981,0.751;roughness=0;anisotropy=0;hue=0;"
    "saturation=1;lift=0;gain=1;contrast=1;contrastpivot=0.5;exposure=0;"
    "multiply.in2=1;divide.in2=1;modulo.in2=1;power.in2=1;safepower.in2=1;"
    "ln.in=1;contrast.pivot=0.5;mix.mix=0;hsvadjust.amount=0,1,1;"
    "rotate2d.amount=0;rotate3d.amount=0;rotate3d.axis=0,1,0;"
    "normalmap.in=0.5,0.5,1;height=0;tangent=@Tworld;bitangent=@Bworld;"
    "transformnormal.in=0,0,1;type=0;interpolation=1;num_intervals=2;"
    "interval_num=1;x=0;prev_color=0,0,0,1;interval1=0;interval2=1;"
    "interval3=1;interval4=1;interval5=1;interval6=1;interval7=1;"
    "interval8=1;interval9=1;interval10=1;ramp.color1=0,0,0,1;"
    "ramp_gradient.color1=0,0,0,1;ramp.color2=1;ramp_gradient.color2=1;"
    "color3=1;color4=1;color5=1;color6=1;color7=1;color8=1;color9=1;"
    "color10=1;"
    "octaves=3;style=0;operationorder=0;index=0;reflect.in=1,0,0;refract.in=1,0,0;place2d.texcoord=0;"
    "triplanarprojection.normal=@Nobject;circle.center=0;colorcorrect.in=1;"
    "unpremult.in=0,0,0,1;checkerboard.uvtiling=8;displacement=0;"
    # The surfaces.
    "emission_color=1;transmission=0;transmission_color=1;opacity=1;"
    "specular_color=1;specular_roughness=0.3;transmission_depth=0;"
    "surface_unlit.emission=1;emission=0;base=1;standard_surface.base_color=0.8;"
    "metalness=0;specular=1;standard_surface.specular_roughness=0.2;"
    "specular_IOR=1.5;specular_anisotropy=0;specular_rotation=0;sheen=0;"
    "standard_surface.sheen_color=1;standard_surface.sheen_roughness=0.3;"
    "coat=0;coat_color=1;standard_surface.coat_roughness=0.1;"
    "thin_film_thickness=0;thin_film_IOR=1.5;"
    "gltf_pbr.base_color=1;metallic=1;gltf_pbr.roughness=1;occlusion=1;"
    "gltf_pbr.ior=1.5;alpha=1;alpha_mode=0;alpha_cutoff=0.5;iridescence=0;"
    "iridescence_ior=1.3;iridescence_thickness=100;sheen_color=0;"
    "sheen_roughness=0;clearcoat=0;clearcoat_roughness=0;emissive=0;"
    "emissive_strength=1;thickness=0;attenuation_color=1;"
    "anisotropy_strength=0;anisotropy_rotation=0;dispersion=0;"
    "base_weight=1;open_pbr_surface.base_color=0.8;base_metalness=0;"
    "specular_weight=1;specular_ior=1.5;specular_roughness_anisotropy=0;"
    "transmission_weight=0;transmission_dispersion_scale=0;"
    "transmission_dispersion_abbe_number=20;fuzz_weight=0;fuzz_color=1;"
    "fuzz_roughness=0.5;coat_weight=0;coat_roughness=0;coat_ior=1.6;"
    "thin_film_weight=0;open_pbr_surface.thin_film_thickness=0.5;"
    "thin_film_ior=1.4;emission_luminance=0;geometry_opacity=1;"
    "geometry_thin_walled=0"
)

# The origin of a pointer that lives only while a resolver is called.
comptime _Untracked = UntrackedOrigin[mut=True]

# How far a number can be from one that three.js leaves out.
comptime _NEAR = Float32(1e-6)


def _defaults() raises -> Dict[String, String]:
    """Return `_DEFAULTS` by name."""
    var found = Dict[String, String]()
    for entry in String(_DEFAULTS).split(";"):  # pragma: no branch
        var parts = entry.split("=")
        found[String(parts[0])] = String(parts[1])
    return found^


@fieldwise_init
struct MaterialXMaterials(Movable):
    """What a MaterialX document holds: each material's name and its id in
    the store, three.js's `{ materials }` keyed by name."""

    var names: List[String]
    var ids: List[MaterialId]


def _byte(value: Float32) -> UInt8:
    """Return a linear channel as the sRGB byte a material keeps."""
    var held = clamp(value, 0, 1)
    return UInt8(Int(linear_to_srgb(held) * 255 + 0.5))


def _prefix(width: Int) -> String:
    """Return the first `width` of `xyzw`."""
    if width == 1:
        return "x"
    if width == 2:
        return "xy"
    return "xyz"


def _width(type: String) -> Int:
    """Return how many floats a MaterialX type holds, or zero for one this
    port does not read."""
    if type == "float" or type == "integer" or type == "boolean":
        return 1
    if type == "vector2":
        return 2
    if type == "vector3" or type == "color3":
        return 3
    if type == "vector4" or type == "color4":
        return 4
    return 0


def _matrix_size(type: String) -> Int:
    """Return how many columns a MaterialX matrix type has, or zero for a
    type that is not a matrix."""
    if type == "matrix33":
        return 3
    if type == "matrix44":
        return 4
    return 0


def _channel(port: String) -> Int:
    """Return which component an output's name picks, three.js's
    `OUTPUT_CHANNELS`, or -1 for a name that picks none."""
    if port == "outx" or port == "outr":
        return 0
    if port == "outy" or port == "outg":
        return 1
    if port == "outz" or port == "outb":
        return 2
    if port == "outw" or port == "outa":
        return 3
    return -1


def _separates(tag: String) -> Bool:
    """Return whether a node's outputs are the parts of its input."""
    return tag == "separate2" or tag == "separate3" or tag == "separate4"


def _component(index: Int) -> String:
    """Return a component's letter."""
    return String(String("xyzw")[byte = index : index + 1])


def _invertible(values: List[Float32], size: Int) -> Bool:
    """Return whether a matrix of a column at a time has an inverse: its
    determinant is not within `1e-8` of zero, three.js's
    `MATRIX_INVERSE_EPSILON`."""
    var rows = List[Float64]()
    for value in values:  # pragma: no branch
        rows.append(Float64(value))
    # Gaussian elimination, with the largest pivot of each column.
    var determinant = Float64(1)
    for at in range(size):  # pragma: no branch
        var best = at
        for row in range(at + 1, size):
            if abs(rows[row * size + at]) > abs(rows[best * size + at]):
                best = row
        var pivot = rows[best * size + at]
        determinant *= pivot
        if pivot == 0:
            break
        for column in range(size):  # pragma: no branch
            var held = rows[at * size + column]
            rows[at * size + column] = rows[best * size + column]
            rows[best * size + column] = held
        for row in range(at + 1, size):
            var by = rows[row * size + at] / pivot
            for column in range(size):  # pragma: no branch
                rows[row * size + column] -= by * rows[at * size + column]
    return abs(determinant) >= 1e-8


def _wrap(mode: String) raises -> Wrap:
    """Return the wrap of a texture address mode, three.js's
    `TEXTURE_ADDRESS_MODE_WRAPPING`."""
    if mode == "periodic":
        return REPEAT
    if mode == "mirror":
        return MIRROR
    if mode == "constant" or mode == "clamp":
        return CLAMP
    raise Error("MaterialX: the address mode " + mode + " is not one")


def mtlx_numbers(text: String) raises -> List[Float32]:
    """Return a MaterialX value's numbers, three.js's `getVector`: split at
    commas, bars and spaces. `true` and `false` are one and zero.

    Args:
        text: The value attribute.

    Returns:
        The numbers.

    Raises:
        Error: If a part is not a number.
    """
    var found = List[Float32]()
    var word = String("")
    var bytes = text.as_bytes()
    # One pass past the end, so the loop runs for the empty text too.
    for index in range(len(bytes) + 1):  # pragma: no branch
        var byte = 32 if index == len(bytes) else Int(bytes[index])
        if byte == 44 or byte == 124 or byte == 32 or byte == 9 or byte == 10:
            if word == "true":
                found.append(1)
            elif word == "false":
                found.append(0)
            elif word != "":
                found.append(Float32(atof(word)))
            word = ""
        else:
            word += chr(byte)
    return found^


def _counted(value: Float32, limit: Int, what: String) raises -> Int:
    """Return a whole count from zero through `limit`.

    Args:
        value: The number from an input.
        limit: The largest count, inclusive.
        what: The error when the number is outside that range or has a
            fraction.

    Returns:
        The count.

    Raises:
        Error: If `value` is not a whole number from zero to `limit`. A
            float past 2^24 is not a stable integer, so the range is
            checked before the cast.
    """
    if not (value >= Float32(0)) or not (value <= Float32(limit)):
        raise Error(what)
    var count = Int(value)
    if Float32(count) != value:
        raise Error(what)
    return count


@fieldwise_init
struct _Scope(Copyable, Movable):
    """One use of a node that a graph of the document implements."""

    # The node, its `nodedef` and the graph.
    var instance: Int
    var definition: Int
    var graph: Int
    # The scope the node itself is in, or -1.
    var parent: Int


struct MaterialXNode(Movable):
    """The node of a document that a resolver is asked for, three.js's
    `nodeX`: its attributes, its inputs and the graph to build in. Use it
    only inside the resolver's call."""

    var _reader: Pointer[_Reader, _Untracked]
    var _element: Int

    @doc_hidden
    def __init__(out self, reader: Pointer[_Reader, _Untracked], element: Int):
        self._reader = reader
        self._element = element

    def tag(self) raises -> String:
        """Return what kind of node this is, three.js's `nodeX.element`.

        Returns:
            The element's name, such as `custom_double`.

        Raises:
            Error: Never: the document has the element.
        """
        return self._reader[].tag(self._element)

    def attribute(self, key: String) raises -> String:
        """Return an attribute of the node, three.js's `getAttribute`.

        Args:
            key: The attribute, such as `name` or `type`.

        Returns:
            Its text, or an empty string when the node does not have it.

        Raises:
            Error: Never: the document has the element.
        """
        return self._reader[].attr(self._element, key)

    def value(self, name: String) raises -> Optional[String]:
        """Return the text of an input that is a value, through the
        `interfacename` that names it.

        Args:
            name: The input.

        Returns:
            The text, or nothing when the node does not have the input or
            a graph drives it.

        Raises:
            Error: Never: the document has the element.
        """
        ref reader = self._reader[]
        var child = reader.child_named(self._element, name)
        if child < 0:
            return None
        var held = reader.value_input(child)
        if not reader.has(held, "value"):
            return None
        return reader.attr(held, "value")

    def input(self, name: String) raises -> NodeRef:
        """Return the graph node of an input, three.js's `getNodeByName`.
        An input that is left out takes the default of the document's
        `nodedef`, or else of the MaterialX standard library.

        Args:
            name: The input.

        Returns:
            The graph node.

        Raises:
            Error: If the input is left out and has no default, or it uses
                a node that is not read.
        """
        ref reader = self._reader[]
        var found = reader.input(self._element, name)
        if found.value >= 0:
            return found
        var definition = reader.definition(self._element, False)
        if definition >= 0:
            found = reader.input(definition, name)
            if found.value >= 0:
                return found
        var tag = self.tag()
        if name in reader.defaults or tag + "." + name in reader.defaults:
            return reader.default(tag, name)
        raise Error("MaterialX: " + tag + " has no input " + name)

    def graph(self) -> ref[_Untracked] NodeGraph:
        """Return the graph of the material, to build the node in.

        Returns:
            The graph.
        """
        return self._reader[].graph


# A resolver, its type erased: the closure, and the function that calls it.
comptime _Ask = def(
    OpaquePointer[_Untracked], OpaquePointer[_Untracked], Int, String
) raises thin -> Optional[NodeRef]


@fieldwise_init
struct _Resolver(ImplicitlyCopyable):
    """The caller's resolver, held so that the reader has one type."""

    var closure: OpaquePointer[_Untracked]
    var ask: _Ask


def _ask[
    F: def(MaterialXNode, String) raises -> Optional[NodeRef]
](
    closure: OpaquePointer[_Untracked],
    reader: OpaquePointer[_Untracked],
    element: Int,
    port: String,
) raises -> Optional[NodeRef]:
    """Call a resolver of type `F` for an element."""
    var node = MaterialXNode(reader.unsafe_bitcast[_Reader](), element)
    return closure.unsafe_bitcast[F]()[](node, port)


struct _Reader(Movable):
    """One document's elements by path, three.js's `nodesXLib`, and the
    graph being built for one material, with each element's node once it
    is made."""

    var document: XmlDocument
    var paths: Dict[String, Int]
    var own_paths: List[String]
    var base: String
    var graph: NodeGraph
    var made: Dict[String, Int]
    # The images read so far, by path, and the textures to add to the
    # store, which the first free id and their order name.
    var texture_keys: Dict[String, Int]
    var pending: List[Texture]
    var first_texture: Int
    var defaults: Dict[String, String]
    # Each `nodedef` that a graph implements, the graphs by the nodedef's
    # name, and the uses of those nodes, with the one being read or -1.
    var definitions: List[Int]
    var implementations: Dict[String, Int]
    var scopes: List[_Scope]
    var scope_keys: Dict[String, Int]
    var scope: Int
    # Whether the graph moves vertices, and does not color a surface.
    var vertex: Bool
    # The caller's resolver, and whether it made the node made last.
    var resolver: Optional[_Resolver]
    var resolved: Bool

    def __init__(
        out self, var document: XmlDocument, base: String, first_texture: Int
    ) raises:
        """Index every named element by its path, three.js's `nodePath`."""
        self.document = document^
        self.paths = Dict[String, Int]()
        self.own_paths = List[String](length=self.document.count(), fill="")
        self.base = base
        self.graph = NodeGraph()
        self.made = Dict[String, Int]()
        self.texture_keys = Dict[String, Int]()
        self.pending = List[Texture]()
        self.first_texture = first_texture
        self.defaults = _defaults()
        self.definitions = List[Int]()
        self.implementations = Dict[String, Int]()
        self.scopes = List[_Scope]()
        self.scope_keys = Dict[String, Int]()
        self.scope = -1
        self.vertex = False
        self.resolver = None
        self.resolved = False
        self._index(self.document.root(), "")
        self._index_implementations()

    def _index(mut self, element: Int, parent: String) raises:
        """Give an element and its children their paths."""
        var name = self.document.attribute(element, "name")
        var path = parent
        if name != "":
            path = parent + "/" + name if parent != "" else name
            self.paths[path] = element
        self.own_paths[element] = path
        var children = self.document.children(element)
        for index in range(len(children)):
            self._index(children[index], path)

    def _index_implementations(mut self) raises:
        """Find the graphs that implement a `nodedef`, three.js's
        `indexImplementations`."""
        var children = self.document.children(self.document.root())
        for index in range(len(children)):
            var entry = children[index]
            var name = self.attr(entry, "nodedef")
            var graph = -1
            if self.tag(entry) == "nodegraph":
                graph = entry
            elif self.tag(entry) == "implementation":
                graph = self.paths.get(self.attr(entry, "nodegraph"), -1)
            if name != "" and graph >= 0 and name not in self.implementations:
                self.implementations[name] = graph
        for index in range(len(children)):
            var entry = children[index]
            if self.tag(entry) == "nodedef" and (
                self.attr(entry, "name") in self.implementations
            ):
                self.definitions.append(entry)

    def implements(self, graph: Int) -> Bool:
        """Return whether a graph is the implementation of a node."""
        for entry in self.implementations.values():
            if entry == graph:
                return True
        return False

    def begin(mut self):
        """Start the graph of the next material."""
        self.graph = NodeGraph()
        self.made = Dict[String, Int]()
        self.scopes = List[_Scope]()
        self.scope_keys = Dict[String, Int]()

    def tag(self, element: Int) raises -> String:
        """Return an element's tag."""
        return self.document.name(element)

    def attr(self, element: Int, key: String) raises -> String:
        """Return an attribute, or an empty string."""
        return self.document.attribute(element, key)

    def has(self, element: Int, key: String) raises -> Bool:
        """Return whether an element has an attribute."""
        return self.document.has_attribute(element, key)

    def child_named(self, element: Int, name: String) raises -> Int:
        """Return the child whose `name` is `name`, or -1."""
        var children = self.document.children(element)
        for index in range(len(children)):
            if self.attr(children[index], "name") == name:
                return children[index]
        return -1

    def graph_path(self, element: Int) raises -> String:
        """Return the path of the `nodegraph` an element is in, or the
        document's for none, three.js's `getNodeGraph().nodePath`."""
        var at = element
        while at >= 0:
            if self.tag(at) == "nodegraph":
                return self.own_paths[at]
            at = self.document.parent(at)
        return ""

    def recursive_attr(self, element: Int, key: String) raises -> String:
        """Return an attribute of the element or of the nearest parent
        that has it."""
        var at = element
        while at >= 0:
            if self.has(at, key):
                return self.attr(at, key)
            at = self.document.parent(at)
        return ""

    def refers(self, element: Int) raises -> Bool:
        """Return True if an element names another, three.js's
        `hasReference`."""
        return (
            (
                self.attr(element, "nodegraph") != ""
                and self.attr(element, "output") != ""
            )
            or self.attr(element, "nodename") != ""
            or self.attr(element, "interfacename") != ""
        )

    # --- nodes ------------------------------------------------------------

    def input(mut self, element: Int, name: String) raises -> NodeRef:
        """Return the node an element's input feeds, or `NodeRef(-1)` for an
        input it does not have, three.js's `getNodeByName`."""
        var child = self.child_named(element, name)
        if child < 0:
            return NodeRef(-1)
        return self.node(child, self.attr(child, "output"))

    def default_text(self, tag: String, name: String) raises -> String:
        """Return the standard library's default of a node's input, as
        `_DEFAULTS` writes it."""
        var key = tag + "." + name
        return self.defaults[key] if key in self.defaults else (
            self.defaults[name]
        )

    def default(mut self, tag: String, name: String) raises -> NodeRef:
        """Return the standard library's default of a node's input."""
        var text = self.default_text(tag, name)
        if text.startswith("@"):
            return self.geometric(String(text[byte=1:]))
        var values = mtlx_numbers(text)
        if len(values) == 1:
            return self.graph.float(values[0])
        if len(values) == 3:
            return self.graph.vec3(values[0], values[1], values[2])
        return self.graph.vec4(values[0], values[1], values[2], values[3])

    def arg(mut self, element: Int, name: String) raises -> NodeRef:
        """Return an input's node, or its default when it is absent."""
        var found = self.input(element, name)
        if found.value >= 0:
            return found
        return self.default(self.tag(element), name)

    def wide(
        mut self, element: Int, name: String, width: Int
    ) raises -> NodeRef:
        """Return an input's node, or its default, at a width."""
        return self.cast(self.arg(element, name), width)

    def input_value(self, element: Int, name: String) raises -> Float32:
        """Return an input's value, which must be a value and not a graph,
        or its default when it is absent."""
        var held = self.literal(element, name)
        if len(held) == 0:
            raise Error(
                "MaterialX: the input "
                + name
                + " of "
                + self.tag(element)
                + " must be a value"
            )
        return held[0]

    def literal(self, element: Int, name: String) raises -> List[Float32]:
        """Return the numbers an input holds, or its default's when it is
        absent, or none when a graph drives it."""
        var child = self.child_named(element, name)
        if child < 0:
            return mtlx_numbers(self.default_text(self.tag(element), name))
        var held = self.value_input(child)
        if self.has(held, "value"):
            return mtlx_numbers(self.attr(held, "value").lower())
        return List[Float32]()

    def matters(
        self, element: Int, name: String, unused: Float32
    ) raises -> Bool:
        """Return whether an input can be another number than `unused`,
        three.js's `isMeaningfulNode`."""
        var held = self.literal(element, name)
        for value in held:
            if abs(value - unused) > _NEAR:
                return True
        return len(held) == 0

    def number(self, element: Int, name: String) raises -> Float32:
        """Return the number of a surface's input that this port has no
        node output for."""
        return self.numbers(element, name)[0]

    def numbers(self, element: Int, name: String) raises -> List[Float32]:
        """Return the numbers of a surface's input that this port has no
        node output for."""
        var held = self.literal(element, name)
        if len(held) == 0:
            raise Error(
                "MaterialX: a graph that drives "
                + name
                + " is not ported: set it to a value"
            )
        return held^

    def color(self, element: Int, name: String) raises -> Color:
        """Return the color of a surface's input that this port has no node
        output for."""
        var held = self.numbers(element, name)
        var last = len(held) - 1
        return Color(
            _byte(held[0]), _byte(held[min(1, last)]), _byte(held[last])
        )

    def input_text(
        self, element: Int, name: String, default: String
    ) raises -> String:
        """Return an input's word, or a default when it is absent or
        empty."""
        var child = self.child_named(element, name)
        if child < 0 or self.attr(child, "value") == "":
            return default
        return String(self.attr(child, "value").strip()).lower()

    def geometric(mut self, name: String) raises -> NodeRef:
        """Return a geometric property, three.js's `getGeomPropNode`."""
        if name == "UV0":
            return self.graph.uv()
        if name == "Pworld":
            return self.graph.position_world()
        if name == "Pobject":
            return self.graph.position_local() if self.vertex else (
                self.graph.position_world()
            )
        if name == "Nworld":
            return self.graph.normal_world()
        if name == "Nobject":
            return self.graph.normalize(
                self.graph.normal_local()
            ) if self.vertex else self.graph.normal_world()
        if name == "Vworld":
            return self.graph.normalize(
                self.graph.sub(
                    self.graph.position_world(), self.graph.camera_position()
                )
            )
        if name == "Tworld" and not self.vertex:
            return self.tangent()
        if name == "Bworld" and not self.vertex:
            return self.graph.normalize(
                self.graph.cross(self.graph.normal_world(), self.tangent())
            )
        raise Error("MaterialX: the property " + name + " is not read")

    def tangent(mut self) raises -> NodeRef:
        """Return the direction the first texture coordinate grows in, in
        world space, three.js's `tangentWorld` for a geometry with no
        tangents, `TangentUtils.js`. The longer of the tangent and the
        bitangent scales both, and only the direction is kept, so the
        scale is left out here."""
        ref g = self.graph
        var position = g.position_world()
        var normal = g.normal_world()
        var u = g.swizzle(g.uv(), "x")
        var along = g.add(
            g.mul(g.cross(g.dfdy(position), normal), g.dfdx(u)),
            g.mul(g.cross(normal, g.dfdx(position)), g.dfdy(u)),
        )
        # The normal is turned round on a back face, and the tangent is not.
        return g.normalize(g.mul(along, g.face_direction()))

    # --- nodes that the document implements -------------------------------

    def in_scope(self, element: Int) raises -> Bool:
        """Return whether an element is in the graph being read for a node
        that the document implements."""
        if self.scope < 0:
            return False
        var at = element
        while at >= 0:
            if at == self.scopes[self.scope].graph:
                return True
            at = self.document.parent(at)
        return False

    def _outputs(self, definition: Int) raises -> List[Int]:
        """Return the outputs of a `nodedef` or of a graph."""
        var found = List[Int]()
        var children = self.document.children(definition)
        for index in range(len(children)):
            if self.tag(children[index]) == "output":
                found.append(children[index])
        return found^

    def _fits(self, definition: Int, element: Int) raises -> Bool:
        """Return whether a `nodedef` declares a node's name, its version
        and its type."""
        if self.attr(definition, "node") != self.tag(element):
            return False
        var version = self.attr(element, "version")
        if self.attr(definition, "version") != version and not (
            version == ""
            and self.attr(definition, "isdefaultversion") == "true"
        ):
            return False
        var type = self.attr(definition, "type")
        var outputs = self._outputs(definition)
        if len(outputs) == 1:
            type = self.attr(outputs[0], "type")
        elif len(outputs) > 1:
            type = "multioutput"
        var asked = self.attr(element, "type")
        return asked == "" or type == "multioutput" or type == asked

    def _takes(self, definition: Int, element: Int) raises -> Bool:
        """Return whether a `nodedef` declares each input of a node, with
        its type, three.js's `hasExactInputMatch`."""
        var children = self.document.children(element)
        for index in range(len(children)):
            var declared = self.child_named(
                definition, self.attr(children[index], "name")
            )
            if declared < 0 or self.attr(declared, "type") != self.attr(
                children[index], "type"
            ):
                return False
        return True

    def definition(self, element: Int, exact: Bool) raises -> Int:
        """Return the implemented `nodedef` of a node, or -1, three.js's
        `resolveNodeDef`."""
        for definition in self.definitions:
            if self.attr(definition, "name") == self.attr(element, "nodedef"):
                return definition
        for definition in self.definitions:
            if self._fits(definition, element) and (
                not exact or self._takes(definition, element)
            ):
                return definition
        return -1

    def enter(mut self, element: Int, definition: Int) raises:
        """Read the graph that implements a node from here on, three.js's
        `getScope`."""
        var graph = self.implementations[self.attr(definition, "name")]
        var parent = self.scope if self.in_scope(element) else -1
        var at = parent
        while at >= 0:
            if self.scopes[at].graph == graph:
                raise Error(
                    "MaterialX: the graph of "
                    + self.tag(element)
                    + " uses the node it implements"
                )
            at = self.scopes[at].parent
        var key = String(parent) + ":" + String(element)
        if key not in self.scope_keys:
            self.scope_keys[key] = len(self.scopes)
            self.scopes.append(_Scope(element, definition, graph, parent))
        self.scope = self.scope_keys[key]

    def scope_output(self, port: String) raises -> Int:
        """Return the output of the graph being read that a port names, or
        the first one its `nodedef` declares, three.js's `getGraphOutput`."""
        ref scope = self.scopes[self.scope]
        var name = port
        if name == "":
            var outputs = self._outputs(scope.definition)
            name = "out" if len(outputs) == 0 else self.attr(outputs[0], "name")
        var output = self.child_named(scope.graph, name)
        require_non_negative(
            output,
            "MaterialX: the graph of "
            + self.tag(scope.instance)
            + " has no output "
            + name,
        )
        return output

    def implemented(
        mut self, element: Int, definition: Int, port: String
    ) raises -> NodeRef:
        """Return a node that a graph of the document implements, three.js's
        `compileImplementation`."""
        var outer = self.scope
        self.enter(element, definition)
        var output = self.scope_output(port)
        var built = self.node(output)
        self.scope = outer
        return built

    def bound(mut self, element: Int) raises -> NodeRef:
        """Return what an input of the node being implemented holds: the
        node's own input, or its `nodedef`'s default."""
        ref scope = self.scopes[self.scope]
        var name = self.attr(element, "interfacename")
        var given = self.child_named(scope.instance, name)
        if given < 0:
            var declared = self.child_named(scope.definition, name)
            require_non_negative(
                declared, "MaterialX: nothing is named " + name
            )
            return self.node(declared)
        var inner = self.scope
        self.scope = scope.parent
        var built = self.node(given, self.attr(given, "output"))
        self.scope = inner
        return built

    def value_input(self, element: Int) raises -> Int:
        """Return the input that holds an input's value, three.js's
        `getValueInput`: the one that its `interfacename` names."""
        var at = element
        var scope = self.scope if self.in_scope(element) else -1
        # More steps than there are elements go round a loop.
        for _ in range(self.document.count()):  # pragma: no branch
            if self.attr(at, "interfacename") == "":
                break
            var name = self.attr(at, "interfacename")
            var next: Int
            if scope >= 0:
                next = self.child_named(self.scopes[scope].instance, name)
                if next < 0:
                    next = self.child_named(self.scopes[scope].definition, name)
                scope = self.scopes[scope].parent
            else:
                next = self.paths.get(self.graph_path(at) + "/" + name, -1)
            if next < 0 or next == at:
                return at
            at = next
        return at

    def shader(mut self, entry: Int) raises -> Int:
        """Return the shader that a material's input names, or -1 for none,
        three.js's `resolveSurfaceShaderNode`. The scope is the shader's."""
        self.scope = -1
        var at = entry
        var port = String("")
        # More steps than there are elements go round a loop.
        for _ in range(self.document.count()):  # pragma: no branch
            var tag = self.tag(at)
            if tag != "input" and tag != "output":
                var definition = self.definition(at, False)
                if definition < 0:
                    return at
                self.enter(at, definition)
                at = self.scope_output(port)
                port = ""
                continue
            var graph = self.attr(at, "nodegraph")
            var target = graph
            if graph != "":
                var output = self.attr(at, "output")
                if output == "" and graph in self.paths:
                    # The first output, as in MaterialX.
                    var first = self._outputs(self.paths[graph])
                    if len(first) > 0:
                        output = self.attr(first[0], "name")
                target += "/" + output
                port = ""
            else:
                var within = self.graph_path(at)
                var named = self.attr(at, "nodename")
                target = within + "/" + named if within != "" else named
                port = self.attr(at, "output")
            if target not in self.paths:
                return -1
            at = self.paths[target]
        return -1

    def node(mut self, element: Int, port: String = "") raises -> NodeRef:
        """Return the node an element makes, three.js's `getNode(out)`,
        each once, cast to its type."""
        var scope = self.scope if self.in_scope(element) else -1
        var key = String(scope) + ":" + String(element) + ":" + port
        if self.vertex:
            key += ":vertex"
        if key in self.made:
            require_non_negative(
                self.made[key],
                "MaterialX: "
                + self.attr(element, "name")
                + " is an input of itself",
            )
            return NodeRef(self.made[key])
        var tag = self.tag(element)
        # A port that no output has picks a component. `input` and `output`
        # elements hand the port to the node they name.
        var picked = _channel(port)
        if tag == "input" or tag == "output":
            picked = -1
        elif self.declares(element, port):
            picked = -1
        # Found again while it is being made, it feeds itself.
        self.made[key] = -1
        var built = self.make(element, "" if picked >= 0 else port, port)
        var type = self.attr(element, "type")
        var resolved = self.resolved
        self.resolved = False
        if resolved and picked >= 0:
            # The channel is of the resolver's own node.
            pass
        elif _separates(tag):
            # It has no width of its own: its outputs are its components.
            picked = max(picked, 0)
        elif type == "boolean":
            built = self.graph.not_equal(
                self.cast(built, 1), self.graph.float(0)
            )
        elif _width(type) > 0 and (picked >= 0 or _channel(port) < 0):
            built = self.cast(built, _width(type))
        if picked >= 0:
            built = self.graph.swizzle(built, _component(picked))
        self.made[key] = built.value
        return built

    def declares(self, element: Int, port: String) raises -> Bool:
        """Return whether a node that the document implements declares an
        output."""
        var definition = self.definition(element, True)
        return definition >= 0 and self.child_named(definition, port) >= 0

    def cast(mut self, node: NodeRef, want: Int) raises -> NodeRef:
        """Return a node at a width: a `float` repeated into a vector, a
        vector cut to fewer components, or padded with zeros and a `w` of
        one, as TSL converts one."""
        var have = self.graph.type_of(node).value
        if have == want:
            return node
        if have == 1:
            var parts = List[NodeRef]()
            # A width of one or more, so the loop runs.
            for _ in range(want):  # pragma: no branch
                parts.append(node)
            return self.graph.join(parts)
        if want < have:
            return self.graph.swizzle(node, _prefix(want))
        var parts: List[NodeRef] = [node]
        # Only reached for a wider width, so the loop runs.
        for index in range(have, want):  # pragma: no branch
            parts.append(
                self.graph.float(Float32(1) if index == 3 else Float32(0))
            )
        return self.graph.join(parts)

    def constant(mut self, element: Int) raises -> NodeRef:
        """Return an input's value as a constant of its type."""
        var type = self.attr(element, "type")
        var text = self.attr(element, "value")
        if type == "boolean":
            text = text.lower()
        var values = mtlx_numbers(text)
        var size = _matrix_size(type)
        if size > 0:
            return self.matrix_of(values, size)
        var width = _width(type)
        if width == 0 or len(values) < width:
            raise Error(
                "MaterialX: a value of type " + type + " that is not read"
            )
        if width == 1:
            return self.graph.float(values[0])
        if width == 2:
            return self.graph.vec2(values[0], values[1])
        if width == 3:
            return self.graph.vec3(values[0], values[1], values[2])
        return self.graph.vec4(values[0], values[1], values[2], values[3])

    def make(
        mut self, element: Int, port: String, asked: String
    ) raises -> NodeRef:
        """Make an element's node, three.js's `getNode` before its cast.
        `asked` is the output as the connection names it, with a channel
        that `port` leaves out."""
        var tag = self.tag(element)
        var name = self.attr(element, "name")
        var type = self.attr(element, "type")
        var valued = self.has(element, "value")
        if tag == "input" and valued and type != "filename":
            return self.constant(element)
        if self.attr(element, "interfacename") != "" and self.in_scope(element):
            return self.bound(element)
        if self.refers(element):
            var wanted = port
            var target: String
            if (
                self.attr(element, "nodegraph") != ""
                and self.attr(element, "output") != ""
            ):
                # Here `output` names the graph's output, which says its
                # own port.
                target = (
                    self.attr(element, "nodegraph")
                    + "/"
                    + self.attr(element, "output")
                )
                wanted = ""
            else:
                var named = self.attr(element, "nodename")
                if named == "":
                    named = self.attr(element, "interfacename")
                var within = self.graph_path(element)
                target = within + "/" + named if within != "" else named
                if tag == "output" and wanted == "":
                    wanted = self.attr(element, "output")
            if target not in self.paths:
                raise Error("MaterialX: nothing is named " + target)
            return self.node(self.paths[target], wanted)
        if tag == "input" and self.has(element, "defaultgeomprop"):
            return self.geometric(self.attr(element, "defaultgeomprop"))
        # Before the document's graphs and the library, as in three.js, which
        # does not ask for the parts of a vector.
        if self.resolver and not _separates(tag):
            var held = self.resolver.value()
            var here = OpaquePointer[_Untracked](
                unsafe_from_address=Int(Pointer(to=self))
            )
            var found = held.ask(held.closure, here, element, asked)
            if found:
                _ = self.graph.type_of(found.value())
                self.resolved = True
                return found.value()
        if tag == "input" and name == "texcoord" and type == "vector2":
            return self.graph.uv()
        var definition = self.definition(element, True)
        if definition >= 0:
            return self.implemented(element, definition, port)
        return self.library(element, tag, port)

    def texture(mut self, file: Int, u: Wrap, v: Wrap) raises -> TextureId:
        """Return the texture a `file` input names, read once for each pair
        of wraps: rows from the top, and decoded from sRGB when its color
        space says so, three.js's `getTexture`."""
        var held = self.value_input(file)
        var uri = self.recursive_attr(held, "fileprefix") + self.attr(
            held, "value"
        )
        var space = self.attr(held, "colorspace")
        if space == "":
            space = self.attr(file, "colorspace")
        var target = self.attr(self.document.root(), "colorspace")
        var srgb = space == "srgb_texture" and (
            target == "" or target == "lin_rec709"
        )
        var key = (
            uri
            + ("|srgb|" if srgb else "|")
            + String(u.value)
            + "|"
            + String(v.value)
        )
        if key not in self.texture_keys:
            var disk = uri
            if self.base != "":
                disk = confined_path(self.base, uri, "MaterialX", True)
            elif ".." in uri:
                raise Error("MaterialX: unsafe image path: " + uri)
            var built = texture_from_file(
                disk,
                SRGB if srgb else LINEAR,
                u,
                COVERAGE if srgb else IGNORED,
            )
            built.wrap_t = v
            built.flip_y = False
            self.texture_keys[key] = len(self.pending)
            self.pending.append(built^)
        return TextureId(self.first_texture + self.texture_keys[key])

    def image(
        mut self, element: Int, file: String, at: NodeRef
    ) raises -> NodeRef:
        """Return an image read at a coordinate, a `vec4`, or the node's
        `default` with no image. A coordinate starts at the bottom left and
        an image at its top, three.js's `mxToImageUv`."""
        var type = self.attr(element, "type")
        var value = self.wide(element, "default", _width(type))
        var fallback = self.cast(value, 4)
        if _width(type) < 3:
            # The missing colors are zero and the alpha is one.
            fallback = self.graph.join(
                [value, self.graph.vec2(0, 1)]
            ) if _width(type) == 2 else self.graph.join(
                [value, self.graph.vec3(0, 0, 1)]
            )
        var input = self.child_named(element, file)
        if input < 0 or self.attr(self.value_input(input), "value") == "":
            return fallback
        var modes = List[String]()
        for name in ["uaddressmode", "vaddressmode"]:  # pragma: no branch
            modes.append(self.input_text(element, name, "periodic"))
        ref g = self.graph
        var read = g.join(
            [g.swizzle(at, "x"), g.sub(g.float(1), g.swizzle(at, "y"))]
        )
        var sampled = g.texture(
            self.texture(input, _wrap(modes[0]), _wrap(modes[1])), read
        )
        # Outside the image, `constant` reads the default.
        for axis in range(2):  # pragma: no branch
            if modes[axis] == "constant":
                var along = g.swizzle(read, _component(axis))
                var outside = g.logical_or(
                    g.less_than(along, g.float(0)),
                    g.greater_than(along, g.float(1)),
                )
                sampled = g.select(outside, fallback, sampled)
        return sampled

    def tiled(mut self, element: Int) raises -> NodeRef:
        """Return a `tiledimage`, as MaterialX's `NG_tiledimage`."""
        var at = self.graph.sub(
            self.graph.mul(
                self.arg(element, "texcoord"), self.arg(element, "uvtiling")
            ),
            self.arg(element, "uvoffset"),
        )
        at = self.graph.mul(
            self.graph.div(at, self.arg(element, "realworldimagesize")),
            self.arg(element, "realworldtilesize"),
        )
        return self.image(element, "file", at)

    def triplanar(mut self, element: Int) raises -> NodeRef:
        """Return a `triplanarprojection`: an image along each axis, mixed
        by how much the normal looks along it."""
        var position = self.wide(element, "position", 3)
        var normal = self.wide(element, "normal", 3)
        var axis = _counted(
            self.input_value(element, "upaxis"),
            2,
            "MaterialX: upaxis is zero to two",
        )
        ref g = self.graph
        var x = g.swizzle(position, "x")
        var y = g.swizzle(position, "y")
        var z = g.swizzle(position, "z")
        var places: List[NodeRef] = [
            g.join([y, z]) if axis == 2 else g.join([z, y]),
            g.join([z, x]) if axis == 0 else g.join([x, z]),
            g.join([g.negate(y), x]) if axis == 0 else g.join([x, y]),
        ]
        var size = g.abs(g.normalize(normal))
        var one = g.vec3(1, 1, 1)
        var blend = g.clamp(
            self.arg(element, "blend"), g.float(0.03), g.float(1)
        )
        var weights = g.pow(
            g.div(size, g.dot(size, one)), g.div(g.float(1), blend)
        )
        weights = g.div(weights, g.dot(weights, one))
        var total = g.vec4(0, 0, 0, 0)
        var files: List[String] = ["filex", "filey", "filez"]
        for index in range(3):  # pragma: no branch
            total = g.add(
                total,
                g.mul(
                    self.image(element, files[index], places[index]),
                    g.swizzle(weights, _component(index)),
                ),
            )
        return total

    def library(
        mut self, element: Int, tag: String, port: String
    ) raises -> NodeRef:
        """Return a node of three.js's library, `MtlXLibrary` and
        `MaterialXCompileRegistry`."""
        # << Geometry >>
        if (
            tag == "position"
            or tag == "normal"
            or tag == "tangent"
            or tag == "bitangent"
        ):
            var name = "P" if tag == "position" else (
                "N" if tag == "normal" else ("T" if tag == "tangent" else "B")
            )
            return self.geometric(name + self.space(element, "object"))
        if tag == "viewdirection":
            _ = self.space(element, "world")
            return self.geometric("Vworld")
        if tag == "texcoord":
            if self.input_value(element, "index") != 0:
                raise Error("MaterialX: only the first texcoord is read")
            return self.graph.uv()
        if tag == "geomcolor":
            return self.graph.vertex_color()
        if tag == "geompropvalue":
            return self.property(element)
        if tag == "facingratio":
            var along = self.graph.dot(
                self.wide(element, "viewdirection", 3),
                self.wide(element, "normal", 3),
            )
            var facing = self.graph.select(
                self.arg(element, "faceforward"),
                self.graph.abs(along),
                self.graph.negate(along),
            )
            return self.graph.select(
                self.arg(element, "invert"),
                self.graph.one_minus(facing),
                facing,
            )
        if tag == "time":
            return self.graph.time()
        if tag == "constant":
            return self.arg(element, "value")
        if tag == "convert" or tag == "dot":
            return self.arg(element, "in")
        if tag == "image":
            return self.image(element, "file", self.arg(element, "texcoord"))
        if tag == "tiledimage":
            return self.tiled(element)
        if tag == "triplanarprojection":
            return self.triplanar(element)
        # << Math >>
        if (
            tag == "add"
            or tag == "subtract"
            or tag == "multiply"
            or tag == "divide"
            or tag == "modulo"
            or tag == "power"
            or tag == "min"
            or tag == "max"
            or tag == "dotproduct"
            or tag == "crossproduct"
            or tag == "distance"
            or tag == "safepower"
            or tag == "and"
            or tag == "or"
            or tag == "xor"
        ):
            return self.binary(
                tag, self.arg(element, "in1"), self.arg(element, "in2")
            )
        if tag == "atan2":
            return self.graph.atan2(
                self.arg(element, "iny"), self.arg(element, "inx")
            )
        if (
            tag == "absval"
            or tag == "sign"
            or tag == "floor"
            or tag == "ceil"
            or tag == "round"
            or tag == "sin"
            or tag == "cos"
            or tag == "tan"
            or tag == "asin"
            or tag == "acos"
            or tag == "sqrt"
            or tag == "ln"
            or tag == "exp"
            or tag == "fract"
            or tag == "not"
            or tag == "normalize"
            or tag == "magnitude"
        ):
            return self.unary(tag, self.arg(element, "in"))
        if tag == "clamp":
            return self.graph.min(
                self.graph.max(
                    self.arg(element, "in"), self.arg(element, "low")
                ),
                self.arg(element, "high"),
            )
        if tag == "invert":
            return self.graph.sub(
                self.arg(element, "amount"), self.arg(element, "in")
            )
        if tag == "reflect":
            return self.graph.reflect(
                self.wide(element, "in", 3), self.wide(element, "normal", 3)
            )
        if tag == "refract":
            return self.graph.refract(
                self.wide(element, "in", 3),
                self.wide(element, "normal", 3),
                self.arg(element, "ior"),
            )
        # << Adjustment >>
        if tag == "remap" or tag == "range":
            return self.remap(element, tag == "range")
        if tag == "smoothstep":
            return self.smooth(
                self.arg(element, "in"),
                self.arg(element, "low"),
                self.arg(element, "high"),
            )
        if tag == "luminance":
            return self.graph.dot(
                self.wide(element, "in", 3), self.wide(element, "lumacoeffs", 3)
            )
        if tag == "saturate":
            return self.saturate(
                self.wide(element, "in", 3), self.arg(element, "amount")
            )
        if tag == "contrast":
            return self.contrast(
                self.arg(element, "in"),
                self.arg(element, "amount"),
                self.arg(element, "pivot"),
            )
        if tag == "rgbtohsv":
            return self.rgb_to_hsv(self.wide(element, "in", 3))
        if tag == "hsvtorgb":
            return self.hsv_to_rgb(self.wide(element, "in", 3))
        if tag == "hsvadjust":
            var input = self.arg(element, "in")
            var amount = self.wide(element, "amount", 3)
            var hsv = self.rgb_to_hsv(self.cast(input, 3))
            ref g = self.graph
            var moved = g.join(
                [
                    g.add(g.swizzle(hsv, "x"), g.swizzle(amount, "x")),
                    g.mul(g.swizzle(hsv, "yz"), g.swizzle(amount, "yz")),
                ]
            )
            return self.with_alpha(self.hsv_to_rgb(moved), input)
        if tag == "colorcorrect":
            return self.color_correct(element)
        if tag == "unpremult":
            var input = self.wide(element, "in", 4)
            ref g = self.graph
            var alpha = g.swizzle(input, "w")
            var rgb = g.swizzle(input, "xyz")
            var clear = g.equal(alpha, g.float(0))
            var by = g.select(clear, g.float(1), alpha)
            return g.join([g.div(rgb, by), alpha])
        # << Mix and channels >>
        if tag == "mix":
            return self.graph.mix(
                self.arg(element, "bg"),
                self.arg(element, "fg"),
                self.arg(element, "mix"),
            )
        if (
            tag == "minus"
            or tag == "difference"
            or tag == "screen"
            or tag == "overlay"
            or tag == "burn"
            or tag == "dodge"
        ):
            return self.blend(
                tag,
                self.arg(element, "fg"),
                self.arg(element, "bg"),
                self.arg(element, "mix"),
            )
        if tag == "combine2" or tag == "combine3" or tag == "combine4":
            var parts = List[NodeRef]()
            var count = 2 if tag == "combine2" else (
                3 if tag == "combine3" else 4
            )
            # Two to four parts, so the loop runs.
            for index in range(count):  # pragma: no branch
                parts.append(self.wide(element, "in" + String(index + 1), 1))
            return self.graph.join(parts)
        if tag == "separate2" or tag == "separate3" or tag == "separate4":
            var count = 2 if tag == "separate2" else (
                3 if tag == "separate3" else 4
            )
            return self.wide(element, "in", count)
        if tag == "extract":
            var index = _counted(
                self.input_value(element, "index"),
                3,
                "MaterialX: extract reads a component zero to three",
            )
            return self.graph.swizzle(
                self.arg(element, "in"), _component(index)
            )
        if tag == "ifgreater" or tag == "ifgreatereq" or tag == "ifequal":
            var a = self.arg(element, "value1")
            var b = self.arg(element, "value2")
            var test = self.graph.greater_than(
                a, b
            ) if tag == "ifgreater" else (
                self.graph.greater_than_equal(a, b) if tag
                == "ifgreatereq" else self.graph.equal(a, b)
            )
            # A boolean is the test itself.
            if self.attr(element, "type") == "boolean":
                return test
            return self.graph.select(
                test, self.arg(element, "in1"), self.arg(element, "in2")
            )
        if tag == "switch":
            var which = self.graph.clamp(
                self.graph.floor(self.wide(element, "which", 1)),
                self.graph.float(0),
                self.graph.float(9),
            )
            var chosen = self.arg(element, "in1")
            for index in range(2, 11):  # pragma: no branch
                chosen = self.graph.select(
                    self.graph.equal(
                        which, self.graph.float(Float32(index - 1))
                    ),
                    self.arg(element, "in" + String(index)),
                    chosen,
                )
            return chosen
        # << Procedural >>
        if (
            tag == "ramplr"
            or tag == "ramptb"
            or tag == "splitlr"
            or tag == "splittb"
        ):
            var across = tag.endswith("lr")
            var along = self.graph.swizzle(
                self.wide(element, "texcoord", 2), "x" if across else "y"
            )
            # The bottom is where the coordinate is zero.
            return self.graph.mix(
                self.arg(element, "valuel" if across else "valueb"),
                self.arg(element, "valuer" if across else "valuet"),
                self.graph.saturate(along) if tag.startswith("ramp") else (
                    self.edge(self.wide(element, "center", 1), along)
                ),
            )
        if tag == "ramp4":
            var at = self.graph.saturate(self.wide(element, "texcoord", 2))
            var s = self.graph.swizzle(at, "x")
            var top = self.graph.mix(
                self.arg(element, "valuetl"), self.arg(element, "valuetr"), s
            )
            var bottom = self.graph.mix(
                self.arg(element, "valuebl"), self.arg(element, "valuebr"), s
            )
            return self.graph.mix(bottom, top, self.graph.swizzle(at, "y"))
        if tag == "ramp":
            return self.ramp(element)
        if tag == "ramp_gradient":
            var before = self.wide(element, "prev_color", 4)
            if self.input_value(element, "interval_num") >= self.input_value(
                element, "num_intervals"
            ):
                return before
            return self.ramp_segment(
                self.wide(element, "x", 1),
                self.wide(element, "interval1", 1),
                self.wide(element, "interval2", 1),
                self.wide(element, "color1", 4),
                self.wide(element, "color2", 4),
                before,
                self.input_value(element, "interpolation"),
            )
        if tag == "checkerboard":
            ref g = self.graph
            var at = g.sub(
                g.mul(
                    self.wide(element, "texcoord", 2),
                    self.arg(element, "uvtiling"),
                ),
                self.arg(element, "uvoffset"),
            )
            var cell = g.dot(g.floor(at), g.vec2(1, 1))
            return g.mix(
                self.arg(element, "color2"),
                self.arg(element, "color1"),
                g.mod(cell, g.float(2)),
            )
        if tag == "circle":
            ref g = self.graph
            var away = g.sub(
                self.wide(element, "texcoord", 2), self.arg(element, "center")
            )
            var radius = self.arg(element, "radius")
            return g.less_than_equal(g.dot(away, away), g.mul(radius, radius))
        if (
            tag == "noise2d"
            or tag == "noise3d"
            or tag == "fractal2d"
            or tag == "fractal3d"
        ):
            return self.noise(element, tag)
        if tag == "cellnoise2d" or tag == "cellnoise3d":
            var at = self.place(element, tag)
            return self.graph.cell_noise_vec3(at) if _width(
                self.attr(element, "type")
            ) == 3 else self.graph.cell_noise_float(at)
        if tag == "worleynoise2d" or tag == "worleynoise3d":
            if self.input_value(element, "style") != 0:
                raise Error("MaterialX: only a Worley style of zero is read")
            var width = _width(self.attr(element, "type"))
            var distances = self.graph.worley_noise(
                self.place(element, tag), self.wide(element, "jitter", 1), width
            )
            # One is the distance, and two or three are their squares.
            return self.graph.sqrt(distances) if width == 1 else distances
        if tag == "randomfloat":
            var child = self.child_named(element, "in")
            var whole = child >= 0 and self.attr(child, "type") == "integer"
            var low = self.wide(element, "min", 1)
            var high = self.wide(element, "max", 1)
            var found = self.random(
                self.wide(element, "in", 1),
                self.wide(element, "seed", 1),
                Float32(1) if whole else Float32(4096),
            )
            ref g = self.graph
            var ranged = g.add(low, g.mul(found, g.sub(high, low)))
            return g.min(g.max(ranged, low), high)
        if tag == "randomcolor":
            return self.random_color(element)
        if tag == "blackbody":
            return self.blackbody(self.wide(element, "temperature", 1))
        if tag == "artistic_ior":
            return self.artistic_ior(element, port)
        if tag == "open_pbr_anisotropy":
            ref g = self.graph
            var rough = self.wide(element, "roughness", 1)
            var kept = g.one_minus(self.wide(element, "anisotropy", 1))
            var along = g.mul(
                g.mul(rough, rough),
                g.sqrt(g.div(g.float(2), g.add(g.mul(kept, kept), g.float(1)))),
            )
            return g.join([along, g.mul(kept, along)])
        # << Supplemental >>
        if tag == "place2d":
            return self.place2d(element)
        if tag == "rotate2d":
            return self.rotate2d(
                self.wide(element, "in", 2), self.wide(element, "amount", 1)
            )
        if tag == "normalmap":
            return self.normal_map(element, self.wide(element, "in", 3))
        if tag == "bump":
            var slope = self.height_to_normal(
                self.wide(element, "height", 1),
                self.graph.float(1),
                self.graph.uv(),
            )
            return self.normal_map(element, slope)
        if tag == "heighttonormal":
            return self.height_to_normal(
                self.wide(element, "in", 1),
                self.wide(element, "scale", 1),
                self.wide(element, "texcoord", 2),
            )
        if (
            tag == "transformnormal"
            or tag == "transformpoint"
            or tag == "transformvector"
        ):
            if self.space(element, "world", "fromspace") != self.space(
                element, "world", "tospace"
            ):
                raise Error(
                    "MaterialX: "
                    + tag
                    + " from one space to another is not read: a graph has"
                    " no model matrix"
                )
            var moved = self.wide(element, "in", 3)
            return (
                self.graph.normalize(moved) if tag
                == "transformnormal" else moved
            )
        # << Matrices >>
        if tag == "transformmatrix":
            return self.transform(element)
        if tag == "creatematrix":
            return self.create_matrix(element)
        if tag == "transpose":
            return self.graph.transpose(self.matrix(element, "in", 3))
        if tag == "determinant":
            return self.graph.determinant(self.matrix(element, "in", 3))
        if tag == "invertmatrix":
            return self.invert_matrix(element)
        if tag == "rotate3d":
            return self.rotate3d(
                self.wide(element, "in", 3),
                self.wide(element, "amount", 1),
                self.wide(element, "axis", 3),
            )
        # A `nodedef` that has the name, if not each input's type.
        var definition = self.definition(element, False)
        if definition >= 0:
            return self.implemented(element, definition, port)
        raise Error("MaterialX: the node " + tag + " is not read")

    def space(
        self, element: Int, default: String, name: String = "space"
    ) raises -> String:
        """Return a node's space, `world` or `object`, three.js's
        `normalizeSpaceName`."""
        var named = self.input_text(element, name, default)
        if named == "world":
            return "world"
        if named == "object" or named == "model":
            return "object"
        return default

    def property(mut self, element: Int) raises -> NodeRef:
        """Return a `geompropvalue`: a geometric property, or the geometry's
        attribute of that name."""
        var child = self.child_named(element, "geomprop")
        var name = self.attr(child, "value") if child >= 0 else String("")
        if name == "":
            return self.arg(element, "default")
        for known in [  # pragma: no branch
            "Pobject",
            "Pworld",
            "Nobject",
            "Nworld",
            "Vworld",
            "UV0",
            "Tobject",
            "Tworld",
            "Bobject",
            "Bworld",
        ]:
            if name == known:
                return self.geometric(name)
        # What the geometry gives when it does not have the attribute.
        var held = self.literal(element, "default")
        if len(held) == 0:
            raise Error(
                "MaterialX: the default of the geompropvalue "
                + name
                + " must be a value"
            )
        var default = SIMD[DType.float32, 4](held[0])
        for lane in range(1, min(len(held), 4)):
            default[lane] = held[lane]
        var type = self.attr(element, "type")
        var found = self.graph.attribute(name, ValueType(_width(type)), default)
        return self.graph.trunc(found) if type == "integer" else found

    # --- normals ----------------------------------------------------------

    def normal_map(mut self, element: Int, texel: NodeRef) raises -> NodeRef:
        """Return a texel turned from the tangent frame, three.js's
        `mx_normalmap`. A black texel is the normal itself."""
        var scale = self.wide(element, "scale", 2)
        var normal = self.wide(element, "normal", 3)
        var tangent = self.wide(element, "tangent", 3)
        var bitangent = self.wide(element, "bitangent", 3)
        ref g = self.graph
        var decoded = g.sub(g.mul(texel, g.float(2)), g.float(1))
        var black = g.equal(g.dot(texel, texel), g.float(0))
        var read = g.select(black, g.vec3(0, 0, 1), decoded)
        var flat = g.mul(g.swizzle(read, "xy"), scale)
        return g.normalize(
            g.add(
                g.add(
                    g.mul(tangent, g.swizzle(flat, "x")),
                    g.mul(bitangent, g.swizzle(flat, "y")),
                ),
                g.mul(normal, g.swizzle(read, "z")),
            )
        )

    def height_to_normal(
        mut self, height: NodeRef, scale: NodeRef, at: NodeRef
    ) raises -> NodeRef:
        """Return the texel of a height's slope, three.js's
        `mx_heighttonormal`."""
        ref g = self.graph
        # The scale of MaterialX's Sobel filter.
        var rise = g.mul(scale, g.float(1.0 / 16.0))
        var across = g.join([g.dfdx(at), g.mul(g.dfdx(height), rise)])
        var up = g.join([g.dfdy(at), g.mul(g.dfdy(height), rise)])
        var normal = g.cross(across, up)
        normal = g.select(
            g.less_than(g.dot(normal, normal), g.float(1e-12)),
            g.vec3(0, 0, 1),
            normal,
        )
        normal = g.select(
            g.less_than(g.swizzle(normal, "z"), g.float(0)),
            g.negate(normal),
            normal,
        )
        return g.add(g.mul(g.normalize(normal), g.float(0.5)), g.float(0.5))

    # --- ramps ------------------------------------------------------------

    def ramp_segment(
        mut self,
        x: NodeRef,
        low: NodeRef,
        high: NodeRef,
        first: NodeRef,
        second: NodeRef,
        before: NodeRef,
        interpolation: Float32,
    ) raises -> NodeRef:
        """Return one interval of a ramp, three.js's `mxRampSegment`, or
        `before` where `x` is not past its low end. An interpolation of
        zero is linear, two is a step, and any other is smooth."""
        ref g = self.graph
        var t: NodeRef
        if interpolation == 0:
            var span = g.max(g.sub(high, low), g.float(1e-6))
            t = g.div(g.sub(g.clamp(x, low, high), low), span)
        elif interpolation == 2:
            t = g.step(high, x)
        else:
            t = self.smooth(x, low, high)
        ref h = self.graph
        return h.mix(
            before,
            h.mix(first, second, t),
            h.step(h.add(low, h.float(1e-6)), x),
        )

    def ramp(mut self, element: Int) raises -> NodeRef:
        """Return a `ramp`, three.js's `mx_ramp`: up to ten colors along the
        first coordinate, from the center out, round the center, or from
        the center in a square."""
        var kind = self.input_value(element, "type")
        var interpolation = self.input_value(element, "interpolation")
        var intervals = self.input_value(element, "num_intervals")
        var place = self.wide(element, "texcoord", 2)
        ref g = self.graph
        var at = g.saturate(place)
        var x = g.swizzle(at, "x")
        if kind == 1 or kind == 2 or kind == 3:
            var away = g.sub(at, g.float(0.5))
            var s = g.swizzle(away, "x")
            var t = g.swizzle(away, "y")
            if kind == 1:
                x = g.saturate(g.mul(g.length(away), g.float(2)))
            elif kind == 2:
                x = g.add(
                    g.div(g.atan2(t, s), g.float(Float32(2 * pi))),
                    g.float(0.5),
                )
            else:
                x = g.saturate(g.mul(g.max(g.abs(s), g.abs(t)), g.float(2)))
        var found = self.wide(element, "color1", 4)
        for index in range(1, 10):  # pragma: no branch
            if Float32(index) >= intervals:
                break
            var here = String(index)
            var next = String(index + 1)
            found = self.ramp_segment(
                x,
                self.wide(element, "interval" + here, 1),
                self.wide(element, "interval" + next, 1),
                self.wide(element, "color" + here, 4),
                self.wide(element, "color" + next, 4),
                found,
                interpolation,
            )
        return found

    # --- matrices ---------------------------------------------------------

    def matrix_of(mut self, values: List[Float32], size: Int) raises -> NodeRef:
        """Return a matrix of a column at a time, or the identity for
        another count of values, three.js's `createMatrixNode`."""
        var columns = List[NodeRef]()
        for column in range(size):  # pragma: no branch
            var parts = List[NodeRef]()
            for row in range(size):  # pragma: no branch
                var value = Float32(1) if row == column else Float32(0)
                if len(values) == size * size:
                    value = values[column * size + row]
                parts.append(self.graph.float(value))
            columns.append(self.graph.join(parts))
        if size == 3:
            return self.graph.mat3(columns[0], columns[1], columns[2])
        return self.graph.mat4(columns[0], columns[1], columns[2], columns[3])

    def matrix(
        mut self, element: Int, name: String, size: Int
    ) raises -> NodeRef:
        """Return an input that is a matrix, or the identity of a size when
        it is absent."""
        var found = self.input(element, name)
        if found.value >= 0:
            return found
        return self.matrix_of(List[Float32](), size)

    def transform(mut self, element: Int) raises -> NodeRef:
        """Return a `transformmatrix`: a vector2 and a vector3 take a one
        past their end when the matrix is wider than they are."""
        var width = _width(self.attr(element, "type"))
        var matrix = self.matrix(element, "mat", 4 if width == 4 else 3)
        var size = self.graph.type_of(self.graph.column(matrix, 0)).value
        var vector = self.wide(element, "in", width)
        if width == 2 and size == 3:
            vector = self.graph.join([vector, self.graph.float(1)])
        elif width < size:
            vector = self.cast(vector, 4)
        # The node's type cuts the result to its width.
        return self.graph.mul(matrix, vector)

    def create_matrix(mut self, element: Int) raises -> NodeRef:
        """Return a `creatematrix`: its inputs are the columns. A matrix44
        of vector3 inputs has zeros and one for its last row."""
        var size = _matrix_size(self.attr(element, "type"))
        if size == 0:
            raise Error("MaterialX: creatematrix makes a matrix")
        var columns = List[NodeRef]()
        for index in range(size):  # pragma: no branch
            var name = "in" + String(index + 1)
            var column = self.input(element, name)
            if column.value < 0:
                var parts = List[NodeRef]()
                for row in range(size):  # pragma: no branch
                    parts.append(
                        self.graph.float(
                            Float32(1) if row == index else Float32(0)
                        )
                    )
                column = self.graph.join(parts)
            elif size == 4 and self.graph.type_of(column).value == 3:
                column = self.graph.join(
                    [
                        column,
                        self.graph.float(
                            Float32(1) if index == 3 else Float32(0)
                        ),
                    ]
                )
            columns.append(column)
        if size == 3:
            return self.graph.mat3(columns[0], columns[1], columns[2])
        return self.graph.mat4(columns[0], columns[1], columns[2], columns[3])

    def invert_matrix(mut self, element: Int) raises -> NodeRef:
        """Return an `invertmatrix`. A value with no inverse gives the
        identity, as in three.js."""
        var child = self.child_named(element, "in")
        if child >= 0 and self.has(child, "value"):
            var size = _matrix_size(self.attr(child, "type"))
            var values = mtlx_numbers(self.attr(child, "value"))
            if len(values) == size * size and not _invertible(values, size):
                return self.matrix_of(List[Float32](), size)
        return self.graph.inverse(self.matrix(element, "in", 3))

    def binary(mut self, tag: String, a: NodeRef, b: NodeRef) raises -> NodeRef:
        """Return a node of two inputs."""
        ref g = self.graph
        if tag == "add":
            return g.add(a, b)
        if tag == "subtract":
            return g.sub(a, b)
        if tag == "multiply":
            return g.mul(a, b)
        if tag == "divide":
            return g.div(a, b)
        if tag == "modulo":
            return g.mod(a, b)
        if tag == "power":
            return g.pow(a, b)
        if tag == "min":
            return g.min(a, b)
        if tag == "max":
            return g.max(a, b)
        if tag == "and":
            return g.logical_and(a, b)
        if tag == "or":
            return g.logical_or(a, b)
        if tag == "xor":
            return g.logical_xor(a, b)
        if tag == "safepower":
            # The sign kept, the power of the size.
            return g.mul(g.sign(a), g.pow(g.abs(a), b))
        # A default takes the other input's width, and three with none.
        var width = max(g.type_of(a).value, g.type_of(b).value)
        if width == 1 or tag == "crossproduct":
            width = 3
        var first = self.cast(a, width)
        var second = self.cast(b, width)
        if tag == "dotproduct":
            return self.graph.dot(first, second)
        if tag == "crossproduct":
            return self.graph.cross(first, second)
        return self.graph.distance(first, second)

    def unary(mut self, tag: String, x: NodeRef) raises -> NodeRef:
        """Return a node of one input."""
        ref g = self.graph
        if tag == "absval":
            return g.abs(x)
        if tag == "sign":
            return g.sign(x)
        if tag == "floor":
            return g.floor(x)
        if tag == "ceil":
            return g.ceil(x)
        if tag == "round":
            return g.round(x)
        if tag == "sin":
            return g.sin(x)
        if tag == "cos":
            return g.cos(x)
        if tag == "tan":
            return g.tan(x)
        if tag == "asin":
            return g.asin(x)
        if tag == "acos":
            return g.acos(x)
        if tag == "sqrt":
            return g.sqrt(x)
        if tag == "ln":
            return g.log(x)
        if tag == "exp":
            return g.exp(x)
        if tag == "fract":
            return g.fract(x)
        if tag == "not":
            return g.logical_not(x)
        var size = g.length(x)
        if tag == "magnitude":
            return size
        # A vector of no length is zero.
        var squared = g.mul(size, size)
        return g.select(
            g.less_than(squared, g.float(1e-8)),
            g.float(0),
            g.div(x, g.sqrt(g.max(squared, g.float(1e-8)))),
        )

    def remap(mut self, element: Int, ranged: Bool) raises -> NodeRef:
        """Return a `remap`, or a `range`, which bends the middle by a gamma
        and can hold the result between its ends."""
        var x = self.arg(element, "in")
        var in_low = self.arg(element, "inlow")
        var low = self.arg(element, "outlow")
        var high = self.arg(element, "outhigh")
        ref g = self.graph
        var span = g.sub(self.arg(element, "inhigh"), in_low)
        # With no span, every input is the low end.
        var empty = g.less_than(g.abs(span), g.float(1e-8))
        var unit = g.div(g.sub(x, in_low), g.select(empty, g.float(1), span))
        if ranged:
            unit = self.bend(unit, self.arg(element, "gamma"))
        var found = g.select(
            empty, low, g.add(g.mul(unit, g.sub(high, low)), low)
        )
        if not ranged:
            return found
        return g.select(
            self.arg(element, "doclamp"), g.min(g.max(found, low), high), found
        )

    def bend(mut self, x: NodeRef, gamma: NodeRef) raises -> NodeRef:
        """Return a value to the power of one over a gamma, its sign kept."""
        return self.binary(
            "safepower", x, self.graph.div(self.graph.float(1), gamma)
        )

    def smooth(
        mut self, x: NodeRef, low: NodeRef, high: NodeRef
    ) raises -> NodeRef:
        """Return three.js's `mx_smoothstep`: a step at `high` when it is
        not over `low`."""
        ref g = self.graph
        var span = g.max(g.abs(g.sub(high, low)), g.float(1e-6))
        var t = g.saturate(g.div(g.sub(x, low), span))
        var curve = g.mul(g.mul(t, t), g.sub(g.float(3), g.mul(g.float(2), t)))
        return g.mix(curve, g.step(high, x), g.step(high, low))

    def edge(mut self, center: NodeRef, x: NodeRef) raises -> NodeRef:
        """Return three.js's `mx_aastep`: a step as wide as a pixel."""
        ref g = self.graph
        var width = g.mul(
            g.length(g.join([g.dfdx(x), g.dfdy(x)])), g.float(0.70710677)
        )
        return g.smoothstep(g.sub(center, width), g.add(center, width), x)

    def saturate(mut self, color: NodeRef, amount: NodeRef) raises -> NodeRef:
        """Return a color moved from its Rec. 709 gray, TSL's
        `saturation`."""
        ref g = self.graph
        var gray = g.dot(color, g.vec3(0.2126, 0.7152, 0.0722))
        return g.max(g.mix(gray, color, amount), g.float(0))

    def contrast(
        mut self, x: NodeRef, amount: NodeRef, pivot: NodeRef
    ) raises -> NodeRef:
        """Return a value moved from a pivot."""
        ref g = self.graph
        return g.add(g.mul(g.sub(x, pivot), amount), pivot)

    def with_alpha(mut self, rgb: NodeRef, source: NodeRef) raises -> NodeRef:
        """Return a color with the alpha of a `vec4`, or alone."""
        if self.graph.type_of(source).value < 4:
            return rgb
        return self.graph.join([rgb, self.graph.swizzle(source, "w")])

    def color_correct(mut self, element: Int) raises -> NodeRef:
        """Return a `colorcorrect`: hue, saturation, gamma, lift, gain,
        contrast and exposure, in that order."""
        var input = self.arg(element, "in")
        var hsv = self.rgb_to_hsv(self.cast(input, 3))
        var hue = self.wide(element, "hue", 1)
        var nothing = self.graph.vec2(0, 0)
        var color = self.hsv_to_rgb(
            self.graph.add(hsv, self.graph.join([hue, nothing]))
        )
        color = self.saturate(color, self.arg(element, "saturation"))
        color = self.bend(color, self.arg(element, "gamma"))
        var lift = self.arg(element, "lift")
        color = self.graph.add(
            self.graph.mul(color, self.graph.one_minus(lift)), lift
        )
        color = self.contrast(
            self.graph.mul(color, self.arg(element, "gain")),
            self.arg(element, "contrast"),
            self.arg(element, "contrastpivot"),
        )
        color = self.graph.mul(
            color, self.graph.exp2(self.arg(element, "exposure"))
        )
        return self.with_alpha(color, input)

    def blend(
        mut self, tag: String, fg: NodeRef, bg: NodeRef, amount: NodeRef
    ) raises -> NodeRef:
        """Return one color over another, mixed with the one below."""
        ref g = self.graph
        var one = g.float(1)
        var over: NodeRef
        if tag == "minus":
            over = g.sub(bg, fg)
        elif tag == "difference":
            over = g.abs(g.sub(bg, fg))
        elif tag == "screen":
            over = g.sub(one, g.mul(g.sub(one, fg), g.sub(one, bg)))
        elif tag == "overlay":
            var two = g.float(2)
            over = g.mix(
                g.mul(g.mul(two, fg), bg),
                g.sub(one, g.mul(g.mul(two, g.sub(one, fg)), g.sub(one, bg))),
                g.step(g.float(0.5), bg),
            )
        else:
            # Zero where the divisor is.
            var by = fg if tag == "burn" else g.sub(one, fg)
            var empty = g.less_than(g.abs(by), g.float(1e-6))
            var safe = g.select(empty, one, by)
            over = g.sub(
                one, g.div(g.sub(one, bg), safe)
            ) if tag == "burn" else g.div(bg, safe)
            return g.select(empty, g.float(0), g.mix(bg, over, amount))
        return g.mix(bg, over, amount)

    def place(mut self, element: Int, tag: String) raises -> NodeRef:
        """Return a noise's point: a coordinate for a `2d` one, and a
        position for a `3d` one."""
        if tag.endswith("2d"):
            return self.wide(element, "texcoord", 2)
        return self.wide(element, "position", 3)

    def noise(mut self, element: Int, tag: String) raises -> NodeRef:
        """Return Perlin noise or its octaves, one for each component of the
        node's type."""
        var at = self.place(element, tag)
        var flat = tag.endswith("2d")
        var fractal = tag.startswith("fractal")
        var width = _width(self.attr(element, "type"))
        var apart: List[Float32]
        if fractal:
            apart = [19, 193, 17]
        else:
            apart = [19, 73, 29]
        var found: NodeRef
        if width == 1:
            found = self.octaves(element, at, fractal, False)
        elif width == 3 or (width == 2 and not fractal):
            found = self.octaves(element, at, fractal, True)
            if width == 2:
                found = self.graph.swizzle(found, "xy")
        else:
            # The last component is noise at another place.
            var there = self.graph.add(
                at,
                self.graph.vec2(apart[0], apart[1]) if flat else (
                    self.graph.vec3(apart[0], apart[1], apart[2])
                ),
            )
            found = self.graph.join(
                [
                    self.octaves(element, at, fractal, width == 4),
                    self.octaves(element, there, fractal, False),
                ]
            )
        found = self.graph.mul(found, self.arg(element, "amplitude"))
        if fractal:
            return found
        return self.graph.add(found, self.arg(element, "pivot"))

    def octaves(
        mut self, element: Int, at: NodeRef, fractal: Bool, three: Bool
    ) raises -> NodeRef:
        """Return one or three components of Perlin noise, or of its octaves
        summed."""
        if not fractal:
            return self.graph.perlin_noise_vec3(
                at
            ) if three else self.graph.perlin_noise(at)
        var count = _counted(
            self.input_value(element, "octaves"),
            MAX_LOOP_COUNT,
            "MaterialX: fractal noise takes from zero to "
            + String(MAX_LOOP_COUNT)
            + " whole octaves",
        )
        var lacunarity = self.wide(element, "lacunarity", 1)
        var diminish = self.wide(element, "diminish", 1)
        ref g = self.graph
        var total = g.Var(g.vec3(0, 0, 0) if three else g.float(0))
        var weight = g.Var(g.float(1))
        var place = g.Var(at)
        _ = g.Loop(count)
        var here = g.get(place)
        var octave = g.perlin_noise_vec3(here) if three else g.perlin_noise(
            here
        )
        g.assign(total, g.add(g.get(total), g.mul(g.get(weight), octave)))
        g.assign(weight, g.mul(g.get(weight), diminish))
        g.assign(place, g.mul(here, lacunarity))
        g.End()
        return g.get(total)

    def random(
        mut self, x: NodeRef, seed: NodeRef, scale: Float32
    ) raises -> NodeRef:
        """Return a number from zero to one that an input and a seed name."""
        ref g = self.graph
        return g.cell_noise_float(g.join([g.mul(x, g.float(scale)), seed]))

    def random_color(mut self, element: Int) raises -> NodeRef:
        """Return a `randomcolor`: a hue, a saturation and a brightness, each
        at random in its range."""
        var x = self.wide(element, "in", 1)
        var seed = self.wide(element, "seed", 1)
        var names: List[String] = ["hue", "saturation", "brightness"]
        var moved: List[Float32] = [413.3, 1522.4, 1813.8]
        var parts = List[NodeRef]()
        for index in range(3):  # pragma: no branch
            var low = self.wide(element, names[index] + "low", 1)
            var high = self.wide(element, names[index] + "high", 1)
            var place = self.graph.ceil(
                self.graph.add(seed, self.graph.float(moved[index]))
            )
            var found = self.random(x, place, 4096)
            parts.append(
                self.graph.add(
                    low, self.graph.mul(found, self.graph.sub(high, low))
                )
            )
        return self.hsv_to_rgb(self.graph.join(parts))

    def polynomial(
        mut self, x: NodeRef, factors: List[Float32]
    ) raises -> NodeRef:
        """Return a polynomial, its highest power first."""
        ref g = self.graph
        var total = g.float(factors[0])
        for index in range(1, len(factors)):  # pragma: no branch
            total = g.add(g.mul(total, x), g.float(factors[index]))
        return total

    def blackbody(mut self, temperature: NodeRef) raises -> NodeRef:
        """Return the color of a black body at a temperature in kelvins,
        from 800 to 25000."""
        var kelvin = self.graph.clamp(
            temperature, self.graph.float(800), self.graph.float(25000)
        )
        var hot = self.graph.greater_than_equal(kelvin, self.graph.float(4000))
        var warm = self.graph.greater_than_equal(kelvin, self.graph.float(2222))
        var t = self.graph.div(self.graph.float(1000), kelvin)
        var x = self.graph.select(
            hot,
            self.polynomial(t, [-3.0258469, 2.1070379, 0.2226347, 0.24039]),
            self.polynomial(t, [-0.2661239, -0.234358, 0.8776956, 0.17991]),
        )
        var y = self.graph.select(
            hot,
            self.polynomial(x, [3.081758, -5.8733867, 3.75112997, -0.37001483]),
            self.graph.select(
                warm,
                self.polynomial(
                    x, [-0.9549476, -1.37418593, 2.09137015, -0.16748867]
                ),
                self.polynomial(
                    x, [-1.1063814, -1.3481102, 2.18555832, -0.20219683]
                ),
            ),
        )
        ref g = self.graph
        # The chromaticity at a luminance of one, as linear Rec. 709.
        var z = g.sub(g.one_minus(x), y)
        var xyz = g.join([g.div(x, y), g.float(1), g.div(z, y)])
        var rgb = g.join(
            [
                g.dot(xyz, g.vec3(3.2406, -1.5372, -0.4986)),
                g.dot(xyz, g.vec3(-0.9689, 1.8758, 0.0415)),
                g.dot(xyz, g.vec3(0.0557, -0.204, 1.057)),
            ]
        )
        return g.max(rgb, g.float(0))

    def artistic_ior(mut self, element: Int, port: String) raises -> NodeRef:
        """Return an `artistic_ior`: the `ior` of a metal, or its
        `extinction`, from the colors it reflects."""
        var wanted = self.wide(element, "reflectivity", 3)
        var edge = self.wide(element, "edge_color", 3)
        ref g = self.graph
        var one = g.float(1)
        var r = g.clamp(wanted, g.float(0), g.float(0.99))
        var root = g.sqrt(r)
        var ior = g.mix(
            g.div(g.add(one, root), g.sub(one, root)),
            g.div(g.sub(one, r), g.add(one, r)),
            edge,
        )
        if port != "extinction":
            return ior
        var over = g.add(ior, one)
        var under = g.sub(ior, one)
        var squared = g.div(
            g.sub(g.mul(g.mul(over, over), r), g.mul(under, under)),
            g.sub(one, r),
        )
        return g.sqrt(g.max(squared, g.float(0)))

    def rgb_to_hsv(mut self, c: NodeRef) raises -> NodeRef:
        """Return MaterialX's `mx_rgbtohsv`: hue, saturation and value,
        each zero to one."""
        ref g = self.graph
        var r = g.swizzle(c, "x")
        var gr = g.swizzle(c, "y")
        var b = g.swizzle(c, "z")
        var top = g.max(r, g.max(gr, b))
        var bottom = g.min(r, g.min(gr, b))
        var delta = g.sub(top, bottom)
        var saturation = g.select(
            g.greater_than(top, g.float(0)), g.div(delta, top), g.float(0)
        )
        var safe = g.select(
            g.greater_than(delta, g.float(0)), delta, g.float(1)
        )
        # The hue's sixth by which channel is the largest.
        var from_red = g.div(g.sub(gr, b), safe)
        var from_green = g.add(g.float(2), g.div(g.sub(b, r), safe))
        var from_blue = g.add(g.float(4), g.div(g.sub(r, gr), safe))
        var sixth = g.select(
            g.greater_than_equal(r, top),
            from_red,
            g.select(g.greater_than_equal(gr, top), from_green, from_blue),
        )
        var hue = g.div(sixth, g.float(6))
        hue = g.select(
            g.less_than(hue, g.float(0)), g.add(hue, g.float(1)), hue
        )
        hue = g.select(g.greater_than(delta, g.float(0)), hue, g.float(0))
        return g.join([hue, saturation, top])

    def hsv_to_rgb(mut self, c: NodeRef) raises -> NodeRef:
        """Return MaterialX's `mx_hsvtorgb`, the inverse of `rgb_to_hsv`,
        as a continuous function of the hue."""
        ref g = self.graph
        var hue = g.swizzle(c, "x")
        var s = g.swizzle(c, "y")
        var v = g.swizzle(c, "z")
        var k = g.vec3(0, 2.0 / 3.0, 1.0 / 3.0)
        var p = g.abs(
            g.sub(
                g.mul(g.fract(g.add(g.join([hue, hue, hue]), k)), g.float(6)),
                g.float(3),
            )
        )
        var rgb = g.clamp(g.sub(p, g.float(1)), g.float(0), g.float(1))
        return g.mul(v, g.mix(g.vec3(1, 1, 1), rgb, s))

    def place2d(mut self, element: Int) raises -> NodeRef:
        """Return MaterialX's `place2d` about the pivot: scale, rotate, then
        move, or the other way round for an `operationorder` of one."""
        var pivot = self.arg(element, "pivot")
        var scale = self.arg(element, "scale")
        var turn = self.wide(element, "rotate", 1)
        var offset = self.arg(element, "offset")
        var at = self.graph.sub(self.wide(element, "texcoord", 2), pivot)
        if self.input_value(element, "operationorder") < 0.5:
            at = self.rotate2d(self.graph.div(at, scale), turn)
            at = self.graph.sub(at, offset)
        else:
            at = self.rotate2d(self.graph.sub(at, offset), turn)
            at = self.graph.div(at, scale)
        return self.graph.add(at, pivot)

    def rotate2d(mut self, at: NodeRef, degrees: NodeRef) raises -> NodeRef:
        """Return MaterialX's `mx_rotate_vector2`: a point turned by an
        angle in degrees."""
        ref g = self.graph
        var turn = g.radians(degrees)
        var sine = g.sin(turn)
        var cosine = g.cos(turn)
        var x = g.swizzle(at, "x")
        var y = g.swizzle(at, "y")
        return g.join(
            [
                g.add(g.mul(cosine, x), g.mul(sine, y)),
                g.sub(g.mul(cosine, y), g.mul(sine, x)),
            ]
        )

    def rotate3d(
        mut self, at: NodeRef, degrees: NodeRef, axis: NodeRef
    ) raises -> NodeRef:
        """Return MaterialX's `mx_rotate_vector3`: a point turned about an
        axis by an angle in degrees, Rodrigues' formula. MaterialX multiplies
        a row by a matrix, so the turn is clockwise."""
        ref g = self.graph
        var unit = g.normalize(axis)
        var turn = g.radians(degrees)
        var sine = g.sin(turn)
        var cosine = g.cos(turn)
        var along = g.mul(unit, g.mul(g.dot(unit, at), g.one_minus(cosine)))
        return g.add(
            g.add(g.mul(at, cosine), g.mul(g.cross(at, unit), sine)), along
        )


def _set_surface(
    mut reader: _Reader, shader: Int, mut material: Material
) raises:
    """Give a material a shader's inputs, three.js's `setMaterial`."""
    var kind = reader.tag(shader)
    if kind == "standard_surface":
        _set_standard(reader, shader, material)
    elif kind == "gltf_pbr":
        _set_gltf(reader, shader, material)
    elif kind == "open_pbr_surface":
        _set_open_pbr(reader, shader, material)
    elif kind == "surface_unlit":
        _set_unlit(reader, shader, material)
    elif kind == "displacement":
        _set_displacement(reader, shader)
    else:
        raise Error("MaterialX: the surface " + kind + " is not read")


def _set_shared(
    mut reader: _Reader,
    shader: Int,
    mut material: Material,
    roughness: String,
    metalness: String,
    specular: String,
    ior: String,
) raises:
    """Set what each physical surface has, under the name it gives each."""
    if len(reader.literal(shader, roughness)) > 0:
        material.roughness = reader.number(shader, roughness)
    else:
        reader.graph.set_output(
            ROUGHNESS_NODE, reader.wide(shader, roughness, 1)
        )
    if len(reader.literal(shader, metalness)) > 0:
        material.metalness = reader.number(shader, metalness)
    else:
        reader.graph.set_output(
            METALNESS_NODE, reader.wide(shader, metalness, 1)
        )
    material.specular_intensity = reader.number(shader, specular)
    material.specular_color = reader.color(shader, "specular_color")
    material.ior = reader.number(shader, ior)


def _set_normal(
    mut reader: _Reader, shader: Int, name: String, coat: String
) raises:
    """Set the surface's normal. A normal here is in world space, and the
    output is an offset from the surface's own, where three.js's
    `normalNode` replaces it."""
    if reader.child_named(shader, coat) >= 0:
        raise Error(
            "MaterialX: the normal of a coat, " + coat + ", is not read"
        )
    if reader.child_named(shader, name) < 0:
        return
    var normal = reader.wide(shader, name, 3)
    reader.graph.set_output(
        NORMAL_NODE, reader.graph.sub(normal, reader.graph.normal_world())
    )


def _set_glow(
    mut reader: _Reader, shader: Int, name: String, weight: String
) raises:
    """Set the light a surface gives off: a color by a weight."""
    if reader.matters(shader, name, 0) and reader.matters(shader, weight, 0):
        var glow = reader.graph.mul(
            reader.wide(shader, name, 3), reader.arg(shader, weight)
        )
        reader.graph.set_output(EMISSIVE_NODE, reader.cast(glow, 3))


def _set_opacity(mut reader: _Reader, shader: Int, name: String) raises -> Bool:
    """Set the opacity, and return whether it is one that is not one."""
    if not reader.matters(shader, name, 1):
        return False
    reader.graph.set_output(OPACITY_NODE, reader.wide(shader, name, 1))
    return True


def _transmit(mut material: Material, amount: Float32, depth: Float32):
    """Let light through a material: a thickness of one with no depth,
    three.js's `setTransmissionFlags`."""
    material.transmission = amount
    material.thickness = Length(depth if depth != 0 else 1, METER)
    material.side = DOUBLE_SIDE
    material.transparent = True


def _set_film(
    mut material: Material, weight: Float32, ior: Float32, thickness: Float32
):
    """Give a material a thin film, its thickness in nanometers."""
    material.iridescence = weight
    material.iridescence_ior = ior
    material.iridescence_thickness_minimum = Length(thickness, NANOMETER)
    material.iridescence_thickness_maximum = Length(thickness, NANOMETER)


def _set_standard(
    mut reader: _Reader, shader: Int, mut material: Material
) raises:
    """Read a `standard_surface`, three.js's `applyStandardSurface`: a value
    as the material's own number, and a graph as a node output."""
    var color = reader.graph.mul(
        reader.arg(shader, "base"), reader.wide(shader, "base_color", 3)
    )
    if reader.matters(shader, "coat", 0):
        color = reader.graph.mul(color, reader.arg(shader, "coat_color"))
        material.clearcoat = reader.number(shader, "coat")
        material.clearcoat_roughness = reader.number(shader, "coat_roughness")
    if reader.matters(shader, "transmission", 0):
        # The surface's own color goes as the light goes through.
        color = reader.graph.mix(
            color,
            reader.arg(shader, "transmission_color"),
            reader.arg(shader, "transmission"),
        )
        _transmit(
            material,
            reader.number(shader, "transmission"),
            reader.number(shader, "transmission_depth"),
        )
    reader.graph.set_output(COLOR_NODE, reader.cast(color, 3))
    if _set_opacity(reader, shader, "opacity"):
        material.transparent = True
    _set_shared(
        reader,
        shader,
        material,
        "specular_roughness",
        "metalness",
        "specular",
        "specular_IOR",
    )
    material.anisotropy = reader.number(shader, "specular_anisotropy")
    material.anisotropy_rotation = Angle(
        reader.number(shader, "specular_rotation"), RADIAN
    )
    if reader.matters(shader, "thin_film_thickness", 0):
        _set_film(
            material,
            1,
            clamp(reader.number(shader, "thin_film_IOR"), 1, 2.333),
            reader.number(shader, "thin_film_thickness"),
        )
    if reader.matters(shader, "sheen", 0):
        material.sheen = reader.number(shader, "sheen")
        material.sheen_color = reader.color(shader, "sheen_color")
        material.sheen_roughness = reader.number(shader, "sheen_roughness")
    _set_normal(reader, shader, "normal", "coat_normal")
    _set_glow(reader, shader, "emission_color", "emission")


def _set_gltf(mut reader: _Reader, shader: Int, mut material: Material) raises:
    """Read a `gltf_pbr`, three.js's `applyGltfPbrSurface`."""
    reader.graph.set_output(COLOR_NODE, reader.wide(shader, "base_color", 3))
    _set_shared(
        reader, shader, material, "roughness", "metallic", "specular", "ior"
    )
    if reader.matters(shader, "occlusion", 1):
        reader.graph.set_output(AO_NODE, reader.wide(shader, "occlusion", 1))
    # Zero is opaque, one is a mask, and two is a blend.
    var mode = reader.number(shader, "alpha_mode")
    if mode != 0 and _set_opacity(reader, shader, "alpha") and mode == 2:
        material.transparent = True
    if mode == 1:
        material.alpha_test = reader.number(shader, "alpha_cutoff")
    material.attenuation_color = reader.color(shader, "attenuation_color")
    if reader.child_named(shader, "attenuation_distance") >= 0:
        material.attenuation_distance = Length(
            reader.number(shader, "attenuation_distance"), METER
        )
    elif reader.child_named(shader, "attenuation_color") >= 0:
        # A color with no distance still shows.
        material.attenuation_distance = Length(1, METER)
    material.thickness = Length(reader.number(shader, "thickness"), METER)
    if reader.matters(shader, "transmission", 0):
        _transmit(
            material,
            reader.number(shader, "transmission"),
            reader.number(shader, "thickness"),
        )
    if reader.matters(shader, "clearcoat", 0):
        material.clearcoat = reader.number(shader, "clearcoat")
        material.clearcoat_roughness = reader.number(
            shader, "clearcoat_roughness"
        )
    if reader.matters(shader, "sheen_color", 0):
        material.sheen = 1
        material.sheen_color = reader.color(shader, "sheen_color")
        material.sheen_roughness = reader.number(shader, "sheen_roughness")
    if reader.matters(shader, "iridescence", 0):
        _set_film(
            material,
            reader.number(shader, "iridescence"),
            reader.number(shader, "iridescence_ior"),
            reader.number(shader, "iridescence_thickness"),
        )
    material.dispersion = reader.number(shader, "dispersion")
    material.anisotropy = reader.number(shader, "anisotropy_strength")
    material.anisotropy_rotation = Angle(
        reader.number(shader, "anisotropy_rotation"), RADIAN
    )
    _set_normal(reader, shader, "normal", "clearcoat_normal")
    _set_glow(reader, shader, "emissive", "emissive_strength")


def _set_open_pbr(
    mut reader: _Reader, shader: Int, mut material: Material
) raises:
    """Read an `open_pbr_surface`, three.js's `applyOpenPbrSurface`."""
    var color = reader.graph.mul(
        reader.arg(shader, "base_weight"), reader.wide(shader, "base_color", 3)
    )
    reader.graph.set_output(COLOR_NODE, reader.cast(color, 3))
    _set_shared(
        reader,
        shader,
        material,
        "specular_roughness",
        "base_metalness",
        "specular_weight",
        "specular_ior",
    )
    material.anisotropy = reader.number(shader, "specular_roughness_anisotropy")
    if reader.matters(shader, "coat_weight", 0):
        # The weight by how much the coat reflects head on, against the 0.04
        # that a clearcoat has.
        var ior = reader.number(shader, "coat_ior")
        var facing = (ior - 1) / (ior + 1)
        material.clearcoat = clamp(
            reader.number(shader, "coat_weight") * (facing * facing / 0.04),
            0,
            1,
        )
        material.clearcoat_roughness = reader.number(shader, "coat_roughness")
    if reader.matters(shader, "fuzz_weight", 0):
        material.sheen = reader.number(shader, "fuzz_weight")
        material.sheen_color = reader.color(shader, "fuzz_color")
        material.sheen_roughness = (
            reader.number(shader, "fuzz_roughness") ** 1.5
        )
    if reader.matters(shader, "transmission_weight", 0):
        var depth = reader.number(shader, "transmission_depth")
        _transmit(material, reader.number(shader, "transmission_weight"), depth)
        material.attenuation_color = reader.color(shader, "transmission_color")
        if depth != 0:
            material.attenuation_distance = Length(depth, METER)
            if reader.number(shader, "geometry_thin_walled") != 0:
                material.thickness = Length(0, METER)
        material.dispersion = (
            reader.number(shader, "transmission_dispersion_scale")
            * 20
            / reader.number(shader, "transmission_dispersion_abbe_number")
        )
    if _set_opacity(reader, shader, "geometry_opacity"):
        material.transparent = True
    if reader.matters(shader, "thin_film_weight", 0):
        # A micrometer here is a thousand nanometers there.
        _set_film(
            material,
            reader.number(shader, "thin_film_weight"),
            reader.number(shader, "thin_film_ior"),
            reader.number(shader, "thin_film_thickness") * 1000,
        )
    _set_normal(reader, shader, "geometry_normal", "geometry_coat_normal")
    _set_glow(reader, shader, "emission_color", "emission_luminance")


def _set_unlit(mut reader: _Reader, shader: Int, mut material: Material) raises:
    """Read a `surface_unlit`, three.js's `applySurfaceUnlit`: a color that
    covers by its opacity, and lets the rest through."""
    material.kind = BASIC
    var opacity = reader.wide(shader, "opacity", 1)
    var color = reader.graph.mul(
        reader.graph.mul(
            reader.wide(shader, "emission_color", 3),
            reader.arg(shader, "emission"),
        ),
        opacity,
    )
    reader.graph.set_output(COLOR_NODE, color)
    if not reader.matters(shader, "opacity", 1) and not reader.matters(
        shader, "transmission", 0
    ):
        return
    var passed = reader.graph.mul(
        reader.wide(shader, "transmission_color", 3),
        reader.arg(shader, "transmission"),
    )
    ref g = reader.graph
    var through = g.mix(g.vec3(1, 1, 1), passed, opacity)
    var third = Float32(1) / 3
    g.set_output(
        OPACITY_NODE, g.one_minus(g.dot(through, g.vec3(third, third, third)))
    )
    material.transparent = True
    # The color is already multiplied by the opacity.
    material.blending = custom_blending(ONE_FACTOR, ONE_MINUS_SRC_ALPHA_FACTOR)


def _set_displacement(mut reader: _Reader, shader: Int) raises:
    """Read a `displacement`, three.js's `applyDisplacement`: a height along
    the normal, or a vector about it, whose last part is the height."""
    if not reader.matters(shader, "displacement", 0):
        return
    reader.vertex = True
    var height = reader.arg(shader, "displacement")
    if reader.graph.type_of(height).value > 1:
        height = reader.graph.swizzle(reader.cast(height, 3), "z")
    height = reader.graph.mul(height, reader.wide(shader, "scale", 1))
    var normal = reader.geometric("Nobject")
    reader.vertex = False
    ref g = reader.graph
    g.set_output(
        POSITION_NODE, g.add(g.position_local(), g.mul(normal, height))
    )


def read_materialx(
    text: String, mut assets: Assets, base: String = ""
) raises -> MaterialXMaterials:
    """Read a MaterialX document's materials into the store, three.js's
    `MaterialXLoader.parse`.

    Args:
        text: The `.mtlx` document.
        assets: Where the materials, their programs and their textures go.
        base: What each image's path is read after: the document's folder,
            with its slash.

    Returns:
        Each material's name and id.

    Raises:
        Error: If the document is not XML, names an element that is not
            there, uses a node this port does not read, or an image cannot
            be read.
    """
    var reader = _Reader(parse_xml(text), base, assets.textures.count())
    return _read(reader, assets)


def read_materialx[
    F: def(MaterialXNode, String) raises -> Optional[NodeRef], //
](
    text: String, mut assets: Assets, base: String, resolver: F
) raises -> MaterialXMaterials:
    """Read a MaterialX document's materials with a resolver for the nodes
    of the caller, three.js's `parse` with a `nodeResolver`.

    The loader asks the resolver for each node before it reads the node
    itself: before a graph of the document that implements the node, and
    before the library. It does not ask for a `separate` node, for a value
    or for a connection. It asks once for each output that is connected.

    Args:
        text: The `.mtlx` document.
        assets: Where the materials, their programs and their textures go.
        base: What each image's path is read after: the document's folder,
            with its slash, or an empty string.
        resolver: Takes the node and the output that is asked for, empty
            for the default output. Returns a node of `graph()`, or nothing
            to leave the node to the loader. For an output such as `outx`,
            the loader takes that channel of the node.

    Returns:
        Each material's name and id.

    Raises:
        Error: Everything `read_materialx` raises with no resolver, what
            the resolver raises, and if its node is not in the graph.
    """
    var reader = _Reader(parse_xml(text), base, assets.textures.count())
    reader.resolver = _Resolver(
        OpaquePointer[_Untracked](
            unsafe_from_address=Int(Pointer(to=resolver))
        ),
        _ask[F],
    )
    return _read(reader, assets)


def _read(mut reader: _Reader, mut assets: Assets) raises -> MaterialXMaterials:
    """Add a document's materials to the store."""
    var names = List[String]()
    var programs = List[NodeGraph]()
    var shaded = List[Bool]()
    var materials = List[Material]()
    var root = reader.document.root()
    var children = reader.document.children(root)
    for index in range(len(children)):
        var entry = children[index]
        if reader.tag(entry) != "surfacematerial":
            continue
        reader.begin()
        var material = Material(Color(255, 255, 255), kind=PHYSICAL)
        var graphed = False
        var inputs = reader.document.children(entry)
        for at in range(len(inputs)):
            # three.js reads the front of a surface only.
            if reader.attr(inputs[at], "name") == "backsurfaceshader":
                continue
            var shader = reader.shader(inputs[at])
            if shader >= 0:
                _set_surface(reader, shader, material)
                graphed = True
        names.append(reader.attr(entry, "name"))
        programs.append(reader.graph.copy())
        shaded.append(graphed)
        materials.append(material^)
    if len(names) == 0:
        # No surface: each node graph's `out` is the color of an unlit
        # material, three.js's `toBasicMaterial`.
        for index in range(len(children)):
            var entry = children[index]
            if (
                reader.tag(entry) != "nodegraph"
                or reader.attr(entry, "nodedef") != ""
                or reader.implements(entry)
            ):
                continue
            var output = reader.child_named(entry, "out")
            if output < 0:
                continue
            reader.begin()
            reader.graph.set_output(
                COLOR_NODE, reader.cast(reader.node(output), 3)
            )
            names.append(reader.attr(entry, "name"))
            programs.append(reader.graph.copy())
            shaded.append(True)
            materials.append(Material(Color(255, 255, 255), kind=BASIC))
    # Every image the graphs read, in the order they were given ids.
    for index in range(len(reader.pending)):
        _ = assets.textures.add(Texture(copy=reader.pending[index]))
    var ids = List[MaterialId]()
    for index in range(len(materials)):
        var material = materials[index].copy()
        # A material with no shader runs no program.
        if shaded[index]:
            material.nodes = assets.programs.add(programs[index].compile())
        ids.append(assets.materials.add(material))
    return MaterialXMaterials(names^, ids^)


def load_materialx(
    path: String, mut assets: Assets
) raises -> MaterialXMaterials:
    """Read a `.mtlx` file's materials into the store, its images read from
    beside it: three.js's `MaterialXLoader.load`.

    Args:
        path: The file.
        assets: Where the materials, their programs and their textures go.

    Returns:
        Each material's name and id.

    Raises:
        Error: Everything `read_materialx` raises, and if the file cannot be
            read.
    """
    return read_materialx(Path(path).read_text(), assets, path_directory(path))


def load_materialx[
    F: def(MaterialXNode, String) raises -> Optional[NodeRef], //
](path: String, mut assets: Assets, resolver: F) raises -> MaterialXMaterials:
    """Read a `.mtlx` file's materials with a resolver for the nodes of the
    caller. See `read_materialx`.

    Args:
        path: The file.
        assets: Where the materials, their programs and their textures go.
        resolver: What `read_materialx` takes.

    Returns:
        Each material's name and id.

    Raises:
        Error: Everything `read_materialx` raises, and if the file cannot be
            read.
    """
    return read_materialx(
        Path(path).read_text(), assets, path_directory(path), resolver
    )
