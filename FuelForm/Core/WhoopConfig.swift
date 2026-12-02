import Foundation

// MARK: - WHOOP configuration
//
// Endpoints and credentials are PURELY config-driven. Nothing in the
// WHOOP integration talks to a hard-coded host: every request is built
// from the *Endpoint / active* properties below, which switch between
// the live WHOOP API and the FuelForm mock server based on
// `WhoopConfig.dataSource`.
//
// LIVE CREDENTIALS: Danny has NOT registered a WHOOP developer app yet,
// so there is no client ID / secret. After registering at
// https://developer.whoop.com and creating an app (with redirect URI
// "fuelform://whoop-callback"), create a file named
// "WhoopSecrets.plist" in the app bundle with string keys
// "WhoopClientID" and "WhoopClientSecret". That plist is git-ignored
// and must NEVER be committed; this file only reads it if present.
// Absent plist → live credentials are nil and live mode is unconfigured.
//
// MOCK CREDENTIALS: the demo client ID / secret below are FAKE values
// for the FuelForm mock server only. The mock accepts only these, they
// grant access to nothing real, and they are used ONLY when
// dataSource == .mock.

public enum WhoopDataSource: String, CaseIterable {
    case mock
    case live
}

public enum WhoopConfig {

    /// UserDefaults backing `dataSource`. Exposed as a test seam so
    /// tests can substitute an isolated suite; production code should
    /// never change it. (Declared here, not in the extension below,
    /// because Swift extensions cannot hold stored properties.)
    public static var defaults: UserDefaults = .standard

    // MARK: Secrets (live only, from the git-ignored plist)

    /// Client ID from the bundled WhoopSecrets.plist, nil when absent.
    public static var clientID: String? { secrets?["WhoopClientID"] }

    /// Client secret from the bundled WhoopSecrets.plist, nil when absent.
    public static var clientSecret: String? { secrets?["WhoopClientSecret"] }

    private static let secrets: [String: String]? = {
        guard let url = Bundle.main.url(forResource: "WhoopSecrets", withExtension: "plist"),
              let data = try? Data(contentsOf: url),
              let dict = try? PropertyListSerialization.propertyList(
                from: data, options: [], format: nil) as? [String: String]
        else { return nil }
        return dict
    }()

    // MARK: Fixed values

    /// Must be registered as the redirect URI in the WHOOP Developer
    /// Dashboard (and, for the mock, in the mock server's allow-list).
    public static let redirectURI = "fuelform://whoop-callback"

    /// Live WHOOP production endpoints. Kept as constants so the live
    /// case of the computed *Endpoint properties has a single source.
    public static let authorizeURL = URL(string: "https://api.prod.whoop.com/oauth/oauth2/auth")!
    public static let tokenURL = URL(string: "https://api.prod.whoop.com/oauth/oauth2/token")!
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
    /// Stored in UserDefaults key "ff.whoop.dataSource". When unset,
    /// the default is .mock in DEBUG builds and in TestFlight builds
    /// (app-store receipt named "sandboxReceipt"), and .live in App
    /// Store builds.
    /// True in DEBUG and TestFlight (sandbox receipt) builds — the
    /// only builds where the developer data-source toggle exists.
    /// An App Store build must never honor a stored toggle value:
    /// UserDefaults survive an upgrade from TestFlight, so a stored
    /// .mock would otherwise strand a release user on the mock
    /// backend with no visible way to switch back.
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
        if Bundle.main.appStoreReceiptURL?.lastPathComponent == "sandboxReceipt" {
            return .mock
        }
        return .live
        #endif
    }

    /// OAuth authorization endpoint for the active data source.
    static var authorizeEndpoint: URL {
        dataSource == .mock ? mockAuthorizeURL : authorizeURL
    }

    /// OAuth token endpoint for the active data source.
    static var tokenEndpoint: URL {
        dataSource == .mock ? mockTokenURL : tokenURL
    }

    /// API base URL for the active data source. All resource paths
    /// (cycle, recovery, activity/sleep, activity/workout, …) are
    /// appended to this, so mock and live have identical path shapes.
    static var apiBaseEndpoint: URL {
        dataSource == .mock ? mockAPIBase : apiBase
    }

    /// Client ID for the active data source: the demo ID in mock mode,
    /// the WhoopSecrets.plist value (possibly nil) in live mode.
    static var activeClientID: String? {
        dataSource == .mock ? mockClientID : clientID
    }

    /// Client secret for the active data source: the demo secret in
    /// mock mode, the WhoopSecrets.plist value (possibly nil) live.
    static var activeClientSecret: String? {
        dataSource == .mock ? mockClientSecret : clientSecret
    }

    /// Whether OAuth can run against the active data source.
    /// Mock mode is always configured (demo credentials); live mode
    /// requires the secrets plist.
    static var isConfigured: Bool {
        switch dataSource {
        case .mock:
            return true
        case .live:
            return clientID != nil && clientSecret != nil
        }
    }
}
