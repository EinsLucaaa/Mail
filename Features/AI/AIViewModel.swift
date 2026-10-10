import SwiftUI
import MailCore
import FoundationModels

struct AssistantEntry: Identifiable {
    let id = UUID()
    var user: Bool
    var text: String
    var sourceMessageID: String? = nil
    var replies: SuggestedReplies? = nil
}
@MainActor @Observable final class AIViewModel {
    var service: AIService?
    var availability = AIAvailability(SystemLanguageModel.default.availability)
    var assistantPresented = false
    var entries: [AssistantEntry] = []
    var generating = false
    var error: String?
    var conversationID = UUID().uuidString
    var selectedID: String?
    var scopeAccountIDs: Set<String> = []
    var context = ""
    var cacheEpoch = 0
    @ObservationIgnored var task: Task<Void, Never>?
    func refreshAvailability() async { if let service { availability = await service.availability() } }
    func clearConversation() {
        task?.cancel(); task = nil; generating = false; entries.removeAll(); error = nil
        conversationID = UUID().uuidString; selectedID = nil; context = ""; scopeAccountIDs = []
        let service = service; Task { await service?.clearConversations() }
    }
    func cancel() { guard generating else { return }; task?.cancel(); task = nil; generating = false; error = String(localized: "Generation canceled. Start a new conversation to reset context."); conversationID = UUID().uuidString }
    func ask(_ question: String, store: MailStore) {
        guard let service, !generating, UserDefaults.standard.bool(forKey: "aiEnabled") else { return }
        let question = String(question.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1000))
        guard !question.isEmpty else { return }
        let message = store.selectedMessage
        let accounts = Set(store.accounts.map(\.id))
        if selectedID != message?.id || scopeAccountIDs != accounts { clearConversation() }
        selectedID = message?.id; scopeAccountIDs = accounts
        let id = conversationID
        entries.append(AssistantEntry(user: true, text: question)); entries.append(AssistantEntry(user: false, text: "", sourceMessageID: message?.id))
        let responseID = entries.last?.id
        generating = true; error = nil
        task = Task {
            defer { if conversationID == id { generating = false; task = nil } }
            do {
                if context.isEmpty, let message {
                    let body = try await store.loadBody(message)
                    guard conversationID == id else { throw CancellationError() }
                    context = AIEmailContext(message: message, body: body).source
                    guard context.count <= 4500 else { throw AIError.contextTooLarge }
                }
                try Task.checkCancellation()
                try await service.converse(question, id: id, context: context, accounts: accounts) { text in
                    await self.update(text, id: responseID, conversation: id)
                }
            } catch is CancellationError { }
            catch { if conversationID == id { self.error = error.localizedDescription } }
        }
    }
    func suggestReply(store: MailStore) {
        guard let service, !generating, let message = store.selectedMessage, UserDefaults.standard.bool(forKey: "aiEnabled") else { return }
        let accounts = Set(store.accounts.map(\.id))
        if selectedID != message.id || scopeAccountIDs != accounts { clearConversation() }
        selectedID = message.id; scopeAccountIDs = accounts
        let conversation = conversationID
        entries.append(AssistantEntry(user: true, text: String(localized: "Draft a reply to this email")))
        let response = AssistantEntry(user: false, text: "", sourceMessageID: message.id)
        entries.append(response); generating = true; error = nil
        task = Task {
            defer { if conversationID == conversation { generating = false; task = nil } }
            do {
                let body = try await store.loadBody(message)
                try Task.checkCancellation()
                let result = try await service.replies(AIEmailContext(message: message, body: body), language: UserDefaults.standard.string(forKey: "aiLanguage") ?? "Original language")
                try Task.checkCancellation()
                guard conversationID == conversation, selectedID == message.id, let index = entries.firstIndex(where: { $0.id == response.id }) else { return }
                entries[index].replies = result
                entries[index].text = result.professional
            } catch is CancellationError { }
            catch { if conversationID == conversation { self.error = error.localizedDescription } }
        }
    }
    private func update(_ text: String, id: UUID?, conversation: String) {
        guard conversationID == conversation, let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[index].text = text
    }
}
struct AIAvailabilityView: View {
    let availability: AIAvailability
    var body: some View {
        ContentUnavailableView {
            Label("Apple Intelligence", systemImage: "apple.intelligence")
        } description: { Text(availability.description) }
    }
}
