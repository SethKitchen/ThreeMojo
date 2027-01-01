# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""A storage struct must not stand in for a buffer: pass one of its
members, such as `queue.member("length")`."""

from materials.compute_nodes import (
    ComputeKernel,
    StorageBufferStore,
    StorageStruct,
    StorageStructMember,
)
from materials.nodes import NODE_FLOAT


def main() raises:
    var store = StorageBufferStore()
    var type = StorageStruct([StorageStructMember("length", NODE_FLOAT)])
    var queue = store.storage_struct([0], type)
    var kernel = ComputeKernel()
    var zero = kernel.graph.float(0)
    _ = kernel.atomic_add(queue, zero, zero)
