import XCTest
import SwiftData
@testable import FuelForm

/// Hostile-audit tests written against the launch report's coverage
/// claims. Each section names the claim or gap it probes. Where the
/// only seam for a scenario is a private, ModelContext-bound function
/// (AppState.syncWhoop / mergeWhoopWorkout / ingestWatchWorkout /
/// DeleteAccountView.deleteAll), the test exercises the closest pure
/// seam and says so in a comment — it does NOT pretend to cover the
/// private path.
///
/// Reuses MockURLProtocol from WhoopAPITests.swift (same test target).
/// Fixtures here are deliberately separate (AuditFixtures) because the
/// Fixtures enum in WhoopAPITests.swift is file-private.
final class AdversarialAuditTests: XCTestCase {

    // MARK: - Shared WHOOP stub setup (mirrors WhoopAPITests)

    private var suiteName: String!
    private var testDefaults: UserDefaults!
    private var tokenStore: WhoopTokenStore!

    override func setUp() {
        super.setUp()
        suiteName = "AdversarialAuditTests-\(UUID().uuidString)"
        testDefaults = UserDefaults(suiteName: suiteName)!
        WhoopConfig.defaults = testDefaults
        WhoopConfig.dataSource = .mock
        tokenStore = WhoopTokenStore()
        MockURLProtocol.reset()
    }

    override func tearDown() {
        MockURLProtocol.reset()
        testDefaults.removePersistentDomain(forName: suiteName)
        WhoopConfig.defaults = .standard
        super.tearDown()
    }

