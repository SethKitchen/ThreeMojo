# Drafting

`extensions/drafting/` holds two-dimensional drawings and exchanges them as DXF files. A drawing has layers, blocks and entities: points, lines, circles, arcs, ellipses, splines, polylines, text, hatches and inserts of blocks. It turns a drawing into straight strokes, and the strokes into a geometry of line segments that a `Line` draws. It reads the attributes of inserts and counts inserts by their attribute values. It reads a dimension as an insert of the block that holds its lines, arrows and text.

The code follows the published DXF, DWG and SAT format specifications.

## Modules

| Module | What it gives |
|---|---|
| `ids` | `LayerId`, `BlockId`, `LineTypeId`, `TextStyleId`, `TextAnchor`, `EntityKind`, `DrawingUnit`, `unit_from_code`, `unit_code`, `require_layer`, `require_block`, `require_text_style`, `require_entity_kind`, `require_drawing_unit`, `valid_lineweight` and `lineweight_from_index` |
| `tags` | `DxfTag`, `dxf_tags`, `is_binary_dxf`, `binary_dxf_tags`, `tag_number`, `tag_integer`, `put_tag` and `put_number` |
| `drawing` | `Drawing`, `Layer`, `LineType`, `LineMark`, `TextStyle`, `PatternLine`, `Viewport`, `Block`, `Entity`, `Attribute`, `AttributeDefinition`, `ParagraphLetter`, the entity builders, `helix_polyline`, `leader_arrow`, `plain_text`, `paragraph_height`, `paragraph_color`, `paragraph_font`, `paragraph_letters`, `tolerance_text`, `clip_outline`, `underlay_mark`, `ocs_to_wcs`, `apply_text_size`, `apply_polyline_width`, `apply_spline_tolerances`, `parse_dxf`, `parse_dxf_bytes`, `read_dxf` and `write_dxf` |
| `curves` | `curve_point`, `turn_between`, `fit_curve`, `FitCurve`, `polar_parameter`, `loop_arc`, `loop_ellipse`, `loop_curve`, `ELLIPSE_CHORDS` and `SPAN_CHORDS` |
| `strokes` | `Stroke`, `Placement`, `insert_placement`, `identity_placement`, `dashed_strokes`, `pattern_strokes`, `chord_count`, `spline_point`, `drawing_strokes`, `entity_strokes`, `entity_chain`, `drawn_color`, `drawn_weight`, `is_hidden` and `INSERT_DEPTH` |
| `dwg` | `parse_dwg_sections`, `read_dwg_sections`, `DwgSections`, `DwgSection`, `dwg_version`, `dwg_file_header` and `dwg_decompress` |
| `dwg_2007` | `dwg_r2007_header`, `dwg_r2007_sections`, `dwg_r2007_system`, `dwg_r2007_payload` and `dwg_r2007_decompress` |
| `dwg_objects` | `read_dwg`, `dwg_drawing`, `dwg_unit`, `dwg_line_scale`, `dwg_classes`, `dwg_object_map`, `open_object`, `entity_head`, `BitCursor` and the `take_` readers |
| `dwg_export` | `DwgExtendedSummary`, `DwgObjectIndex`, `decode_dwg_header_from_sections`, `read_dwg_header_summary`, `write_dwg_header_dxf`, `read_dwg_root_dictionary_from_sections`, `inspect_dwg_bytes`, `inspect_dwg_file` and `export_dwg_extended_dxf` |
| `modeler` | `plain_sat`, `sat_entities`, `sab_entities`, `modeler_entities`, `model_projection` and `unchanged_model` |
| `mesh` | `MeshTopology`, `mesh_vertices` and `set_mesh_vertex` |
| `composite` | `CompositeRecord`, `CompositeCatalog`, `CompositeStyle`, `multiline_cuts` and `multiline_segments` |
| `acds` | `model_streams`, `model_handle`, `ModelerStream` and `DataSection` |
| `text` | `text_strokes`, `drawing_text_strokes`, `capital_height` and `LINE_STEP` |
| `references` | `ReferenceObjects` for DXF definition dictionaries and image reactors |
| `raster` | `RasterPicture`, `decode_raster_picture`, `read_raster_picture` and `drawing_raster_pictures` |
| `underlay` | `UnderlayPage`, `UnderlayImage`, `decode_pdf_page`, `decode_dwfx_page`, `decode_dwf_w2d_page`, `decode_dgn_v7_page`, `decode_dgn_v8_page`, `read_underlay_page` and `drawing_underlay_strokes` |
| `dwf_w2d`, `dgn_v8` | `decode_w2d_strokes`, `cfbf_read_streams` and `decode_dgn_v8_strokes` |
| `sheet` | `sheet_strokes`, `block_sheet_strokes`, `viewport_placement`, `clipped_strokes` and `clipped_polygon` |
| `extract` | `extract_rows`, `ExtractRow` and `attribute_text` |
| `edit` | `move_placement`, `turn_placement`, `scale_placement`, `mirror_placement` and `placed_entity` |
| `crossing` | `crossings`, `trim_line`, `extend_line`, `line_meeting`, `along_line`, `flat_distance` and `require_line` |
| `construct` | `offset_entity`, `fillet_lines`, `chamfer_lines`, `Corner`, `exploded_polyline`, `grid_array`, `polar_array`, `entity_length` and `polyline_area` |
| `geometry` | `strokes_geometry`, `unit_length`, `index_color` and `METER64` |
| `dwg_stream` | `MlTag`, `MlTags`, `MlDecoder`, `RootDictionary`, `DictEntry`, `DictSubset`, `OwnedXrecord`, `skip_xdata`, `object_header`, `object_prefix`, `record_strings`, `decode_dictionary_owned`, `decode_root_dictionary`, `read_xrecord_tags`, `utf16_units_to_string`, `hex_upper` and `bytes_to_hex_upper` |
| `header` | `DwgHeaderMetadata`, `decode_dwg_header_metadata`, `emit_fillmode`, `emit_display_units`, `emit_header_units`, `emit_current_material` and `write_dxf_header_section` |
| `shx` | `shx_indexed_name`, `path_leaf`, `read_drawing_font`, `resolve_shape_name`, `ShxGlyphMetrics`, `ShxMetricsFont`, `ShxSegment`, `open_shx_metrics`, `measure_shx_glyph`, `shx_named_glyph` and `shx_glyph_strokes` |
| `font_metrics` | `TtfGlyphMetrics`, `TtfMetricsFont`, `open_ttf_metrics`, `FcfFontCache`, `fcf_run_width`, `fcf_cell_width` and `fcf_longitudinal_extent` |
| `mline` | `MlineElement`, `MlineStyle`, `MlinePayload`, `decode_ltype_control`, `decode_mline_style` and `decode_mline_payload` |
| `field` | `FieldEntry`, `FieldLink`, `FieldReservation` and `decode_field_payload` |
| `material` | `MaterialXrecord`, `MaterialRecord`, `MaterialCatalog`, `decode_material_dictionary`, `decode_material_eed`, `decode_material` and `decode_material_xrecord` |
| `layout` | `LayoutPayload`, `ViewportPayload`, `NamedViewPayload`, `decode_layout`, `decode_viewport_payload`, `decode_named_view`, `decode_vport_record` and `validate_sheet_view_xrecord` |
| `mleader` | `MLeaderPayload`, `decode_mleader` and `decode_mleader_style` |
| `table` | `TablePayload`, `decode_table_cell`, `decode_table_rules`, `decode_table_style_legacy` and `decode_inline_table` |
| `table_linked` | `LinkedFormat`, `LinkedBorder`, `LinkedStyle`, `LinkedCell`, `LinkedTablePayload`, `read_linked_format`, `read_linked_style`, `project_linked_cell`, `read_linked_table_stream`, `decode_modern_table`, `decode_table_roundtrip_xrecord` and `decode_table_geometry` |
| `hatch_assoc` | `HatchPoint2`, `HatchSplineEdge`, `HatchEdge`, `HatchPath`, `HatchPatternLine`, `GradientStop`, `GradientAciHint`, `HatchPayload`, `decode_hatch_payload` and `write_hatch_dxf` |
| `constraints` | `ConstraintDependency`, `ConstraintNode`, `AssocItemMeta`, `constraint_class_name`, `parse_constraint_class_name`, `is_geometry_node`, `is_assoc_record_complete`, `decode_constraint_group_v2`, `decode_assoc_support`, `decode_assoc_action`, `decode_assoc_network` and `decode_assoc_dependency` |
| `dynamic` | `DynNodeLink`, `DynObject`, `is_dynamic_app_name`, `decode_dynamic_xdata`, `decode_eval_expr`, `decode_block_element`, `decode_lookup_parameter`, `decode_lookup_action`, `decode_polar_or_xy_parameter`, `decode_array_or_polar_stretch_action`, `decode_dynamic_parameter` and `decode_dynamic_action` |
| `annotation` | `AnnotationObject`, `AnnotationStore`, `check_annotation_prefix`, `layout_anno_all_visible`, `read_annotative_marker`, `visualstyle_rgb_aci`, `read_visualstyle_cmc`, `validate_viewport_scale_xrecord`, `read_visualstyle` and `decode_group_record` |
| `annotation_ext` | `decode_detailviewstyle`, `decode_sectionviewstyle`, `append_solid_history_hex_chunks`, `decode_sh_history`, `decode_sh_graph`, `decode_sh_node` and `decode_dimassoc` |

