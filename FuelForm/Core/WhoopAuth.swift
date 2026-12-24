import AuthenticationServices
import CryptoKit
import Foundation
import SwiftUI
import UIKit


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

    public struct AuthorizationResult {
        public let code: String
        public let codeVerifier: String
    }

    @MainActor
    public func connect() async throws -> String {
        try await connectWithPKCE().code
    }

    @MainActor
    public func connectWithPKCE() async throws -> AuthorizationResult {
        guard WhoopConfig.isConfigured,
              let clientID = WhoopConfig.activeClientID else {
            throw WhoopError.notConfigured
        }

        // WHOOP's OAuth docs require the state parameter to be at
        // least eight characters; we send 32 URL-safe characters.
        let state = Self.randomState(length: 32)

        let codeVerifier = Self.makeCodeVerifier()
        let codeChallenge = Self.codeChallenge(for: codeVerifier)

        var components = URLComponents(
            url: WhoopConfig.authorizeEndpoint, resolvingAgainstBaseURL: false)
        components?.queryItems = [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: WhoopConfig.redirectURI),
            URLQueryItem(name: "scope", value: WhoopConfig.scopes),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge", value: codeChallenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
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
        return AuthorizationResult(code: code, codeVerifier: codeVerifier)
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

    // MARK: PKCE (RFC 7636)

    /// A fresh code verifier: 64 characters from the RFC 7636
    /// unreserved set, drawn from the system RNG.
    private static func makeCodeVerifier() -> String {
        let alphabet = Array(
            "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        var rng = SystemRandomNumberGenerator()
        return String((0..<64).map { _ in alphabet.randomElement(using: &rng)! })
    }

    /// The S256 code challenge for a verifier:
    /// base64url(SHA-256(verifier)) with padding stripped.
    private static func codeChallenge(for verifier: String) -> String {
        let digest = SHA256.hash(data: Data(verifier.utf8))
        return Data(digest).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    // MARK: State generation

    private static func randomState(length: Int) -> String {
        let alphabet = Array(
            "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        var rng = SystemRandomNumberGenerator()
        return String((0..<length).map { _ in alphabet.randomElement(using: &rng)! })
    }
}
