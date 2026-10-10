import Foundation
import Testing
import SwiftMail
@testable import MailCore

private struct TestCredentials: CredentialStore {
    func read(_ key: String) throws -> String { "fixture-password" }
    func write(_ value: String, key: String) throws {}
    func remove(_ key: String) throws {}
}
private final class ProtocolFixture {
    let process: Process
    let ports: [String: Int]
    init() throws {
        process = Process(); let output = Pipe(); process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        process.arguments = ["python3", root.appendingPathComponent("scripts/mail-fixture.py").path]; process.standardOutput = output
        try process.run()
        let data = output.fileHandleForReading.availableData
        ports = try JSONDecoder().decode([String: Int].self, from: data)
    }
    func stop() { process.terminate() }
    func account(imap: String = "imapTLS", smtp: String = "smtpTLS") throws -> Account {
        var a = testAccount(); a.imapHost = "localhost"; a.smtpHost = "localhost"; a.imapPort = try #require(ports[imap]); a.smtpPort = try #require(ports[smtp]); a.imapSecurity = imap == "imapTLS" ? .implicitTLS : .startTLS; a.smtpSecurity = smtp == "smtpTLS" ? .implicitTLS : .startTLS; return a
    }
    func imap(_ account: Account) -> IMAPTransport {
        // Synthetic self-signed TLS fixture only. Production always verifies certificates.
        let server = IMAPServer(host: account.imapHost, port: account.imapPort, transportSecurity: account.imapSecurity == .implicitTLS ? .implicitTLS : .startTLS, certificateVerificationPolicy: .noVerification)
        return IMAPTransport(account: account, server: server, credentials: TestCredentials())
    }
    func smtp() -> SMTPTransport {
        SMTPTransport(credentials: TestCredentials(), serverFactory: { a in
            SMTPServer(host: a.smtpHost, port: a.smtpPort, transportSecurity: a.smtpSecurity == .implicitTLS ? .implicitTLS : .startTLS, certificateVerificationPolicy: .noVerification)
        })
    }
}
@Suite("Real local protocol exchanges", .serialized) struct TransportIntegrationTests {
    @Test func sentCopyIsAppendedVerifiedAndDeduplicated() async throws {
        let fixture = try ProtocolFixture(); defer { fixture.stop() }
        let account = try fixture.account(); let transport = fixture.imap(account)
        try await transport.connect()
        var draft = Draft(accountID: account.id); draft.to = "recipient@example.com"; draft.subject = "Sent copy"; draft.text = "Accepted SMTP receipt"
        let folder = Folder(accountID: account.id, name: "Archive", role: .sent)
        try await transport.saveSentCopy(draft: draft, folder: folder)
        try await transport.saveSentCopy(draft: draft, folder: folder)
        let snapshot = try await transport.snapshot(folder: folder)
        #expect(snapshot.flags.count == 1)
        let messages = try await transport.headers(folder: folder, uids: Array(snapshot.flags.keys), validity: snapshot.validity)
        #expect(messages.first?.messageID == "<\(draft.id)@example.com>")
        await transport.disconnect()
    }
    @Test func imapTLSFoldersFlagsBodyAttachmentMove() async throws {
        let fixture = try ProtocolFixture(); defer { fixture.stop() }
        let account = try fixture.account(); let transport = fixture.imap(account); try await transport.connect()
        let folders = try await transport.folders(); #expect(folders.count == 3)
        let inbox = try #require(folders.first { $0.role == .inbox }); let snapshot = try await transport.snapshot(folder: inbox)
        #expect(snapshot.validity == 42); #expect(snapshot.flags[7]?.0 == false)
        let headers = try await transport.headers(folder: inbox, uids: [7], validity: 42); let message = try #require(headers.first)
        #expect(message.subject == "Fixture subject"); #expect(message.hasAttachments)
        let body = try await transport.body(message: message, folder: inbox); #expect(body.text.contains("TLS fixture")); #expect(body.html?.contains("<strong>") == true)
        let attachment = try #require(body.attachments.first); #expect(attachment.data == nil)
        #expect(try await transport.attachment(message: message, folder: inbox, id: attachment.id) == Data("%PDF-1.4 fixture attachment".utf8))
        try await transport.apply(operation: PendingOperation(message: message, action: .read(true)), folder: inbox)
        #expect(try await transport.snapshot(folder: inbox).flags[7]?.0 == true)
        try await transport.apply(operation: PendingOperation(message: message, action: .move("Archive")), folder: inbox)
        #expect(try await transport.snapshot(folder: inbox).flags.isEmpty); await transport.disconnect()
    }
    @Test func startTLSAndSMTPAcceptance() async throws {
        let fixture = try ProtocolFixture(); defer { fixture.stop() }
        let account = try fixture.account(imap: "imapSTARTTLS", smtp: "smtpSTARTTLS")
        let transport = fixture.imap(account); try await transport.connect(); #expect(try await transport.folders().count == 3); await transport.disconnect()
        var draft = Draft(accountID: account.id); draft.to = "recipient@example.com"; draft.subject = "Grüße"; draft.text = "TLS SMTP test"; draft.bcc = "bcc@example.com"
        let response = try await fixture.smtp().send(draft: draft, account: account); #expect(response.contains("accepted"))
        let port = try #require(fixture.ports["status"]); let url = try #require(URL(string: "http://127.0.0.1:\(port)/"))
        let (data, _) = try await URLSession.shared.data(from: url)
        struct Status: Decodable { var accepted: Int; var payloads: [String] }
        let status = try JSONDecoder().decode(Status.self, from: data); #expect(status.accepted == 1); #expect(!status.payloads[0].contains("bcc@example.com"))
    }
    @Test func smtpRejectionNeverReportsSuccess() async throws {
        let fixture = try ProtocolFixture(); defer { fixture.stop() }; let account = try fixture.account()
        var draft = Draft(accountID: account.id); draft.to = "reject@example.com"; draft.subject = "Rejected recipient"; draft.text = "Not accepted"
        await #expect(throws: (any Error).self) { try await fixture.smtp().send(draft: draft, account: account) }
        draft.to = "recipient@example.com"; draft.subject = "REJECT-DATA"
        await #expect(throws: (any Error).self) { try await fixture.smtp().send(draft: draft, account: account) }
        draft.subject = "AMBIGUOUS"
        do { _ = try await fixture.smtp().send(draft: draft, account: account); Issue.record("Ambiguous delivery must throw") }
        catch let error as MailError { if case .smtpUncertain = error {} else { Issue.record("Unexpected MailError: \(error)") } }
    }
    @Test func productionRejectsUntrustedTLS() async throws {
        let fixture = try ProtocolFixture(); defer { fixture.stop() }; let account = try fixture.account()
        let transport = IMAPTransport(account: account, credentials: TestCredentials())
        await #expect(throws: (any Error).self) { try await transport.connect() }; await transport.disconnect()
        await #expect(throws: (any Error).self) { try await SMTPTransport(credentials: TestCredentials()).validate(account: account) }
    }
}
