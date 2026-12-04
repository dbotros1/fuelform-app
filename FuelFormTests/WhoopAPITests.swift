import XCTest
@testable import FuelForm

// MARK: - Mock URL protocol
//
// Stubs the network at the URLProtocol layer so WhoopAPI runs its
// real request-building, decoding, retry and pagination code against
// canned responses. Handlers are installed per test.
//
// Most stubbed traffic targets the MOCK data source endpoints
// (https://fuelform-app.netlify.app/api/whoop/...) — the tests set
// WhoopConfig.dataSource = .mock — which proves the mock server only
// needs to mirror the live path shapes under its /api/whoop prefix.
// The live-mode tests instead stub the Cloudflare relay endpoints
// (WhoopConfig.relayBaseURL) and assert the relay request shape:
// JSON, no client secret anywhere.

final class MockURLProtocol: URLProtocol {

    typealias Handler = (URLRequest) throws -> (HTTPURLResponse, Data)

    static var handler: Handler?

    private static let lock = NSLock()
    private static var captured: [URLRequest] = []

    static var requests: [URLRequest] {
        lock.lock()
        defer { lock.unlock() }
        return captured
    }

    static func reset() {
        lock.lock()
        captured = []
        lock.unlock()
        handler = nil
    }

    static func requests(matchingPathSuffix suffix: String) -> [URLRequest] {
        requests.filter { $0.url?.path.hasSuffix(suffix) == true }
    }

    static func response(_ request: URLRequest, status: Int = 200,
                         json: String) -> (HTTPURLResponse, Data) {
        let response = HTTPURLResponse(
            url: request.url!, statusCode: status,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"])!
        return (response, Data(json.utf8))
    }

    override class func canInit(with request: URLRequest) -> Bool { true }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.lock()
        Self.captured.append(request)
        Self.lock.unlock()

        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

/// Reads a request body whether URLSession delivered it as
/// httpBody or httpBodyStream.
private func bodyString(_ request: URLRequest) -> String {
    if let body = request.httpBody { return String(decoding: body, as: UTF8.self) }
    guard let stream = request.httpBodyStream else { return "" }
    stream.open()
    defer { stream.close() }
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 4096)
    while stream.hasBytesAvailable {
        let read = stream.read(&buffer, maxLength: buffer.count)
        if read <= 0 { break }
        data.append(buffer, count: read)
    }
    return String(decoding: data, as: UTF8.self)
}

/// Parses a request body as a JSON string dictionary (the relay
/// request shape). Returns [:] when the body is not a JSON object.
private func jsonBody(_ request: URLRequest) -> [String: String] {
    let raw = bodyString(request)
    guard let data = raw.data(using: .utf8),
          let object = try? JSONSerialization.jsonObject(with: data),
          let dict = object as? [String: String] else { return [:] }
    return dict
}

// MARK: - Fixtures
//
// One physiological day: 2026-09-03 (UTC). Cycle kilojoules 10460
// → exactly 2500.0 kcal. Sleep stages sum to exactly 7.5 h asleep.

private enum Fixtures {

    static let token = """
    { "access_token": "mock-access-token", "expires_in": 3600,
      "refresh_token": "mock-refresh-token", "scope": "offline",
      "token_type": "bearer" }
    """

    static let emptyPage = """
    { "records": [], "next_token": null }
    """

    static let cyclePage = """
    { "records": [
      { "id": 938274, "user_id": 12345,
        "created_at": "2026-09-03T04:31:12.123Z",
        "updated_at": "2026-09-03T12:00:00.000Z",
        "start": "2026-09-03T04:31:12.123Z",
        "end": "2026-09-04T04:29:55.000Z",
        "timezone_offset": "-04:00",
        "score_state": "SCORED",
        "score": { "strain": 14.2, "kilojoules": 10460.0,
                   "average_heart_rate": 118, "max_heart_rate": 178 } }
    ], "next_token": null }
    """

    static let cyclePage2 = """
    { "records": [
      { "id": 938275, "user_id": 12345,
        "created_at": "2026-09-04T04:30:01.000Z",
        "updated_at": "2026-09-04T12:00:00.000Z",
        "start": "2026-09-04T04:30:01.000Z",
        "end": "2026-09-05T04:28:10.000Z",
        "timezone_offset": "-04:00",
        "score_state": "SCORED",
        "score": { "strain": 11.0, "kilojoules": 9200.0,
                   "average_heart_rate": 109, "max_heart_rate": 165 } }
    ], "next_token": null }
    """

    static let cyclePage1Of2 = """
    { "records": [
      { "id": 938274, "user_id": 12345,
        "created_at": "2026-09-03T04:31:12.123Z",
        "updated_at": "2026-09-03T12:00:00.000Z",
        "start": "2026-09-03T04:31:12.123Z",
        "end": "2026-09-04T04:29:55.000Z",
        "timezone_offset": "-04:00",
        "score_state": "SCORED",
        "score": { "strain": 14.2, "kilojoules": 10460.0,
                   "average_heart_rate": 118, "max_heart_rate": 178 } }
    ], "next_token": "page2" }
    """

    static let recoveryPage = """
    { "records": [
      { "cycle_id": 938274,
        "sleep_id": "7f3a2b10-1111-4222-8333-444455556666",
        "user_id": 12345,
        "created_at": "2026-09-03T06:55:10.000Z",
        "updated_at": "2026-09-03T06:55:10.000Z",
        "score_state": "SCORED",
        "score": { "user_calibrating": false, "recovery_score": 67,
                   "resting_heart_rate": 54, "hrv_rmssd_milli": 82.5,
                   "spo2_percentage": 98, "skin_temp_celsius": 33.1 } }
    ], "next_token": null }
    """

