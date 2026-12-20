import XCTest
import SwiftData
@testable import FuelForm

/// Acceptance tests for the FuelForm profit round.
/// Written BEFORE implementation code so every requirement is proven
/// true or false directly against the app's real types.
final class ProfitRoundAcceptanceTests: XCTestCase {

    // MARK: - 1. Photo meal logging (grams as stored truth)

    func testPhotoMealEstimatorMapsVisionLabelsToGramsAndCalories() {
        let items = MealPhotoEstimator.estimate(fromLabels: [
            ("grilled_chicken", 0.92),
            ("rice", 0.85),
            ("broccoli", 0.78),
        ])
        XCTAssertEqual(items.count, 3, "Recognized meal labels should produce one item each")
        for item in items {
            XCTAssertGreaterThan(item.grams, 0, "Every estimated item must store canonical grams > 0")
            XCTAssertGreaterThan(item.nutrients.calories, 0, "Known foods must derive positive calories from grams")
        }
        let chicken = items.first { $0.name.lowercased().contains("chicken") }
        XCTAssertNotNil(chicken)
        if let chicken {
            let expectedCalories = chicken.per100g.calories * (chicken.grams / 100.0)
            XCTAssertEqual(chicken.nutrients.calories, expectedCalories, accuracy: 0.01,
                           "Calories must be derived cleanly from canonical grams")
        }
    }

    func testPhotoMealItemRescalingUsesGramsAsStoredTruth() {
        var item = MealPhotoEstimator.estimate(fromLabels: [("salmon", 0.95)]).first!
        let originalPer100 = item.per100g
        item.grams = 200
        XCTAssertEqual(item.nutrients.calories, originalPer100.calories * 2.0, accuracy: 0.01)
        XCTAssertEqual(item.nutrients.protein, originalPer100.protein * 2.0, accuracy: 0.01)
        XCTAssertEqual(item.nutrients.carbs, originalPer100.carbs * 2.0, accuracy: 0.01)
        XCTAssertEqual(item.nutrients.fat, originalPer100.fat * 2.0, accuracy: 0.01)

        // Adjusting again must never accumulate rounding drift because
        // grams is the stored truth and per100g is immutable.
        item.grams = 150
        XCTAssertEqual(item.nutrients.calories, originalPer100.calories * 1.5, accuracy: 0.01)

        // Converting to a FoodEntry persists canonical grams via servings = grams / 100.0.
        let entry = item.makeFoodEntry(meal: .lunch, date: Date())
        XCTAssertEqual(entry.source, "photo")
        XCTAssertEqual(entry.servings * 100.0, 150.0, accuracy: 0.001,
                       "Saved FoodEntry must store canonical grams as servings * 100")
        XCTAssertEqual(entry.calories, originalPer100.calories * 1.5, accuracy: 0.01)
    }

    func testPhotoMealEstimatorHandlesUnknownLabelsGracefully() {
        let items = MealPhotoEstimator.estimate(fromLabels: [("table", 0.99), ("plate", 0.91)])
        XCTAssertTrue(items.isEmpty,
                      "Non-food labels must not invent fake foods or calories")
    }

    func testExistingFoodParserManualFlowUnchanged() {
        let parsed = FoodParser.parse("2 eggs, toast, butter, black coffee")
        let totalKcal = parsed.reduce(0.0) { $0 + $1.nutrients.calories }
        XCTAssertEqual(parsed.count, 4)
        XCTAssertEqual(totalKcal, 322, accuracy: 0.5,
                       "Existing text meal parser must remain untouched")
    }

    // MARK: - 2. Road to value + post-value paywall

