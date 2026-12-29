# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""`AcDbMaterial` definitions, mapper channels, and owned metadata XRecords.

Preserves material colors, diffuse/specular/reflection/opacity/bump/refraction
mappers, `ACAD` extended data, and embedded asset chunks as DXF binary tags
without opening or rendering external textures.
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
)
from extensions.drafting.dwg_stream import (
    ML_LONG,
    ML_REAL,
    ML_TEXT,
    DictSubset,
    MlDecoder,
    MlTag,
    MlTags,
    decode_dictionary_owned,
    record_strings,
    skip_xdata,
)

# Entity material inheritance modes.
comptime MATERIAL_BYLAYER = 0
comptime MATERIAL_BYBLOCK = 1
comptime MATERIAL_GLOBAL = 2
comptime MATERIAL_EXPLICIT = 3

# Texture mapper channel indices.
comptime MAPPER_DIFFUSE = 0
comptime MAPPER_SPECULAR = 1
comptime MAPPER_REFLECTION = 2
comptime MAPPER_OPACITY = 3
comptime MAPPER_BUMP = 4
comptime MAPPER_REFRACTION = 5


struct MaterialXrecord(Copyable, Movable):
    """One owned XRecord attached to a material's extension dictionary."""

    var tags: MlTags
    var owner_reacts: Bool

    def __init__(out self):
        self.tags = MlTags()
        self.owner_reacts = False


struct MaterialRecord(Copyable, Movable):
    """Decoded `AcDbMaterial` object with optional `ACAD` EED and extensions."""

    var handle: Int
    var name: String
    var owner_reacts: Bool
    var tags: MlTags
    var eed: MlTags
    var extension: DictSubset
    var children: List[MaterialXrecord]

    def __init__(out self):
        self.handle = 0
        self.name = ""
        self.owner_reacts = False
        self.tags = MlTags()
        self.eed = MlTags()
        self.extension = DictSubset()
        self.children = List[MaterialXrecord]()


struct MaterialCatalog(Copyable, Movable):
    """Dictionary-reachable materials for one drawing."""

    var dictionary: DictSubset
    var records: List[MaterialRecord]
    var byblock_handle: Int
    var global_handle: Int

    def __init__(out self):
        self.dictionary = DictSubset()
        self.records = List[MaterialRecord]()
        self.byblock_handle = 0
        self.global_handle = 0

    def is_linked(self, handle: Int) -> Bool:
        """Return True if a material record with `handle` is registered."""
        if handle == 0:
            return False
        for i in range(len(self.records)):
            if self.records[i].handle == handle:
                return True
        return False

    def resolve_entity_material(self, mode: Int, handle: Int) -> Int:
        """Resolve an entity's material mode and optional handle to a catalog handle.
        """
        if mode == MATERIAL_BYBLOCK:
            return self.byblock_handle
        if mode == MATERIAL_GLOBAL:
            return self.global_handle
        if mode == MATERIAL_EXPLICIT and self.is_linked(handle):
            return handle
        return 0


def _read_material_header(
    data: List[UInt8],
    mut r: ObjectRecord,
    version: Int,
    expected_owner: Int,
    mut owner_reacts: Bool,
    mut xdict: Int,
) -> Bool:
    if not skip_xdata(data, r.body):
        return False
    var reactor_count = take_long(data, r.body)
    var no_xdict = take(data, r.body, 1)
    if version >= 2013 and take(data, r.body, 1) != 0:
        return False
    if r.body.failed or reactor_count > 1:
        return False
    if take_handle(data, r.refs, r.handle) != expected_owner:
        return False
    if (
        reactor_count != 0
        and take_handle(data, r.refs, r.handle) != expected_owner
    ):
        return False
    xdict = 0 if no_xdict != 0 else take_handle(data, r.refs, r.handle)
    owner_reacts = reactor_count != 0
    return not r.refs.failed and (no_xdict != 0 or xdict != 0)


def decode_material_dictionary(
    data: List[UInt8],
    mut r: ObjectRecord,
    version: Int,
    expected_owner: Int,
    hardowner: Int,
    mut out_dict: DictSubset,
) -> Bool:
    """Decode a material dictionary verifying ownership and hard-owner flag."""
    var strings = record_strings(data, r.body)
    if strings.failed:
        return False
    var probe = r.copy()
    var owner_reacts = False
    var xdict = 0
    if not _read_material_header(
        data, probe, version, expected_owner, owner_reacts, xdict
    ):
        return False
    if xdict != 0:
        return False
    if not decode_dictionary_owned(data, r, version, expected_owner, out_dict):
        return False
    if (
        out_dict.hardowner != hardowner
        or r.body.pos != strings.pos
        or r.refs.end - r.refs.pos >= 8
    ):
        out_dict.clear()
        return False
    out_dict.owner_reacts = owner_reacts
    return True


