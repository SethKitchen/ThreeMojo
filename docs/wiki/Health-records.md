# Health records

`extensions/health/` reads the records of an Apple Watch, an iPhone and the apps that write to the Health app. It turns them into days, nights and workouts. [Health advice](Health-advice) then joins them to the foods of [Nutrition and longevity](Nutrition-and-longevity).

The package holds functions and published numbers, and no data of a person. An export holds the health data of a person. Do not commit it, and do not commit a figure of it.

## Modules

| Module | What it gives |
|---|---|
| `apple_export` | `read_health_export`, `parse_health_export` and `HealthReader` |
| `records` | `HealthData`, `Sample`, `SleepSpan`, `Workout`, `DayRings` and `Source` |
| `signals` | `Signal` with 55 measurements, `signal_facts`, `find_signal` and `unit_change` |
| `instant` | `Day`, `Instant`, `calendar_day`, `parse_day` and `parse_instant` |
| `daily` | `daily_totals`, `daily_means`, `DayValues` and `unusual_days` |
| `sleep` | `nights`, `Night`, `mean_sleep` and `sleep_regularity` |
| `heart` | `HeartReserve`, `zone_times`, `training_impulse`, `load_ratio` and `fitness_percentile` |

## Get an export

1. Open the Health app on the iPhone.
2. Tap the picture of the profile.
3. Tap **Export All Health Data**.
4. Move the zip file to your computer. You do not have to extract it.

## Read an export

```mojo
from extensions.health.apple_export import read_health_export
from extensions.health.daily import daily_totals
from extensions.health.instant import calendar_day
from extensions.health.signals import STEPS

var data = read_health_export("assets/health/export.xml")
var steps = daily_totals(data, STEPS, data.source_order())
var first = calendar_day(2026, 2, 9)
var mean = steps.mean_between(first, first.plus(27))
if mean:
    print(mean.value(), "steps in a mean day")
print(data.refused, "records were not clear")
```

`assets/health/export.xml` is synthetic, and the person in it does not exist.

`read_health_export` takes the zip file of the iPhone, or the `export.xml` from it. From a zip file it expands only `export.xml`, and that needs memory for all its text. If the memory is too small, extract `export.xml` first.

`read_health_export` reads `export.xml` in parts of 4 MiB. It read a synthetic export of 263 MB, with 700,000 heart rates, in 0.6 seconds. Pass a list of signals to keep only those, such as `[STEPS, BODY_MASS]`. The sleep, the workouts and the rings are always there.

Every sample is in the unit of `signal_facts`. The reader changes miles, pounds, kilojoules, degrees Fahrenheit and millimoles of glucose into that unit.

The reader accepts the known faults of an export. Some versions of iOS write a DTD with errors, or an attribute twice. The reader leaves out a record that it cannot read, and counts it in `refused`. It raises an error when the file ends too soon.

## Fill the records from an app

An app that reads HealthKit does not need an export.

1. Create a `HealthData()`.
2. Add each device with `add_source(name, is_watch)`.
3. Find the signal of a HealthKit name with `find_signal`.
4. Find the change of unit with `unit_change(unit, signal_facts(signal).unit)`.
5. Add each sample with `add_sample`, and each stage of sleep with `add_sleep`.

All the functions on this page then work on these records.

## Add up a day

A watch and a phone count the same steps. The plain sum of both is too large: in the synthetic export it is 10,374 steps a day, and the true count is 7263.

`daily_totals(data, signal, order)` counts each time once. The order gives the best source first, and `source_order()` puts each watch before the phone. A sample counts only for the part of its time that no better source covers. So the phone fills the hours without the watch.

A sample that passes midnight is split between the two days. The day is that of the local clock in the record.

`daily_means` gives the mean of a signal such as the resting heart rate.

## Find an unusual day

`unusual_days(values)` compares each day with the 28 days before it. It uses the median, and the median absolute deviation as the spread. It reports a day that is 3 spreads or more away.

A high resting heart rate with a low variability can come with an illness, a short night, alcohol or hard training. The function says that a day is different, and not why. It is not a diagnosis.

## Measure the sleep

A night runs from 18:00 to 18:00, and has the date of its second day. `nights(data, order)` takes each night from one source: the best one that has sleep in it.

`sleep_regularity(nights)` gives the Sleep Regularity Index. It is 100 for the same sleep each day, and 0 for a random pattern. The studies compare the sleep every 30 seconds, and this code adds up the time exactly.

