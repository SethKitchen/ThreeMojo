# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""The body weight of an adult after a change of diet, by the NIDDK model.

- `Adult` holds the sex, age, height, weight and activity of a person.
- `simulate_weight` integrates the masses of fat, lean tissue, glycogen and
  extracellular fluid after a change of the energy intake.
- `WeightHistory` holds the masses at each step.
- `resting_energy` gives the resting expenditure of Mifflin and St Jeor.
- `fat_mass` gives the fat of a person, and `tissue_energy` the energy of a
  kilogram of weight.

The model is that of Hall and others, "Quantification of the effect of
energy imbalance on bodyweight", Lancet 378, 2011, 826-837, which is behind
the Body Weight Planner of the NIDDK. With EI the energy intake, CI its
carbohydrate, and a subscript b for the balance at the start:

    rho_G dG/dt = CI - CI_b (G / G_b)^2
    [Na] dECF/dt = dNa - z_Na (ECF - ECF_b) - z_CI (1 - CI / CI_b)
    tau dAT/dt = beta_AT (EI - EI_b) - AT
    EE = K + g_F F + g_L L + delta BW + beta_TEF (EI - EI_b) + AT
         + eta_F dF/dt + eta_L dL/dt
    rho_F dF/dt + rho_L dL/dt = EI - EE - rho_G dG/dt
    dF/dL = F / 10.4 kg      (Forbes)
    BW = F + L + ECF + 3.7 G

K makes the person balanced at the start. The parameters come from the
Lancet article through the R package bw 1.0 (INSP Mexico, MIT license),
whose source lists them; the article itself was not available. The code is
original: it solves the two energy equations for dL/dt in closed form.

The model is for adults, and holds no growth, pregnancy or disease.
"""

from extensions.humanoid.sex import FEMALE, Sex
from extensions.nutrition.foods import GRAM64, KILOGRAM64
from std.math import exp, floor, isfinite, log
from units.quantity import Quantity, Unit
from units.si import DAY64, Duration64, Length64, Mass64, YEAR64

comptime EnergyRate64 = Quantity[2, 1, -3, 0, 0, DType.float64]
"""Energy in a time, such as the energy of one day's food."""
comptime KILOCALORIE_PER_DAY = Unit[2, 1, -3, 0, 0, DType.float64](
    4184.0 / 86400.0, "kcal/d"
)
"""One thermochemical kilocalorie each day."""
comptime SpecificEnergy64 = Quantity[2, 0, -2, 0, 0, DType.float64]
"""Energy in a mass, such as the energy of a kilogram of fat."""

comptime MAX_WEIGHT_STEPS = 100000
"""The most steps of one simulation."""

# The kilocalories in a kilojoule.
comptime _KCAL = 0.23900573614
comptime _RHO_G = 17600.0 * _KCAL
comptime _RHO_F = 39500.0 * _KCAL
comptime _RHO_L = 7600.0 * _KCAL
comptime _GAMMA_F = 13.0 * _KCAL
comptime _GAMMA_L = 92.0 * _KCAL
comptime _ETA_F = 750.0 * _KCAL
comptime _ETA_L = 960.0 * _KCAL
comptime _BETA_TEF = 0.1
comptime _BETA_AT = 0.14
comptime _TAU_AT = 14.0
comptime _FORBES = 10.4
comptime _SODIUM = 3220.0
comptime _Z_SODIUM = 3000.0
comptime _Z_CARBOHYDRATE = 4000.0
comptime _GLYCOGEN = 0.5
comptime _WATER = 3.7

comptime _State = SIMD[DType.float64, 4]


struct Adult(Copyable, Movable):
    """An adult whose weight is steady."""

    var sex: Sex
    """The sex."""
    var age: Duration64
    """The age."""
    var height: Length64
    """The height."""
    var weight: Quantity[0, 1, 0, 0, 0, DType.float64]
    """The body weight."""
    var activity: Float64
    """The energy expenditure over the resting expenditure."""

    def __init__(
        out self,
        sex: Sex,
        age: Duration64,
        height: Length64,
        weight: Quantity[0, 1, 0, 0, 0, DType.float64],
        activity: Float64,
    ) raises:
        """Create an adult.

        Args:
            sex: The sex.
            age: The age, from 18 to 100 years.
            height: The height, from 1.2 to 2.5 m.
            weight: The body weight, from 30 to 400 kg.
            activity: The physical activity level, from 1.2 to 2.6. 1.4 is
                a seated life and 2 a very active one.

        Raises:
            Error: If an argument is out of range.
        """
        if not sex.is_valid():
            raise Error("An adult needs a valid sex")
        if not (18 <= age.to(YEAR64) <= 100):
            raise Error("The age of an adult must be from 18 to 100 years")
        if not (1.2 <= height.value <= 2.5):
            raise Error("The height of an adult must be from 1.2 to 2.5 m")
        if not (30 <= weight.to(KILOGRAM64) <= 400):
            raise Error("The weight of an adult must be from 30 to 400 kg")
        if not (1.2 <= activity <= 2.6):
            raise Error("The activity level must be from 1.2 to 2.6")
        self.sex = sex
        self.age = age
        self.height = height
        self.weight = weight
        self.activity = activity