def _read_material_color(
    data: List[UInt8],
    mut c: BitCursor,
    mut tags: MlTags,
    method_group: Int,
    factor_group: Int,
    color_group: Int,
):
    var method_flag = take(data, c, 8)
    if method_flag > 1:
        c.failed = True
        return
    tags.add_number(method_group, method_flag, ML_LONG)
    tags.add_real(factor_group, take_bd(data, c))
    if method_flag != 0:
        tags.add_number(color_group, take_long(data, c), ML_LONG)


def _mapper_groups(channel: Int) -> Tuple[Int, Int, Int, Int, Int, Int, Int]:
    """Return `(blend, source, filename, proj, tile, auto_xform, matrix)` groups.
    """
    if channel == MAPPER_DIFFUSE:
        return (42, 72, 3, 73, 74, 75, 43)
    if channel == MAPPER_SPECULAR:
        return (46, 77, 4, 78, 79, 170, 47)
    if channel == MAPPER_REFLECTION:
        return (48, 171, 6, 172, 173, 174, 49)
    if channel == MAPPER_OPACITY:
        return (141, 175, 7, 176, 177, 178, 142)
    if channel == MAPPER_BUMP:
        return (143, 179, 8, 270, 271, 272, 144)
    return (146, 273, 9, 274, 275, 276, 147)


def _read_material_mapper(
    data: List[UInt8],
    mut decoder: MlDecoder,
    mut tags: MlTags,
    channel: Int,
):
    var g = _mapper_groups(channel)
    var blend = take_bd(data, decoder.body)
    var proj = take(data, decoder.body, 8)
    var tile = take(data, decoder.body, 8)
    var auto_xform = take(data, decoder.body, 8)
    var matrix = List[Float64](capacity=16)
    for _ in range(16):
        matrix.append(take_bd(data, decoder.body))
    var source = take(data, decoder.body, 8)
    if source > 1:
        decoder.body.failed = True
        return
    tags.add_real(g[0], blend)
    tags.add_number(g[1], source, ML_LONG)
    if source != 0:
        _ = decoder.read_field(data, tags, g[2], ML_TEXT)
    tags.add_number(g[3], proj, ML_LONG)
    tags.add_number(g[4], tile, ML_LONG)
    tags.add_number(g[5], auto_xform, ML_LONG)
    for i in range(16):
        tags.add_real(g[6], matrix[i])


def _read_regrouped_bytes(
    data: List[UInt8],
    mut c: BitCursor,
    mut tags: MlTags,
    group: Int,
    byte_count: Int,
    unicode: Bool,
):
    if c.failed or byte_count > (c.end - c.pos) // 8:
        c.failed = True
        return
    var dummy = MlDecoder(ObjectRecord(), BitCursor(0, 0, 0, True), 2013)
    dummy.body = c
    var before = len(tags.items)
    dummy.read_bytes(data, tags, byte_count, unicode)
    c = dummy.body
    for i in range(before, len(tags.items)):  # pragma: no branch
        tags.items[i].group = group


def decode_material_eed(
    data: List[UInt8],
    prefix_start: BitCursor,
    app_names: Dict[Int, String],
) -> MlTags:
    """Decode `ACAD` application extended data from a material record prefix."""
    var result = MlTags()
    var prefix = prefix_start
    while not prefix.failed:
        var size = take_short(data, prefix)
        if size == 0:
            break
        var app_handle = take_handle(data, prefix, 0)
        if prefix.failed or size > (prefix.end - prefix.pos) // 8:
            break
        var chunk = prefix
        chunk.end = prefix.pos + 8 * size
        prefix.pos += 8 * size
        if app_handle not in app_names:
            continue
        var app_name = app_names.get(app_handle, "")
        if app_name.upper() != "ACAD":
            continue
        result.add_mark(1001, app_name)
        while chunk.pos < chunk.end and not chunk.failed:
            var code = take(data, chunk, 8)
            if code == 0:
                var chars = take_le(data, chunk, 2)
                _read_regrouped_bytes(
                    data, chunk, result, 1000, chars * 2, True
                )
            elif code == 70:
                var v = take_le(data, chunk, 2)
                if v >= 0x8000:
                    v -= 0x10000
                result.add_number(1070, v, ML_LONG)
            elif code == 71:
                var v = take_le(data, chunk, 4)
                if v >= 0x80000000:
                    v -= 0x100000000
                result.add_number(1071, v, ML_LONG)
            else:
                chunk.failed = True
        if chunk.failed:
            result.clear()
        return result^
    return result^


