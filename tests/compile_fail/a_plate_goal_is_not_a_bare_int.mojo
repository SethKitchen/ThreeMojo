# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""A `PlateGoal` must not come from a bare integer."""

from extensions.nutrition.plate import PlateGoal


def main():
    var goal: PlateGoal = 0
    _ = goal.is_valid()
