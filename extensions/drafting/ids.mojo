# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""The ids and kinds of a drawing.

Each is a type, so a bare integer cannot stand in for one. A `LayerId` is
an index into `Drawing.layers`. A `BlockId` is an index into
`Drawing.blocks`. A `TextStyleId` is an index into `Drawing.styles`.
`is_valid` checks the sign only. A drawing checks the
upper bound where it reads the id.

A `DrawingUnit` is the length of one drawing unit. A DXF file stores it
as the integer of the `$INSUNITS` header variable. `unit_from_code` and
`unit_code` change between the two. A code that this module does not
name reads as `UNITLESS`.

A `DwgVersion` is the file version that starts a DWG file.

A lineweight is hundredths of a millimeter, or `LAYER_WEIGHT`,
`BLOCK_WEIGHT` or `DEFAULT_WEIGHT`. A DWG file stores it as an index.
`lineweight_from_index` changes that index to the DXF value.
"""

from core.ordinal import ordinal_valid, require_valid


@fieldwise_init
struct LayerId(Equatable, ImplicitlyCopyable, Writable):
    """A layer: its index in `Drawing.layers`."""

    var value: Int

    def is_valid(self) -> Bool:
        """Return True if the index is not negative.

        Returns:
            Whether the value can index a layer.
        """
        return self.value >= 0


@fieldwise_init
struct BlockId(Equatable, ImplicitlyCopyable, Writable):
    """A block: its index in `Drawing.blocks`."""

    var value: Int

    def is_valid(self) -> Bool:
        """Return True if the index is not negative.

        Returns:
            Whether the value can index a block.
        """
        return self.value >= 0


@fieldwise_init
struct LineTypeId(Equatable, ImplicitlyCopyable, Writable):
    """A line type: its index in `Drawing.line_types`.

    Every drawing has the first three. `LAYER_LINE` is the line type of
    the entity's layer. `BLOCK_LINE` is the line type of the insert that
    places the entity's block. `SOLID_LINE` has no gaps.
    """

    var value: Int

    def is_valid(self) -> Bool:
        """Return True if the index is not negative.

        Returns:
            Whether the value can index a line type.
        """
        return self.value >= 0


comptime LAYER_LINE = LineTypeId(0)
comptime BLOCK_LINE = LineTypeId(1)
comptime SOLID_LINE = LineTypeId(2)


@fieldwise_init
struct TextStyleId(Equatable, ImplicitlyCopyable, Writable):
    """A text style: its index in `Drawing.styles`.

    Every drawing has `STANDARD_STYLE` as its first style.
    """

    var value: Int

    def is_valid(self) -> Bool:
        """Return True if the index is not negative.

        Returns:
            Whether the value can index a text style.
        """
        return self.value >= 0


comptime STANDARD_STYLE = TextStyleId(0)


def require_text_style(style: TextStyleId, count: Int) raises:
    """Refuse a text style id that does not name a text style.

    Args:
        style: The id to check.
        count: The number of text styles in the drawing.

    Raises:
        Error: If the id is negative or past the last text style.
    """
    require_valid(
        style.is_valid() and style.value < count,
        "The text style id names no text style of this drawing",
    )


def require_line_type(line_type: LineTypeId, count: Int) raises:
    """Refuse a line type id that does not name a line type.

    Args:
        line_type: The id to check.
        count: The number of line types in the drawing.

    Raises:
        Error: If the id is negative or past the last line type.
    """
    require_valid(
        line_type.is_valid() and line_type.value < count,
        "The line type id names no line type of this drawing",
    )


@fieldwise_init
struct TextAnchor(Equatable, ImplicitlyCopyable, Writable):
    """The place of a text that is at its point.

    `BASELINE_ANCHOR` is the left end of the first baseline. The others
    are nine places of the box around the text, row after row: 1 to 3 are
    the left, the center and the right of the top, 4 to 6 of the middle,
    and 7 to 9 of the bottom.
    """

    var value: Int

    def is_valid(self) -> Bool:
        """Return True if this names one of the ten places.

        Returns:
            Whether the value is from zero to nine.
        """
        return ordinal_valid(self.value, 9)


comptime BASELINE_ANCHOR = TextAnchor(0)
comptime TOP_LEFT_ANCHOR = TextAnchor(1)


def require_text_anchor(anchor: TextAnchor) raises:
    """Refuse a text anchor that is not one of the ten.

    Args:
        anchor: The anchor to check.

    Raises:
        Error: If `anchor` is not valid.
    """
    require_valid(anchor.is_valid(), "A text anchor must be from 0 to 9")


@fieldwise_init
struct EntityKind(Equatable, ImplicitlyCopyable, Writable):
    """The shape of an entity.

    `POINT_ENTITY` is one point. `LINE_ENTITY` is a segment between two
    points. `CIRCLE_ENTITY` is a center and a radius. `ARC_ENTITY` is a
    circle between two angles. `POLYLINE_ENTITY` is a chain of vertices,
    each with a bulge for the segment after it. `TEXT_ENTITY` is one line
    of text. `INSERT_ENTITY` is a placed copy of a block. `ELLIPSE_ENTITY`
    is an ellipse between two parameters. `SPLINE_ENTITY` is a curve of
    control points and knots. `HATCH_ENTITY` is an area inside closed
    loops. `RAY_ENTITY` is a line with one end, and `ENDLESS_ENTITY` is a
    line with none.
    """

    var value: Int

    def is_valid(self) -> Bool:
        """Return True if this names one of the twelve kinds.

        Returns:
            Whether the value is from zero to eleven.
        """
        return ordinal_valid(self.value, 11)


comptime POINT_ENTITY = EntityKind(0)
comptime LINE_ENTITY = EntityKind(1)
comptime CIRCLE_ENTITY = EntityKind(2)
comptime ARC_ENTITY = EntityKind(3)
comptime POLYLINE_ENTITY = EntityKind(4)
comptime TEXT_ENTITY = EntityKind(5)
comptime INSERT_ENTITY = EntityKind(6)
comptime ELLIPSE_ENTITY = EntityKind(7)
comptime SPLINE_ENTITY = EntityKind(8)
comptime HATCH_ENTITY = EntityKind(9)
comptime RAY_ENTITY = EntityKind(10)
comptime ENDLESS_ENTITY = EntityKind(11)


# The color index of an entity that has the color of its layer.
comptime LAYER_COLOR = 256
# The color index of an entity that has the color of the insert that
# places its block.
comptime BLOCK_COLOR = 0
# The lineweight of an entity that has the lineweight of its layer.
comptime LAYER_WEIGHT = -1
# The lineweight of an entity that has the lineweight of the insert that
# places its block.
comptime BLOCK_WEIGHT = -2
# The default lineweight of a drawing.
comptime DEFAULT_WEIGHT = -3


def require_entity_kind(kind: EntityKind) raises:
    """Refuse an entity kind that is not one of the twelve.

    Args:
        kind: The kind to check.

    Raises:
        Error: If `kind` is not valid.
    """
    require_valid(kind.is_valid(), "An entity kind must be from 0 to 11")


def require_layer(layer: LayerId, count: Int) raises:
    """Refuse a layer id that does not name a layer.

    Args:
        layer: The id to check.
        count: The number of layers in the drawing.

    Raises:
        Error: If the id is negative or past the last layer.
    """
    require_valid(
        layer.is_valid() and layer.value < count,
        "The layer id names no layer of this drawing",
    )


def require_block(block: BlockId, count: Int) raises:
    """Refuse a block id that does not name a block.

    Args:
        block: The id to check.
        count: The number of blocks in the drawing.

    Raises:
        Error: If the id is negative or past the last block.
    """
    require_valid(
        block.is_valid() and block.value < count,
        "The block id names no block of this drawing",
    )


@fieldwise_init
struct DrawingUnit(Equatable, ImplicitlyCopyable, Writable):
    """The length of one drawing unit.

    `UNITLESS` gives the unit no length. The others are `INCH_UNIT`,
    `FOOT_UNIT`, `MILLIMETER_UNIT`, `CENTIMETER_UNIT` and `METER_UNIT`.
    """

    var value: Int

    def is_valid(self) -> Bool:
        """Return True if this names one of the six units.

        Returns:
            Whether the value is from zero to five.
        """
        return ordinal_valid(self.value, 5)


comptime UNITLESS = DrawingUnit(0)
comptime INCH_UNIT = DrawingUnit(1)
comptime FOOT_UNIT = DrawingUnit(2)
comptime MILLIMETER_UNIT = DrawingUnit(3)
comptime CENTIMETER_UNIT = DrawingUnit(4)
comptime METER_UNIT = DrawingUnit(5)


def require_drawing_unit(unit: DrawingUnit) raises:
    """Refuse a drawing unit that is not one of the six.

    Args:
        unit: The unit to check.

    Raises:
        Error: If `unit` is not valid.
    """
    require_valid(unit.is_valid(), "A drawing unit must be from 0 to 5")


def unit_from_code(code: Int) -> DrawingUnit:
    """Return the drawing unit of an `$INSUNITS` code.

    Args:
        code: The integer in the file.

    Returns:
        The unit, or `UNITLESS` for a code that has no name here.
    """
    if code == 1:
        return INCH_UNIT
    if code == 2:
        return FOOT_UNIT
    if code == 4:
        return MILLIMETER_UNIT
    if code == 5:
        return CENTIMETER_UNIT
    if code == 6:
        return METER_UNIT
    return UNITLESS


def unit_code(unit: DrawingUnit) raises -> Int:
    """Return the `$INSUNITS` code of a drawing unit.

    Args:
        unit: The unit.

    Returns:
        The integer to write in a file.

    Raises:
        Error: If `unit` is not valid.
    """
    require_drawing_unit(unit)
    var codes: List[Int] = [0, 1, 2, 4, 5, 6]
    return codes[unit.value]


@fieldwise_init
struct DwgVersion(Equatable, ImplicitlyCopyable, Writable):
    """The file version of a DWG file.

    The first six bytes of a file name it: `AC1018`, `AC1021`, `AC1024`,
    `AC1027` or `AC1032`. These five versions keep their sections in
    pages.
    """

    var value: Int

    def is_valid(self) -> Bool:
        """Return True if this names one of the eight versions.

        Returns:
            Whether the value is from zero to seven.
        """
        return ordinal_valid(self.value, 7)


comptime DWG_AC1018 = DwgVersion(0)
comptime DWG_AC1024 = DwgVersion(1)
comptime DWG_AC1027 = DwgVersion(2)
comptime DWG_AC1032 = DwgVersion(3)
comptime DWG_AC1021 = DwgVersion(4)
comptime DWG_AC1015 = DwgVersion(5)
comptime DWG_AC1014 = DwgVersion(6)
comptime DWG_AC1012 = DwgVersion(7)


def require_dwg_version(version: DwgVersion) raises:
    """Refuse a DWG version that is not one of the eight.

    Args:
        version: The version to check.

    Raises:
        Error: If `version` is not valid.
    """
    require_valid(version.is_valid(), "A DWG version must be from 0 to 7")


def dwg_version_name(version: DwgVersion) raises -> String:
    """Return the six characters that start a file of a version.

    Args:
        version: The version.

    Returns:
        The name, such as `AC1032`.

    Raises:
        Error: If `version` is not valid.
    """
    require_dwg_version(version)
    var names: List[String] = [
        "AC1018",
        "AC1024",
        "AC1027",
        "AC1032",
        "AC1021",
        "AC1015",
        "AC1014",
        "AC1012",
    ]
    return names[version.value]


def valid_lineweight(weight: Int) -> Bool:
    """Return whether a DXF lineweight is one that a drawing can keep.

    Args:
        weight: Hundredths of a millimeter, or `-1`, `-2` or `-3`.

    Returns:
        True for ByLayer, ByBlock, Default, or one of the 24 standard
        widths from 0 to 211.
    """
    if (
        weight == LAYER_WEIGHT
        or weight == BLOCK_WEIGHT
        or weight == DEFAULT_WEIGHT
    ):
        return True
    var table: List[Int] = [
        0,
        5,
        9,
        13,
        15,
        18,
        20,
        25,
        30,
        35,
        40,
        50,
        53,
        60,
        70,
        80,
        90,
        100,
        106,
        120,
        140,
        158,
        200,
        211,
    ]
    for value in table:  # pragma: no branch
        if value == weight:
            return True
    return False


def lineweight_from_index(index: Int) -> Int:
    """Return the DXF lineweight of a DWG lineweight index.

    Args:
        index: The stored index, from 0 to 31.

    Returns:
        Hundredths of a millimeter, or `-1`, `-2` or `-3`. An index that
        the table does not name gives `DEFAULT_WEIGHT`. Index 28 is
        ByLayer, as some writers store it.
    """
    if index == 28 or index == 29:
        return LAYER_WEIGHT
    if index == 30:
        return BLOCK_WEIGHT
    if index == 31:
        return DEFAULT_WEIGHT
    var table: List[Int] = [
        0,
        5,
        9,
        13,
        15,
        18,
        20,
        25,
        30,
        35,
        40,
        50,
        53,
        60,
        70,
        80,
        90,
        100,
        106,
        120,
        140,
        158,
        200,
        211,
    ]
    if index >= 0 and index < len(table):
        return table[index]
    return DEFAULT_WEIGHT
