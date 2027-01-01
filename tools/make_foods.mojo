# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Write the food table from the files of USDA FoodData Central.

    mojo run --num-threads 1 -I . tools/make_foods.mojo FOLDER

`FOLDER` holds the CSV files of the release "SR Legacy" of April 2018, from
<https://fdc.nal.usda.gov/download-datasets>. They are in the public domain
under CC0 1.0. The tool writes `assets/nutrition/foods.csv`, with the common
names of `assets/nutrition/common_foods.csv`.

The release has no food groups of a diet. `_group` picks one from the category
and the name, and it leaves out the dishes that mix groups.
"""

from extensions.nutrition.food_table import FOOD_NUTRIENTS
from extensions.nutrition.foods import (
    ADDED_OILS,
    DAIRY,
    EGGS,
    FISH,
    FRUITS,
    FoodGroup,
    LEGUMES,
    NUTS,
    PROCESSED_MEAT,
    RED_MEAT,
    REFINED_GRAINS,
    SWEET_DRINKS,
    VEGETABLES,
    WHITE_MEAT,
    WHOLE_GRAINS,
)
from loaders.csv import CsvTable, csv_cell, read_csv
from std.sys import argv
from tools._fixtures import rounded, write_text

comptime EPA = 18
"""The column of the sum of EPA and DHA."""
comptime NAMES = "id,name,common,group,energy,protein,fat,saturated,monounsaturated,polyunsaturated,carbohydrate,fiber,sugar,alcohol,cholesterol,sodium,potassium,calcium,magnesium,iron,vitamin_d,vitamin_b12,epa_dha,portions"


def _has(name: String, words: List[String]) -> Bool:
    """Return True if a name holds one of the words."""
    for word in words:
        if word in name:
            return True
    return False


def _starts(name: String, words: List[String]) -> Bool:
    """Return True if a name starts with one of the words."""
    for word in words:
        if name.startswith(word):
            return True
    return False


def _grain(name: String) -> FoodGroup:
    """Return whole or refined grains by the name."""
    if _has(
        name.replace("whole milk", ""),
        [
            "whole",
            "brown",
            "wild",
            "oat",
            "quinoa",
            "bulgur",
            "barley",
            "buckwheat",
            "millet",
            "amaranth",
            "teff",
            "sorghum",
            "spelt",
            "kamut",
            "rye",
            "bran",
            "granola",
            "muesli",
            "shredded wheat",
            "cheerios",
            "multi-grain",
        ],
    ):
        return WHOLE_GRAINS
    return REFINED_GRAINS


def _group(
    category: Int, name: String, sugar: Float64
) raises -> Optional[FoodGroup]:
    """Return the group of a food, or nothing for a mixed dish."""
    if category == 1:
        if name.startswith("egg") and not name.startswith("eggnog"):
            return EGGS
        if _starts(name, ["milk", "cheese", "yogurt", "kefir"]):
            return DAIRY
    elif category == 4 and name.startswith("oil,"):
        return ADDED_OILS
    elif category == 5:
        return WHITE_MEAT
    elif category == 7 and "meatless" not in name:
        return PROCESSED_MEAT
    elif category == 8 or category == 20:
        return _grain(name)
    elif category == 9 and "juice," not in name and "juice " not in name:
        return FRUITS
    elif category == 10 or category == 13 or category == 17:
        if _has(name, ["cured", "bacon", "ham,", "corned", "jerky"]):
            return PROCESSED_MEAT
        return RED_MEAT
    elif category == 11:
        if name.startswith("edamame"):
            return LEGUMES
        if not _starts(
            name,
            [
                "potato",
                "sweet potato",
                "corn",
                "cassava",
                "yam",
                "taro",
                "catsup",
            ],
        ):
            return VEGETABLES
    elif category == 12 and "coconut" not in name:
        return NUTS
    elif category == 14:
        if (
            sugar >= 4
            and _has(
                name,
                [
                    "carbonated",
                    "drink",
                    "ade",
                    "punch",
                    "tea",
                    "energy",
                    "cocktail",
                ],
            )
            and not _has(name, ["milk", "powder", "concentrate", "alcoholic"])
        ):
            return SWEET_DRINKS
    elif category == 15:
        return FISH
    elif category == 16:
        if name.startswith("peanut"):
            return NUTS
        if not _has(
            name, ["milk", "meat", "yogurt", "sauce", "bacon", "sausage"]
        ):
            return LEGUMES
    elif category == 18:
        if _starts(
            name,
            [
                "bread",
                "roll",
                "bagel",
                "tortilla",
                "english",
                "muffins, english",
                "cracker",
                "pancake",
                "waffle",
            ],
        ):
            return _grain(name)
    elif category == 23 and "popcorn" in name:
        return WHOLE_GRAINS
    return None


def _short(text: String) raises -> String:
    """Return a number without the zeros at its end."""
    return _plain(Float64(text))


def _plain(value: Float64) raises -> String:
    """Return a number with at most four decimals, and no point for a whole."""
    var near = rounded(value, 4)
    if near == Float64(Int(near)):
        return String(Int(near))
    return String(near)


def _clean(name: String) raises -> String:
    """Return a name without the note of a program of the source."""
    var at = name.find("(Includes foods for USDA")
    if at:
        return String(String(name[byte = : at.value()]).strip())
    return name


def main() raises:
    var folder = String(argv()[1])
    var foods = read_csv(folder + "/food.csv")
    var categories = read_csv(folder + "/food_category.csv")
    var rows = Dict[String, Int]()
    var count = len(foods)
    for k in range(count):
        rows[foods.cell(k, foods.column("fdc_id"))] = k
    if len(categories) < 28:
        raise Error("The categories are not those of SR Legacy")

    var common = Dict[String, String]()
    var listed = read_csv("assets/nutrition/common_foods.csv")
    for k in range(len(listed)):
        var id = listed.cell(k, 0)
        if id not in rows:
            raise Error("A common name has no food: ", id)
        var names = listed.cell(k, 1)
        if id in common:
            names = String(common[id], ";", names)
        common[id] = names

    # The numbers of the nutrients, in the order of `FoodNutrient`.
    var numbers: List[String] = [
        "1008",
        "1003",
        "1004",
        "1258",
        "1292",
        "1293",
        "1005",
        "1079",
        "2000",
        "1018",
        "1253",
        "1093",
        "1092",
        "1087",
        "1090",
        "1089",
        "1114",
        "1178",
        "1278",
    ]
    var place = Dict[String, Int]()
    for k in range(len(numbers)):
        place[numbers[k]] = k
    var amounts = List[String](length=count * FOOD_NUTRIENTS, fill="")
    var dha = Dict[Int, Float64]()
    var epa = Dict[Int, Float64]()
    var contents = read_csv(folder + "/food_nutrient.csv")
    var food_at = contents.column("fdc_id")
    var number_at = contents.column("nutrient_id")
    var amount_at = contents.column("amount")
    for k in range(len(contents)):
        var number = contents.cell(k, number_at)
        var row = rows[contents.cell(k, food_at)]
        if number == "1272":
            dha[row] = contents.number(k, amount_at).value()
        elif number == "1278":
            epa[row] = contents.number(k, amount_at).value()
        elif number in place:
            amounts[row * FOOD_NUTRIENTS + place[number]] = _short(
                contents.cell(k, amount_at)
            )
    for entry in epa.items():
        if entry.key in dha:
            amounts[entry.key * FOOD_NUTRIENTS + EPA] = _plain(
                1000 * (entry.value + dha[entry.key])
            )

    var portions = List[String](length=count, fill="")
    var parts = read_csv(folder + "/food_portion.csv")
    for k in range(len(parts)):
        var row = rows[parts.cell(k, parts.column("fdc_id"))]
        var name = parts.cell(k, parts.column("modifier")).lower()
        name = name.replace(";", ",").replace("=", " ")
        var amount = parts.number(k, parts.column("amount")).or_else(0)
        var grams = parts.number(k, parts.column("gram_weight")).or_else(0)
        # "serving 1/2 cup" of 66 g is a cup of 132 g.
        for share in [1, 2, 4]:
            var head = String("serving 1", "/" if share > 1 else "")
            head += String(share, " ") if share > 1 else " "
            if name.startswith(head):
                var rest = String(name[byte = head.byte_length() :])
                name = rest^
                grams *= Float64(share)
        # An ounce and a pound need no row.
        if name == "oz" or name == "lb" or amount <= 0 or grams <= 0:
            continue
        if portions[row].byte_length() > 0:
            portions[row] += ";"
        portions[row] += String(name, "=", _plain(rounded(grams / amount, 2)))

    var out = String(NAMES, "\n")
    for k in range(count):
        var id = foods.cell(k, foods.column("fdc_id"))
        var name = _clean(foods.cell(k, foods.column("description")))
        var category = Int(foods.cell(k, foods.column("food_category_id")))
        var sugar_text = amounts[k * FOOD_NUTRIENTS + 8]
        var sugar = 0.0 if sugar_text == "" else Float64(sugar_text)
        out += String(id, ",", csv_cell(name), ",")
        out += csv_cell(common[id] if id in common else String())
        out += ","
        var group = _group(category, name.lower(), sugar)
        if group:
            out += String(group.value().value)
        for j in range(FOOD_NUTRIENTS):
            out += String(",", amounts[k * FOOD_NUTRIENTS + j])
        out += String(",", csv_cell(portions[k]), "\n")
    write_text("assets/nutrition/foods.csv", out)
    print("assets/nutrition/foods.csv:", count, "foods")
