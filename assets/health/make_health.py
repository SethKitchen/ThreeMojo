# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Compute the expected values of the health tests by Python libraries.

    python3 make_health.py > health_expected.txt

Run it in this directory with numpy 2.6.0, pandas 3.1.2 and scipy 1.18.1.
`tools/make_health.mojo` writes the `export.xml` that it reads. The XML
parser is that of Python, on the text after the faulty DTD.

The totals, the sleep and the regularity use one place for each second of the
35 days, so they share no method with the Mojo code. The output has these
lines:

- `total NAME DAY VALUE` with a total of a day, each second counted once.
- `plain DAY VALUE` with the plain sum of the steps of a day.
- `mean NAME DAY VALUE` with the mean of a day.
- `unusual DAY USUAL SCORE` for the resting heart rate, by
  `median_abs_deviation` of scipy.
- `trend RATE LOW HIGH WEIGHT` with the line through the weight, by
  `linregress` of scipy.
- `asleep DAY HOURS` with the sleep of a night, and `deep DAY HOURS`.
- `regularity SRI` with the Sleep Regularity Index.
- `zones NUMBER MINUTES...` with the minutes of a workout in each zone, and
  `impulse NUMBER VALUE` with its training impulse.
- `food NAME MEAN DAYS` with the mean of a nutrient over the logged days.
"""

import datetime
import xml.etree.ElementTree as ElementTree

import numpy as np
import pandas as pd
from scipy.stats import linregress, median_abs_deviation, t

WATCH = "Synthetic Watch"
PHONE = "Synthetic Phone"
SLEEP_APP = "Synthetic Sleep & Rest"
DAY = 86400
QUANTITY = "HKQuantityTypeIdentifier"

text = open("export.xml", encoding="utf-8").read()
root = ElementTree.fromstring(text[text.index("<HealthData locale"):])


def moment(value):
    at = datetime.datetime.strptime(value, "%Y-%m-%d %H:%M:%S %z")
    return int(at.timestamp()), int(at.utcoffset().total_seconds())


rows = []
for r in root.iter("Record"):
    start, offset = moment(r.get("startDate"))
    end, _ = moment(r.get("endDate"))
    rows.append(
        (
            r.get("type").replace(QUANTITY, ""),
            r.get("sourceName"),
            start,
            end,
            offset,
            r.get("value"),
        )
    )
records = pd.DataFrame(
    rows, columns=["kind", "source", "start", "end", "offset", "value"]
)
records["day"] = (records.start + records.offset) // DAY
first = int(records.start.min() // DAY - 2) * DAY
size = int(records.end.max() - first + 2 * DAY)


def quantity(name):
    part = records[records.kind == name].copy()
    part["value"] = part.value.astype(float)
    return part


def total(name):
    """Share out each sample over its seconds, the best source first."""
    part = quantity(name)
    taken = np.zeros(size, bool)
    out = {}
    for source in (WATCH, PHONE, SLEEP_APP):
        mine = part[part.source == source]
        fresh = taken.copy()
        for r in mine.itertuples():
            at = np.arange(r.start, r.end)
            fresh[r.start - first : r.end - first] = True
            at = at[~taken[r.start - first : r.end - first]]
            share = r.value / (r.end - r.start)
            days, counts = np.unique((at + r.offset) // DAY, return_counts=True)
            for day, count in zip(days, counts):
                out[int(day)] = out.get(int(day), 0) + share * count
        taken = fresh
    return dict(sorted(out.items()))


for name in ("StepCount", "ActiveEnergyBurned", "AppleExerciseTime"):
    for day, value in total(name).items():
        print("total", name, day, repr(float(value)))
for day, value in quantity("StepCount").groupby("day").value.sum().items():
    print("plain", day, repr(float(value)))

for name in ("RestingHeartRate", "HeartRateVariabilitySDNN"):
    for day, value in quantity(name).groupby("day").value.mean().items():
        print("mean", name, day, repr(float(value)))

resting = quantity("RestingHeartRate").groupby("day").value.mean()
for day, value in resting.items():
    recent = resting[(resting.index < day) & (resting.index >= day - 28)]
    if len(recent) < 14:
        continue
    score = (value - recent.median()) / median_abs_deviation(
        recent, scale=1 / 1.4826
    )
    if abs(score) >= 3:
        print("unusual", day, repr(float(recent.median())), repr(float(score)))

mass = quantity("BodyMass").groupby("day").value.mean() * 0.45359237
line = linregress(mass.index - mass.index.max(), mass)
half = t.ppf(0.975, len(mass) - 2) * line.stderr
print(
    "trend",
    *(
        repr(float(v))
        for v in (line.slope, line.slope - half, line.slope + half, line.intercept)
    ),
)

# The sleep by the local clock, where a night starts at 18:00.
sleep = records[records.kind == "HKCategoryTypeIdentifierSleepAnalysis"].copy()
sleep["stage"] = sleep.value.str.replace("HKCategoryValueSleepAnalysis", "")
sleep["place"] = sleep.start + sleep.offset + 21600
sleep["night"] = sleep.place // DAY
nights = {}
for night, part in sleep[sleep.stage.str.startswith("Asleep")].groupby("night"):
    source = next(s for s in (WATCH, PHONE, SLEEP_APP) if (part.source == s).any())
    clock = np.zeros(DAY, bool)
    deep = 0
    for r in part[part.source == source].itertuples():
        at = r.place % DAY
        clock[at : at + r.end - r.start] = True
        deep += r.end - r.start if r.stage == "AsleepDeep" else 0
    nights[int(night)] = clock
    print("asleep", night, repr(float(clock.sum() / 3600)))
    print("deep", night, repr(float(deep / 3600)))
same = [
    (nights[n] == nights[n + 1]).mean() for n in nights if n + 1 in nights
]
print("regularity", repr(float(200 * np.mean(same) - 100)))

# A rest of 58 and a top of 178, in a man.
rates = quantity("HeartRate").sort_values("start")
for number, w in enumerate(root.iter("Workout")):
    start, _ = moment(w.get("startDate"))
    end, _ = moment(w.get("endDate"))
    mine = rates[(rates.start >= start) & (rates.start < end)]
    gap = np.diff(np.append(mine.start, end)).clip(max=60) / 60
    share = ((mine.value - 58) / (178 - 58)).clip(0, 1).to_numpy()
    zone = np.digitize(share, [0.3, 0.4, 0.6, 0.9])
    minutes = np.bincount(zone, weights=gap, minlength=5)
    print("zones", number, *(repr(float(v)) for v in minutes))
    impulse = (gap * share * 0.64 * np.exp(1.92 * share)).sum()
    print("impulse", number, repr(float(impulse)))

for name in ("Protein", "Carbohydrates", "Iron", "Fiber", "Sodium", "VitaminC", "VitaminD"):
    each = quantity("Dietary" + name).groupby("day").value.sum()
    print("food", name, repr(float(each.mean())), len(each))
