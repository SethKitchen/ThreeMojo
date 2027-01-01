# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""The nutrients of 7793 foods, and the sum of what a person eats.

`read_food_table("assets/nutrition/foods.csv")` reads the release "SR Legacy"
of USDA FoodData Central, which `tools/make_foods.mojo` turns into one file.
`named` finds a food by its number, its full name or a common name such as
"banana". `find` searches the names by words. `mass_of` turns "2 slices" or
"1.5 cups" into a mass, by the portions of the source.

`add_foods` adds the foods of another file with the same columns, such as the
labels of products. Only `name` and `energy` must be there. A column `serving`
gives the mass in grams that the numbers of a row are for. It is 100 g without
it.

A `FoodSum` adds foods up. The source does not measure each nutrient of each
food, so a sum can be too low. `unknown` tells the mass of the food that has no
value for a nutrient.
"""

from extensions.nutrition.dash import DashIntake
from extensions.nutrition.digestion import KILOJOULE_PER_KILOCALORIE
from extensions.nutrition.foods import (
    FOOD_GROUPS,
    FoodGroup,
    GRAM64,
    KILOJOULE64,
    food_name,
    require_food,
)
from extensions.numerics.dense import zeros
from loaders.csv import CsvTable, read_csv
from std.math import isnan, nan
from units.si import Energy64, Mass64

comptime FOOD_NUTRIENTS = 19
"""The number of nutrients in the table."""
comptime _BRAND_RANK = 100


@fieldwise_init
struct FoodNutrient(Equatable, ImplicitlyCopyable, Writable):
    """One column of the food table."""

    var value: Int
    """The number of the column, from 0 to 18."""

    def is_valid(self) -> Bool:
        """Return True if this names a nutrient of the table.

        Returns:
            Whether the value is from 0 to 18.
        """
        return 0 <= self.value < FOOD_NUTRIENTS


comptime FOOD_ENERGY = FoodNutrient(0)
comptime FOOD_PROTEIN = FoodNutrient(1)
comptime FOOD_FAT = FoodNutrient(2)
comptime FOOD_SATURATED = FoodNutrient(3)
comptime FOOD_MONOUNSATURATED = FoodNutrient(4)
comptime FOOD_POLYUNSATURATED = FoodNutrient(5)
comptime FOOD_CARBOHYDRATE = FoodNutrient(6)
comptime FOOD_FIBER = FoodNutrient(7)
comptime FOOD_SUGAR = FoodNutrient(8)
comptime FOOD_ALCOHOL = FoodNutrient(9)
comptime FOOD_CHOLESTEROL = FoodNutrient(10)
comptime FOOD_SODIUM = FoodNutrient(11)
comptime FOOD_POTASSIUM = FoodNutrient(12)
comptime FOOD_CALCIUM = FoodNutrient(13)
comptime FOOD_MAGNESIUM = FoodNutrient(14)
comptime FOOD_IRON = FoodNutrient(15)
comptime FOOD_VITAMIN_D = FoodNutrient(16)
comptime FOOD_VITAMIN_B12 = FoodNutrient(17)
comptime FOOD_OMEGA3 = FoodNutrient(18)
"""The sum of EPA and DHA."""


@fieldwise_init
struct NutrientFacts(ImplicitlyCopyable):
    """The name and the unit of a nutrient."""

    var key: String
    """The name of the column in the file."""
    var name: String
    """The name in lower case."""
    var unit: String
    """The unit of the numbers: `kcal`, `g`, `mg` or `µg`."""
    var grams: Float64
    """The grams in one unit, or 0 for the energy."""


def nutrient_facts(nutrient: FoodNutrient) raises -> NutrientFacts:
    """Return the name and the unit of a nutrient.

    Args:
        nutrient: The nutrient.

    Returns:
        The facts.

    Raises:
        Error: If the nutrient is not valid.
    """
    if not nutrient.is_valid():
        raise Error("A nutrient must be one of the 19 columns of the table")
    var facts: List[NutrientFacts] = [
        NutrientFacts("energy", "energy", "kcal", 0),
        NutrientFacts("protein", "protein", "g", 1),
        NutrientFacts("fat", "fat", "g", 1),
        NutrientFacts("saturated", "saturated fat", "g", 1),
        NutrientFacts("monounsaturated", "monounsaturated fat", "g", 1),
        NutrientFacts("polyunsaturated", "polyunsaturated fat", "g", 1),
        NutrientFacts("carbohydrate", "carbohydrate", "g", 1),
        NutrientFacts("fiber", "fiber", "g", 1),
        NutrientFacts("sugar", "sugar", "g", 1),
        NutrientFacts("alcohol", "alcohol", "g", 1),
        NutrientFacts("cholesterol", "cholesterol", "mg", 1e-3),
        NutrientFacts("sodium", "sodium", "mg", 1e-3),
        NutrientFacts("potassium", "potassium", "mg", 1e-3),
        NutrientFacts("calcium", "calcium", "mg", 1e-3),
        NutrientFacts("magnesium", "magnesium", "mg", 1e-3),
        NutrientFacts("iron", "iron", "mg", 1e-3),
        NutrientFacts("vitamin_d", "vitamin D", "µg", 1e-6),
        NutrientFacts("vitamin_b12", "vitamin B12", "µg", 1e-6),
        NutrientFacts("epa_dha", "EPA and DHA", "mg", 1e-3),
    ]
    return facts[nutrient.value]


@fieldwise_init
struct Portion(Copyable, Movable):
    """A household measure of a food."""

    var name: String
    """The name in lower case, such as `cup, chopped`."""
    var mass: Mass64
    """The mass of one."""


@fieldwise_init
struct TableFood(Copyable, Movable):
    """One food of the table."""

    var number: Int
    """The number in FoodData Central, or 0 for a food of another file."""
    var name: String
    """The full name."""
    var common: List[String]
    """The common names, in lower case."""
    var group: Optional[FoodGroup]
    """The food group, or nothing for a dish of more than one."""
    var amounts: List[Float64]
    """The amount in 100 g for each nutrient in its unit, or NaN."""
    var portions: List[Portion]
    """The household measures, in the order of the source."""

    def knows(self, nutrient: FoodNutrient) raises -> Bool:
        """Return True if the source has a value for a nutrient.

        Args:
            nutrient: The nutrient.

        Returns:
            Whether `amount` is more than a zero for a gap.

        Raises:
            Error: If the nutrient is not valid.
        """
        _ = nutrient_facts(nutrient)
        return not isnan(self.amounts[nutrient.value])

    def amount(self, nutrient: FoodNutrient, mass: Mass64) raises -> Float64:
        """Return how much of a nutrient a mass of the food holds.

        Args:
            nutrient: The nutrient.
            mass: The mass of the food.

        Returns:
            The amount in the unit of `nutrient_facts`, and 0 when the source
            has no value.

        Raises:
            Error: If the nutrient is not valid.
        """
        if not self.knows(nutrient):
            return 0
        return self.amounts[nutrient.value] * mass.to(GRAM64) / 100


struct FoodTable(Copyable, Movable, Sized):
    """Foods, with a search by name."""

    var foods: List[TableFood]
    """The foods, in the order of the files."""
    var _numbers: Dict[Int, Int]
    var _names: Dict[String, Int]

    def __init__(out self):
        """Create a table with no food."""
        self.foods = []
        self._numbers = {}
        self._names = {}

    def __len__(self) -> Int:
        """Return the number of foods.

        Returns:
            The foods.
        """
        return len(self.foods)

    def add(mut self, var food: TableFood):
        """Add a food.

        Its names and its number replace those of a food that came before. So
        a food of a person goes before a food of the source.

        Args:
            food: The food.
        """
        var place = len(self.foods)
        if food.number > 0:
            self._numbers[food.number] = place
        self._names[food.name.lower()] = place
        for name in food.common:
            self._names[name] = place
        self.foods.append(food^)

    def add_foods(mut self, file: CsvTable) raises:
        """Add the foods of a file.

        Args:
            file: The rows. A column has the name of a nutrient, or one of
                `id`, `name`, `common`, `group`, `serving` and `portions`. The
                columns `name` and `energy` must be there.

        Raises:
            Error: If a column is not there, a cell is not a number, a number
                is negative, a food has no name or energy, or a group or a
                portion is not valid.
        """
        var columns = _Columns(file)
        for row in range(len(file)):
            self.add(columns.food(file, row))

    def named(self, text: String) -> Optional[Int]:
        """Return the food with a number, a full name or a common name.

        Args:
            text: The number or the name, in any case.

        Returns:
            The place of the food, or nothing.
        """
        var wanted = String(text.strip()).lower()
        var place = self._names.find(wanted)
        if place:
            return place.value()
        try:
            return self._numbers.find(Int(wanted))
        except:
            return None

    def find(self, text: String, most: Int = 10) -> List[Int]:
        """Return the foods whose names hold each word of a text.

        Args:
            text: The words, in any order, as singular or plural.
            most: The largest number of foods to return.

        Returns:
            The places of the foods, the closest name first. A name is closer
            when it has fewer other words. The source writes a brand in large
            letters, and a brand comes after the other foods.
        """
        var wanted = _words(text)
        var out = List[Int]()
        var ranks = List[Int]()
        var exact = self.named(text)
        if len(wanted) == 0:
            return out^
        for place in range(len(self.foods)):
            var rank = _rank(self.foods[place], wanted)
            if exact and exact.value() == place:
                rank = Optional(-1)
            if not rank:
                continue
            var at = len(out)
            while at > 0 and ranks[at - 1] > rank.value():
                at -= 1
            if at < most:
                out.insert(at, place)
                ranks.insert(at, rank.value())
            if len(out) > most:
                _ = out.pop()
                _ = ranks.pop()
        return out^

    def mass_of(
        self, place: Int, amount: Float64, unit: String
    ) raises -> Mass64:
        """Return the mass of an amount of a food.

        Args:
            place: The place of the food.
            amount: How many units, 0 or more.
            unit: A mass (`g`, `kg`, `oz`, `lb`), a volume (`ml`, `l`,
                `tsp`, `tbsp`, `fl oz`, `cup`, `pint`, `quart`), the name of a
                portion, or an empty text for pieces.

        Returns:
            The mass.

        Raises:
            Error: If there is no such food, the amount is negative or not
                finite, or the food has no such portion. The message names the
                portions that it has.
        """
        if not 0 <= place < len(self.foods):
            raise Error("The food table has no food ", place)
        if not 0 <= amount <= 1e9:
            raise Error("An amount of food must be 0 or more")
        ref food = self.foods[place]
        var name = _unit_name(unit)
        var grams = _gram_units(name)
        if grams == 0:
            grams = _portion_grams(food, name)
        if grams == 0:
            var known = String()
            for portion in food.portions:
                known += String(
                    "; " if known.byte_length() > 0 else "", portion.name
                )
            raise Error(
                'No mass for the unit "',
                unit,
                '" of ',
                food.name,
                ". Use g, or one of: ",
                known,
            )
        return Mass64(amount * grams, GRAM64)


def read_food_table(path: String) raises -> FoodTable:
    """Read a file of foods.

    Args:
        path: The path, such as `assets/nutrition/foods.csv`.

    Returns:
        The table.

    Raises:
        Error: If the file cannot be read, or `FoodTable.add_foods` refuses
            it.
    """
    var table = FoodTable()
    table.add_foods(read_csv(path))
    return table^


struct _Columns(Movable):
    """The places of the columns of a file of foods."""

    var nutrients: List[Optional[Int]]
    var name: Int
    var number: Optional[Int]
    var common: Optional[Int]
    var group: Optional[Int]
    var serving: Optional[Int]
    var portions: Optional[Int]

    def __init__(out self, file: CsvTable) raises:
        """Find the columns."""
        var nutrients = List[Optional[Int]]()
        for k in range(FOOD_NUTRIENTS):  # pragma: no branch
            nutrients.append(
                file.find_column(nutrient_facts(FoodNutrient(k)).key)
            )
        _ = file.column("energy")
        self.nutrients = nutrients^
        self.name = file.column("name")
        self.number = file.find_column("id")
        self.common = file.find_column("common")
        self.group = file.find_column("group")
        self.serving = file.find_column("serving")
        self.portions = file.find_column("portions")

    def food(self, file: CsvTable, row: Int) raises -> TableFood:
        """Return the food of a row."""
        var line = String("Line ", file.lines[row], ": ")
        var name = file.cell(row, self.name)
        if name.byte_length() == 0:
            raise Error(line, "a food needs a name")
        var number = _amount(file, row, self.number).or_else(0)
        var serving = _amount(file, row, self.serving).or_else(100)
        if serving == 0:
            raise Error(line, "a serving must be more than 0 g")
        var amounts = List[Float64]()
        for column in self.nutrients:  # pragma: no branch
            var amount = _amount(file, row, column)
            amounts.append(
                amount.value()
                * 100
                / serving if amount else nan[DType.float64]()
            )
        if isnan(amounts[0]):
            raise Error(line, "a food needs its energy")
        var common = List[String]()
        for part in _split(_text(file, row, self.common), ";"):
            common.append(part.lower())
        var portions = List[Portion]()
        for part in _split(_text(file, row, self.portions), ";"):
            var halves = _split(part, "=")
            var grams: Float64
            try:
                grams = Float64(halves[1]) if len(halves) == 2 else 0.0
            except:
                grams = 0
            if not 0 < grams <= 1e6:
                raise Error(line, "a portion must look like cup=240: ", part)
            portions.append(Portion(halves[0].lower(), Mass64(grams, GRAM64)))
        if self.serving and file.number(row, self.serving.value()):
            portions.append(Portion("serving", Mass64(serving, GRAM64)))
        return TableFood(
            Int(number),
            name,
            common^,
            _group_of(_text(file, row, self.group), line),
            amounts^,
            portions^,
        )


def _text(file: CsvTable, row: Int, column: Optional[Int]) raises -> String:
    """Return a cell, or an empty text for a column that is not there."""
    return file.cell(row, column.value()) if column else String()


def _amount(
    file: CsvTable, row: Int, column: Optional[Int]
) raises -> Optional[Float64]:
    """Return a number that is not negative, or nothing."""
    if not column:
        return None
    var value = file.number(row, column.value())
    if value and value.value() < 0:
        raise Error(
            "Line ",
            file.lines[row],
            ": ",
            file.names[column.value()],
            " must not be negative",
        )
    return value


def _split(text: String, mark: String) -> List[String]:
    """Return the parts of a text that are not empty."""
    var out = List[String]()
    for part in text.split(mark):  # pragma: no branch
        var clean = String(part.strip())
        if clean.byte_length() > 0:
            out.append(clean^)
    return out^


def _group_of(text: String, line: String) raises -> Optional[FoodGroup]:
    """Return a group from its number or its name, or nothing."""
    if text.byte_length() == 0:
        return None
    for k in range(FOOD_GROUPS):  # pragma: no branch
        if text == String(k) or text.lower() == food_name(FoodGroup(k)):
            return FoodGroup(k)
    raise Error(line, "no food group has the name ", text)


def _singular(word: String) -> String:
    """Return a word without the end of its plural."""
    var size = word.byte_length()
    if size > 4 and word.endswith("ies"):
        return String(word[byte = : size - 3], "y")
    if size > 4:
        for end in ["oes", "xes", "ches", "shes", "sses"]:
            if word.endswith(end):
                return String(word[byte = : size - 2])
    if size > 3 and word.endswith("s") and not word.endswith("ss"):
        return String(word[byte = : size - 1])
    return word


def _words(text: String) -> List[String]:
    """Return the words of a text in lower case, as singular."""
    var out = List[String]()
    var word = String()
    for point in text.lower().codepoints():
        var code = Int(point)
        if code > 127 or 48 <= code <= 57 or 97 <= code <= 122 or code == 37:
            word += String(point)
        elif word.byte_length() > 0:
            out.append(_singular(word))
            word = String()
    if word.byte_length() > 0:
        out.append(_singular(word))
    return out^


def _rank(food: TableFood, wanted: List[String]) -> Optional[Int]:
    """Return how many other words a name has, or nothing without a match."""
    var best = Optional[Int](None)
    for k in range(len(food.common) + 1):  # pragma: no branch
        var words = _words(food.name if k == 0 else food.common[k - 1])
        var all = True
        for word in wanted:  # pragma: no branch
            if word not in words:
                all = False
        if all:
            var others = len(words) - len(wanted)
            best = min(best.or_else(others), others)
    if best and _is_brand(food.name):
        return best.value() + _BRAND_RANK
    return best


def _is_brand(name: String) -> Bool:
    """Return True if a name has a word of 4 or more large letters."""
    var run = 0
    for byte in name.as_bytes():  # pragma: no branch
        run = run + 1 if 65 <= byte <= 90 else 0
        if run == 4:
            return True
    return False


def _unit_name(unit: String) -> String:
    """Return the short name of a unit, or the unit as singular."""
    var words = _words(unit)
    if len(words) == 0:
        # An empty text is for pieces, and a mark alone is no unit.
        return String(unit.strip())
    var name = String()
    for word in words:  # pragma: no branch
        name += String(" " if name.byte_length() > 0 else "", word)
    var longs: List[String] = [
        "gram",
        "kilogram",
        "ounce",
        "pound",
        "lbs",
        "milliliter",
        "liter",
        "teaspoon",
        "tablespoon",
        "fluid ounce",
        "piece",
        "each",
        "whole",
    ]
    var shorts: List[String] = [
        "g",
        "kg",
        "oz",
        "lb",
        "lb",
        "ml",
        "l",
        "tsp",
        "tbsp",
        "fl oz",
        "",
        "",
        "",
    ]
    for k in range(len(longs)):  # pragma: no branch
        if name == longs[k]:
            return shorts[k]
    return name


def _gram_units(name: String) -> Float64:
    """Return the grams in a unit of mass, or 0."""
    if name == "g":
        return 1
    if name == "kg":
        return 1000
    if name == "oz":
        return 28.349523125
    if name == "lb":
        return 453.59237
    return 0


def _milliliters(name: String) -> Float64:
    """Return the milliliters in a unit of volume, or 0."""
    if name == "ml":
        return 1
    if name == "l":
        return 1000
    if name == "tsp" or name.startswith("teaspoon"):
        return 4.92892159375
    if name == "tbsp" or name.startswith("tablespoon"):
        return 14.78676478125
    if name == "fl oz":
        return 29.5735295625
    if name == "cup" or name.startswith("cup"):
        return 236.5882365
    if name == "pint":
        return 473.176473
    if name == "quart":
        return 946.352946
    return 0


def _names_unit(portion: String, unit: String) -> Bool:
    """Return True if a portion starts with the words of a unit."""
    var words = _words(portion)
    var wanted = _words(unit)
    if len(wanted) == 0 or len(words) < len(wanted):
        return False
    for k in range(len(wanted)):  # pragma: no branch
        if words[k] != wanted[k]:
            return False
    return True


def _portion_grams(food: TableFood, unit: String) -> Float64:
    """Return the grams of one portion, or 0 when the food has none."""
    if unit.byte_length() == 0:
        return _piece_grams(food)
    for portion in food.portions:
        if portion.name == unit:
            return portion.mass.to(GRAM64)
    for portion in food.portions:
        if _names_unit(portion.name, unit):
            return portion.mass.to(GRAM64)
    var volume = _milliliters(unit)
    if volume == 0:
        return 0
    for portion in food.portions:
        var known = _milliliters(portion.name)
        if known > 0:
            return portion.mass.to(GRAM64) / known * volume
    return 0


def _piece_grams(food: TableFood) -> Float64:
    """Return the grams of one piece, or 0.

    The first portion is the usual one. When it is a volume, a medium piece
    counts, and then the first portion that is not a volume.
    """
    var other = 0.0
    for k in range(len(food.portions)):
        ref portion = food.portions[k]
        if _milliliters(portion.name) > 0:
            continue
        var grams = portion.mass.to(GRAM64)
        if k == 0 or portion.name.startswith("medium"):
            return grams
        if other == 0:
            other = grams
    return other


struct FoodSum(Copyable, Movable):
    """What a list of foods holds together."""

    var amounts: List[Float64]
    """The amount of each nutrient, in the unit of `nutrient_facts`."""
    var groups: List[Float64]
    """The grams of each food group."""
    var gaps: List[Float64]
    """The grams of the food with no value for each nutrient."""
    var food: Mass64
    """The mass of all the food."""

    def __init__(out self) raises:
        """Create a sum with no food.

        Raises:
            Error: Never.
        """
        self.amounts = zeros(FOOD_NUTRIENTS)
        self.groups = zeros(FOOD_GROUPS)
        self.gaps = zeros(FOOD_NUTRIENTS)
        self.food = Mass64(0)

    def add(mut self, food: TableFood, mass: Mass64) raises:
        """Add a mass of a food.

        Args:
            food: The food.
            mass: The mass, 0 or more.

        Raises:
            Error: If the mass is negative or not finite.
        """
        if not 0 <= mass.value <= 1e6:
            raise Error("A mass of food must be 0 or more")
        var grams = mass.to(GRAM64)
        for k in range(FOOD_NUTRIENTS):  # pragma: no branch
            if isnan(food.amounts[k]):
                self.gaps[k] += grams
            else:
                self.amounts[k] += food.amounts[k] * grams / 100
        if food.group:
            self.groups[food.group.value().value] += grams
        self.food = self.food + mass

    def energy(self) -> Energy64:
        """Return the energy of the food.

        Returns:
            The energy.
        """
        return Energy64(
            self.amounts[0] * KILOJOULE_PER_KILOCALORIE, KILOJOULE64
        )

    def mass(self, nutrient: FoodNutrient) raises -> Mass64:
        """Return the mass of a nutrient.

        Args:
            nutrient: The nutrient, but not the energy.

        Returns:
            The mass.

        Raises:
            Error: If the nutrient is not valid, or is the energy.
        """
        var facts = nutrient_facts(nutrient)
        if nutrient == FOOD_ENERGY:
            raise Error("The energy of food is not a mass")
        return Mass64(self.amounts[nutrient.value] * facts.grams, GRAM64)

    def unknown(self, nutrient: FoodNutrient) raises -> Mass64:
        """Return the mass of the food with no value for a nutrient.

        Args:
            nutrient: The nutrient.

        Returns:
            The mass of that food, and not of the nutrient.

        Raises:
            Error: If the nutrient is not valid.
        """
        _ = nutrient_facts(nutrient)
        return Mass64(self.gaps[nutrient.value], GRAM64)

    def group(self, group: FoodGroup) raises -> Mass64:
        """Return the mass of the food of a group.

        Args:
            group: The group.

        Returns:
            The mass. Mixed dishes do not count.

        Raises:
            Error: If the group is not valid.
        """
        require_food(group)
        return Mass64(self.groups[group.value], GRAM64)

    def dash_intake(self) raises -> DashIntake:
        """Return the nutrients that the DASH score needs.

        Returns:
            The intake for `dash_score`.

        Raises:
            Error: Never.
        """
        return DashIntake(
            self.energy(),
            self.mass(FOOD_SATURATED),
            self.mass(FOOD_FAT),
            self.mass(FOOD_PROTEIN),
            self.mass(FOOD_CHOLESTEROL),
            self.mass(FOOD_FIBER),
            self.mass(FOOD_MAGNESIUM),
            self.mass(FOOD_CALCIUM),
            self.mass(FOOD_POTASSIUM),
            self.mass(FOOD_SODIUM),
        )