## Read a drawing

```mojo
from extensions.drafting.drawing import read_dxf

var drawing = read_dxf("plan.dxf")
print(len(drawing.entities), "entities,", drawing.skipped, "skipped")
```

`parse_dxf` reads the `LAYER`, `STYLE`, `DIMSTYLE` and `BLOCK_RECORD` tables, the `BLOCKS` section and the `ENTITIES` section. It reads the drawing unit from the `$INSUNITS` variable of the `HEADER` section. It counts each entity that it does not keep in `Drawing.skipped`.

`read_dxf` reads a text file or a binary DXF file. A binary file starts with the standard 22-byte binary DXF sentinel. `parse_dxf_bytes` reads the same two forms from bytes. `binary_dxf_tags` returns the tags of a binary file. A group code tells the type of the value that follows it.

The two readers keep these records:

| Record | What it becomes |
|---|---|
| `POINT`, `LINE`, `RAY`, `XLINE`, `CIRCLE`, `ARC`, `ELLIPSE` | The same shape. A point is drawn from `$PDMODE` and `$PDSIZE`. The readers keep the thickness of group 39. |
| `SPLINE` | A spline. Fit points with no control points become the cubic spline through them, from `fit_curve`. A fit of degree one becomes the linear spline through the points. A closed fit returns to its first point. The reader keeps the knot tolerance, the control-point tolerance and the fit tolerance. |
| `LWPOLYLINE`, `POLYLINE` with its `VERTEX` records | A polyline. Planar lightweight paths keep their elevation, bulges, widths, vertex identifiers and line type generation flag. |
| Polyface `POLYLINE`, `MESH` | A filled outline for each face. The first outline holds the indexed mesh. The writer keeps shared vertices, face order, edges, creases and the hidden edges of a polyface. |
| `MLINE` | One path per element. The strokes omit gaps in the element. The native record keeps the miter directions and line and fill parameters. |
| `SOLID`, `TRACE`, `3DFACE` | A filled closed polyline. A `3DFACE` keeps the flags of its invisible edges. |
| `IMAGE`, `WIPEOUT` | The outline and the pixel frame. An image keeps the file path of its definition. |
| `TOLERANCE` | A text. `%%v` becomes a bar, and `^J` becomes a line break. |
| `SHAPE` | A text of the shape name. A DWG file gives the shape index. The reader marks it as a shape. |
| `HELIX` | The spline of its spline data, or a polyline along the helix. |
| `3DSOLID`, `REGION`, `BODY` | One polyline for each edge. The first edge keeps the source model when the stream is binary. |
| `PDFUNDERLAY`, `DWFUNDERLAY`, `DGNUNDERLAY` | A point or an outline with the source file, page, insertion frame and local clip. |
| `LEADER` | An open polyline, and a filled closed triangle when the arrowhead is on |
| `MULTILEADER` | An open polyline for each leader line, a filled closed triangle when the arrow size is above zero, a text, or an insert with its attributes when the content is a block |
| `HATCH` | A hatch |
| `VIEWPORT` | A `Viewport` of its sheet |
| `TEXT`, `MTEXT` | A text. `plain_text` removes the format codes of a paragraph. The reader keeps those codes. When every letter has one height, the text takes that height. When every letter has one color, the text takes that color. When every letter has one font, the text takes that font. A `TEXT` keeps the backward and upside-down flags of group 71. |
| `INSERT` | An insert with its attributes. An attribute can keep a paragraph from an embedded `MTEXT`. An attribute keeps its invisible flag. |
| `DIMENSION`, `ACAD_TABLE` | An insert of the block that holds its lines and text. A dimension keeps its definition points, its style, its type and its measurement. |

