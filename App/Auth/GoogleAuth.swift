import AuthenticationServices
import CryptoKit
import Foundation
import UIKit

enum GoogleAuthError: LocalizedError, Equatable {
    case notConfigured
    case notConnected
    /// The refresh token was revoked or expired (`invalid_grant`). The user has to sign in again.
    case reconnectRequired(String)
    case cancelled
    case oauth(String)

    var errorDescription: String? {
        switch self {
        case .notConfigured: "Google sign-in isn't configured: GOOGLE_IOS_CLIENT_ID is missing in Config/Shared.xcconfig."
        case .notConnected: "Connect your Google account first."
        case let .reconnectRequired(why): "Google access expired - reconnect your account. (\(why))"
        case .cancelled: "Sign-in was cancelled."
        case let .oauth(message): "Google sign-in failed: \(message)"
        }
    }
}

/// Google OAuth for the Health API, ported from Aera's `GoogleHealthAuth` (iOS branch):
/// `ASWebAuthenticationSession` + authorization code + PKCE S256 + checked `state`, iOS client (no secret),
/// reversed-client-ID redirect. Refresh token in the Keychain, access token only in memory.
///
/// Fixes over Aera:
/// - single-flight refresh (concurrent callers await one in-flight refresh instead of each firing one)
/// - `invalid_grant` -> delete the dead token, surface `.reconnectRequired`
/// - `forceRefresh()` for the API client's one retry on HTTP 401
/// - no `include_granted_scopes=true` (it can pull unrelated scopes into the token -> 403 DISALLOWED_OAUTH_SCOPES)
/// - Keychain reads distinguish "locked" from "missing"
actor GoogleAuth {
    static let shared = GoogleAuth()

    static let scopes = [
        "openid",
        "email",
        "https://www.googleapis.com/auth/googlehealth.activity_and_fitness.readonly",
        "https://www.googleapis.com/auth/googlehealth.health_metrics_and_measurements.readonly",
        "https://www.googleapis.com/auth/googlehealth.sleep.readonly",
    ]

    private static let authorizeURL = "https://accounts.google.com/o/oauth2/v2/auth"
    private static let tokenURL = URL(string: "https://oauth2.googleapis.com/token")!
    private static let revokeURL = URL(string: "https://oauth2.googleapis.com/revoke")!

    private var accessToken: String?
    private var accessExpiry: Date = .distantPast
    private var inFlightRefresh: Task<String, Error>?

    /// From Info.plist `ZDGoogleIOSClientID` (Config/Shared.xcconfig). Public identifier, not a secret.
    nonisolated static var clientID: String? {
        guard let id = Bundle.main.object(forInfoDictionaryKey: "ZDGoogleIOSClientID") as? String,
              id.hasSuffix(".apps.googleusercontent.com"), !id.hasPrefix("REPLACE_ME") else { return nil }
        return id
    }

    /// `1234-abc.apps.googleusercontent.com` -> `com.googleusercontent.apps.1234-abc`
    nonisolated static func callbackScheme(for clientID: String) -> String? {
        let suffix = ".apps.googleusercontent.com"
        guard clientID.hasSuffix(suffix), clientID.count > suffix.count else { return nil }
        return "com.googleusercontent.apps." + clientID.dropLast(suffix.count)
    }

    nonisolated static var isConnected: Bool {
        devOverride != nil || Keychain.get(Keychain.Key.googleRefreshToken) != nil
    }

    /// DEBUG-only test harness: run the simulator with the legacy Scriptable credentials passed as launch
    /// environment (`SIMCTL_CHILD_ZD_DEV_CLIENT_ID` / `_CLIENT_SECRET` / `_REFRESH_TOKEN`). Nothing is compiled in
    /// or stored; release builds ignore it entirely. Lets sync be verified on real data before the iOS client exists.
    nonisolated static var devOverride: (clientID: String, secret: String, refreshToken: String)? {
        #if DEBUG
        let env = ProcessInfo.processInfo.environment
        guard let id = env["ZD_DEV_CLIENT_ID"], let secret = env["ZD_DEV_CLIENT_SECRET"],
              let token = env["ZD_DEV_REFRESH_TOKEN"], !id.isEmpty, !secret.isEmpty, !token.isEmpty else { return nil }
        return (id, secret, token)
        #else
        return nil
        #endif
    }
    nonisolated static var accountEmail: String? {
        devOverride != nil ? "Dev token (legacy Scriptable)" : Keychain.get(Keychain.Key.googleAccountEmail)
    }

    // MARK: Interactive sign-in

    func signIn() async throws {
        guard let clientID = Self.clientID, let scheme = Self.callbackScheme(for: clientID) else {
            throw GoogleAuthError.notConfigured
        }
        let redirect = "\(scheme):/oauth2redirect"
        let verifier = Self.base64URL(Self.randomData(48))
        let challenge = Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
        let state = Self.base64URL(Self.randomData(24))

        var components = URLComponents(string: Self.authorizeURL)!
        components.queryItems = [
            .init(name: "client_id", value: clientID),
            .init(name: "redirect_uri", value: redirect),
            .init(name: "response_type", value: "code"),
            .init(name: "scope", value: Self.scopes.joined(separator: " ")),
            .init(name: "access_type", value: "offline"),
            .init(name: "prompt", value: "consent"),
            .init(name: "state", value: state),
            .init(name: "code_challenge", value: challenge),
            .init(name: "code_challenge_method", value: "S256"),
        ]
        guard let url = components.url else { throw GoogleAuthError.oauth("Invalid authorization URL") }

        let callback = try await Self.presentConsent(url: url, callbackScheme: scheme)
        let code = try Self.code(from: callback, expectedState: state)

        let payload = try await tokenRequest([
            "code": code,
            "client_id": clientID,
            "redirect_uri": redirect,
            "grant_type": "authorization_code",
            "code_verifier": verifier,
        ])
        guard let refresh = payload["refresh_token"] as? String else {
            throw GoogleAuthError.oauth("Google returned no refresh token.")
        }
        Keychain.set(refresh, for: Keychain.Key.googleRefreshToken)
        if let idToken = payload["id_token"] as? String, let email = Self.email(fromIDToken: idToken) {
            Keychain.set(email, for: Keychain.Key.googleAccountEmail)
        }
        apply(payload)
    }

    /// Revokes the grant at Google, then drops local tokens.
    func signOut() async {
        let token = Keychain.get(Keychain.Key.googleRefreshToken) ?? accessToken
        Keychain.delete(Keychain.Key.googleRefreshToken)
        Keychain.delete(Keychain.Key.googleAccountEmail)
        accessToken = nil
        accessExpiry = .distantPast
        guard let token else { return }
        var request = URLRequest(url: Self.revokeURL)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = "token=\(token)".data(using: .utf8)
        _ = try? await URLSession.shared.data(for: request)
    }

    // MARK: Tokens

    func validAccessToken() async throws -> String {
        if let token = accessToken, accessExpiry.timeIntervalSinceNow > 60 { return token }
        return try await refresh()
    }

    /// Drops the cached access token and refreshes. Used once after an HTTP 401.
    func forceRefresh() async throws -> String {
        accessToken = nil
        accessExpiry = .distantPast
        return try await refresh()
    }

    private func refresh() async throws -> String {
        if let inFlightRefresh { return try await inFlightRefresh.value }
        let task = Task<String, Error> { try await self.performRefresh() }
        inFlightRefresh = task
        defer { inFlightRefresh = nil }
        return try await task.value
    }

    private func performRefresh() async throws -> String {
        if let dev = Self.devOverride {
            do {
                let payload = try await tokenRequest([
                    "refresh_token": dev.refreshToken, "client_id": dev.clientID,
                    "client_secret": dev.secret, "grant_type": "refresh_token",
                ])
                apply(payload)
            } catch let TokenEndpointError.rejected(code, description) where code == "invalid_grant" {
                throw GoogleAuthError.reconnectRequired("dev token: \(description)")
            } catch let TokenEndpointError.rejected(code, description) {
                throw GoogleAuthError.oauth("\(code): \(description)")
            }
            guard let token = accessToken else { throw GoogleAuthError.oauth("No access token in refresh response.") }
            return token
        }
        guard let clientID = Self.clientID else { throw GoogleAuthError.notConfigured }
        let refreshToken: String
        switch Keychain.read(Keychain.Key.googleRefreshToken) {
        case let .value(v): refreshToken = v
        case .notFound: throw GoogleAuthError.notConnected
        case let .unavailable(status): throw GoogleAuthError.oauth("Keychain locked (\(status)); try again after unlock.")
        }
        do {
            let payload = try await tokenRequest([
                "refresh_token": refreshToken,
                "client_id": clientID,
                "grant_type": "refresh_token",
            ])
            apply(payload)
            guard let token = accessToken else { throw GoogleAuthError.oauth("No access token in refresh response.") }
            return token
        } catch let TokenEndpointError.rejected(code, description) where code == "invalid_grant" {
            Keychain.delete(Keychain.Key.googleRefreshToken)
            throw GoogleAuthError.reconnectRequired(description)
        } catch let TokenEndpointError.rejected(code, description) {
            throw GoogleAuthError.oauth("\(code): \(description)")
        }
    }

    private func apply(_ payload: [String: Any]) {
        accessToken = payload["access_token"] as? String
        let expiresIn = (payload["expires_in"] as? Double) ?? 3600
        accessExpiry = Date().addingTimeInterval(expiresIn)
    }

    private enum TokenEndpointError: Error {
        case rejected(code: String, description: String)
    }

    private func tokenRequest(_ params: [String: String]) async throws -> [String: Any] {
        var request = URLRequest(url: Self.tokenURL)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var form = URLComponents()
        form.queryItems = params.map { URLQueryItem(name: $0.key, value: $0.value) }
        request.httpBody = form.percentEncodedQuery?
            .replacingOccurrences(of: "+", with: "%2B")
            .data(using: .utf8)
        let (data, response) = try await URLSession.shared.data(for: request)
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw TokenEndpointError.rejected(
                code: (json["error"] as? String) ?? "http_\((response as? HTTPURLResponse)?.statusCode ?? 0)",
                description: (json["error_description"] as? String) ?? "Unknown error"
            )
        }
        return json
    }

    // MARK: Helpers

    private static func code(from callback: URL, expectedState: String) throws -> String {
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        if let error = items.first(where: { $0.name == "error" })?.value {
            throw error == "access_denied" ? GoogleAuthError.cancelled : GoogleAuthError.oauth(error)
        }
        guard items.first(where: { $0.name == "state" })?.value == expectedState else {
            throw GoogleAuthError.oauth("Mismatched state - sign-in was not completed safely.")
        }
        guard let code = items.first(where: { $0.name == "code" })?.value, !code.isEmpty else {
            throw GoogleAuthError.oauth("Google returned no authorization code.")
        }
        return code
    }

    /// Reads `email` from the ID token payload. Display only; not used for any security decision.
    private static func email(fromIDToken token: String) -> String? {
        let parts = token.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        var b64 = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b64.count % 4 != 0 { b64 += "=" }
        guard let data = Data(base64Encoded: b64),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return json["email"] as? String
    }

    @MainActor
    private static func presentConsent(url: URL, callbackScheme: String) async throws -> URL {
        let presenter = WebAuthPresenter()
        return try await withCheckedThrowingContinuation { continuation in
            var session: ASWebAuthenticationSession?
            session = ASWebAuthenticationSession(url: url, callbackURLScheme: callbackScheme) { callback, error in
                withExtendedLifetime((session, presenter)) {}
                session = nil
                if let callback {
                    continuation.resume(returning: callback)
                } else if let error = error as? ASWebAuthenticationSessionError, error.code == .canceledLogin {
                    continuation.resume(throwing: GoogleAuthError.cancelled)
                } else {
                    continuation.resume(throwing: GoogleAuthError.oauth(error?.localizedDescription ?? "Sign-in did not complete."))
                }
            }
            session?.presentationContextProvider = presenter
            session?.prefersEphemeralWebBrowserSession = false
            if session?.start() != true {
                continuation.resume(throwing: GoogleAuthError.oauth("Could not open Google sign-in."))
            }
        }
    }

    private static func randomData(_ count: Int) -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        _ = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        return Data(bytes)
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

/// Window anchor for `ASWebAuthenticationSession` (held weakly by the session, so the caller keeps it alive).
@MainActor
private final class WebAuthPresenter: NSObject, ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first { $0.isKeyWindow } ?? ASPresentationAnchor()
    }
}
