#if os(macOS)
import Foundation
import Darwin

/// A small, one-shot HTTP callback server bound exclusively to IPv4 loopback.
/// Network.framework's listener returned EINVAL on some local macOS builds even
/// with a valid sandbox network-server entitlement, so this uses the system BSD
/// socket API directly and never accepts connections from the LAN.
public final class OAuthLoopbackServer: @unchecked Sendable {
    private let descriptor: Int32
    private let lock = NSLock()
    private var stopped = false
    public let port: UInt16

    public init() throws {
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
        guard Darwin.listen(fd, 8) == 0 else { Darwin.close(fd); throw Self.socketError("listen") }
        var actual = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let named = withUnsafeMutablePointer(to: &actual) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.getsockname(fd, $0, &length) }
        }
        guard named == 0, actual.sin_port != 0 else { Darwin.close(fd); throw Self.socketError("getsockname") }
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)
        descriptor = fd
        port = UInt16(bigEndian: actual.sin_port)
    }

    /// Ignore unrelated browser requests and speculative connections. A browser
    /// may open a TCP connection before it has an HTTP request ready to send.
    public func receiveCallback(expectedState: String, path: String = "/") async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    while !self.isStopped {
                        var event = pollfd(fd: self.descriptor, events: Int16(POLLIN), revents: 0)
                        let ready = Darwin.poll(&event, 1, 200)
                        if self.isStopped { throw CancellationError() }
                        if ready < 0 {
                            if errno == EINTR { continue }
                            throw Self.socketError("poll")
                        }
                        guard ready > 0 else { continue }
                        let client = Darwin.accept(self.descriptor, nil, nil)
                        guard client >= 0 else {
                            if errno == EINTR || errno == EAGAIN { continue }
                            throw Self.socketError("accept")
                        }
                        let callback: URL?
                        do { callback = try self.handle(client: client, expectedState: expectedState, path: path) }
                        catch { Darwin.close(client); throw error }
                        Darwin.close(client)
                        if let callback { continuation.resume(returning: callback); return }
                    }
                    throw CancellationError()
                } catch { continuation.resume(throwing: error) }
            }
        }
    }

    private var isStopped: Bool {
        lock.lock(); defer { lock.unlock() }; return stopped
    }

    private func handle(client: Int32, expectedState: String, path: String) throws -> URL? {
        var noSignal: Int32 = 1
        _ = setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
        _ = fcntl(client, F_SETFL, O_NONBLOCK)
        var data = Data()
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while data.count < 8192 && ContinuousClock.now < deadline {
            if isStopped { throw CancellationError() }
            var event = pollfd(fd: client, events: Int16(POLLIN), revents: 0)
            let ready = Darwin.poll(&event, 1, 200)
            if ready < 0 {
                if errno == EINTR { continue }
                return nil
            }
            guard ready > 0 else { continue }
            var bytes = [UInt8](repeating: 0, count: min(1024, 8192 - data.count))
            let count = Darwin.read(client, &bytes, bytes.count)
            if count < 0 && (errno == EAGAIN || errno == EINTR) { continue }
            guard count > 0 else { return nil }
            data.append(contentsOf: bytes.prefix(count))
            guard let request = String(data: data, encoding: .utf8),
                  let end = request.range(of: "\r\n") else { continue }
            let parts = request[..<end.lowerBound].split(separator: " ")
            let url = parts.count == 3 && parts[0] == "GET" && parts[1].hasPrefix("/")
                ? URL(string: "http://127.0.0.1:\(port)\(parts[1])") : nil
            let components = url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }
            let items = components?.queryItems ?? []
            let states = items.filter { $0.name == "state" }
            let valid = components?.path == path && states.count == 1 && states.first?.value == expectedState
                && items.contains { ($0.name == "code" || $0.name == "error") && $0.value?.isEmpty == false }
            let body = valid ? "Authorization received. You may close this window and return to Mail." : "This is not the pending Mail sign-in callback."
            let status = valid ? "200 OK" : "404 Not Found"
            let response = Data("HTTP/1.1 \(status)\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)".utf8)
            response.withUnsafeBytes { buffer in
                if let pointer = buffer.baseAddress { _ = Darwin.write(client, pointer, buffer.count) }
            }
            return valid ? url : nil
        }
        return nil
    }

    public func stop() {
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

#endif
