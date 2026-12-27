# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""A `Marker` must not come from a bare integer."""

from extensions.nutrition.blood import Marker


def main():
    var marker: Marker = 0
    _ = marker.is_valid()
