# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Three taxa of gut microbes share one fiber, at every trade-off.

    mojo run --num-threads 1 -I . examples/gut_community.mojo [out/gut-community.png]

The page is Metabolic networks. The three networks are small models for
teaching, with a balance of carbon. The first taxon ferments glucose to
acetate and lactate by the bifid shunt. The second ferments glucose to
lactate alone, and gets less from it. The third turns lactate and acetate
into butyrate, and cannot use glucose. The medium holds 10 mmol of glucose
from fiber for one gram of community in one hour.

The horizontal axis is the trade-off, from 0.5 at the left edge to 1 at the
right edge. The blue, orange and green curves are the growth rates of the
three taxa. The red curve is the butyrate that the community gives off, in
units of 5 mmol. A gray line marks each 0.375 in height, up to 2.25.

The program prints the rates and the butyrate at three trade-offs.
"""

from extensions.imaging.overlay import draw_line
from extensions.imaging.transfer import Rgba
from extensions.nutrition.community import (
    CommunityMember,
    Medium,
    grow_community,
)
from extensions.nutrition.metabolism import MetabolicNetwork
from render.framebuffer import Color, Framebuffer
from render.png import encode
from std.pathlib import Path
from tools._example_output import example_destination

comptime DEFAULT_OUTPUT = "out/gut-community.png"
comptime WIDTH = 720
comptime HEIGHT = 360
comptime TOP = 2.25
comptime LEAST = 0.5
# The biomass of 1 mmol of ATP, in grams.
comptime YIELD = 0.03


def _taxon(
    foods: List[String],
    used: List[Float64],
    wastes: List[String],
    made: List[Float64],
    energy: Float64,
    abundance: Float64,
) raises -> CommunityMember:
    """Return a taxon with one fermentation, which gives ATP for growth."""
    var network = MetabolicNetwork()
    var members = List[Int]()
    var amounts = List[Float64]()
    for k in range(len(foods)):
        members.append(network.add_metabolite(foods[k]))
        amounts.append(-used[k])
    for k in range(len(wastes)):
        members.append(network.add_metabolite(wastes[k]))
        amounts.append(made[k])
    for k in range(len(members)):
        _ = network.add_reaction(
            String("EX_", network.metabolites[k]), [members[k]], [-1], 0, 1000
        )
    var atp = network.add_metabolite("atp")
    members.append(atp)
    amounts.append(energy)
    _ = network.add_reaction("ferment", members^, amounts^, 0, 1000)
    var growth = network.add_reaction("growth", [atp], [-1.0 / YIELD], 0, 1000)
    return CommunityMember(network^, growth, abundance)


def _curve(mut image: Framebuffer, heights: List[Float64], color: Rgba) raises:
    """Draw a curve over the whole width, three pixels thick."""
    for k in range(1, len(heights)):
        var x0 = (k - 1) * (WIDTH - 1) // (len(heights) - 1)
        var x1 = k * (WIDTH - 1) // (len(heights) - 1)
        var y0 = Int((1.0 - heights[k - 1] / TOP) * Float64(HEIGHT - 1))
        var y1 = Int((1.0 - heights[k] / TOP) * Float64(HEIGHT - 1))
        for shift in range(-1, 2):
            draw_line(image, x0, y0 + shift, x1, y1 + shift, color)


def main() raises:
    var destination = example_destination(String(DEFAULT_OUTPUT))
    var members = List[CommunityMember]()
    members.append(
        _taxon(["glucose"], [2], ["acetate", "lactate"], [3, 2], 5, 0.4)
    )
    members.append(_taxon(["glucose"], [1], ["lactate"], [2], 2, 0.3))
    members.append(
        _taxon(
            ["lactate", "acetate"], [4, 2], ["butyrate", "co2"], [3, 4], 1, 0.3
        )
    )
    var medium = Medium()
    medium.add("glucose", 10)
    var curves = List[List[Float64]](length=4, fill=List[Float64]())
    var steps = 50
    for k in range(steps + 1):
        var tradeoff = LEAST + (1.0 - LEAST) * Float64(k) / Float64(steps)
        var growth = grow_community(members, medium, tradeoff)
        for m in range(3):
            curves[m].append(growth.rates[m])
        curves[3].append(growth.trade("butyrate") / 5.0)
    var image = Framebuffer(WIDTH, HEIGHT, Color(255, 255, 255))
    for line in range(1, 6):
        var y = HEIGHT - 1 - line * (HEIGHT - 1) // 6
        draw_line(image, 0, y, WIDTH - 1, y, Rgba(0.86, 0.86, 0.88, 1))
    var colors = [
        Rgba(0.16, 0.42, 0.78, 1),
        Rgba(0.92, 0.55, 0.16, 1),
        Rgba(0.2, 0.62, 0.36, 1),
        Rgba(0.8, 0.2, 0.25, 1),
    ]
    for c in range(4):
        _curve(image, curves[c], colors[c])
    Path(destination).write_bytes(encode(image))
    for tradeoff in [0.5, 0.9, 1.0]:
        var growth = grow_community(members, medium, tradeoff)
        print(
            "Trade-off",
            tradeoff,
            ": rates",
            round(growth.rates[0], 3),
            round(growth.rates[1], 3),
            round(growth.rates[2], 3),
            "; butyrate",
            round(growth.trade("butyrate"), 2),
            "mmol",
        )
    print("Wrote", destination)
