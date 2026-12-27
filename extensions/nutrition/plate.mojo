# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""The foods that meet the needs of the cells in one day.

`plan_plate` takes the needs of a day and finds the mass of each food. The
plate gives the energy exactly, so the weight is steady. It gives at least the
glucose, the protein, the iron and the omega-3 fat, and less iron than the
upper limit. Drinks give the water that the food leaves out.

Many plates do that, and a `PlateGoal` picks one. `FEWEST_GRAMS` is the least
food that the cells ask for. `LONGEST_LIFE` is the plate closest to
`optimal_diet`, the diet with the longest life expectancy of Food4HealthyLife.
Each food group changes by a share of its target. The distance is the sum of
those shares, and the largest one times the number of groups. Both goals are
linear programs.

The needs count five molecules and the energy. Pass `all_micronutrients()` to
hold the plate to the vitamins, the other minerals and the fats too.
"""

from extensions.nutrition.digestion import (
    APPLE,
    BEEF,
    BROCCOLI,
    CHICKEN,
    COLA,
    EGG,
    FRANKFURTER,
    Food,
    LENTILS,
    MILK,
    OLIVE_OIL,
    SALMON,
    SPINACH,
    TAP_WATER,
    WALNUTS,
    WHITE_BREAD,
    WHOLE_WHEAT_BREAD,
    composition,
    require_known_food,
)
from extensions.nutrition.foods import (
    ADDED_OILS,
    DAIRY,
    Diet,
    EGGS,
    FISH,
    FRUITS,
    FoodGroup,
    GRAM64,
    KILOJOULE64,
    LEGUMES,
    NUTS,
    PROCESSED_MEAT,
    RED_MEAT,
    REFINED_GRAINS,
    SWEET_DRINKS,
    VEGETABLES,
    WHITE_MEAT,
    WHOLE_GRAINS,
    optimal_diet,
)
from extensions.nutrition.needs import DayNeeds
from extensions.nutrition.requirements import (
    Micronutrient,
    SODIUM_SALT,
    all_micronutrients,
    food_content,
    require_micronutrient,
    requirement,
)
from extensions.numerics.linear_program import (
    LP_OPTIMAL,
    LinearProgram,
    solve_linear_program,
)
from std.math import inf
from units.si import Energy64, Mass64

comptime IRON_LIMIT = 45.0
"""The most iron in a day, in milligrams."""


@fieldwise_init
struct PlateGoal(Equatable, ImplicitlyCopyable, Writable):
    """Which of the plates that meet the needs to take."""

    var value: Int
    """The number of the goal, 0 or 1."""

    def is_valid(self) -> Bool:
        """Return True if this names a goal.

        Returns:
            Whether the value is 0 or 1.
        """
        return 0 <= self.value < 2


comptime FEWEST_GRAMS = PlateGoal(0)
"""The plate with the least mass of food."""
comptime LONGEST_LIFE = PlateGoal(1)
"""The plate closest to the diet with the longest life expectancy."""


def food_group(food: Food) raises -> FoodGroup:
    """Return the group of a food in the diets of `foods`.

    Args:
        food: The food, but not tap water.

    Returns:
        The group.

    Raises:
        Error: If the food is not valid, or is tap water.
    """
    require_known_food(food)
    if food == TAP_WATER:
        raise Error("Tap water has no food group")
    var groups: List[FoodGroup] = [
        VEGETABLES,
        VEGETABLES,
        FRUITS,
        LEGUMES,
        WHOLE_GRAINS,
        FISH,
        NUTS,
        DAIRY,
        WHITE_MEAT,
        EGGS,
        ADDED_OILS,
        # Tap water has none, and never gets here.
        ADDED_OILS,
        REFINED_GRAINS,
        RED_MEAT,
        PROCESSED_MEAT,
        SWEET_DRINKS,
    ]
    return groups[food.value]


def long_life_foods() -> List[Food]:
    """Return the foods of the groups that the longest-living diet has.

    Two kinds of vegetable share their group, because broccoli alone leaves
    the diet short of vitamin A.

    Returns:
        Twelve foods, from whole-wheat bread to white bread.
    """
    return [
        WHOLE_WHEAT_BREAD,
        BROCCOLI,
        SPINACH,
        APPLE,
        LENTILS,
        SALMON,
        MILK,
        CHICKEN,
        EGG,
        WALNUTS,
        OLIVE_OIL,
        WHITE_BREAD,
    ]


def western_foods() -> List[Food]:
    """Return one food for each group of a typical Western diet.

    Returns:
        The foods of `long_life_foods`, then beef, a frankfurter and cola.
    """
    var foods = long_life_foods()
    foods.append(BEEF)
    foods.append(FRANKFURTER)
    foods.append(COLA)
    return foods^


struct Plate(Copyable, Movable):
    """The foods of one day."""

    var foods: List[Food]
    """The foods."""
    var masses: List[Mass64]
    """The mass of each food."""
    var drink: Mass64
    """The water to drink."""

    def __init__(
        out self,
        var foods: List[Food],
        var masses: List[Mass64],
        drink: Mass64 = Mass64(0),
    ) raises:
        """Put foods on a plate.

        Args:
            foods: The foods.
            masses: The mass of each food.
            drink: The water to drink.

        Raises:
            Error: If the lists differ in length, a food is not valid, or a
                mass is negative or not finite.
        """
        if len(foods) != len(masses):
            raise Error("Each food on a plate needs one mass")
        for food in foods:
            require_known_food(food)
        for mass in masses:
            _require_amount(mass)
        _require_amount(drink)
        self.foods = foods^
        self.masses = masses^
        self.drink = drink

    def brings(self) raises -> DayNeeds:
        """Return what the plate brings.

        Returns:
            The energy and the nutrients. Glucose counts all the carbohydrate
            but the fiber.

        Raises:
            Error: Never.
        """
        var total = PlateTotals()
        for i in range(len(self.foods)):
            total.add(self.foods[i], self.masses[i].to(GRAM64) / 100)
        return DayNeeds(
            Energy64(total.energy, KILOJOULE64),
            Mass64(total.glucose, GRAM64),
            Mass64(total.water / 1000 + self.drink.value),
            Mass64(total.protein, GRAM64),
            Mass64(total.iron / 1000, GRAM64),
            Mass64(total.dha / 1000, GRAM64),
        )

    def content(self, micronutrient: Micronutrient) raises -> Float64:
        """Return how much of a micronutrient the plate holds.

        Args:
            micronutrient: The micronutrient.

        Returns:
            The amount, in the unit of its `requirement`.

        Raises:
            Error: If the micronutrient is not valid.
        """
        require_micronutrient(micronutrient)
        var total = 0.0
        for i in range(len(self.foods)):
            var hundreds = self.masses[i].to(GRAM64) / 100
            total += food_content(self.foods[i], micronutrient) * hundreds
        return total

    def shortages(self) raises -> List[Micronutrient]:
        """Return the micronutrients that the plate has too little of.

        Returns:
            Each micronutrient below its requirement.

        Raises:
            Error: Never.
        """
        var out = List[Micronutrient]()
        for one in all_micronutrients():  # pragma: no branch
            if _short_of(self.content(one), requirement(one).least):
                out.append(one)
        return out^

    def overages(self) raises -> List[Micronutrient]:
        """Return the micronutrients that the plate has too much of.

        Returns:
            Each micronutrient above its limit.

        Raises:
            Error: Never.
        """
        var out = List[Micronutrient]()
        for one in all_micronutrients():  # pragma: no branch
            if self.content(one) > 1.001 * requirement(one).most:
                out.append(one)
        return out^


def _short_of(amount: Float64, least: Float64) -> Bool:
    """Return True for less than 99.9 percent of a need."""
    return amount < 0.999 * least


struct PlateTotals(ImplicitlyCopyable):
    """Running sums over the foods of a plate."""

    var energy: Float64
    """Kilojoules."""
    var glucose: Float64
    """Grams of carbohydrate that is not fiber."""
    var water: Float64
    """Grams."""
    var protein: Float64
    """Grams."""
    var iron: Float64
    """Milligrams."""
    var dha: Float64
    """Milligrams."""

    def __init__(out self):
        """Start at zero."""
        self.energy = 0
        self.glucose = 0
        self.water = 0
        self.protein = 0
        self.iron = 0
        self.dha = 0

    def add(mut self, food: Food, hundreds: Float64) raises:
        """Add a mass of a food.

        Args:
            food: The food.
            hundreds: The mass, in units of 100 g.

        Raises:
            Error: If the food is not valid.
        """
        var parts = composition(food)
        self.energy += parts.energy.to(KILOJOULE64) * hundreds
        self.glucose += (parts.carbohydrate - parts.fiber) * hundreds
        self.water += parts.water * hundreds
        self.protein += parts.protein * hundreds
        self.iron += parts.iron * hundreds
        self.dha += parts.dha * hundreds


def _require_amount(mass: Mass64) raises:
    """Refuse a mass that is negative or not finite."""
    if not (0 <= mass.value <= Float64.max_finite):
        raise Error("A mass on a plate must be finite and not negative")


def plan_plate(
    needs: DayNeeds,
    foods: List[Food],
    goal: PlateGoal,
    micronutrients: List[Micronutrient] = [],
    sweat_sodium: Mass64 = Mass64(0),
) raises -> Plate:
    """Return the plate that meets the needs and is best by the goal.

    Args:
        needs: What the food must bring.
        foods: The foods to choose from, each once.
        goal: Which plate to take.
        micronutrients: The micronutrients that the plate must also have
            enough of, and not too much.
        sweat_sodium: The sodium that the sweat of the day takes. It adds to
            the need of sodium and to its limit.

    Returns:
        The plate, with the water to drink.

    Raises:
        Error: If the goal or a micronutrient is not valid, there is no food,
            a food is there twice or has no group, the sodium is negative or
            not finite, or no mix of the foods meets the needs.
    """
    if not goal.is_valid():
        raise Error("A plate goal must be the fewest grams or the longest life")
    var life = goal == LONGEST_LIFE
    if len(foods) == 0:
        raise Error("A plate needs foods to choose from")
    _require_amount(sweat_sodium)
    var program = LinearProgram()
    var energy = program.add_row(needs.energy.to(KILOJOULE64))
    var glucose = program.add_row(needs.glucose.to(GRAM64))
    var protein = program.add_row(needs.amino_acids.to(GRAM64))
    var iron = program.add_row(needs.iron.to(GRAM64) * 1000)
    var dha = program.add_row(needs.dha.to(GRAM64) * 1000)
    # Each least amount has a spare that takes up the rest.
    for row in [glucose, protein, dha]:  # pragma: no branch
        program.add_term(
            row, program.add_variable(0, inf[DType.float64](), 0), -1
        )
    var room = IRON_LIMIT - needs.iron.to(GRAM64) * 1000
    if room < 0:
        raise Error("The need of iron is above its limit")
    program.add_term(iron, program.add_variable(0, room, 0), -1)
    var small = List[Int]()
    for one in micronutrients:
        var need = requirement(one)
        var least = need.least
        if one == SODIUM_SALT:
            least += sweat_sodium.to(GRAM64) * 1000
        var row = program.add_row(least)
        var spare = program.add_variable(0, need.most - need.least, 0)
        program.add_term(row, spare, -1)
        small.append(row)
    var best = optimal_diet()
    var seen = List[FoodGroup]()
    var rows = List[Int]()
    var first = len(program.cost)
    for i in range(len(foods)):  # pragma: no branch
        var food = foods[i]
        var group = food_group(food)
        for j in range(i):
            if foods[j] == food:
                raise Error("Each food can be there once")
        var at = -1
        for j in range(len(seen)):
            if seen[j] == group:
                at = j
        if at < 0:
            # The group misses its target by `less`, or passes it by `more`.
            var target = best.intake(group).to(GRAM64) / 100
            seen.append(group)
            rows.append(program.add_row(target))
            at = len(rows) - 1
        var one = PlateTotals()
        one.add(food, 1)
        var column = program.add_variable(
            0, inf[DType.float64](), 0.0 if life else 1.0
        )
        program.add_term(energy, column, one.energy)
        program.add_term(glucose, column, one.glucose)
        program.add_term(protein, column, one.protein)
        program.add_term(iron, column, one.iron)
        program.add_term(dha, column, one.dha)
        program.add_term(rows[at], column, 1)
        for j in range(len(small)):
            program.add_term(
                small[j], column, food_content(food, micronutrients[j])
            )
    var last = len(program.cost)
    # The largest change of a group counts as much as all of them together.
    # So a day with more energy brings more of each food, and not a heap of
    # one.
    var worst = program.add_variable(
        0, inf[DType.float64](), Float64(len(seen)) if life else 0.0
    )
    for i in range(len(seen)):  # pragma: no branch
        var target = best.intake(seen[i]).to(GRAM64) / 100
        # A group that the diet leaves out costs a lot, and has no share.
        var share = 1 / target if target > 0 else 100.0
        var cost = share if life else 0.0
        var less = program.add_variable(0, inf[DType.float64](), cost)
        var more = program.add_variable(0, inf[DType.float64](), cost)
        program.add_term(rows[i], less, 1)
        program.add_term(rows[i], more, -1)
        if target > 0:
            var largest = program.add_row(0)
            program.add_term(largest, less, share)
            program.add_term(largest, more, share)
            program.add_term(largest, worst, -1)
            program.add_term(
                largest, program.add_variable(0, inf[DType.float64](), 0), 1
            )
    var answer = solve_linear_program(program)
    if answer.status != LP_OPTIMAL:
        raise Error("No mix of these foods meets the needs")
    var masses = List[Mass64]()
    for i in range(first, last):  # pragma: no branch
        masses.append(Mass64(max(answer.values[i], 0.0) * 100, GRAM64))
    var plate = Plate(foods.copy(), masses^)
    var water = plate.brings().water.value
    plate.drink = Mass64(max(needs.water.value - water, 0.0))
    return plate^


def plate_of_diet(
    diet: Diet, foods: List[Food], energy: Energy64
) raises -> Plate:
    """Return a diet as foods, with all of them scaled to one energy.

    Args:
        diet: The intake of each food group.
        foods: The foods. Those of one group share its intake in equal parts.
            A group with no food is left out.
        energy: The energy of the plate.

    Returns:
        The plate, with nothing to drink.

    Raises:
        Error: If a food is not valid or is tap water, or the foods give no
            energy.
    """
    var masses = List[Mass64]()
    for food in foods:
        var group = food_group(food)
        var sharers = 0
        for peer in foods:  # pragma: no branch
            if food_group(peer) == group:
                sharers += 1
        masses.append(Mass64(diet.intake(group).value / Float64(sharers)))
    var plate = Plate(foods.copy(), masses^)
    var given = plate.brings().energy.value
    if not given > 0:
        raise Error("The foods of this diet give no energy")
    var scale = energy.value / given
    for i in range(len(plate.masses)):  # pragma: no branch
        plate.masses[i] = Mass64(plate.masses[i].value * scale)
    return plate^
