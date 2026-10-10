import SwiftUI
import MailCore

struct AIAssistantView: View {
    @Environment(MailStore.self) private var store
    @Environment(\.openWindow) private var openWindow
    @AppStorage("aiReplyStyle") private var replyStyle = "professional"
    @AppStorage("aiEnabled") private var enabled = true
    @State private var input = ""
    @State private var searching = false
    @State private var searchTask: Task<Void, Never>?
    var body: some View {
        let ai = store.ai
        VStack(spacing: 0) {
            HStack {
                Label("Assistant", systemImage: "apple.intelligence").font(.system(size: 20, weight: .semibold))
                Spacer()
                Button("New Conversation", systemImage: "plus.bubble") { ai.clearConversation() }.labelStyle(.iconOnly).buttonStyle(.plain).padding(6)
                Button("Close", systemImage: "xmark") { ai.assistantPresented = false }.labelStyle(.iconOnly).buttonStyle(.plain).padding(6)
            }.padding(20)
            if let message = store.selectedMessage {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Selected Email").font(.caption).foregroundStyle(.secondary)
                    Text(message.subject.isEmpty ? String(localized: "No Subject") : message.subject).font(.callout.weight(.medium)).lineLimit(2)
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(.bottom, 16)
                Button("Draft a reply to this email", systemImage: "arrowshape.turn.up.left") { ai.suggestReply(store: store) }
                    .buttonStyle(MailGlassButtonStyle()).disabled(!enabled || ai.availability != .available || ai.generating).padding(.horizontal, 20).padding(.bottom, 16)
            }
            if !enabled { ContentUnavailableView("AI Features Are Disabled", systemImage: "sparkles", description: Text("Enable AI features in Mail settings.")) }
            else if ai.availability != .available { AIAvailabilityView(availability: ai.availability) }
            else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 20) {
                            if ai.entries.isEmpty {
                                Text("Ask about the selected email or search your downloaded mail.").foregroundStyle(.secondary)
                                ForEach(["Summarize this email", "Which questions do I need to answer?", "Does this email contain a deadline?"], id: \.self) { prompt in
                                    Button(LocalizedStringKey(prompt)) { ai.ask(prompt, store: store) }.buttonStyle(MailGlassButtonStyle()).disabled(ai.generating || store.selectedMessage == nil)
                                }
                            }
                            ForEach(ai.entries) { entry in
                                VStack(alignment: .leading, spacing: 6) {
                                    Label(entry.user ? "You" : "Apple Intelligence", systemImage: entry.user ? "person.crop.circle" : "sparkles").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                                    if entry.text.isEmpty && ai.generating { ProgressView().controlSize(.small) }
                                    else {
                                        if entry.replies != nil {
                                            ReplyStyleTabs(selection: $replyStyle)
                                        }
                                        Text(responseText(entry)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                    if !entry.user && !entry.text.isEmpty {
                                        HStack(spacing: 8) {
                                            Button("Copy", systemImage: "doc.on.doc") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(responseText(entry), forType: .string) }
                                            if entry.sourceMessageID != nil {
                                                Button("Insert into Reply", systemImage: "square.and.pencil") { insert(entry) }
                                                    .disabled(ai.generating || entry.sourceMessageID != store.selectedMessage?.id)
                                            }
                                        }.font(.caption).buttonStyle(MailGlassButtonStyle())
                                        if entry.replies != nil {
                                            HStack {
                                                Text("Review before sending").font(.caption2).foregroundStyle(.secondary)
                                                Spacer()
                                                Button("Regenerate", systemImage: "arrow.clockwise") { ai.suggestReply(store: store) }.font(.caption).buttonStyle(.plain).disabled(ai.generating)
                                            }.padding(.top, 6)
                                        }
                                    }
                                }.id(entry.id)
                            }
                        }.padding(16)
                    }.onChange(of: ai.entries.last?.text) { if let last = ai.entries.last { proxy.scrollTo(last.id, anchor: .bottom) } }
                }
                if let error = ai.error { Text(error).font(.caption).foregroundStyle(.secondary).padding(.horizontal, 16).textSelection(.enabled) }
                Divider()
                VStack(spacing: 10) {
                    TextField("Ask or search your mail", text: $input, axis: .vertical).lineLimit(1...4).textFieldStyle(.plain).padding(12).mailGlassSurface().onSubmit { submit() }.disabled(ai.generating || searching)
                    HStack {
                        Button("Search", systemImage: "magnifyingglass") { smartSearch() }.buttonStyle(MailGlassButtonStyle()).disabled(input.isEmpty || searching || ai.generating)
                        Spacer()
                        if searching || ai.generating { Button("Cancel") { searchTask?.cancel(); searching = false; ai.cancel() } }
                        else { Button("Ask", systemImage: "arrow.up") { submit() }.disabled(input.isEmpty).buttonStyle(MailGlassButtonStyle()) }
                    }
                    Text("On this Mac · Read-only mailbox access · Review generated text").font(.caption2).foregroundStyle(.tertiary)
                }.padding(16)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(nsColor: .textBackgroundColor)).mailSurface()
        .task { await ai.refreshAvailability() }.onDisappear { searchTask?.cancel(); ai.cancel() }
        .onChange(of: store.selectedMessage?.id) { store.ai.clearConversation() }
        .onChange(of: enabled) { if !enabled { store.ai.clearConversation() } }
        .inspectorColumnWidth(min: 320, ideal: 370, max: 520)
    }
    private func responseText(_ entry: AssistantEntry) -> String {
        guard let replies = entry.replies else { return entry.text }
        return replyStyle == "short" ? replies.short : replyStyle == "friendly" ? replies.friendly : replies.professional
    }
    private func insert(_ entry: AssistantEntry) {
        guard !store.ai.generating, let message = store.selectedMessage, message.id == entry.sourceMessageID,
              let id = store.createDraft(message: message, mode: "reply", bodyPrefix: responseText(entry)) else { return }
        openWindow(id: "compose", value: id)
    }
    private func submit() { let question = input; input = ""; store.ai.ask(question, store: store) }
    private func smartSearch() {
        guard let service = store.ai.service else { return }
        let question = input; searching = true; store.ai.error = nil
        searchTask = Task {
            defer { searching = false }
            do {
                let intent = try await service.search(question); try Task.checkCancellation()
                store.search = try intent.query(); store.selection.removeAll(); await store.reload()
                input = ""
            } catch is CancellationError {} catch { store.ai.error = error.localizedDescription }
        }
    }
}
