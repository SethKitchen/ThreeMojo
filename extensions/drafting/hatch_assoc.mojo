# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Full `AcDbHatch` payload decoder and DXF writer.

Decodes polyline and edge boundary loops (lines, circular arcs, elliptical
arcs with parameter-to-polar angle conversion, and rational/periodic spline
edges), associative boundary source handles, hatch pattern definitions,
seed points, gradient color stops, and `GradientColor1ACI` /
`GradientColor2ACI` extended data hints.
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
from extensions.drafting.dwg_stream import (
    put_stream_handle,
    put_stream_int,
    put_stream_real,
    put_stream_string,
    record_strings,
    take_coord,
)
from extensions.sdf.vector import V3, v3
from std.math import atan2, cos, sin

comptime HATCH_TYPE = 0x4E
comptime HATCH_PATH_POLYLINE = 2
comptime HATCH_PATH_DERIVED = 4
comptime HATCH_EDGE_LINE = 1
comptime HATCH_EDGE_ARC = 2
comptime HATCH_EDGE_ELLIPSE = 3
comptime HATCH_EDGE_SPLINE = 4
comptime RADIANS_TO_DEGREES = 57.29577951308232


struct HatchPoint2(Copyable, Movable):
    """A 2D coordinate with optional bulge or spline weight."""

    var x: Float64
    var y: Float64
    var extra: Float64

    def __init__(
        out self, x: Float64 = 0.0, y: Float64 = 0.0, extra: Float64 = 0.0
    ):
        self.x = x
        self.y = y
        self.extra = extra


struct HatchSplineEdge(Copyable, Movable):
    """Spline boundary segment inside a hatch loop."""

    var degree: Int
    var rational: Bool
    var periodic: Bool
    var knots: List[Float64]
    var controls: List[HatchPoint2]
    var fits: List[HatchPoint2]
    var start_tangent: HatchPoint2
    var end_tangent: HatchPoint2

    def __init__(out self):
        self.degree = 0
        self.rational = False
        self.periodic = False
        self.knots = List[Float64]()
        self.controls = List[HatchPoint2]()
        self.fits = List[HatchPoint2]()
        self.start_tangent = HatchPoint2()
        self.end_tangent = HatchPoint2()


struct HatchEdge(Copyable, Movable):
    """One boundary segment (line, arc, ellipse, or spline) of an edge loop."""

    var kind: Int
    var ccw: Bool
    var first: HatchPoint2
    var second: HatchPoint2
    var radius_or_ratio: Float64
    var start_angle: Float64
    var end_angle: Float64
    var spline: HatchSplineEdge

    def __init__(out self):
        self.kind = 0
        self.ccw = False
        self.first = HatchPoint2()
        self.second = HatchPoint2()
        self.radius_or_ratio = 0.0
        self.start_angle = 0.0
        self.end_angle = 0.0
        self.spline = HatchSplineEdge()


struct HatchPath(Copyable, Movable):
    """One hatch boundary loop with optional associative source entity handles.
    """

    var flags: Int
    var closed: Bool
    var has_bulges: Bool
    var vertices: List[HatchPoint2]
    var edges: List[HatchEdge]
    var source_handles: List[Int]

    def __init__(out self):
        self.flags = 0
        self.closed = False
        self.has_bulges = False
        self.vertices = List[HatchPoint2]()
        self.edges = List[HatchEdge]()
        self.source_handles = List[Int]()


struct HatchPatternLine(Copyable, Movable):
    """One parallel line family in a non-solid hatch pattern."""

    var angle: Float64
    var base_x: Float64
    var base_y: Float64
    var offset_x: Float64
    var offset_y: Float64
    var dashes: List[Float64]

    def __init__(out self):
        self.angle = 0.0
        self.base_x = 0.0
        self.base_y = 0.0
        self.offset_x = 0.0
        self.offset_y = 0.0
        self.dashes = List[Float64]()


struct GradientStop(Copyable, Movable):
    """One color stop of a hatch gradient fill."""

    var position: Float64
    var aci: Int
    var rgb: Int

    def __init__(out self, position: Float64, aci: Int, rgb: Int):
        self.position = position
        self.aci = aci
        self.rgb = rgb


