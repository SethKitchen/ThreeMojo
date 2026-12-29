# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""A drafting entity kind must be an `EntityKind`, not a bare integer."""

from extensions.drafting.ids import require_entity_kind


def main() raises:
    require_entity_kind(1)
