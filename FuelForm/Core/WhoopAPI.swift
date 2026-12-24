import Foundation
import Security
import os

// MARK: - Errors

public enum WhoopError: Error, Equatable {
    case notConfigured
    /// No token in the Keychain — the user has not connected WHOOP.
    case notConnected
    /// Non-200 HTTP response (after retries where applicable).
    case http(Int)
    /// HTTP 429 persisted through all backoff retries.
    case rateLimited
    /// Response body could not be decoded.
    case decoding
    /// Transport-level failure.
    case network
}

// MARK: - Token store (Keychain only)

/// Persists WHOOP OAuth tokens in the iOS Keychain. Tokens are never
/// written to UserDefaults or any file.
public actor WhoopTokenStore {

    public static let service = "com.fuelform.app.whoop"

    private enum Account {
        static let accessToken = "access_token"
        static let refreshToken = "refresh_token"
        static let expiry = "expiry"
    }

    public init() {}

    // MARK: Public API

    public func save(accessToken: String, refreshToken: String?, expiry: Date) {
        set(accessToken, account: Account.accessToken)
        if let refreshToken {
            set(refreshToken, account: Account.refreshToken)
        }
        set(String(expiry.timeIntervalSince1970), account: Account.expiry)
    }

    public func loadAccessToken() -> String? { get(account: Account.accessToken) }

    public func loadRefreshToken() -> String? { get(account: Account.refreshToken) }

    public func loadExpiry() -> Date? {
        guard let raw = get(account: Account.expiry),
              let seconds = TimeInterval(raw) else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }

    public var hasToken: Bool { loadAccessToken() != nil }

    public func clear() {
        delete(account: Account.accessToken)
        delete(account: Account.refreshToken)
        delete(account: Account.expiry)
    }

    // MARK: Keychain primitives

    private var memoryFallback: [String: String] = [:]

    private func baseQuery(account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: account,
        ]
    }

    private func set(_ value: String, account: String) {
        if keychainSet(value, account: account) {
            memoryFallback[account] = nil
        } else {
            memoryFallback[account] = value
        }
    }

    /// Writes to the Keychain; returns whether the value landed.
    private func keychainSet(_ value: String, account: String) -> Bool {
        let data = Data(value.utf8)
        let query = baseQuery(account: account)
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecSuccess { return true }
        guard status == errSecItemNotFound else { return false }
        var addQuery = query
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] =
            kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(addQuery as CFDictionary, nil) == errSecSuccess
    }

    private func get(account: String) -> String? {
        if let value = keychainGet(account: account) { return value }
        return memoryFallback[account]
    }

    private func keychainGet(account: String) -> String? {
        var query = baseQuery(account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func delete(account: String) {
        SecItemDelete(baseQuery(account: account) as CFDictionary)
        memoryFallback[account] = nil
    }
}

// MARK: - Token response

private struct WhoopTokenResponse: Decodable {
    let accessToken: String
    let refreshToken: String?
    let expiresIn: TimeInterval
    let tokenType: String?

    private enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case expiresIn = "expires_in"
        case tokenType = "token_type"
    }
}

// MARK: - API client

public final class WhoopAPI: @unchecked Sendable {

    private let session: URLSession
    private let tokenStore: WhoopTokenStore
    private let decoder = WhoopJSON.makeDecoder()
    private let calendar: Calendar

    private let refreshState = OSAllocatedUnfairLock<Task<Void, Error>?>(initialState: nil)

    public init(session: URLSession = .shared,
                tokenStore: WhoopTokenStore = WhoopTokenStore(),
                calendar: Calendar = .current) {
        self.session = session
        self.tokenStore = tokenStore
        self.calendar = calendar
    }

    /// True when an access token is stored (says nothing about
    /// whether it is still valid — expiry triggers a refresh on use).
    public var isConnected: Bool {
        get async { await tokenStore.hasToken }
    }

    // MARK: OAuth

