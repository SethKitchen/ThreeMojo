# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Nutrition: diet and life expectancy, body weight, meals and metabolism.

- `foods`: food groups, three diets, and the mortality of each food by its
  intake.
- `life_table`: life tables, with those of the United States for 2024.
- `longevity`: the years of life that a change of diet gives, by the
  Food4HealthyLife method, with intervals and plots.
- `population`: virtual populations that change their diet, and the share of
  the deaths that they avoid.
- `body_weight`: the body weight after a change of diet, by the NIDDK model.
- `meal`: the glucose of a meal in the stomach, the intestine and the blood.
- `metabolism`: metabolic networks, flux balance analysis and the JSON
  format of COBRA models.
- `diet_change`: the smallest change of a diet that moves metabolic fluxes.
- `community`: the growth of gut microbes on a diet, by the MICOM method.
- `needs`: what one cell needs in a day, and what the whole body needs.
- `molecules`: the 40 molecules that one cell holds, and the stock of each.
- `requirements`: the vitamins, minerals, fats and amino acids that food must
  bring.
- `food_table`: the nutrients and measures of 7793 foods, and the sum of a day.
- `dash`: how close a diet is to the DASH diet.
- `digestion`: the parts of 16 foods, and where each gram of them goes.
- `plate`: the foods that meet the needs, by a linear program.
- `blood`: why a marker is in the blood, and how a diet moves it.
- `harm`: what too much of a food does, from the food to the organ.
- `explain`: how much of the longest-life diet the needs explain.

The results are estimates of published models. They are not medical advice.
See the wiki pages Nutrition and longevity, Metabolic networks, Cell needs
and digestion, Molecules in a cell, Harm from too much food, Reasons for the
long-life diet, and Blood markers and diet.
"""
