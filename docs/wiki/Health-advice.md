# Health advice

Four modules of `extensions/health/` tell what to change first. They join the records of a watch and a scale to the foods of [Nutrition and longevity](Nutrition-and-longevity). Steps, exercise, sleep and food groups get one scale: the years of life that go with a change.

The years are those of a population, and they come from associations. They are not a forecast for one person, and not medical advice. A person with a disease must ask a physician before a change.

![The steps, heart rate, weight and sleep of a synthetic person, and the ten changes with the largest gain of life expectancy](out/health-report.png)

`examples/health_report.mojo` makes this picture from a synthetic export. The person does not exist. The blue dots are habits from the watch, and the orange dots are foods. Each line is a 95 percent interval. More steps come first here, then whole grains, legumes and nuts.

## Modules

| Module | What it gives |
|---|---|
| `habits` | `Habit`, `habit_facts`, `habit_hazard`, `Habits` and `habits_of` |
| `advice` | `advise`, `combined_gain` and `Advice` |
| `energy` | `measured_adult`, `weight_trend`, `intake_from_weight`, `goal_intake` and `measured_needs` |
| `food_log` | `full_log_days`, `logged_intakes`, `Intake` and `micronutrient_signal` |

[Health records](Health-records) has the modules that read the records.

## Rank the changes

```mojo
from extensions.health.advice import advise
from extensions.health.apple_export import read_health_export
from extensions.health.habits import habits_of
from extensions.health.instant import calendar_day
from extensions.humanoid.sex import MALE
from extensions.nutrition.foods import feasible_diet, typical_western_diet
from extensions.nutrition.life_table import us_life_table
from extensions.nutrition.longevity import ChangeModel
from units.si import Duration64, YEAR64

var data = read_health_export("assets/health/export.xml")
var last = calendar_day(2026, 3, 15)
var habits = habits_of(data, data.source_order(), last)
var goals = habits.toward_goals(Duration64(44, YEAR64))
for change in advise(
    us_life_table(MALE),
    44,
    habits,
    goals,
    typical_western_diet(),
    feasible_diet(),
    ChangeModel(),
    draws=400,
    seed=0x9E3779B97F4A7C15,
):
    print(change.name, change.now, change.goal, change.life.gain.to(YEAR64))
```

Give the last full day, and not the day of the export. `habits_of` uses the 28 days that end on it. A habit with too few days is not known, and `advise` leaves it out.

Pass `habits.toward_goals(age, 0.25)` to go a quarter of the way. A small change that lasts is better than a large one that does not.

Build the diet before from what the person eats. Start from `typical_western_diet()`, and use `with_intake` for each food group. The export has nutrients and no food groups, so a person or an app must give them.

## The habits

| Habit | Goal | The hazard at the goal | Source |
|---|---|---|---|
| Steps in a day | 10,000, and 8000 from the age of 60 | 0.49 and 0.55 of that at 3553 steps | 15 cohorts, 47,471 adults |
| Moderate exercise in a week | 300 minutes | 0.66 of that with none | 6 cohorts, 661,137 adults |
| Sleep in a night | 7.28 hours | 0.84 of that at 5.54 hours | 60,977 adults |
| Sleep regularity | 89.8 | 0.74 of that at 65.1 | 60,977 adults |

A minute of vigorous exercise counts as two. Pass a `HeartReserve` to `habits_of` to count the vigorous minutes of the workouts.

Between two points of a study, the hazard is a straight line. Outside them it stays the same. So no goal goes beyond what the studies saw. The package does not tell a person to sleep less. Long sleep has a higher hazard in some studies, but an illness can be the cause.

## The method

Each change has a hazard before it and after it. `change_interval` of `longevity` turns their ratio into years, with the same life table, delay and interval for habits and foods.

`combined_gain` gives the years of all the changes together. The hazards multiply, with three rules:

- Steps and exercise overlap, because a brisk walk counts in both. Only the stronger change counts.
- The study of sleep adjusts its two hazards for each other, so both count.
- Activity and diet act apart in a cohort of 346,627 adults, so both count.

One study checks the product. It follows 59,078 adults with a device on the wrist. The best third of sleep, exercise and diet had a hazard of 0.36 over the worst third, with an interval of 0.26 to 0.50. The product here is 0.51 for exercise and sleep time, and 0.26 with the feasible diet. So it is at the strong end of the interval. Use a `strength` below 1 in `ChangeModel` for a careful estimate.

## Find what a person eats

