import AuthenticationServices
import Foundation
import SwiftUI
import UIKit

// MARK: - WHOOP OAuth coordinator
//
// Runs the WHOOP OAuth 2.0 authorization-code flow in an
// ASWebAuthenticationSession and returns the authorization code.
// Feed the code to WhoopAPI.exchangeCode(_:) to get tokens.
//
// The authorize URL and client ID come from WhoopConfig, so the same
// flow works against the live WHOOP servers and the FuelForm mock
// server (WhoopConfig.dataSource). The redirect URI
// "fuelform://whoop-callback" must be registered for the app in the
// WHOOP Developer Dashboard (live) — the URL scheme "fuelform" must
// also be declared in the app's Info.plist.

public final class WhoopAuthCoordinator: NSObject,
    ASWebAuthenticationPresentationContextProviding {

    public enum AuthError: Error {
        /// The callback carried no `code`, or an OAuth `error`.
        case missingCode
        /// The returned state did not match the state we sent (CSRF
        /// protection) — the response is not trusted.
        case stateMismatch
        /// The user dismissed the sign-in sheet.
        case cancelled
    }

    private var session: ASWebAuthenticationSession?

    public override init() {
        super.init()
    }

    /// Presents WHOOP sign-in and returns the authorization code.
    /// Throws WhoopError.notConfigured when the active data source
    /// has no credentials (live mode without WhoopSecrets.plist).
    @MainActor
    public func connect() async throws -> String {
        guard WhoopConfig.isConfigured,
              let clientID = WhoopConfig.activeClientID else {
            throw WhoopError.notConfigured
        }

        // WHOOP's OAuth docs require the state parameter to be at
        // least eight characters; we send 32 URL-safe characters.
        let state = Self.randomState(length: 32)

        var components = URLComponents(
            url: WhoopConfig.authorizeEndpoint, resolvingAgainstBaseURL: false)
        components?.queryItems = [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: WhoopConfig.redirectURI),
            URLQueryItem(name: "scope", value: WhoopConfig.scopes),
            URLQueryItem(name: "state", value: state),
        ]
        guard let authorizeURL = components?.url else {
            throw WhoopError.network
        }

        let callbackURL: URL = try await withCheckedThrowingContinuation { continuation in
            let authSession = ASWebAuthenticationSession(
                url: authorizeURL, callbackURLScheme: "fuelform"
            ) { callbackURL, error in
                if let error {
                    let nsError = error as NSError
                    if nsError.domain == ASWebAuthenticationSessionErrorDomain,
                       nsError.code == ASWebAuthenticationSessionError.canceledLogin.rawValue {
                        continuation.resume(throwing: AuthError.cancelled)
                    } else {
                        continuation.resume(throwing: error)
                    }
                    return
                }
                guard let callbackURL else {
                    continuation.resume(throwing: AuthError.missingCode)
                    return
                }
                continuation.resume(returning: callbackURL)
            }
            authSession.presentationContextProvider = self
            // Reuse the browser's existing WHOOP login when available.
            authSession.prefersEphemeralWebBrowserSession = false
            self.session = authSession
            if !authSession.start() {
                continuation.resume(throwing: AuthError.missingCode)
            }
        }
        session = nil

        let items = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false)?
            .queryItems ?? []
        func value(_ name: String) -> String? {
            items.first { $0.name == name }?.value
        }

        if value("error") != nil {
            throw AuthError.missingCode
        }
        guard value("state") == state else {
            throw AuthError.stateMismatch
        }
        guard let code = value("code"), !code.isEmpty else {
            throw AuthError.missingCode
        }
        return code
    }

    // MARK: ASWebAuthenticationPresentationContextProviding

    public func presentationAnchor(
        for session: ASWebAuthenticationSession
    ) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
        let activeScene = scenes.first { $0.activationState == .foregroundActive }
            ?? scenes.first
        if let keyWindow = activeScene?.windows.first(where: { $0.isKeyWindow }) {
            return keyWindow
        }
        if let anyWindow = activeScene?.windows.first {
            return anyWindow
        }
        return ASPresentationAnchor()
    }

    // MARK: State generation

    private static func randomState(length: Int) -> String {
        let alphabet = Array(
            "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        var rng = SystemRandomNumberGenerator()
        return String((0..<length).map { _ in alphabet.randomElement(using: &rng)! })
    }
}
