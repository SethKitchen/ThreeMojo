# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Write a DWG export or a DXF round trip to standard output or a new file.

    mojo run --num-threads 1 -I . tools/drafting_dxf.mojo drawing.dwg

The source is read only. A second argument names a new DXF file. Without
it, pipe the result to another reader. No external images or underlays
are opened.
"""

from extensions.drafting.drawing import parse_dxf_bytes, write_dxf
from extensions.drafting.dwg_export import export_dwg_extended_dxf
from std.pathlib import Path
from std.sys import argv


def main() raises:
    var args = argv()
    if len(args) != 2 and len(args) != 3:
        raise Error("usage: drafting_dxf input.dwg|input.dxf [output.dxf]")
    var path = String(args[1])
    var destination = String("")
    if len(args) == 3:
        destination = String(args[2])
        if (
            not destination.lower().endswith(".dxf")
            or Path(destination).exists()
        ):
            raise Error("Expected a new DXF output path")
    var data = Path(path).read_bytes()
    var text: String
    if path.lower().endswith(".dwg"):
        text = export_dwg_extended_dxf(data)
    elif path.lower().endswith(".dxf"):
        text = write_dxf(parse_dxf_bytes(data))
    else:
        raise Error("Expected a DWG or DXF drawing")
    if destination == "":
        print(text, end="")
    else:
        Path(destination).write_text(text)