    static let sleepPage = """
    { "records": [
      { "id": "7f3a2b10-1111-4222-8333-444455556666",
        "cycle_id": 938274, "user_id": 12345,
        "created_at": "2026-09-03T06:55:05.000Z",
        "updated_at": "2026-09-03T06:55:05.000Z",
        "start": "2026-09-02T23:05:00.000Z",
        "end": "2026-09-03T06:55:00.000Z",
        "timezone_offset": "-04:00",
        "nap": false,
        "score_state": "SCORED",
        "score": {
          "stage_summary": {
            "total_in_bed_time_milli": 28800000,
            "total_awake_time_milli": 1800000,
            "total_no_data_time_milli": 0,
            "total_light_sleep_time_milli": 10800000,
            "total_slow_wave_sleep_time_milli": 5400000,
            "total_rem_sleep_time_milli": 10800000,
            "sleep_cycle_count": 5,
            "disturbance_count": 12 },
          "sleep_needed": {
            "baseline_milli": 28740000,
            "need_from_sleep_debt_milli": 1200000,
            "need_from_recent_strain_milli": 600000,
            "need_from_recent_nap_milli": 0 },
          "respiratory_rate": 14.5,
          "sleep_performance_percentage": 88,
          "sleep_consistency_percentage": 76,
          "sleep_efficiency_percentage": 93.8 } }
    ], "next_token": null }
    """

    // Workout 1 uses the "zone_duration" key, workout 2 the
    // "zone_durations" spelling — the model must accept both.
    static let workoutPage = """
    { "records": [
      { "id": "a1111111-2222-4333-8444-555555555555",
        "user_id": 12345,
        "created_at": "2026-09-03T08:00:05.000Z",
        "updated_at": "2026-09-03T08:00:05.000Z",
        "start": "2026-09-03T07:00:00.000Z",
        "end": "2026-09-03T08:00:00.000Z",
        "timezone_offset": "-04:00",
        "sport_id": 44, "sport_name": "Weightlifting",
        "score_state": "SCORED",
        "score": { "strain": 12.4, "average_heart_rate": 132,
                   "max_heart_rate": 171, "kilojoules": 2100.5,
                   "zone_duration": { "zone_zero_milli": 0,
                                      "zone_one_milli": 600000,
                                      "zone_two_milli": 1200000,
                                      "zone_three_milli": 1200000,
                                      "zone_four_milli": 600000,
                                      "zone_five_milli": 0 } } },
      { "id": "b2222222-3333-4444-8555-666666666666",
        "user_id": 12345,
        "created_at": "2026-09-03T18:15:05.000Z",
        "updated_at": "2026-09-03T18:15:05.000Z",
        "start": "2026-09-03T17:30:00.000Z",
        "end": "2026-09-03T18:15:00.000Z",
        "timezone_offset": "-04:00",
        "sport_id": 0, "sport_name": "Running",
        "score_state": "SCORED",
        "score": { "strain": 15.1, "average_heart_rate": 152,
                   "max_heart_rate": 184, "kilojoules": 2900.0,
                   "zone_durations": { "zone_zero_milli": 0,
                                       "zone_one_milli": 300000,
                                       "zone_two_milli": 600000,
                                       "zone_three_milli": 900000,
                                       "zone_four_milli": 900000,
                                       "zone_five_milli": 0 } } }
    ], "next_token": null }
    """

    static let unscoredCycle = """
    { "id": 938276, "user_id": 12345,
      "created_at": "2026-09-05T04:30:00.000Z",
      "updated_at": "2026-09-05T04:30:00.000Z",
      "start": "2026-09-05T04:30:00.000Z",
      "end": null,
      "timezone_offset": "-04:00",
      "score_state": "PENDING_SCORE",
      "score": null }
    """

    /// One good cycle, one malformed record, one good cycle.
    static let cyclePageWithCorruptRecord = """
    { "records": [
      { "id": 938274, "user_id": 12345,
        "created_at": "2026-09-03T04:31:12.123Z",
        "updated_at": "2026-09-03T12:00:00.000Z",
        "start": "2026-09-03T04:31:12.123Z",
        "end": "2026-09-04T04:29:55.000Z",
        "timezone_offset": "-04:00",
        "score_state": "SCORED",
        "score": { "strain": 14.2, "kilojoules": 10460.0,
                   "average_heart_rate": 118, "max_heart_rate": 178 } },
      { "id": "not-a-number", "start": "garbage", "score_state": 42 },
      { "id": 938275, "user_id": 12345,
        "created_at": "2026-09-04T04:30:01.000Z",
        "updated_at": "2026-09-04T12:00:00.000Z",
        "start": "2026-09-04T04:30:01.000Z",
        "end": "2026-09-05T04:28:10.000Z",
        "timezone_offset": "-04:00",
        "score_state": "SCORED",
        "score": { "strain": 11.0, "kilojoules": 9200.0,
                   "average_heart_rate": 109, "max_heart_rate": 165 } }
    ], "next_token": null }
    """
}

// MARK: - Tests

final class WhoopAPITests: XCTestCase {

    private var suiteName: String!
    private var testDefaults: UserDefaults!
    private var tokenStore: WhoopTokenStore!

