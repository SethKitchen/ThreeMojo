# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Raster picture loading for `IMAGE` entities in a drawing."""

from extensions.drafting.drawing import parse_dxf, write_dxf
from extensions.drafting.raster import (
    decode_raster_picture,
    drawing_raster_pictures,
    read_raster_picture,
)
from extensions.sdf.vector import V3, v3
from std.testing import (
    TestSuite,
    assert_almost_equal,
    assert_equal,
    assert_false,
    assert_raises,
    assert_true,
)
from tests.test_scratch import TestScratch, temporary_path


def _tga_1x1(r: UInt8, g: UInt8, b: UInt8, a: UInt8) -> List[UInt8]:
    """Return a valid uncompressed 1x1 32-bit BGRA TGA image."""
    var out = List[UInt8](length=22, fill=0)
    out[2] = 2
    out[12] = 1
    out[14] = 1
    out[16] = 32
    out[17] = 0x28
    out[18] = b
    out[19] = g
    out[20] = r
    out[21] = a
    return out^


def test_decode_raster_picture() raises:
    var bounds: List[V3] = [
        v3(0.0, 0.0, 0.0),
        v3(2.0, 0.0, 0.0),
        v3(2.0, 1.0, 0.0),
        v3(0.0, 1.0, 0.0),
    ]
    var pic = decode_raster_picture(
        "tile.tga", _tga_1x1(10, 20, 30, 255), bounds
    )
    assert_equal(pic.path, "tile.tga")
    assert_equal(pic.image.width, 1)
    assert_equal(pic.image.height, 1)
    assert_equal(Int(pic.image.pixels[0]), 10)
    assert_equal(Int(pic.image.pixels[1]), 20)
    assert_equal(Int(pic.image.pixels[2]), 30)
    assert_equal(Int(pic.image.pixels[3]), 255)
    assert_equal(len(pic.bounds), 4)


def test_read_and_drawing_raster_pictures() raises:
    var img_path = temporary_path("threemojo_drafting_raster_test.tga")
    var host = temporary_path("plan.dxf")
    with open(img_path, "w") as f:
        f.write_bytes(_tga_1x1(200, 100, 50, 255))
    var missing = read_raster_picture(host, "no_such_image.tga")
    assert_false(Bool(missing))
    var blocked = read_raster_picture(host, "/missing/not_a_picture.tga")
    assert_false(Bool(blocked))
    var loaded = read_raster_picture(host, "threemojo_drafting_raster_test.tga")
    assert_true(Bool(loaded))
    assert_equal(loaded.value().image.width, 1)
    assert_equal(Int(loaded.value().image.pixels[0]), 200)

    var drawing = parse_dxf(
        "0\nSECTION\n2\nOBJECTS\n"
        "0\nIMAGEDEF\n5\nAA\n1\nthreemojo_drafting_raster_test.tga\n"
        "0\nENDSEC\n"
        "0\nSECTION\n2\nENTITIES\n"
        "0\nIMAGE\n8\n0\n340\nAA\n"
        "10\n0\n20\n0\n30\n0\n"
        "11\n1\n21\n0\n31\n0\n"
        "12\n0\n22\n1\n32\n0\n"
        "13\n2\n23\n2\n"
        "71\n1\n280\n0\n"
        "0\nENDSEC\n0\nEOF\n"
    )
    var pics = drawing_raster_pictures(drawing, host)
    assert_equal(len(pics), 1)
    assert_equal(pics[0].path, "threemojo_drafting_raster_test.tga")
    assert_equal(pics[0].image.width, 1)
    assert_equal(Int(pics[0].image.pixels[0]), 200)
    assert_equal(len(pics[0].bounds), 4)
    assert_equal(len(pics[0].corners), 4)


