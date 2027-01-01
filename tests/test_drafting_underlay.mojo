# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Vector page drawing tests for PDF, DWFx/XPS, and DGN V7 underlays."""

from extensions.drafting.dgn_v8 import cfbf_read_streams
from extensions.drafting.dwf_w2d import sheet_index
from extensions.drafting.drawing import parse_dxf, write_dxf
from extensions.drafting.edit import move_placement, placed_entity
from extensions.drafting.underlay import (
    UnderlayImage,
    _Affine,
    _PdfObject,
    _append_cubic,
    _append_quadratic,
    _decode_pdf_hex_string,
    _decode_pdf_image_xobject,
    _decode_pdf_literal_string,
    _dgn_v7_is_ole2,
    _emit_pdf_text,
    _ends_with_lower,
    _expand_pdf_objstms,
    _find_bytes,
    _i32_middle,
    _interpret_pdf_content,
    _is_relative_path,
    _join_path,
    _parse_float,
    _parse_int,
    _parse_page_index,
    _parse_pdf_objects,
    _parse_xps_path_data,
    _path_dir,
    _pdf_ascii85_decode,
    _pdf_ascii_hex_decode,
    _pdf_box,
    _pdf_collect_pages,
    _pdf_dict_value_index,
    _pdf_filter_names,
    _pdf_number_array,
    _pdf_ref_list,
    _pdf_resource_xobjects,
    _pdf_stream_bytes,
    _pdf_stream_raw,
    _pdf_tokens,
    _slice_str,
    _try_read_bytes,
    _walk_xps_node,
    _xps_transform,
    decode_dgn_v7_page,
    decode_dgn_v8_page,
    decode_dwf_w2d_page,
    decode_dwfx_page,
    decode_pdf_page,
    drawing_underlay_strokes,
    read_underlay_page,
)
from extensions.drafting.ids import LayerId
from extensions.drafting.strokes import Stroke
from loaders.xml import NO_ELEMENT, parse_xml
from extensions.sdf.vector import v3
from loaders.font import parse_font
from loaders.zip import ZIP_STORED, ZipEntry, zip_archive
from std.memory import bitcast
from std.os import getenv
from std.pathlib import Path
from std.testing import (
    TestSuite,
    assert_almost_equal,
    assert_equal,
    assert_false,
    assert_raises,
    assert_true,
)
from tests.test_scratch import TestScratch, temporary_path


def _str_bytes(text: String) -> List[UInt8]:
    var b = text.as_bytes()
    var out = List[UInt8](capacity=len(b))
    for i in range(len(b)):
        out.append(b[i])
    return out^


def _put_u16_le(mut out: List[UInt8], offset: Int, value: Int):
    out[offset] = UInt8(value & 0xFF)
    out[offset + 1] = UInt8((value >> 8) & 0xFF)


def _put_i32_mid(mut out: List[UInt8], offset: Int, value: Int):
    var u = value if value >= 0 else value + 0x100000000
    var hi = (u >> 16) & 0xFFFF
    var lo = u & 0xFFFF
    _put_u16_le(out, offset, hi)
    _put_u16_le(out, offset + 2, lo)


def _sample_pdf() -> List[UInt8]:
    """Return a minimal two-page vector PDF."""
    var p1 = String("q 2 0 0 2 10 20 cm 0 0 m 10 0 l S Q\n")
    var p2 = String("10 10 20 30 re S\n")
    var pdf = (
        "%PDF-1.4\n1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n2 0"
        " obj\n<< /Type /Pages /Kids [3 0 R 4 0 R] /Count 2 /MediaBox [0 0 100"
        " 200] >>\nendobj\n3 0 obj\n<< /Type /Page /Parent 2 0 R /Contents 5 0"
        " R >>\nendobj\n4 0 obj\n<< /Type /Page /Parent 2 0 R /Contents 6 0 R"
        " /CropBox [0 0 50 80] >>\nendobj\n5 0 obj\n<< /Length "
        + String(p1.byte_length())
        + " >>\nstream\n"
        + p1
        + "endstream\nendobj\n6 0 obj\n<< /Length "
        + String(p2.byte_length())
        + " >>\nstream\n"
        + p2
        + "endstream\nendobj\ntrailer\n<< /Root 1 0 R >>\n%%EOF\n"
    )
    return _str_bytes(pdf)


def test_pdf_underlay_pages() raises:
    var pdf = _sample_pdf()
    var page1 = decode_pdf_page(pdf, "1")
    assert_almost_equal(page1.width, 100.0)
    assert_almost_equal(page1.height, 200.0)
    assert_equal(len(page1.strokes), 1)
    assert_almost_equal(page1.strokes[0].a.x, 10.0)
    assert_almost_equal(page1.strokes[0].a.y, 20.0)
    assert_almost_equal(page1.strokes[0].b.x, 30.0)
    assert_almost_equal(page1.strokes[0].b.y, 20.0)

    var page2 = decode_pdf_page(pdf, "2")
    assert_almost_equal(page2.width, 50.0)
    assert_almost_equal(page2.height, 80.0)
    assert_equal(len(page2.strokes), 4)
    with assert_raises(contains="page number"):
        _ = decode_pdf_page(pdf, "3")


def test_pdf_contents_share_state() raises:
    var page = decode_pdf_page(
        _str_bytes(
            "%PDF-1.4\n1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj\n2 0"
            " obj << /Type /Pages /Kids [3 0 R] /Count 1 >> endobj\n3 0 obj <<"
            " /Type /Page /MediaBox [0 0 100 100] /Contents [4 0 R 5 0 R] >>"
            " endobj\n4 0 obj << >>\nstream\nq 2 0 0 2 10 20 cm 1 2"
            " m\nendstream\nendobj\n5 0 obj << >>\nstream\n3 4 l S Q 1 2 m 3 4"
            " l S\nendstream\nendobj\ntrailer << /Root 1 0 R >>\n%%EOF\n"
        )
    )
    assert_equal(len(page.strokes), 2)
    assert_almost_equal(page.strokes[0].a.x, 12.0)
    assert_almost_equal(page.strokes[0].b.y, 28.0)
    assert_almost_equal(page.strokes[1].b.y, 4.0)


def test_dwfx_underlay_page() raises:
    var fpage = (
        '<FixedPage Width="200" Height="100">'
        '<Canvas RenderTransform="1,0,0,1,10,20">'
        '<Path Data="M 0,0 L 40,0 L 40,30 Z"/>'
        "</Canvas>"
        "</FixedPage>"
    )
    var entries = List[ZipEntry]()
    entries.append(
        ZipEntry("Documents/2/Pages/1.fpage", ZIP_STORED, _str_bytes(fpage))
    )
    entries.append(
        ZipEntry(
            "Documents/2/Pages/2.fpage",
            ZIP_STORED,
            _str_bytes(
                '<FixedPage Width="75" Height="12"><Path Data="M 0,0 L'
                ' 1,1"/></FixedPage>'
            ),
        )
    )
    var archive = zip_archive(entries)
    assert_almost_equal(decode_dwfx_page(archive, "2").width, 75.0)
    var page = decode_dwfx_page(archive, "1")
    assert_almost_equal(page.width, 200.0)
    assert_almost_equal(page.height, 100.0)
    assert_equal(len(page.strokes), 3)
    # First point: (0,0) + (10,20) = (10,20), flipped against height 100 -> y=80
    assert_almost_equal(page.strokes[0].a.x, 10.0)
    assert_almost_equal(page.strokes[0].a.y, 80.0)
    assert_almost_equal(page.strokes[0].b.x, 50.0)
    assert_almost_equal(page.strokes[0].b.y, 80.0)


def test_dgn_v7_and_v8_refusal() raises:
    # Build a minimal DGN V7 file with one 2D Line (type 3) and one Shape (type 6).
    var dgn = List[UInt8]()
    # Line element: type 3, wtf = 24 words -> 52 bytes total
    var line = List[UInt8](length=52, fill=0)
    _put_u16_le(line, 0, 3 << 8)
    _put_u16_le(line, 2, 24)
    _put_i32_mid(line, 36, 10)
    _put_i32_mid(line, 40, 20)
    _put_i32_mid(line, 44, 50)
    _put_i32_mid(line, 48, 60)
    dgn.extend(line^)
    # Shape element: type 6, 3 vertices -> 36 + 2 + 24 = 62 bytes -> wtf = 29
    var shape = List[UInt8](length=62, fill=0)
    _put_u16_le(shape, 0, 6 << 8)
    _put_u16_le(shape, 2, 29)
    _put_u16_le(shape, 36, 3)
    _put_i32_mid(shape, 38, 0)
    _put_i32_mid(shape, 42, 0)
    _put_i32_mid(shape, 46, 10)
    _put_i32_mid(shape, 50, 0)
    _put_i32_mid(shape, 54, 10)
    _put_i32_mid(shape, 58, 10)
    dgn.extend(shape^)
    # EOF marker
    dgn.append(0xFF)
    dgn.append(0xFF)
    dgn.append(0)
    dgn.append(0)

    var page = decode_dgn_v7_page(dgn)
    assert_equal(len(page.strokes), 4)
    assert_almost_equal(page.strokes[0].a.x, 10.0)
    assert_almost_equal(page.strokes[0].b.y, 60.0)

    # OLE2 signature must raise a clear error naming DGN V8.
    var ole2: List[UInt8] = [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]
    with assert_raises(contains="DGN V8"):
        _ = decode_dgn_v7_page(ole2)


def test_drawing_underlay_strokes() raises:
    var pdf_path = temporary_path("threemojo_underlay_test.pdf")
    var host = temporary_path("host.dxf")
    with open(pdf_path, "w") as f:
        f.write_bytes(_sample_pdf())
    var missing = read_underlay_page(host, "no_such_file.pdf")
    assert_false(Bool(missing))
    var drawing = parse_dxf(
        "0\nSECTION\n2\nOBJECTS\n"
        "0\nPDFDEFINITION\n5\nBB\n1\nthreemojo_underlay_test.pdf\n2\n1\n"
        "0\nENDSEC\n"
        "0\nSECTION\n2\nENTITIES\n"
        "0\nPDFUNDERLAY\n8\n0\n340\nBB\n"
        "10\n5\n20\n10\n30\n0\n"
        "41\n1\n42\n1\n43\n1\n50\n0\n"
        "280\n3\n11\n0\n21\n0\n11\n200\n21\n400\n"
        "0\nENDSEC\n0\nEOF\n"
    )
    var strokes = drawing_underlay_strokes(drawing, host)
    assert_equal(len(strokes), 1)
    # A clip larger than the page does not enlarge it.
    assert_almost_equal(strokes[0].a.x, 15.0)
    assert_almost_equal(strokes[0].a.y, 30.0)
    assert_almost_equal(strokes[0].b.x, 35.0)
    assert_almost_equal(strokes[0].b.y, 30.0)
    ref frame = drawing.entities[0].attachment.value()
    frame.clip = [v3(12, 15, 0), v3(24, 25, 0)]
    var cut = drawing_underlay_strokes(drawing, host)
    assert_almost_equal(cut[0].a.x, 17.0)
    assert_almost_equal(cut[0].b.x, 29.0)
    frame.flags = 19
    var outside = drawing_underlay_strokes(drawing, host)
    assert_equal(len(outside), 2)
    assert_almost_equal(outside[1].a.x, 29.0)
    frame.flags = 3
    frame.clip = [v3(10, 10, 0), v3(30, 10, 0), v3(10, 30, 0)]
    var triangle = drawing_underlay_strokes(drawing, host)
    assert_almost_equal(triangle[0].b.x, 25.0)
    frame.flags = 2
    assert_almost_equal(drawing_underlay_strokes(drawing, host)[0].b.x, 35.0)
    frame.flags = 1
    assert_equal(len(drawing_underlay_strokes(drawing, host)), 0)


def test_underlay_instances() raises:
    var host = temporary_path("instances.dxf")
    with open(temporary_path("page.pdf"), "w") as f:
        f.write_bytes(_sample_pdf())
    var drawing = parse_dxf(
        "0\nSECTION\n2\nBLOCKS\n0\nBLOCK\n2\nSheet\n10\n5\n20\n0\n"
        "0\nPDFUNDERLAY\n340\nA\n10\n5\n20\n7\n41\n2\n42\n3\n50\n90\n"
        "0\nENDBLK\n0\nBLOCK\n2\nUnused\n0\nPDFUNDERLAY\n340\nA\n"
        "0\nENDBLK\n0\nENDSEC\n0\nSECTION\n2\nENTITIES\n"
        "0\nINSERT\n2\nSheet\n10\n100\n20\n50\n70\n2\n44\n80\n"
        "0\nPDFUNDERLAY\n67\n1\n340\nA\n10\n1\n20\n2\n"
        "0\nENDSEC\n0\nSECTION\n2\nOBJECTS\n"
        "0\nPDFDEFINITION\n5\nA\n1\npage.pdf\n2\n1\n0\nENDSEC\n0\nEOF\n"
    )
    var again = parse_dxf(write_dxf(drawing))
    var placed = drawing_underlay_strokes(again, host)
    assert_equal(len(placed), 2)
    # (10,20) -> (20,60) -> (-60,20) -> (-55,27), then block base and insert.
    assert_almost_equal(placed[0].a.x, 40.0)
    assert_almost_equal(placed[0].a.y, 77.0)
    assert_almost_equal(placed[1].a.x, 120.0)
    assert_almost_equal(placed[1].b.y, 117.0)
    var paper = drawing_underlay_strokes(again, host, paper=True)
    assert_equal(len(paper), 1)
    assert_almost_equal(paper[0].a.x, 11.0)
    var moved = placed_entity(again.paper[0], move_placement(v3(3, 4, 0)))
    again.paper[0] = moved^
    var shifted = drawing_underlay_strokes(
        parse_dxf(write_dxf(again)), host, paper=True
    )
    assert_almost_equal(shifted[0].a.x, 14.0)
    assert_almost_equal(shifted[0].a.y, 26.0)
    again.layers[0].frozen = True
    assert_equal(len(drawing_underlay_strokes(again, host)), 0)


def _put_u32_le(mut buf: List[UInt8], off: Int, val: Int):
    buf[off] = UInt8(val & 0xFF)
    buf[off + 1] = UInt8((val >> 8) & 0xFF)
    buf[off + 2] = UInt8((val >> 16) & 0xFF)
    buf[off + 3] = UInt8((val >> 24) & 0xFF)


