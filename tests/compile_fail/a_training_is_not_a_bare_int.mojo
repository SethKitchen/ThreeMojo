# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""A kind of training must be a `Training`, not a bare integer."""

from extensions.health.blood_pressure import Training


def main():
    var training: Training = 0
    _ = training.is_valid()
