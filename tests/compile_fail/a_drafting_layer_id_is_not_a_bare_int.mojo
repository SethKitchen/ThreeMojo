# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""A drafting layer id must be a `LayerId`, not a bare integer."""

from extensions.drafting.ids import require_layer


def main() raises:
    require_layer(0, 1)