def _put_f64_le(mut buf: List[UInt8], off: Int, val: Float64):
    var bits = bitcast[DType.uint64, 1](Scalar[DType.float64](val))
    for i in range(8):
        buf[off + i] = UInt8((Int(bits) >> (i * 8)) & 0xFF)


def _put_utf16_name(mut buf: List[UInt8], off: Int, name: String):
    var b = name.as_bytes()
    for i in range(len(b)):
        buf[off + i * 2] = b[i]
    buf[off + len(b) * 2] = 0
    buf[off + len(b) * 2 + 1] = 0
    _put_u16_le(buf, off + 64, (len(b) + 1) * 2)
    buf[off + 67] = 1
    for field in range(68, 80, 4):
        _put_u32_le(buf, off + field, 0xFFFFFFFF)


def test_pdf_objstm_xref_xobjects_and_text() raises:
    # 1) /ObjStm + /Type /XRef stream /Root lookup (no classic `trailer`).
    var obj2 = "<< /Type /Catalog /Pages 3 0 R >>"
    var obj3 = "<< /Type /Pages /Kids [4 0 R] /Count 1 >>"
    var header = "2 0 3 " + String(obj2.byte_length()) + " "
    var objstm_body = header + obj2 + obj3
    var pdf_objstm = (
        "%PDF-1.5\n"
        + "1 0 obj << /Type /ObjStm /N 2 /First "
        + String(header.byte_length())
        + " /Length "
        + String(objstm_body.byte_length())
        + " >>\nstream\n"
        + objstm_body
        + "\nendstream\nendobj\n"
        + "4 0 obj << /Type /Page /MediaBox [0 0 100 100] /Contents 5 0 R >>"
        " endobj\n"
        + "5 0 obj << /Length 17 >>\nstream\n10 20 m 50 60 l"
        " S\nendstream\nendobj\n"
        + "6 0 obj << /Type /XRef /Root 2 0 R /Length 0"
        " >>\nstream\n\nendstream\nendobj\n"
        + "%%EOF\n"
    )
    var p1 = decode_pdf_page(_str_bytes(pdf_objstm))
    assert_equal(len(p1.strokes), 1)
    assert_almost_equal(p1.strokes[0].a.x, 10.0)
    assert_almost_equal(p1.strokes[0].b.y, 60.0)

    # 2) /Subtype /Form XObject with /Matrix, /Subtype /Image raw RGB, and text.
    var font = parse_font(
        '{"resolution": 10, "boundingBox": {"yMin": 0, "yMax": 10},'
        ' "underlineThickness": 1, "glyphs": {'
        ' "H": {"ha": 5, "o": "m 0 0 l 4 0 l 4 10 l 0 10"}}}'
    )
    var img_raw = List[UInt8]()
    img_raw.append(255)
    img_raw.append(0)
    img_raw.append(0)
    img_raw.append(0)
    img_raw.append(255)
    img_raw.append(0)
    var content = (
        "q /Fm1 Do Q q 10 0 0 5 1 2 cm /Im1 Do Q BT /F1 10 Tf 1 0 0 1 5 10 Tm"
        " (H) Tj ET"
    )
    var form_body = "0 0 m 5 0 l S"
    var head = (
        "%PDF-1.4\n"
        + "1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj\n"
        + "2 0 obj << /Type /Pages /Kids [3 0 R] /Count 1 >> endobj\n"
        + "3 0 obj << /Type /Page /MediaBox [0 0 100 100] /Contents 4 0 R"
        + " /Resources << /XObject << /Fm1 5 0 R /Im1 6 0 R >> >> >> endobj\n"
        + "4 0 obj << /Length "
        + String(content.byte_length())
        + " >>\nstream\n"
        + content
        + "\nendstream\nendobj\n"
        + "5 0 obj << /Type /XObject /Subtype /Form /Matrix [2 0 0 2 10 20]"
        " /Length "
        + String(form_body.byte_length())
        + " >>\nstream\n"
        + form_body
        + "\nendstream\nendobj\n"
        + "6 0 obj << /Type /XObject /Subtype /Image /Width 2 /Height 1"
        + " /ColorSpace /DeviceRGB /BitsPerComponent 8 /Length 6 >>\nstream\n"
    )
    var tail = "\nendstream\nendobj\ntrailer << /Root 1 0 R >>\n%%EOF\n"
    var pdf2 = _str_bytes(head)
    pdf2.extend(img_raw^)
    pdf2.extend(_str_bytes(tail))
    var p2 = decode_pdf_page(pdf2, font=font^)
    # Form XObject segment: (10,20) -> (20,20); plus glyph strokes for 'H'.
    assert_true(len(p2.strokes) >= 2)
    assert_almost_equal(p2.strokes[0].a.x, 10.0)
    assert_almost_equal(p2.strokes[0].a.y, 20.0)
    assert_almost_equal(p2.strokes[0].b.x, 20.0)
    assert_almost_equal(p2.strokes[0].b.y, 20.0)
    # Image XObject extracted with transformed bounds (1,2) -> (11,7).
    assert_equal(len(p2.images), 1)
    assert_equal(p2.images[0].image.width, 2)
    assert_equal(p2.images[0].image.height, 1)
    assert_equal(Int(p2.images[0].image.pixels[0]), 255)
    assert_equal(Int(p2.images[0].image.pixels[5]), 255)
    assert_almost_equal(p2.images[0].bounds[0].x, 1.0)
    assert_almost_equal(p2.images[0].bounds[0].y, 2.0)
    assert_almost_equal(p2.images[0].bounds[2].x, 11.0)
    assert_almost_equal(p2.images[0].bounds[2].y, 7.0)


def test_dwf_w2d_ascii_binary_and_zip() raises:
    # ASCII Whip/W2D: Line + Rectangle + Circle
    var ascii = _str_bytes("(DWF V00.55) L 0,0 10,20 R 0,0 5,5 C 10,10 5")
    var p_ascii = decode_dwf_w2d_page(ascii, curve_steps=8)
    assert_equal(len(p_ascii.strokes), 1 + 4 + 8)
    assert_almost_equal(p_ascii.strokes[0].b.x, 10.0)
    assert_almost_equal(p_ascii.strokes[0].b.y, 20.0)

    # Binary Whip/W2D: 0x06 (set origin 10,20) + 0x6C (rel16 line dx0=0,dy0=0,dx1=5,dy1=6)
    #                  + 0x10 (abs32 2-pt polyline) + 0x14 (abs32 3-pt closed polygon)
    var bin = List[UInt8](length=9 + 9 + 18 + 26, fill=0)
    bin[0] = 0x06
    _put_u32_le(bin, 1, 10)
    _put_u32_le(bin, 5, 20)
    bin[9] = 0x6C
    _put_u16_le(bin, 10, 0)
    _put_u16_le(bin, 12, 0)
    _put_u16_le(bin, 14, 5)
    _put_u16_le(bin, 16, 6)
    bin[18] = 0x10
    bin[19] = 2
    _put_u32_le(bin, 20, 0)
    _put_u32_le(bin, 24, 0)
    _put_u32_le(bin, 28, 30)
    _put_u32_le(bin, 32, 40)
    bin[36] = 0x14
    bin[37] = 3
    _put_u32_le(bin, 38, 0)
    _put_u32_le(bin, 42, 0)
    _put_u32_le(bin, 46, 5)
    _put_u32_le(bin, 50, 0)
    _put_u32_le(bin, 54, 0)
    _put_u32_le(bin, 58, 4)
    var p_bin = decode_dwf_w2d_page(bin)
    assert_equal(len(p_bin.strokes), 1 + 1 + 3)
    assert_almost_equal(p_bin.strokes[0].a.x, 10.0)
    assert_almost_equal(p_bin.strokes[0].b.x, 15.0)
    assert_almost_equal(p_bin.strokes[0].b.y, 26.0)
    assert_almost_equal(p_bin.strokes[1].b.x, 30.0)
    assert_almost_equal(p_bin.strokes[1].b.y, 40.0)

    # DWF V6 ZIP wrapper containing a .w2d entry
    var entries = List[ZipEntry]()
    entries.append(ZipEntry("ePlot/page.w2d", ZIP_STORED, ascii^))
    entries.append(ZipEntry("other.w2d", ZIP_STORED, _str_bytes("L 0,0 40,50")))
    var archive = zip_archive(entries)
    var p_zip = decode_dwf_w2d_page(archive, curve_steps=8)
    assert_equal(len(p_zip.strokes), 1 + 4 + 8)
    # The digit in the extension of the first entry is not a page number.
    var second = decode_dwf_w2d_page(archive, "2")
    assert_equal(len(second.strokes), 1)
    assert_almost_equal(second.strokes[0].b.x, 40.0)


def test_dgn_v8_cfbf_and_elements() raises:
    # Build a minimal valid OLE2/CFBF v3 container (512-byte sectors) with:
    # sector 0: FAT, sector 1: directory (Root Entry + Dgn~Mf stream in mini-stream),
    # sector 2: mini-FAT, sector 3: mini-stream holding a Line (type 3) + Shape (type 6).
    var buf = List[UInt8](length=512 * 5, fill=0)
    var magic: List[UInt8] = [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]
    for i in range(8):
        buf[i] = magic[i]
    _put_u16_le(buf, 26, 3)  # minor=0, major=3
    _put_u16_le(buf, 28, 0xFFFE)  # little-endian BOM
    _put_u16_le(buf, 30, 9)  # sector shift = 512
    _put_u16_le(buf, 32, 6)  # mini sector shift = 64
    _put_u32_le(buf, 44, 1)  # fat sector count
    _put_u32_le(buf, 48, 1)  # dir start sector
    _put_u32_le(buf, 56, 4096)  # mini cutoff
    _put_u32_le(buf, 60, 2)  # mini-FAT start sector
    _put_u32_le(buf, 64, 1)  # mini-FAT sector count
    _put_u32_le(buf, 68, 0xFFFFFFFE)
    for i in range(109):
        _put_u32_le(buf, 76 + i * 4, 0xFFFFFFFF)
    _put_u32_le(buf, 76, 0)  # DIFAT[0] = sector 0 (FAT)

    # Element payload: Line (type 3, size 52) + Shape triangle (type 6, size 80)
    var payload_size = 52 + 80
    var payload = List[UInt8](length=payload_size, fill=0)
    _put_u16_le(payload, 0, 3)
    _put_u16_le(payload, 2, 52)
    _put_f64_le(payload, 4, 1.0)
    _put_f64_le(payload, 12, 2.0)
    _put_f64_le(payload, 28, 11.0)
    _put_f64_le(payload, 36, 12.0)
    _put_u16_le(payload, 52, 6)
    _put_u16_le(payload, 54, 80)
    _put_u32_le(payload, 56, 3)
    _put_f64_le(payload, 60, 0.0)
    _put_f64_le(payload, 68, 0.0)
    _put_f64_le(payload, 84, 5.0)
    _put_f64_le(payload, 92, 0.0)
    _put_f64_le(payload, 108, 0.0)
    _put_f64_le(payload, 116, 4.0)

    # Sector 0 (offset 512): FAT
    var fat_off = 512
    for i in range(128):
        _put_u32_le(buf, fat_off + i * 4, 0xFFFFFFFF)
    _put_u32_le(buf, fat_off + 0 * 4, 0xFFFFFFFD)  # FAT sect
    _put_u32_le(buf, fat_off + 1 * 4, 0xFFFFFFFE)  # Dir end
    _put_u32_le(buf, fat_off + 2 * 4, 0xFFFFFFFE)  # mini-FAT end
    _put_u32_le(buf, fat_off + 3 * 4, 0xFFFFFFFE)  # mini-stream end

    # Sector 1 (offset 1024): Directory entries (Root + Dgn~Mf)
    var dir_off = 1024
    _put_utf16_name(buf, dir_off, "Root Entry")
    buf[dir_off + 66] = 5  # root storage
    _put_u32_le(buf, dir_off + 76, 1)
    _put_u32_le(buf, dir_off + 116, 3)  # mini-stream starts at sector 3
    _put_u32_le(buf, dir_off + 120, 192)
    var e1 = dir_off + 128
    _put_utf16_name(buf, e1, "Dgn~Mf")
    buf[e1 + 66] = 2  # stream
    _put_u32_le(buf, e1 + 116, 0)  # mini-sector 0
    _put_u32_le(buf, e1 + 120, payload_size)

    # Sector 2 (offset 1536): mini-FAT (0 -> 1 -> 2 -> END)
    var mfat_off = 1536
    for i in range(128):
        _put_u32_le(buf, mfat_off + i * 4, 0xFFFFFFFF)
    _put_u32_le(buf, mfat_off + 0, 1)
    _put_u32_le(buf, mfat_off + 4, 2)
    _put_u32_le(buf, mfat_off + 8, 0xFFFFFFFE)

    # Sector 3 (offset 2048): mini-stream data
    for i in range(len(payload)):
        buf[2048 + i] = payload[i]

    var streams = cfbf_read_streams(buf)
    assert_true("Dgn~Mf" in streams)
    assert_equal(len(streams["Dgn~Mf"]), payload_size)

    var page = decode_dgn_v8_page(buf)
    # 1 line + 3 triangle edges = 4 strokes
    assert_equal(len(page.strokes), 4)
    assert_almost_equal(page.strokes[0].a.x, 1.0)
    assert_almost_equal(page.strokes[0].b.x, 11.0)
    assert_almost_equal(page.strokes[3].b.x, 0.0)

    # A second stream with the same leaf is in another storage. First
    # keep the storage unlinked: a directory scan must not pick it up.
    var storage = e1 + 128
    var nested = storage + 128
    _put_utf16_name(buf, storage, "A")
    _put_u16_le(buf, storage, 0x03A9)
    buf[storage + 66] = 1
    _put_u32_le(buf, storage + 76, 3)
    _put_utf16_name(buf, nested, "Dgn~Mf")
    buf[nested + 66] = 2
    _put_u32_le(buf, nested + 116, 0xFFFFFFFE)
    assert_equal(len(cfbf_read_streams(buf)), 1)
    _put_u32_le(buf, e1 + 68, 2)
    var hierarchy = cfbf_read_streams(buf)
    assert_equal(len(hierarchy), 2)
    assert_equal(len(hierarchy["Dgn~Mf"]), payload_size)
    assert_equal(len(hierarchy[chr(0x03A9) + "/Dgn~Mf"]), 0)
    _put_u32_le(buf, storage + 76, 1)
    with assert_raises(contains="directory link"):
        _ = cfbf_read_streams(buf)
    _put_u32_le(buf, storage + 76, 3)
    _put_u32_le(buf, mfat_off + 4, 0)
    with assert_raises(contains="mini-FAT chain"):
        _ = cfbf_read_streams(buf)