struct GradientAciHint(Copyable, Movable):
    """Fallback ACI stop index stored in extended entity data."""

    var app_handle: Int
    var aci: Int

    def __init__(out self, app_handle: Int, aci: Int):
        self.app_handle = app_handle
        self.aci = aci


struct HatchPayload(Copyable, Movable):
    """Decoded `AcDbHatch` entity data."""

    var pattern_name: String
    var gradient_name: String
    var solid: Bool
    var associative: Bool
    var style: Int
    var pattern_type: Int
    var doubled: Bool
    var derived: Bool
    var elevation: Float64
    var normal: V3
    var angle: Float64
    var scale: Float64
    var pixel_size: Float64
    var gradient_flag: Int
    var gradient_reserved: Int
    var gradient_angle: Float64
    var gradient_shift: Float64
    var single_color: Int
    var tint: Float64
    var paths: List[HatchPath]
    var pattern_lines: List[HatchPatternLine]
    var seeds: List[HatchPoint2]
    var gradient_stops: List[GradientStop]
    var gradient_aci_hints: List[GradientAciHint]

    def __init__(out self):
        self.pattern_name = ""
        self.gradient_name = ""
        self.solid = False
        self.associative = False
        self.style = 0
        self.pattern_type = 0
        self.doubled = False
        self.derived = False
        self.elevation = 0.0
        self.normal = v3(0.0, 0.0, 1.0)
        self.angle = 0.0
        self.scale = 1.0
        self.pixel_size = 0.0
        self.gradient_flag = 0
        self.gradient_reserved = 0
        self.gradient_angle = 0.0
        self.gradient_shift = 0.0
        self.single_color = 0
        self.tint = 0.0
        self.paths = List[HatchPath]()
        self.pattern_lines = List[HatchPatternLine]()
        self.seeds = List[HatchPoint2]()
        self.gradient_stops = List[GradientStop]()
        self.gradient_aci_hints = List[GradientAciHint]()


def _fits(c: BitCursor, count: Int, min_bits: Int) -> Bool:
    return (
        not c.failed and c.pos <= c.end and count <= (c.end - c.pos) // min_bits
    )


def _read_xy(data: List[UInt8], mut c: BitCursor) -> HatchPoint2:
    var x = take_double(data, c)
    var y = take_double(data, c)
    return HatchPoint2(x, y)


def _ellipse_param_to_polar(param: Float64, ratio: Float64) -> Float64:
    """Convert a DWG ellipse parameter to DXF polar angle, keeping turn count.
    """
    var x = cos(param)
    var y = sin(param)
    return param + atan2((ratio - 1.0) * x * y, x * x + ratio * y * y)


def _decode_spline_edge(
    data: List[UInt8], mut c: BitCursor, version: Int, mut out_edge: HatchEdge
) -> Bool:
    var s = HatchSplineEdge()
    s.degree = take_long(data, c)
    s.rational = take(data, c, 1) != 0
    s.periodic = take(data, c, 1) != 0
    var knot_count = take_long(data, c)
    var ctrl_count = take_long(data, c)
    var rat_bits = 2 if s.rational else 0
    if not _fits(c, knot_count, 2) or not _fits(c, ctrl_count, 128 + rat_bits):
        return False
    for _ in range(knot_count):
        s.knots.append(take_bd(data, c))
    for _ in range(ctrl_count):
        var pt = _read_xy(data, c)
        if s.rational:
            pt.extra = take_bd(data, c)
        s.controls.append(pt^)
    if version >= 2010:
        var fit_count = take_long(data, c)
        if fit_count > 0:
            if not _fits(c, fit_count + 2, 128):
                return False
            for _ in range(fit_count):  # pragma: no branch
                s.fits.append(_read_xy(data, c))
            s.start_tangent = _read_xy(data, c)
            s.end_tangent = _read_xy(data, c)
    out_edge.spline = s^
    return not c.failed


