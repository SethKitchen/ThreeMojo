# Reasons for the long-life diet

`extensions/nutrition/explain.mojo` asks why the diet with the longest life is what it is. The diet comes from studies that count deaths. The needs of the cells come from chemistry. The module compares the two, food group by food group.

![The years of life of each food group, the nutrients it brings, and how much LDL, pressure and fiber explain](out/why-long-life.png)

`examples/why_long_life.mojo` makes this picture. Each row changes one food group, and the other foods fill the energy. The colored bars show how much of the effect has an explanation.

## What the comparison found

- The needs had a gap. The first list of needs had five molecules, and it did not ask for fruit, vegetables or milk. With 33 more nutrients, it does ask for vegetables, fish, nuts and milk.
- The diet had a gap. With broccoli as the only vegetable, the diet is short of vitamin A. So half of its vegetables are spinach here.
- The needs of the cells explain why vegetables, fish, nuts and milk are in the diet.
- The needs do not explain fruit, legumes, whole grains or the limits on meat, sweet drinks and refined grains. Only sodium falls short when these change, and a salt shaker fills that.
- The nine amino acids that the body cannot make do not change the plate. The long-life plate brings three to five times the need of each.
- LDL cholesterol and blood pressure explain about 7 percent of the whole effect. Fiber explains about 26 percent. The two overlap, because fiber lowers LDL.

So most of the effect has no cause in this model. Some of it can come from molecules that the list does not have. Some of it can be a fault of the food studies, because people who eat well also smoke less and move more.

## Explain a food group

```mojo
from extensions.humanoid.sex import MALE
from extensions.nutrition.explain import explain_group
from extensions.nutrition.foods import LEGUMES, optimal_diet
from extensions.nutrition.life_table import us_life_table
from extensions.nutrition.needs import Exercise, day_needs
from extensions.nutrition.plate import western_foods
from units.si import Duration64, Mass64, YEAR64

var energy = day_needs(Exercise(1, Duration64(0), Mass64(0))).energy
var reason = explain_group(
    us_life_table(MALE),
    20,
    optimal_diet(),
    LEGUMES,
    Mass64(0),
    western_foods(),
    energy,
)
print(reason.years.to(YEAR64), "years")
print("by LDL and pressure", reason.by_risk, "by fiber", reason.by_fiber)
```

`lost` lists the nutrients that fall below the needs without the food. `excess` lists those that pass their limit. `explain_change` compares two whole diets.

## The method

A share is the logarithm of one hazard ratio over the logarithm of another. The lower one is that of the whole food change, from Food4HealthyLife. The upper one is that of LDL and pressure, or of fiber.

| Change | Hazard of death | Kind of study |
|---|---|---|
| 1 mmol/L less LDL cholesterol | 0.90 | Trials of statins |
| 10 mmHg less systolic pressure | 0.87 | Trials of drugs |
| 10 g more fiber a day | 0.90 | Cohort studies |

The change of LDL comes from the fats and the fiber of the foods, as on [Blood markers and diet](Blood-markers-and-diet). The change of pressure comes from their sodium and potassium.

A share below zero means that the risk factor goes the other way. Without fish, for example, the foods that fill the energy bring more fiber.

## Errors

`explain_change` and `explain_group` raise `Error` when the age, the group or an intake is out of range. They also do so when the foods give no energy.

## Limits

- The food studies and the fiber studies are of the same kind. An agreement between them is no proof of a cause.
- The fiber counts by one slope. A review of 2023 found a smaller effect of each gram above 15 g a day, so the 26 percent can be too high.
- The trials of statins last about five years. A lower LDL for life can have a larger effect.
- One or two foods stand for a whole group. The result changes with that choice.
- The plates have no salt from a shaker. So the diet is short of sodium without bread, and real diets are not.
- A quarter of the fiber counts as soluble. This is an assumption.
- The effect of the potassium is that of people with a normal pressure.

## References

- Fadnes and others, "Estimating impact of food choices on life expectancy: A modeling study", PLOS Medicine 19(2), 2022.
- Cholesterol Treatment Trialists, "Efficacy and safety of more intensive lowering of LDL cholesterol", Lancet 376, 2010.
- Ettehad and others, "Blood pressure lowering for prevention of cardiovascular disease and death", Lancet 387, 2016.
- Yang and others, "Association between dietary fiber and lower risk of all-cause mortality", American Journal of Epidemiology 181, 2015.
- Yao and others, "Dietary intake of total vegetable, fruit, cereal, soluble and insoluble fiber", Frontiers in Nutrition 10, 2023.
- Huang and others, "Effect of dose and duration of reduction in dietary sodium on blood pressure levels", BMJ 368, 2020.
