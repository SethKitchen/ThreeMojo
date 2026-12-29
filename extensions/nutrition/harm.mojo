# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""What too much of a food does to the body, and how much is too much.

`harm_facts` gives the steps from the food to the damage. `harm_risk` gives
the risk of a plate against a plate with none of the food. `passes_limit`
tells when a plate is above the amount that a study found harmful.

For the arteries, `plaque_growth` gives the growth of plaque at a level of LDL
cholesterol. `lifelong_heart_risk` and `treated_heart_risk` give the risk of
heart disease. `open_area` gives how much of an artery stays open around its
plaque. `cholesterol_ldl_step` gives the LDL from the cholesterol in food.

Each harm has a `Proof`. Trials and genes show a cause. Cohorts follow people
who chose their own food, so another habit can explain a part of the effect.
The results are means of groups. They are not medical advice.
"""

from extensions.nutrition.digestion import (
    BEEF,
    COLA,
    FOODS,
    FRANKFURTER,
    Food,
    SPINACH,
    require_known_food,
)
from extensions.nutrition.foods import GRAM64
from extensions.nutrition.plate import Plate
from extensions.nutrition.requirements import SODIUM_SALT

comptime HARMS = 9
"""The number of harms."""
comptime PROOFS = 4
"""The number of kinds of proof."""
comptime MOLE_OF_LDL = 38.67
"""The mg/dL of cholesterol in 1 mmol/L."""
comptime LIFELONG_FACTOR = 0.455
"""The heart disease that is left at 1 mmol/L less LDL from birth, by the
genes of 312321 people (Ference 2012)."""
comptime TREATED_FACTOR = 0.78
"""The major heart events that are left at 1 mmol/L less LDL for five years,
by 26 trials of statins (CTT 2010)."""
comptime HIDDEN_PLAQUE = 0.4
"""The share of plaque up to which an artery grows to stay open (Glagov
1987)."""


@fieldwise_init
struct Harm(Equatable, ImplicitlyCopyable, Writable):
    """One way that too much of a food damages the body."""

    var value: Int
    """The number of the harm, from 0 to 8."""

    def is_valid(self) -> Bool:
        """Return True if this names a harm.

        Returns:
            Whether the value is from 0 to 8.
        """
        return 0 <= self.value < HARMS


comptime ARTERY_PLAQUE = Harm(0)
comptime STROKE = Harm(1)
comptime TYPE_2_DIABETES = Harm(2)
comptime COLON_CANCER = Harm(3)
comptime FATTY_LIVER = Harm(4)
comptime GOUT = Harm(5)
comptime KIDNEY_STONES = Harm(6)
comptime IRREGULAR_HEARTBEAT = Harm(7)
comptime BODY_FAT = Harm(8)


@fieldwise_init
struct Proof(Equatable, ImplicitlyCopyable, Writable):
    """What kind of study shows a harm."""

    var value: Int
    """The number of the kind, from 0 to 3."""

    def is_valid(self) -> Bool:
        """Return True if this names a kind of proof.

        Returns:
            Whether the value is from 0 to 3.
        """
        return 0 <= self.value < PROOFS


comptime GENES_AND_TRIALS = Proof(0)
"""Genes that act from birth, and trials."""
comptime DIET_TRIALS = Proof(1)
"""Trials that changed the food."""
comptime COHORTS = Proof(2)
"""Studies that follow people who chose their food."""
comptime SUPPLEMENT_TRIALS = Proof(3)
"""Trials of a pill, and not of the food."""


def require_harm(harm: Harm) raises:
    """Refuse a value that is not a harm.

    Args:
        harm: The harm.

    Raises:
        Error: If the harm is not valid.
    """
    if not harm.is_valid():
        raise Error("A harm must be one of the 9 harms")


def proof_name(proof: Proof) raises -> String:
    """Return the name of a kind of proof.

    Args:
        proof: The kind.

    Returns:
        The name in lower case.

    Raises:
        Error: If the kind is not valid.
    """
    if not proof.is_valid():
        raise Error("A proof must be one of the 4 kinds")
    var names: List[String] = [
        "genes and drug trials",
        "diet trials",
        "cohort studies",
        "supplement trials",
    ]
    return names[proof.value]


@fieldwise_init
struct HarmFacts(ImplicitlyCopyable):
    """The way from a food to the damage."""

    var name: String
    """The name of the damage."""
    var food: String
    """The foods that cause it."""
    var organ: String
    """The part of the body that suffers."""
    var first: String
    """What the food does in the body."""
    var then: String
    """What that does to the organ."""
    var reaction: String
    """A reaction on the way. The sign `=` is an arrow."""
    var finding: String
    """What the studies measured."""
    var proof: Proof
    """The kind of the studies."""


def harm_facts(harm: Harm) raises -> HarmFacts:
    """Return the way from a food to the damage.

    Args:
        harm: The harm.

    Returns:
        The facts.

    Raises:
        Error: If the harm is not valid.
    """
    require_harm(harm)
    if harm == ARTERY_PLAQUE:
        return HarmFacts(
            "plaque in the arteries",
            "saturated fat; cholesterol in food, less",
            "arteries of the heart and brain",
            "The liver makes fewer LDL receptors, so LDL stays in the blood.",
            (
                "LDL sticks in the wall of the artery and oxidizes. White cells"
                " eat it, fill with fat and die. The rest is plaque."
            ),
            "LDL + O2 = oxidized LDL",
            "1 mmol/L more LDL for life: 2.2 times the heart disease",
            GENES_AND_TRIALS,
        )
    if harm == STROKE:
        return HarmFacts(
            "high pressure and stroke",
            "salt",
            "arteries of the brain, kidneys",
            "Sodium holds water in the blood, so the pressure rises.",
            "Small arteries stiffen, then clog or burst.",
            "NaCl = Na + Cl, in water",
            "5 g more salt a day: 23% more strokes",
            COHORTS,
        )
    if harm == TYPE_2_DIABETES:
        return HarmFacts(
            "type 2 diabetes",
            "sweet drinks, processed meat, red meat",
            "pancreas, then every small vessel",
            "Fat fills the liver and the muscles, and insulin stops working.",
            (
                "Glucose stays in the blood and sticks to proteins. Plaque also"
                " grows about twice as fast."
            ),
            "protein + glucose = sugared protein",
            (
                "a day: 250 mL sweet drink +21%, 50 g processed +37%, 100 g red"
                " +17%"
            ),
            COHORTS,
        )
    if harm == COLON_CANCER:
        return HarmFacts(
            "cancer of the colon",
            "processed meat, red meat",
            "cells that line the colon",
            "Nitrite and heme make N-nitroso compounds in the gut.",
            "They bind to DNA, and a cell can start to divide with no stop.",
            "HNO2 + R2NH = R2NNO + H2O",
            "a day: 50 g processed +17%, 100 g red +12%",
            COHORTS,
        )
    if harm == FATTY_LIVER:
        return HarmFacts(
            "fat in the liver",
            "sweet drinks",
            "liver",
            "The liver takes most of the fructose, and turns the spare to fat.",
            "The fat stays there, or leaves as triglycerides in the blood.",
            "8 acetyl-CoA = palmitate",
            "16 days of sugar drinks, a quarter of the energy: more liver fat",
            DIET_TRIALS,
        )
    if harm == GOUT:
        return HarmFacts(
            "gout",
            "meat, some fish and shellfish",
            "joints, often of the big toe",
            "Purines from the food become uric acid.",
            "Above about 7 mg/dL it forms sharp crystals in cool joints.",
            "xanthine + H2O + O2 = uric acid + H2O2",
            "men who eat most against least: meat +41%, seafood +51%",
            COHORTS,
        )
    if harm == KIDNEY_STONES:
        return HarmFacts(
            "kidney stones",
            "spinach, because of its oxalate",
            "kidneys",
            "Oxalate from the leaf goes to the urine.",
            "It meets calcium there and forms a stone.",
            "Ca + C2O4 = CaC2O4",
            (
                "8 or more servings a month: men +30%, older women +34%,"
                " younger women none"
            ),
            COHORTS,
        )
    if harm == IRREGULAR_HEARTBEAT:
        return HarmFacts(
            "irregular heartbeat",
            "fish oil; perhaps very much oily fish",
            "upper chambers of the heart",
            "Omega-3 fat enters the membranes of the heart.",
            "It can change the channels that time the beat. The way is unsure.",
            "omega-3 + lysolipid = membrane lipid",
            "pills above 1 g a day: 49% more atrial fibrillation",
            SUPPLEMENT_TRIALS,
        )
    return HarmFacts(
        "too much body fat",
        "any food above the energy that you use",
        "fat cells, joints, liver, vessels",
        "Spare energy becomes fat, and the fat cells swell.",
        "Full cells leak fat to the liver and the muscles.",
        "glycerol + 3 fatty acids = triglyceride + 3 H2O",
        "see the page on body weight",
        DIET_TRIALS,
    )


def _grams_of(plate: Plate, food: Food) -> Float64:
    """Return the grams of one food on a plate."""
    var grams = 0.0
    for i in range(len(plate.foods)):
        if plate.foods[i] == food:
            grams += plate.masses[i].to(GRAM64)
    return grams


def harm_risk(harm: Harm, plate: Plate) raises -> Optional[Float64]:
    """Return the risk on a plate against a plate with none of the food.

    The risk grows by one factor for each portion, as in the studies:

    - Stroke: 1.23 for each 5 g of salt above the 1.5 g of sodium that the
      body needs (Strazzullo 2009).
    - Diabetes: 1.21 for each 250 mL of a sweet drink, 1.37 for each 50 g of
      processed meat, 1.17 for each 100 g of red meat (Schwingshackl 2017).
    - Colon cancer: 1.17 for each 50 g of processed meat, and 1.12 for each
      100 g of red meat (Schwingshackl 2018).

    The model multiplies the factors, as if each food acts alone.

    Args:
        harm: The harm.
        plate: The foods of a day, for years.

    Returns:
        The relative risk, or `None` when no study gives a factor for each
        portion. For plaque, use the LDL and `lifelong_heart_risk`.

    Raises:
        Error: If the harm is not valid.
    """
    require_harm(harm)
    var processed = _grams_of(plate, FRANKFURTER) / 50
    var red = _grams_of(plate, BEEF) / 100
    if harm == STROKE:
        # 5 g of salt hold 1967 mg of sodium.
        var spare = max(plate.content(SODIUM_SALT) - 1500, 0.0)
        return 1.23 ** (spare / 1967)
    if harm == TYPE_2_DIABETES:
        var drinks = _grams_of(plate, COLA) / 250
        return 1.21**drinks * 1.37**processed * 1.17**red
    if harm == COLON_CANCER:
        return 1.17**processed * 1.12**red
    return None


def passes_limit(harm: Harm, plate: Plate) raises -> Bool:
    """Return True when a plate is above an amount that a study found harmful.

    There are two such amounts. For kidney stones, it is eight servings of
    spinach in a month, at 30 g of leaves each. For the heartbeat, it is 1 g
    of omega-3 fat in a day, and the plate counts only its DHA.

    Args:
        harm: The harm.
        plate: The foods of a day.

    Returns:
        Whether the plate passes the amount. It is False for the other harms.

    Raises:
        Error: If the harm is not valid.
    """
    require_harm(harm)
    if harm == KIDNEY_STONES:
        return _grams_of(plate, SPINACH) >= 8 * 30 / 30.4
    if harm == IRREGULAR_HEARTBEAT:
        return plate.brings().dha.to(GRAM64) > 1
    return False


def food_cholesterol(food: Food) raises -> Float64:
    """Return the cholesterol in 100 g of a food.

    Args:
        food: The food.

    Returns:
        The milligrams, by the USDA SR Legacy database.

    Raises:
        Error: If the food is not valid.
    """
    require_known_food(food)
    var table: Array[Float64, FOODS] = [
        0,
        0,
        0,
        0,
        0,
        71,
        0,
        10,
        85,
        372,
        0,
        0,
        0,
        88,
        58,
        0,
    ]
    return table[food.value]


def plate_cholesterol(plate: Plate) raises -> Float64:
    """Return the cholesterol on a plate.

    Args:
        plate: The foods.

    Returns:
        The milligrams.

    Raises:
        Error: Never.
    """
    var total = 0.0
    for i in range(len(plate.foods)):
        var hundreds = plate.masses[i].to(GRAM64) / 100
        total += food_cholesterol(plate.foods[i]) * hundreds
    return total


def cholesterol_ldl_step(before: Plate, after: Plate) raises -> Float64:
    """Return the change of LDL from the cholesterol in the food.

    It is 1.9 mg/dL for each 100 mg, the linear model of Vincent and others
    (2019). Their curved models give more, 4.5 mg/dL for the first 100 mg.
    `DietShift.ldl_step` gives the change from the fats and the fiber.

    Args:
        before: The old plate.
        after: The new plate.

    Returns:
        The change in mg/dL.

    Raises:
        Error: Never.
    """
    return 0.019 * (plate_cholesterol(after) - plate_cholesterol(before))


def _require_ldl(ldl: Float64) raises:
    """Refuse a level of LDL that is not from 20 to 400 mg/dL."""
    if not (20 <= ldl <= 400):
        raise Error("The LDL must be from 20 to 400 mg/dL")


def lifelong_heart_risk(ldl: Float64, reference: Float64) raises -> Float64:
    """Return the risk of heart disease at an LDL for life.

    Args:
        ldl: The LDL cholesterol from birth, in mg/dL.
        reference: The LDL to compare with, in mg/dL.

    Returns:
        The relative risk.

    Raises:
        Error: If a level is not from 20 to 400 mg/dL.
    """
    _require_ldl(ldl)
    _require_ldl(reference)
    return LIFELONG_FACTOR ** ((reference - ldl) / MOLE_OF_LDL)


def treated_heart_risk(ldl: Float64, reference: Float64) raises -> Float64:
    """Return the risk of a major heart event after five years at a new LDL.

    It changes less than the risk over a life, because old plaque stays.

    Args:
        ldl: The new LDL cholesterol, in mg/dL.
        reference: The old LDL, in mg/dL.

    Returns:
        The relative risk.

    Raises:
        Error: If a level is not from 20 to 400 mg/dL.
    """
    _require_ldl(ldl)
    _require_ldl(reference)
    return TREATED_FACTOR ** ((reference - ldl) / MOLE_OF_LDL)


@fieldwise_init
struct PlaqueTrial(ImplicitlyCopyable):
    """One arm of a trial that measured plaque with ultrasound."""

    var name: String
    """The trial and the drug."""
    var ldl: Float64
    """The mean LDL cholesterol during the trial, in mg/dL."""
    var growth: Float64
    """The change of the plaque in a year, in percent of the artery."""


def plaque_trials() -> List[PlaqueTrial]:
    """Return the arms of three trials in people with heart disease.

    Returns:
        The arms of GLAGOV (78 weeks), SATURN (104 weeks) and ASTEROID (24
        months). The first is a mean, and the others are medians.
    """
    return [
        PlaqueTrial("GLAGOV, statin", 93.0, 0.05 / 1.5),
        PlaqueTrial("GLAGOV, statin and evolocumab", 36.6, -0.95 / 1.5),
        PlaqueTrial("SATURN, atorvastatin", 70.2, -0.99 / 2),
        PlaqueTrial("SATURN, rosuvastatin", 62.6, -1.22 / 2),
        PlaqueTrial("ASTEROID, rosuvastatin", 60.8, -0.79 / 2),
    ]


def plaque_growth(ldl: Float64) raises -> Float64:
    """Return how fast plaque grows at a level of LDL, in heart patients.

    It is the line of least squares through `plaque_trials`. All of these
    people took a statin and had heart disease. So the line does not say at
    what LDL plaque starts in a healthy artery. Half of the healthy people of
    45 in another study had plaque, at a normal LDL (Fernández-Friera 2017).

    Args:
        ldl: The LDL cholesterol, from 35 to 120 mg/dL.

    Returns:
        The change in a year, in percent of the artery. Below 0, it shrinks.

    Raises:
        Error: If the level is outside the range of the trials.
    """
    if not (35 <= ldl <= 120):
        raise Error("The trials of plaque have an LDL from 35 to 120 mg/dL")
    var trials = plaque_trials()
    var count = Float64(len(trials))
    var mean_x = 0.0
    var mean_y = 0.0
    for trial in trials:  # pragma: no branch
        mean_x += trial.ldl / count
        mean_y += trial.growth / count
    var top = 0.0
    var bottom = 0.0
    for trial in trials:  # pragma: no branch
        top += (trial.ldl - mean_x) * (trial.growth - mean_y)
        bottom += (trial.ldl - mean_x) ** 2
    return mean_y + top / bottom * (ldl - mean_x)


def open_area(plaque: Float64) raises -> Float64:
    """Return how much of an artery is open, against one with no plaque.

    An artery grows by 0.88 of the area of its plaque (Glagov 1987). So it
    hides the plaque until it fills 40 percent. After that, the model stops
    the growth, and the plaque closes the artery.

    Args:
        plaque: The share of the area inside the wall that is plaque, from 0
            to 1.

    Returns:
        The open area, where 1 is a clean artery.

    Raises:
        Error: If the share is not from 0 to 1.
    """
    if not (0 <= plaque <= 1):
        raise Error("The share of plaque must be from 0 to 1")
    var hidden = min(plaque, HIDDEN_PLAQUE)
    # The area inside the wall is 1 + 0.88 of the area of the plaque.
    var whole = 1 / (1 - 0.88 * hidden)
    return whole * (1 - plaque)
