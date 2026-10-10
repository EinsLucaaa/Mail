import Foundation
import SwiftMail
public actor SMTPTransport {
    private let credentials: any CredentialStore
    private let tokens: OAuthTokenService
    private let serverFactory: @Sendable (Account) -> SMTPServer
    public init(credentials: any CredentialStore = KeychainStore(), tokens: OAuthTokenService = OAuthTokenService()) { self.credentials = credentials; self.tokens = tokens; serverFactory = { account in SMTPServer(host: account.smtpHost, port: account.smtpPort, transportSecurity: account.smtpSecurity == .implicitTLS ? .implicitTLS : .startTLS) } }
    init(credentials: any CredentialStore, serverFactory: @escaping @Sendable (Account) -> SMTPServer) { self.credentials = credentials; self.tokens = OAuthTokenService(credentials: credentials); self.serverFactory = serverFactory }
    public func validate(account: Account) async throws {
        let server = makeServer(account)
        do { try await login(server: server, account: account); try await server.disconnect() }
        catch { try? await server.disconnect(); throw error }
    }
    public func send(draft: Draft, account: Account) async throws -> String {
        let email = try MIMECodec.email(draft: draft, account: account)
        let server = makeServer(account)
        do {
            try await login(server: server, account: account)
            let result = try await server.sendEmail(email)
            try? await server.disconnect()
            return result.response.message
        } catch {
            try? await server.disconnect()
            if let smtp = error as? SMTPSendError, smtp.acceptance == .ambiguous { throw MailError.smtpUncertain }
            throw error
        }
    }
    private func makeServer(_ account: Account) -> SMTPServer { serverFactory(account) }
    private func login(server: SMTPServer, account: Account) async throws {
        try await server.connect()
        if account.authentication == .password { try await server.login(username: account.username, password: credentials.read(account.id)) }
        else { try await server.authenticateXOAUTH2(email: account.username, accessToken: tokens.accessToken(account: account, configuration: OAuthPreferences.configuration(for: account.authentication))) }
    }
}
