import SwiftUI
import UIKit
import UniformTypeIdentifiers
import MailCore

struct MobileComposer: View {
    let draftID: String
    @Environment(MailStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var draft = Draft()
    @State private var editor = MobileEditorController()
    @State private var contacts = ContactSuggestions()
    @State private var imported = false
    @State private var expanded = false
    @State private var initialized = false
    @State private var saveTask: Task<Void, Never>?
    @State private var writingTask: Task<Void, Never>?
    @State private var writing = false
    @State private var writingPreview: String?
    @State private var writingSource = ""
    @State private var writingRange = NSRange(location: 0, length: 0)
    @State private var writingAction: WritingAction = .improve
    @AppStorage("aiLanguage") private var language = "Original language"
    @State private var localError: String?
    @State private var link = ""
    @State private var showLink = false
    @FocusState private var recipientFocused: Bool
    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 12) {
                    HStack {
                        Picker("From", selection: $draft.accountID) { ForEach(store.accounts) { account in Text(account.email).tag(account.id) } }
                        Spacer(); Button("CC / BCC") { expanded.toggle() }.font(.caption)
                    }
                    field("To", text: $draft.to).focused($recipientFocused)
                    if recipientFocused { ForEach(contacts.matches(draft.to), id: \.self) { address in Button(address) { var recipients = draft.to.components(separatedBy: ","); if !recipients.isEmpty { recipients.removeLast() }; recipients.append(address); draft.to = recipients.joined(separator: ", "); recipientFocused = false }.font(.caption) } }
                    if expanded { field("CC", text: $draft.cc); field("BCC", text: $draft.bcc); field("Reply-To", text: $draft.replyTo) }
                    TextField("Subject", text: $draft.subject).font(.title3.weight(.semibold))
                    if !draft.attachments.isEmpty {
                        ForEach(draft.attachments) { attachment in HStack { Label(attachment.filename, systemImage: "paperclip").font(.caption); Spacer(); Button("Remove", systemImage: "xmark.circle") { draft.attachments.removeAll { $0.id == attachment.id } }.labelStyle(.iconOnly) } }
                    }
                }.padding()
            }.frame(maxHeight: expanded ? 270 : 180)
            Divider()
            HStack(spacing: 18) {
                Button("Bold", systemImage: "bold") { editor.format(.traitBold) }
                Button("Italic", systemImage: "italic") { editor.format(.traitItalic) }
                Button("Underline", systemImage: "underline") { editor.underline() }
                Button("List", systemImage: "list.bullet") { editor.list() }
                Button("Link", systemImage: "link") { showLink = true }
                Menu("Writing Tools", systemImage: "sparkles") { ForEach(WritingAction.allCases, id: \.self) { action in Button(LocalizedStringKey(action.rawValue)) { improve(action) } } }.disabled(writing || !UserDefaults.standard.bool(forKey: "aiEnabled"))
                Spacer()
                Menu("Signature", systemImage: "signature") { ForEach(store.signatures.filter { $0.accountID == draft.accountID }) { signature in Button(signature.name) { editor.signature(signature) } } }
            }.labelStyle(.iconOnly).padding(.horizontal).padding(.vertical, 10)
            MobileRichTextEditor(draft: $draft, controller: editor)
            if writing { HStack { ProgressView(); Text("Writing…"); Button("Cancel") { writingTask?.cancel() } }.padding() }
            if store.delayedSends.contains(draftID) { Button("Undo Send", systemImage: "arrow.uturn.backward") { store.undoSend(draftID) }.padding() }
            if store.sending.contains(draftID) { ProgressView("Sending…").padding() }
            if let error = store.sendErrors[draftID] ?? localError { Text(error).font(.caption).foregroundStyle(.red).padding().textSelection(.enabled) }
        }.navigationTitle(draft.subject.isEmpty ? String(localized: "New Message") : draft.subject).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { Task { await store.saveDraft(draft); dismiss() } }.disabled(store.sending.contains(draftID)) }
                ToolbarItemGroup(placement: .confirmationAction) { Button("Contacts", systemImage: "person.crop.circle") { Task { await contacts.request() } }; Button("Attach", systemImage: "paperclip") { imported = true }; Button("Send", systemImage: "paperplane") { store.send(draft) }.disabled((draft.to.isEmpty && draft.cc.isEmpty && draft.bcc.isEmpty) || store.sending.contains(draftID) || store.delayedSends.contains(draftID) || draft.status == "accepted" || draft.status == "uncertain") }
            }
            .task {
                guard !initialized else { return }; draft = store.composeDrafts[draftID] ?? Draft(); initialized = true
                if let sourceID = draft.quoteSourceID, let message = try? await store.repository?.message(sourceID), let body = try? await store.loadBody(message), draft.quoteMode != nil {
                    let quote = "\n\n\(message.sender) — \(message.date.formatted()):\n" + body.text.components(separatedBy: "\n").map { "> " + $0 }.joined(separator: "\n")
                    let content = NSMutableAttributedString(string: draft.text, attributes: [.font: UIFont.preferredFont(forTextStyle: .body), .foregroundColor: UIColor.label])
                    if let rtf = draft.rtf, let rich = try? NSAttributedString(data: rtf, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil) { content.setAttributedString(rich) }
                    content.append(NSAttributedString(string: quote, attributes: [.font: UIFont.preferredFont(forTextStyle: .body), .foregroundColor: UIColor.label]))
                    let exported = EmailHTML.export(content); draft.text = exported.text; draft.html = exported.html
                    draft.rtf = try? content.data(from: NSRange(location: 0, length: content.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
                    draft.quoteSourceID = nil; draft.quoteMode = nil
                }
            }
            .onChange(of: draft) { _, draft in
                guard initialized else { return }; saveTask?.cancel()
                saveTask = Task { do { try await Task.sleep(for: .milliseconds(500)); try Task.checkCancellation(); await store.saveDraft(draft) } catch { } }
            }
            .onChange(of: store.composeDrafts[draftID]?.status) { _, status in if status == "accepted" { dismiss() } }
            .onDisappear { saveTask?.cancel(); writingTask?.cancel(); let value = draft; Task { if initialized { await store.saveDraft(value) } } }
            .fileImporter(isPresented: $imported, allowedContentTypes: [.data, .image, .pdf], allowsMultipleSelection: true) { result in
                Task { do { for url in try result.get() { let attachment = try await MobileAttachments.importFile(url); draft.attachments.append(attachment) } } catch { localError = error.localizedDescription } }
            }
            .alert("Insert Link", isPresented: $showLink) { TextField("https://", text: $link); Button("Insert") { if let url = URL(string: link) { editor.link(url) } }; Button("Cancel", role: .cancel) { } }
            .sheet(isPresented: Binding(get: { writingPreview != nil }, set: { if !$0 { writingPreview = nil } })) {
                NavigationStack { ScrollView { Text(writingPreview ?? "").textSelection(.enabled).padding() }
                    .navigationTitle("Review AI Writing").toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { writingPreview = nil } }
                        ToolbarItem(placement: .confirmationAction) {
                            Menu("Use Text") {
                                Button("Replace") { applyPreview(insert: false) }
                                Button("Insert") { applyPreview(insert: true) }
                                Button("Copy") { UIPasteboard.general.string = writingPreview }
                            }
                        }
                    }
                }
            }
    }
    private func field(_ title: String, text: Binding<String>) -> some View { HStack { Text(LocalizedStringKey(title)).foregroundStyle(.secondary).frame(width: 60, alignment: .leading); TextField(LocalizedStringKey(title), text: text).keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled() } }
    private func improve(_ action: WritingAction) {
        guard let service = store.ai.service else { return }; writing = true; writingAction = action
        writingSource = draft.text; writingRange = editor.selectedRange
        let text = editor.selectedText
        writingTask = Task {
            defer { writing = false }
            do { writingPreview = try await service.rewrite(text, action: action, language: language) }
            catch is CancellationError { } catch { localError = error.localizedDescription }
        }
    }
    private func applyPreview(insert: Bool) {
        guard let preview = writingPreview, draft.text == writingSource else { localError = AIError.staleDraft.localizedDescription; return }
        if writingAction == .subject { draft.subject = preview }
        else { let range = insert ? NSRange(location: draft.text.utf16.count, length: 0) : writingRange.length > 0 ? writingRange : NSRange(location: 0, length: draft.text.utf16.count); editor.replace(preview, range: range) }
        writingPreview = nil
    }
}
enum MobileAttachments {
    static func importFile(_ url: URL) async throws -> CachedAttachment {
        try await Task.detached {
            let granted = url.startAccessingSecurityScopedResource(); defer { if granted { url.stopAccessingSecurityScopedResource() } }
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= 25 * 1024 * 1024 else { throw MailError.operationConflict("Attachment exceeds 25 MB.") }
            let data = try Data(contentsOf: url)
            guard data.count <= 25 * 1024 * 1024 else { throw MailError.operationConflict("Attachment exceeds 25 MB.") }
            return CachedAttachment(filename: url.lastPathComponent, mimeType: UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream", size: data.count, data: data)
        }.value
    }
}
