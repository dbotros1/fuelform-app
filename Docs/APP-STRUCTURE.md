# App structure (build 10)

## Before

Five tabs: Today, Log, Workouts, Nutrition, Profile, plus one floating
add (+) button over every screen, including pushed screens such as
Exercise progress. It offered only food and weight, even on workout
screens. Log and Nutrition both held food actions. The weekly report,
weight trend, and progress photos sat in Profile among the settings.

## After

Four tabs, one job each.

| Tab | Holds | Add (+) button |
|---|---|---|
| Today | The day at a glance (deficit, intake, burn, protein, water, workouts), Progress card: weekly report, weight trend and measurements, progress photos | "Quick log": food (search, barcode, quick add), start a workout, add water, log weight |
| Food (was Nutrition) | Add food rows, one tap meals and recipes, the day's meals, library (custom foods, recipes, saved meals, copy yesterday) | "Add food": search, barcode, quick add, log by photo, add water. Never workouts |
| Workouts | Start rows, templates, build a plan, insights, exercise progress, history | "Add workout": start empty, repeat last, from a template, build a plan. Never food |
| Profile | Settings only: account, Pro, goal and targets, reminders, calorie burn sources, data, about | None |

The add button sits on tab root screens only, so it never appears
inside a pushed screen or a workout or food flow.

## What moved

- Log tab: removed. Its food rows moved to the top of Food; its one
  tap meals moved to Food; Log weight moved to Today's Quick log.
- Weekly report, weight trend and measurements, progress photos:
  Profile to Today (Progress card). The weekly report keeps its Pro
  gate.
- Log by photo: Food library section to Food's add rows and the Food
  add sheet.

No feature was removed. The paywall, free trial path, and Face ID
gate before subscribing are unchanged.
