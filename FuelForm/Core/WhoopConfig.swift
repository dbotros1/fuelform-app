import Foundation


public enum WhoopDataSource: String, CaseIterable {
    case mock
    case live
}

public enum WhoopConfig {

    public static var defaults: UserDefaults = .standard

    // MARK: Live identity + relay

    public static let liveClientID = "f8068800-e617-41f5-af3c-24d8a7e813dc"

    public static let relayBaseURL = URL(string: "https://fuelform-whoop-relay.daniel-samir1.workers.dev")!

    /// Relay endpoint for live authorization-code exchange.
    public static let relayTokenURL = relayBaseURL.appendingPathComponent("oauth/token")

    /// Relay endpoint for live refresh-token exchange.
    public static let relayRefreshURL = relayBaseURL.appendingPathComponent("oauth/refresh")

    // MARK: Fixed values

    /// Must be registered as the redirect URI in the WHOOP Developer
    /// Dashboard (and, for the mock, in the mock server's allow-list).
    public static let redirectURI = "fuelform://whoop-callback"

    public static let authorizeURL = URL(string: "https://api.prod.whoop.com/oauth/oauth2/auth")!
    public static let apiBase = URL(string: "https://api.prod.whoop.com/developer/v2")!

    /// FuelForm mock server endpoints (same path shapes as production,
    /// prefixed with /api/whoop on the mock host).
    public static let mockAuthorizeURL = URL(string: "https://fuelform-app.netlify.app/api/whoop/oauth/oauth2/auth")!
    public static let mockTokenURL = URL(string: "https://fuelform-app.netlify.app/api/whoop/oauth/oauth2/token")!
    public static let mockAPIBase = URL(string: "https://fuelform-app.netlify.app/api/whoop/developer/v2")!

    /// Fake demo credentials accepted ONLY by the mock server.
    public static let mockClientID = "fuelform-mock-client"
    public static let mockClientSecret = "fuelform-mock-secret"

    /// OAuth scopes. "offline" is required for WHOOP to issue a
    /// refresh token.
    public static let scopes = "read:cycles read:workout read:recovery read:sleep read:profile read:body_measurement offline"
}

// MARK: - Data source + active endpoints / credentials

public extension WhoopConfig {

    private static var dataSourceKey: String { "ff.whoop.dataSource" }

    /// Which backend the WHOOP integration talks to.
    ///
    /// Stored in UserDefaults key "ff.whoop.dataSource". Defaults:
    /// DEBUG builds default to .mock (developer convenience); every
    /// Release build — TestFlight AND App Store — defaults to .live,
    /// so a real user testing through TestFlight sees their own real
    /// WHOOP data, never demo data, unless they deliberately switch.
    ///
    /// The stored value is honored only in test builds (DEBUG, or a
    /// sandbox/TestFlight receipt), where the gated Developer screen
    /// in Profile (five taps on the version row) exposes the explicit,
    /// clearly labeled Mock/Live switch. An App Store build never
    /// honors a stored toggle value: UserDefaults survive an upgrade
    /// from TestFlight, so a stored .mock would otherwise strand a
    /// release user on the mock backend with no visible way back.
    private static var isTestBuild: Bool {
        #if DEBUG
        return true
        #else
        return Bundle.main.appStoreReceiptURL?.lastPathComponent == "sandboxReceipt"
        #endif
    }

    static var dataSource: WhoopDataSource {
        get {
            if isTestBuild,
               let raw = defaults.string(forKey: dataSourceKey),
               let stored = WhoopDataSource(rawValue: raw) {
                return stored
            }
            return defaultDataSource
        }
        set {
            defaults.set(newValue.rawValue, forKey: dataSourceKey)
        }
    }

    private static var defaultDataSource: WhoopDataSource {
        #if DEBUG
        return .mock
        #else
        return .live
        #endif
    }

    /// OAuth authorization endpoint for the active data source.
    static var authorizeEndpoint: URL {
        dataSource == .mock ? mockAuthorizeURL : authorizeURL
    }

    static var tokenEndpoint: URL {
        dataSource == .mock ? mockTokenURL : relayTokenURL
    }

    static var refreshEndpoint: URL {
        dataSource == .mock ? mockTokenURL : relayRefreshURL
    }

    static var apiBaseEndpoint: URL {
        dataSource == .mock ? mockAPIBase : apiBase
    }

    static var activeClientID: String? {
        dataSource == .mock ? mockClientID : liveClientID
    }

    static var activeClientSecret: String? {
        dataSource == .mock ? mockClientSecret : nil
    }

    static var isConfigured: Bool {
        true
    }
}
