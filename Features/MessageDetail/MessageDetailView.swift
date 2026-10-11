import SwiftUI
import MailCore
import QuickLook
import UniformTypeIdentifiers
struct MessageDetailView: View {
    let message: MailMessage
    @Environment(MailStore.self) private var store
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openWindow) private var openWindow
    @State private var aiAction: AIEmailAction?
    @AppStorage("aiEnabled") private var aiEnabled = true
    @AppStorage("aiSummaries") private var aiSummaries = true
    @State private var bodyContent: MessageBody?
    @State private var bodyError: String?
    @State private var loading = false
    @State private var allowRemote = false
    @State private var lightBody = false
    @State private var previewURL: URL?
    @State private var attachmentLoading: String?
    @State private var headerHeight: CGFloat = 180
    @State private var conversation: [MailMessage] = []
    @AppStorage("conversationGrouping") private var conversationGrouping = true
    @AppStorage("blockRemoteImages") private var blockRemoteImages = true
    @AppStorage("trustedImageDomains") private var trustedImageDomains = "[]"
    private var imageTrust: RemoteImageTrust { RemoteImageTrust(serialized: trustedImageDomains) }
    private var remoteImagesAllowed: Bool { allowRemote || !blockRemoteImages || imageTrust.allows(sender: message.sender) }
    var body: some View {
        GeometryReader { geometry in
        VStack(spacing: 0) {
            ScrollView {
            VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 8) {
                        SearchMarkedText(value: message.subject.isEmpty ? String(localized: "No Subject") : message.subject, query: store.search).font(.system(size: 27, weight: .semibold)).tracking(-0.65).textSelection(.enabled)
                        HStack(spacing: 12) {
                            SenderAvatar(sender: message.sender, size: 48)
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    SearchMarkedText(value: SenderAvatar.name(message.sender), query: store.search).font(.system(size: 14, weight: .semibold)).textSelection(.enabled)
                                    Image(systemName: "person.crop.circle").foregroundStyle(.tertiary).help("Sender identity is not cryptographically verified")
                                }
                                if let address = SenderDomain.address(message.sender) { SearchMarkedText(value: address, query: store.search).font(.caption).foregroundStyle(.secondary).textSelection(.enabled) }
                                SearchMarkedText(value: String(localized: "To:") + " " + message.recipients, query: store.search).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                                if !message.cc.isEmpty { Text("CC: \(message.cc)").font(.caption).foregroundStyle(.secondary) }
                            }
                        }.padding(.top, 10)
                    }
                    Spacer()
                    Text(message.date, format: .dateTime.day().month().year().hour().minute()).font(.caption).foregroundStyle(.secondary)
                }
                HStack {
                    if bodyContent?.html != nil { imagePrivacyMenu }
                    Spacer()
                    Toggle("Light message background", systemImage: "sun.max", isOn: $lightBody).toggleStyle(.button).buttonStyle(.plain)
                }.controlSize(.small)
                if conversationGrouping && conversation.count > 1 {
                    Menu("\(conversation.count) Messages in Conversation") {
                        ForEach(conversation) { related in
                            Button("\(related.sender) — \(related.date.formatted(date: .abbreviated, time: .shortened))") { openWindow(id: "message", value: related.id) }
                        }
                    }.controlSize(.small)
                }
            }.padding(24)
            if let bodyContent { AIEmailPanel(message: message, bodyContent: bodyContent, action: $aiAction) }
            }.frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headerHeight = $0 }
            }.frame(height: min(headerHeight, max(100, geometry.size.height * 0.42)))
            .layoutPriority(1)
            if loading { ProgressView("Loading Message…").frame(maxWidth: .infinity, maxHeight: .infinity) }
            else if let bodyError {
                ContentUnavailableView {
                    Label("Message Unavailable", systemImage: "wifi.exclamationmark")
                } description: { Text(bodyError) } actions: { Button("Try Again") { Task { await load() } } }
            } else if let bodyContent {
                if let html = bodyContent.html, !html.isEmpty {
                    if !remoteImagesAllowed {
                        HStack {
                            Label("Remote images are blocked", systemImage: "hand.raised").font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            imagePrivacyMenu.controlSize(.small)
                        }.padding(.horizontal, 24).padding(.vertical, 10)
                    }
                    SafeHTMLView(html: html, allowRemoteImages: remoteImagesAllowed, searchQuery: store.search, forceLight: lightBody).frame(minHeight: 0, maxHeight: .infinity).clipped()
                } else {
                    ScrollView { SearchMarkedText(value: bodyContent.text, query: store.search).font(.system(size: 14)).lineSpacing(6).frame(maxWidth: 760, alignment: .leading).frame(maxWidth: .infinity, alignment: .leading).padding(28).textSelection(.enabled) }.frame(minHeight: 0, maxHeight: .infinity).background(.background).environment(\.colorScheme, lightBody ? .light : colorScheme)
                }
                if !bodyContent.attachments.isEmpty {
                    Divider()
                    ScrollView(.horizontal) {
                        HStack {
                            ForEach(bodyContent.attachments) { attachment in
                                Button {
                                    Task { await preview(attachment) }
                                } label: {
                                    Label(attachment.filename, systemImage: attachmentLoading == attachment.id ? "hourglass" : "paperclip")
                                }.disabled(attachmentLoading != nil).contextMenu { Button("Save Attachment…") { Task { await save(attachment) } } }
                            }
                        }.padding(16)
                    }
                }
            } else { Spacer() }
        }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .background(Color(nsColor: .textBackgroundColor), in: .rect(cornerRadius: 20))
        .safeAreaInset(edge: .bottom, spacing: 0) {
            GlassEffectContainer(spacing: 10) {
                HStack(spacing: 10) {
                    HStack(spacing: 4) {
                        Button("Reply", systemImage: "arrowshape.turn.up.left") { compose("reply") }
                        Button("Reply All", systemImage: "arrowshape.turn.up.left.2") { compose("replyAll") }.labelStyle(.iconOnly).help("Reply All")
                        Button("Forward", systemImage: "arrowshape.turn.up.right") { compose("forward") }.labelStyle(.iconOnly).help("Forward")
                    }.buttonStyle(.borderless).foregroundStyle(.primary).controlSize(.large).padding(10).mailGlassSurface()
                    HStack(spacing: 14) {
                        Button(message.isStarred ? "Unstar" : "Star", systemImage: message.isStarred ? "star.fill" : "star") { store.act(.star(!message.isStarred), ids: [message.id]) }
                        Button("Archive", systemImage: "archivebox") { store.move(role: .archive, ids: [message.id]) }
                        ShareLink(item: "\(message.subject)\n\(message.sender)\n\n\(bodyContent?.text ?? "")")
                    }.labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(.primary).controlSize(.large).padding(14).mailGlassSurface()
                }
            }.padding(18).frame(maxWidth: .infinity)
        }
        .padding(12)
        .background(Color(nsColor: .textBackgroundColor))
        .toolbar {
            ToolbarItem {
                Menu {
                    Button("Summarize", systemImage: "text.alignleft") { aiAction = .summary }.disabled(!aiSummaries)
                    Button("Suggest Reply", systemImage: "arrowshape.turn.up.left") { aiAction = .replies }
                    Button("Analyze Email", systemImage: "checklist") { aiAction = .analysis }
                } label: { Label("Email AI", systemImage: "sparkles") }.disabled(!aiEnabled || bodyContent == nil)
            }.sharedBackgroundVisibility(.hidden)
        }
        .quickLookPreview($previewURL)
        .task(id: message.id) {
            allowRemote = false; await load()
            conversation = (try? await store.repository?.conversation(message.threadID)) ?? []
        }
        .accessibilityIdentifier("messageDetail")
    }
    private var imagePrivacyMenu: some View {
        Menu {
            Button("Load Images for This Message") { allowRemote = true }
            if let domain = RemoteImageTrust.domain(for: message.sender) {
                if imageTrust.allows(sender: message.sender) {
                    Button("Stop Automatically Loading Images from \(domain)") {
                        var rules = imageTrust; rules.revoke(domain); trustedImageDomains = rules.serialized; allowRemote = false
                    }
                } else {
                    Button("Always Load Images from \(domain)") {
                        var rules = imageTrust; rules.trust(sender: message.sender); trustedImageDomains = rules.serialized
                    }
                }
            }
        } label: {
            Label(imageTrust.allows(sender: message.sender) ? "Images Allowed for This Domain" : "Image Privacy", systemImage: imageTrust.allows(sender: message.sender) ? "photo.badge.checkmark" : "photo")
        }.menuStyle(.borderlessButton).fixedSize().padding(.horizontal, 12).padding(.vertical, 6)
            .mailGlassSurface().help("Remote image servers may learn that you opened this message.")
    }
    private func load() async {
        loading = true; bodyError = nil
        do {
            let body = try await store.loadBody(message); try Task.checkCancellation(); bodyContent = body
            if !message.isRead { store.act(.read(true), ids: [message.id]) }
        } catch is CancellationError { }
        catch { bodyError = error.localizedDescription }
        loading = false
    }
    private func compose(_ mode: String) { if let id = store.createDraft(message: message, mode: mode) { openWindow(id: "compose", value: id) } }
    private func preview(_ attachment: CachedAttachment) async {
        attachmentLoading = attachment.id; defer { attachmentLoading = nil }
        do { previewURL = try await store.attachmentURL(attachment, message: message) } catch { store.error = error.localizedDescription }
    }
    private func save(_ attachment: CachedAttachment) async {
        attachmentLoading = attachment.id; defer { attachmentLoading = nil }
        do {
            let source = try await store.attachmentURL(attachment, message: message)
            let panel = NSSavePanel(); panel.nameFieldStringValue = (attachment.filename as NSString).lastPathComponent
            if await panel.begin() == .OK, let target = panel.url { try await Task.detached { try Data(contentsOf: source).write(to: target, options: .atomic) }.value }
        } catch { store.error = error.localizedDescription }
    }
}
struct MessageWindow: View {
    let messageID: String
    @Environment(MailStore.self) private var store
    @State private var message: MailMessage?
    var body: some View {
        Group {
            if let message { MessageDetailView(message: message).navigationTitle(message.subject) }
            else { ContentUnavailableView("Message Unavailable", systemImage: "envelope") }
        }.mailContentInsets().task { await store.start(); message = try? await store.repository?.message(messageID) }.frame(minWidth: 500, minHeight: 400)
    }
}
