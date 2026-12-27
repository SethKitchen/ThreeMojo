# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Why a marker is in the blood, and how a change of diet moves it.

`marker_facts` gives the reaction that puts each marker in the blood, the
usual range of a laboratory and the part of the diet that moves it. `predict`
takes a reading and a `DietShift` and gives the reading to expect.
`shift_between` finds the shift from one plate of foods to another.

Each marker has a `Basis`. Some answers come from trials that changed a diet
and measured the blood. Some come from a balance of mass: what the body makes
is equal to what it clears. For the rest, no equation joins a diet to the
marker, and `predict` gives nothing.

The equations give the mean of a group. One person can differ. They are not
medical advice.
"""

from extensions.humanoid.sex import FEMALE, MALE, Sex
from extensions.nutrition.digestion import composition
from extensions.nutrition.foods import GRAM64, KILOJOULE64
from extensions.nutrition.plate import Plate
from units.si import DAY64, Duration64, Mass64

comptime MARKERS = 10
"""The number of blood markers."""
comptime BASES = 3
"""The number of kinds of basis."""
comptime SOLUBLE_FIBER = 0.25
"""The share of the fiber of a mixed diet that is soluble. This is an
assumption: the food tables do not split the fiber."""
comptime FAT_ENERGY = 37.656
"""The energy of a gram of fat, 9 kcal, in kilojoules."""


@fieldwise_init
struct Marker(Equatable, ImplicitlyCopyable, Writable):
    """One number of a blood test."""

    var value: Int
    """The number of the marker, from 0 to 9."""

    def is_valid(self) -> Bool:
        """Return True if this names a marker.

        Returns:
            Whether the value is from 0 to 9.
        """
        return 0 <= self.value < MARKERS


comptime LDL = Marker(0)
comptime HDL = Marker(1)
comptime TRIGLYCERIDES = Marker(2)
comptime HBA1C = Marker(3)
comptime UREA_NITROGEN = Marker(4)
comptime URIC_ACID = Marker(5)
comptime CREATININE = Marker(6)
comptime FERRITIN = Marker(7)
comptime VITAMIN_D = Marker(8)
comptime SODIUM = Marker(9)


@fieldwise_init
struct Basis(Equatable, ImplicitlyCopyable, Writable):
    """What a prediction rests on."""

    var value: Int
    """The number of the kind, from 0 to 2."""

    def is_valid(self) -> Bool:
        """Return True if this names a kind of basis.

        Returns:
            Whether the value is from 0 to 2.
        """
        return 0 <= self.value < BASES


comptime FROM_TRIALS = Basis(0)
"""Trials changed the diet and measured the blood."""
comptime FROM_BALANCE = Basis(1)
"""What the body makes or keeps, less what it clears."""
comptime NO_EQUATION = Basis(2)
"""No equation joins the diet to the marker."""


def require_marker(marker: Marker) raises:
    """Refuse a value that is not a marker.

    Args:
        marker: The marker.

    Raises:
        Error: If the marker is not valid.
    """
    if not marker.is_valid():
        raise Error("A blood marker must be one of the 10 markers")


def basis_name(basis: Basis) raises -> String:
    """Return the name of a kind of basis.

    Args:
        basis: The kind.

    Returns:
        The name in lower case.

    Raises:
        Error: If the kind is not valid.
    """
    if not basis.is_valid():
        raise Error("A basis must be trials, balance or no equation")
    var names: List[String] = ["diet trials", "mass balance", "no equation"]
    return names[basis.value]


@fieldwise_init
struct MarkerFacts(ImplicitlyCopyable):
    """Where a marker comes from and what moves it."""

    var key: String
    """A short name for files, such as `ldl`."""
    var name: String
    """The name on a report."""
    var unit: String
    """The unit of a United States laboratory."""
    var low: Float64
    """The lower end of the usual range, or 0."""
    var high: Float64
    """The upper end of the usual range."""
    var reaction: String
    """The reaction that puts it in the blood. The sign `=` is an arrow."""
    var reason: String
    """Why the level is high or low."""
    var lever: String
    """The part of the diet that moves it."""
    var basis: Basis
    """What a prediction rests on."""


def marker_facts(marker: Marker, sex: Sex) raises -> MarkerFacts:
    """Return where a marker comes from and what moves it.

    The ranges are usual ones. The range on a report comes first, because
    laboratories differ.

    Args:
        marker: The marker.
        sex: The sex, which sets some ranges.

    Returns:
        The facts.

    Raises:
        Error: If the marker or the sex is not valid.
    """
    require_marker(marker)
    if not sex.is_valid():
        raise Error("The sex is not valid")
    var man = sex == MALE
    if marker == LDL:
        return MarkerFacts(
            "ldl",
            "LDL cholesterol",
            "mg/dL",
            0,
            100,
            "18 acetyl-CoA = cholesterol",
            (
                "The liver makes cholesterol and sends it out in particles that"
                " become LDL. LDL receptors of the liver take it back."
            ),
            (
                "Saturated fat lowers the receptors. Soluble fiber drains bile,"
                " so the liver takes in more LDL."
            ),
            FROM_TRIALS,
        )
    if marker == HDL:
        return MarkerFacts(
            "hdl",
            "HDL cholesterol",
            "mg/dL",
            40.0 if man else 50.0,
            100,
            "cholesterol + lecithin = cholesterol ester",
            "HDL picks up cholesterol from cells, and an enzyme locks it in.",
            "Any fat in place of carbohydrate raises it a little.",
            FROM_TRIALS,
        )
    if marker == TRIGLYCERIDES:
        return MarkerFacts(
            "triglycerides",
            "triglycerides",
            "mg/dL",
            0,
            150,
            "glycerol + 3 fatty acids = triglyceride + 3 H2O",
            "The liver turns spare sugar and alcohol into fat, and exports it.",
            "Less sugar and starch, and more omega-3 fat, lower it.",
            FROM_TRIALS,
        )
    if marker == HBA1C:
        return MarkerFacts(
            "hba1c",
            "HbA1c",
            "%",
            4,
            5.6,
            "hemoglobin + glucose = HbA1c",
            (
                "Glucose sticks to hemoglobin with no enzyme. So it records the"
                " mean glucose of about 3 months."
            ),
            (
                "It follows body weight, insulin and starch. No equation fits"
                " a healthy person."
            ),
            NO_EQUATION,
        )
    if marker == UREA_NITROGEN:
        return MarkerFacts(
            "bun",
            "urea nitrogen (BUN)",
            "mg/dL",
            7,
            20,
            "2 NH3 + CO2 = CH4N2O + H2O",
            (
                "The liver turns the nitrogen of burned protein into urea, and"
                " the kidneys clear it."
            ),
            "It rises and falls with the protein that you eat.",
            FROM_BALANCE,
        )
    if marker == URIC_ACID:
        return MarkerFacts(
            "urate",
            "uric acid",
            "mg/dL",
            3.4 if man else 2.4,
            7.0 if man else 6.0,
            "xanthine + H2O + O2 = uric acid + H2O2",
            (
                "The liver breaks down purines of dead cells and of food, and"
                " the kidneys clear the acid."
            ),
            "The DASH diet lowers it, and most when it is high.",
            FROM_TRIALS,
        )
    if marker == CREATININE:
        return MarkerFacts(
            "creatinine",
            "creatinine",
            "mg/dL",
            0.7 if man else 0.6,
            1.3 if man else 1.1,
            "creatine = creatinine + H2O",
            (
                "Muscle loses a steady share of its creatine each day, and the"
                " kidneys clear it."
            ),
            (
                "It follows muscle and kidneys. A meal of cooked meat raises it"
                " for some hours."
            ),
            NO_EQUATION,
        )
    if marker == FERRITIN:
        return MarkerFacts(
            "ferritin",
            "ferritin",
            "ng/mL",
            30.0 if man else 15.0,
            300.0 if man else 200.0,
            "ferritin shell + Fe = stored iron",
            (
                "Cells store spare iron in ferritin, and a little leaks into"
                " the blood. Inflammation also raises it."
            ),
            (
                "It moves by 1 for each 8 mg of iron that the stores gain or"
                " lose. The gut takes in less as they fill."
            ),
            FROM_BALANCE,
        )
    if marker == VITAMIN_D:
        return MarkerFacts(
            "vitamin_d",
            "25-OH vitamin D",
            "ng/mL",
            20,
            50,
            "vitamin D + O2 = 25-OH vitamin D",
            "The liver adds OH to the vitamin D of sunlight and of food.",
            "Each 10 µg (400 IU) a day adds about 3.",
            FROM_TRIALS,
        )
    return MarkerFacts(
        "sodium",
        "sodium",
        "mmol/L",
        135,
        145,
        "NaCl = Na + Cl, in water",
        (
            "Thirst and the kidneys hold it steady. It shows the water of the"
            " blood, and not the salt of the food."
        ),
        "Salt moves blood pressure, and not this number.",
        NO_EQUATION,
    )


struct Reading(ImplicitlyCopyable):
    """One marker with its level, in the unit of `marker_facts`."""

    var marker: Marker
    """The marker."""
    var level: Float64
    """The level, in the unit of the marker."""

    def __init__(out self, marker: Marker, level: Float64) raises:
        """Keep a reading.

        Args:
            marker: The marker.
            level: The level, in the unit of the marker.

        Raises:
            Error: If the marker is not valid, or the level is not finite and
                more than 0.
        """
        require_marker(marker)
        if not (0 < level <= Float64.max_finite):
            raise Error("A blood level must be finite and more than 0")
        self.marker = marker
        self.level = level


struct DietShift(ImplicitlyCopyable):
    """A change of diet at a steady energy and weight.

    Each field is what the new diet has above the old one. A negative value
    is less.
    """

    var saturated: Float64
    """Saturated fat, in percent of the energy, in place of carbohydrate."""
    var monounsaturated: Float64
    """Monounsaturated fat, in percent of the energy, in place of
    carbohydrate."""
    var polyunsaturated: Float64
    """Polyunsaturated fat, in percent of the energy, in place of
    carbohydrate."""
    var soluble_fiber: Mass64
    """Soluble fiber in a day."""
    var omega3: Mass64
    """The omega-3 fats EPA and DHA in a day."""
    var protein: Mass64
    """Protein in a day."""
    var absorbed_iron: Mass64
    """Iron that the gut takes in, in a day. This is a fifth or less of the
    iron in the food."""
    var vitamin_d: Mass64
    """Vitamin D in a day."""
    var dash: Bool
    """Whether the new diet is the DASH diet: fruit, vegetables, whole grains
    and low-fat dairy."""

    def __init__(
        out self,
        *,
        saturated: Float64 = 0,
        monounsaturated: Float64 = 0,
        polyunsaturated: Float64 = 0,
        soluble_fiber: Mass64 = Mass64(0),
        omega3: Mass64 = Mass64(0),
        protein: Mass64 = Mass64(0),
        absorbed_iron: Mass64 = Mass64(0),
        vitamin_d: Mass64 = Mass64(0),
        dash: Bool = False,
    ) raises:
        """Describe a change of diet. A field left out does not change.

        Args:
            saturated: Saturated fat, in percent of the energy.
            monounsaturated: Monounsaturated fat, in percent of the energy.
            polyunsaturated: Polyunsaturated fat, in percent of the energy.
            soluble_fiber: Soluble fiber in a day.
            omega3: EPA and DHA in a day.
            protein: Protein in a day.
            absorbed_iron: Iron that the gut takes in, in a day.
            vitamin_d: Vitamin D in a day.
            dash: Whether the new diet is the DASH diet.

        Raises:
            Error: If a share of energy is outside -40 to 40, or a mass is
                outside the range that the trials support: 10 g of soluble
                fiber, 4 g of omega-3, 200 g of protein, 10 mg of iron and
                100 µg of vitamin D, up or down.
        """
        for share in [saturated, monounsaturated, polyunsaturated]:
            if not (-40 <= share <= 40):
                raise Error("A share of energy must be from -40 to 40 percent")
        _require_within(soluble_fiber, 10, "Soluble fiber")
        _require_within(omega3, 4, "Omega-3 fat")
        _require_within(protein, 200, "Protein")
        _require_within(absorbed_iron, 0.01, "Absorbed iron")
        _require_within(vitamin_d, 1e-4, "Vitamin D")
        self.saturated = saturated
        self.monounsaturated = monounsaturated
        self.polyunsaturated = polyunsaturated
        self.soluble_fiber = soluble_fiber
        self.omega3 = omega3
        self.protein = protein
        self.absorbed_iron = absorbed_iron
        self.vitamin_d = vitamin_d
        self.dash = dash

    def ldl_step(self) -> Float64:
        """Return the change of LDL cholesterol that the shift gives.

        Returns:
            The change in mg/dL.
        """
        # Millimoles in a liter for each percent of energy, then 38.67 mg/dL.
        return 38.67 * (
            0.032 * self.saturated
            - 0.009 * self.monounsaturated
            - 0.019 * self.polyunsaturated
            - 0.057 * self.soluble_fiber.to(GRAM64)
        )


def _require_within(mass: Mass64, grams: Float64, name: String) raises:
    """Refuse a change of more than some grams, up or down."""
    # The slack takes in the rounding of a unit.
    if not (abs(mass.to(GRAM64)) <= grams * (1 + 1e-9)):
        raise Error(name, " can change by ", grams, " g a day at most")


def _limit(value: Float64, most: Float64) -> Float64:
    """Return a value no further from zero than `most`."""
    return min(max(value, -most), most)


def shift_between(
    before: Plate, after: Plate, dash: Bool = False
) raises -> DietShift:
    """Return the change of diet from one day's plate to another.

    The iron does not count, because the gut sets how much it takes in. The
    omega-3 fat is the DHA of the foods. A change past the range of the
    trials stops at the end of that range.

    Args:
        before: The plate of the old diet.
        after: The plate of the new diet, with about the same energy.
        dash: Whether the new diet, and not the old one, is the DASH diet.

    Returns:
        The shift.

    Raises:
        Error: If a plate has no energy, or the energies differ by more than
            5 percent.
    """
    var old = before.brings()
    var new = after.brings()
    var most = max(old.energy.value, new.energy.value)
    if not most > 0 or abs(new.energy.value - old.energy.value) > 0.05 * most:
        raise Error("Two plates must have about the same energy")
    var saturated = 0.0
    var mono = 0.0
    var poly = 0.0
    var fiber = 0.0
    var vitamin_d = 0.0
    var plates: List[Plate] = [before.copy(), after.copy()]
    for k in range(2):  # pragma: no branch
        var energy = [old, new][k].energy.to(KILOJOULE64)
        var sign = -1.0 if k == 0 else 1.0
        # Percent of the energy, for each 100 g of a fat.
        var share = sign * FAT_ENERGY * 100 / energy
        # A plate with energy has a food.
        for i in range(len(plates[k].foods)):  # pragma: no branch
            var parts = composition(plates[k].foods[i])
            var hundreds = plates[k].masses[i].to(GRAM64) / 100
            saturated += share * parts.saturated * hundreds
            mono += share * parts.monounsaturated * hundreds
            poly += share * parts.polyunsaturated * hundreds
            fiber += sign * parts.fiber * hundreds
            vitamin_d += sign * parts.vitamin_d * hundreds
    return DietShift(
        saturated=_limit(saturated, 40),
        monounsaturated=_limit(mono, 40),
        polyunsaturated=_limit(poly, 40),
        soluble_fiber=Mass64(_limit(fiber * SOLUBLE_FIBER, 10), GRAM64),
        omega3=Mass64(
            _limit(new.dha.to(GRAM64) - old.dha.to(GRAM64), 4), GRAM64
        ),
        protein=Mass64(
            _limit(
                new.amino_acids.to(GRAM64) - old.amino_acids.to(GRAM64), 200
            ),
            GRAM64,
        ),
        vitamin_d=Mass64(_limit(vitamin_d, 100) * 1e-6, GRAM64),
        dash=dash,
    )


def filtration_rate(creatinine: Reading, age: Int, sex: Sex) raises -> Float64:
    """Return the filtration rate of the kidneys, by CKD-EPI 2021.

    Args:
        creatinine: The creatinine of the blood.
        age: The age in years, from 18 to 120.
        sex: The sex.

    Returns:
        Milliliters in a minute, for 1.73 square meters of skin.

    Raises:
        Error: If the reading is of another marker, or the age or the sex is
            not valid.
    """
    if creatinine.marker != CREATININE:
        raise Error("The filtration rate needs a reading of creatinine")
    if not (18 <= age <= 120):
        raise Error("The age must be from 18 to 120 years")
    if not sex.is_valid():
        raise Error("The sex is not valid")
    var woman = sex == FEMALE
    var ratio = creatinine.level / (0.7 if woman else 0.9)
    var slope = -0.241 if woman else -0.302
    var rate = 142 * min(ratio, 1.0) ** slope * max(ratio, 1.0) ** -1.2
    rate *= 0.9938 ** Float64(age)
    return rate * 1.012 if woman else rate


def _urea_step(nitrogen: Float64, filtration: Float64) raises -> Float64:
    """Return the BUN in mg/dL that grams of urea nitrogen a day hold up.

    The kidneys give back about half of the urea that they filter.
    """
    if not (5 <= filtration <= 250):
        raise Error("The filtration must be from 5 to 250 mL in a minute")
    var deciliters = filtration * 0.5 * 1440 / 100
    return nitrogen * 1000 / deciliters


def urea_from_protein(
    protein: Mass64, body: Mass64, filtration: Float64 = 100
) raises -> Reading:
    """Return the BUN that a daily intake of protein holds up.

    Protein is 16 percent nitrogen. At a steady weight, 31 mg for each
    kilogram of body leaves in other forms, and the rest leaves as urea.

    Args:
        protein: The protein in a day.
        body: The mass of the body.
        filtration: The filtration rate of the kidneys, in mL in a minute.

    Returns:
        The urea nitrogen of the blood.

    Raises:
        Error: If the protein gives no urea at this mass, or the filtration
            is not from 5 to 250.
    """
    var nitrogen = protein.to(GRAM64) * 0.16 - 0.031 * body.value
    if not nitrogen > 0:
        raise Error("This little protein leaves no nitrogen for urea")
    return Reading(UREA_NITROGEN, _urea_step(nitrogen, filtration))


def mean_glucose(hba1c: Reading) raises -> Float64:
    """Return the mean glucose of the blood over about 3 months.

    Args:
        hba1c: The HbA1c.

    Returns:
        The glucose in mg/dL.

    Raises:
        Error: If the reading is of another marker, or is below 3 percent.
    """
    if hba1c.marker != HBA1C or hba1c.level < 3:
        raise Error("The mean glucose needs an HbA1c of 3 percent or more")
    return 28.7 * hba1c.level - 46.7


def _dash_urate(level: Float64) -> Float64:
    """Return what the DASH diet does to uric acid, by its level before."""
    if level < 5:
        return -0.08
    if level < 6:
        return -0.12
    if level < 7:
        return -0.42
    if level < 8:
        return -0.44
    return -0.73


def predict(
    now: Reading,
    shift: DietShift,
    time: Duration64 = Duration64(90, DAY64),
    filtration: Float64 = 100,
) raises -> Optional[Reading]:
    """Return the reading to expect after a change of diet.

    The fats and the fiber act in some weeks, and the answer is the level
    that holds after that. Only ferritin uses the time: its stores fill or
    empty day by day. The gut takes in less iron as the stores fill, so a
    long time gives too large a change.

    Args:
        now: The reading before the change.
        shift: The change of diet.
        time: How long the new diet has lasted, up to 365 days.
        filtration: The filtration rate of the kidneys, in mL in a minute.

    Returns:
        The reading, or nothing when no equation joins the diet to the
        marker.

    Raises:
        Error: If the time is not from 0 to 365 days, the filtration is not
            from 5 to 250, or the change takes the level to 0 or below.
    """
    if not (0 <= time.value <= Duration64(365, DAY64).value):
        raise Error("The time must be from 0 to 365 days")
    var step: Float64
    if now.marker == LDL:
        step = shift.ldl_step()
    elif now.marker == HDL:
        step = 38.67 * (
            0.010 * shift.saturated
            + 0.008 * shift.monounsaturated
            + 0.006 * shift.polyunsaturated
        )
    elif now.marker == TRIGLYCERIDES:
        step = -88.57 * (
            0.021 * shift.saturated
            + 0.019 * shift.monounsaturated
            + 0.026 * shift.polyunsaturated
        )
        # 4 g of EPA and DHA lower it by about a fifth.
        step -= 0.05 * shift.omega3.to(GRAM64) * now.level
    elif now.marker == UREA_NITROGEN:
        step = _urea_step(shift.protein.to(GRAM64) * 0.16, filtration)
    elif now.marker == URIC_ACID:
        step = _dash_urate(now.level) if shift.dash else 0.0
    elif now.marker == FERRITIN:
        var stored = shift.absorbed_iron.to(GRAM64) * 1000 * time.to(DAY64)
        step = stored / 8
    elif now.marker == VITAMIN_D:
        # 0.70 nmol/L for each microgram, and 2.496 nmol/L in 1 ng/mL.
        step = 0.7 / 2.496 * shift.vitamin_d.to(GRAM64) * 1e6
    else:
        return None
    if now.level + step <= 0:
        raise Error("The change is too large for this reading")
    return Reading(now.marker, now.level + step)
