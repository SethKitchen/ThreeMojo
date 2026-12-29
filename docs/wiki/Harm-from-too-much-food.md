# Harm from too much food

`extensions/nutrition/harm.mojo` follows nine harms from a food to an organ. It gives the risk of a plate, and it shows how LDL cholesterol builds plaque in the arteries. The results are not medical advice.

![How an artery hides plaque, how LDL sets the risk, and nine harms from the food to the organ](out/too-much.png)

`examples/too_much.mojo` makes this picture. It compares a typical Western plate with the plate of the longest life. The LDL of 130 mg/dL is an example, and not a measured mean.

## The nine harms

| Too much of | Harm | Size | Proof |
|---|---|---|---|
| Saturated fat | Plaque in the arteries | 2.2 times the heart disease for 1 mmol/L more LDL for life | Genes, drug trials |
| Salt | Pressure and stroke | 23 percent more strokes for 5 g a day | Cohorts |
| Sweet drinks, processed and red meat | Type 2 diabetes | 21, 37 and 17 percent for 250 mL, 50 g and 100 g a day | Cohorts |
| Processed and red meat | Colon cancer | 17 and 12 percent for 50 g and 100 g a day | Cohorts |
| Sweet drinks | Fat in the liver | More liver fat after 16 days | Diet trials |
| Meat and seafood | Gout | 41 and 51 percent, most against least | Cohorts |
| Spinach | Kidney stones | 30 percent in men, at 8 servings a month | Cohorts |
| Omega-3 pills | Irregular heartbeat | 49 percent above 1 g a day | Supplement trials |
| Any food | Body fat | See [Nutrition and longevity](Nutrition-and-longevity) | Diet trials |

`harm_facts` gives the steps, the reaction, the organ and the finding of each. `Plate.overages()` lists the vitamins and minerals that are above their limit.

## How cholesterol becomes plaque

1. Saturated fat lowers the LDL receptors of the liver. So LDL stays in the blood.
2. LDL sticks in the wall of an artery and oxidizes.
3. White cells eat it, fill with fat and die. What stays is plaque.
4. The artery grows outward, so the blood still flows. This hides the plaque until it fills 40 percent.
5. After that, the artery closes. A clot on a torn plaque causes a heart attack or a stroke.

The cholesterol in food has a small effect. It adds 1.9 mg/dL of LDL for each 100 mg, and an egg has about 190 mg. Saturated fat has the larger effect on these plates: 28 of the 32 mg/dL come from the fats and the fiber.

## Find the risk of a plate

```mojo
from extensions.nutrition.foods import typical_western_diet
from extensions.nutrition.harm import (
    COLON_CANCER,
    TYPE_2_DIABETES,
    harm_risk,
    lifelong_heart_risk,
    plaque_growth,
)
from extensions.nutrition.needs import Exercise, day_needs
from extensions.nutrition.plate import plate_of_diet, western_foods
from units.si import Duration64, Mass64

var energy = day_needs(Exercise(1, Duration64(0), Mass64(0))).energy
var plate = plate_of_diet(typical_western_diet(), western_foods(), energy)
print("diabetes", harm_risk(TYPE_2_DIABETES, plate).value())
print("colon cancer", harm_risk(COLON_CANCER, plate).value())
print("heart, LDL 130 against 98", lifelong_heart_risk(130, 98))
print("plaque in a year, percent", plaque_growth(70))
```

`harm_risk` compares the plate with one that has none of the food. For salt, it compares with 1500 mg of sodium. It gives `None` when no study gives a factor for each portion.

## The long-life plate has two open questions

- Its 210 g of salmon a day have about 3 g of DHA. Trials of omega-3 pills above 1 g a day found more atrial fibrillation. No such trial used fish.
- Its 134 g of spinach pass the level of the studies of kidney stones. The model chose spinach for its vitamin A. A leaf with less oxalate, or a carrot, can take its place.

`passes_limit` finds both. The authors of the spinach study write that oxalate from food is not a major cause of stones.

## Verification

- The line of `plaque_growth` lies within 0.2 percent a year of each of the five trial arms.
- In 469 people with normal glucose and an LDL near 116 mg/dL, scans found 0.30 percent a year. The line gives 0.16.

## Errors

The functions raise `Error` in these cases:

- The harm, the proof or the food is not valid.
- The LDL is not from 20 to 400 mg/dL, or not from 35 to 120 for `plaque_growth`.
- The share of plaque is not from 0 to 1.

## Limits

- Cohort studies cannot prove a cause. People who eat much processed meat also differ in other ways.
- The model multiplies the risks of the foods. Real foods can overlap, so the product can be too high.
- `plaque_growth` comes from heart patients who took a statin. It does not say at what LDL plaque starts. Half of the healthy people of 45 in one study had plaque, at a normal LDL.
- The module does not draw plaque over a life, because the growth gets faster with age. No source gave a full curve.
- After 40 percent, the model stops the outward growth of the artery at once. Real arteries differ.
- The plates have no salt from a shaker. Real diets have more salt.
- Alcohol, mercury and trans fat are not in the list, because none of the 16 foods stands for them.

## References

- Ference and others, "Effect of long-term exposure to lower LDL cholesterol beginning early in life", Journal of the American College of Cardiology 60, 2012.
- Ference and others, "Low-density lipoproteins cause atherosclerotic cardiovascular disease", European Heart Journal 38, 2017.
- Glagov and others, "Compensatory enlargement of human atherosclerotic coronary arteries", New England Journal of Medicine 316, 1987.
- Nicholls and others, the GLAGOV trial, JAMA 316, 2016, and the SATURN trial, New England Journal of Medicine 365, 2011.
- Nissen and others, the ASTEROID trial, JAMA 295, 2006.
- Fernández-Friera and others, "Normal LDL-cholesterol levels are associated with subclinical atherosclerosis", Journal of the American College of Cardiology 70, 2017.
- "Rapid progression of coronary atherosclerosis across glycemic status", the PARADIGM registry, 2026, PMC13651027.
- Vincent and others, "Meta-regression analysis of the effects of dietary cholesterol intake on LDL and HDL cholesterol", American Journal of Clinical Nutrition 109, 2019.
- Strazzullo and others, "Salt intake, stroke, and cardiovascular disease", BMJ 339, 2009.
- Schwingshackl and others, "Food groups and risk of type 2 diabetes mellitus", European Journal of Epidemiology 32, 2017.
- Schwingshackl and others, "Food groups and risk of colorectal cancer", International Journal of Cancer 142, 2018.
- Sigala and others, "Consuming sucrose- or HFCS-sweetened beverages increases hepatic lipid", Journal of Clinical Endocrinology and Metabolism 106, 2021.
- Choi and others, "Purine-rich foods, dairy and protein intake, and the risk of gout in men", New England Journal of Medicine 350, 2004.
- Taylor and Curhan, "Oxalate intake and the risk for nephrolithiasis", Journal of the American Society of Nephrology 18, 2007.
- Gencer and others, "Effect of long-term marine omega-3 fatty acids supplementation on the risk of atrial fibrillation", Circulation 144, 2021.