def decode_material(
    data: List[UInt8],
    mut r: ObjectRecord,
    version: Int,
    expected_owner: Int,
    expected_name: String,
    app_names: Dict[Int, String],
    mut out_record: MaterialRecord,
    mut out_xdict: Int,
) -> Bool:
    """Decode an `AcDbMaterial` record matching `expected_owner` and `expected_name`.
    """
    var strings = record_strings(data, r.body)
    if strings.failed:
        return False
    var prefix = r.body
    if not _read_material_header(
        data, r, version, expected_owner, out_record.owner_reacts, out_xdict
    ):
        return False
    r.body.end = strings.pos
    var decoder = MlDecoder(r, strings, version)
    var tags = MlTags()

    _ = decoder.read_field(data, tags, 1, ML_TEXT)
    _ = decoder.read_field(data, tags, 2, ML_TEXT)
    if len(tags.items) != 2 or tags.items[0].text != expected_name:
        return False

    _read_material_color(data, decoder.body, tags, 70, 40, 90)
    _read_material_color(data, decoder.body, tags, 71, 41, 91)
    _read_material_mapper(data, decoder, tags, MAPPER_DIFFUSE)

    # In DWG, gloss (group 44) follows the specular mapper; DXF places it before specular color.
    var specular_insert = len(tags.items)
    _read_material_color(data, decoder.body, tags, 76, 45, 92)
    _read_material_mapper(data, decoder, tags, MAPPER_SPECULAR)
    var gloss_value = take_bd(data, decoder.body)
    tags.items.insert(specular_insert, MlTag(44, ML_REAL, real=gloss_value))

    _read_material_mapper(data, decoder, tags, MAPPER_REFLECTION)
    tags.add_real(140, take_bd(data, decoder.body))
    _read_material_mapper(data, decoder, tags, MAPPER_OPACITY)
    _read_material_mapper(data, decoder, tags, MAPPER_BUMP)
    tags.add_real(145, take_bd(data, decoder.body))
    _read_material_mapper(data, decoder, tags, MAPPER_REFRACTION)
    tags.add_real(148, take_bd(data, decoder.body))
    tags.add_real(149, take_bd(data, decoder.body))
    tags.add_real(468, take_bd(data, decoder.body))
    _ = decoder.read_field(data, tags, 93, ML_LONG)
    _ = decoder.read_field(data, tags, 94, ML_LONG)
    _ = decoder.read_field(data, tags, 282, ML_LONG)

    if (
        decoder.body.failed
        or decoder.body.pos != decoder.body.end
        or decoder.strings.pos != decoder.strings.end
        or decoder.refs.end - decoder.refs.pos >= 8
    ):
        return False

    out_record.handle = r.handle
    out_record.name = expected_name
    out_record.tags = tags^
    out_record.eed = decode_material_eed(data, prefix, app_names)
    return True


def decode_material_xrecord(
    data: List[UInt8],
    mut r: ObjectRecord,
    version: Int,
    expected_owner: Int,
    mut out_xrec: MaterialXrecord,
) -> Bool:
    """Decode an XRecord owned by a material's extension dictionary."""
    var xdict = 0
    if not _read_material_header(
        data, r, version, expected_owner, out_xrec.owner_reacts, xdict
    ):
        return False
    if xdict != 0:
        return False
    var byte_len = take_long(data, r.body)
    if r.body.failed or byte_len > (r.body.end - r.body.pos) // 8:
        return False
    var chunk = r.body
    chunk.end = r.body.pos + byte_len * 8
    r.body.pos += byte_len * 8
    var cloning = take_short(data, r.body)
    var tags = MlTags()
    tags.add_number(280, cloning, ML_LONG)
    while chunk.pos < chunk.end and not chunk.failed:
        var group = take_le(data, chunk, 2)
        if group == 1 or group == 300 or group == 301:
            var chars = take_le(data, chunk, 2)
            _read_regrouped_bytes(data, chunk, tags, group, chars * 2, True)
        elif (
            group == 62
            or group == 70
            or group == 71
            or (group >= 270 and group <= 273)
        ):
            var v = take_le(data, chunk, 2)
            if v >= 0x8000:
                v -= 0x10000
            tags.add_number(group, v, ML_LONG)
        elif group == 90 or group == 420:
            var v = take_le(data, chunk, 4)
            if v >= 0x80000000:
                v -= 0x100000000
            tags.add_number(group, v, ML_LONG)
        elif group >= 290 and group <= 293:
            tags.add_number(group, take(data, chunk, 8), ML_LONG)
        elif (group >= 460 and group <= 464) or group == 469:
            tags.add_real(group, take_double(data, chunk))
        elif group == 310 or group == 311:
            var n = take(data, chunk, 8)
            if n > 127:
                chunk.failed = True
            elif n > 0:
                _read_regrouped_bytes(data, chunk, tags, group, n, False)
            else:
                tags.add_mark(group, "")
        else:
            chunk.failed = True
    if (
        chunk.failed
        or r.body.failed
        or r.body.end - r.body.pos != 1
        or take(data, r.body, 1) != 0
        or r.refs.end - r.refs.pos >= 8
    ):
        return False
    out_xrec.tags = tags^
    return True
