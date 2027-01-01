# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Health records of a watch and a phone, and what they say to change.

- `apple_export` reads the export of the Health app of Apple.
- `records` holds the samples, the sleep, the workouts and the rings.
- `signals` names the 55 measurements, with their units.
- `instant` has the days and the times of the records.
- `daily` gives one number for each day, and finds unusual days.
- `sleep` joins the spans of sleep into nights, and rates their regularity.
- `heart` has the zones, the training load and the cardio fitness.
- `energy` gives what a person uses and eats, from a watch and a scale.
- `food_log` compares the log of an app with the needs of the body.
- `habits` gives the hazard of steps, exercise and sleep.
- `advice` ranks habits and foods by the years of life that go with them.
- `blood_pressure` names the level of a pressure, and what lowers it.
- `heart_risk` gives the risk of a heart attack, a stroke or heart failure.
- `lab_tests` reads the values of a laboratory report.

It works with `extensions.nutrition`. This package holds functions and
published numbers, and no data of a person. Keep an export out of a
repository.
"""
