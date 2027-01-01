# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""What the records of a watch and a diet say to change first.

    mojo run --num-threads 1 -I . examples/health_report.mojo [out/health-report.png]

The page is Health records and advice. The person does not exist: the records
are those of `tools/make_health.mojo`, in `assets/health/export.xml`. The
diet before is the typical Western diet, and the one after is the feasible
diet of the Food4HealthyLife study.

The figure shows the steps of each day, the resting heart rate with its
unusual day, the weight with its trend, the time of each sleep, and the
changes with the largest gain of life expectancy.

The program also prints the heart rate zones, the food log and the energy of
a goal weight.
"""

from extensions.health.advice import Advice, advise, combined_gain
from extensions.health.apple_export import read_health_export
from extensions.health.daily import (
    DayDifference,
    DayValues,
    daily_means,
    daily_totals,
    unusual_days,
)
from extensions.health.energy import (
    KILOGRAM_PER_WEEK,
    WeightTrend,
    goal_intake,
    intake_from_weight,
    measured_adult,
    weight_trend,
)
from extensions.health.food_log import full_log_days, logged_intakes
from extensions.health.habits import (
    HABITS,
    Habit,
    SLEEP_REGULARITY,
    SLEEP_TIME,
    STEP_COUNT,
    habit_facts,
    habits_of,
)
from extensions.health.heart import (
    HeartReserve,
    maximal_heart_rate,
    moderate_time,
    zone_times,
)
from extensions.health.instant import Day, SECONDS_IN_DAY, calendar_day
from extensions.health.signals import (
    ACTIVE_ENERGY,
    BODY_HEIGHT,
    BODY_MASS,
    HEART_RATE,
    RESTING_HEART_RATE,
    STEPS,
)
from extensions.health.sleep import Night, nights
from extensions.nutrition.body_weight import (
    EnergyRate64,
    KILOCALORIE_PER_DAY,
    fat_mass,
)
from extensions.nutrition.foods import feasible_diet, typical_western_diet
from extensions.nutrition.life_table import us_life_table
from extensions.nutrition.longevity import ChangeModel
from extensions.visual.overlay import (
    CENTER,
    RIGHT,
    fill_disc,
    fill_rect,
    stroke_line,
)
from render.framebuffer import Color
from tools._chemistry_figure import GRID, MUTED, TEXT, series, write_figure
from tools._example_output import example_destination
from tools._nutrition_figure import CARD, Page, card
from units.si import (
    DAY64,
    Duration64,
    Frequency64,
    Length64,
    MINUTE64,
    Mass64,
    PER_MINUTE64,
    WEEK64,
    YEAR64,
)

comptime DEFAULT_OUTPUT = "out/health-report.png"
comptime EXPORT = "assets/health/export.xml"
comptime WIDTH = 1700
comptime HEIGHT = 1210
comptime DAYS = 35
comptime ROWS = 10
comptime ROW = 48.0
comptime DRAWS = 400
comptime SEED = 0x9E3779B97F4A7C15


@fieldwise_init
struct Plot(ImplicitlyCopyable):
    """Where a chart is on the page, and the range of its vertical axis."""

    var left: Float64
    var top: Float64
    var right: Float64
    var bottom: Float64
    var low: Float64
    var high: Float64
    var first: Day

    def x(self, day: Day) -> Float64:
        """Return the middle of the column of a day."""
        var share = (Float64(day.value - self.first.value) + 0.5) / DAYS
        return self.left + share * (self.right - self.left)

    def y(self, value: Float64) -> Float64:
        """Return the height of a value."""
        var share = (value - self.low) / (self.high - self.low)
        return self.bottom - share * (self.bottom - self.top)


def _axis(mut page: Page, plot: Plot, ticks: List[Float64]) raises:
    """Draw the lines and the numbers of the vertical axis, and the days."""
    for tick in ticks:
        var y = plot.y(tick)
        stroke_line(page.frame, plot.left, y, plot.right, y, 1, GRID)
        var whole = Int(tick)
        var text = String(whole)
        if whole >= 1000:
            text = String(whole // 1000, ",000")
        page.write(text, plot.left - 8, y + 5, 14, MUTED, RIGHT)
    for k in range(0, DAYS, 7):
        var day = plot.first.plus(k)
        var date = day.calendar()
        page.write(
            String("Feb " if date[1] == 2 else "Mar ", date[2]),
            plot.x(day),
            plot.bottom + 24,
            14,
            MUTED,
            CENTER,
        )


def _title(
    mut page: Page, text: String, note: String, x: Float64, y: Float64
) raises:
    """Write the title of a card, and what it says."""
    page.write(text, x, y, 21)
    page.write(note, x, y + 24, 16, MUTED)


def _draw_steps(
    mut page: Page, plot: Plot, steps: DayValues, goal: Float64
) raises:
    """Draw a bar for each day, with the goal."""
    _axis(page, plot, [0, 5000, 10000, 15000])
    for k in range(len(steps.days)):
        var x = plot.x(steps.days[k])
        fill_rect(
            page.frame,
            x - 4.5,
            plot.y(steps.values[k]),
            x + 4.5,
            plot.bottom,
            series(0),
        )
    var y = plot.y(goal)
    stroke_line(page.frame, plot.left, y, plot.right, y, 2, TEXT)
    page.write("goal", plot.right, y - 7, 15, TEXT, RIGHT)


def _draw_heart(
    mut page: Page, plot: Plot, rates: DayValues, odd: List[DayDifference]
) raises:
    """Draw the resting heart rate, with the unusual days."""
    _axis(page, plot, [50, 60, 70])
    for k in range(1, len(rates.days)):
        stroke_line(
            page.frame,
            plot.x(rates.days[k - 1]),
            plot.y(rates.values[k - 1]),
            plot.x(rates.days[k]),
            plot.y(rates.values[k]),
            2,
            series(0),
        )
    for day in odd:
        var x = plot.x(day.day)
        var y = plot.y(day.value)
        fill_disc(page.frame, x, y, 8, CARD)
        fill_disc(page.frame, x, y, 6, series(1))
        page.write(
            String(Int(day.value), ", and ", day.usual, " is usual"),
            x - 12,
            y + 5,
            16,
            TEXT,
            RIGHT,
        )


def _draw_weight(
    mut page: Page, plot: Plot, weights: DayValues, trend: WeightTrend
) raises:
    """Draw the weight of each day, with its trend."""
    _axis(page, plot, [84, 86, 88, 90])
    var last = weights.days[len(weights.days) - 1]
    var daily = trend.rate.value * Duration64(1, DAY64).value
    var span = Float64(last.value - plot.first.value)
    stroke_line(
        page.frame,
        plot.x(plot.first),
        plot.y(trend.weight.value - daily * span),
        plot.x(last),
        plot.y(trend.weight.value),
        2,
        TEXT,
    )
    for k in range(len(weights.days)):
        var x = plot.x(weights.days[k])
        var y = plot.y(weights.values[k])
        fill_disc(page.frame, x, y, 6, CARD)
        fill_disc(page.frame, x, y, 4, series(0))


def _draw_nights(
    mut page: Page,
    left: Float64,
    top: Float64,
    right: Float64,
    bottom: Float64,
    found: List[Night],
) raises:
    """Draw the time of each sleep, a line for each night from 21:00 to 10:00.
    """

    def x(seconds: Int) {imm} -> Float64:
        var hours = Float64(seconds) / 3600 - 3
        return left + (right - left) * min(max(hours / 13, 0.0), 1.0)

    for hour in range(0, 13, 3):
        var at = x((3 + hour) * 3600)
        stroke_line(page.frame, at, top, at, bottom, 1, GRID)
        page.write(
            String((21 + hour) % 24, ":00"), at, bottom + 20, 14, MUTED, CENTER
        )
    var row = (bottom - top) / Float64(len(found))
    for k in range(len(found)):
        var y = top + (Float64(k) + 0.5) * row
        for rest in found[k].rests:
            fill_rect(
                page.frame,
                x(rest.start),
                y - 3.5,
                x(rest.end),
                y + 3.5,
                series(0),
            )


def _number(value: Float64) -> String:
    """Return a number with at most one decimal, and commas."""
    if value >= 1000:
        var whole = Int(round(value))
        var rest = String(whole % 1000)
        while rest.byte_length() < 3:
            var padded = "0" + rest
            rest = padded^
        return String(whole // 1000, ",", rest)
    var tenths = Int(round(value * 10))
    if tenths % 10 == 0:
        return String(tenths // 10)
    return String(tenths // 10, ".", tenths % 10)


def _tenths(value: Float64) -> String:
    """Return a number with one decimal."""
    var text = _number(value)
    return text if "." in text else text + ".0"


def _draw_advice(
    mut page: Page,
    left: Float64,
    top: Float64,
    right: Float64,
    list: List[Advice],
) raises:
    """Draw the gain of each change, with its interval."""
    var start = left + 330
    var end = right - 30

    def x(years: Float64) {imm} -> Float64:
        return start + (end - start) * min(max((years + 3) / 8, 0.0), 1.0)

    var rows = min(len(list), ROWS)
    var bottom = top + Float64(rows) * ROW
    for tick in range(-2, 5, 2):
        var at = x(Float64(tick))
        stroke_line(
            page.frame,
            at,
            top,
            at,
            bottom,
            2.0 if tick == 0 else 1.0,
            MUTED if tick == 0 else GRID,
        )
        page.write(String(tick), at, bottom + 22, 15, MUTED, CENTER)
    page.write(
        "years of life expectancy, with the 95% interval",
        0.5 * (start + end),
        bottom + 46,
        15,
        MUTED,
        CENTER,
    )
    for k in range(rows):
        var y = top + (Float64(k) + 0.5) * ROW
        var life = list[k].life
        var color = series(1) if list[k].unit == "g/day" else series(0)
        page.write(list[k].name, left, y - 3, 18)
        page.write(
            String(
                _number(list[k].now),
                " to ",
                _number(list[k].goal),
                " ",
                list[k].unit,
            ),
            left,
            y + 17,
            15,
            MUTED,
        )
        var middle = x(life.gain.to(YEAR64))
        stroke_line(
            page.frame,
            x(life.low.to(YEAR64)),
            y,
            x(life.high.to(YEAR64)),
            y,
            2,
            color,
        )
        fill_disc(page.frame, middle, y, 8, CARD)
        fill_disc(page.frame, middle, y, 6, color)
        page.write(
            _tenths(life.gain.to(YEAR64)), start - 24, y + 6, 18, TEXT, RIGHT
        )


def _kcal(rate: EnergyRate64) -> Float64:
    """Return an energy of a day, to the nearest 10 kcal."""
    return round(rate.to(KILOCALORIE_PER_DAY) / 10) * 10


def main() raises:
    var destination = example_destination(String(DEFAULT_OUTPUT))
    var data = read_health_export(EXPORT)
    var order = data.source_order()
    var first = calendar_day(2026, 2, 9)
    var last = first.plus(DAYS - 1)

    # The body, from the scale and the watch.
    var age = (last.value - data.born.value().value) * 100 // 36525
    var years = Duration64(Float64(age), YEAR64)
    var sex = data.sex.value()
    var height = Length64(data.samples[BODY_HEIGHT.value][0].value)
    var weights = daily_means(data, BODY_MASS)
    var trend = weight_trend(weights, first, last).value()
    var active = daily_totals(data, ACTIVE_ENERGY, order)
    var person = measured_adult(
        sex,
        years,
        height,
        trend.weight,
        EnergyRate64(
            active.mean_between(first, last).value(), KILOCALORIE_PER_DAY
        ),
    )
    var eaten = intake_from_weight(person, trend, fat_mass(person))
    var goal_weight = Mass64(81)
    var goal = goal_intake(person, goal_weight, Duration64(20, WEEK64))

    # The habits.
    var resting = daily_means(data, RESTING_HEART_RATE)
    var reserve = HeartReserve(
        Frequency64(resting.mean_between(first, last).value(), PER_MINUTE64),
        maximal_heart_rate(years),
    )
    var habits = habits_of(data, order, last, 28, reserve)
    var goals = habits.toward_goals(years)
    for k in range(HABITS):
        var facts = habit_facts(Habit(k), years)
        print(
            facts.name,
            "is",
            _number(habits.value(Habit(k)).value()),
            facts.unit,
            "and the goal is",
            _number(facts.goal),
        )
    var run = data.workouts[0].copy()
    var zones = zone_times(
        data.sorted_samples(HEART_RATE), run.start, run.end, reserve
    )
    print(
        "The first run counts as",
        _number(moderate_time(zones).to(MINUTE64)),
        "minutes of moderate exercise",
    )
    for intake in logged_intakes(
        data, order, person, full_log_days(data, order, first, last)
    ):
        var verdict = ""
        if intake.is_short():
            verdict = "(too little)"
        elif intake.is_over():
            verdict = "(too much)"
        print(
            "The food log has",
            _number(intake.amount),
            intake.unit,
            "of",
            intake.name,
            verdict,
        )
    print("81 kg in 20 weeks needs", _number(_kcal(goal)), "kcal in a day")

    # The changes of habits and foods, on one scale.
    var table = us_life_table(sex)
    var before = typical_western_diet()
    var after = feasible_diet()
    var model = ChangeModel()
    var list = advise(
        table, age, habits, goals, before, after, model, DRAWS, SEED
    )
    var all = combined_gain(
        table, age, habits, goals, before, after, model, DRAWS, SEED
    )
    for one in list:
        print(one.name, round(one.life.gain.to(YEAR64), 2), "years")

    var page = Page(WIDTH, HEIGHT)
    page.write("What to change first: a watch, a scale and a plate", 40, 56, 34)
    page.write(
        (
            "Synthetic records of a person who does not exist, a man of 44,"
            " over 35 days."
        ),
        40,
        86,
        18,
        MUTED,
    )
    var steps = daily_totals(data, STEPS, order)
    var plain = 0.0
    for sample in data.samples[STEPS.value]:
        plain += sample.value / DAYS
    card(page, 40, 110, 560, 460)
    _title(
        page,
        "Steps in a day",
        String(
            _number(habits.value(STEP_COUNT).value()),
            " on average. Both devices add up to ",
            _number(plain),
            ".",
        ),
        60,
        144,
    )
    _draw_steps(
        page,
        Plot(120, 200, 540, 420, 0, 15000, first),
        steps,
        habit_facts(STEP_COUNT, years).goal,
    )
    card(page, 590, 110, 1110, 460)
    _title(
        page,
        "Resting heart rate, beats in a minute",
        "One day stands out from the 28 days before it.",
        610,
        144,
    )
    _draw_heart(
        page,
        Plot(650, 200, 1090, 420, 50, 75, first),
        resting,
        unusual_days(resting),
    )
    card(page, 1140, 110, 1660, 460)
    _title(
        page,
        String(
            "Body weight, kg: ",
            round(trend.rate.to(KILOGRAM_PER_WEEK), 2),
            " in a week",
        ),
        String(
            "This means about ",
            _number(_kcal(eaten.energy)),
            " kcal eaten a day (",
            _number(_kcal(eaten.low)),
            " to ",
            _number(_kcal(eaten.high)),
            ").",
        ),
        1160,
        144,
    )
    _draw_weight(
        page, Plot(1200, 200, 1640, 420, 84, 90, first), weights, trend
    )

    card(page, 40, 490, 1110, 1170)
    page.write("The changes with the largest gain", 60, 526, 21)
    fill_disc(page.frame, 66, 548, 6, series(0))
    page.write("habit, from the watch", 80, 554, 16, MUTED)
    fill_disc(page.frame, 286, 548, 6, series(1))
    page.write("food, from a typical to a feasible diet", 300, 554, 16, MUTED)
    _draw_advice(page, 60, 576, 1090, list)
    page.write(
        String(
            "All of them together: ",
            _tenths(all.gain.to(YEAR64)),
            " years (",
            _tenths(all.low.to(YEAR64)),
            " to ",
            _tenths(all.high.to(YEAR64)),
            "). Steps and exercise overlap, so the stronger one counts.",
        ),
        60,
        1130,
        17,
    )
    page.write(
        (
            "These are associations in groups of people. They are not a"
            " forecast for one person, and not medical advice."
        ),
        60,
        1153,
        15,
        MUTED,
    )
    card(page, 1140, 490, 1660, 1170)
    _title(
        page,
        "Sleep, the first night at the top",
        String(
            _number(habits.value(SLEEP_TIME).value()),
            " hours a night. Regularity ",
            _number(habits.value(SLEEP_REGULARITY).value()),
            ", and the goal is 89.8.",
        ),
        1160,
        526,
    )
    _draw_nights(page, 1180, 576, 1640, 1120, nights(data, order))
    write_figure(page.frame, destination)
