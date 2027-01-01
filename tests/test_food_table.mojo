# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""The food table. The values are those of USDA FoodData Central, SR Legacy."""

from extensions.nutrition.dash import dash_score
from extensions.nutrition.food_table import (
    FOOD_CALCIUM,
    FOOD_ENERGY,
    FOOD_FIBER,
    FOOD_IRON,
    FOOD_NUTRIENTS,
    FOOD_OMEGA3,
    FOOD_POTASSIUM,
    FOOD_PROTEIN,
    FOOD_SODIUM,
    FOOD_VITAMIN_D,
    FoodNutrient,
    FoodSum,
    FoodTable,
    nutrient_facts,
    read_food_table,
)
from extensions.nutrition.foods import (
    FISH,
    FRUITS,
    FoodGroup,
    GRAM64,
    KILOJOULE64,
    SWEET_DRINKS,
    WHOLE_GRAINS,
)
from loaders.csv import parse_csv
from std.math import nan
from std.testing import (
    TestSuite,
    assert_almost_equal,
    assert_equal,
    assert_false,
    assert_raises,
    assert_true,
)
from units.si import Mass64

comptime FOODS = "assets/nutrition/foods.csv"


def _small(rows: String) raises -> FoodTable:
    """Return the table of a few rows."""
    var table = FoodTable()
    table.add_foods(parse_csv(rows))
    return table^


def _grams(
    table: FoodTable, food: String, amount: Float64, unit: String
) raises -> Float64:
    """Return the grams of an amount of a food with a common name."""
    return table.mass_of(table.named(food).value(), amount, unit).to(GRAM64)


def test_the_table_has_the_foods_of_the_source() raises:
    var table = read_food_table(FOODS)
    assert_equal(len(table), 7793)
    var banana = table.named("Banana").value()
    assert_equal(banana, table.named("173944").value())
    assert_equal(banana, table.named("bananas, raw").value())
    ref food = table.foods[banana]
    assert_equal(food.number, 173944)
    assert_equal(food.group.value().value, FRUITS.value)
    var mass = Mass64(200, GRAM64)
    assert_almost_equal(food.amount(FOOD_ENERGY, mass), 178, atol=1e-9)
    assert_almost_equal(food.amount(FOOD_POTASSIUM, mass), 716, atol=1e-9)
    assert_almost_equal(food.amount(FOOD_FIBER, mass), 5.2, atol=1e-9)
    ref salmon = table.foods[table.named("wild salmon").value()]
    assert_equal(salmon.group.value().value, FISH.value)
    assert_almost_equal(salmon.amount(FOOD_OMEGA3, Mass64(0.1)), 1840, atol=1)
    ref cola = table.foods[table.named("cola").value()]
    assert_equal(cola.group.value().value, SWEET_DRINKS.value)
    assert_false(table.foods[table.named("pizza").value()].group)
    assert_false(table.named("a food of no planet"))
    assert_false(table.named("1"))
    # A search takes the plural for the singular, in any order of the words.
    var found = table.find("oil olive", 3)
    assert_equal(len(found), 3)
    assert_equal(found[0], table.named("olive oil").value())
    assert_equal(
        table.find("raw strawberry", 1)[0], table.named("strawberries").value()
    )
    for place in table.find("cherries sweet", 100):
        assert_true("weet" in table.foods[place].name)
    assert_equal(len(table.find("no such food here")), 0)
    assert_equal(len(table.find(" , ")), 0)
    # Household measures.
    assert_almost_equal(_grams(table, "egg", 2, ""), 100, atol=1e-9)
    assert_almost_equal(_grams(table, "banana", 1, "each"), 118, atol=1e-9)
    assert_almost_equal(_grams(table, "olive oil", 2, "tbsp"), 27, atol=1e-9)
    assert_almost_equal(_grams(table, "milk", 1.5, "Cups"), 366, atol=1e-9)
    assert_almost_equal(_grams(table, "tomato soup", 1, "cup"), 248, atol=1e-9)
    assert_almost_equal(_grams(table, "ice cream", 1, "cup"), 132, atol=1e-9)
    assert_almost_equal(
        _grams(table, "whole wheat bread", 2, "slices"), 64, atol=1e-9
    )


