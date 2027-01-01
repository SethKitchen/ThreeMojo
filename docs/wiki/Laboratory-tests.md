# Laboratory tests

`extensions/health/lab_tests.mojo` reads the values of a laboratory report, and tells which ones need a physician. One value is not a diagnosis, and this is not medical advice.

## Read a value of a report

```mojo
from extensions.health.lab_tests import (
    lab_finding,
    lab_level_name,
    lab_named,
    lab_value,
)
from extensions.humanoid.sex import FEMALE

var test = lab_named("LDL Cholesterol").value()
var value = lab_value(test, 4.3, "mmol/L")
var finding = lab_finding(test, value, FEMALE)
print(value, lab_level_name(finding.level), finding.note)
```

`lab_named` finds a test by the names that reports use. Case, spaces and marks do not count. `lab_value` converts the unit, and refuses a value that no living person has. The unit is then wrong.

`lab_finding` takes the range of the report as `low` and `high`. Use them, because laboratories differ. The limits of a guideline count before the range.

## Levels

| Level | Meaning |
|---|---|
| `LAB_USUAL` | In the usual range |
| `LAB_WATCH` | Outside of the usual range |
| `LAB_VISIT` | At a limit at which a guideline acts: see a physician |
| `LAB_URGENT` | At a level that can harm at once: get care today |

## Tests and limits

| Test | Unit | Watch | Physician | Today |
|---|---|---|---|---|
| Total cholesterol | mg/dL | above 200 | | |
| LDL cholesterol | mg/dL | above 100 | 160 or more | |
| HDL cholesterol | mg/dL | below 40, or 50 for women | | |
| Triglycerides | mg/dL | above 150 | 500 or more | 1000 or more |
| HbA1c | % | 5.7 to 6.4 | 6.5 or more | |
| Glucose after a fast | mg/dL | 100 to 125 | 126 or more | |
| Filtration (eGFR) | mL/min/1.73 m² | | below 60 | |
| Urine albumin | mg/g | | 30 or more | |
| Potassium | mmol/L | 5.1 to 5.4 | 5.5 or more, or below 3.5 | 6.0 or more, or below 2.5 |
| Sodium | mmol/L | 130 to 134, or above 145 | 125 to 129 | below 125 |

Creatinine, urea nitrogen, uric acid, ferritin and vitamin D have only a usual range. [Blood markers and diet](Blood-markers-and-diet) tells what moves them.

## Find the goal of LDL cholesterol

`ldl_goal(risk)` takes the risk of a heart attack or a stroke in 10 years. [Blood pressure and heart risk](Blood-pressure-and-heart-risk) gives this risk.

| Risk in 10 years | Goal, mg/dL |
|---|---|
| 10 percent or more | 70 |
| 3 to 9.9 percent | 100 |
| Below 3 percent | None |

The goals are for a person with no heart disease and an LDL cholesterol below 190 mg/dL.

## Errors

| Case | Functions |
|---|---|
| The test, the level or the sex is not valid | `lab_facts`, `lab_level_name`, `lab_finding` |
| The unit is not one of the test | `lab_value` |
| No living person has the value | `lab_value`, `lab_finding` |
| The risk is not from 0 to 1 | `ldl_goal` |

## Limits

- The limits are for adults who are not pregnant.
- Glucose counts only after a fast of 8 hours.
- The bands of potassium and sodium differ between countries.

## References

- National Institute of Diabetes and Digestive and Kidney Diseases, "Diabetes Tests & Diagnosis", with the limits of the American Diabetes Association.
- "2026 ACC/AHA Guideline on the Management of Dyslipidemia", Circulation, 2026.
- Kidney Disease: Improving Global Outcomes, "KDIGO 2024 Clinical Practice Guideline for the Evaluation and Management of Chronic Kidney Disease", 2024.
- StatPearls, "Hypokalemia" and "Hyponatremia".
- UK Kidney Association, "Management of Hyperkalaemia in Adults".
