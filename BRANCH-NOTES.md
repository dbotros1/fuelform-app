# Branch notes — Agent 3 (zero-glitch readiness gauntlet)

Base: GitHub main `d204860c830d` (b4fce3d + 7 pushed readiness commits).
All work is in this directory only. Nothing was pushed.

## Files the lead MUST register in the Xcode project (project.pbxproj)

None of the salvaged files or the new Readiness files are in
`project.pbxproj` yet (verified: 0 references each). The base code
at d204860 **does not compile without the salvaged app files** —
FuelFormApp.swift calls `CrashDiagnosticsSubscriber.register()`,
LogView.swift uses `EntryDraftStore`, and ProfileViews.swift calls
`AccountWipe.wipeAll(...)` and links `LegalDocumentView`. Register:

App target (FuelForm):
- `FuelForm/Core/AccountWipe.swift`
- `FuelForm/Core/CrashDiagnostics.swift`
- `FuelForm/Core/EntryDraftStore.swift`
- `FuelForm/Views/LegalViews.swift`
- `FuelForm/PrivacyPolicy.md` (Resources — loaded at runtime by LegalDocument)
- `FuelForm/TermsOfUse.md` (Resources — loaded at runtime by LegalDocument)

Unit test target (FuelFormTests):
- `FuelFormTests/DayOneReadinessTests.swift` (salvaged)
- `FuelFormTests/ReadinessInputTests.swift` (new)
- `FuelFormTests/ReadinessDataTests.swift` (new)
- `FuelFormTests/ReadinessPerformanceTests.swift` (new)
- `FuelFormTests/ReadinessPlaceholderSweepTests.swift` (new)

UI test target (FuelFormUITests):
- `FuelFormUITests/FirstRunUITests.swift` (salvaged)
- `FuelFormUITests/AccessibilityUITests.swift` (salvaged)
- `FuelFormUITests/PerformanceUITests.swift` (salvaged)
- `FuelFormUITests/ReadinessUITests.swift` (new)

## Compatibility note (resolved, not a bug)

A salvaged test calls `AppState.syncWhoop(days:api:)`. The base
code at d204860 already contains that seam
(`FuelForm/Core/AppState+Energy.swift`, internal
`func syncWhoop(days: Int, api: WhoopAPI) async` alongside the
public `syncWhoop(days:)`), so the salvaged suite compiles against
the real API as written. No Whoop file was touched (frozen) and no
test was adjusted.

## Items for the lead to verify in CI (not confirmed bugs)

- **R-1 — negative workout weights.** `ReadinessInputTests
  .testNegativeWorkoutWeightNeverProducesANonPositiveSet` asserts
  no stored set weight is ≤ 0 for the text "bench -50x8". Source
  review says the parser explicitly rejects matches that are the
  tail of a negative number and guards `weightKg > 0`, so this is
  expected green. If CI shows it red, the parser regressed and it
  is a real bug in `FuelForm/Core/WorkoutParser.swift`
  (`parseStrengthSets`), not a test problem.
- **R-2 — widget snapshot suite on unsigned CI.**
  `ReadinessDataTests.testSnapshotWriteThenClearLeavesNoKeys`
  follows the salvaged suite's guard: if the app-group
  UserDefaults suite does not resolve on the unsigned CI build,
  the test records nothing instead of asserting. If the lead wants
  the snapshot round trip enforced, run this one test on a signed
  build.
- **R-3 — UI label dependence.** The new and salvaged UI tests
  depend on current accessibility labels and copy ("Type a meal",
  "Meal description", "Discard meal", "Nothing logged",
  "profile.appleHealthRow", onboarding copy). These were all read
  from the base views / salvaged suites written against the same
  build, but UI tests cannot be executed in this environment
  (Linux, no Xcode), so first CI run is the real verification.

## Bugs found in app code

None confirmed. No app source file was edited by this agent. The
placeholder grep over all app targets (FuelForm, FuelFormWatch,
FuelFormPhoneWidgets, FuelFormWatchWidgets, Config) for "Lorem",
"TODO", and "coming soon" returned zero hits.
