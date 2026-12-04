import Foundation

// MARK: - WHOOP configuration
//
// Endpoints and credentials are PURELY config-driven. Nothing in the
// WHOOP integration talks to a hard-coded host: every request is built
// from the *Endpoint / active* properties below, which switch between
// the live WHOOP API and the FuelForm mock server based on
// `WhoopConfig.dataSource`.
//
// LIVE CREDENTIALS: Danny registered the FuelForm app in the WHOOP
// Developer Dashboard (redirect URI "fuelform://whoop-callback").
// The live client ID is a public identifier — it appears in every
// authorize URL — so it is compiled in below. The live client SECRET
// is never in the app, in any form: it exists only as an encrypted
// secret in the Cloudflare Worker relay (see `relayBaseURL`), which
// performs live token exchange and refresh on the app's behalf,
// adding the secret server-side. Live token calls therefore go to
// the relay, not to WHOOP; the authorize step and all data calls
// still go to WHOOP directly.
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

    // MARK: Live identity + relay

    /// Live WHOOP OAuth client ID for the FuelForm developer app.
    /// A client ID is a public identifier (it appears in every
    /// authorize URL), so it is safe to ship in the app. The matching
    /// client SECRET is never in the app: it lives only as an
    /// encrypted secret in the Cloudflare Worker relay below.
    public static let liveClientID = "f8068800-e617-41f5-af3c-24d8a7e813dc"

    /// Base URL of the FuelForm WHOOP token relay (a Cloudflare
    /// Worker; source in the fuelform-whoop-relay project). Live
    /// token exchange and refresh go through the relay so the client
    /// secret stays server-side.
    ///
    /// The deployed Worker lives on Danny's Cloudflare account
    /// subdomain (daniel-samir1.workers.dev). This is the ONLY
    /// place the relay address lives in the app.
    public static let relayBaseURL = URL(string: "https://fuelform-whoop-relay.daniel-samir1.workers.dev")!

    /// Relay endpoint for live authorization-code exchange.
    public static let relayTokenURL = relayBaseURL.appendingPathComponent("oauth/token")

    /// Relay endpoint for live refresh-token exchange.
    public static let relayRefreshURL = relayBaseURL.appendingPathComponent("oauth/refresh")

    // MARK: Fixed values

    /// Must be registered as the redirect URI in the WHOOP Developer
    /// Dashboard (and, for the mock, in the mock server's allow-list).
    public static let redirectURI = "fuelform://whoop-callback"

    /// Live WHOOP production endpoints. Kept as constants so the live
    /// case of the computed *Endpoint properties has a single source.
    /// Note there is deliberately NO live token URL here: token calls
    /// go to the relay (above), never to WHOOP directly.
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
        // Release means TestFlight and App Store alike: Live. The
        // mock is reachable in TestFlight only through the gated,
        // labeled Developer switch, never by default.
        return .live
        #endif
    }

    /// OAuth authorization endpoint for the active data source.
    static var authorizeEndpoint: URL {
        dataSource == .mock ? mockAuthorizeURL : authorizeURL
    }

    /// OAuth token endpoint for the active data source: the mock
    /// server's token URL in mock mode, the relay's exchange
    /// endpoint in live mode.
    static var tokenEndpoint: URL {
        dataSource == .mock ? mockTokenURL : relayTokenURL
    }

    /// OAuth refresh endpoint for the active data source. Mock mode
    /// refreshes at the same mock token URL; live mode uses the
    /// relay's dedicated refresh endpoint.
    static var refreshEndpoint: URL {
        dataSource == .mock ? mockTokenURL : relayRefreshURL
    }

    /// API base URL for the active data source. All resource paths
    /// (cycle, recovery, activity/sleep, activity/workout, …) are
    /// appended to this, so mock and live have identical path shapes.
    static var apiBaseEndpoint: URL {
        dataSource == .mock ? mockAPIBase : apiBase
    }

    /// Client ID for the active data source: the demo ID in mock
    /// mode, the registered FuelForm app's public ID in live mode.
    /// Always non-nil now; the Optional stays so call sites that
    /// guard on it keep their shape.
    static var activeClientID: String? {
        dataSource == .mock ? mockClientID : liveClientID
    }

    /// Client secret for the active data source. Mock mode uses the
    /// fake demo secret (the mock server requires it). Live mode
    /// returns nil BY DESIGN: the app never holds the live secret —
    /// the relay adds it server-side during token exchange and
    /// refresh.
    static var activeClientSecret: String? {
        dataSource == .mock ? mockClientSecret : nil
    }

    /// Whether OAuth can run against the active data source. Both
    /// modes are always configured: mock uses the demo credentials,
    /// and live needs nothing beyond the compiled-in public client
    /// ID because the relay holds the secret.
    static var isConfigured: Bool {
        true
    }
}
