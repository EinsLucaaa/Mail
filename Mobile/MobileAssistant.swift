import SwiftUI
import UIKit
import MailCore

struct MobileAssistant: View {
    @Binding var composer: String?
    @Environment(MailStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var question = ""
    @State private var searchTask: Task<Void, Never>?
    var body: some View {
        VStack {
            if store.ai.availability != .available { AIAvailabilityView(availability: store.ai.availability) }
            else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        if store.ai.entries.isEmpty {
                            Text("Ask about the selected email or search your cached mailbox.").foregroundStyle(.secondary)
                            Button("Summarize this email") { store.ai.ask("Summarize this email", store: store) }.disabled(store.selectedMessage == nil)
                            Button("Suggest Reply") { store.ai.suggestReply(store: store) }.disabled(store.selectedMessage == nil)
                        }
                        ForEach(store.ai.entries) { entry in
                            VStack(alignment: .leading, spacing: 8) {
                                Label(entry.user ? "You" : "Apple Intelligence", systemImage: entry.user ? "person.crop.circle" : "sparkles").font(.caption).foregroundStyle(.secondary)
                                Text(entry.text).textSelection(.enabled)
                                if let replies = entry.replies {
                                    ForEach([replies.short, replies.friendly, replies.professional], id: \.self) { text in
                                        Text(text).textSelection(.enabled)
                                        Button("Insert into Reply") { if let message = store.selectedMessage, message.id == entry.sourceMessageID { composer = store.createDraft(message: message, mode: "reply", bodyPrefix: text); dismiss() } }
                                    }
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if store.ai.generating { ProgressView() }
                        if let error = store.ai.error { Text(error).font(.caption).foregroundStyle(.red) }
                    }.padding()
                }
                HStack {
                    TextField("Ask or search emails", text: $question, axis: .vertical).lineLimit(1...4).textFieldStyle(.plain).padding(.horizontal, 16).padding(.vertical, 12).glassEffect(in: .capsule)
                    Button("Ask", systemImage: "arrow.up") { store.ai.ask(question, store: store); question = "" }.labelStyle(.iconOnly).disabled(store.ai.generating || question.isEmpty)
                }.padding()
                HStack { Button("Smart Search", systemImage: "magnifyingglass") {
                    let input = question; searchTask = Task { do { guard let service = store.ai.service else { return }; store.search = try await service.search(input).query(); store.scope = .allInboxes; await store.reload(); dismiss() } catch { store.ai.error = error.localizedDescription } }
                }.disabled(question.isEmpty || store.ai.generating); Spacer(); Text("On-device · Read-only mailbox access").font(.caption2).foregroundStyle(.secondary) }.padding(.horizontal)
            }
        }.background(Color(uiColor: .secondarySystemBackground)).navigationTitle("Assistant").toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
            ToolbarItemGroup(placement: .topBarTrailing) { Button("New Conversation", systemImage: "plus.bubble") { store.ai.clearConversation() }; if store.ai.generating { Button("Cancel") { store.ai.cancel() } } }
        }.task { await store.ai.refreshAvailability() }.onDisappear { searchTask?.cancel(); store.ai.cancel() }
    }
}
