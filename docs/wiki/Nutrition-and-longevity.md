# Nutrition and longevity

`extensions/nutrition/` estimates how a diet changes life expectancy, with other habits held equal. It ports published methods: Food4HealthyLife, the impact fraction of PRIME and Health-GPS, the NIDDK body weight model and a meal model. It is a library for research and teaching. Its results are not medical advice, and not a forecast for one person.

![The years of life of a better diet at age 20, food by food](out/longevity.png)

`examples/longevity.mojo` makes this picture. Men and women of 20 in the United States change a typical Western diet to the optimal diet of the study for life. Each pair of bars is one food group: blue for men, orange for women. The dark lines are the 95 percent uncertainty intervals, and a gray line marks each year.

From the top, the groups are legumes, whole grains, nuts, red meat and processed meat. Then come sweet drinks, refined grains, eggs, fish, fruits, vegetables, milk and white meat. More legumes, whole grains and nuts give the largest gains, with less red and processed meat. The whole change gives 12.8 years for men and 10.7 years for women. At 60 it gives 8.7 and 8.0 years, and at 80 it gives 3.5 and 3.6 years.

## Modules

| Module | What it gives |
|---|---|
| `foods` | `FoodGroup` with 14 groups, `Diet`, three diets, `food_hazard`, `evidence_score` and `intake_limit` |
| `life_table` | `LifeTable`, `TableEnd`, `us_life_table` and `effect_at` |
| `longevity` | `ChangeModel`, `diet_hazard`, `years_gained`, `gain_interval`, `change_interval`, `food_gains` and `gain_image` |
| `population` | `virtual_population`, `impact_fraction` and `simulate_change` |
| `body_weight` | `Adult`, `resting_energy`, `balance_energy`, `fat_mass`, `tissue_energy` and `simulate_weight` |
| `meal` | `MealGut`, `average_adult_gut` and `simulate_meal` |

The modules `metabolism`, `diet_change` and `community` are on the page [Metabolic networks](Metabolic-networks). [Health advice](Health-advice) ranks the foods beside the steps, exercise and sleep of a watch.

## Find the years of life of a diet

```mojo
from extensions.humanoid.sex import FEMALE
from extensions.nutrition.foods import (
    GRAM64,
    LEGUMES,
    optimal_diet,
    typical_western_diet,
)
from extensions.nutrition.life_table import us_life_table
from extensions.nutrition.longevity import ChangeModel, years_gained
from units.si import Mass64, YEAR64

var table = us_life_table(FEMALE)
var now = typical_western_diet()
var beans = now.with_intake(LEGUMES, Mass64(100, GRAM64))
var gain = years_gained(table, 40, now, beans, ChangeModel())
print(gain.to(YEAR64))
var best = years_gained(table, 40, now, optimal_diet(), ChangeModel())
print(best.to(YEAR64))
```

A `Diet` holds the grams of each group that a person eats in one day. `typical_western_diet`, `feasible_diet` and `optimal_diet` are the diets of the study. The feasible diet is halfway between the other two.

`food_hazard(group, intake)` gives the hazard of death on an intake over the hazard on none, with half of its 95 percent interval. It interpolates the table of the study. An intake above the last entry raises an error, because no data support it.

`evidence_score(group)` gives the quality of the evidence, from 0 to 10. Whole grains have 8 and white meat has 4.5. `food_gains` gives each group alone, the largest gain first. `gain_interval` adds an interval to any change.

## The method

The hazard ratios of the foods multiply. The ratio of one food is the hazard at the new intake over the hazard at the old one. A life table gives the hazard of each year of age, and the ratio multiplies it. The difference of the two life expectancies is the gain.

`ChangeModel` sets three assumptions:

- `delay` is the time to the full effect. The effect grows in a straight line. The default is 10 years, as in the study.
- `strength` is the share of each hazard change that counts. The study varies it from 0.5 to 1.5, because the effects of the foods can overlap.
- `end` tells how the life table ends. See below.

The study does not say how its life table ends. A table that is closed at age 100 gives its totals to 0.25 years. An open table gives 14.1 years and not 10.7 for a woman of 20. So `CLOSED_END` is the default, and this choice is an inference. `OPEN_END` keeps the last hazard for all later ages.

`us_life_table(sex)` gives the table of the United States for 2024. Make a `LifeTable` from the probabilities of death of another country to use that country.

