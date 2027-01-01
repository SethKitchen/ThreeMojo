# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""A status of a report must be a `WebStatus`, not a bare integer."""

from extensions.visual.web_report import WebStatus


def main():
    var status: WebStatus = 0
    _ = status.is_valid()
