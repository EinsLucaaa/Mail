import AppKit
import AuthenticationServices
import MailCore

@MainActor final class OAuthAuthorizer: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?
    private var listener: OAuthLoopbackServer?
    private var continuation: CheckedContinuation<URL, any Error>?
    private var timeout: Task<Void, Never>?
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor { NSApp.keyWindow ?? NSApp.windows.first ?? NSWindow() }
    func authorize(account: Account, progress: @MainActor (String) -> Void = { _ in }) async throws {
        progress("Waiting for Google or Microsoft sign-in…")
        defer { listener?.stop(); listener = nil; session = nil }
        var configuration = try OAuthPreferences.configuration(for: account.authentication)
        let pkce = try PKCE()
        let redirect = URL(string: configuration.redirectURI)
        let callback: URL
        if redirect?.scheme == "http" && ["127.0.0.1", "localhost"].contains(redirect?.host ?? "") {
            let listener = try OAuthLoopbackServer()
            self.listener = listener
            let port = listener.port
            configuration.redirectURI = "http://127.0.0.1:\(port)\(redirect?.path.isEmpty == false ? redirect?.path ?? "/" : "/")"
            let authURL = try pkce.authorizationURL(configuration: configuration)
            callback = try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                timeout = Task { try? await Task.sleep(for: .seconds(180)); if !Task.isCancelled { finish(.failure(OAuthError.rejected("No callback was received from Google or Microsoft within 3 minutes. Complete sign-in in the browser and allow its redirect to 127.0.0.1. If the browser shows an error or a blocked localhost page, retry sign-in and report that browser message."))) } }
                if !NSWorkspace.shared.open(authURL) { finish(.failure(OAuthError.invalidConfiguration)) }
                Task {
                    do {
                        let url = try await listener.receiveCallback(expectedState: pkce.state, path: redirect?.path.isEmpty == false ? redirect?.path ?? "/" : "/")
                        guard URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.contains(where: { $0.name == "state" && $0.value == pkce.state }) == true else {
                            finish(.failure(OAuthError.invalidCallback)); return
                        }
                        finish(.success(url))
                    } catch { finish(.failure(error)) }
                }
            }
        } else {
            let url = try pkce.authorizationURL(configuration: configuration)
            callback = try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                let session = ASWebAuthenticationSession(url: url, callbackURLScheme: redirect?.scheme) { [weak self] url, error in
                    Task { @MainActor in
                        if let url { self?.finish(.success(url)) }
                        else { self?.finish(.failure(error ?? OAuthError.invalidCallback)) }
                    }
                }
                self.session = session; session.presentationContextProvider = self; session.prefersEphemeralWebBrowserSession = true
                if !session.start() { finish(.failure(OAuthError.invalidConfiguration)) }
            }
        }
        guard let parts = URLComponents(url: callback, resolvingAgainstBaseURL: false), let expected = URL(string: configuration.redirectURI),
              callback.scheme == expected.scheme, callback.host == expected.host, callback.port == expected.port, callback.path == expected.path,
              parts.queryItems?.first(where: { $0.name == "state" })?.value == pkce.state else { throw OAuthError.invalidCallback }
        if let error = parts.queryItems?.first(where: { $0.name == "error" })?.value { throw OAuthError.rejected(error) }
        guard let code = parts.queryItems?.first(where: { $0.name == "code" })?.value else { throw OAuthError.invalidCallback }
        try Task.checkCancellation()
        progress("Exchanging authorization code…")
        let service = OAuthTokenService(); let token = try await service.exchange(code: code, pkce: pkce, configuration: configuration)
        try Task.checkCancellation()
        try await service.save(token, accountID: account.id)
        await SenderImageStore.shared.invalidateAccountImage(account.id)
        UserDefaults.standard.set(UserDefaults.standard.integer(forKey: "accountPhotoRevision") + 1, forKey: "accountPhotoRevision")
    }
    private func finish(_ result: Result<URL, any Error>) { let continuation = continuation; self.continuation = nil; timeout?.cancel(); timeout = nil; continuation?.resume(with: result) }
    func cancel() { session?.cancel(); listener?.stop(); finish(.failure(CancellationError())) }
}