def _decode_path(
    data: List[UInt8],
    mut r: ObjectRecord,
    version: Int,
    mut out_path: HatchPath,
) -> Bool:
    out_path.flags = take_long(data, r.body)
    if (out_path.flags & HATCH_PATH_POLYLINE) != 0:
        out_path.has_bulges = take(data, r.body, 1) != 0
        out_path.closed = take(data, r.body, 1) != 0
        var count = take_long(data, r.body)
        var extra_bits = 2 if out_path.has_bulges else 0
        if not _fits(r.body, count, 128 + extra_bits):
            return False
        for _ in range(count):
            var pt = _read_xy(data, r.body)
            if out_path.has_bulges:
                pt.extra = take_bd(data, r.body)
            out_path.vertices.append(pt^)
    else:
        var count = take_long(data, r.body)
        if not _fits(r.body, count, 8):
            return False
        for _ in range(count):
            var edge = HatchEdge()
            edge.kind = take(data, r.body, 8)
            if edge.kind == HATCH_EDGE_LINE:
                edge.first = _read_xy(data, r.body)
                edge.second = _read_xy(data, r.body)
            elif edge.kind == HATCH_EDGE_ARC or edge.kind == HATCH_EDGE_ELLIPSE:
                edge.first = _read_xy(data, r.body)
                if edge.kind == HATCH_EDGE_ELLIPSE:
                    edge.second = _read_xy(data, r.body)
                edge.radius_or_ratio = take_bd(data, r.body)
                edge.start_angle = take_bd(data, r.body)
                edge.end_angle = take_bd(data, r.body)
                edge.ccw = take(data, r.body, 1) != 0
                if edge.kind == HATCH_EDGE_ELLIPSE and not r.body.failed:
                    edge.start_angle = _ellipse_param_to_polar(
                        edge.start_angle, edge.radius_or_ratio
                    )
                    edge.end_angle = _ellipse_param_to_polar(
                        edge.end_angle, edge.radius_or_ratio
                    )
            elif edge.kind == HATCH_EDGE_SPLINE:
                if not _decode_spline_edge(data, r.body, version, edge):
                    return False
            else:
                return False
            out_path.edges.append(edge^)

    var source_count = take_long(data, r.body)
    if r.body.failed or not _fits(r.refs, source_count, 8):
        return False
    for _ in range(source_count):
        out_path.source_handles.append(take_handle(data, r.refs, r.handle))
    return not r.refs.failed


def _decode_gradient(
    data: List[UInt8],
    mut c: BitCursor,
    mut strings: BitCursor,
    mut hatch: HatchPayload,
) -> Bool:
    hatch.gradient_flag = take_long(data, c)
    hatch.gradient_reserved = take_long(data, c)
    hatch.gradient_angle = take_bd(data, c)
    hatch.gradient_shift = take_bd(data, c)
    hatch.single_color = take_long(data, c)
    hatch.tint = take_bd(data, c)
    var color_count = take_long(data, c)
    if not _fits(c, color_count, 14):
        return False
    for _ in range(color_count):
        var pos = take_bd(data, c)
        var aci = take_short(data, c)
        var rgb = take_long(data, c)
        var flags = take(data, c, 8)
        if (flags & ~3) != 0:
            return False
        if (flags & 1) != 0:
            _ = take_text(data, strings)
            if strings.failed:
                return False
        if (flags & 2) != 0:
            _ = take_text(data, strings)
            if strings.failed:
                return False
        hatch.gradient_stops.append(GradientStop(pos, aci, rgb))
    hatch.gradient_name = take_text(data, strings)
    return not c.failed and not strings.failed


def _read_gradient_aci_hints(
    data: List[UInt8], prefix_start: BitCursor, mut hatch: HatchPayload
) -> Bool:
    var prefix = prefix_start
    while not prefix.failed:
        var size = take_short(data, prefix)
        if size == 0:
            break
        var app_handle = take_handle(data, prefix, 0)
        if not _fits(prefix, size, 8):
            return False
        var chunk = prefix
        chunk.end = prefix.pos + 8 * size
        prefix.pos += 8 * size
        if size == 3 and take(data, chunk, 8) == 70:
            var idx = take_le(data, chunk, 2)
            if idx <= 256:
                hatch.gradient_aci_hints.append(
                    GradientAciHint(app_handle, idx)
                )
    return not prefix.failed