    override func setUp() {
        super.setUp()
        // Isolate WhoopConfig's UserDefaults in a unique suite and
        // pin the data source to .mock for every test.
        suiteName = "WhoopAPITests-\(UUID().uuidString)"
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

    // MARK: Helpers

    private func makeAPI() -> WhoopAPI {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return WhoopAPI(session: URLSession(configuration: config),
                        tokenStore: tokenStore, calendar: calendar)
    }

    private func seedTokens(expiry: Date = Date().addingTimeInterval(3600)) async {
        await tokenStore.clear()
        await tokenStore.save(accessToken: "seed-access",
                              refreshToken: "seed-refresh", expiry: expiry)
    }

    private func utc(_ iso: String) -> Date {
        WhoopDateParser.date(from: iso)!
    }

    /// Routes the standard one-day fixtures by path suffix.
    private func installFixtureHandler() {
        MockURLProtocol.handler = { request in
            let path = request.url?.path ?? ""
            if path.hasSuffix("/oauth/oauth2/token") {
                return MockURLProtocol.response(request, json: Fixtures.token)
            }
            if path.hasSuffix("/developer/v2/cycle") {
                return MockURLProtocol.response(request, json: Fixtures.cyclePage)
            }
            if path.hasSuffix("/developer/v2/recovery") {
                return MockURLProtocol.response(request, json: Fixtures.recoveryPage)
            }
            if path.hasSuffix("/developer/v2/activity/sleep") {
                return MockURLProtocol.response(request, json: Fixtures.sleepPage)
            }
            if path.hasSuffix("/developer/v2/activity/workout") {
                return MockURLProtocol.response(request, json: Fixtures.workoutPage)
            }
            return MockURLProtocol.response(request, status: 404, json: "{}")
        }
    }

    // MARK: Config: endpoint switching

    func testEndpointSwitchingBetweenMockAndLive() {
        WhoopConfig.dataSource = .mock
        XCTAssertEqual(WhoopConfig.apiBaseEndpoint.host, "fuelform-app.netlify.app")
        XCTAssertTrue(WhoopConfig.apiBaseEndpoint.path
            .hasPrefix("/api/whoop/developer/v2"))
        XCTAssertEqual(WhoopConfig.apiBaseEndpoint.path, "/api/whoop/developer/v2")
        XCTAssertEqual(WhoopConfig.authorizeEndpoint.host, "fuelform-app.netlify.app")
        XCTAssertEqual(WhoopConfig.tokenEndpoint.host, "fuelform-app.netlify.app")
        XCTAssertEqual(WhoopConfig.tokenEndpoint.path,
                       "/api/whoop/oauth/oauth2/token")
        XCTAssertEqual(WhoopConfig.activeClientID, "fuelform-mock-client")
        XCTAssertEqual(WhoopConfig.activeClientSecret, "fuelform-mock-secret")
        XCTAssertTrue(WhoopConfig.isConfigured)
        // Mock refresh uses the same mock token URL as exchange.
        XCTAssertEqual(WhoopConfig.refreshEndpoint, WhoopConfig.tokenEndpoint)

        WhoopConfig.dataSource = .live
        XCTAssertEqual(WhoopConfig.apiBaseEndpoint.host, "api.prod.whoop.com")
        XCTAssertEqual(WhoopConfig.apiBaseEndpoint.path, "/developer/v2")
        XCTAssertEqual(WhoopConfig.authorizeEndpoint.host, "api.prod.whoop.com")
        // Live token calls go to the Cloudflare relay, never to
        // WHOOP directly, and live mode holds no secret.
        XCTAssertEqual(WhoopConfig.tokenEndpoint.host,
                       WhoopConfig.relayBaseURL.host)
        XCTAssertEqual(WhoopConfig.tokenEndpoint.path, "/oauth/token")
        XCTAssertEqual(WhoopConfig.refreshEndpoint.host,
                       WhoopConfig.relayBaseURL.host)
        XCTAssertEqual(WhoopConfig.refreshEndpoint.path, "/oauth/refresh")
        XCTAssertEqual(WhoopConfig.activeClientID,
                       "f8068800-e617-41f5-af3c-24d8a7e813dc")
        XCTAssertNil(WhoopConfig.activeClientSecret)
        XCTAssertTrue(WhoopConfig.isConfigured)

        // Clean up: removing the stored value restores the default.
        testDefaults.removeObject(forKey: "ff.whoop.dataSource")
    }

    // MARK: Decoding

    func testDecodeCycle() throws {
        let page = try WhoopJSON.makeDecoder().decode(
            WhoopPage<WhoopCycle>.self, from: Data(Fixtures.cyclePage.utf8))
        XCTAssertEqual(page.records.count, 1)
        XCTAssertNil(page.nextToken)
        let cycle = page.records[0]
        XCTAssertEqual(cycle.id, 938274)
        XCTAssertEqual(cycle.scoreState, "SCORED")
        XCTAssertEqual(cycle.score?.strain ?? 0, 14.2, accuracy: 0.001)
        XCTAssertEqual(cycle.score?.kilojoules ?? 0, 10460, accuracy: 0.001)
        XCTAssertEqual(cycle.score?.averageHeartRate, 118)
        // 10460 kJ / 4.184 = exactly 2500 kcal.
        XCTAssertEqual(cycle.kcal ?? 0, 2500.0, accuracy: 0.5)
    }

    func testDecodeRecoveryWithIntegerScoreFields() throws {
        let page = try WhoopJSON.makeDecoder().decode(
            WhoopPage<WhoopRecovery>.self, from: Data(Fixtures.recoveryPage.utf8))
        let recovery = page.records[0]
        XCTAssertEqual(recovery.cycleId, 938274)
        XCTAssertEqual(recovery.sleepId, "7f3a2b10-1111-4222-8333-444455556666")
        // Sent as integers in the fixture; must land as Doubles.
        XCTAssertEqual(recovery.score?.recoveryScore ?? 0, 67, accuracy: 0.001)
        XCTAssertEqual(recovery.score?.restingHeartRate ?? 0, 54, accuracy: 0.001)
        XCTAssertEqual(recovery.score?.hrvRmssdMilli ?? 0, 82.5, accuracy: 0.001)
        XCTAssertEqual(recovery.score?.spo2Percentage ?? 0, 98, accuracy: 0.001)
        XCTAssertEqual(recovery.score?.skinTempCelsius ?? 0, 33.1, accuracy: 0.001)
    }

    func testDecodeSleep() throws {
        let page = try WhoopJSON.makeDecoder().decode(
            WhoopPage<WhoopSleep>.self, from: Data(Fixtures.sleepPage.utf8))
        let sleep = page.records[0]
        XCTAssertEqual(sleep.score?.sleepPerformancePercentage ?? 0, 88, accuracy: 0.001)
        XCTAssertEqual(sleep.score?.sleepEfficiencyPercentage ?? 0, 93.8, accuracy: 0.001)
        XCTAssertEqual(sleep.score?.respiratoryRate ?? 0, 14.5, accuracy: 0.001)
        XCTAssertEqual(sleep.score?.sleepNeeded?.baselineMilli, 28_740_000)
        // Light 3h + SWS 1.5h + REM 3h = 7.5 h asleep.
        XCTAssertEqual(sleep.totalSleepHours ?? 0, 7.5, accuracy: 0.001)
    }

    func testDecodeWorkoutsBothZoneKeySpellings() throws {
        let page = try WhoopJSON.makeDecoder().decode(
            WhoopPage<WhoopWorkout>.self, from: Data(Fixtures.workoutPage.utf8))
        XCTAssertEqual(page.records.count, 2)
        XCTAssertEqual(page.records[0].sportName, "Weightlifting")
        XCTAssertEqual(page.records[0].sportId, 44)
        XCTAssertEqual(page.records[0].score?.zoneDurations["zone_two_milli"], 1_200_000)
        XCTAssertEqual(page.records[1].sportName, "Running")
        XCTAssertEqual(page.records[1].score?.zoneDurations["zone_three_milli"], 900_000)
    }

    func testDecodeUnscoredCycleHasNilScoreAndNilKcal() throws {
        let cycle = try WhoopJSON.makeDecoder().decode(
            WhoopCycle.self, from: Data(Fixtures.unscoredCycle.utf8))
        XCTAssertEqual(cycle.scoreState, "PENDING_SCORE")
        XCTAssertNil(cycle.score)
        XCTAssertNil(cycle.kcal)
        XCTAssertNil(cycle.end)
    }

    // MARK: Scored coverage (D4, Dec 3, 2026)

    private func makeCycle(start: Date, end: Date?, updatedAt: Date,
                           scoreState: String = "SCORED",
                           scored: Bool = true) -> WhoopCycle {
        WhoopCycle(id: 42, userId: 12345, createdAt: start, updatedAt: updatedAt,
                   start: start, end: end, timezoneOffset: "-04:00",
                   scoreState: scoreState,
                   score: scored ? CycleScore(strain: 12, kilojoules: 10460,
                                              averageHeartRate: 110, maxHeartRate: 170)
                                 : nil)
    }

    func testScoredCoverageClosedCycleUsesScoredSpan() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let now = start.addingTimeInterval(48 * 3600)
        // A full closed cycle: 24 scored hours → coverage 1.
        let full = makeCycle(start: start, end: start.addingTimeInterval(24 * 3600),
                             updatedAt: start.addingTimeInterval(24 * 3600))
        XCTAssertEqual(full.scoredCoverageFraction(now: now), 1, accuracy: 0.001)
        // A 12-hour scored span → coverage 0.5.
        let half = makeCycle(start: start, end: start.addingTimeInterval(12 * 3600),
                             updatedAt: start.addingTimeInterval(12 * 3600))
        XCTAssertEqual(half.scoredCoverageFraction(now: now), 0.5, accuracy: 0.001)
    }

