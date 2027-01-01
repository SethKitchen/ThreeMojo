# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""A day must be a `Day`, not a bare integer."""

from extensions.health.instant import Day


def main():
    var day: Day = 0
    _ = day.is_valid()