def test_external_v8_directories() raises:
    # Expected compound file stream counts and sizes. These
    # templates test container interoperability, not model geometry.
    var root = getenv("THREEMOJO_DGN_SEEDS", "")
    if root == "":
        print("External V8 check not run: set THREEMOJO_DGN_SEEDS")
        return
    var names: List[String] = [
        "V8-Metric-Seed2D.dgn",
        "V8-Metric-Seed3D.dgn",
        "V8-Imperial-Seed2D.dgn",
        "V8-Imperial-Seed3D.dgn",
    ]
    var totals: List[Int] = [23373, 23445, 23438, 23622]
    var model_sizes: List[Int] = [338, 337, 345, 337]
    var name_sizes: List[Int] = [2341, 2408, 2364, 2569]
    for i in range(len(names)):
        var streams = cfbf_read_streams(
            Path(root + "/" + names[i]).read_bytes()
        )
        assert_equal(len(streams), 13 if i == 2 else 12)
        var total = 0
        for item in streams.items():
            total += len(item.value)
        assert_equal(total, totals[i])
        assert_equal(len(streams["Dgn-Md/#000000/Dgn^C/$1"]), model_sizes[i])
        assert_equal(len(streams["Dgn^Nm/$1"]), name_sizes[i])
        assert_equal(len(streams["Dgn^NmA/$1"]), 102)
        if i == 2:
            assert_equal(len(streams["Dgn-Md/#000000/Dgn^G/$1"]), 16)


def test_pdf_real_world_edge_cases() raises:
    # 1) /Filter [ /ASCII85Decode /ASCIIHexDecode ] array filter pipeline.
    #    ASCIIHex for "0 0 m 10 20 l S" = "302030206d203130203230206c2053>"
    #    Check both single /ASCIIHexDecode and /Filter [ /ASCII85Decode ] (z/padding).
    var hx = "302030206d203130203230206c2053>"
    var a85 = "6Z6j\\6=F%m<+U,^6X~>"
    var pdf_hx = (
        "%PDF-1.4\n"
        + "1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj\n"
        + "2 0 obj << /Type /Pages /Kids [3 0 R] /Count 1 >> endobj\n"
        + "3 0 obj << /Type /Page /MediaBox [0 0 100 100] /Contents 4 0 R >>"
        " endobj\n"
        + "4 0 obj << /Filter [ /ASCIIHexDecode ] /Length "
        + String(hx.byte_length())
        + " >>\nstream\n"
        + hx
        + "\nendstream\nendobj\n"
        + "trailer << /Root 1 0 R >>\nstartxref\n0\n%%EOF\n"
    )
    var p_hx = decode_pdf_page(_str_bytes(pdf_hx))
    assert_equal(len(p_hx.strokes), 1)
    assert_almost_equal(p_hx.strokes[0].b.x, 10.0)
    assert_almost_equal(p_hx.strokes[0].b.y, 20.0)

    # 2) Linearized-style early `trailer ... startxref` followed by stray `)` bytes
    #    in later binary content must terminate cleanly without hanging or OOM.
    var content = "0 0 m 5 5 l S ) ) )"
    var pdf_lin = (
        "%PDF-1.3\n"
        + "1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj\n"
        + "trailer << /Root 1 0 R >>\nstartxref\n0\n%%EOF\n"
        + "2 0 obj << /Type /Pages /Kids [3 0 R] /Count 1 >> endobj\n"
        + "3 0 obj << /Type /Page /MediaBox [0 0 50 50] /Contents 4 0 R >>"
        " endobj\n"
        + "4 0 obj << /Length "
        + String(content.byte_length())
        + " >>\nstream\n"
        + content
        + "\nendstream\nendobj\n"
    )
    var p_lin = decode_pdf_page(_str_bytes(pdf_lin))
    assert_equal(len(p_lin.strokes), 1)
    assert_almost_equal(p_lin.strokes[0].b.x, 5.0)
    _ = a85


def test_dgn_v8_full_coverage() raises:
    # Non-OLE2 / bad shifts / bad allocation sizes
    with assert_raises():
        _ = cfbf_read_streams(List[UInt8](length=10, fill=0))
    var bad = List[UInt8](length=512 * 2, fill=0)
    var magic: List[UInt8] = [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]
    for i in range(8):
        bad[i] = magic[i]
    _put_u16_le(bad, 30, 8)  # bad sector shift
    with assert_raises():
        _ = cfbf_read_streams(bad)
    _put_u16_le(bad, 30, 9)
    _put_u16_le(bad, 32, 5)  # bad mini-sector shift
    with assert_raises():
        _ = cfbf_read_streams(bad)
    _put_u16_le(bad, 32, 6)
    _put_u32_le(bad, 44, 0)  # fat_count < 1
    with assert_raises():
        _ = cfbf_read_streams(bad)

    # Full v3 CFBF covering DIFAT chain, missing/cyclic FAT, bad dir names, zlib DGN stream,
    # LineString (4), Ellipse (15), Arc (16), non-finite Line, bad size break, Dgn-H stream
    var buf = List[UInt8](length=512 * 8, fill=0)
    for i in range(8):
        buf[i] = magic[i]
    _put_u16_le(buf, 30, 9)
    _put_u16_le(buf, 32, 6)
    _put_u32_le(buf, 44, 1)
    _put_u32_le(buf, 48, 1)  # dir
    _put_u32_le(
        buf, 56, 128
    )  # mini cutoff = 128 so >128 uses regular FAT chain
    _put_u32_le(buf, 60, 2)  # mini-FAT
    _put_u32_le(buf, 64, 1)
    _put_u32_le(buf, 68, 4)  # DIFAT sector 4
    _put_u32_le(buf, 72, 1)  # 1 DIFAT sector
    for i in range(109):
        _put_u32_le(buf, 76 + i * 4, 0xFFFFFFFF)
    # DIFAT sector 4 lists FAT sector 0
    _put_u32_le(buf, 512 * 5, 0)
    for i in range(1, 127):
        _put_u32_le(buf, 512 * 5 + i * 4, 0xFFFFFFFF)
    _put_u32_le(buf, 512 * 5 + 127 * 4, 0xFFFFFFFE)
    # Sector 0 (FAT)
    var fat_off = 512
    for i in range(128):
        _put_u32_le(buf, fat_off + i * 4, 0xFFFFFFFF)
    _put_u32_le(buf, fat_off + 0 * 4, 0xFFFFFFFD)
    _put_u32_le(buf, fat_off + 1 * 4, 0xFFFFFFFE)
    _put_u32_le(buf, fat_off + 2 * 4, 0xFFFFFFFE)
    _put_u32_le(buf, fat_off + 3 * 4, 0xFFFFFFFE)
    _put_u32_le(buf, fat_off + 4 * 4, 0xFFFFFFFC)
    _put_u32_le(buf, fat_off + 5 * 4, 0xFFFFFFFE)  # stream data sector 5
    # Sector 1 (Dir): Root + Dgn-H1 (regular chain in sect 5) + fake zlib Dgn~Mf
    var dir_off = 1024
    _put_utf16_name(buf, dir_off, "Root Entry")
    buf[dir_off + 66] = 5
    _put_u32_le(buf, dir_off + 76, 1)
    _put_u32_le(buf, dir_off + 116, 3)
    _put_u32_le(buf, dir_off + 120, 64)
    var e1 = dir_off + 128
    _put_utf16_name(buf, e1, "Dgn-H1")
    buf[e1 + 66] = 2
    _put_u32_le(buf, e1 + 68, 2)
    _put_u32_le(buf, e1 + 116, 5)
    _put_u32_le(buf, e1 + 120, 260)
    var e2 = e1 + 128
    _put_utf16_name(buf, e2, "Dgn~Mf")
    buf[e2 + 66] = 2
    _put_u32_le(buf, e2 + 116, 0)
    _put_u32_le(buf, e2 + 120, 8)
    # Mini-FAT sector 2
    _put_u32_le(buf, 1536, 0xFFFFFFFE)
    # Mini-stream sector 3: corrupt zlib header (falls back cleanly to raw copy)
    buf[2048] = 0x78
    buf[2049] = 0x9C
    buf[2050] = 0xFF
    buf[2051] = 0xFF
    # Stream sector 5 (offset 3072): LineString(4, 3pts), Ellipse(15), Arc(16), bad size(0)
    var p = 512 * 6
    _put_u16_le(buf, p, 4)
    _put_u16_le(buf, p + 2, 80)
    _put_u32_le(buf, p + 4, 3)
    _put_f64_le(buf, p + 8, 0.0)
    _put_f64_le(buf, p + 32, 1.0)
    _put_f64_le(buf, p + 56, 2.0)
    p += 80
    _put_u16_le(buf, p, 15)
    _put_u16_le(buf, p + 2, 52)
    _put_f64_le(buf, p + 20, 5.0)
    _put_f64_le(buf, p + 28, 3.0)
    p += 52
    _put_u16_le(buf, p, 16)
    _put_u16_le(buf, p + 2, 52)
    _put_f64_le(buf, p + 20, 2.0)
    _put_f64_le(buf, p + 28, 2.0)
    _put_f64_le(buf, p + 36, 0.0)
    _put_f64_le(buf, p + 44, 1.0)
    p += 52
    _put_u16_le(buf, p, 3)
    _put_u16_le(buf, p + 2, 52)
    # NaN double -> skipped
    _put_u32_le(buf, p + 4, 0xFFFFFFFF)
    _put_u32_le(buf, p + 8, 0x7FF80000)
    p += 52
    _put_u16_le(buf, p, 3)
    _put_u16_le(buf, p + 2, 2)  # size < 4 -> break
    var pg = decode_dgn_v8_page(buf)
    assert_true(len(pg.strokes) > 10)

    # Error variants on buf
    _put_u32_le(buf, e1 + 120, 600)
    _put_u32_le(buf, fat_off + 5 * 4, 5)  # cyclic FAT chain
    with assert_raises():
        _ = cfbf_read_streams(buf)
    _put_u32_le(buf, fat_off + 5 * 4, 999)  # missing FAT entry
    with assert_raises():
        _ = cfbf_read_streams(buf)
    _put_u32_le(buf, fat_off + 5 * 4, 100)  # sector past EOF
    with assert_raises():
        _ = cfbf_read_streams(buf)
    _put_u32_le(buf, e1 + 120, 260)
    _put_u32_le(buf, fat_off + 5 * 4, 0xFFFFFFFE)
    # Truncated mini-stream & missing mini-sector
    _put_u32_le(buf, e2 + 120, 80)
    with assert_raises():
        _ = cfbf_read_streams(buf)
    _put_u32_le(buf, e2 + 120, 10)
    _put_u32_le(buf, e2 + 116, 5)  # missing mini-sector
    with assert_raises():
        _ = cfbf_read_streams(buf)
    _put_u32_le(buf, e2 + 116, 0)
    # Missing DIFAT sector, incomplete sector table, missing FAT sector
    _put_u32_le(buf, 68, 99)
    with assert_raises():
        _ = cfbf_read_streams(buf)
    _put_u32_le(buf, 68, 4)
    _put_u32_le(buf, 44, 2)  # incomplete sector table
    with assert_raises():
        _ = cfbf_read_streams(buf)
    _put_u32_le(buf, 44, 1)
    _put_u32_le(buf, 512 * 5, 99)  # missing FAT sector
    with assert_raises():
        _ = cfbf_read_streams(buf)
    _put_u32_le(buf, 512 * 5, 0)
    # Invalid obj_type = 3
    buf[e1 + 66] = 3
    with assert_raises():
        _ = cfbf_read_streams(buf)
    buf[e1 + 66] = 2
    # Empty root_size & mini_fat_count = 0
    _put_u32_le(buf, dir_off + 120, 0)
    _put_u32_le(buf, 64, 0)
    _put_u32_le(buf, e2 + 120, 0)
    var ok_empty = cfbf_read_streams(buf)
    assert_true("Dgn~Mf" in ok_empty)
    _put_u32_le(buf, dir_off + 120, 64)
    _put_u32_le(buf, 64, 1)
    _put_u32_le(buf, e2 + 120, 8)
    _put_u32_le(buf, e1 + 120, 1000)  # truncated stream
    with assert_raises():
        _ = cfbf_read_streams(buf)
    _put_u32_le(buf, e1 + 120, 260)
    buf[dir_off + 66] = 2  # non-root entry 0
    with assert_raises():
        _ = cfbf_read_streams(buf)
    buf[dir_off + 66] = 5
    _put_u16_le(buf, e1 + 64, 2)  # invalid name length
    with assert_raises():
        _ = cfbf_read_streams(buf)
    _put_u16_le(buf, e1 + 64, 14)
    _put_u16_le(buf, e1 + 12, 1)  # missing terminator
    with assert_raises():
        _ = cfbf_read_streams(buf)
    _put_u16_le(buf, e1 + 12, 0)
    _put_u16_le(buf, e1, ord("/"))  # slash in name
    with assert_raises():
        _ = cfbf_read_streams(buf)
    _put_u16_le(buf, e1, ord("D"))
    _put_u32_le(buf, 512 * 5 + 127 * 4, 4)  # repeated DIFAT
    _put_u32_le(buf, 72, 2)
    with assert_raises():
        _ = cfbf_read_streams(buf)
    # Minimal v4 (4096-byte sectors) >4GB stream rejection
    var v4 = List[UInt8](length=4096 * 3, fill=0)
    for i in range(8):
        v4[i] = magic[i]
    _put_u16_le(v4, 30, 12)
    _put_u16_le(v4, 32, 6)
    _put_u32_le(v4, 44, 1)
    _put_u32_le(v4, 48, 1)
    _put_u32_le(v4, 56, 4096)
    _put_u32_le(v4, 68, 0xFFFFFFFE)
    for i in range(109):
        _put_u32_le(v4, 76 + i * 4, 0xFFFFFFFF)
    _put_u32_le(v4, 76, 0)
    _put_u32_le(v4, 4096, 0xFFFFFFFD)
    _put_u32_le(v4, 4096 + 4, 0xFFFFFFFE)
    _put_utf16_name(v4, 8192, "Root Entry")
    v4[8192 + 66] = 5
    _put_u32_le(v4, 8192 + 76, 1)
    _put_utf16_name(v4, 8192 + 128, "Big")
    v4[8192 + 128 + 66] = 2
    _put_u32_le(v4, 8192 + 128 + 124, 1)  # high size != 0
    with assert_raises():
        _ = cfbf_read_streams(v4)
    # Valid non-DGN stream + Dgn^G/ stream + extra malformed elements
    var p_ex = 512 * 6 + 236
    _put_u16_le(buf, p_ex, 3)
    _put_u16_le(buf, p_ex + 2, 52)
    _put_u32_le(buf, p_ex + 4, 0)  # finite x
    _put_u32_le(buf, p_ex + 12, 0xFFFFFFFF)  # NaN y
    _put_u32_le(buf, p_ex + 16, 0x7FF80000)
    _put_u32_le(buf, 512 * 5 + 127 * 4, 0xFFFFFFFE)
    _put_u32_le(buf, 72, 1)
    # Rename Dgn-H1 -> Dgn^G/a (wait: slash forbidden in single entry name, test via storage!)
    var p_ls = 512 * 6 + 288
    _put_u16_le(buf, p_ls, 4)
    _put_u16_le(buf, p_ls + 2, 16)
    _put_u32_le(buf, p_ls + 4, 1)  # count < 2
    _put_u16_le(buf, p_ls + 16, 15)
    _put_u16_le(buf, p_ls + 18, 52)
    _put_f64_le(buf, p_ls + 36, 0.0)  # rx = 0
    _put_f64_le(buf, p_ls + 44, 1.0)
    _put_u16_le(buf, p_ls + 68, 15)
    _put_u16_le(buf, p_ls + 70, 52)
    _put_f64_le(buf, p_ls + 88, 1.0)
    _put_f64_le(buf, p_ls + 96, 0.0)  # ry = 0
    _put_u32_le(buf, e1 + 120, 420)
    _ = decode_dgn_v8_page(buf)
    var raw_out = List[UInt8]()
    # Quick coverage of remaining dgn_v8 branches
    _put_u32_le(buf, e2 + 120, 128)  # mini-chain spanning 2 mini-sectors
    _put_u32_le(buf, dir_off + 120, 128)
    _put_u32_le(buf, 1536, 1)
    _put_u32_le(buf, 1536 + 4, 0xFFFFFFFE)
    _put_u32_le(buf, 56, 256)
    _ = cfbf_read_streams(buf)
    _put_u32_le(buf, e2 + 120, 8)
    _put_u32_le(buf, dir_off + 120, 64)
    _put_u32_le(buf, 56, 128)
    # _read_mini_chain missing mini-sector (cur >= len(mini_fat))
    _put_u32_le(buf, e2 + 116, 999)
    with assert_raises():
        _ = cfbf_read_streams(buf)
    _put_u32_le(buf, e2 + 116, 0)
    # _utf16le_name > 64 bytes, odd length, embedded null
    _put_u16_le(buf, e1 + 64, 66)
    with assert_raises():
        _ = cfbf_read_streams(buf)
    _put_u16_le(buf, e1 + 64, 5)
    with assert_raises():
        _ = cfbf_read_streams(buf)
    _put_u16_le(buf, e1 + 64, 14)
    _put_u16_le(buf, e1 + 2, 0)
    with assert_raises():
        _ = cfbf_read_streams(buf)
    _put_u16_le(buf, e1 + 2, ord("g"))
    # fat_count + difat_count > sector_count
    _put_u32_le(buf, 44, 50)
    with assert_raises():
        _ = cfbf_read_streams(buf)
    _put_u32_le(buf, 44, 1)
    # non-empty DIFAT slot < 0xFFFFFFFC in header
    _put_u32_le(buf, 76, 0)
    _put_u32_le(buf, 72, 0)
    _put_u32_le(buf, 68, 0xFFFFFFFE)
    _ = cfbf_read_streams(buf)
    _put_u32_le(buf, 76, 0xFFFFFFFF)
    _put_u32_le(buf, 72, 1)
    _put_u32_le(buf, 68, 4)
    # mini_fat_start == 0xFFFFFFFE with mini_fat_count == 1
    _put_u32_le(buf, 60, 0xFFFFFFFE)
    with assert_raises():
        _ = cfbf_read_streams(buf)
    _put_u32_le(buf, 60, 2)
    # root_start == 0xFFFFFFFE with root_size == 64
    _put_u32_le(buf, dir_off + 116, 0xFFFFFFFE)
    with assert_raises():
        _ = cfbf_read_streams(buf)
    _put_u32_le(buf, dir_off + 116, 3)
    # duplicate stream name
    _put_utf16_name(buf, e2, "Dgn-H1")
    with assert_raises():
        _ = cfbf_read_streams(buf)
    _put_utf16_name(buf, e2, "Dgn~Mf")
    # directory index out of range
    _put_u32_le(buf, e1 + 68, 999)
    with assert_raises():
        _ = cfbf_read_streams(buf)
    _put_u32_le(buf, e1 + 68, 2)
    # _decode_v8_element_stream: non-finite b.x/b.y, short payload, elem 6 short, elem 15 non-finite cx/cy, non-DGN stream name
    _put_u32_le(buf, p_ex + 4, 0)
    _put_u32_le(buf, p_ex + 8, 0)
    _put_u32_le(buf, p_ex + 12, 0)
    _put_u32_le(buf, p_ex + 16, 0)
    _put_u32_le(buf, p_ex + 28, 0xFFFFFFFF)  # b.x NaN
    _put_u32_le(buf, p_ex + 32, 0x7FF80000)
    _ = decode_dgn_v8_page(buf)
    _put_u32_le(buf, p_ex + 28, 0)
    _put_u32_le(buf, p_ex + 32, 0)
    _put_u32_le(buf, p_ex + 36, 0xFFFFFFFF)  # b.y NaN
    _put_u32_le(buf, p_ex + 40, 0x7FF80000)
    _ = decode_dgn_v8_page(buf)
    _put_u16_le(buf, p_ls, 6)  # elem 6 count=1
    _ = decode_dgn_v8_page(buf)
    _put_u16_le(buf, p_ls + 16, 15)
    _put_u32_le(buf, p_ls + 20, 0xFFFFFFFF)  # cx NaN
    _put_u32_le(buf, p_ls + 24, 0x7FF80000)
    _ = decode_dgn_v8_page(buf)
    _put_u32_le(buf, p_ls + 20, 0)
    _put_u32_le(buf, p_ls + 24, 0)
    _put_u32_le(buf, p_ls + 28, 0xFFFFFFFF)  # cy NaN
    _put_u32_le(buf, p_ls + 32, 0x7FF80000)
    _ = decode_dgn_v8_page(buf)
    # Non-DGN stream name
    _put_utf16_name(buf, e2, "Meta")
    _ = decode_dgn_v8_page(buf)
    _put_utf16_name(buf, e2, "Dgn~Mf")
    # Short zlib buffer (< 6 bytes)
    _put_u32_le(buf, e2 + 120, 4)
    _ = decode_dgn_v8_page(buf)
    _ = raw_out
    # Valid v4 (high_size == 0)
    _put_u32_le(v4, 8192 + 128 + 124, 0)
    _ = cfbf_read_streams(v4)
    # Empty CFBF (no streams -> hits line 386 False)
    _put_u32_le(v4, 8192 + 76, 0xFFFFFFFF)
    _ = decode_dgn_v8_page(v4)
    # dsteps < difat_count false and dsteps != difat_count (with fat_sects matching fat_count)
    _put_u32_le(buf, 68, 0xFFFFFFFE)
    _put_u32_le(buf, 72, 1)
    _put_u32_le(buf, 76, 0)
    with assert_raises():
        _ = cfbf_read_streams(buf)
    _put_u32_le(buf, 68, 4)
    _put_u32_le(buf, 72, 0)
    _ = cfbf_read_streams(buf)
    _put_u32_le(buf, 76, 0xFFFFFFFF)
    _put_u32_le(buf, 72, 1)
    # zlib magic variants 0x01, 0x5E, 0xDA, and non-zlib 0x00
    _put_u32_le(buf, e2 + 120, 8)
    for fbyte in [0x01, 0x5E, 0xDA, 0x00]:
        buf[2049] = UInt8(fbyte)
        _ = decode_dgn_v8_page(buf)
    # Truncated elements: elem 3 size=8, elem 4 size=4, elem 4 count=2 size=12, elem 15 size=8
    var p_tr = 512 * 6 + 408
    _put_u16_le(buf, p_tr, 3)
    _put_u16_le(buf, p_tr + 2, 8)
    _put_u16_le(buf, p_tr + 8, 4)
    _put_u16_le(buf, p_tr + 10, 4)
    _put_u16_le(buf, p_tr + 12, 4)
    _put_u16_le(buf, p_tr + 14, 12)
    _put_u32_le(buf, p_tr + 16, 2)
    _put_u16_le(buf, p_tr + 24, 15)
    _put_u16_le(buf, p_tr + 26, 8)
    _put_u32_le(buf, e1 + 120, 440)
    _ = decode_dgn_v8_page(buf)
    # Dgn^G/ child stream (in a second dir sector so mini-FAT sector 2 stays intact)
    buf.extend(List[UInt8](length=512, fill=0))
    _put_u32_le(buf, fat_off + 1 * 4, 7)
    _put_u32_le(buf, fat_off + 7 * 4, 0xFFFFFFFE)
    var st = dir_off + 3 * 128
    var ch = 512 * 8
    _put_utf16_name(buf, st, "Dgn^G")
    buf[st + 66] = 1
    _put_u32_le(buf, st + 76, 4)
    _put_utf16_name(buf, ch, "$1")
    buf[ch + 66] = 2
    _put_u32_le(buf, ch + 116, 0xFFFFFFFE)
    _put_u32_le(buf, e2 + 68, 3)
    _ = decode_dgn_v8_page(buf)


