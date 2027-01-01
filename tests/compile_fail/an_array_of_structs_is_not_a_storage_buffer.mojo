# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""An array of structs must not stand in for a buffer of floats: pass one
of its members, such as `particles.member("life")`."""

from materials.compute_nodes import (
    ComputeKernel,
    StorageBufferStore,
    StorageStruct,
    StorageStructMember,
)
from materials.nodes import NODE_FLOAT


def main() raises:
    var store = StorageBufferStore()
    var type = StorageStruct([StorageStructMember("life", NODE_FLOAT)])
    var particles = store.instanced_array(4, type)
    var kernel = ComputeKernel()
    var zero = kernel.graph.float(0)
    _ = kernel.atomic_add(particles, zero, zero)