def resting_energy(person: Adult) -> EnergyRate64:
    """Return the resting energy expenditure of an adult.

    Args:
        person: The adult.

    Returns:
        The regression of Mifflin and St Jeor, 1990.
    """
    var base = (
        9.99 * person.weight.to(KILOGRAM64)
        + 625.0 * person.height.value
        - 4.92 * person.age.to(YEAR64)
    )
    var shift = -161.0 if person.sex == FEMALE else 5.0
    return EnergyRate64(base + shift, KILOCALORIE_PER_DAY)


def balance_energy(person: Adult) -> EnergyRate64:
    """Return the energy intake that keeps the weight of an adult.

    Args:
        person: The adult.

    Returns:
        The resting expenditure times the activity level.
    """
    return resting_energy(person).scaled(person.activity)


struct WeightHistory(Copyable, Movable):
    """The masses of a body at each step."""

    var times: List[Duration64]
    """The time of each record, from 0."""
    var fat: List[Float64]
    """The fat mass in kg."""
    var lean: List[Float64]
    """The lean mass in kg, without glycogen and extracellular fluid."""
    var glycogen: List[Float64]
    """The glycogen in kg."""
    var fluid: List[Float64]
    """The extracellular fluid in kg."""

    def __init__(out self):
        """Create an empty history."""
        self.times = List[Duration64]()
        self.fat = List[Float64]()
        self.lean = List[Float64]()
        self.glycogen = List[Float64]()
        self.fluid = List[Float64]()

    def weight(
        self, index: Int
    ) raises -> Quantity[0, 1, 0, 0, 0, DType.float64]:
        """Return the body weight at a record.

        Args:
            index: The index of the record.

        Returns:
            The sum of the masses, with 2.7 kg of water for each kg of
            glycogen.

        Raises:
            Error: If there is no such record.
        """
        if index < 0 or index >= len(self.times):
            raise Error("The weight history has no such record")
        return Quantity[0, 1, 0, 0, 0, DType.float64](
            self.fat[index]
            + self.lean[index]
            + self.fluid[index]
            + _WATER * self.glycogen[index],
            KILOGRAM64,
        )


def fat_mass(person: Adult) raises -> Mass64:
    """Return the fat mass that the model gives an adult.

    Args:
        person: The adult.

    Returns:
        The share of Jackson and others, 2002, times the weight.

    Raises:
        Error: If the person is so light that the share is not above 0.
    """
    var weight = person.weight.to(KILOGRAM64)
    var years = person.age.to(YEAR64)
    var index = log(weight / (person.height.value * person.height.value))
    var share = 0.14 * years + 37.31 * index - 103.94
    if person.sex == FEMALE:
        share = 0.14 * years + 39.96 * index - 102.01
    if not (share > 0):
        raise Error("The model gives no fat to so light a person")
    return Mass64(weight * share / 100.0, KILOGRAM64)


def tissue_energy(fat: Mass64) raises -> SpecificEnergy64:
    """Return the energy that a kilogram of lasting weight change holds.

    Forbes's curve splits the change into fat and lean tissue: a person with
    more fat changes more of it. The result has the energy of the two tissues
    and the work to build them. It does not hold for the first weeks of a
    diet, when the weight of the water changes too.

    Args:
        fat: The fat mass. Above 0 and finite.

    Returns:
        The energy of a kilogram, about 7400 kcal at 25 kg of fat.

    Raises:
        Error: If the fat mass is out of range.
    """
    var kilograms = fat.to(KILOGRAM64)
    if not (0 < kilograms <= Float64.max_finite):
        raise Error("A fat mass must be above 0 and finite")
    var ratio = kilograms / _FORBES
    var kilocalories = ((_RHO_F + _ETA_F) * ratio + _RHO_L + _ETA_L) / (
        ratio + 1.0
    )
    return SpecificEnergy64(kilocalories * 4184.0)


@fieldwise_init
struct _Body(Copyable, Movable):
    """The constants of one simulation, in kg, kcal and days."""

    var fat: Float64
    var lean: Float64
    var fluid: Float64
    var intake: Float64
    var change: Float64
    var carbohydrate: Float64
    var fresh_carbohydrate: Float64
    var sodium: Float64
    var delta: Float64
    var constant: Float64

    def fat_at(self, lean: Float64) -> Float64:
        """Return the fat mass that Forbes's curve gives a lean mass."""
        return self.fat * exp((lean - self.lean) / _FORBES)

    def rate(self, state: _State) -> _State:
        """Return the change in a day of the lean mass, the glycogen, the
        fluid and the adaptation."""
        var lean = state[0]
        var glycogen = state[1]
        var fluid = state[2]
        var adaptation = state[3]
        var fat = self.fat_at(lean)
        var share = glycogen / _GLYCOGEN
        var stored = self.fresh_carbohydrate - (
            self.carbohydrate * share * share
        )
        var weight = lean + fat + fluid + _WATER * glycogen
        var spent = (
            self.constant
            + _GAMMA_F * fat
            + _GAMMA_L * lean
            + self.delta * weight
            + _BETA_TEF * self.change
            + adaptation
        )
        var left = self.intake + self.change - spent - stored
        return _State(
            left / (_RHO_L + _ETA_L + (_RHO_F + _ETA_F) * fat / _FORBES),
            stored / _RHO_G,
            (
                self.sodium
                - _Z_SODIUM * (fluid - self.fluid)
                - _Z_CARBOHYDRATE
                * (1.0 - self.fresh_carbohydrate / self.carbohydrate)
            )
            / _SODIUM,
            (_BETA_AT * self.change - adaptation) / _TAU_AT,
        )


