# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""A drafting text anchor must be a `TextAnchor`, not a bare integer."""

from extensions.drafting.ids import require_text_anchor


def main() raises:
    require_text_anchor(1)
