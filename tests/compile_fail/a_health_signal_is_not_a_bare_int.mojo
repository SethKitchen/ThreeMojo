# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""A health signal must be a `Signal`, not a bare integer."""

from extensions.health.signals import Signal


def main():
    var signal: Signal = 0
    _ = signal.is_valid()
