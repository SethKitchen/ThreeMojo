# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""A drawing of layers, blocks and entities, read and written as DXF text.

A `Drawing` holds layers, blocks and entities in three lists. Each entity
names its layer by a `LayerId`. A block is a named list of entities with
a base point. An insert places a block by a `BlockId`, with a place, a
scale and a rotation. Coordinates are in drawing units. A drawing does not
give its unit a length. Angles are `Angle64` values.

`parse_dxf` reads the `LAYER`, `STYLE` and `BLOCK_RECORD` tables of the
`TABLES` section, the `BLOCKS` section and the `ENTITIES` section. `parse_dxf_bytes` reads the same
records from a text file or from a binary DXF file. It reads `POINT`, `LINE`, `CIRCLE`,
`ARC`, `ELLIPSE`, `SPLINE`, `TEXT`, `MTEXT`, `INSERT`, `LWPOLYLINE`, and
`POLYLINE` with its `VERTEX` records. A polyline keeps the start width
and the end width of each segment. It keeps the flag that draws its
line type across its vertices. An entity keeps its thickness of
group 39. A spline keeps its knot tolerance,
its control-point tolerance and its fit tolerance. An `MTEXT` becomes text of more than
one line, without its format codes. The reader keeps those codes on
the text. When every letter has one height,
the text takes that height. When every letter has one color, the text
takes that color. When every letter has one font, the text takes that
font. `paragraph_letters` keeps the font of each letter. A `HATCH` keeps its loops, the
name and the lines of its pattern, and its seed points. A gradient hatch
keeps its colors, its angle and its name. A `DIMENSION`
becomes an insert of the block that holds its lines, arrows and text.
The reader keeps the definition points, the style, the type and the
measurement of the dimension, and `write_dxf` writes it as a
`DIMENSION`. An `ACAD_TABLE` becomes an
insert of its block in the same way. A `SOLID`, a `TRACE` and a `3DFACE`
become filled closed polylines, and a `LEADER` becomes an open polyline. A
`3DFACE` keeps the flags of its invisible edges. When
`$SPLFRAME` is on, those edges are drawn. When the arrowhead of a
leader is on, the reader also keeps a filled closed triangle at the
first vertex. A `MULTILEADER` becomes an open polyline for each
leader line and a text for its text content. When the content is a
block, the reader keeps an insert of that block and the attributes of
that insert. When the arrow size is
above zero, each leader line also keeps a filled closed triangle at
its first vertex. A polyface `POLYLINE` or a `MESH` has one filled
outline per face. The first face keeps the vertex and index tables
for writing the mesh. An `MLINE` becomes
a polyline for each of its lines. An `IMAGE` or a `WIPEOUT` becomes
the closed outline of its clip. An image keeps the file path of its
definition. A `TOLERANCE` becomes its text, with the
text height of its dimension style. A
`SHAPE` becomes its name. The reader marks it as a shape. A `PDFUNDERLAY`, a `DWFUNDERLAY` or a
`DGNUNDERLAY` becomes its clip, or its insertion point when it has no
clip. An underlay keeps the file path and the page of its definition.
A `HELIX` becomes the spline of its spline data, or a polyline
along the helix when the record has no control points. A `3DSOLID`, a
`REGION` and a `BODY` become one polyline for each edge of the SAT
text or linked SAB stream. Unchanged models retain their
original data on export. It counts each other entity in `Drawing.skipped`
and does not keep it. A spline that has fit points and no control points becomes the
cubic spline through them. A closed fit returns to its first point. It reads the `ATTRIB` records after an `INSERT` as the insert's
attributes, and the `ATTDEF` records of a block as the block's attribute
definitions. An attribute keeps its invisible flag. An attribute whose text is a paragraph keeps that paragraph
from the embedded `MTEXT` after group 101. It reads the drawing unit from
the `$INSUNITS` variable of the `HEADER` section.

`write_dxf` writes an `AC1032` header, or `AC1024` for inline SAT.
Layouts link to block records. Each entity has a handle, owner and
subclass markers. Planar lightweight paths stay `LWPOLYLINE`.
Other paths use `POLYLINE`, `VERTEX` and `SEQEND`. A filled face is written as a
`SOLID`, a `TRACE` or a `3DFACE`. `parse_dxf` reads that text back.

A bulge is the tangent of a quarter of the angle that an arc segment
turns through. Zero is a straight segment. A positive bulge turns
counterclockwise.
"""

from extensions.drafting.curves import (
    loop_arc,
    loop_curve,
    loop_ellipse,
    fit_curve,
    polar_parameter,
)
from extensions.drafting.acds import (
    ModelerStream,
    model_handle,
    model_streams,
    sat_lines,
)
from extensions.drafting.composite import (
    CompositeCatalog,
    CompositeRecord,
    composite_catalog,
    mapped_fields,
    multiline_cuts,
    multiline_segments,
    retain_record,
    subclass_fields,
)
from extensions.drafting.mesh import MeshTopology, mesh_vertices
from extensions.drafting.modeler import (
    model_projection,
    plain_sat,
    sat_entities,
    unchanged_model,
)
from extensions.drafting.ids import (
    ARC_ENTITY,
    BASELINE_ANCHOR,
    BLOCK_COLOR,
    BlockId,
    CIRCLE_ENTITY,
    DrawingUnit,
    ELLIPSE_ENTITY,
    ENDLESS_ENTITY,
    HATCH_ENTITY,
    EntityKind,
    INSERT_ENTITY,
    LAYER_COLOR,
    LAYER_LINE,
    LAYER_WEIGHT,
    LINE_ENTITY,
    LayerId,
    LineTypeId,
    POINT_ENTITY,
    POLYLINE_ENTITY,
    RAY_ENTITY,
    SOLID_LINE,
    SPLINE_ENTITY,
    STANDARD_STYLE,
    TEXT_ENTITY,
    TOP_LEFT_ANCHOR,
    TextAnchor,
    TextStyleId,
    DEFAULT_WEIGHT,
    UNITLESS,
    require_block,
    require_drawing_unit,
    require_entity_kind,
    require_layer,
    require_line_type,
    require_text_anchor,
    require_text_style,
    unit_code,
    unit_from_code,
    valid_lineweight,
)
from extensions.drafting.palette import TRUE_COLOR
from extensions.drafting.references import LayoutInfo, ReferenceObjects
from extensions.drafting.tags import (
    DxfTag,
    binary_dxf_tags,
    dxf_tags,
    is_binary_dxf,
    put_number,
    put_tag,
    tag_integer,
    tag_number,
)
from extensions.sdf.vector import V3, cross, dot, length, normalize, v3
from std.collections import Dict
from std.math import atan2, cos, isfinite, pi, sin
from std.pathlib import Path
from units.si import Angle64, DEGREE64, RADIAN


# The most copies of a block that one insert places.
comptime GRID_LIMIT = 100000


@fieldwise_init
struct PatternLine(Copyable, Movable):
    """One family of parallel lines of a hatch pattern."""

    var angle: Angle64
    """The direction of the lines."""
    var base: V3
    """A point where the dashes of the first line start."""
    var step: V3
    """The vector from the start of one line to the start of the next."""
    var dashes: List[Float64]
    """The parts of a line, as in `LineType.pattern`. None is a whole line."""


struct TextStyle(Copyable, Movable):
    """A named text style."""

    var name: String
    """The name. Two names that differ only in case are one style."""
    var width: Float64
    """The width of the characters. One is the width of the font."""
    var oblique: Angle64
    """The slant of the characters. Zero is upright."""
    var font: String
    """The font file name. Empty when the style names none."""

    def __init__(out self, name: String):
        """Create an upright style of the width of the font.

        Args:
            name: The name.
        """
        self.name = name
        self.width = 1.0
        self.oblique = Angle64(0.0, DEGREE64)
        self.font = String("")


struct LineMark(Copyable, Movable):
    """A shape or a text in one part of a line type."""

    var kind: Int
    """Zero for none, one for a shape, and two for a text."""
    var absolute: Bool
    """Whether the rotation is absolute. A relative rotation follows the
    line."""
    var shape: Int
    """The shape number. Zero when the mark is not a shape."""
    var text: String
    """The text of the mark. Empty when the mark is not a text."""
    var style: String
    """The text style, or the handle of that style before the reader
    resolves it. Empty uses `Standard`."""
    var scale: Float64
    """The scale of the shape or the text."""
    var rotation: Float64
    """The rotation, in radians."""
    var dx: Float64
    """The offset along the line, in drawing units."""
    var dy: Float64
    """The offset across the line, in drawing units."""

    def __init__(out self):
        """Create a part with no shape and no text."""
        self.kind = 0
        self.absolute = False
        self.shape = 0
        self.text = String("")
        self.style = String("")
        self.scale = 1.0
        self.rotation = 0.0
        self.dx = 0.0
        self.dy = 0.0


struct LineType(Copyable, Movable):
    """A named pattern of dashes, gaps and dots."""

    var name: String
    """The name. Two names that differ only in case are one line type."""
    var pattern: List[Float64]
    """The parts of the pattern, in drawing units. A part above zero is a
    dash, a part below zero is a gap, and zero is a dot. A line type with
    no parts is a line without gaps."""
    var marks: List[LineMark]
    """The shape or the text of each part. Empty when the pattern has
    none."""

    def __init__(out self, name: String):
        """Create a line type without gaps.

        Args:
            name: The name.
        """
        self.name = name
        self.pattern = List[Float64]()
        self.marks = List[LineMark]()


struct Layer(Copyable, Movable):
    """One layer of a drawing."""

    var name: String
    """The layer's name. Two names that differ only in case are one layer."""
    var color: Int
    """The color index of the layer, from 1 to 255. Seven is the default."""
    var rgb: Int
    """The true color of the layer: its red, green and blue bytes. Minus one
    when the layer has only an index."""
    var color_name: String
    """The named color of the layer. Empty when the layer has none."""
    var line_type: LineTypeId
    """The line type of the layer. `SOLID_LINE` is the default."""
    var line_weight: Int
    """The lineweight of the layer, in hundredths of a millimeter, or
    `DEFAULT_WEIGHT`."""
    var off: Bool
    """Whether the entities of the layer are not drawn."""
    var frozen: Bool
    """Whether the entities of the layer are not drawn, and neither are the
    blocks that its inserts place."""

    def __init__(out self, name: String, color: Int):
        """Create a layer whose lines have no gaps.

        Args:
            name: The layer's name.
            color: The color index.
        """
        self.name = name
        self.color = color
        self.rgb = -1
        self.color_name = String("")
        self.line_type = SOLID_LINE
        self.line_weight = DEFAULT_WEIGHT
        self.off = False
        self.frozen = False


struct Attribute(Copyable, Movable):
    """One tagged text value on an insert."""

    var tag: String
    """The name of the value. Two tags that differ only in case are one."""
    var value: String
    """The text."""
    var at: V3
    """The left end of the baseline, in drawing units."""
    var height: Float64
    """The height of a capital letter, in drawing units."""
    var rotation: Angle64
    """The angle of the baseline."""
    var invisible: Bool
    """Whether the attribute is not drawn when `$ATTMODE` is one."""

    def __init__(
        out self,
        tag: String,
        value: String,
        at: V3,
        height: Float64,
        rotation: Angle64,
        invisible: Bool = False,
    ):
        """Create an attribute.

        Args:
            tag: The name of the value.
            value: The text.
            at: The left end of the baseline.
            height: The height of a capital letter.
            rotation: The angle of the baseline.
            invisible: Whether the attribute is not drawn in normal mode.
        """
        self.tag = tag
        self.value = value
        self.at = at
        self.height = height
        self.rotation = rotation
        self.invisible = invisible


struct AttributeDefinition(Copyable, Movable):
    """The definition of an attribute in a block."""

    var tag: String
    """The name of the value."""
    var value: String
    """The default text."""
    var prompt: String
    """The question that asks a person for the text."""
    var constant: Bool
    """Whether every insert of the block has the default text."""
    var invisible: Bool
    """Whether the attribute is not drawn when `$ATTMODE` is one."""

    def __init__(
        out self,
        tag: String,
        value: String,
        prompt: String,
        constant: Bool,
        invisible: Bool = False,
    ):
        """Create an attribute definition.

        Args:
            tag: The name of the value.
            value: The default text.
            prompt: The question that asks for the text.
            constant: Whether every insert has the default text.
            invisible: Whether the attribute is not drawn in normal mode.
        """
        self.tag = tag
        self.value = value
        self.prompt = prompt
        self.constant = constant
        self.invisible = invisible


struct ParagraphLetter(Copyable, Movable):
    """One character of a paragraph, with its height, color and font."""

    var character: String
    """The character. A line break is a newline."""
    var height: Float64
    """The height of the character, in drawing units."""
    var color: Int
    """The color index of the character."""
    var font: String
    """The font name of the character. Empty when the letter uses the
    font of the record."""

    def __init__(
        out self,
        character: String,
        height: Float64,
        color: Int,
        font: String = "",
    ):
        """Create one letter of a paragraph.

        Args:
            character: The character.
            height: The height, in drawing units.
            color: The color index.
            font: The font name. Empty uses the font of the record.
        """
        self.character = character
        self.height = height
        self.color = color
        self.font = font


struct _Mark(Copyable, Movable):
    """The tag, the default text and the place of one attribute definition."""

    var tag: String
    """The name of the value."""
    var value: String
    """The default text."""
    var at: V3
    """The left end of the baseline in the block."""
    var height: Float64
    """The height of a capital letter in the block."""
    var rotation: Float64
    """The angle of the baseline in the block, in radians."""
    var invisible: Bool
    """Whether the attribute is not drawn when `$ATTMODE` is one."""
    var block: Int
    """The block that holds the definition."""

    def __init__(
        out self,
        tag: String,
        value: String,
        at: V3,
        height: Float64,
        rotation: Float64,
        block: Int = -1,
        invisible: Bool = False,
    ):
        """Create a mark from a definition."""
        self.tag = tag
        self.value = value
        self.at = at
        self.height = height
        self.rotation = rotation
        self.invisible = invisible
        self.block = block


struct Attachment(Copyable, Movable):
    """The source frame and local clip of an image, wipeout or underlay."""

    var record: String
    """The DXF record name, independent of the file name."""
    var origin: V3
    """The insertion point in the object plane, or in world space for pixels."""
    var normal: V3
    """The normal of an underlay plane."""
    var scale: V3
    """Page scale on each axis, or image dimensions in pixels."""
    var rotation: Angle64
    """The turn of a page about its normal."""
    var u: V3
    """The world vector of one pixel to the right."""
    var v: V3
    """The world vector of one pixel up."""
    var clip: List[V3]
    """Two corners or a polygon, in native page or pixel coordinates."""
    var flags: Int
    """Image display properties or underlay display flags."""
    var clipped: Bool
    """The clipping state of an image."""
    var inverted: Bool
    """The clip mode of an image."""
    var brightness: Int
    """The brightness of an image."""
    var contrast: Int
    """The contrast of the reference."""
    var fade: Int
    """The fade of the reference."""

    def __init__(
        out self,
        record: String,
        origin: V3,
        xs: List[Float64],
        ys: List[Float64],
    ):
        """Store a validated pair of clip coordinate lists."""
        self.record = record
        self.origin = origin
        self.normal = v3(0, 0, 1)
        self.scale = v3(1, 1, 1)
        self.rotation = Angle64(0, RADIAN)
        self.u = v3(1, 0, 0)
        self.v = v3(0, 1, 0)
        self.clip = List[V3]()
        for i in range(min(len(xs), len(ys))):
            self.clip.append(v3(xs[i], ys[i], 0))
        self.flags = 3 if len(xs) >= 2 else 2
        self.clipped = False
        self.inverted = False
        self.brightness = 50
        self.contrast = 100
        self.fade = 0

    def raster(self) -> Bool:
        """Return whether the frame uses pixel vectors."""
        return self.record == "IMAGE" or self.record == "WIPEOUT"

    def page_point(self, p: V3) -> V3:
        """Place a native page point in the containing block."""
        var x = p.x * self.scale.x
        var y = p.y * self.scale.y
        var angle = self.rotation.to(RADIAN)
        return ocs_to_wcs(
            v3(
                self.origin.x + x * cos(angle) - y * sin(angle),
                self.origin.y + x * sin(angle) + y * cos(angle),
                self.origin.z + p.z * self.scale.z,
            ),
            self.normal,
        )


struct Entity(Copyable, Movable):
    """One entity of a drawing.

    The kind tells which fields have a meaning. A point has one point. A
    line has two. A circle and an arc have a center and a radius. An arc
    also has two angles. A polyline has its vertices and one bulge for
    each vertex. A text has a place, a height in `radius`, a rotation in
    `start` and its text. An insert has a place, a block, a scale and a
    rotation in `start`. An ellipse has a center and, as its second
    point, the vector from the center to one end of its major axis. Its
    `radius` is the minor axis divided by the major axis. Its two angles
    are the parameters where it starts and ends. A spline has its
    control points, a degree, its knots and, when it is rational, one
    weight for each control point. A hatch has the vertices of all its
    loops in `points`, one bulge for each vertex, and the vertex count
    of each loop in `loops`. Its `text` is the name of its pattern, and
    `closed` tells whether its fill is solid. A ray and an endless line
    have a point and, as their second point, a direction vector.
    """

    var kind: EntityKind
    """The shape."""
    var layer: LayerId
    """The layer that holds the entity."""
    var points: List[V3]
    """The points, in drawing units."""
    var bulges: List[Float64]
    """The bulge of the segment after each vertex of a polyline."""
    var start_widths: List[Float64]
    """The start width of the segment after each vertex of a polyline."""
    var end_widths: List[Float64]
    """The end width of the segment after each vertex of a polyline."""
    var radius: Float64
    """The radius of a circle or an arc, or the height of a text."""
    var start: Angle64
    """The angle where an arc starts, or the rotation of a text or insert."""
    var end: Angle64
    """The angle where an arc ends."""
    var closed: Bool
    """Whether a polyline has a segment from its last vertex to its first."""
    var text: String
    """The characters of a text."""
    var block: BlockId
    """The block that an insert places. Minus one on other kinds."""
    var scale: V3
    """The scale of an insert on the three axes of its block. On a text, x
    is the width of its characters: one is the width of the font."""
    var anchor: TextAnchor
    """The place of a text that is at its point."""
    var wrap: Float64
    """The width where the lines of a paragraph break, in drawing units.
    Zero does not break them."""
    var attributes: List[Attribute]
    """The attributes of an insert."""
    var degree: Int
    """The degree of a spline. Zero on other kinds."""
    var knots: List[Float64]
    """The knots of a spline."""
    var weights: List[Float64]
    """The weight of each control point of a rational spline."""
    var loops: List[Int]
    """The vertex count of each loop of a hatch."""
    var pattern: List[PatternLine]
    """The lines of a hatch pattern. A solid hatch has none."""
    var color: Int
    """The color index, from 1 to 255, or `LAYER_COLOR` or `BLOCK_COLOR`."""
    var rgb: Int
    """The true color, as in `Layer.rgb`. It goes before the index."""
    var color_name: String
    """The named color. Empty when the entity has none."""
    var columns: Int
    """How many times an insert places its block along its own x axis."""
    var rows: Int
    """How many times an insert places its block along its own y axis."""
    var column_step: Float64
    """The distance from one column to the next. No scale changes it."""
    var row_step: Float64
    """The distance from one row to the next."""
    var line_type: LineTypeId
    """The line type. `LAYER_LINE` is the default."""
    var line_scale: Float64
    """The scale of the line type's pattern on this entity."""
    var line_weight: Int
    """The lineweight, in hundredths of a millimeter, or `LAYER_WEIGHT`,
    `BLOCK_WEIGHT` or `DEFAULT_WEIGHT`."""
    var extrusion: V3
    """The extrusion direction of a planar entity. `(0, 0, 1)` is the
    world plane. The points of that entity are in its object plane."""
    var style: TextStyleId
    """The text style. `STANDARD_STYLE` is the default."""
    var oblique: Angle64
    """The slant of a text. Zero is upright."""
    var transparency: Int
    """The transparency of group 440. Minus one means the layer."""
    var dim_style: String
    """The dimension style. Empty when the entity is not a dimension."""
    var dim_type: Int
    """The dimension type of group 70. Minus one when the entity is not a
    dimension."""
    var measure: Float64
    """The measurement of a dimension. Zero when the file gives none."""
    var measure_points: List[V3]
    """The definition points of a dimension."""
    var measure_codes: List[Int]
    """The group code of each definition point."""
    var gradient: Bool
    """Whether a hatch is a gradient fill."""
    var gradient_name: String
    """The name of a gradient, such as `LINEAR`."""
    var gradient_angle: Float64
    """The angle of a gradient, in radians."""
    var gradient_shift: Float64
    """The shift of a gradient, from zero to one."""
    var gradient_tint: Float64
    """The tint of a one-color gradient, from zero to one."""
    var gradient_single: Bool
    """Whether a gradient has one color and a tint."""
    var gradient_rgb: List[Int]
    """The true colors of a gradient."""
    var gradient_aci: List[Int]
    """The color indices of a gradient."""
    var seeds: List[V3]
    """The seed points of a hatch, in the object plane."""
    var hidden: Int
    """The invisible edges of a face. Bit 1 hides the first edge."""
    var hatch_style: Int
    """The hatch style: 0 odd parity, 1 outermost, 2 ignore."""
    var filled: Bool
    """Whether a closed polyline is a filled face."""
    var face: Int
    """The face record: 1 `SOLID`, 2 `TRACE`, 3 `3DFACE`, or 0."""
    var knot_tolerance: Float64
    """The knot tolerance of a spline."""
    var control_tolerance: Float64
    """The control-point tolerance of a spline."""
    var fit_tolerance: Float64
    """The fit tolerance of a spline."""
    var page: String
    """The page of an underlay. Empty on other kinds."""
    var attachment: Optional[Attachment]
    """The reference behind a point or outline. `text` holds its file path."""
    var thickness: Float64
    """The thickness of group 39. Zero when the entity is not extruded."""
    var font: String
    """The font of a paragraph when every letter has one font. Empty when
    the text uses the font of its style."""
    var backward: Bool
    """Whether a text is drawn backward, from group 71 bit 2."""
    var upside_down: Bool
    """Whether a text is drawn upside down, from group 71 bit 4."""
    var pline_gen: Bool
    """Whether a polyline draws its line type across its vertices."""
    var lightweight: Bool
    """Whether this path came from a planar `LWPOLYLINE`."""
    var uniform_width: Bool
    """Whether the original path used a constant width."""
    var vertex_ids: List[Int]
    """Vertex identifiers of a lightweight polyline, in vertex order."""
    var line_cuts: List[List[Float64]]
    """Start and stop fractions for a multiline element, one list per segment."""
    var composite: Optional[CompositeRecord]
    """The native record behind a group of projected drafting parts."""
    var part: Int
    """The one-based position in a projected record, or zero."""
    var paragraph: String
    """The format codes of a paragraph. Empty on other text."""
    var shape: Bool
    """Whether the text is a `SHAPE`."""
    var handle: Int
    """Original object handle when loaded from a drawing file, or 0."""
    var modeler: Optional[ModelerStream]
    """The SAT or SAB source of a group of edges, on the first polyline only."""
    var modeler_edge: Int
    """One-based edge position within that model, or zero for ordinary entities."""
    var mesh: Optional[MeshTopology]
    """The index tables of a mesh, on its first face only."""
    var mesh_face: Int
    """One-based face position in a mesh, or zero for a separate entity."""

    def __init__(
        out self, kind: EntityKind, layer: LayerId, var points: List[V3]
    ):
        """Create an entity with no bulges, radius, angles, text or block.

        Args:
            kind: The shape.
            layer: The layer that holds the entity.
            points: The points.
        """
        self.kind = kind
        self.layer = layer
        self.points = points^
        self.bulges = List[Float64]()
        self.start_widths = List[Float64]()
        self.end_widths = List[Float64]()
        self.radius = 0.0
        self.start = Angle64(0.0, DEGREE64)
        self.end = Angle64(0.0, DEGREE64)
        self.closed = False
        self.text = String("")
        self.block = BlockId(-1)
        self.scale = v3(1.0, 1.0, 1.0)
        self.anchor = BASELINE_ANCHOR
        self.wrap = 0.0
        self.attributes = List[Attribute]()
        self.degree = 0
        self.knots = List[Float64]()
        self.weights = List[Float64]()
        self.loops = List[Int]()
        self.pattern = List[PatternLine]()
        self.color = LAYER_COLOR
        self.rgb = -1
        self.color_name = String("")
        self.columns = 1
        self.rows = 1
        self.column_step = 0.0
        self.row_step = 0.0
        self.line_type = LAYER_LINE
        self.line_scale = 1.0
        self.line_weight = LAYER_WEIGHT
        self.extrusion = v3(0.0, 0.0, 1.0)
        self.style = STANDARD_STYLE
        self.oblique = Angle64(0.0, DEGREE64)
        self.transparency = -1
        self.dim_style = String("")
        self.dim_type = -1
        self.measure = 0.0
        self.measure_points = List[V3]()
        self.measure_codes = List[Int]()
        self.gradient = False
        self.gradient_name = String("")
        self.gradient_angle = 0.0
        self.gradient_shift = 0.0
        self.gradient_tint = 0.0
        self.gradient_single = False
        self.gradient_rgb = List[Int]()
        self.gradient_aci = List[Int]()
        self.seeds = List[V3]()
        self.hidden = 0
        self.hatch_style = 0
        self.filled = False
        self.face = 0
        self.knot_tolerance = 0.0000001
        self.control_tolerance = 0.0000001
        self.fit_tolerance = 0.0000000001
        self.page = String("")
        self.attachment = None
        self.thickness = 0.0
        self.font = String("")
        self.backward = False
        self.upside_down = False
        self.pline_gen = False
        self.lightweight = False
        self.uniform_width = False
        self.vertex_ids = List[Int]()
        self.line_cuts = List[List[Float64]]()
        self.composite = None
        self.part = 0
        self.paragraph = String("")
        self.shape = False
        self.handle = 0
        self.modeler = None
        self.modeler_edge = 0
        self.mesh = None
        self.mesh_face = 0


