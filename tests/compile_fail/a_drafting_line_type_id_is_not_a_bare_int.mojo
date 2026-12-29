# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""A drafting line type id must be a `LineTypeId`, not a bare integer."""

from extensions.drafting.ids import require_line_type


def main() raises:
    require_line_type(0, 1)
