# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""A bare integer must not stand in for the light of a shadow context."""

from materials.context_nodes import builtin_shadow_context
from materials.nodes import NodeGraph


def main() raises:
    var graph = NodeGraph()
    builtin_shadow_context(graph, graph.float(1), 0)
    print(len(graph.compile().code))
