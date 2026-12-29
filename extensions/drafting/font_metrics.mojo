# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""TrueType sfnt glyph metrics and tolerance-frame (FCF) longitudinal width.

Reads `cmap` format 4, `head`, `hhea`, `maxp`, `hmtx`, `loca`, and `glyf`
tables from TrueType font bytes, measures single-line glyph advances and
bounds normalized to outline `'H'` cap height, and computes tolerance frame
(LEADER group 40) row extents including inline `{\\Fgdt;...}` GDT symbols
and uniform `{\\Hx...;}` / `{\\W...;}` overrides.
"""

from extensions.drafting.shx import (
    ShxMetricsFont,
    measure_shx_glyph,
    open_shx_metrics,
    read_drawing_font,
)
from std.math import isfinite


def _be16(data: List[UInt8], offset: Int) -> Int:
    return (Int(data[offset]) << 8) | Int(data[offset + 1])


def _sbe16(data: List[UInt8], offset: Int) -> Int:
    var w = _be16(data, offset)
    return w if w < 0x8000 else w - 0x10000


def _be32(data: List[UInt8], offset: Int) -> Int:
    return (_be16(data, offset) << 16) | _be16(data, offset + 2)


def _find_table(data: List[UInt8], tag: String) -> Tuple[Int, Int]:
    """Return `(offset, size)` of an sfnt table, or `(0, 0)` if missing."""
    var size = len(data)
    var tables = _be16(data, 4)
    if tables > (size - 12) // 16:
        return (0, 0)
    var tb = tag.as_bytes()
    for i in range(tables):
        var p = 12 + 16 * i
        if (
            data[p] == tb[0]
            and data[p + 1] == tb[1]
            and data[p + 2] == tb[2]
            and data[p + 3] == tb[3]
        ):
            var offset = _be32(data, p + 8)
            var length = _be32(data, p + 12)
            if offset <= size and length <= size - offset:
                return (offset, length)
            return (0, 0)
    return (0, 0)


struct TtfGlyphMetrics(Copyable, Movable):
    """TrueType glyph horizontal bounds and advance width in font units."""

    var left: Int
    var right: Int
    var top: Int
    var advance: Int

    def __init__(out self, left: Int, right: Int, top: Int, advance: Int):
        self.left = left
        self.right = right
        self.top = top
        self.advance = advance


struct TtfMetricsFont(Copyable, Movable):
    """Validated TrueType sfnt table index for horizontal metric lookup."""

    var data: List[UInt8]
    var cmap_off: Int
    var cmap_len: Int
    var glyf_off: Int
    var glyf_len: Int
    var loca_off: Int
    var loca_len: Int
    var hmtx_off: Int
    var hmtx_len: Int
    var glyphs: Int
    var metrics: Int
    var long_loca: Bool
    var cap: Int

    def __init__(out self):
        self.data = List[UInt8]()
        self.cmap_off = 0
        self.cmap_len = 0
        self.glyf_off = 0
        self.glyf_len = 0
        self.loca_off = 0
        self.loca_len = 0
        self.hmtx_off = 0
        self.hmtx_len = 0
        self.glyphs = 0
        self.metrics = 0
        self.long_loca = False
        self.cap = 0

    def glyph_id(self, ch: Int) -> Int:
        """Look up the TrueType glyph index for Unicode code point `ch`."""
        var p = self.cmap_off
        var n = _be16(self.data, p + 6) // 2
        if n == 0 or n > (self.cmap_len - 16) // 8:
            return 0
        for i in range(n):  # pragma: no branch
            var end_code = _be16(self.data, p + 14 + 2 * i)
            if ch > end_code:
                continue
            var start_code = _be16(self.data, p + 16 + 2 * (n + i))
            if ch < start_code:
                return 0
            var delta = _be16(self.data, p + 16 + 2 * (2 * n + i))
            var range_rel = 16 + 2 * (3 * n + i)
            var range_val = _be16(self.data, p + range_rel)
            if range_val == 0:
                return (ch + delta) & 0xFFFF
            var g_rel = range_rel + range_val + 2 * (ch - start_code)
            if g_rel > self.cmap_len - 2:
                return 0
            var g = _be16(self.data, p + g_rel)
            return (g + delta) & 0xFFFF if g != 0 else 0
        return 0

    def glyph(self, ch: Int) -> Optional[TtfGlyphMetrics]:
        """Return advance and ink bounds for code point `ch`, or `None`."""
        var g = self.glyph_id(ch)
        if g == 0 or g >= self.glyphs:
            return None
        var start: Int
        var end: Int
        if self.long_loca:
            start = _be32(self.data, self.loca_off + 4 * g)
            end = _be32(self.data, self.loca_off + 4 * (g + 1))
        else:
            start = 2 * _be16(self.data, self.loca_off + 2 * g)
            end = 2 * _be16(self.data, self.loca_off + 2 * (g + 1))
        if (
            end < start
            or end > self.glyf_len
            or (start != end and end - start < 10)
        ):
            return None
        var left = 0
        var right = 0
        var top = 0
        if end != start:
            left = _sbe16(self.data, self.glyf_off + start + 2)
            right = _sbe16(self.data, self.glyf_off + start + 6)
            top = _sbe16(self.data, self.glyf_off + start + 8)
            if left > right:
                return None
        var metric = g if g < self.metrics else self.metrics - 1
        var advance = _be16(self.data, self.hmtx_off + 4 * metric)
        return TtfGlyphMetrics(left, right, top, advance)


def open_ttf_metrics(data: List[UInt8]) -> Optional[TtfMetricsFont]:
    """Open TrueType font bytes for horizontal outline metrics."""
    if len(data) < 12 or _be32(data, 0) != 0x00010000:
        return None
    var cmap = _find_table(data, "cmap")
    var head = _find_table(data, "head")
    var hhea = _find_table(data, "hhea")
    var maxp = _find_table(data, "maxp")
    var hmtx = _find_table(data, "hmtx")
    var loca = _find_table(data, "loca")
    var glyf = _find_table(data, "glyf")
    if (
        cmap[1] < 4
        or head[1] < 54
        or hhea[1] < 36
        or maxp[1] < 6
        or glyf[1] == 0
    ):
        return None
    var f = TtfMetricsFont()
    f.data = data.copy()
    f.hmtx_off = hmtx[0]
    f.hmtx_len = hmtx[1]
    f.loca_off = loca[0]
    f.loca_len = loca[1]
    f.glyf_off = glyf[0]
    f.glyf_len = glyf[1]
    var long_loca = _be16(data, head[0] + 50)
    f.glyphs = _be16(data, maxp[0] + 4)
    f.metrics = _be16(data, hhea[0] + 34)
    if (
        long_loca > 1
        or f.metrics == 0
        or f.metrics > f.glyphs
        or f.loca_len < (f.glyphs + 1) * (4 if long_loca == 1 else 2)
        or f.hmtx_len < 4 * f.metrics
    ):
        return None
    f.long_loca = long_loca == 1
    var count = _be16(data, cmap[0] + 2)
    if count > (cmap[1] - 4) // 8:
        return None
    var rank = 0
    for i in range(count):
        var rec = cmap[0] + 4 + 8 * i
        var platform = _be16(data, rec)
        var encoding = _be16(data, rec + 2)
        var priority = 2 if (platform == 3 and encoding == 1) else (
            1 if platform == 0 else 0
        )
        var offset = _be32(data, rec + 4)
        if priority <= rank or offset > cmap[1] - 4:
            continue
        if _be16(data, cmap[0] + offset) != 4:
            continue
        var length = _be16(data, cmap[0] + offset + 2)
        if length < 16 or length > cmap[1] - offset:
            continue
        f.cmap_off = cmap[0] + offset
        f.cmap_len = length
        rank = priority
    if rank == 0:
        return None
    var cap_glyph = f.glyph(ord("H"))
    if not cap_glyph or cap_glyph.value().top <= 0:
        return None
    f.cap = cap_glyph.value().top
    return f^


struct FcfFontCache(Copyable, Movable):
    """Loaded primary font (TTF or SHX) and optional `gdt.shx` symbol font."""

    var primary_kind: Int  # 0=none, 1=TTF, 2=SHX
    var primary_ttf: TtfMetricsFont
    var primary_shx: ShxMetricsFont
    var gdt_kind: Int
    var gdt_shx: ShxMetricsFont
    var tried_gdt: Bool
    var drawing_path: String
    var resource_dirs: List[String]

    def __init__(out self, drawing_path: String, resource_dirs: List[String]):
        self.primary_kind = 0
        self.primary_ttf = TtfMetricsFont()
        self.primary_shx = ShxMetricsFont()
        self.gdt_kind = 0
        self.gdt_shx = ShxMetricsFont()
        self.tried_gdt = False
        self.drawing_path = drawing_path
        self.resource_dirs = resource_dirs.copy()

    def load_primary_bytes(mut self, data: List[UInt8], has_eed: Bool = False):
        """Parse primary font metrics from raw TTF or SHX bytes."""
        self.primary_kind = 0
        var ttf = open_ttf_metrics(data)
        if ttf:
            self.primary_ttf = ttf.take()
            self.primary_kind = 1
            return
        if not has_eed:
            var shx = open_shx_metrics(data)
            if shx:
                self.primary_shx = shx.take()
                self.primary_kind = 2

    def load_gdt_bytes(mut self, data: List[UInt8]):
        """Parse `gdt.shx` symbol metrics from raw SHX bytes."""
        self.tried_gdt = True
        self.gdt_kind = 0
        var shx = open_shx_metrics(data)
        if shx:
            self.gdt_shx = shx.take()
            self.gdt_kind = 2

    def ensure_gdt(mut self):
        """Lazily locate and load `gdt.shx` from search directories."""
        if self.tried_gdt:
            return
        self.tried_gdt = True
        var maybe = read_drawing_font(
            self.drawing_path, "gdt.shx", self.resource_dirs
        )
        if maybe:
            self.load_gdt_bytes(maybe.value())


def _ci_prefix(bytes: Span[UInt8, _], at: Int, stop: Int, text: String) -> Bool:
    var tb = text.as_bytes()
    if stop - at < len(tb):
        return False
    for i in range(len(tb)):  # pragma: no branch
        var a = Int(bytes[at + i])
        var b = Int(tb[i])
        if a >= ord("A") and a <= ord("Z"):
            a += 32
        if b >= ord("A") and b <= ord("Z"):
            b += 32
        if a != b:
            return False
    return True


def _parse_positive_decimal(
    bytes: Span[UInt8, _], start: Int, stop: Int
) -> Tuple[Bool, Float64, Int]:
    var p = start
    var dot = False
    while p < stop:
        var b = Int(bytes[p])
        if b >= ord("0") and b <= ord("9"):
            p += 1
        elif b == ord(".") and not dot:
            dot = True
            p += 1
        else:
            break
    if p == start:
        return (False, 0.0, start)
    var s = String(from_utf8_lossy=bytes[start:p])
    try:
        var val = Float64(s)
        if not isfinite(val) or val <= 0.0:
            return (False, 0.0, p)
        return (True, val, p)
    except:
        return (False, 0.0, p)


def fcf_run_width(
    mut cache: FcfFontCache,
    raw: String,
    start: Int,
    stop: Int,
) -> Optional[Float64]:
    """Measure one tolerance-frame text run in normalized cap-height units."""
    var bytes = raw.as_bytes()
    var p = start
    var pen = 0.0
    var left = 0.0
    var right = 0.0
    var first_advance = 0.0
    var has_ink = False
    var any_char = False
    var starts_ttf = False
    while p < stop:
        var ch = Int(bytes[p])
        var gdt = False
        if (
            stop - p >= 9
            and _ci_prefix(bytes, p, stop, "{\\Fgdt;")
            and bytes[p + 8] == UInt8(ord("}"))
        ):
            ch = Int(bytes[p + 7])
            p += 9
            gdt = True
        elif (
            ch == ord("\\")
            and any_char
            and stop - p >= 2
            and bytes[p + 1] == UInt8(ord("~"))
        ):
            ch = 0xA0
            p += 2
        elif (
            ch == ord("\\")
            or ch == ord("{")
            or ch == ord("}")
            or (
                ch == ord("%")
                and p + 1 < stop
                and bytes[p + 1] == UInt8(ord("%"))
            )
        ):
            return None
        elif (
            ch == 0xC2
            and p + 1 < stop
            and (bytes[p + 1] == 0xA0 or bytes[p + 1] == 0xB5)
        ):
            ch = Int(bytes[p + 1])
            p += 2
        else:
            p += 1
        if (ch < 32 or ch > 126) and ch != 0xA0 and ch != 0xB5:
            return None
        var units: Float64
        var lo: Float64
        var hi: Float64
        var advance: Float64
        var ink: Bool
        var is_ttf = False
        if gdt:
            cache.ensure_gdt()
            if cache.gdt_kind != 2:
                return None
            var gm = measure_shx_glyph(cache.gdt_shx, ch)
            if not gm:
                return None
            var g = gm.value().copy()
            units = Float64(cache.gdt_shx.above)
            lo = g.min_x
            hi = g.max_x
            advance = g.advance
            ink = g.has_ink
        elif cache.primary_kind == 1:
            is_ttf = True
            if ch == 0xA0:
                ch = 32
            if ch == 0xB5:
                return None
            var gm = cache.primary_ttf.glyph(ch)
            if not gm:
                return None
            var g = gm.value().copy()
            units = Float64(cache.primary_ttf.cap)
            lo = Float64(g.left) if (g.left > 0 and not any_char) else 0.0
            hi = Float64(g.right)
            advance = Float64(g.advance)
            ink = ch != 32
        elif cache.primary_kind == 2:
            var gm = measure_shx_glyph(cache.primary_shx, ch)
            if not gm:
                return None
            var g = gm.value().copy()
            units = Float64(cache.primary_shx.above)
            lo = g.min_x
            hi = g.max_x
            advance = g.advance
            ink = g.has_ink
        else:
            return None
        if ink:
            var edge = pen + hi / units
            if not has_ink:
                left = lo / units
                right = edge
                has_ink = True
            elif edge > right:
                right = edge
        pen += advance / units
        if not any_char:
            first_advance = pen
            starts_ttf = is_ttf
        any_char = True
    if not any_char:
        return None
    if has_ink:
        return right - left
    return first_advance if starts_ttf else pen


def fcf_cell_width(
    mut cache: FcfFontCache,
    raw: String,
    first_in: Int,
    last_in: Int,
    base_height: Float64,
    style_width: Float64 = 1.0,
    style_height: Float64 = 0.0,
) -> Optional[Float64]:
    """Measure one tolerance-frame cell, handling uniform `{\\Hx;}`/`{\\W;}`."""
    if (
        style_width <= 0.0
        or not isfinite(style_width)
        or style_height < 0.0
        or not isfinite(style_height)
    ):
        return None
    var height = style_height if style_height > 0.0 else base_height
    var factor = style_width
    var first = first_in
    var last = last_in
    var bytes = raw.as_bytes()
    if (
        last - first >= 7
        and bytes[first] == UInt8(ord("{"))
        and bytes[first + 1] == UInt8(ord("\\"))
        and (
            bytes[first + 2] == UInt8(ord("H"))
            or bytes[first + 2] == UInt8(ord("W"))
        )
        and bytes[last - 1] == UInt8(ord("}"))
    ):
        var parsed = _parse_positive_decimal(bytes, first + 3, last - 1)
        if not parsed[0]:
            return None
        var mult = parsed[1]
        var p = parsed[2]
        if bytes[first + 2] == UInt8(ord("H")):
            if p >= last - 1 or bytes[p] != UInt8(ord("x")):
                return None
            p += 1
            height *= mult
        else:
            factor = mult
        if p >= last - 1 or bytes[p] != UInt8(ord(";")):
            return None
        first = p + 1
        last -= 1
    var w = fcf_run_width(cache, raw, first, last)
    if not w:
        return None
    var result = w.value() * height * factor
    if not isfinite(result):
        return None
    return result


def fcf_longitudinal_extent(
    mut cache: FcfFontCache,
    frame_text: String,
    text_height: Float64,
    style_width: Float64 = 1.0,
    style_height: Float64 = 0.0,
) -> Float64:
    """Compute the longitudinal span (LEADER group 40) of a tolerance frame.

    Returns 0.0 when a cell cannot be measured, or 1.0 for an empty frame.
    """
    if text_height <= 0.0 or not isfinite(text_height):
        return 0.0
    var bytes = frame_text.as_bytes()
    var n = len(bytes)
    var first = 0
    var p = 0
    var max_row = 0.0
    var row = 0.0
    while True:
        while p < n and bytes[p] != 10 and not _ci_prefix(bytes, p, n, "%%v"):
            p += 1
        if p != first:
            var cw = fcf_cell_width(
                cache,
                frame_text,
                first,
                p,
                text_height,
                style_width,
                style_height,
            )
            if not cw:
                return 0.0
            row += text_height + cw.value()
            if not isfinite(row):
                return 0.0
        if p < n and bytes[p] == UInt8(ord("%")):
            p += 3
            first = p
        else:
            if row > max_row:
                max_row = row
            if p >= n:
                break
            p += 1
            first = p
            row = 0.0
    return max_row if max_row > 0.0 else 1.0