    func testPaywallNeverAtDoorAndOnlyAtValueMoment() {
        // Brand-new user at the door: no meal logged yet -> never show paywall prompt
        XCTAssertFalse(
            ValueMomentPaywallGate.shouldShowValuePrompt(
                hasLoggedFirstMeal: false,
                hasDeficitNumber: false,
                isPro: false
            )
        )
        // Burn loaded, still no meal logged -> focus on logging first meal, not paywall
        XCTAssertFalse(
            ValueMomentPaywallGate.shouldShowValuePrompt(
                hasLoggedFirstMeal: false,
                hasDeficitNumber: true,
                isPro: false
            )
        )
        // First meal logged + deficit visible for free user -> moment of value reached
        XCTAssertTrue(
            ValueMomentPaywallGate.shouldShowValuePrompt(
                hasLoggedFirstMeal: true,
                hasDeficitNumber: true,
                isPro: false
            )
        )
        // Already Pro -> never show paywall prompt
        XCTAssertFalse(
            ValueMomentPaywallGate.shouldShowValuePrompt(
                hasLoggedFirstMeal: true,
                hasDeficitNumber: true,
                isPro: true
            )
        )
    }

    func testPaywallDefaultsToBestValueYearlyWithFreeTrialLead() {
        XCTAssertEqual(PaywallPresentationSpec.defaultProductID, EntitlementResolver.yearlyProductID)
        XCTAssertEqual(PaywallPresentationSpec.yearlyBadgeText, "Best value")
        XCTAssertEqual(PaywallPresentationSpec.trialLeadLine(trialDays: 14), "Start with a 14-day free trial. Cancel anytime.")
        XCTAssertEqual(PaywallPresentationSpec.trialCTATitle(trialDays: 14), "Start free trial")
        XCTAssertFalse(PaywallPresentationSpec.yearlyBadgeText.contains("!"))
    }

    // MARK: - 3. WHOOP reachable in <= 2 taps from Today

    func testWhoopReachableInAtMostTwoTapsFromToday() {
        XCTAssertLessThanOrEqual(TodayNavigationContract.whoopTapDepthFromToday, 2)
        XCTAssertGreaterThanOrEqual(TodayNavigationContract.whoopTapDepthFromToday, 1)
    }

    // MARK: - 4. Simple in-app funnel counting (no third-party SDK)

    func testFunnelCounterTracksFourMilestonesAndPersists() {
        let suiteName = "com.fuelform.tests.funnel.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let counter = FunnelCounter(defaults: defaults)
        XCTAssertEqual(counter.snapshot(), FunnelSnapshot(
            firstMealLogged: 0, paywallSeen: 0, trialStarted: 0, paid: 0
        ))

        counter.record(.firstLog(kind: .food))
        counter.record(.firstLog(kind: .water)) // non-meal log must not increment first_meal_logged
        counter.record(.paywallViewed(source: "todayValue"))
        counter.record(.trialStarted(plan: "yearly"))
        counter.record(.trialConverted(plan: "yearly"))

        let persisted = FunnelCounter(defaults: defaults).snapshot()
        XCTAssertEqual(persisted.firstMealLogged, 1)
        XCTAssertEqual(persisted.paywallSeen, 1)
        XCTAssertEqual(persisted.trialStarted, 1)
        XCTAssertEqual(persisted.paid, 1)

        // Direct subscription without trial also counts as paid.
        counter.record(.subscriptionStarted(plan: "monthly"))
        XCTAssertEqual(counter.snapshot().paid, 2)

        counter.reset()
        XCTAssertEqual(counter.snapshot(), FunnelSnapshot(
            firstMealLogged: 0, paywallSeen: 0, trialStarted: 0, paid: 0
        ))
    }

    // MARK: - 5. Deficit engine rules untouched

    func testDeficitEngineNoDoubleCountingBetweenSources() {
        let appleHealthBurn = 2400.0
        let whoopKcal = 2200.0
        // HealthKit contains 600 kcal written by WHOOP; reconciliation must exclude it
        // so WHOOP energy is never double-counted with Watch/Apple Health or manual workouts.
        let inputs = BurnInputs(
            whoopTotalKcal: whoopKcal,
            whoopCoverageFraction: 1.0,
            watchActiveKcal: 800,
            watchRestingKcal: 1600,
            healthWhoopActiveKcal: 600,
            healthWhoopRestingKcal: 0,
            manualUnmatchedKcal: 400,
            estimatedRestingKcal: 1600
        )
        let result = Reconciliation.dailyBurn(inputs, mode: .smartBlend, conservativeFraction: 1.0)
        XCTAssertEqual(result.totalKcal, whoopKcal, accuracy: 1.0,
                       "Full-day WHOOP wear must not double-count overlapping manual or HealthKit WHOOP calories")
        XCTAssertLessThan(result.totalKcal, appleHealthBurn + whoopKcal)
    }