    func testScoredCoverageUnscoredCycleIsZero() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let now = start.addingTimeInterval(48 * 3600)
        // PENDING_SCORE with a score object still counts as unscored.
        let pending = makeCycle(start: start, end: start.addingTimeInterval(24 * 3600),
                                updatedAt: start.addingTimeInterval(24 * 3600),
                                scoreState: "PENDING_SCORE")
        XCTAssertEqual(pending.scoredCoverageFraction(now: now), 0, accuracy: 0.001)
        // SCORED state but no score object: nothing was scored.
        let missing = makeCycle(start: start, end: start.addingTimeInterval(24 * 3600),
                                updatedAt: start.addingTimeInterval(24 * 3600),
                                scored: false)
        XCTAssertEqual(missing.scoredCoverageFraction(now: now), 0, accuracy: 0.001)
    }

    func testScoredCoverageOpenCycleFreezesAtLastUpdate() {
        // The stale-cycle case: the cycle is still open and WHOOP
        // last scored it 6 hours in. Twenty hours after the start,
        // coverage reflects the 6 scored hours (0.25), not the 20
        // hours of wall clock the old span-to-now formula reported.
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let cycle = makeCycle(start: start, end: nil,
                              updatedAt: start.addingTimeInterval(6 * 3600))
        let now = start.addingTimeInterval(20 * 3600)
        XCTAssertEqual(cycle.scoredCoverageFraction(now: now), 0.25, accuracy: 0.001)
    }

