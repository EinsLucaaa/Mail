import Foundation
public protocol AIProvider: Sendable {
    func availability() async -> AIAvailability
    func summarize(_ source: String, language: String) async throws -> EmailSummary
    func analyze(_ source: String, extractActions: Bool) async throws -> EmailAnalysis
    func replies(_ source: String, language: String) async throws -> SuggestedReplies
    func rewrite(_ source: String, action: WritingAction, language: String) async throws -> String
    func searchIntent(_ request: String, today: String) async throws -> SearchIntent
    func converse(_ request: String, conversationID: String, context: String, mailbox: AIReadOnlyMailbox, update: @escaping @Sendable (String) async -> Void) async throws
    func clearConversations() async
}