    public func exchangeCode(_ code: String, codeVerifier: String? = nil) async throws {
        let response: WhoopTokenResponse
        switch WhoopConfig.dataSource {
        case .mock:
            guard let clientID = WhoopConfig.activeClientID,
                  let clientSecret = WhoopConfig.activeClientSecret else {
                throw WhoopError.notConfigured
            }
            var fields: [(String, String)] = [
                ("grant_type", "authorization_code"),
                ("code", code),
                ("redirect_uri", WhoopConfig.redirectURI),
                ("client_id", clientID),
                ("client_secret", clientSecret),
            ]
            if let codeVerifier {
                fields.append(("code_verifier", codeVerifier))
            }
            response = try await postTokenForm(fields: fields)
        case .live:
            var payload: [String: String] = [
                "grant_type": "authorization_code",
                "code": code,
                "redirect_uri": WhoopConfig.redirectURI,
            ]
            if let codeVerifier {
                payload["code_verifier"] = codeVerifier
            }
            response = try await postTokenRelay(
                endpoint: WhoopConfig.tokenEndpoint, payload: payload)
        }
        await store(response)
    }

    public func refreshIfNeeded() async throws {
        guard await tokenStore.loadAccessToken() != nil else { return }
        let expiry = await tokenStore.loadExpiry()
        if let expiry, expiry.timeIntervalSinceNow > 60 { return }
        try await performRefresh()
    }

    /// Forces a refresh using the stored refresh token. WHOOP rotates
    /// both tokens on refresh; the new pair replaces the old.
    public func refreshToken() async throws {
        try await performRefresh()
    }

    private func performRefresh() async throws {
        // Coalesce concurrent refreshes into one in-flight task.
        let task: Task<Void, Error> = refreshState.withLock { state in
            if let existing = state { return existing }
            let created = Task<Void, Error> { [self] in
                defer { self.refreshState.withLock { $0 = nil } }
                try await self.doRefresh()
            }
            state = created
            return created
        }
        try await task.value
    }

    private func doRefresh() async throws {
        guard let refreshToken = await tokenStore.loadRefreshToken() else {
            throw WhoopError.notConnected
        }
        let response: WhoopTokenResponse
        do {
            switch WhoopConfig.dataSource {
            case .mock:
                guard let clientID = WhoopConfig.activeClientID,
                      let clientSecret = WhoopConfig.activeClientSecret else {
                    throw WhoopError.notConfigured
                }
                // WHOOP's documented refresh payload also carries
                // scope=offline; the mock mirrors that shape.
                let fields: [(String, String)] = [
                    ("grant_type", "refresh_token"),
                    ("refresh_token", refreshToken),
                    ("client_id", clientID),
                    ("client_secret", clientSecret),
                    ("scope", "offline"),
                ]
                response = try await postTokenForm(fields: fields)
            case .live:
                response = try await postTokenRelay(
                    endpoint: WhoopConfig.refreshEndpoint,
                    payload: [
                        "grant_type": "refresh_token",
                        "refresh_token": refreshToken,
                    ])
            }
        } catch let error as WhoopError {
            if case .http(let status) = error, status == 400 || status == 401 {
                await tokenStore.clear()
            }
            throw error
        }
        await store(response)
    }

    private func store(_ response: WhoopTokenResponse) async {
        let expiry = Date().addingTimeInterval(response.expiresIn)
        await tokenStore.save(accessToken: response.accessToken,
                              refreshToken: response.refreshToken,
                              expiry: expiry)
    }

    private func postTokenForm(fields: [(String, String)]) async throws -> WhoopTokenResponse {
        var request = URLRequest(url: WhoopConfig.tokenEndpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/x-www-form-urlencoded",
                         forHTTPHeaderField: "Content-Type")
        request.setValue("FuelForm/1.0", forHTTPHeaderField: "User-Agent")
        request.httpBody = Data(Self.formEncode(fields).utf8)

        let (data, response) = try await send(request)
        return try decodeTokenResponse(data: data, response: response)
    }

