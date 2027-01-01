# Food table

`extensions/nutrition/food_table.mojo` gives the nutrients of 7793 foods, and adds up what a person eats. The data are those of USDA FoodData Central, release SR Legacy of 2018, in `assets/nutrition/foods.csv`.

## Add up a day of food

```mojo
from extensions.nutrition.dash import dash_score
from extensions.nutrition.food_table import (
    FOOD_SODIUM,
    FoodSum,
    read_food_table,
)
from extensions.nutrition.foods import GRAM64

var table = read_food_table("assets/nutrition/foods.csv")
var day = FoodSum()
var bread = table.named("whole wheat bread").value()
day.add(table.foods[bread], table.mass_of(bread, 2, "slices"))
var egg = table.named("egg").value()
day.add(table.foods[egg], table.mass_of(egg, 1, ""))
print(day.mass(FOOD_SODIUM).to(GRAM64), dash_score(day.dash_intake()))
```

## Find a food

| Method | What it finds |
|---|---|
| `named(text)` | The food with this number, full name or common name, or nothing |
| `find(text, most)` | The foods whose names hold each word, the closest name first. A brand comes after the other foods |

350 foods have common names, such as "banana" or "2% milk". They are in `assets/nutrition/common_foods.csv`. A search takes "strawberry" for "strawberries".

## Give an amount

`mass_of(place, amount, unit)` takes these units:

- A mass: `g`, `kg`, `oz` or `lb`.
- A volume: `ml`, `l`, `tsp`, `tbsp`, `fl oz`, `cup`, `pint` or `quart`. The source must have one volume of the food.
- A portion of the source, such as `slice`, `large` or `can`.
- An empty text for pieces. It takes the first portion, and a medium piece when the first portion is a volume.

An error names the portions that the food has.

## Add your own foods

`add_foods` adds the rows of a file with the same columns. Only `name` and `energy` must be there. `serving` is the mass in grams that the numbers of the row are for, so you can copy a label:

```csv
name,common,serving,energy,protein,fat,saturated,carbohydrate,fiber,sugar,sodium,potassium
House bean soup,bean soup,245,180,9,4,0.5,28,8,4,480,620
```

A food that comes later takes the name of an earlier one.

## Nutrients

`FoodNutrient` names the 19 columns, and `nutrient_facts` gives the name and the unit of each.

| Unit | Nutrients |
|---|---|
| kcal | Energy |
| g | Protein, fat, saturated, monounsaturated and polyunsaturated fat, carbohydrate, fiber, sugar, alcohol |
| mg | Cholesterol, sodium, potassium, calcium, magnesium, iron, EPA with DHA |
| µg | Vitamin D, vitamin B12 |

The source does not have each nutrient of each food. `FoodSum.unknown(nutrient)` gives the mass of the food without a value. When it is large, the sum is too low.

## Food groups

`FoodSum.group(group)` gives the grams of each of the 14 groups of [Nutrition and longevity](Nutrition-and-longevity). `tools/make_foods.mojo` picks the group of a food from its category and its name. Dishes that mix groups have no group. Potatoes, corn and fruit juices have none too, because the studies of vegetables and fruits do not count them.

## Read other CSV files

`loaders/csv.mojo` reads a file whose first row names the columns.

| Function | What it does |
|---|---|
| `read_csv(path, comments)` | Reads a file into a `CsvTable` |
| `parse_csv(text, comments)` | Reads a text |
| `CsvTable.column(name)` | Gives the place of a column, in any case of its name |
| `CsvTable.cell(row, column)` | Gives a text |
| `CsvTable.number(row, column)` | Gives a number, or nothing for an empty cell |
| `csv_cell(text)` | Puts a text in quotes when it needs them |

Cells follow RFC 4180. A row can leave out its last cells, and spaces around a cell go away. With `comments`, a line that starts with `#` does not count. Each error tells the line.

## Make the file again

```bash
.venv/bin/mojo run --num-threads 1 -I . tools/make_foods.mojo FOLDER
```

`FOLDER` holds the CSV files of SR Legacy from <https://fdc.nal.usda.gov/download-datasets>.

## Verification

- All 129,574 values of the 18 nutrients of the source are the same in the file, to four decimals.
- The sum of EPA and DHA is that of the two columns of the source.

## Errors

| Case | Functions |
|---|---|
| A column is not there, or two have the same name | `add_foods`, `CsvTable` |
| A cell is not a number, or is negative | `number`, `add_foods` |
| A quote has no end, or a row has too many cells | `parse_csv` |
| A food has no name, no energy, or a group or a portion that is not valid | `add_foods` |
| The unit is not one of the food | `mass_of` |
| The nutrient is not valid | `nutrient_facts`, `amount`, `mass`, `unknown` |

## Limits

- The foods are those of the United States in 2018. Few brands are there.
- Cooked vegetables, rice and pasta have no added salt. Add the salt of the kitchen as a food.

## References

- U.S. Department of Agriculture, Agricultural Research Service, "FoodData Central: SR Legacy", 2019, <https://fdc.nal.usda.gov>.
- Shafranovich, "Common Format and MIME Type for Comma-Separated Values (CSV) Files", RFC 4180, 2005.
