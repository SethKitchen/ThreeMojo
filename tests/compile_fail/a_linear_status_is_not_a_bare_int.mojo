# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""A linear program status must be a `LinearStatus`, not a bare integer."""

from extensions.numerics.linear_program import LinearStatus


def main():
    var status: LinearStatus = 0
    _ = status.is_valid()
