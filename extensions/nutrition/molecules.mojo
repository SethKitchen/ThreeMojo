# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""The molecules that one cell holds, and how long the body lasts on them.

`holds` gives the mass of each of 40 molecules in one cell of a kind. `stock`
gives the mass in all those cells. `body_requirement` gives what food must
bring in a day, and `days_of_stock` divides the two. `oxygen_use` and
`atp_turnover` give the two flows that keep a cell alive.

A cell keeps most of these molecules and uses them again. So the mass that it
holds is not a mass that it eats in a day. No study gives the daily use of a
vitamin by one cell.

Few human tissues have a table of all these molecules. So the muscle is that
of cattle, the fat too, and the brain and the liver are those of pigs, from the
USDA SR Legacy database of 2018. The livers of cattle hold far more copper
than those of people. The muscles of pigs hold far more thiamin. The amino
acids of a red cell are those of the sequence of human hemoglobin, and its
zinc was measured in people. A molecule with no number gives `None`.
"""

from extensions.humanoid.sex import MALE
from extensions.nutrition.digestion import glucose_for
from extensions.nutrition.foods import GRAM64
from extensions.nutrition.needs import (
    AMINO_ACIDS,
    CELL_TYPES,
    CellType,
    DHA,
    GLUCOSE,
    IRON,
    RED_CELL,
    WATER,
    cell_need,
    cell_tissue,
    daily_intake,
)
from extensions.nutrition.requirements import (
    AROMATIC_AMINOS,
    CALCIUM,
    CHOLINE,
    COPPER,
    FOLATE,
    HISTIDINE,
    ISOLEUCINE,
    LEUCINE,
    LYSINE,
    MAGNESIUM,
    MANGANESE,
    Micronutrient,
    NIACIN,
    PANTOTHENATE,
    PHOSPHORUS,
    POTASSIUM,
    RIBOFLAVIN,
    SELENIUM,
    SODIUM_SALT,
    SULFUR_AMINOS,
    THIAMIN,
    THREONINE,
    TRYPTOPHAN,
    VALINE,
    VITAMIN_A,
    VITAMIN_B12,
    VITAMIN_B6,
    VITAMIN_C,
    VITAMIN_D3,
    VITAMIN_E,
    VITAMIN_K,
    ZINC,
    requirement,
)
from units.si import DAY64, Duration64, Mass64

comptime MOLECULES = 40
"""The number of molecules."""
comptime ATP_FOR_GLUCOSE = 29.85
"""The ATP from a glucose that burns completely, by Rich (2003)."""
comptime ATP_WITHOUT_OXYGEN = 2.0
"""The ATP from a glucose that becomes lactic acid."""
comptime GLUCOSE_MOLE = 180.156
"""The grams of a mole of glucose."""
comptime ATP_MOLE = 507.18
"""The grams of a mole of ATP."""
comptime OXYGEN_MOLE = 31.998
"""The grams of a mole of oxygen gas."""


@fieldwise_init
struct Molecule(Equatable, ImplicitlyCopyable, Writable):
    """One molecule, or one element, that a cell holds."""

    var value: Int
    """The number of the molecule, from 0 to 39."""

    def is_valid(self) -> Bool:
        """Return True if this names a molecule.

        Returns:
            Whether the value is from 0 to 39.
        """
        return 0 <= self.value < MOLECULES


comptime WATER_HELD = Molecule(0)
comptime PROTEIN_HELD = Molecule(1)
comptime FAT_HELD = Molecule(2)
comptime TRYPTOPHAN_HELD = Molecule(3)
comptime THREONINE_HELD = Molecule(4)
comptime ISOLEUCINE_HELD = Molecule(5)
comptime LEUCINE_HELD = Molecule(6)
comptime LYSINE_HELD = Molecule(7)
comptime SULFUR_AMINOS_HELD = Molecule(8)
comptime AROMATIC_AMINOS_HELD = Molecule(9)
comptime VALINE_HELD = Molecule(10)
comptime HISTIDINE_HELD = Molecule(11)
comptime LINOLEIC_HELD = Molecule(12)
comptime LINOLENIC_HELD = Molecule(13)
comptime ARACHIDONIC_HELD = Molecule(14)
comptime DHA_HELD = Molecule(15)
comptime CHOLESTEROL_HELD = Molecule(16)
comptime POTASSIUM_HELD = Molecule(17)
comptime PHOSPHORUS_HELD = Molecule(18)
comptime SODIUM_HELD = Molecule(19)
comptime MAGNESIUM_HELD = Molecule(20)
comptime CALCIUM_HELD = Molecule(21)
comptime ZINC_HELD = Molecule(22)
comptime IRON_HELD = Molecule(23)
comptime COPPER_HELD = Molecule(24)
comptime SELENIUM_HELD = Molecule(25)
comptime MANGANESE_HELD = Molecule(26)
comptime VITAMIN_C_HELD = Molecule(27)
comptime CHOLINE_HELD = Molecule(28)
comptime NIACIN_HELD = Molecule(29)
comptime VITAMIN_B6_HELD = Molecule(30)
comptime PANTOTHENATE_HELD = Molecule(31)
comptime RIBOFLAVIN_HELD = Molecule(32)
comptime THIAMIN_HELD = Molecule(33)
comptime VITAMIN_E_HELD = Molecule(34)
comptime FOLATE_HELD = Molecule(35)
comptime VITAMIN_A_HELD = Molecule(36)
comptime VITAMIN_B12_HELD = Molecule(37)
comptime VITAMIN_D_HELD = Molecule(38)
comptime VITAMIN_K_HELD = Molecule(39)


def require_molecule(molecule: Molecule) raises:
    """Refuse a value that is not a molecule.

    Args:
        molecule: The molecule.

    Raises:
        Error: If the molecule is not valid.
    """
    if not molecule.is_valid():
        raise Error("A molecule must be one of the 40 molecules")


def molecule_name(molecule: Molecule) raises -> String:
    """Return the name of a molecule.

    Args:
        molecule: The molecule.

    Returns:
        The name.

    Raises:
        Error: If the molecule is not valid.
    """
    require_molecule(molecule)
    var names: List[String] = [
        "water",
        "protein",
        "fat",
        "tryptophan",
        "threonine",
        "isoleucine",
        "leucine",
        "lysine",
        "methionine, cysteine",
        "phenylalanine, tyrosine",
        "valine",
        "histidine",
        "linoleic acid (omega-6)",
        "linolenic acid (omega-3)",
        "arachidonic acid",
        "DHA (omega-3)",
        "cholesterol",
        "potassium",
        "phosphorus",
        "sodium",
        "magnesium",
        "calcium",
        "zinc",
        "iron",
        "copper",
        "selenium",
        "manganese",
        "vitamin C",
        "choline",
        "niacin (B3)",
        "vitamin B6",
        "pantothenate (B5)",
        "riboflavin (B2)",
        "thiamin (B1)",
        "vitamin E",
        "folate",
        "vitamin A",
        "vitamin B12",
        "vitamin D",
        "vitamin K",
    ]
    return names[molecule.value]


def molecule_job(molecule: Molecule) raises -> String:
    """Return what a molecule does in a cell.

    Args:
        molecule: The molecule.

    Returns:
        A short phrase.

    Raises:
        Error: If the molecule is not valid.
    """
    require_molecule(molecule)
    var jobs: List[String] = [
        "dissolves and carries everything else",
        "does the work of the cell",
        "builds membranes, and stores fuel",
        "becomes serotonin and NAD",
        "builds the mucus of the gut",
        "builds protein, and burns in muscle",
        "tells muscle to build protein",
        "ties collagen, and becomes carnitine",
        "start proteins, and make glutathione",
        "become dopamine and adrenaline",
        "builds protein, and burns in muscle",
        "holds the iron of hemoglobin",
        "bends membranes, and seals the skin",
        "becomes a little EPA and DHA",
        "becomes the signals of inflammation",
        "keeps synapse membranes fluid",
        "firms membranes, becomes hormones",
        "sets the voltage of the cell",
        "builds ATP, DNA and membranes",
        "rushes in to fire a nerve or a muscle",
        "holds ATP so that enzymes can use it",
        "tells muscle to pull",
        "holds enzymes in shape",
        "carries oxygen and electrons",
        "passes electrons to oxygen",
        "works in enzymes against peroxide",
        "disarms radicals in mitochondria",
        "helps make noradrenaline",
        "builds membranes and a nerve signal",
        "becomes NAD, moves electrons",
        "moves nitrogen between amino acids",
        "becomes coenzyme A, moves fuel",
        "becomes FAD, moves electrons",
        "lets pyruvate from glucose burn",
        "guards membrane fats from oxygen",
        "carries the carbon that builds DNA",
        "switches genes on; liver stores it",
        "keeps folate at work",
        "becomes a hormone; fat stores it",
        "lets proteins bind calcium",
    ]
    return jobs[molecule.value]


def holds(cell: CellType, molecule: Molecule) raises -> Optional[Mass64]:
    """Return the mass of a molecule in one cell.

    The number is the content of the tissue, divided by its cells. For the
    neuron, the tissue is the whole brain, with its support cells.

    Args:
        cell: The kind of cell.
        molecule: The molecule.

    Returns:
        The mass, or `None` if there is no number for this pair.

    Raises:
        Error: If the kind or the molecule is not valid.
    """
    var tissue = cell_tissue(cell)
    require_molecule(molecule)
    # Milligrams in 100 g of tissue, one row for each molecule. The columns
    # are the kinds of cell, and -1 is no number.
    var table: Array[Float64, MOLECULES * CELL_TYPES] = [
        72960,
        78360,
        65000,
        71060,
        20210,
        23590,
        10280,
        30303,
        21390,
        8210,
        2940,
        9210,
        -1,
        3650,
        70890,
        289,
        132,
        575.7,
        301,
        54,
        1212,
        480,
        1791,
        910,
        328,
        1203,
        475,
        0,
        1085,
        374,
        2219,
        896,
        4437,
        1906,
        653,
        2480,
        808,
        3022,
        1649,
        694,
        944,
        204,
        762.1,
        934,
        320,
        1991,
        954,
        3350,
        1776,
        586,
        1271,
        586,
        3412,
        1321,
        407,
        957,
        276,
        2770,
        582,
        262,
        157,
        90,
        -1,
        350,
        1490,
        4,
        120,
        -1,
        30,
        1070,
        35,
        470,
        -1,
        440,
        0,
        1,
        450,
        -1,
        20,
        0,
        62,
        2195,
        -1,
        301,
        99,
        313,
        258,
        -1,
        273,
        96,
        220,
        282,
        -1,
        288,
        61,
        54,
        120,
        -1,
        87,
        26,
        12,
        14,
        -1,
        18,
        5,
        13,
        10,
        -1,
        9,
        26,
        3.7,
        1.27,
        1.664,
        5.76,
        0.82,
        2.34,
        1.6,
        104.9,
        23.3,
        0.72,
        0.048,
        0.24,
        -1,
        0.677,
        0.028,
        0.0222,
        0.0159,
        -1,
        0.0527,
        0.0066,
        0.004,
        0.094,
        -1,
        0.344,
        0,
        0,
        13.5,
        -1,
        25.3,
        0,
        64.8,
        -1,
        -1,
        -1,
        -1,
        6.462,
        4.275,
        -1,
        15.3,
        1.437,
        0.635,
        0.19,
        -1,
        0.69,
        0.108,
        0.358,
        2.8,
        -1,
        6.65,
        0.163,
        0.236,
        0.275,
        -1,
        3.005,
        0.037,
        0.064,
        0.155,
        -1,
        0.283,
        0.03,
        0.23,
        -1,
        -1,
        -1,
        0,
        0.004,
        0.006,
        -1,
        0.212,
        0,
        0.002,
        0,
        -1,
        6.502,
        0,
        0.00164,
        0.00219,
        -1,
        0.026,
        0.00073,
        0,
        -1,
        -1,
        -1,
        0.0003,
        0.0015,
        -1,
        -1,
        -1,
        0.0034,
    ]
    var content = table[molecule.value * CELL_TYPES + cell.value]
    if content < 0:
        return None
    return Mass64(tissue.tissue.value * content / 1e5 / tissue.count)


def stock(cell: CellType, molecule: Molecule) raises -> Optional[Mass64]:
    """Return the mass of a molecule in all the cells of a kind.

    Args:
        cell: The kind of cell.
        molecule: The molecule.

    Returns:
        The mass, or `None` if there is no number for this pair.

    Raises:
        Error: If the kind or the molecule is not valid.
    """
    var one = holds(cell, molecule)
    if not one:
        return None
    return Mass64(one.value().value * cell_tissue(cell).count)


def body_requirement(molecule: Molecule) raises -> Optional[Mass64]:
    """Return what a man from 19 to 50 must eat of a molecule in a day.

    Args:
        molecule: The molecule.

    Returns:
        The mass, or `None` when the body makes the molecule: fat,
        arachidonic acid and cholesterol.

    Raises:
        Error: If the molecule is not valid.
    """
    require_molecule(molecule)
    if molecule == WATER_HELD:
        return daily_intake(WATER, MALE)
    if molecule == PROTEIN_HELD:
        return daily_intake(AMINO_ACIDS, MALE)
    if molecule == DHA_HELD:
        return daily_intake(DHA, MALE)
    if molecule == IRON_HELD:
        return daily_intake(IRON, MALE)
    if molecule == LINOLEIC_HELD:
        return Mass64(17, GRAM64)
    if molecule == LINOLENIC_HELD:
        return Mass64(1.6, GRAM64)
    # The number of the micronutrient, or -1 when the body makes it.
    var numbers: List[Int] = [
        -1,
        -1,
        -1,
        TRYPTOPHAN.value,
        THREONINE.value,
        ISOLEUCINE.value,
        LEUCINE.value,
        LYSINE.value,
        SULFUR_AMINOS.value,
        AROMATIC_AMINOS.value,
        VALINE.value,
        HISTIDINE.value,
        -1,
        -1,
        -1,
        -1,
        -1,
        POTASSIUM.value,
        PHOSPHORUS.value,
        SODIUM_SALT.value,
        MAGNESIUM.value,
        CALCIUM.value,
        ZINC.value,
        -1,
        COPPER.value,
        SELENIUM.value,
        MANGANESE.value,
        VITAMIN_C.value,
        CHOLINE.value,
        NIACIN.value,
        VITAMIN_B6.value,
        PANTOTHENATE.value,
        RIBOFLAVIN.value,
        THIAMIN.value,
        VITAMIN_E.value,
        FOLATE.value,
        VITAMIN_A.value,
        VITAMIN_B12.value,
        VITAMIN_D3.value,
        VITAMIN_K.value,
    ]
    if numbers[molecule.value] < 0:
        return None
    var need = requirement(Micronutrient(numbers[molecule.value]))
    var grams = 1e-3 if need.unit == "mg" else 1e-6
    return Mass64(need.least * grams, GRAM64)


def days_of_stock(
    cell: CellType, molecule: Molecule
) raises -> Optional[Duration64]:
    """Return how many days of food the cells of a kind hold.

    This is the stock divided by the daily requirement. It is a scale, and
    not the time until harm: a body with no food uses less, and it cannot
    empty its cells.

    Args:
        cell: The kind of cell.
        molecule: The molecule.

    Returns:
        The time, or `None` when either number is missing.

    Raises:
        Error: If the kind or the molecule is not valid.
    """
    var held = stock(cell, molecule)
    var need = body_requirement(molecule)
    if not held or not need:
        return None
    return Duration64(held.value().value / need.value().value, DAY64)


def _fuel(cell: CellType) raises -> Float64:
    """Return the moles of glucose that carry the energy of a cell a day."""
    var tissue = cell_tissue(cell)
    if cell == RED_CELL:
        return cell_need(cell, GLUCOSE).amount.to(GRAM64) / GLUCOSE_MOLE
    return glucose_for(tissue.energy).to(GRAM64) / GLUCOSE_MOLE / tissue.count


def oxygen_use(cell: CellType) raises -> Mass64:
    """Return the oxygen that one cell uses in a day of rest.

    The energy of the tissue counts as glucose, with six molecules of oxygen
    for each. A red cell has no mitochondria, so it uses none of the oxygen
    that it carries.

    Args:
        cell: The kind of cell.

    Returns:
        The mass in a day.

    Raises:
        Error: If the kind is not valid.
    """
    var moles = 0.0 if cell == RED_CELL else 6 * _fuel(cell)
    return Mass64(moles * OXYGEN_MOLE, GRAM64)


def atp_turnover(cell: CellType) raises -> Mass64:
    """Return the ATP that one cell makes and spends in a day of rest.

    The cell holds very little ATP, and it makes the same molecules again.

    Args:
        cell: The kind of cell.

    Returns:
        The mass in a day.

    Raises:
        Error: If the kind is not valid.
    """
    var each = ATP_WITHOUT_OXYGEN if cell == RED_CELL else ATP_FOR_GLUCOSE
    return Mass64(each * _fuel(cell) * ATP_MOLE, GRAM64)
