# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""The risk of a heart attack, a stroke or heart failure, by PREVENT.

- `RiskFactors` holds the blood test, the blood pressure and the history.
- `HeartEvent` names what the risk is of, and `RiskSpan` over how long.
- `heart_risk` gives the share of such people who have the event.

PREVENT is the model of the American Heart Association from 3.3 million adults
of the United States (Khan and others, Circulation 149, 2024). The guideline
of 2025 for high blood pressure uses it: from 7.5% in 10 years
(`DRUG_RISK`), a pressure of 130/80 mmHg or more calls for a drug too, and not
only for a change of habits. This is the base model, with no albumin, HbA1c or
address.

It is for people of 30 to 79 years who had no heart attack, stroke or heart
failure. It gives the share of a group. One person can differ. It is not
medical advice.
"""

from extensions.health.blood_pressure import MMHG64
from extensions.humanoid.sex import FEMALE, Sex
from std.math import exp
from units.si import Duration64, Pressure64, YEAR64

comptime HEART_EVENTS = 3
"""The number of kinds of event."""
comptime RISK_SPANS = 2
"""The number of spans of time."""
comptime DRUG_RISK = 0.075
"""The risk of cardiovascular disease in 10 years from which the guideline of
2025 advises a drug for a pressure of 130/80 mmHg or more."""
comptime _MMOL = 0.02586
comptime _TERMS = 24

# The coefficients of the base model: for 10 years and then 30 years, each
# event, the women and then the men. The terms are in the order of
# `_log_odds`.
comptime _TABLE = (
    "0.7939329 0.0305239 -0.1606857 -0.2394003 0.3600781 0.8667604 0.5360739"
    " 0 0 0.6045917 0.0433769 0.3151672 -0.1477655 -0.0663612 0.1197879"
    " -0.0819715 0.0306769 -0.0946348 -0.27057 -0.078715 0 -0.1637806"
    " -3.307728 0;"
    "0.7688528 0.0736174 -0.0954431 -0.4347345 0.3362658 0.7692857 0.4386871"
    " 0 0 0.5378979 0.0164827 0.288879 -0.1337349 -0.0475924 0.150273"
    " -0.0517874 0.0191169 -0.1049477 -0.2251948 -0.0895067 0 -0.1543702"
    " -3.031168 0;"
    "0.719883 0.1176967 -0.151185 -0.0835358 0.3592852 0.8348585 0.4831078"
    " 0 0 0.4864619 0.0397779 0.2265309 -0.0592374 -0.0395762 0.0844423"
    " -0.0567839 0.0325692 -0.1035985 -0.2417542 -0.0791142 0 -0.1671492"
    " -3.819975 0;"
    "0.7099847 0.1658663 -0.1144285 -0.2837212 0.3239977 0.7189597 0.3956973"
    " 0 0 0.3690075 0.0203619 0.2036522 -0.0865581 -0.0322916 0.114563"
    " -0.0300005 0.0232747 -0.0927024 -0.2018525 -0.0970527 0 -0.1217081"
    " -3.500655 0;"
    "0.8998235 0 0 -0.4559771 0.3576505 1.038346 0.583916 -0.0072294"
    " 0.2997706 0.7451638 0.0557087 0.3534442 0 -0.0981511 0 0 0 -0.0946663"
    " -0.3581041 -0.1159453 -0.003878 -0.1884289 -4.310409 0;"
    "0.8972642 0 0 -0.6811466 0.3634461 0.923776 0.5023736 -0.0485841"
    " 0.3726929 0.6926917 0.0251827 0.2980922 0 -0.0497731 0 0 0 -0.1289201"
    " -0.3040924 -0.1401688 0.0068126 -0.1797778 -3.946391 0;"
    "0.5503079 0.0409794 -0.1663306 -0.1628654 0.3299505 0.6793894 0.3196112"
    " 0 0 0.1857101 0.0553528 0.2894 -0.075688 -0.056367 0.1071019"
    " -0.0751438 0.0301786 -0.0998776 -0.3206166 -0.1607862 0 -0.1450788"
    " -1.318827 -0.0928369;"
    "0.4627309 0.0836088 -0.1029824 -0.2140352 0.2904325 0.5331276 0.2141914"
    " 0 0 0.1155556 0.0603775 0.232714 -0.0272112 -0.0384488 0.134192"
    " -0.0511759 0.0165865 -0.1101437 -0.2585943 -0.1566406 0 -0.1166776"
    " -1.148204 -0.0984281;"
    "0.4669202 0.1256901 -0.1542255 -0.0018093 0.322949 0.6296707 0.268292"
    " 0 0 0.100106 0.0499663 0.1875292 0.0152476 -0.0276123 0.0736147"
    " -0.0521962 0.0316918 -0.1046101 -0.2727793 -0.1530907 0 -0.1299149"
    " -1.974074 -0.0893118;"
    "0.3994099 0.1744643 -0.120203 -0.0665117 0.2753037 0.4790257 0.1782635"
    " 0 0 -0.0218789 0.0602553 0.1421182 0.0135996 -0.0218265 0.1013148"
    " -0.0312619 0.020673 -0.0920935 -0.2159947 -0.1548811 0 -0.0712547"
    " -1.736444 -0.0937484;"
    "0.6254374 0 0 -0.3919241 0.3142295 0.8330787 0.3438651 0.0594874"
    " 0.2525536 0.2981642 0.0667159 0.333921 0 -0.0893177 0 0 0 -0.0974299"
    " -0.404855 -0.1982991 -0.0035619 -0.1564215 -2.205379 -0.0983038;"
    "0.5681541 0 0 -0.4761564 0.30324 0.6840338 0.2656273 0.0833107 0.26999"
    " 0.2541805 0.0638923 0.2583631 0 -0.0391938 0 0 0 -0.1269124"
    " -0.3273572 -0.2043019 -0.0182831 -0.1342618 -1.95751 -0.1048388"
)


@fieldwise_init
struct HeartEvent(Equatable, ImplicitlyCopyable, Writable):
    """What a risk is of."""

    var value: Int
    """The number of the event, from 0 to 2."""

    def is_valid(self) -> Bool:
        """Return True if this names an event.

        Returns:
            Whether the value is from 0 to 2.
        """
        return 0 <= self.value < HEART_EVENTS


comptime ANY_HEART_EVENT = HeartEvent(0)
"""Cardiovascular disease: one of the two below."""
comptime ATTACK_OR_STROKE = HeartEvent(1)
"""Atherosclerotic disease: a heart attack, a stroke or a death of them."""
comptime HEART_FAILURE = HeartEvent(2)
"""Heart failure."""


@fieldwise_init
struct RiskSpan(Equatable, ImplicitlyCopyable, Writable):
    """Over how long a risk is."""

    var value: Int
    """The number of the span, 0 or 1."""

    def is_valid(self) -> Bool:
        """Return True if this names a span.

        Returns:
            Whether the value is 0 or 1.
        """
        return 0 <= self.value < RISK_SPANS


comptime TEN_YEARS = RiskSpan(0)
"""The next 10 years, for an age from 30 to 79."""
comptime THIRTY_YEARS = RiskSpan(1)
"""The next 30 years, for an age from 30 to 59."""


def _require_from(
    value: Float64, low: Float64, high: Float64, name: String
) raises:
    """Refuse a value outside the range of the model."""
    if not (low <= value <= high):
        raise Error("PREVENT needs ", name, " from ", low, " to ", high)


struct RiskFactors(ImplicitlyCopyable, Movable):
    """What the risk of a person depends on."""

    var sex: Sex
    """The sex."""
    var age: Duration64
    """The age."""
    var cholesterol: Float64
    """The total cholesterol, in mg/dL."""
    var hdl: Float64
    """The HDL cholesterol, in mg/dL."""
    var systolic: Pressure64
    """The systolic blood pressure."""
    var body_mass_index: Float64
    """The body mass index, in kg/m²."""
    var filtration: Float64
    """The filtration rate of the kidneys, in mL in a minute. See
    `filtration_rate` of `extensions.nutrition.blood`."""
    var diabetes: Bool
    """Whether the person has diabetes."""
    var smoker: Bool
    """Whether the person smokes now."""
    var pressure_drug: Bool
    """Whether the person takes a drug for the blood pressure."""
    var statin: Bool
    """Whether the person takes a statin."""

    def __init__(
        out self,
        sex: Sex,
        age: Duration64,
        *,
        cholesterol: Float64,
        hdl: Float64,
        systolic: Pressure64,
        body_mass_index: Float64,
        filtration: Float64,
        diabetes: Bool = False,
        smoker: Bool = False,
        pressure_drug: Bool = False,
        statin: Bool = False,
    ) raises:
        """Keep the factors of a person.

        Args:
            sex: The sex.
            age: The age, from 30 to less than 80 years.
            cholesterol: The total cholesterol, from 130 to 320 mg/dL.
            hdl: The HDL cholesterol, from 20 to 100 mg/dL.
            systolic: The systolic blood pressure, from 90 to 200 mmHg.
            body_mass_index: From 18.5 to less than 40 kg/m².
            filtration: The filtration rate, from 15 to 150 mL in a minute.
            diabetes: Whether the person has diabetes.
            smoker: Whether the person smokes now.
            pressure_drug: Whether the person takes a drug for the pressure.
            statin: Whether the person takes a statin.

        Raises:
            Error: If the sex is not valid, or a number is outside the range
                of the people of the model.
        """
        if not sex.is_valid():
            raise Error("PREVENT needs a valid sex")
        _require_from(age.to(YEAR64), 30, 79.999, "an age")
        _require_from(cholesterol, 130, 320, "a total cholesterol")
        _require_from(hdl, 20, 100, "an HDL cholesterol")
        _require_from(systolic.to(MMHG64), 90, 200, "a systolic pressure")
        _require_from(body_mass_index, 18.5, 39.999, "a body mass index")
        _require_from(filtration, 15, 150, "a filtration rate")
        self.sex = sex
        self.age = age
        self.cholesterol = cholesterol
        self.hdl = hdl
        self.systolic = systolic
        self.body_mass_index = body_mass_index
        self.filtration = filtration
        self.diabetes = diabetes
        self.smoker = smoker
        self.pressure_drug = pressure_drug
        self.statin = statin


def _log_odds(person: RiskFactors, row: List[Float64]) -> Float64:
    """Return the sum of the terms of the model."""
    var age = (person.age.to(YEAR64) - 55) / 10
    var other = (person.cholesterol - person.hdl) * _MMOL - 3.5
    var hdl = (person.hdl * _MMOL - 1.3) / 0.3
    var pressure = person.systolic.to(MMHG64)
    var low_pressure = (min(pressure, 110.0) - 110) / 20
    var high_pressure = (max(pressure, 110.0) - 130) / 20
    var low_index = (min(person.body_mass_index, 30.0) - 25) / 5
    var high_index = (max(person.body_mass_index, 30.0) - 30) / 5
    var low_filtration = (min(person.filtration, 60.0) - 60) / -15
    var high_filtration = (max(person.filtration, 60.0) - 90) / -15
    var diabetes = Float64(Int(person.diabetes))
    var smoker = Float64(Int(person.smoker))
    var drug = Float64(Int(person.pressure_drug))
    var statin = Float64(Int(person.statin))
    var terms: List[Float64] = [
        age,
        other,
        hdl,
        low_pressure,
        high_pressure,
        diabetes,
        smoker,
        low_index,
        high_index,
        low_filtration,
        high_filtration,
        drug,
        statin,
        drug * high_pressure,
        statin * other,
        age * other,
        age * hdl,
        age * high_pressure,
        age * diabetes,
        age * smoker,
        age * high_index,
        age * low_filtration,
        1,
        age * age,
    ]
    var total = 0.0
    for k in range(_TERMS):  # pragma: no branch
        total += terms[k] * row[k]
    return total


def heart_risk(
    person: RiskFactors, event: HeartEvent, span: RiskSpan
) raises -> Float64:
    """Return the share of people with these factors who have an event.

    Args:
        person: The factors.
        event: What the risk is of.
        span: Over how long.

    Returns:
        The risk, from 0 to 1.

    Raises:
        Error: If the event or the span is not valid, or the person is 60 or
            older and the span is 30 years.
    """
    if not event.is_valid():
        raise Error("A heart event must be one of the 3 events")
    if not span.is_valid():
        raise Error("A risk must be over 10 or 30 years")
    if span == THIRTY_YEARS and person.age.to(YEAR64) >= 60:
        raise Error("A risk over 30 years needs an age below 60")
    var at = 2 * (HEART_EVENTS * span.value + event.value)
    at += 0 if person.sex == FEMALE else 1
    var row = List[Float64]()
    for word in String(_TABLE).split(";")[at].split(" "):  # pragma: no branch
        row.append(atof(word))
    var odds = exp(_log_odds(person, row))
    return odds / (1 + odds)