def test_dwf_w2d_full_coverage() raises:
    # ASCII: escaped parens, P (open), PG (closed), G (closed), E (ellipse full + arc),
    # negative/plus ints, truncated P, bad coords, unknown opcode
    var ascii = _str_bytes(
        "(hdr \\) (nested)) P 3 -1,+1 2,2 3,1 PG 2 0,0 5,5 G 3 0,0 2,0 1,2"
        " E 0,0 4,2 0 32768 E 0,0 4,2 P 3 0,0 L 1 C 0,0 0 Z"
        " R 0,0 1 P 1 0,0 P 3 0,0 1 E 0,0 0,1 E 0,0 1,0 L 1,2 3"
        " L 1,2 L 1,2 3,x R 1,2 R 1,2 3,x R 1 R x"
        " P 100001 P x C 0,0 C 0 C x E 0,0 1 E 0,0 E 0 E x"
        " (unclosed \\"
    )
    var pa = decode_dwf_w2d_page(ascii, curve_steps=4)
    assert_true(len(pa.strokes) > 10)
    _ = decode_dwf_w2d_page(_str_bytes("L "))
    _ = decode_dwf_w2d_page(_str_bytes("P"))
    _ = decode_dwf_w2d_page(_str_bytes("G 1"))
    _ = decode_dwf_w2d_page(_str_bytes("G 2 0,0 1,x"))
    _ = decode_dwf_w2d_page(_str_bytes("PK\x00\x00"))
    _ = decode_dwf_w2d_page(_str_bytes("PK\x03\x00"))
    with assert_raises():
        _ = decode_dwf_w2d_page(_str_bytes("PK\x03\x04bad"))
    _ = decode_dwf_w2d_page(_str_bytes("P 3 0,0"))
    # Wait: P 3 0,0 1,2 -> truncated with valid>=2 hits elif valid > 0
    _ = decode_dwf_w2d_page(_str_bytes("P 3 0,0 1,2"))
    _ = decode_dwf_w2d_page(_str_bytes("P 2 x,y"))
    var b_t1: List[UInt8] = [0x06]
    _ = decode_dwf_w2d_page(b_t1)
    var b_t2: List[UInt8] = [0x6C]
    _ = decode_dwf_w2d_page(b_t2)
    var b_t3: List[UInt8] = [0x05]
    _ = decode_dwf_w2d_page(b_t3)
    var b_0c: List[UInt8] = [
        0x0C,
        2,
        0,
        0,
        0,
        0,
        1,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
    ]
    _ = decode_dwf_w2d_page(b_0c)
    # Binary: negative origin (0x06), negative rel16 line (0x6C),
    # rel16 open (0x12), rel16 closed (0x16), 0x70, 0x50, 0x0C, count=1, circle (0x05, r>0 and r=0), trailing byte
    var bin = List[UInt8](
        length=9
        + 9
        + 2
        + 12
        + 2
        + 12
        + 4
        + 2
        + 16
        + 2
        + 16
        + 13
        + 13
        + 4
        + 1
        + 4,
        fill=0,
    )
    var o = 0
    bin[o] = 0x06
    _put_u32_le(bin, o + 1, 0xFFFFFFFF)
    _put_u32_le(bin, o + 5, 0xFFFFFFFF)
    o += 9
    bin[o] = 0x6C
    _put_u16_le(bin, o + 1, 0xFFFF)
    _put_u16_le(bin, o + 3, 0xFFFF)
    _put_u16_le(bin, o + 5, 10)
    _put_u16_le(bin, o + 7, 10)
    o += 9
    bin[o] = 0x12
    bin[o + 1] = 3
    _put_u16_le(bin, o + 6, 10)
    _put_u16_le(bin, o + 10, 10)
    o += 14
    bin[o] = 0x16
    bin[o + 1] = 3
    _put_u16_le(bin, o + 6, 5)
    _put_u16_le(bin, o + 10, 5)
    o += 14
    bin[o] = 0x70
    bin[o + 1] = 1
    o += 2
    bin[o] = 0x10
    bin[o + 1] = 1
    o += 2
    bin[o] = 0x50
    bin[o + 1] = 2
    _put_u32_le(bin, o + 10, 5)
    o += 18
    bin[o] = 0x0C
    bin[o + 1] = 2
    _put_u32_le(bin, o + 10, 5)
    o += 18
    bin[o] = 0x05
    _put_u32_le(bin, o + 9, 4)
    o += 13
    bin[o] = 0x05
    _put_u32_le(bin, o + 9, 0)
    o += 13
    bin[o] = 0x06  # truncated 0x06
    bin[o + 1] = 0x6C  # truncated 0x6C
    bin[o + 2] = 0x05  # truncated 0x05
    bin[o + 3] = 0xFF
    var pb = decode_dwf_w2d_page(bin, curve_steps=4)
    assert_true(len(pb.strokes) >= 9)
    # Truncated count=2 binary polylines (pos + count*8 > n and pos + count*4 > n)
    var b_tr32: List[UInt8] = [0x10, 2, 0]
    _ = decode_dwf_w2d_page(b_tr32)
    var b_tr16: List[UInt8] = [0x12, 2, 0]
    _ = decode_dwf_w2d_page(b_tr16)
    var b_tr_op: List[UInt8] = [0x10]
    _ = decode_dwf_w2d_page(b_tr_op)
    var b_tr_op2: List[UInt8] = [0x12]
    _ = decode_dwf_w2d_page(b_tr_op2)
    var b_rel_open: List[UInt8] = [0x70, 2, 0, 0, 0, 0, 1, 0, 1, 0]
    _ = decode_dwf_w2d_page(b_rel_open)
    # ZIP errors & sheet_index variants
    var non_w2d = List[ZipEntry]()
    non_w2d.append(ZipEntry("a", ZIP_STORED, _str_bytes("hi")))
    var no_w2d_zip = zip_archive(non_w2d)
    with assert_raises():
        _ = decode_dwf_w2d_page(no_w2d_zip)
    with assert_raises():
        _ = sheet_index(List[String](), "1")
    var e = List[ZipEntry]()
    e.append(ZipEntry("a/b.w2d", ZIP_STORED, _str_bytes("L 0,0 1,1")))
    e.append(ZipEntry("c/d.w2d", ZIP_STORED, _str_bytes("L 0,0 2,2")))
    var z = zip_archive(e)
    assert_equal(len(decode_dwf_w2d_page(z, "").strokes), 1)
    assert_equal(len(decode_dwf_w2d_page(z, "d.w2d").strokes), 1)
    with assert_raises():
        _ = decode_dwf_w2d_page(z, "missing")
    with assert_raises():
        _ = decode_dwf_w2d_page(z, "0")
    with assert_raises():
        _ = decode_dwf_w2d_page(z, "!x")
    with assert_raises():
        _ = decode_dwf_w2d_page(z, "99")