def ocs_to_wcs(point: V3, normal: V3) -> V3:
    """Return a point of an object plane in world coordinates.

    The axes follow the arbitrary axis algorithm of the DXF reference.
    A normal of no length is the world z axis.

    Args:
        point: The point, in the object plane.
        normal: The extrusion direction.

    Returns:
        The point in world coordinates.
    """
    var axis = normal
    var size = length(axis)
    if size == 0.0:
        axis = v3(0.0, 0.0, 1.0)
    else:
        axis = v3(axis.x / size, axis.y / size, axis.z / size)
    var across: V3
    if abs(axis.x) < 1.0 / 64.0 and abs(axis.y) < 1.0 / 64.0:
        across = cross(v3(0.0, 1.0, 0.0), axis)
    else:
        across = cross(v3(0.0, 0.0, 1.0), axis)
    var wide = length(across)
    across = v3(across.x / wide, across.y / wide, across.z / wide)
    var up = cross(axis, across)
    return v3(
        point.x * across.x + point.y * up.x + point.z * axis.x,
        point.x * across.y + point.y * up.y + point.z * axis.y,
        point.x * across.z + point.y * up.z + point.z * axis.z,
    )


def point_entity(layer: LayerId, at: V3) -> Entity:
    """Return a point.

    Args:
        layer: The layer.
        at: The place.

    Returns:
        The entity.
    """
    var points: List[V3] = [at]
    return Entity(POINT_ENTITY, layer, points^)


def line_entity(layer: LayerId, a: V3, b: V3) -> Entity:
    """Return a line segment.

    Args:
        layer: The layer.
        a: The first end.
        b: The second end.

    Returns:
        The entity.
    """
    var points: List[V3] = [a, b]
    return Entity(LINE_ENTITY, layer, points^)


def ray_entity(
    layer: LayerId, at: V3, along: V3, endless: Bool
) raises -> Entity:
    """Return a line that has one end or none.

    Args:
        layer: The layer.
        at: The end of a ray, or a point of an endless line.
        along: The direction.
        endless: Whether the line goes on in both directions.

    Returns:
        The entity.

    Raises:
        Error: If the direction has no length.
    """
    if along.x == 0.0 and along.y == 0.0 and along.z == 0.0:
        raise Error("A direction must have a length")
    var points: List[V3] = [at, along]
    return Entity(ENDLESS_ENTITY if endless else RAY_ENTITY, layer, points^)


def circle_entity(layer: LayerId, center: V3, radius: Float64) raises -> Entity:
    """Return a circle.

    Args:
        layer: The layer.
        center: The center.
        radius: The radius, in drawing units.

    Returns:
        The entity.

    Raises:
        Error: If the radius is not above zero.
    """
    if not radius > 0.0:
        raise Error("A radius must be above zero")
    var points: List[V3] = [center]
    var out = Entity(CIRCLE_ENTITY, layer, points^)
    out.radius = radius
    return out^


def arc_entity(
    layer: LayerId, center: V3, radius: Float64, start: Angle64, end: Angle64
) raises -> Entity:
    """Return an arc that runs counterclockwise from `start` to `end`.

    Args:
        layer: The layer.
        center: The center.
        radius: The radius, in drawing units.
        start: The angle where the arc starts.
        end: The angle where the arc ends.

    Returns:
        The entity.

    Raises:
        Error: If the radius is not above zero.
    """
    var out = circle_entity(layer, center, radius)
    out.kind = ARC_ENTITY
    out.start = start
    out.end = end
    return out^


def helix_polyline(
    layer: LayerId,
    base: V3,
    start: V3,
    axis: V3,
    radius: Float64,
    turns: Float64,
    turn_height: Float64,
    right: Bool,
) raises -> Entity:
    """Return a polyline along a helix.

    Args:
        layer: The layer.
        base: The start of the axis.
        start: The start of the first turn.
        axis: The direction of the axis.
        radius: The radius at the end. Zero keeps the start radius.
        turns: The number of turns.
        turn_height: The rise of one turn.
        right: Whether the helix turns to the right.

    Returns:
        An open polyline.

    Raises:
        Error: If the axis has no length, the start is on the axis, the
            turns are not above zero, or the end radius is below zero.
    """
    if not length(axis) > 0.0:
        raise Error("A helix axis must have a length")
    if not turns > 0.0:
        raise Error("A helix must have a turn count above zero")
    if radius < 0.0:
        raise Error("A helix radius must not be below zero")
    var along = normalize(axis)
    var radial = start - base
    radial = radial - along * dot(radial, along)
    var first = length(radial)
    if not first > 0.0:
        raise Error("A helix start must not lie on the axis")
    var last = radius if radius > 0.0 else first
    var x = normalize(radial)
    var y = cross(along, x)
    if not right:
        y = v3(-y.x, -y.y, -y.z)
    var steps = Int(16.0 * turns)
    if steps < 8:
        steps = 8
    if steps > 10000:
        steps = 10000
    var points = List[V3]()
    var bulges = List[Float64]()
    for index in range(steps + 1):  # pragma: no branch
        var turn = turns * Float64(index) / Float64(steps)
        var angle = 2.0 * pi * turn
        var wide = first + (last - first) * turn / turns
        points.append(
            base
            + along * (turn * turn_height)
            + x * (wide * cos(angle))
            + y * (wide * sin(angle))
        )
        bulges.append(0.0)
    return polyline_entity(layer, points^, bulges^, False)


def leader_arrow(
    layer: LayerId, tip: V3, toward: V3, size: Float64
) raises -> Entity:
    """Return a filled closed triangle at the tip of a leader.

    The triangle points at `tip`. Its other two corners lie toward
    `toward`. The size is the length from the tip to the rear of the
    triangle. A size above the distance to `toward` uses that distance.

    Args:
        layer: The layer.
        tip: The first vertex of the leader.
        toward: The second vertex of the leader.
        size: The length of the arrow.

    Returns:
        A filled closed polyline of three vertices.

    Raises:
        Error: If the two points are the same, or the size is not above
            zero.
    """
    var back = toward - tip
    var span = length(back)
    if not span > 0.0:
        raise Error("A leader arrow needs two different points")
    if not size > 0.0:
        raise Error("A leader arrow needs a size above zero")
    var reach = size if size < span else span
    back = back * (1.0 / span)
    var axis = v3(0.0, 0.0, 1.0)
    var along = dot(back, axis)
    if along > 0.9 or along < -0.9:
        axis = v3(0.0, 1.0, 0.0)
    var side = normalize(cross(back, axis))
    var rear = tip + back * reach
    var half = reach / 6.0
    var points = List[V3]()
    points.append(tip)
    points.append(rear + side * half)
    points.append(rear - side * half)
    var bulges = List[Float64]()
    bulges.append(0.0)
    bulges.append(0.0)
    bulges.append(0.0)
    var out = polyline_entity(layer, points^, bulges^, True)
    out.filled = True
    out.face = 1
    return out^


def _arrow_size(points: List[V3], height: Float64) -> Float64:
    """Return the length of a leader arrow."""
    var span = length(points[1] - points[0])
    var size = height
    if not size > 0.0:
        size = span / 8.0
    if size > span:
        size = span
    return size


def polyline_entity(
    layer: LayerId,
    var points: List[V3],
    var bulges: List[Float64],
    closed: Bool,
) raises -> Entity:
    """Return a polyline.

    Args:
        layer: The layer.
        points: The vertices.
        bulges: The bulge of the segment after each vertex.
        closed: Whether the last vertex joins the first.

    Returns:
        The entity.

    Raises:
        Error: If the two lists do not have the same length.
    """
    if len(points) != len(bulges):
        raise Error("A polyline needs one bulge for each vertex")
    var out = Entity(POLYLINE_ENTITY, layer, points^)
    out.bulges = bulges^
    out.closed = closed
    return out^


def drop_zero_widths(mut entity: Entity):
    """Remove the widths of a polyline when every width is zero.

    Args:
        entity: The polyline.
    """
    for index in range(len(entity.start_widths)):
        if entity.start_widths[index] > 0.0:
            return
    for index in range(len(entity.end_widths)):
        if entity.end_widths[index] > 0.0:
            return
    entity.start_widths = List[Float64]()
    entity.end_widths = List[Float64]()


def apply_polyline_width(mut entity: Entity, width: Float64):
    """Give every segment of a polyline one width.

    Args:
        entity: The polyline.
        width: The width, in drawing units.
    """
    entity.start_widths = List[Float64]()
    entity.end_widths = List[Float64]()
    if not width > 0.0:
        return
    for _ in range(len(entity.points)):
        entity.start_widths.append(width)
        entity.end_widths.append(width)


def ellipse_entity(
    layer: LayerId,
    center: V3,
    major: V3,
    ratio: Float64,
    start: Angle64,
    end: Angle64,
) raises -> Entity:
    """Return an ellipse that runs counterclockwise between two parameters.

    The point of a parameter `t` is the center, plus `cos t` times the
    major vector, plus `sin t` times the minor vector. The minor vector
    is the major vector turned a quarter turn counterclockwise and
    multiplied by the ratio. A start of zero and an end of a full turn is
    the whole ellipse.

    Args:
        layer: The layer.
        center: The center.
        major: The vector from the center to one end of the major axis.
        ratio: The minor axis divided by the major axis.
        start: The parameter where the ellipse starts.
        end: The parameter where the ellipse ends.

    Returns:
        The entity.

    Raises:
        Error: If the major vector has no length in the plane, or the
            ratio is not above zero or is above one.
    """
    if major.x == 0.0 and major.y == 0.0:
        raise Error("A major axis must have a length")
    if not ratio > 0.0 or ratio > 1.0:
        raise Error("An axis ratio must be above zero and at most one")
    var points: List[V3] = [center, major]
    var out = Entity(ELLIPSE_ENTITY, layer, points^)
    out.radius = ratio
    out.start = start
    out.end = end
    return out^


def spline_entity(
    layer: LayerId,
    degree: Int,
    var knots: List[Float64],
    var points: List[V3],
    var weights: List[Float64],
    closed: Bool,
) raises -> Entity:
    """Return a spline of control points.

    Args:
        layer: The layer.
        degree: The degree of the curve. A cubic has degree three.
        knots: The knots. One more than the degree plus the number of
            control points.
        points: The control points. More than the degree.
        weights: One weight for each control point, or none for a
            spline that is not rational.
        closed: Whether the file marks the curve as closed. The knots
            and the control points give the shape in both cases.

    Returns:
        The entity.

    Raises:
        Error: If the degree is below one, the counts do not agree, a
            knot is below the knot before it, or a weight is not above
            zero.
    """
    if degree < 1 or len(points) <= degree:
        raise Error("A spline needs more control points than its degree")
    if len(knots) != len(points) + degree + 1:
        raise Error("A spline has a knot count that does not fit")
    for index in range(1, len(knots)):  # pragma: no branch
        if knots[index] < knots[index - 1]:
            raise Error("The knots of a spline must not go down")
    if len(weights) != 0 and len(weights) != len(points):
        raise Error("A spline needs one weight for each control point")
    for index in range(len(weights)):
        if not weights[index] > 0.0:
            raise Error("A spline weight must be above zero")
    var out = Entity(SPLINE_ENTITY, layer, points^)
    out.degree = degree
    out.knots = knots^
    out.weights = weights^
    out.closed = closed
    return out^


def apply_spline_tolerances(
    mut entity: Entity,
    knot: Float64,
    control: Float64,
    fit: Float64,
):
    """Keep the three tolerances of a spline.

    Args:
        entity: The spline.
        knot: The knot tolerance.
        control: The control-point tolerance.
        fit: The fit tolerance.
    """
    if knot > 0.0:
        entity.knot_tolerance = knot
    if control > 0.0:
        entity.control_tolerance = control
    if fit > 0.0:
        entity.fit_tolerance = fit


def hatch_entity(
    layer: LayerId,
    pattern: String,
    solid: Bool,
    var points: List[V3],
    var bulges: List[Float64],
    var loops: List[Int],
) raises -> Entity:
    """Return a hatch: the area inside closed loops.

    Args:
        layer: The layer.
        pattern: The name of the pattern.
        solid: Whether the fill is solid and not lines of a pattern.
        points: The vertices of all the loops, one loop after another.
        bulges: The bulge of the segment after each vertex.
        loops: The vertex count of each loop. Each loop is closed.

    Returns:
        The entity.

    Raises:
        Error: If there is no loop, a loop has fewer than two vertices,
            or the counts do not agree.
    """
    var total = 0
    for index in range(len(loops)):
        if loops[index] < 2:
            raise Error("A hatch loop needs two vertices or more")
        total += loops[index]
    if len(loops) == 0:
        raise Error("A hatch needs one loop or more")
    if total != len(points) or len(bulges) != len(points):
        raise Error(
            "A hatch needs one loop place and one bulge for each vertex"
        )
    var out = Entity(HATCH_ENTITY, layer, points^)
    out.bulges = bulges^
    out.loops = loops^
    out.text = pattern
    out.closed = solid
    return out^


def face_entity(
    layer: LayerId,
    a: V3,
    b: V3,
    c: V3,
    d: V3,
    hidden: Int = 0,
    face: Int = 3,
) raises -> Entity:
    """Return a filled closed polyline around a face of three or four corners.

    Args:
        layer: The layer.
        a: The first corner.
        b: The second corner.
        c: The third corner.
        d: The fourth corner. A face of three corners has its third
            corner here again.
        hidden: The invisible edges. Bit 1 hides the edge from `a` to
            `b`, bit 2 the next, and so on.
        face: The record that the face came from: 1 `SOLID`, 2 `TRACE`
            or 3 `3DFACE`.

    Returns:
        The entity: a filled closed polyline with no bulges.

    Raises:
        Error: If `polyline_entity` refuses the corners.
    """
    var points: List[V3] = [a, b, c]
    var bulges: List[Float64] = [0.0, 0.0, 0.0]
    if d.x != c.x or d.y != c.y or d.z != c.z:
        points.append(d)
        bulges.append(0.0)
    var out = polyline_entity(layer, points^, bulges^, True)
    out.hidden = hidden
    out.filled = True
    out.face = face
    return out^


def fitted_spline_entity(
    layer: LayerId,
    fits: List[V3],
    spacing: Int,
    start: V3,
    end: V3,
    closed: Bool = False,
) raises -> Entity:
    """Return the spline of degree three that goes through fit points.

    Args:
        layer: The layer.
        fits: The fit points.
        spacing: How the knots are spaced: `CHORD_KNOTS`, `ROOT_KNOTS`
            or `EVEN_KNOTS` of the `curves` module.
        start: The derivative at the first point, or the zero vector.
        end: The derivative at the last point, or the zero vector.
        closed: Whether the curve returns to its first fit point.

    Returns:
        The entity, with control points and knots. It is closed when
        its last fit point is at its first, or when `closed` is set.

    Raises:
        Error: If `fit_curve` refuses the points.
    """
    if len(fits) < 2:
        raise Error("A fitted spline needs two fit points or more")
    var points = fits.copy()
    var last = len(points) - 1
    var shut = closed or (
        points[0].x == points[last].x
        and points[0].y == points[last].y
        and points[0].z == points[last].z
    )
    if shut and (
        points[0].x != points[last].x
        or points[0].y != points[last].y
        or points[0].z != points[last].z
    ):
        points.append(points[0])
        last = len(points) - 1
    var begin = start
    var finish = end
    if (
        shut
        and len(points) >= 3
        and start.x == 0.0
        and start.y == 0.0
        and start.z == 0.0
        and end.x == 0.0
        and end.y == 0.0
        and end.z == 0.0
    ):
        begin = points[1] - points[last - 1]
        finish = begin
    var curve = fit_curve(points, spacing, begin, finish)
    return spline_entity(
        layer,
        3,
        curve.knots.copy(),
        curve.points.copy(),
        List[Float64](),
        shut,
    )


def linear_spline_entity(
    layer: LayerId, fits: List[V3], closed: Bool = False
) raises -> Entity:
    """Return the spline of degree one that goes through fit points.

    Args:
        layer: The layer.
        fits: The fit points.
        closed: Whether the curve returns to its first fit point.

    Returns:
        The entity. Its control points are the fit points.

    Raises:
        Error: If there are fewer than two fit points.
    """
    if len(fits) < 2:
        raise Error("A fitted spline needs two fit points or more")
    var points = fits.copy()
    var last = len(points) - 1
    var shut = closed or (
        points[0].x == points[last].x
        and points[0].y == points[last].y
        and points[0].z == points[last].z
    )
    if shut and (
        points[0].x != points[last].x
        or points[0].y != points[last].y
        or points[0].z != points[last].z
    ):
        points.append(points[0])
    var n = len(points)
    var knots = List[Float64](length=n + 2, fill=0.0)
    for index in range(1, n - 1):
        knots[index + 1] = Float64(index)
    knots[n] = Float64(n - 1)
    knots[n + 1] = Float64(n - 1)
    return spline_entity(layer, 1, knots^, points^, List[Float64](), shut)


def clip_outline(
    layer: LayerId,
    origin: V3,
    along: V3,
    up: V3,
    wide: Float64,
    tall: Float64,
    clipped: Bool,
    kind: Int,
    xs: List[Float64],
    ys: List[Float64],
) raises -> Entity:
    """Return the closed outline of an image or a wipeout.

    A clip vertex is in pixels. The insertion point is the lower left
    of the image. Vertex `(-0.5, -0.5)` is that corner. When clipping
    is off, or the vertices are too few, the outline is the rectangle
    of the image.

    Args:
        layer: The layer.
        origin: The insertion point.
        along: The vector of one pixel along the bottom.
        up: The vector of one pixel along the left side.
        wide: The width in pixels.
        tall: The height in pixels.
        clipped: Whether the clip boundary is used.
        kind: `1` for a rectangle, `2` for a polygon.
        xs: The x of each clip vertex.
        ys: The y of each clip vertex.

    Returns:
        A closed polyline.

    Raises:
        Error: If a size is not above zero, a pixel vector has no
            length, or the two vertex lists have different lengths.
    """
    if not wide > 0.0 or not tall > 0.0:
        raise Error("An image must have a size above zero")
    if along.x == 0.0 and along.y == 0.0 and along.z == 0.0:
        raise Error("An image pixel must have a length")
    if up.x == 0.0 and up.y == 0.0 and up.z == 0.0:
        raise Error("An image pixel must have a length")
    if len(xs) != len(ys):
        raise Error("An image clip must have one y for each x")
    var cx = xs.copy()
    var cy = ys.copy()
    var form = kind
    if not clipped or len(cx) < 2 or (form != 1 and len(cx) < 3):
        cx = List[Float64]()
        cy = List[Float64]()
        cx.append(-0.5)
        cy.append(-0.5)
        cx.append(wide - 0.5)
        cy.append(tall - 0.5)
        form = 1
    var px = List[Float64]()
    var py = List[Float64]()
    if form == 1:
        var x0 = cx[0] if cx[0] < cx[1] else cx[1]
        var x1 = cx[1] if cx[0] < cx[1] else cx[0]
        var y0 = cy[0] if cy[0] < cy[1] else cy[1]
        var y1 = cy[1] if cy[0] < cy[1] else cy[0]
        px.append(x0)
        py.append(y0)
        px.append(x1)
        py.append(y0)
        px.append(x1)
        py.append(y1)
        px.append(x0)
        py.append(y1)
    else:
        var last = len(cx) - 1
        var count = last if cx[0] == cx[last] and cy[0] == cy[last] else len(cx)
        if count < 3:
            raise Error("An image clip polygon needs three vertices")
        for index in range(count):  # pragma: no branch
            px.append(cx[index])
            py.append(cy[index])
    var points = List[V3]()
    var bulges = List[Float64]()
    for index in range(len(px)):  # pragma: no branch
        var u = px[index] + 0.5
        var v = py[index] + 0.5
        points.append(
            v3(
                origin.x + u * along.x + v * up.x,
                origin.y + u * along.y + v * up.y,
                origin.z + u * along.z + v * up.z,
            )
        )
        bulges.append(0.0)
    var outline = polyline_entity(layer, points^, bulges^, True)
    var source = Attachment("IMAGE", origin, xs, ys)
    source.u = along
    source.v = up
    source.scale = v3(wide, tall, 1)
    source.flags = 7 if clipped else 3
    source.clipped = clipped
    source.contrast = 50
    outline.attachment = source^
    return outline^


def tolerance_text(raw: String) -> String:
    """Return the characters of a tolerance.

    Args:
        raw: The text of a `TOLERANCE` record.

    Returns:
        The characters. `^J` becomes a line break, and `%%v` becomes a
        vertical bar. `plain_text` then removes the format codes.
    """
    var bytes = raw.as_bytes()
    var out = String("")
    var index = 0
    var first = 0
    while index < len(bytes):
        var jump = (
            index + 1 < len(bytes)
            and Int(bytes[index]) == 94
            and Int(bytes[index + 1]) == 74
        )
        var bar = (
            index + 2 < len(bytes)
            and Int(bytes[index]) == 37
            and Int(bytes[index + 1]) == 37
            and (Int(bytes[index + 2]) == 118 or Int(bytes[index + 2]) == 86)
        )
        if not jump and not bar:
            index += 1
            continue
        out += String(from_utf8_lossy=bytes[first:index])
        if jump:
            out += "\n"
            index += 2
        else:
            out += "|"
            index += 3
        first = index
    out += String(from_utf8_lossy=bytes[first : len(bytes)])
    return plain_text(out)


def underlay_mark(
    layer: LayerId,
    at: V3,
    scale: V3,
    angle: Angle64,
    normal: V3,
    xs: List[Float64],
    ys: List[Float64],
) raises -> Entity:
    """Return the mark of an underlay.

    With no clip, the mark is the insertion point. Two clip points are
    the corners of a rectangle. Three or more are a polygon. A clip
    point is in the plane of the underlay, from the insertion point,
    before the scale and the turn.

    Args:
        layer: The layer.
        at: The insertion point, in the object plane.
        scale: The scale on the three axes.
        angle: The turn in the object plane.
        normal: The extrusion direction.
        xs: The x of each clip point.
        ys: The y of each clip point.

    Returns:
        A point, or a closed polyline.

    Raises:
        Error: If a scale is zero, or the two clip lists have different
            lengths.
    """
    if scale.x == 0.0 or scale.y == 0.0 or scale.z == 0.0:
        raise Error("An underlay scale must not be zero")
    if len(xs) != len(ys):
        raise Error("An underlay clip must have one y for each x")
    var source = Attachment("PDFUNDERLAY", at, xs, ys)
    source.scale = scale
    source.rotation = angle
    source.normal = normal
    var mark: Entity
    if len(xs) < 2:
        mark = point_entity(layer, ocs_to_wcs(at, normal))
    else:
        var points = source.clip.copy()
        if len(xs) == 2:
            points = [
                v3(xs[0], ys[0], 0),
                v3(xs[1], ys[0], 0),
                v3(xs[1], ys[1], 0),
                v3(xs[0], ys[1], 0),
            ]
        for i in range(len(points)):  # pragma: no branch
            points[i] = source.page_point(points[i])
        var bulges = List[Float64](length=len(points), fill=0.0)
        mark = polyline_entity(layer, points^, bulges^, True)
    mark.attachment = source^
    return mark^


