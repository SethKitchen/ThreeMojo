# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""The parts that the nutrition figures share: text, numbers and 3D models.

A figure is a dark page with cards. `Page` holds the frame and the font.
`Model` collects balls and rods, and renders them on a card.
"""

from core.assets import Assets
from core.object3d import Object3D
from core.scene import Scene
from extensions.nutrition.foods import GRAM64
from extensions.visual.overlay import (
    CENTER,
    LEFT,
    Overlay,
    RIGHT,
    fill_rect,
    stroke_line,
)
from geometries.sphere import sphere
from geometries.tube import tube
from materials.material import (
    standard_material,
)
from math.vector3 import Vector3
from objects.mesh import Mesh
from core.buffer_geometry import BufferGeometry
from render.framebuffer import Color, Framebuffer
from tools._chemistry_figure import MUTED, SURFACE, TEXT
from tools._example_output import (
    blit,
    fill_and_key,
    gallery_camera,
    gallery_renderer,
)
from units.si import Angle, DEGREE, Length, METER, Mass64

comptime FONT = "assets/fonts/barlow/BarlowSemiCondensed-SemiBold.ttf"
comptime CARD = Color(38, 38, 36)


struct Page(Movable):
    """A figure, with its font."""

    var frame: Framebuffer
    var font: Overlay

    def __init__(out self, width: Int, height: Int) raises:
        """Create an empty dark page.

        Args:
            width: The width, in pixels.
            height: The height, in pixels.

        Raises:
            Error: If the font cannot be read.
        """
        self.frame = Framebuffer(width, height, SURFACE)
        self.font = Overlay.from_ttf(FONT)

    def write(
        mut self,
        text: String,
        x: Float64,
        y: Float64,
        size: Float64 = 17,
        color: Color = TEXT,
        anchor: Int = LEFT,
    ) raises:
        """Write one line of text.

        Args:
            text: The text.
            x: Where the anchor goes.
            y: The baseline.
            size: The em size, in pixels.
            color: The color.
            anchor: LEFT, CENTER or RIGHT.

        Raises:
            Error: If the font lacks a glyph.
        """
        self.font.text(self.frame, text, x, y, size, color, anchor)

    def wrap(
        mut self,
        text: String,
        x: Float64,
        y: Float64,
        width: Float64,
        size: Float64 = 15,
        color: Color = MUTED,
    ) raises -> Float64:
        """Write text on as many lines as it needs.

        Args:
            text: The text.
            x: The left.
            y: The first baseline.
            width: The largest width of a line.
            size: The em size, in pixels.
            color: The color.

        Returns:
            The baseline after the last line.

        Raises:
            Error: If the font lacks a glyph.
        """
        var line = String()
        var base = y
        for word in text.split(" "):
            var longer = String(line, " ", word) if line else String(word)
            if line and self.font.text_width(longer, size) > width:
                self.write(line, x, base, size, color)
                base += size * 1.25
                line = String(word)
            else:
                line = longer^
        self.write(line, x, base, size, color)
        return base + size * 1.25

    def reaction(
        mut self,
        text: String,
        x: Float64,
        y: Float64,
        size: Float64 = 17,
        color: Color = TEXT,
    ) raises -> Float64:
        """Write a chemical equation, with its counts of atoms set low.

        A digit after a letter counts atoms. The sign `=` becomes an arrow.

        Args:
            text: The equation, as in `6 CO2 + 6 H2O`.
            x: The left.
            y: The baseline.
            size: The em size, in pixels.
            color: The color.

        Returns:
            The right end of the equation.

        Raises:
            Error: If the font lacks a glyph.
        """
        var at = x
        var before = String(" ")
        for piece in text.codepoint_slices():
            var letter = String(piece)
            if letter == " ":
                at += size * 0.2
            elif letter == "=":
                var y0 = y - size * 0.32
                stroke_line(self.frame, at, y0, at + size, y0, 1.6, color)
                stroke_line(
                    self.frame,
                    at + size * 0.7,
                    y0 - 4,
                    at + size,
                    y0,
                    1.6,
                    color,
                )
                stroke_line(
                    self.frame,
                    at + size * 0.7,
                    y0 + 4,
                    at + size,
                    y0,
                    1.6,
                    color,
                )
                at += size * 1.05
            else:
                var digit = letter >= "0" and letter <= "9"
                var low = digit and (before >= "A" or before == ")")
                # A run of digits stays low.
                var em = size * 0.68 if low else size
                var base = y + size * 0.16 if low else y
                self.write(letter, at, base, em, color)
                at += self.font.text_width(letter, em) + size * 0.055
                if low:
                    continue
            before = letter^
        return at


def amount(mass: Mass64) -> String:
    """Return a mass with two figures and a fitting unit.

    Args:
        mass: The mass.

    Returns:
        The text, from femtograms to kilograms.
    """
    var grams = mass.to(GRAM64)
    var units: List[String] = ["kg", "g", "mg", "µg", "ng", "pg", "fg"]
    var value = grams / 1000
    var unit = 0
    while value < 0.995 and unit < 6:
        value *= 1000
        unit += 1
    return String(short(value), " ", units[unit])


def short(value: Float64) -> String:
    """Return a number with one decimal below 10, and none above.

    Args:
        value: The number, 0 or more.

    Returns:
        The text.
    """
    if value >= 9.95:
        return String(Int(round(value)))
    var tenths = Int(round(value * 10))
    if tenths % 10 == 0:
        return String(tenths // 10)
    return String(tenths // 10, ".", tenths % 10)


struct Model(Movable):
    """Balls, rods and other meshes, lit and ready to render."""

    var assets: Assets
    var scene: Scene

    def __init__(out self) raises:
        """Create an empty scene with a lamp.

        Raises:
            Error: If a light cannot be added.
        """
        self.assets = Assets()
        self.scene = Scene()
        fill_and_key(
            self.scene,
            2,
            4,
            5,
            Color(210, 222, 255),
            0.9,
            Color(255, 244, 230),
            2.6,
        )

    def add(
        mut self,
        var geometry: BufferGeometry,
        color: Color,
        x: Float32,
        y: Float32,
        z: Float32,
        tilt: Float32 = 0,
        turn: Float32 = 0,
        opacity: Float32 = 1,
    ) raises:
        """Add a mesh.

        Args:
            geometry: The shape.
            color: The color.
            x: The x of its center, in meters.
            y: The y.
            z: The z.
            tilt: The turn about x, in degrees.
            turn: The turn about z, in degrees.
            opacity: 1 for a solid.

        Raises:
            Error: If the material is not valid.
        """
        var node = Object3D()
        node.set_position(x, y, z)
        node.set_euler(
            Angle(tilt, DEGREE), Angle(0, DEGREE), Angle(turn, DEGREE)
        )
        var material = standard_material(
            color, roughness=0.55, opacity=opacity, transparent=opacity < 1
        )
        var shape = self.assets.geometries.add(geometry^)
        var paint = self.assets.materials.add(material)
        self.scene.add_mesh(Mesh(shape, paint, self.scene.add(node^)))

    def ball(
        mut self,
        x: Float32,
        y: Float32,
        z: Float32,
        radius: Float32,
        color: Color,
        opacity: Float32 = 1,
    ) raises:
        """Add a ball.

        Args:
            x: The x of its center.
            y: The y.
            z: The z.
            radius: The radius, in meters.
            color: The color.
            opacity: 1 for a solid.

        Raises:
            Error: If the radius is not positive.
        """
        self.add(
            sphere(Length(radius, METER), 40, 24), color, x, y, z, 0, 0, opacity
        )

    def rod(
        mut self, path: List[Vector3], radius: Float32, color: Color
    ) raises:
        """Add a round rod along a path, with round ends.

        Args:
            path: The points of the path.
            radius: The radius, in meters.
            color: The color.

        Raises:
            Error: If the path is not valid.
        """
        self.add(tube(path, Length(radius, METER), 16, False), color, 0, 0, 0)
        var last = path[len(path) - 1]
        self.ball(path[0].x, path[0].y, path[0].z, radius, color)
        self.ball(last.x, last.y, last.z, radius, color)

    def draw(
        mut self,
        mut page: Page,
        x: Int,
        y: Int,
        width: Int,
        height: Int,
        eye: Vector3,
        background: Color = CARD,
    ) raises:
        """Render the scene and put it on a page.

        Args:
            page: The page.
            x: The left of the picture, in pixels.
            y: The top.
            width: The width.
            height: The height.
            eye: Where the camera stands. It looks at the origin.
            background: The color behind the model.

        Raises:
            Error: If the scene cannot be rendered.
        """
        var renderer = gallery_renderer(width, height, background)
        var camera = gallery_camera(width, height, eye, Vector3(0, 0, 0))
        self.scene.update()
        blit(page.frame, renderer.render(self.scene, self.assets, camera), x, y)


def card(
    mut page: Page, x0: Float64, y0: Float64, x1: Float64, y1: Float64
) raises:
    """Draw the background of a card.

    Args:
        page: The page.
        x0: The left.
        y0: The top.
        x1: The right.
        y1: The bottom.

    Raises:
        Error: If the rectangle cannot be drawn.
    """
    fill_rect(page.frame, x0, y0, x1, y1, CARD)