    func testScoredCoverageNeverExtendsPastNow() {
        // A scored span ending in the future (clock skew) is capped
        // at now: 10 hours in, coverage is 10/24, not 30/24.
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let cycle = makeCycle(start: start, end: start.addingTimeInterval(30 * 3600),
                              updatedAt: start.addingTimeInterval(30 * 3600))
        let now = start.addingTimeInterval(10 * 3600)
        XCTAssertEqual(cycle.scoredCoverageFraction(now: now), 10.0 / 24.0, accuracy: 0.001)
    }

    func testLossyPageDecodeSkipsMalformedRecord() throws {
        let page = try WhoopJSON.makeDecoder().decode(
            WhoopPage<WhoopCycle>.self,
            from: Data(Fixtures.cyclePageWithCorruptRecord.utf8))
        // The corrupt middle record is skipped, not fatal.
        XCTAssertEqual(page.records.map(\.id), [938274, 938275])
    }

    func testAbsurdKilojoulesDecodeWithoutThrowing() throws {
        // The mock deliberately serves bad points; the model layer
        // must decode negative / absurd energy values as-is.
        let json = Fixtures.unscoredCycle
            .replacingOccurrences(of: "\"score_state\": \"PENDING_SCORE\"",
                                  with: "\"score_state\": \"SCORED\"")
            .replacingOccurrences(
                of: "\"score\": null",
                with: "\"score\": { \"strain\": 21.0, \"kilojoule\": -1200.0, \"average_heart_rate\": 118, \"max_heart_rate\": 178 }")
        let negative = try WhoopJSON.makeDecoder().decode(
            WhoopCycle.self, from: Data(json.utf8))
        XCTAssertEqual(negative.score?.kilojoules, -1200)

        let absurdJSON = json.replacingOccurrences(
            of: "\"kilojoule\": -1200.0", with: "\"kilojoule\": 99999.0")
        let absurd = try WhoopJSON.makeDecoder().decode(
            WhoopCycle.self, from: Data(absurdJSON.utf8))
        XCTAssertEqual(absurd.score?.kilojoules, 99999)
    }

    // MARK: fetchDay join

    func testFetchDayJoinsCollectionsIntoBundle() async throws {
        await seedTokens()
        installFixtureHandler()
        let api = makeAPI()

        let bundle = try await api.fetchDay(date: utc("2026-09-03T12:00:00Z"))
        let unwrapped = try XCTUnwrap(bundle)
        XCTAssertEqual(unwrapped.cycle.id, 938274)
        XCTAssertEqual(unwrapped.kcal ?? 0, 2500.0, accuracy: 0.5)
        XCTAssertEqual(unwrapped.recovery?.score?.recoveryScore ?? 0, 67, accuracy: 0.001)
        XCTAssertEqual(unwrapped.sleep?.score?.sleepPerformancePercentage ?? 0,
                       88, accuracy: 0.001)
        XCTAssertEqual(unwrapped.sleepHours ?? 0, 7.5, accuracy: 0.001)
        XCTAssertEqual(unwrapped.workouts.count, 2)
        XCTAssertEqual(unwrapped.date, utc("2026-09-03T00:00:00Z"))

        // Path parity: requests hit the mock base with the exact
        // live path shapes under the /api/whoop prefix.
        let paths = Set(MockURLProtocol.requests.compactMap { $0.url?.path })
        XCTAssertTrue(paths.contains("/api/whoop/developer/v2/cycle"))
        XCTAssertTrue(paths.contains("/api/whoop/developer/v2/recovery"))
        XCTAssertTrue(paths.contains("/api/whoop/developer/v2/activity/sleep"))
        XCTAssertTrue(paths.contains("/api/whoop/developer/v2/activity/workout"))

        // Bearer auth + User-Agent on API requests.
        let cycleRequest = MockURLProtocol.requests
            .first { $0.url?.path.hasSuffix("/cycle") == true }
        XCTAssertEqual(cycleRequest?.value(forHTTPHeaderField: "Authorization"),
                       "Bearer seed-access")
        XCTAssertEqual(cycleRequest?.value(forHTTPHeaderField: "User-Agent"),
                       "FuelForm/1.0")
        await tokenStore.clear()
    }

    func testFetchDayReturnsNilWhenNoCycle() async throws {
        await seedTokens()
        MockURLProtocol.handler = { request in
            MockURLProtocol.response(request, json: Fixtures.emptyPage)
        }
        let api = makeAPI()
        let bundle = try await api.fetchDay(date: utc("2026-09-03T12:00:00Z"))
        XCTAssertNil(bundle)
        await tokenStore.clear()
    }

    // MARK: Token exchange

    func testExchangeCodeRequestShape() async throws {
        MockURLProtocol.handler = { request in
            MockURLProtocol.response(request, json: Fixtures.token)
        }
        let api = makeAPI()
        try await api.exchangeCode("test-auth-code")

        let tokenRequests = MockURLProtocol.requests(
            matchingPathSuffix: "/oauth/oauth2/token")
        XCTAssertEqual(tokenRequests.count, 1)
        let request = tokenRequests[0]
        XCTAssertEqual(request.url?.path, "/api/whoop/oauth/oauth2/token")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"),
                       "application/x-www-form-urlencoded")
        let body = bodyString(request)
        XCTAssertTrue(body.contains("grant_type=authorization_code"), body)
        XCTAssertTrue(body.contains("code=test-auth-code"), body)
        XCTAssertTrue(body.contains("client_id=fuelform-mock-client"), body)
        XCTAssertTrue(body.contains("client_secret=fuelform-mock-secret"), body)
        XCTAssertTrue(body.contains(
            "redirect_uri=fuelform%3A%2F%2Fwhoop-callback"), body)

