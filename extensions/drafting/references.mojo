# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""DXF dictionaries, definitions and reactors for external references.

An image definition can have several references. Each image has its own
reactor. An underlay definition names both a file and a page. The basic
writer creates a root dictionary. The extended writer supplies its own.
"""

from extensions.drafting.acds import DataSection
from extensions.drafting.composite import CompositeCatalog, mapped_fields
from extensions.drafting.tags import put_number, put_tag
from extensions.sdf.vector import V3


def _id(value: Int) -> String:
    """Return a hexadecimal handle."""
    var digits = "0123456789ABCDEF".as_bytes()
    var text = String("")
    var n = value
    while n > 0:
        var next = chr(Int(digits[n % 16])) + text
        text = next^
        n //= 16
    return text^ if value > 0 else String("0")


def _handle(mut out: String, code: Int, value: Int):
    """Append a hexadecimal handle."""
    put_tag(out, code, _id(value))


def _dictionary(mut out: String, handle: Int, owner: Int):
    """Start a dictionary record."""
    put_tag(out, 0, "DICTIONARY")
    _handle(out, 5, handle)
    _handle(out, 330, owner)
    put_tag(out, 100, "AcDbDictionary")
    put_tag(out, 281, "1")


@fieldwise_init
struct _Definition(Copyable, Movable):
    """A shared definition and the references that use it."""

    var record: String
    var path: String
    var page: String
    var dimensions: V3
    var handle: Int
    var owner: Int
    var entities: List[Int]
    var reactors: List[Int]

    def write(self, mut out: String):
        """Append this definition and the reactors of its images."""
        var image = self.record == "IMAGEDEF"
        put_tag(out, 0, self.record)
        _handle(out, 5, self.handle)
        put_tag(out, 102, "{ACAD_REACTORS")
        _handle(out, 330, self.owner)
        for i in range(len(self.entities)):  # pragma: no branch
            _handle(out, 330, self.reactors[i] if image else self.entities[i])
        put_tag(out, 102, "}")
        _handle(out, 330, self.owner)
        if not image:
            put_tag(out, 100, "AcDbUnderlayDefinition")
            put_tag(out, 1, self.path)
            put_tag(out, 2, self.page)
            return
        put_tag(out, 100, "AcDbRasterImageDef")
        put_tag(out, 90, "0")
        put_tag(out, 1, self.path)
        put_number(out, 10, self.dimensions.x)
        put_number(out, 20, self.dimensions.y)
        put_number(out, 11, 1.0)
        put_number(out, 21, 1.0)
        put_tag(out, 280, "1")
        put_tag(out, 281, "0")
        for i in range(len(self.entities)):  # pragma: no branch
            put_tag(out, 0, "IMAGEDEF_REACTOR")
            _handle(out, 5, self.reactors[i])
            _handle(out, 330, self.entities[i])
            put_tag(out, 100, "AcDbRasterImageDefReactor")
            put_tag(out, 90, "2")
            _handle(out, 330, self.entities[i])


@fieldwise_init
struct LayoutInfo(Copyable, Movable):
    """The visible name, tab position and display flags of a sheet."""

    var name: String
    """The name in the layout dictionary."""
    var tab: Int
    """The tab order. The model is first."""
    var flags: Int
    """The line type scale and limits flags."""


@fieldwise_init
struct _LayoutLink(Copyable, Movable):
    """A layout object with a back pointer to its block record."""

    var layout: LayoutInfo
    var handle: Int
    var block: Int


@fieldwise_init
struct _StyleLink(Copyable, Movable):
    """A remapped object style and the dictionary that owns it."""

    var record: String
    var key: String
    var owner: Int
    var handle: Int
    var body: String


struct ReferenceObjects(Movable):
    """The object records for the references of one DXF export."""

    var last: Int
    """The largest reserved handle."""
    var layer_handles: List[Int]
    """Layer handles in drawing order, for viewport links in the DWG writer."""
    var data_section: DataSection
    """Binary model records linked to the assigned entity handles."""
    var inline_sat: Bool
    """Whether the output version permits inline modeler text."""
    var links: Dict[String, String]
    """Source handles and their targets in the output drawing."""
    var symbols: Dict[String, String]
    """Output handles by table and upper-case symbol name."""
    var _styles: List[_StyleLink]
    var _owners: Dict[String, Int]
    var _definitions: List[_Definition]
    var _index: Dict[String, Int]
    var _used: Dict[Int, Bool]
    var _layouts: List[_LayoutLink]
    var _layout_owner: Int

    def __init__(out self, last: Int):
        """Reserve the handles up to and including `last`."""
        self.last = last
        self.layer_handles = List[Int]()
        self.data_section = DataSection()
        self.inline_sat = False
        self.links = Dict[String, String]()
        self.symbols = Dict[String, String]()
        self._styles = List[_StyleLink]()
        self._owners = Dict[String, Int]()
        self._definitions = List[_Definition]()
        self._index = Dict[String, Int]()
        self._used = Dict[Int, Bool]()
        self._layouts = List[_LayoutLink]()
        self._layout_owner = 0

    def allocate(mut self) -> Int:
        """Return a new handle above the reserved range."""
        self.last += 1
        return self.last

    def entity_handle(mut self, preferred: Int) -> Int:
        """Keep a source handle only on its first use, including array copies.
        """
        if preferred <= 0 or preferred in self._used:
            return self.allocate()
        self._used[preferred] = True
        return preferred

    def link(
        mut self,
        mut out: String,
        record: String,
        path: String,
        page: String,
        dimensions: V3,
        entity: Int,
    ) raises:
        """Append the definition handle and the optional image reactor."""
        if path == "" or record == "WIPEOUT":
            _handle(out, 340, 0)
            if record == "IMAGE" or record == "WIPEOUT":
                _handle(out, 360, 0)
            return
        var image = record == "IMAGE"
        var prefix = String(record[byte=:3])
        var table = (
            "ACAD_IMAGE_DICT" if image else "ACAD_" + prefix + "DEFINITIONS"
        )
        var name = "IMAGEDEF" if image else prefix + "DEFINITION"
        var key = String(name, ":", path.byte_length(), ":", path, page)
        if key not in self._index:
            if table not in self._owners:
                var owner = self.allocate()
                self._owners[table] = owner
            var handle = self.allocate()
            self._index[key] = len(self._definitions)
            self._definitions.append(
                _Definition(
                    name,
                    path,
                    page,
                    dimensions,
                    handle,
                    self._owners[table],
                    List[Int](),
                    List[Int](),
                )
            )
        var reactor = self.allocate() if image else 0
        ref item = self._definitions[self._index[key]]
        item.entities.append(entity)
        _handle(out, 340, item.handle)
        if image:
            item.reactors.append(reactor)
            _handle(out, 360, reactor)

    def link_layout(mut self, mut out: String, block: Int, layout: LayoutInfo):
        """Append the layout pointer of a space block record."""
        if self._layout_owner == 0:
            self._layout_owner = self.allocate()
        var handle = self.allocate()
        self._layouts.append(_LayoutLink(layout.copy(), handle, block))
        _handle(out, 340, handle)

    def bind_styles(mut self, catalog: CompositeCatalog, extended: Bool) raises:
        """Resolve table pointers and register styles before writing entities.

        Args:
            catalog: The source symbol and object style references.
            extended: The extended DWG writer supplies the original style objects.

        Raises:
            Error: If a registered dictionary cannot be read.
        """
        for item in catalog.symbols.items():
            if item.value in self.symbols:
                self.links[item.key] = self.symbols[item.value]
        for i in range(len(catalog.styles)):
            ref style = catalog.styles[i]
            if extended:
                self.links[style.handle] = style.handle
                continue
            if style.key == "" or style.handle in self.links:
                continue
            var body = mapped_fields(style.fields, self.links)
            if not body:
                continue
            var table = "ACAD_" + style.record
            if table not in self._owners:
                var owner = self.allocate()
                self._owners[table] = owner
            var handle = self.allocate()
            self.links[style.handle] = _id(handle)
            self._styles.append(
                _StyleLink(
                    style.record,
                    style.key,
                    self._owners[table],
                    handle,
                    body.take(),
                )
            )

    def entries(self) -> String:
        """Return the entries to add to the named object dictionary."""
        var out = String("")
        if self._layout_owner != 0:
            put_tag(out, 3, "ACAD_LAYOUT")
            _handle(out, 350, self._layout_owner)
        for table in self._owners.items():
            put_tag(out, 3, table.key)
            _handle(out, 350, table.value)
        return out^

    def objects(mut self, root: Int = 0) -> String:
        """Return the objects. A zero root requests a new root dictionary."""
        var out = String("")
        if (
            len(self._definitions) == 0
            and len(self._layouts) == 0
            and len(self._styles) == 0
        ):
            return out^
        var owner = root
        if owner == 0:
            owner = self.allocate()
            _dictionary(out, owner, 0)
            out += self.entries()
        if self._layout_owner != 0:
            _dictionary(out, self._layout_owner, owner)
            for i in range(len(self._layouts)):  # pragma: no branch
                ref link = self._layouts[i]
                put_tag(out, 3, link.layout.name)
                _handle(out, 350, link.handle)
            for i in range(len(self._layouts)):  # pragma: no branch
                ref link = self._layouts[i]
                put_tag(out, 0, "LAYOUT")
                _handle(out, 5, link.handle)
                _handle(out, 330, self._layout_owner)
                put_tag(out, 100, "AcDbPlotSettings")
                put_tag(out, 100, "AcDbLayout")
                put_tag(out, 1, link.layout.name)
                put_tag(out, 70, String(link.layout.flags))
                put_tag(out, 71, String(link.layout.tab))
                _handle(out, 330, link.block)
        for table in self._owners.items():
            _dictionary(out, table.value, owner)
            for i in range(len(self._styles)):
                ref style = self._styles[i]
                if style.owner == table.value:
                    put_tag(out, 3, style.key)
                    _handle(out, 350, style.handle)
            for i in range(len(self._definitions)):
                ref item = self._definitions[i]
                if item.owner == table.value:
                    put_tag(out, 3, String("Reference", i + 1))
                    _handle(out, 350, item.handle)
        for i in range(len(self._styles)):
            ref style = self._styles[i]
            put_tag(out, 0, style.record)
            _handle(out, 5, style.handle)
            _handle(out, 330, style.owner)
            out += style.body
        for i in range(len(self._definitions)):
            self._definitions[i].write(out)
        return out^