def decode_hatch_payload(
    data: List[UInt8],
    mut r: ObjectRecord,
    version: Int,
    prefix_start: BitCursor,
) -> Optional[HatchPayload]:
    """Decode a complete `AcDbHatch` payload including paths and gradients."""
    var strings = record_strings(data, r.body)
    if strings.failed:
        return None
    r.body.end = strings.pos
    var h = HatchPayload()
    if not _decode_gradient(data, r.body, strings, h):
        return None
    if h.gradient_flag != 0 and not _read_gradient_aci_hints(
        data, prefix_start, h
    ):
        return None
    h.elevation = take_bd(data, r.body)
    h.normal = take_coord(data, r.body)
    h.pattern_name = take_text(data, strings)
    if strings.failed or strings.pos != strings.end:
        return None
    h.solid = take(data, r.body, 1) != 0
    h.associative = take(data, r.body, 1) != 0
    var path_count = take_long(data, r.body)
    if not _fits(r.body, path_count, 6):
        return None
    for _ in range(path_count):
        var path = HatchPath()
        if not _decode_path(data, r, version, path):
            return None
        if (path.flags & HATCH_PATH_DERIVED) != 0:
            h.derived = True
        h.paths.append(path^)
    h.style = take_short(data, r.body)
    h.pattern_type = take_short(data, r.body)
    if not h.solid:
        h.angle = take_bd(data, r.body)
        h.scale = take_bd(data, r.body)
        h.doubled = take(data, r.body, 1) != 0
        var line_count = take_short(data, r.body)
        if not _fits(r.body, line_count, 12):
            return None
        for _ in range(line_count):
            var line = HatchPatternLine()
            line.angle = take_bd(data, r.body)
            line.base_x = take_bd(data, r.body)
            line.base_y = take_bd(data, r.body)
            line.offset_x = take_bd(data, r.body)
            line.offset_y = take_bd(data, r.body)
            var dash_count = take_short(data, r.body)
            if not _fits(r.body, dash_count, 2):
                return None
            for _ in range(dash_count):
                line.dashes.append(take_bd(data, r.body))
            h.pattern_lines.append(line^)
    if h.derived:
        h.pixel_size = take_bd(data, r.body)
    var seed_count = take_long(data, r.body)
    if not _fits(r.body, seed_count, 128):
        return None
    for _ in range(seed_count):
        h.seeds.append(_read_xy(data, r.body))
    if (
        r.body.failed
        or r.body.pos != r.body.end
        or r.refs.end - r.refs.pos >= 8
    ):
        return None
    return h^


def _put_xy(mut out: String, group: Int, pt: HatchPoint2):
    put_stream_real(out, group, pt.x)
    put_stream_real(out, group + 10, pt.y)


def _write_edge(mut out: String, edge: HatchEdge):
    put_stream_int(out, 72, edge.kind)
    if edge.kind == HATCH_EDGE_SPLINE:
        var s = edge.spline.copy()
        put_stream_int(out, 94, s.degree)
        put_stream_int(out, 73, 1 if s.rational else 0)
        put_stream_int(out, 74, 1 if s.periodic else 0)
        put_stream_int(out, 95, len(s.knots))
        put_stream_int(out, 96, len(s.controls))
        for i in range(len(s.knots)):
            put_stream_real(out, 40, s.knots[i])
        for i in range(len(s.controls)):
            _put_xy(out, 10, s.controls[i])
            if s.rational:
                put_stream_real(out, 42, s.controls[i].extra)
        put_stream_int(out, 97, len(s.fits))
        for i in range(len(s.fits)):
            _put_xy(out, 11, s.fits[i])
        if len(s.fits) > 0:
            _put_xy(out, 12, s.start_tangent)
            _put_xy(out, 13, s.end_tangent)
        return
    _put_xy(out, 10, edge.first)
    if edge.kind != HATCH_EDGE_ARC:
        _put_xy(out, 11, edge.second)
    if edge.kind != HATCH_EDGE_LINE:
        put_stream_real(out, 40, edge.radius_or_ratio)
        put_stream_real(out, 50, edge.start_angle * RADIANS_TO_DEGREES)
        put_stream_real(out, 51, edge.end_angle * RADIANS_TO_DEGREES)
        put_stream_int(out, 73, 1 if edge.ccw else 0)


