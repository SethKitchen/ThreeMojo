# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""A span of a risk must be a `RiskSpan`, not a bare integer."""

from extensions.health.heart_risk import RiskSpan


def main():
    var span: RiskSpan = 0
    _ = span.is_valid()