A food log misses meals. The weight does not:

```text
intake = (energy at rest + active energy + energy stored) / 0.9
```

1. Make the person with `measured_adult`, from the active energy of the watch.
2. Fit the weight with `weight_trend`. Use three weeks or more.
3. Call `intake_from_weight(person, trend, fat_mass(person))`.

The result has an interval of about 500 kcal up and down. Most of it is the error of the energy that the body uses. The change of the intake from one month to the next is more certain than its level, because this error stays the same.

`goal_intake(person, goal, time)` gives the energy of each day that reaches a goal weight. It follows the body with `simulate_weight`, so it knows that a lighter body uses less energy. It refuses a goal below a body mass index of 18.5, and an intake below 1000 kcal.

`measured_needs(person, energy, sweat)` gives the needs of the day. `plan_plate` of [Cell needs and digestion](Cell-needs-and-digestion) then finds the foods for them.

## Check a food log

`full_log_days` finds the days with a full log, from 800 kcal. `logged_intakes` gives the mean of each nutrient on those days, with its need and its limit. `is_short()` and `is_over()` tell which ones to change.

Many apps leave out a nutrient that they do not know. So a low number can be a gap in the log. Compare the energy of the log with `intake_from_weight` first.

## Verification

- The line through the weight agrees with `linregress` of SciPy 1.18.1, and the food log with pandas.
- The body weight model gains and loses weight at a known intake. `intake_from_weight` finds that intake to 90 kcal.
- `goal_intake` brings the model to the goal to 1 g.
- The hazards give the values of the studies at each of their groups.
- The gain of one change agrees with the life table to a relative 1e-12. So does the product of the combined gain.

## Errors

| Case | Functions |
|---|---|
| A habit or a sex is not valid | `habit_facts`, `habit_hazard`, `Habits`, `measured_adult` |
| A value of a habit, an age or a share is out of range | `habit_hazard`, `Habits.set_value`, `toward_goals` |
| A goal is underweight, too fast or too far away | `goal_intake` |
| An energy, a sweat or a fat mass is out of range | `measured_adult`, `measured_needs`, `intake_from_weight` |
| The days are not in order, or a count of days is too small | `weight_trend`, `full_log_days`, `logged_intakes`, `habits_of` |
| There are not 2 to 100000 draws | `advise`, `combined_gain` |

## Limits

- The studies watch groups of people. A person who is ill walks less, and this makes the steps look stronger than they are.
- The people of the studies wrote down their own exercise. A watch measures it in another way.
- The life table is that of the whole country. A person who already lives well gains less.
- The intervals take the error before and after a change as independent. This makes them wide for a small change of a habit.
- The hazards do not depend on the sex, a disease, smoking, alcohol, blood pressure or body weight. [Blood pressure and heart risk](Blood-pressure-and-heart-risk) has the blood pressure, smoking and diabetes.
- The needs of the micronutrients are those of a man from 31 to 50. A woman needs less of most of them, and more in a pregnancy.
- The energy equations are for adults. They have no growth, no pregnancy and no disease.

## References

- Paluch and others, "Daily steps and all-cause mortality: a meta-analysis of 15 international cohorts", Lancet Public Health 7, 2022.
- Arem and others, "Leisure time physical activity and mortality: a detailed pooled analysis of the dose-response relationship", JAMA Internal Medicine 175, 2015.
- Windred and others, "Sleep regularity is a stronger predictor of mortality risk than sleep duration: A prospective cohort study", Sleep 47, 2024. CC BY 4.0.
- Stamatakis and others, "Minimum and optimal combined variations in sleep, physical activity, and nutrition in relation to all-cause mortality risk", BMC Medicine 23:111, 2025.
- Ding and others, "Physical activity, diet quality and all-cause cardiovascular disease and cancer mortality", British Journal of Sports Medicine, 2022. It follows 346,627 adults.
- Bull and others, the guidelines of the World Health Organization on physical activity, British Journal of Sports Medicine 54, 2020.
- Sanghvi and others, on a method to measure changes of energy intake from the body weight, American Journal of Clinical Nutrition 102, 2015.
- Westerterp, "Diet induced thermogenesis", Nutrition & Metabolism 1:5, 2004.
- Jackson and others, on body fat from the body mass index, the sex and the age, International Journal of Obesity 26, 2002.
- Fadnes and others, "Estimating impact of food choices on life expectancy: A modeling study", PLOS Medicine 19(2), 2022.