    private func makeAPI(calendar: Calendar) -> WhoopAPI {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]
        return WhoopAPI(session: URLSession(configuration: config),
                        tokenStore: tokenStore, calendar: calendar)
    }

    private var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func seedTokens(expiry: Date = Date().addingTimeInterval(3600)) async {
        await tokenStore.clear()
        await tokenStore.save(accessToken: "seed-access",
                              refreshToken: "seed-refresh", expiry: expiry)
    }

    private func utc(_ iso: String) -> Date { WhoopDateParser.date(from: iso)! }

    // MARK: - Audit fixtures

    private enum AuditFixtures {
        static let token = """
        { "access_token": "audit-access", "expires_in": 3600,
          "refresh_token": "audit-refresh", "scope": "offline",
          "token_type": "bearer" }
        """
        static let emptyPage = """
        { "records": [], "next_token": null }
        """
        /// Cycle starting 02:30 UTC: Sep 2 in New York, Sep 3 in Berlin.
        static let travelCyclePage = """
        { "records": [
          { "id": 777001, "user_id": 12345,
            "created_at": "2026-09-03T02:30:00.000Z",
            "updated_at": "2026-09-03T12:00:00.000Z",
            "start": "2026-09-03T02:30:00.000Z",
            "end": "2026-09-04T02:29:00.000Z",
            "timezone_offset": "+01:00",
            "score_state": "SCORED",
            "score": { "strain": 10.0, "kilojoule": 10460.0,
                       "average_heart_rate": 110, "max_heart_rate": 160 } }
        ], "next_token": null }
        """
        /// Cycle starting 23:30 UTC on Sep 3 (midnight-rollover probe).
        static let lateCyclePage = """
        { "records": [
          { "id": 777002, "user_id": 12345,
            "created_at": "2026-09-03T23:30:00.000Z",
            "updated_at": "2026-09-04T12:00:00.000Z",
            "start": "2026-09-03T23:30:00.000Z",
            "end": "2026-09-04T23:29:00.000Z",
            "timezone_offset": "-04:00",
            "score_state": "SCORED",
            "score": { "strain": 10.0, "kilojoule": 10460.0,
                       "average_heart_rate": 110, "max_heart_rate": 160 } }
        ], "next_token": null }
        """
        /// The mock service's corrupt day, at the decoder level:
        /// kilojoule -450 and HRV exactly 0.
        static let corruptCyclePage = """
        { "records": [
          { "id": 777003, "user_id": 12345,
            "created_at": "2026-09-03T04:31:12.123Z",
            "updated_at": "2026-09-03T12:00:00.000Z",
            "start": "2026-09-03T04:31:12.123Z",
            "end": "2026-09-04T04:29:55.000Z",
            "timezone_offset": "-04:00",
            "score_state": "SCORED",
            "score": { "strain": 21.0, "kilojoule": -450.0,
                       "average_heart_rate": 118, "max_heart_rate": 178 } }
        ], "next_token": null }
        """
        static let corruptRecoveryPage = """
        { "records": [
          { "cycle_id": 777003,
            "sleep_id": "7f3a2b10-1111-4222-8333-444455556666",
            "user_id": 12345,
            "created_at": "2026-09-03T06:55:10.000Z",
            "updated_at": "2026-09-03T06:55:10.000Z",
            "score_state": "SCORED",
            "score": { "user_calibrating": false, "recovery_score": 33,
                       "resting_heart_rate": 54, "hrv_rmssd_milli": 0,
                       "spo2_percentage": 98, "skin_temp_celsius": 33.1 } }
        ], "next_token": null }
        """
        /// A workout that ends an hour before it starts.
        static let backwardsWorkoutPage = """
        { "records": [
          { "id": "c3333333-4444-4555-8666-777777777777",
            "user_id": 12345,
            "created_at": "2026-09-03T08:00:05.000Z",
            "updated_at": "2026-09-03T08:00:05.000Z",
            "start": "2026-09-03T08:00:00.000Z",
            "end": "2026-09-03T07:00:00.000Z",
            "timezone_offset": "-04:00",
            "sport_id": 0, "sport_name": "Running",
            "score_state": "SCORED",
            "score": { "strain": 9.0, "average_heart_rate": 140,
                       "max_heart_rate": 170, "kilojoule": 1500.0,
                       "zone_duration": { "zone_zero_milli": 0 } } }
        ], "next_token": null }
        """
    }

    /// Routes one cycle page plus empty pages for everything else.
    private func installHandler(cycleJSON: String) {
        MockURLProtocol.handler = { request in
            let path = request.url?.path ?? ""
            if path.hasSuffix("/oauth/oauth2/token") {
                return MockURLProtocol.response(request, json: AuditFixtures.token)
            }
            if path.hasSuffix("/developer/v2/cycle") {
                return MockURLProtocol.response(request, json: cycleJSON)
            }
            return MockURLProtocol.response(request, json: AuditFixtures.emptyPage)
        }
    }

    // MARK: - Corrupt WHOOP payloads: DECODER level
    //
    // WhoopAPITests covers a malformed record (lossy skip) and absurd
    // kilojoules decoding as-is. It does NOT cover HRV 0, the mock's
    // actual -450 kJ corrupt day, or end-before-start workouts.

    func testDecoderPreservesHRVZeroForDownstreamFiltering() throws {
        // HRV 0 must survive decoding (the filter lives downstream in
        // AppState.syncWhoop, which is private and ModelContext-bound,
        // so it has no pure seam — this test pins the decoder half).
        let page = try WhoopJSON.makeDecoder().decode(
            WhoopPage<WhoopRecovery>.self,
            from: Data(AuditFixtures.corruptRecoveryPage.utf8))
        XCTAssertEqual(page.records.count, 1)
        XCTAssertEqual(page.records[0].score?.hrvRmssdMilli ?? -1, 0, accuracy: 0.001)
    }

    func testDecoderPreservesNegativeKilojoules() throws {
        let page = try WhoopJSON.makeDecoder().decode(
            WhoopPage<WhoopCycle>.self,
            from: Data(AuditFixtures.corruptCyclePage.utf8))
        XCTAssertEqual(page.records[0].score?.kilojoules ?? 0, -450, accuracy: 0.001)
        // FIXED during the adversarial audit: the raw corrupt value
        // still decodes (above), but WhoopCycle.kcal now applies the
        // same (0, 40000] sanity rule as WhoopDay.kcal, so a corrupt
        // day yields NO kcal at the bundle level instead of a
        // negative burn figure.
        XCTAssertNil(page.records[0].kcal)
    }

    func testDecoderAcceptsEndBeforeStartWorkoutUnvalidated() throws {
        // The decoder performs no start/end validation; the drop
        // happens only in the private mergeWhoopWorkout (no pure seam).
        let page = try WhoopJSON.makeDecoder().decode(
            WhoopPage<WhoopWorkout>.self,
            from: Data(AuditFixtures.backwardsWorkoutPage.utf8))
        XCTAssertEqual(page.records.count, 1)
        let workout = page.records[0]
        XCTAssertLessThan(workout.end, workout.start)
        XCTAssertEqual(workout.end.timeIntervalSince(workout.start), -3600, accuracy: 0.001)
    }

    // MARK: - Corrupt WHOOP payloads: ENGINE level
    //
    // The launch report claims "corrupt values can never enter the
    // math". The guards live in WhoopDay.kcal and Reconciliation.clean;
    // neither had a single test before this file.

    func testWhoopDayKcalRejectsCorruptKilojoules() {
        func kcal(forKJ kj: Double?) -> Double? {
            let day = WhoopDay()
            day.kilojoules = kj
            return day.kcal
        }
        XCTAssertNil(kcal(forKJ: -450))       // the mock's corrupt day
        XCTAssertNil(kcal(forKJ: 0))
        XCTAssertNil(kcal(forKJ: 40001))      // just above the cap
        XCTAssertNil(kcal(forKJ: 99999))
        XCTAssertNil(kcal(forKJ: nil))
        XCTAssertEqual(kcal(forKJ: 10460) ?? 0, 2500, accuracy: 0.001)
        XCTAssertEqual(kcal(forKJ: 40000) ?? 0, 40000.0 / 4.184, accuracy: 0.001)
    }

    func testReconciliationDropsNegativeWhoopTotal() {
        // If a negative bundle kcal ever reached reconciliation, the
        // day must read as no-WHOOP-data, never as negative burn.
        let inputs = BurnInputs(whoopTotalKcal: -107.5, whoopCoverageFraction: 1.0,
                                estimatedRestingKcal: 1600)
        let result = Reconciliation.dailyBurn(inputs, mode: .whoop, conservativeFraction: 1)
        XCTAssertEqual(result.totalKcal, 0, accuracy: 0.001)
        XCTAssertTrue(result.totalKcal.isFinite)
    }

    func testReconciliationSurvivesNonFiniteInputs() {
        let inputs = BurnInputs(whoopTotalKcal: .nan, whoopCoverageFraction: .infinity,
                                watchActiveKcal: .infinity, watchRestingKcal: .nan,
                                healthWhoopActiveKcal: .nan, healthWhoopRestingKcal: .infinity,
                                manualUnmatchedKcal: .nan, estimatedRestingKcal: .infinity)
        for mode in BurnSourceMode.allCases {
            let result = Reconciliation.dailyBurn(inputs, mode: mode, conservativeFraction: .nan)
            XCTAssertEqual(result.totalKcal, 0, accuracy: 0.001, "\(mode.rawValue)")
            XCTAssertTrue(result.totalKcal.isFinite, "\(mode.rawValue)")
            XCTAssertTrue(result.activeKcal.isFinite, "\(mode.rawValue)")
            XCTAssertTrue(result.restingKcal.isFinite, "\(mode.rawValue)")
        }
    }

    // MARK: - Duplicate flood + watch dual-path delivery
    //
    // Existing dedupe tests are strictly pairwise. The phone receives
    // every watch workout TWICE by design (sendMessage +
    // transferUserInfo, WatchConnectivityManager.sendToPhone) and both
    // callbacks funnel into the private AppState.ingestWatchWorkout,
    // whose only guard is WorkoutDedupe.isDuplicate over fingerprints
    // built exactly as below. These tests pin that predicate at flood
    // scale and for the dual-delivery fingerprint pair.

    private let floodBase = Date(timeIntervalSince1970: 1_700_000_000)

    private func watchFingerprint(startOffset: Double = 0, duration: Double = 3600,
                                  kind: String = "running",
                                  source: String = "watch") -> WorkoutFingerprint {
        WorkoutFingerprint(start: floodBase.addingTimeInterval(startOffset),
                           durationSec: duration, kind: kind, source: source)
    }

    func testDuplicateFloodAllMatchFirst() {
        let first = watchFingerprint()
        let sources = ["watch", "health", "manual", "whoop"]
        for i in 0..<64 {
            let copy = watchFingerprint(source: sources[i % sources.count])
            XCTAssertTrue(WorkoutDedupe.isDuplicate(first, copy),
                          "flood copy \(i) not flagged as duplicate")
        }
    }

    func testSpacedWorkoutsAreNotFloodDuplicates() {
        // One workout every 10 minutes for a day: none may merge.
        let kept = (0..<24).map { watchFingerprint(startOffset: Double($0) * 600) }
        for (index, candidate) in kept.enumerated() {
            for (otherIndex, other) in kept.enumerated() where otherIndex != index {
                XCTAssertFalse(WorkoutDedupe.isDuplicate(candidate, other),
                               "\(index) vs \(otherIndex) wrongly merged")
            }
        }
    }

    @MainActor
    func testWatchDualPathDeliveryProducesDuplicateFingerprints() {
        // Fingerprints built verbatim the way ingestWatchWorkout builds
        // them from a watch payload (start/end as timeIntervalSince1970,
        // kind from the payload, source "watch"). The sendMessage copy
        // and the transferUserInfo copy are byte-identical payloads.
        let start = floodBase
        let end = floodBase.addingTimeInterval(2700)
        let viaMessage = WorkoutFingerprint(
            start: Date(timeIntervalSince1970: start.timeIntervalSince1970),
            durationSec: end.timeIntervalSince(start),
            kind: "running", source: "watch")
        let viaUserInfo = WorkoutFingerprint(
            start: Date(timeIntervalSince1970: start.timeIntervalSince1970),
            durationSec: end.timeIntervalSince(start),
            kind: "running", source: "watch")
        XCTAssertTrue(WorkoutDedupe.isDuplicate(viaMessage, viaUserInfo))

        // Second delivery re-measured by Health with small clock drift
        // (start +45 s, duration -30 s) and the title-derived kind the
        // Health-import path uses: still one workout, not two.
        let viaHealth = WorkoutFingerprint(
            start: start.addingTimeInterval(45),
            durationSec: 2670,
            kind: AppState.kind(forTitle: "Running"), source: "health")
        XCTAssertTrue(WorkoutDedupe.isDuplicate(viaMessage, viaHealth))
        XCTAssertEqual(AppState.kind(forTitle: "Running"), "running")
    }

    // MARK: - WHOOP token revocation (mid-sync and at refresh)
    //
    // Existing coverage: one 401 -> refresh -> success. Nothing covers
    // the refresh itself being rejected (revoked grant) or a second
    // 401 after a successful refresh.

    func testRevokedRefreshTokenFailsBeforeAnyDataRequest() async {
        // Expired access token forces refreshIfNeeded first; the token
        // endpoint answers 401 (grant revoked) and sync must stop.
        await seedTokens(expiry: Date().addingTimeInterval(-3600))
        MockURLProtocol.handler = { request in
            MockURLProtocol.response(request, status: 401, json: "{}")
        }
        let api = makeAPI(calendar: utcCalendar)
        do {
            _ = try await api.fetchDay(date: utc("2026-09-03T12:00:00Z"))
            XCTFail("Expected WhoopError.http(401)")
        } catch let error as WhoopError {
            XCTAssertEqual(error, .http(401))
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
        XCTAssertEqual(MockURLProtocol.requests(
            matchingPathSuffix: "/oauth/oauth2/token").count, 1)
        XCTAssertEqual(MockURLProtocol.requests(
            matchingPathSuffix: "/developer/v2/cycle").count, 0)
        await tokenStore.clear()
    }

    func testRevokedRefreshClearsStoredTokens() async {
        // FIXED during the adversarial audit: when the token endpoint
        // rejects the refresh (revoked grant), doRefresh clears the
        // stored pair instead of leaving dead tokens behind that
        // every later sync would retry. After the failure the API
        // must report "not connected".
        await seedTokens(expiry: Date().addingTimeInterval(-3600))
        MockURLProtocol.handler = { request in
            MockURLProtocol.response(request, status: 401, json: "{}")
        }
        let api = makeAPI(calendar: utcCalendar)
        do {
            _ = try await api.fetchDay(date: utc("2026-09-03T12:00:00Z"))
            XCTFail("Expected WhoopError.http(401)")
        } catch let error as WhoopError {
            XCTAssertEqual(error, .http(401))
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
        let stillConnected = await api.isConnected
        XCTAssertFalse(stillConnected)
    }

    func testSecond401AfterRefreshThrowsMidSync() async {
        // Fresh token, data request 401s, refresh succeeds, the retry
        // 401s again (access revoked server-side mid-sync): exactly one
        // refresh and exactly two data attempts, then .http(401).
        await seedTokens()
        MockURLProtocol.handler = { request in
            let path = request.url?.path ?? ""
            if path.hasSuffix("/oauth/oauth2/token") {
                return MockURLProtocol.response(request, json: AuditFixtures.token)
            }
            if path.hasSuffix("/developer/v2/cycle") {
                return MockURLProtocol.response(request, status: 401, json: "{}")
            }
            return MockURLProtocol.response(request, json: AuditFixtures.emptyPage)
        }
        let api = makeAPI(calendar: utcCalendar)
        do {
            _ = try await api.fetchDay(date: utc("2026-09-03T12:00:00Z"))
            XCTFail("Expected WhoopError.http(401)")
        } catch let error as WhoopError {
            XCTAssertEqual(error, .http(401))
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
        XCTAssertEqual(MockURLProtocol.requests(
            matchingPathSuffix: "/developer/v2/cycle").count, 2)
        XCTAssertEqual(MockURLProtocol.requests(
            matchingPathSuffix: "/oauth/oauth2/token").count, 1)
        await tokenStore.clear()
    }

    // MARK: - WHOOP 429 handling
    //
    // Existing coverage: persistent 429 exhausts backoff and throws.
    // Missing: recovery after a single 429, and any Retry-After use.
    // WhoopAPI.authorizedGET never reads the Retry-After header — it
    // always sleeps its fixed 1s/2s/4s ladder.

    func testRateLimitRecoversAfterSingle429() async throws {
        await seedTokens()
        MockURLProtocol.handler = { request in
            let path = request.url?.path ?? ""
            if path.hasSuffix("/developer/v2/cycle") {
                let attempts = MockURLProtocol.requests(
                    matchingPathSuffix: "/developer/v2/cycle").count
                if attempts <= 1 {
                    return MockURLProtocol.response(request, status: 429, json: "{}")
                }
                return MockURLProtocol.response(request, json: AuditFixtures.lateCyclePage)
            }
            return MockURLProtocol.response(request, json: AuditFixtures.emptyPage)
        }
        let api = makeAPI(calendar: utcCalendar)
        let bundle = try await api.fetchDay(date: utc("2026-09-03T12:00:00Z"))
        XCTAssertNotNil(bundle)
        XCTAssertEqual(MockURLProtocol.requests(
            matchingPathSuffix: "/developer/v2/cycle").count, 2)
        await tokenStore.clear()
    }

    func testRetryAfterHeaderIsHonored() async throws {
        // FIXED during the adversarial audit: authorizedGET now reads
        // the Retry-After header (capped at 30 s) instead of always
        // sleeping its fixed ladder. The server asks for an immediate
        // retry (Retry-After: 0), so the whole fetch must finish in
        // well under the old 1 s first ladder step.
        await seedTokens()
        MockURLProtocol.handler = { request in
            let path = request.url?.path ?? ""
            if path.hasSuffix("/developer/v2/cycle") {
                let attempts = MockURLProtocol.requests(
                    matchingPathSuffix: "/developer/v2/cycle").count
                if attempts <= 1 {
                    let response = HTTPURLResponse(
                        url: request.url!, statusCode: 429, httpVersion: "HTTP/1.1",
                        headerFields: ["Content-Type": "application/json",
                                       "Retry-After": "0"])!
                    return (response, Data("{}".utf8))
                }
                return MockURLProtocol.response(request, json: AuditFixtures.lateCyclePage)
            }
            return MockURLProtocol.response(request, json: AuditFixtures.emptyPage)
        }
        let api = makeAPI(calendar: utcCalendar)
        let started = Date()
        let bundle = try await api.fetchDay(date: utc("2026-09-03T12:00:00Z"))
        let elapsed = Date().timeIntervalSince(started)
        XCTAssertNotNil(bundle)
        XCTAssertLessThan(elapsed, 0.9,
                          "Retry-After: 0 was not honored (fixed 1 s backoff used)")
        await tokenStore.clear()
    }

    // MARK: - Account deletion removes WHOOP tokens
    //
    // DeleteAccountView.deleteAll is a private View method (no seam),
    // but its token half is exactly WhoopAPI.disconnect(): best-effort
    // server revocation, then guaranteed local clearing. That contract
    // had no test. The SwiftData half of deleteAll remains untested.

    func testDisconnectClearsTokensEvenWhenRevocationFails() async {
        await seedTokens()
        MockURLProtocol.handler = { request in
            // Server-side revocation fails hard; local clearing must
            // still happen.
            MockURLProtocol.response(request, status: 500, json: "{}")
        }
        let api = makeAPI(calendar: utcCalendar)
        await api.disconnect()
        let access = await tokenStore.loadAccessToken()
        let refresh = await tokenStore.loadRefreshToken()
        let expiry = await tokenStore.loadExpiry()
        XCTAssertNil(access)
        XCTAssertNil(refresh)
        XCTAssertNil(expiry)
        XCTAssertEqual(MockURLProtocol.requests(
            matchingPathSuffix: "/user/access").count, 1)
        let deleteRequest = MockURLProtocol.requests(
            matchingPathSuffix: "/user/access").first
        XCTAssertEqual(deleteRequest?.httpMethod, "DELETE")
        XCTAssertEqual(deleteRequest?.value(forHTTPHeaderField: "Authorization"),
                       "Bearer seed-access")
    }

    func testDisconnectWithNoTokenStillClearsAndSkipsRevocation() async {
        await tokenStore.clear()
        MockURLProtocol.handler = { request in
            MockURLProtocol.response(request, json: "{}")
        }
        let api = makeAPI(calendar: utcCalendar)
        await api.disconnect()
        XCTAssertEqual(MockURLProtocol.requests.count, 0)
        let access = await tokenStore.loadAccessToken()
        XCTAssertNil(access)
    }

    // MARK: - Day bucketing: midnight rollover + timezone travel
    //
    // WhoopAPI takes an injected Calendar — the bucketing seam. The
    // existing suite only ever injects UTC and only queries midday.

    func testFetchDayBucketsCycleBeforeMidnightToItsOwnDay() async throws {
        await seedTokens()
        installHandler(cycleJSON: AuditFixtures.lateCyclePage)
        let api = makeAPI(calendar: utcCalendar)
        let onDay = try await api.fetchDay(date: utc("2026-09-03T12:00:00Z"))
        XCTAssertNotNil(onDay)
        XCTAssertEqual(onDay?.cycle.id, 777002)
        XCTAssertEqual(onDay?.date, utc("2026-09-03T00:00:00Z"))
        let nextDay = try await api.fetchDay(date: utc("2026-09-04T12:00:00Z"))
        XCTAssertNil(nextDay)
        await tokenStore.clear()
    }

    func testFetchDayBucketingFollowsCalendarTimezone() async throws {
        // Same instant, two calendars: 02:30 UTC is Sep 2 in New York
        // and Sep 3 in Berlin. The bundle must land on each calendar's
        // own day — travel must not shift a day onto the wrong date.
        await seedTokens()
        installHandler(cycleJSON: AuditFixtures.travelCyclePage)

        var newYork = Calendar(identifier: .gregorian)
        newYork.timeZone = TimeZone(identifier: "America/New_York")!
        let nyAPI = makeAPI(calendar: newYork)
        let nyBundle = try await nyAPI.fetchDay(date: utc("2026-09-02T20:00:00Z"))
        XCTAssertNotNil(nyBundle)
        XCTAssertEqual(nyBundle?.date, newYork.startOfDay(for: utc("2026-09-03T02:30:00Z")))

        var berlin = Calendar(identifier: .gregorian)
        berlin.timeZone = TimeZone(identifier: "Europe/Berlin")!
        let berlinAPI = makeAPI(calendar: berlin)
        let berlinWrongDay = try await berlinAPI.fetchDay(date: utc("2026-09-02T20:00:00Z"))
        XCTAssertNil(berlinWrongDay)
        let berlinBundle = try await berlinAPI.fetchDay(date: utc("2026-09-03T12:00:00Z"))
        XCTAssertNotNil(berlinBundle)
        XCTAssertEqual(berlinBundle?.date, berlin.startOfDay(for: utc("2026-09-03T02:30:00Z")))
        await tokenStore.clear()
    }

    // MARK: - DST in deficit summaries
    //
    // DateHelpers DST is covered; DeficitEngine DST is not.
    // DeficitEngine.summarize is date-agnostic arithmetic, so the
    // risk is day COUNTING around DST: a 23-hour and a 25-hour day
    // must each count as exactly one day in averages.

    func testSummarizeAcrossDSTTransitionsCountsCalendarDays() {
        var newYork = Calendar(identifier: .gregorian)
        newYork.timeZone = TimeZone(identifier: "America/New_York")!
        func nyNoon(_ year: Int, _ month: Int, _ day: Int) -> Date {
            newYork.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
        }
        // Spring forward: Mar 7 -> Mar 9 spans 47 absolute hours but
        // is 2 calendar days; three noon-stamped days summarize as 3.
        let spring = [nyNoon(2026, 3, 7), nyNoon(2026, 3, 8), nyNoon(2026, 3, 9)]
        XCTAssertEqual(DateHelpers.daysBetween(spring[0], spring[2], calendar: newYork), 2)
        let springDays = spring.map { DayEnergy(date: $0, burned: 2500, eaten: 2000) }
        let springSummary = DeficitEngine.summarize(days: springDays)
        XCTAssertEqual(springSummary.days, 3)
        XCTAssertEqual(springSummary.netKcal, 1500, accuracy: 0.001)
        XCTAssertEqual(springSummary.averageDailyNet, 500, accuracy: 0.001)

        // Fall back: Oct 31 -> Nov 2 spans 49 absolute hours, 2 days.
        let fall = [nyNoon(2026, 10, 31), nyNoon(2026, 11, 1), nyNoon(2026, 11, 2)]
        XCTAssertEqual(DateHelpers.daysBetween(fall[0], fall[2], calendar: newYork), 2)
        let fallDays = fall.map { DayEnergy(date: $0, burned: 2000, eaten: 2300) }
        let fallSummary = DeficitEngine.summarize(days: fallDays)
        XCTAssertEqual(fallSummary.days, 3)
        XCTAssertEqual(fallSummary.netKcal, -900, accuracy: 0.001)
        XCTAssertEqual(fallSummary.averageDailyNet, -300, accuracy: 0.001)
    }

    // MARK: - HealthKit denied AFTER some use (engine-level seam)
    //
    // The only persona test is the fresh -seedNoHealth UI test.
    // HealthKitManager itself needs a device, so the testable claim
    // is the engine's: a user whose Watch values drop to zero (access
    // revoked after months of use) still gets a correct day from
    // WHOOP + manual data — history is not required for today to work.

    func testBurnWorksOnWhoopAndManualWhenWatchValuesVanish() {
        let inputs = BurnInputs(whoopTotalKcal: 2500, whoopCoverageFraction: 1.0,
                                watchActiveKcal: 0, watchRestingKcal: 0,
                                manualUnmatchedKcal: 0, estimatedRestingKcal: 1600)
        let result = Reconciliation.dailyBurn(inputs, mode: .smartBlend, conservativeFraction: 1)
        XCTAssertEqual(result.totalKcal, 2500, accuracy: 0.001)
        XCTAssertEqual(result.sourceLabel, "Smart Blend · WHOOP")

        let watchMode = Reconciliation.dailyBurn(
            BurnInputs(manualUnmatchedKcal: 350, estimatedRestingKcal: 1600),
            mode: .watch, conservativeFraction: 1)
        XCTAssertEqual(watchMode.totalKcal, 350, accuracy: 0.001)
    }

    // MARK: - Conservative mode never touches resting calories
    //
    // Covered for fractions 0.75/0.8 in ReconciliationTests. The
    // hostile edges — fraction 0 and NaN — were not covered.

    func testConservativeZeroFractionZeroesActiveButNotResting() {
        let inputs = BurnInputs(watchActiveKcal: 800, watchRestingKcal: 1600)
        let result = Reconciliation.dailyBurn(inputs, mode: .watch, conservativeFraction: 0)
        XCTAssertEqual(result.restingKcal, 1600, accuracy: 0.001)
        XCTAssertLessThan(result.activeKcal, 1) // clamped to 0.0001, not negative
        XCTAssertGreaterThanOrEqual(result.activeKcal, 0)
        XCTAssertEqual(result.totalKcal, result.restingKcal + result.activeKcal, accuracy: 0.001)
    }

    func testConservativeNaNFractionMeansOffAndRestingUntouched() {
        let inputs = BurnInputs(watchActiveKcal: 800, watchRestingKcal: 1600)
        let result = Reconciliation.dailyBurn(inputs, mode: .watch, conservativeFraction: .nan)
        XCTAssertEqual(result.totalKcal, 2400, accuracy: 0.001)
        XCTAssertEqual(result.restingKcal, 1600, accuracy: 0.001)
        XCTAssertFalse(result.breakdown.contains { $0.label == "Conservative adjustment" })
    }

    // MARK: - Adaptive adjustment clamps at extremes
    //
    // Covered for ordinary overshoots in NutritionMathTests. Extreme
    // observed changes / intakes must still respect the ±150 cap and
    // the 1200 floor.

    func testAdaptiveClampHoldsAtExtremeInputs() {
        let wild = NutritionMath.adaptiveAdjustment(
            currentTarget: 2200, avgDailyIntake: 10000,
            observedWeightChangeKgPerWeek: -5, goal: .lose, rateKgPerWeek: 0.5)
        XCTAssertLessThanOrEqual(abs(wild.newTarget - 2200), 150.001)
        XCTAssertGreaterThanOrEqual(wild.newTarget, 1200)

        let zeroIntake = NutritionMath.adaptiveAdjustment(
            currentTarget: 1300, avgDailyIntake: 0,
            observedWeightChangeKgPerWeek: 5, goal: .gain, rateKgPerWeek: 0.25)
        XCTAssertLessThanOrEqual(abs(zeroIntake.newTarget - 1300), 150.001)
        XCTAssertGreaterThanOrEqual(zeroIntake.newTarget, 1200)
    }

    // MARK: - Insights 14-day gate (13 hidden, 14 shown)
    //
    // DeficitEngine.realityCheck's 14-day gate is tested; the
    // computeInsights gate in AppState+Energy had NO tests at all.
    // Seam: an in-memory ModelContainer wired into AppState.shared.
    // Only the protein insight can fire here (strain and
    // sleepPerformance are left nil, disabling the other two paths).

    private func makeInsightsContainer() throws -> ModelContainer {
        let schema = Schema([
            UserProfile.self, FoodEntry.self, WorkoutSession.self,
            ExerciseSetEntry.self, WeightEntry.self, MeasurementEntry.self,
            CustomFood.self, SavedMeal.self, Recipe.self,
            WorkoutTemplate.self, ProgressPhoto.self, WhoopDay.self,
        ])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        return try ModelContainer(for: schema, configurations: [config])
    }

    @MainActor
    private func seedInsightDays(context: ModelContext, whoopDayCount: Int) {
        let calendar = Calendar.current
        let base = calendar.date(from: DateComponents(year: 2026, month: 6, day: 1))!
        for index in 0..<whoopDayCount {
            let day = calendar.date(byAdding: .day, value: index, to: base)!
            let whoopDay = WhoopDay()
            whoopDay.dayStart = day
            whoopDay.recoveryScore = 75
            context.insert(whoopDay)
            // Yesterday's food for this recovery day: alternate
            // protein-target hits (120 g) and misses (10 g).
            let foodDay = calendar.date(byAdding: .day, value: -1, to: day)!
            let entry = FoodEntry()
            entry.date = foodDay.addingTimeInterval(12 * 3600)
            entry.dayStart = calendar.startOfDay(for: foodDay)
            entry.name = "Audit meal"
            entry.protein = index % 2 == 0 ? 120 : 10
            entry.calories = 500
            context.insert(entry)
        }
        try? context.save()
    }

    @MainActor
    func testInsightsHiddenAtThirteenDays() throws {
        let container = try makeInsightsContainer()
        let context = container.mainContext
        seedInsightDays(context: context, whoopDayCount: 13)
        let profile = UserProfile()
        profile.proteinTargetOverride = 100 // hit threshold: 90 g
        let previous = AppState.shared.modelContext
        AppState.shared.modelContext = context
        defer { AppState.shared.modelContext = previous }
        let insights = AppState.shared.computeInsights(profile: profile, currentWeightKg: 80)
        XCTAssertTrue(insights.isEmpty,
                      "13 paired days must not produce insights, got \(insights.map(\.title))")
    }

    @MainActor
    func testInsightsShownAtFourteenDays() throws {
        let container = try makeInsightsContainer()
        let context = container.mainContext
        seedInsightDays(context: context, whoopDayCount: 14)
        let profile = UserProfile()
        profile.proteinTargetOverride = 100
        let previous = AppState.shared.modelContext
        AppState.shared.modelContext = context
        defer { AppState.shared.modelContext = previous }
        let insights = AppState.shared.computeInsights(profile: profile, currentWeightKg: 80)
        XCTAssertTrue(insights.contains { $0.title == "Protein and recovery" },
                      "14 paired days must produce the protein insight, got \(insights.map(\.title))")
    }

    // MARK: - CSV export content correctness
    //
    // CSVExport had NO tests in any file. These pin the header, the
    // sort order, the escaping, and the rounding — content, not just
    // "a string was produced".

    func testFoodCSVHeaderSortingEscapingAndRounding() {
        let later = FoodEntry()
        later.date = Date(timeIntervalSince1970: 1_700_003_600)
        later.mealRaw = MealType.lunch.rawValue
        later.name = "Rice"
        later.servings = 1
        later.calories = 200.4
        later.protein = 4; later.carbs = 45; later.fat = 0
        later.source = "manual"

        let earlier = FoodEntry()
        earlier.date = Date(timeIntervalSince1970: 1_700_000_000)
        earlier.mealRaw = MealType.breakfast.rawValue
        earlier.name = "Eggs, \"large\""
        earlier.servings = 2
        earlier.calories = 200.6 // must round to 201 in the export
        earlier.protein = 12; earlier.carbs = 1; earlier.fat = 10
        earlier.source = "typed"

        let csv = CSVExport.foodCSV(entries: [later, earlier])
        let lines = csv.components(separatedBy: "\n")
        XCTAssertEqual(lines.count, 3)
        XCTAssertEqual(lines[0],
                       "date,meal,name,servings,calories,protein_g,carbs_g,fat_g,fiber_g,sugar_g,sodium_mg,water_ml,source")
        // Sorted ascending by date despite reversed input order.
        XCTAssertTrue(lines[1].contains("Breakfast"), lines[1])
        XCTAssertTrue(lines[2].contains("Lunch"), lines[2])
        // RFC-4180 escaping: comma + quotes force quoting, quotes double.
        XCTAssertTrue(lines[1].contains("\"Eggs, \"\"large\"\"\""), lines[1])
        // Calories are rounded whole numbers in the export.
        XCTAssertTrue(lines[1].contains(",201,"), lines[1])
        XCTAssertTrue(lines[2].contains(",200,"), lines[2])
    }

    func testWorkoutsCSVSetRowsAndEmptySessionRow() {
        let session = WorkoutSession()
        session.startDate = Date(timeIntervalSince1970: 1_700_000_000)
        session.endDate = Date(timeIntervalSince1970: 1_700_003_600)
        session.title = "Push, Day"
        session.source = "manual"
        let set1 = ExerciseSetEntry()
        set1.exerciseName = "Bench Press"; set1.orderIndex = 0
        set1.reps = 8; set1.weightKg = 83.91
        let set2 = ExerciseSetEntry()
        set2.exerciseName = "Bench Press"; set2.orderIndex = 1
        set2.reps = 5; set2.weightKg = 92.99
        session.sets = [set2, set1] // stored out of order on purpose

        let empty = WorkoutSession()
        empty.startDate = Date(timeIntervalSince1970: 1_700_010_000)
        empty.endDate = Date(timeIntervalSince1970: 1_700_010_600)
        empty.title = "Empty"
        empty.source = "watch"
        empty.sets = []

        let csv = CSVExport.workoutsCSV(sessions: [empty, session])
        let lines = csv.components(separatedBy: "\n")
        XCTAssertEqual(lines[0],
                       "start,end,title,source,exercise,set,reps,weight_kg,duration_sec,distance_km,rpe")
        XCTAssertEqual(lines.count, 4) // header + 2 set rows + 1 empty row
        XCTAssertTrue(lines[1].contains("\"Push, Day\""), lines[1])
        XCTAssertTrue(lines[1].contains(",1,8,83.91,"), lines[1])
        XCTAssertTrue(lines[2].contains(",2,5,92.99,"), lines[2])
        XCTAssertTrue(lines[3].contains("Empty"), lines[3])
    }

    func testWeightsCSVSortsAndLeavesMissingBodyFatEmpty() {
        let heavier = WeightEntry()
        heavier.date = Date(timeIntervalSince1970: 1_700_010_000)
        heavier.weightKg = 81.5
        heavier.bodyFatPct = 0.18
        let lighter = WeightEntry()
        lighter.date = Date(timeIntervalSince1970: 1_700_000_000)
        lighter.weightKg = 80.0
        lighter.bodyFatPct = nil

        let csv = CSVExport.weightsCSV(entries: [heavier, lighter])
        let lines = csv.components(separatedBy: "\n")
        XCTAssertEqual(lines[0], "date,weight_kg,body_fat_pct")
        XCTAssertEqual(lines.count, 3)
        XCTAssertTrue(lines[1].contains(",80.0,"), lines[1])
        XCTAssertTrue(lines[1].hasSuffix(","), lines[1]) // nil body fat -> empty field
        XCTAssertTrue(lines[2].contains(",81.5,0.18"), lines[2])
    }

    // MARK: - Saved-meal re-log must not double-multiply servings
    //
    // The fixed bug (launch report #7): entry nutrients are already
    // totals; SavedMealsView.saveMeal stores servings = 1 and
    // logMeal re-applies `nutrients * servings`. The View methods are
    // private, so these pin the model-level math both rely on:
    // SavedMeal.totalNutrients and the `* servings` re-log expression.

    func testSavedMealTotalsDoNotDoubleMultiply() {
        // One logged entry: 2 servings were already folded into its
        // nutrient totals (e.g. 2 eggs = 140 kcal stored as 140).
        let entryTotals = NutrientSet(calories: 140, protein: 12, carbs: 1, fat: 10)
        let meal = SavedMeal()
        meal.name = "Audit breakfast"
        // Exactly the saveMeal convention: servings = 1, totals intact.
        meal.items = [SavedMealItem(name: "Egg", servings: 1, nutrients: entryTotals)]
        XCTAssertEqual(meal.totalNutrients, entryTotals)
        // Exactly the logMeal re-log expression:
        let relogged = meal.items[0].nutrients * meal.items[0].servings
        XCTAssertEqual(relogged, entryTotals)
        // JSON round-trip through itemsJSON preserves the invariant.
        XCTAssertEqual(meal.items.count, 1)
        XCTAssertEqual(meal.items[0].servings, 1, accuracy: 0.001)
        XCTAssertEqual(meal.items[0].nutrients, entryTotals)
    }

    func testSavedMealServingsMultiplyOnlyPerServingNutrients() {
        // The other convention: nutrients are PER serving and servings
        // carries the count. totalNutrients must scale exactly once.
        let perServing = NutrientSet(calories: 70, protein: 6, carbs: 0.5, fat: 5)
        let meal = SavedMeal()
        meal.items = [SavedMealItem(name: "Egg", servings: 2, nutrients: perServing)]
        XCTAssertEqual(meal.totalNutrients, perServing * 2)
        XCTAssertEqual(meal.totalNutrients.calories, 140, accuracy: 0.001)
    }

    // MARK: - Parser absurd inputs
    //
    // WorkoutParserTests covers 99999 lb, negative weight, emoji.
    // Missing: negative reps, zero reps/weight, 10,000-char input,
    // and every FoodParser absurdity (no clamp exists there at all).

    func testWorkoutParserRejectsNegativeReps() {
        let result = WorkoutParser.parse("bench 185x-8")
        XCTAssertTrue(result.exercises.isEmpty)
    }

    func testWorkoutParserRejectsZeroRepsAndZeroWeight() {
        XCTAssertTrue(WorkoutParser.parse("bench 185x0").exercises.isEmpty)
        XCTAssertTrue(WorkoutParser.parse("squat 0x5").exercises.isEmpty)
    }

    func testWorkoutParserSurvivesTenThousandCharacters() {
        let long = String(String(repeating: "bench 185x8, ", count: 800).prefix(10000))
        XCTAssertEqual(long.count, 10000)
        let result = WorkoutParser.parse(long)
        XCTAssertFalse(result.exercises.isEmpty)
        XCTAssertEqual(result.exercises[0].name, "Bench Press")
        for exercise in result.exercises {
            for set in exercise.sets {
                XCTAssertLessThanOrEqual(set.weightKg ?? 0, 2000)
                XCTAssertLessThanOrEqual(set.reps ?? 0, 1000)
            }
        }
        let garbage = WorkoutParser.parse(String(repeating: "a", count: 10000))
        XCTAssertTrue(garbage.exercises.isEmpty)
    }

    func testFoodParserSurvivesTenThousandCharacters() {
        let long = String(String(repeating: "rice, ", count: 1700).prefix(10000))
        let items = FoodParser.parse(long)
        XCTAssertFalse(items.isEmpty)
        for item in items {
            XCTAssertTrue(item.nutrients.calories.isFinite)
            XCTAssertGreaterThanOrEqual(item.confidence, 0)
        }
        XCTAssertTrue(FoodParser.parse(String(repeating: "🔥", count: 5000)).isEmpty)
    }

    func testFoodParserAbsurdQuantityIsClamped() {
        // FIXED during the adversarial audit: FoodParser clamps the
        // parsed quantity to a 999 ceiling, so "99999 eggs" logs at
        // most 999 x the per-egg nutrients (999 x 70 kcal) instead of
        // a seven-million-calorie entry. The confirm screen shows the
        // clamped amount for editing.
        let items = FoodParser.parse("99999 eggs")
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].quantity, 999, accuracy: 0.001)
        XCTAssertEqual(items[0].nutrients.calories, 999 * 70, accuracy: 0.01)
        XCTAssertTrue(items[0].nutrients.calories.isFinite)
    }

    func testFoodParserNegativeQuantityFallsBackToOne() {
        // CHARACTERIZATION: "-2 eggs" matches no quantity pattern, so
        // the minus is silently dropped and one egg is logged.
        let items = FoodParser.parse("-2 eggs")
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].nutrients.calories, 70, accuracy: 0.001)
    }
}
