# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""The 40 molecules that a cell holds, for five kinds of cell.

    mojo run --num-threads 1 -I . examples/cell_molecules.mojo [path.png]

The page is Molecules in a cell. Each row is a molecule and each column a kind
of cell. The number is the mass in one cell. A brighter box holds more of the
molecule in each gram of the tissue than the other cells do. The last columns
give what a man must eat in a day, and how many days of that the five kinds of
cell hold together.
"""

from extensions.nutrition.molecules import (
    MOLECULES,
    Molecule,
    atp_turnover,
    body_requirement,
    holds,
    molecule_job,
    molecule_name,
    oxygen_use,
    stock,
)
from extensions.nutrition.needs import CELL_TYPES, CellType, cell_tissue
from extensions.visual.overlay import CENTER, RIGHT, fill_rect
from render.framebuffer import Color
from tools._chemistry_figure import MUTED, TEXT, series, write_figure
from tools._example_output import example_destination
from tools._nutrition_cells import draw_cell
from tools._nutrition_figure import CARD, Page, amount, card, short
from units.si import Mass64

comptime DEFAULT_OUTPUT = "out/cell-molecules.png"
comptime WIDTH = 1760
comptime HEIGHT = 1904
comptime TOP = 300.0
comptime ROW = 34.0
# The left of the cells, and the width of one.
comptime CELLS = 640.0
comptime WIDE = 154.0
comptime EAT = 1540.0
comptime DAYS = 1716.0


def _group(row: Int) -> Int:
    """Return the group of a molecule, which sets its color."""
    var ends: List[Int] = [3, 12, 17, 27]
    for i in range(len(ends)):
        if row < ends[i]:
            return i
    return len(ends)


def _head(mut page: Page) raises:
    """Draw the cells above their columns."""
    for i in range(CELL_TYPES):
        var cell = CellType(i)
        var tissue = cell_tissue(cell)
        var left = CELLS + WIDE * Float64(i)
        card(page, left, 104, left + WIDE - 6, TOP - 8)
        draw_cell(page, cell, Int(left) + 6, 110, 136, 104)
        var middle = left + WIDE / 2 - 3
        page.write(tissue.name, middle, 236, 19, TEXT, CENTER)
        var size = Mass64(tissue.tissue.value / tissue.count)
        page.write(
            String("one: ", amount(size)), middle, 258, 15, MUTED, CENTER
        )
        page.write(
            String("all: ", amount(tissue.tissue)),
            middle,
            277,
            15,
            MUTED,
            CENTER,
        )


def _row(mut page: Page, molecule: Molecule, y: Float64) raises:
    """Write one molecule."""
    var paint = series(_group(molecule.value))
    card(page, 24, y, CELLS - 6, y + ROW - 4)
    fill_rect(page.frame, 24, y, 30, y + ROW - 4, paint)
    page.write(molecule_name(molecule), 42, y + 21, 18)
    page.write(molecule_job(molecule), 300, y + 21, 16, MUTED)
    var shares = List[Float64]()
    var most = 0.0
    var total = 0.0
    for i in range(CELL_TYPES):
        var tissue = cell_tissue(CellType(i))
        var all = stock(CellType(i), molecule)
        var share = -1.0
        if all:
            share = all.value().value / tissue.tissue.value
            total += all.value().value
        most = max(most, share)
        shares.append(share)
    for i in range(CELL_TYPES):
        var left = CELLS + WIDE * Float64(i)
        var middle = left + WIDE / 2 - 3
        if shares[i] < 0:
            card(page, left, y, left + WIDE - 6, y + ROW - 4)
            page.write("no number", middle, y + 21, 14, MUTED, CENTER)
            continue
        var t = Float32(0.62 * shares[i] / most)
        var box = Color(
            UInt8(Float32(CARD.r) * (1 - t) + Float32(paint.r) * t),
            UInt8(Float32(CARD.g) * (1 - t) + Float32(paint.g) * t),
            UInt8(Float32(CARD.b) * (1 - t) + Float32(paint.b) * t),
        )
        fill_rect(page.frame, left, y, left + WIDE - 6, y + ROW - 4, box)
        var one = holds(CellType(i), molecule).value()
        if one.value == 0:
            page.write("none found", middle, y + 21, 15, MUTED, CENTER)
        else:
            page.write(amount(one), middle, y + 22, 20, TEXT, CENTER)
    var need = body_requirement(molecule)
    if not need:
        page.write("the body makes it", DAYS, y + 21, 16, MUTED, RIGHT)
        return
    page.write(amount(need.value()), EAT, y + 22, 20, TEXT, RIGHT)
    page.write(short(total / need.value().value), DAYS, y + 22, 20, TEXT, RIGHT)


def _flow(
    mut page: Page, name: String, job: String, atp: Bool, y: Float64
) raises:
    """Write a molecule that flows through the cell in a day."""
    card(page, 24, y, CELLS - 6, y + ROW - 4)
    page.write(name, 42, y + 21, 18)
    page.write(job, 300, y + 21, 16, MUTED)
    var total = 0.0
    for i in range(CELL_TYPES):
        var cell = CellType(i)
        var one = atp_turnover(cell) if atp else oxygen_use(cell)
        total += one.value * cell_tissue(cell).count
        var left = CELLS + WIDE * Float64(i)
        card(page, left, y, left + WIDE - 6, y + ROW - 4)
        page.write(
            "none" if one.value == 0 else amount(one),
            left + WIDE / 2 - 3,
            y + 22,
            20,
            TEXT,
            CENTER,
        )
    page.write(
        String(amount(Mass64(total)), " in these cells"),
        DAYS,
        y + 22,
        18,
        TEXT,
        RIGHT,
    )


def main() raises:
    var destination = example_destination(String(DEFAULT_OUTPUT))
    var page = Page(WIDTH, HEIGHT)
    page.write("What is inside one cell: 40 molecules", 24, 50, 36)
    page.write(
        (
            "The mass in one cell. The brighter the box, the richer that"
            " tissue is in the molecule."
        ),
        24,
        80,
        18,
        MUTED,
    )
    var names: List[String] = [
        "the bulk",
        "amino acids that you must eat",
        "fats and cholesterol",
        "minerals",
        "vitamins",
    ]
    for i in range(len(names)):
        var y = 128 + 32 * Float64(i)
        fill_rect(page.frame, 42, y - 14, 58, y + 2, series(i))
        page.write(names[i], 68, y, 18)
    page.write("eat in a day", EAT, 258, 16, MUTED, RIGHT)
    page.write("days of food", DAYS, 239, 16, MUTED, RIGHT)
    page.write("in these cells", DAYS, 258, 16, MUTED, RIGHT)
    _head(page)
    for i in range(MOLECULES):
        _row(page, Molecule(i), TOP + ROW * Float64(i))
    var y = TOP + ROW * Float64(MOLECULES) + 40
    page.write("And two that never stop: used in one day of rest", 24, y, 24)
    _flow(page, "oxygen", "burns the fuel", False, y + 14)
    _flow(page, "ATP", "pays for all the work of a cell", True, y + 48)
    var notes: List[String] = [
        (
            "A cell keeps most of these molecules and uses them again. No study"
            " gives the daily use of a vitamin by one cell, so this figure"
            " shows what the cell holds."
        ),
        (
            "Few human tissues have a full table. Muscle and fat are those of"
            " cattle, brain and liver those of pigs (USDA). The neuron counts"
            " the whole brain with its support cells. Red cells are human."
        ),
        (
            "Not here, because the table has no value: iodine, chloride,"
            " biotin, molybdenum and chromium."
        ),
    ]
    y += 112
    for note in notes:
        y = page.wrap(note, 24, y, Float64(WIDTH) - 60, 17, MUTED) + 4
    write_figure(page.frame, destination)
