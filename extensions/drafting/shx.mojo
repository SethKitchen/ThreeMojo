# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""SHX shape file index resolver and horizontal glyph metrics interpreter.

Resolves numeric glyph IDs to shape names from compiled SHX shape
files, searches drawing-local and explicit resource directories without
following absolute producer paths, and measures glyph advance and visible
ink bounds for both legacy shape files and unifont 1.0 SHX files.
`shx_glyph_strokes` returns the drawn segments of one glyph.
"""

from std.math import abs, atan, atan2, cos, hypot, pi, sin
from std.pathlib import Path


def _le16(data: List[UInt8], offset: Int) -> Int:
    return Int(data[offset]) | (Int(data[offset + 1]) << 8)


def _signed_byte(b: Int) -> Int:
    return b if b < 128 else b - 256


def _matches_ascii(data: List[UInt8], offset: Int, text: String) -> Bool:
    var raw = text.as_bytes()
    for i in range(len(raw)):  # pragma: no branch
        if data[offset + i] != raw[i]:
            return False
    return True


def _find_zero(data: List[UInt8], start: Int, end: Int) -> Int:
    for i in range(start, end):  # pragma: no branch
        if data[i] == 0:
            return i
    return -1


def shx_indexed_name(data: List[UInt8], glyph: Int) -> String:
    """Return the validated shape name for `glyph` in a legacy SHX file.

    Returns an empty string when the file is invalid, the glyph is absent,
    or the shape name is `UNRESOLVED_SHAPE` or non-printable ASCII.
    """
    var size = len(data)
    if (
        size < 33
        or not _matches_ascii(data, 0, "AutoCAD-86 shapes 1.")
        or (data[20] != UInt8(ord("0")) and data[20] != UInt8(ord("1")))
        or data[21] != 13
        or data[22] != 10
        or data[23] != 0x1A
    ):
        return String()
    var count = _le16(data, 28)
    if count == 0 or count > (size - 33) // 4:
        return String()
    if _le16(data, 30) != _le16(data, 24) or _le16(
        data, 30 + (count - 1) * 4
    ) != _le16(data, 26):
        return String()
    var offset = 30 + count * 4
    var found = -1
    var name_length = 0
    for i in range(count):  # pragma: no branch
        var id = _le16(data, 30 + i * 4)
        var length = _le16(data, 32 + i * 4)
        if (
            length < 2
            or length > size - offset
            or data[offset + length - 1] != 0
            or _find_zero(data, offset, offset + length - 1) < 0
        ):
            return String()
        if id == glyph:
            if found >= 0:
                return String()
            var visible = False
            var j = 0
            while data[offset + j] != 0:
                var ch = Int(data[offset + j])
                if ch < 32 or ch > 126:
                    return String()
                if ch != 32:
                    visible = True
                j += 1
            if not visible or j > 255:
                return String()
            if j == 16 and _matches_ascii(data, offset, "UNRESOLVED_SHAPE"):
                return String()
            found = offset
            name_length = j
        offset += length
    if (
        found < 0
        or size - offset != 3
        or not _matches_ascii(data, offset, "EOF")
    ):
        return String()
    var name = List[UInt8](capacity=name_length)
    for i in range(name_length):  # pragma: no branch
        name.append(data[found + i])
    return String(from_utf8_lossy=Span(name))


def path_leaf(path: String) -> String:
    """Return the final filename component across `/` and `\\` separators."""
    var raw = path.as_bytes()
    var start = 0
    for i in range(len(raw)):
        if raw[i] == UInt8(ord("/")) or raw[i] == UInt8(ord("\\")):
            start = i + 1
    return String(from_utf8_lossy=raw[start:])


def _path_dir(path: String) -> String:
    var raw = path.as_bytes()
    var stop = 0
    for i in range(len(raw)):
        if raw[i] == UInt8(ord("/")) or raw[i] == UInt8(ord("\\")):
            stop = i + 1
    return String(from_utf8_lossy=raw[:stop])


def _is_relative_font_path(font: String, leaf: String) -> Bool:
    if font == leaf:
        return False
    var b = font.as_bytes()
    if b[0] == UInt8(ord("/")) or b[0] == UInt8(ord("\\")):
        return False
    if b[1] == UInt8(ord(":")):
        return False
    return True


def _join_path(dir_path: String, file_name: String) -> String:
    if dir_path.byte_length() == 0:
        return file_name
    var b = dir_path.as_bytes()
    var last = b[len(b) - 1]
    if last == UInt8(ord("/")) or last == UInt8(ord("\\")):
        return dir_path + file_name
    return dir_path + "/" + file_name


def read_drawing_font(
    drawing_path: String,
    font_name: String,
    resource_dirs: List[String],
) -> Optional[List[UInt8]]:
    """Locate and read a font/SHX file without following absolute paths.

    Searches relative path beside the drawing, then basename beside the
    drawing, then basename in each explicit `resource_dirs` entry in order.
    """
    var leaf = path_leaf(font_name)
    if leaf.byte_length() == 0 or Bool(leaf.find(":")):
        return None
    var rel = _is_relative_font_path(font_name, leaf)
    var local = _path_dir(drawing_path)
    var total = len(resource_dirs) + 2
    for i in range(total):  # pragma: no branch
        if i == 0 and not rel:
            continue
        var dir_path = local if i < 2 else resource_dirs[i - 2]
        var file_name = font_name if i == 0 else leaf
        var candidate = _join_path(dir_path, file_name)
        var p = Path(candidate)
        if p.exists():
            try:
                var bytes = p.read_bytes()
                return bytes^
            except:
                return List[UInt8]()
    return None


def resolve_shape_name(
    drawing_path: String,
    font_name: String,
    glyph: Int,
    resource_dirs: List[String],
) -> String:
    """Resolve a numeric SHAPE glyph ID to its name using SHX search rules."""
    var maybe = read_drawing_font(drawing_path, font_name, resource_dirs)
    if not maybe:
        return String()
    return shx_indexed_name(maybe.value(), glyph)


struct ShxGlyphMetrics(Copyable, Movable):
    """Measured horizontal advance and visible ink bounds in SHX design units.
    """

    var advance: Float64
    var min_x: Float64
    var max_x: Float64
    var min_y: Float64
    var max_y: Float64
    var has_ink: Bool

    def __init__(out self):
        self.advance = 0.0
        self.min_x = 0.0
        self.max_x = 0.0
        self.min_y = 0.0
        self.max_y = 0.0
        self.has_ink = False

    def add_point(mut self, x: Float64, y: Float64):
        """Expand the glyph ink bounding box to include `(x, y)`."""
        if not self.has_ink:
            self.min_x = x
            self.max_x = x
            self.min_y = y
            self.max_y = y
            self.has_ink = True
        else:
            if x < self.min_x:
                self.min_x = x
            if x > self.max_x:
                self.max_x = x
            if y < self.min_y:
                self.min_y = y
            if y > self.max_y:
                self.max_y = y


struct ShxMetricsFont(Copyable, Movable):
    """Validated SHX font view for glyph advance and ink measurement."""

    var data: List[UInt8]
    var end: Int
    var count: Int
    var records: Int
    var above: Int
    var below: Int
    var unifont: Bool

    def __init__(out self):
        self.data = List[UInt8]()
        self.end = 0
        self.count = 0
        self.records = 0
        self.above = 0
        self.below = 0
        self.unifont = False

    def _next(
        self,
        i: Int,
        mut at: Int,
        mut id: Int,
        mut payload_start: Int,
        mut length: Int,
    ) -> Bool:
        var entry = at if self.unifont else 30 + 4 * i
        if self.end - entry < 4:
            return False
        id = _le16(self.data, entry)
        length = _le16(self.data, entry + 2)
        if self.unifont:
            at += 4
        if length < 2 or length > self.end - at:
            return False
        payload_start = at
        at += length
        return True


def open_shx_metrics(data: List[UInt8]) -> Optional[ShxMetricsFont]:
    """Open an SHX unifont 1.0 or shapes 1.0/1.1 font for metrics."""
    var size = len(data)
    var font = ShxMetricsFont()
    font.data = data.copy()
    if (
        size >= 31
        and _matches_ascii(data, 0, "AutoCAD-86 unifont 1.0\r\n")
        and data[24] == 0x1A
    ):
        font.unifont = True
        font.end = size
        font.count = _le16(data, 25)
        font.records = 27
        if font.count > (size - font.records) // 6:
            return None
    elif (
        size >= 33
        and _matches_ascii(data, 0, "AutoCAD-86 shapes 1.")
        and (data[20] == UInt8(ord("0")) or data[20] == UInt8(ord("1")))
        and data[21] == 13
        and data[22] == 10
        and data[23] == 0x1A
        and _matches_ascii(data, size - 3, "EOF")
    ):
        font.end = size - 3
        font.count = _le16(data, 28)
        if font.count > (font.end - 30) // 6 or _le16(data, 24) != 0:
            return None
        font.records = 30 + 4 * font.count
    else:
        return None
    if font.count < 2:
        return None
    var at = font.records
    var previous = 0
    var last_id = 0
    for i in range(font.count):  # pragma: no branch
        var id = 0
        var pstart = 0
        var length = 0
        if not font._next(i, at, id, pstart, length):
            return None
        if font.data[pstart + length - 1] != 0:
            return None
        if i == 0:
            if id != 0:
                return None
        elif id <= previous:
            return None
        var name_end = _find_zero(font.data, pstart, pstart + length - 1)
        if name_end < 0:
            return None
        if i == 0:
            var def_start = name_end + 1
            var def_len = (pstart + length) - def_start
            var expected = 6 if font.unifont else 4
            if def_len != expected:
                return None
            var above = Int(font.data[def_start])
            var below = Int(font.data[def_start + 1])
            var mode = Int(font.data[def_start + 2])
            if above == 0 or (mode != 0 and mode != 2):
                return None
            if font.unifont and (
                font.data[def_start + 3] != 0
                or Int(font.data[def_start + 4]) > 2
            ):
                return None
            font.above = above
            font.below = below
        previous = id
        last_id = id
    if at != font.end:
        return None
    if not font.unifont and last_id != _le16(font.data, 26):
        return None
    return font^


struct ShxSegment(Copyable, Movable):
    """One drawn segment of a shape glyph, in design units."""

    var ax: Float64
    var ay: Float64
    var bx: Float64
    var by: Float64

    def __init__(out self, ax: Float64, ay: Float64, bx: Float64, by: Float64):
        self.ax = ax
        self.ay = ay
        self.bx = bx
        self.by = by


struct _ShxState:
    var x: Float64
    var y: Float64
    var scale: Float64
    var stack_x: List[Float64]
    var stack_y: List[Float64]
    var budget: Int
    var down: Bool
    var ink: ShxGlyphMetrics
    var strokes: List[ShxSegment]

    def __init__(out self):
        self.x = 0.0
        self.y = 0.0
        self.scale = 1.0
        self.stack_x = List[Float64]()
        self.stack_y = List[Float64]()
        self.budget = 262144
        self.down = True
        self.ink = ShxGlyphMetrics()
        self.strokes = List[ShxSegment]()

    def move(mut self, raw_dx: Float64, raw_dy: Float64, bulge: Int) -> Bool:
        var dx = raw_dx * self.scale
        var dy = raw_dy * self.scale
        var ex = self.x + dx
        var ey = self.y + dy
        if (
            not (abs(ex) <= 1e12 and abs(ey) <= 1e12)
            or bulge < -127
            or (bulge != 0 and dx == 0.0 and dy == 0.0)
        ):
            return False
        if self.down:
            self.ink.add_point(self.x, self.y)
            self.ink.add_point(ex, ey)
            if bulge == 0:
                self.strokes.append(ShxSegment(self.x, self.y, ex, ey))
            if bulge != 0:
                var xdir: List[Float64] = [1.0, 0.0, -1.0, 0.0]
                var ydir: List[Float64] = [0.0, 1.0, 0.0, -1.0]
                var quadrant = pi * 0.5
                var turn = 2.0 * pi
                var b = Float64(bulge) / 127.0
                var offset = (1.0 - b * b) / (4.0 * b)
                var rx = dx * 0.5 - dy * offset
                var ry = dy * 0.5 + dx * offset
                var cx = self.x + rx
                var cy = self.y + ry
                var radius = hypot(rx, ry)
                var start = atan2(-ry, -rx)
                var sweep = abs(4.0 * atan(b))
                for i in range(4):
                    var d = Float64(i) * quadrant - start
                    var w = (d if bulge > 0 else -d) + turn
                    while w >= turn:
                        w -= turn
                    if w <= sweep:
                        self.ink.add_point(
                            cx + xdir[i] * radius, cy + ydir[i] * radius
                        )
                var steps = 8
                var last_x = self.x
                var last_y = self.y
                var signed = sweep if bulge > 0 else -sweep
                for step in range(1, steps + 1):  # pragma: no branch
                    var t = Float64(step) / Float64(steps)
                    var ang = start + signed * t
                    var px = cx + cos(ang) * radius
                    var py = cy + sin(ang) * radius
                    self.strokes.append(ShxSegment(last_x, last_y, px, py))
                    last_x = px
                    last_y = py
        self.x = ex
        self.y = ey
        return True

    def arc(
        mut self,
        radius: Float64,
        start: Float64,
        sweep: Float64,
    ):
        """Draw or move along an arc that starts at the current point."""
        var cx = self.x - cos(start) * radius
        var cy = self.y - sin(start) * radius
        var end = start + sweep
        var ex = cx + cos(end) * radius
        var ey = cy + sin(end) * radius
        if self.down:
            self.ink.add_point(self.x, self.y)
            var steps = 8
            var parts = Int(abs(sweep) / (pi / 8.0)) + 1
            if parts > steps:
                steps = parts
            var last_x = self.x
            var last_y = self.y
            for step in range(1, steps + 1):  # pragma: no branch
                var t = Float64(step) / Float64(steps)
                var ang = start + sweep * t
                var px = cx + cos(ang) * radius
                var py = cy + sin(ang) * radius
                self.ink.add_point(px, py)
                self.strokes.append(ShxSegment(last_x, last_y, px, py))
                last_x = px
                last_y = py
        self.x = ex
        self.y = ey


def _shx_exec(
    font: ShxMetricsFont,
    glyph: Int,
    mut state: _ShxState,
    nesting: Int,
) -> Bool:
    if glyph == 0 or nesting == 16:
        return False
    var x2: List[Int] = [2, 2, 2, 1, 0, -1, -2, -2, -2, -2, -2, -1, 0, 1, 2, 2]
    var y2: List[Int] = [0, 1, 2, 2, 2, 2, 2, 1, 0, -1, -2, -2, -2, -2, -2, -1]
    var operands: List[Int] = [0, 0, 0, 1, 1, 0, 0, 1, 2, 0, 2, 5, 3, 0, 0]
    var at = font.records
    var found = False
    var pstart = 0
    var length = 0
    for i in range(font.count):  # pragma: no branch
        if state.budget == 0:
            return False
        var id = 0
        if not font._next(i, at, id, pstart, length):
            return False
        state.budget -= 1
        if id == glyph:
            found = True
            break
        if id > glyph:
            return False
    if not found:
        return False
    var end = pstart + length
    var name_end = _find_zero(font.data, pstart, end - 1)
    if name_end < 0:
        return False
    var p = name_end + 1
    var skip = False
    state.down = True
    while p < end and state.budget > 0:
        var op = Int(font.data[p])
        p += 1
        state.budget -= 1
        if op == 0:
            return (not skip) and (p == end)
        if op == 14:
            if skip:
                return False
            skip = True
            continue
        if op == 15:
            return False
        var n = operands[op] if op < 15 else 0
        if op == 7 and font.unifont:
            n = 2
        if op == 9 or op == 13:
            while True:
                if state.budget == 0 or end - p < 2:
                    return False
                state.budget -= 1
                var dx_b = Int(font.data[p])
                var dy_b = Int(font.data[p + 1])
                p += 2
                if dx_b == 0 and dy_b == 0:
                    break
                var bulge = 0
                if op == 13:
                    if p == end:
                        return False
                    bulge = _signed_byte(Int(font.data[p]))
                    p += 1
                if not skip:
                    if not state.move(
                        Float64(_signed_byte(dx_b)),
                        Float64(_signed_byte(dy_b)),
                        bulge,
                    ):
                        return False
        else:
            if end - p < n:
                return False
            var arg = p
            p += n
            if not skip:
                if op > 15:
                    var vlen = Float64(op >> 4) * 0.5
                    _ = state.move(
                        Float64(x2[op & 15]) * vlen,
                        Float64(y2[op & 15]) * vlen,
                        0,
                    )
                elif op == 1 or op == 2:
                    state.down = op == 1
                elif op == 3 or op == 4:
                    var factor = Int(font.data[arg])
                    if factor == 0:
                        return False
                    if op == 3:
                        state.scale /= Float64(factor)
                    else:
                        state.scale *= Float64(factor)
                    if not (state.scale >= 1e-12 and state.scale <= 1e12):
                        return False
                elif op == 5:
                    if len(state.stack_x) >= 32:
                        return False
                    state.stack_x.append(state.x)
                    state.stack_y.append(state.y)
                elif op == 6:
                    if len(state.stack_x) == 0:
                        return False
                    state.x = state.stack_x.pop()
                    state.y = state.stack_y.pop()
                elif op == 7:
                    var sub = (Int(font.data[arg]) << 8) | Int(
                        font.data[arg + 1]
                    ) if font.unifont else Int(font.data[arg])
                    if not _shx_exec(font, sub, state, nesting + 1):
                        return False
                elif op == 8 or op == 12:
                    var bulge = (
                        _signed_byte(Int(font.data[arg + 2])) if op == 12 else 0
                    )
                    if not state.move(
                        Float64(_signed_byte(Int(font.data[arg]))),
                        Float64(_signed_byte(Int(font.data[arg + 1]))),
                        bulge,
                    ):
                        return False
                else:  # op == 10 or op == 11
                    var start_off = 0
                    var end_off = 0
                    var radius: Int
                    var spec: Int
                    if op == 10:
                        radius = Int(font.data[arg])
                        spec = _signed_byte(Int(font.data[arg + 1]))
                    else:
                        start_off = Int(font.data[arg])
                        end_off = Int(font.data[arg + 1])
                        radius = Int(font.data[arg + 2]) * 256 + Int(
                            font.data[arg + 3]
                        )
                        spec = _signed_byte(Int(font.data[arg + 4]))
                    if radius == 0:
                        return False
                    var clockwise = spec < 0
                    var mag = spec if spec >= 0 else -spec
                    var start_oct = (mag >> 4) & 7
                    var count = mag & 7
                    var start = (
                        (
                            Float64(start_oct) * 45.0
                            + Float64(start_off) * 45.0 / 256.0
                        )
                        * pi
                        / 180.0
                    )
                    var sweep: Float64
                    if count == 0:
                        sweep = 2.0 * pi
                    else:
                        var end_oct = (
                            (start_oct + count - 1)
                            % 8 if not clockwise else (start_oct - count + 1)
                            % 8
                        )
                        var end = (
                            (
                                Float64(end_oct) * 45.0
                                + Float64(end_off) * 45.0 / 256.0
                            )
                            * pi
                            / 180.0
                        )
                        sweep = end - start
                        if clockwise:
                            if sweep >= 0.0:
                                sweep -= 2.0 * pi
                        elif sweep <= 0.0:
                            sweep += 2.0 * pi
                    if clockwise:
                        sweep = -abs(sweep) if count != 0 else -2.0 * pi
                    state.arc(Float64(radius) * state.scale, start, sweep)
        skip = False
    return False


def measure_shx_glyph(
    font: ShxMetricsFont, glyph: Int
) -> Optional[ShxGlyphMetrics]:
    """Measure the horizontal advance and visible ink bounds of `glyph`."""
    if glyph < 0 or glyph > 0xFFFF or len(font.data) == 0:
        return None
    var state = _ShxState()
    if (
        not _shx_exec(font, glyph, state, 0)
        or len(state.stack_x) != 0
        or abs(state.y) > 1e-8
        or abs(state.scale - 1.0) > 1e-8
        or state.x < 0.0
    ):
        return None
    var out = state.ink.copy()
    out.advance = state.x
    return out^


def shx_named_glyph(font: ShxMetricsFont, name: String) -> Int:
    """Return the glyph number of a shape name, or minus one."""
    var want = name.upper()
    var at = font.records
    for i in range(font.count):  # pragma: no branch
        var id = 0
        var pstart = 0
        var length = 0
        if not font._next(i, at, id, pstart, length):
            return -1
        var stop = _find_zero(font.data, pstart, pstart + length - 1)
        if stop < 0:
            return -1
        var got = String(from_utf8_lossy=font.data[pstart:stop]).upper()
        if got == want:
            return id
    return -1


def shx_glyph_strokes(
    font: ShxMetricsFont, glyph: Int
) -> Optional[List[ShxSegment]]:
    """Return the drawn segments of one glyph, in design units."""
    if glyph < 0 or glyph > 0xFFFF or len(font.data) == 0:
        return None
    var state = _ShxState()
    if not _shx_exec(font, glyph, state, 0) or len(state.stack_x) != 0:
        return None
    return state.strokes.copy()
