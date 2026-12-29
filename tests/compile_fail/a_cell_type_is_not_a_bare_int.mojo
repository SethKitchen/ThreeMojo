# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""A `CellType` must not come from a bare integer."""

from extensions.nutrition.needs import CellType


def main():
    var cell: CellType = 0
    _ = cell.is_valid()
