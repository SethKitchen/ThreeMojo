# Molecules in a cell

`extensions/nutrition/molecules.mojo` gives the mass of 40 molecules in one cell. It covers a muscle fiber, a neuron, a red blood cell, a liver cell and a fat cell. It also gives the stock of the body, and what food must bring in a day. The results are not medical advice.

![The mass of 40 molecules in one cell of five kinds, with the daily need of the body](out/cell-molecules.png)

`examples/cell_molecules.mojo` makes this picture. A brighter box means that the tissue is richer in the molecule. The brain is the richest in cholesterol and DHA. The liver is the richest in most vitamins.

## What the list has

| Group | Molecules |
|---|---|
| Bulk | Water, protein, fat |
| Amino acids | The nine that the body cannot make. Two of them count with a partner |
| Fats | Linoleic, linolenic and arachidonic acid, DHA, cholesterol |
| Minerals | Potassium, phosphorus, sodium, magnesium, calcium, zinc, iron, copper, selenium, manganese |
| Vitamins | A, C, D, E, K, B12, choline, folate and five other B vitamins |
| Flows | Oxygen and ATP, by `oxygen_use` and `atp_turnover` |

Iodine, chloride, biotin, molybdenum and chromium are not in the list. The source has no values for them.

## Read a molecule

```mojo
from extensions.nutrition.foods import GRAM64
from extensions.nutrition.molecules import (
    CHOLESTEROL_HELD,
    POTASSIUM_HELD,
    days_of_stock,
    holds,
    stock,
)
from extensions.nutrition.needs import MUSCLE_FIBER, NEURON
from units.si import DAY64

print(holds(NEURON, CHOLESTEROL_HELD).value().to(GRAM64) * 1e12, "pg")
print(stock(NEURON, CHOLESTEROL_HELD).value().to(GRAM64), "g in the brain")
print(days_of_stock(MUSCLE_FIBER, POTASSIUM_HELD).value().to(DAY64), "days")
```

Each function gives `None` when there is no number. `body_requirement` also gives `None` for a molecule that the body makes, such as cholesterol.

## Why it is not a daily use

A cell keeps most of these molecules and uses them again. No study gives the daily use of a vitamin by one cell. So the page gives what the cell holds. [Cell needs and digestion](Cell-needs-and-digestion) gives the daily use of the five molecules that have one.

`days_of_stock` divides the stock by the daily requirement. It is a scale, and not the time until harm. A body cannot empty its cells.

## Verification

- Water, protein and fat are 92 to 101 percent of each tissue.
- The brain holds 31 g of cholesterol. The known value is about 25 g.
- The hemoglobin of all red cells holds 2.6 g of iron. The known value is about 2.5 g.
- The muscles hold 88 g of potassium, out of about 130 g in the body.

## Errors

The functions raise `Error` when the molecule or the cell type is not valid.

## Limits

- Few human tissues have a full table. The muscle and the fat are those of cattle. The brain and the liver are those of pigs.
- The livers of cattle have far more copper than those of people. The muscles of pigs have far more thiamin. So neither animal serves for all tissues.
- The neuron counts the whole brain, with its support cells.
- The red cell has numbers only for water, protein, iron, zinc and the amino acids of hemoglobin.
- "None found" means that the table has a zero. The cell can still hold a trace.

## References

- USDA National Nutrient Database for Standard Reference, Legacy release, 2018.
- UniProt entries P69905 and P68871, the two chains of human hemoglobin.
- BioNumbers entry 108834, the zinc of human red cells.
- Rich, "The molecular machinery of Keilin's respiratory chain", Biochemical Society Transactions 31, 2003.
- "Dietary Reference Intakes", National Academies, 1997 to 2019.