`write_dxf` writes text of more than one line as an `MTEXT`. It writes an attribute of more than one line with an embedded `MTEXT`. It writes a filled face as a `SOLID`, a `TRACE` or a `3DFACE`. It writes a detached arrow as a `SOLID`.

## Annotations and multilines

The drawing exposes the parts of an annotation for drawing and editing. `Entity.composite` on the first part holds the native subclass fields. `Entity.part` gives the position in the group, starting at one.

For DXF input, the writer can keep `LEADER`, `MULTILEADER`, `TOLERANCE`, `ACAD_TABLE` and `MLINE` records. It checks the geometry, text and style of each part. It maps references to the output styles, blocks and labels. The extended DWG exporter uses the decoded tables and multileaders.

Keep the parts together in source order. If a part changes or a required pointer has no target, the writer uses the separate parts. An edit to a leader line cannot restore the old line on export. The writer does not retain arbitrary extension dictionaries or proxy graphics.

For an `MLINE`, the first distance of group 41 locates the element on its miter. The other distances mark visible intervals on the segment. `drawing_strokes` draws those intervals. The reader keeps group 42 fill parameters for export but does not draw the fill.

## Images and underlays

`Entity.attachment` holds the source frame. `Entity.text` holds the file path and `Entity.page` holds the underlay page. `write_dxf` writes reference records and their definitions. It does not embed the external files.

