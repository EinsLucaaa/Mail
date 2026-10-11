import Foundation
import CryptoKit
import Security

public struct OAuthConfiguration: Codable, Sendable {
    public var clientID: String
    public var authorizationURL: URL
    public var tokenURL: URL
    public var redirectURI: String
    public var scopes: [String]
    public init(clientID: String, authorizationURL: URL, tokenURL: URL, redirectURI: String, scopes: [String]) { self.clientID = clientID; self.authorizationURL = authorizationURL; self.tokenURL = tokenURL; self.redirectURI = redirectURI; self.scopes = scopes }
}
public struct OAuthToken: Codable, Sendable {
    public var accessToken: String
    public var refreshToken: String?
    public var expiresAt: Date
    public init(accessToken: String, refreshToken: String?, expiresAt: Date) { self.accessToken = accessToken; self.refreshToken = refreshToken; self.expiresAt = expiresAt }
}
public struct PKCE: Sendable {
    public let verifier: String
    public let state: String
    public var challenge: String { Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8)))) }
    public init() throws {
        verifier = try Self.random(); state = try Self.random()
    }
    public init(verifier: String, state: String) { self.verifier = verifier; self.state = state }
    private static func random() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        guard status == errSecSuccess else { throw KeychainError(status: status) }
        return base64URL(Data(bytes))
    }
    private static func base64URL(_ data: Data) -> String { data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "") }
    public func authorizationURL(configuration: OAuthConfiguration) throws -> URL {
        guard var url = URLComponents(url: configuration.authorizationURL, resolvingAgainstBaseURL: false) else { throw OAuthError.invalidConfiguration }
        url.queryItems = [URLQueryItem(name: "client_id", value: configuration.clientID), URLQueryItem(name: "redirect_uri", value: configuration.redirectURI), URLQueryItem(name: "response_type", value: "code"), URLQueryItem(name: "scope", value: configuration.scopes.joined(separator: " ")), URLQueryItem(name: "state", value: state), URLQueryItem(name: "code_challenge", value: challenge), URLQueryItem(name: "code_challenge_method", value: "S256"), URLQueryItem(name: "access_type", value: "offline"), URLQueryItem(name: "prompt", value: "consent")]
        guard let result = url.url, !configuration.clientID.isEmpty, result.scheme == "https" else { throw OAuthError.invalidConfiguration }; return result
    }
}
public enum OAuthError: LocalizedError, Sendable {
    case invalidConfiguration, invalidCallback, rejected(String)
    public var errorDescription: String? {
        switch self {
        case .invalidConfiguration: "Configure a provider client ID and registered redirect URI in Advanced settings."
        case .invalidCallback: "The OAuth callback failed state or redirect validation."
        case .rejected(let message): "OAuth authorization failed: \(message)"
        }
    }
}

/// User-facing guidance for the stable error identifiers returned by OAuth
/// token endpoints. Provider response bodies are intentionally not surfaced:
/// they may echo request fields, while these messages preserve the actionable
/// distinction without exposing authorization codes or tokens.
public enum OAuthProviderFailure {
    public static func message(for code: String, description: String? = nil) -> String {
        #if os(iOS)
        if description?.localizedCaseInsensitiveContains("client_secret") == true {
            return "Google requires a secret for this client. Use an iOS OAuth client registered for this app’s bundle ID, not the Mac Desktop client, and rebuild with its callback scheme."
        }
        return "Google rejected authorization (\(code)). Check the iOS OAuth client, bundle ID, registered reversed client ID callback scheme and consent-screen access, then restart sign-in."
        #else
        switch code {
        case "invalid_grant":
            return "Google rejected the authorization code. It may have expired or already been used; start sign-in again and keep the same Desktop client and callback."
        case "redirect_uri_mismatch":
            return "The OAuth client does not accept Mail’s loopback redirect. In Google Cloud, use a Desktop app OAuth client; keep Mail’s redirect URI set to http://127.0.0.1/. Do not add the temporary port."
        case "invalid_client":
            return "Google rejected this OAuth client. Check that the client ID is for a Desktop app and that any saved client secret belongs to that same client."
        case "unauthorized_client":
            return "This OAuth client is not allowed to exchange authorization codes. Create or select a Desktop app OAuth client."
        case "invalid_request":
            if description?.localizedCaseInsensitiveContains("client_secret") == true {
                return "Google requires the Client Secret for this Desktop OAuth client. In Google Cloud → Google Auth Platform → Clients, open the same Desktop client as your Client ID. Copy its Client Secret into Mail → Settings → Advanced → Google OAuth, save it in Keychain, then start sign-in again."
            }
            let parameters = ["code", "code_verifier", "client_id", "client_secret", "redirect_uri", "grant_type"]
                .filter { description?.localizedCaseInsensitiveContains($0) == true }
            let detail = parameters.isEmpty ? "" : " Google’s error refers to: \(parameters.joined(separator: ", "))."
            return "Google rejected the token request as incomplete or malformed. Check the Desktop client ID and restart sign-in.\(detail)"
        default:
            return "Google rejected the token request (\(code)). Check the Desktop OAuth client and restart sign-in."
        }
        #endif
    }
}

