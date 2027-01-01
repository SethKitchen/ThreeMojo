# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Vector page drawing for `PDFUNDERLAY`, `DWFUNDERLAY`, and `DGNUNDERLAY`.

Extracts vector strokes from:

- **PDF** (`%PDF-`): parses indirect objects, walks `/Root -> /Pages -> /Kids`,
  inflates `/FlateDecode` content streams with `render.inflate.zlib_inflate`,
  and interprets path, transform, XObject and text operators.
- **DWFx / XPS** (`PK\\x03\\x04`): unzips FixedPage XML entries with
  `loaders.zip.unzip`, parses them with `loaders.xml.parse_xml`, and interprets
  `<Canvas>`/`<Path>` elements with `RenderTransform` and XPS path `Data`.
- **DGN V7 / ISFF**: decodes Type 9 TCB master-unit scale and Line (3),
  LineString (4), Shape (6), Curve (11), Ellipse (15), and Arc (16) elements.
  The separate DGN V8 reader handles compound files.
"""

from extensions.drafting.dgn_v8 import decode_dgn_v8_strokes
from extensions.drafting.drawing import Drawing, text_entity
from extensions.drafting.dwf_w2d import decode_w2d_strokes, sheet_index
from extensions.drafting.ids import LayerId
from extensions.drafting.sheet import clipped_polygon, clipped_strokes
from extensions.drafting.shx import path_leaf
from extensions.drafting.strokes import (
    AttachmentInstance,
    Stroke,
    attachment_instances,
)
from extensions.drafting.text import text_strokes
from extensions.sdf.vector import V3, v3
from loaders.font import Font
from loaders.image_file import decode_image
from loaders.xml import NO_ELEMENT, XmlDocument, parse_xml
from loaders.zip import unzip
from render.inflate import zlib_inflate
from render.png import DecodedImage
from render.srgb import SRGB
from std.collections import Dict, List
from std.math import atan2, cos, pi, sin, sqrt
from units.si import Angle64, RADIAN


struct UnderlayImage(Movable):
    """A decoded raster XObject extracted from an underlay page."""

    var bounds: List[V3]
    """The four transformed corners of the image in page coordinates."""
    var image: DecodedImage
    """The decoded RGBA8 image samples."""

    def __init__(out self, var bounds: List[V3], var image: DecodedImage):
        """Create an underlay image with its page-space corners and pixels."""
        self.bounds = bounds^
        self.image = image^


struct UnderlayPage(Movable):
    """Decoded vector geometry and raster images for one underlay page."""

    var path: String
    """The underlay file path stored on the entity."""
    var page: String
    """The selected page name or 1-based page number."""
    var width: Float64
    """Page width in native page units."""
    var height: Float64
    """Page height in native page units."""
    var strokes: List[Stroke]
    """Decoded vector segments in page coordinates."""
    var images: List[UnderlayImage]
    """Decoded raster XObjects placed in page coordinates."""

    def __init__(
        out self,
        path: String,
        page: String,
        width: Float64,
        height: Float64,
        var strokes: List[Stroke],
        var images: List[UnderlayImage] = List[UnderlayImage](),
    ):
        """Create a decoded underlay page."""
        self.path = path
        self.page = page
        self.width = width
        self.height = height
        self.strokes = strokes^
        self.images = images^


struct _Affine(Copyable, Movable):
    """2D affine matrix `[a, b, c, d, e, f]` matching PDF/XPS conventions."""

    var a: Float64
    var b: Float64
    var c: Float64
    var d: Float64
    var e: Float64
    var f: Float64

    def __init__(
        out self,
        a: Float64 = 1.0,
        b: Float64 = 0.0,
        c: Float64 = 0.0,
        d: Float64 = 1.0,
        e: Float64 = 0.0,
        f: Float64 = 0.0,
    ):
        self.a = a
        self.b = b
        self.c = c
        self.d = d
        self.e = e
        self.f = f

    def mul(self, rhs: _Affine) -> _Affine:
        """Return `rhs * self` (applying `rhs` in the current coordinate space).
        """
        return _Affine(
            rhs.a * self.a + rhs.b * self.c,
            rhs.a * self.b + rhs.b * self.d,
            rhs.c * self.a + rhs.d * self.c,
            rhs.c * self.b + rhs.d * self.d,
            rhs.e * self.a + rhs.f * self.c + self.e,
            rhs.e * self.b + rhs.f * self.d + self.f,
        )

    def apply(self, x: Float64, y: Float64) -> V3:
        """Transform a 2D point into 3D with `z = 0`."""
        return v3(
            self.a * x + self.c * y + self.e,
            self.b * x + self.d * y + self.f,
            0.0,
        )


def _path_dir(path: String) -> String:
    """Return the directory prefix of a path, keeping its trailing slash."""
    var raw = path.as_bytes()
    var stop = 0
    for i in range(len(raw)):
        if raw[i] == UInt8(ord("/")) or raw[i] == UInt8(ord("\\")):
            stop = i + 1
    return String(from_utf8_lossy=raw[:stop])


def _is_relative_path(path: String, leaf: String) -> Bool:
    """Return whether a path is relative and contains a directory component."""
    if path == leaf or path.byte_length() == 0:
        return False
    var b = path.as_bytes()
    if b[0] == UInt8(ord("/")) or b[0] == UInt8(ord("\\")):
        return False
    if len(b) > 1 and b[1] == UInt8(ord(":")):
        return False
    return True


def _join_path(dir_path: String, file_name: String) -> String:
    """Join a directory prefix and a filename using `/` when needed."""
    if dir_path.byte_length() == 0:
        return file_name
    var b = dir_path.as_bytes()
    var last = b[len(b) - 1]
    if last == UInt8(ord("/")) or last == UInt8(ord("\\")):
        return dir_path + file_name
    return dir_path + "/" + file_name


def _try_read_bytes(path: String) -> Optional[List[UInt8]]:
    """Return the bytes of a file, or `None` if it cannot be opened."""
    try:
        with open(path, "r") as f:
            return f.read_bytes()
    except:
        return None


def _parse_page_index(page: String) -> Int:
    """Parse a 1-based page number, defaulting to `0` (first page)."""
    var raw = page.as_bytes()
    var value = 0
    var any = False
    for i in range(len(raw)):
        var ch = Int(raw[i])
        if ch >= ord("0") and ch <= ord("9"):
            value = value * 10 + (ch - ord("0"))
            any = True
        elif any:
            break
    if not any or value <= 0:
        return 0
    return value - 1


def _is_space(ch: Int) -> Bool:
    return ch == 32 or ch == 9 or ch == 10 or ch == 13 or ch == 12 or ch == 0


def _is_pdf_delim(ch: Int) -> Bool:
    return (
        ch == ord("(")
        or ch == ord(")")
        or ch == ord("<")
        or ch == ord(">")
        or ch == ord("[")
        or ch == ord("]")
        or ch == ord("{")
        or ch == ord("}")
        or ch == ord("/")
        or ch == ord("%")
    )


def _parse_float(text: String, mut ok: Bool) -> Float64:
    """Parse a decimal floating-point number strictly."""
    ok = False
    var b = text.as_bytes()
    var n = len(b)
    if n == 0:
        return 0.0
    var i = 0
    var sign = 1.0
    if b[i] == UInt8(ord("-")):
        sign = -1.0
        i += 1
    elif b[i] == UInt8(ord("+")):
        i += 1
    var integer = 0.0
    var frac = 0.0
    var scale = 1.0
    var digits = False
    while i < n and b[i] >= UInt8(ord("0")) and b[i] <= UInt8(ord("9")):
        integer = integer * 10.0 + Float64(Int(b[i]) - ord("0"))
        digits = True
        i += 1
    if i < n and b[i] == UInt8(ord(".")):
        i += 1
        while i < n and b[i] >= UInt8(ord("0")) and b[i] <= UInt8(ord("9")):
            scale *= 0.1
            frac += Float64(Int(b[i]) - ord("0")) * scale
            digits = True
            i += 1
    if not digits:
        return 0.0
    var value = sign * (integer + frac)
    if i < n and (b[i] == UInt8(ord("e")) or b[i] == UInt8(ord("E"))):
        i += 1
        var esign = 1
        if i < n and b[i] == UInt8(ord("-")):
            esign = -1
            i += 1
        elif i < n and b[i] == UInt8(ord("+")):
            i += 1
        var exp_val = 0
        var edigits = False
        while i < n and b[i] >= UInt8(ord("0")) and b[i] <= UInt8(ord("9")):
            exp_val = exp_val * 10 + (Int(b[i]) - ord("0"))
            edigits = True
            i += 1
        if not edigits:
            return 0.0
        var mult = 1.0
        var step = 10.0 if esign > 0 else 0.1
        for _ in range(min(exp_val, 308)):
            mult *= step
        value *= mult
    if i != n:
        return 0.0
    ok = True
    return value


def _parse_int(text: String, mut ok: Bool) -> Int:
    """Parse a signed base-10 integer."""
    ok = False
    var b = text.as_bytes()
    var n = len(b)
    if n == 0:
        return 0
    var i = 0
    var sign = 1
    if b[i] == UInt8(ord("-")):
        sign = -1
        i += 1
    elif b[i] == UInt8(ord("+")):
        i += 1
    if i >= n:
        return 0
    var val = 0
    while i < n:
        var ch = Int(b[i])
        if ch < ord("0") or ch > ord("9"):
            return 0
        val = val * 10 + (ch - ord("0"))
        i += 1
    ok = True
    return sign * val


def _slice_str(bytes: List[UInt8], start: Int, end: Int) -> String:
    """Return a UTF-8 lossy string from a byte range."""
    if start >= end or start < 0:
        return String("")
    var stop = min(end, len(bytes))
    return String(from_utf8_lossy=bytes[start:stop])


def _find_bytes(
    haystack: List[UInt8], needle: String, start: Int, limit: Int
) -> Int:
    """Return the first index of an ASCII needle in `[start, limit)`, or `-1`.
    """
    var nb = needle.as_bytes()
    var nlen = len(nb)
    var stop = min(limit, len(haystack)) - nlen
    if nlen == 0 or start > stop:
        return -1
    var i = start
    while i <= stop:
        var matched = True
        for j in range(nlen):  # pragma: no branch
            if haystack[i + j] != nb[j]:
                matched = False
                break
        if matched:
            return i
        i += 1
    return -1


def _append_cubic(
    a: V3,
    c1: V3,
    c2: V3,
    b: V3,
    steps: Int,
    layer: LayerId,
    color: Int,
    mut out: List[Stroke],
):
    """Append a sampled cubic Bezier curve as straight strokes."""
    var count = max(2, steps)
    var prev = a
    for i in range(1, count + 1):  # pragma: no branch
        var t = Float64(i) / Float64(count)
        var u = 1.0 - t
        var b0 = u * u * u
        var b1 = 3.0 * u * u * t
        var b2 = 3.0 * u * t * t
        var b3 = t * t * t
        var next = v3(
            b0 * a.x + b1 * c1.x + b2 * c2.x + b3 * b.x,
            b0 * a.y + b1 * c1.y + b2 * c2.y + b3 * b.y,
            0.0,
        )
        out.append(Stroke(prev, next, layer, color))
        prev = next


def _append_quadratic(
    a: V3,
    c1: V3,
    b: V3,
    steps: Int,
    layer: LayerId,
    color: Int,
    mut out: List[Stroke],
):
    """Append a sampled quadratic Bezier curve as straight strokes."""
    var count = max(2, steps)
    var prev = a
    for i in range(1, count + 1):  # pragma: no branch
        var t = Float64(i) / Float64(count)
        var u = 1.0 - t
        var next = v3(
            u * u * a.x + 2.0 * u * t * c1.x + t * t * b.x,
            u * u * a.y + 2.0 * u * t * c1.y + t * t * b.y,
            0.0,
        )
        out.append(Stroke(prev, next, layer, color))
        prev = next


# ---------------------------------------------------------------------------
# PDF vector page decoder
# ---------------------------------------------------------------------------


struct _PdfObject(Copyable, Movable):
    """Raw byte spans (or unpacked `/ObjStm` text) for one PDF object."""

    var dict_start: Int
    var dict_end: Int
    var stream_start: Int
    var stream_end: Int
    var has_stream: Bool
    var dict_text: String

    def __init__(
        out self,
        dict_start: Int = 0,
        dict_end: Int = 0,
        stream_start: Int = 0,
        stream_end: Int = 0,
        has_stream: Bool = False,
        dict_text: String = "",
    ):
        self.dict_start = dict_start
        self.dict_end = dict_end
        self.stream_start = stream_start
        self.stream_end = stream_end
        self.has_stream = has_stream
        self.dict_text = dict_text


def _pdf_obj_dict_text(bytes: List[UInt8], obj: _PdfObject) -> String:
    """Return the dictionary text for an indirect or `/ObjStm` PDF object."""
    if obj.dict_text.byte_length() > 0:
        return obj.dict_text
    return _slice_str(bytes, obj.dict_start, obj.dict_end)


def _expand_pdf_objstms(
    bytes: List[UInt8], mut objects: Dict[Int, _PdfObject]
) raises:
    """Unpack embedded indirect objects from `/Type /ObjStm` streams."""
    var ids = List[Int]()
    for item in objects.items():
        if item.value.has_stream:
            ids.append(item.key)
    for idx in range(len(ids)):
        var oid = ids[idx]
        var obj = objects[oid].copy()
        var toks = _pdf_tokens(_pdf_obj_dict_text(bytes, obj))
        var t_at = _pdf_dict_value_index(toks, "/Type")
        if t_at < 0 or toks[t_at] != "/ObjStm":
            continue
        var n_at = _pdf_dict_value_index(toks, "/N")
        var f_at = _pdf_dict_value_index(toks, "/First")
        if n_at < 0 or f_at < 0:
            continue
        var ok_n = False
        var ok_f = False
        var count = _parse_int(toks[n_at], ok_n)
        var first = _parse_int(toks[f_at], ok_f)
        if not (ok_n and ok_f) or count <= 0 or first <= 0:
            continue
        var raw: List[UInt8]
        try:
            raw = _pdf_stream_bytes(bytes, obj, toks)
        except:
            continue
        if first >= len(raw):
            continue
        var hdr = _pdf_tokens(_slice_str(raw, 0, first))
        var pairs = List[Int]()
        var offsets = List[Int]()
        for p in range(count):  # pragma: no branch
            if 2 * p + 1 >= len(hdr):
                break
            var ok1 = False
            var ok2 = False
            var onum = _parse_int(hdr[2 * p], ok1)
            var off = _parse_int(hdr[2 * p + 1], ok2)
            if ok1 and ok2 and onum > 0 and off >= 0:
                pairs.append(onum)
                offsets.append(first + off)
        for p in range(len(pairs)):
            var start = offsets[p]
            var stop = offsets[p + 1] if p + 1 < len(offsets) else len(raw)
            if start < len(raw) and stop > start:
                if pairs[p] not in objects:
                    objects[pairs[p]] = _PdfObject(
                        0, 0, 0, 0, False, _slice_str(raw, start, stop)
                    )


def _decode_pdf_hex_string(tok: String) -> String:
    """Decode a PDF `<...>` hex string token to ASCII/UTF-8 lossy text."""
    var b = tok.as_bytes()
    var out = List[UInt8]()
    var hi = -1
    for i in range(len(b)):
        var c = Int(b[i])
        var v = -1
        if c >= ord("0") and c <= ord("9"):
            v = c - ord("0")
        elif c >= ord("a") and c <= ord("f"):
            v = 10 + c - ord("a")
        elif c >= ord("A") and c <= ord("F"):
            v = 10 + c - ord("A")
        if v < 0:
            continue
        if hi < 0:
            hi = v
        else:
            out.append(UInt8((hi << 4) | v))
            hi = -1
    if hi >= 0:
        out.append(UInt8(hi << 4))
    return String(from_utf8_lossy=out)


def _decode_pdf_literal_string(tok: String) -> String:
    """Decode a PDF `(...)` literal string token, handling standard escapes."""
    var b = tok.as_bytes()
    var n = len(b)
    if n >= 2 and b[0] == UInt8(ord("<")):
        return _decode_pdf_hex_string(tok)
    var out = List[UInt8]()
    var i = 1 if (n > 0 and b[0] == UInt8(ord("("))) else 0
    var stop = n - 1 if (n > 0 and b[n - 1] == UInt8(ord(")"))) else n
    while i < stop:
        if b[i] == UInt8(ord("\\")) and i + 1 < stop:
            i += 1
            var ch = Int(b[i])
            if ch == ord("n"):
                out.append(10)
            elif ch == ord("r"):
                out.append(13)
            elif ch == ord("t"):
                out.append(9)
            elif ch == ord("b"):
                out.append(8)
            elif ch == ord("f"):
                out.append(12)
            elif ch >= ord("0") and ch <= ord("7"):
                var val = ch - ord("0")
                var j = 1
                while (
                    j < 3
                    and i + 1 < stop
                    and b[i + 1] >= UInt8(ord("0"))
                    and b[i + 1] <= UInt8(ord("7"))
                ):
                    i += 1
                    val = val * 8 + (Int(b[i]) - ord("0"))
                    j += 1
                out.append(UInt8(val & 0xFF))
            else:
                out.append(b[i])
        else:
            out.append(b[i])
        i += 1
    return String(from_utf8_lossy=out)


def _decode_pdf_image_xobject(
    bytes: List[UInt8], obj: _PdfObject, toks: List[String]
) -> Optional[DecodedImage]:
    """Decode a PDF `/Subtype /Image` XObject into RGBA8 `DecodedImage`."""
    if not obj.has_stream:
        return None
    var w_at = _pdf_dict_value_index(toks, "/Width")
    var h_at = _pdf_dict_value_index(toks, "/Height")
    if w_at < 0 or h_at < 0:
        return None
    var ok_w = False
    var ok_h = False
    var w = _parse_int(toks[w_at], ok_w)
    var h = _parse_int(toks[h_at], ok_h)
    if not (ok_w and ok_h) or w <= 0 or h <= 0:
        return None
    var data = _pdf_stream_raw(bytes, obj, toks)
    var filters = _pdf_filter_names(toks)
    var samples: List[UInt8]
    for i in range(len(filters)):
        var filt = filters[i]
        if filt == "/DCTDecode" or filt == "/DCT":
            try:
                return decode_image(data)
            except:
                return None
        elif filt == "/FlateDecode" or filt == "/Fl":
            try:
                data = zlib_inflate(data)
            except:
                return None
        elif filt == "/ASCII85Decode" or filt == "/A85":
            data = _pdf_ascii85_decode(data)
        elif filt == "/ASCIIHexDecode" or filt == "/AHx":
            data = _pdf_ascii_hex_decode(data)
        else:
            return None
    samples = data^
    var cs = String("/DeviceRGB")
    var cs_at = _pdf_dict_value_index(toks, "/ColorSpace")
    if cs_at >= 0:
        cs = toks[cs_at]
    var count = w * h
    var pixels = List[UInt8](length=count * 4, fill=255)
    if cs == "/DeviceGray" or cs == "/G":
        if len(samples) < count:
            return None
        for i in range(count):  # pragma: no branch
            var g = samples[i]
            pixels[i * 4] = g
            pixels[i * 4 + 1] = g
            pixels[i * 4 + 2] = g
            pixels[i * 4 + 3] = 255
    elif cs == "/DeviceCMYK" or cs == "/CMYK":
        if len(samples) < count * 4:
            return None
        for i in range(count):  # pragma: no branch
            var c = Float64(Int(samples[i * 4])) / 255.0
            var m = Float64(Int(samples[i * 4 + 1])) / 255.0
            var y = Float64(Int(samples[i * 4 + 2])) / 255.0
            var k = Float64(Int(samples[i * 4 + 3])) / 255.0
            pixels[i * 4] = UInt8(Int(255.0 * (1.0 - c) * (1.0 - k)))
            pixels[i * 4 + 1] = UInt8(Int(255.0 * (1.0 - m) * (1.0 - k)))
            pixels[i * 4 + 2] = UInt8(Int(255.0 * (1.0 - y) * (1.0 - k)))
            pixels[i * 4 + 3] = 255
    else:
        if len(samples) < count * 3:
            return None
        for i in range(count):  # pragma: no branch
            pixels[i * 4] = samples[i * 3]
            pixels[i * 4 + 1] = samples[i * 3 + 1]
            pixels[i * 4 + 2] = samples[i * 3 + 2]
            pixels[i * 4 + 3] = 255
    return DecodedImage(w, h, pixels^, SRGB)


def _pdf_resource_xobjects(
    bytes: List[UInt8],
    objects: Dict[Int, _PdfObject],
    dict_toks: List[String],
) raises -> Dict[String, Int]:
    """Collect `/Resources -> /XObject` name-to-object-id mappings."""
    var out = Dict[String, Int]()
    var res_at = _pdf_dict_value_index(dict_toks, "/Resources")
    if res_at < 0:
        return out^
    var res_toks = dict_toks.copy()
    var r_start = res_at
    if res_at + 2 < len(dict_toks) and dict_toks[res_at + 2] == "R":
        var ok = False
        var rid = _parse_int(dict_toks[res_at], ok)
        if not ok or rid not in objects:
            return out^
        res_toks = _pdf_tokens(_pdf_obj_dict_text(bytes, objects[rid]))
        r_start = 0
    var xo_toks: List[String]
    var x_start: Int
    var depth = 0
    var xo_at = -1
    for i in range(r_start, len(res_toks)):
        if res_toks[i] == "<<":
            depth += 1
        elif res_toks[i] == ">>":
            depth -= 1
            if depth < 0:
                break
        elif depth <= 1 and res_toks[i] == "/XObject" and i + 1 < len(res_toks):
            xo_at = i + 1
            break
    if xo_at < 0:
        return out^
    if xo_at + 2 < len(res_toks) and res_toks[xo_at + 2] == "R":
        var ok = False
        var xid = _parse_int(res_toks[xo_at], ok)
        if not ok or xid not in objects:
            return out^
        xo_toks = _pdf_tokens(_pdf_obj_dict_text(bytes, objects[xid]))
        x_start = 0
    else:
        xo_toks = res_toks^
        x_start = xo_at
    var d = 0
    var i = x_start
    while i < len(xo_toks):
        var t = xo_toks[i]
        if t == "<<":
            d += 1
            i += 1
            continue
        if t == ">>":
            d -= 1
            if d <= 0:
                break
            i += 1
            continue
        if (
            d <= 1
            and t.byte_length() > 1
            and t.as_bytes()[0] == UInt8(ord("/"))
        ):
            if i + 3 < len(xo_toks) and xo_toks[i + 3] == "R":
                var ok = False
                var oid = _parse_int(xo_toks[i + 1], ok)
                if ok:
                    out[t] = oid
                i += 4
                continue
        i += 1
    return out^


def _parse_pdf_objects(bytes: List[UInt8]) -> Dict[Int, _PdfObject]:
    """Scan indirect objects (`N G obj ... endobj`) in a PDF byte buffer."""
    var out = Dict[Int, _PdfObject]()
    var n = len(bytes)
    var pos = 0
    while pos < n:
        var obj_at = _find_bytes(bytes, "obj", pos, n)
        if obj_at < 0:
            break
        var after = obj_at + 3
        if (
            after < n
            and not _is_space(Int(bytes[after]))
            and not _is_pdf_delim(Int(bytes[after]))
        ):
            pos = after
            continue
        var before = obj_at - 1
        if before < 0 or not _is_space(Int(bytes[before])):
            pos = after
            continue
        # Parse generation number then object number backwards.
        while before >= 0 and _is_space(Int(bytes[before])):
            before -= 1
        var gen_end = before + 1
        while (
            before >= 0
            and bytes[before] >= UInt8(ord("0"))
            and bytes[before] <= UInt8(ord("9"))
        ):
            before -= 1
        if (
            before + 1 == gen_end
            or before < 0
            or not _is_space(Int(bytes[before]))
        ):
            pos = after
            continue
        while before >= 0 and _is_space(Int(bytes[before])):
            before -= 1
        var num_end = before + 1
        while (
            before >= 0
            and bytes[before] >= UInt8(ord("0"))
            and bytes[before] <= UInt8(ord("9"))
        ):
            before -= 1
        if before + 1 == num_end:
            pos = after
            continue
        if (
            before >= 0
            and not _is_space(Int(bytes[before]))
            and not _is_pdf_delim(Int(bytes[before]))
        ):
            pos = after
            continue
        var ok = False
        var obj_num = _parse_int(_slice_str(bytes, before + 1, num_end), ok)
        if obj_num <= 0:
            pos = after
            continue
        var endobj_at = _find_bytes(bytes, "endobj", after, n)
        if endobj_at < 0:
            break
        var dict_start = after
        var dict_end = endobj_at
        var stream_kw = _find_bytes(bytes, "stream", after, endobj_at)
        var has_stream = False
        var s_start = 0
        var s_end = 0
        if stream_kw >= 0:
            var sw = stream_kw + 6
            if sw < endobj_at and bytes[sw] == UInt8(ord("\r")):
                sw += 1
            if sw < endobj_at and bytes[sw] == UInt8(ord("\n")):
                sw += 1
                var endstream_at = _find_bytes(
                    bytes, "endstream", sw, endobj_at
                )
                if endstream_at >= 0:
                    dict_end = stream_kw
                    s_start = sw
                    s_end = endstream_at
                    has_stream = True
        out[obj_num] = _PdfObject(
            dict_start, dict_end, s_start, s_end, has_stream
        )
        pos = endobj_at + 6
    return out^


def _pdf_tokens(text: String) -> List[String]:
    """Tokenize a PDF dictionary or content stream fragment."""
    var b = text.as_bytes()
    var n = len(b)
    var out = List[String]()
    var i = 0
    while i < n:
        var ch = Int(b[i])
        if _is_space(ch):
            i += 1
            continue
        if ch == ord("%"):
            while (
                i < n and b[i] != UInt8(ord("\n")) and b[i] != UInt8(ord("\r"))
            ):
                i += 1
            continue
        if ch == ord("("):
            var start = i
            var depth = 1
            i += 1
            while i < n and depth > 0:
                if b[i] == UInt8(ord("\\")) and i + 1 < n:
                    i += 2
                    continue
                if b[i] == UInt8(ord("(")):
                    depth += 1
                elif b[i] == UInt8(ord(")")):
                    depth -= 1
                i += 1
            out.append(String(from_utf8_lossy=b[start:i]))
            continue
        if ch == ord("<"):
            if i + 1 < n and b[i + 1] == UInt8(ord("<")):
                out.append("<<")
                i += 2
                continue
            var start = i
            i += 1
            while i < n and b[i] != UInt8(ord(">")):
                i += 1
            if i < n:
                i += 1
            out.append(String(from_utf8_lossy=b[start:i]))
            continue
        if ch == ord(">"):
            if i + 1 < n and b[i + 1] == UInt8(ord(">")):
                out.append(">>")
                i += 2
                continue
            out.append(">")
            i += 1
            continue
        if (
            ch == ord("[")
            or ch == ord("]")
            or ch == ord("{")
            or ch == ord("}")
            or ch == ord(")")
        ):
            out.append(chr(ch))
            i += 1
            continue
        if ch == ord("/"):
            var start = i
            i += 1
            while (
                i < n
                and not _is_space(Int(b[i]))
                and not _is_pdf_delim(Int(b[i]))
            ):
                i += 1
            out.append(String(from_utf8_lossy=b[start:i]))
            continue
        var start = i
        while (
            i < n and not _is_space(Int(b[i])) and not _is_pdf_delim(Int(b[i]))
        ):
            i += 1
        out.append(String(from_utf8_lossy=b[start:i]))
    return out^


def _pdf_dict_value_index(tokens: List[String], key: String) -> Int:
    """Return the token index of the value following `key` at top dict depth."""
    var depth = 0
    for i in range(len(tokens)):
        var tok = tokens[i]
        if tok == "<<":
            depth += 1
        elif tok == ">>":
            depth -= 1
        elif depth <= 1 and tok == key and i + 1 < len(tokens):
            return i + 1
    return -1


def _pdf_ref_list(tokens: List[String], start: Int) -> List[Int]:
    """Read one indirect reference (`N G R`) or an array `[N G R ...]`."""
    var out = List[Int]()
    if start < 0 or start >= len(tokens):
        return out^
    if tokens[start] == "[":
        var i = start + 1
        while i + 2 < len(tokens) and tokens[i] != "]":
            if tokens[i + 2] == "R":
                var ok = False
                var num = _parse_int(tokens[i], ok)
                if ok:
                    out.append(num)
                i += 3
            else:
                i += 1
        return out^
    if start + 2 < len(tokens) and tokens[start + 2] == "R":
        var ok = False
        var num = _parse_int(tokens[start], ok)
        if ok:
            out.append(num)
    return out^


def _pdf_number_array(
    tokens: List[String], key: String, max_len: Int = 6
) -> Optional[List[Float64]]:
    """Read a numeric PDF array (`[n0 n1 ...]`)."""
    var at = _pdf_dict_value_index(tokens, key)
    if at < 0 or tokens[at] != "[":
        return None
    var vals = List[Float64]()
    var i = at + 1
    while i < len(tokens) and tokens[i] != "]" and len(vals) < max_len:
        var ok = False
        var v = _parse_float(tokens[i], ok)
        if ok:
            vals.append(v)
        i += 1
    if len(vals) > 0:
        return vals^
    return None


def _pdf_box(tokens: List[String], key: String) -> Optional[List[Float64]]:
    """Read a 4-number PDF rectangle (`[x0 y0 x1 y1]`)."""
    var vals = _pdf_number_array(tokens, key, 4)
    if vals and len(vals.value()) == 4:
        return vals^
    return None


def _pdf_ascii_hex_decode(raw: List[UInt8]) -> List[UInt8]:
    """Decode a PDF `/ASCIIHexDecode` stream until `>` or end-of-data."""
    var out = List[UInt8](capacity=len(raw) // 2)
    var hi = -1
    for i in range(len(raw)):
        var ch = Int(raw[i])
        if ch == ord(">"):
            break
        var v = -1
        if ch >= ord("0") and ch <= ord("9"):
            v = ch - ord("0")
        elif ch >= ord("a") and ch <= ord("f"):
            v = 10 + ch - ord("a")
        elif ch >= ord("A") and ch <= ord("F"):
            v = 10 + ch - ord("A")
        if v < 0:
            continue
        if hi < 0:
            hi = v
        else:
            out.append(UInt8((hi << 4) | v))
            hi = -1
    if hi >= 0:
        out.append(UInt8(hi << 4))
    return out^


def _pdf_ascii85_decode(raw: List[UInt8]) -> List[UInt8]:
    """Decode a PDF `/ASCII85Decode` stream until `~>` or end-of-data."""
    var out = List[UInt8](capacity=(len(raw) * 4) // 5 + 4)
    var group = List[Int](capacity=5)
    var n = len(raw)
    var i = 0
    while i < n:
        var ch = Int(raw[i])
        i += 1
        if _is_space(ch):
            continue
        if ch == ord("~"):
            break
        if ch == ord("z") and len(group) == 0:
            out.append(0)
            out.append(0)
            out.append(0)
            out.append(0)
            continue
        if ch < ord("!") or ch > ord("u"):
            continue
        group.append(ch - ord("!"))
        if len(group) == 5:
            var acc: UInt64 = 0
            for k in range(5):
                acc = acc * 85 + UInt64(group[k])
            out.append(UInt8((acc >> 24) & 0xFF))
            out.append(UInt8((acc >> 16) & 0xFF))
            out.append(UInt8((acc >> 8) & 0xFF))
            out.append(UInt8(acc & 0xFF))
            group.clear()
    if len(group) > 1:
        var count = len(group)
        while len(group) < 5:
            group.append(84)
        var acc: UInt64 = 0
        for k in range(5):
            acc = acc * 85 + UInt64(group[k])
        for k in range(count - 1):  # pragma: no branch
            out.append(UInt8((acc >> UInt64(24 - 8 * k)) & 0xFF))
    return out^


def _pdf_stream_raw(
    bytes: List[UInt8], obj: _PdfObject, tokens: List[String]
) -> List[UInt8]:
    """Slice a PDF stream using integer `/Length` when valid, else trimming one EOL.
    """
    var start = obj.stream_start
    var end = obj.stream_end
    var len_at = _pdf_dict_value_index(tokens, "/Length")
    var used_length = False
    if len_at >= 0 and not (
        len_at + 2 < len(tokens) and tokens[len_at + 2] == "R"
    ):
        var ok = False
        var declared = _parse_int(tokens[len_at], ok)
        if ok and declared >= 0 and start + declared <= end:
            end = start + declared
            used_length = True
    if not used_length:
        if end > start and bytes[end - 1] == UInt8(ord("\n")):
            end -= 1
            if end > start and bytes[end - 1] == UInt8(ord("\r")):
                end -= 1
        elif end > start and bytes[end - 1] == UInt8(ord("\r")):
            end -= 1
    var raw = List[UInt8](capacity=max(0, end - start))
    for i in range(start, end):
        raw.append(bytes[i])
    return raw^


def _pdf_filter_names(tokens: List[String]) -> List[String]:
    """Return ordered `/Filter` names from a single name or array."""
    var out = List[String]()
    var filt_at = _pdf_dict_value_index(tokens, "/Filter")
    if filt_at < 0:
        return out^
    if tokens[filt_at] == "[":
        var i = filt_at + 1
        while i < len(tokens) and tokens[i] != "]":
            out.append(tokens[i])
            i += 1
    else:
        out.append(tokens[filt_at])
    return out^


def _pdf_stream_bytes(
    bytes: List[UInt8], obj: _PdfObject, tokens: List[String]
) raises -> List[UInt8]:
    """Return decompressed bytes of a PDF stream object."""
    if not obj.has_stream:
        return List[UInt8]()
    var data = _pdf_stream_raw(bytes, obj, tokens)
    var filters = _pdf_filter_names(tokens)
    for i in range(len(filters)):
        var filt = filters[i]
        if filt == "/FlateDecode" or filt == "/Fl":
            data = zlib_inflate(data)
        elif filt == "/ASCII85Decode" or filt == "/A85":
            data = _pdf_ascii85_decode(data)
        elif filt == "/ASCIIHexDecode" or filt == "/AHx":
            data = _pdf_ascii_hex_decode(data)
        else:
            raise Error("PDF underlay filter " + filt + " is not supported")
    return data^


def _pdf_collect_pages(
    bytes: List[UInt8],
    objects: Dict[Int, _PdfObject],
    node_id: Int,
    inherited_box: Optional[List[Float64]],
    mut page_ids: List[Int],
    mut page_boxes: List[List[Float64]],
    depth: Int = 0,
) raises:
    """Recursively collect leaf `/Page` object ids and effective boxes."""
    if depth > 32 or node_id not in objects:
        return
    var obj = objects[node_id].copy()
    var toks = _pdf_tokens(_pdf_obj_dict_text(bytes, obj))
    var box = inherited_box.copy()
    var mb = _pdf_box(toks, "/MediaBox")
    if mb:
        box = mb.copy()
    var cb = _pdf_box(toks, "/CropBox")
    if cb:
        box = cb.copy()
    var type_at = _pdf_dict_value_index(toks, "/Type")
    var kids_at = _pdf_dict_value_index(toks, "/Kids")
    if (type_at >= 0 and toks[type_at] == "/Pages") or kids_at >= 0:
        var kids = _pdf_ref_list(toks, kids_at)
        for i in range(len(kids)):
            _pdf_collect_pages(
                bytes, objects, kids[i], box, page_ids, page_boxes, depth + 1
            )
    else:
        page_ids.append(node_id)
        if box:
            page_boxes.append(box.value().copy())
        else:
            var fallback: List[Float64] = [0.0, 0.0, 612.0, 792.0]
            page_boxes.append(fallback^)


def _emit_pdf_text(
    text: String,
    ctm: _Affine,
    tm: _Affine,
    font_size: Float64,
    layer: LayerId,
    color: Int,
    font: Optional[Font],
    mut out: List[Stroke],
):
    """Emit glyph strokes for a PDF text string when a font is provided."""
    if not font or text.byte_length() == 0:
        return
    var eff = ctm.mul(tm)
    var sx = sqrt(eff.a * eff.a + eff.b * eff.b)
    var sy = sqrt(eff.c * eff.c + eff.d * eff.d)
    var height = font_size * (sy if sy > 0.0 else sx)
    if height <= 0.0:
        return
    var angle = atan2(eff.b, eff.a)
    var origin = eff.apply(0.0, 0.0)
    try:
        var ent = text_entity(
            layer, origin, height, Angle64(angle, RADIAN), text
        )
        var s = text_strokes(ent, font.value(), color=color)
        out.extend(s^)
    except:
        pass


def _interpret_pdf_content(
    content: String,
    origin_x: Float64,
    origin_y: Float64,
    curve_steps: Int,
    layer: LayerId,
    mut out: List[Stroke],
    bytes: List[UInt8],
    objects: Dict[Int, _PdfObject],
    xobjects: Dict[String, Int],
    font: Optional[Font],
    mut images: List[UnderlayImage],
    base_ctm: Optional[_Affine] = None,
    depth: Int = 0,
):
    """Interpret path, transform, XObject, and text operators in PDF content."""
    if depth > 16:
        return
    var tokens = _pdf_tokens(content)
    var stack = List[_Affine]()
    var ctm = base_ctm.value().copy() if base_ctm else _Affine(
        1.0, 0.0, 0.0, 1.0, -origin_x, -origin_y
    )
    var operands = List[Float64]()
    var str_ops = List[String]()
    var last_name = String("")
    var in_text = False
    var tm = _Affine()
    var tlm = _Affine()
    var text_leading = 0.0
    var font_size = 12.0
    var cur_x = 0.0
    var cur_y = 0.0
    var start_x = 0.0
    var start_y = 0.0
    var has_cur = False
    var pending = List[Stroke]()
    var color = 7
    for i in range(len(tokens)):
        var tok = tokens[i]
        var ok = False
        var num = _parse_float(tok, ok)
        if ok:
            operands.append(num)
            continue
        if tok == "[":
            str_ops.clear()
            continue
        if tok == "]":
            continue
        var lead = tok.as_bytes()[0]
        if lead == UInt8(ord("/")):
            last_name = tok
            continue
        if lead == UInt8(ord("(")) or (lead == UInt8(ord("<")) and tok != "<<"):
            str_ops.append(_decode_pdf_literal_string(tok))
            continue
        if tok == "q":
            stack.append(ctm.copy())
        elif tok == "Q":
            if len(stack) > 0:
                ctm = stack.pop()
        elif tok == "cm":
            if len(operands) >= 6:
                var k = len(operands) - 6
                var m = _Affine(
                    operands[k],
                    operands[k + 1],
                    operands[k + 2],
                    operands[k + 3],
                    operands[k + 4],
                    operands[k + 5],
                )
                ctm = ctm.mul(m)
        elif tok == "Do":
            if last_name in xobjects:
                try:
                    var xid = xobjects[last_name]
                    if xid in objects:
                        var xobj = objects[xid].copy()
                        var xtoks = _pdf_tokens(_pdf_obj_dict_text(bytes, xobj))
                        var st_at = _pdf_dict_value_index(xtoks, "/Subtype")
                        var st = xtoks[st_at] if st_at >= 0 else ""
                        if st == "/Form":
                            var f_ctm = ctm.copy()
                            var mat = _pdf_number_array(xtoks, "/Matrix")
                            if mat and len(mat.value()) >= 6:
                                var mv = mat.value().copy()
                                f_ctm = f_ctm.mul(
                                    _Affine(
                                        mv[0], mv[1], mv[2], mv[3], mv[4], mv[5]
                                    )
                                )
                            var fstream = _pdf_stream_bytes(bytes, xobj, xtoks)
                            var ftext = String(from_utf8_lossy=fstream)
                            var sub_xobjs = _pdf_resource_xobjects(
                                bytes, objects, xtoks
                            )
                            _interpret_pdf_content(
                                ftext,
                                0.0,
                                0.0,
                                curve_steps,
                                layer,
                                out,
                                bytes,
                                objects,
                                sub_xobjs,
                                font,
                                images,
                                f_ctm.copy(),
                                depth + 1,
                            )
                        elif st == "/Image":
                            var img = _decode_pdf_image_xobject(
                                bytes, xobj, xtoks
                            )
                            if img:
                                var corners = List[V3]()
                                corners.append(ctm.apply(0.0, 0.0))
                                corners.append(ctm.apply(1.0, 0.0))
                                corners.append(ctm.apply(1.0, 1.0))
                                corners.append(ctm.apply(0.0, 1.0))
                                images.append(
                                    UnderlayImage(corners^, img.take())
                                )
                except:
                    pass
        elif tok == "BT":
            in_text = True
            tm = _Affine()
            tlm = _Affine()
        elif tok == "ET":
            in_text = False
        elif tok == "Tf":
            if len(operands) >= 1:
                font_size = operands[len(operands) - 1]
        elif tok == "TL":
            if len(operands) >= 1:
                text_leading = operands[len(operands) - 1]
        elif tok == "Tm":
            if len(operands) >= 6:
                var k = len(operands) - 6
                tm = _Affine(
                    operands[k],
                    operands[k + 1],
                    operands[k + 2],
                    operands[k + 3],
                    operands[k + 4],
                    operands[k + 5],
                )
                tlm = tm.copy()
        elif tok == "Td":
            if len(operands) >= 2:
                var k = len(operands) - 2
                tlm = tlm.mul(
                    _Affine(1.0, 0.0, 0.0, 1.0, operands[k], operands[k + 1])
                )
                tm = tlm.copy()
        elif tok == "TD":
            if len(operands) >= 2:
                var k = len(operands) - 2
                text_leading = -operands[k + 1]
                tlm = tlm.mul(
                    _Affine(1.0, 0.0, 0.0, 1.0, operands[k], operands[k + 1])
                )
                tm = tlm.copy()
        elif tok == "T*":
            tlm = tlm.mul(_Affine(1.0, 0.0, 0.0, 1.0, 0.0, -text_leading))
            tm = tlm.copy()
        elif tok == "Tj" or tok == "'" or tok == '"':
            if tok == "'" or tok == '"':
                tlm = tlm.mul(_Affine(1.0, 0.0, 0.0, 1.0, 0.0, -text_leading))
                tm = tlm.copy()
            if in_text and len(str_ops) > 0:
                _emit_pdf_text(
                    str_ops[len(str_ops) - 1],
                    ctm,
                    tm,
                    font_size,
                    layer,
                    color,
                    font,
                    out,
                )
            str_ops.clear()
        elif tok == "TJ":
            if in_text and len(str_ops) > 0:
                var joined = String("")
                for sidx in range(len(str_ops)):  # pragma: no branch
                    joined += str_ops[sidx]
                _emit_pdf_text(
                    joined, ctm, tm, font_size, layer, color, font, out
                )
            str_ops.clear()
        elif tok == "m":
            if len(operands) >= 2:
                var k = len(operands) - 2
                cur_x = operands[k]
                cur_y = operands[k + 1]
                start_x = cur_x
                start_y = cur_y
                has_cur = True
        elif tok == "l":
            if has_cur and len(operands) >= 2:
                var k = len(operands) - 2
                var nx = operands[k]
                var ny = operands[k + 1]
                pending.append(
                    Stroke(
                        ctm.apply(cur_x, cur_y), ctm.apply(nx, ny), layer, color
                    )
                )
                cur_x = nx
                cur_y = ny
        elif tok == "c":
            if has_cur and len(operands) >= 6:
                var k = len(operands) - 6
                var c1 = ctm.apply(operands[k], operands[k + 1])
                var c2 = ctm.apply(operands[k + 2], operands[k + 3])
                var nx = operands[k + 4]
                var ny = operands[k + 5]
                _append_cubic(
                    ctm.apply(cur_x, cur_y),
                    c1,
                    c2,
                    ctm.apply(nx, ny),
                    curve_steps,
                    layer,
                    color,
                    pending,
                )
                cur_x = nx
                cur_y = ny
        elif tok == "v":
            if has_cur and len(operands) >= 4:
                var k = len(operands) - 4
                var c2 = ctm.apply(operands[k], operands[k + 1])
                var nx = operands[k + 2]
                var ny = operands[k + 3]
                _append_cubic(
                    ctm.apply(cur_x, cur_y),
                    ctm.apply(cur_x, cur_y),
                    c2,
                    ctm.apply(nx, ny),
                    curve_steps,
                    layer,
                    color,
                    pending,
                )
                cur_x = nx
                cur_y = ny
        elif tok == "y":
            if has_cur and len(operands) >= 4:
                var k = len(operands) - 4
                var c1 = ctm.apply(operands[k], operands[k + 1])
                var nx = operands[k + 2]
                var ny = operands[k + 3]
                var end_pt = ctm.apply(nx, ny)
                _append_cubic(
                    ctm.apply(cur_x, cur_y),
                    c1,
                    end_pt,
                    end_pt,
                    curve_steps,
                    layer,
                    color,
                    pending,
                )
                cur_x = nx
                cur_y = ny
        elif tok == "h":
            if has_cur:
                pending.append(
                    Stroke(
                        ctm.apply(cur_x, cur_y),
                        ctm.apply(start_x, start_y),
                        layer,
                        color,
                    )
                )
                cur_x = start_x
                cur_y = start_y
        elif tok == "re":
            if len(operands) >= 4:
                var k = len(operands) - 4
                var x = operands[k]
                var y = operands[k + 1]
                var w = operands[k + 2]
                var h = operands[k + 3]
                var p0 = ctm.apply(x, y)
                var p1 = ctm.apply(x + w, y)
                var p2 = ctm.apply(x + w, y + h)
                var p3 = ctm.apply(x, y + h)
                pending.append(Stroke(p0, p1, layer, color))
                pending.append(Stroke(p1, p2, layer, color))
                pending.append(Stroke(p2, p3, layer, color))
                pending.append(Stroke(p3, p0, layer, color))
                cur_x = x
                cur_y = y
                start_x = x
                start_y = y
                has_cur = True
        elif tok == "s" or tok == "b" or tok == "b*":
            if has_cur:
                pending.append(
                    Stroke(
                        ctm.apply(cur_x, cur_y),
                        ctm.apply(start_x, start_y),
                        layer,
                        color,
                    )
                )
            out.extend(pending.copy())
            pending.clear()
            has_cur = False
        elif (
            tok == "S"
            or tok == "f"
            or tok == "F"
            or tok == "f*"
            or tok == "B"
            or tok == "B*"
        ):
            out.extend(pending.copy())
            pending.clear()
            has_cur = False
        elif tok == "n":
            pending.clear()
            has_cur = False
        operands.clear()


def decode_pdf_page(
    bytes: List[UInt8],
    page: String = "1",
    curve_steps: Int = 8,
    path: String = "",
    font: Optional[Font] = None,
) raises -> UnderlayPage:
    """Decode vector strokes, text, and raster images for one PDF page.

    Supports indirect objects, `/Type /ObjStm` compressed object streams,
    `/Type /XRef` stream `/Root` lookup, `/FlateDecode` content streams,
    `/Subtype /Form` XObject recursion with `/Matrix`, `/Subtype /Image`
    XObject extraction (`/DCTDecode`, `/FlateDecode`, raw RGB/Gray/CMYK),
    and PDF text operators when `font` is supplied.

    Args:
        bytes: Complete PDF file bytes.
        page: 1-based page number string (defaults to `"1"`).
        curve_steps: Segments per Bezier curve.
        path: Label stored on the returned `UnderlayPage`.
        font: Optional `Font` used to convert PDF text operators to strokes.

    Returns:
        The decoded page geometry and images in page coordinates shifted so
        the crop/media box lower-left is at `(0, 0)`.

    Raises:
        Error: If the file is not a PDF or has no readable page tree.
    """
    if len(bytes) < 5 or _slice_str(bytes, 0, 5) != "%PDF-":
        raise Error("PDF underlay does not start with %PDF-")
    var objects = _parse_pdf_objects(bytes)
    _expand_pdf_objstms(bytes, objects)
    var root_id = -1
    var t_pos = 0
    while t_pos < len(bytes):
        var trailer_at = _find_bytes(bytes, "trailer", t_pos, len(bytes))
        if trailer_at < 0:
            break
        var t_end = _find_bytes(bytes, "startxref", trailer_at + 7, len(bytes))
        if t_end < 0:
            t_end = min(len(bytes), trailer_at + 4096)
        var ttoks = _pdf_tokens(_slice_str(bytes, trailer_at + 7, t_end))
        var refs = _pdf_ref_list(ttoks, _pdf_dict_value_index(ttoks, "/Root"))
        if len(refs) > 0:
            root_id = refs[0]
        t_pos = max(trailer_at + 7, t_end)
    if root_id < 0:
        for item in objects.items():
            var toks = _pdf_tokens(_pdf_obj_dict_text(bytes, item.value))
            var t_at = _pdf_dict_value_index(toks, "/Type")
            if t_at >= 0 and toks[t_at] == "/XRef":
                var refs = _pdf_ref_list(
                    toks, _pdf_dict_value_index(toks, "/Root")
                )
                if len(refs) > 0:
                    root_id = refs[0]
                    break
    if root_id < 0:
        for item in objects.items():
            var toks = _pdf_tokens(_pdf_obj_dict_text(bytes, item.value))
            var t_at = _pdf_dict_value_index(toks, "/Type")
            if t_at >= 0 and toks[t_at] == "/Catalog":
                root_id = item.key
                break
    if root_id < 0 or root_id not in objects:
        raise Error("PDF underlay has no catalog object")
    var root_obj = objects[root_id].copy()
    var root_toks = _pdf_tokens(_pdf_obj_dict_text(bytes, root_obj))
    var pages_refs = _pdf_ref_list(
        root_toks, _pdf_dict_value_index(root_toks, "/Pages")
    )
    if len(pages_refs) == 0:
        raise Error("PDF underlay catalog has no /Pages entry")
    var page_ids = List[Int]()
    var page_boxes = List[List[Float64]]()
    _pdf_collect_pages(
        bytes, objects, pages_refs[0], None, page_ids, page_boxes
    )
    if len(page_ids) == 0:
        raise Error("PDF underlay has no pages")
    var index = _parse_page_index(page)
    if index >= len(page_ids):
        raise Error("PDF underlay page number out of range")
    var pid = page_ids[index]
    var box = page_boxes[index].copy()
    var width = abs(box[2] - box[0])
    var height = abs(box[3] - box[1])
    var origin_x = box[0] if box[0] < box[2] else box[2]
    var origin_y = box[1] if box[1] < box[3] else box[3]
    var pobj = objects[pid].copy()
    var ptoks = _pdf_tokens(_pdf_obj_dict_text(bytes, pobj))
    var xobjects = _pdf_resource_xobjects(bytes, objects, ptoks)
    var content_refs = _pdf_ref_list(
        ptoks, _pdf_dict_value_index(ptoks, "/Contents")
    )
    var out = List[Stroke]()
    var images = List[UnderlayImage]()
    # A Contents array is one program. The CTM, graphics stack, operands
    # and unfinished paths all survive a stream boundary (ISO 32000-1).
    var content = List[UInt8]()
    for i in range(len(content_refs)):
        var cid = content_refs[i]
        if cid not in objects:
            continue
        var cobj = objects[cid].copy()
        var ctoks = _pdf_tokens(_pdf_obj_dict_text(bytes, cobj))
        content.extend(_pdf_stream_bytes(bytes, cobj, ctoks))
        content.append(10)
    _interpret_pdf_content(
        String(from_utf8_lossy=content),
        origin_x,
        origin_y,
        curve_steps,
        LayerId(0),
        out,
        bytes,
        objects,
        xobjects,
        font,
        images,
    )
    return UnderlayPage(path, page, width, height, out^, images^)


# ---------------------------------------------------------------------------
# DWFx / XPS vector page decoder
# ---------------------------------------------------------------------------


def _split_numbers(text: String) -> List[Float64]:
    """Extract decimal numbers separated by whitespace or commas."""
    var b = text.as_bytes()
    var n = len(b)
    var out = List[Float64]()
    var i = 0
    while i < n:
        var ch = Int(b[i])
        if _is_space(ch) or ch == ord(","):
            i += 1
            continue
        var start = i
        while i < n and not _is_space(Int(b[i])) and b[i] != UInt8(ord(",")):
            i += 1
        var ok = False
        var v = _parse_float(_slice_str(List[UInt8](b), start, i), ok)
        if ok:
            out.append(v)
    return out^


def _xps_transform(attr: String) -> _Affine:
    """Parse an XPS 6-number `RenderTransform` matrix."""
    var nums = _split_numbers(attr)
    if len(nums) == 6:
        return _Affine(nums[0], nums[1], nums[2], nums[3], nums[4], nums[5])
    return _Affine()


def _parse_xps_path_data(
    data: String,
    ctm: _Affine,
    page_height: Float64,
    curve_steps: Int,
    layer: LayerId,
    mut out: List[Stroke],
):
    """Parse XPS path mini-language commands into strokes."""
    var b = data.as_bytes()
    var n = len(b)
    var i = 0
    var cur_x = 0.0
    var cur_y = 0.0
    var start_x = 0.0
    var start_y = 0.0
    var has_cur = False
    var cmd = ord("M")

    def xform(xf: _Affine, ph: Float64, x: Float64, y: Float64) -> V3:
        var p = xf.apply(x, y)
        return v3(p.x, ph - p.y if ph > 0.0 else p.y, 0.0)

    while i < n:
        var ch = Int(b[i])
        if _is_space(ch) or ch == ord(","):
            i += 1
            continue
        if (ch >= ord("A") and ch <= ord("Z")) or (
            ch >= ord("a") and ch <= ord("z")
        ):
            cmd = ch
            i += 1
            if cmd == ord("F") or cmd == ord("f"):
                while i < n and (
                    _is_space(Int(b[i]))
                    or b[i] == UInt8(ord("0"))
                    or b[i] == UInt8(ord("1"))
                ):
                    i += 1
                continue
            if cmd == ord("Z") or cmd == ord("z"):
                if has_cur:
                    out.append(
                        Stroke(
                            xform(ctm, page_height, cur_x, cur_y),
                            xform(ctm, page_height, start_x, start_y),
                            layer,
                        )
                    )
                    cur_x = start_x
                    cur_y = start_y
                continue
        var nums = List[Float64]()
        var need = 2
        if (
            cmd == ord("H")
            or cmd == ord("h")
            or cmd == ord("V")
            or cmd == ord("v")
        ):
            need = 1
        elif cmd == ord("C") or cmd == ord("c"):
            need = 6
        elif cmd == ord("Q") or cmd == ord("q"):
            need = 4
        while len(nums) < need and i < n:
            while i < n and (_is_space(Int(b[i])) or b[i] == UInt8(ord(","))):
                i += 1
            if i >= n:
                break
            var c = Int(b[i])
            if (c >= ord("A") and c <= ord("Z")) or (
                c >= ord("a") and c <= ord("z")
            ):
                break
            var start = i
            while i < n:
                var k = Int(b[i])
                if _is_space(k) or k == ord(","):
                    break
                if (k >= ord("A") and k <= ord("Z") and k != ord("E")) or (
                    k >= ord("a") and k <= ord("z") and k != ord("e")
                ):
                    break
                if i > start and (k == ord("-") or k == ord("+")):
                    var prev = Int(b[i - 1])
                    if prev != ord("e") and prev != ord("E"):
                        break
                i += 1
            var ok = False
            var v = _parse_float(_slice_str(List[UInt8](b), start, i), ok)
            if ok:
                nums.append(v)
            else:
                break
        if len(nums) < need:
            continue
        if cmd == ord("M") or cmd == ord("m"):
            var nx = nums[0] + (cur_x if (cmd == ord("m") and has_cur) else 0.0)
            var ny = nums[1] + (cur_y if (cmd == ord("m") and has_cur) else 0.0)
            cur_x = nx
            cur_y = ny
            start_x = nx
            start_y = ny
            has_cur = True
            cmd = ord("L") if cmd == ord("M") else ord("l")
        elif cmd == ord("L") or cmd == ord("l"):
            var nx = nums[0] + (cur_x if cmd == ord("l") else 0.0)
            var ny = nums[1] + (cur_y if cmd == ord("l") else 0.0)
            if has_cur:
                out.append(
                    Stroke(
                        xform(ctm, page_height, cur_x, cur_y),
                        xform(ctm, page_height, nx, ny),
                        layer,
                    )
                )
            cur_x = nx
            cur_y = ny
            has_cur = True
        elif cmd == ord("H") or cmd == ord("h"):
            var nx = nums[0] + (cur_x if cmd == ord("h") else 0.0)
            if has_cur:
                out.append(
                    Stroke(
                        xform(ctm, page_height, cur_x, cur_y),
                        xform(ctm, page_height, nx, cur_y),
                        layer,
                    )
                )
            cur_x = nx
        elif cmd == ord("V") or cmd == ord("v"):
            var ny = nums[0] + (cur_y if cmd == ord("v") else 0.0)
            if has_cur:
                out.append(
                    Stroke(
                        xform(ctm, page_height, cur_x, cur_y),
                        xform(ctm, page_height, cur_x, ny),
                        layer,
                    )
                )
            cur_y = ny
        elif cmd == ord("C") or cmd == ord("c"):
            var ox = cur_x if cmd == ord("c") else 0.0
            var oy = cur_y if cmd == ord("c") else 0.0
            var c1 = xform(ctm, page_height, ox + nums[0], oy + nums[1])
            var c2 = xform(ctm, page_height, ox + nums[2], oy + nums[3])
            var nx = ox + nums[4]
            var ny = oy + nums[5]
            if has_cur:
                _append_cubic(
                    xform(ctm, page_height, cur_x, cur_y),
                    c1,
                    c2,
                    xform(ctm, page_height, nx, ny),
                    curve_steps,
                    layer,
                    7,
                    out,
                )
            cur_x = nx
            cur_y = ny
        elif cmd == ord("Q") or cmd == ord("q"):
            var ox = cur_x if cmd == ord("q") else 0.0
            var oy = cur_y if cmd == ord("q") else 0.0
            var c1 = xform(ctm, page_height, ox + nums[0], oy + nums[1])
            var nx = ox + nums[2]
            var ny = oy + nums[3]
            if has_cur:
                _append_quadratic(
                    xform(ctm, page_height, cur_x, cur_y),
                    c1,
                    xform(ctm, page_height, nx, ny),
                    curve_steps,
                    layer,
                    7,
                    out,
                )
            cur_x = nx
            cur_y = ny


def _walk_xps_node(
    doc: XmlDocument,
    node: Int,
    parent_ctm: _Affine,
    page_height: Float64,
    curve_steps: Int,
    mut out: List[Stroke],
):
    """Recursively emit strokes from `<Canvas>` and `<Path>` XPS elements."""
    if node == NO_ELEMENT or node < 0 or node >= len(doc.elements):
        return
    ref el = doc.elements[node]
    var ctm = parent_ctm.copy()
    for i in range(len(el.attribute_names)):
        if el.attribute_names[i] == "RenderTransform":
            ctm = ctm.mul(_xps_transform(el.attribute_values[i]))
    if el.name == "Path":
        for i in range(len(el.attribute_names)):
            if el.attribute_names[i] == "Data":
                _parse_xps_path_data(
                    el.attribute_values[i],
                    ctm,
                    page_height,
                    curve_steps,
                    LayerId(0),
                    out,
                )
    for i in range(len(el.children)):
        _walk_xps_node(doc, el.children[i], ctm, page_height, curve_steps, out)


def _ends_with_lower(text: String, suffix: String) -> Bool:
    """Return whether `text.lower()` ends with `suffix`."""
    var lower = text.lower()
    if lower.byte_length() < suffix.byte_length():
        return False
    var start = lower.byte_length() - suffix.byte_length()
    var b = lower.as_bytes()
    return String(from_utf8_lossy=b[start:]) == suffix


def decode_dwfx_page(
    bytes: List[UInt8],
    page: String = "1",
    curve_steps: Int = 8,
    path: String = "",
) raises -> UnderlayPage:
    """Decode vector strokes for one FixedPage inside a DWFx (ZIP/XPS) file.

    Args:
        bytes: Complete DWFx archive bytes.
        page: 1-based page number or substring matching the `.fpage` entry name.
        curve_steps: Segments per Bezier curve.
        path: Label stored on the returned `UnderlayPage`.

    Returns:
        The decoded page geometry in page coordinates.

    Raises:
        Error: If the archive is invalid or contains no `.fpage` entries.
    """
    var entries = unzip(bytes)
    var fpages = List[Int]()
    for i in range(len(entries)):
        if _ends_with_lower(entries[i].name, ".fpage"):
            fpages.append(i)
    if len(fpages) == 0:
        raise Error("DWFx underlay contains no .fpage FixedPage entries")
    var names = List[String]()
    for i in range(len(fpages)):  # pragma: no branch
        names.append(entries[fpages[i]].name)
    var chosen = fpages[sheet_index(names, page)]
    var xml_text = String(from_utf8_lossy=entries[chosen].data)
    var doc = parse_xml(xml_text)
    var width = 0.0
    var height = 0.0
    ref root = doc.elements[0]
    for i in range(len(root.attribute_names)):
        var ok = False
        if root.attribute_names[i] == "Width":
            var v = _parse_float(root.attribute_values[i], ok)
            if ok:
                width = v
        elif root.attribute_names[i] == "Height":
            var v = _parse_float(root.attribute_values[i], ok)
            if ok:
                height = v
    var out = List[Stroke]()
    _walk_xps_node(doc, 0, _Affine(), height, curve_steps, out)
    return UnderlayPage(path, page, width, height, out^)


# ---------------------------------------------------------------------------
# DGN V7 / ISFF vector page decoder
# ---------------------------------------------------------------------------


def _u16_le(bytes: List[UInt8], offset: Int) -> Int:
    return Int(bytes[offset]) | (Int(bytes[offset + 1]) << 8)


def _i32_middle(bytes: List[UInt8], offset: Int) -> Int:
    """Decode a DGN V7 PDP-11 middle-endian signed 32-bit integer."""
    var hi = _u16_le(bytes, offset)
    var lo = _u16_le(bytes, offset + 2)
    var v = (hi << 16) | lo
    if v & 0x80000000 != 0:
        return v - 0x100000000
    return v


def _dgn_v7_is_ole2(bytes: List[UInt8]) -> Bool:
    if len(bytes) < 8:
        return False
    return (
        bytes[0] == 0xD0
        and bytes[1] == 0xCF
        and bytes[2] == 0x11
        and bytes[3] == 0xE0
        and bytes[4] == 0xA1
        and bytes[5] == 0xB1
        and bytes[6] == 0x1A
        and bytes[7] == 0xE1
    )


def _dgn_v7_pt(
    bytes: List[UInt8], offset: Int, is_3d: Bool, scale: Float64
) -> V3:
    var x = Float64(_i32_middle(bytes, offset)) * scale
    var y = Float64(_i32_middle(bytes, offset + 4)) * scale
    var z = Float64(_i32_middle(bytes, offset + 8)) * scale if is_3d else 0.0
    return v3(x, y, z)


def decode_dgn_v7_page(
    bytes: List[UInt8],
    page: String = "",
    path: String = "",
    curve_steps: Int = 24,
) raises -> UnderlayPage:
    """Decode vector elements from a DGN V7 (ISFF) file.

    Supports Line (3), LineString (4), Shape (6), Curve (11), Ellipse (15),
    and Arc (16) elements in 2D or 3D.

    Args:
        bytes: Complete DGN V7 file bytes.
        page: Model/page label stored on the returned `UnderlayPage`.
        path: File path label stored on the returned `UnderlayPage`.
        curve_steps: Segments per full ellipse/circle.

    Returns:
        The decoded page geometry in master units (or raw UORs if the TCB
        header does not define a positive scale).

    Raises:
        Error: If the file is a DGN V8 OLE2 container or is truncated.
    """
    if _dgn_v7_is_ole2(bytes):
        raise Error(
            "DGN V8 (OLE2) underlays are not supported; export as DGN V7 or PDF"
        )
    if len(bytes) < 4:
        raise Error("DGN V7 underlay is shorter than an element header")
    var out = List[Stroke]()
    var scale = 1.0
    var is_3d = False
    var pos = 0
    var n = len(bytes)
    var min_x = 0.0
    var min_y = 0.0
    var max_x = 0.0
    var max_y = 0.0
    var has_bounds = False

    while pos + 4 <= n:
        var w0 = _u16_le(bytes, pos)
        if w0 == 0xFFFF:
            break
        var elem_type = (w0 >> 8) & 0x7F
        var wtf = _u16_le(bytes, pos + 2)
        var size = (wtf + 2) * 2
        if pos + size > n:
            break
        var base = pos + 36
        if elem_type == 9 and pos + 1120 <= n:
            var dim_byte = Int(bytes[pos + 1214]) if pos + 1214 < n else 0
            is_3d = (dim_byte & 0x40) != 0
            var sub_per_master = _i32_middle(bytes, pos + 1112)
            var uor_per_sub = _i32_middle(bytes, pos + 1116)
            if sub_per_master > 0 and uor_per_sub > 0:
                scale = 1.0 / (Float64(sub_per_master) * Float64(uor_per_sub))
        elif elem_type == 3:
            var step = 12 if is_3d else 8
            if base + 2 * step <= pos + size:
                var a = _dgn_v7_pt(bytes, base, is_3d, scale)
                var b = _dgn_v7_pt(bytes, base + step, is_3d, scale)
                out.append(Stroke(a, b, LayerId(0)))
        elif elem_type == 4 or elem_type == 6 or elem_type == 11:
            var step = 12 if is_3d else 8
            if base + 2 <= pos + size:
                var count = _u16_le(bytes, base)
                var pbase = base + 2
                if count >= 2 and pbase + count * step <= pos + size:
                    var first = _dgn_v7_pt(bytes, pbase, is_3d, scale)
                    var prev = first
                    for i in range(1, count):  # pragma: no branch
                        var cur = _dgn_v7_pt(
                            bytes, pbase + i * step, is_3d, scale
                        )
                        out.append(Stroke(prev, cur, LayerId(0)))
                        prev = cur
                    if elem_type == 6:
                        out.append(Stroke(prev, first, LayerId(0)))
        elif elem_type == 15 or elem_type == 16:
            var off = base
            if not is_3d and off + 32 <= pos + size:
                var rx = Float64(_i32_middle(bytes, off)) * scale
                var ry = Float64(_i32_middle(bytes, off + 4)) * scale
                var rot = (
                    Float64(_i32_middle(bytes, off + 8))
                    / 360000.0
                    * (pi / 180.0)
                )
                var cx = Float64(_i32_middle(bytes, off + 12)) * scale
                var cy = Float64(_i32_middle(bytes, off + 16)) * scale
                var start_ang = 0.0
                var sweep_ang = 2.0 * pi
                if elem_type == 16:
                    start_ang = (
                        Float64(_i32_middle(bytes, off + 20))
                        / 360000.0
                        * (pi / 180.0)
                    )
                    sweep_ang = (
                        Float64(_i32_middle(bytes, off + 24))
                        / 360000.0
                        * (pi / 180.0)
                    )
                var steps = max(4, curve_steps)
                var cr = cos(rot)
                var sr = sin(rot)
                var prev = v3(0.0, 0.0, 0.0)
                for i in range(steps + 1):  # pragma: no branch
                    var t = start_ang + sweep_ang * (
                        Float64(i) / Float64(steps)
                    )
                    var lx = rx * cos(t)
                    var ly = ry * sin(t)
                    var pt = v3(
                        cx + lx * cr - ly * sr, cy + lx * sr + ly * cr, 0.0
                    )
                    if i > 0:
                        out.append(Stroke(prev, pt, LayerId(0)))
                    prev = pt
        pos += size
    for i in range(len(out)):
        var a = out[i].a
        var b = out[i].b
        if not has_bounds:
            min_x = min(a.x, b.x)
            max_x = max(a.x, b.x)
            min_y = min(a.y, b.y)
            max_y = max(a.y, b.y)
            has_bounds = True
        else:
            min_x = min(min_x, min(a.x, b.x))
            max_x = max(max_x, max(a.x, b.x))
            min_y = min(min_y, min(a.y, b.y))
            max_y = max(max_y, max(a.y, b.y))
    var width = (max_x - min_x) if has_bounds else 0.0
    var height = (max_y - min_y) if has_bounds else 0.0
    return UnderlayPage(path, page, width, height, out^)


def _page_from_strokes(
    path: String, page: String, var strokes: List[Stroke]
) -> UnderlayPage:
    """Wrap decoded strokes in an `UnderlayPage` with tight bounds."""
    var has_bounds = False
    var min_x = 0.0
    var min_y = 0.0
    var max_x = 0.0
    var max_y = 0.0
    for i in range(len(strokes)):
        var a = strokes[i].a
        var b = strokes[i].b
        if not has_bounds:
            min_x = min(a.x, b.x)
            max_x = max(a.x, b.x)
            min_y = min(a.y, b.y)
            max_y = max(a.y, b.y)
            has_bounds = True
        else:
            min_x = min(min_x, min(a.x, b.x))
            max_x = max(max_x, max(a.x, b.x))
            min_y = min(min_y, min(a.y, b.y))
            max_y = max(max_y, max(a.y, b.y))
    var width = (max_x - min_x) if has_bounds else 0.0
    var height = (max_y - min_y) if has_bounds else 0.0
    return UnderlayPage(path, page, width, height, strokes^)


def decode_dwf_w2d_page(
    bytes: List[UInt8],
    page: String = "1",
    curve_steps: Int = 24,
    path: String = "",
) raises -> UnderlayPage:
    """Decode a legacy DWF (Whip 2D / W2D) or DWF V6 ZIP underlay page.

    Args:
        bytes: Complete DWF/W2D file bytes.
        page: 1-based page number string (defaults to `"1"`).
        curve_steps: Segments per circle/ellipse.
        path: Label stored on the returned `UnderlayPage`.

    Returns:
        The decoded page geometry in native W2D logical units.

    Raises:
        Error: If the archive cannot be parsed or contains no W2D stream.
    """
    var strokes = decode_w2d_strokes(bytes, page, curve_steps)
    return _page_from_strokes(path, page, strokes^)


def decode_dgn_v8_page(
    bytes: List[UInt8],
    page: String = "1",
    curve_steps: Int = 24,
    path: String = "",
) raises -> UnderlayPage:
    """Decode a DGN V8 OLE2/CFBF container underlay page.

    Args:
        bytes: Complete DGN V8 file bytes.
        page: 1-based model number string (defaults to `"1"`).
        curve_steps: Segments per ellipse/arc.
        path: Label stored on the returned `UnderlayPage`.

    Returns:
        The decoded page geometry in native DGN V8 model coordinates.

    Raises:
        Error: If the file is not a valid OLE2/CFBF container.
    """
    var strokes = decode_dgn_v8_strokes(bytes, curve_steps)
    return _page_from_strokes(path, page, strokes^)


def read_underlay_page(
    drawing_path: String,
    underlay_path: String,
    page: String = "1",
    resource_dirs: List[String] = List[String](),
    curve_steps: Int = 8,
    font: Optional[Font] = None,
) raises -> Optional[UnderlayPage]:
    """Locate, read, and decode one page of a PDF, DWF/DWFx, or DGN underlay.

    Searches the relative path beside `drawing_path`, then the basename
    beside `drawing_path`, then the basename in each explicit
    `resource_dirs` directory in order. Absolute paths are not followed.

    Args:
        drawing_path: Path to the DXF or DWG drawing file.
        underlay_path: The underlay definition file path stored on the entity.
        page: 1-based page number or page name.
        resource_dirs: Optional extra directories to search by basename.
        curve_steps: Segments per Bezier curve.
        font: Optional `Font` for decoding PDF text operators.

    Returns:
        The decoded page, or `None` if no matching file exists.

    Raises:
        Error: If a matching file exists but cannot be decoded.
    """
    var leaf = path_leaf(underlay_path)
    if leaf.byte_length() == 0 or Bool(leaf.find(":")):
        return None
    var rel = _is_relative_path(underlay_path, leaf)
    var local = _path_dir(drawing_path)
    var total = len(resource_dirs) + 2
    for i in range(total):  # pragma: no branch
        if i == 0 and not rel:
            continue
        var candidate: String
        if i == 0:
            candidate = _join_path(local, underlay_path)
        elif i == 1:
            candidate = _join_path(local, leaf)
        else:
            candidate = _join_path(resource_dirs[i - 2], leaf)
        var bytes = _try_read_bytes(candidate)
        if not bytes:
            continue
        ref data = bytes.value()
        if len(data) >= 5 and _slice_str(data, 0, 5) == "%PDF-":
            return decode_pdf_page(data, page, curve_steps, underlay_path, font)
        if len(data) >= 6 and _slice_str(data, 0, 6) == "(DWF V":
            return decode_dwf_w2d_page(
                data, page, max(16, curve_steps * 3), underlay_path
            )
        if (
            len(data) >= 4
            and data[0] == 0x50
            and data[1] == 0x4B
            and data[2] == 0x03
            and data[3] == 0x04
        ):
            try:
                return decode_dwfx_page(data, page, curve_steps, underlay_path)
            except err:
                if "no .fpage" not in String(err):
                    raise err
                return decode_dwf_w2d_page(
                    data, page, max(16, curve_steps * 3), underlay_path
                )
        if _dgn_v7_is_ole2(data):
            return decode_dgn_v8_page(
                data, page, max(16, curve_steps * 3), underlay_path
            )
        return decode_dgn_v7_page(
            data, page, underlay_path, max(16, curve_steps * 3)
        )
    return None


def _place_page_strokes(
    page: UnderlayPage, instance: AttachmentInstance, mut out: List[Stroke]
):
    """Cut in the page plane, then apply the reference and insert frames."""
    ref frame = instance.entity.attachment.value()
    ref clip = frame.clip
    var clipped = List[Stroke]()
    var use_clip = frame.flags & 1 != 0 and len(clip) >= 2
    if use_clip:
        var inverted = frame.flags & 16 != 0
        if len(clip) == 2:
            var a = clip[0]
            var b = clip[1]
            if inverted:
                var rect: List[V3] = [a, v3(b.x, a.y, 0), b, v3(a.x, b.y, 0)]
                clipped = clipped_polygon(page.strokes, rect, True)
            else:
                clipped = clipped_strokes(
                    page.strokes,
                    v3((a.x + b.x) / 2, (a.y + b.y) / 2, 0),
                    abs(b.x - a.x),
                    abs(b.y - a.y),
                )
        else:
            clipped = clipped_polygon(page.strokes, clip, inverted)
    var count = len(clipped) if use_clip else len(page.strokes)
    for i in range(count):
        var s = clipped[i].copy() if use_clip else page.strokes[i].copy()
        out.append(
            Stroke(
                instance.apply(frame.page_point(s.a)),
                instance.apply(frame.page_point(s.b)),
                instance.entity.layer,
                instance.color,
                instance.weight,
            )
        )


def drawing_underlay_strokes(
    drawing: Drawing,
    drawing_path: String,
    resource_dirs: List[String] = List[String](),
    curve_steps: Int = 8,
    paper: Bool = False,
    font: Optional[Font] = None,
) raises -> List[Stroke]:
    """Decode and place the visible underlays of one space.

    Follow inserts and grids. Skip missing files and unused blocks.

    Args:
        drawing: The drawing containing underlay entities.
        drawing_path: Path to the DXF or DWG drawing file.
        resource_dirs: Optional extra directories to search by basename.
        curve_steps: Segments per Bezier curve.
        paper: Select the active paper space instead of the model.
        font: Optional font for PDF text.

    Returns:
        The placed underlay vector strokes.

    Raises:
        Error: If a matching file cannot be decoded or inserts are too deep.
    """
    var out = List[Stroke]()
    var instances = attachment_instances(drawing, False, paper)
    var cache = Dict[String, Int]()
    var pages = List[UnderlayPage]()
    for i in range(len(instances)):
        ref entity = instances[i].entity
        var key = String(
            entity.text.byte_length(), ":", entity.text, entity.page
        )
        if key not in cache:
            var page = read_underlay_page(
                drawing_path,
                entity.text,
                entity.page,
                resource_dirs,
                curve_steps,
                font,
            )
            cache[key] = len(pages) if page else -1
            if page:
                pages.append(page.take())
        var index = cache[key]
        if index >= 0:
            _place_page_strokes(pages[index], instances[i], out)
    return out^
