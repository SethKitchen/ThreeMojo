# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Shared typed-tag stream, dictionary, and XRecord decoders for DWG records.

Provides the typed DXF-bound tag buffer (`MlTag` / `MlTags`), the object
header/reactor/dictionary prefix readers, CMC color reader, ACVALUE typed
value decoder, and XRecord reader shared across the mleader, table, mline,
field, material, layout, sheet view, dynamic block, constraint, and
annotation modules.
"""

from extensions.drafting.dwg_objects import (
    BitCursor,
    ObjectRecord,
    take,
    take_bd,
    take_double,
    take_handle,
    take_le,
    take_long,
    take_short,
    take_text,
)
from extensions.sdf.vector import V3, v3
from std.math import isfinite

# Tag value kinds for staged DXF output.
comptime ML_END = 0
comptime ML_BIT = 1
comptime ML_SHORT = 2
comptime ML_LONG = 3
comptime ML_REAL = 4
comptime ML_POINT = 5
comptime ML_REF = 6
comptime ML_COLOR = 7
comptime ML_TEXT = 8
comptime ML_MARK = 9

# XRecord decoding modes.
comptime XRECORD_GENERIC = 0
comptime XRECORD_VIEW = 1
comptime XRECORD_DYNAMIC = 2


# Root dictionary handles discovered from the named object dictionary.
@fieldwise_init
struct RootDictionary(Copyable, Movable):
    """Named handles extracted from the DWG root dictionary."""

    var handle: Int
    var pdf_dict: Int
    var mleader_style_dict: Int
    var image_dict: Int
    var wipe_vars: Int
    var raster_vars: Int
    var table_style_dict: Int
    var layout_dict: Int
    var mline_style_dict: Int
    var scale_list_dict: Int
    var variable_dict: Int
    var recompose_data: Int
    var plotstyle_dict: Int
    var color_dict: Int
    var material_dict: Int
    var field_list: Int
    var group_dict: Int
    var visualstyle_dict: Int
    var detailviewstyle_dict: Int
    var sectionviewstyle_dict: Int
    var perssubent_mgr: Int
    var assocperssubent_mgr: Int

    def __init__(out self):
        """Create an empty root dictionary index."""
        self.handle = 0
        self.pdf_dict = 0
        self.mleader_style_dict = 0
        self.image_dict = 0
        self.wipe_vars = 0
        self.raster_vars = 0
        self.table_style_dict = 0
        self.layout_dict = 0
        self.mline_style_dict = 0
        self.scale_list_dict = 0
        self.variable_dict = 0
        self.recompose_data = 0
        self.plotstyle_dict = 0
        self.color_dict = 0
        self.material_dict = 0
        self.field_list = 0
        self.group_dict = 0
        self.visualstyle_dict = 0
        self.detailviewstyle_dict = 0
        self.sectionviewstyle_dict = 0
        self.perssubent_mgr = 0
        self.assocperssubent_mgr = 0


struct MlTag(Copyable, Movable):
    """One typed DXF tag staged from a DWG record."""

    var group: Int
    var kind: Int
    var number: Int
    var real: Float64
    var target: Int
    var text: String

    def __init__(
        out self,
        group: Int,
        kind: Int,
        number: Int = 0,
        real: Float64 = 0.0,
        target: Int = 0,
        text: String = "",
    ):
        """Create a typed tag."""
        self.group = group
        self.kind = kind
        self.number = number
        self.real = real
        self.target = target
        self.text = text


struct MlTags(Copyable, Movable):
    """A staged sequence of typed DXF tags with sticky failure state."""

    var items: List[MlTag]
    var failed: Bool

    def __init__(out self):
        """Create an empty tag buffer."""
        self.items = List[MlTag]()
        self.failed = False

    def __len__(self) -> Int:
        return len(self.items)

    def clear(mut self):
        """Remove all staged tags and clear the failure flag."""
        self.items.clear()
        self.failed = False

    def truncate(mut self, count: Int):
        """Drop trailing tags until at most `count` remain."""
        while len(self.items) > count:
            _ = self.items.pop()

    def add_mark(mut self, group: Int, name: String):
        """Append a section or subclass marker tag."""
        if self.failed:
            return
        self.items.append(MlTag(group, ML_MARK, text=name))

    def add_number(mut self, group: Int, value: Int, kind: Int = ML_LONG):
        """Append an integer tag with the given storage kind."""
        if self.failed:
            return
        self.items.append(MlTag(group, kind, number=value))

    def add_short(mut self, group: Int, value: Int):
        """Append a 16-bit integer tag."""
        self.add_number(group, value, ML_SHORT)

    def add_bit(mut self, group: Int, value: Int):
        """Append a boolean integer tag normalized to 0 or 1."""
        self.add_number(group, 1 if value != 0 else 0, ML_BIT)

    def add_real(mut self, group: Int, value: Float64):
        """Append a finite floating-point tag, marking failure otherwise."""
        if self.failed:
            return
        if not isfinite(value):
            self.failed = True
            return
        self.items.append(MlTag(group, ML_REAL, real=value))

    def add_real_unchecked(mut self, group: Int, value: Float64):
        """Append a floating-point tag without checking finiteness."""
        if self.failed:
            return
        self.items.append(MlTag(group, ML_REAL, real=value))

    def add_point(mut self, group: Int, pt: V3):
        """Append three consecutive X/Y/Z real tags starting at `group`."""
        self.add_real_unchecked(group, pt.x)
        self.add_real_unchecked(group + 10, pt.y)
        self.add_real_unchecked(group + 20, pt.z)

    def add_ref(mut self, group: Int, handle: Int):
        """Append a handle reference tag."""
        if self.failed:
            return
        self.items.append(MlTag(group, ML_REF, target=handle))

    def add_text(mut self, group: Int, value: String):
        """Append a text string tag."""
        if self.failed:
            return
        self.items.append(MlTag(group, ML_TEXT, text=value))

    def extend_from(mut self, other: MlTags):
        """Append all tags from `other` and propagate its failure state."""
        if self.failed:
            return
        if other.failed:
            self.failed = True
            return
        for i in range(len(other.items)):
            self.items.append(other.items[i].copy())

    def find_group(self, group: Int) -> Int:
        """Return the index of the first tag with `group`, or -1 if absent."""
        for i in range(len(self.items)):
            if self.items[i].group == group:
                return i
        return -1

    def to_dxf(self) -> String:
        """Render the staged tags into ASCII DXF lines."""
        var out = String()
        for i in range(len(self.items)):
            var t = self.items[i].copy()
            if t.kind == ML_MARK or t.kind == ML_TEXT:
                put_stream_string(out, t.group, t.text)
            elif t.kind == ML_REF:
                put_stream_handle(out, t.group, t.target)
            elif t.kind == ML_REAL:
                put_stream_real(out, t.group, t.real)
            elif (
                t.kind == ML_BIT
                or t.kind == ML_SHORT
                or t.kind == ML_LONG
                or t.kind == ML_COLOR
            ):
                put_stream_int(out, t.group, t.number)
        return out^

    def to_dxf_without_owner(self) -> String:
        """Render the staged tags into ASCII DXF lines, omitting group 330 owner handles.
        """
        var out = String()
        for i in range(len(self.items)):
            var t = self.items[i].copy()
            if t.group == 330:
                continue
            if t.kind == ML_MARK or t.kind == ML_TEXT:
                put_stream_string(out, t.group, t.text)
            elif t.kind == ML_REF:
                put_stream_handle(out, t.group, t.target)
            elif t.kind == ML_REAL:
                put_stream_real(out, t.group, t.real)
            elif (
                t.kind == ML_BIT
                or t.kind == ML_SHORT
                or t.kind == ML_LONG
                or t.kind == ML_COLOR
            ):
                put_stream_int(out, t.group, t.number)
        return out^


struct DictEntry(Copyable, Movable):
    """One named target handle entry inside a DWG dictionary."""

    var name: String
    var target: Int

    def __init__(out self, name: String, target: Int):
        self.name = name
        self.target = target


struct DictSubset(Copyable, Movable):
    """Decoded entries and metadata of an AcDbDictionary record."""

    var handle: Int
    var default_entry: Int
    var cloning: Int
    var hardowner: Int
    var owner_reacts: Bool
    var keys: List[DictEntry]

    def __init__(out self):
        self.handle = 0
        self.default_entry = 0
        self.cloning = 0
        self.hardowner = 0
        self.owner_reacts = False
        self.keys = List[DictEntry]()

    def clear(mut self):
        """Reset all dictionary fields and remove all entries."""
        self.handle = 0
        self.default_entry = 0
        self.cloning = 0
        self.hardowner = 0
        self.owner_reacts = False
        self.keys.clear()

    def find(self, name: String) -> Int:
        """Return the target handle for `name`, or 0 if absent."""
        for i in range(len(self.keys)):
            if self.keys[i].name == name:
                return self.keys[i].target
        return 0

    def contains_target(self, target: Int) -> Bool:
        """Return True if any entry points to `target`."""
        for i in range(len(self.keys)):
            if self.keys[i].target == target:
                return True
        return False


struct OwnedXrecord(Copyable, Movable):
    """An owned XRecord payload and whether its owner is its sole reactor."""

    var tags: MlTags
    var owner_reacts: Bool

    def __init__(out self):
        self.tags = MlTags()
        self.owner_reacts = False


def hex_upper(value: Int) -> String:
    """Format a non-negative integer as uppercase hexadecimal."""
    if value == 0:
        return String("0")
    var digits = "0123456789ABCDEF"
    var dbytes = digits.as_bytes()
    var v = UInt64(value)
    var buf = List[UInt8]()
    while v > 0:
        buf.append(dbytes[Int(v & 15)])
        v >>= 4
    var out = List[UInt8](capacity=len(buf))
    for i in range(len(buf) - 1, -1, -1):  # pragma: no branch
        out.append(buf[i])
    return String(from_utf8_lossy=Span(out))


def utf16_units_to_string(units: List[Int]) -> String:
    """Decode UTF-16 code units into a UTF-8 string, replacing lone surrogates.
    """
    var out = String("")
    var i = 0
    while i < len(units):
        var u = units[i]
        if u == 0:
            i += 1
            continue
        if u >= 0xD800 and u <= 0xDBFF and i + 1 < len(units):
            var lo = units[i + 1]
            if lo >= 0xDC00 and lo <= 0xDFFF:
                out += chr(0x10000 + ((u - 0xD800) << 10) + (lo - 0xDC00))
                i += 2
                continue
        out += chr(0xFFFD if (u >= 0xD800 and u <= 0xDFFF) else u)
        i += 1
    return out^


def bytes_to_hex_upper(data: List[UInt8], start: Int, count: Int) -> String:
    """Convert `count` bytes starting at `start` to uppercase hex."""
    var digits = "0123456789ABCDEF"
    var dbytes = digits.as_bytes()
    var out = List[UInt8](capacity=count * 2)
    for i in range(count):
        var b = Int(data[start + i])
        out.append(dbytes[b >> 4])
        out.append(dbytes[b & 15])
    return String(from_utf8_lossy=Span(out))


def _is_long_group(group: Int) -> Bool:
    return (
        (group >= 90 and group <= 99)
        or (group >= 420 and group <= 429)
        or (group >= 440 and group <= 459)
        or group == 1071
    )


def _append_padded_int(mut out: String, width: Int, value: Int):
    var s = String(value)
    for _ in range(width - s.byte_length()):
        out += " "
    out += s
    out += "\r\n"


def put_stream_group(mut out: String, group: Int):
    """Append a right-aligned 3-column DXF group code line."""
    _append_padded_int(out, 3, group)


def put_stream_int(mut out: String, group: Int, value: Int):
    """Append a DXF group code and padded integer value."""
    put_stream_group(out, group)
    _append_padded_int(out, 9 if _is_long_group(group) else 6, value)


def put_stream_real(mut out: String, group: Int, value: Float64):
    """Append a DXF group code and floating-point value."""
    put_stream_group(out, group)
    var s = String(value)
    if not s.find(".") and not s.find("e"):
        s += ".0"
    out += s
    out += "\r\n"


def put_stream_string(mut out: String, group: Int, value: String):
    """Append a DXF group code and caret-escaped string value."""
    put_stream_group(out, group)
    var raw = value.as_bytes()
    var buf = List[UInt8](capacity=len(raw) + 2)
    for i in range(len(raw)):
        var b = Int(raw[i])
        if b < 0x20:
            buf.append(UInt8(ord("^")))
            buf.append(UInt8(b + 0x40))
        else:
            buf.append(raw[i])
            if b == ord("^"):
                buf.append(UInt8(ord(" ")))
    buf.append(13)
    buf.append(10)
    out += String(from_utf8_lossy=Span(buf))


def put_stream_handle(mut out: String, group: Int, handle: Int):
    """Append a DXF group code and uppercase hexadecimal handle."""
    put_stream_group(out, group)
    out += hex_upper(handle)
    out += "\r\n"


def skip_bits(mut c: BitCursor, bits: Int):
    """Advance a bit cursor, flagging failure if out of bounds."""
    if bits < 0 or bits > c.end - c.pos:
        c.failed = True
        return
    c.pos += bits


def take_coord(data: List[UInt8], mut c: BitCursor) -> V3:
    """Read three bit-doubles as a 3D point."""
    var x = take_bd(data, c)
    var y = take_bd(data, c)
    var z = take_bd(data, c)
    return v3(x, y, z)


def skip_doubles(data: List[UInt8], mut c: BitCursor, count: Int):
    """Consume `count` bit-double values from `c`."""
    for _ in range(count):
        if c.failed:
            return
        _ = take_bd(data, c)


def skip_shorts(data: List[UInt8], mut c: BitCursor, count: Int):
    """Consume `count` bit-short values from `c`."""
    for _ in range(count):
        if c.failed:
            return
        _ = take_short(data, c)


def skip_longs(data: List[UInt8], mut c: BitCursor, count: Int):
    """Consume `count` bit-long values from `c`."""
    for _ in range(count):
        if c.failed:
            return
        _ = take_long(data, c)


def skip_colors(data: List[UInt8], mut c: BitCursor, count: Int):
    """Consume `count` entity color records from `c`."""
    for _ in range(count):
        if c.failed:
            return
        _ = take_short(data, c)
        _ = take_long(data, c)
        if take(data, c, 8) > 3:
            c.failed = True


def skip_header_space(data: List[UInt8], mut c: BitCursor) -> V3:
    """Read INSBASE and skip the remaining model/paper header space fields."""
    var bx = take_bd(data, c)
    var by = take_bd(data, c)
    var bz = take_bd(data, c)
    skip_doubles(data, c, 6)
    skip_bits(c, 4 * 64)
    skip_doubles(data, c, 10)
    _ = take_short(data, c)
    skip_doubles(data, c, 18)
    return v3(bx, by, bz)


def record_strings(data: List[UInt8], body: BitCursor) -> BitCursor:
    """Return the split string stream at the end of a record body cursor."""
    var out = BitCursor(body.base, 0, 0, True)
    if body.end < 17:
        return out
    var flag = BitCursor(body.base, body.end - 1, body.end, False)
    if take(data, flag, 1) == 0:
        return out
    var start = body.end - 17
    var size = BitCursor(body.base, start, body.end, False)
    var bits = take_le(data, size, 2)
    if (bits & 0x8000) != 0:
        if start < 16:
            return out
        start -= 16
        size.pos = start
        bits = (bits & 0x7FFF) | (take_le(data, size, 2) << 15)
    if bits > start or start - bits < body.pos:
        return out
    return BitCursor(body.base, start - bits, start, False)


def skip_xdata(data: List[UInt8], mut c: BitCursor) -> Bool:
    """Skip extended entity data chunks before the object reactor count."""
    while not c.failed:
        var size = take_short(data, c)
        if size == 0:
            break
        _ = take_handle(data, c, 0)
        skip_bits(c, 8 * size)
    return not c.failed


def object_header(
    data: List[UInt8],
    mut r: ObjectRecord,
    version: Int,
    mut owner: Int,
    mut xdict: Int,
) -> Bool:
    """Read EED, reactor count, xdict flag, owner and xdict handles."""
    if not skip_xdata(data, r.body):
        return False
    var reactors = take_long(data, r.body)
    var missing = take(data, r.body, 1)
    if version >= 2013:
        _ = take(data, r.body, 1)
    if r.body.failed or reactors > (r.refs.end - r.refs.pos) // 8:
        return False
    owner = take_handle(data, r.refs, r.handle)
    for _ in range(reactors):
        _ = take_handle(data, r.refs, r.handle)
    xdict = take_handle(data, r.refs, r.handle) if missing == 0 else 0
    return not r.refs.failed


def object_prefix(
    data: List[UInt8], mut r: ObjectRecord, version: Int, mut owner: Int
) -> Bool:
    """Read the object header prefix, discarding the xdict handle."""
    var xdict = 0
    return object_header(data, r, version, owner, xdict)


def owner_is_only_reactor(
    data: List[UInt8], r: ObjectRecord, version: Int, owner: Int
) -> Bool:
    """Return True if the record has exactly one reactor pointing to `owner`."""
    var copy = r.copy()
    if not skip_xdata(data, copy.body):
        return False
    if take_long(data, copy.body) != 1:
        return False
    var first = take_handle(data, copy.refs, copy.handle)
    var second = take_handle(data, copy.refs, copy.handle)
    return (
        not copy.body.failed
        and not copy.refs.failed
        and first == owner
        and second == owner
    )


def dyn_header(
    data: List[UInt8],
    mut r: ObjectRecord,
    version: Int,
    expected_owner: Int,
    mut reactor: Int,
) -> Bool:
    """Validate an owned object header with 0 or 1 self-owner reactors."""
    reactor = 0
    if not skip_xdata(data, r.body):
        return False
    var reactors = take_long(data, r.body)
    var missing = take(data, r.body, 1)
    if version >= 2013:
        _ = take(data, r.body, 1)
    if r.body.failed or reactors > 1 or missing == 0:
        return False
    var owner = take_handle(data, r.refs, r.handle)
    if owner != expected_owner:
        return False
    if reactors == 1:
        reactor = take_handle(data, r.refs, r.handle)
        if reactor != expected_owner:
            return False
    return not r.refs.failed


struct MlDecoder:
    """Cursor wrapper holding a split body/string/ref DWG record."""

    var body: BitCursor
    var refs: BitCursor
    var strings: BitCursor
    var handle: Int
    var version: Int

    def __init__(out self, r: ObjectRecord, strings: BitCursor, version: Int):
        self.body = r.body
        self.refs = r.refs
        self.strings = strings
        self.handle = r.handle
        self.version = version

    def read_color(mut self, data: List[UInt8], mut rgb: Int) -> Int:
        """Read a CMC color (ACI, RGB/method, optional color/book names)."""
        var aci = take_short(data, self.body)
        var raw_rgb = take_long(data, self.body)
        var names = take(data, self.body, 8)
        if (names & ~3) != 0:
            self.body.failed = True
            rgb = 0
            return 0
        if (names & 1) != 0:
            _ = take_text(data, self.strings)
            if self.strings.failed:
                self.body.failed = True
        if (names & 2) != 0:
            _ = take_text(data, self.strings)
            if self.strings.failed:
                self.body.failed = True
        if ((UInt64(raw_rgb) >> 24) & 0xFF) == 0xC3:
            aci = raw_rgb & 0xFF
        rgb = raw_rgb
        return aci

    def read_field(
        mut self,
        data: List[UInt8],
        mut tags: MlTags,
        group: Int,
        kind: Int,
    ) -> Int:
        """Read one typed field from the record and append it to `tags`."""
        if tags.failed or self.body.failed:
            return 0
        if kind == ML_REAL:
            tags.add_real_unchecked(group, take_bd(data, self.body))
            return 0
        if kind == ML_POINT:
            for i in range(3):
                tags.add_real_unchecked(
                    group + 10 * i, take_bd(data, self.body)
                )
            return 0
        if kind == ML_REF:
            var h = take_handle(data, self.refs, self.handle)
            if h != 0:
                tags.add_ref(group, h)
            return 0
        if kind == ML_TEXT:
            var s = take_text(data, self.strings)
            if self.strings.failed:
                self.body.failed = True
                return 0
            tags.add_text(group, s)
            return 0
        var raw: Int
        if kind == ML_COLOR:
            var rgb = 0
            _ = self.read_color(data, rgb)
            raw = rgb
        elif kind == ML_BIT:
            raw = take(data, self.body, 1)
        elif kind == ML_SHORT:
            raw = take_short(data, self.body)
        else:
            raw = take_long(data, self.body)
        tags.add_number(group, raw, kind)
        return raw

    def read_count(mut self, data: List[UInt8], min_bits: Int) -> Int:
        """Read a bounded long count checked against remaining body bits."""
        var n = take_long(data, self.body)
        if self.body.failed or (
            min_bits > 0 and n > (self.body.end - self.body.pos) // min_bits
        ):
            self.body.failed = True
            return 0
        return n

    def read_bytes(
        mut self,
        data: List[UInt8],
        mut tags: MlTags,
        count: Int,
        unicode: Bool,
    ):
        """Read raw bytes either as UTF-16LE text (group 1) or hex chunks (group 310).
        """
        if (
            self.body.failed
            or count < 0
            or count > (self.body.end - self.body.pos) // 8
        ):
            self.body.failed = True
            return
        if unicode:
            if (count & 1) != 0:
                self.body.failed = True
                return
            var units = List[Int](capacity=count // 2)
            for _ in range(count // 2):
                units.append(take_le(data, self.body, 2))
            tags.add_text(1, utf16_units_to_string(units))
            return
        var rem = count
        while rem > 0 and not tags.failed:
            var chunk = 127 if rem > 127 else rem
            var raw = List[UInt8](capacity=chunk)
            for _ in range(chunk):  # pragma: no branch
                raw.append(UInt8(take(data, self.body, 8)))
            tags.add_text(310, bytes_to_hex_upper(raw, 0, chunk))
            rem -= chunk

    def read_table_value(mut self, data: List[UInt8], mut tags: MlTags):
        """Decode an AcValue payload (used by tables and fields)."""
        var flags = self.read_field(data, tags, 93, ML_LONG)
        var kind = self.read_field(data, tags, 90, ML_LONG)
        if (flags & 1) == 0:
            if kind == 0 or kind == 1:
                _ = self.read_field(data, tags, 91, ML_LONG)
            elif kind == 2:
                _ = self.read_field(data, tags, 140, ML_REAL)
            elif kind == 4 or kind == 512:
                var n = take_long(data, self.body)
                self.read_bytes(data, tags, n, True)
            elif kind == 8:
                var n = self.read_field(data, tags, 92, ML_LONG)
                self.read_bytes(data, tags, n, False)
            elif kind == 16 or kind == 32:
                _ = take_long(data, self.body)
                var comps = 2 if kind == 16 else 3
                for i in range(comps):  # pragma: no branch
                    tags.add_real_unchecked(
                        11 + i * 10, take_double(data, self.body)
                    )
            elif kind == 64:
                _ = self.read_field(data, tags, 330, ML_REF)
            else:
                self.body.failed = True
                return
        var unit = self.read_field(data, tags, 94, ML_LONG)
        _ = self.read_field(data, tags, 300, ML_TEXT)
        if unit != 12:
            _ = self.read_field(data, tags, 302, ML_TEXT)
        tags.add_mark(304, "ACVALUE_END")


def decode_dictionary_owned(
    data: List[UInt8],
    mut r: ObjectRecord,
    version: Int,
    expected_owner: Int,
    mut out_dict: DictSubset,
) -> Bool:
    """Decode an AcDbDictionary owned by `expected_owner`."""
    var strings = record_strings(data, r.body)
    if strings.failed:
        return False
    var owner = 0
    if not object_prefix(data, r, version, owner) or owner != expected_owner:
        return False
    var cnt = take_long(data, r.body)
    var cloning = take_short(data, r.body)
    var hardowner = take(data, r.body, 8)
    if (
        r.body.failed
        or cnt > (r.refs.end - r.refs.pos) // 8
        or cnt > (strings.end - strings.pos) // 2
    ):
        return False
    var entries = List[DictEntry]()
    for _ in range(cnt):
        var key = take_text(data, strings)
        var target = take_handle(data, r.refs, r.handle)
        if strings.failed or r.refs.failed:
            return False
        entries.append(DictEntry(key, target))
    out_dict.handle = r.handle
    out_dict.cloning = cloning
    out_dict.hardowner = hardowner
    out_dict.keys = entries^
    return True


def decode_root_dictionary(
    data: List[UInt8],
    mut r: ObjectRecord,
    version: Int,
    mut root: RootDictionary,
) -> Bool:
    """Decode the named object dictionary into `RootDictionary` handles."""
    var dict = DictSubset()
    if not decode_dictionary_owned(data, r, version, 0, dict):
        return False
    root = RootDictionary()
    root.handle = r.handle
    var recompose_seen = 0
    for i in range(len(dict.keys)):
        var key = dict.keys[i].name
        var value = dict.keys[i].target
        if key == "ACAD_PDFDEFINITIONS":
            root.pdf_dict = value
        elif key == "ACAD_MLEADERSTYLE":
            root.mleader_style_dict = value
        elif key == "ACAD_IMAGE_DICT":
            root.image_dict = value
        elif key == "ACAD_WIPEOUT_VARS":
            root.wipe_vars = value
        elif key == "ACAD_IMAGE_VARS":
            root.raster_vars = value
        elif key == "ACAD_TABLESTYLE":
            root.table_style_dict = value
        elif key == "ACAD_LAYOUT":
            root.layout_dict = value
        elif key == "ACAD_MLINESTYLE":
            root.mline_style_dict = value
        elif key == "ACAD_SCALELIST":
            root.scale_list_dict = value
        elif key == "AcDbVariableDictionary":
            root.variable_dict = value
        elif key == "ACDB_RECOMPOSE_DATA":
            if recompose_seen == 0:
                root.recompose_data = value
            else:
                root.recompose_data = 0
            recompose_seen += 1
        elif key == "ACAD_PLOTSTYLENAME":
            root.plotstyle_dict = value
        elif key == "ACAD_COLOR":
            root.color_dict = value
        elif key == "ACAD_MATERIAL":
            root.material_dict = value
        elif key == "ACAD_FIELDLIST":
            root.field_list = value
        elif key == "ACAD_GROUP":
            root.group_dict = value
        elif key == "ACAD_VISUALSTYLE":
            root.visualstyle_dict = value
        elif key == "ACAD_DETAILVIEWSTYLE":
            root.detailviewstyle_dict = value
        elif key == "ACAD_SECTIONVIEWSTYLE":
            root.sectionviewstyle_dict = value
        elif key == "ACAD_PERSUBENTMGR":
            root.perssubent_mgr = value
        elif key == "ACAD_ASSOCPERSSUBENTMANAGER":
            root.assocperssubent_mgr = value
    return True


def read_xrecord_tags(
    data: List[UInt8],
    mut r: ObjectRecord,
    version: Int,
    mut tags: MlTags,
    mode: Int = XRECORD_GENERIC,
) -> Bool:
    """Decode an XRecord's binary resbuf stream into typed `MlTags`."""
    var c = r.body
    var cloning = take_short(data, c)
    if c.failed or tags.failed:
        return False
    tags.add_mark(100, "AcDbXrecord")
    tags.add_short(280, cloning)
    var length = take_long(data, c)
    if c.failed or length > (c.end - c.pos) // 8:
        return False
    var start_pos = c.pos
    var end_pos = start_pos + length * 8
    while c.pos < end_pos:
        var group = take_le(data, c, 2)
        if c.pos > end_pos or c.failed:
            return False
        if (
            group <= 9
            or group == 100
            or group == 102
            or group == 300
            or group == 301
            or group == 302
            or group == 303
            or group == 304
            or group == 305
            or group == 306
            or group == 307
            or group == 308
            or group == 309
            or group == 1000
            or group == 1001
            or group == 1002
            or group == 1003
            or group == 1004
            or group == 1005
        ):
            if version >= 2007:
                var slen = take_le(data, c, 2)
                if (end_pos - c.pos) < slen * 16:
                    return False
                var units = List[Int](capacity=slen)
                for _ in range(slen):
                    units.append(take_le(data, c, 2))
                if group == 1004:
                    var raw = List[UInt8](capacity=slen)
                    for i in range(slen):
                        raw.append(UInt8(units[i] & 0xFF))
                    tags.add_text(group, bytes_to_hex_upper(raw, 0, slen))
                else:
                    tags.add_text(group, utf16_units_to_string(units))
            else:
                var slen = take(data, c, 8)
                var _cp = take_le(data, c, 2)
                if (end_pos - c.pos) < slen * 8:
                    return False
                var raw = List[UInt8](capacity=slen)
                for _ in range(slen):
                    raw.append(UInt8(take(data, c, 8)))
                tags.add_text(group, String(from_utf8_lossy=Span(raw)))
        elif (
            group <= 18
            or (group >= 110 and group <= 118)
            or (group >= 210 and group <= 239)
            or group == 1010
            or group == 1011
            or group == 1012
            or group == 1013
        ):
            var x = take_double(data, c)
            var y = take_double(data, c)
            var z = take_double(data, c)
            tags.add_real_unchecked(group, x)
            tags.add_real_unchecked(group + 10, y)
            tags.add_real_unchecked(group + 20, z)
        elif (
            (group >= 40 and group <= 59)
            or (group >= 140 and group <= 149)
            or (group >= 1040 and group <= 1042)
        ):
            tags.add_real_unchecked(group, take_double(data, c))
        elif (
            (group >= 60 and group <= 79)
            or (group >= 170 and group <= 179)
            or (group >= 270 and group <= 279)
            or group == 1070
        ):
            var v = take_le(data, c, 2)
            if v >= 0x8000:
                v -= 0x10000
            tags.add_short(group, v)
        elif (
            (group >= 90 and group <= 99)
            or (group >= 420 and group <= 429)
            or (group >= 440 and group <= 459)
            or group == 1071
        ):
            var v = take_le(data, c, 4)
            if v >= 0x80000000:
                v -= 0x100000000
            tags.add_number(group, v, ML_LONG)
        elif group >= 280 and group <= 299:
            tags.add_number(group, take(data, c, 8), ML_SHORT)
        elif group >= 310 and group <= 319:
            var blen = take(data, c, 8)
            if (end_pos - c.pos) < blen * 8:
                return False
            var raw = List[UInt8](capacity=blen)
            for _ in range(blen):
                raw.append(UInt8(take(data, c, 8)))
            tags.add_text(group, bytes_to_hex_upper(raw, 0, blen))
        elif (group >= 320 and group <= 369) or (group >= 390 and group <= 399):
            var hlen = take(data, c, 8)
            if hlen > 8 or (end_pos - c.pos) < hlen * 8:
                return False
            var h = 0
            for _ in range(hlen):
                h = (h << 8) | take(data, c, 8)
            tags.add_ref(group, h)
        elif group >= 160 and group <= 169:
            var _lo = take_le(data, c, 4)
            var _hi = take_le(data, c, 4)
            tags.add_number(group, _lo | (_hi << 32), ML_LONG)
        else:
            return False
    r.body = c
    return not c.failed and c.pos == end_pos
