# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""A bare integer must not stand in for an impostor's blend."""

from objects.impostor_atlas import ImpostorOptions


def main() raises:
    var options = ImpostorOptions()
    options.blend = 1
    print(options.blend.value)
