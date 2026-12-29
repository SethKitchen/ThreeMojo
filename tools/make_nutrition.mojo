# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Write the synthetic metabolic networks of the nutrition tests.

    mojo run --num-threads 1 -I . tools/make_nutrition.mojo

It writes `assets/nutrition/network_0.json` to `network_2.json`, in the JSON
format of COBRA models. Each network has 20 metabolites. The first 8 have an
exchange reaction. Each of the others has a reaction that makes it from
metabolites before it, and 10 more reactions run either way between random
metabolites. The reaction `growth` uses the last 3 metabolites.

`assets/nutrition/make_nutrition.py` then solves them by COBRApy and HiGHS.
"""

from extensions.numerics.noise import Xorshift64
from tools._fixtures import SEED, write_text

comptime METABOLITES = 20
comptime TRADED = 8
comptime EXTRA = 10


def _pick(mut noise: Xorshift64, count: Int) -> Int:
    """Return a random index below a count."""
    return Int(noise.uniform() * Float64(count))


def _reaction(name: String, parts: String, lower: Int, upper: Int) -> String:
    """Return the JSON object of a reaction."""
    return String(
        '    {"id": "',
        name,
        '", "metabolites": {',
        parts,
        '}, "lower_bound": ',
        lower,
        ', "upper_bound": ',
        upper,
        "}",
    )


def _part(metabolite: Int, amount: Int) -> String:
    """Return the JSON member of a metabolite of a reaction."""
    return String('"m', metabolite, '": ', amount)


def _network(mut noise: Xorshift64, number: Int) -> String:
    """Return the JSON text of a random network."""
    var metabolites = String()
    for m in range(METABOLITES):
        metabolites += String(",\n" if m > 0 else "", '    {"id": "m', m, '"}')
    var reactions = List[String]()
    for m in range(TRADED):
        reactions.append(
            _reaction(
                String("EX_m", m), _part(m, -1), -2 - _pick(noise, 9), 1000
            )
        )
    for m in range(TRADED, METABOLITES):
        var first = _pick(noise, m)
        var second = (first + 1 + _pick(noise, m - 1)) % m
        reactions.append(
            _reaction(
                String("make_m", m),
                String(
                    _part(first, -1 - _pick(noise, 2)),
                    ", ",
                    _part(second, -1),
                    ", ",
                    _part(m, 1 + _pick(noise, 2)),
                ),
                0,
                1000,
            )
        )
    for k in range(EXTRA):
        var first = _pick(noise, METABOLITES)
        var second = (first + 1 + _pick(noise, METABOLITES - 1)) % METABOLITES
        reactions.append(
            _reaction(
                String("turn_", k),
                String(_part(first, -1), ", ", _part(second, 1)),
                -5,
                5,
            )
        )
    reactions.append(
        _reaction(
            "growth",
            String(
                _part(METABOLITES - 3, -1),
                ", ",
                _part(METABOLITES - 2, -2),
                ", ",
                _part(METABOLITES - 1, -1),
            ),
            0,
            1000,
        )
    )
    var listed = String()
    for k in range(len(reactions)):
        listed += String(",\n" if k > 0 else "", reactions[k])
    return String(
        '{\n  "metabolites": [\n',
        metabolites,
        '\n  ],\n  "reactions": [\n',
        listed,
        '\n  ],\n  "genes": [],\n  "id": "network_',
        number,
        '",\n  "compartments": {},\n  "version": "1"\n}\n',
    )


def main() raises:
    var noise = Xorshift64(SEED)
    for number in range(3):
        write_text(
            String("assets/nutrition/network_", number, ".json"),
            _network(noise, number),
        )
