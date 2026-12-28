# Cell needs and digestion

`extensions/nutrition/` goes from the needs of one cell to the food on a plate. It gives the mass of each molecule that a cell uses in a day, and the reaction that uses it. It follows each gram of a food through the body. A solver then finds the foods that meet all the needs. The results are not medical advice.

![The daily needs of five kinds of cell, the sum for the body, and the foods that bring it](out/cell-needs.png)

`examples/cell_needs.mojo` makes this picture for a man of 70 kg. A muscle fiber renews 19 µg of water in a day, and burns the energy of 1 µg of glucose. There are about 100 million fibers, so that is 1.9 kg of water and 98 g of glucose. One hour of running adds 5 µg and 1.4 µg to each fiber.

## Modules

| Module | What it gives |
|---|---|
| `needs` | `CellType`, `Nutrient`, `Evidence`, `cell_need`, `body_need`, `Exercise`, `exercise_need`, `day_needs` |
| `requirements` | `Micronutrient` with 33 vitamins, minerals, fats and amino acids, `requirement` and `food_content` |
| `digestion` | `Food` with 16 foods, `composition`, `oxidize` and `digest` |
| `plate` | `Plate`, `PlateGoal`, `plan_plate` and `plate_of_diet` |

## Find what a cell needs

```mojo
from extensions.nutrition.foods import GRAM64
from extensions.nutrition.needs import (
    GLUCOSE,
    NEURON,
    body_need,
    cell_need,
    evidence_name,
)

var need = cell_need(NEURON, GLUCOSE)
print(need.amount.to(GRAM64) * 1e9, "ng", evidence_name(need.evidence))
print(need.reaction)
print(body_need(NEURON, GLUCOSE).to(GRAM64), "g for all of them")
```

`cell_nutrients(cell)` lists the molecules that have a number for that cell. A pair outside the list raises an error. The module gives no number that has no source. [Molecules in a cell](Molecules-in-a-cell) gives what each cell holds of 40 molecules.

Each `Need` has an `Evidence`. `MEASURED` means that a study measured the rate of these cells. `DERIVED` means that the number is the total of a tissue, divided by its cells.

A cell uses more protein and iron than food brings. The body takes old proteins and old red cells apart, and uses the parts again. So the marrow uses 22 mg of iron in a day, and food must bring 8 mg.

## Follow a food

![Where the water, the carbon, the nitrogen and the minerals of 10 g of spinach go](out/food-fate.png)

`examples/food_fate.mojo` makes this picture. Spinach is 91 percent water. Of 10 g, 0.15 g becomes glucose, which is 1.5 percent. Most of the carbon leaves by the breath, as carbon dioxide. The nitrogen leaves by the urine, as urea. The stool gets 0.17 g of dry solids.

`digest(food, mass)` gives a `FoodFate`. The gut splits starch into glucose. Microbes ferment 70 percent of the fiber into short-chain fatty acids. Cells burn all of this with oxygen. The mass that goes in is equal to the mass that comes out.

## Find the foods

```mojo
from extensions.nutrition.foods import GRAM64
from extensions.nutrition.digestion import composition
from extensions.nutrition.needs import Exercise, day_needs
from extensions.nutrition.plate import (
    LONGEST_LIFE,
    long_life_foods,
    plan_plate,
)
from extensions.nutrition.requirements import all_micronutrients
from units.si import Duration64, Mass64

var still = Exercise(1, Duration64(0), Mass64(0))
var plate = plan_plate(
    day_needs(still), long_life_foods(), LONGEST_LIFE, all_micronutrients()
)
for i in range(len(plate.foods)):
    print(composition(plate.foods[i]).name, plate.masses[i].to(GRAM64), "g")
print("drink", plate.drink.value, "kg of water")
```

`FEWEST_GRAMS` gives the plate with the least food. `LONGEST_LIFE` gives the plate closest to the diet with the longest life expectancy. [Reasons for the long-life diet](Reasons-for-the-long-life-diet) compares that diet with the needs.

Sweat takes salt. For a day of exercise, pass the sodium of the sweat as `sweat_sodium`. It adds to the need of sodium and to its limit.

`Plate.shortages()` and `Plate.overages()` list the nutrients that are outside their range.

## Verification

- The masses of the digestion balance to 1e-12 kg for all 16 foods.
- The energies of six foods agree with their protein, fat and carbohydrate to 5 percent.
- The glucose of all the neurons is 129 g in a day. The National Academies set the allowance of carbohydrate by the brain, at 130 g.
- The iron of all new red cells is 22 mg in a day. Physiology gives 20 to 25 mg.
- Each plate meets every need that the solver receives.

## Errors

| Case | Functions |
|---|---|
| A cell type, a nutrient, a food or a goal is not valid | `cell_need`, `requirement`, `digest`, `plan_plate` |
| A cell has no number for a nutrient | `cell_need`, `body_need` |
| A mass is negative or not finite | `digest`, `Plate` |
| The exercise or the activity is out of range | `Exercise`, `day_needs` |
| No mix of the foods meets the needs | `plan_plate` |

## Limits

- The needs are those of one reference man. The intakes are for a man from 19 to 50.
- The number of muscle fibers is a round value below a published limit of 140 million.
- The list has no biotin, iodine, chromium or molybdenum, because the food table has no values for them.
- Fifteen foods stand for all foods. Salt from a shaker is not in the plates.
- The 70 percent for fiber is the assumption of the FAO. The shares that the gut absorbs are usual values, with no check against their first source.
- The database has no amino acids for the breads and the frankfurter, so they count as zero here. A plate has more than the model says.
- No study gives a loss of life expectancy for each dead cell. The body replaces 2.4 million red cells in each second.

## References

- Hatton and others, "The human cell count and size distribution", PNAS 120, 2023.
- Azevedo and others, "Equal numbers of neuronal and nonneuronal cells", Journal of Comparative Neurology 513, 2009.
- Herculano-Houzel, "Scaling of brain metabolism with a fixed energy budget per neuron", PLOS ONE 6, 2011.
- Umhau and others, "Imaging incorporation of circulating docosahexaenoic acid into the human brain", Journal of Lipid Research 50, 2009.
- "Dietary protein quality evaluation in human nutrition", FAO Food and Nutrition Paper 92, 2013. Its Table 3 has the needs of amino acids.
- "Food energy: methods of analysis and conversion factors", FAO Food and Nutrition Paper 77, 2003.
- Spalding and others, "Dynamics of fat cell turnover in humans", Nature 453, 2008.
- "Dietary Reference Intakes", National Academies, 1997 to 2019.
- USDA National Nutrient Database for Standard Reference, release 28, 2015.
