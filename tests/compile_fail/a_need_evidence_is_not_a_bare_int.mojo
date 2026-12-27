# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""An `Evidence` must not come from a bare integer."""

from extensions.nutrition.needs import Evidence


def main():
    var evidence: Evidence = 0
    _ = evidence.is_valid()
