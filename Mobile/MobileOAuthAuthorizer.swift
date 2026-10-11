import UIKit
import AuthenticationServices
import MailCore

@MainActor final class MobileOAuthAuthorizer: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?
    private var continuation: CheckedContinuation<URL, any Error>?
    private var timeout: Task<Void, Never>?
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).first(where: \.isKeyWindow) ?? ASPresentationAnchor()
    }
    func authorize(_ account: Account, progress: (String) -> Void) async throws {
        let config = try OAuthPreferences.configuration(for: account.authentication)
        guard let redirect = URL(string: config.redirectURI), let scheme = redirect.scheme, scheme != "http", scheme != "https" else { throw OAuthError.rejected("Use an iOS/native OAuth client and a custom callback scheme. Desktop loopback clients cannot be used on iPhone or iPad.") }
        let registrations = Bundle.main.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]] ?? []
        let schemes = registrations.flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }
        guard schemes.contains(scheme) else { throw OAuthError.rejected("The OAuth callback scheme is not registered in this build. Rebuild with your Google iOS Client ID using scripts/build-ios.sh, or register the Microsoft callback scheme in the iOS target.") }
        let pkce = try PKCE(); let url = try pkce.authorizationURL(configuration: config)
        progress("Waiting for provider sign-in…")
        defer { timeout?.cancel(); timeout = nil; session = nil }
        let callback = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                let session = ASWebAuthenticationSession(url: url, callbackURLScheme: scheme) { [weak self] callback, error in
                    Task { @MainActor in
                        if let callback { self?.finish(.success(callback)) }
                        else { self?.finish(.failure(error ?? OAuthError.invalidCallback)) }
                    }
                }
                self.session = session; session.presentationContextProvider = self; session.prefersEphemeralWebBrowserSession = true
                timeout = Task { try? await Task.sleep(for: .seconds(180)); if !Task.isCancelled { self.session?.cancel(); finish(.failure(OAuthError.rejected("Provider sign-in timed out. Complete the browser sign-in and retry."))) } }
                if !session.start() { finish(.failure(OAuthError.invalidConfiguration)) }
            }
        } onCancel: { Task { @MainActor in self.cancel() } }
        try Task.checkCancellation()
        guard let parts = URLComponents(url: callback, resolvingAgainstBaseURL: false), callback.scheme == redirect.scheme, callback.host == redirect.host, callback.port == redirect.port, callback.path == redirect.path,
              parts.queryItems?.filter({ $0.name == "state" }).count == 1,
              parts.queryItems?.first(where: { $0.name == "state" })?.value == pkce.state else { throw OAuthError.invalidCallback }
        if let error = parts.queryItems?.first(where: { $0.name == "error" })?.value { throw OAuthError.rejected(error) }
        guard parts.queryItems?.filter({ $0.name == "code" }).count == 1, let code = parts.queryItems?.first(where: { $0.name == "code" })?.value, !code.isEmpty else { throw OAuthError.invalidCallback }
        progress("Exchanging authorization code…")
        let tokens = OAuthTokenService(); let token = try await tokens.exchange(code: code, pkce: pkce, configuration: config)
        try Task.checkCancellation(); try await tokens.save(token, accountID: account.id)
        await SenderImageStore.shared.invalidateAccountImage(account.id)
        UserDefaults.standard.set(UserDefaults.standard.integer(forKey: "accountPhotoRevision") + 1, forKey: "accountPhotoRevision")
    }
    func cancel() { session?.cancel(); finish(.failure(CancellationError())) }
    private func finish(_ result: Result<URL, any Error>) { let value = continuation; continuation = nil; timeout?.cancel(); value?.resume(with: result) }
}
