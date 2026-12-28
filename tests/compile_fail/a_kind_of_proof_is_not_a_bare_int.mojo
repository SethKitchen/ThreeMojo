# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""A `Proof` must not come from a bare integer."""

from extensions.nutrition.harm import Proof


def main():
    var proof: Proof = 0
    _ = proof.is_valid()