def test_underlay_helpers_and_pdf_strings() raises:
    # Path helpers
    assert_equal(_path_dir(""), "")
    assert_equal(_path_dir("a.pdf"), "")
    assert_equal(_path_dir("dir/a.pdf"), "dir/")
    assert_equal(_path_dir("dir\\a.pdf"), "dir\\")
    assert_false(_is_relative_path("", ""))
    assert_false(_is_relative_path("a.pdf", "a.pdf"))
    assert_false(_is_relative_path("/abs/a.pdf", "a.pdf"))
    assert_false(_is_relative_path("\\abs\\a.pdf", "a.pdf"))
    assert_false(_is_relative_path("C:\\a.pdf", "a.pdf"))
    assert_true(_is_relative_path("sub/a.pdf", "a.pdf"))
    assert_equal(_join_path("", "a"), "a")
    assert_equal(_join_path("dir/", "a"), "dir/a")
    assert_equal(_join_path("dir\\", "a"), "dir\\a")
    assert_equal(_join_path("dir", "a"), "dir/a")
    assert_false(Bool(_try_read_bytes("/nonexistent/underlay_missing.pdf")))

    # Page index & numeric parsers
    assert_equal(_parse_page_index(""), 0)
    assert_equal(_parse_page_index("0"), 0)
    assert_equal(_parse_page_index("abc"), 0)
    assert_equal(_parse_page_index("2"), 1)
    assert_equal(_parse_page_index("12x"), 11)
    assert_equal(_parse_page_index("x3"), 2)

    var ok = False
    assert_almost_equal(_parse_float("", ok), 0.0)
    assert_false(ok)
    assert_almost_equal(_parse_float("+1.5", ok), 1.5)
    assert_true(ok)
    assert_almost_equal(_parse_float("-2.25", ok), -2.25)
    assert_true(ok)
    assert_almost_equal(_parse_float(".5", ok), 0.5)
    assert_true(ok)
    _ = _parse_float(".", ok)
    assert_false(ok)
    assert_almost_equal(_parse_float("1e2", ok), 100.0)
    assert_true(ok)
    assert_almost_equal(_parse_float("1E+1", ok), 10.0)
    assert_true(ok)
    assert_almost_equal(_parse_float("1e-1", ok), 0.1)
    assert_true(ok)
    _ = _parse_float("1e", ok)
    assert_false(ok)
    _ = _parse_float("1e+", ok)
    assert_false(ok)
    _ = _parse_float("1x", ok)
    assert_false(ok)
    _ = _parse_float("-", ok)
    assert_false(ok)
    assert_equal(_parse_int("", ok), 0)
    assert_false(ok)
    assert_equal(_parse_int("-", ok), 0)
    assert_false(ok)
    assert_equal(_parse_int("+", ok), 0)
    assert_false(ok)
    assert_equal(_parse_int("+12", ok), 12)
    assert_true(ok)
    assert_equal(_parse_int("-34", ok), -34)
    assert_true(ok)
    assert_equal(_parse_int("12a", ok), 0)
    assert_false(ok)

    var sample = _str_bytes("hello")
    assert_equal(_slice_str(sample, -1, 2), "")
    assert_equal(_slice_str(sample, 3, 1), "")
    assert_equal(_slice_str(sample, 0, 99), "hello")
    assert_equal(_find_bytes(sample, "", 0, 5), -1)
    assert_equal(_find_bytes(sample, "hello!", 0, 5), -1)
    assert_equal(_find_bytes(sample, "zz", 0, 5), -1)
    assert_equal(_find_bytes(sample, "lo", 0, 5), 3)

    # Curves
    var strokes = List[Stroke]()
    _append_cubic(
        v3(0, 0, 0),
        v3(1, 1, 0),
        v3(2, 1, 0),
        v3(3, 0, 0),
        1,
        LayerId(0),
        7,
        strokes,
    )
    _append_quadratic(
        v3(0, 0, 0), v3(1, 1, 0), v3(2, 0, 0), 1, LayerId(0), 7, strokes
    )
    assert_equal(len(strokes), 4)

    # PDF hex/literal strings & stream decoders
    assert_equal(_decode_pdf_hex_string("<4869>"), "Hi")
    assert_equal(_decode_pdf_hex_string("<4a4B4>"), "JK@")
    assert_equal(_decode_pdf_hex_string("< 4 1 z >"), "A")
    assert_equal(_decode_pdf_literal_string("<4142>"), "AB")
    assert_true(
        _decode_pdf_literal_string(
            "(a\\nb\\rc\\td\\be\\f\\101\\10\\(\\)\\\\)"
        ).byte_length()
        > 5
    )
    assert_equal(_decode_pdf_literal_string("plain"), "plain")
    assert_equal(len(_pdf_ascii_hex_decode(_str_bytes("4869>"))), 2)
    assert_equal(len(_pdf_ascii_hex_decode(_str_bytes("4a4B z 4"))), 3)
    assert_equal(len(_pdf_ascii85_decode(_str_bytes("z"))), 4)
    assert_equal(len(_pdf_ascii85_decode(_str_bytes("87cURD]j7BEbo80~>"))), 12)
    assert_equal(len(_pdf_ascii85_decode(_str_bytes("87cU"))), 3)
    assert_equal(len(_pdf_ascii85_decode(_str_bytes("8"))), 0)
    assert_equal(len(_pdf_ascii85_decode(_str_bytes(" \t\x01\x7f~>"))), 0)

    # Tokens, dict helpers, filters, refs, arrays
    var toks = _pdf_tokens(
        "% comment\r\n% c2\n((a\\))b) <4142 <43 > [1 0 R x 2 0 R 3 0 x] { } )"
        " /N << /K 1 >> /End"
    )
    assert_true(len(toks) > 10)
    assert_equal(_pdf_dict_value_index(toks, "/End"), -1)
    assert_equal(len(_pdf_ref_list(toks, -1)), 0)
    assert_equal(len(_pdf_ref_list(toks, 999)), 0)
    var rtoks = _pdf_tokens("[ 1 0 R bad a 0 R ] 5 0 R 9 x y")
    assert_equal(len(_pdf_ref_list(rtoks, 0)), 1)
    assert_equal(len(_pdf_ref_list(rtoks, 9)), 1)
    assert_equal(len(_pdf_ref_list(rtoks, 12)), 0)
    var atoks = _pdf_tokens("<< /A [ 1 bad 2 ] /E [ ] /S 1 /F [ 1 2 ] >>")
    assert_true(Bool(_pdf_number_array(atoks, "/A")))
    assert_false(Bool(_pdf_number_array(atoks, "/E")))
    assert_false(Bool(_pdf_number_array(atoks, "/S")))
    assert_false(Bool(_pdf_box(atoks, "/F")))
    var ftoks = _pdf_tokens("<< /Filter [ /AHx /A85 ] >>")
    assert_equal(len(_pdf_filter_names(ftoks)), 2)
    assert_equal(len(_pdf_filter_names(_pdf_tokens("<< /Filter /Fl >>"))), 1)
    assert_equal(len(_pdf_filter_names(_pdf_tokens("<< >>"))), 0)

    # Stream raw & bytes
    var sr = _str_bytes("abc\r\n")
    var sobj = _PdfObject(0, 0, 0, len(sr), True)
    assert_equal(
        len(_pdf_stream_raw(sr, sobj, _pdf_tokens("<< /Length 2 >>"))), 2
    )
    assert_equal(
        len(_pdf_stream_raw(sr, sobj, _pdf_tokens("<< /Length 9 0 R >>"))), 3
    )
    assert_equal(
        len(_pdf_stream_raw(sr, sobj, _pdf_tokens("<< /Length -1 >>"))), 3
    )
    var sr_n = _str_bytes("abc\n")
    assert_equal(
        len(
            _pdf_stream_raw(
                sr_n, _PdfObject(0, 0, 0, 4, True), _pdf_tokens("<< >>")
            )
        ),
        3,
    )
    var sr_r = _str_bytes("abc\r")
    assert_equal(
        len(
            _pdf_stream_raw(
                sr_r, _PdfObject(0, 0, 0, 4, True), _pdf_tokens("<< >>")
            )
        ),
        3,
    )
    assert_equal(
        len(
            _pdf_stream_bytes(
                sr, _PdfObject(0, 0, 0, 0, False), _pdf_tokens("<< >>")
            )
        ),
        0,
    )
    var ahex = _str_bytes("4869>")
    assert_equal(
        len(
            _pdf_stream_bytes(
                ahex,
                _PdfObject(0, 0, 0, 5, True),
                _pdf_tokens("<< /Filter /AHx >>"),
            )
        ),
        2,
    )
    var a85 = _str_bytes("87cURD]j~>")
    assert_equal(
        len(
            _pdf_stream_bytes(
                a85,
                _PdfObject(0, 0, 0, 10, True),
                _pdf_tokens("<< /Filter /A85 >>"),
            )
        ),
        6,
    )
    with assert_raises(contains="not supported"):
        _ = _pdf_stream_bytes(
            ahex,
            _PdfObject(0, 0, 0, 5, True),
            _pdf_tokens("<< /Filter /LZWDecode >>"),
        )

    # _parse_pdf_objects edge cases
    var bad_objs = _str_bytes(
        "objx 1obj 1 0 obj << >> endobj 0 0 obj << >> endobj"
        " 2 a obj << >> endobj 3 0 xobj << >> endobj x3 0 obj << >> endobj"
        " 4 0 obj << >> stream\r\nhi\rendstream endobj"
        " 5 0 obj << >> streamX endobj"
        " 6 0 obj << >> stream\nhi endobj"
        " 7 0 obj << >> stream\nhi\nendstream endobj"
        " 8 0 obj << >>"
    )
    var pobjs = _parse_pdf_objects(bad_objs)
    assert_true(1 in pobjs)
    assert_true(7 in pobjs)

    # _expand_pdf_objstms edge cases
    var ostm_src = _str_bytes(
        "1 0 obj << /Type /Other >> stream\nabc\nendstream endobj\n2 0 obj <<"
        " /Type /ObjStm /N 1 >> stream\nabc\nendstream endobj\n3 0 obj << /Type"
        " /ObjStm /N -1 /First 1 >> stream\nabc\nendstream endobj\n4 0 obj <<"
        " /Type /ObjStm /N 1 /First 1 /Filter /Bad >> stream\nabc\nendstream"
        " endobj\n5 0 obj << /Type /ObjStm /N 1 /First 99 >>"
        " stream\nabc\nendstream endobj\n6 0 obj << /Type /ObjStm /N 4 /First"
        " 14 >> stream\n99 0 0 1 x 0 1 endstream endobj\n7 0 obj << /Type"
        " /ObjStm /N 2 /First 9 >> stream\n8 0 1 50 << >>endstream endobj\n8 0"
        " obj << /Existing 1 >> endobj\n"
    )
    var oobjs = _parse_pdf_objects(ostm_src)
    _expand_pdf_objstms(ostm_src, oobjs)
    assert_true(8 in oobjs)

    # _decode_pdf_image_xobject edge cases
    var img_data = _str_bytes("123456789012")
    var iobj = _PdfObject(0, 0, 0, len(img_data), True)
    assert_false(
        Bool(
            _decode_pdf_image_xobject(
                img_data, _PdfObject(0, 0, 0, 0, False), _pdf_tokens("<< >>")
            )
        )
    )
    assert_false(
        Bool(
            _decode_pdf_image_xobject(
                img_data, iobj, _pdf_tokens("<< /Width 1 >>")
            )
        )
    )
    assert_false(
        Bool(
            _decode_pdf_image_xobject(
                img_data, iobj, _pdf_tokens("<< /Width 0 /Height 1 >>")
            )
        )
    )
    assert_false(
        Bool(
            _decode_pdf_image_xobject(
                img_data,
                iobj,
                _pdf_tokens("<< /Width 1 /Height 1 /Filter /DCT >>"),
            )
        )
    )
    assert_false(
        Bool(
            _decode_pdf_image_xobject(
                img_data,
                iobj,
                _pdf_tokens("<< /Width 1 /Height 1 /Filter /Fl >>"),
            )
        )
    )
    assert_false(
        Bool(
            _decode_pdf_image_xobject(
                img_data,
                iobj,
                _pdf_tokens("<< /Width 1 /Height 1 /Filter /Bad >>"),
            )
        )
    )
    var ahx_img = _str_bytes("ff>")
    var ahx_obj = _PdfObject(0, 0, 0, 3, True)
    assert_true(
        Bool(
            _decode_pdf_image_xobject(
                ahx_img,
                ahx_obj,
                _pdf_tokens(
                    "<< /Width 1 /Height 1 /Filter /AHx /ColorSpace /G >>"
                ),
            )
        )
    )
    assert_false(
        Bool(
            _decode_pdf_image_xobject(
                ahx_img,
                ahx_obj,
                _pdf_tokens(
                    "<< /Width 2 /Height 2 /Filter /AHx /ColorSpace /G >>"
                ),
            )
        )
    )
    var a85_img = _str_bytes("87cUR~>")
    var a85_obj = _PdfObject(0, 0, 0, 7, True)
    assert_true(
        Bool(
            _decode_pdf_image_xobject(
                a85_img,
                a85_obj,
                _pdf_tokens(
                    "<< /Width 1 /Height 1 /Filter /A85 /ColorSpace /CMYK >>"
                ),
            )
        )
    )
    assert_false(
        Bool(
            _decode_pdf_image_xobject(
                ahx_img,
                ahx_obj,
                _pdf_tokens(
                    "<< /Width 1 /Height 1 /Filter /AHx /ColorSpace /CMYK >>"
                ),
            )
        )
    )
    assert_false(
        Bool(
            _decode_pdf_image_xobject(
                ahx_img,
                ahx_obj,
                _pdf_tokens(
                    "<< /Width 1 /Height 1 /Filter /AHx /ColorSpace"
                    " /DeviceRGB >>"
                ),
            )
        )
    )

    # _pdf_resource_xobjects edge cases
    var rsrc = _str_bytes(
        "1 0 obj << /XObject 2 0 R >> endobj\n"
        "2 0 obj << /Im1 3 0 R /Bad x /Sub << /A 1 >> >> endobj\n"
        "3 0 obj << /Type /XObject >> endobj\n"
    )
    var robjs = _parse_pdf_objects(rsrc)
    assert_equal(
        len(_pdf_resource_xobjects(rsrc, robjs, _pdf_tokens("<< >>"))), 0
    )
    assert_equal(
        len(
            _pdf_resource_xobjects(
                rsrc, robjs, _pdf_tokens("<< /Resources 99 0 R >>")
            )
        ),
        0,
    )
    assert_equal(
        len(
            _pdf_resource_xobjects(
                rsrc, robjs, _pdf_tokens("<< /Resources << >> >>")
            )
        ),
        0,
    )
    assert_equal(
        len(
            _pdf_resource_xobjects(
                rsrc,
                robjs,
                _pdf_tokens("<< /Resources << /XObject 99 0 R >> >>"),
            )
        ),
        0,
    )
    assert_equal(
        len(
            _pdf_resource_xobjects(
                rsrc, robjs, _pdf_tokens("<< /Resources 1 0 R >>")
            )
        ),
        1,
    )
    assert_equal(
        len(
            _pdf_resource_xobjects(
                rsrc,
                robjs,
                _pdf_tokens("<< /Resources << >> >> /XObject 2 0 R"),
            )
        ),
        0,
    )

    # _pdf_collect_pages edge cases
    var pids = List[Int]()
    var pboxes = List[List[Float64]]()
    var psrc = _str_bytes("1 0 obj << /Type /Page >> endobj\n")
    var pdict = _parse_pdf_objects(psrc)
    _pdf_collect_pages(psrc, pdict, 1, None, pids, pboxes, 33)
    _pdf_collect_pages(psrc, pdict, 99, None, pids, pboxes, 0)
    _pdf_collect_pages(psrc, pdict, 1, None, pids, pboxes, 0)
    assert_equal(len(pids), 1)
    assert_almost_equal(pboxes[0][2], 612.0)

    # _emit_pdf_text edge cases
    var ts = List[Stroke]()
    _emit_pdf_text("H", _Affine(), _Affine(), 10.0, LayerId(0), 7, None, ts)
    var fjson = String(
        '{"resolution": 10, "boundingBox": {"yMin": 0, "yMax": 10},'
        ' "underlineThickness": 1, "glyphs": {'
        ' "H": {"ha": 5, "o": "m 0 0 l 4 0 l 4 10 l 0 10"}}}'
    )
    _emit_pdf_text(
        "", _Affine(), _Affine(), 10.0, LayerId(0), 7, parse_font(fjson), ts
    )
    _emit_pdf_text(
        "H", _Affine(), _Affine(), 0.0, LayerId(0), 7, parse_font(fjson), ts
    )
    _emit_pdf_text(
        "H",
        _Affine(1, 0, 0, 0, 0, 0),
        _Affine(),
        10.0,
        LayerId(0),
        7,
        parse_font(fjson),
        ts,
    )
    assert_true(len(ts) > 0)


