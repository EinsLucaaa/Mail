import SwiftUI
import QuickLook
import MailCore

struct MobileMessageDetail: View {
    let message: MailMessage
    @Binding var composer: String?
    @Environment(MailStore.self) private var store
    @Environment(\.colorScheme) private var colorScheme
    @State private var htmlHeight: CGFloat = 300
    @State private var content: MessageBody?
    @State private var failure: String?
    @State private var remote = false
    @AppStorage("mobileLightMessageBody") private var light = true
    @State private var detailsExpanded = false
    @State private var attachment: URL?
    @State private var summary: EmailSummary?
    @State private var analysis: EmailAnalysis?
    @State private var replies: SuggestedReplies?
    @State private var working = false
    @State private var aiTask: Task<Void, Never>?
    @State private var thread: [MailMessage] = []
    @AppStorage("trustedImageDomains") private var trusted = "[]"
    @AppStorage("blockRemoteImages") private var blockRemote = true
    private var allowsImages: Bool { remote || !blockRemote || RemoteImageTrust(serialized: trusted).allows(sender: message.sender) }
    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 16) {
                    SearchMarkedText(value: message.subject, query: store.search).font(.title2.bold()).textSelection(.enabled)
                    DisclosureGroup(isExpanded: $detailsExpanded) {
                        VStack(alignment: .leading, spacing: 12) {
                            addressDetail("From", value: message.sender)
                            addressDetail("To", value: message.recipients)
                            if !message.cc.isEmpty { addressDetail("CC", value: message.cc) }
                            if !message.replyTo.isEmpty { addressDetail("Reply-To", value: message.replyTo) }
                            if let account = store.accounts.first(where: { $0.id == message.accountID }) {
                                addressDetail("Account", value: account.email)
                            }
                        }.padding(.top, 12)
                    } label: {
                        HStack(spacing: 12) {
                            MobileAvatar(sender: message.sender)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(mobileSenderName(message.sender)).font(.subheadline.weight(.semibold)).lineLimit(1)
                                HStack(spacing: 4) {
                                    Text("To")
                                    Text(message.recipients).lineLimit(1)
                                }.font(.caption).foregroundStyle(.secondary)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.tint(.primary)
                    Text(message.date, format: .dateTime).font(.caption).foregroundStyle(.secondary)
                    HStack {
                        if content?.html != nil {
                            Menu {
                                Button("Load images once") { remote = true }
                                if let domain = RemoteImageTrust.domain(for: message.sender) {
                                    Button("Always trust images from \(domain)") { var trust = RemoteImageTrust(serialized: trusted); trust.trust(sender: message.sender); trusted = trust.serialized }
                                    Button("Remove domain trust") { var trust = RemoteImageTrust(serialized: trusted); trust.revoke(domain); trusted = trust.serialized; remote = false }
                                }
                            } label: { Label(allowsImages ? "Images allowed" : "Images blocked", systemImage: "photo") }.font(.caption)
                        }
                        Spacer(); Toggle("Light message", systemImage: "sun.max", isOn: $light).toggleStyle(.button).labelStyle(.iconOnly)
                    }
                    if thread.count > 1 {
                        DisclosureGroup("\(thread.count) messages in conversation") {
                            ForEach(thread.filter { $0.id != message.id }) { related in
                                NavigationLink { MobileMessageDetail(message: related, composer: $composer).id(related.id) } label: { VStack(alignment: .leading) { Text(mobileSenderName(related.sender)); Text(related.date, format: .dateTime).font(.caption).foregroundStyle(.secondary) } }
                            }
                        }.font(.caption)
                    }
                    if let summary { Text(summary.summary).textSelection(.enabled); ForEach(summary.important, id: \.self) { Label($0, systemImage: "circle.fill").font(.caption) } }
                    if let analysis { Text(analysis.category.rawValue.capitalized).font(.caption); ForEach(analysis.tasks, id: \.action) { task in VStack(alignment: .leading) { Text(task.action); if let deadline = task.deadline { Text(deadline).font(.caption) } } } }
                    if let replies {
                        ForEach([replies.short, replies.friendly, replies.professional], id: \.self) { text in VStack(alignment: .leading) { Text(text).textSelection(.enabled); Button("Insert into reply", systemImage: "square.and.pencil") { composer = store.createDraft(message: message, mode: "reply", bodyPrefix: text) } }.padding(.vertical, 6) }
                    }
                    if working { HStack { ProgressView(); Button("Cancel") { aiTask?.cancel() } } }
                    if let failure { Text(failure).font(.caption).foregroundStyle(.red).textSelection(.enabled) }
                }.padding()
                if let content {
                    if let html = content.html, !html.isEmpty { MobileHTMLView(html: html, allowRemoteImages: allowsImages, contentHeight: $htmlHeight, searchQuery: store.search, forceLight: light).frame(height: htmlHeight) }
                    else { SearchMarkedText(value: content.text, query: store.search).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding().background(Color(uiColor: .secondarySystemBackground)).environment(\.colorScheme, light ? .light : colorScheme) }
                    if !content.attachments.isEmpty {
                        ScrollView(.horizontal) { HStack { ForEach(content.attachments) { item in Button(item.filename, systemImage: "paperclip") { Task { do { attachment = try await store.attachmentURL(item, message: message) } catch { failure = error.localizedDescription } } } } }.padding() }
                    }
                } else if failure == nil { ProgressView("Loading Message…").frame(maxWidth: .infinity, maxHeight: .infinity) }
                else { Button("Try Again") { Task { await load() } } }
            }
        }.background(Color(uiColor: .secondarySystemBackground).ignoresSafeArea()).navigationBarTitleDisplayMode(.inline).id(message.id).quickLookPreview($attachment)
            .toolbarBackground(Color(uiColor: .secondarySystemBackground), for: .bottomBar)
            .toolbarBackground(.visible, for: .bottomBar)
            .toolbar {
                ToolbarItemGroup(placement: .bottomBar) {
                    Menu("Reply", systemImage: "arrowshape.turn.up.left") { Button("Reply") { compose("reply") }; Button("Reply All") { compose("replyAll") }; Button("Forward") { compose("forward") } }
                    Spacer(); Button("Star", systemImage: message.isStarred ? "star.fill" : "star") { store.act(.star(!message.isStarred), ids: [message.id]) }
                    Button("Archive", systemImage: "archivebox") { store.move(role: .archive, ids: [message.id]) }
                    Button("Delete", systemImage: "trash") { store.delete(ids: [message.id]) }
                }
                ToolbarItem(placement: .topBarTrailing) { Menu("Apple Intelligence", systemImage: "sparkles") { Button("Summarize") { generate("summary") }; Button("Summarize conversation") { generate("thread") }; Button("Suggest Reply") { generate("reply") }; Button("Analyze") { generate("analysis") } }.disabled(content == nil || working || !UserDefaults.standard.bool(forKey: "aiEnabled")) }
            }
            .task(id: message.id) { await load() }
            .onDisappear { aiTask?.cancel() }
    }
    private func addressDetail(_ label: LocalizedStringKey, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.subheadline).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    private func compose(_ mode: String) { composer = store.createDraft(message: message, mode: mode) }
    private func load() async {
        failure = nil; content = nil; summary = nil; replies = nil; analysis = nil
        do {
            content = try await store.loadBody(message)
            thread = try await store.repository?.conversation(message.threadID) ?? []
            if !message.isRead { store.act(.read(true), ids: [message.id]) }
            if UserDefaults.standard.bool(forKey: "aiClassification"), let content, let service = store.ai.service { analysis = try? await service.analysis(AIEmailContext(message: message, body: content), extractActions: UserDefaults.standard.bool(forKey: "aiActionItems")) }
        } catch is CancellationError { } catch { failure = error.localizedDescription }
    }
    private func generate(_ action: String) {
        guard let content, let service = store.ai.service else { return }; working = true; failure = nil
        aiTask = Task {
            defer { working = false }
            do {
                let context = AIEmailContext(message: message, body: content)
                if action == "reply" { replies = try await service.replies(context, language: UserDefaults.standard.string(forKey: "aiLanguage") ?? "Original language") }
                else if action == "analysis" { analysis = try await service.analysis(context) }
                else if action == "thread" {
                    var sources = [context.source]
                    for related in thread where related.id != message.id { let body = try await store.loadBody(related); sources.append(AIEmailContext(message: related, body: body).source) }
                    let source = sources.joined(separator: "\n\n"); summary = try await service.summary(context, source: source, hash: AIEmailContext.digest(source))
                } else { summary = try await service.summary(context) }
            } catch is CancellationError { } catch { failure = error.localizedDescription }
        }
    }
}
