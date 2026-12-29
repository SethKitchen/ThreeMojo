# Blood markers and diet

`extensions/nutrition/blood.mojo` tells why a marker is in the blood, and how a change of diet moves it. It has ten markers of a usual blood test. Each one has a reaction, a reason and a basis. The predictions are means of groups, and one person can differ. They are not medical advice.

![Ten blood markers with their reactions, their reasons, and the levels before and after a new diet](out/blood-markers.png)

`examples/blood_markers.mojo` makes this picture for an example person. The old diet is a typical Western plate. The new diet is the plate that meets the needs of the cells, from [Cell needs and digestion](Cell-needs-and-digestion).

## Use other readings

1. Write a text file with one marker on each line, such as `ldl 130`.
2. Run the example with the file as the second argument.

```sh
mojo run --num-threads 1 -I . examples/blood_markers.mojo out/mine.png readings.txt
```

The keys are `ldl`, `hdl`, `triglycerides`, `hba1c`, `bun`, `urate`, `creatinine`, `ferritin`, `vitamin_d` and `sodium`. The program reads the file and sends nothing. Do not commit the file, because it holds health data.

## Predict a change

```mojo
from extensions.nutrition.blood import DietShift, LDL, Reading, predict
from extensions.nutrition.foods import GRAM64
from units.si import Mass64

var shift = DietShift(
    saturated=-5, polyunsaturated=5, soluble_fiber=Mass64(5, GRAM64)
)
var after = predict(Reading(LDL, 140), shift)
if after:
    print(after.value().level, "mg/dL")
```

`shift_between(before, after)` finds the `DietShift` between two plates of foods.

## The markers

| Marker | How the diet moves it | Basis |
|---|---|---|
| LDL, HDL, triglycerides | The kinds of fat, soluble fiber and omega-3 fat | Diet trials |
| Uric acid | The DASH diet lowers it, and most when it is high | Diet trials |
| 25-OH vitamin D | 10 µg a day adds 2.8 ng/mL | Diet trials |
| Urea nitrogen | The nitrogen of the protein, less what the kidneys clear | Mass balance |
| Ferritin | 8 mg of stored iron adds 1 ng/mL | Mass balance |
| HbA1c, creatinine, sodium | No equation fits a healthy person | No equation |

`predict` gives nothing for a marker with no equation. `mean_glucose` turns HbA1c into the mean glucose. `filtration_rate` gives the rate of the kidneys from creatinine.

## Verification

- The lipids agree with the equations of Mensink and Brown to 0.001 mg/dL.
- The urea agrees with its balance, and a change of protein gives the same level as the new protein alone.
- An HbA1c of 7 percent gives a mean glucose of 154 mg/dL, as in the study.

## Errors

| Case | Functions |
|---|---|
| A marker, a basis or a sex is not valid | `Reading`, `basis_name`, `marker_facts` |
| A level is not finite and above 0 | `Reading` |
| A change is larger than the trials support | `DietShift` |
| Two plates differ in energy by more than 5 percent | `shift_between` |
| The change takes a level to 0 or below | `predict` |

## Limits

- The usual ranges differ between laboratories. Use the range on the report.
- The model holds body weight steady. A loss of weight also lowers triglycerides, HbA1c and uric acid.
- The database does not split fiber, so `shift_between` counts a quarter of it as soluble.
- `shift_between` leaves out iron, because the gut sets how much it takes in.
- A change past the range of the trials stops at the end of that range.
- Medicines, disease, sleep and sunlight are not in the model.

## References

- Mensink and others, "Effects of dietary fatty acids and carbohydrates", American Journal of Clinical Nutrition 77, 2003.
- Brown and others, "Cholesterol-lowering effects of dietary fiber: a meta-analysis", American Journal of Clinical Nutrition 69, 1999.
- Maroni and others, "A method for estimating nitrogen intake of patients with chronic renal failure", Kidney International 27, 1985.
- Heaney and others, "Human serum 25-hydroxycholecalciferol response to extended oral dosing with cholecalciferol", American Journal of Clinical Nutrition 77, 2003.
- Nathan and others, "Translating the A1C assay into estimated average glucose values", Diabetes Care 31, 2008.
- Inker and others, "New creatinine- and cystatin C-based equations to estimate GFR without race", New England Journal of Medicine 385, 2021.
