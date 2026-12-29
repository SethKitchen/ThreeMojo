# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""A food group must be a `FoodGroup`, not a bare integer."""

from extensions.nutrition.foods import FoodGroup


def main():
    var group: FoodGroup = 0
    _ = group.is_valid()
