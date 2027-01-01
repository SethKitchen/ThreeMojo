# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Blood and urine tests: their names, their units and what a value asks for.

- `lab_named` finds a test by a name on a report, such as "LDL-C" or "A1c".
- `lab_value` turns a value into the unit of `lab_facts`. It refuses a value
  that no living person has, because the unit is then wrong.
- `lab_finding` tells if a value is usual, and when to see a physician.
- `ldl_goal` gives the LDL cholesterol to stay below, by the heart risk.

The limits are those of these sources:

- glucose and HbA1c: the American Diabetes Association, as the National
  Institute of Diabetes and Digestive and Kidney Diseases shows them.
- cholesterol and triglycerides: the ACC/AHA guideline of 2026.
- filtration and albumin: the KDIGO guideline of 2024.
- potassium: the bands of the UK Kidney Association and of StatPearls.
- sodium: the bands of StatPearls.

One value is not a diagnosis. Most of these need a second test, and a
laboratory has its own ranges. This is not medical advice.
"""

from extensions.humanoid.sex import MALE, Sex
from extensions.nutrition.blood import (
    CREATININE,
    FERRITIN,
    HBA1C,
    HDL,
    LDL,
    Marker,
    SODIUM,
    TRIGLYCERIDES,
    UREA_NITROGEN,
    URIC_ACID,
    VITAMIN_D,
    marker_facts,
)
from std.math import inf

comptime LAB_TESTS = 15
"""The number of tests."""
comptime LAB_LEVELS = 4
"""The number of levels of a finding."""


@fieldwise_init
struct LabTest(Equatable, ImplicitlyCopyable, Writable):
    """One test of the blood or the urine."""

    var value: Int
    """The number of the test, from 0 to 14."""

    def is_valid(self) -> Bool:
        """Return True if this names a test.

        Returns:
            Whether the value is from 0 to 14.
        """
        return 0 <= self.value < LAB_TESTS


comptime LAB_CHOLESTEROL = LabTest(0)
comptime LAB_LDL = LabTest(1)
comptime LAB_HDL = LabTest(2)
comptime LAB_TRIGLYCERIDES = LabTest(3)
comptime LAB_HBA1C = LabTest(4)
comptime LAB_GLUCOSE = LabTest(5)
"""The glucose of the plasma after a fast of 8 hours."""
comptime LAB_CREATININE = LabTest(6)
comptime LAB_FILTRATION = LabTest(7)
"""The estimated filtration rate of the kidneys, eGFR."""
comptime LAB_ALBUMIN = LabTest(8)
"""The albumin of the urine, for a gram of its creatinine."""
comptime LAB_POTASSIUM = LabTest(9)
comptime LAB_SODIUM = LabTest(10)
comptime LAB_UREA = LabTest(11)
comptime LAB_URATE = LabTest(12)
comptime LAB_FERRITIN = LabTest(13)
comptime LAB_VITAMIN_D = LabTest(14)


@fieldwise_init
struct LabLevel(Comparable, ImplicitlyCopyable, Writable):
    """What a value asks for. A larger value asks for more."""

    var value: Int
    """The number of the level, from 0 to 3."""

    def is_valid(self) -> Bool:
        """Return True if this names a level.

        Returns:
            Whether the value is from 0 to 3.
        """
        return 0 <= self.value < LAB_LEVELS

    def __lt__(self, other: Self) -> Bool:
        """Return True if this level asks for less than another.

        Args:
            other: The other level.

        Returns:
            Whether the value is smaller.
        """
        return self.value < other.value


comptime LAB_USUAL = LabLevel(0)
"""In the usual range."""
comptime LAB_WATCH = LabLevel(1)
"""Outside of the usual range."""
comptime LAB_VISIT = LabLevel(2)
"""At a limit at which a guideline acts: see a physician."""
comptime LAB_URGENT = LabLevel(3)
"""At a level that can harm at once: get care today."""


def lab_level_name(level: LabLevel) raises -> String:
    """Return the name of a level.

    Args:
        level: The level.

    Returns:
        The name in lower case.

    Raises:
        Error: If the level is not valid.
    """
    if not level.is_valid():
        raise Error("A laboratory finding must have one of the 4 levels")
    var names: List[String] = [
        "usual",
        "watch",
        "see a physician",
        "get care today",
    ]
    return names[level.value]


@fieldwise_init
struct LabFacts(ImplicitlyCopyable):
    """The names, the unit and the ranges of a test."""

    var key: String
    """A short name for files, such as `ldl`."""
    var name: String
    """The name on a report."""
    var unit: String
    """The unit of a United States laboratory."""
    var low: Float64
    """The lower end of the usual range, or 0."""
    var high: Float64
    """The upper end of the usual range, or infinity."""
    var least: Float64
    """The smallest value that `lab_value` takes."""
    var most: Float64
    """The largest value that `lab_value` takes."""
    var marker: Optional[Marker]
    """The marker of `extensions.nutrition.blood`, if it is one."""


def _require_test(test: LabTest) raises:
    """Refuse a value that is not a test."""
    if not test.is_valid():
        raise Error("A laboratory test must be one of the 15 tests")


def lab_facts(test: LabTest, sex: Sex) raises -> LabFacts:
    """Return the names, the unit and the ranges of a test.

    Args:
        test: The test.
        sex: The sex, which sets some ranges.

    Returns:
        The facts.

    Raises:
        Error: If the test or the sex is not valid.
    """
    _require_test(test)
    if not sex.is_valid():
        raise Error("The sex is not valid")
    if test == LAB_CHOLESTEROL:
        return LabFacts(
            "cholesterol",
            "total cholesterol",
            "mg/dL",
            0,
            200,
            40,
            1000,
            None,
        )
    if test == LAB_GLUCOSE:
        return LabFacts(
            "glucose", "fasting glucose", "mg/dL", 70, 99, 20, 1500, None
        )
    if test == LAB_FILTRATION:
        return LabFacts(
            "egfr",
            "kidney filtration (eGFR)",
            "mL/min/1.73 m²",
            60,
            inf[DType.float64](),
            2,
            200,
            None,
        )
    if test == LAB_ALBUMIN:
        return LabFacts("acr", "urine albumin", "mg/g", 0, 29.9, 0, 20000, None)
    if test == LAB_POTASSIUM:
        return LabFacts(
            "potassium", "potassium", "mmol/L", 3.5, 5.0, 1, 10, None
        )
    var markers: List[Marker] = [
        LDL,
        LDL,
        HDL,
        TRIGLYCERIDES,
        HBA1C,
        HBA1C,
        CREATININE,
        CREATININE,
        CREATININE,
        SODIUM,
        SODIUM,
        UREA_NITROGEN,
        URIC_ACID,
        FERRITIN,
        VITAMIN_D,
    ]
    var least: List[Float64] = [
        0,
        5,
        5,
        10,
        2,
        0,
        0.1,
        0,
        0,
        0,
        90,
        1,
        0.5,
        1,
        1,
    ]
    var most: List[Float64] = [
        0,
        800,
        200,
        20000,
        20,
        0,
        40,
        0,
        0,
        0,
        190,
        300,
        30,
        100000,
        400,
    ]
    var marker = markers[test.value]
    var facts = marker_facts(marker, sex)
    return LabFacts(
        facts.key,
        facts.name,
        facts.unit,
        facts.low,
        facts.high,
        least[test.value],
        most[test.value],
        marker,
    )


def _plain(text: String) -> String:
    """Return the letters and digits of a text in lower case."""
    var out = String()
    for point in text.lower().codepoints():
        var code = Int(point)
        if code > 127 or 48 <= code <= 57 or 97 <= code <= 122:
            out += String(point)
    return out


def lab_named(text: String) -> Optional[LabTest]:
    """Return the test with a name on a report.

    Args:
        text: The name, in any case. Spaces and marks do not count.

    Returns:
        The test, or nothing for a name that the library does not know.
    """
    var names: List[String] = [
        "cholesterol totalcholesterol cholesteroltotal tc",
        (
            "ldl ldlc ldlcholesterol ldlcholesterolcalc ldlcalculated ldlchol"
            " ldlcalc ldlcholcalcnih"
        ),
        "hdl hdlc hdlcholesterol hdlchol",
        "triglycerides triglyceride tg trig",
        "hba1c a1c hemoglobina1c hba1cpercent glycatedhemoglobin hgba1c",
        "glucose fastingglucose glucosefasting fpg glucoseserum",
        "creatinine creat creatinineserum",
        "egfr gfr filtration estimatedgfr",
        (
            "acr uacr albumincreatinineratio albumincreatratio"
            " microalbumincreatinineratio urinealbumin"
        ),
        "potassium k potassiumserum",
        "sodium na sodiumserum",
        "bun ureanitrogen bloodureanitrogen urea",
        "urate uricacid",
        "ferritin ferritinserum",
        (
            "vitamind 25ohvitamind vitamind25oh vitamind25hydroxy"
            " 25hydroxyvitamind vitd"
        ),
    ]
    var wanted = _plain(text)
    for k in range(LAB_TESTS):  # pragma: no branch
        for name in names[k].split(" "):  # pragma: no branch
            if name == wanted:
                return LabTest(k)
    return None


def lab_value(
    test: LabTest, value: Float64, unit: String = ""
) raises -> Float64:
    """Return a value in the unit of `lab_facts`.

    Args:
        test: The test.
        value: The value on the report.
        unit: The unit on the report. An empty text is the unit of
            `lab_facts`.

    Returns:
        The value in that unit.

    Raises:
        Error: If the test is not valid, the unit is not one that the library
            knows for it, or the value is outside of what a living person can
            have.
    """
    var facts = lab_facts(test, MALE)
    var given = _plain(unit.replace("%", "percent"))
    var out = value
    if given != "" and given != _plain(facts.unit.replace("%", "percent")):
        out = _converted(test, value, given, unit, facts)
    if not facts.least <= out <= facts.most:
        raise Error(
            facts.name,
            " of ",
            value,
            " ",
            unit,
            " is not possible. Check the unit",
        )
    return out


def _converted(
    test: LabTest, value: Float64, given: String, unit: String, facts: LabFacts
) raises -> Float64:
    """Return a value of another unit in the unit of the facts."""
    var millimoles = given == "mmoll"
    var micromoles = given == "umoll" or given == "µmoll" or given == "μmoll"
    if test == LAB_HBA1C and given == "mmolmol":
        # The master equation of the NGSP and the IFCC.
        return 0.09148 * value + 2.152
    if millimoles and test.value <= LAB_HDL.value:
        return value * 38.67
    if millimoles and test == LAB_TRIGLYCERIDES:
        return value * 88.57
    if millimoles and test == LAB_GLUCOSE:
        return value * 18.016
    if millimoles and test == LAB_UREA:
        return value * 2.801
    if micromoles and test == LAB_CREATININE:
        return value / 88.42
    if micromoles and test == LAB_URATE:
        return value / 59.48
    if test == LAB_ALBUMIN and given == "mgmmol":
        return value * 8.84
    if test == LAB_VITAMIN_D and given == "nmoll":
        return value / 2.496
    # The same number under another name.
    if given == "meql" and (test == LAB_POTASSIUM or test == LAB_SODIUM):
        return value
    if test == LAB_FERRITIN and (given == "ugl" or given == "µgl"):
        return value
    if test == LAB_FILTRATION and given.startswith("mlmin"):
        return value
    if test == LAB_ALBUMIN and (given == "mggcreat" or given == "mcgmg"):
        return value
    raise Error(
        "The unit of ", facts.name, " must be ", facts.unit, ", not ", unit
    )


@fieldwise_init
struct LabFinding(ImplicitlyCopyable, Movable):
    """What a value asks for, and why."""

    var level: LabLevel
    """The level."""
    var note: String
    """One or two sentences, or an empty text for a usual value."""


def lab_finding(
    test: LabTest,
    value: Float64,
    sex: Sex,
    low: Optional[Float64] = None,
    high: Optional[Float64] = None,
) raises -> LabFinding:
    """Return what a value asks for.

    Args:
        test: The test.
        value: The value, in the unit of `lab_facts`.
        sex: The sex.
        low: The lower end of the range on the report, if it has one.
        high: The upper end of the range on the report, if it has one.

    Returns:
        The finding. The limits of a guideline count before the range.

    Raises:
        Error: If the test or the sex is not valid, or the value is outside
            of what a living person can have.
    """
    var facts = lab_facts(test, sex)
    _ = lab_value(test, value)
    var limit = _limit(test, value)
    if limit:
        return limit.value()
    if value < low.or_else(facts.low):
        return LabFinding(LAB_WATCH, "It is below the usual range.")
    if value > high.or_else(facts.high):
        return LabFinding(LAB_WATCH, "It is above the usual range.")
    return LabFinding(LAB_USUAL, "")


def _limit(test: LabTest, value: Float64) -> Optional[LabFinding]:
    """Return the finding of a guideline, or nothing below its limits."""
    if test == LAB_LDL:
        if value >= 190:
            return LabFinding(
                LAB_VISIT,
                (
                    "At 190 or more, the guideline advises a statin for all. It"
                    " can be in the family."
                ),
            )
        if value >= 160:
            return LabFinding(
                LAB_VISIT,
                "From 160, ask about a statin, also with a low risk.",
            )
    elif test == LAB_TRIGLYCERIDES:
        if value >= 1000:
            return LabFinding(
                LAB_URGENT,
                (
                    "From 1000, the pancreas can become inflamed. Drink no"
                    " alcohol, and call your physician today."
                ),
            )
        if value >= 500:
            return LabFinding(
                LAB_VISIT, "From 500, the pancreas is also at risk."
            )
    elif test == LAB_HBA1C:
        if value >= 6.5:
            return LabFinding(
                LAB_VISIT,
                (
                    "This is in the range of diabetes. A second test must"
                    " confirm it."
                ),
            )
        if value >= 5.7:
            return LabFinding(LAB_WATCH, "This is in the range of prediabetes.")
    elif test == LAB_GLUCOSE:
        if value >= 126:
            return LabFinding(
                LAB_VISIT,
                (
                    "After a fast, this is in the range of diabetes. A second"
                    " test must confirm it."
                ),
            )
        if value >= 100:
            return LabFinding(
                LAB_WATCH,
                "After a fast, this is in the range of prediabetes.",
            )
    elif test == LAB_FILTRATION:
        if value < 60:
            return LabFinding(
                LAB_VISIT,
                (
                    "Below 60 for 3 months is a kidney disease. Ask before you"
                    " eat more potassium or use a salt substitute."
                ),
            )
    elif test == LAB_ALBUMIN:
        if value >= 30:
            return LabFinding(
                LAB_VISIT, "30 or more for 3 months is a kidney disease."
            )
    elif test == LAB_POTASSIUM:
        return _potassium(value)
    elif test == LAB_SODIUM:
        if value < 125:
            return LabFinding(LAB_URGENT, "Below 125 is a severe lack.")
        if value < 130:
            return LabFinding(LAB_VISIT, "Below 130 is a moderate lack.")
    return None


def _potassium(value: Float64) -> Optional[LabFinding]:
    """Return the finding of a potassium outside of its range."""
    if value >= 6:
        return LabFinding(LAB_URGENT, "From 6.0, potassium can stop the heart.")
    if value >= 5.5:
        return LabFinding(
            LAB_VISIT,
            "Do not eat more potassium, and use no salt substitute.",
        )
    if value < 2.5:
        return LabFinding(LAB_URGENT, "Below 2.5 is a severe lack.")
    if value < 3.5:
        return LabFinding(
            LAB_VISIT, "A lack of potassium often comes from a drug."
        )
    return None


def ldl_goal(risk: Float64) raises -> Optional[Float64]:
    """Return the LDL cholesterol to stay below, by the guideline of 2026.

    It is for a person with no heart disease and an LDL cholesterol below 190
    mg/dL.

    Args:
        risk: The risk of a heart attack or a stroke in 10 years, by
            `heart_risk`.

    Returns:
        70 mg/dL from a risk of 10 percent, 100 mg/dL from 3 percent, and
        nothing below.

    Raises:
        Error: If the risk is not from 0 to 1.
    """
    if not 0 <= risk <= 1:
        raise Error("A risk must be from 0 to 1")
    if risk >= 0.1:
        return 70.0
    if risk >= 0.03:
        return 100.0
    return None
