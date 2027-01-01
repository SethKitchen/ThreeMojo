# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""A bare integer must not stand in for a pass's denoiser."""

from postprocessing.composer import ssgi_pass


def main() raises:
    print(ssgi_pass(denoise=True, denoiser=1).denoiser.value)