comptime ROWS = """id,name,common,group,energy,sodium,portions
1,"Berry, red",berry;red one,2,50,1,cup=150;small one=3;medium (1 in)=5;box=90
2,"Berry, red, dried",,Fruits,300,,box=90;cup=120
3,"Oat drink",,,40,,cup (8 fl oz)=240
4,"Paste",,,500,900,cup=200;scoop=30
5,"Dust",,,500,900,
6,"Syrup",,,260,2,teaspoon=7
"""


def test_amounts_have_a_mass() raises:
    var table = _small(ROWS)
    for row in [
        ("g", 2.0, 2.0),
        ("grams", 2.0, 2.0),
        ("kg", 1.0, 1000.0),
        ("oz", 1.0, 28.349523125),
        ("Pounds", 1.0, 453.59237),
        ("lbs", 1.0, 453.59237),
        ("cup", 2.0, 300.0),
        ("", 1.0, 5.0),
        ("small", 1.0, 3.0),
        ("boxes", 1.0, 90.0),
        ("ml", 236.5882365, 150.0),
        ("liter", 0.2365882365, 150.0),
        ("tablespoons", 16.0, 150.0),
        ("fl oz", 8.0, 150.0),
        ("pint", 1.0, 300.0),
        ("quart", 1.0, 600.0),
        ("tsp", 48.0, 150.0),
    ]:
        assert_almost_equal(
            table.mass_of(0, row[1], row[0]).to(GRAM64), row[2], atol=1e-9
        )
    # The first portion is a piece, or the first one that is not a volume.
    assert_almost_equal(table.mass_of(1, 1, "").to(GRAM64), 90, atol=1e-9)
    assert_almost_equal(table.mass_of(3, 1, "").to(GRAM64), 30, atol=1e-9)
    assert_almost_equal(table.mass_of(2, 4, "fl oz").to(GRAM64), 120, atol=1e-9)
    assert_almost_equal(table.mass_of(5, 3, "tsp").to(GRAM64), 21, atol=1e-9)
    assert_almost_equal(table.mass_of(5, 1, "tbsp").to(GRAM64), 21, atol=1e-9)
    with assert_raises(contains="one of: cup; scoop"):
        _ = table.mass_of(3, 1, "slice")
    with assert_raises(contains='unit "slice of it all" of Paste'):
        _ = table.mass_of(3, 1, "slice of it all")
    for unit in ["", "cup"]:
        with assert_raises(contains="No mass for the unit"):
            _ = table.mass_of(4, 1, unit)
    with assert_raises(contains="No mass for the unit"):
        _ = table.mass_of(2, 1, "")
    for bad in [-1, 6]:
        with assert_raises(contains="no food"):
            _ = table.mass_of(bad, 1, "g")
    for bad in [-1.0, nan[DType.float64]()]:
        with assert_raises(contains="must be 0 or more"):
            _ = table.mass_of(0, bad, "g")


def test_a_search_puts_the_closest_name_first() raises:
    var table = _small(ROWS)
    var found = table.find("berries")
    assert_equal(len(found), 2)
    assert_equal(found[0], 0)
    assert_equal(table.find("dried berry")[0], 1)
    assert_equal(len(table.find("berry", 1)), 1)
    # A food of the person takes the name of a food of the source.
    table.add_foods(
        parse_csv(
            "name,energy,common,serving,sodium,group\n"
            + "My berry,90,Berry;dash,30,60,whole grains\n"
        )
    )
    assert_equal(table.named("berry").value(), 6)
    assert_equal(table.find("berry")[0], 6)
    ref mine = table.foods[6]
    assert_equal(mine.number, 0)
    assert_equal(mine.group.value().value, WHOLE_GRAINS.value)
    assert_almost_equal(
        mine.amount(FOOD_ENERGY, Mass64(30, GRAM64)), 90, atol=1e-9
    )
    assert_almost_equal(
        table.mass_of(6, 2, "serving").to(GRAM64), 60, atol=1e-9
    )
    assert_almost_equal(table.mass_of(6, 2, "").to(GRAM64), 60, atol=1e-9)
    # The words of plurals.
    for row in [("dishes", "dish"), ("glass", "glass"), ("potatoes", "potato")]:
        var one = _small(String("name,energy\n", row[1], ",1\n"))
        assert_equal(len(one.find(row[0])), 1)
    # A brand comes last, with its shorter name.
    var brands = _small(
        "name,energy\nBRAND pie,1\nPie with many kinds of KFC fruit,2\n"
    )
    assert_equal(brands.find("pie")[0], 1)
    assert_equal(len(brands.find("pie")), 2)
    assert_equal(brands.find("pie", 1)[0], 1)
    # A table with no foods, and a name with a letter that is not ASCII.
    assert_equal(len(_small("name,energy\n").find("pie")), 0)
    var cream = _small(
        "name,energy,portions\nCrème fraîche,380,slice=20;cup=240\n"
    )
    assert_equal(len(cream.find("crème")), 1)
    assert_equal(len(cream.find("creme")), 0)
    # A cup gives the grams of a tablespoon, and the slice does not.
    assert_almost_equal(cream.mass_of(0, 2, "tbsp").to(GRAM64), 30, atol=1e-6)
    with assert_raises():
        _ = cream.mass_of(0, 1, "?")


