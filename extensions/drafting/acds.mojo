# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Match DXF data storage records to the entities that own them.

The modeler stream can follow the entity section. A record names its
owner in the `AcDbDs::ID` property. Only `ASM_Data` holds model data.
"""

from extensions.drafting.tags import DxfTag, put_tag, tag_integer
from loaders.bytes import hex_digit_value


struct ModelerStream(Copyable, Movable):
    """Original SAB bytes or inline SAT fields on the first projected edge."""

    var record: String
    """The source record: `3DSOLID`, `REGION` or `BODY`."""
    var uid: String
    """The model identifier from group 2, if present."""
    var data: List[UInt8]
    """The unchanged binary model."""
    var count: Int
    """The number of consecutive edges in the projection."""
    var inline_sat: List[DxfTag]
    """Original groups 1 and 3 in source order for a text model."""

    def __init__(
        out self,
        record: String,
        uid: String,
        var data: List[UInt8],
        count: Int,
        var inline_sat: List[DxfTag] = List[DxfTag](),
    ):
        """Keep the source representation without converting between SAT and SAB.
        """
        self.record = record
        self.uid = uid
        self.data = data^
        self.count = count
        self.inline_sat = inline_sat^


def sat_lines(fields: List[DxfTag]) -> String:
    """Join the continuations of a text model.

    Args:
        fields: Modeler data groups in file order.

    Returns:
        One logical line per group 1. Group 3 continues that same line.
    """
    var out = String("")
    for i in range(len(fields)):
        if fields[i].code == 1 and i != 0:
            out += "\n"
        out += fields[i].value
    out += "\n"
    return out^


def model_handle(text: String) -> Int:
    """Return a positive model handle, or zero for an invalid handle.

    Args:
        text: The hexadecimal value of group 5 or 320.

    Returns:
        The value as a drawing handle.
    """
    var raw = text.strip().as_bytes()
    var value = 0
    for i in range(len(raw)):
        var digit = hex_digit_value(Int(raw[i]))
        if digit < 0 or value > 0x07FFFFFFFFFFFFFF:
            return 0
        value = value * 16 + digit
    return value


def _model_record(
    tags: List[DxfTag], first: Int, end: Int, mut models: Dict[Int, List[UInt8]]
) raises:
    """Decode one complete property. Never join chunks from different records.
    """
    var owner = 0
    var size = -1
    var field = String("")
    var payload = List[UInt8]()
    for i in range(first, end):
        ref tag = tags[i]
        if tag.code == 2:
            field = tag.value
        elif field == "AcDbDs::ID" and tag.code == 320:
            owner = model_handle(tag.value)
        elif field == "ASM_Data":
            if tag.code == 94:
                if size != -1:
                    return
                size = tag_integer(tag)
            elif tag.code == 310:
                var raw = tag.value.strip().as_bytes()
                if (
                    len(raw) > 254
                    or len(raw) % 2 != 0
                    or len(payload) + len(raw) // 2 > size
                ):
                    return
                for j in range(0, len(raw), 2):
                    var hi = hex_digit_value(Int(raw[j]))
                    var lo = hex_digit_value(Int(raw[j + 1]))
                    if hi < 0 or lo < 0:
                        return
                    payload.append(UInt8(hi * 16 + lo))
    if owner == 0 or size < 31 or size != len(payload):
        return
    var signature = String(from_utf8_lossy=Span(payload)[:15])
    if signature != "ACIS BinaryFile" and not signature.startswith(
        "ASM BinaryFile"
    ):
        return
    if owner in models:
        # Ambiguous data must not silently replace a different model.
        models[owner].clear()
    else:
        models[owner] = payload^


def model_streams(tags: List[DxfTag]) -> Dict[Int, List[UInt8]]:
    """Index complete binary models before reading geometry.

    Args:
        tags: An ASCII or binary DXF tag stream.

    Returns:
        SAB bytes by entity handle. A malformed record is local to its owner.
    """
    var models = Dict[Int, List[UInt8]]()
    var active = False
    var i = 0
    while i < len(tags):
        if tags[i].code != 0:
            i += 1
            continue
        var name = tags[i].value.upper()
        i += 1
        var first = i
        while i < len(tags) and tags[i].code != 0:
            i += 1
        if name == "EOF":
            break
        if name == "SECTION":
            active = (
                first < i
                and tags[first].code == 2
                and tags[first].value.upper() == "ACDSDATA"
            )
        elif name == "ENDSEC":
            active = False
        elif active and name == "ACDSRECORD":
            try:
                _model_record(tags, first, i, models)
            except:
                continue
    return models^


def _property(mut out: String, name: String, kind: Int, size: Int):
    """Write a property name, storage type and optional size."""
    put_tag(out, 2, name)
    put_tag(out, 280, String(kind))
    if size >= 0:
        put_tag(out, 91, String(size))


def _schemas(mut out: String):
    """Write the thumbnail and model schemas and their property descriptors."""
    var props: List[String] = [
        "AcDbDs::TreatedAsObjectData",
        "AcDbDs::Legacy",
        "AcDs:Indexable",
        "AcDbDs::HandleAttribute",
    ]
    var schemas: List[String] = [
        "AcDbDs::TreatedAsObjectDataSchema",
        "AcDbDs::LegacySchema",
        "AcDbDs::IndexedPropertySchema",
        "AcDbDs::HandleAttributeSchema",
    ]
    for id in range(2):
        put_tag(out, 0, "ACDSSCHEMA")
        put_tag(out, 90, String(id))
        put_tag(
            out,
            1,
            "AcDb3DSolid_ASM_Data" if id != 0 else "AcDb_Thumbnail_Schema",
        )
        _property(out, "AcDbDs::ID", 10, 8)
        _property(out, "ASM_Data" if id != 0 else "Thumbnail_Data", 15, 0)
        for p in range(4):
            put_tag(out, 101, "ACDSRECORD")
            if p < 2:
                put_tag(out, 95, String(id))
            else:
                put_tag(out, 1, "AcDbDs::ID")
            put_tag(out, 90, String(p + 2))
            _property(out, props[p], 7 if p == 3 else 1, -1)
            put_tag(out, 282 if p == 3 else 291, "1")
    for p in range(4):
        put_tag(out, 0, "ACDSSCHEMA")
        put_tag(out, 90, String(p + 2))
        put_tag(out, 1, schemas[p])
        _property(out, props[p], 7 if p == 3 else 1, 1 if p == 3 else 0)
        if p == 3:
            put_tag(out, 284, "1")


struct DataSection(Movable):
    """A single DXF data section shared by the two writers."""

    var _text: String
    var _models: Dict[String, Bool]

    def __init__(out self):
        """Start without a section. The first payload opens it."""
        self._text = String("")
        self._models = Dict[String, Bool]()

    def append(
        mut self,
        handle: String,
        model: Bool,
        data: List[UInt8],
        offset: Int,
        size: Int,
    ):
        """Append a model or preview, once per model handle."""
        if offset < 0 or size <= 0 or offset > len(data) - size:
            return
        if model:
            if handle in self._models:
                return
            self._models[handle] = True
        if self._text == "":
            put_tag(self._text, 0, "SECTION")
            put_tag(self._text, 2, "ACDSDATA")
            put_tag(self._text, 70, "2")
            put_tag(self._text, 71, "8")
            _schemas(self._text)
        put_tag(self._text, 0, "ACDSRECORD")
        put_tag(self._text, 90, "1" if model else "0")
        _property(self._text, "AcDbDs::ID", 10, -1)
        put_tag(self._text, 320, handle)
        _property(self._text, "ASM_Data" if model else "Thumbnail_Data", 15, -1)
        put_tag(self._text, 94, String(size))
        var digits = "0123456789ABCDEF".as_bytes()
        for start in range(offset, offset + size, 127):  # pragma: no branch
            var hex = List[UInt8](capacity=254)
            for i in range(
                start, min(start + 127, offset + size)
            ):  # pragma: no branch
                hex.append(digits[Int(data[i]) >> 4])
                hex.append(digits[Int(data[i]) & 15])
            put_tag(self._text, 310, String(unsafe_from_utf8=hex))

    def finish(mut self) -> String:
        """Return the complete section, or empty text if nothing was stored."""
        if self._text != "":
            put_tag(self._text, 0, "ENDSEC")
        var result = self._text^
        self._text = String("")
        self._models.clear()
        return result^