## Follow a population

`virtual_population(mean, variation, people, seed)` draws a diet for each person around a mean diet. `impact_fraction(before, after)` gives the share of the deaths that a change avoids at its full effect. PRIME and Health-GPS call it the potential impact fraction.

`simulate_change(table, age, before, after, model, seed)` follows each person on both diets to the last age. A person has the same luck on both, so the difference holds the change of diet and little noise. The result has the survivors at each year and the mean time gained.

## Follow the body weight

`simulate_weight(person, change, carbohydrate, new_carbohydrate, sodium_change, step, end)` follows an adult after a lasting change of diet. It integrates the fat, the lean tissue, the glycogen and the extracellular fluid.

A lower intake lowers the energy that the body spends, so the weight settles at a new level. Half of the change comes in about one year. The docstring of the module has the equations.

## Follow a meal

`simulate_meal(gut, glucose, eating, step, end)` follows the glucose of one meal through the stomach and the intestine to the blood. `average_adult_gut()` gives the mean rates of ten virtual adults. `MealHistory.peak()` gives the largest rate of appearance and its time.

## Verification

- The three diets have the 8085, 7850 and 7615 kJ of the study.
- The gains at 20, 40, 60 and 80 years agree with Table 1 of the study to 0.25 years. This holds for both sexes and both diets. The study uses life tables of 2019.
- The gain of each food at 20 agrees with its S2 Table to 0.15 years, and the ends of the intervals to 0.4 years.
- A delay of 30 years changes the gains as its S3 Table does, to 0.35 years.
- The life expectancies agree with the CDC report to its 0.1 year.
- The simulated lifetimes of 4000 people give the gain of the life table to 0.3 years.
- The body weight agrees with `solve_ivp` of scipy 1.18.1 to a relative 1e-7 over three years, and the meal to 1e-6. `assets/nutrition/make_nutrition.py` makes these values.

## Errors

Every function raises `Error` for input that it cannot use.

| Case | Functions |
|---|---|
| A food group, a sex or a table end is not valid | `food_hazard`, `Diet`, `us_life_table`, `ChangeModel` |
| An intake is negative, not finite or above the data | `food_hazard`, `Diet.with_intake` |
| A probability of death is not between 0 and 1, or an age is not in the table | `LifeTable` |
| A strength is not from 0 to 1.5, or there are not 2 to 100000 draws | `ChangeModel`, `gain_interval` |
| Two populations do not pair | `impact_fraction`, `simulate_change` |
| A person, a gut, a step or a time is out of range | `Adult`, `simulate_weight`, `MealGut`, `simulate_meal` |

## Limits

- The hazards are associations from observed groups of people. They are not proof that a food causes a longer life. A food can take credit for a habit that goes with it.
- The hazards take no account of age, sex, body weight or disease. The true effect can be smaller for the old.
- The method has food groups only. It has no salt, alcohol, coffee, vitamins or cooking.
- The sources disagree on how the effects of the foods combine. Use `strength` to see how much this matters.
- The population has deaths of all causes, and none of the diseases, trends and costs of PRIME and Health-GPS.
- The lognormal spread of intakes is an assumption of this port.
- The weight model is for adults. It has no pregnancy and no disease.
- The meal model holds glucose only. It has no protein, fat, fiber or enzymes.
- The digestion model of van Aken is not here. Its article leaves out the equations, and its program is not public.

## References

- Fadnes, Økland, Haaland and Johansson, "Estimating impact of food choices on life expectancy: A modeling study", PLOS Medicine 19(2), 2022, e1003889. CC BY 4.0.
- "United States Life Tables, 2024", National Vital Statistics Reports 75(5), CDC, 2026.
- Hall and others, "Quantification of the effect of energy imbalance on bodyweight", Lancet 378, 2011. The parameters come from the R package bw, because the article was not available.
- Mifflin and others, "A new predictive equation for resting energy expenditure in healthy individuals", American Journal of Clinical Nutrition 51, 1990.
- Dalla Man, Camilleri and Cobelli, "A system model of oral glucose absorption", IEEE Transactions on Biomedical Engineering 53, 2006. The rates come from simglucose.
- Scarborough and others, "The Preventable Risk Integrated ModEl and its use to estimate the health impact of public health policy scenarios", Scientifica, 2014. The port uses its abstract only.