```mojo
from extensions.drafting.underlay import drawing_underlay_strokes
from extensions.drafting.raster import drawing_raster_pictures

var lines = drawing_underlay_strokes(drawing, "plan.dxf")
var pictures = drawing_raster_pictures(drawing, "plan.dxf")
var paper_lines = drawing_underlay_strokes(drawing, "plan.dxf", paper=True)
```

The readers search beside the drawing and then in `resource_dirs`. They skip missing files. Use these functions with trusted drawing paths. The default space is the model. Set `paper=True` for references on the active sheet.

`attachment_instances` follows visible inserts and grids. An unused block adds no copies. The underlay reader cuts strokes in the page plane. It then applies the page scale, rotation, insertion point, normal and parent inserts. A clip does not resize a page.

`RasterPicture.corners` gives the full image frame. `bounds` gives the displayed outline and `inverted` identifies an inverse clip. The pixels remain in the original image. The reader accepts PNG, JPEG, WebP, TGA, TIFF and BMP. BMP decoding includes bit masks and four-bit and eight-bit run lengths.

The PDF reader handles Flate, ASCII85 and ASCII hex filters in sequence. It reads object streams, cross-reference stream roots and nested forms. All content streams of a page share one graphics state. Supply `font` for text outlines. `UnderlayPage.images` holds image objects in page coordinates.

The DWFx reader uses XPS fixed pages. The W2D reader accepts separate streams and ZIP packages. A number selects a sheet in archive order, starting at one. A name selects the first matching path. The DGN readers cover a subset of V7 records and V8 compound streams.

## Hatches

A hatch is the area inside one or more closed loops. `Entity.points` holds the vertices of all the loops, and `Entity.loops` holds the vertex count of each loop. Each vertex has a bulge, as a polyline vertex has. `Entity.text` is the name of the pattern, and `Entity.closed` tells whether the fill is solid.

A file can give a loop as edges. The readers turn each edge into vertices. A line and an arc keep their shape. An arc of an ellipse becomes 32 chords for a full turn. A spline becomes 8 chords for each knot span. `write_dxf` writes each loop as vertices with bulges.

`Entity.pattern` holds the lines of the pattern. Each `PatternLine` is a family of parallel lines: an angle, a base point, the step from one line to the next, and dashes. `drawing_strokes` gives the strokes of the loops and of the pattern lines inside them. A loop inside a loop is a hole. `Entity.hatch_style` is 0 for odd parity, 1 for the outermost area, and 2 to ignore inner loops.

The readers keep the colors, the angle and the name of a gradient. They keep the seed points. A solid hatch gets fill lines. The step of those lines is the sagitta. Fill lines are left out when `Drawing.fill_mode` is off.

## Build and write a drawing

```mojo
from extensions.drafting.drawing import Drawing, line_entity, write_dxf
from extensions.sdf.vector import v3

var drawing = Drawing()
var walls = drawing.layer("Walls")
drawing.add(line_entity(walls, v3(0.0, 0.0, 0.0), v3(4.0, 0.0, 0.0)))
var text = write_dxf(drawing)
```

`write_dxf` normally writes an `AC1032` header and a handle seed. Each entity has an owner and subclass markers. A lightweight path with one elevation stays an `LWPOLYLINE`. The writer uses `POLYLINE`, `VERTEX` and `SEQEND` for other paths. It writes definitions and layout links in `OBJECTS`.

