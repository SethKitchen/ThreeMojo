# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""A heart rate zone must be a `HeartZone`, not a bare integer."""

from extensions.health.heart import HeartZone


def main():
    var zone: HeartZone = 0
    _ = zone.is_valid()
