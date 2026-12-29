# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Solve the models of the nutrition tests by Python libraries.

    python3 make_nutrition.py > nutrition_expected.txt

Run it in this directory with cobra 0.32.1, highspy 1.16.1, numpy 2.5.5 and
scipy 1.18.1. `tools/make_nutrition.mojo` writes the networks that it reads.

The output has these lines:

- `fba` with the most growth of each network, by COBRApy.
- `fva` with the least and the most flux of each exchange of each network at
  90 percent of its growth, by COBRApy.
- `community` with the most growth of a community of the three networks with
  the abundances 0.5, 0.3 and 0.2, and with the growth rates that have the
  least sum of squares at half of it, by HiGHS. The medium has 10 of each of
  m0 to m7.
- `diet` with the points and the change of each food of a diet of two foods,
  by the `linprog` of scipy.
- `weight` with the fat, lean tissue, glycogen and extracellular fluid of a
  man and a woman at 30, 365 and 1095 days after a change of diet, by
  `solve_ivp` with DOP853 to a relative tolerance of 1e-12.
- `meal` with the glucose in the stomach, the intestine and the blood at 30,
  60, 120 and 300 minutes, by `solve_ivp` too.
"""

import json

import cobra
import highspy
import numpy as np
from cobra.flux_analysis import flux_variability_analysis
from scipy.integrate import solve_ivp
from scipy.optimize import linprog

INF = float("inf")


def show(name, values):
    print(name + " " + " ".join(repr(float(v)) for v in values))


def matrix(model):
    names = [m["id"] for m in model["metabolites"]]
    s = np.zeros((len(names), len(model["reactions"])))
    for j, r in enumerate(model["reactions"]):
        for m, a in r["metabolites"].items():
            s[names.index(m), j] = a
    low = [float(r["lower_bound"]) for r in model["reactions"]]
    high = [float(r["upper_bound"]) for r in model["reactions"]]
    return s, low, high


models = [json.load(open("network_%d.json" % k)) for k in range(3)]
growths = []
ranges = []
for k in range(3):
    model = cobra.io.load_json_model("network_%d.json" % k)
    model.solver.configuration.tolerances.feasibility = 1e-9
    model.objective = "growth"
    growths.append(model.slim_optimize())
    table = flux_variability_analysis(
        model, ["EX_m%d" % m for m in range(8)], fraction_of_optimum=0.9,
        processes=1,
    )
    for m in range(8):
        ranges += list(table.loc["EX_m%d" % m][["minimum", "maximum"]])
show("fba", growths)
show("fva", ranges)

# The community: the fluxes of each network, then the trade of m0 to m7.
shares = [0.5, 0.3, 0.2]
blocks = [matrix(m) for m in models]
width = sum(b[0].shape[1] for b in blocks)
rows = []
low = []
high = []
trade = np.zeros((8, width + 8))
rates = []
start = 0
for share, (s, lower, upper) in zip(shares, blocks):
    n = s.shape[1]
    part = np.zeros((s.shape[0], width + 8))
    part[:, start:start + n] = s
    rows.append(part)
    low += [-1000.0] * 8 + lower[8:]
    high += upper
    for m in range(8):
        trade[m, start + m] = share
    rates.append(start + n - 1)
    start += n
for m in range(8):
    trade[m, width + m] = -1
a = np.vstack(rows + [trade])
low += [-10.0] * 8
high += [1000.0] * 8
cost = np.zeros(width + 8)
cost[rates] = -np.array(shares)
first = linprog(
    cost, A_eq=a, b_eq=np.zeros(len(a)), bounds=list(zip(low, high)),
    method="highs-ds",
)
best = -first.fun
solver = highspy.Highs()
solver.setOptionValue("output_flag", False)
solver.setOptionValue("primal_feasibility_tolerance", 1e-10)
solver.setOptionValue("dual_feasibility_tolerance", 1e-10)
x = [solver.addVariable(lb=l, ub=h) for l, h in zip(low, high)]
for row in a:
    solver.addConstr(
        sum(float(row[j]) * x[j] for j in np.flatnonzero(row)) == 0
    )
solver.addConstr(
    sum(s * x[r] for s, r in zip(shares, rates)) >= 0.5 * best
)
hessian = highspy.HighsHessian()
hessian.dim_ = width + 8
hessian.format_ = highspy.HessianFormat.kTriangular
starts, places, values = [], [], []
for j in range(width + 8):
    starts.append(len(places))
    if j in rates:
        places.append(j)
        values.append(2.0)
starts.append(len(places))
hessian.start_ = np.array(starts)
hessian.index_ = np.array(places)
hessian.value_ = np.array(values)
solver.passHessian(hessian)
solver.run()
found = solver.getSolution().col_value
show("community", [best] + [found[r] for r in rates])

# The diet: network 0, 10 g of a food with m0, m1 and m2, and none of one
# with m3 to m7. Growth has the weight 20. The energy is from 100 to 300 kJ.
s, lower, upper = blocks[0]
n = s.shape[1]
content = np.zeros((8, 2))
content[:3, 0] = [0.5, 0.3, 0.2]
content[3:, 1] = [0.4, 0.1, 0.2, 0.3, 0.1]
amount = np.array([10.0, 0.0])
energy = np.array([10.0, 12.0])
cost = np.concatenate([np.zeros(n), np.ones(4)])
cost[n - 1] = -20.0
change = np.array([[1.0, 0, -1, 0], [0, 1, 0, -1]])
uptake = np.hstack([-np.eye(8, n), -content @ change])
heat = np.concatenate([np.zeros(n), energy @ change])
answer = linprog(
    cost,
    A_eq=np.hstack([s, np.zeros((len(s), 4))]), b_eq=np.zeros(len(s)),
    A_ub=np.vstack([uptake, heat, -heat]),
    b_ub=np.concatenate([content @ amount, [300 - 100.0, 100.0 - 100.0]]),
    bounds=[(-1000.0, h) for h in upper[:8]]
    + list(zip(lower[8:], upper[8:]))
    + [(0, 40.0), (0, 50.0), (0, 10.0), (0, 0.0)],
    method="highs-ds",
)
show("diet", [answer.fun] + list(change @ answer.x[n:]))

# The body weight. Kilocalories, kilograms and days.
KCAL = 0.23900573614
RHO_G, RHO_F, RHO_L = 17600 * KCAL, 39500 * KCAL, 7600 * KCAL
G_F, G_L, E_F, E_L = 13 * KCAL, 92 * KCAL, 750 * KCAL, 960 * KCAL


def weight(male, w, h, age, level, change, c0, c1, sodium):
    rest = 9.99 * w + 625 * h - 4.92 * age + (5 if male else -161)
    if male:
        water = 0.025 * age + 9.57 * h + 0.191 * w - 12.4
        fat = w * (0.14 * age + 37.31 * np.log(w / h**2) - 103.94) / 100
    else:
        water = -4 + 5.98 * h + 0.167 * w
        fat = w * (0.14 * age + 39.96 * np.log(w / h**2) - 102.01) / 100
    lean = w - water - fat - 3.7 * 0.5
    intake = rest * level
    delta = (0.9 * level - 1) * rest / w
    k = intake - G_L * lean - G_F * fat - delta * w
    fuel = c0 * intake
    fresh = c1 * (intake + change)

    # Fat is a state here, and not a function of the lean mass.
    def rate(t, y):
        f, l, g, e, a = y
        dg = (fresh - fuel * (g / 0.5) ** 2) / RHO_G
        burnt = k + delta * (f + l + e + 3.7 * g) + 0.1 * change + a
        rest_of_it = (
            intake + change - RHO_G * dg - burnt - G_F * f - G_L * l
        )
        dl, df = np.linalg.solve(
            [[RHO_L + E_L, RHO_F + E_F], [f / 10.4, -1]], [rest_of_it, 0]
        )
        de = (sodium - 3000 * (e - water) - 4000 * (1 - fresh / fuel)) / 3220
        return [df, dl, dg, de, (0.14 * change - a) / 14]

    return solve_ivp(
        rate, (0, 1095), [fat, lean, 0.5, water, 0], method="DOP853",
        t_eval=[30, 365, 1095], rtol=1e-12, atol=1e-13,
    ).y[:4].T.ravel()


show(
    "weight",
    np.concatenate([
        weight(True, 90, 1.8, 40, 1.6, -500, 0.5, 0.4, -500),
        weight(False, 65, 1.65, 30, 1.5, 200, 0.5, 0.5, 0),
    ]),
)


def meal(t, y, eaten):
    big, small, take = 0.0387181342, 0.007393148, 0.2096546441
    b, d, dose = 0.7851297241, 0.1790655502, 75.0
    left = y[0] + y[1]
    k = small + (big - small) / 2 * (
        np.tanh(5 * (left - b * dose) / (2 * dose * (1 - b)))
        - np.tanh(5 * (left - d * dose) / (2 * dose * d)) + 2
    )
    return [
        eaten - big * y[0], big * y[0] - k * y[1], k * y[1] - take * y[2],
        0.9 * take * y[2],
    ]


eating = solve_ivp(
    meal, (0, 10), [0, 0, 0, 0], method="DOP853", rtol=1e-12, atol=1e-13,
    args=(7.5,),
)
after = solve_ivp(
    meal, (10, 300), eating.y[:, -1], method="DOP853", rtol=1e-12,
    atol=1e-13, args=(0.0,), t_eval=[30, 60, 120, 300],
)
show(
    "meal",
    np.array([after.y[0] + after.y[1], after.y[2], after.y[3]]).T.ravel(),
)