def _body(
    person: Adult,
    change: Float64,
    carbohydrate: Float64,
    fresh_carbohydrate: Float64,
    sodium: Float64,
) raises -> _Body:
    """Return the constants of a person at balance."""
    var weight = person.weight.to(KILOGRAM64)
    var height = person.height.value
    var years = person.age.to(YEAR64)
    var fluid = 0.025 * years + 9.57 * height + 0.191 * weight - 12.4
    if person.sex == FEMALE:
        fluid = -4.0 + 5.98 * height + 0.167 * weight
    var fat = fat_mass(person).to(KILOGRAM64)
    var lean = weight - fat - fluid - _WATER * _GLYCOGEN
    var rest = resting_energy(person).to(KILOCALORIE_PER_DAY)
    var intake = rest * person.activity
    if not (intake + change >= 0):
        raise Error("An energy intake cannot be below 0")
    var delta = ((1.0 - _BETA_TEF) * person.activity - 1.0) * rest / weight
    return _Body(
        fat,
        lean,
        fluid,
        intake,
        change,
        carbohydrate * intake,
        fresh_carbohydrate * (intake + change),
        sodium,
        delta,
        intake - _GAMMA_L * lean - _GAMMA_F * fat - delta * weight,
    )


def simulate_weight(
    person: Adult,
    change: EnergyRate64,
    carbohydrate: Float64,
    new_carbohydrate: Float64,
    sodium_change: Quantity[0, 1, 0, 0, 0, DType.float64],
    step: Duration64,
    end: Duration64,
) raises -> WeightHistory:
    """Follow the weight of an adult after a lasting change of diet.

    The classical Runge-Kutta method integrates the model in equal steps.

    Args:
        person: The adult, balanced at the start.
        change: The change of the energy intake. The new intake must be 0
            or more.
        carbohydrate: The share of the energy from carbohydrate before the
            change, in (0, 1].
        new_carbohydrate: The share after the change, from 0 to 1.
        sodium_change: The change of the sodium in a day's food, at most
            100 g up or down.
        step: The time step, at most 1 day. It is adjusted so that equal
            steps reach the end.
        end: The end time.

    Returns:
        The masses at each step, from 0 to the end.

    Raises:
        Error: If an argument is out of range, or there would be more than
            100000 steps.
    """
    if not (carbohydrate > 0 and carbohydrate <= 1):
        raise Error("The first carbohydrate share must be in (0, 1]")
    if not (0 <= new_carbohydrate <= 1):
        raise Error("The new carbohydrate share must be from 0 to 1")
    var sodium = sodium_change.to(GRAM64)
    if not (abs(sodium) <= 100):
        raise Error("A sodium change must be at most 100 g a day")
    var kilocalories = change.to(KILOCALORIE_PER_DAY)
    if not isfinite(kilocalories):
        raise Error("A change of energy intake must be finite")
    var h = step.to(DAY64)
    var days = end.to(DAY64)
    if not (h > 0 and h <= 1):
        raise Error("A step must be above 0 and at most 1 day")
    if not (days > 0 and days / h <= Float64(MAX_WEIGHT_STEPS)):
        raise Error("A weight simulation takes from 1 to 100000 steps")
    var body = _body(
        person, kilocalories, carbohydrate, new_carbohydrate, sodium * 1000.0
    )
    var steps = max(1, Int(floor(days / h + 0.5)))
    h = days / Float64(steps)
    var state = _State(body.lean, _GLYCOGEN, body.fluid, 0.0)
    var out = WeightHistory()
    for k in range(steps + 1):  # pragma: no branch
        out.times.append(Duration64(Float64(k) * h, DAY64))
        out.lean.append(state[0])
        out.fat.append(body.fat_at(state[0]))
        out.glycogen.append(state[1])
        out.fluid.append(state[2])
        var k1 = body.rate(state)
        var k2 = body.rate(state + 0.5 * h * k1)
        var k3 = body.rate(state + 0.5 * h * k2)
        var k4 = body.rate(state + h * k3)
        state += h / 6.0 * (k1 + 2.0 * k2 + 2.0 * k3 + k4)
    return out^