    func testDeficitEngineGapsShownAsMissingNeverInvented() {
        let day1 = Calendar.current.startOfDay(for: Date())
        let day2 = Calendar.current.date(byAdding: .day, value: -1, to: day1)!
        let day3 = Calendar.current.date(byAdding: .day, value: -2, to: day1)!

        let summary = DeficitEngine.summarize(days: [
            DayEnergy(date: day1, eaten: 1800, burned: 2300), // valid: +500 deficit
            DayEnergy(date: day2, eaten: 0, burned: 2200),    // missing food gap
            DayEnergy(date: day3, eaten: 1900, burned: 0),    // missing burn gap
        ])
        XCTAssertEqual(summary.days, 1, "Only complete days count; gaps are never invented")
        XCTAssertEqual(summary.netKcal, 500, accuracy: 0.01)

        let empty = DeficitEngine.summarize(days: [
            DayEnergy(date: day2, eaten: 0, burned: 2200),
            DayEnergy(date: day3, eaten: 1900, burned: 0),
        ])
        XCTAssertEqual(empty.days, 0)
        XCTAssertEqual(empty.netKcal, 0)
    }

    func testDeficitEngineWeightAlwaysHonorsUserPickedUnit() {
        let kg = 80.0
        let inLb = WeightUnit.display(fromKg: kg, unit: .lb)
        let inKg = WeightUnit.display(fromKg: kg, unit: .kg)
        XCTAssertEqual(inKg, 80.0, accuracy: 0.001)
        XCTAssertEqual(inLb, 80.0 / 0.45359237, accuracy: 0.01)
        XCTAssertEqual(WeightUnit.kg(from: inLb, unit: .lb), kg, accuracy: 0.001)
    }
}


/// Records every call so tests can prove the remote provider is never
/// contacted unless it is both configured and the user is Pro or on trial.
final class RecordingRemoteVision: RemoteVisionMealAnalyzing, @unchecked Sendable {
    private(set) var callCount = 0
    var result: [PhotoMealEstimateItem] = []
    var shouldThrow = false
    struct Boom: Error {}
    func analyze(imageData: Data, endpoint: URL) async throws -> [PhotoMealEstimateItem] {
        callCount += 1
        if shouldThrow { throw Boom() }
        return result
    }
}

final class StrategicUpgradeAcceptanceTests: XCTestCase {

