import SwiftUI
import MailCore

enum AIEmailAction: String, Identifiable { case summary, replies, analysis; var id: String { rawValue } }
struct AIEmailPanel: View {
    let message: MailMessage
    let bodyContent: MessageBody
    @Binding var action: AIEmailAction?
    @Environment(MailStore.self) private var store
    @Environment(\.openWindow) private var openWindow
    @State private var summary: EmailSummary?
    @State private var analysis: EmailAnalysis?
    @State private var replies: SuggestedReplies?
    @State private var error: String?
    @State private var running = false
    @State private var task: Task<Void, Never>?
    @State private var generationID = UUID()
    @State private var wholeThread = false
    @State private var expanded = true
    @AppStorage("aiEnabled") private var enabled = true
    @AppStorage("aiClassification") private var classify = false
    @AppStorage("aiActionItems") private var actionItems = true
    @AppStorage("aiLanguage") private var language = "Original language"
    @AppStorage("aiReplyStyle") private var replyStyle = "professional"
    var body: some View {
        Group {
            if enabled && (action != nil || analysis != nil) {
                DisclosureGroup(isExpanded: $expanded) {
                    VStack(alignment: .leading, spacing: 10) {
                        if store.ai.availability != .available { Text(store.ai.availability.description).foregroundStyle(.secondary) }
                        if running { HStack { ProgressView().controlSize(.small); Text("Generating on this Mac…"); Spacer(); Button("Cancel") { task?.cancel() } } }
                        if let error { Text(error).font(.caption).foregroundStyle(.secondary) }
                        if action == .summary, let summary {
                            Text(summary.summary).textSelection(.enabled)
                            ForEach(summary.important, id: \.self) { Label($0, systemImage: "smallcircle.filled.circle").font(.callout).textSelection(.enabled) }
                        }
                        if action == .analysis || classify, let analysis {
                            HStack { Label(LocalizedStringKey(analysis.category.rawValue.capitalized), systemImage: "tag"); if analysis.requiresReply { Label("Reply Needed", systemImage: "arrowshape.turn.up.left") }; Spacer(); Text("Importance: \(analysis.importance)/3") }.font(.caption).foregroundStyle(.secondary)
                            if action == .analysis && actionItems {
                                ForEach(Array(analysis.tasks.enumerated()), id: \.offset) { _, task in
                                    VStack(alignment: .leading) { Label(task.action, systemImage: "checklist"); if let deadline = task.deadline { Label(deadline, systemImage: "calendar") }; Text(task.evidence).font(.caption).foregroundStyle(.secondary).textSelection(.enabled) }
                                }
                                ForEach(analysis.questions, id: \.self) { Label($0, systemImage: "questionmark.bubble") }
                                ForEach(analysis.nextSteps, id: \.self) { Label($0, systemImage: "arrow.right") }
                            }
                        }
                        if action == .replies, let replies {
                            ReplyStyleTabs(selection: $replyStyle)
                            let suggestion = replyStyle == "short" ? replies.short : replyStyle == "friendly" ? replies.friendly : replies.professional
                            Text(suggestion).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                            HStack {
                                Button("Copy", systemImage: "doc.on.doc") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(suggestion, forType: .string) }
                                Button("Insert into Reply", systemImage: "square.and.pencil") { insert(suggestion) }
                                Text("Review before sending").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        if action != nil {
                            HStack {
                                if action == .summary { Toggle("Entire Conversation", isOn: $wholeThread).toggleStyle(.checkbox).onChange(of: wholeThread) { generate() } }
                                Spacer()
                                Button("Regenerate", systemImage: "arrow.clockwise") { generate(regenerate: true) }.disabled(running)
                            }.controlSize(.small)
                        }
                    }.padding(.top, 10)
                } label: {
                    HStack {
                        Label("Apple Intelligence", systemImage: "sparkles").font(.callout.weight(.medium))
                        Spacer()
                        Button("Dismiss", systemImage: "xmark") { task?.cancel(); action = nil; summary = nil; replies = nil; if !classify { analysis = nil } }.labelStyle(.iconOnly).buttonStyle(.borderless)
                    }
                }.padding(18).glassEffect(.regular, in: .rect(cornerRadius: 14)).padding(.horizontal, 28).padding(.bottom, 12)
            }
        }
        .task(id: "\(action?.rawValue ?? ""):\(classify):\(enabled):\(actionItems):\(AIEmailContext(message: message, body: bodyContent).hash):\(store.ai.cacheEpoch)") {
            task?.cancel()
            if !enabled { summary = nil; replies = nil; analysis = nil }
            await store.ai.refreshAvailability()
            if enabled && (action != nil || classify) && store.ai.availability == .available { generate() }
        }
        .onDisappear { task?.cancel() }
    }
    private func generate(regenerate: Bool = false) {
        task?.cancel(); guard let service = store.ai.service, enabled else { return }
        generationID = UUID(); let id = generationID
        let requested = action; running = true; expanded = true; error = nil
        task = Task {
            defer { if generationID == id { running = false } }
            do {
                let context = AIEmailContext(message: message, body: bodyContent)
                switch requested {
                case .summary:
                    var source = context.source; var hash = context.hash
                    if wholeThread, let repository = store.repository {
                        let thread = try await repository.conversation(message.threadID)
                        var sources: [String] = []; var hashes: [String] = []
                        for email in thread {
                            try Task.checkCancellation()
                            let body = try await store.loadBody(email)
                            let item = AIEmailContext(message: email, body: body)
                            sources.append(item.source); hashes.append(item.hash)
                        }
                        if !sources.isEmpty { source = sources.joined(separator: "\n\n--- Next email ---\n\n"); hash = AIEmailContext.digest(hashes.joined()) }
                    }
                    summary = try await service.summary(context, language: language, source: source, hash: hash, regenerate: regenerate)
                case .replies: replies = try await service.replies(context, language: language)
                case .analysis, nil: analysis = try await service.analysis(context, extractActions: actionItems, regenerate: regenerate)
                }
            } catch is CancellationError {} catch { if requested != nil { self.error = error.localizedDescription } }
        }
    }
    private func insert(_ text: String) {
        guard let id = store.createDraft(message: message, mode: "reply", bodyPrefix: text) else { return }
        openWindow(id: "compose", value: id)
    }
}
