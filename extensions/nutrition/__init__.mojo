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

The results are estimates of published models. They are not medical advice.
See the wiki pages Nutrition and longevity, and Metabolic networks.
"""