`Drawing.dimension_styles` keeps the name, text height, arrow size and scale of each dimension style. A scale of zero stays zero. `Drawing.layouts` keeps the DXF tab name, order and flags by block record name. Use upper case for the keys of both dictionaries.

## Edit a mesh

The readers keep the control mesh before subdivision. `Entity.mesh` holds the vertex table and face indices on the first face. `Entity.mesh_face` gives the position of each face, starting at one. The indices in `MeshTopology.faces` and `MeshTopology.edges` start at zero.

`set_mesh_vertex` moves a vertex on every face that uses it. A different vertex at the same coordinates stays in place. The first index below selects the first face in the entity list. The second selects the vertex.

```mojo
from extensions.drafting.mesh import mesh_vertices, set_mesh_vertex
from extensions.sdf.vector import v3

set_mesh_vertex(drawing.entities, first, 2, v3(4, 3, 1))
var current = mesh_vertices(drawing.entities, first)
```

Keep the faces together and in order. If a shared point has conflicting coordinates, `mesh_vertices` returns none. A missing face or a separate face style also breaks the group. The writer then exports separate faces. A face with more than four corners becomes a single-face `MESH`.

The writer uses signed vertex indices for hidden polyface edges. For `MESH`, it keeps the blend flag, subdivision level, ordered edge pairs and crease values. It does not keep individual surface property overrides.

## Solids, regions and bodies

The drawing exposes the edges of a model as polylines. A retained model has one `ModelerStream` on its first edge. `Entity.modeler_edge` starts at one and increases with each edge. An ordinary entity has zero in this field.

An older DXF can store SAT text in groups 1 and 3. Group 3 continues the preceding line. For a drawing with retained SAT text and no SAB models, `write_dxf` selects `AC1024`. It keeps the original text fields. It does not convert SAT to SAB.

The DXF reader links `ASM_Data` in `ACDSDATA` to the owner by handle. It checks the byte count across all chunks. The DWG reader accepts inline streams, stored records and consecutive blob pages.

`write_dxf` compares the current edges with a new projection of the source bytes. If the edges match and have one style, the writer emits the original model type and bytes. The writer uses the output handle for the link. It does not rebuild a solid from edited edges.

If a point changes, an edge disappears or one edge has a different style, the writer exports the individual polylines. Straight edges with nonzero world heights use 3D vertices. The other models keep their own data.

## Check an export

Run the command from the repository root. Use a new output name. The command refuses an existing destination. Omit the destination to write DXF text to standard output. The command does not open the external files of the drawing.

```bash
mojo run --num-threads 1 -I . tools/drafting_dxf.mojo plan.dwg exported.dxf
mojo run --num-threads 1 -I . tools/drafting_dxf.mojo plan.dxf roundtrip.dxf
```

The command uses the extended exporter for DWG and the drawing writer for DXF.

Set `THREEMOJO_DRAFTING_FIXTURES` to an external drawing fixture directory to run optional corpus checks. Without this setting, those checks are skipped. A configured path with a missing sample fails the test.

Set `THREEMOJO_DGN_SEEDS` to the directory of the four V8 seed files to check compound streams.

## Edit a drawing

A `Placement` moves, turns, scales or mirrors an entity. `then` joins two placements.

```mojo
from extensions.drafting.construct import fillet_lines, offset_entity
from extensions.drafting.crossing import extend_line, trim_line
from extensions.drafting.edit import placed_entity, turn_placement

var turned = placed_entity(entity, turn_placement(center, angle))
var parallel = offset_entity(wall, 0.2)
var rest = trim_line(wall, cutter, pick)
var corner = fillet_lines(wall, other, 0.5)
```

Each function returns new entities and does not change the drawing. `placed_entity` refuses a placement that does not keep shapes. A mirror keeps text readable unless `mirr_text` is set.

| Function | What it does |
|---|---|
| `crossings` | Returns the points where two lines, circles or arcs meet |
| `trim_line` | Removes the part of a line near the picked point |
| `extend_line` | Moves the nearer end of a line to another entity |
| `offset_entity` | Moves a line or a polyline to its left side, or makes a circle or an arc larger |
| `fillet_lines` | Joins two lines with an arc |
| `chamfer_lines` | Joins two lines with a straight cut |
| `exploded_polyline` | Returns the lines and arcs of a polyline |
| `grid_array`, `polar_array` | Return copies in a pattern |
| `entity_length`, `polyline_area` | Measure |

## Colors

