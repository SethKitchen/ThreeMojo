# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""`ACAD_FIELD` (`AcDbField`) recursive field tree decoder.

`FIELDLIST` is a soft reference set; only entries reached through the
reciprocal hard-owned entity -> `ACAD_FIELD` -> `TEXT` dictionary chain are
attached. Repeated child handles represent a cycle or duplicate owner and
cause the tree to be rolled back cleanly.
"""

from extensions.drafting.dwg_objects import ObjectRecord, take_handle
from extensions.drafting.dwg_stream import (
    ML_LONG,
    ML_TEXT,
    DictSubset,
    MlDecoder,
    MlTags,
    record_strings,
)


struct FieldEntry(Copyable, Movable):
    """One decoded `AcDbField` object participating in an entity field tree."""

    var handle: Int
    var owner: Int
    var owner_reacts: Bool
    var tags: MlTags

    def __init__(out self, handle: Int):
        self.handle = handle
        self.owner = 0
        self.owner_reacts = False
        self.tags = MlTags()


struct FieldLink(Copyable, Movable):
    """Dictionary chain linking an entity to its root `AcDbField`."""

    var extension: DictSubset
    var fields: DictSubset

    def __init__(out self):
        self.extension = DictSubset()
        self.fields = DictSubset()


struct FieldReservation(Copyable, Movable):
    """Cycle- and duplicate-owner-checked queue for traversing a field tree."""

    var queue: List[Int]
    var reserved_indices: List[Int]

    def __init__(out self):
        self.queue = List[Int]()
        self.reserved_indices = List[Int]()

    def find_slot(self, entries: List[FieldEntry], handle: Int) -> Int:
        """Return the index of `handle` in `entries`, or -1 if absent."""
        for i in range(len(entries)):
            if entries[i].handle == handle:
                return i
        return -1

    def enqueue(
        mut self,
        mut entries: List[FieldEntry],
        handle: Int,
        owner: Int,
    ) -> Bool:
        """Reserve `handle` under `owner`, rejecting cycles and second owners.
        """
        if handle == 0 or handle == owner:
            return False
        var slot = self.find_slot(entries, handle)
        if slot < 0 or entries[slot].owner != 0:
            return False
        entries[slot].owner = owner
        self.queue.append(slot)
        self.reserved_indices.append(slot)
        return True

    def rollback(mut self, mut entries: List[FieldEntry]):
        """Clear every reservation and staged tag buffer made during this traversal.
        """
        for i in range(len(self.reserved_indices)):
            var idx = self.reserved_indices[i]
            entries[idx].owner = 0
            entries[idx].owner_reacts = False
            entries[idx].tags.clear()
        self.queue.clear()
        self.reserved_indices.clear()


def decode_field_payload(
    data: List[UInt8],
    mut r: ObjectRecord,
    version: Int,
    mut out_tags: MlTags,
    mut entries: List[FieldEntry],
    mut tree: FieldReservation,
    valid_target_handles: List[Int],
) -> Bool:
    """Decode an `AcDbField` record and enqueue its owned child fields.

    Binary records store the evaluated `ACFD_FIELD_VALUE` before the named
    evaluator key/value pairs; DXF places the named pairs first, so the
    value tags are staged separately and appended at the end.
    """
    var strings = record_strings(data, r.body)
    if strings.failed:
        return False
    r.body.end = strings.pos
    var decoder = MlDecoder(r, strings, version)
    var value_tags = MlTags()

    out_tags.add_mark(100, "AcDbField")
    _ = decoder.read_field(data, out_tags, 1, ML_TEXT)
    _ = decoder.read_field(data, out_tags, 2, ML_TEXT)

    var child_count = decoder.read_field(data, out_tags, 90, ML_LONG)
    var available_refs = (decoder.refs.end - decoder.refs.pos) // 8
    if (
        child_count > len(entries) - len(tree.reserved_indices)
        or child_count > available_refs
    ):
        return False
    for _ in range(child_count):
        var child = take_handle(data, decoder.refs, decoder.handle)
        if decoder.refs.failed or not tree.enqueue(
            entries, child, decoder.handle
        ):
            return False
        out_tags.add_ref(360, child)

    var ref_count = decoder.read_field(data, out_tags, 97, ML_LONG)
    available_refs = (decoder.refs.end - decoder.refs.pos) // 8
    if ref_count > available_refs:
        return False
    for _ in range(ref_count):
        var target = take_handle(data, decoder.refs, decoder.handle)
        if target == 0 or not _contains_handle(valid_target_handles, target):
            return False
        out_tags.add_ref(331, target)

    _ = decoder.read_field(data, out_tags, 91, ML_LONG)
    _ = decoder.read_field(data, out_tags, 92, ML_LONG)
    _ = decoder.read_field(data, out_tags, 94, ML_LONG)
    _ = decoder.read_field(data, out_tags, 95, ML_LONG)
    _ = decoder.read_field(data, out_tags, 96, ML_LONG)
    _ = decoder.read_field(data, out_tags, 300, ML_TEXT)

    value_tags.add_mark(7, "ACFD_FIELD_VALUE")
    decoder.read_table_value(data, value_tags)
    _ = decoder.read_field(data, value_tags, 301, ML_TEXT)
    _ = decoder.read_field(data, value_tags, 98, ML_LONG)

    var pair_count = decoder.read_field(data, out_tags, 93, ML_LONG)
    var remaining_body = decoder.body.end - decoder.body.pos
    if pair_count > remaining_body // 6:
        return False
    for _ in range(pair_count):
        if decoder.body.failed:
            return False
        _ = decoder.read_field(data, out_tags, 6, ML_TEXT)
        decoder.read_table_value(data, out_tags)

    if (
        out_tags.failed
        or decoder.body.failed
        or decoder.body.pos != decoder.body.end
        or decoder.strings.pos != decoder.strings.end
        or decoder.refs.end - decoder.refs.pos >= 8
    ):
        return False

    out_tags.extend_from(value_tags)
    r.body = decoder.body
    r.refs = decoder.refs
    return not out_tags.failed


def _contains_handle(handles: List[Int], target: Int) -> Bool:
    for i in range(len(handles)):
        if handles[i] == target:
            return True
    return False
