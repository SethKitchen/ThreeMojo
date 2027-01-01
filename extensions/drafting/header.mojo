# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Extended DWG header metadata and DXF header/stream emission.

Reads split-stream `AcDb:Header` metadata for AC1021/AC1024/AC1027/AC1032
drawings including `$INSUNITS`, `$FILLMODE`, `$LTSCALE`, display units
(`$LUNITS`, `$LUPREC`, `$AUNITS`, `$AUPREC`), `$INSBASE`, `$PINSBASE`,
`$CMATERIAL`, and plot-style mode. Also provides DXF header default
emission and string escaping / real formatting helpers.
"""

from extensions.drafting.dwg_objects import (
    BitCursor,
    take,
    take_bd,
    take_handle,
    take_le,
    take_long,
    take_short,
)
from extensions.drafting.dwg_stream import (
    put_stream_group,
    put_stream_handle,
    put_stream_int,
    put_stream_real,
    put_stream_string,
    skip_bits,
    skip_colors,
    skip_doubles,
    skip_header_space,
    skip_longs,
    skip_shorts,
)
from extensions.sdf.vector import V3, v3
from std.math import isfinite


struct DwgHeaderMetadata(Copyable, Movable):
    """Decoded extended fields from an `AcDb:Header` section."""

    var valid: Bool
    var insunits: Int
    var fillmode: Int
    var lunits: Int
    var luprec: Int
    var aunits: Int
    var auprec: Int
    var ltscale: Float64
    var celtscale: Float64
    var plot_style: Int
    var cecolor: Int
    var cmaterial: Int
    var handseed: Int
    var model_base: V3
    var paper_base: V3
    var model_min: V3
    var model_max: V3
    var paper_min: V3
    var paper_max: V3

    def __init__(out self):
        """Create default DXF header metadata."""
        self.valid = False
        self.insunits = 0
        self.fillmode = 1
        self.lunits = 2
        self.luprec = 4
        self.aunits = 0
        self.auprec = 0
        self.ltscale = 1.0
        self.celtscale = 1.0
        self.plot_style = 0
        self.cecolor = 256
        self.cmaterial = 0
        self.handseed = 1
        self.model_base = v3(0.0, 0.0, 0.0)
        self.paper_base = v3(0.0, 0.0, 0.0)
        self.model_min = v3(0.0, 0.0, 0.0)
        self.model_max = v3(0.0, 0.0, 0.0)
        self.paper_min = v3(0.0, 0.0, 0.0)
        self.paper_max = v3(0.0, 0.0, 0.0)


def _header_u32(data: List[UInt8], offset: Int) -> Int:
    return (
        Int(data[offset])
        | (Int(data[offset + 1]) << 8)
        | (Int(data[offset + 2]) << 16)
        | (Int(data[offset + 3]) << 24)
    )


def _decode_current_material(
    data: List[UInt8], data_base: Int, handle_start: Int
) -> Int:
    """Decode the `CMATERIAL` hard pointer from the header handle stream."""
    var base = data_base // 8
    var length = _header_u32(data, 16)
    var size = len(data)
    if (
        size - base < 18
        or length > size - base - 18
        or handle_start >= (base + length) * 8
    ):
        return 0
    var refs = BitCursor(0, handle_start, (base + length) * 8, False)
    for _ in range(3):
        _ = take_handle(data, refs, 0)
    if refs.failed or refs.end - refs.pos < 8:
        return 0
    if take(data, refs, 4) != 5:
        return 0
    refs.pos -= 4
    var material = take_handle(data, refs, 0)
    if refs.failed:
        return 0
    return material


def _read_header_space(
    data: List[UInt8], mut c: BitCursor, mut ext_min: V3, mut ext_max: V3
) -> V3:
    var bx = take_bd(data, c)
    var by = take_bd(data, c)
    var bz = take_bd(data, c)
    var mn_x = take_bd(data, c)
    var mn_y = take_bd(data, c)
    var mn_z = take_bd(data, c)
    var mx_x = take_bd(data, c)
    var mx_y = take_bd(data, c)
    var mx_z = take_bd(data, c)
    if mn_x <= mx_x and mn_y <= mx_y and mn_z <= mx_z:
        ext_min = v3(mn_x, mn_y, mn_z)
        ext_max = v3(mx_x, mx_y, mx_z)
    skip_bits(c, 4 * 64)
    skip_doubles(data, c, 10)
    _ = take_short(data, c)
    skip_doubles(data, c, 18)
    return v3(bx, by, bz)


def decode_dwg_header_metadata(
    data: List[UInt8],
    version: Int,
    maintenance: Int = 0,
) -> DwgHeaderMetadata:
    """Decode split-stream `AcDb:Header` metadata for AC1021/24/27/32.

    Args:
        data: Raw bytes of the `AcDb:Header` section.
        version: Numeric DWG year (2007, 2010, 2013, or 2018).
        maintenance: File header maintenance release byte.

    Returns:
        Decoded header metadata with `valid = True` when the field order
        and sentinel checks pass.
    """
    var out = DwgHeaderMetadata()
    if (
        version != 2007
        and version != 2010
        and version != 2013
        and version != 2018
    ):
        return out^
    if len(data) < 24:
        return out^
    var marker: List[UInt8] = [
        0xCF,
        0x7B,
        0x1F,
        0x23,
        0xFD,
        0xDE,
        0x38,
        0xA9,
        0x5F,
        0x7C,
        0x68,
        0xB8,
        0x4E,
        0x6D,
        0x33,
        0x5F,
    ]
    for i in range(16):
        if data[i] != marker[i]:
            return out^

    var c = BitCursor(0, 20 * 8, len(data) * 8, False)
    if version >= 2018 or (version >= 2010 and maintenance > 3):
        skip_bits(c, 32)
    var data_base = c.pos
    var data_bits = take_le(data, c, 4)
    if c.failed or data_bits < 32 or data_bits > c.end - data_base:
        return out^
    c.end = data_base + data_bits

    var cmaterial = _decode_current_material(data, data_base, c.end)
    if version >= 2013:
        var n = take(data, c, 3)
        skip_bits(c, n * 8)

    skip_doubles(data, c, 4)
    skip_longs(data, c, 2)
    skip_bits(c, 5)
    var fillmode = take(data, c, 1)
    skip_bits(c, 15)
    skip_shorts(data, c, 2)
    var lunits = take_short(data, c)
    var luprec = take_short(data, c)
    var aunits = take_short(data, c)
    var auprec = take_short(data, c)
    skip_shorts(data, c, 2)
    skip_longs(data, c, 3)
    skip_shorts(data, c, 19)
    var ltscale = take_bd(data, c)
    skip_doubles(data, c, 19)
    var celtscale = take_bd(data, c)
    skip_longs(data, c, 11)
    skip_colors(data, c, 1)
    var handseed = take_handle(data, c, 0)
    _ = take_bd(data, c)
    var pmin = v3(0.0, 0.0, 0.0)
    var pmax = v3(0.0, 0.0, 0.0)
    var mmin = v3(0.0, 0.0, 0.0)
    var mmax = v3(0.0, 0.0, 0.0)
    var paper_base = _read_header_space(data, c, pmin, pmax)
    var model_base = _read_header_space(data, c, mmin, mmax)

    skip_doubles(data, c, 11)
    _ = take_short(data, c)
    skip_colors(data, c, 1)
    skip_bits(c, 6)
    skip_shorts(data, c, 4)
    skip_doubles(data, c, 9)
    skip_bits(c, 1)
    _ = take_short(data, c)
    skip_bits(c, 4)
    skip_colors(data, c, 3)
    skip_shorts(data, c, 11)
    skip_bits(c, 2)
    skip_shorts(data, c, 4)
    skip_bits(c, 1)
    _ = take_short(data, c)
    skip_bits(c, 1)
    if version >= 2010:
        skip_bits(c, 1)
        skip_doubles(data, c, 2)
    skip_shorts(data, c, 4)
    _ = take_long(data, c)
    var units = take_short(data, c)
    var plot_style = take_short(data, c)
    if c.failed or units > 24 or plot_style > 3 or not (ltscale > 0.0):
        return out^

    out.valid = True
    out.insunits = units
    out.fillmode = fillmode
    out.lunits = lunits
    out.luprec = luprec
    out.aunits = aunits
    out.auprec = auprec
    out.ltscale = ltscale
    out.celtscale = celtscale if (
        celtscale > 0.0 and isfinite(celtscale)
    ) else 1.0
    out.plot_style = plot_style
    out.cmaterial = cmaterial
    out.handseed = handseed if handseed > 0 else 1
    out.model_base = model_base
    out.paper_base = paper_base
    out.model_min = mmin
    out.model_max = mmax
    out.paper_min = pmin
    out.paper_max = pmax
    return out^


def emit_fillmode(mut out: String, meta: DwgHeaderMetadata):
    """Write the `$FILLMODE` header variable."""
    put_stream_string(out, 9, "$FILLMODE")
    put_stream_int(out, 70, meta.fillmode if meta.valid else 1)


def emit_display_units(mut out: String, meta: DwgHeaderMetadata, angular: Bool):
    """Write `$AUNITS`/`$AUPREC` or `$LUNITS`/`$LUPREC` header variables."""
    var kind = meta.aunits if angular else meta.lunits
    var precision = meta.auprec if angular else meta.luprec
    var max_kind = 4 if angular else 5
    if (
        not meta.valid
        or kind < 0
        or kind > max_kind
        or (not angular and kind == 0)
        or precision < 0
        or precision > 8
    ):
        kind = 0 if angular else 2
        precision = 0 if angular else 4
    put_stream_string(out, 9, "$AUNITS" if angular else "$LUNITS")
    put_stream_int(out, 70, kind)
    put_stream_string(out, 9, "$AUPREC" if angular else "$LUPREC")
    put_stream_int(out, 70, precision)


def emit_header_units(mut out: String, meta: DwgHeaderMetadata):
    """Write `$INSUNITS` and `$LTSCALE` header variables."""
    if meta.valid:
        put_stream_string(out, 9, "$INSUNITS")
        put_stream_int(out, 70, meta.insunits)
        put_stream_string(out, 9, "$LTSCALE")
        put_stream_real(out, 40, meta.ltscale)
    else:
        put_stream_string(out, 9, "$INSUNITS")
        put_stream_int(out, 70, 0)
        put_stream_string(out, 9, "$LTSCALE")
        put_stream_real(out, 40, 1.0)


def emit_current_material(mut out: String, meta: DwgHeaderMetadata):
    """Write `$CMATERIAL` when a current material handle is present."""
    if meta.cmaterial != 0:
        put_stream_string(out, 9, "$CMATERIAL")
        put_stream_handle(out, 347, meta.cmaterial)


def _put_header_point(mut out: String, key: String, pt: V3):
    put_stream_string(out, 9, key)
    put_stream_real(out, 10, pt.x)
    put_stream_real(out, 20, pt.y)
    put_stream_real(out, 30, pt.z)


def write_dxf_header_section(mut out: String, meta: DwgHeaderMetadata):
    """Emit a complete DXF `HEADER` section with standard defaults."""
    put_stream_string(out, 0, "SECTION")
    put_stream_string(out, 2, "HEADER")
    put_stream_string(out, 9, "$ACADVER")
    put_stream_string(out, 1, "AC1032")
    put_stream_string(out, 9, "$DWGCODEPAGE")
    put_stream_string(out, 3, "ANSI_1252")
    _put_header_point(out, "$INSBASE", meta.model_base)
    _put_header_point(out, "$EXTMIN", meta.model_min)
    _put_header_point(out, "$EXTMAX", meta.model_max)
    out += (
        "  9\r\n$LIMMIN\r\n 10\r\n0.0\r\n 20\r\n0.0\r\n"
        "  9\r\n$LIMMAX\r\n 10\r\n12.0\r\n 20\r\n9.0\r\n"
        "  9\r\n$ORTHOMODE\r\n 70\r\n     0\r\n"
        "  9\r\n$REGENMODE\r\n 70\r\n     1\r\n"
    )
    emit_fillmode(out, meta)
    out += (
        "  9\r\n$QTEXTMODE\r\n 70\r\n     0\r\n"
        "  9\r\n$MIRRTEXT\r\n 70\r\n     0\r\n"
        "  9\r\n$DRAGMODE\r\n 70\r\n     0\r\n"
        "  9\r\n$OSMODE\r\n 70\r\n     0\r\n"
        "  9\r\n$ATTMODE\r\n 70\r\n     1\r\n"
        "  9\r\n$TEXTSIZE\r\n 40\r\n0.5\r\n"
        "  9\r\n$TRACEWID\r\n 40\r\n0.05\r\n"
        "  9\r\n$TEXTSTYLE\r\n  7\r\nStandard\r\n"
        "  9\r\n$CLAYER\r\n  8\r\n0\r\n"
        "  9\r\n$CELTYPE\r\n  6\r\nByLayer\r\n"
    )
    put_stream_string(out, 9, "$CECOLOR")
    put_stream_int(out, 62, meta.cecolor)
    put_stream_string(out, 9, "$CELTSCALE")
    put_stream_real(out, 40, meta.celtscale if meta.valid else 1.0)
    out += (
        "  9\r\n$DELOBJ\r\n 70\r\n     0\r\n"
        "  9\r\n$DISPSILH\r\n 70\r\n     0\r\n"
        "  9\r\n$DIMSCALE\r\n 40\r\n1.0\r\n"
        "  9\r\n$DIMASZ\r\n 40\r\n0.18\r\n"
        "  9\r\n$DIMEXO\r\n 40\r\n0.0625\r\n"
        "  9\r\n$DIMDLI\r\n 40\r\n0.38\r\n"
        "  9\r\n$DIMRND\r\n 40\r\n0.0\r\n"
        "  9\r\n$DIMDLE\r\n 40\r\n0.0\r\n"
        "  9\r\n$DIMEXE\r\n 40\r\n0.18\r\n"
        "  9\r\n$DIMTP\r\n 40\r\n0.0\r\n"
        "  9\r\n$DIMTM\r\n 40\r\n0.0\r\n"
        "  9\r\n$DIMTXT\r\n 40\r\n0.18\r\n"
        "  9\r\n$DIMCEN\r\n 40\r\n0.09\r\n"
        "  9\r\n$DIMTSZ\r\n 40\r\n0.0\r\n"
        "  9\r\n$DIMTOL\r\n 70\r\n     0\r\n"
        "  9\r\n$DIMLIM\r\n 70\r\n     0\r\n"
        "  9\r\n$DIMTIH\r\n 70\r\n     1\r\n"
        "  9\r\n$DIMTOH\r\n 70\r\n     1\r\n"
        "  9\r\n$DIMSE1\r\n 70\r\n     0\r\n"
        "  9\r\n$DIMSE2\r\n 70\r\n     0\r\n"
        "  9\r\n$DIMTAD\r\n 70\r\n     0\r\n"
        "  9\r\n$DIMZIN\r\n 70\r\n     0\r\n"
        "  9\r\n$DIMBLK\r\n  1\r\n\r\n"
        "  9\r\n$DIMASO\r\n 70\r\n     1\r\n"
        "  9\r\n$DIMSHO\r\n 70\r\n     1\r\n"
        "  9\r\n$DIMPOST\r\n  1\r\n\r\n"
        "  9\r\n$DIMAPOST\r\n  1\r\n\r\n"
        "  9\r\n$DIMALT\r\n 70\r\n     0\r\n"
        "  9\r\n$DIMALTD\r\n 70\r\n     2\r\n"
        "  9\r\n$DIMALTF\r\n 40\r\n25.4\r\n"
        "  9\r\n$DIMLFAC\r\n 40\r\n1.0\r\n"
        "  9\r\n$DIMTOFL\r\n 70\r\n     0\r\n"
        "  9\r\n$DIMTVP\r\n 40\r\n0.0\r\n"
        "  9\r\n$DIMTIX\r\n 70\r\n     0\r\n"
        "  9\r\n$DIMSOXD\r\n 70\r\n     0\r\n"
        "  9\r\n$DIMSAH\r\n 70\r\n     0\r\n"
        "  9\r\n$DIMBLK1\r\n  1\r\n\r\n"
        "  9\r\n$DIMBLK2\r\n  1\r\n\r\n"
        "  9\r\n$DIMSTYLE\r\n  2\r\nStandard\r\n"
        "  9\r\n$DIMCLRD\r\n 70\r\n     0\r\n"
        "  9\r\n$DIMCLRE\r\n 70\r\n     0\r\n"
        "  9\r\n$DIMCLRT\r\n 70\r\n     0\r\n"
        "  9\r\n$DIMTFAC\r\n 40\r\n1.0\r\n"
        "  9\r\n$DIMGAP\r\n 40\r\n0.09\r\n"
        "  9\r\n$DIMJUST\r\n 70\r\n     0\r\n"
        "  9\r\n$DIMSD1\r\n 70\r\n     0\r\n"
        "  9\r\n$DIMSD2\r\n 70\r\n     0\r\n"
        "  9\r\n$DIMTOLJ\r\n 70\r\n     1\r\n"
        "  9\r\n$DIMTZIN\r\n 70\r\n     0\r\n"
        "  9\r\n$DIMALTZ\r\n 70\r\n     0\r\n"
        "  9\r\n$DIMALTTZ\r\n 70\r\n     0\r\n"
        "  9\r\n$DIMFIT\r\n 70\r\n     0\r\n"
        "  9\r\n$DIMUPT\r\n 70\r\n     0\r\n"
        "  9\r\n$DIMUNIT\r\n 70\r\n     0\r\n"
        "  9\r\n$DIMDEC\r\n 70\r\n     4\r\n"
        "  9\r\n$DIMTDEC\r\n 70\r\n     4\r\n"
        "  9\r\n$DIMALTU\r\n 70\r\n     2\r\n"
        "  9\r\n$DIMALTTD\r\n 70\r\n     2\r\n"
        "  9\r\n$DIMTXSTY\r\n  7\r\nStandard\r\n"
        "  9\r\n$DIMAUNIT\r\n 70\r\n     0\r\n"
    )
    emit_display_units(out, meta, False)
    out += (
        "  9\r\n$SKETCHINC\r\n 40\r\n0.1\r\n  9\r\n$FILLETRAD\r\n 40\r\n0.0\r\n"
    )
    emit_display_units(out, meta, True)
    out += (
        "  9\r\n$MENU\r\n  1\r\n.\r\n"
        "  9\r\n$ELEVATION\r\n 40\r\n0.0\r\n"
        "  9\r\n$PELEVATION\r\n 40\r\n0.0\r\n"
        "  9\r\n$THICKNESS\r\n 40\r\n0.0\r\n"
        "  9\r\n$LIMCHECK\r\n 70\r\n     0\r\n"
        "  9\r\n$BLIPMODE\r\n 70\r\n     0\r\n"
        "  9\r\n$CHAMFERA\r\n 40\r\n0.0\r\n"
        "  9\r\n$CHAMFERB\r\n 40\r\n0.0\r\n"
        "  9\r\n$CHAMFERC\r\n 40\r\n0.0\r\n"
        "  9\r\n$CHAMFERD\r\n 40\r\n0.0\r\n"
        "  9\r\n$SKPOLY\r\n 70\r\n     0\r\n"
        "  9\r\n$TDCREATE\r\n 40\r\n0.0\r\n"
        "  9\r\n$TDUPDATE\r\n 40\r\n0.0\r\n"
        "  9\r\n$TDINDWG\r\n 40\r\n0.0\r\n"
        "  9\r\n$TDUSRTIMER\r\n 40\r\n0.0\r\n"
        "  9\r\n$USRTIMER\r\n 70\r\n     1\r\n"
        "  9\r\n$ANGBASE\r\n 50\r\n0.0\r\n"
        "  9\r\n$ANGDIR\r\n 70\r\n     0\r\n"
        "  9\r\n$PDMODE\r\n 70\r\n     0\r\n"
        "  9\r\n$PDSIZE\r\n 40\r\n0.0\r\n"
        "  9\r\n$PLINEWID\r\n 40\r\n0.0\r\n"
        "  9\r\n$COORDS\r\n 70\r\n     0\r\n"
        "  9\r\n$SPLFRAME\r\n 70\r\n     0\r\n"
        "  9\r\n$SPLINETYPE\r\n 70\r\n     6\r\n"
        "  9\r\n$SPLINESEGS\r\n 70\r\n     8\r\n"
        "  9\r\n$ATTDIA\r\n 70\r\n     0\r\n"
        "  9\r\n$ATTREQ\r\n 70\r\n     0\r\n"
        "  9\r\n$HANDLING\r\n 70\r\n     1\r\n"
    )
    put_stream_string(out, 9, "$HANDSEED")
    put_stream_handle(out, 5, meta.handseed)
    out += (
        "  9\r\n$SURFTAB1\r\n 70\r\n     6\r\n"
        "  9\r\n$SURFTAB2\r\n 70\r\n     6\r\n"
        "  9\r\n$SURFTYPE\r\n 70\r\n     6\r\n"
        "  9\r\n$SURFU\r\n 70\r\n     6\r\n"
        "  9\r\n$SURFV\r\n 70\r\n     6\r\n"
        "  9\r\n$UCSNAME\r\n  2\r\n\r\n"
        "  9\r\n$UCSORG\r\n 10\r\n0.0\r\n 20\r\n0.0\r\n 30\r\n0.0\r\n"
        "  9\r\n$UCSXDIR\r\n 10\r\n1.0\r\n 20\r\n0.0\r\n 30\r\n0.0\r\n"
        "  9\r\n$UCSYDIR\r\n 10\r\n0.0\r\n 20\r\n1.0\r\n 30\r\n0.0\r\n"
        "  9\r\n$PUCSNAME\r\n  2\r\n\r\n"
        "  9\r\n$PUCSORG\r\n 10\r\n0.0\r\n 20\r\n0.0\r\n 30\r\n0.0\r\n"
        "  9\r\n$PUCSXDIR\r\n 10\r\n1.0\r\n 20\r\n0.0\r\n 30\r\n0.0\r\n"
        "  9\r\n$PUCSYDIR\r\n 10\r\n0.0\r\n 20\r\n1.0\r\n 30\r\n0.0\r\n"
        "  9\r\n$USERI1\r\n 70\r\n     0\r\n"
        "  9\r\n$USERI2\r\n 70\r\n     0\r\n"
        "  9\r\n$USERI3\r\n 70\r\n     0\r\n"
        "  9\r\n$USERI4\r\n 70\r\n     0\r\n"
        "  9\r\n$USERI5\r\n 70\r\n     0\r\n"
        "  9\r\n$USERR1\r\n 40\r\n0.0\r\n"
        "  9\r\n$USERR2\r\n 40\r\n0.0\r\n"
        "  9\r\n$USERR3\r\n 40\r\n0.0\r\n"
        "  9\r\n$USERR4\r\n 40\r\n0.0\r\n"
        "  9\r\n$USERR5\r\n 40\r\n0.0\r\n"
        "  9\r\n$WORLDVIEW\r\n 70\r\n     1\r\n"
        "  9\r\n$SHADEDGE\r\n 70\r\n     3\r\n"
        "  9\r\n$SHADEDIF\r\n 70\r\n    70\r\n"
        "  9\r\n$TILEMODE\r\n 70\r\n     1\r\n"
        "  9\r\n$MAXACTVP\r\n 70\r\n    64\r\n"
    )
    _put_header_point(out, "$PINSBASE", meta.paper_base)
    out += "  9\r\n$PLIMCHECK\r\n 70\r\n     0\r\n"
    _put_header_point(out, "$PEXTMIN", meta.paper_min)
    _put_header_point(out, "$PEXTMAX", meta.paper_max)
    out += (
        "  9\r\n$PLIMMIN\r\n 10\r\n0.0\r\n 20\r\n0.0\r\n"
        "  9\r\n$PLIMMAX\r\n 10\r\n0.0\r\n 20\r\n0.0\r\n"
        "  9\r\n$UNITMODE\r\n 70\r\n     0\r\n"
        "  9\r\n$VISRETAIN\r\n 70\r\n     1\r\n"
        "  9\r\n$PLINEGEN\r\n 70\r\n     0\r\n"
        "  9\r\n$PSLTSCALE\r\n 70\r\n     1\r\n"
        "  9\r\n$TREEDEPTH\r\n 70\r\n  3020\r\n"
        "  9\r\n$PICKSTYLE\r\n 70\r\n     0\r\n"
        "  9\r\n$CMLSTYLE\r\n  2\r\nStandard\r\n"
        "  9\r\n$CMLJUST\r\n 70\r\n     0\r\n"
        "  9\r\n$CMLSCALE\r\n 40\r\n1.0\r\n"
    )
    emit_header_units(out, meta)
    emit_current_material(out, meta)
    put_stream_string(out, 0, "ENDSEC")