def test_a_sum_has_nutrients_groups_and_gaps() raises:
    var table = _small(ROWS)
    var total = FoodSum()
    total.add(table.foods[0], Mass64(200, GRAM64))
    total.add(table.foods[1], Mass64(50, GRAM64))
    total.add(table.foods[3], Mass64(10, GRAM64))
    assert_almost_equal(total.energy().to(KILOJOULE64), 300 * 4.184, atol=1e-9)
    assert_almost_equal(total.mass(FOOD_SODIUM).to(GRAM64), 0.092, atol=1e-12)
    assert_almost_equal(total.unknown(FOOD_SODIUM).to(GRAM64), 50, atol=1e-9)
    assert_almost_equal(total.unknown(FOOD_IRON).to(GRAM64), 260, atol=1e-9)
    assert_almost_equal(total.group(FRUITS).to(GRAM64), 250, atol=1e-9)
    assert_almost_equal(total.food.to(GRAM64), 260, atol=1e-9)
    assert_equal(table.foods[1].amount(FOOD_SODIUM, Mass64(1)), 0)
    assert_false(table.foods[1].knows(FOOD_SODIUM))
    var intake = total.dash_intake()
    assert_almost_equal(intake.sodium.to(GRAM64), 0.092, atol=1e-12)
    assert_true(0 <= dash_score(intake) <= 9)
    with assert_raises(contains="not a mass"):
        _ = total.mass(FOOD_ENERGY)
    with assert_raises(contains="14 groups"):
        _ = total.group(FoodGroup(14))
    for bad in [-1.0, nan[DType.float64]()]:
        with assert_raises(contains="must be 0 or more"):
            total.add(table.foods[0], Mass64(bad))


def test_each_nutrient_has_a_name_and_a_unit() raises:
    assert_equal(nutrient_facts(FOOD_PROTEIN).unit, "g")
    assert_equal(nutrient_facts(FOOD_CALCIUM).grams, 1e-3)
    assert_equal(nutrient_facts(FOOD_VITAMIN_D).name, "vitamin D")
    for bad in [-1, FOOD_NUTRIENTS]:
        with assert_raises(contains="19 columns"):
            _ = nutrient_facts(FoodNutrient(bad))
        with assert_raises(contains="19 columns"):
            _ = FoodSum().unknown(FoodNutrient(bad))


def test_files_of_foods_that_are_wrong() raises:
    for row in [
        ("name\nx\n", "no column with the name energy"),
        ("energy\n1\n", "no column with the name name"),
        ("name,energy\n,1\n", "Line 2: a food needs a name"),
        ("name,energy\nx,\n", "Line 2: a food needs its energy"),
        ("name,energy\nx,-1\n", "energy must not be negative"),
        ("name,energy\nx,much\n", "must be a number"),
        ("name,energy,serving\nx,1,0\n", "more than 0 g"),
        ("name,energy,group\nx,1,cake\n", "no food group has the name cake"),
        ("name,energy,portions\nx,1,cup\n", "must look like cup=240"),
        ("name,energy,portions\nx,1,cup=full\n", "must look like cup=240"),
        ("name,energy,portions\nx,1,cup=0\n", "must look like cup=240"),
    ]:
        with assert_raises(contains=row[1]):
            _ = _small(row[0])
    # A serving with no number is 100 g, and adds no portion.
    var table = _small("name,energy,serving\nx,70,\n")
    assert_equal(len(table.foods[0].portions), 0)
    assert_equal(table.foods[0].amounts[0], 70)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
