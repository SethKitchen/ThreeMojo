# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Metabolic networks, diet changes and communities.

`assets/nutrition/nutrition_expected.txt` holds the answers of COBRApy
0.32.1, HiGHS 1.16.1 and scipy 1.18.1 for the networks beside it. See
`assets/nutrition/make_nutrition.py`.
"""

from extensions.nutrition.community import (
    CommunityMember,
    Medium,
    _least_squares,
    grow_community,
)
from extensions.nutrition.diet_change import (
    FluxTarget,
    FoodItem,
    optimize_diet,
)
from extensions.nutrition.foods import GRAM64, KILOJOULE64
from extensions.nutrition.metabolism import (
    FluxGoal,
    MAXIMIZE_FLUX,
    MINIMIZE_FLUX,
    MetabolicNetwork,
    flux_balance,
    flux_range,
    goal_cost,
    read_cobra_json,
)
from extensions.numerics.linear_program import (
    LP_INFEASIBLE,
    LP_OPTIMAL,
    LinearProgram,
)
from extensions.numerics.noise import Xorshift64
from std.math import inf
from std.testing import (
    TestSuite,
    assert_almost_equal,
    assert_equal,
    assert_false,
    assert_raises,
    assert_true,
)
from units.si import Energy64, Mass64

comptime INF = inf[DType.float64]()


def _expected(name: String) raises -> List[Float64]:
    var text = open("assets/nutrition/nutrition_expected.txt", "r").read()
    var out = List[Float64]()
    for line in text.splitlines():
        if not String(line).startswith(name + " "):
            continue
        var parts = line.split(" ")
        for k in range(1, len(parts)):
            out.append(atof(String(parts[k])))
    return out^


def _network(number: Int) raises -> MetabolicNetwork:
    var name = String("assets/nutrition/network_", number, ".json")
    return read_cobra_json(open(name, "r").read())


def test_against_cobrapy() raises:
    var most = _expected("fba")
    var ranges = _expected("fva")
    for n in range(3):
        var network = _network(n)
        assert_equal(len(network.metabolites), 20)
        assert_equal(len(network.exchanges()), 8)
        var growth = network.reaction("growth")
        var best = flux_balance(network, growth, MAXIMIZE_FLUX)
        assert_true(best.status == LP_OPTIMAL)
        assert_almost_equal(best.objective, most[n], atol=1e-9)
        # The fluxes balance each metabolite.
        var made = List[Float64](length=20, fill=0.0)
        for r in range(len(network.reactions)):
            for k in range(len(network.members[r])):
                made[network.members[r][k]] += (
                    best.values[r] * network.amounts[r][k]
                )
        for m in range(20):
            assert_almost_equal(made[m], 0, atol=1e-9)
        for m in range(8):
            var ends = flux_range(
                network, growth, 0.9, network.reaction(String("EX_m", m))
            )
            assert_almost_equal(ends[0], ranges[16 * n + 2 * m], atol=1e-6)
            assert_almost_equal(ends[1], ranges[16 * n + 2 * m + 1], atol=1e-6)


def _chain() raises -> MetabolicNetwork:
    # sugar -> 2 acid; 3 acid -> growth.
    var out = MetabolicNetwork()
    var sugar = out.add_metabolite("sugar")
    var acid = out.add_metabolite("acid")
    _ = out.add_reaction("EX_sugar", [sugar], [-1], -10, 1000)
    _ = out.add_reaction("EX_acid", [acid], [-1], 0, 1000)
    _ = out.add_reaction("split", [sugar, acid], [-1, 2], 0, 1000)
    _ = out.add_reaction("growth", [acid], [-3], 0, 1000)
    return out^


def test_network_rules() raises:
    var chain = _chain()
    assert_equal(chain.metabolite("acid"), 1)
    # The most growth uses all of the sugar: 2 10 / 3.
    assert_almost_equal(
        flux_balance(chain, 3, MAXIMIZE_FLUX).objective, 20.0 / 3.0, rtol=1e-12
    )
    assert_almost_equal(
        flux_balance(chain, 0, MINIMIZE_FLUX).objective, -10, rtol=1e-12
    )
    var ends = flux_range(chain, 3, 0.5, 1)
    assert_almost_equal(ends[0], 0, atol=1e-9)
    assert_almost_equal(ends[1], 10, atol=1e-6)
    chain.set_bounds(3, 100, 1000)
    var none = flux_balance(chain, 3, MAXIMIZE_FLUX)
    assert_true(none.status == LP_INFEASIBLE)
    with assert_raises(contains="no steady state"):
        _ = flux_range(chain, 3, 0.5, 1)
    assert_true(MINIMIZE_FLUX.is_valid())
    assert_false(FluxGoal(2).is_valid())
    assert_false(FluxGoal(-1).is_valid())
    with assert_raises(contains="flux goal"):
        _ = goal_cost(FluxGoal(2))


def test_network_refusals() raises:
    var chain = _chain()
    with assert_raises(contains="two metabolites acid"):
        _ = chain.add_metabolite("acid")
    with assert_raises(contains="two reactions split"):
        _ = chain.add_reaction("split", [0], [1], 0, 1)
    with assert_raises(contains="one amount"):
        _ = chain.add_reaction("new", [0], [1, 2], 0, 1)
    for m in [-1, 2]:
        with assert_raises(contains="not there"):
            _ = chain.add_reaction("new", [m], [1], 0, 1)
    with assert_raises(contains="out of order"):
        _ = chain.add_reaction("new", [0], [1], 2, 1)
    with assert_raises(contains="out of order"):
        chain.set_bounds(0, 2, 1)
    for r in [-1, 4]:
        with assert_raises(contains="no reaction"):
            chain.set_bounds(r, 0, 1)
    with assert_raises(contains="no metabolite salt"):
        _ = chain.metabolite("salt")
    with assert_raises(contains="no reaction burn"):
        _ = chain.reaction("burn")
    for share in [-0.1, 1.1]:
        with assert_raises(contains="share of a flux"):
            _ = flux_range(chain, 3, share, 1)
    chain.set_bounds(0, -10, -5)
    with assert_raises(contains="0 or more"):
        _ = flux_range(chain, 0, 0.5, 1)
    with assert_raises(contains="needs metabolites and reactions"):
        _ = read_cobra_json('{"metabolites": []}')
    with assert_raises(contains="no id"):
        _ = read_cobra_json('{"metabolites": [{}], "reactions": []}')
    with assert_raises(contains="two bounds"):
        _ = read_cobra_json(
            '{"metabolites": [], "reactions": [{"id": "a", "metabolites": {},'
            ' "lower_bound": 0}]}'
        )


def _food(
    name: String, amount: Float64, most: Float64, energy: Float64
) raises -> FoodItem:
    return FoodItem(
        name,
        Mass64(amount, GRAM64),
        Mass64(most, GRAM64),
        Energy64(energy, KILOJOULE64),
    )


def test_diet_change_against_scipy() raises:
    var expected = _expected("diet")
    var network = _network(0)
    var bread = _food("bread", 10, 50, 10)
    bread.add_nutrient("m0", 0.5)
    bread.add_nutrient("m1", 0.3)
    bread.add_nutrient("m2", 0.2)
    var beans = _food("beans", 0, 50, 12)
    var contents: List[Float64] = [0.4, 0.1, 0.2, 0.3, 0.1]
    for m in range(5):
        beans.add_nutrient(String("m", m + 3), contents[m])
    var growth = network.reaction("growth")
    var out = optimize_diet(
        network,
        [bread^, beans^],
        [FluxTarget(growth, MAXIMIZE_FLUX, 20)],
        Energy64(100, KILOJOULE64),
        Energy64(300, KILOJOULE64),
    )
    assert_true(out.status == LP_OPTIMAL)
    assert_almost_equal(out.points, expected[0], atol=1e-8)
    var moved = 0.0
    var energy = 100.0
    for k in range(2):
        moved += abs(out.changes[k].to(GRAM64))
        energy += out.changes[k].to(GRAM64) * (10.0 + 2.0 * Float64(k))
    assert_almost_equal(moved - 20 * out.fluxes[growth], out.points, atol=1e-8)
    assert_true(100 - 1e-6 <= energy <= 300 + 1e-6)


def test_diet_change_by_hand() raises:
    # A gram of candy has 1 sugar, which gives 2/3 of growth.
    var chain = _chain()
    var candy = _food("candy", 6, INF, 17)
    candy.add_nutrient("sugar", 1)
    # Growth at 1 point is worth 2/3 a gram: no more candy, and all of the
    # present candy is worth less than its removal costs.
    var still = optimize_diet(
        chain, [candy.copy()], [FluxTarget(3, MAXIMIZE_FLUX)]
    )
    assert_almost_equal(still.changes[0].to(GRAM64), 0, atol=1e-9)
    assert_almost_equal(still.fluxes[3], 4, atol=1e-9)
    # At 3 points it is worth 2 a gram, up to the most energy.
    var more = optimize_diet(
        chain,
        [candy.copy()],
        [FluxTarget(3, MAXIMIZE_FLUX, 3)],
        most_energy=Energy64(170, KILOJOULE64),
    )
    assert_almost_equal(more.changes[0].to(GRAM64), 4, atol=1e-9)
    assert_almost_equal(more.points, 4 - 20, atol=1e-8)
    # A gram of acid that must leave costs 2 points: remove the candy.
    chain.set_bounds(3, 0, 0)
    chain.set_bounds(0, -1000, 0)
    var less = optimize_diet(
        chain, [candy.copy()], [FluxTarget(1, MINIMIZE_FLUX, 1)]
    )
    assert_almost_equal(less.fluxes[1], 0, atol=1e-9)
    # Two foods share the row of a nutrient.
    var fruit = _food("fruit", 0, 100, 2)
    fruit.add_nutrient("sugar", 0.1)
    chain.set_bounds(3, 5, 1000)
    var both = optimize_diet(
        chain,
        [candy.copy(), fruit^],
        [FluxTarget(3, MAXIMIZE_FLUX, 0.001)],
        most_energy=Energy64(1000, KILOJOULE64),
    )
    assert_almost_equal(both.changes[0].to(GRAM64), 1.5, atol=1e-9)
    assert_almost_equal(both.changes[1].to(GRAM64), 0, atol=1e-9)
    chain.set_bounds(3, 500, 1000)
    var never = optimize_diet(
        chain,
        [candy^],
        [FluxTarget(3, MAXIMIZE_FLUX)],
        most_energy=Energy64(10, KILOJOULE64),
    )
    assert_true(never.status == LP_INFEASIBLE)
    assert_equal(len(never.changes), 0)


def test_diet_change_refusals() raises:
    var chain = _chain()
    var stone = _food("stone", 1, 2, 0)
    var target = FluxTarget(3, MAXIMIZE_FLUX)
    with assert_raises(contains="a food and a target"):
        _ = optimize_diet(chain, List[FoodItem](), [target])
    with assert_raises(contains="a food and a target"):
        _ = optimize_diet(chain, [stone.copy()], List[FluxTarget]())
    var hidden = chain.add_metabolite("hidden")
    assert_equal(hidden, 2)
    stone.add_nutrient("hidden", 1)
    with assert_raises(contains="no exchange of hidden"):
        _ = optimize_diet(chain, [stone.copy()], [target])
    for content in [-1.0, INF]:
        with assert_raises(contains="content of a food"):
            stone.add_nutrient("acid", content)
    with assert_raises(contains="0 to its most"):
        _ = _food("less", -1, 2, 0)
    with assert_raises(contains="0 to its most"):
        _ = _food("more", 3, 2, 0)
    with assert_raises(contains="must be finite"):
        _ = _food("endless", INF, INF, 0)
    for energy in [-1.0, INF]:
        with assert_raises(contains="energy of a food"):
            _ = _food("odd", 1, 2, energy)
    for weight in [-1.0, INF]:
        with assert_raises(contains="weight of a food"):
            _ = FoodItem("odd", Mass64(1), Mass64(1), Energy64(0), weight)
    with assert_raises(contains="flux goal"):
        _ = FluxTarget(0, FluxGoal(2))
    for weight in [0.0, INF]:
        with assert_raises(contains="weight of a target"):
            _ = FluxTarget(0, MAXIMIZE_FLUX, weight)


def test_community_against_highs() raises:
    var expected = _expected("community")
    var shares: List[Float64] = [5, 3, 2]
    var members = List[CommunityMember]()
    for n in range(3):
        var network = _network(n)
        var growth = network.reaction("growth")
        members.append(CommunityMember(network^, growth, shares[n]))
    var medium = Medium()
    for m in range(8):
        medium.add(String("m", m), 10)
    var out = grow_community(members, medium, 0.5)
    assert_almost_equal(out.best, expected[0], atol=1e-8)
    assert_almost_equal(out.community, 0.5 * expected[0], atol=1e-6)
    for n in range(3):
        assert_almost_equal(out.rates[n], expected[1 + n], atol=1e-4)


def _eater(
    food: String, waste: String, most: Float64
) raises -> CommunityMember:
    # A taxon that turns one food into one waste and grows by the turn.
    var network = MetabolicNetwork()
    var a = network.add_metabolite(food)
    var b = network.add_metabolite(waste)
    _ = network.add_reaction("take", [a], [-1], 0, 1000)
    _ = network.add_reaction("give", [b], [-1], 0, 1000)
    var growth = network.add_reaction("growth", [a, b], [-1, 1], 0, most)
    return CommunityMember(network^, growth, 1)


def test_community_by_hand() raises:
    # Two equal taxa share 6 of fiber. Each grows at the flux in it: the sum
    # of the rates is 12 at best. The least squares split it evenly, unless
    # one has a limit.
    var fiber = Medium()
    fiber.add("fiber", 6)
    var even = grow_community(
        [_eater("fiber", "acid", 1000), _eater("fiber", "gas", 1000)], fiber, 1
    )
    assert_almost_equal(even.best, 6, atol=1e-9)
    assert_almost_equal(even.rates[0], 6, atol=1e-6)
    assert_almost_equal(even.rates[1], 6, atol=1e-6)
    var capped = grow_community(
        [_eater("fiber", "acid", 2), _eater("fiber", "gas", 1000)], fiber, 1
    )
    assert_almost_equal(capped.rates[0], 2, atol=1e-6)
    assert_almost_equal(capped.rates[1], 10, atol=1e-6)
    assert_almost_equal(capped.trade("fiber"), -6, atol=1e-6)
    assert_almost_equal(capped.trade("gas"), 5, atol=1e-6)
    # The second lives on the waste of the first alone.
    var fed = grow_community(
        [_eater("fiber", "acid", 1000), _eater("acid", "gas", 1000)], fiber, 1
    )
    assert_almost_equal(fed.rates[0], 12, atol=1e-6)
    assert_almost_equal(fed.rates[1], 12, atol=1e-6)
    assert_almost_equal(fed.trade("acid"), 0, atol=1e-6)
    # The best growth leaves one set of rates, up to the room of the linear
    # program. The second taxon has no food.
    var quick = _eater("fiber", "acid", 1000)
    quick.network.set_bounds(0, 0, 1000)
    quick.abundance = 3
    var one = grow_community([quick^, _eater("gas", "acid", 1)], fiber, 1)
    assert_almost_equal(one.rates[0], 8, atol=1e-6)
    assert_almost_equal(one.rates[1], 0, atol=1e-6)
    # No growth is asked for, so none is best.
    var idle = grow_community([_eater("fiber", "acid", 1000)], fiber, 0)
    assert_almost_equal(idle.rates[0], 0, atol=1e-9)
    with assert_raises(contains="does not trade salt"):
        _ = idle.trade("salt")


def test_nearest_point_of_random_polytopes() raises:
    # x is a mean of random corners p. It is the point nearest the origin if
    # and only if x . p >= x . x for each corner.
    var noise = Xorshift64(0x9E3779B97F4A7C15)
    for _ in range(12):
        var program = LinearProgram()
        for _ in range(4):
            _ = program.add_row(0)
        program.rhs[3] = 1
        for d in range(3):
            program.add_term(d, program.add_variable(-99, 99, 0), -1)
        var corners = List[List[Float64]]()
        for _ in range(14):
            var weight = program.add_variable(0, 1, 0)
            var corner = List[Float64]()
            for d in range(3):
                corner.append(noise.normal() + 1.5)
                program.add_term(d, weight, corner[d])
            program.add_term(3, weight, 1)
            corners.append(corner^)
        var x = _least_squares(program, [0, 1, 2])
        var size = x[0] * x[0] + x[1] * x[1] + x[2] * x[2]
        for p in corners:
            var across = x[0] * p[0] + x[1] * p[1] + x[2] * p[2]
            assert_true(across >= size - 1e-7)


def _fermenter(
    foods: List[String],
    used: List[Float64],
    wastes: List[String],
    made: List[Float64],
    energy: Float64,
    abundance: Float64,
) raises -> CommunityMember:
    # A taxon with one fermentation. Growth of 0.03 takes 1 ATP.
    var network = MetabolicNetwork()
    var members = List[Int]()
    var amounts = List[Float64]()
    for k in range(len(foods)):
        members.append(network.add_metabolite(foods[k]))
        amounts.append(-used[k])
    for k in range(len(wastes)):
        members.append(network.add_metabolite(wastes[k]))
        amounts.append(made[k])
    for m in members:
        _ = network.add_reaction(String("EX_", m), [m], [-1], 0, 1000)
    var atp = network.add_metabolite("atp")
    members.append(atp)
    amounts.append(energy)
    _ = network.add_reaction("ferment", members^, amounts^, 0, 1000)
    var growth = network.add_reaction("growth", [atp], [-1.0 / 0.03], 0, 1000)
    return CommunityMember(network^, growth, abundance)


def test_community_at_its_best_growth() raises:
    # 10 glucose give 15 acetate and 10 lactate by the bifid shunt, which
    # give 7.5 butyrate. The best growth leaves one point, up to the room of
    # the linear program, so a corner comes back a little moved.
    var members: List[CommunityMember] = [
        _fermenter(["glucose"], [2], ["acetate", "lactate"], [3, 2], 5, 0.4),
        _fermenter(["glucose"], [1], ["lactate"], [2], 2, 0.3),
        _fermenter(
            ["lactate", "acetate"], [4, 2], ["butyrate", "co2"], [3, 4], 1, 0.3
        ),
    ]
    var medium = Medium()
    medium.add("glucose", 10)
    var out = grow_community(members, medium, 1)
    assert_almost_equal(out.rates[0], 25 * 0.03 / 0.4, atol=1e-5)
    assert_almost_equal(out.rates[1], 0, atol=1e-5)
    assert_almost_equal(out.rates[2], 2.5 * 0.03 / 0.3, atol=1e-5)
    assert_almost_equal(out.trade("butyrate"), 7.5, atol=1e-5)


def test_community_refusals() raises:
    var fiber = Medium()
    fiber.add("fiber", 6)
    with assert_raises(contains="two nutrients fiber"):
        fiber.add("fiber", 1)
    for supply in [-1.0, INF]:
        with assert_raises(contains="supply"):
            fiber.add("salt", supply)
    with assert_raises(contains="needs a member"):
        _ = grow_community(List[CommunityMember](), fiber, 1)
    var eater = _eater("fiber", "acid", 1000)
    for tradeoff in [-0.1, 1.1]:
        with assert_raises(contains="trade-off"):
            _ = grow_community([eater.copy()], fiber, tradeoff)
    fiber.add("salt", 1)
    with assert_raises(contains="No member trades salt"):
        _ = grow_community([eater.copy()], fiber, 1)
    for abundance in [0.0, INF]:
        with assert_raises(contains="An abundance"):
            _ = CommunityMember(eater.network.copy(), 2, abundance)
    with assert_raises(contains="no reaction"):
        _ = CommunityMember(eater.network.copy(), 3, 1)
    eater.network.set_bounds(2, -1, 1)
    with assert_raises(contains="below 0"):
        _ = CommunityMember(eater.network.copy(), 2, 1)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
