# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Why the longest-life diet is what it is, food group by food group.

    mojo run --num-threads 1 -I . examples/why_long_life.mojo [path.png]

The page is Reasons for the long-life diet. Each row takes one food group out
of the diet, or puts back what a typical Western diet has of it. The other
foods fill the energy. The row shows the years of life between the two, the
nutrients that the cells then lack, and the share of the effect that LDL
cholesterol, blood pressure and fiber explain.
"""

from extensions.humanoid.sex import MALE
from extensions.nutrition.explain import (
    DietReason,
    explain_change,
    explain_group,
)
from extensions.nutrition.foods import (
    FOOD_GROUPS,
    FoodGroup,
    GRAM64,
    REFINED_GRAINS,
    food_name,
    optimal_diet,
    typical_western_diet,
)
from extensions.nutrition.life_table import us_life_table
from extensions.nutrition.needs import Exercise, day_needs
from extensions.nutrition.plate import western_foods
from extensions.nutrition.requirements import requirement
from extensions.visual.overlay import fill_rect
from render.framebuffer import Color
from tools._chemistry_figure import MUTED, series, write_figure
from tools._example_output import example_destination
from tools._nutrition_figure import Page, card, short
from units.si import Duration64, Mass64, YEAR64

comptime DEFAULT_OUTPUT = "out/why-long-life.png"
comptime WIDTH = 1700
comptime HEIGHT = 1240
comptime ROW = 66.0
# The left of each column.
comptime YEARS = 300.0
comptime LOST = 520.0
comptime SHARE = 830.0
comptime IDEA = 1190.0
# The pixels of one year, and of the whole effect.
comptime YEAR_WIDE = 38.0
comptime SHARE_WIDE = 320.0


def _ideas() -> List[String]:
    """Return what else can explain each food group. No number counts it."""
    return [
        "Microbes turn its fiber into butyrate, the main fuel of colon cells.",
        (
            "The main source of vitamins A, C and K. Its nitrate can relax"
            " vessels."
        ),
        "Fiber and potassium. Yet no cell runs short without it.",
        "Essential fats for the membranes, in place of saturated fat.",
        "Soluble fiber drains bile, so the liver takes LDL from the blood.",
        "DHA for the brain. LDL does not explain the effect on life.",
        "Choline for membranes. The effect on life is small.",
        "Calcium for muscle and bone. Its saturated fat raises LDL.",
        "The mill takes out the bran, and the fiber goes with it.",
        "Saturated fat raises LDL. Heme iron can harm the colon.",
        "Salt raises pressure. Nitrite makes nitrosamines, which harm DNA.",
        "Protein. The studies see no effect on life.",
        "Sugar with no nutrients. The liver turns the spare into fat.",
        "Vitamin E and fuel. The studies see no effect on life.",
    ]


def _shares(mut page: Page, reason: DietReason, x: Float64, y: Float64) raises:
    """Draw how much of the effect has an explanation."""
    var rest = Color(74, 74, 72)
    var ends: List[Float64] = [reason.by_risk, reason.by_fiber]
    for i in range(2):
        var top = y + 18 * Float64(i)
        var part = min(max(ends[i], 0.0), 1.0)
        fill_rect(page.frame, x, top, x + SHARE_WIDE * 0.62, top + 11, rest)
        fill_rect(
            page.frame,
            x,
            top,
            x + SHARE_WIDE * 0.62 * part,
            top + 11,
            series([0, 2][i]),
        )
        var text = String(Int(round(100 * ends[i])), "%")
        if ends[i] < -0.005:
            text = "the other way"
        page.write(text, x + SHARE_WIDE * 0.62 + 10, top + 11, 15)


def _lost(reason: DietReason) raises -> String:
    """Return the nutrients that the cells lack without the food."""
    var text = String()
    for one in reason.lost:
        text += ", " if text else ""
        text += requirement(one).name
    for one in reason.excess:
        text += ", " if text else ""
        text += String("too much ", requirement(one).name)
    return text


def main() raises:
    var destination = example_destination(String(DEFAULT_OUTPUT))
    var page = Page(WIDTH, HEIGHT)
    var best = optimal_diet()
    var west = typical_western_diet()
    var foods = western_foods()
    var table = us_life_table(MALE)
    var energy = day_needs(Exercise(1, Duration64(0), Mass64(0))).energy
    page.write("Why the longest-life diet is what it is", 24, 48, 36)
    page.write(
        (
            "Each row changes one food, and fills the energy with the others. A"
            " man of 20 who changes for life."
        ),
        24,
        80,
        18,
        MUTED,
    )
    page.write("food, and change", 44, 122, 18, MUTED)
    page.write("years of life it holds", YEARS, 122, 18, MUTED)
    page.write("what the cells then lack", LOST, 122, 18, MUTED)
    page.write("how much of that we can explain", SHARE, 122, 18, MUTED)
    page.write("the best idea, with no number", IDEA, 122, 18, MUTED)
    fill_rect(page.frame, 1190, 34, 1216, 45, series(0))
    page.write("by LDL and blood pressure (drug trials)", 1224, 46, 17)
    fill_rect(page.frame, 1190, 60, 1216, 71, series(2))
    page.write("by fiber (cohort studies)", 1224, 72, 17)
    var ideas = _ideas()
    # The groups in the order of `foods`, and the idea of each.
    for i in range(FOOD_GROUPS):
        var group = FoodGroup(i)
        var kept = best.intake(group)
        var other = Mass64(0)
        if kept.value == 0 or group == REFINED_GRAINS:
            other = west.intake(group)
        var reason = explain_group(table, 20, best, group, other, foods, energy)
        var top = 138 + ROW * Float64(i)
        card(page, 24, top, Float64(WIDTH) - 24, top + ROW - 6)
        page.write(food_name(group).replace("sugar-", ""), 44, top + 26, 20)
        page.write(
            String(
                short(kept.to(GRAM64)),
                " g, and not ",
                short(other.to(GRAM64)),
                " g",
            ),
            44,
            top + 48,
            16,
            MUTED,
        )
        var years = reason.years.to(YEAR64)
        fill_rect(
            page.frame,
            YEARS,
            top + 20,
            YEARS + max(years * YEAR_WIDE, 2.0),
            top + 40,
            series(1),
        )
        page.write(
            short(years), YEARS + max(years * YEAR_WIDE, 2.0) + 10, top + 38, 21
        )
        var lost = _lost(reason)
        if lost:
            _ = page.wrap(
                lost,
                LOST,
                top + (36.0 if lost.byte_length() < 34 else 24.0),
                290,
                16,
                Color(240, 240, 238),
            )
        else:
            page.write("nothing on our list", LOST, top + 36, 16, MUTED)
        if abs(years) > 0.05:
            _shares(page, reason, SHARE, top + 16)
        else:
            page.write("no effect to explain", SHARE, top + 36, 16, MUTED)
        _ = page.wrap(ideas[i], IDEA, top + 26, 470, 17, Color(240, 240, 238))
    var whole = explain_change(table, 20, best, west, foods, energy)
    var end = 138 + ROW * Float64(FOOD_GROUPS) + 34
    page.write(
        String(
            "The whole diet against a typical Western one: ",
            short(whole.years.to(YEAR64)),
            " years. LDL and pressure explain ",
            Int(round(100 * whole.by_risk)),
            "%, or fiber ",
            Int(round(100 * whole.by_fiber)),
            "%.",
        ),
        24,
        end,
        24,
    )
    var notes: List[String] = [
        ("The Western plate leaves the cells short of: " + _lost(whole) + "."),
        (
            "Fiber lowers LDL too, so the two shares overlap: do not add them."
            " The other way: the foods that fill the gap have more fiber, or"
            " less salt and saturated fat. The rest has no cause in this"
            " model, or the food studies overstate it, because people who eat"
            " well also smoke less and move more."
        ),
        (
            "The needs found a gap in the diet as well: with broccoli as the"
            " only vegetable it lacks vitamin A. Half of the vegetables are"
            " spinach for that reason."
        ),
    ]
    var y = end + 32
    for note in notes:
        y = page.wrap(note, 24, y, Float64(WIDTH) - 60, 18, MUTED) + 6
    write_figure(page.frame, destination)
