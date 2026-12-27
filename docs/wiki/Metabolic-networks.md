# Metabolic networks

Three modules of `extensions/nutrition/` compute what a metabolism can do with a diet. They read COBRA models and find steady fluxes. They find the smallest change of a diet that moves a flux, and the growth of gut microbes on a diet. The methods are those of the COBRA Toolbox, its Nutrition Toolbox and MICOM. The code is original.

![The growth of three gut microbes on fiber at each trade-off](out/gut-community.png)

`examples/gut_community.mojo` makes this picture. Three small teaching models share 10 mmol of glucose from fiber. The blue and orange taxa both ferment the glucose, and the blue one gets more energy from it. The green taxon turns their lactate and acetate into butyrate.

The horizontal axis is the trade-off, from 0.5 to 1. The first three curves are the growth rates, and the red curve is the butyrate in units of 5 mmol. At a trade-off of 1, the community grows the most, but the orange taxon dies out. The butyrate then falls from 10.7 to 7.5 mmol.

## Modules

| Module | What it gives |
|---|---|
| `metabolism` | `MetabolicNetwork`, `read_cobra_json`, `flux_balance`, `flux_range`, `FluxGoal` and `Exchange` |
| `diet_change` | `FoodItem`, `FluxTarget`, `optimize_diet` and `DietChange` |
| `community` | `CommunityMember`, `Medium`, `grow_community` and `CommunityGrowth` |

## Find the fluxes of a network

A `MetabolicNetwork` holds metabolites and reactions. Each reaction has the amount that it makes or uses of each metabolite, and the bounds of its flux. `read_cobra_json(text)` reads the JSON format of COBRApy and of the BiGG database.

```mojo
from extensions.nutrition.metabolism import (
    MAXIMIZE_FLUX,
    flux_balance,
    flux_range,
    read_cobra_json,
)

var network = read_cobra_json(open("e_coli_core.json", "r").read())
var growth = network.reaction("BIOMASS_Ecoli_core_w_GAM")
print(flux_balance(network, growth, MAXIMIZE_FLUX).objective)
var ends = flux_range(network, growth, 0.9, network.reaction("EX_ac_e"))
print(ends[0], ends[1])
```

At steady state, the network makes each metabolite as fast as it uses it. `flux_balance` finds the most or the least flux of one reaction under that rule. `flux_range` finds the range of a flux while another keeps a share of its best. This is flux variability analysis.

An exchange reaction uses one unit of one metabolite and makes nothing. A flux below 0 is an uptake.

## Change a diet

`optimize_diet(network, foods, targets, least_energy, most_energy)` finds the change of diet with the fewest points. Each gram of food added or removed costs the weight of the food. Each unit of a target flux gains its weight, or costs it when the goal is to lower the flux.

A `FoodItem` has a present amount, a largest amount, an energy and its nutrients. Each nutrient names a metabolite that the network exchanges. Give a food the amount 0 to offer it to the new diet. A larger weight of a target allows a larger change.

The network can leave a nutrient in the food. So a diet with more than enough of a nutrient is allowed.

## Grow a community

A `CommunityMember` holds the network of one taxon, its growth reaction and its abundance. A `Medium` holds the nutrients that reach the community. The members trade through the medium: one can use what another gives off.

`grow_community(members, medium, tradeoff)` works in two steps:

1. It finds the largest growth of the community: the mean of the growth rates by abundance.
2. It keeps the share `tradeoff` of that growth, and finds the rates with the least sum of squares.

The second step spreads the growth over the taxa, and it makes the rates unique. `CommunityGrowth.trade(name)` gives what the community gives off of a metabolite. A value below 0 is an uptake. The trades can have more than one answer.

## Verification

`tools/make_nutrition.mojo` writes three random networks, and `assets/nutrition/make_nutrition.py` solves them.

- The largest growth agrees with COBRApy 0.32.1 to 1e-9.
- The range of each exchange at 90 percent of the growth agrees with COBRApy to 1e-6.
- The largest growth of a community of the three agrees with HiGHS 1.16.1 to 1e-8, and the growth rates to 1e-4.
- The points of a diet change agree with the `linprog` of scipy 1.18.1 to 1e-8.
- Small networks agree with hand solutions.

Two real models were checked by hand, and are not in the repository. The core model of *E. coli* gives a growth of 0.873922. The genome-scale model iJO1366 gives 0.982372 in 6 seconds. COBRApy gives the same numbers.

## Errors

Every function raises `Error` for input that it cannot use.

| Case | Functions |
|---|---|
| Two metabolites or reactions have one name, or a name is unknown | `MetabolicNetwork` |
| Bounds are out of order, or a lower bound is not finite | `add_reaction`, `set_bounds`, `flux_balance` |
| A part of a model is missing | `read_cobra_json` |
| No steady state exists | `flux_range`, `grow_community` |
| A nutrient has no exchange reaction | `optimize_diet` |
| No member trades a nutrient of the medium | `grow_community` |

`flux_balance` and `optimize_diet` do not raise when no answer exists. They give the status `LP_INFEASIBLE` or `LP_UNBOUNDED`.

## Limits

- A result says what a network can do, and not what a body does. The models have no enzyme rates, no regulation and no appetite.
- The largest size is a genome-scale model or a few of them. The whole-body models of the Nutrition Toolbox have more than 80000 reactions and are out of reach.
- The repository has no human network and no food composition table. Read a model such as Recon3D from its own source, and check its license.
- A community of full models of a real gut, with a hundred taxa, is out of reach.
- Models of this kind predict the short-chain fatty acids of real samples with mixed success.
- The reader takes no genes and no SBML. COBRApy can write a model as JSON.

## References

- Orth, Thiele and Palsson, "What is flux balance analysis?", Nature Biotechnology 28, 2010.
- Weston and Thiele, "A nutrition algorithm to optimize feed and medium composition using genome-scale metabolic models", Metabolic Engineering, 2023.
- Diener, Gibbons and Resendis-Antonio, "MICOM: Metagenome-Scale Modeling To Infer Metabolic Interactions in the Gut Microbiota", mSystems 5(1), 2020.
- Wolfe, "Finding the nearest point in a polytope", Mathematical Programming 11, 1976.
