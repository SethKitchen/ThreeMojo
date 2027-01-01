# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Tables of comma-separated values, by RFC 4180.

`parse_csv` reads a text whose first row names the columns. A cell in double
quotes can hold commas, line ends and doubled quotes. Lines end in CRLF or LF.
A byte order mark and blank lines are stepped over.

A person also types such files, or saves them from a spreadsheet. So three
things differ from the RFC. Spaces around a cell go away, a row can leave out
its last cells, and a name finds its column in any case. `comments` also steps
over each line that starts with `#`.

Each error tells the line, because a person must be able to find the cell.
"""

from loaders.utf8 import leading_utf8_bom
from std.math import isfinite
from std.pathlib import Path

comptime _QUOTE = UInt8(34)
comptime _COMMA = UInt8(44)
comptime _LF = UInt8(10)
comptime _CR = UInt8(13)
comptime _SPACE = UInt8(32)
comptime _TAB = UInt8(9)
comptime _HASH = UInt8(35)


struct CsvTable(Copyable, Movable, Sized):
    """The rows of a file under named columns."""

    var names: List[String]
    """The name of each column, in the case of the file."""
    var cells: List[String]
    """The cells of each row after another, `len(names)` in each row."""
    var lines: List[Int]
    """The line on which each row starts. The first line is 1."""

    def __init__(out self, var names: List[String]) raises:
        """Create a table with no row.

        Args:
            names: The names of the columns.

        Raises:
            Error: If there is no column, a name is empty, or two names are
                the same but for the case.
        """
        for k in range(len(names)):
            if names[k].byte_length() == 0:
                raise Error("A CSV column needs a name: column ", k + 1)
            for j in range(k):
                if names[j].lower() == names[k].lower():
                    raise Error("Two CSV columns have the name ", names[k])
        if len(names) == 0:
            raise Error("A CSV file needs a row with the names of its columns")
        self.names = names^
        self.cells = []
        self.lines = []

    def __len__(self) -> Int:
        """Return the number of rows.

        Returns:
            The rows, without the names.
        """
        return len(self.lines)

    def find_column(self, name: String) -> Optional[Int]:
        """Return the place of a column, if the table has it.

        Args:
            name: The name, in any case.

        Returns:
            The place, from 0, or nothing.
        """
        var wanted = name.lower()
        for k in range(len(self.names)):  # pragma: no branch
            if self.names[k].lower() == wanted:
                return k
        return None

    def column(self, name: String) raises -> Int:
        """Return the place of a column that must be there.

        Args:
            name: The name, in any case.

        Returns:
            The place, from 0.

        Raises:
            Error: If the table has no such column.
        """
        var place = self.find_column(name)
        if not place:
            raise Error("The CSV file has no column with the name ", name)
        return place.value()

    def cell(self, row: Int, column: Int) raises -> String:
        """Return the text of a cell.

        Args:
            row: The row, from 0.
            column: The column, from 0.

        Returns:
            The text, or an empty text for a cell that the row leaves out.

        Raises:
            Error: If the row or the column is out of range.
        """
        if not 0 <= row < len(self.lines):
            raise Error("The CSV file has no row ", row)
        if not 0 <= column < len(self.names):
            raise Error("The CSV file has no column ", column)
        return self.cells[row * len(self.names) + column]

    def number(self, row: Int, column: Int) raises -> Optional[Float64]:
        """Return the number in a cell.

        Args:
            row: The row, from 0.
            column: The column, from 0.

        Returns:
            The number, or nothing for an empty cell.

        Raises:
            Error: If the row or the column is out of range, or the cell
                holds a text that is not a finite decimal number.
        """
        var text = self.cell(row, column)
        if text.byte_length() == 0:
            return None
        var value = _number(text)
        if not value:
            raise Error(
                "Line ",
                self.lines[row],
                ": ",
                self.names[column],
                " must be a number, and not ",
                text,
            )
        return value


def _number(text: String) -> Optional[Float64]:
    """Return the finite number that a text writes, or nothing."""
    for byte in text.as_bytes():  # pragma: no branch
        # Digits, a sign, a point and an exponent: no `nan`, no `1_000`.
        if not (
            48 <= byte <= 57
            or byte == 43
            or byte == 45
            or byte == 46
            or byte == 69
            or byte == 101
        ):
            return None
    try:
        var value = Float64(text)
        if isfinite(value):
            return value
        return None
    except:
        return None


struct _Reader(Movable):
    """One pass over the bytes of a file."""

    var at: Int
    var line: Int

    def __init__(out self, at: Int):
        """Start at a byte of the first line."""
        self.at = at
        self.line = 1

    def quoted(mut self, bytes: Span[UInt8, _]) raises -> String:
        """Read a cell in quotes, from its first quote."""
        var start = self.line
        var out = List[UInt8]()
        self.at += 1
        while True:
            if self.at >= len(bytes):
                raise Error("Line ", start, ": a quote has no end")
            var byte = bytes[self.at]
            self.at += 1
            if byte == _QUOTE:
                if self.at < len(bytes) and bytes[self.at] == _QUOTE:
                    self.at += 1
                else:
                    break
            elif byte == _LF:
                self.line += 1
            out.append(byte)
        self.blanks(bytes)
        if not _ends(bytes, self.at):
            raise Error("Line ", self.line, ": text after a quoted cell")
        return String(from_utf8=out)

    def blanks(mut self, bytes: Span[UInt8, _]):
        """Step over spaces and tabs."""
        while self.at < len(bytes) and _is_blank(bytes[self.at]):
            self.at += 1

    def cell(mut self, bytes: Span[UInt8, _]) raises -> String:
        """Read a cell up to its comma or the end of its line."""
        self.blanks(bytes)
        if self.at < len(bytes) and bytes[self.at] == _QUOTE:
            return self.quoted(bytes)
        var start = self.at
        while not _ends(bytes, self.at):
            self.at += 1
        var end = self.at
        while end > start and _is_blank(bytes[end - 1]):
            end -= 1
        return String(from_utf8=bytes[start:end])

    def row(mut self, bytes: Span[UInt8, _]) raises -> List[String]:
        """Read the cells of a line, and step over its end."""
        var out: List[String] = [self.cell(bytes)]
        while self.at < len(bytes) and bytes[self.at] == _COMMA:
            self.at += 1
            out.append(self.cell(bytes))
        if self.at < len(bytes) and bytes[self.at] == _CR:
            self.at += 1
        if self.at < len(bytes) and bytes[self.at] == _LF:
            self.at += 1
        self.line += 1
        return out^

    def comment(mut self, bytes: Span[UInt8, _]) -> Bool:
        """Step over a line that starts with `#`, and tell if it did."""
        if bytes[self.at] != _HASH:
            return False
        while self.at < len(bytes) and bytes[self.at] != _LF:
            self.at += 1
        self.at += 1
        self.line += 1
        return True


def _is_blank(byte: UInt8) -> Bool:
    """Return True for a space or a tab."""
    return byte == _SPACE or byte == _TAB


def _ends(bytes: Span[UInt8, _], at: Int) -> Bool:
    """Return True where a cell ends: at a comma, a line end or the end."""
    if at >= len(bytes):
        return True
    return bytes[at] == _COMMA or bytes[at] == _LF or bytes[at] == _CR


def parse_csv(text: String, comments: Bool = False) raises -> CsvTable:
    """Read a table of comma-separated values.

    Args:
        text: The text of the file.
        comments: True to step over each line that starts with `#`.

    Returns:
        The table. Its first row gives the names of the columns.

    Raises:
        Error: If there is no row, the names are not valid, a quote has no
            end, text follows a quoted cell, or a row has more cells than
            there are names.
    """
    var bytes = text.as_bytes()
    var reader = _Reader(leading_utf8_bom(bytes))
    var table = Optional[CsvTable](None)
    while reader.at < len(bytes):
        if comments and reader.comment(bytes):
            continue
        var line = reader.line
        var row = reader.row(bytes)
        if len(row) == 1 and row[0].byte_length() == 0:
            continue
        if not table:
            table = CsvTable(row^)
            continue
        ref known = table.value()
        var width = len(known.names)
        if len(row) > width:
            raise Error(
                "Line ", line, " has ", len(row), " cells for ", width, " names"
            )
        known.lines.append(line)
        for k in range(width):  # pragma: no branch
            known.cells.append(row[k] if k < len(row) else String())
    if not table:
        raise Error("A CSV file needs a row with the names of its columns")
    return table.take()


def read_csv(path: String, comments: Bool = False) raises -> CsvTable:
    """Read a file of comma-separated values.

    Args:
        path: The path of the file.
        comments: True to step over each line that starts with `#`.

    Returns:
        The table.

    Raises:
        Error: If the file cannot be read, or `parse_csv` refuses it. The
            message starts with the path.
    """
    var text = Path(path).read_text()
    try:
        return parse_csv(text, comments)
    except e:
        raise Error(path, ": ", e)


def csv_cell(text: String) -> String:
    """Return a text as one cell of a file.

    Args:
        text: The text.

    Returns:
        The text, in quotes when a reader needs them.
    """
    var plain = True
    var bytes = text.as_bytes()
    for k in range(len(bytes)):
        var byte = bytes[k]
        var at_end = k == 0 or k == len(bytes) - 1
        if (
            byte == _QUOTE
            or byte == _COMMA
            or byte == _LF
            or byte == _CR
            or (k == 0 and byte == _HASH)
            or (at_end and _is_blank(byte))
        ):
            plain = False
    if plain:
        return text
    return String('"', text.replace('"', '""'), '"')