`Entity.color` is a color index from 1 to 255. `LAYER_COLOR` gives an entity the color of its layer. `BLOCK_COLOR` gives an entity of a block the color of the insert that places the block. `drawing_strokes` finds the color of each stroke and stores it in `Stroke.color`.

`Entity.rgb` and `Layer.rgb` keep a true color of group 420. `Entity.color_name` and `Layer.color_name` keep a named color of group 430. A DWG file keeps the same names from its color book records. The strokes use the true color when it is present.

`Entity.transparency` keeps group 440. Minus one means the transparency of the layer. The value `16777216` is the transparency of the block. A value with the high byte `2` keeps an alpha in the low byte.

## Extrusion

A circle, an arc, a text, an insert, a hatch, a solid, a trace and a two-dimensional polyline keep their points in an object plane. `Entity.extrusion` is the direction of that plane. The default is `(0, 0, 1)`. `ocs_to_wcs` turns a point of the object plane into world coordinates. It uses the arbitrary axis algorithm of the DXF reference. `drawing_strokes` and `drawing_text_strokes` draw those points in world coordinates.

A line, a point, an ellipse, a spline and a three-dimensional polyline keep world coordinates. Their extrusion stays `(0, 0, 1)`.

## Lineweights

`Entity.line_weight` is hundredths of a millimeter. `LAYER_WEIGHT` takes the lineweight of the layer. `BLOCK_WEIGHT` takes the lineweight of the insert that places the block. `DEFAULT_WEIGHT` is the default of the drawing. A layer uses `DEFAULT_WEIGHT` when the file gives none. `valid_lineweight` tells whether a value is one of those, or one of the 24 standard widths from 0 to 211.

## Text styles

`Drawing.styles` holds the text styles. The first is `Standard`. A text names its style by `Entity.style`. A `TEXT` or an `MTEXT` that gives no width of its own takes the width of its style. A `TEXT` that gives no oblique angle takes the slant of its style.

`drawing_text_strokes` slants each character by `Entity.oblique`. The readers keep the font file name. The caller gives one font. The caller can also give more fonts by name. A letter then uses the font of its name.

## Line types

A `LineType` has a name and a pattern. In a pattern, a number above zero is a dash, a number below zero is a gap, and zero is a dot. `Drawing.line_type` returns the id of a name.

```mojo
var dashed = drawing.line_type("Dashed")
drawing.line_types[dashed.value].pattern = [0.5, -0.25]
drawing.layers[walls.value].line_type = dashed
```

An entity takes the line type of its layer when its `line_type` is `LAYER_LINE`. `BLOCK_LINE` takes the line type of the insert that places the block. `SOLID_LINE` has no gaps. `Drawing.line_scale` and `Entity.line_scale` multiply the pattern.

A line type can hold a shape or a text in a part of its pattern. `LineType.marks` holds those marks. `drawing_text_strokes` draws the text of a mark. When a shape file is given, it draws the shape of a mark.

`drawing_strokes` cuts the strokes of an entity into dashes with `dashed_strokes`. An entity that needs more than 20000 parts is drawn without gaps.

## Model space and paper space

`Drawing.entities` holds the model. `Drawing.paper` holds the entities of the sheet, such as a border. `drawing_strokes` draws the model only.

A `Viewport` is a rectangle on a sheet that shows a part of the model at a scale. `Drawing.viewports` holds those of the paper space. A file with more than one sheet keeps each other sheet in a block, such as `*Paper_Space0`, and `Block.viewports` holds its viewports.

```mojo
from extensions.drafting.sheet import sheet_strokes

var sheet = sheet_strokes(drawing, 0.01)
```

`sheet_strokes` returns the strokes of the sheet, and those of the model in each viewport, cut at its sides. `block_sheet_strokes` does the same for a sheet in a block. A viewport that does not look from above shows nothing. `Viewport.frozen` holds the layers that the viewport does not show. `Viewport.clip` holds the polygon of a viewport that is not a rectangle.

## Layers that are not drawn

An entity is not drawn when its layer is `off` or `frozen`. The entities of a block have layers of their own, so an insert on a layer that is off still shows its block. An insert on a frozen layer does not.

A viewport can freeze more layers. `sheet_strokes` does not draw those layers in that viewport. A viewport whose clip has three points or more cuts the model at that polygon.

## Turn a drawing into strokes

```mojo
from extensions.drafting.strokes import drawing_strokes

var strokes = drawing_strokes(drawing, 0.01)
```

`drawing_strokes` returns straight segments. The second argument is the sagitta: the largest distance from a chord to its arc.

