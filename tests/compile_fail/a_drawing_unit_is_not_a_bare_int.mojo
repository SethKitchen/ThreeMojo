# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""A drawing unit must be a `DrawingUnit`, not a bare integer."""

from extensions.drafting.ids import require_drawing_unit


def main() raises:
    require_drawing_unit(1)
