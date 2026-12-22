# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Mojo 1.3.0 destroys a field that has no value yet.

A loop inside a loop names `self` in `__init__` before the last field has a
value. The first store to that field then runs the destructor on the memory
that was there. See docs/wiki/Mojo-compiler-faults.md.

    mojo run --num-threads 1 docs/mojo-compiler-issue/repro_init.mojo

A correct compiler prints `made` first. Mojo 1.3.0 prints a `del` line before
it, for a field that never had a value.
"""


struct Loud(Movable):
    var id: Int

    def __init__(out self, id: Int):
        self.id = id

    def __deinit__(deinit self):
        print("del", self.id)


struct Pair(Movable):
    var a: Loud
    var b: Loud

    def __init__(out self):
        self.a = Loud(1)
        for t in range(2):
            for k in range(3):
                self.a.id += t * 3 + k
        self.b = Loud(2)
        print("made")


def main():
    var pair = Pair()
    print("sum", pair.a.id + pair.b.id)
