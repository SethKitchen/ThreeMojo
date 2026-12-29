# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""A `Basis` must not come from a bare integer."""

from extensions.nutrition.blood import Basis


def main():
    var basis: Basis = 0
    _ = basis.is_valid()