public actor OAuthTokenService {
    private let credentials: any CredentialStore
    public init(credentials: any CredentialStore = KeychainStore()) { self.credentials = credentials }
    public func exchange(code: String, pkce: PKCE, configuration: OAuthConfiguration) async throws -> OAuthToken {
        try await request(configuration: configuration, fields: ["grant_type": "authorization_code", "code": code, "code_verifier": pkce.verifier, "redirect_uri": configuration.redirectURI])
    }
    public func accessToken(account: Account, configuration: OAuthConfiguration) async throws -> String {
        let value = try credentials.read(account.id + ".oauth")
        var token = try JSONDecoder().decode(OAuthToken.self, from: Data(value.utf8))
        if token.expiresAt < Date().addingTimeInterval(90) {
            guard let refresh = token.refreshToken else { throw MailError.missingCredential }
            var replacement = try await request(configuration: configuration, fields: ["grant_type": "refresh_token", "refresh_token": refresh])
            if replacement.refreshToken == nil { replacement.refreshToken = refresh }; token = replacement
            try save(token, accountID: account.id)
        }
        return token.accessToken
    }
    public func save(_ token: OAuthToken, accountID: String) throws {
        let data = try JSONEncoder().encode(token); try credentials.write(String(decoding: data, as: UTF8.self), key: accountID + ".oauth")
    }
    func tokenRequest(configuration: OAuthConfiguration, fields: [String: String]) throws -> URLRequest {
        guard configuration.tokenURL.scheme == "https", !configuration.clientID.isEmpty else { throw OAuthError.invalidConfiguration }
        var fields = fields; fields["client_id"] = configuration.clientID
        // Some desktop registrations require a provider-issued secret. Keep it in Keychain.
        let provider = configuration.tokenURL.host == "oauth2.googleapis.com" ? "google" : "microsoft"
        #if !os(iOS)
        do {
            let secret = try credentials.read("oauth.clientSecret." + provider).trimmingCharacters(in: .whitespacesAndNewlines)
            if !secret.isEmpty { fields["client_secret"] = secret }
        } catch MailError.missingCredential {
            // A secret is optional for public clients. Other Keychain failures
            // must remain visible instead of silently omitting a stored secret.
        }
        #endif
        var parts = URLComponents(); parts.queryItems = fields.keys.sorted().compactMap { key in fields[key].map { URLQueryItem(name: key, value: $0) } }
        var request = URLRequest(url: configuration.tokenURL, timeoutInterval: 30); request.httpMethod = "POST"; request.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data((parts.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%2B").utf8)
        return request
    }
    private func request(configuration: OAuthConfiguration, fields: [String: String]) async throws -> OAuthToken {
        let request = try tokenRequest(configuration: configuration, fields: fields)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw OAuthError.rejected("The provider returned an invalid token response.") }
        guard (200...299).contains(response.statusCode) else {
            struct ProviderError: Decodable { var error: String; var error_description: String? }
            let providerError = try? JSONDecoder().decode(ProviderError.self, from: data)
            throw OAuthError.rejected(OAuthProviderFailure.message(for: providerError?.error ?? "unknown_error", description: providerError?.error_description))
        }
        struct Response: Decodable { var access_token: String; var refresh_token: String?; var expires_in: Double? }
        let result = try JSONDecoder().decode(Response.self, from: data)
        return OAuthToken(accessToken: result.access_token, refreshToken: result.refresh_token, expiresAt: Date().addingTimeInterval(result.expires_in ?? 3600))
    }
}
public enum OAuthPreferences {
    public static func configuration(for method: AuthenticationMethod) throws -> OAuthConfiguration {
        let google = method == .googleOAuth
        let key = google ? "google" : "microsoft"
        let defaults = UserDefaults.standard
        guard let auth = URL(string: google ? "https://accounts.google.com/o/oauth2/v2/auth" : "https://login.microsoftonline.com/common/oauth2/v2.0/authorize"),
              let token = URL(string: google ? "https://oauth2.googleapis.com/token" : "https://login.microsoftonline.com/common/oauth2/v2.0/token") else { throw OAuthError.invalidConfiguration }
        #if os(iOS)
        let clientID = defaults.string(forKey: key + "IOSClientID")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let defaultRedirect = google ? "com.googleusercontent.apps." + clientID.replacingOccurrences(of: ".apps.googleusercontent.com", with: "") + ":/oauthredirect" : "mailclient-ios://oauth"
        let redirectURI = defaults.string(forKey: key + "IOSRedirectURI") ?? defaultRedirect
        #else
        let clientID = defaults.string(forKey: key + "ClientID") ?? ""
        let redirectURI = defaults.string(forKey: key + "RedirectURI") ?? (google ? "http://127.0.0.1/" : "mailclient://oauth")
        #endif
        guard !clientID.isEmpty else { throw OAuthError.invalidConfiguration }
        return OAuthConfiguration(clientID: clientID, authorizationURL: auth, tokenURL: token, redirectURI: redirectURI, scopes: google ? ["https://mail.google.com/", "openid", "email", "profile"] : ["offline_access", "https://outlook.office.com/IMAP.AccessAsUser.All", "https://outlook.office.com/SMTP.Send"])
    }
}
