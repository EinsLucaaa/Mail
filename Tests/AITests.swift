import Foundation
import FoundationModels
import Testing
@testable import MailCore

private actor MockAIProvider: AIProvider {
    var summaryCalls = 0
    var state: AIAvailability
    var slow: Bool
    init(state: AIAvailability = .available, slow: Bool = false) { self.state = state; self.slow = slow }
    func availability() -> AIAvailability { state }
    func summarize(_ source: String, language: String) async throws -> EmailSummary {
        summaryCalls += 1
        if slow { try await Task.sleep(for: .milliseconds(150)) }
        return EmailSummary(summary: "A factual test summary.", important: [])
    }
    func analyze(_ source: String, extractActions: Bool) -> EmailAnalysis { EmailAnalysis(requiresReply: true, importance: 2, category: .work) }
    func replies(_ source: String, language: String) -> SuggestedReplies { SuggestedReplies(short: "Thank you.", friendly: "Thanks for your message.", professional: "Thank you for your message.") }
    func rewrite(_ source: String, action: WritingAction, language: String) -> String { source }
    func searchIntent(_ request: String, today: String) -> SearchIntent { SearchIntent(sender: "anna", unreadOnly: true) }
    func converse(_ request: String, conversationID: String, context: String, mailbox: AIReadOnlyMailbox, update: @escaping @Sendable (String) async -> Void) async throws { await update("Test-only streamed content") }
    func clearConversations() {}
}
@Suite("AI validation, privacy boundaries and caching") struct AITests {
    @Test func availabilityMapping() {
        #expect(AIAvailability(.available) == .available)
        #expect(AIAvailability(.unavailable(.deviceNotEligible)) == .unsupported)
        #expect(AIAvailability(.unavailable(.appleIntelligenceNotEnabled)) == .disabled)
        #expect(AIAvailability(.unavailable(.modelNotReady)) == .preparing)
        #expect(!AIAvailability.preparing.description.isEmpty)
    }
    @Test func guidedResultsValidated() throws {
        #expect(throws: AIError.self) { try EmailSummary(summary: "", important: []).validated() }
        #expect(throws: AIError.self) { try SuggestedReplies(short: "", friendly: "Hello", professional: "Hello").validated() }
        #expect(throws: AIError.self) { try EmailAnalysis(requiresReply: true, importance: 9, category: .work).validated(source: "hello") }
        #expect(throws: AIError.self) { try SuggestedReplies(short: "Thank you", friendly: "Thanks", professional: "I will assess the situation further.").validated() }
        let result = try EmailAnalysis(requiresReply: true, importance: 2, category: .work, tasks: [ExtractedTask(action: "Reply", evidence: "Reply by Friday", deadline: "Friday"), ExtractedTask(action: "Pay", evidence: "Made up", deadline: "Tuesday")]).validated(source: "Please Reply by Friday.")
        #expect(result.tasks.count == 1); #expect(result.tasks.first?.deadline == "Friday")
        #expect(EmailCategory.allCases.count == 7)
        for category in EmailCategory.allCases { #expect(try JSONDecoder().decode(EmailCategory.self, from: JSONEncoder().encode(category)) == category) }
    }
    @Test func searchIntentValidation() throws {
        let intent = SearchIntent(sender: "Microsoft", keywords: ["invoice"], unreadOnly: true, pdfOnly: true, requiresReply: true, after: "2026-09-01", before: "2026-10-01", account: "Work")
        let query = SearchQuery(try intent.query())
        #expect(query.filters["from"] == "Microsoft"); #expect(query.filters["has"] == "pdf"); #expect(query.filters["is:needsreply"] != nil); #expect(query.terms == ["invoice"])
        #expect(throws: AIError.self) { try SearchIntent(keywords: ["from:someone"]).query() }
        #expect(throws: AIError.self) { try SearchIntent(sender: "a\nall:mail").query() }
        #expect(throws: AIError.self) { try SearchIntent(after: "2026-99-01").query() }
        #expect(throws: AIError.self) { try SearchIntent(after: "2026-10-01", before: "2026-09-01").query() }
        #expect(SearchQuery(try SearchIntent().query()).filters["all"] == "mail")
    }
    @Test func contentCleaningAndHashing() {
        #expect(AIEmailContext.cleaned("Hello\n> old quote\n-- \nSignature") == "Hello")
        let m = MailMessage(accountID: "a", folderID: "f", uid: 1, uidValidity: 1, sender: "a@example.com", subject: "Hello")
        let a = AIEmailContext(message: m, body: MessageBody(text: "Hello"))
        let b = AIEmailContext(message: m, body: MessageBody(text: "Changed"))
        #expect(a.hash != b.hash); #expect(a.hash == AIEmailContext(message: m, body: MessageBody(text: "Hello")).hash)
    }
    @Test func cacheAvoidsInferenceAndInvalidates() async throws {
        let (repo, _, _, message) = try await seededRepository(); let body = MessageBody(text: "Please reply.")
        try await repo.saveBody(body, id: message.id)
        let provider = MockAIProvider(); let service = AIService(repository: repo, provider: provider)
        let context = AIEmailContext(message: message, body: body)
        _ = try await service.summary(context); _ = try await service.summary(context)
        #expect(await provider.summaryCalls == 1)
        _ = try await service.analysis(context)
        #expect(try await repo.messages(scope: .allInboxes, search: "is:needsreply").count == 1)
        let changed = MessageBody(text: "Changed")
        try await repo.saveBody(changed, id: message.id)
        #expect(try await repo.messages(scope: .allInboxes, search: "is:needsreply").isEmpty)
        _ = try await service.summary(AIEmailContext(message: message, body: changed))
        #expect(await provider.summaryCalls == 2)
        try await service.clearCache()
        _ = try await service.summary(AIEmailContext(message: message, body: changed))
        #expect(await provider.summaryCalls == 3)
    }
    @Test func staleInferenceCannotRestoreInvalidatedMetadata() async throws {
        let (repo, _, _, message) = try await seededRepository(); let body = MessageBody(text: "old")
        try await repo.saveBody(body, id: message.id); let context = AIEmailContext(message: message, body: body)
        try await repo.saveBody(MessageBody(text: "new"), id: message.id)
        await #expect(throws: AIError.self) { try await repo.saveAICache(messageID: message.id, kind: "analysis.v1", hash: context.hash, payload: Data(), expectedContentHash: context.hash, requiresReply: true) }
        #expect(try await repo.messages(scope: .allInboxes, search: "is:needsreply").isEmpty)
    }
    @Test func toolAccountBoundaryAndArguments() async throws {
        let (repo, account, _, message) = try await seededRepository()
        try await repo.saveBody(MessageBody(text: "Body", attachments: [CachedAttachment(filename: "invoice.pdf", mimeType: "application/pdf", size: 2)]), id: message.id)
        let blocked = AIReadOnlyMailbox(repository: repo, allowedAccountIDs: [])
        await #expect(throws: AIError.self) { try await blocked.read(message.id) }
        #expect(try await blocked.search(SearchIntent(), limit: 8) == "[]")
        let allowed = AIReadOnlyMailbox(repository: repo, allowedAccountIDs: [account.id])
        await #expect(throws: AIError.self) { try await allowed.search(SearchIntent(), limit: 999) }
        await #expect(throws: AIError.self) { try await allowed.read("unknown") }
        #expect(try await allowed.read(message.id).contains("Body"))
        let list = try await allowed.mailboxes()
        #expect(!list.contains(account.imapHost)); #expect(!list.contains("password"))
        #expect(try await repo.messages(scope: .allInboxes, search: "has:pdf", allowedAccounts: [account.id]).count == 1)
        #expect(try await repo.messages(scope: .allInboxes, search: "all:mail", allowedAccounts: []).isEmpty)
    }
    @Test func unavailableErrorAndCancellation() async throws {
        let (repo, _, _, message) = try await seededRepository(); let body = MessageBody(text: "Test")
        try await repo.saveBody(body, id: message.id)
        let service = AIService(repository: repo, provider: MockAIProvider(state: .disabled))
        await #expect(throws: AIError.self) { try await service.summary(AIEmailContext(message: message, body: body)) }
        #expect(AIError.mapped(CancellationError()) is CancellationError)
        #expect(AIError.mapped(NSError(domain: "private body", code: 1)).localizedDescription == AIError.failed.localizedDescription)
    }
    @Test func concurrentGenerationRejectedAndGateReleased() async throws {
        let (repo, _, _, message) = try await seededRepository(); let body = MessageBody(text: "Test")
        try await repo.saveBody(body, id: message.id)
        let provider = MockAIProvider(slow: true); let service = AIService(repository: repo, provider: provider)
        let context = AIEmailContext(message: message, body: body)
        let first = Task { try await service.summary(context, regenerate: true) }
        while await provider.summaryCalls == 0 { await Task.yield() }
        await #expect(throws: AIError.self) { try await service.replies(context, language: "English") }
        first.cancel(); await #expect(throws: CancellationError.self) { try await first.value }
        _ = try await service.replies(context, language: "English")
    }
    @Test func senderIconDomainsAreNotIdentityProof() {
        #expect(SenderDomain.faviconURLs("hello@mail.example.co.uk").last?.host == "example.co.uk")
        #expect(SenderDomain.faviconURLs("hello@co.uk").count == 1)
        #expect(SenderDomain.faviconURLs("hello@a.tenant.github.io").last?.host == "tenant.github.io")
        #expect(SenderDomain.faviconURL("Someone <hello@mail.example.co.uk>")?.host == "mail.example.co.uk")
        for value in ["user@127.0.0.1", "user@localhost", "user@foo.local", "user@evil.com/path", "user@a.com\n"] { #expect(SenderDomain.faviconURL(value) == nil) }
    }
}
private actor StreamRecorder {
    var latest = ""
    var updates = 0
    func record(_ text: String) { latest = text; updates += 1 }
}
@Suite("Optional real Apple Intelligence") struct AppleModelIntegrationTests {
    @Test func reportActualAvailability() { print("Foundation Models availability: \(AIAvailability(SystemLanguageModel.default.availability).description)") }
    @Test(.enabled(if: ProcessInfo.processInfo.environment["MAIL_TEST_ON_DEVICE_AI"] == "1" && SystemLanguageModel.default.availability == .available))
    func actualLocalSummary() async throws {
        let provider = AppleFoundationModelsProvider()
        let result = try await provider.summarize("From: Anna\nSubject: Review\nPlease review the report. No deadline has been agreed.", language: "English")
        #expect(!result.summary.isEmpty)
    }
}

@Suite("Optional local guided generation and tools", .serialized) struct AppleToolsIntegrationTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["MAIL_TEST_ON_DEVICE_AI"] == "1" && SystemLanguageModel.default.availability == .available))
    func groundedToolCallingAndStreaming() async throws {
        let (repo, account, _, message) = try await seededRepository()
        try await repo.saveBody(MessageBody(text: "Please review the report by Friday."), id: message.id)
        let provider = AppleFoundationModelsProvider(); let recorder = StreamRecorder()
        let mailbox = AIReadOnlyMailbox(repository: repo, allowedAccountIDs: [account.id])
        try await provider.converse("Use searchEmails to find mail from Anna, then report the exact subject of the matching email. Do not guess.", conversationID: "test-stream", context: "", mailbox: mailbox) { text in await recorder.record(text) }
        #expect(await recorder.latest.contains(message.subject))
        #expect(await recorder.updates > 1)
        let analysis = try await provider.analyze("From: Anna\nPlease review the report by Friday.")
        #expect((1...3).contains(analysis.importance))
        let replies = try await provider.replies("From: Anna\nCould you clarify which file you need?", language: "English")
        #expect(!replies.short.isEmpty && !replies.friendly.isEmpty && !replies.professional.isEmpty)
        let intent = try await provider.searchIntent("Find unread emails from Microsoft", today: "2026-10-10")
        #expect(intent.unreadOnly); #expect(intent.sender.localizedCaseInsensitiveContains("Microsoft"))
        #expect(!(try await provider.rewrite("Hello, thank you for the report.", action: .professional, language: "English")).isEmpty)
    }
}
