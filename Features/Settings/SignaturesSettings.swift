import SwiftUI
import AppKit
import MailCore
import UniformTypeIdentifiers
import ImageIO

struct SignaturesSettings: View {
    @Environment(MailStore.self) private var store
    @State private var accountID = ""
    @State private var signatureID = ""
    @State private var name = ""
    @State private var text = ""
    @State private var profile = SignatureProfile()
    @State private var customText = false
    @State private var saving = false
    @State private var error: String?
    var body: some View {
        Form {
            Section {
                Picker("Account", selection: $accountID) { Text("Choose Account").tag(""); ForEach(store.accounts) { Text($0.email).tag($0.id) } }
                Picker("Signature", selection: $signatureID) { Text("New Signature").tag(""); ForEach(store.signatures.filter { $0.accountID == accountID }) { Text($0.name).tag($0.id) } }
                TextField("Signature Name", text: $name)
                Toggle("Custom Text", isOn: $customText)
            }
            if customText {
                TextEditor(text: $text).frame(height: 160).accessibilityLabel("Signature Text")
            } else {
                Section("Template") {
                    Picker("Style", selection: $profile.style) { Text("Compact").tag("compact"); Text("Professional").tag("professional") }
                    TextField("Closing", text: $profile.closing)
                    TextField("Full Name", text: $profile.fullName)
                    TextField("Job Title", text: $profile.title)
                    TextField("Company", text: $profile.company)
                    TextField("Phone", text: $profile.phone)
                    TextField("Email", text: $profile.email)
                    TextField("Website", text: $profile.website)
                    TextField("LinkedIn", text: $profile.linkedIn)
                    TextField("Address", text: $profile.address)
                    HStack {
                        if let data = profile.imagePNG, let image = NSImage(data: data) { Image(nsImage: image).resizable().scaledToFit().frame(width: 48, height: 48).clipShape(.rect(cornerRadius: 8)) }
                        Button("Choose Image…", systemImage: "photo") { Task { await chooseImage() } }
                        if profile.imagePNG != nil { Button("Remove Image") { profile.imagePNG = nil } }
                    }
                    Text("Images are embedded in sent messages, without external image hosting.").font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("Preview") {
                if !customText && profile.style == "professional" { SignatureCardView(profile: profile) }
                else { SignaturePreview(signature: currentSignature).frame(minHeight: 150) }
            }
            HStack {
                Button("Save Signature") { Task { await save() } }.buttonStyle(MailGlassButtonStyle()).disabled(accountID.isEmpty || name.trimmingCharacters(in: .whitespaces).isEmpty || saving)
                Button("Use by Default") { UserDefaults.standard.set(signatureID, forKey: "defaultSignature.\(accountID)") }.disabled(signatureID.isEmpty)
                Spacer()
                Button("Delete", role: .destructive) { Task { await remove() } }.disabled(signatureID.isEmpty || saving)
            }
            if let error { Text(error).foregroundStyle(.red).textSelection(.enabled) }
        }.formStyle(.grouped)
            .onAppear { if accountID.isEmpty { accountID = store.accounts.first?.id ?? ""; signatureID = store.signatures.first { $0.accountID == accountID }?.id ?? ""; load() } }
            .onChange(of: signatureID) { load() }
            .onChange(of: accountID) { signatureID = store.signatures.first { $0.accountID == accountID }?.id ?? ""; load() }
    }
    private var currentSignature: Signature {
        var signature = Signature(accountID: accountID, name: name, text: customText ? text : profile.text)
        if !signatureID.isEmpty { signature.id = signatureID }
        signature.profile = customText ? nil : profile
        return signature
    }
    private func load() {
        error = nil
        if let signature = store.signatures.first(where: { $0.id == signatureID && $0.accountID == accountID }) {
            name = signature.name; text = signature.text; customText = signature.profile == nil; profile = signature.profile ?? SignatureProfile()
        } else {
            name = String(localized: "My Signature"); text = ""; customText = false; profile = SignatureProfile()
            if let account = store.accounts.first(where: { $0.id == accountID }) { profile.fullName = account.name; profile.email = account.email }
        }
    }
    private func save() async {
        guard let repository = store.repository else { return }
        saving = true; defer { saving = false }
        let saved = currentSignature
        do { try await repository.saveSignature(saved); try await store.refreshMetadata(); signatureID = saved.id; error = nil }
        catch { self.error = error.localizedDescription }
    }
    private func remove() async {
        guard let repository = store.repository else { return }
        saving = true; defer { saving = false }
        do {
            try await repository.deleteSignature(signatureID)
            if UserDefaults.standard.string(forKey: "defaultSignature.\(accountID)") == signatureID { UserDefaults.standard.removeObject(forKey: "defaultSignature.\(accountID)") }
            try await store.refreshMetadata(); signatureID = ""; load()
        } catch { self.error = error.localizedDescription }
    }
    private func chooseImage() async {
        let panel = NSOpenPanel(); panel.allowedContentTypes = [.png, .jpeg, .heic, .tiff]; panel.canChooseDirectories = false
        guard await panel.begin() == .OK, let url = panel.url else { return }
        do {
            let data = try await Task.detached {
                let scoped = url.startAccessingSecurityScopedResource(); defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                guard size <= 10 * 1024 * 1024 else { throw MailError.operationConflict("Choose an image smaller than 10 MB.") }
                return try Data(contentsOf: url)
            }.value
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 256, kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary),
                  let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { throw MailError.operationConflict("This image could not be opened.") }
            profile.imagePNG = png; error = nil
        } catch { self.error = error.localizedDescription }
    }
}
private struct SignaturePreview: NSViewRepresentable {
    let signature: Signature
    func makeNSView(context: Context) -> NSTextView {
        let text = NSTextView(); text.isEditable = false; text.isSelectable = true; text.backgroundColor = .textBackgroundColor; text.textContainerInset = NSSize(width: 12, height: 12)
        text.linkTextAttributes = [.foregroundColor: NSColor.labelColor, .underlineStyle: NSUnderlineStyle.single.rawValue]
        text.setAccessibilityLabel(String(localized: "Signature Preview")); return text
    }
    func updateNSView(_ view: NSTextView, context: Context) { view.textStorage?.setAttributedString(SignatureRenderer.render(signature)) }
}
