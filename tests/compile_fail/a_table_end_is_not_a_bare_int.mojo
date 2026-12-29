# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""The end of a life table must be a `TableEnd`, not a bare integer."""

from extensions.nutrition.life_table import TableEnd


def main():
    var end: TableEnd = 0
    _ = end.is_valid()
