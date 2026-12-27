# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Why ten markers are in the blood, and what a new diet does to them.

    mojo run --num-threads 1 -I . examples/blood_markers.mojo [path.png] [readings.txt]

The page is Blood markers and diet. Each row is a marker with the reaction
that puts it in the blood, the reason for its level, and what moves it. The
old diet is a typical Western plate, and the new one is the plate that
`plan_plate` finds for the needs of the cells, with the same energy. The gauge
shows the usual range, the reading before (hollow) and after (solid).

The readings are those of an example person, and not of a real one. The
optional second argument is a text file with other readings. Each line is a
key and a level, such as `ldl 130`. The keys are the names in `marker_facts`.
A marker that the file leaves out has no gauge dot.
"""

from extensions.humanoid.sex import MALE
from extensions.nutrition.blood import (
    CREATININE,
    FERRITIN,
    MARKERS,
    Marker,
    Reading,
    basis_name,
    filtration_rate,
    marker_facts,
    predict,
    shift_between,
)
from extensions.nutrition.foods import GRAM64, typical_western_diet
from extensions.nutrition.needs import Exercise, day_needs
from extensions.nutrition.plate import (
    LONGEST_LIFE,
    plan_plate,
    plate_of_diet,
    western_foods,
    long_life_foods,
)
from extensions.visual.overlay import CENTER, fill_disc, fill_rect
from render.framebuffer import Color
from std.pathlib import Path
from std.sys import argv
from tools._chemistry_figure import GRID, MUTED, TEXT, write_figure
from tools._example_output import example_destination
from tools._nutrition_figure import CARD, Page, card, short
from extensions.nutrition.requirements import all_micronutrients
from units.si import Duration64, Mass64

comptime DEFAULT_OUTPUT = "out/blood-markers.png"
comptime WIDTH = 1700
comptime ROW = 104.0
comptime TOP = 172.0
comptime HEIGHT = 1290
comptime AGE = 40
comptime EXAMPLE = """ldl 140
hdl 48
triglycerides 160
hba1c 5.5
bun 19
urate 6.8
creatinine 1.0
ferritin 45
vitamin_d 22
sodium 140"""


def _signed(value: Float64) -> String:
    """Return a change with its sign."""
    if value < 0:
        return String("-", short(-value))
    return String("+", short(value))


def _readings(text: String) raises -> List[Optional[Reading]]:
    """Read a key and a level from each line."""
    var out = List[Optional[Reading]]()
    for _ in range(MARKERS):
        out.append(None)
    for line in text.split("\n"):
        var words = line.split()
        if len(words) == 0:
            continue
        if len(words) != 2:
            raise Error("A line must be a key and a level: ", String(line))
        var found = False
        for i in range(MARKERS):
            if marker_facts(Marker(i), MALE).key == words[0]:
                out[i] = Reading(Marker(i), Float64(String(words[1])))
                found = True
        if not found:
            raise Error("No marker has the key ", String(words[0]))
    return out^


def _gauge(
    mut page: Page,
    marker: Marker,
    now: Optional[Reading],
    after: Optional[Reading],
    top: Float64,
) raises:
    """Draw the range of a marker, with the reading before and after."""
    var facts = marker_facts(marker, MALE)
    var left = 1270.0
    var wide = 390.0
    # The range fills the middle, but for markers that run from 0.
    var span = facts.high - facts.low
    var first = max(facts.low - 0.5 * span, 0.0)
    var last = facts.high + 0.7 * span

    def at(level: Float64) {imm} -> Float64:
        return left + wide * min(
            max((level - first) / (last - first), 0.0), 1.0
        )

    var y = top + 58
    fill_rect(page.frame, left, y - 4, left + wide, y + 4, GRID)
    fill_rect(
        page.frame,
        at(facts.low),
        y - 4,
        at(facts.high),
        y + 4,
        Color(60, 130, 90),
    )
    if facts.low > 0:
        page.write(short(facts.low), at(facts.low), y + 24, 14, MUTED, CENTER)
    page.write(short(facts.high), at(facts.high), y + 24, 14, MUTED, CENTER)
    if not now:
        page.write("no reading", left, top + 32, 17, MUTED)
        return
    var level = now.value().level
    fill_disc(page.frame, at(level), y, 10, TEXT)
    fill_disc(page.frame, at(level), y, 7, CARD)
    if after:
        var new = after.value().level
        fill_disc(page.frame, at(new), y, 8, Color(255, 190, 60))
        page.write(
            String(short(level), " to ", short(new), " ", facts.unit),
            left,
            top + 34,
            23,
        )
    else:
        var shown = String(short(level), " ", facts.unit)
        page.write(shown, left, top + 34, 23)
        var right = left + page.font.text_width(shown, 23) + 18
        page.write("no prediction", right, top + 34, 17, MUTED)


def main() raises:
    var destination = example_destination(String(DEFAULT_OUTPUT))
    var arguments = argv()
    var own = len(arguments) > 2
    var text = String(EXAMPLE)
    if own:
        text = Path(String(arguments[2])).read_text()
    var readings = _readings(text)
    var needs = day_needs(Exercise(1, Duration64(0), Mass64(0)))
    var old = plate_of_diet(
        typical_western_diet(), western_foods(), needs.energy
    )
    var new = plan_plate(
        needs, long_life_foods(), LONGEST_LIFE, all_micronutrients()
    )
    # The new plate has the fruit, vegetables, whole grains, nuts and dairy
    # of the DASH diet, and none of its meats and sweet drinks.
    var shift = shift_between(old, new, dash=True)
    var filtration = 100.0
    if readings[CREATININE.value]:
        filtration = filtration_rate(
            readings[CREATININE.value].value(), AGE, MALE
        )
    var page = Page(WIDTH, HEIGHT)
    page.write(
        "Why it is in your blood, and what a new diet does to it", 24, 48, 36
    )
    page.write(
        (
            "Old diet: a typical Western plate, with white bread, beef,"
            " frankfurters and cola. New diet: the plate that meets the needs"
            " of the cells and is closest to the longest life."
        ),
        24,
        78,
        17,
        MUTED,
    )
    page.write(
        String(
            "Both have the same energy. The change: saturated fat ",
            _signed(shift.saturated),
            "% of energy, polyunsaturated ",
            _signed(shift.polyunsaturated),
            "%, soluble fiber ",
            _signed(shift.soluble_fiber.to(GRAM64)),
            " g, DHA ",
            _signed(shift.omega3.to(GRAM64)),
            " g, protein ",
            _signed(shift.protein.to(GRAM64)),
            " g, vitamin D ",
            _signed(shift.vitamin_d.to(GRAM64) * 1e6),
            " µg.",
        ),
        24,
        101,
        17,
        MUTED,
    )
    var whose = "An example person, not a real one"
    if own:
        whose = "Readings from the file"
    page.write(whose, 1120, 26, 19)
    fill_disc(page.frame, 1130, 47, 9, TEXT)
    fill_disc(page.frame, 1130, 47, 6, Color(26, 26, 25))
    page.write("before", 1144, 53, 17, MUTED)
    fill_disc(page.frame, 1220, 47, 8, Color(255, 190, 60))
    page.write("after", 1234, 53, 17, MUTED)
    fill_rect(page.frame, 1294, 43, 1322, 51, Color(60, 130, 90))
    page.write("usual range", 1330, 53, 17, MUTED)
    page.write("marker", 44, 152, 17, MUTED)
    page.write("how it gets there", 250, 152, 17, MUTED)
    page.write("what the diet does", 800, 152, 17, MUTED)
    page.write("before and after", 1270, 152, 17, MUTED)
    for i in range(MARKERS):
        var top = TOP + ROW * Float64(i)
        var facts = marker_facts(Marker(i), MALE)
        card(page, 24, top, Float64(WIDTH) - 24, top + ROW - 10)
        _ = page.wrap(facts.name, 44, top + 34, 190, 21, TEXT)
        page.write(basis_name(facts.basis), 44, top + 80, 14, MUTED)
        _ = page.reaction(facts.reaction, 250, top + 30, 19)
        _ = page.wrap(facts.reason, 250, top + 55, 510, 16)
        _ = page.wrap(facts.lever, 800, top + 40, 430, 17, TEXT)
        var after = Optional[Reading](None)
        # The gut sets how much iron it takes in, so two plates do not tell
        # what ferritin does.
        if readings[i] and Marker(i) != FERRITIN:
            after = predict(readings[i].value(), shift, filtration=filtration)
        _gauge(page, Marker(i), readings[i], after, top)
    page.write(
        (
            "The changes are means of groups in trials, or balances of mass."
            " One person can differ. This is not medical advice."
        ),
        24,
        TOP + ROW * MARKERS + 28,
        17,
        MUTED,
    )
    write_figure(page.frame, destination)
