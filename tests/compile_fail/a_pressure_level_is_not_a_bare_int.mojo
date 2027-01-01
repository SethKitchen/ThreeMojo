# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""A level of blood pressure must be a `PressureLevel`, not a bare integer."""

from extensions.health.blood_pressure import PressureLevel


def main():
    var level: PressureLevel = 0
    _ = level.is_valid()
