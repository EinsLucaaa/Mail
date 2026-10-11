import Foundation
import Testing
@testable import MailCore

func testAccount() -> Account { Account(id: "test", name: "Test", email: "test@example.com", username: "test@example.com", imapHost: "imap.example.com", smtpHost: "smtp.example.com") }
func testRepository() throws -> MailRepository {
    let path = FileManager.default.temporaryDirectory.appendingPathComponent("MailTests-" + UUID().uuidString + ".sqlite").path
    return try MailRepository(path: path)
}
func seededRepository() async throws -> (MailRepository, Account, Folder, MailMessage) {
    let repo = try testRepository(); let account = testAccount(); let folder = Folder(accountID: account.id, name: "INBOX", role: .inbox, uidValidity: 42)
    let message = MailMessage(accountID: account.id, folderID: folder.id, uid: 7, uidValidity: 42, sender: "Anna <anna@example.com>", recipients: "test@example.com", subject: "Überraschung", messageID: "<hello@example.com>", hasAttachments: true)
    try await repo.saveAccount(account); try await repo.saveFolders([folder]); try await repo.upsert([message]); return (repo, account, folder, message)
}
@Suite("Account configuration and addresses") struct AccountTests {
    @Test func presets() throws {
        var account = testAccount(); account.email = "person@gmail.com"; let gmail = AccountPresets.configure(account)
        #expect(gmail.imapHost == "imap.gmail.com"); #expect(gmail.smtpPort == 587); #expect(gmail.smtpSecurity == .startTLS); try gmail.validate()
        account.email = "person@web.de"; #expect(AccountPresets.configure(account).imapHost == "imap.web.de")
    }
    @Test func manualHostsPreserved() { let account = testAccount(); #expect(AccountPresets.configure(account).imapHost == account.imapHost) }
    @Test func invalidAccount() { var a = testAccount(); a.imapPort = 0; #expect(throws: MailError.self) { try a.validate() }; a.imapPort = 993; a.smtpHost = "smtp.example.com\nBAD"; #expect(throws: MailError.self) { try a.validate() } }
    @Test func addresses() throws { #expect(try AddressParser.addresses("\"Doe, Jane\" <jane@example.com>, john@example.com") == ["jane@example.com", "john@example.com"]); #expect(throws: MailError.self) { try AddressParser.addresses("jane@example.com\r\nBcc: thief@example.com") } }
    @Test func pkceRFCVector() { let pkce = PKCE(verifier: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk", state: "test"); #expect(pkce.challenge == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM") }
    @Test func oauthProviderErrorsAreActionableAndDoNotEchoResponseBodies() {
        #expect(OAuthProviderFailure.message(for: "redirect_uri_mismatch").contains("Desktop app"))
        #expect(OAuthProviderFailure.message(for: "invalid_grant").contains("already been used"))
        #expect(!OAuthProviderFailure.message(for: "invalid_client").contains("client_secret"))
        let missingSecret = OAuthProviderFailure.message(for: "invalid_request", description: "client_secret is missing; private response value")
        #expect(missingSecret.contains("save it in Keychain"))
        #expect(!missingSecret.contains("private response value"))
        #expect(!OAuthProviderFailure.message(for: "invalid_client").contains("remove any"))
        let malformed = OAuthProviderFailure.message(for: "invalid_request", description: "Missing required parameter: code_verifier")
        #expect(malformed.contains("code_verifier")); #expect(!malformed.contains("Missing required parameter"))
    }
}
@Suite("MIME") struct MIMETests {
    @Test func unicodeRoundtripWithAttachments() throws {
        var draft = Draft(accountID: "test"); draft.to = "recipient@example.com"; draft.cc = "cc@example.com"; draft.bcc = "secret@example.com"; draft.subject = "Grüße aus Berlin ☀️"; draft.text = "Hallo Welt! Grüße."; draft.html = "<p>Hallo <strong>Welt!</strong> Grüße.</p>"
        let data = Data([0, 1, 2, 255, 128]); draft.attachments = [CachedAttachment(filename: "Bericht.pdf", mimeType: "application/pdf", size: data.count, data: data)]
        let wire = try MIMECodec.serialize(draft: draft, account: testAccount()); let parsed = try MIMECodec.parse(wire)
        #expect(parsed.text.contains("Grüße")); #expect(parsed.html?.contains("<strong>") == true); #expect(parsed.attachments.first?.data == data)
        #expect(!String(decoding: wire, as: UTF8.self).contains("secret@example.com"))
    }
    @Test func quotedPrintable() throws {
        let wire = "From: sender@example.com\r\nTo: test@example.com\r\nSubject: =?UTF-8?B?R3LDvMOfZQ==?=\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Transfer-Encoding: quoted-printable\r\n\r\nGr=C3=BC=C3=9Fe\r\n"
        #expect(try MIMECodec.parse(Data(wire.utf8)).text.contains("Grüße"))
    }
    @Test func headerInjectionRejected() { var draft = Draft(); draft.to = "test@example.com"; draft.subject = "Hi\r\nBcc: stolen@example.com"; #expect(throws: MailError.self) { try MIMECodec.serialize(draft: draft, account: testAccount()) } }
    @Test func missingAttachmentRejected() { var draft = Draft(); draft.to = "test@example.com"; draft.attachments = [CachedAttachment(filename: "gone.pdf", mimeType: "application/pdf", size: 100)]; #expect(throws: MailError.self) { try MIMECodec.serialize(draft: draft, account: testAccount()) } }
}
@Suite("Search parsing") struct SearchTests {
    @Test func operatorsAndQuotedWords() { let query = SearchQuery(#"from:anna subject:"Quarterly Report" after:2026-01-01 has:attachment is:unread is:starred account:work "hello world""#); #expect(query.filters["subject"] == "Quarterly Report"); #expect(query.filters["is:unread"] != nil); #expect(query.filters["is:starred"] != nil); #expect(query.terms == ["hello world"]) }
    @Test func ftsEscaping() { let query = SearchQuery("hello OR world"); #expect(query.ftsExpression == #""hello"* AND "OR"* AND "world"*"#) }
    @Test func dateValidation() { #expect(SearchQuery.date("2026-01-01") != nil); #expect(SearchQuery.date("invalid") == nil); #expect(SearchQuery.date("2026-99-42") == nil) }
}
@Suite("Local database and queued operations") struct RepositoryTests {
    @Test func persistenceAndFTS() async throws {
        let (repo, _, _, message) = try await seededRepository(); try await repo.saveBody(MessageBody(text: "The secret keyword is pineapple"), id: message.id)
        #expect(try await repo.messages(scope: .allInboxes, search: "pineapple").count == 1)
        #expect(try await repo.messages(scope: .allInboxes, search: "from:anna has:attachment is:unread").count == 1)
        #expect(try await repo.messages(scope: .allInboxes, search: "from:nobody").isEmpty)
        #expect(try await repo.body(message.id)?.text.contains("pineapple") == true)
        #expect(try await repo.unreadCounts().values.reduce(0, +) == 1)
    }
    @Test func pendingFlagsWinAgainstServer() async throws {
        let (repo, account, folder, message) = try await seededRepository(); try await repo.enqueue(ids: [message.id], action: .read(true)); try await repo.enqueue(ids: [message.id], action: .star(true))
        try await repo.upsert([message]); try await repo.reconcile(folderID: folder.id, serverFlags: [7: (false, false)])
        #expect(try await repo.message(message.id)?.isRead == true); #expect(try await repo.message(message.id)?.isStarred == true); #expect(try await repo.pending(accountID: account.id).count == 2)
    }
    @Test func staleValidityPreservesQueue() async throws {
        let (repo, _, folder, message) = try await seededRepository(); try await repo.enqueue(ids: [message.id], action: .move("Archive")); try await repo.setValidity(folderID: folder.id, validity: 99)
        #expect(try await repo.message(message.id) == nil); let pending = try await repo.pending(); #expect(pending.count == 1); #expect(pending[0].blocked)
    }
    @Test func serverRemovalPreservesConflict() async throws {
        let (repo, _, folder, message) = try await seededRepository(); try await repo.enqueue(ids: [message.id], action: .read(true)); try await repo.reconcile(folderID: folder.id, serverFlags: [:]); #expect(try await repo.pending().first?.blocked == true)
    }
    @Test func moveQueueAndAcknowledgement() async throws {
        let (repo, _, _, message) = try await seededRepository(); try await repo.enqueue(ids: [message.id], action: .move("Archive")); #expect(try await repo.messages(scope: .allInboxes).isEmpty)
        let pending = try await repo.pending(); try await repo.acknowledge(pending[0]); #expect(try await repo.pending().isEmpty); #expect(try await repo.message(message.id) == nil)
    }
    @Test func draftsAndSignaturesPersist() async throws {
        let (repo, account, _, _) = try await seededRepository(); var draft = Draft(accountID: account.id); draft.text = "Offline draft"; try await repo.saveDraft(draft)
        #expect(try await repo.drafts().first?.text == "Offline draft")
        let signature = Signature(accountID: account.id, name: "Work", text: "Regards"); try await repo.saveSignature(signature); #expect(try await repo.signatures().first == signature)
    }
    @Test func pagination() async throws {
        let (repo, account, folder, _) = try await seededRepository()
        let messages = (8...120).map { MailMessage(accountID: account.id, folderID: folder.id, uid: Int64($0), uidValidity: 42, sender: "test@example.com", subject: "\($0)", timestamp: Double($0)) }
        try await repo.upsert(messages)
        let first = try await repo.messages(scope: .allInboxes, limit: 50); let second = try await repo.messages(scope: .allInboxes, limit: 50, offset: 50)
        #expect(first.count == 50 && second.count == 50); #expect(Set(first.map(\.id)).isDisjoint(with: Set(second.map(\.id))))
    }
    @Test func accountDeletionCascades() async throws { let (repo, account, _, message) = try await seededRepository(); try await repo.enqueue(ids: [message.id], action: .read(true)); try await repo.removeAccount(account.id); #expect(try await repo.folders().isEmpty); #expect(try await repo.pending().isEmpty); #expect(try await repo.messages(scope: .unread).isEmpty) }
}
actor TestTransport: MailTransport {
    let folder: Folder
    var bodyFetches = 0
    var applied: [MessageAction] = []
    init(folder: Folder) { self.folder = folder }
    func connect() async throws {}
    func disconnect() async {}
    func folders() async throws -> [Folder] { [folder] }
    func snapshot(folder: Folder) async throws -> MailboxSnapshot { MailboxSnapshot(validity: 42, flags: [7: (false, false)]) }
    func headers(folder: Folder, uids: [Int64], validity: Int64) async throws -> [MailMessage] { uids.map { MailMessage(accountID: folder.accountID, folderID: folder.id, uid: $0, uidValidity: validity, sender: "sender@example.com", subject: "Real cached header") } }
    func body(message: MailMessage, folder: Folder) async throws -> MessageBody { bodyFetches += 1; return MessageBody(text: "Cached offline body") }
    func attachment(message: MailMessage, folder: Folder, id: String) async throws -> Data { Data() }
    func saveSentCopy(draft: Draft, folder: Folder) async throws {}
    func apply(operation: PendingOperation, folder: Folder) async throws { applied.append(try operation.action) }
}
@Suite("Synchronization state") struct SyncTests {
    @Test func noRepeatedBodyDownloadsAndQueueReplay() async throws {
        let repo = try testRepository(); let account = testAccount(); try await repo.saveAccount(account)
        let transport = TestTransport(folder: Folder(accountID: account.id, name: "INBOX", role: .inbox))
        let engine = SyncEngine(repository: repo, factory: { _ in transport })
        #expect(await engine.synchronize(account: account).errors.isEmpty)
        let message = try #require(try await repo.messages(scope: .allInboxes).first)
        try await repo.enqueue(ids: [message.id], action: .star(true))
        #expect(await engine.synchronize(account: account).errors.isEmpty)
        #expect(await transport.bodyFetches == 1); #expect(await transport.applied == [.star(true)]); #expect(try await repo.pending().isEmpty)
    }
}

@Suite("Sent receipts, cache management, and deletion") struct AdditionalRepositoryTests {
    @Test func missingSentReceiptRecoveredWithoutResendingConfirmedCopies() async throws {
        let (repo, account, _, _) = try await seededRepository()
        var draft = Draft(accountID: account.id); draft.to = "recipient@example.com"; draft.status = "accepted"
        try await repo.saveDraft(draft)
        try await repo.recoverMissingSentCopies(account: account)
        #expect(try await repo.sentCopies().count == 1)
        try await repo.recoverMissingSentCopies(account: account)
        #expect(try await repo.sentCopies().count == 1)
        try await repo.finishSentCopy(draft.id)
        try await repo.recoverMissingSentCopies(account: account)
        #expect(try await repo.sentCopies().isEmpty)
        #expect(try await repo.drafts().first?.status == "accepted")
    }
    @Test func acceptanceCreatesDurableSentCopy() async throws {
        let (repo, account, _, _) = try await seededRepository()
        var draft = Draft(accountID: account.id); draft.to = "recipient@example.com"; draft.subject = "Accepted receipt"
        try await repo.recordAcceptance(draft: draft, account: account)
        #expect(try await repo.drafts().first?.status == "accepted")
        let copies = try await repo.sentCopies(); #expect(copies.count == 1)
        try await repo.failSentCopy(copies[0].id, error: "Connection interrupted", blocked: true)
        #expect(try await repo.sentCopies().first?.blocked == true)
        try await repo.retrySentCopy(copies[0].id); #expect(try await repo.sentCopies().first?.blocked == false)
        try await repo.finishSentCopy(copies[0].id); #expect(try await repo.sentCopies().isEmpty)
    }
    @Test func providerManagedSentCopies() async throws {
        let (repo, original, _, _) = try await seededRepository(); var account = original; account.saveSentCopy = false
        var draft = Draft(accountID: account.id); draft.to = "recipient@example.com"
        try await repo.recordAcceptance(draft: draft, account: account); #expect(try await repo.sentCopies().isEmpty)
    }
    @Test func permanentDeletionQueuedOffline() async throws {
        let (repo, _, _, message) = try await seededRepository(); try await repo.enqueue(ids: [message.id], action: .delete)
        #expect(try await repo.messages(scope: .allInboxes).isEmpty); let op = try #require(try await repo.pending().first); #expect(try op.action == .delete)
        try await repo.acknowledge(op); #expect(try await repo.message(message.id) == nil)
    }
    @Test func clearingCacheRetainsHeadersAndDrafts() async throws {
        let (repo, account, _, message) = try await seededRepository(); try await repo.saveBody(MessageBody(text: "pineapple"), id: message.id)
        try await repo.saveDraft(Draft(accountID: account.id)); try await repo.enqueue(ids: [message.id], action: .read(true)); try await repo.clearBodyCache()
        #expect(try await repo.body(message.id) == nil); #expect(try await repo.message(message.id) != nil); #expect(try await repo.drafts().count == 1); #expect(try await repo.pending().count == 1)
        #expect(try await repo.messages(scope: .allInboxes, search: "pineapple").isEmpty)
    }
    @Test func htmlFallbackText() { #expect(HTMLText.extract("<style>hide</style><p>Gr&#252;&#xDF;e &amp; hello</p>").contains("Grüße & hello")) }
}

private struct OAuthRequestCredentials: CredentialStore {
    var value: String?
    var inaccessible = false
    func read(_ key: String) throws -> String {
        if inaccessible { throw KeychainError(status: -25308) }
        guard key == "oauth.clientSecret.google", let value else { throw MailError.missingCredential }
        return value
    }
    func write(_ value: String, key: String) throws { }
    func remove(_ key: String) throws { }
}
@Suite("OAuth token requests") struct OAuthRequestTests {
    private func configuration() throws -> OAuthConfiguration {
        let url = try #require(URL(string: "https://oauth2.googleapis.com/token"))
        return OAuthConfiguration(clientID: "desktop-client", authorizationURL: url, tokenURL: url, redirectURI: "http://127.0.0.1:1234/", scopes: [])
    }
    @Test func storedSecretIsSentWithBoundedTimeoutAndCorrectEncoding() async throws {
        let service = OAuthTokenService(credentials: OAuthRequestCredentials(value: "  test+secret&=  "))
        let request = try await service.tokenRequest(configuration: configuration(), fields: ["grant_type": "authorization_code", "code": "code+value", "code_verifier": "verifier"])
        let body = String(decoding: try #require(request.httpBody), as: UTF8.self)
        #expect(body.contains("client_secret=test%2Bsecret%26%3D"))
        #expect(body.contains("client_id=desktop-client"))
        #expect(body.contains("code=code%2Bvalue"))
        #expect(request.timeoutInterval == 30)
        #expect(request.httpMethod == "POST")
    }
    @Test func inaccessibleKeychainIsNotSilentlyTreatedAsMissingSecret() async throws {
        let service = OAuthTokenService(credentials: OAuthRequestCredentials(value: nil, inaccessible: true))
        do {
            _ = try await service.tokenRequest(configuration: configuration(), fields: [:])
            Issue.record("An inaccessible Keychain must fail before contacting Google")
        } catch is KeychainError { }
    }
    @Test func publicClientCanOmitSecret() async throws {
        let service = OAuthTokenService(credentials: OAuthRequestCredentials(value: nil))
        let request = try await service.tokenRequest(configuration: configuration(), fields: [:])
        #expect(!String(decoding: try #require(request.httpBody), as: UTF8.self).contains("client_secret"))
    }
}
