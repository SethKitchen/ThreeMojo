# Blood pressure and heart risk

Three modules tell how high a blood pressure is, how much each change lowers it, and what the heart risk is. They join the cuff at home and the blood test to the foods of [Nutrition and longevity](Nutrition-and-longevity).

The numbers are the means of groups of people in trials and cohorts. They are not a forecast for one person, and not medical advice. A person who takes a drug must not change it without a physician.

## Modules

| Module | What it gives |
|---|---|
| `extensions/health/blood_pressure.mojo` | `BloodPressure`, `pressure_level`, `home_pressure`, a drop for each change, and `together` |
| `extensions/health/heart_risk.mojo` | `RiskFactors` and `heart_risk`, the PREVENT model |
| `extensions/nutrition/dash.mojo` | `DashIntake`, `dash_parts` and `dash_score` |

[Health records](Health-records) reads the readings from the Health app. [Health advice](Health-advice) ranks habits and foods by years of life.

## Find the level of a blood pressure

```mojo
from extensions.health.apple_export import read_health_export
from extensions.health.blood_pressure import (
    MMHG64,
    home_pressure,
    level_name,
    pressure_level,
)
from extensions.health.instant import calendar_day

var data = read_health_export("export.xml")
var last = calendar_day(2026, 3, 15)
var week = home_pressure(data, last.plus(-6), last)
if week and week.value().is_enough():
    var mean = week.value().pressure
    print(mean.systolic.to(MMHG64), level_name(pressure_level(mean)))
```

Measure two times in the morning and two times in the evening, for 7 days. `home_pressure` leaves out the first day, because its readings are often high. `is_enough()` needs 3 days, and two readings for each day of the mean.

| Level | Systolic, mmHg | | Diastolic, mmHg |
|---|---|---|---|
| `NORMAL_PRESSURE` | below 120 | and | below 80 |
| `ELEVATED_PRESSURE` | 120 to 129 | and | below 80 |
| `STAGE_ONE` | 130 to 139 | or | 80 to 89 |
| `STAGE_TWO` | 140 or more | or | 90 or more |
| `SEVERE_PRESSURE` | above 180 | or | above 120 |

A severe pressure needs care at once. With chest pain, short breath, weakness, or a change of speech or sight, call an ambulance.

## See what each change does

| Function | The change | Systolic and diastolic drop, mmHg | Trials |
|---|---|---|---|
| `weight_drop` | 1 kg less body weight | 1.05 and 0.92 | 25 |
| `sodium_drop` | 2.3 g less sodium in a day | 6.50 and 3.00 with hypertension, 2.30 and 0.80 without it | 85 |
| `potassium_drop` | 1.2 g more potassium in a day | 5.32 and 3.10 with hypertension, 0 without it | 22 |
| `dash_drop` | The mean diet to the full DASH diet | 3.2 and 2.5 | 30 |
| `training_drop` | Brisk walks or runs | 4.49 and 2.53 | 270 for the five kinds |
| | Weights | 4.55 and 3.04 | |
| | Both | 6.04 and 2.54 | |
| | Hard intervals | 4.08 and 2.50 | |
| | Isometric holds, such as a wall sit | 8.24 and 4.00 | |
| `alcohol_drop` | Six drinks in a day to about three | 5.50 and 3.97 | 36 |

Two drinks in a day or fewer give no drop in the trials of alcohol.

**More potassium is not safe for all people.** A weak kidney keeps it in the blood. ACE inhibitors, ARBs and potassium-sparing diuretics do this too. Ask a physician first.

`together` adds the drops and stops at 12.7 and 6.1 mmHg. This is what the ENCORE trial saw for DASH, training and weight loss at the same time, above the people with no change.

The DASH score holds the sodium and the potassium. So do not add `dash_drop` to `sodium_drop` or `potassium_drop`.

## Rate a diet against DASH

`dash_score` gives a point for each of nine nutrients at its target, and half a point at the intermediate target. `dash_parts` tells which ones to change.

| Nutrient | Target | Intermediate target |
|---|---|---|
| Saturated fat, percent of energy | 6 | 11 |
| Fat, percent of energy | 27 | 32 |
| Protein, percent of energy | 18 | 16.5 |
| Cholesterol, mg for 1000 kcal | 71.4 | 107.1 |
| Fiber, g for 1000 kcal | 14.8 | 9.5 |
| Magnesium, mg for 1000 kcal | 238 | 158 |
| Calcium, mg for 1000 kcal | 590 | 402 |
| Potassium, mg for 1000 kcal | 2238 | 1534 |
| Sodium, mg for 1000 kcal | 1143 | 1286 |

4.5 points or more count as in accord with DASH. Adults of the United States with hypertension had 2.92 points on average.

