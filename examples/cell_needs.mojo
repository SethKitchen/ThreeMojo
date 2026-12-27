# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""From the needs of one cell to the food on a plate.

    mojo run --num-threads 1 -I . examples/cell_needs.mojo [path.png]

The page is Cell needs and digestion. Each card is a kind of cell, with the
molecules that it needs. A line gives the mass for one cell in a day, the
extra of a hard day, the reaction, and the mass for all of those cells. A dot
tells how each number is known. The next panel gives what food must bring for
the whole body, and what too little and too much do. The last panel gives the
foods that `plan_plate` finds for those needs.
"""

from extensions.humanoid.sex import MALE
from extensions.nutrition.digestion import Food, composition
from extensions.nutrition.foods import (
    GRAM64,
    KILOJOULE64,
    optimal_diet,
    typical_western_diet,
)
from extensions.nutrition.life_table import us_life_table
from extensions.nutrition.longevity import ChangeModel, years_gained
from extensions.nutrition.needs import (
    CELL_TYPES,
    CellType,
    DERIVED,
    DayNeeds,
    Evidence,
    Exercise,
    IRON,
    MEASURED,
    MUSCLE_FIBER,
    NEURON,
    NUTRIENTS,
    Nutrient,
    RED_CELL,
    SWEAT_SODIUM,
    body_need,
    cell_need,
    cell_nutrients,
    cell_tissue,
    daily_intake,
    day_needs,
    evidence_name,
    excess,
    exercise_need,
    shortage,
)
from extensions.nutrition.requirements import (
    all_micronutrients,
    requirement,
)
from extensions.nutrition.plate import (
    FEWEST_GRAMS,
    LONGEST_LIFE,
    Plate,
    plan_plate,
    long_life_foods,
)
from extensions.visual.overlay import CENTER, RIGHT, fill_disc, fill_rect
from geometries.cylinder import cylinder
from geometries.lathe import lathe
from math.vector2 import Vector2
from math.vector3 import Vector3
from render.framebuffer import Color
from std.math import cos, pi, sin, sqrt
from tools._chemistry_figure import MUTED, TEXT, series, write_figure
from tools._example_output import example_destination
from tools._nutrition_figure import (
    Model,
    Page,
    amount,
    card,
    short,
)
from units.si import DAY64, Duration64, Length, METER, Mass64, YEAR64

comptime DEFAULT_OUTPUT = "out/cell-needs.png"
comptime WIDTH = 1680
comptime HEIGHT = 2240
comptime TOP = 146.0
comptime LINE = 72.0
# The left of each column.
comptime NEED = 250.0
comptime EXTRA = 520.0
comptime USE = 760.0
comptime TOTAL = 1270.0


def _paint(nutrient: Nutrient) -> Color:
    """Return the color of a nutrient."""
    return series([0, 3, 4, 1, 2][nutrient.value])


def _name(nutrient: Nutrient) -> String:
    """Return the name of a nutrient."""
    var names: List[String] = [
        "water",
        "glucose",
        "amino acids",
        "iron",
        "DHA (omega-3)",
    ]
    return names[nutrient.value]


def _mark(evidence: Evidence) -> Color:
    """Return the color of a kind of evidence."""
    if evidence == MEASURED:
        return Color(120, 200, 120)
    return Color(235, 200, 90)


def _fiber(mut model: Model) raises:
    """Add a piece of a muscle fiber, with its stripes and nuclei."""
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


def _neuron(mut model: Model) raises:
    """Add a neuron with its branches and a wrapped axon."""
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


def _red_cells(mut model: Model) raises:
    """Add three red cells, in the shape that Evans and Fung measured."""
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


def _liver_cell(mut model: Model) raises:
    """Add a liver cell, cut open to show the nucleus and the fuel."""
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


def _times(count: Float64) -> String:
    """Return a count in words."""
    if count >= 1e12:
        return String(short(count / 1e12), " trillion")
    if count >= 1e9:
        return String(short(count / 1e9), " billion")
    return String(short(count / 1e6), " million")


def _line(
    mut page: Page,
    cell: CellType,
    nutrient: Nutrient,
    day: Exercise,
    y: Float64,
) raises:
    """Write one molecule of one cell, from the need to the body."""
    var need = cell_need(cell, nutrient)
    var paint = _paint(nutrient)
    fill_rect(page.frame, NEED - 16, y, NEED - 11, y + LINE - 14, paint)
    page.write(_name(nutrient), NEED, y + 14, 16, paint)
    page.write(amount(need.amount), NEED, y + 47, 29)
    fill_disc(page.frame, NEED + 130, y + 40, 5, _mark(need.evidence))
    page.write(evidence_name(need.evidence), NEED + 141, y + 46, 15, MUTED)
    var more = exercise_need(cell, nutrient, day)
    if more.value > 0:
        page.write(String("+ ", amount(more)), EXTRA, y + 27, 23)
        var all = Mass64(more.value * cell_tissue(cell).count)
        page.write(String(amount(all), " in all"), EXTRA, y + 48, 15, MUTED)
    else:
        page.write("no extra", EXTRA, y + 34, 17, MUTED)
    _ = page.reaction(need.reaction, USE, y + 24, 18)
    page.write(need.use, USE, y + 48, 16, MUTED)
    page.write(amount(body_need(cell, nutrient)), TOTAL, y + 40, 29)
    if nutrient == IRON:
        page.write("90% from old red cells", TOTAL + 120, y + 38, 16, MUTED)
    elif nutrient.value == 2:
        page.write("most from old protein", TOTAL + 120, y + 38, 16, MUTED)


def _cell_card(
    mut page: Page, cell: CellType, day: Exercise, top: Float64
) raises -> Float64:
    """Draw the card of a cell, and return the top of the next."""
    var nutrients = cell_nutrients(cell)
    var tall = LINE * Float64(len(nutrients)) + 10
    card(page, 24, top, Float64(WIDTH) - 24, top + tall)
    var tissue = cell_tissue(cell)
    var model = Model()
    var eye = Vector3(1, 1.2, 4.8)
    if cell == MUSCLE_FIBER:
        _fiber(model)
        eye = Vector3(2.6, 2.2, 6.6)
    elif cell == NEURON:
        _neuron(model)
        eye = Vector3(0.4, 0.6, 7.2)
    elif cell == RED_CELL:
        _red_cells(model)
        eye = Vector3(0, 0.5, 6.4)
    else:
        _liver_cell(model)
    var middle = top + tall / 2
    model.draw(page, 30, Int(middle) - 104, 194, 148, eye)
    page.write(tissue.name, 127, middle + 68, 21, TEXT, CENTER)
    page.write(
        String("× ", _times(tissue.count)), 127, middle + 90, 17, MUTED, CENTER
    )
    for i in range(len(nutrients)):
        _line(page, cell, nutrients[i], day, top + 12 + LINE * Float64(i))
    return top + tall + 10


def _kilocalories(needs: DayNeeds) -> String:
    """Return the energy of a day in kilocalories."""
    var tens = Int(round(needs.energy.to(KILOJOULE64) / 41.84))
    return String(tens * 10, " kcal")


def _add_up(
    mut page: Page, rest: DayNeeds, hard: DayNeeds, base: Float64
) raises:
    """Write what food must bring, with the effects of little and much."""
    page.write(
        "Add it up: what food must bring for the whole body", 24, base, 26
    )
    page.write(
        String(
            "Fuel of all cells, with the heart, the kidneys and the rest: ",
            _kilocalories(rest),
            " on a day of sitting, and ",
            _kilocalories(hard),
            " on a hard day.",
        ),
        24,
        base + 26,
        17,
        MUTED,
    )
    var wide = (Float64(WIDTH) - 48 - 40) / 5
    for i in range(NUTRIENTS):
        var nutrient = Nutrient(i)
        var left = 24 + Float64(i) * (wide + 10)
        card(page, left, base + 40, left + wide, base + 262)
        fill_rect(
            page.frame, left, base + 40, left + 5, base + 262, _paint(nutrient)
        )
        page.write(_name(nutrient), left + 18, base + 64, 18, _paint(nutrient))
        var sign = "" if i == 0 else "at least "
        page.write(
            String(sign, amount(daily_intake(nutrient, MALE))),
            left + 18,
            base + 94,
            25,
        )
        page.write("too little", left + 18, base + 122, 15, MUTED)
        var y = page.wrap(
            shortage(nutrient), left + 18, base + 142, wide - 34, 16, TEXT
        )
        page.write("too much", left + 18, y + 6, 15, MUTED)
        _ = page.wrap(excess(nutrient), left + 18, y + 26, wide - 34, 16, TEXT)


def _short_name(food: Food) raises -> String:
    """Return the last words of the name of a food, for a narrow column."""
    var name = composition(food).name
    for word in ["raw ", "cooked wild ", "roasted ", " with skin"]:
        name = name.replace(word, "")
    return name.replace("-", " ")


def _small_needs(mut page: Page, plate: Plate, base: Float64) raises:
    """Write the vitamins, minerals and fats, with the plate's share."""
    page.write("And 24 things that all the cells share", 24, base, 26)
    page.write(
        (
            "In a day for a man. In brackets: how much the longest-life plate"
            " below brings."
        ),
        628,
        base,
        17,
        MUTED,
    )
    var wide = (Float64(WIDTH) - 48 - 30) / 4
    var i = 0
    for one in all_micronutrients():
        var need = requirement(one)
        var left = 24 + Float64(i % 4) * (wide + 10)
        var y = base + 14 + Float64(i // 4) * 58
        card(page, left, y, left + wide, y + 52)
        page.write(need.name, left + 14, y + 22, 18)
        page.write(
            String(
                short(need.least),
                " ",
                need.unit,
                " (",
                Int(round(100 * plate.content(one) / need.least)),
                "%)",
            ),
            left + wide - 14,
            y + 22,
            17,
            TEXT,
            RIGHT,
        )
        page.write(need.job, left + 14, y + 43, 15, MUTED)
        i += 1


def _plates(
    mut page: Page, names: List[String], plates: List[Plate], base: Float64
) raises:
    """Write the foods of some plates as a table."""
    page.write("The foods that meet those needs", 24, base, 26)
    page.write(
        (
            "A solver picks the masses, and all 24 nutrients above are met in"
            " each row. Portions are in brackets."
        ),
        510,
        base,
        17,
        MUTED,
    )
    card(page, 24, base + 14, Float64(WIDTH) - 24, base + 276)
    var foods = plates[0].foods.copy()
    var step = 102.0
    var first = 316.0
    for i in range(len(foods)):
        var x = first + step * Float64(i)
        _ = page.wrap(_short_name(foods[i]), x, base + 40, step - 14, 16, MUTED)
    var x_drink = first + step * Float64(len(foods))
    page.write("to drink", x_drink, base + 40, 16, MUTED)
    for row in range(len(plates)):
        ref plate = plates[row]
        var y = base + 116 + 58 * Float64(row)
        _ = page.wrap(names[row], 44, y, 270, 18, TEXT)
        for i in range(len(foods)):
            var x = first + step * Float64(i)
            var mass = plate.masses[i]
            if mass.to(GRAM64) < 0.5:
                page.write("none", x, y + 4, 17, MUTED)
                continue
            page.write(amount(mass), x, y + 4, 22)
            var parts = composition(foods[i])
            var number = short(mass.value / parts.portion_mass.value)
            var unit = parts.portion
            if unit == "3 oz serving":
                unit = "x 3 oz"
            elif unit == "tablespoon":
                unit = "tbsp"
            elif number != "1":
                unit += "s"
            page.write(
                String("(", number, " ", unit, ")"), x, y + 24, 14, MUTED
            )
        page.write(amount(plate.drink), x_drink, y + 4, 22)
        page.write(
            String("(", short(plate.drink.value / 0.237), " cups)"),
            x_drink,
            y + 24,
            14,
            MUTED,
        )


def main() raises:
    var destination = example_destination(String(DEFAULT_OUTPUT))
    var page = Page(WIDTH, HEIGHT)
    var still = Exercise(1, Duration64(0), Mass64(0))
    var day = Exercise(8.3, Duration64(1.0 / 24, DAY64), Mass64(1))
    page.write(
        "What one cell needs, and what that puts on your plate", 24, 48, 34
    )
    page.write(
        (
            "One day of a 70 kg man. Hard day: a one-hour run at 5 miles per"
            " hour, with 1 kg of sweat."
        ),
        24,
        78,
        18,
        MUTED,
    )
    var x = 1230.0
    for evidence in [MEASURED, DERIVED]:
        fill_disc(page.frame, x, 42, 6, _mark(evidence))
        var meaning = "in these cells"
        if evidence == DERIVED:
            meaning = "tissue total ÷ cells"
        page.write(evidence_name(evidence), x + 13, 48, 18)
        page.write(meaning, x + 13, 68, 14, MUTED)
        x += 200
    page.write("one cell", 127, 130, 18, MUTED, CENTER)
    page.write("needs in a day", NEED, 130, 18, MUTED)
    page.write("extra on a hard day", EXTRA, 130, 18, MUTED)
    page.write("to do this", USE, 130, 18, MUTED)
    page.write("all of those cells", TOTAL, 130, 18, MUTED)
    var top = TOP
    for i in range(CELL_TYPES):
        top = _cell_card(page, CellType(i), day, top)
    var rest = day_needs(still)
    var hard = day_needs(day)
    _add_up(page, rest, hard, top + 30)
    var foods = long_life_foods()
    var small = all_micronutrients()
    var plates: List[Plate] = [
        plan_plate(rest, foods, FEWEST_GRAMS, small),
        plan_plate(rest, foods, LONGEST_LIFE, small),
        plan_plate(
            hard, foods, LONGEST_LIFE, small, Mass64(SWEAT_SODIUM, GRAM64)
        ),
    ]
    _small_needs(page, plates[1], top + 332)
    _plates(
        page,
        [
            "Least food for the needs, day of sitting",
            "Closest to the longest life, day of sitting",
            "Closest to the longest life, hard day",
        ],
        plates,
        top + 734,
    )
    var red = cell_tissue(RED_CELL).count / (120 * 86400)
    var years = years_gained(
        us_life_table(MALE),
        20,
        typical_western_diet(),
        optimal_diet(),
        ChangeModel(),
    )
    page.write(
        String(
            "Life expectancy: ",
            short(red / 1e6),
            (
                " million red cells die and are replaced each second, so no"
                " study gives a loss for each dead cell. The diet has a number:"
            ),
        ),
        24,
        top + 1044,
        18,
    )
    page.write(
        String(
            "the longest-life diet adds about ",
            short(years.to(YEAR64)),
            (
                " years to a typical Western one, for a man who changes at 20"
                " (Food4HealthyLife). See the figure on why."
            ),
        ),
        24,
        top + 1068,
        18,
    )
    write_figure(page.frame, destination)