- A circle, an arc, an ellipse and a bulged polyline segment become chords.
- A spline is cut until no part of it is farther than the sagitta from its chord. `spline_point` returns the point of a spline at one parameter.
- A hatch gives the strokes of its loops and of its pattern lines.
- An insert gives the strokes of its block at the insert's place, scale and rotation. A block can hold inserts of other blocks, to a depth of 16.
- Text gives no strokes. A ray and an endless line give none, because they have no last point.

## Draw the text

```mojo
from extensions.drafting.text import drawing_text_strokes
from loaders.ttf import read_ttf

var font = read_ttf("my_font.ttf")
strokes.extend(drawing_text_strokes(drawing, font))
```

`drawing_text_strokes` returns the outlines of the characters of all the text in the model space. It includes the text inside blocks and the attributes of inserts. `text_strokes` returns those of one text.

You must give the font. A drawing names fonts, but the module does not look for them. You can give more fonts by name. A letter then uses the font of its name. A name that is not in that list uses the first font.

The height of a text is the height of a capital letter. `Entity.anchor` tells which place of a text is at its point. A line that is wider than `Entity.wrap` breaks at a space.

## Count inserts by attribute

```mojo
from extensions.drafting.extract import extract_rows

var tags: List[String] = ["WIDTH", "COST"]
var rows = extract_rows(drawing, tags, True)
```

`extract_rows` makes a table of the inserts that have every requested tag. Each row is one block and one set of values, with a count. An attribute on the insert wins, also when its text is empty. Without one, a constant definition on the block gives the value. Tags are compared without case. The last argument also counts the inserts inside placed blocks.

`parse_dxf` reads the `ATTRIB` records after an `INSERT` and the `ATTDEF` records of a block. `write_dxf` writes them back.

## Draw the strokes

```mojo
from extensions.drafting.geometry import strokes_geometry, unit_length

var geometry = strokes_geometry(strokes, drawing, unit_length(drawing.unit))
```

`strokes_geometry` returns a `BufferGeometry` with two points for each stroke. Positions are in meters. Store the geometry and bind it to a `Line` with the `SEGMENTS` mode.

Each point has the color of its stroke. The color indices from 1 to 6 are red, yellow, green, cyan, blue and magenta. The indices from 10 to 249 are 24 hues of ten shades, and those from 250 are grays.

`unit_length` refuses a drawing that has no unit. Give `strokes_geometry` a length of your own for such a drawing.

## Read a DWG file

```mojo
from extensions.drafting.dwg_objects import read_dwg

var drawing = read_dwg("plan.dwg")
```

`read_dwg` reads an `AC1012`, `AC1014`, `AC1015`, `AC1018`, `AC1021`, `AC1024`, `AC1027` or `AC1032` file into a `Drawing`. It keeps the same records as `parse_dxf`. It also reads the attributes that an insert owns and the attribute definitions of a block.

- An entity of the model space goes to `Drawing.entities`.
- An entity of the paper space goes to `Drawing.paper`.
- An entity of a block goes to that block.
- `Drawing.skipped` counts the records that could not be read.

`dwg_unit` reads the drawing unit from the header section. `dwg_classes` returns the names that the file gives to its type numbers from 500. The reader finds a table, a multileader, a mesh and a helix by their names. A block without a name of its own gets its whole name, such as `*D7`, from the `BLOCK` entity that it owns.

The reader works in two steps. First, `read_dwg_sections` reads the sections. An `AC1012`, `AC1014` or `AC1015` file names its sections with a table of places. An `AC1021` file uses Reed-Solomon pages, and `dwg_r2007_sections` reads them. Other later versions use `dwg_decompress` for a compressed page.

Then `dwg_drawing` reads the handle map and each object record, bit by bit. An `AC1012` or `AC1014` record uses the layouts of those versions. A hatch of a version before `AC1018` has no gradient colors. An `MTEXT` of a version before `AC1021` has no rectangle height. A block header of a version before `AC1018` has no owned-object count.

An attribute of a version before `AC1024` has no version byte. A multileader of a version before `AC1024` has no version either. An `AC1032` attribute whose kind is above one holds a paragraph. That paragraph is an `MTEXT` that starts at its entity mode.

## Units

Coordinates are in drawing units. `Drawing.unit` is the length of one unit: an inch, a foot, a millimeter, a centimeter or a meter. It is `UNITLESS` when the file gives none. Angles are `Angle64` values. A bulge is the tangent of a quarter of the angle that an arc segment turns through.

## Limits

