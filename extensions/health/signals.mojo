# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""What a watch, a phone, a scale or a food log measures, and its unit.

- `Signal` names one of the 55 kinds of measurement that this package reads.
- `signal_facts` gives its name, its unit, its name in HealthKit, and
  whether its samples add up.
- `find_signal` finds the signal of a HealthKit name.
- `unit_change` turns a unit of HealthKit into the unit of a signal.

Every sample of a signal is in the unit of `signal_facts`. The Health app
writes the unit that its user chose, so the same signal can come in miles or
in kilometers, and in pounds or in kilograms.
"""

from std.math import isfinite

comptime SIGNALS = 55
"""The number of signals."""
comptime _PREFIX = "HKQuantityTypeIdentifier"
comptime _GLUCOSE_UNIT = "mmol<"


@fieldwise_init
struct Signal(Equatable, ImplicitlyCopyable, Writable):
    """One kind of measurement."""

    var value: Int
    """The number of the signal, from 0 to 54."""

    def is_valid(self) -> Bool:
        """Return True if this names a signal.

        Returns:
            Whether the value is from 0 to 54.
        """
        return 0 <= self.value < SIGNALS


comptime STEPS = Signal(0)
comptime WALK_DISTANCE = Signal(1)
comptime FLIGHTS = Signal(2)
comptime ACTIVE_ENERGY = Signal(3)
comptime BASAL_ENERGY = Signal(4)
comptime EXERCISE_TIME = Signal(5)
comptime STAND_TIME = Signal(6)
comptime HEART_RATE = Signal(7)
comptime RESTING_HEART_RATE = Signal(8)
comptime WALKING_HEART_RATE = Signal(9)
comptime HEART_RATE_RECOVERY = Signal(10)
comptime HEART_RATE_VARIABILITY = Signal(11)
comptime VO2_MAX = Signal(12)
comptime BREATHING_RATE = Signal(13)
comptime BLOOD_OXYGEN = Signal(14)
comptime WRIST_TEMPERATURE = Signal(15)
comptime BODY_MASS = Signal(16)
comptime BODY_HEIGHT = Signal(17)
comptime BODY_FAT = Signal(18)
comptime LEAN_MASS = Signal(19)
comptime SYSTOLIC = Signal(20)
comptime DIASTOLIC = Signal(21)
comptime BLOOD_GLUCOSE = Signal(22)
comptime EATEN_ENERGY = Signal(23)
comptime EATEN_PROTEIN = Signal(24)
comptime EATEN_CARBOHYDRATE = Signal(25)
comptime EATEN_FAT = Signal(26)
comptime EATEN_SATURATED = Signal(27)
comptime EATEN_SUGAR = Signal(28)
comptime EATEN_WATER = Signal(29)
comptime EATEN_CAFFEINE = Signal(30)
comptime EATEN_IRON = Signal(31)
comptime EATEN_FIBER = Signal(32)
comptime EATEN_CALCIUM = Signal(33)
comptime EATEN_MAGNESIUM = Signal(34)
comptime EATEN_PHOSPHORUS = Signal(35)
comptime EATEN_POTASSIUM = Signal(36)
comptime EATEN_SODIUM = Signal(37)
comptime EATEN_ZINC = Signal(38)
comptime EATEN_COPPER = Signal(39)
comptime EATEN_MANGANESE = Signal(40)
comptime EATEN_SELENIUM = Signal(41)
comptime EATEN_VITAMIN_C = Signal(42)
comptime EATEN_THIAMIN = Signal(43)
comptime EATEN_RIBOFLAVIN = Signal(44)
comptime EATEN_NIACIN = Signal(45)
comptime EATEN_PANTOTHENATE = Signal(46)
comptime EATEN_VITAMIN_B6 = Signal(47)
comptime EATEN_FOLATE = Signal(48)
comptime EATEN_VITAMIN_B12 = Signal(49)
comptime EATEN_VITAMIN_A = Signal(50)
comptime EATEN_VITAMIN_E = Signal(51)
comptime EATEN_VITAMIN_K = Signal(52)
comptime EATEN_VITAMIN_D = Signal(53)
comptime EATEN_POLYUNSATURATED = Signal(54)

# The HealthKit name, the unit, and a + when the samples add up.
comptime _TABLE = (
    "StepCount|count|+|steps;"
    "DistanceWalkingRunning|km|+|walking and running distance;"
    "FlightsClimbed|count|+|flights climbed;"
    "ActiveEnergyBurned|kcal|+|active energy;"
    "BasalEnergyBurned|kcal|+|resting energy;"
    "AppleExerciseTime|min|+|exercise time;"
    "AppleStandTime|min|+|stand time;"
    "HeartRate|count/min|-|heart rate;"
    "RestingHeartRate|count/min|-|resting heart rate;"
    "WalkingHeartRateAverage|count/min|-|walking heart rate;"
    "HeartRateRecoveryOneMinute|count/min|-|heart rate recovery;"
    "HeartRateVariabilitySDNN|ms|-|heart rate variability;"
    "VO2Max|mL/min·kg|-|cardio fitness;"
    "RespiratoryRate|count/min|-|breathing rate;"
    "OxygenSaturation|%|-|blood oxygen;"
    "AppleSleepingWristTemperature|degC|-|wrist temperature;"
    "BodyMass|kg|-|body weight;"
    "Height|m|-|height;"
    "BodyFatPercentage|%|-|body fat;"
    "LeanBodyMass|kg|-|lean mass;"
    "BloodPressureSystolic|mmHg|-|systolic pressure;"
    "BloodPressureDiastolic|mmHg|-|diastolic pressure;"
    "BloodGlucose|mg/dL|-|blood glucose;"
    "DietaryEnergyConsumed|kcal|+|food energy;"
    "DietaryProtein|g|+|protein;"
    "DietaryCarbohydrates|g|+|carbohydrate;"
    "DietaryFatTotal|g|+|fat;"
    "DietaryFatSaturated|g|+|saturated fat;"
    "DietarySugar|g|+|sugar;"
    "DietaryWater|L|+|water;"
    "DietaryCaffeine|mg|+|caffeine;"
    "DietaryIron|mg|+|iron;"
    "DietaryFiber|g|+|fiber;"
    "DietaryCalcium|mg|+|calcium;"
    "DietaryMagnesium|mg|+|magnesium;"
    "DietaryPhosphorus|mg|+|phosphorus;"
    "DietaryPotassium|mg|+|potassium;"
    "DietarySodium|mg|+|sodium;"
    "DietaryZinc|mg|+|zinc;"
    "DietaryCopper|mg|+|copper;"
    "DietaryManganese|mg|+|manganese;"
    "DietarySelenium|mcg|+|selenium;"
    "DietaryVitaminC|mg|+|vitamin C;"
    "DietaryThiamin|mg|+|thiamin;"
    "DietaryRiboflavin|mg|+|riboflavin;"
    "DietaryNiacin|mg|+|niacin;"
    "DietaryPantothenicAcid|mg|+|pantothenate;"
    "DietaryVitaminB6|mg|+|vitamin B6;"
    "DietaryFolate|mcg|+|folate;"
    "DietaryVitaminB12|mcg|+|vitamin B12;"
    "DietaryVitaminA|mcg|+|vitamin A;"
    "DietaryVitaminE|mg|+|vitamin E;"
    "DietaryVitaminK|mcg|+|vitamin K;"
    "DietaryVitaminD|mcg|+|vitamin D;"
    "DietaryFatPolyunsaturated|g|+|polyunsaturated fat"
)

# The name of a unit, what it measures, and its size.
comptime _UNITS = (
    "count|count|1;"
    "km|length|1000;m|length|1;cm|length|0.01;mm|length|0.001;"
    "mi|length|1609.344;yd|length|0.9144;ft|length|0.3048;in|length|0.0254;"
    "kcal|energy|4184;Cal|energy|4184;kJ|energy|1000;J|energy|1;"
    "cal|energy|4.184;"
    "hr|time|3600;min|time|60;s|time|1;ms|time|0.001;"
    "count/min|rate|1;count/s|rate|60;"
    "mL/min·kg|fitness|1;mL/kg·min|fitness|1;"
    "%|share|1;"
    "kg|mass|1000;g|mass|1;mg|mass|0.001;mcg|mass|0.000001;"
    "lb|mass|453.59237;oz|mass|28.349523125;st|mass|6350.29318;"
    "mmHg|pressure|1;kPa|pressure|7.50061682704;"
    "mg/dL|glucose|1;g/L|glucose|100;"
    "L|volume|1;dL|volume|0.1;cL|volume|0.01;mL|volume|0.001;"
    "fl_oz_us|volume|0.0295735295625;fl_oz_imp|volume|0.0284130625;"
    "cup_us|volume|0.2365882365;cup_imp|volume|0.284130625;"
    "pt_us|volume|0.473176473;pt_imp|volume|0.56826125;"
    "degC|temperature|1;degF|temperature|0.5555555555555556"
)


def require_signal(signal: Signal) raises:
    """Refuse a value that is not a signal.

    Args:
        signal: The signal.

    Raises:
        Error: If the signal is not valid.
    """
    if not signal.is_valid():
        raise Error("A signal must be one of the 55 signals")


@fieldwise_init
struct SignalFacts(ImplicitlyCopyable):
    """The name and the unit of a signal."""

    var name: String
    """The name in lower case."""
    var unit: String
    """The unit of every sample, as HealthKit writes it. A share such as the
    blood oxygen has the unit `%` and runs from 0 to 1."""
    var identifier: String
    """The name in HealthKit."""
    var adds_up: Bool
    """Whether the samples of a day add up, as steps do. The others, such as
    the heart rate, have a mean."""


def all_signal_facts() raises -> List[SignalFacts]:
    """Return the facts of every signal.

    Returns:
        The facts, in the order of the numbers of the signals.

    Raises:
        Error: Never.
    """
    var out = List[SignalFacts]()
    for row in String(_TABLE).split(";"):  # pragma: no branch
        var parts = row.split("|")
        out.append(
            SignalFacts(
                String(parts[3]),
                String(parts[1]),
                String(_PREFIX, parts[0]),
                parts[2] == "+",
            )
        )
    return out^


def signal_facts(signal: Signal) raises -> SignalFacts:
    """Return the name and the unit of a signal.

    Args:
        signal: The signal.

    Returns:
        The facts.

    Raises:
        Error: If the signal is not valid.
    """
    require_signal(signal)
    return all_signal_facts()[signal.value]


def find_signal(identifier: String) raises -> Optional[Signal]:
    """Return the signal of a HealthKit name.

    Args:
        identifier: The name, such as `HKQuantityTypeIdentifierStepCount`.

    Returns:
        The signal, or nothing when this package does not read it.

    Raises:
        Error: Never.
    """
    var all = all_signal_facts()
    for k in range(SIGNALS):  # pragma: no branch
        if all[k].identifier == identifier:
            return Signal(k)
    return None


@fieldwise_init
struct UnitChange(ImplicitlyCopyable):
    """How to turn a number in one unit into another one."""

    var scale: Float64
    """What to multiply the number by."""
    var shift: Float64
    """What to add to the product."""

    def apply(self, value: Float64) -> Float64:
        """Return a number in the new unit.

        Args:
            value: The number in the old unit.

        Returns:
            The number in the new unit.
        """
        return value * self.scale + self.shift


def _unit_row(unit: String) raises -> Tuple[String, Float64]:
    """Return what a unit measures, and its size."""
    for row in String(_UNITS).split(";"):  # pragma: no branch
        var parts = row.split("|")
        if parts[0] == unit:
            return (String(parts[1]), atof(parts[2]))
    if unit.startswith(_GLUCOSE_UNIT) and unit.endswith(">/L"):
        # HealthKit writes the molar mass of glucose into the unit, as in
        # mmol<180.15588000005408>/L.
        var first = String(_GLUCOSE_UNIT).byte_length()
        var last = unit.byte_length() - 3
        var mass = atof(unit[byte=first:last])
        if mass > 0 and isfinite(mass):
            return ("glucose", mass / 10)
    raise Error("This package does not know the unit ", unit)


def unit_change(unit: String, wanted: String) raises -> UnitChange:
    """Return how to turn one unit into another.

    Args:
        unit: The unit that a number is in, as HealthKit writes it.
        wanted: The unit to turn it into, such as the unit of a signal.

    Returns:
        The scale and the shift.

    Raises:
        Error: If a unit is not known, or the two measure different things.
    """
    var old = _unit_row(unit)
    var new = _unit_row(wanted)
    if old[0] != new[0]:
        raise Error("The unit ", unit, " does not turn into ", wanted)
    var scale = old[1] / new[1]
    var shift = 0.0
    if unit == "degF":
        shift = -32 * scale
    if wanted == "degF":
        shift += 32
    return UnitChange(scale, shift)
