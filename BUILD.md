# FuelForm — Build Steps (native SwiftUI + Codemagic)

FuelForm is a native SwiftUI app (iOS 17 + watchOS 10) in this folder:
`FuelForm.xcodeproj` with five targets — FuelForm (iPhone), FuelFormWatch,
FuelFormWatchWidgets (complications), FuelFormTests, FuelFormUITests.
Codemagic's hosted Macs compile, test, sign, and upload it. No Mac is
needed here, but the account-holder steps below can only be done by
Danny (or Muse driving his logged-in browser sessions).

## One-time setup (parent / Danny — account steps)

1. **Register the bundle IDs** in the Apple Developer portal
   (Certificates, Identifiers & Profiles > Identifiers), all under team
   AJ2R8YM85J:
   - `com.fuelformapp.app` — capabilities: HealthKit, iCloud (CloudKit,
     container `iCloud.com.fuelform.app`), Sign in with Apple,
     App Groups (`group.com.fuelform.app`)
   - `com.fuelformapp.app.watchkitapp` — HealthKit + the same App Group
   - `com.fuelformapp.app.watchkitapp.widgets` — the same App Group
   - Create the CloudKit container `iCloud.com.fuelform.app` when
     prompted (Identifiers > iCloud Containers).

   > **Bundle ID change (Dec 2, 2026):** Apple rejected
   > `com.fuelform.app` — already taken globally — so the bundle ID
   > family moved to `com.fuelformapp.app` /
   > `com.fuelformapp.app.watchkitapp` /
   > `com.fuelformapp.app.watchkitapp.widgets` (project + codemagic.yaml
   > updated). The CloudKit container `iCloud.com.fuelform.app` and the
   > App Group `group.com.fuelform.app` already exist at Apple and
   > deliberately keep their original strings — do not rename them.
   > The Netlify site is likewise `fuelform-app.netlify.app` (mock
   > WHOOP base updated in `WhoopConfig.swift` / `WhoopAPITests.swift`).
2. **Create the FuelForm app record in App Store Connect**
   (My Apps > +): name "FuelForm", primary language English, bundle ID
   `com.fuelformapp.app`, SKU `fuelform2026`. Note the numeric Apple ID of
   the record and replace `REPLACE_WITH_APP_STORE_CONNECT_APP_ID` in
   `codemagic.yaml`.
3. **Create App Store provisioning profiles** (Developer portal >
   Profiles) using the existing team Apple Distribution certificate:
   - "FuelForm App Store" → `com.fuelformapp.app`
   - "FuelForm Watch App Store" → `com.fuelformapp.app.watchkitapp`
   - "FuelForm Widgets App Store" → `com.fuelformapp.app.watchkitapp.widgets`
4. **Create the GitHub repo** `dbotros1/fuelform-app` and push this
   folder to it (the GitHub push token used for the other apps needs
   access to the new repo). Then **create the Codemagic app** connected
   to that repo. In the Codemagic app settings:
   - Environment variables: group `app_store_credentials` with
     `APPLE_ID` (daniel.samir1@gmail.com) and `APP_SPECIFIC_PASSWORD`
     (the same app-specific password the other apps use — it is not
     tied to one app).
   - Team settings > Code signing identities: upload the same
     distribution certificate (.p12) used by the other apps, and the
     three provisioning profiles from step 3.
5. **Create the Netlify site** `fuelform-app.netlify.app` from this repo's
   `netlify/` + `netlify.toml` (functions directory) so the mock WHOOP
   service and the dormant WHOOP webhook receiver go live at
   `https://fuelform-app.netlify.app/api/whoop/...`. No env vars are needed
   for the mock. (The webhook receiver stays dormant until
   `WHOOP_CLIENT_SECRET` is set — see LAUNCH-REPORT.md.)

## Every test run (the zero-bug gate)

Run the Codemagic workflow **ios-tests**. It runs the full unit suite
(200+ tests: parsers, nutrition math, dedupe, reconciliation, deficit
engine, WHOOP client) plus the UI flow tests on an iPhone 16 Pro
simulator, and the unit suite again on an iPhone SE simulator. A build
is "done" only after **two consecutive fully clean runs**.

## Every TestFlight build

1. Bump `CURRENT_PROJECT_VERSION` in `FuelForm.xcodeproj` (all targets
   share the value 1 today; keep them in lockstep).
2. Run the Codemagic workflow **ios-testflight**.
3. The build appears in App Store Connect > FuelForm > TestFlight after
   Apple processing. It lands as "Missing Compliance" — answer the
   export-compliance question ("None of the algorithms mentioned
   above") to make it available to Internal Testers. (Per the task
   split, the parent clears compliance; the build coordinator only
   uploads and reports the build number.)

- Dec 2, 2026: the `ios-testflight` workflow is parked in
  `codemagic-testflight-parked.yaml` (Codemagic rejects `codemagic.yaml`
  while it references the not-yet-created `app_store_credentials`
  group); merge it back into `codemagic.yaml` once that group exists.

## Notes

- Deployment targets: iOS 17.0 / watchOS 10.0. Do not lower them —
  SwiftData, Swift Charts, and the current watch APIs require them.
- Signing is manual (uploaded cert + profiles), matching the other
  three apps. The test workflow passes `CODE_SIGNING_ALLOWED=NO`
  because simulator tests do not need signing.
- Keep FuelForm completely separate from the other apps: different
  bundle IDs, repo, Codemagic app, Netlify site. Only the Apple team,
  the distribution certificate, and the Codemagic account are shared.
- `WhoopSecrets.plist` (WHOOP live credentials) is git-ignored and must
  never be committed. See the WHOOP section of LAUNCH-REPORT.md.