- The DWG reader reads an `AC1012` file and each later version that the list above names. It does not read a version before `AC1012`. It does not read an encrypted section.
- The DWG reader does not read any entity type that the list above does not name. An attribute can keep a paragraph. The readers keep a `HELIX` as the spline of its spline data.
- The readers skip a model with no readable edges. When a drawing mixes SAT and SAB, the writer uses `AC1032` and exports the SAT edges as polylines. Model preservation does not include the construction history.
- The reader reads fifteen header variables, `$INSUNITS`, `$LTSCALE`, `$CELTSCALE`, `$LWDEFAULT`, `$DIMTXT`, `$DIMSCALE`, `$FILLMODE`, `$TEXTSIZE`, `$PDMODE`, `$PDSIZE`, `$ATTMODE`, `$QTEXTMODE`, `$MIRRTEXT`, `$SPLFRAME` and `$PLINEGEN`.
- When `$FILLMODE` is off, `drawing_strokes` draws outlines and does not fill. A text with no height takes `$TEXTSIZE`. A point takes `$PDMODE` and `$PDSIZE`. When `$PDSIZE` is zero and the mark needs a size, the mark uses one drawing unit. A negative `$PDSIZE` uses its absolute value.
- When `$QTEXTMODE` is on, `drawing_text_strokes` draws a box in place of each text. When `$MIRRTEXT` is on, a mirror reverses the letters of a text. When `$SPLFRAME` is on, `drawing_strokes` draws the invisible edges of a `3DFACE` and of a mesh face.
- A spline that has only fit points becomes the cubic spline through them. The readers keep its fit tolerance. The curve still passes through the fit points. A fit of degree two becomes the cubic through the same points. A closed fit with no end tangents uses one tangent at the join.
- A solid, a trace, a face and a mesh face become filled outlines. When `$SPLFRAME` is off, `drawing_strokes` leaves out an invisible edge of a `3DFACE` or of a mesh face.
- The readers keep a helix as a spline or as a polyline. They do not draw a helix control polygon. A mesh stays unsmoothed.
- A wipeout keeps an outline. It does not hide strokes. The raster reader returns pixels, not a rendered sheet. The page reader uses native coordinates before the reference transform. It does not select individual models in a V8 file.
- A leader uses the arrow size of its dimension style. Without a size, it uses the text box height or one eighth of the first segment. A DWG file of 2010 or later does not store that text box.
- A multileader keeps a filled triangle on each leader line when its arrow size is above zero. Block content becomes an insert with attributes. A shape uses its name unless a shape file supplies its glyph. A tolerance uses the text height of its dimension style.
- A dimension becomes an insert of its block. The readers keep its definition points, its style, its type and its measurement. `write_dxf` writes it as a `DIMENSION`.
- A pattern family that needs more than 100000 lines or dashes is not drawn.
- The readers keep the format codes of an `MTEXT`. `drawing_text_strokes` draws each letter with its height, its color and its font. A letter whose font is not in the named list uses the first font.
- An extraction reads the stored text of an attribute. It does not evaluate fields or formulas.
- The readers keep a true color of group 420, a named color of group 430, and a transparency of group 440.
- A trim and an extension change lines only. A corner joins lines only. An offset does not read a polyline with bulges.
- The readers keep the shapes and the text inside a line type. `drawing_text_strokes` draws that text. When a shape file is given, it draws that shape.
- A pattern starts at the start of an entity. It is not stretched to end on a dash. A polyline whose line type generation is off starts and ends each segment with a dash. When the flag is on, the pattern goes on around the vertices.
- The readers keep the lineweight of group 370. `drawing_strokes` puts that width on each stroke, in hundredths of a millimeter. They keep text styles, the width and the slant of a style, and the font file name. They keep the layers that one viewport freezes. They keep a viewport clip that is not a rectangle.
- A file can have more than one sheet. The DWG reader keeps the active sheet in `Drawing.paper` and each other sheet in a block.
- `drawing_strokes` does not draw text. `drawing_text_strokes` draws all text with the font that the caller gives. It uses the width and the slant of the text. It draws each letter of a paragraph with the height, the color and the font of that letter. It draws an attribute from `$ATTMODE` and from the invisible flag of that attribute. When `$QTEXTMODE` is on, it draws a box in place of the text. It draws a backward text and an upside-down text from those flags.
- The readers keep the thickness of group 39. `drawing_strokes` draws the entity and the same strokes moved by that thickness along the extrusion. It also draws a stroke from each end to that copy.
- The writer assigns new handles where necessary. It does not reproduce all object metadata, plot settings or dimension style properties.
