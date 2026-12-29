# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""A drafting text style id must be a `TextStyleId`, not a bare integer."""

from extensions.drafting.ids import require_text_style


def main() raises:
    require_text_style(0, 1)