        // Tokens landed in the Keychain store.
        let stored = await tokenStore.loadAccessToken()
        XCTAssertEqual(stored, "mock-access-token")
        let refresh = await tokenStore.loadRefreshToken()
        XCTAssertEqual(refresh, "mock-refresh-token")
        await tokenStore.clear()
    }

    // MARK: Live relay exchange / refresh
    //
    // Live mode no longer reads any in-app secret: token calls go to
    // the Cloudflare relay as JSON with no client_id / client_secret
    // fields at all — the relay adds both server-side. These tests
    // pin that request shape and the error mapping.

    func testLiveExchangeGoesToRelayWithoutSecret() async throws {
        WhoopConfig.dataSource = .live
        MockURLProtocol.handler = { request in
            MockURLProtocol.response(request, json: Fixtures.token)
        }
        let api = makeAPI()
        try await api.exchangeCode("live-auth-code", codeVerifier: "test-verifier")

        let relayRequests = MockURLProtocol.requests.filter {
            $0.url?.path == "/oauth/token"
        }
        XCTAssertEqual(relayRequests.count, 1)
        let request = relayRequests[0]
        XCTAssertEqual(request.url?.host, WhoopConfig.relayBaseURL.host)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"),
                       "application/json")

        let json = jsonBody(request)
        XCTAssertEqual(json["grant_type"], "authorization_code")
        XCTAssertEqual(json["code"], "live-auth-code")
        XCTAssertEqual(json["redirect_uri"], "fuelform://whoop-callback")
        XCTAssertEqual(json["code_verifier"], "test-verifier")
        // The whole point of the relay: no secret (and no client_id)
        // ever leaves the app in live mode.
        let rawBody = bodyString(request)
        XCTAssertFalse(rawBody.contains("client_secret"), rawBody)
        XCTAssertFalse(rawBody.contains("client_id"), rawBody)
        XCTAssertFalse(rawBody.contains("fuelform-mock-secret"), rawBody)

        // Tokens from the relay response are stored as usual.
        let stored = await tokenStore.loadAccessToken()
        XCTAssertEqual(stored, "mock-access-token")
        await tokenStore.clear()
    }

    func testLiveRefreshGoesToRelayWithoutSecret() async throws {
        WhoopConfig.dataSource = .live
        await seedTokens(expiry: Date().addingTimeInterval(-60))
        MockURLProtocol.handler = { request in
            MockURLProtocol.response(request, json: Fixtures.token)
        }
        let api = makeAPI()
        try await api.refreshIfNeeded()

        let relayRequests = MockURLProtocol.requests.filter {
            $0.url?.path == "/oauth/refresh"
        }
        XCTAssertEqual(relayRequests.count, 1)
        let request = relayRequests[0]
        XCTAssertEqual(request.url?.host, WhoopConfig.relayBaseURL.host)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"),
                       "application/json")

        let json = jsonBody(request)
        XCTAssertEqual(json["grant_type"], "refresh_token")
        XCTAssertEqual(json["refresh_token"], "seed-refresh")
        let rawBody = bodyString(request)
        XCTAssertFalse(rawBody.contains("client_secret"), rawBody)
        XCTAssertFalse(rawBody.contains("client_id"), rawBody)

        // The rotated pair replaced the seeded one.
        let stored = await tokenStore.loadAccessToken()
        XCTAssertEqual(stored, "mock-access-token")
        await tokenStore.clear()
    }

    func testLiveRefreshRelay400ClearsTokensForReconnect() async throws {
        WhoopConfig.dataSource = .live
        await seedTokens(expiry: Date().addingTimeInterval(-60))
        MockURLProtocol.handler = { request in
            MockURLProtocol.response(request, status: 400, json: "{}")
        }
        let api = makeAPI()
        do {
            try await api.refreshToken()
            XCTFail("Expected WhoopError.http(400)")
        } catch let error as WhoopError {
            XCTAssertEqual(error, .http(400))
        }
        // Dead refresh token → stored pair cleared, which is what
        // surfaces the not-connected / "Reconnect WHOOP" state.
        let stored = await tokenStore.loadAccessToken()
        XCTAssertNil(stored)
        await tokenStore.clear()
    }

    func testLiveExchangeRelay429MapsToRateLimited() async throws {
        WhoopConfig.dataSource = .live
        MockURLProtocol.handler = { request in
            MockURLProtocol.response(request, status: 429, json: "{}")
        }
        let api = makeAPI()
        do {
            try await api.exchangeCode("any-code", codeVerifier: "v")
            XCTFail("Expected WhoopError.rateLimited")
        } catch let error as WhoopError {
            XCTAssertEqual(error, .rateLimited)
        }
        await tokenStore.clear()
    }

    // MARK: 401 refresh + retry

    func testUnauthorizedRefreshesOnceAndRetries() async throws {
        await seedTokens()
        MockURLProtocol.handler = { request in
            let path = request.url?.path ?? ""
            if path.hasSuffix("/oauth/oauth2/token") {
                return MockURLProtocol.response(request, json: Fixtures.token)
            }
            if path.hasSuffix("/developer/v2/cycle") {
                // First cycle attempt → 401; after refresh → 200.
                let attempts = MockURLProtocol.requests(
                    matchingPathSuffix: "/developer/v2/cycle").count
                if attempts <= 1 {
                    return MockURLProtocol.response(
                        request, status: 401, json: "{}")
                }
                return MockURLProtocol.response(request, json: Fixtures.cyclePage)
            }
            if path.hasSuffix("/developer/v2/recovery") {
                return MockURLProtocol.response(request, json: Fixtures.recoveryPage)
            }
            if path.hasSuffix("/developer/v2/activity/sleep") {
                return MockURLProtocol.response(request, json: Fixtures.sleepPage)
            }
            if path.hasSuffix("/developer/v2/activity/workout") {
                return MockURLProtocol.response(request, json: Fixtures.workoutPage)
            }
            return MockURLProtocol.response(request, status: 404, json: "{}")
        }
        let api = makeAPI()
        let bundle = try await api.fetchDay(date: utc("2026-09-03T12:00:00Z"))
        XCTAssertNotNil(bundle)
        XCTAssertEqual(MockURLProtocol.requests(
            matchingPathSuffix: "/developer/v2/cycle").count, 2)
        XCTAssertEqual(MockURLProtocol.requests(
            matchingPathSuffix: "/oauth/oauth2/token").count, 1)
        // The stored token is now the refreshed one.
        let stored = await tokenStore.loadAccessToken()
        XCTAssertEqual(stored, "mock-access-token")
        await tokenStore.clear()
    }

    // MARK: 429 backoff

    func testRateLimitExhaustsBackoffAndThrows() async throws {
        await seedTokens()
        MockURLProtocol.handler = { request in
            let path = request.url?.path ?? ""
            if path.hasSuffix("/developer/v2/cycle") {
                return MockURLProtocol.response(
                    request, status: 429, json: "{}")
            }
            return MockURLProtocol.response(request, json: Fixtures.emptyPage)
        }
        let api = makeAPI()
        do {
            _ = try await api.fetchDay(date: utc("2026-09-03T12:00:00Z"))
            XCTFail("Expected WhoopError.rateLimited")
        } catch let error as WhoopError {
            XCTAssertEqual(error, .rateLimited)
        }
        // 1 initial attempt + 3 backoff retries (1s, 2s, 4s).
        XCTAssertEqual(MockURLProtocol.requests(
            matchingPathSuffix: "/developer/v2/cycle").count, 4)
        await tokenStore.clear()
    }

    // MARK: Pagination

    func testPaginationMergesTwoPages() async throws {
        await seedTokens()
        MockURLProtocol.handler = { request in
            let path = request.url?.path ?? ""
            if path.hasSuffix("/developer/v2/cycle") {
                if request.url?.query?.contains("nextToken=page2") == true {
                    return MockURLProtocol.response(
                        request, json: Fixtures.cyclePage2)
                }
                return MockURLProtocol.response(
                    request, json: Fixtures.cyclePage1Of2)
            }
            return MockURLProtocol.response(request, json: Fixtures.emptyPage)
        }
        let api = makeAPI()
        let bundles = try await api.fetchDays(
            start: utc("2026-09-03T00:00:00Z"), end: utc("2026-09-05T00:00:00Z"))
        XCTAssertEqual(bundles.count, 2)
        XCTAssertEqual(bundles.map { $0.cycle.id }, [938274, 938275])
        XCTAssertEqual(MockURLProtocol.requests(
            matchingPathSuffix: "/developer/v2/cycle").count, 2)
        await tokenStore.clear()
    }

    func testLossyFetchSkipsCorruptRecord() async throws {
        await seedTokens()
        MockURLProtocol.handler = { request in
            let path = request.url?.path ?? ""
            if path.hasSuffix("/developer/v2/cycle") {
                return MockURLProtocol.response(
                    request, json: Fixtures.cyclePageWithCorruptRecord)
            }
            return MockURLProtocol.response(request, json: Fixtures.emptyPage)
        }
        let api = makeAPI()
        let bundles = try await api.fetchDays(
            start: utc("2026-09-03T00:00:00Z"), end: utc("2026-09-05T00:00:00Z"))
        XCTAssertEqual(bundles.map { $0.cycle.id }, [938274, 938275])
        await tokenStore.clear()
    }

    // MARK: 90-day mock dataset

    func testMockData90Days() {
        let bundles = WhoopMockData.days90()
        XCTAssertEqual(bundles.count, 90)

        // Deterministic: a second call produces identical data.
        XCTAssertEqual(bundles, WhoopMockData.days90())

        // Consecutive days starting 2026-09-03.
        XCTAssertEqual(bundles.first?.date, utc("2026-09-03T00:00:00Z"))
        XCTAssertEqual(bundles.last?.date, utc("2026-12-01T00:00:00Z"))

        // Day 1 kcal, converted by hand from its kilojoules.
        let day1 = bundles[0]
        let day1KJ = try! XCTUnwrap(day1.cycle.score?.kilojoules)
        XCTAssertEqual(day1.kcal ?? 0, day1KJ / 4.184, accuracy: 0.001)

        // Realistic ranges on every scored day.
        for bundle in bundles where bundle.cycle.score != nil {
            let score = bundle.cycle.score!
            XCTAssertTrue((8...18).contains(score.strain),
                          "strain \(score.strain) out of range")
            XCTAssertTrue((8000...14000).contains(score.kilojoules),
                          "kJ \(score.kilojoules) out of range")
            let recovery = bundle.recovery?.score?.recoveryScore ?? -1
            XCTAssertTrue((30...98).contains(recovery),
                          "recovery \(recovery) out of range")
        }

        // Days 10 and 41 (0-based) are unscored: no kcal.
        XCTAssertEqual(bundles[10].cycle.scoreState, "PENDING_SCORE")
        XCTAssertNil(bundles[10].cycle.score)
        XCTAssertNil(bundles[10].kcal)
        XCTAssertEqual(bundles[41].cycle.scoreState, "PENDING_SCORE")
        XCTAssertNil(bundles[41].kcal)
        // …and their neighbours are scored.
        XCTAssertNotNil(bundles[9].kcal)
        XCTAssertNotNil(bundles[11].kcal)
        XCTAssertNotNil(bundles[42].kcal)
    }
}

