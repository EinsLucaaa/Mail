import AppKit
import AuthenticationServices
import Darwin
import MailCore

@MainActor final class OAuthAuthorizer: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?
    private var listener: LoopbackOAuthServer?
    private var continuation: CheckedContinuation<URL, any Error>?
    private var timeout: Task<Void, Never>?
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor { NSApp.keyWindow ?? NSApp.windows.first ?? NSWindow() }
    func authorize(account: Account) async throws {
        defer { listener?.stop(); listener = nil; session = nil }
        var configuration = try OAuthPreferences.configuration(for: account.authentication)
        let pkce = try PKCE()
        let redirect = URL(string: configuration.redirectURI)
        let callback: URL
        if redirect?.scheme == "http" && ["127.0.0.1", "localhost"].contains(redirect?.host ?? "") {
            let listener = try LoopbackOAuthServer()
            self.listener = listener
            let port = listener.port
            configuration.redirectURI = "http://127.0.0.1:\(port)\(redirect?.path.isEmpty == false ? redirect?.path ?? "/" : "/")"
            let authURL = try pkce.authorizationURL(configuration: configuration)
            callback = try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                timeout = Task { try? await Task.sleep(for: .seconds(180)); if !Task.isCancelled { finish(.failure(OAuthError.rejected("Authorization timed out."))) } }
                if !NSWorkspace.shared.open(authURL) { finish(.failure(OAuthError.invalidConfiguration)) }
                Task {
                    do {
                        let url = try await listener.receiveCallback()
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
        let service = OAuthTokenService(); let token = try await service.exchange(code: code, pkce: pkce, configuration: configuration)
        try await service.save(token, accountID: account.id)
    }
    private func finish(_ result: Result<URL, any Error>) { let continuation = continuation; self.continuation = nil; timeout?.cancel(); timeout = nil; continuation?.resume(with: result) }
    func cancel() { session?.cancel(); listener?.stop(); finish(.failure(CancellationError())) }
}

/// A small, one-shot HTTP callback server bound exclusively to IPv4 loopback.
/// Network.framework's listener returned EINVAL on some local macOS builds even
/// with a valid sandbox network-server entitlement, so this uses the system BSD
/// socket API directly and never accepts connections from the LAN.
private final class LoopbackOAuthServer: @unchecked Sendable {
    private let descriptor: Int32
    private let lock = NSLock()
    private var stopped = false
    let port: UInt16

    init() throws {
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
        guard fd >= 0 else { throw Self.socketError("socket") }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = 0
        address.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0 else { Darwin.close(fd); throw Self.socketError("bind") }
        guard Darwin.listen(fd, 1) == 0 else { Darwin.close(fd); throw Self.socketError("listen") }
        var actual = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let named = withUnsafeMutablePointer(to: &actual) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.getsockname(fd, $0, &length) }
        }
        guard named == 0, actual.sin_port != 0 else { Darwin.close(fd); throw Self.socketError("getsockname") }
        descriptor = fd
        port = UInt16(bigEndian: actual.sin_port)
    }

    func receiveCallback() async throws -> URL {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL, any Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                var peer = sockaddr_in()
                var length = socklen_t(MemoryLayout<sockaddr_in>.size)
                let client = withUnsafeMutablePointer(to: &peer) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.accept(self.descriptor, $0, &length) }
                }
                guard client >= 0 else { continuation.resume(throwing: Self.socketError("accept")); return }
                defer { Darwin.close(client) }
                var noSignal: Int32 = 1
                _ = setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
                var bytes = [UInt8](repeating: 0, count: 8192)
                let count = Darwin.read(client, &bytes, bytes.count)
                guard count > 0, let request = String(bytes: bytes[..<count], encoding: .utf8),
                      let firstLine = request.components(separatedBy: "\r\n").first else {
                    continuation.resume(throwing: OAuthError.invalidCallback); return
                }
                let parts = firstLine.split(separator: " ")
                guard parts.count >= 2, parts[0] == "GET",
                      let url = URL(string: "http://127.0.0.1:\(self.port)\(parts[1])") else {
                    continuation.resume(throwing: OAuthError.invalidCallback); return
                }
                let body = "Authorization received. You may close this window and return to Mail."
                let response = "HTTP/1.1 200 OK\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
                response.withCString { pointer in _ = Darwin.write(client, pointer, strlen(pointer)) }
                continuation.resume(returning: url)
            }
        }
    }

    func stop() {
        lock.lock()
        defer { lock.unlock() }
        guard !stopped else { return }
        stopped = true
        _ = Darwin.shutdown(descriptor, SHUT_RDWR)
        _ = Darwin.close(descriptor)
    }

    deinit { stop() }

    private static func socketError(_ operation: String) -> NSError {
        NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: [NSLocalizedDescriptionKey: "OAuth callback \(operation) failed (errno \(errno))."])
    }
}
