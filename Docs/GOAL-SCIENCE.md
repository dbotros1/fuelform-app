# Goal science: the rules FuelForm's targets and plans follow

General fitness guidance only. FuelForm does not diagnose or treat
anything, and no screen gives medical advice. Every rule below was
checked against published sources on Dec 6, 2026 (sources at the end).
Code: `FuelForm/Core/NutritionMath.swift` (targets, limits) and
`PlanBuilder` in `FuelForm/Views/WorkoutViews.swift` (workouts).

## Maintenance (the starting point for every goal)

Mifflin St Jeor resting burn times a standard activity multiplier.
The adaptive targets feature then corrects this from the user's own
intake and weight trend (at most 150 kcal per week).

## Losing fat

| Rule | Value in the app | Evidence |
|---|---|---|
| Fastest planned pace | 1% of body weight per week (`maxLossFractionPerWeek`) | Helms 2014: 0.5 to 1% per week best preserves muscle |
| Calorie floor | 1,200 kcal, or 1,500 kcal for men (`calorieFloor`) | NHLBI weight loss ranges: 1,000 to 1,200 women, 1,200 to 1,600 men; under 800 needs medical supervision |
| Protein | 2.2 g per kg of reference weight | ISSN 2017: 1.4 to 2.0 g/kg for most exercisers, higher (2.3 to 3.1 g/kg lean mass, Helms 2014) to keep muscle in a deficit |
| Training | Same heavy loading as other goals (compound 8 reps, accessory 12) | Helms 2014: keep training stimulus to keep muscle while dieting |

The floor also applies to a typed custom calorie target and to the
adaptive target. A pace faster than the cap is not refused: the
targets use the capped pace and the Goal screen says so.

## Building muscle

| Rule | Value in the app | Evidence |
|---|---|---|
| Fastest planned gain | 0.5% of body weight per week (`maxGainFractionPerWeek`) | Iraki 2019: a 10 to 20% surplus aiming for 0.25 to 0.5% of body weight per week (novice and intermediate); advanced lifters lower |
| Surplus | Planned pace times 7,700 kcal per kg, spread over the week | Energy balance; small surplus limits fat gain |
| Protein | 2.0 g/kg | Morton 2018: gains plateau around 1.6 g/kg/day; Iraki 2019: 1.6 to 2.2 g/kg/day |
| Training | Compound 6 reps, accessory 10 | Muscle grows across a wide rep range near failure; heavier compound work favors strength |

## Recomposition (lose fat and build muscle together)

| Rule | Value in the app | Evidence |
|---|---|---|
| Calories | 10% below maintenance (`recompDeficitFraction`) | Barakat 2020: recomposition happens in trained and untrained people with resistance training, high protein, and maintenance to a modest deficit |
| Protein | 2.2 g/kg | Same deficit protein reasoning as fat loss |
| Calorie floor | Same as fat loss | |

## Maintaining

Calories at maintenance, protein 1.8 g/kg (inside the ISSN range).

## Protein reference weight

Above a body mass index of 30, protein per kg of total weight
overshoots, because much of the extra weight is fat. The app scales
protein on the weight at BMI 30 instead
(`proteinReferenceWeightKg`). This is a practical choice in the
spirit of lean mass based targets (Helms 2014), not a figure from a
single study.

## Generated workouts (the plan builder)

- Resistance training with progressive overload in every plan
  (ACSM 2009: progressive overload, specificity, and variation are
  the core principles). The plan shows how to progress: a rep target
  per exercise, stop each set with one to three reps in reserve, add
  the smallest weight step once every set reaches the target. During
  a workout, the in-workout tip suggests the next step from last
  time (5 lb or 2.5 kg, in the user's unit).
- Each muscle trained about twice a week or more at every schedule:
  2 days full body, 3 days full body (changed from push, pull, legs,
  which trained each muscle once a week), 4 days upper and lower,
  5 days push, pull, legs, upper, lower, 6 days push, pull, legs
  twice. Schoenfeld 2016: twice a week beats once a week for growth
  at equal volume; a 2018 analysis found weekly volume matters more
  than frequency, so spreading volume this way also raises it.
- Weekly volume rises with experience (more exercises and sets),
  toward the 10 or more weekly sets per muscle linked to more growth
  (Schoenfeld dose response meta analysis, 2017).

## The nutrition plan and the workouts agree

The plan builder builds both halves from the same goal: the same
`NutritionMath.dailyTargets` the Today screen uses (pace capped as
above), and the rep targets and progression note for that goal.

## Sources

- Helms, Aragon, Fitschen 2014, J Int Soc Sports Nutr 11:20,
  natural bodybuilding contest preparation:
  https://pmc.ncbi.nlm.nih.gov/articles/PMC4033492
- Jäger et al. 2017, ISSN position stand, protein and exercise:
  https://pubmed.ncbi.nlm.nih.gov/28642676/
- Morton et al. 2018, Br J Sports Med, protein supplementation and
  resistance training meta analysis: https://pubmed.ncbi.nlm.nih.gov/28698222/
- Iraki, Fitschen, Espinar, Helms 2019, Sports 7(7):154, off season
  nutrition: https://pubmed.ncbi.nlm.nih.gov/31247944/
- Barakat et al. 2020, Strength Cond J 42(5):7 to 21, body
  recomposition: https://lida.sport-iat.de/ta/Record/4066252?lng=en
- NHLBI Obesity Education Initiative, calorie ranges for safe weight
  loss (archived consumer page):
  https://webarchive.library.unt.edu/eot2008/20090508185816mp_/http:/www.nhlbi.nih.gov/health/dci/Diseases/obe/obe_treatments.html
- ACSM 2009 position stand, progression models in resistance
  training: https://pubmed.ncbi.nlm.nih.gov/19204579/
- Schoenfeld, Ogborn, Krieger 2016, Sports Med, training frequency:
  https://pubmed.ncbi.nlm.nih.gov/27102172/
- Schoenfeld, Ogborn, Krieger 2017, J Sports Sci, weekly volume dose
  response (PDF via ResearchGate):
  https://researchgate.net/profile/Brad-Schoenfeld/publication/305455324
