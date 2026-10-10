import Foundation

/// A single inference gate shared by every window. Independent tasks use fresh sessions.
public actor AIService {
    private let provider: any AIProvider
    private let repository: MailRepository
    private var busy = false
    public init(repository: MailRepository, provider: any AIProvider = AppleFoundationModelsProvider()) { self.repository = repository; self.provider = provider }
    public func availability() async -> AIAvailability { await provider.availability() }
    private func begin() async throws {
        try Task.checkCancellation(); guard !busy else { throw AIError.busy }
        let status = await provider.availability(); guard status == .available else { throw AIError.unavailable(status) }
        // availability() suspends, so check the gate again before setting it.
        guard !busy else { throw AIError.busy }; busy = true
    }
    public func summary(_ context: AIEmailContext, language: String = "Original language", source: String? = nil, hash: String? = nil, regenerate: Bool = false) async throws -> EmailSummary {
        let hash = AIEmailContext.digest((hash ?? context.hash) + language)
        if !regenerate, let data = try await repository.aiCache(messageID: context.messageID, kind: "summary.v1", hash: hash) { return try JSONDecoder().decode(EmailSummary.self, from: data).validated() }
        try await begin(); defer { busy = false }
        do {
            let result = try await provider.summarize(source ?? context.source, language: language).validated()
            try Task.checkCancellation()
            try await repository.saveAICache(messageID: context.messageID, kind: "summary.v1", hash: hash, payload: JSONEncoder().encode(result), expectedContentHash: context.hash); return result
        } catch { throw AIError.mapped(error) }
    }
    public func analysis(_ context: AIEmailContext, extractActions: Bool = true, regenerate: Bool = false) async throws -> EmailAnalysis {
        let hash = AIEmailContext.digest(context.hash + String(extractActions))
        if !regenerate, let data = try await repository.aiCache(messageID: context.messageID, kind: "analysis.v1", hash: hash) { return try JSONDecoder().decode(EmailAnalysis.self, from: data).validated(source: context.source) }
        try await begin(); defer { busy = false }
        do {
            var result = try await provider.analyze(context.source, extractActions: extractActions).validated(source: context.source)
            if !extractActions { result.tasks = [] }
            try Task.checkCancellation()
            try await repository.saveAICache(messageID: context.messageID, kind: "analysis.v1", hash: hash, payload: JSONEncoder().encode(result), expectedContentHash: context.hash, requiresReply: result.requiresReply, category: result.category.rawValue); return result
        } catch { throw AIError.mapped(error) }
    }
    public func replies(_ context: AIEmailContext, language: String) async throws -> SuggestedReplies {
        try await begin(); defer { busy = false }
        do { return try await provider.replies(context.source, language: language).validated() } catch { throw AIError.mapped(error) }
    }
    public func rewrite(_ text: String, action: WritingAction, language: String) async throws -> String {
        try await begin(); defer { busy = false }
        do {
            let result = try await provider.rewrite(text, action: action, language: language)
            try Task.checkCancellation()
            guard !result.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, result.count <= 10000 else { throw AIError.invalidOutput }
            return result
        } catch { throw AIError.mapped(error) }
    }
    public func search(_ request: String) async throws -> SearchIntent {
        try await begin(); defer { busy = false }
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.dateFormat = "yyyy-MM-dd"
        do { let intent = try await provider.searchIntent(request, today: formatter.string(from: Date())); _ = try intent.query(); return intent } catch { throw AIError.mapped(error) }
    }
    public func converse(_ request: String, id: String, context: String, accounts: Set<String>, update: @escaping @Sendable (String) async -> Void) async throws {
        try await begin(); defer { busy = false }
        let mailbox = AIReadOnlyMailbox(repository: repository, allowedAccountIDs: accounts)
        do { try await provider.converse(request, conversationID: id, context: context, mailbox: mailbox, update: update) } catch { throw AIError.mapped(error) }
    }
    public func clearCache() async throws { try await repository.clearAICache() }
    public func clearConversations() async { await provider.clearConversations() }
}