    private func postTokenRelay(endpoint: URL,
                                payload: [String: String]) async throws -> WhoopTokenResponse {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("FuelForm/1.0", forHTTPHeaderField: "User-Agent")
        guard let body = try? JSONSerialization.data(withJSONObject: payload) else {
            throw WhoopError.network
        }
        request.httpBody = body

        let (data, response) = try await send(request)
        return try decodeTokenResponse(data: data, response: response)
    }

    private func decodeTokenResponse(data: Data, response: URLResponse) throws -> WhoopTokenResponse {
        guard let http = response as? HTTPURLResponse else { throw WhoopError.network }
        if http.statusCode == 429 { throw WhoopError.rateLimited }
        guard http.statusCode == 200 else { throw WhoopError.http(http.statusCode) }
        do {
            return try decoder.decode(WhoopTokenResponse.self, from: data)
        } catch {
            throw WhoopError.decoding
        }
    }

    public func disconnect() async {
        if let token = await tokenStore.loadAccessToken() {
            var request = URLRequest(
                url: WhoopConfig.apiBaseEndpoint.appendingPathComponent("user/access"))
            request.httpMethod = "DELETE"
            request.timeoutInterval = 20
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.setValue("FuelForm/1.0", forHTTPHeaderField: "User-Agent")
            _ = try? await send(request)
        }
        await tokenStore.clear()
    }

    // MARK: Day fetching

    /// The bundle for one calendar day, or nil when WHOOP has no
    /// cycle starting that day.
    public func fetchDay(date: Date) async throws -> WhoopDayBundle? {
        let start = calendar.startOfDay(for: date)
        guard let end = calendar.date(byAdding: .day, value: 1, to: start) else {
            throw WhoopError.network
        }
        let bundles = try await fetchDays(start: start, end: end)
        return bundles.first { calendar.isDate($0.date, inSameDayAs: date) }
    }

    public func fetchDays(start: Date, end: Date) async throws -> [WhoopDayBundle] {
        try await refreshIfNeeded()
        guard await tokenStore.loadAccessToken() != nil else {
            throw WhoopError.notConnected
        }

        // Sleep for the cycle starting on `start` began the previous
        // evening, so widen the sleep window backwards by one day.
        let sleepStart = calendar.date(byAdding: .day, value: -1, to: start) ?? start

        async let cyclesFetch = fetchCollection(
            path: "cycle", start: start, end: end, as: WhoopCycle.self)
        async let recoveriesFetch = fetchCollection(
            path: "recovery", start: start, end: end, as: WhoopRecovery.self)
        async let sleepsFetch = fetchCollection(
            path: "activity/sleep", start: sleepStart, end: end, as: WhoopSleep.self)
        async let workoutsFetch = fetchCollection(
            path: "activity/workout", start: start, end: end, as: WhoopWorkout.self)

        let cycles = try await cyclesFetch
        let recoveries = try await recoveriesFetch
        let sleeps = try await sleepsFetch
        let workouts = try await workoutsFetch

        let recoveryByCycle = Dictionary(recoveries.map { ($0.cycleId, $0) },
                                         uniquingKeysWith: { first, _ in first })
        let sleepByID = Dictionary(sleeps.map { ($0.id, $0) },
                                   uniquingKeysWith: { first, _ in first })

        return cycles.map { cycle in
            let dayStart = calendar.startOfDay(for: cycle.start)
            let recovery = recoveryByCycle[cycle.id]

            // Sleep join: prefer the recovery's sleep_id, then the
            // sleep's own cycle_id, then the night ending that
            // morning (sleep end in [day 00:00, day 12:00]).
            var sleep: WhoopSleep?
            if let sleepID = recovery?.sleepId {
                sleep = sleepByID[sleepID]
            }
            if sleep == nil {
                sleep = sleeps.first { $0.cycleId == cycle.id }
            }
            if sleep == nil, let noon = calendar.date(byAdding: .hour, value: 12, to: dayStart) {
                sleep = sleeps.first { $0.end >= dayStart && $0.end <= noon }
            }

            let dayWorkouts = workouts
                .filter { calendar.isDate($0.start, inSameDayAs: dayStart) }
                .sorted { $0.start < $1.start }

            return WhoopDayBundle(date: dayStart, cycle: cycle,
                                  recovery: recovery, sleep: sleep,
                                  workouts: dayWorkouts)
        }
        .sorted { $0.date < $1.date }
    }

