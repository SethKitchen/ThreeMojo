# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Count the inserts of a drawing by their attribute values.

`extract_rows` reads the inserts of a drawing and makes a table. Each row
is one block and one set of values, with the number of inserts that have
them. A schedule of doors or windows is such a table.

`attribute_text` gives the value of one tag on one insert. An attribute
on the insert wins, also when its text is empty. Without one, a constant
definition on the block gives the value. A definition that is not
constant gives none, because its default is not on the insert. Tags are
compared without case.

An insert is counted only when it has every tag that the caller asks
for. With `nested`, the inserts inside a placed block are counted too,
once for each time the block is placed.
"""

from extensions.drafting.drawing import Drawing, Entity
from extensions.drafting.ids import BlockId, INSERT_ENTITY
from extensions.drafting.strokes import INSERT_DEPTH


struct ExtractRow(Copyable, Movable):
    """The inserts of one block that share their values."""

    var block: BlockId
    """The block."""
    var values: List[String]
    """The value of each requested tag, in the order of the request."""
    var count: Int
    """How many inserts have these values."""

    def __init__(out self, block: BlockId, var values: List[String]):
        """Create a row that counts one insert.

        Args:
            block: The block.
            values: The value of each requested tag.
        """
        self.block = block
        self.values = values^
        self.count = 1


def attribute_text(
    drawing: Drawing, insert: Entity, tag: String
) -> Tuple[Bool, String]:
    """Return the value of a tag on an insert.

    Args:
        drawing: The drawing that holds the insert's block.
        insert: The insert.
        tag: The tag, in any case.

    Returns:
        Whether the insert has the tag, and its value. The value is
        empty when the insert does not have the tag.
    """
    var upper = tag.upper()
    for index in range(len(insert.attributes)):
        if insert.attributes[index].tag.upper() == upper:
            return (True, insert.attributes[index].value)
    ref block = drawing.blocks[insert.block.value]
    for index in range(len(block.definitions)):
        ref definition = block.definitions[index]
        if definition.constant and definition.tag.upper() == upper:
            return (True, definition.value)
    return (False, String(""))


def _count(
    drawing: Drawing,
    entities: List[Entity],
    tags: List[String],
    nested: Bool,
    depth: Int,
    times: Int,
    mut rows: List[ExtractRow],
) raises:
    """Add the inserts of a list of entities to the rows."""
    for index in range(len(entities)):
        ref entity = entities[index]
        if entity.kind != INSERT_ENTITY:
            continue
        # Each copy that a grid places counts.
        var copies = times * entity.columns * entity.rows
        var values = List[String]()
        for t in range(len(tags)):  # pragma: no branch
            var found = attribute_text(drawing, entity, tags[t])
            if found[0]:
                values.append(found[1])
        if len(values) == len(tags):
            var row = -1
            for r in range(len(rows)):
                if rows[r].block == entity.block and rows[r].values == values:
                    row = r
                    break
            if row < 0:
                rows.append(ExtractRow(entity.block, values^))
                rows[len(rows) - 1].count = copies
            else:
                rows[row].count += copies
        if nested:
            if depth >= INSERT_DEPTH:
                raise Error("The inserts of a drawing are nested too deep")
            _count(
                drawing,
                drawing.blocks[entity.block.value].entities,
                tags,
                nested,
                depth + 1,
                copies,
                rows,
            )


def extract_rows(
    drawing: Drawing, tags: List[String], nested: Bool
) raises -> List[ExtractRow]:
    """Return the table of the inserts that have every requested tag.

    Args:
        drawing: The drawing.
        tags: The tags to read, in any case.
        nested: Whether to count the inserts inside placed blocks.

    Returns:
        The rows, in the order that the drawing first gives each one.

    Raises:
        Error: If no tag is requested, or `nested` is set and inserts
            are nested more than `INSERT_DEPTH` deep.
    """
    if len(tags) == 0:
        raise Error("An extraction needs a tag")
    var rows = List[ExtractRow]()
    _count(drawing, drawing.entities, tags, nested, 0, 1, rows)
    return rows^
