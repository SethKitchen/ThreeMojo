# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Raster picture loading for `IMAGE` entities in a drafting `Drawing`.

`IMAGE` entities keep their clipped outline polygon in `Entity.points` and
their `IMAGEDEF` path in `Entity.text`. This module resolves that path
against the drawing directory and optional resource directories, then
decodes the raster bytes (`PNG`, `JPEG`, `WebP`, `TGA`, `BMP`, or `TIFF`)
using `loaders.image_file.decode_image`, `render.tiff.read_tiff`, and a
BMP decoder with support for run-length compression.
"""

from extensions.drafting.drawing import Drawing
from extensions.drafting.shx import path_leaf
from extensions.drafting.strokes import attachment_instances
from extensions.sdf.vector import V3, v3
from loaders.image_file import decode_image
from render.png import DecodedImage
from render.srgb import SRGB
from render.tiff import read_tiff


struct RasterPicture(Movable):
    """A decoded raster image paired with its `IMAGE` entity outline."""

    var path: String
    """The image file path stored on the entity."""
    var bounds: List[V3]
    """The closed outline vertices of the entity in drawing coordinates."""
    var corners: List[V3]
    """Full image corners, from the lower left along the pixel axes."""
    var inverted: Bool
    """Whether the clip removes the inside of the boundary."""
    var image: DecodedImage
    """The decoded RGBA8 image samples."""

    def __init__(
        out self,
        path: String,
        var bounds: List[V3],
        var image: DecodedImage,
    ):
        """Create a raster picture with its entity path, bounds, and pixels."""
        self.path = path
        self.corners = List[V3]()
        self.inverted = False
        self.bounds = bounds^
        self.image = image^


def _path_dir(path: String) -> String:
    """Return the directory prefix of a path, keeping its trailing slash."""
    var raw = path.as_bytes()
    var stop = 0
    for i in range(len(raw)):
        if raw[i] == UInt8(ord("/")) or raw[i] == UInt8(ord("\\")):
            stop = i + 1
    return String(from_utf8_lossy=raw[:stop])


def _is_relative_path(path: String, leaf: String) -> Bool:
    """Return whether a path is relative and contains a directory component."""
    if path == leaf:
        return False
    var b = path.as_bytes()
    if b[0] == UInt8(ord("/")) or b[0] == UInt8(ord("\\")):
        return False
    if b[1] == UInt8(ord(":")):
        return False
    return True


def _join_path(dir_path: String, file_name: String) -> String:
    """Join a directory prefix and a filename using `/` when needed."""
    if dir_path.byte_length() == 0:
        return file_name
    var b = dir_path.as_bytes()
    var last = b[len(b) - 1]
    if last == UInt8(ord("/")) or last == UInt8(ord("\\")):
        return dir_path + file_name
    return dir_path + "/" + file_name


def _try_read_bytes(path: String) -> Optional[List[UInt8]]:
    """Return the bytes of a file, or `None` if it cannot be opened."""
    try:
        with open(path, "r") as f:
            return f.read_bytes()
    except:
        return None


def _u16_le(bytes: List[UInt8], offset: Int) -> Int:
    """Read an unsigned 16-bit little-endian integer."""
    return Int(bytes[offset]) | (Int(bytes[offset + 1]) << 8)


def _u32_le(bytes: List[UInt8], offset: Int) -> Int:
    """Read an unsigned 32-bit little-endian integer."""
    return (
        Int(bytes[offset])
        | (Int(bytes[offset + 1]) << 8)
        | (Int(bytes[offset + 2]) << 16)
        | (Int(bytes[offset + 3]) << 24)
    )


def _i32_le(bytes: List[UInt8], offset: Int) -> Int:
    """Read a signed 32-bit little-endian integer."""
    var v = _u32_le(bytes, offset)
    if v & 0x80000000 != 0:
        return v - 0x100000000
    return v


def _mask_shift(mask: Int) -> Int:
    """Return the lowest set bit position of a non-zero mask."""
    var s = 0
    var m = mask
    while (m & 1) == 0:
        m >>= 1
        s += 1
    return s


def _scale_masked(value: Int, mask: Int) -> UInt8:
    """Extract and scale a masked channel value to `[0, 255]`."""
    if mask == 0:
        return 0
    var shift = _mask_shift(mask)
    var max_val = mask >> shift
    var raw = (value & mask) >> shift
    return UInt8((raw * 255 + max_val // 2) // max_val)


def _is_tiff(bytes: List[UInt8]) -> Bool:
    """Return whether bytes begin with a TIFF header signature."""
    if len(bytes) < 4:
        return False
    var le = (
        bytes[0] == 0x49
        and bytes[1] == 0x49
        and bytes[2] == 0x2A
        and bytes[3] == 0x00
    )
    var be = (
        bytes[0] == 0x4D
        and bytes[1] == 0x4D
        and bytes[2] == 0x00
        and bytes[3] == 0x2A
    )
    return le or be


def _is_bmp(bytes: List[UInt8]) -> Bool:
    """Return whether bytes begin with a BMP `BM` header signature."""
    return len(bytes) >= 54 and bytes[0] == 0x42 and bytes[1] == 0x4D


def _decode_tiff(bytes: List[UInt8]) raises -> DecodedImage:
    """Decode a baseline TIFF image via `render.tiff.read_tiff`."""
    var tex = read_tiff(bytes)
    var count = tex.width * tex.height * 4
    var pixels = List[UInt8](capacity=count)
    for i in range(count):  # pragma: no branch
        pixels.append(tex.pixels[i])
    return DecodedImage(tex.width, tex.height, pixels^, SRGB)


def _decode_bmp_rle(
    bytes: List[UInt8],
    pixel_offset: Int,
    palette_offset: Int,
    palette_count: Int,
    width: Int,
    height: Int,
    top_down: Bool,
    bpp: Int,
) raises -> DecodedImage:
    """Decode a `BI_RLE8` (`bpp == 8`) or `BI_RLE4` (`bpp == 4`) BMP."""
    var pixels = List[UInt8](length=width * height * 4, fill=0)
    var x = 0
    var y = 0
    var pos = pixel_offset
    var n = len(bytes)
    while pos + 1 < n and y < height:
        var count = Int(bytes[pos])
        var code = Int(bytes[pos + 1])
        pos += 2
        if count > 0:
            for k in range(count):  # pragma: no branch
                if x < width:
                    var idx = code if bpp == 8 else (
                        ((code >> 4) & 0x0F) if (k & 1) == 0 else (code & 0x0F)
                    )
                    if idx >= palette_count:
                        raise Error("BMP: RLE palette index out of range")
                    var dst_y = y if top_down else (height - 1 - y)
                    var dst = (dst_y * width + x) * 4
                    var p = palette_offset + idx * 4
                    pixels[dst] = bytes[p + 2]
                    pixels[dst + 1] = bytes[p + 1]
                    pixels[dst + 2] = bytes[p]
                    pixels[dst + 3] = 255
                x += 1
        elif code == 0:
            # End of line
            x = 0
            y += 1
        elif code == 1:
            # End of bitmap
            break
        elif code == 2:
            # Delta jump (dx, dy)
            if pos + 1 >= n:
                break
            x += Int(bytes[pos])
            y += Int(bytes[pos + 1])
            pos += 2
        else:
            # Absolute mode: `code` literal pixels, padded to 2-byte boundary
            var raw_bytes = code if bpp == 8 else (code + 1) // 2
            if pos + raw_bytes > n:
                raise Error("BMP: RLE absolute run extends past the file")
            for k in range(code):  # pragma: no branch
                if x < width:
                    var idx: Int
                    if bpp == 8:
                        idx = Int(bytes[pos + k])
                    else:
                        var byte = Int(bytes[pos + (k >> 1)])
                        idx = ((byte >> 4) & 0x0F) if (k & 1) == 0 else (
                            byte & 0x0F
                        )
                    if idx >= palette_count:
                        raise Error("BMP: RLE palette index out of range")
                    var dst_y = y if top_down else (height - 1 - y)
                    var dst = (dst_y * width + x) * 4
                    var p = palette_offset + idx * 4
                    pixels[dst] = bytes[p + 2]
                    pixels[dst + 1] = bytes[p + 1]
                    pixels[dst + 2] = bytes[p]
                    pixels[dst + 3] = 255
                x += 1
            pos += raw_bytes
            if raw_bytes & 1 != 0:
                pos += 1
    return DecodedImage(width, height, pixels^, SRGB)


def _decode_bmp(bytes: List[UInt8]) raises -> DecodedImage:
    """Decode a 1/4/8/24/32-bit BMP (`BI_RGB`, `BI_RLE8`, `BI_RLE4`, `BI_BITFIELDS`).
    """
    var pixel_offset = _u32_le(bytes, 10)
    var dib_size = _u32_le(bytes, 14)
    if dib_size < 40 or 14 + dib_size > len(bytes):
        raise Error("BMP: unsupported DIB header size")
    var width = _i32_le(bytes, 18)
    var raw_height = _i32_le(bytes, 22)
    var top_down = raw_height < 0
    var height = -raw_height if top_down else raw_height
    if width <= 0 or height <= 0:
        raise Error("BMP: dimensions must be positive")
    var planes = _u16_le(bytes, 26)
    var bpp = _u16_le(bytes, 28)
    var compression = _u32_le(bytes, 30)
    if planes != 1:
        raise Error("BMP: plane count must be 1")
    if (
        compression != 0
        and compression != 1
        and compression != 2
        and compression != 3
    ):
        raise Error("BMP: unsupported compression type")
    if bpp != 1 and bpp != 4 and bpp != 8 and bpp != 24 and bpp != 32:
        raise Error("BMP: unsupported bit depth")
    if (compression == 1 and bpp != 8) or (compression == 2 and bpp != 4):
        raise Error("BMP: RLE compression does not match bit depth")
    var r_mask = 0x00FF0000
    var g_mask = 0x0000FF00
    var b_mask = 0x000000FF
    var a_mask = 0x00000000
    if compression == 3:
        if 14 + 40 + 12 > len(bytes):
            raise Error("BMP: missing BI_BITFIELDS color masks")
        r_mask = _u32_le(bytes, 54)
        g_mask = _u32_le(bytes, 58)
        b_mask = _u32_le(bytes, 62)
        if dib_size >= 56:
            a_mask = _u32_le(bytes, 66)
    var palette_offset = 14 + dib_size
    var colors_used = _u32_le(bytes, 46)
    var palette_count = 0
    if bpp <= 8:
        palette_count = colors_used if colors_used > 0 else (1 << bpp)
        if palette_offset + palette_count * 4 > len(bytes):
            raise Error("BMP: palette extends past the end of the file")
    if compression == 1 or compression == 2:
        if pixel_offset > len(bytes):
            raise Error("BMP: pixel data offset out of range")
        return _decode_bmp_rle(
            bytes,
            pixel_offset,
            palette_offset,
            palette_count,
            width,
            height,
            top_down,
            bpp,
        )
    var row_stride = ((bpp * width + 31) // 32) * 4
    if pixel_offset + row_stride * height > len(bytes):
        raise Error("BMP: pixel data extends past the end of the file")
    var pixels = List[UInt8](length=width * height * 4, fill=255)
    for y in range(height):  # pragma: no branch
        var src_y = y if top_down else (height - 1 - y)
        var row = pixel_offset + src_y * row_stride
        for x in range(width):  # pragma: no branch
            var dst = (y * width + x) * 4
            if bpp == 24:
                var p = row + x * 3
                pixels[dst] = bytes[p + 2]
                pixels[dst + 1] = bytes[p + 1]
                pixels[dst + 2] = bytes[p]
                pixels[dst + 3] = 255
            elif bpp == 32:
                var v = _u32_le(bytes, row + x * 4)
                if compression == 3:
                    pixels[dst] = _scale_masked(v, r_mask)
                    pixels[dst + 1] = _scale_masked(v, g_mask)
                    pixels[dst + 2] = _scale_masked(v, b_mask)
                    pixels[dst + 3] = (
                        _scale_masked(v, a_mask) if a_mask != 0 else 255
                    )
                else:
                    pixels[dst] = UInt8((v >> 16) & 0xFF)
                    pixels[dst + 1] = UInt8((v >> 8) & 0xFF)
                    pixels[dst + 2] = UInt8(v & 0xFF)
                    pixels[dst + 3] = 255
            else:
                var index: Int
                if bpp == 8:
                    index = Int(bytes[row + x])
                elif bpp == 4:
                    var byte = Int(bytes[row + (x >> 1)])
                    index = (byte >> 4) if (x & 1) == 0 else (byte & 0x0F)
                else:
                    var byte = Int(bytes[row + (x >> 3)])
                    index = (byte >> (7 - (x & 7))) & 1
                if index >= palette_count:
                    raise Error("BMP: palette index out of range")
                var p = palette_offset + index * 4
                pixels[dst] = bytes[p + 2]
                pixels[dst + 1] = bytes[p + 1]
                pixels[dst + 2] = bytes[p]
                pixels[dst + 3] = 255
    return DecodedImage(width, height, pixels^, SRGB)


def decode_raster_picture(
    path: String,
    bytes: List[UInt8],
    bounds: List[V3] = List[V3](),
) raises -> RasterPicture:
    """Decode raw raster bytes for an `IMAGE` entity.

    Args:
        path: The path or label of the image.
        bytes: Raw `PNG`, `JPEG`, `WebP`, `TGA`, `BMP`, or `TIFF` bytes.
        bounds: The closed outline vertices of the `IMAGE` entity.

    Returns:
        The decoded raster picture.

    Raises:
        Error: If the bytes cannot be decoded.
    """
    if _is_tiff(bytes):
        return RasterPicture(path, bounds.copy(), _decode_tiff(bytes))
    if _is_bmp(bytes):
        return RasterPicture(path, bounds.copy(), _decode_bmp(bytes))
    return RasterPicture(path, bounds.copy(), decode_image(bytes))


def read_raster_picture(
    drawing_path: String,
    image_path: String,
    resource_dirs: List[String] = List[String](),
    bounds: List[V3] = List[V3](),
) raises -> Optional[RasterPicture]:
    """Locate, read, and decode a raster image attached to a drawing.

    Searches the relative path beside `drawing_path`, then the basename
    beside `drawing_path`, then the basename in each explicit
    `resource_dirs` directory in order. Absolute paths are not followed.

    Args:
        drawing_path: Path to the DXF or DWG drawing file.
        image_path: The `IMAGEDEF` path stored on the `IMAGE` entity.
        resource_dirs: Optional extra directories to search by basename.
        bounds: Optional closed outline vertices of the `IMAGE` entity.

    Returns:
        The decoded raster picture, or `None` if no matching file exists.

    Raises:
        Error: If a matching file exists but cannot be decoded.
    """
    var leaf = path_leaf(image_path)
    if leaf.byte_length() == 0 or Bool(leaf.find(":")):
        return None
    var rel = _is_relative_path(image_path, leaf)
    var local = _path_dir(drawing_path)
    var total = len(resource_dirs) + 2
    for i in range(total):  # pragma: no branch
        if i == 0 and not rel:
            continue
        var candidate: String
        if i == 0:
            candidate = _join_path(local, image_path)
        elif i == 1:
            candidate = _join_path(local, leaf)
        else:
            candidate = _join_path(resource_dirs[i - 2], leaf)
        var bytes = _try_read_bytes(candidate)
        if bytes:
            return decode_raster_picture(image_path, bytes.value(), bounds)
    return None


def drawing_raster_pictures(
    drawing: Drawing,
    drawing_path: String,
    resource_dirs: List[String] = List[String](),
    paper: Bool = False,
) raises -> List[RasterPicture]:
    """Load the images of one space, including each visible insert copy.

    Skip missing files and unused block definitions.

    Args:
        drawing: The drawing containing `IMAGE` entities.
        drawing_path: Path to the DXF or DWG drawing file.
        resource_dirs: Optional extra directories to search by basename.
        paper: Select the active paper space instead of the model.

    Returns:
        The decoded raster pictures found on disk.

    Raises:
        Error: If an image cannot be decoded or inserts are too deep.
    """
    var out = List[RasterPicture]()
    var instances = attachment_instances(drawing, True, paper)
    for i in range(len(instances)):
        ref instance = instances[i]
        ref entity = instance.entity
        ref frame = entity.attachment.value()
        var loaded = read_raster_picture(
            drawing_path, entity.text, resource_dirs
        )
        if not loaded:
            continue
        var picture = loaded.take()
        picture.inverted = frame.clipped and frame.inverted
        for j in range(len(entity.points)):
            picture.bounds.append(instance.apply(entity.points[j]))
        for corner in range(4):
            var x = frame.scale.x if corner == 1 or corner == 2 else 0.0
            var y = frame.scale.y if corner >= 2 else 0.0
            picture.corners.append(
                instance.apply(
                    v3(
                        frame.origin.x + frame.u.x * x + frame.v.x * y,
                        frame.origin.y + frame.u.y * x + frame.v.y * y,
                        frame.origin.z + frame.u.z * x + frame.v.z * y,
                    )
                )
            )
        out.append(picture^)
    return out^
