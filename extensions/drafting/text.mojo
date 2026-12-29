# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Turn the text of a drawing into strokes with a font.

`text_strokes` returns the outlines of the characters of one text.
`drawing_text_strokes` returns those of a whole drawing, with the text
inside its blocks and the attributes of its inserts. An attribute that
`$ATTMODE` hides gives no strokes. When `Drawing.qtext_mode` is on,
each text becomes a box. A paragraph draws each letter with its own
height, color and font. A shape draws its glyph when a shape file is given.
The caller gives the
font: `read_font` and `read_ttf` of the `loaders` package read one. A
drawing names fonts. The caller can give those fonts by name. This
module does not look for font files.

The height of a text is the height of a capital letter. So a character
is scaled by the height divided by the top of the font's `H`, or of its
`A` when it has no `H`. `Entity.scale.x` is the width of the characters.
`Entity.oblique` slants them. The lines of a paragraph are five thirds of the
height apart. A line that is wider than `Entity.wrap` breaks at a space.
"""

from extensions.drafting.drawing import (
    Drawing,
    Entity,
    LineMark,
    ParagraphLetter,
    ocs_to_wcs,
    paragraph_letters,
    text_entity,
)
from extensions.drafting.ids import (
    BASELINE_ANCHOR,
    BLOCK_LINE,
    HATCH_ENTITY,
    INSERT_ENTITY,
    LAYER_LINE,
    POINT_ENTITY,
    POLYLINE_ENTITY,
    SOLID_LINE,
    TEXT_ENTITY,
    LineTypeId,
    require_text_anchor,
)
from extensions.drafting.shx import (
    ShxMetricsFont,
    ShxSegment,
    open_shx_metrics,
    shx_glyph_strokes,
    shx_named_glyph,
)
from extensions.drafting.strokes import (
    INSERT_DEPTH,
    Placement,
    Stroke,
    drawn_color,
    drawn_weight,
    grid_moves,
    is_hidden,
    identity_placement,
    entity_chain,
    insert_placement,
)
from extensions.sdf.vector import V3, v3
from loaders.font import Font, LINE_TO, MOVE_TO, QUADRATIC_TO
from std.math import atan2, sqrt, tan
from units.si import Angle64, DEGREE64, RADIAN

# The distance between two baselines, divided by the text height.
comptime LINE_STEP = 5.0 / 3.0


def capital_height(font: Font) raises -> Float64:
    """Return the height of a capital letter of a font.

    Args:
        font: The font.

    Returns:
        The top of `H`, or of `A` when the font has no `H`, in font units.

    Raises:
        Error: If the font has neither letter, or the letter has no part
            above the baseline.
    """
    var glyph = font.glyph("H" if font.has_glyph("H") else "A")
    var top = 0.0
    for index in range(len(glyph.steps)):
        ref step = glyph.steps[index]
        var end = step.point(step.verb.point_count() - 1)
        top = max(top, Float64(end.y))
    if not top > 0.0:
        raise Error("The font has no capital letter to measure")
    return top


def _require_fonts(fonts: List[Font], names: List[String]) raises:
    """Refuse a font list whose names do not match."""
    if len(fonts) != len(names):
        raise Error("Each extra font needs a name")


def _font_slot(names: List[String], name: String) -> Int:
    """Return the index of a named font, or minus one."""
    if name == "":
        return -1
    var want = name.upper()
    for index in range(len(names)):
        if names[index].upper() == want:
            return index
    return -1


def _letter_capital(
    font: Font, fonts: List[Font], names: List[String], name: String
) raises -> Float64:
    """Return the capital height of the font of a letter."""
    var slot = _font_slot(names, name)
    if slot >= 0:
        return capital_height(fonts[slot])
    return capital_height(font)


def _letter_advance(
    font: Font,
    fonts: List[Font],
    names: List[String],
    name: String,
    character: String,
) raises -> Float64:
    """Return the advance of a letter in its font."""
    var slot = _font_slot(names, name)
    if slot >= 0:
        return Float64(fonts[slot].glyph(character).advance)
    return Float64(font.glyph(character).advance)


def _letter_outline(
    font: Font,
    fonts: List[Font],
    names: List[String],
    name: String,
    character: String,
    pen: V3,
    wide: Float64,
    high: Float64,
    curve_steps: Int,
    mut out: List[Tuple[V3, V3]],
) raises:
    """Append the outline of a letter in its font."""
    var slot = _font_slot(names, name)
    if slot >= 0:
        _outline(fonts[slot], character, pen, wide, high, curve_steps, out)
        return
    _outline(font, character, pen, wide, high, curve_steps, out)


def _characters(text: String) -> List[String]:
    """Return the characters of a text."""
    var out = List[String]()
    for piece in text.codepoint_slices():
        out.append(String(piece))
    return out^


def _outline(
    font: Font,
    character: String,
    pen: V3,
    wide: Float64,
    high: Float64,
    curve_steps: Int,
    mut out: List[Tuple[V3, V3]],
) raises:
    """Append the segments of one character at a place."""
    var glyph = font.glyph(character)
    var start = pen
    var last = pen
    for index in range(len(glyph.steps)):
        ref step = glyph.steps[index]
        var points = List[V3]()
        for which in range(step.verb.point_count()):  # pragma: no branch
            var p = step.point(which)
            points.append(
                v3(
                    pen.x + Float64(p.x) * wide,
                    pen.y + Float64(p.y) * high,
                    0.0,
                )
            )
        if step.verb == MOVE_TO:
            _join(last, start, out)
            start = points[0]
            last = start
            continue
        var count = 1 if step.verb == LINE_TO else curve_steps
        var from_point = last
        for part in range(1, count + 1):  # pragma: no branch
            var t = Float64(part) / Float64(count)
            var next = _bezier(from_point, points, t)
            _join(last, next, out)
            last = next
    _join(last, start, out)


def _join(a: V3, b: V3, mut out: List[Tuple[V3, V3]]):
    """Append a segment, unless its two ends are at one place."""
    if a.x != b.x or a.y != b.y:
        out.append((a, b))


def _bezier(start: V3, points: List[V3], t: Float64) -> V3:
    """Return a point of a Bezier curve of one, two or three more points."""
    var work: List[V3] = [start]
    for index in range(len(points)):  # pragma: no branch
        work.append(points[index])
    for level in range(len(work) - 1, 0, -1):  # pragma: no branch
        for index in range(level):  # pragma: no branch
            var a = work[index]
            var b = work[index + 1]
            work[index] = v3(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t, 0.0)
    return work[0]


def _letter_lines(entity: Entity, color: Int) -> List[List[ParagraphLetter]]:
    """Return the letters of a text, one list for each line."""
    var letters: List[ParagraphLetter]
    if entity.paragraph != "":
        letters = paragraph_letters(
            entity.paragraph, entity.radius, color, entity.font
        )
    else:
        letters = List[ParagraphLetter]()
        var characters = _characters(entity.text)
        for index in range(len(characters)):
            letters.append(
                ParagraphLetter(
                    characters[index], entity.radius, color, entity.font
                )
            )
    var lines = List[List[ParagraphLetter]]()
    lines.append(List[ParagraphLetter]())
    for index in range(len(letters)):
        if letters[index].character == "\n":
            lines.append(List[ParagraphLetter]())
        else:
            lines[len(lines) - 1].append(letters[index].copy())
    return lines^


def _wrap_letters(
    font: Font,
    fonts: List[Font],
    names: List[String],
    line: List[ParagraphLetter],
    limit: Float64,
    wide: Float64,
) raises -> List[List[ParagraphLetter]]:
    """Return the parts of a letter line that are no wider than a limit."""
    var out = List[List[ParagraphLetter]]()
    var part = List[ParagraphLetter]()
    var width = 0.0
    var space = -1
    var space_width = 0.0
    for index in range(len(line)):  # pragma: no branch
        var capital = _letter_capital(font, fonts, names, line[index].font)
        var high = line[index].height / capital
        width += (
            _letter_advance(
                font, fonts, names, line[index].font, line[index].character
            )
            * high
            * wide
        )
        part.append(line[index].copy())
        if line[index].character == " ":
            space = len(part) - 1
            space_width = width
        elif width > limit and space >= 0:
            out.append(List[ParagraphLetter](part[:space]))
            var rest = List[ParagraphLetter](part[space + 1 :])
            part = rest^
            width -= space_width
            space = -1
    out.append(part^)
    return out^


def text_strokes(
    entity: Entity,
    font: Font,
    curve_steps: Int = 4,
    place: Placement = identity_placement(),
    color: Int = 7,
    fonts: List[Font] = List[Font](),
    names: List[String] = List[String](),
) raises -> List[Stroke]:
    """Return the outlines of the characters of a text.

    Args:
        entity: The text.
        font: The font. A character that it does not have takes its `?`.
        curve_steps: How many strokes each curve of an outline gets.
        place: The placement to apply to the strokes.
        color: The color index of the strokes.
        fonts: Extra fonts, one for each name.
        names: The names of those fonts. A letter uses the font of its
            name. A name that is not in the list uses `font`.

    Returns:
        The strokes, character after character.

    Raises:
        Error: If the entity is not a text, the count is below one, the
            anchor is not valid, the font lists do not match,
            `capital_height` refuses a font, or a font has neither a
            character nor `?`.
    """
    if entity.kind != TEXT_ENTITY:
        raise Error("Only a text has characters")
    if curve_steps < 1:
        raise Error("A curve needs one stroke or more")
    require_text_anchor(entity.anchor)
    _require_fonts(fonts, names)
    _ = capital_height(font)
    var wide = entity.scale.x
    var lines = _letter_lines(entity, color)
    if entity.wrap > 0.0:
        var whole = lines^
        lines = List[List[ParagraphLetter]]()
        for line in range(len(whole)):  # pragma: no branch
            lines.extend(
                _wrap_letters(
                    font, fonts, names, whole[line], entity.wrap, wide
                )
            )
    var step = LINE_STEP * entity.radius
    # The first baseline, from the anchor.
    var y = 0.0
    var side = 0
    var rise = entity.radius
    for line in range(len(lines)):  # pragma: no branch
        for index in range(len(lines[line])):
            if lines[line][index].height > rise:
                rise = lines[line][index].height
    if entity.anchor != BASELINE_ANCHOR:
        side = (entity.anchor.value - 1) % 3
        var row = (entity.anchor.value - 1) // 3
        var tall = rise + step * Float64(len(lines) - 1)
        y = 0.5 * tall * Float64(row) - rise
    var turned = insert_placement(
        v3(0.0, 0.0, 0.0), entity.points[0], v3(1.0, 1.0, 1.0), entity.start
    )
    var out = List[Stroke]()
    for line in range(len(lines)):  # pragma: no branch
        var width = 0.0
        for index in range(len(lines[line])):
            var capital = _letter_capital(
                font, fonts, names, lines[line][index].font
            )
            var high = lines[line][index].height / capital
            width += (
                _letter_advance(
                    font,
                    fonts,
                    names,
                    lines[line][index].font,
                    lines[line][index].character,
                )
                * high
                * wide
            )
        var pen = v3(-0.5 * width * Float64(side), y, 0.0)
        for index in range(len(lines[line])):
            ref letter = lines[line][index]
            var capital = _letter_capital(font, fonts, names, letter.font)
            var high = letter.height / capital
            var segments = List[Tuple[V3, V3]]()
            _letter_outline(
                font,
                fonts,
                names,
                letter.font,
                letter.character,
                pen,
                high * wide,
                high,
                curve_steps,
                segments,
            )
            var slant = tan(entity.oblique.to(RADIAN))
            var sx = -1.0 if entity.backward else 1.0
            var sy = -1.0 if entity.upside_down else 1.0
            for k in range(len(segments)):
                var a = segments[k][0]
                var b = segments[k][1]
                var ax = pen.x + sx * (a.x - pen.x + a.y * slant)
                var bx = pen.x + sx * (b.x - pen.x + b.y * slant)
                out.append(
                    Stroke(
                        turned.apply(v3(ax, sy * a.y, a.z)),
                        turned.apply(v3(bx, sy * b.y, b.z)),
                        entity.layer,
                        letter.color,
                    )
                )
            pen = v3(
                pen.x
                + sx
                * _letter_advance(
                    font, fonts, names, letter.font, letter.character
                )
                * high
                * wide,
                y,
                0.0,
            )
        y -= step
    for stroke in range(len(out)):
        out[stroke].a = place.apply(ocs_to_wcs(out[stroke].a, entity.extrusion))
        out[stroke].b = place.apply(ocs_to_wcs(out[stroke].b, entity.extrusion))
    return out^


def _text_box(
    entity: Entity,
    font: Font,
    place: Placement,
    color: Int,
    fonts: List[Font],
    names: List[String],
) raises -> List[Stroke]:
    """Return the box of a text when quick text is on."""
    require_text_anchor(entity.anchor)
    _ = capital_height(font)
    var wide = entity.scale.x
    var lines = _letter_lines(entity, color)
    if entity.wrap > 0.0:
        var whole = lines^
        lines = List[List[ParagraphLetter]]()
        for line in range(len(whole)):  # pragma: no branch
            lines.extend(
                _wrap_letters(
                    font, fonts, names, whole[line], entity.wrap, wide
                )
            )
    var step = LINE_STEP * entity.radius
    var y = 0.0
    var side = 0
    var rise = entity.radius
    for line in range(len(lines)):  # pragma: no branch
        for index in range(len(lines[line])):
            if lines[line][index].height > rise:
                rise = lines[line][index].height
    if entity.anchor != BASELINE_ANCHOR:
        side = (entity.anchor.value - 1) % 3
        var row = (entity.anchor.value - 1) // 3
        var tall = rise + step * Float64(len(lines) - 1)
        y = 0.5 * tall * Float64(row) - rise
    var left = 1.0e9
    var right = -1.0e9
    var top = y + rise
    var bottom = y - step * Float64(len(lines) - 1)
    for line in range(len(lines)):  # pragma: no branch
        var width = 0.0
        for index in range(len(lines[line])):
            var capital = _letter_capital(
                font, fonts, names, lines[line][index].font
            )
            var high = lines[line][index].height / capital
            width += (
                _letter_advance(
                    font,
                    fonts,
                    names,
                    lines[line][index].font,
                    lines[line][index].character,
                )
                * high
                * wide
            )
        var start = -0.5 * width * Float64(side)
        if start < left:
            left = start
        if start + width > right:
            right = start + width
    var turned = insert_placement(
        v3(0.0, 0.0, 0.0), entity.points[0], v3(1.0, 1.0, 1.0), entity.start
    )
    var corners = List[V3]()
    corners.append(turned.apply(v3(left, bottom, 0.0)))
    corners.append(turned.apply(v3(right, bottom, 0.0)))
    corners.append(turned.apply(v3(right, top, 0.0)))
    corners.append(turned.apply(v3(left, top, 0.0)))
    var out = List[Stroke]()
    for index in range(4):
        var next = (index + 1) % 4
        out.append(
            Stroke(
                place.apply(ocs_to_wcs(corners[index], entity.extrusion)),
                place.apply(ocs_to_wcs(corners[next], entity.extrusion)),
                entity.layer,
                color,
            )
        )
    return out^


def _shape_number(text: String) -> Int:
    """Return the glyph number of a shape name, or minus one."""
    var bytes = text.as_bytes()
    if len(bytes) == 0:
        return -1
    var value = 0
    for index in range(len(bytes)):  # pragma: no branch
        var byte = Int(bytes[index])
        if byte < 48 or byte > 57:
            return -1
        value = value * 10 + byte - 48
    return value


def _shape_strokes(
    entity: Entity,
    shapes: ShxMetricsFont,
    place: Placement,
    color: Int,
) -> Optional[List[Stroke]]:
    """Return the strokes of a shape glyph, or none when the glyph is missing.
    """
    var glyph = _shape_number(entity.text)
    if glyph < 0:
        glyph = shx_named_glyph(shapes, entity.text)
    var drawn = shx_glyph_strokes(shapes, glyph)
    if not drawn:
        return None
    var high = entity.radius / Float64(shapes.above)
    var wide = high * entity.scale.x
    var slant = tan(entity.oblique.to(RADIAN))
    var turned = insert_placement(
        v3(0.0, 0.0, 0.0), entity.points[0], v3(1.0, 1.0, 1.0), entity.start
    )
    var out = List[Stroke]()
    for index in range(len(drawn.value())):
        ref part = drawn.value()[index]
        var ax = (part.ax + part.ay * slant) * wide
        var bx = (part.bx + part.by * slant) * wide
        var a = turned.apply(v3(ax, part.ay * high, 0.0))
        var b = turned.apply(v3(bx, part.by * high, 0.0))
        out.append(
            Stroke(
                place.apply(ocs_to_wcs(a, entity.extrusion)),
                place.apply(ocs_to_wcs(b, entity.extrusion)),
                entity.layer,
                color,
            )
        )
    return out^


def _line_of(
    drawing: Drawing, entity: Entity, block_line: LineTypeId
) -> LineTypeId:
    """Return the line type that an entity draws."""
    var line = entity.line_type
    if line == LAYER_LINE:
        line = drawing.layers[entity.layer.value].line_type
    elif line == BLOCK_LINE:
        line = block_line
    return line


def _chain_at(chain: List[Stroke], at: Float64) -> List[Float64]:
    """Return the x, y, z, and the tangent of a chain at a distance."""
    var left = at
    var last = 0
    for index in range(len(chain)):  # pragma: no branch
        var dx = chain[index].b.x - chain[index].a.x
        var dy = chain[index].b.y - chain[index].a.y
        var dz = chain[index].b.z - chain[index].a.z
        var reach = sqrt(dx * dx + dy * dy + dz * dz)
        if reach <= 0.0:
            continue
        last = index
        if left <= reach or index == len(chain) - 1:
            var t = left / reach
            if t > 1.0:
                t = 1.0
            var out = List[Float64]()
            out.append(chain[index].a.x + dx * t)
            out.append(chain[index].a.y + dy * t)
            out.append(chain[index].a.z + dz * t)
            out.append(dx / reach)
            out.append(dy / reach)
            return out^
        left -= reach
    # Every stroke in `chain` has zero 3D length, so tangent defaults to +X.
    var out = List[Float64]()
    ref stroke = chain[last]
    out.append(stroke.b.x)
    out.append(stroke.b.y)
    out.append(stroke.b.z)
    out.append(1.0)
    out.append(0.0)
    return out^


def _mark_strokes(
    drawing: Drawing,
    entity: Entity,
    mark: LineMark,
    at: List[Float64],
    scale: Float64,
    font: Font,
    curve_steps: Int,
    place: Placement,
    color: Int,
    shapes: Optional[ShxMetricsFont],
    fonts: List[Font],
    names: List[String],
) raises -> List[Stroke]:
    """Return the strokes of one line type mark."""
    var size = mark.scale * scale
    if not size > 0.0:
        return List[Stroke]()
    var tx = at[3]
    var ty = at[4]
    var x = at[0] + (tx * mark.dx - ty * mark.dy) * scale
    var y = at[1] + (ty * mark.dx + tx * mark.dy) * scale
    var heading = atan2(ty, tx)
    var turn = mark.rotation if mark.absolute else heading + mark.rotation
    var item = text_entity(
        entity.layer,
        v3(x, y, at[2]),
        size,
        Angle64(turn, RADIAN),
        mark.text if mark.kind == 2 else String(mark.shape),
    )
    item.extrusion = entity.extrusion
    if mark.kind == 1 and shapes:
        item.shape = True
        var glyph = _shape_strokes(item, shapes.value(), place, color)
        if glyph:
            return glyph.value().copy()
        return List[Stroke]()
    if mark.kind == 1:
        return List[Stroke]()
    if mark.text == "":
        return List[Stroke]()
    var style = mark.style
    if style != "":
        for index in range(len(drawing.styles)):
            if drawing.styles[index].name.upper() == style.upper():
                item.scale = v3(drawing.styles[index].width, 1.0, 1.0)
                item.oblique = drawing.styles[index].oblique
                item.font = drawing.styles[index].font
    return text_strokes(item, font, curve_steps, place, color, fonts, names)


def _pattern_marks(
    drawing: Drawing,
    entity: Entity,
    chain: List[Stroke],
    block_line: LineTypeId,
    font: Font,
    curve_steps: Int,
    place: Placement,
    color: Int,
    shapes: Optional[ShxMetricsFont],
    fonts: List[Font],
    names: List[String],
    mut out: List[Stroke],
) raises:
    """Append the shapes and the text of the line type of an entity."""
    if (
        entity.kind == POINT_ENTITY
        or entity.kind == HATCH_ENTITY
        or entity.filled
        or len(chain) == 0
    ):
        return
    var line = _line_of(drawing, entity, block_line)
    ref kind = drawing.line_types[line.value]
    if len(kind.pattern) == 0 or len(kind.marks) == 0:
        return
    var scale = drawing.line_scale * entity.line_scale
    if not scale > 0.0:
        return
    var parts = List[List[Stroke]]()
    if entity.kind == POLYLINE_ENTITY and not entity.pline_gen:
        for index in range(len(chain)):  # pragma: no branch
            var piece = List[Stroke]()
            piece.append(chain[index].copy())
            parts.append(piece^)
    else:
        parts.append(chain.copy())
    for piece in range(len(parts)):  # pragma: no branch
        var length = 0.0
        for index in range(len(parts[piece])):  # pragma: no branch
            var dx = parts[piece][index].b.x - parts[piece][index].a.x
            var dy = parts[piece][index].b.y - parts[piece][index].a.y
            var dz = parts[piece][index].b.z - parts[piece][index].a.z
            length += sqrt(dx * dx + dy * dy + dz * dz)
        var at = 0.0
        var turns = 0
        while at <= length + 1.0e-12 and turns < 20000:
            for part in range(len(kind.pattern)):  # pragma: no branch
                if part < len(kind.marks) and kind.marks[part].kind != 0:
                    out.extend(
                        _mark_strokes(
                            drawing,
                            entity,
                            kind.marks[part],
                            _chain_at(parts[piece], at),
                            scale,
                            font,
                            curve_steps,
                            place,
                            color,
                            shapes,
                            fonts,
                            names,
                        )
                    )
                at += abs(kind.pattern[part]) * scale
                if at > length + 1.0e-12:
                    break
            turns += 1
            if abs(kind.pattern[0]) * scale <= 0.0:
                var total = 0.0
                for part in range(len(kind.pattern)):  # pragma: no branch
                    total += abs(kind.pattern[part])
                if total <= 0.0:
                    break


def _texts(
    drawing: Drawing,
    entities: List[Entity],
    font: Font,
    curve_steps: Int,
    place: Placement,
    block_color: Int,
    block_weight: Int,
    depth: Int,
    shapes: Optional[ShxMetricsFont],
    fonts: List[Font],
    names: List[String],
    sagitta: Float64,
    block_line: LineTypeId,
    mut out: List[Stroke],
) raises:
    """Append the text strokes of a list of entities under a placement."""
    for index in range(len(entities)):
        ref entity = entities[index]
        if is_hidden(drawing, entity):
            continue
        var color = drawn_color(drawing, entity, block_color)
        var weight = drawn_weight(drawing, entity, block_weight)
        if entity.kind == TEXT_ENTITY:
            var before = len(out)
            if drawing.qtext_mode:
                out.extend(_text_box(entity, font, place, color, fonts, names))
            elif entity.shape and shapes:
                var glyph = _shape_strokes(entity, shapes.value(), place, color)
                if glyph:
                    out.extend(glyph.value().copy())
                else:
                    out.extend(
                        text_strokes(
                            entity,
                            font,
                            curve_steps,
                            place,
                            color,
                            fonts,
                            names,
                        )
                    )
            else:
                out.extend(
                    text_strokes(
                        entity, font, curve_steps, place, color, fonts, names
                    )
                )
            for stroke in range(before, len(out)):
                out[stroke].weight = weight
        elif entity.kind != INSERT_ENTITY:
            var one = List[Entity]()
            one.append(entity.copy())
            var chain = entity_chain(
                drawing, one, sagitta, identity_placement()
            )
            var before = len(out)
            _pattern_marks(
                drawing,
                entity,
                chain,
                block_line,
                font,
                curve_steps,
                place,
                color,
                shapes,
                fonts,
                names,
                out,
            )
            for stroke in range(before, len(out)):
                out[stroke].weight = weight
        if entity.kind != INSERT_ENTITY:
            continue
        if depth >= INSERT_DEPTH:
            raise Error("The inserts of a drawing are nested too deep")
        var moves = grid_moves(entity)
        for k in range(len(entity.attributes)):
            ref attribute = entity.attributes[k]
            if not attribute.height > 0.0:
                continue
            if drawing.att_mode == 0:
                continue
            if drawing.att_mode != 2 and attribute.invisible:
                continue
            var value = text_entity(
                entity.layer,
                attribute.at,
                attribute.height,
                attribute.rotation,
                attribute.value,
            )
            value.extrusion = entity.extrusion
            value.line_weight = entity.line_weight
            for copy in range(len(moves)):  # pragma: no branch
                var before = len(out)
                if drawing.qtext_mode:
                    out.extend(
                        _text_box(
                            value,
                            font,
                            moves[copy].then(place),
                            color,
                            fonts,
                            names,
                        )
                    )
                else:
                    out.extend(
                        text_strokes(
                            value,
                            font,
                            curve_steps,
                            moves[copy].then(place),
                            color,
                            fonts,
                            names,
                        )
                    )
                for stroke in range(before, len(out)):
                    out[stroke].weight = weight
        ref block = drawing.blocks[entity.block.value]
        var inner = insert_placement(
            block.base, entity.points[0], entity.scale, entity.start
        )
        var tilted = (
            entity.extrusion.x != 0.0
            or entity.extrusion.y != 0.0
            or entity.extrusion.z != 1.0
        )
        for copy in range(len(moves)):  # pragma: no branch
            var local = inner.then(moves[copy])
            var child = local if tilted else local.then(place)
            var start_at = len(out)
            _texts(
                drawing,
                block.entities,
                font,
                curve_steps,
                child,
                color,
                weight,
                depth + 1,
                shapes,
                fonts,
                names,
                sagitta,
                _line_of(drawing, entity, block_line),
                out,
            )
            if tilted:
                for stroke in range(start_at, len(out)):
                    out[stroke].a = place.apply(
                        ocs_to_wcs(out[stroke].a, entity.extrusion)
                    )
                    out[stroke].b = place.apply(
                        ocs_to_wcs(out[stroke].b, entity.extrusion)
                    )


def drawing_text_strokes(
    drawing: Drawing,
    font: Font,
    curve_steps: Int = 4,
    shapes: List[UInt8] = List[UInt8](),
    fonts: List[Font] = List[Font](),
    names: List[String] = List[String](),
    sagitta: Float64 = 0.01,
) raises -> List[Stroke]:
    """Return the outlines of all the text of a drawing.

    Args:
        drawing: The drawing.
        font: The font for a text that names no other font.
        curve_steps: How many strokes each curve of an outline gets.
        shapes: The bytes of a shape file. Empty draws a shape as its name.
        fonts: Extra fonts, one for each name.
        names: The names of those fonts.
        sagitta: The largest distance from a chord to its arc, for a line
            type that holds a shape or a text.

    Returns:
        The strokes. Add them to those of `drawing_strokes`.

    Raises:
        Error: If `text_strokes` refuses a text, the font lists do not
            match, or inserts are nested more than `INSERT_DEPTH` deep.
    """
    _require_fonts(fonts, names)
    var opened = open_shx_metrics(shapes) if len(shapes) > 0 else None
    var out = List[Stroke]()
    _texts(
        drawing,
        drawing.entities,
        font,
        curve_steps,
        identity_placement(),
        7,
        drawing.line_weight,
        0,
        opened,
        fonts,
        names,
        sagitta,
        SOLID_LINE,
        out,
    )
    return out^