def test_raster_insert_copies() raises:
    var host = temporary_path("copies.dxf")
    with open(temporary_path("tile.tga"), "w") as f:
        f.write_bytes(_tga_1x1(1, 2, 3, 255))
    var drawing = parse_dxf(
        "0\nSECTION\n2\nOBJECTS\n0\nIMAGEDEF\n5\nA\n1\ntile.tga\n0\nENDSEC\n"
        "0\nSECTION\n2\nBLOCKS\n0\nBLOCK\n2\nTile\n10\n1\n20\n0\n"
        "0\nIMAGE\n340\nA\n10\n1\n20\n0\n11\n2\n22\n3\n13\n4\n23\n2\n"
        "280\n1\n71\n1\n14\n0.5\n24\n-0.5\n14\n2.5\n24\n1.5\n"
        "0\nENDBLK\n0\nBLOCK\n2\nPair\n"
        "0\nINSERT\n2\nTile\n10\n5\n20\n0\n70\n2\n44\n10\n"
        "0\nENDBLK\n0\nENDSEC\n0\nSECTION\n2\nENTITIES\n"
        "0\nINSERT\n2\nPair\n10\n20\n20\n40\n50\n90\n"
        "0\nIMAGE\n340\nA\n11\n1\n22\n1\n13\n1\n23\n1\n70\n0\n"
        "0\nENDSEC\n0\nEOF\n"
    )
    var pics = drawing_raster_pictures(parse_dxf(write_dxf(drawing)), host)
    assert_equal(len(pics), 2)
    assert_almost_equal(pics[0].corners[0].x, 20.0)
    assert_almost_equal(pics[0].corners[0].y, 45.0)
    assert_almost_equal(pics[0].bounds[0].y, 47.0)
    assert_almost_equal(pics[0].corners[2].x, 14.0)
    assert_almost_equal(pics[1].corners[2].y, 63.0)
    assert_equal(len(drawing_raster_pictures(drawing, host, paper=True)), 0)


def _bmp_2x2_24bit() -> List[UInt8]:
    """Return a bottom-up 2x2 24-bit uncompressed BMP (red bottom-left, blue top-right).
    """
    var row_stride = 8
    var pix_size = row_stride * 2
    var total = 54 + pix_size
    var out = List[UInt8](length=total, fill=0)
    out[0] = 0x42
    out[1] = 0x4D
    out[2] = UInt8(total & 0xFF)
    out[10] = 54
    out[14] = 40
    out[18] = 2
    out[22] = 2
    out[26] = 1
    out[28] = 24
    # Bottom row (y=1 in top-down output): (red, green)
    out[54] = 0
    out[55] = 0
    out[56] = 255
    out[57] = 0
    out[58] = 255
    out[59] = 0
    # Top row (y=0 in top-down output): (white, blue)
    out[62] = 255
    out[63] = 255
    out[64] = 255
    out[65] = 255
    out[66] = 0
    out[67] = 0
    return out^


def _tiff_2x1_rgb_le() -> List[UInt8]:
    """Return a minimal little-endian uncompressed 2x1 8-bit RGB TIFF."""
    var out = List[UInt8](length=120, fill=0)
    out[0] = 0x49
    out[1] = 0x49
    out[2] = 42
    out[4] = 8
    out[8] = 8
    # 8 IFD entries starting at offset 10 (each 12 bytes -> end at 106).
    var entries: List[Tuple[Int, Int, Int, Int]] = [
        (256, 4, 1, 2),  # ImageWidth
        (257, 4, 1, 1),  # ImageLength
        (258, 3, 3, 108),  # BitsPerSample = [8, 8, 8]
        (259, 3, 1, 1),  # Compression = uncompressed
        (262, 3, 1, 2),  # Photometric = RGB
        (273, 4, 1, 114),  # StripOffsets
        (277, 3, 1, 3),  # SamplesPerPixel
        (279, 4, 1, 6),  # StripByteCounts
    ]
    for i in range(len(entries)):
        var off = 10 + i * 12
        var tag = entries[i][0]
        var typ = entries[i][1]
        var cnt = entries[i][2]
        var val = entries[i][3]
        out[off] = UInt8(tag & 0xFF)
        out[off + 1] = UInt8((tag >> 8) & 0xFF)
        out[off + 2] = UInt8(typ & 0xFF)
        out[off + 4] = UInt8(cnt & 0xFF)
        out[off + 8] = UInt8(val & 0xFF)
        out[off + 9] = UInt8((val >> 8) & 0xFF)
        out[off + 10] = UInt8((val >> 16) & 0xFF)
        out[off + 11] = UInt8((val >> 24) & 0xFF)
    # BitsPerSample [8, 8, 8] at 108
    out[108] = 8
    out[110] = 8
    out[112] = 8
    # Pixels at 114: (12, 34, 56), (200, 150, 100)
    out[114] = 12
    out[115] = 34
    out[116] = 56
    out[117] = 200
    out[118] = 150
    out[119] = 100
    return out^