def write_hatch_dxf(
    mut out: String,
    hatch: HatchPayload,
    app_names: Dict[Int, String],
):
    """Emit a `HATCH` entity body (including associative sources and gradients).
    """
    put_stream_real(out, 10, 0.0)
    put_stream_real(out, 20, 0.0)
    put_stream_real(out, 30, hatch.elevation)
    put_stream_real(out, 210, hatch.normal.x)
    put_stream_real(out, 220, hatch.normal.y)
    put_stream_real(out, 230, hatch.normal.z)
    put_stream_string(out, 2, hatch.pattern_name)
    put_stream_int(out, 70, 1 if hatch.solid else 0)
    put_stream_int(out, 71, 1 if hatch.associative else 0)
    put_stream_int(out, 91, len(hatch.paths))
    for i in range(len(hatch.paths)):
        var p = hatch.paths[i].copy()
        put_stream_int(out, 92, p.flags)
        if (p.flags & HATCH_PATH_POLYLINE) != 0:
            put_stream_int(out, 72, 1 if p.has_bulges else 0)
            put_stream_int(out, 73, 1 if p.closed else 0)
            put_stream_int(out, 93, len(p.vertices))
            for j in range(len(p.vertices)):
                _put_xy(out, 10, p.vertices[j])
                if p.has_bulges:
                    put_stream_real(out, 42, p.vertices[j].extra)
        else:
            put_stream_int(out, 93, len(p.edges))
            for j in range(len(p.edges)):
                _write_edge(out, p.edges[j])
        put_stream_int(out, 97, len(p.source_handles))
        for j in range(len(p.source_handles)):
            put_stream_handle(out, 330, p.source_handles[j])

    put_stream_int(out, 75, hatch.style)
    put_stream_int(out, 76, hatch.pattern_type)
    if not hatch.solid:
        put_stream_real(out, 52, hatch.angle * RADIANS_TO_DEGREES)
        put_stream_real(out, 41, hatch.scale)
        put_stream_int(out, 77, 1 if hatch.doubled else 0)
        put_stream_int(out, 78, len(hatch.pattern_lines))
        for i in range(len(hatch.pattern_lines)):
            var line = hatch.pattern_lines[i].copy()
            put_stream_real(out, 53, line.angle * RADIANS_TO_DEGREES)
            put_stream_real(out, 43, line.base_x)
            put_stream_real(out, 44, line.base_y)
            put_stream_real(out, 45, line.offset_x)
            put_stream_real(out, 46, line.offset_y)
            put_stream_int(out, 79, len(line.dashes))
            for j in range(len(line.dashes)):
                put_stream_real(out, 49, line.dashes[j])
    if hatch.derived:
        put_stream_real(out, 47, hatch.pixel_size)
    put_stream_int(out, 98, len(hatch.seeds))
    for i in range(len(hatch.seeds)):
        _put_xy(out, 10, hatch.seeds[i])
    if hatch.gradient_flag != 0:
        put_stream_int(out, 450, hatch.gradient_flag)
        put_stream_int(out, 451, hatch.gradient_reserved)
        put_stream_real(out, 460, hatch.gradient_angle)
        put_stream_real(out, 461, hatch.gradient_shift)
        put_stream_int(out, 452, hatch.single_color)
        put_stream_real(out, 462, hatch.tint)
        put_stream_int(out, 453, len(hatch.gradient_stops))
        for i in range(len(hatch.gradient_stops)):
            var stop = hatch.gradient_stops[i].copy()
            var aci = stop.aci
            if i < 2:
                var target_app = (
                    "GRADIENTCOLOR2ACI" if i == 1 else "GRADIENTCOLOR1ACI"
                )
                for h_idx in range(len(hatch.gradient_aci_hints)):
                    var hint = hatch.gradient_aci_hints[h_idx].copy()
                    var name = app_names.get(hint.app_handle, "")
                    if name.upper() == target_app:
                        aci = hint.aci
                        break
            put_stream_real(out, 463, stop.position)
            put_stream_int(out, 63, aci)
            put_stream_int(out, 421, stop.rgb & 0xFFFFFF)
        put_stream_string(out, 470, hatch.gradient_name)
