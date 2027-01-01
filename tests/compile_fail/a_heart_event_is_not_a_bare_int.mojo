# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""A heart event must be a `HeartEvent`, not a bare integer."""

from extensions.health.heart_risk import HeartEvent


def main():
    var event: HeartEvent = 0
    _ = event.is_valid()
