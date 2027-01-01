# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""A habit must be a `Habit`, not a bare integer."""

from extensions.health.habits import Habit


def main():
    var habit: Habit = 0
    _ = habit.is_valid()
