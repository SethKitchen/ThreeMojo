# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""A node material's program as JSON, three.js's node material JSON as this
port has it: what `exporters.object_json` writes in a material's `nodes`
field, and what `loaders.object_loader` reads back.

three.js writes each node of the graph with its own type and inputs. This
port writes the compiled program instead: its words, its uniforms, its
custom attributes, and where it keeps the id of each texture and cube it
reads. A texture is written as the uuid of its entry in the file's
`textures` list, so the loader can give the program the id the texture gets
in its own store. three.js's loaders read the other fields of the material
and leave this one alone. Exact integer programs use `codeBits`: unsigned
32-bit JSON integers that preserve every stored bit. Float-only programs
keep the legacy `code` array. The reader accepts either encoding, never
both.
"""

from core.ordinal import require_index_in_count, require_valid
from exporters.json_writer import JsonWriter
from loaders.json import ARRAY, JsonDocument
from materials import nodes
from materials.nodes import NodeProgram, ValueType, require_program_code
from materials.node_validation import (
    require_finite_node_code,
    validate_surface_program,
)
from std.memory import bitcast


@fieldwise_init
struct NodeProgramJson(Movable):
    """A program read from JSON, and the textures and cubes it reads by the
    uuids of their entries, for the loader to put ids in place of."""

    var program: NodeProgram
    # Where the program keeps a texture's id, and the uuid of that texture.
    var texture_offsets: List[Int]
    var texture_uuids: List[String]
    # The same of the cubes.
    var cube_offsets: List[Int]
    var cube_uuids: List[String]


def write_node_program(
    mut writer: JsonWriter,
    program: NodeProgram,
    textures: List[String],
    cubes: List[String],
) raises:
    """Write a program as a JSON object.

    Args:
        writer: Where the object goes, after its key.
        program: The program.
        textures: The uuid of the texture each of `program.texture_offsets`
            names, or an empty string for a texture uniform that names none.
        cubes: The same of `program.cube_offsets`.

    Raises:
        Error: If the program reads a 3D or an array texture, which object
            JSON does not write, a list is not as long as its offsets, or
            serialized surface validation rejects the program.
    """
    if len(program.volume_offsets) > 0 or len(program.array_offsets) > 0:
        raise Error(
            "Object JSON: a node program that reads a 3D or an array texture"
            " is not written"
        )
    if len(textures) != len(program.texture_offsets) or len(cubes) != len(
        program.cube_offsets
    ):
        raise Error("Object JSON: a node program's textures do not match it")
    validate_surface_program(program)
    var exact = _integer_program(program)
    writer.begin_object()
    writer.key("codeBits" if exact else "code")
    writer.begin_array()
    # A compiled program holds its header, so the loop runs.
    for index in range(len(program.code)):  # pragma: no branch
        if exact:
            writer.integer(Int(bitcast[DType.uint32](program.code[index])))
        else:
            writer.number(program.code[index])
    writer.end_array()
    writer.key("uniforms")
    writer.begin_array()
    for index in range(len(program.uniform_names)):
        writer.begin_object()
        writer.key("name")
        writer.string(program.uniform_names[index])
        writer.key("offset")
        writer.integer(program.uniform_offsets[index])
        writer.key("type")
        writer.integer(program.uniform_types[index].value)
        writer.end_object()
    writer.end_array()
    _places(writer, "textures", program.texture_offsets, textures)
    _places(writer, "cubes", program.cube_offsets, cubes)
    writer.key("attributes")
    writer.begin_array()
    for index in range(len(program.attribute_names)):
        writer.begin_object()
        writer.key("name")
        writer.string(program.attribute_names[index])
        writer.key("offset")
        writer.integer(program.attribute_offsets[index])
        writer.key("width")
        writer.integer(program.attribute_widths[index])
        writer.end_object()
    writer.end_array()
    # What a geometry without an attribute gives, for every float of them.
    writer.key("attributeDefaults")
    writer.begin_array()
    for lane in range(nodes.MAX_ATTRIBUTE_FLOATS):  # pragma: no branch
        writer.number(program.attribute_defaults[lane])
    writer.end_array()
    writer.key("readsScene")
    writer.boolean(program.reads_scene)
    writer.end_object()


def _integer_program(program: NodeProgram) -> Bool:
    """Choose the exact encoding after the program has passed validation."""
    for type in program.uniform_types:
        if type.is_integer():
            return True
    for output in range(nodes.NODE_OUTPUT_COUNT):  # pragma: no branch
        var start = Int(program.code[output * 2])
        var count = Int(program.code[output * 2 + 1])
        for instruction in range(count):
            var at = start + instruction * nodes.INSTRUCTION_FLOATS
            var op = Int(program.code[at])
            if op >= nodes.NODE_UINT_FIRST.value or (
                op == nodes.NODE_CONSTANT.value
                and program.code[at + nodes.INSTRUCTION_B] != 0
            ):
                return True
    return False


def _places(
    mut writer: JsonWriter,
    key: String,
    offsets: List[Int],
    uuids: List[String],
) raises:
    """Write where a program keeps each texture's id and the texture's
    uuid, `null` for none."""
    writer.key(key)
    writer.begin_array()
    for index in range(len(offsets)):
        writer.begin_object()
        writer.key("offset")
        writer.integer(offsets[index])
        writer.key("uuid")
        if uuids[index] == "":
            writer.null()
        else:
            writer.string(uuids[index])
        writer.end_object()
    writer.end_array()


def read_node_program(
    document: JsonDocument, item: Int
) raises -> NodeProgramJson:
    """Read a program `write_node_program` wrote.

    Every texture and cube the program reads names none until the caller
    puts the ids of `texture_uuids` and `cube_uuids` at their offsets and
    calls `NodeProgram.list_maps`.

    Args:
        document: The parsed file.
        item: The program's object.

    Returns:
        The program, and the uuids of what it reads.

    Raises:
        Error: If a field is missing or of the wrong kind, the code is
            shorter than a program's header, a uniform's type is none there
            is, an offset is outside the program, or codeBits has a word
            outside the UInt32 range or is present together with code.
    """
    var program = NodeProgram()
    var exact = document.has(item, "codeBits")
    if exact and document.has(item, "code"):
        raise Error("Object JSON: a node program cannot have code and codeBits")
    var code = document.get(item, "codeBits" if exact else "code")
    if document.kind(code) != ARRAY:
        raise Error("Object JSON: a node program's code must be an array")
    require_program_code(document.length(code))
    program.code = List[Float32](capacity=document.length(code))
    # At least a header, as asked above, so the loop runs.
    for index in range(document.length(code)):  # pragma: no branch
        var entry = document.at(code, index)
        if exact:
            var bits = document.integer(entry)
            if bits < 0 or bits > 4294967295:
                raise Error("Object JSON: a codeBits word must fit UInt32")
            program.code.append(bitcast[DType.float32](UInt32(bits)))
        else:
            program.code.append(Float32(document.number(entry)))
    var uniforms = document.get(item, "uniforms")
    for index in range(document.length(uniforms)):
        var entry = document.at(uniforms, index)
        var type = ValueType(document.integer(document.get(entry, "type")))
        require_valid(
            type.is_valid(),
            "Object JSON: a node uniform's type is none there is",
        )
        program.uniform_names.append(
            document.string(document.get(entry, "name"))
        )
        program.uniform_offsets.append(
            _offset(document, entry, len(program.code))
        )
        program.uniform_types.append(type)
    var textures = _read_places(document, item, "textures", len(program.code))
    var cubes = _read_places(document, item, "cubes", len(program.code))
    program.texture_offsets = textures[0].copy()
    program.cube_offsets = cubes[0].copy()
    var attributes = document.get(item, "attributes")
    for index in range(document.length(attributes)):
        var entry = document.at(attributes, index)
        program.attribute_names.append(
            document.string(document.get(entry, "name"))
        )
        program.attribute_offsets.append(
            document.integer(document.get(entry, "offset"))
        )
        program.attribute_widths.append(
            document.integer(document.get(entry, "width"))
        )
    program.reads_scene = document.boolean(document.get(item, "readsScene"))
    validate_surface_program(program)
    # A file from before the defaults has zeros, and one for a fourth.
    if document.has(item, "attributeDefaults"):
        var defaults = document.get(item, "attributeDefaults")
        if document.length(defaults) != nodes.MAX_ATTRIBUTE_FLOATS:
            raise Error(
                "Object JSON: a node program has eight attribute defaults"
            )
        for lane in range(nodes.MAX_ATTRIBUTE_FLOATS):  # pragma: no branch
            var value = Float32(document.number(document.at(defaults, lane)))
            require_finite_node_code(value)
            program.attribute_defaults[lane] = value
    else:
        for index in range(len(program.attribute_names)):
            if program.attribute_widths[index] == 4:
                program.attribute_defaults[
                    program.attribute_offsets[index] + 3
                ] = 1
    # Every read names nothing until the loader says which texture it is.
    for index in range(len(program.texture_offsets)):
        program.code[program.texture_offsets[index]] = -1
    for index in range(len(program.cube_offsets)):
        program.code[program.cube_offsets[index]] = -1
    program.list_maps()
    return NodeProgramJson(
        program^,
        textures[0].copy(),
        textures[1].copy(),
        cubes[0].copy(),
        cubes[1].copy(),
    )


def _offset(document: JsonDocument, entry: Int, size: Int) raises -> Int:
    """Return an entry's `offset`, once it is known to be inside a program
    of `size` floats."""
    var at = document.integer(document.get(entry, "offset"))
    require_index_in_count(
        at, size, "Object JSON: a node program's offset is outside it"
    )
    return at


def _read_places(
    document: JsonDocument, item: Int, key: String, size: Int
) raises -> Tuple[List[Int], List[String]]:
    """Return where a program keeps each texture's id, and each texture's
    uuid, an empty string for none."""
    var offsets = List[Int]()
    var uuids = List[String]()
    var list = document.get(item, key)
    for index in range(document.length(list)):
        var entry = document.at(list, index)
        offsets.append(_offset(document, entry, size))
        var uuid = document.get(entry, "uuid")
        uuids.append("" if document.is_null(uuid) else document.string(uuid))
    return (offsets^, uuids^)
