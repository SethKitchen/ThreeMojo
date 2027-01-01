# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""A level of a finding must be a `LabLevel`, not a bare integer."""

from extensions.health.lab_tests import LabLevel


def main():
    var level: LabLevel = 0
    _ = level.is_valid()