    // MARK: Profile / body

    public func fetchProfile() async throws -> WhoopProfile {
        let data = try await authorizedGET(path: "user/profile/basic")
        do { return try decoder.decode(WhoopProfile.self, from: data) }
        catch { throw WhoopError.decoding }
    }

    public func fetchBody() async throws -> WhoopBody {
        let data = try await authorizedGET(path: "user/measurement/body")
        do { return try decoder.decode(WhoopBody.self, from: data) }
        catch { throw WhoopError.decoding }
    }

    // MARK: Collection fetching with pagination

    private func fetchCollection<Element: Decodable & Equatable>(
        path: String, start: Date, end: Date, as type: Element.Type
    ) async throws -> [Element] {
        var all: [Element] = []
        var nextToken: String?
        var pageCount = 0
        repeat {
            var query: [(String, String)] = [
                ("start", WhoopDateParser.string(from: start)),
                ("end", WhoopDateParser.string(from: end)),
                ("limit", "25"),
            ]
            if let nextToken { query.append(("nextToken", nextToken)) }
            let data = try await authorizedGET(path: path, query: query)
            let page: WhoopPage<Element>
            do {
                page = try decoder.decode(WhoopPage<Element>.self, from: data)
            } catch {
                throw WhoopError.decoding
            }
            all.append(contentsOf: page.records)
            nextToken = page.nextToken
            pageCount += 1
        } while nextToken != nil && pageCount < 10
        return all
    }

    // MARK: Authorized GET with 401 / 429 handling

    private func authorizedGET(path: String,
                               query: [(String, String)] = []) async throws -> Data {
        guard let token = await tokenStore.loadAccessToken() else {
            throw WhoopError.notConnected
        }

        var didRefresh = false
        var rateLimitRetries = 0

        while true {
            var components = URLComponents(
                url: WhoopConfig.apiBaseEndpoint.appendingPathComponent(path),
                resolvingAgainstBaseURL: false)
            if !query.isEmpty {
                components?.queryItems = query.map { URLQueryItem(name: $0.0, value: $0.1) }
            }
            guard let url = components?.url else { throw WhoopError.network }

            var request = URLRequest(url: url)
            request.httpMethod = "GET"
            request.timeoutInterval = 20
            request.setValue("FuelForm/1.0", forHTTPHeaderField: "User-Agent")
            let currentToken = await tokenStore.loadAccessToken() ?? token
            request.setValue("Bearer \(currentToken)", forHTTPHeaderField: "Authorization")

            let (data, response) = try await send(request)
            guard let http = response as? HTTPURLResponse else { throw WhoopError.network }

            switch http.statusCode {
            case 200:
                return data
            case 401 where !didRefresh:
                // One refresh, one retry.
                didRefresh = true
                try await performRefresh()
                continue
            case 429 where rateLimitRetries < 3:
                let ladder = UInt64(1 << rateLimitRetries)
                let headerSeconds = http.value(forHTTPHeaderField: "Retry-After")
                    .flatMap { UInt64($0.trimmingCharacters(in: .whitespaces)) }
                let delay = min(headerSeconds ?? ladder, 30)
                rateLimitRetries += 1
                try await Task.sleep(for: .seconds(Int64(delay)))
                continue
            case 429:
                throw WhoopError.rateLimited
            default:
                throw WhoopError.http(http.statusCode)
            }
        }
    }

    // MARK: Transport

    private func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
        do {
            return try await session.data(for: request)
        } catch {
            throw WhoopError.network
        }
    }

    /// application/x-www-form-urlencoded encoding for token requests.
    private static func formEncode(_ fields: [(String, String)]) -> String {
        fields.map { "\(formEscape($0.0))=\(formEscape($0.1))" }
            .joined(separator: "&")
    }

    private static func formEscape(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }
}
