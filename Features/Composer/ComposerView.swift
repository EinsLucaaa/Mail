import SwiftUI
import MailCore
import UniformTypeIdentifiers
struct ComposerView: View {
    let draftID: String
    @Environment(MailStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @AppStorage("aiEnabled") private var aiEnabled = true
    @State private var writingSelection: WritingSelection?
    @State private var originalSubject = ""
    @State private var draft = Draft()
    @State private var loaded = false
    @State private var editor = EditorController()
    @State private var contacts = ContactSuggestions()
    @State private var saveTask: Task<Void, Never>?
    @State private var showLink = false
    @State private var link = "https://"
    @State private var localError: String?
    @State private var attaching = false
    @State private var preparingReply = false
    @FocusState private var recipientFocused: Bool
    var locked: Bool { store.sending.contains(draftID) || store.delayedSends.contains(draftID) || draft.status == "accepted" }
    var body: some View {
        VStack(spacing: 0) {
            ComposerHeader(draft: $draft, accounts: store.accounts, suggestions: contacts.matches(draft.to), chooseRecipient: replaceLastRecipient, recipientFocused: $recipientFocused).disabled(locked)
            Divider()
            HStack(spacing: 8) {
                Button("Bold", systemImage: "bold") { editor.trait(.boldFontMask) }.help("Bold")
                Button("Italic", systemImage: "italic") { editor.trait(.italicFontMask) }.help("Italic")
                Button("Underline", systemImage: "underline") { editor.underline() }.help("Underline")
                Menu { Button("Bulleted List") { editor.list(numbered: false) }; Button("Numbered List") { editor.list(numbered: true) } } label: { Label("Lists", systemImage: "list.bullet") }
                Button("Insert Link", systemImage: "link") { showLink = true }
                Menu {
                    ForEach(WritingAction.allCases) { action in Button(LocalizedStringKey(action.rawValue)) { startWriting(action) } }
                } label: { Label("AI Writing Tools", systemImage: "sparkles") }.disabled(!aiEnabled)
                Spacer()
                Menu("Signature") {
                    ForEach(store.signatures.filter { $0.accountID == draft.accountID }) { signature in
                        Button(signature.name) {
                            editor.appendSignature(signature)
                        }
                    }
                }.menuStyle(.borderlessButton).fixedSize()
            }.labelStyle(.iconOnly).buttonStyle(MailGlassButtonStyle()).controlSize(.regular).padding(.horizontal, 24).padding(.vertical, 12).disabled(locked)
            RichTextEditor(draft: $draft, controller: editor).disabled(locked || preparingReply)
                .overlay(alignment: .topLeading) {
                    if draft.text.isEmpty { Text("Write your message…").foregroundStyle(.tertiary).padding(20).allowsHitTesting(false) }
                }
            if !draft.attachments.filter({ $0.contentID == nil }).isEmpty {
                Divider()
                ScrollView(.horizontal) {
                    HStack {
                        ForEach(draft.attachments.filter { $0.contentID == nil }) { attachment in
                            HStack { Label(attachment.filename, systemImage: "paperclip"); Button("Remove", systemImage: "xmark.circle.fill") { draft.attachments.removeAll { $0.id == attachment.id } }.labelStyle(.iconOnly).buttonStyle(.plain) }
                        }
                    }.padding(12)
                }.disabled(locked)
            }
            Divider()
            HStack {
                if store.delayedSends.contains(draftID) { Text("Waiting to Send…"); Button("Undo Send") { store.undoSend(draftID) } }
                else if store.sending.contains(draftID) { ProgressView().controlSize(.small); Text("Sending…") }
                else if draft.status == "accepted" { Label("Accepted by SMTP server", systemImage: "checkmark.circle") }
                else if draft.status == "uncertain" { Label("Delivery uncertain. Check Sent before retrying.", systemImage: "exclamationmark.triangle").font(.caption) }
                else if preparingReply { ProgressView().controlSize(.small); Text("Preparing Reply…") }
                else { Text("Draft saved on this Mac").font(.caption).foregroundStyle(.secondary) }
                Spacer()
                Button("Contacts…", systemImage: "person.crop.circle") { Task { await contacts.request() } }.buttonStyle(.borderless).controlSize(.small).disabled(locked)
            }.padding(12)
        }
        .navigationTitle(draft.subject.isEmpty ? String(localized: "New Message") : draft.subject)
        .toolbar {
            ToolbarItem { Button("Send", systemImage: "paperplane") { saveTask?.cancel(); store.send(draft) }.labelStyle(.titleAndIcon).buttonStyle(MailGlassButtonStyle()).help("Send (⇧⌘D)").keyboardShortcut("d", modifiers: [.command, .shift]).disabled(locked || preparingReply || draft.accountID.isEmpty || (draft.to.isEmpty && draft.cc.isEmpty && draft.bcc.isEmpty)) }.sharedBackgroundVisibility(.hidden)
            ToolbarItem { Button("Attach Files", systemImage: "paperclip") { Task { await chooseAttachments() } }.disabled(locked || attaching) }.sharedBackgroundVisibility(.hidden)
        }
        .frame(minWidth: 580, minHeight: 480).mailSurface().mailContentInsets()
        .task {
            await store.start()
            draft = store.composeDrafts[draftID] ?? store.drafts.first { $0.id == draftID } ?? Draft(accountID: store.accounts.first?.id ?? "")
            loaded = true
            editor.writingAction = { action in startWriting(action) }
            if let sourceID = draft.quoteSourceID {
                preparingReply = true
                do {
                    if let message = try await store.repository?.message(sourceID) {
                        let body = try await store.loadBody(message)
                        let quote = "\(message.date.formatted()) — \(message.sender):\n" + body.text.components(separatedBy: .newlines).map { "> " + $0 }.joined(separator: "\n")
                        if editor.textView != nil { editor.appendQuote(quote) }
                        else { draft.text += "\n\n" + quote; draft.rtf = nil; draft.html = nil }
                        if draft.quoteMode == "forward" {
                            for var attachment in body.attachments where attachment.contentID == nil {
                                attachment.data = try await store.attachmentData(attachment, message: message)
                                draft.attachments.append(attachment)
                            }
                        }
                    }
                    draft.quoteSourceID = nil; draft.quoteMode = nil
                } catch { localError = error.localizedDescription }
                preparingReply = false
            }
        }
        .onChange(of: draft) {
            guard loaded && !locked else { return }
            saveTask?.cancel(); let snapshot = draft
            saveTask = Task { do { try await Task.sleep(for: .milliseconds(400)); try Task.checkCancellation(); await store.saveDraft(snapshot) } catch {} }
        }
        .onChange(of: store.composeDrafts[draftID]) { _, value in
            if let value, value != draft { draft = value }
        }
        .onChange(of: store.sendErrors[draftID]) { _, value in
            if let value { localError = value }
        }
        .onDisappear { saveTask?.cancel(); if loaded { let snapshot = draft; Task { await store.saveDraft(snapshot) } } }
        .dropDestination(for: URL.self) { urls, _ in guard !locked else { return false }; Task { await attach(urls) }; return true }
        .sheet(item: $writingSelection) { selection in
            AIWritingToolsView(selection: selection) { text in
                guard !locked else { throw AIError.staleDraft }
                if selection.action == .subject {
                    guard draft.subject == originalSubject, editor.textView?.string == selection.original else { throw AIError.staleDraft }
                    let subject = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !subject.contains(where: { $0.isNewline }), subject.count <= 300 else { throw AIError.invalidOutput }
                    draft.subject = subject
                } else { try editor.apply(text, selection: selection, insert: false) }
            } insert: { text in
                guard !locked else { throw AIError.staleDraft }
                try editor.apply(text, selection: selection, insert: true)
            }.environment(store)
        }
        .sheet(isPresented: $showLink) {
            VStack(alignment: .leading, spacing: 16) {
                Text("Insert Link").font(.headline); TextField("URL", text: $link)
                HStack { Button("Cancel") { showLink = false }.keyboardShortcut(.cancelAction); Spacer(); Button("Insert") { if let url = URL(string: link) { editor.link(url) }; showLink = false }.keyboardShortcut(.defaultAction) }
            }.padding(24).frame(width: 400).mailSurface()
        }
        .alert("Composer", isPresented: Binding(get: { localError != nil || contacts.error != nil }, set: { if !$0 { localError = nil; contacts.error = nil } })) { Button("OK") { localError = nil; contacts.error = nil } } message: { Text(localError ?? contacts.error ?? "") }
    }
    private func startWriting(_ action: WritingAction) {
        guard !locked, aiEnabled else { return }
        originalSubject = draft.subject
        writingSelection = editor.capture(action)
    }
    private func replaceLastRecipient(_ value: String) {
        var components = draft.to.components(separatedBy: ","); components[components.count - 1] = value; draft.to = components.joined(separator: ", "); recipientFocused = false
    }
    private func chooseAttachments() async {
        let panel = NSOpenPanel(); panel.allowsMultipleSelection = true; panel.canChooseDirectories = false
        if await panel.begin() == .OK { await attach(panel.urls) }
    }
    private func attach(_ urls: [URL]) async {
        attaching = true; defer { attaching = false }
        do {
            let attachments = try await Task.detached {
                try urls.map { url in
                    let scoped = url.startAccessingSecurityScopedResource(); defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
                    guard values.isRegularFile == true, (values.fileSize ?? 0) <= 50 * 1024 * 1024 else { throw MailError.operationConflict("Choose regular files smaller than 50 MB.") }
                    let data = try Data(contentsOf: url); let mime = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
                    return CachedAttachment(filename: url.lastPathComponent, mimeType: mime, size: data.count, data: data)
                }
            }.value
            draft.attachments.append(contentsOf: attachments)
        } catch { localError = error.localizedDescription }
    }
}
