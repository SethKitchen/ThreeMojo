# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Where every gram of 10 g of spinach goes.

    mojo run --num-threads 1 -I . examples/food_fate.mojo [path.png]

The page is Cell needs and digestion. The top bar is the whole portion, and
most of it is water. The flow below enlarges the dry part. The gut splits it,
cells burn it with oxygen, and the products leave by the breath, the urine
and the stool. A ribbon is as wide as its mass. The bars at the bottom give
the glucose from 10 g of some foods.
"""

from extensions.nutrition.digestion import (
    APPLE,
    LENTILS,
    OLIVE_OIL,
    SPINACH,
    WHOLE_WHEAT_BREAD,
    composition,
    digest,
)
from extensions.nutrition.foods import GRAM64
from extensions.visual.overlay import (
    CENTER,
    RIGHT,
    fill_polygons,
    fill_rect,
)
from math.vector3 import Vector3
from render.framebuffer import Color
from tools._chemistry_figure import GRID, MUTED, SURFACE, TEXT, write_figure
from tools._example_output import example_destination
from tools._nutrition_figure import Model, Page, amount
from units.si import Mass64

comptime DEFAULT_OUTPUT = "out/food-fate.png"
comptime WIDTH = 1660
comptime HEIGHT = 1170
# Pixels for each gram of the enlarged flow.
comptime SCALE = 270.0
comptime EATEN = 180.0
comptime SPLIT = 560.0
comptime BURN = 940.0
comptime LEAVE = 1250.0
comptime BLOCK = 22.0
comptime FLOW_TOP = 330.0

comptime STARCH_COLOR = Color(201, 133, 0)
comptime FIBER_COLOR = Color(120, 160, 70)
comptime PROTEIN_COLOR = Color(213, 81, 129)
comptime FAT_COLOR = Color(144, 133, 233)
comptime MINERAL_COLOR = Color(150, 150, 145)
comptime WATER_COLOR = Color(57, 135, 229)
comptime STOOL_COLOR = Color(140, 98, 62)
comptime OXYGEN_COLOR = Color(210, 72, 58)
comptime GAS_COLOR = Color(170, 176, 190)


def _ribbon(
    mut page: Page,
    x0: Float64,
    y0: Float64,
    x1: Float64,
    y1: Float64,
    height: Float64,
    color: Color,
) raises:
    """Draw a flow of one height from one block to another."""
    var top = List[Tuple[Float64, Float64]]()
    var low = List[Tuple[Float64, Float64]]()
    for i in range(33):
        var t = Float64(i) / 32
        var ease = t * t * (3 - 2 * t)
        var x = x0 + (x1 - x0) * t
        var y = y0 + (y1 - y0) * ease
        top.append((x, y))
        low.append((x, y + height))
    low.reverse()
    top.extend(low^)
    var rings = List[List[Tuple[Float64, Float64]]]()
    rings.append(top^)
    fill_polygons(page.frame, rings, color, 0.45)


def _block(
    mut page: Page, x: Float64, y: Float64, height: Float64, color: Color
) raises:
    """Draw one block of the flow."""
    fill_rect(page.frame, x, y, x + BLOCK, y + height, color)


@fieldwise_init
struct _Tag(ImplicitlyCopyable):
    """A name and a mass beside a block, written over the ribbons."""

    var name: String
    var mass: Mass64
    var x: Float64
    var y: Float64


def _molecule(
    mut page: Page, atoms: List[List[Float32]], x: Int, y: Int
) raises:
    """Render balls for atoms, each with x, y, z, radius and a color index."""
    var model = Model()
    var colors: List[Color] = [
        Color(235, 235, 235),
        Color(70, 70, 74),
        Color(214, 48, 40),
        Color(60, 90, 220),
    ]
    for atom in atoms:
        model.ball(atom[0], atom[1], atom[2], atom[3], colors[Int(atom[4])])
    model.draw(page, x, y, 84, 64, Vector3(0.6, 0.9, 6.6), SURFACE)


def _step(
    mut page: Page, text: String, x: Float64, y: Float64
) raises -> Float64:
    """Write the name of a reaction, and return where the reaction starts."""
    page.write(text, x, y, 17, MUTED)
    return x + page.font.text_width(text, 17) + 12


def _glucose_bars(mut page: Page, top: Float64) raises:
    """Draw the glucose from 10 g of each food."""
    page.write("Glucose from 10 g of each food", 24, top, 22)
    var y = top + 32
    for food in [SPINACH, APPLE, LENTILS, WHOLE_WHEAT_BREAD, OLIVE_OIL]:
        var fate = digest(food, Mass64(10, GRAM64))
        var share = fate.glucose_share()
        page.write(composition(food).name, 230, y, 17, TEXT, RIGHT)
        fill_rect(page.frame, 245, y - 14, 245 + 900, y + 3, GRID)
        fill_rect(
            page.frame, 245, y - 14, 245 + 900 * share, y + 3, STARCH_COLOR
        )
        var tenths = Int(round(share * 1000))
        page.write(
            String(tenths // 10, ".", tenths % 10, "% becomes glucose"),
            1160,
            y,
            17,
        )
        y += 28


def main() raises:
    var destination = example_destination(String(DEFAULT_OUTPUT))
    var page = Page(WIDTH, HEIGHT)
    var parts = composition(SPINACH)
    var eaten = Mass64(10, GRAM64)
    var fate = digest(SPINACH, eaten)
    page.write("Where 10 g of raw spinach goes", 24, 48, 36)
    page.write(
        (
            "The portion has a full balance: every gram that enters leaves."
            " The model burns all that the gut absorbs."
        ),
        24,
        78,
        18,
        MUTED,
    )
    # The whole portion.
    var wide = Float64(WIDTH) - 48
    var wet = parts.water / 100
    fill_rect(page.frame, 24, 104, 24 + wide * wet, 170, WATER_COLOR)
    fill_rect(page.frame, 24 + wide * wet, 104, 24 + wide, 170, FIBER_COLOR)
    page.write(
        String(
            "water, ",
            amount(fate.food_water),
            ": the gut absorbs it, and it leaves as urine, sweat and breath",
        ),
        44,
        145,
        22,
    )
    var dry = Mass64(eaten.value - fate.food_water.value)
    page.write(
        String("dry, ", amount(dry)),
        24 + wide * (1 + wet) / 2,
        145,
        20,
        TEXT,
        CENTER,
    )
    # Two lines open the dry part out to the flow.
    page.write("The dry part, enlarged", 24, 222, 24)
    page.write("in the leaf", EATEN + 11, 262, 17, MUTED, CENTER)
    page.write("after the gut", SPLIT + 11, 262, 17, MUTED, CENTER)
    page.write("burned in cells", BURN + 11, 262, 17, MUTED, CENTER)
    page.write("how it leaves", LEAVE + 11, 262, 17, MUTED, CENTER)
    # What the leaf holds: absorbed part, then the part that stays behind.
    var unit = eaten.value / 100
    var made = 180.156 / 162.141
    var starch = parts.starch() * unit * 0.97
    var sugar = parts.sugars * unit * 0.97
    var names: List[String] = ["starch and sugar", "fiber", "protein", "fat"]
    var holds: List[Float64] = [
        (parts.starch() + parts.sugars) * unit,
        parts.fiber * unit,
        parts.protein * unit,
        parts.fat * unit,
    ]
    var kept: List[Float64] = [
        starch + sugar,
        fate.fermented_fiber.value,
        fate.amino_acids.value,
        fate.fatty_acids.value,
    ]
    var forms: List[String] = [
        "glucose",
        "short-chain fatty acids",
        "amino acids",
        "fatty acids",
    ]
    var shown: List[Float64] = [
        starch * made + sugar,
        kept[1],
        kept[2],
        kept[3],
    ]
    var colors: List[Color] = [
        STARCH_COLOR,
        FIBER_COLOR,
        PROTEIN_COLOR,
        FAT_COLOR,
    ]
    var gram = SCALE * 1000
    var tags = List[_Tag]()
    var burned = fate.oxygen.value
    for part in kept:
        burned += part
    var y = FLOW_TOP
    var split_y = FLOW_TOP - 40
    var burn_y = FLOW_TOP - 20
    var burn_top = burn_y
    var stool_y = FLOW_TOP + 410
    var stool_top = stool_y
    for i in range(4):
        var whole = holds[i] * gram
        var good = kept[i] * gram
        _block(page, EATEN, y, whole, colors[i])
        page.write(names[i], EATEN - 10, y + whole / 2 - 2, 17, TEXT, RIGHT)
        page.write(
            amount(Mass64(holds[i])),
            EATEN - 10,
            y + whole / 2 + 17,
            16,
            MUTED,
            RIGHT,
        )
        _ribbon(page, EATEN + BLOCK, y, SPLIT, split_y, good, colors[i])
        _block(page, SPLIT, split_y, good, colors[i])
        tags.append(
            _Tag(
                forms[i],
                Mass64(shown[i]),
                SPLIT + BLOCK + 10,
                split_y + good / 2 - 4,
            )
        )
        _ribbon(page, SPLIT + BLOCK, split_y, BURN, burn_y, good, colors[i])
        _ribbon(
            page,
            EATEN + BLOCK,
            y + good,
            LEAVE,
            stool_y,
            whole - good,
            STOOL_COLOR,
        )
        y += whole + 34
        split_y += good + 46
        burn_y += good
        stool_y += whole - good
    # Oxygen joins from below.
    var air = fate.oxygen.value * gram
    _block(page, SPLIT, split_y + 6, air, OXYGEN_COLOR)
    tags.append(
        _Tag(
            "oxygen from the air",
            fate.oxygen,
            SPLIT + BLOCK + 10,
            split_y + 6 + air / 2 - 4,
        )
    )
    _ribbon(page, SPLIT + BLOCK, split_y + 6, BURN, burn_y, air, OXYGEN_COLOR)
    _block(page, BURN, burn_top, burned * gram, TEXT)
    # The ash goes past the fire.
    var ash = fate.minerals.value * gram
    var ash_y = stool_top + fate.stool.value * gram + 58
    _block(page, EATEN, y, ash, MINERAL_COLOR)
    page.write("minerals", EATEN - 10, y + ash / 2 - 2, 17, TEXT, RIGHT)
    page.write(
        amount(fate.minerals), EATEN - 10, y + ash / 2 + 17, 16, MUTED, RIGHT
    )
    _ribbon(page, EATEN + BLOCK, y, LEAVE, ash_y, ash, MINERAL_COLOR)
    _block(page, LEAVE, ash_y, ash, MINERAL_COLOR)
    tags.append(
        _Tag(
            "minerals, in urine and stool",
            fate.minerals,
            LEAVE + BLOCK + 10,
            ash_y + ash / 2 - 4,
        )
    )
    _block(page, LEAVE, stool_top, fate.stool.value * gram, STOOL_COLOR)
    tags.append(
        _Tag(
            "undigested solids, in the stool",
            fate.stool,
            LEAVE + BLOCK + 10,
            stool_top + fate.stool.value * gram / 2 - 4,
        )
    )
    # What the fire makes.
    var from_y = burn_top
    var to_y = FLOW_TOP - 50
    var products: List[Mass64] = [
        fate.carbon_dioxide,
        fate.made_water,
        Mass64(fate.urea.value + fate.sulfate.value),
    ]
    var exits: List[String] = [
        "carbon dioxide, in the breath",
        "new water, in all of them",
        "urea and sulfate, in the urine",
    ]
    var paints: List[Color] = [GAS_COLOR, WATER_COLOR, PROTEIN_COLOR]
    var shapes: List[List[List[Float32]]] = [
        [[-0.95, 0, 0, 0.62, 2], [0, 0, 0, 0.7, 1], [0.95, 0, 0, 0.62, 2]],
        [
            [0, 0.2, 0, 0.72, 2],
            [-0.62, -0.32, 0.1, 0.44, 0],
            [0.62, -0.32, 0.1, 0.44, 0],
        ],
        [
            [0, 0.1, 0, 0.62, 1],
            [0, 0.98, 0, 0.56, 2],
            [-0.85, -0.42, 0, 0.58, 3],
            [0.85, -0.42, 0, 0.58, 3],
            [-1.4, 0, 0.1, 0.34, 0],
            [1.4, 0, 0.1, 0.34, 0],
            [-0.85, -1.05, 0.1, 0.34, 0],
            [0.85, -1.05, 0.1, 0.34, 0],
        ],
    ]
    for i in range(3):
        var tall = products[i].value * gram
        _ribbon(page, BURN + BLOCK, from_y, LEAVE, to_y, tall, paints[i])
        _block(page, LEAVE, to_y, tall, paints[i])
        var middle = to_y + tall / 2
        tags.append(_Tag(exits[i], products[i], LEAVE + BLOCK + 10, middle - 4))
        _molecule(page, shapes[i], 1552, Int(middle) - 34)
        from_y += tall
        to_y += tall + 42
    for tag in tags:
        page.write(tag.name, tag.x, tag.y, 17)
        page.write(amount(tag.mass), tag.x, tag.y + 20, 16, TEXT)
    # The reactions.
    var x = _step(page, "1. An enzyme cuts starch:", 24, 930)
    x = page.reaction("C6H10O5 + H2O = C6H12O6", x, 930, 18) + 50
    x = _step(page, "2. Cells burn the glucose:", x, 930)
    _ = page.reaction("C6H12O6 + 6 O2 = 6 CO2 + 6 H2O", x, 930, 18)
    x = _step(page, "3. The liver packs the nitrogen:", 24, 960)
    x = page.reaction("2 NH3 + CO2 = CH4N2O + H2O", x, 960, 18) + 50
    page.write(
        (
            "Most of the carbon leaves by the breath, and not by the urine or"
            " the stool."
        ),
        x,
        960,
        17,
    )
    _glucose_bars(page, 1010)
    write_figure(page.frame, destination)
