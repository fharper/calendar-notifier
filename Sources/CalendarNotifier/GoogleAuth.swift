import AppKit
import AuthenticationServices
import CryptoKit
import Foundation

struct SignInResult {
    let email: String
    let refreshToken: String
    let accessToken: String
    let expiresIn: Int
}

/// Google sign-in in a macOS sign-in window, with PKCE and the app's iOS-type client, which has no secret.
/// Google's CalDAV needs the full calendar permission, even to read. The app has no code that changes anything.
enum GoogleAuth {
    static let calendarScope = "https://www.googleapis.com/auth/calendar"
    static let scopes = ["openid", "email", calendarScope]
    static let tokenURL = URL(string: "https://oauth2.googleapis.com/token")!

    private struct TokenResponse: Decodable {
        let accessToken: String?
        let expiresIn: Int?
        let refreshToken: String?
        let idToken: String?
        let scope: String?
        let error: String?
        let errorDescription: String?

        enum CodingKeys: String, CodingKey {
            case accessToken = "access_token"
            case expiresIn = "expires_in"
            case refreshToken = "refresh_token"
            case idToken = "id_token"
            case scope
            case error
            case errorDescription = "error_description"
        }
    }

    private static let presenter = SignInPresenter()
    private static var session: ASWebAuthenticationSession?

    @MainActor
    static func signIn() async throws -> SignInResult {
        let verifier = randomURLSafe(bytes: 32)
        let challenge = base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
        let state = randomURLSafe(bytes: 16)
        var url = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        url.queryItems = [
            .init(name: "client_id", value: Config.googleClientID),
            .init(name: "redirect_uri", value: Config.redirectURI),
            .init(name: "response_type", value: "code"),
            .init(name: "scope", value: scopes.joined(separator: " ")),
            .init(name: "access_type", value: "offline"),
            .init(name: "prompt", value: "consent select_account"),
            .init(name: "code_challenge", value: challenge),
            .init(name: "code_challenge_method", value: "S256"),
            .init(name: "state", value: state),
        ]

        let callback: URL = try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(
                url: url.url!, callbackURLScheme: Config.redirectScheme
            ) { callback, error in
                Self.session = nil
                if let callback {
                    continuation.resume(returning: callback)
                } else if (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin {
                    continuation.resume(throwing: AppError.auth("Sign-in cancelled"))
                } else {
                    continuation.resume(
                        throwing: AppError.auth(
                            "Sign-in didn't finish: \(error?.localizedDescription ?? "no details")")
                    )
                }
            }
            session.presentationContextProvider = presenter
            Self.session = session
            NSApp.activate(ignoringOtherApps: true)
            if !session.start() {
                Self.session = nil
                continuation.resume(throwing: AppError.auth("The sign-in window didn't open"))
            }
        }

        let code = try authorizationCode(from: callback, state: state)
        let response = try await postToken(tokenForm(code: code, verifier: verifier))
        guard let accessToken = response.accessToken, let refreshToken = response.refreshToken
        else {
            throw AppError.auth("Google didn't return a refresh token, try again")
        }
        guard grantsCalendar(response.scope) else {
            throw AppError.auth(
                "Google didn't give access to your calendars. Add the account again and allow the calendar access on Google's screen."
            )
        }
        guard let email = response.idToken.flatMap(emailFromIDToken) else {
            throw AppError.auth("Google didn't say which account signed in")
        }
        return SignInResult(
            email: email, refreshToken: refreshToken,
            accessToken: accessToken, expiresIn: response.expiresIn ?? 3600)
    }

    /// The code in Google's answer, once it's checked to belong to this sign-in.
    static func authorizationCode(from callback: URL, state: String) throws -> String {
        var query: [String: String] = [:]
        for item in URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? [] {
            query[item.name] = item.value ?? ""
        }
        if let error = query["error"] {
            throw AppError.auth("Google sign-in didn't finish: \(error)")
        }
        guard query["state"] == state, let code = query["code"], !code.isEmpty else {
            throw AppError.auth("Google's answer didn't match this sign-in, try again")
        }
        return code
    }

    /// Google's screen lets people untick the calendar access, and the sign-in still succeeds without it.
    static func grantsCalendar(_ scope: String?) -> Bool {
        scope?.split(separator: " ").contains { $0 == calendarScope } ?? false
    }

    static func tokenForm(code: String, verifier: String) -> [String: String] {
        [
            "code": code,
            "client_id": Config.googleClientID,
            "redirect_uri": Config.redirectURI,
            "grant_type": "authorization_code",
            "code_verifier": verifier,
        ]
    }

    static func refreshForm(refreshToken: String) -> [String: String] {
        [
            "client_id": Config.googleClientID, "refresh_token": refreshToken,
            "grant_type": "refresh_token",
        ]
    }

    /// A fresh access token from the stored refresh token. Throws `.signedOut` when Google revoked it.
    static func refresh(refreshToken: String) async throws -> (token: String, expiresIn: Int) {
        let response = try await postToken(refreshForm(refreshToken: refreshToken))
        guard let token = response.accessToken else {
            throw AppError.auth("Google returned no access token")
        }
        return (token, response.expiresIn ?? 3600)
    }

    private static func postToken(_ form: [String: String]) async throws -> TokenResponse {
        var request = URLRequest(url: tokenURL)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(
            form.map { "\($0.key)=\(formEncode($0.value))" }.joined(separator: "&").utf8)
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let decoded = try? JSONDecoder().decode(TokenResponse.self, from: data)
        if status == 200, let decoded { return decoded }
        if decoded?.error == "invalid_grant" { throw AppError.signedOut }
        throw AppError.http(status, decoded?.errorDescription ?? decoded?.error ?? "no details")
    }

    /// The email claim of the ID token. It comes straight from Google over HTTPS, so its signature isn't checked.
    static func emailFromIDToken(_ token: String) -> String? {
        let parts = token.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        var payload = String(parts[1]).replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while payload.count % 4 != 0 { payload += "=" }
        guard let data = Data(base64Encoded: payload),
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        return json["email"] as? String
    }

    private static func formEncode(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    private static func randomURLSafe(bytes: Int) -> String {
        var data = Data(count: bytes)
        _ = data.withUnsafeMutableBytes {
            SecRandomCopyBytes(kSecRandomDefault, bytes, $0.baseAddress!)
        }
        return base64URL(data)
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

/// A menubar app has no window to attach the sign-in to, so macOS gets an empty one and shows the sign-in on its own.
private final class SignInPresenter: NSObject, ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        NSApp.keyWindow ?? ASPresentationAnchor()
    }
}