// MARK: - 90-day mock dataset generator
//
// Builds 90 days of plausible WHOOP data programmatically for tests
// and previews. Fully deterministic: a seeded LCG drives every
// pseudo-random value and the base date is fixed at 2026-09-03 —
// no Date() / Double.random anywhere.

public enum WhoopMockData {

    /// Linear congruential generator (Numerical Recipes constants).
    private struct LCG {
        var state: UInt64
        mutating func nextUInt() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state >> 11
        }
        /// Uniform Double in [0, 1).
        mutating func nextDouble() -> Double {
            Double(nextUInt() % 1_000_000) / 1_000_000.0
        }
        mutating func nextDouble(in range: ClosedRange<Double>) -> Double {
            range.lowerBound + nextDouble() * (range.upperBound - range.lowerBound)
        }
    }

    public static func days90() -> [WhoopDayBundle] {
        var rng = LCG(state: 0x2F6E_2B1D)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let base = calendar.date(
            from: DateComponents(year: 2026, month: 9, day: 3))!
        let sports = ["Running", "Weightlifting", "Cycling"]

        return (0..<90).map { index in
            let dayStart = calendar.date(byAdding: .day, value: index, to: base)!
            let cycleStart = dayStart.addingTimeInterval(4.5 * 3600)
            let unscored = index == 10 || index == 41

            let strain = rng.nextDouble(in: 8...18)
            let kilojoules = rng.nextDouble(in: 8000...14000)
            let recoveryScore = rng.nextDouble(in: 30...98)
            let restingHR = rng.nextDouble(in: 48...62)
            let hrv = rng.nextDouble(in: 40...120)

            let cycle = WhoopCycle(
                id: 1000 + index, userId: 12345,
                createdAt: cycleStart, updatedAt: cycleStart,
                start: cycleStart,
                end: cycleStart.addingTimeInterval(24 * 3600),
                timezoneOffset: "-04:00",
                scoreState: unscored ? "PENDING_SCORE" : "SCORED",
                score: unscored ? nil : CycleScore(
                    strain: strain, kilojoules: kilojoules,
                    averageHeartRate: 105 + index % 20,
                    maxHeartRate: 160 + index % 25))

            let sleepID = String(
                format: "50000000-0000-4000-8000-%012ld", index)
            let sleep = WhoopSleep(
                id: sleepID, cycleId: cycle.id, userId: 12345,
                createdAt: dayStart.addingTimeInterval(7 * 3600),
                updatedAt: dayStart.addingTimeInterval(7 * 3600),
                start: dayStart.addingTimeInterval(-1 * 3600),
                end: dayStart.addingTimeInterval(6.5 * 3600),
                timezoneOffset: "-04:00", nap: false,
                scoreState: "SCORED",
                score: SleepScore(
                    stageSummary: SleepStageSummary(
                        totalInBedTimeMilli: 28_800_000,
                        totalAwakeTimeMilli: 1_800_000,
                        totalLightSleepTimeMilli: 11_520_000,
                        totalSlowWaveSleepTimeMilli: 5_760_000,
                        totalRemSleepTimeMilli: 9_720_000,
                        sleepCycleCount: 5, disturbanceCount: 9),
                    sleepNeeded: SleepNeeded(
                        baselineMilli: 28_800_000,
                        needFromSleepDebtMilli: 900_000,
                        needFromRecentStrainMilli: 450_000,
                        needFromRecentNapMilli: 0),
                    respiratoryRate: 14.2,
                    sleepPerformancePercentage: 91,
                    sleepEfficiencyPercentage: 93.8))

            let recovery = WhoopRecovery(
                cycleId: cycle.id, sleepId: sleepID, userId: 12345,
                createdAt: dayStart.addingTimeInterval(7 * 3600),
                updatedAt: dayStart.addingTimeInterval(7 * 3600),
                scoreState: unscored ? "PENDING_SCORE" : "SCORED",
                score: unscored ? nil : RecoveryScore(
                    recoveryScore: recoveryScore,
                    restingHeartRate: restingHR,
                    hrvRmssdMilli: hrv,
                    spo2Percentage: 97.5,
                    skinTempCelsius: 33.4))

            var workouts: [WhoopWorkout] = []
            if index % 3 != 2 {
                let workoutStart = dayStart.addingTimeInterval(7 * 3600)
                workouts.append(WhoopWorkout(
                    id: String(format: "60000000-0000-4000-8000-%012ld", index),
                    userId: 12345,
                    createdAt: workoutStart.addingTimeInterval(3600),
                    updatedAt: workoutStart.addingTimeInterval(3600),
                    start: workoutStart,
                    end: workoutStart.addingTimeInterval(3600),
                    timezoneOffset: "-04:00",
                    sportName: sports[index % 3], sportId: index % 3,
                    scoreState: "SCORED",
                    score: WorkoutScore(
                        strain: 12.0, kilojoules: 2400,
                        averageHeartRate: 138, maxHeartRate: 176,
                        zoneDurations: ["zone_zero_milli": 0,
                                        "zone_one_milli": 600_000,
                                        "zone_two_milli": 1_200_000,
                                        "zone_three_milli": 1_200_000,
                                        "zone_four_milli": 600_000,
                                        "zone_five_milli": 0])))
            }

            return WhoopDayBundle(date: dayStart, cycle: cycle,
                                  recovery: recovery, sleep: sleep,
                                  workouts: workouts)
        }
    }
}