    private func repoRoot() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func source(_ rel: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(rel), encoding: .utf8)
    }

    // MARK: - 1. Positioning: The True Deficit App for WHOOP & Apple Watch

    func testPositioningTaglineIsExactAndPlainCopy() {
        XCTAssertEqual(FuelFormPositioning.tagline, "The True Deficit App for WHOOP & Apple Watch")
        for copy in [FuelFormPositioning.tagline, FuelFormPositioning.detail] {
            XCTAssertFalse(copy.contains("!"), copy)
            XCTAssertFalse(copy.unicodeScalars.contains { $0.properties.isEmojiPresentation }, copy)
        }
    }

    func testOnboardingAndPaywallLeadWithPositioning() throws {
        XCTAssertTrue(try source("FuelForm/Views/OnboardingView.swift").contains("FuelFormPositioning.tagline"))
        XCTAssertTrue(try source("FuelForm/Views/PaywallView.swift").contains("FuelFormPositioning.tagline"))
    }

    func testNoGenericCalorieCounterFramingInAppCopy() throws {
        let root = repoRoot().appendingPathComponent("FuelForm")
        let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)!
        for case let url as URL in files where ["swift", "md"].contains(url.pathExtension) {
            let text = try String(contentsOf: url, encoding: .utf8).lowercased()
            XCTAssertFalse(text.contains("calorie counter"), url.lastPathComponent)
            XCTAssertFalse(text.contains("calorie tracker"), url.lastPathComponent)
        }
    }

    // MARK: - 2. Approved prices $5.99/mo and $49.99/yr, 14-day trial kept

    func testStoreKitConfigurationCarriesApprovedPricesAndFourteenDayTrial() throws {
        let data = try Data(contentsOf: repoRoot().appendingPathComponent("FuelForm/FuelForm.storekit"))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let groups = try XCTUnwrap(json["subscriptionGroups"] as? [[String: Any]])
        let subs = groups.flatMap { ($0["subscriptions"] as? [[String: Any]]) ?? [] }
        let monthly = try XCTUnwrap(subs.first { $0["productID"] as? String == EntitlementResolver.monthlyProductID })
        let yearly = try XCTUnwrap(subs.first { $0["productID"] as? String == EntitlementResolver.yearlyProductID })
        XCTAssertEqual(monthly["displayPrice"] as? String, "5.99")
        XCTAssertEqual(yearly["displayPrice"] as? String, "49.99")
        for sub in [monthly, yearly] {
            let intro = try XCTUnwrap(sub["introductoryOffer"] as? [String: Any])
            XCTAssertEqual(intro["paymentMode"] as? String, "freeTrial")
            XCTAssertEqual(intro["subscriptionPeriod"] as? String, "P14D")
        }
    }

    func testTermsOfUseStateApprovedPrices() throws {
        let terms = try source("FuelForm/TermsOfUse.md")
        XCTAssertTrue(terms.contains("$5.99 per month"))
        XCTAssertTrue(terms.contains("$49.99 per year"))
        XCTAssertFalse(terms.contains("$2.99"))
        XCTAssertFalse(terms.contains("$29.99"))
        XCTAssertTrue(terms.contains("14-day free trial"))
    }

    // MARK: - 3. Honest on-device photo copy + trial/Pro-gated remote hook

    func testPhotoLogCopyIsHonestAboutOnDeviceEstimate() throws {
        let src = try source("FuelForm/Views/NutritionViews.swift")
        XCTAssertTrue(src.contains(MealPhotoCopy.onDeviceEstimate))
        XCTAssertTrue(MealPhotoCopy.onDeviceEstimate.lowercased().contains("on-device estimate"))
        XCTAssertTrue(MealPhotoCopy.onDeviceEstimate.lowercased().contains("confirm"))
        XCTAssertFalse(MealPhotoCopy.onDeviceEstimate.contains("!"))
    }

    func testRemoteVisionIsOffByDefault() {
        let config = RemoteVisionConfiguration.default
        XCTAssertFalse(config.enabled)
        XCTAssertNil(config.endpoint)
        XCTAssertFalse(config.isConfigured)
        let fromEmptyInfo: [String: Any] = [:]
        XCTAssertFalse(RemoteVisionConfiguration(infoDictionary: fromEmptyInfo).isConfigured)
        XCTAssertFalse(RemoteVisionConfiguration(infoDictionary: [
            "FFRemoteVisionEnabled": true,
            "FFRemoteVisionEndpoint": "",
        ]).isConfigured, "enabled without an endpoint is not configured")
        XCTAssertFalse(RemoteVisionConfiguration(infoDictionary: [
            "FFRemoteVisionEnabled": false,
            "FFRemoteVisionEndpoint": "https://example.invalid/meal",
        ]).isConfigured, "an endpoint without the flag stays off")
    }

    func testRemoteVisionUsedOnlyWhenConfiguredAndProOrTrial() {
        let endpoint = URL(string: "https://example.invalid/meal")!
        let on = RemoteVisionConfiguration(enabled: true, endpoint: endpoint)
        let off = RemoteVisionConfiguration(enabled: false, endpoint: endpoint)
        XCTAssertTrue(MealPhotoAnalysisRouter.shouldUseRemote(configuration: on, isProOrTrial: true))
        XCTAssertFalse(MealPhotoAnalysisRouter.shouldUseRemote(configuration: on, isProOrTrial: false),
                       "free tier always uses on-device Vision")
        XCTAssertFalse(MealPhotoAnalysisRouter.shouldUseRemote(configuration: off, isProOrTrial: true))
        XCTAssertFalse(MealPhotoAnalysisRouter.shouldUseRemote(configuration: .default, isProOrTrial: true))
    }

    private var remoteChicken: [PhotoMealEstimateItem] {
        [PhotoMealEstimateItem(name: "Remote Chicken", grams: 120,
                               per100g: NutrientSet(calories: 165, protein: 31, carbs: 0, fat: 3.6),
                               confidence: 0.9)]
    }

    func testUnconfiguredOrFreeTierNeverCallsRemote() async {
        let remote = RecordingRemoteVision()
        remote.result = remoteChicken
        let onDevice: [PhotoMealEstimateItem] = []
        let endpoint = URL(string: "https://example.invalid/meal")!

        let a = await MealPhotoAnalysisRouter.analyze(
            imageData: Data([1]), isProOrTrial: true,
            configuration: .default, remote: remote, onDevice: { _ in onDevice })
        XCTAssertEqual(a, onDevice)

        let b = await MealPhotoAnalysisRouter.analyze(
            imageData: Data([1]), isProOrTrial: false,
            configuration: RemoteVisionConfiguration(enabled: true, endpoint: endpoint),
            remote: remote, onDevice: { _ in onDevice })
        XCTAssertEqual(b, onDevice)
        XCTAssertEqual(remote.callCount, 0, "no network call when unconfigured or on the free tier")
    }

    func testConfiguredProUsesRemoteAndFallsBackOnFailureOrEmpty() async {
        let endpoint = URL(string: "https://example.invalid/meal")!
        let config = RemoteVisionConfiguration(enabled: true, endpoint: endpoint)
        let onDevice = MealPhotoEstimator.estimate(fromLabels: [("salmon", 0.9)])
        XCTAssertFalse(onDevice.isEmpty)

        let ok = RecordingRemoteVision()
        ok.result = remoteChicken
        let used = await MealPhotoAnalysisRouter.analyze(
            imageData: Data([1]), isProOrTrial: true, configuration: config,
            remote: ok, onDevice: { _ in onDevice })
        XCTAssertEqual(used, remoteChicken)
        XCTAssertEqual(ok.callCount, 1)

        let failing = RecordingRemoteVision()
        failing.shouldThrow = true
        let fellBack = await MealPhotoAnalysisRouter.analyze(
            imageData: Data([1]), isProOrTrial: true, configuration: config,
            remote: failing, onDevice: { _ in onDevice })
        XCTAssertEqual(fellBack, onDevice, "remote failure falls back to on-device Vision")

        let empty = RecordingRemoteVision()
        let fellBackEmpty = await MealPhotoAnalysisRouter.analyze(
            imageData: Data([1]), isProOrTrial: true, configuration: config,
            remote: empty, onDevice: { _ in onDevice })
        XCTAssertEqual(fellBackEmpty, onDevice, "empty remote result falls back to on-device Vision")

        let noProvider = await MealPhotoAnalysisRouter.analyze(
            imageData: Data([1]), isProOrTrial: true, configuration: config,
            remote: nil, onDevice: { _ in onDevice })
        XCTAssertEqual(noProvider, onDevice)
    }
}


