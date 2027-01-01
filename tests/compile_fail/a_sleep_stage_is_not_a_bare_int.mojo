# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""A stage of sleep must be a `SleepStage`, not a bare integer."""

from extensions.health.records import SleepStage


def main():
    var stage: SleepStage = 0
    _ = stage.is_valid()