def mesh_faces(
    layer: LayerId, points: List[V3], corners: List[Int]
) raises -> List[Entity]:
    """Return a filled closed polyline around each face of a mesh of faces.

    Args:
        layer: The layer.
        points: The vertices of the mesh.
        corners: Four numbers for each face. A number names a vertex,
            from one. Zero is no corner. A number below zero names the
            vertex of its size and hides the edge after it.

    Returns:
        One filled closed polyline for each face that has three or four
        corners. A face with fewer corners is not kept. A hidden edge
        stays in the flags of the face.

    Raises:
        Error: If a number names no vertex.
    """
    var out = List[Entity]()
    var mesh = MeshTopology(points, polyface=True)
    for face in range(len(corners) // 4):
        var around = List[V3]()
        var bulges = List[Float64]()
        var indices = List[Int]()
        var hidden = 0
        var kept = 0
        for corner in range(4):
            var raw = corners[4 * face + corner]
            var number = abs(raw)
            if number == 0:
                continue
            if number > len(points):
                raise Error("A mesh face names a vertex that is not there")
            indices.append(number - 1)
            around.append(points[number - 1])
            bulges.append(0.0)
            if raw < 0:
                hidden |= 1 << kept
            kept += 1
        if len(around) >= 3:
            var item = polyline_entity(layer, around^, bulges^, True)
            item.filled = True
            item.face = 3
            item.hidden = hidden
            mesh.faces.append(indices^)
            item.mesh_face = len(mesh.faces)
            out.append(item^)
    if len(out) > 0:
        out[0].mesh = mesh^
    return out^


def multiline_entities(
    layer: LayerId,
    vertices: List[V3],
    miters: List[V3],
    offsets: List[Float64],
    elements: Int,
    closed: Bool,
) raises -> List[Entity]:
    """Return a polyline for each line of a multiline.

    A multiline is some lines that go side by side along one path. At
    each vertex of the path, each line is at a distance along the miter
    direction of the vertex.

    Args:
        layer: The layer.
        vertices: The vertices of the path.
        miters: The miter direction at each vertex.
        offsets: The distance of each line at each vertex: the lines of
            the first vertex, then the lines of the second, and so on.
        elements: How many lines the multiline has.
        closed: Whether each line goes from its last vertex to its first.

    Returns:
        One polyline for each line.

    Raises:
        Error: If there are fewer than two vertices, or the counts do
            not agree.
    """
    var count = len(vertices)
    if count < 2 or len(miters) != count or len(offsets) != count * elements:
        raise Error("A multiline has counts that do not agree")
    var out = List[Entity]()
    for element in range(elements):
        var points = List[V3]()
        var bulges = List[Float64]()
        for index in range(count):  # pragma: no branch
            var reach = offsets[index * elements + element]
            points.append(
                v3(
                    vertices[index].x + miters[index].x * reach,
                    vertices[index].y + miters[index].y * reach,
                    vertices[index].z + miters[index].z * reach,
                )
            )
            bulges.append(0.0)
        out.append(polyline_entity(layer, points^, bulges^, closed))
    return out^


def polygon_faces(
    layer: LayerId, points: List[V3], faces: List[Int]
) raises -> List[Entity]:
    """Return a filled closed polyline around each face of a mesh.

    Args:
        layer: The layer.
        points: The vertices of the mesh.
        faces: For each face, its corner count and then the number of
            each corner, from zero.

    Returns:
        One filled closed polyline for each face.

    Raises:
        Error: If a face has fewer than three corners, the list ends in
            a face, or a number names no vertex.
    """
    var out = List[Entity]()
    var mesh = MeshTopology(points)
    var at = 0
    while at < len(faces):
        var size = faces[at]
        if size < 3 or size >= len(faces) - at:
            raise Error("A mesh has a face list that is not valid")
        var around = List[V3]()
        var bulges = List[Float64]()
        var indices = List[Int]()
        for corner in range(size):  # pragma: no branch
            var number = faces[at + 1 + corner]
            if number < 0 or number >= len(points):
                raise Error("A mesh face names a vertex that is not there")
            indices.append(number)
            around.append(points[number])
            bulges.append(0.0)
        var item = polyline_entity(layer, around^, bulges^, True)
        item.filled = True
        item.face = 3
        mesh.faces.append(indices^)
        item.mesh_face = len(mesh.faces)
        out.append(item^)
        at += size + 1
    if len(out) > 0:
        out[0].mesh = mesh^
    return out^


def text_entity(
    layer: LayerId, at: V3, height: Float64, rotation: Angle64, text: String
) raises -> Entity:
    """Return one line of text.

    Args:
        layer: The layer.
        at: The left end of the baseline.
        height: The height of a capital letter, in drawing units.
        rotation: The angle of the baseline.
        text: The characters.

    Returns:
        The entity.

    Raises:
        Error: If the height is not above zero.
    """
    if not height > 0.0:
        raise Error("A text height must be above zero")
    var points: List[V3] = [at]
    var out = Entity(TEXT_ENTITY, layer, points^)
    out.radius = height
    out.start = rotation
    out.text = text
    return out^


def _is_hex(byte: Int) -> Bool:
    """Return whether a byte is a hexadecimal digit."""
    return (
        (byte >= 48 and byte <= 57)
        or (byte >= 65 and byte <= 70)
        or (byte >= 97 and byte <= 102)
    )


def plain_text(raw: String) -> String:
    """Return the characters of paragraph text without its format codes.

    A paragraph of a drawing file holds format codes between its
    characters. A code starts with a backslash.

    Args:
        raw: The text of an `MTEXT` record.

    Returns:
        The characters. `\\P` becomes a line break, and `\\~` becomes a
        space. `\\\\`, `\\{` and `\\}` become the second character. A
        stack `\\Sa^b;` becomes `a/b`. `\\U+` with four hexadecimal digits
        becomes that character. A code that has a value and ends with a
        semicolon is removed, and so are the single-letter codes and the
        braces that group text.
    """
    var bytes = raw.as_bytes()
    var count = len(bytes)
    var out = String("")
    var first = 0
    var index = 0
    while index < count:
        var byte = Int(bytes[index])
        # 92 is a backslash, 123 and 125 are the braces.
        if byte != 92 and byte != 123 and byte != 125:
            index += 1
            continue
        out += String(from_utf8_lossy=bytes[first:index])
        index += 1
        first = index
        if byte != 92 or index >= count:
            continue
        var code = Int(bytes[index])
        index += 1
        first = index
        if code == 92 or code == 123 or code == 125:
            first = index - 1
        elif code == 80:
            out += "\n"
        elif code == 126:
            out += " "
        elif code == 85 and index + 4 < count and Int(bytes[index]) == 43:
            var value = 0
            var digits = 0
            while digits < 4 and _is_hex(Int(bytes[index + 1 + digits])):
                var digit = Int(bytes[index + 1 + digits])
                if digit >= 97:
                    digit -= 87
                elif digit >= 65:
                    digit -= 55
                else:
                    digit -= 48
                value = value * 16 + digit
                digits += 1
            if digits == 4:
                out += chr(value)
                index += 5
            first = index
        elif code == 83:
            # A stack: the parts are divided by `^`, `/` or `#`.
            var stop = index
            while stop < count and Int(bytes[stop]) != 59:
                stop += 1
            var part = index
            for at in range(index, stop):
                var mark = Int(bytes[at])
                if mark == 94 or mark == 47 or mark == 35:
                    out += String(from_utf8_lossy=bytes[part:at])
                    out += "/"
                    part = at + 1
            out += String(from_utf8_lossy=bytes[part:stop])
            index = stop + 1 if stop < count else stop
            first = index
        elif (
            code == 76
            or code == 108
            or code == 79
            or code == 111
            or code == 75
            or code == 107
            or code == 78
            or code == 88
        ):
            # Underline, overline, strike, a column break and a stop.
            pass
        else:
            # A code with a value: remove it up to its semicolon.
            var stop = index
            while stop < count and Int(bytes[stop]) != 59:
                stop += 1
            index = stop + 1 if stop < count else stop
            first = index
    out += String(from_utf8_lossy=bytes[first:count])
    return out^


def _code_value(bytes: Span[UInt8, _], start: Int, stop: Int) -> Float64:
    """Return the number at the start of a format code."""
    var value = 0.0
    var scale = 0.1
    var frac = False
    var index = start
    while index < stop:
        var byte = Int(bytes[index])
        if byte == 46:
            frac = True
        elif byte >= 48 and byte <= 57:
            if frac:
                value += Float64(byte - 48) * scale
                scale *= 0.1
            else:
                value = value * 10.0 + Float64(byte - 48)
        else:
            break
        index += 1
    return value


def paragraph_height(raw: String, base: Float64) -> Float64:
    """Return the height of a paragraph when every letter has one height.

    Args:
        raw: The text of an `MTEXT` record.
        base: The height of the record.

    Returns:
        The height of the letters. `\\H` with a number sets that height.
        `\\H` with a number and `x` multiplies the current height. Braces
        keep a height for the letters inside them. If the letters have
        more than one height, the result is `base`.
    """
    var bytes = raw.as_bytes()
    var count = len(bytes)
    var stack = List[Float64]()
    var current = base
    var seen = -1.0
    var mixed = False
    var index = 0
    while index < count:
        var byte = Int(bytes[index])
        if byte == 123:
            stack.append(current)
            index += 1
            continue
        if byte == 125:
            if len(stack) > 0:
                current = stack[len(stack) - 1]
                _ = stack.pop()
            index += 1
            continue
        if byte == 92 and index + 1 < count:
            var code = Int(bytes[index + 1])
            index += 2
            if code == 72:
                var stop = index
                while stop < count and Int(bytes[stop]) != 59:
                    stop += 1
                var value = _code_value(bytes, index, stop)
                var relative = stop > index and Int(bytes[stop - 1]) == 120
                if relative:
                    current *= value
                elif value > 0.0:
                    current = value
                index = stop + 1 if stop < count else stop
                continue
            if (
                code == 92
                or code == 123
                or code == 125
                or code == 80
                or code == 126
            ):
                if seen < 0.0:
                    seen = current
                elif seen != current:
                    mixed = True
                continue
            if code == 83:
                while index < count and Int(bytes[index]) != 59:
                    index += 1
                if index < count:
                    index += 1
                if seen < 0.0:
                    seen = current
                elif seen != current:
                    mixed = True
                continue
            if (
                code == 76
                or code == 108
                or code == 79
                or code == 111
                or code == 75
                or code == 107
                or code == 78
                or code == 88
            ):
                continue
            while index < count and Int(bytes[index]) != 59:
                index += 1
            if index < count:
                index += 1
            continue
        if seen < 0.0:
            seen = current
        elif seen != current:
            mixed = True
        index += 1
    if mixed or not seen > 0.0:
        return base
    return seen


def paragraph_color(raw: String, base: Int) -> Int:
    """Return the color of a paragraph when every letter has one color.

    Args:
        raw: The text of an `MTEXT` record.
        base: The color of the record.

    Returns:
        The color index of the letters. `\\C` sets an index. Braces keep
        a color for the letters inside them. If the letters have more
        than one color, the result is `base`.
    """
    var bytes = raw.as_bytes()
    var count = len(bytes)
    var stack = List[Int]()
    var current = base
    var seen = -1
    var mixed = False
    var index = 0
    while index < count:
        var byte = Int(bytes[index])
        if byte == 123:
            stack.append(current)
            index += 1
            continue
        if byte == 125:
            if len(stack) > 0:
                current = stack[len(stack) - 1]
                _ = stack.pop()
            index += 1
            continue
        if byte == 92 and index + 1 < count:
            var code = Int(bytes[index + 1])
            index += 2
            if code == 67:
                var stop = index
                while stop < count and Int(bytes[stop]) != 59:
                    stop += 1
                current = Int(_code_value(bytes, index, stop))
                index = stop + 1 if stop < count else stop
                continue
            if (
                code == 92
                or code == 123
                or code == 125
                or code == 80
                or code == 126
                or code == 83
            ):
                if seen < 0:
                    seen = current
                elif seen != current:
                    mixed = True
                if code == 83:
                    while index < count and Int(bytes[index]) != 59:
                        index += 1
                    if index < count:
                        index += 1
                continue
            if (
                code == 76
                or code == 108
                or code == 79
                or code == 111
                or code == 75
                or code == 107
                or code == 78
                or code == 88
            ):
                continue
            while index < count and Int(bytes[index]) != 59:
                index += 1
            if index < count:
                index += 1
            continue
        if seen < 0:
            seen = current
        elif seen != current:
            mixed = True
        index += 1
    if mixed or seen < 0:
        return base
    return seen


def _font_name(bytes: Span[UInt8, _], start: Int, stop: Int) -> String:
    """Return the font name at the start of a font code."""
    var cut = start
    while cut < stop and Int(bytes[cut]) != 124:
        cut += 1
    return String(from_utf8_lossy=bytes[start:cut])


def paragraph_font(raw: String, base: String) -> String:
    """Return the font of a paragraph when every letter has one font.

    Args:
        raw: The text of an `MTEXT` record.
        base: The font of the record, or of its style.

    Returns:
        The font of the letters. `\\f` sets a TrueType font. `\\F` sets an
        SHX font. The name ends at a bar or a semicolon. Braces keep a
        font for the letters inside them. If the letters have more than
        one font, the result is `base`.
    """
    var bytes = raw.as_bytes()
    var count = len(bytes)
    var stack = List[String]()
    var current = base
    var seen = String("")
    var found = False
    var mixed = False
    var index = 0
    while index < count:
        var byte = Int(bytes[index])
        if byte == 123:
            stack.append(current)
            index += 1
            continue
        if byte == 125:
            if len(stack) > 0:
                current = stack[len(stack) - 1]
                _ = stack.pop()
            index += 1
            continue
        if byte == 92 and index + 1 < count:
            var code = Int(bytes[index + 1])
            index += 2
            if code == 102 or code == 70:
                var stop = index
                while stop < count and Int(bytes[stop]) != 59:
                    stop += 1
                current = _font_name(bytes, index, stop)
                index = stop + 1 if stop < count else stop
                continue
            if (
                code == 92
                or code == 123
                or code == 125
                or code == 80
                or code == 126
                or code == 83
            ):
                if not found:
                    seen = current
                    found = True
                elif seen != current:
                    mixed = True
                if code == 83:
                    while index < count and Int(bytes[index]) != 59:
                        index += 1
                    if index < count:
                        index += 1
                continue
            if (
                code == 76
                or code == 108
                or code == 79
                or code == 111
                or code == 75
                or code == 107
                or code == 78
                or code == 88
            ):
                continue
            while index < count and Int(bytes[index]) != 59:
                index += 1
            if index < count:
                index += 1
            continue
        if not found:
            seen = current
            found = True
        elif seen != current:
            mixed = True
        index += 1
    if mixed or not found:
        return base
    return seen


def _append_letter(
    mut out: List[ParagraphLetter],
    character: String,
    height: Float64,
    color: Int,
    font: String,
):
    """Append one letter of a paragraph."""
    out.append(ParagraphLetter(character, height, color, font))


def paragraph_letters(
    raw: String,
    base_height: Float64,
    base_color: Int,
    base_font: String = "",
) -> List[ParagraphLetter]:
    """Return the letters of a paragraph with the height, color and font of each.

    Args:
        raw: The text of an `MTEXT` record.
        base_height: The height of the record.
        base_color: The color of the record.
        base_font: The font of the record, or of its style.

    Returns:
        The letters. `\\H` and `\\C` change the height and the color.
        `\\f` and `\\F` change the font. Braces keep those values for
        the letters inside them.
    """
    var bytes = raw.as_bytes()
    var count = len(bytes)
    var heights = List[Float64]()
    var colors = List[Int]()
    var fonts = List[String]()
    var height = base_height
    var color = base_color
    var font = base_font
    var out = List[ParagraphLetter]()
    var index = 0
    while index < count:
        var byte = Int(bytes[index])
        if byte == 123:
            heights.append(height)
            colors.append(color)
            fonts.append(font)
            index += 1
            continue
        if byte == 125:
            if len(heights) > 0:
                height = heights[len(heights) - 1]
                color = colors[len(colors) - 1]
                font = fonts[len(fonts) - 1]
                _ = heights.pop()
                _ = colors.pop()
                _ = fonts.pop()
            index += 1
            continue
        if byte != 92:
            var start = index
            index += 1
            while (
                index < count
                and Int(bytes[index]) != 92
                and Int(bytes[index]) != 123
                and Int(bytes[index]) != 125
            ):
                index += 1
            var piece = String(from_utf8_lossy=bytes[start:index])
            for character in piece.codepoint_slices():  # pragma: no branch
                _append_letter(out, String(character), height, color, font)
            continue
        index += 1
        if index >= count:
            break
        var code = Int(bytes[index])
        index += 1
        if code == 92 or code == 123 or code == 125:
            _append_letter(out, chr(code), height, color, font)
        elif code == 80:
            _append_letter(out, "\n", height, color, font)
        elif code == 126:
            _append_letter(out, " ", height, color, font)
        elif code == 85 and index + 4 < count and Int(bytes[index]) == 43:
            var value = 0
            var digits = 0
            while digits < 4 and _is_hex(Int(bytes[index + 1 + digits])):
                var digit = Int(bytes[index + 1 + digits])
                if digit >= 97:
                    digit -= 87
                elif digit >= 65:
                    digit -= 55
                else:
                    digit -= 48
                value = value * 16 + digit
                digits += 1
            if digits == 4:
                _append_letter(out, chr(value), height, color, font)
                index += 5
        elif code == 83:
            var stop = index
            while stop < count and Int(bytes[stop]) != 59:
                stop += 1
            var part = index
            for at in range(index, stop):
                var mark = Int(bytes[at])
                if mark == 94 or mark == 47 or mark == 35:
                    var left = String(from_utf8_lossy=bytes[part:at])
                    for character in left.codepoint_slices():
                        _append_letter(
                            out, String(character), height, color, font
                        )
                    _append_letter(out, "/", height, color, font)
                    part = at + 1
            var right = String(from_utf8_lossy=bytes[part:stop])
            for character in right.codepoint_slices():
                _append_letter(out, String(character), height, color, font)
            index = stop + 1 if stop < count else stop
        elif code == 102 or code == 70:
            var stop = index
            while stop < count and Int(bytes[stop]) != 59:
                stop += 1
            font = _font_name(bytes, index, stop)
            index = stop + 1 if stop < count else stop
        elif code == 72:
            var stop = index
            while stop < count and Int(bytes[stop]) != 59:
                stop += 1
            var value = _code_value(bytes, index, stop)
            var relative = stop > index and Int(bytes[stop - 1]) == 120
            if relative:
                height *= value
            elif value > 0.0:
                height = value
            index = stop + 1 if stop < count else stop
        elif code == 67:
            var stop = index
            while stop < count and Int(bytes[stop]) != 59:
                stop += 1
            color = Int(_code_value(bytes, index, stop))
            index = stop + 1 if stop < count else stop
        elif (
            code == 76
            or code == 108
            or code == 79
            or code == 111
            or code == 75
            or code == 107
            or code == 78
            or code == 88
        ):
            pass
        else:
            while index < count and Int(bytes[index]) != 59:
                index += 1
            if index < count:
                index += 1
    return out^


def _paragraph_code(text: String) -> String:
    """Return text as the value of an `MTEXT` record."""
    var bytes = text.as_bytes()
    var out = String("")
    var first = 0
    for index in range(len(bytes)):
        var byte = Int(bytes[index])
        if byte != 10 and byte != 92 and byte != 123 and byte != 125:
            continue
        out += String(from_utf8_lossy=bytes[first:index])
        if byte == 10:
            out += "\\P"
            first = index + 1
        else:
            out += "\\"
            first = index
    out += String(from_utf8_lossy=bytes[first : len(bytes)])
    return out^


def insert_entity(
    layer: LayerId, block: BlockId, at: V3, scale: V3, rotation: Angle64
) raises -> Entity:
    """Return a placed copy of a block.

    Args:
        layer: The layer.
        block: The block.
        at: The place of the block's base point.
        scale: The scale on the three axes of the block.
        rotation: The rotation about the z axis.

    Returns:
        The entity.

    Raises:
        Error: If a scale is zero.
    """
    if scale.x == 0.0 or scale.y == 0.0 or scale.z == 0.0:
        raise Error("An insert scale must not be zero")
    var points: List[V3] = [at]
    var out = Entity(INSERT_ENTITY, layer, points^)
    out.block = block
    out.scale = scale
    out.start = rotation
    return out^


def set_grid(
    mut insert: Entity,
    columns: Int,
    rows: Int,
    column_step: Float64,
    row_step: Float64,
) raises:
    """Make an insert place its block in columns and rows.

    Args:
        insert: The insert.
        columns: How many columns. A count below one stands for one, as
            it does in a file.
        rows: How many rows.
        column_step: The distance from one column to the next.
        row_step: The distance from one row to the next.

    Raises:
        Error: If the insert would place more than `GRID_LIMIT` blocks.
    """
    insert.columns = max(columns, 1)
    insert.rows = max(rows, 1)
    if insert.columns > GRID_LIMIT // insert.rows:
        raise Error("An insert has a count of copies that is not valid")
    insert.column_step = column_step
    insert.row_step = row_step


struct Viewport(Copyable, Movable):
    """A window of a sheet that shows the model from above."""

    var center: V3
    """The center of the window on the sheet."""
    var width: Float64
    """The width of the window on the sheet."""
    var height: Float64
    """The height of the window on the sheet."""
    var target: V3
    """The point of the model that the view looks at."""
    var direction: V3
    """The vector from the target to the viewer."""
    var twist: Angle64
    """The angle that turns the view counterclockwise."""
    var middle: V3
    """The place of the view that is at the center of the window, from the
    target and after the twist."""
    var view_height: Float64
    """The height of the part of the model that the window shows."""
    var whole: Bool
    """Whether this is the view of the sheet itself, which shows no model."""
    var frozen: List[LayerId]
    """The layers that this viewport does not show."""
    var clip: List[V3]
    """The clip of a viewport that is not a rectangle. Empty for a rectangle."""
    var clip_handle: String
    """The DXF handle of the clip, before the reader resolves it."""
    var clip_id: Int
    """The DWG handle of the clip, or zero."""

    def __init__(out self, center: V3, width: Float64, height: Float64) raises:
        """Create a window that shows the model at its own size.

        Args:
            center: The center of the window on the sheet.
            width: The width of the window.
            height: The height of the window.

        Raises:
            Error: If a size is not above zero.
        """
        if not (width > 0.0 and height > 0.0):
            raise Error("A viewport must have a width and a height")
        self.center = center
        self.width = width
        self.height = height
        self.target = v3(0.0, 0.0, 0.0)
        self.direction = v3(0.0, 0.0, 1.0)
        self.twist = Angle64(0.0, DEGREE64)
        self.middle = v3(0.0, 0.0, 0.0)
        self.view_height = height
        self.whole = False
        self.frozen = List[LayerId]()
        self.clip = List[V3]()
        self.clip_handle = String("")
        self.clip_id = 0


struct Block(Copyable, Movable):
    """A named list of entities that an insert places."""

    var name: String
    """The block's name. Two names that differ only in case are one block."""
    var source_handle: Int
    """The original DWG block record handle, including anonymous blocks."""
    var base: V3
    """The point of the block that an insert puts at its place."""
    var entities: List[Entity]
    """The entities of the block."""
    var definitions: List[AttributeDefinition]
    """The attribute definitions of the block."""
    var viewports: List[Viewport]
    """The windows of a block that is a sheet."""

    def __init__(out self, name: String):
        """Create a block with no entities and its base at the origin.

        Args:
            name: The block's name.
        """
        self.name = name
        self.source_handle = 0
        self.base = v3(0.0, 0.0, 0.0)
        self.entities = List[Entity]()
        self.definitions = List[AttributeDefinition]()
        self.viewports = List[Viewport]()


struct DimensionStyle(Copyable, Movable):
    """The name and text size settings of a dimension style."""

    var name: String
    """The spelling in the style table."""
    var height: Float64
    """The text height of group 140."""
    var scale: Float64
    """The dimension scale of group 40."""
    var arrow_size: Float64
    """The unscaled arrow size of group 41, or zero if absent."""

    def __init__(
        out self,
        name: String,
        height: Float64,
        scale: Float64,
        arrow_size: Float64 = 0.0,
    ):
        """Create a dimension style with an optional arrow size."""
        self.name = name
        self.height = height
        self.scale = scale
        self.arrow_size = arrow_size

    def arrow_length(self) -> Float64:
        """Return the drawing length of the arrow and leader hook."""
        return self.arrow_size * (self.scale if self.scale > 0.0 else 1.0)


struct Drawing(Copyable, Movable):
    """Layers, blocks and the entities on them."""

    var layers: List[Layer]
    """The layers. The first is layer `0`."""
    var blocks: List[Block]
    """The blocks."""
    var entities: List[Entity]
    """The entities of the model space, in the order of the file."""
    var paper: List[Entity]
    """The entities of the paper space: the sheet, not the model."""
    var viewports: List[Viewport]
    """The windows of the paper space."""
    var skipped: Int
    """How many entities a reader did not keep."""
    var unit: DrawingUnit
    """The length of one drawing unit. `UNITLESS` when the file gives none."""
    var line_types: List[LineType]
    """The line types. The first three are those of the layer, of the
    block, and without gaps."""
    var line_scale: Float64
    """The scale of every line type's pattern."""
    var entity_line_scale: Float64
    """The current entity line type scale (`$CELTSCALE`)."""
    var line_weight: Int
    """The default lineweight, in hundredths of a millimeter."""
    var fill_mode: Bool
    """Whether solids, faces, arrows and solid hatches are filled."""
    var text_size: Float64
    """The default text height. Zero when the file gives none."""
    var point_mode: Int
    """How a point is drawn. Zero is a dot. One draws nothing."""
    var point_size: Float64
    """The size of a point mark, in drawing units. Zero uses one unit
    when the mark needs a size."""
    var att_mode: Int
    """How attributes are drawn. Zero draws none, one draws the visible
    ones, and two draws all of them."""
    var qtext_mode: Bool
    """Whether text is drawn as a box."""
    var mirr_text: Bool
    """Whether a mirror reverses the letters of a text."""
    var spl_frame: Bool
    """Whether a face draws its invisible edges."""
    var pline_gen: Bool
    """Whether a new polyline draws its line type across its vertices."""
    var styles: List[TextStyle]
    """The text styles. The first is `Standard`."""
    var dimension_styles: Dict[String, DimensionStyle]
    """Dimension styles by upper-case name."""
    var layouts: Dict[String, LayoutInfo]
    """DXF layout settings by upper-case block record name."""
    var catalog: CompositeCatalog
    """Symbol and dictionary references for native annotation records."""

    def __init__(out self):
        """Create a drawing with layer `0` and no entities."""
        self.layers = [Layer("0", 7)]
        self.blocks = List[Block]()
        self.entities = List[Entity]()
        self.paper = List[Entity]()
        self.viewports = List[Viewport]()
        self.skipped = 0
        self.unit = UNITLESS
        self.line_types = [
            LineType("ByLayer"),
            LineType("ByBlock"),
            LineType("Continuous"),
        ]
        self.line_scale = 1.0
        self.entity_line_scale = 1.0
        self.line_weight = 25
        self.fill_mode = True
        self.text_size = 0.0
        self.point_mode = 0
        self.point_size = 0.0
        self.att_mode = 1
        self.qtext_mode = False
        self.mirr_text = False
        self.spl_frame = False
        self.pline_gen = False
        self.styles = [TextStyle("Standard")]
        self.dimension_styles = Dict[String, DimensionStyle]()
        self.layouts = Dict[String, LayoutInfo]()
        self.catalog = CompositeCatalog()

    def layer(mut self, name: String) -> LayerId:
        """Return the layer of a name, and add the layer if it is new.

        Args:
            name: The layer's name, in any case.

        Returns:
            The layer's id.
        """
        var upper = name.upper()
        for index in range(len(self.layers)):
            if self.layers[index].name.upper() == upper:
                return LayerId(index)
        self.layers.append(Layer(name, 7))
        return LayerId(len(self.layers) - 1)

    def line_type(mut self, name: String) -> LineTypeId:
        """Return the line type of a name, and add it if it is new.

        Args:
            name: The name, in any case.

        Returns:
            The line type's id. A new line type has no gaps.
        """
        var upper = name.upper()
        for index in range(len(self.line_types)):
            if self.line_types[index].name.upper() == upper:
                return LineTypeId(index)
        self.line_types.append(LineType(name))
        return LineTypeId(len(self.line_types) - 1)

    def style(mut self, name: String) -> TextStyleId:
        """Return the text style of a name, and add the style if it is new.

        Args:
            name: The style's name, in any case.

        Returns:
            The style's id.
        """
        var given = name if name != "" else String("Standard")
        var upper = given.upper()
        for index in range(len(self.styles)):  # pragma: no branch
            if self.styles[index].name.upper() == upper:
                return TextStyleId(index)
        self.styles.append(TextStyle(given))
        return TextStyleId(len(self.styles) - 1)

    def block(mut self, name: String) -> BlockId:
        """Return the block of a name, and add an empty block if it is new.

        Args:
            name: The block's name, in any case.

        Returns:
            The block's id.
        """
        var upper = name.upper()
        for index in range(len(self.blocks)):
            if self.blocks[index].name.upper() == upper:
                return BlockId(index)
        self.blocks.append(Block(name))
        return BlockId(len(self.blocks) - 1)

    def check(self, entity: Entity) raises:
        """Refuse an entity that this drawing cannot hold.

        Args:
            entity: The entity.

        Raises:
            Error: If its kind is not valid, its layer is not a layer of
                this drawing, its color is not from 0 to 256, its
                line type or its text style is not one of this drawing, its
                true color or its count of copies is not valid, its line type
                scale is not above zero, its text anchor is not valid, or it
                is an insert of a block that is not a block of this drawing.
        """
        require_entity_kind(entity.kind)
        require_layer(entity.layer, len(self.layers))
        if entity.color < BLOCK_COLOR or entity.color > LAYER_COLOR:
            raise Error("An entity color must be from 0 to 256")
        require_line_type(entity.line_type, len(self.line_types))
        require_text_style(entity.style, len(self.styles))
        require_text_anchor(entity.anchor)
        if not entity.line_scale > 0.0 or not isfinite(entity.line_scale):
            raise Error("A line type scale must be above zero")
        if entity.rgb < -1 or entity.rgb >= TRUE_COLOR:
            raise Error("A true color must have three bytes")
        if (
            entity.columns < 1
            or entity.rows < 1
            or entity.columns > GRID_LIMIT // entity.rows
        ):
            raise Error("An insert has a count of copies that is not valid")
        if entity.kind == INSERT_ENTITY:
            require_block(entity.block, len(self.blocks))

    def add(mut self, var entity: Entity) raises:
        """Add an entity to the drawing.

        Args:
            entity: The entity.

        Raises:
            Error: If `check` refuses the entity.
        """
        self.check(entity)
        self.entities.append(entity^)

    def add_to_paper(mut self, var entity: Entity) raises:
        """Add an entity to the paper space.

        Args:
            entity: The entity.

        Raises:
            Error: If `check` refuses the entity.
        """
        self.check(entity)
        self.paper.append(entity^)

    def add_to_block(mut self, block: BlockId, var entity: Entity) raises:
        """Add an entity to a block.

        Args:
            block: The block.
            entity: The entity.

        Raises:
            Error: If the block is not a block of this drawing, or `check`
                refuses the entity.
        """
        require_block(block, len(self.blocks))
        self.check(entity)
        self.blocks[block.value].entities.append(entity^)


def _line_marks(
    tags: List[DxfTag], first: Int, end: Int
) raises -> List[LineMark]:
    """Return the shape or the text of each part of a line type."""
    var marks = List[LineMark]()
    var current = LineMark()
    var started = False
    for index in range(first, end):
        var code = tags[index].code
        if code == 49:
            if started:
                marks.append(current.copy())
            current = LineMark()
            started = True
            continue
        if not started:
            continue
        if code == 74:
            var flags = tag_integer(tags[index])
            current.absolute = flags & 1 != 0
            if flags & 2 != 0:
                current.kind = 2
            elif flags & 4 != 0:
                current.kind = 1
        elif code == 75:
            current.shape = tag_integer(tags[index])
        elif code == 340:
            current.style = tags[index].value.upper()
        elif code == 46:
            var scale = tag_number(tags[index])
            if scale > 0.0:
                current.scale = scale
        elif code == 50:
            current.rotation = tag_number(tags[index]) * (pi / 180.0)
        elif code == 44:
            current.dx = tag_number(tags[index])
        elif code == 45:
            current.dy = tag_number(tags[index])
        elif code == 9:
            current.text = tags[index].value
            if current.kind == 0:
                current.kind = 2
    if started:
        marks.append(current^)
    var any = False
    for index in range(len(marks)):
        if marks[index].kind != 0:
            any = True
    if not any:
        marks.clear()
    return marks^


def _resolve_mark_styles(
    mut drawing: Drawing, handles: Dict[String, String]
) raises:
    """Replace each line type style handle with the name of that style."""
    for kind in range(len(drawing.line_types)):  # pragma: no branch
        for index in range(len(drawing.line_types[kind].marks)):
            var style = drawing.line_types[kind].marks[index].style
            if style != "" and style in handles:
                drawing.line_types[kind].marks[index].style = handles[style]


def _find(tags: List[DxfTag], first: Int, end: Int, code: Int) -> Int:
    """Return the index of the first tag of a code in a record, or -1."""
    for index in range(first, end):
        if tags[index].code == code:
            return index
    return -1


def _number(
    tags: List[DxfTag], first: Int, end: Int, code: Int, fallback: Float64
) raises -> Float64:
    """Return the number of a code in a record, or a fallback."""
    var index = _find(tags, first, end, code)
    if index < 0:
        return fallback
    return tag_number(tags[index])


def _integer(
    tags: List[DxfTag], first: Int, end: Int, code: Int, fallback: Int
) raises -> Int:
    """Return the integer of a code in a record, or a fallback."""
    var index = _find(tags, first, end, code)
    if index < 0:
        return fallback
    return tag_integer(tags[index])


def _text(
    tags: List[DxfTag], first: Int, end: Int, code: Int, fallback: String
) -> String:
    """Return the text of a code in a record, or a fallback."""
    var index = _find(tags, first, end, code)
    if index < 0:
        return fallback
    return tags[index].value


def _point(tags: List[DxfTag], first: Int, end: Int, code: Int) raises -> V3:
    """Return the point whose x has a code. Its y and z are 10 and 20 above."""
    return v3(
        _number(tags, first, end, code, 0.0),
        _number(tags, first, end, code + 10, 0.0),
        _number(tags, first, end, code + 20, 0.0),
    )


def _embedded(tags: List[DxfTag], first: Int, end: Int) -> Int:
    """Return the index of an embedded object, or `end` when there is none."""
    for index in range(first, end):
        if tags[index].code == 101 and tags[index].value == "Embedded Object":
            return index
    return end


def _mtext_raw(tags: List[DxfTag], first: Int, end: Int) -> String:
    """Return the text of an `MTEXT` before any embedded object."""
    var stop = _embedded(tags, first, end)
    var raw = String("")
    for index in range(first, stop):
        if tags[index].code == 3:
            raw += tags[index].value
    raw += _text(tags, first, stop, 1, "")
    return raw^


def _attribute_text(tags: List[DxfTag], first: Int, end: Int) -> String:
    """Return the text of an attribute. A paragraph comes from its `MTEXT`."""
    var at = _embedded(tags, first, end)
    if at < end:
        return plain_text(_mtext_raw(tags, at + 1, end))
    return _text(tags, first, end, 1, "")


def _light_polyline(
    tags: List[DxfTag], first: Int, end: Int, layer: LayerId
) raises -> Entity:
    """Return the polyline of an `LWPOLYLINE` record."""
    var elevation = _number(tags, first, end, 38, 0.0)
    var points = List[V3]()
    var bulges = List[Float64]()
    var starts = List[Float64]()
    var ends = List[Float64]()
    var ids = List[Int]()
    var has_ids = False
    for index in range(first, end):
        var code = tags[index].code
        if code == 10:
            points.append(v3(tag_number(tags[index]), 0.0, elevation))
            bulges.append(0.0)
            starts.append(0.0)
            ends.append(0.0)
            ids.append(0)
        elif code == 91 and len(ids) > 0:
            ids[len(ids) - 1] = tag_integer(tags[index])
            has_ids = True
        elif code == 20 or code == 40 or code == 41 or code == 42:
            if len(points) == 0:
                raise Error(
                    String(
                        "Line ",
                        tags[index].line,
                        ": a polyline value comes before its vertex",
                    )
                )
            var last = len(points) - 1
            if code == 20:
                points[last] = v3(
                    points[last].x, tag_number(tags[index]), elevation
                )
            elif code == 40:
                starts[last] = tag_number(tags[index])
            elif code == 41:
                ends[last] = tag_number(tags[index])
            else:
                bulges[last] = tag_number(tags[index])
    var flags = _integer(tags, first, end, 70, 0)
    var closed = flags % 2 == 1
    var out = polyline_entity(layer, points^, bulges^, closed)
    out.lightweight = True
    if has_ids:
        out.vertex_ids = ids^
    out.pline_gen = flags & 128 != 0
    var wide = False
    for index in range(len(starts)):
        if starts[index] > 0.0 or ends[index] > 0.0:
            wide = True
    if wide:
        out.start_widths = starts^
        out.end_widths = ends^
    else:
        var width = _number(tags, first, end, 43, 0.0)
        out.uniform_width = width > 0.0
        apply_polyline_width(out, width)
    return out^


def _read_entity(
    tags: List[DxfTag],
    first: Int,
    end: Int,
    name: String,
    layer: LayerId,
    block: BlockId,
    mut entities: List[Entity],
    mut open: Int,
    line_type: LineTypeId,
    line_scale: Float64,
    style: TextStyleId,
    style_width: Float64,
    style_oblique: Angle64,
    annotation_size: Float64,
    text_size: Float64,
    models: Dict[Int, List[UInt8]],
) raises -> Bool:
    """Append the entities of a record with their color and line type."""
    var before = len(entities)
    var kept = _read_shape(
        tags,
        first,
        end,
        name,
        layer,
        block,
        entities,
        open,
        annotation_size,
        text_size,
        models,
    )
    if name != "SEQEND":
        var color = _integer(tags, first, end, 62, LAYER_COLOR)
        if color < BLOCK_COLOR or color > LAYER_COLOR:
            color = LAYER_COLOR
        var rgb = _true_color(tags, first, end)
        var color_name = _text(tags, first, end, 430, "")
        var transparency = _integer(tags, first, end, 440, -1)
        var weight = _integer(tags, first, end, 370, LAYER_WEIGHT)
        if not valid_lineweight(weight):
            weight = LAYER_WEIGHT
        for index in range(before, len(entities)):
            entities[index].color = color
            entities[index].rgb = rgb
            entities[index].color_name = color_name
            entities[index].transparency = transparency
            entities[index].line_type = line_type
            entities[index].line_scale = line_scale
            entities[index].line_weight = weight
            if name == "TEXT" or name == "MTEXT":
                entities[index].style = style
                if name == "MTEXT" or _find(tags, first, end, 41) < 0:
                    entities[index].scale = v3(style_width, 1.0, 1.0)
                if _find(tags, first, end, 51) >= 0:
                    entities[index].oblique = Angle64(
                        _number(tags, first, end, 51, 0.0), DEGREE64
                    )
                else:
                    entities[index].oblique = style_oblique
            if name == "MTEXT":
                var raw = _mtext_raw(tags, first, end)
                var shade = paragraph_color(raw, entities[index].color)
                if shade != entities[index].color:
                    entities[index].color = shade
                entities[index].font = paragraph_font(raw, "")
        var thick = _number(tags, first, end, 39, 0.0)
        for index in range(before, len(entities)):  # pragma: no branch
            entities[index].thickness = thick
        if _planar(name, tags, first, end):
            var normal = _extrusion(tags, first, end)
            for index in range(before, len(entities)):  # pragma: no branch
                entities[index].extrusion = normal
        elif name == "LINE" or name == "POINT":
            var normal = _extrusion(tags, first, end)
            for index in range(before, len(entities)):  # pragma: no branch
                entities[index].extrusion = normal
    if kept and before < len(entities):
        var marker = String("")
        if name == "MLINE":
            multiline_cuts(entities, before, tags, first, end)
            marker = "AcDbMline"
        elif name == "LEADER":
            marker = "AcDbLeader"
        elif name == "MULTILEADER":
            marker = "AcDbMLeader"
        elif name == "TOLERANCE":
            marker = "AcDbFcf"
        elif name == "ACAD_TABLE":
            marker = "AcDbBlockReference"
        if marker != "":
            if name == "LEADER" or name == "TOLERANCE":
                entities[before].dim_style = _text(tags, first, end, 3, "")
            retain_record(
                entities,
                before,
                name,
                subclass_fields(tags, first, end, marker),
            )
    return kept


def _planar(
    name: String, tags: List[DxfTag], first: Int, end: Int
) raises -> Bool:
    """Return whether a record keeps its points in an object plane."""
    if (
        name == "CIRCLE"
        or name == "ARC"
        or name == "TEXT"
        or name == "MTEXT"
        or name == "INSERT"
        or name == "LWPOLYLINE"
        or name == "HATCH"
        or name == "SOLID"
        or name == "TRACE"
    ):
        return True
    if name != "POLYLINE":
        return False
    # A three-dimensional polyline, a mesh and a mesh of faces use the
    # world plane. Their points are already world coordinates.
    var flags = _integer(tags, first, end, 70, 0)
    return flags & 8 == 0 and flags & 16 == 0 and flags & 64 == 0


def _extrusion(tags: List[DxfTag], first: Int, end: Int) raises -> V3:
    """Return the extrusion of a record, or the world z axis."""
    if (
        _find(tags, first, end, 210) < 0
        and _find(tags, first, end, 220) < 0
        and _find(tags, first, end, 230) < 0
    ):
        return v3(0.0, 0.0, 1.0)
    return _point(tags, first, end, 210)


def _true_color(tags: List[DxfTag], first: Int, end: Int) raises -> Int:
    """Return the true color of a record, or minus one."""
    var rgb = _integer(tags, first, end, 420, -1)
    return rgb if rgb >= 0 and rgb < TRUE_COLOR else -1


def _read_shape(
    tags: List[DxfTag],
    first: Int,
    end: Int,
    name: String,
    layer: LayerId,
    block: BlockId,
    mut entities: List[Entity],
    mut open: Int,
    annotation_size: Float64,
    text_size: Float64,
    models: Dict[Int, List[UInt8]],
) raises -> Bool:
    """Append the entity of a record, and return whether it was kept."""
    var line = tags[first - 1].line
    if name != "VERTEX" and name != "ATTRIB" and name != "SEQEND":
        if (
            open >= 0
            and open < len(entities)
            and entities[open].kind == POLYLINE_ENTITY
        ):
            drop_zero_widths(entities[open])
            entities[open].radius = 0.0
            entities[open].wrap = 0.0
        open = -1
    if name == "POINT":
        entities.append(point_entity(layer, _point(tags, first, end, 10)))
    elif name == "LINE":
        entities.append(
            line_entity(
                layer,
                _point(tags, first, end, 10),
                _point(tags, first, end, 11),
            )
        )
    elif name == "RAY" or name == "XLINE":
        entities.append(
            ray_entity(
                layer,
                _point(tags, first, end, 10),
                _point(tags, first, end, 11),
                name == "XLINE",
            )
        )
    elif name == "CIRCLE":
        entities.append(
            circle_entity(
                layer,
                _point(tags, first, end, 10),
                _number(tags, first, end, 40, 0.0),
            )
        )
    elif name == "ARC":
        entities.append(
            arc_entity(
                layer,
                _point(tags, first, end, 10),
                _number(tags, first, end, 40, 0.0),
                Angle64(_number(tags, first, end, 50, 0.0), DEGREE64),
                Angle64(_number(tags, first, end, 51, 0.0), DEGREE64),
            )
        )
    elif name == "ELLIPSE":
        entities.append(
            ellipse_entity(
                layer,
                _point(tags, first, end, 10),
                _point(tags, first, end, 11),
                _number(tags, first, end, 40, 1.0),
                Angle64(_number(tags, first, end, 41, 0.0), RADIAN),
                Angle64(_number(tags, first, end, 42, 2.0 * pi), RADIAN),
            )
        )
    elif name == "SPLINE":
        if _find(tags, first, end, 10) < 0:
            # A spline of fit points and no control points.
            var fits = List[V3]()
            for index in range(first, end):
                var code = tags[index].code
                if code == 11:
                    fits.append(v3(tag_number(tags[index]), 0.0, 0.0))
                elif (code == 21 or code == 31) and len(fits) > 0:
                    var last = len(fits) - 1
                    fits[last] = _with(
                        fits[last], code, tag_number(tags[index])
                    )
            var flags = _integer(tags, first, end, 70, 0)
            var degree = _integer(tags, first, end, 71, 3)
            if len(fits) < 2 or degree < 1 or degree > 3:
                return False
            var fitted: Entity
            if degree == 1:
                fitted = linear_spline_entity(layer, fits, flags % 2 == 1)
            else:
                # A fit of degree two becomes the cubic through the same
                # points.
                fitted = fitted_spline_entity(
                    layer,
                    fits,
                    (flags // 64) % 2 + 2 * ((flags // 128) % 2),
                    _point(tags, first, end, 12),
                    _point(tags, first, end, 13),
                    flags % 2 == 1,
                )
            apply_spline_tolerances(
                fitted,
                _number(tags, first, end, 42, 0.0000001),
                _number(tags, first, end, 43, 0.0000001),
                _number(tags, first, end, 44, 0.0000000001),
            )
            entities.append(fitted^)
            return True
        entities.append(_spline(tags, first, end, layer))
    elif name == "HATCH":
        return _hatch(tags, first, end, layer, entities)
    elif name == "SOLID" or name == "TRACE" or name == "3DFACE":
        # A solid has its third and fourth corners across each other.
        var third = 12 if name == "3DFACE" else 13
        var hidden = 0
        var face = 3
        if name == "3DFACE":
            hidden = _integer(tags, first, end, 70, 0)
        elif name == "SOLID":
            face = 1
        else:
            face = 2
        entities.append(
            face_entity(
                layer,
                _point(tags, first, end, 10),
                _point(tags, first, end, 11),
                _point(tags, first, end, third),
                _point(tags, first, end, 25 - third),
                hidden,
                face,
            )
        )
    elif name == "LEADER":
        var points = List[V3]()
        var bulges = List[Float64]()
        for index in range(first, end):
            var code = tags[index].code
            if code == 10:
                points.append(v3(tag_number(tags[index]), 0.0, 0.0))
                bulges.append(0.0)
            elif (code == 20 or code == 30) and len(points) > 0:
                var last = len(points) - 1
                var value = tag_number(tags[index])
                if code == 20:
                    points[last] = v3(points[last].x, value, points[last].z)
                else:
                    points[last] = v3(points[last].x, points[last].y, value)
        if len(points) < 2:
            return False
        var tip = points[0]
        var toward = points[1]
        var size = _arrow_size(points, annotation_size)
        var arrow = _integer(tags, first, end, 71, 1) != 0
        entities.append(polyline_entity(layer, points^, bulges^, False))
        if arrow and size > 0.0:
            entities.append(leader_arrow(layer, tip, toward, size))
    elif name == "MULTILEADER":
        return _multileader(tags, first, end, layer, block, entities)
    elif name == "MLINE":
        var elements = _integer(tags, first, end, 73, 0)
        var vertices = List[V3]()
        var miters = List[V3]()
        var offsets = List[Float64]()
        var wanted = False
        for index in range(first, end):
            var code = tags[index].code
            if code == 11:
                vertices.append(v3(0.0, 0.0, 0.0))
                miters.append(v3(0.0, 0.0, 0.0))
            if len(vertices) == 0:
                continue
            var last = len(vertices) - 1
            if code == 11 or code == 21 or code == 31:
                vertices[last] = _with(
                    vertices[last], code - 1, tag_number(tags[index])
                )
            elif code == 13 or code == 23 or code == 33:
                miters[last] = _with(
                    miters[last], code - 3, tag_number(tags[index])
                )
            elif code == 74:
                # The first value after this count is the distance of
                # the line. A count of zero gives no distance.
                wanted = tag_integer(tags[index]) > 0
                if not wanted:
                    offsets.append(0.0)
            elif code == 41 and wanted:
                offsets.append(tag_number(tags[index]))
                wanted = False
        if len(vertices) < 2 or len(offsets) != len(vertices) * elements:
            return False
        entities.extend(
            multiline_entities(
                layer,
                vertices,
                miters,
                offsets,
                elements,
                _integer(tags, first, end, 71, 0) & 2 != 0,
            )
        )
        return elements > 0
    elif name == "MESH":
        # In AC1021 the common entity subclass can also have a group 92.
        # That value counts proxy graphics bytes, not control vertices.
        var surface = first
        for index in range(first, end):
            if tags[index].code == 100 and tags[index].value == "AcDbSubDMesh":
                surface = index + 1
                break
        var count_at = _find(tags, surface, end, 92)
        var faces_at = _find(tags, surface, end, 93)
        if count_at < 0 or faces_at < count_at:
            return False
        var points = List[V3]()
        for index in range(count_at, faces_at):  # pragma: no branch
            var code = tags[index].code
            if code == 10:
                points.append(v3(tag_number(tags[index]), 0.0, 0.0))
            elif (code == 20 or code == 30) and len(points) > 0:
                var last = len(points) - 1
                points[last] = _with(
                    points[last], code, tag_number(tags[index])
                )
        var faces = List[Int]()
        var size = tag_integer(tags[faces_at])
        if (
            size <= 0
            or size > end - faces_at - 1
            or len(points) != tag_integer(tags[count_at])
        ):
            return False
        # Groups 90 after group 94 are edge indices, not more face corners.
        var at = faces_at + 1
        for _ in range(size):  # pragma: no branch
            if tags[at].code != 90:
                return False
            faces.append(tag_integer(tags[at]))
            at += 1
        var parts = polygon_faces(layer, points, faces)
        ref mesh = parts[0].mesh.value()
        mesh.version = _integer(tags, surface, count_at, 71, 2)
        mesh.blend = _integer(tags, surface, count_at, 72, 0) != 0
        mesh.levels = _integer(tags, surface, count_at, 91, 0)
        mesh.read_edges(tags, at, end)
        entities.extend(parts^)
        return True
    elif name == "ACAD_TABLE":
        # The block of a table holds its lines and text.
        if not block.is_valid():
            return False
        entities.append(
            insert_entity(
                layer,
                block,
                _point(tags, first, end, 10),
                v3(1.0, 1.0, 1.0),
                Angle64(0.0, DEGREE64),
            )
        )
    elif name == "DIMENSION":
        # The block of a dimension holds its lines, arrows and text at
        # their places in the drawing.
        if not block.is_valid():
            return False
        var placed = insert_entity(
            layer,
            block,
            v3(0.0, 0.0, 0.0),
            v3(1.0, 1.0, 1.0),
            Angle64(0.0, DEGREE64),
        )
        placed.text = _text(tags, first, end, 1, "")
        placed.dim_style = _text(tags, first, end, 3, "")
        placed.dim_type = _integer(tags, first, end, 70, 0)
        placed.measure = _number(tags, first, end, 42, 0.0)
        var codes: List[Int] = [10, 11, 13, 14, 15, 16]
        for index in range(len(codes)):  # pragma: no branch
            if _find(tags, first, end, codes[index]) >= 0:
                placed.measure_points.append(
                    _point(tags, first, end, codes[index])
                )
                placed.measure_codes.append(codes[index])
        entities.append(placed^)
    elif name == "TEXT":
        var height = _number(tags, first, end, 40, 0.0)
        if not height > 0.0 and text_size > 0.0:
            height = text_size
        var text = text_entity(
            layer,
            _point(tags, first, end, 10),
            height,
            Angle64(_number(tags, first, end, 50, 0.0), DEGREE64),
            _text(tags, first, end, 1, ""),
        )
        var width = _number(tags, first, end, 41, 1.0)
        if width > 0.0:
            text.scale = v3(width, 1.0, 1.0)
        var generation = _integer(tags, first, end, 71, 0)
        text.backward = generation & 2 != 0
        text.upside_down = generation & 4 != 0
        entities.append(text^)
    elif name == "MTEXT":
        var raw = _mtext_raw(tags, first, end)
        var angle = Angle64(_number(tags, first, end, 50, 0.0), DEGREE64)
        if _find(tags, first, end, 50) < 0 and _find(tags, first, end, 11) >= 0:
            angle = Angle64(
                atan2(
                    _number(tags, first, end, 21, 0.0),
                    _number(tags, first, end, 11, 1.0),
                ),
                RADIAN,
            )
        var height = _number(tags, first, end, 40, 0.0)
        if not height > 0.0 and text_size > 0.0:
            height = text_size
        var text = text_entity(
            layer,
            _point(tags, first, end, 10),
            height,
            angle,
            plain_text(raw),
        )
        text.paragraph = raw
        text.radius = paragraph_height(raw, height)
        var anchor = TextAnchor(_integer(tags, first, end, 71, 1))
        if not anchor.is_valid() or anchor == BASELINE_ANCHOR:
            anchor = TOP_LEFT_ANCHOR
        text.anchor = anchor
        text.wrap = max(_number(tags, first, end, 41, 0.0), 0.0)
        entities.append(text^)
    elif name == "INSERT":
        var insert = insert_entity(
            layer,
            block,
            _point(tags, first, end, 10),
            v3(
                _number(tags, first, end, 41, 1.0),
                _number(tags, first, end, 42, 1.0),
                _number(tags, first, end, 43, 1.0),
            ),
            Angle64(_number(tags, first, end, 50, 0.0), DEGREE64),
        )
        set_grid(
            insert,
            _integer(tags, first, end, 70, 1),
            _integer(tags, first, end, 71, 1),
            _number(tags, first, end, 44, 0.0),
            _number(tags, first, end, 45, 0.0),
        )
        entities.append(insert^)
        open = len(entities) - 1
    elif name == "ATTRIB":
        if open < 0 or entities[open].kind != INSERT_ENTITY:
            raise Error(String("Line ", line, ": an ATTRIB has no INSERT"))
        entities[open].attributes.append(
            Attribute(
                _text(tags, first, end, 2, ""),
                _attribute_text(tags, first, end),
                _point(tags, first, end, 10),
                _number(tags, first, end, 40, 0.0),
                Angle64(_number(tags, first, end, 50, 0.0), DEGREE64),
                _integer(tags, first, end, 70, 0) % 2 == 1,
            )
        )
    elif name == "LWPOLYLINE":
        entities.append(_light_polyline(tags, first, end, layer))
    elif name == "POLYLINE":
        var flags = _integer(tags, first, end, 70, 0)
        var closed = flags % 2 == 1
        entities.append(
            polyline_entity(layer, List[V3](), List[Float64](), closed)
        )
        open = len(entities) - 1
        entities[open].pline_gen = flags & 128 != 0
        entities[open].radius = _number(tags, first, end, 40, 0.0)
        entities[open].wrap = _number(tags, first, end, 41, 0.0)
    elif name == "VERTEX":
        if open < 0 or entities[open].kind != POLYLINE_ENTITY:
            raise Error(String("Line ", line, ": a VERTEX has no POLYLINE"))
        var flags = _integer(tags, first, end, 70, 0)
        if flags & 192 == 128:
            # A face of a mesh of faces: four vertex numbers. They stay
            # in the knots of the polyline until its end.
            for code in range(71, 75):
                entities[open].knots.append(
                    Float64(_integer(tags, first, end, code, 0))
                )
        else:
            entities[open].points.append(_point(tags, first, end, 10))
            entities[open].bulges.append(_number(tags, first, end, 42, 0.0))
            var start_width = _number(
                tags, first, end, 40, entities[open].radius
            )
            var end_width = _number(tags, first, end, 41, entities[open].wrap)
            entities[open].start_widths.append(start_width)
            entities[open].end_widths.append(end_width)
    elif name == "IMAGE" or name == "WIPEOUT":
        var xs = List[Float64]()
        var ys = List[Float64]()
        for index in range(first, end):  # pragma: no branch
            if tags[index].code == 14:
                xs.append(tag_number(tags[index]))
                ys.append(0.0)
            elif tags[index].code == 24 and len(ys) > 0:
                ys[len(ys) - 1] = tag_number(tags[index])
        try:
            var outline = clip_outline(
                layer,
                _point(tags, first, end, 10),
                _point(tags, first, end, 11),
                _point(tags, first, end, 12),
                _number(tags, first, end, 13, 0.0),
                _number(tags, first, end, 23, 0.0),
                _integer(tags, first, end, 280, 0) == 1,
                _integer(tags, first, end, 71, 1),
                xs,
                ys,
            )
            ref frame = outline.attachment.value()
            frame.record = name
            frame.flags = _integer(tags, first, end, 70, frame.flags)
            frame.brightness = _integer(tags, first, end, 281, 50)
            frame.contrast = _integer(tags, first, end, 282, 50)
            frame.fade = _integer(tags, first, end, 283, 0)
            frame.inverted = _integer(tags, first, end, 290, 0) != 0
            if name == "IMAGE":
                outline.text = _text(tags, first, end, 340, "").upper()
            entities.append(outline^)
        except:
            return False
    elif name == "TOLERANCE":
        var text = tolerance_text(_text(tags, first, end, 1, ""))
        if text == "":
            return False
        var angle = Angle64(0.0, RADIAN)
        if _find(tags, first, end, 11) >= 0:
            angle = Angle64(
                atan2(
                    _number(tags, first, end, 21, 0.0),
                    _number(tags, first, end, 11, 1.0),
                ),
                RADIAN,
            )
        entities.append(
            text_entity(
                layer,
                _point(tags, first, end, 10),
                annotation_size,
                angle,
                text,
            )
        )
    elif (
        name == "PDFUNDERLAY" or name == "DWFUNDERLAY" or name == "DGNUNDERLAY"
    ):
        var xs = List[Float64]()
        var ys = List[Float64]()
        for index in range(first, end):  # pragma: no branch
            if tags[index].code == 11:
                xs.append(tag_number(tags[index]))
                ys.append(0.0)
            elif tags[index].code == 21 and len(ys) > 0:
                ys[len(ys) - 1] = tag_number(tags[index])
        try:
            var mark = underlay_mark(
                layer,
                _point(tags, first, end, 10),
                v3(
                    _number(tags, first, end, 41, 1.0),
                    _number(tags, first, end, 42, 1.0),
                    _number(tags, first, end, 43, 1.0),
                ),
                Angle64(_number(tags, first, end, 50, 0.0), DEGREE64),
                _extrusion(tags, first, end),
                xs,
                ys,
            )
            ref frame = mark.attachment.value()
            frame.record = name
            frame.flags = _integer(tags, first, end, 280, frame.flags)
            frame.contrast = _integer(tags, first, end, 281, 100)
            frame.fade = _integer(tags, first, end, 282, 0)
            mark.page = _text(tags, first, end, 340, "").upper()
            entities.append(mark^)
        except:
            return False
    elif name == "HELIX":
        var split = end
        for index in range(first, end):  # pragma: no branch
            if tags[index].code == 100 and tags[index].value == "AcDbHelix":
                split = index
                break
        var kept = False
        if split < end and _find(tags, first, split, 10) >= 0:
            try:
                entities.append(_spline(tags, first, split, layer))
                kept = True
            except:
                kept = False
        if not kept:
            try:
                entities.append(
                    helix_polyline(
                        layer,
                        _point(tags, split, end, 10),
                        _point(tags, split, end, 11),
                        _point(tags, split, end, 12),
                        _number(tags, split, end, 40, 0.0),
                        _number(tags, split, end, 41, 0.0),
                        _number(tags, split, end, 42, 0.0),
                        _integer(tags, split, end, 290, 1) != 0,
                    )
                )
            except:
                return False
    elif name == "SHAPE":
        var name_text = _text(tags, first, end, 2, "")
        var size = _number(tags, first, end, 40, 1.0)
        if name_text == "" or not size > 0.0:
            return False
        var shape = text_entity(
            layer,
            _point(tags, first, end, 10),
            size,
            Angle64(_number(tags, first, end, 50, 0.0), DEGREE64),
            name_text,
        )
        shape.scale = v3(_number(tags, first, end, 41, 1.0), 1.0, 1.0)
        shape.oblique = Angle64(_number(tags, first, end, 51, 0.0), DEGREE64)
        shape.shape = True
        entities.append(shape^)
    elif name == "3DSOLID" or name == "REGION" or name == "BODY":
        var owner = model_handle(_text(tags, first, end, 5, ""))
        if owner in models and len(models[owner]) > 0:
            try:
                var wires = model_projection(
                    layer,
                    name,
                    _text(tags, first, end, 2, ""),
                    models[owner].copy(),
                )
                wires[0].handle = owner
                entities.extend(wires^)
                return True
            except:
                # An older record can also supply inline SAT text.
                pass
        var fields = List[DxfTag]()
        for index in range(first, end):  # pragma: no branch
            if tags[index].code == 1 or tags[index].code == 3:
                fields.append(tags[index].copy())
        try:
            var text = sat_lines(fields)
            var parts = sat_entities(layer, text)
            if fields[0].code == 1 and plain_sat(text) != text:
                for i in range(len(parts)):  # pragma: no branch
                    parts[i].modeler_edge = i + 1
                parts[0].handle = owner
                parts[0].modeler = ModelerStream(
                    name, "", List[UInt8](), len(parts), fields^
                )
            entities.extend(parts^)
            return True
        except:
            return False
    elif name == "SEQEND":
        if open >= 0 and len(entities[open].knots) > 0:
            # The polyline was a mesh of faces. Its faces take its place.
            var mesh = entities.pop()
            var corners = List[Int]()
            for index in range(len(mesh.knots)):  # pragma: no branch
                corners.append(Int(mesh.knots[index]))
            var faces = mesh_faces(mesh.layer, mesh.points, corners)
            for index in range(len(faces)):
                faces[index].color = mesh.color
                faces[index].rgb = mesh.rgb
                faces[index].color_name = mesh.color_name
                faces[index].transparency = mesh.transparency
                faces[index].line_type = mesh.line_type
                faces[index].line_scale = mesh.line_scale
                faces[index].line_weight = mesh.line_weight
            entities.extend(faces^)
        elif open >= 0:
            drop_zero_widths(entities[open])
            entities[open].radius = 0.0
            entities[open].wrap = 0.0
        open = -1
    else:
        return False
    return True


def _spline(
    tags: List[DxfTag], first: Int, end: Int, layer: LayerId
) raises -> Entity:
    """Return the spline of a `SPLINE` record."""
    var points = List[V3]()
    var knots = List[Float64]()
    var weights = List[Float64]()
    for index in range(first, end):  # pragma: no branch
        var code = tags[index].code
        if code == 40:
            knots.append(tag_number(tags[index]))
        elif code == 41:
            weights.append(tag_number(tags[index]))
        elif code == 10:
            points.append(v3(tag_number(tags[index]), 0.0, 0.0))
        elif (code == 20 or code == 30) and len(points) > 0:
            var last = len(points) - 1
            var value = tag_number(tags[index])
            if code == 20:
                points[last] = v3(points[last].x, value, points[last].z)
            else:
                points[last] = v3(points[last].x, points[last].y, value)
    var out = spline_entity(
        layer,
        _integer(tags, first, end, 71, 3),
        knots^,
        points^,
        weights^,
        _integer(tags, first, end, 70, 0) % 2 == 1,
    )
    apply_spline_tolerances(
        out,
        _number(tags, first, end, 42, 0.0000001),
        _number(tags, first, end, 43, 0.0000001),
        _number(tags, first, end, 44, 0.0000000001),
    )
    return out^


def _with(point: V3, code: Int, value: Float64) -> V3:
    """Return a point with one coordinate from a code that ends in 0 to 9.

    Codes from 10 to 19 give x, from 20 to 29 give y and from 30 give z.
    """
    if code < 20:
        return v3(value, point.y, point.z)
    if code < 30:
        return v3(point.x, value, point.z)
    return v3(point.x, point.y, value)


def _multileader_block(
    tags: List[DxfTag], first: Int, end: Int
) raises -> String:
    """Return the block handle of a `MULTILEADER`, or an empty text.

    Group 296 says that the content is a block. Group 341 of the content
    then names the block record.
    """
    var depth = 0
    var has_block = False
    for index in range(first, end):
        var code = tags[index].code
        if code == 300 and depth == 0:
            depth = 1
        elif code == 301 and depth == 1:
            break
        elif depth == 1:
            if code == 302:
                depth = 2
            elif code == 296:
                has_block = tag_integer(tags[index]) != 0
            elif code == 341 and has_block:
                return tags[index].value.upper()
        elif depth == 2 and code == 303:
            depth = 1
        elif depth == 2 and code == 304:
            depth = 3
        elif depth == 3 and code == 305:
            depth = 2
    return String("")


def _multileader(
    tags: List[DxfTag],
    first: Int,
    end: Int,
    layer: LayerId,
    block: BlockId,
    mut entities: List[Entity],
) raises -> Bool:
    """Append the parts of a `MULTILEADER`, and return whether one was kept.

    Each leader line becomes an open polyline. It ends at the point
    where its branch meets the content, and then at the end of the
    landing when the branch has one. The text becomes a text entity
    without its format codes. Content that is a block becomes an insert
    of that block. When the arrow size of group 140 is above zero, each
    line also keeps a closed triangle at its first vertex.
    """
    var kept = False
    # Zero outside the content, one in it, two in a branch and three in
    # a leader line.
    var depth = 0
    var text = String("")
    var at = v3(0.0, 0.0, 0.0)
    var height = 0.0
    var arrow = 0.0
    var rotation = 0.0
    var seen_height = False
    var seen_rotation = False
    var has_block = False
    var block_at = v3(0.0, 0.0, 0.0)
    var block_scale = v3(1.0, 1.0, 1.0)
    var block_turn = 0.0
    var has_last = False
    var has_landing = False
    var seen_landing = False
    var last = v3(0.0, 0.0, 0.0)
    var along = v3(0.0, 0.0, 0.0)
    var reach = 0.0
    var points = List[V3]()
    for index in range(first, end):
        var code = tags[index].code
        ref value = tags[index].value
        if code == 300 and depth == 0:
            depth = 1
        elif code == 301 and depth == 1:
            break
        elif depth == 1:
            if code == 302:
                depth = 2
                has_last = False
                has_landing = False
                seen_landing = False
                reach = 0.0
            elif code == 304:
                text = value
            elif code == 12 or code == 22 or code == 32:
                at = _with(at, code, tag_number(tags[index]))
            elif code == 41 and not seen_height:
                height = tag_number(tags[index])
                seen_height = True
            elif code == 140:
                arrow = tag_number(tags[index])
            elif code == 42 and not seen_rotation:
                rotation = tag_number(tags[index])
                seen_rotation = True
            elif code == 296:
                has_block = tag_integer(tags[index]) != 0
            elif code == 15 or code == 25 or code == 35:
                block_at = _with(block_at, code, tag_number(tags[index]))
            elif code == 16:
                var scale = tag_number(tags[index])
                block_scale = v3(scale, scale, scale)
            elif code == 26:
                block_scale = v3(
                    block_scale.x, tag_number(tags[index]), block_scale.z
                )
            elif code == 36:
                block_scale = v3(
                    block_scale.x, block_scale.y, tag_number(tags[index])
                )
            elif code == 46:
                block_turn = tag_number(tags[index])
        elif depth == 2:
            if code == 303:
                depth = 1
            elif code == 304:
                depth = 3
                points = List[V3]()
            elif code == 290:
                has_last = tag_integer(tags[index]) != 0
            elif code == 291:
                has_landing = tag_integer(tags[index]) != 0
            elif code == 10 or code == 20 or code == 30:
                last = _with(last, code, tag_number(tags[index]))
            elif (code == 11 or code == 21 or code == 31) and not seen_landing:
                along = _with(along, code, tag_number(tags[index]))
                seen_landing = code == 31
            elif code == 40:
                reach = tag_number(tags[index])
        elif depth == 3:
            if code == 10:
                points.append(v3(tag_number(tags[index]), 0.0, 0.0))
            elif (code == 20 or code == 30) and len(points) > 0:
                var end_at = len(points) - 1
                points[end_at] = _with(
                    points[end_at], code, tag_number(tags[index])
                )
            elif code == 305:
                depth = 2
                if has_last:
                    points.append(last)
                    if has_landing:
                        points.append(
                            v3(
                                last.x + along.x * reach,
                                last.y + along.y * reach,
                                last.z + along.z * reach,
                            )
                        )
                if len(points) >= 2:
                    var tip = points[0]
                    var toward = points[1]
                    var bulges = List[Float64](length=len(points), fill=0.0)
                    entities.append(
                        polyline_entity(layer, points.copy(), bulges^, False)
                    )
                    if arrow > 0.0 and length(toward - tip) > 0.0:
                        entities.append(leader_arrow(layer, tip, toward, arrow))
                    kept = True
    if text != "" and height > 0.0:
        var content = text_entity(
            layer, at, height, Angle64(rotation, RADIAN), plain_text(text)
        )
        content.anchor = TOP_LEFT_ANCHOR
        entities.append(content^)
        kept = True
    if (
        has_block
        and block.is_valid()
        and block_scale.x != 0.0
        and block_scale.y != 0.0
        and block_scale.z != 0.0
    ):
        entities.append(
            insert_entity(
                layer,
                block,
                block_at,
                block_scale,
                Angle64(block_turn, RADIAN),
            )
        )
        kept = True
    return kept


def _placed_mark(
    base: V3,
    insert: Entity,
    mark: _Mark,
    text: String,
) -> Attribute:
    """Return an attribute of an insert from a definition of its block."""
    var angle = insert.start.to(RADIAN)
    var c = cos(angle)
    var s = sin(angle)
    var x = (mark.at.x - base.x) * insert.scale.x
    var y = (mark.at.y - base.y) * insert.scale.y
    var at = v3(
        insert.points[0].x + x * c - y * s,
        insert.points[0].y + x * s + y * c,
        insert.points[0].z + (mark.at.z - base.z) * insert.scale.z,
    )
    var height = mark.height * abs(insert.scale.x)
    if not height > 0.0:
        height = 1.0
    return Attribute(
        mark.tag,
        text,
        at,
        height,
        Angle64(mark.rotation + angle, RADIAN),
        mark.invisible,
    )


def _keep_multileader_labels(
    tags: List[DxfTag],
    first: Int,
    end: Int,
    mut drawing: Drawing,
    paper: Bool,
    owner: Int,
    marks: Dict[String, _Mark],
) raises:
    """Put the block attributes of a `MULTILEADER` on its insert.

    After the content, group 330 names an attribute definition and group
    302 gives the text. Group 177 is the one-based index of that
    definition when the handle is missing. `paper` selects the paper
    space. `owner` is the block that holds the multileader, or -1 for
    the model space.
    """
    var last: Int
    if paper:
        last = len(drawing.paper) - 1
    elif owner >= 0:
        last = len(drawing.blocks[owner].entities) - 1
    else:
        last = len(drawing.entities) - 1
    if last < 0:
        return
    var kind: EntityKind
    var block: BlockId
    if paper:
        kind = drawing.paper[last].kind
        block = drawing.paper[last].block
    elif owner >= 0:
        kind = drawing.blocks[owner].entities[last].kind
        block = drawing.blocks[owner].entities[last].block
    else:
        kind = drawing.entities[last].kind
        block = drawing.entities[last].block
    if kind != INSERT_ENTITY or not block.is_valid():
        return
    var base = drawing.blocks[block.value].base
    var after = False
    var handle = String("")
    var index = 0
    var seen = Dict[String, Bool]()
    var added = List[Attribute]()
    for at in range(first, end):
        var code = tags[at].code
        if code == 301:
            after = True
        elif after and code == 330:
            handle = tags[at].value.upper()
        elif after and code == 177:
            index = tag_integer(tags[at])
        elif after and code == 302:
            var text = tags[at].value
            var mark = _Mark(
                String(""), String(""), v3(0.0, 0.0, 0.0), 1.0, 0.0, -1
            )
            var found = False
            if handle != "" and handle in marks:
                mark = marks[handle].copy()
                found = True
            elif index > 0 and index <= len(
                drawing.blocks[block.value].definitions
            ):
                ref definition = drawing.blocks[block.value].definitions[
                    index - 1
                ]
                mark = _Mark(
                    definition.tag,
                    definition.value,
                    v3(0.0, 0.0, 0.0),
                    1.0,
                    0.0,
                    block.value,
                    definition.invisible,
                )
                found = True
            if found:
                if text == "":
                    text = mark.value
                var insert = drawing.paper[last].copy() if paper else (
                    drawing.blocks[owner].entities[last].copy() if owner
                    >= 0 else drawing.entities[last].copy()
                )
                added.append(_placed_mark(base, insert, mark, plain_text(text)))
                seen[mark.tag.upper()] = True
            handle = String("")
            index = 0
    for key in range(len(drawing.blocks[block.value].definitions)):
        ref definition = drawing.blocks[block.value].definitions[key]
        if definition.tag.upper() in seen:
            continue
        var mark = _Mark(
            definition.tag,
            definition.value,
            v3(0.0, 0.0, 0.0),
            1.0,
            0.0,
            block.value,
            definition.invisible,
        )
        for pair in marks.items():
            if (
                pair.value.block == block.value
                and pair.value.tag.upper() == definition.tag.upper()
            ):
                mark = pair.value.copy()
                break
        var insert = drawing.paper[last].copy() if paper else (
            drawing.blocks[owner].entities[last].copy() if owner
            >= 0 else drawing.entities[last].copy()
        )
        added.append(_placed_mark(base, insert, mark, definition.value))
    for index_at in range(len(added)):
        if paper:
            drawing.paper[last].attributes.append(added[index_at].copy())
        elif owner >= 0:
            drawing.blocks[owner].entities[last].attributes.append(
                added[index_at].copy()
            )
        else:
            drawing.entities[last].attributes.append(added[index_at].copy())


def _seek(tags: List[DxfTag], first: Int, end: Int, code: Int) raises -> Int:
    """Return where a code of a `HATCH` record is, at `first` or after it."""
    var index = _find(tags, first, end, code)
    if index < 0:
        raise Error(
            String(
                "Line ", tags[end - 1].line, ": a HATCH ends before its loops"
            )
        )
    return index


def _pair(
    tags: List[DxfTag], mut index: Int, end: Int, code: Int, z: Float64
) raises -> V3:
    """Return the next point of a `HATCH` record whose x has a code."""
    index = _seek(tags, index, end, code)
    if index + 1 >= end or tags[index + 1].code != code + 10:
        raise Error(
            String("Line ", tags[index].line, ": a HATCH point has no y value")
        )
    index += 2
    return v3(tag_number(tags[index - 2]), tag_number(tags[index - 1]), z)


def _hatch(
    tags: List[DxfTag],
    first: Int,
    end: Int,
    layer: LayerId,
    mut entities: List[Entity],
) raises -> Bool:
    """Append the hatch of a `HATCH` record, and return whether it was kept.

    A loop with fewer than two vertices is not kept. A hatch with no
    loop is not kept.
    """
    var at = _find(tags, first, end, 91)
    if at < 0:
        return False
    var z = _number(tags, first, at, 30, 0.0)
    var points = List[V3]()
    var bulges = List[Float64]()
    var loops = List[Int]()
    var index = at + 1
    for _ in range(tag_integer(tags[at])):
        index = _seek(tags, index, end, 92)
        var flags = tag_integer(tags[index])
        index = _seek(tags, index, end, 93)
        var size = tag_integer(tags[index])
        index += 1
        var before = len(points)
        for _ in range(size):
            if flags & 2 != 0:
                points.append(_pair(tags, index, end, 10, z))
                bulges.append(0.0)
                if index < end and tags[index].code == 42:
                    bulges[len(bulges) - 1] = tag_number(tags[index])
                    index += 1
                continue
            index = _seek(tags, index, end, 72) + 1
            var kind = tag_integer(tags[index - 1])
            if kind == 1:
                points.append(_pair(tags, index, end, 10, z))
                bulges.append(0.0)
                _ = _pair(tags, index, end, 11, z)
            elif kind == 2 or kind == 3:
                var center = _pair(tags, index, end, 10, z)
                var major = v3(0.0, 0.0, 0.0)
                if kind == 3:
                    major = _pair(tags, index, end, 11, z)
                var stop = index + 4 if index + 4 < end else end
                var size_or_ratio = _number(tags, index, stop, 40, 1.0)
                var start = Angle64(
                    _number(tags, index, stop, 50, 0.0), DEGREE64
                )
                var finish = Angle64(
                    _number(tags, index, stop, 51, 360.0), DEGREE64
                )
                var ccw = _integer(tags, index, stop, 73, 1) != 0
                index = stop
                if kind == 2:
                    loop_arc(
                        points,
                        bulges,
                        center,
                        size_or_ratio,
                        start,
                        finish,
                        ccw,
                    )
                elif size_or_ratio > 0.0:
                    loop_ellipse(
                        points,
                        bulges,
                        center,
                        major,
                        size_or_ratio,
                        polar_parameter(start, size_or_ratio),
                        polar_parameter(finish, size_or_ratio),
                        ccw,
                    )
            elif kind == 4:
                var stop = index + 5 if index + 5 < end else end
                var degree = _integer(tags, index, stop, 94, 3)
                var knot_count = _integer(tags, index, stop, 95, 0)
                var control_count = _integer(tags, index, stop, 96, 0)
                index = stop
                var knots = List[Float64]()
                var controls = List[V3]()
                var weights = List[Float64]()
                for _ in range(knot_count):
                    index = _seek(tags, index, end, 40) + 1
                    knots.append(tag_number(tags[index - 1]))
                for _ in range(control_count):
                    controls.append(_pair(tags, index, end, 10, z))
                    if index < end and tags[index].code == 42:
                        weights.append(tag_number(tags[index]))
                        index += 1
                # A code 97 here is the fit count when fit points or the
                # count of source objects come after it.
                var fits = 0
                if (
                    index + 1 < end
                    and tags[index].code == 97
                    and (
                        tags[index + 1].code == 11 or tags[index + 1].code == 97
                    )
                ):
                    fits = tag_integer(tags[index])
                    index += 1
                for _ in range(fits):
                    var fit = _pair(tags, index, end, 11, z)
                    if control_count == 0:
                        points.append(fit)
                        bulges.append(0.0)
                if control_count > 0:
                    loop_curve(points, bulges, degree, knots, controls, weights)
            else:
                raise Error(
                    String(
                        "Line ",
                        tags[index - 1].line,
                        ": a HATCH edge has a type that is not known",
                    )
                )
        if len(points) - before >= 2:
            loops.append(len(points) - before)
        else:
            while len(points) > before:
                _ = points.pop()
                _ = bulges.pop()
    if len(loops) == 0:
        return False
    var hatch = hatch_entity(
        layer,
        _text(tags, first, at, 2, ""),
        _integer(tags, first, at, 70, 0) == 1,
        points^,
        bulges^,
        loops^,
    )
    # The lines of the pattern come after the loops. An angle starts each.
    var lines = _find(tags, index, end, 78)
    if lines >= 0:
        for tag in range(lines + 1, end):
            var code = tags[tag].code
            # The seed points come after the lines.
            if code == 98:
                break
            if code == 53:
                hatch.pattern.append(
                    PatternLine(
                        Angle64(tag_number(tags[tag]), DEGREE64),
                        v3(0.0, 0.0, 0.0),
                        v3(0.0, 0.0, 0.0),
                        List[Float64](),
                    )
                )
            if len(hatch.pattern) == 0:
                continue
            ref line = hatch.pattern[len(hatch.pattern) - 1]
            if code == 43:
                line.base = v3(tag_number(tags[tag]), line.base.y, 0.0)
            elif code == 44:
                line.base = v3(line.base.x, tag_number(tags[tag]), 0.0)
            elif code == 45:
                line.step = v3(tag_number(tags[tag]), line.step.y, 0.0)
            elif code == 46:
                line.step = v3(line.step.x, tag_number(tags[tag]), 0.0)
            elif code == 49:
                line.dashes.append(tag_number(tags[tag]))
    var seeds = _find(tags, first, end, 98)
    if seeds >= 0:
        var left = tag_integer(tags[seeds])
        var x = 0.0
        var seen_x = False
        for tag in range(seeds + 1, end):
            if left <= 0:
                break
            if tags[tag].code == 10:
                x = tag_number(tags[tag])
                seen_x = True
            elif tags[tag].code == 20 and seen_x:
                hatch.seeds.append(v3(x, tag_number(tags[tag]), z))
                seen_x = False
                left -= 1
    if _integer(tags, first, end, 450, 0) == 1:
        hatch.gradient = True
        hatch.gradient_name = _text(tags, first, end, 470, "LINEAR")
        hatch.gradient_angle = _number(tags, first, end, 460, 0.0)
        hatch.gradient_shift = _number(tags, first, end, 461, 0.0)
        hatch.gradient_tint = _number(tags, first, end, 462, 0.0)
        hatch.gradient_single = _integer(tags, first, end, 452, 0) == 1
        for tag in range(first, end):  # pragma: no branch
            if tags[tag].code == 63:
                hatch.gradient_aci.append(tag_integer(tags[tag]))
                hatch.gradient_rgb.append(-1)
            elif tags[tag].code == 421 and len(hatch.gradient_rgb) > 0:
                hatch.gradient_rgb[len(hatch.gradient_rgb) - 1] = tag_integer(
                    tags[tag]
                )
    hatch.hatch_style = _integer(tags, first, end, 75, 0)
    entities.append(hatch^)
    return True


def _viewport(
    tags: List[DxfTag],
    first: Int,
    end: Int,
    handles: Dict[String, LayerId],
) raises -> Viewport:
    """Return the window of a `VIEWPORT` record."""
    var out = Viewport(
        _point(tags, first, end, 10),
        _number(tags, first, end, 40, 0.0),
        _number(tags, first, end, 41, 0.0),
    )
    out.middle = v3(
        _number(tags, first, end, 12, 0.0),
        _number(tags, first, end, 22, 0.0),
        0.0,
    )
    if _find(tags, first, end, 16) >= 0:
        out.direction = _point(tags, first, end, 16)
    out.target = _point(tags, first, end, 17)
    out.view_height = _number(tags, first, end, 45, out.height)
    out.twist = Angle64(_number(tags, first, end, 51, 0.0), DEGREE64)
    out.whole = _integer(tags, first, end, 69, 2) == 1
    for index in range(first, end):  # pragma: no branch
        if tags[index].code == 331:
            var handle = tags[index].value.upper()
            if handle in handles:
                out.frozen.append(handles[handle])
    out.clip_handle = _text(tags, first, end, 340, "").upper()
    return out^


def _marks_name_style(drawing: Drawing) -> Bool:
    """Return whether a line type mark names a text style."""
    for kind in range(len(drawing.line_types)):  # pragma: no branch
        for index in range(len(drawing.line_types[kind].marks)):
            if drawing.line_types[kind].marks[index].style != "":
                return True
    return False


def _hex(value: Int) -> String:
    """Return a handle as DXF hexadecimal text."""
    if value <= 0:
        return String("0")
    comptime DIGITS = "0123456789ABCDEF"
    var out = String("")
    var rest = value
    while rest > 0:
        var digit = String(DIGITS[byte=rest % 16])
        var next = digit + out
        out = next^
        rest //= 16
    return out^


def _entity_start(
    mut out: String,
    name: String,
    handle: Int,
    owner: Int,
    layer: String,
    paper: Bool = False,
):
    """Start a graphical record with its identity and common subclass."""
    put_tag(out, 0, name)
    put_tag(out, 5, _hex(handle))
    put_tag(out, 330, _hex(owner))
    put_tag(out, 100, "AcDbEntity")
    put_tag(out, 8, layer)
    if paper:
        put_tag(out, 67, "1")


def _put_views(
    mut out: String,
    views: List[Viewport],
    owner: Int,
    layers: List[Int],
    mut references: ReferenceObjects,
):
    """Assign each clip its own handle, even across layouts."""
    var clips = List[Int](length=len(views), fill=0)
    for i in range(len(views)):
        if len(views[i].clip) >= 3:
            clips[i] = references.allocate()
            _put_clip(out, views[i], clips[i], owner)
    for i in range(len(views)):
        _entity_start(out, "VIEWPORT", references.allocate(), owner, "0", True)
        _put_viewport(out, views[i], i, layers, clips[i])


def _put_viewport(
    mut out: String,
    viewport: Viewport,
    number: Int,
    layers: List[Int],
    clip: Int,
):
    """Append the record of one window of a sheet."""
    put_tag(out, 100, "AcDbViewport")
    _put_point(out, 10, viewport.center)
    put_number(out, 40, viewport.width)
    put_number(out, 41, viewport.height)
    var id = 1 if viewport.whole else number + 2
    put_tag(out, 68, String(id))
    put_tag(out, 69, String(id))
    put_number(out, 12, viewport.middle.x)
    put_number(out, 22, viewport.middle.y)
    _put_point(out, 16, viewport.direction)
    _put_point(out, 17, viewport.target)
    put_number(out, 45, viewport.view_height)
    put_number(out, 51, viewport.twist.to(DEGREE64))
    for index in range(len(viewport.frozen)):
        put_tag(out, 331, _hex(layers[viewport.frozen[index].value]))
    if clip != 0:
        put_tag(out, 340, _hex(clip))


def _copy_points(points: List[V3]) -> List[V3]:
    """Return a copy of a point list."""
    var out = List[V3]()
    for index in range(len(points)):
        out.append(points[index])
    return out^


def _resolve_view(
    mut viewport: Viewport, shapes: Dict[String, List[V3]]
) raises:
    """Copy the clip of a viewport from the entity that its handle names."""
    if viewport.clip_handle != "" and viewport.clip_handle in shapes:
        viewport.clip = _copy_points(shapes[viewport.clip_handle])


def _resolve_clips(mut drawing: Drawing, shapes: Dict[String, List[V3]]) raises:
    """Resolve the clip of each viewport of the drawing."""
    for index in range(len(drawing.viewports)):
        _resolve_view(drawing.viewports[index], shapes)
    for block in range(len(drawing.blocks)):
        for index in range(len(drawing.blocks[block].viewports)):
            _resolve_view(drawing.blocks[block].viewports[index], shapes)


def apply_text_size(mut drawing: Drawing):
    """Give the default text height to a text that has none.

    Args:
        drawing: The drawing. A text whose height is not above zero
            takes `Drawing.text_size` when that size is above zero.
    """
    if not drawing.text_size > 0.0:
        return
    for index in range(len(drawing.entities)):
        if (
            drawing.entities[index].kind == TEXT_ENTITY
            and not drawing.entities[index].radius > 0.0
        ):
            drawing.entities[index].radius = drawing.text_size
    for index in range(len(drawing.paper)):
        if (
            drawing.paper[index].kind == TEXT_ENTITY
            and not drawing.paper[index].radius > 0.0
        ):
            drawing.paper[index].radius = drawing.text_size
    for block in range(len(drawing.blocks)):
        for index in range(len(drawing.blocks[block].entities)):
            if (
                drawing.blocks[block].entities[index].kind == TEXT_ENTITY
                and not drawing.blocks[block].entities[index].radius > 0.0
            ):
                drawing.blocks[block].entities[index].radius = drawing.text_size


def _apply_text_size(mut drawing: Drawing):
    """Give the default text height to a text that has none."""
    apply_text_size(drawing)


def _put_clip(mut out: String, viewport: Viewport, handle: Int, owner: Int):
    """Append the polyline of a viewport clip."""
    _entity_start(out, "LWPOLYLINE", handle, owner, "0", True)
    put_tag(out, 100, "AcDbPolyline")
    put_tag(out, 90, String(len(viewport.clip)))
    put_tag(out, 70, "1")
    for index in range(len(viewport.clip)):  # pragma: no branch
        put_number(out, 10, viewport.clip[index].x)
        put_number(out, 20, viewport.clip[index].y)


def _image_path(mut entity: Entity, imagedefs: Dict[String, String]) raises:
    """Replace an image handle with the file path of its definition."""
    if entity.kind != POLYLINE_ENTITY or entity.text == "":
        return
    if entity.text in imagedefs:
        entity.text = imagedefs[entity.text]
    else:
        entity.text = String("")


def _underlay_page(
    mut entity: Entity,
    paths: Dict[String, String],
    pages: Dict[String, String],
) raises:
    """Replace an underlay handle with the path and the page of its definition.
    """
    if entity.page == "":
        return
    if entity.page in paths:
        entity.text = paths[entity.page]
        entity.page = pages[entity.page]
    else:
        entity.page = String("")


def _resolve_underlays(
    mut drawing: Drawing,
    paths: Dict[String, String],
    pages: Dict[String, String],
) raises:
    """Put the file path and the page on each underlay of a drawing."""
    for index in range(len(drawing.entities)):
        _underlay_page(drawing.entities[index], paths, pages)
    for index in range(len(drawing.paper)):
        _underlay_page(drawing.paper[index], paths, pages)
    for block in range(len(drawing.blocks)):
        for index in range(len(drawing.blocks[block].entities)):
            _underlay_page(drawing.blocks[block].entities[index], paths, pages)


def _resolve_images(
    mut drawing: Drawing, imagedefs: Dict[String, String]
) raises:
    """Put the file path on each image of a drawing."""
    for index in range(len(drawing.entities)):
        _image_path(drawing.entities[index], imagedefs)
    for index in range(len(drawing.paper)):
        _image_path(drawing.paper[index], imagedefs)
    for block in range(len(drawing.blocks)):
        for index in range(len(drawing.blocks[block].entities)):
            _image_path(drawing.blocks[block].entities[index], imagedefs)


def parse_dxf(text: String) raises -> Drawing:
    """Return the drawing of DXF text.

    Args:
        text: The text of the file.

    Returns:
        The drawing.

    Raises:
        Error: If a tag cannot be read, a number is missing its digits, a
            radius or a text height is not above zero, an insert scale is
            zero, a `VERTEX` has no `POLYLINE`, an `ATTRIB` has no `INSERT`, an entity of the `BLOCKS`
            section is outside a block, or the text has no `EOF` record.
    """
    return _parse_tags(dxf_tags(text))


def parse_dxf_bytes(data: List[UInt8]) raises -> Drawing:
    """Return the drawing of DXF bytes, in text form or in binary form.

    Args:
        data: The bytes of the file.

    Returns:
        The drawing.

    Raises:
        Error: If the bytes are not a drawing that `parse_dxf` or
            `binary_dxf_tags` can read.
    """
    if is_binary_dxf(data):
        return _parse_tags(binary_dxf_tags(data))
    return parse_dxf(String(from_utf8_lossy=Span(data)))


def _parse_tags(tags: List[DxfTag]) raises -> Drawing:
    """Return the drawing of DXF tags."""
    var n = len(tags)
    var models = model_streams(tags)
    var drawing = Drawing()
    drawing.catalog = composite_catalog(tags)
    var section = String("")
    var table = String("")
    var current = -1
    var open = -1
    var on_paper = False
    var handles = Dict[String, LayerId]()
    var shapes = Dict[String, List[V3]]()
    var dim_txt = 1.0
    var dim_scale = 1.0
    var block_records = Dict[String, String]()
    var marks = Dict[String, _Mark]()
    var imagedefs = Dict[String, String]()
    var underlay_paths = Dict[String, String]()
    var underlay_pages = Dict[String, String]()
    var style_handles = Dict[String, String]()
    var k = 0
    while k < n and tags[k].code != 0:
        k += 1
    while k < n:
        var end = k + 1
        while end < n and tags[end].code != 0:
            end += 1
        var first = k + 1
        var name = tags[k].value.upper()
        var line = tags[k].line
        k = end
        if name == "EOF":
            _resolve_mark_styles(drawing, style_handles)
            if len(drawing.entities) > 0:
                var last = len(drawing.entities) - 1
                if drawing.entities[last].kind == POLYLINE_ENTITY:
                    drop_zero_widths(drawing.entities[last])
                    drawing.entities[last].radius = 0.0
                    drawing.entities[last].wrap = 0.0
            _resolve_clips(drawing, shapes)
            _resolve_images(drawing, imagedefs)
            _resolve_underlays(drawing, underlay_paths, underlay_pages)
            _apply_text_size(drawing)
            return drawing^
        if name == "SECTION":
            section = _text(tags, first, end, 2, "").upper()
            for index in range(first, end - 1):
                if (
                    section == "HEADER"
                    and tags[index].code == 9
                    and tags[index].value.upper() == "$INSUNITS"
                ):
                    drawing.unit = unit_from_code(tag_integer(tags[index + 1]))
                elif (
                    section == "HEADER"
                    and tags[index].code == 9
                    and tags[index].value.upper() == "$LTSCALE"
                ):
                    var scale = tag_number(tags[index + 1])
                    if scale > 0.0:
                        drawing.line_scale = scale
                elif (
                    section == "HEADER"
                    and tags[index].code == 9
                    and tags[index].value.upper() == "$CELTSCALE"
                ):
                    var scale = tag_number(tags[index + 1])
                    if scale > 0.0:
                        drawing.entity_line_scale = scale
                elif (
                    section == "HEADER"
                    and tags[index].code == 9
                    and tags[index].value.upper() == "$DIMTXT"
                ):
                    var height = tag_number(tags[index + 1])
                    if height > 0.0:
                        dim_txt = height
                elif (
                    section == "HEADER"
                    and tags[index].code == 9
                    and tags[index].value.upper() == "$DIMSCALE"
                ):
                    var scale = tag_number(tags[index + 1])
                    if scale > 0.0:
                        dim_scale = scale
                elif (
                    section == "HEADER"
                    and tags[index].code == 9
                    and tags[index].value.upper() == "$LWDEFAULT"
                ):
                    var weight = tag_integer(tags[index + 1])
                    if valid_lineweight(weight) and weight >= 0:
                        drawing.line_weight = weight
                elif (
                    section == "HEADER"
                    and tags[index].code == 9
                    and tags[index].value.upper() == "$FILLMODE"
                ):
                    drawing.fill_mode = tag_integer(tags[index + 1]) != 0
                elif (
                    section == "HEADER"
                    and tags[index].code == 9
                    and tags[index].value.upper() == "$TEXTSIZE"
                ):
                    var size = tag_number(tags[index + 1])
                    if size > 0.0:
                        drawing.text_size = size
                elif (
                    section == "HEADER"
                    and tags[index].code == 9
                    and tags[index].value.upper() == "$PDMODE"
                ):
                    drawing.point_mode = tag_integer(tags[index + 1])
                elif (
                    section == "HEADER"
                    and tags[index].code == 9
                    and tags[index].value.upper() == "$PDSIZE"
                ):
                    drawing.point_size = tag_number(tags[index + 1])
                elif (
                    section == "HEADER"
                    and tags[index].code == 9
                    and tags[index].value.upper() == "$ATTMODE"
                ):
                    var mode = tag_integer(tags[index + 1])
                    if mode >= 0 and mode <= 2:
                        drawing.att_mode = mode
                elif (
                    section == "HEADER"
                    and tags[index].code == 9
                    and tags[index].value.upper() == "$QTEXTMODE"
                ):
                    drawing.qtext_mode = tag_integer(tags[index + 1]) != 0
                elif (
                    section == "HEADER"
                    and tags[index].code == 9
                    and tags[index].value.upper() == "$MIRRTEXT"
                ):
                    drawing.mirr_text = tag_integer(tags[index + 1]) != 0
                elif (
                    section == "HEADER"
                    and tags[index].code == 9
                    and tags[index].value.upper() == "$SPLFRAME"
                ):
                    drawing.spl_frame = tag_integer(tags[index + 1]) != 0
                elif (
                    section == "HEADER"
                    and tags[index].code == 9
                    and tags[index].value.upper() == "$PLINEGEN"
                ):
                    drawing.pline_gen = tag_integer(tags[index + 1]) != 0
        elif name == "ENDSEC":
            section = String("")
        elif section == "TABLES":
            if name == "TABLE":
                table = _text(tags, first, end, 2, "").upper()
            elif name == "ENDTAB":
                table = String("")
            elif name == "LTYPE" and table == "LTYPE":
                var id = drawing.line_type(_text(tags, first, end, 2, ""))
                # The first three have a fixed meaning.
                if id.value > SOLID_LINE.value:
                    var pattern = List[Float64]()
                    for index in range(first, end):
                        if tags[index].code == 49:
                            pattern.append(tag_number(tags[index]))
                    drawing.line_types[id.value].pattern = pattern^
                    drawing.line_types[id.value].marks = _line_marks(
                        tags, first, end
                    )
            elif name == "BLOCK_RECORD" and table == "BLOCK_RECORD":
                var handle = _text(tags, first, end, 5, "").upper()
                var block_name = _text(tags, first, end, 2, "")
                if handle != "" and block_name != "":
                    block_records[handle] = block_name
            elif name == "STYLE" and table == "STYLE":
                var flags = _integer(tags, first, end, 70, 0)
                var style_handle = _text(tags, first, end, 5, "").upper()
                var style_name = _text(tags, first, end, 2, "")
                if style_handle != "":
                    style_handles[style_handle] = style_name
                # A style whose first bit is set names a shape file.
                if flags & 1 == 0:
                    var id = drawing.style(
                        _text(tags, first, end, 2, "Standard")
                    )
                    var width = _number(tags, first, end, 41, 1.0)
                    if width > 0.0:
                        drawing.styles[id.value].width = width
                    drawing.styles[id.value].oblique = Angle64(
                        _number(tags, first, end, 50, 0.0), DEGREE64
                    )
                    drawing.styles[id.value].font = _text(
                        tags, first, end, 3, ""
                    )
            elif name == "DIMSTYLE" and table == "DIMSTYLE":
                var style_name = _text(tags, first, end, 2, "")
                if style_name != "":
                    drawing.dimension_styles[
                        style_name.upper()
                    ] = DimensionStyle(
                        style_name,
                        _number(tags, first, end, 140, dim_txt),
                        _number(tags, first, end, 40, dim_scale),
                        _number(tags, first, end, 41, 0.0),
                    )
            elif name == "LAYER" and table == "LAYER":
                var id = drawing.layer(_text(tags, first, end, 2, "0"))
                var handle = _text(tags, first, end, 5, "")
                if handle != "":
                    handles[handle.upper()] = id
                # A color below zero is the color of a layer that is off.
                var color = _integer(tags, first, end, 62, 7)
                drawing.layers[id.value].color = abs(color)
                drawing.layers[id.value].rgb = _true_color(tags, first, end)
                drawing.layers[id.value].color_name = _text(
                    tags, first, end, 430, ""
                )
                drawing.layers[id.value].off = color < 0
                drawing.layers[id.value].frozen = (
                    _integer(tags, first, end, 70, 0) & 1 == 1
                )
                var line_type = drawing.line_type(
                    _text(tags, first, end, 6, "Continuous")
                )
                drawing.layers[id.value].line_type = line_type
                var weight = _integer(tags, first, end, 370, DEFAULT_WEIGHT)
                drawing.layers[
                    id.value
                ].line_weight = weight if valid_lineweight(
                    weight
                ) else DEFAULT_WEIGHT
        elif section == "BLOCKS" and name == "BLOCK":
            current = drawing.block(_text(tags, first, end, 2, "")).value
            drawing.blocks[current].base = _point(tags, first, end, 10)
            open = -1
        elif section == "BLOCKS" and name == "ENDBLK":
            if current >= 0 and len(drawing.blocks[current].entities) > 0:
                var last = len(drawing.blocks[current].entities) - 1
                if (
                    drawing.blocks[current].entities[last].kind
                    == POLYLINE_ENTITY
                ):
                    drop_zero_widths(drawing.blocks[current].entities[last])
                    drawing.blocks[current].entities[last].radius = 0.0
                    drawing.blocks[current].entities[last].wrap = 0.0
            current = -1
        elif section == "BLOCKS" and name == "ATTDEF" and current >= 0:
            var tag = _text(tags, first, end, 2, "")
            var value = _attribute_text(tags, first, end)
            drawing.blocks[current].definitions.append(
                AttributeDefinition(
                    tag,
                    value,
                    _text(tags, first, end, 3, ""),
                    _integer(tags, first, end, 70, 0) // 2 % 2 == 1,
                    _integer(tags, first, end, 70, 0) % 2 == 1,
                )
            )
            var handle = _text(tags, first, end, 5, "").upper()
            if handle != "":
                marks[handle] = _Mark(
                    tag,
                    value,
                    _point(tags, first, end, 10),
                    _number(tags, first, end, 40, 1.0),
                    Angle64(_number(tags, first, end, 50, 0.0), DEGREE64).to(
                        RADIAN
                    ),
                    current,
                    _integer(tags, first, end, 70, 0) % 2 == 1,
                )
            open = -1
        elif name == "VIEWPORT" and (
            section == "ENTITIES" or (section == "BLOCKS" and current >= 0)
        ):
            open = -1
            var viewport = _viewport(tags, first, end, handles)
            if section == "ENTITIES":
                drawing.viewports.append(viewport^)
            else:
                drawing.blocks[current].viewports.append(viewport^)
        elif section == "OBJECTS" and name == "LAYOUT":
            # The first 330 is the dictionary and the first 1 can be a
            # plot setup. Only the AcDbLayout fields describe the tab.
            for i in range(first, end):  # pragma: no branch
                if tags[i].code == 100 and tags[i].value == "AcDbLayout":
                    var owner = _text(tags, i + 1, end, 330, "").upper()
                    var title = _text(tags, i + 1, end, 1, "")
                    if owner in block_records and title != "":
                        var block_name = block_records[owner].upper()
                        drawing.layouts[block_name] = LayoutInfo(
                            title,
                            _integer(tags, i + 1, end, 71, 0),
                            _integer(tags, i + 1, end, 70, 1),
                        )
                    break
        elif section == "OBJECTS" and name == "IMAGEDEF":
            var handle = _text(tags, first, end, 5, "").upper()
            if handle != "":
                imagedefs[handle] = _text(tags, first, end, 1, "")
        elif section == "OBJECTS" and (
            name == "PDFDEFINITION"
            or name == "DWFDEFINITION"
            or name == "DGNDEFINITION"
        ):
            var handle = _text(tags, first, end, 5, "").upper()
            if handle != "":
                underlay_paths[handle] = _text(tags, first, end, 1, "")
                underlay_pages[handle] = _text(tags, first, end, 2, "")
        elif section == "BLOCKS" or section == "ENTITIES":
            var layer = drawing.layer(_text(tags, first, end, 8, "0"))
            var block = BlockId(-1)
            if name == "INSERT":
                block = drawing.block(_text(tags, first, end, 2, ""))
            elif (name == "DIMENSION" or name == "ACAD_TABLE") and _find(
                tags, first, end, 2
            ) >= 0:
                block = drawing.block(_text(tags, first, end, 2, ""))
            elif name == "MULTILEADER":
                var handle = _multileader_block(tags, first, end)
                if handle != "" and handle in block_records:
                    block = drawing.block(block_records[handle])
            var line_type = drawing.line_type(
                _text(tags, first, end, 6, "ByLayer")
            )
            var line_scale = _number(tags, first, end, 48, 1.0)
            if not line_scale > 0.0:
                line_scale = 1.0
            var style = drawing.style(_text(tags, first, end, 7, "Standard"))
            var style_width = drawing.styles[style.value].width
            var style_oblique = drawing.styles[style.value].oblique
            var annotation_size = 0.0
            if name == "LEADER":
                var key = _text(tags, first, end, 3, "Standard").upper()
                if key in drawing.dimension_styles:
                    annotation_size = drawing.dimension_styles[
                        key
                    ].arrow_length()
                if not annotation_size > 0.0:
                    annotation_size = _number(tags, first, end, 40, 0.0)
            if name == "TOLERANCE":
                var dim_name = _text(tags, first, end, 3, "Standard")
                var txt = dim_txt
                var scale = dim_scale
                if dim_name.upper() in drawing.dimension_styles:
                    ref settings = drawing.dimension_styles[dim_name.upper()]
                    txt = settings.height
                    scale = settings.scale
                if not scale > 0.0:
                    scale = 1.0
                annotation_size = txt * scale
                if not annotation_size > 0.0:
                    annotation_size = 1.0
            var kept: Bool
            # The records after a polyline or an insert go with it.
            if name != "VERTEX" and name != "ATTRIB" and name != "SEQEND":
                on_paper = _integer(tags, first, end, 67, 0) == 1
            if section == "ENTITIES" and on_paper:
                kept = _read_entity(
                    tags,
                    first,
                    end,
                    name,
                    layer,
                    block,
                    drawing.paper,
                    open,
                    line_type,
                    line_scale,
                    style,
                    style_width,
                    style_oblique,
                    annotation_size,
                    drawing.text_size,
                    models,
                )
                if name == "MULTILEADER" and kept:
                    _keep_multileader_labels(
                        tags, first, end, drawing, True, -1, marks
                    )
            elif section == "ENTITIES":
                kept = _read_entity(
                    tags,
                    first,
                    end,
                    name,
                    layer,
                    block,
                    drawing.entities,
                    open,
                    line_type,
                    line_scale,
                    style,
                    style_width,
                    style_oblique,
                    annotation_size,
                    drawing.text_size,
                    models,
                )
                if name == "MULTILEADER" and kept:
                    _keep_multileader_labels(
                        tags, first, end, drawing, False, -1, marks
                    )
            elif current < 0:
                raise Error(
                    String("Line ", line, ": an entity is outside a block")
                )
            else:
                kept = _read_entity(
                    tags,
                    first,
                    end,
                    name,
                    layer,
                    block,
                    drawing.blocks[current].entities,
                    open,
                    line_type,
                    line_scale,
                    style,
                    style_width,
                    style_oblique,
                    annotation_size,
                    drawing.text_size,
                    models,
                )
                if name == "MULTILEADER" and kept:
                    _keep_multileader_labels(
                        tags, first, end, drawing, False, current, marks
                    )
            if kept:
                var mark = _text(tags, first, end, 5, "").upper()
                if mark != "":
                    # Preserve the identity of an annotation even if the
                    # leader that names it appears later in the file.
                    if mark in drawing.catalog.labels and (
                        name == "MTEXT"
                        or name == "TOLERANCE"
                        or name == "INSERT"
                    ):
                        var target = model_handle(mark)
                        if section == "BLOCKS":
                            ref items = drawing.blocks[current].entities
                            items[len(items) - 1].handle = target
                        elif on_paper:
                            drawing.paper[
                                len(drawing.paper) - 1
                            ].handle = target
                        else:
                            drawing.entities[
                                len(drawing.entities) - 1
                            ].handle = target
                    if (
                        section == "ENTITIES"
                        and on_paper
                        and len(drawing.paper) > 0
                    ):
                        shapes[mark] = _copy_points(
                            drawing.paper[len(drawing.paper) - 1].points
                        )
                    elif section == "ENTITIES" and len(drawing.entities) > 0:
                        shapes[mark] = _copy_points(
                            drawing.entities[len(drawing.entities) - 1].points
                        )
                    elif (
                        current >= 0
                        and len(drawing.blocks[current].entities) > 0
                    ):
                        shapes[mark] = _copy_points(
                            drawing.blocks[current]
                            .entities[len(drawing.blocks[current].entities) - 1]
                            .points
                        )
            if not kept:
                drawing.skipped += 1
    raise Error("A DXF file needs an EOF record")


def read_dxf(path: String) raises -> Drawing:
    """Return the drawing of a DXF file, in text form or in binary form.

    Args:
        path: The file.

    Returns:
        The drawing.

    Raises:
        Error: If the file cannot be read, or `parse_dxf_bytes` refuses it.
    """
    return parse_dxf_bytes(Path(path).read_bytes())


def _put_point(mut out: String, code: Int, point: V3):
    """Append the three tags of a point whose x has a code."""
    put_number(out, code, point.x)
    put_number(out, code + 10, point.y)
    put_number(out, code + 20, point.z)


def _put_style(
    mut out: String, drawing: Drawing, entity: Entity, thickness: Bool = True
):
    """Append the color and the line type that do not come from the layer."""
    if entity.color != LAYER_COLOR:
        put_tag(out, 62, String(entity.color))
    if entity.rgb >= 0:
        put_tag(out, 420, String(entity.rgb))
    if entity.color_name != "":
        put_tag(out, 430, entity.color_name)
    if entity.transparency >= 0:
        put_tag(out, 440, String(entity.transparency))
    if entity.line_type != LAYER_LINE:
        put_tag(out, 6, drawing.line_types[entity.line_type.value].name)
    if entity.line_scale != 1.0:
        put_number(out, 48, entity.line_scale)
    if entity.line_weight != LAYER_WEIGHT:
        put_tag(out, 370, String(entity.line_weight))
    if thickness and entity.thickness != 0.0:
        put_number(out, 39, entity.thickness)


def _put_mesh(
    mut out: String,
    drawing: Drawing,
    entities: List[Entity],
    first: Int,
    points: List[V3],
    mut references: ReferenceObjects,
    owner: Int,
    paper: Bool,
):
    """Write a complete surface or a polyface with its owned vertex records."""
    ref base = entities[first]
    ref mesh = base.mesh.value()
    var layer = drawing.layers[base.layer.value].name
    var handle = references.entity_handle(base.handle)
    var record = "POLYLINE" if mesh.polyface else "MESH"
    _entity_start(out, record, handle, owner, layer, paper)
    _put_style(out, drawing, base)
    if not mesh.polyface:
        mesh.write_surface(out, points)
        return
    put_tag(out, 100, "AcDbPolyFaceMesh")
    put_tag(out, 66, "1")
    _put_point(out, 10, v3(0, 0, 0))
    put_tag(out, 70, "64")
    put_tag(out, 71, String(len(points)))
    put_tag(out, 72, String(len(mesh.faces)))
    for i in range(len(points)):  # pragma: no branch
        _entity_start(
            out, "VERTEX", references.allocate(), handle, layer, paper
        )
        put_tag(out, 100, "AcDbVertex")
        put_tag(out, 100, "AcDbPolyFaceMeshVertex")
        _put_point(out, 10, points[i])
        put_tag(out, 70, "192")
    for i in range(len(mesh.faces)):  # pragma: no branch
        _entity_start(
            out, "VERTEX", references.allocate(), handle, layer, paper
        )
        put_tag(out, 100, "AcDbFaceRecord")
        _put_point(out, 10, v3(0, 0, 0))
        put_tag(out, 70, "128")
        for j in range(len(mesh.faces[i])):  # pragma: no branch
            var number = mesh.faces[i][j] + 1
            if entities[first + i].hidden & (1 << j) != 0:
                number = -number
            put_tag(out, 71 + j, String(number))
    _entity_start(out, "SEQEND", references.allocate(), handle, layer, paper)


def _put_entities(
    mut out: String,
    drawing: Drawing,
    entities: List[Entity],
    mut references: ReferenceObjects,
    owner: Int,
    paper: Bool = False,
) raises:
    """Write indexed meshes and intact models before separate outline records.
    """
    var i = 0
    while i < len(entities):
        ref entity = entities[i]
        if entity.composite:
            ref source = entity.composite.value()
            if source.matches(entities, i):
                var body = mapped_fields(source.fields, references.links)
                if body:
                    var handle = references.entity_handle(entity.handle)
                    _entity_start(
                        out,
                        source.name,
                        handle,
                        owner,
                        drawing.layers[entity.layer.value].name,
                        paper,
                    )
                    _put_style(out, drawing, entity)
                    out += body.value()
                    i += len(source.parts)
                    continue
        if entity.mesh:
            var points = mesh_vertices(entities, i)
            if points:
                _put_mesh(
                    out,
                    drawing,
                    entities,
                    i,
                    points.value(),
                    references,
                    owner,
                    paper,
                )
                i += len(entity.mesh.value().faces)
                continue
        if (
            entity.modeler
            and (
                references.inline_sat
                or len(entity.modeler.value().inline_sat) == 0
            )
            and unchanged_model(entities, i)
        ):
            ref source = entity.modeler.value()
            var handle = references.entity_handle(entity.handle)
            _entity_start(
                out,
                source.record,
                handle,
                owner,
                drawing.layers[entity.layer.value].name,
                paper,
            )
            _put_style(out, drawing, entity)
            put_tag(out, 100, "AcDbModelerGeometry")
            if len(source.inline_sat) > 0:
                put_tag(out, 70, "1")
                for field in source.inline_sat:  # pragma: no branch
                    put_tag(out, field.code, field.value)
            else:
                put_tag(out, 290, "1")
                if source.uid != "":
                    put_tag(out, 2, source.uid)
                references.data_section.append(
                    _hex(handle), True, source.data, 0, len(source.data)
                )
            if source.record == "3DSOLID":
                put_tag(out, 100, "AcDb3dSolid")
            i += source.count
        else:
            _put_entity(out, drawing, entity, references, owner, paper)
            i += 1


def _light_path(entity: Entity) -> Bool:
    """A lightweight polyline has one common elevation."""
    if not entity.lightweight or len(entity.points) == 0:
        return False
    for i in range(1, len(entity.points)):
        if entity.points[i].z != entity.points[0].z:
            return False
    return True


def _put_light_path(mut out: String, entity: Entity):
    """Write current widths, bulges, vertex identifiers and elevation."""
    var count = len(entity.points)
    put_tag(out, 100, "AcDbPolyline")
    put_tag(out, 90, String(count))
    put_tag(out, 70, String(Int(entity.closed) + 128 * Int(entity.pline_gen)))
    var constant = (
        entity.uniform_width
        and len(entity.start_widths) == count
        and len(entity.end_widths) == count
    )
    if constant:
        for i in range(count):  # pragma: no branch
            if (
                entity.start_widths[i] != entity.start_widths[0]
                or entity.end_widths[i] != entity.start_widths[0]
            ):
                constant = False
                break
    if constant:
        put_number(out, 43, entity.start_widths[0])
    if entity.points[0].z != 0.0:
        put_number(out, 38, entity.points[0].z)
    if entity.thickness != 0.0:
        put_number(out, 39, entity.thickness)
    for i in range(count):  # pragma: no branch
        put_number(out, 10, entity.points[i].x)
        put_number(out, 20, entity.points[i].y)
        if len(entity.vertex_ids) == count:
            put_tag(out, 91, String(entity.vertex_ids[i]))
        if not constant:
            if i < len(entity.start_widths):
                put_number(out, 40, entity.start_widths[i])
            if i < len(entity.end_widths):
                put_number(out, 41, entity.end_widths[i])
        if entity.bulges[i] != 0.0:
            put_number(out, 42, entity.bulges[i])
    _put_extrusion(out, entity)


def _spatial_polyline(entity: Entity) -> Bool:
    """Use world vertices for straight edges above or below the XY plane."""
    if (
        entity.extrusion.x != 0.0
        or entity.extrusion.y != 0.0
        or entity.extrusion.z != 1.0
        or len(entity.start_widths) > 0
        or len(entity.end_widths) > 0
    ):
        return False
    var spatial = False
    for i in range(len(entity.points)):
        if entity.bulges[i] != 0.0:
            return False
        if entity.points[i].z != 0.0:
            spatial = True
    return spatial


def _put_entity(
    mut out: String,
    drawing: Drawing,
    entity: Entity,
    mut references: ReferenceObjects,
    owner: Int,
    paper: Bool = False,
) raises:
    """Append the records of one entity."""
    var layer = drawing.layers[entity.layer.value].name
    var paragraph = "\n" in entity.text or entity.anchor != BASELINE_ANCHOR
    if entity.kind == POLYLINE_ENTITY and len(entity.line_cuts) > 0:
        # A detached element can be completely cut away. Allocate only
        # for visible pieces so another save keeps the same handle seed.
        var pieces = multiline_segments(entity)
        for j in range(len(pieces)):
            var id = references.entity_handle(entity.handle if j == 0 else 0)
            _entity_start(out, "LINE", id, owner, layer, paper)
            _put_style(out, drawing, entity)
            put_tag(out, 100, "AcDbLine")
            _put_point(out, 10, pieces[j][0])
            _put_point(out, 11, pieces[j][1])
        return
    var handle = references.entity_handle(entity.handle)
    if entity.attachment:
        _entity_start(
            out, entity.attachment.value().record, handle, owner, layer, paper
        )
        _put_style(out, drawing, entity)
        _put_attachment(out, entity, references, handle)
        return
    if entity.kind == INSERT_ENTITY and entity.dim_type >= 0:
        _entity_start(out, "DIMENSION", handle, owner, layer, paper)
        _put_style(out, drawing, entity)
        put_tag(out, 100, "AcDbDimension")
        put_tag(out, 2, drawing.blocks[entity.block.value].name)
        if entity.dim_style != "":
            put_tag(out, 3, entity.dim_style)
        if entity.text != "":
            put_tag(out, 1, entity.text)
        put_tag(out, 70, String(entity.dim_type))
        if entity.measure != 0.0:
            put_number(out, 42, entity.measure)
        for index in range(len(entity.measure_points)):
            var code = entity.measure_codes[index]
            if code == 10 or code == 11:
                _put_point(out, code, entity.measure_points[index])
        _put_extrusion(out, entity)
        var dim = entity.dim_type & 7
        if dim <= 1:
            put_tag(out, 100, "AcDbAlignedDimension")
        elif dim == 2:
            put_tag(out, 100, "AcDb2LineAngularDimension")
        elif dim == 3:
            put_tag(out, 100, "AcDbDiametricDimension")
        elif dim == 4:
            put_tag(out, 100, "AcDbRadialDimension")
        elif dim == 5:
            put_tag(out, 100, "AcDb3PointAngularDimension")
        elif dim == 6:
            put_tag(out, 100, "AcDbOrdinateDimension")
        for index in range(len(entity.measure_points)):
            var code = entity.measure_codes[index]
            if code != 10 and code != 11:
                _put_point(out, code, entity.measure_points[index])
        if dim == 0:
            put_tag(out, 100, "AcDbRotatedDimension")
        return
    if entity.kind == POLYLINE_ENTITY and entity.filled:
        if entity.face == 3 and len(entity.points) > 4:
            # A detached n-gon cannot fit in a four-corner 3DFACE.
            var single = MeshTopology(entity.points)
            var indices = List[Int]()
            for j in range(len(entity.points)):  # pragma: no branch
                indices.append(j)
            single.faces.append(indices^)
            _entity_start(out, "MESH", handle, owner, layer, paper)
            _put_style(out, drawing, entity)
            single.write_surface(out, entity.points)
            return
        var kind = "3DFACE"
        if entity.face == 1:
            kind = "SOLID"
        elif entity.face == 2:
            kind = "TRACE"
        _entity_start(out, kind, handle, owner, layer, paper)
        _put_style(out, drawing, entity)
        put_tag(out, 100, "AcDbFace" if kind == "3DFACE" else "AcDbTrace")
        var count = len(entity.points)
        if count == 0:
            return
        _put_point(out, 10, entity.points[0])
        _put_point(out, 11, entity.points[1] if count > 1 else entity.points[0])
        if entity.face == 1 or entity.face == 2:
            # A solid stores its third and fourth corners across each other.
            var third = (
                entity.points[count - 1] if count > 2 else entity.points[0]
            )
            var fourth = entity.points[2] if count > 3 else third
            _put_point(out, 12, third)
            _put_point(out, 13, fourth)
            _put_extrusion(out, entity)
        else:
            _put_point(
                out, 12, entity.points[2] if count > 2 else entity.points[0]
            )
            _put_point(
                out,
                13,
                entity.points[3] if count
                > 3 else (entity.points[2] if count > 2 else entity.points[0]),
            )
            if entity.hidden != 0:
                put_tag(out, 70, String(entity.hidden))
        return
    if entity.kind == POLYLINE_ENTITY:
        if _light_path(entity):
            _entity_start(out, "LWPOLYLINE", handle, owner, layer, paper)
            _put_style(out, drawing, entity, thickness=False)
            _put_light_path(out, entity)
            return
        _entity_start(out, "POLYLINE", handle, owner, layer, paper)
        _put_style(out, drawing, entity)
        var spatial = _spatial_polyline(entity)
        put_tag(out, 100, "AcDb3dPolyline" if spatial else "AcDb2dPolyline")
        put_tag(out, 66, "1")
        _put_point(out, 10, v3(0, 0, 0))
        var flags = 1 if entity.closed else 0
        if spatial:
            flags += 8
        if entity.pline_gen:
            flags += 128
        put_tag(out, 70, String(flags))
        _put_extrusion(out, entity)
        for vertex in range(len(entity.points)):
            _entity_start(
                out, "VERTEX", references.allocate(), handle, layer, paper
            )
            put_tag(out, 100, "AcDbVertex")
            put_tag(
                out, 100, "AcDb3dPolylineVertex" if spatial else "AcDb2dVertex"
            )
            _put_point(out, 10, entity.points[vertex])
            if spatial:
                put_tag(out, 70, "32")
                continue
            if (
                vertex < len(entity.start_widths)
                and entity.start_widths[vertex] > 0.0
            ):
                put_number(out, 40, entity.start_widths[vertex])
            if (
                vertex < len(entity.end_widths)
                and entity.end_widths[vertex] > 0.0
            ):
                put_number(out, 41, entity.end_widths[vertex])
            put_number(out, 42, entity.bulges[vertex])
        _entity_start(
            out, "SEQEND", references.allocate(), handle, layer, paper
        )
        return
    if entity.kind == HATCH_ENTITY:
        _entity_start(out, "HATCH", handle, owner, layer, paper)
        _put_style(out, drawing, entity)
        put_tag(out, 100, "AcDbHatch")
        _put_point(out, 10, v3(0.0, 0.0, entity.points[0].z))
        _put_point(out, 210, entity.extrusion)
        put_tag(out, 2, entity.text)
        put_tag(out, 70, "1" if entity.closed else "0")
        put_tag(out, 71, "0")
        put_tag(out, 91, String(len(entity.loops)))
        var vertex = 0
        for loop in range(len(entity.loops)):  # pragma: no branch
            put_tag(out, 92, "2")
            put_tag(out, 72, "1")
            put_tag(out, 73, "1")
            put_tag(out, 93, String(entity.loops[loop]))
            for _ in range(entity.loops[loop]):  # pragma: no branch
                put_number(out, 10, entity.points[vertex].x)
                put_number(out, 20, entity.points[vertex].y)
                put_number(out, 42, entity.bulges[vertex])
                vertex += 1
            put_tag(out, 97, "0")
        put_tag(out, 75, String(entity.hatch_style))
        put_tag(out, 76, "1")
        if not entity.closed:
            put_tag(out, 52, "0")
            put_tag(out, 41, "1")
            put_tag(out, 77, "0")
            put_tag(out, 78, String(len(entity.pattern)))
            for index in range(len(entity.pattern)):
                ref line = entity.pattern[index]
                put_number(out, 53, line.angle.to(DEGREE64))
                put_number(out, 43, line.base.x)
                put_number(out, 44, line.base.y)
                put_number(out, 45, line.step.x)
                put_number(out, 46, line.step.y)
                put_tag(out, 79, String(len(line.dashes)))
                for part in range(len(line.dashes)):
                    put_number(out, 49, line.dashes[part])
        put_tag(out, 98, String(len(entity.seeds)))
        for index in range(len(entity.seeds)):
            put_number(out, 10, entity.seeds[index].x)
            put_number(out, 20, entity.seeds[index].y)
        if entity.gradient:
            put_tag(out, 450, "1")
            put_tag(out, 451, "0")
            put_number(out, 460, entity.gradient_angle)
            put_number(out, 461, entity.gradient_shift)
            put_tag(out, 452, "1" if entity.gradient_single else "0")
            put_number(out, 462, entity.gradient_tint)
            put_tag(out, 453, String(len(entity.gradient_rgb)))
            for index in range(len(entity.gradient_rgb)):
                put_number(out, 463, Float64(index))
                if index < len(entity.gradient_aci):
                    put_tag(out, 63, String(entity.gradient_aci[index]))
                if entity.gradient_rgb[index] >= 0:
                    put_tag(out, 421, String(entity.gradient_rgb[index]))
            put_tag(
                out,
                470,
                entity.gradient_name if entity.gradient_name
                != "" else "LINEAR",
            )
        return
    if entity.kind == SPLINE_ENTITY:
        var flags = 8 + (1 if entity.closed else 0)
        if len(entity.weights) > 0:
            flags += 4
        _entity_start(out, "SPLINE", handle, owner, layer, paper)
        _put_style(out, drawing, entity)
        put_tag(out, 100, "AcDbSpline")
        put_tag(out, 70, String(flags))
        put_tag(out, 71, String(entity.degree))
        put_tag(out, 72, String(len(entity.knots)))
        put_tag(out, 73, String(len(entity.points)))
        put_tag(out, 74, "0")
        if entity.knot_tolerance != 0.0000001:
            put_number(out, 42, entity.knot_tolerance)
        if entity.control_tolerance != 0.0000001:
            put_number(out, 43, entity.control_tolerance)
        if entity.fit_tolerance != 0.0000000001:
            put_number(out, 44, entity.fit_tolerance)
        for index in range(len(entity.knots)):  # pragma: no branch
            put_number(out, 40, entity.knots[index])
        for index in range(len(entity.weights)):
            put_number(out, 41, entity.weights[index])
        for index in range(len(entity.points)):  # pragma: no branch
            _put_point(out, 10, entity.points[index])
        return
    var name: String
    var subclass: String
    if entity.kind == POINT_ENTITY:
        name = "POINT"
        subclass = "AcDbPoint"
    elif entity.kind == LINE_ENTITY:
        name = "LINE"
        subclass = "AcDbLine"
    elif entity.kind == RAY_ENTITY:
        name = "RAY"
        subclass = "AcDbRay"
    elif entity.kind == ENDLESS_ENTITY:
        name = "XLINE"
        subclass = "AcDbXline"
    elif entity.kind == CIRCLE_ENTITY:
        name = "CIRCLE"
        subclass = "AcDbCircle"
    elif entity.kind == ARC_ENTITY:
        name = "ARC"
        subclass = "AcDbCircle"
    elif entity.kind == TEXT_ENTITY:
        if entity.shape:
            name = "SHAPE"
            subclass = "AcDbShape"
        else:
            name = "MTEXT" if paragraph else "TEXT"
            subclass = "AcDbMText" if paragraph else "AcDbText"
    elif entity.kind == ELLIPSE_ENTITY:
        name = "ELLIPSE"
        subclass = "AcDbEllipse"
    else:
        name = "INSERT"
        subclass = "AcDbBlockReference"
    _entity_start(out, name, handle, owner, layer, paper)
    _put_style(out, drawing, entity)
    put_tag(out, 100, subclass)
    if entity.kind == INSERT_ENTITY:
        put_tag(out, 2, drawing.blocks[entity.block.value].name)
        if len(entity.attributes) > 0:
            put_tag(out, 66, "1")
    _put_point(out, 10, entity.points[0])
    if (
        entity.kind == LINE_ENTITY
        or entity.kind == RAY_ENTITY
        or entity.kind == ENDLESS_ENTITY
    ):
        _put_point(out, 11, entity.points[1])
    elif entity.kind == CIRCLE_ENTITY:
        put_number(out, 40, entity.radius)
    elif entity.kind == ARC_ENTITY:
        put_number(out, 40, entity.radius)
        _put_extrusion(out, entity)
        put_tag(out, 100, "AcDbArc")
        put_number(out, 50, entity.start.to(DEGREE64))
        put_number(out, 51, entity.end.to(DEGREE64))
    elif entity.kind == TEXT_ENTITY:
        put_number(out, 40, entity.radius)
        if entity.shape:
            put_tag(out, 2, entity.text)
            if entity.scale.x != 1.0:
                put_number(out, 41, entity.scale.x)
            if entity.oblique.to(DEGREE64) != 0.0:
                put_number(out, 51, entity.oblique.to(DEGREE64))
        elif paragraph:
            # A paragraph has no baseline anchor: its top left takes over.
            put_tag(out, 71, String(max(entity.anchor.value, 1)))
            if entity.wrap > 0.0:
                put_number(out, 41, entity.wrap)
            var coded = (
                entity.paragraph if entity.paragraph
                != "" else _paragraph_code(entity.text)
            )
            if entity.paragraph == "" and entity.font != "":
                var kind = "f"
                var letters = entity.font.as_bytes()
                if len(letters) >= 4:
                    var a = Int(letters[len(letters) - 4])
                    var b = Int(letters[len(letters) - 3])
                    var c = Int(letters[len(letters) - 2])
                    var d = Int(letters[len(letters) - 1])
                    if (
                        a == 46
                        and (b == 83 or b == 115)
                        and (c == 72 or c == 104)
                        and (d == 88 or d == 120)
                    ):
                        kind = "F"
                coded = "{\\" + kind + entity.font + ";" + coded + "}"
            # A DWG paragraph can contain physical line breaks. In ASCII
            # DXF a line after a value must begin with a group code.
            var lines = coded.replace("\r\n", "\n").replace("\r", "\n")
            put_tag(out, 1, lines.replace("\n", "\\P"))
        else:
            put_tag(out, 1, entity.text)
            if entity.scale.x != 1.0:
                put_number(out, 41, entity.scale.x)
            if entity.oblique.to(DEGREE64) != 0.0:
                put_number(out, 51, entity.oblique.to(DEGREE64))
            var generation = 0
            if entity.backward:
                generation |= 2
            if entity.upside_down:
                generation |= 4
            if generation != 0:
                put_tag(out, 71, String(generation))
        put_number(out, 50, entity.start.to(DEGREE64))
        if entity.style.value != STANDARD_STYLE.value:
            put_tag(out, 7, drawing.styles[entity.style.value].name)
    elif entity.kind == ELLIPSE_ENTITY:
        _put_point(out, 11, entity.points[1])
        _put_extrusion(out, entity)
        put_number(out, 40, entity.radius)
        put_number(out, 41, entity.start.to(RADIAN))
        put_number(out, 42, entity.end.to(RADIAN))
    elif entity.kind == INSERT_ENTITY:
        put_number(out, 41, entity.scale.x)
        put_number(out, 42, entity.scale.y)
        put_number(out, 43, entity.scale.z)
        put_number(out, 50, entity.start.to(DEGREE64))
        if entity.columns > 1 or entity.rows > 1:
            put_tag(out, 70, String(entity.columns))
            put_tag(out, 71, String(entity.rows))
            put_number(out, 44, entity.column_step)
            put_number(out, 45, entity.row_step)
        _put_extrusion(out, entity)
        for index in range(len(entity.attributes)):
            ref attribute = entity.attributes[index]
            _entity_start(
                out, "ATTRIB", references.allocate(), handle, layer, paper
            )
            put_tag(out, 100, "AcDbText")
            _put_point(out, 10, attribute.at)
            put_number(out, 40, attribute.height)
            var paragraph = "\n" in attribute.value
            put_tag(out, 1, "" if paragraph else attribute.value)
            put_number(out, 50, attribute.rotation.to(DEGREE64))
            put_tag(out, 100, "AcDbAttribute")
            put_tag(out, 2, attribute.tag)
            put_tag(out, 70, "1" if attribute.invisible else "0")
            if paragraph:
                put_tag(out, 71, "2")
                put_tag(out, 101, "Embedded Object")
                _put_point(out, 10, attribute.at)
                put_number(out, 40, attribute.height)
                put_tag(out, 1, _paragraph_code(attribute.value))
        if len(entity.attributes) > 0:
            _entity_start(
                out, "SEQEND", references.allocate(), handle, layer, paper
            )
    if (
        entity.kind == CIRCLE_ENTITY
        or entity.kind == TEXT_ENTITY
        or entity.kind == LINE_ENTITY
        or entity.kind == POINT_ENTITY
    ):
        _put_extrusion(out, entity)
    if name == "TEXT":
        put_tag(out, 100, "AcDbText")


def _put_extrusion(mut out: String, entity: Entity):
    """Append the extrusion of a planar entity when it is not the world z axis.
    """
    if (
        entity.extrusion.x != 0.0
        or entity.extrusion.y != 0.0
        or entity.extrusion.z != 1.0
    ):
        _put_point(out, 210, entity.extrusion)


def _put_attachment(
    mut out: String,
    entity: Entity,
    mut references: ReferenceObjects,
    handle: Int,
) raises:
    """Write a reference in its source frame, not its display outline."""
    ref frame = entity.attachment.value()
    if frame.raster():
        put_tag(
            out,
            100,
            "AcDbWipeout" if frame.record == "WIPEOUT" else "AcDbRasterImage",
        )
        put_tag(out, 90, "0")
        _put_point(out, 10, frame.origin)
        _put_point(out, 11, frame.u)
        _put_point(out, 12, frame.v)
        put_number(out, 13, frame.scale.x)
        put_number(out, 23, frame.scale.y)
        references.link(out, frame.record, entity.text, "", frame.scale, handle)
        put_tag(out, 70, String(frame.flags))
        put_tag(out, 280, "1" if frame.clipped else "0")
        put_tag(out, 281, String(frame.brightness))
        put_tag(out, 282, String(frame.contrast))
        put_tag(out, 283, String(frame.fade))
        put_tag(out, 71, "2" if len(frame.clip) > 2 else "1")
        if len(frame.clip) < 2:
            put_tag(out, 91, "2")
            put_number(out, 14, -0.5)
            put_number(out, 24, -0.5)
            put_number(out, 14, frame.scale.x - 0.5)
            put_number(out, 24, frame.scale.y - 0.5)
        else:
            put_tag(out, 91, String(len(frame.clip)))
            for i in range(len(frame.clip)):  # pragma: no branch
                put_number(out, 14, frame.clip[i].x)
                put_number(out, 24, frame.clip[i].y)
        put_tag(out, 290, "1" if frame.inverted else "0")
        return
    put_tag(out, 100, "AcDbUnderlayReference")
    references.link(
        out, frame.record, entity.text, entity.page, frame.scale, handle
    )
    _put_point(out, 10, frame.origin)
    put_number(out, 41, frame.scale.x)
    put_number(out, 42, frame.scale.y)
    put_number(out, 43, frame.scale.z)
    put_number(out, 50, frame.rotation.to(DEGREE64))
    _put_point(out, 210, frame.normal)
    put_tag(out, 280, String(frame.flags))
    put_tag(out, 281, String(frame.contrast))
    put_tag(out, 282, String(frame.fade))
    for i in range(len(frame.clip)):
        put_number(out, 11, frame.clip[i].x)
        put_number(out, 21, frame.clip[i].y)


def _table_start(mut out: String, name: String, handle: Int, count: Int):
    """Start a symbol table with its own handle."""
    put_tag(out, 0, "TABLE")
    put_tag(out, 2, name)
    put_tag(out, 5, _hex(handle))
    put_tag(out, 330, "0")
    put_tag(out, 100, "AcDbSymbolTable")
    put_tag(out, 70, String(count))


def _table_record(
    mut out: String,
    table: String,
    subclass: String,
    handle: Int,
    owner: Int,
    name: String,
):
    """Start a named record owned by a symbol table."""
    put_tag(out, 0, table)
    put_tag(out, 105 if table == "DIMSTYLE" else 5, _hex(handle))
    put_tag(out, 330, _hex(owner))
    put_tag(out, 100, "AcDbSymbolTableRecord")
    put_tag(out, 100, subclass)
    put_tag(out, 2, name)


def _export_requirements(
    entities: List[Entity],
    mut last: Int,
    mut sat: Bool,
    mut sab: Bool,
):
    """Reserve source handles and choose a compatible model encoding."""
    for i in range(len(entities)):
        last = max(last, entities[i].handle)
        if entities[i].modeler:
            if len(entities[i].modeler.value().inline_sat) != 0:
                sat = True
            else:
                sab = True


def write_dxf(drawing: Drawing) raises -> String:
    """Return a drawing as DXF text.

    Args:
        drawing: The drawing.

    Returns:
        An `AC1032` document, or `AC1024` when the drawing has inline
        SAT models and no binary models.

    Raises:
        Error: If the drawing's unit is not valid.
    """
    # Reserve retained DWG handles before assigning new ones.
    var last = 0x10
    var sat = False
    var sab = False
    for b in range(len(drawing.blocks)):
        _export_requirements(drawing.blocks[b].entities, last, sat, sab)
    _export_requirements(drawing.entities, last, sat, sab)
    _export_requirements(drawing.paper, last, sat, sab)
    var references = ReferenceObjects(last)
    references.inline_sat = sat and not sab
    var sections = write_dxf_sections(drawing, references)
    var objects = references.objects()
    var out = String("")
    put_tag(out, 0, "SECTION")
    put_tag(out, 2, "HEADER")
    put_tag(out, 9, "$ACADVER")
    put_tag(out, 1, "AC1024" if references.inline_sat else "AC1032")
    put_tag(out, 9, "$HANDSEED")
    put_tag(out, 5, _hex(references.last + 1))
    _put_settings(out, drawing)
    put_tag(out, 0, "ENDSEC")
    out += sections
    put_tag(out, 0, "SECTION")
    put_tag(out, 2, "OBJECTS")
    out += objects
    put_tag(out, 0, "ENDSEC")
    out += references.data_section.finish()
    put_tag(out, 0, "EOF")
    return out^


def _put_settings(mut out: String, drawing: Drawing) raises:
    """Write the non-default drawing variables."""
    if drawing.unit != UNITLESS:
        put_tag(out, 9, "$INSUNITS")
        put_tag(out, 70, String(unit_code(drawing.unit)))
    if drawing.line_scale != 1.0:
        put_tag(out, 9, "$LTSCALE")
        put_number(out, 40, drawing.line_scale)
    if drawing.entity_line_scale != 1.0:
        put_tag(out, 9, "$CELTSCALE")
        put_number(out, 40, drawing.entity_line_scale)
    if drawing.line_weight != 25:
        put_tag(out, 9, "$LWDEFAULT")
        put_tag(out, 370, String(drawing.line_weight))
    if not drawing.fill_mode:
        put_tag(out, 9, "$FILLMODE")
        put_tag(out, 70, "0")
    if drawing.text_size > 0.0:
        put_tag(out, 9, "$TEXTSIZE")
        put_number(out, 40, drawing.text_size)
    if drawing.point_mode != 0:
        put_tag(out, 9, "$PDMODE")
        put_tag(out, 70, String(drawing.point_mode))
    if drawing.point_size != 0.0:
        put_tag(out, 9, "$PDSIZE")
        put_number(out, 40, drawing.point_size)
    if drawing.att_mode != 1:
        put_tag(out, 9, "$ATTMODE")
        put_tag(out, 70, String(drawing.att_mode))
    if drawing.qtext_mode:
        put_tag(out, 9, "$QTEXTMODE")
        put_tag(out, 70, "1")
    if drawing.mirr_text:
        put_tag(out, 9, "$MIRRTEXT")
        put_tag(out, 70, "1")
    if drawing.spl_frame:
        put_tag(out, 9, "$SPLFRAME")
        put_tag(out, 70, "1")
    if drawing.pline_gen:
        put_tag(out, 9, "$PLINEGEN")
        put_tag(out, 70, "1")


def _collect_dimension_styles(
    entities: List[Entity], mut styles: Dict[String, DimensionStyle]
):
    """Supply a record for a named style when only a dimension names it."""
    for i in range(len(entities)):
        ref entity = entities[i]
        if entity.dim_style == "":
            continue
        var key = entity.dim_style.upper()
        if key not in styles:
            styles[key] = DimensionStyle(entity.dim_style, 1.0, 1.0)


def _put_dimension_styles(
    mut out: String, drawing: Drawing, mut references: ReferenceObjects
):
    """Emit the named dimension styles and their scale and text height."""
    var styles = drawing.dimension_styles.copy()
    _collect_dimension_styles(drawing.entities, styles)
    _collect_dimension_styles(drawing.paper, styles)
    for i in range(len(drawing.blocks)):
        _collect_dimension_styles(drawing.blocks[i].entities, styles)
    if len(styles) == 0:
        return
    var table = references.allocate()
    _table_start(out, "DIMSTYLE", table, len(styles))
    put_tag(out, 100, "AcDbDimStyleTable")
    put_tag(out, 71, "1")
    for item in styles.items():  # pragma: no branch
        _table_record(
            out,
            "DIMSTYLE",
            "AcDbDimStyleTableRecord",
            references.allocate(),
            table,
            item.value.name,
        )
        put_tag(out, 70, "0")
        put_number(out, 40, item.value.scale)
        if item.value.arrow_size > 0.0:
            put_number(out, 41, item.value.arrow_size)
        put_number(out, 140, item.value.height)
    put_tag(out, 0, "ENDTAB")


def _link_space(
    mut out: String,
    drawing: Drawing,
    mut references: ReferenceObjects,
    block_name: String,
    handle: Int,
    tab: Int,
) raises:
    """Link each space to its original layout or a default tab."""
    var key = block_name.upper()
    if key in drawing.layouts:
        references.link_layout(out, handle, drawing.layouts[key])
    else:
        var title = "Model" if tab == 0 else String("Layout", tab)
        references.link_layout(out, handle, LayoutInfo(title, tab, 1))


def _bind_annotations(entities: List[Entity], mut references: ReferenceObjects):
    """Allow references to labels that are still in the drawing."""
    for i in range(len(entities)):
        ref item = entities[i]
        if item.handle > 0 and (
            item.kind == TEXT_ENTITY or item.kind == INSERT_ENTITY
        ):
            var key = _hex(item.handle)
            references.links[key] = key


def write_dxf_sections(
    drawing: Drawing,
    mut references: ReferenceObjects,
    include_layouts: Bool = True,
) raises -> String:
    """Write the tables, blocks and entities and collect attachment objects.

    Args:
        drawing: The source drawing.
        references: The object writer with the existing handles reserved.
        include_layouts: False when the DWG writer supplies the layout dictionary.

    Returns:
        DXF text between the header and the object section.

    Raises:
        Error: If the drawing unit is not valid.
    """
    require_drawing_unit(drawing.unit)
    var out = String("")
    put_tag(out, 0, "SECTION")
    put_tag(out, 2, "TABLES")
    var style_ids = List[Int]()
    for _ in range(len(drawing.styles)):  # pragma: no branch
        style_ids.append(references.allocate())
    # A multileader can point to ByBlock or ByLayer by handle.
    var first_type = 0 if len(drawing.catalog.styles) > 0 else SOLID_LINE.value
    if len(drawing.line_types) > first_type:
        var types = references.allocate()
        _table_start(out, "LTYPE", types, len(drawing.line_types) - first_type)
        for index in range(
            first_type, len(drawing.line_types)
        ):  # pragma: no branch
            ref line_type = drawing.line_types[index]
            var total = 0.0
            for part in range(len(line_type.pattern)):
                total += abs(line_type.pattern[part])
            var type_id = references.allocate()
            references.symbols["LTYPE:" + line_type.name.upper()] = _hex(
                type_id
            )
            _table_record(
                out,
                "LTYPE",
                "AcDbLinetypeTableRecord",
                type_id,
                types,
                line_type.name,
            )
            put_tag(out, 70, "0")
            put_tag(out, 3, "")
            put_tag(out, 72, "65")
            put_tag(out, 73, String(len(line_type.pattern)))
            put_number(out, 40, total)
            for part in range(len(line_type.pattern)):
                put_number(out, 49, line_type.pattern[part])
                if part < len(line_type.marks):
                    ref mark = line_type.marks[part]
                    if mark.kind != 0:
                        var flags = 1 if mark.absolute else 0
                        if mark.kind == 2:
                            flags |= 2
                        else:
                            flags |= 4
                        put_tag(out, 74, String(flags))
                        put_tag(out, 75, String(mark.shape))
                        if mark.style != "":
                            var handle = String("")
                            for style in range(
                                len(drawing.styles)
                            ):  # pragma: no branch
                                if (
                                    drawing.styles[style].name.upper()
                                    == mark.style.upper()
                                ):
                                    handle = _hex(style_ids[style])
                            if handle != "":
                                put_tag(out, 340, handle)
                        put_number(out, 46, mark.scale)
                        put_number(out, 50, mark.rotation * (180.0 / pi))
                        put_number(out, 44, mark.dx)
                        put_number(out, 45, mark.dy)
                        if mark.kind == 2:
                            put_tag(out, 9, mark.text)
        put_tag(out, 0, "ENDTAB")
    var layers = List[Int]()
    var layer_table = references.allocate()
    _table_start(out, "LAYER", layer_table, len(drawing.layers))
    for index in range(len(drawing.layers)):  # pragma: no branch
        layers.append(references.allocate())
        _table_record(
            out,
            "LAYER",
            "AcDbLayerTableRecord",
            layers[index],
            layer_table,
            drawing.layers[index].name,
        )
        put_tag(out, 70, "1" if drawing.layers[index].frozen else "0")
        var color = drawing.layers[index].color
        put_tag(out, 62, String(-color if drawing.layers[index].off else color))
        if drawing.layers[index].rgb >= 0:
            put_tag(out, 420, String(drawing.layers[index].rgb))
        if drawing.layers[index].color_name != "":
            put_tag(out, 430, drawing.layers[index].color_name)
        put_tag(
            out,
            6,
            drawing.line_types[drawing.layers[index].line_type.value].name,
        )
        if drawing.layers[index].line_weight != DEFAULT_WEIGHT:
            put_tag(out, 370, String(drawing.layers[index].line_weight))
    put_tag(out, 0, "ENDTAB")
    if (
        len(drawing.styles) > 1
        or drawing.styles[0].width != 1.0
        or (
            drawing.styles[0].oblique.to(DEGREE64) != 0.0
            or drawing.styles[0].font != ""
        )
        or _marks_name_style(drawing)
        or len(drawing.catalog.styles) > 0
    ):
        var styles = references.allocate()
        _table_start(out, "STYLE", styles, len(drawing.styles))
        for index in range(len(drawing.styles)):  # pragma: no branch
            ref style = drawing.styles[index]
            references.symbols["STYLE:" + style.name.upper()] = _hex(
                style_ids[index]
            )
            _table_record(
                out,
                "STYLE",
                "AcDbTextStyleTableRecord",
                style_ids[index],
                styles,
                style.name,
            )
            put_tag(out, 70, "0")
            put_number(out, 40, 0.0)
            put_number(out, 41, style.width)
            put_number(out, 50, style.oblique.to(DEGREE64))
            put_tag(out, 71, "0")
            put_number(out, 42, 0.2)
            put_tag(out, 3, style.font)
            put_tag(out, 4, "")
        put_tag(out, 0, "ENDTAB")
    _put_dimension_styles(out, drawing, references)
    var owners = List[Int]()
    var model = 0
    var paper = 0
    for i in range(len(drawing.blocks)):
        var id = references.allocate()
        owners.append(id)
        var name = drawing.blocks[i].name.upper()
        if name == "*MODEL_SPACE":
            model = id
        elif name == "*PAPER_SPACE":
            paper = id
    var blocks = references.allocate()
    _table_start(
        out,
        "BLOCK_RECORD",
        blocks,
        len(owners) + Int(model == 0) + Int(paper == 0),
    )
    if model == 0:
        model = references.allocate()
        _table_record(
            out,
            "BLOCK_RECORD",
            "AcDbBlockTableRecord",
            model,
            blocks,
            "*Model_Space",
        )
        if include_layouts:
            _link_space(out, drawing, references, "*Model_Space", model, 0)
    if paper == 0:
        paper = references.allocate()
        _table_record(
            out,
            "BLOCK_RECORD",
            "AcDbBlockTableRecord",
            paper,
            blocks,
            "*Paper_Space",
        )
        if include_layouts:
            _link_space(out, drawing, references, "*Paper_Space", paper, 1)
    var next_tab = 2
    for i in range(len(owners)):
        references.symbols[
            "BLOCK_RECORD:" + drawing.blocks[i].name.upper()
        ] = _hex(owners[i])
        _table_record(
            out,
            "BLOCK_RECORD",
            "AcDbBlockTableRecord",
            owners[i],
            blocks,
            drawing.blocks[i].name,
        )
        if include_layouts:
            var name = drawing.blocks[i].name
            if owners[i] == model:
                _link_space(out, drawing, references, name, model, 0)
            elif owners[i] == paper:
                _link_space(out, drawing, references, name, paper, 1)
            elif (
                name.upper().startswith("*PAPER_SPACE")
                or name.upper() in drawing.layouts
            ):
                _link_space(out, drawing, references, name, owners[i], next_tab)
                next_tab += 1
    references.bind_styles(drawing.catalog, extended=not include_layouts)
    _bind_annotations(drawing.entities, references)
    _bind_annotations(drawing.paper, references)
    for i in range(len(drawing.blocks)):
        _bind_annotations(drawing.blocks[i].entities, references)
    put_tag(out, 0, "ENDTAB")
    put_tag(out, 0, "ENDSEC")
    put_tag(out, 0, "SECTION")
    put_tag(out, 2, "BLOCKS")
    for index in range(len(drawing.blocks)):
        ref block = drawing.blocks[index]
        var owner = owners[index]
        _entity_start(out, "BLOCK", references.allocate(), owner, "0")
        put_tag(out, 100, "AcDbBlockBegin")
        put_tag(out, 2, block.name)
        put_tag(out, 70, "0")
        _put_point(out, 10, block.base)
        put_tag(out, 3, block.name)
        put_tag(out, 1, "")
        for inner in range(len(block.definitions)):
            ref definition = block.definitions[inner]
            _entity_start(out, "ATTDEF", references.allocate(), owner, "0")
            put_tag(out, 100, "AcDbText")
            _put_point(out, 10, block.base)
            put_number(out, 40, 1.0)
            var paragraph = "\n" in definition.value
            put_tag(out, 1, "" if paragraph else definition.value)
            put_tag(out, 100, "AcDbAttributeDefinition")
            put_tag(out, 3, definition.prompt)
            put_tag(out, 2, definition.tag)
            put_tag(out, 70, "2" if definition.constant else "0")
            if paragraph:
                put_tag(out, 71, "4")
                put_tag(out, 101, "Embedded Object")
                _put_point(out, 10, block.base)
                put_number(out, 40, 1.0)
                put_tag(out, 1, _paragraph_code(definition.value))
        _put_entities(out, drawing, block.entities, references, owner)
        _put_views(out, block.viewports, owner, layers, references)
        _entity_start(out, "ENDBLK", references.allocate(), owner, "0")
        put_tag(out, 100, "AcDbBlockEnd")
    put_tag(out, 0, "ENDSEC")
    put_tag(out, 0, "SECTION")
    put_tag(out, 2, "ENTITIES")
    _put_entities(out, drawing, drawing.entities, references, model)
    _put_entities(out, drawing, drawing.paper, references, paper, True)
    _put_views(out, drawing.viewports, paper, layers, references)
    put_tag(out, 0, "ENDSEC")
    references.layer_handles = layers^
    return out^