final class LegalSafeguardAcceptanceTests: XCTestCase {

    private func repoRoot() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func source(_ rel: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(rel), encoding: .utf8)
    }

    static let nonAffiliation = "FuelForm is an independent app and is not affiliated with, sponsored by, or endorsed by WHOOP, Inc. or Apple Inc."
    static let medical = "For informational and fitness tracking purposes only — not medical advice. Consult a healthcare professional before making diet or exercise changes."

    // MARK: - 1. Trademark-safe wording + non-affiliation notice

    func testPositioningUsesWorksWithWording() {
        XCTAssertEqual(FuelFormPositioning.tagline, "The True Deficit App — Works with WHOOP & Apple Watch")
        XCTAssertTrue(FuelFormPositioning.tagline.contains("Works with WHOOP & Apple Watch"))
    }

    func testNonAffiliationNoticeTextAndPlacement() throws {
        XCTAssertEqual(LegalNotices.nonAffiliation, Self.nonAffiliation)
        XCTAssertTrue(try source("FuelForm/Views/PaywallView.swift").contains("LegalNotices.nonAffiliation"))
        XCTAssertTrue(try source("FuelForm/Views/ProfileViews.swift").contains("LegalNotices.nonAffiliation"))
        XCTAssertTrue(try source("FuelForm/TermsOfUse.md").contains(Self.nonAffiliation))
    }

    // MARK: - 2. Medical disclaimer

    func testMedicalDisclaimerTextAndPlacement() throws {
        XCTAssertEqual(LegalNotices.medicalDisclaimer, Self.medical)
        let onboarding = try source("FuelForm/Views/OnboardingView.swift")
        let profile = try source("FuelForm/Views/ProfileViews.swift")
        XCTAssertTrue(onboarding.contains("LegalNotices.medicalDisclaimer")
                      || profile.contains("LegalNotices.medicalDisclaimer"),
                      "Medical disclaimer must be visible in Onboarding or Settings")
        XCTAssertTrue(profile.contains("LegalNotices.medicalDisclaimer"))
        XCTAssertTrue(try source("FuelForm/TermsOfUse.md").contains(Self.medical))
    }

    // MARK: - 3. Auto-renewal disclosure + legal links

    func testAutoRenewalDisclosureCoversAppleRequirements() {
        let monthly = LegalNotices.autoRenewalDisclosure(
            price: "$5.99", periodLabel: "month", trialDays: 14)
        XCTAssertEqual(monthly,
            "14-day free trial, then $5.99 per month. Payment is charged to your Apple ID account at confirmation of purchase. The subscription automatically renews unless it is canceled at least 24 hours before the end of the current period. Manage or cancel anytime in your Apple ID Account Settings.")
        let yearly = LegalNotices.autoRenewalDisclosure(
            price: "$49.99", periodLabel: "year", trialDays: 14)
        XCTAssertTrue(yearly.contains("14-day free trial, then $49.99 per year."))
        XCTAssertTrue(yearly.contains("canceled at least 24 hours before the end of the current period"))
        XCTAssertTrue(yearly.contains("Apple ID Account Settings"))
        let noTrial = LegalNotices.autoRenewalDisclosure(
            price: "$5.99", periodLabel: "month", trialDays: nil)
        XCTAssertTrue(noTrial.hasPrefix("$5.99 per month."))
        XCTAssertFalse(noTrial.contains("free trial"))
    }

    func testPaywallShowsAutoRenewalDisclosureAndLegalLinks() throws {
        let paywall = try source("FuelForm/Views/PaywallView.swift")
        XCTAssertTrue(paywall.contains("LegalNotices.autoRenewalDisclosure("))
        XCTAssertTrue(paywall.contains("legalDocument = .privacyPolicy"))
        XCTAssertTrue(paywall.contains("legalDocument = .termsOfUse"))
        XCTAssertTrue(paywall.contains("LegalDocumentView(document: document)"))
    }

    func testSettingsStillLinksPrivacyAndTerms() throws {
        let profile = try source("FuelForm/Views/ProfileViews.swift")
        XCTAssertTrue(profile.contains("LegalDocumentView(document: .privacyPolicy)"))
        XCTAssertTrue(profile.contains("LegalDocumentView(document: .termsOfUse)"))
    }

    // MARK: - Existing strings and copy rules preserved

    func testExistingHeadlineStringsUnchangedAndLegalCopyIsPlain() throws {
        XCTAssertTrue(try source("FuelForm/Views/OnboardingView.swift").contains("Text(\"Know your deficit.\")"))
        XCTAssertTrue(try source("FuelForm/Views/PaywallView.swift").contains("Text(\"Know your true deficit.\")"))
        for copy in [LegalNotices.nonAffiliation, LegalNotices.medicalDisclaimer,
                     LegalNotices.autoRenewalDisclosure(price: "$5.99", periodLabel: "month", trialDays: 14),
                     FuelFormPositioning.tagline] {
            XCTAssertFalse(copy.contains("!"), copy)
            XCTAssertFalse(copy.unicodeScalars.contains { $0.properties.isEmojiPresentation }, copy)
        }
    }
}