def test_bmp_and_tiff_raster_pictures() raises:
    var bmp = decode_raster_picture("photo.bmp", _bmp_2x2_24bit())
    assert_equal(bmp.image.width, 2)
    assert_equal(bmp.image.height, 2)
    # Top-right (x=1, y=0) is blue
    assert_equal(Int(bmp.image.pixels[4]), 0)
    assert_equal(Int(bmp.image.pixels[5]), 0)
    assert_equal(Int(bmp.image.pixels[6]), 255)
    # Bottom-left (x=0, y=1) is red
    assert_equal(Int(bmp.image.pixels[8]), 255)
    assert_equal(Int(bmp.image.pixels[9]), 0)
    assert_equal(Int(bmp.image.pixels[10]), 0)

    var tiff = decode_raster_picture("scan.tif", _tiff_2x1_rgb_le())
    assert_equal(tiff.image.width, 2)
    assert_equal(tiff.image.height, 1)
    assert_equal(Int(tiff.image.pixels[0]), 12)
    assert_equal(Int(tiff.image.pixels[1]), 34)
    assert_equal(Int(tiff.image.pixels[2]), 56)
    assert_equal(Int(tiff.image.pixels[4]), 200)
    assert_equal(Int(tiff.image.pixels[5]), 150)
    assert_equal(Int(tiff.image.pixels[6]), 100)


def _bmp_rle8_2x2() -> List[UInt8]:
    """Build a minimal 3x2 8-bit BI_RLE8 BMP with encoded, delta, and absolute runs.
    """
    # File hdr (14) + BITMAPINFOHEADER (40) + 3-color palette (12) = 66
    var rle: List[UInt8] = [
        3,
        1,  # bottom row (y=1): 3x index 1 (red)
        0,
        0,  # end of line
        0,
        3,
        2,
        1,
        2,
        0,  # top row (y=0): abs [blue, red, blue] (3 bytes + 1 pad byte)
        0,
        1,  # end of bitmap
    ]
    var off = 66
    var total = off + len(rle)
    var out = List[UInt8](length=total, fill=0)
    out[0] = UInt8(ord("B"))
    out[1] = UInt8(ord("M"))
    out[2] = UInt8(total & 0xFF)
    out[10] = UInt8(off)
    out[14] = 40
    out[18] = 3  # width
    out[22] = 2  # height
    out[26] = 1  # planes
    out[28] = 8  # bpp
    out[30] = 1  # BI_RLE8
    out[34] = UInt8(len(rle))
    out[46] = 3  # colors used
    # Palette: 0=black, 1=red (BGR0), 2=blue (BGR0)
    out[54 + 4 + 2] = 255
    out[54 + 8 + 0] = 255
    for i in range(len(rle)):
        out[off + i] = rle[i]
    return out^