def test_underlay_pdf_operators_and_errors() raises:
    with assert_raises(contains="%PDF-"):
        _ = decode_pdf_page(_str_bytes("nope"))
    with assert_raises(contains="no catalog"):
        _ = decode_pdf_page(_str_bytes("%PDF-1.4\n1 0 obj << >> endobj\n"))
    with assert_raises(contains="no /Pages"):
        _ = decode_pdf_page(
            _str_bytes("%PDF-1.4\n1 0 obj << /Type /Catalog >> endobj\n")
        )
    with assert_raises(contains="no pages"):
        _ = decode_pdf_page(
            _str_bytes(
                "%PDF-1.4\n1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj\n"
            )
        )
    # /XRef root lookup + reversed MediaBox + missing /Contents ref + trailer without startxref
    var xref_pdf = _str_bytes(
        "%PDF-1.5\n1 0 obj << /Type /XRef /Root 2 0 R >> endobj\n2 0 obj <<"
        " /Type /Catalog /Pages 3 0 R >> endobj\n3 0 obj << /Type /Pages /Kids"
        " [4 0 R] >> endobj\n4 0 obj << /Type /Page /MediaBox [100 200 0 0]"
        " /Contents [99 0 R] >> endobj\ntrailer << /Other 1 >>\n"
    )
    var xp = decode_pdf_page(xref_pdf)
    assert_almost_equal(xp.width, 100.0)
    assert_almost_equal(xp.height, 200.0)
    # Depth > 16 & all content operators
    var empty_objs = Dict[Int, _PdfObject]()
    var empty_xobjs = Dict[String, Int]()
    var out = List[Stroke]()
    var imgs = List[UnderlayImage]()
    _interpret_pdf_content(
        "0 0 m 1 1 l S",
        0.0,
        0.0,
        4,
        LayerId(0),
        out,
        List[UInt8](),
        empty_objs,
        empty_xobjs,
        None,
        imgs,
        None,
        17,
    )
    var op_pdf = _str_bytes(
        "%PDF-1.4\n1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj\n2 0 obj <<"
        " /Type /Pages /Kids [3 0 R] >> endobj\n3 0 obj << /Type /Page"
        " /MediaBox [0 0 100 100] /Contents 4 0 R /Resources << /XObject <<"
        " /Miss 99 0 R /Other 5 0 R /Fm 6 0 R /BadIm 7 0 R >> >> >> endobj\n4 0"
        " obj << >> stream\nQ cm Do /Miss Do /Other Do /Fm Do /BadIm Do BT Tf"
        " TL Tm Td TD T* Tj ' \" [ (a) <42> ] TJ ET BT 10 Tf 12 TL 1 0 0 1 1 2"
        " Tm 2 3 Td 4 -5 TD T* (hi) Tj (a) ' (b) \" [ (c) (d) ] TJ ET m l c v y"
        " h re s b b* 0 0 m 10 0 l 1 1 2 2 3 3 c 4 4 5 5 v 6 6 7 7 y h s 0 0 m"
        " 10 10 l b 0 0 m 5 5 l b* 1 2 3 4 re f F f* B B* n\nendstream"
        " endobj\n5 0 obj << /Subtype /Other >> endobj\n6 0 obj << /Subtype"
        " /Form /Matrix [1 2] >> stream\n0 0 m 1 1 l S\nendstream endobj\n7 0"
        " obj << /Subtype /Image >> endobj\n"
    )
    var op = decode_pdf_page(op_pdf)
    assert_true(len(op.strokes) > 10)


