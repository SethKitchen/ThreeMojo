# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""3D models of the kinds of cell, for the nutrition figures."""

from extensions.nutrition.needs import (
    CellType,
    FAT_CELL,
    MUSCLE_FIBER,
    NEURON,
    RED_CELL,
)
from geometries.cylinder import cylinder
from geometries.lathe import lathe
from math.vector2 import Vector2
from math.vector3 import Vector3
from render.framebuffer import Color
from std.math import cos, pi, sin, sqrt
from tools._nutrition_figure import Model, Page
from units.si import Length, METER


def muscle_fiber(mut model: Model) raises:
    """Add a piece of a muscle fiber, with its stripes and nuclei.

    Args:
        model: The model to add to.

    Raises:
        Error: If a shape is not valid.
    """
    for i in range(30):
        var dark = i % 2 == 0
        var wide: Float32 = 0.62 if dark else 0.6
        model.add(
            cylinder(
                Length(wide, METER),
                Length(wide, METER),
                Length(0.12, METER),
                48,
            ),
            Color(176, 62, 66) if dark else Color(232, 138, 130),
            Float32(i) * 0.12 - 1.74,
            0,
            0,
            0,
            90,
        )
    for i in range(4):
        var turn = Float32(i) * 0.9 - 0.2
        model.ball(
            Float32(i) * 0.95 - 1.35,
            0.56 * cos(turn),
            0.56 * sin(turn),
            0.17,
            Color(96, 72, 168),
        )


def neuron(mut model: Model) raises:
    """Add a neuron with its branches and a wrapped axon.

    Args:
        model: The model to add to.

    Raises:
        Error: If a shape is not valid.
    """
    var body = Color(232, 178, 92)
    model.ball(-0.9, 0.1, 0, 0.42, body)
    for i in range(7):
        var turn = Float32(i) * 0.62 + 1.25
        var x = -0.9 + 0.95 * cos(turn)
        var y = 0.1 + 0.95 * sin(turn)
        var z = 0.35 * sin(Float32(i) * 2.1)
        model.rod([Vector3(-0.9, 0.1, 0), Vector3(x, y, z)], 0.075, body)
        for side in [-1, 1]:
            var end = turn + 0.38 * Float32(side)
            model.rod(
                [
                    Vector3(x, y, z),
                    Vector3(
                        -0.9 + 1.45 * cos(end), 0.1 + 1.45 * sin(end), z * 1.6
                    ),
                ],
                0.04,
                body,
            )
    model.rod([Vector3(-0.6, 0.05, 0), Vector3(2.0, -0.3, 0)], 0.06, body)
    for i in range(4):
        var x = Float32(i) * 0.52 - 0.15
        model.rod(
            [
                Vector3(x, -0.01 - (x + 0.15) * 0.135, 0),
                Vector3(x + 0.3, -0.05 - (x + 0.15) * 0.135, 0),
            ],
            0.13,
            Color(176, 196, 226),
        )
    for side in [-1, 0, 1]:
        model.rod(
            [
                Vector3(2.0, -0.3, 0),
                Vector3(2.35, -0.3 + 0.3 * Float32(side), 0),
            ],
            0.045,
            body,
        )


def red_cells(mut model: Model) raises:
    """Add three red cells, in the shape that Evans and Fung measured.

    Args:
        model: The model to add to.

    Raises:
        Error: If a shape is not valid.
    """
    var profile = List[Vector2]()
    for i in range(41):
        # From the center of the lower face, around the rim, to the center
        # of the upper one. The radius is 3.91 micrometers.
        var turn = Float32(i) / 40 * Float32(pi) - Float32(pi) / 2
        var r = max(cos(turn), 0.0)
        var half = (
            0.5 * abs(sin(turn)) * (0.81 + 7.83 * r * r - 4.39 * r * r * r * r)
        ) / 3.91
        var side: Float32 = -0.95 if i < 20 else 0.95
        profile.append(Vector2(r * 0.95, half * side))
    var red = Color(198, 40, 44)
    model.add(lathe(profile, 48), red, -0.75, 0.3, 0, 62, 18)
    model.add(lathe(profile, 48), red, 1.0, 0.45, -0.6, 25, -35)
    model.add(lathe(profile, 48), red, 0.35, -0.65, 0.5, 80, -12)


def liver_cell(mut model: Model) raises:
    """Add a liver cell, cut open to show the nucleus and the fuel.

    Args:
        model: The model to add to.

    Raises:
        Error: If a shape is not valid.
    """
    model.ball(0.05, 0.05, 0, 0.42, Color(96, 72, 168))
    for i in range(16):
        var height = Float32(i) / 15 * 1.6 - 0.8
        var turn = Float32(i) * 2.4
        var radius = sqrt(1 - height * height) * 0.82
        var x = radius * cos(turn)
        var z = radius * sin(turn)
        if i % 3 == 0:
            model.ball(x, height, z, 0.13, Color(244, 214, 110))
        else:
            model.rod(
                [
                    Vector3(x - 0.1, height, z),
                    Vector3(x + 0.1, height + 0.08, z),
                ],
                0.075,
                Color(226, 110, 60),
            )
    model.ball(0, 0, 0, 1.15, Color(196, 128, 96), 0.3)


def fat_cell(mut model: Model) raises:
    """Add a fat cell: one drop of fat, with the nucleus pushed aside.

    Args:
        model: The model to add to.

    Raises:
        Error: If a shape is not valid.
    """
    model.ball(0, 0, 0, 1.1, Color(244, 208, 96))
    model.ball(0.82, 0.62, 0.5, 0.24, Color(96, 72, 168))


def draw_cell(
    mut page: Page, cell: CellType, x: Int, y: Int, width: Int, height: Int
) raises:
    """Render a cell of a kind on a card.

    Args:
        page: The page.
        cell: The kind of cell.
        x: The left of the picture, in pixels.
        y: The top.
        width: The width.
        height: The height.

    Raises:
        Error: If the scene cannot be rendered.
    """
    var model = Model()
    var eye = Vector3(1, 1.2, 4.8)
    if cell == MUSCLE_FIBER:
        muscle_fiber(model)
        eye = Vector3(2.6, 2.2, 6.6)
    elif cell == NEURON:
        neuron(model)
        eye = Vector3(0.4, 0.6, 7.2)
    elif cell == RED_CELL:
        red_cells(model)
        eye = Vector3(0, 0.5, 6.4)
    elif cell == FAT_CELL:
        fat_cell(model)
    else:
        liver_cell(model)
    model.draw(page, x, y, width, height, eye)