def _bmp_rle4_4x2() -> List[UInt8]:
    """Build a minimal 4x2 4-bit BI_RLE4 BMP with absolute and encoded runs."""
    var rle: List[UInt8] = [
        4,
        0x12,  # bottom row (y=1): [red, blue, red, blue]
        0,
        0,  # end of line
        0,
        3,
        0x21,
        0x20,  # top row (y=0): abs 3 pixels [blue, red, blue] (2 bytes, even)
        1,
        0x10,  # top row (y=0): encoded 1 pixel [red]
        0,
        1,  # end of bitmap
    ]
    var off = 66
    var total = off + len(rle)
    var out = List[UInt8](length=total, fill=0)
    out[0] = UInt8(ord("B"))
    out[1] = UInt8(ord("M"))
    out[2] = UInt8(total & 0xFF)
    out[10] = UInt8(off)
    out[14] = 40
    out[18] = 4  # width
    out[22] = 2  # height
    out[26] = 1  # planes
    out[28] = 4  # bpp
    out[30] = 2  # BI_RLE4
    out[34] = UInt8(len(rle))
    out[46] = 3  # colors used
    out[54 + 4 + 2] = 255  # 1 = red
    out[54 + 8 + 0] = 255  # 2 = blue
    for i in range(len(rle)):
        out[off + i] = rle[i]
    return out^


def test_bmp_rle_decompression() raises:
    var r8 = decode_raster_picture("rle8.bmp", _bmp_rle8_2x2())
    assert_equal(r8.image.width, 3)
    assert_equal(r8.image.height, 2)
    # Top row (y=0): [blue, red, blue]
    assert_equal(Int(r8.image.pixels[0]), 0)
    assert_equal(Int(r8.image.pixels[2]), 255)
    assert_equal(Int(r8.image.pixels[4]), 255)
    assert_equal(Int(r8.image.pixels[6]), 0)
    assert_equal(Int(r8.image.pixels[10]), 255)
    # Bottom row (y=1): [red, red, red]
    assert_equal(Int(r8.image.pixels[12]), 255)
    assert_equal(Int(r8.image.pixels[16]), 255)
    assert_equal(Int(r8.image.pixels[20]), 255)

    var r4 = decode_raster_picture("rle4.bmp", _bmp_rle4_4x2())
    assert_equal(r4.image.width, 4)
    assert_equal(r4.image.height, 2)
    # Top row (y=0): [blue, red, blue, red]
    assert_equal(Int(r4.image.pixels[2]), 255)
    assert_equal(Int(r4.image.pixels[4]), 255)
    assert_equal(Int(r4.image.pixels[10]), 255)
    assert_equal(Int(r4.image.pixels[12]), 255)
    # Bottom row (y=1): [red, blue, red, blue]
    assert_equal(Int(r4.image.pixels[16]), 255)
    assert_equal(Int(r4.image.pixels[22]), 255)
    assert_equal(Int(r4.image.pixels[24]), 255)
    assert_equal(Int(r4.image.pixels[30]), 255)


def _bmp_header(
    w: Int, h: Int, bpp: Int, comp: Int, dib_size: Int, px_off: Int, colors: Int
) -> List[UInt8]:
    var out = List[UInt8](length=14 + dib_size, fill=0)
    out[0] = 0x42
    out[1] = 0x4D
    out[10] = UInt8(px_off & 0xFF)
    out[11] = UInt8((px_off >> 8) & 0xFF)
    out[14] = UInt8(dib_size & 0xFF)
    var uw = UInt32(w)
    var uh = UInt32(h)
    for k in range(4):
        out[18 + k] = UInt8((uw >> UInt32(k * 8)) & 0xFF)
        out[22 + k] = UInt8((uh >> UInt32(k * 8)) & 0xFF)
    out[26] = 1
    out[28] = UInt8(bpp)
    out[30] = UInt8(comp)
    if len(out) > 46:
        out[46] = UInt8(colors)
    return out^


def _put_u32(mut out: List[UInt8], off: Int, val: Int):
    for k in range(4):
        out[off + k] = UInt8((val >> (k * 8)) & 0xFF)