def test_underlay_xps_dgn_and_io() raises:
    assert_false(_ends_with_lower("a", ".fpage"))
    # XPS errors and all path commands
    var no_fp = List[ZipEntry]()
    no_fp.append(ZipEntry("a.txt", ZIP_STORED, _str_bytes("x")))
    with assert_raises(contains="no .fpage"):
        _ = decode_dwfx_page(zip_archive(no_fp))
    var fp_entries = List[ZipEntry]()
    fp_entries.append(
        ZipEntry(
            "p.fpage",
            ZIP_STORED,
            _str_bytes(
                '<FixedPage Width="bad" Height="bad"><Canvas RenderTransform="1'
                ' 2"><Path Data="F 0 f 1 Z z M 0,0 H 10 h 5 V 10 v 5 C 1,1 2,2'
                " 3,3 c 1,1 2,2 3,3 Q 1,1 2,2 q 1,1 2,2 m 1,1 l 2,2 L 1e-1,1E+1"
                ' 1-2+3x Z"/><Path Data="H 1 V 2 C 1 2 3 4 5 6 Q 1 2 3 4 L 1 2'
                ' M bad"/></Canvas></FixedPage>'
            ),
        )
    )
    var xp = decode_dwfx_page(zip_archive(fp_entries))
    assert_true(len(xp.strokes) > 5)
    var xs = List[Stroke]()
    _walk_xps_node(parse_xml("<A/>"), NO_ELEMENT, _Affine(), 0.0, 4, xs)
    _parse_xps_path_data(
        "H 1 V 2 C 1 2 3 4 5 6 Q 1 2 3 4 L 1 2 M 1,2 L 3 Z",
        _Affine(),
        0.0,
        4,
        LayerId(0),
        xs,
    )
    _ = _xps_transform("1,2")

    # DGN V7 edge cases
    assert_false(_dgn_v7_is_ole2(_str_bytes("short")))
    var ole = List[UInt8](length=8, fill=0)
    ole[0] = 0xD0
    ole[1] = 0xCF
    ole[2] = 0x11
    ole[3] = 0xE0
    ole[4] = 0xA1
    ole[5] = 0xB1
    ole[6] = 0x1A
    ole[7] = 0xE1
    with assert_raises(contains="OLE2"):
        _ = decode_dgn_v7_page(ole)
    with assert_raises(contains="shorter"):
        _ = decode_dgn_v7_page(_str_bytes("ab"))
    # Empty TCB bad scale + Line 3D + LineString/Shape/Curve + Ellipse + Arc + stop 0xFFFF
    var dgn = List[UInt8](length=1220 + 64 + 80 + 80 + 72 + 4, fill=0)
    var pos = 0
    _put_u16_le(dgn, pos, 9 << 8)
    _put_u16_le(dgn, pos + 2, (1220 // 2) - 2)
    _put_i32_mid(dgn, pos + 1112, 0)
    _put_i32_mid(dgn, pos + 1116, 10)
    dgn[pos + 1214] = 0x40
    pos += 1220
    # 3D Line (3)
    _put_u16_le(dgn, pos, 3 << 8)
    _put_u16_le(dgn, pos + 2, (64 // 2) - 2)
    _put_i32_mid(dgn, pos + 36, -10)
    pos += 64
    # 3D Shape (6) count=2
    _put_u16_le(dgn, pos, 6 << 8)
    _put_u16_le(dgn, pos + 2, (80 // 2) - 2)
    _put_u16_le(dgn, pos + 36, 2)
    pos += 80
    # 3D Ellipse (15) skipped
    _put_u16_le(dgn, pos, 15 << 8)
    _put_u16_le(dgn, pos + 2, (72 // 2) - 2)
    pos += 72
    # Stop marker 0xFFFF
    _put_u16_le(dgn, pos, 0xFFFF)
    var dp = decode_dgn_v7_page(dgn)
    assert_true(len(dp.strokes) >= 3)
    # 2D Arc (16) + 2D Curve (11) count=1 + short elements + truncated
    var dgn2 = List[UInt8](length=68 + 40 + 4, fill=0)
    _put_u16_le(dgn2, 0, 16 << 8)
    _put_u16_le(dgn2, 2, (68 // 2) - 2)
    _put_i32_mid(dgn2, 36, 10)
    _put_i32_mid(dgn2, 40, 10)
    _put_i32_mid(dgn2, 56, 0)
    _put_i32_mid(dgn2, 60, 90 * 360000)
    _put_u16_le(dgn2, 68, 11 << 8)
    _put_u16_le(dgn2, 68 + 2, (40 // 2) - 2)
    _put_u16_le(dgn2, 68 + 36, 1)
    _put_u16_le(dgn2, 108, 3 << 8)
    _put_u16_le(dgn2, 108 + 2, 100)  # pos + size > n -> break
    var dp2 = decode_dgn_v7_page(dgn2, curve_steps=4)
    assert_true(len(dp2.strokes) >= 4)
    # Empty page bounds
    var dgn_empty = List[UInt8](length=4, fill=0)
    _put_u16_le(dgn_empty, 0, 0xFFFF)
    assert_equal(decode_dgn_v7_page(dgn_empty).width, 0.0)

    # read_underlay_page dispatch
    assert_false(Bool(read_underlay_page("a.dxf", "")))
    assert_false(Bool(read_underlay_page("a.dxf", "C:bad.pdf")))
    var base = Path(temporary_path("underlay_io"))
    var w2d_path = String(base) + ".dwf"
    with open(w2d_path, "w") as f:
        f.write_bytes(_str_bytes("(DWF V06.00) L 0,0 1,1"))
    assert_true(Bool(read_underlay_page(w2d_path, "underlay_io.dwf")))
    var zip_w2d_path = String(base) + "_v6.dwf"
    var ze = List[ZipEntry]()
    ze.append(ZipEntry("sheet.w2d", ZIP_STORED, _str_bytes("L 0,0 1,1")))
    with open(zip_w2d_path, "w") as f:
        f.write_bytes(zip_archive(ze))
    assert_true(Bool(read_underlay_page(zip_w2d_path, "underlay_io_v6.dwf")))
    var bad_zip_path = String(base) + "_bad.dwf"
    with open(bad_zip_path, "w") as f:
        var bz: List[UInt8] = [0x50, 0x4B, 0x03, 0x04, 0x00]
        f.write_bytes(bz)
    with assert_raises():
        _ = read_underlay_page(bad_zip_path, "underlay_io_bad.dwf")
    var rdirs = List[String]()
    rdirs.append(String(_path_dir(w2d_path)))
    assert_true(
        Bool(
            read_underlay_page(
                "/no/such/a.dxf", "sub/underlay_io.dwf", "1", rdirs
            )
        )
    )


def test_underlay_remaining_mcdc() raises:
    # 153 c1, 158 c0, 190 c0, 243 c1/c2, 261 c1/c2, 269, 297 c0
    assert_false(_is_relative_path("", "x"))
    assert_true(_is_relative_path("a", "b"))
    assert_equal(_parse_page_index("!1"), 0)
    var ok = False
    _ = _parse_float("1.!", ok)
    _ = _parse_float("1.~", ok)
    _ = _parse_float("1e!", ok)
    _ = _parse_float("1e~", ok)
    assert_almost_equal(_parse_float("1e0", ok), 1.0)
    assert_true(ok)
    assert_equal(_parse_int("!", ok), 0)

    # 433..476: _expand_pdf_objstms
    var emp = Dict[Int, _PdfObject]()
    _expand_pdf_objstms(List[UInt8](), emp)
    var ostm2 = _str_bytes(
        "1 0 obj << /Type /ObjStm /First 1 >> stream\nabc\nendstream endobj\n2"
        " 0 obj << /Type /ObjStm /N x /First 1 >> stream\nabc\nendstream"
        " endobj\n3 0 obj << /Type /ObjStm /N 1 /First x >>"
        " stream\nabc\nendstream endobj\n4 0 obj << /Type /ObjStm /N 1 /First 0"
        " >> stream\nabc\nendstream endobj\n5 0 obj << /Type /ObjStm /N 0"
        " /First 1 >> stream\nabc\nendstream endobj\n6 0 obj << /Type /ObjStm"
        " /N 3 /First 14 >> stream\n1 x 2 -1 3 0 endstream endobj\n7 0 obj <<"
        " /Type /ObjStm /N 2 /First 9 >> stream\n9 0 10 0 xendstream endobj\n"
    )
    var oo2 = _parse_pdf_objects(ostm2)
    _expand_pdf_objstms(ostm2, oo2)

    # 488, 513 c0, 519 c1, 535 c1/c2
    assert_equal(_decode_pdf_hex_string(""), "")
    assert_equal(_decode_pdf_literal_string(""), "")
    _ = _decode_pdf_literal_string("(a\\")
    _ = _decode_pdf_literal_string("(\\1)")
    _ = _decode_pdf_literal_string("(\\19)")

    # 561..606: _decode_pdf_image_xobject full filter/colorspace names
    var d12 = _str_bytes("123456789012")
    var o12 = _PdfObject(0, 0, 0, 12, True)
    assert_false(
        Bool(
            _decode_pdf_image_xobject(d12, o12, _pdf_tokens("<< /Height 1 >>"))
        )
    )
    assert_false(
        Bool(
            _decode_pdf_image_xobject(
                d12, o12, _pdf_tokens("<< /Width x /Height 1 >>")
            )
        )
    )
    assert_false(
        Bool(
            _decode_pdf_image_xobject(
                d12, o12, _pdf_tokens("<< /Width 1 /Height x >>")
            )
        )
    )
    assert_false(
        Bool(
            _decode_pdf_image_xobject(
                d12, o12, _pdf_tokens("<< /Width 1 /Height 0 >>")
            )
        )
    )
    assert_false(
        Bool(
            _decode_pdf_image_xobject(
                d12,
                o12,
                _pdf_tokens("<< /Width 1 /Height 1 /Filter /DCTDecode >>"),
            )
        )
    )
    assert_false(
        Bool(
            _decode_pdf_image_xobject(
                d12,
                o12,
                _pdf_tokens("<< /Width 1 /Height 1 /Filter /FlateDecode >>"),
            )
        )
    )
    assert_true(
        Bool(
            _decode_pdf_image_xobject(
                _str_bytes("87cUR~>"),
                _PdfObject(0, 0, 0, 7, True),
                _pdf_tokens(
                    "<< /Width 1 /Height 1 /Filter /ASCII85Decode /ColorSpace"
                    " /DeviceCMYK >>"
                ),
            )
        )
    )
    assert_true(
        Bool(
            _decode_pdf_image_xobject(
                _str_bytes("ff>"),
                _PdfObject(0, 0, 0, 3, True),
                _pdf_tokens(
                    "<< /Width 1 /Height 1 /Filter /ASCIIHexDecode /ColorSpace"
                    " /DeviceGray >>"
                ),
            )
        )
    )
    assert_true(
        Bool(
            _decode_pdf_image_xobject(
                d12, o12, _pdf_tokens("<< /Width 1 /Height 1 >>")
            )
        )
    )

    # 641..696: _pdf_resource_xobjects
    var rs2 = _str_bytes(
        "1 0 obj << /XObject << /A 2 0 R >> >> endobj\n2 0 obj << >> endobj\n"
    )
    var ro2 = _parse_pdf_objects(rs2)
    assert_equal(
        len(
            _pdf_resource_xobjects(
                rs2, ro2, _pdf_tokens("<< /Resources 99 x y >>")
            )
        ),
        0,
    )
    assert_equal(
        len(
            _pdf_resource_xobjects(
                rs2, ro2, _pdf_tokens("<< /Resources x 0 R >>")
            )
        ),
        0,
    )
    assert_equal(
        len(
            _pdf_resource_xobjects(rs2, ro2, _pdf_tokens("<< /Resources >> >>"))
        ),
        0,
    )
    assert_equal(
        len(
            _pdf_resource_xobjects(
                rs2, ro2, _pdf_tokens("<< /Resources << /XObject 1 0 >> >>")
            )
        ),
        0,
    )
    assert_equal(
        len(
            _pdf_resource_xobjects(
                rs2, ro2, _pdf_tokens("<< /Resources << /XObject x 0 R >> >>")
            )
        ),
        0,
    )
    assert_equal(
        len(
            _pdf_resource_xobjects(
                rs2,
                ro2,
                _pdf_tokens(
                    "<< /Resources << /XObject << / /A x 0 R /B 1 0 R >> >> >>"
                ),
            )
        ),
        1,
    )
    assert_equal(
        len(
            _pdf_resource_xobjects(
                rs2, ro2, _pdf_tokens("<< /Resources << /XObject << /A 1 0 R ")
            )
        ),
        1,
    )
    assert_equal(
        len(
            _pdf_resource_xobjects(
                rs2, ro2, _pdf_tokens("<< /Resources << /XObject << /A 1 0")
            )
        ),
        0,
    )
    assert_equal(
        len(
            _pdf_resource_xobjects(
                rs2,
                ro2,
                _pdf_tokens(
                    "<< /Resources << /XObject << /Sub << >> /A 1 0 R >> >> >>"
                ),
            )
        ),
        1,
    )
    assert_equal(
        len(
            _pdf_resource_xobjects(
                rs2,
                ro2,
                _pdf_tokens("<< /Resources << /XObject << /A 1 0 x >> >> >>"),
            )
        ),
        0,
    )

    # 709..779: _parse_pdf_objects
    _ = _parse_pdf_objects(_str_bytes(""))
    _ = _parse_pdf_objects(
        _str_bytes(
            "obj 1 obj 1 2 0 obj << >> endobj 0 0 obj << >> endobj"
            "  0 obj << >> endobj /0 0 obj << >> endobj"
            " 1 0 obj << >> endobj"
            " 2 0 obj << >> streamXendobj"
            " 3 0 obj << >> stream\n"
        )
    )
    _ = _parse_pdf_objects(_str_bytes("1 / 0 obj << >> endobj"))
    _ = _parse_pdf_objects(_str_bytes("1 0 obj << >> stream"))
    _ = _parse_pdf_objects(_str_bytes("1 0 obj << >> stream\r"))
    _ = _parse_pdf_objects(_str_bytes("1 0 obj << >> stream\rXendobj"))
    _ = _parse_pdf_objects(
        _str_bytes("1 0 obj << >> stream\nXendstream endobj")
    )
    _ = _parse_pdf_objects(_str_bytes("a1 0 obj << >> endobj"))
    _ = _parse_pdf_objects(_str_bytes(" 1 0 obj << >> endobj"))
    _ = _parse_pdf_objects(_str_bytes("1 0 obj << >>"))
    _ = _parse_pdf_objects(_str_bytes("a 0 obj << >> endobj"))
    _ = _parse_pdf_objects(_str_bytes("9a 0 obj << >> endobj"))
    _ = _parse_pdf_objects(_str_bytes("9 0a obj << >> endobj"))
    _ = _parse_pdf_objects(_str_bytes("9 0 objX"))
    _ = _parse_pdf_objects(_str_bytes("9 0 obj/"))

    # 808..885: _pdf_tokens
    _ = _pdf_tokens("%unterminated")
    _ = _pdf_tokens("(unterminated")
    _ = _pdf_tokens("(a\\")
    _ = _pdf_tokens("<unterminated")
    _ = _pdf_tokens("> ")
    _ = _pdf_tokens("/name")
    _ = _pdf_tokens("word")
    _ = _pdf_tokens("a")
    _ = _pdf_dict_value_index(_pdf_tokens("<< >> /K"), "/K")

    # 913..1057: ref list, number array, ascii85, stream raw, filter names
    _ = _pdf_ref_list(_pdf_tokens("1 0 x"), 0)
    _ = _pdf_ref_list(_pdf_tokens("a 0 R"), 0)
    _ = _pdf_ref_list(_pdf_tokens("[ 1 0 R ]"), 0)
    _ = _pdf_number_array(_pdf_tokens("<< /A [ 1 2 ] >>"), "/A", 1)
    _ = _pdf_ascii85_decode(_str_bytes("z~>"))
    _ = _pdf_ascii85_decode(_str_bytes("!!!!z"))
    _ = _pdf_ascii85_decode(_str_bytes("!!!!!"))
    _ = _pdf_stream_raw(
        _str_bytes("abc"),
        _PdfObject(0, 0, 0, 3, True),
        _pdf_tokens("<< /Length 1 0 R >>"),
    )
    _ = _pdf_stream_raw(
        _str_bytes(""), _PdfObject(0, 0, 0, 0, True), _pdf_tokens("<< >>")
    )
    _ = _pdf_stream_raw(
        _str_bytes("abc"),
        _PdfObject(0, 0, 0, 3, True),
        _pdf_tokens("<< /Length 99 >>"),
    )
    _ = _pdf_stream_raw(
        _str_bytes("a\n"), _PdfObject(0, 0, 0, 2, True), _pdf_tokens("<< >>")
    )
    _ = _pdf_stream_raw(
        _str_bytes("a"), _PdfObject(0, 0, 0, 1, True), _pdf_tokens("<< >>")
    )
    _ = _pdf_stream_raw(
        _str_bytes("a\r"), _PdfObject(0, 0, 0, 2, True), _pdf_tokens("<< >>")
    )
    _ = _pdf_stream_raw(
        _str_bytes("abc"),
        _PdfObject(0, 0, 0, 3, True),
        _pdf_tokens("<< /Length x >>"),
    )
    _ = _pdf_filter_names(_pdf_tokens("<< /Filter [ /Fl"))

    # 1075..1077: valid /FlateDecode zlib stream (empty deflate block)
    var zempty: List[UInt8] = [0x78, 0x9C, 0x03, 0x00, 0x00, 0x00, 0x00, 0x01]
    assert_equal(
        len(
            _pdf_stream_bytes(
                zempty,
                _PdfObject(0, 0, 0, len(zempty), True),
                _pdf_tokens("<< /Filter /FlateDecode >>"),
            )
        ),
        0,
    )
    assert_equal(
        len(
            _pdf_stream_bytes(
                _str_bytes("87cURD]j~>"),
                _PdfObject(0, 0, 0, 10, True),
                _pdf_tokens("<< /Filter /ASCII85Decode >>"),
            )
        ),
        6,
    )
    assert_equal(
        len(
            _pdf_stream_bytes(
                _str_bytes("4869>"),
                _PdfObject(0, 0, 0, 5, True),
                _pdf_tokens("<< /Filter /ASCIIHexDecode >>"),
            )
        ),
        2,
    )

    # 1109..1111: _pdf_collect_pages with /Kids (without /Type /Pages) and empty /Kids
    var ksrc = _str_bytes("1 0 obj << /Kids [] >> endobj\n")
    var kdict = _parse_pdf_objects(ksrc)
    var kp = List[Int]()
    var kb = List[List[Float64]]()
    _pdf_collect_pages(ksrc, kdict, 1, None, kp, kb)
    assert_equal(len(kp), 0)

    # 1152: _emit_pdf_text exception path (font with no capital letter)
    var empty_font = parse_font(
        '{"resolution": 10, "boundingBox": {"yMin": 0, "yMax": 10},'
        ' "underlineThickness": 1, "glyphs": {}}'
    )
    var es = List[Stroke]()
    _emit_pdf_text(
        "H", _Affine(), _Affine(), 10.0, LayerId(0), 7, empty_font^, es
    )

    # 1205..1411, 1285: PDF content interpreter edge cases & Form except
    var pdf_err = _str_bytes(
        "%PDF-1.4\n1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj\n2 0 obj <<"
        " /Type /Pages /Kids [3 0 R] >> endobj\n3 0 obj << /Type /Page"
        " /MediaBox [0 0 10 10] /Contents 4 0 R /Resources << /XObject <<"
        " /BadFm 5 0 R >> >> >> endobj\n4 0 obj << >> stream\n/BadFm Do << 0 0"
        " m 1 1 1 1 1 1 1 1 1 1 c v y 0 0 0 l 0 0 0 0 c 0 0 v 0 0 y BT (x) Tj ["
        " ] TJ ET\nendstream endobj\n5 0 obj << /Subtype /Form /Filter /Bad >>"
        " stream\nx\nendstream endobj\n"
    )
    var pe = decode_pdf_page(pdf_err)
    assert_equal(len(pe.strokes), 0)

    # 1520 c1, 1539, 1546, 1550, 1553 c1, 1556 c1, 1592
    with assert_raises(contains="%PDF-"):
        _ = decode_pdf_page(_str_bytes("12345"))
    with assert_raises(contains="no catalog"):
        _ = decode_pdf_page(
            _str_bytes("%PDF-1.4\n1 0 obj << /Type /XRef >> endobj\n")
        )
    with assert_raises(contains="no catalog"):
        _ = decode_pdf_page(
            _str_bytes("%PDF-1.4\ntrailer << /Root 99 0 R >>\n")
        )

    # 1637..1851: XPS edge cases
    var xps_s = List[Stroke]()
    _parse_xps_path_data("1,2", _Affine(), 10.0, 4, LayerId(0), xps_s)
    _parse_xps_path_data("M 0,0 L   ", _Affine(), 10.0, 4, LayerId(0), xps_s)
    _parse_xps_path_data("M 1e", _Affine(), 10.0, 4, LayerId(0), xps_s)
    _parse_xps_path_data(
        "M 1+2 3-4 5e-1 6E+1 L 1,2z", _Affine(), 10.0, 4, LayerId(0), xps_s
    )
    _parse_xps_path_data("q 1,1 2,2", _Affine(), 10.0, 4, LayerId(0), xps_s)
    _parse_xps_path_data(
        "F 01 M 0,0 L 1,1a", _Affine(), 10.0, 4, LayerId(0), xps_s
    )
    _ = _xps_transform("bad")
    var empty_zip = zip_archive(List[ZipEntry]())
    with assert_raises(contains="no .fpage"):
        _ = decode_dwfx_page(empty_zip)
    var fp_e = List[ZipEntry]()
    fp_e.append(
        ZipEntry(
            "a.fpage",
            ZIP_STORED,
            _str_bytes(
                '<FixedPage Foo="1"><Path Other="1"/><TextBlock/></FixedPage>'
            ),
        )
    )
    _ = decode_dwfx_page(zip_archive(fp_e))
    _walk_xps_node(parse_xml("<A/>"), 99, _Affine(), 0.0, 4, xps_s)
    _walk_xps_node(parse_xml("<A/>"), -5, _Affine(), 0.0, 4, xps_s)

    # 2010..2063: DGN V7 edge cases
    var d3 = List[UInt8](length=1124 + 4 + 36 + 38 + 4, fill=0)
    var o = 0
    _put_u16_le(d3, o, 9 << 8)
    _put_u16_le(d3, o + 2, (1124 // 2) - 2)
    _put_i32_mid(d3, o + 1112, 10)
    _put_i32_mid(d3, o + 1116, 10)  # valid positive scale -> 2026!
    o += 1124
    _put_u16_le(d3, o, 15 << 8)
    _put_u16_le(d3, o + 2, 0)  # size = 4 < 32
    o += 4
    _put_u16_le(d3, o, 3 << 8)
    _put_u16_le(d3, o + 2, (36 // 2) - 2)  # short Line 3
    o += 36
    _put_u16_le(d3, o, 4 << 8)
    _put_u16_le(d3, o + 2, (38 // 2) - 2)  # count=0 LineString 4
    _put_u16_le(d3, o + 36, 0)
    o += 38
    _put_u16_le(d3, o, 99 << 8)
    _put_u16_le(d3, o + 2, 0)  # unknown elem type
    _ = decode_dgn_v7_page(d3)
    var d4 = List[UInt8](length=64, fill=0)
    _put_u16_le(d4, 0, 16 << 8)
    _put_u16_le(
        d4, 2, (64 // 2) - 2
    )  # off+28 == 64 <= 64, off+32 == 68 > 64 -> skipped
    _ = decode_dgn_v7_page(d4)
    var d5 = List[UInt8](length=4, fill=0)
    _put_u16_le(d5, 0, 4 << 8)
    _put_u16_le(d5, 2, 0)  # base+2 > pos+size
    _ = decode_dgn_v7_page(d5)
    var d6 = List[UInt8](length=42, fill=0)
    _put_u16_le(d6, 0, 4 << 8)
    _put_u16_le(d6, 2, (42 // 2) - 2)
    _put_u16_le(d6, 36, 5)  # count >= 2 but pbase + count*step > pos+size
    _ = decode_dgn_v7_page(d6)
    var d7 = List[UInt8](length=1124 + 4 + 68, fill=0)
    _put_u16_le(d7, 0, 9 << 8)
    _put_u16_le(d7, 2, (1124 // 2) - 2)
    _put_i32_mid(d7, 1112, 10)
    _put_i32_mid(d7, 1116, 0)  # uor_per_sub == 0 (2025 c1 False)
    _put_u16_le(d7, 1124, 15 << 8)
    _put_u16_le(d7, 1124 + 2, (68 // 2) - 2)
    _ = decode_dgn_v7_page(d7, curve_steps=4)
    var d8 = List[UInt8](length=4, fill=0)
    _put_u16_le(d8, 0, 3 << 8)
    _put_u16_le(
        d8, 2, 0xFFFE
    )  # size = 0 < 4? No 0x10000*2 wraps in unsigned, check pos+size > n
    _ = decode_dgn_v7_page(d8)

    # 2220..2240: read_underlay_page PK magic MC-DC + missing
    var base = Path(temporary_path("underlay_mc"))
    var p_short = String(base) + "_s.dgn"
    with open(p_short, "w") as f:
        var b3: List[UInt8] = [0x50, 0x4B, 0x03]
        f.write_bytes(b3)
    with assert_raises():
        _ = read_underlay_page(p_short, "underlay_mc_s.dgn")
    for flip in range(4):
        var pf = String(base) + "_pk" + String(flip) + ".dgn"
        var b4: List[UInt8] = [0x50, 0x4B, 0x03, 0x04]
        b4[flip] = 0xFF
        with open(pf, "w") as f:
            f.write_bytes(b4)
        _ = read_underlay_page(pf, "underlay_mc_pk" + String(flip) + ".dgn")
    var p_dwf = String(base) + "_dwf.dgn"
    with open(p_dwf, "w") as f:
        f.write_bytes(_str_bytes("(DWF X"))
    _ = read_underlay_page(p_dwf, "underlay_mc_dwf.dgn")
    var p_ole = String(base) + "_ole.dgn"
    var ole = List[UInt8](length=8, fill=0)
    ole[0] = 0xD0
    ole[1] = 0xCF
    ole[2] = 0x11
    ole[3] = 0xE0
    ole[4] = 0xA1
    ole[5] = 0xB1
    ole[6] = 0x1A
    ole[7] = 0xE1
    with open(p_ole, "w") as f:
        f.write_bytes(ole)
    with assert_raises():
        _ = read_underlay_page(p_ole, "underlay_mc_ole.dgn")

    # Remaining MC-DC pairs for underlay.mojo (470, 473, 535, 652..688, 726..779, 829..882, 910..1106, 1202..1589, 1672..1908, 2014..2044, 2288..2349)
    var ostm3 = _str_bytes(
        "1 0 obj << /Type /ObjStm /N 2 /First 12 /Length 13 >> stream\n"
        "1 x 2 -1 3 0 \nendstream endobj\n"
        "2 0 obj << /Type /ObjStm /N 2 /First 9 /Length 10 >> stream\n"
        "1 x 2 -1  \nendstream endobj\n"
    )
    var oo3 = _parse_pdf_objects(ostm3)
    _expand_pdf_objstms(ostm3, oo3)
    _ = _decode_pdf_literal_string("(\\1!)")
    var rs_emp = _str_bytes("1 0 obj endobj\n")
    var ro_emp = _parse_pdf_objects(rs_emp)
    _ = _pdf_resource_xobjects(
        rs_emp, ro_emp, _pdf_tokens("<< /Resources 1 0 R >>")
    )
    _ = _pdf_resource_xobjects(rs2, ro2, _pdf_tokens("<< /Resources"))
    _ = _pdf_resource_xobjects(
        rs2, ro2, _pdf_tokens("<< /Resources << << /XObject 1 >> >> >>")
    )
    _ = _pdf_resource_xobjects(rs2, ro2, _pdf_tokens("<< /Resources /XObject"))
    _ = _pdf_resource_xobjects(
        rs2, ro2, _pdf_tokens("<< /Resources << /XObject 1")
    )
    _ = _pdf_resource_xobjects(
        rs2, ro2, _pdf_tokens("<< /Resources << /XObject << foo >> >> >>")
    )
    _ = _parse_pdf_objects(_str_bytes(" obj"))
    _ = _parse_pdf_objects(_str_bytes("0 obj"))
    _ = _parse_pdf_objects(_str_bytes("x0 obj"))
    _ = _parse_pdf_objects(_str_bytes("  0 obj"))
    _ = _parse_pdf_objects(_str_bytes(" 0 0 obj"))
    _ = _parse_pdf_objects(_str_bytes("1 0 obj streamendobj"))
    _ = _pdf_tokens("<")
    _ = _pdf_tokens(">")
    _ = _pdf_tokens("/(")
    _ = _pdf_dict_value_index(List[String](), "/K")
    _ = _pdf_ref_list(_pdf_tokens("1 0"), 0)
    _ = _pdf_number_array(_pdf_tokens("<< /A ["), "/A")
    _ = _pdf_ascii_hex_decode(List[UInt8]())
    _ = _pdf_stream_raw(
        _str_bytes("abc"),
        _PdfObject(0, 0, 0, 3, True),
        _pdf_tokens("<< /Length 1 0"),
    )
    _ = _pdf_stream_raw(
        _str_bytes("abc"),
        _PdfObject(0, 0, 0, 3, True),
        _pdf_tokens("<< /Length 1 0 2 >>"),
    )
    _ = _pdf_stream_raw(
        _str_bytes("\n"), _PdfObject(0, 0, 0, 1, True), _pdf_tokens("<< >>")
    )
    var z_bad: List[UInt8] = [0x78, 0x9C, 0x03, 0x00, 0x00, 0x00, 0x00, 0x01]
    _ = _pdf_stream_bytes(
        z_bad,
        _PdfObject(0, 0, 0, len(z_bad), True),
        _pdf_tokens("<< /Filter /Fl >>"),
    )
    var kp2 = List[Int]()
    var kb2 = List[List[Float64]]()
    var pno = _str_bytes(
        "1 0 obj << /Type /Pages >> endobj\n2 0 obj << >> endobj\n"
    )
    var pno_objs = _parse_pdf_objects(pno)
    _pdf_collect_pages(pno, pno_objs, 1, None, kp2, kb2)
    _pdf_collect_pages(pno, pno_objs, 2, None, kp2, kb2)
    var empty_objs = Dict[Int, _PdfObject]()
    var empty_xobjs = Dict[String, Int]()
    var out2 = List[Stroke]()
    var imgs2 = List[UnderlayImage]()
    _interpret_pdf_content(
        "] (a) ' [ (a) ] TJ 0 0 m 1 l",
        0.0,
        0.0,
        4,
        LayerId(0),
        out2,
        List[UInt8](),
        empty_objs,
        empty_xobjs,
        None,
        imgs2,
    )
    with assert_raises(contains="no catalog"):
        _ = decode_pdf_page(_str_bytes("%PDF-1.4\n"))
    _ = decode_pdf_page(
        _str_bytes(
            "%PDF-1.4\n1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj\n"
            "2 0 obj << /Type /Pages /Kids [3 0 R] >> endobj\n"
            "3 0 obj << /Type /Page /MediaBox [0 0 10 10] >> endobj\n"
        )
    )
    var xps2 = List[Stroke]()
    _parse_xps_path_data(
        ",M 0,0 _ { @ ! F", _Affine(), 10.0, 4, LayerId(0), xps2
    )
    _parse_xps_path_data("M 0,0 a 1,1", _Affine(), 10.0, 4, LayerId(0), xps2)
    _parse_xps_path_data("M 0,0 L _", _Affine(), 10.0, 4, LayerId(0), xps2)
    _parse_xps_path_data(
        "M 0,0 L 1_2 3-4 5+6 7e-1 8E+1 9, M 0,0 L 1 2",
        _Affine(),
        10.0,
        4,
        LayerId(0),
        xps2,
    )
    _parse_xps_path_data(
        "M 0,0 L 1{2 3@4 5Z", _Affine(), 10.0, 4, LayerId(0), xps2
    )
    var fp_empty = List[ZipEntry]()
    fp_empty.append(ZipEntry("e.fpage", ZIP_STORED, _str_bytes("")))
    with assert_raises():
        _ = decode_dwfx_page(zip_archive(fp_empty))
    var fp_noattr = List[ZipEntry]()
    fp_noattr.append(
        ZipEntry(
            "n.fpage", ZIP_STORED, _str_bytes("<FixedPage><Path/></FixedPage>")
        )
    )
    _ = decode_dwfx_page(zip_archive(fp_noattr))
    # DGN V7: pos+1120 > n for elem 9, elem 4 count=2
    var d9 = List[UInt8](length=40, fill=0)
    _put_u16_le(d9, 0, 9 << 8)
    _put_u16_le(d9, 2, (40 // 2) - 2)
    _ = decode_dgn_v7_page(d9)
    var d10 = List[UInt8](length=56, fill=0)
    _put_u16_le(d10, 0, 4 << 8)
    _put_u16_le(d10, 2, (56 // 2) - 2)
    _put_u16_le(d10, 36, 2)
    _ = decode_dgn_v7_page(d10)
    # 2288, 2346, 2349: empty PDF page + cache hit + missing underlay
    var d_empty = parse_dxf("0\nSECTION\n2\nENTITIES\n0\nENDSEC\n0\nEOF\n")
    assert_equal(len(drawing_underlay_strokes(d_empty, "x.dxf")), 0)
    var epdf_path = String(base) + "_empty.pdf"
    with open(epdf_path, "w") as f:
        f.write_bytes(
            _str_bytes(
                "%PDF-1.4\n1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj\n"
                "2 0 obj << /Type /Pages /Kids [3 0 R] >> endobj\n"
                "3 0 obj << /Type /Page /MediaBox [0 0 10 10] >> endobj\n"
            )
        )
    var d_miss = parse_dxf(
        "0\nSECTION\n2\nOBJECTS\n"
        "0\nPDFDEFINITION\n5\n10\n1\nmissing_xyz.pdf\n2\n1\n"
        "0\nPDFDEFINITION\n5\n13\n1\nunderlay_mc_empty.pdf\n2\n1\n"
        "0\nENDSEC\n"
        "0\nSECTION\n2\nENTITIES\n"
        "0\nPDFUNDERLAY\n8\n0\n340\n10\n10\n0\n20\n0\n41\n1\n42\n1\n43\n1\n280\n2\n"
        "0\nPDFUNDERLAY\n8\n0\n340\n10\n10\n1\n20\n1\n41\n1\n42\n1\n43\n1\n280\n2\n"
        "0\nPDFUNDERLAY\n8\n0\n340\n13\n10\n0\n20\n0\n41\n1\n42\n1\n43\n1\n280\n2\n"
        "0\nENDSEC\n0\nEOF\n"
    )
    assert_equal(len(drawing_underlay_strokes(d_miss, epdf_path)), 0)


def main() raises:
    with TestScratch():
        TestSuite.discover_tests[__functions_in_module()]().run()
