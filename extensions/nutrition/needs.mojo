# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""What one cell needs in a day, and what the body must eat for all of them.

`cell_nutrients` names the molecules that a kind of cell needs, and
`cell_need` gives the mass of each in a day. `body_need` multiplies it by the
number of those cells. `exercise_need` adds what a hard day costs. `day_needs`
gives what food must bring for the whole body. `plate.plan_plate` finds the
foods for it.

A nutrient is here only when a source gives its amount for the cell. Few of
these numbers were measured on one cell. Each `Need` carries an `Evidence`:
measured or derived. A derived number divides a measured total of a tissue by
its cells.

A cell uses much more protein and iron than food brings, because the body
takes old proteins and old red cells apart and uses the parts again.

The body is the reference man of 70 kg, of the ICRP. The cell counts are
those of Hatton and others (2023), Azevedo and others (2009) and Sender and
others (2016). The rates of energy are those of Elia (1992). The intakes are the Dietary Reference Intakes of the National
Academies for adults from 19 to 50.

`molecules` gives the other molecules that each cell holds.
"""

from extensions.humanoid.sex import MALE, Sex
from extensions.nutrition.digestion import (
    KILOJOULE_PER_KILOCALORIE,
    glucose_for,
)
from extensions.nutrition.foods import GRAM64, KILOJOULE64
from units.si import (
    DAY64,
    Duration64,
    Energy64,
    Mass64,
)

comptime CELL_TYPES = 5
"""The number of kinds of cell."""
comptime NUTRIENTS = 5
"""The number of nutrients."""
comptime EVIDENCE_KINDS = 2
"""The number of kinds of evidence."""

comptime BODY_MASS = 70.0
"""The mass of the reference man, in kilograms."""
comptime HEMOGLOBIN = 30e-12
"""The hemoglobin of one red cell, in grams."""
comptime BODY_WATER = 42.0
"""The water of the reference man, in kilograms."""
comptime SWEAT_SODIUM = 0.92
"""The grams of sodium in a kilogram of sweat, at a usual 40 mmol/L."""
comptime REST_OF_BODY = 559.5
"""The kilocalories that the heart, the kidneys and the other tissues use in a
day of rest."""


@fieldwise_init
struct CellType(Equatable, ImplicitlyCopyable, Writable):
    """One kind of cell."""

    var value: Int
    """The number of the kind, from 0 to 4."""

    def is_valid(self) -> Bool:
        """Return True if this names a kind of cell.

        Returns:
            Whether the value is from 0 to 4.
        """
        return 0 <= self.value < CELL_TYPES


comptime MUSCLE_FIBER = CellType(0)
comptime NEURON = CellType(1)
comptime RED_CELL = CellType(2)
comptime LIVER_CELL = CellType(3)
comptime FAT_CELL = CellType(4)


@fieldwise_init
struct Nutrient(Equatable, ImplicitlyCopyable, Writable):
    """One thing that a cell needs."""

    var value: Int
    """The number of the nutrient, from 0 to 4."""

    def is_valid(self) -> Bool:
        """Return True if this names a nutrient.

        Returns:
            Whether the value is from 0 to 4.
        """
        return 0 <= self.value < NUTRIENTS


comptime WATER = Nutrient(0)
comptime GLUCOSE = Nutrient(1)
comptime AMINO_ACIDS = Nutrient(2)
comptime IRON = Nutrient(3)
comptime DHA = Nutrient(4)


@fieldwise_init
struct Evidence(Equatable, ImplicitlyCopyable, Writable):
    """How a number is known."""

    var value: Int
    """The number of the kind, 0 or 1."""

    def is_valid(self) -> Bool:
        """Return True if this names a kind of evidence.

        Returns:
            Whether the value is 0 or 1.
        """
        return 0 <= self.value < EVIDENCE_KINDS


comptime MEASURED = Evidence(0)
"""A study measured the rate of these cells."""
comptime DERIVED = Evidence(1)
"""A measured total of a tissue, divided by its cells."""


def require_cell_type(cell: CellType) raises:
    """Refuse a value that is not a kind of cell.

    Args:
        cell: The kind.

    Raises:
        Error: If the kind is not valid.
    """
    if not cell.is_valid():
        raise Error("A cell type must be one of the 5 types")


def require_nutrient(nutrient: Nutrient) raises:
    """Refuse a value that is not a nutrient.

    Args:
        nutrient: The nutrient.

    Raises:
        Error: If the nutrient is not valid.
    """
    if not nutrient.is_valid():
        raise Error("A nutrient must be one of the 5 nutrients")


def evidence_name(evidence: Evidence) raises -> String:
    """Return the name of a kind of evidence.

    Args:
        evidence: The kind.

    Returns:
        The name in lower case.

    Raises:
        Error: If the kind is not valid.
    """
    if not evidence.is_valid():
        raise Error("Evidence must be measured or derived")
    var names: List[String] = ["measured", "derived"]
    return names[evidence.value]


@fieldwise_init
struct CellTissue(ImplicitlyCopyable):
    """All the cells of one kind in the reference man."""

    var name: String
    """The name of one cell."""
    var count: Float64
    """How many the body has."""
    var tissue: Mass64
    """The mass of their tissue."""
    var water: Float64
    """The share of that mass that is water."""
    var energy: Energy64
    """The energy that the tissue uses in a day of rest."""


def cell_tissue(cell: CellType) raises -> CellTissue:
    """Return the count and the tissue of a kind of cell.

    The muscle fibers have no exact count. Hatton and others put them below
    0.002 percent of 7 trillion cells, so below 140 million, and this is a
    round 100 million. The tissue of the neurons is the whole brain, with its
    support cells.

    Args:
        cell: The kind of cell.

    Returns:
        The tissue.

    Raises:
        Error: If the kind is not valid.
    """
    require_cell_type(cell)

    def tissue(
        name: String,
        count: Float64,
        kilograms: Float64,
        water: Float64,
        kilocalories: Float64,
    ) {} -> CellTissue:
        return CellTissue(
            name,
            count,
            Mass64(kilograms),
            water,
            Energy64(
                kilograms * kilocalories * KILOJOULE_PER_KILOCALORIE,
                KILOJOULE64,
            ),
        )

    if cell == MUSCLE_FIBER:
        return tissue("muscle fiber", 1e8, 28, 0.76, 13)
    if cell == NEURON:
        return tissue("neuron", 86.1e9, 1.4, 0.78, 240)
    if cell == RED_CELL:
        # 90 fL for each cell, at 1.1 kg for each liter. The rate of energy
        # is that of two ATP for each glucose, and it is not in Elia's list.
        return tissue("red blood cell", 25e12, 2.475, 0.65, 0)
    if cell == FAT_CELL:
        # The count is the mean of Spalding and others (2008).
        return tissue("fat cell", 5.23e10, 15, 0.20, 4.5)
    # 139 million cells for each gram of liver.
    return tissue("liver cell", 139e6 * 1800, 1.8, 0.71, 200)


@fieldwise_init
struct Need(ImplicitlyCopyable):
    """What one cell needs of one nutrient in a day."""

    var amount: Mass64
    """The mass in a day."""
    var evidence: Evidence
    """How the number is known."""
    var reaction: String
    """The reaction. The sign `=` is an arrow."""
    var use: String
    """What the cell gets from it."""


def cell_nutrients(cell: CellType) raises -> List[Nutrient]:
    """Return the molecules that a kind of cell needs, and has a number for.

    Args:
        cell: The kind of cell.

    Returns:
        The nutrients that `cell_need` answers for.

    Raises:
        Error: If the kind is not valid.
    """
    require_cell_type(cell)
    if cell == NEURON:
        return [WATER, GLUCOSE, DHA]
    if cell == RED_CELL:
        return [WATER, GLUCOSE, AMINO_ACIDS, IRON]
    if cell == FAT_CELL:
        return [WATER, GLUCOSE]
    return [WATER, GLUCOSE, AMINO_ACIDS]


def _water_share(tissue: CellTissue) -> Float64:
    """Return the share of the water of the body that one cell holds."""
    return tissue.tissue.value * tissue.water / BODY_WATER / tissue.count


def cell_need(cell: CellType, nutrient: Nutrient) raises -> Need:
    """Return what one cell needs in a day of rest.

    - Water is the share of the daily intake that renews the water of the
      cell. The body mixes its water, so each cell renews it at one rate.
    - Glucose is the fuel. A neuron and a red cell burn glucose. A muscle
      fiber, a liver cell and a fat cell also burn fat, and their number is the glucose
      with the same energy.
    - Amino acids build the protein that the cell makes in a day: the fifth
      of a muscle that is protein, at 0.05 percent in an hour; the albumin of
      the liver, 10.5 g a day; and the 30 pg of hemoglobin of a red cell,
      over its life of 120 days.
    - Iron is the iron of that hemoglobin.
    - DHA is what the brain takes from the blood, 3.8 mg a day.

    Args:
        cell: The kind of cell.
        nutrient: The nutrient.

    Returns:
        The amount, its evidence and its use.

    Raises:
        Error: If the kind or the nutrient is not valid, or the nutrient is
            not in `cell_nutrients` of the kind.
    """
    require_nutrient(nutrient)
    if nutrient not in cell_nutrients(cell):
        raise Error("There is no need of this nutrient for this cell")
    var tissue = cell_tissue(cell)
    if nutrient == WATER:
        var intake = daily_intake(WATER, MALE).value
        return Need(
            Mass64(intake * _water_share(tissue)),
            DERIVED,
            "ATP + H2O = ADP + phosphate",
            "holds and moves everything in the cell",
        )
    if nutrient == GLUCOSE:
        if cell == NEURON:
            # 5.79e-9 micromoles in a minute.
            return Need(
                Mass64(5.79e-9 * 1440 * 180.156e-6, GRAM64),
                MEASURED,
                "C6H12O6 + 6 O2 = 6 CO2 + 6 H2O",
                "energy to send signals",
            )
        if cell == RED_CELL:
            # 0.78 micromoles in an hour for each milliliter of cells.
            return Need(
                Mass64(0.78 * 24 * 90e-12 * 180.156e-6, GRAM64),
                MEASURED,
                "C6H12O6 = 2 C3H6O3",
                "energy with no oxygen, and lactic acid",
            )
        return Need(
            Mass64(glucose_for(tissue.energy).value / tissue.count),
            DERIVED,
            "C6H12O6 + 6 O2 = 6 CO2 + 6 H2O",
            "energy; at rest, most of it from fat",
        )
    if nutrient == AMINO_ACIDS:
        if cell == MUSCLE_FIBER:
            var made = tissue.tissue.value * 0.2 * 0.0005 * 24
            return Need(
                Mass64(made / tissue.count),
                DERIVED,
                "amino acids = actin and myosin + H2O",
                "replaces the threads that pull",
            )
        if cell == RED_CELL:
            return Need(
                Mass64(HEMOGLOBIN / 120, GRAM64),
                DERIVED,
                "amino acids = globin + H2O",
                "builds hemoglobin for a new cell",
            )
        return Need(
            Mass64(10.5 / tissue.count, GRAM64),
            DERIVED,
            "amino acids = albumin + H2O",
            "makes the main protein of the blood",
        )
    if nutrient == IRON:
        # Hemoglobin has 4 atoms of iron in 64500 g/mol.
        return Need(
            Mass64(HEMOGLOBIN * 4 * 55.845 / 64500 / 120, GRAM64),
            DERIVED,
            "hemoglobin + 4 O2 = Hb(O2)4",
            "holds the oxygen that the blood carries",
        )
    return Need(
        Mass64(3.8e-3 / tissue.count, GRAM64),
        MEASURED,
        "DHA + lysolipid = membrane lipid",
        "keeps the membranes of the synapses",
    )


def body_need(cell: CellType, nutrient: Nutrient) raises -> Mass64:
    """Return what all the cells of a kind need in a day of rest.

    Args:
        cell: The kind of cell.
        nutrient: The nutrient.

    Returns:
        The need of one cell, times the number of cells.

    Raises:
        Error: If the kind or the nutrient is not valid, or the nutrient is
            not in `cell_nutrients` of the kind.
    """
    var one = cell_need(cell, nutrient).amount
    return Mass64(one.value * cell_tissue(cell).count)


struct Exercise(ImplicitlyCopyable):
    """The exercise of one day."""

    var intensity: Float64
    """The rate of energy, as a multiple of the rate at rest (MET)."""
    var time: Duration64
    """How long it lasts."""
    var sweat: Mass64
    """The sweat that it costs."""

    def __init__(
        out self, intensity: Float64, time: Duration64, sweat: Mass64
    ) raises:
        """Describe the exercise of one day.

        Args:
            intensity: The rate of energy, as a multiple of rest. A run at
                5 miles in an hour is 8.3.
            time: How long it lasts, up to one day.
            sweat: The sweat that it costs. Usual rates are 0.5 to 2 kg in an
                hour.

        Raises:
            Error: If the intensity is not from 1 to 25, the time is not from
                0 to one day, or the sweat is not from 0 to 20 kg.
        """
        if not (1 <= intensity <= 25):
            raise Error("The intensity must be from 1 to 25 METs")
        if not (0 <= time.value <= Duration64(1, DAY64).value):
            raise Error("The time must be from 0 to one day")
        if not (0 <= sweat.value <= 20):
            raise Error("The sweat must be from 0 to 20 kg")
        self.intensity = intensity
        self.time = time
        self.sweat = sweat

    def energy(self) -> Energy64:
        """Return the energy above rest of the reference man.

        One MET is one kilocalorie in an hour for each kilogram.

        Returns:
            The energy.
        """
        var kilocalories = (
            (self.intensity - 1) * BODY_MASS * self.time.value / 3600
        )
        return Energy64(kilocalories * KILOJOULE_PER_KILOCALORIE, KILOJOULE64)


def exercise_need(
    cell: CellType, nutrient: Nutrient, exercise: Exercise
) raises -> Mass64:
    """Return what the exercise of a day adds to the need of one cell.

    The muscle fibers get all the energy. Each cell gets its share of the
    water that replaces the sweat. The model adds nothing else.

    Args:
        cell: The kind of cell.
        nutrient: The nutrient.
        exercise: The exercise.

    Returns:
        The mass above the need at rest.

    Raises:
        Error: If the kind or the nutrient is not valid.
    """
    require_nutrient(nutrient)
    var tissue = cell_tissue(cell)
    if nutrient == WATER:
        return Mass64(exercise.sweat.value * _water_share(tissue))
    if nutrient == GLUCOSE and cell == MUSCLE_FIBER:
        return Mass64(glucose_for(exercise.energy()).value / tissue.count)
    return Mass64(0)


def daily_intake(nutrient: Nutrient, sex: Sex) raises -> Mass64:
    """Return what an adult from 19 to 50 must eat or drink in a day.

    Water includes the water in food, which is about a fifth. Glucose is the
    allowance of carbohydrate, which the need of the brain sets. Amino acids
    are the allowance of protein. DHA is the adequate intake of EPA and DHA
    together of the European Food Safety Authority.

    Args:
        nutrient: The nutrient.
        sex: The sex.

    Returns:
        The mass in a day.

    Raises:
        Error: If the nutrient or the sex is not valid.
    """
    require_nutrient(nutrient)
    if not sex.is_valid():
        raise Error("The sex is not valid")
    var men = sex == MALE
    if nutrient == WATER:
        return Mass64(3.7 if men else 2.7)
    if nutrient == GLUCOSE:
        return Mass64(130, GRAM64)
    if nutrient == AMINO_ACIDS:
        return Mass64(56.0 if men else 46.0, GRAM64)
    if nutrient == IRON:
        return Mass64(8e-3 if men else 18e-3, GRAM64)
    return Mass64(0.25, GRAM64)


@fieldwise_init
struct DayNeeds(ImplicitlyCopyable):
    """What food and drink must bring in one day."""

    var energy: Energy64
    """The fuel of all the cells, from starch, sugar, fat and protein."""
    var glucose: Mass64
    """The least carbohydrate, which feeds the brain and the red cells."""
    var water: Mass64
    """The water, with the water in food."""
    var amino_acids: Mass64
    """The least protein."""
    var iron: Mass64
    """The least iron."""
    var dha: Mass64
    """The least omega-3 fat."""


def day_needs(exercise: Exercise, activity: Float64 = 1.4) raises -> DayNeeds:
    """Return what food must bring for all the cells of the reference man.

    Args:
        exercise: The exercise of the day.
        activity: The energy of a day without exercise, as a multiple of the
            energy at rest. A day of sitting is 1.4.

    Returns:
        The needs of the day.

    Raises:
        Error: If the activity is not from 1 to 2.5.
    """
    if not (1 <= activity <= 2.5):
        raise Error("The activity must be from 1 to 2.5")
    var rest = REST_OF_BODY * KILOJOULE_PER_KILOCALORIE * 1000
    for i in range(CELL_TYPES):  # pragma: no branch
        rest += cell_tissue(CellType(i)).energy.value
    return DayNeeds(
        Energy64(rest * activity + exercise.energy().value),
        daily_intake(GLUCOSE, MALE),
        Mass64(daily_intake(WATER, MALE).value + exercise.sweat.value),
        daily_intake(AMINO_ACIDS, MALE),
        daily_intake(IRON, MALE),
        daily_intake(DHA, MALE),
    )


def shortage(nutrient: Nutrient) raises -> String:
    """Return what too little of a nutrient does.

    Args:
        nutrient: The nutrient.

    Returns:
        A short sentence.

    Raises:
        Error: If the nutrient is not valid.
    """
    require_nutrient(nutrient)
    var effects: List[String] = [
        "The blood loses volume, and the heart and kidneys strain",
        "The brain fails in minutes, unless the liver makes glucose",
        "Muscle shrinks, because the body takes its protein apart",
        "Fewer red cells, so less oxygen: anemia",
        "The brain loses it slowly, by half in about 2.5 years",
    ]
    return effects[nutrient.value]


def excess(nutrient: Nutrient) raises -> String:
    """Return what too much of a nutrient does.

    Args:
        nutrient: The nutrient.

    Returns:
        A short sentence.

    Raises:
        Error: If the nutrient is not valid.
    """
    require_nutrient(nutrient)
    var effects: List[String] = [
        "The sodium of the blood falls, and brain cells swell",
        "The body stores it as glycogen, then as fat",
        "The body burns it, and the kidneys clear more urea",
        "Above 45 mg a day the gut suffers, and stores harm the liver",
        "Pills above 1 g a day raise the risk of an irregular heartbeat",
    ]
    return effects[nutrient.value]
