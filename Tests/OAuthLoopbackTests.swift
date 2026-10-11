import Foundation
import Darwin
import Testing
@testable import MailCore

@Suite("OAuth loopback callback") struct OAuthLoopbackTests {
    private func url(port: UInt16, path: String) throws -> URL {
        try #require(URL(string: "http://127.0.0.1:\(port)\(path)"))
    }
    @Test func ignoresUnrelatedRequestsAndInvalidState() async throws {
        let server = try OAuthLoopbackServer()
        defer { server.stop() }
        let callback = Task { try await server.receiveCallback(expectedState: "expected") }
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        for path in ["/favicon.ico", "/?state=wrong&code=fixture", "/?state=expected&state=wrong&code=fixture"] {
            let (_, response) = try await session.data(from: url(port: server.port, path: path))
            #expect((response as? HTTPURLResponse)?.statusCode == 404)
        }
        let (_, response) = try await session.data(from: url(port: server.port, path: "/?state=expected&code=fixture"))
        #expect((response as? HTTPURLResponse)?.statusCode == 200)
        #expect(try await callback.value.query?.contains("code=fixture") == true)
    }
    @Test func speculativeBrowserConnectionCannotBlockCallback() async throws {
        let server = try OAuthLoopbackServer()
        defer { server.stop() }
        let callback = Task { try await server.receiveCallback(expectedState: "expected") }
        let idle = Darwin.socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
        #expect(idle >= 0)
        defer { Darwin.close(idle) }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = server.port.bigEndian
        address.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(idle, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        #expect(connected == 0)
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: try url(port: server.port, path: "/?state=expected&code=fixture"))
        request.timeoutInterval = 8
        let (_, response) = try await session.data(for: request)
        #expect((response as? HTTPURLResponse)?.statusCode == 200)
        #expect(try await callback.value.query?.contains("code=fixture") == true)
    }
    @Test func stoppingListenerFinishesPendingCallback() async throws {
        let server = try OAuthLoopbackServer()
        let callback = Task { try await server.receiveCallback(expectedState: "expected") }
        server.stop()
        do { _ = try await callback.value; Issue.record("Stopped listener must not return a callback") }
        catch is CancellationError { }
    }
}
