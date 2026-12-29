# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""What too much of a food does to the body.

    mojo run --num-threads 1 -I . examples/too_much.mojo [path.png]

The page is Harm from too much food. The top shows how an artery hides its
plaque, how LDL cholesterol sets the risk of heart disease, and how fast
plaque grows in trials. The table follows nine harms from the food to the
organ, and compares a Western plate with the plate of the longest life.
"""

from extensions.nutrition.blood import shift_between
from extensions.nutrition.digestion import (
    BEEF,
    CHICKEN,
    COLA,
    FRANKFURTER,
    Food,
    SALMON,
)
from extensions.nutrition.foods import GRAM64, typical_western_diet
from extensions.nutrition.harm import (
    ARTERY_PLAQUE,
    FATTY_LIVER,
    GOUT,
    HARMS,
    Harm,
    IRREGULAR_HEARTBEAT,
    KIDNEY_STONES,
    STROKE,
    cholesterol_ldl_step,
    harm_facts,
    harm_risk,
    lifelong_heart_risk,
    open_area,
    passes_limit,
    plaque_growth,
    plaque_trials,
    proof_name,
    treated_heart_risk,
)
from extensions.nutrition.needs import Exercise, day_needs
from extensions.nutrition.plate import (
    LONGEST_LIFE,
    Plate,
    long_life_foods,
    plan_plate,
    plate_of_diet,
    western_foods,
)
from extensions.nutrition.requirements import all_micronutrients
from extensions.visual.overlay import (
    CENTER,
    RIGHT,
    fill_disc,
    fill_rect,
    stroke_line,
)
from render.framebuffer import Color
from std.math import sqrt
from tools._chemistry_figure import GRID, MUTED, TEXT, series, write_figure
from tools._example_output import example_destination
from tools._nutrition_figure import Page, card, short
from units.si import Duration64, Mass64

comptime DEFAULT_OUTPUT = "out/too-much.png"
comptime WIDTH = 1760
comptime HEIGHT = 1860
comptime ROW = 128.0
comptime TABLE = 606.0
# The left of each column.
comptime CHAIN = 330.0
comptime FOUND = 900.0
comptime WEST = 1330.0
comptime BEST = 1550.0
# An example LDL on the Western plate, in mg/dL.
comptime WESTERN_LDL = 130.0
comptime RED = Color(214, 92, 84)
comptime GREEN = Color(120, 200, 120)


def _arteries(mut page: Page) raises:
    """Draw five arteries with more and more plaque."""
    card(page, 24, 104, 800, 548)
    page.write("An artery hides its plaque until 40%", 44, 138, 24)
    page.write(
        "Cut across. The wall grows outward at first, so you feel nothing.",
        44,
        163,
        17,
        MUTED,
    )
    for i in range(5):
        var plaque = 0.2 * Float64(i)
        var open = open_area(plaque)
        var x = 118 + 147 * Float64(i)
        var y = 270.0
        var inner = 46 * sqrt(open)
        var wall = inner if i == 0 else 46 * sqrt(open / (1 - plaque))
        fill_disc(page.frame, x, y, wall + 9, Color(196, 128, 120))
        fill_disc(page.frame, x, y, wall, Color(240, 212, 120))
        # The plaque sits on one side.
        fill_disc(
            page.frame, x + (wall - inner) * 0.8, y, inner, Color(168, 28, 34)
        )
        page.write(
            String(Int(round(100 * plaque)), "% plaque"),
            x,
            366,
            19,
            TEXT,
            CENTER,
        )
        page.write(
            String(Int(round(100 * open)), "% open"), x, 390, 17, MUTED, CENTER
        )
    var y = page.wrap(
        (
            "How it forms: LDL carries cholesterol in the blood. Some sticks in"
            " the wall and oxidizes. White cells eat it, fill with fat and die"
            " there. The pile is plaque. A clot on a torn plaque is a heart"
            " attack or a stroke."
        ),
        44,
        430,
        730,
        18,
        TEXT,
    )
    _ = page.wrap(
        "Half of healthy people of 45 already have some, at a normal LDL.",
        44,
        y + 4,
        730,
        18,
        MUTED,
    )


def _risk_chart(mut page: Page) raises:
    """Draw the risk of heart disease against LDL."""
    var x0 = 870.0
    var y0 = 468.0
    card(page, 812, 104, 1274, 548)
    page.write("More LDL, more heart disease", 832, 138, 24)
    page.write("Risk against an LDL of 70 mg/dL", 832, 163, 17, MUTED)
    var tall = 32.0
    for i in range(0, 9, 2):
        var y = y0 - tall * Float64(i)
        stroke_line(page.frame, x0, y, 1250, y, 1, GRID)
        page.write(
            String("×", i) if i else "0", x0 - 8, y + 6, 15, MUTED, RIGHT
        )
    for i in range(5):
        var x = x0 + 76 * Float64(i)
        page.write(String(70 + 25 * i), x, y0 + 22, 15, MUTED, CENTER)
    page.write("LDL cholesterol, mg/dL", 1060, y0 + 46, 16, MUTED, CENTER)
    for step in range(100):
        for k in range(2):
            var a = 70 + Float64(step)
            var risk = lifelong_heart_risk(a, 70)
            var next = lifelong_heart_risk(a + 1, 70)
            if k == 1:
                risk = treated_heart_risk(a, 70)
                next = treated_heart_risk(a + 1, 70)
            var x = x0 + 3.04 * Float64(step)
            stroke_line(
                page.frame,
                x,
                y0 - tall * risk,
                x + 3.04,
                y0 - tall * next,
                3.5,
                [RED, series(0)][k],
            )
    page.write("for a whole life (genes)", 890, 252, 17, RED)
    page.write("for five years (statins)", 1050, 392, 17, series(0))


def _growth_chart(mut page: Page) raises:
    """Draw the growth of plaque in the arms of the trials."""
    var x0 = 1350.0
    var zero = 268.0
    card(page, 1286, 104, Float64(WIDTH) - 24, 548)
    page.write("Low LDL makes plaque shrink", 1306, 138, 24)
    page.write(
        "% of the artery a year, in heart patients",
        1306,
        163,
        17,
        MUTED,
    )
    for i in range(-3, 2):
        var y = zero - 66 * Float64(i)
        stroke_line(page.frame, x0, y, 1716, y, 2.0 if i == 0 else 1.0, GRID)
        var text = String("0")
        if i < 0:
            text = String("-", short(-0.25 * Float64(i)))
            if i == -1:
                text = "-0.25"
            elif i == -3:
                text = "-0.75"
        elif i > 0:
            text = "+0.25"
        page.write(text, x0 - 8, y + 6, 15, MUTED, RIGHT)
    for i in range(4):
        var x = x0 + 100 * Float64(i) + 30
        page.write(String(40 + 20 * i), x, 494, 15, MUTED, CENTER)
    page.write("LDL during the trial, mg/dL", 1530, 518, 16, MUTED, CENTER)
    stroke_line(
        page.frame,
        x0 + 30 - 17,
        zero - 264 * plaque_growth(36.6),
        x0 + 30 + 300,
        zero - 264 * plaque_growth(100),
        2.5,
        series(1),
    )
    for trial in plaque_trials():
        var x = x0 + 30 + 5 * (trial.ldl - 40)
        fill_disc(page.frame, x, zero - 264 * trial.growth, 7, TEXT)


def _grams(plate: Plate, foods: List[Food]) -> String:
    """Return the mass of some foods on a plate, in words."""
    var total = 0.0
    for i in range(len(plate.foods)):
        if plate.foods[i] in foods:
            total += plate.masses[i].to(GRAM64)
    return String(Int(round(total)), " g") if total > 0.5 else String("none")


def _verdict(
    mut page: Page,
    harm: Harm,
    plate: Plate,
    ldl: Float64,
    x: Float64,
    y: Float64,
) raises:
    """Write what a plate does for one harm."""
    if harm == ARTERY_PLAQUE:
        page.write(String("LDL ", Int(round(ldl))), x, y + 46, 25)
        page.write("mg/dL, an example", x, y + 70, 16, MUTED)
        return
    var risk = harm_risk(harm, plate)
    if risk:
        var value = risk.value()
        var paint = GREEN
        if value > 1.3:
            paint = RED
        elif value > 1.05:
            paint = Color(235, 200, 90)
        page.write(
            String(
                "×",
                Int(value),
                ".",
                Int(round(value * 100)) % 100 // 10,
                Int(round(value * 100)) % 10,
            ),
            x,
            y + 46,
            27,
            paint,
        )
        var against = String("against none of it")
        if harm == STROKE:
            against = "against 1.5 g sodium"
        page.write(against, x, y + 70, 15, MUTED)
        return
    if passes_limit(harm, plate):
        page.write("above the level", x, y + 42, 20, Color(235, 200, 90))
        page.write("of those studies", x, y + 64, 16, MUTED)
        return
    var load = String("the same energy")
    if harm == FATTY_LIVER:
        var drink = _grams(plate, [COLA])
        load = "no sweet drink"
        if drink != "none":
            load = drink + " of cola"
    elif harm == GOUT:
        load = String(_grams(plate, [BEEF, FRANKFURTER, CHICKEN]), " of meat")
        page.write(
            String(_grams(plate, [SALMON]), " of fish"), x, y + 66, 18, MUTED
        )
    elif harm == KIDNEY_STONES or harm == IRREGULAR_HEARTBEAT:
        load = "below the level"
    page.write(load, x, y + 42, 18, MUTED)


def main() raises:
    var destination = example_destination(String(DEFAULT_OUTPUT))
    var page = Page(WIDTH, HEIGHT)
    var needs = day_needs(Exercise(1, Duration64(0), Mass64(0)))
    var west = plate_of_diet(
        typical_western_diet(), western_foods(), needs.energy
    )
    var best = plan_plate(
        needs, long_life_foods(), LONGEST_LIFE, all_micronutrients()
    )
    var step = shift_between(west, best).ldl_step()
    step += cholesterol_ldl_step(west, best)
    var low = WESTERN_LDL + step
    page.write("What too much of a food does to you", 24, 50, 36)
    page.write(
        "From the food, to the blood, to the organ. Risks are means of groups.",
        24,
        80,
        18,
        MUTED,
    )
    _arteries(page)
    _risk_chart(page)
    _growth_chart(page)
    page.write("too much of", 44, TABLE - 12, 17, MUTED)
    page.write("what happens in the body", CHAIN, TABLE - 12, 17, MUTED)
    page.write("what the studies measured", FOUND, TABLE - 12, 17, MUTED)
    page.write("Western plate", WEST, TABLE - 12, 17, MUTED)
    page.write("longest-life plate", BEST, TABLE - 12, 17, MUTED)
    for i in range(HARMS):
        var harm = Harm(i)
        var facts = harm_facts(harm)
        var y = TABLE + ROW * Float64(i)
        card(page, 24, y, Float64(WIDTH) - 24, y + ROW - 8)
        fill_rect(page.frame, 24, y, 30, y + ROW - 8, RED)
        var end = page.wrap(facts.food, 44, y + 30, 270, 20, TEXT)
        _ = page.wrap(facts.name, 44, end + 2, 270, 18, RED)
        end = page.wrap(facts.first, CHAIN, y + 24, 540, 17, TEXT)
        end = page.wrap(facts.then, CHAIN, end, 540, 17, TEXT)
        _ = page.reaction(facts.reaction, CHAIN, end + 4, 16, MUTED)
        end = page.wrap(facts.finding, FOUND, y + 30, 400, 18, TEXT)
        page.write(proof_name(facts.proof), FOUND, end + 2, 16, MUTED)
        _verdict(page, harm, west, WESTERN_LDL, WEST, y)
        _verdict(page, harm, best, low, BEST, y)
    var y = TABLE + ROW * Float64(HARMS) + 22
    var risk = lifelong_heart_risk(WESTERN_LDL, low)
    y = page.wrap(
        String(
            "LDL falls by ",
            Int(round(-step)),
            (
                " mg/dL from the first plate to the second. Kept for a whole"
                " life, the first one gives "
            ),
            short(risk),
            " times the heart disease.",
        ),
        24,
        y,
        Float64(WIDTH) - 60,
        20,
        TEXT,
    )
    _ = page.wrap(
        (
            "The longest-life plate is not free of doubt. Its spinach (134 g)"
            " and salmon (210 g) pass levels that some studies link to kidney"
            " stones and to an irregular heartbeat. Half of the vegetables on"
            " both plates are spinach, which is a choice of this model. Cohort"
            " studies cannot prove a cause. The plates have no salt from a"
            " shaker, so real diets have more."
        ),
        24,
        y + 4,
        Float64(WIDTH) - 60,
        17,
        MUTED,
    )
    write_figure(page.frame, destination)