def test_raster_full_coverage() raises:
    # _is_tiff: short, BE, non-TIFF -> decode_image error
    var bad_short: List[UInt8] = [0x49, 0x49]
    with assert_raises():
        _ = decode_raster_picture("s.bin", bad_short)
    var be_tiff = List[UInt8](length=16, fill=0)
    be_tiff[0] = 0x4D
    be_tiff[1] = 0x4D
    be_tiff[3] = 0x2A
    with assert_raises():
        _ = decode_raster_picture("be.tif", be_tiff)

    # _decode_bmp error paths
    # Short DIB (padded to 54 so _is_bmp is True) and oversized DIB
    var b_dib = _bmp_header(1, 1, 24, 0, 20, 34, 0)
    b_dib.extend(List[UInt8](length=20, fill=0))
    with assert_raises():
        _ = decode_raster_picture("a.bmp", b_dib)
    var b_dib_big = List[UInt8](length=54, fill=0)
    b_dib_big[0] = 0x42
    b_dib_big[1] = 0x4D
    b_dib_big[14] = 120
    with assert_raises():
        _ = decode_raster_picture("ab.bmp", b_dib_big)
    # Zero width
    var b_w0 = _bmp_header(0, 1, 24, 0, 40, 54, 0)
    with assert_raises():
        _ = decode_raster_picture("a.bmp", b_w0)
    # Zero height
    var b_h0 = _bmp_header(1, 0, 24, 0, 40, 54, 0)
    with assert_raises():
        _ = decode_raster_picture("a.bmp", b_h0)
    # planes != 1
    var b_pl = _bmp_header(1, 1, 24, 0, 40, 54, 0)
    b_pl[26] = 2
    with assert_raises():
        _ = decode_raster_picture("a.bmp", b_pl)
    # unsupported compression
    var b_cmp = _bmp_header(1, 1, 24, 4, 40, 54, 0)
    with assert_raises():
        _ = decode_raster_picture("a.bmp", b_cmp)
    # unsupported bpp
    var b_bpp = _bmp_header(1, 1, 16, 0, 40, 54, 0)
    with assert_raises():
        _ = decode_raster_picture("a.bmp", b_bpp)
    # RLE mismatch
    var b_m1 = _bmp_header(1, 1, 4, 1, 40, 54, 0)
    with assert_raises():
        _ = decode_raster_picture("a.bmp", b_m1)
    var b_m2 = _bmp_header(1, 1, 8, 2, 40, 54, 0)
    with assert_raises():
        _ = decode_raster_picture("a.bmp", b_m2)
    # BI_BITFIELDS missing masks
    var b_bfm = _bmp_header(1, 1, 32, 3, 40, 54, 0)
    with assert_raises():
        _ = decode_raster_picture("a.bmp", b_bfm)
    # Palette past EOF
    var b_pal = _bmp_header(1, 1, 8, 0, 40, 54, 0)
    with assert_raises():
        _ = decode_raster_picture("a.bmp", b_pal)
    # RLE pixel offset past EOF
    var b_rpo = _bmp_header(1, 1, 8, 1, 40, 200, 1)
    b_rpo.extend(List[UInt8](length=4, fill=0))
    with assert_raises():
        _ = decode_raster_picture("a.bmp", b_rpo)
    # Uncompressed pixel data past EOF
    var b_upo = _bmp_header(1, 1, 24, 0, 40, 54, 0)
    with assert_raises():
        _ = decode_raster_picture("a.bmp", b_upo)

    # Top-down 32-bit BI_RGB
    var b32 = _bmp_header(1, -1, 32, 0, 40, 54, 0)
    b32.extend([10, 20, 30, 0])
    var p32 = decode_raster_picture("b32.bmp", b32)
    assert_equal(Int(p32.image.pixels[0]), 30)
    assert_equal(Int(p32.image.pixels[3]), 255)

    # 32-bit BI_BITFIELDS with alpha mask, zero mask, dib_size=40 (no alpha mask)
    var bbf = _bmp_header(2, 1, 32, 3, 56, 70, 0)
    _put_u32(bbf, 54, 0x00FF0000)
    _put_u32(bbf, 58, 0x0000FF00)
    _put_u32(bbf, 62, 0x000000FF)
    _put_u32(bbf, 66, 0xFF000000)
    bbf.extend([5, 6, 7, 128, 1, 2, 3, 255])
    var pbf = decode_raster_picture("bf.bmp", bbf)
    assert_equal(Int(pbf.image.pixels[3]), 128)
    var bbf0 = _bmp_header(1, 1, 32, 3, 56, 70, 0)
    bbf0.extend([1, 2, 3, 4])
    var pbf0 = decode_raster_picture("bf0.bmp", bbf0)
    assert_equal(Int(pbf0.image.pixels[0]), 0)
    assert_equal(Int(pbf0.image.pixels[3]), 255)
    var bbf40 = _bmp_header(1, 1, 32, 3, 40, 66, 0)
    bbf40.extend(List[UInt8](length=16, fill=0))
    _put_u32(bbf40, 54, 0x00FF0000)
    _put_u32(bbf40, 58, 0x0000FF00)
    _put_u32(bbf40, 62, 0x000000FF)
    bbf40[66 + 2] = 77
    assert_equal(
        Int(decode_raster_picture("bf40.bmp", bbf40).image.pixels[0]), 77
    )

    # 8-bit, 4-bit, 1-bit uncompressed + palette out-of-range error
    var b8 = _bmp_header(1, 1, 8, 0, 40, 62, 2)
    b8.extend([0, 0, 255, 0, 255, 0, 0, 0, 1, 0, 0, 0])
    assert_equal(Int(decode_raster_picture("b8.bmp", b8).image.pixels[2]), 255)
    var b8_bad = _bmp_header(1, 1, 8, 0, 40, 58, 1)
    b8_bad.extend([0, 0, 0, 0, 5, 0, 0, 0])
    with assert_raises():
        _ = decode_raster_picture("b8e.bmp", b8_bad)
    var b4 = _bmp_header(2, 1, 4, 0, 40, 62, 2)
    b4.extend([0, 0, 255, 0, 0, 255, 0, 0, 0x01, 0, 0, 0])
    assert_equal(Int(decode_raster_picture("b4.bmp", b4).image.pixels[5]), 255)
    var b1 = _bmp_header(2, 1, 1, 0, 40, 62, 2)
    b1.extend([0, 0, 0, 0, 255, 255, 255, 0, 0x40, 0, 0, 0])
    assert_equal(Int(decode_raster_picture("b1.bmp", b1).image.pixels[4]), 255)

    # RLE8: delta, truncated delta, past-width clip, out-of-range index, abs past EOF, extra EOL after height
    var r8d = _bmp_header(2, 2, 8, 1, 40, 58, 1)
    r8d.extend([0, 0, 255, 0, 5, 0, 0, 2, 1, 0, 0, 0, 0, 0, 0, 2])
    _ = decode_raster_picture("r8d.bmp", r8d)
    var r8t = _bmp_header(2, 2, 8, 1, 40, 58, 1)
    r8t.extend([0, 0, 255, 0, 0, 2])
    _ = decode_raster_picture("r8t.bmp", r8t)
    var r8_end = _bmp_header(2, 2, 8, 1, 40, 58, 1)
    r8_end.extend([0, 0, 255, 0, 1, 0])
    _ = decode_raster_picture("r8_end.bmp", r8_end)
    var r8_bad = _bmp_header(2, 1, 8, 1, 40, 58, 1)
    r8_bad.extend([0, 0, 0, 0, 1, 5])
    with assert_raises():
        _ = decode_raster_picture("r8b.bmp", r8_bad)
    var r8_ab = _bmp_header(2, 1, 8, 1, 40, 58, 1)
    r8_ab.extend([0, 0, 0, 0, 0, 5, 0])
    with assert_raises():
        _ = decode_raster_picture("r8a.bmp", r8_ab)
    var r8_ai = _bmp_header(2, 1, 8, 1, 40, 58, 1)
    r8_ai.extend([0, 0, 0, 0, 0, 3, 5, 0, 0, 0])
    with assert_raises():
        _ = decode_raster_picture("r8i.bmp", r8_ai)
    # RLE4: odd-byte abs (padded) and out-of-range index
    var r4_odd = _bmp_header(4, 1, 4, 2, 40, 62, 2)
    r4_odd.extend([0, 0, 255, 0, 255, 0, 0, 0, 0, 5, 0x01, 0x01, 0x00, 0, 0, 1])
    _ = decode_raster_picture("r4o.bmp", r4_odd)
    var r4_bad = _bmp_header(2, 1, 4, 2, 40, 62, 2)
    r4_bad.extend([0, 0, 0, 0, 0, 0, 0, 0, 0, 3, 0x55, 0x50])
    with assert_raises():
        _ = decode_raster_picture("r4b.bmp", r4_bad)

    # read_raster_picture: empty leaf, drive letter, resource_dirs (with/without trailing slash), relative path
    assert_false(Bool(read_raster_picture("", "C:file.tga")))
    assert_false(Bool(read_raster_picture("", "missing_empty_dir.tga")))
    assert_false(Bool(read_raster_picture("plan.dxf", "")))
    assert_false(Bool(read_raster_picture("plan.dxf", "\\abs\\file.tga")))
    assert_false(Bool(read_raster_picture("plan.dxf", "C:\\abs\\file.tga")))
    var res_dir = temporary_path("res_dir_cov")
    var dir_no_slash = res_dir
    var img_in_dir = temporary_path("threemojo_drafting_raster_test.tga")
    var leaf_dir = ""
    var b_raw = img_in_dir.as_bytes()
    var last_sep = 0
    for i in range(len(b_raw)):
        if b_raw[i] == UInt8(ord("/")) or b_raw[i] == UInt8(ord("\\")):
            last_sep = i
    leaf_dir = String(from_utf8_lossy=b_raw[:last_sep])
    var rdirs: List[String] = [dir_no_slash, leaf_dir, leaf_dir + "\\"]
    assert_true(
        Bool(
            read_raster_picture(
                "sub/plan.dxf", "sub/threemojo_drafting_raster_test.tga", rdirs
            )
        )
    )
    assert_true(
        Bool(
            read_raster_picture(
                "plan.dxf", "threemojo_drafting_raster_test.tga", rdirs
            )
        )
    )
    assert_false(
        Bool(read_raster_picture("dir\\plan.dxf", "missing.tga", rdirs))
    )
    # drawing_raster_pictures skipping a missing image + image with empty points
    var miss_d = parse_dxf(
        "0\nSECTION\n2\nOBJECTS\n0\nIMAGEDEF\n5\nA\n1\nno_such_cov.tga\n"
        "0\nIMAGEDEF\n5\nB\n1\nthreemojo_drafting_raster_test.tga\n0\nENDSEC\n"
        "0\nSECTION\n2\nENTITIES\n"
        "0\nIMAGE\n340\nA\n11\n1\n22\n1\n13\n1\n23\n1\n"
        "0\nIMAGE\n340\nB\n11\n1\n22\n1\n13\n1\n23\n1\n71\n0\n"
        "0\nENDSEC\n0\nEOF\n"
    )
    miss_d.entities[1].points.clear()
    var emp_pics = drawing_raster_pictures(miss_d, img_in_dir)
    assert_equal(len(emp_pics), 1)
    assert_equal(len(emp_pics[0].bounds), 0)


def main() raises:
    with TestScratch():
        TestSuite.discover_tests[__functions_in_module()]().run()
