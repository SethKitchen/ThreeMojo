# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""A nutrient of the food table must be a `FoodNutrient`, not a bare integer."""

from extensions.nutrition.food_table import FoodNutrient


def main():
    var nutrient: FoodNutrient = 0
    _ = nutrient.is_valid()