## Find the heart risk

```mojo
from extensions.health.blood_pressure import MMHG64
from extensions.health.heart_risk import (
    ANY_HEART_EVENT,
    DRUG_RISK,
    RiskFactors,
    TEN_YEARS,
    heart_risk,
)
from extensions.humanoid.sex import FEMALE
from units.si import Duration64, Pressure64, YEAR64

var person = RiskFactors(
    FEMALE,
    Duration64(52, YEAR64),
    cholesterol=210,
    hdl=55,
    systolic=Pressure64(136, MMHG64),
    body_mass_index=27.5,
    filtration=92,
)
var risk = heart_risk(person, ANY_HEART_EVENT, TEN_YEARS)
print(risk, risk >= DRUG_RISK)
```

`heart_risk` is the base model of PREVENT, from 3.3 million adults. It has three events and two spans:

| Event | What it holds |
|---|---|
| `ANY_HEART_EVENT` | One of the two below |
| `ATTACK_OR_STROKE` | A heart attack, a stroke or a death of them |
| `HEART_FAILURE` | Heart failure |

`TEN_YEARS` is for an age from 30 to 79, and `THIRTY_YEARS` for an age from 30 to 59. `filtration_rate` of [Blood markers and diet](Blood-markers-and-diet) gives the filtration from the creatinine.

The guideline of 2025 tells when to add a drug to the change of habits:

| Blood pressure, mmHg | Risk in 10 years | Advice |
|---|---|---|
| 140/90 or more | Any | A drug now |
| 130/80 or more | 7.5 percent or more (`DRUG_RISK`) | A drug now |
| 130/80 or more | Any, with diabetes, a kidney disease or an earlier heart disease | A drug now |
| 130/80 or more | Below 7.5 percent | New habits for 3 to 6 months, and then a drug if it stays |

To see what a change is worth, call `heart_risk` two times: with the systolic pressure now, and with the pressure after `together`.

## Verification

- The risks agree with 18 results of the PREVENT calculator of the American Heart Association, to its one decimal of a percent.
- The 243 coefficients are the same in two separate ports, pyprevent 0.1.7 and cvd-risk 2.1.2. Their exponentials are the hazard ratios of Table 2 of the article.
- The diet of the DASH trial has the full score.
- Each drop gives the value of its study.

## Errors

| Case | Functions |
|---|---|
| A level, a training, an event, a span or a sex is not valid | `level_name`, `training_drop`, `heart_risk`, `RiskFactors` |
| A pressure is out of range, or the diastolic is not below the systolic | `BloodPressure`, `home_pressure` |
| A change is negative or not finite | The functions of the drops |
| A factor is outside the range of the people of PREVENT | `RiskFactors` |
| The person is 60 or older and the span is 30 years | `heart_risk` |
| The diet has no energy, or a nutrient is negative | `dash_parts`, `dash_score` |

## Limits

- The drops are means. One person can have more, less or none.
- `dash_drop` goes in proportion to the score. The trials do not test this.
- `training_drop` is for a person who had no such training before.
- PREVENT is for people with no heart attack, stroke or heart failure before. It refuses a body mass index of 40 or more, and a total cholesterol below 130 mg/dL.
- PREVENT comes from people of the United States. It does not know the family history.

## References

- Jones and others, "2025 Guideline for the Prevention, Detection, Evaluation and Management of High Blood Pressure in Adults", Hypertension 82, 2025.
- Khan and others, "Development and Validation of the American Heart Association's PREVENT Equations", Circulation 149, 2024.
- Neter and others, "Influence of weight reduction on blood pressure", Hypertension 42, 2003.
- Filippini and others, "Blood Pressure Effects of Sodium Reduction", Circulation 143, 2021.
- Aburto and others, "Effect of increased potassium intake on cardiovascular risk factors and disease", BMJ 346, 2013.
- Filippini and others, "Potassium Intake and Blood Pressure", Journal of the American Heart Association 9, 2020.
- Filippou and others, "Dietary Approaches to Stop Hypertension (DASH) Diet and Blood Pressure Reduction", Advances in Nutrition 11, 2020.
- Mellen and others, "Deteriorating dietary habits among adults with hypertension", Archives of Internal Medicine 168, 2008.
- Edwards and others, "Exercise training and resting blood pressure", British Journal of Sports Medicine 57, 2023.
- Roerecke and others, "The effect of a reduction in alcohol consumption on blood pressure", Lancet Public Health 2, 2017.
- Blumenthal and others, "Effects of the DASH diet alone and in combination with exercise and weight loss", Archives of Internal Medicine 170, 2010.
- Shimbo and others, "Role of Ambulatory and Home Blood Pressure Monitoring in Clinical Practice", Annals of Internal Medicine 163, 2015.