## Measure a workout

`HeartReserve(resting, highest)` holds the range of the heart rate. `maximal_heart_rate(age)` estimates the highest rate as 208 less 0.7 times the age. A measured rate is better.

| Zone | Share of the reserve | Example |
|---|---|---|
| `VERY_LIGHT` | below 30% | Standing |
| `LIGHT` | 30 to 39% | A slow walk |
| `MODERATE` | 40 to 59% | A brisk walk |
| `VIGOROUS` | 60 to 89% | A run |
| `NEAR_MAXIMAL` | 90% or more | A sprint |

`zone_times` gives the time in each zone. A reading counts until the next one, and for one minute at most. `moderate_time` counts a vigorous minute as two moderate ones, as the World Health Organization does.

`training_impulse` gives the load by the equation of Banister. `load_ratio` divides the load of the last week by that of the last four. It describes the training, and studies do not agree that it predicts an injury.

## Place the fitness

`fitness_percentile(sex, age, uptake)` places a VO2 max among adults of the same age and sex in the United States. `fitness_hazard` and `resting_rate_hazard` tell what a difference of the two markers goes with. Exercise changes both markers, so do not multiply these hazards by that of the exercise.

## Verification

- The totals of 35 days agree with pandas and NumPy to a relative 1e-9. The Python code gives each second of the record its own place, so it shares no method with the port.
- The means, the unusual day, the nights and the regularity agree with pandas and SciPy 1.18.1. The sleep crosses a change of the clock.
- The zones and the training impulse of ten runs agree with NumPy.
- Every 97th day from 1900 to 2199 comes back from its date.
- `tools/make_health.mojo` writes the synthetic export, and `assets/health/make_health.py` computes the values.

## Errors

| Case | Functions |
|---|---|
| A signal, a stage of sleep or a sex is not valid | `signal_facts`, `add_sample`, `add_sleep`, `training_impulse` |
| A text is not a date, or a year is not from 1900 to 2199 | `parse_day`, `parse_instant`, `calendar_day` |
| A file is not an export, or it ends too soon | `read_health_export`, `HealthReader.finish` |
| Two units measure different things | `unit_change` |
| A signal adds up and needs a total, or has a mean and no total | `daily_means`, `daily_totals` |
| An order names a source twice, or one that is not there | `daily_totals`, `nights` |
| An age, a heart rate or a VO2 max is out of range | `maximal_heart_rate`, `HeartReserve`, `fitness_percentile` |

## Limits

- The watch measures some things better than others. A review of 82 studies found that the heart rate is right to 0.3 beats in a minute on average. One reading can miss by 7. The energy is often wrong by more than 10 percent.
- The watch reads the VO2 max about 6 mL/(kg min) too low, in one study of 30 people.
- The day of a record follows the offset in the file. Check the days of a trip to another time zone.
- A day on which nobody wears the watch has few steps. `daily_totals` cannot tell this from a day of rest.
- The reader leaves out the electrocardiograms, the routes, the clinical records, the symptoms, the medications and the menstrual cycle.
- The zones and the impulse are for adults. A drug such as a beta blocker lowers the heart rate, and then the zones are wrong.

## References

- Lambe and others, "The accuracy of Apple Watch measurements: a living systematic review and meta-analysis", npj Digital Medicine 9:63, 2026.
- Choe and Kang, "Apple watch accuracy in monitoring health metrics: a systematic review and meta-analysis", Physiological Measurement 46, 2025.
- Lambe and others, "Investigating the accuracy of Apple Watch VO2 max measurements: A validation study", PLOS ONE 20, 2025.
- Phillips and others, "Irregular sleep/wake patterns are associated with poorer academic performance and delayed circadian and sleep/wake timing", Scientific Reports 7:3216, 2017.
- Tanaka, Monahan and Seals, "Age-predicted maximal heart rate revisited", Journal of the American College of Cardiology 37, 2001.
- Kaminsky, Arena and Myers, "Reference Standards for Cardiorespiratory Fitness Measured With Cardiopulmonary Exercise Testing", Mayo Clinic Proceedings 90, 2015.
- Kodama and others, "Cardiorespiratory fitness as a quantitative predictor of all-cause mortality and cardiovascular events in healthy men and women", JAMA 301, 2009. The port uses its abstract only.
- Zhang, Shen and Qi, "Resting heart rate and all-cause and cardiovascular mortality in the general population", CMAJ 188, 2016.
